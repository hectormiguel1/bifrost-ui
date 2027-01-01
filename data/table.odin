package data

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "../controls"
import "../core"
import "../overlays"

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
	revision: core.Row_Revision, // optional revision of the cells in a row
	tone:     proc(user: rawptr, row: int) -> core.Tone, // optional: tints a row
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
	using rc: core.Rows_Ctx,
	t:        Table,
	selection: ^u64,
}

@(private) Sort_Click :: struct {
	sort:   ^Sort,
	column: int,
}

// Rows under headers that stay put. Only rows in view are built. The rows take id and the focus:
// click, Ctrl and Shift click, arrows, Home, End, PageUp, PageDown, Space and Ctrl+A select.
data_table :: proc(parent: bf.Element, th: core.Theme, id: u64, t: Table) -> bf.Element {
	return build_table(parent, th, id, t, nil, nil)
}

// The caller supplies rows in display order, already filtered and sorted.
// The selected key survives a filter that temporarily hides its row. The
// optional search field edits the caller's filter. Table.cursor, if supplied,
// receives the visible index. Multi-selection is exclusive to data_table.
keyed_table :: proc(
	parent: bf.Element, th: core.Theme, id: u64, t: Table, selection: ^u64, key: core.Row_Key,
	filter: ^edit.Edit = nil, filter_id: u64 = 0,
) -> bf.Element {
	assert(selection != nil && key != nil && t.selected == nil)
	if filter != nil {
		fid := filter_id if filter_id != 0 else bf.sub(id, "filter")
		controls.text_field(parent, th, fid, filter, {style = {disabled = t.style.disabled}})
	}
	return build_table(parent, th, id, t, selection, key)
}

@(private) build_table :: proc(
	parent: bf.Element, th: core.Theme, id: u64, t: Table, selection: ^u64, key: core.Row_Key,
) -> bf.Element {
	ui, c := parent.ui, th.colors
	assert(t.cell != nil || t.render != nil, "data_table: cell or render is required")
	r := core.rows_keep(ui, id)
	x := bf.frame_new(ui, Table_Ctx)
	x.t, x.r, x.count, x.cursor, x.selected, x.quick = t, r, t.rows, t.cursor, t.selected, t.quick
	x.render, x.owner = table_row, x
	x.revision, x.revision_user = t.revision, t.user
	if selection != nil {
		x.row_key, x.selection = key, selection
		if x.cursor == nil do x.cursor = &r.cursor
		i := x.cursor^
		if selection^ == 0 {
			x.cursor^ = -1
		} else if i < 0 || i >= t.rows || key(t.user, i) != selection^ {
			x.cursor^ = -1
			for row in 0 ..< t.rows {
				if key(t.user, row) == selection^ {
					x.cursor^ = row
					break
				}
			}
		}
		x.moved = proc(owner: rawptr, row: int) {
			ctx := cast(^Table_Ctx)owner
			ctx.selection^ = ctx.row_key(ctx.t.user, row)
		}
	}
	x.activate = proc(owner: rawptr, row: int) {
		t := &(cast(^Table_Ctx)owner).t
		if t.activate != nil do t.activate(t.user, row)
	}
	if t.tone != nil do x.tint = proc(owner: rawptr, row: int) -> bf.Color {
		ctx := cast(^Table_Ctx)owner
		tone := ctx.t.tone(ctx.t.user, row)
		return core.mix(ctx.th.colors.surface, core.tone_color(ctx.th, tone), 0.16) if tone != .Neutral else bf.Color{}
	}
	boxed := core.style_merge({
		align = .Stretch, grow = 1 if t.height == 0 else 0, shrink = 1, clip = true, bg = c.surface, fg = c.text,
		font_size = th.font.body, border = c.divider, border_width = 1, radius = th.radii.medium,
	}, t.style)
	off := boxed.disabled // the sort heads and rows below are made to match
	if off do core.inert_disabled(&boxed)
	box := core.widget_box(parent, bf.sub(id, core.Part.Panel), boxed)
	line := bf.Style{direction = .Row, align = .Center, padding = bf.xy(th.space.md, 0), gap = th.space.md}
	head := line
	head.height, head.bg = core.row_height(th), c.raised
	header := bf.div(box, head)
	for col, i in t.columns {
		s := table_cell(col)
		s.direction, s.align, s.gap = .Row, .Center, th.space.xs
		if col.sortable && t.sort != nil {
			k := bf.frame_new(ui, Sort_Click)
			k^ = {t.sort, i}
			s.id, s.focusable, s.hover, s.focus, s.radius = bf.sub(id, core.Part.Head, u64(i)), true, c.hover, c.accent, th.radii.small
			s.user, s.on_click = k, proc(user: rawptr, _: u64) {
				k := cast(^Sort_Click)user
				again := k.sort.column == k.column && k.sort.order == .Ascending
				k.sort^ = {k.column, .Descending if again else .Ascending}
			}
		}
		if off do core.inert_disabled(&s)
		h := bf.div(header, s)
		bf.label(h, col.title, {bold = true, fg = c.muted, font_size = th.font.caption, shrink = 1, clip = true})
		if t.sort != nil && t.sort.column == i && t.sort.order != .None {
			controls.icon(h, .Up if t.sort.order == .Ascending else .Down, c.accent, 12)
		}
	}
	overlays.divider(box, th)
	if t.filter != nil {
		line.padding = bf.xy(th.space.md, th.space.sm)
		slots := bf.div(box, line)
		for col, i in t.columns {
			s := table_cell(col)
			s.align, s.disabled = .Stretch, off // the filter is the caller's
			t.filter(bf.div(slots, s), i, t.user)
		}
		overlays.divider(box, th)
	}
	if t.rows <= 0 {
		overlays.empty_state(box, th, t.empty if t.empty != "" else "Nothing to show")
	} else {
		core.rows(box, th, id, x, t.height, {disabled = off}) // the rows hold the caller's cells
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
