package workspace

import bf "bifrost:."
import "../controls"
import "../core"
import layout "../layout"
import "../overlays"

// A document belongs to one of the dock's two panes. key is its stable identity; keep it unique
// within the dock. Pinned tabs stay before unpinned tabs in each pane.
Dock_Document :: struct {
	key:    string,
	title:  string,
	pane:   int,
	pinned: bool,
	dirty:  bool,
}

Dock_Change :: enum {Close, Pin}

Dock_Options :: struct {
	ratio: ^f64, // first pane's share; nil keeps it in the UI
	min, max: f64,
	on_change: proc(user: rawptr, change: Dock_Change, key: string),
	user: rawptr,
	style: bf.Style,
}

@(private) Dock_State :: struct {
	drag_id: u64,
	drag_start: [2]f32,
	drag_active: bool,
	drag_moved: bool,
	pane_elements: [2]bf.Element,
}

@(private) Dock_Tab_Ctx :: struct {
	ui: ^bf.UI,
	root: u64,
	id: u64,
	documents: []Dock_Document,
	active: ^string,
	active_keys: ^[2]string,
	state: ^Dock_State,
	pane: int,
	options: Dock_Options,
}

// Tabs for documents in one pane. The caller owns documents and active_key. Click selects;
// arrows/Home/End navigate; Ctrl+W or Delete closes; Ctrl+Shift+Left/Right moves a tab.
// Dragging a tab reorders within the pane or moves it to the other pane when used in dock_area.
document_tabs :: proc(
	parent: bf.Element, th: core.Theme, id: u64, documents: []Dock_Document, pane: int, active_key: ^string,
	o := Dock_Options{},
) -> bf.Element {
	return dock_tabs(parent, th, 0, id, documents, pane, active_key, nil, nil, o)
}

@(private)
dock_tabs :: proc(
	parent: bf.Element, th: core.Theme, root, id: u64, documents: []Dock_Document, pane: int, active_key: ^string,
	active_keys: ^[2]string, state: ^Dock_State, o: Dock_Options,
) -> bf.Element {
	ui, c := parent.ui, th.colors
	bar_style := bf.Style{direction = .Row, align = .Stretch, height = core.control_height(th), gap = th.space.xs, bg = c.surface, clip = true}
	if root == 0 {
		bar_style = core.style_merge(bar_style, o.style)
		bar_style.id = id
	}
	bar := bf.div(parent, bar_style)
	for doc in documents {
		if doc.pane != pane do continue
		selected := active_key != nil && active_key^ == doc.key
		ctx := bf.frame_new(ui, Dock_Tab_Ctx)
		ctx^ = {ui, root, id, documents, active_key, active_keys, state, pane, o}
		s := controls.button_style(th, .Ghost)
		s.id, s.focusable, s.user = bf.sub(bf.sub(id, core.Part.Item), doc.key), true, ctx
		s.bold, s.bg, s.fg = selected, (c.selected if selected else c.surface), c.text
		s.on_click, s.on_event = dock_pick, dock_tab_event
		tab := bf.div(bar, s)
		if doc.pinned do bf.label(tab, "P", {fg = c.accent, bold = true})
		if doc.dirty do controls.icon(tab, .Dot, c.warning, 8)
		bf.label(tab, doc.title, {bold = selected, shrink = 1, clip = true})
		pin := bf.Style{id = bf.sub(bf.sub(id, core.Part.Action), bf.sub(bf.sub(id, core.Part.Item), doc.key)), width = 16, min_width = 16, height = 16,
			align = .Center, justify = .Center, radius = th.radii.small, hover = c.hover, user = ctx, on_click = dock_pin}
		bf.label(bf.div(tab, pin), "P", {fg = c.muted})
		close := bf.Style{id = bf.sub(bf.sub(id, core.Part.Close), doc.key), width = 16, min_width = 16, height = 16,
			align = .Center, justify = .Center, radius = th.radii.small, hover = c.hover, user = ctx, on_click = dock_close}
		controls.icon(bf.div(tab, close), .Close, c.muted, 12)
	}
	return bar
}

// Two-pane document dock with a draggable split. active_keys stores one selected stable key per pane. Pass a body callback to build each pane's content.
// This deliberately supports two panes and flat tab lists; nested split trees and tear-off windows
// are outside this control's scope.
dock_area :: proc(
	parent: bf.Element, th: core.Theme, id: u64, documents: []Dock_Document, active_keys: ^[2]string,
	build: proc(parent: bf.Element, pane: int, user: rawptr), user: rawptr = nil, o := Dock_Options{},
) -> (first, second: bf.Element) {
	state, _ := bf.keep(parent.ui, bf.sub(id, core.Part.Action), Dock_State)
	if state.drag_active && !bf.captured(parent.ui, state.drag_id) {
		state.drag_active, state.drag_moved = false, false
	}
	box := bf.div(parent, core.style_merge({direction = .Column, align = .Stretch, grow = 1, shrink = 1, clip = true, bg = th.colors.surface}, o.style))
	first, second = layout.split_pane(box, th, bf.sub(id, core.Part.Second), layout.Split{ratio = o.ratio, min = o.min, max = o.max})
	panes := [2]bf.Element{first, second}
	for pane in 0 ..< 2 {
		state.pane_elements[pane] = panes[pane]
		col := bf.div(panes[pane], {direction = .Column, align = .Stretch, grow = 1, shrink = 1, clip = true})
		dock_tabs(col, th, id, bf.sub(id, core.Part.Item, u64(pane)), documents, pane, &active_keys[pane], active_keys, state, o)
		overlays.divider(col, th)
		body := bf.div(col, {align = .Stretch, grow = 1, shrink = 1, clip = true})
		if build != nil do build(body, pane, user)
	}
	return
}

@(private)
dock_pick :: proc(user: rawptr, id: u64) {
	ctx := cast(^Dock_Tab_Ctx)user
	if ctx.active != nil do ctx.active^ = dock_key_for_id(ctx.documents, ctx.id, id)
}

@(private)
dock_key_for_id :: proc(documents: []Dock_Document, id, target: u64) -> string {
	for doc in documents {
		if bf.sub(bf.sub(id, core.Part.Item), doc.key) == target do return doc.key
	}
	return ""
}

@(private) dock_tab_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	ctx := cast(^Dock_Tab_Ctx)user
	key := dock_key_for_id(ctx.documents, ctx.id, id)
	if ev.kind == .Key_Down {
		if ev.key == .Enter || ev.key == .Space {
			if ctx.active != nil && key != "" do ctx.active^ = key
			return true
		}
		if ev.ctrl && ev.shift && (ev.key == .Left || ev.key == .Right) {
			if key != "" {
				dock_nudge(ctx.documents, key, ctx.pane, ev.key == .Left)
				if ctx.active != nil do ctx.active^ = key
			}
			return true
		}
		if ev.key == .Left || ev.key == .Right || ev.key == .Home || ev.key == .End {
			if ctx.active != nil {
				first, second, last, prev, next := "", "", "", "", ""
				found := false
				for doc in ctx.documents {
					if doc.pane != ctx.pane do continue
					if first == "" {
						first = doc.key
					} else if second == "" {
						second = doc.key
					}
					if found {
						if next == "" do next = doc.key
					} else if doc.key == key {
						found = true
					} else {
						prev = doc.key
					}
					last = doc.key
				}
				if first != "" {
					target: string
					if ev.key == .Home {
						target = first
					} else if ev.key == .End {
						target = last
					} else if ev.key == .Left {
						target = prev if prev != "" else last
					} else {
						if !found do next = second
						target = next if next != "" else first
					}
					ctx.active^ = target
					bf.focus(ctx.ui, bf.sub(bf.sub(ctx.id, core.Part.Item), target))
				}
			}
			return true
		}
		if ev.ctrl && ev.key == .W || ev.key == .Delete {
			if ctx.options.on_change != nil && key != "" do ctx.options.on_change(ctx.options.user, .Close, key)
			return true
		}
	}
	if ctx.state == nil do return false
	if ev.kind == .Blur { ctx.state.drag_active, ctx.state.drag_moved = false, false; return true }
	if ev.kind == .Down {
		if ev.button != .Primary || !bf.captured(ctx.ui, id) || key == "" do return false
		ctx.state.drag_id, ctx.state.drag_active, ctx.state.drag_moved = id, true, false
		ctx.state.drag_start = {ev.x, ev.y}
		return true
	}
	if ev.kind == .Move && ctx.state.drag_active {
		if ev.button != .Primary do return false
		if !bf.captured(ctx.ui, ctx.state.drag_id) || dock_key_for_id(ctx.documents, ctx.id, ctx.state.drag_id) == "" {
			ctx.state.drag_active, ctx.state.drag_moved = false, false
			return true
		}
		dx, dy := ev.x - ctx.state.drag_start[0], ev.y - ctx.state.drag_start[1]
		if dx*dx + dy*dy >= 25 do ctx.state.drag_moved = true
		return true
	}
	if ev.kind == .Up && ctx.state.drag_active {
		if ev.button != .Primary do return false
		drag_id, moved := ctx.state.drag_id, ctx.state.drag_moved
		ctx.state.drag_active, ctx.state.drag_moved = false, false
		if !moved || bf.released_from(ctx.ui) != drag_id do return false
		drag_key := dock_key_for_id(ctx.documents, ctx.id, drag_id)
		if drag_key == "" do return true
		pane := 0
		if ev.x >= bf.bounds(ctx.state.pane_elements[1]).x do pane = 1
		before := ""
		for doc in ctx.documents {
			if doc.pane != pane || doc.key == drag_key do continue
			tab_id := bf.sub(bf.sub(bf.sub(ctx.root, core.Part.Item, u64(pane)), core.Part.Item), doc.key)
			index, ok := ctx.ui.indices[tab_id]
			if !ok do continue
			b := ctx.ui.nodes[index].bounds
			if ev.x < b.x + b.w / 2 { before = doc.key; break }
		}
		source_pane := ctx.pane
		dock_reorder(ctx.documents, drag_key, pane, before)
		if ctx.active_keys != nil {
			ctx.active_keys[pane] = drag_key
			if source_pane != pane && ctx.active_keys[source_pane] == drag_key {
				ctx.active_keys[source_pane] = dock_first_key(ctx.documents, source_pane)
			}
		} else if ctx.active != nil && source_pane == pane {
			ctx.active^ = drag_key
		}
		return true
	}
	return false
}

@(private) dock_first_key :: proc(documents: []Dock_Document, pane: int) -> string {
	for doc in documents do if doc.pane == pane do return doc.key
	return ""
}

@(private) dock_nudge :: proc(documents: []Dock_Document, key: string, pane: int, left: bool) {
	from := dock_doc_index(documents, key)
	if from < 0 || documents[from].pane != pane do return
	target := -1
	if left {
		for i := from - 1; i >= 0; i -= 1 {
			if documents[i].pane == pane { target = i; break }
		}
	} else {
		for i in from + 1 ..< len(documents) {
			if documents[i].pane == pane { target = i; break }
		}
	}
	if target < 0 || documents[target].pinned != documents[from].pinned do return
	anchor := documents[target].key
	if !left {
		anchor = ""
		for i in target + 1 ..< len(documents) {
			if documents[i].pane == pane { anchor = documents[i].key; break }
		}
	}
	dock_reorder(documents, key, pane, anchor)
}

@(private) dock_doc_index :: proc(documents: []Dock_Document, key: string) -> int {
	for doc, i in documents do if doc.key == key do return i
	return -1
}

@(private)
dock_reorder :: proc(documents: []Dock_Document, key: string, pane: int, before_key: string) {
	from := dock_doc_index(documents, key)
	if from < 0 do return
	if documents[from].pane == pane && before_key == key do return
	moving := documents[from]
	moving.pane = pane
	n := len(documents) - 1
	for i in from ..< n do documents[i] = documents[i + 1]
	to := -1
	first_unpinned, last_pinned, pane_end := -1, -1, n
	for doc, i in documents[:n] {
		if doc.pane != pane do continue
		pane_end = i + 1
		if doc.pinned {
			last_pinned = i
		} else if first_unpinned < 0 {
			first_unpinned = i
		}
		if before_key != "" && to < 0 && doc.key == before_key do to = i
	}
	if to < 0 do to = pane_end
	if moving.pinned {
		if first_unpinned >= 0 && to > first_unpinned do to = first_unpinned
	} else if last_pinned >= 0 && to <= last_pinned {
		to = last_pinned + 1
	}
	for i := n; i > to; i -= 1 do documents[i] = documents[i - 1]
	documents[to] = moving
}

@(private)
dock_pin :: proc(user: rawptr, id: u64) {
	ctx := cast(^Dock_Tab_Ctx)user
	key := ""
	for &doc in ctx.documents {
		if bf.sub(bf.sub(ctx.id, core.Part.Action), bf.sub(bf.sub(ctx.id, core.Part.Item), doc.key)) == id {
			doc.pinned = !doc.pinned
			key = doc.key
			anchor := ""
			for candidate in ctx.documents {
				if candidate.pane == doc.pane && !candidate.pinned && candidate.key != key { anchor = candidate.key; break }
			}
			dock_reorder(ctx.documents, key, doc.pane, anchor)
			break
		}
	}
	if ctx.options.on_change != nil && key != "" do ctx.options.on_change(ctx.options.user, .Pin, key)
}

@(private)
dock_close :: proc(user: rawptr, id: u64) {
	ctx := cast(^Dock_Tab_Ctx)user
	key := ""
	for doc in ctx.documents {
		if bf.sub(bf.sub(ctx.id, core.Part.Close), doc.key) == id do key = doc.key
	}
	if ctx.options.on_change != nil && key != "" do ctx.options.on_change(ctx.options.user, .Close, key)
}
