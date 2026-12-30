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

// Opens a hidden device and context; false skips (VIEWPORT_GPU != 1) or failed open.
// bc=true creates a second VkDevice with textureCompressionBC, destroyed by test_close.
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

test_fail_allocate_memory :: proc "system" (
	_: vk.Device, _: ^vk.MemoryAllocateInfo, _: ^vk.AllocationCallbacks, _: ^vk.DeviceMemory,
) -> vk.Result {
	return .ERROR_OUT_OF_DEVICE_MEMORY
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

test_fail_queue_submit :: proc "system" (_: vk.Queue, _: u32, _: [^]vk.SubmitInfo, _: vk.Fence) -> vk.Result {
	return .ERROR_DEVICE_LOST
}

test_fail_create_image_view :: proc "system" (
	_: vk.Device, _: ^vk.ImageViewCreateInfo, _: ^vk.AllocationCallbacks, _: ^vk.ImageView,
) -> vk.Result {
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

// Copies the real device table into table and points c at it. Override entries
// after; restore c.h.api with the return value.
test_install_device_table :: proc(c: ^Context, table: ^vk.Device_VTable) -> ^vk.Device_VTable {
	orig := c.h.api
	table^, c.h.api = orig^, table
	return orig
}

@(test)
init_rejects_bad_handles_and_frees_partial_state :: proc(t: ^testing.T) {
	if !live_enabled() do return
	fail := vk.Result.ERROR_INITIALIZATION_FAILED
	c, small, partial: Context
	testing.expect_value(t, context_init(&c, {}), fail)
	testing.expect(t, c == Context{})
	testing.expect_value(t, context_init(nil, {}), fail)
	context_destroy(nil)
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	testing.expect_value(t, context_init(&g.c, host.present_handles(&g.host)), fail)
	testing.expect_value(t, context_init(&small, host.present_handles(&g.host), MIN_STAGING - 1), fail)
	testing.expect(t, small == Context{})
	fault := g.host.vtable
	fault.AllocateMemory = test_fail_allocate_memory
	h := host.present_handles(&g.host)
	h.api = &fault
	testing.expect_value(t, context_init(&partial, h), vk.Result.ERROR_OUT_OF_DEVICE_MEMORY)
	testing.expect(t, partial == Context{})
}

@(test)
image_round_trip_larger_than_staging :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)

	// 256x128 RGBA is 128 KiB, two staging chunks.
	pixels := make([]u8, 256 * 128 * 4)
	defer delete(pixels)
	test_pattern(pixels, 5)
	u := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}
	ok := vk.Result.SUCCESS
	img: Image
	defer destroy_image(&g.c, &img)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {256, 128}, 1, u, {.COLOR}), ok)
	levels := [1]Level{{width = 256, height = 128, data = pixels}}
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)
	out := make([]u8, len(pixels))
	defer delete(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels))
	// A second download proves the layout was restored for the shader path.
	slice.zero(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels))
	short := make([]u8, len(pixels) - 4)
	defer delete(short)
	testing.expect_value(t, download_image(&g.c, img, short), vk.Result.ERROR_INITIALIZATION_FAILED)
	// A failed submission must not corrupt the tracked layout: every barrier still chains, and the image stays readable.
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, nil, nil)
	defer {test_fault_end(&g.c, orig)}
	fault.CmdPipelineBarrier = test_fault_barrier
	for fail_at in ([3]int{1, 2, 0}) {
		test_fault.recorded = .SHADER_READ_ONLY_OPTIMAL
		test_fault.executed = .SHADER_READ_ONLY_OPTIMAL
		test_fault.layout_bad = 0
		test_fault.submit_calls = 0
		test_fault.fail_submit_at = fail_at
		want := vk.Result.ERROR_OUT_OF_DEVICE_MEMORY if fail_at != 0 else vk.Result.SUCCESS
		testing.expect_value(t, download_image(&g.c, img, out), want)
		testing.expect_value(t, test_fault.layout_bad, 0)
		testing.expect_value(t, test_fault.executed, vk.ImageLayout.SHADER_READ_ONLY_OPTIMAL)
		if fail_at == 0 {
			testing.expect(t, slice.equal(out, pixels))
			testing.expect_value(t, test_fault.submit_calls, 2)
		}
	}
}

@(test)
memory_and_mip_tables :: proc(t: ^testing.T) {
	props: vk.PhysicalDeviceMemoryProperties
	props.memoryTypes[0].propertyFlags = {.DEVICE_LOCAL}
	props.memoryTypes[1].propertyFlags = {.HOST_VISIBLE}
	props.memoryTypes[2].propertyFlags = {.HOST_VISIBLE, .HOST_COHERENT}
	for c in ([]struct {
		count, bits: u32,
		flags: vk.MemoryPropertyFlags,
		index: u32,
		ok: bool,
	}{
		{3, 0b111, {.DEVICE_LOCAL}, 0, true}, {3, 0b111, {.HOST_VISIBLE, .HOST_COHERENT}, 2, true},
		{3, 0b011, {.HOST_VISIBLE, .HOST_COHERENT}, 0, false}, {3, 0b110, {.DEVICE_LOCAL}, 0, false},
		{3, 0b111, {.LAZILY_ALLOCATED}, 0, false}, {2, 0b111, {.HOST_VISIBLE, .HOST_COHERENT}, 0, false},
		{0, 0b111, {.DEVICE_LOCAL}, 0, false},
	}) {
		props.memoryTypeCount = c.count
		index, ok := find_memory(props, c.bits, c.flags)
		testing.expect(t, ok == c.ok && index == c.index)
	}
	for c in ([]struct {
		format: vk.Format,
		w, h: u32,
		want: Mip_Layout,
		bytes: int,
	}{
		{.R8G8B8A8_UNORM, 1, 1, {4, 1, 1}, 4}, {.R8G8B8A8_UNORM, 5, 3, {20, 3, 1}, 60},
		{.R8G8B8A8_UNORM, 16, 16, {64, 16, 1}, 1024}, {.BC1_RGBA_UNORM_BLOCK, 1, 1, {8, 1, 4}, 8},
		{.BC1_RGBA_UNORM_BLOCK, 5, 3, {16, 1, 4}, 16}, {.BC1_RGBA_UNORM_BLOCK, 16, 16, {32, 4, 4}, 128},
		{.BC2_UNORM_BLOCK, 1, 1, {16, 1, 4}, 16}, {.BC2_UNORM_BLOCK, 5, 3, {32, 1, 4}, 32},
		{.BC2_UNORM_BLOCK, 16, 16, {64, 4, 4}, 256}, {.BC3_UNORM_BLOCK, 1, 1, {16, 1, 4}, 16},
		{.BC3_UNORM_BLOCK, 5, 3, {32, 1, 4}, 32}, {.BC3_UNORM_BLOCK, 16, 16, {64, 4, 4}, 256},
	}) {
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
	fail := vk.Result.ERROR_INITIALIZATION_FAILED
	testing.expect_value(t, context_init(&bad_ctx, {api = &dummy_api, instance = vk.Instance(uintptr(1))}), fail)
	testing.expect_value(t, context_init(&bad_ctx, {api = &dummy_api, resolve = dummy_resolve}), fail)
	destroy_buffer(nil, nil)
	destroy_image(nil, nil)
	destroy_mesh(nil, nil)
	destroy_texture(nil, nil)
	buf, img := Buffer{buffer = vk.Buffer(1)}, Image{image = vk.Image(1)}
	mesh, tex := Mesh{index_count = 3}, Texture{id = 1}
	destroy_buffer(nil, &buf)
	destroy_image(nil, &img)
	destroy_mesh(nil, &mesh)
	destroy_texture(nil, &tex)
	testing.expect(t, buf == Buffer{})
	testing.expect(t, img == Image{})
	testing.expect(t, mesh == Mesh{})
	testing.expect(t, tex == Texture{})
}

@(test)
mip_extent_floors_at_one :: proc(t: ^testing.T) {
	for expect, mip in ([6][2]u32{{16, 3}, {8, 1}, {4, 1}, {2, 1}, {1, 1}, {1, 1}}) {
		x, y := mip_extent({16, 3}, u32(mip))
		testing.expect_value(t, [2]u32{x, y}, expect)
	}
}

@(test)
image_and_buffer_rejections :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	fail, ok := vk.Result.ERROR_INITIALIZATION_FAILED, vk.Result.SUCCESS
	img: Image
	defer destroy_image(&g.c, &img)
	usage := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}
	for c in ([]struct {
		ext: vk.Extent2D,
		mips: u32,
	}{{{0, 4}, 1}, {{4, 4}, 0}, {{4, 4}, 4}, {{MAX_EXTENT + 1, 4}, 1}}) {
		testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, c.ext, c.mips, usage, {.COLOR}), fail)
	}
	testing.expect(t, img == Image{})
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 3, usage, {.COLOR}), ok)
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 3, usage, {.COLOR}), fail)
	pixels, mip1, mip2 := make([]u8, 4 * 4 * 4), make([]u8, 2 * 2 * 4), make([]u8, 4)
	defer delete(pixels)
	defer delete(mip1)
	defer delete(mip2)
	for bad in ([][]Level{{}, {{4, 4, pixels}, {2, 2, mip1}}, {{4, 4, pixels[:60]}, {2, 2, mip1}, {1, 1, mip2}},
		{{2, 4, pixels}, {2, 2, mip1}, {1, 1, mip2}}}) {
		testing.expect_value(t, upload_image(&g.c, img, bad), fail)
	}
	testing.expect_value(t, upload_image(&g.c, img, []Level{{4, 4, pixels}, {2, 2, mip1}, {1, 1, mip2}}), ok)
	b: Buffer
	defer destroy_buffer(&g.c, &b)
	host_flags := vk.MemoryPropertyFlags{.HOST_VISIBLE, .HOST_COHERENT}
	testing.expect_value(t, create_buffer(&g.c, &b, 0, {.TRANSFER_SRC}, host_flags), fail)
	testing.expect(t, b == Buffer{})
	testing.expect_value(t, create_buffer(&g.c, &b, 64, {.TRANSFER_SRC}, host_flags), ok)
	testing.expect_value(t, create_buffer(&g.c, &b, 64, {.TRANSFER_SRC}, host_flags), fail)
}

@(test)
bc3_chain_shares_and_splits_staging :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024, true) do return
	defer test_close(&g)
	u := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}
	ok := vk.Result.SUCCESS
	for c in ([]struct {
		fmt: vk.Format,
		ext: vk.Extent2D,
		mips, blk, seed: int,
	}{
		{.BC3_UNORM_BLOCK, {512, 256}, 10, 16, 31},
		{.BC1_RGBA_UNORM_BLOCK, {32, 16}, 6, 8, 17},
	}) {
		levels := make([]Level, c.mips)
		offsets := make([]int, c.mips)
		total := 0
		for &l, i in levels {
			w, h := max(c.ext.width >> u32(i), 1), max(c.ext.height >> u32(i), 1)
			l = {width = w, height = h, data = make([]u8, int(((w + 3) / 4) * ((h + 3) / 4)) * c.blk)}
			test_pattern(l.data, c.seed + i)
			offsets[i] = total
			total += len(l.data)
		}
		img: Image
		testing.expect_value(t, create_image(&g.c, &img, c.fmt, c.ext, u32(c.mips), u, {.COLOR}), ok)
		testing.expect_value(t, upload_image(&g.c, img, levels), ok)
		out := make([]u8, total)
		testing.expect_value(t, test_read_mips(&g.c, img, offsets, out), ok)
		for l, i in levels do testing.expect(t, slice.equal(out[offsets[i]:offsets[i] + len(l.data)], l.data))
		delete(out)
		destroy_image(&g.c, &img)
		for l in levels do delete(l.data)
		delete(levels)
		delete(offsets)
	}
}

@(test)
faults_leave_zero_state_and_recover :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024) do return
	defer test_close(&g)
	verts, idx := test_triangle_input(3)
	defer delete(verts)
	defer delete(idx)
	fault: vk.Device_VTable
	orig := test_install_device_table(&g.c, &fault)
	m: Mesh
	defer destroy_mesh(&g.c, &m)
	fault.QueueSubmit = test_fail_queue_submit
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.ERROR_DEVICE_LOST)
	testing.expect(t, m == Mesh{})
	g.c.h.api = orig
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.SUCCESS)
	testing.expect(t, test_mesh_matches(&g.c, m, verts, idx))
	destroy_mesh(&g.c, &m)
	g.c.h.api = &fault
	fault.QueueSubmit = orig.QueueSubmit
	fault.CreateImageView = test_fail_create_image_view
	img: Image
	oom := vk.Result.ERROR_OUT_OF_HOST_MEMORY
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 1, {.SAMPLED}, {.COLOR}), oom)
	testing.expect(t, img == Image{})
	lost := vk.Result.ERROR_DEVICE_LOST
	fault.CreateImageView = orig.CreateImageView
	fault.WaitForFences = test_fail_wait_fences
	staged := ([^]u8)(g.c.staging.mapped)[:g.c.staging.size]
	for &b in staged do b = 0xA5
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), lost)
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

limit_real_create_image: vk.ProcCreateImage
limit_create_images: int

limit_count_create_image :: proc "system" (
	d: vk.Device, info: ^vk.ImageCreateInfo, alloc: ^vk.AllocationCallbacks, img: ^vk.Image,
) -> vk.Result {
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
	fail := vk.Result.ERROR_INITIALIZATION_FAILED
	limit_hide_props = true
	missing: Context
	testing.expect_value(t, context_init(&missing, h), fail)
	testing.expect(t, missing == Context{})
	limit_hide_props = false
	c: Context
	defer context_destroy(&c)
	if !testing.expect_value(t, context_init(&c, h), vk.Result.SUCCESS) do return
	testing.expect_value(t, c.max_image, u32(4096))
	testing.expect_value(t, c.max_target, [2]u32{4096, 2048})
	counted: vk.Device_VTable
	orig_api := test_install_device_table(&c, &counted)
	defer {c.h.api = orig_api}
	limit_real_create_image = orig_api.CreateImage
	counted.CreateImage = limit_count_create_image
	usage := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_DST}
	img: Image
	defer destroy_image(&c, &img)
	testing.expect_value(t, create_image(&c, &img, .R8G8B8A8_UNORM, {4097, 4}, 1, usage, {.COLOR}), fail)
	testing.expect_value(t, create_image(&c, &img, .R8G8B8A8_UNORM, {4, 4097}, 1, usage, {.COLOR}), fail)
	testing.expect_value(t, limit_create_images, 0)
	testing.expect_value(t, create_image(&c, &img, .R8G8B8A8_UNORM, {4096, 4}, 1, usage, {.COLOR}), vk.Result.SUCCESS)
	testing.expect_value(t, limit_create_images, 1)
}

// One interposition harness for every fault-injection test: each wrapper records what it sees, each test asserts
// the counters it needs, so scripted waits, failing submits, lock-depth tracking and layout checks share one set.
Test_Fault :: struct {
	wait_script, idle_script:             [4]vk.Result, // scripted results; .SUCCESS runs the driver
	wait_len, idle_len, wait_next, idle_next: int,
	wait_calls, idle_calls, submit_calls: int,
	fail_submit_at:                       int, // submit fails here instead of running; 0 disables
	depth, layout_bad:                     int,
	recorded, executed:                   vk.ImageLayout,
	violations:                          int,
	confirmed, armed:                     bool,
	real_wait:                            vk.ProcWaitForFences,
	real_idle:                            vk.ProcQueueWaitIdle,
	real_submit:                          vk.ProcQueueSubmit,
	real_barrier:                         vk.ProcCmdPipelineBarrier,
}

test_fault: Test_Fault

test_fault_lock :: proc(_: rawptr) {
	if test_fault.depth > 0 do test_fault.violations += 1 // re-entrant take: the queue lock is not recursive
	test_fault.depth += 1
}

test_fault_unlock :: proc(_: rawptr) {
	test_fault.depth -= 1
}

@(private = "file")
test_fault_submit :: proc "system" (q: vk.Queue, n: u32, submits: [^]vk.SubmitInfo, fence: vk.Fence) -> vk.Result {
	test_fault.submit_calls += 1
	if test_fault.fail_submit_at > 0 && test_fault.submit_calls == test_fault.fail_submit_at {
		test_fault.recorded = test_fault.executed
		return .ERROR_OUT_OF_DEVICE_MEMORY
	}
	res := test_fault.real_submit(q, n, submits, fence)
	if res == .SUCCESS {
		test_fault.armed = true
		test_fault.executed = test_fault.recorded
	}
	if test_fault.depth != 1 do test_fault.violations += 1
	return res
}

test_fault_step :: proc "system" (script: ^[4]vk.Result, n: int, next: ^int) -> (vk.Result, bool) {
	if next^ >= n do return .SUCCESS, false
	res := script[next^]
	next^ += 1
	return res, res != .SUCCESS
}

test_fault_wait :: proc "system" (d: vk.Device, n: u32, fences: [^]vk.Fence, all: b32, timeout: u64) -> vk.Result {
	if !test_fault.armed do return test_fault.real_wait(d, n, fences, all, timeout)
	test_fault.wait_calls += 1
	if test_fault.depth > 0 do test_fault.violations += 1 // waits run after the lock is released
	if res, scripted := test_fault_step(&test_fault.wait_script, test_fault.wait_len, &test_fault.wait_next); scripted {
		if res == .ERROR_DEVICE_LOST {
			test_fault.real_wait(d, n, fences, all, timeout)
			test_fault.armed = false
		}
		return res
	}
	res := test_fault.real_wait(d, n, fences, all, timeout)
	if res == .SUCCESS || res == .ERROR_DEVICE_LOST do test_fault.armed = false
	if res == .SUCCESS do test_fault.confirmed = true
	return res
}

test_fault_idle :: proc "system" (q: vk.Queue) -> vk.Result {
	test_fault.idle_calls += 1
	if test_fault.depth == 0 do test_fault.violations += 1 // idle waits run under the queue lock
	if res, scripted := test_fault_step(&test_fault.idle_script, test_fault.idle_len, &test_fault.idle_next); scripted {
		if res == .ERROR_DEVICE_LOST {
			test_fault.real_idle(q)
			test_fault.armed = false
		}
		return res
	}
	res := test_fault.real_idle(q)
	if res == .SUCCESS || res == .ERROR_DEVICE_LOST do test_fault.armed = false
	if res == .SUCCESS do test_fault.confirmed = true
	return res
}

test_fault_barrier :: proc "system" (
	cmd: vk.CommandBuffer,
	src, dst: vk.PipelineStageFlags,
	flags: vk.DependencyFlags,
	mmc: u32,
	mmb: [^]vk.MemoryBarrier,
	bmc: u32,
	bmb: [^]vk.BufferMemoryBarrier,
	imc: u32,
	imb: [^]vk.ImageMemoryBarrier,
) {
	for i in 0 ..< imc {
		if imb[i].oldLayout != test_fault.recorded do test_fault.layout_bad += 1
		test_fault.recorded = imb[i].newLayout
	}
	test_fault.real_barrier(cmd, src, dst, flags, mmc, mmb, bmc, bmb, imc, imb)
}

test_fault_begin :: proc(c: ^Context, table: ^vk.Device_VTable, wait, idle: []vk.Result) -> ^vk.Device_VTable {
	orig := c.h.api
	test_fault = {
		real_wait = orig.WaitForFences, real_idle = orig.QueueWaitIdle,
		real_submit = orig.QueueSubmit, real_barrier = orig.CmdPipelineBarrier,
		wait_len = len(wait), idle_len = len(idle),
	}
	table^ = orig^
	table.QueueSubmit, table.WaitForFences, table.QueueWaitIdle = test_fault_submit, test_fault_wait, test_fault_idle
	c.h.api, c.h.lock, c.h.unlock = table, test_fault_lock, test_fault_unlock
	for r, i in wait do test_fault.wait_script[i] = r
	for r, i in idle do test_fault.idle_script[i] = r
	return orig
}

test_fault_end :: proc(c: ^Context, orig: ^vk.Device_VTable) {
	test_fault.real_idle(c.h.queue)
	test_fault.armed = false
	c.h.api, c.h.lock, c.h.unlock = orig, nil, nil
}

// Counts the one persistent-condition report from confirm_completion.
test_log_state :: struct {
	count: int,
	outer: log.Logger,
}

test_count_errors :: proc(d: rawptr, lvl: log.Level, msg: string, opts: log.Options, location := #caller_location) {
	st := (^test_log_state)(d)
	if lvl >= .Error && strings.has_prefix(msg, "viewport: queue completion not confirmed") {
		st.count += 1
		return
	}
	if st.outer.procedure != nil do st.outer.procedure(st.outer.data, lvl, msg, opts, location)
}

TEST_OOM :: vk.Result.ERROR_OUT_OF_HOST_MEMORY

// Keep the logger override and the failing upload in the same Odin context.

test_mesh_submit :: proc(
	t: ^testing.T, wait, idle: [3]vk.Result, wait_len, idle_len: int, result: vk.Result,
	fences, idles: int, confirmed := true, reports := 0, recovery := false,
) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state := test_log_state{outer = context.logger}
	context.logger = log.Logger{
		procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level,
	}

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	verts := [3]Vertex{{position = {0, 0, 0}}, {position = {1, 0, 0}}, {position = {0, 1, 0}}}
	indices := [3]u16{0, 1, 2}
	fault: vk.Device_VTable
	w, j := wait, idle // locals so the script slices below are addressable
	orig := test_fault_begin(&g.c, &fault, w[:wait_len], j[:idle_len])
	got := upload_mesh(&g.c, &m, verts[:], indices[:])
	test_fault_end(&g.c, orig)
	testing.expect(t, got == result && test_fault.confirmed == confirmed && test_fault.wait_calls == fences)
	testing.expect(t, test_fault.idle_calls == idles && test_state.count == reports)
	testing.expect(t, test_fault.violations == 0 && test_fault.depth == 0)
	if result != .SUCCESS do testing.expect(t, m.buffer.buffer == {})
	if !recovery do return
	m2: Mesh
	defer destroy_mesh(&g.c, &m2)
	testing.expect_value(t, upload_mesh(&g.c, &m2, verts[:], indices[:]), vk.Result.SUCCESS)
	out := make([]u8, int(m2.vertex_bytes))
	defer delete(out)
	testing.expect_value(t, test_read_buffer(&g.c, m2.buffer, out), vk.Result.SUCCESS)
}

// One row per confirm_completion branch: clean, wait-then-idle, both-fail-recover, repeated rounds, and lost.
@(test)
submit_fault_matrix :: proc(t: ^testing.T) {
	Case :: struct {
		wait, idle:         [3]vk.Result,
		wait_len, idle_len: int,
		result:             vk.Result,
		fences, idles:      int,
		reports:            int,
		confirmed:          bool,
		recovery:           bool,
	}
	OOM := [3]vk.Result{TEST_OOM, TEST_OOM, TEST_OOM}
	LOST := [3]vk.Result{.ERROR_DEVICE_LOST, .ERROR_DEVICE_LOST, .ERROR_DEVICE_LOST}
	for c in ([?]Case{
		{[3]vk.Result{}, [3]vk.Result{}, 0, 0, .SUCCESS, 1, 0, 0, true, false},
		{OOM, [3]vk.Result{}, 1, 0, TEST_OOM, 1, 1, 0, true, false},
		{OOM, OOM, 2, 1, TEST_OOM, 2, 2, 1, true, true},
		{OOM, OOM, 3, 2, TEST_OOM, 3, 3, 1, true, false},
		{LOST, [3]vk.Result{}, 1, 0, .ERROR_DEVICE_LOST, 1, 0, 0, false, false},
		{OOM, LOST, 1, 1, TEST_OOM, 1, 1, 0, false, false},
		{{TEST_OOM, .ERROR_DEVICE_LOST, TEST_OOM}, OOM, 2, 1, TEST_OOM, 2, 1, 1, false, false},
	}) {
		test_mesh_submit(
			t, c.wait, c.idle, c.wait_len, c.idle_len, c.result, c.fences, c.idles, c.confirmed, c.reports, c.recovery,
		)
	}
}

// The image upload path shares the submit: the original error returns after confirmation, and retry works.
@(test)
upload_image_path_confirms_before_return :: proc(t: ^testing.T) {
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	test_state := test_log_state{outer = context.logger}
	context.logger = log.Logger{
		procedure = test_count_errors, data = &test_state, lowest_level = context.logger.lowest_level,
	}

	img: Image
	defer destroy_image(&g.c, &img)
	usage := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_DST, .TRANSFER_SRC}
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {4, 4}, 1, usage, {.COLOR}), vk.Result.SUCCESS)
	pixels := make([]u8, 4 * 4 * 4)
	defer delete(pixels)
	test_pattern(pixels, 3)
	levels := [1]Level{{width = 4, height = 4, data = pixels}}

	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, []vk.Result{TEST_OOM}, []vk.Result{TEST_OOM})
	res := upload_image(&g.c, img, levels[:])
	test_fault_end(&g.c, orig)
	testing.expect(t, res == TEST_OOM && test_fault.confirmed && test_fault.violations == 0)
	testing.expect(t, test_fault.depth == 0 && test_state.count == 1)
	testing.expect_value(t, upload_image(&g.c, img, levels[:]), vk.Result.SUCCESS)
	out := make([]u8, len(pixels))
	defer delete(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels))
}

@(test)
queue_lock_brackets_every_submit :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g, 64 * 1024, true) do return
	defer test_close(&g)
	fault: vk.Device_VTable
	orig := test_fault_begin(&g.c, &fault, nil, nil)
	defer {test_fault_end(&g.c, orig)}
	verts, idx := test_triangle_input(64 * 1024 / size_of(Vertex) + 1)
	defer delete(verts)
	defer delete(idx)
	m: Mesh
	defer destroy_mesh(&g.c, &m)
	testing.expect_value(t, upload_mesh(&g.c, &m, verts, idx), vk.Result.SUCCESS)
	img: Image
	defer destroy_image(&g.c, &img)
	u := vk.ImageUsageFlags{.SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}
	testing.expect_value(t, create_image(&g.c, &img, .R8G8B8A8_UNORM, {64, 64}, 1, u, {.COLOR}), vk.Result.SUCCESS)
	pixels := make([]u8, 64 * 64 * 4)
	defer delete(pixels)
	test_pattern(pixels, 5)
	testing.expect_value(t, upload_image(&g.c, img, []Level{{64, 64, pixels}}), vk.Result.SUCCESS)
	out := make([]u8, len(pixels))
	defer delete(out)
	testing.expect_value(t, download_image(&g.c, img, out), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(out, pixels) && test_fault.submit_calls == 4 && test_fault.violations == 0)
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

	workers := [2]Queue_Worker{{c = &g.c, rounds = 8}, {c = &second, rounds = 8}}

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
