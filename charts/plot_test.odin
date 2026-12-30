#+build !js
package charts

import bf "bifrost:."
import "core:math"
import "core:testing"
import "../core"
import "../testutil"

@(test)
plot_bounds_range_and_projection :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	col := core.tone_color(th, .Neutral)
	page := test_page(&gui, 320, 240)
	chart(page, th, 1, Plot{kind = .Line, points = nil, style = {width = 140, height = 80}})
	circular_progress(page, th, 0.7, style = {width = 40, height = 40})
	skeleton(page, th, 0.4, style = {width = 100, height = 20})
	quads := bf.finish(&gui)
	testing.expect(t, len(quads) >= 10, "paints")
	for q in quads do testing.expect(t, q.clip.w >= 0 && q.clip.h >= 0, "valid clip")
	pts: [10000]Plot_Point
	for &p, i in pts do p = {f64(i), f64((i * 17) % 101)}
	chart(test_page(&gui, 128, 100), th, 2, Plot{kind = .Line, points = pts[:], style = {width = 80, height = 60}})
	testing.expect(t, len(bf.finish(&gui)) <= 85, "bounded")
	nan := math.nan_f64()
	bad := [4]Plot_Point{{1, nan}, {5, 5}, {100, nan}, {10, 10}}
	testing.expect_value(t, plot_range({}, bad[:], true), [2]f64{5, 10})
	testing.expect_value(t, plot_range({}, bad[:], false), [2]f64{5, 10})
	for &p, i in pts do p = {f64(i % 2), f64((i % 2) * 100)}
	chart(test_page(&gui, 128, 100), th, 3, Plot{
		kind = .Line, points = pts[:], x_range = {0, 1}, y_range = {0, 100}, style = {width = 80, height = 60},
	})
	quads = bf.finish(&gui)
	first, last := false, false
	for q in quads {
		if q.color != col do continue
		if q.bounds.x == 0 && q.bounds.y+q.bounds.h >= 59 do first = true
		if q.bounds.x >= 79 && q.bounds.y < 1 do last = true
	}
	testing.expect(t, len(quads) <= 85 && first && last, "alternating bounded/extrema")
	sparse := [2]Plot_Point{{2, 50}, {8, 50}}
	chart(test_page(&gui, 120, 100), th, 4, Plot{
		kind = .Line, points = sparse[:], x_range = {0, 10}, y_range = {0, 100}, style = {width = 100, height = 60},
	})
	count := 0
	for q in bf.finish(&gui) {
		if q.color != col do continue
		count += 1
		ok := q.bounds.w <= 1.01 && q.bounds.x >= 20 && q.bounds.x <= 80 && testutil.near(q.bounds.y, 30)
		testing.expect(t, ok, "projected")
	}
	testing.expect(t, count >= 60 && count <= 62, "one per column")
	clipped := [3]Plot_Point{{-10, 0}, {5, 100}, {20, 0}}
	chart(test_page(&gui, 120, 100), th, 5, Plot{
		kind = .Line, points = clipped[:], x_range = {0, 10}, y_range = {0, 100}, style = {width = 100, height = 100},
	})
	left_ok, mid_ok, right_ok := false, false, false
	for q in bf.finish(&gui) {
		if q.color != col do continue
		testing.expect(t, q.bounds.w <= 1.01 && q.bounds.x >= 0 && q.bounds.x < 100, "clipped")
		if q.bounds.x == 0 && q.bounds.y < 36 && q.bounds.y+q.bounds.h > 30 do left_ok = true
		if q.bounds.x >= 49 && q.bounds.x <= 50 && q.bounds.y < 5 do mid_ok = true
		if q.bounds.x >= 99 && q.bounds.y < 36 && q.bounds.y+q.bounds.h > 30 do right_ok = true
	}
	testing.expect(t, left_ok && mid_ok && right_ok, "interpolated")
}

@(test)
node_editor_drag_pan_connect_disable_and_layer :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	nodes := [2]Node{{20, 20, 60, 36, "A"}, {130, 80, 60, 36, "B"}}
	edges := make([dynamic]Node_Edge)
	defer delete(edges)
	append(&edges, Node_Edge{0, 1})
	build :: proc(gui: ^bf.UI, id: u64, nodes: []Node, edges: ^[dynamic]Node_Edge, disabled := false) {
		node_editor(test_page(gui, 300, 220), core.dark_theme(), id, Node_Editor{
			nodes = nodes, edges = edges, style = {width = 280, height = 180, disabled = disabled},
		})
		bf.finish(gui)
	}
	build(&gui, 77, nodes[:], &edges)
	testutil.point(&gui, .Move, 30, 30)
	testutil.point(&gui, .Down, 30, 30)
	testutil.point(&gui, .Move, 50, 45)
	testutil.point(&gui, .Up, 50, 45)
	testing.expect(t, nodes[0].x == 40 && nodes[0].y == 35, "drag moves")
	build(&gui, 77, nodes[:], &edges)
	testutil.point(&gui, .Move, 250, 150)
	testutil.point(&gui, .Down, 250, 150)
	testutil.point(&gui, .Move, 260, 155)
	testutil.point(&gui, .Up, 260, 155)
	testing.expect(t, nodes[0].x == 40 && nodes[0].y == 35, "pan keeps model")
	build(&gui, 77, nodes[:], &edges)
	_, panned := testutil.quad_of(gui.quads[:], {50, 40, 60, 36})
	testing.expect(t, panned && testutil.shown(&gui, "A") == 1, "paint shifted")
	testutil.point(&gui, .Move, 250, 150)
	testutil.point(&gui, .Down, 250, 150, .Middle)
	testutil.point(&gui, .Move, 260, 155, .Middle)
	testutil.point(&gui, .Up, 260, 155, .Middle)
	build(&gui, 77, nodes[:], &edges)
	_, mp := testutil.quad_of(gui.quads[:], {60, 45, 60, 36})
	testing.expect(t, nodes[0].x == 40 && nodes[0].y == 35 && mp, "middle pan")
	nodes2 := [2]Node{{10, 10, 50, 40, "A"}, {100, 10, 50, 40, "B"}}
	edges2: [dynamic]Node_Edge
	defer delete(edges2)
	node_editor(test_page(&gui, 220, 100), th, 88, Node_Editor{
		nodes = nodes2[:], edges = &edges2, style = {width = 200, height = 80},
	})
	bf.finish(&gui)
	bf.dispatch(&gui, {kind = .Move, x = 20, y = 20})
	bf.dispatch(&gui, {kind = .Down, x = 20, y = 20})
	bf.dispatch(&gui, {kind = .Up, x = 20, y = 20})
	node_editor(test_page(&gui, 220, 100), th, 88, Node_Editor{
		nodes = nodes2[:], edges = &edges2, style = {width = 200, height = 80},
	})
	bf.finish(&gui)
	bf.dispatch(&gui, {kind = .Move, x = 110, y = 20, ctrl = true})
	bf.dispatch(&gui, {kind = .Down, x = 110, y = 20, ctrl = true})
	bf.dispatch(&gui, {kind = .Up, x = 110, y = 20, ctrl = true})
	testing.expect(t, len(edges2) == 1 && edges2[0] == Node_Edge{0, 1}, "connects")
	node_editor(test_page(&gui, 220, 100), th, 88, Node_Editor{
		nodes = nodes2[:], edges = &edges2, style = {width = 200, height = 80},
	})
	bf.finish(&gui)
	testing.expect(t, testutil.count_color(gui.quads[:], th.colors.muted) > 0, "edge paints")
	nodes3 := [1]Node{{20, 20, 60, 36, "A"}}
	node_editor(test_page(&gui, 160, 100), th, 91, Node_Editor{nodes = nodes3[:], style = {width = 140, height = 80}})
	bf.finish(&gui)
	testutil.point(&gui, .Move, 30, 30)
	testutil.point(&gui, .Down, 30, 30)
	testing.expect(t, bf.captured(&gui, 91))
	node_editor(test_page(&gui, 160, 100), th, 91, Node_Editor{
		nodes = nodes3[:], style = {width = 140, height = 80, disabled = true},
	})
	bf.finish(&gui)
	testutil.point(&gui, .Up, 40, 40)
	node_editor(test_page(&gui, 160, 100), th, 91, Node_Editor{nodes = nodes3[:], style = {width = 140, height = 80}})
	bf.finish(&gui)
	testutil.point(&gui, .Move, 50, 50)
	testing.expect(t, nodes3[0].x == 20 && nodes3[0].y == 20, "disabled ends")
	nodes4 := [2]Node{{20, 20, 80, 40, "first"}, {50, 20, 80, 40, "second"}}
	node_editor(test_page(&gui, 180, 100), th, 92, Node_Editor{nodes = nodes4[:], style = {width = 160, height = 80}})
	quads2 := bf.finish(&gui)
	first_label_i, later_body_i := -1, -1
	for q, i in quads2 {
		if q.uv != {} && q.bounds.x >= 24 && q.bounds.x < 50 && q.bounds.y >= 20 && q.bounds.y < 60 && first_label_i < 0 {
			first_label_i = i
		}
		if q.bounds == {50, 20, 80, 40} do later_body_i = i
	}
	testing.expect(t, first_label_i >= 0 && later_body_i > first_label_i, "layer order")
}

@(test)
node_editor_needs_the_capture_to_drag_or_pan :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	nodes := [1]Node{{20, 20, 60, 36, "A"}}
	build :: proc(gui: ^bf.UI, nodes: []Node) {
		el := node_editor(test_page(gui, 300, 220), core.dark_theme(), 93, Node_Editor{
			nodes = nodes, style = {width = 280, height = 180},
		})
		bf.div(el, {id = 500, width = 40, height = 40})
		bf.finish(gui)
	}
	build(&gui, nodes[:])
	view := bf.kept(&gui, 93, Node_View)
	testutil.point(&gui, .Move, 30, 30)
	testutil.point(&gui, .Down, 30, 30)
	testutil.point(&gui, .Move, 50, 45)
	testutil.point(&gui, .Up, 50, 45)
	testing.expect(t, nodes[0].x == 20 && nodes[0].y == 20, "child press no drag")
	testutil.point(&gui, .Move, 70, 50)
	testutil.point(&gui, .Down, 70, 50)
	bf.invalidate(&gui)
	build(&gui, nodes[:])
	testutil.point(&gui, .Move, 90, 65)
	testutil.key(&gui, .Escape)
	testutil.point(&gui, .Move, 100, 75)
	testing.expect(t, nodes[0].x == 20 && nodes[0].y == 20, "drag ends with capture")
	testutil.point(&gui, .Move, 250, 150)
	testutil.point(&gui, .Down, 250, 150)
	bf.invalidate(&gui)
	build(&gui, nodes[:])
	testutil.point(&gui, .Move, 260, 160)
	testing.expect(t, view.pan_x == 0 && view.pan_y == 0, "pan ends with capture")
	testutil.point(&gui, .Move, 250, 150, .Middle)
	testutil.point(&gui, .Down, 250, 150, .Middle)
	testutil.key(&gui, .Escape)
	testutil.point(&gui, .Move, 260, 160, .Middle)
	testing.expect(t, view.pan_x == 0 && view.pan_y == 0, "Escape ends middle pan")
}
