#+build !js
package ui_animation

import bf "bifrost:."
import "core:math"
import "core:testing"
import "../controls"
import "../core"
import "../testutil"
import "../overlays"

@(private = "file")
Curve_Rig :: struct {
	gui:      bf.UI,
	keys:     [4]Curve_Key,
	count:    int,
	o:        Curve,
	phases:   [32]core.Phase,
	n, key:   int,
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
		testing.expectf(t, abs(curve_eval(keys[:], c.t, .Cubic) - c.cubic) < 1e-9, "cubic at %v: %v", c.t, curve_eval(keys[:], c.t, .Cubic))
	}
	testing.expect_value(t, curve_eval(nil, 4), 0)
	testing.expect_value(t, curve_eval(keys[1:2], 99, .Cubic), 10)
	// Two keys at one time are a step, not a division by zero.
	step := [3]Curve_Key{{0, 1, 0}, {2, 3, 0}, {2, 7, 0}}
	testing.expect_value(t, curve_eval(step[:], 1), 2)
	testing.expect_value(t, curve_eval(step[:], 2), 7)
	interior := [4]Curve_Key{step[0], step[1], step[2], {4, 9, 0}}
	testing.expect_value(t, curve_eval(interior[:], 2), 3)
	testing.expect_value(t, curve_eval(interior[:], 2, .Cubic), 3)
	testing.expect_value(t, curve_eval(interior[:], 3), 8)

	for c in ([]struct {range: [2]f64, lo, hi: f64, want: [2]f64} {
		{{1, 5}, 2, 6, {1, 5}},
		{{0, 0}, 2, 6, {2, 6}},
		{{5, 1}, 4, 4, {4, 5}},
		{{nan, 1}, max(f64), -max(f64), {0, 1}},
	}) {
		testing.expect_value(t, curve_range(c.range, c.lo, c.hi), c.want)
	}
}

@(test)
curve_plot_drags_keys_between_their_neighbours :: proc(t: ^testing.T) {
	r := Curve_Rig{gui = testutil.test_ui(t), keys = KEYS, count = 4}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	th := core.dark_theme()
	curve_build(&r)
	testing.expect_value(t, testutil.rect_of(gui, 1), bf.Rect{0, 0, 400, 160})
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.text), 4)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning), 0)

	// A press near a key takes it without moving it. The drag stays between the keys beside it.
	testutil.point(gui, .Move, 203, 4)
	testutil.point(gui, .Down, 203, 4)
	testing.expect(t, r.keys == KEYS && r.n == 1 && r.key == 1)
	for c in ([]struct {x, y: f32, want: Curve_Key}{{100, 80, {2.5, 5, 0}}, {-50, 80, {0, 5, 0}}, {390, 400, {8, 0, 0}}, {240, -30, {6, 10, 0}}}) {
		testutil.point(gui, .Move, c.x, c.y)
		testing.expectf(t, r.keys[1] == c.want, "to %v %v: %v", c.x, c.y, r.keys[1])
		curve_build(&r)
	}
	testutil.point(gui, .Move, 240, 250)
	testutil.point(gui, .Up, 240, 250)
	testing.expect(t, r.keys[1] == Curve_Key{6, 0, 0} && r.phases[r.n - 1] == .Commit)
	testing.expect(t, r.keys[0] == KEYS[0] && r.keys[2] == KEYS[2] && r.keys[3] == KEYS[3])

	// The key taken last shows marked while the plot has the focus, and takes the arrows.
	curve_build(&r)
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning), 1)
	r.n = 0
	for c in ([]struct {key: enum {Left, Right, Up, Down}, shift: bool, want: Curve_Key} {
		{.Left, false, {5.9, 0, 0}}, {.Up, true, {5.9, 1, 0}}, {.Down, true, {5.9, 0, 0}}, {.Down, false, {5.9, 0, 0}},
		{.Right, true, {6.9, 0, 0}}, {.Right, true, {7.9, 0, 0}}, {.Right, true, {8, 0, 0}},
	}) {
		switch c.key {
		case .Left:  testutil.key(gui, .Left, c.shift)
		case .Right: testutil.key(gui, .Right, c.shift)
		case .Up:    testutil.key(gui, .Up, c.shift)
		case .Down:  testutil.key(gui, .Down, c.shift)
		}
		got := r.keys[1]
		testing.expectf(t, abs(got.t - c.want.t) < 1e-9 && abs(got.v - c.want.v) < 1e-9, "%v: %v", c.key, got)
		curve_build(&r)
	}
	testing.expect(t, r.n == 7 && r.key == 1 && r.phases[6] == .Commit)

	// A press away from every key takes nothing.
	r.keys, r.n = KEYS, 0
	curve_build(&r)
	testutil.click_at(gui, 100, 30)
	testing.expect(t, r.keys == KEYS && r.n == 0)

	// A lost drag puts the key back.
	Loss :: enum {Escape, Blur, Capture, Rebuild}
	for loss in Loss {
		r.keys, r.n = KEYS, 0
		curve_build(&r)
		testutil.point(gui, .Move, 320, 128)
		testutil.point(gui, .Down, 320, 128)
		testutil.point(gui, .Move, 280, 80)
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

	// A release over the plot commits, with no cancel before it.
	r.n = 0
	testutil.point(gui, .Move, 320, 128)
	testutil.point(gui, .Down, 320, 128)
	testutil.point(gui, .Move, 280, 80)
	testutil.point(gui, .Up, 280, 80)
	testing.expect_value(t, r.keys[2], Curve_Key{7, 5, 0})
	testing.expect_value(t, [2]core.Phase{r.phases[r.n - 2], r.phases[r.n - 1]}, [2]core.Phase{.Preview, .Commit})

	// The playhead draws a line. Keys that are not numbers are cleaned. No keys is no trouble.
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
	testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning) + testutil.count_color(gui.quads, th.colors.accent), 0)
}

@(test)
curve_cancels_a_drag_whose_key_is_removed :: proc(t: ^testing.T) {
	r := Curve_Rig{gui = testutil.test_ui(t), keys = KEYS, count = 4}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	curve_build(&r)
	testutil.point(gui, .Move, 320, 128)
	testutil.point(gui, .Down, 320, 128)
	testutil.point(gui, .Move, 280, 80)
	r.count = 2
	curve_build(&r)
	testing.expect_value(t, r.phases[r.n - 1], core.Phase.Cancel)
	testing.expect_value(t, r.key, 2)
	testing.expect_value(t, r.keys[0], KEYS[0])
}

// Deleting the key a drag took shifts the next key into its index. The drag must not write its values
// onto that key, whether it is rebuilt first or not, and whether the keys have ids or not.
@(test)
curve_drag_does_not_write_a_key_that_shifted_into_its_index :: proc(t: ^testing.T) {
	r := Curve_Rig{gui = testutil.test_ui(t), keys = KEYS, count = 4}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	End :: enum {Move, Release, Escape}
	for with_ids in ([]bool{false, true}) {
		for rebuild in ([]bool{false, true}) {
			for end in End {
				r.keys, r.count, r.n = KEYS, 4, 0
				if with_ids {
					for &k, i in r.keys do k.id = u64(21 + i)
				}
				curve_build(&r)
				// The press takes key 0 at the bottom left, and the drag moves it.
				testutil.point(gui, .Move, 3, 156)
				testutil.point(gui, .Down, 3, 156)
				testutil.point(gui, .Move, 100, 80)
				testing.expect(t, r.keys[0].t != KEYS[0].t)
				// Key 0 is deleted; the rest move up, and the last slot is empty.
				r.keys = {r.keys[1], r.keys[2], r.keys[3], {}}
				r.count = 3
				if rebuild do curve_build(&r)
				r.n = 0
				switch end {
				case .Move:    testutil.point(gui, .Move, 200, 80)
				case .Release: testutil.point(gui, .Up, 200, 80)
				case .Escape:  testutil.key(gui, .Escape)
				}
				want := KEYS
				if with_ids {
					for &k, i in want do k.id = u64(21 + i)
				}
				testing.expectf(t, r.keys[0] == want[1] && r.keys[1] == want[2] && r.keys[2] == want[3],
					"%v, ids %v, rebuild %v: keys now %v", end, with_ids, rebuild, r.keys)
				testing.expectf(t, r.n == 0, "%v, ids %v, rebuild %v: reported %v", end, with_ids, rebuild, r.phases[:r.n])
				testutil.point(gui, .Up, 200, 80)
			}
		}
	}
}

// Two zero-id keys. The drag moves key 0 onto key 1's time and value. The caller then deletes key 0 and
// rebuilds, so key 1 sits at index 0 with exactly the drag's values. The drag must not write on.
@(test)
curve_zero_id_drag_does_not_write_an_equal_key_that_shifted_into_its_index :: proc(t: ^testing.T) {
	r := Curve_Rig{gui = testutil.test_ui(t), keys = KEYS, count = 4}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	End :: enum {Move, Release, Escape}
	for end in End {
		r.keys, r.count, r.n = KEYS, 4, 0
		curve_build(&r)
		// The press takes key 0 at the bottom left, and the drag moves it to the top of key 1.
		testutil.point(gui, .Move, 3, 156)
		testutil.point(gui, .Down, 3, 156)
		testutil.point(gui, .Move, 200, 0)
		testing.expect_value(t, r.keys[0], KEYS[1])
		r.keys = {r.keys[1], r.keys[2], r.keys[3], {}}
		r.count = 3
		curve_build(&r)
		r.n = 0
		switch end {
		case .Move:    testutil.point(gui, .Move, 100, 80)
		case .Release: testutil.point(gui, .Up, 100, 80)
		case .Escape:  testutil.key(gui, .Escape)
		}
		testing.expectf(t, r.keys[0] == KEYS[1] && r.keys[1] == KEYS[2] && r.keys[2] == KEYS[3],
			"%v: keys now %v", end, r.keys)
		testing.expectf(t, r.n == 0, "%v: reported %v", end, r.phases[:r.n])
		testutil.point(gui, .Up, 100, 80)
	}
}

@(test)
curve_paint_handles_empty_bounds_and_unsorted_keys :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	keys := [4]Curve_Key{{0, 0, 0}, {2, 1, 0}, {1, 0, 0}, {3, 1, 0}}
	drag: controls.Drag
	x := Curve_Ctx{pts = keys[:], o = {range_t = {0, 3}, range_v = {0, 1}}, th = core.dark_theme()}
	x.d = &drag
	_ = bf.begin(&gui, 80, 80)
	c := bf.Canvas{ui = &gui, clip = {0, 0, 80, 80}}
	for bounds in ([2]bf.Rect{{0, 0, 0, 80}, {0, 0, 80, 0}}) {
		c.bounds = bounds
		curve_paint(c, &x)
		testing.expect_value(t, len(gui.quads), 0)
	}
	c.bounds = c.clip
	curve_paint(c, &x)
	testing.expect(t, len(gui.quads) > 0, "unsorted keys can be painted")
	for q in gui.quads {
		testing.expect(t, core.finite(f64(q.bounds.x)) && core.finite(f64(q.bounds.y)), "curve geometry is finite")
	}
}

@(test)
curve_infers_span_for_large_constant :: proc(t: ^testing.T) {
	span := curve_range({}, 1e20, 1e20)
	testing.expect(t, controls.valid_span(span) && span[0] < 1e20 && span[1] > 1e20)
	testing.expect_value(t, curve_range({}, -1e308, 1e308), [2]f64{0, 1})
}

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return overlays.layers(bf.begin(gui, w, h))
}
