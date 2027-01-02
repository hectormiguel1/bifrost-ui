#+test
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
		out[i] = {
			b.min.x if i & 1 == 0 else b.max.x,
			b.min.y if i & 2 == 0 else b.max.y,
			b.min.z if i & 4 == 0 else b.max.z,
		}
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
	for a in ([3]f32{0, nan, inf}) do testing.expect_value(t, view_projection(c, a), vp)
	for fov in ([4]f32{0, math.PI, nan, inf}) {
		bad := c
		bad.fov_y = fov
		testing.expect_value(t, view_projection(bad, 1.5), want_fov)
	}
	testing.expect_value(t, view_projection(Camera{distance = c.distance}, 1.5), want_fov)

	bad := Camera{target = {nan, 1, inf}, yaw = inf, pitch = nan, distance = -1, fov_y = 0}
	testing.expect_value(t, transmute([13]u32)camera_frame(bad), transmute([13]u32)camera_frame(sanitize(bad)))
	d := camera_frame(c)
	testing.expect(t, d.target == {} && d.up == {0, 1, 0} && cam_at(d.eye, {0, 0, 3}) && d.fov_y == 0.8)
	testing.expect(t, cam_near(d.near, 0.03) && cam_near(d.far, 300))

	degen := []Camera{
		{}, {{nan, 0, 0}, 0, 0, 3, 0.8, .Perspective}, {{}, inf, 0, 3, 0.8, .Perspective},
		{{}, 0, 0, -4, 0.8, .Perspective}, {{3e38, -3e38, 3e38}, 0, 0, 3, 0.8, .Perspective},
	}
	for dc in degen do for v in transmute([16]f32)view_projection(dc, 1.5) do testing.expect(t, finite(v))
	for tc in ([]Camera{c, {{-40, 12, 7}, 2.1, -0.7, 250, 0.5, .Perspective}}) {
		p := ndc(view_projection(tc, 1.3), tc.target)
		testing.expect(t, math.abs(p.x) < 1e-4 && math.abs(p.y) < 1e-4 && p.z > 0 && p.z < 1)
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

	for pr in Projection {
		tc := Camera{{500, 0, -800}, 1, 0, 20, 0.8, pr}
		top_down(&tc)
		tvp := view_projection(tc, 1)
		tu, tr := ndc(tvp, tc.target + {0, 0, -1}), ndc(tvp, tc.target + {1, 0, 0})
		testing.expect(t, tu.y < -0.1 && abs(tu.x) < 1e-3 && tr.x > 0.1 && abs(tr.y) < 1e-3)
		bf := bounds_frame(tc, {{480, -5, -820}, {520, 5, -780}})
		fwd := linalg.normalize(bf.target - bf.eye)
		side := linalg.normalize(linalg.cross(fwd, bf.up))
		testing.expect(t, valid_frame(bf) && side.x > 0.9999 && fwd.y < -0.999)
		if pr == .Orthographic do testing.expect(t, abs(ndc(tvp, tc.target + {0, 10, 0}).y) < 2e-4)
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
		{0, d.distance}, {nan, d.distance}, {1e-9, DISTANCE_MIN}, {1e13, DISTANCE_MAX},
	}) {
		testing.expect_value(t, sanitize(Camera{distance = tc.dist, fov_y = d.fov_y}).distance, tc.want)
	}
	for tc in ([]struct{fov, want: f32}{{0, d.fov_y}, {math.PI, d.fov_y}, {1e-9, FOV_MIN}, {3.1415, math.PI - FOV_MIN}}) {
		testing.expect_value(t, sanitize(Camera{distance = d.distance, fov_y = tc.fov}).fov_y, tc.want)
	}
	oc := d
	orbit(&oc, 0.5, 0.25)
	orbit(&oc, 0.5, 0)
	testing.expect(t, cam_near(oc.yaw, 1) && cam_near(oc.pitch, 0.25))
	for tc in ([]struct{proj: Projection, dp, want: f32}{
		{.Perspective, 10, PITCH_LIMIT}, {.Perspective, -10, -PITCH_LIMIT}, {.Orthographic, 10, ORTHO_PITCH_LIMIT},
	}) {
		oc.projection = tc.proj
		orbit(&oc, 0, tc.dp)
		testing.expect_value(t, oc.pitch, tc.want)
	}
	oc.projection = .Perspective
	before := oc
	orbit(&oc, nan, inf)
	testing.expect(t, oc == before)
	zc := d
	for tc in ([]struct{f, want: f32}{{0.5, 1.5}, {1e-12, DISTANCE_MIN}, {1e30, DISTANCE_MAX}, {nan, DISTANCE_MAX}}) {
		zoom(&zc, tc.f)
		testing.expect(t, cam_near(zc.distance, tc.want))
	}
	for tc in ([]struct{yaw, dx, dy, dist: f32, want: [3]f32}{
		{0, 100, 0, 3, {-0.45, 0, 0}}, {0, 0, 100, 3, {0, 0.45, 0}},
		{math.PI / 2, 100, 0, 3, {0, 0, 0.45}}, {0, -1000, 0, DISTANCE_MAX, {TARGET_MAX, 0, 0}},
	}) {
		pc := Camera{distance = tc.dist, yaw = tc.yaw}
		pan(&pc, tc.dx, tc.dy)
		testing.expect(t, cam_at(pc.target, tc.want))
	}
	gc := Camera{{0, 5, 0}, math.PI / 2, 0, 2, 0.8, .Perspective}
	for tc in ([]struct{dx, dy: f32, want: [3]f32}{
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
	nan_b, inv_b := Bounds{{nan, 0, 0}, {1, 1, 1}}, Bounds{{2, 0, 0}, {1, 1, 1}}
	testing.expect(t, cam_at(frame_bounds(inv_b, 0.8).target, {1.5, 0.5, 0.5}))
	for tc in ([]struct{b: Bounds, fov: f32}{{{{1, 2, 3}, {1, 2, 3}}, 0.8}, {nan_b, 0.8}, {unit, 0}}) {
		testing.expect_value(t, frame_bounds(tc.b, tc.fov), DEFAULT_CAMERA)
	}
	for b in ([2]Bounds{nan_b, inv_b}) do testing.expect_value(t, fit_bounds(b, 1), DEFAULT_CAMERA)
	r64, sin_half := math.sqrt(f64(3)), math.sin(f64(DEFAULT_CAMERA.fov_y) * 0.5)
	for tc in ([]struct{b: Bounds, aspect: f32, target: [3]f32, dist: f32}{
		{unit, 16.0 / 9.0, {}, f32(r64 / sin_half * 1.1)},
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
	for h in ([2]f32{1e-5, 1e11}) {
		for k in ([2][3]f32{{0, 0, 0}, {-3, 1, 2}}) {
			center := k * h
			b := Bounds{center - {h, h, h}, center + {h, h, h}}
			cam := frame_bounds(b, 0.8)
			vp := view_projection(cam, 1)
			testing.expect(t, cam != DEFAULT_CAMERA && sanitize(cam) == cam)
			for p in box_corners(b) {
				n := ndc(vp, p)
				testing.expect(t, math.abs(n.x) <= 1 && math.abs(n.y) <= 1 && n.z > 0 && n.z < 1)
			}
		}
	}
	_ = inf
}

@(test)
camera_bounds_frame_and_valid_frame :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	unit, r := Bounds{{-1, -1, -1}, {1, 1, 1}}, math.sqrt(f64(3))
	fc := Camera{{1, 2, 3}, 0.5, 0.2, 7, 0.9, .Perspective}
	testing.expect_value(t, bounds_frame(fc, Bounds{{nan, 0, 0}, {1, 1, 1}}), camera_frame(fc))
	for tc in ([]struct{c: Camera, b: Bounds, near, far: f32}{
		{{{}, 0, 0, 0.5, 0.8, .Perspective}, unit, f32(0.0001 * (0.5 + 4 * r)), f32(0.5 + 4 * r)},
		{{{0, 0, -5}, 0, 0, 10, 0.8, .Perspective}, unit, f32(5 - r), f32(10 + 4 * r)},
	}) {
		f := bounds_frame(tc.c, tc.b)
		testing.expect(t, valid_frame(f) && cam_near(f.near, tc.near) && cam_near(f.far, tc.far))
	}
	big_pos := math.nextafter(f32(1e12), inf)
	cf := bounds_frame(Camera{distance = 1e12, fov_y = 0.8}, Bounds{{-1, 0, 0}, {1, 0, 0}})
	testing.expect(t, valid_frame(cf) && cf.near == 1e12 && cf.far == big_pos)
	pf := bounds_frame(Camera{{0, 1, 100}, 0, 1.55, 1e-4, 0.8, .Perspective}, unit)
	testing.expect(t, valid_frame(pf) && pf.eye.z == pf.target.z && cam_at(pf.up, {0, 0, -1}))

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

	for pitch in ([3]f32{-1.56, 0.3, 1.55}) {
		for dist in ([3]f32{1e-6, 4, 1e12}) {
			for b in ([3]Bounds{unit, {{nan, 0, 0}, {1, 1, 1}}, {{-1e11, -1e11, -1e11}, {1e11, 1e11, 1e11}}}) {
				testing.expect(t, valid_frame(bounds_frame(Camera{{0, 1, 100}, 2.1, pitch, dist, 0.8, .Perspective}, b)))
			}
		}
	}
}
