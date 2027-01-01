package gallery

import bf "shared:bifrost"
import ui "../.."
import "core:fmt"
import "core:math"

// Widget ids for this page live in 100000-109999.
@(private) CHARTS_KIND     :: 100001
@(private) CHARTS_MAIN     :: 100002
@(private) CHARTS_GRID     :: 100003
@(private) CHARTS_BARS     :: 100004
@(private) CHARTS_SCATTER  :: 100005
@(private) CHARTS_PROGRESS :: 100006
@(private) CHARTS_SHIMMER  :: 100007
@(private) CHARTS_NODES    :: 100008
@(private) CHARTS_RESET    :: 100009

@(private) CHARTS_KIND_LABELS := [?]string{"Line", "Bar", "Scatter"}

Charts :: struct {
	line:     [dynamic]ui.Plot_Point,
	bars:     [dynamic]ui.Plot_Point,
	scatter:  [dynamic]ui.Plot_Point,
	nodes:    [dynamic]ui.Node,
	edges:    [dynamic]ui.Node_Edge,
	kind:     int,
	grid:     bool,
	progress: f64,
	shimmer:  f64,
}

charts_init :: proc(d: ^Charts) {
	d.kind, d.grid, d.progress, d.shimmer = 0, true, 0.62, 0.25
	for i in 0 ..< 121 {
		t := f64(i) * 4 * math.PI / 120
		append(&d.line, ui.Plot_Point{x = f64(i) * 0.5, y = 50 + 38 * math.sin(t)})
	}
	months := [12]f64{42, 55, 48, 70, 66, 80, 74, 90, 62, 58, 76, 84}
	for v, i in months {
		append(&d.bars, ui.Plot_Point{x = f64(i), y = v})
	}
	for i in 0 ..< 90 {
		c := f64(i % 3)
		fx := math.sin(f64(i) * 12.9898) * 43758.5453
		fy := math.sin(f64(i) * 78.233) * 12543.1234
		x := 10 + c * 30 + (fx - math.floor(fx)) * 18
		y := 20 + c * 22 + (fy - math.floor(fy)) * 30
		append(&d.scatter, ui.Plot_Point{x = x, y = y})
	}
	append(
		&d.nodes,
		ui.Node{x = 24, y = 24, w = 150, h = 64, label = "Source"},
		ui.Node{x = 210, y = 24, w = 150, h = 64, label = "Filter"},
		ui.Node{x = 210, y = 110, w = 150, h = 64, label = "Mix"},
		ui.Node{x = 396, y = 60, w = 150, h = 64, label = "Output"},
	)
	charts_seed_edges(d)
}

charts_destroy :: proc(d: ^Charts) {
	delete(d.line)
	delete(d.bars)
	delete(d.scatter)
	delete(d.nodes)
	delete(d.edges)
}

// section is shared: defined in overlays.odin, used by the gallery pages.
charts_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Charts) {
	page := bf.div(parent, {height = 740, direction = .Column, align = .Stretch, gap = 16})
	cols := bf.div(page, {direction = .Row, align = .Stretch, gap = 16, grow = 1, shrink = 1})
	left := ui.column(cols, th, {gap = 16})
	right := ui.column(cols, th, {gap = 16})

	kinds := section(left, th, "Plot kinds")
	ui.segmented_button(kinds, th, CHARTS_KIND, CHARTS_KIND_LABELS[:], &d.kind)
	pts := d.line[:]
	tone := ui.Tone.Accent
	switch d.kind {
	case 1:
		pts, tone = d.bars[:], .Success
	case 2:
		pts, tone = d.scatter[:], .Info
	}
	ui.chart(
		kinds,
		th,
		CHARTS_MAIN,
		ui.Plot{kind = cast(ui.Plot_Kind)d.kind, points = pts, tone = tone, grid = d.grid, style = {height = 150}},
	)
	ui.checkbox(kinds, th, CHARTS_GRID, "Grid", &d.grid)

	dist := section(left, th, "Distribution")
	ui.chart(
		dist,
		th,
		CHARTS_BARS,
		ui.Plot{kind = .Bar, points = d.bars[:], tone = .Success, grid = d.grid, style = {height = 130}},
	)
	ui.chart(
		dist,
		th,
		CHARTS_SCATTER,
		ui.Plot{kind = .Scatter, points = d.scatter[:], tone = .Info, grid = d.grid, style = {height = 130}},
	)

	prog := section(right, th, "Progress")
	ui.progress_bar(prog, th, f32(d.progress), .Accent)
	ring := ui.row(prog, th)
	ui.circular_progress(ring, th, f32(d.progress), .Accent)
	ui.circular_progress(ring, th, f32(d.progress * 0.66 + 0.1), .Success)
	ui.circular_progress(ring, th, f32(d.progress * 0.33), .Warning)
	ui.slider(prog, th, CHARTS_PROGRESS, &d.progress, ui.Slider{range = {0, 1}, snap = 0.01})
	bf.label(prog, charts_pct(prog.ui, d.progress), {fg = th.colors.muted, font_size = th.font.caption})

	skel := section(right, th, "Loading placeholders")
	ui.skeleton(skel, th, f32(d.shimmer), {height = 22})
	avatar := ui.row(skel, th)
	ui.skeleton(avatar, th, f32(d.shimmer), {width = 36, height = 36, radius = 18})
	ui.skeleton(avatar, th, f32(d.shimmer), {height = 14, grow = 1})
	ui.slider(skel, th, CHARTS_SHIMMER, &d.shimmer, ui.Slider{range = {0, 1}})

	nodes := section(right, th, "Node editor")
	ui.node_editor(
		nodes,
		th,
		CHARTS_NODES,
		ui.Node_Editor{nodes = d.nodes[:], edges = &d.edges, style = {height = 180}},
	)
	foot := ui.row(nodes, th)
	ui.button(foot, th, CHARTS_RESET, "Reset", .Flat, {on_click = charts_reset_click, user = d})
	bf.label(foot, "Drag nodes, Ctrl-click to link", {fg = th.colors.muted, font_size = th.font.caption})
}

@(private) charts_seed_edges :: proc(d: ^Charts) {
	clear(&d.edges)
	append(&d.edges, ui.Node_Edge{from = 0, to = 1}, ui.Node_Edge{from = 0, to = 2}, ui.Node_Edge{from = 1, to = 3})
}

@(private) charts_reset_click :: proc(user: rawptr, _: u64) {
	charts_seed_edges(cast(^Charts)user)
}

@(private) charts_pct :: proc(gui: ^bf.UI, v: f64) -> string {
	buf: [32]u8
	return bf.frame_string(gui, fmt.bprintf(buf[:], "%d%% complete", int(v * 100 + 0.5)))
}
