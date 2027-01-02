#+test
#+build !js
package data

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "shared:bifrost/input"
import "core:testing"
import "../core"
import "../testutil"

@(private = "file") Grid_Rig :: struct {
	gui:       bf.UI,
	values:    [4]edit.Edit,
	widths:    [2]f32,
	selection: Grid_Cell,
}

@(private = "file") grid_rig_destroy :: proc(r: ^Grid_Rig) {
	for &e in r.values do edit.destroy(&e)
	bf.destroy(&r.gui)
}

@(private = "file") grid_test_build :: proc(r: ^Grid_Rig) {
	data_grid(test_page(&r.gui), core.dark_theme(), 400, {
		columns = {{title = "A", mono = true}, {title = "B"}}, rows = 2, widths = r.widths[:], selection = &r.selection,
		user = r, height = 140,
		cell = proc(user: rawptr, row, col: int) -> ^edit.Edit { return &(cast(^Grid_Rig)user).values[row * 2 + col] },
	})
	bf.finish(&r.gui)
}

@(private = "file") grid_field :: proc(id: u64, idx: int) -> u64 {
	return bf.sub(bf.sub(id, core.Part.Item, u64(idx)), core.Part.Field)
}

@(test)
data_grid_resize_keeps_drag_state_across_frames :: proc(t: ^testing.T) {
	r := Grid_Rig{gui = testutil.test_ui(t), widths = {140, 140}}
	defer grid_rig_destroy(&r)
	grid_test_build(&r)
	left := testutil.rect_of(&r.gui, bf.sub(400, core.Part.Head, 0))
	y, x := left.y + left.h / 2, left.x + left.w - 1
	testutil.point(&r.gui, .Down, x, y)
	grid_test_build(&r)
	testutil.point(&r.gui, .Up, x, y, .Secondary)
	testutil.point(&r.gui, .Move, x + 26, y)
	testing.expect(t, r.widths[0] > 140, "moving after a rebuild still resizes")
	width := r.widths[0]
	grid_test_build(&r)
	testing.expect_value(t, r.widths[0], width)
	testutil.point(&r.gui, .Up, x + 26, y)
	grid_test_build(&r)
	testing.expect(t, testutil.near(r.widths[0], 166), "the release keeps the dragged width")
	testing.expect_value(t, r.widths[1], f32(140))
	left = testutil.rect_of(&r.gui, bf.sub(400, core.Part.Head, 0))
	y = left.y + left.h / 2
	testutil.point(&r.gui, .Down, left.x + left.w - 1, y)
	testutil.point(&r.gui, .Move, left.x - 500, y)
	testutil.point(&r.gui, .Up, left.x - 500, y)
	testing.expect_value(t, r.widths[0], f32(32))
	first := grid_field(400, 0)
	second := grid_field(400, 1)
	testing.expect(t, r.gui.items[r.gui.indices[first]].style.mono, "mono column sets mono")
	testing.expect(t, !r.gui.items[r.gui.indices[second]].style.mono, "plain column keeps mono off")
}

@(private = "file") Grid_Big_Rig :: struct {
	gui:                   bf.UI,
	values:                [300]edit.Edit,
	widths:                [3]f32,
	selection:             Grid_Cell,
	calls, last_row:       int,
	seen:                  [100]bool,
}

@(private = "file") grid_big_build :: proc(r: ^Grid_Big_Rig) {
	r.calls, r.last_row, r.seen = 0, -1, {}
	data_grid(test_page(&r.gui), core.dark_theme(), 410, {
		columns = {{title = "A"}, {title = "B"}, {title = "C"}}, rows = 100,
		cell = proc(user: rawptr, row, col: int) -> ^edit.Edit {
			r := cast(^Grid_Big_Rig)user
			r.calls += 1
			r.last_row = max(r.last_row, row)
			r.seen[row] = true
			return &r.values[row * 3 + col]
		},
		widths = r.widths[:], selection = &r.selection, user = r, height = 84,
	})
	bf.finish(&r.gui)
}

@(test)
data_grid_builds_only_visible_rows_and_reads_clicks_in_constant_time :: proc(t: ^testing.T) {
	r := Grid_Big_Rig{gui = testutil.test_ui(t), widths = {140, 80, 60}}
	defer {
		for &e in r.values do edit.destroy(&e)
		bf.destroy(&r.gui)
	}
	grid_big_build(&r)
	testing.expect(t, r.calls > 0 && r.calls <= 30, "only the rows in view are built")
	testing.expect(t, !r.seen[99] && !r.seen[50], "rows far below the viewport are never built")
	grid_big_build(&r)
	st := bf.kept(&r.gui, 410, core.Rows)
	st.scroll.y = 1000 * 28
	grid_big_build(&r)
	testing.expect(t, r.calls > 0 && r.calls <= 30, "the visible window stays bounded")
	testing.expect(t, r.seen[99] && r.last_row == 99, "scrolling builds the final rows")
	testing.expect(t, !r.seen[0], "rows scrolled out are not built")
	st.scroll.y = 0
	grid_big_build(&r)
	r.calls = 0
	testutil.click(&r.gui, grid_field(410, 1 * 3 + 2))
	testing.expect_value(t, r.selection, Grid_Cell{1, 2})
	testing.expect_value(t, r.calls, 0)
	testutil.type(&r.gui, "x")
	testing.expect_value(t, edit.value(&r.values[1 * 3 + 2]), "x")
	for c in ([]struct {
		k: input.Key,
		shift: bool,
		want: Grid_Cell,
	}{
		{.Down, false, {2, 2}}, {.Tab, false, {3, 0}}, {.Tab, true, {2, 2}},
	}) {
		grid_big_build(&r)
		testutil.key(&r.gui, c.k, shift = c.shift)
		testing.expect_value(t, r.selection, c.want)
	}
	grid_big_build(&r)
	testing.expect(t, bf.focus(&r.gui, 410), "the grid list accepts keyboard focus")
	testutil.key(&r.gui, .End)
	testing.expect_value(t, bf.focused(&r.gui), u64(410))
	grid_big_build(&r)
	testing.expect_value(t, r.selection, Grid_Cell{99, 2})
	testing.expect_value(t, bf.focused(&r.gui), grid_field(410, 99 * 3 + 2))
	testutil.type(&r.gui, "x")
	testing.expect(t, edit.value(&r.values[99 * 3 + 2]) == "x", "the newly revealed editor receives text")
	testing.expect(t, bf.focus(&r.gui, 410))
	testutil.key(&r.gui, .Home)
	grid_big_build(&r)
	testing.expect_value(t, bf.focused(&r.gui), grid_field(410, 2))
}

@(private = "file") Grid_Projection_Rig :: struct {
	gui:        bf.UI,
	edits:      [100][2]edit.Edit,
	order:      [100]int,
	keys:       [100]u64,
	rows:       int,
	projection: u64,
	keyed:      bool,
	selection:  Grid_Cell,
}

@(private = "file") grid_proj_destroy :: proc(r: ^Grid_Projection_Rig) {
	for &row in r.edits do for &e in row do edit.destroy(&e)
	bf.destroy(&r.gui)
}

@(private = "file") grid_proj_build :: proc(r: ^Grid_Projection_Rig, id: u64, height: f32 = 140) {
	data_grid(test_page(&r.gui), core.dark_theme(), id, {
		columns = {{title = "A"}, {title = "B"}}, rows = r.rows, selection = &r.selection, user = r,
		height = height, row_keys = r.keys[:r.rows] if r.keyed else nil, projection = r.projection,
		cell = proc(user: rawptr, row, col: int) -> ^edit.Edit {
			r := cast(^Grid_Projection_Rig)user
			return &r.edits[r.order[row]][col]
		},
	})
	bf.finish(&r.gui)
}

@(test)
data_grid_projection_reorder_preserves_selection_and_focus :: proc(t: ^testing.T) {
	id :: u64(810)
	r := Grid_Projection_Rig{
		gui = testutil.test_ui(t), rows = 3, projection = 1, keyed = true,
		order = {0 = 0, 1 = 1, 2 = 2}, keys = {0 = 10, 1 = 20, 2 = 30},
	}
	defer grid_proj_destroy(&r)
	keyed_cid := grid_cell_id(id, 2, 1, 0, r.keys[:3])
	testing.expect(t, keyed_cid != grid_cell_id(id, 2, 1, 0), "keyed cell ID must differ from positional ID")
	grid_proj_build(&r, id)
	field_20 := bf.sub(keyed_cid, core.Part.Field)
	testutil.click(&r.gui, field_20)
	testing.expect_value(t, r.selection, Grid_Cell{1, 0})
	testutil.type(&r.gui, "a")
	testing.expect_value(t, edit.value(&r.edits[1][0]), "a")
	r.order = {0 = 2, 1 = 0, 2 = 1}
	r.keys = {0 = 30, 1 = 10, 2 = 20}
	r.projection = 2
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{2, 0})
	testing.expect_value(t, grid_cell_id(id, 2, 2, 0, r.keys[:3]), keyed_cid)
	testing.expect_value(t, bf.focused(&r.gui), field_20)
	testutil.type(&r.gui, "b")
	testing.expect_value(t, edit.value(&r.edits[1][0]), "ab")
	r.projection = 3
	r.selection = Grid_Cell{1, 1}
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{1, 1})
}

@(test)
data_grid_projection_replacement_cancels_stale_focus_and_armed_row :: proc(t: ^testing.T) {
	id :: u64(820)
	r := Grid_Projection_Rig{gui = testutil.test_ui(t), rows = 100, projection = 1, keyed = true}
	defer grid_proj_destroy(&r)
	for i in 0 ..< 100 do r.keys[i] = u64(100 + i)
	grid_proj_build(&r, id, height = 84)
	testing.expect(t, bf.focus(&r.gui, id))
	testutil.key(&r.gui, .End)
	testing.expect_value(t, r.selection, Grid_Cell{99, 0})
	testing.expect_value(t, bf.focused(&r.gui), id)
	rows_state := bf.kept(&r.gui, id, core.Rows)
	rows_state.armed = 99
	for i in 0 ..< 100 do r.keys[i] = u64(500 + i)
	r.projection = 2
	grid_proj_build(&r, id, height = 84)
	testing.expect_value(t, bf.focused(&r.gui), id)
	testing.expect_value(t, rows_state.armed, -1)
	testutil.type(&r.gui, "z")
	testing.expect_value(t, edit.value(&r.edits[99][0]), "")
}

@(private = "file") Tree_Table_Rig :: struct {
	gui:    bf.UI,
	open:   [5]bool,
	cursor: int,
	seen:   [5]int,
}

@(private = "file")
tree_table_nodes := [5]Tree_Node{
	{label = "Root", badge = "2", tone = .Info}, {label = "Child", depth = 1},
	{label = "Grand", depth = 2}, {label = "Leaf", depth = 1}, {label = "Other"},
}

@(private = "file") tree_table_build :: proc(r: ^Tree_Table_Rig) {
	r.seen = {}
	columns := [3]Column{{title = "Name"}, {title = "Kind", width = 90}, {title = "Size", width = 60, align = .End}}
	tree_table(test_page(&r.gui), core.dark_theme(), 520, tree_table_nodes[:], r.open[:], &r.cursor, 112, {}, columns[:],
		proc(user: rawptr, node, column: int) -> string {
			r := cast(^Tree_Table_Rig)user
			r.seen[node] += 1
			return "" if column == 0 else ("kind" if column == 1 else "42")
		}, r)
	bf.finish(&r.gui)
}

@(test)
tree_table_builds_visible_hierarchy_in_columns_and_expands :: proc(t: ^testing.T) {
	r := Tree_Table_Rig{gui = testutil.test_ui(t), cursor = -1}
	defer bf.destroy(&r.gui)
	tree_table_build(&r)
	testing.expect(t, testutil.shown(&r.gui, "Name") > 0 && testutil.shown(&r.gui, "Kind") > 0, "tree table headers")
	testing.expect(t, r.seen[0] > 0 && r.seen[4] > 0, "roots build their cells")
	testing.expect(t, r.seen[1] == 0 && r.seen[2] == 0 && r.seen[3] == 0, "collapsed descendants are never built")
	testing.expect(t, testutil.shown(&r.gui, "kind") == 2 && testutil.shown(&r.gui, "42") == 2, "both columns build")
	testing.expect_value(t, testutil.shown(&r.gui, "Child"), 0)
	testing.expect_value(t, testutil.shown(&r.gui, "Root"), 1)
	list := testutil.rect_of(&r.gui, 520)
	testutil.click_at(&r.gui, list.x + 16, list.y + 14)
	tree_table_build(&r)
	testing.expect(t, r.open[0] && r.cursor == 0, "clicking the arrow expands and selects")
	testing.expect(t, r.seen[1] > 0 && r.seen[3] > 0, "open children build")
	testing.expect(t, r.seen[2] == 0, "a collapsed grandchild stays hidden")
	testing.expect_value(t, testutil.shown(&r.gui, "Grand"), 0)
}

@(test)
tree_arrow_hit_stops_at_first_cell_edge :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th, row_h := core.dark_theme(), core.row_height(core.dark_theme())
	tree_nodes := [7]Tree_Node{
		{label = "A"}, {label = "B", depth = 1}, {label = "C", depth = 2}, {label = "D", depth = 3},
		{label = "E", depth = 4}, {label = "F", depth = 5}, {label = "G", depth = 6},
	}
	open := [7]bool{0 = true, 1 = true, 2 = true, 3 = true, 4 = true, 5 = true}
	columns := [2]Column{{title = "Name", width = 80}, {title = "Kind", width = 90}}
	build :: proc(gui: ^bf.UI, nodes: []Tree_Node, open: []bool, columns: []Column) {
		tree_table(test_page(gui), core.dark_theme(), 530, nodes, open, height = 300, columns = columns)
		bf.finish(gui)
	}
	build(&gui, tree_nodes[:], open[:], columns[:])
	list := testutil.rect_of(&gui, 530)
	for c in ([]struct {
		d: int,
		want: bool,
	}{{5, true}, {2, false}}) {
		d := f32(c.d)
		testutil.click_at(&gui, list.x + th.space.md + d * TREE_INDENT + TREE_CHEVRON_W * 0.5, list.y + (d + 0.5) * row_h)
		build(&gui, tree_nodes[:], open[:], columns[:])
		testing.expect(t, open[c.d] == c.want)
	}
}

@(private = "file") Resize_Session_Rig :: struct {
	gui:           bf.UI,
	columns:       [2]Column,
	other_columns: [2]Column,
	widths:        [2]f32,
	replacement:   [2]f32,
}

@(private = "file") resize_session_build :: proc(r: ^Resize_Session_Rig, widths: []f32, alternate_columns := false) {
	columns := r.other_columns[:] if alternate_columns else r.columns[:]
	data_grid(test_page(&r.gui), core.dark_theme(), 730, {
		columns = columns, rows = 1, widths = widths,
		cell = proc(_: rawptr, _, _: int) -> ^edit.Edit { return nil },
	})
	bf.finish(&r.gui)
}

@(test)
resize_session_ends_when_the_binding_changes_or_the_capture_is_lost :: proc(t: ^testing.T) {
	r := Resize_Session_Rig{
		gui = testutil.test_ui(t), columns = {{title = "A"}, {title = "B"}},
		other_columns = {{title = "Replacement"}, {title = "B"}},
		widths = {140, 140}, replacement = {220, 220},
	}
	defer bf.destroy(&r.gui)
	resize_session_build(&r, r.widths[:])
	left := testutil.rect_of(&r.gui, bf.sub(730, core.Part.Head, 0))
	x, y := left.x + left.w - 1, left.y + left.h / 2
	Loss :: enum {Alt_Cols, Swap_Widths, Escape}
	for loss in Loss {
		resize_session_build(&r, r.widths[:])
		testutil.point(&r.gui, .Down, x, y)
		target, want, dx := &r.widths[0], r.widths[0], f32(40)
		switch loss {
		case .Alt_Cols:
			resize_session_build(&r, r.widths[:], alternate_columns = true)
		case .Swap_Widths:
			resize_session_build(&r, r.replacement[:])
			target, want, dx = &r.replacement[0], f32(220), 30
		case .Escape:
			testutil.key(&r.gui, .Escape)
			resize_session_build(&r, r.widths[:])
		}
		testutil.point(&r.gui, .Move, x + dx, y)
		testing.expect_value(t, target^, want)
		testutil.point(&r.gui, .Up, x + dx, y)
	}
}
