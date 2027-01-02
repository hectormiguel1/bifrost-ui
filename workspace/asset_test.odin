#+test
#+build !js
package workspace

import bf "shared:bifrost"
import "shared:bifrost/input"
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
item_id :: proc(id: u64, i: int) -> u64 {
	return bf.sub(id, core.Part.Item, u64(i))
}

@(private = "file")
same_row :: proc(t: ^testing.T, gui: ^bf.UI, id: u64, a, b: int, msg := "") {
	testing.expect(t, testutil.rect_of(gui, item_id(id, a)).y == testutil.rect_of(gui, item_id(id, b)).y, msg)
}

@(private = "file")
below :: proc(t: ^testing.T, gui: ^bf.UI, id: u64, a, b: int, msg := "") {
	testing.expect(t, testutil.rect_of(gui, item_id(id, b)).y > testutil.rect_of(gui, item_id(id, a)).y, msg)
}

@(private = "file")
make_grid :: proc(gui: ^bf.UI, id: u64, panel_w, panel_h: f32, cols: int, gap: f32, pad: bf.Insets) {
	imgs := [?]u32{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12}
	page := test_page(gui, 1200, 600)
	panel := bf.div(page, {width = panel_w, height = panel_h, align = .Stretch})
	asset_grid(panel, core.dark_theme(), id, {
		images = imgs[:], columns = cols, tile = 80, gap = gap, height = 170, style = {padding = pad},
	})
	bf.finish(gui)
}

@(private = "file")
build_viewer :: proc(
	gui: ^bf.UI, id: u64, st: ^Image_Viewer_State, w, h: f32,
	image: u32 = 1, paint: proc(c: bf.Canvas, user: rawptr) = nil, user: rawptr = nil,
) {
	image_viewer(test_page(gui, 100, 80), core.dark_theme(), id, {
		image = image, width = w, height = h, state = st, paint = paint, user = user,
		style = {width = 100, height = 80, grow = 0, shrink = 0},
	})
	bf.finish(gui)
}

@(test)
asset_grid_layout_select_and_custom :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	// Keep helper calls explicit for readable diff.
	make_grid(&gui, 90, 300, 200, 0, 4, {})
	testing.expect(t, gui.dirty, "remeasure requested")
	make_grid(&gui, 90, 300, 200, 0, 4, {})
	testing.expect(t, !gui.dirty, "settles")
	testutil.click(&gui, item_id(90, 1))
	make_grid(&gui, 90, 300, 200, 0, 4, {})
	testing.expect(t, testutil.has(&gui, item_id(90, 1)), "rebuilt")

	for c in ([]struct{
		id: u64,
		w, gap: f32,
		cols: int,
		pad: bf.Insets,
		b: int,
		wrap: bool,
		msg: string,
	}{
		{90, 480, 4, 0, {}, 4, false, "5 cols"},
		{90, 60, 4, 0, {}, 1, true, "1 col clamp"},
		{92, 340, 4, 0, bf.xy(20, 10), 2, false, "padding fits 3"},
	}) {
		make_grid(&gui, c.id, c.w, 200, c.cols, c.gap, c.pad)
		make_grid(&gui, c.id, c.w, 200, c.cols, c.gap, c.pad)
		if c.wrap do below(t, &gui, c.id, 0, c.b, c.msg)
		else do same_row(t, &gui, c.id, 0, c.b, c.msg)
	}

	// custom render/count/select
	Custom :: struct {
		rendered, last_idx: int,
		selected: [5]bool,
	}
	c := Custom{last_idx = -1}
	asset_grid(test_page(&gui, 300, 180), core.dark_theme(), 95, {
		count = len(c.selected),
		selected = c.selected[:],
		columns = 3,
		tile = 60,
		height = 140,
		render = proc(cell: bf.Element, index: int, user: rawptr) {
			(cast(^Custom)user).rendered += 1
			bf.label(cell, "tile")
		},
		on_select = proc(user: rawptr, index: int, selected: bool) {
			x := cast(^Custom)user
			x.last_idx = index
		},
		user = &c,
	})
	bf.finish(&gui)
	testing.expect_value(t, c.rendered, 5)
	testutil.click(&gui, item_id(95, 2))
	testing.expect(t, c.selected[2] && c.last_idx == 2, "custom select")
	asset_grid(test_page(&gui, 300, 180), core.dark_theme(), 96, {count = 5, columns = 3, tile = 60, height = 140})
	bf.finish(&gui)

	// disabled/re-enable
	D :: struct {
		selects, btn_clicks, style_clicks, style_events: int,
		selected: [4]bool,
	}
	d := D{}
	build_d :: proc(gui: ^bf.UI, id: u64, d: ^D, grid_disabled: bool) {
		page := test_page(gui, 400, 260)
		render := proc(cell: bf.Element, index: int, user: rawptr) {
			x := cast(^D)user
			bf.button(cell, bf.sub(u64(300), "btn", u64(index)), "Open", {
				height = 20, user = x,
				on_click = proc(user: rawptr, _: u64) { (cast(^D)user).btn_clicks += 1 },
			})
		}
		asset_grid(page, core.dark_theme(), id, {
			count = 4, selected = d.selected[:], columns = 2, tile = 80, height = 200, render = render, user = d,
			on_select = proc(user: rawptr, _: int, _: bool) { (cast(^D)user).selects += 1 },
			style = {
				disabled = grid_disabled, focusable = true, user = d,
				on_click = proc(user: rawptr, _: u64) { (cast(^D)user).style_clicks += 1 },
				on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
					if ev.kind == .Key_Down && ev.key == .X {
						(cast(^D)user).style_events += 1
						return true
					}
					return false
				},
			},
		})
		bf.finish(gui)
	}
	tile_bot :: proc(gui: ^bf.UI, tile: u64) {
		b := testutil.rect_of(gui, tile)
		testutil.click_at(gui, b.x+b.w/2, b.y+b.h-10)
	}
	id := u64(300)
	tile0 := item_id(id, 0)
	btn1 := bf.sub(id, "btn", 1)
	build_d(&gui, id, &d, false)
	tile_bot(&gui, tile0)
	testutil.click(&gui, btn1)
	testing.expect(t, d.selects == 1 && d.selected[0] && d.btn_clicks == 1 && bf.focused(&gui) == btn1, "enabled baseline")
	build_d(&gui, id, &d, true)
	focus_blocked := bf.focused(&gui) == 0 && !bf.focus(&gui, id) &&
		!bf.focus(&gui, tile0) && !bf.focus(&gui, btn1)
	testing.expect(t, focus_blocked, "disabled focus blocked")
	tile_bot(&gui, tile0)
	testutil.click(&gui, btn1)
	gr := testutil.rect_of(&gui, id)
	testutil.click_at(&gui, gr.x+20, gr.y+gr.h-10)
	testutil.key(&gui, .Enter)
	testutil.key(&gui, .X)
	all_blocked := d.selects == 1 && d.btn_clicks == 1 && d.style_clicks == 0 && d.style_events == 0
	testing.expect(t, all_blocked, "disabled blocks all")
	build_d(&gui, id, &d, false)
	tile_bot(&gui, tile0)
	testing.expect(t, d.selects == 2 && !d.selected[0], "reenabled click")
	testutil.click(&gui, btn1)
	testutil.click_at(&gui, gr.x+20, gr.y+gr.h-10)
	testing.expect(t, d.btn_clicks == 2 && d.style_clicks == 1, "reenabled callbacks")

	// viewer zoom/pan/reset
	vstate := Image_Viewer_State{}
	build_viewer(&gui, 91, &vstate, 160, 300)
	bf.dispatch(&gui, {kind = .Scroll, x = 50, y = 40, dy = 1})
	testing.expect(t, vstate.zoom > 1 && vstate.pan_x < 0 && vstate.pan_y < 0, "wheel zoom")
	testutil.point(&gui, .Down, 50, 40)
	build_viewer(&gui, 91, &vstate, 160, 300)
	testutil.point(&gui, .Move, -300, -300)
	testing.expect(t, vstate.pan_x >= 100-vstate.zoom*160 && vstate.pan_x <= 0, "clamped")
	testutil.point(&gui, .Up, -300, -300)
	testutil.click_at(&gui, 50, 40)
	testutil.key(&gui, .Home)
	testing.expect(t, vstate.zoom == 1 && vstate.pan_x == 0 && vstate.pan_y == 0, "Home resets")

	// paint tracks zoom/pan
	Paint_Probe :: struct {
		calls: int,
		bounds: bf.Rect,
	}
	probe := Paint_Probe{}
	paint_fn := proc(c: bf.Canvas, user: rawptr) {
		p := cast(^Paint_Probe)user
		p.calls += 1
		p.bounds = c.bounds
	}
	st2 := Image_Viewer_State{}
	build_viewer(&gui, 95, &st2, 160, 120, image = 0, paint = paint_fn, user = &probe)
	testing.expect(t, probe.calls == 1 && probe.bounds == {0, 0, 160, 120}, "paint bounds")
	bf.dispatch(&gui, {kind = .Scroll, x = 50, y = 40, dy = 1})
	build_viewer(&gui, 95, &st2, 160, 120, image = 0, paint = paint_fn, user = &probe)
	pan_ok := probe.calls == 2 && testutil.near(probe.bounds.x, st2.pan_x) &&
		testutil.near(probe.bounds.y, st2.pan_y) && testutil.near(probe.bounds.w, 160*st2.zoom)
	testing.expect(t, pan_ok, "paint tracks pan and zoom")

	// reset keeps natural dims
	st := Image_Viewer_State{zoom = 2, pan_x = -3, pan_y = -4}
	bounds: bf.Rect
	for i in 0..<2 {
		build_viewer(&gui, 85, &st, 40, 70, image = 0, user = &bounds,
			paint = proc(c: bf.Canvas, user: rawptr) { (cast(^bf.Rect)user)^ = c.bounds })
		if i == 0 {
			testutil.click_at(&gui, 10, 10)
			testutil.key(&gui, .Home)
		}
	}
	testing.expect(t, st.zoom == 1 && st.pan_x == 0 && st.pan_y == 0)
	testing.expect_value(t, bounds, bf.Rect{0, 0, 40, 70})

	// reorder move + invalid cancels
	Reorder :: struct {
		gui: bf.UI,
		calls, from, to: int,
	}
	rr := Reorder{gui = testutil.test_ui(t), from = -1, to = -1}
	defer bf.destroy(&rr.gui)
	frame :: proc(r: ^Reorder, count: int, revision: u64 = 0) {
		reorderable_list(test_page(&r.gui, 240, 160), core.dark_theme(), 93, {
			count = count, row_height = 28, height = 140, user = r, revision = revision,
			render = proc(row: bf.Element, i: int, _: rawptr) { if i == 0 do bf.button(row, 94, "Child", {height = 24}) },
			move = proc(user: rawptr, from, to: int) {
				s := cast(^Reorder)user
				s.calls += 1
				s.from, s.to = from, to
			},
		})
		bf.finish(&r.gui)
	}
	frame(&rr, 5)
	testutil.point(&rr.gui, .Move, 80, 42)
	testutil.point(&rr.gui, .Down, 80, 42)
	frame(&rr, 5)
	testutil.point(&rr.gui, .Move, 80, 98)
	testutil.point(&rr.gui, .Up, 80, 98)
	testing.expect(t, rr.calls == 1 && rr.from == 1 && rr.to == 3, "reorder move")
	rr.calls, rr.from, rr.to = 0, -1, -1
	for i in 0..<3 {
		frame(&rr, 5)
		testutil.point(&rr.gui, .Down, 70, 14 if i == 0 else 126)
		switch i {
		case 0: testing.expect(t, bf.captured(&rr.gui, 94))
		case 1: frame(&rr, 2)
		case 2: testutil.key(&rr.gui, .Escape)
		}
		testutil.point(&rr.gui, .Move, 70, 42)
		testutil.point(&rr.gui, .Up, 70, 42)
		testing.expect_value(t, rr.calls, 0)
	}
	frame(&rr, 5)
	testutil.point(&rr.gui, .Down, 70, 126)
	testutil.point(&rr.gui, .Up, 70, 42, .Secondary)
	frame(&rr, 5)
	testutil.point(&rr.gui, .Move, 70, 42)
	testutil.point(&rr.gui, .Up, 70, 42)
	testutil.point(&rr.gui, .Up, 70, 42)
	testing.expect(t, rr.calls == 1 && rr.from == 4 && rr.to == 1, "release after secondary up")

	// pan rules
	pan_step :: proc(gui: ^bf.UI, st: ^Image_Viewer_State, kind: input.Kind, x: f32, btn: bf.Button = .Primary) {
		testutil.point(gui, kind, x, 40, btn)
		build_viewer(gui, 96, st, 160, 120)
	}
	stp := Image_Viewer_State{}
	build_viewer(&gui, 96, &stp, 160, 120)
	pan_step(&gui, &stp, .Down, 50, .Secondary)
	pan_step(&gui, &stp, .Move, 30)
	testing.expect(t, stp.pan_x == 0 && !stp.dragging, "secondary press ignored")
	pan_step(&gui, &stp, .Down, 50)
	for x in ([]f32{40, 35}) do pan_step(&gui, &stp, .Move, x)
	testing.expect_value(t, stp.pan_x, f32(-15))
	pan_step(&gui, &stp, .Up, 50, .Secondary)
	pan_step(&gui, &stp, .Move, 25)
	testing.expect_value(t, stp.pan_x, f32(-25))
	pan_step(&gui, &stp, .Up, 25)
	stp = Image_Viewer_State{}
	build_viewer(&gui, 96, &stp, 160, 120)
	pan_step(&gui, &stp, .Down, 50)
	bf.dispatch(&gui, {kind = .Blur})
	pan_step(&gui, &stp, .Move, 30)
	testing.expect(t, stp.pan_x == 0 && !stp.dragging, "blur ends pan")
}
