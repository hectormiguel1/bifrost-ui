package ui

import bf "bifrost:."
import "core:bytes"
import "core:hash"
import "core:mem"
import "core:time"

DOUBLE_CLICK :: 400 * time.Millisecond
TREE_INDENT :: f32(14)

// Scroll position and measured height of a virtual list.
@(private) View :: struct {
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
@(private) view_list :: proc(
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
@(private) Rows :: struct {
	using view:     View,
	cursor, pivot:  int,
	last_cursor:    int,  // the cursor the last reveal showed, -1 at first; a cursor that moves to another row scrolls it into view
	hover, armed:   int, // row under the pointer, and under the press; -1 is none
	clicked:        int, // last clicked row, for the double click
	clicked_at:     time.Tick,
}

// One per row list per frame. The list element takes the pointer and the keys itself, so rows
// that scroll out of the built range lose nothing.
@(private) Rows_Ctx :: struct {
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

@(private) rows :: proc(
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

@(private) rows_ok :: proc(c: ^Rows_Ctx, row: int) -> bool {
	return row >= 0 && row < c.count && (c.enabled == nil || c.enabled(c.owner, row))
}

@(private) rows_at :: proc(c: ^Rows_Ctx, y: f32) -> int {
	t := f64(y - bf.bounds(c.el).y - c.top + c.built_scroll) / f64(c.row_h)
	return int(t) if finite(t) && t >= 0 && t < f64(c.count) else -1
}

// The next enabled row from one past `from` in direction dir, or -1.
@(private) rows_step :: proc(c: ^Rows_Ctx, from, dir: int) -> int {
	for i := from + dir; i >= 0 && i < c.count; i += dir {
		if rows_ok(c, i) do return i
	}
	return -1
}

@(private) rows_select :: proc(c: ^Rows_Ctx, row: int, extend := false, toggle := false) {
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

@(private) rows_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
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

Tile :: struct {
	row, leading, trailing: bf.Element,
}

// A row with a title, an optional subtitle and a slot at each end. A nonzero id makes it clickable
// through style.on_click.
list_tile :: proc(
	parent: bf.Element, th: Theme, id: u64, title: string,
	subtitle := "", selected := false, style := bf.Style{},
) -> (t: Tile) {
	c := th.colors
	base := bf.Style{
		direction = .Row, align = .Center, padding = bf.xy(th.space.md, th.space.xs), radius = th.radii.small,
		min_height = row_height(th) + (th.space.xl if subtitle != "" else 0), fg = c.text, font_size = th.font.body,
	}
	if selected do base.bg = c.selected
	if id != 0 do base.hover, base.pressed, base.focus = c.hover, c.pressed, c.accent
	s := style_merge(base, style)
	s.id, s.focusable = id, id != 0
	off := s.disabled
	if off do inert_disabled(&s)
	t.row = bf.div(parent, s)
	// The slots hold the caller's controls, so they keep the flag raw as before.
	t.leading = bf.div(t.row, {direction = .Row, align = .Center, disabled = off})
	text := bf.div(t.row, {grow = 1, shrink = 1, clip = true, padding = bf.xy(th.space.md, 0)})
	bf.label(text, title)
	if subtitle != "" do bf.label(text, subtitle, {fg = c.muted, font_size = th.font.caption})
	t.trailing = bf.div(t.row, {direction = .Row, align = .Center, gap = th.space.sm, disabled = off})
	return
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
@(private) row_theme_key :: proc(th: Theme) -> u64 {
	palette := th.colors
	colors := hash.fnv64a(mem.byte_slice(&palette, size_of(Color_Scheme)))
	return bf.hash_values(colors, th.space.md, th.font.caption)
}

// Row content can be reused independently of scrolling and selection.
@(private) cached_row :: proc(parent: bf.Element, id: u64, index: int, revision: u64, render: bf.List_Row, owner: rawptr) {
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

List :: struct {
	cursor:     ^int,   // the selected row; nil keeps it inside
	selected:   []bool, // one flag per row turns on multi-select
	activate:   proc(user: rawptr, row: int), // Enter or a double click
	user:       rawptr, // for render and activate
	revision:   Row_Revision,
	height:     f32,    // 0 fills the parent, or style.height when that is set
	row_height: f32,    // 0 is the theme's
	quick:      bool,   // the pointer moves the cursor and one click activates
	style:      bf.Style,
}

@(private) rows_keep :: proc(ui: ^bf.UI, id: u64) -> ^Rows {
	r, created := bf.keep(ui, id, Rows)
	if created do r.cursor, r.last_cursor = -1, -1
	return r
}

// A virtual list. render fills one row; only rows in view are built. Click, Ctrl and Shift click,
// arrows, Home, End, PageUp, PageDown, Space and Ctrl+A select.
list_view :: proc(parent: bf.Element, th: Theme, id: u64, count: int, render: bf.List_Row, o := List{}) -> bf.Element {
	r := rows_keep(parent.ui, id)
	c := bf.frame_new(parent.ui, Rows_Ctx)
	c^ = {
		r = r, count = count, row_h = o.row_height, cursor = o.cursor, selected = o.selected,
		activate = o.activate, render = render, owner = o.user, quick = o.quick,
		revision = o.revision, revision_user = o.user,
	}
	return rows(parent, th, id, c, o.height, o.style)
}

Tree_Node :: struct {
	label: string,
	depth: int, // 0 is a root. A node's children follow it, one deeper.
	badge: string,
	tone:  Tone,
}

Tree :: struct {
	expanded: []bool, // one per node; nil keeps the flags inside
	cursor:   ^int,   // the selected node; nil keeps it inside
	activate: proc(user: rawptr, node: int), // Enter or a double click
	user:     rawptr,
	height:   f32,    // 0 fills the parent
	style:    bf.Style,
}

@(private) Tree_State :: struct {
	using rows: Rows,
	node:       int,
	open:       [dynamic]bool,
	visible:    [dynamic]int,
	last_node:  int, // the node the cursor last revealed; a cursor on a new node reveals even on the row it had
}

@(private) Tree_Ctx :: struct {
	using rc: Rows_Ctx,
	nodes:    []Tree_Node,
	badge_key: u64,
	open:     []bool,
	visible:  []int, // row to node
	node:     ^int,
	row:      int,   // the cursor in rows
	on_activate: proc(user: rawptr, node: int),
	user:        rawptr,
}

// Nodes in depth-first order. Right and Left open, close and walk; a click on the arrow toggles.
// The pointer and key handlers read nodes, so keep the slice until the next frame is built.
tree_view :: proc(parent: bf.Element, th: Theme, id: u64, nodes: []Tree_Node, o := Tree{}) -> bf.Element {
	ui := parent.ui
	st, created := bf.keep(ui, id, Tree_State, proc(p: rawptr) {
		st := cast(^Tree_State)p
		delete(st.open)
		delete(st.visible)
	})
	if created {
		st.node, st.last_node = -1, -1
		st.open.allocator, st.visible.allocator = ui.allocator, ui.allocator
	}
	c := bf.frame_new(ui, Tree_Ctx)
	c.nodes, c.on_activate, c.user, c.open = nodes, o.activate, o.user, o.expanded
	c.badge_key = row_theme_key(th)
	if c.open == nil {
		resize(&st.open, len(nodes))
		c.open = st.open[:]
	}
	assert(len(c.open) == len(nodes), "tree_view: one expanded flag per node")
	c.node = o.cursor if o.cursor != nil else &st.node
	target := c.node^
	n := len(nodes)
	c.row = -1
	#assert(size_of(bool) == 1) // the flags are read as bytes below
	if bytes.index_byte(transmute([]u8)c.open, 0) < 0 {
		if target >= 0 && target < n do c.row = target
	} else {
		err := non_zero_resize(&st.visible, n)
		assert(err == nil)
		// Nodes deeper than `closed` sit inside a collapsed node.
		closed := max(int)
		n = 0
		for &node, i in nodes {
			if node.depth > closed do continue
			closed = max(int) if c.open[i] else node.depth
			if i == target do c.row = n
			st.visible[n] = i
			n += 1
		}
		c.visible = st.visible[:n]
	}
	c.r, c.count, c.cursor = &st.rows, n, &c.row
	c.moved, c.activate, c.keys, c.press, c.render, c.owner = tree_moved, tree_activate, tree_keys, tree_press, tree_row, c
	// Rows reveal when the cursor's row changes. Here a row change alone does not count: only a new node
	// does, so the cursor's old row is compared as the row of the node it had.
	st.rows.last_cursor = c.row if c.node^ == st.last_node else -1
	el := rows(parent, th, id, &c.rc, o.height, o.style)
	if c.row >= 0 && st.rows.last_cursor == c.row do st.last_node = tree_node_at(c, c.row) // rows revealed it, or it was already shown
	return el
}

@(private) tree_node_at :: proc(c: ^Tree_Ctx, row: int) -> int {
	return row if c.visible == nil else c.visible[row]
}

@(private) tree_parent :: proc(c: ^Tree_Ctx, node: int) -> bool {
	return node + 1 < len(c.nodes) && c.nodes[node + 1].depth > c.nodes[node].depth
}

// The rows change, so the finished tree no longer matches the nodes.
@(private) tree_toggle :: proc(c: ^Tree_Ctx, node: int) {
	c.open[node] = !c.open[node]
	bf.invalidate(c.ui)
}

@(private) tree_moved :: proc(owner: rawptr, row: int) {
	c := cast(^Tree_Ctx)owner
	c.node^ = tree_node_at(c, row)
}

@(private) tree_activate :: proc(owner: rawptr, row: int) {
	c := cast(^Tree_Ctx)owner
	node := tree_node_at(c, row)
	if tree_parent(c, node) do tree_toggle(c, node) // the callback sees the expansion it caused
	if c.on_activate != nil do c.on_activate(c.user, node)
}

@(private) tree_keys :: proc(owner: rawptr, ev: bf.Event) -> bool {
	c := cast(^Tree_Ctx)owner
	if c.row < 0 || (ev.key != .Left && ev.key != .Right) do return false
	node := tree_node_at(c, c.row)
	parent := tree_parent(c, node)
	if parent && c.open[node] == (ev.key == .Left) {
		tree_toggle(c, node)
	} else if ev.key == .Right {
		if parent do rows_select(&c.rc, c.row + 1)
	} else {
		for r := c.row - 1; r >= 0; r -= 1 {
			if c.nodes[tree_node_at(c, r)].depth < c.nodes[node].depth {
				rows_select(&c.rc, r)
				break
			}
		}
	}
	return true
}

@(private) tree_press :: proc(owner: rawptr, row: int, ev: bf.Event) -> bool {
	c := cast(^Tree_Ctx)owner
	node := tree_node_at(c, row)
	x := bf.bounds(c.el).x + c.th.space.md + f32(c.nodes[node].depth) * TREE_INDENT
	if !tree_parent(c, node) || ev.x < x || ev.x >= x + 16 do return false
	rows_select(&c.rc, row)
	tree_toggle(c, node)
	return true
}

@(private) tree_row :: proc(cell: bf.Element, index: int, user: rawptr) {
	c := cast(^Tree_Ctx)user
	i := tree_node_at(c, index)
	node := c.nodes[i]
	arrow := bf.div(cell, {direction = .Row, justify = .End, width = f32(node.depth) * TREE_INDENT + 16, min_width = 16})
	if tree_parent(c, i) do icon(arrow, .Down if c.open[i] else .Right, c.th.colors.muted)
	key := hash.fnv64a(transmute([]byte)node.label)
	if node.badge != "" do key = bf.hash_values(key, node.badge, node.tone, c.badge_key)
	cached_row(cell, c.id, index, key, tree_content, c)
}

@(private) tree_content :: proc(cell: bf.Element, index: int, user: rawptr) {
	c := cast(^Tree_Ctx)user
	node := c.nodes[tree_node_at(c, index)]
	bf.label(cell, node.label, {grow = 1, shrink = 1, clip = true})
	if node.badge != "" do pill(cell, c.th, node.badge, node.tone)
}

Property :: struct {
	name, value: string,
	dirty:       bool,
	tone:        Tone,
	header:      bool, // a group title; value is ignored
}

// Read-only inspector rows under group titles. Build editable rows with prop_row.
property_grid :: proc(
	parent: bf.Element, th: Theme, props: []Property,
	name_width: f32 = 120, style := bf.Style{},
) -> bf.Element {
	grid := bf.div(parent, style_merge({align = .Stretch}, style))
	for p in props {
		if p.header {
			bf.label(grid, p.name, {
				bold = true, fg = th.colors.muted, bg = th.colors.raised, font_size = th.font.caption,
				padding = bf.xy(th.space.md, th.space.sm),
			})
		} else {
			prop_row(grid, th, p.name, p.value, {dirty = p.dirty, tone = p.tone, name_width = name_width})
		}
	}
	return grid
}
