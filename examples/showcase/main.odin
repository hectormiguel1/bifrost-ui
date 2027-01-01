// Renders three widget galleries to 1440x900 PNG files with the offscreen Vulkan path.
package showcase

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "shared:bifrost/gpu"
import sc "shared:bifrost/scene"
import "shared:bifrost/tests/offscreen"
import ui "../.."
import "core:fmt"
import "core:image"
import "core:image/png"
import "core:os"

W :: 1440
H :: 900

Scene :: enum {Dark, Light, Studio}

// Values the widgets edit. Widgets keep their own state under their ids.
Demo :: struct {
	th: ui.Theme,
	next: u64, // id counter, reset each frame so ids repeat across frames
	name, search: edit.Edit,
	count, slider, time: f64,
	vec: [3]f64,
	shadows, autosave, mute, dialog, toast: bool,
	radio, quality, split, tab, nav, crumb, seg, page, row: int,
	quality_open: bool,
	chip: [2]bool,
	sort: ui.Sort,
	range: [2]f64,
	color: bf.Color,
	clips: [4]ui.Clip,
	keys: [5]ui.Curve_Key,
	selection: [2]int,
	bytes: [80]u8,
	tree_open: [6]bool,
}

Shot :: struct {
	scene: Scene,
	name:  string,
}

SHOTS := [?]Shot{
	{.Dark, "gallery-dark.png"},
	{.Light, "gallery-light.png"},
	{.Studio, "studio.png"},
}

HEX_TEXT :: "Generic sample: header, index and payload bytes for the hex viewer."

COLS := [?]ui.Column{
	{title = "Name", sortable = true},
	{title = "Type", width = 72, sortable = true},
	{title = "Size", width = 72, align = .End, mono = true},
	{title = "Status", width = 84},
}

ROWS := [?][4]string{
	{"Scene camera", "Camera", "4.2 KB", "Ready"},
	{"Key light", "Light", "1.1 KB", "Review"},
	{"Floor mesh", "Mesh", "318 KB", "Ready"},
	{"Sound bank", "Audio", "12.6 MB", "Failed"},
	{"Particle preset", "Effect", "9.8 KB", "Draft"},
	{"Material grid", "Material", "64 KB", "Ready"},
	{"Rig controller", "Script", "3.4 KB", "Ready"},
	{"Lens profile", "Config", "780 B", "Draft"},
	{"Shadow map", "Texture", "16 MB", "Review"},
}

EXPORTS := [?]string{"Export PNG", "Export JPEG", "Export SVG"}
QUALITY := [?]string{"Low", "Medium", "High", "Ultra"}
MARKERS := [?]f64{0, 25, 50, 75, 100}
LANES := [?]string{"Camera", "Audio", "Effects"}

LOG := [?]ui.Log_Entry{
	{.Info, "Opened project 'Sample scene'"},
	{.Debug, "Loaded 42 assets in 118 ms"},
	{.Warning, "Texture 'floor_albedo' is 4096 px, downscaling"},
	{.Info, "Preview rendering at 60 fps"},
	{.Error, "Export failed: output folder is read only"},
	{.Info, "Autosave written"},
}

CODE := [?]string{
	"package scene_tools",
	"",
	"import \"core:fmt\"",
	"",
	"Clip :: struct {",
	"    start, length: f64,",
	"}",
	"",
	"// Splits a clip at time t.",
	"split :: proc(c: Clip, t: f64) -> (left, right: Clip) {",
	"    left  = {start = c.start, length = t - c.start}",
	"    right = {start = t, length = c.start + c.length - t}",
	"    return",
	"}",
	"",
	"main :: proc() {",
	"    a, b := split({start = 0, length = 4}, 1.5)",
	"    fmt.println(a, b)",
	"}",
}

PROPS := [?]ui.Property{
	{name = "Transform", header = true},
	{name = "Position", value = "0, 1.2, -4"},
	{name = "Scale", value = "1, 1, 1", dirty = true, tone = .Warning},
	{name = "Visible", value = "true"},
	{name = "Material", value = "Matte grey", tone = .Accent},
}

TREE := [?]ui.Tree_Node{
	{label = "Scene", depth = 0},
	{label = "Camera", depth = 1},
	{label = "Key light", depth = 1, badge = "2", tone = .Info},
	{label = "Environment", depth = 1},
	{label = "Floor", depth = 2},
	{label = "Props", depth = 2, badge = "14", tone = .Accent},
}

new_id :: proc(d: ^Demo) -> u64 {
	d.next += 1
	return d.next
}

setup :: proc(scene: Scene) -> Demo {
	d := Demo{
		th = ui.dark_theme(), count = 42, vec = {12.5, -3.25, 8},
		shadows = true, autosave = true, radio = 1, quality = 2,
		chip = {false, true}, tree_open = {true, true, true, true, true, true},
		quality_open = scene == .Dark, page = 1, row = 2,
		sort = {column = 0, order = .Ascending},
		slider = 35, range = {20, 70}, color = bf.rgb(0x5B9DFF), time = 18.5,
		clips = {
			{lane = 0, start = 0, length = 14, label = "Establish", tone = .Accent},
			{lane = 0, start = 16, length = 22, label = "Dolly", tone = .Info},
			{lane = 1, start = 4, length = 18, label = "Score", tone = .Success},
			{lane = 2, start = 22, length = 12, label = "Grade", tone = .Warning},
		},
		keys = {{t = 0, v = 20}, {t = 12, v = 75}, {t = 28, v = 35}, {t = 44, v = 90}, {t = 60, v = 40}},
		selection = {0x13, 0x2A},
	}
	d.name, _ = edit.init("Scene camera")
	d.search, _ = edit.init("")
	for ch, i in HEX_TEXT do if i < len(d.bytes) do d.bytes[i] = u8(ch)
	if scene == .Light {
		d.th = ui.light_theme()
		d.th.colors.accent = bf.rgb(0x0D9488)
		d.th.radii.medium = 8
		d.dialog, d.toast = true, true
	}
	return d
}

card :: proc(parent: bf.Element, th: ui.Theme, title: string) -> bf.Element {
	box := ui.card(parent, th)
	bf.label(box, title, {bold = true, font_size = th.font.title})
	return box
}

caption :: proc(parent: bf.Element, th: ui.Theme, text: string) {
	bf.label(parent, text, {fg = th.colors.muted, font_size = th.font.caption})
}

table_text :: proc(_: rawptr, row, col: int) -> string {
	return ROWS[row][col]
}

table_badge :: proc(cell: bf.Element, row, col: int, user: rawptr) -> bool {
	if col != 3 do return false
	d := cast(^Demo)user
	status, tone := ROWS[row][3], ui.Tone.Neutral
	switch status {
	case "Ready":  tone = .Success
	case "Review": tone = .Warning
	case "Failed": tone = .Danger
	}
	ui.pill(cell, d.th, status, tone)
	return true
}

// Overrides win over the theme field by field. SQUARE clears the radius and border the theme sets.
buttons :: proc(gui: ^bf.UI, d: ^Demo, parent: bf.Element) {
	th := d.th
	box := card(parent, th, "Buttons and overrides")
	r := ui.row(box, th)
	ui.button(r, th, new_id(d), "Flat", .Flat)
	ui.button(r, th, new_id(d), "Filled", .Filled)
	ui.button(r, th, new_id(d), "Tonal", .Tonal)
	ui.button(r, th, new_id(d), "Outlined", .Outlined)
	r = ui.row(box, th)
	ui.button(r, th, new_id(d), "Danger", .Danger)
	ui.button(r, th, new_id(d), "Ghost", .Ghost)
	ui.icon_button(r, th, new_id(d), .Plus, .Outlined)
	ui.toggle_button(r, th, new_id(d), "Mute", &d.mute)
	r = ui.row(box, th)
	ui.segmented_button(r, th, new_id(d), []string{"Day", "Week", "Month"}, &d.seg)
	ui.split_button(r, th, new_id(d), "Export", ui.options(gui, EXPORTS[:]), &d.split)
	r = ui.row(box, th)
	ui.chip(r, th, new_id(d), "Action")
	ui.chip(r, th, new_id(d), "Filter", .Filter, &d.chip[0])
	ui.chip(r, th, new_id(d), "Choice", .Choice, &d.chip[1])
	caption(box, th, "Custom style overrides")
	r = ui.row(box, th)
	ui.button(r, th, new_id(d), "Emerald", .Filled, {bg = bf.rgb(0x10B981), fg = bf.rgb(0x04261A), border = bf.rgb(0x6EE7B7), border_width = 1, radius = ui.SQUARE})
	ui.button(r, th, new_id(d), "Amber", .Filled, {bg = bf.rgb(0xF59E0B), fg = bf.rgb(0x2B1A00), radius = ui.SQUARE})
	ui.button(r, th, new_id(d), "Violet", .Filled, {bg = bf.rgb(0x7C3AED), fg = bf.rgb(0xFFFFFF), radius = 16})
	r = ui.row(box, th)
	ui.button(r, th, new_id(d), "Outline", .Outlined, {border = bf.rgb(0xF59E0B), border_width = 2, fg = bf.rgb(0xF59E0B), radius = ui.SQUARE})
}

inputs :: proc(gui: ^bf.UI, d: ^Demo, parent: bf.Element) {
	th := d.th
	box := card(parent, th, "Inputs and selection")
	ui.text_field(box, th, new_id(d), &d.name, {label = "Name", placeholder = "Untitled"})
	ui.search_bar(box, th, new_id(d), &d.search, "Search assets")
	ui.number_stepper(box, th, new_id(d), &d.count, {min = 0, max = 100, step = 1, precision = 0, tag = "Qty"})
	ui.vec_row(box, th, new_id(d), "Position", d.vec[:], {step = 0.5, precision = 2})
	ui.prop_row(box, th, "Opacity", "0.80", {dirty = true, tone = .Accent})
	ui.prop_row(box, th, "Format", "PNG, read only")
	ui.prop_row(box, th, "Label", "", {id = new_id(d), editor = &d.name})
	ui.checkbox(box, th, new_id(d), "Enable shadows", &d.shadows)
	ui.radio(box, th, new_id(d), "Fast", &d.radio, 0)
	ui.radio(box, th, new_id(d), "Balanced", &d.radio, 1)
	ui.animated_switch(box, th, new_id(d), "Auto save", &d.autosave)
	ui.dropdown(box, th, new_id(d), ui.options(gui, QUALITY[:]), &d.quality, {placeholder = "Choose quality", open = &d.quality_open})
}

feedback :: proc(d: ^Demo, parent: bf.Element) {
	th := d.th
	box := card(parent, th, "Sliders, color and feedback")
	ui.slider(box, th, new_id(d), &d.slider, {range = {0, 100}, snap = 5, markers = MARKERS[:]})
	ui.range_slider(box, th, new_id(d), &d.range[0], &d.range[1], {range = {0, 100}, snap = 1})
	ui.color_picker(box, th, new_id(d), &d.color, {alpha = true})
	ui.progress_bar(box, th, 0.62, .Accent)
	r := ui.row(box, th)
	ui.badge(r, th, "12", .Accent)
	ui.badge(r, th, "3", .Danger)
	ui.pill(r, th, "Beta", .Info)
	ui.pill(r, th, "Stable", .Success)
	ui.status_banner(box, th, .Info, "Sync is paused while the export runs.")
	ui.status_banner(box, th, .Success, "All 14 assets are up to date.")
	ui.status_banner(box, th, .Warning, "Texture 'floor_albedo' exceeds the size budget.")
	slot := ui.status_banner(box, th, .Danger, "Export failed: output folder is read only.")
	ui.button(slot, th, new_id(d), "Retry", .Flat)
}

table_card :: proc(d: ^Demo, parent: bf.Element) {
	th := d.th
	box := card(parent, th, "Data table")
	ui.data_table(box, th, new_id(d), ui.Table{
		columns = COLS[:], rows = len(ROWS), cell = table_text, render = table_badge,
		cursor = &d.row, sort = &d.sort, user = d, height = 250,
		// Each gallery has its own UI. Its rows, columns and theme are fixed.
		revision = proc(_: rawptr, _: int) -> u64 {return 1},
	})
	ui.pager(box, th, new_id(d), &d.page, 4)
}

gallery :: proc(gui: ^bf.UI, d: ^Demo, title, subtitle: string) {
	th := d.th
	page := ui.layers(bf.begin(gui, W, H))
	s := ui.scaffold(page, th, {.Top, .Left}, 200)
	leading, actions := ui.app_bar(s.top, th, title, subtitle)
	ui.tab_bar(leading, th, new_id(d), []string{"Components", "Layout", "Data"}, &d.tab)
	ui.icon_button(actions, th, new_id(d), .Search)
	ui.button(actions, th, new_id(d), "Share", .Outlined)
	ui.button(actions, th, new_id(d), "Export", .Filled)
	ui.nav_rail(s.left, th, new_id(d), []string{"Overview", "Inputs", "Data", "Media", "Settings"}, &d.nav)

	grid := bf.div(s.main, {direction = .Row, align = .Stretch, gap = th.space.lg, padding = bf.all(th.space.lg), grow = 1, shrink = 1})
	c1, c2, c3 := ui.column(grid, th), ui.column(grid, th), ui.column(grid, th)
	buttons(gui, d, c1)
	table_card(d, c1)
	inputs(gui, d, c2)
	feedback(d, c3)
}

// Overlays go last so they stack above the page.
overlays :: proc(gui: ^bf.UI, d: ^Demo) {
	th := d.th
	if body, footer, visible := ui.dialog(gui, th, new_id(d), &d.dialog, "Rename asset", {size = 420}, "Pick a name for the selected export."); visible {
		ui.text_field(body, th, new_id(d), &d.name, {label = "Name", placeholder = "Untitled"})
		ui.button(footer, th, new_id(d), "Cancel", .Outlined)
		ui.button(footer, th, new_id(d), "Save", .Filled)
	}
	if actions, visible := ui.toast(gui, th, new_id(d), &d.toast, "Export finished: 3 files written", .Success, .Bottom); visible {
		ui.button(actions, th, new_id(d), "Open", .Tonal)
	}
}

// Bifröst's own mix is private, so the backdrop blends its two colors here.
backdrop :: proc(c: bf.Canvas, _: rawptr) {
	b := c.bounds
	BANDS :: 36
	light, dark := bf.rgb(0x1E2F55), bf.rgb(0x05070C)
	for i in 0 ..< BANDS {
		t := f32(i) / BANDS
		bf.quad(c, {0, b.h * t, b.w, b.h / BANDS + 1}, light + (dark - light) * t)
	}
	grid := bf.rgba(0x8FB4FF14)
	for x := f32(0); x < b.w; x += 48 do bf.quad(c, {x, 0, 1, b.h}, grid)
	for y := f32(0); y < b.h; y += 48 do bf.quad(c, {0, y, b.w, 1}, grid)
}

studio :: proc(gui: ^bf.UI, d: ^Demo) {
	th := d.th
	page := ui.layers(bf.begin(gui, W, H))
	s := ui.studio(page, th, new_id(d), 0, {paint = backdrop})

	top := ui.glass(s.top, th, new_id(d), {grow = 1, height = 52, direction = .Row, align = .Center, gap = th.space.md, padding = bf.xy(th.space.lg, 0)})
	ui.breadcrumbs(top, th, new_id(d), []string{"Project", "Scenes", "Intro"}, &d.crumb)
	ui.chip(top, th, new_id(d), "Snap", .Filter, &d.chip[0])
	ui.chip(top, th, new_id(d), "Loop", .Filter, &d.chip[1])
	ui.spacer(top)
	tools := ui.toolbar(top, th)
	ui.icon_button(tools, th, new_id(d), .Minus)
	ui.icon_button(tools, th, new_id(d), .Plus)
	ui.icon_button(tools, th, new_id(d), .Search)

	left, _, _ := ui.panel(s.left, th, new_id(d), "Scene Graph", {subtitle = "6 nodes", scroll = true, style = {grow = 1, width = 260}})
	ui.tree_view(left, th, new_id(d), TREE[:], {height = 300, expanded = d.tree_open[:]})
	ui.property_grid(left, th, PROPS[:])

	hex, _, _ := ui.panel(s.right, th, new_id(d), "Bytes", {style = {grow = 1, width = 360}})
	ui.hex_view(hex, th, new_id(d), d.bytes[:], {base = 0x1000, columns = 8, selection = &d.selection})
	src, _, _ := ui.panel(s.right, th, new_id(d), "Source", {style = {grow = 1, width = 360}})
	ui.code_view(src, th, new_id(d), CODE[:], {marked = 11})

	bottom, _, _ := ui.panel(s.bottom, th, new_id(d), "Timeline", {style = {grow = 1, height = 330}})
	ui.transport_bar(bottom, th, new_id(d), ui.Transport{position = d.time, range = {0, 60}, step = 0.5, playing = true, speed = 1, unit = .Seconds})
	mid := bf.div(bottom, {direction = .Row, align = .Stretch, gap = th.space.md, grow = 1, shrink = 1})
	ui.timeline(mid, th, new_id(d), ui.Timeline{lanes = LANES[:], clips = d.clips[:], length = 60, playhead = &d.time, snap = 0.5, style = {grow = 1, shrink = 1}})
	ui.curve_plot(mid, th, new_id(d), d.keys[:], ui.Curve{interp = .Cubic, range_t = {0, 60}, range_v = {0, 100}, playhead = &d.time, style = {width = 380}})
	ui.log_view(bottom, th, new_id(d), LOG[:], {height = 72, follow = true})
}

build :: proc(gui: ^bf.UI, d: ^Demo, scene: Scene) {
	d.next = 0
	switch scene {
	case .Dark:   gallery(gui, d, "Widget Gallery", "Dark theme")
	case .Light:  gallery(gui, d, "Widget Gallery", "Light theme, brand accent")
	case .Studio: studio(gui, d)
	}
	if scene == .Light do overlays(gui, d)
}

// Encode RGBA pixels to PNG with core:image/png so the example needs no extra C libraries.
write_png :: proc(path: string, pixels: []u8) -> bool {
	if len(pixels) != W * H * 4 do return false
	img := image.Image{width = W, height = H, channels = 4, depth = 8}
	defer delete(img.pixels)
	reserve(&img.pixels, len(pixels))
	append_elems(&img.pixels, ..pixels)
	return png.save_to_file(path, &img) == nil
}

// Two passes build the page twice so virtualized rows and the open menu settle, then the atlas is final.
render :: proc(handles: gpu.Handles, output: ^offscreen.Target, path: string, scene: Scene) -> bool {
	gui: bf.UI
	if !bf.init(&gui) do return false
	defer bf.destroy(&gui)
	d := setup(scene)
	defer edit.destroy(&d.name)
	defer edit.destroy(&d.search)
	quads: []sc.Quad
	for _ in 0 ..< 2 {
		build(&gui, &d, scene)
		quads = bf.finish(&gui)
	}

	renderer: gpu.Renderer
	if gpu.init(&renderer, handles, output.pass, gui.font.pixels, gui.font.width, gui.font.height, srgb = true) != .SUCCESS do return false
	defer gpu.destroy(&renderer)
	clear := ([4]f32)(d.th.colors.canvas)
	cmd, result := offscreen.begin(output, clear)
	if result != .SUCCESS do return false
	if gpu.record(&renderer, cmd, output.extent, W, H, quads) != .SUCCESS do return false
	if offscreen.end(output) != .SUCCESS do return false
	return write_png(path, offscreen.pixels(output))
}

@(private)
run :: proc() -> bool {
	device: offscreen.Headless
	if offscreen.open(&device) != .SUCCESS {
		fmt.eprintln("headless Vulkan device unavailable")
		return false
	}
	defer offscreen.close(&device)
	output: offscreen.Target
	if offscreen.init(&output, device.handles, {W, H}, readback = true, srgb = true) != .SUCCESS {
		fmt.eprintln("offscreen target failed")
		return false
	}
	defer offscreen.destroy(&output)
	for shot in SHOTS {
		path := fmt.tprintf("%s/%s", os.args[1], shot.name)
		if !render(device.handles, &output, path, shot.scene) {
			fmt.eprintln("render failed:", path)
			return false
		}
		fmt.println(path)
	}
	return true
}

main :: proc() {
	if len(os.args) != 2 {
		fmt.eprintln("usage: showcase <output-dir>")
		os.exit(2)
	}
	if !run() do os.exit(1)
}
