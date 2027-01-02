#+test
#+build !js
package ui

import bf "shared:bifrost"
import "core:fmt"
import "core:testing"
import "core:time"
import "controls"
import "overlays"

// Run with -define:UI_BENCH=true to time each workload over 300 frames and print µs per frame.
// Without it every workload runs two frames, so the suite stays a quick smoke test.
UI_BENCH :: #config(UI_BENCH, false)

@(private = "file")
BENCH_TEXT := [?]string{"Scene camera", "Key light", "Floor mesh", "Sound bank", "Particle preset", "Lens profile"}

@(private = "file")
BENCH_COLS := [?]Column{{title = "Name", sortable = true}, {title = "Size", width = 80, align = .End, mono = true}, {title = "Kind", width = 80}}

@(private = "file")
BENCH_LANES := [?]string{"Camera", "Audio", "Effects", "Script"}

@(private = "file")
BENCH_LOG := [?]string{"Opened project", "Loaded 42 assets", "Texture is 4096 px", "Export failed: read only"}

@(private = "file")
BENCH_VARIED := [?]string{
	"Scene camera exported to disk", "Export failed: read only", "Loaded 42 assets in 12 ms", "x",
	"Texture is 4096 px wide and sRGB", "EXPORT queued", "Keyboard layout changed to Dvorak, reloading the shortcut table",
}

@(private = "file")
BENCH_PROSE := "Scene camera and key light set the mood for the shot. The floor mesh uses a tiled albedo with a roughness map, and the sound bank loads on demand.\nSecond paragraph: particle presets, lens profiles and timeline clips are all listed in the inspector, each with its own undo history. Long names like Particle_preset_with_a_very_long_identifier break inside the word when they must."

// Each workload's data is built once, before the timed frames.
@(private = "file")
Bench_Data :: struct {
	bytes: []u8,
	lines: []string,
	palette_open: bool,
	revision: Row_Revision,
	nodes:  []Tree_Node,
	open:   []bool,
	log:    []Log_Entry,
	clips:  []Clip,
	keys:   []Curve_Key,
	items:  []Option,
	sel:    []int,
	flags:  []bool,
}

@(private = "file")
frames :: proc() -> int {
	when UI_BENCH do return 300
	return 2
}

// Builds and finishes each frame, then reports the mean time per frame.
@(private = "file")
run :: proc(t: ^testing.T, name: string, build: proc(gui: ^bf.UI, d: ^Bench_Data), d: ^Bench_Data) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	n := frames()
	start := time.tick_now()
	for _ in 0 ..< n {
		build(&gui, d)
		bf.finish(&gui)
	}
	us := time.duration_microseconds(time.tick_diff(start, time.tick_now())) / f64(n)
	if UI_BENCH do fmt.printfln("%-44s %12.1f µs/frame", name, us)
	testing.expect(t, len(gui.items) > 0, "the frame built")
}

@(private = "file")
bench_cell :: proc(_: rawptr, row, col: int) -> string {
	return BENCH_TEXT[(row + col) % len(BENCH_TEXT)]
}

@(test)
bench_1000_buttons :: proc(t: ^testing.T) {
	build :: proc(gui: ^bf.UI, _: ^Bench_Data) {
		th := dark_theme()
		col := bf.div(test_page(gui, 1280, 800), {direction = .Column, align = .Start})
		for i in 0 ..< 1000 do button(col, th, u64(i + 1), "Button")
	}
	run(t, "1,000 buttons", build, nil)
}

@(test)
bench_100k_row_data_table :: proc(t: ^testing.T) {
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		data_table(test_page(gui, 1280, 800), dark_theme(), 1, Table{
			columns = BENCH_COLS[:], rows = 100000, cell = bench_cell, height = 600, revision = d.revision,
		})
	}
	d: Bench_Data
	run(t, "100,000-row data_table", build, &d)
	d.revision = proc(_: rawptr, _: int) -> u64 {return 1} // Static cells.
	run(t, "100,000-row data_table, reused cells", build, &d)
}

@(test)
bench_50k_node_tree_view :: proc(t: ^testing.T) {
	d := Bench_Data{nodes = make([]Tree_Node, 50000), open = make([]bool, 50000)}
	defer delete(d.nodes)
	defer delete(d.open)
	for &node, i in d.nodes {
		node = {label = "Node", depth = i % 4}
		d.open[i] = true
	}
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		tree_view(test_page(gui, 1280, 800), dark_theme(), 1, d.nodes, Tree{height = 600, expanded = d.open})
	}
	run(t, "50,000-node tree_view", build, &d)
}

@(test)
bench_100k_entry_log_view :: proc(t: ^testing.T) {
	d := Bench_Data{log = make([]Log_Entry, 100000)}
	defer delete(d.log)
	for &e, i in d.log do e = {severity = Severity(i % 4), text = BENCH_LOG[i % len(BENCH_LOG)]}
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		log_view(test_page(gui, 1280, 800), dark_theme(), 1, d.log, Log{height = 600})
	}
	run(t, "100,000-entry log_view, unfiltered", build, &d)

	filtered :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		log_view(test_page(gui, 1280, 800), dark_theme(), 1, d.log, Log{height = 600, filter = "export"})
	}
	run(t, "100,000-entry log_view, filtered", filtered, &d)
}

// Lines of different lengths, with the filter's text at different offsets and a severity filter too.
@(test)
bench_100k_entry_log_view_varied_filtered :: proc(t: ^testing.T) {
	d := Bench_Data{log = make([]Log_Entry, 100000)}
	defer delete(d.log)
	for &e, i in d.log do e = {severity = Severity(i % 4), text = BENCH_VARIED[i % len(BENCH_VARIED)]}
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		log_view(test_page(gui, 1280, 800), dark_theme(), 1, d.log, Log{height = 600, show = {.Info, .Error}, filter = "export"})
	}
	run(t, "100,000-entry log_view, varied, filtered", build, &d)
}

@(test)
bench_2000_clip_timeline :: proc(t: ^testing.T) {
	d := Bench_Data{clips = make([]Clip, 2000)}
	defer delete(d.clips)
	for &c, i in d.clips {
		c = {lane = i % len(BENCH_LANES), start = f64(i % 98), length = 1, label = "Clip"}
	}
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		timeline(test_page(gui, 1280, 800), dark_theme(), 1, Timeline{lanes = BENCH_LANES[:], clips = d.clips, length = 100})
	}
	run(t, "2,000-clip timeline", build, &d)
}

@(test)
bench_50_closed_dropdowns_500_options :: proc(t: ^testing.T) {
	d := Bench_Data{items = make([]Option, 500), sel = make([]int, 50)}
	defer delete(d.items)
	defer delete(d.sel)
	for &o in d.items do o.label = "Option"
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		page := bf.div(test_page(gui, 1280, 800), {direction = .Column, align = .Start})
		for i in 0 ..< len(d.sel) {
			dropdown(page, dark_theme(), u64(i + 1), d.items, &d.sel[i], {placeholder = "Pick"})
		}
	}
	run(t, "50 closed dropdowns, 500 options each", build, &d)
}

@(test)
bench_200_key_curve_plot :: proc(t: ^testing.T) {
	d := Bench_Data{keys = make([]Curve_Key, 200)}
	defer delete(d.keys)
	for &k, i in d.keys do k = {t = f64(i) * 0.5, v = f64((i * 37) % 100)}
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		curve_plot(test_page(gui, 1280, 800), dark_theme(), 1, d.keys, Curve{range_t = {0, 100}, range_v = {0, 100}})
	}
	run(t, "200-key curve_plot", build, &d)
}

// One paragraph that wraps to 640 pixels from the second frame on: the width is measured on the first.
@(test)
bench_paragraph :: proc(t: ^testing.T) {
	build :: proc(gui: ^bf.UI, _: ^Bench_Data) {
		column := bf.div(test_page(gui, 1280, 800), {width = 640, align = .Stretch})
		paragraph(column, dark_theme(), 1, BENCH_PROSE)
	}
	run(t, "paragraph, 640 px wide", build, nil)
}

@(test)
bench_editor_rows :: proc(t: ^testing.T) {
	data := Bench_Data{bytes = make([]u8, 65536), lines = make([]string, 4096)}
	defer delete(data.bytes)
	defer delete(data.lines)
	for &b, i in data.bytes do b = u8(i)
	for &line, i in data.lines do line = BENCH_VARIED[i % len(BENCH_VARIED)]
	hex :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		hex_view(test_page(gui), dark_theme(), 1, d.bytes, {height = 400})
	}
	code :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		code_view(test_page(gui), dark_theme(), 1, d.lines, {height = 400})
	}
	run(t, "64 KiB hex_view", hex, &data)
	run(t, "4,096-line code_view", code, &data)
}

@(test)
bench_palette :: proc(t: ^testing.T) {
	data := Bench_Data{items = make([]Option, 1000), palette_open = true}
	defer delete(data.items)
	for &o, i in data.items do o = {label = BENCH_TEXT[i % len(BENCH_TEXT)], category = "Commands"}
	build :: proc(gui: ^bf.UI, d: ^Bench_Data) {
		test_page(gui)
		command_palette(gui, dark_theme(), 1, &d.palette_open, d.items, nil)
		if gui.frame_gen == 1 do controls.edit_set(&bf.kept(gui, 1, overlays.Popup).filter, "cm")
	}
	run(t, "1,000 commands, unchanged query", build, &data)
}
