package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"
import "bifrost:input"

@(private = "file")
Step :: struct {
	kind:   input.Kind,
	button: input.Button,
	x, y:   f32,
	shift:  bool,
}

// Plays pointer steps and returns the camera and how many clicks came out.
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
controller_drags :: proc(t: ^testing.T) {
	turned, panned, looked, grounded := DEFAULT_CAMERA, DEFAULT_CAMERA, DEFAULT_CAMERA, DEFAULT_CAMERA
	orbit(&turned, 10 * ORBIT_RATE, 20 * ORBIT_RATE)
	pan(&panned, 10, 20)
	fly_look(&looked, 10, 20)
	top_down(&grounded)
	pan_ground(&grounded, 10, 20)

	Case :: struct {
		name:           string,
		mode:           Mode,
		secondary_look: bool,
		button:         input.Button,
		shift:          bool,
		want:           Camera,
	}
	cases := [?]Case{
		{"primary turns", .Orbit, false, .Primary, false, turned},
		{"shift pans", .Orbit, false, .Primary, true, panned},
		{"secondary pans", .Orbit, false, .Secondary, false, panned},
		{"middle pans", .Orbit, true, .Middle, false, panned},
		{"secondary looks", .Orbit, true, .Secondary, false, looked},
		{"fly looks", .Fly, false, .Primary, false, looked},
		{"fly looks with secondary", .Fly, false, .Secondary, false, looked},
		{"top pans the ground", .Top, false, .Primary, false, grounded},
		{"top ignores secondary_look", .Top, true, .Secondary, false, grounded},
	}
	for tc in cases {
		k := Controller{mode = tc.mode, secondary_look = tc.secondary_look}
		got, clicks := play(&k, {
			{.Move, tc.button, 90, 90, false}, // hover before the press does nothing
			{.Down, tc.button, 100, 100, tc.shift},
			{.Move, tc.button, 110, 120, tc.shift},
			{.Up, tc.button, 110, 120, tc.shift},
			{.Move, tc.button, 300, 300, false}, // hover after the release does nothing
		})
		same := linalg.length(got.target - tc.want.target) < 1e-5 && abs(got.yaw - tc.want.yaw) < 1e-5 && abs(got.pitch - tc.want.pitch) < 1e-5
		testing.expectf(t, same, "%s: got %v, want %v", tc.name, got, tc.want)
		testing.expect_value(t, clicks, 0)
		testing.expect_value(t, k.drag, Drag.None)
	}
}

@(test)
controller_click_needs_a_still_press :: proc(t: ^testing.T) {
	Case :: struct {
		slop:   f32,
		button: input.Button,
		x:      f32,
		clicks: int,
	}
	for tc in ([?]Case{{0, .Primary, 0, 1}, {0, .Primary, 1, 0}, {4, .Primary, 3, 1}, {4, .Primary, 4, 0}, {4, .Secondary, 0, 0}}) {
		k := Controller{slop = tc.slop}
		got, clicks := play(&k, {{.Down, tc.button, 0, 0, false}, {.Move, tc.button, tc.x, 0, false}, {.Up, tc.button, tc.x, 0, false}})
		testing.expectf(t, clicks == tc.clicks, "%v: %d clicks", tc, clicks)
		// A drag that leaves the slop keeps the distance covered inside it.
		if tc.button == .Primary do testing.expect_value(t, got.yaw, 0 if tc.clicks == 1 else tc.x * ORBIT_RATE)
		// Release past slop without a preceding Move is not a click either.
		k2 := Controller{slop = tc.slop}
		_, direct := play(&k2, {{.Down, tc.button, 0, 0, false}, {.Up, tc.button, tc.x, 0, false}})
		testing.expectf(t, direct == tc.clicks, "%v direct release: %d clicks", tc, direct)
	}
}

// Replacing secondary look with another button clears fly keys and timer; Escape cancels active gestures directly.
@(test)
controller_replace_look_and_escape_cancel :: proc(t: ^testing.T) {
	k := Controller{secondary_look = true}
	c := DEFAULT_CAMERA
	controller_event(&k, &c, {kind = .Down, button = .Secondary})
	testing.expect(t, key(&k, &c, .W))
	moved, _ := controller_tick(&k, &c, 100)
	testing.expect(t, moved && k.tick_ms == 100)
	// Middle press takes over: fly keys and timer must reset even if W releases during pan.
	controller_event(&k, &c, {kind = .Down, button = .Middle})
	testing.expect(t, k.drag == .Pan && k.fly.held == {} && k.tick_ms == 0)
	_ = key(&k, &c, .W, .Key_Up)
	controller_event(&k, &c, {kind = .Up, button = .Middle})
	controller_event(&k, &c, {kind = .Down, button = .Secondary})
	wait: f64
	moved, wait = controller_tick(&k, &c, 200)
	testing.expect(t, !moved && wait == -1 && k.fly.held == {})
	// Direct Escape cancels active drag and fly keys without needing a synthetic Blur.
	testing.expect(t, key(&k, &c, .W))
	used, _ := controller_event(&k, &c, {kind = .Key_Down, key = .Escape})
	testing.expect(t, used && k.drag == .None && k.fly.held == {} && k.tick_ms == 0)
	used, _ = controller_event(&k, &c, {kind = .Key_Down, key = .Escape})
	testing.expect(t, !used)
}

// The drag belongs to the newest press. The other button's release neither ends it nor clicks.
@(test)
controller_second_button_takes_over :: proc(t: ^testing.T) {
	k: Controller
	_, clicks := play(&k, {{.Down, .Primary, 0, 0, false}, {.Down, .Middle, 0, 0, false}, {.Up, .Primary, 0, 0, false}})
	testing.expect_value(t, clicks, 0)
	testing.expect_value(t, k.drag, Drag.Pan)
}

@(test)
controller_wheel_and_keys :: proc(t: ^testing.T) {
	k: Controller
	c := DEFAULT_CAMERA
	controller_event(&k, &c, {kind = .Scroll, dy = 1})
	testing.expect(t, abs(c.distance - 3 * math.exp(f32(-WHEEL_ZOOM))) < 1e-5)
	kept := c
	controller_event(&k, &c, {kind = .Scroll, dy = math.nan_f32()})
	testing.expect_value(t, c, kept)

	testing.expect(t, key(&k, &c, .Right))
	testing.expect(t, key(&k, &c, .Up))
	testing.expect_value(t, [2]f32{c.yaw, c.pitch}, [2]f32{KEY_ORBIT, -KEY_ORBIT})
	testing.expect(t, !key(&k, &c, .W)) // no flight outside Fly
	testing.expect(t, !key(&k, &c, .Right, .Key_Up))
	used, _ := controller_event(&k, &c, {kind = .Key_Down, key = .Left, alt = true})
	testing.expect(t, !used)

	// Top: arrows move the view over the ground. Right is +x, up is -z.
	controller_set_mode(&k, &c, .Top)
	c.target = {}
	key(&k, &c, .Right)
	key(&k, &c, .Up)
	testing.expect(t, c.target.x > 0 && c.target.y == 0 && c.target.z < 0)

	controller_set_mode(&k, &c, .Fly)
	distance := c.distance
	controller_event(&k, &c, {kind = .Scroll, dy = 1})
	testing.expect_value(t, c.distance, distance)
	testing.expect_value(t, k.fly.speed, fly_speed_wheel(FLY_SPEED, 1))
	k.fly.speed = math.inf_f32(1)
	controller_event(&k, &c, {kind = .Scroll, dy = -1000})
	testing.expect_value(t, k.fly.speed, fly_speed_wheel(FLY_SPEED, -1000))
}

@(test)
controller_fly_keys_and_tick :: proc(t: ^testing.T) {
	k := Controller{mode = .Fly}
	c := DEFAULT_CAMERA
	moved, wait := controller_tick(&k, &c, 1000)
	testing.expect(t, !moved && wait == -1)

	testing.expect(t, key(&k, &c, .W))
	testing.expect(t, key(&k, &c, .Right)) // arrows fly too
	testing.expect_value(t, k.fly.held, bit_set[Fly_Key]{.Forward, .Right})
	moved, wait = controller_tick(&k, &c, 1000)
	testing.expect(t, moved && wait == FLY_TICK_MS)
	first := f32(FLY_SPEED * FLY_TICK_MS / 1000)
	testing.expect(t, linalg.length(c.target - {first, 0, -first}) < 1e-5)
	moved, _ = controller_tick(&k, &c, 1000) // no time passed
	testing.expect(t, !moved)
	c.target = {}
	controller_tick(&k, &c, 1100)
	testing.expect(t, linalg.length(c.target - {1.2, 0, -1.2}) < 1e-4)

	key(&k, &c, .W, .Key_Up)
	key(&k, &c, .Right, .Key_Up)
	_, wait = controller_tick(&k, &c, 1200)
	testing.expect(t, wait == -1 && k.tick_ms == 0)

	key(&k, &c, .W)
	controller_event(&k, &c, {kind = .Blur})
	testing.expect_value(t, k.fly, Fly{})
}

// In Orbit mode the keys fly only while the look drag is held, and arrows keep turning.
@(test)
controller_secondary_look_flies_until_release :: proc(t: ^testing.T) {
	k := Controller{secondary_look = true}
	c := DEFAULT_CAMERA
	controller_event(&k, &c, {kind = .Down, button = .Secondary})
	testing.expect(t, key(&k, &c, .E))
	key(&k, &c, .Right)
	testing.expect_value(t, c.yaw, f32(KEY_ORBIT))
	moved, _ := controller_tick(&k, &c, 1)
	testing.expect(t, moved && c.target.y > 0)
	controller_event(&k, &c, {kind = .Up, button = .Secondary})
	testing.expect(t, k.fly.held == {} && k.drag == .None)
}

@(test)
controller_top_saves_and_restores_pose :: proc(t: ^testing.T) {
	k: Controller
	c := Camera{target = {1, 2, 3}, yaw = 0.7, pitch = 0.4, distance = 9, fov_y = 0.8}
	before := c
	controller_set_mode(&k, &c, .Top)
	testing.expect_value(t, [2]f32{c.yaw, c.pitch}, [2]f32{0, PITCH_LIMIT})
	controller_set_mode(&k, &c, .Top) // must not save the top pose
	controller_set_mode(&k, &c, .Fly)
	testing.expect_value(t, c, before)

	// A pose saved at the pole would look like Top still being on.
	c.pitch = PITCH_LIMIT
	controller_set_mode(&k, &c, .Top)
	controller_set_mode(&k, &c, .Orbit)
	testing.expect_value(t, [2]f32{c.yaw, c.pitch}, [2]f32{HOME_YAW, HOME_PITCH})

	c.projection = .Orthographic
	controller_set_mode(&k, &c, .Top)
	testing.expect_value(t, c.pitch, f32(ORTHO_PITCH_LIMIT))
}

@(test)
controller_survives_bad_input :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	for mode in Mode {
		k := Controller{mode = mode}
		c: Camera // zero value: a zoom on distance 0 must not stick at DISTANCE_MIN
		controller_event(&k, &c, {kind = .Scroll})
		testing.expect_value(t, c.distance, DEFAULT_CAMERA.distance)
		kept := c
		controller_event(&k, &c, {kind = .Down, x = nan, y = 5})
		controller_event(&k, &c, {kind = .Move, x = 10, y = nan})
		controller_event(&k, &c, {kind = .Move, x = math.inf_f32(1), y = 0})
		testing.expect_value(t, c, kept)
	}
}
