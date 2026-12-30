#+build !js
package overlays

import bf "bifrost:."
import "core:testing"
import "core:time"
import "../core"

// A fake monotonic clock: ticks are offsets from the zero tick.
@(private = "file")
at :: proc(d: time.Duration) -> time.Tick {
	return time.tick_add(time.Tick{}, d)
}

@(private = "file")
toast_frame :: proc(gui: ^bf.UI, open: ^bool, now: time.Tick) -> bool {
	_ = test_page(gui)
	gui.frame_time = now
	_, visible := timed_toast(gui, core.dark_theme(), 7, open, "Saved", 2 * time.Second, .Success)
	bf.finish(gui)
	return visible
}

@(test)
timed_toast_closes_after_its_duration_and_rearms_on_reopen :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	open := true

	testing.expect(t, toast_frame(&gui, &open, at(0)), "a new toast shows")
	testing.expect(t, gui.dirty, "a visible toast asks for the next frame")
	testing.expect(t, toast_frame(&gui, &open, at(1999 * time.Millisecond)), "a toast shows until its duration")
	testing.expect(t, !toast_frame(&gui, &open, at(2 * time.Second)), "a toast closes at its duration")
	testing.expect(t, !open, "expiry clears open")
	testing.expect(t, !gui.dirty, "a closed toast asks for no frame")

	// Reopened later, the wait starts at the reopen, not at the first open.
	open = true
	testing.expect(t, toast_frame(&gui, &open, at(3 * time.Second)), "a reopened toast shows")
	testing.expect(t, toast_frame(&gui, &open, at(4999 * time.Millisecond)), "a rearmed toast runs its full duration")
	testing.expect(t, !toast_frame(&gui, &open, at(5 * time.Second)), "and closes after it")
	open = true
	testing.expect(t, toast_frame(&gui, &open, at(6 * time.Second)))
	open = false
	testing.expect(t, !toast_frame(&gui, &open, at(7 * time.Second)))
	open = true
	testing.expect(t, toast_frame(&gui, &open, at(8 * time.Second)), "a caller close rearms the wait")
}

@(test)
spin_phase_repeats_and_clock_spinner_asks_for_frames :: proc(t: ^testing.T) {
	period := time.Second
	testing.expect(t, near(spin_phase(at(0), period), 0), "phase starts at zero")
	testing.expect(t, near(spin_phase(at(250 * time.Millisecond), period), 0.25), "quarter period")
	testing.expect(t, near(spin_phase(at(1250 * time.Millisecond), period), 0.25), "phase repeats")
	testing.expect_value(t, spin_phase(at(time.Second), 0), f32(0))
	gui := test_ui(t)
	defer bf.destroy(&gui)
	clock_spinner(test_page(&gui), core.dark_theme())
	bf.finish(&gui)
	testing.expect(t, gui.dirty)
}

@(private = "file")
hover_frame :: proc(gui: ^bf.UI, now: time.Tick) {
	page := test_page(gui)
	bf.div(page, {id = 1, width = 300, height = 200})
	gui.frame_time = now
	hover_tooltip(gui, core.dark_theme(), 1, "Hint")
	bf.finish(gui)
}

@(test)
hover_tooltip_waits_for_its_delay_and_rearms_on_return :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	hover_frame(&gui, at(0))
	point(&gui, .Move, 100, 100)

	hover_frame(&gui, at(0))
	testing.expect_value(t, shown(&gui, "Hint"), 0)
	testing.expect(t, gui.dirty, "a pending hover asks for the next frame")

	hover_frame(&gui, at(499 * time.Millisecond))
	testing.expect_value(t, shown(&gui, "Hint"), 0)

	hover_frame(&gui, at(500 * time.Millisecond))
	testing.expect_value(t, shown(&gui, "Hint"), 1)
	testing.expect(t, !gui.dirty, "a shown tooltip asks for no frame")

	point(&gui, .Move, 100, 300) // off the element
	hover_frame(&gui, at(600 * time.Millisecond))
	testing.expect_value(t, shown(&gui, "Hint"), 0)

	point(&gui, .Move, 100, 100)
	hover_frame(&gui, at(700 * time.Millisecond))
	hover_frame(&gui, at(1199 * time.Millisecond))
	testing.expect_value(t, shown(&gui, "Hint"), 0)
	hover_frame(&gui, at(1200 * time.Millisecond))
	testing.expect_value(t, shown(&gui, "Hint"), 1)
	for i in 0 ..< 2 {
		box := bf.div(test_page(&gui), {id = 1, height = 50, align = .Stretch})
		bf.button(box, 2, "child", {height = 40})
		tooltip(&gui, core.dark_theme(), 1, "container")
		bf.finish(&gui)
		if i == 0 do point(&gui, .Move, 10, 10)
	}
	testing.expect_value(t, bf.hovered(&gui), u64(2))
	testing.expect_value(t, shown(&gui, "container"), 1)
}