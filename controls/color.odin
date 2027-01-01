package controls

import bf "shared:bifrost"
import "core:math"
import "../core"

// Hue, saturation and value, each 0..1, to red, green and blue.
hsv_to_rgb :: proc(h, s, v: f64) -> (r, g, b: f32) {
	if !core.finite(h) || !core.finite(s) || !core.finite(v) do return 0, 0, 0
	i := math.floor(h * 6)
	f := h * 6 - i
	p, q, t := f32(v * (1 - s)), f32(v * (1 - f * s)), f32(v * (1 - (1 - f) * s))
	w := f32(v)
	switch int(i) %% 6 {
	case 0: return w, t, p
	case 1: return q, w, p
	case 2: return p, w, t
	case 3: return p, q, w
	case 4: return t, p, w
	}
	return w, p, q
}

rgb_to_hsv :: proc(c: bf.Color) -> (h, s, v: f64) {
	r, g, b := f64(c.r), f64(c.g), f64(c.b)
	hi, lo := max(r, g, b), min(r, g, b)
	d := hi - lo
	v = hi
	if hi > 0 do s = d / hi
	if d > 0 {
		switch hi {
		case r: h = (g - b) / d
		case g: h = (b - r) / d + 2
		case:   h = (r - g) / d + 4
		}
		h /= 6
		if h < 0 do h += 1
	}
	return
}

// A chip of one color. A nonzero id makes it clickable through style.on_click.
color_swatch :: proc(parent: bf.Element, th: core.Theme, id: u64, color: bf.Color, style := bf.Style{}) -> bf.Element {
	s := core.style_merge({
		width = 22, height = 22, radius = th.radii.small, border = th.colors.outline, border_width = 1, focus = th.colors.accent,
	}, style)
	s.id, s.focusable, s.bg = id, id != 0, color
	if s.disabled do core.inert_disabled(&s)
	return bf.div(parent, s)
}

Picker :: struct {
	alpha: bool, // adds an alpha slider
	on:    proc(user: rawptr, phase: core.Phase, color: bf.Color),
	user:  rawptr,
	style: bf.Style, // of the box
}

// Hue survives a trip through black or grey because it is kept here, not read back from the color.
@(private) Picker_State :: struct {
	h, s, v, a: f64,
	shown:      bf.Color, // the color these were read from or last wrote
}

@(private) Picker_Ctx :: struct {
	using g: Dragger,
	st:      ^Picker_State,
	color:   ^bf.Color,
	o:       Picker,
}

// A saturation and value plane, a hue slider, an optional alpha slider and a readout. All three
// drags preview into color and roll back like a slider. Arrows move the focused part.
color_picker :: proc(parent: bf.Element, th: core.Theme, id: u64, color: ^bf.Color, o := Picker{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	st, created := bf.keep(ui, bf.sub(id, core.Part.Body), Picker_State)
	x := bf.frame_new(ui, Picker_Ctx)
	x.st, x.color, x.o = st, color, o
	for &channel in color do channel = clamp(channel, 0, 1) if channel == channel else 0
	if !o.alpha do color.a = 1
	// A color changed from outside replaces the kept hue.
	if created || color^ != st.shown {
		st.h, st.s, st.v = rgb_to_hsv(color^)
		st.a, st.shown = f64(color.a), color^
	}
	x.seek, x.keys, x.apply = picker_seek, picker_keys, picker_apply
	plane := bf.sub(id, core.Part.Plane)
	d := drag_keep(ui, plane, x)
	if !d.active do d.value[0], d.value[1] = st.s, st.v
	// Each part is made inert itself: a raw disabled box would pass the flag on without making the parts inert.
	boxed := core.style_merge({align = .Stretch, gap = th.space.md, width = 220, fg = c.text, font_size = th.font.body}, o.style)
	off := boxed.disabled
	if off do core.inert_disabled(&boxed)
	box := core.widget_box(parent, id, boxed)
	s := bf.Style{height = 140, radius = th.radii.small, clip = true, focus = c.accent}
	drag_style(&s, plane, x, picker_plane)
	if off do core.inert_disabled(&s)
	x.el = bf.div(box, s)
	slider(box, th, bf.sub(id, core.Part.Hue), &st.h, {paint = picker_hue, on = picker_slid, user = x, style = {disabled = off}})
	if o.alpha do slider(box, th, bf.sub(id, core.Part.Alpha), &st.a, {paint = picker_alpha, on = picker_slid, user = x, style = {disabled = off}})
	row := bf.div(box, {direction = .Row, align = .Center, gap = th.space.md})
	color_swatch(row, th, 0, color^, {disabled = off})
	k := color^ * 255 + 0.5
	bf.label(row, core.fstr(ui, "#%02X%02X%02X%02X", u8(k.r), u8(k.g), u8(k.b), u8(k.a)), {mono = true, grow = 1})
	bf.label(row, core.fstr(ui, "%d %d %d %d", u8(k.r), u8(k.g), u8(k.b), u8(k.a)), {mono = true, fg = c.muted, font_size = th.font.caption})
	return box
}

@(private) picker_write :: proc(x: ^Picker_Ctx, phase: core.Phase) {
	st := x.st
	r, g, b := hsv_to_rgb(st.h, st.s, st.v)
	x.color^ = {r, g, b, f32(st.a)}
	st.shown = x.color^
	if x.o.on != nil do x.o.on(x.o.user, phase, x.color^)
}

// The hue and alpha sliders write the kept numbers themselves; this turns them into the color.
@(private) picker_slid :: proc(user: rawptr, phase: core.Phase, _: f64) {
	picker_write(cast(^Picker_Ctx)user, phase)
}

@(private) picker_apply :: proc(g: ^Dragger, phase: core.Phase) {
	x := cast(^Picker_Ctx)g
	x.st.s, x.st.v = g.d.value[0], g.d.value[1]
	picker_write(x, phase)
}

@(private) picker_seek :: proc(g: ^Dragger, ev: bf.Event, _: bool) -> bool {
	b := bf.bounds(g.el)
	s := core.axis(ev.x, b.x, b.w) or_return
	v := core.axis(ev.y, b.y, b.h) or_return
	g.d.value[0], g.d.value[1] = s, 1 - v
	return true
}

@(private) picker_keys :: proc(g: ^Dragger, ev: bf.Event) -> bool {
	step: f64 = 0.1 if ev.shift else 0.01
	v := &g.d.value
	#partial switch ev.key {
	case .Left:  v[0] -= step
	case .Right: v[0] += step
	case .Down:  v[1] -= step
	case .Up:    v[1] += step
	case: return false
	}
	v[0], v[1] = clamp(v[0], 0, 1), clamp(v[1], 0, 1)
	g.apply(g, .Commit)
	return true
}

@(private) picker_plane :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Picker_Ctx)user
	COLS, ROWS :: 20, 12
	w, h := c.bounds.w / COLS, c.bounds.h / ROWS
	for j in 0 ..< ROWS {
		for i in 0 ..< COLS {
			r, g, b := hsv_to_rgb(x.st.h, (f64(i) + 0.5) / COLS, 1 - (f64(j) + 0.5) / ROWS)
			bf.quad(c, {f32(i) * w, f32(j) * h, w + 0.5, h + 0.5}, {r, g, b, 1})
		}
	}
	px, py := f32(x.d.value[0]) * c.bounds.w, f32(1 - x.d.value[1]) * c.bounds.h
	bf.quad(c, {px - 6, py - 6, 12, 12}, {}, 6, {0, 0, 0, 1}, 3)
	bf.quad(c, {px - 5, py - 5, 10, 10}, {}, 5, {1, 1, 1, 1}, 1.5)
}

@(private) picker_hue :: proc(c: bf.Canvas, v: ^Slider_View) { picker_strip(c, v, false) }
@(private) picker_alpha :: proc(c: bf.Canvas, v: ^Slider_View) { picker_strip(c, v, true) }

@(private) picker_strip :: proc(c: bf.Canvas, v: ^Slider_View, $alpha: bool) {
	STEPS :: 24
	w := c.bounds.w / STEPS
	r, g, b: f32
	when alpha {
		x := cast(^Picker_Ctx)v.user
		r, g, b = hsv_to_rgb(x.st.h, x.st.s, x.st.v)
	}
	for i in 0 ..< STEPS {
		t := (f64(i) + 0.5) / STEPS
		a: f32 = 1
		when alpha do a = f32(t)
		else do r, g, b = hsv_to_rgb(t, 1, 1)
		bf.quad(c, {f32(i) * w, 4, w + 0.5, c.bounds.h - 8}, {r, g, b, a})
	}
	at := clamp(slider_pos(c, v, v.value[1]) - 3, 0, c.bounds.w - 6)
	bf.quad(c, {at, 0, 6, c.bounds.h}, {1, 1, 1, 1}, 3, {0, 0, 0, 1}, 1)
}
