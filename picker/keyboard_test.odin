#+build !js
package picker

import "core:testing"
import bf "bifrost:."
import "bifrost:edit"

keyboard_frame :: proc(r: ^Rig) { rig_view(r) }

keyboard_listing :: proc(r: ^Rig) {
	mock_result(&r.m, &r.p, "/", {{"alpha", "/alpha", true, 0}, {"sub", "/sub", true, 0}})
}

keyboard_type :: proc(gui: ^bf.UI, text: string) {
	for c in text do bf.dispatch(gui, {kind = .Text, codepoint = c})
}

@(test)
ctrl_move_focus_between_path_and_search :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 91)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/")
	keyboard_frame(&r)
	path_id := bf.sub(r.p.id, Picker_Part.Item, 1)
	search_id := bf.sub(r.p.id, Picker_Part.Item, 10)
	bf.focus(&r.gui, path_id)
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .F, ctrl = true})
	testing.expect_value(t, r.gui.state.focused, search_id)
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .L, ctrl = true})
	testing.expect_value(t, r.gui.state.focused, path_id)
	testing.expect(t, r.p.path.anchor == 0 && r.p.path.cursor == len(r.p.path.bytes), "Ctrl+L selects the whole path")
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .F, ctrl = true})
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .L, super = true})
	testing.expect_value(t, r.gui.state.focused, path_id)
}

@(test)
search_down_selects_first_visible_result :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 94)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/", .Directory, user = &r.log, on_result = record_result)
	keyboard_frame(&r)
	search_id := bf.sub(r.p.id, Picker_Part.Item, 10)
	bf.focus(&r.gui, search_id)
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Down})
	testing.expect(t, r.p.pending && r.gui.state.focused == search_id, "Down consumed while pending")
	keyboard_listing(&r)
	keyboard_frame(&r)
	bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 1))
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Down})
	testing.expect(t, r.gui.state.focused == bf.sub(r.p.id, Picker_Part.List) && r.p.selected == 0, "path Down")
	bf.focus(&r.gui, search_id)
	keyboard_type(&r.gui, "sub")
	keyboard_frame(&r)
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Down})
	testing.expect_value(t, r.gui.state.focused, bf.sub(r.p.id, Picker_Part.List))
	testing.expect_value(t, r.p.selected, 0)
	bf.focus(&r.gui, search_id)
	edit.select_all(&r.p.search)
	keyboard_type(&r.gui, "zzz-no-match")
	keyboard_frame(&r)
	bf.focus(&r.gui, search_id)
	starts := r.m.next
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Down})
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Enter})
	testing.expect_value(t, r.gui.state.focused, search_id)
	testing.expect(t, r.m.next == starts && r.p.open, "Enter does not navigate while search has no results")
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Escape})
	testing.expect(t, r.p.open && len(r.p.search.bytes) == 0, "first Escape clears the search")
	testing.expect(t, !r.log.called, "first Escape does not cancel")
	testing.expect_value(t, r.gui.state.focused, search_id)
	keyboard_frame(&r)
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Escape})
	testing.expect(t, !r.p.open && r.log.called && !r.log.accepted, "Escape on an empty search cancels")
}

@(test)
refresh_parent_and_edit_keys :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 100)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/")
	navigate(&r.p, "/root/child")
	keyboard_frame(&r)
	first := r.p.token
	bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 1))
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .F5})
	testing.expect_value(t, r.m.cancelled, first)
	testing.expect(t, r.p.token != first && r.p.pending, "F5 starts a new listing")
	mock_result(&r.m, &r.p, "/root/child", {{"alpha", "/root/child/alpha", true, 0}})
	keyboard_frame(&r)
	second := r.p.token
	bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.List))
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .H, ctrl = true})
	testing.expect(t, r.p.lister.show_hidden, "Ctrl+H enables hidden files")
	testing.expect(t, r.p.token != second && r.p.pending, "Ctrl+H refreshes the listing")
	third := r.p.token
	keyboard_frame(&r)
	bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 10))
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .H, super = true})
	testing.expect(t, !r.p.lister.show_hidden && r.m.cancelled == third && r.p.token != third && r.p.pending)
	keyboard_frame(&r)
	bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 1))
	edit.select_all(&r.p.path)
	keyboard_type(&r.gui, "/elsewhere/deep")
	testing.expect_value(t, edit.value(&r.p.path), "/elsewhere/deep")
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Up, alt = true})
	testing.expect_value(t, edit.value(&r.p.path), "/root")
	testing.expect_value(t, r.m.dir, "/root")
	keyboard_frame(&r)
	starts := r.m.next
	for item in ([3]u64{1, 10, 2}) {
		bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.Item, item))
		bf.dispatch(&r.gui, {kind = .Key_Down, key = .Backspace})
	}
	testing.expect_value(t, r.m.next, starts)
	testing.expect_value(t, r.m.dir, "/root")
	navigate(&r.p, "/root/child")
	mock_result(&r.m, &r.p, "/root/child", {{"alpha", "/root/child/alpha", true, 0}})
	keyboard_frame(&r)
	bf.focus(&r.gui, bf.sub(r.p.id, Picker_Part.List))
	bf.dispatch(&r.gui, {kind = .Key_Down, key = .Backspace})
	testing.expect_value(t, edit.value(&r.p.path), "/root")
	testing.expect_value(t, r.m.dir, "/root")
}
