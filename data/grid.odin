package data

import bf "bifrost:."
import "bifrost:edit"
import "../controls"
import "../core"
import "../overlays"

Grid_Cell :: struct {row, column: int}

Grid :: struct {
	columns:   []Column,
	rows:      int,
	cell:      proc(user: rawptr, row, column: int) -> ^edit.Edit,
	widths:    []f32, // caller-owned, one width per column; resize handles write here
	selection: ^Grid_Cell,
	user:      rawptr,
	height:    f32,
	style:     bf.Style,
}

// tree_table draws a depth-first tree in one column, or in the given columns with a header.
// Column 0 carries the indentation and arrow. The callback returns the text for a node's cell;
// an empty first-column result falls back to the node label. Nodes must be in preorder.
Tree_Cell :: #type proc(user: rawptr, node, column: int) -> string

@(private) Grid_State :: struct {
	cell: Grid_Cell, // the selection when Grid.selection is nil
}

@(private) Grid_Ctx :: struct {
	using rc:  core.Rows_Ctx,
	g:         Grid,
	state:     ^Grid_State,
	selection: ^Grid_Cell,
}

@(private) Grid_Cell_Ctx :: struct {
	c:        ^Grid_Ctx,
	row:      int,
	column:   int,
	cell_id:  u64,
	field_id: u64,
}

@(private) Grid_Resize :: struct {
	ui:              ^bf.UI,
	widths:          []f32,
	column:          int,
	start, original: f32,
	active:          bool,
}

@(private) grid_column_style :: proc(col: Column, widths: []f32, i: int) -> bf.Style {
	s := table_cell(col)
	w := col.width
	if i < len(widths) && widths[i] > 0 do w = widths[i]
	if w > 0 {s.width, s.grow = w, 0}
	return s
}

@(private) grid_cell_id :: proc(id: u64, columns, row, column: int) -> u64 {
	return bf.sub(id, core.Part.Item, u64(row*columns + column))
}

// A virtualized editable table. Editors and persistent state belong to the caller; the context
// passed to Bifröst is valid only for the frame in which this component is built.
data_grid :: proc(parent: bf.Element, th: core.Theme, id: u64, g: Grid) -> bf.Element {
	assert(g.cell != nil, "data_grid: cell is required")
	assert(len(g.widths) == 0 || len(g.widths) == len(g.columns), "data_grid: widths must match columns")
	ui, c := parent.ui, th.colors
	r := core.rows_keep(ui, id)
	state, created := bf.keep(ui, bf.sub(id, core.Part.Body), Grid_State)
	if created do state.cell = {}
	cols := len(g.columns)
	sel := g.selection if g.selection != nil else &state.cell
	if cols > 0 && g.rows > 0 {
		sel.row = clamp(sel.row, 0, g.rows - 1)
		sel.column = clamp(sel.column, 0, cols - 1)
	}
	x := bf.frame_new(ui, Grid_Ctx)
	x.g, x.state, x.selection = g, state, sel
	x.r, x.count, x.row_h = r, max(g.rows, 0), core.row_height(th)
	x.cursor = &r.cursor
	x.owner, x.render, x.keys = x, grid_row, grid_keys
	r.cursor = sel.row
	style := core.style_merge({
		align = .Stretch, grow = 1 if g.height == 0 else 0, shrink = 1, clip = true,
		bg = c.surface, fg = c.text,
	}, g.style)
	box := core.widget_box(parent, bf.sub(id, core.Part.Panel), style)
	head_style := bf.Style{
		direction = .Row, align = .Center, height = core.row_height(th), bg = c.raised,
		padding = bf.xy(th.space.md, 0), gap = th.space.md,
	}
	head := bf.div(box, head_style)
	for col, i in g.columns {
		s := grid_column_style(col, g.widths, i)
		s.direction, s.align, s.gap = .Row, .Center, th.space.xs
		s.height = core.row_height(th)
		h := bf.div(head, s)
		bf.label(h, col.title, {bold = true, fg = c.muted, font_size = th.font.caption, grow = 1, shrink = 1, clip = true})
		if i + 1 < len(g.columns) && len(g.widths) == len(g.columns) {
			hid := bf.sub(id, core.Part.Head, u64(i))
			d, made := bf.keep(ui, hid, Grid_Resize)
			d.ui, d.widths, d.column = ui, g.widths, i
			if made do d.active = false
			rs := bf.Style{
				id = hid, width = 6, grow = 0, shrink = 0, height = core.row_height(th),
				hover = c.hover, pressed = c.pressed, user = d, on_event = grid_resize_event,
			}
			bf.div(h, rs)
		}
	}
	overlays.divider(box, th)
	if g.rows > 0 && cols > 0 {
		core.rows(box, th, id, &x.rc, g.height)
	} else {
		overlays.empty_state(box, th, "Nothing to show")
	}
	return box
}

@(private) grid_resize_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	d := cast(^Grid_Resize)user
	#partial switch ev.kind {
	case .Down:
		if ev.button != .Primary || !bf.captured(d.ui, id) || d.column >= len(d.widths) do return false
		d.start, d.original, d.active = ev.x, d.widths[d.column], true
	case .Move:
		if !d.active || d.column >= len(d.widths) do return false
		d.widths[d.column] = max(32, d.original + ev.x - d.start)
	case .Up:
		if !d.active || d.column >= len(d.widths) do return false
		d.widths[d.column] = max(32, d.original + ev.x - d.start)
		d.active = false
	case: return false
	}
	return true
}

@(private) grid_selected :: proc(c: ^Grid_Ctx, row, column: int) -> bool {
	return c.selection != nil && c.selection^ == Grid_Cell{row, column}
}

@(private) grid_row :: proc(row: bf.Element, index: int, user: rawptr) {
	c := cast(^Grid_Ctx)user
	cols := len(c.g.columns)
	for col, i in c.g.columns {
		cid := grid_cell_id(c.id, cols, index, i)
		cc := bf.frame_new(c.ui, Grid_Cell_Ctx)
		cc^ = {c = c, row = index, column = i, cell_id = cid, field_id = bf.sub(cid, core.Part.Field)}
		s := grid_column_style(col, c.g.widths, i)
		s.direction, s.align = .Row, .Center
		if grid_selected(c, index, i) do s.bg = c.th.colors.selected
		s.id, s.focus = cid, c.th.colors.accent
		s.on_event, s.user = grid_cell_event, cc
		e := c.g.cell(c.g.user, index, i)
		s.focusable = e == nil
		cell := bf.div(row, s)
		if e != nil {
			controls.text_field(cell, c.th, cc.field_id, e, {style = {
				grow = 1, shrink = 1, height = core.row_height(c.th) - 2,
				on_event = grid_field_event, user = cc,
			}})
		}
	}
}

@(private) grid_focus_cell :: proc(c: ^Grid_Ctx, row, column: int) {
	if row < 0 || row >= c.count || column < 0 || column >= len(c.g.columns) do return
	cid := grid_cell_id(c.id, len(c.g.columns), row, column)
	if bf.focus(c.ui, bf.sub(cid, core.Part.Field)) || bf.focus(c.ui, cid) do return
	bf.focus(c.ui, c.id) // the row list keeps the keyboard until the cell scrolls into view
}

@(private) grid_select :: proc(c: ^Grid_Ctx, row, column: int, focus := true) {
	if c.count <= 0 || len(c.g.columns) <= 0 do return
	r := clamp(row, 0, c.count - 1)
	k := clamp(column, 0, len(c.g.columns) - 1)
	if c.selection != nil do c.selection^ = Grid_Cell{r, k}
	c.r.cursor = r
	if focus do grid_focus_cell(c, r, k)
}

// Moves the selection. Horizontal steps wrap across rows; vertical steps stop at the ends.
@(private) grid_move :: proc(c: ^Grid_Ctx, dr, dc: int) -> bool {
	cols, count := len(c.g.columns), c.count
	if cols <= 0 || count <= 0 do return false
	cur := Grid_Cell{}
	if c.selection != nil do cur = c.selection^
	cur.row = clamp(cur.row, 0, count - 1)
	cur.column = clamp(cur.column, 0, cols - 1)
	row, column := cur.row, cur.column
	if dc != 0 {
		total := count * cols
		at := (row*cols + column + dc) % total
		if at < 0 do at += total
		row, column = at / cols, at % cols
	} else if dr != 0 {
		row = clamp(row + dr, 0, count - 1)
	}
	grid_select(c, row, column)
	return true
}

@(private) grid_move_page :: proc(c: ^Grid_Ctx, direction: int) -> bool {
	if c.count <= 0 || len(c.g.columns) <= 0 do return false
	page := max(1, int(bf.bounds(c.el).h / c.row_h) - 1)
	return grid_move(c, direction * page, 0)
}

@(private) grid_key :: proc(c: ^Grid_Ctx, ev: bf.Event, editing: bool) -> bool {
	if ev.kind != .Key_Down || ev.ctrl || ev.alt || ev.super do return false
	#partial switch ev.key {
	case .Up:
		return grid_move(c, -1, 0)
	case .Down:
		return grid_move(c, 1, 0)
	case .Page_Up:
		return grid_move_page(c, -1)
	case .Page_Down:
		return grid_move_page(c, 1)
	case .Left:
		if editing do return false
		return grid_move(c, 0, -1)
	case .Right:
		if editing do return false
		return grid_move(c, 0, 1)
	case .Home:
		if editing do return false
		if c.count <= 0 do return false
		col := clamp(c.selection.column, 0, len(c.g.columns) - 1)
		grid_select(c, 0, col)
		return true
	case .End:
		if editing do return false
		if c.count <= 0 do return false
		col := clamp(c.selection.column, 0, len(c.g.columns) - 1)
		grid_select(c, c.count - 1, col)
		return true
	}
	return false
}

@(private) grid_tab :: proc(c: ^Grid_Ctx, row, column: int) {
	// Input traversal has already moved focus before this callback runs.
	if c.selection != nil do c.selection^ = {row, column}
	c.r.cursor = row
}

@(private) grid_keys :: proc(owner: rawptr, ev: bf.Event) -> bool {
	return grid_key(cast(^Grid_Ctx)owner, ev, false)
}

@(private) grid_cell_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	cc := cast(^Grid_Cell_Ctx)user
	if ev.kind == .Down && ev.button == .Primary {
		grid_select(cc.c, cc.row, cc.column, focus = false)
		grid_focus_cell(cc.c, cc.row, cc.column)
		return true
	}
	if ev.kind == .Key_Down {
		if ev.key == .Tab {grid_tab(cc.c, cc.row, cc.column); return true}
		return grid_key(cc.c, ev, false)
	}
	return false
}

@(private) grid_field_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	cc := cast(^Grid_Cell_Ctx)user
	if ev.kind == .Down && ev.button == .Primary {
		grid_select(cc.c, cc.row, cc.column, focus = false)
		return false // let the field place the caret
	}
	if ev.kind == .Key_Down {
		if ev.key == .Tab {grid_tab(cc.c, cc.row, cc.column); return true}
		return grid_key(cc.c, ev, true)
	}
	return false
}

// tree_table renders a depth-first tree as indented virtual rows. Nodes must be in preorder and
// children must immediately follow their parent. Expanded flags are caller-owned.
tree_table :: proc(
	parent: bf.Element, th: core.Theme, id: u64, nodes: []Tree_Node, expanded: []bool,
	cursor: ^int = nil, height: f32 = 0, style := bf.Style{},
	columns: []Column = nil, cell: Tree_Cell = nil, user: rawptr = nil,
	icon: proc(slot: bf.Element, th: core.Theme, user: rawptr, node: int, expanded: bool) = nil,
) -> bf.Element {
	ui := parent.ui
	st, created := bf.keep(ui, id, Tree_Table_State, proc(p: rawptr) {
		st := cast(^Tree_Table_State)p
		delete(st.open)
		delete(st.visible)
		tree_branches_destroy(&st.branches)
	})
	if created {
		st.node, st.last_node = -1, -1
		st.open.allocator, st.visible.allocator = ui.allocator, ui.allocator
		tree_branches_init(&st.branches, ui.allocator)
	}
	c := bf.frame_new(ui, Tree_Table_Ctx)
	c.nodes, c.open, c.columns, c.cell, c.user, c.icon = nodes, expanded, columns, cell, user, icon
	if c.open == nil {
		resize(&st.open, len(nodes))
		c.open = st.open[:]
	}
	assert(len(c.open) == len(nodes), "tree_table: one expanded flag per node")
	c.node = cursor if cursor != nil else &st.node
	visible: int
	c.visible, visible, c.row = tree_visible_rows(nodes, c.open, &st.visible, c.node^)
	vh := height if height > 0 else (f32(0) if len(columns) > 0 else style.height)
	if vh <= 0 do vh = st.rows.h
	tree_branches_reset(&st.branches, nodes, c.visible, visible, core.row_height(th), vh)
	c.branches = &st.branches
	c.r, c.count, c.cursor = &st.rows, visible, &c.row
	c.moved, c.activate, c.keys = tree_table_moved, tree_table_activate, tree_table_keys
	c.press, c.render, c.owner = tree_table_press, tree_table_row, c
	// Only a cursor on another node reveals again when the row index happens to be unchanged.
	st.rows.last_cursor = c.row if c.node^ == st.last_node else -1
	host := parent
	if len(columns) > 0 {
		colors := th.colors
		box_style := core.style_merge({
			direction = .Column, align = .Stretch, grow = 1 if height == 0 else 0, shrink = 1, clip = true,
			bg = colors.surface, fg = colors.text, border = colors.divider, border_width = 1, radius = th.radii.medium,
		}, style)
		box := core.widget_box(parent, bf.sub(id, core.Part.Panel), box_style)
		head := bf.div(box, {
			direction = .Row, align = .Center, height = core.row_height(th), bg = colors.raised,
			padding = bf.xy(th.space.md, 0), gap = th.space.md,
		})
		for col, i in columns {
			s := table_cell(col)
			s.direction, s.align = .Row, .Center
			h := bf.div(head, s)
			pad := bf.Insets{left = TREE_CHEVRON_W + TREE_ICON_GAP} if i == 0 else bf.Insets{}
			bf.label(h, col.title, {
				bold = true, fg = colors.muted, font_size = th.font.caption,
				grow = 1, shrink = 1, clip = true, padding = pad,
			})
		}
		overlays.divider(box, th)
		host = box
	}
	rows_style := bf.Style{} if len(columns) > 0 else style
	el := core.rows(host, th, id, &c.rc, height, rows_style)
	tree_branches_clear(&st.branches)
	if c.row >= 0 && st.rows.last_cursor == c.row do st.last_node = tree_table_node_at(c, c.row)
	return el
}

@(private) Tree_Table_State :: struct {
	using rows: core.Rows,
	node:      int,
	last_node: int,
	open:      [dynamic]bool,
	visible:   [dynamic]int,
	branches:  Tree_Branches,
}

@(private) Tree_Table_Ctx :: struct {
	using rc: core.Rows_Ctx,
	nodes:    []Tree_Node,
	open:     []bool,
	visible:  []int,
	branches: ^Tree_Branches,
	columns:  []Column,
	cell:     Tree_Cell,
	icon:     proc(slot: bf.Element, th: core.Theme, user: rawptr, node: int, expanded: bool),
	user:     rawptr,
	node:     ^int,
	row:      int,
}

@(private) tree_table_node_at :: proc(c: ^Tree_Table_Ctx, row: int) -> int {
	if c.visible == nil do return row if row >= 0 && row < len(c.nodes) else -1
	return c.visible[row] if row >= 0 && row < len(c.visible) else -1
}

@(private) tree_table_parent :: proc(c: ^Tree_Table_Ctx, node: int) -> bool {
	return tree_is_parent(c.nodes, node)
}

@(private) tree_table_toggle :: proc(c: ^Tree_Table_Ctx, node: int) {
	c.open[node] = !c.open[node]
	bf.invalidate(c.ui)
}

@(private) tree_table_moved :: proc(owner: rawptr, row: int) {
	c := cast(^Tree_Table_Ctx)owner
	if node := tree_table_node_at(c, row); node >= 0 do c.node^ = node
}

@(private) tree_table_activate :: proc(owner: rawptr, row: int) {
	c := cast(^Tree_Table_Ctx)owner
	node := tree_table_node_at(c, row)
	if tree_table_parent(c, node) do tree_table_toggle(c, node)
}

@(private) tree_table_keys :: proc(owner: rawptr, ev: bf.Event) -> bool {
	c := cast(^Tree_Table_Ctx)owner
	if c.row < 0 || (ev.key != .Left && ev.key != .Right) do return false
	node := tree_table_node_at(c, c.row)
	if node < 0 do return false
	parent := tree_table_parent(c, node)
	if parent && c.open[node] == (ev.key == .Left) {
		tree_table_toggle(c, node)
	} else if ev.key == .Right {
		if parent do core.rows_select(&c.rc, c.row + 1)
	} else {
		for r := c.row - 1; r >= 0; r -= 1 {
			if c.nodes[tree_table_node_at(c, r)].depth < c.nodes[node].depth {
				core.rows_select(&c.rc, r)
				break
			}
		}
	}
	return true
}

@(private) tree_table_press :: proc(owner: rawptr, row: int, ev: bf.Event) -> bool {
	c := cast(^Tree_Table_Ctx)owner
	node := tree_table_node_at(c, row)
	if node < 0 || !tree_table_parent(c, node) || !tree_chevron_hit(c.el, c.th, c.nodes[node].depth, ev.x) do return false
	core.rows_select(&c.rc, row)
	tree_table_toggle(c, node)
	return true
}

@(private) tree_table_row :: proc(row: bf.Element, index: int, user: rawptr) {
	c := cast(^Tree_Table_Ctx)user
	node_i := tree_table_node_at(c, index)
	if node_i < 0 do return
	node := c.nodes[node_i]
	if len(c.columns) == 0 {
		tree_prefix(row, c.th, c.branches, index, node_i, c.open[node_i], c.icon, c.user)
		bf.label(row, node.label, {grow = 1, shrink = 1, clip = true})
		if node.badge != "" do overlays.pill(row, c.th, node.badge, node.tone)
		return
	}
	for col, ci in c.columns {
		s := table_cell(col)
		s.direction, s.align, s.gap = .Row, .Center, c.th.space.md if ci == 0 else c.th.space.xs
		cell := bf.div(row, s)
		if ci == 0 do tree_prefix(cell, c.th, c.branches, index, node_i, c.open[node_i], c.icon, c.user)
		text := ""
		if c.cell != nil do text = c.cell(c.user, node_i, ci)
		if ci == 0 && text == "" do text = node.label
		if text != "" {
			bf.label(cell, text, {
				grow = 1, shrink = 1, clip = true, text_align = col.align, mono = col.mono,
			})
		}
		if ci == 0 && node.badge != "" do overlays.pill(cell, c.th, node.badge, node.tone)
	}
}
