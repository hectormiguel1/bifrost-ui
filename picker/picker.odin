package picker

import "base:runtime"
import bf "bifrost:."
import "bifrost:edit"
import ui ".."
import "core:os"
import "core:slice"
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

Picker :: struct {
	allocator: runtime.Allocator,
	lister: Lister,
	id: u64,
	mode: Mode,
	open: bool,
	was_open: bool,
	pending: bool,
	token, generation: u64,
	active_generation: u64,
	path: edit.Edit,
	filename: edit.Edit,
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
}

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

@(private) is_dir :: proc(path: string) -> bool {
	if path == "" do return false
	info, err := os.stat(path, context.temp_allocator)
	if err == nil do os.file_info_delete(info, context.temp_allocator)
	return err == nil && info.type == .Directory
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
	for &e in p.entries do if !e.is_dir && filename_equal(e.name, name) && filtered(p, e) do return &e
	return nil
}

@(private) choose_enabled_at :: proc(p: ^Picker, selected: int) -> bool {
	if p.mode != .Open_File do return true
	if selected >= 0 && !p.entries[selected].is_dir do return true
	name := edit.value(&p.filename)
	return open_match(p, name) != nil
}

@(private) choose_enabled :: proc(p: ^Picker) -> bool {
	return choose_enabled_at(p, source_index(p, p.selected))
}

init :: proc(p: ^Picker, id: u64, lister := os_lister, allocator := context.allocator) {
	assert(id != 0)
	p.allocator, p.id, p.lister = allocator, id, lister
}

destroy :: proc(p: ^Picker) {
	close(p)
	edit.destroy(&p.path)
	edit.destroy(&p.filename)
	entries_destroy(p.entries, p.allocator)
	retire_release(p)
	p^ = {}
}

open :: proc(p: ^Picker, path: string, mode := Mode.Directory, filter: []string = nil, shortcuts: []Shortcut = nil, user: rawptr = nil, on_result: proc(user: rawptr, result: Result) = nil) {
	owned_options_destroy(p)
	retire(&p.retired_errors, p.allocator, &p.error)
	p.mode, p.open, p.selected, p.truncated = mode, true, -1, false
	p.filter, p.shortcuts = clone_options(p, filter, shortcuts)
	p.user, p.on_result = user, on_result
	retire(&p.retired_paths, p.allocator, &p.path)
	resolved := resolve_start(path, p.shortcuts)
	p.path, _ = edit.init(resolved, p.allocator)
	name: string
	retire(&p.retired_paths, p.allocator, &p.filename)
	if mode != .Directory {
		info, err := os.stat(path, context.temp_allocator)
		if err == nil && info.type != .Directory do _, name = os.split_path(path)
		os.file_info_delete(info, context.temp_allocator)
	}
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
	p.pending = false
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
	retire(&p.retired, p.allocator, &p.entries)
	retire(&p.retired_errors, p.allocator, &p.error)
	p.entries, p.error, p.selected, p.truncated = r.entries, r.error, -1, r.truncated
	if r.path != "" {
		retire(&p.retired_paths, p.allocator, &p.path)
		p.path, _ = edit.init(r.path, p.allocator)
	}
	delete(r.path, p.allocator)
}

request :: proc(p: ^Picker) {
	p.generation += 1
	if p.pending && p.lister.cancel != nil do p.lister.cancel(p.lister.user, p.token)
	p.pending, p.selected, p.truncated = false, -1, false
	retire(&p.retired_errors, p.allocator, &p.error)
	retire(&p.retired, p.allocator, &p.entries)
	if p.lister.start == nil { set_error(p, "No directory lister"); return }
	token, ok := p.lister.start(p.lister.user, edit.value(&p.path), p.allocator, p.lister.show_hidden)
	if !ok { set_error(p, "Could not list directory"); return }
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

navigate :: proc(p: ^Picker, path: string) {
	retire(&p.retired_paths, p.allocator, &p.path)
	p.path, _ = edit.init(path, p.allocator)
	request(p)
}

parent_path :: proc(path: string) -> string {
	parts := path_parts(path, context.temp_allocator)
	if len(parts) <= 1 do return path
	parent := os.dir(path)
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
		name := edit.value(&p.filename)
		selected := source_index(p, p.selected)
		entry: ^Entry
		if selected >= 0 && !p.entries[selected].is_dir {
			entry = &p.entries[selected]
		}
		if p.mode == .Open_File {
			if entry == nil do entry = open_match(p, name)
			if entry == nil {
				if name == "" { set_error(p, "Enter a file name"); return }
				if !valid_filename(name) { set_error(p, "Enter a valid file name"); return }
				set_error(p, "Choose an existing file")
				return
			}
			path = entry.path
		} else if entry != nil && (name == "" || name == entry.name) {
			path = entry.path
		} else {
			if name == "" { set_error(p, "Enter a file name"); return }
			if !valid_filename(name) { set_error(p, "Enter a valid file name"); return }
			path, _ = os.join_path({path, name}, context.temp_allocator)
		}
	}
	result_path, _ := strings.clone(path, context.temp_allocator)
	callback, callback_user := p.on_result, p.user
	close(p)
	if callback != nil do callback(callback_user, {result_path, true})
}

@(private) identity_rows :: proc(p: ^Picker) -> bool { return p.mode != .Directory && len(p.filter) == 0 }

@(private) source_index :: proc(p: ^Picker, visual: int) -> int {
	if visual < 0 || visual >= len(p.entries) do return -1
	if identity_rows(p) do return visual
	at := 0
	for e, i in p.entries {
		if !filtered(p, e) do continue
		if at == visual do return i
		at += 1
	}
	return -1
}

@(private) filtered_count :: proc(p: ^Picker) -> int {
	if identity_rows(p) do return len(p.entries)
	n := 0
	for e in p.entries do if filtered(p, e) do n += 1
	return n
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
	return true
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

view :: proc(parent: bf.Element, p: ^Picker, th: ui.Theme, style := bf.Style{}, return_focus: u64 = 0, title := "Choose a location", list_height: f32 = 260) {
	if !begin_view(parent, p, return_focus) {
		if p.was_open do cancel_and_report(p)
		p.was_open = false
		return
	}
	p.was_open = true
	poll(p)
	body, footer, visible := ui.dialog(parent.ui, th, p.id, &p.open, title, ui.Sheet{size = 620, style = style})
	if !visible do return
	contents(body, footer, p, th, list_height)
}

// card_view embeds the picker in a modal the caller owns. title "" keeps "Choose a location";
// list_height defaults to 260. Pass zero to fill the available height in a bounded card.
card_view :: proc(parent: bf.Element, p: ^Picker, th: ui.Theme, style := bf.Style{}, return_focus: u64 = 0, title := "", list_height: f32 = 260) {
	if !begin_view(parent, p, return_focus) do return
	poll(p)
	card_style := style
	ctx := bf.frame_new(parent.ui, Card_Ctx)
	ctx^ = {p, style}
	card_style.user, card_style.on_event = ctx, card_event
	if style.paint != nil do card_style.paint = card_paint
	if style.on_click != nil do card_style.on_click = card_click
	card_style.id, card_style.focusable = p.id, true
	card_title := title if title != "" else "Choose a location"
	body, footer := ui.modal_card(parent, th, p.id, card_title, style = card_style)
	contents(body, footer, p, th, list_height)
}

// Focus immediately so another key in the same event batch reaches the list.
@(private) path_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	c := cast(^Footer_Ctx)user
	p := c.picker
	if !p.open || p.generation != c.generation do return true
	if ev.kind == .Key_Down && ev.key == .Down {
		if !p.pending && bf.focus(c.ui, bf.sub(p.id, Picker_Part.List)) do p.selected = 0
		return true
	}
	return on_event(p, id, ev)
}

@(private) Card_Ctx :: struct { picker: ^Picker, style: bf.Style }

@(private) card_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	c := cast(^Card_Ctx)user
	if on_event(c.picker, id, ev) do return true
	return c.style.on_event != nil && c.style.on_event(c.style.user, id, ev)
}

@(private) card_paint :: proc(canvas: bf.Canvas, user: rawptr) {
	c := cast(^Card_Ctx)user
	c.style.paint(canvas, c.style.user)
}

@(private) card_click :: proc(user: rawptr, id: u64) {
	c := cast(^Card_Ctx)user
	c.style.on_click(c.style.user, id)
}

@(private) filename_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Footer_Ctx)user
	p := c.picker
	if !p.open || c.generation != p.generation do return true
	if ev.kind == .Key_Down && ev.key == .Enter {
		if !p.pending do choose(p) // entries are stale until the listing lands
		return true
	}
	if ev.kind == .Text || (ev.kind == .Key_Down && (ev.key == .Backspace || ev.key == .Delete ||
		((ev.ctrl || ev.super) && (ev.key == .X || ev.key == .V)))) {
		p.selected = -1
	}
	return false
}

@(private) contents :: proc(body, footer: bf.Element, p: ^Picker, th: ui.Theme, list_height: f32) {
	actions := bf.frame_new(footer.ui, Footer_Ctx)
	actions^ = {p, p.generation, body.ui}
	ui.text_field(body, th, bf.sub(p.id, Picker_Part.Item, 1), &p.path, {label = "Path", style = {on_event = path_event, user = actions}})
	if p.mode != .Directory {
		style := bf.Style{on_event = filename_event, user = actions}
		ui.text_field(body, th, bf.sub(p.id, Picker_Part.Item, 2), &p.filename, {label = "File name", style = style})
	}
	path := edit.value(&p.path)
	parts := path_parts(path, bf.frame_allocator(body.ui))
	at_root := len(parts) <= 1
	nav := bf.div(body, {direction = .Row, gap = th.space.sm, align = .Center})
	ui.button(nav, th, bf.sub(p.id, Picker_Part.Item, 3), "Up", .Flat, {disabled = at_root, on_click = on_up, user = p})
	ui.breadcrumbs(nav, th, bf.sub(p.id, Picker_Part.Breadcrumb), parts, &p.crumb, {on_click = on_crumb, user = p, disabled = at_root})
	for shortcut, i in p.shortcuts {
		ctx := bf.frame_new(nav.ui, Shortcut_Ctx)
		ctx^ = {{p, i}, p.generation}
		ui.button(nav, th, bf.sub(p.id, Picker_Part.Item, u64(100+i)), shortcut.label, .Ghost, {on_click = on_shortcut, user = ctx})
	}
	if p.error != "" do ui.status_banner(body, th, .Danger, p.error)
	if p.truncated do ui.status_banner(body, th, .Warning, "Some entries were hidden")
	enabled := !p.pending && p.mode != .Open_File
	if p.pending {
		ui.empty_state(body, th, "Loading folder")
	} else {
		visible: []int
		count := len(p.entries)
		if !identity_rows(p) {
			visible = bf.frame_slice(body.ui, int, count)
			count = 0
			for e, i in p.entries do if filtered(p, e) {
				visible[count] = i
				count += 1
			}
			visible = visible[:count]
		}
		rows := Row_Ctx{p, th, visible, p.generation}
		enabled = choose_enabled_at(p, row_source(&rows, p.selected))
		if count == 0 {
			ui.empty_state(body, th, "Folder is empty")
		} else {
			ctx := bf.frame_new(body.ui, Row_Ctx)
			ctx^ = rows
			list_id := bf.sub(p.id, Picker_Part.List)
			ui.list_view(body, th, list_id, count, row_render,
				{height = max(0, list_height), user = ctx, cursor = &p.selected, activate = row_activate, revision = row_revision})
		}
	}
	ui.button(footer, th, bf.sub(p.id, Picker_Part.Item, 5), "Cancel", .Flat, {on_click = on_cancel, user = actions})
	ui.button(footer, th, bf.sub(p.id, Picker_Part.Item, 6), "Choose", .Filled, {disabled = !enabled, on_click = on_choose, user = actions})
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

Nav_Ctx :: struct { picker: ^Picker, index: int }
// generation guards queued activations and renders that outlive the listing they were built from.
Row_Ctx :: struct { picker: ^Picker, theme: ui.Theme, visible: []int, generation: u64 }
@(private) Footer_Ctx :: struct { picker: ^Picker, generation: u64, ui: ^bf.UI }
@(private) Shortcut_Ctx :: struct { using nav: Nav_Ctx, generation: u64 }

@(private) on_up :: proc(user: rawptr, _: u64) {
	p := cast(^Picker)user
	if !p.open do return
	path := edit.value(&p.path)
	parent := parent_path(path)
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
	if !p.open || p.pending || c.generation != p.generation do return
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
	path := edit.value(&p.path)
	parts := path_parts(path, context.temp_allocator)
	if p.crumb < 0 || p.crumb >= len(parts) do return
	sep := "\\" if strings.contains(path, "\\") else "/"
	selected := parts[:p.crumb+1]
	joined: string
	last := selected[0][len(selected[0]) - 1]
	if last == '/' || last == '\\' {
		rest, _ := strings.join(selected[1:], sep, context.temp_allocator)
		joined, _ = strings.concatenate({selected[0], rest}, context.temp_allocator)
	} else { joined, _ = strings.join(selected, sep, context.temp_allocator) }
	navigate(p, joined)
}

@(private) row_source :: proc(ctx: ^Row_Ctx, index: int) -> int {
	if ctx.picker.pending || ctx.generation != ctx.picker.generation do return -1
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
	th := &ctx.theme
	fg := th.colors.text
	return bf.hash_values(ctx.generation, source, ctx.picker.entries[source].name, th.density, th.space.md,
		th.space.xs, th.radii.small, th.font.body, fg.r, fg.g, fg.b, fg.a)
}

@(private) row_render :: proc(row: bf.Element, index: int, user: rawptr) {
	ctx := cast(^Row_Ctx)user
	if source := row_source(ctx, index); source >= 0 do ui.list_tile(row, ctx.theme, 0, ctx.picker.entries[source].name)
}

@(private) row_activate :: proc(user: rawptr, index: int) {
	ctx := cast(^Row_Ctx)user
	p := ctx.picker
	if !p.open do return
	source := row_source(ctx, index)
	if source < 0 do return
	p.selected = index
	e := p.entries[source]
	if e.is_dir { navigate(p, e.path) } else if p.mode == .Open_File { choose(p) }
}

@(private) os_start :: proc(_: rawptr, dir: string, a: runtime.Allocator, show_hidden: bool) -> (u64, bool) {
	job, err := new(OS_Result, a)
	if err != nil do return 0, false
	job.allocator = a
	defer job.result.path, _ = strings.clone(dir, a)
	token := u64(uintptr(rawptr(job)))
	infos, read_err := os.read_all_directory_by_path(dir, a)
	defer os.file_info_slice_delete(infos, a)
	if read_err != nil {
		job.result.error, _ = strings.clone(os.error_string(read_err), a)
		return token, true
	}
	count := 0
	for info in infos {
		if !os_entry_visible(info.name, show_hidden) do continue
		if count == MAX_ENTRIES { job.result.truncated = true; break }
		count += 1
	}
	if count == 0 do return token, true
	entries, alloc_err := make([]Entry, count, a)
	if alloc_err != nil {
		job.result.error, _ = strings.clone("Out of memory", a)
		return token, true
	}
	at := 0
	for &info in infos {
		if at == len(entries) do break
		if !os_entry_visible(info.name, show_hidden) do continue
		name, _ := strings.clone(info.name, a)
		directory := info.type == .Directory || (info.type == .Symlink && is_dir(info.fullpath))
		entries[at] = {name, info.fullpath, directory, info.size}
		info.fullpath = "" // Ownership moved to entries.
		at += 1
	}
	job.result.entries = entries
	slice.sort_by(job.result.entries, proc(a, b: Entry) -> bool {
		return a.is_dir if a.is_dir != b.is_dir else name_compare_fold(a.name, b.name) < 0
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

@(private) result_destroy :: proc(r: List_Result, allocator: runtime.Allocator) {
	entries_destroy(r.entries, allocator)
	delete(r.path, allocator)
	delete(r.error, allocator)
}
