package viewport

import "base:intrinsics"
import "core:simd"

// The shaders read position, normal, uv and color. joints and weights are carried for callers that skin on the CPU.
Vertex :: struct {
	position:               [3]f32,
	normal:                 [4]i16, // snorm16, w unused
	uv:                     [2]f32,
	color, joints, weights: [4]u8,
}
#assert(size_of(Vertex) == 40)

Bounds :: struct {
	min, max: [3]f32,
}

// One mesh's CPU source. The upload call borrows it.
Mesh_Slice :: struct {
	vertices: []Vertex,
	indices:  []u16, // triangle list
}

// Lane 3 reads the first normal bytes and is discarded, so the 16-byte load stays inside the vertex.
bounds_of :: proc(vertices: []Vertex) -> (Bounds, bool) {
	if len(vertices) == 0 || !finite3(vertices[0].position) do return {}, false
	lo := intrinsics.unaligned_load(cast(^#simd[4]f32)&vertices[0].position)
	hi := lo
	for &v in vertices[1:] {
		// SIMD min/max can hide a NaN when the following vertex is finite.
		if !finite3(v.position) do return {}, false
		p := intrinsics.unaligned_load(cast(^#simd[4]f32)&v.position)
		lo, hi = simd.min(lo, p), simd.max(hi, p)
	}
	a, b := simd.to_array(lo), simd.to_array(hi)
	return {{a[0], a[1], a[2]}, {b[0], b[1], b[2]}}, true
}
