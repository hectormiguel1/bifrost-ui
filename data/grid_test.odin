#+build !js
package data

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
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
	page := test_page(&r.gui)
	data_grid(page, core.dark_theme(), 400, {columns = {{title = "A"}, {title = "B"}}, rows = 2,
		cell = proc(user: rawptr, row, col: int) -> ^edit.Edit {return &(cast(^Grid_Rig)user).values[row*2+col]},
		widths = r.widths[:], selection = &r.selection, user = r, height = 140})
	bf.finish(&r.gui)
}

@(test)
data_grid_resize_keeps_drag_state_across_frames :: proc(t: ^testing.T) {
	r := Grid_Rig{gui = testutil.test_ui(t), widths = {140, 140}, values = {{}, {}, {}, {}}}
	defer grid_rig_destroy(&r)
	grid_test_build(&r)
	left := testutil.rect_of(&r.gui, bf.sub(400, core.Part.Head, 0))
	y, x := left.y + left.h / 2, left.x + left.w - 1
	testutil.point(&r.gui, .Down, x, y)
	grid_test_build(&r) // the press is still held after the frame is rebuilt
	testutil.point(&r.gui, .Up, x, y, .Secondary) // a wrong-button release does not end the drag
	testutil.point(&r.gui, .Move, x + 26, y)
	testing.expect(t, r.widths[0] > 140, "moving after a rebuild still resizes")
	width := r.widths[0]
	grid_test_build(&r)
	testing.expect_value(t, r.widths[0], width)
	testutil.point(&r.gui, .Up, x + 26, y)
	grid_test_build(&r)
	testing.expect(t, testutil.near(r.widths[0], 166), "the release keeps the dragged width")
	testing.expect_value(t, r.widths[1], f32(140))
	// The next drag starts from the new width and respects the minimum.
	left = testutil.rect_of(&r.gui, bf.sub(400, core.Part.Head, 0))
	testutil.point(&r.gui, .Down, left.x + left.w - 1, left.y + left.h / 2)
	testutil.point(&r.gui, .Move, left.x - 500, left.y + left.h / 2)
	testutil.point(&r.gui, .Up, left.x - 500, left.y + left.h / 2)
	testing.expect_value(t, r.widths[0], f32(32))
}

// An unset width starts its drag from what the column renders: a fixed column from col.width, a
// flex column from its rendered width. A press without a move keeps that width.
@(test)
data_grid_resize_starts_from_rendered_width_when_unset :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	grid_unset_build :: proc(gui: ^bf.UI, id: u64, columns: []Column, widths: []f32) {
		data_grid(test_page(gui), core.dark_theme(), id, {
			columns = columns, widths = widths, height = 140,
			cell = proc(user: rawptr, row, column: int) -> ^edit.Edit {return nil},
		})
		bf.finish(gui)
	}
	// Presses the first handle, rebuilds so the session must survive the frame, then drags by dx.
	drag :: proc(gui: ^bf.UI, id: u64, columns: []Column, widths: []f32, dx: f32) {
		handle := testutil.rect_of(gui, bf.sub(id, core.Part.Head, 0))
		x, y := handle.x + handle.w * 0.5, handle.y + handle.h * 0.5
		testutil.point(gui, .Down, x, y)
		grid_unset_build(gui, id, columns, widths)
		testutil.point(gui, .Move, x + dx, y)
		testutil.point(gui, .Up, x + dx, y)
		grid_unset_build(gui, id, columns, widths)
	}
	// A column with col.width 140 and no caller width starts its drag at 140, not at the 32px minimum.
	widths := [2]f32{}
	columns := [2]Column{{title = "A", width = 140}, {title = "B"}}
	grid_unset_build(&gui, 460, columns[:], widths[:])
	drag(&gui, 460, columns[:], widths[:], 26)
	testing.expect(t, testutil.near(widths[0], 166), "an unset fixed column drags from its 140px width")

	// A flex column starts from its rendered width, not from the 32px minimum: a press writes it,
	// and a later drag adds to it.
	flex_widths := [2]f32{}
	flex := [2]Column{{title = "A"}, {title = "B", width = 80}}
	grid_unset_build(&gui, 461, flex[:], flex_widths[:])
	handle := testutil.rect_of(&gui, bf.sub(461, core.Part.Head, 0))
	x, y := handle.x + handle.w * 0.5, handle.y + handle.h * 0.5
	testutil.point(&gui, .Down, x, y)
	grid_unset_build(&gui, 461, flex[:], flex_widths[:])
	testutil.point(&gui, .Up, x, y)
	grid_unset_build(&gui, 461, flex[:], flex_widths[:])
	rendered := flex_widths[0]
	testing.expect(t, rendered > 32, "a press on an unset flex column keeps its rendered width")
	drag(&gui, 461, flex[:], flex_widths[:], 26)
	testing.expect(t, testutil.near(flex_widths[0], rendered + 26), "a flex column drags from its rendered width")
}

@(private = "file") Grid_Big_Rig :: struct {
	gui:       bf.UI,
	values:    [300]edit.Edit,
	widths:    [3]f32,
	selection: Grid_Cell,
	calls:     int,
	last_row:  int,
	seen:      [100]bool,
	row_count: int,
	replace_last: bool,
	replacement: edit.Edit,
}

@(private = "file") grid_big_build :: proc(r: ^Grid_Big_Rig) {
	r.calls, r.last_row = 0, -1
	for &on in r.seen do on = false
	data_grid(test_page(&r.gui), core.dark_theme(), 410, {
		columns = {{title = "A"}, {title = "B"}, {title = "C"}}, rows = r.row_count if r.row_count > 0 else 100,
		cell = proc(user: rawptr, row, col: int) -> ^edit.Edit {
			r := cast(^Grid_Big_Rig)user
			r.calls += 1
			r.last_row = max(r.last_row, row)
			r.seen[row] = true
			if r.replace_last && row == 99 && col == 2 do return &r.replacement
			return &r.values[row*3+col]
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
		edit.destroy(&r.replacement)
		bf.destroy(&r.gui)
	}
	grid_big_build(&r)
	testing.expect(t, r.calls > 0 && r.calls <= 30, "only the rows in view are built")
	testing.expect(t, !r.seen[99] && !r.seen[50], "rows far below the viewport are never built")
	grid_big_build(&r)

	// Scrolling builds the last rows and drops the first ones from the frame.
	st := bf.kept(&r.gui, 410, core.Rows)
	st.scroll.y = 1000 * 28
	grid_big_build(&r)
	testing.expect(t, r.calls > 0 && r.calls <= 30, "the visible window stays bounded")
	testing.expect(t, r.seen[99] && r.last_row == 99, "scrolling builds the final rows")
	testing.expect(t, !r.seen[0], "rows scrolled out are not built")

	// A click selects through the cell's context, without scanning rows or columns.
	st.scroll.y = 0
	grid_big_build(&r)
	r.calls = 0
	testutil.click(&r.gui, bf.sub(bf.sub(410, core.Part.Item, u64(1 * 3 + 2)), core.Part.Field))
	testing.expect_value(t, r.selection, Grid_Cell{1, 2})
	testing.expect_value(t, r.calls, 0)
	testutil.type(&r.gui, "x")
	testing.expect_value(t, edit.value(&r.values[1 * 3 + 2]), "x")

	// Down moves to the editor below; Tab wraps across rows; Shift+Tab returns to column 2.
	grid_big_build(&r)
	testutil.key(&r.gui, .Down)
	testing.expect_value(t, r.selection, Grid_Cell{2, 2})
	grid_big_build(&r)
	testutil.key(&r.gui, .Tab)
	testing.expect_value(t, r.selection, Grid_Cell{3, 0})
	grid_big_build(&r)
	testutil.key(&r.gui, .Tab, shift = true)
	testing.expect_value(t, r.selection, Grid_Cell{2, 2})

	// End defers focus to a rebuild when the row is not built yet, then reveals the row.
	grid_big_build(&r)
	testing.expect(t, bf.focus(&r.gui, 410), "the grid list accepts keyboard focus")
	testutil.key(&r.gui, .End)
	// Row 99 is not built yet, so focus stays on the list until the rebuild reveals it.
	testing.expect_value(t, bf.focused(&r.gui), u64(410))
	grid_big_build(&r)
	testing.expect_value(t, r.selection, Grid_Cell{99, 2})
	last_field := bf.sub(bf.sub(410, core.Part.Item, u64(99 * 3 + 2)), core.Part.Field)
	testing.expect_value(t, bf.focused(&r.gui), last_field)
	testutil.type(&r.gui, "x")
	testing.expect(t, edit.value(&r.values[99 * 3 + 2]) == "x", "the newly revealed editor receives text")

	// Home scrolls back to row 0 so row 99 is unbuilt before the replacement check.
	testing.expect(t, bf.focus(&r.gui, 410), "the list can take focus intentionally")
	testutil.key(&r.gui, .Home)
	grid_big_build(&r)
	first_field := bf.sub(bf.sub(410, core.Part.Item, u64(2)), core.Part.Field)
	testing.expect_value(t, bf.focused(&r.gui), first_field)

	// An editor replacement invalidates the request without dereferencing the old editor pointer.
	edit_value, err := edit.init("replacement", r.gui.allocator)
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
	r.replacement = edit_value
	testing.expect(t, bf.focus(&r.gui, 410))
	testutil.key(&r.gui, .End)
	r.replace_last = true
	grid_big_build(&r)
	testing.expect_value(t, bf.focused(&r.gui), u64(410))
	r.replace_last = false

	// Shrinking the data invalidates the pending coordinate request and clamps the selection.
	r.row_count = 100
	testing.expect(t, bf.focus(&r.gui, 410))
	testutil.key(&r.gui, .Home)
	grid_big_build(&r)
	testing.expect_value(t, bf.focused(&r.gui), first_field)
	testing.expect(t, bf.focus(&r.gui, 410))
	testutil.key(&r.gui, .End)
	r.row_count = 2
	grid_big_build(&r)
	testing.expect_value(t, bf.focused(&r.gui), u64(410))
	testing.expect_value(t, r.selection, Grid_Cell{1, 2})
}

// Reordering rows for a new projection keeps the selection on its key, and the moved field keeps
// focus and its text.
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
	for &row in r.edits {
		for &e in row do edit.destroy(&e)
	}
	bf.destroy(&r.gui)
}

@(private = "file") grid_proj_build :: proc(r: ^Grid_Projection_Rig, id: u64, height: f32 = 140) {
	keys := r.keys[:r.rows] if r.keyed else nil
	data_grid(test_page(&r.gui), core.dark_theme(), id, {
		columns    = {{title = "A"}, {title = "B"}},
		rows       = r.rows,
		cell       = proc(user: rawptr, row, col: int) -> ^edit.Edit {
			r := cast(^Grid_Projection_Rig)user
			return &r.edits[r.order[row]][col]
		},
		selection  = &r.selection,
		user       = r,
		height     = height,
		row_keys   = keys,
		projection = r.projection,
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

	// Keyed IDs are namespaced and stable by key+column, positional IDs match the legacy formula.
	keyed_cid := grid_cell_id(id, 2, 1, 0, r.keys[:3])
	testing.expect(t, keyed_cid != grid_cell_id(id, 2, 1, 0), "keyed cell ID must differ from positional ID")

	grid_proj_build(&r, id)
	field_20 := bf.sub(keyed_cid, core.Part.Field)
	testutil.click(&r.gui, field_20)
	testing.expect_value(t, r.selection, Grid_Cell{1, 0})
	testutil.type(&r.gui, "a")
	testing.expect_value(t, edit.value(&r.edits[1][0]), "a")

	// Key 20 moves from row 1 to row 2 and the projection bumps: the selection follows the key and
	// the field keeps focus and its text.
	r.order = {0 = 2, 1 = 0, 2 = 1}
	r.keys = {0 = 30, 1 = 10, 2 = 20}
	r.projection = 2
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{2, 0})
	testing.expect_value(t, grid_cell_id(id, 2, 2, 0, r.keys[:3]), keyed_cid)
	testing.expect_value(t, bf.focused(&r.gui), field_20)
	testutil.type(&r.gui, "b")
	testing.expect_value(t, edit.value(&r.edits[1][0]), "ab")

	// A direct caller selection change on the projection bump wins over the preserved key.
	r.projection = 3
	r.selection = Grid_Cell{1, 1}
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{1, 1})
}

// A replacement grid with a bumped projection cancels a stale deferred focus and the armed row.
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

	// Same-length replacement with the same edit slot addresses and a bumped projection.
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
	{label = "Root", badge = "2", tone = .Info},
	{label = "Child", depth = 1},
	{label = "Grand", depth = 2},
	{label = "Leaf", depth = 1},
	{label = "Other"},
}

@(private = "file") tree_table_build :: proc(r: ^Tree_Table_Rig) {
	r.seen = {}
	columns := [3]Column{{title = "Name"}, {title = "Kind", width = 90}, {title = "Size", width = 60, align = .End}}
	page := test_page(&r.gui)
	tree_table(page, core.dark_theme(), 520, tree_table_nodes[:], r.open[:], &r.cursor, 112, {}, columns[:],
		proc(user: rawptr, node, column: int) -> string {
			r := cast(^Tree_Table_Rig)user
			r.seen[node] += 1
			if column == 0 do return ""
			if column == 1 do return "kind"
			return "42"
		}, r)
	bf.finish(&r.gui)
}

@(private = "file") tree_table_click :: proc(r: ^Tree_Table_Rig, row, depth: int, arrow := false) {
	list := testutil.rect_of(&r.gui, 520)
	x := list.x + 8 + f32(depth) * TREE_INDENT + 8 if arrow else list.x + 260
	testutil.click_at(&r.gui, x, list.y + (f32(row) + 0.5) * 28)
	tree_table_build(r)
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
	// An empty cell falls back to the node label.
	testing.expect_value(t, testutil.shown(&r.gui, "Root"), 1)

	// The arrow opens Root and selects it; children take the rows below.
	tree_table_click(&r, 0, 0, arrow = true)
	testing.expect(t, r.open[0] && r.cursor == 0, "clicking the arrow expands and selects")
	testing.expect(t, r.seen[1] > 0 && r.seen[3] > 0, "open children build")
	testing.expect(t, r.seen[2] == 0, "a collapsed grandchild stays hidden")
	testing.expect_value(t, testutil.shown(&r.gui, "Grand"), 0)
}

// A table clips the arrow to its first cell: the depth-5 arrow sits past an 80px column and does not toggle.
@(test)
tree_arrow_hit_stops_at_first_cell_edge :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	row_h := core.row_height(th)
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
	testutil.click_at(&gui, list.x + th.space.md + 5 * TREE_INDENT + TREE_CHEVRON_W * 0.5, list.y + 5.5 * row_h)
	build(&gui, tree_nodes[:], open[:], columns[:])
	testing.expect(t, open[5], "an arrow clipped out of the first cell does not toggle its node")

	testutil.click_at(&gui, list.x + th.space.md + 2 * TREE_INDENT + TREE_CHEVRON_W * 0.5, list.y + 2.5 * row_h)
	build(&gui, tree_nodes[:], open[:], columns[:])
	testing.expect(t, !open[2], "an arrow inside the first cell still toggles its node")
}

// A mono column builds mono text fields; a proportional column keeps its fields proportional.
@(test)
data_grid_fields_follow_column_mono :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	values: [2]edit.Edit
	defer {for &e in values do edit.destroy(&e)}
	for &e in values {
		value, err := edit.init("0x1F", gui.allocator)
		if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
		e = value
	}
	columns := [2]Column{{title = "Code", mono = true}, {title = "Name"}}
	data_grid(test_page(&gui), core.dark_theme(), 450, {
		columns = columns[:], rows = 1, height = 140, user = &values,
		cell = proc(user: rawptr, row, column: int) -> ^edit.Edit {
			return &(cast(^[2]edit.Edit)user)[column]
		},
	})
	bf.finish(&gui)
	mono_field := bf.sub(bf.sub(450, core.Part.Item, 0), core.Part.Field)
	plain_field := bf.sub(bf.sub(450, core.Part.Item, 1), core.Part.Field)
	if !testing.expect(t, testutil.has(&gui, mono_field) && testutil.has(&gui, plain_field), "fields built") do return
	testing.expect(t, gui.items[gui.indices[mono_field]].style.mono, "a mono column sets mono on its text field")
	testing.expect(t, !gui.items[gui.indices[plain_field]].style.mono, "a plain column keeps mono off")
}

// A resize session binds to the widths slice and the column descriptors, so a rebuild that replaces
// either ends the drag; removing the handle, a blur or Escape end it too. None of them write.
@(private = "file") Resize_Session_Rig :: struct {
	gui:           bf.UI,
	columns:       [2]Column,
	other_columns: [2]Column,
	widths:        [2]f32,
	replacement:   [2]f32,
	column_count:  int,
}

@(private = "file") resize_session_build :: proc(r: ^Resize_Session_Rig, widths: []f32, alternate_columns := false) {
	columns := r.columns[:r.column_count]
	if alternate_columns do columns = r.other_columns[:r.column_count]
	data_grid(test_page(&r.gui), core.dark_theme(), 730, {
		columns = columns, rows = 1,
		cell = proc(_: rawptr, _, _: int) -> ^edit.Edit {return nil},
		widths = widths,
	})
	bf.finish(&r.gui)
}

@(test)
resize_session_ends_when_the_binding_changes_or_the_capture_is_lost :: proc(t: ^testing.T) {
	r := Resize_Session_Rig{
		gui = testutil.test_ui(t), columns = {{title = "A"}, {title = "B"}},
		other_columns = {{title = "Replacement"}, {title = "B"}},
		widths = {140, 140}, replacement = {220, 220}, column_count = 2,
	}
	defer bf.destroy(&r.gui)
	resize_session_build(&r, r.widths[:])
	left := testutil.rect_of(&r.gui, bf.sub(730, core.Part.Head, 0))
	x, y := left.x + left.w - 1, left.y + left.h / 2
	testutil.point(&r.gui, .Down, x, y)
	resize_session_build(&r, r.widths[:], alternate_columns = true)
	testutil.point(&r.gui, .Move, x + 40, y)
	testing.expect_value(t, r.widths[0], f32(140))
	testutil.point(&r.gui, .Up, x + 40, y)

	// A new widths slice ends the session too: the drag writes nothing into the replacement.
	resize_session_build(&r, r.widths[:])
	testutil.point(&r.gui, .Down, x, y)
	resize_session_build(&r, r.replacement[:])
	testutil.point(&r.gui, .Move, x + 30, y)
	testing.expect_value(t, r.replacement[0], f32(220))
	testutil.point(&r.gui, .Up, x + 30, y)

	// Removing the dragged handle ends the session; restoring it does not revive the drag.
	resize_session_build(&r, r.widths[:])
	testutil.point(&r.gui, .Down, x, y)
	r.column_count = 1
	resize_session_build(&r, r.widths[:1])
	r.column_count = 2
	resize_session_build(&r, r.widths[:])
	testutil.point(&r.gui, .Move, x + 40, y)
	testing.expect_value(t, r.widths[0], f32(140))

	// Losing the capture ends it as well, by blur or by Escape.
	for loss in enum {Blur, Escape} {
		resize_session_build(&r, r.widths[:])
		testutil.point(&r.gui, .Down, x, y)
		if loss == .Blur {
			bf.dispatch(&r.gui, {kind = .Blur})
		} else {
			testutil.key(&r.gui, .Escape)
		}
		resize_session_build(&r, r.widths[:])
		width := r.widths[0]
		testutil.point(&r.gui, .Move, x + 40, y)
		testing.expect_value(t, r.widths[0], width)
	}
}
