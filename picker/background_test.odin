#+build !js
package picker

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

@(private) bg_test_serial: sync.Mutex
@(private) bg_test_wake_mutex: sync.Mutex
@(private) bg_test_wake_cond: sync.Cond
@(private) bg_test_wake_count: u64

@(private)
bg_test_wake :: proc() {
	sync.mutex_lock(&bg_test_wake_mutex)
	bg_test_wake_count += 1
	sync.cond_signal(&bg_test_wake_cond)
	sync.mutex_unlock(&bg_test_wake_mutex)
}

@(private)
Background_Wake_Context :: struct {
	mutex: sync.Mutex,
	cond:  sync.Cond,
	count: u64,
}

@(private)
bg_test_wake_context :: proc(user: rawptr) {
	ctx := cast(^Background_Wake_Context)user
	sync.mutex_lock(&ctx.mutex)
	ctx.count += 1
	sync.cond_signal(&ctx.cond)
	sync.mutex_unlock(&ctx.mutex)
}

@(private)
bg_wait_wake_context :: proc(ctx: ^Background_Wake_Context, timeout := 5 * time.Second) -> bool {
	start := time.tick_now()
	sync.mutex_lock(&ctx.mutex)
	defer sync.mutex_unlock(&ctx.mutex)
	for ctx.count == 0 {
		elapsed := time.tick_since(start)
		if elapsed >= timeout do return false
		_ = sync.cond_wait_with_timeout(&ctx.cond, &ctx.mutex, timeout - elapsed)
	}
	return true
}

@(private)
Background_Test_Scan_Context :: struct {
	calls: u64,
}

@(private)
bg_test_scan_context :: proc(user: rawptr, dir: string, allocator: runtime.Allocator, show_hidden: bool) -> List_Result {
	_ = show_hidden
	ctx := cast(^Background_Test_Scan_Context)user
	ctx.calls += 1
	path, err := strings.clone(dir, allocator)
	if err != nil do return {}
	return {path = path}
}

@(test)
background_instances_wake_their_own_contexts :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bifrost-picker-wake-*", context.temp_allocator)
	if !testing.expect_value(t, err, os.ERROR_NONE) do return
	defer os.remove_all(dir)

	wake_a: Background_Wake_Context
	wake_b: Background_Wake_Context
	scan_a: Background_Test_Scan_Context
	scan_b: Background_Test_Scan_Context
	bg_a: Background_Lister
	if !testing.expect(t, background_init_with_wake(&bg_a, bg_test_wake_context, &wake_a, bg_test_scan_context, &scan_a)) do return
	defer background_destroy(&bg_a)
	bg_b: Background_Lister
	if !testing.expect(t, background_init_with_wake(&bg_b, bg_test_wake_context, &wake_b, bg_test_scan_context, &scan_b)) do return
	defer background_destroy(&bg_b)

	l_a := background_lister(&bg_a)
	l_b := background_lister(&bg_b)
	token_a, ok_a := l_a.start(l_a.user, dir, context.allocator, false)
	token_b, ok_b := l_b.start(l_b.user, dir, context.allocator, false)
	if !testing.expect(t, ok_a && ok_b) do return

	testing.expect(t, bg_wait_wake_context(&wake_a), "first wake callback ran")
	testing.expect(t, bg_wait_wake_context(&wake_b), "second wake callback ran")
	res_a, done_a := l_a.poll(l_a.user, token_a)
	res_b, done_b := l_b.poll(l_b.user, token_b)
	defer result_destroy(res_a, context.allocator)
	defer result_destroy(res_b, context.allocator)
	testing.expect(t, done_a && done_b, "both listers published their scans")
	testing.expect(t, scan_a.calls == 1 && scan_b.calls == 1, "scan users stayed with their listers")
	sync.mutex_lock(&wake_a.mutex)
	wake_count_a := wake_a.count
	sync.mutex_unlock(&wake_a.mutex)
	sync.mutex_lock(&wake_b.mutex)
	wake_count_b := wake_b.count
	sync.mutex_unlock(&wake_b.mutex)
	testing.expect(t, wake_count_a == 1 && wake_count_b == 1, "wake users stayed with their listers")
}

@(private)
bg_wait_poll :: proc(l: Lister, token: u64, timeout := 5 * time.Second) -> (List_Result, bool) {
	start := time.tick_now()
	for {
		sync.mutex_lock(&bg_test_wake_mutex)
		seen := bg_test_wake_count
		sync.mutex_unlock(&bg_test_wake_mutex)

		if res, done := l.poll(l.user, token); done do return res, true

		elapsed := time.tick_since(start)
		if elapsed >= timeout do return {}, false

		sync.mutex_lock(&bg_test_wake_mutex)
		if bg_test_wake_count == seen {
			_ = sync.cond_wait_with_timeout(&bg_test_wake_cond, &bg_test_wake_mutex, timeout - elapsed)
		}
		sync.mutex_unlock(&bg_test_wake_mutex)
	}
}

@(private)
bg_wait_picker :: proc(p: ^Picker, timeout := 5 * time.Second) -> bool {
	start := time.tick_now()
	for {
		sync.mutex_lock(&bg_test_wake_mutex)
		seen := bg_test_wake_count
		sync.mutex_unlock(&bg_test_wake_mutex)

		poll(p)
		if !p.pending do return true

		elapsed := time.tick_since(start)
		if elapsed >= timeout do return false

		sync.mutex_lock(&bg_test_wake_mutex)
		if bg_test_wake_count == seen {
			_ = sync.cond_wait_with_timeout(&bg_test_wake_cond, &bg_test_wake_mutex, timeout - elapsed)
		}
		sync.mutex_unlock(&bg_test_wake_mutex)
	}
}

@(private)
bg_wait_wake_since :: proc(seen: u64, timeout := 5 * time.Second) -> bool {
	start := time.tick_now()
	sync.mutex_lock(&bg_test_wake_mutex)
	defer sync.mutex_unlock(&bg_test_wake_mutex)
	for bg_test_wake_count == seen {
		elapsed := time.tick_since(start)
		if elapsed >= timeout do return false
		_ = sync.cond_wait_with_timeout(&bg_test_wake_cond, &bg_test_wake_mutex, timeout - elapsed)
	}
	return true
}

@(private)
bg_write_file :: proc(t: ^testing.T, dir, name: string) {
	path, _ := os.join_path({dir, name}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, "") == nil)
}

@(test)
background_real_directory_via_picker :: proc(t: ^testing.T) {
	sync.mutex_guard(&bg_test_serial)
	root, derr := os.make_directory_temp("", "bifrost-picker-bg-*", context.temp_allocator)
	testing.expect(t, derr == nil)
	defer os.remove_all(root)
	sub, _ := os.join_path({root, "sub"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(sub) == nil)
	bg_write_file(t, root, "alpha.txt")
	bg_write_file(t, root, ".hidden")

	b: Background_Lister
	testing.expect(t, background_init(&b, bg_test_wake))
	defer background_destroy(&b)
	p: Picker
	init(&p, 71, background_lister(&b))
	defer destroy(&p)

	open(&p, root, .Open_File)
	testing.expect(t, p.pending, "background start stays pending")
	_, bad_done := p.lister.poll(p.lister.user, p.token + 1)
	testing.expect(t, !bad_done, "mismatched token poll does not transfer")
	testing.expect(t, bg_wait_picker(&p), "background scan completed")
	testing.expect_value(t, p.error, "")
	testing.expect_value(t, len(p.entries), 2)
	if len(p.entries) == 2 {
		testing.expect(t, p.entries[0].is_dir && p.entries[0].name == "sub")
		testing.expect(t, !p.entries[1].is_dir && p.entries[1].name == "alpha.txt")
	}

	p.lister.show_hidden = true
	navigate(&p, root)
	testing.expect(t, bg_wait_picker(&p), "hidden scan completed")
	testing.expect_value(t, len(p.entries), 3)

	missing, _ := os.join_path({root, "does-not-exist"}, context.temp_allocator)
	navigate(&p, missing)
	testing.expect(t, bg_wait_picker(&p), "missing scan completed")
	testing.expect(t, p.error != "", "missing directory reports error")
}

@(test)
background_supersede_owned_copy_and_cancel :: proc(t: ^testing.T) {
	sync.mutex_guard(&bg_test_serial)
	dir_a, err_a := os.make_directory_temp("", "bifrost-picker-bg-a-*", context.temp_allocator)
	testing.expect(t, err_a == nil)
	defer os.remove_all(dir_a)
	dir_b, err_b := os.make_directory_temp("", "bifrost-picker-bg-b-*", context.temp_allocator)
	testing.expect(t, err_b == nil)
	defer os.remove_all(dir_b)
	bg_write_file(t, dir_a, "a.txt")
	bg_write_file(t, dir_b, "b.txt")

	b: Background_Lister
	testing.expect(t, background_init(&b, bg_test_wake))
	defer background_destroy(&b)
	l := background_lister(&b)

	tok_a, ok_a := l.start(l.user, dir_a, context.allocator, false)
	testing.expect(t, ok_a)
	path_copy, _ := strings.clone(dir_b, context.allocator)
	tok_b, ok_b := l.start(l.user, path_copy, context.allocator, false)
	testing.expect(t, ok_b)
	delete(path_copy, context.allocator)

	l.cancel(l.user, tok_a)
	_, stale_done := l.poll(l.user, tok_a)
	testing.expect(t, !stale_done, "superseded token does not complete")

	res, done := bg_wait_poll(l, tok_b)
	testing.expect(t, done, "latest token completed")
	defer result_destroy(res, context.allocator)
	testing.expect_value(t, res.path, dir_b)
	testing.expect_value(t, len(res.entries), 1)
	if len(res.entries) == 1 do testing.expect_value(t, res.entries[0].name, "b.txt")

	_, again := l.poll(l.user, tok_b)
	testing.expect(t, !again, "completed result transfers once")

	// Burst supersede cleans up queued/completed entries without leaking.
	last: u64
	for i in 0 ..< 8 {
		target := dir_a if i % 2 == 0 else dir_b
		tok, ok := l.start(l.user, target, context.allocator, false)
		testing.expect(t, ok)
		last = tok
	}
	burst_res, burst_done := bg_wait_poll(l, last)
	testing.expect(t, burst_done, "burst final token completed")
	result_destroy(burst_res, context.allocator)

	// Cancelling a completed result frees it without transferring.
	sync.mutex_lock(&bg_test_wake_mutex)
	seen := bg_test_wake_count
	sync.mutex_unlock(&bg_test_wake_mutex)
	tok_c, ok_c := l.start(l.user, dir_a, context.allocator, false)
	testing.expect(t, ok_c)
	testing.expect(t, bg_wait_wake_since(seen), "cancel test scan completed")
	l.cancel(l.user, tok_c)
	_, cancelled_done := l.poll(l.user, tok_c)
	testing.expect(t, !cancelled_done, "cancelled completed result is cleared")
}

@(test)
background_shutdown_with_pending :: proc(t: ^testing.T) {
	root, derr := os.make_directory_temp("", "bifrost-picker-bg-stop-*", context.temp_allocator)
	testing.expect(t, derr == nil)
	defer os.remove_all(root)
	bg_write_file(t, root, "item.txt")

	zero: Background_Lister
	background_destroy(&zero)

	b: Background_Lister
	testing.expect(t, background_init(&b, nil))
	l := background_lister(&b)
	p: Picker
	init(&p, 72, l)
	open(&p, root, .Open_File)
	destroy(&p)
	background_destroy(&b)
	background_destroy(&b)

	_, ok := l.start(l.user, root, context.allocator, false)
	testing.expect(t, !ok, "stopped lister rejects new scans")
}

@(test)
truncated_file_lookup_respects_backend_filters_and_edits :: proc(t: ^testing.T) {
	sync.mutex_guard(&bg_test_serial)
	dir, err := os.make_directory_temp("", "bifrost-picker-lookup-*", context.temp_allocator)
	if !testing.expect_value(t, err, os.ERROR_NONE) do return
	defer os.remove_all(dir)

	worker: Background_Lister
	if !testing.expect(t, background_init(&worker, bg_test_wake)) do return
	defer background_destroy(&worker)
	p: Picker
	init(&p, 91, background_lister(&worker))
	defer destroy(&p)
	log: Result_Log
	open(&p, dir, .Open_File, {".txt"}, user = &log, on_result = record_result)
	if !testing.expect(t, bg_wait_picker(&p)) do return
	// Simulate a truncated snapshot that predates the new file.
	p.truncated = true
	bg_write_file(t, dir, "extra.txt")
	for name in ([]string{"../extra.txt", ".secret.txt", "other.bin"}) {
		set_filename(&p, name)
		testing.expect(t, !choose_enabled(&p))
	}
	set_filename(&p, "extra.txt")
	choose(&p)
	testing.expect(t, p.pending && p.checking_file)
	set_filename(&p, "missing.txt")
	testing.expect(t, bg_wait_picker(&p))
	testing.expect(t, !log.called && p.open)
	choose(&p)
	testing.expect(t, bg_wait_picker(&p))
	testing.expect(t, !log.called && p.error != "")
	set_filename(&p, "extra.txt")
	choose(&p)
	testing.expect(t, bg_wait_picker(&p))
	testing.expect(t, log.accepted && !p.open)

	// A virtual backend owns its namespace even when the same path exists on disk.
	m: Mock
	virtual: Picker
	init(&virtual, 92, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&virtual)
	open(&virtual, dir, .Open_File, direct_path = true)
	m.ready_token, m.result.truncated = virtual.token, true
	poll(&virtual)
	set_filename(&virtual, "extra.txt")
	testing.expect(t, !choose_enabled(&virtual))
	choose(&virtual)
	testing.expect(t, virtual.open && virtual.error != "")
}
