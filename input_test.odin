#+build !js
package ui

import bf "bifrost:."
import "bifrost:edit"
import "core:math"
import "core:strconv"
import "core:testing"
import "controls"
import "core"

@(test)
text_field_types_clears_and_marks_validation :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	e, q: edit.Edit
	defer edit.destroy(&e)
	defer edit.destroy(&q)
	build :: proc(gui: ^bf.UI, th: Theme, e, q: ^edit.Edit) -> Field_Parts {
		page := test_page(gui)
		parts := text_field(page, th, 1, e, {
			label = "Name", placeholder = "Type a name", hint = "Required", tone = .Danger, clear = true,
			style = {width = 240, radius = 9, bg = bf.rgb(0x101010), mono = true},
		})
		search_bar(page, th, 2, q, style = {width = 240})
		bf.finish(gui)
		return parts
	}
	parts := build(&gui, th, &e, &q)
	box, ok := quad_of(gui.quads, bf.bounds(parts.box))
	testing.expect(t, ok && box.border_color == th.colors.danger && box.radius == 9 && box.color == bf.rgb(0x101010))
	testing.expect_value(t, bf.bounds(parts.box).w, f32(240))
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Clear)), "no clear button while empty")
	// The placeholder lies under the field, not beside it.
	testing.expect_value(t, bf.bounds(parts.field).x, bf.bounds(parts.prefix).x)

	click(&gui, 1)
	type(&gui, "abc")
	testing.expect_value(t, edit.value(&e), "abc")
	build(&gui, th, &e, &q)
	click(&gui, bf.sub(1, core.Part.Clear))
	testing.expect_value(t, edit.value(&e), "")
	testing.expect_value(t, bf.focused(&gui), u64(1))

	click(&gui, 2)
	type(&gui, "find")
	testing.expect_value(t, edit.value(&q), "find")
	build(&gui, th, &e, &q)
	click(&gui, bf.sub(2, core.Part.Clear))
	testing.expect_value(t, edit.value(&q), "")
}

@(test)
number_stepper_clamps_steps_and_rejects_bad_numbers :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	State :: struct {
		v:    f64,
		vec:  [3]f64,
		hits: Hits,
	}
	build :: proc(gui: ^bf.UI, s: ^State) {
		th := dark_theme()
		page := test_page(gui)
		number_stepper(page, th, 1, &s.v, {min = 0, max = 10, step = 2, on = hit, user = &s.hits, style = {width = 160}})
		vec_row(page, th, 2, "Position", s.vec[:], {precision = 2, step = 0.5})
		bf.finish(gui)
	}
	s := State{v = 5}
	build(&gui, &s)
	more, less := bf.sub(1, core.Part.More), bf.sub(1, core.Part.Less)
	for want in ([]f64{7, 9, 10, 10}) {
		click(&gui, more)
		testing.expect_value(t, s.v, want)
		build(&gui, &s)
	}
	testing.expect_value(t, s.hits, Hits{3, 1})
	click(&gui, less)
	testing.expect_value(t, s.v, 8)

	click(&gui, 1)
	key(&gui, .Up)
	testing.expect_value(t, s.v, 10)
	key(&gui, .Down)
	key(&gui, .Down)
	testing.expect_value(t, s.v, 6)
	for c in ([]struct {text: string, want: f64}{{"3", 3}, {"abc", 3}, {"99", 10}, {"-4", 0}, {"nan", 0}, {"inf", 0}}) {
		key(&gui, .A, ctrl = true)
		type(&gui, c.text)
		key(&gui, .Enter)
		testing.expectf(t, s.v == c.want, "typed %q: want %v got %v", c.text, c.want, s.v)
	}
	// Typed text also lands when the field loses the focus.
	key(&gui, .A, ctrl = true)
	type(&gui, "4")
	click(&gui, more)
	testing.expect_value(t, s.v, 6)

	// A value that is not a number never shows.
	s.v = math.nan_f64()
	build(&gui, &s)
	testing.expect_value(t, s.v, 0)
	s.v = math.inf_f64(1)
	build(&gui, &s)
	testing.expect_value(t, s.v, 0)

	y := bf.sub(bf.sub(2, core.Part.Item, 1), core.Part.Less)
	testing.expect(t, !has(&gui, y), "vec fields have no buttons")
	click(&gui, bf.sub(2, core.Part.Item, 1))
	key(&gui, .A, ctrl = true)
	type(&gui, "2.5")
	key(&gui, .Enter)
	key(&gui, .Up)
	testing.expect_value(t, s.vec, [3]f64{0, 3, 0})
}

@(test)
checkbox_radio_switch_and_rows :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	State :: struct {
		check, sw: bool,
		pick:      int,
		name:      edit.Edit,
		path:      edit.Edit,
		hits:      Hits,
		slot:      bf.Element,
	}
	build :: proc(gui: ^bf.UI, s: ^State) {
		th := dark_theme()
		page := test_page(gui)
		checkbox(page, th, 1, "Check", &s.check, {on_click = hit, user = &s.hits})
		radio(page, th, 2, "One", &s.pick, 0)
		radio(page, th, 3, "Two", &s.pick, 1)
		toggle_switch(page, th, 4, "Switch", &s.sw)
		checkbox(page, th, 5, "Off", &s.check, {disabled = true})
		prop_row(page, th, "Name", "", {id = 6, editor = &s.name, dirty = true})
		s.slot = prop_row(page, th, "Kind", "mesh", {tone = .Success})
		path_row(page, th, 7, &s.path, hit, &s.hits, {label = "Output"})
		bf.finish(gui)
	}
	s: State
	defer edit.destroy(&s.name)
	defer edit.destroy(&s.path)
	build(&gui, &s)
	th := dark_theme()
	testing.expect_value(t, count_color(gui.quads, th.colors.warning), 1) // the dirty dot
	testing.expect(t, bf.bounds(s.slot).w > 0)
	click(&gui, 1)
	click(&gui, 3)
	click(&gui, 4)
	click(&gui, 5)
	testing.expect(t, s.check && s.sw)
	testing.expect_value(t, s.pick, 1)
	testing.expect_value(t, s.hits, Hits{1, 1})
	click(&gui, 6)
	type(&gui, "hero")
	testing.expect_value(t, edit.value(&s.name), "hero")
	click(&gui, 7)
	type(&gui, "/tmp/out")
	click(&gui, bf.sub(7, core.Part.Browse))
	testing.expect_value(t, edit.value(&s.path), "/tmp/out")
	testing.expect_value(t, s.hits, Hits{2, bf.sub(7, core.Part.Browse)})
}

@(test)
text_area_splits_joins_and_moves_between_lines :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer {
		for &l in lines do edit.destroy(&l)
		delete(lines)
	}
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		text_area(test_page(gui), dark_theme(), 1, lines, {height = 120})
		bf.finish(gui)
	}
	line :: proc(i: u64) -> u64 {return bf.sub(1, core.Part.Row, i)}
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 1)
	click(&gui, line(0))
	type(&gui, "ab")
	key(&gui, .Left)
	key(&gui, .Enter)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 2)
	testing.expect_value(t, edit.value(&lines[0]), "a")
	testing.expect_value(t, edit.value(&lines[1]), "b")
	testing.expect_value(t, bf.focused(&gui), line(1))
	type(&gui, "x")
	testing.expect_value(t, edit.value(&lines[1]), "xb")
	key(&gui, .Up)
	testing.expect_value(t, bf.focused(&gui), line(0))
	key(&gui, .Down)
	key(&gui, .Home)
	key(&gui, .Backspace)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 1)
	testing.expect_value(t, edit.value(&lines[0]), "axb")
	testing.expect_value(t, bf.focused(&gui), line(0))
}

// A value too long for the old 64-byte text reads back exactly, so a blur or Enter cannot change it.
@(test)
number_stepper_keeps_a_large_value_whole :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	v: f64 = 1e70
	number_stepper(test_page(&gui), dark_theme(), 1, &v, {precision = 0})
	bf.finish(&gui)
	n := bf.kept(&gui, 1, controls.Number)
	back, ok := strconv.parse_f64(edit.value(&n.text))
	testing.expect(t, ok && back == 1e70, "the shown text parses back to the value")
	testing.expect_value(t, v, 1e70)
}

// One-sided infinite bounds clamp. NaN, inverted bounds and same-sign infinities do not, so the value keeps its finite number.
@(test)
number_sane_ignores_bad_bounds :: proc(t: ^testing.T) {
	testing.expect_value(t, controls.number_sane({min = 5, max = 1}, 3, 0), 3)
	testing.expect_value(t, controls.number_sane({min = math.nan_f64(), max = 10}, 3, 0), 3)
	testing.expect_value(t, controls.number_sane({min = 0, max = math.inf_f64(1)}, 3, 0), 3)
	testing.expect_value(t, controls.number_sane({min = 0, max = math.inf_f64(1)}, -3, 0), 0)
	testing.expect_value(t, controls.number_sane({min = math.inf_f64(-1), max = 10}, 20, 0), 10)
	testing.expect_value(t, controls.number_sane({min = math.inf_f64(1), max = math.inf_f64(1)}, 3, 0), 3)
	testing.expect_value(t, controls.number_sane({min = math.inf_f64(-1), max = math.inf_f64(-1)}, 3, 0), 3)
	testing.expect_value(t, controls.number_sane({min = 0, max = 0}, 3, 0), 3)
	testing.expect_value(t, controls.number_sane({min = 2, max = 8}, 20, 0), 8)
	testing.expect_value(t, controls.number_sane({min = 0, max = 10}, math.nan_f64(), 4), 4)
}

// A vector past X, Y, Z and W keeps the caller's tag instead of the fourth one's.
@(test)
vec_row_tags_only_the_first_four_components :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	v := [5]f64{1, 2, 3, 4, 5}
	vec_row(test_page(&gui), dark_theme(), 1, "Vector", v[:])
	bf.finish(&gui)
	testing.expect_value(t, shown(&gui, "W"), 1)
	testing.expect_value(t, shown(&gui, "X"), 1)
}
