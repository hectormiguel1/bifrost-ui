package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"

@(private = "file")
W, H :: f32(640), f32(360)

@(private = "file")
CAMERAS := [?]Camera{
	{distance = 3, fov_y = 0.8},
	{target = {-40, 12, 7}, yaw = 2.1, pitch = -0.7, distance = 25, fov_y = 0.5},
	{target = {3, 1, -2}, yaw = 0.4, pitch = 0.6, distance = 8, fov_y = 0.8, projection = .Orthographic},
	{target = {3, 1, -2}, yaw = -1, pitch = ORTHO_PITCH_LIMIT, distance = 8, fov_y = 0.8, projection = .Orthographic},
	{target = {3, 1, -2}, yaw = 2, pitch = -ORTHO_PITCH_LIMIT, distance = 8, fov_y = 0.8, projection = .Orthographic},
}

// project must agree with the matrix the renderer draws with.
@(test)
project_matches_view_projection :: proc(t: ^testing.T) {
	for c in CAMERAS {
		v, ok := view_of(c, W, H)
		testing.expect(t, ok)
		vp := view_projection(c, W / H)
		for o in ([?][3]f32{{}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {-0.7, 0.4, 1.1}}) {
			p := c.target + o
			clip := vp * [4]f32{p.x, p.y, p.z, 1}
			want := (clip.xy / clip.w + 1) * 0.5 * [2]f32{W, H}
			px, depth, seen := project(v, p)
			testing.expect(t, seen)
			testing.expectf(t, linalg.length(px - want) < 0.05, "%v at %v: got %v, want %v", c, o, px, want)
			if c.projection == .Perspective do testing.expect(t, abs(depth - clip.w) < 1e-3)
		}
	}
}

@(test)
unproject_inverts_project :: proc(t: ^testing.T) {
	for c in CAMERAS {
		v, _ := view_of(c, W, H)
		for o in ([?][3]f32{{}, {0.5, -0.3, 0.2}, {-1, 0.6, -0.9}}) {
			p := c.target + o
			px, _, _ := project(v, p)
			ray, ok := unproject(v, px)
			testing.expect(t, ok)
			testing.expect(t, abs(linalg.length(ray.direction) - 1) < 1e-9)
			rel := linalg.array_cast(p, f64) - ray.origin
			along := linalg.dot(rel, ray.direction)
			testing.expect(t, along > 0)
			testing.expectf(t, linalg.length(rel - ray.direction * along) < 1e-4, "%v at %v misses", c, o)
		}
	}
}

// f32 math at a 1e6 target steps by 0.06 units. The f64 basis still resolves the offset.
@(test)
project_keeps_precision_far_from_origin :: proc(t: ^testing.T) {
	c := Camera{target = {1e6, 0, 0}, distance = 3, fov_y = 0.8}
	v, _ := view_of(c, 100, 100)
	px, _, ok := project(v, {1e6 + 0.5, 0, 0})
	testing.expect(t, ok)
	testing.expect(t, abs(f64(px.x) - (50 + 50 * 0.5 / (3 * math.tan(f64(0.4))))) < 1e-3)
}

@(test)
project_rejects_unseen_and_bad_input :: proc(t: ^testing.T) {
	nan, inf := math.nan_f32(), math.inf_f32(1)
	v, _ := view_of(DEFAULT_CAMERA, W, H) // eye at z = 3, near 0.03
	for p in ([?][3]f32{{0, 0, 3}, {0, 0, 2.98}, {0, 0, 10}, {nan, 0, 0}, {inf, 0, 0}}) {
		_, _, ok := project(v, p)
		testing.expectf(t, !ok, "%v", p)
	}
	for size in ([?][2]f32{{0, 1}, {1, -1}, {nan, 1}, {1, inf}}) {
		bad, ok := view_of(DEFAULT_CAMERA, size.x, size.y)
		testing.expectf(t, !ok, "%v", size)
		_, uok := unproject(bad, {0, 0})
		_, _, pok := project(bad, {0, 0, 0})
		_, _, sok := project_segment(bad, {0, 0, 0}, {1, 0, 0})
		testing.expect(t, !uok && !pok && !sok)
	}
	_, ok := unproject(v, {nan, 0})
	testing.expect(t, !ok)

	// An orthographic view has no eye point, so geometry behind the eye still projects.
	ortho := DEFAULT_CAMERA
	ortho.projection = .Orthographic
	v, _ = view_of(ortho, W, H)
	_, _, ok = project(v, {0, 0, 10})
	testing.expect(t, ok)
}

@(test)
project_segment_clips :: proc(t: ^testing.T) {
	v, _ := view_of(DEFAULT_CAMERA, 100, 100)
	Case :: struct {
		a, b:   [3]f32,
		pa, pb: [2]f32,
		ok:     bool,
	}
	cases := [?]Case{
		{{-100, 0, 0}, {100, 0, 0}, {0, 50}, {100, 50}, true}, // both image edges
		{{0, 0, 0}, {0, 100, 0}, {50, 50}, {50, 0}, true}, // up is toward pixel row 0
		{{0, 0, 0}, {1, 0, 10}, {50, 50}, {100, 50}, true}, // b is behind the eye
		{{1, 0, 10}, {0, 0, 0}, {100, 50}, {50, 50}, true},
		{{0, 0, 5}, {1, 0, 10}, {}, {}, false}, // all behind
		{{-1, 50, 0}, {1, 50, 0}, {}, {}, false}, // above the image
		{{0, 0, 0}, {0, math.nan_f32(), 0}, {}, {}, false},
	}
	for c in cases {
		pa, pb, ok := project_segment(v, c.a, c.b)
		testing.expect_value(t, ok, c.ok)
		testing.expectf(t, linalg.length(pa - c.pa) < 1e-2 && linalg.length(pb - c.pb) < 1e-2, "%v: got %v %v", c, pa, pb)
	}

	// Perspective view with non-positive near is rejected.
	for near in ([2]f64{0, -1}) {
		bad := v
		bad.near = near
		_, _, pok := project(bad, {0, 0, 0})
		_, _, sok := project_segment(bad, {0, 0, 0}, {1, 0, 0})
		_, uok := unproject(bad, {50, 50})
		testing.expect(t, !pok && !sok && !uok)
	}

	// Extreme depth producing non-finite pixel coordinates is rejected cleanly.
	tiny := v
	tiny.half = {1e-308, 1e-308}
	pa, pb, ok := project_segment(tiny, {-1e30, 0, 0}, {1e30, 0, 0})
	testing.expect(t, !ok && pa == {} && pb == {})
}
