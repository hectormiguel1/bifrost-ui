#+test
package viewport

import "core:math"
import "core:testing"

@(test)
mesh_bounds_and_validation :: proc(t: ^testing.T) {
	_, empty := bounds_of(nil)
	testing.expect(t, !empty)
	seed, vertices, want := u32(7), [67]Vertex{}, Bounds{}
	for &v, i in vertices {
		for &p in v.position {
			seed = seed * 1664525 + 1013904223
			p = f32(seed >> 8) / f32(1 << 24) * 200 - 100
		}
		v.normal = {i16(i), -1, 2, 3}
		if i == 0 do want = {v.position, v.position}
		for k in 0 ..< 3 {
			want.min[k] = min(want.min[k], v.position[k])
			want.max[k] = max(want.max[k], v.position[k])
		}
		got, ok := bounds_of(vertices[:i + 1])
		testing.expect(t, ok && got == want)
	}
	for bad in ([3]f32{math.nan_f32(), math.inf_f32(1), math.inf_f32(-1)}) {
		for i in 0 ..< 3 {
			tri: [3]Vertex
			tri[i].position[i] = bad
			_, ok := check_source(tri[:], {0, 1, 2})
			testing.expect(t, !ok)
		}
	}
}
