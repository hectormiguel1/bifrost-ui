#+build !js
package workspace

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
Session :: struct { gui: bf.UI, calls, from, to: int }

@(private = "file")
reorder_frame :: proc(r: ^Session, count: int, revision: u64 = 0) {
	reorderable_list(test_page(&r.gui, 240, 160), core.dark_theme(), 93, {
		count = count, row_height = 28, height = 140, user = r, revision = revision,
		render = proc(row: bf.Element, i: int, _: rawptr) {
			if i == 0 do bf.button(row, 94, "Child", {height = 24})
		},
		move = proc(user: rawptr, from, to: int) {
			s := cast(^Session)user
			s.calls += 1
			s.from, s.to = from, to
		},
	})
	bf.finish(&r.gui)
}

@(test)
reorder_session_cancels_invalid_drags :: proc(t: ^testing.T) {
	r := Session{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	for i in 0 ..< 7 {
		reorder_frame(&r, 5)
		testutil.point(&r.gui, .Down, 70, 14 if i == 0 else 126)
		switch i {
		case 0: testing.expect(t, bf.captured(&r.gui, 94))
		case 1: reorder_frame(&r, 2)
		case 2: reorder_frame(&r, 0)
		case 3: reorder_frame(&r, 5, 1)
		case 4: testutil.key(&r.gui, .Escape)
		case 5: bf.dispatch(&r.gui, {kind = .Blur})
		case 6: testutil.point(&r.gui, .Down, 70, 14)
		}
		testutil.point(&r.gui, .Move, 70, 42)
		testutil.point(&r.gui, .Up, 70, 42)
		testing.expect_value(t, r.calls, 0)
	}
	reorder_frame(&r, 5)
	testutil.point(&r.gui, .Down, 70, 126, .Secondary)
	testutil.point(&r.gui, .Move, 70, 42)
	testutil.point(&r.gui, .Up, 70, 42, .Secondary)
	testing.expect_value(t, r.calls, 0)
	testutil.point(&r.gui, .Down, 70, 126)
	testutil.point(&r.gui, .Up, 70, 42, .Secondary)
	reorder_frame(&r, 5)
	testutil.point(&r.gui, .Move, 70, 42)
	testutil.point(&r.gui, .Up, 70, 42)
	testutil.point(&r.gui, .Up, 70, 42)
	testing.expect(t, r.calls == 1 && r.from == 4 && r.to == 1)
}
