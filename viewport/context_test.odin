package viewport

@(require) import "core:os"
@(require) import "core:slice"
@(require) import "core:sync"
@(require) import "core:thread"
@(require) import "core:testing"
@(require) import "bifrost:host"
@(require) import "bifrost:present"
@(require) import "core:log"
@(require) import "core:strings"
@(require) import vk "vendor:vulkan"

Test_GPU :: struct {
	host:   host.Host,
	c:      Context,
	device: vk.Device, // owned by the test when bc was requested, else nil
	vtable: vk.Device_VTable, // dispatch for device
}

live_enabled :: proc() -> bool {
	return os.get_env("VIEWPORT_GPU", context.temp_allocator) == "1"
}

// Opens a hidden device and a context. False means the test is skipped (VIEWPORT_GPU is not 1) or open failed.
// bc=false uses the host device, which enables no features. bc=true makes the test the device owner:
// a second VkDevice on the host's physical device with textureCompressionBC enabled, destroyed by test_close.
test_open :: proc(t: ^testing.T, g: ^Test_GPU, staging := STAGING_SIZE, bc := false) -> bool {
	if !live_enabled() do return false
	if !testing.expect_value(t, host.open(&g.host, "viewport-test", 64, 64, false), vk.Result.SUCCESS) do return false
	h := host.present_handles(&g.host)
	if bc && !test_create_bc_device(t, g, &h) {
		host.close(&g.host)
		return false
	}
	if !testing.expect_value(t, context_init(&g.c, h, staging), vk.Result.SUCCESS) {
		test_close(g)
		return false
	}
	return true
}

test_close :: proc(g: ^Test_GPU) {
	context_destroy(&g.c)
	if g.device != nil {
		g.vtable.DeviceWaitIdle(g.device)
		g.vtable.DestroyDevice(g.device, nil)
		g.device = nil
	}
	host.close(&g.host)
}

// Device owner for BC tests: creates the device, loads its vtable into g and points h at the new handles.
@(private)
test_create_bc_device :: proc(t: ^testing.T, g: ^Test_GPU, h: ^present.Handles) -> bool {
	create := cast(vk.ProcCreateDevice)h.resolve(h.instance, "vkCreateDevice")
	if create == nil do return false
	features := vk.PhysicalDeviceFeatures{textureCompressionBC = true}
	priority: f32 = 1
	queue_info := vk.DeviceQueueCreateInfo {
		sType            = .DEVICE_QUEUE_CREATE_INFO,
		queueFamilyIndex = h.family,
		queueCount       = 1,
		pQueuePriorities = &priority,
	}
	info := vk.DeviceCreateInfo {
		sType                = .DEVICE_CREATE_INFO,
		queueCreateInfoCount = 1,
		pQueueCreateInfos    = &queue_info,
		pEnabledFeatures     = &features,
	}
	if !testing.expect_value(t, create(h.physical, &info, nil, &g.device), vk.Result.SUCCESS) do return false
	vk.load_proc_addresses_device_vtable(g.device, &g.vtable)
	queue: vk.Queue
	g.vtable.GetDeviceQueue(g.device, h.family, 0, &queue)
	h.device, h.api, h.queue = g.device, &g.vtable, queue
	return true
}

// Copies a device-local buffer back to host memory with the context's own submission.
test_read_buffer :: proc(c: ^Context, src: Buffer, out: []u8) -> vk.Result {
	readback: Buffer
	defer destroy_buffer(c, &readback)
	create_buffer(c, &readback, len(out), {.TRANSFER_DST}, {.HOST_VISIBLE, .HOST_COHERENT}) or_return
	cmd := begin(c) or_return
	region := vk.BufferCopy{size = vk.DeviceSize(len(out))}
	c.h.api.CmdCopyBuffer(cmd, src.buffer, readback.buffer, 1, &region)
	submit(c) or_return
	copy(out, ([^]u8)(readback.mapped)[:len(out)])
	return .SUCCESS
}

// Copies every mip of img into one host buffer, mip i at offsets[i]. img must be in SHADER_READ_ONLY_OPTIMAL.
test_read_mips :: proc(c: ^Context, img: Image, offsets: []int, out: []u8) -> vk.Result {
	readback: Buffer
	defer destroy_buffer(c, &readback)
	create_buffer(c, &readback, len(out), {.TRANSFER_DST}, {.HOST_VISIBLE, .HOST_COHERENT}) or_return
	cmd := begin(c) or_return
	to_src := vk.ImageMemoryBarrier {
		sType            = .IMAGE_MEMORY_BARRIER,
		srcAccessMask    = {.SHADER_READ},
		dstAccessMask    = {.TRANSFER_READ},
		oldLayout        = .SHADER_READ_ONLY_OPTIMAL,
		newLayout        = .TRANSFER_SRC_OPTIMAL,
		image            = img.image,
		subresourceRange = {aspectMask = {.COLOR}, levelCount = img.mips, layerCount = 1},
	}
	c.h.api.CmdPipelineBarrier(cmd, {.FRAGMENT_SHADER}, {.TRANSFER}, {}, 0, nil, 0, nil, 1, &to_src)
	for mip, i in offsets {
		w, h := max(img.extent.width >> u32(i), 1), max(img.extent.height >> u32(i), 1)
		region := vk.BufferImageCopy {
			bufferOffset     = vk.DeviceSize(mip),
			imageSubresource = {aspectMask = {.COLOR}, mipLevel = u32(i), layerCount = 1},
			imageExtent      = {w, h, 1},
		}
		c.h.api.CmdCopyImageToBuffer(cmd, img.image, .TRANSFER_SRC_OPTIMAL, readback.buffer, 1, &region)
	}
	submit(c) or_return
	copy(out, ([^]u8)(readback.mapped)[:len(out)])
	return .SUCCESS
}

test_fail_allocate_memory :: proc "system" (_: vk.Device, _: ^vk.MemoryAllocateInfo, _: ^vk.AllocationCallbacks, _: ^vk.DeviceMemory) -> vk.Result {
	return .ERROR_OUT_OF_DEVICE_MEMORY
}

test_fail_queue_submit :: proc "system" (_: vk.Queue, _: u32, _: [^]vk.SubmitInfo, _: vk.Fence) -> vk.Result {
	return .ERROR_DEVICE_LOST
}

test_fail_create_image_view :: proc "system" (_: vk.Device, _: ^vk.ImageViewCreateInfo, _: ^vk.AllocationCallbacks, _: ^vk.ImageView) -> vk.Result {
	return .ERROR_OUT_OF_HOST_MEMORY
}

test_pattern :: proc(out: []u8, seed: int) {
	for &b, i in out {
		b = u8(i * 7 + (i >> 8) * 13 + seed)
	}
}

// Vertices on the x axis and one triangle over the first three. Caller deletes both slices.
test_triangle_input :: proc(n: int) -> (verts: []Vertex, idx: []u16) {
	verts = make([]Vertex, n)
	for &v, i in verts do v.position = {f32(i), 0, 0}
	idx = make([]u16, 3)
	idx[0], idx[1], idx[2] = 0, 1, 2
	return
}

// True when m holds exactly verts followed by idx, read back from the device.
test_mesh_matches :: proc(c: ^Context, m: Mesh, verts: []Vertex, idx: []u16) -> bool {
	vb := int(m.vertex_bytes)
	out := make([]u8, vb + len(idx) * size_of(u16))
	defer delete(out)
	if test_read_buffer(c, m.buffer, out) != .SUCCESS do return false
	return slice.equal(out[:vb], slice.to_bytes(verts)) && slice.equal(out[vb:], slice.to_bytes(idx))
}

@(test)
init_rejections :: proc(t: ^testing.T) {
	if !live_enabled() do return
	c: Context
	testing.expect_value(t, context_init(&c, {}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, c == Context{})
	testing.expect_value(t, context_init(nil, {}), vk.Result.ERROR_INITIALIZATION_FAILED)
	context_destroy(nil)

	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	testing.expect_value(t, context_init(&g.c, host.present_handles(&g.host)), vk.Result.ERROR_INITIALIZATION_FAILED)

	small: Context
	testing.expect_value(t, context_init(&small, host.present_handles(&g.host), MIN_STAGING - 1), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, small == Context{})
}

@(test)
init_fault_cleans_partial_state :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	// Context is not yet initialized; staging is the first AllocateMemory, so pool, cmd and fence must be released.
	fault := g.host.vtable
	fault.AllocateMemory = test_fail_allocate_memory
	h := host.present_handles(&g.host)
	h.api = &fault
	partial: Context
	testing.expect_value(t, context_init(&partial, h), vk.Result.ERROR_OUT_OF_DEVICE_MEMORY)
	testing.expect(t, partial == Context{})
}

@(test)
image_round_trip_larger_than_staging :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)

	// 256x128 RGBA is 128 KiB, two staging chunks.
	extent := vk.Extent2D{256, 128}
	pixels := make([]u8, 256 * 128 * 4)
	defer delete(pixels)
	test_pattern(pixels, 5)

	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, extent, 1, {.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}, {.COLOR}), vk.Result.SUCCESS)
	levels := [1]Level{{width = 256, height = 128, data = pixels}}
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)

	out := make([]u8, len(pixels))
	defer delete(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels))

	// The image must still be readable by the shader path: a second download proves the layout was restored.
	slice.zero(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels))

	short := make([]u8, len(pixels) - 4)
	defer delete(short)
	testing.expect_value(t, download_image(&g.c, img, short), vk.Result.ERROR_INITIALIZATION_FAILED)
}

// Tracks the image layout two ways: recorded is what the barriers say the image starts from, executed is the layout
// after the last submission that really ran. A failing submission does not run, so executed stays put.
@(private="file")
test_layout_inner: vk.Device_VTable
@(private="file")
test_layout_recorded, test_layout_executed: vk.ImageLayout
@(private="file")
test_layout_bad, test_layout_submits, test_layout_fail_at: int

@(private="file")
test_layout_barrier :: proc "system" (
	commandBuffer: vk.CommandBuffer,
	srcStageMask, dstStageMask: vk.PipelineStageFlags,
	dependencyFlags: vk.DependencyFlags,
	memoryBarrierCount: u32,
	pMemoryBarriers: [^]vk.MemoryBarrier,
	bufferMemoryBarrierCount: u32,
	pBufferMemoryBarriers: [^]vk.BufferMemoryBarrier,
	imageMemoryBarrierCount: u32,
	pImageMemoryBarriers: [^]vk.ImageMemoryBarrier,
) {
	for i in 0 ..< imageMemoryBarrierCount {
		if pImageMemoryBarriers[i].oldLayout != test_layout_recorded do test_layout_bad += 1
		test_layout_recorded = pImageMemoryBarriers[i].newLayout
	}
	test_layout_inner.CmdPipelineBarrier(commandBuffer, srcStageMask, dstStageMask, dependencyFlags, memoryBarrierCount, pMemoryBarriers, bufferMemoryBarrierCount, pBufferMemoryBarriers, imageMemoryBarrierCount, pImageMemoryBarriers)
}

@(private="file")
test_layout_submit :: proc "system" (queue: vk.Queue, submitCount: u32, pSubmits: [^]vk.SubmitInfo, fence: vk.Fence) -> vk.Result {
	test_layout_submits += 1
	if test_layout_submits == test_layout_fail_at {
		test_layout_recorded = test_layout_executed
		return .ERROR_OUT_OF_DEVICE_MEMORY
	}
	res := test_layout_inner.QueueSubmit(queue, submitCount, pSubmits, fence)
	if res == .SUCCESS do test_layout_executed = test_layout_recorded
	return res
}

@(test)
download_image_fault_keeps_layout :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)

	// 256x128 RGBA is 128 KiB, two staging chunks.
	pixels := make([]u8, 256 * 128 * 4)
	defer delete(pixels)
	test_pattern(pixels, 6)

	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {256, 128}, 1, {.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}, {.COLOR}), vk.Result.SUCCESS)
	levels := [1]Level{{width = 256, height = 128, data = pixels}}
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)

	orig := g.c.h.api
	defer {g.c.h.api = orig}
	test_layout_inner = orig^
	fault := orig^
	fault.CmdPipelineBarrier = test_layout_barrier
	fault.QueueSubmit = test_layout_submit
	g.c.h.api = &fault

	out := make([]u8, len(pixels))
	defer delete(out)
	for fail_at in ([3]int{1, 2, 0}) { // 0: no fault
		test_layout_recorded = .SHADER_READ_ONLY_OPTIMAL
		test_layout_executed = .SHADER_READ_ONLY_OPTIMAL
		test_layout_bad = 0
		test_layout_submits = 0
		test_layout_fail_at = fail_at
		want := vk.Result.ERROR_OUT_OF_DEVICE_MEMORY if fail_at != 0 else vk.Result.SUCCESS
		testing.expect_value(t, download_image(&g.c, img, out), want)
		testing.expect_value(t, test_layout_bad, 0)
		testing.expect_value(t, test_layout_executed, vk.ImageLayout.SHADER_READ_ONLY_OPTIMAL)
		if fail_at == 0 {
			testing.expect(t, slice.equal(out, pixels))
			testing.expect_value(t, test_layout_submits, 2)
		}
	}
}

@(test)
find_memory_matches_type_and_flags :: proc(t: ^testing.T) {
	props: vk.PhysicalDeviceMemoryProperties
	props.memoryTypes[0].propertyFlags = {.DEVICE_LOCAL}
	props.memoryTypes[1].propertyFlags = {.HOST_VISIBLE}
	props.memoryTypes[2].propertyFlags = {.HOST_VISIBLE, .HOST_COHERENT}
	Case :: struct {
		count: u32,
		bits:  u32,
		flags: vk.MemoryPropertyFlags,
		index: u32,
		ok:    bool,
	}
	cases := [?]Case{
		{3, 0b111, {.DEVICE_LOCAL}, 0, true},
		{3, 0b111, {.HOST_VISIBLE, .HOST_COHERENT}, 2, true}, // all flags, not any
		{3, 0b011, {.HOST_VISIBLE, .HOST_COHERENT}, 0, false}, // type 2 masked off
		{3, 0b110, {.DEVICE_LOCAL}, 0, false}, // type 0 masked off
		{3, 0b111, {.LAZILY_ALLOCATED}, 0, false},
		{2, 0b111, {.HOST_VISIBLE, .HOST_COHERENT}, 0, false}, // past memoryTypeCount
		{0, 0b111, {.DEVICE_LOCAL}, 0, false},
	}
	for c in cases {
		props.memoryTypeCount = c.count
		index, ok := find_memory(props, c.bits, c.flags)
		testing.expect_value(t, ok, c.ok)
		testing.expect_value(t, index, c.index)
	}
}

@(test)
mip_layout_packs_blocks :: proc(t: ^testing.T) {
	Case :: struct {
		format: vk.Format,
		w, h:   u32,
		want:   Mip_Layout,
		bytes:  int,
	}
	cases := [?]Case{
		{.R8G8B8A8_UNORM, 1, 1, {4, 1, 1}, 4},
		{.R8G8B8A8_UNORM, 5, 3, {20, 3, 1}, 60},
		{.R8G8B8A8_UNORM, 16, 16, {64, 16, 1}, 1024},
		{.BC1_RGBA_UNORM_BLOCK, 1, 1, {8, 1, 4}, 8},
		{.BC1_RGBA_UNORM_BLOCK, 5, 3, {16, 1, 4}, 16},
		{.BC1_RGBA_UNORM_BLOCK, 16, 16, {32, 4, 4}, 128},
		{.BC2_UNORM_BLOCK, 1, 1, {16, 1, 4}, 16},
		{.BC2_UNORM_BLOCK, 5, 3, {32, 1, 4}, 32},
		{.BC2_UNORM_BLOCK, 16, 16, {64, 4, 4}, 256},
		{.BC3_UNORM_BLOCK, 1, 1, {16, 1, 4}, 16},
		{.BC3_UNORM_BLOCK, 5, 3, {32, 1, 4}, 32},
		{.BC3_UNORM_BLOCK, 16, 16, {64, 4, 4}, 256},
	}
	for c in cases {
		layout, ok := mip_layout(c.format, c.w, c.h)
		testing.expect(t, ok)
		testing.expect_value(t, layout, c.want)
		testing.expect_value(t, mip_bytes(layout), c.bytes)
	}
	for format in ([3]vk.Format{.UNDEFINED, .R8_UNORM, .D32_SFLOAT}) {
		_, _, _, ok := block_size(format)
		testing.expect(t, !ok)
		_, lok := mip_layout(format, 4, 4)
		testing.expect(t, !lok)
	}
}

@(test)
transfer_rejects_unsupported_format_and_nil_guards :: proc(t: ^testing.T) {
	dummy_api: vk.Device_VTable
	c := Context{h = {api = &dummy_api}}
	bad := Image{image = vk.Image(1), format = .R16G16B16A16_SFLOAT, extent = {4, 4}, mips = 1}
	data: [4 * 4 * 4]u8
	levels := [1]Level{{width = 4, height = 4, data = data[:]}}
	testing.expect_value(t, upload_image(&c, bad, levels[:]), vk.Result.ERROR_FORMAT_NOT_SUPPORTED)
	testing.expect_value(t, download_image(&c, bad, data[:]), vk.Result.ERROR_FORMAT_NOT_SUPPORTED)

	bad_ctx: Context
	dummy_resolve :: proc "system" (_: vk.Instance, _: cstring) -> vk.ProcVoidFunction { return nil }
	testing.expect_value(t, context_init(&bad_ctx, {api = &dummy_api, instance = vk.Instance(uintptr(1))}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, context_init(&bad_ctx, {api = &dummy_api, resolve = dummy_resolve}), vk.Result.ERROR_INITIALIZATION_FAILED)
	destroy_buffer(nil, nil)
	destroy_image(nil, nil)
	destroy_mesh(nil, nil)
	destroy_texture(nil, nil)
	buf := Buffer{buffer = vk.Buffer(1)}
	destroy_buffer(nil, &buf)
	testing.expect(t, buf == Buffer{})
	img := Image{image = vk.Image(1)}
	destroy_image(nil, &img)
	testing.expect(t, img == Image{})
	mesh := Mesh{index_count = 3}
	destroy_mesh(nil, &mesh)
	testing.expect(t, mesh == Mesh{})
	tex := Texture{id = 1}
	destroy_texture(nil, &tex)
	testing.expect(t, tex == Texture{})
}

@(test)
mip_extent_floors_at_one :: proc(t: ^testing.T) {
	want := [6][2]u32{{16, 3}, {8, 1}, {4, 1}, {2, 1}, {1, 1}, {1, 1}}
	for expect, mip in want {
		x, y := mip_extent({16, 3}, u32(mip))
		testing.expect_value(t, [2]u32{x, y}, expect)
	}
}

@(test)
srgb_twin_arms :: proc(t: ^testing.T) {
	Case :: struct {
		format, twin: vk.Format,
		ok:           bool,
	}
	cases := [?]Case{
		{.R8G8B8A8_UNORM, .R8G8B8A8_SRGB, true},
		{.B8G8R8A8_UNORM, .B8G8R8A8_SRGB, true},
		{.BC1_RGBA_UNORM_BLOCK, .BC1_RGBA_SRGB_BLOCK, true},
		{.BC2_UNORM_BLOCK, .BC2_SRGB_BLOCK, true},
		{.BC3_UNORM_BLOCK, .BC3_SRGB_BLOCK, true},
		{.D32_SFLOAT, .UNDEFINED, false},
	}
	for c in cases {
		twin, ok := srgb_twin(c.format)
		testing.expect_value(t, ok, c.ok)
		testing.expect_value(t, twin, c.twin)
	}
}

@(test)
image_rejections :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	img: Image
	defer destroy_image(&g.c, &img)
	usage := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {0, 4}, 1, usage, {.COLOR}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 0, usage, {.COLOR}), vk.Result.ERROR_INITIALIZATION_FAILED)
	// 4x4 has three mip levels at most.
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 4, usage, {.COLOR}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {MAX_EXTENT + 1, 4}, 1, usage, {.COLOR}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, img == Image{})

	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 3, usage, {.COLOR}), vk.Result.SUCCESS)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 3, usage, {.COLOR}), vk.Result.ERROR_INITIALIZATION_FAILED)

	// Level count, level extent and packed byte count must all match.
	pixels := make([]u8, 4 * 4 * 4)
	defer delete(pixels)
	mip1 := make([]u8, 2 * 2 * 4)
	defer delete(mip1)
	mip2 := make([]u8, 4)
	defer delete(mip2)
	testing.expect_value(t, upload_image(&g.c, img, []Level{}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, upload_image(&g.c, img, []Level{{4, 4, pixels}, {2, 2, mip1}}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, upload_image(&g.c, img, []Level{{4, 4, pixels[:60]}, {2, 2, mip1}, {1, 1, mip2}}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, upload_image(&g.c, img, []Level{{2, 4, pixels}, {2, 2, mip1}, {1, 1, mip2}}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, upload_image(&g.c, img, []Level{{4, 4, pixels}, {2, 2, mip1}, {1, 1, mip2}}), vk.Result.SUCCESS)
}

@(test)
bc1_multi_mip_upload :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024, true) do return
	defer test_close(&g)

	// 32x16 BC1 with six mips. Each block is 8 bytes; mip sizes: 256, 64, 16, 8, 8, 8.
	sizes := [6]int{256, 64, 16, 8, 8, 8}
	extents := [6][2]u32{{32, 16}, {16, 8}, {8, 4}, {4, 2}, {2, 1}, {1, 1}}
	data: [6][]u8
	for &d, i in data {
		d = make([]u8, sizes[i])
		test_pattern(d, 17 + i)
	}
	defer for d in data {
		delete(d)
	}

	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .BC1_RGBA_UNORM_BLOCK, {32, 16}, 6, {.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}, {.COLOR}), vk.Result.SUCCESS)
	levels: [6]Level
	for &l, i in levels {
		l = {width = extents[i][0], height = extents[i][1], data = data[i]}
	}
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)

	total := 0
	offsets: [6]int
	for size, i in sizes {
		offsets[i] = total
		total += size
	}
	out := make([]u8, total)
	defer delete(out)
	testing.expect_value(t, test_read_mips(&g.c, img, offsets[:], out), vk.Result.SUCCESS)
	for size, i in sizes {
		testing.expect(t, slice.equal(out[offsets[i]:offsets[i] + size], data[i]))
	}
}

@(test)
buffer_rejections :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	b: Buffer
	defer destroy_buffer(&g.c, &b)
	host_flags := vk.MemoryPropertyFlags{.HOST_VISIBLE, .HOST_COHERENT}
	testing.expect_value(t, create_buffer(&g.c, &b, 0, {.TRANSFER_SRC}, host_flags), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, b == Buffer{})
	testing.expect_value(t, create_buffer(&g.c, &b, 64, {.TRANSFER_SRC}, host_flags), vk.Result.SUCCESS)
	testing.expect_value(t, create_buffer(&g.c, &b, 64, {.TRANSFER_SRC}, host_flags), vk.Result.ERROR_INITIALIZATION_FAILED)
}

@(test)
bc_create_on_device_owner :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, STAGING_SIZE, true) do return
	defer test_close(&g)

	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .BC3_UNORM_BLOCK, {8, 8}, 1, {.SAMPLED, .TRANSFER_DST}, {.COLOR}), vk.Result.SUCCESS)
	testing.expect(t, img.image != {})
}

@(test)
bc3_chain_shares_and_splits_staging :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024, true) do return
	defer test_close(&g)

	// 512x256 BC3 with ten mips. Mip 0 is 128 KiB and splits across batches; the small mips share one.
	extent := vk.Extent2D{512, 256}
	MIPS :: 10
	levels: [MIPS]Level
	offsets: [MIPS]int
	total := 0
	for &l, i in levels {
		w, h := max(extent.width >> u32(i), 1), max(extent.height >> u32(i), 1)
		bytes := int(((w + 3) / 4) * ((h + 3) / 4) * 16)
		l = {width = w, height = h, data = make([]u8, bytes)}
		test_pattern(l.data, 31 + i)
		offsets[i] = total
		total += bytes
	}
	defer for l in levels {
		delete(l.data)
	}

	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .BC3_UNORM_BLOCK, extent, MIPS, {.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}, {.COLOR}), vk.Result.SUCCESS)
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)

	out := make([]u8, total)
	defer delete(out)
	testing.expect_value(t, test_read_mips(&g.c, img, offsets[:], out), vk.Result.SUCCESS)
	for l, i in levels {
		testing.expect(t, slice.equal(out[offsets[i]:offsets[i] + len(l.data)], l.data))
	}
}

@(test)
submit_fault_recovers :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)

	verts, idx := test_triangle_input(3)
	defer delete(verts)
	defer delete(idx)
	m: Mesh
	defer destroy_mesh(&g.c, &m)

	orig := g.c.h.api
	fault := orig^
	fault.QueueSubmit = test_fail_queue_submit
	g.c.h.api = &fault
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.ERROR_DEVICE_LOST)
	g.c.h.api = orig

	// The failed submission must not leave the fence unsignaled: the next call completes.
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.SUCCESS)
	testing.expect(t, test_mesh_matches(&g.c, m, verts, idx))
}

@(test)
image_create_fault_frees_memory :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	orig := g.c.h.api
	fault := orig^
	fault.CreateImageView = test_fail_create_image_view
	g.c.h.api = &fault
	img: Image
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 1, {.SAMPLED}, {.COLOR}), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	g.c.h.api = orig
	testing.expect(t, img == Image{})
}

@(test)
upload_mesh_waits_before_staging :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)

	verts, idx := test_triangle_input(3)
	defer delete(verts)
	defer delete(idx)
	m: Mesh
	defer destroy_mesh(&g.c, &m)

	// Staging holds a sentinel. A failed fence wait must leave it untouched.
	staged := ([^]u8)(g.c.staging.mapped)[:g.c.staging.size]
	for &b in staged do b = 0xA5

	fault := g.c.h.api^
	fault.WaitForFences = test_fail_wait_fences
	orig := g.c.h.api
	g.c.h.api = &fault
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.ERROR_DEVICE_LOST)
	g.c.h.api = orig
	for b in staged do testing.expect_value(t, b, u8(0xA5))

	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.SUCCESS)
}

test_fail_wait_fences :: proc "system" (_: vk.Device, _: u32, _: [^]vk.Fence, _: b32, _: u64) -> vk.Result {
	return .ERROR_DEVICE_LOST
}

// Only vkGetPhysicalDeviceProperties is answered here, with limits smaller than the Vulkan defaults.
// All other instance procs forward to the real resolver.
limit_real_resolve: vk.ProcGetInstanceProcAddr
limit_hide_props: bool
limit_real_create_image: vk.ProcCreateImage
limit_create_images: int

limit_get_props :: proc "system" (_: vk.PhysicalDevice, props: ^vk.PhysicalDeviceProperties) {
	props.limits.maxImageDimension2D = 4096
	props.limits.maxFramebufferWidth = 4096
	props.limits.maxFramebufferHeight = 2048
	props.limits.maxViewportDimensions = {8192, 8192}
}

limit_resolve :: proc "system" (instance: vk.Instance, name: cstring) -> vk.ProcVoidFunction {
	if string(name) == "vkGetPhysicalDeviceProperties" {
		return nil if limit_hide_props else cast(vk.ProcVoidFunction)rawptr(limit_get_props)
	}
	return limit_real_resolve(instance, name)
}

limit_count_create_image :: proc "system" (d: vk.Device, info: ^vk.ImageCreateInfo, alloc: ^vk.AllocationCallbacks, img: ^vk.Image) -> vk.Result {
	limit_create_images += 1
	return limit_real_create_image(d, info, alloc, img)
}

@(test)
device_limits_bound_images_and_targets :: proc(t: ^testing.T) {
	if !live_enabled() do return
	host_: host.Host
	if !testing.expect_value(t, host.open(&host_, "viewport-limits", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&host_)

	h := host.present_handles(&host_)
	limit_real_resolve = h.resolve
	h.resolve = limit_resolve

	// A missing properties query fails init and leaves nothing behind.
	limit_hide_props = true
	missing: Context
	testing.expect_value(t, context_init(&missing, h), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, missing == Context{})
	limit_hide_props = false

	c: Context
	defer context_destroy(&c)
	if !testing.expect_value(t, context_init(&c, h), vk.Result.SUCCESS) do return
	testing.expect_value(t, c.max_image, u32(4096))
	testing.expect_value(t, c.max_target, [2]u32{4096, 2048})

	// Count CreateImage calls on a copy of the device table.
	counted := h.api^
	limit_real_create_image = counted.CreateImage
	counted.CreateImage = limit_count_create_image
	c.h.api = &counted

	usage := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_DST}
	img: Image
	defer destroy_image(&c, &img)
	testing.expect_value(t, create_image(&c, &img, .R8G8B8A8_UNORM, {4097, 4}, 1, usage, {.COLOR}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, create_image(&c, &img, .R8G8B8A8_UNORM, {4, 4097}, 1, usage, {.COLOR}), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, limit_create_images, 0)
	testing.expect_value(t, create_image(&c, &img, .R8G8B8A8_UNORM, {4096, 4}, 1, usage, {.COLOR}), vk.Result.SUCCESS)
	testing.expect_value(t, limit_create_images, 1)
	c.h.api = h.api
}

// Queue probe: records lock state at every QueueSubmit and WaitForFences the context issues.
Queue_Probe :: struct {
	orig:             vk.Device_VTable, // real dispatch the wrappers forward to
	depth:            int, // lock nesting, from lock/unlock
	nested:           int, // lock taken while already held
	submits:          int,
	submits_unlocked: int,
	waits_locked:     int,
}

// The probe the wrappers report to. Only the single-thread test sets it.
queue_probe: ^Queue_Probe

probe_lock :: proc(user: rawptr) {
	p := (^Queue_Probe)(user)
	if p.depth > 0 do p.nested += 1
	p.depth += 1
}

probe_unlock :: proc(user: rawptr) {
	(^Queue_Probe)(user).depth -= 1
}

probe_queue_submit :: proc "system" (q: vk.Queue, n: u32, infos: [^]vk.SubmitInfo, f: vk.Fence) -> vk.Result {
	p := queue_probe
	p.submits += 1
	if p.depth != 1 do p.submits_unlocked += 1
	return p.orig.QueueSubmit(q, n, infos, f)
}

probe_wait_fences :: proc "system" (d: vk.Device, n: u32, fences: [^]vk.Fence, all: b32, timeout: u64) -> vk.Result {
	p := queue_probe
	if p.depth != 0 do p.waits_locked += 1
	return p.orig.WaitForFences(d, n, fences, all, timeout)
}

@(test)
queue_lock_brackets_every_submit :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	STAGING :: 64 * 1024
	if !test_open(t, &g, STAGING, true) do return
	defer test_close(&g)

	probe: Queue_Probe
	probe.orig = g.c.h.api^
	wrapped := probe.orig
	wrapped.QueueSubmit = probe_queue_submit
	wrapped.WaitForFences = probe_wait_fences
	queue_probe = &probe
	defer {queue_probe = nil}
	orig_api := g.c.h.api
	g.c.h.api = &wrapped
	defer {g.c.h.api = orig_api}
	g.c.h.lock = probe_lock
	g.c.h.unlock = probe_unlock
	g.c.h.queue_user = &probe

	// upload_mesh: one vertex more than staging holds, two submissions.
	verts, idx := test_triangle_input(STAGING / size_of(Vertex) + 1)
	defer delete(verts)
	defer delete(idx)
	m: Mesh
	defer destroy_mesh(&g.c, &m)
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.SUCCESS)

	// upload_image and download_image: one submission each for a 64x64 RGBA8 image.
	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {64, 64}, 1, {.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}, {.COLOR}), vk.Result.SUCCESS)
	pixels := make([]u8, 64 * 64 * 4)
	defer delete(pixels)
	test_pattern(pixels, 5)
	levels := [1]Level{{width = 64, height = 64, data = pixels}}
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)
	out := make([]u8, len(pixels))
	defer delete(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels))

	testing.expect_value(t, probe.submits, 4)
	testing.expect_value(t, probe.submits_unlocked, 0)
	testing.expect_value(t, probe.nested, 0)
	testing.expect_value(t, probe.waits_locked, 0)
	testing.expect_value(t, probe.depth, 0)
}

// Two contexts on one device and queue, each on its own thread, serialized by one mutex.
Shared_Queue :: struct {
	mu: sync.Mutex,
}

shared_lock :: proc(user: rawptr) {
	sync.mutex_lock(&(^Shared_Queue)(user).mu)
}

shared_unlock :: proc(user: rawptr) {
	sync.mutex_unlock(&(^Shared_Queue)(user).mu)
}

Queue_Worker :: struct {
	c:      ^Context,
	rounds: int,
	ok:     bool,
}

queue_worker_run :: proc(data: rawptr) {
	w := (^Queue_Worker)(data)
	w.ok = true
	verts, idx := test_triangle_input(2000)
	defer delete(verts)
	defer delete(idx)
	m: Mesh
	defer destroy_mesh(w.c, &m)
	for _ in 0 ..< w.rounds {
		if upload_mesh(w.c, &m, verts, idx) != .SUCCESS || !test_mesh_matches(w.c, m, verts, idx) {
			w.ok = false
			return
		}
		destroy_mesh(w.c, &m)
	}
}

@(test)
two_contexts_share_queue_across_threads :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024, true) do return
	defer test_close(&g)

	shared: Shared_Queue
	g.c.h.lock = shared_lock
	g.c.h.unlock = shared_unlock
	g.c.h.queue_user = &shared

	second: Context
	defer context_destroy(&second)
	if !testing.expect_value(t, context_init(&second, g.c.h, 64 * 1024), vk.Result.SUCCESS) do return

	workers: [2]Queue_Worker
	workers[0].c = &g.c
	workers[1].c = &second
	for &w in workers do w.rounds = 8

	threads: [2]^thread.Thread
	for &w, i in workers {
		threads[i] = thread.create_and_start_with_data(&w, queue_worker_run)
	}
	for th in threads {
		thread.join(th)
		thread.destroy(th)
	}
	testing.expect(t, workers[0].ok)
	testing.expect(t, workers[1].ok)
}

// Scripted fence and idle waits for the completion-confirmation tests. An entry other than .SUCCESS is returned
// without calling the driver; .SUCCESS calls the real function. Past the end of a script, the real function runs.
test_fence_script: [4]vk.Result // copied from the test args; the driver never sees the caller slice
test_idle_script: [4]vk.Result
test_fence_len: int
test_idle_len: int
test_fence_next: int
test_idle_next: int
test_fence_calls: int
test_idle_calls: int
test_real_wait: vk.ProcWaitForFences
test_real_idle: vk.ProcQueueWaitIdle
test_lock_held: bool
test_locks: int
test_unlocks: int
test_violations: int // a fence wait ran under the queue lock, or the idle wait ran without it
test_confirmed: bool // a real wait or idle reported completion
test_real_submit: vk.ProcQueueSubmit
test_armed: bool // set by a successful QueueSubmit; cleared once a wait or idle confirms or the device is lost

// Scripted results never skip the real work: a scripted device loss still completes the real wait or idle first.
// Only waits that follow a successful QueueSubmit are scripted. begin() also waits on the fence before reuse; those
// pass through untouched, so the script applies to submit's own wait and recovery, nothing else.
test_mock_submit :: proc "system" (q: vk.Queue, n: u32, submits: [^]vk.SubmitInfo, fence: vk.Fence) -> vk.Result {
	res := test_real_submit(q, n, submits, fence)
	if res == .SUCCESS do test_armed = true
	return res
}

test_mock_wait :: proc "system" (d: vk.Device, n: u32, fences: [^]vk.Fence, all: b32, timeout: u64) -> vk.Result {
	if !test_armed do return test_real_wait(d, n, fences, all, timeout)
	test_fence_calls += 1
	if test_lock_held do test_violations += 1
	if test_fence_next < test_fence_len {
		res := test_fence_script[test_fence_next]
		test_fence_next += 1
		if res != .SUCCESS {
			// A lost device is reported, but the real work is still completed first so the GPU state stays valid.
			if res == .ERROR_DEVICE_LOST {
				test_real_wait(d, n, fences, all, timeout)
				test_armed = false
			}
			return res
		}
	}
	res := test_real_wait(d, n, fences, all, timeout)
	if res == .SUCCESS || res == .ERROR_DEVICE_LOST do test_armed = false
	if res == .SUCCESS do test_confirmed = true
	return res
}

test_mock_idle :: proc "system" (q: vk.Queue) -> vk.Result {
	test_idle_calls += 1
	if !test_lock_held do test_violations += 1
	if test_idle_next < test_idle_len {
		res := test_idle_script[test_idle_next]
		test_idle_next += 1
		if res != .SUCCESS {
			if res == .ERROR_DEVICE_LOST {
				test_real_idle(q)
				test_armed = false
			}
			return res
		}
	}
	res := test_real_idle(q)
	if res == .SUCCESS || res == .ERROR_DEVICE_LOST do test_armed = false
	if res == .SUCCESS do test_confirmed = true
	return res
}

test_lock :: proc(_: rawptr) {
	test_lock_held = true
	test_locks += 1
}

test_unlock :: proc(_: rawptr) {
	test_lock_held = false
	test_unlocks += 1
}

// Installs the fault table on c (a copy of the real one) with the mock queue lock. Restore with test_fault_end.
test_fault_begin :: proc(c: ^Context, fault: ^vk.Device_VTable, wait, idle: []vk.Result) -> ^vk.Device_VTable {
	orig := c.h.api
	test_real_wait = orig.WaitForFences
	test_real_idle = orig.QueueWaitIdle
	test_real_submit = orig.QueueSubmit
	fault^ = orig^
	fault.QueueSubmit = test_mock_submit
	fault.WaitForFences = test_mock_wait
	fault.QueueWaitIdle = test_mock_idle
	c.h.api = fault
	c.h.lock = test_lock
	c.h.unlock = test_unlock
	for r, i in wait do test_fence_script[i] = r
	for r, i in idle do test_idle_script[i] = r
	test_fence_len, test_idle_len = len(wait), len(idle)
	test_fence_next, test_idle_next = 0, 0
	test_fence_calls, test_idle_calls = 0, 0
	test_locks, test_unlocks, test_violations = 0, 0, 0
	test_lock_held, test_confirmed, test_armed = false, false, false
	return orig
}

test_fault_end :: proc(c: ^Context, orig: ^vk.Device_VTable) {
	test_real_idle(c.h.queue) // scripted failures never drained the queue; do it before anything is freed
	test_armed = false
	c.h.api = orig
	c.h.lock = nil
	c.h.unlock = nil
}

// Counts the one persistent-condition report from confirm_completion and forwards everything else, so the
// testing.expect messages still reach the runner.
test_log_state :: struct {
	count: int,
	outer: log.Logger,
}

test_state: test_log_state

test_count_errors :: proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
	st := (^test_log_state)(data)
	if level >= .Error && strings.has_prefix(text, "viewport: queue completion not confirmed") {
		st.count += 1
		return
	}
	if st.outer.procedure != nil do st.outer.procedure(st.outer.data, level, text, options, location)
}

// Expectations shared by every fault case: the queue lock is balanced, no wait ran against the lock rules.
test_fault_balanced :: proc(t: ^testing.T) {
	testing.expect_value(t, test_violations, 0)
	testing.expect_value(t, test_locks, test_unlocks)
	testing.expect(t, !test_lock_held)
}

// Upload path through submit: one tiny mesh, the result from upload_mesh.
test_upload_small_mesh :: proc(c: ^Context, m: ^Mesh) -> vk.Result {
	verts := [3]Vertex{{position = {0, 0, 0}}, {position = {1, 0, 0}}, {position = {0, 1, 0}}}
	indices := [3]u16{0, 1, 2}
	return upload_mesh(c, m, verts[:], indices[:])
}

@(test)
submit_normal_path_makes_no_extra_calls :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, nil, nil)
	defer test_fault_end(&g.c, orig)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m), vk.Result.SUCCESS)
	testing.expect_value(t, test_idle_calls, 0)
	testing.expect_value(t, test_fence_calls, 1)
	testing.expect(t, test_confirmed)
	test_fault_balanced(t)
}

// The fence wait fails and the idle wait confirms completion: the original error comes back, after confirmation.
@(test)
submit_wait_error_then_idle_ok :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY}, nil)
	defer test_fault_end(&g.c, orig)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	testing.expect(t, test_confirmed) // nothing was released before completion was confirmed
	testing.expect_value(t, test_fence_calls, 1)
	testing.expect_value(t, test_idle_calls, 1)
	test_fault_balanced(t)
	testing.expect_value(t, test_state.count, 0) // a confirmed idle is not reported
	testing.expect(t, m.buffer.buffer == {}) // the failed upload left the mesh zero
}

// Both waits fail once, then the retry loop's idle confirms: no return before completion, lock never held across the sleep.
@(test)
submit_both_fail_then_recover :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY, .ERROR_OUT_OF_HOST_MEMORY}, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY})
	defer test_fault_end(&g.c, orig)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	testing.expect(t, test_confirmed)
	testing.expect_value(t, test_fence_calls, 2)
	testing.expect_value(t, test_idle_calls, 2)
	test_fault_balanced(t)
	testing.expect_value(t, test_state.count, 1) // persistent condition reported once

	// Context usable afterwards: a normal upload succeeds and reads back.
	test_fault_end(&g.c, orig)
	g.c.h.lock = nil
	g.c.h.unlock = nil
	m2: Mesh
	defer destroy_mesh(&g.c, &m2)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m2), vk.Result.SUCCESS)
	out := make([]u8, int(m2.vertex_bytes))
	defer delete(out)
	testing.expect_value(t, test_read_buffer(&g.c, m2.buffer, out), vk.Result.SUCCESS)
}

// Three rounds of failure, then the idle confirms: the loop keeps its order (fence, then idle) each round.
@(test)
submit_repeated_failures_keep_waiting :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY, .ERROR_OUT_OF_HOST_MEMORY, .ERROR_OUT_OF_HOST_MEMORY}, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY, .ERROR_OUT_OF_HOST_MEMORY})
	defer test_fault_end(&g.c, orig)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	testing.expect(t, test_confirmed)
	testing.expect_value(t, test_fence_calls, 3)
	testing.expect_value(t, test_idle_calls, 3)
	test_fault_balanced(t)
}

// Device lost on the fence wait: returned as is, with no idle wait.
@(test)
submit_device_lost_on_wait :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{.ERROR_DEVICE_LOST}, nil)
	defer test_fault_end(&g.c, orig)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m), vk.Result.ERROR_DEVICE_LOST)
	testing.expect_value(t, test_idle_calls, 0)
	test_fault_balanced(t)
}

// Device lost on the idle wait: the original wait error comes back.
@(test)
submit_device_lost_on_idle :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY}, []vk.Result{.ERROR_DEVICE_LOST})
	defer test_fault_end(&g.c, orig)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	testing.expect_value(t, test_fence_calls, 1)
	testing.expect_value(t, test_idle_calls, 1)
	test_fault_balanced(t)
}

// Device lost inside the retry loop: the original wait error comes back, and the loop stops.
@(test)
submit_device_lost_in_retry_loop :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY, .ERROR_DEVICE_LOST}, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY})
	defer test_fault_end(&g.c, orig)
	testing.expect_value(t, test_upload_small_mesh(&g.c, &m), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	testing.expect_value(t, test_fence_calls, 2)
	testing.expect_value(t, test_idle_calls, 1)
	test_fault_balanced(t)
}

// The image upload path goes through the same submit: failure after recovery returns the original error and the image is zero.
@(test)
upload_image_path_confirms_before_return :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state = {outer = context.logger}
	context.logger = log.Logger{procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level}

	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 1, {.SAMPLED, .TRANSFER_DST, .TRANSFER_SRC}, {.COLOR}), vk.Result.SUCCESS)
	pixels := make([]u8, 4 * 4 * 4)
	defer delete(pixels)
	test_pattern(pixels, 3)
	levels := [1]Level{{width = 4, height = 4, data = pixels}}

	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY}, []vk.Result{.ERROR_OUT_OF_HOST_MEMORY})
	res := upload_image(&g.c, img, levels[:])
	test_fault_end(&g.c, orig)
	testing.expect_value(t, res, vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	testing.expect(t, test_confirmed)
	test_fault_balanced(t)
	testing.expect_value(t, test_state.count, 1)

	// Context usable afterwards: the same upload completes normally and reads back.
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)
	out := make([]u8, len(pixels))
	defer delete(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels))
}
