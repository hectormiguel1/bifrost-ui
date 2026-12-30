#+build !js
package workspace

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
make_grid :: proc(gui: ^bf.UI, id: u64, panel_w, panel_h: f32, cols: int, gap: f32, pad: bf.Insets) {
	imgs := [?]u32{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20,
		21, 22, 23, 24, 25, 26, 27, 28, 29, 30}
	page := test_page(gui, 1200, 600)
	panel := bf.div(page, {width = panel_w, height = panel_h, align = .Stretch})
	asset_grid(panel, core.dark_theme(), id, {
		images = imgs[:], columns = cols, tile = 80, gap = gap, height = 170, style = {padding = pad},
	})
	bf.finish(gui)
}

@(test)
asset_grid_layout_select_and_custom :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	// auto layout/virtualize/select
	make_grid(&gui, 90, 300, 200, 0, 4, {})
	testing.expect(t, gui.dirty, "remeasure requested")
	make_grid(&gui, 90, 300, 200, 0, 4, {})
	testing.expect(t, !gui.dirty, "settles")
	shown := 0
	for i in 0..<30 do if testutil.has(&gui, bf.sub(u64(90), core.Part.Item, u64(i))) do shown += 1
	testing.expect(t, shown < 30 && shown >= 9, "virtualized")
	r0 := testutil.rect_of(&gui, bf.sub(u64(90), core.Part.Item, 0))
	testing.expect(t, r0.y == testutil.rect_of(&gui, bf.sub(u64(90), core.Part.Item, 2)).y, "3 cols")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(u64(90), core.Part.Item, 3)).y > r0.y, "wraps")
	testutil.click(&gui, bf.sub(u64(90), core.Part.Item, 1))
	make_grid(&gui, 90, 300, 200, 0, 4, {})
	// selection is internal to kept state; click path exercised. rebuild keeps layout.
	testing.expect(t, testutil.has(&gui, bf.sub(u64(90), core.Part.Item, 1)), "rebuilt")

	make_grid(&gui, 90, 480, 200, 0, 4, {})
	make_grid(&gui, 90, 480, 200, 0, 4, {})
	r4 := testutil.rect_of(&gui, bf.sub(u64(90), core.Part.Item, 4))
	r0 = testutil.rect_of(&gui, bf.sub(u64(90), core.Part.Item, 0))
	testing.expect(t, r4.y == r0.y, "5 cols")
	make_grid(&gui, 90, 60, 200, 0, 4, {})
	make_grid(&gui, 90, 60, 200, 0, 4, {})
	r1 := testutil.rect_of(&gui, bf.sub(u64(90), core.Part.Item, 1))
	r0 = testutil.rect_of(&gui, bf.sub(u64(90), core.Part.Item, 0))
	testing.expect(t, r1.y > r0.y, "1 col clamp")

	make_grid(&gui, 91, 300, 200, 2, 4, {})
	testing.expect(t, !gui.dirty, "explicit cols no notify")
	r2 := testutil.rect_of(&gui, bf.sub(u64(91), core.Part.Item, 2))
	r0 = testutil.rect_of(&gui, bf.sub(u64(91), core.Part.Item, 0))
	testing.expect(t, r2.y > r0.y, "explicit 2")
	make_grid(&gui, 91, 600, 200, 2, 4, {})
	testing.expect(t, !gui.dirty, "explicit after resize")

	make_grid(&gui, 92, 340, 200, 0, 4, bf.xy(20, 10))
	make_grid(&gui, 92, 340, 200, 0, 4, bf.xy(20, 10))
	r0 = testutil.rect_of(&gui, bf.sub(u64(92), core.Part.Item, 0))
	r2 = testutil.rect_of(&gui, bf.sub(u64(92), core.Part.Item, 2))
	r3 := testutil.rect_of(&gui, bf.sub(u64(92), core.Part.Item, 3))
	testing.expect(t, r2.y == r0.y, "padding fits 3")
	testing.expect(t, r3.y > r0.y, "padding blocks 4th")
	make_grid(&gui, 93, 300, 200, 0, 32, {})
	make_grid(&gui, 93, 300, 200, 0, 32, {})
	r0 = testutil.rect_of(&gui, bf.sub(u64(93), core.Part.Item, 0))
	r2 = testutil.rect_of(&gui, bf.sub(u64(93), core.Part.Item, 2))
	testing.expect(t, r2.y > r0.y, "wide gap wraps")
	make_grid(&gui, 93, 300, 200, 0, 16, {})
	r0 = testutil.rect_of(&gui, bf.sub(u64(93), core.Part.Item, 0))
	r2 = testutil.rect_of(&gui, bf.sub(u64(93), core.Part.Item, 2))
	testing.expect(t, r2.y == r0.y, "small gap fits 3")
	imgs := [?]u32{1, 2, 3}
	asset_grid(test_page(&gui, 0, 200), core.dark_theme(), 94, {images = imgs[:], tile = 80, height = 170})
	bf.finish(&gui)
	r0 = testutil.rect_of(&gui, bf.sub(u64(94), core.Part.Item, 0))
	r1 = testutil.rect_of(&gui, bf.sub(u64(94), core.Part.Item, 1))
	testing.expect(t, r1.y > r0.y, "unknown width => 1 col")

	// custom render/count/select
	Custom :: struct {
		rendered, last_idx: int,
		last_sel: bool,
		selected: [5]bool,
	}
	c := Custom{last_idx = -1}
	render2 := proc(cell: bf.Element, index: int, user: rawptr) {
		x := cast(^Custom)user
		x.rendered += 1
		bf.label(cell, "tile")
	}
	on_select2 := proc(user: rawptr, index: int, selected: bool) {
		x := cast(^Custom)user
		x.last_idx, x.last_sel = index, selected
	}
	asset_grid(test_page(&gui, 300, 180), core.dark_theme(), 95, {
		count = len(c.selected),
		selected = c.selected[:],
		columns = 3,
		tile = 60,
		height = 140,
		render = render2,
		on_select = on_select2,
		user = &c,
	})
	bf.finish(&gui)
	testing.expect_value(t, c.rendered, 5)
	testutil.click(&gui, bf.sub(u64(95), core.Part.Item, 2))
	testing.expect(t, c.selected[2] && c.last_idx == 2 && c.last_sel, "custom select")
	asset_grid(test_page(&gui, 300, 180), core.dark_theme(), 96, {count = 5, columns = 3, tile = 60, height = 140})
	bf.finish(&gui)
	testing.expect(t, !testutil.has(&gui, bf.sub(u64(96), core.Part.Item, 0)), "count ignored without images")
	// style merge + callbacks + clamps
	// style merge + callbacks + clamps
	Probe :: struct {
		clicks, events, paints, selects: int,
		last_id: u64,
		last_idx: int,
		last_sel: bool,
		selected: [4]bool,
	}
	p := Probe{last_idx = -1}
	style := bf.Style{
		id = 99999,
		bg = bf.rgb(0x112233),
		fg = bf.rgb(0xDDEEFF),
		hover = bf.rgb(0x223344),
		pressed = bf.rgb(0x001122),
		border = bf.rgb(0x445566),
		focus = bf.rgb(0x778899),
		border_width = 3,
		radius = 9,
		padding = bf.Insets{left = 10, top = 8, right = 12, bottom = 6},
		min_width = 120,
		max_width = 340,
		height = 200,
		font_size = 15,
		bold = true,
		mono = true,
		text_align = .Center,
		backdrop_blur = 4,
		focusable = true,
		aux_buttons = true,
		user = &p,
		paint = proc(c: bf.Canvas, user: rawptr) { (cast(^Probe)user).paints += 1 },
		on_click = proc(user: rawptr, clicked: u64) {
			x := cast(^Probe)user
			x.clicks += 1
			x.last_id = clicked
		},
		on_event = proc(user: rawptr, target: u64, ev: bf.Event) -> bool {
			x := cast(^Probe)user
			if ev.kind == .Key_Down && ev.key == .R {
				x.events += 1
				x.last_id = target
				return true
			}
			return false
		},
	}
	render := proc(cell: bf.Element, index: int, user: rawptr) {
		bf.label(cell, "tile", {id = bf.sub(u64(200), "lbl", u64(index))})
	}
	on_select := proc(user: rawptr, index: int, selected: bool) {
		x := cast(^Probe)user
		x.selects += 1
		x.last_idx = index
		x.last_sel = selected
	}
	el := asset_grid(test_page(&gui, 400, 300), core.dark_theme(), 200, {
		count = 3,
		selected = p.selected[:],
		columns = 3,
		tile = 60,
		render = render,
		on_select = on_select,
		user = &p,
		style = style,
	})
	bf.finish(&gui)
	testing.expect(t, !testutil.has(&gui, 99999) && testutil.has(&gui, 200), "internal id wins")
	s := gui.items[el.index].style
	colors_ok := s.bg == style.bg && s.fg == style.fg && s.hover == style.hover &&
		s.pressed == style.pressed && s.border == style.border && s.focus == style.focus
	testing.expect(t, colors_ok, "colors")
	box_ok := s.border_width == 3 && s.radius == 9 && s.padding == style.padding &&
		s.min_width == 120 && s.max_width == 340 && s.height == 200
	testing.expect(t, box_ok, "box")
	flags_ok := s.font_size == 15 && s.bold && s.mono && s.text_align == .Center &&
		s.backdrop_blur == 4 && s.focusable && s.aux_buttons && p.paints == 1
	testing.expect(t, flags_ok, "text/flags/paint")
	testutil.click(&gui, bf.sub(u64(200), core.Part.Item, 1))
	testing.expect(t, p.selects == 1 && p.last_idx == 1 && p.last_sel && p.selected[1] && p.clicks == 0, "select")
	r := testutil.rect_of(&gui, 200)
	testutil.click_at(&gui, r.x+20, r.y+r.h-20)
	testing.expect(t, p.clicks == 1 && p.last_id == 200, "bg click")
	testing.expect(t, bf.focus(&gui, 200))
	testutil.key(&gui, .R)
	testing.expect(t, p.events == 1 && p.last_id == 200, "event")
	el2 := asset_grid(test_page(&gui, 400, 300), core.dark_theme(), 201, {
		count = 1, tile = 40, height = 80, style = {radius = core.SQUARE, border_width = core.NONE},
	})
	bf.finish(&gui)
	s2 := gui.items[el2.index].style
	testing.expect(t, s2.radius == 0 && s2.border_width == 0, "clamps")

	// disabled/re-enable
	D :: struct {
		selects, btn_clicks, aux_events, style_clicks, style_events, behind_hits: int,
		selected: [4]bool,
	}
	d := D{}
	build_d :: proc(gui: ^bf.UI, id: u64, d: ^D, grid_disabled, parent_disabled: bool) {
		page := test_page(gui, 400, 260)
		stack := bf.div(page, {width = 360, height = 220, gap = -220})
		bf.div(stack, {
			id = bf.sub(id, "behind"),
			width = 360,
			height = 220,
			user = d,
			on_click = proc(user: rawptr, _: u64) { (cast(^D)user).behind_hits += 1 },
		})
		holder := bf.div(stack, {width = 360, height = 220, align = .Stretch, disabled = parent_disabled})
		render := proc(cell: bf.Element, index: int, user: rawptr) {
			x := cast(^D)user
			bf.button(cell, bf.sub(u64(300), "btn", u64(index)), "Open", {
				height = 20,
				user = x,
				on_click = proc(user: rawptr, _: u64) { (cast(^D)user).btn_clicks += 1 },
			})
			bf.div(cell, {
				id = bf.sub(u64(300), "aux", u64(index)),
				height = 16,
				focusable = true,
				aux_buttons = true,
				user = x,
				on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
					if ev.kind == .Down && ev.button == .Secondary {
						(cast(^D)user).aux_events += 1
						return true
					}
					return false
				},
			})
		}
		asset_grid(holder, core.dark_theme(), id, {
			count = 4,
			selected = d.selected[:],
			columns = 2,
			tile = 80,
			height = 200,
			render = render,
			user = d,
			on_select = proc(user: rawptr, index: int, _: bool) { (cast(^D)user).selects += 1 },
			style = {
				disabled = grid_disabled,
				focusable = true,
				aux_buttons = true,
				user = d,
				on_click = proc(user: rawptr, _: u64) { (cast(^D)user).style_clicks += 1 },
				on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
					if ev.kind == .Down && ev.button == .Secondary || ev.kind == .Key_Down && ev.key == .X {
						(cast(^D)user).style_events += 1
						return true
					}
					return false
				},
			},
		})
		bf.finish(gui)
	}
	id := u64(300)
	tile0 := bf.sub(id, core.Part.Item, 0)
	tile1 := bf.sub(id, core.Part.Item, 1)
	btn1 := bf.sub(u64(300), "btn", 1)
	aux1 := bf.sub(u64(300), "aux", 1)
	build_d(&gui, id, &d, false, false)
	t0 := testutil.rect_of(&gui, tile0)
	testutil.click_at(&gui, t0.x+t0.w/2, t0.y+t0.h-10)
	testutil.click(&gui, btn1)
	testing.expect(t, d.selects == 1 && d.selected[0] && d.btn_clicks == 1 && bf.focused(&gui) == btn1, "enabled baseline")
	build_d(&gui, id, &d, true, false)
	focus_blocked := bf.focused(&gui) == 0 && !bf.focus(&gui, id) &&
		!bf.focus(&gui, tile0) && !bf.focus(&gui, btn1)
	testing.expect(t, focus_blocked, "disabled focus blocked")
	testutil.key(&gui, .Tab)
	t0 = testutil.rect_of(&gui, tile0)
	testutil.click_at(&gui, t0.x+t0.w/2, t0.y+t0.h-10)
	testutil.click(&gui, btn1)
	ar := testutil.rect_of(&gui, aux1)
	testutil.point(&gui, .Move, ar.x+ar.w/2, ar.y+ar.h/2)
	testutil.point(&gui, .Down, ar.x+ar.w/2, ar.y+ar.h/2, .Secondary)
	testutil.point(&gui, .Up, ar.x+ar.w/2, ar.y+ar.h/2, .Secondary)
	gr := testutil.rect_of(&gui, id)
	testutil.click_at(&gui, gr.x+20, gr.y+gr.h-10)
	testutil.point(&gui, .Down, gr.x+20, gr.y+gr.h-10, .Secondary)
	testutil.point(&gui, .Up, gr.x+20, gr.y+gr.h-10, .Secondary)
	testutil.key(&gui, .Enter)
	testutil.key(&gui, .Space)
	testutil.key(&gui, .X)
	all_blocked := d.selects == 1 && d.btn_clicks == 1 && d.aux_events == 0 &&
		d.style_clicks == 0 && d.style_events == 0 && d.behind_hits == 0
	testing.expect(t, all_blocked, "disabled blocks all")
	build_d(&gui, id, &d, false, true)
	t1 := testutil.rect_of(&gui, tile1)
	testutil.click_at(&gui, t1.x+t1.w/2, t1.y+t1.h-10)
	testutil.click(&gui, btn1)
	testutil.key(&gui, .Enter)
	testing.expect(t, !bf.focus(&gui, tile1) && d.selects == 1 && d.btn_clicks == 1, "parent-disabled blocks")
	build_d(&gui, id, &d, false, false)
	t0 = testutil.rect_of(&gui, tile0)
	testutil.click_at(&gui, t0.x+t0.w/2, t0.y+t0.h-10)
	testing.expect(t, d.selects == 2 && !d.selected[0], "reenabled click")
	testing.expect(t, bf.focus(&gui, tile1))
	testutil.key(&gui, .Enter)
	testing.expect(t, d.selects == 3 && d.selected[1], "reenabled key")
	testutil.click(&gui, btn1)
	testutil.click_at(&gui, gr.x+20, gr.y+gr.h-10)
	testing.expect(t, d.btn_clicks == 2 && d.style_clicks == 1, "reenabled callbacks")
	id_scroll := u64(301)
	imgs2 := [?]u32{1, 2, 3, 4, 5, 6, 7, 8}
	asset_grid(test_page(&gui, 240, 200), core.dark_theme(), id_scroll, {
		images = imgs2[:], columns = 1, tile = 80, height = 160, style = {disabled = true},
	})
	scroll_state, _ := bf.keep(&gui, bf.sub(id_scroll, core.Part.Body), core.View)
	bf.finish(&gui)
	sr := testutil.rect_of(&gui, id_scroll)
	bf.dispatch(&gui, {kind = .Scroll, x = sr.x+20, y = sr.y+20, dy = -3})
	testing.expect_value(t, scroll_state.scroll.y, f32(0))

	// viewer zoom/pan/reset + reorder
	// zoom/pan/reset
	vstate := Image_Viewer_State{}
	build := proc(gui: ^bf.UI, state: ^Image_Viewer_State, w, h: f32, disabled := false) {
		image_viewer(test_page(gui, 320, 200), core.dark_theme(), 91, {
			image = 1,
			width = w,
			height = h,
			state = state,
			style = {width = 100, height = 80, grow = 0, shrink = 0, disabled = disabled},
		})
		bf.finish(gui)
	}
	build(&gui, &vstate, 160, 300)
	bf.dispatch(&gui, {kind = .Scroll, x = 50, y = 40, dy = 1})
	testing.expect(t, vstate.zoom > 1 && vstate.pan_x < 0 && vstate.pan_y < 0, "wheel zoom")
	testutil.point(&gui, .Down, 50, 40)
	build(&gui, &vstate, 160, 300)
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
	paint_fn := proc(c: bf.Canvas, user: rawptr) { p := cast(^Paint_Probe)user; p.calls += 1; p.bounds = c.bounds }
	st2 := Image_Viewer_State{}
	image_viewer(test_page(&gui, 100, 80), core.dark_theme(), 95, {
		width = 160,
		height = 120,
		state = &st2,
		user = &probe,
		paint = paint_fn,
		style = {width = 100, height = 80, grow = 0, shrink = 0},
	})
	bf.finish(&gui)
	testing.expect(t, probe.calls == 1 && probe.bounds == {0, 0, 160, 120}, "paint bounds")
	bf.dispatch(&gui, {kind = .Scroll, x = 50, y = 40, dy = 1})
	image_viewer(test_page(&gui, 100, 80), core.dark_theme(), 95, {
		width = 160,
		height = 120,
		state = &st2,
		user = &probe,
		paint = paint_fn,
		style = {width = 100, height = 80, grow = 0, shrink = 0},
	})
	bf.finish(&gui)
	pan_ok := probe.calls == 2 && testutil.near(probe.bounds.x, st2.pan_x) &&
		testutil.near(probe.bounds.y, st2.pan_y)
	testing.expect(t, pan_ok, "paint tracks pan")
	zoom_ok := testutil.near(probe.bounds.w, 160*st2.zoom) && testutil.near(probe.bounds.h, 120*st2.zoom)
	testing.expect(t, zoom_ok, "paint tracks zoom")

	// reset keeps natural dims
	for size in ([][2]f32{{40, 70}, {120, 300}, {0, 40}}) {
		st := Image_Viewer_State{zoom = 2, pan_x = -3, pan_y = -4}
		bounds: bf.Rect
		for i in 0..<2 {
			image_viewer(test_page(&gui, 100, 80), core.dark_theme(), 85, {
				width = size.x,
				height = size.y,
				state = &st,
				user = &bounds,
				paint = proc(c: bf.Canvas, user: rawptr) { (cast(^bf.Rect)user)^ = c.bounds },
			})
			bf.finish(&gui)
			if i == 0 { testutil.click_at(&gui, 10, 10); testutil.key(&gui, .Home) }
		}
		testing.expect(t, st.zoom == 1 && st.pan_x == 0 && st.pan_y == 0)
		want := size.x > 0 && size.y > 0 ? bf.Rect{0, 0, size.x, size.y} : bf.Rect{}
		testing.expect_value(t, bounds, want)
	}

	// reorder move + invalid cancels
	Reorder :: struct {
		gui: bf.UI,
		calls, from, to: int,
	}
	rr: Reorder = Reorder{gui = testutil.test_ui(t), from = -1, to = -1}
	defer bf.destroy(&rr.gui)
	frame :: proc(r: ^Reorder, count: int, revision: u64 = 0) {
		reorderable_list(test_page(&r.gui, 240, 160), core.dark_theme(), 93, {
			count = count,
			row_height = 28,
			height = 140,
			user = r,
			revision = revision,
			render = proc(row: bf.Element, i: int, _: rawptr) { if i == 0 do bf.button(row, 94, "Child", {height = 24}) },
			move = proc(user: rawptr, from, to: int) { s := cast(^Reorder)user; s.calls += 1; s.from, s.to = from, to },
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
	for i in 0..<7 {
		frame(&rr, 5)
		testutil.point(&rr.gui, .Down, 70, 14 if i == 0 else 126)
		switch i {
		case 0: testing.expect(t, bf.captured(&rr.gui, 94))
		case 1: frame(&rr, 2)
		case 2: frame(&rr, 0)
		case 3: frame(&rr, 5, 1)
		case 4: testutil.key(&rr.gui, .Escape)
		case 5: bf.dispatch(&rr.gui, {kind = .Blur})
		case 6: testutil.point(&rr.gui, .Down, 70, 14)
		}
		testutil.point(&rr.gui, .Move, 70, 42)
		testutil.point(&rr.gui, .Up, 70, 42)
		testing.expect_value(t, rr.calls, 0)
	}
	frame(&rr, 5)
	testutil.point(&rr.gui, .Down, 70, 126, .Secondary)
	testutil.point(&rr.gui, .Move, 70, 42)
	testutil.point(&rr.gui, .Up, 70, 42, .Secondary)
	testing.expect_value(t, rr.calls, 0)
	testutil.point(&rr.gui, .Down, 70, 126)
	testutil.point(&rr.gui, .Up, 70, 42, .Secondary)
	frame(&rr, 5)
	testutil.point(&rr.gui, .Move, 70, 42)
	testutil.point(&rr.gui, .Up, 70, 42)
	testutil.point(&rr.gui, .Up, 70, 42)
	testing.expect(t, rr.calls == 1 && rr.from == 4 && rr.to == 1, "release after secondary up")
	// pan rules
	stp := Image_Viewer_State{}
	build_pan := proc(gui: ^bf.UI, st: ^Image_Viewer_State, disabled := false) {
		image_viewer(test_page(gui, 100, 80), core.dark_theme(), 96, {
			image = 1,
			width = 160,
			height = 120,
			state = st,
			style = {width = 100, height = 80, grow = 0, shrink = 0, disabled = disabled},
		})
		bf.finish(gui)
	}
	build_pan(&gui, &stp)
	testutil.point(&gui, .Down, 50, 40, .Secondary)
	build_pan(&gui, &stp)
	testutil.point(&gui, .Move, 30, 40)
	build_pan(&gui, &stp)
	testing.expect(t, stp.pan_x == 0 && !stp.dragging, "secondary press ignored")
	testutil.point(&gui, .Down, 50, 40)
	build_pan(&gui, &stp)
	testutil.point(&gui, .Move, 40, 40)
	build_pan(&gui, &stp)
	testutil.point(&gui, .Move, 35, 40)
	build_pan(&gui, &stp)
	testing.expect_value(t, stp.pan_x, f32(-15))
	testutil.point(&gui, .Up, 50, 40, .Secondary)
	build_pan(&gui, &stp)
	testutil.point(&gui, .Move, 25, 40)
	build_pan(&gui, &stp)
	testing.expect_value(t, stp.pan_x, f32(-25))
	testutil.point(&gui, .Up, 25, 40)
	build_pan(&gui, &stp)
	testutil.point(&gui, .Move, 10, 40)
	build_pan(&gui, &stp)
	testing.expect_value(t, stp.pan_x, f32(-25))
	stp = Image_Viewer_State{}
	build_pan(&gui, &stp)
	testutil.point(&gui, .Down, 50, 40)
	build_pan(&gui, &stp)
	bf.dispatch(&gui, {kind = .Blur})
	testutil.point(&gui, .Move, 30, 40)
	build_pan(&gui, &stp)
	testing.expect(t, stp.pan_x == 0 && !stp.dragging, "blur ends pan")
	testutil.point(&gui, .Down, 20, 40)
	build_pan(&gui, &stp)
	testutil.point(&gui, .Move, 10, 40)
	build_pan(&gui, &stp)
	testing.expect_value(t, stp.pan_x, f32(-10))
	testutil.point(&gui, .Down, 50, 40)
	build_pan(&gui, &stp)
	testutil.key(&gui, .Escape)
	testutil.point(&gui, .Move, 30, 40)
	build_pan(&gui, &stp)
	testing.expect(t, stp.pan_x == -10 && !stp.dragging, "escape ends pan")
	testutil.point(&gui, .Down, 50, 40)
	build_pan(&gui, &stp, true)
	testutil.point(&gui, .Move, 30, 40)
	build_pan(&gui, &stp, true)
	testing.expect(t, !stp.dragging, "disabled drops drag")
	build_pan(&gui, &stp, false)
	testutil.point(&gui, .Move, 40, 40)
	build_pan(&gui, &stp, false)
	testing.expect_value(t, stp.pan_x, f32(-10))
}
