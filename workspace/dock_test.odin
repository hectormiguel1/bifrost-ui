#+build !js
package workspace

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

Dock_Test_Changes :: struct { closed, pinned: string }

dock_test_change :: proc(user: rawptr, change: Dock_Change, key: string) {
	x := cast(^Dock_Test_Changes)user
	if change == .Close do x.closed = key
	if change == .Pin do x.pinned = key
}

@(private = "file")
build_tabs :: proc(gui: ^bf.UI, id: u64, docs: []Dock_Document, active: ^string, changes: ^Dock_Test_Changes) {
	document_tabs(test_page(gui), core.dark_theme(), id, docs, 0, active, {on_change = dock_test_change, user = changes})
	bf.finish(gui)
}

@(private = "file")
build_area :: proc(gui: ^bf.UI, root: u64, docs: []Dock_Document, active: ^[2]string) {
	dock_area(test_page(gui), core.dark_theme(), root, docs, active, nil)
	bf.finish(gui)
}

@(private = "file")
tab_id :: proc(root: u64, pane: int, key: string) -> u64 {
	return bf.sub(bf.sub(bf.sub(root, core.Part.Item, u64(pane)), core.Part.Item), key)
}

@(private = "file")
drag_tab :: proc(
	gui: ^bf.UI, root: u64, docs: []Dock_Document, active: ^[2]string, from_pane: int, key: string, tx: f32,
) {
	build_area(gui, root, docs, active)
	from := testutil.rect_of(gui, tab_id(root, from_pane, key))
	sx, sy := from.x+4, from.y+from.h/2
	testutil.point(gui, .Down, sx, sy)
	build_area(gui, root, docs, active)
	testutil.point(gui, .Move, tx, sy)
	build_area(gui, root, docs, active)
	testutil.point(gui, .Up, tx, sy)
}

@(private = "file")
expect_keys :: proc(t: ^testing.T, docs: []Dock_Document, pane: int, expected: []string) {
	buf: [8]string
	n := 0
	for doc in docs { if doc.pane == pane { buf[n] = doc.key; n += 1 } }
	testing.expect_value(t, n, len(expected))
	for i in 0..<min(n, len(expected)) do testing.expect_value(t, buf[i], expected[i])
}

@(test)
document_tabs_select_pin_close_and_style :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{
		{key = "alpha", title = "Alpha", pane = 0},
		{key = "beta", title = "Beta", pane = 0, dirty = true},
	}
	active := "alpha"
	changes: Dock_Test_Changes
	build_tabs(&gui, 80, docs, &active, &changes)
	beta := bf.sub(bf.sub(u64(80), core.Part.Item), "beta")
	r := testutil.rect_of(&gui, beta)
	testutil.click_at(&gui, r.x+4, r.y+r.h/2)
	testing.expect_value(t, active, "beta")
	build_tabs(&gui, 80, docs, &active, &changes)
	testutil.click(&gui, bf.sub(bf.sub(u64(80), core.Part.Close), "beta"))
	testing.expect_value(t, changes.closed, "beta")
	build_tabs(&gui, 80, docs, &active, &changes)
	testutil.click(&gui, bf.sub(bf.sub(u64(80), core.Part.Action), bf.sub(bf.sub(u64(80), core.Part.Item), "alpha")))
	testing.expect(t, docs[0].pinned && changes.pinned == "alpha")

	Bar_Probe :: struct {
		changes: Dock_Test_Changes,
		bg_clicks, behind_hits: int,
	}
	docs2 := []Dock_Document{
		{key = "a", title = "A", pane = 0, pinned = true},
		{key = "b", title = "B", pane = 0},
		{key = "c", title = "C", pane = 0},
	}
	active2 := "a"
	id := u64(95)
	probe := Bar_Probe{}
	build_styled :: proc(
		gui: ^bf.UI, id: u64, docs: []Dock_Document, active: ^string, probe: ^Bar_Probe, disabled: bool,
	) -> bf.Element {
		page := test_page(gui, 520, 120)
		stack := bf.div(page, {width = 500, height = 40, gap = -40})
		bf.div(stack, {
			id = bf.sub(id, "behind"),
			width = 500,
			height = 40,
			user = probe,
			on_click = proc(user: rawptr, _: u64) { (cast(^Bar_Probe)user).behind_hits += 1 },
		})
		bar := document_tabs(stack, core.dark_theme(), id, docs, 0, active, {
			on_change = dock_test_change,
			user = &probe.changes,
			style = {
				id = 99999,
				width = 500,
				bg = bf.rgb(0x112233),
				border = bf.rgb(0x445566),
				border_width = 2,
				radius = core.SQUARE,
				padding = bf.xy(6, 2),
				disabled = disabled,
				user = probe,
				on_click = proc(user: rawptr, _: u64) { (cast(^Bar_Probe)user).bg_clicks += 1 },
			},
		})
		bf.finish(gui)
		return bar
	}
	tab_b := bf.sub(bf.sub(id, core.Part.Item), "b")
	pin_c := bf.sub(bf.sub(id, core.Part.Action), bf.sub(bf.sub(id, core.Part.Item), "c"))
	close_b := bf.sub(bf.sub(id, core.Part.Close), "b")
	bar := build_styled(&gui, id, docs2, &active2, &probe, false)
	testing.expect(t, !testutil.has(&gui, 99999) && testutil.has(&gui, id), "internal id wins")
	bs := gui.items[bar.index].style
	merged := bs.bg == bf.rgb(0x112233) && bs.border == bf.rgb(0x445566) &&
		bs.border_width == 2 && bs.radius == 0 && bs.padding == bf.xy(6, 2)
	testing.expect(t, merged, "style merged")
	br := testutil.rect_of(&gui, id)
	testutil.click_at(&gui, br.x+br.w-8, br.y+br.h/2)
	testing.expect(t, probe.bg_clicks == 1 && probe.behind_hits == 0 && bf.focus(&gui, tab_b), "bg click/focus")
	bar = build_styled(&gui, id, docs2, &active2, &probe, true)
	dis_ok := gui.items[bar.index].style.disabled &&
		gui.items[gui.indices[tab_b]].style.disabled &&
		gui.items[gui.indices[pin_c]].style.disabled &&
		gui.items[gui.indices[close_b]].style.disabled
	testing.expect(t, dis_ok, "disabled")
	testing.expect_value(t, bf.focused(&gui), u64(0))
	probe.bg_clicks = 0
	probe.changes = {}
	tr := testutil.rect_of(&gui, tab_b)
	testutil.click_at(&gui, tr.x+4, tr.y+tr.h/2)
	testutil.click(&gui, pin_c)
	testutil.click(&gui, close_b)
	testutil.point(&gui, .Down, br.x+br.w-8, br.y+br.h/2)
	testutil.point(&gui, .Move, br.x+br.w-48, br.y+br.h/2)
	testutil.point(&gui, .Up, br.x+br.w-48, br.y+br.h/2)
	testutil.key(&gui, .Right)
	testutil.key(&gui, .Delete)
	blocked := active2 == "a" && !docs2[1].pinned && !docs2[2].pinned &&
		probe.changes.pinned == "" && probe.changes.closed == "" &&
		probe.bg_clicks == 0 && probe.behind_hits == 0
	testing.expect(t, blocked, "disabled blocks")
	build_styled(&gui, id, docs2, &active2, &probe, false)
	tr = testutil.rect_of(&gui, tab_b)
	testutil.click_at(&gui, tr.x+4, tr.y+tr.h/2)
	testing.expect_value(t, active2, "b")
	build_styled(&gui, id, docs2, &active2, &probe, false)
	testutil.click(&gui, pin_c)
	testing.expect_value(t, probe.changes.pinned, "c")
	expect_keys(t, docs2, 0, {"a", "c", "b"})
	build_styled(&gui, id, docs2, &active2, &probe, false)
	testutil.click(&gui, close_b)
	testing.expect_value(t, probe.changes.closed, "b")
	area_docs := []Dock_Document{{key = "x", title = "X", pane = 0}, {key = "y", title = "Y", pane = 1}}
	area_active := [2]string{"x", "y"}
	dock_area(test_page(&gui), core.dark_theme(), 96, area_docs, &area_active, nil, nil, {
		style = {id = 99998, border = bf.rgb(0x445566), border_width = 2},
	})
	bf.finish(&gui)
	outer_ok := testutil.has(&gui, 99998) && gui.items[gui.indices[99998]].style.border_width == 2
	testing.expect(t, outer_ok, "outer style kept")
	inner_ok := !testutil.has(&gui, bf.sub(u64(96), core.Part.Item, 0)) &&
		!testutil.has(&gui, bf.sub(u64(96), core.Part.Item, 1))
	testing.expect(t, inner_ok, "inner not merged")
}

@(test)
dock_area_drag_keyboard_nudge_and_reorder :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	docs := []Dock_Document{{key = "one", title = "One", pane = 0}, {key = "two", title = "Two", pane = 1}}
	active := [2]string{"one", ""}
	build_area(&gui, 90, docs, &active)
	to := testutil.rect_of(&gui, tab_id(90, 1, "two"))
	drag_tab(&gui, 90, docs, &active, 0, "one", to.x+to.w/4)
	testing.expect(t, docs[0].pane == 1 && active[1] == "one" && active[0] == "", "moved between panes")
	state := bf.kept(&gui, bf.sub(u64(90), core.Part.Action), Dock_State)
	testing.expect(t, state != nil && !state.drag_active && !state.drag_moved, "drag cleared")

	docs2 := []Dock_Document{
		{key = "a", title = "A", pane = 0},
		{key = "b", title = "B", pane = 0},
		{key = "c", title = "C", pane = 0},
	}
	active2 := [2]string{"a", ""}
	build_area(&gui, 91, docs2, &active2)
	r := testutil.rect_of(&gui, tab_id(91, 0, "c"))
	x, y := r.x+4, r.y+r.h/2
	testutil.point(&gui, .Move, x, y)
	testutil.point(&gui, .Down, x, y)
	build_area(&gui, 91, docs2, &active2)
	state = bf.kept(&gui, bf.sub(u64(91), core.Part.Action), Dock_State)
	testing.expect(t, state != nil && state.drag_active && !state.drag_moved, "click arms drag")
	testutil.point(&gui, .Up, x, y)
	expect_keys(t, docs2, 0, {"a", "b", "c"})
	testing.expect_value(t, active2[0], "c")

	docs3 := []Dock_Document{{key = "a", title = "A", pane = 0}, {key = "b", title = "B", pane = 0}}
	active3 := [2]string{"a", ""}
	build_area(&gui, 92, docs3, &active3)
	r = testutil.rect_of(&gui, tab_id(92, 0, "a"))
	x, y = r.x+4, r.y+r.h/2
	testutil.point(&gui, .Move, x, y)
	testutil.point(&gui, .Down, x, y)
	testing.expect(t, bf.captured(&gui, tab_id(92, 0, "a")))
	bf.dispatch(&gui, {kind = .Blur})
	build_area(&gui, 92, docs3, &active3)
	state = bf.kept(&gui, bf.sub(u64(92), core.Part.Action), Dock_State)
	testing.expect(t, state != nil && !state.drag_active && !state.drag_moved, "blur clears drag")
	expect_keys(t, docs3, 0, {"a", "b"})

	// keyboard
	docs4 := []Dock_Document{
		{key = "a", title = "A", pane = 0},
		{key = "b", title = "B", pane = 0},
		{key = "c", title = "C", pane = 0},
	}
	active4 := [2]string{"a", ""}
	build_area(&gui, 93, docs4, &active4)
	testing.expect(t, bf.focus(&gui, tab_id(93, 0, "a")))
	testutil.key(&gui, .Right)
	testing.expect_value(t, active4[0], "b")
	testutil.key(&gui, .Left)
	testing.expect_value(t, active4[0], "a")
	testutil.key(&gui, .Left)
	testing.expect_value(t, active4[0], "c")
	testutil.key(&gui, .Home)
	testing.expect_value(t, active4[0], "a")
	testutil.key(&gui, .End)
	testing.expect_value(t, active4[0], "c")
	active4[0] = "a"
	testutil.key(&gui, .Left, shift = true, ctrl = true)
	testing.expect_value(t, active4[0], "c")
	expect_keys(t, docs4, 0, {"a", "c", "b"})
	testing.expect_value(t, bf.focused(&gui), tab_id(93, 0, "c"))

	// nudge + reorder pure
	d := []Dock_Document{{key = "pinned", pane = 0, pinned = true}, {key = "a", pane = 0}, {key = "b", pane = 0}}
	for c in ([]struct {
		key: string,
		before: bool,
		want: [3]string,
	}{
		{"b", true, {"pinned", "b", "a"}},
		{"b", true, {"pinned", "b", "a"}},
		{"b", false, {"pinned", "a", "b"}},
		{"a", false, {"pinned", "b", "a"}},
		{"pinned", false, {"pinned", "b", "a"}},
	}) {
		dock_nudge(d, c.key, 0, c.before)
		want := c.want
		expect_keys(t, d, 0, want[:])
	}
	rd := []Dock_Document{
		{key = "p1_a", pane = 1, pinned = true},
		{key = "p0_pin1", pane = 0, pinned = true},
		{key = "p1_b", pane = 1},
		{key = "p0_u1", pane = 0},
		{key = "p0_u2", pane = 0},
	}
	for c in ([]struct {
		key: string,
		pane: int,
		before: string,
		p0, p1: [4]string,
		n0, n1: int,
	}{
		{"p0_pin1", 0, "p0_pin1", {"p0_pin1", "p0_u1", "p0_u2", ""}, {}, 3, 0},
		{"p0_pin1", 0, "p0_u2", {"p0_pin1", "p0_u1", "p0_u2", ""}, {}, 3, 0},
		{"p0_u2", 0, "p0_pin1", {"p0_pin1", "p0_u2", "p0_u1", ""}, {}, 3, 0},
		{"p0_pin1", 0, "p1_b", {"p0_pin1", "p0_u2", "p0_u1", ""}, {}, 3, 0},
		{"p0_pin1", 1, "", {"p0_u2", "p0_u1", "", ""}, {"p1_a", "p0_pin1", "p1_b", ""}, 2, 3},
		{"p0_u1", 1, "p1_a", {"p0_u2", "", "", ""}, {"p1_a", "p0_pin1", "p0_u1", "p1_b"}, 1, 4},
	}) {
		dock_reorder(rd, c.key, c.pane, c.before)
		p0 := c.p0
		p1 := c.p1
		if c.n0 > 0 do expect_keys(t, rd, 0, p0[:c.n0])
		if c.n1 > 0 do expect_keys(t, rd, 1, p1[:c.n1])
	}

	// pointer drag pinned sections
	pd := []Dock_Document{
		{key = "p0", title = "P0", pane = 0, pinned = true},
		{key = "u0", title = "U0", pane = 0},
		{key = "p1", title = "P1", pane = 1, pinned = true},
		{key = "u1", title = "U1", pane = 1},
	}
	pa := [2]string{"p0", "p1"}
	root := u64(94)
	build_area(&gui, root, pd, &pa)
	u1r := testutil.rect_of(&gui, tab_id(root, 1, "u1"))
	drag_tab(&gui, root, pd, &pa, 0, "p0", u1r.x+u1r.w-2)
	expect_keys(t, pd, 1, {"p1", "p0", "u1"})
	testing.expect(t, pa[0] == "u0" && pa[1] == "p0")
	build_area(&gui, root, pd, &pa)
	p1r := testutil.rect_of(&gui, tab_id(root, 1, "p1"))
	drag_tab(&gui, root, pd, &pa, 0, "u0", p1r.x+2)
	expect_keys(t, pd, 1, {"p1", "p0", "u0", "u1"})
	build_area(&gui, root, pd, &pa)
	p1r = testutil.rect_of(&gui, tab_id(root, 1, "p1"))
	drag_tab(&gui, root, pd, &pa, 1, "u1", p1r.x+2)
	expect_keys(t, pd, 1, {"p1", "p0", "u1", "u0"})
	build_area(&gui, root, pd, &pa)
	u0r := testutil.rect_of(&gui, tab_id(root, 1, "u0"))
	drag_tab(&gui, root, pd, &pa, 1, "p1", u0r.x+u0r.w-2)
	expect_keys(t, pd, 1, {"p0", "p1", "u1", "u0"})
	testing.expect_value(t, pa[1], "p1")
}
