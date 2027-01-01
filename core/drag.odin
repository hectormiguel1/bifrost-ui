package core

import bf "shared:bifrost"

// Retained per draggable, under its id.
Drag :: struct {
	value, saved: [4]f64, // shown, and from before the drag
	active:       bool,
	part:         int,    // what the press took: a thumb, a clip edge, a key
	grab:         [2]f64, // where the press landed
	id, tag:      u64,    // what the press took: the caller's id, and a hash of what else names it; zero is none
	count:        int,    // the caller's slice length at the press, checked when id is zero
}

// One per draggable per frame, as its Style.user. Every draggable in the package shares this
// release rule: a press arms the drag, a release commits it when Bifröst says this element held
// the press, and any other release rolls it back.
Dragger :: struct {
	ui:    ^bf.UI,
	el:    bf.Element,
	d:     ^Drag,
	// optional, at the press: picks d.part and loads its value; false refuses
	take:  proc(g: ^Dragger, ev: bf.Event) -> bool,
	seek:  proc(g: ^Dragger, ev: bf.Event, down: bool) -> bool, // moves d.value to the pointer; false leaves it
	keys:  proc(g: ^Dragger, ev: bf.Event) -> bool,
	apply: proc(g: ^Dragger, phase: Phase), // writes d.value to the caller and reports
	same:  proc(g: ^Dragger) -> bool, // optional: false once the caller has replaced the item the drag took
}

// Call at build once seek and apply are set and apply can run.
drag_keep :: proc(ui: ^bf.UI, id: u64, g: ^Dragger) -> ^Drag {
	d, _ := bf.keep(ui, id, Drag)
	g.ui, g.d = ui, d
	// A rebuild without the press: the capture ended between frames.
	if d.active && !bf.captured(ui, id) do drag_cancel(g)
	return d
}

drag_style :: proc(s: ^bf.Style, id: u64, g: ^Dragger, paint: proc(c: bf.Canvas, user: rawptr) = nil) {
	s.id, s.focusable, s.aux_buttons = id, true, true // aux_buttons delivers .Blur
	hook(g.ui, s, g, on_event = drag_event, paint = paint)
}

drag_cancel :: proc(g: ^Dragger) {
	// The caller replaced the item, so it is not ours to write: the drag just ends.
	if drag_moved(g) {
		g.d.active = false
		return
	}
	g.d.value, g.d.active = g.d.saved, false
	g.apply(g, .Cancel)
}

drag_moved :: proc(g: ^Dragger) -> bool {
	return g.same != nil && !g.same(g)
}

drag_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	g := cast(^Dragger)user
	d := g.d
	#partial switch ev.kind {
	case .Blur:
		if !d.active do return false
		drag_cancel(g)
	case .Down:
		// A press on a child bubbles here without capturing this element.
		if ev.button != .Primary || !bf.captured(g.ui, id) do return false
		if d.active do drag_cancel(g)
		d.grab = {f64(ev.x), f64(ev.y)}
		if g.take != nil && !g.take(g, ev) do return false
		before := d.value
		if !g.seek(g, ev, true) do return false
		d.saved, d.active = before, true
		g.apply(g, .Preview)
	case .Move:
		if !d.active || ev.button != .Primary do return false
		if !bf.captured(g.ui, id) || drag_moved(g) {
			drag_cancel(g)
		} else if g.seek(g, ev, false) {
			g.apply(g, .Preview)
		}
	case .Up:
		if !d.active || ev.button != .Primary do return false
		// Only the element that held the press may commit.
		if bf.released_from(g.ui) == id && !drag_moved(g) && g.seek(g, ev, false) {
			d.active = false
			g.apply(g, .Commit)
		} else {
			drag_cancel(g)
		}
	case .Key_Down:
		// A live drag takes no keys, and the key that finds it abandoned only cancels it.
		if !d.active do return ev.key != .Escape && g.keys != nil && g.keys(g, ev)
		if ev.key == .Escape || !bf.captured(g.ui, id) {
			drag_cancel(g)
			// Escape cleared the focus; an overlay around this element needs it to stay inside.
			if ev.key == .Escape do g.ui.state.focused = id
		}
	case: return false
	}
	return true
}

// Where pos falls along a span, 0..1. False when the event or the bounds are not usable numbers.
axis :: proc(pos, start, size: f32) -> (t: f64, ok: bool) {
	t = (f64(pos) - f64(start)) / f64(size)
	return clamp(t, 0, 1), finite(t) && size > 0 && finite(f64(size))
}

// A positive finite number, else zero.
positive :: proc(x: f64) -> f64 {
	return x if x > 0 && finite(x) else 0
}

// True when r is finite, ordered and no wider than an f64 holds.
valid_span :: proc(r: [2]f64) -> bool {
	return finite(r[0]) && finite(r[1]) && r[1] > r[0] && finite(r[1] - r[0])
}

// r when it is a span, else lo..hi, padded when the two are equal, else 0..1.
fit_range :: proc(r: [2]f64, lo, hi: f64) -> [2]f64 {
	if valid_span(r) do return r
	if valid_span({lo, hi}) do return {lo, hi}
	pad := max(abs(lo) * 1e-6, 1.0)
	padded := [2]f64{lo - pad, hi + pad}
	return padded if hi >= lo && valid_span(padded) else {0, 1}
}
