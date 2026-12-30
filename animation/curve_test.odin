#+build !js
package ui_animation

import bf "bifrost:."
import "bifrost:input"
import "core:math"
import "core:testing"
import "../core"
import "../overlays"
import "../testutil"

@(private)
press_at :: proc(gui: ^bf.UI, x, y: f32) {
	testutil.point(gui, .Move, x, y)
	testutil.point(gui, .Down, x, y)
}

@(private)
press_move :: proc(gui: ^bf.UI, x, y, x2, y2: f32) {
	testutil.point(gui, .Move, x, y)
	testutil.point(gui, .Down, x, y)
	testutil.point(gui, .Move, x2, y2)
}

@(private)
Drag_End :: enum {Move, Release, Escape}

@(private)
finish_drag :: proc(gui: ^bf.UI, end: Drag_End, mx, my, rx, ry: f32) {
	switch end {
	case .Move:    testutil.point(gui, .Move, mx, my)
	case .Release: testutil.point(gui, .Up, rx, ry)
	case .Escape:  testutil.key(gui, .Escape)
	}
}

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return overlays.layers(bf.begin(gui, w, h))
}

@(private = "file")
Curve_Rig :: struct {
	gui:    bf.UI,
	keys:   [4]Curve_Key,
	count:  int,
	o:      Curve,
	phases: [32]core.Phase,
	n, key: int,
}

@(private = "file")
KEYS :: [4]Curve_Key{{0, 0, 0}, {5, 10, 0}, {8, 2, 0}, {10, 0, 0}}

// The plot fills the top 400 by 160 over 0..10 both ways: 40 pixels a unit across, 16 down.
@(private = "file")
curve_build :: proc(r: ^Curve_Rig) {
	o := r.o
	o.range_t, o.range_v, o.user = {0, 10}, {0, 10}, r
	o.on = proc(user: rawptr, phase: core.Phase, key: int) {
		r := cast(^Curve_Rig)user
		r.phases[r.n] = phase
		r.n += 1
		r.key = key
	}
	curve_plot(test_page(&r.gui, 400, 300), core.dark_theme(), 1, r.keys[:r.count], o)
	bf.finish(&r.gui)
}

@(test)
curve_eval_holds_ends_and_passes_through_keys :: proc(t: ^testing.T) {
	keys := [3]Curve_Key{{0, 0, 0}, {1, 10, 0}, {3, 0, 0}}
	nan := math.nan_f64()
	for c in ([]struct {t, linear, cubic: f64} {
		{-1, 0, 0}, {0, 0, 0}, {0.5, 5, 5.625}, {1, 10, 10}, {2, 5, 5.625}, {3, 0, 0}, {9, 0, 0}, {nan, 0, 0},
	}) {
		testing.expectf(t, abs(curve_eval(keys[:], c.t) - c.linear) < 1e-9, "linear at %v: %v", c.t, curve_eval(keys[:], c.t))
		testing.expectf(t, abs(curve_eval(keys[:], c.t, .Cubic) - c.cubic) < 1e-9,
			"cubic at %v: %v", c.t, curve_eval(keys[:], c.t, .Cubic))
	}
	testing.expect_value(t, curve_eval(nil, 4), 0)
	testing.expect_value(t, curve_eval(keys[1:2], 99, .Cubic), 10)
	// Two keys at one time are a step, not a division by zero.
	step := [3]Curve_Key{{0, 1, 0}, {2, 3, 0}, {2, 7, 0}}
	testing.expect(t, curve_eval(step[:], 1) == 2 && curve_eval(step[:], 2) == 7)
	interior := [4]Curve_Key{step[0], step[1], step[2], {4, 9, 0}}
	testing.expect(t, curve_eval(interior[:], 2) == 3 && curve_eval(interior[:], 2, .Cubic) == 3 &&
		curve_eval(interior[:], 3) == 8)
}

@(test)
curve_plot_drags_keys_and_lost_drags_never_write_a_shifted_key :: proc(t: ^testing.T) {
	r := Curve_Rig{gui = testutil.test_ui(t), keys = KEYS, count = 4}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	th := core.dark_theme()
	curve_build(&r)
	testing.expect_value(t, testutil.rect_of(gui, 1), bf.Rect{0, 0, 400, 160})
	testing.expect(t, testutil.count_color(gui.quads, th.colors.text) == 4 &&
		testutil.count_color(gui.quads, th.colors.warning) == 0)
	press_at(gui, 203, 4)
	testing.expect(t, r.keys == KEYS && r.n == 1 && r.key == 1)
	for c in ([]struct {
		x, y: f32,
		want: Curve_Key,
	}{
		{100, 80, {2.5, 5, 0}}, {-50, 80, {0, 5, 0}}, {390, 400, {8, 0, 0}}, {240, -30, {6, 10, 0}},
	}) {
		testutil.point(gui, .Move, c.x, c.y)
		testing.expectf(t, r.keys[1] == c.want, "to %v %v: %v", c.x, c.y, r.keys[1])
		curve_build(&r)
	}
	testutil.point(gui, .Move, 240, 250)
	testutil.point(gui, .Up, 240, 250)
	testing.expect(t, r.keys[1] == Curve_Key{6, 0, 0} && r.phases[r.n - 1] == .Commit)
	testing.expect(t, r.keys[0] == KEYS[0] && r.keys[2] == KEYS[2] && r.keys[3] == KEYS[3])
	curve_build(&r)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning), 1)
	r.n = 0
	for c in ([]struct {
		key: input.Key,
		shift: bool,
		want: Curve_Key,
	} {
		{.Left, false, {5.9, 0, 0}}, {.Up, true, {5.9, 1, 0}}, {.Down, true, {5.9, 0, 0}}, {.Down, false, {5.9, 0, 0}},
		{.Right, true, {6.9, 0, 0}}, {.Right, true, {7.9, 0, 0}}, {.Right, true, {8, 0, 0}},
	}) {
		testutil.key(gui, c.key, c.shift)
		got := r.keys[1]
		testing.expectf(t, abs(got.t - c.want.t) < 1e-9 && abs(got.v - c.want.v) < 1e-9, "%v: %v", c.key, got)
		curve_build(&r)
	}
	testing.expect(t, r.n == 7 && r.key == 1 && r.phases[6] == .Commit)
	r.keys, r.n = KEYS, 0
	curve_build(&r)
	testutil.click_at(gui, 100, 30)
	testing.expect(t, r.keys == KEYS && r.n == 0)
	Loss :: enum {Escape, Blur, Capture, Rebuild}
	for loss in Loss {
		r.keys, r.n = KEYS, 0
		curve_build(&r)
		press_move(gui, 320, 128, 280, 80)
		testing.expectf(t, r.keys[2] == Curve_Key{7, 5, 0}, "%v: preview %v", loss, r.keys[2])
		switch loss {
		case .Escape: testutil.key(gui, .Escape)
		case .Blur:   bf.dispatch(gui, {kind = .Blur})
		case .Rebuild:
			bf.invalidate(gui)
			curve_build(&r)
		case .Capture:
			gui.state.pressed = 0
			testutil.point(gui, .Move, 200, 80)
		}
		testing.expectf(t, r.keys == KEYS && r.phases[r.n - 1] == .Cancel, "%v: %v", loss, r.keys[2])
		for p in r.phases[:r.n] do testing.expect(t, p != .Commit)
		testutil.point(gui, .Up, 280, 250)
		curve_build(&r)
		testing.expectf(t, r.keys == KEYS, "%v: after rebuild", loss)
	}
	r.n = 0
	press_move(gui, 320, 128, 280, 80)
	testutil.point(gui, .Up, 280, 80)
	testing.expect_value(t, r.keys[2], Curve_Key{7, 5, 0})
	testing.expect_value(t, [2]core.Phase{r.phases[r.n - 2], r.phases[r.n - 1]}, [2]core.Phase{.Preview, .Commit})
	r.keys, r.count, r.n = KEYS, 4, 0
	curve_build(&r)
	press_move(gui, 320, 128, 280, 80)
	r.count = 2
	curve_build(&r)
	testing.expect(t, r.phases[r.n - 1] == .Cancel && r.key == 2 && r.keys[0] == KEYS[0])
	at := 2.5
	r.o.playhead = &at
	r.keys[0] = {math.nan_f64(), math.inf_f64(1), 0}
	curve_build(&r)
	testing.expect_value(t, r.keys[0], Curve_Key{0, 0, 0})
	line := false
	for q in gui.quads do line ||= q.color == th.colors.warning && q.bounds.x == 100 && q.bounds.h == 160
	testing.expect(t, line)
	at = math.nan_f64()
	r.count, r.n = 0, 0
	curve_build(&r)
	testutil.click_at(gui, 200, 80)
	testutil.key(gui, .Right)
	testing.expect_value(t, r.n, 0)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning) +
		testutil.count_color(gui.quads, th.colors.accent), 0)
	r.o.playhead = nil
	for equal in ([]bool{false, true}) {
		for with_ids in ([]bool{false, true}) {
			for rebuild in ([]bool{false, true}) {
				if equal && (with_ids || !rebuild) do continue
				for end in Drag_End {
					r.keys, r.count, r.n = KEYS, 4, 0
					if with_ids {
						for &k, i in r.keys do k.id = u64(21 + i)
					}
					curve_build(&r)
					orig := r.keys
					press_at(gui, 3, 156)
					ex: f32 = 200
					if equal {
						testutil.point(gui, .Move, 200, 0)
						testing.expect_value(t, r.keys[0], KEYS[1])
						ex = 100
					} else {
						testutil.point(gui, .Move, 100, 80)
						testing.expect(t, r.keys[0].t != KEYS[0].t)
					}
					r.keys = {r.keys[1], r.keys[2], r.keys[3], {}}
					r.count = 3
					if rebuild do curve_build(&r)
					r.n = 0
					finish_drag(gui, end, ex, 80, ex, 80)
					testing.expectf(t, r.keys[0] == orig[1] && r.keys[1] == orig[2] && r.keys[2] == orig[3],
						"%v equal %v ids %v rebuild %v: %v", end, equal, with_ids, rebuild, r.keys)
					testing.expectf(t, r.n == 0, "%v equal %v: reported %v", end, equal, r.phases[:r.n])
					testutil.point(gui, .Up, ex, 80)
				}
			}
		}
	}
}
