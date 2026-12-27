package viewport

import "core:math"
import "core:testing"
@(require) import "core:hash"
@(require) import "core:log"
@(require) import "core:sync"
@(require) import "core:time"
@(require) import vk "vendor:vulkan"
@(require) import "bifrost:."
import "bifrost:host"
@(require) import "bifrost:desktop"

@(test)
stage_request_keeps_latest :: proc(t: ^testing.T) {
	s: Stage
	request(&s, 10, 20, DEFAULT_CAMERA)
	cam := DEFAULT_CAMERA
	cam.yaw = 1
	request(&s, 30, 40, cam)

	w, h, c, fresh := take(&s)
	testing.expect_value(t, w, u32(30))
	testing.expect_value(t, h, u32(40))
	testing.expect_value(t, c, cam)
	testing.expect(t, fresh)

	_, _, _, fresh = take(&s)
	testing.expect(t, !fresh)
}

// A NaN field is repaired at request time, so the stored camera equals itself and a repeat request is not dirty.
@(test)
stage_request_sanitizes_camera :: proc(t: ^testing.T) {
	s: Stage
	bad := DEFAULT_CAMERA
	bad.yaw = math.nan_f32()
	request(&s, 8, 8, bad)
	_, _, c, fresh := take(&s)
	testing.expect(t, fresh)
	testing.expect_value(t, c, sanitize(bad))
	testing.expect(t, c.yaw == 0)

	request(&s, 8, 8, bad)
	_, _, again, _ := take(&s)
	testing.expect_value(t, again, c)
}

@(test)
stage_set_draws_clears_failure :: proc(t: ^testing.T) {
	s: Stage
	s.failure = .ERROR_DEVICE_LOST
	draws: [1]Draw
	set_draws(&s, draws[:])
	testing.expect(t, s.failure == .SUCCESS)
	testing.expect(t, s.dirty)
	testing.expect_value(t, len(s.draws), 1)
}

// A zero destination fails context_init before any Vulkan call, so this runs without a device.
@(test)
stage_init_failure_is_permanent :: proc(t: ^testing.T) {
	context.logger = log.nil_logger() // the init failure is logged on purpose; the test runner fails on error logs
	s: Stage
	r: desktop.Render
	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	testing.expect(t, s.attempted)
	testing.expect(t, !s.ready)
	testing.expect(t, s.failure != .SUCCESS)
	testing.expect(t, r.images == nil)

	// Marker: a retried init would overwrite it with ERROR_INITIALIZATION_FAILED.
	s.failure = .ERROR_DEVICE_LOST
	request(&s, 128, 96, DEFAULT_CAMERA)
	testing.expect_value(t, poll(&r, &s), time.Duration(0))
	testing.expect(t, !s.ready)
	testing.expect(t, s.failure == .ERROR_DEVICE_LOST)
	testing.expect(t, r.images == nil)

	// Close is safe on a stage that never became ready.
	close(&r, &s)
	testing.expect(t, r.images == nil)
}

// close resets the render-thread state so the same Stage can be opened again. It keeps the latest request.
// The marker shows that the reopened stage really tries init again.
@(test)
stage_reopen_after_failed_init_retries :: proc(t: ^testing.T) {
	context.logger = log.nil_logger() // the failed init is logged on purpose
	s: Stage
	r: desktop.Render
	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	testing.expect(t, s.attempted && !s.ready && s.failure != .SUCCESS)

	close(&r, &s)
	testing.expect(t, !s.attempted && !s.ready && s.failure == .SUCCESS)
	testing.expect(t, s.camera == Camera{})
	testing.expect_value(t, s.req_width, u32(64))

	s.failure = .ERROR_DEVICE_LOST
	poll(&r, &s)
	testing.expect(t, s.attempted)
	testing.expect(t, s.failure == .ERROR_INITIALIZATION_FAILED)
	close(&r, &s)
}

// Resize where Bifröst's slot swap fails (no presenter: render_set_image only stores). The old target
// must stay alive and the View slot must keep naming it; a retry with the swap restored succeeds.
// Needs VIEWPORT_GPU=1 for a device.
@(test)
stage_resize_swap_failure_keeps_old_target :: proc(t: ^testing.T) {
	context.logger = log.nil_logger() // the failed swap is logged on purpose; the runner fails on error logs
	if !live_enabled() do return
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-resize", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)

	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s) // runs before host.close: the stage's GPU objects go first

	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	if !testing.expect(t, s.ready) do return
	old := s.target.color
	testing.expect_value(t, old.extent, vk.Extent2D{64, 48})
	testing.expect(t, s.images[0].imageView == old.view)

	before := make([]u8, 64 * 48 * 4)
	defer delete(before)
	testing.expect(t, download_image(&s.gpu, old, before) == .SUCCESS)

	// graphics_set_image rejects slot 1 when the slot list is empty, so the swap fails.
	full := r.images
	r.images = r.images[:0]
	request(&s, 96, 64, DEFAULT_CAMERA)
	poll(&r, &s)
	testing.expect(t, s.failure != .SUCCESS)
	testing.expect_value(t, s.target.color.extent, vk.Extent2D{64, 48})
	testing.expect(t, s.images[0].imageView == old.view)
	after := make([]u8, 64 * 48 * 4)
	defer delete(after)
	testing.expect(t, download_image(&s.gpu, s.target.color, after) == .SUCCESS)
	testing.expect(t, string(before) == string(after))

	r.images = full
	request(&s, 96, 64, DEFAULT_CAMERA)
	poll(&r, &s)
	testing.expect(t, s.failure == .SUCCESS)
	testing.expect_value(t, s.target.color.extent, vk.Extent2D{96, 64})
	testing.expect(t, s.images[0].imageView == s.target.color.view)
	testing.expect(t, s.images[0].imageView != old.view)
}

// set_look through the real stage path: the View slot changes with the look, a Portrait render matches a
// direct Portrait render byte for byte, returning to Basic restores the Basic bytes, and the same look does not
// dirty the stage. Needs VIEWPORT_GPU=1 for a device.
@(test)
stage_set_look_switches_view_pixels :: proc(t: ^testing.T) {
	if !live_enabled() do return
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-look", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)

	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s) // runs before host.close; the GPU objects go first

	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	if !testing.expect(t, s.ready) do return

	// White, facing the camera: the Basic and Portrait shading of this lit triangle differ.
	facing := [4]i16{0, 0, 32767, 0}
	verts := [3]Vertex{
		{position = {-1, -1, 0}, normal = facing, uv = {0, 0}, color = {255, 255, 255, 255}},
		{position = {1, -1, 0}, normal = facing, uv = {1, 0}, color = {255, 255, 255, 255}},
		{position = {0, 1, 0}, normal = facing, uv = {0.5, 1}, color = {255, 255, 255, 255}},
	}
	indices := [3]u16{0, 1, 2}
	mesh: Mesh
	if !testing.expect_value(t, upload_mesh(&s.gpu, &mesh, verts[:], indices[:]), vk.Result.SUCCESS) do return
	defer destroy_mesh(&s.gpu, &mesh) // registered after close, so it runs before close
	draws := [1]Draw{{mesh = &mesh}}
	set_draws(&s, draws[:])
	poll(&r, &s)
	testing.expect(t, !s.dirty)

	pixels :: 64 * 48 * 4
	basic := make([]u8, pixels)
	defer delete(basic)
	portrait := make([]u8, pixels)
	defer delete(portrait)
	reference := make([]u8, pixels)
	defer delete(reference)
	after := make([]u8, pixels)
	defer delete(after)

	testing.expect(t, download_image(&s.gpu, s.target.color, basic) == .SUCCESS)

	set_look(&s, .Basic) // already Basic
	testing.expect(t, !s.dirty)

	set_look(&s, .Portrait)
	testing.expect(t, s.dirty)
	poll(&r, &s)
	testing.expect(t, !s.dirty)
	testing.expect(t, download_image(&s.gpu, s.target.color, portrait) == .SUCCESS)
	testing.expect(t, string(portrait) != string(basic))

	// The same Portrait render made directly, into a target of the same extent and camera.
	ref: Target
	if testing.expect_value(t, target_init(&s.gpu, &s.renderer, &ref, 64, 48), vk.Result.SUCCESS) {
		defer target_destroy(&s.gpu, &ref) // before the mesh and the stage
		vp := view_projection(DEFAULT_CAMERA, f32(64) / f32(48))
		testing.expect_value(t, render(&s.gpu, &s.renderer, &ref, vp, draws[:], look = .Portrait), vk.Result.SUCCESS)
		testing.expect(t, download_image(&s.gpu, ref.color, reference) == .SUCCESS)
		testing.expect(t, string(portrait) == string(reference))
	}

	set_look(&s, .Basic)
	testing.expect(t, s.dirty)
	poll(&r, &s)
	testing.expect(t, download_image(&s.gpu, s.target.color, after) == .SUCCESS)
	testing.expect(t, string(after) == string(basic))
}

// A render that fails (too many draws) latches its failure. A different look clears the latch, so the next poll
// renders again; the same look leaves it alone. Needs VIEWPORT_GPU=1 for a device.
@(test)
stage_look_recovers_latched_failure :: proc(t: ^testing.T) {
	if !live_enabled() do return
	context.logger = log.nil_logger() // the failed render is logged on purpose; the runner fails on error logs
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-recover", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)

	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s) // runs before host.close

	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	if !testing.expect(t, s.ready) do return
	testing.expect(t, s.failure == .SUCCESS && !s.dirty)

	verts := [3]Vertex{
		{position = {-1, -1, 0}, uv = {0, 0}},
		{position = {1, -1, 0}, uv = {1, 0}},
		{position = {0, 1, 0}, uv = {0.5, 1}},
	}
	indices := [3]u16{0, 1, 2}
	mesh: Mesh
	if !testing.expect_value(t, upload_mesh(&s.gpu, &mesh, verts[:], indices[:]), vk.Result.SUCCESS) do return
	defer destroy_mesh(&s.gpu, &mesh) // registered after close, so it runs before close

	// More draws than MAX_DRAWS: render refuses before any Vulkan call, so the failure latches.
	too_many := make([]Draw, MAX_DRAWS + 1)
	defer delete(too_many)
	for &d in too_many do d = Draw{mesh = &mesh}
	set_draws(&s, too_many[:])
	poll(&r, &s)
	testing.expect(t, s.failure != .SUCCESS && s.dirty)
	latched := s.failure

	// Latched: a poll with nothing new does not retry.
	poll(&r, &s)
	testing.expect(t, s.failure == latched && s.dirty)

	// The cause is gone (the caller's draw list is back under the limit). Only a look change may now retry.
	s.draws = too_many[:1]
	set_look(&s, .Portrait)
	testing.expect(t, s.failure == .SUCCESS && s.dirty)
	poll(&r, &s)
	testing.expect(t, s.failure == .SUCCESS && !s.dirty)

	// The same look does not clear a latched failure, and a poll after it does not retry.
	set_draws(&s, too_many[:])
	poll(&r, &s)
	testing.expect(t, s.failure != .SUCCESS)
	set_look(&s, .Portrait)
	testing.expect(t, s.failure != .SUCCESS)
	poll(&r, &s)
	testing.expect(t, s.failure != .SUCCESS)
	set_draws(&s, nil)
}

LIVE_STEPS :: 1000 // each step pumps once and sleeps LIVE_SLEEP
LIVE_SLEEP :: 5 * time.Millisecond
STAGE_LIVE_WINDOW :: desktop.Options{title = "viewport live", width = 240, height = 160, hidden = true}
LIVE_MAX :: 128 // largest extent the probe reads back
CLEAR_RGB :: [3]int{15, 18, 23} // default clear color, rounded to bytes

// The render thread writes every field here. Main reads only the atomics, and the plain fields after
// desktop.close has joined the render thread.
Stage_Probe :: struct {
	stage:    Stage,
	inner:    desktop.Render_Hooks, // viewport.client(&stage): the stage's own hooks
	mesh:     Mesh,
	tex:      Texture,
	draws:    [1]Draw,
	pixels:   []u8, // readback buffer
	verts:    [3]Vertex, // storage behind vertices
	indices:  [6]u16, // storage behind indices
	vertices: []Vertex,
	rgba:     [4 * 4 * 4]u8, // 4x4 RGBA, the source of upload_rgba
	step:     int, // render thread: 0 init, 1 uploaded, 2 preview cleared, 3 draws cleared; 0 after close
	closes:   int,

	// Written at close, before the GPU objects go away. Main reads them after desktop.close.
	close_preview_view: vk.ImageView, // Preview slot descriptor
	close_tex_view:     vk.ImageView, // the texture's view

	// Atomics. Written by the render thread, read by main.
	failed:          int,
	seen_extent:     u64, // width<<32 | height of the last readback
	seen_center:     u32, // RGBA bytes of the center pixel, little-endian packed
	seen_hash:       u64, // FNV-1a of the whole last readback
	uploaded:        int,
	preview_cleared: int,
	draws_cleared:   int,
	clear_preview:   int, // set by main
	clear_draws:     int, // set by main
}

// Two image slots: View (1) and Preview (2).
stage_live_view :: proc(root: bifrost.Element, _: rawptr) {
	bifrost.image(root, 1, {grow = 1})
	bifrost.image(root, 2, {grow = 1})
}

// Fills the probe with a triangle and a 4x4 RGBA texture.
stage_live_fixture :: proc(p: ^Stage_Probe) {
	p.verts = {
		{position = {-1, -1, 0}, uv = {0, 0}},
		{position = {1, -1, 0}, uv = {1, 0}},
		{position = {0, 1, 0}, uv = {0.5, 1}},
	}
	// Both windings, so the triangle is visible whatever the cull mode.
	p.indices = {0, 1, 2, 0, 2, 1}
	p.vertices = p.verts[:]
	for &b, i in p.rgba do b = u8((i * 7 + 3) & 0xff)
}

stage_live_upload :: proc(p: ^Stage_Probe, r: ^desktop.Render) {
	s := &p.stage
	if res := upload_mesh(&s.gpu, &p.mesh, p.vertices, p.indices[:]); res != .SUCCESS {
		sync.atomic_add(&p.failed, 1)
		return
	}
	if res, reason := upload_rgba(&s.gpu, &p.tex, 4, 4, p.rgba[:]); res != .SUCCESS {
		log.errorf("live upload texture: %v %s", res, reason)
		sync.atomic_add(&p.failed, 1)
		return
	}
	p.draws[0] = Draw{mesh = &p.mesh, texture = &p.tex}
	set_draws(s, p.draws[:])
	if set_preview(s, r, &p.tex) != .SUCCESS {
		sync.atomic_add(&p.failed, 1)
		return
	}
	sync.atomic_store(&p.uploaded, 1)
}

// Render thread, after each poll. Only when the stage is quiet (not dirty), so the target is in
// SHADER_READ_ONLY_OPTIMAL and can be read back.
stage_live_readback :: proc(p: ^Stage_Probe) {
	s := &p.stage
	if !s.ready || s.dirty || s.target.color.image == {} do return
	ext := s.target.color.extent
	n := int(ext.width) * int(ext.height) * 4
	if n == 0 || n > len(p.pixels) do return
	if download_image(&s.gpu, s.target.color, p.pixels[:n]) != .SUCCESS {
		sync.atomic_add(&p.failed, 1)
		return
	}
	i := (int(ext.height / 2) * int(ext.width) + int(ext.width / 2)) * 4
	px := p.pixels
	center := u32(px[i]) | u32(px[i + 1]) << 8 | u32(px[i + 2]) << 16 | u32(px[i + 3]) << 24
	sync.atomic_store(&p.seen_center, center)
	sync.atomic_store(&p.seen_hash, hash.fnv64a(p.pixels[:n]))
	sync.atomic_store(&p.seen_extent, u64(ext.width) << 32 | u64(ext.height))
}

stage_live_poll :: proc(r: ^desktop.Render, user: rawptr) -> time.Duration {
	p := cast(^Stage_Probe)user
	s := &p.stage
	wait := p.inner.poll(r, p.inner.user)
	if s.ready && p.step == 0 {
		p.step = 1
		stage_live_upload(p, r)
	}
	if p.step == 1 && sync.atomic_load(&p.clear_preview) == 1 {
		p.step = 2
		if set_preview(s, r, nil) == .SUCCESS do sync.atomic_store(&p.preview_cleared, 1)
	}
	if p.step == 2 && sync.atomic_load(&p.clear_draws) == 1 {
		p.step = 3
		set_draws(s, nil)
		wait = p.inner.poll(r, p.inner.user) // renders the empty scene in this iteration
		stage_live_readback(p)
		sync.atomic_store(&p.draws_cleared, 1)
	}
	stage_live_readback(p)
	return wait
}

// Records what the close must prove, drops the draws and preview before the textures and meshes are
// destroyed, then closes the stage.
stage_live_close :: proc(r: ^desktop.Render, user: rawptr) {
	p := cast(^Stage_Probe)user
	s := &p.stage
	p.close_preview_view = s.images[1].imageView
	p.close_tex_view = p.tex.image.view
	set_draws(s, nil)
	if s.ready do set_preview(s, r, nil)
	destroy_texture(&s.gpu, &p.tex)
	destroy_mesh(&s.gpu, &p.mesh)
	p.inner.close(r, p.inner.user)
	p.closes += 1
	p.step = 0 // a reopened stage uploads again
}

// Main thread: one pump. Forcing a UI change makes the pump publish, which wakes the render thread.
stage_live_step :: proc(app: ^desktop.App) {
	bifrost.notify(&app.ui)
	_ = desktop.pump(app, stage_live_view, nil, 0)
	time.sleep(LIVE_SLEEP)
}

stage_live_drawn :: proc(center: u32) -> bool {
	r := int(center & 0xff)
	g := int((center >> 8) & 0xff)
	b := int((center >> 16) & 0xff)
	return abs(r - CLEAR_RGB[0]) > 1 || abs(g - CLEAR_RGB[1]) > 1 || abs(b - CLEAR_RGB[2]) > 1
}

// True once the latest readback has the wanted extent and its center pixel is not the clear color.
stage_live_at :: proc(p: ^Stage_Probe, width, height: u32) -> bool {
	return sync.atomic_load(&p.seen_extent) == u64(width) << 32 | u64(height) &&
	       stage_live_drawn(sync.atomic_load(&p.seen_center))
}

// Pumps until the stage shows width x height with a drawn center.
stage_live_wait_at :: proc(app: ^desktop.App, p: ^Stage_Probe, width, height: u32) -> bool {
	for _ in 0 ..< LIVE_STEPS {
		if stage_live_at(p, width, height) do return true
		stage_live_step(app)
	}
	return false
}

// One open-render-close cycle on the probe's stage. Returns the readback hash at width x height.
stage_live_session :: proc(t: ^testing.T, p: ^Stage_Probe, width, height: u32) -> (readback: u64, ok: bool) {
	sync.atomic_store(&p.seen_extent, 0) // a stale extent from the last session must not count
	sync.atomic_store(&p.uploaded, 0)
	hooks := desktop.Render_Hooks{user = p, poll = stage_live_poll, close = stage_live_close}
	app: desktop.App
	if !testing.expect_value(t, desktop.open_threaded(&app, STAGE_LIVE_WINDOW, hooks), vk.Result.SUCCESS) do return 0, false
	defer desktop.close(&app)
	ok = stage_live_wait_at(&app, p, width, height)
	testing.expect(t, ok)
	readback = sync.atomic_load(&p.seen_hash)
	return readback, ok
}

@(test)
stage_live_end_to_end :: proc(t: ^testing.T) {
	if !live_enabled() do return

	p: Stage_Probe
	p.inner = client(&p.stage)
	p.pixels = make([]u8, LIVE_MAX * LIVE_MAX * 4)
	defer delete(p.pixels)
	stage_live_fixture(&p)

	hooks := desktop.Render_Hooks{user = &p, poll = stage_live_poll, close = stage_live_close}
	app: desktop.App
	if !testing.expect_value(t, desktop.open_threaded(&app, STAGE_LIVE_WINDOW, hooks), vk.Result.SUCCESS) do return
	defer desktop.close(&app)

	bounds, _ := bounds_of(p.vertices)
	camera := frame_bounds(bounds, 0.8)

	// First size: the target is created, rendered and handed to Bifröst.
	request(&p.stage, 64, 48, camera)
	testing.expect(t, stage_live_wait_at(&app, &p, 64, 48))
	testing.expect_value(t, sync.atomic_load(&p.uploaded), 1)

	// Drop the real preview texture; Bifröst goes back to white.
	sync.atomic_store(&p.clear_preview, 1)
	for _ in 0 ..< LIVE_STEPS {
		if sync.atomic_load(&p.preview_cleared) == 1 do break
		stage_live_step(&app)
	}
	testing.expect_value(t, sync.atomic_load(&p.preview_cleared), 1)

	// Resize: a new target replaces the old one and renders at the new extent.
	request(&p.stage, 96, 64, camera)
	testing.expect(t, stage_live_wait_at(&app, &p, 96, 64))

	// Orbit at the same extent: the same target is re-rendered, so the readback hash must change.
	hash_before := sync.atomic_load(&p.seen_hash)
	orbit_cam := camera
	orbit(&orbit_cam, 0.4, 0.2)
	request(&p.stage, 96, 64, orbit_cam)
	changed := false
	for _ in 0 ..< LIVE_STEPS {
		if sync.atomic_load(&p.seen_hash) != hash_before {
			changed = true
			break
		}
		stage_live_step(&app)
	}
	testing.expect(t, changed)
	testing.expect(t, stage_live_wait_at(&app, &p, 96, 64))

	// No draws: the empty scene shows the clear color at the center, not the triangle.
	sync.atomic_store(&p.clear_draws, 1)
	for _ in 0 ..< LIVE_STEPS {
		if sync.atomic_load(&p.draws_cleared) == 1 do break
		stage_live_step(&app)
	}
	testing.expect_value(t, sync.atomic_load(&p.draws_cleared), 1)
	testing.expect(t, !stage_live_drawn(sync.atomic_load(&p.seen_center)))

	desktop.close(&app)
	testing.expect_value(t, p.closes, 1)
	testing.expect_value(t, sync.atomic_load(&p.failed), 0)
}

// Same Stage, two windows. The second session must render the same pixels, show the texture in the Preview
// slot.
@(test)
stage_live_reopen :: proc(t: ^testing.T) {
	if !live_enabled() do return

	p: Stage_Probe
	p.inner = client(&p.stage)
	p.pixels = make([]u8, LIVE_MAX * LIVE_MAX * 4)
	defer delete(p.pixels)
	stage_live_fixture(&p)

	bounds, _ := bounds_of(p.vertices)
	request(&p.stage, 64, 48, frame_bounds(bounds, 0.8))

	first, ok1 := stage_live_session(t, &p, 64, 48)
	testing.expect(t, ok1)
	testing.expect(t, p.close_preview_view != {} && p.close_preview_view == p.close_tex_view)

	second, ok2 := stage_live_session(t, &p, 64, 48)
	testing.expect(t, ok2)
	testing.expect_value(t, second, first)
	testing.expect_value(t, sync.atomic_load(&p.uploaded), 1)
	testing.expect(t, p.close_preview_view != {} && p.close_preview_view == p.close_tex_view)
	testing.expect_value(t, p.closes, 2)
	testing.expect_value(t, sync.atomic_load(&p.failed), 0)
}

// The two UI image descriptors (View and Preview) sample with the clamp sampler, so filtering at the image edge
// cannot pull from the opposite border. Needs VIEWPORT_GPU=1 for a device.
@(test)
stage_ui_descriptors_use_clamp_sampler :: proc(t: ^testing.T) {
	if !live_enabled() do return
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-sampler", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)

	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s)

	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	if !testing.expect(t, s.ready) do return
	testing.expect(t, s.renderer.sampler_clamp != {})
	testing.expect_value(t, s.images[0].sampler, s.renderer.sampler_clamp) // View after a render
	testing.expect_value(t, set_preview(&s, &r, nil), vk.Result.SUCCESS)
	testing.expect_value(t, r.images[1].sampler, s.renderer.sampler_clamp) // Preview
}

@(test)
stage_view_yield_before_start_and_close_reset :: proc(t: ^testing.T) {
	s: Stage
	view_yield(&s)
	testing.expect(t, s.view_yielded)
	close(&desktop.Render{}, &s)
	testing.expect(t, !s.view_yielded)
}

// Not ready (never started): reclaim must fail and stay yielded so caller cannot free a live texture.
@(test)
stage_view_reclaim_not_ready_before_first_poll_fails :: proc(t: ^testing.T) {
	s: Stage
	r: desktop.Render
	view_yield(&s)
	result := view_reclaim(&s, &r)
	testing.expect(t, result != .SUCCESS)
	testing.expect(t, s.view_yielded)
}

// Not ready (start failed): reclaim must fail and stay yielded.
@(test)
stage_view_reclaim_after_failed_start_fails :: proc(t: ^testing.T) {
	context.logger = log.nil_logger() // init failure is logged on purpose
	s: Stage
	r: desktop.Render
	view_yield(&s)
	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s) // start() fails (no device) but must not override ownership semantics
	testing.expect(t, s.attempted && !s.ready)
	testing.expect(t, s.view_yielded)
	result := view_reclaim(&s, &r)
	testing.expect(t, result != .SUCCESS)
	testing.expect(t, s.view_yielded)
	close(&r, &s)
}


// While yielded: View pixels/descriptor unchanged after request+poll, Preview still updates, reclaim restores and
// re-renders. Needs VIEWPORT_GPU=1.
@(test)
stage_yield_stops_view_and_reclaim_restores :: proc(t: ^testing.T) {
	if !live_enabled() do return
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-yield", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)

	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s)

	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	if !testing.expect(t, s.ready) do return

	// Render a real triangle so pixels are not just the clear colour.
	facing := [4]i16{0, 0, 32767, 0}
	verts := [3]Vertex{
		{position = {-1, -1, 0}, normal = facing, uv = {0, 0}, color = {255, 255, 255, 255}},
		{position = {1, -1, 0}, normal = facing, uv = {1, 0}, color = {255, 255, 255, 255}},
		{position = {0, 1, 0}, normal = facing, uv = {0.5, 1}, color = {255, 255, 255, 255}},
	}
	indices := [3]u16{0, 1, 2}
	mesh: Mesh
	if !testing.expect_value(t, upload_mesh(&s.gpu, &mesh, verts[:], indices[:]), vk.Result.SUCCESS) do return
	defer destroy_mesh(&s.gpu, &mesh)
	draws := [1]Draw{{mesh = &mesh}}
	set_draws(&s, draws[:])
	poll(&r, &s)
	testing.expect(t, !s.dirty)

	pixels :: 64 * 48 * 4
	before := make([]u8, pixels)
	defer delete(before)
	after := make([]u8, pixels)
	defer delete(after)
	testing.expect_value(t, download_image(&s.gpu, s.target.color, before), vk.Result.SUCCESS)
	view_desc := r.images[0]
	view_extent := s.target.color.extent

	view_yield(&s)
	// Request a different camera and poll: View must not change while yielded.
	orbit_cam := DEFAULT_CAMERA
	orbit(&orbit_cam, 0.7, 0.2)
	request(&s, 64, 48, orbit_cam)
	// request/set_draws still record state while yielded.
	testing.expect(t, s.req_pending)
	set_draws(&s, draws[:])
	poll(&r, &s)
	testing.expect(t, s.view_yielded)
	testing.expect(t, r.images[0].imageView == view_desc.imageView)
	testing.expect(t, r.images[0].sampler == view_desc.sampler)
	testing.expect_value(t, s.target.color.extent, view_extent)
	testing.expect_value(t, download_image(&s.gpu, s.target.color, after), vk.Result.SUCCESS)
	testing.expect(t, string(after) == string(before))

	// Preview still updates while yielded.
	testing.expect_value(t, set_preview(&s, &r, nil), vk.Result.SUCCESS)
	testing.expect(t, r.images[1].imageView == s.renderer.white.view)

	// A failed publish keeps the yield, so the borrower's image must stay alive. An empty slot list makes the publish fail.
	full := r.images
	r.images = r.images[:0]
	testing.expect(t, view_reclaim(&s, &r) != .SUCCESS)
	testing.expect(t, s.view_yielded)
	r.images = full
	// Reclaim republishes View and marks dirty; next poll re-renders.
	testing.expect_value(t, view_reclaim(&s, &r), vk.Result.SUCCESS)
	testing.expect(t, !s.view_yielded)
	testing.expect(t, s.dirty)
	poll(&r, &s)
	testing.expect(t, !s.dirty)
	testing.expect(t, r.images[0].imageView == s.target.color.view)
	testing.expect_value(t, download_image(&s.gpu, s.target.color, after), vk.Result.SUCCESS)
	testing.expect(t, string(after) != string(before))
}

// Reclaim after a latched render failure: clears failure and marks dirty so the next poll renders. Needs VIEWPORT_GPU=1.
@(test)
stage_reclaim_after_latched_failure_rerenders :: proc(t: ^testing.T) {
	if !live_enabled() do return
	context.logger = log.nil_logger() // the failed render is logged on purpose
	h: host.Host
	if !testing.expect_value(t, host.open(&h, "viewport-yield-recover", 64, 64, false), vk.Result.SUCCESS) do return
	defer host.close(&h)

	s: Stage
	r: desktop.Render
	r.destination = host.present_handles(&h)
	defer close(&r, &s)

	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	if !testing.expect(t, s.ready) do return

	// Force a latched render failure.
	bad := [1]Draw{{mesh = nil}}
	set_draws(&s, bad[:])
	poll(&r, &s)
	testing.expect(t, s.failure != .SUCCESS)

	view_yield(&s)
	testing.expect(t, s.failure != .SUCCESS) // still latched while yielded
	testing.expect_value(t, view_reclaim(&s, &r), vk.Result.SUCCESS)
	testing.expect(t, !s.view_yielded)
	testing.expect(t, s.failure == .SUCCESS) // reclaim clears latched failure
	testing.expect(t, s.dirty)

	// Fix draws and render after reclaim.
	facing := [4]i16{0, 0, 32767, 0}
	verts := [3]Vertex{
		{position = {-1, -1, 0}, normal = facing, uv = {0, 0}, color = {255, 255, 255, 255}},
		{position = {1, -1, 0}, normal = facing, uv = {1, 0}, color = {255, 255, 255, 255}},
		{position = {0, 1, 0}, normal = facing, uv = {0.5, 1}, color = {255, 255, 255, 255}},
	}
	indices := [3]u16{0, 1, 2}
	mesh: Mesh
	if !testing.expect_value(t, upload_mesh(&s.gpu, &mesh, verts[:], indices[:]), vk.Result.SUCCESS) do return
	defer destroy_mesh(&s.gpu, &mesh)
	draws := [1]Draw{{mesh = &mesh}}
	set_draws(&s, draws[:])
	request(&s, 64, 48, DEFAULT_CAMERA)
	poll(&r, &s)
	testing.expect(t, !s.dirty)
	testing.expect(t, s.failure == .SUCCESS)
	testing.expect(t, r.images[0].imageView == s.target.color.view)
}
