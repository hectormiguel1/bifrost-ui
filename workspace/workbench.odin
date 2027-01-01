package workspace

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "../controls"
import "../core"
import layout "../layout"
import "../overlays"

// Below narrow_w, tabs replace the fixed-width sidebar. Build only the selected page.
Workbench_Opts :: struct {
	width, height: f32,
	labels:        [2]string,     // narrow tab labels for main and side
	selected:      ^int,          // caller-owned narrow page; clamped to 0 or 1. Required when narrow.
	scroll:        ^[2]bf.Scroll, // caller-owned scroll per page; nil keeps it by id
	side_w:        f32,           // wide width of the side page; 0 is 340
	narrow_w:      f32,           // widths below this use tabs; 0 is 760
	pad, gap:      f32,           // defaults to 8
}

Workbench :: struct {
	wide: bool,
	page: [2]Maybe(bf.Element), // wide: both set. Narrow: only the selected one.
}

workbench_view :: proc(parent: bf.Element, th: core.Theme, id: u64, o: Workbench_Opts) -> (wb: Workbench) {
	o := o
	o.side_w = o.side_w if o.side_w > 0 else 340
	o.narrow_w = o.narrow_w if o.narrow_w > 0 else 760
	o.pad = o.pad if o.pad > 0 else 8
	o.gap = o.gap if o.gap > 0 else 8
	wb.wide = o.width >= o.narrow_w
	root := bf.div(parent, {
		direction = .Row if wb.wide else .Column, width = o.width, height = o.height,
		align = .Stretch, gap = o.gap, padding = bf.all(o.pad),
	})
	sel := 0
	if !wb.wide {
		assert(o.selected != nil, "narrow workbench needs a selected pointer")
		o.selected^ = clamp(o.selected^, 0, 1)
		sel = o.selected^
		tabs := layout.Tabs{style = {height = core.control_height(th)}}
		layout.tab_bar(root, th, bf.sub(id, "tabs"), o.labels[:], o.selected, tabs)
	}
	for i in 0 ..< 2 {
		if !wb.wide && i != sel do continue
		// scroll_view merges over grow=1, so a zero grow cannot unset it. min and max pin the side width.
		s := bf.Style{direction = .Column, gap = 6}
		if wb.wide && i == 1 do s.min_width, s.max_width = o.side_w, o.side_w
		sc: ^bf.Scroll
		if o.scroll != nil do sc = &o.scroll[i]
		wb.page[i] = overlays.scroll_view(root, th, bf.sub(id, "page", u64(i)), s, sc)
	}
	return
}

// One labeled text row. The caller owns the editor, which holds the value.
Form_Row :: struct {
	id:       u64, // 0 derives bf.sub(inspector id, "row", index)
	label:    string,
	edit:     ^edit.Edit,
	disabled: bool, // greys this row only
}

Inspector_Opts :: struct {
	rows:          []Form_Row,
	dirty:         bool,            // caller-owned draft: enables Apply and Discard
	busy:          bool,            // disables every row and both buttons
	label_w:       f32,             // 0 is 96
	apply_label:   string,          // "" is "Apply"
	discard_label: string,          // "" is "Discard"
	apply_id:      u64,             // 0 derives bf.sub(id, "apply")
	discard_id:    u64,             // 0 derives bf.sub(id, "discard")
	on_apply:      proc(user: rawptr, id: u64),
	on_discard:    proc(user: rawptr, id: u64),
	user:          rawptr,
	message:       string,          // optional status line under the bar
}

// Form rows, then an Apply/Discard bar, then the optional message.
inspector_view :: proc(parent: bf.Element, th: core.Theme, id: u64, o: Inspector_Opts) {
	col := bf.div(parent, {direction = .Column, align = .Stretch, gap = th.space.xs})
	label_w := o.label_w if o.label_w > 0 else 96
	apply_label := o.apply_label if o.apply_label != "" else "Apply"
	discard_label := o.discard_label if o.discard_label != "" else "Discard"
	for &row, i in o.rows {
		rid := row.id if row.id != 0 else bf.sub(id, "row", u64(i))
		cell := bf.div(col, {direction = .Row, align = .Center, gap = th.space.sm})
		bf.label(cell, row.label, {width = label_w, fg = th.colors.muted})
		controls.text_field(cell, th, rid, row.edit, {style = {grow = 1, disabled = o.busy || row.disabled}})
	}
	bar := bf.div(col, {direction = .Row, align = .Center, gap = th.space.sm})
	aid := o.apply_id if o.apply_id != 0 else bf.sub(id, "apply")
	did := o.discard_id if o.discard_id != 0 else bf.sub(id, "discard")
	controls.button(bar, th, aid, apply_label, .Filled, bf.Style{
		on_click = o.on_apply, user = o.user, disabled = o.busy || !o.dirty,
	})
	controls.button(bar, th, did, discard_label, .Outlined, bf.Style{
		on_click = o.on_discard, user = o.user, disabled = o.busy || !o.dirty,
	})
	if o.message != "" do bf.label(col, o.message, {fg = th.colors.muted, clip = true})
}
