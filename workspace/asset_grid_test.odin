#+build !js
package workspace

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
Grid_Style_Probe :: struct {
	clicks:     int,
	events:     int,
	paints:     int,
	selects:    int,
	last_id:    u64,
	last_idx:   int,
	last_sel:   bool,
	selected:   [6]bool,
}

@(test)
asset_grid_style_overrides_and_callbacks_preserve_user_semantics :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	id := u64(200)
	probe := Grid_Style_Probe{last_idx = -1}
	bg := bf.rgb(0x112233)
	fg := bf.rgb(0xDDEEFF)
	hover := bf.rgb(0x223344)
	pressed := bf.rgb(0x001122)
	border := bf.rgb(0x445566)
	focus := bf.rgb(0x778899)
	pad := bf.Insets{left = 10, top = 8, right = 12, bottom = 6}

	style := bf.Style{
		id            = 99999,
		bg            = bg,
		fg            = fg,
		hover         = hover,
		pressed       = pressed,
		border        = border,
		focus         = focus,
		border_width  = 3,
		radius        = 9,
		padding       = pad,
		min_width     = 120,
		max_width     = 340,
		height        = 200,
		font_size     = 15,
		bold          = true,
		mono          = true,
		text_align    = .Center,
		backdrop_blur = 4,
		focusable     = true,
		aux_buttons   = true,
		user          = &probe,
		paint         = proc(c: bf.Canvas, user: rawptr) {
			p := cast(^Grid_Style_Probe)user
			p.paints += 1
		},
		on_click      = proc(user: rawptr, clicked: u64) {
			p := cast(^Grid_Style_Probe)user
			p.clicks += 1
			p.last_id = clicked
		},
		on_event      = proc(user: rawptr, target: u64, ev: bf.Event) -> bool {
			p := cast(^Grid_Style_Probe)user
			if ev.kind == .Key_Down && ev.key == .R {
				p.events += 1
				p.last_id = target
				return true
			}
			return false
		},
	}

	render := proc(cell: bf.Element, index: int, user: rawptr) {
		bf.label(cell, "tile", {id = bf.sub(200, "lbl", u64(index))})
	}
	on_select := proc(user: rawptr, index: int, selected: bool) {
		p := cast(^Grid_Style_Probe)user
		p.selects += 1
		p.last_idx = index
		p.last_sel = selected
	}

	el := asset_grid(test_page(&gui, 400, 300), th, id, {
		count     = 3,
		selected  = probe.selected[:],
		columns   = 3,
		tile      = 60,
		render    = render,
		on_select = on_select,
		user      = &probe,
		style     = style,
	})
	bf.finish(&gui)

	testing.expect(t, !testutil.has(&gui, 99999), "internal id wins over style.id")
	testing.expect(t, testutil.has(&gui, id), "grid uses caller id")
	testing.expect(t, testutil.has(&gui, bf.sub(id, core.Part.Item, 0)), "tile keeps internal item id")
	s := gui.items[el.index].style
	testing.expect_value(t, s.bg, bg)
	testing.expect_value(t, s.fg, fg)
	testing.expect_value(t, s.hover, hover)
	testing.expect_value(t, s.pressed, pressed)
	testing.expect_value(t, s.border, border)
	testing.expect_value(t, s.focus, focus)
	testing.expect_value(t, s.border_width, f32(3))
	testing.expect_value(t, s.radius, f32(9))
	testing.expect_value(t, s.padding, pad)
	testing.expect_value(t, s.min_width, f32(120))
	testing.expect_value(t, s.max_width, f32(340))
	testing.expect_value(t, s.height, f32(200))
	testing.expect_value(t, s.font_size, f32(15))
	testing.expect(t, s.bold && s.mono && s.text_align == .Center && s.backdrop_blur == 4, "text and blur overrides kept")
	testing.expect(t, s.focusable && s.aux_buttons, "interaction flags kept")
	testing.expect_value(t, probe.paints, 1)

	lbl := bf.sub(id, "lbl", 0)
	testing.expect_value(t, gui.items[gui.indices[lbl]].style.fg, fg)

	// Tile click routes to on_select with grid user, not style.on_click.
	testutil.click(&gui, bf.sub(id, core.Part.Item, 1))
	testing.expect(t, probe.selects == 1 && probe.last_idx == 1 && probe.last_sel && probe.selected[1], "tile click selects")
	testing.expect_value(t, probe.clicks, 0)

	// Clicking empty space below the row hits the grid style.on_click with caller user.
	r := testutil.rect_of(&gui, id)
	testutil.click_at(&gui, r.x + 20, r.y + r.h - 20)
	testing.expect(t, probe.clicks == 1 && probe.last_id == id, "background click invokes style.on_click with caller user")

	// Unhandled key bubbles to style.on_event with caller user.
	testing.expect(t, bf.focus(&gui, id), "grid is focusable when style.focusable is set")
	testutil.key(&gui, .R)
	testing.expect(t, probe.events == 1 && probe.last_id == id, "style.on_event receives caller user")

	// core.SQUARE and core.NONE clamp to zero.
	el2 := asset_grid(test_page(&gui, 400, 300), th, id + 1, {
		count  = 1,
		tile   = 40,
		height = 80,
		style  = {radius = core.SQUARE, border_width = core.NONE},
	})
	bf.finish(&gui)
	s2 := gui.items[el2.index].style
	testing.expect(t, s2.radius == 0 && s2.border_width == 0, "SQUARE and NONE clamp to zero")
}

@(private = "file")
Grid_Disable_Probe :: struct {
	selects:      int,
	btn_clicks:   int,
	aux_events:   int,
	style_clicks: int,
	style_events: int,
	behind_hits:  int,
	selected:     [4]bool,
}

@(private = "file")
build_disable_grid :: proc(gui: ^bf.UI, id: u64, p: ^Grid_Disable_Probe, grid_disabled, parent_disabled: bool) {
	page := test_page(gui, 400, 260)
	stack := bf.div(page, {width = 360, height = 220, gap = -220})
	bf.div(stack, {
		id       = bf.sub(id, "behind"),
		width    = 360,
		height   = 220,
		user     = p,
		on_click = proc(user: rawptr, _: u64) { (cast(^Grid_Disable_Probe)user).behind_hits += 1 },
	})
	holder := bf.div(stack, {width = 360, height = 220, align = .Stretch, disabled = parent_disabled})
	render := proc(cell: bf.Element, index: int, user: rawptr) {
		p := cast(^Grid_Disable_Probe)user
		bf.button(cell, bf.sub(300, "btn", u64(index)), "Open", {
			height   = 20,
			user     = p,
			on_click = proc(user: rawptr, _: u64) { (cast(^Grid_Disable_Probe)user).btn_clicks += 1 },
		})
		bf.div(cell, {
			id          = bf.sub(300, "aux", u64(index)),
			height      = 16,
			focusable   = true,
			aux_buttons = true,
			user        = p,
			on_event    = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
				if ev.kind == .Down && ev.button == .Secondary {
					(cast(^Grid_Disable_Probe)user).aux_events += 1
					return true
				}
				return false
			},
		})
	}
	asset_grid(holder, core.dark_theme(), id, {
		count     = 4,
		selected  = p.selected[:],
		columns   = 2,
		tile      = 80,
		height    = 200,
		render    = render,
		user      = p,
		on_select = proc(user: rawptr, index: int, _: bool) { (cast(^Grid_Disable_Probe)user).selects += 1 },
		style     = {
			disabled    = grid_disabled,
			focusable   = true,
			aux_buttons = true,
			user        = p,
			on_click    = proc(user: rawptr, _: u64) { (cast(^Grid_Disable_Probe)user).style_clicks += 1 },
			on_event    = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
				if ev.kind == .Down && ev.button == .Secondary || ev.kind == .Key_Down && ev.key == .X {
					(cast(^Grid_Disable_Probe)user).style_events += 1
					return true
				}
				return false
			},
		},
	})
	bf.finish(gui)
}

@(test)
asset_grid_disabled_blocks_input_and_reenables_once :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	id := u64(300)
	tile0 := bf.sub(id, core.Part.Item, 0)
	tile1 := bf.sub(id, core.Part.Item, 1)
	btn1 := bf.sub(id, "btn", 1)
	aux1 := bf.sub(id, "aux", 1)
	p := Grid_Disable_Probe{}

	// Enabled baseline. Click lower bare tile region so custom descendants do not intercept it.
	build_disable_grid(&gui, id, &p, false, false)
	t0 := testutil.rect_of(&gui, tile0)
	testutil.click_at(&gui, t0.x + t0.w / 2, t0.y + t0.h - 10)
	testutil.click(&gui, btn1)
	testing.expect(t, p.selects == 1 && p.selected[0] && p.btn_clicks == 1, "enabled grid and descendant handle clicks")
	testing.expect(t, bf.focused(&gui) == btn1, "custom descendant took focus")

	// Disable directly via style.disabled with the same id.
	build_disable_grid(&gui, id, &p, true, false)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	testing.expect(t, !bf.focus(&gui, id) && !bf.focus(&gui, tile0) && !bf.focus(&gui, btn1), "disabled grid rejects focus")
	testutil.key(&gui, .Tab)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	t0 = testutil.rect_of(&gui, tile0)
	testutil.click_at(&gui, t0.x + t0.w / 2, t0.y + t0.h - 10)
	testutil.click(&gui, btn1)
	ar := testutil.rect_of(&gui, aux1)
	testutil.point(&gui, .Move, ar.x + ar.w / 2, ar.y + ar.h / 2)
	testutil.point(&gui, .Down, ar.x + ar.w / 2, ar.y + ar.h / 2, .Secondary)
	testutil.point(&gui, .Up, ar.x + ar.w / 2, ar.y + ar.h / 2, .Secondary)
	gr := testutil.rect_of(&gui, id)
	testutil.click_at(&gui, gr.x + 20, gr.y + gr.h - 10)
	testutil.point(&gui, .Down, gr.x + 20, gr.y + gr.h - 10, .Secondary)
	testutil.point(&gui, .Up, gr.x + 20, gr.y + gr.h - 10, .Secondary)
	testutil.key(&gui, .Enter)
	testutil.key(&gui, .Space)
	testutil.key(&gui, .X)
	testing.expect(t, p.selects == 1 && p.selected[0], "disabled blocks tile pointer and keyboard")
	testing.expect(t, p.btn_clicks == 1 && p.aux_events == 0, "disabled blocks custom descendants")
	testing.expect(t, p.style_clicks == 0 && p.style_events == 0, "disabled blocks grid style callbacks")
	testing.expect_value(t, p.behind_hits, 0)

	// Disable via parent container with same id.
	build_disable_grid(&gui, id, &p, false, true)
	t1 := testutil.rect_of(&gui, tile1)
	testutil.click_at(&gui, t1.x + t1.w / 2, t1.y + t1.h - 10)
	testutil.click(&gui, btn1)
	testing.expect(t, !bf.focus(&gui, tile1), "parent-disabled blocks focus")
	testutil.key(&gui, .Enter)
	testing.expect(t, p.selects == 1 && !p.selected[1] && p.btn_clicks == 1, "parent-disabled blocks grid and descendant")

	// Reenable with the same id: every interaction fires exactly once.
	build_disable_grid(&gui, id, &p, false, false)
	t0 = testutil.rect_of(&gui, tile0)
	testutil.click_at(&gui, t0.x + t0.w / 2, t0.y + t0.h - 10)
	testing.expect(t, p.selects == 2 && !p.selected[0], "reenabled tile click fires once")
	testing.expect(t, bf.focus(&gui, tile1), "reenabled tile accepts focus")
	testutil.key(&gui, .Enter)
	testing.expect(t, p.selects == 3 && p.selected[1], "reenabled tile keyboard fires once")
	testutil.click(&gui, btn1)
	testing.expect_value(t, p.btn_clicks, 2)
	gr = testutil.rect_of(&gui, id)
	testutil.click_at(&gui, gr.x + 20, gr.y + gr.h - 10)
	testing.expect_value(t, p.style_clicks, 1)

	// Scroll wheel on a disabled scrollable grid does not move scroll.y.
	id_scroll := u64(301)
	imgs := [?]u32{1, 2, 3, 4, 5, 6, 7, 8}
	asset_grid(test_page(&gui, 240, 200), core.dark_theme(), id_scroll, {
		images  = imgs[:],
		columns = 1,
		tile    = 80,
		height  = 160,
		style   = {disabled = true},
	})
	state, _ := bf.keep(&gui, bf.sub(id_scroll, core.Part.Body), core.View)
	bf.finish(&gui)
	sr := testutil.rect_of(&gui, id_scroll)
	bf.dispatch(&gui, {kind = .Scroll, x = sr.x + 20, y = sr.y + 20, dy = -3})
	testing.expect_value(t, state.scroll.y, f32(0))
}

@(private = "file")
build_panel_grid :: proc(gui: ^bf.UI, id: u64, panel_w: f32, cols: int, gap: f32, pad: bf.Insets) {
	imgs := [?]u32{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30}
	page := test_page(gui, 1200, 600)
	panel := bf.div(page, {width = panel_w, height = 200, align = .Stretch})
	asset_grid(panel, core.dark_theme(), id, {
		images  = imgs[:],
		columns = cols,
		tile    = 80,
		gap     = gap,
		height  = 170,
		style   = {padding = pad},
	})
	bf.finish(gui)
}

@(test)
asset_grid_auto_columns_measure_and_resize :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	id := u64(400)

	// 300px panel inside a 1200px window: frame 1 measures and notifies, frame 2 settles at 3 columns.
	build_panel_grid(&gui, id, 300, 0, 4, {})
	testing.expect(t, gui.dirty, "first build in 300px panel requests rebuild after measuring width")
	build_panel_grid(&gui, id, 300, 0, 4, {})
	testing.expect(t, !gui.dirty, "measured width settles without looping")
	shown := 0
	for i in 0 ..< 30 do if testutil.has(&gui, bf.sub(id, core.Part.Item, u64(i))) do shown += 1
	testing.expect(t, shown < 30 && shown >= 9, "auto-column grid stays virtualized")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 0)).y == testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 2)).y, "300px panel fits 3 tiles per row")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 3)).y > testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 0)).y, "tile 3 wraps to row 1")

	// Resize panel to 480px: 5 columns after notified rebuild.
	build_panel_grid(&gui, id, 480, 0, 4, {})
	testing.expect(t, gui.dirty, "resize notifies")
	build_panel_grid(&gui, id, 480, 0, 4, {})
	testing.expect(t, !gui.dirty, "resized grid settles")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 0)).y == testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 4)).y, "480px panel fits 5 tiles per row")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 5)).y > testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 0)).y, "tile 5 wraps to row 1")

	// Resize panel narrower than one tile: clamps to 1 column.
	build_panel_grid(&gui, id, 60, 0, 4, {})
	testing.expect(t, gui.dirty, "narrow resize notifies")
	build_panel_grid(&gui, id, 60, 0, 4, {})
	testing.expect(t, !gui.dirty, "narrow grid settles")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 1)).y > testutil.rect_of(&gui, bf.sub(id, core.Part.Item, 0)).y, "narrow panel clamps to 1 column")

	// Explicit columns win and skip notify on resize.
	id2 := u64(401)
	build_panel_grid(&gui, id2, 300, 2, 4, {})
	testing.expect(t, !gui.dirty, "explicit columns do not request remeasure frame")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id2, core.Part.Item, 0)).y == testutil.rect_of(&gui, bf.sub(id2, core.Part.Item, 1)).y, "explicit 2 columns row 0")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id2, core.Part.Item, 2)).y > testutil.rect_of(&gui, bf.sub(id2, core.Part.Item, 0)).y, "explicit 2 columns wraps tile 2")
	build_panel_grid(&gui, id2, 600, 2, 4, {})
	testing.expect(t, !gui.dirty, "explicit columns skip notify on resize")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id2, core.Part.Item, 2)).y > testutil.rect_of(&gui, bf.sub(id2, core.Part.Item, 0)).y, "explicit 2 columns still wins after resize")
}

@(test)
asset_grid_padding_gaps_and_unknown_width :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)

	// 340px panel with 20px horizontal padding leaves 300px: 3 columns, not 4.
	id_pad := u64(500)
	build_panel_grid(&gui, id_pad, 340, 0, 4, bf.xy(20, 10))
	build_panel_grid(&gui, id_pad, 340, 0, 4, bf.xy(20, 10))
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id_pad, core.Part.Item, 0)).y == testutil.rect_of(&gui, bf.sub(id_pad, core.Part.Item, 2)).y, "padded width fits 3 tiles")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id_pad, core.Part.Item, 3)).y > testutil.rect_of(&gui, bf.sub(id_pad, core.Part.Item, 0)).y, "padding prevents 4th column")

	// Gap affects fit: 300px with tile 80 and gap 32 fits 2 columns; gap 16 fits 3.
	id_gap := u64(501)
	build_panel_grid(&gui, id_gap, 300, 0, 32, {})
	build_panel_grid(&gui, id_gap, 300, 0, 32, {})
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id_gap, core.Part.Item, 0)).y == testutil.rect_of(&gui, bf.sub(id_gap, core.Part.Item, 1)).y, "wide gap fits 2 tiles")
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id_gap, core.Part.Item, 2)).y > testutil.rect_of(&gui, bf.sub(id_gap, core.Part.Item, 0)).y, "wide gap wraps tile 2")
	build_panel_grid(&gui, id_gap, 300, 0, 16, {})
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id_gap, core.Part.Item, 0)).y == testutil.rect_of(&gui, bf.sub(id_gap, core.Part.Item, 2)).y, "smaller gap fits 3 tiles")

	// Unknown zero viewport width falls back safely to 1 column.
	id_zero := u64(502)
	imgs := [?]u32{1, 2, 3}
	asset_grid(test_page(&gui, 0, 200), core.dark_theme(), id_zero, {images = imgs[:], tile = 80, height = 170})
	bf.finish(&gui)
	testing.expect(t, testutil.rect_of(&gui, bf.sub(id_zero, core.Part.Item, 1)).y > testutil.rect_of(&gui, bf.sub(id_zero, core.Part.Item, 0)).y, "unknown width uses 1 column")
}
