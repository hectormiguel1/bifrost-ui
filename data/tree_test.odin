#+build !js
package data

import bf "bifrost:."
import "bifrost:input"
import "core:math"
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

@(private = "file")
Tree_Rig :: struct {
	gui:            bf.UI,
	open:           [7]bool,
	node, activated: int,
	saw, kept:      bool,
}

@(private = "file")
nodes := [7]Tree_Node{
	{label = "Root"}, {label = "A", depth = 1, badge = "2", tone = .Info}, {label = "A1", depth = 2},
	{label = "A2", depth = 2}, {label = "B", depth = 1}, {label = "Other"}, {label = "C", depth = 1},
}

@(private = "file")
tree_build :: proc(r: ^Tree_Rig) {
	o := Tree{height = 224, user = r, activate = proc(user: rawptr, node: int) {
		c := cast(^Tree_Rig)user
		c.activated, c.saw = node, c.open[node]
	}}
	if !r.kept do o.expanded, o.cursor = r.open[:], &r.node
	tree_view(test_page(&r.gui), core.dark_theme(), 1, nodes[:], o)
	bf.finish(&r.gui)
}

@(private = "file")
tree_click :: proc(r: ^Tree_Rig, row, depth: int, arrow := false, twice := false) {
	x := 8 + f32(depth) * TREE_INDENT + 8 if arrow else 300
	y := (f32(row) + 0.5) * 28
	n := 2 if twice else 1
	for _ in 0 ..< n {
		testutil.click_at(&r.gui, x, y)
		tree_build(r)
	}
}

@(test)
tree_view_opens_closes_and_walks :: proc(t: ^testing.T) {
	r := Tree_Rig{gui = testutil.test_ui(t), node = -1, activated = -1}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	tree_build(&r)
	tree_click(&r, 1, 0)
	testing.expect_value(t, r.node, 5)
	tree_click(&r, 0, 0, arrow = true)
	testing.expect(t, r.open[0] && r.node == 0)
	tree_click(&r, 2, 1)
	testing.expect_value(t, r.node, 4)
	tree_click(&r, 3, 0)
	testing.expect_value(t, r.node, 5)
	tree_click(&r, 0, 0)
	tree_click(&r, 2, 1, arrow = true)
	testing.expect(t, r.open[0] && !r.open[4] && r.node == 4)
	for s, i in ([]struct {
		k: input.Key,
		node: int,
		open: [7]bool,
	}{
		{.Up, 1, {0 = true}}, {.Right, 1, {0 = true, 1 = true}}, {.Right, 2, {0 = true, 1 = true}},
		{.Down, 3, {0 = true, 1 = true}}, {.Left, 1, {0 = true, 1 = true}}, {.Left, 1, {0 = true}},
		{.Left, 0, {0 = true}}, {.Left, 0, {}}, {.Down, 5, {}}, {.Enter, 5, {5 = true}},
	}) {
		testutil.key(gui, s.k)
		tree_build(&r)
		testing.expectf(t, r.node == s.node && r.open == s.open, "step %d %v: node %d, open %v", i, s.k, r.node, r.open)
	}
	testing.expect_value(t, r.activated, 5)
	testing.expect(t, r.saw, "the activate callback sees the expansion its Enter caused")
	tree_click(&r, 1, 0, twice = true)
	testing.expect(t, r.activated == 5 && !r.open[5])
	tree_click(&r, 0, 0, twice = true)
	testing.expect(t, r.activated == 0 && r.open[0])
	tree_click(&r, 2, 1, twice = true)
	testing.expect(t, r.activated == 4 && r.open == [7]bool{0 = true})
	fill, _, _ := core.tone_soft(core.dark_theme(), .Info)
	testing.expect_value(t, testutil.count_color(gui.quads, fill), 1)
	tree_click(&r, 0, 0, arrow = true)
	testing.expect_value(t, testutil.count_color(gui.quads, fill), 0)
	r.kept, r.open, r.node = true, {}, -1
	tree_build(&r)
	st := bf.kept(gui, 1, Tree_State)
	testing.expect(t, st != nil && len(st.open) == 7)
	tree_click(&r, 0, 0, arrow = true)
	tree_click(&r, 1, 1, arrow = true)
	tree_click(&r, 3, 2)
	testing.expect(t, st.open[0] && st.open[1] && st.node == 3 && r.open == {} && r.node == -1)
	r.kept, r.open, r.node = false, {true, true, true, true, true, true, true}, 5
	tree_build(&r)
	testing.expect(t, bf.focus(gui, 1))
	testutil.key(gui, .Down)
	testing.expect_value(t, r.node, 6)
	r.open[0] = false
	tree_build(&r)
	testutil.key(gui, .Up)
	testing.expect_value(t, r.node, 5)
	r.open[0] = true
	tree_build(&r)
	testutil.key(gui, .Up)
	testing.expect_value(t, r.node, 4)
}

@(private = "file")
List_Rig :: struct {
	gui:            bf.UI,
	o:              List,
	built, activated: int,
	hits:           testutil.Hits,
	tiles:          [3]Tile,
	grid:           bf.Element,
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
	props := [4]Property{
		{name = "Transform", header = true}, {name = "X", value = "1.5", dirty = true},
		{name = "Y", value = "2"}, {name = "Z", value = "bad", tone = .Danger},
	}
	r.grid = property_grid(page, th, props[:])
	o := r.o
	o.user = r
	o.activate = proc(user: rawptr, row: int) { (cast(^List_Rig)user).activated = row }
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
	gui, th := &r.gui, core.dark_theme()
	list_build(&r)
	list_build(&r)
	list := testutil.rect_of(gui, 1)
	testing.expect(t, testutil.near(list.y + list.h, 480) && list.h > 100)
	testing.expect(t, r.built > 0 && r.built <= int(list.h / 28) + 6, "a thousand rows are never built")
	testutil.click_at(gui, 100, list.y + 2.5 * 28)
	testing.expect_value(t, bf.kept(gui, 1, core.Rows).cursor, 2)
	testing.expect_value(t, r.activated, -1)
	testutil.key(gui, .Down)
	testutil.key(gui, .Enter)
	testing.expect_value(t, r.activated, 3)
	r.o.quick = true
	list_build(&r)
	testutil.click_at(gui, 100, list.y + 2.5 * 28)
	testing.expect_value(t, r.activated, 2)
	plain, two := bf.bounds(r.tiles[0].row), bf.bounds(r.tiles[1].row)
	testing.expect(t, plain.h == core.row_height(th) && two.h == core.row_height(th) + th.space.xl)
	testutil.click(gui, 2)
	testing.expect_value(t, r.hits, testutil.Hits{1, 2})
	testutil.click_at(gui, two.x + 100, two.y + 10)
	testing.expect_value(t, r.hits.n, 1)
	grid := bf.bounds(r.grid)
	testing.expect(t, grid.w == 640 && grid.h > 3 * 20)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning), 1)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.raised), 1)
}

@(private = "file")
tree_long_build :: proc(gui: ^bf.UI, nodes: []Tree_Node, open: []bool, cursor: ^int) {
	tree_view(test_page(gui), core.dark_theme(), 1, nodes, Tree{height = 140, expanded = open, cursor = cursor})
	bf.finish(gui)
}

@(test)
tree_view_keeps_and_reveals_the_cursor_across_collapses :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	d_nodes := make([]Tree_Node, 46)
	d_open := make([]bool, 46)
	defer delete(d_nodes)
	defer delete(d_open)
	for &node, i in d_nodes do node = {label = "Node", depth = 1 if i >= 1 && i <= 5 else 0}
	for &flag in d_open do flag = true
	cursor := 20
	for c in ([]struct {
		open0: bool,
		cursor: int,
		scroll: f32,
		want: f32,
	}{
		{true, 20, -1, 20 * 28 + 28 - 140}, {false, 20, -1, 20 * 28 + 28 - 140},
		{true, 1, -1, 28}, {false, 6, 20 * 28, 28},
	}) {
		if c.scroll >= 0 {
			tree_long_build(&gui, d_nodes, d_open, &cursor)
			bf.kept(&gui, 1, Tree_State).scroll.y = c.scroll
		}
		d_open[0], cursor = c.open0, c.cursor
		tree_long_build(&gui, d_nodes, d_open, &cursor)
		testing.expect_value(t, bf.kept(&gui, 1, Tree_State).scroll.y, c.want)
	}
}

@(test)
list_view_reveals_a_cursor_once_a_filled_list_has_its_height :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th, cursor := core.dark_theme(), 50
	render :: proc(row: bf.Element, _: int, _: rawptr) { bf.label(row, "row") }
	for _ in 0 ..< 2 {
		list_view(test_page(&gui), th, 1, 100, render, List{cursor = &cursor})
		bf.finish(&gui)
	}
	list := testutil.rect_of(&gui, 1)
	testing.expect_value(t, bf.kept(&gui, 1, core.Rows).scroll.y, 50 * core.row_height(th) + core.row_height(th) - list.h)
	for h in ([3]f32{0, math.nan_f32(), math.inf_f32(1)}) {
		list_view(test_page(&gui), th, 2, 10, render, List{height = h, style = {height = 100}})
		bf.finish(&gui)
		testing.expect_value(t, testutil.rect_of(&gui, 2).h, f32(100))
	}
	list_view(test_page(&gui), th, 3, 50, render, List{height = 100, row_height = -5})
	bf.finish(&gui)
	testing.expect(t, testutil.shown(&gui, "row") > 0)
}

@(test)
tree_row_hit_test_skips_the_list_padding :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	node, open := -1, [7]bool{}
	tree_view(test_page(&gui), core.dark_theme(), 1, nodes[:], Tree{
		height = 224, expanded = open[:], cursor = &node, style = {padding = {top = 20}},
	})
	bf.finish(&gui)
	r := testutil.rect_of(&gui, 1)
	testutil.click_at(&gui, r.x + 300, r.y + 20 + 1.5 * 28)
	testing.expect_value(t, node, 5)
	st := bf.kept(&gui, 1, Tree_State)
	testing.expect(t, st.open.allocator == gui.allocator && st.visible.allocator == gui.allocator)
}

@(test)
tree_custom_icon_uses_slot_node_state_and_safe_depths :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	marker := core.dark_theme().colors.accent
	Rec :: struct {
		count:    int,
		nodes:    [3]int,
		expanded: [3]bool,
		slots:    [3]bf.Element,
		color:    bf.Color,
	}
	draw := proc(slot: bf.Element, _: core.Theme, user: rawptr, node: int, expanded: bool) {
		r := cast(^Rec)user
		r.nodes[r.count], r.expanded[r.count], r.slots[r.count] = node, expanded, slot
		r.count += 1
		bf.div(slot, {width = 10, height = 10, bg = r.color})
	}
	items := [3]Tree_Node{{label = "Root"}, {label = "Bad", depth = max(int)}, {label = "Other"}}
	open := [3]bool{false, true, true}
	r := Rec{color = marker}
	tree_view(test_page(&gui), core.dark_theme(), 10, items[:], Tree{
		height = 140, expanded = open[:], icon = draw, user = &r,
	})
	bf.finish(&gui)
	testing.expect(t, r.count == 2 && r.nodes[0] == 0 && r.nodes[1] == 2, "deep nodes are skipped")
	testing.expect(t, !r.expanded[0] && !r.expanded[1])
	for i in 0 ..< r.count {
		b := bf.bounds(r.slots[i])
		testing.expect(t, b.w == TREE_ICON_SIZE && b.h == TREE_ICON_SIZE)
	}
	testing.expect_value(t, testutil.count_color(gui.quads, marker), 2)
}

@(test)
tree_branch_guides_paint_exact_visible_and_lookahead_quads :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	tree_nodes := []Tree_Node{
		{label = "Root"}, {label = "Parent", depth = 1}, {label = "Leaf", depth = 2},
		{label = "Sibling", depth = 1}, {label = "Other"},
	}
	expanded, th := [5]bool{0 = true, 1 = true}, core.dark_theme()
	guide := core.fade(th.colors.muted, 0.20)
	build :: proc(gui: ^bf.UI, nodes: []Tree_Node, open: []bool, height: f32) {
		tree_view(test_page(gui), core.dark_theme(), 1, nodes, Tree{height = height, expanded = open})
		bf.finish(gui)
	}
	build(&gui, tree_nodes, expanded[:], 84)
	list, row_h := testutil.rect_of(&gui, 1), core.row_height(th)
	x, y := list.x + th.space.md + TREE_CHEVRON_W * 0.5, list.y
	tee_quad, tee := testutil.quad_of(gui.quads, {x + 1, y + row_h + row_h * 0.5, 11, 1})
	lookahead_quad, lookahead := testutil.quad_of(gui.quads, {x, y + row_h, 1, row_h})
	continuation_quad, continuation := testutil.quad_of(gui.quads, {x, y + row_h * 2, 1, row_h})
	elbow_quad, elbow := testutil.quad_of(gui.quads, {x + TREE_INDENT, y + row_h * 2, 1, row_h * 0.5 + 1})
	testing.expect(t, tee && lookahead && continuation && elbow, "all four guide quads exist")
	testing.expect(t, tee_quad.color == guide && lookahead_quad.color == guide, "parent lines use the guide color")
	testing.expect(t, continuation_quad.color == guide && elbow_quad.color == guide, "child lines use the guide color")
	for q in gui.quads do if q.color == guide do testing.expect(t, q.bounds.w == 1 || q.bounds.h == 1, "1px strokes")
	expanded[1] = false
	build(&gui, tree_nodes, expanded[:], 84)
	list = testutil.rect_of(&gui, 1)
	y = list.y
	collapsed_quad, collapsed_tee := testutil.quad_of(gui.quads, {x + 1, y + row_h + row_h * 0.5, 11, 1})
	_, absent_descendant := testutil.quad_of(gui.quads, {x + TREE_INDENT, y + row_h * 2, 1, row_h * 0.5 + 1})
	testing.expect(t, collapsed_tee && collapsed_quad.color == guide && !absent_descendant, "stops at the sibling")
}
