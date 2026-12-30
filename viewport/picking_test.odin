package viewport

import "core:math"
import "core:math/linalg"
import "core:testing"

@(test)
project_unproject_and_clip :: proc(t: ^testing.T) {
	w, h, nan, inf := f32(640), f32(360), math.nan_f32(), math.inf_f32(1)
	cameras := []Camera{
		{distance = 3, fov_y = 0.8}, {{-40, 12, 7}, 2.1, -0.7, 25, 0.5, .Perspective},
		{{3, 1, -2}, 0.4, 0.6, 8, 0.8, .Orthographic}, {{3, 1, -2}, -1, ORTHO_PITCH_LIMIT, 8, 0.8, .Orthographic},
		{{3, 1, -2}, 2, -ORTHO_PITCH_LIMIT, 8, 0.8, .Orthographic},
	}
	for c in cameras {
		v, ok := view_of(c, w, h)
		vp := view_projection(c, w / h)
		testing.expect(t, ok)
		for o in ([?][3]f32{{}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {-0.7, 0.4, 1.1}}) {
			p := c.target + o
			clip := vp * [4]f32{p.x, p.y, p.z, 1}
			want := (clip.xy / clip.w + 1) * 0.5 * [2]f32{w, h}
			px, depth, seen := project(v, p)
			ray, uok := unproject(v, px)
			rel := linalg.array_cast(p, f64) - ray.origin
			along := linalg.dot(rel, ray.direction)
			testing.expectf(t, seen && linalg.length(px - want) < 0.05, "%v at %v: %v vs %v", c, o, px, want)
			if c.projection == .Perspective do testing.expect(t, abs(depth - clip.w) < 1e-3)
			testing.expect(t, uok && abs(linalg.length(ray.direction) - 1) < 1e-9 && along > 0)
			testing.expectf(t, linalg.length(rel - ray.direction * along) < 1e-4, "%v at %v misses", c, o)
		}
	}
	far, _ := view_of(Camera{target = {1e6, 0, 0}, distance = 3, fov_y = 0.8}, 100, 100)
	fpx, _, fok := project(far, {1e6 + 0.5, 0, 0})
	testing.expect(t, fok && abs(f64(fpx.x) - (50 + 50 * 0.5 / (3 * math.tan(f64(0.4))))) < 1e-3)

	v, _ := view_of(DEFAULT_CAMERA, w, h)
	for p in ([?][3]f32{{0, 0, 3}, {0, 0, 2.98}, {0, 0, 10}, {nan, 0, 0}, {inf, 0, 0}}) {
		_, _, ok := project(v, p)
		testing.expectf(t, !ok, "%v", p)
	}
	for size in ([?][2]f32{{0, 1}, {1, -1}, {nan, 1}, {1, inf}}) {
		bad, ok := view_of(DEFAULT_CAMERA, size.x, size.y)
		_, uok := unproject(bad, {0, 0})
		_, _, pok := project(bad, {})
		_, _, sok := project_segment(bad, {}, {1, 0, 0})
		testing.expectf(t, !ok && !uok && !pok && !sok, "%v", size)
	}
	_, uok := unproject(v, {nan, 0})
	ov, _ := view_of({projection = .Orthographic, distance = 3, fov_y = 0.8}, w, h)
	_, _, ook := project(ov, {0, 0, 10})
	testing.expect(t, !uok && ook)

	sv, _ := view_of(DEFAULT_CAMERA, 100, 100)
	for c in ([]struct{
		a, b: [3]f32,
		pa, pb: [2]f32,
		ok: bool,
	}{
		{{-100, 0, 0}, {100, 0, 0}, {0, 50}, {100, 50}, true}, {{0, 0, 0}, {0, 100, 0}, {50, 50}, {50, 0}, true},
		{{0, 0, 0}, {1, 0, 10}, {50, 50}, {100, 50}, true}, {{1, 0, 10}, {0, 0, 0}, {100, 50}, {50, 50}, true},
		{{0, 0, 5}, {1, 0, 10}, {}, {}, false}, {{-1, 50, 0}, {1, 50, 0}, {}, {}, false},
		{{0, 0, 0}, {0, nan, 0}, {}, {}, false},
	}) {
		pa, pb, ok := project_segment(sv, c.a, c.b)
		testing.expectf(t, ok == c.ok && linalg.length(pa - c.pa) < 1e-2 && linalg.length(pb - c.pb) < 1e-2, "%v", c)
	}
	for near in ([2]f64{0, -1}) {
		bad := sv
		bad.near = near
		_, _, pok := project(bad, {})
		_, _, sok := project_segment(bad, {}, {1, 0, 0})
		_, bad_uok := unproject(bad, {50, 50})
		testing.expect(t, !pok && !sok && !bad_uok)
	}
	tiny := sv
	tiny.half = {1e-308, 1e-308}
	pa, pb, ok := project_segment(tiny, {-1e30, 0, 0}, {1e30, 0, 0})
	testing.expect(t, !ok && pa == {} && pb == {})
}
