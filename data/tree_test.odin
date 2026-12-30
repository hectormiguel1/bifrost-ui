#+build !js
package data

import bf "bifrost:."
import "bifrost:input"
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

@(private = "file")
Tree_Rig :: struct {
	gui:       bf.UI,
	open:      [7]bool,
	node:      int,
	activated: int,
	kept:      bool, // the tree keeps the flags and the cursor
}

// The handlers read the nodes after the build, so they outlive it.
@(private = "file")
nodes := [7]Tree_Node {
	{label = "Root"}, {label = "A", depth = 1, badge = "2", tone = .Info}, {label = "A1", depth = 2}, {label = "A2", depth = 2},
	{label = "B", depth = 1}, {label = "Other"}, {label = "C", depth = 1},
}

@(private = "file")
tree_build :: proc(r: ^Tree_Rig) {
	o := Tree{height = 224, user = r, activate = proc(user: rawptr, node: int) {
		(cast(^Tree_Rig)user).activated = node
	}}
	if !r.kept do o.expanded, o.cursor = r.open[:], &r.node
	tree_view(test_page(&r.gui), core.dark_theme(), 1, nodes[:], o)
	bf.finish(&r.gui)
}

// Clicks the row, on its arrow or on its label.
@(private = "file")
tree_click :: proc(r: ^Tree_Rig, row, depth: int, arrow := false) {
	x := 8 + f32(depth) * TREE_INDENT + 8 if arrow else 300
	testutil.click_at(&r.gui, x, (f32(row) + 0.5) * 28)
	// Opening or closing a node invalidates the finished tree, so a new frame follows.
	tree_build(r)
}

@(test)
tree_view_opens_closes_and_walks :: proc(t: ^testing.T) {
	r := Tree_Rig{gui = testutil.test_ui(t), node = -1, activated = -1}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	tree_build(&r)
	// Closed, the two roots are the only rows.
	tree_click(&r, 1, 0)
	testing.expect_value(t, r.node, 5)
	tree_click(&r, 2, 0)
	testing.expect_value(t, r.node, 5)

	// The arrow opens a node and selects it; its children take the rows under it.
	tree_click(&r, 0, 0, arrow = true)
	testing.expect(t, r.open[0] && r.node == 0)
	tree_click(&r, 2, 1)
	testing.expect_value(t, r.node, 4)
	tree_click(&r, 3, 0)
	testing.expect_value(t, r.node, 5)
	// A click beside the arrow selects without toggling, and so does one on a leaf's indent.
	tree_click(&r, 0, 0)
	tree_click(&r, 2, 1, arrow = true)
	testing.expect(t, r.open[0] && !r.open[4] && r.node == 4)

	Step :: struct {
		key:  enum {Up, Down, Left, Right, Enter},
		node: int,
		open: [7]bool,
	}
	steps := []Step {
		{.Up, 1, {0 = true}},
		{.Right, 1, {0 = true, 1 = true}},  // opens A
		{.Right, 2, {0 = true, 1 = true}},  // then steps into it
		{.Right, 2, {0 = true, 1 = true}},  // a leaf has nowhere to go
		{.Down, 3, {0 = true, 1 = true}},
		{.Left, 1, {0 = true, 1 = true}},   // a leaf goes to its parent
		{.Left, 1, {0 = true}},             // an open node closes
		{.Left, 0, {0 = true}},
		{.Left, 0, {}},
		{.Left, 0, {}},                     // a closed root stays
		{.Down, 5, {}},
		{.Enter, 5, {5 = true}},            // Enter activates and toggles
		{.Down, 6, {5 = true}},
	}
	for s, i in steps {
		switch s.key {
		case .Up:    testutil.key(gui, .Up)
		case .Down:  testutil.key(gui, .Down)
		case .Left:  testutil.key(gui, .Left)
		case .Right: testutil.key(gui, .Right)
		case .Enter: testutil.key(gui, .Enter)
		}
		tree_build(&r)
		testing.expectf(t, r.node == s.node && r.open == s.open, "step %d %v: node %d, open %v", i, s.key, r.node, r.open)
	}
	testing.expect_value(t, r.activated, 5)

	// A double click activates and toggles; a leaf only activates.
	tree_click(&r, 1, 0)
	tree_click(&r, 1, 0)
	testing.expect(t, r.activated == 5 && !r.open[5])
	tree_click(&r, 0, 0)
	tree_click(&r, 0, 0)
	testing.expect(t, r.activated == 0 && r.open[0])
	tree_click(&r, 2, 1)
	tree_click(&r, 2, 1)
	testing.expect(t, r.activated == 4 && r.open == [7]bool{0 = true})

	// Badges draw as pills, and only while their row is open to view.
	fill, _, _ := core.tone_soft(core.dark_theme(), .Info)
	testing.expect_value(t, testutil.count_color(gui.quads, fill), 1)
	tree_click(&r, 0, 0, arrow = true)
	testing.expect_value(t, testutil.count_color(gui.quads, fill), 0)

	// With nothing passed in, the tree keeps the flags and the cursor itself.
	r.kept = true
	r.open, r.node = {}, -1
	tree_build(&r)
	st := bf.kept(gui, 1, Tree_State)
	testing.expect(t, st != nil && len(st.open) == 7)
	tree_click(&r, 0, 0, arrow = true)
	tree_click(&r, 1, 1, arrow = true)
	tree_click(&r, 3, 2)
	st = bf.kept(gui, 1, Tree_State)
	testing.expect(t, st.open[0] && st.open[1] && st.node == 3 && r.open == {} && r.node == -1)
}

@(private = "file")
List_Rig :: struct {
	gui:       bf.UI,
	o:         List,
	built:     int,
	activated: int,
	hits:      testutil.Hits,
	tiles:     [3]Tile,
	grid:      bf.Element,
}

@(private = "file")
list_build :: proc(r: ^List_Rig) {
	th := core.dark_theme()
	r.built = 0
	page := test_page(&r.gui)
	r.tiles[0] = list_tile(page, th, 2, "Plain", style = {on_click = testutil.hit, user = &r.hits})
	r.tiles[1] = list_tile(page, th, 0, "Two lines", "with a subtitle", selected = true)
	controls.icon(r.tiles[1].leading, .Dot, th.colors.muted)
	controls.button(r.tiles[1].trailing, th, 3, "Edit", .Ghost, {on_click = testutil.hit, user = &r.hits})
	props := [4]Property{{name = "Transform", header = true}, {name = "X", value = "1.5", dirty = true}, {name = "Y", value = "2"}, {name = "Z", value = "bad", tone = .Danger}}
	r.grid = property_grid(page, th, props[:])
	o := r.o
	o.user = r
	o.activate = proc(user: rawptr, row: int) {
		(cast(^List_Rig)user).activated = row
	}
	list_view(page, th, 1, 1000, proc(row: bf.Element, index: int, user: rawptr) {
		r := cast(^List_Rig)user
		r.built += 1
		bf.label(row, core.fstr(&r.gui, "Item %d", index))
	}, o)
	bf.finish(&r.gui)
}

@(test)
list_view_tiles_and_property_grid :: proc(t: ^testing.T) {
	r := List_Rig{gui = testutil.test_ui(t), activated = -1}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	th := core.dark_theme()
	list_build(&r)
	list_build(&r)
	// The list fills the page under the tiles and the grid, and builds only the rows in view.
	list := testutil.rect_of(gui, 1)
	testing.expect(t, testutil.near(list.y + list.h, 480) && list.h > 100)
	testing.expect(t, r.built > 0 && r.built <= int(list.h / 28) + 6, "a thousand rows are never built")

	// It keeps its own cursor: a click and keys move it, Enter activates it.
	testutil.click_at(gui, 100, list.y + 2.5 * 28)
	testing.expect_value(t, bf.kept(gui, 1, core.Rows).cursor, 2)
	testutil.key(gui, .Down)
	testutil.key(gui, .Enter)
	testing.expect_value(t, r.activated, 3)
	testutil.key(gui, .End)
	list_build(&r)
	testing.expect_value(t, bf.kept(gui, 1, core.Rows).cursor, 999)
	testing.expect_value(t, bf.kept(gui, 1, core.Rows).scroll.y, 1000 * 28 - list.h)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.selected), 2) // row 999 and the selected tile

	// The caller's cursor and row height replace the kept ones.
	cursor := 5
	r.o = {cursor = &cursor, row_height = 40}
	testutil.key(gui, .Home)
	list_build(&r)
	testutil.click_at(gui, 100, list.y + 60)
	testing.expect_value(t, cursor, 1)

	// A tile with an id clicks; one without is only a row. Slots sit at the ends.
	plain, two := bf.bounds(r.tiles[0].row), bf.bounds(r.tiles[1].row)
	testing.expect(t, plain.h == core.row_height(th) && two.h == core.row_height(th) + th.space.xl)
	testutil.click(gui, 2)
	testing.expect_value(t, r.hits, testutil.Hits{1, 2})
	testutil.click_at(gui, two.x + 100, two.y + 10)
	testing.expect_value(t, r.hits.n, 1)
	testutil.click(gui, 3)
	testing.expect_value(t, r.hits, testutil.Hits{2, 3})
	lead, edit := bf.bounds(r.tiles[1].leading), testutil.rect_of(gui, 3)
	testing.expect(t, lead.x == two.x + th.space.md && edit.x + edit.w == two.x + two.w - th.space.md)

	// The grid shows one title row and three values; a changed value carries a dot.
	grid := bf.bounds(r.grid)
	testing.expect(t, grid.w == 640 && grid.h > 3 * 20)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning), 1)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.raised), 1)
}

@(test)
list_view_scrolls_a_cursor_the_caller_moves_into_view :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	cursor := 0
	build :: proc(gui: ^bf.UI, th: core.Theme, cursor: ^int) {
		list_view(test_page(gui), th, 1, 100, proc(row: bf.Element, _: int, _: rawptr) {bf.label(row, "row")}, List{cursor = cursor, height = 100})
		bf.finish(gui)
	}
	build(&gui, th, &cursor)
	cursor = 50
	build(&gui, th, &cursor)
	// Row 50 spans 1400 to 1428: the list shows the 100 pixels that end at its bottom.
	r := bf.kept(&gui, 1, core.Rows)
	testing.expect_value(t, r.scroll.y, 50 * core.row_height(th) + core.row_height(th) - 100)
}

@(test)
list_view_quick_activates_on_one_click :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	hits := testutil.Hits{}
	build :: proc(gui: ^bf.UI, th: core.Theme, hits: ^testutil.Hits, quick: bool) {
		list_view(test_page(gui), th, 1, 10, proc(row: bf.Element, _: int, _: rawptr) {bf.label(row, "row")}, List{
			height = 100, quick = quick, user = hits,
			activate = proc(user: rawptr, row: int) {
				h := cast(^testutil.Hits)user
				h.n, h.id = h.n + 1, u64(row)
			},
		})
		bf.finish(gui)
	}
	build(&gui, th, &hits, false)
	testutil.click_at(&gui, 100, 42) // row 1
	build(&gui, th, &hits, false)
	testing.expect_value(t, hits.n, 0)

	build(&gui, th, &hits, true)
	testutil.click_at(&gui, 100, 42)
	testing.expect_value(t, hits, testutil.Hits{1, 1})
}

@(test)
list_view_takes_its_height_from_style :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	list_view(test_page(&gui), core.dark_theme(), 1, 10, proc(row: bf.Element, _: int, _: rawptr) {bf.label(row, "row")}, List{style = {height = 100}})
	bf.finish(&gui)
	testing.expect_value(t, testutil.rect_of(&gui, 1).h, f32(100))
}

// A cursor the caller sets before the first build is shown by that build.
@(test)
list_view_reveals_a_cursor_set_before_the_first_build :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	cursor := 50
	list_view(test_page(&gui), th, 1, 100, proc(row: bf.Element, _: int, _: rawptr) {bf.label(row, "row")}, List{cursor = &cursor, height = 100})
	bf.finish(&gui)
	testing.expect_value(t, bf.kept(&gui, 1, core.Rows).scroll.y, 50 * core.row_height(th) + core.row_height(th) - 100)
}

// A list that fills its parent has no height on its first frame, so the cursor waits for the second.
@(test)
list_view_reveals_a_cursor_once_a_filled_list_has_its_height :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	cursor := 50
	build :: proc(gui: ^bf.UI, th: core.Theme, cursor: ^int) {
		list_view(test_page(gui), th, 1, 100, proc(row: bf.Element, _: int, _: rawptr) {bf.label(row, "row")}, List{cursor = cursor})
		bf.finish(gui)
	}
	build(&gui, th, &cursor)
	build(&gui, th, &cursor)
	list := testutil.rect_of(&gui, 1)
	testing.expect_value(t, bf.kept(&gui, 1, core.Rows).scroll.y, 50 * core.row_height(th) + core.row_height(th) - list.h)
}

// A root with five children, then forty roots. Rows and nodes match while every root is open.
@(private = "file")
Tree_Long :: struct {
	nodes: []Tree_Node,
	open:  []bool,
}

@(private = "file")
tree_long :: proc() -> (d: Tree_Long) {
	d.nodes = make([]Tree_Node, 46)
	for &node, i in d.nodes {
		node = {label = "Node", depth = 1 if i >= 1 && i <= 5 else 0}
	}
	d.open = make([]bool, 46)
	for &flag in d.open do flag = true
	return
}

@(private = "file")
tree_long_build :: proc(gui: ^bf.UI, d: ^Tree_Long, cursor: ^int) {
	tree_view(test_page(gui), core.dark_theme(), 1, d.nodes, Tree{height = 140, expanded = d.open, cursor = cursor})
	bf.finish(gui)
}

// The cursor is revealed when it is first set, even before the first build. A collapse above it moves its
// row, not its node, so the view stays where it is.
@(test)
tree_view_keeps_the_cursor_on_screen_when_a_node_above_collapses :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	d := tree_long()
	defer delete(d.nodes)
	defer delete(d.open)
	cursor := 20
	tree_long_build(&gui, &d, &cursor)
	testing.expect_value(t, bf.kept(&gui, 1, Tree_State).scroll.y, f32(20 * 28 + 28 - 140))

	// Node 20 moves up to row 15, just above the view. Nothing scrolls.
	d.open[0] = false
	tree_long_build(&gui, &d, &cursor)
	testing.expect_value(t, bf.kept(&gui, 1, Tree_State).scroll.y, f32(20 * 28 + 28 - 140))
}

// A new node on the row the cursor left is revealed, though the row did not change. The cursor's hidden
// node does not count as a row it has been revealed on.
@(test)
tree_view_reveals_a_new_node_on_the_row_the_cursor_had :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	d := tree_long()
	defer delete(d.nodes)
	defer delete(d.open)
	cursor := 3 // row 3
	tree_long_build(&gui, &d, &cursor)
	testing.expect_value(t, bf.kept(&gui, 1, Tree_State).scroll.y, f32(0))

	// Node 3 is a child of the root, so it hides. The view moves down, and the cursor takes node 8 on row 3.
	d.open[0] = false
	tree_long_build(&gui, &d, &cursor)
	bf.kept(&gui, 1, Tree_State).scroll.y = 20 * 28
	cursor = 8 // row 3 now: root 0, then nodes 6, 7, 8
	tree_long_build(&gui, &d, &cursor)
	testing.expect_value(t, bf.kept(&gui, 1, Tree_State).scroll.y, f32(3 * 28))
}

@(test)
tree_view_maps_rows_after_leaving_the_expanded_path :: proc(t: ^testing.T) {
	r := Tree_Rig{gui = testutil.test_ui(t), open = {true, true, true, true, true, true, true}, node = 5}
	defer bf.destroy(&r.gui)
	tree_build(&r)
	testing.expect(t, bf.focus(&r.gui, 1))
	testutil.key(&r.gui, .Down)
	testing.expect_value(t, r.node, 6)
	r.open[0] = false
	tree_build(&r)
	testutil.key(&r.gui, .Up)
	testing.expect_value(t, r.node, 5)
	r.open[0] = true
	tree_build(&r)
	testutil.key(&r.gui, .Up)
	testing.expect_value(t, r.node, 4)
}

// The list's top padding moves row 0 down, so a press in the padding is not on the row under it.
@(test)
tree_row_hit_test_skips_the_list_padding :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	node, open := -1, [7]bool{}
	build :: proc(gui: ^bf.UI, node: ^int, open: []bool) {
		tree_view(test_page(gui), core.dark_theme(), 1, nodes[:], Tree{
			height = 224, expanded = open, cursor = node, style = {padding = {top = 20}},
		})
		bf.finish(gui)
	}
	build(&gui, &node, open[:])
	r := testutil.rect_of(&gui, 1)
	// Closed, the visible rows are Root and Other, so row 1 is Other at 1.5 rows below the padding.
	testutil.click_at(&gui, r.x + 300, r.y + 20 + 1.5 * 28)
	testing.expect_value(t, node, 5)
	st := bf.kept(&gui, 1, Tree_State)
	testing.expect(t, st != nil, "the tree keeps its state")
	testing.expect(t, st.open.allocator == gui.allocator && st.visible.allocator == gui.allocator)
}

// A list with a negative row height takes the theme's row, rather than failing bf.list's assertion.
@(test)
list_view_takes_the_theme_row_for_a_bad_row_height :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	render :: proc(row: bf.Element, _: int, _: rawptr) {bf.label(row, "row")}
	build :: proc(gui: ^bf.UI) {
		list_view(test_page(gui), core.dark_theme(), 1, 50, render, List{height = 100, row_height = -5})
		bf.finish(gui)
	}
	build(&gui)
	testing.expect(t, testutil.shown(&gui, "row") > 0)
}

// The same keyboard walk through tree_view and a multi-column tree_table.
// Right opens, Right steps to the first child, Left returns, Enter toggles.
@(test)
tree_view_matches_multi_column_tree_table_on_keyboard :: proc(t: ^testing.T) {
	gv := testutil.test_ui(t)
	defer bf.destroy(&gv)
	gt := testutil.test_ui(t)
	defer bf.destroy(&gt)
	open_v, open_t := [7]bool{}, [7]bool{}
	cursor_v, cursor_t := 0, 0
	State :: struct {
		open: ^[7]bool,
		node: int,
		calls: int,
		saw: bool,
	}
	st := State{open = &open_v, node = -1}
	view_act :: proc(user: rawptr, node: int) {
		s := cast(^State)user
		s.node = node
		s.calls += 1
		s.saw = s.open[node] // the callback sees the expansion it caused
	}
	columns := [2]Column{{title = "Name"}, {title = "Kind", width = 90}}
	view_build :: proc(gv: ^bf.UI, open: []bool, cursor: ^int, st: ^State) {
		tree_view(test_page(gv), core.dark_theme(), 1, nodes[:], Tree{
			height = 224, expanded = open, cursor = cursor, user = st, activate = view_act,
		})
		bf.finish(gv)
	}
	table_build :: proc(gt: ^bf.UI, open: []bool, cursor: ^int, columns: []Column) {
		tree_table(test_page(gt), core.dark_theme(), 520, nodes[:], open, cursor, 112, {}, columns, nil, nil)
		bf.finish(gt)
	}
	view_build(&gv, open_v[:], &cursor_v, &st)
	table_build(&gt, open_t[:], &cursor_t, columns[:])
	testing.expect(t, bf.focus(&gv, 1))
	testing.expect(t, bf.focus(&gt, 520))
	testing.expect(t, testutil.shown(&gt, "Kind") > 0, "multi-column tree table draws its headers")

	Step :: struct {
		key:  input.Key,
		node: int,
		open: [7]bool,
	}
	steps := []Step{
		{.Right, 0, {0 = true}}, // Right opens Root
		{.Right, 1, {0 = true}}, // Right steps into A
		{.Left, 0, {0 = true}}, // Left returns to Root
		{.Enter, 0, {}}, // Enter closes Root and activates it
	}
	for s, i in steps {
		testutil.key(&gv, s.key)
		view_build(&gv, open_v[:], &cursor_v, &st)
		testutil.key(&gt, s.key)
		table_build(&gt, open_t[:], &cursor_t, columns[:])
		testing.expectf(t, cursor_v == s.node && open_v == s.open, "view step %d: want node %d open %v, got %d %v", i, s.node, s.open, cursor_v, open_v)
		testing.expectf(t, cursor_t == s.node && open_t == s.open, "table step %d: want node %d open %v, got %d %v", i, s.node, s.open, cursor_t, open_t)
		testing.expectf(t, cursor_v == cursor_t && open_v == open_t, "step %d: view and table diverge", i)
		testing.expectf(t, st.calls == (1 if i == 3 else 0), "step %d: view activations %d", i, st.calls)
	}
	testing.expect(t, st.node == 0 && st.saw == open_v[0], "view callback sees the post-toggle flag once")
}

@(test)
tree_custom_icon_uses_slot_node_state_and_safe_depths :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	marker := th.colors.accent
	Rec :: struct {
		count:    int,
		nodes:    [3]int,
		expanded: [3]bool,
		slots:    [3]bf.Element,
		color:    bf.Color,
	}
	draw := proc(slot: bf.Element, _: core.Theme, user: rawptr, node: int, expanded: bool) {
		r := cast(^Rec)user
		if r.count < len(r.nodes) {
			r.nodes[r.count] = node
			r.expanded[r.count] = expanded
			r.slots[r.count] = slot
		}
		r.count += 1
		bf.div(slot, {width = 10, height = 10, bg = r.color})
	}

	items := [3]Tree_Node{{label = "Root"}, {label = "Bad", depth = max(int)}, {label = "Other"}}
	open := [3]bool{false, true, true}

	r := Rec{color = marker}
	tree_view(test_page(&gui), th, 10, items[:], Tree{height = 140, expanded = open[:], icon = draw, user = &r})
	bf.finish(&gui)
	testing.expect(t, r.count == 2 && r.nodes[0] == 0 && r.nodes[1] == 2)
	testing.expect(t, !r.expanded[0] && !r.expanded[1])
	for i in 0 ..< r.count {
		b := bf.bounds(r.slots[i])
		testing.expect(t, b.w == TREE_ICON_SIZE && b.h == TREE_ICON_SIZE)
	}
	testing.expect_value(t, testutil.count_color(gui.quads, marker), 2)
	st := bf.kept(&gui, 10, Tree_State)
	testing.expect(t, st != nil && st.branches.nodes == nil && st.branches.visible == nil)

	open[0] = true
	r = Rec{color = marker}
	tree_table(test_page(&gui), th, 11, items[:], open[:], nil, 140, {}, nil, nil, &r, draw)
	bf.finish(&gui)
	testing.expect(t, r.count == 3 && r.nodes[0] == 0 && r.nodes[1] == 1 && r.nodes[2] == 2)
	testing.expect(t, r.expanded[0] && !r.expanded[1] && !r.expanded[2])
	for i in 0 ..< r.count {
		b := bf.bounds(r.slots[i])
		testing.expect(t, b.w == TREE_ICON_SIZE && b.h == TREE_ICON_SIZE)
	}
	testing.expect_value(t, testutil.count_color(gui.quads, marker), 3)
	tst := bf.kept(&gui, 11, Tree_Table_State)
	testing.expect(t, tst != nil && tst.branches.nodes == nil && tst.branches.visible == nil)
}
