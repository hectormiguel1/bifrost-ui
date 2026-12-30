#+build !js
package ui
import bf "bifrost:."
import "bifrost:edit"
import bft "bifrost:text"
import "core:testing"
import "core"

@(test)
theme_defaults_light_and_compact :: proc(t: ^testing.T) {
	dark, light := dark_theme(), light_theme()
	testing.expect(t, dark.colors.canvas != light.colors.canvas && dark.colors.text != light.colors.text)
	testing.expect_value(t, dark.radii, light.radii)
	small := compact(dark)
	testing.expect_value(t, small.space, Spacing{1.5, 3, 6, 9, 12})
	testing.expect_value(t, small.colors, dark.colors)
	for tone in Tone do testing.expect(t, tone_color(dark, tone) != {})
	testing.expect_value(t, tone_color(light, .Danger), light.colors.danger)
	testing.expect_value(t, tone_color(dark, Tone(99)), bf.Color{})
	for c in ([]struct {
		th: Theme,
		ctrl, row: f32,
	}{{dark, 32, 28}, {small, 26, 24}, {{density = Density(9)}, 32, 28}}) {
		testing.expect(t, control_height(c.th) == c.ctrl && row_height(c.th) == c.row)
	}
}

@(test)
style_merge_replaces_only_nonzero_fields :: proc(t: ^testing.T) {
	base := bf.Style{bg = bf.rgb(0x111111), radius = 6, padding = bf.all(8), width = 100, border_width = 2, clip = true}
	out := style_merge(base, {bg = bf.rgb(0x222222), padding = bf.xy(2, 3), border = bf.rgb(0x333333), radius = 9, id = 5})
	testing.expect(t, out.bg == bf.rgb(0x222222) && out.border == bf.rgb(0x333333) && out.radius == 9)
	testing.expect(t, out.padding == bf.xy(2, 3) && out.width == 100 && out.border_width == 2 && out.id == 5 && out.clip)
	testing.expect_value(t, style_merge(base, {}), base)
	for c in ([]struct {
		delta: bf.Style,
		radius, border: f32,
		bg: bf.Color,
	}{
		{{radius = SQUARE, border_width = SQUARE, bg = CLEAR}, 0, 0, CLEAR},
		{{border_width = NONE, radius = NONE}, 0, 0, base.bg},
	}) {
		s := style_merge(base, c.delta)
		testing.expect(t, s.radius == c.radius && s.border_width == c.border && s.bg == c.bg)
	}
}

@(test)
button_variants_overrides_and_clicks :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	th.colors.accent = bf.rgb(0xFF00FF) // a client theme is a plain value
	c := th.colors
	hits: Hits
	build :: proc(gui: ^bf.UI, th: Theme, hits: ^Hits, off: bool) -> []bf.Rect {
		page := test_page(gui)
		for v, i in Variant {
			button(page, th, u64(i + 1), "go", v, {on_click = hit, user = hits, disabled = off, width = 80})
		}
		button(page, th, 7, "custom", .Filled, {
			bg = bf.rgb(0x112233), border = bf.rgb(0x445566), border_width = 2, radius = 11, padding = bf.xy(30, 4), height = 50,
		})
		bf.finish(gui)
		rects := make([]bf.Rect, 8, context.temp_allocator)
		for id in 1 ..= 7 do rects[id] = rect_of(gui, u64(id))
		return rects
	}
	rects := build(&gui, th, &hits, false)
	quads := gui.quads
	want := [Variant]bf.Color{
		.Flat = c.raised, .Filled = c.accent, .Tonal = c.accent_soft,
		.Outlined = {}, .Danger = c.danger, .Ghost = {},
	}
	for v, i in Variant {
		q, ok := quad_of(quads, rects[i + 1])
		testing.expectf(t, ok == (v != .Ghost) && q.color == want[v] && rects[i + 1].h == control_height(th), "%v", v)
	}
	outlined, _ := quad_of(quads, rects[4])
	testing.expect_value(t, outlined.border_color, c.outline)
	custom, _ := quad_of(quads, rects[7])
	testing.expect(t, custom.color == bf.rgb(0x112233) && custom.border_color == bf.rgb(0x445566))
	testing.expect(t, custom.border_width == 2 && custom.radius == 11 && rects[7].h == 50)
	for id in 1 ..= 6 do click(&gui, u64(id))
	testing.expect_value(t, hits, Hits{6, 6})
	build(&gui, th, &hits, true)
	for id in 1 ..= 6 do click(&gui, u64(id))
	testing.expect_value(t, hits.n, 6)
}

@(test)
toggles_segments_chips_and_icons_bind_values :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	State :: struct {
		bold, filter, choice: bool,
		seg:                  int,
		hits:                 Hits,
	}
	build :: proc(gui: ^bf.UI, s: ^State) {
		th := dark_theme()
		page := test_page(gui)
		toggle_button(page, th, 1, "Bold", &s.bold)
		segmented_button(page, th, 2, {"A", "B", "C"}, &s.seg, {on_click = hit, user = &s.hits})
		chip(page, th, 3, "Filter", .Filter, &s.filter)
		chip(page, th, 4, "Choice", .Choice, &s.choice, {on_click = hit, user = &s.hits})
		chip(page, th, 5, "Action", .Action, style = {on_click = hit, user = &s.hits})
		icon_button(page, th, 6, .Plus, style = {on_click = hit, user = &s.hits})
		row := toolbar(page, th)
		button(action_row(row, th), th, 7, "Flat", .Flat, {on_click = hit, user = &s.hits})
		bf.finish(gui)
	}
	s: State
	build(&gui, &s)
	for id in ([]u64{1, bf.sub(2, core.Part.Item, 2), 3, 4}) do click(&gui, id)
	testing.expect(t, s.bold && s.filter && s.choice && s.seg == 2 && s.hits == Hits{2, 4})
	for id in ([]u64{5, 6, 7}) do click(&gui, id)
	testing.expect_value(t, s.hits, Hits{5, 7})
	// The active chip and segment take the tonal fill on the next frame.
	build(&gui, &s)
	th := dark_theme()
	q, ok := quad_of(gui.quads, rect_of(&gui, 3))
	testing.expect(t, ok && q.color == th.colors.accent_soft && q.border_color == th.colors.accent)
	q, ok = quad_of(gui.quads, rect_of(&gui, bf.sub(2, core.Part.Item, 2)))
	testing.expect(t, ok && q.color == th.colors.accent_soft)
	testing.expect_value(t, rect_of(&gui, 6).w, rect_of(&gui, 6).h)
	click(&gui, 1)
	testing.expect(t, !s.bold)
}

CHOICES := []Option{{label = "Gamma"}}
// A caller's on_click on a text field and on a combobox runs, with the caller's user.
@(test)
text_field_and_combobox_keep_the_callers_on_click :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	text, typed: edit.Edit
	defer edit.destroy(&text)
	defer edit.destroy(&typed)
	hits: Hits
	th := dark_theme()
	page := test_page(&gui)
	_ = text_field(page, th, 1, &text, {style = {on_click = hit, user = &hits}})
	combobox(page, th, 2, &typed, CHOICES, {style = {on_click = hit, user = &hits}})
	bf.finish(&gui)
	for id in ([]u64{1, 2}) {
		click(&gui, id)
		testing.expectf(t, hits.n == int(id) && hits.id == id, "%v: on_click", id)
	}
}

// Caller style callbacks, user hooks, unhandled keys and tooltip padding reach the caller.
@(test)
caller_style_and_hooks_reach_the_caller :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	Seen :: struct {
		paints, clicks: int,
		wrong: bool,
	}
	seen := new(Seen)
	defer free(seen)
	@(static) want: rawptr
	want = seen
	defer want = nil
	paint :: proc(_: bf.Canvas, user: rawptr) {
		if user != want do (cast(^Seen)want).wrong = true
		else do (cast(^Seen)user).paints += 1
	}
	s := bf.Style{paint = paint, user = seen}
	th := dark_theme()
	on, sheet_open := false, true
	sel, value, ratio := -1, 0.0, 0.5
	data := [1]u8{1}
	keys := [1]Curve_Key{}
	text: edit.Edit
	defer edit.destroy(&text)
	page := test_page(&gui, 640, 2000)
	toggle_button(page, th, 1, "Bind", &on, s)
	dropdown(page, th, 2, nil, &sel, {style = s})
	combobox(page, th, 3, &text, nil, {style = s})
	bf.label(context_menu(page, th, 4, nil, &sel, {style = s}), "area")
	slider(page, th, 5, &value, {style = s})
	curve_plot(page, th, 6, keys[:], {style = s})
	hex_view(page, th, 7, data[:], {height = 40, style = s})
	list_view(page, th, 8, 0, nil, {height = 40, style = s})
	number_stepper(page, th, 9, &value, {style = s})
	timeline(page, th, 10, {length = 1, style = s})
	segmented_button(page, th, 11, {"A"}, &sel, s)
	_, _ = split_pane(page, th, 12, {ratio = &ratio, style = s})
	_, _, _ = dialog(&gui, th, 13, &sheet_open, "Sheet", {style = s})
	bf.finish(&gui)
	testing.expect(t, !seen.wrong && seen.paints == 13)
	click_seen :: proc(user: rawptr, _: u64) { (cast(^Seen)user).clicks += 1 }
	page = test_page(&gui)
	icon(page, .Check, th.colors.text, 16, {id = 1, user = seen, paint = paint, on_click = click_seen})
	spinner(page, th, 0.25, 20, style = {id = 2, user = seen, paint = paint, on_click = click_seen})
	bf.finish(&gui)
	testing.expect_value(t, seen.paints, 15)
	for id in ([]u64{1, 2}) do click(&gui, id)
	testing.expect_value(t, seen.clicks, 2)
	c := context_menu(test_page(&gui), th, 1, nil, &sel, {style = {radius = SQUARE, bg = th.colors.raised, height = 40}})
	bf.finish(&gui)
	q, ok := quad_of(gui.quads, bf.bounds(c))
	testing.expect(t, ok && q.radius == 0, "the area is square")
	hits := Hits{}
	glass(test_page(&gui), th, 8, {
		focusable = true, user = &hits,
		on_event = proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
			h := cast(^Hits)user
			if id == 8 && ev.kind == .Key_Down && ev.key == .Home do h.n += 1
			return true
		},
	})
	bf.finish(&gui)
	testing.expect(t, bf.focus(&gui, 8))
	key(&gui, .Home)
	ev_style := bf.Style{focusable = true, user = &hits, on_event = proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
		(cast(^Hits)user).n += 1
		return true
	}}
	page = test_page(&gui)
	index := 0
	tab_bar(page, th, 1, {"one", "two"}, &index, {style = ev_style})
	segmented_button(page, th, 2, {"one", "two"}, &index, ev_style)
	paragraph(page, th, 3, "hello", ev_style)
	bf.finish(&gui)
	for id in ([]u64{1, 2, 3}) {
		testing.expect(t, bf.focus(&gui, id))
		key(&gui, .Home)
	}
	testing.expect_value(t, hits.n, 4)
	tip_style := bf.Style{font_size = 40, padding = bf.all(10)}
	button(test_page(&gui), th, 1, "Hover")
	tooltip(&gui, th, 1, "Hint", tip_style)
	bf.finish(&gui)
	at := rect_of(&gui, 1)
	point(&gui, .Move, at.x + at.w / 2, at.y + at.h / 2)
	button(test_page(&gui), th, 1, "Hover")
	tooltip(&gui, th, 1, "Hint", tip_style)
	bf.finish(&gui)
	found := false
	for item, i in gui.items {
		if item.value != "Hint" do continue
		found = true
		w, h := bft.measure(&gui.font, "Hint", 40)
		r := bf.bounds({&gui, i})
		testing.expect(t, r.w >= w + 20 && r.h >= h + 20, "the label fits its text")
	}
	testing.expect(t, found, "the tooltip shows while hovered")
}
