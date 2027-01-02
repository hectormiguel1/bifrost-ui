#+test
package viewport

@(require) import "core:math"
@(require) import "core:math/linalg"
@(require) import "core:mem"
@(require) import "core:slice"
@(require) import "core:sync"
@(require) import "core:testing"
@(require) import vk "vendor:vulkan"

test_default_clear := [4]u8{15, 18, 23, 255} // (0.06, 0.07, 0.09) at unorm8 rounding

Scene_Rig :: struct {
	g: Test_GPU, r: Renderer, tgt: Target, out: []u8, w, h: int,
	meshes: [16]Mesh, texs: [8]Texture, n_mesh, n_tex: int,
}

rig_open :: proc(t: ^testing.T, rig: ^Scene_Rig, w, h: u32) -> bool {
	if !test_setup(t, &rig.g, &rig.r) do return false
	if !rig_target(t, rig, w, h) {
		test_teardown(&rig.g, &rig.r)
		return false
	}
	return true
}

rig_target :: proc(t: ^testing.T, rig: ^Scene_Rig, w, h: u32) -> bool {
	delete(rig.out)
	rig.out = nil
	target_destroy(&rig.g.c, &rig.tgt)
	if !testing.expect_value(t, target_init(&rig.g.c, &rig.r, &rig.tgt, w, h), vk.Result.SUCCESS) do return false
	rig.out = make([]u8, int(w) * int(h) * 4)
	rig.w, rig.h = int(w), int(h)
	return true
}

rig_clear_assets :: proc(rig: ^Scene_Rig) {
	for i in 0 ..< rig.n_mesh do destroy_mesh(&rig.g.c, &rig.meshes[i])
	for i in 0 ..< rig.n_tex do destroy_image(&rig.g.c, &rig.texs[i].image)
	rig.n_mesh, rig.n_tex = 0, 0
}

rig_close :: proc(rig: ^Scene_Rig) {
	rig_clear_assets(rig)
	delete(rig.out)
	target_destroy(&rig.g.c, &rig.tgt)
	test_teardown(&rig.g, &rig.r)
}

rig_render :: proc(
	t: ^testing.T, rig: ^Scene_Rig, draws: []Draw,
	clear := [4]f32{0.06, 0.07, 0.09, 1}, vp := linalg.MATRIX4F32_IDENTITY, look := Look.Basic,
) -> bool {
	return test_render_to(t, &rig.g.c, &rig.r, &rig.tgt, draws, rig.out, clear, vp, look)
}

rig_plane :: proc(
	t: ^testing.T, rig: ^Scene_Rig, rect: [4]f32, origin := [3]f32{},
	rx := [3]f32{1, 0, 0}, uy := [3]f32{0, 1, 0}, n := [3]f32{0, 0, 1},
	reverse := false, color: [4]u8 = {255, 255, 255, 255}, uv := [2]f32{}, const_uv := false,
) -> (^Mesh, bool) {
	assert(rig.n_mesh < len(rig.meshes))
	m := &rig.meshes[rig.n_mesh]
	rig.n_mesh += 1
	corners := [4][2]f32{{rect[0], rect[2]}, {rect[1], rect[2]}, {rect[1], rect[3]}, {rect[0], rect[3]}}
	verts: [4]Vertex
	for p, i in corners {
		verts[i] = test_vertex(origin + rx * p.x + uy * p.y, color)
		sn := [3]i16{i16(clamp(n[0], -1, 1) * 32767), i16(clamp(n[1], -1, 1) * 32767), i16(clamp(n[2], -1, 1) * 32767)}
		verts[i].normal = {sn[0], sn[1], sn[2], 0}
		if const_uv do verts[i].uv = uv
	}
	indices := [6]u16{0, 2, 1, 0, 3, 2} if reverse else [6]u16{0, 1, 2, 0, 2, 3}
	return m, testing.expect_value(t, upload_mesh(&rig.g.c, m, verts[:], indices[:]), vk.Result.SUCCESS)
}

rig_quad :: proc(t: ^testing.T, rig: ^Scene_Rig, z: f32, color: [4]u8) -> (^Mesh, bool) {
	return rig_plane(t, rig, {-1, 1, -1, 1}, {0, 0, z}, color = color)
}

rig_tex :: proc(t: ^testing.T, rig: ^Scene_Rig, w, h: u32, pixels: []u8, flip_v := false) -> (^Texture, bool) {
	assert(rig.n_tex < len(rig.texs))
	tx := &rig.texs[rig.n_tex]
	rig.n_tex += 1
	tx.flip_v = flip_v
	res := create_image(&rig.g.c, &tx.image, .R8G8B8A8_UNORM, {w, h}, 1, {.SAMPLED, .TRANSFER_DST}, {.COLOR})
	if !testing.expect_value(t, res, vk.Result.SUCCESS) do return tx, false
	levels := [1]Level{{width = w, height = h, data = pixels}}
	return tx, testing.expect_value(t, upload_image(&rig.g.c, tx.image, levels[:]), vk.Result.SUCCESS)
}

rig_tex_solid :: proc(t: ^testing.T, rig: ^Scene_Rig, rgba: [4]u8) -> (^Texture, bool) {
	px := rgba
	return rig_tex(t, rig, 1, 1, px[:])
}

rig_tex_alphas :: proc(t: ^testing.T, rig: ^Scene_Rig, a: [4]u8) -> (^Texture, bool) {
	px := [16]u8{255, 0, 0, a[0], 255, 0, 0, a[1], 255, 0, 0, a[2], 255, 0, 0, a[3]}
	return rig_tex(t, rig, 2, 2, px[:])
}

rig_uv_quads :: proc(
	t: ^testing.T, rig: ^Scene_Rig, out: []Draw, tx: ^Texture, uvs: [4][2]f32,
	alpha: Alpha = .Opaque, incl := false,
) -> bool {
	rects := [4][4]f32{{-1, 0, -1, 0}, {0, 1, -1, 0}, {-1, 0, 0, 1}, {0, 1, 0, 1}}
	for i in 0 ..< 4 {
		m, ok := rig_plane(t, rig, rects[i], uv = uvs[i], const_uv = true)
		if !ok do return false
		out[i] = {
			mesh = m, texture = tx, clamp_uv = alpha == .Opaque && i & 1 == 1,
			alpha = alpha, alpha_cutoff = 0 if i < 2 else 1, alpha_inclusive = incl,
		}
	}
	return true
}

test_pixel :: proc(out: []u8, width, x, y: int) -> [4]u8 {
	i := (y * width + x) * 4
	return {out[i], out[i + 1], out[i + 2], out[i + 3]}
}

test_vertex :: proc(p: [3]f32, color: [4]u8) -> Vertex {
	return {position = p, normal = {0, 0, 32767, 0}, uv = {p.x * 0.5 + 0.5, p.y * 0.5 + 0.5}, color = color}
}

test_quad :: proc(z: f32, color: [4]u8) -> (verts: [4]Vertex, indices: [6]u16) {
	corners := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
	for p, i in corners do verts[i] = test_vertex({p.x, p.y, z}, color)
	indices = {0, 1, 2, 0, 2, 3}
	return
}

test_setup :: proc(t: ^testing.T, g: ^Test_GPU, r: ^Renderer) -> bool {
	if !test_open(t, g) do return false
	if !testing.expect_value(t, renderer_init(&g.c, r), vk.Result.SUCCESS) {
		test_close(g)
		return false
	}
	return true
}

test_teardown :: proc(g: ^Test_GPU, r: ^Renderer) {
	renderer_destroy(&g.c, r)
	test_close(g)
}

test_render_to :: proc(
	t: ^testing.T, c: ^Context, r: ^Renderer, tgt: ^Target, draws: []Draw, out: []u8,
	clear := [4]f32{0.06, 0.07, 0.09, 1}, vp := linalg.MATRIX4F32_IDENTITY, look := Look.Basic,
) -> bool {
	if !testing.expect_value(t, render(c, r, tgt, vp, draws, clear, look = look), vk.Result.SUCCESS) do return false
	return testing.expect_value(t, download_image(c, tgt.color, out), vk.Result.SUCCESS)
}

// Call counts shared by the descriptor/bind tests and limits_test.odin (guarded by test_calls_mu).
Test_Calls :: struct {
	reset, alloc, update, bind_vb, bind_ib, bind_sets, push_constants: int,
}

test_calls_mu: sync.Mutex
test_calls: Test_Calls
test_calls_real: vk.Device_VTable

tc_reset :: proc "system" (d: vk.Device, p: vk.DescriptorPool, f: vk.DescriptorPoolResetFlags) -> vk.Result {
	test_calls.reset += 1
	return test_calls_real.ResetDescriptorPool(d, p, f)
}
tc_alloc :: proc "system" (d: vk.Device, i: ^vk.DescriptorSetAllocateInfo, s: [^]vk.DescriptorSet) -> vk.Result {
	test_calls.alloc += 1
	return test_calls_real.AllocateDescriptorSets(d, i, s)
}
tc_update :: proc "system" (
	d: vk.Device, n: u32, w: [^]vk.WriteDescriptorSet, nc: u32, cp: [^]vk.CopyDescriptorSet,
) {
	test_calls.update += 1
	test_calls_real.UpdateDescriptorSets(d, n, w, nc, cp)
}
tc_bind_vb :: proc "system" (cmd: vk.CommandBuffer, f, n: u32, b: [^]vk.Buffer, o: [^]vk.DeviceSize) {
	test_calls.bind_vb += 1
	test_calls_real.CmdBindVertexBuffers(cmd, f, n, b, o)
}
tc_bind_ib :: proc "system" (cmd: vk.CommandBuffer, b: vk.Buffer, o: vk.DeviceSize, k: vk.IndexType) {
	test_calls.bind_ib += 1
	test_calls_real.CmdBindIndexBuffer(cmd, b, o, k)
}
tc_bind_sets :: proc "system" (
	cmd: vk.CommandBuffer, bp: vk.PipelineBindPoint, l: vk.PipelineLayout,
	f, n: u32, s: [^]vk.DescriptorSet, dn: u32, dyn: [^]u32,
) {
	test_calls.bind_sets += 1
	test_calls_real.CmdBindDescriptorSets(cmd, bp, l, f, n, s, dn, dyn)
}
tc_push :: proc "system" (
	cmd: vk.CommandBuffer, l: vk.PipelineLayout, st: vk.ShaderStageFlags, off, sz: u32, val: rawptr,
) {
	test_calls.push_constants += 1
	test_calls_real.CmdPushConstants(cmd, l, st, off, sz, val)
}

test_count_begin :: proc(g: ^Test_GPU, counted: ^vk.Device_VTable) -> ^vk.Device_VTable {
	orig := test_install_device_table(&g.c, counted)
	test_calls, test_calls_real = {}, orig^
	counted.ResetDescriptorPool, counted.AllocateDescriptorSets = tc_reset, tc_alloc
	counted.UpdateDescriptorSets = tc_update
	counted.CmdBindVertexBuffers, counted.CmdBindIndexBuffer = tc_bind_vb, tc_bind_ib
	counted.CmdBindDescriptorSets, counted.CmdPushConstants = tc_bind_sets, tc_push
	return orig
}

test_fault_calls: int
test_real_pass: vk.ProcCreateRenderPass
test_real_sampler: vk.ProcCreateSampler

test_fail_pass_2 :: proc "system" (
	d: vk.Device, info: ^vk.RenderPassCreateInfo, a: ^vk.AllocationCallbacks, out: [^]vk.RenderPass,
) -> vk.Result {
	test_fault_calls += 1
	return .ERROR_OUT_OF_HOST_MEMORY if test_fault_calls == 2 else test_real_pass(d, info, a, out)
}
test_fail_sampler_2 :: proc "system" (
	d: vk.Device, info: ^vk.SamplerCreateInfo, a: ^vk.AllocationCallbacks, s: ^vk.Sampler,
) -> vk.Result {
	test_fault_calls += 1
	return .ERROR_OUT_OF_HOST_MEMORY if test_fault_calls == 2 else test_real_sampler(d, info, a, s)
}
test_fail_pipelines :: proc "system" (
	_: vk.Device, _: vk.PipelineCache, _: u32, _: [^]vk.GraphicsPipelineCreateInfo,
	_: ^vk.AllocationCallbacks, _: [^]vk.Pipeline,
) -> vk.Result { return .ERROR_OUT_OF_HOST_MEMORY }
test_fail_fb :: proc "system" (
	_: vk.Device, _: ^vk.FramebufferCreateInfo, _: ^vk.AllocationCallbacks, _: ^vk.Framebuffer,
) -> vk.Result { return .ERROR_OUT_OF_HOST_MEMORY }
test_count_image :: proc "system" (
	_: vk.Device, _: ^vk.ImageCreateInfo, _: ^vk.AllocationCallbacks, _: ^vk.Image,
) -> vk.Result {
	test_fault_calls += 1
	return .ERROR_OUT_OF_HOST_MEMORY
}

Color_Check :: enum {None, Red, Green, Blue, Clear, Tri_Red}

Probe :: struct { x, y: int, check: Color_Check }

test_check_probe :: proc(t: ^testing.T, out: []u8, w: int, p: Probe, label: string) {
	px := test_pixel(out, w, p.x, p.y)
	ok := false
	switch p.check {
	case .None:    return
	case .Red:     ok = px.r > 0 && px.g == 0 && px.b == 0
	case .Green:   ok = px.g > 0 && px.r == 0 && px.b == 0
	case .Blue:    ok = px.b > 0 && px.r == 0 && px.g == 0
	case .Clear:   ok = px == test_default_clear
	case .Tri_Red: ok = px.r >= 150 && px.r <= 170 && px.g == 0 && px.b == 0
	}
	testing.expectf(t, ok, "%s at (%d,%d): got %v want %v", label, p.x, p.y, px, p.check)
}

test_pixel_view :: proc(x, y: int) -> [3]f32 {
	h := f32(3 * math.tan(f64(0.4)))
	world := [3]f32{((f32(x) + 0.5) / 32 - 1) * h, -((f32(y) + 0.5) / 32 - 1) * h, 0}
	return linalg.normalize([3]f32{0, 0, 3} - world)
}

// Golden model of mesh.frag's Portrait branch (optional Blinn-Phong lobe), linear output before sRGB encode.
test_portrait_linear :: proc(n, v, center, albedo: [3]f32, specular := [3]f32{}, shininess: f32 = 0) -> [3]f32 {
	up := linalg.normalize([3]f32{0, 1, 0} - center * center[1])
	right := linalg.normalize(linalg.cross(up, center))
	key := linalg.normalize(center + 0.6 * right + 0.5 * up)
	fill := linalg.normalize(center - 0.8 * right + 0.2 * up)
	ambient := 0.08 + 0.12 * (linalg.dot(n, up) * 0.5 + 0.5)
	total := ambient + 0.65 * max(linalg.dot(n, key), 0) + 0.15 * max(linalg.dot(n, fill), 0)
	grazing := 1 - max(linalg.dot(n, v), 0)
	lin := albedo * total + 0.25 * grazing * grazing * grazing
	if shininess <= 0 || linalg.dot(n, key) <= 0 || linalg.dot(n, v) <= 0 do return lin
	h := linalg.normalize(key + v)
	lobe := f32(math.pow(f64(max(linalg.dot(n, h), 0)), f64(shininess)))
	out: [3]f32
	for c in 0 ..< 3 do out[c] = lin[c] + max(1 - lin[c], 0) * (albedo[c] * min(specular[c], 1) * 0.5 * lobe)
	return out
}

test_expect_portrait :: proc(t: ^testing.T, px: [4]u8, lin: [3]f32, label: string) {
	enc := linalg.vector3_linear_to_srgb([3]f32{clamp(lin[0], 0, 1), clamp(lin[1], 0, 1), clamp(lin[2], 0, 1)})
	for ch in 0 ..< 3 {
		want := enc[ch] * 255
		if abs(f32(px[ch]) - want) > 3 {
			testing.expectf(t, false, "%s: ch %d got %v want %.1f (lin %.4f)", label, ch, px[ch], want, lin[ch])
		}
	}
}

@(test)
renderer_rejections_and_faults :: proc(t: ^testing.T) {
	if !live_enabled() do return
	testing.expect(t, size_of(Push) <= 128)
	testing.expect_value(t, offset_of(Push, specular), 100)
	testing.expect_value(t, offset_of(Push, shininess), 112)

	zero_c: Context
	r: Renderer
	for tc in ([]struct{c: ^Context, r: ^Renderer}{{&zero_c, &r}, {nil, &r}, {&zero_c, nil}}) {
		testing.expect_value(t, renderer_init(tc.c, tc.r), vk.Result.ERROR_INITIALIZATION_FAILED)
	}
	testing.expect(t, mem.check_zero_ptr(&r, size_of(Renderer)))

	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)
	orig, orig_max := g.c.h.api, g.c.max_target
	test_real_pass, test_real_sampler = orig.CreateRenderPass, orig.CreateSampler
	for i in 0 ..< 3 {
		fault := orig^
		test_fault_calls = 0
		if i == 0 do fault.CreateRenderPass = test_fail_pass_2
		else if i == 1 do fault.CreateSampler = test_fail_sampler_2
		else do fault.CreateGraphicsPipelines = test_fail_pipelines
		g.c.h.api = &fault
		fr: Renderer
		res := renderer_init(&g.c, &fr)
		g.c.h.api = orig
		testing.expect(t, res == .ERROR_OUT_OF_HOST_MEMORY && mem.check_zero_ptr(&fr, size_of(Renderer)))
		if i < 2 do testing.expect_value(t, test_fault_calls, 2)
		testing.expect_value(t, renderer_init(&g.c, &fr), vk.Result.SUCCESS)
		renderer_destroy(&g.c, &fr)
	}

	if !testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.SUCCESS) do return
	defer renderer_destroy(&g.c, &r)
	tgt, zero_t: Target
	defer target_destroy(&g.c, &tgt)
	fault := orig^
	fault.CreateFramebuffer = test_fail_fb
	g.c.h.api = &fault
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	testing.expect(t, tgt == Target{})
	test_fault_calls, g.c.max_target, fault.CreateImage = 0, {16, 16}, test_count_image
	for sz in ([2][2]u32{{17, 16}, {16, 17}}) {
		testing.expect_value(t, target_init(&g.c, &r, &tgt, sz[0], sz[1]), vk.Result.ERROR_INITIALIZATION_FAILED)
	}
	testing.expect(t, test_fault_calls == 0 && tgt == Target{})
	g.c.h.api, g.c.max_target = orig, orig_max
	ident := linalg.MATRIX4F32_IDENTITY
	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.ERROR_INITIALIZATION_FAILED)
	for sz in ([2][2]u32{{0, 16}, {16, MAX_EXTENT + 1}}) {
		testing.expect_value(t, target_init(&g.c, &r, &tgt, sz[0], sz[1]), vk.Result.ERROR_INITIALIZATION_FAILED)
	}
	testing.expect(t, tgt == Target{})
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS)
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.ERROR_INITIALIZATION_FAILED)
	too_many := make([]Draw, MAX_DRAWS + 1)
	defer delete(too_many)
	bad_calls := []struct{c: ^Context, r: ^Renderer, t: ^Target, d: []Draw}{
		{nil, &r, &tgt, nil}, {&g.c, nil, &tgt, nil}, {&g.c, &r, &zero_t, nil}, {&g.c, &r, &tgt, too_many},
	}
	for bc in bad_calls {
		testing.expect_value(t, render(bc.c, bc.r, bc.t, ident, bc.d), vk.Result.ERROR_INITIALIZATION_FAILED)
	}
	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad, empty: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return
	no_view: Texture
	bad_draws := []Draw{
		{}, {mesh = &empty}, {mesh = &quad, texture = &no_view},
		{mesh = &quad, shininess = -0.5}, {mesh = &quad, shininess = math.nan_f32()},
		{mesh = &quad, specular = {-0.01, 0, 0}},
	}
	for d in bad_draws {
		for look in ([2]Look{.Basic, .Portrait}) {
			err := render(&g.c, &r, &tgt, ident, []Draw{d}, look = look)
			testing.expect_value(t, err, vk.Result.ERROR_INITIALIZATION_FAILED)
		}
	}
}

@(test)
renderer_scene_cases :: proc(t: ^testing.T) {
	rig: Scene_Rig
	if !rig_open(t, &rig, 16, 16) do return
	defer rig_close(&rig)

	// Clear bytes matched across Basic and Portrait (default clear verified by .Clear probes below).
	ident, clear := linalg.MATRIX4F32_IDENTITY, [4]f32{0.23, 0.47, 0.81, 0.37}
	portrait_buf := make([]u8, 16 * 16 * 4)
	defer delete(portrait_buf)
	if !rig_render(t, &rig, nil, clear, look = .Basic) do return
	if !test_render_to(t, &rig.g.c, &rig.r, &rig.tgt, nil, portrait_buf, clear, look = .Portrait) do return
	for i in 0 ..< 16 * 16 do testing.expect_value(t, test_pixel(rig.out, 16, i % 16, i / 16), [4]u8{59, 120, 207, 94})
	testing.expect(t, slice.equal(rig.out, portrait_buf))

	Scene_Kind :: enum {
		Lit_Tri, Flip_Off, Flip_On, Close_NF, Close_FN, Frame_Tiny, Frame_Huge,
		Clamp_Draw, Alpha_Excl, Alpha_Incl, VAlpha_Test, VAlpha_Blend, Opaque_Occ,
	}
	table := []struct{name: string, kind: Scene_Kind, w, h: u32, probes: []Probe}{
		{"lit_tri", .Lit_Tri, 64, 64, {{32, 32, .Tri_Red}, {0, 0, .Clear}, {63, 63, .Clear}}},
		{"flip_off", .Flip_Off, 64, 64, {{32, 16, .Red}, {32, 48, .Blue}}},
		{"flip_on", .Flip_On, 64, 64, {{32, 16, .Blue}, {32, 48, .Red}}},
		{"close_nf", .Close_NF, 64, 64, {{32, 32, .Green}}},
		{"close_fn", .Close_FN, 64, 64, {{32, 32, .Green}}},
		{"frame_tiny", .Frame_Tiny, 64, 64, {{32, 32, .Green}, {0, 0, .Clear}, {63, 63, .Clear}}},
		{"frame_huge", .Frame_Huge, 64, 64, {{32, 32, .Green}, {0, 0, .Clear}, {63, 63, .Clear}}},
		{"clamp_draw", .Clamp_Draw, 64, 64, {{16, 16, .Blue}, {48, 16, .Green}, {16, 48, .Green}, {48, 48, .Blue}}},
		{"alpha_excl", .Alpha_Excl, 64, 64, {{16, 16, .Green}, {48, 16, .Red}, {16, 48, .Green}, {48, 48, .Green}}},
		{"alpha_incl", .Alpha_Incl, 64, 64, {{16, 16, .Red}, {48, 16, .Red}, {16, 48, .Green}, {48, 48, .Red}}},
		{"valpha_test", .VAlpha_Test, 16, 16, {{8, 8, .Red}}},
		{"valpha_blend", .VAlpha_Blend, 16, 16, {{8, 8, .Red}}},
		{"opaque_occ", .Opaque_Occ, 16, 16, {{8, 8, .Red}}},
	}
	red, green, white := [4]u8{255, 0, 0, 255}, [4]u8{0, 255, 0, 255}, [4]u8{255, 255, 255, 255}
	corner_px := [16]u8{255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255}
	cam_vp := view_projection(DEFAULT_CAMERA, 1)
	ok: bool
	for c in table {
		rig_clear_assets(&rig)
		if !rig_target(t, &rig, c.w, c.h) do return
		draws: [5]Draw
		n_draw, vp := 0, ident
		switch c.kind {
		case .Lit_Tri:
			m := &rig.meshes[0]
			rig.n_mesh = 1
			vs := [3]Vertex{
				test_vertex({-0.5, -0.5, 0.5}, red), test_vertex({0.5, -0.5, 0.5}, red), test_vertex({0, 0.5, 0.5}, red),
			}
			ok = testing.expect_value(t, upload_mesh(&rig.g.c, m, vs[:], {0, 1, 2}), vk.Result.SUCCESS)
			draws[0], n_draw = {mesh = m}, 1
		case .Flip_Off, .Flip_On:
			px: [4 * 4 * 4]u8
			for y in 0 ..< 4 do for x in 0 ..< 4 {
				i := (y * 4 + x) * 4
				px[i], px[i + 2], px[i + 3] = 255 if y < 2 else 0, 0 if y < 2 else 255, 255
			}
			tx: ^Texture
			m: ^Mesh
			tx, ok = rig_tex(t, &rig, 4, 4, px[:], c.kind == .Flip_On)
			if ok do m, ok = rig_quad(t, &rig, 0.5, white)
			draws[0], n_draw = {mesh = m, texture = tx}, 1
		case .Close_NF, .Close_FN:
			testing.expect_value(t, rig.r.depth_format, vk.Format.D32_SFLOAT)
			vp = cam_vp
			near, far: ^Mesh
			near, ok = rig_quad(t, &rig, 0, green)
			if ok do far, ok = rig_quad(t, &rig, -1e-3, red)
			nf := c.kind == .Close_NF
			draws[0], draws[1], n_draw = {mesh = near if nf else far}, {mesh = far if nf else near}, 2
		case .Frame_Tiny, .Frame_Huge:
			half := f32(1e-5) if c.kind == .Frame_Tiny else f32(1e11)
			m: ^Mesh
			m, ok = rig_plane(t, &rig, {-half, half, -half, half}, color = green)
			if ok do vp = view_projection(frame_bounds(m.bounds), 1)
			draws[0], n_draw = {mesh = m}, 1
		case .Clamp_Draw:
			tx: ^Texture
			tx, ok = rig_tex(t, &rig, 2, 2, corner_px[:])
			if ok do ok = rig_uv_quads(t, &rig, draws[:4], tx, {{1.25, -0.25}, {1.25, -0.25}, {-0.25, 1.25}, {-0.25, 1.25}})
			n_draw = 4
		case .Alpha_Excl, .Alpha_Incl:
			tx: ^Texture
			bg: ^Mesh
			tx, ok = rig_tex_alphas(t, &rig, {0, 1, 128, 255})
			if ok do bg, ok = rig_quad(t, &rig, 0.8, green)
			draws[0], n_draw = {mesh = bg}, 5
			auv := [4][2]f32{{0.25, 0.25}, {0.75, 0.25}, {0.25, 0.75}, {0.75, 0.75}}
			if ok do ok = rig_uv_quads(t, &rig, draws[1:5], tx, auv, .Test, c.kind == .Alpha_Incl)
		case .VAlpha_Test, .VAlpha_Blend:
			tx: ^Texture
			m: ^Mesh
			tx, ok = rig_tex_alphas(t, &rig, {255, 255, 255, 255})
			if ok do m, ok = rig_plane(t, &rig, {-1, 1, -1, 1}, color = {255, 0, 0, 0})
			mode := Alpha.Test if c.kind == .VAlpha_Test else Alpha.Blend
			draws[0], n_draw = {mesh = m, texture = tx, alpha = mode, alpha_cutoff = 0.5}, 1
		case .Opaque_Occ:
			tx: ^Texture
			rm, bm: ^Mesh
			tx, ok = rig_tex_solid(t, &rig, {0, 255, 0, 128})
			if ok do rm, ok = rig_quad(t, &rig, 0.2, red)
			if ok do bm, ok = rig_quad(t, &rig, 0.8, white)
			draws[0], draws[1], n_draw = {mesh = bm, texture = tx, alpha = .Blend}, {mesh = rm}, 2
		}
		if !ok || !rig_render(t, &rig, draws[:n_draw], vp = vp) do return
		for p in c.probes do test_check_probe(t, rig.out, int(c.w), p, c.name)
	}

	// Clamp sampler survives destroy and reinit.
	rig_clear_assets(&rig)
	tx, _ := rig_tex(t, &rig, 2, 2, corner_px[:])
	qm, _ := rig_plane(t, &rig, {-1, 1, -1, 1}, uv = {1.25, -0.25}, const_uv = true)
	renderer_destroy(&rig.g.c, &rig.r)
	testing.expect(t, mem.check_zero_ptr(&rig.r, size_of(Renderer)))
	if !testing.expect_value(t, renderer_init(&rig.g.c, &rig.r), vk.Result.SUCCESS) do return
	if !rig_target(t, &rig, 16, 16) || !rig_render(t, &rig, []Draw{{mesh = qm, texture = tx, clamp_uv = true}}) do return
	test_check_probe(t, rig.out, 16, {8, 8, .Green}, "clamp_reinit")

	// Blend order independence (perspective Basic).
	rig_clear_assets(&rig)
	rtx, _ := rig_tex_solid(t, &rig, {255, 0, 0, 128})
	gtx, _ := rig_tex_solid(t, &rig, {0, 255, 0, 128})
	nm, _ := rig_plane(t, &rig, {-2, 2, -2, 2}, {0, 0, 1})
	fm, _ := rig_plane(t, &rig, {-4, 4, -4, 4}, {0, 0, -1})
	nd, fd := Draw{mesh = nm, texture = rtx, alpha = .Blend}, Draw{mesh = fm, texture = gtx, alpha = .Blend}
	if !rig_render(t, &rig, []Draw{nd, fd}, vp = cam_vp) do return
	ab := slice.clone(rig.out)
	defer delete(ab)
	if !rig_render(t, &rig, []Draw{fd, nd}, vp = cam_vp) do return
	testing.expect(t, slice.equal(ab, rig.out))
	px := test_pixel(ab, 16, 8, 8)
	testing.expect_value(t, px.a, u8(255))
	testing.expect(t, px.r > px.g)
}

@(test)
renderer_portrait_and_specular :: proc(t: ^testing.T) {
	rig: Scene_Rig
	if !rig_open(t, &rig, 64, 64) do return
	defer rig_close(&rig)

	center := [3]f32{0, 0, 1}
	key := linalg.normalize([3]f32{0.6, 0.5, 1})
	graze := linalg.normalize(center * 0.1 - [3]f32{0.995, 0, 0})
	vp := view_projection(DEFAULT_CAMERA, 1)

	// Four-quadrant Portrait golden model: key, -key, grazing rim, reversed back face.
	qdefs := [4]struct{rect: [4]f32, n: [3]f32, rev: bool, px, py: int, eff: [3]f32}{
		{{-1, 0, 0, 1}, key, false, 16, 16, key}, {{-1, 0, -1, 0}, graze, false, 16, 48, graze},
		{{0, 1, 0, 1}, -key, false, 48, 16, -key}, {{0, 1, -1, 0}, center, true, 48, 48, -center},
	}
	qs: [4]Draw
	for q, i in qdefs {
		m, _ := rig_plane(t, &rig, q.rect, n = q.n, reverse = q.rev)
		qs[i] = {mesh = m}
	}
	if !rig_render(t, &rig, qs[:], vp = vp, look = .Portrait) do return
	for q in qdefs {
		lin := test_portrait_linear(q.eff, test_pixel_view(q.px, q.py), center, {1, 1, 1})
		test_expect_portrait(t, test_pixel(rig.out, 64, q.px, q.py), lin, "quad")
	}
	rig_clear_assets(&rig)
	gtex, _ := rig_tex_solid(t, &rig, {128, 128, 128, 255})
	km, _ := rig_plane(t, &rig, {-1, 1, -1, 1}, n = key)
	if !rig_render(t, &rig, []Draw{{mesh = km, texture = gtex}}, vp = vp, look = .Portrait) do return
	alb := linalg.vector3_srgb_to_linear([3]f32{128.0 / 255, 128.0 / 255, 128.0 / 255})
	test_expect_portrait(t, test_pixel(rig.out, 64, 32, 32), test_portrait_linear(key, center, center, alb), "srgb")

	v := test_pixel_view(32, 32)
	zm, _ := rig_plane(t, &rig, {-1, 1, -1, 1}, n = {})
	if !rig_render(t, &rig, []Draw{{mesh = zm}}, vp = vp, look = .Portrait) do return
	test_expect_portrait(t, test_pixel(rig.out, 64, 32, 32), test_portrait_linear(v, v, center, {1, 1, 1}), "zero_p")
	sd := Draw{mesh = zm, specular = {0.6, 0.6, 0.6}, shininess = 16}
	if !rig_render(t, &rig, []Draw{sd}, vp = vp, look = .Portrait) do return
	test_expect_portrait(t, test_pixel(rig.out, 64, 32, 32),
		test_portrait_linear(v, v, center, {1, 1, 1}, sd.specular, 16), "zero_spec")

	// Specular disabled when shininess=0, specular=0, or Look.Basic; active and tinted in Portrait.
	rig_clear_assets(&rig)
	h := linalg.normalize(key + v)
	sm, _ := rig_plane(t, &rig, {-1, 1, -1, 1}, n = h)
	if !rig_render(t, &rig, []Draw{{mesh = sm}}, vp = vp, look = .Portrait) do return
	base := slice.clone(rig.out)
	defer delete(base)
	for off_d in ([2]Draw{{mesh = sm, specular = {0.8, 0.5, 0.2}}, {mesh = sm, shininess = 64}}) {
		if !rig_render(t, &rig, []Draw{off_d}, vp = vp, look = .Portrait) do return
		testing.expect(t, slice.equal(base, rig.out))
	}
	spec_d := Draw{mesh = sm, specular = {0.8, 0.5, 0.2}, shininess = 32}
	if !rig_render(t, &rig, []Draw{spec_d}, vp = vp, look = .Portrait) do return
	test_expect_portrait(t, test_pixel(rig.out, 64, 32, 32),
		test_portrait_linear(h, v, center, {1, 1, 1}, spec_d.specular, 32), "spec_on")
	if !rig_render(t, &rig, []Draw{{mesh = sm}}, vp = vp, look = .Basic) do return
	copy(base, rig.out)
	if !rig_render(t, &rig, []Draw{spec_d}, vp = vp, look = .Basic) do return
	testing.expect(t, slice.equal(base, rig.out))

	// Two draws with distinct shininess and specular tint keep independent push constants.
	rig_clear_assets(&rig)
	v_l, v_r := test_pixel_view(16, 32), test_pixel_view(48, 32)
	n_l, h_r := linalg.normalize(key + v_l), linalg.normalize(key + v_r)
	left, _ := rig_plane(t, &rig, {-1, 0, -1, 1}, n = n_l)
	right, _ := rig_plane(t, &rig, {0, 1, -1, 1}, n = h_r)
	d_l := Draw{mesh = left, specular = {0.9, 0.1, 0.1}, shininess = 4}
	d_r := Draw{mesh = right, specular = {0.1, 0.1, 0.9}, shininess = 32}
	if !rig_render(t, &rig, []Draw{d_l, d_r}, vp = vp, look = .Portrait) do return
	pa, pb := test_pixel(rig.out, 64, 16, 32), test_pixel(rig.out, 64, 48, 32)
	test_expect_portrait(t, pa, test_portrait_linear(n_l, v_l, center, {1, 1, 1}, d_l.specular, 4), "shin4")
	test_expect_portrait(t, pb, test_portrait_linear(h_r, v_r, center, {1, 1, 1}, d_r.specular, 32), "shin32")
	testing.expect(t, pa.r > pb.r && pb.b > pa.b)
}

@(test)
renderer_desc_and_bind_counts :: proc(t: ^testing.T) {
	if !live_enabled() do return
	sync.mutex_lock(&test_calls_mu)
	defer sync.mutex_unlock(&test_calls_mu)
	rig: Scene_Rig
	if !rig_open(t, &rig, 16, 16) do return
	defer rig_close(&rig)

	qa, ok := rig_quad(t, &rig, 0.5, {255, 255, 255, 255})
	if !ok do return
	qb, ok2 := rig_quad(t, &rig, 0.25, {255, 255, 255, 255})
	if !ok2 do return
	texs: [3]Texture
	defer for &tx in texs do destroy_texture(&rig.g.c, &tx)
	for col, i in ([3][4]u8{{255, 0, 0, 255}, {0, 255, 0, 255}, {255, 255, 255, 255}}) {
		px := col
		if res, _ := upload_rgba(&rig.g.c, &texs[i], 1, 1, px[:]); !testing.expect_value(t, res, vk.Result.SUCCESS) do return
	}
	// Borrowed image handles with distinct ids beyond upload_rgba's ids: do not destroy.
	t_alias := Texture{image = texs[0].image, id = max(u64)}
	pool_texs := make([]Texture, MAX_DRAWS + 100)
	batch1, batch2 := make([]Draw, 200), make([]Draw, 100)
	defer delete(pool_texs)
	defer delete(batch1)
	defer delete(batch2)
	for &tx, i in pool_texs do tx = Texture{image = texs[2].image, id = texs[2].id + 1 + u64(i)}
	for &d, i in batch1 do d = {mesh = qa, texture = &pool_texs[i]}
	for &d, i in batch2 do d = {mesh = qa, texture = &pool_texs[200 + i]}

	counted: vk.Device_VTable
	orig := test_count_begin(&rig.g, &counted)
	defer rig.g.c.h.api = orig
	nz := math.copy_sign(f32(0), f32(-1))
	d_same := [3]Draw{{mesh = qa, texture = &texs[1]}, {mesh = qa, texture = &texs[1]}, {mesh = qa, texture = &texs[1]}}
	d_mix := [4]Draw{
		{mesh = qa, texture = &texs[1]}, {mesh = qa, texture = &texs[2]},
		{mesh = qb, texture = &texs[2]}, {mesh = qb, texture = &texs[2]},
	}
	d_ps := [3]Draw{{mesh = qa}, {mesh = qa}, {mesh = qa}}
	d_pv := [4]Draw{
		{mesh = qa, alpha_cutoff = 0}, {mesh = qa, alpha_cutoff = nz},
		{mesh = qa, alpha_cutoff = nz}, {mesh = qa, alpha = .Test, alpha_cutoff = nz},
	}
	// want: reset, alloc, update, bind_vb, bind_ib, bind_sets, push_constants, desc_used (-1 = unchecked).
	steps := []struct{name: string, draws: []Draw, want: [8]int, destroy_t1: bool, probe: Color_Check}{
		{"steady_1", []Draw{{mesh = qa, texture = &texs[0]}}, {-1, 1, 1, -1, -1, -1, -1, -1}, false, .None},
		{"steady_2", []Draw{{mesh = qa, texture = &texs[0]}}, {0, 0, 0, -1, -1, -1, -1, -1}, false, .Red},
		{"alias_id", []Draw{{mesh = qa, texture = &t_alias}}, {-1, 1, 1, -1, -1, -1, -1, -1}, true, .None},
		{"after_free", []Draw{{mesh = qa, texture = &texs[1]}}, {-1, 1, -1, -1, -1, -1, -1, -1}, false, .Green},
		{"bind_same", d_same[:], {-1, -1, -1, 1, 1, 1, -1, -1}, false, .None},
		{"bind_mixed", d_mix[:], {-1, -1, -1, 2, 2, 2, -1, -1}, false, .None},
		{"push_same", d_ps[:], {-1, -1, -1, -1, -1, -1, 1, -1}, false, .None},
		{"push_varied", d_pv[:], {-1, -1, -1, -1, -1, -1, 3, -1}, false, .None},
		{"pool_fill", batch1, {0, 200, -1, -1, -1, -1, -1, -1}, false, .None},
		{"pool_over", batch2, {1, 100, -1, -1, -1, -1, -1, 100}, false, .None},
		{"pool_cached", batch2, {0, 0, -1, -1, -1, -1, -1, -1}, false, .None},
	}
	labels := [8]string{"reset", "alloc", "update", "vb", "ib", "sets", "push", "used"}
	for s in steps {
		test_calls = {}
		if !rig_render(t, &rig, s.draws) do return
		got := [8]int{
			test_calls.reset, test_calls.alloc, test_calls.update, test_calls.bind_vb,
			test_calls.bind_ib, test_calls.bind_sets, test_calls.push_constants, rig.r.desc_used,
		}
		for i in 0 ..< 8 do if s.want[i] >= 0 {
			testing.expectf(t, got[i] == s.want[i], "%s %s: %d want %d", s.name, labels[i], got[i], s.want[i])
		}
		test_check_probe(t, rig.out, 16, {8, 8, s.probe}, s.name)
		if s.destroy_t1 do destroy_texture(&rig.g.c, &texs[0])
	}
}
