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
		binding_image(11, 12), binding_image(13, 14), binding_image(15, 16), binding_image(17, 18),
	}
	r: desktop.Render
	r.images = host_images[:]
	before := host_images
	gen_a, gen_b := u64(7), u64(9)
	a := Stage{bind_view = 1, bind_preview = 2, bind_generation = gen_a, bind_current = &gen_a}
	b := Stage{bind_view = 3, bind_preview = 4, bind_generation = gen_b, bind_current = &gen_b}
	view_a, preview_b := binding_image(21, 22), binding_image(23, 24)
	preview_a, view_b := binding_image(25, 26), binding_image(27, 28)
	for c in ([]struct {
		s: ^Stage,
		slot: Slot,
		img: vk.DescriptorImageInfo,
		want: [4]vk.DescriptorImageInfo,
	}{
		{&a, .View, view_a, {view_a, before[1], before[2], before[3]}},
		{&b, .Preview, preview_b, {view_a, before[1], before[2], preview_b}},
		{&a, .Preview, preview_a, {view_a, preview_a, before[2], preview_b}},
		{&b, .View, view_b, {view_a, preview_a, view_b, preview_b}},
	}) {
		testing.expect_value(t, publish(c.s, &r, c.slot, c.img), vk.Result.SUCCESS)
		for i in 0 ..< 4 do testing.expect_value(t, r.images[i], c.want[i])
	}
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
	testing.expect_value(
		t,
		render_request(&s, &r, s.target.color.extent, DEFAULT_CAMERA),
		vk.Result.ERROR_INITIALIZATION_FAILED,
	)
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

	for c in ([]struct {
		indices:    [2]u32,
		slot:       Slot,
		render_bad: bool,
	}{
		{{0, 2}, .View, false}, {{1, 0}, .Preview, false}, {{1, 1}, .View, false},
		{{1, 1}, .Preview, false}, {{1, 9}, .Preview, true},
	}) {
		s.bind_view, s.bind_preview = c.indices[0], c.indices[1]
		if c.render_bad {
			testing.expect_value(
				t,
				render_request(&s, &r, s.target.color.extent, DEFAULT_CAMERA),
				vk.Result.ERROR_INITIALIZATION_FAILED,
			)
		}
		testing.expect_value(t, publish(&s, &r, c.slot, next), vk.Result.ERROR_INITIALIZATION_FAILED)
	}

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
