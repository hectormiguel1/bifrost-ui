package viewport

import "bifrost:desktop"
import "bifrost:host"
import "core:log"
import "core:fmt"
import "core:time"
import "core:os"
import "core:math/linalg"
import "core:sync"
import "core:testing"
import vk "vendor:vulkan"

// Offline: u16 indices address at most 65536 vertices. Total index count is a separate limit, bounded only by u32.
@(test)
check_source_u16_addressability :: proc(t: ^testing.T) {
	// 65535 vertices: index 65534 is the last valid one, and 65535 is out of range.
	verts := make([]Vertex, 65535)
	defer delete(verts)
	last_ok := [3]u16{0, 65534, 1}
	_, ok := check_source(verts, last_ok[:])
	testing.expect(t, ok)
	first_bad := [3]u16{0, 65535, 1}
	_, ok = check_source(verts, first_bad[:])
	testing.expect(t, !ok)

	// 65536 vertices: every u16 value addresses a vertex, so max(u16) is valid.
	more := make([]Vertex, 65536)
	defer delete(more)
	top := [3]u16{0, 65535, 1}
	_, ok = check_source(more, top[:])
	testing.expect(t, ok)

	// 70000 triangles over 3 vertices: 210000 indices, far past 65535, all in range.
	tris := make([]u16, 3 * 70000)
	defer delete(tris)
	for &ix, i in tris do ix = u16(i % 3)
	_, ok = check_source(verts[:3], tris)
	testing.expect(t, ok)
}

// Live: MAX_DRAWS draws render. One more is refused before any descriptor or bind call;
// the target and mesh stay usable.
@(test)
draw_limit_256_accepted_257_refused :: proc(t: ^testing.T) {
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

	full := make([]Draw, MAX_DRAWS)
	defer delete(full)
	for &d in full do d = Draw{mesh = &quad}
	if !test_render_to(t, &g.c, &r, &tgt, full, out) do return

	counted: vk.Device_VTable
	orig := test_count_begin(&g, &counted)
	defer g.c.h.api = orig
	over := make([]Draw, MAX_DRAWS + 1)
	defer delete(over)
	for &d in over do d = Draw{mesh = &quad}
	testing.expect_value(
		t,
		render(&g.c, &r, &tgt, linalg.MATRIX4F32_IDENTITY, over),
		vk.Result.ERROR_INITIALIZATION_FAILED,
	)
	testing.expect(t, test_calls == Test_Calls{})

	// The refused call leaves the target and the caller's mesh usable.
	testing.expect(t, test_render_to(t, &g.c, &r, &tgt, full, out))
}

// Live: a 257-draw request fails after a 256-draw frame was published.
// The failed frame keeps that image and the caller's mesh.
@(test)
stage_257_draws_keeps_last_published_image :: proc(t: ^testing.T) {
	if !live_enabled() do return
	context.logger = log.nil_logger() // the failed render is logged on purpose; the runner fails on error logs
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-limits", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)

	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s) // runs before host.close

	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	if !testing.expect(t, s.ready) do return

	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	mesh: Mesh
	if !testing.expect_value(t, upload_mesh(&s.gpu, &mesh, verts[:], indices[:]), vk.Result.SUCCESS) do return
	defer destroy_mesh(&s.gpu, &mesh) // registered after close, so it runs before close

	ok_draws := make([]Draw, MAX_DRAWS)
	defer delete(ok_draws)
	for &d in ok_draws do d = Draw{mesh = &mesh}
	set_draws(&s, ok_draws)
	poll(&r, &s)
	if !testing.expect(t, s.failure == .SUCCESS && !s.dirty) do return
	published_view := s.target.color.view
	published_slot := r.images[int(Slot.View)-1]
	testing.expect(t, published_slot.imageView == published_view)

	too_many := make([]Draw, MAX_DRAWS + 1)
	defer delete(too_many)
	for &d in too_many do d = Draw{mesh = &mesh}
	set_draws(&s, too_many)
	poll(&r, &s)
	testing.expect(t, s.failure != .SUCCESS && s.dirty)
	testing.expect(t, s.target.color.view == published_view)
	testing.expect(t, r.images[int(Slot.View)-1] == published_slot)
	testing.expect(t, mesh.buffer.buffer != {})
	set_draws(&s, nil)
}

// Timings include the synchronous wait. Mesh replacement models CPU animation.
@(test)
stage_frame_costs :: proc(t: ^testing.T) {
	if !live_enabled() || os.get_env("VIEWPORT_BENCH", context.temp_allocator) != "1" do return
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-costs", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)
	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s)
	camera := DEFAULT_CAMERA
	request(&s, 640, 360, camera)
	poll(&r, &s)
	if !testing.expect(t, s.ready && s.failure == .SUCCESS) do return
	mesh: Mesh
	defer destroy_mesh(&s.gpu, &mesh)
	defer set_draws(&s, nil)
	verts, indices := test_quad(0.5, {255, 255, 255, 255})
	draws := [1]Draw{{mesh = &mesh}}
	for i in 0..<32 {
		set_draws(&s, nil)
		destroy_mesh(&s.gpu, &mesh)
		verts[0].position.x = -1 + f32(i)/64
		start := time.tick_now()
		result := upload_mesh(&s.gpu, &mesh, verts[:], indices[:])
		uploaded := time.tick_now()
		if !testing.expect_value(t, result, vk.Result.SUCCESS) do return
		set_draws(&s, draws[:])
		poll(&r, &s)
		animated := time.tick_now()
		if !testing.expect_value(t, s.failure, vk.Result.SUCCESS) do return
		camera.yaw += 0.01
		width: u32 = 640 if i%2 == 0 else 800
		request(&s, width, 360, camera)
		poll(&r, &s)
		moved := time.tick_now()
		if !testing.expect(t, s.camera == camera && s.failure == .SUCCESS) do return
		request(&s, 1440-width, 360, camera)
		poll(&r, &s)
		resized := time.tick_now()
		if !testing.expect(t, s.target.color.extent.width == 1440-width && s.failure == .SUCCESS) do return
		fmt.printfln("VIEWPORT,%d,%d,%d,%d,%d,%d", i, width,
			time.duration_nanoseconds(time.tick_diff(start, uploaded)),
			time.duration_nanoseconds(time.tick_diff(uploaded, animated)),
			time.duration_nanoseconds(time.tick_diff(animated, moved)),
			time.duration_nanoseconds(time.tick_diff(moved, resized)))
	}
}
