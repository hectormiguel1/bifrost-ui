#+build !js

package picker

import "../core"

import "base:runtime"
import "core:os"
import "core:slice"
import "core:strings"

// os_lister uses Odin's synchronous directory reader behind the same poll interface.
os_lister :: Lister{start = os_start, poll = os_poll, cancel = os_cancel}

os_places :: proc(allocator: runtime.Allocator) -> []Shortcut {
	places := make([dynamic]Shortcut, 0, allocator)
	home, err := os.user_home_dir(allocator)
	if err == nil {
		append(&places, Shortcut{"Home", home})
		downloads, derr := os.user_downloads_dir(allocator)
		if derr == nil do append(&places, Shortcut{"Downloads", downloads})
		desktop, desktop_err := os.user_desktop_dir(allocator)
		if desktop_err == nil do append(&places, Shortcut{"Desktop", desktop})
	}
	root := Shortcut{"System", "C:\\"} if ODIN_OS == .Windows else Shortcut{"Root", "/"}
	if path, err := strings.clone(root.path, allocator); err == nil {
		root.path = path
		append(&places, root)
	}
	return places[:]
}

@(private) is_dir :: proc(path: string) -> bool {
	if path == "" do return false
	info, err := os.stat(path, context.temp_allocator)
	if err == nil do os.file_info_delete(info, context.temp_allocator)
	return err == nil && info.type == .Directory
}

// Never probe the host for an entry omitted by a virtual filesystem.
@(private) can_check_file :: proc(p: ^Picker, name: string) -> bool {
	if !p.truncated || !picker_valid_filename(p, name) || !os_entry_visible(name, p.lister.show_hidden) do return false
	if !filtered(p, {name = name}) do return false
	if p.lister.start == os_start do return true
	if p.lister.start != background_start || p.lister.user == nil do return false
	return (^Background_Lister)(p.lister.user).scan == nil
}

@(private) check_file :: proc(p: ^Picker, dir, name: string) {
	if p.pending do return
	path := picker_path_join(p, dir, name, context.temp_allocator)
	if p.lister.start == background_start {
		retire(&p.retired_errors, p.allocator, &p.error)
		p.token, p.pending = background_enqueue((^Background_Lister)(p.lister.user), path, p.allocator, false, true)
		p.checking_file = p.pending
		if !p.pending do set_error(p, "Could not check file")
		return
	}
	if !regular_file(path) { set_error(p, "Choose an existing file"); return }
	accept_path(p, path)
}

@(private)
regular_file :: proc(path: string) -> bool {
	info, err := os.stat(path, context.temp_allocator)
	if err != nil do return false
	defer os.file_info_delete(info, context.temp_allocator)
	return info.type == .Regular
}

@(private) resolve_start :: proc(path: string, shortcuts: []Shortcut) -> string {
	candidate := path
	if os.exists(candidate) {
		if !is_dir(candidate) do candidate = os.dir(candidate)
	} else if os.is_absolute_path(candidate) {
		for candidate != "" && !is_dir(candidate) {
			parent := os.dir(candidate)
			if parent == candidate || parent == "" do break
			candidate = parent
		}
	}
	if is_dir(candidate) do return candidate
	if len(shortcuts) > 0 do return shortcuts[0].path
	return "C:\\" if ODIN_OS == .Windows else "/"
}

@(private) is_direct_open :: proc(p: ^Picker, path: string, direct_path: bool) -> bool {
	return direct_path || p.path_policy.direct || (p.lister.start == background_start && os.is_absolute_path(path))
}

@(private) initial_filename :: proc(path: string) -> string {
	info, err := os.stat(path, context.temp_allocator)
	if err == nil {
		defer os.file_info_delete(info, context.temp_allocator)
		if info.type != .Directory {
			_, name := os.split_path(path)
			return name
		}
	}
	return ""
}

@(private) path_join :: proc(dir, name: string, allocator: runtime.Allocator) -> string {
	joined, _ := os.join_path({dir, name}, allocator)
	return joined
}

@(private) path_parent :: proc(path: string) -> string {
	return os.dir(path)
}

@(private) os_start :: proc(_: rawptr, dir: string, a: runtime.Allocator, show_hidden: bool) -> (u64, bool) {
	job, err := new(OS_Result, a)
	if err != nil do return 0, false
	job.allocator = a
	defer job.result.path, _ = strings.clone(dir, a)
	token := u64(uintptr(rawptr(job)))
	file, open_err := os.open(dir)
	if open_err != nil {
		job.result.error, _ = strings.clone(os.error_string(open_err), a)
		return token, true
	}
	defer os.close(file)
	it := os.read_directory_iterator_create(file)
	defer os.read_directory_iterator_destroy(&it)
	entries := make([dynamic]Entry, 0, 0, a)
	defer {
		if job.result.entries == nil {
			for e in entries { delete(e.name, a); delete(e.path, a) }
		}
		delete(entries)
	}
	for info in os.read_directory_iterator(&it) {
		if _, read_err := os.read_directory_iterator_error(&it); read_err != nil do break
		if !os_entry_visible(info.name, show_hidden) do continue
		if len(entries) == MAX_ENTRIES {
			job.result.truncated = true
			break
		}
		// The iterator reuses its strings on the next step.
		if _, append_err := append(&entries, Entry{}); append_err != nil {
			job.result.error, _ = strings.clone("Out of memory", a)
			return token, true
		}
		entry := &entries[len(entries)-1]
		entry.name, err = strings.clone(info.name, a)
		if err == nil do entry.path, err = strings.clone(info.fullpath, a)
		if err != nil {
			job.result.error, _ = strings.clone("Out of memory", a)
			return token, true
		}
		entry.is_dir = info.type == .Directory || (info.type == .Symlink && is_dir(info.fullpath))
		entry.size = info.size
	}
	if _, read_err := os.read_directory_iterator_error(&it); read_err != nil {
		job.result.error, _ = strings.clone(os.error_string(read_err), a)
		return token, true
	}
	if len(entries) == 0 do return token, true
	job.result.entries, err = slice.clone(entries[:], a)
	if err != nil {
		job.result.error, _ = strings.clone("Out of memory", a)
		return token, true
	}
	slice.sort_by(job.result.entries, proc(a, b: Entry) -> bool {
		return a.is_dir if a.is_dir != b.is_dir else core.fold_compare(a.name, b.name) < 0
	})
	return token, true
}

@(private) os_entry_visible :: proc(name: string, show_hidden: bool) -> bool {
	return name != "." && name != ".." && (show_hidden || len(name) == 0 || name[0] != '.')
}

@(private) OS_Result :: struct { result: List_Result, allocator: runtime.Allocator }

@(private) os_poll :: proc(_: rawptr, token: u64) -> (List_Result, bool) {
	job := cast(^OS_Result)rawptr(uintptr(token))
	if job == nil do return {}, true
	defer free(job, job.allocator)
	return job.result, true
}

@(private) os_cancel :: proc(_: rawptr, token: u64) {
	job := cast(^OS_Result)rawptr(uintptr(token))
	if job == nil do return
	result_destroy(job.result, job.allocator)
	free(job, job.allocator)
}
