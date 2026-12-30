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
	for s in ([]struct {
		ms: time.Duration,
		set, want, dirty: bool,
	}{
		{0, true, true, true}, {1999, true, true, true}, {2000, true, false, false},
		{3000, true, true, true}, {4999, true, true, true}, {5000, true, false, false},
		{6000, true, true, true}, {7000, false, false, false}, {8000, true, true, true},
	}) {
		open = s.set
		testing.expect_value(t, toast_frame(&gui, &open, at(s.ms * time.Millisecond)), s.want)
		testing.expect_value(t, gui.dirty, s.dirty)
		testing.expect_value(t, open, s.want)
	}
}

@(test)
spin_phase_repeats_and_clock_spinner_asks_for_frames :: proc(t: ^testing.T) {
	period := time.Second
	testing.expect(t, near(spin_phase(at(0), period), 0), "phase starts at zero")
	testing.expect(t, near(spin_phase(at(250 * time.Millisecond), period), 0.25), "quarter period")
	testing.expect(t, near(spin_phase(at(1250 * time.Millisecond), period), 0.25), "phase repeats")
	testing.expect_value(t, spin_phase(at(period), 0), f32(0))
	gui := test_ui(t)
	defer bf.destroy(&gui)
	clock_spinner(test_page(&gui), core.dark_theme())
	bf.finish(&gui)
	testing.expect(t, gui.dirty)
}

@(private = "file")
hover_frame :: proc(gui: ^bf.UI, now: time.Tick) {
	bf.div(test_page(gui), {id = 1, width = 300, height = 200})
	gui.frame_time = now
	hover_tooltip(gui, core.dark_theme(), 1, "Hint")
	bf.finish(gui)
}

@(test)
hover_tooltip_waits_for_its_delay_and_rearms_on_return :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	hover_frame(&gui, at(0))
	for s in ([]struct {
		ms: time.Duration,
		y: f32,
		want: int,
		dirty: bool,
	}{
		{0, 100, 0, true}, {499, -1, 0, true}, {500, -1, 1, false},
		{600, 300, 0, false}, {700, 100, 0, true}, {1199, -1, 0, true}, {1200, -1, 1, false},
	}) {
		if s.y >= 0 do point(&gui, .Move, 100, s.y)
		hover_frame(&gui, at(s.ms * time.Millisecond))
		testing.expect_value(t, shown(&gui, "Hint"), s.want)
		testing.expect_value(t, gui.dirty, s.dirty)
	}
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