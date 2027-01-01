#+build !js
package weave_picker

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:time"
import w "shared:weave"
import picker "../../picker"

TIMEOUT :: 5 * time.Second

// Hold one read in flight so navigation always cancels it before it finishes.
Virtual_FS :: struct {
	ls: proc(this: ^Virtual_FS, path: string, allocator: runtime.Allocator) -> ([]w.Dir_Entry, w.Error),
	entered, release: sync.Sema,
}

virtual_ls :: proc(fs: ^Virtual_FS, path: string, allocator: runtime.Allocator) -> ([]w.Dir_Entry, w.Error) {
	names := []string{"notes", "alpha.txt", ".hidden"}
	switch path {
	case "/slow":
		sync.sema_post(&fs.entered)
		if !sync.sema_wait_with_timeout(&fs.release, TIMEOUT) do return nil, .Deadline
		names = {"stale.txt"}
	case "/fast":
	case: return nil, .Invalid
	}
	items, err := make([]w.Dir_Entry, len(names), allocator)
	if err != nil do return nil, .Out_Of_Memory
	for name, i in names {
		items[i].name, err = strings.clone(name, allocator)
		if err != nil do return items, .Out_Of_Memory // Weave frees partial provider results.
		items[i].kind = .Directory if name == "notes" else .File
		items[i].size = 12 if name == "alpha.txt" else 0
	}
	return items, .None
}

Scan :: struct {
	fs: w.FS,
	allocator: runtime.Allocator,
	show_hidden: bool,
	result: picker.List_Result,
}

scan_task :: proc(job: ^Scan) -> w.Error {
	listing, err := w.ls(job.result.path, job.fs)
	defer w.free_listing(listing)
	if err != .None do return err

	count := 0
	for item in listing {
		if job.show_hidden || !strings.has_prefix(item.name, ".") do count += 1
	}
	entries, alloc_err := make([]picker.Entry, count, job.allocator)
	if alloc_err != nil do return .Out_Of_Memory
	// The picker owns these copies, including any partially populated result on failure.
	job.result.entries = entries
	at := 0
	for item in listing {
		if !job.show_hidden && strings.has_prefix(item.name, ".") do continue
		entry := &entries[at]
		entry.name, alloc_err = strings.clone(item.name, job.allocator)
		if alloc_err != nil do return .Out_Of_Memory
		entry.path, alloc_err = strings.concatenate({strings.trim_right(job.result.path, "/"), "/", item.name}, job.allocator)
		if alloc_err != nil do return .Out_Of_Memory
		entry.is_dir, entry.size = item.kind == .Directory, item.size
		at += 1
	}
	return .None
}

scan_weave :: proc(user: rawptr, dir: string, allocator: runtime.Allocator, show_hidden: bool) -> picker.List_Result {
	job := Scan{fs = (^w.FS)(user)^, allocator = allocator, show_hidden = show_hidden}
	path, alloc_err := strings.clone(dir, allocator)
	if alloc_err != nil do return {error = strings.clone("Out of memory", allocator)}
	job.result.path = path
	// A self-contained demo starts a runtime per scan. A host can submit to its existing runtime.
	err := w.run_with_data(scan_task, &job, {workers = 1, blocking_workers = 1})
	if err != .None do job.result.error = fmt.aprintf("Weave listing failed (%v)", err, allocator = allocator)
	return job.result
}

ready: sync.Sema
wake_main :: proc() { sync.sema_post(&ready) }

run :: proc() -> bool {
	provider := Virtual_FS{ls = virtual_ls}
	fs := w.provider_fs(&provider)
	worker: picker.Background_Lister
	if !picker.background_init(&worker, wake_main, scan_weave, &fs) do return false
	defer picker.background_destroy(&worker)

	p: picker.Picker
	picker.init(&p, 1, picker.background_lister(&worker), runtime.heap_allocator())
	defer picker.destroy(&p)
	picker.open(&p, "/slow", .Open_File, direct_path = true)
	if !sync.sema_wait_with_timeout(&provider.entered, TIMEOUT) do return false
	old := p.token
	picker.navigate(&p, "/fast")
	sync.sema_post(&provider.release)

	// A windowed app would wake its event loop and poll on the next UI frame.
	if !sync.sema_wait_with_timeout(&ready, TIMEOUT) do return false
	if _, stale := p.lister.poll(p.lister.user, old); stale do return false
	picker.poll(&p)
	if p.pending || p.error != "" || p.current_dir != "/fast" || len(p.entries) != 2 do return false
	for entry in p.entries do fmt.println(entry.path)
	return p.entries[0].path == "/fast/alpha.txt" && p.entries[0].size == 12 &&
	       p.entries[1].path == "/fast/notes" && p.entries[1].is_dir
}

main :: proc() {
	if !run() do panic("Virtual picker listing failed")
}
