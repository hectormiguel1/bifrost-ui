#+build !js
package ui_navigation

import bf "bifrost:."
import "core:testing"
import "../controls"
import "../core"
import "../overlays"
import "../testutil"

// Presses the control with this id in the last built frame. A missing id fails instead of clicking the page.
@(private = "file") nav_press :: proc(t: ^testing.T, gui: ^bf.UI, id: u64) {
	testing.expectf(t, testutil.has(gui, id), "control %v is not in the frame", id)
	testutil.click(gui, id)
}

@(test)
nav_stack_push_back_forward :: proc(t: ^testing.T) {
	s := navigation_stack_new()
	defer navigation_stack_destroy(&s)
	testing.expect(t, !navigation_stack_can_back(&s) && !navigation_stack_can_forward(&s))
	testing.expect(t, !navigation_stack_back(&s) && !navigation_stack_forward(&s))
	testing.expect_value(t, navigation_stack_current(&s), Navigation_Entry{})

	for id in ([]u64{1, 2, 3}) do testing.expect(t, navigation_stack_push(&s, id))
	testing.expect_value(t, navigation_stack_current(&s).id, u64(3))
	testing.expect(t, navigation_stack_back(&s))
	testing.expect(t, navigation_stack_back(&s))
	testing.expect_value(t, navigation_stack_current(&s).id, u64(1))
	testing.expect(t, !navigation_stack_back(&s), "back stops at the first entry")
	testing.expect(t, navigation_stack_forward(&s))
	testing.expect_value(t, navigation_stack_current(&s).id, u64(2))
}

@(test)
nav_stack_push_drops_forward_entries :: proc(t: ^testing.T) {
	s := navigation_stack_new()
	defer navigation_stack_destroy(&s)
	for id in ([]u64{1, 2, 3}) do navigation_stack_push(&s, id)
	navigation_stack_back(&s)
	navigation_stack_back(&s)
	testing.expect(t, navigation_stack_push(&s, 4))
	testing.expect_value(t, len(s.entries), 2)
	testing.expect_value(t, navigation_stack_current(&s).id, u64(4))
	testing.expect(t, !navigation_stack_can_forward(&s))
}

@(test)
nav_stack_keeps_borrowed_data :: proc(t: ^testing.T) {
	a, b := 42, 100
	s := navigation_stack_new()
	defer navigation_stack_destroy(&s)
	navigation_stack_push(&s, 1, rawptr(&a))
	navigation_stack_push(&s, 2, rawptr(&b))
	testing.expect(t, navigation_stack_current(&s).data == rawptr(&b))
	navigation_stack_back(&s)
	testing.expect(t, navigation_stack_current(&s).data == rawptr(&a))
}

@(test)
notification_center_owns_its_messages :: proc(t: ^testing.T) {
	nc := notification_center_new()
	defer notification_center_destroy(&nc)

	buf := [5]u8{'S', 'a', 'v', 'e', 'd'}
	testing.expect(t, notification_add(&nc, 1, string(buf[:]), .Success))
	buf[0] = 'X' // The center copied the message, so the caller's bytes can change.
	testing.expect_value(t, nc.items[0].message, "Saved")

	testing.expect(t, !notification_add(&nc, 0, "zero id"), "id 0 is not interactive")
	testing.expect(t, !notification_add(&nc, 1, "duplicate"), "ids are unique")
	testing.expect(t, notification_add(&nc, 2, "Second", .Danger))
	testing.expect(t, notification_add(&nc, 3, "Third", .Warning))

	testing.expect(t, notification_dismiss(&nc, 2))
	testing.expect_value(t, len(nc.items), 2)
	testing.expect_value(t, nc.items[1].id, u64(3))
	testing.expect(t, !notification_dismiss(&nc, 2), "a dismissed id is gone")

	testing.expect(t, notification_mark_read(&nc, 3))
	testing.expect(t, !nc.items[0].read && nc.items[1].read)

	notification_clear(&nc)
	testing.expect_value(t, len(nc.items), 0)
	testing.expect(t, notification_add(&nc, 1, "Again"), "an id is free after clear")
}

@(private = "file") Nav_Rig :: struct {
	gui:   bf.UI,
	stack: Navigation_Stack,
	calls: int,
	last:  u64,
}

@(private = "file") nav_record :: proc(user: rawptr, entry: Navigation_Entry) {
	r := cast(^Nav_Rig)user
	r.calls += 1
	r.last = entry.id
}

@(private = "file") nav_build :: proc(r: ^Nav_Rig) {
	page := test_page(&r.gui)
	navigation_bar(page, core.dark_theme(), 10, {stack = &r.stack, on_navigate = nav_record, user = r})
	bf.finish(&r.gui)
}

@(test)
navigation_bar_moves_the_stack_by_click :: proc(t: ^testing.T) {
	r := Nav_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	defer navigation_stack_destroy(&r.stack)
	for id in ([]u64{1, 2, 3}) do navigation_stack_push(&r.stack, id)
	back, forward := bf.sub(10, Nav_Part.Back), bf.sub(10, Nav_Part.Forward)

	nav_build(&r)
	nav_press(t, &r.gui, back)
	testing.expect_value(t, r.last, u64(2))
	nav_build(&r)
	nav_press(t, &r.gui, back)
	testing.expect_value(t, r.last, u64(1))
	nav_build(&r)
	nav_press(t, &r.gui, back) // Back is disabled at the first entry, so nothing happens.
	testing.expect_value(t, r.calls, 2)

	nav_build(&r)
	nav_press(t, &r.gui, forward)
	testing.expect_value(t, r.last, u64(2))
	nav_build(&r)
	nav_press(t, &r.gui, forward)
	testing.expect_value(t, r.last, u64(3))
	nav_build(&r)
	nav_press(t, &r.gui, forward)
	testing.expect_value(t, r.calls, 4)
}

@(private = "file") Wizard_Rig :: struct {
	gui:     bf.UI,
	current: int,
	calls:   int,
	last:    int,
}

@(private = "file") wizard_record :: proc(user: rawptr, index: int) {
	r := cast(^Wizard_Rig)user
	r.calls += 1
	r.last = index
}

@(private = "file") wizard_build :: proc(r: ^Wizard_Rig) {
	steps := []string{"Account", "Address", "Pay", "Review"}
	page := test_page(&r.gui)
	wizard_stepper(page, core.dark_theme(), 20, {steps = steps, current = &r.current, on_change = wizard_record, user = r})
	bf.finish(&r.gui)
}

@(test)
wizard_stepper_moves_and_clamps :: proc(t: ^testing.T) {
	r := Wizard_Rig{gui = testutil.test_ui(t), current = 99}
	defer bf.destroy(&r.gui)
	wizard_build(&r)
	testing.expect_value(t, r.current, 3)

	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Next)) // The last step has no Next.
	testing.expect_value(t, r.calls, 0)
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Prev))
	testing.expect_value(t, r.current, 2)
	testing.expect_value(t, r.last, 2)

	wizard_build(&r)
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Step, 0))
	testing.expect_value(t, r.current, 0)
	testing.expect_value(t, r.calls, 2)

	wizard_build(&r)
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Step, 0)) // Picking the current step changes nothing.
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Prev)) // The first step has no Back.
	testing.expect_value(t, r.calls, 2)

	wizard_build(&r)
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Next))
	testing.expect_value(t, r.current, 1)
	wizard_build(&r)
	nav_press(t, &r.gui, bf.sub(20, Nav_Part.Step, 3))
	testing.expect_value(t, r.current, 3)
	testing.expect_value(t, r.calls, 4)

	r.current = -5
	wizard_build(&r)
	testing.expect_value(t, r.current, 0)
}

@(private = "file") Carousel_Rig :: struct {
	gui:     bf.UI,
	current: int,
	loop:    bool,
	calls:   int,
	last:    int,
	shown:   int, // the slide the last build drew
}

@(private = "file") carousel_slide :: proc(stage: bf.Element, index: int, user: rawptr) {
	r := cast(^Carousel_Rig)user
	r.shown = index
	bf.label(stage, "slide")
}

@(private = "file") carousel_record :: proc(user: rawptr, index: int) {
	r := cast(^Carousel_Rig)user
	r.calls += 1
	r.last = index
}

@(private = "file") carousel_build :: proc(r: ^Carousel_Rig) {
	page := test_page(&r.gui)
	carousel(page, core.dark_theme(), 30, {
		count = 3, current = &r.current, loop = r.loop, height = 80,
		slide = carousel_slide, on_change = carousel_record, user = r,
	})
	bf.finish(&r.gui)
}

@(test)
carousel_moves_by_button_dot_and_loop :: proc(t: ^testing.T) {
	r := Carousel_Rig{gui = testutil.test_ui(t), current = 7}
	defer bf.destroy(&r.gui)
	carousel_build(&r)
	testing.expect_value(t, r.current, 2)
	testing.expect_value(t, r.shown, 2)

	nav_press(t, &r.gui, bf.sub(30, Nav_Part.Next)) // The last slide has no Next without a loop.
	testing.expect_value(t, r.calls, 0)
	nav_press(t, &r.gui, bf.sub(30, Nav_Part.Prev))
	carousel_build(&r)
	testing.expect_value(t, r.current, 1)
	testing.expect_value(t, r.shown, 1)

	nav_press(t, &r.gui, bf.sub(30, Nav_Part.Dot, 0))
	carousel_build(&r)
	testing.expect_value(t, r.current, 0)
	testing.expect_value(t, r.calls, 2)
	nav_press(t, &r.gui, bf.sub(30, Nav_Part.Prev)) // The first slide has no Back without a loop.
	testing.expect_value(t, r.calls, 2)

	r.loop = true
	carousel_build(&r)
	nav_press(t, &r.gui, bf.sub(30, Nav_Part.Prev))
	testing.expect_value(t, r.last, 2)
	carousel_build(&r)
	nav_press(t, &r.gui, bf.sub(30, Nav_Part.Next))
	testing.expect_value(t, r.last, 0)
	testing.expect_value(t, r.calls, 4)
}

@(private = "file") Pop_Rig :: struct {
	gui:  bf.UI,
	open: bool,
}

@(private = "file") pop_content :: proc(body: bf.Element, _: rawptr) {
	bf.label(body, "Details")
}

@(private = "file") pop_build :: proc(r: ^Pop_Rig) {
	page := test_page(&r.gui)
	anchor := bf.div(page, {padding = {left = 100, top = 100}})
	popover(anchor, core.dark_theme(), 40, "Open", {open = &r.open, width = 200, content = pop_content, user = r})
	bf.finish(&r.gui)
}

@(test)
popover_anchors_under_its_trigger_and_dismisses :: proc(t: ^testing.T) {
	r := Pop_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	trigger, panel := bf.sub(40, Nav_Part.Trigger), bf.sub(40, Nav_Part.Body)

	pop_build(&r)
	testing.expect(t, !testutil.has(&r.gui, panel), "a closed popover builds no panel")
	nav_press(t, &r.gui, trigger)
	testing.expect(t, r.open, "the trigger opens it")

	pop_build(&r)
	testing.expect(t, testutil.has(&r.gui, panel))
	tr, pr := testutil.rect_of(&r.gui, trigger), testutil.rect_of(&r.gui, panel)
	testing.expect(t, testutil.near(pr.x, tr.x) && testutil.near(pr.y, tr.y + tr.h), "the panel sits under its trigger")
	testing.expect_value(t, pr.w, f32(200))
	testing.expect_value(t, bf.focused(&r.gui), panel)
	testing.expect_value(t, testutil.shown(&r.gui, "Details"), 1)

	testutil.click(&r.gui, panel) // A press inside the panel is not a press outside.
	testing.expect(t, r.open)

	testutil.key(&r.gui, .Escape)
	testing.expect(t, !r.open, "Escape closes it")
	testing.expect_value(t, bf.focused(&r.gui), trigger)
	pop_build(&r)
	testing.expect(t, !testutil.has(&r.gui, panel))

	nav_press(t, &r.gui, trigger)
	pop_build(&r)
	testing.expect(t, testutil.has(&r.gui, panel))
	testutil.click_at(&r.gui, 5, 5)
	testing.expect(t, !r.open, "a press outside closes it")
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

@(private = "file") Notice_Rig :: struct {
	gui: bf.UI,
	nc:  Notification_Center,
}

@(private = "file") notice_build :: proc(r: ^Notice_Rig) {
	page := test_page(&r.gui)
	notification_center(page, core.dark_theme(), 50, &r.nc)
	bf.finish(&r.gui)
}

@(test)
notification_center_read_dismiss_and_clear :: proc(t: ^testing.T) {
	r := Notice_Rig{gui = testutil.test_ui(t), nc = notification_center_new()}
	defer bf.destroy(&r.gui)
	defer notification_center_destroy(&r.nc)
	notification_add(&r.nc, 1, "Saved", .Success)
	notification_add(&r.nc, 2, "Disk full", .Danger)
	notification_add(&r.nc, 3, "Syncing", .Info)

	notice_build(&r)
	testing.expect_value(t, testutil.shown(&r.gui, "Saved"), 1)
	nav_press(t, &r.gui, bf.sub(50, Nav_Part.Read, 1))
	notice_build(&r)
	testing.expect(t, r.nc.items[0].read)
	testing.expect(t, !testutil.has(&r.gui, bf.sub(50, Nav_Part.Read, 1)), "a read notice has no Read button")

	nav_press(t, &r.gui, bf.sub(50, Nav_Part.Dismiss, 2))
	notice_build(&r)
	testing.expect_value(t, len(r.nc.items), 2)
	testing.expect_value(t, testutil.shown(&r.gui, "Disk full"), 0)
	testing.expect_value(t, testutil.shown(&r.gui, "Syncing"), 1)

	nav_press(t, &r.gui, bf.sub(50, Nav_Part.Clear))
	notice_build(&r)
	testing.expect_value(t, len(r.nc.items), 0)
	testing.expect_value(t, testutil.shown(&r.gui, "No notifications"), 1)
}

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return overlays.layers(bf.begin(gui, w, h))
}
