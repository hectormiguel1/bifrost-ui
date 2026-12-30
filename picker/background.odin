#+build !js

package picker

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:thread"

// Background_Lister runs the native reader or a supplied directory scan on one worker.
// Supply a thread-safe allocator to picker.init or Lister.start.
Background_Lister :: struct {
	thread:       ^thread.Thread,
	mutex:        sync.Mutex,
	cond:         sync.Cond,
	wake:         proc(),
	wake_with_user: proc(rawptr),
	wake_user:    rawptr,
	scan:         Background_Scan,
	user:         rawptr,
	stop:         bool,
	next_token:   u64,
	latest_token: u64,
	queued:       Background_Job,
	completed:    Background_Completion,
}

// The folder is borrowed for this call. Return a result owned by the supplied allocator.
Background_Scan :: #type proc(user: rawptr, dir: string, allocator: runtime.Allocator, show_hidden: bool) -> List_Result

@(private)
Background_Job :: struct {
	token:       u64,
	dir:         string,
	allocator:   runtime.Allocator,
	show_hidden: bool,
	check_file:  bool,
}

@(private)
Background_Completion :: struct {
	token:     u64,
	allocator: runtime.Allocator,
	result:    List_Result,
}

@(private)
background_take_locked :: proc(b: ^Background_Lister, token: u64 = 0) -> (queued: Background_Job, completed: Background_Completion) {
	if b.queued.token != 0 && (token == 0 || b.queued.token == token) {
		queued = b.queued
		b.queued = {}
	}
	if b.completed.token != 0 && (token == 0 || b.completed.token == token) {
		completed = b.completed
		b.completed = {}
	}
	return queued, completed
}

@(private)
background_discard :: proc(queued: Background_Job, completed: Background_Completion) {
	if queued.token != 0 do delete(queued.dir, queued.allocator)
	if completed.token != 0 do result_destroy(completed.result, completed.allocator)
}

background_init :: proc(b: ^Background_Lister, wake: proc() = nil, scan: Background_Scan = nil, user: rawptr = nil) -> bool {
	return background_init_internal(b, wake, nil, nil, scan, user)
}

background_init_with_wake :: proc(b: ^Background_Lister, wake: proc(rawptr), wake_user: rawptr, scan: Background_Scan = nil, user: rawptr = nil) -> bool {
	return background_init_internal(b, nil, wake, wake_user, scan, user)
}

@(private)
background_init_internal :: proc(b: ^Background_Lister, wake: proc(), wake_with_user: proc(rawptr), wake_user: rawptr, scan: Background_Scan, user: rawptr) -> bool {
	if b == nil do return false
	b^ = {wake = wake, wake_with_user = wake_with_user, wake_user = wake_user, scan = scan, user = user}
	t := thread.create(background_worker)
	if t == nil {
		b^ = {}
		return false
	}
	// Leave init_context nil so core:thread gives the worker its own temp allocator.
	t.data = b
	b.thread = t
	thread.start(t)
	return true
}

background_lister :: proc(b: ^Background_Lister) -> Lister {
	return {
		user = b,
		start = background_start,
		poll = background_poll,
		cancel = background_cancel,
	}
}

// Call after picker.destroy so no pending scan is owned by the picker while joining.
background_destroy :: proc(b: ^Background_Lister) {
	if b == nil do return
	sync.mutex_lock(&b.mutex)
	t := b.thread
	b.stop = true
	b.latest_token = 0
	queued, completed := background_take_locked(b)
	if t != nil do sync.cond_signal(&b.cond)
	sync.mutex_unlock(&b.mutex)

	background_discard(queued, completed)
	if t != nil {
		thread.join(t)
		thread.destroy(t)
	}
	b^ = {}
}

@(private)
background_start :: proc(user: rawptr, dir: string, allocator: runtime.Allocator, show_hidden: bool) -> (u64, bool) {
	return background_enqueue(cast(^Background_Lister)user, dir, allocator, show_hidden, false)
}

@(private)
background_enqueue :: proc(b: ^Background_Lister, dir: string, allocator: runtime.Allocator, show_hidden, check_file: bool) -> (u64, bool) {
	if b == nil do return 0, false
	owned_dir, err := strings.clone(dir, allocator)
	if err != nil do return 0, false

	queued: Background_Job
	completed: Background_Completion
	token: u64
	accepted := false

	sync.mutex_lock(&b.mutex)
	if b.thread != nil && !b.stop {
		b.next_token += 1
		if b.next_token == 0 do b.next_token = 1
		token = b.next_token
		b.latest_token = token
		queued, completed = background_take_locked(b)
		b.queued = {token = token, dir = owned_dir, allocator = allocator, show_hidden = show_hidden, check_file = check_file}
		sync.cond_signal(&b.cond)
		accepted = true
	}
	sync.mutex_unlock(&b.mutex)

	if !accepted {
		delete(owned_dir, allocator)
		return 0, false
	}
	background_discard(queued, completed)
	return token, true
}

@(private)
background_poll :: proc(user: rawptr, token: u64) -> (List_Result, bool) {
	b := cast(^Background_Lister)user
	if b == nil || token == 0 do return {}, false
	sync.mutex_lock(&b.mutex)
	defer sync.mutex_unlock(&b.mutex)
	if b.completed.token != token do return {}, false
	res := b.completed.result
	b.completed = {}
	return res, true
}

@(private)
background_cancel :: proc(user: rawptr, token: u64) {
	b := cast(^Background_Lister)user
	if b == nil || token == 0 do return
	sync.mutex_lock(&b.mutex)
	queued, completed := background_take_locked(b, token)
	if b.latest_token == token do b.latest_token = 0
	sync.mutex_unlock(&b.mutex)

	background_discard(queued, completed)
}

@(private)
background_scan :: proc(b: ^Background_Lister, job: Background_Job) -> List_Result {
	defer free_all(context.temp_allocator)
	if b.scan != nil {
		defer delete(job.dir, job.allocator)
		return b.scan(b.user, job.dir, job.allocator, job.show_hidden)
	}
	if job.check_file {
		if regular_file(job.dir) do return {path = job.dir}
		message, err := strings.clone("Choose an existing file", job.allocator)
		if err != nil { delete(job.dir, job.allocator); return {} }
		return {path = job.dir, error = message}
	}
	os_token, ok := os_start(nil, job.dir, job.allocator, job.show_hidden)
	if !ok {
		err, _ := strings.clone("Out of memory", job.allocator)
		return {path = job.dir, error = err}
	}
	res, _ := os_poll(nil, os_token)
	delete(job.dir, job.allocator)
	return res
}

@(private)
background_worker :: proc(t: ^thread.Thread) {
	b := cast(^Background_Lister)t.data
	for {
		sync.mutex_lock(&b.mutex)
		for !b.stop && b.queued.token == 0 {
			sync.cond_wait(&b.cond, &b.mutex)
		}
		if b.stop {
			sync.mutex_unlock(&b.mutex)
			return
		}
		job := b.queued
		b.queued = {}
		sync.mutex_unlock(&b.mutex)

		res := background_scan(b, job)

		discard := true
		wake: proc()
		wake_with_user: proc(rawptr)
		wake_user: rawptr
		sync.mutex_lock(&b.mutex)
		if !b.stop && job.token == b.latest_token {
			// Start clears completed before advancing latest_token, and only one worker publishes.
			b.completed = {token = job.token, allocator = job.allocator, result = res}
			wake = b.wake
			wake_with_user = b.wake_with_user
			wake_user = b.wake_user
			discard = false
		}
		sync.mutex_unlock(&b.mutex)

		if discard {
			result_destroy(res, job.allocator)
		} else {
			if wake_with_user != nil {
				wake_with_user(wake_user)
			} else if wake != nil {
				wake()
			}
		}
	}
}
