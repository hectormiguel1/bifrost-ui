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
	height:     f32,
	style:      bf.Style,
	row_keys:   []u64, // optional aligned unique stable keys; nil uses positional IDs
	projection: u64,   // revision changed when rows reorder or are replaced
}

// tree_table draws a depth-first tree in one column, or in the given columns with a header.
// Column 0 carries the indentation and arrow. The callback returns the text for a node's cell;
// an empty first-column result falls back to the node label. Nodes must be in preorder.
Tree_Cell :: #type proc(user: rawptr, node, column: int) -> string

@(private) Grid_State :: struct {
	cell: Grid_Cell, // the selection when Grid.selection is nil
	pending_focus: bool,
	focus_cell:    Grid_Cell,
	focus_key:     u64,
	focus_keyed:   bool,
	focus_edit:    ^edit.Edit,
	focus_fn:      proc(user: rawptr, row, column: int) -> ^edit.Edit,
	focus_user:    rawptr,
	focus_rows:    int,
	focus_columns: int,
	focus_proj:    u64,
	has_proj:      bool,
	projection:    u64,
	keyed:         bool,
	last_sel:      Grid_Cell,
	selected_key:  u64,
	has_sel_key:   bool,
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
	using g: controls.Dragger,
	widths:      []f32,
	column:      int,
	column_key:  u64,
	head:        bf.Element, // the header cell; its rendered width starts a drag on an unset width
}

@(private) grid_column_style :: proc(col: Column, widths: []f32, i: int) -> bf.Style {
	s := table_cell(col)
	w := col.width
	if i < len(widths) && widths[i] > 0 do w = widths[i]
	if w > 0 {s.width, s.grow = w, 0}
	return s
}

@(private) grid_cell_id :: proc(id: u64, columns, row, column: int, row_keys: []u64 = nil, projection: u64 = 0) -> u64 {
	if len(row_keys) > 0 {
		return bf.sub(bf.sub(id, "data.grid.row", row_keys[row]), core.Part.Item, u64(column))
	}
	scope := id if projection == 0 else bf.sub(id, "data.grid.projection", projection)
	return bf.sub(scope, core.Part.Item, u64(row*columns + column))
}

@(private) grid_find_key :: proc(keys: []u64, target: u64) -> int {
	for k, i in keys {
		if k == target do return i
	}
	return -1
}

@(private) grid_record_selection :: proc(state: ^Grid_State, row_keys: []u64, sel: Grid_Cell) {
	state.last_sel = sel
	if len(row_keys) > 0 && sel.row >= 0 && sel.row < len(row_keys) {
		state.selected_key = row_keys[sel.row]
		state.has_sel_key = true
	} else {
		state.selected_key = 0
		state.has_sel_key = false
	}
}

// A virtualized editable table. Editors and persistent state belong to the caller; the context
// passed to Bifröst is valid only for the frame in which this component is built.
data_grid :: proc(parent: bf.Element, th: core.Theme, id: u64, g: Grid) -> bf.Element {
	assert(g.cell != nil, "data_grid: cell is required")
	assert(len(g.widths) == 0 || len(g.widths) == len(g.columns), "data_grid: widths must match columns")
	assert(len(g.row_keys) == 0 || len(g.row_keys) == max(g.rows, 0), "data_grid: row_keys must match rows")
	ui, c := parent.ui, th.colors
	r := core.rows_keep(ui, id)
	state, created := bf.keep(ui, bf.sub(id, core.Part.Body), Grid_State)
	if created do state.cell = {}
	cols := len(g.columns)
	keyed := len(g.row_keys) > 0
	gen_changed := state.has_proj && (state.projection != g.projection || state.keyed != keyed)
	if gen_changed {
		state.pending_focus = false
		r.armed, r.clicked, r.hover = -1, -1, -1
	}
	sel := g.selection if g.selection != nil else &state.cell
	if cols > 0 && g.rows > 0 {
		// Compare before clamping so shrink + reorder does not look like a caller selection write.
		caller_changed := state.has_proj && sel^ != state.last_sel
		sel.row = clamp(sel.row, 0, g.rows - 1)
		sel.column = clamp(sel.column, 0, cols - 1)
		if keyed && gen_changed && state.has_sel_key && !caller_changed {
			if found := grid_find_key(g.row_keys, state.selected_key); found >= 0 {
				sel.row = found
			}
		}
		if !state.has_proj || gen_changed || caller_changed || (keyed && !state.has_sel_key) {
			grid_record_selection(state, g.row_keys, sel^)
		} else {
			state.last_sel = sel^
		}
	} else if state.has_proj && sel^ != state.last_sel {
		state.last_sel = sel^
		state.has_sel_key = false
	}
	state.has_proj, state.projection, state.keyed = true, g.projection, keyed
	if state.pending_focus && (state.focus_fn != g.cell || state.focus_user != g.user ||
	   state.focus_rows != g.rows || state.focus_columns != cols || state.focus_cell != sel^ ||
	   state.focus_proj != g.projection || state.focus_keyed != keyed ||
	   (state.focus_keyed && (sel.row < 0 || sel.row >= len(g.row_keys) || g.row_keys[sel.row] != state.focus_key)) ||
	   bf.focused(ui) != id) {
		state.pending_focus = false
	}
	x := bf.frame_new(ui, Grid_Ctx)
	x.g, x.state, x.selection = g, state, sel
	x.r, x.count, x.row_h = r, max(g.rows, 0), core.row_height(th)
	x.cursor = &r.cursor
	x.pointer = grid_clear_pending_focus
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
			d := bf.frame_new(ui, Grid_Resize)
			d.widths, d.column, d.head = g.widths, i, h
			// Column descriptors may be frame-local. Keep a value key, never their titles.
			d.column_key = bf.hash_values(col.title, col.width, col.align, col.sortable, col.mono)
			d.take, d.seek, d.apply, d.same = grid_resize_take, grid_resize_seek, grid_resize_apply, grid_resize_same
			controls.drag_keep(ui, hid, d)
			if d.d.active && controls.drag_moved(d) do controls.drag_cancel(d)
			rs := bf.Style{
				id = hid, width = 6, grow = 0, shrink = 0, height = core.row_height(th),
			}
			controls.drag_style(&rs, hid, d)
			rs.focusable = false // Tab enters the rows, skipping pointer-only resize handles.
			rs.hover, rs.pressed = c.hover, c.pressed
			bf.div(h, rs)
		}
	}
	overlays.divider(box, th)
	if g.rows > 0 && cols > 0 {
		core.rows(box, th, id, &x.rc, g.height)
	} else {
		overlays.empty_state(box, th, "Nothing to show")
	}
	// A deferred focus gets exactly one build to reach its newly materialized cell.
	state.pending_focus = false
	return box
}

@(private) grid_resize_same :: proc(g: ^controls.Dragger) -> bool {
	d := cast(^Grid_Resize)g
	return g.d.id == u64(uintptr(raw_data(d.widths))) &&
	       g.d.count == len(d.widths) && g.d.tag == d.column_key
}

@(private) grid_resize_take :: proc(g: ^controls.Dragger, _: bf.Event) -> bool {
	d := cast(^Grid_Resize)g
	if d.column < 0 || d.column >= len(d.widths) do return false
	g.d.id, g.d.count, g.d.tag = u64(uintptr(raw_data(d.widths))), len(d.widths), d.column_key
	g.d.part = d.column
	// An unset width starts from what the column renders, so a flex column does not snap to the minimum.
	g.d.value[0] = f64(d.widths[d.column]) if d.widths[d.column] > 0 else f64(bf.bounds(d.head).w)
	return true
}

@(private) grid_resize_seek :: proc(g: ^controls.Dragger, ev: bf.Event, down: bool) -> bool {
	d := cast(^Grid_Resize)g
	if !grid_resize_same(g) || d.column < 0 || d.column >= len(d.widths) do return false
	original := g.d.value[0] if down else g.d.saved[0]
	g.d.value[0] = max(32, original + f64(ev.x) - g.d.grab[0])
	return true
}

@(private) grid_resize_apply :: proc(g: ^controls.Dragger, _: core.Phase) {
	d := cast(^Grid_Resize)g
	if grid_resize_same(g) && d.column >= 0 && d.column < len(d.widths) {
		d.widths[d.column] = f32(g.d.value[0])
	}
}

@(private) grid_selected :: proc(c: ^Grid_Ctx, row, column: int) -> bool {
	return c.selection != nil && c.selection^ == Grid_Cell{row, column}
}

@(private) grid_row :: proc(row: bf.Element, index: int, user: rawptr) {
	c := cast(^Grid_Ctx)user
	cols := len(c.g.columns)
	for col, i in c.g.columns {
		cid := grid_cell_id(c.id, cols, index, i, c.g.row_keys, c.g.projection)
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
			parts := controls.text_field(cell, c.th, cc.field_id, e, {style = {
				grow = 1, shrink = 1, height = core.row_height(c.th) - 2, mono = col.mono,
				on_event = grid_field_event, user = cc,
			}})
			grid_pending_focus(c, index, i, e, parts.field)
		} else {
			grid_pending_focus(c, index, i, e, cell)
		}
	}
}

@(private) grid_pending_focus :: proc(c: ^Grid_Ctx, row, column: int, e: ^edit.Edit, target: bf.Element) {
	st := c.state
	if !st.pending_focus || st.focus_cell != (Grid_Cell{row, column}) do return
	if bf.focused(c.ui) != c.id || c.selection^ != st.focus_cell || st.focus_fn != c.g.cell ||
	   st.focus_user != c.g.user || st.focus_rows != c.g.rows || st.focus_columns != len(c.g.columns) ||
	   st.focus_proj != c.g.projection || st.focus_keyed != (len(c.g.row_keys) > 0) ||
	   (st.focus_keyed && (row < 0 || row >= len(c.g.row_keys) || c.g.row_keys[row] != st.focus_key)) ||
	   st.focus_edit != e {
		st.pending_focus = false
		return
	}
	item := c.ui.items[target.index]
	if item.style.focusable && !item.style.disabled do c.ui.state.focused = c.ui.items[target.index].style.id
	st.pending_focus = false
}

@(private) grid_focus_cell :: proc(c: ^Grid_Ctx, row, column: int, keyboard := false) {
	if row < 0 || row >= c.count || column < 0 || column >= len(c.g.columns) do return
	cid := grid_cell_id(c.id, len(c.g.columns), row, column, c.g.row_keys, c.g.projection)
	if bf.focus(c.ui, bf.sub(cid, core.Part.Field)) || bf.focus(c.ui, cid) {
		c.state.pending_focus = false
		return
	}
	if bf.focus(c.ui, c.id) && keyboard {
		c.state.pending_focus = true
		c.state.focus_cell = {row, column}
		c.state.focus_edit = c.g.cell(c.g.user, row, column)
		c.state.focus_fn, c.state.focus_user = c.g.cell, c.g.user
		c.state.focus_rows, c.state.focus_columns = c.g.rows, len(c.g.columns)
		c.state.focus_proj = c.g.projection
		c.state.focus_keyed = len(c.g.row_keys) > 0
		c.state.focus_key = c.g.row_keys[row] if c.state.focus_keyed else 0
	} else {
		c.state.pending_focus = false
	}
}

@(private) grid_select :: proc(c: ^Grid_Ctx, row, column: int, focus := true) {
	if c.count <= 0 || len(c.g.columns) <= 0 do return
	r := clamp(row, 0, c.count - 1)
	k := clamp(column, 0, len(c.g.columns) - 1)
	if c.selection != nil {
		c.selection^ = Grid_Cell{r, k}
		grid_record_selection(c.state, c.g.row_keys, c.selection^)
	}
	c.r.cursor = r
	if focus do grid_focus_cell(c, r, k, keyboard = true)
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
	if c.selection != nil {
		c.selection^ = {row, column}
		grid_record_selection(c.state, c.g.row_keys, c.selection^)
	}
	c.r.cursor = row
}

@(private) grid_keys :: proc(owner: rawptr, ev: bf.Event) -> bool {
	c := cast(^Grid_Ctx)owner
	if c.state.pending_focus do c.state.pending_focus = false
	return grid_key(c, ev, false)
}

@(private) grid_clear_pending_focus :: proc(owner: rawptr) {
	(cast(^Grid_Ctx)owner).state.pending_focus = false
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
// children must immediately follow their parent. nil expanded retains flags inside the widget.
tree_table :: proc(
	parent: bf.Element, th: core.Theme, id: u64, nodes: []Tree_Node, expanded: []bool,
	cursor: ^int = nil, height: f32 = 0, style := bf.Style{},
	columns: []Column = nil, cell: Tree_Cell = nil, user: rawptr = nil,
	icon: proc(slot: bf.Element, th: core.Theme, user: rawptr, node: int, expanded: bool) = nil,
) -> bf.Element {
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
	return tree_rows(host, th, id, nodes, {
		expanded = expanded, cursor = cursor, icon = icon, user = user,
		height = height, style = rows_style,
	}, tree_table_row, columns, cell)
}

@(private) Tree_Table_State :: Tree_State

@(private) tree_table_row :: proc(row: bf.Element, index: int, user: rawptr) {
	c := cast(^Tree_Ctx)user
	node_i := tree_node_at(c, index)
	if node_i < 0 do return
	node := c.nodes[node_i]
	if len(c.columns) == 0 {
		tree_prefix(row, c.th, c.branches, index, node_i, c.open[node_i], c.icon, c.user)
		text := ""
		if c.cell != nil do text = c.cell(c.user, node_i, 0)
		if text == "" do text = node.label
		bf.label(row, text, {grow = 1, shrink = 1, clip = true})
		if node.badge != "" do overlays.pill(row, c.th, node.badge, node.tone)
		return
	}
	for col, ci in c.columns {
		s := table_cell(col)
		s.direction, s.align, s.gap = .Row, .Center, c.th.space.md if ci == 0 else c.th.space.xs
		cell := bf.div(row, s)
		if ci == 0 do c.first = cell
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
