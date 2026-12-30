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
data_grid_edits_and_navigates_real_fields :: proc(t: ^testing.T) {
	r := Grid_Rig{gui = testutil.test_ui(t), widths = {140, 140}, values = {{}, {}, {}, {}}}
	defer grid_rig_destroy(&r)
	for &e in r.values {
		value, err := edit.init("old", r.gui.allocator)
		if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
		e = value
	}
	grid_test_build(&r)
	first := bf.sub(bf.sub(400, core.Part.Item, 0), core.Part.Field)
	testutil.click(&r.gui, first)
	testing.expect_value(t, r.selection, Grid_Cell{0, 0})
	testutil.type(&r.gui, "new")
	testing.expect(t, edit.value(&r.values[0]) == "oldnew", "typing edits the caller-owned cell editor")
	testutil.key(&r.gui, .Tab)
	testing.expect_value(t, r.selection, Grid_Cell{0, 1})
	testutil.key(&r.gui, .Escape)
	testing.expect_value(t, bf.focused(&r.gui), u64(0)) // Escape clears focus
	testutil.key(&r.gui, .Tab)
	// The rows container precedes the first field in focus order, so it takes the first Tab.
	testing.expect_value(t, bf.focused(&r.gui), u64(400))
	testing.expect_value(t, r.selection, Grid_Cell{0, 1})
	testutil.key(&r.gui, .Tab)
	testing.expect_value(t, bf.focused(&r.gui), first)
	testing.expect_value(t, r.selection, Grid_Cell{0, 0})
	grid_test_build(&r)
	left := testutil.rect_of(&r.gui, bf.sub(400, core.Part.Head, 0))
	testutil.point(&r.gui, .Down, left.x + left.w - 1, left.y + left.h/2)
	testutil.point(&r.gui, .Move, left.x + left.w + 25, left.y + left.h/2)
	testutil.point(&r.gui, .Up, left.x + left.w + 25, left.y + left.h/2)
	testing.expect(t, r.widths[0] > 140, "dragging a column handle changes caller-owned width")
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
		columns = {{title = "A"}, {title = "B", width = 80}, {title = "C", width = 60}}, rows = r.row_count if r.row_count > 0 else 100,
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
	testing.expect(t, st != nil)
	st.scroll.y = 1000 * 28
	grid_big_build(&r)
	testing.expect(t, r.calls > 0 && r.calls <= 30, "the visible window stays bounded")
	testing.expect(t, r.seen[99] && r.last_row == 99, "scrolling builds the final rows")
	testing.expect(t, !r.seen[0], "rows scrolled out are not built")

	// A click selects through the cell's context, without scanning rows or columns.
	st.scroll.y = 0
	grid_big_build(&r)
	r.calls = 0
	cell := bf.sub(bf.sub(410, core.Part.Item, u64(1*3 + 2)), core.Part.Field)
	testutil.click(&r.gui, cell)
	testing.expect_value(t, r.selection, Grid_Cell{1, 2})
	testing.expect_value(t, r.calls, 0)
	testutil.type(&r.gui, "x")
	testing.expect_value(t, edit.value(&r.values[1*3+2]), "x")

	// Focus and selection survive a frame boundary; Down moves to the editor below.
	grid_big_build(&r)
	testutil.key(&r.gui, .Down)
	testing.expect_value(t, r.selection, Grid_Cell{2, 2})
	testutil.type(&r.gui, "y")
	testing.expect_value(t, edit.value(&r.values[2*3+2]), "y")

	// Tab wraps across rows and lands in the next field.
	grid_big_build(&r)
	testutil.key(&r.gui, .Tab)
	testing.expect_value(t, r.selection, Grid_Cell{3, 0})
	testutil.type(&r.gui, "z")
	testing.expect_value(t, edit.value(&r.values[3*3+0]), "z")
	grid_big_build(&r)
	testutil.key(&r.gui, .Tab, shift = true)
	testing.expect_value(t, r.selection, Grid_Cell{2, 2})
	testing.expect(t, bf.focus(&r.gui, 410), "the grid list accepts keyboard focus")
	testutil.key(&r.gui, .End)
	// Row 99 is not built yet, so focus stays on the list until the rebuild reveals it.
	testing.expect_value(t, bf.focused(&r.gui), u64(410))
	grid_big_build(&r)
	testing.expect_value(t, r.selection, Grid_Cell{99, 2})
	last_field := bf.sub(bf.sub(410, core.Part.Item, u64(99*3+2)), core.Part.Field)
	testing.expect_value(t, bf.focused(&r.gui), last_field)
	last := testutil.rect_of(&r.gui, bf.sub(410, core.Part.Item, u64(99*3+2)))
	list := testutil.rect_of(&r.gui, 410)
	testing.expect(t, last.y >= list.y && last.y + last.h <= list.y + list.h, "keyboard navigation reveals the offscreen row")
	testutil.type(&r.gui, "x")
	testing.expect(t, edit.value(&r.values[99*3+2]) == "x", "the newly revealed editor receives text")

	// Reverse navigation from the list can defer focus to the first row too.
	testing.expect(t, bf.focus(&r.gui, 410), "the list can take focus intentionally")
	testutil.key(&r.gui, .Home)
	grid_big_build(&r)
	first_field := bf.sub(bf.sub(410, core.Part.Item, u64(2)), core.Part.Field)
	testing.expect_value(t, bf.focused(&r.gui), first_field)
	testutil.type(&r.gui, "y")
	testing.expect(t, edit.value(&r.values[2]) == "y", "reverse navigation focuses the selected editor")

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

	// Shrinking the data invalidates the old coordinate request.
	r.row_count = 100
	testing.expect(t, bf.focus(&r.gui, 410))
	testutil.key(&r.gui, .Home)
	grid_big_build(&r)
	testing.expect_value(t, bf.focused(&r.gui), first_field)
	testing.expect(t, bf.focus(&r.gui, 410))
	testutil.key(&r.gui, .End)
	testing.expect_value(t, bf.focused(&r.gui), u64(410))
	r.row_count = 2
	grid_big_build(&r)
	testing.expect_value(t, r.selection, Grid_Cell{1, 2})
	testing.expect_value(t, bf.focused(&r.gui), u64(410))

	// An explicit list focus with no pending navigation stays on the list.
	testing.expect(t, bf.focus(&r.gui, 410))
	grid_big_build(&r)
	testing.expect_value(t, bf.focused(&r.gui), u64(410))
}

@(test)
data_grid_resize_keeps_drag_state_across_frames :: proc(t: ^testing.T) {
	r := Grid_Rig{gui = testutil.test_ui(t), widths = {140, 140}, values = {{}, {}, {}, {}}}
	defer grid_rig_destroy(&r)
	grid_test_build(&r)
	left := testutil.rect_of(&r.gui, bf.sub(400, core.Part.Head, 0))
	y, x := left.y + left.h/2, left.x + left.w - 1
	testutil.point(&r.gui, .Down, x, y)
	grid_test_build(&r) // the press is still held after the frame is rebuilt
	testutil.point(&r.gui, .Move, x + 26, y)
	testing.expect(t, r.widths[0] > 140, "moving after a rebuild still resizes")
	width := r.widths[0]
	grid_test_build(&r)
	testing.expect_value(t, r.widths[0], width)
	testutil.point(&r.gui, .Up, x + 26, y)
	grid_test_build(&r)
	testing.expect(t, testutil.near(r.widths[0], 166), "the release keeps the dragged width")
	testing.expect_value(t, r.widths[1], f32(140))
	// After the drag ends the handle stops responding until pressed again.
	testutil.point(&r.gui, .Move, x + 80, y)
	testing.expect(t, testutil.near(r.widths[0], 166), "a move after release does not resize")
	// The next drag starts from the new width and respects the minimum.
	left = testutil.rect_of(&r.gui, bf.sub(400, core.Part.Head, 0))
	testutil.point(&r.gui, .Down, left.x + left.w - 1, left.y + left.h/2)
	testutil.point(&r.gui, .Move, left.x - 500, left.y + left.h/2)
	testutil.point(&r.gui, .Up, left.x - 500, left.y + left.h/2)
	testing.expect_value(t, r.widths[0], f32(32))
}

@(private = "file") Tree_Table_Rig :: struct {
	gui:       bf.UI,
	open:      [5]bool,
	cursor:    int,
	seen:      [5]int,
	header_ok: bool,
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
	r.header_ok = testutil.shown(&r.gui, "Name") > 0 && testutil.shown(&r.gui, "Kind") > 0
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
	testing.expect(t, r.header_ok, "multi-column tree table draws its headers")
	testing.expect(t, r.seen[0] > 0 && r.seen[4] > 0, "roots build their cells")
	testing.expect(t, r.seen[1] == 0 && r.seen[2] == 0 && r.seen[3] == 0, "collapsed descendants are never built")
	testing.expect(t, testutil.shown(&r.gui, "kind") == 2 && testutil.shown(&r.gui, "42") == 2, "each visible node builds every column")
	testing.expect_value(t, testutil.shown(&r.gui, "Child"), 0)

	// The arrow opens Root and selects it; children take the rows below.
	tree_table_click(&r, 0, 0, arrow = true)
	testing.expect(t, r.open[0] && r.cursor == 0, "clicking the arrow expands and selects")
	testing.expect(t, r.seen[1] > 0 && r.seen[3] > 0, "open children build")
	testing.expect(t, r.seen[2] == 0, "a collapsed grandchild stays hidden")
	testing.expect(t, testutil.shown(&r.gui, "Grand") == 0)

	// Keyboard: Right opens Child, then steps into Grand; Left walks back to the parent.
	testutil.key(&r.gui, .Down)
	tree_table_build(&r)
	testing.expect_value(t, r.cursor, 1)
	testutil.key(&r.gui, .Right)
	tree_table_build(&r)
	testing.expect(t, r.open[1] && r.cursor == 1)
	testing.expect(t, r.seen[2] > 0, "expanding Child builds Grand")
	testutil.key(&r.gui, .Right)
	tree_table_build(&r)
	testing.expect_value(t, r.cursor, 2)
	testutil.key(&r.gui, .Left)
	tree_table_build(&r)
	testing.expect_value(t, r.cursor, 1)
	testutil.key(&r.gui, .Left)
	tree_table_build(&r)
	testing.expect(t, !r.open[1] && r.cursor == 1, "Left closes Child")
	testutil.key(&r.gui, .Enter)
	tree_table_build(&r)
	testing.expect(t, r.open[1], "Enter toggles the node")
}

@(test)
tree_table_keeps_expansion_when_flags_are_omitted :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	nodes := [3]Tree_Node{{label = "A"}, {label = "B", depth = 1}, {label = "C"}}
	cursor := -1
	build :: proc(gui: ^bf.UI, nodes: []Tree_Node, cursor: ^int) {
		tree_table(test_page(gui), core.dark_theme(), 521, nodes, nil, cursor, 140)
		bf.finish(gui)
	}
	build(&gui, nodes[:], &cursor)
	testing.expect_value(t, testutil.shown(&gui, "B"), 0)
	list := testutil.rect_of(&gui, 521)
	testutil.click_at(&gui, list.x + 16, list.y + 14)
	build(&gui, nodes[:], &cursor)
	testing.expect_value(t, testutil.shown(&gui, "B"), 1)
	st := bf.kept(&gui, 521, Tree_Table_State)
	testing.expect(t, st != nil && st.open[0] && cursor == 0)
}

@(test)
tree_arrow_hit_stops_at_first_cell_edge :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	row_h := core.row_height(th)
	// Depth 5 puts its arrow at x 98 ..< 114 of the list. A 80px first column ends at x 88, so that arrow is clipped.
	nodes := [7]Tree_Node{
		{label = "A"}, {label = "B", depth = 1}, {label = "C", depth = 2}, {label = "D", depth = 3},
		{label = "E", depth = 4}, {label = "F", depth = 5}, {label = "G", depth = 6},
	}
	open := [7]bool{0 = true, 1 = true, 2 = true, 3 = true, 4 = true, 5 = true}
	columns := [2]Column{{title = "Name", width = 80}, {title = "Kind", width = 90}}
	build :: proc(gui: ^bf.UI, nodes: []Tree_Node, open: []bool, columns: []Column) {
		tree_table(test_page(gui), core.dark_theme(), 530, nodes, open, height = 300, columns = columns)
		bf.finish(gui)
	}
	build(&gui, nodes[:], open[:], columns[:])
	list := testutil.rect_of(&gui, 530)
	testutil.click_at(&gui, list.x + th.space.md + 5*TREE_INDENT + TREE_CHEVRON_W*0.5, list.y + 5.5*row_h)
	build(&gui, nodes[:], open[:], columns[:])
	testing.expect(t, open[5], "an arrow clipped out of the first cell does not toggle its node")

	testutil.click_at(&gui, list.x + th.space.md + 2*TREE_INDENT + TREE_CHEVRON_W*0.5, list.y + 2.5*row_h)
	build(&gui, nodes[:], open[:], columns[:])
	testing.expect(t, !open[2], "an arrow inside the first cell still toggles its node")

	// tree_view has no columns, so its arrow keeps the full box at the same depth.
	view_open := [7]bool{0 = true, 1 = true, 2 = true, 3 = true, 4 = true, 5 = true}
	build_view :: proc(gui: ^bf.UI, nodes: []Tree_Node, open: []bool) {
		tree_view(test_page(gui), core.dark_theme(), 531, nodes, Tree{expanded = open, height = 300})
		bf.finish(gui)
	}
	build_view(&gui, nodes[:], view_open[:])
	view_list := testutil.rect_of(&gui, 531)
	testutil.click_at(&gui, view_list.x + th.space.md + 5*TREE_INDENT + TREE_CHEVRON_W*0.5, view_list.y + 5.5*row_h)
	build_view(&gui, nodes[:], view_open[:])
	testing.expect(t, !view_open[5], "tree_view keeps its arrow box at depth 5")
}

@(test)
tree_table_without_columns_reads_cell_zero_with_label_fallback :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	Cell_Rig :: struct {
		calls:  [2]int,
		other:  bool, // set when the callback reads a column other than 0
	}
	r := Cell_Rig{}
	nodes := [2]Tree_Node{{label = "Alpha"}, {label = "Beta"}}
	tree_table(test_page(&gui), core.dark_theme(), 540, nodes[:], nil, height = 80,
		cell = proc(user: rawptr, node, column: int) -> string {
			x := cast(^Cell_Rig)user
			if column != 0 do x.other = true
			x.calls[node] += 1
			return "Custom" if node == 0 else ""
		}, user = &r)
	bf.finish(&gui)
	testing.expect(t, r.calls[0] > 0 && r.calls[1] > 0, "the cell callback runs for each node at column 0")
	testing.expect(t, !r.other, "a tree without columns reads only column 0")
	testing.expect_value(t, testutil.shown(&gui, "Custom"), 1)
	testing.expect_value(t, testutil.shown(&gui, "Beta"), 1) // an empty result falls back to the label
	testing.expect_value(t, testutil.shown(&gui, "Alpha"), 0)
}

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
	if !testing.expect(t, testutil.has(&gui, mono_field) && testutil.has(&gui, plain_field), "each cell builds its field") do return
	testing.expect(t, gui.items[gui.indices[mono_field]].style.mono, "a mono column sets mono on its text field")
	testing.expect(t, !gui.items[gui.indices[plain_field]].style.mono, "a proportional column keeps its text field proportional")
}

@(test)
data_grid_resize_starts_from_rendered_width_when_unset :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	build :: proc(gui: ^bf.UI, id: u64, columns: []Column, widths: []f32) {
		data_grid(test_page(gui), core.dark_theme(), id, {
			columns = columns, widths = widths, height = 140,
			cell = proc(user: rawptr, row, column: int) -> ^edit.Edit {return nil},
		})
		bf.finish(gui)
	}
	// A column with col.width 140 and no caller width starts its drag at 140, not at the 32px minimum.
	widths := [2]f32{}
	columns := [2]Column{{title = "A", width = 140}, {title = "B"}}
	build(&gui, 460, columns[:], widths[:])
	handle := testutil.rect_of(&gui, bf.sub(460, core.Part.Head, 0))
	x, y := handle.x + handle.w*0.5, handle.y + handle.h*0.5
	testutil.point(&gui, .Down, x, y)
	build(&gui, 460, columns[:], widths[:])
	testutil.point(&gui, .Move, x + 26, y)
	testutil.point(&gui, .Up, x + 26, y)
	build(&gui, 460, columns[:], widths[:])
	testing.expect(t, testutil.near(widths[0], 166), "an unset fixed column drags from its 140px width")

	// A flex column starts from its rendered width. A press without a move keeps it, then a drag adds to it.
	flex_widths := [2]f32{}
	flex := [2]Column{{title = "A"}, {title = "B", width = 80}}
	build(&gui, 461, flex[:], flex_widths[:])
	handle = testutil.rect_of(&gui, bf.sub(461, core.Part.Head, 0))
	x, y = handle.x + handle.w*0.5, handle.y + handle.h*0.5
	testutil.point(&gui, .Down, x, y)
	build(&gui, 461, flex[:], flex_widths[:])
	testutil.point(&gui, .Up, x, y)
	build(&gui, 461, flex[:], flex_widths[:])
	rendered := flex_widths[0]
	testing.expect(t, rendered > 32, "a press on an unset flex column keeps its rendered width")

	handle = testutil.rect_of(&gui, bf.sub(461, core.Part.Head, 0))
	x, y = handle.x + handle.w*0.5, handle.y + handle.h*0.5
	testutil.point(&gui, .Down, x, y)
	build(&gui, 461, flex[:], flex_widths[:])
	testutil.point(&gui, .Move, x + 26, y)
	testutil.point(&gui, .Up, x + 26, y)
	build(&gui, 461, flex[:], flex_widths[:])
	testing.expect(t, testutil.near(flex_widths[0], rendered + 26), "a flex column drags from its rendered width")
}
