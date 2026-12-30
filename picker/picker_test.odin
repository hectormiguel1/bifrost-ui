#+build !js
package picker

import "core:testing"
import "core:fmt"
import "core:mem"
import "core:time"
import "core:strings"
import "base:runtime"
import bf "bifrost:."
import "core:os"
import "../core"
import "../overlays"
import "bifrost:edit"
import "bifrost:input"

Mock :: struct { next, pending, ready_token, cancelled: u64, dir: string, result: List_Result, allocator: runtime.Allocator }
Result_Log :: struct { called: bool, accepted: bool }
record_result :: proc(user: rawptr, result: Result) { x := cast(^Result_Log)user; x.called, x.accepted = true, result.accepted }
Reopen_Log :: struct { picker: ^Picker, called: bool }
reopen_result :: proc(user: rawptr, result: Result) { x := cast(^Reopen_Log)user; x.called = result.accepted; open(x.picker, "/", .Directory) }

mock_start :: proc(user: rawptr, dir: string, allocator: runtime.Allocator, _: bool) -> (u64, bool) {
	m := cast(^Mock)user
	m.next += 1
	m.pending, m.dir = m.next, dir
	m.allocator = allocator
	return m.pending, true
}

mock_poll :: proc(user: rawptr, token: u64) -> (List_Result, bool) {
	m := cast(^Mock)user
	if token != m.pending { return {}, false }
	if token != m.ready_token do return {}, false
	return m.result, true
}

mock_cancel :: proc(user: rawptr, token: u64) { m := cast(^Mock)user; m.cancelled = token }

owned_entry :: proc(a: runtime.Allocator, name, path: string, dir: bool) -> Entry {
	n, _ := strings.clone(name, a)
	p, _ := strings.clone(path, a)
	return {n, p, dir, 0}
}

@(test)
async_navigation_filter_and_stale_result :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 44, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/root", .Open_File, {".dat"})
	first := p.token
	navigate(&p, "/other")
	testing.expect_value(t, m.cancelled, first)
	owned_path, _ := strings.clone("/other", p.allocator)
	m.result = {path = owned_path, entries = make([]Entry, 3, p.allocator)}
	m.result.truncated = true
	m.result.entries[0] = owned_entry(p.allocator, "child", "/root/child", true)
	m.result.entries[1] = owned_entry(p.allocator, "a.dat", "/root/a.dat", false)
	m.result.entries[2] = owned_entry(p.allocator, "a.txt", "/root/a.txt", false)
	land_listing(&m, &p)
	testing.expect_value(t, len(p.entries), 3)
	testing.expect(t, p.truncated, "truncated lister result reaches picker")
	testing.expect(t, filtered(&p, p.entries[0]), "folders remain visible")
	testing.expect(t, filtered(&p, p.entries[1]), "matching suffix")
	testing.expect(t, !filtered(&p, p.entries[2]), "nonmatching suffix")
	navigate(&p, "/root/child")
	first = p.token
	old := p.active_generation
	p.active_generation = old - 1
	owned_path, _ = strings.clone("/root/child", p.allocator)
	m.result = {path = owned_path, entries = make([]Entry, 1, p.allocator)}
	m.result.entries[0] = owned_entry(p.allocator, "stale", "/root/child/stale", false)
	land_listing(&m, &p)
	testing.expect_value(t, len(p.entries), 0)
	_ = first
}

@(test)
allocator_filter_selection_and_retirement :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 52, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	f := ".dat"
	s := Shortcut{"Temp", "/tmp"}
	open(&p, "/tmp", .Directory, {f}, {s})
	testing.expect(t, m.allocator == p.allocator, "lister receives picker allocator")
	owned := owned_entry(p.allocator, "old", "/tmp/old", false)
	p.entries = make([]Entry, 1, p.allocator)
	p.entries[0] = owned
	testing.expect(t, !filtered(&p, p.entries[0]), "directory mode hides files")
	request(&p)
	testing.expect_value(t, len(p.retired), 1)
	retire_release(&p)
	testing.expect_value(t, len(p.retired), 0)
}

@(test)
roots_and_breadcrumb_click_navigation :: proc(t: ^testing.T) {
	parts := path_parts("/home/alice", context.temp_allocator)
	testing.expect_value(t, parts[0], "/")
	testing.expect_value(t, len(parts), 3)
	win := path_parts("C:\\Users\\name", context.temp_allocator)
	testing.expect_value(t, win[0], "C:\\")
	unc := path_parts("\\\\server\\share\\dir", context.temp_allocator)
	testing.expect_value(t, unc[0], "\\\\server\\share\\")
	root, derr := os.make_directory_temp("", "bifrost-picker-crumb-*", context.temp_allocator)
	testing.expect(t, derr == nil)
	defer os.remove_all(root)
	mid, _ := strings.concatenate({root, "/alpha"}, context.temp_allocator)
	leaf, _ := strings.concatenate({mid, "/beta"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(leaf) == nil)
	gui: bf.UI
	testing.expect(t, bf.init(&gui))
	defer bf.destroy(&gui)
	m: Mock
	p: Picker
	init(&p, 53, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, leaf, .Directory)
	set_error(&p, "stale error")
	page := overlays.layers(bf.begin(&gui, 1000, 600))
	card_view(page, &p, core.dark_theme())
	bf.finish(&gui)
	found := false
	target: bf.Rect
	for item, idx in gui.items {
		if item.value == "alpha" {
			cur := idx
			for cur >= 0 {
				if gui.items[cur].style.id != 0 {
					target = gui.nodes[cur].bounds
					found = true
					break
				}
				cur = gui.nodes[cur].parent
			}
			if found do break
		}
	}
	testing.expect(t, found, "breadcrumb 'alpha' button was built")
	cx, cy := target.x + target.w / 2, target.y + target.h / 2
	bf.dispatch(&gui, {kind = .Move, x = cx, y = cy})
	bf.dispatch(&gui, {kind = .Down, button = .Primary, x = cx, y = cy})
	bf.dispatch(&gui, {kind = .Up, button = .Primary, x = cx, y = cy})
	testing.expect_value(t, m.dir, mid)
	testing.expect_value(t, len(p.retired_errors), 1)
	retire_release(&p)
	testing.expect_value(t, len(p.retired_errors), 0)
	old := m.dir
	on_up(&p, 0)
	testing.expect(t, m.dir != old, "Up navigates to parent")
}

@(test)
save_validation_and_open_match :: proc(t: ^testing.T) {
	testing.expect(t, !valid_filename("."), "dot name rejected")
	testing.expect(t, !valid_filename("bad:name"), "reserved punctuation rejected")
	testing.expect(t, !valid_filename("trailing."), "trailing dot rejected")
	testing.expect(t, !valid_filename("bad\x1fname"), "control character rejected")
	if ODIN_OS == .Windows {
		testing.expect(t, !valid_filename("CON.txt"), "Windows device name rejected")
		testing.expect(t, !valid_filename("CON .txt"), "padded Windows device name rejected")
	}
	testing.expect(t, filename_equal("A.DAT", "a.dat") == (ODIN_OS == .Windows), "platform filename comparison")
	p: Picker
	init(&p, 56)
	defer destroy(&p)
	open(&p, "/", .Open_File)
	p.entries = make([]Entry, 2, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "folder", "/folder", true)
	p.entries[1] = owned_entry(p.allocator, "item.dat", "/item.dat", false)
	p.selected = 0
	testing.expect(t, !choose_enabled(&p), "folder selection cannot choose an open file")
	p.selected = 1
	testing.expect(t, choose_enabled(&p), "file selection enables Choose")
}

@(test)
choose_closes_before_callback_and_cancels :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 54, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/busy", .Directory)
	token := p.token
	choose(&p)
	testing.expect_value(t, m.cancelled, token)
	testing.expect(t, !p.open, "choose closes first")
}

@(test)
start_path_resolution_and_standard_places :: proc(t: ^testing.T) {
	path := "/tmp/no-such-picker/item.dat"
	places := os_places(context.temp_allocator)
	testing.expect(t, len(places) > 0, "standard places available")
	resolved := resolve_start(path, places)
	testing.expect_value(t, resolved, "/tmp")
}

@(test)
direct_path_keeps_missing_absolute_folder :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 47, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	path := "/bundle/virtual-only/levels"
	shortcuts := [1]Shortcut{{"Home", "/fallback"}}
	open(&p, path, .Save_File, shortcuts = shortcuts[:], direct_path = true)
	testing.expect_value(t, m.next, u64(1))
	testing.expect_value(t, m.dir, path)
	testing.expect_value(t, edit.value(&p.path), path)
	testing.expect_value(t, edit.value(&p.filename), "")
	testing.expect(t, len(p.history) == 1 && p.history[0] == path, "direct open records the original path as first history entry")
}

@(test)
card_escape_cancels_and_choose_callback_can_reopen :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 55, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	log: Result_Log
	open(&p, "/card", .Directory, user = &log, on_result = record_result)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	root := overlays.layers(bf.begin(&gui, 640, 480))
	card_view(root, &p, core.dark_theme())
	_ = bf.finish(&gui)
	_ = bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 1))
	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	testing.expect(t, !p.open && log.called && !log.accepted, "card Escape closes and reports cancellation")
	reopened: Reopen_Log
	reopened.picker = &p
	open(&p, "/first", .Directory, user = &reopened, on_result = reopen_result)
	choose(&p)
	testing.expect(t, reopened.called && p.open && m.dir == "/", "result callback can reopen picker")
}

@(test)
save_requires_name_and_escape_cancels :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 45, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/tmp", .Save_File)
	choose(&p)
	testing.expect_value(t, p.error, "Enter a file name")
	edit.insert(&p.filename, "../escape")
	choose(&p)
	testing.expect_value(t, p.error, "Enter a valid file name")
	close(&p)
	testing.expect(t, !p.open, "close clears open")
	log: Result_Log
	open(&p, "/busy", .Directory, user = &log, on_result = record_result)
	token := p.token
	on_cancel(&Footer_Ctx{&p, p.generation, nil}, 0)
	testing.expect(t, m.cancelled == token && !p.open && log.called && !log.accepted, "Cancel closes and cancels pending request")
}

@(test)
escape_dispatch_closes_dialog :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 46, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	log: Result_Log
	open(&p, "/", .Directory, user = &log, on_result = record_result)
	token := p.token
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	testing.expect(t, !p.open, "Escape closes the picker")
	keyboard_frame(&gui, &p)
	testing.expect(t, log.called && !log.accepted, "Escape reports cancellation")
	open(&p, "/", .Directory, user = &log, on_result = record_result)
	token = p.token
	keyboard_frame(&gui, &p)
	for kind in ([]input.Kind{.Move, .Down, .Up}) do bf.dispatch(&gui, {kind = kind, x = 1, y = 1})
	testing.expect(t, !p.open, "scrim dismisses picker")
	keyboard_frame(&gui, &p)
	testing.expect(t, m.cancelled == token && log.called && !log.accepted, "scrim closes and cancels pending request")
}

@(test)
default_os_lister_reads_temp_directory :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bifrost-picker-*", context.allocator)
	if !testing.expect_value(t, err, os.ERROR_NONE) do return
	defer delete(dir, context.allocator)
	defer os.remove_all(dir)
	f, ferr := os.create_temp_file(dir, "item-*.dat")
	if !testing.expect_value(t, ferr, os.ERROR_NONE) do return
	os.close(f)
	p: Picker
	init(&p, 47)
	defer destroy(&p)
	open(&p, dir)
	poll(&p)
	testing.expect(t, !p.pending, "synchronous listing completes on poll")
	testing.expect_value(t, len(p.entries), 1)
	testing.expect_value(t, p.entries[0].name[len(p.entries[0].name)-4:], ".dat")
}

@(test)
destroy_cancels_pending_listing :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 48, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	open(&p, "/busy")
	token := p.token
	destroy(&p)
	testing.expect_value(t, m.cancelled, token)
	testing.expect(t, p.lister.start == nil, "destroy clears picker state")
}

@(test)
dispatch_enters_folder_and_navigates_parent :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 49, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/root")
	path, _ := strings.clone("/root", p.allocator)
	m.result = {path = path, entries = make([]Entry, 1, p.allocator)}
	m.result.entries[0] = owned_entry(p.allocator, "sub", "/root/sub", true)
	m.ready_token = p.token
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	list_id := bf.sub(p.id, Picker_Part.List)
	bf.focus(&gui, list_id)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Down})
	bf.dispatch(&gui, {kind = .Key_Down, key = .Enter})
	testing.expect_value(t, m.dir, "/root/sub")
	up_id := bf.sub(p.id, Picker_Part.Item, 3)
	up_rect := bf.bounds({&gui, gui.indices[up_id]})
	for kind in ([]input.Kind{.Move, .Down, .Up}) do bf.dispatch(&gui, {kind = kind, x = up_rect.x + up_rect.w/2, y = up_rect.y + up_rect.h/2})
	testing.expect_value(t, m.dir, "/root")
}

@(test)
double_click_folder_activation_navigates_once :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 57, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/root", .Directory)
	land_listing(&m, &p)
	p.entries = make([]Entry, 1, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "child", "/root/child", true)
	ctx := Row_Ctx{picker = &p, visible = []int{0}, generation = p.generation}
	row_activate(&ctx, 0)
	row_activate(&ctx, 0)
	testing.expect_value(t, m.dir, "/root/child")
	testing.expect_value(t, m.next, 2)
}

@(test)
os_lister_hidden_sort_and_symlink_directories :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bifrost-picker-*", context.allocator)
	if !testing.expect_value(t, err, os.ERROR_NONE) do return
	defer delete(dir, context.allocator)
	defer os.remove_all(dir)
	for pattern in ([]string{"z-*", "a-*", ".hidden-*"}) {
		f, ferr := os.create_temp_file(dir, pattern)
		if !testing.expect_value(t, ferr, os.ERROR_NONE) do return
		os.close(f)
	}
	folder, _ := os.join_path({dir, "folder"}, context.allocator)
	if !testing.expect_value(t, os.make_directory(folder), os.ERROR_NONE) do return
	defer delete(folder, context.allocator)
	if ODIN_OS != .Windows {
		link, _ := os.join_path({dir, "folder-link"}, context.temp_allocator)
		os.symlink(folder, link)
	}
	p: Picker
	init(&p, 58)
	defer destroy(&p)
	token, ok := os_start(nil, dir, p.allocator, false)
	if !testing.expect(t, ok, "OS lister starts") do return
	r, done := os_poll(nil, token)
	testing.expect(t, done, "OS listing completes")
	first_file := -1
	for e, i in r.entries {
		testing.expect(t, e.name[0] != '.', "hidden entry leaked into default listing")
		if !e.is_dir && first_file < 0 do first_file = i
	}
	testing.expect(t, first_file >= 0, "visible files listed")
	if first_file > 0 do testing.expect(t, r.entries[0].is_dir, "directories sort first")
	for e, i in r.entries {
		if e.name == "folder-link" do testing.expect(t, e.is_dir, "directory symlink can be entered")
		if i+1 < len(r.entries) && e.is_dir == r.entries[i+1].is_dir do testing.expect(t, core.fold_compare(e.name, r.entries[i+1].name) <= 0, "entries sort case-insensitively")
	}
	entries_destroy(r.entries, p.allocator)
	delete(r.path, p.allocator)
	delete(r.error, p.allocator)
	token, ok = os_start(nil, dir, p.allocator, true)
	if !testing.expect(t, ok, "hidden OS lister starts") do return
	r, _ = os_poll(nil, token)
	found_hidden := false
	for e in r.entries do if e.name[0] == '.' do found_hidden = true
	testing.expect(t, found_hidden, "show_hidden includes dotfiles")
	entries_destroy(r.entries, p.allocator)
	delete(r.path, p.allocator)
	delete(r.error, p.allocator)
}

@(test)
reopening_a_directory_clears_filename :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bifrost-picker-reopen-*", context.temp_allocator)
	if !testing.expect_value(t, err, os.ERROR_NONE) do return
	defer os.remove_all(dir)
	file, file_err := os.create_temp_file(dir, "item-*.dat")
	if !testing.expect_value(t, file_err, os.ERROR_NONE) do return
	defer os.close(file)
	path := os.name(file)
	_, name := os.split_path(path)
	p: Picker
	init(&p, 60)
	defer destroy(&p)
	open(&p, path, .Open_File)
	testing.expect_value(t, edit.value(&p.filename), name)
	open(&p, dir, .Open_File)
	testing.expect_value(t, edit.value(&p.filename), "")
}

@(test)
hidden_files_only_truncate_when_included :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bifrost-picker-cap-*", context.temp_allocator)
	if !testing.expect_value(t, err, os.ERROR_NONE) do return
	defer os.remove_all(dir)
	for i in 0 ..< MAX_ENTRIES - 1 {
		bg_write_file(t, dir, fmt.tprintf(".hidden-%d", i))
	}
	p: Picker
	init(&p, 95)
	defer destroy(&p)
	log: Result_Log
	open(&p, dir, .Open_File, user = &log, on_result = record_result)
	poll(&p)
	testing.expect(t, !p.truncated && len(p.entries) == 0)
	toggle_hidden(&p)
	poll(&p)
	for n in MAX_ENTRIES-1 ..= MAX_ENTRIES {
		testing.expect_value(t, len(p.entries), n)
		testing.expect(t, !p.truncated)
		bg_write_file(t, dir, fmt.tprintf(".hidden-%d", n))
		refresh(&p)
		poll(&p)
	}
	testing.expect_value(t, p.error, "")
	testing.expect(t, p.truncated)
	testing.expect_value(t, len(p.entries), MAX_ENTRIES)
	// Filesystem order varies. Find a name that was omitted from this snapshot.
	shown := make(map[string]bool, context.temp_allocator)
	for e in p.entries do shown[e.name] = true
	if os.get_env("GALLERY_BENCH", context.temp_allocator) != "" {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, context.allocator)
		defer mem.tracking_allocator_destroy(&track)
		allocator := mem.tracking_allocator(&track)
		start := time.tick_now()
		token, ok := os_start(nil, dir, allocator, true)
		if !testing.expect(t, ok) do return
		listing, _ := os_poll(nil, token)
		elapsed := time.tick_diff(start, time.tick_now())
		fmt.printfln("PICKER,visible=%d,scan_ns=%d,owned_peak_bytes=%d", len(listing.entries), time.duration_nanoseconds(elapsed), track.peak_memory_allocated)
		result_destroy(listing, allocator)
		testing.expect_value(t, len(track.allocation_map), 0)
	}
	for i in 0 ..< MAX_ENTRIES + 1 {
		name := fmt.tprintf(".hidden-%d", i)
		if shown[name] do continue
		set_filename(&p, name)
		testing.expect(t, choose_enabled(&p))
		choose(&p)
		testing.expect(t, log.accepted && !p.open)
		return
	}
	testing.expect(t, false, "Expected one omitted file")
}

@(test)
identity_rows_handle_activation_and_callback_navigation :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	log := Reopen_Log{picker = &p}
	init(&p, 61, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/", .Open_File, user = &log, on_result = reopen_result)
	ctx := Row_Ctx{picker = &p, generation = p.generation}
	testing.expect_value(t, filtered_count(&p), 0)
	row_activate(&ctx, 0)
	testing.expect_value(t, p.selected, -1)

	land_listing(&m, &p)
	p.entries = make([]Entry, 3, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "one.txt", "/one.txt", false)
	p.entries[1] = owned_entry(p.allocator, "child", "/child", true)
	p.entries[2] = owned_entry(p.allocator, "two.dat", "/two.dat", false)
	testing.expect_value(t, filtered_count(&p), 3)
	testing.expect_value(t, source_index(&p, 2), 2)
	for index in ([2]int{-1, 3}) {
		testing.expect_value(t, source_index(&p, index), -1)
		row_activate(&ctx, index)
		testing.expect_value(t, p.selected, -1)
	}
	p.filter = make([]string, 1, p.allocator)
	p.filter[0], _ = strings.clone(".dat", p.allocator)
	testing.expect_value(t, filtered_count(&p), 2)
	testing.expect_value(t, source_index(&p, 0), 1)
	testing.expect_value(t, source_index(&p, 1), 2)
	owned_options_destroy(&p)
	row_activate(&ctx, 1)
	testing.expect_value(t, m.dir, "/child")
	testing.expect_value(t, p.selected, -1)

	land_listing(&m, &p)
	p.entries = make([]Entry, 1, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "two.dat", "/child/two.dat", false)
	ctx = Row_Ctx{picker = &p, generation = p.generation} // navigate bumped the generation
	row_activate(&ctx, 0)
	testing.expect(t, log.called, "unfiltered file selection calls the result handler")
	testing.expect_value(t, m.dir, "/")
	testing.expect_value(t, p.selected, -1)
	testing.expect_value(t, p.mode, Mode.Directory)
}

@(test)
open_file_uses_listed_path_after_path_edit :: proc(t: ^testing.T) {
	p: Picker
	init(&p, 62, {})
	defer destroy(&p)
	name := "item.dat" if ODIN_OS == .Windows else "item:1.dat"
	path, _ := os.join_path({"/A", name}, context.temp_allocator)
	for selected in ([2]int{-1, 0}) {
		result: Result
		open(&p, "/", .Open_File, user = &result, on_result = proc(user: rawptr, r: Result) {
			(cast(^Result)user)^ = r
		})
		edit.select_all(&p.path)
		_ = edit.insert(&p.path, "/B")
		p.entries = make([]Entry, 1, p.allocator)
		p.entries[0] = owned_entry(p.allocator, name, path, false)
		p.selected = selected
		if selected < 0 do _ = edit.insert(&p.filename, name)
		testing.expect(t, choose_enabled(&p))
		choose(&p)
		testing.expect(t, result.accepted)
		testing.expect_value(t, result.path, path)
	}
}

@(test)
save_file_prefers_edited_name :: proc(t: ^testing.T) {
	p: Picker
	init(&p, 63, {})
	defer destroy(&p)
	result: Result
	open(&p, "/tmp", .Save_File, user = &result, on_result = proc(user: rawptr, r: Result) {
		(cast(^Result)user)^ = r
	})
	dir := edit.value(&p.path)
	old_path, _ := os.join_path({dir, "old.dat"}, context.temp_allocator)
	want, _ := os.join_path({dir, "new.dat"}, context.temp_allocator)
	p.entries = make([]Entry, 1, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "old.dat", old_path, false)
	p.selected = 0
	_ = edit.insert(&p.filename, "new.dat")
	choose(&p)
	testing.expect(t, result.accepted)
	testing.expect_value(t, result.path, want)
}

@(test)
card_callbacks_use_caller_data :: proc(t: ^testing.T) {
	p: Picker
	init(&p, 64, {})
	defer destroy(&p)
	open(&p, "/")
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui)) do return
	defer bf.destroy(&gui)
	calls: [3]int
	root := overlays.layers(bf.begin(&gui, 640, 480))
	card_view(root, &p, core.dark_theme(), {
		user = &calls,
		paint = proc(_: bf.Canvas, user: rawptr) { (cast(^[3]int)user)[0] += 1 },
		on_click = proc(user: rawptr, _: u64) { (cast(^[3]int)user)[1] += 1 },
		on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
			if ev.kind == .Key_Down do (cast(^[3]int)user)[2] += 1
			return false
		},
	})
	_ = bf.finish(&gui)
	s := gui.items[gui.indices[p.id]].style
	s.on_click(s.user, p.id)
	_ = bf.focus(&gui, p.id)
	bf.dispatch(&gui, {kind = .Key_Down, key = .F})
	testing.expect_value(t, calls, [3]int{1, 1, 1})
}

@(test)
dismiss_ignores_queued_click_and_restores_focus_once :: proc(t: ^testing.T) {
	for reopen in ([2]bool{false, true}) {
		m: Mock
		p: Picker
		init(&p, 65, {user = &m, start = mock_start, poll = mock_poll})
		defer destroy(&p)
		gui: bf.UI
		if !testing.expect(t, bf.init(&gui)) do return
		defer bf.destroy(&gui)
		state := struct { picker: ^Picker, reopen: bool, calls: int }{&p, reopen, 0}
		shortcuts := [1]Shortcut{{"Shortcut", "/tmp"}}
		open(&p, "/", shortcuts = shortcuts[:], user = &state, on_result = proc(user: rawptr, _: Result) {
			s := cast(^struct { picker: ^Picker, reopen: bool, calls: int })user
			s.calls += 1
			if s.reopen do open(s.picker, "/", shortcuts = {{"New shortcut", "/tmp"}})
		})
		root := overlays.layers(bf.begin(&gui, 640, 480))
		bf.button(root, 7, "Return")
		bf.button(root, 8, "Other")
		card_view(root, &p, core.dark_theme(), return_focus = 7)
		_ = bf.finish(&gui)
		_ = bf.focus(&gui, p.id)
		bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
		requests := m.next
		for part in ([2]u64{100, 6}) {
			id := bf.sub(p.id, Picker_Part.Item, part)
			box := bf.bounds(bf.Element{&gui, gui.indices[id]})
			bf.dispatch(&gui, {kind = .Down, x = box.x + box.w / 2, y = box.y + box.h / 2})
			released := bf.dispatch(&gui, {kind = .Up, x = box.x + box.w / 2, y = box.y + box.h / 2})
			testing.expect_value(t, released.clicked, id)
		}
		testing.expect_value(t, state.calls, 1)
		testing.expect_value(t, m.next, requests)
		testing.expect_value(t, p.open, reopen)

		if reopen do continue
		for id in ([2]u64{7, 8}) {
			root = overlays.layers(bf.begin(&gui, 640, 480))
			bf.button(root, 7, "Return")
			bf.button(root, 8, "Other")
			card_view(root, &p, core.dark_theme(), return_focus = 7)
			_ = bf.finish(&gui)
			testing.expect_value(t, bf.focused(&gui), id)
			_ = bf.focus(&gui, 8)
		}
	}
}

@(test)
filename_enter_opens_the_typed_file_after_row_selection :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 81, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	result: Result
	open(&p, "/root", .Open_File, user = &result, on_result = proc(user: rawptr, r: Result) {
		(cast(^Result)user)^ = r
	})
	m.result.path = strings.clone("/root", p.allocator)
	m.result.entries = make([]Entry, 2, p.allocator)
	m.result.entries[0] = owned_entry(p.allocator, "a", "/root/a", false)
	m.result.entries[1] = owned_entry(p.allocator, "b", "/root/b", false)
	m.ready_token = p.token
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui)) do testing.fail_now(t)
	defer bf.destroy(&gui)
	card_view(overlays.layers(bf.begin(&gui, 800, 600)), &p, core.dark_theme())
	bf.finish(&gui)
	p.selected = 0
	testing.expect(t, bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 2)))
	bf.dispatch(&gui, {kind = .Text, codepoint = 'b'})
	testing.expect_value(t, p.selected, -1)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Enter})
	testing.expect(t, result.accepted)
	testing.expect_value(t, result.path, "/root/b")
}

@(test)
card_title_list_height_and_stale_row_activation :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 91, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/root", .Directory)
	m.result = {path = strings.clone("/root", p.allocator), entries = make([]Entry, 1, p.allocator)}
	m.result.entries[0] = owned_entry(p.allocator, "sub", "/root/sub", true)
	m.ready_token = p.token
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui)) do testing.fail_now(t)
	defer bf.destroy(&gui)
	card_view(overlays.layers(bf.begin(&gui, 800, 600)), &p, core.dark_theme(), title = "Pick folder", list_height = 120)
	bf.finish(&gui)
	titled := false
	for item in gui.items do if item.value == "Pick folder" do titled = true
	testing.expect(t, titled, "custom card title is built")
	list := bf.bounds({&gui, gui.indices[bf.sub(p.id, Picker_Part.List)]})
	testing.expect_value(t, list.h, f32(120))
	card_view(overlays.layers(bf.begin(&gui, 800, 600)), &p, core.dark_theme(), title = "Pick folder", list_height = 120)
	bf.finish(&gui)
	testing.expect(t, gui.layout_cache.replaying, "unchanged file row should replay")


	// A queued activation from a superseded listing must not navigate.
	poll(&p)
	stale := Row_Ctx{&p, core.dark_theme(), []int{0}, p.generation - 1, 0}
	row_activate(&stale, 0)
	testing.expect_value(t, m.dir, "/root")
	current := Row_Ctx{&p, core.dark_theme(), []int{0}, p.generation, 0}
	p.pending = true
	testing.expect_value(t, row_source(&current, 0), -1)
	row_activate(&current, 0)
	testing.expect_value(t, m.dir, "/root")
	p.pending = false
	row_activate(&current, 0)
	testing.expect_value(t, m.dir, "/root/sub")
}

@(test)
enter_in_filename_is_ignored_while_listing_is_pending :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 92, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	result: Result_Log
	open(&p, "/root", .Save_File, user = &result, on_result = record_result)
	edit.destroy(&p.filename)
	p.filename, _ = edit.init("new.txt", p.allocator)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui)) do testing.fail_now(t)
	defer bf.destroy(&gui)
	card_view(overlays.layers(bf.begin(&gui, 800, 600)), &p, core.dark_theme())
	bf.finish(&gui)
	testing.expect(t, p.pending, "listing is still pending")
	testing.expect(t, bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 2)))
	bf.dispatch(&gui, {kind = .Key_Down, key = .Enter})
	testing.expect(t, p.open && !result.called, "Enter while pending keeps the picker open")
	m.result = {path = strings.clone("/root", p.allocator)}
	land_listing(&m, &p)
	choose(&p)
	testing.expect(t, result.accepted, "choose works once the listing lands")
}

@(test)
down_in_path_focuses_list :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 93, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/root", .Directory)
	m.result = {path = strings.clone("/root", p.allocator), entries = make([]Entry, 2, p.allocator)}
	m.result.entries[0] = owned_entry(p.allocator, "a", "/root/a", true)
	m.result.entries[1] = owned_entry(p.allocator, "b", "/root/b", true)
	m.ready_token = p.token
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui)) do testing.fail_now(t)
	defer bf.destroy(&gui)
	card_view(overlays.layers(bf.begin(&gui, 800, 600)), &p, core.dark_theme())
	bf.finish(&gui)
	testing.expect(t, bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 1)))
	bf.dispatch(&gui, {kind = .Key_Down, key = .Down})
	testing.expect_value(t, bf.focused(&gui), bf.sub(p.id, Picker_Part.List))
	testing.expect_value(t, p.selected, 0)
	card_view(overlays.layers(bf.begin(&gui, 800, 600)), &p, core.dark_theme())
	bf.finish(&gui)
	testing.expect_value(t, bf.focused(&gui), bf.sub(p.id, Picker_Part.List))
}
