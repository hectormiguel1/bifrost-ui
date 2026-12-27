package ui

import bf "bifrost:."
import bft "bifrost:text"

Hex :: struct {
	selection: ^[2]int, // first and last selected byte; empty when the last is before the first. nil keeps it inside.
	base:      int,     // address of the first byte
	columns:   int,     // bytes per row; 0 is 16, at most 256
	height:    f32,     // 0 fills the parent
	style:     bf.Style,
}

@(private) HEX_PAD :: f32(8)

// Characters before the first byte: eight address digits and two spaces.
@(private) HEX_ADDRESS :: 10

@(private) Hex_State :: struct {
	using view: View,
	sel:        [2]int,
	pivot, at:  int, // where the selection started and where it ends now
}

@(private) Hex_Ctx :: struct {
	ui:    ^bf.UI,
	data:  []u8,
	base:  int, // address of the first byte
	st:    ^Hex_State,
	sel:   ^[2]int,
	el:    bf.Element,
	th:    Theme,
	cols:  int,
	built_scroll, left: f32,
	cw, row_h: f32, // character advance and row height
}

@(private) Hex_Row :: struct {
	x:   ^Hex_Ctx,
	row: int,
}

// Bytes as an address, hex pairs and text, in monospace. Only rows in view are built. Click or
// drag to select, Shift click to extend; arrows move the selection and Shift arrows grow it.
hex_view :: proc(parent: bf.Element, th: Theme, id: u64, data: []u8, o := Hex{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	st, created := bf.keep(ui, id, Hex_State)
	if created do st.sel = {0, -1}
	// A buffer that shrank pulls the retained pivot and end onto its last byte.
	last := max(len(data) - 1, 0)
	st.pivot, st.at = min(st.pivot, last), min(st.at, last)
	x := bf.frame_new(ui, Hex_Ctx)
	x^ = {ui = ui, data = data, base = o.base, st = st, th = th, row_h = row_height(th) - 4}
	x.sel = o.selection if o.selection != nil else &st.sel
	x.cols = clamp(o.columns if o.columns > 0 else 16, 1, 256) // bounds the row buffers
	s := style_merge({bg = c.inset, fg = c.text, font_size = th.font.body, focus = c.accent}, o.style)
	x.left = s.padding.left
	x.cw, _ = bft.measure(&ui.font, "0", s.font_size, mono = true)
	s.focusable = true
	hook(ui, &s, x, on_event = hex_event)
	if s.disabled do inert_disabled(&s)
	x.el = view_list(parent, id, &st.view, (len(data) + x.cols - 1) / x.cols, x.row_h, o.height, hex_row, x, s)
	x.built_scroll = st.scroll.y - s.padding.top
	return x.el
}

@(private) hex_row :: proc(row: bf.Element, index: int, user: rawptr) {
	x := cast(^Hex_Ctx)user
	ui := x.ui
	first := index * x.cols
	bytes := x.data[first:min(first + x.cols, len(x.data))]
	k := bf.frame_new(ui, Hex_Row)
	k^ = {x, index}
	line := bf.div(row, {direction = .Row, align = .Center, grow = 1, padding = bf.xy(HEX_PAD, 0), paint = hex_paint, user = k})
	digits := "0123456789ABCDEF"
	// One buffer holds the row's hex pairs, then its text.
	n := len(bytes)
	buf := bf.frame_slice(ui, u8, 4 * n)
	hex, text := buf[:3 * n], buf[3 * n:]
	for b, i in bytes {
		hex[i * 3], hex[i * 3 + 1], hex[i * 3 + 2] = digits[b >> 4], digits[b & 15], ' '
		text[i] = b if b >= ' ' && b < 127 else '.'
	}
	muted := x.th.colors.muted
	bf.label(line, fstr(ui, "%08X", x.base + first), {width = HEX_ADDRESS * x.cw, mono = true, fg = muted})
	bf.label(line, string(hex), {width = f32(x.cols * 3 + 1) * x.cw, mono = true})
	bf.label(line, string(text), {width = f32(x.cols) * x.cw, mono = true, fg = muted})
}

// Marks the selected bytes of one row, under both the hex pairs and the text.
@(private) hex_paint :: proc(c: bf.Canvas, user: rawptr) {
	k := cast(^Hex_Row)user
	x := k.x
	first := k.row * x.cols
	lo, hi := max(x.sel[0], first) - first, min(x.sel[1], first + x.cols - 1) - first
	if hi < lo do return
	cw, n, fill := x.cw, f32(hi - lo), x.th.colors.selected
	left := HEX_PAD + HEX_ADDRESS * cw
	bf.quad(c, {left + (f32(lo) * 3 - 0.25) * cw, 1, (n * 3 + 2.5) * cw, c.bounds.h - 2}, fill, 2)
	bf.quad(c, {left + f32(x.cols * 3 + 1 + lo) * cw, 1, (n + 1) * cw, c.bounds.h - 2}, fill, 2)
}

// The byte under the pointer, from either the hex pairs or the text. -1 when there is none.
@(private) hex_index :: proc(x: ^Hex_Ctx, ev: bf.Event) -> int {
	b := bf.bounds(x.el)
	row := f64(ev.y - b.y + x.built_scroll) / f64(x.row_h)
	char := f64(ev.x - b.x - x.left - HEX_PAD) / f64(x.cw) - HEX_ADDRESS
	if !finite(row) || !finite(char) || len(x.data) == 0 do return -1
	col := char / 3 if char < f64(x.cols * 3) else char - f64(x.cols * 3 + 1)
	last := len(x.data) - 1
	return min(int(clamp(row, 0, f64(last / x.cols))) * x.cols + int(clamp(col, 0, f64(x.cols - 1))), last)
}

@(private) hex_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	x := cast(^Hex_Ctx)user
	st := x.st
	#partial switch ev.kind {
	case .Down, .Move:
		if ev.button != .Primary || !bf.captured(x.ui, id) do return false
		i := hex_index(x, ev)
		if i < 0 do return false
		if ev.kind == .Down && !ev.shift do st.pivot = i
		st.at = i
	case .Key_Down:
		if len(x.data) == 0 || ev.ctrl || ev.alt || ev.super do return false
		step: int
		#partial switch ev.key {
		case .Left:  step = -1
		case .Right: step = 1
		case .Up:    step = -x.cols
		case .Down:  step = x.cols
		case: return false
		}
		st.at = clamp(st.at + step, 0, len(x.data) - 1)
		if !ev.shift do st.pivot = st.at
		top := f32(st.at / x.cols) * x.row_h
		st.scroll.y = clamp(st.scroll.y, top + x.row_h - bf.bounds(x.el).h, top)
	case: return false
	}
	x.sel^ = {min(st.pivot, st.at), max(st.pivot, st.at)}
	return true
}
