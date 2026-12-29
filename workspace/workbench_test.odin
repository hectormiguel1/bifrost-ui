#+build !js
package workspace

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"
import "../core"
import "../testutil"

Workbench_Counts :: struct {
	apply, discard: int,
}

wb_apply :: proc(user: rawptr, _: u64) {
	(^Workbench_Counts)(user).apply += 1
}

wb_discard :: proc(user: rawptr, _: u64) {
	(^Workbench_Counts)(user).discard += 1
}

wb_frame :: proc(gui: ^bf.UI, th: core.Theme, width: f32, sel: ^int) -> (wb: Workbench) {
	wb = workbench_view(test_page(gui, width, 400), th, 50, {
		width = width, height = 400, labels = {"Main", "Side"}, selected = sel,
	})
	bf.finish(gui)
	return
}

@(test)
workbench_wide_builds_both_pages_with_fixed_side :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sel := 1
	wb := wb_frame(&gui, th, 900, &sel)
	testing.expect(t, wb.wide)
	_, main_ok := wb.page[0].?
	_, side_ok := wb.page[1].?
	testing.expect(t, main_ok && side_ok)
	testing.expect_value(t, testutil.rect_of(&gui, bf.sub(50, "page", u64(1))).w, f32(340))
	testing.expect_value(t, sel, 1)
}

@(test)
workbench_narrow_builds_selected_page_and_tab_click_switches :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sel := 5
	wb := wb_frame(&gui, th, 500, &sel)
	testing.expect(t, !wb.wide)
	testing.expect_value(t, sel, 1) // clamped
	_, main_ok := wb.page[0].?
	_, side_ok := wb.page[1].?
	testing.expect(t, !main_ok && side_ok)

	sel = 0
	wb = wb_frame(&gui, th, 500, &sel)
	_, main_ok = wb.page[0].?
	testing.expect(t, main_ok)
	testutil.click(&gui, bf.sub(bf.sub(50, "tabs"), core.Part.Item, 1))
	wb = wb_frame(&gui, th, 500, &sel)
	testing.expect_value(t, sel, 1)
	_, main_ok = wb.page[0].?
	testing.expect(t, !main_ok)
}

@(test)
inspector_buttons_follow_dirty_and_busy_and_fire_callbacks :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	e, q: edit.Edit
	defer edit.destroy(&e)
	defer edit.destroy(&q)
	rows := []Form_Row{{label = "Name", edit = &e}, {label = "Size", edit = &q, disabled = true}}
	counts: Workbench_Counts
	frame :: proc(gui: ^bf.UI, th: core.Theme, rows: []Form_Row, dirty, busy: bool, n: ^Workbench_Counts) {
		inspector_view(test_page(gui), th, 60, {
			rows = rows, dirty = dirty, busy = busy, on_apply = wb_apply, on_discard = wb_discard,
			user = n, message = "status",
		})
		bf.finish(gui)
	}
	frame(&gui, th, rows, false, false, &counts)
	testutil.click(&gui, bf.sub(60, "apply"))
	testing.expect_value(t, counts.apply, 0) // clean draft: disabled

	frame(&gui, th, rows, true, false, &counts)
	testutil.click(&gui, bf.sub(60, "apply"))
	testutil.click(&gui, bf.sub(60, "discard"))
	testing.expect_value(t, counts.apply, 1)
	testing.expect_value(t, counts.discard, 1)

	frame(&gui, th, rows, true, true, &counts)
	testutil.click(&gui, bf.sub(60, "apply"))
	testutil.click(&gui, bf.sub(60, "discard"))
	testing.expect_value(t, counts.apply, 1)
	testing.expect_value(t, counts.discard, 1)
}
