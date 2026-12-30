#+build !js
package ui

import bf "bifrost:."
import bft "bifrost:text"
import "bifrost:edit"
import "core:testing"
import "core"

@(test)
theme_defaults_light_and_compact :: proc(t: ^testing.T) {
	dark, light := dark_theme(), light_theme()
	testing.expect(t, dark.colors.canvas != light.colors.canvas && dark.colors.text != light.colors.text)
	testing.expect_value(t, dark.radii, light.radii)
	testing.expect_value(t, control_height(dark), f32(32))
	testing.expect_value(t, row_height(dark), f32(28))
	small := compact(dark)
	testing.expect_value(t, control_height(small), f32(26))
	testing.expect_value(t, small.space, Spacing{1.5, 3, 6, 9, 12})
	testing.expect_value(t, small.colors, dark.colors)
	for tone in Tone do testing.expect(t, tone_color(dark, tone) != {})
	testing.expect_value(t, tone_color(light, .Danger), light.colors.danger)
}

// A tone outside the enum has no color, rather than an index out of range.
@(test)
tone_color_of_an_out_of_range_tone_is_empty :: proc(t: ^testing.T) {
	n := 99
	testing.expect_value(t, tone_color(dark_theme(), Tone(n)), bf.Color{})
}

@(test)
style_merge_replaces_only_nonzero_fields :: proc(t: ^testing.T) {
	base := bf.Style{bg = bf.rgb(0x111111), radius = 4, padding = bf.all(8), width = 100, border_width = 1, clip = true}
	out := style_merge(base, {bg = bf.rgb(0x222222), padding = bf.xy(2, 3), border = bf.rgb(0x333333), radius = 9, id = 5})
	testing.expect_value(t, out.bg, bf.rgb(0x222222))
	testing.expect_value(t, out.border, bf.rgb(0x333333))
	testing.expect_value(t, out.radius, f32(9))
	testing.expect_value(t, out.padding, bf.xy(2, 3))
	testing.expect_value(t, out.width, f32(100))
	testing.expect_value(t, out.border_width, f32(1))
	testing.expect_value(t, out.id, u64(5))
	testing.expect(t, out.clip)
	testing.expect_value(t, style_merge(base, {}), base)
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
	want := [Variant]bf.Color{.Flat = c.raised, .Filled = c.accent, .Tonal = c.accent_soft, .Outlined = {}, .Danger = c.danger, .Ghost = {}}
	for v, i in Variant {
		q, ok := quad_of(quads, rects[i + 1])
		testing.expectf(t, ok == (v != .Ghost), "%v body quad", v)
		testing.expectf(t, q.color == want[v], "%v fill %v", v, q.color)
		testing.expect_value(t, rects[i + 1].h, control_height(th))
	}
	outlined, _ := quad_of(quads, rects[4])
	testing.expect_value(t, outlined.border_color, c.outline)
	custom, _ := quad_of(quads, rects[7])
	testing.expect_value(t, custom.color, bf.rgb(0x112233))
	testing.expect_value(t, custom.border_color, bf.rgb(0x445566))
	testing.expect_value(t, custom.border_width, f32(2))
	testing.expect_value(t, custom.radius, f32(11))
	testing.expect_value(t, rects[7].h, f32(50))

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
	click(&gui, 1)
	testing.expect(t, s.bold)
	click(&gui, bf.sub(2, core.Part.Item, 2))
	testing.expect_value(t, s.seg, 2)
	testing.expect_value(t, s.hits, Hits{1, 2})
	click(&gui, 3)
	click(&gui, 4)
	testing.expect(t, s.filter && s.choice)
	testing.expect_value(t, s.hits, Hits{2, 4})
	click(&gui, 5)
	click(&gui, 6)
	click(&gui, 7)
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

@(test)
style_callbacks_get_the_callers_user :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	Seen :: struct {n: int, wrong: bool}
	seen := new(Seen)
	defer free(seen)
	@(static) want: rawptr
	want = seen
	defer want = nil
	paint :: proc(_: bf.Canvas, user: rawptr) {
		if user != want {
			(cast(^Seen)want).wrong = true
			return
		}
		(cast(^Seen)user).n += 1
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
	testing.expect(t, !seen.wrong)
	testing.expect_value(t, seen.n, 13)
}

@(private = "file")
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
	click(&gui, 1)
	testing.expect_value(t, hits, Hits{1, 1})
	click(&gui, 2)
	testing.expect_value(t, hits, Hits{2, 2})
}

@(test)
square_clears_radius_and_border_and_clear_is_a_set_color :: proc(t: ^testing.T) {
	base := bf.Style{radius = 6, border_width = 2, bg = bf.rgb(0x203040)}
	s := style_merge(base, {radius = SQUARE, border_width = SQUARE, bg = CLEAR})
	testing.expect_value(t, s.radius, f32(0))
	testing.expect_value(t, s.border_width, f32(0))
	testing.expect_value(t, s.bg, CLEAR)
	testing.expect_value(t, style_merge(base, {}).radius, f32(6))
	testing.expect_value(t, style_merge(base, {border_width = NONE}).border_width, f32(0))
	testing.expect_value(t, style_merge(base, {radius = NONE}).radius, f32(0))
}

// A context menu's area takes SQUARE as square corners, not as a negative radius.
@(test)
context_menu_area_clears_its_radius_with_square :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	sel := -1
	area := context_menu(test_page(&gui), th, 1, nil, &sel, {style = {radius = SQUARE, bg = th.colors.raised, height = 40}})
	bf.finish(&gui)
	q, ok := quad_of(gui.quads, bf.bounds(area))
	testing.expect(t, ok && q.radius == 0, "the area is square")
}

// The caller's user and paint reach the caller's callbacks with the caller's user, not the widget's glyph
// or spinner state.
@(test)
icon_and_spinner_keep_the_callers_user_and_hooks :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	Seen :: struct {
		paints, clicks: int,
	}
	seen := Seen{}
	paint :: proc(_: bf.Canvas, user: rawptr) {
		(cast(^Seen)user).paints += 1
	}
	click_seen :: proc(user: rawptr, _: u64) {
		(cast(^Seen)user).clicks += 1
	}
	page := test_page(&gui)
	icon(page, .Check, th.colors.text, 16, {id = 1, user = &seen, paint = paint, on_click = click_seen})
	spinner(page, th, 0.25, 20, style = {id = 2, user = &seen, paint = paint, on_click = click_seen})
	bf.finish(&gui)
	testing.expect_value(t, seen.paints, 2)
	click(&gui, 1)
	click(&gui, 2)
	testing.expect_value(t, seen.clicks, 2)
}

// A tooltip measures its text with the caller's font size and padding, so the text is not clipped.
@(test)
tooltip_fits_a_caller_font_and_padding :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	tip := bf.Style{font_size = 40, padding = bf.all(10)}
	build :: proc(gui: ^bf.UI, th: Theme, tip: bf.Style) {
		button(test_page(gui), th, 1, "Hover")
		tooltip(gui, th, 1, "Hint", tip)
		bf.finish(gui)
	}
	build(&gui, th, tip)
	at := rect_of(&gui, 1)
	point(&gui, .Move, at.x + at.w / 2, at.y + at.h / 2)
	build(&gui, th, tip)
	found := false
	for item, i in gui.items {
		if item.value != "Hint" do continue
		found = true
		w, h := bft.measure(&gui.font, "Hint", 40)
		r := bf.bounds({&gui, i})
		testing.expect(t, r.w >= w + 20 && r.h >= h + 20, "the label fits its text at the caller's size")
	}
	testing.expect(t, found, "the tooltip shows while its element is hovered")
}

// A density outside the enum reads as Default, so the height tables never index past their end.
@(test)
heights_read_an_unknown_density_as_default :: proc(t: ^testing.T) {
	th := dark_theme()
	th.density = Density(9)
	testing.expect_value(t, control_height(th), f32(32))
	testing.expect_value(t, row_height(th), f32(28))
}

@(test)
glass_passes_unhandled_keys_to_caller :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	called := false
	glass(test_page(&gui), dark_theme(), 8, {
		focusable = true, user = &called,
		on_event = proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
			(cast(^bool)user)^ = ev.kind == .Key_Down && ev.key == .Home && id == 8
			return true
		},
	})
	bf.finish(&gui)
	testing.expect(t, bf.focus(&gui, 8))
	key(&gui, .Home)
	testing.expect(t, called)
}

@(test)
widget_wrappers_accept_caller_key_handlers :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	hits := Hits{}
	s := bf.Style{focusable = true, user = &hits, on_event = proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
		h := cast(^Hits)user
		h.n += 1
		return true
	}}
	page, th := test_page(&gui), dark_theme()
	index := 0
	tab_bar(page, th, 1, {"one", "two"}, &index, {style = s})
	segmented_button(page, th, 2, {"one", "two"}, &index, s)
	paragraph(page, th, 3, "hello", s)
	bf.finish(&gui)
	for id in 1 ..= 3 {
		testing.expect(t, bf.focus(&gui, u64(id)))
		key(&gui, .Home)
	}
	testing.expect_value(t, hits.n, 3)
}
