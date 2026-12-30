package core

import bf "bifrost:."
import "core:hash"
import "core:mem"
import "core:time"

// Keys must be unique and nonzero. Zero denotes no selection.
Row_Key :: #type proc(user: rawptr, row: int) -> u64

DOUBLE_CLICK :: 400 * time.Millisecond

// Scroll position and measured height of a virtual list.
View :: struct {
	scroll: bf.Scroll,
	h:      f32,
	follow: bool, // log_view was following its last entry
}

@(private) view_measure :: proc(c: bf.Canvas, user: rawptr) {
	v := cast(^View)user
	if v.h != c.bounds.h {
		v.h = c.bounds.h
		bf.notify(c.ui)
	}
}

// bf.list with an optional height. Zero fills a parent that gives the list room, one frame late:
// the wrapper measures itself while painting and the next frame builds that many rows.
view_list :: proc(
	parent: bf.Element, id: u64, v: ^View, count: int, row_h, height: f32,
	render: bf.List_Row, user: rawptr, style := bf.Style{},
) -> bf.Element {
	n := max(count, 0)
	fixed := height if height > 0 else style.height
	host, h := parent, fixed
	if !(fixed > 0 && fixed <= max(f32)) {
		host = bf.div(parent, {grow = 1, shrink = 1, clip = true, align = .Stretch, paint = view_measure, user = v})
		h = v.h
	}
	s := style
	if h > 0 && f32(n) * row_h + s.padding.top + s.padding.bottom > h {
		s.id, s.scroll = id, &v.scroll
		with_bar(parent.ui, &s, s.fg)
	}
	return bf.list(host, id, &v.scroll, n, row_h, h, render, user, s)
}

// Retained per row list.
Rows :: struct {
	using view:     View,
	cursor, pivot:  int,
	last_cursor:    int,  // the cursor the last reveal showed, -1 at first; a cursor that moves to another row scrolls it into view
	hover, armed:   int, // row under the pointer, and under the press; -1 is none
	clicked:        int, // last clicked row, for the double click
	clicked_at:     time.Tick,
}

// One per row list per frame. The list element takes the pointer and the keys itself, so rows
// that scroll out of the built range lose nothing.
Rows_Ctx :: struct {
	ui:       ^bf.UI,
	r:        ^Rows,
	el:       bf.Element,
	id:       u64,
	count:    int,
	row_h:    f32,
	cursor:   ^int,   // the caller's, else r.cursor
	built_scroll: f32, // the scroll the built rows are drawn at; a scroll since then is not on screen yet
	top:      f32, // the list's top padding: row 0 starts this far below the list's edge
	selected: []bool, // multi-select flags; nil is single select
	quick:    bool,   // a menu: the pointer moves the cursor and one click activates
	enabled:  proc(owner: rawptr, row: int) -> bool,
	moved:    proc(owner: rawptr, row: int),
	tint:     proc(owner: rawptr, row: int) -> bf.Color, // fill of a row that is neither selected nor hovered
	activate: proc(owner: rawptr, row: int),
	keys:     proc(owner: rawptr, ev: bf.Event) -> bool,           // runs before the list's own keys
	press:    proc(owner: rawptr, row: int, ev: bf.Event) -> bool, // true takes the press
	pointer:  proc(owner: rawptr),                                 // before a pointer event reads rows
	render:   bf.List_Row,
	revision: Row_Revision,
	revision_user: rawptr,
	row_key: Row_Key,
	owner:    rawptr,
	th:       Theme,
	disabled: bool,
}

rows :: proc(
	parent: bf.Element, th: Theme, id: u64, c: ^Rows_Ctx, height: f32, style := bf.Style{},
) -> bf.Element {
	ui := parent.ui
	c.ui, c.id, c.th = ui, id, th
	if !(c.row_h > 0 && c.row_h <= max(f32)) do c.row_h = row_height(th) // bf.list needs a finite, positive row
	if c.cursor == nil do c.cursor = &c.r.cursor
	c.cursor^ = clamp(c.cursor^, -1, c.count - 1)
	if bf.pressed(ui) != id do c.r.armed = -1
	if bf.hovered(ui) != id do c.r.hover = -1
	s := style_merge({fg = th.colors.text, font_size = th.font.body, focus = th.colors.accent}, style)
	s.focusable = true
	c.top = s.padding.top
	hook(ui, &s, c, on_event = rows_event, on_click = rows_click)
	c.disabled = s.disabled
	if c.disabled do inert_disabled(&s)
	// A cursor the caller moved is scrolled to. The viewport height is known from the list or from the last paint.
	vh := height if height > 0 else s.height
	if vh == 0 do vh = c.r.h
	// Until the height is known the cursor waits: last_cursor stays behind it, so the first frame with a height reveals it.
	if vh > 0 && c.cursor^ != c.r.last_cursor {
		if rows_ok(c, c.cursor^) {
			top := f32(c.cursor^) * c.row_h
			c.r.scroll.y = clamp(c.r.scroll.y, top + c.row_h - vh, top)
		}
		c.r.last_cursor = c.cursor^
	}
	c.el = view_list(parent, id, &c.r.view, c.count, c.row_h, height, rows_row, c, s)
	c.built_scroll = c.r.scroll.y
	return c.el
}

rows_ok :: proc(c: ^Rows_Ctx, row: int) -> bool {
	return row >= 0 && row < c.count && (c.enabled == nil || c.enabled(c.owner, row))
}

@(private) rows_at :: proc(c: ^Rows_Ctx, y: f32) -> int {
	t := f64(y - bf.bounds(c.el).y - c.top + c.built_scroll) / f64(c.row_h)
	return int(t) if finite(t) && t >= 0 && t < f64(c.count) else -1
}

// The next enabled row from one past `from` in direction dir, or -1.
rows_step :: proc(c: ^Rows_Ctx, from, dir: int) -> int {
	for i := from + dir; i >= 0 && i < c.count; i += dir {
		if rows_ok(c, i) do return i
	}
	return -1
}

rows_select :: proc(c: ^Rows_Ctx, row: int, extend := false, toggle := false) {
	c.cursor^, c.r.last_cursor = row, row
	if c.selected != nil {
		if toggle {
			if row < len(c.selected) do c.selected[row] = !c.selected[row]
		} else {
			lo, hi := min(c.r.pivot, row), max(c.r.pivot, row)
			for &on, i in c.selected do on = lo <= i && i <= hi if extend else i == row
		}
		if !extend do c.r.pivot = row
	}
	// Scroll only as far as it takes to show the row.
	top, sc := f32(row) * c.row_h, &c.r.scroll
	sc.y = clamp(sc.y, top + c.row_h - bf.bounds(c.el).h, top)
	if c.moved != nil do c.moved(c.owner, row)
}

@(private) rows_row :: proc(row: bf.Element, index: int, user: rawptr) {
	c := cast(^Rows_Ctx)user
	col := c.th.colors
	s := bf.Style{direction = .Row, align = .Center, grow = 1, padding = bf.xy(c.th.space.md, 0), gap = c.th.space.md}
	// The thumb occupies the trailing row inset. Keep table cells aligned with their headers.
	if c.r.scroll.limit > 0 do s.padding.right = max(0, s.padding.right - BAR_WIDTH)
	multi := c.selected != nil
	if (index < len(c.selected) && c.selected[index]) || (!multi && index == c.cursor^) {
		s.bg = col.selected
	} else if index == c.r.hover && rows_ok(c, index) {
		s.bg = col.hover
	} else if c.tint != nil {
		s.bg = c.tint(c.owner, index)
	}
	if multi && index == c.cursor^ && bf.focused(c.ui) == c.id do s.border, s.border_width = col.accent, 1
	if c.disabled do s.disabled, s.fg = true, col.text // keep caller cells disabled without double-dimming fg
	body := bf.div(row, s)
	if c.revision != nil {
		if rev := c.revision(c.revision_user, index); rev != 0 {
			if c.row_key != nil do rev = bf.hash_values(c.row_key(c.revision_user, index), rev)
			cached_row(body, c.id, index, rev, c.render, c.owner)
			return
		}
	}
	c.render(body, index, c.owner)
}

rows_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	c := cast(^Rows_Ctx)user
	r := c.r
	if c.pointer != nil && (ev.kind == .Move || ev.kind == .Down || ev.kind == .Up) do c.pointer(c.owner)
	#partial switch ev.kind {
	case .Move:
		r.hover = rows_at(c, ev.y)
		if c.quick && rows_ok(c, r.hover) {
			c.cursor^, r.last_cursor = r.hover, r.hover
			if c.moved != nil do c.moved(c.owner, r.hover)
		}
	case .Down:
		// A press on an interactive child bubbles here without capturing the list.
		if ev.button != .Primary || !bf.captured(c.ui, id) do return false
		row := rows_at(c, ev.y)
		if !rows_ok(c, row) do return false
		if c.press != nil && c.press(c.owner, row, ev) do return true
		r.armed = row
		rows_select(c, row, ev.shift, ev.ctrl || ev.super)
		return true
	case .Up:
		// on_click follows when the release is over the list. It counts only on the pressed row.
		if rows_at(c, ev.y) != r.armed do r.armed = -1
	case .Key_Down:
		if c.keys != nil && c.keys(c.owner, ev) do return true
		if ev.alt || ev.super && ev.key != .A do return false
		at := c.cursor^
		page := max(1, int(bf.bounds(c.el).h / c.row_h) - 1)
		next := -1
		#partial switch ev.key {
		case .Up:        next = rows_step(c, at, -1)
		case .Down:      next = rows_step(c, at, 1)
		case .Home:      next = rows_step(c, -1, 1)
		case .End:       next = rows_step(c, c.count, -1)
		case .Page_Up:   next = rows_step(c, max(at - page, 0) + 1, -1)
		case .Page_Down: next = rows_step(c, min(at + page, c.count - 1) - 1, 1)
		case .Enter:
			if rows_ok(c, at) && c.activate != nil do c.activate(c.owner, at)
		case .Space:
			if rows_ok(c, at) && c.selected != nil do rows_select(c, at, toggle = true)
		case .A:
			if !(ev.ctrl || ev.super) || c.selected == nil do return false
			for &on in c.selected do on = true
		case: return false
		}
		if next >= 0 do rows_select(c, next, ev.shift && c.selected != nil)
		return true
	}
	return false
}

@(private) rows_click :: proc(user: rawptr, _: u64) {
	c := cast(^Rows_Ctx)user
	if c.pointer != nil do c.pointer(c.owner)
	r := c.r
	row := r.armed
	r.armed = -1
	if row < 0 || c.activate == nil || !rows_ok(c, row) do return // disabled since the press is no pick
	now := time.tick_now()
	if c.quick || (row == r.clicked && time.tick_diff(r.clicked_at, now) < DOUBLE_CLICK) {
		r.clicked = -1
		c.activate(c.owner, row)
	} else {
		r.clicked, r.clicked_at = row, now
	}
}

// A nonzero revision opts a row into reuse. Change it whenever the row's
// content, identity, columns or styling changes. Return zero for a live row.
// Only the row contents are reused. Selection, hover and scrolling stay live.
Row_Revision :: #type proc(user: rawptr, row: int) -> u64

@(private) Row_Build :: struct {
	using widget: bf.Widget(Row_Build),
	index:    int,
	revision: u64,
	render:   bf.List_Row,
	owner:    rawptr,
}

// Hash the fixed array of RGBA values once per view, outside the visible row loop.
row_theme_key :: proc(th: Theme) -> u64 {
	palette := th.colors
	colors := hash.fnv64a(mem.byte_slice(&palette, size_of(Color_Scheme)))
	return bf.hash_values(colors, th.space.md, th.font.caption)
}

// Row content can be reused independently of scrolling and selection.
cached_row :: proc(parent: bf.Element, id: u64, index: int, revision: u64, render: bf.List_Row, owner: rawptr) {
	key := bf.sub(id, "ui.row", u64(index))
	m, created := bf.keep(parent.ui, key, Row_Build)
	if created {
		m.widget = bf.widget(row_revision)
	} else if m.render != render {
		bf.set_state(parent.ui, m.id)
	}
	m.index, m.revision, m.render, m.owner = index, revision, render, owner
	bf.mount(parent, m, build_row)
	m.owner = nil // The callback context belongs to this frame.
}

@(private) build_row :: proc(parent: bf.Element, m: ^Row_Build) {
	m.render(parent, m.index, m.owner)
}

@(private) row_revision :: proc(m: ^Row_Build) -> u64 {
	return m.revision
}

rows_keep :: proc(ui: ^bf.UI, id: u64) -> ^Rows {
	r, created := bf.keep(ui, id, Rows)
	if created do r.cursor, r.last_cursor = -1, -1
	return r
}
