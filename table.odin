package ui

import bf "bifrost:."

Order :: enum {None, Ascending, Descending}

Sort :: struct {
	column: int,
	order:  Order,
}

Column :: struct {
	title:    string,
	width:    f32, // 0 shares the width left over
	align:    bf.Text_Align,
	sortable: bool,
	mono:     bool,
}

Table :: struct {
	columns:  []Column,
	rows:     int,
	cell:     proc(user: rawptr, row, col: int) -> string, // a cell's text, borrowed through finish
	render:   proc(cell: bf.Element, row, col: int, user: rawptr) -> bool, // optional: true when it filled the cell itself
	filter:   proc(cell: bf.Element, col: int, user: rawptr), // optional: fills a slot under each header
	tone:     proc(user: rawptr, row: int) -> Tone, // optional: tints a row
	cursor:   ^int,   // the keyboard row and the single selection; nil keeps it inside
	selected: []bool, // one flag per row turns on multi-select
	sort:     ^Sort,  // a click on a sortable header writes it; the caller orders its rows
	activate: proc(user: rawptr, row: int), // Enter or a double click
	quick:    bool,   // the pointer moves the cursor and one click activates
	empty:    string, // shown when there are no rows
	user:     rawptr,
	height:   f32,    // of the rows; 0 fills the parent
	style:    bf.Style,
}

@(private) Table_Ctx :: struct {
	using rc: Rows_Ctx,
	t:        Table,
}

@(private) Sort_Click :: struct {
	sort:   ^Sort,
	column: int,
}

// Rows under headers that stay put. Only rows in view are built. The rows take id and the focus:
// click, Ctrl and Shift click, arrows, Home, End, PageUp, PageDown, Space and Ctrl+A select.
data_table :: proc(parent: bf.Element, th: Theme, id: u64, t: Table) -> bf.Element {
	ui, c := parent.ui, th.colors
	assert(t.cell != nil || t.render != nil, "data_table: cell or render is required")
	r := rows_keep(ui, id)
	x := bf.frame_new(ui, Table_Ctx)
	x.t, x.r, x.count, x.cursor, x.selected, x.quick = t, r, t.rows, t.cursor, t.selected, t.quick
	x.render, x.owner = table_row, x
	x.activate = proc(owner: rawptr, row: int) {
		t := &(cast(^Table_Ctx)owner).t
		if t.activate != nil do t.activate(t.user, row)
	}
	if t.tone != nil do x.tint = proc(owner: rawptr, row: int) -> bf.Color {
		ctx := cast(^Table_Ctx)owner
		tone := ctx.t.tone(ctx.t.user, row)
		return mix(ctx.th.colors.surface, tone_color(ctx.th, tone), 0.16) if tone != .Neutral else bf.Color{}
	}
	boxed := style_merge({
		align = .Stretch, grow = 1 if t.height == 0 else 0, shrink = 1, clip = true, bg = c.surface, fg = c.text,
		font_size = th.font.body, border = c.divider, border_width = 1, radius = th.radii.medium,
	}, t.style)
	off := boxed.disabled // the sort heads and rows below are made to match
	if off do inert_disabled(&boxed)
	box := widget_box(parent, bf.sub(id, Part.Panel), boxed)
	line := bf.Style{direction = .Row, align = .Center, padding = bf.xy(th.space.md, 0), gap = th.space.md}
	head := line
	head.height, head.bg = row_height(th), c.raised
	header := bf.div(box, head)
	for col, i in t.columns {
		s := table_cell(col)
		s.direction, s.align, s.gap = .Row, .Center, th.space.xs
		if col.sortable && t.sort != nil {
			k := bf.frame_new(ui, Sort_Click)
			k^ = {t.sort, i}
			s.id, s.focusable, s.hover, s.focus, s.radius = bf.sub(id, Part.Head, u64(i)), true, c.hover, c.accent, th.radii.small
			s.user, s.on_click = k, proc(user: rawptr, _: u64) {
				k := cast(^Sort_Click)user
				again := k.sort.column == k.column && k.sort.order == .Ascending
				k.sort^ = {k.column, .Descending if again else .Ascending}
			}
		}
		if off do inert_disabled(&s)
		h := bf.div(header, s)
		bf.label(h, col.title, {bold = true, fg = c.muted, font_size = th.font.caption, shrink = 1, clip = true})
		if t.sort != nil && t.sort.column == i && t.sort.order != .None {
			icon(h, .Up if t.sort.order == .Ascending else .Down, c.accent, 12)
		}
	}
	divider(box, th)
	if t.filter != nil {
		line.padding = bf.xy(th.space.md, th.space.sm)
		slots := bf.div(box, line)
		for col, i in t.columns {
			s := table_cell(col)
			s.align, s.disabled = .Stretch, off // the filter is the caller's
			t.filter(bf.div(slots, s), i, t.user)
		}
		divider(box, th)
	}
	if t.rows <= 0 {
		empty_state(box, th, t.empty if t.empty != "" else "Nothing to show")
	} else {
		rows(box, th, id, x, t.height, {disabled = off}) // the rows hold the caller's cells
	}
	return box
}

// Header, filter and body cells share this, so the columns line up.
@(private) table_cell :: proc(col: Column) -> bf.Style {
	return {width = col.width if col.width > 0 else 1, grow = 0 if col.width > 0 else 1, shrink = 1, clip = true}
}

@(private) table_row :: proc(row: bf.Element, index: int, owner: rawptr) {
	t := &(cast(^Table_Ctx)owner).t
	for col, i in t.columns {
		s := table_cell(col)
		if t.render != nil {
			s.direction, s.align = .Row, .Center
			cell := bf.div(row, s)
			if t.render(cell, index, i, t.user) || t.cell == nil do continue
			bf.label(cell, t.cell(t.user, index, i), {grow = 1, shrink = 1, clip = true, text_align = col.align, mono = col.mono})
		} else {
			s.text_align, s.mono = col.align, col.mono
			bf.label(row, t.cell(t.user, index, i), s)
		}
	}
}
