#+test
#+build !js
package gallery

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "shared:bifrost/gpu"
import sc "shared:bifrost/scene"
import "shared:bifrost/tests/offscreen"
import ui "../.."
import core "../../core"
import testutil "../../testutil"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:testing"
import "core:time"

@(private = "file")
Bench :: struct {
	gui:        ^bf.UI,
	g:          ^Gallery,
	track:      ^mem.Tracking_Allocator,
	raw_alloc:  mem.Allocator,
	prev_alloc: i64,
	prev_bytes: i64,
	w, h:       f32,
	quads:      []sc.Quad,
}

@(private = "file")
bench_csv :: proc(b: ^Bench, scenario: string, sample: int, build_us, finish_us, gpu_us: f64, allocs, alloc_bytes: i64) {
	saved := context.allocator
	context.allocator = b.raw_alloc
	defer context.allocator = saved
	total_us := build_us + finish_us
	if gpu_us >= 0 {
		fmt.printfln(
			"%s,%d,%s,%.0f,%.0f,%t,%.2f,%.2f,%.2f,%d,%d,%d,%d,%d,%.2f",
			scenario, sample, PAGES[b.g.page], b.w, b.h, b.g.light,
			build_us, finish_us, total_us, len(b.quads),
			allocs, alloc_bytes, b.track.current_memory_allocated, b.track.peak_memory_allocated, gpu_us,
		)
		return
	}
	fmt.printfln(
		"%s,%d,%s,%.0f,%.0f,%t,%.2f,%.2f,%.2f,%d,%d,%d,%d,%d,",
		scenario, sample, PAGES[b.g.page], b.w, b.h, b.g.light,
		build_us, finish_us, total_us, len(b.quads),
		allocs, alloc_bytes, b.track.current_memory_allocated, b.track.peak_memory_allocated,
	)
}

@(private = "file")
bench_frame :: proc(b: ^Bench, scenario: string, sample: int) {
	t0 := time.tick_now()
	gallery_view(bf.begin(b.gui, b.w, b.h), b.g)
	t1 := time.tick_now()
	b.quads = bf.finish(b.gui)
	t2 := time.tick_now()
	allocs := b.track.total_allocation_count - b.prev_alloc
	bytes := b.track.total_memory_allocated - b.prev_bytes
	b.prev_alloc = b.track.total_allocation_count
	b.prev_bytes = b.track.total_memory_allocated
	build_us := time.duration_microseconds(time.tick_diff(t0, t1))
	finish_us := time.duration_microseconds(time.tick_diff(t1, t2))
	bench_csv(b, scenario, sample, build_us, finish_us, -1, allocs, bytes)
}

@(private = "file")
bench_type_frames :: proc(b: ^Bench, scenario, text: string) {
	sample := 0
	for r in text {
		bf.dispatch(b.gui, {kind = .Text, codepoint = r})
		bench_frame(b, scenario, sample)
		sample += 1
	}
}

@(private = "file")
bench_gpu :: proc(t: ^testing.T, b: ^Bench, dir: string) {
	saved := context.allocator
	context.allocator = b.raw_alloc
	defer context.allocator = saved

	if os.make_directory_all(dir) != nil {
		fmt.printfln("# vulkan skipped: could not create %s", dir)
		return
	}
	device: offscreen.Headless
	if offscreen.open(&device) != .SUCCESS {
		fmt.println("# vulkan skipped: headless Vulkan device unavailable")
		return
	}
	defer offscreen.close(&device)

	output: offscreen.Target
	if offscreen.init(&output, device.handles, {WINDOW_W, WINDOW_H}, readback = true, srgb = true) != .SUCCESS {
		fmt.println("# vulkan skipped: offscreen target failed")
		return
	}
	defer offscreen.destroy(&output)

	path := fmt.tprintf("%s/interactive-bench-tables-dark.png", dir)
	t0 := time.tick_now()
	ok := capture_page(device.handles, &output, path, 6, false)
	cap_us := time.duration_microseconds(time.tick_diff(t0, time.tick_now()))
	testing.expect(t, ok, "capture_page succeeded")
	if ok {
		bench_csv(b, "gpu_capture_page", 0, 0, 0, cap_us, 0, 0)
	}

	b.w, b.h = WINDOW_W, WINDOW_H
	if b.g.page != 6 {
		b.g.page = 6
		context.allocator = mem.tracking_allocator(b.track)
		bench_frame(b, "gpu_prepare", 0)
		context.allocator = b.raw_alloc
	}
	renderer: gpu.Renderer
	if gpu.init(&renderer, device.handles, output.pass, b.gui.font.pixels, b.gui.font.width, b.gui.font.height, srgb = true) != .SUCCESS {
		fmt.println("# vulkan skipped: gpu.init failed")
		return
	}
	defer gpu.destroy(&renderer)

	th := ui.light_theme() if b.g.light else ui.dark_theme()
	clear := cast([4]f32)th.colors.canvas
	for sample in 0 ..< 32 {
		gt0 := time.tick_now()
		cmd, res := offscreen.begin(&output, clear)
		if res != .SUCCESS {
			testing.expect(t, false, "offscreen.begin failed")
			return
		}
		if res = gpu.record(&renderer, cmd, output.extent, WINDOW_W, WINDOW_H, b.quads); res != .SUCCESS {
			testing.expect(t, false, "gpu.record failed")
			return
		}
		// offscreen.end submits to the queue and waits on output.fence.
		if res = offscreen.end(&output); res != .SUCCESS {
			testing.expect(t, false, "offscreen.end failed")
			return
		}
		gpu_us := time.duration_microseconds(time.tick_diff(gt0, time.tick_now()))
		bench_csv(b, "gpu_submit_fence", sample, 0, 0, gpu_us, 0, 0)
	}
}

// Opt-in native timing workload: GALLERY_BENCH=1 odin test examples/gallery ...
// Set GALLERY_OUTPUT=<dir> as well to run capture_page and Vulkan submit+fence rows.
@(test)
interactive_gallery_bench :: proc(t: ^testing.T) {
	if os.get_env("GALLERY_BENCH", context.temp_allocator) == "" do return

	raw_alloc := context.allocator
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, raw_alloc, raw_alloc)
	defer mem.tracking_allocator_destroy(&track)
	context.allocator = mem.tracking_allocator(&track)
	defer context.allocator = raw_alloc

	gui: bf.UI
	if !testing.expect(t, bf.init(&gui, context.allocator), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)

	g: Gallery
	gallery_init(&g)
	defer gallery_destroy(&g)

	b := Bench{
		gui       = &gui,
		g         = &g,
		track     = &track,
		raw_alloc = raw_alloc,
		w         = WINDOW_W,
		h         = WINDOW_H,
	}

	{
		saved := context.allocator
		context.allocator = raw_alloc
		defer context.allocator = saved
		fmt.println("scenario,sample,page,width,height,light,build_us,finish_us,total_us,quads,allocs,alloc_bytes,retained_bytes,peak_bytes,gpu_us")
	}
	b.prev_alloc = track.total_allocation_count
	b.prev_bytes = track.total_memory_allocated

	// Cold first frame and unchanged steady frames on Trees.
	bench_frame(&b, "cold", 0)
	for i in 0 ..< 50 do bench_frame(&b, "unchanged", i)

	// Isolated update: tree expand/reset without changing page or theme.
	testutil.click(&gui, TREE_EXPAND_ALL_ID)
	bench_frame(&b, "isolated_tree_update", 0)
	testing.expect(t, g.trees.expanded[5], "render folder expanded")
	testutil.click(&gui, TREE_RESET_ID)
	bench_frame(&b, "isolated_tree_update", 1)
	testing.expect(t, !g.trees.expanded[5], "render folder reset")
	testing.expect_value(t, g.trees.cursor, 3)

	// Theme toggle on and back off.
	testutil.click(&gui, ID_THEME_TOGGLE)
	bench_frame(&b, "theme", 0)
	testing.expect(t, g.light, "light theme enabled")
	testutil.click(&gui, ID_THEME_TOGGLE)
	bench_frame(&b, "theme", 1)
	testing.expect(t, !g.light, "dark theme restored")

	// Page replacement to Tables.
	testutil.click(&gui, ID_NAV_BASE + 6)
	for i in 0 ..< 3 do bench_frame(&b, "page_replace", i)
	testing.expect_value(t, g.page, 6)
	testing.expect(t, testutil.shown(&gui, "Tables") >= 2, "Tables page rendered")

	// Isolated tile selection on Tables.
	testutil.click(&gui, TABLES_TILES_ID + 1)
	bench_frame(&b, "isolated_tile_select", 0)
	testing.expect_value(t, g.tables.tile_selected, 1)

	// Filtering/typing in the keyed table while verifying key retention.
	initial_key := g.tables.keyed_selected
	testutil.click(&gui, TABLES_KEYED_FILTER_ID)
	bench_type_frames(&b, "filter_type", "Ada")
	testing.expect_value(t, edit.value(&g.tables.keyed_filter), "Ada")
	testing.expect_value(t, g.tables.keyed_count, 1)
	testing.expect_value(t, g.tables.keyed_selected, initial_key)
	testutil.key(&gui, .A, ctrl = true)
	testutil.key(&gui, .Backspace)
	bench_frame(&b, "filter_type_clear", 0)
	bench_type_frames(&b, "filter_type_hide_selected", "Lena")
	testing.expect_value(t, g.tables.keyed_count, 1)
	testing.expect_value(t, g.tables.keyed_selected, initial_key)
	testutil.key(&gui, .A, ctrl = true)
	testutil.key(&gui, .Backspace)
	bench_frame(&b, "filter_type_clear", 1)
	testing.expect_value(t, g.tables.keyed_count, TABLES_JOB_COUNT)

	// Scroll wheel events over the virtual list.
	list_r := testutil.rect_of(&gui, TABLES_LIST_ID)
	lx, ly := list_r.x + list_r.w / 2, list_r.y + list_r.h / 2
	testutil.point(&gui, .Move, lx, ly)
	bf.dispatch(&gui, {kind = .Scroll, x = lx, y = ly, dy = -3})
	bench_frame(&b, "scroll", 0)
	bf.dispatch(&gui, {kind = .Scroll, x = lx, y = ly, dy = 3})
	bench_frame(&b, "scroll", 1)

	// Data grid column resize drag.
	hid := bf.sub(TABLES_GRID_ID, core.Part.Head, 0)
	hr := testutil.rect_of(&gui, hid)
	hx, hy := hr.x + hr.w / 2, hr.y + hr.h / 2
	orig_w := g.tables.grid_widths[0]
	testutil.point(&gui, .Move, hx, hy)
	testutil.point(&gui, .Down, hx, hy)
	testutil.point(&gui, .Move, hx + 40, hy)
	bench_frame(&b, "column_resize", 0)
	testutil.point(&gui, .Up, hx + 40, hy)
	bench_frame(&b, "column_resize", 1)
	testing.expect_value(t, g.tables.grid_widths[0], orig_w + 40)

	// Active resize drag interrupted by page replacement (cancel via unmount).
	hr = testutil.rect_of(&gui, hid)
	hx, hy = hr.x + hr.w / 2, hr.y + hr.h / 2
	before_w := g.tables.grid_widths[0]
	testutil.point(&gui, .Move, hx, hy)
	testutil.point(&gui, .Down, hx, hy)
	g.page = 8
	bench_frame(&b, "drag_replace_cancel", 0)
	testutil.point(&gui, .Move, hx + 60, hy)
	testutil.point(&gui, .Up, hx + 60, hy)
	testing.expect_value(t, g.tables.grid_widths[0], before_w)
	testing.expect_value(t, g.page, 8)

	// Viewport resize on Workspace.
	sizes := [3][2]f32{{1280, 720}, {1024, 640}, {WINDOW_W, WINDOW_H}}
	for sz, i in sizes {
		b.w, b.h = sz[0], sz[1]
		bench_frame(&b, "window_resize", i)
	}

	// Inspector edit replacement, discard (cancel), and apply.
	field_id := ID_WS_INSP_ROW_BASE
	testutil.click(&gui, field_id)
	testutil.key(&gui, .A, ctrl = true)
	bench_type_frames(&b, "edit_replace", "bench-app")
	testing.expect_value(t, edit.value(&g.workspace.fields[0]), "bench-app")
	testutil.click(&gui, ID_WS_INSP_DISCARD)
	bench_frame(&b, "cancel_discard", 0)
	testing.expect_value(t, edit.value(&g.workspace.fields[0]), INSPECTOR_DEFAULTS[0])

	testutil.click(&gui, field_id)
	testutil.key(&gui, .A, ctrl = true)
	bench_type_frames(&b, "edit_apply_type", "saved-app")
	testutil.click(&gui, ID_WS_INSP_APPLY)
	bench_frame(&b, "edit_apply", 0)
	testing.expect_value(t, g.workspace.saved[0], "saved-app")

	// Cancel open modal dialog with Escape on Overlays.
	testutil.click(&gui, ID_NAV_BASE + 4)
	bench_frame(&b, "page_replace_overlays", 0)
	g.overlays.dialog_open = true
	bench_frame(&b, "cancel_escape", 0)
	testing.expect(t, g.overlays.dialog_open, "dialog opened")
	testutil.key(&gui, .Escape)
	bench_frame(&b, "cancel_escape", 1)
	testing.expect(t, !g.overlays.dialog_open, "Escape dismissed dialog")

	if out_dir := os.get_env("GALLERY_OUTPUT", context.temp_allocator); out_dir != "" {
		bench_gpu(t, &b, out_dir)
	}
}
