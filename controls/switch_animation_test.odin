#+build !js
package controls

import bf "bifrost:."
import "bifrost:scene"
import "core:testing"
import "core:time"
import "../core"
import "../testutil"

@(test)
animated_switch_paints_motion_reverses_finishes_and_keeps_input :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	value := false
	hits := testutil.Hits{}
	duration := 160 * time.Millisecond
	build :: proc(gui: ^bf.UI, value: ^bool, hits: ^testutil.Hits, at: time.Tick, duration: time.Duration) {
		page := test_page(gui)
		gui.frame_time = at
		animated_switch(page, core.dark_theme(), 7, "Animated", value, {on_click = testutil.hit, user = hits}, duration)
		bf.finish(gui)
	}
	start: time.Tick
	build(&gui, &value, &hits, start, duration)
	initial := switch_knob_x(gui.quads)
	testutil.click(&gui, 7)
	testing.expect(t, value && hits == testutil.Hits{1, 7}, "switch updates its value and callback")
	build(&gui, &value, &hits, time.tick_add(start, 10*time.Millisecond), duration)
	build(&gui, &value, &hits, time.tick_add(start, 90*time.Millisecond), duration)
	mid := switch_knob_x(gui.quads)
	testing.expect(t, mid == initial + 12.25 && gui.dirty, "cubic ease-out covers 7/8 of the 14-unit travel at halfway")
	testutil.click(&gui, 7)
	build(&gui, &value, &hits, time.tick_add(start, 100*time.Millisecond), duration)
	build(&gui, &value, &hits, time.tick_add(start, 150*time.Millisecond), duration)
	reversed := switch_knob_x(gui.quads)
	testing.expect(t, reversed < mid, "knob reverses from its current position")
	build(&gui, &value, &hits, time.tick_add(start, 300*time.Millisecond), duration)
	finished := switch_knob_x(gui.quads)
	testing.expect_value(t, finished, initial)
	testing.expect(t, !gui.dirty && hits == testutil.Hits{2, 7}, "finished switch is idle and both clicks fired")

	value = true
	build(&gui, &value, &hits, time.tick_add(start, time.Second), 0)
	testing.expect_value(t, switch_knob_x(gui.quads), initial + 14)
	testing.expect(t, !gui.dirty)
}

@(private) switch_knob_x :: proc(quads: []scene.Quad) -> f32 {
	for q in quads do if q.bounds.w == 14 && q.bounds.h == 14 do return q.bounds.x
	return -1
}
