package gallery

import bf "shared:bifrost"
import ui "../.."
import "core:fmt"
import "core:time"

// Widget ids for this page live in 110000-119999.
@(private) MOTION_BAR      :: 110001
@(private) MOTION_TIMELINE :: 110002
@(private) MOTION_SNAP     :: 110003
@(private) MOTION_TRACK    :: 110004
@(private) MOTION_BUTTONS  :: 110005
@(private) MOTION_LINEAR   :: 110006
@(private) MOTION_CUBIC    :: 110007

@(private) MOTION_MARKS := [?]f64{0, 15, 30, 45, 60}

Motion :: struct {
	lanes:   [3]string,
	clips:   [dynamic]ui.Clip,
	linear:  [dynamic]ui.Curve_Key,
	ease:    [dynamic]ui.Curve_Key,
	at:      f64, // shared playhead: transport, timeline and curves all read and write it
	view:    [2]f64,
	playing: bool,
	looping: bool,
	speed:   f64,
	snap:    bool,
	last_frame: time.Tick,
	frame_started: bool,
}

motion_init :: proc(d: ^Motion) {
	d.lanes = {"Video", "Audio", "Effects"}
	d.at, d.playing, d.looping, d.speed, d.snap = 12.5, false, true, 1, true
	append(
		&d.clips,
		ui.Clip{lane = 0, start = 0, length = 14, label = "Establish", tone = .Accent},
		ui.Clip{lane = 0, start = 16, length = 22, label = "Dolly", tone = .Info},
		ui.Clip{lane = 1, start = 4, length = 18, label = "Score", tone = .Success},
		ui.Clip{lane = 1, start = 26, length = 10, label = "Foley", tone = .Warning},
		ui.Clip{lane = 2, start = 22, length = 12, label = "Grade", tone = .Danger},
		ui.Clip{lane = 2, start = 2, length = 0, label = "Mark", tone = .Neutral},
	)
	append(
		&d.linear,
		ui.Curve_Key{t = 0, v = 20},
		ui.Curve_Key{t = 15, v = 60},
		ui.Curve_Key{t = 30, v = 35},
		ui.Curve_Key{t = 45, v = 80},
		ui.Curve_Key{t = 60, v = 50},
	)
	append(
		&d.ease,
		ui.Curve_Key{t = 0, v = 10},
		ui.Curve_Key{t = 12, v = 75},
		ui.Curve_Key{t = 28, v = 35},
		ui.Curve_Key{t = 44, v = 90},
		ui.Curve_Key{t = 60, v = 40},
	)
}

motion_destroy :: proc(d: ^Motion) {
	delete(d.clips)
	delete(d.linear)
	delete(d.ease)
}

motion_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Motion) {
	page := bf.div(parent, {height = 740, direction = .Column, align = .Stretch, gap = 16})
	if d.playing {
		now := parent.ui.frame_time
		if d.frame_started {
			elapsed := time.tick_diff(d.last_frame, now)
			seconds := f64(time.duration_nanoseconds(elapsed)) / 1_000_000_000
			if seconds > 0.1 do seconds = 0.1
			d.at += seconds * d.speed
			if d.at >= 60 {
				if d.looping {
					d.at -= 60
				} else {
					d.at, d.playing = 60, false
				}
			}
		} else {
			d.frame_started = true
		}
		d.last_frame = now
		if d.playing do bf.notify(parent.ui)
	} else {
		d.frame_started = false
	}
	cols := bf.div(page, {direction = .Row, align = .Stretch, gap = 16, grow = 1, shrink = 1})
	left := ui.column(cols, th, {gap = 16})
	right := ui.column(cols, th, {gap = 16})

	transport := ui.Transport{
		position = d.at,
		range = {0, 60},
		step = 0.5,
		playing = d.playing,
		looping = d.looping,
		speed = d.speed,
		unit = .Seconds,
		markers = MOTION_MARKS[:],
		on = motion_transport,
		user = d,
	}
	bar := section(left, th, "Transport")
	ui.transport_bar(bar, th, MOTION_BAR, transport)
	bf.label(bar, motion_status(bar.ui, d), {fg = th.colors.muted, font_size = th.font.caption})

	snap := 0.0
	if d.snap do snap = 0.5
	tl := section(left, th, "Timeline")
	ui.timeline(
		tl,
		th,
		MOTION_TIMELINE,
		ui.Timeline{
			lanes = d.lanes[:],
			clips = d.clips[:],
			length = 60,
			playhead = &d.at,
			snap = snap,
			view = &d.view,
			lane_height = 40,
		},
	)
	ui.checkbox(tl, th, MOTION_SNAP, "Snap to 0.5s", &d.snap)

	scrub := section(left, th, "Scrubber parts")
	ui.transport_track(scrub, th, MOTION_TRACK, transport)
	ui.transport_clock(scrub, th, d.at, transport)
	buttons := ui.row(scrub, th)
	ui.transport_buttons(buttons, th, MOTION_BUTTONS, transport)

	curves := section(right, th, "Curves")
	ui.curve_plot(
		curves,
		th,
		MOTION_LINEAR,
		d.linear[:],
		ui.Curve{interp = .Linear, range_t = {0, 60}, range_v = {0, 100}, playhead = &d.at, style = {height = 170}},
	)
	ui.curve_plot(
		curves,
		th,
		MOTION_CUBIC,
		d.ease[:],
		ui.Curve{interp = .Cubic, range_t = {0, 60}, range_v = {0, 100}, playhead = &d.at, style = {height = 170}},
	)

	value := section(right, th, "Playhead value")
	bf.label(value, motion_curve_text(value.ui, d), {mono = true, font_size = th.font.body})
	bf.label(
		value,
		"Drag keys to reshape, arrows nudge the last key",
		{fg = th.colors.muted, font_size = th.font.caption},
	)
}

@(private) motion_transport :: proc(user: rawptr, action: ui.Transport_Action, value: f64) {
	d := cast(^Motion)user
	switch action {
	case .Play:
		d.playing = true
	case .Pause:
		d.playing = false
	case .Stop:
		d.playing, d.at = false, 0
	case .Step_Back:
		d.at = clamp(d.at + value, 0, 60)
	case .Step_Forward:
		d.at = clamp(d.at + value, 0, 60)
	case .Loop:
		d.looping = value != 0
	case .Speed:
		d.speed = value
	case .Seek_Preview:
		d.at = value
	case .Seek:
		d.at = value
	case .Seek_Cancel:
		d.at = value
	}
}

@(private) motion_status :: proc(gui: ^bf.UI, d: ^Motion) -> string {
	buf: [96]u8
	state := "Paused"
	if d.playing do state = "Playing"
	loop := "off"
	if d.looping do loop = "on"
	return bf.frame_string(gui, fmt.bprintf(buf[:], "%s %.2fx, loop %s, t=%.1fs", state, d.speed, loop, d.at))
}

@(private) motion_curve_text :: proc(gui: ^bf.UI, d: ^Motion) -> string {
	buf: [96]u8
	a := ui.curve_eval(d.linear[:], d.at, .Linear)
	b := ui.curve_eval(d.ease[:], d.at, .Cubic)
	return bf.frame_string(gui, fmt.bprintf(buf[:], "t=%.1fs  linear=%.1f  cubic=%.1f", d.at, a, b))
}
