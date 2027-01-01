// Viewport stage: a 3D view rendered on the Bifröst render thread into an image Bifröst draws.
package viewport

import "core:log"
import "core:sync"
import "core:time"
import vk "vendor:vulkan"

import "shared:bifrost/desktop"

// One-based Bifröst image slots: ui.image(parent, u32(slot), ...).
Slot :: enum u32 {
	View    = 1,
	Preview = 2,
}

Stage :: struct {
	// Render thread only.
	gpu:          Context,
	renderer:     Renderer,
	target:       Target, // color is the View slot; replaced when the extent changes
	images:       [2]vk.DescriptorImageInfo, // storage behind Render.images
	draws:        []Draw,
	look:         Look, // render thread; set_look marks the stage dirty
	camera:       Camera, // last rendered
	attempted:    bool, // first init tried; init is never retried (see start)
	ready:        bool,
	dirty:        bool, // draws changed, or the last render failed
	failure:      vk.Result, // non-success stops rendering until the next request or set_draws
	view_yielded: bool, // Slot.View borrowed by another renderer; stage must not render/publish View

	// Optional host-owned binding. Nil bind_current keeps the default: the stage owns both descriptors.
	// When bound the caller preinitializes valid descriptors and assigns distinct one-based indices,
	// a nonzero lease generation and a pointer to the stable current generation.
	bind_view, bind_preview: u32, // distinct one-based indices into the host Render.images slice
	bind_generation: u64, // nonzero lease; must equal bind_current^ to publish
	bind_current: ^u64, // stable host generation; nil disables the binding

	// Any thread, under mutex.
	mutex:       sync.Mutex,
	req_width:   u32,
	req_height:  u32,
	req_camera:  Camera,
	req_pending: bool, // a request has arrived since the render thread last looked
}

// Any thread. Only stores the latest request (last one wins) and never blocks on the GPU.
// The camera is sanitized here, so a NaN field cannot re-render on every poll.
// Publishing a frame afterwards wakes the render thread.
request :: proc(s: ^Stage, width, height: u32, camera: Camera) {
	sync.mutex_lock(&s.mutex)
	s.req_width, s.req_height, s.req_camera = width, height, sanitize(camera)
	s.req_pending = true
	sync.mutex_unlock(&s.mutex)
}

@(private) take :: proc(s: ^Stage) -> (width, height: u32, camera: Camera, fresh: bool) {
	sync.mutex_lock(&s.mutex)
	defer sync.mutex_unlock(&s.mutex)
	fresh, s.req_pending = s.req_pending, false
	return s.req_width, s.req_height, s.req_camera, fresh
}

// Render thread. The slice and the meshes and textures it names stay borrowed until the next set_draws or close.
// Clears failure, so the new draws render without a new request.
set_draws :: proc(s: ^Stage, draws: []Draw) {
	s.draws, s.dirty, s.failure = draws, true, .SUCCESS
}

// Render thread. Gives Slot.View ownership to another renderer. While yielded the stage must not render or
// publish View; request/set_draws still record state and Preview keeps working.
// Default: the stage owns r.images (the two-slot slice) for the window lifetime; yield only stops updates to Slot.View.
// Caller must have polled the stage and seen s.ready before any hand-off or publication.
view_yield :: proc(s: ^Stage) { s.view_yielded = true }

// Validate both slots before touching even a same-size target.
@(private) binding_valid :: proc(s: ^Stage, r: ^desktop.Render) -> bool {
	if s.bind_current == nil do return true
	return s.bind_generation != 0 && s.bind_current^ == s.bind_generation &&
	       s.bind_view != s.bind_preview && 0 < s.bind_view && int(s.bind_view) <= len(r.images) &&
	       0 < s.bind_preview && int(s.bind_preview) <= len(r.images)
}

@(private) publish :: proc(s: ^Stage, r: ^desktop.Render, slot: Slot, image: vk.DescriptorImageInfo) -> vk.Result {
	if s.bind_current == nil do return desktop.render_set_image(r, u32(slot), image)
	if !binding_valid(s, r) do return .ERROR_INITIALIZATION_FAILED
	index := s.bind_view if slot == .View else s.bind_preview
	return desktop.render_set_image(r, index, image)
}

// Render thread. Republishes the stage's View image (current target, or white when none) then clears yield and
// marks dirty so the next poll renders. On failure stays yielded and returns the result.
// Caller must have polled the stage and seen s.ready before any hand-off or publication.
view_reclaim :: proc(s: ^Stage, r: ^desktop.Render) -> vk.Result {
	if !s.view_yielded do return .SUCCESS
	if !s.ready do return .ERROR_INITIALIZATION_FAILED // no View was published to replace the borrower's descriptor
	image := s.target.color if s.target.color.view != {} else s.renderer.white
	publish(s, r, .View, image_info(image, s.renderer.sampler_clamp)) or_return
	s.view_yielded, s.dirty, s.failure = false, true, .SUCCESS
	return .SUCCESS
}

// Render thread. Switches between Basic and Portrait and re-renders the View slot on the next poll.
// A different look clears a latched failure, as set_draws does; the same look changes nothing.
set_look :: proc(s: ^Stage, look: Look) {
	if s.look == look do return
	s.look, s.dirty, s.failure = look, true, .SUCCESS
}

// Render thread. nil shows white. Returns .SUCCESS only when the Preview slot names the new view; only then
// may the old texture be destroyed (the frame that might sample it has completed). On any other result the
// slot may still name the old texture, so keep it alive.
set_preview :: proc(s: ^Stage, r: ^desktop.Render, t: ^Texture) -> vk.Result {
	if !s.ready do return .ERROR_INITIALIZATION_FAILED
	image := s.renderer.white if t == nil else t.image
	return publish(s, r, .Preview, image_info(image, s.renderer.sampler_clamp))
}

// Render thread poll. Returns 0: the render thread sleeps until a request or a completion wakes it.
poll :: proc(r: ^desktop.Render, user: rawptr) -> time.Duration {
	s := cast(^Stage)user
	if !s.ready && !s.attempted do start(s, r)
	if s.view_yielded do return 0
	width, height, camera, fresh := take(s)
	if !s.ready || width == 0 || height == 0 do return 0
	if !fresh && s.failure != .SUCCESS do return 0

	extent := vk.Extent2D{width, height}
	if !s.dirty && extent == s.target.color.extent && camera == s.camera do return 0

	s.failure = .SUCCESS
	if result := render_request(s, r, extent, camera); result != .SUCCESS {
		s.failure, s.dirty = result, true
		log.errorf("viewport: render %dx%d failed: %v", extent.width, extent.height, result)
		return 0
	}
	s.camera, s.dirty = camera, false
	desktop.render_redraw(r)
	return 0
}

// Render thread, first poll: creates the GPU objects and, by default, publishes the View and Preview slots to Bifröst.
// Runs once. Failure is permanent for this stage: Bifröst may already have built its renderer without
// images, and assigning r.images later cannot create their descriptors.
// Yield is remembered across start: by default the stage owns r.images for the window lifetime and always
// publishes it; yield only stops View render/publish until reclaim. Bound stages never overwrite the host slice.
@(private) start :: proc(s: ^Stage, r: ^desktop.Render) {
	s.attempted = true
	result := context_init(&s.gpu, r.destination, STAGING_SIZE)
	if result == .SUCCESS do result = renderer_init(&s.gpu, &s.renderer)
	if result != .SUCCESS {
		context_destroy(&s.gpu)
		s.failure = result
		log.errorf("viewport: init failed: %v", result)
		return
	}
	// Default: the stage owns r.images and publishes white before Bifröst creates its renderer
	// on the first draw, which reads these images. Bound: the host slice stays intact.
	if s.bind_current == nil {
		white := image_info(s.renderer.white, s.renderer.sampler_clamp)
		s.images = {white, white}
		// Set before Bifröst creates its renderer on the first draw, which reads these images.
		// Stage owns r.images; yield only stops updates to Slot.View.
		r.images = s.images[:]
	}
	s.ready = true
}

// A new extent gets a new target. The old one is destroyed only after Bifröst stops sampling it.
@(private) render_request :: proc(s: ^Stage, r: ^desktop.Render, extent: vk.Extent2D, camera: Camera) -> (result: vk.Result) {
	if !binding_valid(s, r) do return .ERROR_INITIALIZATION_FAILED
	if extent == s.target.color.extent do return draw_target(s, &s.target, extent, camera)
	next: Target
	defer if result != .SUCCESS do target_destroy(&s.gpu, &next)
	target_init(&s.gpu, &s.renderer, &next, extent.width, extent.height) or_return
	draw_target(s, &next, extent, camera) or_return
	// Waits for the frame that samples the old target before swapping the descriptor.
	publish(s, r, .View, image_info(next.color, s.renderer.sampler_clamp)) or_return
	target_destroy(&s.gpu, &s.target)
	s.target = next
	return .SUCCESS
}

@(private) draw_target :: proc(s: ^Stage, t: ^Target, extent: vk.Extent2D, camera: Camera) -> vk.Result {
	return render(&s.gpu, &s.renderer, t, view_projection(camera, f32(extent.width) / f32(extent.height)), s.draws, look = s.look)
}

// Render thread, at shutdown after the queue is idle. Safe if the stage never became ready.
// Leaves the mutex-guarded fields alone: other threads may still call request. Resets the render-thread
// state so the same Stage can be opened again; the latest request is kept.
// The caller's meshes, textures and draws are gone with the device, so it must set_draws again after reopening.
close :: proc(r: ^desktop.Render, user: rawptr) {
	s := cast(^Stage)user
	target_destroy(&s.gpu, &s.target)
	renderer_destroy(&s.gpu, &s.renderer)
	context_destroy(&s.gpu)
	// Default: the stage owns r.images and clears them. Bound: the host slice stays intact;
	// the host retires both descriptors and stops readers before closing or reassigning the generation.
	if s.bind_current == nil {
		r.images, s.images = nil, {}
	}
	s.draws, s.camera = nil, {}
	s.attempted, s.ready, s.dirty, s.failure, s.view_yielded = false, false, true, .SUCCESS, false
}

// Hooks for desktop.open_threaded. An app with its own hooks calls poll and close from them instead.
client :: proc(s: ^Stage) -> desktop.Render_Hooks {
	return {user = s, poll = poll, close = close}
}
