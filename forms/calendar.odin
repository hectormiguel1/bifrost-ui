package forms

import bf "bifrost:."
import "core:fmt"
import "core:math"
import "../controls"
import "../core"

// A Gregorian calendar date. Invalid input dates are normalized when passed to calendar.
Date :: struct {year, month, day: int}

Calendar_Options :: struct {
	min, max: Date,
	style: bf.Style,
	on_change: proc(user: rawptr, id: u64, value: Date),
	user: rawptr,
}

@(private) Calendar_Part :: enum {Previous, Next, Day = 16}

@(private) Calendar_Nav :: struct {ctx: ^Calendar_Ctx, delta: int}
@(private) Calendar_Ctx :: struct {value: ^Date, month: Date, id: u64, o: Calendar_Options}
@(private) Calendar_Day :: struct {ctx: ^Calendar_Ctx, date: Date}

// A 24-hour wall-clock time. Invalid input values are clamped when passed to time_field.
Time :: struct {hour, minute: int}

Time_Options :: struct {
	style: bf.Style,
	on_change: proc(user: rawptr, id: u64, value: Time),
	user: rawptr,
}

@(private) Time_Part :: enum {Hour, Minute}

@(private) Time_Ctx :: struct {
	value: ^Time,
	hour, minute: f64,
	id: u64,
	o: Time_Options,
}

// Displays a month grid and stores the chosen day in value. A zero bound is unbounded.
calendar :: proc(parent: bf.Element, th: core.Theme, id: u64, value: ^Date, o := Calendar_Options{}) -> bf.Element {
	value^ = date_clamp(date_sane(value^), o.min, o.max)
	month := date_first(value^)
	ctx := bf.frame_new(parent.ui, Calendar_Ctx)
	ctx^ = {value, month, id, o}
	outer_style := core.style_merge({direction = .Column, gap = th.space.sm, padding = bf.xy(th.space.md, th.space.md), bg = th.colors.surface, radius = th.radii.medium, fg = th.colors.text, font_size = th.font.body}, o.style)
	outer := core.widget_box(parent, id, outer_style)
	header := bf.div(outer, {direction = .Row, align = .Center, gap = th.space.sm})
	prev := controls.button_style(th, .Ghost)
	prev.width, prev.min_width, prev.height, prev.padding = core.control_height(th), core.control_height(th), core.control_height(th), {}
	prev_nav := bf.frame_new(parent.ui, Calendar_Nav)
	prev_nav^ = {ctx, -1}
	prev.disabled, prev.user, prev.on_click = !calendar_can_month(month, -1, o.min, o.max), prev_nav, calendar_nav
	controls.button_from(header, bf.sub(id, Calendar_Part.Previous), "", prev, .Left)
	label := bf.frame_string(parent.ui, fmt.tprintf("%s %d", month_name(month.month), month.year))
	bf.label(header, label, {grow = 1, text_align = .Center, bold = true})
	next := prev
	next_nav := bf.frame_new(parent.ui, Calendar_Nav)
	next_nav^ = {ctx, 1}
	next.disabled, next.user, next.on_click = !calendar_can_month(month, 1, o.min, o.max), next_nav, calendar_nav
	controls.button_from(header, bf.sub(id, Calendar_Part.Next), "", next, .Right)
	week := bf.div(outer, {direction = .Row, gap = th.space.xs})
	for name in ([7]string{"Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"}) {
		bf.label(week, name, {width = core.control_height(th), height = core.control_height(th), text_align = .Center, fg = th.colors.muted, font_size = th.font.caption})
	}
	first_offset := weekday(month)
	first_cell := 1 - first_offset
	for row in 0..<6 {
		line := bf.div(outer, {direction = .Row, gap = th.space.xs})
		for col in 0..<7 {
			n := first_cell + row * 7 + col
			d := shift_date(month, n - 1)
			in_month := d.month == month.month
			enabled := in_month && date_in_bounds(d, o.min, o.max)
			s := controls.button_style(th, .Tonal if d == value^ else .Ghost)
			s.width, s.min_width, s.height, s.padding = core.control_height(th), core.control_height(th), core.control_height(th), {}
			day_ctx := bf.frame_new(parent.ui, Calendar_Day)
			day_ctx^ = {ctx, d}
			s.disabled, s.user, s.on_click = !enabled, day_ctx, calendar_choose
			if !in_month do s.fg = th.colors.muted
			controls.button_from(line, bf.sub(id, Calendar_Part.Day, u64(row * 7 + col)), bf.frame_string(parent.ui, fmt.tprintf("%d", d.day)), s)
		}
	}
	return outer
}

@(private) date_sane :: proc(d: Date) -> Date {
	y, m := d.year, d.month
	if y < 1 do y = 1
	if m < 1 do m = 1
	if m > 12 do m = 12
	return {y, m, clamp(d.day, 1, days_in_month(y, m))}
}

@(private) date_first :: proc(d: Date) -> Date { return {d.year, d.month, 1} }

@(private) days_in_month :: proc(y, m: int) -> int {
	if m == 2 do return 28 + int(is_leap_year(y))
	return 30 if m == 4 || m == 6 || m == 9 || m == 11 else 31
}

@(private) is_leap_year :: proc(y: int) -> bool { return y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) }

@(private) weekday :: proc(d: Date) -> int {
	// Gregorian calendar, Sunday = 0. Sakamoto's month offsets.
	y := d.year
	if d.month < 3 do y -= 1
	t := [12]int{0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4}
	return (y + y/4 - y/100 + y/400 + t[d.month-1] + d.day) % 7
}

@(private) shift_date :: proc(d: Date, delta: int) -> Date {
	y, m, day := d.year, d.month, d.day + delta
	for day < 1 { m -= 1; if m < 1 { m, y = 12, y - 1 }; day += days_in_month(y, m) }
	for day > days_in_month(y, m) { day -= days_in_month(y, m); m += 1; if m > 12 { m, y = 1, y + 1 } }
	return {y, m, day}
}

@(private) date_before :: proc(a, b: Date) -> bool { return a.year < b.year || (a.year == b.year && (a.month < b.month || (a.month == b.month && a.day < b.day))) }

@(private) date_in_bounds :: proc(d, lo, hi: Date) -> bool {
	return (lo == {} || !date_before(d, date_sane(lo))) && (hi == {} || !date_before(date_sane(hi), d))
}

@(private) date_clamp :: proc(d, lo, hi: Date) -> Date {
	if lo != {} && date_before(d, date_sane(lo)) do return date_sane(lo)
	if hi != {} && date_before(date_sane(hi), d) do return date_sane(hi)
	return d
}

// A 24-hour HH:MM input composed from two number steppers backed by the caller's value.
time_field :: proc(parent: bf.Element, th: core.Theme, id: u64, value: ^Time, o := Time_Options{}) -> bf.Element {
	value^ = time_sane(value^)
	ctx := bf.frame_new(parent.ui, Time_Ctx)
	ctx^ = {value, f64(value.hour), f64(value.minute), id, o}
	outer_style := core.style_merge({direction = .Row, align = .Center, gap = th.space.xs, fg = th.colors.text, font_size = th.font.body}, o.style)
	outer := core.widget_box(parent, id, outer_style)
	step_style := bf.Style{width = 96, disabled = outer_style.disabled}
	controls.number_stepper(outer, th, bf.sub(id, Time_Part.Hour), &ctx.hour, {
		min = 0, max = 23, step = 1, precision = 0,
		on = time_changed, user = ctx, style = step_style,
	})
	bf.label(outer, ":", {fg = th.colors.muted, bold = true})
	controls.number_stepper(outer, th, bf.sub(id, Time_Part.Minute), &ctx.minute, {
		min = 0, max = 59, step = 1, precision = 0,
		on = time_changed, user = ctx, style = step_style,
	})
	return outer
}

@(private) time_sane :: proc(t: Time) -> Time {
	return {clamp(t.hour, 0, 23), clamp(t.minute, 0, 59)}
}

@(private) time_changed :: proc(user: rawptr, _: u64) {
	c := cast(^Time_Ctx)user
	next := time_sane({int(math.round(c.hour)), int(math.round(c.minute))})
	c.hour, c.minute = f64(next.hour), f64(next.minute)
	if next == c.value^ do return
	c.value^ = next
	if c.o.on_change != nil do c.o.on_change(c.o.user, c.id, next)
}

@(private) step_month :: proc(month: Date, delta: int) -> (Date, bool) {
	d := date_first(month)
	if delta < 0 {
		d.month -= 1
		if d.month < 1 {
			if d.year <= 1 do return {}, false
			d.month, d.year = 12, d.year - 1
		}
	} else if delta > 0 {
		d.month += 1
		if d.month > 12 do d.month, d.year = 1, d.year + 1
	}
	return d, true
}

@(private) calendar_can_month :: proc(month: Date, delta: int, lo, hi: Date) -> bool {
	target, ok := step_month(month, delta)
	if !ok do return false
	last := Date{target.year, target.month, days_in_month(target.year, target.month)}
	return (lo == {} || !date_before(last, date_sane(lo))) && (hi == {} || !date_before(date_sane(hi), target))
}

@(private) month_name :: proc(m: int) -> string {
	names := [12]string{"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
	return names[m-1]
}

@(private) calendar_nav :: proc(user: rawptr, _: u64) {
	n := cast(^Calendar_Nav)user
	calendar_move(n.ctx, n.delta)
}

@(private) calendar_move :: proc(c: ^Calendar_Ctx, delta: int) {
	if !calendar_can_month(c.month, delta, c.o.min, c.o.max) do return
	target, ok := step_month(c.month, delta)
	if !ok do return
	next := date_clamp(target, c.o.min, c.o.max)
	if next == c.value^ do return
	c.value^ = next
	c.month = date_first(next)
	if c.o.on_change != nil do c.o.on_change(c.o.user, c.id, next)
}

@(private) calendar_choose :: proc(user: rawptr, _: u64) {
	d := cast(^Calendar_Day)user
	if d.date == d.ctx.value^ do return
	d.ctx.value^ = d.date
	d.ctx.month = date_first(d.date)
	if d.ctx.o.on_change != nil do d.ctx.o.on_change(d.ctx.o.user, d.ctx.id, d.date)
}
