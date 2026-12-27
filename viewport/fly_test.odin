package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"

@(test)
fly_step_table :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	cases := []struct {
		yaw, pitch: f32,
		held:       bit_set[Fly_Key],
		fast:       bool,
		speed, dt:  f32,
		want:       [3]f32,
	}{
		{0, 0, {.Forward}, false, 2, 0.1, {0, 0, -0.2}},
		{0, 0, {.Forward}, true, 2, 0.1, {0, 0, -0.8}},
		{0, 0, {.Forward, .Back}, false, 2, 0.1, {}},
		{0, 0, {.Forward, .Right}, false, 2, 0.1, {0.2, 0, -0.2}},
		{0, 0, {.Left}, false, 2, 0.1, {-0.2, 0, 0}},
		{0, 0, {.Up}, false, 2, 0.1, {0, 0.2, 0}},
		{0, 0.5, {.Forward}, false, 2, 0.1, {0, -0.0958851, -0.1755165}},
		{0, 0.5, {.Right}, false, 2, 0.1, {0.2, 0, 0}}, // right stays level
		{0.3, 0, {.Forward}, false, 2, 0.1, {-0.0591040, 0, -0.1910673}},
		{0.3, 0, {.Left}, false, 2, 0.1, {-0.1910673, 0, 0.0591040}},
		{0.3, 0.5, {.Forward}, false, 2, 0.1, {-0.0518687, -0.0958851, -0.1676774}},
		{0, 0, {.Forward}, false, 2, 10, {0, 0, -0.5}}, // dt is capped
		{0, 0, {.Forward}, false, 2, -1, {}},
		{0, 0, {.Forward}, false, 2, nan, {}},
		{0, 0, {.Forward}, false, nan, 0.1, {}},
		{0, 0, {.Forward}, true, max(f32), 0.25, {0, 0, -max(f32)}}, // clamped to TARGET_MAX below
		{0, 0, {.Forward}, true, math.inf_f32(1), 0.1, {}},
	}
	for c in cases {
		cam := Camera{distance = 3, yaw = c.yaw, pitch = c.pitch, fov_y = 0.8}
		moved := fly_step(&cam, Fly{held = c.held, fast = c.fast, speed = c.speed}, c.dt)
		testing.expect_value(t, moved, c.want != {})
		want := linalg.clamp(c.want, -TARGET_MAX, TARGET_MAX)
		testing.expectf(t, linalg.length(cam.target - want) < 1e-5, "%v: got %v", c, cam.target)
	}
}

@(test)
fly_speed_table :: proc(t: ^testing.T) {
	box :: proc(half: f32) -> Bounds {return {{-half, 0, 0}, {half, 0, 0}}}
	cases := []struct {
		bounds:              Bounds,
		wheel, base, scaled: f32,
	}{
		{box(0), 0, 2, 2},
		{box(1e6), 0, 400, 400},
		{box(40), 1, 10, 12.7124915},
		{box(40), 1e6, 10, 2000},
		{box(40), -1e6, 10, 0.5},
		{box(40), math.nan_f32(), 10, 10},
		{box(math.inf_f32(1)), 0, FLY_SPEED, FLY_SPEED},
	}
	for c in cases {
		speed := fly_speed_for(c.bounds)
		testing.expect_value(t, speed, c.base)
		got := fly_speed_wheel(speed, c.wheel)
		testing.expectf(t, abs(got - c.scaled) < 1e-4, "%v: got %v", c, got)
	}
	for bad in ([3]f32{math.nan_f32(), math.inf_f32(1), math.inf_f32(-1)}) {
		testing.expect_value(t, fly_speed_wheel(bad, -100), f32(FLY_SPEED))
	}
}

@(test)
fly_look_turns_about_eye :: proc(t: ^testing.T) {
	cam := Camera{target = {1, 2, 3}, yaw = 0.3, pitch = 0.2, distance = 5, fov_y = 0.8}
	eye := camera_frame(cam).eye
	fly_look(&cam, 40, -20)
	testing.expect(t, linalg.length(camera_frame(cam).eye - eye) < 1e-3)
	testing.expect(t, abs(cam.yaw - (0.3 - 10 * math.RAD_PER_DEG)) < 1e-5)
	testing.expect(t, abs(cam.pitch - (0.2 - 5 * math.RAD_PER_DEG)) < 1e-5)

	// Dragging right turns the view right: forward gains a component along the level right vector.
	flat := Camera{distance = 3, fov_y = 0.8}
	fly_look(&flat, 40, 0)
	testing.expect(t, (flat.target - camera_frame(flat).eye).x > 0)

	fly_look(&cam, 0, 1000)
	testing.expect_value(t, cam.pitch, f32(PITCH_LIMIT))
	kept := cam
	fly_look(&cam, math.nan_f32(), 0)
	testing.expect_value(t, cam, kept)
}
