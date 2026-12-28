package ui_animation

import bf "bifrost:."
import "../controls"
import "../core"

Transport_Part :: enum {Play, Stop, Step_Back, Step_Forward, Loop, Speed, Track, Clock}

// The value of each action: Step_* the signed step, Loop 1 to turn it on, Speed the next speed,
// Seek* a position.
Transport_Action :: enum {Play, Pause, Stop, Step_Back, Step_Forward, Loop, Speed, Seek_Preview, Seek, Seek_Cancel}

Clock_Unit :: enum {Seconds, Milliseconds, Frames}

Transport_Labels :: struct {
	play, pause, stop, back, forward, loop: string,
}

// The transport shows the caller's values and reports what was asked. It holds no clock.
Transport :: struct {
	position:         f64,
	range:            [2]f64, // start and end, in unit
	step:             f64,    // of the step buttons, the arrows and the pointer's snap; 0 is a hundredth
	playing, looping: bool,
	speed:            f64,
	speeds:           []f64,  // the Speed button goes to the next one; nil is 0.25, 0.5, 1, 2. Kept until the next frame.
	parts:            bit_set[Transport_Part], // empty is all of them
	labels:           Transport_Labels,        // empty fields keep the defaults
	unit:             Clock_Unit,
	clock:            proc(user: rawptr, position, length: f64) -> string, // replaces the clock text; borrowed through finish
	markers:          []f64,
	track_paint:      proc(c: bf.Canvas, v: ^controls.Slider_View), // replaces the track's look
	keys:             proc(user: rawptr, ev: bf.Event, value: f64) -> (next: f64, handled: bool), // before Space and the arrows
	on:               proc(user: rawptr, action: Transport_Action, value: f64),
	user:             rawptr,
	style:            bf.Style, // of the bar; style.disabled switches every part off
}

@(private) Transport_Ctx :: struct {
	t:  Transport,
	id: u64,
}

@(private) Transport_Click :: struct {
	x:    ^Transport_Ctx,
	part: Transport_Part,
}

@(private) transport_ctx :: proc(ui: ^bf.UI, id: u64, t: Transport) -> ^Transport_Ctx {
	x := bf.frame_new(ui, Transport_Ctx)
	x.t, x.id = t, id
	x.t.range = transport_range(t)
	x.t.step = controls.positive(t.step)
	if x.t.step == 0 do x.t.step = (x.t.range[1] - x.t.range[0]) / 100
	if x.t.parts == {} do x.t.parts = ~bit_set[Transport_Part]{}
	return x
}

@(private) transport_range :: proc(t: Transport) -> [2]f64 {
	return t.range if controls.valid_span(t.range) else {0, 1}
}

@(private) transport_report :: proc(x: ^Transport_Ctx, action: Transport_Action, value: f64 = 0) {
	if x.t.on != nil do x.t.on(x.t.user, action, value)
}

// The first of speeds above the current one, wrapping to the slowest.
transport_next_speed :: proc(speed: f64, speeds: []f64 = nil) -> f64 {
	list := speeds if len(speeds) > 0 else []f64{0.25, 0.5, 1, 2}
	for s in list do if s > speed do return s
	return list[0]
}

// Play or Pause, Stop, the two steps, Loop and Speed, added to parent for the parts asked for.
transport_buttons :: proc(parent: bf.Element, th: core.Theme, id: u64, t: Transport) {
	transport_buttons_of(parent, th, transport_ctx(parent.ui, id, t))
}

@(private) transport_buttons_of :: proc(parent: bf.Element, th: core.Theme, x: ^Transport_Ctx) {
	t, l := x.t, x.t.labels
	add :: proc(parent: bf.Element, th: core.Theme, x: ^Transport_Ctx, part: Transport_Part, text, fallback: string, variant: core.Variant) {
		if part not_in x.t.parts do return
		k := bf.frame_new(parent.ui, Transport_Click)
		k^ = {x, part}
		s := controls.button_style(th, variant)
		s.padding, s.disabled, s.on_click, s.user = bf.xy(th.space.md, 0), x.t.style.disabled, transport_click, k
		controls.button_from(parent, bf.sub(x.id, core.Part.Item, u64(part)), text if text != "" else fallback, s)
	}
	add(parent, th, x, .Play, l.pause if t.playing else l.play, "Pause" if t.playing else "Play", .Filled)
	add(parent, th, x, .Stop, l.stop, "Stop", .Flat)
	add(parent, th, x, .Step_Back, l.back, "<", .Flat)
	add(parent, th, x, .Step_Forward, l.forward, ">", .Flat)
	add(parent, th, x, .Loop, l.loop, "Loop", .Tonal if t.looping else .Flat)
	if t.speed > 0 do add(parent, th, x, .Speed, core.fstr(parent.ui, "%vx", t.speed), "", .Flat)
}

@(private) transport_click :: proc(user: rawptr, _: u64) {
	k := cast(^Transport_Click)user
	t := k.x.t
	#partial switch k.part {
	case .Play:         transport_report(k.x, .Pause if t.playing else .Play)
	case .Stop:         transport_report(k.x, .Stop)
	case .Step_Back:    transport_report(k.x, .Step_Back, -t.step)
	case .Step_Forward: transport_report(k.x, .Step_Forward, t.step)
	case .Loop:         transport_report(k.x, .Loop, 0 if t.looping else 1)
	case .Speed:        transport_report(k.x, .Speed, transport_next_speed(t.speed, t.speeds))
	}
}

// The scrubber: a slider over range showing position. Dragging reports Seek_Preview, a commit Seek
// and a lost drag Seek_Cancel with the old position. Space reports Play or Pause.
transport_track :: proc(parent: bf.Element, th: core.Theme, id: u64, t: Transport, style := bf.Style{}) -> bf.Element {
	el, _ := transport_track_of(parent, th, transport_ctx(parent.ui, id, t), style)
	return el
}

// Returns the track and the position it shows, which is the pointer's while dragging.
@(private)
transport_track_of :: proc(parent: bf.Element, th: core.Theme, x: ^Transport_Ctx, style: bf.Style) -> (bf.Element, f64) {
	ui, t := parent.ui, x.t
	track := bf.sub(x.id, core.Part.Item, u64(Transport_Part.Track))
	shown, _ := bf.keep(ui, bf.sub(x.id, core.Part.Body), f64)
	if d := bf.kept(ui, track, controls.Drag); d == nil || !d.active do shown^ = t.position
	s := style
	s.disabled ||= t.style.disabled
	el := controls.slider(parent, th, track, shown, {
		range = t.range, snap = t.step, key_step = x.t.step, markers = t.markers,
		paint = t.track_paint, user = x, style = s,
		keys = proc(user: rawptr, ev: bf.Event, value: f64) -> (f64, bool) {
			x := cast(^Transport_Ctx)user
			if x.t.keys != nil {
				if next, handled := x.t.keys(x.t.user, ev, value); handled do return next, true
			}
			if ev.key != .Space || ev.ctrl || ev.alt || ev.super do return value, false
			transport_report(x, .Pause if x.t.playing else .Play)
			return value, true
		},
		on = proc(user: rawptr, phase: core.Phase, value: f64) {
			actions := [core.Phase]Transport_Action{.Preview = .Seek_Preview, .Commit = .Seek, .Cancel = .Seek_Cancel}
			transport_report(cast(^Transport_Ctx)user, actions[phase], value)
		},
	})
	return el, shown^
}

// "position / length" in the transport's unit, or the caller's clock text. In frame memory.
transport_time :: proc(ui: ^bf.UI, position: f64, t: Transport) -> string {
	r := transport_range(t)
	at, length := position - r[0], r[1] - r[0]
	if t.clock != nil do return t.clock(t.user, at, length)
	if t.unit == .Frames do return core.fstr(ui, "%d / %d", clock_whole(at), clock_whole(length))
	scale: f64 = 1000 if t.unit == .Seconds else 1
	a, b := clock_whole(at * scale), clock_whole(length * scale)
	return core.fstr(ui, "%02d:%02d.%03d / %02d:%02d.%03d", a / 60_000, a / 1000 % 60, a % 1000, b / 60_000, b / 1000 % 60, b % 1000)
}

// A label showing transport_time.
transport_clock :: proc(parent: bf.Element, th: core.Theme, position: f64, t: Transport) -> bf.Element {
	return bf.label(parent, transport_time(parent.ui, position, t), {
		mono = true, fg = th.colors.muted, font_size = th.font.caption, shrink = 1, clip = true,
	})
}

// A whole number of units, never negative. Not a number counts as zero.
@(private) clock_whole :: proc(x: f64) -> i64 { return i64(clamp(x, 0, 1e15)) if x == x else 0 }

// Buttons, track and clock in one row. Returns a slot at the end for the caller's own controls.
transport_bar :: proc(parent: bf.Element, th: core.Theme, id: u64, t: Transport) -> bf.Element {
	x := transport_ctx(parent.ui, id, t)
	s := core.style_merge({direction = .Row, align = .Center, gap = th.space.md, shrink = 1, clip = true}, t.style)
	off := s.disabled // the controls below carry the flag; the slot for the caller keeps it raw
	if off do core.inert_disabled(&s)
	bar := core.widget_box(parent, id, s)
	transport_buttons_of(bar, th, x)
	shown := t.position
	if .Track in x.t.parts do _, shown = transport_track_of(bar, th, x, {grow = 1, shrink = 1})
	if .Clock in x.t.parts do transport_clock(bar, th, shown, t)
	return bf.div(bar, {direction = .Row, align = .Center, gap = th.space.sm, disabled = off})
}
