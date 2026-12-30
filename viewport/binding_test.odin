package viewport

import "core:testing"
import vk "vendor:vulkan"
import "bifrost:desktop"

// Headless host binding: a zero Render never reaches Vulkan. render_set_image only
// validates the index and the descriptor, then stores it, so fake nonzero handles stay safe.

@(private)
binding_image :: proc(sampler: vk.Sampler, view: vk.ImageView) -> vk.DescriptorImageInfo {
	return {sampler, view, .SHADER_READ_ONLY_OPTIMAL}
}

// Two bound stages share one host slice with distinct index pairs. Each publication
// lands on its own slot and leaves the other three alone.
@(test)
binding_two_stages_route_to_own_indices :: proc(t: ^testing.T) {
	host_images := [4]vk.DescriptorImageInfo{
		binding_image(11, 12),
		binding_image(13, 14),
		binding_image(15, 16),
		binding_image(17, 18),
	}
	r: desktop.Render
	r.images = host_images[:]
	before := host_images

	gen_a: u64 = 7
	a: Stage
	a.bind_view, a.bind_preview = 1, 2
	a.bind_generation, a.bind_current = gen_a, &gen_a

	gen_b: u64 = 9
	b: Stage
	b.bind_view, b.bind_preview = 3, 4
	b.bind_generation, b.bind_current = gen_b, &gen_b

	view_a := binding_image(21, 22)
	testing.expect_value(t, publish(&a, &r, .View, view_a), vk.Result.SUCCESS)
	testing.expect_value(t, r.images[0], view_a)
	testing.expect_value(t, r.images[1], before[1])
	testing.expect_value(t, r.images[2], before[2])
	testing.expect_value(t, r.images[3], before[3])

	preview_b := binding_image(23, 24)
	testing.expect_value(t, publish(&b, &r, .Preview, preview_b), vk.Result.SUCCESS)
	testing.expect_value(t, r.images[3], preview_b)
	testing.expect_value(t, r.images[0], view_a)
	testing.expect_value(t, r.images[1], before[1])
	testing.expect_value(t, r.images[2], before[2])

	preview_a := binding_image(25, 26)
	testing.expect_value(t, publish(&a, &r, .Preview, preview_a), vk.Result.SUCCESS)
	testing.expect_value(t, r.images[1], preview_a)

	view_b := binding_image(27, 28)
	testing.expect_value(t, publish(&b, &r, .View, view_b), vk.Result.SUCCESS)
	testing.expect_value(t, r.images[2], view_b)
}

// A lease the host has moved on no longer publishes. The slots keep their old
// descriptors, so a reader never sees a half-reassigned generation.
@(test)
binding_stale_lease_rejected :: proc(t: ^testing.T) {
	host_images := [2]vk.DescriptorImageInfo{binding_image(31, 32), binding_image(33, 34)}
	r: desktop.Render
	r.images = host_images[:]
	before := host_images

	current: u64 = 5
	s: Stage
	s.bind_view, s.bind_preview = 1, 2
	s.bind_generation, s.bind_current = current, &current

	fresh := binding_image(35, 36)
	testing.expect_value(t, publish(&s, &r, .View, fresh), vk.Result.SUCCESS)
	testing.expect_value(t, r.images[0], fresh)

	current = 6 // host reassigned the generation; the stage lease is stale
	testing.expect_value(t, render_request(&s, &r, s.target.color.extent, DEFAULT_CAMERA), vk.Result.ERROR_INITIALIZATION_FAILED)
	stale := binding_image(37, 38)
	testing.expect_value(t, publish(&s, &r, .View, stale), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, publish(&s, &r, .Preview, stale), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, r.images[0], fresh)
	testing.expect_value(t, r.images[1], before[1])

	s.bind_generation = 0 // a zero lease never publishes, even when it matches
	current = 0
	testing.expect_value(t, publish(&s, &r, .View, stale), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, r.images[0], fresh)
}

// Zero, equal and out-of-range indices fail before any store. The host slice is untouched.
@(test)
binding_invalid_indices_rejected :: proc(t: ^testing.T) {
	host_images := [2]vk.DescriptorImageInfo{binding_image(41, 42), binding_image(43, 44)}
	r: desktop.Render
	r.images = host_images[:]
	next := binding_image(45, 46)

	current: u64 = 1
	s: Stage
	s.bind_generation, s.bind_current = current, &current

	s.bind_view, s.bind_preview = 0, 2
	testing.expect_value(t, publish(&s, &r, .View, next), vk.Result.ERROR_INITIALIZATION_FAILED)

	s.bind_view, s.bind_preview = 1, 0
	testing.expect_value(t, publish(&s, &r, .Preview, next), vk.Result.ERROR_INITIALIZATION_FAILED)

	s.bind_view, s.bind_preview = 1, 1
	testing.expect_value(t, publish(&s, &r, .View, next), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, publish(&s, &r, .Preview, next), vk.Result.ERROR_INITIALIZATION_FAILED)

	s.bind_view, s.bind_preview = 1, 9 // an invalid preview also blocks drawing to the paired view
	testing.expect_value(t, render_request(&s, &r, s.target.color.extent, DEFAULT_CAMERA), vk.Result.ERROR_INITIALIZATION_FAILED)
	testing.expect_value(t, publish(&s, &r, .Preview, next), vk.Result.ERROR_INITIALIZATION_FAILED)

	testing.expect_value(t, len(r.images), 2)
	testing.expect_value(t, r.images[0], host_images[0])
	testing.expect_value(t, r.images[1], host_images[1])
}

// Closing a bound stage leaves the host slice in place. The host retires both
// descriptors and stops readers itself; the stage never clears what it does not own.
@(test)
binding_close_preserves_host_slice :: proc(t: ^testing.T) {
	host_images := [2]vk.DescriptorImageInfo{binding_image(51, 52), binding_image(53, 54)}
	r: desktop.Render
	r.images = host_images[:]

	current: u64 = 3
	s: Stage
	s.bind_view, s.bind_preview = 1, 2
	s.bind_generation, s.bind_current = current, &current

	close(&r, &s)
	testing.expect_value(t, len(r.images), 2)
	testing.expect_value(t, r.images[0], host_images[0])
	testing.expect_value(t, r.images[1], host_images[1])
	testing.expect(t, s.bind_current == &current)
	testing.expect_value(t, s.bind_generation, u64(3))
}
