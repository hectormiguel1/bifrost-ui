package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"

@(private = "file") cam_near :: proc(a, b: f32) -> bool { return math.abs(a - b) < 1e-4 }
@(private = "file") cam_at :: proc(a, b: [3]f32) -> bool {
	return cam_near(a.x, b.x) && cam_near(a.y, b.y) && cam_near(a.z, b.z)
}

@(private = "file") ndc :: proc(vp: matrix[4, 4]f32, p: [3]f32) -> [3]f32 {
	c := vp * [4]f32{p.x, p.y, p.z, 1}
	return {c.x / c.w, c.y / c.w, c.z / c.w}
}

@(private = "file") box_corners :: proc(b: Bounds) -> (out: [8][3]f32) {
	for i in 0 ..< 8 {
		out[i] = {b.min.x if i & 1 == 0 else b.max.x, b.min.y if i & 2 == 0 else b.max.y,
			b.min.z if i & 4 == 0 else b.max.z}
	}
	return
}

@(test)
camera_view_projection_and_frame :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	c := DEFAULT_CAMERA
	vp, want_fov := view_projection(c, 1), view_projection(c, 1.5)
	up, right := ndc(vp, c.target + {0, 1, 0}), ndc(vp, c.target + {1, 0, 0})
	testing.expect(t, up.y < 0 && right.x > 0)
	testing.expect(t, cam_near(ndc(view_projection(c, 2), c.target + {1, 0, 0}).x, right.x / 2))
	for a in ([4]f32{0, -1, nan, inf}) do testing.expect_value(t, view_projection(c, a), vp)
	for fov in ([6]f32{0, -0.5, math.PI, 4, nan, inf}) {
		bad := c
		bad.fov_y = fov
		testing.expect_value(t, view_projection(bad, 1.5), want_fov)
	}
	testing.expect_value(t, view_projection(Camera{distance = c.distance}, 1.5), want_fov)
	for rc in ([3]Camera{
		c, {{-40, 12, 7}, 2.1, -0.7, 250, 0.5, .Perspective}, {{1e4, -1e4, 5e3}, -1, 1.2, 1e4, 1, .Perspective},
	}) {
		s := sanitize(rc)
		cp, f := math.cos(s.pitch), 1 / math.tan(s.fov_y * 0.5)
		off := s.distance * [3]f32{cp * math.sin(s.yaw), math.sin(s.pitch), cp * math.cos(s.yaw)}
		view := linalg.matrix4_look_at_f32(off, {}, {0, 1, 0}) * linalg.matrix4_translate_f32(-s.target)
		n, fr := s.distance * 0.01, s.distance * 100
		proj := matrix[4, 4]f32{f / 1.5, 0, 0, 0, 0, -f, 0, 0, 0, 0, fr / (n - fr), n * fr / (n - fr), 0, 0, -1, 0}
		testing.expect_value(t, transmute([16]u32)view_projection(rc, 1.5), transmute([16]u32)(proj * view))
	}

	bad := Camera{target = {nan, 1, inf}, yaw = inf, pitch = nan, distance = -1, fov_y = 0}
	testing.expect_value(t, transmute([13]u32)camera_frame(bad), transmute([13]u32)camera_frame(sanitize(bad)))
	d := camera_frame(c)
	testing.expect(t, d.target == {} && d.up == {0, 1, 0} && cam_at(d.eye, {0, 0, 3}) && d.fov_y == 0.8)
	testing.expect(t, cam_near(d.near, 0.03) && cam_near(d.far, 300))
	eye_a := [3]f32{-40 + 250 * math.cos(f32(-0.7)) * math.sin(f32(2.1)),
		12 + 250 * math.sin(f32(-0.7)), 7 + 250 * math.cos(f32(-0.7)) * math.cos(f32(2.1))}
	for tc in ([]struct{
		c: Camera,
		eye: [3]f32,
		near, far: f32,
	}{
		{{{-40, 12, 7}, 2.1, -0.7, 250, 0.5, .Perspective}, eye_a, 2.5, 25000},
		{{{1e9, 0, 0}, 0, 0, 3, 0.8, .Perspective}, {1e9, 0, 3}, 0.03, 300},
	}) {
		fc := camera_frame(tc.c)
		testing.expect(t, fc.target == tc.c.target && fc.near == tc.near && fc.far == tc.far)
		testing.expect_value(t, transmute([3]u32)fc.eye, transmute([3]u32)tc.eye)
	}
	degen := []Camera{
		{}, {{nan, 0, 0}, 0, 0, 3, 0.8, .Perspective}, {{0, inf, 0}, 0, 0, 3, 0.8, .Perspective},
		{{}, inf, 0, 3, 0.8, .Perspective}, {{}, 0, nan, 3, 0.8, .Perspective}, {{}, 0, 10, 3, 0.8, .Perspective},
		{{}, 0, 0, nan, 0.8, .Perspective}, {{}, 0, 0, 0, 0.8, .Perspective}, {{}, 0, 0, -4, 0.8, .Perspective},
		{{}, 0, 0, inf, 0.8, .Perspective}, {{}, 0, 0, 3, nan, .Perspective},
		{{1e9, 1e9, 1e9}, 0, 0, 3, 0.8, .Perspective}, {{3e38, -3e38, 3e38}, 0, 0, 3, 0.8, .Perspective},
	}
	for dc in degen do for v in transmute([16]f32)view_projection(dc, 1.5) do testing.expect(t, finite(v))
	for tc in ([]struct{
		c: Camera,
		aspect, tol: f32,
	}{
		{{{}, 0, 0, 3, 0.8, .Perspective}, 1.3, 1e-4}, {{{-40, 12, 7}, 2.1, -0.7, 250, 0.5, .Perspective}, 1.3, 1e-4},
		{{{1e4, -1e4, 5e3}, -1, 1.2, 1e4, 1, .Perspective}, 1.3, 1e-4}, {{{1e9, 0, 0}, 0, 0, 3, 0.8, .Perspective}, 1, 1},
	}) {
		p := ndc(view_projection(tc.c, tc.aspect), tc.c.target)
		testing.expect(t, math.abs(p.x) < tc.tol && math.abs(p.y) < tc.tol && p.z > 0 && p.z < 1)
	}
	p := Camera{{4, -2, 1}, 0.6, 0.5, 7, 0.8, .Perspective}
	o := p
	o.projection = .Orthographic
	at := p.target + camera_right(p) * 1.5
	pw, ow := ndc(view_projection(p, 1.5), at), ndc(view_projection(o, 1.5), at)
	ovp, of := view_projection(o, 1.5), camera_frame(o)
	back := linalg.normalize(of.eye - of.target)
	np, fp := ndc(ovp, at + back * 20), ndc(ovp, at - back * 20)
	testing.expect(t, cam_near(ow.x, pw.x) && cam_near(ow.y, pw.y))
	testing.expect(t, abs(np.x - fp.x) < 1e-3 && abs(np.y - fp.y) < 1e-3)
	testing.expect(t, np.z > 0 && np.z < fp.z && fp.z < 1 && cam_near(ndc(ovp, p.target).z, 0.5005))
	for proj in Projection {
		tc := Camera{{500, 0, -800}, 1, 0, 20, 0.8, proj}
		top_down(&tc)
		tvp := view_projection(tc, 1)
		tu, tr := ndc(tvp, tc.target + {0, 0, -1}), ndc(tvp, tc.target + {1, 0, 0})
		testing.expect(t, tu.y < -0.1 && abs(tu.x) < 1e-3 && tr.x > 0.1 && abs(tr.y) < 1e-3)
		f := bounds_frame(tc, {{480, -5, -820}, {520, 5, -780}})
		fwd := linalg.normalize(f.target - f.eye)
		side := linalg.normalize(linalg.cross(fwd, f.up))
		testing.expect(t, valid_frame(f) && side.x > 0.9999 && fwd.y < -0.999)
		if proj == .Orthographic do testing.expect(t, abs(ndc(tvp, tc.target + {0, 10, 0}).y) < 2e-4)
	}
}

@(test)
camera_sanitize_and_motion :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	d := DEFAULT_CAMERA
	bad := Camera{{nan, 1, inf}, inf, nan, d.distance, d.fov_y, .Perspective}
	testing.expect_value(t, sanitize(bad), Camera{target = {0, 1, 0}, distance = d.distance, fov_y = d.fov_y})
	good := Camera{{1, 2, 3}, 0.5, -0.3, 7, 0.9, .Perspective}
	testing.expect_value(t, sanitize(good), good)
	for tc in ([]struct{p, want: f32}{{10, PITCH_LIMIT}, {-10, -PITCH_LIMIT}}) {
		testing.expect_value(t, sanitize(Camera{pitch = tc.p, distance = d.distance, fov_y = d.fov_y}).pitch, tc.want)
	}
	for tc in ([]struct{dist, want: f32}{
		{0, d.distance}, {-2, d.distance}, {nan, d.distance}, {inf, d.distance}, {1e-9, DISTANCE_MIN}, {1e13, DISTANCE_MAX},
	}) {
		testing.expect_value(t, sanitize(Camera{distance = tc.dist, fov_y = d.fov_y}).distance, tc.want)
	}
	for tc in ([]struct{fov, want: f32}{
		{0, d.fov_y}, {-1, d.fov_y}, {nan, d.fov_y}, {math.PI, d.fov_y}, {inf, d.fov_y},
		{1e-9, FOV_MIN}, {3.1415, math.PI - FOV_MIN},
	}) {
		testing.expect_value(t, sanitize(Camera{distance = d.distance, fov_y = tc.fov}).fov_y, tc.want)
	}
	oc := d
	orbit(&oc, 0.5, 0.25)
	orbit(&oc, 0.5, 0)
	testing.expect(t, cam_near(oc.yaw, 1) && cam_near(oc.pitch, 0.25))
	for tc in ([]struct{
		proj: Projection,
		dp, want: f32,
	}{
		{.Perspective, 10, PITCH_LIMIT}, {.Perspective, -10, -PITCH_LIMIT}, {.Orthographic, 10, ORTHO_PITCH_LIMIT},
	}) {
		oc.projection = tc.proj
		orbit(&oc, 0, tc.dp)
		testing.expect_value(t, oc.pitch, tc.want)
	}
	oc.projection = .Perspective
	before := oc
	orbit(&oc, nan, 0)
	orbit(&oc, 0, inf)
	testing.expect(t, sanitize(oc).pitch == PITCH_LIMIT && oc == before)
	zc := d
	for tc in ([]struct{f, want: f32}{
		{0.5, 1.5}, {1e-12, DISTANCE_MIN}, {1e30, DISTANCE_MAX},
		{0, DISTANCE_MAX}, {-2, DISTANCE_MAX}, {nan, DISTANCE_MAX}, {inf, DISTANCE_MAX},
	}) {
		zoom(&zc, tc.f)
		testing.expect(t, cam_near(zc.distance, tc.want))
	}
	for tc in ([]struct{
		yaw, dx, dy, dist: f32,
		want: [3]f32,
	}{
		{0, 100, 0, 3, {-0.45, 0, 0}}, {0, 0, 100, 3, {0, 0.45, 0}}, {math.PI / 2, 100, 0, 3, {0, 0, 0.45}},
		{0, 100, 0, 6, {-0.9, 0, 0}}, {0, nan, 0, 3, {}}, {0, -1000, 0, DISTANCE_MAX, {TARGET_MAX, 0, 0}},
	}) {
		pc := Camera{distance = tc.dist, yaw = tc.yaw}
		pan(&pc, tc.dx, tc.dy)
		testing.expect(t, cam_at(pc.target, tc.want))
	}
	gc := Camera{{0, 5, 0}, math.PI / 2, 0, 2, 0.8, .Perspective}
	for tc in ([]struct{
		dx, dy: f32,
		want: [3]f32,
	}{
		{100, 0, {0, 5, 0.3}}, {0, 100, {-0.3, 5, 0.3}}, {nan, 0, {-0.3, 5, 0.3}},
	}) {
		pan_ground(&gc, tc.dx, tc.dy)
		testing.expect(t, linalg.length(gc.target - tc.want) < 1e-5)
	}
}

@(test)
camera_frame_and_fit_bounds :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	unit := Bounds{{-1, -1, -1}, {1, 1, 1}}
	fcam := frame_bounds(unit, 0.8)
	radius := math.sqrt(f32(3))
	top_y := math.abs(ndc(view_projection(fcam, 1), {0, radius, 0}).y)
	testing.expect(t, cam_at(fcam.target, {}) && cam_near(fcam.distance, radius / math.sin(f32(0.4))))
	testing.expect(t, fcam.fov_y == 0.8 && cam_near(top_y, math.cos(f32(0.4))))
	reach: f32
	for p in box_corners(unit) do reach = max(reach, math.abs(ndc(view_projection(fcam, 0.5), p).x))
	inv := frame_bounds(Bounds{{2, 0, 0}, {1, 1, 1}}, 0.8)
	testing.expect(t, reach > 1 && inv != DEFAULT_CAMERA && cam_at(inv.target, {1.5, 0.5, 0.5}))
	testing.expect(t, cam_near(inv.distance, math.sqrt(f32(0.75)) / math.sin(f32(0.4))))
	nan_b, inf_b := Bounds{{nan, 0, 0}, {1, 1, 1}}, Bounds{{-inf, 0, 0}, {inf, 1, 1}}
	for tc in ([]struct{
		b: Bounds,
		fov: f32,
	}{
		{{{1, 2, 3}, {1, 2, 3}}, 0.8}, {nan_b, 0.8}, {inf_b, 0.8}, {unit, 0}, {unit, math.PI},
	}) {
		testing.expect_value(t, frame_bounds(tc.b, tc.fov), DEFAULT_CAMERA)
	}
	for b in ([3]Bounds{nan_b, inf_b, {{2, 0, 0}, {1, 1, 1}}}) do testing.expect_value(t, fit_bounds(b, 1), DEFAULT_CAMERA)
	r64, sin_half := math.sqrt(f64(3)), math.sin(f64(DEFAULT_CAMERA.fov_y) * 0.5)
	for tc in ([]struct{
		b: Bounds,
		aspect: f32,
		target: [3]f32,
		dist: f32,
	}{
		{unit, 16.0 / 9.0, {}, f32(r64 / sin_half * 1.1)},
		{unit, 0.5, {}, f32(r64 / sin_half * 1.1 / f64(f32(0.5)))},
		{{{2, 3, 4}, {2, 3, 4}}, 1, {2, 3, 4}, f32(0.001 / sin_half * 1.1)},
	}) {
		got := fit_bounds(tc.b, tc.aspect)
		testing.expect(t, cam_at(got.target, tc.target) && cam_near(got.distance, tc.dist))
		testing.expect(t, got.yaw == 0 && got.pitch == 0 && got.fov_y == DEFAULT_CAMERA.fov_y)
	}
	huge := Bounds{{-1e20, -1e20, -1e20}, {1e20, 1e20, 1e20}}
	hc := fit_bounds(huge, 1)
	hf := bounds_frame(hc, huge)
	testing.expect(t, finite3(hc.target) && finite(hc.distance) && finite(hc.fov_y) && valid_frame(hf) && hf.near > 0)
	for h in ([?]f32{1e-5, 1e-3, 1, 1e4, 1e7, 1e11}) {
		for k in ([?][3]f32{{0, 0, 0}, {2, -1, 0.5}, {-3, 1, 2}}) {
			center := k * h
			b := Bounds{center - {h, h, h}, center + {h, h, h}}
			cam := frame_bounds(b, 0.8)
			vp := view_projection(cam, 1)
			testing.expect(t, cam != DEFAULT_CAMERA && sanitize(cam) == cam)
			for v in transmute([16]f32)vp do testing.expect(t, finite(v))
			box_reach: f32
			for p in box_corners(b) {
				n := ndc(vp, p)
				testing.expect(t, math.abs(n.x) <= 1 && math.abs(n.y) <= 1 && n.z > 0 && n.z < 1)
				box_reach = max(box_reach, math.abs(n.x), math.abs(n.y))
			}
			testing.expect(t, box_reach > 0.5)
		}
	}
}

@(test)
camera_bounds_frame_and_valid_frame :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	unit, r := Bounds{{-1, -1, -1}, {1, 1, 1}}, math.sqrt(f64(3))
	fc := Camera{{1, 2, 3}, 0.5, 0.2, 7, 0.9, .Perspective}
	testing.expect_value(t, bounds_frame(fc, Bounds{{nan, 0, 0}, {1, 1, 1}}), camera_frame(fc))

	for tc in ([]struct{
		c: Camera,
		b: Bounds,
		near, far: f32,
	}{
		{{{}, 0, 0, 0.5, 0.8, .Perspective}, unit, f32(0.0001 * (0.5 + 4 * r)), f32(0.5 + 4 * r)},
		{{{2, 3, 4}, 0, 0, 3, 0.8, .Perspective}, {{2, 3, 4}, {2, 3, 4}}, 2.998, 3.004},
		{{{0, 0, 10}, 0, 0, 2.82, 0.8, .Perspective}, unit, f32(0.0001 * (12.82 + r)), f32(12.82 + r)},
		{{{0, 0, -5}, 0, 0, 10, 0.8, .Perspective}, unit, f32(5 - r), f32(10 + 4 * r)},
		{{{10, 0, 0}, math.PI / 2, 0, 2.82, 0.8, .Perspective}, unit, f32(0.0001 * (12.82 + r)), f32(12.82 + r)},
		{{{10, 0, 0}, 0, 0, 2.82, 0.8, .Perspective}, unit, f32(0.0001 * (2.82 + 4 * r)), f32(2.82 + 4 * r)},
	}) {
		f := bounds_frame(tc.c, tc.b)
		testing.expect(t, valid_frame(f) && cam_near(f.near, tc.near) && cam_near(f.far, tc.far))
	}
	oz := fit_bounds(unit, 16.0 / 9.0)
	orbit(&oz, 0.7, -0.3)
	zoom(&oz, 0.5)
	ozf, ozw := bounds_frame(oz, unit), camera_frame(oz)
	far_oz := f32(f64(oz.distance) + 4 * r)
	near_oz := f32(max(f64(oz.distance) - 2 * r, 0.0001 * f64(far_oz)))
	testing.expect(t, cam_near(ozf.near, near_oz) && cam_near(ozf.far, far_oz))
	testing.expect(t, ozf.eye == ozw.eye && ozf.target == ozw.target && ozf.up == ozw.up && ozf.fov_y == ozw.fov_y)
	big_pos, big_neg := math.nextafter(f32(1e12), inf), math.nextafter(f32(1e12), -inf)
	cf := bounds_frame(Camera{distance = 1e12, fov_y = 0.8}, Bounds{{-1, 0, 0}, {1, 0, 0}})
	testing.expect(t, valid_frame(cf) && cf.near == 1e12 && cf.far == big_pos)
	for tc in ([]struct{
		c: Camera,
		eye, up: [3]f32,
		check_up: bool,
	}{
		{{{0, 0, 1e12}, 0, 0, 1e-6, 0.8, .Perspective}, {0, 0, big_pos}, {}, false},
		{{{1e12, 0, 1e12}, math.PI, 0, 1e-6, 0.8, .Perspective}, {1e12, 0, big_neg}, {}, false},
		{{{0, 1, 100}, 0, 1.55, 1e-4, 0.8, .Perspective}, {0, 1, 100}, {0, 0, -1}, true},
		{{{0, 1, 100}, 0, -1.55, 1e-4, 0.8, .Perspective}, {0, 1, 100}, {0, 0, 1}, true},
	}) {
		f := bounds_frame(tc.c, unit)
		testing.expect(t, valid_frame(f) && f.target == tc.c.target)
		if tc.check_up do testing.expect(t, f.eye.z == f.target.z && cam_at(f.up, tc.up))
		else do testing.expect_value(t, f.eye, tc.eye)
	}
	ob := Bounds{{-100, -5, -100}, {100, 5, 100}}
	oc := Camera{{20, 0, 30}, 0.8, 0.6, 0.5, 0.8, .Orthographic}
	of := bounds_frame(oc, ob)
	fwd := linalg.normalize(of.target - of.eye)
	testing.expect(t, valid_frame(of) && of.near < 0)
	for p in box_corners(ob) {
		depth := linalg.dot(p - of.eye, fwd)
		testing.expect(t, depth > of.near && depth < of.far)
	}
	good := camera_frame(DEFAULT_CAMERA)
	ortho := good
	ortho.near, ortho.ortho_height = -10, 4
	bad := [6]Frame{good, good, good, good, good, ortho}
	bad[0].eye, bad[1].near, bad[2].far = good.target, -1, good.near
	bad[3].up, bad[4].fov_y, bad[5].ortho_height = {0, 0, 1}, nan, -4
	testing.expect(t, valid_frame(good) && valid_frame(ortho))
	for bf in bad do testing.expectf(t, !valid_frame(bf), "%v", bf)
	grid_b := [?]Bounds{unit, {{2, 3, 4}, {2, 3, 4}}, {{-1e11, -1e11, -1e11}, {1e11, 1e11, 1e11}},
		{{nan, 0, 0}, {1, 1, 1}}, {{-inf, 0, 0}, {inf, 1, 1}}, {{2, 0, 0}, {1, 1, 1}}}
	for yaw in ([?]f32{0, 15 * math.RAD_PER_DEG, -2.5, 3.1, 40}) {
		for pitch in ([?]f32{-1.56, -1.55, -0.3, 0, 0.9, 1.55, 1.56}) {
			for dist in ([?]f32{1e-6, 1e-4, 0.5, 4, 1e7, 1e12}) {
				for tg in ([?][3]f32{{0, 0, 0}, {0, 1, 100}, {0, 0, 1e12}, {1e12, -1e12, 1e12}}) {
					for b in grid_b {
						cam := Camera{tg, yaw, pitch, dist, 0.8, .Perspective}
						f := bounds_frame(cam, b)
						testing.expect(t, valid_frame(f))
						center, rad, ok := bounds_center_radius(b)
						if ok && linalg.length(center - linalg.array_cast(tg, f64)) > rad do continue
						s := sanitize(cam)
						bef := camera_frame_from_sanitized(s, camera_offset(s))
						if ok {
							bef.far = f32(f64(s.distance) + 4 * rad)
							bef.near = f32(max(f64(s.distance) - 2 * rad, 0.0001 * f64(bef.far)))
						}
						if valid_frame(bef) {
							testing.expect_value(t, transmute([13]u32)f, transmute([13]u32)bef)
						}
					}
				}
			}
		}
	}
}
