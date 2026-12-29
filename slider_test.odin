#+build !js
package ui

import bf "bifrost:."
import "bifrost:input"
import "core:math"
import "core:testing"
import "controls"
import "core"

// One slider 200 wide at the top left, so x / 200 is the value, and a range slider under it.
@(private = "file")
Rig :: struct {
	gui:       bf.UI,
	v, lo, hi: f64,
	o:         Slider,
	phases:    [64]Phase,
	n:         int,
	last:      f64,
	painted:   Slider_View,
}

@(private = "file")
TINT :: bf.Color{0.5, 0.25, 0.125, 1}

@(private = "file")
record :: proc(user: rawptr, phase: Phase, value: f64) {
	r := cast(^Rig)user
	r.phases[r.n] = phase
	r.n += 1
	r.last = value
}

@(private = "file")
build :: proc(r: ^Rig) {
	th := dark_theme()
	page := test_page(&r.gui, 400, 300)
	o := r.o
	o.on, o.user = record, r
	if o.vertical {
		o.style = {height = 200}
	} else {
		o.style = {width = 200}
	}
	slider(bf.div(page, {direction = .Row}), th, 1, &r.v, o)
	range_slider(bf.div(page, {direction = .Row}), th, 2, &r.lo, &r.hi, {range = {0, 100}, snap = 10, style = {width = 200}})
	bf.finish(&r.gui)
}

@(private = "file")
has_phase :: proc(r: ^Rig, phase: Phase) -> bool {
	for p in r.phases[:r.n] do if p == phase do return true
	return false
}

@(test)
slider_commits_on_captured_release_and_confirmed_click :: proc(t: ^testing.T) {
	r := Rig{gui = test_ui(t), v = 0.25, hi = 100}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	build(&r)
	// Press at a half, drag to three quarters, leave the track and release outside it.
	point(gui, .Move, 100, 10)
	point(gui, .Down, 100, 10)
	testing.expect_value(t, r.v, 0.5)
	build(&r)
	point(gui, .Move, 150, 10)
	point(gui, .Move, 150, 250)
	testing.expect_value(t, r.v, 0.75)
	point(gui, .Up, 150, 250)
	testing.expect_value(t, r.v, 0.75)
	testing.expect(t, r.phases[r.n - 1] == .Commit && !has_phase(&r, .Cancel))

	// A release over the track commits, with no cancel before it.
	build(&r)
	r.n = 0
	point(gui, .Move, 50, 10)
	point(gui, .Down, 50, 10)
	point(gui, .Up, 60, 10)
	testing.expect_value(t, r.v, 0.3)
	testing.expect_value(t, r.n, 2)
	testing.expect_value(t, [2]Phase{r.phases[0], r.phases[1]}, [2]Phase{.Preview, .Commit})
}

@(test)
slider_rolls_back_every_lost_drag :: proc(t: ^testing.T) {
	r := Rig{gui = test_ui(t), hi = 100}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	Loss :: enum {Escape, Window_Blur, Press_Elsewhere, Rebuild, Hovered_Release, Move, Enter, Space}
	for loss in Loss {
		r.v, r.n = 0.25, 0
		build(&r)
		point(gui, .Move, 150, 10)
		point(gui, .Down, 150, 10)
		testing.expectf(t, r.v == 0.75, "%v: preview", loss)
		// The last four lose the capture without telling the slider, as a relayout can.
		switch loss {
		case .Escape:          key(gui, .Escape)
		case .Window_Blur:     bf.dispatch(gui, {kind = .Blur})
		case .Press_Elsewhere: point(gui, .Down, 300, 250)
		case .Rebuild:
			bf.invalidate(gui)
			build(&r)
		case .Hovered_Release:
			gui.state.pressed = 0
			point(gui, .Up, 180, 10)
		case .Move:
			gui.state.pressed = 0
			point(gui, .Move, 20, 10)
		case .Enter:
			gui.state.pressed = 0
			key(gui, .Enter)
		case .Space:
			gui.state.pressed = 0
			key(gui, .Space)
		}
		// The old value is back before any rebuild, and nothing committed.
		testing.expectf(t, r.v == 0.25, "%v: rolled back, got %v", loss, r.v)
		testing.expectf(t, r.phases[r.n - 1] == .Cancel && !has_phase(&r, .Commit), "%v: phases %v", loss, r.phases[:r.n])
		build(&r)
		testing.expectf(t, r.v == 0.25, "%v: after rebuild", loss)
		point(gui, .Up, 300, 250)
	}
}

@(test)
slider_never_takes_a_non_finite_number :: proc(t: ^testing.T) {
	r := Rig{gui = test_ui(t), hi = 100}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	nan, inf := math.nan_f64(), math.inf_f64(1)
	// Values and options are cleaned when built.
	for c in ([]struct {v, want: f64}{{nan, 0}, {inf, 1}, {-inf, 0}, {7, 1}}) {
		r.v = c.v
		r.o = {range = {nan, inf}, snap = nan, key_step = -inf}
		build(&r)
		testing.expectf(t, r.v == c.want, "%v: got %v", c.v, r.v)
	}
	r.o = {}
	r.lo, r.hi = nan, -inf
	build(&r)
	testing.expect(t, r.lo == 0 && r.hi == 0)

	// A pointer at NaN or infinity moves nothing, and a release there cancels.
	r.v, r.n = 0.25, 0
	build(&r)
	point(gui, .Move, 100, 10)
	point(gui, .Down, 100, 10)
	point(gui, .Move, f32(nan), 10)
	testing.expect_value(t, r.v, 0.5)
	point(gui, .Up, f32(inf), 10)
	testing.expect_value(t, r.v, 0.25)
	testing.expect(t, !has_phase(&r, .Commit))

	// A keys hook cannot push one in either.
	r.o.keys = proc(user: rawptr, ev: bf.Event, value: f64) -> (f64, bool) {
		#partial switch ev.key {
		case .Q: return math.nan_f64(), true
		case .E: return math.inf_f64(1), true
		case .W: return 0.42, true
		}
		return value, false
	}
	build(&r)
	click(gui, 1)
	build(&r)
	before := r.v
	key(gui, .Q)
	testing.expect_value(t, r.v, before)
	key(gui, .W)
	testing.expect_value(t, r.v, 0.42)
	key(gui, .E)
	testing.expect_value(t, r.v, 1)
}

@(test)
slider_keys_snap_vertical_and_custom_paint :: proc(t: ^testing.T) {
	r := Rig{gui = test_ui(t), hi = 100}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	near :: proc(a, b: f64) -> bool {return abs(a - b) < 1e-9}

	// Arrows move a hundredth, Shift ten times that, Home and End jump.
	build(&r)
	click(gui, 1)
	build(&r)
	r.v = 0.5
	build(&r)
	key(gui, .Right)
	testing.expect(t, near(r.v, 0.51))
	key(gui, .Left, shift = true)
	testing.expect(t, near(r.v, 0.41))
	key(gui, .End)
	testing.expect_value(t, r.v, 1)
	key(gui, .Home)
	testing.expect_value(t, r.v, 0)
	testing.expect_value(t, r.phases[r.n - 1], Phase.Commit)

	// The pointer snaps to snap, the arrows step by key_step.
	r.o = {range = {0, 10}, snap = 5, key_step = 0.25}
	build(&r)
	click_at(gui, 70, 10)
	testing.expect_value(t, r.v, 5)
	key(gui, .Right)
	testing.expect_value(t, r.v, 5.25)

	// Vertical: up is more.
	r.o = {vertical = true}
	r.v = 0
	build(&r)
	click_at(gui, 10, 50)
	testing.expect_value(t, r.v, 0.75)
	key(gui, .Up)
	testing.expect(t, near(r.v, 0.76))

	// A custom paint draws its own mark and may still call the default.
	r.o = {markers = {0.5}, user = &r, paint = proc(c: bf.Canvas, v: ^Slider_View) {
		(cast(^Rig)v.user).painted = v^
		slider_paint(c, v)
		bf.quad(c, {slider_pos(c, v, 0.5), 0, 3, c.bounds.h}, TINT)
	}}
	r.v = 0.25
	build(&r)
	th := dark_theme()
	testing.expect_value(t, count_color(gui.quads, TINT), 1)
	testing.expect_value(t, r.painted.value, [2]f64{0, 0.25})
	testing.expect(t, !r.painted.ranged && len(r.painted.markers) == 1)
	testing.expect(t, count_color(gui.quads, th.colors.warning) == 1, "the marker")
}

@(test)
range_slider_moves_the_nearer_thumb_and_keeps_order :: proc(t: ^testing.T) {
	r := Rig{gui = test_ui(t), lo = 20, hi = 80}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	build(&r)
	y := rect_of(gui, 2).y + 10
	// Near the low thumb: it follows, snapped to tens, and stops at the high thumb.
	point(gui, .Move, 22, y)
	point(gui, .Down, 22, y)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{10, 80})
	point(gui, .Move, 190, y)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{80, 80})
	point(gui, .Move, 100, y)
	point(gui, .Up, 100, 250)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{50, 80})
	build(&r)
	// Near the high thumb, released over the track: committed.
	point(gui, .Move, 180, y)
	point(gui, .Down, 180, y)
	point(gui, .Up, 180, y)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{50, 90})
	// Arrows move the thumb taken last.
	key(gui, .Left)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{50, 80})
	// A lost capture restores both ends.
	build(&r)
	point(gui, .Down, 60, y)
	testing.expect_value(t, r.lo, 30)
	key(gui, .Escape)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{50, 80})
}

@(test)
drag_cancel_that_invalidates_cannot_eat_a_valid_release :: proc(t: ^testing.T) {
	Rig :: struct {gui: bf.UI, v: f64, commits, cancels: int}
	r := Rig{gui = test_ui(t)}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	build :: proc(r: ^Rig) {
		slider(test_page(&r.gui, 400, 300), dark_theme(), 1, &r.v, {user = r, style = {width = 200}, on = proc(user: rawptr, phase: Phase, _: f64) {
			r := cast(^Rig)user
			if phase == .Commit do r.commits += 1
			if phase == .Cancel {
				r.cancels += 1
				bf.invalidate(&r.gui)
			}
		}})
		bf.finish(&r.gui)
	}
	build(&r)
	click_at(gui, 100, 10)
	testing.expect_value(t, [2]int{r.commits, r.cancels}, [2]int{1, 0})
	testing.expect_value(t, r.v, 0.5)

	// A hovered release without the press only cancels.
	build(&r)
	point(gui, .Down, 150, 10)
	gui.state.pressed = 0
	point(gui, .Up, 160, 10)
	testing.expect_value(t, [2]int{r.commits, r.cancels}, [2]int{1, 1})
	testing.expect_value(t, r.v, 0.5)
}

@(test)
key_that_finds_a_lost_drag_only_cancels_it :: proc(t: ^testing.T) {
	Rig :: struct {gui: bf.UI, v: f64, phases: [8]Phase, n, actions: int, last: Transport_Action}
	r := Rig{gui = test_ui(t)}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	build :: proc(r: ^Rig) {
		page := test_page(&r.gui, 400, 300)
		slider(page, dark_theme(), 1, &r.v, {user = r, style = {width = 200}, on = proc(user: rawptr, phase: Phase, _: f64) {
			r := cast(^Rig)user
			r.phases[r.n] = phase
			r.n += 1
		}})
		transport_track(page, dark_theme(), 2, {user = r, on = proc(user: rawptr, action: Transport_Action, _: f64) {
			r := cast(^Rig)user
			r.actions += 1
			r.last = action
		}}, {width = 200})
		bf.finish(&r.gui)
	}
	build(&r)
	point(gui, .Move, 100, 10)
	point(gui, .Down, 100, 10)
	gui.state.pressed = 0
	key(gui, .Right)
	testing.expect_value(t, r.v, 0)
	testing.expect_value(t, r.n, 2)
	testing.expect_value(t, r.phases[1], Phase.Cancel)

	track := bf.sub(2, core.Part.Item, u64(Transport_Part.Track))
	for k in ([]input.Key{.Space, .Right}) {
		build(&r)
		r.actions = 0
		y := rect_of(gui, track).y + 10
		point(gui, .Move, 100, y)
		point(gui, .Down, 100, y)
		gui.state.pressed = 0
		key(gui, k)
		testing.expectf(t, r.actions == 2 && r.last == .Seek_Cancel, "%v: %v actions, last %v", k, r.actions, r.last)
		point(gui, .Up, 300, 250)
	}
}

@(test)
range_slider_handles_id_previously_used_by_curve :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	keys := [3]Curve_Key{{0, 0, 0}, {1, 1, 0}, {2, 0, 0}}
	curve_plot(test_page(&gui, 400, 300), th, 1, keys[:], {
		range_t = {0, 4}, range_v = {-1, 1}, style = {width = 400, height = 160},
	})
	bf.finish(&gui)
	point(&gui, .Move, 200, 80)
	point(&gui, .Down, 200, 80)
	point(&gui, .Up, 200, 80)
	testing.expect_value(t, bf.kept(&gui, 1, controls.Drag).part, 2)

	lo, hi := 0.25, 0.75
	range_slider(test_page(&gui, 400, 300), th, 1, &lo, &hi, {key_step = 0.125})
	bf.finish(&gui)
	key(&gui, .Right)
	testing.expect_value(t, lo, 0.375)
	testing.expect_value(t, hi, 0.75)
}
