// Orbit camera. Pure math: no Vulkan, no threads.
package viewport

import "base:intrinsics"
import "core:math"
import "core:math/linalg"

Projection :: enum u8 {
	Perspective,
	Orthographic, // spans the height that fov_y covers at the target, so a switch keeps the target's scale
}

Camera :: struct {
	target:     [3]f32,
	yaw, pitch: f32, // radians; orbit clamps pitch to pitch_limit
	distance:   f32,
	fov_y:      f32, // radians
	projection: Projection,
}

DEFAULT_CAMERA :: Camera{distance = 3, fov_y = 0.8}

PITCH_LIMIT :: 1.55 // perspective
ORTHO_PITCH_LIMIT :: 1.5707 // straight down to within 1e-4 radians; a full PI/2 would lose the up direction in f32
DISTANCE_MIN :: 1e-6
DISTANCE_MAX :: 1e12
TARGET_MAX :: 1e12 // per component; sanitize clamps larger targets
ASPECT_MIN :: 1e-3
ASPECT_MAX :: 1e3
FOV_MIN :: 1e-3
PAN_SCALE :: 0.0015 // world units per pixel, per unit of distance
ORTHO_DEPTH :: 1000 // orthographic clip planes sit this many distances before and behind the eye

// A camera as eye, target and clip planes, for renderers that build their own matrices.
Frame :: struct {
	eye, target, up:  [3]f32,
	fov_y, near, far: f32,
	ortho_height:     f32, // world height of an orthographic view; 0 means perspective
}

@(private) finite :: proc(x: $T) -> bool where intrinsics.type_is_float(T) { return x - x == 0 }
@(private) finite3 :: proc(v: [3]$T) -> bool where intrinsics.type_is_float(T) { return finite(v.x) && finite(v.y) && finite(v.z) }
@(private) fov_valid :: proc(fov: f32) -> bool { return fov >= FOV_MIN && fov <= math.PI - FOV_MIN }
@(private) safe_aspect :: proc(aspect: f32) -> f32 { return clamp(aspect, ASPECT_MIN, ASPECT_MAX) if finite(aspect) && aspect > 0 else 1 }
pitch_limit :: proc(p: Projection) -> f32 { return ORTHO_PITCH_LIMIT if p == .Orthographic else PITCH_LIMIT }

@(private) bounds_center_radius_raw :: proc(b: Bounds) -> (center: [3]f64, radius: f64, inverted: bool, ok: bool) {
	if !finite3(b.min) || !finite3(b.max) do return
	sq: f64
	for i in 0 ..< 3 {
		lo, hi := f64(b.min[i]), f64(b.max[i])
		half := (hi - lo) * 0.5
		if half < 0 do inverted = true
		center[i] = (lo + hi) * 0.5
		sq += half * half
	}
	return center, math.sqrt(sq), inverted, true
}

// Centers on the box and backs off so its bounding sphere fits the vertical fov. Returns DEFAULT_CAMERA for
// zero-size or non-finite bounds, an invalid fov, or a distance or center outside the range sanitize keeps.
// The fit is vertical only: at aspect < 1 the sides of the sphere leave the frame. fit_bounds handles those.
frame_bounds :: proc(b: Bounds, fov_y: f32 = 0.8) -> Camera {
	if !fov_valid(fov_y) do return DEFAULT_CAMERA
	center, radius, _, ok := bounds_center_radius_raw(b)
	if !ok || !(radius > 0) do return DEFAULT_CAMERA
	distance := f32(radius / math.sin(f64(fov_y) * 0.5))
	if !(distance >= DISTANCE_MIN && distance <= DISTANCE_MAX) do return DEFAULT_CAMERA
	target := linalg.array_cast(center, f32)
	for c in target do if !finite(c) || abs(c) > TARGET_MAX do return DEFAULT_CAMERA
	return Camera{target = target, distance = distance, fov_y = fov_y}
}

@(private) bounds_center_radius :: proc(b: Bounds) -> (center: [3]f64, radius: f64, ok: bool) {
	inverted: bool
	center, radius, inverted, ok = bounds_center_radius_raw(b)
	if !ok || inverted do return {}, 0, false
	for c in center do if abs(c) > TARGET_MAX do return {}, 0, false
	return center, clamp(radius, 0.001, TARGET_MAX), true
}

// Frames bounds for a given image aspect with a 10% margin: neutral yaw and pitch, and the sphere fits both ways.
// A zero-size box frames as a sphere of radius 0.001. Invalid bounds return DEFAULT_CAMERA.
fit_bounds :: proc(b: Bounds, aspect: f32) -> Camera {
	center, radius, ok := bounds_center_radius(b)
	if !ok do return DEFAULT_CAMERA
	fov := DEFAULT_CAMERA.fov_y
	distance := f32(radius / math.sin(f64(fov) * 0.5) * 1.1 / f64(min(1, safe_aspect(aspect))))
	return sanitize(Camera{target = linalg.array_cast(center, f32), distance = distance, fov_y = fov})
}

// Accepts a frame whose look-at basis is finite and not degenerate.
valid_frame :: proc(f: Frame) -> bool {
	if !finite3(f.eye) || !finite3(f.target) || !finite3(f.up) do return false
	if !finite(f.near) || !finite(f.far) || !finite(f.ortho_height) do return false
	if f.eye == f.target || f.near >= f.far || f.ortho_height < 0 do return false
	if f.ortho_height == 0 && !(f.near > 0 && f.fov_y > 0 && f.fov_y < math.PI) do return false
	side := linalg.length(linalg.cross(linalg.normalize(f.target - f.eye), f.up))
	return finite(side) && side != 0
}

// Horizontal up vector for a view along the y axis: the limit of the camera's up as pitch reaches the pole.
@(private) pole_up :: proc(s: Camera) -> [3]f32 {
	sgn: f32 = -1 if s.pitch < 0 else 1
	return {-math.sin(s.yaw) * sgn, 0, -math.cos(s.yaw) * sgn}
}

@(private) camera_frame_from_sanitized :: proc(s: Camera, offset: [3]f32) -> Frame {
	f := Frame{eye = s.target + offset, target = s.target, up = {0, 1, 0}, fov_y = s.fov_y, near = s.distance * 0.01, far = s.distance * 100}
	if s.projection == .Orthographic {
		f.ortho_height = 2 * s.distance * math.tan(s.fov_y * 0.5)
		f.near, f.far = -ORTHO_DEPTH * s.distance, ORTHO_DEPTH * s.distance
		if abs(s.pitch) > PITCH_LIMIT do f.up = pole_up(s)
	}
	return f
}

// The camera's pose with clip planes that hold the whole bounds. d is the distance, r the bounds radius and z the
// view depth of the bounds center: far = max(d + 4r, z + r) and near = min(d - 2r, z - r), which perspective floors
// at 0.0001 * far. Invalid bounds keep camera_frame's planes. A frame that valid_frame rejects gets the smallest
// repair. Returns a zero Frame, which must not be rendered, only when no repair works.
bounds_frame :: proc(c: Camera, b: Bounds) -> Frame {
	s := sanitize(c)
	offset := camera_offset(s)
	f := camera_frame_from_sanitized(s, offset)
	if center, radius, ok := bounds_center_radius(b); ok {
		d := f64(s.distance)
		depth := d - linalg.dot(center - linalg.array_cast(s.target, f64), linalg.array_cast(offset, f64)) / d
		near := min(d - 2 * radius, depth - radius)
		f.far = f32(max(d + 4 * radius, depth + radius))
		f.near = f32(near if s.projection == .Orthographic else max(near, 0.0001 * f64(f.far)))
	}
	if valid_frame(f) do return f
	return repair_frame(f, s, offset)
}

// Smallest repairs, in order: an eye that rounded onto the target moves one ulp along its dominant offset axis; a
// far plane that rounded onto near steps one ulp out; a view still parallel to +y takes the pole up vector.
@(private) repair_frame :: proc(base: Frame, s: Camera, offset: [3]f32) -> Frame {
	f := base
	if f.eye == f.target {
		axis := 0
		for i in 1 ..< 3 do if abs(offset[i]) > abs(offset[axis]) do axis = i
		toward := math.inf_f32(1) if offset[axis] > 0 else math.inf_f32(-1)
		f.eye[axis] = math.nextafter(f.eye[axis], toward)
	}
	if !(f.far > f.near) do f.far = math.nextafter(f.near, math.inf_f32(1))
	if !valid_frame(f) do f.up = pole_up(s)
	return f if valid_frame(f) else {}
}

// Pitch stops at pitch_limit so the view never flips over the pole. Non-finite deltas are ignored.
orbit :: proc(c: ^Camera, dyaw, dpitch: f32) {
	if !finite(dyaw) || !finite(dpitch) do return
	limit := pitch_limit(c.projection)
	c.yaw += dyaw
	c.pitch = clamp(c.pitch + dpitch, -limit, limit)
}

// Non-finite or non-positive factors are ignored.
zoom :: proc(c: ^Camera, factor: f32) {
	if !finite(factor) || factor <= 0 do return
	c.distance = clamp(c.distance * factor, DISTANCE_MIN, DISTANCE_MAX)
}

// Moves the target by a pointer drag in pixels, dx right and dy down, so the scene follows the pointer. Right
// follows yaw. Up is world Y, not camera up. Non-finite deltas are ignored.
pan :: proc(c: ^Camera, dx, dy: f32) {
	if !finite(dx) || !finite(dy) do return
	k := c.distance * PAN_SCALE
	move_target(c, camera_right(c^) * (-dx * k) + {0, dy * k, 0})
}

// pan for a view from above: the drag moves the target across the horizontal plane.
pan_ground :: proc(c: ^Camera, dx, dy: f32) {
	if !finite(dx) || !finite(dy) do return
	k := c.distance * PAN_SCALE
	sy, cy := math.sin(c.yaw), math.cos(c.yaw)
	move_target(c, [3]f32{cy, 0, -sy} * (-dx * k) - [3]f32{sy, 0, cy} * (dy * k))
}

// Looks straight down with -z at the top of the image. Call it again after a projection change.
top_down :: proc(c: ^Camera) { c.yaw, c.pitch = 0, pitch_limit(c.projection) }
@(private) camera_right :: proc(c: Camera) -> [3]f32 { return {math.cos(c.yaw), 0, -math.sin(c.yaw)} }
@(private) move_target :: proc(c: ^Camera, move: [3]f32) {
	c.target += move
	for &t in c.target do t = clamp(t, -TARGET_MAX, TARGET_MAX)
}

// Repairs any Camera into one view_projection can draw. A non-finite target, yaw or pitch becomes 0. A distance or
// fov that is non-finite or out of range falls back to DEFAULT_CAMERA. Everything else clamps.
sanitize :: proc(c: Camera) -> Camera {
	out := c
	for &t in out.target do t = clamp(t, -TARGET_MAX, TARGET_MAX) if finite(t) else 0
	limit := pitch_limit(c.projection)
	out.yaw = c.yaw if finite(c.yaw) else 0
	out.pitch = clamp(c.pitch, -limit, limit) if finite(c.pitch) else 0
	out.distance = clamp(c.distance, DISTANCE_MIN, DISTANCE_MAX) if finite(c.distance) && c.distance > 0 else DEFAULT_CAMERA.distance
	out.fov_y = clamp(c.fov_y, FOV_MIN, math.PI - FOV_MIN) if c.fov_y > 0 && c.fov_y < math.PI else DEFAULT_CAMERA.fov_y
	return out
}

@(private) camera_offset :: proc(s: Camera) -> [3]f32 {
	cp := math.cos(s.pitch)
	return s.distance * [3]f32{cp * math.sin(s.yaw), math.sin(s.pitch), cp * math.cos(s.yaw)}
}

// The world-space frame that view_projection draws.
camera_frame :: proc(c: Camera) -> Frame {
	s := sanitize(c)
	return camera_frame_from_sanitized(s, camera_offset(s))
}

// Vulkan clip space: +y down, depth 0..1. Sanitizes the camera. An aspect that is non-finite or <= 0 counts as 1.
// The view is built around the target, so a large target does not collapse the eye onto it.
view_projection :: proc(c: Camera, aspect: f32) -> matrix[4, 4]f32 {
	s := sanitize(c)
	offset := camera_offset(s)
	f := camera_frame_from_sanitized(s, offset)
	a := safe_aspect(aspect)
	view := linalg.matrix4_look_at_f32(offset, {}, f.up) * linalg.matrix4_translate_f32(-f.target)

	proj: matrix[4, 4]f32
	ortho := s.projection == .Orthographic
	g := 2 / f.ortho_height if ortho else 1 / math.tan(f.fov_y * 0.5)
	proj[0, 0], proj[1, 1] = g / a, -g
	if ortho {
		proj[2, 2], proj[2, 3], proj[3, 3] = 1 / (f.near - f.far), f.near / (f.near - f.far), 1
	} else {
		proj[2, 2], proj[2, 3], proj[3, 2] = f.far / (f.near - f.far), f.near * f.far / (f.near - f.far), -1
	}
	return proj * view
}
