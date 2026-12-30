package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"

@(test)
fly_step_speed_and_look :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	for c in ([]struct{
		yaw, pitch: f32,
		held: bit_set[Fly_Key],
		fast: bool,
		speed, dt: f32,
		want: [3]f32,
	}{
		{0, 0, {.Forward}, false, 2, 0.1, {0, 0, -0.2}}, {0, 0, {.Forward}, true, 2, 0.1, {0, 0, -0.8}},
		{0, 0, {.Forward, .Back}, false, 2, 0.1, {}}, {0, 0, {.Forward, .Right}, false, 2, 0.1, {0.2, 0, -0.2}},
		{0, 0, {.Left}, false, 2, 0.1, {-0.2, 0, 0}}, {0, 0, {.Up}, false, 2, 0.1, {0, 0.2, 0}},
		{0, 0.5, {.Forward}, false, 2, 0.1, {0, -0.0958851, -0.1755165}},
		{0, 0.5, {.Right}, false, 2, 0.1, {0.2, 0, 0}},
		{0.3, 0, {.Forward}, false, 2, 0.1, {-0.0591040, 0, -0.1910673}},
		{0.3, 0, {.Left}, false, 2, 0.1, {-0.1910673, 0, 0.0591040}},
		{0.3, 0.5, {.Forward}, false, 2, 0.1, {-0.0518687, -0.0958851, -0.1676774}},
		{0, 0, {.Forward}, false, 2, 10, {0, 0, -0.5}}, {0, 0, {.Forward}, false, 2, -1, {}},
		{0, 0, {.Forward}, false, 2, nan, {}}, {0, 0, {.Forward}, false, nan, 0.1, {}},
		{0, 0, {.Forward}, true, max(f32), 0.25, {0, 0, -max(f32)}}, {0, 0, {.Forward}, true, inf, 0.1, {}},
	}) {
		cam := Camera{distance = 3, yaw = c.yaw, pitch = c.pitch, fov_y = 0.8}
		moved := fly_step(&cam, Fly{held = c.held, fast = c.fast, speed = c.speed}, c.dt)
		want := linalg.clamp(c.want, -TARGET_MAX, TARGET_MAX)
		testing.expectf(t, moved == (c.want != {}) && linalg.length(cam.target - want) < 1e-5, "%v: %v", c, cam.target)
	}
	for c in ([]struct{half, wheel, base, scaled: f32}{
		{0, 0, 2, 2}, {1e6, 0, 400, 400}, {40, 1, 10, 12.7124915}, {40, 1e6, 10, 2000},
		{40, -1e6, 10, 0.5}, {40, nan, 10, 10}, {inf, 0, FLY_SPEED, FLY_SPEED},
	}) {
		speed := fly_speed_for({{-c.half, 0, 0}, {c.half, 0, 0}})
		testing.expect(t, speed == c.base && abs(fly_speed_wheel(speed, c.wheel) - c.scaled) < 1e-4)
	}
	for bad in ([3]f32{nan, inf, -inf}) do testing.expect_value(t, fly_speed_wheel(bad, -100), f32(FLY_SPEED))

	cam := Camera{target = {1, 2, 3}, yaw = 0.3, pitch = 0.2, distance = 5, fov_y = 0.8}
	eye := camera_frame(cam).eye
	fly_look(&cam, 40, -20)
	testing.expect(t, linalg.length(camera_frame(cam).eye - eye) < 1e-3)
	testing.expect(t, abs(cam.yaw - (0.3 - 10 * math.RAD_PER_DEG)) < 1e-5)
	testing.expect(t, abs(cam.pitch - (0.2 - 5 * math.RAD_PER_DEG)) < 1e-5)
	flat := Camera{distance = 3, fov_y = 0.8}
	fly_look(&flat, 40, 0)
	testing.expect(t, (flat.target - camera_frame(flat).eye).x > 0)
	fly_look(&cam, 0, 1000)
	testing.expect_value(t, cam.pitch, f32(PITCH_LIMIT))
	kept := cam
	fly_look(&cam, nan, 0)
	testing.expect_value(t, cam, kept)
}
