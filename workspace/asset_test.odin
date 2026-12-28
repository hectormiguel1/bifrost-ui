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
image_viewer_wheel_zoom_and_home_fit_are_input_driven :: proc(t: ^testing.T) {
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
	testing.expect(t, state.zoom == 1 && state.pan_x == 0 && state.pan_y == 0, "Home fits the image")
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
