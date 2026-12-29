package workspace

import bf "bifrost:."
import "../core"

Asset_Grid :: struct {
	images: []u32, // Bifröst's one-based sampled image IDs
	count: int, // tile count for custom render content
	selected: []bool, // optional caller-owned selection flags
	columns: int, // zero chooses from the available width
	tile: f32, // zero uses 112 logical pixels
	gap: f32, // zero uses theme spacing
	height: f32,
	user: rawptr,
	render: bf.List_Row, // optional custom tile content; nil renders images[index]
	on_select: proc(user: rawptr, index: int, selected: bool),
	style: bf.Style,
}

@(private) Asset_Grid_Ctx :: struct { g: Asset_Grid, th: core.Theme, id: u64, count, cols: int, tile, gap, row_h: f32 }

// Only visible thumbnail rows are built. Selection is stored in the caller's bool slice.
asset_grid :: proc(parent: bf.Element, th: core.Theme, id: u64, g: Asset_Grid) -> bf.Element {
	x := bf.frame_new(parent.ui, Asset_Grid_Ctx)
	x.g, x.th, x.id = g, th, id
	x.count = max(g.count, 0) if g.render != nil && g.count > 0 else len(g.images)
	x.tile = g.tile if g.tile > 0 else 112
	x.gap = g.gap if g.gap > 0 else th.space.sm
	w := g.style.width
	if w <= 0 { w = parent.ui.viewport.w }
	x.cols = g.columns
	if x.cols < 1 { x.cols = max(1, int((w + x.gap) / (x.tile + x.gap))) }
	x.row_h = x.tile + x.gap
	return bf.list(parent, id, &asset_grid_scroll(parent.ui, id).scroll, (x.count+x.cols-1)/x.cols, x.row_h, g.height, asset_grid_row, x,
		{clip = true, bg = th.colors.surface, fg = th.colors.text, width = g.style.width, height = g.style.height})
}

@(private) Asset_Grid_State :: struct { scroll: bf.Scroll }
@(private) asset_grid_scroll :: proc(ui: ^bf.UI, id: u64) -> ^Asset_Grid_State {
	s, _ := bf.keep(ui, bf.sub(id, core.Part.Body), Asset_Grid_State)
	return s
}

@(private) asset_grid_row :: proc(row: bf.Element, ri: int, user: rawptr) {
	x := cast(^Asset_Grid_Ctx)user
	line := bf.div(row, {direction = .Row, gap = x.gap, height = x.tile, align = .Stretch})
	for col in 0..<x.cols {
		i := ri*x.cols+col
		if i >= x.count do break
		sel := i < len(x.g.selected) && x.g.selected[i]
		ctx := bf.frame_new(row.ui, Asset_Tile_Ctx)
		ctx.x, ctx.index = x, i
		s := bf.Style{id = bf.sub(x.id, core.Part.Item, u64(i)), grow = 1, shrink = 1, clip = true, radius = x.th.radii.small,
			bg = x.th.colors.inset, hover = x.th.colors.hover, pressed = x.th.colors.pressed, border = x.th.colors.accent,
			border_width = 2 if sel else 0, focusable = true, user = ctx, on_click = asset_tile_click}
		if x.g.render != nil {
			s.direction, s.align = .Column, .Stretch
		}
		cell := bf.div(line, s)
		if x.g.render != nil {
			x.g.render(cell, i, x.g.user)
		} else {
			bf.image(cell, x.g.images[i], {grow = 1, shrink = 1, align = .Center, justify = .Center, clip = true})
		}
	}
}
@(private) Asset_Tile_Ctx :: struct { x: ^Asset_Grid_Ctx, index: int }
@(private) asset_tile_click :: proc(user: rawptr, _: u64) {
	c := cast(^Asset_Tile_Ctx)user
	i := c.index
	if i < len(c.x.g.selected) { c.x.g.selected[i] = !c.x.g.selected[i] }
	if c.x.g.on_select != nil do c.x.g.on_select(c.x.g.user, i, i < len(c.x.g.selected) && c.x.g.selected[i])
}

Image_Viewer_State :: struct { zoom: f32, pan_x, pan_y: f32, dragging: bool, pointer_x, pointer_y: f32 }
Image_Viewer :: struct {
	image: u32,
	width, height: f32,
	state: ^Image_Viewer_State,
	user: rawptr,
	paint: proc(c: bf.Canvas, user: rawptr), // optional custom content drawn in zoomed/panned bounds
	style: bf.Style,
}

// A clipped image canvas. Wheel zooms around the pointer; primary drag pans; fit resets it.
image_viewer :: proc(parent: bf.Element, th: core.Theme, id: u64, v: Image_Viewer) -> bf.Element {
	s, _ := bf.keep(parent.ui, bf.sub(id, core.Part.Body), Image_Viewer_State)
	if v.state != nil { s = v.state }
	if !(s.zoom > 0) do s.zoom = 1
	c := bf.frame_new(parent.ui, Viewer_Ctx)
	c.state, c.th, c.image_w, c.image_h = s, th, v.width, v.height
	style := core.style_merge({id = id, grow = 1, shrink = 1, clip = true, focusable = true, bg = th.colors.inset}, v.style)
	core.hook(parent.ui, &style, c, on_event = viewer_event)
	root := bf.div(parent, style)
	c.root = root
	w, h := max(v.width*s.zoom, 1), max(v.height*s.zoom, 1)
	line := bf.div(root, {direction = .Column, gap = min(s.pan_y, 0), grow = 1, shrink = 1})
	bf.div(line, {height = max(s.pan_y, 0), shrink = 0})
	row := bf.div(line, {direction = .Row, gap = min(s.pan_x, 0), height = h, shrink = 0})
	bf.div(row, {width = max(s.pan_x, 0), shrink = 0})
	slot := bf.Style{width = w, height = h, shrink = 0, clip = true}
	if v.paint != nil {
		slot.paint, slot.user = v.paint, v.user
		bf.div(row, slot)
	} else {
		bf.image(row, v.image, slot)
	}
	return root
}
@(private) Viewer_Ctx :: struct { state: ^Image_Viewer_State, th: core.Theme, root: bf.Element, image_w, image_h: f32 }
@(private) viewer_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Viewer_Ctx)user
	#partial switch ev.kind {
	case .Scroll:
		b := bf.bounds(c.root)
		old := c.state.zoom
		c.state.zoom = clamp(old * (1.12 if ev.dy > 0 else 1/1.12), 0.05, 32)
		k := c.state.zoom/old
		c.state.pan_x = clamp(ev.x-b.x - (ev.x-b.x-c.state.pan_x)*k, min(0, b.w-c.image_w*c.state.zoom), 0)
		c.state.pan_y = clamp(ev.y-b.y - (ev.y-b.y-c.state.pan_y)*k, min(0, b.h-c.image_h*c.state.zoom), 0)
		return true
	case .Down:
		if ev.button == .Primary { c.state.dragging, c.state.pointer_x, c.state.pointer_y = true, ev.x, ev.y; return true }
	case .Move:
		if c.state.dragging {
			b := bf.bounds(c.root)
			c.state.pan_x = clamp(c.state.pan_x+ev.x-c.state.pointer_x, min(0, b.w-c.image_w*c.state.zoom), 0)
			c.state.pan_y = clamp(c.state.pan_y+ev.y-c.state.pointer_y, min(0, b.h-c.image_h*c.state.zoom), 0)
			c.state.pointer_x, c.state.pointer_y = ev.x, ev.y
			return true
		}
	case .Up: c.state.dragging = false
	case .Key_Down:
		if ev.key == .Home { c.state.zoom, c.state.pan_x, c.state.pan_y, c.state.dragging = 1, 0, 0, false; return true }
	case .Blur, .Leave: c.state.dragging = false
	}
	return false
}

Reorderable_List :: struct {
	count: int,
	height, row_height: f32,
	user: rawptr,
	render: proc(row: bf.Element, index: int, user: rawptr),
	move: proc(user: rawptr, from, to: int),
	style: bf.Style,
}
@(private) Reorder_State :: struct { from, to: int, active: bool }
@(private) Reorder_Ctx :: struct { id: u64, count: int, row_h: f32, state: ^Reorder_State, user: rawptr, th: core.Theme, move: proc(user: rawptr, from, to: int), render: proc(row: bf.Element, index: int, user: rawptr), el: bf.Element, scroll: ^bf.Scroll }

// Virtual rows can be reordered by dragging. The accent bar marks the current insertion row.
reorderable_list :: proc(parent: bf.Element, th: core.Theme, id: u64, l: Reorderable_List) -> bf.Element {
	c := bf.frame_new(parent.ui, Reorder_Ctx)
	c.state, _ = bf.keep(parent.ui, bf.sub(id, core.Part.Body, 1), Reorder_State)
	c.id, c.count, c.row_h, c.user, c.move, c.render, c.th = id, l.count, l.row_height, l.user, l.move, l.render, th
	if !(c.row_h > 0) do c.row_h = core.row_height(th)
	s := core.style_merge({bg = th.colors.surface, fg = th.colors.text}, l.style)
	core.hook(parent.ui, &s, c, on_event = reorder_event, paint = reorder_paint)
	c.scroll, _ = bf.keep(parent.ui, bf.sub(id, core.Part.Body), bf.Scroll)
	c.el = bf.list(parent, id, c.scroll, max(l.count, 0), c.row_h, l.height, reorder_row, c, s)
	return c.el
}
@(private) reorder_row :: proc(row: bf.Element, index: int, user: rawptr) {
	c := cast(^Reorder_Ctx)user
	if c.render != nil do c.render(row, index, c.user)
}
@(private) reorder_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Reorder_Ctx)user
	#partial switch ev.kind {
	case .Down:
		if c.count <= 0 do return false
		i := clamp(int((ev.y-bf.bounds(c.el).y+c.scroll.y)/c.row_h), 0, c.count-1)
		c.state.from, c.state.to, c.state.active = i, i, true
	case .Move: if c.state.active && c.count > 0 do c.state.to = clamp(int((ev.y-bf.bounds(c.el).y+c.scroll.y)/c.row_h), 0, c.count-1)
	case .Up: if c.state.active && c.move != nil && c.state.from != c.state.to do c.move(c.user, c.state.from, c.state.to); c.state.active = false
	case .Blur: c.state.active = false
	}
	return c.state.active
}
@(private) reorder_paint :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Reorder_Ctx)user
	if x.state.active { bf.quad(c, {0, f32(x.state.to)*x.row_h, c.bounds.w, 3}, x.th.colors.accent) }
}
