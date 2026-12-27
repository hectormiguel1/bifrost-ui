package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"

@(private="file")
cam_near :: proc(a, b: f32) -> bool {
	return math.abs(a - b) < 1e-4
}

// Projects a world point to normalized device coordinates (w divided out).
@(private="file")
ndc :: proc(vp: matrix[4, 4]f32, p: [3]f32) -> [3]f32 {
	c := vp * [4]f32{p.x, p.y, p.z, 1}
	return {c.x / c.w, c.y / c.w, c.z / c.w}
}

@(test)
frame_bounds_fits_sphere :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	cam := frame_bounds(b, 0.8)
	radius := math.sqrt(f32(3))
	testing.expect(t, cam_near(cam.target.x, 0) && cam_near(cam.target.y, 0) && cam_near(cam.target.z, 0))
	testing.expect(t, cam_near(cam.distance, radius / math.sin(f32(0.4))))
	testing.expect_value(t, cam.fov_y, f32(0.8))

	// The top of the sphere sits at cos(fov/2) of the half-height: the sphere fits vertically.
	vp := view_projection(cam, 1)
	top := ndc(vp, cam.target + {0, radius, 0})
	testing.expect(t, cam_near(math.abs(top.y), math.cos(f32(0.4))))
	center := ndc(vp, cam.target)
	testing.expect(t, cam_near(center.x, 0) && cam_near(center.y, 0))
	testing.expect(t, center.z > 0 && center.z < 1)
}

@(test)
frame_bounds_degenerate_uses_default :: proc(t: ^testing.T) {
	inf := math.inf_f32(1)
	nan := math.nan_f32()
	testing.expect_value(t, frame_bounds({min = {1, 2, 3}, max = {1, 2, 3}}), DEFAULT_CAMERA)
	testing.expect_value(t, frame_bounds({min = {nan, 0, 0}, max = {1, 1, 1}}), DEFAULT_CAMERA)
	testing.expect_value(t, frame_bounds({min = {-inf, 0, 0}, max = {inf, 1, 1}}), DEFAULT_CAMERA)
	unit := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	testing.expect_value(t, frame_bounds(unit, 0), DEFAULT_CAMERA)
	testing.expect_value(t, frame_bounds(unit, math.PI), DEFAULT_CAMERA)
}

@(test)
frame_bounds_inverted_bounds_accepted :: proc(t: ^testing.T) {
	// Inverted bounds are accepted (squared halves make radius positive); zero-size gives DEFAULT_CAMERA (pinned above).
	b := Bounds{min = {2, 0, 0}, max = {1, 1, 1}}
	cam := frame_bounds(b, 0.8)
	testing.expect(t, cam != DEFAULT_CAMERA)
	testing.expect(t, cam_near(cam.target.x, 1.5) && cam_near(cam.target.y, 0.5) && cam_near(cam.target.z, 0.5))
	radius := math.sqrt(f32(0.75))
	testing.expect(t, cam_near(cam.distance, radius / math.sin(f32(0.4))))
}

@(test)
orbit_accumulates_and_clamps_pitch :: proc(t: ^testing.T) {
	c := DEFAULT_CAMERA
	orbit(&c, 0.5, 0.25)
	orbit(&c, 0.5, 0)
	testing.expect(t, cam_near(c.yaw, 1))
	testing.expect(t, cam_near(c.pitch, 0.25))

	orbit(&c, 0, 10)
	testing.expect_value(t, c.pitch, f32(PITCH_LIMIT))
	orbit(&c, 0, -10)
	testing.expect_value(t, c.pitch, f32(-PITCH_LIMIT))

	before := c
	orbit(&c, math.nan_f32(), 0)
	orbit(&c, 0, math.inf_f32(1))
	testing.expect_value(t, c, before)
}

@(test)
pan_moves_target_in_view_plane :: proc(t: ^testing.T) {
	cases := [?]struct {
		yaw, dx, dy, distance: f32,
		want:                  [3]f32,
	}{
		{yaw = 0, dx = 100, dy = 0, distance = 3, want = {-0.45, 0, 0}}, // drag right: the scene follows the pointer
		{yaw = 0, dx = 0, dy = 100, distance = 3, want = {0, 0.45, 0}},
		{yaw = math.PI / 2, dx = 100, dy = 0, distance = 3, want = {0, 0, 0.45}},
		{yaw = 0, dx = 100, dy = 0, distance = 6, want = {-0.9, 0, 0}},
		{yaw = 0, dx = math.nan_f32(), dy = 0, distance = 3, want = {}},
		{yaw = 0, dx = -1000, dy = 0, distance = DISTANCE_MAX, want = {TARGET_MAX, 0, 0}},
	}
	for tc in cases {
		c := Camera{distance = tc.distance, yaw = tc.yaw}
		pan(&c, tc.dx, tc.dy)
		testing.expect(t, cam_near(c.target.x, tc.want.x) && cam_near(c.target.y, tc.want.y) && cam_near(c.target.z, tc.want.z), "pan target")
	}
}

@(test)
zoom_scales_and_clamps :: proc(t: ^testing.T) {
	c := DEFAULT_CAMERA
	zoom(&c, 0.5)
	testing.expect(t, cam_near(c.distance, 1.5))

	zoom(&c, 1e-12)
	testing.expect_value(t, c.distance, f32(DISTANCE_MIN))
	zoom(&c, 1e30)
	testing.expect_value(t, c.distance, f32(DISTANCE_MAX))

	before := c
	zoom(&c, 0)
	zoom(&c, -2)
	zoom(&c, math.nan_f32())
	zoom(&c, math.inf_f32(1))
	testing.expect_value(t, c, before)
}

@(test)
view_projection_vulkan_conventions :: proc(t: ^testing.T) {
	c := DEFAULT_CAMERA
	vp := view_projection(c, 1)

	// Default camera looks down -z from +z: +x is right, +y is up, which Vulkan clip space shows as negative y.
	up := ndc(vp, c.target + {0, 1, 0})
	right := ndc(vp, c.target + {1, 0, 0})
	testing.expect(t, up.y < 0)
	testing.expect(t, right.x > 0)

	// Doubling the aspect halves horizontal NDC for the same point.
	wide := view_projection(c, 2)
	testing.expect(t, cam_near(ndc(wide, c.target + {1, 0, 0}).x, right.x / 2))

	// Invalid aspects fall back to 1.
	testing.expect_value(t, view_projection(c, 0), view_projection(c, 1))
	testing.expect_value(t, view_projection(c, -1), view_projection(c, 1))
	testing.expect_value(t, view_projection(c, math.nan_f32()), view_projection(c, 1))
}

@(test)
view_projection_bad_fov_uses_default :: proc(t: ^testing.T) {
	want := view_projection(DEFAULT_CAMERA, 1.5)
	bad := DEFAULT_CAMERA
	for fov in ([?]f32{0, -0.5, math.PI, 4, math.nan_f32(), math.inf_f32(1)}) {
		bad.fov_y = fov
		testing.expect_value(t, view_projection(bad, 1.5), want)
	}

	// A zero fov with the default pose (the zero-value fov case of a Camera literal) renders as the default.
	zero := Camera{distance = DEFAULT_CAMERA.distance}
	testing.expect_value(t, view_projection(zero, 1.5), want)
}

@(test)
sanitize_repairs_fields :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	inf := math.inf_f32(1)

	bad := DEFAULT_CAMERA
	bad.target = {nan, 1, inf}
	bad.yaw = inf
	bad.pitch = nan
	fixed := sanitize(bad)
	testing.expect_value(t, fixed.target, [3]f32{0, 1, 0}) // per component: finite y survives
	testing.expect_value(t, fixed.yaw, f32(0))
	testing.expect_value(t, fixed.pitch, f32(0))

	c := DEFAULT_CAMERA
	c.pitch = 10
	testing.expect_value(t, sanitize(c).pitch, f32(PITCH_LIMIT))
	c.pitch = -10
	testing.expect_value(t, sanitize(c).pitch, f32(-PITCH_LIMIT))

	for d in ([?]f32{0, -2, nan, inf}) {
		c = DEFAULT_CAMERA
		c.distance = d
		testing.expect_value(t, sanitize(c).distance, DEFAULT_CAMERA.distance)
	}
	c = DEFAULT_CAMERA
	c.distance = 1e-9
	testing.expect_value(t, sanitize(c).distance, f32(DISTANCE_MIN))
	c.distance = 1e13
	testing.expect_value(t, sanitize(c).distance, f32(DISTANCE_MAX))

	for fov in ([?]f32{0, -1, nan, math.PI, inf}) {
		c = DEFAULT_CAMERA
		c.fov_y = fov
		testing.expect_value(t, sanitize(c).fov_y, DEFAULT_CAMERA.fov_y)
	}
	c = DEFAULT_CAMERA
	c.fov_y = 1e-9
	testing.expect_value(t, sanitize(c).fov_y, f32(FOV_MIN))
	c.fov_y = 3.1415 // above PI - FOV_MIN, below PI
	testing.expect_value(t, sanitize(c).fov_y, f32(math.PI - FOV_MIN))

	// Valid input passes through untouched.
	good := Camera{target = {1, 2, 3}, yaw = 0.5, pitch = -0.3, distance = 7, fov_y = 0.9}
	testing.expect_value(t, sanitize(good), good)
}

@(test)
view_projection_degenerate_cameras_stay_finite :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	inf := math.inf_f32(1)
	cases := [?]Camera{
		{}, // zero value
		{target = {nan, 0, 0}, distance = 3, fov_y = 0.8},
		{target = {0, inf, 0}, distance = 3, fov_y = 0.8},
		{yaw = inf, distance = 3, fov_y = 0.8},
		{pitch = nan, distance = 3, fov_y = 0.8},
		{pitch = 10, distance = 3, fov_y = 0.8},
		{distance = nan, fov_y = 0.8},
		{distance = 0, fov_y = 0.8},
		{distance = -4, fov_y = 0.8},
		{distance = inf, fov_y = 0.8},
		{distance = 3, fov_y = nan},
		{target = {1e9, 1e9, 1e9}, distance = 3, fov_y = 0.8},
		{target = {3e38, -3e38, 3e38}, distance = 3, fov_y = 0.8},
	}
	for c in cases {
		vp := view_projection(c, 1.5)
		for col in 0 ..< 4 {
			for row in 0 ..< 4 {
				testing.expect(t, finite(vp[row, col]))
			}
		}
	}
}

// A point at the target projects to the screen center for ordinary cameras, including targets far from the origin.
@(test)
view_projection_target_projects_to_center :: proc(t: ^testing.T) {
	cases := [?]Camera{
		{distance = 3, fov_y = 0.8},
		{target = {-40, 12, 7}, yaw = 2.1, pitch = -0.7, distance = 250, fov_y = 0.5},
		{target = {1e4, -1e4, 5e3}, yaw = -1, pitch = 1.2, distance = 1e4, fov_y = 1},
	}
	for c in cases {
		center := ndc(view_projection(c, 1.3), c.target)
		testing.expect(t, cam_near(center.x, 0) && cam_near(center.y, 0))
		testing.expect(t, center.z > 0 && center.z < 1)
	}
}

// With a 1e9 target the single float32 matrix has ~64 units of rounding, so only finiteness and
// on-screen placement are asserted; see README "Limits".
@(test)
view_projection_huge_target_stays_on_screen :: proc(t: ^testing.T) {
	c := Camera{target = {1e9, 0, 0}, distance = 3, fov_y = 0.8}
	vp := view_projection(c, 1)
	center := ndc(vp, c.target)
	testing.expect(t, math.abs(center.x) < 1 && math.abs(center.y) < 1)
	testing.expect(t, center.z > 0 && center.z < 1)
}

// Half-extents at both ends of the supported range, centered at the origin and at offsets (in half-extents).
// Every corner lands inside the frame at aspect 1 and part of the frame is used; the camera survives sanitize.
@(test)
frame_bounds_frames_every_supported_scale :: proc(t: ^testing.T) {
	halves := [?]f32{1e-5, 1e-3, 1, 1e4, 1e7, 1e11}
	offsets := [?][3]f32{{0, 0, 0}, {2, -1, 0.5}, {-3, 1, 2}}
	for h in halves {
		for k in offsets {
			center := k * h
			b := Bounds{min = center - {h, h, h}, max = center + {h, h, h}}
			cam := frame_bounds(b, 0.8)
			testing.expect(t, cam != DEFAULT_CAMERA)
			testing.expect(t, sanitize(cam) == cam)

			vp := view_projection(cam, 1)
			for row in 0 ..< 4 {
				for col in 0 ..< 4 {
					testing.expect(t, finite(vp[row, col]))
				}
			}
			reach: f32
			for sx in ([?]f32{-1, 1}) {
				for sy in ([?]f32{-1, 1}) {
					for sz in ([?]f32{-1, 1}) {
						n := ndc(vp, center + [3]f32{sx, sy, sz} * h)
						testing.expect(t, math.abs(n.x) <= 1 && math.abs(n.y) <= 1 && n.z > 0 && n.z < 1)
						reach = max(reach, math.abs(n.x), math.abs(n.y))
					}
				}
			}
			testing.expect(t, reach > 0.5)
		}
	}
}

// The fit uses only the vertical fov. At aspect 0.5 the sides of the sphere leave the frame; this documents that.
@(test)
frame_bounds_fit_is_vertical_only :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	vp := view_projection(frame_bounds(b, 0.8), 0.5)
	reach: f32
	for sx in ([?]f32{-1, 1}) {
		for sy in ([?]f32{-1, 1}) {
			for sz in ([?]f32{-1, 1}) {
				reach = max(reach, math.abs(ndc(vp, [3]f32{sx, sy, sz}).x))
			}
		}
	}
	testing.expect(t, reach > 1)
}

// view_projection goes through camera_frame. Its bits must match the formula written out in one place.
@(test)
view_projection_matches_reference_bits :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	inf := math.inf_f32(1)
	cases := [?]Camera{
		DEFAULT_CAMERA,
		{},
		{target = {-40, 12, 7}, yaw = 2.1, pitch = -0.7, distance = 250, fov_y = 0.5},
		{target = {1e4, -1e4, 5e3}, yaw = -1, pitch = 1.2, distance = 1e4, fov_y = 1},
		{target = {1e9, 0, 0}, distance = 3, fov_y = 0.8}, // large target, offset in a different component
		{target = {nan, 1, inf}, yaw = inf, pitch = nan, distance = nan, fov_y = nan}, // sanitized
		{distance = -4, fov_y = 0.8},
		{pitch = 10, distance = 3, fov_y = 0.8},
		{target = {3e38, -3e38, 3e38}, distance = 3, fov_y = 0.8},
	}
	aspects := [?]f32{1, 1.5, 0.5, 2, 0, -1, nan, inf}
	for c in cases {
		for aspect in aspects {
			got := view_projection(c, aspect)
			want := view_projection_reference(c, aspect)
			testing.expect_value(t, transmute([16]u32)got, transmute([16]u32)want)
		}
	}
}

@(private="file")
view_projection_reference :: proc(c: Camera, aspect: f32) -> matrix[4, 4]f32 {
	s := sanitize(c)
	a := clamp(aspect, ASPECT_MIN, ASPECT_MAX) if finite(aspect) && aspect > 0 else 1
	cp := math.cos(s.pitch)
	offset := s.distance * [3]f32{cp * math.sin(s.yaw), math.sin(s.pitch), cp * math.cos(s.yaw)}
	view := linalg.matrix4_look_at_f32(offset, {}, {0, 1, 0}) * linalg.matrix4_translate_f32(-s.target)

	near := s.distance * 0.01
	far := s.distance * 100
	f := 1 / math.tan(s.fov_y * 0.5)
	proj: matrix[4, 4]f32
	proj[0, 0] = f / a
	proj[1, 1] = -f
	proj[2, 2] = far / (near - far)
	proj[2, 3] = near * far / (near - far)
	proj[3, 2] = -1
	return proj * view
}

@(test)
camera_frame_sanitizes_and_matches_eye :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	inf := math.inf_f32(1)
	bad := Camera{target = {nan, 1, inf}, yaw = inf, pitch = nan, distance = -1, fov_y = 0}
	f := camera_frame(bad)
	g := camera_frame(sanitize(bad))
	testing.expect_value(t, f.target, g.target)
	testing.expect_value(t, f.up, g.up)
	testing.expect_value(t, f.fov_y, g.fov_y)
	testing.expect_value(t, f.near, g.near)
	testing.expect_value(t, f.far, g.far)
	testing.expect_value(t, transmute([3]u32)f.eye, transmute([3]u32)g.eye)

	d := camera_frame(DEFAULT_CAMERA)
	testing.expect_value(t, d.target, [3]f32{0, 0, 0})
	testing.expect_value(t, d.up, [3]f32{0, 1, 0})
	testing.expect(t, cam_near(d.eye.x, 0) && cam_near(d.eye.y, 0) && cam_near(d.eye.z, 3))
	testing.expect_value(t, d.fov_y, f32(0.8))
	testing.expect(t, cam_near(d.near, 0.03))
	testing.expect(t, cam_near(d.far, 300))

	// World eye = target + offset (non-zero target).
	c := Camera{target = {-40, 12, 7}, yaw = 2.1, pitch = -0.7, distance = 250, fov_y = 0.5}
	s := sanitize(c)
	cp := math.cos(s.pitch)
	offset := s.distance * [3]f32{cp * math.sin(s.yaw), math.sin(s.pitch), cp * math.cos(s.yaw)}
	fc := camera_frame(c)
	testing.expect_value(t, fc.target, s.target)
	testing.expect_value(t, transmute([3]u32)fc.eye, transmute([3]u32)(s.target + offset))
	testing.expect_value(t, transmute(u32)fc.near, transmute(u32)(s.distance * 0.01))
	testing.expect_value(t, transmute(u32)fc.far, transmute(u32)(s.distance * 100))

	// Large target: world eye is target + offset.
	large := Camera{target = {1e9, 0, 0}, distance = 3, fov_y = 0.8}
	sl := sanitize(large)
	cpl := math.cos(sl.pitch)
	offl := sl.distance * [3]f32{cpl * math.sin(sl.yaw), math.sin(sl.pitch), cpl * math.cos(sl.yaw)}
	fl := camera_frame(large)
	testing.expect_value(t, fl.target, sl.target)
	testing.expect_value(t, transmute([3]u32)fl.eye, transmute([3]u32)(sl.target + offl))
}

@(test)
fit_bounds_distance_aspect :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	radius := math.sqrt(f64(3))
	want_wide := f32(radius / math.sin(f64(DEFAULT_CAMERA.fov_y) * 0.5) * 1.1) // min(1, 16/9)=1
	wide := fit_bounds(b, 16.0 / 9.0)
	testing.expect(t, cam_near(wide.distance, want_wide))
	testing.expect(t, cam_near(wide.target.x, 0) && cam_near(wide.target.y, 0) && cam_near(wide.target.z, 0))
	testing.expect_value(t, wide.yaw, f32(0))
	testing.expect_value(t, wide.pitch, f32(0))
	testing.expect_value(t, wide.fov_y, DEFAULT_CAMERA.fov_y)

	want_narrow := f32(radius / math.sin(f64(DEFAULT_CAMERA.fov_y) * 0.5) * 1.1 / f64(f32(0.5)))
	narrow := fit_bounds(b, 0.5)
	testing.expect(t, cam_near(narrow.distance, want_narrow))
	testing.expect(t, narrow.distance > wide.distance)
}

@(test)
fit_bounds_degenerate_point_bounds :: proc(t: ^testing.T) {
	b := Bounds{min = {2, 3, 4}, max = {2, 3, 4}}
	cam := fit_bounds(b, 1)
	testing.expect(t, cam_near(cam.target.x, 2) && cam_near(cam.target.y, 3) && cam_near(cam.target.z, 4))
	want := f32(0.001 / math.sin(f64(DEFAULT_CAMERA.fov_y) * 0.5) * 1.1)
	testing.expect(t, cam_near(cam.distance, want))
	testing.expect(t, finite(cam.distance) && cam.distance > 0)
}

@(test)
fit_bounds_invalid_bounds_fallback :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	inf := math.inf_f32(1)
	bad := [?]Bounds{
		{min = {nan, 0, 0}, max = {1, 1, 1}},
		{min = {-inf, 0, 0}, max = {inf, 1, 1}},
		{min = {2, 0, 0}, max = {1, 1, 1}}, // inverted
	}
	for b in bad {
		testing.expect_value(t, fit_bounds(b, 1), DEFAULT_CAMERA)
	}
}

@(test)
bounds_frame_invalid_bounds_fallback :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	c := Camera{target = {1, 2, 3}, yaw = 0.5, pitch = 0.2, distance = 7, fov_y = 0.9}
	bad := Bounds{min = {nan, 0, 0}, max = {1, 1, 1}}
	f := bounds_frame(c, bad)
	testing.expect_value(t, f, camera_frame(c))
}

@(test)
bounds_frame_degenerate_point_bounds :: proc(t: ^testing.T) {
	b := Bounds{min = {2, 3, 4}, max = {2, 3, 4}}
	c := Camera{target = {2, 3, 4}, distance = 3, fov_y = 0.8}
	f := bounds_frame(c, b)
	d := f64(sanitize(c).distance)
	r := 0.001
	far := f32(d + 4 * r)
	near := f32(max(d - 2 * r, 0.0001 * f64(far)))
	testing.expect(t, cam_near(f.far, far))
	testing.expect(t, cam_near(f.near, near))
}

@(test)
bounds_frame_close_up_near_floor :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	c := Camera{target = {0, 0, 0}, distance = 0.5, fov_y = 0.8}
	f := bounds_frame(c, b)
	d := f64(sanitize(c).distance)
	r := math.sqrt(f64(3))
	far := f32(d + 4 * r)
	near := f32(max(d - 2 * r, 0.0001 * f64(far)))
	testing.expect(t, cam_near(f.near, near))
	testing.expect(t, cam_near(f.far, far))
	testing.expect(t, f.near > 0)
	testing.expect(t, d-2*r < 0.0001*f64(far))
}

@(test)
bounds_frame_eye_offset :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	yaw := f32(15.0 * math.RAD_PER_DEG)
	pitch := f32(11.45916 * math.RAD_PER_DEG)
	c := Camera{target = {10, -5, 2}, yaw = yaw, pitch = pitch, distance = 4, fov_y = 0.8}
	f := bounds_frame(c, b)
	want := camera_frame(c)
	testing.expect_value(t, f.eye, want.eye)
	testing.expect_value(t, f.target, want.target)
	testing.expect_value(t, f.up, want.up)
	testing.expect_value(t, f.fov_y, want.fov_y)
	cp := math.cos(pitch)
	offset := c.distance * [3]f32{cp * math.sin(yaw), math.sin(pitch), cp * math.cos(yaw)}
	testing.expect(t, cam_near(f.eye.x, c.target.x+offset.x))
	testing.expect(t, cam_near(f.eye.y, c.target.y+offset.y))
	testing.expect(t, cam_near(f.eye.z, c.target.z+offset.z))
}

@(test)
fit_and_frame_huge_bounds_finite :: proc(t: ^testing.T) {
	big := f32(1e20)
	b := Bounds{min = {-big, -big, -big}, max = {big, big, big}}
	cam := fit_bounds(b, 1)
	f := bounds_frame(cam, b)
	for v in ([?]f32{cam.target.x, cam.target.y, cam.target.z, cam.distance, cam.fov_y, f.eye.x, f.eye.y, f.eye.z, f.target.x, f.target.y, f.target.z, f.up.x, f.up.y, f.up.z, f.fov_y, f.near, f.far}) {
		testing.expect(t, finite(v))
	}
	testing.expect(t, f.far > f.near)
	testing.expect(t, f.near > 0)
}

@(test)
bounds_frame_after_orbit_zoom_keeps_clip :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	cam := fit_bounds(b, 16.0 / 9.0)
	orbit(&cam, 0.7, -0.3)
	zoom(&cam, 0.5)
	f := bounds_frame(cam, b)
	d := f64(sanitize(cam).distance)
	r := math.sqrt(f64(3))
	far := f32(d + 4 * r)
	near := f32(max(d - 2 * r, 0.0001 * f64(far)))
	testing.expect(t, cam_near(f.far, far))
	testing.expect(t, cam_near(f.near, near))
	want := camera_frame(cam)
	testing.expect_value(t, f.eye, want.eye)
	testing.expect_value(t, f.target, want.target)
	testing.expect_value(t, f.up, want.up)
	testing.expect_value(t, f.fov_y, want.fov_y)
}

@(test)
bounds_frame_collapsed_clip_widened :: proc(t: ^testing.T) {
	// distance=1e12, bounds radius 1: near and far round to the same f32, so far steps one ulp out.
	b := Bounds{min = {-1, 0, 0}, max = {1, 0, 0}}
	c := Camera{target = {0, 0, 0}, distance = 1e12, fov_y = 0.8}
	f := bounds_frame(c, b)
	testing.expect(t, valid_frame(f))
	testing.expect_value(t, f.near, f32(1e12))
	testing.expect_value(t, f.far, math.nextafter(f32(1e12), math.inf_f32(1)))
}

@(test)
bounds_frame_eye_on_target_nudged :: proc(t: ^testing.T) {
	// Tiny distance with a very large target: the offset is lost in f32, so eye == target. The eye moves one ulp
	// of the target along the offset axis, the smallest distinct f32 eye.
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	c := Camera{target = {0, 0, 1e12}, distance = 1e-6, fov_y = 0.8}
	f := bounds_frame(c, b)
	testing.expect(t, valid_frame(f))
	testing.expect_value(t, f.target, [3]f32{0, 0, 1e12})
	testing.expect_value(t, f.eye, [3]f32{0, 0, math.nextafter(f32(1e12), math.inf_f32(1))})

	// Mirrored: a negative offset axis nudges toward -inf. The target is large in x too, since sin(f32(PI)) is not zero.
	neg := bounds_frame(Camera{target = {1e12, 0, 1e12}, yaw = math.PI, distance = 1e-6, fov_y = 0.8}, b)
	testing.expect(t, valid_frame(neg))
	testing.expect_value(t, neg.target, [3]f32{1e12, 0, 1e12})
	testing.expect_value(t, neg.eye, [3]f32{1e12, 0, math.nextafter(f32(1e12), math.inf_f32(-1))})
}

// Target {0,1,100} at the pitch limit: the 2e-6 z offset rounds away in f32, so eye - target is parallel to +y and
// the normal up vector is degenerate. The frame takes the pole up vector (-sin yaw * s, 0, -cos yaw * s).
@(test)
bounds_frame_parallel_view_takes_pole_up :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	c := Camera{target = {0, 1, 100}, yaw = 0, pitch = 1.55, distance = 1e-4, fov_y = 0.8}
	f := bounds_frame(c, b)
	testing.expect_value(t, f.eye.z, f.target.z) // the offset rounded away
	testing.expect(t, valid_frame(f))
	testing.expect(t, cam_near(f.up.x, 0) && cam_near(f.up.y, 0) && cam_near(f.up.z, -1))

	// Pitch -1.55 mirrors the case: sgn = -1 must flip the pole up vector to +z.
	down := bounds_frame(Camera{target = {0, 1, 100}, yaw = 0, pitch = -1.55, distance = 1e-4, fov_y = 0.8}, b)
	testing.expect_value(t, down.eye.z, down.target.z)
	testing.expect(t, valid_frame(down))
	testing.expect(t, cam_near(down.up.x, 0) && cam_near(down.up.y, 0) && cam_near(down.up.z, 1))
}

// The target sits off the bounds centre along or across the view axis. Each frame keeps the whole model between the
// planes: far = max(d + 4r, z + r), near = max(min(d - 2r, z - r), 0.0001 * far), z = view depth of the bounds centre.
@(test)
bounds_frame_off_center_target_keeps_model_in_clip :: proc(t: ^testing.T) {
	Case :: struct {
		target:              [3]f32,
		yaw, distance:       f32,
		want_near, want_far: f64,
	}
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	r := math.sqrt(f64(3))
	cases := [?]Case{
		// Centre at view depth 12.82: far must reach past it.
		{{0, 0, 10}, 0, 2.82, 0.0001 * (12.82 + r), 12.82 + r},
		// Centre at view depth 5, inside the near plane of the unshifted frame.
		{{0, 0, -5}, 0, 10, 5 - r, 10 + 4 * r},
		// The same depth as the first case, yawed: the offset must follow the yaw.
		{{10, 0, 0}, math.PI / 2, 2.82, 0.0001 * (12.82 + r), 12.82 + r},
		// A sideways pan keeps the centre at depth d: the planes must not widen.
		{{10, 0, 0}, 0, 2.82, 0.0001 * (2.82 + 4 * r), 2.82 + 4 * r},
	}
	for c in cases {
		f := bounds_frame(Camera{target = c.target, yaw = c.yaw, distance = c.distance, fov_y = 0.8}, b)
		testing.expect(t, valid_frame(f))
		testing.expect(t, cam_near(f.near, f32(c.want_near)))
		testing.expect(t, cam_near(f.far, f32(c.want_far)))
	}
}

// Every sanitized camera on this grid gives a renderable frame, and each frame aimed inside the bounds sphere that was
// renderable before keeps its exact bits. The grid includes the matched angles yaw 15 deg and pitch 11.45916 deg.
@(test)
bounds_frame_sweep_renderable_and_bit_identical :: proc(t: ^testing.T) {
	yaws := [?]f32{0, 15 * math.RAD_PER_DEG, -2.5, 3.1, 0.5, 40}
	pitches := [?]f32{-1.55, -1.2, -0.3, 0, 11.45916 * math.RAD_PER_DEG, 0.9, 1.55, 1.56, -1.56}
	dists := [?]f32{1e-6, 1e-4, 1e-2, 0.5, 4, 3e3, 1e7, 1e11, 1e12}
	targets := [?][3]f32{{0, 0, 0}, {0, 1, 100}, {1e3, -1e3, 50}, {0, 0, 1e12}, {1e12, -1e12, 1e12}}
	nan := math.nan_f32()
	inf := math.inf_f32(1)
	bounds := [?]Bounds{
		{min = {-1, -1, -1}, max = {1, 1, 1}},
		{min = {2, 3, 4}, max = {2, 3, 4}},
		{min = {-1e11, -1e11, -1e11}, max = {1e11, 1e11, 1e11}},
		{min = {1e3 - 1e-2, -1e3 - 1e-2, 50 - 1e-2}, max = {1e3 + 1e-2, -1e3 + 1e-2, 50 + 1e-2}},
		{min = {nan, 0, 0}, max = {1, 1, 1}},
		{min = {-inf, 0, 0}, max = {inf, 1, 1}},
		{min = {2, 0, 0}, max = {1, 1, 1}},
	}
	renderable_before, changed, unrenderable: int
	for yaw in yaws {
		for pitch in pitches {
			for d in dists {
				for tg in targets {
					for b in bounds {
						c := Camera{target = tg, yaw = yaw, pitch = pitch, distance = d, fov_y = 0.8}
						f := bounds_frame(c, b)
						if !valid_frame(f) do unrenderable += 1
						center, radius, ok := bounds_center_radius(b)
						if ok && linalg.length(center - linalg.array_cast(tg, f64)) > radius do continue // the clip planes widen on purpose
						before := bounds_frame_unrepaired(c, b)
						if !valid_frame(before) do continue
						renderable_before += 1
						if transmute([13]u32)f != transmute([13]u32)before do changed += 1
					}
				}
			}
		}
	}
	testing.expect(t, renderable_before > 0)
	testing.expect_value(t, unrenderable, 0)
	testing.expect_value(t, changed, 0)
}

// bounds_frame without repair or off-center planes. Frames it gets right must keep their bits.
@(private="file")
bounds_frame_unrepaired :: proc(c: Camera, bounds: Bounds) -> Frame {
	s := sanitize(c)
	f := camera_frame_from_sanitized(s, camera_offset(s))
	if _, radius, ok := bounds_center_radius(bounds); ok {
		d := f64(s.distance)
		f.far = f32(d + 4 * radius)
		f.near = f32(max(d - 2 * radius, 0.0001 * f64(f.far)))
	}
	if f.eye == f.target || !(f.near > 0) || !(f.far > f.near) do return {}
	return f
}

@(test)
bounds_frame_ordinary_close_up_usable :: proc(t: ^testing.T) {
	b := Bounds{min = {-1, -1, -1}, max = {1, 1, 1}}
	c := Camera{target = {0, 0, 0}, distance = 0.5, fov_y = 0.8}
	f := bounds_frame(c, b)
	testing.expect(t, f != Frame{})
	testing.expect(t, f.far > f.near)
	testing.expect(t, f.near > 0)
	testing.expect(t, f.eye != f.target)
	// Same clip result as the existing close-up case.
	d := f64(sanitize(c).distance)
	r := math.sqrt(f64(3))
	far := f32(d + 4 * r)
	near := f32(max(d - 2 * r, 0.0001 * f64(far)))
	testing.expect(t, cam_near(f.near, near))
	testing.expect(t, cam_near(f.far, far))
}

@(test)
orthographic_matches_perspective_scale_at_target :: proc(t: ^testing.T) {
	c := Camera{target = {4, -2, 1}, yaw = 0.6, pitch = 0.5, distance = 7, fov_y = 0.8}
	o := c
	o.projection = .Orthographic
	// A point in the plane through the target, square to the view.
	at := c.target + camera_right(c) * 1.5
	want := ndc(view_projection(c, 1.5), at)
	got := ndc(view_projection(o, 1.5), at)
	testing.expect(t, cam_near(got.x, want.x) && cam_near(got.y, want.y))

	// Size on screen does not depend on depth, nearer is smaller in z, and points behind the eye stay visible.
	vp := view_projection(o, 1.5)
	f := camera_frame(o)
	back := linalg.normalize(f.eye - f.target)
	near, far := ndc(vp, at + back * 20), ndc(vp, at - back * 20)
	testing.expect(t, abs(near.x - far.x) < 1e-3 && abs(near.y - far.y) < 1e-3)
	testing.expect(t, near.z > 0 && near.z < far.z && far.z < 1)
	testing.expect(t, cam_near(ndc(vp, c.target).z, 0.5005))
}

// From above, -z is up on screen and +x is right, in both projections and for either Frame user.
@(test)
top_down_is_upright :: proc(t: ^testing.T) {
	for p in Projection {
		c := Camera{target = {500, 0, -800}, yaw = 1, distance = 20, fov_y = 0.8, projection = p}
		top_down(&c)
		vp := view_projection(c, 1)
		up, right := ndc(vp, c.target + {0, 0, -1}), ndc(vp, c.target + {1, 0, 0})
		testing.expect(t, up.y < -0.1 && abs(up.x) < 1e-3)
		testing.expect(t, right.x > 0.1 && abs(right.y) < 1e-3)

		f := bounds_frame(c, {{480, -5, -820}, {520, 5, -780}})
		testing.expect(t, valid_frame(f))
		forward := linalg.normalize(f.target - f.eye)
		side := linalg.normalize(linalg.cross(forward, f.up))
		testing.expect(t, side.x > 0.9999 && forward.y < -0.999)

		// Only orthographic gets within a pixel of true vertical: 10 units of height shift a point by 0.001.
		tall := ndc(vp, c.target + {0, 10, 0})
		if p == .Orthographic do testing.expect(t, abs(tall.y) < 2e-4)
	}
}

@(test)
bounds_frame_orthographic_holds_bounds :: proc(t: ^testing.T) {
	b := Bounds{{-100, -5, -100}, {100, 5, 100}}
	// Zoomed far in: most of the box is behind the eye.
	c := Camera{target = {20, 0, 30}, yaw = 0.8, pitch = 0.6, distance = 0.5, fov_y = 0.8, projection = .Orthographic}
	f := bounds_frame(c, b)
	testing.expect(t, valid_frame(f) && f.near < 0)
	forward := linalg.normalize(f.target - f.eye)
	for i in 0 ..< 8 {
		p := [3]f32{b.min.x if i & 1 == 0 else b.max.x, b.min.y if i & 2 == 0 else b.max.y, b.min.z if i & 4 == 0 else b.max.z}
		depth := linalg.dot(p - f.eye, forward)
		testing.expect(t, depth > f.near && depth < f.far)
	}
}

@(test)
projection_switch_clamps_pitch :: proc(t: ^testing.T) {
	c := DEFAULT_CAMERA
	c.projection = .Orthographic
	orbit(&c, 0, 10)
	testing.expect_value(t, c.pitch, f32(ORTHO_PITCH_LIMIT))
	c.projection = .Perspective
	testing.expect_value(t, sanitize(c).pitch, f32(PITCH_LIMIT))
}

@(test)
pan_ground_moves_level :: proc(t: ^testing.T) {
	c := Camera{target = {0, 5, 0}, yaw = math.PI / 2, distance = 2, fov_y = 0.8}
	pan_ground(&c, 100, 0)
	testing.expect(t, linalg.length(c.target - {0, 5, 0.3}) < 1e-5)
	pan_ground(&c, 0, 100)
	testing.expect(t, linalg.length(c.target - {-0.3, 5, 0.3}) < 1e-5)
	kept := c
	pan_ground(&c, math.nan_f32(), 0)
	testing.expect_value(t, c, kept)
}

@(test)
valid_frame_rejects :: proc(t: ^testing.T) {
	good := camera_frame(DEFAULT_CAMERA)
	ortho := good
	ortho.near, ortho.ortho_height = -10, 4
	testing.expect(t, valid_frame(good) && valid_frame(ortho))
	bad := [6]Frame{good, good, good, good, good, ortho}
	bad[0].eye = good.target
	bad[1].near = -1 // only orthographic may look behind the eye
	bad[2].far = good.near
	bad[3].up = {0, 0, 1} // parallel to the view
	bad[4].fov_y = math.nan_f32()
	bad[5].ortho_height = -4
	for f in bad do testing.expectf(t, !valid_frame(f), "%v", f)
}
