#+build !js
package data

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"
import "../core"
import "../testutil"

@(private = "file") Resize_Session_Rig :: struct {
	gui:       bf.UI,
	columns:   [2]Column,
	other_columns: [2]Column,
	widths:    [2]f32,
	replacement: [2]f32,
	column_count: int,
}

@(private = "file") resize_session_build :: proc(r: ^Resize_Session_Rig, widths: []f32, alternate_columns := false) {
	columns := r.columns[:r.column_count]
	if alternate_columns do columns = r.other_columns[:r.column_count]
	data_grid(test_page(&r.gui), core.dark_theme(), 730, {
		columns = columns, rows = 1,
		cell = proc(_: rawptr, _, _: int) -> ^edit.Edit { return nil },
		widths = widths,
	})
	bf.finish(&r.gui)
}

@(test)
resize_replacement_binding :: proc(t: ^testing.T) {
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
	resize_session_build(&r, r.replacement[:])
	testutil.point(&r.gui, .Move, x + 30, y)
	testing.expect_value(t, r.replacement[0], f32(220))
	testutil.point(&r.gui, .Up, x + 30, y)
}

@(test)
resize_session_preserves_drag_across_rebuilds_and_ignores_other_release :: proc(t: ^testing.T) {
	r := Resize_Session_Rig{
		gui = testutil.test_ui(t), columns = {{title = "A"}, {title = "B"}},
		other_columns = {{title = "Replacement"}, {title = "B"}}, widths = {140, 140}, column_count = 2,
	}
	defer bf.destroy(&r.gui)
	resize_session_build(&r, r.widths[:])
	left := testutil.rect_of(&r.gui, bf.sub(730, core.Part.Head, 0))
	x, y := left.x + left.w - 1, left.y + left.h / 2
	testutil.point(&r.gui, .Down, x, y)
	resize_session_build(&r, r.widths[:])
	testutil.point(&r.gui, .Up, x, y, .Secondary)
	testutil.point(&r.gui, .Move, x + 24, y)
	testing.expect_value(t, r.widths[0], f32(164))
	resize_session_build(&r, r.widths[:])
	testutil.point(&r.gui, .Up, x + 24, y)
	testing.expect_value(t, r.widths[0], f32(164))
}

@(test)
resize_session_rejects_column_identity_changes :: proc(t: ^testing.T) {
	r := Resize_Session_Rig{
		gui = testutil.test_ui(t), columns = {{title = "A"}, {title = "B"}},
		other_columns = {{title = "Replacement"}, {title = "B"}}, widths = {140, 140}, column_count = 2,
	}
	defer bf.destroy(&r.gui)
	resize_session_build(&r, r.widths[:])
	left := testutil.rect_of(&r.gui, bf.sub(730, core.Part.Head, 0))
	x, y := left.x + left.w - 1, left.y + left.h / 2
	testutil.point(&r.gui, .Down, x, y)
	resize_session_build(&r, r.widths[:], alternate_columns = true)
	testutil.point(&r.gui, .Move, x + 40, y)
	testing.expect_value(t, r.widths[0], f32(140))
}

@(test)
resize_session_ends_when_handle_is_removed_or_capture_is_lost :: proc(t: ^testing.T) {
	for loss in enum {Removed, Blur, Escape} {
		r := Resize_Session_Rig{
			gui = testutil.test_ui(t), columns = {{title = "A"}, {title = "B"}},
			other_columns = {{title = "Replacement"}, {title = "B"}}, widths = {140, 140}, column_count = 2,
		}
		defer bf.destroy(&r.gui)
		resize_session_build(&r, r.widths[:])
		left := testutil.rect_of(&r.gui, bf.sub(730, core.Part.Head, 0))
		x, y := left.x + left.w - 1, left.y + left.h / 2
		testutil.point(&r.gui, .Down, x, y)
		switch loss {
		case .Removed:
			r.column_count = 1
			resize_session_build(&r, r.widths[:1])
			r.column_count = 2
			resize_session_build(&r, r.widths[:])
		case .Blur:
			bf.dispatch(&r.gui, {kind = .Blur})
			resize_session_build(&r, r.widths[:])
		case .Escape:
			testutil.key(&r.gui, .Escape)
			resize_session_build(&r, r.widths[:])
		}
		width := r.widths[0]
		testutil.point(&r.gui, .Move, x + 40, y)
		testing.expect_value(t, r.widths[0], width)
	}
}
