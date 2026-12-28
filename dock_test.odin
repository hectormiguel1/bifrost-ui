package ui

import bf "bifrost:."
import "core:testing"

Dock_Test_Changes :: struct {
	closed: string,
	pinned: string,
}

dock_test_change :: proc(user: rawptr, change: Dock_Change, key: string) {
	x := cast(^Dock_Test_Changes)user
	if change == .Close do x.closed = key
	if change == .Pin do x.pinned = key
}

dock_test_build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^string, changes: ^Dock_Test_Changes) {
	page := test_page(gui)
	document_tabs(page, dark_theme(), 80, docs, 0, active, {on_change = dock_test_change, user = changes})
	bf.finish(gui)
}

@(test)
document_tabs_selects_pins_and_closes_by_stable_key :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "alpha", title = "Alpha", pane = 0}, {key = "beta", title = "Beta", pane = 0, dirty = true}}
	active := "alpha"
	changes: Dock_Test_Changes
	dock_test_build(&gui, docs, &active, &changes)
	beta_id := bf.sub(bf.sub(80, Part.Item), "beta")
	beta_rect := rect_of(&gui, beta_id)
	click_at(&gui, beta_rect.x + 4, beta_rect.y + beta_rect.h/2)
	testing.expect_value(t, active, "beta")
	dock_test_build(&gui, docs, &active, &changes)
	click(&gui, bf.sub(bf.sub(80, Part.Close), "beta"))
	testing.expect_value(t, changes.closed, "beta")
	dock_test_build(&gui, docs, &active, &changes)
	pin_id := bf.sub(bf.sub(80, Part.Action), bf.sub(bf.sub(80, Part.Item), "alpha"))
	click(&gui, pin_id)
	testing.expect(t, docs[0].pinned)
	testing.expect_value(t, changes.pinned, "alpha")
}

@(test)
dock_area_moves_a_tab_between_panes_with_pointer_events :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "one", title = "One", pane = 0}, {key = "two", title = "Two", pane = 1}}
	active := [2]string{"one", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), dark_theme(), 90, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	from := rect_of(&gui, bf.sub(bf.sub(bf.sub(90, Part.Item, 0), Part.Item), "one"))
	to := rect_of(&gui, bf.sub(bf.sub(bf.sub(90, Part.Item, 1), Part.Item), "two"))
	start_x, start_y := from.x + 4, from.y + from.h / 2
	end_x := to.x + to.w / 4
	point(&gui, .Down, start_x, start_y)
	tab_id := bf.sub(bf.sub(bf.sub(90, Part.Item, 0), Part.Item), "one")
	testing.expect(t, bf.captured(&gui, tab_id))
	build(&gui, docs, &active)
	point(&gui, .Move, end_x, start_y)
	build(&gui, docs, &active)
	point(&gui, .Up, end_x, start_y)
	testing.expect_value(t, docs[0].key, "one")
	testing.expect_value(t, docs[0].pane, 1)
	testing.expect_value(t, docs[1].key, "two")
	testing.expect_value(t, docs[1].pane, 1)
	testing.expect_value(t, active[1], "one")
	testing.expect_value(t, active[0], "")
	state := bf.kept(&gui, bf.sub(90, Part.Action), Dock_State)
	testing.expect(t, state != nil && !state.drag_active && !state.drag_moved)
}

@(test)
dock_click_selects_without_reordering :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "a", title = "A", pane = 0}, {key = "b", title = "B", pane = 0}, {key = "c", title = "C", pane = 0}}
	active := [2]string{"a", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), dark_theme(), 91, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	tab_id := bf.sub(bf.sub(bf.sub(91, Part.Item, 0), Part.Item), "c")
	r := rect_of(&gui, tab_id)
	x, y := r.x + 4, r.y + r.h/2
	point(&gui, .Move, x, y)
	point(&gui, .Down, x, y)
	build(&gui, docs, &active)
	state := bf.kept(&gui, bf.sub(91, Part.Action), Dock_State)
	testing.expect(t, state != nil && state.drag_active && !state.drag_moved)
	point(&gui, .Up, x, y)
	testing.expect_value(t, docs[0].key, "a")
	testing.expect_value(t, docs[1].key, "b")
	testing.expect_value(t, docs[2].key, "c")
	testing.expect_value(t, active[0], "c")
}

@(test)
dock_drag_clears_when_capture_lost_between_frames :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "a", title = "A", pane = 0}, {key = "b", title = "B", pane = 0}}
	active := [2]string{"a", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), dark_theme(), 92, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	r := rect_of(&gui, bf.sub(bf.sub(bf.sub(92, Part.Item, 0), Part.Item), "a"))
	x, y := r.x + 4, r.y + r.h/2
	point(&gui, .Move, x, y)
	point(&gui, .Down, x, y)
	tab_id := bf.sub(bf.sub(bf.sub(92, Part.Item, 0), Part.Item), "a")
	testing.expect(t, bf.captured(&gui, tab_id))
	bf.dispatch(&gui, {kind = .Blur})
	build(&gui, docs, &active)
	state := bf.kept(&gui, bf.sub(92, Part.Action), Dock_State)
	testing.expect(t, state != nil && !state.drag_active && !state.drag_moved)
	testing.expect_value(t, docs[0].key, "a")
	testing.expect_value(t, docs[1].key, "b")
}

@(test)
dock_keyboard_navigates_and_nudges_selecting_moved_tab :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{
		{key = "a", title = "A", pane = 0},
		{key = "b", title = "B", pane = 0},
		{key = "c", title = "C", pane = 0},
	}
	active := [2]string{"a", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), dark_theme(), 93, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	testing.expect(t, bf.focus(&gui, bf.sub(bf.sub(bf.sub(93, Part.Item, 0), Part.Item), "a")))
	key(&gui, .Right)
	testing.expect_value(t, active[0], "b")
	key(&gui, .Left)
	testing.expect_value(t, active[0], "a")
	key(&gui, .Left)
	testing.expect_value(t, active[0], "c")
	key(&gui, .Home)
	testing.expect_value(t, active[0], "a")
	key(&gui, .End)
	testing.expect_value(t, active[0], "c")
	active[0] = "a"
	key(&gui, .Left, shift = true, ctrl = true)
	testing.expect_value(t, active[0], "c")
	testing.expect_value(t, docs[0].key, "a")
	testing.expect_value(t, docs[1].key, "c")
	testing.expect_value(t, docs[2].key, "b")
	testing.expect_value(t, bf.focused(&gui), bf.sub(bf.sub(bf.sub(93, Part.Item, 0), Part.Item), "c"))
}

@(test)
dock_nudge_moves_in_direction_and_respects_pinned_section :: proc(t: ^testing.T) {
	docs := []Dock_Document{
		{key = "pinned", pane = 0, pinned = true},
		{key = "a", pane = 0},
		{key = "b", pane = 0},
	}
	dock_nudge(docs, "b", 0, true)
	testing.expect_value(t, docs[0].key, "pinned")
	testing.expect_value(t, docs[1].key, "b")
	testing.expect_value(t, docs[2].key, "a")
	dock_nudge(docs, "b", 0, true)
	testing.expect_value(t, docs[0].key, "pinned")
	testing.expect_value(t, docs[1].key, "b")
	dock_nudge(docs, "b", 0, false)
	testing.expect_value(t, docs[1].key, "a")
	testing.expect_value(t, docs[2].key, "b")
	dock_nudge(docs, "a", 0, false)
	testing.expect_value(t, docs[1].key, "b")
	testing.expect_value(t, docs[2].key, "a")
	dock_nudge(docs, "pinned", 0, false)
	testing.expect_value(t, docs[0].key, "pinned")
	testing.expect_value(t, docs[1].key, "b")
}
