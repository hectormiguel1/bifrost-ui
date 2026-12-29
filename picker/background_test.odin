#+build !js
package picker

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
