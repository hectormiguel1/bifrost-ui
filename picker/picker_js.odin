#+build js

package picker

import "base:runtime"
import slashpath "core:path/slashpath"

// Browser callers must supply a virtual lister; no host filesystem is available here.
os_lister :: Lister{}
os_places :: proc(allocator: runtime.Allocator) -> []Shortcut { return nil }

@(private) can_check_file :: proc(_: ^Picker, _: string) -> bool { return false }
@(private) is_dir :: proc(_: string) -> bool { return false }
@(private) is_direct_open :: proc(p: ^Picker, _: string, direct_path: bool) -> bool { return direct_path || p.path_policy.direct }
@(private) initial_filename :: proc(_: string) -> string { return "" }

@(private) resolve_start :: proc(path: string, shortcuts: []Shortcut) -> string {
	if path != "" do return path
	if len(shortcuts) > 0 do return shortcuts[0].path
	return "/"
}

@(private) path_join :: proc(dir, name: string, allocator: runtime.Allocator) -> string {
	return slashpath.join({dir, name}, allocator)
}

@(private) path_parent :: proc(path: string) -> string { return slashpath.dir(path) }
