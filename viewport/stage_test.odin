package viewport

import "core:math"
import "core:slice"
import "core:testing"
@(require) import "core:hash"
@(require) import "core:log"
@(require) import "core:sync"
@(require) import "core:time"
@(require) import vk "vendor:vulkan"
@(require) import "bifrost:."
import "bifrost:host"
@(require) import "bifrost:desktop"

STAGE_PIXELS :: 64 * 48 * 4
LIVE_STEPS :: 1000
LIVE_SLEEP :: 5 * time.Millisecond
STAGE_LIVE_WINDOW :: desktop.Options{title = "viewport live", width = 240, height = 160, hidden = true}

@(private = "file")
draws_poll :: proc(r: ^desktop.Render, s: ^Stage, d: []Draw) {
	set_draws(s, d)
	poll(r, s)
}

@(private = "file")
req_poll :: proc(r: ^desktop.Render, s: ^Stage, w, h: u32, cam := DEFAULT_CAMERA) {
	request(s, w, h, cam)
	poll(r, s)
}

@(private = "file")
px_match :: proc(t: ^testing.T, s: ^Stage, img: Image, want, buf: []u8, eq := true) {
	testing.expect_value(t, download_image(&s.gpu, img, buf), vk.Result.SUCCESS)
	testing.expect(t, slice.equal(want, buf) == eq)
}

@(test)
stage_cpu_lifecycle :: proc(t: ^testing.T) {
	context.logger = log.nil_logger()
	s: Stage
	r: desktop.Render
	cam := DEFAULT_CAMERA
	cam.yaw = 1
	request(&s, 10, 20, DEFAULT_CAMERA)
	request(&s, 30, 40, cam)
	w, h, got, fresh := take(&s)
	_, _, _, again := take(&s)
	testing.expect(t, w == 30 && h == 40 && got == cam && fresh && !again)
	bad := DEFAULT_CAMERA
	bad.yaw = math.nan_f32()
	request(&s, 8, 8, bad)
	_, _, c1, f1 := take(&s)
	request(&s, 8, 8, bad)
	_, _, c2, _ := take(&s)
	testing.expect(t, f1 && c1 == sanitize(bad) && c1.yaw == 0 && c2 == c1)
	s.failure = .ERROR_DEVICE_LOST
	draws: [1]Draw
	set_draws(&s, draws[:])
	testing.expect(t, s.failure == .SUCCESS && s.dirty && len(s.draws) == 1)

	s = {}
	view_yield(&s)
	testing.expect(t, s.view_yielded && view_reclaim(&s, &r) != .SUCCESS && s.view_yielded)
	req_poll(&r, &s, 64, 48)
	testing.expect(t, s.attempted && !s.ready && s.failure != .SUCCESS && r.images == nil)
	testing.expect(t, view_reclaim(&s, &r) != .SUCCESS && s.view_yielded)
	s.failure = .ERROR_DEVICE_LOST
	request(&s, 128, 96, DEFAULT_CAMERA)
	testing.expect(t, poll(&r, &s) == 0 && !s.ready && s.failure == .ERROR_DEVICE_LOST && r.images == nil)
	close(&r, &s)
	testing.expect(t, !s.attempted && !s.ready && !s.view_yielded && s.failure == .SUCCESS)
	testing.expect(t, s.camera == Camera{} && s.req_width == 128 && r.images == nil)
	s.failure = .ERROR_DEVICE_LOST
	poll(&r, &s)
	testing.expect(t, s.attempted && s.failure == .ERROR_INITIALIZATION_FAILED)
	close(&r, &s)
}

@(test)
stage_gpu_lifecycle :: proc(t: ^testing.T) {
	if !live_enabled() do return
	h: host.Host
	s: Stage
	r: desktop.Render
	if !testing.expect_value(t, host.open(&h, "viewport-stage", 64, 64, false), vk.Result.SUCCESS) do return
	r.destination = host.present_handles(&h)
	req_poll(&r, &s, 64, 48)
	defer {
		close(&r, &s)
		host.close(&h)
	}
	if !testing.expect(t, s.ready) do return
	prev_log, full := context.logger, r.images
	buf := make([]u8, STAGE_PIXELS * 2)
	defer delete(buf)
	buf_a, buf_b := buf[:STAGE_PIXELS], buf[STAGE_PIXELS:]
	testing.expect(t, s.renderer.sampler_clamp != {} && s.images[0].sampler == s.renderer.sampler_clamp)
	testing.expect_value(t, set_preview(&s, &r, nil), vk.Result.SUCCESS)
	testing.expect_value(t, r.images[1].sampler, s.renderer.sampler_clamp)
	facing := [4]i16{0, 0, 32767, 0}
	verts := [3]Vertex{
		{position = {-1, -1, 0}, normal = facing, uv = {0, 0}, color = {255, 255, 255, 255}},
		{position = {1, -1, 0}, normal = facing, uv = {1, 0}, color = {255, 255, 255, 255}},
		{position = {0, 1, 0}, normal = facing, uv = {0.5, 1}, color = {255, 255, 255, 255}},
	}
	mesh: Mesh
	if !testing.expect_value(t, upload_mesh(&s.gpu, &mesh, verts[:], {0, 1, 2}), vk.Result.SUCCESS) do return
	defer destroy_mesh(&s.gpu, &mesh)
	draws := [1]Draw{{mesh = &mesh}}
	draws_poll(&r, &s, draws[:])
	testing.expect_value(t, download_image(&s.gpu, s.target.color, buf_a), vk.Result.SUCCESS)
	old, view_desc := s.target.color, r.images[0]
	context.logger = log.nil_logger()
	r.images = r.images[:0]
	req_poll(&r, &s, 96, 64)
	testing.expect(t, s.failure != .SUCCESS && s.target.color.extent == vk.Extent2D{64, 48})
	testing.expect(t, s.images[0].imageView == old.view)
	px_match(t, &s, s.target.color, buf_a, buf_b)
	r.images = full
	req_poll(&r, &s, 96, 64)
	testing.expect(t, s.failure == .SUCCESS && s.target.color.extent == vk.Extent2D{96, 64})
	testing.expect(t, s.images[0].imageView == s.target.color.view && s.images[0].imageView != old.view)
	req_poll(&r, &s, 64, 48)
	view_desc = r.images[0]
	context.logger = prev_log
	set_look(&s, .Basic)
	testing.expect(t, !s.dirty)
	set_look(&s, .Portrait)
	testing.expect(t, s.dirty)
	poll(&r, &s)
	testing.expect(t, !s.dirty)
	px_match(t, &s, s.target.color, buf_a, buf_b, false)
	ref: Target
	if testing.expect_value(t, target_init(&s.gpu, &s.renderer, &ref, 64, 48), vk.Result.SUCCESS) {
		defer target_destroy(&s.gpu, &ref)
		vp := view_projection(DEFAULT_CAMERA, f32(64) / f32(48))
		testing.expect_value(t, render(&s.gpu, &s.renderer, &ref, vp, draws[:], look = .Portrait), vk.Result.SUCCESS)
		ref_buf := make([]u8, STAGE_PIXELS)
		defer delete(ref_buf)
		px_match(t, &s, ref.color, buf_b, ref_buf)
	}
	set_look(&s, .Basic)
	poll(&r, &s)
	px_match(t, &s, s.target.color, buf_a, buf_b)
	view_yield(&s)
	orbit_cam := DEFAULT_CAMERA
	orbit(&orbit_cam, 0.7, 0.2)
	request(&s, 64, 48, orbit_cam)
	testing.expect(t, s.req_pending)
	draws_poll(&r, &s, draws[:])
	testing.expect(t, s.view_yielded && r.images[0].imageView == view_desc.imageView)
	testing.expect(t, r.images[0].sampler == view_desc.sampler)
	px_match(t, &s, s.target.color, buf_a, buf_b)
	testing.expect_value(t, set_preview(&s, &r, nil), vk.Result.SUCCESS)
	testing.expect(t, r.images[1].imageView == s.renderer.white.view)
	r.images = r.images[:0]
	testing.expect(t, view_reclaim(&s, &r) != .SUCCESS && s.view_yielded)
	r.images = full
	testing.expect(t, view_reclaim(&s, &r) == .SUCCESS && !s.view_yielded && s.dirty)
	poll(&r, &s)
	testing.expect(t, !s.dirty && r.images[0].imageView == s.target.color.view)
	px_match(t, &s, s.target.color, buf_a, buf_b, false)
	context.logger = log.nil_logger()
	defer { context.logger = prev_log }
	too_many := make([]Draw, MAX_DRAWS + 1)
	defer delete(too_many)
	for &d in too_many do d = Draw{mesh = &mesh}
	draws_poll(&r, &s, too_many)
	latched := s.failure
	poll(&r, &s)
	testing.expect(t, latched != .SUCCESS && s.failure == latched && s.dirty)
	s.draws = too_many[:1]
	set_look(&s, .Portrait)
	testing.expect(t, s.failure == .SUCCESS && s.dirty)
	poll(&r, &s)
	testing.expect(t, s.failure == .SUCCESS && !s.dirty)
	draws_poll(&r, &s, too_many)
	set_look(&s, .Portrait)
	poll(&r, &s)
	testing.expect(t, s.failure != .SUCCESS)
	bad := [1]Draw{{mesh = nil}}
	draws_poll(&r, &s, bad[:])
	view_yield(&s)
	testing.expect(t, s.failure != .SUCCESS && view_reclaim(&s, &r) == .SUCCESS)
	testing.expect(t, !s.view_yielded && s.dirty && s.failure == .SUCCESS)
	set_draws(&s, draws[:])
	req_poll(&r, &s, 64, 48)
	testing.expect(t, !s.dirty && s.failure == .SUCCESS && r.images[0].imageView == s.target.color.view)
}

Stage_Probe :: struct {
	stage:                              Stage,
	inner:                              desktop.Render_Hooks,
	mesh:                               Mesh,
	tex:                                Texture,
	draws:                              [1]Draw,
	pixels:                             []u8,
	verts:                              [3]Vertex,
	indices:                            [6]u16,
	rgba:                               [4 * 4 * 4]u8,
	step, closes, failed, uploaded:     int,
	preview_cleared, draws_cleared:     int,
	clear_preview, clear_draws:         int,
	close_preview_view, close_tex_view: vk.ImageView,
	seen_extent, seen_hash:             u64,
	seen_center:                        u32,
}

stage_live_view :: proc(root: bifrost.Element, _: rawptr) {
	bifrost.image(root, 1, {grow = 1})
	bifrost.image(root, 2, {grow = 1})
}

stage_live_drawn :: proc(c: u32) -> bool {
	return abs(int(c & 0xff) - 15) > 1 || abs(int((c >> 8) & 0xff) - 18) > 1 || abs(int((c >> 16) & 0xff) - 23) > 1
}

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
		res := upload_mesh(&s.gpu, &p.mesh, p.verts[:], p.indices[:])
		if res == .SUCCESS do res, _ = upload_rgba(&s.gpu, &p.tex, 4, 4, p.rgba[:])
		if res == .SUCCESS {
			p.draws[0] = Draw{mesh = &p.mesh, texture = &p.tex}
			set_draws(s, p.draws[:])
			res = set_preview(s, r, &p.tex)
		}
		if res == .SUCCESS do sync.atomic_store(&p.uploaded, 1)
		else do sync.atomic_add(&p.failed, 1)
	}
	if p.step == 1 && sync.atomic_load(&p.clear_preview) == 1 {
		p.step = 2
		if set_preview(s, r, nil) == .SUCCESS do sync.atomic_store(&p.preview_cleared, 1)
	}
	if p.step == 2 && sync.atomic_load(&p.clear_draws) == 1 {
		p.step = 3
		set_draws(s, nil)
		wait = p.inner.poll(r, p.inner.user)
		stage_live_readback(p)
		sync.atomic_store(&p.draws_cleared, 1)
	}
	stage_live_readback(p)
	return wait
}

stage_live_close :: proc(r: ^desktop.Render, user: rawptr) {
	p := cast(^Stage_Probe)user
	s := &p.stage
	p.close_preview_view, p.close_tex_view = s.images[1].imageView, p.tex.image.view
	set_draws(s, nil)
	if s.ready do set_preview(s, r, nil)
	destroy_texture(&s.gpu, &p.tex)
	destroy_mesh(&s.gpu, &p.mesh)
	p.inner.close(r, p.inner.user)
	p.closes += 1
	p.step = 0
}

stage_live_wait :: proc(app: ^desktop.App, p: ^Stage_Probe, w, h: u32, flag: ^int = nil, diff: u64 = 0) -> bool {
	want := u64(w) << 32 | u64(h)
	for _ in 0 ..< LIVE_STEPS {
		done: bool
		if flag != nil do done = sync.atomic_load(flag) == 1
		else if diff != 0 do done = sync.atomic_load(&p.seen_hash) != diff
		else do done = sync.atomic_load(&p.seen_extent) == want && stage_live_drawn(sync.atomic_load(&p.seen_center))
		if done do return true
		bifrost.notify(&app.ui)
		_ = desktop.pump(app, stage_live_view, nil, 0)
		time.sleep(LIVE_SLEEP)
	}
	return false
}

@(test)
stage_live_end_to_end_and_reopen :: proc(t: ^testing.T) {
	if !live_enabled() do return
	p := Stage_Probe{
		pixels = make([]u8, 128 * 128 * 4),
		verts = {{position = {-1, -1, 0}}, {position = {1, -1, 0}, uv = {1, 0}}, {position = {0, 1, 0}, uv = {0.5, 1}}},
		indices = {0, 1, 2, 0, 2, 1},
	}
	p.inner = client(&p.stage)
	for &b, i in p.rgba do b = u8((i * 7 + 3) & 0xff)
	defer delete(p.pixels)
	bounds, _ := bounds_of(p.verts[:])
	camera := frame_bounds(bounds, 0.8)
	hooks := desktop.Render_Hooks{user = &p, poll = stage_live_poll, close = stage_live_close}

	app: desktop.App
	if !testing.expect_value(t, desktop.open_threaded(&app, STAGE_LIVE_WINDOW, hooks), vk.Result.SUCCESS) do return
	request(&p.stage, 64, 48, camera)
	testing.expect(t, stage_live_wait(&app, &p, 64, 48) && sync.atomic_load(&p.uploaded) == 1)
	sync.atomic_store(&p.clear_preview, 1)
	testing.expect(t, stage_live_wait(&app, &p, 0, 0, &p.preview_cleared))
	request(&p.stage, 96, 64, camera)
	testing.expect(t, stage_live_wait(&app, &p, 96, 64))
	hash_before, orbit_cam := sync.atomic_load(&p.seen_hash), camera
	orbit(&orbit_cam, 0.4, 0.2)
	request(&p.stage, 96, 64, orbit_cam)
	testing.expect(t, stage_live_wait(&app, &p, 0, 0, nil, hash_before) && stage_live_wait(&app, &p, 96, 64))
	sync.atomic_store(&p.clear_draws, 1)
	cleared := stage_live_wait(&app, &p, 0, 0, &p.draws_cleared)
	testing.expect(t, cleared && !stage_live_drawn(sync.atomic_load(&p.seen_center)))
	desktop.close(&app)
	sync.atomic_store(&p.clear_preview, 0)
	sync.atomic_store(&p.clear_draws, 0)
	request(&p.stage, 64, 48, camera)
	hashes: [2]u64
	for i in 0 ..< 2 {
		sync.atomic_store(&p.seen_extent, 0)
		sync.atomic_store(&p.uploaded, 0)
		reopen: desktop.App
		if !testing.expect_value(t, desktop.open_threaded(&reopen, STAGE_LIVE_WINDOW, hooks), vk.Result.SUCCESS) do return
		ok := stage_live_wait(&reopen, &p, 64, 48)
		hashes[i] = sync.atomic_load(&p.seen_hash)
		desktop.close(&reopen)
		testing.expect(t, ok && sync.atomic_load(&p.uploaded) == 1)
		testing.expect(t, p.close_preview_view != {} && p.close_preview_view == p.close_tex_view)
	}
	testing.expect(t, hashes[1] == hashes[0] && p.closes == 3 && sync.atomic_load(&p.failed) == 0)
}
