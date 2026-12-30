#+build !js
package forms

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

@(private = "file") Calendar_Test_State :: struct {
	value: Date,
	hits:  testutil.Hits,
}
@(private = "file") Time_Test_State :: struct {
	value, last: Time,
	hits:        testutil.Hits,
}
@(private = "file") Typed_Step :: struct {
	text: string,
	want: Time,
	n:    int,
}

@(private = "file") calendar_test_build :: proc(gui: ^bf.UI, s: ^Calendar_Test_State, o := Calendar_Options{}) {
	calendar(bf.begin(gui, 640, 480), core.dark_theme(), 10, &s.value, o)
	bf.finish(gui)
}

@(private = "file") calendar_test_on_change :: proc(user: rawptr, id: u64, value: Date) {
	s := cast(^Calendar_Test_State)user
	s.hits = {s.hits.n + 1, id}
	s.value = value
}

@(private = "file") time_test_build :: proc(gui: ^bf.UI, s: ^Time_Test_State, o := Time_Options{}) {
	time_field(bf.begin(gui, 640, 480), core.dark_theme(), 20, &s.value, o)
	bf.finish(gui)
}

@(private = "file") time_test_on_change :: proc(user: rawptr, id: u64, value: Time) {
	s := cast(^Time_Test_State)user
	s.hits = {s.hits.n + 1, id}
	s.last = value
}

@(private = "file") time_type :: proc(gui: ^bf.UI, text: string) {
	testutil.key(gui, .A, ctrl = true)
	testutil.type(gui, text)
	testutil.key(gui, .Enter)
}

@(private = "file") expect_cal :: proc(t: ^testing.T, s: Calendar_Test_State, d: Date, hits: testutil.Hits) {
	testing.expect_value(t, s.value, d)
	testing.expect_value(t, s.hits, hits)
}

@(test)
calendar_normalizes_leap_dates_and_bounds :: proc(t: ^testing.T) {
	for c in ([]struct{in_d, want: Date}{{ {2024, 2, 31}, {2024, 2, 29}}, {{1900, 2, 29}, {1900, 2, 28}},
		{{2000, 2, 29}, {2000, 2, 29}}}) {
		testing.expect_value(t, date_sane(c.in_d), c.want)
	}
	for c in ([]struct {
		in_d: Date,
		delta: int,
		want: Date,
	}{
		{{2024, 3, 1}, -1, {2024, 2, 29}}, {{2024, 12, 31}, 1, {2025, 1, 1}},
	}) {
		testing.expect_value(t, shift_date(c.in_d, c.delta), c.want)
	}
	testing.expect_value(t, date_clamp({2024, 1, 2}, {2024, 1, 5}, {2024, 1, 20}), Date{2024, 1, 5})
	testing.expect_value(t, weekday({2024, 2, 1}), 4)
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
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 32))
	expect_cal(t, s, {2024, 2, 29}, {1, 10})
	calendar_test_build(&gui, &s, o)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 32))
	testing.expect_value(t, s.hits, testutil.Hits{1, 10})
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	expect_cal(t, s, {2024, 3, 1}, {2, 10})
	calendar_test_build(&gui, &s, o)
	testing.expect(t, testutil.shown(&gui, "March 2024") == 1)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Previous))
	expect_cal(t, s, {2024, 2, 1}, {3, 10})
}

@(test)
calendar_min_max_disable_days_and_navigation :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	s := Calendar_Test_State{value = {2024, 2, 20}}
	o := Calendar_Options{min = {2024, 2, 15}, max = {2024, 3, 5}, on_change = calendar_test_on_change, user = &s}
	calendar_test_build(&gui, &s, o)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 17))
	expect_cal(t, s, {2024, 2, 20}, {0, 0})
	ctx := Calendar_Ctx{value = &s.value, month = date_first(s.value), id = 10, o = o}
	calendar_move(&ctx, -1)
	expect_cal(t, s, {2024, 2, 20}, {0, 0})
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	expect_cal(t, s, {2024, 3, 1}, {1, 10})
	calendar_test_build(&gui, &s, o)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Day, 10))
	testing.expect_value(t, s.value, Date{2024, 3, 1})
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	expect_cal(t, s, {2024, 3, 1}, {1, 10})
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
	expect_cal(t, s, {1, 1, 15}, {0, 0})
	ctx := Calendar_Ctx{value = &s.value, month = date_first(s.value), id = 10, o = o}
	calendar_move(&ctx, -1)
	expect_cal(t, s, {1, 1, 15}, {0, 0})
	testutil.click(&gui, bf.sub(10, Calendar_Part.Next))
	expect_cal(t, s, {1, 2, 1}, {1, 10})
	calendar_test_build(&gui, &s, o)
	testutil.click(&gui, bf.sub(10, Calendar_Part.Previous))
	expect_cal(t, s, {1, 1, 1}, {2, 10})
}

@(test)
time_field_input_steps_clamps_and_callbacks :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	s := Time_Test_State{value = {25, -3}}
	o := Time_Options{on_change = time_test_on_change, user = &s}
	hour_id, min_id := bf.sub(20, Time_Part.Hour), bf.sub(20, Time_Part.Minute)
	hour_less, hour_more := bf.sub(hour_id, core.Part.Less), bf.sub(hour_id, core.Part.More)
	min_less, min_more := bf.sub(min_id, core.Part.Less), bf.sub(min_id, core.Part.More)
	time_test_build(&gui, &s, o)
	testing.expect_value(t, s.value, Time{23, 0})
	testutil.click(&gui, hour_more)
	testutil.click(&gui, min_less)
	testing.expect_value(t, s.value, Time{23, 0})
	testing.expect_value(t, s.hits, testutil.Hits{0, 0})
	testutil.click(&gui, hour_less)
	testing.expect_value(t, s.value, Time{22, 0})
	testing.expect_value(t, s.last, Time{22, 0})
	testing.expect_value(t, s.hits, testutil.Hits{1, 20})
	testutil.click(&gui, min_id)
	for c in ([]Typed_Step{{"45", {22, 45}, 2}, {"abc", {22, 45}, 2}, {"99", {22, 59}, 3},
		{"99", {22, 59}, 3}, {"-5", {22, 0}, 4}}) {
		time_type(&gui, c.text)
		testing.expect_value(t, s.value, c.want)
		testing.expect_value(t, s.hits, testutil.Hits{c.n, 20})
	}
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
	for c in ([]Typed_Step{{"14.7", {15, 1}, 9}, {"15.2", {15, 1}, 9}}) {
		time_type(&gui, c.text)
		testing.expect_value(t, s.value, c.want)
		testing.expect_value(t, s.hits, testutil.Hits{c.n, 20})
	}
	bf.focus(&gui, 0)
	s.value = {6, 30}
	time_test_build(&gui, &s, o)
	testing.expect_value(t, edit.value(&bf.kept(&gui, hour_id, controls.Number).text), "6")
	testing.expect_value(t, edit.value(&bf.kept(&gui, min_id, controls.Number).text), "30")
	hits_before, disabled_o := s.hits.n, o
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
