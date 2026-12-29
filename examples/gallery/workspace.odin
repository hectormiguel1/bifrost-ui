package gallery

import bf "bifrost:."
import "bifrost:edit"
import controls "../../controls"
import ui "../.."
import "core:fmt"
import "core:strings"

@(private) ID_WS_TABS          :: u64(90000)
@(private) ID_WS_TAB_PIN       :: u64(90010)
@(private) ID_WS_TAB_DIRTY     :: u64(90011)
@(private) ID_WS_TAB_RESET     :: u64(90012)

@(private) ID_WS_DOCK          :: u64(90100)
@(private) ID_WS_DOCK_ADD      :: u64(90110)
@(private) ID_WS_DOCK_DIRTY    :: u64(90111)
@(private) ID_WS_DOCK_RESET    :: u64(90112)

@(private) ID_WS_WORKBENCH     :: u64(90200)
@(private) ID_WS_WB_MODE       :: u64(90210)

@(private) ID_WS_INSPECTOR     :: u64(90300)
@(private) ID_WS_INSP_BUSY     :: u64(90310)
@(private) ID_WS_INSP_APPLY    :: u64(90311)
@(private) ID_WS_INSP_DISCARD  :: u64(90312)
@(private) ID_WS_INSP_ROW_BASE :: u64(90320)

@(private) INSPECTOR_FIELDS :: 4

@(private)
INSPECTOR_LABELS := [INSPECTOR_FIELDS]string{"Name", "Author", "Category", "Output"}

@(private)
INSPECTOR_DEFAULTS := [INSPECTOR_FIELDS]string{
	"bifrost-gallery",
	"Studio Team",
	"Desktop UI",
	"build/gallery",
}

@(private)
INITIAL_BAR_DOCS := [?]ui.Dock_Document{
	{key = "overview", title = "Overview.md", pane = 0, pinned = true},
	{key = "theme", title = "theme.odin", pane = 0, dirty = true},
	{key = "layout", title = "layout.odin", pane = 0},
	{key = "notes", title = "notes.txt", pane = 0},
}

@(private)
INITIAL_DOCK_DOCS := [?]ui.Dock_Document{
	{key = "main", title = "main.odin", pane = 0, pinned = true},
	{key = "scene", title = "scene.json", pane = 0, dirty = true},
	{key = "shader", title = "grid.frag", pane = 0},
	{key = "readme", title = "README.md", pane = 1, pinned = true},
	{key = "preview", title = "preview.png", pane = 1},
}

Workspace :: struct {
	bar_docs:       [dynamic]ui.Dock_Document,
	bar_active:     string,
	bar_status_buf: [96]u8,
	bar_status_len: int,

	dock_docs:       [dynamic]ui.Dock_Document,
	dock_active:     [2]string,
	dock_ratio:      f64,
	dock_next:       int,
	dock_status_buf: [96]u8,
	dock_status_len: int,

	wb_mode:   int, // 0 = wide, 1 = narrow
	wb_tab:    int,
	wb_scroll: [2]bf.Scroll,

	fields:         [INSPECTOR_FIELDS]edit.Edit,
	saved:          [INSPECTOR_FIELDS]string,
	inspector_busy: bool,
	inspector_msg:  string,
}

workspace_init :: proc(d: ^Workspace) {
	d^ = {}
	d.dock_ratio = 0.52
	d.dock_next = 1
	ws_reset_bar(d)
	ws_reset_dock(d)
	ws_set_status(&d.bar_status_buf, &d.bar_status_len, "Click, arrows, pin, or close tabs.")
	ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Drag the divider or drag tabs between panes.")
	for i in 0 ..< INSPECTOR_FIELDS {
		d.saved[i] = strings.clone(INSPECTOR_DEFAULTS[i])
		d.fields[i], _ = edit.init(INSPECTOR_DEFAULTS[i])
	}
	d.inspector_msg = "Edit any field to enable Apply and Discard."
}

workspace_destroy :: proc(d: ^Workspace) {
	delete(d.bar_docs)
	delete(d.dock_docs)
	for i in 0 ..< INSPECTOR_FIELDS {
		edit.destroy(&d.fields[i])
		delete(d.saved[i])
	}
	d^ = {}
}

@(private)
ws_set_status :: proc(buf: ^[96]u8, length: ^int, format: string, args: ..any) {
	s := fmt.bprintf(buf[:], format, ..args)
	length^ = len(s)
}

@(private)
ws_reset_bar :: proc(d: ^Workspace) {
	clear(&d.bar_docs)
	for doc in INITIAL_BAR_DOCS {
		append(&d.bar_docs, doc)
	}
	d.bar_active = "overview"
	ws_set_status(&d.bar_status_buf, &d.bar_status_len, "Restored 4 tabs.")
}

@(private)
ws_reset_dock :: proc(d: ^Workspace) {
	clear(&d.dock_docs)
	for doc in INITIAL_DOCK_DOCS {
		append(&d.dock_docs, doc)
	}
	d.dock_active = {"main", "readme"}
	d.dock_ratio = 0.52
	ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Restored 5 docked documents.")
}

@(private)
ws_first_in_pane :: proc(docs: []ui.Dock_Document, pane: int) -> string {
	for doc in docs {
		if doc.pane == pane do return doc.key
	}
	return ""
}

@(private)
ws_bar_change :: proc(user: rawptr, change: ui.Dock_Change, key: string) {
	d := cast(^Workspace)user
	switch change {
	case .Pin:
		ws_set_status(&d.bar_status_buf, &d.bar_status_len, "Toggled pin on %s", key)
	case .Close:
		for doc, i in d.bar_docs {
			if doc.key == key {
				ordered_remove(&d.bar_docs, i)
				break
			}
		}
		if d.bar_active == key do d.bar_active = ws_first_in_pane(d.bar_docs[:], 0)
		ws_set_status(&d.bar_status_buf, &d.bar_status_len, "Closed %s", key)
	}
}

@(private)
ws_dock_change :: proc(user: rawptr, change: ui.Dock_Change, key: string) {
	d := cast(^Workspace)user
	switch change {
	case .Pin:
		ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Toggled pin on %s", key)
	case .Close:
		pane := -1
		for doc, i in d.dock_docs {
			if doc.key == key {
				pane = doc.pane
				ordered_remove(&d.dock_docs, i)
				break
			}
		}
		if pane >= 0 && d.dock_active[pane] == key {
			d.dock_active[pane] = ws_first_in_pane(d.dock_docs[:], pane)
		}
		ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Closed %s", key)
	}
}

@(private)
ws_bar_pin :: proc(user: rawptr, _: u64) {
	d := cast(^Workspace)user
	for &doc, idx in d.bar_docs {
		if doc.key == d.bar_active {
			doc.pinned = !doc.pinned
			moving := doc
			ordered_remove(&d.bar_docs, idx)
			// Keep pinned tabs grouped ahead of unpinned tabs.
			to := 0
			for item in d.bar_docs {
				if item.pinned do to += 1
			}
			inject_at(&d.bar_docs, to if moving.pinned else len(d.bar_docs), moving)
			ws_set_status(&d.bar_status_buf, &d.bar_status_len, "Pinned active tab." if moving.pinned else "Unpinned active tab.")
			return
		}
	}
}

@(private)
ws_bar_dirty :: proc(user: rawptr, _: u64) {
	d := cast(^Workspace)user
	for &doc in d.bar_docs {
		if doc.key == d.bar_active {
			doc.dirty = !doc.dirty
			ws_set_status(&d.bar_status_buf, &d.bar_status_len, "Marked active tab dirty." if doc.dirty else "Cleared dirty indicator.")
			return
		}
	}
}

@(private)
ws_bar_reset_click :: proc(user: rawptr, _: u64) {
	ws_reset_bar(cast(^Workspace)user)
}

@(private)
EXTRA_DOCK_DOCS := [?]struct{key, title: string}{
	{"extra_1", "atlas.odin"},
	{"extra_2", "camera.odin"},
	{"extra_3", "config.toml"},
	{"extra_4", "notes.md"},
	{"extra_5", "palette.json"},
	{"extra_6", "bloom.frag"},
	{"extra_7", "export.sh"},
	{"extra_8", "icon.png"},
}

@(private)
ws_dock_add :: proc(user: rawptr, _: u64) {
	d := cast(^Workspace)user
	if len(d.dock_docs) >= 10 {
		ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Dock already has 10 open documents.")
		return
	}
	pane := d.dock_next % 2
	pick := EXTRA_DOCK_DOCS[(d.dock_next - 1) % len(EXTRA_DOCK_DOCS)]
	d.dock_next += 1
	for doc in d.dock_docs {
		if doc.key == pick.key {
			d.dock_active[doc.pane] = doc.key
			ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Focused %s", doc.title)
			return
		}
	}
	append(&d.dock_docs, ui.Dock_Document{key = pick.key, title = pick.title, pane = pane, dirty = pane == 0})
	d.dock_active[pane] = pick.key
	ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Opened %s", pick.title)
}

@(private)
ws_dock_dirty :: proc(user: rawptr, _: u64) {
	d := cast(^Workspace)user
	for &doc in d.dock_docs {
		if doc.key == d.dock_active[0] {
			doc.dirty = !doc.dirty
			ws_set_status(&d.dock_status_buf, &d.dock_status_len, "Toggled dirty on %s", doc.title)
			return
		}
	}
}

@(private)
ws_dock_reset_click :: proc(user: rawptr, _: u64) {
	ws_reset_dock(cast(^Workspace)user)
}

@(private)
ws_inspector_dirty :: proc(d: ^Workspace) -> bool {
	for i in 0 ..< INSPECTOR_FIELDS {
		if edit.value(&d.fields[i]) != d.saved[i] do return true
	}
	return false
}

@(private)
ws_inspector_apply :: proc(user: rawptr, _: u64) {
	d := cast(^Workspace)user
	for i in 0 ..< INSPECTOR_FIELDS {
		delete(d.saved[i])
		d.saved[i] = strings.clone(edit.value(&d.fields[i]))
	}
	d.inspector_msg = "Applied draft values to saved state."
}

@(private)
ws_inspector_discard :: proc(user: rawptr, _: u64) {
	d := cast(^Workspace)user
	for i in 0 ..< INSPECTOR_FIELDS {
		edit.select_all(&d.fields[i])
		edit.insert(&d.fields[i], d.saved[i])
	}
	d.inspector_msg = "Discarded unsaved edits."
}

@(private)
Dock_Body_Ctx :: struct {
	d:  ^Workspace,
	th: ui.Theme,
}

@(private)
ws_doc_lines :: proc(key: string) -> [4]string {
	switch key {
	case "main":
		return {
			"package app",
			"main :: proc() {",
			"    run_gallery(1440, 900)",
			"}",
		}
	case "scene":
		return {
			`{`,
			`  "camera": "orbit",`,
			`  "exposure": 1.15,`,
			`  "samples": 4`,
		}
	case "shader":
		return {
			"vec2 uv = v_uv * 16.0;",
			"vec2 grid = abs(fract(uv - 0.5) - 0.5);",
			"float line = min(grid.x, grid.y);",
			"out_color = mix(bg, fg, smoothstep(0.0, 0.08, line));",
		}
	case "readme":
		return {
			"# Workspace Dock",
			"Two-pane dock with pinned tabs, dirty dots,",
			"keyboard reordering, and cross-pane tab drag.",
			"Resize using the split handle between panes.",
		}
	case "preview":
		return {
			"Format: RGBA8 sRGB (1280 x 720)",
			"Color space: Display-P3 mapped",
			"Profile: offscreen headless capture",
			"Status: ready for export",
		}
	case:
		return {
			"// Dynamic docked document",
			"// Drag this tab to the opposite pane",
			"// or press Ctrl+W / Delete to close.",
			"// Pin keeps tabs anchored on the left.",
		}
	}
}

@(private)
ws_dock_body :: proc(parent: bf.Element, pane: int, user: rawptr) {
	ctx := cast(^Dock_Body_Ctx)user
	d, th := ctx.d, ctx.th
	c := th.colors
	key := d.dock_active[pane]
	found := false
	doc: ui.Dock_Document
	for item in d.dock_docs {
		if item.pane == pane && item.key == key {
			doc = item
			found = true
			break
		}
	}
	if !found {
		ui.empty_state(parent, th, "Pane is empty", "Drag a tab here or restore defaults.", {grow = 1, justify = .Center})
		return
	}
	body := bf.div(parent, {
		direction = .Column,
		align     = .Stretch,
		grow      = 1,
		shrink    = 1,
		padding   = bf.all(12),
		gap       = 8,
		bg        = c.inset,
		clip      = true,
	})
	head := bf.div(body, {direction = .Row, align = .Center, gap = 8})
	controls.file_icon(head, th, doc.title, false, false)
	bf.label(head, doc.title, {font_size = th.font.body, bold = true, fg = c.text, grow = 1, shrink = 1, clip = true})
	if doc.pinned do ui.pill(head, th, "Pinned", .Accent)
	if doc.dirty do ui.pill(head, th, "Modified", .Warning)
	ui.pill(head, th, "Left" if pane == 0 else "Right", .Neutral)

	ui.divider(body, th)
	lines := ws_doc_lines(doc.key)
	for line, i in lines {
		row := bf.div(body, {direction = .Row, align = .Center, gap = 10})
		bf.label(row, ws_fstr(parent.ui, "%d", i + 1), {width = 18, mono = true, font_size = th.font.caption, fg = c.muted, text_align = .End})
		bf.label(row, line, {mono = true, font_size = th.font.caption, fg = c.text, grow = 1, shrink = 1, clip = true})
	}
}

@(private)
ws_header :: proc(card: bf.Element, th: ui.Theme, title, badge_text: string, tone := ui.Tone.Neutral) -> bf.Element {
	row := bf.div(card, {direction = .Row, align = .Center, gap = 8})
	bf.label(row, title, {font_size = th.font.title, bold = true, fg = th.colors.text})
	if badge_text != "" do ui.badge(row, th, badge_text, tone)
	ui.spacer(row)
	return row
}

@(private)
ws_workbench_item :: proc(parent: bf.Element, th: ui.Theme, title, detail: string, tone: ui.Tone) {
	c := th.colors
	card := bf.div(parent, {
		direction    = .Row,
		align        = .Center,
		gap          = 10,
		padding      = bf.xy(10, 8),
		radius       = th.radii.small,
		bg           = c.raised,
		border       = c.divider,
		border_width = 1,
	})
	bf.div(card, {width = 4, height = 24, radius = 2, bg = ui.tone_color(th, tone)})
	txt := bf.div(card, {direction = .Column, gap = 1, grow = 1, shrink = 1, clip = true})
	bf.label(txt, title, {font_size = th.font.caption, bold = true, fg = c.text, clip = true})
	bf.label(txt, detail, {font_size = 11, fg = c.muted, clip = true})
}

@(private)
ws_fstr :: proc(ui_ctx: ^bf.UI, format: string, args: ..any) -> string {
	buf: [64]u8
	return bf.frame_string(ui_ctx, fmt.bprintf(buf[:], format, ..args))
}

workspace_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Workspace) {
	c := th.colors
	root := bf.div(parent, {
		direction = .Column,
		align     = .Stretch,
		width     = 1150,
		height    = 740,
		gap       = 16,
	})

	// Section 1: standalone document_tabs
	tabs_card := section(root, th, "", {height = 104, gap = 10})
	tabs_head := ws_header(tabs_card, th, "Document Tabs", ws_fstr(parent.ui, "%d open", len(d.bar_docs)), .Accent)
	bf.label(tabs_head, string(d.bar_status_buf[:d.bar_status_len]), {font_size = th.font.caption, fg = c.muted, shrink = 1, clip = true})
	ui.outlined_button(tabs_head, th, ID_WS_TAB_PIN, "Pin", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = ws_bar_pin, user = d})
	ui.outlined_button(tabs_head, th, ID_WS_TAB_DIRTY, "Dirty", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = ws_bar_dirty, user = d})
	ui.flat_button(tabs_head, th, ID_WS_TAB_RESET, "Reset", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = ws_bar_reset_click, user = d})

	bar_wrap := bf.div(tabs_card, {
		align        = .Stretch,
		bg           = c.surface,
		border       = c.divider,
		border_width = 1,
		radius       = th.radii.small,
		padding      = bf.xy(4, 2),
		clip         = true,
	})
	ui.document_tabs(bar_wrap, th, ID_WS_TABS, d.bar_docs[:], 0, &d.bar_active, {
		on_change = ws_bar_change,
		user      = d,
	})

	// Section 2: two-pane dock_area
	dock_card := section(root, th, "", {height = 286, gap = 10})
	dock_head := ws_header(dock_card, th, "Two-Pane Dock", ws_fstr(parent.ui, "%.0f%% / %.0f%%", d.dock_ratio * 100, (1 - d.dock_ratio) * 100), .Info)
	bf.label(dock_head, string(d.dock_status_buf[:d.dock_status_len]), {font_size = th.font.caption, fg = c.muted, shrink = 1, clip = true})
	ui.outlined_button(dock_head, th, ID_WS_DOCK_ADD, "+ Tab", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = ws_dock_add, user = d})
	ui.outlined_button(dock_head, th, ID_WS_DOCK_DIRTY, "Toggle Dirty", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = ws_dock_dirty, user = d})
	ui.flat_button(dock_head, th, ID_WS_DOCK_RESET, "Reset", {height = 24, padding = bf.xy(10, 0), font_size = th.font.caption, on_click = ws_dock_reset_click, user = d})

	dock_ctx := bf.frame_new(parent.ui, Dock_Body_Ctx)
	dock_ctx^ = {d, th}
	ui.dock_area(dock_card, th, ID_WS_DOCK, d.dock_docs[:], &d.dock_active, ws_dock_body, dock_ctx, {
		ratio     = &d.dock_ratio,
		min       = 0.25,
		max       = 0.75,
		on_change = ws_dock_change,
		user      = d,
		style     = {border = c.outline, border_width = 1, radius = th.radii.medium},
	})

	// Section 3: balanced row with workbench_view + inspector_view
	bottom := bf.div(root, {direction = .Row, align = .Stretch, height = 318, gap = 16})

	wb_card := section(bottom, th, "", {width = 620, shrink = 0, gap = 10})
	wb_head := ws_header(wb_card, th, "Workbench", "Wide" if d.wb_mode == 0 else "Narrow", .Success if d.wb_mode == 0 else .Warning)
	wb_modes := [2]string{"Wide", "Narrow"}
	ui.segmented_button(wb_head, th, ID_WS_WB_MODE, wb_modes[:], &d.wb_mode, {width = 136, height = 26})

	wb_frame := bf.div(wb_card, {
		align        = .Stretch,
		grow         = 1,
		shrink       = 1,
		bg           = c.inset,
		border       = c.divider,
		border_width = 1,
		radius       = th.radii.medium,
		clip         = true,
	})
	wb := ui.workbench_view(wb_frame, th, ID_WS_WORKBENCH, {
		width    = 586,
		height   = 236,
		labels   = {"Canvas", "Properties"},
		selected = &d.wb_tab,
		scroll   = &d.wb_scroll,
		side_w   = 212,
		narrow_w = 500 if d.wb_mode == 0 else 800,
		pad      = 10,
		gap      = 10,
	})
	if main_page, ok := wb.page[0].?; ok {
		bf.label(main_page, "Scene Graph", {font_size = th.font.caption, bold = true, fg = c.muted})
		ws_workbench_item(main_page, th, "Viewport Camera", "Orbit · FOV 50° · Near 0.1", .Accent)
		ws_workbench_item(main_page, th, "Key Directional Light", "Azimuth 42° · Elevation 35°", .Warning)
		ws_workbench_item(main_page, th, "Procedural Terrain", "Grid 64x64 · Wireframe off", .Success)
		ws_workbench_item(main_page, th, "Post-Processing Stack", "ACES tonemap · sRGB output", .Info)
	}
	if side_page, ok := wb.page[1].?; ok {
		bf.label(side_page, "Active Node", {font_size = th.font.caption, bold = true, fg = c.muted})
		box := ui.surface(side_page, th, {direction = .Column, align = .Stretch, padding = bf.all(8), gap = 6})
		bf.label(box, "Transform", {font_size = th.font.caption, bold = true, fg = c.text})
		bf.label(box, "Pos: 0.0, 2.4, -6.0", {mono = true, font_size = 11, fg = c.muted})
		bf.label(box, "Rot: -12°, 24°, 0°", {mono = true, font_size = 11, fg = c.muted})
		ui.divider(box, th)
		bf.label(box, "Render Flags", {font_size = th.font.caption, bold = true, fg = c.text})
		bf.label(box, "Cast Shadows: ON", {font_size = 11, fg = c.success})
		bf.label(box, "Depth Prepass: ON", {font_size = 11, fg = c.info})
	}

	insp_card := section(bottom, th, "", {grow = 1, shrink = 1, gap = 10})
	dirty := ws_inspector_dirty(d)
	insp_head := ws_header(insp_card, th, "Inspector", "Dirty" if dirty else "Saved", .Warning if dirty else .Success)
	ui.toggle_switch(insp_head, th, ID_WS_INSP_BUSY, "Busy", &d.inspector_busy)

	insp_rows: [INSPECTOR_FIELDS]ui.Form_Row
	for i in 0 ..< INSPECTOR_FIELDS {
		insp_rows[i] = {
			id    = ID_WS_INSP_ROW_BASE + u64(i),
			label = INSPECTOR_LABELS[i],
			edit  = &d.fields[i],
		}
	}
	insp_body := bf.div(insp_card, {
		direction    = .Column,
		align        = .Stretch,
		grow         = 1,
		shrink       = 1,
		padding      = bf.all(12),
		radius       = th.radii.medium,
		bg           = c.inset,
		border       = c.divider,
		border_width = 1,
	})
	ui.inspector_view(insp_body, th, ID_WS_INSPECTOR, {
		rows       = insp_rows[:],
		dirty      = dirty,
		busy       = d.inspector_busy,
		label_w    = 84,
		apply_id   = ID_WS_INSP_APPLY,
		discard_id = ID_WS_INSP_DISCARD,
		on_apply   = ws_inspector_apply,
		on_discard = ws_inspector_discard,
		user       = d,
		message    = "Busy — controls temporarily locked." if d.inspector_busy else d.inspector_msg,
	})
}
