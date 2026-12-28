package ui_animation

import bf "bifrost:."
import "../controls"
import "../core"

Curve_Key :: struct {
	t, v: f64,
	// Set a nonzero id if the key slice changes length during a drag; with id zero, a length change drops the drag unwritten.
	id:   u64, // zero is none. A drag that loses its key to a shift is told apart by this
}

Interp :: enum {Linear, Cubic}

// The curve's value at t. Keys are sorted by t and the end values hold outside them. Cubic is a
// Catmull-Rom spline through the keys.
curve_eval :: proc(keys: []Curve_Key, t: f64, interp := Interp.Linear) -> f64 {
	n := len(keys)
	if n == 0 do return 0
	if n == 1 || !(t > keys[0].t) do return keys[0].v
	if t >= keys[n - 1].t do return keys[n - 1].v
	lo, hi := 1, n - 1
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if keys[mid].t < t do lo = mid + 1
		else do hi = mid
	}
	return curve_segment(keys, lo, t, interp)
}

@(private) curve_segment :: proc(keys: []Curve_Key, i: int, t: f64, interp: Interp) -> f64 {
	a, b := keys[i - 1], keys[i]
	if !(b.t > a.t) do return b.v
	u := (t - a.t) / (b.t - a.t)
	if interp == .Linear do return a.v + (b.v - a.v) * u
	before, after := keys[max(i - 2, 0)].v, keys[min(i + 1, len(keys) - 1)].v
	return 0.5 * (2 * a.v + (b.v - before) * u +
		(2 * before - 5 * a.v + 4 * b.v - after) * u * u +
		(3 * a.v - before - 3 * b.v + after) * u * u * u)
}

Curve :: struct {
	interp:           Interp,
	range_t, range_v: [2]f64, // an empty span fits the keys
	playhead:         ^f64,   // a time to mark; nil hides it
	grid:             [2]int, // lines across and down; zero is 8 and 4
	on:               proc(user: rawptr, phase: core.Phase, key: int),
	user:             rawptr,
	style:            bf.Style,
}

@(private) Curve_Ctx :: struct {
	using g: controls.Dragger,
	pts:     []Curve_Key,
	id:      u64,
	o:       Curve,
	th:      core.Theme,
}

// A plot of keys with the curve through them. Drag a key to move it; it stays between its
// neighbours and inside the ranges, and a lost drag puts it back. Arrows nudge the key taken last.
curve_plot :: proc(parent: bf.Element, th: core.Theme, id: u64, keys: []Curve_Key, o := Curve{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	x := bf.frame_new(ui, Curve_Ctx)
	x.pts, x.id, x.o, x.th = keys, id, o, th
	// An empty range takes the span of the keys. A key that is not a number becomes zero.
	for &k in keys {
		k.t, k.v = (k.t if core.finite(k.t) else 0), (k.v if core.finite(k.v) else 0)
	}
	if !controls.valid_span(o.range_t) || !controls.valid_span(o.range_v) {
		lo, hi := Curve_Key{max(f64), max(f64), 0}, Curve_Key{-max(f64), -max(f64), 0}
		for k in keys do lo, hi = {min(lo.t, k.t), min(lo.v, k.v), 0}, {max(hi.t, k.t), max(hi.v, k.v), 0}
		x.o.range_t = curve_range(o.range_t, lo.t, hi.t)
		x.o.range_v = curve_range(o.range_v, lo.v, hi.v)
	}
	if x.o.grid[0] <= 0 do x.o.grid[0] = 8
	if x.o.grid[1] <= 0 do x.o.grid[1] = 4
	x.take, x.seek, x.keys, x.apply, x.same = curve_take, curve_seek, curve_keys, curve_apply, curve_same
	d := controls.drag_keep(ui, id, x)
	// The dragged key is gone, or another key has shifted into its place: its value must not move onto it.
	if d.active && (d.part >= len(keys) || controls.drag_moved(x)) do controls.drag_cancel(x)
	if d.part >= len(keys) do d.part = 0
	if !d.active && len(keys) > 0 do d.value[0], d.value[1] = keys[d.part].t, keys[d.part].v
	s := core.style_merge({height = 160, radius = th.radii.small, clip = true, bg = c.inset, focus = c.accent}, o.style)
	controls.drag_style(&s, id, x, curve_paint)
	if s.disabled do core.inert_disabled(&s) // drops the key events with the presses
	x.el = bf.div(parent, s)
	return x.el
}

// The range as given when it is a span, else lo..hi, else 0..1.
@(private) curve_range :: proc(range: [2]f64, lo, hi: f64) -> [2]f64 {
	if controls.valid_span(range) do return range
	if !(core.finite(lo) && core.finite(hi) && hi >= lo) do return {0, 1}
	inferred := [2]f64{lo, hi if hi > lo else lo + 1}
	if lo == hi && inferred[1] == lo {
		pad := max(abs(lo) * 1e-6, 1.0)
		inferred = {lo - pad, hi + pad}
	}
	return inferred if controls.valid_span(inferred) else {0, 1}
}

// Where a key sits in the plot, in pixels from its top left.
@(private) curve_at :: proc(x: ^Curve_Ctx, k: Curve_Key, w, h: f32) -> (px, py: f32) {
	rt, rv := x.o.range_t, x.o.range_v
	return f32((k.t - rt[0]) / (rt[1] - rt[0])) * w, f32(1 - (k.v - rv[0]) / (rv[1] - rv[0])) * h
}

// The press takes the nearest key within ten pixels, or nothing.
@(private) curve_take :: proc(g: ^controls.Dragger, ev: bf.Event) -> bool {
	x := cast(^Curve_Ctx)g
	b := bf.bounds(g.el)
	best, reach := -1, f32(10 * 10)
	for k, i in x.pts {
		px, py := curve_at(x, k, b.w, b.h)
		dx, dy := px + b.x - ev.x, py + b.y - ev.y
		if dist := dx * dx + dy * dy; dist <= reach do best, reach = i, dist
	}
	if best < 0 do return false
	g.d.part, g.d.id, g.d.count = best, x.pts[best].id, len(x.pts)
	g.d.value[0], g.d.value[1] = x.pts[best].t, x.pts[best].v
	return true
}

// Whether the key the drag took is still at its index and unchanged. A removed key counts as still
// the same here: curve_plot cancels it, and the cancel writes nothing. With a zero id, a key still there
// after any change in the key count counts as changed, since its values alone cannot tell it apart.
@(private) curve_same :: proc(g: ^controls.Dragger) -> bool {
	x := cast(^Curve_Ctx)g
	if g.d.part >= len(x.pts) do return true
	if g.d.id == 0 && len(x.pts) != g.d.count do return false
	k := x.pts[g.d.part]
	return (g.d.id == 0 || k.id == g.d.id) && k.t == g.d.value[0] && k.v == g.d.value[1]
}

@(private) curve_seek :: proc(g: ^controls.Dragger, ev: bf.Event, down: bool) -> bool {
	x := cast(^Curve_Ctx)g
	b := bf.bounds(g.el)
	fx := controls.axis(ev.x, b.x, b.w) or_return
	fy := controls.axis(ev.y, b.y, b.h) or_return
	if down do return true // The press only takes hold of the key.
	rt, rv := x.o.range_t, x.o.range_v
	curve_set(x, rt[0] + fx * (rt[1] - rt[0]), rv[1] - fy * (rv[1] - rv[0]))
	return true
}

// Holds the taken key between its neighbours and inside the ranges.
@(private) curve_set :: proc(x: ^Curve_Ctx, t, v: f64) {
	i, keys := x.d.part, x.pts
	lo := keys[i - 1].t if i > 0 else x.o.range_t[0]
	hi := keys[i + 1].t if i + 1 < len(keys) else x.o.range_t[1]
	x.d.value[0] = clamp(t, lo, max(lo, hi))
	x.d.value[1] = clamp(v, x.o.range_v[0], x.o.range_v[1])
}

@(private) curve_keys :: proc(g: ^controls.Dragger, ev: bf.Event) -> bool {
	x := cast(^Curve_Ctx)g
	if len(x.pts) == 0 do return false
	rt, rv := x.o.range_t, x.o.range_v
	t, v := g.d.value[0], g.d.value[1]
	scale: f64 = 0.1 if ev.shift else 0.01
	#partial switch ev.key {
	case .Left:  t -= (rt[1] - rt[0]) * scale
	case .Right: t += (rt[1] - rt[0]) * scale
	case .Down:  v -= (rv[1] - rv[0]) * scale
	case .Up:    v += (rv[1] - rv[0]) * scale
	case: return false
	}
	curve_set(x, t, v)
	g.apply(g, .Commit)
	return true
}

@(private) curve_apply :: proc(g: ^controls.Dragger, phase: core.Phase) {
	x := cast(^Curve_Ctx)g
	if g.d.part < len(x.pts) do x.pts[g.d.part].t, x.pts[g.d.part].v = g.d.value[0], g.d.value[1]
	if x.o.on != nil do x.o.on(x.o.user, phase, g.d.part)
}

@(private) curve_paint :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Curve_Ctx)user
	w, h := c.bounds.w, c.bounds.h
	if w <= 0 || h <= 0 || !core.finite(f64(w)) || !core.finite(f64(h)) do return
	col := x.th.colors
	rt, rv := x.o.range_t, x.o.range_v
	dt, dv := rt[1] - rt[0], rv[1] - rv[0]
	inv_t, inv_dt, inv_v := 1 / f64(w), 1 / dt, 1 / dv
	mul_t, mul_v := core.finite(inv_dt), core.finite(inv_v)
	for i in 1 ..< x.o.grid[0] do bf.quad(c, {f32(i) * w / f32(x.o.grid[0]), 0, 1, h}, col.divider)
	for i in 1 ..< x.o.grid[1] do bf.quad(c, {0, f32(i) * h / f32(x.o.grid[1]), w, 1}, col.divider)
	// One sample every two pixels; each quad spans to the next sample so steep parts stay joined.
	STEP :: f32(2)
	last: f32
	keys, seg := x.pts, 1
	for px := f32(0); px <= w && len(keys) > 0; px += STEP {
		t := rt[0] + f64(f32(f64(px) * inv_t)) * dt
		v := keys[0].v
		if len(keys) > 1 && t > keys[0].t {
			if t >= keys[len(keys) - 1].t {
				v = keys[len(keys) - 1].v
			} else {
				for seg + 1 < len(keys) && keys[seg].t < t do seg += 1
				v = curve_segment(keys, seg, t, x.o.interp)
			}
		}
		y := (v - rv[0]) * inv_v if mul_v else (v - rv[0]) / dv
		py := f32(1 - y) * h
		if px == 0 do last = py
		bf.quad(c, {px, min(py, last) - 1, STEP, abs(py - last) + 2}, col.accent)
		last = py
	}
	if x.o.playhead != nil && core.finite(x.o.playhead^) {
		offset := x.o.playhead^ - rt[0]
		px := f32(offset * inv_dt if mul_t else offset / dt) * w
		bf.quad(c, {px, 0, 1.5, h}, col.warning)
	}
	live := x.d.active || bf.focused(c.ui) == x.id
	for k, i in x.pts {
		t, v := k.t - rt[0], k.v - rv[0]
		px := f32(t * inv_dt if mul_t else t / dt) * w
		py := f32(1 - (v * inv_v if mul_v else v / dv)) * h
		taken := live && i == x.d.part
		bf.quad(c, {px - 4, py - 4, 8, 8}, col.warning if taken else col.text, 2, col.inset, 1)
	}
}
