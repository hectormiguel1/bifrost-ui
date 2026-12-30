#+build !js
package workspace

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

// A 100x80 viewer over a 160x120 image. A pan can move 60 px horizontally and 40 px vertically.
@(private = "file")
Pan_Rig :: struct { gui: bf.UI, state: Image_Viewer_State, disabled: bool }

@(private = "file")
pan_build :: proc(r: ^Pan_Rig) {
	image_viewer(test_page(&r.gui, 100, 80), core.dark_theme(), 96, {
		image = 1, width = 160, height = 120, state = &r.state,
		style = {width = 100, height = 80, grow = 0, shrink = 0, disabled = r.disabled},
	})
	bf.finish(&r.gui)
}

// Primary press on the viewer's body, then a frame so the press survives the rebuild.
@(private = "file")
pan_press :: proc(r: ^Pan_Rig, x: f32) {
	testutil.point(&r.gui, .Down, x, 40)
	pan_build(r)
}

@(test)
image_viewer_pan_needs_primary_press :: proc(t: ^testing.T) {
	r := Pan_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	pan_build(&r)
	testutil.point(&r.gui, .Down, 50, 40, .Secondary)
	pan_build(&r)
	testutil.point(&r.gui, .Move, 30, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == 0 && !r.state.dragging, "a secondary press does not start a pan")
}

@(test)
image_viewer_pan_continues_across_frames :: proc(t: ^testing.T) {
	r := Pan_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	pan_build(&r)
	pan_press(&r, 50)
	testutil.point(&r.gui, .Move, 40, 40)
	pan_build(&r)
	testutil.point(&r.gui, .Move, 35, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == -15, "a primary drag pans across rebuilds")
	testutil.point(&r.gui, .Up, 35, 40)
	pan_build(&r)
	testutil.point(&r.gui, .Move, 20, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == -15, "the primary release ends the pan")
}

@(test)
image_viewer_pan_ends_on_real_blur :: proc(t: ^testing.T) {
	r := Pan_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	pan_build(&r)
	pan_press(&r, 50)
	bf.dispatch(&r.gui, {kind = .Blur})
	testutil.point(&r.gui, .Move, 30, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == 0 && !r.state.dragging, "blur ends the press, so the next move does not pan")
	testutil.point(&r.gui, .Move, 20, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == 0, "later movement without a press does not pan")
	pan_press(&r, 20)
	testutil.point(&r.gui, .Move, 10, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == -10, "a new press pans from its own start")
}

@(test)
image_viewer_pan_ends_on_escape_and_disabled_build :: proc(t: ^testing.T) {
	r := Pan_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	pan_build(&r)
	pan_press(&r, 50)
	testutil.key(&r.gui, .Escape)
	testutil.point(&r.gui, .Move, 30, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == 0 && !r.state.dragging, "escape ends the drag")

	pan_press(&r, 50)
	r.disabled = true
	pan_build(&r)
	testutil.point(&r.gui, .Move, 30, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == 0 && !r.state.dragging, "a disabled build drops the drag")

	r.disabled = false
	pan_build(&r)
	testutil.point(&r.gui, .Move, 40, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == 0, "re-enabling does not resume the old drag")
}

@(test)
image_viewer_pan_ignores_unrelated_release :: proc(t: ^testing.T) {
	r := Pan_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	pan_build(&r)
	pan_press(&r, 50)
	testutil.point(&r.gui, .Up, 50, 40, .Secondary)
	pan_build(&r)
	testutil.point(&r.gui, .Move, 40, 40)
	pan_build(&r)
	testing.expect(t, r.state.pan_x == -10, "a secondary release keeps the primary pan")
}
