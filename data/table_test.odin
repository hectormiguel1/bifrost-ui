#+build !js
package data

import bf "bifrost:."
import "bifrost:input"
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

@(private = "file")
Rows_Set :: bit_set[0 ..< 50]

// Fifty rows in a table five rows high: a growing column, then 80 and 60 wide.
@(private = "file")
Table_Rig :: struct {
	gui:       bf.UI,
	t:         Table,
	custom:    bool, // cells go through render
	cursor:    int,
	selected:  [50]bool,
	sort:      Sort,
	activated: int,
	cells:     int,           // cell texts asked for by the last build
	first:     [3]bf.Element, // the cells of row 0, when custom
	list:      bf.Rect,
	hits:      testutil.Hits,
}

@(private = "file")
table_build :: proc(r: ^Table_Rig) -> bf.Element {
	columns := [3]Column{{title = "Name"}, {title = "Size", width = 80, sortable = true},
		{title = "Kind", width = 60, sortable = true}}
	r.cells = 0
	t := r.t
	t.columns, t.user = columns[:], r
	t.cell = proc(user: rawptr, row, col: int) -> string {
		r := cast(^Table_Rig)user
		r.cells += 1
		return core.fstr(&r.gui, "r%dc%d", row, col)
	}
	t.activate = proc(user: rawptr, row: int) {
		(cast(^Table_Rig)user).activated = row
	}
	if r.custom do t.render = proc(cell: bf.Element, row, col: int, user: rawptr) -> bool {
		r := cast(^Table_Rig)user
		if row == 0 do r.first[col] = cell
		if row != 1 || col != 2 do return false
		controls.button(cell, core.dark_theme(), 77, "Go", .Ghost, {on_click = testutil.hit, user = &r.hits})
		return true
	}
	box := data_table(test_page(&r.gui), core.dark_theme(), 1, t)
	bf.finish(&r.gui)
	if testutil.has(&r.gui, 1) do r.list = testutil.rect_of(&r.gui, 1)
	return box
}

@(private = "file")
row_click :: proc(r: ^Table_Rig, row: int, shift := false, ctrl := false) {
	testutil.click_at(&r.gui, 100, r.list.y + (f32(row) + 0.5) * 28, shift, ctrl)
}

@(test)
data_table_builds_rows_in_view_under_fixed_headers :: proc(t: ^testing.T) {
	r := Table_Rig{gui = testutil.test_ui(t), custom = true, cursor = -1}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	r.t = {rows = 50, height = 140, sort = &r.sort, cursor = &r.cursor}
	box := table_build(&r)
	testing.expect(t, r.cells >= 15 && r.cells <= 30, "five rows show; fifty are never built")
	testing.expect_value(t, r.list.h, 140)
	testing.expect_value(t, bf.bounds(box).h, 140 + 28 + 1)

	// Only sortable headers take clicks, and cells sit under their headers.
	testing.expect(t, !testutil.has(gui, bf.sub(1, core.Part.Head, 0)))
	for col in 1 ..= 2 {
		head, cell := testutil.rect_of(gui, bf.sub(1, core.Part.Head, u64(col))), bf.bounds(r.first[col])
		testing.expectf(t, head.x == cell.x && head.w == cell.w && head.y < cell.y, "col %d: %v vs %v", col, head, cell)
	}
	testing.expect_value(t, bf.bounds(r.first[0]).w, 640 - 4 * 8 - 140)
	testing.expect_value(t, bf.bounds(r.first[1]).w, 80)

	// A header click sorts up, a second down, a third moves to the other column.
	for c in ([]struct {
		col: int,
		want: Sort,
	}{{1, {1, .Ascending}}, {1, {1, .Descending}}, {2, {2, .Ascending}}}) {
		testutil.click(gui, bf.sub(1, core.Part.Head, u64(c.col)))
		testing.expect_value(t, r.sort, c.want)
		table_build(&r)
	}
	testing.expect(t, testutil.count_color(gui.quads, core.dark_theme().colors.accent) > 0, "sorted arrow drawn")

	// A control inside a cell takes its own click and leaves the selection alone.
	testutil.click(gui, 77)
	testing.expect_value(t, r.hits.n, 1)
	testing.expect_value(t, r.cursor, -1)

	// A filter slot under each header lines up with its column, above the rows.
	r.t.filter = proc(cell: bf.Element, col: int, _: rawptr) {
		bf.label(cell, "filter", {id = 100 + u64(col), height = 20})
	}
	table_build(&r)
	slot, head := testutil.rect_of(gui, 101), testutil.rect_of(gui, bf.sub(1, core.Part.Head, 1))
	testing.expect(t, slot.x == head.x && slot.w == 80 && slot.y > head.y + head.h && r.list.y > slot.y + slot.h)
	r.t.rows, r.t.empty = 0, "No files"
	table_build(&r)
	testing.expect(t, !testutil.has(gui, 1) && testutil.has(gui, 101))
	r.t = {rows = 50, cursor = &r.cursor}
	table_build(&r)
	table_build(&r)
	testing.expect_value(t, r.list.h, 480 - 28 - 1)
}

@(test)
data_table_selects_by_pointer_and_keys :: proc(t: ^testing.T) {
	r := Table_Rig{gui = testutil.test_ui(t), cursor = -1, activated = -1}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	r.t = {rows = 50, height = 140, cursor = &r.cursor, selected = r.selected[:]}
	table_build(&r)
	all: Rows_Set
	for i in 0 ..< 50 do all += {i}
	Step :: struct {
		row:         int, // a click on this row, or -1 for the key
		key:         input.Key,
		shift, ctrl, super: bool,
		cursor:      int,
		want:        Rows_Set,
	}
	steps := []Step{
		{row = 2, cursor = 2, want = {2}}, {row = 4, ctrl = true, cursor = 4, want = {2, 4}},
		{row = 1, shift = true, cursor = 1, want = {1, 2, 3, 4}}, {row = -1, key = .Down, cursor = 2, want = {2}},
		{row = -1, key = .Down, shift = true, cursor = 3, want = {2, 3}},
		{row = -1, key = .Down, shift = true, cursor = 4, want = {2, 3, 4}},
		{row = -1, key = .Space, cursor = 4, want = {2, 3}}, {row = -1, key = .A, ctrl = true, cursor = 4, want = all},
		{row = -1, key = .Home, cursor = 0, want = {0}}, {row = -1, key = .A, super = true, cursor = 0, want = all},
		{row = -1, key = .Home, cursor = 0, want = {0}}, {row = -1, key = .Page_Down, cursor = 4, want = {4}},
		{row = -1, key = .End, cursor = 49, want = {49}}, {row = -1, key = .Page_Up, cursor = 45, want = {45}},
		{row = -1, key = .Up, shift = true, cursor = 44, want = {44, 45}},
	}
	for s, i in steps {
		if s.row >= 0 {
			row_click(&r, s.row, s.shift, s.ctrl)
		} else {
			bf.dispatch(gui, {kind = .Key_Down, key = s.key, shift = s.shift, ctrl = s.ctrl, super = s.super})
		}
		got: Rows_Set
		for on, row in r.selected do if on do got += {row}
		testing.expectf(t, r.cursor == s.cursor && got == s.want, "step %d: cursor %d, selected %v", i, r.cursor, got)
		table_build(&r)
	}
	testing.expect_value(t, bf.focused(gui), u64(1))
	// The cursor's row was scrolled into view on the way.
	testing.expect_value(t, bf.kept(gui, 1, core.Rows).scroll.y, 44 * 28)
	testing.expect_value(t, testutil.count_color(gui.quads, core.dark_theme().colors.selected), 2)

	// Enter activates; Home scrolls back so row clicks hit the top rows.
	testutil.key(gui, .Enter)
	testing.expect_value(t, r.activated, 44)
	testutil.key(gui, .Home)
	table_build(&r)
	row_click(&r, 3)
	testing.expect_value(t, r.activated, 44)
	row_click(&r, 1)
	row_click(&r, 1)
	testing.expect_value(t, r.activated, 1)

	// Single select: the cursor is the selection. Rows show hover and the caller's tone.
	th := core.dark_theme()
	r.t.selected = nil
	r.t.tone = proc(_: rawptr, row: int) -> core.Tone {
		return .Danger if row == 4 else .Neutral
	}
	table_build(&r)
	row_click(&r, 2)
	testutil.point(gui, .Move, 100, r.list.y + 14)
	table_build(&r)
	testing.expect_value(t, r.cursor, 2)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.selected), 1)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.hover), 1)
	testing.expect_value(t, testutil.count_color(gui.quads, core.mix(th.colors.surface, th.colors.danger, 0.16)), 1)
	// A cursor past the end comes back in.
	r.cursor, r.t.rows = 49, 3
	table_build(&r)
	testing.expect_value(t, r.cursor, 2)

	// A quick table activates on one click. Without quick, one click only selects.
	r.t.rows = 50
	r.t.quick = true
	table_build(&r)
	row_click(&r, 3)
	testing.expect_value(t, r.activated, 3)
}

// A table with negative rows is empty, rather than handing bf.list a negative count.
@(test)
data_table_with_negative_rows_shows_the_empty_state :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	cell :: proc(_: rawptr, _, _: int) -> string {return "x"}
	data_table(test_page(&gui), core.dark_theme(), 1, Table{columns = {{title = "Name"}}, rows = -3, cell = cell})
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Nothing to show"), 1)
}

// Keys travel with their rows. After a reorder the selection stays on its key, and a click picks
// the row under the pointer.
@(private = "file")
table_build_keyed :: proc(gui: ^bf.UI, ids: ^[3]u64, selection: ^u64, cursor: ^int) {
	key_of :: proc(user: rawptr, row: int) -> u64 { return (cast(^[3]u64)user)[row] }
	cell :: proc(_: rawptr, _, _: int) -> string { return "row" }
	keyed_table(test_page(gui), core.dark_theme(), 33, {
		columns = []Column{{title = "Name"}}, rows = 3, height = 140, cursor = cursor, cell = cell, user = ids,
	}, selection, key_of)
	bf.finish(gui)
}

@(test)
keyed_table_selection_follows_key_across_reorder :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	ids, selection, cursor := [3]u64{7, 4, 9}, u64(0), -1
	table_build_keyed(&gui, &ids, &selection, &cursor)
	list := testutil.rect_of(&gui, 33)
	testutil.click_at(&gui, list.x + 100, list.y + 1.5 * core.row_height(core.dark_theme()))
	testing.expect_value(t, selection, u64(4))
	testing.expect_value(t, cursor, 1)
	ids = [3]u64{4, 9, 7}
	table_build_keyed(&gui, &ids, &selection, &cursor)
	testing.expect_value(t, selection, u64(4))
	testing.expect_value(t, cursor, 0)
}
