package gallery

import bf "bifrost:."
import controls "../../controls"
import ui "../.."
import "core:fmt"
import "core:math"

@(private) ID_AS_GRID_ALL    :: u64(120001)
@(private) ID_AS_GRID_CLEAR  :: u64(120002)
@(private) ID_AS_GRID        :: u64(120100)
@(private) ID_AS_VIEWER      :: u64(120200)
@(private) ID_AS_ZOOM_OUT    :: u64(120201)
@(private) ID_AS_ZOOM_IN     :: u64(120202)
@(private) ID_AS_ZOOM_FIT    :: u64(120203)
@(private) ID_AS_REORDER     :: u64(120300)
@(private) ID_AS_REORDER_RST :: u64(120301)

@(private) ASSET_COUNT :: 8
@(private) LAYER_COUNT :: 6
@(private) VIEWER_W    :: f32(490)
@(private) VIEWER_H    :: f32(360)

@(private)
Asset_Meta :: struct {
	name: string,
	dims: string,
	kind: string,
	size: string,
}

@(private)
ASSETS_META := [ASSET_COUNT]Asset_Meta{
	{"aurora.svg", "1024x1024", "Vector", "24 KB"},
	{"pulse.png", "512x512", "Texture", "88 KB"},
	{"bauhaus.svg", "1024x768", "Vector", "18 KB"},
	{"blocks.png", "1024x1024", "Render", "142 KB"},
	{"waves.webp", "1280x720", "Backdrop", "64 KB"},
	{"mosaic.png", "512x512", "Pattern", "52 KB"},
	{"orbit.jpg", "1600x900", "Scene", "196 KB"},
	{"grid.svg", "1024x1024", "Drafting", "14 KB"},
}

@(private)
Asset_Layer :: struct {
	name: string,
	role: string,
	tag:  string,
	size: string,
	tone: ui.Tone,
}

@(private)
INITIAL_LAYERS := [LAYER_COUNT]Asset_Layer{
	{"backdrop.svg", "Sky gradient and horizon", "BG", "24 KB", .Info},
	{"terrain.png", "Low-poly ridgeline pass", "Mesh", "184 KB", .Success},
	{"lighting.json", "Key light and exposure rig", "Data", "4 KB", .Warning},
	{"audio_bed.wav", "Ambient loop stem", "Audio", "1.4 MB", .Accent},
	{"shaders.odin", "Procedural grid shader", "Code", "12 KB", .Info},
	{"release.zip", "Packed gallery bundle", "Archive", "3.2 MB", .Neutral},
}

@(private)
Asset_Icon_Sample :: struct {
	name:     string,
	category: string,
	folder:   bool,
	expanded: bool,
}

@(private)
AS_ICON_SAMPLES := [?]Asset_Icon_Sample{
	{"main.odin", "Source", false, false},
	{"hero.png", "Image", false, false},
	{"pack.zip", "Archive", false, false},
	{"loop.wav", "Music", false, false},
	{"scene.json", "Data", false, false},
	{"notes.md", "Text", false, false},
	{"cache.bin", "Generic", false, false},
	{"assets", "Folder", true, false},
	{"scenes", "Open dir", true, true},
}

Assets :: struct {
	selected:     [ASSET_COUNT]bool,
	active_asset: int,
	viewer:       ui.Image_Viewer_State,
	layers:       [LAYER_COUNT]Asset_Layer,
	moves:        int,
}

assets_init :: proc(d: ^Assets) {
	d^ = {}
	d.selected[0] = true
	d.selected[3] = true
	d.active_asset = 0
	d.viewer.zoom = 1
	d.layers = INITIAL_LAYERS
}

assets_destroy :: proc(d: ^Assets) {
	d^ = {}
}

@(private)
as_selected_count :: proc(d: ^Assets) -> int {
	n := 0
	for s in d.selected {
		if s do n += 1
	}
	return n
}

@(private)
as_select_all :: proc(user: rawptr, _: u64) {
	d := cast(^Assets)user
	for &s in d.selected do s = true
}

@(private)
as_select_clear :: proc(user: rawptr, _: u64) {
	d := cast(^Assets)user
	for &s in d.selected do s = false
}

@(private)
Assets_Ctx :: struct {
	d:  ^Assets,
	th: ui.Theme,
}

@(private)
as_tile_select :: proc(user: rawptr, index: int, _: bool) {
	d := (cast(^Assets_Ctx)user).d
	d.active_asset = index
	d.viewer.zoom, d.viewer.pan_x, d.viewer.pan_y, d.viewer.dragging = 1, 0, 0, false
}

@(private)
as_zoom_in :: proc(user: rawptr, _: u64) {
	d := cast(^Assets)user
	d.viewer.zoom = clamp(d.viewer.zoom * 1.25, 0.25, 8.0)
}

@(private)
as_zoom_out :: proc(user: rawptr, _: u64) {
	d := cast(^Assets)user
	d.viewer.zoom = clamp(d.viewer.zoom / 1.25, 0.25, 8.0)
	d.viewer.pan_x = clamp(d.viewer.pan_x, min(0, VIEWER_W - VIEWER_W * d.viewer.zoom), 0)
	d.viewer.pan_y = clamp(d.viewer.pan_y, min(0, VIEWER_H - VIEWER_H * d.viewer.zoom), 0)
}

@(private)
as_zoom_fit :: proc(user: rawptr, _: u64) {
	d := cast(^Assets)user
	d.viewer.zoom, d.viewer.pan_x, d.viewer.pan_y, d.viewer.dragging = 1, 0, 0, false
}

@(private)
as_reorder_reset :: proc(user: rawptr, _: u64) {
	d := cast(^Assets)user
	d.layers = INITIAL_LAYERS
	d.moves = 0
}

@(private)
as_reorder_move :: proc(user: rawptr, from, to: int) {
	d := (cast(^Assets_Ctx)user).d
	if from < 0 || from >= LAYER_COUNT || to < 0 || to >= LAYER_COUNT || from == to do return
	item := d.layers[from]
	if from < to {
		for i in from ..< to do d.layers[i] = d.layers[i + 1]
	} else {
		for i := from; i > to; i -= 1 do d.layers[i] = d.layers[i - 1]
	}
	d.layers[to] = item
	d.moves += 1
}

@(private)
as_reorder_paint_grip :: proc(c: bf.Canvas, user: rawptr) {
	col := (cast(^bf.Color)user)^
	for row in 0 ..< 3 {
		for col_i in 0 ..< 2 {
			bf.quad(c, {2 + f32(col_i) * 5, 3 + f32(row) * 4, 2.5, 2.5}, col, 1.25)
		}
	}
}

@(private)
as_reorder_row :: proc(row: bf.Element, index: int, user: rawptr) {
	ctx := cast(^Assets_Ctx)user
	d, th := ctx.d, ctx.th
	c := th.colors
	if index < 0 || index >= LAYER_COUNT do return
	layer := d.layers[index]
	line := bf.div(row, {
		direction = .Row,
		align     = .Center,
		gap       = 8,
		height    = 36,
		padding   = bf.xy(10, 0),
		bg        = c.raised if index % 2 == 1 else c.surface,
	})
	grip_col := bf.frame_new(row.ui, bf.Color)
	grip_col^ = c.muted
	bf.div(line, {width = 11, height = 16, min_width = 11, paint = as_reorder_paint_grip, user = grip_col})

	bf.label(line, as_fstr(row.ui, "%02d", index + 1), {width = 22, mono = true, font_size = 11, fg = c.muted, text_align = .Center})
	controls.file_icon(line, th, layer.name, false, false)

	txt := bf.div(line, {direction = .Column, gap = 0, grow = 1, shrink = 1, clip = true})
	bf.label(txt, layer.name, {font_size = th.font.caption, bold = true, fg = c.text, clip = true})
	bf.label(txt, layer.role, {font_size = 11, fg = c.muted, clip = true})

	ui.pill(line, th, layer.tag, layer.tone)
	bf.label(line, layer.size, {width = 52, mono = true, font_size = 11, fg = c.muted, text_align = .End})
}

// Banded gradient kept lean so procedural artwork renders briskly in Vulkan.
@(private)
art_gradient :: proc(c: bf.Canvas, r: bf.Rect, top, bottom: bf.Color, bands := 16) {
	if r.w <= 0 || r.h <= 0 do return
	bh := r.h / f32(bands)
	for i in 0 ..< bands {
		t := (f32(i) + 0.5) / f32(bands)
		bf.quad(c, {r.x, r.y + f32(i) * bh, r.w, bh + 0.6}, bf.drawing_color_lerp(top, bottom, t))
	}
}

@(private)
paint_art :: proc(c: bf.Canvas, r: bf.Rect, index: int) {
	x, y, w, h := r.x, r.y, r.w, r.h
	if w <= 1 || h <= 1 do return
	s := min(w, h)
	switch index % ASSET_COUNT {
	case 0: // Aurora horizon
		art_gradient(c, r, bf.rgb(0x101B3B), bf.rgb(0x2B4C7E), 16)
		stars := [6][2]f32{{0.15, 0.18}, {0.32, 0.12}, {0.58, 0.2}, {0.78, 0.15}, {0.88, 0.28}, {0.42, 0.28}}
		for st in stars {
			bf.quad(c, {x + w * st[0], y + h * st[1], s * 0.025, s * 0.025}, bf.rgba(0xFFFFFFCC), s * 0.0125)
		}
		bf.quad(c, {x + w * 0.31, y + h * 0.24, s * 0.38, s * 0.38}, bf.rgba(0xF2B55133), s * 0.19)
		bf.quad(c, {x + w * 0.37, y + h * 0.3, s * 0.26, s * 0.26}, bf.rgb(0xF2B551), s * 0.13)
		art_gradient(c, {x, y + h * 0.56, w, h * 0.44}, bf.rgb(0x1D5D6E), bf.rgb(0x0B1E2D), 10)
		bf.quad(c, {x, y + h * 0.64, w * 0.62, h * 0.36}, bf.rgb(0x133B5C), s * 0.02)
		bf.quad(c, {x + w * 0.42, y + h * 0.58, w * 0.58, h * 0.42}, bf.rgb(0x0F2942), s * 0.02)
		bf.quad(c, {x + w * 0.08, y + h * 0.42, w * 0.84, h * 0.05}, bf.rgba(0x4CC38ACC), h * 0.025)
		bf.quad(c, {x + w * 0.2, y + h * 0.5, w * 0.6, h * 0.035}, bf.rgba(0x56C2E6AA), h * 0.018)
		for i in 0 ..< 4 {
			fi := f32(i)
			bw := w * (0.42 - fi * 0.08)
			bf.quad(c, {x + (w - bw) * 0.5, y + h * (0.76 + fi * 0.055), bw, h * 0.02}, bf.rgba(0xF2B55166), h * 0.01)
		}

	case 1: // Concentric pulse
		art_gradient(c, r, bf.rgb(0x0D1522), bf.rgb(0x16243B), 12)
		cx, cy := x + w * 0.5, y + h * 0.5
		rings := [4]f32{0.82, 0.6, 0.38, 0.18}
		colors := [4]bf.Color{bf.rgba(0x5B9DFF55), bf.rgba(0x56C2E688), bf.rgba(0x4CC38ACC), bf.rgb(0x5B9DFF)}
		for rad, i in rings {
			d := s * rad
			if i == 3 {
				bf.quad(c, {cx - d * 0.5, cy - d * 0.5, d, d}, colors[i], d * 0.5)
			} else {
				bf.quad(c, {cx - d * 0.5, cy - d * 0.5, d, d}, bf.Color{}, d * 0.5, colors[i], max(1.5, s * 0.028))
			}
		}
		sat := [3][2]f32{{0.41, 0.0}, {-0.2, 0.24}, {0.1, -0.3}}
		for pt in sat {
			ds := s * 0.075
			bf.quad(c, {cx + s * pt[0] - ds * 0.5, cy + s * pt[1] - ds * 0.5, ds, ds}, bf.rgb(0xF2B551), ds * 0.5)
		}

	case 2: // Bauhaus grid
		bf.quad(c, r, bf.rgb(0xF4EDE2))
		bf.quad(c, {x, y, w * 0.5, h * 0.5}, bf.rgb(0x1F6FEB))
		bf.quad(c, {x + w * 0.5, y, w * 0.5, h * 0.5}, bf.rgb(0xF2B551))
		bf.quad(c, {x, y + h * 0.5, w * 0.5, h * 0.5}, bf.rgb(0xD94B5E))
		bf.quad(c, {x + w * 0.5, y + h * 0.5, w * 0.5, h * 0.5}, bf.rgb(0x1A1F27))
		d := s * 0.36
		bf.quad(c, {x + w * 0.25 - d * 0.5, y + h * 0.25 - d * 0.5, d, d}, bf.rgb(0xF4EDE2), d * 0.5)
		bf.quad(c, {x + w * 0.62, y + h * 0.14, w * 0.26, h * 0.22}, bf.rgb(0x1A1F27), s * 0.02)
		bf.quad(c, {x + w * 0.12, y + h * 0.64, w * 0.26, h * 0.12}, bf.rgb(0xF4EDE2), s * 0.02)
		bf.quad(c, {x + w * 0.62, y + h * 0.62, d * 0.72, d * 0.72}, bf.rgb(0x4CC38A), d * 0.36)

	case 3: // Stacked architectural blocks
		art_gradient(c, r, bf.rgb(0x141824), bf.rgb(0x232B40), 12)
		for i in 1 ..< 5 {
			fy := y + h * (0.65 + f32(i) * 0.07)
			bf.quad(c, {x, fy, w, 1}, bf.rgba(0x5B9DFF26))
		}
		blocks := [3]struct{px, py, bw, bh: f32, top, front, side: bf.Color}{
			{0.12, 0.38, 0.26, 0.42, bf.rgb(0x56C2E6), bf.rgb(0x1D6F9A), bf.rgb(0x124461)},
			{0.37, 0.22, 0.26, 0.58, bf.rgb(0x5B9DFF), bf.rgb(0x2D5DB8), bf.rgb(0x1B3B78)},
			{0.62, 0.46, 0.26, 0.34, bf.rgb(0x4CC38A), bf.rgb(0x237A55), bf.rgb(0x164E37)},
		}
		for b in blocks {
			bx, by, bw, bh := x + w * b.px, y + h * b.py, w * b.bw, h * b.bh
			bf.quad(c, {bx, by, bw, bh * 0.18}, b.top, s * 0.015)
			bf.quad(c, {bx, by + bh * 0.16, bw * 0.62, bh * 0.84}, b.front)
			bf.quad(c, {bx + bw * 0.62, by + bh * 0.16, bw * 0.38, bh * 0.84}, b.side)
		}

	case 4: // Harmonic sine waves
		art_gradient(c, r, bf.rgb(0x0B1E2E), bf.rgb(0x10314A), 14)
		wave_colors := [3]bf.Color{bf.rgba(0x5B9DFFBB), bf.rgba(0x56C2E6CC), bf.rgba(0x4CC38ADD)}
		for wi in 0 ..< 3 {
			fwi := f32(wi)
			steps := 20
			base_y := y + h * (0.34 + fwi * 0.2)
			amp := h * (0.09 - fwi * 0.01)
			sw := w / f32(steps)
			for si in 0 ..< steps {
				t := f32(si) / f32(steps)
				wy := base_y + math.sin(t * math.TAU + fwi * 1.1) * amp
				bf.quad(c, {x + f32(si) * sw, wy, sw + 0.8, y + h - wy}, bf.drawing_color_lerp(wave_colors[wi], bf.rgba(0x0B1E2E00), 0.25))
				bf.quad(c, {x + f32(si) * sw, wy, sw + 0.8, max(2, h * 0.032)}, wave_colors[wi], h * 0.01)
			}
		}

	case 5: // Tonal tile matrix
		bf.quad(c, r, bf.rgb(0x141821))
		palette := [4]bf.Color{bf.rgb(0x5B9DFF), bf.rgb(0x4CC38A), bf.rgb(0xF2B551), bf.rgb(0xF2667A)}
		cols, rows := 5, 4
		pad := s * 0.055
		tw := (w - pad * f32(cols + 1)) / f32(cols)
		th := (h - pad * f32(rows + 1)) / f32(rows)
		for ri in 0 ..< rows {
			for ci in 0 ..< cols {
				idx := (ri * 3 + ci * 2) % len(palette)
				col := palette[idx]
				if (ri + ci) % 3 == 0 do col = bf.drawing_color_lerp(col, bf.rgb(0x21262D), 0.55)
				rad := min(tw, th) * (0.5 if (ri + ci) % 4 == 0 else 0.2)
				bf.quad(c, {x + pad + f32(ci) * (tw + pad), y + pad + f32(ri) * (th + pad), tw, th}, col, rad)
			}
		}

	case 6: // Solar orbit
		art_gradient(c, r, bf.rgb(0x1A1026), bf.rgb(0x2D1B3D), 14)
		cx, cy := x + w * 0.5, y + h * 0.5
		bf.quad(c, {cx - s * 0.42, cy - s * 0.2, s * 0.84, s * 0.4}, bf.Color{}, s * 0.2, bf.rgba(0x56C2E666), max(1, s * 0.015))
		bf.quad(c, {cx - s * 0.3, cy - s * 0.34, s * 0.6, s * 0.68}, bf.Color{}, s * 0.3, bf.rgba(0xF2B55155), max(1, s * 0.015))
		bf.quad(c, {cx - s * 0.2, cy - s * 0.2, s * 0.4, s * 0.4}, bf.rgba(0xF2667A44), s * 0.2)
		bf.quad(c, {cx - s * 0.12, cy - s * 0.12, s * 0.24, s * 0.24}, bf.rgb(0xF2B551), s * 0.12)
		bf.quad(c, {cx + s * 0.31, cy - s * 0.08, s * 0.1, s * 0.1}, bf.rgb(0x56C2E6), s * 0.05)
		bf.quad(c, {cx - s * 0.3, cy + s * 0.14, s * 0.075, s * 0.075}, bf.rgb(0xF2667A), s * 0.0375)

	case 7: // Drafting blueprint mesh
		bf.quad(c, r, bf.rgb(0x0F2B4C))
		grid_n := 8
		for i in 1 ..< grid_n {
			t := f32(i) / f32(grid_n)
			bf.quad(c, {x + w * t, y, 1, h}, bf.rgba(0xFFFFFF1F))
			bf.quad(c, {x, y + h * t, w, 1}, bf.rgba(0xFFFFFF1F))
		}
		m := s * 0.12
		bf.quad(c, {x + m, y + m, w - m * 2, h - m * 2}, bf.Color{}, 0, bf.rgba(0x7EC8FFCC), max(1, s * 0.018))
		cx, cy := x + w * 0.5, y + h * 0.5
		bf.quad(c, {cx - 0.75, y + m, 1.5, h - m * 2}, bf.rgba(0x7EC8FF88))
		bf.quad(c, {x + m, cy - 0.75, w - m * 2, 1.5}, bf.rgba(0x7EC8FF88))
		d := s * 0.42
		bf.quad(c, {cx - d * 0.5, cy - d * 0.5, d, d}, bf.Color{}, d * 0.5, bf.rgb(0xE6F4FF), max(1.5, s * 0.02))
		pts := [4]bf.Drawing_Point{
			{cx, y + h * 0.2},
			{x + w * 0.8, cy},
			{cx, y + h * 0.8},
			{x + w * 0.2, cy},
		}
		bf.drawing_polyline(c, pts[:], bf.rgb(0x56C2E6), max(1, s * 0.02), true)
	}
}

@(private)
as_paint_thumb :: proc(c: bf.Canvas, user: rawptr) {
	index := (cast(^int)user)^
	paint_art(c, {0, 0, c.bounds.w, c.bounds.h}, index)
}

@(private)
as_tile_render :: proc(cell: bf.Element, index: int, user: rawptr) {
	ctx := cast(^Assets_Ctx)user
	if index < 0 || index >= ASSET_COUNT do return
	d, th := ctx.d, ctx.th
	c := th.colors
	meta := ASSETS_META[index]
	active := d.active_asset == index
	idx_ptr := bf.frame_new(cell.ui, int)
	idx_ptr^ = index
	bf.div(cell, {grow = 1, shrink = 1, clip = true, paint = as_paint_thumb, user = idx_ptr})
	foot := bf.div(cell, {
		direction = .Row,
		align     = .Center,
		gap       = 6,
		padding   = bf.xy(8, 6),
		bg        = c.accent_soft if active else c.surface,
	})
	controls.file_icon(foot, th, meta.name, false, false)
	lbls := bf.div(foot, {direction = .Column, gap = 0, grow = 1, shrink = 1, clip = true})
	bf.label(lbls, meta.name, {font_size = 11, bold = active, fg = c.text, clip = true})
	bf.label(lbls, meta.dims, {font_size = 10, mono = true, fg = c.muted, clip = true})
}

@(private)
as_paint_checker :: proc(c: bf.Canvas, user: rawptr) {
	th := (cast(^Assets_Ctx)user).th
	w, h := c.bounds.w, c.bounds.h
	if w <= 2 || h <= 2 do return
	cell := f32(20)
	alt := bf.drawing_color_lerp(th.colors.inset, th.colors.raised, 0.55)
	rows := int(math.ceil((h - 2) / cell))
	cols := int(math.ceil((w - 2) / cell))
	for ri in 0 ..< rows {
		for ci in 0 ..< cols {
			if (ri + ci) % 2 == 0 do continue
			x0, y0 := 1 + f32(ci) * cell, 1 + f32(ri) * cell
			bf.quad(c, {x0, y0, min(cell, w - 1 - x0), min(cell, h - 1 - y0)}, alt)
		}
	}
}

@(private)
as_paint_viewer :: proc(c: bf.Canvas, user: rawptr) {
	ctx := cast(^Assets_Ctx)user
	d, th := ctx.d, ctx.th
	w, h := c.bounds.w, c.bounds.h
	side := min(w, h) - 28 * d.viewer.zoom
	if side <= 1 do return
	rx, ry := (w - side) * 0.5, (h - side) * 0.5
	bf.quad(c, {rx - 2, ry - 2, side + 4, side + 4}, bf.rgba(0x00000044), 6)
	paint_art(c, {rx, ry, side, side}, d.active_asset)
	bf.quad(c, {rx, ry, side, side}, bf.Color{}, 0, th.colors.outline, 1)
}

@(private)
as_header :: proc(card: bf.Element, th: ui.Theme, title, badge_text: string, tone := ui.Tone.Neutral) -> bf.Element {
	row := bf.div(card, {direction = .Row, align = .Center, gap = 8})
	bf.label(row, title, {font_size = th.font.title, bold = true, fg = th.colors.text})
	if badge_text != "" do ui.badge(row, th, badge_text, tone)
	ui.spacer(row)
	return row
}

@(private)
as_fstr :: proc(ui_ctx: ^bf.UI, format: string, args: ..any) -> string {
	buf: [64]u8
	return bf.frame_string(ui_ctx, fmt.bprintf(buf[:], format, ..args))
}

assets_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Assets) {
	c := th.colors
	if !(d.viewer.zoom > 0) do d.viewer.zoom = 1
	root := bf.div(parent, {
		direction = .Column,
		align     = .Stretch,
		width     = 1150,
		height    = 740,
		gap       = 16,
	})

	actx := bf.frame_new(parent.ui, Assets_Ctx)
	actx^ = {d, th}

	// Top row: real asset_grid + image_viewer with procedural art
	top := bf.div(root, {direction = .Row, align = .Stretch, height = 468, gap = 16})

	grid_card := section(top, th, "", {grow = 1, shrink = 1, gap = 10})
	sel_count := as_selected_count(d)
	grid_head := as_header(grid_card, th, "Asset Grid", as_fstr(parent.ui, "%d selected", sel_count), .Accent if sel_count > 0 else .Neutral)
	ui.outlined_button(grid_head, th, ID_AS_GRID_ALL, "All", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = as_select_all, user = d})
	ui.flat_button(grid_head, th, ID_AS_GRID_CLEAR, "Clear", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = as_select_clear, user = d})

	ui.asset_grid(grid_card, th, ID_AS_GRID, {
		count     = ASSET_COUNT,
		selected  = d.selected[:],
		columns   = 4,
		tile      = 170,
		gap       = 10,
		height    = 360,
		user      = actx,
		render    = as_tile_render,
		on_select = as_tile_select,
	})

	cur := ASSETS_META[clamp(d.active_asset, 0, ASSET_COUNT - 1)]
	bf.label(grid_card, as_fstr(parent.ui, "Active: %s · %s · %s · %s (click tile to toggle & preview)", cur.name, cur.kind, cur.dims, cur.size), {
		font_size = th.font.caption,
		fg        = c.muted,
		clip      = true,
	})

	// Image Viewer (procedural canvas, wheel zoom & drag pan)
	viewer_card := section(top, th, "", {width = 524, shrink = 0, gap = 10})
	viewer_head := as_header(viewer_card, th, "Image Viewer", as_fstr(parent.ui, "%.0f%%", d.viewer.zoom * 100), .Info)
	ui.outlined_button(viewer_head, th, ID_AS_ZOOM_OUT, "-", {width = 28, height = 24, padding = bf.all(0), font_size = th.font.caption, on_click = as_zoom_out, user = d})
	ui.outlined_button(viewer_head, th, ID_AS_ZOOM_IN, "+", {width = 28, height = 24, padding = bf.all(0), font_size = th.font.caption, on_click = as_zoom_in, user = d})
	ui.tonal_button(viewer_head, th, ID_AS_ZOOM_FIT, "Fit", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = as_zoom_fit, user = d})

	ui.image_viewer(viewer_card, th, ID_AS_VIEWER, {
		width  = VIEWER_W,
		height = VIEWER_H,
		state  = &d.viewer,
		user   = actx,
		paint  = as_paint_viewer,
		style  = {
			radius       = th.radii.medium,
			border       = c.outline,
			border_width = 1,
			paint        = as_paint_checker,
			user         = actx,
		},
	})

	bf.label(viewer_card, as_fstr(parent.ui, "%s · Pan (%.0f, %.0f) · Scroll to zoom, drag to pan, Home to fit", cur.name, d.viewer.pan_x, d.viewer.pan_y), {
		font_size = th.font.caption,
		fg        = c.muted,
		clip      = true,
	})

	// Bottom row: real reorderable_list + File Icons palette
	bottom := bf.div(root, {direction = .Row, align = .Stretch, height = 256, gap = 16})

	list_card := section(bottom, th, "", {grow = 1, shrink = 1, gap = 10})
	list_badge := as_fstr(parent.ui, "%d moves", d.moves) if d.moves > 0 else "Drag to reorder"
	list_head := as_header(list_card, th, "Layer Stack", list_badge, .Success if d.moves > 0 else .Neutral)
	ui.flat_button(list_head, th, ID_AS_REORDER_RST, "Reset", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = as_reorder_reset, user = d})

	list_wrap := bf.div(list_card, {
		align        = .Stretch,
		grow         = 1,
		shrink       = 1,
		clip         = true,
		radius       = th.radii.medium,
		border       = c.divider,
		border_width = 1,
	})
	ui.reorderable_list(list_wrap, th, ID_AS_REORDER, {
		count      = LAYER_COUNT,
		height     = 176,
		row_height = 36,
		user       = actx,
		render     = as_reorder_row,
		move       = as_reorder_move,
	})

	icons_card := section(bottom, th, "", {width = 494, shrink = 0, gap = 10})
	_ = as_header(icons_card, th, "File Icons", as_fstr(parent.ui, "%d kinds", len(AS_ICON_SAMPLES)), .Accent)
	icon_grid := bf.div(icons_card, {direction = .Column, align = .Stretch, grow = 1, shrink = 1, gap = 8})
	icols := 3
	irows := (len(AS_ICON_SAMPLES) + icols - 1) / icols
	for ri in 0 ..< irows {
		line := bf.div(icon_grid, {direction = .Row, align = .Stretch, grow = 1, shrink = 1, gap = 8})
		for ci in 0 ..< icols {
			i := ri * icols + ci
			if i >= len(AS_ICON_SAMPLES) do break
			item := AS_ICON_SAMPLES[i]
			cell := bf.div(line, {
				direction    = .Row,
				align        = .Center,
				gap          = 8,
				grow         = 1,
				shrink       = 1,
				padding      = bf.xy(10, 8),
				radius       = th.radii.small,
				bg           = c.inset,
				border       = c.divider,
				border_width = 1,
				clip         = true,
			})
			controls.file_icon(cell, th, item.name, item.folder, item.expanded)
			lbls := bf.div(cell, {direction = .Column, gap = 1, grow = 1, shrink = 1, clip = true})
			bf.label(lbls, item.name, {font_size = th.font.caption, bold = true, fg = c.text, clip = true})
			bf.label(lbls, item.category, {font_size = 11, fg = c.muted, clip = true})
		}
	}
}
