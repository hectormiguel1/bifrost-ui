package picker

import "base:runtime"
import bf "bifrost:."
import "bifrost:edit"
import "../controls"
import "../core"
import "../overlays"
import "core:strings"

Entry :: struct { name, path: string, is_dir: bool, size: i64 }
List_Result :: struct { path, error: string, entries: []Entry, truncated: bool }
Lister :: struct {
	user: rawptr,
	show_hidden: bool,
	start: proc(user: rawptr, dir: string, allocator: runtime.Allocator, show_hidden: bool) -> (token: u64, ok: bool),
	poll: proc(user: rawptr, token: u64) -> (result: List_Result, done: bool),
	cancel: proc(user: rawptr, token: u64),
}

Mode :: enum {Directory, Open_File, Save_File}
MAX_ENTRIES :: 4096
Picker_Part :: enum {Item = 64, List, Row, Breadcrumb}
Shortcut :: struct { label, path: string }
// Result.path is temp-allocated. Clone it inside the callback to retain it.
Result :: struct { path: string, accepted: bool }

// Path_Policy configures path rules for a custom Lister. Set user when the lister and policy need different state.
// Strings returned by parent and join may be borrowed for the call or allocated in context.temp_allocator.
Path_Policy :: struct {
	user: rawptr, // defaults to the lister user at init
	direct: bool,
	parent: proc(user: rawptr, path: string) -> string,
	join: proc(user: rawptr, dir, name: string) -> string,
	valid_name: proc(user: rawptr, name: string) -> bool,
}

Picker :: struct {
	allocator: runtime.Allocator,
	lister: Lister,
	path_policy: Path_Policy,
	id: u64,
	mode: Mode,
	open: bool,
	was_open: bool,
	pending: bool,
	checking_file: bool,
	token, generation: u64,
	active_generation: u64,
	path: edit.Edit,
	filename: edit.Edit,
	search: edit.Edit,
	sort: Sort,
	descending: bool,
	listing_error: bool,
	entries: []Entry,
	retired: [dynamic][]Entry,
	retired_paths: [dynamic]edit.Edit,
	retired_errors: [dynamic]string,
	shortcuts: []Shortcut,
	filter: []string,
	selected: int,
	error: string,
	truncated: bool,
	crumb: int,
	return_focus: u64,
	on_result: proc(user: rawptr, result: Result),
	user: rawptr,
	current_dir: string,
	history: [dynamic]string,
	history_index: int,
	view_bufs: [2][dynamic]int,
	view_slot: u8,
	view_built_slot: u8,
	view_built: bool,
	view_dirty: bool,
	view_generation: u64,
	view_mode: Mode,
	view_sort: Sort,
	view_descending: bool,
	view_entries_ptr: rawptr,
	view_entries_len: int,
	view_filter_sig: u64,
	view_query: [dynamic]u8,
	selected_source: int,
	selected_hidden: bool,
	last_selected: int,
	last_filled_source: int,
}

@(private) clone_options :: proc(p: ^Picker, filter: []string, shortcuts: []Shortcut) -> (owned_filter: []string, owned_shortcuts: []Shortcut) {
	if len(filter) > 0 {
		if values, err := make([]string, len(filter), p.allocator); err == nil {
			owned_filter = values
			for value, i in filter do owned_filter[i], _ = strings.clone(value, p.allocator)
		}
	}
	if len(shortcuts) > 0 {
		if values, err := make([]Shortcut, len(shortcuts), p.allocator); err == nil {
			owned_shortcuts = values
			for value, i in shortcuts {
				owned_shortcuts[i].label, _ = strings.clone(value.label, p.allocator)
				owned_shortcuts[i].path, _ = strings.clone(value.path, p.allocator)
			}
		}
	}
	return
}

@(private) owned_options_destroy :: proc(p: ^Picker) {
	for value in p.filter do delete(value, p.allocator)
	delete(p.filter, p.allocator)
	for value in p.shortcuts { delete(value.label, p.allocator); delete(value.path, p.allocator) }
	delete(p.shortcuts, p.allocator)
	p.filter, p.shortcuts = nil, nil
}

@(private) valid_filename :: proc(name: string) -> bool {
	if name == "" || name == "." || name == ".." || name[len(name)-1] == '.' || name[len(name)-1] == ' ' do return false
	for c in name do if c < 32 || c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|' do return false
	if ODIN_OS == .Windows {
		base := name
		if i := strings.index(name, "."); i >= 0 do base = name[:i]
		upper := strings.to_upper(strings.trim_right(base, " "), context.temp_allocator)
		if upper == "CON" || upper == "PRN" || upper == "AUX" || upper == "NUL" do return false
		if len(upper) == 4 && upper[3] >= '1' && upper[3] <= '9' && (upper[:3] == "COM" || upper[:3] == "LPT") do return false
	}
	return true
}

@(private) filename_equal :: proc(a, b: string) -> bool {
	if ODIN_OS == .Windows do return strings.equal_fold(a, b)
	return a == b
}

@(private) name_compare_fold :: proc(a, b: string) -> int {
	n := min(len(a), len(b))
	for i in 0..<n {
		x, y := a[i], b[i]
		if x >= 'A' && x <= 'Z' do x += 'a'-'A'
		if y >= 'A' && y <= 'Z' do y += 'a'-'A'
		if x < y do return -1
		if x > y do return 1
	}
	return -1 if len(a) < len(b) else (1 if len(a) > len(b) else 0)
}

@(private) open_match :: proc(p: ^Picker, name: string) -> ^Entry {
	if name == "" do return nil
	for &e in p.entries do if !e.is_dir && filename_equal(e.name, name) && filtered(p, e) do return &e
	return nil
}

@(private) choose_enabled_at :: proc(p: ^Picker, selected: int) -> bool {
	if p.mode != .Open_File do return true
	if selected >= 0 && selected < len(p.entries) && !p.entries[selected].is_dir do return true
	name := edit.value(&p.filename)
	return open_match(p, name) != nil || can_check_file(p, name)
}

@(private) choose_enabled :: proc(p: ^Picker) -> bool {
	return choose_enabled_at(p, source_index(p, p.selected))
}

@(private) picker_valid_filename :: proc(p: ^Picker, name: string) -> bool {
	if p.path_policy.valid_name != nil do return p.path_policy.valid_name(p.path_policy.user, name)
	return valid_filename(name)
}

@(private) picker_path_join :: proc(p: ^Picker, dir, name: string, allocator: runtime.Allocator) -> string {
	if p.path_policy.join != nil do return p.path_policy.join(p.path_policy.user, dir, name)
	return path_join(dir, name, allocator)
}

@(private) picker_parent_path :: proc(p: ^Picker, path: string) -> string {
	if p.path_policy.parent != nil {
		parent := p.path_policy.parent(p.path_policy.user, path)
		return path if parent == "" else parent
	}
	return parent_path(path)
}

init :: proc(p: ^Picker, id: u64, lister := os_lister, allocator := context.allocator, path_policy := Path_Policy{}) {
	assert(id != 0)
	p.allocator, p.id, p.lister, p.path_policy = allocator, id, lister, path_policy
	if p.path_policy.user == nil do p.path_policy.user = lister.user
	p.search.bytes.allocator = allocator
	p.history_index = -1
	clear_selection_tracking(p)
}

destroy :: proc(p: ^Picker) {
	close(p)
	edit.destroy(&p.path)
	edit.destroy(&p.filename)
	edit.destroy(&p.search)
	entries_destroy(p.entries, p.allocator)
	history_destroy(p)
	view_destroy(p)
	retire_release(p)
	p^ = {}
}

// Pass direct_path = true (or an absolute path with background_lister) to pass path straight to
// start as a folder without host resolution or stat (no filename prefill; missing paths fail on poll).
open :: proc(p: ^Picker, path: string, mode := Mode.Directory, filter: []string = nil, shortcuts: []Shortcut = nil, user: rawptr = nil, on_result: proc(user: rawptr, result: Result) = nil, direct_path := false) {
	owned_options_destroy(p)
	retire(&p.retired_errors, p.allocator, &p.error)
	p.mode, p.open, p.selected, p.truncated = mode, true, -1, false
	p.listing_error, p.sort, p.descending = false, .Default, false
	clear_selection_tracking(p)
	reset_search(p)
	p.view_dirty = true
	p.filter, p.shortcuts = clone_options(p, filter, shortcuts)
	p.user, p.on_result = user, on_result
	retire(&p.retired_paths, p.allocator, &p.path)
	direct := is_direct_open(p, path, direct_path)
	resolved := path if direct else resolve_start(path, p.shortcuts)
	p.path, _ = edit.init(resolved, p.allocator)
	owned := edit.value(&p.path)
	history_clear(p)
	set_current_dir(p, owned)
	history_push(p, owned)
	name: string
	retire(&p.retired_paths, p.allocator, &p.filename)
	if mode != .Directory && !direct do name = initial_filename(path)
	p.filename, _ = edit.init(name, p.allocator)
	request(p)
}

@(private) retire :: proc(list: ^[dynamic]$T, allocator: runtime.Allocator, item: ^T) {
	when T == edit.Edit {
		if item.bytes == nil do return
	} else when T == string {
		if item^ == "" do return
	} else {
		if item^ == nil do return
	}
	if list^ == nil do list^ = make([dynamic]T, 0, allocator)
	append(list, item^)
	item^ = {}
}

close :: proc(p: ^Picker) {
	p.open, p.was_open = false, false
	if p.pending && p.lister.cancel != nil do p.lister.cancel(p.lister.user, p.token)
	p.pending, p.listing_error, p.checking_file = false, false, false
	clear_selection_tracking(p)
	p.generation += 1
	owned_options_destroy(p)
	retire(&p.retired_errors, p.allocator, &p.error)
}

poll :: proc(p: ^Picker) {
	if !p.pending || p.lister.poll == nil do return
	r, done := p.lister.poll(p.lister.user, p.token)
	if !done do return
	p.pending = false
	if !p.open || p.active_generation != p.generation { result_destroy(r, p.allocator); return }
	if p.checking_file {
		p.checking_file = false
		a := p.allocator
		defer result_destroy(r, a)
		name := edit.value(&p.filename)
		if !can_check_file(p, name) || r.path != picker_path_join(p, p.current_dir, name, context.temp_allocator) do return
		if r.error != "" { set_error(p, r.error); return }
		accept_path(p, r.path)
		return
	}
	retire(&p.retired, p.allocator, &p.entries)
	retire(&p.retired_errors, p.allocator, &p.error)
	p.entries, p.error, p.selected, p.truncated = r.entries, r.error, -1, r.truncated
	p.listing_error = r.error != ""
	clear_selection_tracking(p)
	p.view_dirty = true
	if r.path != "" {
		retire(&p.retired_paths, p.allocator, &p.path)
		p.path, _ = edit.init(r.path, p.allocator)
		if r.error == "" do history_sync_current(p, r.path)
	}
	delete(r.path, p.allocator)
}

request :: proc(p: ^Picker) {
	p.generation += 1
	if p.pending && p.lister.cancel != nil do p.lister.cancel(p.lister.user, p.token)
	p.pending, p.selected, p.truncated, p.listing_error = false, -1, false, false
	p.checking_file = false
	clear_selection_tracking(p)
	p.view_dirty = true
	retire(&p.retired_errors, p.allocator, &p.error)
	retire(&p.retired, p.allocator, &p.entries)
	if p.lister.start == nil { p.listing_error = true; set_error(p, "No directory lister"); return }
	token, ok := p.lister.start(p.lister.user, current_path(p), p.allocator, p.lister.show_hidden)
	if !ok { p.listing_error = true; set_error(p, "Could not list directory"); return }
	p.token, p.active_generation, p.pending = token, p.generation, true
}

@(private) set_error :: proc(p: ^Picker, message: string) {
	retire(&p.retired_errors, p.allocator, &p.error)
	p.error, _ = strings.clone(message, p.allocator)
}

@(private) entries_destroy :: proc(entries: []Entry, allocator: runtime.Allocator) {
	for e in entries { delete(e.name, allocator); delete(e.path, allocator) }
	delete(entries, allocator)
}

@(private) navigate_internal :: proc(p: ^Picker, path: string, record_history: bool) {
	reset_search(p)
	retire(&p.retired_paths, p.allocator, &p.path)
	p.path, _ = edit.init(path, p.allocator)
	owned := edit.value(&p.path)
	set_current_dir(p, owned)
	if record_history do history_push(p, owned)
	request(p)
}

navigate :: proc(p: ^Picker, path: string) {
	navigate_internal(p, path, true)
}

parent_path :: proc(path: string) -> string {
	parts := path_parts(path, context.temp_allocator)
	if len(parts) <= 1 do return path
	parent := path_parent(path)
	return path if parent == "" else parent
}

filtered :: proc(p: ^Picker, e: Entry) -> bool {
	if p.mode == .Directory do return e.is_dir
	if e.is_dir || len(p.filter) == 0 do return true
	for ext in p.filter {
		if len(e.name) >= len(ext) && strings.equal_fold(e.name[len(e.name)-len(ext):], ext) do return true
	}
	return false
}

choose :: proc(p: ^Picker) {
	path := edit.value(&p.path)
	if p.mode != .Directory {
		if p.current_dir != "" do path = p.current_dir
		name := edit.value(&p.filename)
		selected := source_index(p, p.selected)
		entry: ^Entry
		if selected >= 0 && selected < len(p.entries) && !p.entries[selected].is_dir {
			entry = &p.entries[selected]
		}
		if p.mode == .Open_File {
			if entry == nil do entry = open_match(p, name)
			if entry == nil {
				if name == "" { set_error(p, "Enter a file name"); return }
				if !picker_valid_filename(p, name) { set_error(p, "Enter a valid file name"); return }
				when ODIN_OS != .JS {
					if can_check_file(p, name) { check_file(p, path, name); return }
				}
				set_error(p, "Choose an existing file")
				return
			}
			path = entry.path
		} else if entry != nil && (name == "" || name == entry.name) {
			path = entry.path
		} else {
			if name == "" { set_error(p, "Enter a file name"); return }
			if !picker_valid_filename(p, name) { set_error(p, "Enter a valid file name"); return }
			if has_folder_collision(p, name) { set_error(p, "A folder with that name already exists"); return }
			joined := picker_path_join(p, path, name, context.temp_allocator)
			if joined == "" { set_error(p, "Cannot build the save path"); return }
			if p.lister.start == os_lister.start && is_dir(joined) { set_error(p, "A folder with that name already exists"); return }
			path = joined
		}
	}
	accept_path(p, path)
}

@(private) accept_path :: proc(p: ^Picker, path: string) {
	result_path, _ := strings.clone(path, context.temp_allocator)
	callback, callback_user := p.on_result, p.user
	close(p)
	if callback != nil do callback(callback_user, {result_path, true})
}

@(private) identity_rows :: proc(p: ^Picker) -> bool {
	return p.mode != .Directory && len(p.filter) == 0 && len(p.search.bytes) == 0 && p.sort == .Default
}

@(private) source_index :: proc(p: ^Picker, visual: int) -> int {
	if visual < 0 do return -1
	if identity_rows(p) do return visual if visual < len(p.entries) else -1
	sync_view(p, false)
	buf := p.view_bufs[p.view_slot][:]
	if visual >= len(buf) do return -1
	return buf[visual]
}

@(private) filtered_count :: proc(p: ^Picker) -> int {
	if identity_rows(p) do return len(p.entries)
	sync_view(p, false)
	return len(p.view_bufs[p.view_slot])
}

@(private) retire_release :: proc(p: ^Picker) {
	for entries in p.retired do entries_destroy(entries, p.allocator)
	delete(p.retired)
	for &path in p.retired_paths do edit.destroy(&path)
	delete(p.retired_paths)
	for msg in p.retired_errors do delete(msg, p.allocator)
	delete(p.retired_errors)
	p.retired, p.retired_paths, p.retired_errors = nil, nil, nil
}

@(private) cancel_and_report :: proc(p: ^Picker) {
	callback, user := p.on_result, p.user
	close(p)
	if callback != nil do callback(user, {accepted = false})
}

@(private) begin_view :: proc(parent: bf.Element, p: ^Picker, return_focus: u64) -> bool {
	retire_release(p)
	if !p.open {
		if p.return_focus != 0 { parent.ui.state.focused = p.return_focus; p.return_focus = 0 }
		return false
	}
	if return_focus != 0 do p.return_focus = return_focus
	// Completing a background filename check can close the picker.
	poll(p)
	return p.open
}

on_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	p := cast(^Picker)user
	if !p.open || ev.kind != .Key_Down do return false
	#partial switch ev.key {
	case .Escape: cancel_and_report(p); return true
	case .Enter:
		if !p.pending do navigate(p, edit.value(&p.path))
		return true
	case .Up: if p.selected > 0 do p.selected -= 1; return true
	case .Down: p.selected = min(p.selected + 1, filtered_count(p)-1); return true
	}
	return false
}

view :: proc(parent: bf.Element, p: ^Picker, th: core.Theme, style := bf.Style{}, return_focus: u64 = 0, title := "Choose a location", list_height: f32 = 260) {
	if !begin_view(parent, p, return_focus) {
		if p.was_open do cancel_and_report(p)
		p.was_open = false
		return
	}
	p.was_open = true
	dialog_width := min(f32(720), max(parent.ui.viewport.w - 2 * th.space.xl, 1))
	dialog_title := title if title != "" else "Choose a location"
	sheet_style := card_style_hook(parent.ui, p, style)
	body, footer, visible := overlays.dialog(parent.ui, th, p.id, &p.open, dialog_title, overlays.Sheet{size = dialog_width, style = sheet_style})
	if !visible do return
	browser_contents(body, footer, p, th, default_list_height(parent.ui.viewport.h, list_height))
}

// card_view embeds the picker in a modal the caller owns. title "" keeps "Choose a location";
// list_height defaults to 260. Pass zero to fill the available height in a bounded card.
card_view :: proc(parent: bf.Element, p: ^Picker, th: core.Theme, style := bf.Style{}, return_focus: u64 = 0, title := "", list_height: f32 = 260) {
	if !begin_view(parent, p, return_focus) do return
	card_style := card_style_hook(parent.ui, p, style)
	card_style.id, card_style.focusable = p.id, true
	card_title := title if title != "" else "Choose a location"
	body, footer := overlays.modal_card(parent, th, p.id, card_title, style = card_style)
	browser_contents(body, footer, p, th, default_list_height(parent.ui.viewport.h, list_height))
}

@(private) card_style_hook :: proc(gui: ^bf.UI, p: ^Picker, style: bf.Style) -> bf.Style {
	s := style
	ctx := bf.frame_new(gui, Card_Ctx)
	ctx^ = {p, gui}
	core.hook(gui, &s, ctx, on_event = card_event)
	return s
}

// Focus immediately so another key in the same event batch reaches the list.
@(private) path_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	c := cast(^Footer_Ctx)user
	p := c.picker
	if !p.open || p.generation != c.generation do return true
	if keyboard_shortcut(p, c.ui, ev) do return true
	if ev.kind == .Key_Down && ev.key == .Down {
		if !p.pending && bf.focus(c.ui, bf.sub(p.id, Picker_Part.List)) do p.selected = 0
		return true
	}
	return on_event(p, id, ev)
}

@(private) Card_Ctx :: struct { picker: ^Picker, ui: ^bf.UI }

@(private) card_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	c := cast(^Card_Ctx)user
	if ev.kind == .Key_Down && ev.key == .Escape {
		if on_event(c.picker, id, ev) do return true
	}
	return keyboard_shortcut(c.picker, c.ui, ev) || on_event(c.picker, id, ev)
}

@(private) filename_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Footer_Ctx)user
	p := c.picker
	if !p.open || c.generation != p.generation do return true
	if keyboard_shortcut(p, c.ui, ev) do return true
	if ev.kind == .Key_Down && ev.key == .Enter {
		if !p.pending && !p.listing_error do choose(p) // entries are stale until the listing lands
		return true
	}
	if ev.kind == .Text || (ev.kind == .Key_Down && (ev.key == .Backspace || ev.key == .Delete ||
		((ev.ctrl || ev.super) && (ev.key == .X || ev.key == .V)))) {
		p.selected = -1
		clear_selection_tracking(p)
	}
	return false
}

@(private) path_parts :: proc(path: string, allocator: runtime.Allocator) -> []string {
	parts := make([dynamic]string, 0, allocator)
	start := 0
	if len(path) >= 2 && path[1] == ':' {
		start = 2
	} else if len(path) >= 2 && path[0] == '\\' && path[1] == '\\' {
		start = 2
		for component := 0; component < 2 && start < len(path); component += 1 {
			for start < len(path) && path[start] == '\\' do start += 1
			for start < len(path) && path[start] != '\\' && path[start] != '/' do start += 1
		}
	} else if len(path) > 0 && (path[0] == '/' || path[0] == '\\') {
		start = 1
	}
	if start >= 2 && start < len(path) && (path[start] == '/' || path[start] == '\\') do start += 1
	if start > 0 do append(&parts, path[:start])
	for start < len(path) {
		for start < len(path) && (path[start] == '/' || path[start] == '\\') do start += 1
		if start >= len(path) do break
		end := start
		for end < len(path) && path[end] != '/' && path[end] != '\\' do end += 1
		append(&parts, path[start:end])
		start = end
	}
	return parts[:]
}

@(private) crumb_join :: proc(path: string, parts: []string, index: int, allocator: runtime.Allocator) -> string {
	sep := "\\" if strings.contains(path, "\\") else "/"
	selected := parts[:index+1]
	last := selected[0][len(selected[0]) - 1]
	if last == '/' || last == '\\' {
		rest, _ := strings.join(selected[1:], sep, allocator)
		joined, _ := strings.concatenate({selected[0], rest}, allocator)
		return joined
	}
	joined, _ := strings.join(selected, sep, allocator)
	return joined
}

@(private) crumb_matches_parent :: proc(p: ^Picker, path: string, parts: []string) -> bool {
	if len(parts) <= 1 do return true
	if crumb_join(path, parts, len(parts) - 1, context.temp_allocator) != path do return false
	cur := path
	for i := len(parts) - 1; i > 0; i -= 1 {
		want := crumb_join(path, parts, i - 1, context.temp_allocator)
		if picker_parent_path(p, cur) != want do return false
		cur = want
	}
	root := parts[0]
	return picker_parent_path(p, root) == root
}

@(private) picker_crumb_parts :: proc(p: ^Picker, path: string, allocator: runtime.Allocator) -> []string {
	parts := path_parts(path, allocator)
	if p.path_policy.parent == nil || len(parts) <= 1 do return parts
	if crumb_matches_parent(p, path, parts) do return parts
	parts[0] = path
	return parts[:1]
}

@(private) Nav_Ctx :: struct { picker: ^Picker, index: int }
// generation guards queued activations and renders that outlive the listing they were built from.
@(private) Row_Ctx :: struct { picker: ^Picker, theme: core.Theme, visible: []int, generation: u64 }
@(private) Footer_Ctx :: struct { picker: ^Picker, generation: u64, ui: ^bf.UI }
@(private) Shortcut_Ctx :: struct { using nav: Nav_Ctx, generation: u64 }

@(private) on_up :: proc(user: rawptr, _: u64) {
	p := cast(^Picker)user
	if !p.open do return
	path := current_path(p)
	parent := picker_parent_path(p, path)
	if parent != path do navigate(p, parent)
}

@(private) on_cancel :: proc(user: rawptr, _: u64) {
	c := cast(^Footer_Ctx)user
	p := c.picker
	if !p.open || c.generation != p.generation do return
	cancel_and_report(p)
}

@(private) on_choose :: proc(user: rawptr, _: u64) {
	c := cast(^Footer_Ctx)user
	p := c.picker
	if !p.open || p.pending || p.listing_error || c.generation != p.generation do return
	choose(p)
}

@(private) on_shortcut :: proc(user: rawptr, _: u64) {
	c := cast(^Shortcut_Ctx)user
	p := c.picker
	if !p.open || c.generation != p.generation do return
	if c.index >= 0 && c.index < len(p.shortcuts) do navigate(p, p.shortcuts[c.index].path)
}

@(private) on_crumb :: proc(user: rawptr, _: u64) {
	p := cast(^Picker)user
	if !p.open do return
	path := current_path(p)
	parts := picker_crumb_parts(p, path, context.temp_allocator)
	if p.crumb < 0 || p.crumb >= len(parts) do return
	target := path if p.path_policy.parent != nil && len(parts) == 1 && parts[0] == path else crumb_join(path, parts, p.crumb, context.temp_allocator)
	if p.path_policy.parent != nil && target == path do return
	navigate(p, target)
}

@(private) row_source :: proc(ctx: ^Row_Ctx, index: int) -> int {
	if ctx.picker.pending || ctx.picker.listing_error || ctx.generation != ctx.picker.generation do return -1
	source := index
	if ctx.visible != nil {
		if index < 0 || index >= len(ctx.visible) do return -1
		source = ctx.visible[index]
	} else if !identity_rows(ctx.picker) do return -1
	return source if 0 <= source && source < len(ctx.picker.entries) else -1
}

@(private) row_revision :: proc(user: rawptr, index: int) -> u64 {
	ctx := cast(^Row_Ctx)user
	source := row_source(ctx, index)
	if source < 0 do return 0
	e := ctx.picker.entries[source]
	th := &ctx.theme
	// core.row_theme_key hashes the whole palette, so a theme switch re-renders cached rows.
	return bf.hash_values(ctx.generation, source, e.name, e.is_dir, e.size, core.row_theme_key(th^),
		th.density, th.space.sm, th.space.xs, th.radii.small, th.font.body)
}

@(private) row_render :: proc(row: bf.Element, index: int, user: rawptr) {
	ctx := cast(^Row_Ctx)user
	source := row_source(ctx, index)
	if source < 0 do return
	e := ctx.picker.entries[source]
	th := &ctx.theme
	c := th.colors
	// core/rows already adds md horizontal padding and md gap to the row element.
	controls.file_icon(row, ctx.theme, e.name, e.is_dir, false)
	bf.label(row, e.name, {grow = 1, shrink = 1, clip = true, fg = c.text, font_size = th.font.body})
	if !e.is_dir && e.size >= 0 {
		bf.label(row, format_size(e.size, context.temp_allocator), {
			shrink = 0, min_width = SIZE_COLUMN, text_align = .End, fg = c.muted, font_size = th.font.caption,
		})
	}
}

@(private) row_activate :: proc(user: rawptr, index: int) {
	ctx := cast(^Row_Ctx)user
	p := ctx.picker
	if !p.open || p.pending || p.listing_error do return
	source := row_source(ctx, index)
	if source < 0 || source_index(p, index) != source do return
	p.selected = index
	e := p.entries[source]
	if e.is_dir {
		navigate(p, e.path)
	} else if p.mode == .Open_File {
		choose(p)
	} else if p.mode == .Save_File {
		set_filename(p, e.name)
		p.last_filled_source = source
	}
}

@(private) result_destroy :: proc(r: List_Result, allocator: runtime.Allocator) {
	entries_destroy(r.entries, allocator)
	delete(r.path, allocator)
	delete(r.error, allocator)
}
