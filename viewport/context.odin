package viewport

import "shared:bifrost/present"
import "core:log"
import "core:math/bits"
import "core:time"
import vk "vendor:vulkan"

STAGING_SIZE :: 4 * 1024 * 1024
MIN_STAGING :: 64 * 1024
MAX_EXTENT :: 16384

// Owns a command pool, one reusable command buffer and a staging buffer on the borrowed device.
// Every GPU call is synchronous: begin waits for the previous submission, submit waits for its own.
Context :: struct {
	h:       present.Handles, // borrowed
	memory:  vk.PhysicalDeviceMemoryProperties,
	pool:    vk.CommandPool,
	cmd:     vk.CommandBuffer,
	fence:   vk.Fence,
	staging: Buffer, // host visible+coherent, mapped, TRANSFER_SRC|TRANSFER_DST, fixed size, reused
	max_image:  u32, // min(MAX_EXTENT, maxImageDimension2D)
	max_target: [2]u32, // min of max_image, framebuffer and viewport limits, per axis
}

Buffer :: struct {
	buffer: vk.Buffer,
	memory: vk.DeviceMemory,
	size:   int,
	mapped: rawptr,
}

Image :: struct {
	image:  vk.Image,
	memory: vk.DeviceMemory,
	view:   vk.ImageView, // format as created (UNORM for colour, as stored)
	srgb:   vk.ImageView, // same texels decoded as sRGB; zero when the format has no sRGB twin
	extent: vk.Extent2D,
	format: vk.Format,
	mips:   u32,
}

// The sRGB twin of a colour format, for images created MUTABLE_FORMAT. Only the formats the viewport uses.
@(private) srgb_twin :: proc(format: vk.Format) -> (vk.Format, bool) {
	#partial switch format {
	case .R8G8B8A8_UNORM: return .R8G8B8A8_SRGB, true
	case .B8G8R8A8_UNORM: return .B8G8R8A8_SRGB, true
	case .BC1_RGBA_UNORM_BLOCK: return .BC1_RGBA_SRGB_BLOCK, true
	case .BC2_UNORM_BLOCK: return .BC2_SRGB_BLOCK, true
	case .BC3_UNORM_BLOCK: return .BC3_SRGB_BLOCK, true
	}
	return .UNDEFINED, false
}

// Tightly packed mip data; BC formats are packed in 4x4 blocks.
Level :: struct {
	width, height: u32,
	data:          []u8,
}

context_init :: proc(c: ^Context, h: present.Handles, staging := STAGING_SIZE) -> (result: vk.Result) {
	g := present.gpu_handles(h)
	if c == nil || c.h.api != nil || g.api == nil || h.resolve == nil || h.instance == nil || staging < MIN_STAGING {
		return .ERROR_INITIALIZATION_FAILED
	}
	defer if result != .SUCCESS do context_destroy(c)
	c.h, c.memory = h, g.memory
	get := cast(vk.ProcGetPhysicalDeviceProperties)h.resolve(h.instance, "vkGetPhysicalDeviceProperties")
	if get == nil do return .ERROR_INITIALIZATION_FAILED
	props: vk.PhysicalDeviceProperties
	get(h.physical, &props)
	lim := props.limits
	c.max_image = min(MAX_EXTENT, lim.maxImageDimension2D)
	c.max_target = {
		min(c.max_image, lim.maxFramebufferWidth, lim.maxViewportDimensions[0]),
		min(c.max_image, lim.maxFramebufferHeight, lim.maxViewportDimensions[1]),
	}
	d, a := h.device, h.api
	pool_info := vk.CommandPoolCreateInfo{sType = .COMMAND_POOL_CREATE_INFO, flags = {.RESET_COMMAND_BUFFER}, queueFamilyIndex = h.family}
	a.CreateCommandPool(d, &pool_info, nil, &c.pool) or_return
	alloc := vk.CommandBufferAllocateInfo{sType = .COMMAND_BUFFER_ALLOCATE_INFO, commandPool = c.pool, level = .PRIMARY, commandBufferCount = 1}
	a.AllocateCommandBuffers(d, &alloc, &c.cmd) or_return
	// Signaled, so the first begin does not wait on work that was never submitted.
	fence_info := vk.FenceCreateInfo{sType = .FENCE_CREATE_INFO, flags = {.SIGNALED}}
	a.CreateFence(d, &fence_info, nil, &c.fence) or_return
	return create_buffer(c, &c.staging, staging, {.TRANSFER_SRC, .TRANSFER_DST}, {.HOST_VISIBLE, .HOST_COHERENT})
}

// Waits for the last submission, then releases everything. Safe on zero values.
context_destroy :: proc(c: ^Context) {
	if c == nil do return
	if c.h.api == nil {
		c^ = {}
		return
	}
	d, a := c.h.device, c.h.api
	if c.fence != {} {
		_ = a.WaitForFences(d, 1, &c.fence, true, max(u64))
		a.DestroyFence(d, c.fence, nil)
	}
	if c.pool != {} do a.DestroyCommandPool(d, c.pool, nil)
	destroy_buffer(c, &c.staging)
	c^ = {}
}

create_buffer :: proc(c: ^Context, b: ^Buffer, size: int, usage: vk.BufferUsageFlags, flags: vk.MemoryPropertyFlags) -> (result: vk.Result) {
	if c == nil || b == nil || b^ != {} || size <= 0 || c.h.api == nil {
		return .ERROR_INITIALIZATION_FAILED
	}
	d, a := c.h.device, c.h.api
	info := vk.BufferCreateInfo{sType = .BUFFER_CREATE_INFO, size = vk.DeviceSize(size), usage = usage, sharingMode = .EXCLUSIVE}
	temp: Buffer
	defer if result != .SUCCESS do destroy_buffer(c, &temp)
	a.CreateBuffer(d, &info, nil, &temp.buffer) or_return
	req: vk.MemoryRequirements
	a.GetBufferMemoryRequirements(d, temp.buffer, &req)
	alloc_memory(c, req, flags, &temp.memory) or_return
	a.BindBufferMemory(d, temp.buffer, temp.memory, 0) or_return
	if .HOST_VISIBLE in flags {
		a.MapMemory(d, temp.memory, 0, vk.DeviceSize(vk.WHOLE_SIZE), {}, &temp.mapped) or_return
	}
	temp.size = size
	b^ = temp
	return .SUCCESS
}

destroy_buffer :: proc(c: ^Context, b: ^Buffer) {
	if b == nil do return
	if c == nil || c.h.api == nil || (b.buffer == {} && b.memory == {}) {
		b^ = {}
		return
	}
	d, a := c.h.device, c.h.api
	if b.mapped != nil do a.UnmapMemory(d, b.memory)
	if b.buffer != {} do a.DestroyBuffer(d, b.buffer, nil)
	if b.memory != {} do a.FreeMemory(d, b.memory, nil)
	b^ = {}
}

// Device-local, optimal tiling, all mips, UNDEFINED layout. Format block size comes from block_size.
create_image :: proc(
	c: ^Context, img: ^Image, format: vk.Format, extent: vk.Extent2D,
	mips: u32, usage: vk.ImageUsageFlags, aspect: vk.ImageAspectFlags,
) -> (result: vk.Result) {
	max_mips := bits.log2(max(extent.width, extent.height)) + 1
	if c == nil || img == nil || img^ != {} || c.h.api == nil ||
	   extent.width == 0 || extent.height == 0 || extent.width > c.max_image || extent.height > c.max_image ||
	   mips == 0 || mips > max_mips {
		return .ERROR_INITIALIZATION_FAILED
	}
	d, a := c.h.device, c.h.api
	info := vk.ImageCreateInfo {
		sType = .IMAGE_CREATE_INFO, imageType = .D2, format = format, extent = {extent.width, extent.height, 1},
		mipLevels = mips, arrayLayers = 1, samples = {._1}, tiling = .OPTIMAL, usage = usage, sharingMode = .EXCLUSIVE, initialLayout = .UNDEFINED,
	}
	srgb, has_srgb := srgb_twin(format)
	if has_srgb do info.flags = {.MUTABLE_FORMAT}
	temp := Image{extent = extent, format = format, mips = mips}
	defer if result != .SUCCESS do destroy_image(c, &temp)
	a.CreateImage(d, &info, nil, &temp.image) or_return
	req: vk.MemoryRequirements
	a.GetImageMemoryRequirements(d, temp.image, &req)
	alloc_memory(c, req, {.DEVICE_LOCAL}, &temp.memory) or_return
	a.BindImageMemory(d, temp.image, temp.memory, 0) or_return
	view := vk.ImageViewCreateInfo {
		sType = .IMAGE_VIEW_CREATE_INFO, image = temp.image, viewType = .D2, format = format,
		subresourceRange = {aspectMask = aspect, levelCount = mips, layerCount = 1},
	}
	a.CreateImageView(d, &view, nil, &temp.view) or_return
	if has_srgb {
		view.format = srgb
		a.CreateImageView(d, &view, nil, &temp.srgb) or_return
	}
	img^ = temp
	return .SUCCESS
}

destroy_image :: proc(c: ^Context, img: ^Image) {
	if img == nil do return
	if c == nil || c.h.api == nil || (img.image == {} && img.memory == {} && img.view == {} && img.srgb == {}) {
		img^ = {}
		return
	}
	d, a := c.h.device, c.h.api
	if img.srgb != {} do a.DestroyImageView(d, img.srgb, nil)
	if img.view != {} do a.DestroyImageView(d, img.view, nil)
	if img.image != {} do a.DestroyImage(d, img.image, nil)
	if img.memory != {} do a.FreeMemory(d, img.memory, nil)
	img^ = {}
}

// Resets the pool, begins one-time recording. Waits for the previous submission first.
begin :: proc(c: ^Context) -> (cmd: vk.CommandBuffer, result: vk.Result) {
	if c == nil || c.h.api == nil || c.fence == {} do return {}, .ERROR_INITIALIZATION_FAILED
	d, a := c.h.device, c.h.api
	a.WaitForFences(d, 1, &c.fence, true, max(u64)) or_return
	a.ResetCommandPool(d, c.pool, {}) or_return
	info := vk.CommandBufferBeginInfo{sType = .COMMAND_BUFFER_BEGIN_INFO, flags = {.ONE_TIME_SUBMIT}}
	a.BeginCommandBuffer(c.cmd, &info) or_return
	return c.cmd, .SUCCESS
}

// Ends the recording, submits under the queue lock and waits for the fence.
submit :: proc(c: ^Context) -> (result: vk.Result) {
	d, a := c.h.device, c.h.api
	a.EndCommandBuffer(c.cmd) or_return
	a.ResetFences(d, 1, &c.fence) or_return
	info := vk.SubmitInfo{sType = .SUBMIT_INFO, commandBufferCount = 1, pCommandBuffers = &c.cmd}
	if c.h.lock != nil do c.h.lock(c.h.queue_user)
	result = a.QueueSubmit(c.h.queue, 1, &info, c.fence)
	if c.h.unlock != nil do c.h.unlock(c.h.queue_user)
	if result != .SUCCESS {
		// Nothing was submitted; replace the fence in its signaled state so the next begin cannot hang.
		a.DestroyFence(d, c.fence, nil)
		c.fence = {}
		fence_info := vk.FenceCreateInfo{sType = .FENCE_CREATE_INFO, flags = {.SIGNALED}}
		_ = a.CreateFence(d, &fence_info, nil, &c.fence)
		return
	}
	wait := a.WaitForFences(d, 1, &c.fence, true, max(u64))
	if wait == .SUCCESS || wait == .ERROR_DEVICE_LOST do return wait
	return confirm_completion(c, wait)
}

// The fence wait failed after QueueSubmit accepted the work, so that work may still be running. Nothing may be
// released until completion is confirmed. One QueueWaitIdle under the queue lock confirms it; a success or a lost
// device returns the original wait error. If the idle wait fails too, the render thread polls: a backoff sleep
// without the lock, a fence retry, then an idle under the lock, until one of them confirms or the device is lost.
// A driver that never confirms completion holds the render thread here by design: freeing in-flight work is worse.
@(private) confirm_completion :: proc(c: ^Context, wait: vk.Result) -> vk.Result {
	if idle := queue_idle(c); idle == .SUCCESS || idle == .ERROR_DEVICE_LOST do return wait
	log.errorf("viewport: queue completion not confirmed (fence wait %v, queue idle failed); holding the render thread", wait)
	d, a := c.h.device, c.h.api
	delay := time.Millisecond
	for {
		time.sleep(delay)
		delay = min(delay * 2, 100 * time.Millisecond)
		if r := a.WaitForFences(d, 1, &c.fence, true, max(u64)); r == .SUCCESS || r == .ERROR_DEVICE_LOST do return wait
		if idle := queue_idle(c); idle == .SUCCESS || idle == .ERROR_DEVICE_LOST do return wait
	}
}

// QueueWaitIdle under the queue lock, taken only for this call. Falls back to the instance resolver when the
// device table lacks the entry. Without any way to confirm, the result is an error and the caller keeps waiting.
@(private) queue_idle :: proc(c: ^Context) -> vk.Result {
	wait_idle := c.h.api.QueueWaitIdle
	if wait_idle == nil && c.h.resolve != nil do wait_idle = cast(vk.ProcQueueWaitIdle)c.h.resolve(c.h.instance, "vkQueueWaitIdle")
	if wait_idle == nil do return .ERROR_INITIALIZATION_FAILED
	if c.h.lock != nil do c.h.lock(c.h.queue_user)
	result := wait_idle(c.h.queue)
	if c.h.unlock != nil do c.h.unlock(c.h.queue_user)
	return result
}

// Uploads every mip. Each level must match its extent and the packed size of img.format.
// Mips are packed into staging (16-byte aligned) and submitted only when staging is full, then once more.
upload_image :: proc(c: ^Context, img: Image, levels: []Level) -> (result: vk.Result) {
	if c == nil || c.h.api == nil || img.image == {} || len(levels) != int(img.mips) do return .ERROR_INITIALIZATION_FAILED
	if _, _, _, ok := block_size(img.format); !ok do return .ERROR_FORMAT_NOT_SUPPORTED
	for level, i in levels {
		w, h := mip_extent(img.extent, u32(i))
		l, _ := mip_layout(img.format, w, h)
		if level.width != w || level.height != h || len(level.data) != mip_bytes(l) || int(l.row_bytes) > c.staging.size do return .ERROR_INITIALIZATION_FAILED
	}
	cmd := begin(c) or_return
	record_image_barrier(c, cmd, img, .UNDEFINED, .TRANSFER_DST_OPTIMAL, {.TOP_OF_PIPE}, {.TRANSFER}, {}, {.TRANSFER_WRITE})
	staged := ([^]u8)(c.staging.mapped)
	used := 0 // staging bytes claimed by copies recorded into cmd
	for level, i in levels {
		w, h := level.width, level.height
		l, _ := mip_layout(img.format, w, h)
		row := u32(0)
		for row < l.rows {
			start := (used + 15) &~ 15
			room := max(c.staging.size - start, 0) / int(l.row_bytes)
			if room == 0 {
				submit(c) or_return
				cmd = begin(c) or_return
				start, used = 0, 0
				room = c.staging.size / int(l.row_bytes)
			}
			n := min(u32(room), l.rows - row)
			size, first := int(n) * int(l.row_bytes), int(row) * int(l.row_bytes)
			copy(staged[start:start + size], level.data[first:first + size])
			region := vk.BufferImageCopy {
				bufferOffset = vk.DeviceSize(start), imageSubresource = {aspectMask = {.COLOR}, mipLevel = u32(i), layerCount = 1},
				imageOffset = {0, i32(row * l.row_texels), 0}, imageExtent = {w, min(n * l.row_texels, h - row * l.row_texels), 1},
			}
			c.h.api.CmdCopyBufferToImage(cmd, c.staging.buffer, img.image, .TRANSFER_DST_OPTIMAL, 1, &region)
			used, row = start + size, row + n
		}
	}
	record_image_barrier(c, cmd, img, .TRANSFER_DST_OPTIMAL, .SHADER_READ_ONLY_OPTIMAL, {.TRANSFER}, {.FRAGMENT_SHADER}, {.TRANSFER_WRITE}, {.SHADER_READ})
	return submit(c)
}

// Reads mip 0 of a 4 byte/pixel image into dst, leaving the image SHADER_READ_ONLY_OPTIMAL.
// Rows are copied through staging, one submission per chunk; the host reads each chunk after its fence.
// Each chunk's submission moves the image to TRANSFER_SRC and back, so a failed one leaves it SHADER_READ_ONLY_OPTIMAL.
download_image :: proc(c: ^Context, img: Image, dst: []u8) -> (result: vk.Result) {
	if c == nil || c.h.api == nil || img.image == {} do return .ERROR_INITIALIZATION_FAILED
	bw, bh, bytes, ok := block_size(img.format)
	if !ok do return .ERROR_FORMAT_NOT_SUPPORTED
	if bw != 1 || bh != 1 || bytes != 4 || len(dst) != int(img.extent.width) * int(img.extent.height) * 4 {
		return .ERROR_INITIALIZATION_FAILED
	}
	w, h := img.extent.width, img.extent.height
	l, _ := mip_layout(img.format, w, h)
	rows := u32(c.staging.size / int(l.row_bytes))
	if rows == 0 do return .ERROR_INITIALIZATION_FAILED
	staged := ([^]u8)(c.staging.mapped)
	for row := u32(0); row < h; row += rows {
		n := min(rows, h - row)
		cmd := begin(c) or_return
		record_image_barrier(c, cmd, img, .SHADER_READ_ONLY_OPTIMAL, .TRANSFER_SRC_OPTIMAL, {.FRAGMENT_SHADER}, {.TRANSFER}, {.SHADER_READ}, {.TRANSFER_READ})
		region := vk.BufferImageCopy{imageSubresource = {aspectMask = {.COLOR}, layerCount = 1}, imageOffset = {0, i32(row), 0}, imageExtent = {w, n, 1}}
		c.h.api.CmdCopyImageToBuffer(cmd, img.image, .TRANSFER_SRC_OPTIMAL, c.staging.buffer, 1, &region)
		record_buffer_barrier(c, cmd, c.staging.buffer, {.TRANSFER}, {.HOST}, {.TRANSFER_WRITE}, {.HOST_READ})
		record_image_barrier(c, cmd, img, .TRANSFER_SRC_OPTIMAL, .SHADER_READ_ONLY_OPTIMAL, {.TRANSFER}, {.FRAGMENT_SHADER}, {.TRANSFER_READ}, {.SHADER_READ})
		submit(c) or_return
		first, size := int(row) * int(l.row_bytes), int(n) * int(l.row_bytes)
		copy(dst[first:first + size], staged[:size])
	}
	return .SUCCESS
}

@(private) alloc_memory :: proc(c: ^Context, req: vk.MemoryRequirements, flags: vk.MemoryPropertyFlags, out: ^vk.DeviceMemory) -> vk.Result {
	index, found := find_memory(c.memory, req.memoryTypeBits, flags)
	if !found do return .ERROR_FEATURE_NOT_PRESENT
	alloc := vk.MemoryAllocateInfo{sType = .MEMORY_ALLOCATE_INFO, allocationSize = req.size, memoryTypeIndex = index}
	return c.h.api.AllocateMemory(c.h.device, &alloc, nil, out)
}

// Returns the Vulkan memory type index with all of flags among the allowed bits.
@(private) find_memory :: proc(props: vk.PhysicalDeviceMemoryProperties, type_bits: u32, flags: vk.MemoryPropertyFlags) -> (index: u32, ok: bool) {
	for i in 0 ..< props.memoryTypeCount {
		if type_bits & (u32(1) << i) != 0 && (props.memoryTypes[i].propertyFlags & flags) == flags do return i, true
	}
	return 0, false
}

// Texel block dimensions and bytes per block for the formats the viewport transfers.
@(private) block_size :: proc(format: vk.Format) -> (w, h, bytes: u32, ok: bool) {
	#partial switch format {
	case .R8G8B8A8_UNORM, .R8G8B8A8_SRGB, .B8G8R8A8_UNORM, .B8G8R8A8_SRGB: return 1, 1, 4, true
	case .BC1_RGBA_UNORM_BLOCK, .BC1_RGBA_SRGB_BLOCK: return 4, 4, 8, true
	case .BC2_UNORM_BLOCK, .BC2_SRGB_BLOCK, .BC3_UNORM_BLOCK, .BC3_SRGB_BLOCK: return 4, 4, 16, true
	}
	return 0, 0, 0, false
}

@(private) mip_extent :: proc(e: vk.Extent2D, mip: u32) -> (w, h: u32) {
	return max(e.width >> mip, 1), max(e.height >> mip, 1)
}

@(private) Mip_Layout :: struct {
	row_bytes, rows, row_texels: u32, // packed bytes per block row, block rows, texel rows per block row
}

@(private) mip_layout :: proc(format: vk.Format, w, h: u32) -> (layout: Mip_Layout, ok: bool) {
	bw, bh, bytes, supported := block_size(format)
	if !supported do return {}, false
	return {row_bytes = ((w + bw - 1) / bw) * bytes, rows = (h + bh - 1) / bh, row_texels = bh}, true
}

@(private) mip_bytes :: proc(l: Mip_Layout) -> int { return int(l.row_bytes) * int(l.rows) }

// Records one barrier covering every mip of img into cmd.
@(private) record_image_barrier :: proc(
	c: ^Context, cmd: vk.CommandBuffer, img: Image, old, new: vk.ImageLayout,
	src_stage, dst_stage: vk.PipelineStageFlags, src_access, dst_access: vk.AccessFlags,
) {
	barrier := vk.ImageMemoryBarrier {
		sType = .IMAGE_MEMORY_BARRIER, srcAccessMask = src_access, dstAccessMask = dst_access, oldLayout = old, newLayout = new,
		srcQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED, dstQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		image = img.image, subresourceRange = {aspectMask = {.COLOR}, levelCount = img.mips, layerCount = 1},
	}
	c.h.api.CmdPipelineBarrier(cmd, src_stage, dst_stage, {}, 0, nil, 0, nil, 1, &barrier)
}

// Records one barrier covering the whole buffer into cmd.
@(private) record_buffer_barrier :: proc(
	c: ^Context, cmd: vk.CommandBuffer, buffer: vk.Buffer,
	src_stage, dst_stage: vk.PipelineStageFlags, src_access, dst_access: vk.AccessFlags,
) {
	barrier := vk.BufferMemoryBarrier {
		sType = .BUFFER_MEMORY_BARRIER, srcAccessMask = src_access, dstAccessMask = dst_access,
		srcQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED, dstQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		buffer = buffer, size = vk.DeviceSize(vk.WHOLE_SIZE),
	}
	c.h.api.CmdPipelineBarrier(cmd, src_stage, dst_stage, {}, 0, nil, 1, &barrier, 0, nil)
}
