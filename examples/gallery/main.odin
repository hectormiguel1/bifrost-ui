// Interactive SDL desktop gallery for bifrost-ui components.
package gallery

import bf "bifrost:."
import sdl "bifrost:desktop/sdl"
import ui "../.."
import "core:fmt"
import "core:os"

WINDOW_W :: 1440
WINDOW_H :: 900
@(private = "file")
SIDEBAR_W :: f32(212)

@(private = "file")
ID_CONTENT_SCROLL :: u64(1)
@(private = "file")
ID_SIDEBAR_SCROLL :: u64(2)
ID_THEME_TOGGLE   :: u64(3)
ID_NAV_BASE :: u64(10)

PAGES := [?]string{
	"Trees",
	"Files",
	"Controls",
	"Forms",
	"Overlays",
	"Navigation",
	"Tables",
	"Editors",
	"Workspace",
	"Charts",
	"Motion",
	"Assets",
}

@(private = "file")
PAGE_SUBTITLES := [?]string{
	"Select an entry to inspect its metadata. Toggle folders in either view.",
	"Double-click a folder to open it. Press Ctrl+F to search.",
	"Drag a slider or use arrow keys to step. Pick a swatch to change the color.",
	"Fix the email field to enable Save. Pick a due date on the calendar.",
	"Right-click the box for asset actions. Press Escape to close a dialog or sheet.",
	"Step through Guided setup. Push a scene onto the history bar.",
	"Click a header to sort. Type in the keyed filter to narrow jobs.",
	"Press Ctrl+Z to undo code edits. Toggle severity chips to filter logs.",
	"Drag tabs between dock panes. Edit an inspector field to enable Apply.",
	"Switch plot kinds or toggle the grid. Drag nodes and Ctrl-click to link them.",
	"Press play to advance the playhead. Drag curve keys to reshape them.",
	"Click a tile to preview it. Scroll to zoom or drag to pan.",
}

#assert(len(PAGES) == 12)
#assert(len(PAGE_SUBTITLES) == len(PAGES))

@(private = "file")
Nav_Group :: struct {
	label: string,
	first: int,
	count: int,
}

@(private = "file")
NAV_GROUPS := [?]Nav_Group{
	{"EXPLORE", 0, 2},
	{"COMPONENTS", 2, 4},
	{"DATA & CODE", 6, 3},
	{"VISUALS", 9, 3},
}

Gallery :: struct {
	page:       int,
	light:      bool,
	scroll:     bf.Scroll,
	trees:      Trees,
	files:      Files,
	controls:   Controls,
	forms:      Forms,
	overlays:   Overlays,
	navigation: Navigation,
	tables:     Tables,
	editors:    Editors,
	workspace:  Workspace,
	charts:     Charts,
	motion:     Motion,
	assets:     Assets,
}

@(private = "file")
Nav_Target :: struct {
	g:    ^Gallery,
	page: int,
}

gallery_init :: proc(g: ^Gallery) {
	g^ = {}
	trees_init(&g.trees)
	files_init(&g.files)
	controls_init(&g.controls)
	forms_init(&g.forms)
	overlays_init(&g.overlays)
	navigation_init(&g.navigation)
	tables_init(&g.tables)
	editors_init(&g.editors)
	workspace_init(&g.workspace)
	charts_init(&g.charts)
	motion_init(&g.motion)
	assets_init(&g.assets)
}

gallery_destroy :: proc(g: ^Gallery) {
	trees_destroy(&g.trees)
	files_destroy(&g.files)
	controls_destroy(&g.controls)
	forms_destroy(&g.forms)
	overlays_destroy(&g.overlays)
	navigation_destroy(&g.navigation)
	tables_destroy(&g.tables)
	editors_destroy(&g.editors)
	workspace_destroy(&g.workspace)
	charts_destroy(&g.charts)
	motion_destroy(&g.motion)
	assets_destroy(&g.assets)
	g^ = {}
}

// Raised card container with a subtitle-weight heading and column stretch layout.
section :: proc(parent: bf.Element, th: ui.Theme, title: string, style := bf.Style{}) -> bf.Element {
	box := ui.card(parent, th, ui.style_merge({
		direction = .Column,
		align     = .Stretch,
		padding   = bf.all(16),
		gap       = 12,
	}, style))
	if title != "" {
		bf.label(box, title, {
			font_size = th.font.title,
			bold      = true,
			fg        = th.colors.text,
		})
	}
	return box
}

@(private = "file")
nav_click :: proc(user: rawptr, _: u64) {
	t := cast(^Nav_Target)user
	if t.g.page == t.page do return
	t.g.page = t.page
	t.g.scroll.y = 0
}

@(private = "file")
nav_key :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	if ev.kind != .Key_Down || (ev.key != .Enter && ev.key != .Space) do return false
	nav_click(user, id)
	return true
}

@(private = "file")
paint_brand :: proc(c: bf.Canvas, _: rawptr) {
	w, h := c.bounds.w, c.bounds.h
	colors := [4]bf.Color{
		bf.rgb(0x5B9DFF),
		bf.rgb(0x56C2E6),
		bf.rgb(0x4CC38A),
		bf.rgb(0xF2B551),
	}
	bar_h := f32(3)
	gap := f32(2)
	total := f32(len(colors)) * bar_h + f32(len(colors) - 1) * gap
	y0 := (h - total) * 0.5
	for col, i in colors {
		inset := f32(len(colors) - 1 - i) * 1.5
		bf.quad(c, {5 + inset, y0 + f32(i) * (bar_h + gap), w - 10 - inset * 2, bar_h}, col, bar_h * 0.5)
	}
}

@(private = "file")
sidebar_view :: proc(parent: bf.Element, th: ui.Theme, g: ^Gallery, page: int) {
	c := th.colors
	sidebar := bf.div(parent, {
		direction = .Column,
		align     = .Stretch,
		width     = SIDEBAR_W,
		bg        = c.surface,
		clip      = true,
	})

	brand := bf.div(sidebar, {
		direction = .Row,
		align     = .Center,
		gap       = 10,
		padding   = {left = 16, right = 16, top = 16, bottom = 14},
	})
	bf.div(brand, {
		width        = 28,
		height       = 28,
		min_width    = 28,
		radius       = th.radii.medium,
		bg           = c.raised if g.light else c.inset,
		border       = c.divider,
		border_width = 1,
		paint        = paint_brand,
	})
	brand_text := bf.div(brand, {
		direction = .Column,
		gap       = 1,
		grow      = 1,
		shrink    = 1,
		clip      = true,
	})
	bf.label(brand_text, "Bifröst UI", {font_size = 15, bold = true, fg = c.text})
	bf.label(brand_text, "Component gallery", {font_size = th.font.caption - 1, fg = c.muted})

	ui.divider(sidebar, th)

	nav := ui.scroll_view(sidebar, th, ID_SIDEBAR_SCROLL, {
		direction = .Column,
		align     = .Stretch,
		gap       = 2,
		padding   = {left = 10, right = 10, top = 10, bottom = 12},
	})
	for grp, gi in NAV_GROUPS {
		bf.label(nav, grp.label, {
			font_size = 11,
			bold      = true,
			fg        = c.muted,
			padding   = {left = 10, right = 8, top = 10 if gi > 0 else 2, bottom = 4},
		})
		for i in grp.first ..< grp.first + grp.count {
			active := i == page
			target := bf.frame_new(nav.ui, Nav_Target)
			target^ = {g, i}
			item := bf.div(nav, {
				id        = ID_NAV_BASE + u64(i),
				direction = .Row,
				align     = .Center,
				gap       = 8,
				height    = 30,
				padding   = {left = 6, right = 10},
				radius    = th.radii.medium,
				bg        = c.accent_soft if active else bf.Color{},
				hover     = c.accent_soft if active else c.hover,
				pressed   = c.pressed,
				focus     = c.accent,
				focusable = true,
				on_click  = nav_click,
				on_event  = nav_key,
				user      = target,
			})
			bf.div(item, {
				width  = 3,
				height = 16,
				radius = 1.5,
				bg     = c.accent if active else bf.Color{},
			})
			bf.label(item, PAGES[i], {
				grow      = 1,
				shrink    = 1,
				clip      = true,
				font_size = th.font.body,
				bold      = active,
				fg        = c.accent if active else c.text,
			})
		}
	}

	ui.divider(sidebar, th)

	foot := bf.div(sidebar, {
		direction = .Row,
		align     = .Center,
		justify   = .Space_Between,
		gap       = 8,
		padding   = bf.xy(14, 12),
	})
	ui.toggle_switch(foot, th, ID_THEME_TOGGLE, "Light theme", &g.light)
	bf.label(foot, "F11", {font_size = 11, fg = c.muted})
}

gallery_view :: proc(root: bf.Element, user: rawptr) {
	g := cast(^Gallery)user
	th := ui.light_theme() if g.light else ui.dark_theme()
	c := th.colors
	page := clamp(g.page, 0, len(PAGES) - 1)
	g.page = page

	shell := ui.layers(root, {
		direction = .Row,
		align     = .Stretch,
		bg        = c.canvas,
		fg        = c.text,
		font_size = th.font.body,
	})
	sidebar_view(shell, th, g, page)
	ui.divider(shell, th, vertical = true)

	main := bf.div(shell, {
		direction = .Column,
		align     = .Stretch,
		grow      = 1,
		shrink    = 1,
		clip      = true,
		bg        = c.canvas,
	})
	header := bf.div(main, {
		direction = .Row,
		align     = .Center,
		gap       = 12,
		padding   = {left = 24, right = 24, top = 16, bottom = 14},
		bg        = c.surface,
	})
	titles := bf.div(header, {
		direction = .Column,
		gap       = 2,
		grow      = 1,
		shrink    = 1,
		clip      = true,
	})
	bf.label(titles, PAGES[page], {
		font_size = th.font.heading,
		bold      = true,
		fg        = c.text,
		clip      = true,
	})
	bf.label(titles, PAGE_SUBTITLES[page], {
		font_size = th.font.caption,
		fg        = c.muted,
		clip      = true,
	})
	ui.divider(main, th)

	content := ui.scroll_view(main, th, ID_CONTENT_SCROLL, {
		direction = .Column,
		align     = .Stretch,
		gap       = 16,
		padding   = {left = 24, right = 24, top = 20, bottom = 20},
	}, &g.scroll)

	switch page {
	case 0:  trees_page(content, th, &g.trees)
	case 1:  files_page(content, th, &g.files)
	case 2:  controls_page(content, th, &g.controls)
	case 3:  forms_page(content, th, &g.forms)
	case 4:  overlays_page(content, th, &g.overlays)
	case 5:  navigation_page(content, th, &g.navigation)
	case 6:  tables_page(content, th, &g.tables)
	case 7:  editors_page(content, th, &g.editors)
	case 8:  workspace_page(content, th, &g.workspace)
	case 9:  charts_page(content, th, &g.charts)
	case 10: motion_page(content, th, &g.motion)
	case 11: assets_page(content, th, &g.assets)
	}
}

main :: proc() {
	if len(os.args) >= 2 && os.args[1] == "--capture" {
		if len(os.args) != 3 || os.args[2] == "" {
			fmt.eprintln("usage: gallery [--capture <output-dir>]")
			os.exit(2)
		}
		if !capture_all(os.args[2]) do os.exit(1)
		return
	}
	if len(os.args) != 1 {
		fmt.eprintln("usage: gallery [--capture <output-dir>]")
		os.exit(2)
	}
	g: Gallery
	gallery_init(&g)
	defer gallery_destroy(&g)
	result := sdl.run({
		title               = "Bifröst UI Gallery",
		width               = WINDOW_W,
		height              = WINDOW_H,
		fullscreen_shortcut = true,
		root                = {align = .Stretch},
	}, gallery_view, &g)
	if result != .SUCCESS {
		fmt.eprintln("Could not run Bifröst UI Gallery:", result)
		os.exit(1)
	}
}
