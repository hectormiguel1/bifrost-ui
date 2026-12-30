#+build !js
package data

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(test)
tree_branch_guides_paint_exact_visible_and_lookahead_quads :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	nodes := []Tree_Node{
		{label = "Root"}, {label = "Parent", depth = 1}, {label = "Leaf", depth = 2},
		{label = "Sibling", depth = 1}, {label = "Other"},
	}
	expanded := [5]bool{0 = true, 1 = true}
	th := core.dark_theme()
	guide := core.fade(th.colors.muted, 0.20)
	build :: proc(gui: ^bf.UI, nodes: []Tree_Node, open: []bool, height: f32) {
		tree_view(test_page(gui), core.dark_theme(), 1, nodes, Tree{height = height, expanded = open})
		bf.finish(gui)
	}
	build(&gui, nodes, expanded[:], 84) // 3 rows of 28px; the fourth row (Sibling) stays offscreen
	list := testutil.rect_of(&gui, 1)
	row_h := core.row_height(th)
	x := list.x + th.space.md + TREE_CHEVRON_W * 0.5
	y := list.y
	// The visible parent tees to its offscreen child sibling; its grandchild keeps the parent line.
	tee_quad, tee := testutil.quad_of(gui.quads, {x + 1, y + row_h + row_h*0.5, 11, 1})
	lookahead_quad, lookahead := testutil.quad_of(gui.quads, {x, y + row_h, 1, row_h})
	continuation_quad, continuation := testutil.quad_of(gui.quads, {x, y + row_h*2, 1, row_h})
	elbow_quad, elbow := testutil.quad_of(gui.quads, {x + TREE_INDENT, y + row_h*2, 1, row_h*0.5 + 1})
	testing.expect(t, tee && lookahead && continuation && elbow && tee_quad.color == guide && lookahead_quad.color == guide && continuation_quad.color == guide && elbow_quad.color == guide, "tee, parent continuation, and elbow have exact guide quads")
	for q in gui.quads do if q.color == guide do testing.expect(t, q.bounds.w == 1 || q.bounds.h == 1, "guides are one-pixel strokes")

	// A collapsed child has no descendant continuation, while its sibling still receives a tee.
	expanded[1] = false
	build(&gui, nodes, expanded[:], 84)
	list = testutil.rect_of(&gui, 1)
	y = list.y
	collapsed_quad, collapsed_tee := testutil.quad_of(gui.quads, {x + 1, y + row_h + row_h*0.5, 11, 1})
	_, absent_descendant := testutil.quad_of(gui.quads, {x + TREE_INDENT, y + row_h*2, 1, row_h*0.5 + 1})
	testing.expect(t, collapsed_tee && collapsed_quad.color == guide && !absent_descendant, "collapsed branches stop at their visible sibling")
}

@(test)
tree_branches_fill_resolves_offscreen_sibling_flags :: proc(t: ^testing.T) {
	nodes := []Tree_Node{
		{label = "Root"}, {label = "Parent", depth = 1}, {label = "Leaf", depth = 2},
		{label = "Sibling", depth = 1}, {label = "Other"},
	}
	b: Tree_Branches
	tree_branches_init(&b, context.allocator)
	defer tree_branches_destroy(&b)
	tree_branches_reset(&b, nodes, nil, len(nodes), 28, 84)

	// Window is rows 0..<3; row 3 (Sibling, depth 1) is offscreen and supplies the lookahead.
	tree_branches_fill(&b, 0, 3)
	testing.expect(t, b.ready && b.first == 0 && b.last == 3, "fill covers exactly the visible window")
	parent := tree_branches_flags(&b, 1, 1)
	testing.expect(t, len(parent) == 1 && parent[0], "visible parent continues to its offscreen sibling")
	leaf := tree_branches_flags(&b, 2, 2)
	testing.expect(t, len(leaf) == 2 && leaf[0] && !leaf[1], "leaf keeps the ancestor line and has no own sibling")

	// A window starting at the leaf must still resolve the same offscreen lookahead.
	tree_branches_fill(&b, 2, 3)
	testing.expect(t, b.first == 2 && b.last == 3, "narrow fill covers only the leaf row")
	leaf = tree_branches_flags(&b, 2, 2)
	testing.expect(t, len(leaf) == 2 && leaf[0] && !leaf[1], "narrow window matches full-window flags")
}
