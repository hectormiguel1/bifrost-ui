#+build !js
package charts

import bf "bifrost:."
import "core:math"
import "core:testing"
import "../core"
import "../testutil"

@(test)
plot_widgets_bound_geometry_and_handle_empty_data :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	page := test_page(&gui, 320, 240)
	th := core.dark_theme()
	chart(page, th, 1, Plot{kind = .Line, points = nil, style = {width = 140, height = 80}})
	circular_progress(page, th, 0.7, style = {width = 40, height = 40})
	skeleton(page, th, 0.4, style = {width = 100, height = 20})
	quads := bf.finish(&gui)
	testing.expect(t, len(quads) >= 10, "progress ring and placeholders paint")
	for q in quads do testing.expect(t, q.clip.w >= 0 && q.clip.h >= 0, "paint geometry has a valid clip")
}

@(test)
large_plot_work_is_bounded_by_viewport :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	pts: [10000]Plot_Point
	for &p, i in pts do p = {f64(i), f64((i * 17) % 101)}
	chart(test_page(&gui, 128, 100), core.dark_theme(), 1, Plot{kind = .Line, points = pts[:], style = {width = 80, height = 60}})
	quads := bf.finish(&gui)
	testing.expect(t, len(quads) <= 85, "line plot emits at most one mark per pixel column")
}

@(test)
plot_range_ignores_points_with_nonfinite_coordinates :: proc(t: ^testing.T) {
	nan := math.nan_f64()
	pts := [4]Plot_Point{{1, nan}, {5, 5}, {100, nan}, {10, 10}}
	xr := plot_range({}, pts[:], true)
	yr := plot_range({}, pts[:], false)
	testing.expect(t, xr == {5, 10}, "x range uses only points with finite x and y")
	testing.expect(t, yr == {5, 10}, "y range uses only points with finite x and y")
}

@(test)
line_plot_bounds_interpolation_for_alternating_full_span_points :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	pts: [10000]Plot_Point
	for &p, i in pts do p = {f64(i % 2), f64((i % 2) * 100)}
	chart(test_page(&gui, 128, 100), core.dark_theme(), 1, Plot{
		kind = .Line, points = pts[:], x_range = {0, 1}, y_range = {0, 100}, style = {width = 80, height = 60},
	})
	quads := bf.finish(&gui)
	testing.expect(t, len(quads) <= 85, "alternating full-span segments stay within the viewport paint bound")
	first, last := false, false
	for q in quads {
		if q.color != core.tone_color(core.dark_theme(), .Neutral) do continue
		if q.bounds.x == 0 && q.bounds.y + q.bounds.h >= 59 do first = true
		if q.bounds.x >= 79 && q.bounds.y < 1 do last = true
	}
	testing.expect(t, first && last, "line envelope keeps endpoint extrema after interpolation budget runs out")
}

@(test)
line_plot_uses_projected_x_and_clips_x_range :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	th := core.dark_theme()
	col := core.tone_color(th, .Neutral)
	sparse := [2]Plot_Point{{2, 50}, {8, 50}}
	chart(test_page(&gui, 120, 100), th, 1, Plot{kind = .Line, points = sparse[:], x_range = {0, 10}, y_range = {0, 100}, style = {width = 100, height = 60}})
	quads := bf.finish(&gui)
	count := 0
	for q in quads {
		if q.color != col do continue
		count += 1
		testing.expect(t, q.bounds.w <= 1.01, "sparse line draws bounded column marks, not thick blocks")
		testing.expect(t, q.bounds.x >= 20 && q.bounds.x <= 80, "sparse line honors projected X span")
		testing.expect(t, testutil.near(q.bounds.y, 30), "horizontal line interpolates at expected Y")
	}
	testing.expect(t, count >= 60 && count <= 62, "horizontal segment emits one mark per covered column")

	clipped := [3]Plot_Point{{-10, 0}, {5, 100}, {20, 0}}
	chart(test_page(&gui, 120, 100), th, 2, Plot{kind = .Line, points = clipped[:], x_range = {0, 10}, y_range = {0, 100}, style = {width = 100, height = 100}})
	cquads := bf.finish(&gui)
	left_ok, mid_ok, right_ok := false, false, false
	for q in cquads {
		if q.color != col do continue
		testing.expect(t, q.bounds.w <= 1.01 && q.bounds.x >= 0 && q.bounds.x < 100, "clipped line stays in viewport columns")
		if q.bounds.x == 0 && q.bounds.y < 36 && q.bounds.y + q.bounds.h > 30 do left_ok = true
		if q.bounds.x >= 49 && q.bounds.x <= 50 && q.bounds.y < 5 do mid_ok = true
		if q.bounds.x >= 99 && q.bounds.y < 36 && q.bounds.y + q.bounds.h > 30 do right_ok = true
	}
	testing.expect(t, left_ok && mid_ok && right_ok, "line interpolates across clipped x_range boundaries")
}

@(test)
node_editor_moves_nodes_and_pans_canvas :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	nodes := [2]Node{{20, 20, 60, 36, "A"}, {130, 80, 60, 36, "B"}}
	edges := make([dynamic]Node_Edge); defer delete(edges)
	append(&edges, Node_Edge{0, 1})
	build := proc(gui: ^bf.UI, nodes: []Node, edges: ^[dynamic]Node_Edge) {
		page := test_page(gui, 300, 220)
		node_editor(page, core.dark_theme(), 77, Node_Editor{nodes = nodes, edges = edges, style = {width = 280, height = 180}})
		bf.finish(gui)
	}
	build(&gui, nodes[:], &edges)
	testutil.point(&gui, .Move, 30, 30); testutil.point(&gui, .Down, 30, 30); testutil.point(&gui, .Move, 50, 45); testutil.point(&gui, .Up, 50, 45)
	testing.expect(t, nodes[0].x == 40 && nodes[0].y == 35, "drag updates the selected node")

	build(&gui, nodes[:], &edges)
	testutil.point(&gui, .Move, 250, 150); testutil.point(&gui, .Down, 250, 150); testutil.point(&gui, .Move, 260, 155); testutil.point(&gui, .Up, 260, 155)
	testing.expect(t, nodes[0].x == 40 && nodes[0].y == 35, "empty canvas pan leaves node model coordinates unchanged")

	build(&gui, nodes[:], &edges)
	_, panned := testutil.quad_of(gui.quads[:], {50, 40, 60, 36})
	testing.expect(t, panned, "empty canvas pan shifts painted nodes on the next frame")
	testing.expect(t, testutil.shown(&gui, "A") == 1 && testutil.shown(&gui, "B") == 1, "node labels build with the canvas")
	label_panned := false
	for q in gui.quads {
		// Allow <1px oversampling filter padding before the unclipped glyph quad left edge.
		if q.uv != {} && q.clip == {54, 44, 52, 32} && q.bounds.x > 53 && q.bounds.x < 106 && q.bounds.y >= 44 && q.bounds.y < 76 {
			label_panned = true
			break
		}
	}
	testing.expect(t, label_panned, "node label tracks panned node bounds")

	// Middle drag pans the visible node graph across frames without moving model coordinates.
	testutil.point(&gui, .Move, 250, 150); testutil.point(&gui, .Down, 250, 150, .Middle); testutil.point(&gui, .Move, 260, 155, .Middle); testutil.point(&gui, .Up, 260, 155, .Middle)
	build(&gui, nodes[:], &edges)
	testing.expect(t, nodes[0].x == 40 && nodes[0].y == 35, "middle drag leaves node model coordinates unchanged")
	_, middle_panned := testutil.quad_of(gui.quads[:], {60, 45, 60, 36})
	testing.expect(t, middle_panned, "middle drag shifts painted nodes on the next frame")
	label_middle_panned := false
	for q in gui.quads {
		if q.uv != {} && q.clip == {64, 49, 52, 32} && q.bounds.x > 63 && q.bounds.x < 116 && q.bounds.y >= 49 && q.bounds.y < 81 {
			label_middle_panned = true
			break
		}
	}
	testing.expect(t, label_middle_panned, "node label tracks middle-dragged node bounds")
}

@(test)
node_editor_ctrl_click_connects_nodes :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	nodes := [2]Node{{10, 10, 50, 40, "A"}, {100, 10, 50, 40, "B"}}
	edges: [dynamic]Node_Edge; defer delete(edges)
	th := core.dark_theme()
	build := proc(gui: ^bf.UI, th: core.Theme, nodes: []Node, edges: ^[dynamic]Node_Edge) {
		page := test_page(gui, 220, 100)
		node_editor(page, th, 88, Node_Editor{nodes = nodes, edges = edges, style = {width = 200, height = 80}})
		bf.finish(gui)
	}
	build(&gui, th, nodes[:], &edges)
	bf.dispatch(&gui, {kind = .Move, x = 20, y = 20}); bf.dispatch(&gui, {kind = .Down, x = 20, y = 20}); bf.dispatch(&gui, {kind = .Up, x = 20, y = 20})
	build(&gui, th, nodes[:], &edges)
	bf.dispatch(&gui, {kind = .Move, x = 110, y = 20, ctrl = true}); bf.dispatch(&gui, {kind = .Down, x = 110, y = 20, ctrl = true}); bf.dispatch(&gui, {kind = .Up, x = 110, y = 20, ctrl = true})
	testing.expect(t, len(edges) == 1 && edges[0] == Node_Edge{0, 1}, "Ctrl-click connects the selected node to its destination")
	build(&gui, th, nodes[:], &edges)
	testing.expect(t, testutil.count_color(gui.quads[:], th.colors.muted) > 0, "connected edge paints on the next frame")
}

@(test)
node_editor_disable_ends_drag :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	nodes := [1]Node{{20, 20, 60, 36, "A"}}
	build := proc(gui: ^bf.UI, nodes: []Node, disabled: bool) {
		page := test_page(gui, 160, 100)
		node_editor(page, core.dark_theme(), 91, Node_Editor{nodes = nodes, style = {width = 140, height = 80, disabled = disabled}})
		bf.finish(gui)
	}
	build(&gui, nodes[:], false)
	testutil.point(&gui, .Move, 30, 30); testutil.point(&gui, .Down, 30, 30)
	testing.expect(t, bf.captured(&gui, 91), "primary node drag captures its pointer")
	build(&gui, nodes[:], true)
	testutil.point(&gui, .Up, 40, 40)
	build(&gui, nodes[:], false)
	testutil.point(&gui, .Move, 50, 50)
	testing.expect(t, nodes[0].x == 20 && nodes[0].y == 20, "hover after re-enabling cannot continue a disabled drag")
}

@(test)
node_editor_needs_the_capture_to_drag_or_pan :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	nodes := [1]Node{{20, 20, 60, 36, "A"}}
	build := proc(gui: ^bf.UI, nodes: []Node) {
		page := test_page(gui, 300, 220)
		el := node_editor(page, core.dark_theme(), 93, Node_Editor{nodes = nodes, style = {width = 280, height = 180}})
		bf.div(el, {id = 500, width = 40, height = 40}) // a caller's control over the node's left half
		bf.finish(gui)
	}
	build(&gui, nodes[:])
	view := bf.kept(&gui, 93, Node_View)

	testutil.point(&gui, .Move, 30, 30); testutil.point(&gui, .Down, 30, 30); testutil.point(&gui, .Move, 50, 45); testutil.point(&gui, .Up, 50, 45)
	testing.expect(t, nodes[0].x == 20 && nodes[0].y == 20, "a press on a child does not drag the node under it")

	testutil.point(&gui, .Move, 70, 50); testutil.point(&gui, .Down, 70, 50)
	bf.invalidate(&gui) // drops the capture between frames
	build(&gui, nodes[:])
	testutil.point(&gui, .Move, 90, 65)
	testutil.key(&gui, .Escape)
	testutil.point(&gui, .Move, 100, 75)
	testing.expect(t, nodes[0].x == 20 && nodes[0].y == 20, "a drag ends with its capture")

	testutil.point(&gui, .Move, 250, 150); testutil.point(&gui, .Down, 250, 150)
	bf.invalidate(&gui)
	build(&gui, nodes[:])
	testutil.point(&gui, .Move, 260, 160)
	testing.expect(t, view.pan_x == 0 && view.pan_y == 0, "a pan ends with its capture")

	testutil.point(&gui, .Move, 250, 150, .Middle); testutil.point(&gui, .Down, 250, 150, .Middle)
	testutil.key(&gui, .Escape)
	testutil.point(&gui, .Move, 260, 160, .Middle)
	testing.expect(t, view.pan_x == 0 && view.pan_y == 0, "Escape ends a middle pan")
}

@(test)
node_editor_paints_later_node_over_earlier_label :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t); defer bf.destroy(&gui)
	nodes := [2]Node{{20, 20, 80, 40, "first"}, {50, 20, 80, 40, "second"}}
	page := test_page(&gui, 180, 100)
	node_editor(page, core.dark_theme(), 92, Node_Editor{nodes = nodes[:], style = {width = 160, height = 80}})
	quads := bf.finish(&gui)
	first_label_i, later_body_i := -1, -1
	for q, i in quads {
		if q.uv != {} && q.bounds.x >= 24 && q.bounds.x < 50 && q.bounds.y >= 20 && q.bounds.y < 60 && first_label_i < 0 {
			first_label_i = i
		}
		if q.bounds == {50, 20, 80, 40} do later_body_i = i
	}
	testing.expect(t, first_label_i >= 0 && later_body_i > first_label_i, "later opaque node body covers earlier node label")
}
