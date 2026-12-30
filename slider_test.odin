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
	painted:   Slider_View,
}

@(private = "file")
TINT :: bf.Color{0.5, 0.25, 0.125, 1}

@(private = "file")
record :: proc(user: rawptr, phase: Phase, value: f64) {
	r := cast(^Rig)user
	r.phases[r.n] = phase
	r.n += 1
}

@(private = "file")
build :: proc(r: ^Rig) {
	th := dark_theme()
	page := test_page(&r.gui, 400, 300)
	o := r.o
	o.on, o.user = record, r
	if o.vertical do o.style = {height = 200}
	else do o.style = {width = 200}
	slider(bf.div(page, {direction = .Row}), th, 1, &r.v, o)
	range_slider(bf.div(page, {direction = .Row}), th, 2, &r.lo, &r.hi, {
		range = {0, 100}, snap = 10, style = {width = 200},
	})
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
	build(&r)
	r.n = 0
	point(gui, .Move, 50, 10)
	point(gui, .Down, 50, 10)
	point(gui, .Up, 60, 10)
	testing.expect_value(t, r.v, 0.3)
	testing.expect_value(t, [2]Phase{r.phases[0], r.phases[1]}, [2]Phase{.Preview, .Commit})
}

@(test)
slider_keys_snap_vertical_and_custom_paint :: proc(t: ^testing.T) {
	r := Rig{gui = test_ui(t), hi = 100}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	near_f64 :: proc(a, b: f64) -> bool {return abs(a - b) < 1e-9}
	// Arrows move a hundredth, Shift ten times that, Home and End jump.
	build(&r)
	click(gui, 1)
	for c in ([]struct {
		k: input.Key,
		shift: bool,
		want: f64,
	}{
		{.Right, false, 0.51}, {.Left, true, 0.41}, {.End, false, 1}, {.Home, false, 0},
	}) {
		build(&r)
		key(gui, c.k, c.shift)
		testing.expectf(t, near_f64(r.v, c.want), "%v: %v, want %v", c.k, r.v, c.want)
	}
	testing.expect_value(t, r.phases[r.n - 1], Phase.Commit)
	// The pointer snaps to snap, the arrows step by key_step.
	r.o = {range = {0, 10}, snap = 5, key_step = 0.25}
	build(&r)
	click_at(gui, 70, 10)
	testing.expect_value(t, r.v, 5)
	key(gui, .Right)
	testing.expect_value(t, r.v, 5.25)
	r.o = {vertical = true}
	r.v = 0
	build(&r)
	click_at(gui, 10, 50)
	testing.expect_value(t, r.v, 0.75)
	key(gui, .Up)
	testing.expect(t, near_f64(r.v, 0.76))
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
	point(gui, .Move, 180, y)
	point(gui, .Down, 180, y)
	point(gui, .Up, 180, y)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{50, 90})
	key(gui, .Left)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{50, 80})
	build(&r)
	point(gui, .Down, 60, y)
	testing.expect_value(t, r.lo, 30)
	key(gui, .Escape)
	testing.expect_value(t, [2]f64{r.lo, r.hi}, [2]f64{50, 80})
}

@(test)
slider_rolls_back_every_lost_drag :: proc(t: ^testing.T) {
	r := Rig{gui = test_ui(t), hi = 100}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	Loss :: enum {Escape, Window_Blur, Press_Elsewhere, Rebuild, Hovered_Release, Move, Enter, Space, Key_Nav}
	for loss in Loss {
		r.v, r.n = 0.25, 0
		build(&r)
		point(gui, .Move, 150, 10)
		point(gui, .Down, 150, 10)
		testing.expectf(t, r.v == 0.75, "%v: preview", loss)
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
		case .Move, .Enter, .Space, .Key_Nav: gui.state.pressed = 0
		}
		if loss == .Move do point(gui, .Move, 20, 10)
		else if loss == .Enter do key(gui, .Enter)
		else if loss == .Space do key(gui, .Space)
		else if loss == .Key_Nav do key(gui, .Right)
		testing.expectf(t, r.v == 0.25 && r.phases[r.n - 1] == .Cancel && !has_phase(&r, .Commit), "%v: rollback", loss)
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
	for c in ([]struct {v, want: f64}{{nan, 0}, {inf, 1}, {-inf, 0}, {7, 1}}) {
		r.v = c.v
		r.o = {range = {nan, inf}, snap = nan, key_step = -inf}
		build(&r)
		testing.expectf(t, r.v == c.want, "%v: got %v", c.v, r.v)
	}
	r.o, r.lo, r.hi = {}, nan, -inf
	build(&r)
	testing.expect(t, r.lo == 0 && r.hi == 0)
	r.v, r.n = 0.25, 0
	build(&r)
	point(gui, .Move, 100, 10)
	point(gui, .Down, 100, 10)
	point(gui, .Move, f32(nan), 10)
	testing.expect_value(t, r.v, 0.5)
	point(gui, .Up, f32(inf), 10)
	testing.expect(t, r.v == 0.25 && !has_phase(&r, .Commit))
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
	for c in ([]struct {
		k: input.Key,
		want: f64,
	}{{.Q, before}, {.W, 0.42}, {.E, 1}}) {
		key(gui, c.k)
		testing.expect_value(t, r.v, c.want)
	}
}

@(test)
drag_cancel_that_invalidates_cannot_eat_a_valid_release :: proc(t: ^testing.T) {
	Cancel_Rig :: struct {
		gui: bf.UI,
		v: f64,
		commits, cancels: int,
	}
	r := Cancel_Rig{gui = test_ui(t)}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	build :: proc(r: ^Cancel_Rig) {
		slider(test_page(&r.gui), dark_theme(), 1, &r.v, {
			user = r, style = {width = 200}, on = proc(user: rawptr, phase: Phase, _: f64) {
			r := cast(^Cancel_Rig)user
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
	testing.expect(t, r.commits == 1 && r.cancels == 0 && r.v == 0.5)
	build(&r)
	point(gui, .Down, 150, 10)
	gui.state.pressed = 0
	point(gui, .Up, 160, 10)
	testing.expect(t, r.commits == 1 && r.cancels == 1 && r.v == 0.5)
	Tr_Rig :: struct {
		gui: bf.UI,
		actions: int,
		last: Transport_Action,
	}
	tr := Tr_Rig{gui = test_ui(t)}
	defer bf.destroy(&tr.gui)
	track := bf.sub(2, core.Part.Item, u64(Transport_Part.Track))
	for k in ([]input.Key{.Space, .Right}) {
		tr.actions = 0
		transport_track(test_page(&tr.gui, 400, 300), dark_theme(), 2, {user = &tr, on = proc(user: rawptr,
			action: Transport_Action, _: f64) {
			x := cast(^Tr_Rig)user
			x.actions += 1
			x.last = action
		}}, {width = 200})
		bf.finish(&tr.gui)
		y := rect_of(&tr.gui, track).y + 10
		point(&tr.gui, .Move, 100, y)
		point(&tr.gui, .Down, 100, y)
		tr.gui.state.pressed = 0
		key(&tr.gui, k)
		testing.expectf(t, tr.actions == 2 && tr.last == .Seek_Cancel, "%v: %v, %v", k, tr.actions, tr.last)
		point(&tr.gui, .Up, 300, 250)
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
	click_at(&gui, 200, 80)
	testing.expect_value(t, bf.kept(&gui, 1, controls.Drag).part, 2)
	lo, hi := 0.25, 0.75
	range_slider(test_page(&gui, 400, 300), th, 1, &lo, &hi, {key_step = 0.125})
	bf.finish(&gui)
	key(&gui, .Right)
	testing.expect(t, lo == 0.375 && hi == 0.75)
}
