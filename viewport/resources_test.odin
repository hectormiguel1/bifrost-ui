package viewport

import "core:math/linalg"
@(require) import "core:slice"
import "core:testing"
import vk "vendor:vulkan"

@(test)
upload_mesh_nil_context_refused :: proc(t: ^testing.T) {
	verts := [3]Vertex{}
	idx := [3]u16{0, 1, 2}
	m: Mesh
	testing.expect_value(t, upload_mesh(nil, &m, verts[:], idx[:]), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, m == Mesh{})
}

@(test)
mesh_round_trip :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)

	// 86 KB of data: two staging chunks on a 64 KiB staging buffer.
	VERTS :: 2000
	INDICES :: 3000
	verts := make([]Vertex, VERTS)
	defer delete(verts)
	for &v, i in verts {
		v.position = {f32(i), -f32(i), f32(i % 7)}
	}
	indices := make([]u16, INDICES)
	defer delete(indices)
	for &x, i in indices {
		x = u16((i * 7) % VERTS)
	}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, indices), vk.Result.SUCCESS)
	testing.expect_value(t, m.vertex_bytes, vk.DeviceSize(VERTS * size_of(Vertex)))
	testing.expect_value(t, m.index_count, u32(INDICES))
	testing.expect_value(t, m.bounds.min, [3]f32{0, -(VERTS - 1), 0})
	testing.expect_value(t, m.bounds.max, [3]f32{VERTS - 1, 0, 6})

	vbytes := slice.to_bytes(verts)
	ibytes := slice.to_bytes(indices)
	want := make([]u8, len(vbytes) + len(ibytes))
	defer delete(want)
	copy(want, vbytes)
	copy(want[len(vbytes):], ibytes)
	out := make([]u8, len(want))
	defer delete(out)
	testing.expect_value(t, test_read_buffer(&g.c, m.buffer, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, want))

	destroy_mesh(&g.c, &m)
	testing.expect(t, m == Mesh{})
}

@(test)
mesh_fault_leaves_zero :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	verts := [3]Vertex{}
	idx := [3]u16{0, 1, 2}
	orig := g.c.h.api
	fault := orig^
	fault.QueueSubmit = test_fail_queue_submit
	g.c.h.api = &fault
	m: Mesh
	testing.expect_value(t, upload_mesh(&g.c, &m, verts[:], idx[:]), vk.Result.ERROR_DEVICE_LOST)
	g.c.h.api = orig
	testing.expect(t, m == Mesh{})
}


@(test)
upload_rgba_rejections :: proc(t: ^testing.T) {
	px := make([]u8, 4 * 3 * 2)
	defer delete(px)
	tgt: Texture

	// Nil and non-zero targets are refused before anything else is read.
	res, reason := upload_rgba(nil, nil, 3, 2, px)
	testing.expect_value(t, res, vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, reason, "invalid texture target")
	used := Texture{flip_v = true}
	res, reason = upload_rgba(nil, &used, 3, 2, px)
	testing.expect_value(t, res, vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, reason, "invalid texture target")
	testing.expect(t, used.flip_v)

	// Extents are checked before the size product: max(int) squared would overflow.
	for ext in ([?][2]int{{0, 2}, {3, 0}, {-1, 2}, {MAX_EXTENT + 1, 1}, {1, MAX_EXTENT + 1}, {max(int), 2}, {max(int), max(int)}}) {
		res, reason = upload_rgba(nil, &tgt, ext[0], ext[1], px)
		testing.expect_value(t, res, vk.Result.ERROR_FORMAT_NOT_SUPPORTED)
		testing.expect_value(t, reason, "texture extent is out of range")
		testing.expect(t, tgt == Texture{})
	}

	res, reason = upload_rgba(nil, &tgt, 3, 2, px[:23])
	testing.expect_value(t, res, vk.Result.ERROR_FORMAT_NOT_SUPPORTED)
	testing.expect_value(t, reason, "rgba size does not match extent")
	testing.expect(t, tgt == Texture{})

	res, reason = upload_rgba(nil, &tgt, 3, 2, px)
	testing.expect_value(t, res, vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, reason, "invalid upload context")
	testing.expect(t, tgt == Texture{})
}

@(test)
upload_rgba_readback :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	// Non-square 3x2, display order, not flipped.
	src := make([]u8, 3 * 2 * 4)
	defer delete(src)
	test_pattern(src, 9)
	tgt: Texture
	defer destroy_texture(&g.c, &tgt)
	res, reason := upload_rgba(&g.c, &tgt, 3, 2, src)
	testing.expect_value(t, res, vk.Result.SUCCESS)
	testing.expect_value(t, reason, "")
	testing.expect_value(t, tgt.image.format, vk.Format.R8G8B8A8_UNORM)
	testing.expect_value(t, tgt.image.mips, u32(1))
	testing.expect(t, !tgt.flip_v)

	out := make([]u8, len(src))
	defer delete(out)
	testing.expect_value(t, download_image(&g.c, tgt.image, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, src))

	// Destroyed, then reused on the same target.
	destroy_texture(&g.c, &tgt)
	testing.expect(t, tgt == Texture{})
	res, _ = upload_rgba(&g.c, &tgt, 3, 2, src)
	testing.expect_value(t, res, vk.Result.SUCCESS)
	testing.expect_value(t, download_image(&g.c, tgt.image, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, src))
}

@(test)
upload_rgba_submit_fault_leaves_zero :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	px := make([]u8, 4 * 4 * 4)
	defer delete(px)
	orig := g.c.h.api
	fault := orig^
	fault.QueueSubmit = test_fail_queue_submit
	g.c.h.api = &fault
	tgt: Texture
	res, _ := upload_rgba(&g.c, &tgt, 4, 4, px)
	g.c.h.api = orig
	testing.expect_value(t, res, vk.Result.ERROR_DEVICE_LOST)
	testing.expect(t, tgt == Texture{})
}

// Device image limit: a 3x2 upload is refused with a reason before any Vulkan call.
@(test)
upload_device_limit_rejects :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	g.c.max_image = 2
	px := make([]u8, 3 * 2 * 4)
	defer delete(px)
	tgt: Texture
	res, reason := upload_rgba(&g.c, &tgt, 3, 2, px)
	testing.expect_value(t, res, vk.Result.ERROR_FORMAT_NOT_SUPPORTED)
	testing.expect_value(t, reason, "texture extent exceeds device limit")
	testing.expect(t, tgt == Texture{})
}

// One triangle inside grid cell i of cols x cols (NDC, z 0.5): one draw per mesh, cells never overlap.
@(private = "file")
test_cell_triangle :: proc(i, cols: int) -> ([3]Vertex, [3]u16) {
	sz := f32(2) / f32(cols)
	cx := -1 + (f32(i % cols) + 0.5) * sz
	cy := -1 + (f32(i / cols) + 0.5) * sz
	h := 0.4 * sz
	vs := [3]Vertex {
		{position = {cx - h, cy - h, 0.5}},
		{position = {cx + h, cy - h, 0.5}},
		{position = {cx, cy + h, 0.5}},
	}
	return vs, {0, 1, 2}
}

// Renders one draw per mesh with an identity view into a size x size target; returns RGBA8 pixels (caller frees).
@(private = "file")
test_render_meshes :: proc(t: ^testing.T, c: ^Context, meshes: []Mesh, size: u32) -> []u8 {
	r: Renderer
	defer renderer_destroy(c, &r)
	if !testing.expect_value(t, renderer_init(c, &r), vk.Result.SUCCESS) do return nil
	tgt: Target
	defer target_destroy(c, &tgt)
	if !testing.expect_value(t, target_init(c, &r, &tgt, size, size), vk.Result.SUCCESS) do return nil
	draws := make([]Draw, len(meshes))
	defer delete(draws)
	for i in 0 ..< len(meshes) {
		draws[i] = {mesh = &meshes[i]}
	}
	testing.expect_value(t, render(c, &r, &tgt, linalg.MATRIX4F32_IDENTITY, draws), vk.Result.SUCCESS)
	out := make([]u8, int(size) * int(size) * 4)
	testing.expect_value(t, download_image(c, tgt.color, out), vk.Result.SUCCESS)
	return out
}

// True when every one of the cols x cols cells holds a pixel different from the corner (clear) pixel.
@(private = "file")
test_cells_drawn :: proc(pix: []u8, size, cols, count: int) -> bool {
	for i in 0 ..< count {
		ix, iy := i % cols, i / cols
		drawn := false
		for y in iy * size / cols ..< (iy + 1) * size / cols {
			for x in ix * size / cols ..< (ix + 1) * size / cols {
				p := (y * size + x) * 4
				if !slice_equal4(pix[p:p + 4], pix[0:4]) {
					drawn = true
				}
			}
		}
		if !drawn do return false
	}
	return true
}

@(private = "file")
slice_equal4 :: proc(a, b: []u8) -> bool {
	return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3]
}

// Expected readback of a mesh: vertex bytes then index bytes.
@(private = "file")
test_mesh_bytes :: proc(src: Mesh_Slice) -> []u8 {
	vb := slice.to_bytes(src.vertices)
	ib := slice.to_bytes(src.indices)
	out := make([]u8, len(vb) + len(ib))
	copy(out, vb)
	copy(out[len(vb):], ib)
	return out
}

@(test)
batch_pixels_match_loop :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	cols :: 2
	tv: [4][3]Vertex
	ti: [4][3]u16
	srcs: [4]Mesh_Slice
	for i in 0 ..< 4 {
		tv[i], ti[i] = test_cell_triangle(i, cols)
		srcs[i] = {tv[i][:], ti[i][:]}
	}

	loop: [4]Mesh
	for i in 0 ..< 4 {
		testing.expect_value(t, upload_mesh(&g.c, &loop[i], srcs[i].vertices, srcs[i].indices), vk.Result.SUCCESS)
	}
	pix_loop := test_render_meshes(t, &g.c, loop[:], 64)
	defer delete(pix_loop)
	for &m in loop {
		destroy_mesh(&g.c, &m)
	}

	batch: [4]Mesh
	testing.expect_value(t, upload_meshes(&g.c, batch[:], srcs[:]), vk.Result.SUCCESS)
	pix_batch := test_render_meshes(t, &g.c, batch[:], 64)
	defer delete(pix_batch)
	for &m in batch {
		destroy_mesh(&g.c, &m)
	}

	testing.expect(t, slice.equal(pix_loop, pix_batch))
	testing.expect(t, test_cells_drawn(pix_batch, 64, cols, 4))
}

@(test)
batch_live_slot_survives :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	tv: [3][3]Vertex
	ti: [3][3]u16
	srcs: [3]Mesh_Slice
	for i in 0 ..< 3 {
		tv[i], ti[i] = test_cell_triangle(i, 2)
		srcs[i] = {tv[i][:], ti[i][:]}
	}
	live: Mesh
	defer destroy_mesh(&g.c, &live)
	testing.expect_value(t, upload_mesh(&g.c, &live, srcs[1].vertices, srcs[1].indices), vk.Result.SUCCESS)

	// Slot 1 is live: the whole batch is refused, and the live mesh keeps its buffer and contents.
	slots := []Mesh{{}, live, {}}
	testing.expect_value(t, upload_meshes(&g.c, slots, srcs[:]), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, slots[0] == Mesh{} && slots[2] == Mesh{})
	testing.expect(t, slots[1] == live)

	want := test_mesh_bytes(srcs[1])
	defer delete(want)
	got := make([]u8, len(want))
	defer delete(got)
	testing.expect_value(t, test_read_buffer(&g.c, slots[1].buffer, got), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(got, want))

	pix := test_render_meshes(t, &g.c, slots[1:2], 32)
	defer delete(pix)
	testing.expect(t, test_cells_drawn(pix, 32, 1, 1))
}

@(test)
batch_bad_last_source_zero :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	tv: [2][3]Vertex
	ti: [2][3]u16
	srcs: [3]Mesh_Slice
	for i in 0 ..< 2 {
		tv[i], ti[i] = test_cell_triangle(i, 2)
		srcs[i] = {tv[i][:], ti[i][:]}
	}
	// Last source: its index 2 points past its two vertices.
	srcs[2] = {tv[1][:2], ti[1][:]}

	meshes := make([]Mesh, 3)
	defer delete(meshes)
	testing.expect_value(t, upload_meshes(&g.c, meshes, srcs[:]), vk.Result.ERROR_INITIALIZATION_FAILED)
	for m in meshes {
		testing.expect(t, m == Mesh{})
	}
}

@(test)
batch_rejects_bad_shapes :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	tv, ti := test_cell_triangle(0, 1)
	src := Mesh_Slice{tv[:], ti[:]}
	two := []Mesh{{}, {}}
	one := []Mesh_Slice{src}
	none: []Mesh_Slice
	empty_idx := Mesh_Slice{tv[:], nil}
	empty_meshes: []Mesh

	testing.expect_value(t, upload_meshes(&g.c, two, one), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, upload_meshes(&g.c, two[:0], one), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, upload_meshes(&g.c, empty_meshes, none), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, upload_meshes(&g.c, two[:1], []Mesh_Slice{empty_idx}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, two[0] == Mesh{} && two[1] == Mesh{})
}

@(test)
batch_splits_staging :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	// 64 KiB staging: each 30000-vertex mesh (1.4 MB) is far larger than one batch, and they pack across batch boundaries.
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)

	sizes := [3]int{30000, 3, 30000}
	srcs: [3]Mesh_Slice
	for n, i in sizes {
		vs := make([]Vertex, n)
		is := make([]u16, 3 * (n - 2))
		for &v, j in vs {
			v.position = {f32(i), f32(j), f32(j % 17)}
		}
		for k in 0 ..< n - 2 {
			is[3 * k], is[3 * k + 1], is[3 * k + 2] = u16(k), u16(k + 1), u16(k + 2)
		}
		srcs[i] = {vs, is}
	}
	defer {
		for s in srcs {
			delete(s.vertices)
			delete(s.indices)
		}
	}

	meshes := make([]Mesh, 3)
	defer delete(meshes)
	testing.expect_value(t, upload_meshes(&g.c, meshes, srcs[:]), vk.Result.SUCCESS)
	defer {
		for &m in meshes {
			destroy_mesh(&g.c, &m)
		}
	}
	for i in 0 ..< 3 {
		want := test_mesh_bytes(srcs[i])
		defer delete(want)
		got := make([]u8, len(want))
		defer delete(got)
		testing.expect_value(t, test_read_buffer(&g.c, meshes[i].buffer, got), vk.Result.SUCCESS)
		testing.expect(t, slice.equal(got, want))
	}
}

// Failures leave every slot zero and the context reusable. A leaked buffer or memory object is reported by the
// validation layer when the device is destroyed, so run this with the layer on to see leaks.
@(test)
batch_failure_leaves_nothing :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	tv: [3][3]Vertex
	ti: [3][3]u16
	srcs: [3]Mesh_Slice
	for i in 0 ..< 3 {
		tv[i], ti[i] = test_cell_triangle(i, 2)
		srcs[i] = {tv[i][:], ti[i][:]}
	}
	orig := g.c.h.api

	// Submit fails on the first flush: buffers were created and must be destroyed.
	submit_fault := orig^
	submit_fault.QueueSubmit = test_fail_queue_submit
	g.c.h.api = &submit_fault
	meshes := make([]Mesh, 3)
	defer delete(meshes)
	res := upload_meshes(&g.c, meshes, srcs[:])
	g.c.h.api = orig
	testing.expect_value(t, res, vk.Result.ERROR_DEVICE_LOST)
	for m in meshes {
		testing.expect(t, m == Mesh{})
	}

	// Memory allocation fails for the third buffer: the first two are destroyed.
	test_alloc_inner = orig.AllocateMemory
	test_alloc_budget = 2
	alloc_fault := orig^
	alloc_fault.AllocateMemory = test_budget_allocate
	g.c.h.api = &alloc_fault
	res = upload_meshes(&g.c, meshes, srcs[:])
	g.c.h.api = orig
	testing.expect_value(t, res, vk.Result.ERROR_OUT_OF_DEVICE_MEMORY)
	for m in meshes {
		testing.expect(t, m == Mesh{})
	}

	// The same context still uploads.
	testing.expect_value(t, upload_meshes(&g.c, meshes, srcs[:]), vk.Result.SUCCESS)
	for &m in meshes {
		destroy_mesh(&g.c, &m)
	}
}

@(private = "file")
test_alloc_inner: vk.ProcAllocateMemory

@(private = "file")
test_alloc_budget: int

@(private = "file")
test_budget_allocate :: proc "system" (d: vk.Device, info: ^vk.MemoryAllocateInfo, alloc: ^vk.AllocationCallbacks, mem: ^vk.DeviceMemory) -> vk.Result {
	if test_alloc_budget == 0 {
		return .ERROR_OUT_OF_DEVICE_MEMORY
	}
	test_alloc_budget -= 1
	return test_alloc_inner(d, info, alloc, mem)
}

// Offline: check_source is the whole validation of one source. It needs no device.
@(test)
check_source_units :: proc(t: ^testing.T) {
	vs := [3]Vertex{{position = {-1, 2, 0}}, {position = {3, -4, 5}}, {position = {0, 0, 1}}}
	ix := [3]u16{0, 1, 2}

	b, ok := check_source(vs[:], ix[:])
	testing.expect(t, ok)
	testing.expect_value(t, b.min, [3]f32{-1, -4, 0})
	testing.expect_value(t, b.max, [3]f32{3, 2, 5})

	_, ok = check_source(nil, ix[:])
	testing.expect(t, !ok) // no vertices
	_, ok = check_source(vs[:], nil)
	testing.expect(t, !ok) // no indices

	// Partial triangles: 1, 2, 4 and 5 indices. Every index is in range, so only the length check can refuse them.
	partial := [5]u16{0, 1, 2, 0, 1}
	for n in ([?]int{1, 2, 4, 5}) {
		_, ok = check_source(vs[:], partial[:n])
		testing.expect(t, !ok)
	}

	// An index equal to len(vertices) is out of range; the largest u16 is out of range too.
	past := [3]u16{0, 1, 3}
	_, ok = check_source(vs[:], past[:])
	testing.expect(t, !ok)
	top := [3]u16{0, 1, max(u16)}
	_, ok = check_source(vs[:], top[:])
	testing.expect(t, !ok)

	// SIMD path (>= 8 indices) and scalar tail: valid and out-of-range at chunk boundaries.
	for n in ([?]int{9, 15, 24}) {
		buf: [24]u16
		_, ok = check_source(vs[:], buf[:n])
		testing.expect(t, ok)
		for bad in ([?]int{0, 7, 8, n - 1}) {
			buf[bad] = 3
			_, ok = check_source(vs[:], buf[:n])
			testing.expectf(t, !ok, "len=%d bad=%d should fail", n, bad)
			buf[bad] = 0
		}
	}

	// Oversize lengths over one-element backing arrays: refused before any element is read.
	one_v: [1]Vertex
	huge_v := ([^]Vertex)(&one_v[0])[:max(int) / size_of(Vertex) + 1]
	_, ok = check_source(huge_v, ix[:])
	testing.expect(t, !ok)
	when size_of(int) == 8 {
		one_i: [1]u16
		huge_i := ([^]u16)(&one_i[0])[:int(max(u32)) + 1]
		_, ok = check_source(vs[:], huge_i)
		testing.expect(t, !ok)
	}

	// Each length passes its own limit; only the byte sum overflows int.
	sum_v := ([^]Vertex)(&one_v[0])[:max(int) / size_of(Vertex)]
	sum_i: [18]u16
	#assert(max(int) % size_of(Vertex) < size_of(sum_i))
	_, ok = check_source(sum_v, sum_i[:])
	testing.expect(t, !ok)
}

// Live: a partial triangle or an out-of-range index refuses the whole batch and leaves every slot zero; the context still uploads.
@(test)
batch_rejects_partial_and_range_live :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	tv0, ti0 := test_cell_triangle(0, 2)
	tv1, ti1 := test_cell_triangle(1, 2)
	good := Mesh_Slice{tv0[:], ti0[:]}
	good2 := Mesh_Slice{tv1[:], ti1[:]}
	partial := Mesh_Slice{tv0[:], ti0[:2]}
	oor_idx := [3]u16{0, 1, 3} // 3 == len(vertices)
	oor := Mesh_Slice{tv0[:], oor_idx[:]}

	for bad in ([2]Mesh_Slice{partial, oor}) {
		meshes := []Mesh{{}, {}}
		testing.expect_value(t, upload_meshes(&g.c, meshes, []Mesh_Slice{good, bad}), vk.Result.ERROR_INITIALIZATION_FAILED)
		testing.expect(t, meshes[0] == Mesh{} && meshes[1] == Mesh{})

		single: Mesh
		testing.expect_value(t, upload_mesh(&g.c, &single, bad.vertices, bad.indices), vk.Result.ERROR_INITIALIZATION_FAILED)
		testing.expect(t, single == Mesh{})
	}

	// The same context still uploads and reads back a valid batch.
	meshes := []Mesh{{}, {}}
	defer for &m in meshes do destroy_mesh(&g.c, &m)
	testing.expect_value(t, upload_meshes(&g.c, meshes, []Mesh_Slice{good, good2}), vk.Result.SUCCESS)
	want := test_mesh_bytes(good)
	defer delete(want)
	got := make([]u8, len(want))
	defer delete(got)
	testing.expect_value(t, test_read_buffer(&g.c, meshes[0].buffer, got), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(got, want))
}
