package viewport

import "base:runtime"
import "core:math/linalg"
import vk "vendor:vulkan"

MAX_DRAWS :: 256

// How a draw's texture coverage is used. Opaque ignores texture alpha.
Alpha :: enum u8 {
	Opaque,
	Test, // discards texels with texture alpha <= alpha_cutoff; writes depth
	Blend, // src-alpha blend, drawn after the opaque draws sorted back to front; no depth write
}

// Basic: fixed-direction lambert, written as UNORM bytes. Portrait: linear light, encoded once by the sRGB target.
Look :: enum u8 {
	Basic,
	Portrait,
}

// Mesh and texture are borrowed for the duration of render.
Draw :: struct {
	mesh:         ^Mesh,
	texture:      ^Texture, // nil => white
	clamp_uv:     bool, // false: REPEAT in U and V; true: CLAMP_TO_EDGE in U and V
	alpha:        Alpha,
	alpha_cutoff: f32, // literal: Test discards texture alpha outside the kept side; Blend does so only when cutoff > 0
	alpha_inclusive: bool, // true: keep alpha >= cutoff; false: keep alpha > cutoff
	specular:        [3]f32, // linear highlight strength; Portrait only, zero disables the highlight
	shininess:       f32, // Blinn-Phong exponent (0 disables); Portrait only, Basic ignores both fields
}

// Names a cached descriptor set: the texture id (0 for the white default), the view it samples and the sampler.
Desc_Key :: struct {
	tex_id:  u64,
	view:    vk.ImageView,
	sampler: vk.Sampler,
}

Renderer :: struct {
	pass:                    vk.RenderPass, // Basic: UNORM colour
	pass_srgb:               vk.RenderPass, // Portrait: sRGB view of the colour target; the hardware encodes on write
	set_layout:              vk.DescriptorSetLayout,
	layout:                  vk.PipelineLayout,
	pipeline:                vk.Pipeline, // Basic opaque and test
	pipeline_blend:          vk.Pipeline, // Basic blend
	pipeline_portrait:       vk.Pipeline, // Portrait opaque and test (pass_srgb)
	pipeline_portrait_blend: vk.Pipeline, // Portrait blend (pass_srgb)
	sampler:                 vk.Sampler,
	sampler_clamp:           vk.Sampler,
	descriptors:             vk.DescriptorPool,
	desc_cache:              map[Desc_Key]vk.DescriptorSet, // sets allocated from descriptors since its last reset
	desc_used:               int, // sets allocated from descriptors since its last reset
	white:                   Image,
	depth_format:            vk.Format,
}

// Color R8G8B8A8_UNORM, sampled after render. Depth is cleared on every render.
Target :: struct {
	color, depth:     Image,
	framebuffer:      vk.Framebuffer, // Basic: UNORM view of color
	framebuffer_srgb: vk.Framebuffer, // Portrait: sRGB view of the same image
}

// Must match the push constant block in mesh.vert and mesh.frag (specular at offset 100, shininess at 112;
// matrix alignment rounds size_of to 128, within the 128-byte minimum).
@(private)
Push :: struct {
	view_projection: matrix[4, 4]f32,
	eye:             [4]f32,
	flip_v:          u32,
	look:            u32,
	alpha_mode:      u32,
	alpha_cutoff:    f32,
	alpha_inclusive: u32,
	specular:        [3]f32,
	shininess:       f32,
	_pad:            [3]u32,
}
#assert(size_of(Push) == 128 && offset_of(Push, _pad) == 116)

renderer_init :: proc(c: ^Context, r: ^Renderer) -> (result: vk.Result) {
	if c == nil || r == nil || c.h.api == nil || c.h.resolve == nil || c.h.instance == nil || r.pass != {} {
		return .ERROR_INITIALIZATION_FAILED
	}
	defer if result != .SUCCESS do renderer_destroy(c, r)
	format_properties := cast(vk.ProcGetPhysicalDeviceFormatProperties)c.h.resolve(c.h.instance, "vkGetPhysicalDeviceFormatProperties")
	if format_properties == nil do return .ERROR_INITIALIZATION_FAILED
	// D16 has too few steps for the 1e4 near/far ratio of view_projection, so D32 is preferred.
	for format in ([2]vk.Format{.D32_SFLOAT, .D16_UNORM}) {
		props: vk.FormatProperties
		format_properties(c.h.physical, format, &props)
		if .DEPTH_STENCIL_ATTACHMENT in props.optimalTilingFeatures {
			r.depth_format = format
			break
		}
	}
	if r.depth_format == .UNDEFINED do return .ERROR_FORMAT_NOT_SUPPORTED
	create_pass(c, r, .R8G8B8A8_UNORM, &r.pass) or_return
	create_pass(c, r, .R8G8B8A8_SRGB, &r.pass_srgb) or_return
	create_pipelines(c, r) or_return
	d, a := c.h.device, c.h.api
	sampler := vk.SamplerCreateInfo {
		sType = .SAMPLER_CREATE_INFO, magFilter = .LINEAR, minFilter = .LINEAR, mipmapMode = .LINEAR,
		addressModeU = .REPEAT, addressModeV = .REPEAT, addressModeW = .REPEAT, maxLod = vk.LOD_CLAMP_NONE,
	}
	a.CreateSampler(d, &sampler, nil, &r.sampler) or_return
	sampler.addressModeU, sampler.addressModeV = .CLAMP_TO_EDGE, .CLAMP_TO_EDGE
	a.CreateSampler(d, &sampler, nil, &r.sampler_clamp) or_return
	pool_size := vk.DescriptorPoolSize{type = .COMBINED_IMAGE_SAMPLER, descriptorCount = MAX_DRAWS}
	pool := vk.DescriptorPoolCreateInfo{sType = .DESCRIPTOR_POOL_CREATE_INFO, maxSets = MAX_DRAWS, poolSizeCount = 1, pPoolSizes = &pool_size}
	a.CreateDescriptorPool(d, &pool, nil, &r.descriptors) or_return
	create_image(c, &r.white, .R8G8B8A8_UNORM, {1, 1}, 1, {.SAMPLED, .TRANSFER_DST}, {.COLOR}) or_return
	white := [4]u8{255, 255, 255, 255}
	levels := [1]Level{{width = 1, height = 1, data = white[:]}}
	return upload_image(c, r.white, levels[:])
}

// Safe on zero values. Work is synchronous, so nothing is in flight when this runs.
renderer_destroy :: proc(c: ^Context, r: ^Renderer) {
	if r == nil do return
	if c != nil && c.h.api != nil {
		d, a := c.h.device, c.h.api
		if r.descriptors != {} do a.DestroyDescriptorPool(d, r.descriptors, nil)
		for s in ([2]vk.Sampler{r.sampler_clamp, r.sampler}) do if s != {} do a.DestroySampler(d, s, nil)
		for p in ([4]vk.Pipeline{r.pipeline_portrait_blend, r.pipeline_portrait, r.pipeline_blend, r.pipeline}) do if p != {} do a.DestroyPipeline(d, p, nil)
		if r.layout != {} do a.DestroyPipelineLayout(d, r.layout, nil)
		if r.set_layout != {} do a.DestroyDescriptorSetLayout(d, r.set_layout, nil)
		for p in ([2]vk.RenderPass{r.pass_srgb, r.pass}) do if p != {} do a.DestroyRenderPass(d, p, nil)
		destroy_image(c, &r.white)
	}
	delete(r.desc_cache)
	r^ = {}
}

target_init :: proc(c: ^Context, r: ^Renderer, t: ^Target, width, height: u32) -> (result: vk.Result) {
	if c == nil || r == nil || t == nil || c.h.api == nil || r.pass == {} || r.pass_srgb == {} || t^ != {} ||
	   width == 0 || height == 0 || width > c.max_target[0] || height > c.max_target[1] {
		return .ERROR_INITIALIZATION_FAILED
	}
	defer if result != .SUCCESS do target_destroy(c, t)
	extent := vk.Extent2D{width, height}
	create_image(c, &t.color, .R8G8B8A8_UNORM, extent, 1, {.COLOR_ATTACHMENT, .SAMPLED, .TRANSFER_SRC}, {.COLOR}) or_return
	create_image(c, &t.depth, r.depth_format, extent, 1, {.DEPTH_STENCIL_ATTACHMENT}, {.DEPTH}) or_return
	if t.color.srgb == {} do return .ERROR_FORMAT_NOT_SUPPORTED
	views := [2]vk.ImageView{t.color.view, t.depth.view}
	info := vk.FramebufferCreateInfo {
		sType = .FRAMEBUFFER_CREATE_INFO, renderPass = r.pass,
		attachmentCount = 2, pAttachments = &views[0], width = width, height = height, layers = 1,
	}
	c.h.api.CreateFramebuffer(c.h.device, &info, nil, &t.framebuffer) or_return
	views_srgb := [2]vk.ImageView{t.color.srgb, t.depth.view}
	info.renderPass, info.pAttachments = r.pass_srgb, &views_srgb[0]
	return c.h.api.CreateFramebuffer(c.h.device, &info, nil, &t.framebuffer_srgb)
}

// Safe on zero values.
target_destroy :: proc(c: ^Context, t: ^Target) {
	if t == nil do return
	if c != nil && c.h.api != nil {
		if t.framebuffer_srgb != {} do c.h.api.DestroyFramebuffer(c.h.device, t.framebuffer_srgb, nil)
		if t.framebuffer != {} do c.h.api.DestroyFramebuffer(c.h.device, t.framebuffer, nil)
	}
	destroy_image(c, &t.depth)
	destroy_image(c, &t.color)
	t^ = {}
}

// Eye of a camera matrix, from the null vector of view_projection. With a rigid view and a projection, rows 0, 1
// and 3 alone determine it. Returns (eye, 1) for a perspective camera and (direction toward the viewer, 0) for an
// orthographic one. Degenerate input gives (0, 0, 1, 0).
@(private) camera_eye :: proc(vp: matrix[4, 4]f32) -> [4]f32 {
	cols: [4][3]f64
	for j in 0 ..< 4 {
		cols[j] = {f64(vp[0, j]), f64(vp[1, j]), f64(vp[3, j])}
	}
	// x_j = (-1)^j det(rows {0, 1, 3} without column j) is the null vector of the 3x4 matrix.
	c01, c23 := linalg.cross(cols[0], cols[1]), linalg.cross(cols[2], cols[3])
	x := [4]f64{linalg.dot(cols[1], c23), -linalg.dot(cols[0], c23), linalg.dot(cols[3], c01), -linalg.dot(cols[2], c01)}
	// Toward the viewer: -row 3 of a perspective matrix, or -row 2 for orthographic (LESS depth grows away).
	back := [3]f64{-f64(vp[3, 0]), -f64(vp[3, 1]), -f64(vp[3, 2])}
	if back == {} do back = {-f64(vp[2, 0]), -f64(vp[2, 1]), -f64(vp[2, 2])}
	xyz := [3]f64{x[0], x[1], x[2]}
	scale := max(abs(xyz[0]), abs(xyz[1]), abs(xyz[2]), abs(x[3]))
	if !(scale > 0) do return {0, 0, 1, 0}
	if abs(x[3]) > 1e-13 * scale do return {f32(xyz[0] / x[3]), f32(xyz[1] / x[3]), f32(xyz[2] / x[3]), 1}
	dir := xyz / scale
	length := linalg.length(dir)
	if !(length > 0) do return {0, 0, 1, 0}
	dir /= length
	if linalg.dot(dir, back) < 0 do dir = -dir
	return {f32(dir[0]), f32(dir[1]), f32(dir[2]), 0}
}

// Records and submits one pass. Clears to clear, then draws. Opaque and test draws go first in submission order;
// blend draws follow, sorted back to front by view depth of their bounds centre (stable). Draws that sample the same
// texture, view and sampler share a descriptor set from r.desc_cache. clear is display-encoded sRGB in both looks (decoded to linear for Portrait's sRGB view; alpha
// is not converted). Leaves t.color SHADER_READ_ONLY_OPTIMAL.
render :: proc(
	c: ^Context,
	r: ^Renderer,
	t: ^Target,
	view_projection: matrix[4, 4]f32,
	draws: []Draw,
	clear := [4]f32{0.06, 0.07, 0.09, 1},
	look := Look.Basic,
) -> (
	result: vk.Result,
) {
	if c == nil || r == nil || t == nil || c.h.api == nil || r.pipeline == {} || t.framebuffer == {} || len(draws) > MAX_DRAWS {
		return .ERROR_INITIALIZATION_FAILED
	}
	if look != .Basic && look != .Portrait do return .ERROR_INITIALIZATION_FAILED
	for draw in draws {
		if draw.mesh == nil || draw.mesh.buffer.buffer == {} || (draw.texture != nil && draw.texture.image.view == {}) {
			return .ERROR_INITIALIZATION_FAILED
		}
		if draw.alpha > .Blend || !(draw.alpha_cutoff >= -1 && draw.alpha_cutoff <= 1) do return .ERROR_INITIALIZATION_FAILED
		if !finite(draw.shininess) || draw.shininess < 0 do return .ERROR_INITIALIZATION_FAILED
		for s in draw.specular {
			if !finite(s) || s < 0 do return .ERROR_INITIALIZATION_FAILED
		}
	}
	portrait := look == .Portrait
	pass_fb := t.framebuffer_srgb if portrait else t.framebuffer
	pass := r.pass_srgb if portrait else r.pass
	opaque_pipeline := r.pipeline_portrait if portrait else r.pipeline
	blend_pipeline := r.pipeline_portrait_blend if portrait else r.pipeline_blend
	if pass_fb == {} || opaque_pipeline == {} || blend_pipeline == {} do return .ERROR_INITIALIZATION_FAILED

	// Opaque and test in submission order from the front; blend packed from the back, reversed back to submission
	// order and stably sorted back to front by clip w (perspective) or clip z (orthographic).
	eye := camera_eye(view_projection)
	order: [MAX_DRAWS]int = ---
	depth: [MAX_DRAWS]f32 = ---
	n_opaque, blend_pos := 0, len(draws)
	for draw, i in draws {
		if draw.alpha == .Blend {
			blend_pos -= 1
			order[blend_pos] = i
			b := draw.mesh.bounds
			center := b.min * 0.5 + b.max * 0.5
			clip := view_projection * [4]f32{center[0], center[1], center[2], 1}
			depth[i] = clip.w if eye.w > 0.5 else clip.z
		} else {
			order[n_opaque] = i
			n_opaque += 1
		}
	}
	for l, hi := blend_pos, len(draws) - 1; l < hi; l, hi = l + 1, hi - 1 {
		order[l], order[hi] = order[hi], order[l]
	}
	blends := order[blend_pos:len(draws)]
	for k in 1 ..< len(blends) {
		j := k
		for j > 0 && depth[blends[j - 1]] < depth[blends[j]] {
			blends[j - 1], blends[j] = blends[j], blends[j - 1]
			j -= 1
		}
	}

	d, a := c.h.device, c.h.api
	// Set lookup and allocation happen before begin, so a failure leaves no recording open.
	keys: [MAX_DRAWS]Desc_Key = ---
	fresh: [MAX_DRAWS]bool = --- // synthetic texture (id 0): never cached, so it always gets its own set
	for draw, i in draws {
		img := r.white
		tex_id := u64(0)
		is_fresh := false
		if draw.texture != nil {
			img, tex_id, is_fresh = draw.texture.image, draw.texture.id, draw.texture.id == 0
		}
		view := img.srgb if portrait && img.srgb != {} else img.view
		keys[i] = {tex_id = tex_id, view = view, sampler = r.sampler_clamp if draw.clamp_uv else r.sampler}
		fresh[i] = is_fresh
	}
	// Reset only when this frame's new sets do not fit. After a reset the frame fits, since len(draws) <= MAX_DRAWS.
	room := MAX_DRAWS - r.desc_used
	if len(draws) > room && count_new_sets(r, keys[:len(draws)], fresh[:len(draws)], room) > room {
		a.ResetDescriptorPool(d, r.descriptors, {}) or_return
		runtime.clear_map(&r.desc_cache) // the builtin clear is shadowed by render's clear parameter
		r.desc_used = 0
	}
	sets: [MAX_DRAWS]vk.DescriptorSet = ---
	for i in 0 ..< len(draws) {
		if !fresh[i] {
			if i > 0 && !fresh[i - 1] && keys[i] == keys[i - 1] {
				sets[i] = sets[i - 1]
				continue
			}
			if set, ok := r.desc_cache[keys[i]]; ok {
				sets[i] = set
				continue
			}
		}
		alloc := vk.DescriptorSetAllocateInfo{sType = .DESCRIPTOR_SET_ALLOCATE_INFO, descriptorPool = r.descriptors, descriptorSetCount = 1, pSetLayouts = &r.set_layout}
		a.AllocateDescriptorSets(d, &alloc, &sets[i]) or_return
		info := vk.DescriptorImageInfo{sampler = keys[i].sampler, imageView = keys[i].view, imageLayout = .SHADER_READ_ONLY_OPTIMAL}
		write := vk.WriteDescriptorSet{sType = .WRITE_DESCRIPTOR_SET, dstSet = sets[i], descriptorCount = 1, descriptorType = .COMBINED_IMAGE_SAMPLER, pImageInfo = &info}
		a.UpdateDescriptorSets(d, 1, &write, 0, nil)
		r.desc_used += 1
		if !fresh[i] do r.desc_cache[keys[i]] = sets[i]
	}
	cmd := begin(c) or_return
	pass_clear := linalg.vector4_srgb_to_linear(clear) if portrait else clear
	clears := [2]vk.ClearValue{{color = {float32 = pass_clear}}, {depthStencil = {depth = 1}}}
	pass_info := vk.RenderPassBeginInfo {
		sType = .RENDER_PASS_BEGIN_INFO, renderPass = pass, framebuffer = pass_fb,
		renderArea = {extent = t.color.extent}, clearValueCount = 2, pClearValues = &clears[0],
	}
	a.CmdBeginRenderPass(cmd, &pass_info, .INLINE)
	viewport := vk.Viewport{width = f32(t.color.extent.width), height = f32(t.color.extent.height), maxDepth = 1}
	scissor := vk.Rect2D{extent = t.color.extent}
	a.CmdSetViewport(cmd, 0, 1, &viewport)
	a.CmdSetScissor(cmd, 0, 1, &scissor)
	bound, bound_set, bound_vb, bound_ib, bound_ib_off := vk.Pipeline{}, vk.DescriptorSet{}, vk.Buffer{}, vk.Buffer{}, vk.DeviceSize(0)
	Draw_Push :: struct {
		flip_v, alpha_mode, alpha_cutoff, alpha_inclusive: u32,
		specular:                                          [3]u32,
		shininess:                                         u32,
	}
	push := Push{view_projection = view_projection, eye = eye, look = u32(look)}
	last_push: Draw_Push
	pushed := false
	for k in 0 ..< len(draws) {
		i := order[k]
		draw := draws[i]
		pipeline := blend_pipeline if draw.alpha == .Blend else opaque_pipeline
		if pipeline != bound {
			a.CmdBindPipeline(cmd, .GRAPHICS, pipeline)
			bound = pipeline
		}
		key := Draw_Push {
			flip_v          = u32(draw.texture != nil && draw.texture.flip_v),
			alpha_mode      = u32(draw.alpha),
			alpha_cutoff    = transmute(u32)draw.alpha_cutoff,
			alpha_inclusive = u32(draw.alpha_inclusive),
			specular        = transmute([3]u32)draw.specular,
			shininess       = transmute(u32)draw.shininess,
		}
		if !pushed || key != last_push {
			push.flip_v, push.alpha_mode, push.alpha_cutoff, push.alpha_inclusive = key.flip_v, key.alpha_mode, draw.alpha_cutoff, key.alpha_inclusive
			push.specular, push.shininess = draw.specular, draw.shininess
			a.CmdPushConstants(cmd, r.layout, {.VERTEX, .FRAGMENT}, 0, size_of(Push), &push)
			last_push, pushed = key, true
		}
		if sets[i] != bound_set {
			a.CmdBindDescriptorSets(cmd, .GRAPHICS, r.layout, 0, 1, &sets[i], 0, nil)
			bound_set = sets[i]
		}
		if draw.mesh.buffer.buffer != bound_vb {
			offset := vk.DeviceSize(0)
			a.CmdBindVertexBuffers(cmd, 0, 1, &draw.mesh.buffer.buffer, &offset)
			bound_vb = draw.mesh.buffer.buffer
		}
		if draw.mesh.buffer.buffer != bound_ib || draw.mesh.vertex_bytes != bound_ib_off {
			a.CmdBindIndexBuffer(cmd, draw.mesh.buffer.buffer, draw.mesh.vertex_bytes, .UINT16)
			bound_ib, bound_ib_off = draw.mesh.buffer.buffer, draw.mesh.vertex_bytes
		}
		a.CmdDrawIndexed(cmd, draw.mesh.index_count, 1, 0, 0, 0)
	}
	a.CmdEndRenderPass(cmd)
	return submit(c)
}

// Pool sets a frame needs: one per fresh draw, and one per distinct key not already cached. Stops once n > limit.
@(private) count_new_sets :: proc(r: ^Renderer, keys: []Desc_Key, fresh: []bool, limit: int) -> (n: int) {
	for i in 0 ..< len(keys) {
		if !fresh[i] {
			if keys[i] in r.desc_cache do continue
			dup := false
			for j in 0 ..< i do if !fresh[j] && keys[j] == keys[i] {
				dup = true
				break
			}
			if dup do continue
		}
		n += 1
		if n > limit do return
	}
	return
}

// Sampling view of an image for a descriptor set. The image must be SHADER_READ_ONLY_OPTIMAL.
image_info :: proc(img: Image, sampler: vk.Sampler) -> vk.DescriptorImageInfo {
	return {sampler = sampler, imageView = img.view, imageLayout = .SHADER_READ_ONLY_OPTIMAL}
}

// Colour is attached in the given format (the UNORM target or its sRGB view).
@(private) create_pass :: proc(c: ^Context, r: ^Renderer, color_format: vk.Format, out: ^vk.RenderPass) -> vk.Result {
	attachments := [2]vk.AttachmentDescription {
		{format = color_format, samples = {._1}, loadOp = .CLEAR, storeOp = .STORE, stencilLoadOp = .DONT_CARE, stencilStoreOp = .DONT_CARE, initialLayout = .UNDEFINED, finalLayout = .SHADER_READ_ONLY_OPTIMAL},
		{format = r.depth_format, samples = {._1}, loadOp = .CLEAR, storeOp = .DONT_CARE, stencilLoadOp = .DONT_CARE, stencilStoreOp = .DONT_CARE, initialLayout = .UNDEFINED, finalLayout = .DEPTH_STENCIL_ATTACHMENT_OPTIMAL},
	}
	color := vk.AttachmentReference{attachment = 0, layout = .COLOR_ATTACHMENT_OPTIMAL}
	depth := vk.AttachmentReference{attachment = 1, layout = .DEPTH_STENCIL_ATTACHMENT_OPTIMAL}
	subpass := vk.SubpassDescription{pipelineBindPoint = .GRAPHICS, colorAttachmentCount = 1, pColorAttachments = &color, pDepthStencilAttachment = &depth}
	// Same external dependencies as the bifrost viewport example: a previously sampled target is safe to re-render.
	deps := [2]vk.SubpassDependency {
		{srcSubpass = vk.SUBPASS_EXTERNAL, dstSubpass = 0, srcStageMask = {.FRAGMENT_SHADER}, dstStageMask = {.COLOR_ATTACHMENT_OUTPUT, .EARLY_FRAGMENT_TESTS}, srcAccessMask = {.SHADER_READ}, dstAccessMask = {.COLOR_ATTACHMENT_WRITE, .DEPTH_STENCIL_ATTACHMENT_WRITE}},
		{srcSubpass = 0, dstSubpass = vk.SUBPASS_EXTERNAL, srcStageMask = {.COLOR_ATTACHMENT_OUTPUT}, dstStageMask = {.FRAGMENT_SHADER}, srcAccessMask = {.COLOR_ATTACHMENT_WRITE}, dstAccessMask = {.SHADER_READ}},
	}
	info := vk.RenderPassCreateInfo {
		sType = .RENDER_PASS_CREATE_INFO, attachmentCount = 2, pAttachments = &attachments[0],
		subpassCount = 1, pSubpasses = &subpass, dependencyCount = 2, pDependencies = &deps[0],
	}
	return c.h.api.CreateRenderPass(c.h.device, &info, nil, out)
}

@(private) create_pipelines :: proc(c: ^Context, r: ^Renderer) -> vk.Result {
	d, a := c.h.device, c.h.api
	binding := vk.DescriptorSetLayoutBinding{binding = 0, descriptorType = .COMBINED_IMAGE_SAMPLER, descriptorCount = 1, stageFlags = {.FRAGMENT}}
	set_info := vk.DescriptorSetLayoutCreateInfo{sType = .DESCRIPTOR_SET_LAYOUT_CREATE_INFO, bindingCount = 1, pBindings = &binding}
	a.CreateDescriptorSetLayout(d, &set_info, nil, &r.set_layout) or_return
	range := vk.PushConstantRange{stageFlags = {.VERTEX, .FRAGMENT}, size = size_of(Push)}
	layout := vk.PipelineLayoutCreateInfo{sType = .PIPELINE_LAYOUT_CREATE_INFO, setLayoutCount = 1, pSetLayouts = &r.set_layout, pushConstantRangeCount = 1, pPushConstantRanges = &range}
	a.CreatePipelineLayout(d, &layout, nil, &r.layout) or_return
	vert_code, frag_code := #load("mesh.vert.spv", []u32), #load("mesh.frag.spv", []u32)
	shader := vk.ShaderModuleCreateInfo{sType = .SHADER_MODULE_CREATE_INFO, codeSize = len(vert_code) * 4, pCode = raw_data(vert_code)}
	vert, frag: vk.ShaderModule
	a.CreateShaderModule(d, &shader, nil, &vert) or_return
	defer a.DestroyShaderModule(d, vert, nil)
	shader.codeSize, shader.pCode = len(frag_code) * 4, raw_data(frag_code)
	a.CreateShaderModule(d, &shader, nil, &frag) or_return
	defer a.DestroyShaderModule(d, frag, nil)
	stages := [2]vk.PipelineShaderStageCreateInfo {
		{sType = .PIPELINE_SHADER_STAGE_CREATE_INFO, stage = {.VERTEX}, module = vert, pName = "main"},
		{sType = .PIPELINE_SHADER_STAGE_CREATE_INFO, stage = {.FRAGMENT}, module = frag, pName = "main"},
	}
	// Opaque and test: depth write on, no blending. Blend: depth write off, src-alpha over, RGB only so target alpha stays clear.
	opaque_attachment := vk.PipelineColorBlendAttachmentState{colorWriteMask = {.R, .G, .B, .A}}
	blend_attachment := vk.PipelineColorBlendAttachmentState {
		blendEnable = true, srcColorBlendFactor = .SRC_ALPHA, dstColorBlendFactor = .ONE_MINUS_SRC_ALPHA, colorBlendOp = .ADD,
		srcAlphaBlendFactor = .ONE, dstAlphaBlendFactor = .ZERO, alphaBlendOp = .ADD, colorWriteMask = {.R, .G, .B},
	}
	r.pipeline = make_pipeline(c, r, r.pass, stages[:], false, &opaque_attachment) or_return
	r.pipeline_blend = make_pipeline(c, r, r.pass, stages[:], true, &blend_attachment) or_return
	r.pipeline_portrait = make_pipeline(c, r, r.pass_srgb, stages[:], false, &opaque_attachment) or_return
	r.pipeline_portrait_blend = make_pipeline(c, r, r.pass_srgb, stages[:], true, &blend_attachment) or_return
	return .SUCCESS
}

@(private) make_pipeline :: proc(
	c: ^Context, r: ^Renderer, pass: vk.RenderPass, stages: []vk.PipelineShaderStageCreateInfo,
	blend_mode: bool, attachment: ^vk.PipelineColorBlendAttachmentState,
) -> (pipeline: vk.Pipeline, result: vk.Result) {
	bindings := vk.VertexInputBindingDescription{stride = size_of(Vertex), inputRate = .VERTEX}
	attrs := [4]vk.VertexInputAttributeDescription {
		{location = 0, format = .R32G32B32_SFLOAT, offset = u32(offset_of(Vertex, position))},
		{location = 1, format = .R16G16B16A16_SNORM, offset = u32(offset_of(Vertex, normal))},
		{location = 2, format = .R32G32_SFLOAT, offset = u32(offset_of(Vertex, uv))},
		{location = 3, format = .R8G8B8A8_UNORM, offset = u32(offset_of(Vertex, color))},
	}
	input := vk.PipelineVertexInputStateCreateInfo {
		sType = .PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO, vertexBindingDescriptionCount = 1, pVertexBindingDescriptions = &bindings,
		vertexAttributeDescriptionCount = 4, pVertexAttributeDescriptions = &attrs[0],
	}
	assembly := vk.PipelineInputAssemblyStateCreateInfo{sType = .PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, topology = .TRIANGLE_LIST}
	viewport := vk.PipelineViewportStateCreateInfo{sType = .PIPELINE_VIEWPORT_STATE_CREATE_INFO, viewportCount = 1, scissorCount = 1}
	raster := vk.PipelineRasterizationStateCreateInfo{sType = .PIPELINE_RASTERIZATION_STATE_CREATE_INFO, polygonMode = .FILL, lineWidth = 1}
	samples := vk.PipelineMultisampleStateCreateInfo{sType = .PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, rasterizationSamples = {._1}}
	depth := vk.PipelineDepthStencilStateCreateInfo{sType = .PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO, depthTestEnable = true, depthWriteEnable = !blend_mode, depthCompareOp = .LESS_OR_EQUAL}
	blend := vk.PipelineColorBlendStateCreateInfo{sType = .PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, attachmentCount = 1, pAttachments = attachment}
	states := [2]vk.DynamicState{.VIEWPORT, .SCISSOR}
	dynamic_state := vk.PipelineDynamicStateCreateInfo{sType = .PIPELINE_DYNAMIC_STATE_CREATE_INFO, dynamicStateCount = 2, pDynamicStates = &states[0]}
	info := vk.GraphicsPipelineCreateInfo {
		sType = .GRAPHICS_PIPELINE_CREATE_INFO, stageCount = 2, pStages = raw_data(stages),
		pVertexInputState = &input, pInputAssemblyState = &assembly, pViewportState = &viewport,
		pRasterizationState = &raster, pMultisampleState = &samples, pDepthStencilState = &depth,
		pColorBlendState = &blend, pDynamicState = &dynamic_state, layout = r.layout, renderPass = pass,
	}
	result = c.h.api.CreateGraphicsPipelines(c.h.device, 0, 1, &info, nil, &pipeline)
	return
}
