package viewport

import "core:testing"
import "core:math"

@(test)
bounds_of_empty_is_refused :: proc(t: ^testing.T) {
	_, ok := bounds_of(nil)
	testing.expect(t, !ok)
}

// The normal sits in the lane next to position.z, so a leak would show as a wrong extent.
@(test)
bounds_of_matches_scalar :: proc(t: ^testing.T) {
	seed := u32(7)
	vertices: [67]Vertex
	want: Bounds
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
		testing.expect(t, ok)
		testing.expect_value(t, got, want)
	}
}

@(test)
mesh_rejects_nonfinite_positions_in_any_vertex :: proc(t: ^testing.T) {
	for bad in ([3]f32{math.nan_f32(), math.inf_f32(1), math.inf_f32(-1)}) {
		for i in 0 ..< 3 {
			vertices: [3]Vertex
			vertices[i].position[i] = bad
			_, ok := check_source(vertices[:], {0, 1, 2})
			testing.expect(t, !ok)
		}
	}
}
