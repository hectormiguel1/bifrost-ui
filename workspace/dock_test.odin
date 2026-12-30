#+build !js
package workspace

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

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
	document_tabs(page, core.dark_theme(), 80, docs, 0, active, {on_change = dock_test_change, user = changes})
	bf.finish(gui)
}

@(test)
document_tabs_selects_pins_and_closes_by_stable_key :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "alpha", title = "Alpha", pane = 0}, {key = "beta", title = "Beta", pane = 0, dirty = true}}
	active := "alpha"
	changes: Dock_Test_Changes
	dock_test_build(&gui, docs, &active, &changes)
	beta_id := bf.sub(bf.sub(80, core.Part.Item), "beta")
	beta_rect := testutil.rect_of(&gui, beta_id)
	testutil.click_at(&gui, beta_rect.x + 4, beta_rect.y + beta_rect.h/2)
	testing.expect_value(t, active, "beta")
	dock_test_build(&gui, docs, &active, &changes)
	testutil.click(&gui, bf.sub(bf.sub(80, core.Part.Close), "beta"))
	testing.expect_value(t, changes.closed, "beta")
	dock_test_build(&gui, docs, &active, &changes)
	pin_id := bf.sub(bf.sub(80, core.Part.Action), bf.sub(bf.sub(80, core.Part.Item), "alpha"))
	testutil.click(&gui, pin_id)
	testing.expect(t, docs[0].pinned)
	testing.expect_value(t, changes.pinned, "alpha")
}

@(test)
dock_area_moves_a_tab_between_panes_with_pointer_events :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "one", title = "One", pane = 0}, {key = "two", title = "Two", pane = 1}}
	active := [2]string{"one", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), core.dark_theme(), 90, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	from := testutil.rect_of(&gui, bf.sub(bf.sub(bf.sub(90, core.Part.Item, 0), core.Part.Item), "one"))
	to := testutil.rect_of(&gui, bf.sub(bf.sub(bf.sub(90, core.Part.Item, 1), core.Part.Item), "two"))
	start_x, start_y := from.x + 4, from.y + from.h / 2
	end_x := to.x + to.w / 4
	testutil.point(&gui, .Down, start_x, start_y)
	tab_id := bf.sub(bf.sub(bf.sub(90, core.Part.Item, 0), core.Part.Item), "one")
	testing.expect(t, bf.captured(&gui, tab_id))
	build(&gui, docs, &active)
	testutil.point(&gui, .Move, end_x, start_y)
	build(&gui, docs, &active)
	testutil.point(&gui, .Up, end_x, start_y)
	testing.expect_value(t, docs[0].key, "one")
	testing.expect_value(t, docs[0].pane, 1)
	testing.expect_value(t, docs[1].key, "two")
	testing.expect_value(t, docs[1].pane, 1)
	testing.expect_value(t, active[1], "one")
	testing.expect_value(t, active[0], "")
	state := bf.kept(&gui, bf.sub(90, core.Part.Action), Dock_State)
	testing.expect(t, state != nil && !state.drag_active && !state.drag_moved)
}

@(test)
dock_click_selects_without_reordering :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "a", title = "A", pane = 0}, {key = "b", title = "B", pane = 0}, {key = "c", title = "C", pane = 0}}
	active := [2]string{"a", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), core.dark_theme(), 91, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	tab_id := bf.sub(bf.sub(bf.sub(91, core.Part.Item, 0), core.Part.Item), "c")
	r := testutil.rect_of(&gui, tab_id)
	x, y := r.x + 4, r.y + r.h/2
	testutil.point(&gui, .Move, x, y)
	testutil.point(&gui, .Down, x, y)
	build(&gui, docs, &active)
	state := bf.kept(&gui, bf.sub(91, core.Part.Action), Dock_State)
	testing.expect(t, state != nil && state.drag_active && !state.drag_moved)
	testutil.point(&gui, .Up, x, y)
	testing.expect_value(t, docs[0].key, "a")
	testing.expect_value(t, docs[1].key, "b")
	testing.expect_value(t, docs[2].key, "c")
	testing.expect_value(t, active[0], "c")
}

@(test)
dock_drag_clears_when_capture_lost_between_frames :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "a", title = "A", pane = 0}, {key = "b", title = "B", pane = 0}}
	active := [2]string{"a", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), core.dark_theme(), 92, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	r := testutil.rect_of(&gui, bf.sub(bf.sub(bf.sub(92, core.Part.Item, 0), core.Part.Item), "a"))
	x, y := r.x + 4, r.y + r.h/2
	testutil.point(&gui, .Move, x, y)
	testutil.point(&gui, .Down, x, y)
	tab_id := bf.sub(bf.sub(bf.sub(92, core.Part.Item, 0), core.Part.Item), "a")
	testing.expect(t, bf.captured(&gui, tab_id))
	bf.dispatch(&gui, {kind = .Blur})
	build(&gui, docs, &active)
	state := bf.kept(&gui, bf.sub(92, core.Part.Action), Dock_State)
	testing.expect(t, state != nil && !state.drag_active && !state.drag_moved)
	testing.expect_value(t, docs[0].key, "a")
	testing.expect_value(t, docs[1].key, "b")
}

@(test)
dock_keyboard_navigates_and_nudges_selecting_moved_tab :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{
		{key = "a", title = "A", pane = 0},
		{key = "b", title = "B", pane = 0},
		{key = "c", title = "C", pane = 0},
	}
	active := [2]string{"a", ""}
	build :: proc(gui: ^bf.UI, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), core.dark_theme(), 93, docs, active, nil)
		bf.finish(gui)
	}
	build(&gui, docs, &active)
	testing.expect(t, bf.focus(&gui, bf.sub(bf.sub(bf.sub(93, core.Part.Item, 0), core.Part.Item), "a")))
	testutil.key(&gui, .Right)
	testing.expect_value(t, active[0], "b")
	testutil.key(&gui, .Left)
	testing.expect_value(t, active[0], "a")
	testutil.key(&gui, .Left)
	testing.expect_value(t, active[0], "c")
	testutil.key(&gui, .Home)
	testing.expect_value(t, active[0], "a")
	testutil.key(&gui, .End)
	testing.expect_value(t, active[0], "c")
	active[0] = "a"
	testutil.key(&gui, .Left, shift = true, ctrl = true)
	testing.expect_value(t, active[0], "c")
	testing.expect_value(t, docs[0].key, "a")
	testing.expect_value(t, docs[1].key, "c")
	testing.expect_value(t, docs[2].key, "b")
	testing.expect_value(t, bf.focused(&gui), bf.sub(bf.sub(bf.sub(93, core.Part.Item, 0), core.Part.Item), "c"))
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

@(private = "file")
dock_pane_keys :: proc(docs: []Dock_Document, pane: int, buf: []string) -> []string {
	n := 0
	for doc in docs {
		if doc.pane != pane do continue
		buf[n] = doc.key
		n += 1
	}
	return buf[:n]
}

@(private = "file")
expect_keys :: proc(t: ^testing.T, docs: []Dock_Document, pane: int, expected: []string) {
	buf: [8]string
	actual := dock_pane_keys(docs, pane, buf[:])
	testing.expect_value(t, len(actual), len(expected))
	if len(actual) != len(expected) do return
	for key, i in expected {
		testing.expect_value(t, actual[i], key)
	}
}

@(test)
dock_reorder_clamps_pinned_and_uses_destination_pane_only :: proc(t: ^testing.T) {
	docs := []Dock_Document{
		{key = "p1_a", pane = 1, pinned = true},
		{key = "p0_pin1", pane = 0, pinned = true},
		{key = "p1_b", pane = 1},
		{key = "p0_u1", pane = 0},
		{key = "p0_u2", pane = 0},
	}

	dock_reorder(docs, "p0_pin1", 0, "p0_pin1")
	expect_keys(t, docs, 0, {"p0_pin1", "p0_u1", "p0_u2"})
	expect_keys(t, docs, 1, {"p1_a", "p1_b"})

	// Pinned move before an unpinned target clamps at or before the first unpinned doc.
	dock_reorder(docs, "p0_pin1", 0, "p0_u2")
	expect_keys(t, docs, 0, {"p0_pin1", "p0_u1", "p0_u2"})
	expect_keys(t, docs, 1, {"p1_a", "p1_b"})

	// Unpinned move before a pinned target clamps after the last pinned doc.
	dock_reorder(docs, "p0_u2", 0, "p0_pin1")
	expect_keys(t, docs, 0, {"p0_pin1", "p0_u2", "p0_u1"})
	expect_keys(t, docs, 1, {"p1_a", "p1_b"})

	// before_key from another pane is ignored within destination pane only.
	dock_reorder(docs, "p0_pin1", 0, "p1_b")
	expect_keys(t, docs, 0, {"p0_pin1", "p0_u2", "p0_u1"})
	expect_keys(t, docs, 1, {"p1_a", "p1_b"})

	// Cross-pane pinned move past unpinned clamps at first unpinned in destination pane.
	dock_reorder(docs, "p0_pin1", 1, "")
	expect_keys(t, docs, 0, {"p0_u2", "p0_u1"})
	expect_keys(t, docs, 1, {"p1_a", "p0_pin1", "p1_b"})

	// Cross-pane unpinned move before pinned clamps after last pinned in destination pane.
	dock_reorder(docs, "p0_u1", 1, "p1_a")
	expect_keys(t, docs, 0, {"p0_u2"})
	expect_keys(t, docs, 1, {"p1_a", "p0_pin1", "p0_u1", "p1_b"})
}

@(private = "file")
dock_drag_tab :: proc(gui: ^bf.UI, root: u64, docs: []Dock_Document, active: ^[2]string, from_pane: int, key: string, target_x: f32) {
	build :: proc(gui: ^bf.UI, root: u64, docs: []Dock_Document, active: ^[2]string) {
		dock_area(test_page(gui), core.dark_theme(), root, docs, active, nil)
		bf.finish(gui)
	}
	build(gui, root, docs, active)
	tab_id := bf.sub(bf.sub(bf.sub(root, core.Part.Item, u64(from_pane)), core.Part.Item), key)
	from := testutil.rect_of(gui, tab_id)
	start_x, start_y := from.x + 4, from.y + from.h / 2
	testutil.point(gui, .Down, start_x, start_y)
	build(gui, root, docs, active)
	testutil.point(gui, .Move, target_x, start_y)
	build(gui, root, docs, active)
	testutil.point(gui, .Up, target_x, start_y)
}

@(test)
dock_area_pointer_drag_respects_pinned_sections_across_and_within_panes :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{
		{key = "p0", title = "P0", pane = 0, pinned = true},
		{key = "u0", title = "U0", pane = 0},
		{key = "p1", title = "P1", pane = 1, pinned = true},
		{key = "u1", title = "U1", pane = 1},
	}
	active := [2]string{"p0", "p1"}
	root := u64(94)
	dock_area(test_page(&gui), core.dark_theme(), root, docs, &active, nil)
	bf.finish(&gui)

	// Cross-pane: drag pinned p0 past unpinned u1 in pane 1.
	u1_rect := testutil.rect_of(&gui, bf.sub(bf.sub(bf.sub(root, core.Part.Item, 1), core.Part.Item), "u1"))
	dock_drag_tab(&gui, root, docs, &active, 0, "p0", u1_rect.x + u1_rect.w - 2)
	expect_keys(t, docs, 0, {"u0"})
	expect_keys(t, docs, 1, {"p1", "p0", "u1"})
	testing.expect_value(t, active[0], "u0")
	testing.expect_value(t, active[1], "p0")

	// Cross-pane: drag unpinned u0 onto left half of pinned p1 in pane 1.
	dock_area(test_page(&gui), core.dark_theme(), root, docs, &active, nil)
	bf.finish(&gui)
	p1_rect := testutil.rect_of(&gui, bf.sub(bf.sub(bf.sub(root, core.Part.Item, 1), core.Part.Item), "p1"))
	dock_drag_tab(&gui, root, docs, &active, 0, "u0", p1_rect.x + 2)
	expect_keys(t, docs, 0, {})
	expect_keys(t, docs, 1, {"p1", "p0", "u0", "u1"})
	testing.expect_value(t, active[0], "")
	testing.expect_value(t, active[1], "u0")

	// Within-pane: drag unpinned u1 onto left half of pinned p1.
	dock_area(test_page(&gui), core.dark_theme(), root, docs, &active, nil)
	bf.finish(&gui)
	p1_rect = testutil.rect_of(&gui, bf.sub(bf.sub(bf.sub(root, core.Part.Item, 1), core.Part.Item), "p1"))
	dock_drag_tab(&gui, root, docs, &active, 1, "u1", p1_rect.x + 2)
	expect_keys(t, docs, 1, {"p1", "p0", "u1", "u0"})
	testing.expect_value(t, active[1], "u1")

	// Within-pane: drag pinned p1 past unpinned u0.
	dock_area(test_page(&gui), core.dark_theme(), root, docs, &active, nil)
	bf.finish(&gui)
	u0_rect := testutil.rect_of(&gui, bf.sub(bf.sub(bf.sub(root, core.Part.Item, 1), core.Part.Item), "u0"))
	dock_drag_tab(&gui, root, docs, &active, 1, "p1", u0_rect.x + u0_rect.w - 2)
	expect_keys(t, docs, 1, {"p0", "p1", "u1", "u0"})
	testing.expect_value(t, active[1], "p1")
}

@(private = "file")
Dock_Bar_Probe :: struct {
	changes:     Dock_Test_Changes,
	bg_clicks:   int,
	behind_hits: int,
}

@(private = "file")
build_styled_tabs :: proc(gui: ^bf.UI, id: u64, docs: []Dock_Document, active: ^string, probe: ^Dock_Bar_Probe, disabled: bool) -> bf.Element {
	page := test_page(gui, 520, 120)
	stack := bf.div(page, {width = 500, height = 40, gap = -40})
	bf.div(stack, {
		id       = bf.sub(id, "behind"),
		width    = 500,
		height   = 40,
		user     = probe,
		on_click = proc(user: rawptr, _: u64) { (cast(^Dock_Bar_Probe)user).behind_hits += 1 },
	})
	bar := document_tabs(stack, core.dark_theme(), id, docs, 0, active, {
		on_change = dock_test_change,
		user      = &probe.changes,
		style     = {
			id           = 99999,
			width        = 500,
			bg           = bf.rgb(0x112233),
			border       = bf.rgb(0x445566),
			border_width = 2,
			radius       = core.SQUARE,
			padding      = bf.xy(6, 2),
			disabled     = disabled,
			user         = probe,
			on_click     = proc(user: rawptr, _: u64) { (cast(^Dock_Bar_Probe)user).bg_clicks += 1 },
		},
	})
	bf.finish(gui)
	return bar
}

@(test)
document_tabs_merges_style_blocks_disabled_and_reenables :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	docs := []Dock_Document{
		{key = "a", title = "A", pane = 0, pinned = true},
		{key = "b", title = "B", pane = 0},
		{key = "c", title = "C", pane = 0},
	}
	active := "a"
	id := u64(95)
	probe := Dock_Bar_Probe{}
	tab_b := bf.sub(bf.sub(id, core.Part.Item), "b")
	pin_c := bf.sub(bf.sub(id, core.Part.Action), bf.sub(bf.sub(id, core.Part.Item), "c"))
	close_b := bf.sub(bf.sub(id, core.Part.Close), "b")

	// Enabled: options.style merges onto outer bar while retaining internal ids.
	bar := build_styled_tabs(&gui, id, docs, &active, &probe, false)
	testing.expect(t, !testutil.has(&gui, 99999), "internal id wins over style.id")
	testing.expect(t, testutil.has(&gui, id), "bar uses caller id")
	bs := gui.items[bar.index].style
	testing.expect_value(t, bs.bg, bf.rgb(0x112233))
	testing.expect_value(t, bs.border, bf.rgb(0x445566))
	testing.expect_value(t, bs.border_width, f32(2))
	testing.expect_value(t, bs.radius, f32(0))
	testing.expect_value(t, bs.padding, bf.xy(6, 2))
	bar_rect := testutil.rect_of(&gui, id)
	testutil.click_at(&gui, bar_rect.x + bar_rect.w - 8, bar_rect.y + bar_rect.h / 2)
	testing.expect_value(t, probe.bg_clicks, 1)
	testing.expect_value(t, probe.behind_hits, 0)
	testing.expect(t, bf.focus(&gui, tab_b))

	// Disabled: children inherit disabled and ignore clicks, drag/release, and keys.
	bar = build_styled_tabs(&gui, id, docs, &active, &probe, true)
	testing.expect(t, gui.items[bar.index].style.disabled)
	testing.expect(t, gui.items[gui.indices[tab_b]].style.disabled)
	testing.expect(t, gui.items[gui.indices[pin_c]].style.disabled)
	testing.expect(t, gui.items[gui.indices[close_b]].style.disabled)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	testing.expect(t, !bf.focus(&gui, tab_b))

	probe.bg_clicks = 0
	probe.changes = {}
	tab_b_rect := testutil.rect_of(&gui, tab_b)
	testutil.click_at(&gui, tab_b_rect.x + 4, tab_b_rect.y + tab_b_rect.h / 2)
	testutil.click(&gui, pin_c)
	testutil.click(&gui, close_b)
	bar_rect = testutil.rect_of(&gui, id)
	bg_x, bg_y := bar_rect.x + bar_rect.w - 8, bar_rect.y + bar_rect.h / 2
	testutil.point(&gui, .Down, bg_x, bg_y)
	testutil.point(&gui, .Move, bg_x - 40, bg_y)
	testutil.point(&gui, .Up, bg_x - 40, bg_y)
	testutil.key(&gui, .Right)
	testutil.key(&gui, .Delete)
	testing.expect_value(t, active, "a")
	testing.expect_value(t, docs[1].pinned, false)
	testing.expect_value(t, docs[2].pinned, false)
	testing.expect_value(t, probe.changes.pinned, "")
	testing.expect_value(t, probe.changes.closed, "")
	testing.expect_value(t, probe.bg_clicks, 0)
	testing.expect_value(t, probe.behind_hits, 0)

	// Re-enabled: select, pin (with ordering), and close work again.
	build_styled_tabs(&gui, id, docs, &active, &probe, false)
	tab_b_rect = testutil.rect_of(&gui, tab_b)
	testutil.click_at(&gui, tab_b_rect.x + 4, tab_b_rect.y + tab_b_rect.h / 2)
	testing.expect_value(t, active, "b")
	testing.expect(t, !docs[1].pinned)
	build_styled_tabs(&gui, id, docs, &active, &probe, false)
	testutil.click(&gui, pin_c)
	testing.expect_value(t, probe.changes.pinned, "c")
	expect_keys(t, docs, 0, {"a", "c", "b"})
	testing.expect(t, docs[1].pinned)
	build_styled_tabs(&gui, id, docs, &active, &probe, false)
	testutil.click(&gui, close_b)
	testing.expect_value(t, probe.changes.closed, "b")

	// dock_area keeps o.style on its outer container instead of inner tab bars.
	area_docs := []Dock_Document{{key = "x", title = "X", pane = 0}, {key = "y", title = "Y", pane = 1}}
	area_active := [2]string{"x", "y"}
	dock_area(test_page(&gui), th, 96, area_docs, &area_active, nil, nil, {
		style = {id = 99998, border = bf.rgb(0x445566), border_width = 2, radius = th.radii.medium},
	})
	bf.finish(&gui)
	testing.expect(t, testutil.has(&gui, 99998), "dock_area keeps outer style.id semantics")
	box_style := gui.items[gui.indices[99998]].style
	testing.expect_value(t, box_style.border_width, f32(2))
	testing.expect(t, !testutil.has(&gui, bf.sub(96, core.Part.Item, 0)), "inner dock_area tab bar stays un-merged")
	testing.expect(t, !testutil.has(&gui, bf.sub(96, core.Part.Item, 1)), "second dock_area tab bar stays un-merged")
}
