// Free flight on the orbit Camera. The eye stays target + offset, so a mode change keeps the pose.
package viewport

import "core:math"

FLY_FAST :: 4 // speed factor while fast
FLY_DT_MAX :: 0.25 // seconds; a stalled frame does not teleport the camera
FLY_LOOK :: 0.25 * math.RAD_PER_DEG // radians per dragged pixel
FLY_SPEED :: 12 // units per second when nothing sets one

Fly_Key :: enum u8 {Forward, Back, Left, Right, Up, Down}

Fly :: struct {
	held:  bit_set[Fly_Key],
	fast:  bool,
	speed: f32, // units per second
}

// A speed that crosses the bounds in a few seconds. Invalid bounds give FLY_SPEED.
fly_speed_for :: proc(b: Bounds) -> f32 {
	_, radius, ok := bounds_center_radius(b)
	return f32(clamp(radius * 0.25, 2, 400)) if ok else FLY_SPEED
}

fly_speed_wheel :: proc(speed, steps: f32) -> f32 {
	if !finite(speed) do return FLY_SPEED
	if !finite(steps) do return speed
	return clamp(speed * math.exp(steps * 0.24), 0.5, 2000)
}

// Turns about the eye: the target moves so the eye stays where it is.
fly_look :: proc(c: ^Camera, dx, dy: f32) {
	if !finite(dx) || !finite(dy) do return
	c^ = sanitize(c^)
	eye := c.target + camera_offset(c^)
	orbit(c, -dx * FLY_LOOK, dy * FLY_LOOK)
	c.target = eye - camera_offset(c^)
}

// Moves the target, and the eye with it, by the held keys. Forward follows pitch, right is level, up is world Y.
// The sum is not normalized. Returns false when the move is zero or not finite.
fly_step :: proc(c: ^Camera, f: Fly, dt: f32) -> bool {
	step := f.speed * clamp(dt, 0, FLY_DT_MAX) * (FLY_FAST if f.fast else 1)
	if !finite(dt) || !finite(step) do return false
	c^ = sanitize(c^)
	axis :: proc(f: Fly, plus, minus: Fly_Key) -> f32 { return f32(int(plus in f.held) - int(minus in f.held)) }
	move := -camera_offset(c^) / c.distance * axis(f, .Forward, .Back)
	move += camera_right(c^) * axis(f, .Right, .Left)
	move.y += axis(f, .Up, .Down)
	move *= step
	if move == {} do return false
	move_target(c, move)
	return true
}
