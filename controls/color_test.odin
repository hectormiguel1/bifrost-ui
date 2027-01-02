#+test
#+build !js
package controls

import bf "shared:bifrost"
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
	}{
		{0, 1, 1, {1, 0, 0, 1}}, {1.0 / 3, 1, 1, {0, 1, 0, 1}}, {2.0 / 3, 1, 1, {0, 0, 1, 1}},
		{0, 0, 1, {1, 1, 1, 1}}, {0, 0, 0, {0, 0, 0, 1}},
	}) {
		r, g, b := hsv_to_rgb(c.h, c.s, c.v)
		testing.expectf(t, same({r, g, b, 1}, c.rgb), "hsv %v %v %v: got %v %v %v", c.h, c.s, c.v, r, g, b)
		h, s, v := rgb_to_hsv(c.rgb)
		testing.expectf(t, abs(h - c.h) < 1e-6 && abs(s - c.s) < 1e-6 && abs(v - c.v) < 1e-6, "rgb %v", c.rgb)
	}
}

@(private = "file")
drag_to :: proc(gui: ^bf.UI, x0, x1, y, up_y: f32) {
	testutil.point(gui, .Move, x0, y)
	testutil.point(gui, .Down, x0, y)
	if x1 != x0 do testutil.point(gui, .Move, x1, y)
	if up_y >= 0 {
		testutil.point(gui, .Move, x1, up_y)
		testutil.point(gui, .Up, x1, up_y)
	}
}

@(test)
color_picker_drags_the_plane_and_keeps_the_hue :: proc(t: ^testing.T) {
	r := Color_Rig{gui = testutil.test_ui(t), color = {0, 1, 0, 0.5}}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	color_build(&r)
	testing.expect(t, !testutil.has(gui, bf.sub(1, core.Part.Alpha)) && r.color.a == 1, "no alpha is opaque")

	drag_to(gui, 110, 110, 70, -1)
	testing.expect(t, same(r.color, {0.25, 0.5, 0.25, 1}))
	testing.expect(t, r.n == 1 && r.phases[0] == .Preview && r.last == r.color)
	color_build(&r)
	testutil.point(gui, .Move, 0, 140)
	testutil.point(gui, .Move, -20, 300)
	testutil.point(gui, .Up, -20, 300)
	testing.expect_value(t, r.color, bf.Color{0, 0, 0, 1})
	testing.expect_value(t, r.phases[r.n - 1], core.Phase.Commit)
	r.color, r.n = {0, 0, 1, 1}, 0
	color_build(&r)
	drag_to(gui, 55, 55, 35, -1)
	testing.expect(t, same(r.color, {0.5625, 0.5625, 0.75, 1}))
	testutil.key(gui, .Escape)
	testing.expect_value(t, r.color, bf.Color{0, 0, 1, 1})
	testing.expect_value(t, r.phases[r.n - 1], core.Phase.Cancel)
}

@(test)
color_picker_hue_alpha_and_outside_changes :: proc(t: ^testing.T) {
	r := Color_Rig{gui = testutil.test_ui(t), color = {1, 0, 0, 1}, o = {alpha = true}}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	color_build(&r)
	hue, alpha := testutil.rect_of(gui, bf.sub(1, core.Part.Hue)), testutil.rect_of(gui, bf.sub(1, core.Part.Alpha))

	// Two thirds along the hue strip is blue; the drag previews and a release outside commits.
	y := hue.y + hue.h / 2
	drag_to(gui, 110, 110, y, -1)
	testing.expect(t, same(r.color, {0, 1, 1, 1}) && r.phases[r.n - 1] == .Preview)
	testutil.point(gui, .Move, 220.0 * 2 / 3, y)
	testutil.point(gui, .Move, 220.0 * 2 / 3, 390)
	testutil.point(gui, .Up, 220.0 * 2 / 3, 390)
	testing.expect(t, same(r.color, {0, 0, 1, 1}) && r.phases[r.n - 1] == .Commit)
	color_build(&r)
	drag_to(gui, 55, 55, alpha.y + alpha.h / 2, 390)
	testing.expect(t, same(r.color, {0, 0, 1, 0.25}))

	// A color set from outside replaces what the picker kept, and bad channels are cleaned.
	nan := f32(0)
	nan /= nan
	r.color = {nan, 2, -1, 0.5}
	color_build(&r)
	testing.expect_value(t, r.color, bf.Color{0, 1, 0, 0.5})

	// A swatch shows its color and clicks when it has an id.
	q, ok := testutil.quad_of(gui.quads, testutil.rect_of(gui, 2))
	testing.expect(t, ok && q.color == bf.Color{0.25, 0.5, 0.75, 1} && testutil.rect_of(gui, 2).w == 22)
	testutil.click(gui, 2)
	testing.expect_value(t, r.hits, testutil.Hits{1, 2})
}
