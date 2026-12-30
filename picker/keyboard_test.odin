#+build !js
package picker

import "core:testing"
import "core:strings"
import bf "bifrost:."
import "bifrost:edit"
import "../core"
import "../overlays"

@(private) keyboard_frame :: proc(gui: ^bf.UI, p: ^Picker) {
	root := overlays.layers(bf.begin(gui, 640, 480))
	view(root, p, core.dark_theme())
	_ = bf.finish(gui)
}

// Lands a listing with folders "alpha" and "sub" on the next frame's poll.
@(private) keyboard_listing :: proc(p: ^Picker, m: ^Mock) {
	path, _ := strings.clone("/", p.allocator)
	m.result = {path = path, entries = make([]Entry, 2, p.allocator)}
	m.result.entries[0] = owned_entry(p.allocator, "alpha", "/alpha", true)
	m.result.entries[1] = owned_entry(p.allocator, "sub", "/sub", true)
	m.ready_token = p.token
}

@(private) keyboard_type :: proc(gui: ^bf.UI, text: string) {
	for r in text do bf.dispatch(gui, {kind = .Text, codepoint = r})
}

@(test)
ctrl_and_super_move_focus_between_path_and_search :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 91, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	path_id := bf.sub(p.id, Picker_Part.Item, 1)
	search_id := bf.sub(p.id, Picker_Part.Item, 10)
	bf.focus(&gui, path_id)
	bf.dispatch(&gui, {kind = .Key_Down, key = .F, ctrl = true})
	testing.expect_value(t, gui.state.focused, search_id)
	bf.dispatch(&gui, {kind = .Key_Down, key = .L, super = true})
	testing.expect_value(t, gui.state.focused, path_id)
	testing.expect(t, p.path.anchor == 0 && p.path.cursor == len(p.path.bytes), "Ctrl+L selects the whole path")
}

@(test)
f5_refreshes_the_listing :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 92, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	first := p.token
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 1))
	bf.dispatch(&gui, {kind = .Key_Down, key = .F5})
	testing.expect_value(t, m.cancelled, first)
	testing.expect(t, p.token != first && p.pending, "F5 starts a new listing")
}

@(test)
alt_up_navigates_to_parent :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 93, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	navigate(&p, "/root/child")
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 1))
	edit.select_all(&p.path)
	keyboard_type(&gui, "/elsewhere/deep")
	testing.expect_value(t, edit.value(&p.path), "/elsewhere/deep")
	bf.dispatch(&gui, {kind = .Key_Down, key = .Up, alt = true})
	testing.expect_value(t, edit.value(&p.path), "/root")
	testing.expect_value(t, m.dir, "/root")
}

@(test)
search_down_selects_first_visible_result :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 94, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	keyboard_listing(&p, &m)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 10))
	keyboard_type(&gui, "sub")
	keyboard_frame(&gui, &p)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Down})
	visible, count := visible_rows(&p)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, visible[0], 1)
	testing.expect_value(t, gui.state.focused, bf.sub(p.id, Picker_Part.List))
	testing.expect_value(t, p.selected, 0)
}

@(test)
search_down_and_enter_are_consumed_without_results :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 95, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	keyboard_listing(&p, &m)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	search_id := bf.sub(p.id, Picker_Part.Item, 10)
	bf.focus(&gui, search_id)
	keyboard_type(&gui, "picker_test.odin")
	keyboard_frame(&gui, &p)
	starts := m.next
	bf.dispatch(&gui, {kind = .Key_Down, key = .Down})
	bf.dispatch(&gui, {kind = .Key_Down, key = .Enter})
	testing.expect_value(t, gui.state.focused, search_id)
	testing.expect_value(t, p.selected, -1)
	testing.expect(t, m.next == starts && p.open, "Enter does not navigate while search has no results")
}

@(test)
search_down_is_consumed_while_listing_is_pending :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 96, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	search_id := bf.sub(p.id, Picker_Part.Item, 10)
	bf.focus(&gui, search_id)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Down})
	testing.expect(t, p.pending, "listing still pending")
	testing.expect_value(t, gui.state.focused, search_id)
}

@(test)
escape_clears_search_then_cancels :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 97, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	log: Result_Log
	open(&p, "/", .Directory, user = &log, on_result = record_result)
	keyboard_listing(&p, &m)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	search_id := bf.sub(p.id, Picker_Part.Item, 10)
	bf.focus(&gui, search_id)
	keyboard_type(&gui, "sub")
	keyboard_frame(&gui, &p)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	testing.expect(t, p.open && len(p.search.bytes) == 0, "first Escape clears the search")
	testing.expect(t, !log.called, "first Escape does not cancel")
	testing.expect_value(t, gui.state.focused, search_id)
	keyboard_frame(&gui, &p)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	testing.expect(t, !p.open && log.called && !log.accepted, "Escape on an empty search cancels")
}

@(test)
backspace_in_list_navigates_to_parent :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 98, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	navigate(&p, "/root/child")
	path, _ := strings.clone("/root/child", p.allocator)
	m.result = {path = path, entries = make([]Entry, 1, p.allocator)}
	m.result.entries[0] = owned_entry(p.allocator, "alpha", "/root/child/alpha", true)
	m.ready_token = p.token
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	bf.focus(&gui, bf.sub(p.id, Picker_Part.List))
	bf.dispatch(&gui, {kind = .Key_Down, key = .Backspace})
	testing.expect_value(t, edit.value(&p.path), "/root")
	testing.expect_value(t, m.dir, "/root")
}

@(test)
backspace_in_text_fields_does_not_navigate_up :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 99, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/", .Open_File)
	navigate(&p, "/root/child")
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	starts := m.next
	for item in ([3]u64{1, 10, 2}) {
		bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, item))
		bf.dispatch(&gui, {kind = .Key_Down, key = .Backspace})
	}
	testing.expect_value(t, m.next, starts)
	testing.expect_value(t, m.dir, "/root/child")
}

@(test)
ctrl_and_super_h_toggle_hidden :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 100, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/")
	keyboard_listing(&p, &m)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	keyboard_frame(&gui, &p)
	first := p.token
	bf.focus(&gui, bf.sub(p.id, Picker_Part.List))
	bf.dispatch(&gui, {kind = .Key_Down, key = .H, ctrl = true})
	testing.expect(t, p.lister.show_hidden, "Ctrl+H enables hidden files")
	testing.expect(t, p.token != first && p.pending, "Ctrl+H refreshes the listing")
	second := p.token
	keyboard_frame(&gui, &p)
	bf.focus(&gui, bf.sub(p.id, Picker_Part.Item, 10))
	bf.dispatch(&gui, {kind = .Key_Down, key = .H, super = true})
	testing.expect(t, !p.lister.show_hidden, "Super+H disables hidden files")
	testing.expect_value(t, m.cancelled, second)
	testing.expect(t, p.token != second && p.pending, "Super+H refreshes the listing")
}
