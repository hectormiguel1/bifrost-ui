package viewport

import "base:intrinsics"
import "core:simd"
import "core:slice"
import "core:sync"
import vk "vendor:vulkan"

// One device-local buffer: vertices at offset 0, u16 indices at vertex_bytes.
Mesh :: struct {
	buffer:       Buffer,
	vertex_bytes: vk.DeviceSize,
	index_count:  u32,
	bounds:       Bounds,
}

// Sampled image and shader flip flag. upload_rgba leaves flip_v false; the caller sets it for flipped sources.
// id is unique per successful upload_rgba and never reused, so the renderer can cache descriptor sets by it even when
// Vulkan recycles a view handle. Zero for textures upload_rgba did not make; the renderer never caches those.
Texture :: struct {
	image:  Image,
	flip_v: bool,
	id:     u64,
}

@(private)
next_texture_id: u64

// Rejects empty input, a partial triangle, an index outside vertices, and sizes that do not fit u32 or int.
// Size checks run before any element is read. Returns the bounds on success.
@(private) check_source :: proc(vertices: []Vertex, indices: []u16) -> (bounds: Bounds, ok: bool) {
	if u64(len(indices)) > u64(max(u32)) || len(vertices) > max(int) / size_of(Vertex) || len(indices) > max(int) / size_of(u16) do return
	if len(vertices) * size_of(Vertex) > max(int) - len(indices) * size_of(u16) do return
	if len(vertices) == 0 || len(indices) == 0 || len(indices) % 3 != 0 do return
	if len(vertices) <= int(max(u16)) {
		hi, i := u16(0), 0
		if len(indices) >= 8 {
			vhi := intrinsics.unaligned_load(cast(^#simd[8]u16)&indices[0])
			for i = 8; i + 8 <= len(indices); i += 8 do vhi = simd.max(vhi, intrinsics.unaligned_load(cast(^#simd[8]u16)&indices[i]))
			hi = simd.reduce_max(vhi)
		}
		for ; i < len(indices); i += 1 do hi = max(hi, indices[i])
		if int(hi) >= len(vertices) do return
	}
	return bounds_of(vertices)
}

// Uploads one mesh: upload_meshes with a batch of one. m stays zero on failure.
upload_mesh :: proc(c: ^Context, m: ^Mesh, vertices: []Vertex, indices: []u16) -> vk.Result {
	if m == nil do return .ERROR_INITIALIZATION_FAILED
	sources := [1]Mesh_Slice{{vertices, indices}}
	return upload_meshes(c, slice.from_ptr(m, 1), sources[:])
}

// Uploads every mesh through shared staging: copies from the caller's slices straight into mapped staging,
// recorded per piece and submitted once per full staging batch, and a piece larger than staging is split.
// All-or-nothing: every slot and source is checked before any Vulkan call or write, and any failure leaves every slot zero.
upload_meshes :: proc(c: ^Context, meshes: []Mesh, sources: []Mesh_Slice) -> (result: vk.Result) {
	if c == nil || c.h.api == nil || len(meshes) == 0 || len(meshes) != len(sources) {
		return .ERROR_INITIALIZATION_FAILED
	}
	// Occupied slots are refused before anything is written, so the cleanup below only touches this call's objects.
	for m in meshes do if m != {} do return .ERROR_INITIALIZATION_FAILED
	defer if result != .SUCCESS do for &m in meshes do destroy_mesh(c, &m)
	// One validation scan per source; its bounds and sizes go straight into the slot.
	for i in 0 ..< len(meshes) {
		bounds, ok := check_source(sources[i].vertices, sources[i].indices)
		if !ok do return .ERROR_INITIALIZATION_FAILED
		meshes[i] = {vertex_bytes = vk.DeviceSize(len(sources[i].vertices) * size_of(Vertex)), index_count = u32(len(sources[i].indices)), bounds = bounds}
	}
	for i in 0 ..< len(meshes) {
		total := int(meshes[i].vertex_bytes) + len(sources[i].indices) * size_of(u16)
		create_buffer(c, &meshes[i].buffer, total, {.TRANSFER_SRC, .TRANSFER_DST, .VERTEX_BUFFER, .INDEX_BUFFER}, {.DEVICE_LOCAL}) or_return
	}

	stage := ([^]u8)(c.staging.mapped)
	used, open := 0, false
	cmd: vk.CommandBuffer
	for i in 0 ..< len(meshes) {
		off := 0
		for part in ([2][]u8{slice.to_bytes(sources[i].vertices), slice.to_bytes(sources[i].indices)}) {
			src := part
			for len(src) > 0 {
				if !open {
					cmd = begin(c) or_return
					open, used = true, 0
				}
				n := min(len(src), c.staging.size - used)
				copy(stage[used:used + n], src[:n])
				region := vk.BufferCopy{srcOffset = vk.DeviceSize(used), dstOffset = vk.DeviceSize(off), size = vk.DeviceSize(n)}
				c.h.api.CmdCopyBuffer(cmd, c.staging.buffer, meshes[i].buffer.buffer, 1, &region)
				used, off, src = used + n, off + n, src[n:]
				if used == c.staging.size {
					flush_batch(c, cmd) or_return
					open = false
				}
			}
		}
	}
	if open do return flush_batch(c, cmd)
	return .SUCCESS
}

// Ends a batch: a transfer-to-vertex/index memory barrier, then one submit that waits for the fence.
@(private) flush_batch :: proc(c: ^Context, cmd: vk.CommandBuffer) -> vk.Result {
	barrier := vk.MemoryBarrier{sType = .MEMORY_BARRIER, srcAccessMask = {.TRANSFER_WRITE}, dstAccessMask = {.VERTEX_ATTRIBUTE_READ, .INDEX_READ}}
	c.h.api.CmdPipelineBarrier(cmd, {.TRANSFER}, {.VERTEX_INPUT}, {}, 1, &barrier, 0, nil, 0, nil)
	return submit(c)
}

destroy_mesh :: proc(c: ^Context, m: ^Mesh) {
	if m == nil do return
	destroy_buffer(c, &m.buffer)
	m^ = {}
}

// Single-mip display-ordered RGBA8 upload. Borrows rgba only for the call; flip_v stays false. Success assigns a new id.
// Extents are range-checked before the size product, so huge inputs cannot overflow.
upload_rgba :: proc(c: ^Context, t: ^Texture, width, height: int, rgba: []u8) -> (result: vk.Result, reason: string) {
	if t == nil || t^ != {} do return .ERROR_INITIALIZATION_FAILED, "invalid texture target"
	if width <= 0 || height <= 0 || width > MAX_EXTENT || height > MAX_EXTENT do return .ERROR_FORMAT_NOT_SUPPORTED, "texture extent is out of range"
	if len(rgba) != width * height * 4 do return .ERROR_FORMAT_NOT_SUPPORTED, "rgba size does not match extent"
	if c == nil || c.h.api == nil do return .ERROR_INITIALIZATION_FAILED, "invalid upload context"
	if width > int(c.max_image) || height > int(c.max_image) do return .ERROR_FORMAT_NOT_SUPPORTED, "texture extent exceeds device limit"
	levels := [1]Level{{width = u32(width), height = u32(height), data = rgba}}
	if err := create_image(c, &t.image, .R8G8B8A8_UNORM, {u32(width), u32(height)}, 1, {.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}, {.COLOR}); err != .SUCCESS do return err, ""
	if err := upload_image(c, t.image, levels[:]); err != .SUCCESS {
		destroy_image(c, &t.image)
		return err, ""
	}
	t.id = sync.atomic_add(&next_texture_id, 1) + 1
	return .SUCCESS, ""
}

destroy_texture :: proc(c: ^Context, t: ^Texture) {
	if t == nil do return
	destroy_image(c, &t.image)
	t^ = {}
}
