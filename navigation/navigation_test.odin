#+test
#+build !js
package ui_navigation

import bf "shared:bifrost"
import "core:testing"
import "../controls"
import "../core"
import "../overlays"
import "../testutil"

@(private = "file") nav_press :: proc(t: ^testing.T, gui: ^bf.UI, id: u64) {
	testing.expectf(t, testutil.has(gui, id), "control %v is not in the frame", id)
	testutil.click(gui, id)
}

@(test)
nav_stack_push_back_forward :: proc(t: ^testing.T) {
	s := navigation_stack_new()
	defer navigation_stack_destroy(&s)
	testing.expect(t, !navigation_stack_can_back(&s) && !navigation_stack_can_forward(&s))
	for id in ([]u64{1, 2, 3}) do testing.expect(t, navigation_stack_push(&s, id))
	for _ in 0 ..< 2 do testing.expect(t, navigation_stack_back(&s))
	testing.expect_value(t, navigation_stack_current(&s).id, u64(1))
	testing.expect(t, !navigation_stack_back(&s), "back stops at the first entry")
	testing.expect(t, navigation_stack_forward(&s))
	testing.expect_value(t, navigation_stack_current(&s).id, u64(2))
	testing.expect(t, navigation_stack_push(&s, 4))
	testing.expect_value(t, navigation_stack_current(&s).id, u64(4))
	testing.expect(t, !navigation_stack_can_forward(&s), "a new entry drops forward entries")
	a := 42
	testing.expect(t, navigation_stack_push(&s, 5, rawptr(&a)))
	testing.expect(t, navigation_stack_current(&s).data == rawptr(&a))
}

@(private = "file") Rig :: struct {
	gui:                  bf.UI,
	stack:                Navigation_Stack,
	current, calls, last: int,
	loop:                 bool,
}

@(private = "file") nav_record :: proc(user: rawptr, entry: Navigation_Entry) {
	r := cast(^Rig)user
	r.calls, r.last = r.calls + 1, int(entry.id)
}

@(private = "file") rig_record :: proc(user: rawptr, index: int) {
	r := cast(^Rig)user
	r.calls, r.last = r.calls + 1, index
}

@(test)
navigation_bar_moves_the_stack_by_click :: proc(t: ^testing.T) {
	r := Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	defer navigation_stack_destroy(&r.stack)
	for id in ([]u64{1, 2, 3}) do navigation_stack_push(&r.stack, id)
	for c in ([]struct {
		id:          u64,
		last, calls: int,
	}{{bf.sub(10, Nav_Part.Back), 2, 1}, {bf.sub(10, Nav_Part.Forward), 3, 2}}) {
		navigation_bar(test_page(&r.gui), core.dark_theme(), 10, {stack = &r.stack, on_navigate = nav_record, user = &r})
		bf.finish(&r.gui)
		nav_press(t, &r.gui, c.id)
		testing.expect_value(t, r.last, c.last)
		testing.expect_value(t, r.calls, c.calls)
	}
}

@(private = "file") wizard_build :: proc(r: ^Rig) {
	wizard_stepper(test_page(&r.gui), core.dark_theme(), 20, {
		steps = []string{"Account", "Address", "Pay"}, current = &r.current, on_change = rig_record, user = r,
	})
	bf.finish(&r.gui)
}

@(test)
wizard_stepper_moves_and_clamps :: proc(t: ^testing.T) {
	r := Rig{gui = testutil.test_ui(t), current = 99}
	defer bf.destroy(&r.gui)
	wizard_build(&r)
	testing.expect_value(t, r.current, 2)
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Prev))
	wizard_build(&r)
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Step, 0))
	testing.expect_value(t, r.current, 0)
	testing.expect_value(t, r.calls, 2)
	r.current = -5
	wizard_build(&r)
	testing.expect_value(t, r.current, 0)
}

@(private = "file") carousel_build :: proc(r: ^Rig) {
	slide :: proc(stage: bf.Element, _: int, _: rawptr) { bf.label(stage, "slide") }
	carousel(test_page(&r.gui), core.dark_theme(), 30, {
		count = 3, current = &r.current, loop = r.loop, height = 80, slide = slide, on_change = rig_record, user = r,
	})
	bf.finish(&r.gui)
}

@(test)
carousel_moves_by_button_dot_and_loop :: proc(t: ^testing.T) {
	r := Rig{gui = testutil.test_ui(t), current = 7}
	defer bf.destroy(&r.gui)
	carousel_build(&r)
	testing.expect_value(t, r.current, 2)
	prev, next := bf.sub(30, Nav_Part.Prev), bf.sub(30, Nav_Part.Next)
	nav_press(t, &r.gui, prev)
	carousel_build(&r)
	testing.expect_value(t, r.current, 1)
	nav_press(t, &r.gui, bf.sub(30, Nav_Part.Dot, 0))
	carousel_build(&r)
	testing.expect_value(t, r.current, 0)
	r.loop = true
	carousel_build(&r)
	nav_press(t, &r.gui, prev)
	testing.expect_value(t, r.last, 2)
	carousel_build(&r)
	nav_press(t, &r.gui, next)
	testing.expect_value(t, r.last, 0)
}

@(test)
popover_anchors_under_its_trigger_and_dismisses :: proc(t: ^testing.T) {
	gui, open := testutil.test_ui(t), false
	defer bf.destroy(&gui)
	content :: proc(body: bf.Element, _: rawptr) { bf.label(body, "Details") }
	build :: proc(gui: ^bf.UI, open: ^bool) {
		anchor := bf.div(test_page(gui), {padding = {left = 100, top = 100}})
		popover(anchor, core.dark_theme(), 40, "Open", {open = open, width = 200, content = content})
		bf.finish(gui)
	}
	trigger, panel := bf.sub(40, Nav_Part.Trigger), bf.sub(40, Nav_Part.Body)
	build(&gui, &open)
	nav_press(t, &gui, trigger)
	build(&gui, &open)
	tr, pr := testutil.rect_of(&gui, trigger), testutil.rect_of(&gui, panel)
	testing.expect(t, testutil.near(pr.x, tr.x) && testutil.near(pr.y, tr.y + tr.h))
	testutil.key(&gui, .Escape)
	testing.expect(t, !open)
	build(&gui, &open)
	nav_press(t, &gui, trigger)
	build(&gui, &open)
	testutil.click_at(&gui, 5, 5)
	testing.expect(t, !open)
}

@(private = "file") pop_buttons :: proc(body: bf.Element, _: rawptr) {
	controls.button(body, core.dark_theme(), 41, "One")
	controls.button(body, core.dark_theme(), 42, "Two")
}

@(test)
popover_keeps_focus_inside_and_restores_it_on_external_close :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	open := false
	build :: proc(gui: ^bf.UI, open: ^bool) {
		page := test_page(gui)
		popover(page, core.dark_theme(), 43, "Open", {open = open, content = pop_buttons})
		controls.button(page, core.dark_theme(), 44, "Behind")
		bf.finish(gui)
	}
	trigger, panel := bf.sub(43, Nav_Part.Trigger), bf.sub(43, Nav_Part.Body)
	build(&gui, &open)
	testing.expect(t, bf.focus(&gui, trigger))
	testutil.key(&gui, .Enter)
	testing.expect(t, open)
	build(&gui, &open)
	testing.expect(t, bf.focus(&gui, 41))
	for shift in ([]bool{false, true}) {
		for _ in 0 ..< 4 {
			testutil.key(&gui, .Tab, shift = shift)
			at := bf.focused(&gui)
			testing.expectf(t, at == 41 || at == 42 || at == panel, "Tab left the popover for %v, shift %v", at, shift)
		}
	}
	r := testutil.rect_of(&gui, panel)
	testutil.click_at(&gui, r.x + r.w - 2, r.y + r.h - 2)
	testing.expect_value(t, bf.focused(&gui), panel)
	testing.expect(t, bf.focus(&gui, 42))
	open = false
	build(&gui, &open)
	testing.expect_value(t, bf.focused(&gui), trigger)
}

@(test)
notification_center_read_dismiss_and_clear :: proc(t: ^testing.T) {
	gui, nc := testutil.test_ui(t), notification_center_new()
	defer bf.destroy(&gui)
	defer notification_center_destroy(&nc)
	buf := [5]u8{'S', 'a', 'v', 'e', 'd'}
	testing.expect(t, notification_add(&nc, 1, string(buf[:]), .Success))
	buf[0] = 'X'
	testing.expect_value(t, nc.items[0].message, "Saved")
	testing.expect(t, !notification_add(&nc, 0, "zero"))
	testing.expect(t, !notification_add(&nc, 1, "dup"))
	notification_add(&nc, 2, "Disk full", .Danger)
	notice_build :: proc(gui: ^bf.UI, nc: ^Notification_Center) {
		notification_center(test_page(gui), core.dark_theme(), 50, nc)
		bf.finish(gui)
	}
	notice_build(&gui, &nc)
	nav_press(t, &gui, bf.sub(50, Nav_Part.Read, 1))
	notice_build(&gui, &nc)
	testing.expect(t, !testutil.has(&gui, bf.sub(50, Nav_Part.Read, 1)), "a read notice has no Read button")
	nav_press(t, &gui, bf.sub(50, Nav_Part.Dismiss, 2))
	notice_build(&gui, &nc)
	testing.expect_value(t, len(nc.items), 1)
	testing.expect(t, !notification_dismiss(&nc, 2))
	nav_press(t, &gui, bf.sub(50, Nav_Part.Clear))
	notice_build(&gui, &nc)
	testing.expect_value(t, len(nc.items), 0)
	testing.expect_value(t, testutil.shown(&gui, "No notifications"), 1)
	testing.expect(t, notification_add(&nc, 1, "Again"))
}

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return overlays.layers(bf.begin(gui, w, h))
}
