#+build !js
package ui

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"
import "core"
import "overlays"

@(private = "file")
Dialog_Rig :: struct {
	gui:          bf.UI,
	open:         bool,
	o:            Sheet,
	body, footer: bf.Element,
	hits:         Hits,
}

// A page button, and a dialog with more body than any small window holds.
@(private = "file")
dialog_build :: proc(r: ^Dialog_Rig, w: f32 = 300, h: f32 = 260) {
	th := dark_theme()
	page := test_page(&r.gui, w, h)
	button(page, th, 1, "Open", style = {on_click = hit, user = &r.hits})
	visible: bool
	r.body, r.footer, visible = dialog(&r.gui, th, 2, &r.open, "Title", r.o, "Subtitle")
	if visible {
		for _ in 0 ..< 20 do bf.label(r.body, "line", {height = 30})
		button(r.footer, th, 3, "Cancel")
		button(r.footer, th, 4, "OK", .Filled)
	}
	bf.finish(&r.gui)
}

@(test)
dialog_shrinks_and_clips_in_a_small_window :: proc(t: ^testing.T) {
	r := Dialog_Rig{gui = test_ui(t), open = true}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	dialog_build(&r)
	// The card gives up its 480 and keeps the window's margin on every side.
	card, body, footer := rect_of(gui, 2), bf.bounds(r.body), bf.bounds(r.footer)
	testing.expect_value(t, card, bf.Rect{16, 16, 268, 228})
	testing.expect(t, body.h > 0 && body.h < 600, "the body gives way, not the title or footer")
	testing.expect(t, body.y > card.y + 40 && footer.y >= body.y + body.h && footer.y + footer.h <= card.y + card.h)
	for id in ([]u64{3, 4}) {
		b := rect_of(gui, id)
		testing.expect(t, b.x >= card.x && b.x + b.w <= card.x + card.w && b.y + b.h <= card.y + card.h)
	}
	testing.expect_value(t, rect_of(gui, 4).h, control_height(dark_theme()))
	// The clipped lines are reached by the wheel.
	bf.dispatch(gui, {kind = .Scroll, x = 150, y = body.y + 10, dy = -2})
	testing.expect_value(t, bf.kept(gui, bf.sub(2, core.Part.Body), bf.Scroll).y, 72)

	// With room the card takes its width, or the caller's, and stays centered.
	for c in ([]struct {size, want: f32}{{0, 480}, {360, 360}}) {
		r.o = {size = c.size}
		dialog_build(&r, 800, 2000)
		card = rect_of(gui, 2)
		testing.expect_value(t, card.w, c.want)
		testing.expect_value(t, card.x + card.w / 2, 400)
		testing.expect(t, near(card.y + card.h / 2, 1000) && bf.bounds(r.body).h >= 600)
	}
}

@(test)
dialog_traps_focus_dismisses_and_restores :: proc(t: ^testing.T) {
	r := Dialog_Rig{gui = test_ui(t)}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	dialog_build(&r)
	testing.expect(t, !has(gui, 2) && r.body.ui == nil && r.footer.ui == nil, "a closed dialog builds nothing")
	testing.expect(t, bf.focus(gui, 1))

	Close :: enum {Escape, Scrim, Escape_From_Child}
	for how in Close {
		r.open = true
		dialog_build(&r)
		testing.expectf(t, bf.focused(gui) == 2, "%v: the card takes the focus", how)
		// A click on the card is not a click outside.
		click_at(gui, 30, 30)
		testing.expectf(t, r.open, "%v: card click", how)
		switch how {
		case .Escape: key(gui, .Escape)
		case .Scrim:  click_at(gui, 5, 5)
		case .Escape_From_Child:
			testing.expect(t, bf.focus(gui, 4))
			key(gui, .Escape)
		}
		testing.expectf(t, !r.open, "%v: closes", how)
		testing.expectf(t, bf.focused(gui) == 1, "%v: focus returns, got %v", how, bf.focused(gui))
		dialog_build(&r)
		testing.expectf(t, !has(gui, 2) && !has(gui, 3), "%v: gone after rebuild", how)
	}

	// The scrim clicks above landed where the page button is: it never heard them. Tab stays inside.
	testing.expect_value(t, r.hits.n, 0)
	r.open = true
	dialog_build(&r)
	testing.expect(t, bf.focus(gui, 4))
	for want in ([]u64{2, 3, 4, 2}) {
		key(gui, .Tab)
		testing.expectf(t, bf.focused(gui) == want, "Tab: focus %v, want %v", bf.focused(gui), want)
	}
	// Shift+Tab from the card's first stop wraps to the last control, not the card.
	key(gui, .Tab, shift = true)
	testing.expect_value(t, bf.focused(gui), u64(4))

	// A sticky dialog stays through Escape and a click outside, and keeps the focus.
	r.o = {sticky = true}
	dialog_build(&r)
	key(gui, .Escape)
	testing.expect(t, r.open && bf.focused(gui) == 2)
	click_at(gui, 5, 5)
	dialog_build(&r)
	testing.expect(t, r.open && has(gui, 2))
}

@(test)
sheets_hug_their_edges_and_close :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	Kind :: enum {Drawer, Side, Bottom, Bottom_Sized, Top, Wide_Drawer}
	want := [Kind]bf.Rect {
		.Drawer       = {0, 0, 320, 300},
		.Side         = {80, 0, 320, 300},
		.Bottom       = {0, 226, 400, 74}, // 50 of content inside 12 of padding
		.Bottom_Sized = {0, 180, 400, 120},
		.Top          = {0, 0, 400, 80},
		.Wide_Drawer  = {0, 0, 400, 300}, // asked for 900, given the window
	}
	for kind in Kind {
		open := true
		for pass in 0 ..< 2 {
			test_page(&gui, 400, 300)
			id := u64(kind) + 1
			body: bf.Element
			visible: bool
			switch kind {
			case .Drawer:       body, visible = drawer(&gui, th, id, &open)
			case .Side:         body, visible = side_sheet(&gui, th, id, &open)
			case .Bottom:       body, visible = bottom_sheet(&gui, th, id, &open)
			case .Bottom_Sized: body, visible = bottom_sheet(&gui, th, id, &open, {size = 120})
			case .Top:          body, visible = sheet(&gui, th, id, &open, {side = .Top, size = 80})
			case .Wide_Drawer:  body, visible = drawer(&gui, th, id, &open, {size = 900})
			}
			if visible do bf.label(body, "content", {height = 50})
			bf.finish(&gui)
			if pass == 1 {
				testing.expectf(t, !visible && !has(&gui, id), "%v: closed", kind)
				break
			}
			testing.expectf(t, visible && rect_of(&gui, id) == want[kind], "%v: at %v", kind, rect_of(&gui, id))
			key(&gui, .Escape)
			testing.expectf(t, !open, "%v: Escape", kind)
		}
	}
}

@(private = "file")
Toast_Rig :: struct {
	gui:               bf.UI,
	top, bottom, tip:  bool,
	hits:              Hits,
}

@(private = "file")
toast_build :: proc(r: ^Toast_Rig) {
	th := dark_theme()
	page := test_page(&r.gui)
	button(page, th, 1, "Under", style = {height = 200, on_click = hit, user = &r.hits})
	if actions, visible := toast(&r.gui, th, 2, &r.top, "Saved", .Success); visible {
		button(actions, th, 3, "Undo", .Ghost, {on_click = hit, user = &r.hits})
	}
	toast(&r.gui, th, 4, &r.bottom, "Offline", .Warning, .Bottom)
	if r.tip do tooltip(&r.gui, th, 1, "Hint")
	bf.finish(&r.gui)
}

@(test)
toast_snackbar_and_tooltip_float_over_a_live_page :: proc(t: ^testing.T) {
	r := Toast_Rig{gui = test_ui(t), top = true, bottom = true}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	th := dark_theme()
	toast_build(&r)
	top, bottom := rect_of(gui, 2), rect_of(gui, 4)
	testing.expect(t, top.y == 16 && top.x + top.w == 624 && top.w <= 420, "a toast sits in the top corner")
	testing.expect(t, bottom.y + bottom.h == 464 && near(bottom.x + bottom.w / 2, 320), "a snackbar sits along the bottom")
	testing.expect_value(t, count_color(gui.quads, th.colors.success), 1)
	testing.expect_value(t, count_color(gui.quads, th.colors.warning), 1)

	// Neither takes the page away.
	click_at(gui, 100, 100)
	testing.expect_value(t, r.hits, Hits{1, 1})
	click(gui, 3)
	testing.expect_value(t, r.hits, Hits{2, 3})
	click(gui, bf.sub(2, core.Part.Close))
	testing.expect(t, !r.top && r.bottom)
	toast_build(&r)
	testing.expect(t, !has(gui, 2) && !has(gui, 3) && has(gui, 4))
	click(gui, bf.sub(4, core.Part.Close))
	toast_build(&r)
	testing.expect(t, !r.bottom && !has(gui, 4))

	// A tooltip shows beside the pointer only while its element is hovered.
	tip_at :: proc(gui: ^bf.UI, th: Theme, x, y: f32) -> bool {
		for q in gui.quads {
			if q.color == th.colors.raised && q.bounds.x == x && q.bounds.y == y do return true
		}
		return false
	}
	r.tip = true
	point(gui, .Move, 100, 100)
	toast_build(&r)
	testing.expect(t, tip_at(gui, th, 100, 120))
	point(gui, .Move, 100, 300)
	toast_build(&r)
	testing.expect(t, !tip_at(gui, th, 100, 320))
	// Near the right edge it moves in to stay on screen.
	point(gui, .Move, 636, 100)
	toast_build(&r)
	found := false
	for q in gui.quads {
		if q.color == th.colors.raised && q.bounds.y == 120 do found = q.bounds.x + q.bounds.w == 640
	}
	testing.expect(t, found)
}

@(private = "file")
Panel_Rig :: struct {
	gui:                     bf.UI,
	held:                    bool,
	kept, caller, bare:      bf.Element,
	kept_open, caller_open:  bool,
	actions, bare_actions:   bf.Element,
	scroll:                  bf.Scroll,
	fraction:                f32,
	track:                   bf.Element,
}

@(private = "file")
panel_build :: proc(r: ^Panel_Rig) {
	th := dark_theme()
	page := test_page(&r.gui)
	col := bf.div(page, {width = 200, align = .Stretch, gap = 4})
	r.kept, r.actions, r.kept_open = panel(col, th, 1, "Layers", {collapsible = true, subtitle = "3 shown", badge = "3", tone = .Info, scroll = true})
	if r.kept_open do bf.label(r.kept, "body", {id = 10, height = 40})
	icon_button(r.actions, th, 11, .Plus)
	r.caller, _, r.caller_open = panel(col, th, 2, "Held", {collapsible = true, collapsed = &r.held, solid = true})
	r.bare, r.bare_actions, _ = panel(col, th, 3, "")
	bf.label(r.bare, "bare", {id = 12})
	r.track = progress_bar(col, th, r.fraction)
	spinner(col, th, 0.25, 20)
	banner := status_banner(col, th, .Danger, "Failed")
	button(banner, th, 13, "Retry", .Ghost)
	button(empty_state(bf.div(col, {height = 120, align = .Stretch}), th, "Nothing here", "Add one"), th, 14, "Add")
	badge(bf.div(col, {direction = .Row}), th, "7", style = {id = 15})
	view := scroll_view(bf.div(col, {height = 60, align = .Stretch}), th, 16)
	bf.label(view, "tall", {height = 500})
	view = scroll_view(bf.div(col, {height = 60, align = .Stretch}), th, 17, scroll = &r.scroll)
	bf.label(view, "tall", {height = 500})
	bf.finish(&r.gui)
}

@(test)
panel_collapses_and_small_surfaces_measure :: proc(t: ^testing.T) {
	r := Panel_Rig{gui = test_ui(t), held = true, fraction = 0.25}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	th := dark_theme()
	panel_build(&r)
	testing.expect(t, r.kept_open && has(gui, 10) && has(gui, bf.sub(1, core.Part.Body)), "a panel starts open, and its body scrolls")
	testing.expect(t, !r.caller_open && r.caller.ui == nil, "the caller's flag closes the second")
	testing.expect(t, r.bare.ui != nil && r.bare_actions.ui == nil && has(gui, 12), "no title, no title bar")
	open_h := rect_of(gui, 1).h
	// The solid panel is opaque; the others are glass.
	solid, _ := quad_of(gui.quads, rect_of(gui, 2))
	testing.expect_value(t, solid.color, th.colors.surface)
	glassy, _ := quad_of(gui.quads, rect_of(gui, 1))
	testing.expect_value(t, glassy.color, th.colors.glass)

	click(gui, bf.sub(1, core.Part.Toggle))
	click(gui, bf.sub(2, core.Part.Toggle))
	panel_build(&r)
	testing.expect(t, !r.kept_open && r.kept.ui == nil && !has(gui, 10) && has(gui, 11), "collapsed: the title bar and its actions stay")
	testing.expect(t, rect_of(gui, 1).h < open_h && rect_of(gui, 1).h == row_height(th) + 4)
	testing.expect(t, r.caller_open && !r.held)

	// The fill takes the fraction of the track, whatever number comes in.
	nan := f32(0)
	nan /= nan
	for c in ([]struct {f, want: f32}{{0.25, 50}, {1, 200}, {7, 200}, {-3, 0}, {nan, 0}}) {
		r.fraction = c.f
		panel_build(&r)
		track := bf.bounds(r.track)
		testing.expect_value(t, track.w, 200)
		got := f32(0)
		for q in gui.quads {
			if q.color == th.colors.accent && q.bounds.y == track.y && q.bounds.h == track.h do got = q.bounds.w
		}
		testing.expectf(t, near(got, c.want), "%v: fill %v, want %v", c.f, got, c.want)
	}

	dots := 0
	for q in gui.quads {
		if near(q.bounds.w, 10.0 / 3) && near(q.bounds.h, 10.0 / 3) do dots += 1
	}
	testing.expect_value(t, dots, 8)
	testing.expect_value(t, count_color(gui.quads, th.colors.danger), 1) // the banner's edge
	retry, add, count := rect_of(gui, 13), rect_of(gui, 14), rect_of(gui, 15)
	testing.expect(t, retry.x + retry.w == 200 - th.space.sm, "banner buttons sit at the far end")
	testing.expect(t, near(add.x + add.w / 2, 100), "an empty state centers its parts")
	testing.expect(t, count.h == th.font.caption + 6 && count.w >= count.h)

	// Both scroll views take the wheel; one keeps its position, the other writes the caller's.
	for id in ([]u64{16, 17}) {
		b := rect_of(gui, id)
		bf.dispatch(gui, {kind = .Scroll, x = b.x + 10, y = b.y + 10, dy = -1})
	}
	testing.expect_value(t, bf.kept(gui, 16, bf.Scroll).y, 36)
	testing.expect_value(t, r.scroll.y, 36)

	for c in ([]struct {ev: bf.Event, glass, keys: bool} {
		{{kind = .Down}, true, true},
		{{kind = .Scroll}, true, true},
		{{kind = .Key_Down}, false, true},
		{{kind = .Key_Down, ctrl = true}, false, false},
		{{kind = .Text}, false, false},
	}) {
		testing.expectf(t, overlays.shield(nil, 0, c.ev) == c.glass && overlays.shield_keys(nil, 0, c.ev) == c.keys, "%v", c.ev)
	}
}

@(private = "file")
Menu_Rig :: struct {
	gui:          bf.UI,
	picked:       int,
	open:         bool,
	body, footer: bf.Element,
}

@(private = "file")
menu_items := [3]Option{{label = "Cut"}, {label = "Copy"}, {label = "Paste", disabled = true}}

// A caller's own button opens a menu, beside a dialog card placed in a small box of the page.
@(private = "file")
menu_build :: proc(r: ^Menu_Rig) {
	th := dark_theme()
	page := test_page(&r.gui, 400, 300)
	row := bf.div(page, {direction = .Row, gap = 4})
	button(row, th, 1, "More", .Filled, {user = r, on_click = proc(user: rawptr, id: u64) {
		r := cast(^Menu_Rig)user
		menu_open(&r.gui, 5, rect_of(&r.gui, id))
	}})
	button(row, th, 2, "Tonal", .Tonal)
	button(row, th, 3, "Outlined", .Outlined)
	r.body, r.footer = modal_card(bf.div(page, {width = 200, height = 150, align = .Stretch}), th, 4, "Rename")
	for _ in 0 ..< 10 do bf.label(r.body, "line", {height = 30})
	button(r.footer, th, 6, "OK")
	r.open = popup_menu(&r.gui, th, 5, menu_items[:], &r.picked)
	bf.finish(&r.gui)
}

@(test)
popup_menu_opens_from_a_callback_and_modal_card_fits_its_box :: proc(t: ^testing.T) {
	r := Menu_Rig{gui = test_ui(t), picked = -1}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	c := dark_theme().colors
	menu_build(&r)
	fills := [3]bf.Color{c.accent, c.accent_soft, {}}
	for want, i in fills {
		q, _ := quad_of(gui.quads, rect_of(gui, u64(i + 1)))
		testing.expectf(t, q.color == want, "button %d: %v", i + 1, q.color)
	}

	// The card keeps its title and footer in the 150 it is given; the body gives way and scrolls.
	body, footer, ok := bf.bounds(r.body), bf.bounds(r.footer), rect_of(gui, 6)
	testing.expect(t, body.h > 0 && body.h < 300 && body.w == 200 && footer.y >= body.y + body.h)
	testing.expect(t, near(footer.y + footer.h, 32 + 150) && ok.y + ok.h <= 182 && ok.x + ok.w <= 200)
	bf.dispatch(gui, {kind = .Scroll, x = 100, y = body.y + 5, dy = -1})
	testing.expect_value(t, bf.kept(gui, bf.sub(4, core.Part.Body), bf.Scroll).y, 36)

	// The menu shows under the rectangle it was opened with, takes the keys, and gives the focus back.
	testing.expect(t, !r.open)
	click(gui, 1)
	menu_build(&r)
	panel, more := rect_of(gui, bf.sub(5, core.Part.Panel)), rect_of(gui, 1)
	testing.expect(t, r.open && panel.x == more.x && panel.y == more.y + more.h)
	key(gui, .End) // the last option is disabled, so the one before it
	key(gui, .Enter)
	testing.expect_value(t, r.picked, 1)
	testing.expect_value(t, bf.focused(gui), u64(1))
	menu_build(&r)
	testing.expect(t, !r.open)
	click(gui, 1)
	menu_build(&r)
	key(gui, .Escape)
	menu_build(&r)
	testing.expect(t, !r.open && r.picked == 1)
}

@(test)
dialog_keeps_the_focus_through_clicks_that_land_on_nothing :: proc(t: ^testing.T) {
	r := Dialog_Rig{gui = test_ui(t), open = true}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	dialog_build(&r)
	body := bf.bounds(r.body)
	click_at(gui, body.x + 20, body.y + 10)
	testing.expect_value(t, bf.focused(gui), u64(2))
	key(gui, .Escape)
	testing.expect(t, !r.open)

	// A sticky dialog's scrim keeps it too, and so does a rebuild after the focus was dropped.
	r.open, r.o = true, {sticky = true}
	dialog_build(&r)
	click_at(gui, 5, 5)
	testing.expect_value(t, bf.focused(gui), u64(2))
	testing.expect(t, bf.focus(gui, 0))
	dialog_build(&r)
	testing.expect_value(t, bf.focused(gui), u64(2))
}

@(private = "file")
Disabled_Rig :: struct {
	gui:   bf.UI,
	open:  bool,
	live:  bool, // enables the disabled controls, for the control test
	text:  edit.Edit,
	hits:  Hits,
	color: bf.Color,
	fold:  bool,
	keys:  [1]Curve_Key,
	row:   int,
}

// A page button, and a dialog with an enabled button and disabled controls: a button, a text field, a
// swatch, a picker, a list tile, an expansion header, a curve and a data table. The disabled ones are on only when live.
@(private = "file")
disabled_build :: proc(r: ^Disabled_Rig) {
	th := dark_theme()
	page := test_page(&r.gui, 640, 1400) // tall enough that the dialog's last controls are in view
	button(page, th, 1, "Open", style = {on_click = hit, user = &r.hits})
	body, _, visible := dialog(&r.gui, th, 2, &r.open, "Title")
	if visible {
		off := !r.live
		button(body, th, 5, "On", style = {on_click = hit, user = &r.hits})
		button(body, th, 6, "Off", style = {disabled = off, on_click = hit, user = &r.hits})
		_ = text_field(body, th, 7, &r.text, {style = {disabled = off}})
		_ = password_field(body, th, 14, &r.text, {style = {disabled = off}})
		color_swatch(body, th, 8, {0, 1, 0, 1}, {disabled = off, on_click = hit, user = &r.hits})
		color_picker(body, th, 12, &r.color, {style = {disabled = off}})
		_ = list_tile(body, th, 9, "Row", style = {disabled = off, on_click = hit, user = &r.hits})
		expansion_tile(body, th, 10, "More", &r.fold, {disabled = off})
		curve_plot(body, th, 11, r.keys[:], {range_t = {0, 10}, range_v = {0, 10}, style = {disabled = off}})
		cols := [1]Column{{title = "Item", width = 120}}
		cell :: proc(_: rawptr, _, _: int) -> string { return "Row" }
		data_table(body, th, 13, {columns = cols[:], rows = 2, cell = cell, cursor = &r.row, height = 60, style = {disabled = off}})
	}
	bf.finish(&r.gui)
}

// Presses at the middle of an element, drags 6 pixels right and releases there.
@(private = "file")
press_drag :: proc(gui: ^bf.UI, id: u64) {
	r := rect_of(gui, id)
	x, y := r.x + r.w / 2, r.y + r.h / 2
	point(gui, .Move, x, y)
	point(gui, .Down, x, y)
	point(gui, .Move, x + 6, y)
	point(gui, .Up, x + 6, y)
}

// A disabled control takes no press, value or key, and keeps the focus in the dialog through the
// press, before any rebuild: Tab stays on the dialog's controls, and Escape still closes it.
@(test)
disabled_controls_in_a_dialog_keep_the_focus_inside :: proc(t: ^testing.T) {
	r := Disabled_Rig{gui = test_ui(t)}
	defer bf.destroy(&r.gui)
	defer edit.destroy(&r.text)
	gui := &r.gui
	edit.insert(&r.text, "fixed")
	targets := [?]u64{6, 7, 14, 8, bf.sub(12, core.Part.Plane), bf.sub(12, core.Part.Hue), 9, 10, 11, 13}
	for target in targets {
		r.open = true
		r.color = {1, 0, 0, 1}
		r.fold = false
		r.keys = {{5, 5, 0}}
		r.row = -1
		disabled_build(&r)
		testing.expectf(t, bf.focused(gui) == 2, "%v: the card takes the focus", target)
		press_drag(gui, target)
		testing.expectf(t, bf.focused(gui) == 2, "%v: the card keeps the focus", target)
		type(gui, "x")
		testing.expect_value(t, edit.value(&r.text), "fixed")
		testing.expectf(t, r.color == bf.Color{1, 0, 0, 1}, "%v: a disabled picker changed the color: %v", target, r.color)
		testing.expectf(t, !r.fold, "%v: a disabled header opened", target)
		testing.expectf(t, r.keys[0] == Curve_Key{5, 5, 0}, "%v: a disabled curve moved its key: %v", target, r.keys[0])
		testing.expectf(t, r.row == -1, "%v: a disabled table selected row %v", target, r.row)
		for _ in 0 ..< 3 {
			key(gui, .Tab)
			f := bf.focused(gui)
			testing.expectf(t, f == 2 || f == 5, "%v: Tab reached %v", target, f)
		}
		key(gui, .Escape)
		disabled_build(&r)
		testing.expectf(t, !r.open, "%v: Escape closes the dialog", target)
		testing.expectf(t, r.hits == Hits{}, "%v: a disabled control ran a click: %v", target, r.hits)
	}
}

// The same dialog, live: each target answers the press, so the test above is not vacuous.
@(test)
live_controls_in_a_dialog_answer_a_press :: proc(t: ^testing.T) {
	r := Disabled_Rig{gui = test_ui(t), live = true}
	defer bf.destroy(&r.gui)
	defer edit.destroy(&r.text)
	gui := &r.gui
	targets := [?]u64{6, 8, bf.sub(12, core.Part.Plane), bf.sub(12, core.Part.Hue), 9, 10, 11, 13}
	for target in targets {
		r.open = true
		r.color = {1, 0, 0, 1}
		r.fold = false
		r.keys = {{5, 5, 0}}
		r.row = -1
		r.hits = {}
		disabled_build(&r)
		press_drag(gui, target)
		changed := r.hits.n > 0 || r.color != (bf.Color{1, 0, 0, 1}) || r.fold || r.keys[0] != (Curve_Key{5, 5, 0}) || r.row != -1
		testing.expectf(t, changed, "%v: a live control ignored the press", target)
	}
}

// No layers this frame means no grab to record: the focus is left alone, not dereferenced as nil.
@(test)
overlay_focus_without_layers_takes_nothing :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	overlays.overlay_focus(&gui, 7)
	testing.expect_value(t, gui.state.focused, u64(0))
}

@(test)
dialog_shift_tab_wraps_to_last_control :: proc(t: ^testing.T) {
	r := Dialog_Rig{gui = test_ui(t), open = true}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	dialog_build(&r)
	testing.expect_value(t, bf.focused(gui), u64(2))
	key(gui, .Tab, shift = true)
	testing.expect_value(t, bf.focused(gui), u64(4))
	key(gui, .Tab, shift = true)
	testing.expect_value(t, bf.focused(gui), u64(3))
	key(gui, .Tab, shift = true)
	testing.expect_value(t, bf.focused(gui), u64(2))
	key(gui, .Tab, shift = true)
	testing.expect_value(t, bf.focused(gui), u64(4))
}

@(test)
dialog_restores_page_focus_when_owner_closes_it :: proc(t: ^testing.T) {
	r := Dialog_Rig{gui = test_ui(t)}
	defer bf.destroy(&r.gui)
	dialog_build(&r)
	testing.expect(t, bf.focus(&r.gui, 1))
	r.open = true
	dialog_build(&r)
	testing.expect(t, bf.focus(&r.gui, 4))
	r.open = false
	dialog_build(&r)
	testing.expect_value(t, bf.focused(&r.gui), u64(1))
}
