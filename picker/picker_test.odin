#+build !js
package picker

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import bf "bifrost:."
import "bifrost:edit"
import "../core"
import "../overlays"
import "../testutil"

Mock :: struct {
	next, pending, ready_token, cancelled: u64,
	dir:         string,
	result:      List_Result,
	allocator:   runtime.Allocator,
	parent_buf, join_buf: [128]u8,
	disagree:    bool,
}

Result_Log :: struct { called, accepted: bool }

record_result :: proc(user: rawptr, result: Result) {
	x := cast(^Result_Log)user
	x.called, x.accepted = true, result.accepted
}

store_result :: proc(user: rawptr, result: Result) { (cast(^Result)user)^ = result }

Dismiss_State :: struct {
	picker: ^Picker,
	reopen: bool,
	calls: int,
}

dismiss_result :: proc(user: rawptr, _: Result) {
	s := cast(^Dismiss_State)user
	s.calls += 1
	if s.reopen do open(s.picker, "/", shortcuts = {{"New shortcut", "/tmp"}})
}

mock_start :: proc(user: rawptr, dir: string, allocator: runtime.Allocator, _: bool) -> (u64, bool) {
	m := cast(^Mock)user
	m.next += 1
	m.pending, m.dir = m.next, dir
	m.allocator = allocator
	return m.pending, true
}

mock_poll :: proc(user: rawptr, token: u64) -> (List_Result, bool) {
	m := cast(^Mock)user
	if token == m.pending && token == m.ready_token do return m.result, true
	return {}, false
}

mock_cancel :: proc(user: rawptr, token: u64) { (cast(^Mock)user).cancelled = token }

mock_lister :: proc(m: ^Mock) -> Lister {
	return {user = m, start = mock_start, poll = mock_poll, cancel = mock_cancel}
}

Rig :: struct {
	m: Mock,
	p: Picker,
	gui: bf.UI,
	log: Result_Log,
	result: Result,
}

rig_init :: proc(r: ^Rig, id: u64) { init(&r.p, id, mock_lister(&r.m)) }

rig_gui :: proc(t: ^testing.T, r: ^Rig) {
	if !testing.expect(t, bf.init(&r.gui), "UI init") do testing.fail_now(t)
}

rig_destroy :: proc(r: ^Rig) {
	bf.destroy(&r.gui)
	destroy(&r.p)
}

rig_card :: proc(r: ^Rig, w := f32(800), h := f32(600)) {
	card_view(overlays.layers(bf.begin(&r.gui, w, h)), &r.p, core.dark_theme())
	bf.finish(&r.gui)
}

rig_view :: proc(r: ^Rig) {
	view(overlays.layers(bf.begin(&r.gui, 640, 480)), &r.p, core.dark_theme())
	bf.finish(&r.gui)
}

owned_entry :: proc(a: runtime.Allocator, name, path: string, dir: bool, size: i64 = 0) -> Entry {
	n, _ := strings.clone(name, a)
	p, _ := strings.clone(path, a)
	return {n, p, dir, size}
}

Entry_Spec :: struct {
	name, path: string,
	is_dir: bool,
	size: i64,
}

owned_entries :: proc(a: runtime.Allocator, specs: []Entry_Spec) -> []Entry {
	entries := make([]Entry, len(specs), a)
	for s, i in specs do entries[i] = owned_entry(a, s.name, s.path, s.is_dir, s.size)
	return entries
}

set_entries :: proc(p: ^Picker, specs: []Entry_Spec) {
	retire(&p.retired, p.allocator, &p.entries)
	p.entries = owned_entries(p.allocator, specs)
}

mock_result :: proc(m: ^Mock, p: ^Picker, path: string, specs: []Entry_Spec, truncated := false) {
	cloned, _ := strings.clone(path, p.allocator)
	m.result = {path = cloned, entries = owned_entries(p.allocator, specs), truncated = truncated}
	m.ready_token = p.token
}

temp_dir :: proc(t: ^testing.T, pattern: string) -> string {
	dir, err := os.make_directory_temp("", pattern, context.temp_allocator)
	testing.expect_value(t, err, os.ERROR_NONE)
	return dir
}

styled_bounds_of_value :: proc(gui: ^bf.UI, text: string) -> (bf.Rect, bool) {
	for item, idx in gui.items {
		if item.value != text do continue
		cur := idx
		for cur >= 0 {
			if gui.items[cur].style.id != 0 do return gui.nodes[cur].bounds, true
			cur = gui.nodes[cur].parent
		}
	}
	return {}, false
}

@(test)
async_navigation_filter_and_stale_result :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 44)
	defer rig_destroy(&r)
	open(&r.p, "/root", .Open_File, {".dat"})
	testing.expect(t, r.m.allocator == r.p.allocator, "lister receives picker allocator")
	first := r.p.token
	navigate(&r.p, "/other")
	testing.expect_value(t, r.m.cancelled, first)
	mock_result(&r.m, &r.p, "/other", {
		{"child", "/root/child", true, 0}, {"a.dat", "/root/a.dat", false, 0}, {"a.txt", "/root/a.txt", false, 0},
	}, truncated = true)
	land_listing(&r.m, &r.p)
	testing.expect_value(t, len(r.p.entries), 3)
	testing.expect(t, filtered(&r.p, r.p.entries[0]), "folders remain visible")
	testing.expect(t, filtered(&r.p, r.p.entries[1]), "matching suffix")
	testing.expect(t, !filtered(&r.p, r.p.entries[2]), "nonmatching suffix")
	set_entries(&r.p, {{"folder", "/folder", true, 0}, {"item.dat", "/item.dat", false, 0}})
	r.p.selected = 0
	testing.expect(t, !choose_enabled(&r.p), "folder selection cannot choose an open file")
	r.p.selected = 1
	testing.expect(t, choose_enabled(&r.p), "file selection enables Choose")
	request(&r.p)
	testing.expect_value(t, len(r.p.retired), 2)
	retire_release(&r.p)
	testing.expect_value(t, len(r.p.retired), 0)
	// Stale-generation poll result is discarded.
	navigate(&r.p, "/root/child")
	r.p.active_generation -= 1
	mock_result(&r.m, &r.p, "/root/child", {{"stale", "/root/child/stale", false, 0}})
	land_listing(&r.m, &r.p)
	testing.expect_value(t, len(r.p.entries), 0)
}

@(test)
roots_and_breadcrumb_click_navigation :: proc(t: ^testing.T) {
	parts := path_parts("/home/alice", context.temp_allocator)
	win := path_parts("C:\\Users\\name", context.temp_allocator)
	unc := path_parts("\\\\server\\share\\dir", context.temp_allocator)
	testing.expect(t, len(parts) == 3 && parts[0] == "/" && win[0] == "C:\\" && unc[0] == "\\\\server\\share\\")
	root := temp_dir(t, "bifrost-picker-crumb-*")
	defer os.remove_all(root)
	mid, _ := os.join_path({root, "alpha"}, context.temp_allocator)
	leaf, _ := os.join_path({mid, "beta"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(leaf) == nil)
	r: Rig
	rig_init(&r, 53)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, leaf, .Directory)
	set_error(&r.p, "stale error")
	rig_card(&r, 1000, 600)
	target, _ := styled_bounds_of_value(&r.gui, "alpha")
	testutil.click_at(&r.gui, target.x + target.w / 2, target.y + target.h / 2)
	testing.expect_value(t, r.m.dir, mid)
	testing.expect_value(t, len(r.p.retired_errors), 1)
	retire_release(&r.p)
	testing.expect_value(t, len(r.p.retired_errors), 0)
}

@(test)
card_escape_cancels :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 55)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/card", .Directory, user = &r.log, on_result = record_result)
	rig_card(&r)
	_ = bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 1))
	testutil.key(&r.gui, .Escape)
	testing.expect(t, !r.p.open && r.log.called && !r.log.accepted, "card Escape closes and reports cancellation")
	// Dialog view() dismisses on Escape and scrim click, cancelling pending listing.
	for scrim in ([2]bool{false, true}) {
		r.log = {}
		open(&r.p, "/", .Directory, user = &r.log, on_result = record_result)
		tok := r.p.token
		rig_view(&r)
		if scrim do testutil.click_at(&r.gui, 1, 1)
		else do testutil.key(&r.gui, .Escape)
		testing.expect(t, !r.p.open, "view dismissed")
		rig_view(&r)
		testing.expect(t, r.m.cancelled == tok && r.log.called && !r.log.accepted, "dismiss cancels request")
	}
}

@(test)
save_requires_name_and_escape_cancels :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 45)
	defer rig_destroy(&r)
	open(&r.p, "/tmp", .Save_File)
	choose(&r.p)
	testing.expect_value(t, r.p.error, "Enter a file name")
	edit.insert(&r.p.filename, "../escape")
	choose(&r.p)
	testing.expect_value(t, r.p.error, "Enter a valid file name")
	open(&r.p, "/busy", .Directory, user = &r.log, on_result = record_result)
	token := r.p.token
	on_cancel(&Footer_Ctx{&r.p, r.p.generation, nil}, 0)
	testing.expect(t, r.m.cancelled == token && !r.p.open && r.log.called && !r.log.accepted,
		"Cancel closes and cancels pending request")
	// Destroy cancels a pending listing.
	dm: Mock
	dp: Picker
	init(&dp, 48, mock_lister(&dm))
	open(&dp, "/busy")
	dtok := dp.token
	destroy(&dp)
	testing.expect(t, dm.cancelled == dtok && dp.lister.start == nil, "destroy cancels and clears")
}

@(test)
os_lister_hidden_sort_and_symlink_directories :: proc(t: ^testing.T) {
	dir := temp_dir(t, "bifrost-picker-*")
	defer os.remove_all(dir)
	for pattern in ([]string{"z-*", "a-*", ".hidden-*"}) {
		f, ferr := os.create_temp_file(dir, pattern)
		if !testing.expect_value(t, ferr, os.ERROR_NONE) do return
		os.close(f)
	}
	folder, _ := os.join_path({dir, "folder"}, context.temp_allocator)
	if !testing.expect_value(t, os.make_directory(folder), os.ERROR_NONE) do return
	if ODIN_OS != .Windows {
		link, _ := os.join_path({dir, "folder-link"}, context.temp_allocator)
		os.symlink(folder, link)
	}
	r: Rig
	init(&r.p, 58)
	defer rig_destroy(&r)
	open(&r.p, dir)
	poll(&r.p)
	testing.expect(t, !r.p.pending, "OS listing completes on poll")
	first_file := -1
	for e, i in r.p.entries {
		testing.expect(t, e.name[0] != '.', "hidden entry leaked into default listing")
		if !e.is_dir && first_file < 0 do first_file = i
	}
	testing.expect(t, first_file >= 0, "visible files listed")
	if first_file > 0 do testing.expect(t, r.p.entries[0].is_dir, "directories sort first")
	for e, i in r.p.entries {
		if e.name == "folder-link" do testing.expect(t, e.is_dir, "directory symlink can be entered")
		if i+1 < len(r.p.entries) && e.is_dir == r.p.entries[i+1].is_dir {
			testing.expect(t, core.fold_compare(e.name, r.p.entries[i+1].name) <= 0, "entries sort case-insensitively")
		}
	}
	for e in r.p.entries {
		if e.is_dir do continue
		open(&r.p, e.path, .Open_File)
		testing.expect_value(t, edit.value(&r.p.filename), e.name)
		break
	}
	open(&r.p, dir, .Open_File)
	testing.expect_value(t, edit.value(&r.p.filename), "")
}

@(test)
hidden_files_only_truncate_when_included :: proc(t: ^testing.T) {
	dir := temp_dir(t, "bifrost-picker-cap-*")
	defer os.remove_all(dir)
	for i in 0 ..< MAX_ENTRIES - 1 do bg_write_file(t, dir, fmt.tprintf(".hidden-%d", i))
	r: Rig
	init(&r.p, 95)
	defer rig_destroy(&r)
	open(&r.p, dir, .Open_File, user = &r.log, on_result = record_result)
	poll(&r.p)
	toggle_hidden(&r.p)
	poll(&r.p)
	for n in MAX_ENTRIES-1 ..= MAX_ENTRIES {
		testing.expect_value(t, len(r.p.entries), n)
		bg_write_file(t, dir, fmt.tprintf(".hidden-%d", n))
		refresh(&r.p)
		poll(&r.p)
	}
	testing.expect(t, r.p.truncated)
	testing.expect_value(t, len(r.p.entries), MAX_ENTRIES)
}

@(test)
dismiss_ignores_queued_click_and_restores_focus_once :: proc(t: ^testing.T) {
	for reopen in ([2]bool{false, true}) {
		r: Rig
		rig_init(&r, 65)
		defer rig_destroy(&r)
		rig_gui(t, &r)
		state := Dismiss_State{picker = &r.p, reopen = reopen}
		open(&r.p, "/", shortcuts = {{"Shortcut", "/tmp"}}, user = &state, on_result = dismiss_result)
		dismiss_frame(&r)
		_ = bf.focus(&r.gui, r.p.id)
		bf.dispatch(&r.gui, {kind = .Key_Down, key = .Escape})
		requests := r.m.next
		for part in ([2]u64{100, 6}) {
			id := bf.sub(r.p.id, Picker_Part.Item, part)
			box := bf.bounds(bf.Element{&r.gui, r.gui.indices[id]})
			x, y := box.x + box.w / 2, box.y + box.h / 2
			bf.dispatch(&r.gui, {kind = .Down, x = x, y = y})
			released := bf.dispatch(&r.gui, {kind = .Up, x = x, y = y})
			testing.expect_value(t, released.clicked, id)
		}
		testing.expect_value(t, state.calls, 1)
		testing.expect_value(t, r.m.next, requests)
		testing.expect_value(t, r.p.open, reopen)
		if reopen do continue
		for id in ([2]u64{7, 8}) {
			dismiss_frame(&r)
			testing.expect_value(t, bf.focused(&r.gui), id)
			_ = bf.focus(&r.gui, 8)
		}
	}
}

dismiss_frame :: proc(r: ^Rig) {
	root := overlays.layers(bf.begin(&r.gui, 640, 480))
	bf.button(root, 7, "Return")
	bf.button(root, 8, "Other")
	card_view(root, &r.p, core.dark_theme(), return_focus = 7)
	_ = bf.finish(&r.gui)
}

@(test)
enter_in_filename_is_ignored_while_listing_is_pending :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 92)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/root", .Save_File, user = &r.log, on_result = record_result)
	set_filename(&r.p, "new.txt")
	rig_card(&r)
	testing.expect(t, r.p.pending, "listing is still pending")
	testing.expect(t, bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 2)))
	testutil.key(&r.gui, .Enter)
	testing.expect(t, r.p.open && !r.log.called, "Enter while pending keeps the picker open")
	mock_result(&r.m, &r.p, "/root", {})
	land_listing(&r.m, &r.p)
	choose(&r.p)
	testing.expect(t, r.log.accepted, "choose works once the listing lands")
	r.result = {}
	open(&r.p, "/root", .Open_File, user = &r.result, on_result = store_result)
	mock_result(&r.m, &r.p, "/root", {{"a", "/root/a", false, 0}, {"b", "/root/b", false, 0}})
	rig_card(&r)
	r.p.selected = 0
	testing.expect(t, bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 2)))
	bf.dispatch(&r.gui, {kind = .Text, codepoint = 'b'})
	testing.expect_value(t, r.p.selected, -1)
	testutil.key(&r.gui, .Enter)
	testing.expect(t, r.result.accepted)
	testing.expect_value(t, r.result.path, "/root/b")
	// open_file keeps listed path after path edit; save_file prefers edited filename.
	name := "item.dat" if ODIN_OS == .Windows else "item:1.dat"
	listed, _ := os.join_path({"/A", name}, context.temp_allocator)
	for sel in ([2]int{-1, 0}) {
		r.result = {}
		open(&r.p, "/", .Open_File, user = &r.result, on_result = store_result)
		edit.select_all(&r.p.path)
		_ = edit.insert(&r.p.path, "/B")
		set_entries(&r.p, {{name, listed, false, 0}})
		r.p.selected = sel
		if sel < 0 do _ = edit.insert(&r.p.filename, name)
		testing.expect(t, choose_enabled(&r.p))
		choose(&r.p)
		testing.expect(t, r.result.accepted && r.result.path == listed)
	}
	r.result = {}
	open(&r.p, "/tmp", .Save_File, user = &r.result, on_result = store_result)
	save_dir := edit.value(&r.p.path)
	old_p, _ := os.join_path({save_dir, "old.dat"}, context.temp_allocator)
	want_p, _ := os.join_path({save_dir, "new.dat"}, context.temp_allocator)
	set_entries(&r.p, {{"old.dat", old_p, false, 0}})
	r.p.selected = 0
	_ = edit.insert(&r.p.filename, "new.dat")
	choose(&r.p)
	testing.expect(t, r.result.accepted && r.result.path == want_p)
}

@(test)
stale_row_activation_after_card_frame :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 91)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/root", .Directory)
	mock_result(&r.m, &r.p, "/root", {{"sub", "/root/sub", true, 0}})
	rig_card(&r)
	stale := Row_Ctx{&r.p, core.dark_theme(), []int{0}, r.p.generation - 1, 0}
	row_activate(&stale, 0)
	testing.expect_value(t, r.m.dir, "/root")
	current := Row_Ctx{&r.p, core.dark_theme(), []int{0}, r.p.generation, 0}
	r.p.pending = true
	testing.expect_value(t, row_source(&current, 0), -1)
	row_activate(&current, 0)
	testing.expect_value(t, r.m.dir, "/root")
	r.p.pending = false
	row_activate(&current, 0)
	testing.expect_value(t, r.m.dir, "/root/sub")
	starts := r.m.next
	row_activate(&current, 0)
	testing.expect(t, r.m.dir == "/root/sub" && r.m.next == starts, "double-click activates folder once")
}

@(test)
card_callbacks_use_caller_data :: proc(t: ^testing.T) {
	r: Rig
	init(&r.p, 64, {})
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/")
	calls: [3]int
	root := overlays.layers(bf.begin(&r.gui, 640, 480))
	card_view(root, &r.p, core.dark_theme(), {
		user = &calls,
		paint = proc(_: bf.Canvas, user: rawptr) { (cast(^[3]int)user)[0] += 1 },
		on_click = proc(user: rawptr, _: u64) { (cast(^[3]int)user)[1] += 1 },
		on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
			if ev.kind == .Key_Down do (cast(^[3]int)user)[2] += 1
			return false
		},
	})
	_ = bf.finish(&r.gui)
	s := r.gui.items[r.gui.indices[r.p.id]].style
	s.on_click(s.user, r.p.id)
	_ = bf.focus(&r.gui, r.p.id)
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .F})
	testing.expect_value(t, calls, [3]int{1, 1, 1})
}

