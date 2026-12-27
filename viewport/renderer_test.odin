package viewport

@(require) import "core:math"
@(require) import "core:math/linalg"
@(require) import "core:mem"
@(require) import "core:slice"
@(require) import "core:sync"
@(require) import "core:testing"
@(require) import vk "vendor:vulkan"

// Default render clear (0.06, 0.07, 0.09) at unorm8 rounding.
test_default_clear := [4]u8{15, 18, 23, 255}

test_pixel :: proc(out: []u8, width, x, y: int) -> [4]u8 {
	i := (y * width + x) * 4
	return {out[i], out[i + 1], out[i + 2], out[i + 3]}
}

test_vertex :: proc(p: [3]f32, color: [4]u8) -> Vertex {
	return {position = p, normal = {0, 0, 32767, 0}, uv = {p.x * 0.5 + 0.5, p.y * 0.5 + 0.5}, color = color}
}

// Two triangles covering the square [-1, 1]^2 at depth z. Clip coordinates under identity; world coordinates under a camera.
test_quad :: proc(z: f32, color: [4]u8) -> (verts: [4]Vertex, indices: [6]u16) {
	corners := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
	for p, i in corners {
		verts[i] = test_vertex({p.x, p.y, z}, color)
	}
	indices = {0, 1, 2, 0, 2, 3}
	return
}

// 4x4 RGBA: rows 0-1 pure red, rows 2-3 pure blue. Sampled at texel-interior points the colors are exact.
test_make_texture :: proc(c: ^Context, tex: ^Texture) -> vk.Result {
	pixels: [4 * 4 * 4]u8
	for y in 0 ..< 4 {
		for x in 0 ..< 4 {
			i := (y * 4 + x) * 4
			red := y < 2
			pixels[i] = red ? 255 : 0
			pixels[i + 2] = red ? 0 : 255
			pixels[i + 3] = 255
		}
	}
	create_image(c, &tex.image, .R8G8B8A8_UNORM, {4, 4}, 1, {.SAMPLED, .TRANSFER_DST}, {.COLOR}) or_return
	levels := [1]Level{{width = 4, height = 4, data = pixels[:]}}
	return upload_image(c, tex.image, levels[:])
}

// Renderer holds a map, so it has no ==. Zero means every byte is zero.
test_renderer_zero :: proc(r: ^Renderer) -> bool {
	return mem.check_zero_ptr(r, size_of(Renderer))
}

// Setup shared by the renderer tests. False = skipped (VIEWPORT_GPU is not 1) or setup failed.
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

// Renders with vp (identity by default) and reads the color target back into out.
test_render_to :: proc(
	t: ^testing.T,
	c: ^Context,
	r: ^Renderer,
	tgt: ^Target,
	draws: []Draw,
	out: []u8,
	clear := [4]f32{0.06, 0.07, 0.09, 1},
	vp := linalg.MATRIX4F32_IDENTITY,
) -> bool {
	if !testing.expect_value(t, render(c, r, tgt, vp, draws, clear), vk.Result.SUCCESS) do return false
	return testing.expect_value(t, download_image(c, tgt.color, out), vk.Result.SUCCESS)
}

test_fail_create_graphics_pipelines :: proc "system" (
	_: vk.Device,
	_: vk.PipelineCache,
	_: u32,
	_: [^]vk.GraphicsPipelineCreateInfo,
	_: ^vk.AllocationCallbacks,
	_: [^]vk.Pipeline,
) -> vk.Result {
	return .ERROR_OUT_OF_HOST_MEMORY
}

test_fail_create_framebuffer :: proc "system" (_: vk.Device, _: ^vk.FramebufferCreateInfo, _: ^vk.AllocationCallbacks, _: ^vk.Framebuffer) -> vk.Result {
	return .ERROR_OUT_OF_HOST_MEMORY
}

@(test)
renderer_rejections :: proc(t: ^testing.T) {
	if !live_enabled() do return
	zero_c: Context
	r: Renderer
	testing.expect_value(t, renderer_init(&zero_c, &r), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, renderer_init(nil, &r), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, renderer_init(&zero_c, nil), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, test_renderer_zero(&r))

	g: Test_GPU
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)
	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.ERROR_INITIALIZATION_FAILED) // already initialized

	zero_t: Target
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 0, 16), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, MAX_EXTENT + 1), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect(t, tgt == Target{})
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS)
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.ERROR_INITIALIZATION_FAILED)

	ident := linalg.MATRIX4F32_IDENTITY
	testing.expect_value(t, render(nil, &r, &tgt, ident, nil), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, render(&g.c, nil, &tgt, ident, nil), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, render(&g.c, &r, &zero_t, ident, nil), vk.Result.ERROR_INITIALIZATION_FAILED)

	too_many := make([]Draw, MAX_DRAWS + 1)
	defer delete(too_many)
	testing.expect_value(t, render(&g.c, &r, &tgt, ident, too_many), vk.Result.ERROR_INITIALIZATION_FAILED)

	no_mesh := [1]Draw{{}}
	testing.expect_value(t, render(&g.c, &r, &tgt, ident, no_mesh[:]), vk.Result.ERROR_INITIALIZATION_FAILED)

	empty: Mesh
	no_buffer := [1]Draw{{mesh = &empty}}
	testing.expect_value(t, render(&g.c, &r, &tgt, ident, no_buffer[:]), vk.Result.ERROR_INITIALIZATION_FAILED)

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS)
	no_view := Texture{}
	bad_texture := [1]Draw{{mesh = &quad, texture = &no_view}}
	testing.expect_value(t, render(&g.c, &r, &tgt, ident, bad_texture[:]), vk.Result.ERROR_INITIALIZATION_FAILED)
}

@(test)
renderer_init_fault_cleans_partial_state :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	// Pipeline creation is the last fallible step, so the pass, layouts, sampler, pool and white image must all be released.
	orig := g.c.h.api
	fault := orig^
	fault.CreateGraphicsPipelines = test_fail_create_graphics_pipelines
	g.c.h.api = &fault
	r: Renderer
	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	g.c.h.api = orig
	testing.expect(t, test_renderer_zero(&r))

	// The context is still usable after the failed init.
	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.SUCCESS)
	renderer_destroy(&g.c, &r)
}

@(test)
target_fault_cleans_partial_state :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	orig := g.c.h.api
	fault := orig^
	fault.CreateFramebuffer = test_fail_create_framebuffer
	g.c.h.api = &fault
	tgt: Target
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	g.c.h.api = orig
	testing.expect(t, tgt == Target{})
}

@(test)
clear_color_is_exact :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return

	out := make([]u8, 16 * 16 * 4)
	defer delete(out)
	if !test_render_to(t, &g.c, &r, &tgt, nil, out) do return
	bad := 0
	for y in 0 ..< 16 {
		for x in 0 ..< 16 {
			if test_pixel(out, 16, x, y) != test_default_clear do bad += 1
		}
	}
	testing.expect_value(t, bad, 0)

	if !test_render_to(t, &g.c, &r, &tgt, nil, out, {1, 0, 0, 1}) do return
	testing.expect(t, test_pixel(out, 16, 7, 9) == [4]u8{255, 0, 0, 255})
}

// clear is display-encoded sRGB in both looks: Portrait decodes RGB before clearing its sRGB view, alpha stays linear.
@(test)
clear_bytes_match_between_basic_and_portrait :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return

	ident := linalg.MATRIX4F32_IDENTITY
	clears := [3][4]f32{
		{0.06, 0.07, 0.09, 1}, // default
		{0.23, 0.47, 0.81, 0.37}, // custom colour, non-1 alpha
		{0.02, 0.61, 0.88, 0.53}, // low red exercises the linear piecewise branch
	}
	for clear in clears {
		basic := make([]u8, 16 * 16 * 4)
		portrait := make([]u8, 16 * 16 * 4)
		if !testing.expect_value(t, render(&g.c, &r, &tgt, ident, nil, clear, .Basic), vk.Result.SUCCESS) {
			delete(basic)
			delete(portrait)
			return
		}
		if !testing.expect_value(t, download_image(&g.c, tgt.color, basic), vk.Result.SUCCESS) {
			delete(basic)
			delete(portrait)
			return
		}
		if !testing.expect_value(t, render(&g.c, &r, &tgt, ident, nil, clear, .Portrait), vk.Result.SUCCESS) {
			delete(basic)
			delete(portrait)
			return
		}
		if !testing.expect_value(t, download_image(&g.c, tgt.color, portrait), vk.Result.SUCCESS) {
			delete(basic)
			delete(portrait)
			return
		}
		want := [4]u8{
			u8(math.floor(clear[0] * 255 + 0.5)),
			u8(math.floor(clear[1] * 255 + 0.5)),
			u8(math.floor(clear[2] * 255 + 0.5)),
			u8(math.floor(clear[3] * 255 + 0.5)),
		}
		for y in 0 ..< 16 {
			for x in 0 ..< 16 {
				testing.expectf(t, test_pixel(basic, 16, x, y) == want, "Basic clear %v at (%d,%d): got %v want %v", clear, x, y, test_pixel(basic, 16, x, y), want)
				testing.expectf(t, test_pixel(portrait, 16, x, y) == want, "Portrait clear %v at (%d,%d): got %v want %v", clear, x, y, test_pixel(portrait, 16, x, y), want)
			}
		}
		testing.expect(t, slice.equal(basic, portrait))
		delete(basic)
		delete(portrait)
	}
}

// Calls render without the clear argument, so the production default is what gets read back.
@(test)
default_clear_bytes_without_argument :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return

	if !testing.expect_value(t, render(&g.c, &r, &tgt, linalg.MATRIX4F32_IDENTITY, nil), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)
	if !testing.expect_value(t, download_image(&g.c, tgt.color, out), vk.Result.SUCCESS) do return
	want := [4]u8{15, 18, 23, 255} // 0.06, 0.07, 0.09 at unorm8 rounding
	bad := 0
	for y in 0 ..< 16 {
		for x in 0 ..< 16 {
			if test_pixel(out, 16, x, y) != want do bad += 1
		}
	}
	testing.expect_value(t, bad, 0)
}

// Triangle only in world +x,+y, seen through a 2:1 target. The sampled pixels pin which screen quadrant is lit:
// a flipped Y or a missing aspect factor on X moves the lit region away from pixel (36,11).
@(test)
asymmetric_geometry_lands_in_its_quadrant :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	red := [4]u8{255, 0, 0, 255}
	verts := [3]Vertex{test_vertex({0.2, 0.2, 0}, red), test_vertex({2.0, 0.2, 0}, red), test_vertex({0.2, 1.0, 0}, red)}
	indices := [3]u16{0, 1, 2}
	tri: Mesh
	defer destroy_mesh(&g.c, &tri)
	if !testing.expect_value(t, upload_mesh(&g.c, &tri, verts[:], indices[:]), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 32), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 32 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &tri}}
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out, vp = view_projection(DEFAULT_CAMERA, 2)) do return

	lit := test_pixel(out, 64, 36, 11)
	testing.expect(t, lit != test_default_clear && lit.r > 0) // upper-right: lit (clear also has r > 0, so compare to clear too)
	testing.expect(t, test_pixel(out, 64, 27, 11) == test_default_clear) // upper-left
	testing.expect(t, test_pixel(out, 64, 36, 21) == test_default_clear) // lower-right
	testing.expect(t, test_pixel(out, 64, 27, 21) == test_default_clear) // lower-left
}

@(test)
lit_triangle_and_white_default :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return

	red := [4]u8{255, 0, 0, 255}
	verts := [3]Vertex{test_vertex({-0.5, -0.5, 0.5}, red), test_vertex({0.5, -0.5, 0.5}, red), test_vertex({0, 0.5, 0.5}, red)}
	indices := [3]u16{0, 1, 2}
	tri: Mesh
	defer destroy_mesh(&g.c, &tri)
	if !testing.expect_value(t, upload_mesh(&g.c, &tri, verts[:], indices[:]), vk.Result.SUCCESS) do return

	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &tri}} // no texture: white
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return

	// Normal (0,0,1) against the fixed light: 0.25 + 0.75 * 0.505 = 0.629, so red 255 becomes about 160.
	center := test_pixel(out, 64, 32, 32)
	testing.expect(t, center.r >= 150 && center.r <= 170)
	testing.expect(t, center.g == 0 && center.b == 0)
	testing.expect(t, test_pixel(out, 64, 0, 0) == test_default_clear)
	testing.expect(t, test_pixel(out, 64, 63, 63) == test_default_clear)
}

@(test)
textured_draw_honors_flip_v :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_make_texture(&g.c, &tex), vk.Result.SUCCESS) do return

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return

	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &quad, texture = &tex}}

	// Top rows sample texture rows 0-1 (red), bottom rows sample rows 2-3 (blue).
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return
	top := test_pixel(out, 64, 32, 16)
	bottom := test_pixel(out, 64, 32, 48)
	testing.expect(t, top.r > 0 && top.g == 0 && top.b == 0)
	testing.expect(t, bottom.r == 0 && bottom.g == 0 && bottom.b > 0)

	// flip_v swaps the halves.
	tex.flip_v = true
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return
	top = test_pixel(out, 64, 32, 16)
	bottom = test_pixel(out, 64, 32, 48)
	testing.expect(t, top.r == 0 && top.g == 0 && top.b > 0)
	testing.expect(t, bottom.r > 0 && bottom.g == 0 && bottom.b == 0)
}

@(test)
near_quad_wins_in_either_order :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	near_verts, near_indices := test_quad(0.2, {0, 255, 0, 255})
	far_verts, far_indices := test_quad(0.8, {255, 0, 0, 255})
	near, far: Mesh
	defer destroy_mesh(&g.c, &near)
	defer destroy_mesh(&g.c, &far)
	if !testing.expect_value(t, upload_mesh(&g.c, &near, near_verts[:], near_indices[:]), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, upload_mesh(&g.c, &far, far_verts[:], far_indices[:]), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)

	far_first := [2]Draw{{mesh = &far}, {mesh = &near}}
	near_first := [2]Draw{{mesh = &near}, {mesh = &far}}
	for order in ([2][]Draw{far_first[:], near_first[:]}) {
		if !test_render_to(t, &g.c, &r, &tgt, order, out) do return
		center := test_pixel(out, 64, 32, 32)
		testing.expect(t, center.g > 0 && center.r == 0 && center.b == 0)
	}
}

// Two coplanar-ish quads 1e-3 apart in depth, seen through view_projection of DEFAULT_CAMERA (distance 3).
// Near/far are 0.03 and 300, so that gap is ~0.2 of a D16 step and ~50 D32 steps: D16 can merge the two depths,
// and with the near quad drawn first LESS_OR_EQUAL then lets the far quad overwrite it.
@(test)
close_surfaces_resolve_through_camera :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)
	testing.expect_value(t, r.depth_format, vk.Format.D32_SFLOAT)

	vp := view_projection(DEFAULT_CAMERA, 1)
	near_verts, near_indices := test_quad(0, {0, 255, 0, 255})
	far_verts, far_indices := test_quad(-1e-3, {255, 0, 0, 255})
	near, far: Mesh
	defer destroy_mesh(&g.c, &near)
	defer destroy_mesh(&g.c, &far)
	if !testing.expect_value(t, upload_mesh(&g.c, &near, near_verts[:], near_indices[:]), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, upload_mesh(&g.c, &far, far_verts[:], far_indices[:]), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)

	near_first := [2]Draw{{mesh = &near}, {mesh = &far}}
	far_first := [2]Draw{{mesh = &far}, {mesh = &near}}
	for order in ([2][]Draw{near_first[:], far_first[:]}) {
		if !test_render_to(t, &g.c, &r, &tgt, order, out, vp = vp) do return
		center := test_pixel(out, 64, 32, 32)
		testing.expect(t, center.g > 0 && center.r == 0 && center.b == 0)
	}
}

// Frames a quad of the given half-extent with frame_bounds and checks it lands in the middle of the target.
test_frame_scale :: proc(t: ^testing.T, g: ^Test_GPU, r: ^Renderer, tgt: ^Target, half: f32) -> bool {
	verts, indices := test_quad(0, {0, 255, 0, 255})
	for &v in verts {
		v.position *= half
	}
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return false

	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &quad}}
	camera := frame_bounds(quad.bounds)
	if !test_render_to(t, &g.c, r, tgt, draws[:], out, vp = view_projection(camera, 1)) do return false

	// The bounding sphere fills the vertical fov, so the quad covers about 0.65 of NDC each way: center lit, corners clear.
	center := test_pixel(out, 64, 32, 32)
	testing.expect(t, center.g > 0 && center.r == 0 && center.b == 0)
	testing.expect(t, test_pixel(out, 64, 0, 0) == test_default_clear)
	testing.expect(t, test_pixel(out, 64, 63, 63) == test_default_clear)
	return true
}

// Real caller path: frame_bounds on the mesh bounds, then view_projection, then render, at unit, tiny and huge scale.
@(test)
frame_bounds_centers_mesh :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return

	for half in ([3]f32{1, 1e-5, 1e11}) {
		if !test_frame_scale(t, &g, &r, &tgt, half) do return
	}
}

test_count_create_image_calls: int

// Counts and refuses; the real device is never asked for an image.
test_count_create_image :: proc "system" (_: vk.Device, _: ^vk.ImageCreateInfo, _: ^vk.AllocationCallbacks, _: ^vk.Image) -> vk.Result {
	test_count_create_image_calls += 1
	return .ERROR_OUT_OF_HOST_MEMORY
}

// Lowered max_target on a real context: oversize targets are refused before any CreateImage, and the boundary still works.
@(test)
target_rejects_beyond_max_target_before_allocation :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	g.c.max_target = {16, 16}
	orig := g.c.h.api
	fault := orig^
	fault.CreateImage = test_count_create_image
	g.c.h.api = &fault
	test_count_create_image_calls = 0
	tgt: Target
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 17, 16), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 17), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.ERROR_INITIALIZATION_FAILED)
	g.c.h.api = orig
	testing.expect_value(t, test_count_create_image_calls, 0)
	testing.expect(t, tgt == Target{})

	testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS)
	target_destroy(&g.c, &tgt)
}

@(test)
second_target_after_resize :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return
	draws := [1]Draw{{mesh = &quad}}

	small: Target
	if !testing.expect_value(t, target_init(&g.c, &r, &small, 16, 16), vk.Result.SUCCESS) do return
	out_small := make([]u8, 16 * 16 * 4)
	defer delete(out_small)
	ok := test_render_to(t, &g.c, &r, &small, draws[:], out_small)
	target_destroy(&g.c, &small)
	if !ok do return

	large: Target
	defer target_destroy(&g.c, &large)
	if !testing.expect_value(t, target_init(&g.c, &r, &large, 40, 24), vk.Result.SUCCESS) do return
	testing.expect(t, large.color.extent == vk.Extent2D{40, 24})
	out := make([]u8, 40 * 24 * 4)
	defer delete(out)
	if !test_render_to(t, &g.c, &r, &large, draws[:], out) do return
	testing.expect(t, test_pixel(out, 40, 0, 0) != test_default_clear)
	testing.expect(t, test_pixel(out, 40, 39, 23) != test_default_clear)
	testing.expect(t, test_pixel(out, 40, 20, 12).g > 0)
}

// 2x2 texels: red, green on the top row; blue, white on the bottom row. Texel centers sit at uv 0.25 and 0.75.
test_corner_texture :: proc(c: ^Context, tex: ^Texture) -> vk.Result {
	pixels := [2 * 2 * 4]u8{255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255}
	create_image(c, &tex.image, .R8G8B8A8_UNORM, {2, 2}, 1, {.SAMPLED, .TRANSFER_DST}, {.COLOR}) or_return
	levels := [1]Level{{width = 2, height = 2, data = pixels[:]}}
	return upload_image(c, tex.image, levels[:])
}

// One quad over the NDC rectangle [x0,x1]x[y0,y1] with a constant uv, so every pixel of it samples the same point.
test_uv_probe :: proc(c: ^Context, m: ^Mesh, x0, x1, y0, y1: f32, uv: [2]f32) -> vk.Result {
	corners := [4][2]f32{{x0, y0}, {x1, y0}, {x1, y1}, {x0, y1}}
	verts: [4]Vertex
	for p, i in corners {
		verts[i] = test_vertex({p.x, p.y, 0}, {255, 255, 255, 255})
		verts[i].uv = uv
	}
	indices := [6]u16{0, 1, 2, 0, 2, 3}
	return upload_mesh(c, m, verts[:], indices[:])
}

// Lit colors keep their channel pattern, so tests check which channels are nonzero rather than exact values.
test_is_red :: proc(p: [4]u8) -> bool {return p.r > 0 && p.g == 0 && p.b == 0}
test_is_green :: proc(p: [4]u8) -> bool {return p.g > 0 && p.r == 0 && p.b == 0}
test_is_blue :: proc(p: [4]u8) -> bool {return p.b > 0 && p.r == 0 && p.g == 0}
test_is_gray :: proc(p: [4]u8) -> bool {return p.r > 0 && p.r == p.g && p.g == p.b}

// The same texture and uv in two draws: TL and TR differ only in clamp_uv, and so do BL and BR.
// uv (1.25, -0.25) is outside [0,1] on both axes. REPEAT gives blue, CLAMP_TO_EDGE gives green.
// uv (-0.25, 1.25) gives green under REPEAT and blue under CLAMP_TO_EDGE.
@(test)
clamp_uv_selects_addressing_per_draw :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_corner_texture(&g.c, &tex), vk.Result.SUCCESS) do return

	tl, tr, bl, br: Mesh
	defer destroy_mesh(&g.c, &tl)
	defer destroy_mesh(&g.c, &tr)
	defer destroy_mesh(&g.c, &bl)
	defer destroy_mesh(&g.c, &br)
	if !testing.expect_value(t, test_uv_probe(&g.c, &tl, -1, 0, -1, 0, {1.25, -0.25}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uv_probe(&g.c, &tr, 0, 1, -1, 0, {1.25, -0.25}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uv_probe(&g.c, &bl, -1, 0, 0, 1, {-0.25, 1.25}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uv_probe(&g.c, &br, 0, 1, 0, 1, {-0.25, 1.25}), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	draws := [4]Draw{{mesh = &tl, texture = &tex}, {mesh = &tr, texture = &tex, clamp_uv = true}, {mesh = &bl, texture = &tex}, {mesh = &br, texture = &tex, clamp_uv = true}}
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return

	testing.expect(t, test_is_blue(test_pixel(out, 64, 16, 16))) // TL repeat
	testing.expect(t, test_is_green(test_pixel(out, 64, 48, 16))) // TR clamp
	testing.expect(t, test_is_green(test_pixel(out, 64, 16, 48))) // BL repeat
	testing.expect(t, test_is_blue(test_pixel(out, 64, 48, 48))) // BR clamp
}

// A nil texture samples the white fallback whatever the flag says.
@(test)
clamp_uv_nil_texture_is_white :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	full: Mesh
	defer destroy_mesh(&g.c, &full)
	if !testing.expect_value(t, test_uv_probe(&g.c, &full, -1, 1, -1, 1, {1.25, 1.25}), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &full, clamp_uv = true}}
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return
	testing.expect(t, test_is_gray(test_pixel(out, 64, 32, 32)))
}

// Destroy releases both samplers and zeroes the renderer; a fresh init renders the same clamp result.
@(test)
clamp_sampler_survives_destroy_and_reinit :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_close(&g)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_corner_texture(&g.c, &tex), vk.Result.SUCCESS) do return
	full: Mesh
	defer destroy_mesh(&g.c, &full)
	if !testing.expect_value(t, test_uv_probe(&g.c, &full, -1, 1, -1, 1, {1.25, -0.25}), vk.Result.SUCCESS) do return
	draws := [1]Draw{{mesh = &full, texture = &tex, clamp_uv = true}}

	renderer_destroy(&g.c, &r)
	testing.expect(t, test_renderer_zero(&r))
	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.SUCCESS)
	defer renderer_destroy(&g.c, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return
	testing.expect(t, test_is_green(test_pixel(out, 16, 8, 8)))
}

test_sampler_calls: int
test_real_create_sampler: vk.ProcCreateSampler

// Lets the first CreateSampler through and refuses the second (the clamp sampler).
test_fail_second_sampler :: proc "system" (d: vk.Device, info: ^vk.SamplerCreateInfo, alloc: ^vk.AllocationCallbacks, s: ^vk.Sampler) -> vk.Result {
	test_sampler_calls += 1
	if test_sampler_calls == 2 do return .ERROR_OUT_OF_HOST_MEMORY
	return test_real_create_sampler(d, info, alloc, s)
}

// Failure while creating the clamp sampler must release the repeat sampler and everything before it.
@(test)
clamp_sampler_failure_cleans_partial_state :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	orig := g.c.h.api
	fault := orig^
	test_real_create_sampler = orig.CreateSampler
	fault.CreateSampler = test_fail_second_sampler
	g.c.h.api = &fault
	test_sampler_calls = 0
	r: Renderer
	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	g.c.h.api = orig
	testing.expect(t, test_renderer_zero(&r))
	testing.expect_value(t, test_sampler_calls, 2)

	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.SUCCESS)
	renderer_destroy(&g.c, &r)
}

// Uniform 2x2 texture of one rgba value.
test_uniform_texture :: proc(c: ^Context, tex: ^Texture, rgba: [4]u8) -> vk.Result {
	pixels: [2 * 2 * 4]u8
	for i in 0 ..< 4 {
		pixels[i * 4 + 0], pixels[i * 4 + 1], pixels[i * 4 + 2], pixels[i * 4 + 3] = rgba[0], rgba[1], rgba[2], rgba[3]
	}
	create_image(c, &tex.image, .R8G8B8A8_UNORM, {2, 2}, 1, {.SAMPLED, .TRANSFER_DST}, {.COLOR}) or_return
	levels := [1]Level{{width = 2, height = 2, data = pixels[:]}}
	return upload_image(c, tex.image, levels[:])
}

// Red texels with the given alphas, row-major: top-left, top-right, bottom-left, bottom-right.
test_alpha_texture :: proc(c: ^Context, tex: ^Texture, alphas: [4]u8) -> vk.Result {
	pixels: [2 * 2 * 4]u8
	for i in 0 ..< 4 {
		pixels[i * 4 + 0] = 255
		pixels[i * 4 + 3] = alphas[i]
	}
	create_image(c, &tex.image, .R8G8B8A8_UNORM, {2, 2}, 1, {.SAMPLED, .TRANSFER_DST}, {.COLOR}) or_return
	levels := [1]Level{{width = 2, height = 2, data = pixels[:]}}
	return upload_image(c, tex.image, levels[:])
}

// Quad over the rectangle [x0,x1]x[y0,y1] of the plane origin + R*a + U*b, with a constant per-vertex normal.
// reverse flips the winding, which makes the quad back-facing.
test_plane_mesh :: proc(
	c: ^Context,
	m: ^Mesh,
	x0, x1, y0, y1: f32,
	origin, rx, uy, n: [3]f32,
	reverse := false,
	color: [4]u8 = {255, 255, 255, 255},
) -> vk.Result {
	corners := [4][2]f32{{x0, y0}, {x1, y0}, {x1, y1}, {x0, y1}}
	verts: [4]Vertex
	for p, i in corners {
		pos := origin + rx * p.x + uy * p.y
		verts[i] = test_vertex(pos, color)
		verts[i].normal = {i16(clamp(n[0], -1, 1) * 32767), i16(clamp(n[1], -1, 1) * 32767), i16(clamp(n[2], -1, 1) * 32767), 0}
	}
	indices := [6]u16{0, 1, 2, 0, 2, 3}
	if reverse do indices = {0, 2, 1, 0, 3, 2}
	return upload_mesh(c, m, verts[:], indices[:])
}

test_render_look :: proc(
	t: ^testing.T,
	c: ^Context,
	r: ^Renderer,
	tgt: ^Target,
	draws: []Draw,
	out: []u8,
	vp: matrix[4, 4]f32,
	look: Look,
) -> bool {
	if !testing.expect_value(t, render(c, r, tgt, vp, draws, look = look), vk.Result.SUCCESS) do return false
	return testing.expect_value(t, download_image(c, tgt.color, out), vk.Result.SUCCESS)
}

test_srgb_encode :: proc(x: f32) -> f32 {
	if x <= 0.0031308 do return 12.92 * x
	return 1.055 * math.pow(x, 1.0 / 2.4) - 0.055
}

test_srgb_decode :: proc(x: f32) -> f32 {
	if x <= 0.04045 do return x / 12.92
	return math.pow((x + 0.055) / 1.055, 2.4)
}

// Golden model of mesh.vert and mesh.frag's Portrait branch, linear output before the single sRGB encode.
// n is the effective (already flipped for back faces) normal, v the direction toward the viewer at the pixel,
// center the direction toward the viewer at the view centre: the key, fill and up come from it, once per view.
test_portrait_model :: proc(n, v, center: [3]f32, albedo: [3]f32) -> [3]f32 {
	up := linalg.normalize([3]f32{0, 1, 0} - center * center[1])
	right := linalg.normalize(linalg.cross(up, center))
	key := linalg.normalize(center + 0.6 * right + 0.5 * up)
	fill := linalg.normalize(center - 0.8 * right + 0.2 * up)
	sky := linalg.dot(n, up) * 0.5 + 0.5
	ambient := 0.08 + (0.20 - 0.08) * sky
	total := ambient + 0.65 * max(linalg.dot(n, key), 0) + 0.15 * max(linalg.dot(n, fill), 0)
	grazing := 1 - max(linalg.dot(n, v), 0)
	rim := 0.25 * grazing * grazing * grazing
	return albedo * total + rim
}

// Checks a pixel against the model: each channel within 3/255 of the single-encoded model value.
test_expect_portrait :: proc(t: ^testing.T, px: [4]u8, lin: [3]f32, label: string) {
	for ch in 0 ..< 3 {
		want := test_srgb_encode(clamp(lin[ch], 0, 1)) * 255
		got := f32(px[ch])
		if abs(got - want) > 3 {
			testing.expectf(t, false, "%s: channel %d got %v want %.1f (linear %.4f)", label, ch, px[ch], want, lin[ch])
		}
	}
}

// View direction toward the eye for a pixel of the default camera (eye at (0,0,3), aspect 1), on the plane z = 0.
test_pixel_view :: proc(x, y: int) -> [3]f32 {
	h := f32(3 * math.tan(f64(0.4)))
	ndc_x := (f32(x) + 0.5) / 32 - 1
	ndc_y := (f32(y) + 0.5) / 32 - 1
	world := [3]f32{ndc_x * h, -ndc_y * h, 0}
	return linalg.normalize([3]f32{0, 0, 3} - world)
}

// Blend layers: order-independent because blend draws are sorted by view depth, and the nearer layer ends on top.
@(test)
blend_layers_are_order_independent :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	red_tex, green_tex: Texture
	defer destroy_image(&g.c, &red_tex.image)
	defer destroy_image(&g.c, &green_tex.image)
	if !testing.expect_value(t, test_uniform_texture(&g.c, &red_tex, {255, 0, 0, 128}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uniform_texture(&g.c, &green_tex, {0, 255, 0, 128}), vk.Result.SUCCESS) do return
	// Camera-facing quads at world depths 2 (near) and 4 (far) from the eye: the depth sort decides the order.
	cam_vp := view_projection(DEFAULT_CAMERA, 1)
	rx := [3]f32{1, 0, 0}
	uy := [3]f32{0, 1, 0}
	n_z := [3]f32{0, 0, 1}
	near, far: Mesh
	defer destroy_mesh(&g.c, &near)
	defer destroy_mesh(&g.c, &far)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &near, -2, 2, -2, 2, {0, 0, 1}, rx, uy, n_z), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_plane_mesh(&g.c, &far, -4, 4, -4, 4, {0, 0, -1}, rx, uy, n_z), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	near_d := Draw{mesh = &near, texture = &red_tex, alpha = .Blend}
	far_d := Draw{mesh = &far, texture = &green_tex, alpha = .Blend}
	ab := [2]Draw{near_d, far_d}
	ba := [2]Draw{far_d, near_d}
	for look in ([2]Look{.Basic, .Portrait}) {
		out_ab := make([]u8, 16 * 16 * 4)
		out_ba := make([]u8, 16 * 16 * 4)
		defer delete(out_ab)
		defer delete(out_ba)
		if !test_render_look(t, &g.c, &r, &tgt, ab[:], out_ab, cam_vp, look) do return
		if !test_render_look(t, &g.c, &r, &tgt, ba[:], out_ba, cam_vp, look) do return
		testing.expect(t, slice.equal(out_ab, out_ba))
		px := test_pixel(out_ab, 16, 8, 8)
		testing.expect(t, px.a == 255)
		testing.expect(t, px.r > px.g) // near red is drawn last, over far green
	}
}

// Test: cutoff compared literally, inclusive and exclusive, on the raw texture alpha.
// Texels are alpha 0, 1, 128, 255 (top-left to bottom-right). Background green lies behind the probes.
@(test)
alpha_test_cutoff_and_inclusive :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_alpha_texture(&g.c, &tex, {0, 1, 128, 255}), vk.Result.SUCCESS) do return
	bg_v, bg_i := test_quad(0.8, {0, 255, 0, 255})
	bg: Mesh
	defer destroy_mesh(&g.c, &bg)
	if !testing.expect_value(t, upload_mesh(&g.c, &bg, bg_v[:], bg_i[:]), vk.Result.SUCCESS) do return
	tl, tr, bl, br: Mesh
	defer destroy_mesh(&g.c, &tl)
	defer destroy_mesh(&g.c, &tr)
	defer destroy_mesh(&g.c, &bl)
	defer destroy_mesh(&g.c, &br)
	if !testing.expect_value(t, test_uv_probe(&g.c, &tl, -1, 0, -1, 0, {0.25, 0.25}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uv_probe(&g.c, &tr, 0, 1, -1, 0, {0.75, 0.25}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uv_probe(&g.c, &bl, -1, 0, 0, 1, {0.25, 0.75}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uv_probe(&g.c, &br, 0, 1, 0, 1, {0.75, 0.75}), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)

	// Exclusive (keep alpha > cutoff): alpha 0 with cutoff 0 is discarded, alpha 1/255 is kept, 128 and 255 are
	// discarded at cutoff 1.0 (255/255 is not above 1.0).
	excl := [5]Draw {
		{mesh = &bg},
		{mesh = &tl, texture = &tex, alpha = .Test, alpha_cutoff = 0},
		{mesh = &tr, texture = &tex, alpha = .Test, alpha_cutoff = 0},
		{mesh = &bl, texture = &tex, alpha = .Test, alpha_cutoff = 1},
		{mesh = &br, texture = &tex, alpha = .Test, alpha_cutoff = 1},
	}
	if !test_render_look(t, &g.c, &r, &tgt, excl[:], out, linalg.MATRIX4F32_IDENTITY, .Basic) do return
	testing.expect(t, test_is_green(test_pixel(out, 64, 16, 16)))
	testing.expect(t, test_is_red(test_pixel(out, 64, 48, 16)))
	testing.expect(t, test_is_green(test_pixel(out, 64, 16, 48)))
	testing.expect(t, test_is_green(test_pixel(out, 64, 48, 48)))

	// Inclusive (keep alpha >= cutoff): alpha 0 at cutoff 0 is kept, and 255 at cutoff 1.0 is kept.
	incl := [5]Draw {
		{mesh = &bg},
		{mesh = &tl, texture = &tex, alpha = .Test, alpha_cutoff = 0, alpha_inclusive = true},
		{mesh = &tr, texture = &tex, alpha = .Test, alpha_cutoff = 0, alpha_inclusive = true},
		{mesh = &bl, texture = &tex, alpha = .Test, alpha_cutoff = 1, alpha_inclusive = true},
		{mesh = &br, texture = &tex, alpha = .Test, alpha_cutoff = 1, alpha_inclusive = true},
	}
	if !test_render_look(t, &g.c, &r, &tgt, incl[:], out, linalg.MATRIX4F32_IDENTITY, .Basic) do return
	testing.expect(t, test_is_red(test_pixel(out, 64, 16, 16)))
	testing.expect(t, test_is_red(test_pixel(out, 64, 48, 16)))
	testing.expect(t, test_is_green(test_pixel(out, 64, 16, 48)))
	testing.expect(t, test_is_red(test_pixel(out, 64, 48, 48)))
}

// Vertex alpha is not coverage: a probe with vertex alpha 0 and texture alpha 255 still draws, in Test and Blend.
@(test)
vertex_alpha_does_not_erase_mesh :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_alpha_texture(&g.c, &tex, {255, 255, 255, 255}), vk.Result.SUCCESS) do return
	m: Mesh
	defer destroy_mesh(&g.c, &m)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -1, 1, -1, 1, {0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, false, {255, 0, 0, 0}), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)
	for mode in ([2]Alpha{.Test, .Blend}) {
		draws := [1]Draw{{mesh = &m, texture = &tex, alpha = mode, alpha_cutoff = 0.5}}
		if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, linalg.MATRIX4F32_IDENTITY, .Basic) do return
		testing.expect(t, test_is_red(test_pixel(out, 16, 8, 8)))
	}
}

// Blend with a zero-alpha texel leaves the background exactly as it was: no darkening, no occlusion.
@(test)
blend_zero_alpha_changes_nothing :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_alpha_texture(&g.c, &tex, {0, 0, 0, 0}), vk.Result.SUCCESS) do return
	bg_v, bg_i := test_quad(0.8, {0, 255, 0, 255})
	bg: Mesh
	defer destroy_mesh(&g.c, &bg)
	if !testing.expect_value(t, upload_mesh(&g.c, &bg, bg_v[:], bg_i[:]), vk.Result.SUCCESS) do return
	probe: Mesh
	defer destroy_mesh(&g.c, &probe)
	if !testing.expect_value(t, test_uv_probe(&g.c, &probe, -1, 1, -1, 1, {0.25, 0.25}), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	base := make([]u8, 16 * 16 * 4)
	with_blend := make([]u8, 16 * 16 * 4)
	defer delete(base)
	defer delete(with_blend)
	bg_only := [1]Draw{{mesh = &bg}}
	if !test_render_look(t, &g.c, &r, &tgt, bg_only[:], base, linalg.MATRIX4F32_IDENTITY, .Basic) do return
	blend := [2]Draw{{mesh = &bg}, {mesh = &probe, texture = &tex, alpha = .Blend, alpha_cutoff = 0}}
	if !test_render_look(t, &g.c, &r, &tgt, blend[:], with_blend, linalg.MATRIX4F32_IDENTITY, .Basic) do return
	testing.expect(t, slice.equal(base, with_blend))
}

// Opaque draws occlude blend draws behind them, whatever the submission order.
@(test)
opaque_occludes_blend_behind :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_uniform_texture(&g.c, &tex, {0, 255, 0, 128}), vk.Result.SUCCESS) do return
	red_v, red_i := test_quad(0.2, {255, 0, 0, 255})
	blend_v, blend_i := test_quad(0.8, {255, 255, 255, 255})
	red, blend: Mesh
	defer destroy_mesh(&g.c, &red)
	defer destroy_mesh(&g.c, &blend)
	if !testing.expect_value(t, upload_mesh(&g.c, &red, red_v[:], red_i[:]), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, upload_mesh(&g.c, &blend, blend_v[:], blend_i[:]), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)
	draws := [2]Draw{{mesh = &blend, texture = &tex, alpha = .Blend}, {mesh = &red}}
	if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, linalg.MATRIX4F32_IDENTITY, .Basic) do return
	px := test_pixel(out, 16, 8, 8)
	testing.expect(t, test_is_red(px))
}

// Portrait against the golden model, on four quads in four screen quadrants: key-lit, key-shaded, grazing (rim),
// and a back face (reversed winding, normal flipped in the shader).
@(test)
portrait_matches_model :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	v := [3]f32{0, 0, 1}
	rx := [3]f32{1, 0, 0}
	uy := [3]f32{0, 1, 0}
	key := linalg.normalize([3]f32{0.6, 0.5, 1})
	graze := linalg.normalize(v * 0.1 - rx * 0.995)
	quads: [4]Mesh
	defer destroy_mesh(&g.c, &quads[0])
	defer destroy_mesh(&g.c, &quads[1])
	defer destroy_mesh(&g.c, &quads[2])
	defer destroy_mesh(&g.c, &quads[3])
	zero := [3]f32{}
	if !testing.expect_value(t, test_plane_mesh(&g.c, &quads[0], -1, 0, 0, 1, zero, rx, uy, key), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_plane_mesh(&g.c, &quads[1], 0, 1, 0, 1, zero, rx, uy, -key), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_plane_mesh(&g.c, &quads[2], -1, 0, -1, 0, zero, rx, uy, graze), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_plane_mesh(&g.c, &quads[3], 0, 1, -1, 0, zero, rx, uy, v, true), vk.Result.SUCCESS) do return
	draws := [4]Draw{{mesh = &quads[0]}, {mesh = &quads[1]}, {mesh = &quads[2]}, {mesh = &quads[3]}}
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, view_projection(DEFAULT_CAMERA, 1), .Portrait) do return

	// Pixel centres: TL (16,16) world x<0,y>0; TR (48,16); BL (16,48); BR (48,48) back face.
	px := [4][2]int{{16, 16}, {48, 16}, {16, 48}, {48, 48}}
	effective := [4][3]f32{key, -key, graze, -v}
	for i in 0 ..< 4 {
		vv := test_pixel_view(px[i][0], px[i][1])
		lin := test_portrait_model(effective[i], vv, {0, 0, 1}, {1, 1, 1})
		test_expect_portrait(t, test_pixel(out, 64, px[i][0], px[i][1]), lin, "model quad")
	}
}

// Zero-length normal in Portrait: the shading falls back to the view direction (faces the viewer), no NaN.
@(test)
portrait_zero_normal_faces_viewer :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, {}), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &m}}
	if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, view_projection(DEFAULT_CAMERA, 1), .Portrait) do return
	lin := test_portrait_model(test_pixel_view(32, 32), test_pixel_view(32, 32), {0, 0, 1}, {1, 1, 1})
	test_expect_portrait(t, test_pixel(out, 64, 32, 32), lin, "zero normal")
}

// sRGB round trip: a mid-grey sRGB texel is decoded once for lighting and encoded once on output.
@(test)
portrait_srgb_texel_round_trip :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_uniform_texture(&g.c, &tex, {128, 128, 128, 255}), vk.Result.SUCCESS) do return
	m: Mesh
	defer destroy_mesh(&g.c, &m)
	key := linalg.normalize([3]f32{0.6, 0.5, 1})
	if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, key), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &m, texture = &tex}}
	if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, view_projection(DEFAULT_CAMERA, 1), .Portrait) do return
	albedo := test_srgb_decode(128.0 / 255.0)
	lin := test_portrait_model(key, [3]f32{0, 0, 1}, [3]f32{0, 0, 1}, {albedo, albedo, albedo})
	test_expect_portrait(t, test_pixel(out, 64, 32, 32), lin, "srgb round trip")
}

// Key and rim follow the camera: a quad facing the viewer is shaded the same after orbiting the camera.
@(test)
portrait_key_follows_camera :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	for yaw in ([2]f32{0, math.PI / 2}) {
		cam := DEFAULT_CAMERA
		cam.yaw = yaw
		view := [3]f32{math.sin(yaw), 0, math.cos(yaw)}
		up := [3]f32{0, 1, 0}
		right := linalg.normalize(linalg.cross(up, view))
		var: Mesh
		if !testing.expect_value(t, test_plane_mesh(&g.c, &var, -1, 1, -1, 1, {}, right, up, view), vk.Result.SUCCESS) do return
		draws := [1]Draw{{mesh = &var}}
		ok := test_render_look(t, &g.c, &r, &tgt, draws[:], out, view_projection(cam, 1), .Portrait)
		destroy_mesh(&g.c, &var)
		if !ok do return
		lin := test_portrait_model(view, view, view, {1, 1, 1})
		test_expect_portrait(t, test_pixel(out, 64, 32, 32), lin, "orbit")
	}
}

test_render_pass_calls: int
test_real_create_render_pass: vk.ProcCreateRenderPass

// Lets the first render pass through and refuses the second (the sRGB pass).
test_fail_second_render_pass :: proc "system" (d: vk.Device, info: ^vk.RenderPassCreateInfo, alloc: ^vk.AllocationCallbacks, out: [^]vk.RenderPass) -> vk.Result {
	test_render_pass_calls += 1
	if test_render_pass_calls == 2 do return .ERROR_OUT_OF_HOST_MEMORY
	return test_real_create_render_pass(d, info, alloc, out)
}

// A failure in the sRGB pass releases the UNORM pass and everything before it.
@(test)
srgb_pass_failure_cleans_partial_state :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	if !test_open(t, &g) do return
	defer test_close(&g)

	orig := g.c.h.api
	fault := orig^
	test_real_create_render_pass = orig.CreateRenderPass
	fault.CreateRenderPass = test_fail_second_render_pass
	g.c.h.api = &fault
	test_render_pass_calls = 0
	r: Renderer
	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.ERROR_OUT_OF_HOST_MEMORY)
	g.c.h.api = orig
	testing.expect(t, test_renderer_zero(&r))
	testing.expect_value(t, test_render_pass_calls, 2)

	testing.expect_value(t, renderer_init(&g.c, &r), vk.Result.SUCCESS)
	renderer_destroy(&g.c, &r)
}

IDENT_MAT4 :: matrix[4, 4]f32{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}

// Orthographic view from +Z: depth grows away from the viewer (LESS test), w is constant.
test_ortho_from_z :: proc() -> matrix[4, 4]f32 {
	view := linalg.matrix4_look_at_f32({0, 0, 3}, {}, {0, 1, 0})
	proj := IDENT_MAT4
	proj[0, 0] = 1.0 / 4
	proj[1, 1] = -1.0 / 4
	proj[2, 2] = -1.0 / 10
	return proj * view
}

test_near_vec :: proc(t: ^testing.T, got, want: [4]f32, label: string) {
	for i in 0 ..< 4 {
		if abs(got[i] - want[i]) > 1e-5 do testing.expectf(t, false, "%s: component %d got %v want %v", label, i, got[i], want[i])
	}
}

// The eye of an orthographic matrix is the direction toward the viewer: -row 2 (identity: -Z; depth grows toward +Z).
@(test)
camera_eye_orthographic_faces_viewer :: proc(t: ^testing.T) {
	test_near_vec(t, camera_eye(IDENT_MAT4), {0, 0, -1, 0}, "identity")
	test_near_vec(t, camera_eye(test_ortho_from_z()), {0, 0, 1, 0}, "viewer at +Z")
}

// Orthographic blend: clip w ties, so the blend order comes from projected depth. Submission order must not matter.
@(test)
orthographic_blend_is_order_independent :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	red_tex, green_tex: Texture
	defer destroy_image(&g.c, &red_tex.image)
	defer destroy_image(&g.c, &green_tex.image)
	if !testing.expect_value(t, test_uniform_texture(&g.c, &red_tex, {255, 0, 0, 128}), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_uniform_texture(&g.c, &green_tex, {0, 255, 0, 128}), vk.Result.SUCCESS) do return
	rx := [3]f32{1, 0, 0}
	uy := [3]f32{0, 1, 0}
	n_z := [3]f32{0, 0, 1}
	near, far: Mesh
	defer destroy_mesh(&g.c, &near)
	defer destroy_mesh(&g.c, &far)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &near, -4, 4, -4, 4, {0, 0, 2}, rx, uy, n_z), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_plane_mesh(&g.c, &far, -4, 4, -4, 4, {0, 0, -2}, rx, uy, n_z), vk.Result.SUCCESS) do return

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	near_d := Draw{mesh = &near, texture = &red_tex, alpha = .Blend}
	far_d := Draw{mesh = &far, texture = &green_tex, alpha = .Blend}
	ab := [2]Draw{near_d, far_d}
	ba := [2]Draw{far_d, near_d}
	vp := test_ortho_from_z()
	for look in ([2]Look{.Basic, .Portrait}) {
		out_ab := make([]u8, 16 * 16 * 4)
		out_ba := make([]u8, 16 * 16 * 4)
		defer delete(out_ab)
		defer delete(out_ba)
		if !test_render_look(t, &g.c, &r, &tgt, ab[:], out_ab, vp, look) do return
		if !test_render_look(t, &g.c, &r, &tgt, ba[:], out_ba, vp, look) do return
		testing.expect(t, slice.equal(out_ab, out_ba))
		// The near red layer is on top of the far green one.
		px := test_pixel(out_ab, 16, 8, 8)
		testing.expect(t, px[0] > px[1])
	}
}

// The camera at the pitch limit: the vertical ray crosses the middle row. Lighting must not jump between neighbours.
@(test)
portrait_pitch_has_no_lighting_flip :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	// The normal has a horizontal part, so the key and fill terms see the light frame's horizontal direction.
	diag := linalg.normalize([3]f32{1, 1, 0})
	along := linalg.normalize([3]f32{1, -1, 0})
	if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -4, 4, -4, 4, {}, along, {0, 0, 1}, diag), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	cam := DEFAULT_CAMERA
	cam.pitch = PITCH_LIMIT
	draws := [1]Draw{{mesh = &m}}
	if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, view_projection(cam, 1), .Portrait) do return
	for x in 0 ..< 63 {
		a := test_pixel(out, 64, x, 32)
		b := test_pixel(out, 64, x + 1, 32)
		for ch in 0 ..< 3 {
			if abs(int(a[ch]) - int(b[ch])) > 6 do testing.expectf(t, false, "jump at x=%d ch=%d: %v -> %v", x, ch, a, b)
		}
	}
}

// Missing normal in Portrait: orientation applies before the fallback, so both windings shade as the view direction.
@(test)
portrait_zero_normal_both_windings :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	v := test_pixel_view(32, 32)
	lin := test_portrait_model(v, v, {0, 0, 1}, {1, 1, 1})
	for flip in ([2]bool{false, true}) {
		m: Mesh
		defer destroy_mesh(&g.c, &m)
		if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, {}, flip), vk.Result.SUCCESS) do return
		draws := [1]Draw{{mesh = &m}}
		if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, view_projection(DEFAULT_CAMERA, 1), .Portrait) do return
		test_expect_portrait(t, test_pixel(out, 64, 32, 32), lin, flip ? "zero normal reversed" : "zero normal")
	}
}

// Missing normal in Basic: the lambert term is zero, so the output is the ambient floor on both windings.
@(test)
basic_zero_normal_is_ambient_only :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return
	out := make([]u8, 64 * 64 * 4)
	defer delete(out)
	for flip in ([2]bool{false, true}) {
		m: Mesh
		defer destroy_mesh(&g.c, &m)
		if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, {}, flip), vk.Result.SUCCESS) do return
		draws := [1]Draw{{mesh = &m}}
		if !test_render_look(t, &g.c, &r, &tgt, draws[:], out, view_projection(DEFAULT_CAMERA, 1), .Basic) do return
		px := test_pixel(out, 64, 32, 32)
		for ch in 0 ..< 3 {
			if abs(int(px[ch]) - 64) > 1 do testing.expectf(t, false, "flip=%v ch=%d got %d want 64", flip, ch, px[ch])
		}
	}
}

// Golden model of the Portrait key-light Blinn-Phong lobe on top of test_portrait_model.
test_portrait_spec_model :: proc(n, v, center, albedo, specular: [3]f32, shininess: f32) -> [3]f32 {
	lin := test_portrait_model(n, v, center, albedo)
	if shininess <= 0 do return lin
	up := linalg.normalize([3]f32{0, 1, 0} - center * center[1])
	right := linalg.normalize(linalg.cross(up, center))
	key := linalg.normalize(center + 0.6 * right + 0.5 * up)
	if linalg.dot(n, key) <= 0 || linalg.dot(n, v) <= 0 do return lin
	h := linalg.normalize(key + v)
	lobe := math.pow(f64(max(linalg.dot(n, h), 0)), f64(shininess))
	out: [3]f32
	for c in 0 ..< 3 {
		strength := min(specular[c], 1) * 0.5 * f32(lobe)
		out[c] = lin[c] + max(1 - lin[c], 0) * (albedo[c] * strength)
	}
	return out
}

// shininess 0 or specular 0 is byte-identical to Portrait today; Basic ignores both fields byte for byte.
@(test)
portrait_specular_off_and_basic_identity :: proc(t: ^testing.T) {
	if !live_enabled() do return
	testing.expect(t, size_of(Push) <= 128)
	testing.expect_value(t, offset_of(Push, specular), 100)
	testing.expect_value(t, offset_of(Push, shininess), 112)
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return

	center := [3]f32{0, 0, 1}
	v := test_pixel_view(32, 32)
	key := linalg.normalize([3]f32{0.6, 0.5, 1})
	h := linalg.normalize(key + v)
	m: Mesh
	defer destroy_mesh(&g.c, &m)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, h), vk.Result.SUCCESS) do return
	vp := view_projection(DEFAULT_CAMERA, 1)

	out, base, shin0, spec0 := make([]u8, 64 * 64 * 4), make([]u8, 64 * 64 * 4), make([]u8, 64 * 64 * 4), make([]u8, 64 * 64 * 4)
	defer delete(out)
	defer delete(base)
	defer delete(shin0)
	defer delete(spec0)
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &m}}, base, vp, .Portrait) do return
	test_expect_portrait(t, test_pixel(base, 64, 32, 32), test_portrait_model(h, v, center, {1, 1, 1}), "baseline portrait")

	shin0_d := [1]Draw{{mesh = &m, specular = {0.8, 0.5, 0.2}, shininess = 0}}
	spec0_d := [1]Draw{{mesh = &m, specular = {0, 0, 0}, shininess = 64}}
	if !test_render_look(t, &g.c, &r, &tgt, shin0_d[:], shin0, vp, .Portrait) do return
	if !test_render_look(t, &g.c, &r, &tgt, spec0_d[:], spec0, vp, .Portrait) do return
	testing.expect(t, slice.equal(base, shin0))
	testing.expect(t, slice.equal(base, spec0))

	spec_d := [1]Draw{{mesh = &m, specular = {0.8, 0.5, 0.2}, shininess = 32}}
	if !test_render_look(t, &g.c, &r, &tgt, spec_d[:], out, vp, .Portrait) do return
	testing.expect(t, !slice.equal(base, out))
	p_on, p_off := test_pixel(out, 64, 32, 32), test_pixel(base, 64, 32, 32)
	testing.expectf(t, p_on.r > p_off.r && p_on.r < 255, "highlight must brighten without clipping: on=%v off=%v", p_on, p_off)
	test_expect_portrait(t, p_on, test_portrait_spec_model(h, v, center, {1, 1, 1}, {0.8, 0.5, 0.2}, 32), "specular on")

	b0, b_on := make([]u8, 64 * 64 * 4), make([]u8, 64 * 64 * 4)
	defer delete(b0)
	defer delete(b_on)
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &m}}, b0, vp, .Basic) do return
	if !test_render_look(t, &g.c, &r, &tgt, spec_d[:], b_on, vp, .Basic) do return
	testing.expect(t, slice.equal(b0, b_on))
}

// Real shininess (4 vs 128 lobe width) and per-draw specular values in one multi-draw call.
@(test)
portrait_specular_shininess_and_per_draw_values :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return

	center := [3]f32{0, 0, 1}
	key := linalg.normalize([3]f32{0.6, 0.5, 1})
	v_l, v_r := test_pixel_view(16, 32), test_pixel_view(48, 32)
	n_l := linalg.normalize(key + v_l)
	h_r := linalg.normalize(key + v_r)
	axis := linalg.normalize(linalg.cross(h_r, key))
	n_r := linalg.normalize(h_r * f32(math.cos(0.4)) + axis * f32(math.sin(0.4))) // 22.9 deg off the half vector

	left, right: Mesh
	defer destroy_mesh(&g.c, &left)
	defer destroy_mesh(&g.c, &right)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &left, -1, 0, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, n_l), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_plane_mesh(&g.c, &right, 0, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, n_r), vk.Result.SUCCESS) do return
	vp := view_projection(DEFAULT_CAMERA, 1)

	d_l := Draw{mesh = &left, specular = {0.8, 0.8, 0.8}, shininess = 4}
	d_r := Draw{mesh = &right, specular = {0.8, 0.8, 0.8}, shininess = 128}
	mk := make([]u8, 64 * 64 * 4)
	defer delete(mk)
	both := make([]u8, 64 * 64 * 4)
	defer delete(both)

	// Baseline without specular for lobe gain measurement.
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &left}}, mk, vp, .Portrait) do return
	base_l := test_pixel(mk, 64, 16, 32)
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &right}}, mk, vp, .Portrait) do return
	base_r := test_pixel(mk, 64, 48, 32)

	// Solo renders of each draw's specular settings.
	solo_a := make([]u8, 64 * 64 * 4)
	defer delete(solo_a)
	solo_b := make([]u8, 64 * 64 * 4)
	defer delete(solo_b)
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{d_l}, solo_a, vp, .Portrait) do return
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{d_r}, solo_b, vp, .Portrait) do return

	if !test_render_look(t, &g.c, &r, &tgt, []Draw{d_l, d_r}, both, vp, .Portrait) do return
	testing.expect(t, test_pixel(both, 64, 16, 32) == test_pixel(solo_a, 64, 16, 32))
	testing.expect(t, test_pixel(both, 64, 48, 32) == test_pixel(solo_b, 64, 48, 32))
	testing.expect(t, test_pixel(both, 64, 16, 32) != test_pixel(both, 64, 48, 32))

	pa := test_pixel(solo_a, 64, 16, 32)
	pb := test_pixel(solo_b, 64, 48, 32)
	test_expect_portrait(t, pa, test_portrait_spec_model(n_l, v_l, center, {1, 1, 1}, d_l.specular, d_l.shininess), "shininess 4 near peak")
	test_expect_portrait(t, pb, test_portrait_spec_model(n_r, v_r, center, {1, 1, 1}, d_r.specular, d_r.shininess), "shininess 128 off peak")

	sum3 :: proc(p: [4]u8) -> int {return int(p.r) + int(p.g) + int(p.b)}
	gain4 := sum3(pa) - sum3(base_l)
	gain128 := sum3(pb) - sum3(base_r)
	testing.expectf(t, gain4 > 15 && gain4 > gain128 + 15, "shininess 4 gain %d must exceed shininess 128 gain %d", gain4, gain128)

	// Distinct specular colours between two draws: red strength vs blue strength tint the highlight differently.
	rc := [1]Draw{{mesh = &left, specular = {0.9, 0.1, 0.1}, shininess = 32}}
	bc := [1]Draw{{mesh = &right, specular = {0.1, 0.1, 0.9}, shininess = 32}}
	// Use peak-aligned normals for both halves to compare colours cleanly.
	n_rc := linalg.normalize(key + test_pixel_view(16, 32))
	n_bc := linalg.normalize(key + test_pixel_view(48, 32))
	cw, cw2: Mesh
	defer destroy_mesh(&g.c, &cw)
	defer destroy_mesh(&g.c, &cw2)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &cw, -1, 0, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, n_rc), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, test_plane_mesh(&g.c, &cw2, 0, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, n_bc), vk.Result.SUCCESS) do return
	rc[0].mesh, bc[0].mesh = &cw, &cw2
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{rc[0], bc[0]}, both, vp, .Portrait) do return
	red_px, blue_px := test_pixel(both, 64, 16, 32), test_pixel(both, 64, 48, 32)
	testing.expectf(t, red_px.r > blue_px.r && blue_px.b > red_px.b, "red vs blue specular per draw: red=%v blue=%v", red_px, blue_px)
}

// Hue preserved on coloured albedo, no highlight on the side facing away from the key, zero normal stays finite.
@(test)
portrait_specular_hue_key_gate_and_zero_normal :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 64, 64), vk.Result.SUCCESS) do return

	tex: Texture
	defer destroy_image(&g.c, &tex.image)
	if !testing.expect_value(t, test_uniform_texture(&g.c, &tex, {200, 80, 40, 255}), vk.Result.SUCCESS) do return

	center := [3]f32{0, 0, 1}
	v := test_pixel_view(32, 32)
	key := linalg.normalize([3]f32{0.6, 0.5, 1})
	h := linalg.normalize(key + v)
	vp := view_projection(DEFAULT_CAMERA, 1)

	m: Mesh
	defer destroy_mesh(&g.c, &m)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &m, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, h), vk.Result.SUCCESS) do return
	off, on := make([]u8, 64 * 64 * 4), make([]u8, 64 * 64 * 4)
	defer delete(off)
	defer delete(on)
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &m, texture = &tex}}, off, vp, .Portrait) do return
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &m, texture = &tex, specular = {0.8, 0.8, 0.8}, shininess = 32}}, on, vp, .Portrait) do return
	p_on, p_off := test_pixel(on, 64, 32, 32), test_pixel(off, 64, 32, 32)
	testing.expectf(t, p_on.r > p_off.r && p_on.r > p_on.g && p_on.g > p_on.b && p_on.r < 255, "coloured highlight hue/clip: on=%v off=%v", p_on, p_off)

	// Normal facing away from the key: no lobe, byte-identical to off (no fresnel/rim outline).
	away: Mesh
	defer destroy_mesh(&g.c, &away)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &away, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, -key), vk.Result.SUCCESS) do return
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &away}}, off, vp, .Portrait) do return
	if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &away, specular = {1, 1, 1}, shininess = 4}}, on, vp, .Portrait) do return
	testing.expect(t, slice.equal(off, on))

	// Zero normal: falls back to v, highlight is finite and matches the model on both windings.
	for flip in ([2]bool{false, true}) {
		zm: Mesh
		defer destroy_mesh(&g.c, &zm)
		if !testing.expect_value(t, test_plane_mesh(&g.c, &zm, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 1, 0}, {}, flip), vk.Result.SUCCESS) do return
		if !test_render_look(t, &g.c, &r, &tgt, []Draw{{mesh = &zm, specular = {0.6, 0.6, 0.6}, shininess = 16}}, on, vp, .Portrait) do return
		px := test_pixel(on, 64, 32, 32)
		testing.expectf(t, px.r > 180 && px.g > 180 && px.b > 180, "zero normal vanished: %v", px)
		test_expect_portrait(t, px, test_portrait_spec_model(v, v, center, {1, 1, 1}, {0.6, 0.6, 0.6}, 16), flip ? "zero normal reversed" : "zero normal")
	}
}

@(test)
renderer_specular_rejections :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return

	bad := [8]Draw{
		{mesh = &quad, shininess = -0.5},
		{mesh = &quad, shininess = math.nan_f32()},
		{mesh = &quad, shininess = math.inf_f32(1)},
		{mesh = &quad, shininess = math.inf_f32(-1)},
		{mesh = &quad, specular = {-0.01, 0, 0}},
		{mesh = &quad, specular = {0, math.nan_f32(), 0}},
		{mesh = &quad, specular = {0, 0, math.inf_f32(1)}},
		{mesh = &quad, specular = {0, math.inf_f32(-1), 0}},
	}
	ident := linalg.MATRIX4F32_IDENTITY
	for d in bad {
		for look in ([2]Look{.Basic, .Portrait}) {
			testing.expect_value(t, render(&g.c, &r, &tgt, ident, []Draw{d}, look = look), vk.Result.ERROR_INITIALIZATION_FAILED)
		}
	}
	// Context still renders after rejections.
	testing.expect_value(t, render(&g.c, &r, &tgt, ident, []Draw{{mesh = &quad, specular = {0.2, 0.2, 0.2}, shininess = 8}}, look = .Portrait), vk.Result.SUCCESS)
}

// Call counts for the descriptor and bind tests. The wrappers share this block, so those tests hold test_calls_mu.
Test_Calls :: struct {
	reset, alloc, update:        int,
	bind_vb, bind_ib, bind_sets: int,
	push_constants:              int,
}

test_calls_mu: sync.Mutex
test_calls: Test_Calls
test_calls_real: vk.Device_VTable // the real table; the wrappers forward to it

test_count_reset :: proc "system" (d: vk.Device, p: vk.DescriptorPool, f: vk.DescriptorPoolResetFlags) -> vk.Result {
	test_calls.reset += 1
	return test_calls_real.ResetDescriptorPool(d, p, f)
}

test_count_alloc :: proc "system" (d: vk.Device, info: ^vk.DescriptorSetAllocateInfo, sets: [^]vk.DescriptorSet) -> vk.Result {
	test_calls.alloc += 1
	return test_calls_real.AllocateDescriptorSets(d, info, sets)
}

test_count_update :: proc "system" (d: vk.Device, n: u32, writes: [^]vk.WriteDescriptorSet, nc: u32, copies: [^]vk.CopyDescriptorSet) {
	test_calls.update += 1
	test_calls_real.UpdateDescriptorSets(d, n, writes, nc, copies)
}

test_count_bind_vb :: proc "system" (cmd: vk.CommandBuffer, first, n: u32, bufs: [^]vk.Buffer, offs: [^]vk.DeviceSize) {
	test_calls.bind_vb += 1
	test_calls_real.CmdBindVertexBuffers(cmd, first, n, bufs, offs)
}

test_count_bind_ib :: proc "system" (cmd: vk.CommandBuffer, buf: vk.Buffer, off: vk.DeviceSize, kind: vk.IndexType) {
	test_calls.bind_ib += 1
	test_calls_real.CmdBindIndexBuffer(cmd, buf, off, kind)
}

test_count_bind_sets :: proc "system" (cmd: vk.CommandBuffer, bp: vk.PipelineBindPoint, layout: vk.PipelineLayout, first, n: u32, sets: [^]vk.DescriptorSet, dyn_n: u32, dyn: [^]u32) {
	test_calls.bind_sets += 1
	test_calls_real.CmdBindDescriptorSets(cmd, bp, layout, first, n, sets, dyn_n, dyn)
}

test_count_push_constants :: proc "system" (cmd: vk.CommandBuffer, layout: vk.PipelineLayout, stage: vk.ShaderStageFlags, offset, size: u32, values: rawptr) {
	test_calls.push_constants += 1
	test_calls_real.CmdPushConstants(cmd, layout, stage, offset, size, values)
}

// Points g at a copy of its table with the descriptor and bind calls counted. Restore g.c.h.api from the return value.
test_count_begin :: proc(g: ^Test_GPU, counted: ^vk.Device_VTable) -> ^vk.Device_VTable {
	orig := g.c.h.api
	test_calls = {}
	test_calls_real = orig^
	counted^ = orig^
	counted.ResetDescriptorPool = test_count_reset
	counted.AllocateDescriptorSets = test_count_alloc
	counted.UpdateDescriptorSets = test_count_update
	counted.CmdBindVertexBuffers = test_count_bind_vb
	counted.CmdBindIndexBuffer = test_count_bind_ib
	counted.CmdBindDescriptorSets = test_count_bind_sets
	counted.CmdPushConstants = test_count_push_constants
	g.c.h.api = counted
	return orig
}

// Steady frames with the same texture: frame 2 allocates, writes and resets nothing, and still draws.
@(test)
desc_cache_steady_frame_allocates_nothing :: proc(t: ^testing.T) {
	if !live_enabled() do return
	sync.mutex_lock(&test_calls_mu)
	defer sync.mutex_unlock(&test_calls_mu)
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return
	tex: Texture
	defer destroy_texture(&g.c, &tex)
	red := [4]u8{255, 0, 0, 255}
	if res, _ := upload_rgba(&g.c, &tex, 1, 1, red[:]); !testing.expect_value(t, res, vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &quad, texture = &tex}}

	counted: vk.Device_VTable
	orig := test_count_begin(&g, &counted)
	defer g.c.h.api = orig
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return
	testing.expect_value(t, test_calls.alloc, 1)
	testing.expect_value(t, test_calls.update, 1)

	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, draws[:], out) do return
	testing.expect_value(t, test_calls.reset, 0)
	testing.expect_value(t, test_calls.alloc, 0)
	testing.expect_value(t, test_calls.update, 0)
	px := test_pixel(out, 16, 8, 8)
	testing.expect(t, px.r > px.b && px.g == 0)
}

// A new texture with the same view handle but a new id gets its own set, and a destroyed texture's set is never reused.
@(test)
desc_cache_keys_on_texture_id :: proc(t: ^testing.T) {
	if !live_enabled() do return
	sync.mutex_lock(&test_calls_mu)
	defer sync.mutex_unlock(&test_calls_mu)
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)

	counted: vk.Device_VTable
	orig := test_count_begin(&g, &counted)
	defer g.c.h.api = orig

	red := [4]u8{255, 0, 0, 255}
	green := [4]u8{0, 255, 0, 255}
	a: Texture
	if res, _ := upload_rgba(&g.c, &a, 1, 1, red[:]); !testing.expect_value(t, res, vk.Result.SUCCESS) do return
	draws_a := [1]Draw{{mesh = &quad, texture = &a}}
	if !test_render_to(t, &g.c, &r, &tgt, draws_a[:], out) do return

	// b borrows a's view under an id upload_rgba never issues: the same handle must not make it reuse a's set.
	b := Texture{image = a.image, id = max(u64)}
	draws_b := [1]Draw{{mesh = &quad, texture = &b}}
	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, draws_b[:], out) do return
	testing.expect_value(t, test_calls.alloc, 1)
	testing.expect_value(t, test_calls.update, 1)

	// Destroy a. The next upload gets a new id, so a's stale cache entry is never looked up.
	destroy_texture(&g.c, &a)
	c: Texture
	defer destroy_texture(&g.c, &c)
	if res, _ := upload_rgba(&g.c, &c, 1, 1, green[:]); !testing.expect_value(t, res, vk.Result.SUCCESS) do return
	draws_c := [1]Draw{{mesh = &quad, texture = &c}}
	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, draws_c[:], out) do return
	testing.expect_value(t, test_calls.alloc, 1)
	px := test_pixel(out, 16, 8, 8)
	testing.expect(t, px.g > px.r && px.g > px.b)
}

// More distinct textures than MAX_DRAWS across frames: the pool resets once, the frame still renders, and later frames hit the cache.
@(test)
desc_pool_overflow_resets_and_recovers :: proc(t: ^testing.T) {
	if !live_enabled() do return
	sync.mutex_lock(&test_calls_mu)
	defer sync.mutex_unlock(&test_calls_mu)
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	quad: Mesh
	defer destroy_mesh(&g.c, &quad)
	if !testing.expect_value(t, upload_mesh(&g.c, &quad, verts[:], indices[:]), vk.Result.SUCCESS) do return
	base: Texture
	defer destroy_texture(&g.c, &base)
	white := [4]u8{255, 255, 255, 255}
	if res, _ := upload_rgba(&g.c, &base, 1, 1, white[:]); !testing.expect_value(t, res, vk.Result.SUCCESS) do return
	// Each entry is its own cache key over one image: MAX_DRAWS + 100 distinct textures without that many images.
	texs := make([]Texture, MAX_DRAWS + 100)
	defer delete(texs)
	for &tx, i in texs {
		tx = Texture{image = base.image, id = u64(i) + 1}
	}
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)

	counted: vk.Device_VTable
	orig := test_count_begin(&g, &counted)
	defer g.c.h.api = orig

	first := make([]Draw, 200)
	defer delete(first)
	for &dr, i in first {
		dr = {mesh = &quad, texture = &texs[i]}
	}
	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, first, out) do return
	testing.expect_value(t, test_calls.alloc, 200)
	testing.expect_value(t, test_calls.reset, 0)

	// 200 cached plus 100 new is over MAX_DRAWS: the pool resets, and the new frame fits in the empty pool.
	second := make([]Draw, 100)
	defer delete(second)
	for &dr, i in second {
		dr = {mesh = &quad, texture = &texs[200 + i]}
	}
	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, second, out) do return
	testing.expect_value(t, test_calls.reset, 1)
	testing.expect_value(t, test_calls.alloc, 100)
	testing.expect_value(t, r.desc_used, 100)

	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, second, out) do return
	testing.expect_value(t, test_calls.reset, 0)
	testing.expect_value(t, test_calls.alloc, 0)
}

// Consecutive draws skip a vertex, index or descriptor bind that is already in place, and rebind when it changes.
@(test)
draws_skip_redundant_binds :: proc(t: ^testing.T) {
	if !live_enabled() do return
	sync.mutex_lock(&test_calls_mu)
	defer sync.mutex_unlock(&test_calls_mu)
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	verts_a, indices_a := test_quad(0.5, {255, 255, 255, 255})
	verts_b, indices_b := test_quad(0.25, {255, 255, 255, 255})
	qa, qb: Mesh
	defer destroy_mesh(&g.c, &qa)
	defer destroy_mesh(&g.c, &qb)
	if !testing.expect_value(t, upload_mesh(&g.c, &qa, verts_a[:], indices_a[:]), vk.Result.SUCCESS) do return
	if !testing.expect_value(t, upload_mesh(&g.c, &qb, verts_b[:], indices_b[:]), vk.Result.SUCCESS) do return
	red := [4]u8{255, 0, 0, 255}
	green := [4]u8{0, 255, 0, 255}
	t1, t2: Texture
	defer destroy_texture(&g.c, &t1)
	defer destroy_texture(&g.c, &t2)
	if res, _ := upload_rgba(&g.c, &t1, 1, 1, red[:]); !testing.expect_value(t, res, vk.Result.SUCCESS) do return
	if res, _ := upload_rgba(&g.c, &t2, 1, 1, green[:]); !testing.expect_value(t, res, vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)

	counted: vk.Device_VTable
	orig := test_count_begin(&g, &counted)
	defer g.c.h.api = orig

	same := [3]Draw{{mesh = &qa, texture = &t1}, {mesh = &qa, texture = &t1}, {mesh = &qa, texture = &t1}}
	if !test_render_to(t, &g.c, &r, &tgt, same[:], out) do return
	testing.expect_value(t, test_calls.bind_vb, 1)
	testing.expect_value(t, test_calls.bind_ib, 1)
	testing.expect_value(t, test_calls.bind_sets, 1)

	// Texture change rebinds only the set. Mesh change rebinds the vertex and index buffers.
	mixed := [4]Draw{{mesh = &qa, texture = &t1}, {mesh = &qa, texture = &t2}, {mesh = &qb, texture = &t2}, {mesh = &qb, texture = &t2}}
	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, mixed[:], out) do return
	testing.expect_value(t, test_calls.bind_vb, 2)
	testing.expect_value(t, test_calls.bind_ib, 2)
	testing.expect_value(t, test_calls.bind_sets, 2)
}

// Consecutive identical pushes skip CmdPushConstants; any changed byte, including signed zero, pushes again.
@(test)
draws_dedup_push_constants :: proc(t: ^testing.T) {
	if !live_enabled() do return
	sync.mutex_lock(&test_calls_mu)
	defer sync.mutex_unlock(&test_calls_mu)
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	qa: Mesh
	defer destroy_mesh(&g.c, &qa)
	if !testing.expect_value(t, upload_mesh(&g.c, &qa, verts[:], indices[:]), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 16, 16), vk.Result.SUCCESS) do return
	out := make([]u8, 16 * 16 * 4)
	defer delete(out)

	counted: vk.Device_VTable
	orig := test_count_begin(&g, &counted)
	defer g.c.h.api = orig

	same := [3]Draw{{mesh = &qa}, {mesh = &qa}, {mesh = &qa}}
	if !test_render_to(t, &g.c, &r, &tgt, same[:], out) do return
	testing.expect_value(t, test_calls.push_constants, 1)

	neg_zero := math.copy_sign(f32(0), f32(-1))
	varied := [4]Draw{
		{mesh = &qa, alpha_cutoff = 0},
		{mesh = &qa, alpha_cutoff = neg_zero},
		{mesh = &qa, alpha_cutoff = neg_zero},
		{mesh = &qa, alpha = .Test, alpha_cutoff = neg_zero},
	}
	test_calls = {}
	if !test_render_to(t, &g.c, &r, &tgt, varied[:], out) do return
	testing.expect_value(t, test_calls.push_constants, 3)
}

// The drawn image, project and the Camera must agree on where a ground quad lands, in both projections.
@(test)
camera_draws_where_project_says :: proc(t: ^testing.T) {
	if !live_enabled() do return
	g: Test_GPU
	r: Renderer
	if !test_setup(t, &g, &r) do return
	defer test_teardown(&g, &r)
	ground: Mesh
	defer destroy_mesh(&g.c, &ground)
	if !testing.expect_value(t, test_plane_mesh(&g.c, &ground, -1, 1, -1, 1, {}, {1, 0, 0}, {0, 0, -1}, {0, 1, 0}), vk.Result.SUCCESS) do return
	tgt: Target
	defer target_destroy(&g.c, &tgt)
	if !testing.expect_value(t, target_init(&g.c, &r, &tgt, 96, 64), vk.Result.SUCCESS) do return

	out := make([]u8, 96 * 64 * 4)
	defer delete(out)
	draws := [1]Draw{{mesh = &ground}}
	for projection in Projection {
		for pitch in ([3]f32{0.6, 1.2, pitch_limit(projection)}) {
			c := Camera{yaw = 0.4, pitch = pitch, distance = 5, fov_y = 0.8, projection = projection}
			if !test_render_to(t, &g.c, &r, &tgt, draws[:], out, vp = view_projection(c, 96.0 / 64)) do return
			v, _ := view_of(c, 96, 64)
			for i in 0 ..< 4 {
				corner := [3]f32{-1 if i & 1 == 0 else 1, 0, -1 if i & 2 == 0 else 1}
				for scale in ([2]f32{0.8, 1.2}) {
					px, _, ok := project(v, corner * scale)
					testing.expect(t, ok)
					drawn := test_pixel(out, 96, int(px.x), int(px.y)) != test_default_clear
					testing.expectf(t, drawn == (scale < 1), "%v pitch %v corner %v scale %v", projection, pitch, corner, scale)
				}
			}
		}
	}
}
