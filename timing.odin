package ui

import bf "bifrost:."
import "core:time"

// Start of a running wait, kept under a bf.sub id per helper.
@(private) Wait :: struct {
	since: time.Tick,
	armed: bool,
}

// Closes itself after duration. The wait starts when open turns true, so a close, then a
// reopen, starts a fresh wait. Visible frames keep coming until it closes.
timed_toast :: proc(
	ui: ^bf.UI, th: Theme, id: u64, open: ^bool, message: string, duration: time.Duration,
	tone := Tone.Neutral, side := Side.Top, style := bf.Style{},
) -> (actions: bf.Element, visible: bool) {
	return timed_toast_at(ui, th, id, open, message, duration, time.tick_now(), tone, side, style)
}

@(private)
timed_toast_at :: proc(
	ui: ^bf.UI, th: Theme, id: u64, open: ^bool, message: string, duration: time.Duration, now: time.Tick,
	tone: Tone, side: Side, style: bf.Style,
) -> (actions: bf.Element, visible: bool) {
	wait, _ := bf.keep(ui, bf.sub(id, "timing.toast"), Wait)
	if !open^ {
		wait.armed = false
		return
	}
	if elapsed_since(wait, now) >= duration {
		open^, wait.armed = false, false
		return
	}
	bf.notify(ui)
	return toast(ui, th, id, open, message, tone, side, style)
}

// A spinner that turns once per period from the monotonic clock. It keeps no state and asks
// for another frame while the period is positive.
clock_spinner :: proc(parent: bf.Element, th: Theme, size: f32 = 20, period := time.Second, tone := Tone.Accent, style := bf.Style{}) -> bf.Element {
	if period > 0 do bf.notify(parent.ui)
	return spinner(parent, th, spin_phase(time.tick_now(), period), size, tone, style)
}

@(private)
spin_phase :: proc(now: time.Tick, period: time.Duration) -> f32 {
	ns := time.duration_nanoseconds(period)
	if ns <= 0 do return 0
	into := time.duration_nanoseconds(time.tick_diff(time.Tick{}, now)) % ns
	return f32(f64(into) / f64(ns))
}

// Shows the tooltip once the pointer has rested on id for delay. Leaving id restarts the wait.
// A pending wait asks for the next frame, and a shown tooltip does not.
hover_tooltip :: proc(ui: ^bf.UI, th: Theme, id: u64, text: string, delay := 500 * time.Millisecond, style := bf.Style{}) {
	hover_tooltip_at(ui, th, id, text, delay, time.tick_now(), style)
}

@(private)
hover_tooltip_at :: proc(ui: ^bf.UI, th: Theme, id: u64, text: string, delay: time.Duration, now: time.Tick, style: bf.Style) {
	wait, _ := bf.keep(ui, bf.sub(id, "timing.hover"), Wait)
	if text == "" || !tooltip_hovered(ui, id) {
		wait.armed = false
		return
	}
	if elapsed_since(wait, now) < delay {
		bf.notify(ui)
		return
	}
	tooltip(ui, th, id, text, style)
}

// Starts the wait at now on the first call, then returns how long it has run.
@(private)
elapsed_since :: proc(wait: ^Wait, now: time.Tick) -> time.Duration {
	if !wait.armed do wait.since, wait.armed = now, true
	return time.tick_diff(wait.since, now)
}
