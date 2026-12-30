package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"
import "bifrost:input"

@(private = "file")
Step :: struct {
	kind: input.Kind,
	button: input.Button,
	x, y: f32,
	shift: bool,
}

@(private = "file")
play :: proc(k: ^Controller, steps: []Step) -> (c: Camera, clicks: int) {
	c = DEFAULT_CAMERA
	if k.mode == .Top do top_down(&c)
	for s in steps {
		_, clicked := controller_event(k, &c, {kind = s.kind, button = s.button, x = s.x, y = s.y, shift = s.shift})
		if clicked do clicks += 1
	}
	return
}

@(private = "file")
key :: proc(k: ^Controller, c: ^Camera, code: input.Key, kind := input.Kind.Key_Down) -> bool {
	used, _ := controller_event(k, c, {kind = kind, key = code})
	return used
}

@(test)
controller_pointer_events :: proc(t: ^testing.T) {
	turned, panned, looked, grounded := DEFAULT_CAMERA, DEFAULT_CAMERA, DEFAULT_CAMERA, DEFAULT_CAMERA
	orbit(&turned, 10 * ORBIT_RATE, 20 * ORBIT_RATE)
	pan(&panned, 10, 20)
	fly_look(&looked, 10, 20)
	top_down(&grounded)
	pan_ground(&grounded, 10, 20)
	drags := []struct{
		name: string,
		mode: Mode,
		sec: bool,
		btn: input.Button,
		shift: bool,
		want: Camera,
	}{
		{"primary turns", .Orbit, false, .Primary, false, turned},
		{"shift pans", .Orbit, false, .Primary, true, panned},
		{"secondary pans", .Orbit, false, .Secondary, false, panned},
		{"middle pans", .Orbit, true, .Middle, false, panned},
		{"secondary looks", .Orbit, true, .Secondary, false, looked},
		{"fly looks", .Fly, false, .Primary, false, looked},
		{"fly secondary looks", .Fly, false, .Secondary, false, looked},
		{"top pans ground", .Top, false, .Primary, false, grounded},
		{"top ignores sec", .Top, true, .Secondary, false, grounded},
	}
	for tc in drags {
		k := Controller{mode = tc.mode, secondary_look = tc.sec}
		got, clicks := play(&k, {
			{.Move, tc.btn, 90, 90, false}, {.Down, tc.btn, 100, 100, tc.shift},
			{.Move, tc.btn, 110, 120, tc.shift}, {.Up, tc.btn, 110, 120, tc.shift}, {.Move, tc.btn, 300, 300, false},
		})
		same := linalg.length(got.target - tc.want.target) < 1e-5 &&
			abs(got.yaw - tc.want.yaw) < 1e-5 && abs(got.pitch - tc.want.pitch) < 1e-5
		testing.expectf(t, same && clicks == 0 && k.drag == .None, "%s: got %v", tc.name, got)
	}

	for tc in ([]struct{
		slop: f32,
		btn: input.Button,
		x: f32,
		clicks: int,
	}{
		{0, .Primary, 0, 1}, {0, .Primary, 1, 0}, {4, .Primary, 3, 1}, {4, .Primary, 4, 0}, {4, .Secondary, 0, 0},
	}) {
		k := Controller{slop = tc.slop}
		seq := [3]Step{{.Down, tc.btn, 0, 0, false}, {.Move, tc.btn, tc.x, 0, false}, {.Up, tc.btn, tc.x, 0, false}}
		got, clicks := play(&k, seq[:])
		testing.expectf(t, clicks == tc.clicks, "%v: %d clicks", tc, clicks)
		if tc.btn == .Primary do testing.expect_value(t, got.yaw, 0 if tc.clicks == 1 else tc.x * ORBIT_RATE)
		k2 := Controller{slop = tc.slop}
		_, direct := play(&k2, {{.Down, tc.btn, 0, 0, false}, {.Up, tc.btn, tc.x, 0, false}})
		testing.expect_value(t, direct, tc.clicks)
	}

	// Newest press owns drag; replacing secondary look resets fly keys/timer; Escape cancels active gestures.
	k: Controller
	_, clicks := play(&k, {{.Down, .Primary, 0, 0, false}, {.Down, .Middle, 0, 0, false}, {.Up, .Primary, 0, 0, false}})
	testing.expect(t, clicks == 0 && k.drag == .Pan)
	lk := Controller{secondary_look = true}
	c := DEFAULT_CAMERA
	controller_event(&lk, &c, {kind = .Down, button = .Secondary})
	testing.expect(t, key(&lk, &c, .W))
	moved, wait := controller_tick(&lk, &c, 100)
	testing.expect(t, moved && lk.tick_ms == 100)
	controller_event(&lk, &c, {kind = .Down, button = .Middle})
	testing.expect(t, lk.drag == .Pan && lk.fly.held == {} && lk.tick_ms == 0)
	_ = key(&lk, &c, .W, .Key_Up)
	controller_event(&lk, &c, {kind = .Up, button = .Middle})
	controller_event(&lk, &c, {kind = .Down, button = .Secondary})
	moved, wait = controller_tick(&lk, &c, 200)
	testing.expect(t, !moved && wait == -1 && lk.fly.held == {})
	testing.expect(t, key(&lk, &c, .W))
	used, _ := controller_event(&lk, &c, {kind = .Key_Down, key = .Escape})
	testing.expect(t, used && lk.drag == .None && lk.fly.held == {} && lk.tick_ms == 0)
	used, _ = controller_event(&lk, &c, {kind = .Key_Down, key = .Escape})
	testing.expect(t, !used)
}

@(test)
controller_keys_modes_and_bad_input :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	k: Controller
	c := DEFAULT_CAMERA
	controller_event(&k, &c, {kind = .Scroll, dy = 1})
	testing.expect(t, abs(c.distance - 3 * math.exp(f32(-WHEEL_ZOOM))) < 1e-5)
	kept := c
	controller_event(&k, &c, {kind = .Scroll, dy = nan})
	testing.expect(t, c == kept && key(&k, &c, .Right) && key(&k, &c, .Up))
	testing.expect_value(t, [2]f32{c.yaw, c.pitch}, [2]f32{KEY_ORBIT, -KEY_ORBIT})
	testing.expect(t, !key(&k, &c, .W) && !key(&k, &c, .Right, .Key_Up))
	used, _ := controller_event(&k, &c, {kind = .Key_Down, key = .Left, alt = true})
	testing.expect(t, !used)
	sl := Controller{secondary_look = true}
	sc := DEFAULT_CAMERA
	controller_event(&sl, &sc, {kind = .Down, button = .Secondary})
	testing.expect(t, key(&sl, &sc, .E))
	key(&sl, &sc, .Right)
	moved, wait := controller_tick(&sl, &sc, 1)
	testing.expect(t, sc.yaw == KEY_ORBIT && moved && sc.target.y > 0)
	controller_event(&sl, &sc, {kind = .Up, button = .Secondary})
	testing.expect(t, sl.fly.held == {} && sl.drag == .None)
	controller_set_mode(&k, &c, .Top)
	c.target = {}
	key(&k, &c, .Right)
	key(&k, &c, .Up)
	testing.expect(t, c.target.x > 0 && c.target.y == 0 && c.target.z < 0)
	pose := Camera{{1, 2, 3}, 0.7, 0.4, 9, 0.8, .Perspective}
	mk := Controller{}
	mc := pose
	controller_set_mode(&mk, &mc, .Top)
	testing.expect_value(t, [2]f32{mc.yaw, mc.pitch}, [2]f32{0, PITCH_LIMIT})
	controller_set_mode(&mk, &mc, .Top)
	controller_set_mode(&mk, &mc, .Fly)
	testing.expect_value(t, mc, pose)
	mc.pitch = PITCH_LIMIT
	controller_set_mode(&mk, &mc, .Top)
	controller_set_mode(&mk, &mc, .Orbit)
	testing.expect_value(t, [2]f32{mc.yaw, mc.pitch}, [2]f32{HOME_YAW, HOME_PITCH})
	mc.projection = .Orthographic
	controller_set_mode(&mk, &mc, .Top)
	testing.expect_value(t, mc.pitch, f32(ORTHO_PITCH_LIMIT))
	fk := Controller{mode = .Fly}
	fc := DEFAULT_CAMERA
	dist := fc.distance
	controller_event(&fk, &fc, {kind = .Scroll, dy = 1})
	testing.expect(t, fc.distance == dist && fk.fly.speed == fly_speed_wheel(FLY_SPEED, 1))
	fk.fly.speed = inf
	controller_event(&fk, &fc, {kind = .Scroll, dy = -1000})
	testing.expect_value(t, fk.fly.speed, fly_speed_wheel(FLY_SPEED, -1000))
	fk.fly = {speed = FLY_SPEED}
	moved, wait = controller_tick(&fk, &fc, 1000)
	testing.expect(t, !moved && wait == -1 && key(&fk, &fc, .W) && key(&fk, &fc, .Right))
	testing.expect_value(t, fk.fly.held, bit_set[Fly_Key]{.Forward, .Right})
	moved, wait = controller_tick(&fk, &fc, 1000)
	first := f32(FLY_SPEED * FLY_TICK_MS / 1000)
	testing.expect(t, moved && wait == FLY_TICK_MS && linalg.length(fc.target - {first, 0, -first}) < 1e-5)
	moved, _ = controller_tick(&fk, &fc, 1000)
	testing.expect(t, !moved)
	fc.target = {}
	controller_tick(&fk, &fc, 1100)
	testing.expect(t, linalg.length(fc.target - {1.2, 0, -1.2}) < 1e-4)
	key(&fk, &fc, .W, .Key_Up)
	key(&fk, &fc, .Right, .Key_Up)
	_, wait = controller_tick(&fk, &fc, 1200)
	testing.expect(t, wait == -1 && fk.tick_ms == 0)
	key(&fk, &fc, .W)
	controller_event(&fk, &fc, {kind = .Blur})
	testing.expect_value(t, fk.fly, Fly{speed = FLY_SPEED})
	for mode in Mode {
		bk, bc := Controller{mode = mode}, Camera{}
		controller_event(&bk, &bc, {kind = .Scroll})
		testing.expect_value(t, bc.distance, DEFAULT_CAMERA.distance)
		saved := bc
		bad_evs := [3]input.Event{
			{kind = .Down, x = nan, y = 5}, {kind = .Move, x = 10, y = nan}, {kind = .Move, x = inf, y = 0},
		}
		for ev in bad_evs do controller_event(&bk, &bc, ev)
		testing.expect_value(t, bc, saved)
	}
}
