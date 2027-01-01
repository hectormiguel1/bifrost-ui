package controls

import bf "shared:bifrost"
import "core:math"
import "../core"

// Drag mechanics live in core. These keep the names that callers import from here.
Drag :: core.Drag
Dragger :: core.Dragger
drag_keep :: core.drag_keep
drag_style :: core.drag_style

Slider :: struct {
	range:    [2]f64, // {0, 0} is 0..1
	snap:     f64,    // the pointer lands on multiples of this from range[0]; 0 is continuous
	key_step: f64,    // arrows move by this; 0 is snap, or a hundredth of the range
	markers:  []f64,  // ticks, in value units; borrowed through finish
	vertical: bool,
	paint:    proc(c: bf.Canvas, v: ^Slider_View), // replaces slider_paint; it may call slider_paint
	keys:     proc(user: rawptr, ev: bf.Event, value: f64) -> (next: f64, handled: bool), // runs before the arrows
	on:       proc(user: rawptr, phase: core.Phase, value: f64),
	user:     rawptr,
	style:    bf.Style,
}

// What a slider's paint gets.
Slider_View :: struct {
	value:    [2]f64, // ends of the filled span: range[0] and the value, or low and high
	range:    [2]f64,
	markers:  []f64,
	ranged, vertical, disabled, dragging: bool,
	track, fill, thumb, mark: bf.Color,
	user:     rawptr,
}

@(private) Slider_Ctx :: struct {
	using g: Dragger,
	o:       Slider,
	vals:    [2]^f64, // the second is nil for a single slider
	view:    Slider_View,
}

// A draggable value. Dragging previews into value; a release outside or a confirmed click commits;
// Escape, a lost capture or a lost focus puts the old value back. Arrows step, Shift steps ten,
// Home and End jump. NaN and infinities never reach value.
slider :: proc(parent: bf.Element, th: core.Theme, id: u64, value: ^f64, o := Slider{}) -> bf.Element {
	return slider_core(parent, th, id, {value, nil}, o)
}

// Two thumbs on one track. A press moves the nearer thumb, and neither passes the other.
range_slider :: proc(parent: bf.Element, th: core.Theme, id: u64, low, high: ^f64, o := Slider{}) -> bf.Element {
	return slider_core(parent, th, id, {low, high}, o)
}

@(private)
slider_core :: proc(parent: bf.Element, th: core.Theme, id: u64, vals: [2]^f64, o: Slider) -> bf.Element {
	ui, c := parent.ui, th.colors
	x := bf.frame_new(ui, Slider_Ctx)
	x.o, x.vals = o, vals
	if !core.valid_span(o.range) do x.o.range = {0, 1}
	x.o.snap, x.o.key_step = core.positive(o.snap), core.positive(o.key_step)
	x.seek, x.keys, x.apply = slider_seek, slider_keys, slider_apply
	d := drag_keep(ui, id, x)
	if !d.active {
		for p, i in vals {
			if p == nil do continue
			p^ = slider_sane(x, p^, x.o.range[0])
			d.value[i] = p^
		}
		if vals[1] != nil && d.value[1] < d.value[0] {
			d.value[1] = d.value[0]
			vals[1]^ = d.value[0]
		}
	}
	base := bf.Style{radius = th.radii.small, focus = c.accent}
	base.width, base.height = (20 if o.vertical else 0), (0 if o.vertical else 20)
	base.min_width, base.min_height = (0 if o.vertical else 40), (40 if o.vertical else 0)
	s := core.style_merge(base, o.style)
	drag_style(&s, id, x, slider_draw)
	x.view = {
		range = x.o.range, markers = o.markers, ranged = vals[1] != nil, vertical = o.vertical, disabled = s.disabled,
		track = c.inset, fill = c.muted if s.disabled else c.accent, thumb = c.muted if s.disabled else c.text,
		mark = c.warning, user = o.user,
	}
	if s.disabled do core.inert_disabled(&s)
	x.el = bf.div(parent, s)
	return x.el
}

@(private) slider_sane :: proc(x: ^Slider_Ctx, v, fallback: f64) -> f64 {
	return clamp(v, x.o.range[0], x.o.range[1]) if v == v else fallback
}

@(private) slider_seek :: proc(g: ^Dragger, ev: bf.Event, down: bool) -> bool {
	x := cast(^Slider_Ctx)g
	b := bf.bounds(g.el)
	t := core.axis(ev.y, b.y, b.h) or_return if x.o.vertical else core.axis(ev.x, b.x, b.w) or_return
	if x.o.vertical do t = 1 - t
	lo, hi := x.o.range[0], x.o.range[1]
	v := lo + t * (hi - lo)
	if x.o.snap > 0 do v = clamp(lo + math.round((v - lo) / x.o.snap) * x.o.snap, lo, hi)
	d := g.d
	if x.vals[1] == nil {
		d.value[0] = v
	} else {
		// The press takes the thumb it is nearer to.
		if down do d.part = 1 if v - d.value[0] > d.value[1] - v else 0
		slider_set(d, v)
	}
	return true
}

// Moves the active thumb of a range without passing the other.
@(private) slider_set :: proc(d: ^Drag, v: f64) {
	i := 0 if d.part == 0 else 1
	d.value[i] = min(v, d.value[1]) if i == 0 else max(v, d.value[0])
}

@(private) slider_keys :: proc(g: ^Dragger, ev: bf.Event) -> bool {
	x := cast(^Slider_Ctx)g
	d := g.d
	lo, hi := x.o.range[0], x.o.range[1]
	ranged := x.vals[1] != nil
	if !ranged || d.part > 1 do d.part = 0
	now := d.value[d.part]
	next, handled := now, false
	if x.o.keys != nil do next, handled = x.o.keys(x.o.user, ev, now)
	if !handled {
		if ev.ctrl || ev.alt || ev.super do return false
		step := x.o.key_step if x.o.key_step > 0 else x.o.snap if x.o.snap > 0 else (hi - lo) / 100
		if ev.shift do step *= 10
		#partial switch ev.key {
		case .Left, .Down: next = now - step
		case .Right, .Up:  next = now + step
		case .Home:        next = lo
		case .End:         next = hi
		case: return false
		}
	}
	next = slider_sane(x, next, now)
	if ranged {
		slider_set(d, next)
	} else {
		d.value[0] = next
	}
	if d.value[d.part] != now do g.apply(g, .Commit)
	return true
}

@(private) slider_apply :: proc(g: ^Dragger, phase: core.Phase) {
	x := cast(^Slider_Ctx)g
	for p, i in x.vals {
		if p != nil do p^ = g.d.value[i]
	}
	if x.o.on != nil do x.o.on(x.o.user, phase, g.d.value[g.d.part if x.vals[1] != nil && g.d.part <= 1 else 0])
}

@(private) slider_draw :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Slider_Ctx)user
	v := &x.view
	v.value = {x.d.value[0], x.d.value[1]} if v.ranged else {v.range[0], x.d.value[0]}
	v.dragging = x.d.active
	(x.o.paint if x.o.paint != nil else slider_paint)(c, v)
}

// Pixels from the start of the track to value.
slider_pos :: proc(c: bf.Canvas, v: ^Slider_View, value: f64) -> f32 {
	if !core.valid_span(v.range) || !core.finite(value) do return 0
	t := clamp((value - v.range[0]) / (v.range[1] - v.range[0]), 0, 1)
	return f32(t) * (c.bounds.h if v.vertical else c.bounds.w)
}

// A bar from one track position to another, size thick, centered on the track.
slider_bar :: proc(c: bf.Canvas, v: ^Slider_View, from, to, size: f32, color: bf.Color, radius: f32 = 0, border := bf.Color{}, stroke: f32 = 0) {
	if v.vertical {
		bf.quad(c, {(c.bounds.w - size) / 2, c.bounds.h - to, size, to - from}, color, radius, border, stroke)
	} else {
		bf.quad(c, {from, (c.bounds.h - size) / 2, to - from, size}, color, radius, border, stroke)
	}
}

// The default look: a track, the filled span, the markers and one or two thumbs.
slider_paint :: proc(c: bf.Canvas, v: ^Slider_View) {
	long := c.bounds.h if v.vertical else c.bounds.w
	a, b := slider_pos(c, v, v.value[0]), slider_pos(c, v, v.value[1])
	slider_bar(c, v, 0, long, 4, v.track, 2)
	slider_bar(c, v, a, b, 4, v.fill, 2)
	// Ticks center on their value and stay inside the track at both ends.
	for m in v.markers {
		if m < v.range[0] || m > v.range[1] do continue
		from := clamp(slider_pos(c, v, m) - 1, 0, long - 2)
		slider_bar(c, v, from, from + 2, 10, v.mark, 1)
	}
	// Round thumbs with a thin ring in the track color, so they separate from the fill.
	knob := min(f32(14), long)
	for at, i in ([2]f32{a, b}) {
		if i == 0 && !v.ranged do continue
		from := clamp(at - knob / 2, 0, long - knob)
		slider_bar(c, v, from, from + knob, 14, v.thumb, 7, v.track, 1)
	}
}
