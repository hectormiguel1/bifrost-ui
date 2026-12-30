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
Background_Test_Scan_Context :: struct {
	calls: u64,
}

@(private)
bg_test_scan_context :: proc(
	user: rawptr, dir: string, allocator: runtime.Allocator, show_hidden: bool,
) -> List_Result {
	_ = show_hidden
	ctx := cast(^Background_Test_Scan_Context)user
	ctx.calls += 1
	path, err := strings.clone(dir, allocator)
	if err != nil do return {}
	return {path = path}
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

@(test)
background_instances_wake_their_own_contexts :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bifrost-picker-wake-*", context.temp_allocator)
	if !testing.expect_value(t, err, os.ERROR_NONE) do return
	defer os.remove_all(dir)
	Instance_Rig :: struct {
		bg:   Background_Lister,
		wake: Background_Wake_Context,
		scan: Background_Test_Scan_Context,
	}
	rigs: [2]Instance_Rig
	tokens: [2]u64
	for i in 0 ..< 2 {
		rig := &rigs[i]
		inited := background_init_with_wake(&rig.bg, bg_test_wake_context, &rig.wake, bg_test_scan_context, &rig.scan)
		if !testing.expect(t, inited) do return
		l := background_lister(&rig.bg)
		token, ok := l.start(l.user, dir, context.allocator, false)
		if !testing.expect(t, ok) do return
		tokens[i] = token
	}
	for i in 0 ..< 2 {
		rig := &rigs[i]
		l := background_lister(&rig.bg)
		testing.expect(t, bg_wait_wake_context(&rig.wake), "wake callback ran")
		res, done := l.poll(l.user, tokens[i])
		testing.expect(t, done, "lister published its scan")
		testing.expect(t, rig.scan.calls == 1, "scan user stayed with its lister")
		sync.mutex_lock(&rig.wake.mutex)
		wake_count := rig.wake.count
		sync.mutex_unlock(&rig.wake.mutex)
		testing.expect(t, wake_count == 1, "wake user stayed with its lister")
		result_destroy(res, context.allocator)
		background_destroy(&rig.bg)
	}
	l := background_lister(&rigs[0].bg)
	_, ok := l.start(l.user, dir, context.allocator, false)
	testing.expect(t, !ok, "stopped lister rejects new scans")
}

@(private)
bg_wake_seen :: proc() -> u64 {
	sync.mutex_lock(&bg_test_wake_mutex)
	defer sync.mutex_unlock(&bg_test_wake_mutex)
	return bg_test_wake_count
}

@(private)
bg_wait_tick :: proc(seen: u64, start: time.Tick, timeout: time.Duration) -> bool {
	elapsed := time.tick_since(start)
	if elapsed >= timeout do return false
	sync.mutex_lock(&bg_test_wake_mutex)
	defer sync.mutex_unlock(&bg_test_wake_mutex)
	if bg_test_wake_count == seen {
		_ = sync.cond_wait_with_timeout(&bg_test_wake_cond, &bg_test_wake_mutex, timeout - elapsed)
	}
	return true
}

@(private)
bg_wait_poll :: proc(l: Lister, token: u64, timeout := 5 * time.Second) -> (List_Result, bool) {
	start := time.tick_now()
	for {
		seen := bg_wake_seen()
		if res, done := l.poll(l.user, token); done do return res, true
		if !bg_wait_tick(seen, start, timeout) do return {}, false
	}
}

@(private)
bg_wait_picker :: proc(p: ^Picker, timeout := 5 * time.Second) -> bool {
	start := time.tick_now()
	for {
		seen := bg_wake_seen()
		poll(p)
		if !p.pending do return true
		if !bg_wait_tick(seen, start, timeout) do return false
	}
}

@(private)
bg_wait_wake_since :: proc(seen: u64, timeout := 5 * time.Second) -> bool {
	start := time.tick_now()
	for bg_wake_seen() == seen {
		if !bg_wait_tick(seen, start, timeout) do return false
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
	testing.expect(t, bg_wait_picker(&p), "background scan completed")
	testing.expect_value(t, p.error, "")
	testing.expect_value(t, len(p.entries), 2)
	if len(p.entries) == 2 {
		testing.expect(t, p.entries[0].is_dir && p.entries[0].name == "sub")
		testing.expect(t, !p.entries[1].is_dir && p.entries[1].name == "alpha.txt")
	}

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


	// Cancelling a completed result frees it without transferring.
	seen := bg_wake_seen()
	tok_c, ok_c := l.start(l.user, dir_a, context.allocator, false)
	testing.expect(t, ok_c)
	testing.expect(t, bg_wait_wake_since(seen), "cancel test scan completed")
	l.cancel(l.user, tok_c)
	_, cancelled_done := l.poll(l.user, tok_c)
	testing.expect(t, !cancelled_done, "cancelled completed result is cleared")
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
	testing.expect(t, p.pending && p.checking_file)
	navigate(&p, dir)
	testing.expect(t, bg_wait_picker(&p))
	testing.expect(t, !log.called && p.open)
	set_filename(&p, "extra.txt")
	choose(&p)
	testing.expect(t, bg_wait_picker(&p))
	testing.expect(t, log.accepted && !p.open)

}
