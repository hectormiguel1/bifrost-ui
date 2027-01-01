package data

import bf "shared:bifrost"
import "core:hash"
import "../controls"
import "../core"
import "../overlays"

TREE_INDENT :: f32(18)

Tile :: struct {
	row, leading, trailing: bf.Element,
}

// A row with a title, an optional subtitle and a slot at each end. A nonzero id makes it clickable
// through style.on_click.
list_tile :: proc(
	parent: bf.Element, th: core.Theme, id: u64, title: string,
	subtitle := "", selected := false, style := bf.Style{},
) -> (t: Tile) {
	c := th.colors
	base := bf.Style{
		direction = .Row, align = .Center, padding = bf.xy(th.space.md, th.space.xs), radius = th.radii.small,
		min_height = core.row_height(th) + (th.space.xl if subtitle != "" else 0), fg = c.text, font_size = th.font.body,
	}
	if selected do base.bg = c.selected
	if id != 0 do base.hover, base.pressed, base.focus = c.hover, c.pressed, c.accent
	s := core.style_merge(base, style)
	s.id, s.focusable = id, id != 0
	off := s.disabled
	if off do core.inert_disabled(&s)
	t.row = bf.div(parent, s)
	// The slots hold the caller's controls, so they keep the flag raw as before.
	t.leading = bf.div(t.row, {direction = .Row, align = .Center, disabled = off})
	text := bf.div(t.row, {grow = 1, shrink = 1, clip = true, padding = bf.xy(th.space.md, 0)})
	bf.label(text, title)
	if subtitle != "" do bf.label(text, subtitle, {fg = c.muted, font_size = th.font.caption})
	t.trailing = bf.div(t.row, {direction = .Row, align = .Center, gap = th.space.sm, disabled = off})
	return
}

List :: struct {
	cursor:     ^int,   // the selected row; nil keeps it inside
	selected:   []bool, // one flag per row turns on multi-select
	activate:   proc(user: rawptr, row: int), // Enter or a double click
	user:       rawptr, // for render and activate
	revision:   core.Row_Revision,
	height:     f32,    // 0 fills the parent, or style.height when that is set
	row_height: f32,    // 0 is the theme's
	quick:      bool,   // the pointer moves the cursor and one click activates
	style:      bf.Style,
}

// A virtual list. render fills one row; only rows in view are built. Click, Ctrl and Shift click,
// arrows, Home, End, PageUp, PageDown, Space and Ctrl+A select.
list_view :: proc(parent: bf.Element, th: core.Theme, id: u64, count: int, render: bf.List_Row, o := List{}) -> bf.Element {
	r := core.rows_keep(parent.ui, id)
	c := bf.frame_new(parent.ui, core.Rows_Ctx)
	c^ = {
		r = r, count = count, row_h = o.row_height, cursor = o.cursor, selected = o.selected,
		activate = o.activate, render = render, owner = o.user, quick = o.quick,
		revision = o.revision, revision_user = o.user,
	}
	return core.rows(parent, th, id, c, o.height, o.style)
}

Tree_Node :: struct {
	label: string,
	depth: int, // 0 is a root. A node's children follow it, one deeper.
	badge: string,
	tone:  core.Tone,
}

Tree :: struct {
	expanded: []bool, // one per node; nil keeps the flags inside
	cursor:   ^int,   // the selected node; nil keeps it inside
	activate: proc(user: rawptr, node: int), // Enter or a double click
	icon:     proc(slot: bf.Element, th: core.Theme, user: rawptr, node: int, expanded: bool), // nil uses file_icon
	user:     rawptr,
	height:   f32,    // 0 fills the parent
	style:    bf.Style,
}

@(private) Tree_State :: struct {
	using rows: core.Rows,
	node:       int,
	open:       [dynamic]bool,
	visible:    [dynamic]int,
	branches:   Tree_Branches,
	last_node:  int, // the node the cursor last revealed; a cursor on a new node reveals even on the row it had
}

@(private) Tree_Ctx :: struct {
	using rc:    core.Rows_Ctx,
	nodes:       []Tree_Node,
	badge_key:   u64,
	open:        []bool,
	visible:     []int, // row to node
	branches:    ^Tree_Branches,
	columns:     []Column,
	cell:        Tree_Cell,
	node:        ^int,
	row:         int, // the cursor in rows
	first:       bf.Element, // a table's first cell in the last built row; every row shares its x and width
	on_activate: proc(user: rawptr, node: int),
	icon:        proc(slot: bf.Element, th: core.Theme, user: rawptr, node: int, expanded: bool),
	user:        rawptr,
}

// Nodes in depth-first order. Right and Left open, close and walk; a click on the arrow toggles.
// The pointer and key handlers read nodes, so keep the slice until the next frame is built.
tree_view :: proc(parent: bf.Element, th: core.Theme, id: u64, nodes: []Tree_Node, o := Tree{}) -> bf.Element {
	return tree_rows(parent, th, id, nodes, o, tree_row)
}

@(private) tree_rows :: proc(
	parent: bf.Element, th: core.Theme, id: u64, nodes: []Tree_Node,
	o: Tree, render: bf.List_Row,
	columns: []Column = nil, cell: Tree_Cell = nil,
) -> bf.Element {
	ui := parent.ui
	st, created := bf.keep(ui, id, Tree_State, proc(p: rawptr) {
		st := cast(^Tree_State)p
		delete(st.open)
		delete(st.visible)
		tree_branches_destroy(&st.branches)
	})
	if created {
		st.node, st.last_node = -1, -1
		st.open.allocator, st.visible.allocator = ui.allocator, ui.allocator
		tree_branches_init(&st.branches, ui.allocator)
	}
	c := bf.frame_new(ui, Tree_Ctx)
	c.nodes, c.open, c.on_activate, c.icon, c.user = nodes, o.expanded, o.activate, o.icon, o.user
	c.columns, c.cell = columns, cell
	c.badge_key = core.row_theme_key(th)
	if c.open == nil {
		resize(&st.open, len(nodes))
		c.open = st.open[:]
	}
	assert(len(c.open) == len(nodes), "tree: one expanded flag per node")
	c.node = o.cursor if o.cursor != nil else &st.node
	n: int
	c.visible, n, c.row = tree_visible_rows(nodes, c.open, &st.visible, c.node^)
	vh := o.height if o.height > 0 else o.style.height
	if vh <= 0 do vh = st.rows.h
	tree_branches_reset(&st.branches, nodes, c.visible, n, core.row_height(th), vh)
	c.branches = &st.branches
	c.r, c.count, c.cursor = &st.rows, n, &c.row
	c.moved, c.activate, c.keys, c.press, c.render, c.owner = tree_moved, tree_activate, tree_keys, tree_press, render, c
	// Rows reveal when the cursor's row changes. Here a row change alone does not count: only a new node
	// does, so the cursor's old row is compared as the row of the node it had.
	st.rows.last_cursor = c.row if c.node^ == st.last_node else -1
	el := core.rows(parent, th, id, &c.rc, o.height, o.style)
	tree_branches_clear(&st.branches)
	if c.row >= 0 && st.rows.last_cursor == c.row do st.last_node = tree_node_at(c, c.row) // rows revealed it, or it was already shown
	return el
}

@(private) tree_node_at :: proc(c: ^Tree_Ctx, row: int) -> int {
	if c.visible == nil do return row if row >= 0 && row < len(c.nodes) else -1
	return c.visible[row] if row >= 0 && row < len(c.visible) else -1
}

@(private) tree_parent :: proc(c: ^Tree_Ctx, node: int) -> bool {
	return tree_is_parent(c.nodes, node)
}

// The rows change, so the finished tree no longer matches the nodes.
@(private) tree_toggle :: proc(c: ^Tree_Ctx, node: int) {
	c.open[node] = !c.open[node]
	bf.invalidate(c.ui)
}

@(private) tree_moved :: proc(owner: rawptr, row: int) {
	c := cast(^Tree_Ctx)owner
	if node := tree_node_at(c, row); node >= 0 do c.node^ = node
}

@(private) tree_activate :: proc(owner: rawptr, row: int) {
	c := cast(^Tree_Ctx)owner
	node := tree_node_at(c, row)
	if node < 0 do return
	if tree_parent(c, node) do tree_toggle(c, node) // the callback sees the expansion it caused
	if c.on_activate != nil do c.on_activate(c.user, node)
}

@(private) tree_keys :: proc(owner: rawptr, ev: bf.Event) -> bool {
	c := cast(^Tree_Ctx)owner
	if c.row < 0 || (ev.key != .Left && ev.key != .Right) do return false
	node := tree_node_at(c, c.row)
	if node < 0 do return false
	parent := tree_parent(c, node)
	if parent && c.open[node] == (ev.key == .Left) {
		tree_toggle(c, node)
	} else if ev.key == .Right {
		if parent do core.rows_select(&c.rc, c.row + 1)
	} else {
		for r := c.row - 1; r >= 0; r -= 1 {
			if anc := tree_node_at(c, r); anc >= 0 && c.nodes[anc].depth < c.nodes[node].depth {
				core.rows_select(&c.rc, r)
				break
			}
		}
	}
	return true
}

@(private) tree_press :: proc(owner: rawptr, row: int, ev: bf.Event) -> bool {
	c := cast(^Tree_Ctx)owner
	node := tree_node_at(c, row)
	if node < 0 || !tree_parent(c, node) || !tree_chevron_hit(c.el, c.th, c.nodes[node].depth, ev.x, c.first) do return false
	core.rows_select(&c.rc, row)
	tree_toggle(c, node)
	return true
}

@(private) tree_row :: proc(cell: bf.Element, index: int, user: rawptr) {
	c := cast(^Tree_Ctx)user
	i := tree_node_at(c, index)
	if i < 0 do return
	node := c.nodes[i]
	tree_prefix(cell, c.th, c.branches, index, i, c.open[i], c.icon, c.user)
	key := hash.fnv64a(transmute([]byte)node.label)
	if node.badge != "" do key = bf.hash_values(key, node.badge, node.tone, c.badge_key)
	core.cached_row(cell, c.id, index, key, tree_content, c)
}

@(private) tree_content :: proc(cell: bf.Element, index: int, user: rawptr) {
	c := cast(^Tree_Ctx)user
	i := tree_node_at(c, index)
	if i < 0 do return
	node := c.nodes[i]
	bf.label(cell, node.label, {grow = 1, shrink = 1, clip = true})
	if node.badge != "" do overlays.pill(cell, c.th, node.badge, node.tone)
}

Property :: struct {
	name, value: string,
	dirty:       bool,
	tone:        core.Tone,
	header:      bool, // a group title; value is ignored
}

// Read-only inspector rows under group titles. Build editable rows with prop_row.
property_grid :: proc(
	parent: bf.Element, th: core.Theme, props: []Property,
	name_width: f32 = 120, style := bf.Style{},
) -> bf.Element {
	grid := bf.div(parent, core.style_merge({align = .Stretch}, style))
	for p in props {
		if p.header {
			bf.label(grid, p.name, {
				bold = true, fg = th.colors.muted, bg = th.colors.raised, font_size = th.font.caption,
				padding = bf.xy(th.space.md, th.space.sm),
			})
		} else {
			controls.prop_row(grid, th, p.name, p.value, {dirty = p.dirty, tone = p.tone, name_width = name_width})
		}
	}
	return grid
}
