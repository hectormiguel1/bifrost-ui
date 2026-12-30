#+build !js
package workspace

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
Asset_Test_Rig :: struct { gui: bf.UI, selected: [32]bool, moved_from, moved_to: int }

@(private = "file")
asset_test_build :: proc(r: ^Asset_Test_Rig) {
	imgs := [?]u32{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30}
	asset_grid(test_page(&r.gui, 360, 180), core.dark_theme(), 90, {images = imgs[:], selected = r.selected[:], columns = 0, tile = 80, height = 170})
	bf.finish(&r.gui)
}

@(test)
asset_grid_virtualizes_and_selects_on_real_click :: proc(t: ^testing.T) {
	r := Asset_Test_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	asset_test_build(&r)
	// Auto columns use the available width, with only visible rows and overscan built.
	shown := 0
	for i in 0..<30 do if testutil.has(&r.gui, bf.sub(90, core.Part.Item, u64(i))) do shown += 1
	testing.expect(t, shown < 30 && shown >= 12, "only visible thumbnails and overscan are built")
	testing.expect(t, testutil.rect_of(&r.gui, bf.sub(90, core.Part.Item, 0)).y == testutil.rect_of(&r.gui, bf.sub(90, core.Part.Item, 3)).y, "measured width fits four thumbnails per row")
	testing.expect(t, testutil.rect_of(&r.gui, bf.sub(90, core.Part.Item, 4)).y > testutil.rect_of(&r.gui, bf.sub(90, core.Part.Item, 0)).y, "the next thumbnail starts a new row")
	id := bf.sub(90, core.Part.Item, 1)
	testutil.click(&r.gui, id)
	testing.expect(t, r.selected[1], "click toggles selection")
	asset_test_build(&r)
	testing.expect(t, r.selected[1], "selection survives the next build")
}

@(test)
image_viewer_wheel_zoom_and_home_reset_are_input_driven :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := Image_Viewer_State{}
	build := proc(gui: ^bf.UI, state: ^Image_Viewer_State) {
		image_viewer(test_page(gui, 320, 200), core.dark_theme(), 91, {image = 1, width = 160, height = 300, state = state, style = {width = 100, height = 80, grow = 0, shrink = 0}})
		bf.finish(gui)
	}
	build(&gui, &state)
	bf.dispatch(&gui, {kind = .Scroll, x = 50, y = 40, dy = 1})
	testing.expect(t, state.zoom > 1, "wheel zoom increases scale")
	testing.expect(t, state.pan_x < 0, "zoom creates negative horizontal pan")
	testing.expect(t, state.pan_y < 0, "zoom creates negative vertical pan")
	testutil.point(&gui, .Down, 50, 40)
	build(&gui, &state)
	testutil.point(&gui, .Move, -300, -300)
	testing.expect(t, state.pan_x >= 100-state.zoom*160 && state.pan_x <= 0, "drag clamps to measured viewer bounds after rebuild")
	testutil.point(&gui, .Up, -300, -300)
	testutil.click_at(&gui, 50, 40)
	testutil.key(&gui, .Home)
	testing.expect(t, state.zoom == 1 && state.pan_x == 0 && state.pan_y == 0, "Home restores actual size at the top left")
}

@(test)
reorderable_list_moves_after_drag_events :: proc(t: ^testing.T) {
	r := Asset_Test_Rig{gui = testutil.test_ui(t), moved_from = -1, moved_to = -1}
	defer bf.destroy(&r.gui)
	rows := proc(row: bf.Element, index: int, _: rawptr) { bf.label(row, "Asset") }
	reorderable_list(test_page(&r.gui, 240, 160), core.dark_theme(), 92, {
		count = 5, height = 140, row_height = 28, render = rows, user = &r,
		move = proc(user: rawptr, from, to: int) {
			x := cast(^Asset_Test_Rig)user
			x.moved_from, x.moved_to = from, to
		},
	})
	bf.finish(&r.gui)
	testutil.point(&r.gui, .Move, 80, 14)
	testutil.point(&r.gui, .Down, 80, 14)
	reorderable_list(test_page(&r.gui, 240, 160), core.dark_theme(), 92, {
		count = 5, height = 140, row_height = 28, render = rows, user = &r,
		move = proc(user: rawptr, from, to: int) {
			x := cast(^Asset_Test_Rig)user
			x.moved_from, x.moved_to = from, to
		},
	})
	bf.finish(&r.gui)
	testutil.point(&r.gui, .Move, 80, 72)
	testutil.point(&r.gui, .Up, 80, 72)
	testing.expect(t, r.moved_from == 0 && r.moved_to == 2, "drag reports source and insertion row")
}

@(test)
asset_grid_custom_render_uses_count_and_selects :: proc(t: ^testing.T) {
	Custom_Rig :: struct {
		gui:      bf.UI,
		selected: [5]bool,
		rendered: int,
		last_idx: int,
		last_sel: bool,
	}
	r := Custom_Rig{gui = testutil.test_ui(t), last_idx = -1}
	defer bf.destroy(&r.gui)
	render := proc(cell: bf.Element, index: int, user: rawptr) {
		x := cast(^Custom_Rig)user
		x.rendered += 1
		bf.label(cell, "tile")
	}
	on_select := proc(user: rawptr, index: int, selected: bool) {
		x := cast(^Custom_Rig)user
		x.last_idx, x.last_sel = index, selected
	}
	asset_grid(test_page(&r.gui, 300, 180), core.dark_theme(), 93, {
		count = len(r.selected), selected = r.selected[:], columns = 3, tile = 60, height = 140,
		render = render, on_select = on_select, user = &r,
	})
	bf.finish(&r.gui)
	testing.expect(t, r.rendered == 5, "custom render runs for count without images")
	testutil.click(&r.gui, bf.sub(93, core.Part.Item, 2))
	testing.expect(t, r.selected[2] && r.last_idx == 2 && r.last_sel, "click toggles custom tile and reports selection")
	asset_grid(test_page(&r.gui, 300, 180), core.dark_theme(), 94, {count = 5, columns = 3, tile = 60, height = 140})
	bf.finish(&r.gui)
	testing.expect(t, !testutil.has(&r.gui, bf.sub(94, core.Part.Item, 0)), "image mode ignores count when images is empty")
}

@(test)
image_viewer_custom_paint_tracks_zoom_and_pan :: proc(t: ^testing.T) {
	Paint_Probe :: struct {
		calls:  int,
		bounds: bf.Rect,
	}
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := Image_Viewer_State{}
	probe := Paint_Probe{}
	paint := proc(c: bf.Canvas, user: rawptr) {
		p := cast(^Paint_Probe)user
		p.calls += 1
		p.bounds = c.bounds
	}
	build := proc(gui: ^bf.UI, state: ^Image_Viewer_State, probe: ^Paint_Probe, paint: proc(c: bf.Canvas, user: rawptr)) {
		image_viewer(test_page(gui, 100, 80), core.dark_theme(), 95, {
			width = 160, height = 120, state = state, user = probe, paint = paint,
			style = {width = 100, height = 80, grow = 0, shrink = 0},
		})
		bf.finish(gui)
	}
	build(&gui, &state, &probe, paint)
	testing.expect(t, probe.calls == 1 && probe.bounds == {0, 0, 160, 120}, "paint receives unzoomed image bounds")
	viewport := testutil.rect_of(&gui, 95)
	testing.expect(t, viewport.w == 100 && viewport.h == 80, "viewport is 100x80")
	bf.dispatch(&gui, {kind = .Scroll, x = 50, y = 40, dy = 1})
	build(&gui, &state, &probe, paint)
	testing.expect(t, probe.calls == 2, "rebuild invokes custom paint")
	testing.expect(t, probe.bounds.x < 0 && probe.bounds.y < 0, "zoom pans custom paint origin")
	testing.expect(t, testutil.near(probe.bounds.x, state.pan_x) && testutil.near(probe.bounds.y, state.pan_y), "paint origin matches viewer pan")
	testing.expect(t, testutil.near(probe.bounds.w, 160 * state.zoom) && testutil.near(probe.bounds.h, 120 * state.zoom), "paint size matches zoomed image")
}

@(test)
viewer_reset_keeps_natural_dimensions :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	for size in ([][2]f32{{40, 70}, {320, 90}, {120, 300}, {0, 40}, {20, -1}}) {
		state := Image_Viewer_State{zoom = 2, pan_x = -3, pan_y = -4}
		bounds: bf.Rect
		for i in 0..<2 {
			image_viewer(test_page(&gui, 100, 80), core.dark_theme(), 85, {
				width = size.x, height = size.y, state = &state, user = &bounds,
				paint = proc(c: bf.Canvas, user: rawptr) { (cast(^bf.Rect)user)^ = c.bounds },
			})
			bf.finish(&gui)
			if i == 0 {
				testutil.click_at(&gui, 10, 10)
				testutil.key(&gui, .Home)
			}
		}
		testing.expect(t, state.zoom == 1 && state.pan_x == 0 && state.pan_y == 0)
		if size.x > 0 && size.y > 0 {
			testing.expect_value(t, bounds, bf.Rect{0, 0, size.x, size.y})
		} else {
			testing.expect_value(t, bounds, bf.Rect{})
		}
	}
}
