#+build !js
package forms

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

@(private = "file")
Calendar_Test_State :: struct {value: Date, hits: testutil.Hits}

@(private = "file")
calendar_test_build :: proc(gui: ^bf.UI, s: ^Calendar_Test_State, o := Calendar_Options{}) {
	page := calendar_test_page(gui)
	calendar(page, core.dark_theme(), 10, &s.value, o)
	bf.finish(gui)
}

@(private = "file")
calendar_test_on_change :: proc(user: rawptr, id: u64, value: Date) {
	state := cast(^Calendar_Test_State)user
	state.hits.n += 1
	state.hits.id = id
	state.value = value
}

@(private = "file")
Time_Test_State :: struct {value: Time, hits: testutil.Hits, last: Time}

@(private = "file")
time_test_build :: proc(gui: ^bf.UI, s: ^Time_Test_State, o := Time_Options{}) {
	page := calendar_test_page(gui)
	time_field(page, core.dark_theme(), 20, &s.value, o)
	bf.finish(gui)
}

@(private = "file")
time_test_on_change :: proc(user: rawptr, id: u64, value: Time) {
	state := cast(^Time_Test_State)user
	state.hits.n += 1
	state.hits.id = id
	state.last = value
}

@(test)
calendar_normalizes_leap_dates_and_bounds :: proc(t: ^testing.T) {
	testing.expect_value(t, date_sane({2024, 2, 31}), Date{2024, 2, 29})
	testing.expect_value(t, date_sane({1900, 2, 29}), Date{1900, 2, 28})
	testing.expect_value(t, date_sane({2000, 2, 29}), Date{2000, 2, 29})
	testing.expect_value(t, shift_date({2024, 3, 1}, -1), Date{2024, 2, 29})
	testing.expect_value(t, shift_date({2024, 12, 31}, 1), Date{2025, 1, 1})
	testing.expect_value(t, date_clamp({2024, 1, 2}, {2024, 1, 5}, {2024, 1, 20}), Date{2024, 1, 5})
	testing.expect_value(t, weekday({2024, 2, 1}), 4) // Thursday
	prev, ok := step_month({1, 1, 15}, -1)
	testing.expect(t, !ok && prev == Date{})
	testing.expect(t, !calendar_can_month({1, 1, 1}, -1, {}, {}))
	testing.expect(t, calendar_can_month({1, 2, 1}, -1, {}, {}))
	next, next_ok := step_month({2024, 12, 15}, 1)
	testing.expect(t, next_ok && next == Date{2025, 1, 1})
}

@(test)
calendar_clicks_select_days_and_navigates_months :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	s := Calendar_Test_State{value = {2024, 2, 10}}
	o := Calendar_Options{on_change = calendar_test_on_change, user = &s}
	calendar_test_build(&gui, &s, o)
	// Feb 2024 starts Thursday, so slot 32 is February 29.
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 32))
	testing.expect_value(t, s.value, Date{2024, 2, 29})
	testing.expect_value(t, s.hits, testutil.Hits{1, 10})
	// Clicking the already-selected day is a no-op.
	calendar_test_build(&gui, &s, o)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 32))
	testing.expect_value(t, s.hits, testutil.Hits{1, 10})
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	testing.expect_value(t, s.value, Date{2024, 3, 1})
	testing.expect_value(t, s.hits, testutil.Hits{2, 10})
	calendar_test_build(&gui, &s, o)
	testing.expect(t, testutil.shown(&gui, "March 2024") == 1)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Previous))
	testing.expect_value(t, s.value, Date{2024, 2, 1})
	testing.expect_value(t, s.hits, testutil.Hits{3, 10})
}

@(test)
calendar_min_max_disable_days_and_navigation :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	s := Calendar_Test_State{value = {2024, 2, 20}}
	o := Calendar_Options{min = {2024, 2, 15}, max = {2024, 3, 5}, on_change = calendar_test_on_change, user = &s}
	calendar_test_build(&gui, &s, o)
	// Feb 14 is slot 17; it is disabled and cannot change the value.
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 17))
	testing.expect_value(t, s.value, Date{2024, 2, 20})
	testing.expect_value(t, s.hits, testutil.Hits{0, 0})
	// Direct no-op navigation back at min month does not shift inside the month or fire on_change.
	ctx := Calendar_Ctx{value = &s.value, month = date_first(s.value), id = 10, o = o}
	calendar_move(&ctx, -1)
	testing.expect_value(t, s.value, Date{2024, 2, 20})
	testing.expect_value(t, s.hits, testutil.Hits{0, 0})
	// Navigate forward, then the March 6 cell is disabled.
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	testing.expect_value(t, s.value, Date{2024, 3, 1})
	testing.expect_value(t, s.hits, testutil.Hits{1, 10})
	calendar_test_build(&gui, &s, o)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 10)) // Wednesday, March 6
	testing.expect_value(t, s.value, Date{2024, 3, 1})
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	testing.expect_value(t, s.value, Date{2024, 3, 1})
	testing.expect_value(t, s.hits, testutil.Hits{1, 10})
}

@(test)
calendar_stops_at_year_one_on_prev :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	s := Calendar_Test_State{value = {1, 1, 15}}
	o := Calendar_Options{on_change = calendar_test_on_change, user = &s}
	calendar_test_build(&gui, &s, o)
	testing.expect(t, testutil.shown(&gui, "January 1") == 1)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Previous))
	testing.expect_value(t, s.value, Date{1, 1, 15})
	testing.expect_value(t, s.hits, testutil.Hits{0, 0})
	// Even direct invocation never steps into year 0 or fires a callback.
	ctx := Calendar_Ctx{value = &s.value, month = date_first(s.value), id = 10, o = o}
	calendar_move(&ctx, -1)
	testing.expect_value(t, s.value, Date{1, 1, 15})
	testing.expect_value(t, s.hits, testutil.Hits{0, 0})
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	testing.expect_value(t, s.value, Date{1, 2, 1})
	testing.expect_value(t, s.hits, testutil.Hits{1, 10})
	calendar_test_build(&gui, &s, o)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Previous))
	testing.expect_value(t, s.value, Date{1, 1, 1})
	testing.expect_value(t, s.hits, testutil.Hits{2, 10})
}

@(test)
time_field_input_steps_clamps_and_callbacks :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	s := Time_Test_State{value = {25, -3}}
	o := Time_Options{on_change = time_test_on_change, user = &s}
	hour_id := bf.sub(20, Time_Part.Hour)
	min_id := bf.sub(20, Time_Part.Minute)
	hour_less, hour_more := bf.sub(hour_id, core.Part.Less), bf.sub(hour_id, core.Part.More)
	min_less, min_more := bf.sub(min_id, core.Part.Less), bf.sub(min_id, core.Part.More)

	time_test_build(&gui, &s, o)
	testing.expect_value(t, s.value, Time{23, 0})

	// Stepping beyond bounds is a no-op with no callback.
	testutil.click(&gui, hour_more)
	testing.expect_value(t, s.value, Time{23, 0})
	testing.expect_value(t, s.hits, testutil.Hits{0, 0})
	testutil.click(&gui, min_less)
	testing.expect_value(t, s.value, Time{23, 0})
	testing.expect_value(t, s.hits, testutil.Hits{0, 0})

	// Button stepping updates caller model and fires on_change with parent id.
	testutil.click(&gui, hour_less)
	testing.expect_value(t, s.value, Time{22, 0})
	testing.expect_value(t, s.last, Time{22, 0})
	testing.expect_value(t, s.hits, testutil.Hits{1, 20})

	// Direct typing into minute field, invalid text, clamping, and no-op Enter.
	testutil.click(&gui, min_id)
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "45")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{22, 45})
	testing.expect_value(t, s.hits, testutil.Hits{2, 20})
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "abc")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{22, 45})
	testing.expect_value(t, s.hits, testutil.Hits{2, 20})
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "99")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{22, 59})
	testing.expect_value(t, s.hits, testutil.Hits{3, 20})
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "99")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{22, 59})
	testing.expect_value(t, s.hits, testutil.Hits{3, 20})
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "-5")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{22, 0})
	testing.expect_value(t, s.hits, testutil.Hits{4, 20})

	// Typing commits on blur, and Arrow keys step the field.
	testutil.click(&gui, hour_id)
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "9")
	testutil.click(&gui, min_more)
	testing.expect_value(t, s.value, Time{9, 1})
	testing.expect_value(t, s.hits, testutil.Hits{6, 20})
	testutil.click(&gui, hour_id)
	testutil.key(&gui, .Up)
	testing.expect_value(t, s.value, Time{10, 1})
	testutil.key(&gui, .Down)
	testing.expect_value(t, s.value, Time{9, 1})

	// Fractional text rounds to match the displayed integer; same rounded value is a no-op.
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "14.7")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{15, 1})
	testing.expect_value(t, s.hits, testutil.Hits{9, 20})
	testutil.key(&gui, .A, ctrl = true)
	testutil.type(&gui, "15.2")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{15, 1})
	testing.expect_value(t, s.hits, testutil.Hits{9, 20})

	// Caller-owned external updates sync into unfocused steppers on rebuild.
	bf.focus(&gui, 0)
	s.value = {6, 30}
	time_test_build(&gui, &s, o)
	testing.expect_value(t, edit.value(&bf.kept(&gui, hour_id, controls.Number).text), "6")
	testing.expect_value(t, edit.value(&bf.kept(&gui, min_id, controls.Number).text), "30")

	// Disabled time_field ignores clicks and keyboard input.
	hits_before := s.hits.n
	disabled_o := o
	disabled_o.style.disabled = true
	time_test_build(&gui, &s, disabled_o)
	testutil.click(&gui, hour_more)
	testutil.click(&gui, min_more)
	testutil.click(&gui, hour_id)
	testutil.type(&gui, "12")
	testutil.key(&gui, .Enter)
	testing.expect_value(t, s.value, Time{6, 30})
	testing.expect_value(t, s.hits.n, hits_before)
}

@(private) calendar_test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return bf.begin(gui, w, h)
}
