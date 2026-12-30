#+build !js
package controls

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
Color_Rig :: struct {
	gui:    bf.UI,
	color:  bf.Color,
	o:      Picker,
	phases: [32]core.Phase,
	n:      int,
	last:   bf.Color,
	hits:   testutil.Hits,
}

// The picker at the top left, 220 wide: the plane is 220 by 140, so x / 220 is the saturation
// and 1 - y / 140 the value.
@(private = "file")
color_build :: proc(r: ^Color_Rig) {
	th := core.dark_theme()
	o := r.o
	o.user = r
	o.on = proc(user: rawptr, phase: core.Phase, color: bf.Color) {
		r := cast(^Color_Rig)user
		r.phases[r.n] = phase
		r.n += 1
		r.last = color
	}
	page := test_page(&r.gui, 400, 400)
	color_picker(bf.div(page, {direction = .Row}), th, 1, &r.color, o)
	row := bf.div(page, {direction = .Row})
	color_swatch(row, th, 2, {0.25, 0.5, 0.75, 1}, {on_click = testutil.hit, user = &r.hits})
	color_swatch(row, th, 0, {0.75, 0.5, 0.25, 1})
	bf.finish(&r.gui)
}

@(private = "file")
same :: proc(a, b: bf.Color) -> bool {
	for i in 0 ..< 4 do if abs(a[i] - b[i]) > 0.005 do return false
	return true
}

@(test)
hsv_and_rgb_convert_both_ways :: proc(t: ^testing.T) {
	for c in ([]struct {
		h, s, v: f64,
		rgb: bf.Color,
	} {
		{0, 1, 1, {1, 0, 0, 1}},
		{1.0 / 3, 1, 1, {0, 1, 0, 1}},
		{2.0 / 3, 1, 1, {0, 0, 1, 1}},
		{1.0 / 6, 1, 1, {1, 1, 0, 1}},
		{0.5, 1, 0.5, {0, 0.5, 0.5, 1}},
		{5.0 / 6, 0.5, 1, {1, 0.5, 1, 1}},
		{0, 0, 1, {1, 1, 1, 1}},
		{0, 0, 0.5, {0.5, 0.5, 0.5, 1}},
		{0, 0, 0, {0, 0, 0, 1}},
	}) {
		r, g, b := hsv_to_rgb(c.h, c.s, c.v)
		testing.expectf(t, same({r, g, b, 1}, c.rgb), "hsv %v %v %v: got %v %v %v", c.h, c.s, c.v, r, g, b)
		h, s, v := rgb_to_hsv(c.rgb)
		testing.expectf(t,
			abs(h - c.h) < 1e-6 && abs(s - c.s) < 1e-6 && abs(v - c.v) < 1e-6,
			"rgb %v: got %v %v %v", c.rgb, h, s, v,
		)
	}
	// A hue of one full turn is red again.
	r, g, b := hsv_to_rgb(1, 1, 1)
	testing.expect(t, same({r, g, b, 1}, {1, 0, 0, 1}))
}

@(test)
color_picker_drags_the_plane_and_keeps_the_hue :: proc(t: ^testing.T) {
	r := Color_Rig{gui = testutil.test_ui(t), color = {0, 1, 0, 0.5}}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	color_build(&r)
	plane := testutil.rect_of(gui, bf.sub(1, core.Part.Plane))
	testing.expect_value(t, plane, bf.Rect{0, 0, 220, 140})
	testing.expect(t,
		!testutil.has(gui, bf.sub(1, core.Part.Alpha)) && r.color.a == 1,
		"without an alpha slider the color is opaque",
	)

	// Half saturation and half value of green, then down to black, released outside.
	testutil.point(gui, .Move, 110, 70)
	testutil.point(gui, .Down, 110, 70)
	testing.expect(t, same(r.color, {0.25, 0.5, 0.25, 1}))
	testing.expect(t, r.n == 1 && r.phases[0] == .Preview && r.last == r.color)
	color_build(&r)
	testutil.point(gui, .Move, 0, 140)
	testutil.point(gui, .Move, -20, 300)
	testutil.point(gui, .Up, -20, 300)
	testing.expect_value(t, r.color, bf.Color{0, 0, 0, 1})
	testing.expect_value(t, r.phases[r.n - 1], core.Phase.Commit)

	// Black has no hue of its own. The picker kept green.
	color_build(&r)
	testing.expect(t, abs(bf.kept(gui, bf.sub(1, core.Part.Body), Picker_State).h - 1.0 / 3) < 1e-9)
	testutil.point(gui, .Move, 219, 1)
	testutil.point(gui, .Down, 219, 1)
	testing.expect(t, r.color.g > 0.98 && r.color.r < 0.02 && r.color.b < 0.02)
	testutil.point(gui, .Up, 219, 1)
	testing.expect_value(t, r.phases[r.n - 1], core.Phase.Commit)

	// A lost drag puts the color back.
	Loss :: enum {Escape, Blur, Capture}
	for loss in Loss {
		r.color, r.n = {0, 0, 1, 1}, 0
		color_build(&r)
		testutil.point(gui, .Move, 55, 35)
		testutil.point(gui, .Down, 55, 35)
		testing.expectf(t, same(r.color, {0.5625, 0.5625, 0.75, 1}), "%v: preview %v", loss, r.color)
		switch loss {
		case .Escape: testutil.key(gui, .Escape)
		case .Blur:   bf.dispatch(gui, {kind = .Blur})
		case .Capture:
			gui.state.pressed = 0
			testutil.point(gui, .Move, 60, 40)
		}
		testing.expectf(t, r.color == bf.Color{0, 0, 1, 1} && r.phases[r.n - 1] == .Cancel, "%v: got %v", loss, r.color)
		testutil.point(gui, .Up, 300, 300)
		color_build(&r)
		testing.expectf(t, r.color == bf.Color{0, 0, 1, 1}, "%v: after rebuild", loss)
	}

	// Arrows nudge the focused plane; Shift takes bigger steps.
	r.color, r.n = {0.5, 0.25, 0.25, 1}, 0
	color_build(&r)
	testing.expect(t, bf.focus(gui, bf.sub(1, core.Part.Plane)))
	testutil.key(gui, .Left)
	color_build(&r)
	testutil.key(gui, .Up, shift = true)
	st := bf.kept(gui, bf.sub(1, core.Part.Body), Picker_State)
	testing.expect(t, abs(st.s - 0.49) < 1e-6 && abs(st.v - 0.6) < 1e-6)
	testing.expect(t, r.n == 2 && r.phases[1] == .Commit && same(r.color, {0.6, 0.306, 0.306, 1}))
}

@(test)
color_picker_hue_alpha_and_outside_changes :: proc(t: ^testing.T) {
	r := Color_Rig{gui = testutil.test_ui(t), color = {1, 0, 0, 1}, o = {alpha = true}}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	color_build(&r)
	hue, alpha := testutil.rect_of(gui, bf.sub(1, core.Part.Hue)), testutil.rect_of(gui, bf.sub(1, core.Part.Alpha))
	testing.expect(t, hue.y >= 140 && alpha.y >= hue.y + hue.h && hue.w == 220 && alpha.w == 220)

	// Two thirds along the hue strip is blue; the drag previews and a release outside commits.
	y := hue.y + hue.h / 2
	testutil.point(gui, .Move, 110, y)
	testutil.point(gui, .Down, 110, y)
	testing.expect(t, same(r.color, {0, 1, 1, 1}) && r.phases[r.n - 1] == .Preview)
	testutil.point(gui, .Move, 220.0 * 2 / 3, y)
	testutil.point(gui, .Move, 220.0 * 2 / 3, 390)
	testutil.point(gui, .Up, 220.0 * 2 / 3, 390)
	testing.expect(t, same(r.color, {0, 0, 1, 1}) && r.phases[r.n - 1] == .Commit)

	// Escape on the hue strip restores the color too.
	color_build(&r)
	before := r.color
	testutil.point(gui, .Move, 20, y)
	testutil.point(gui, .Down, 20, y)
	testing.expect(t, !same(r.color, before))
	testutil.key(gui, .Escape)
	testing.expect(t, same(r.color, before) && r.phases[r.n - 1] == .Cancel)
	testutil.point(gui, .Up, 20, 390)

	// Alpha moves on its own strip.
	color_build(&r)
	y = alpha.y + alpha.h / 2
	testutil.point(gui, .Move, 55, y)
	testutil.point(gui, .Down, 55, y)
	testutil.point(gui, .Up, 55, 390)
	testing.expect(t, same(r.color, {0, 0, 1, 0.25}))

	// A color set from outside replaces what the picker kept, and bad channels are cleaned.
	nan := f32(0)
	nan /= nan
	r.color = {nan, 2, -1, 0.5}
	color_build(&r)
	testing.expect_value(t, r.color, bf.Color{0, 1, 0, 0.5})
	st := bf.kept(gui, bf.sub(1, core.Part.Body), Picker_State)
	testing.expect(t, abs(st.h - 1.0 / 3) < 1e-9 && st.s == 1 && st.v == 1 && st.a == 0.5)

	// A swatch shows its color. With an id it clicks; without one it is not a target.
	q, ok := testutil.quad_of(gui.quads, testutil.rect_of(gui, 2))
	testing.expect(t, ok && q.color == bf.Color{0.25, 0.5, 0.75, 1} && testutil.rect_of(gui, 2).w == 22)
	testutil.click(gui, 2)
	testing.expect_value(t, r.hits, testutil.Hits{1, 2})
	bare := testutil.rect_of(gui, 2)
	testutil.click_at(gui, bare.x + bare.w + 10, bare.y + 10)
	testing.expect_value(t, r.hits.n, 1)
	testing.expect_value(t, bf.hovered(gui), u64(0))
}
