#+build !js
package ui
import bf "bifrost:."
import "bifrost:edit"
import "bifrost:input"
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
	testing.expect(t, bf.bounds(parts.box).w == 240 && !has(&gui, bf.sub(1, core.Part.Clear)))
	testing.expect_value(t, bf.bounds(parts.field).x, bf.bounds(parts.prefix).x)
	for c in ([]struct {
		id: u64,
		typed: string,
		field: ^edit.Edit,
		clear: u64,
	}{{1, "abc", &e, bf.sub(1, core.Part.Clear)}, {2, "find", &q, bf.sub(2, core.Part.Clear)}}) {
		click(&gui, c.id)
		type(&gui, c.typed)
		testing.expect_value(t, edit.value(c.field), c.typed)
		build(&gui, th, &e, &q)
		click(&gui, c.clear)
		testing.expect(t, edit.value(c.field) == "" && bf.focused(&gui) == c.id)
		build(&gui, th, &e, &q)
	}
}

@(test)
number_stepper_clamps_steps_and_rejects_bad_numbers :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	State :: struct {
		v: f64,
		vec: [3]f64,
		hits: Hits,
	}
	build :: proc(gui: ^bf.UI, s: ^State) {
		page := test_page(gui)
		th := dark_theme()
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
	click(&gui, less)
	testing.expect(t, s.v == 8 && s.hits == Hits{4, 1})
	click(&gui, 1)
	for k in ([]input.Key{.Up, .Down, .Down}) do key(&gui, k)
	testing.expect_value(t, s.v, 6)
	for c in ([]struct {
		text: string,
		want: f64,
	}{
		{"3", 3}, {"abc", 3}, {"99", 10}, {"-4", 0}, {"nan", 0}, {"inf", 0}, {"4", 6},
	}) {
		key(&gui, .A, ctrl = true)
		type(&gui, c.text)
		if c.text == "4" do click(&gui, more)
		if c.text != "4" do key(&gui, .Enter)
		testing.expectf(t, s.v == c.want, "typed %q: want %v got %v", c.text, c.want, s.v)
	}
	for bad in ([]f64{math.nan_f64(), math.inf_f64(1)}) {
		s.v = bad
		build(&gui, &s)
		testing.expect_value(t, s.v, 0)
	}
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
		pick: int,
		name, path: edit.Edit,
		hits: Hits,
		slot: bf.Element,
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
	testing.expect(t, count_color(gui.quads, dark_theme().colors.warning) == 1 && bf.bounds(s.slot).w > 0)
	for id in ([]u64{1, 3, 4, 5}) do click(&gui, id)
	testing.expect(t, s.check && s.sw && s.pick == 1 && s.hits == Hits{1, 1})
	click(&gui, 6)
	type(&gui, "hero")
	testing.expect_value(t, edit.value(&s.name), "hero")
	click(&gui, 7)
	type(&gui, "/tmp/out")
	click(&gui, bf.sub(7, core.Part.Browse))
	testing.expect(t, edit.value(&s.path) == "/tmp/out" && s.hits == Hits{2, bf.sub(7, core.Part.Browse)})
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
	testing.expect(t, ok && back == 1e70 && v == 1e70, "the shown text parses back to the value")
}

// A vector past X, Y, Z and W keeps the caller's tag instead of the fourth one's.
@(test)
vec_row_tags_only_the_first_four_components :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	v := [5]f64{1, 2, 3, 4, 5}
	vec_row(test_page(&gui), dark_theme(), 1, "Vector", v[:])
	bf.finish(&gui)
	testing.expect(t, shown(&gui, "W") == 1 && shown(&gui, "X") == 1)
}

// One-sided infinite bounds clamp. NaN, inverted bounds and same-sign infinities do not.
@(test)
number_sane_ignores_bad_bounds :: proc(t: ^testing.T) {
	// One-sided infinite bounds clamp. NaN, inverted bounds and same-sign infinities do not.
	nan, inf := math.nan_f64(), math.inf_f64(1)
	for c in ([]struct {
		b: controls.Stepper,
		v, want: f64,
	}{
		{{min = 5, max = 1}, 3, 3}, {{min = nan, max = 10}, 3, 3}, {{min = 0, max = inf}, 3, 3},
		{{min = 0, max = inf}, -3, 0}, {{min = -inf, max = 10}, 20, 10}, {{min = inf, max = inf}, 3, 3},
		{{min = -inf, max = -inf}, 3, 3}, {{min = 0, max = 0}, 3, 3}, {{min = 2, max = 8}, 20, 8},
		{{min = 0, max = 10}, nan, 4},
	}) {
		testing.expectf(t, controls.number_sane(c.b, c.v, 4) == c.want, "%v %v", c.b, c.v)
	}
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
	click(&gui, line(0))
	type(&gui, "ab")
	key(&gui, .Left)
	key(&gui, .Enter)
	build(&gui, &lines)
	testing.expect(t, len(lines) == 2 && edit.value(&lines[0]) == "a" && edit.value(&lines[1]) == "b")
	testing.expect_value(t, bf.focused(&gui), line(1))
	type(&gui, "x")
	testing.expect_value(t, edit.value(&lines[1]), "xb")
	key(&gui, .Up)
	testing.expect_value(t, bf.focused(&gui), line(0))
	key(&gui, .Down)
	key(&gui, .Home)
	key(&gui, .Backspace)
	build(&gui, &lines)
	testing.expect(t, len(lines) == 1 && edit.value(&lines[0]) == "axb" && bf.focused(&gui) == line(0))
}
