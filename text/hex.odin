package ui_text

import bf "shared:bifrost"
import bft "shared:bifrost/text"
import "base:runtime"
import "core:fmt"
import "../core"

Hex :: struct {
	selection: ^[2]int, // inclusive byte range. Last below first means empty.
	cursor:    ^int,    // optional active byte. Write an offset to jump, or -1 to clear.
	base:      int,     // address of the first byte
	columns:   int,     // bytes per row; 0 is 16, at most 256
	height:    f32,     // 0 fills the parent
	style:     bf.Style,
	on_select: proc(user: rawptr, sel: [2]int), // optional; called when the user changes the selection, never for the caller's own writes
	user:      rawptr,                          // passed to on_select
}

HEX_PAD :: f32(8)

// Characters before the first byte: eight address digits and two spaces.
HEX_ADDRESS :: 10

Hex_State :: struct {
	using view: core.View,
	sel:        [2]int,
	pivot, at:  int, // where the selection started and where it ends now
	reveal:     bool,
	seen:       [2]int, // the selection the view last wrote or read; a different one came from the caller
}

@(private) Hex_Ctx :: struct {
	ui:        ^bf.UI,
	id, theme_key: u64,
	alloc:     runtime.Allocator, // frame memory, captured before any row builds
	data:      []u8,
	base:      int, // address of the first byte
	st:        ^Hex_State,
	sel:       ^[2]int,
	cursor:    ^int,
	el:        bf.Element,
	th:        core.Theme,
	cols:      int,
	built_scroll, left: f32,
	cw, row_h: f32, // character advance and row height
	on_select: proc(user: rawptr, sel: [2]int),
	user:      rawptr,
}

@(private) Hex_Row :: struct {
	x:   ^Hex_Ctx,
	row: int,
}

// Bytes as an address, hex pairs and text, in monospace. Only rows in view are built. Click or
// drag to select, Shift click to extend. Arrows move the cursor by byte or row, PageUp and PageDown
// by a view, Home and End to the ends of its row, Ctrl+Home and Ctrl+End to the ends of the data.
// Shift extends the selection with any of them.
hex_view :: proc(parent: bf.Element, th: core.Theme, id: u64, data: []u8, o := Hex{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	st, created := bf.keep(ui, id, Hex_State)
	if created do st.sel, st.seen = {0, -1}, {0, -1}
	// A buffer that shrank pulls the retained pivot and end onto its last byte.
	last := max(len(data) - 1, 0)
	st.pivot, st.at = min(st.pivot, last), min(st.at, last)
	x := bf.frame_new(ui, Hex_Ctx)
	x^ = {
		ui = ui, id = id, alloc = bf.frame_allocator(ui), data = data, base = o.base, st = st, th = th,
		row_h = core.row_height(th) - 4, on_select = o.on_select, user = o.user, cursor = o.cursor,
		theme_key = core.row_theme_key(th),
	}
	x.sel = o.selection if o.selection != nil else &st.sel
	x.cols = clamp(o.columns if o.columns > 0 else 16, 1, 256) // bounds the row buffers
	s := core.style_merge({bg = c.inset, fg = c.text, font_size = th.font.body, focus = c.accent}, o.style)
	x.left = s.padding.left
	x.cw, _ = bft.measure(&ui.font, "0", s.font_size, mono = true)
	s.focusable = true
	core.hook(ui, &s, x, on_event = hex_event)
	if s.disabled do core.inert_disabled(&s)
	// A selection the caller wrote since the last build: its end becomes the cursor, shown before this build.
	previous := st.at if st.seen[1] >= st.seen[0] else -1
	if o.cursor != nil && o.cursor^ != previous && x.sel^ == st.seen {
		at := clamp(o.cursor^, -1, len(data) - 1)
		x.sel^ = {max(0, at), at}
	}
	if x.sel^ != st.seen {
		st.pivot, st.at = clamp(x.sel[0], 0, last), clamp(max(x.sel[1], x.sel[0]), 0, last) // empty keeps the cursor on its first byte
		st.seen, st.reveal = x.sel^, true
	}
	if o.cursor != nil do o.cursor^ = st.at if x.sel[1] >= x.sel[0] && len(data) > 0 else -1
	if st.reveal && len(data) > 0 {
		h := o.height if o.height > 0 else s.height
		if h <= 0 do h = st.view.h // fills the parent: the height the last paint measured
		if h > 0 && h <= max(f32) {
			hex_reveal(st, x.cols, x.row_h, h)
			st.reveal = false
		}
	}
	x.el = core.view_list(parent, id, &st.view, (len(data) + x.cols - 1) / x.cols, x.row_h, o.height, hex_row, x, s)
	x.built_scroll = st.scroll.y - s.padding.top
	return x.el
}

// Scrolls the least that shows the cursor's row in a viewport h high.
@(private) hex_reveal :: proc(st: ^Hex_State, cols: int, row_h, h: f32) {
	top := f32(st.at / cols) * row_h
	st.scroll.y = clamp(st.scroll.y, top + row_h - h, top)
}

// Rows a page moves by, as bytes: the viewport height in rows, at least one row.
@(private) hex_page :: proc(x: ^Hex_Ctx) -> int {
	rows := f64(bf.bounds(x.el).h) / f64(x.row_h)
	if !core.finite(rows) || rows < 1 do return x.cols
	return int(min(rows, f64(len(x.data)))) * x.cols
}

@(private) hex_row :: proc(row: bf.Element, index: int, user: rawptr) {
	x := cast(^Hex_Ctx)user
	k := bf.frame_new(x.ui, Hex_Row)
	k^ = {x, index}
	line := bf.div(row, {direction = .Row, align = .Center, grow = 1, padding = bf.xy(HEX_PAD, 0), paint = hex_paint, user = k})
	first := index * x.cols
	bytes := x.data[first:min(first + x.cols, len(x.data))]
	key := bf.hash_values(x.base + first, x.cols, x.cw, string(bytes), x.theme_key)
	core.cached_row(line, x.id, index, key, hex_cells, x)
}

@(private) hex_cells :: proc(line: bf.Element, index: int, user: rawptr) {
	x := cast(^Hex_Ctx)user
	first := index * x.cols
	bytes := x.data[first:min(first + x.cols, len(x.data))]
	digits := "0123456789ABCDEF"
	// One buffer holds the row's hex pairs, then its text.
	n := len(bytes)
	buf, err := make([]u8, 4 * n, x.alloc)
	assert(err == nil, "hex_cells: out of memory")
	hex, text := buf[:3 * n], buf[3 * n:]
	for b, i in bytes {
		hex[i * 3], hex[i * 3 + 1], hex[i * 3 + 2] = digits[b >> 4], digits[b & 15], ' '
		text[i] = b if b >= ' ' && b < 127 else '.'
	}
	muted := x.th.colors.muted
	address := fmt.aprintf("%08X", x.base + first, allocator = x.alloc)
	bf.label(line, address, {width = HEX_ADDRESS * x.cw, mono = true, fg = muted})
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
	if !core.finite(row) || !core.finite(char) || len(x.data) == 0 do return -1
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
		// Ctrl only changes Home and End, which jump to the ends of the data.
		if len(x.data) == 0 || ev.alt || ev.super || (ev.ctrl && ev.key != .Home && ev.key != .End) do return false
		at, last := st.at, len(x.data) - 1
		#partial switch ev.key {
		case .Left:      at -= 1
		case .Right:     at += 1
		case .Up:        at -= x.cols
		case .Down:      at += x.cols
		case .Page_Up:   at -= hex_page(x)
		case .Page_Down: at += hex_page(x)
		case .Home:      at = 0 if ev.ctrl else at - at % x.cols
		case .End:       at = last if ev.ctrl else min(at - at % x.cols + x.cols - 1, last)
		case: return false
		}
		st.at = clamp(at, 0, last)
		if !ev.shift do st.pivot = st.at
		if h := bf.bounds(x.el).h; h > 0 do hex_reveal(st, x.cols, x.row_h, h)
	case: return false
	}
	next := [2]int{min(st.pivot, st.at), max(st.pivot, st.at)}
	changed := next != x.sel^
	x.sel^, st.seen = next, next
	if x.cursor != nil do x.cursor^ = st.at
	if changed && x.on_select != nil do x.on_select(x.user, next)
	return true
}
