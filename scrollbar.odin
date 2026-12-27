package ui

import bf "bifrost:."

@(private) BAR_WIDTH :: f32(8)

// Only the grab offset survives a frame. Keep the caller's scroll pointer
// with the current callbacks so replacing the model cannot leave a stale borrow.
@(private) Grab :: struct {
	active: bool,
	offset: f32,
}

@(private) Scroll_Bar :: struct {
	ui:     ^bf.UI,
	scroll: ^bf.Scroll,
	grab:   ^Grab,
	ink:    bf.Color,
}

@(private) with_bar :: proc(ui: ^bf.UI, s: ^bf.Style, ink: bf.Color) {
	s.padding.right = max(s.padding.right, BAR_WIDTH)
	grab, _ := bf.keep(ui, bf.sub(s.id, "scroll-thumb"), Grab)
	if !bf.captured(ui, s.id) || s.disabled do grab.active = false
	bar := bf.frame_new(ui, Scroll_Bar)
	bar^ = {ui, s.scroll, grab, ink}
	hook(ui, s, bar, on_event = bar_event, paint = bar_paint)
}

@(private) bar_thumb :: proc(scroll: ^bf.Scroll, h: f32) -> (top, size: f32) {
	// Fractional placement can leave a tiny positive limit on an exact fit.
	if scroll.limit < 0.01 || h <= 0 do return
	size = clamp(h * (h / (h + scroll.limit)), min(18, h / 2), h)
	top = (h - size) * (scroll.y / scroll.limit)
	return
}

@(private) bar_paint :: proc(c: bf.Canvas, user: rawptr) {
	bar := cast(^Scroll_Bar)user
	top, size := bar_thumb(bar.scroll, c.bounds.h)
	if size <= 0 || c.bounds.w < BAR_WIDTH do return
	bf.quad(c, {c.bounds.w - BAR_WIDTH + 2, top, BAR_WIDTH - 4, size},
	        fade(bar.ink, 1 if bar.grab.active else 0.55), 2)
}

@(private) bar_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	bar := cast(^Scroll_Bar)user
	g, ui := bar.grab, bar.ui
	if ev.kind == .Blur || ev.kind == .Key_Down && ev.key == .Escape do g.active = false
	if ev.button != .Primary || (ev.kind != .Down && ev.kind != .Move && ev.kind != .Up) do return false
	if ev.kind != .Down && !g.active do return false
	b := bf.bounds({ui, ui.indices[id]})
	sc := bar.scroll
	top, size := bar_thumb(sc, b.h)
	y := ev.y - b.y
	if ev.kind == .Down {
		g.active = bf.captured(ui, id) && size > 0 && b.w >= BAR_WIDTH && ev.x >= b.x + b.w - BAR_WIDTH
		if !g.active do return false
		g.offset = y - top if top <= y && y < top + size else size / 2
	} else if ev.kind == .Up {
		g.active = false
		if bf.released_from(ui) != id do return false
	} else if !bf.captured(ui, id) {
		g.active = false
		return false
	}
	if size > 0 && size < b.h do sc.y = clamp((y - g.offset) / (b.h - size), 0, 1) * sc.limit
	return true
}
