#+build !js
package overlays

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"
import "../controls"
import "../core"

@(private = "file")
Drop :: struct {
	sel, picked: int,
	text:        edit.Edit,
	palette:     bool,
	hits:        Hits,
}

@(private = "file")
ITEMS := []Option{
	{label = "Alpha"}, {label = "Beta", disabled = true}, {label = "Gamma", checked = true},
	{separator = true}, {label = "Delta", detail = "new", tone = .Accent},
}

@(private = "file")
build :: proc(gui: ^bf.UI, s: ^Drop) {
	th := core.dark_theme()
	page := test_page(gui)
	dropdown(page, th, 1, ITEMS, &s.sel, {
		search = true, placeholder = "Pick", on = hit, user = &s.hits, style = {width = 200},
	})
	combobox(page, th, 2, &s.text, ITEMS, {style = {width = 200}})
	area := context_menu(page, th, 3, ITEMS, &s.picked, {
		style = {height = 60, bg = th.colors.raised},
	})
	bf.label(area, "secondary click here")
	split_button(page, th, 4, "Run", ITEMS, &s.picked, {
		on = hit, user = &s.hits, style = {on_click = hit, user = &s.hits},
	})
	command_palette(gui, th, 5, &s.palette, ITEMS, &s.picked, {on = hit, user = &s.hits})
	bf.finish(gui)
}

@(private = "file")
menu_open_now :: proc(gui: ^bf.UI, menu: u64) -> bool {
	return has(gui, bf.sub(menu, core.Part.Panel))
}

@(test)
dropdown_keys_filter_and_dismissal :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	s := Drop{sel = -1}
	defer edit.destroy(&s.text)
	menu := bf.sub(1, core.Part.Menu)
	list := bf.sub(menu, core.Part.Row)
	build(&gui, &s)
	testing.expect(t, !menu_open_now(&gui, menu))

	click(&gui, 1)
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, menu))
	testing.expect_value(t, bf.focused(&gui), list)
	key(&gui, .Down)
	key(&gui, .Enter)
	testing.expect_value(t, s.sel, 2)
	testing.expect_value(t, s.hits, Hits{1, menu})
	testing.expect_value(t, bf.focused(&gui), u64(1))
	build(&gui, &s)
	testing.expect(t, !menu_open_now(&gui, menu))

	key(&gui, .Down)
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, menu))
	type(&gui, "DEL")
	build(&gui, &s)
	testing.expect_value(t, rect_of(&gui, list).h, core.row_height(core.dark_theme())) // one row left
	key(&gui, .Enter)
	testing.expect_value(t, s.sel, 4)
	build(&gui, &s)

	click(&gui, 1)
	build(&gui, &s)
	key(&gui, .Home)
	key(&gui, .Escape)
	build(&gui, &s)
	testing.expect(t, !menu_open_now(&gui, menu))
	testing.expect_value(t, bf.focused(&gui), u64(1))
	click(&gui, 1)
	build(&gui, &s)
	click_at(&gui, 600, 440)
	build(&gui, &s)
	testing.expect(t, !menu_open_now(&gui, menu))
	testing.expect_value(t, s.sel, 4)

	click(&gui, 1)
	build(&gui, &s)
	r := rect_of(&gui, list)
	row := core.row_height(core.dark_theme())
	click_at(&gui, r.x + 20, r.y + row * 1.5)
	click_at(&gui, r.x + 20, r.y + row * 3.5)
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, menu))
	testing.expect_value(t, s.sel, 4)
	click_at(&gui, r.x + 20, r.y + row * 0.5)
	testing.expect_value(t, s.sel, 0)
	testing.expect_value(t, s.hits.n, 3)
}

@(test)
combobox_context_menu_split_button_and_palette :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	s := Drop{sel = -1, picked = -1}
	defer edit.destroy(&s.text)
	build(&gui, &s)

	combo := bf.sub(2, core.Part.Menu)
	click(&gui, 2)
	type(&gui, "ga")
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, combo))
	testing.expect_value(t, bf.focused(&gui), u64(2))
	key(&gui, .Enter)
	testing.expect_value(t, edit.value(&s.text), "Gamma")
	build(&gui, &s)
	testing.expect(t, !menu_open_now(&gui, combo))
	key(&gui, .Down)
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, combo))
	key(&gui, .Escape)
	build(&gui, &s)
	testing.expect(t, !menu_open_now(&gui, combo))
	testing.expect_value(t, bf.focused(&gui), u64(2))

	ctx := bf.sub(3, core.Part.Menu)
	r := rect_of(&gui, 3)
	point(&gui, .Move, r.x + 30, r.y + 30)
	point(&gui, .Down, r.x + 30, r.y + 30, .Secondary)
	point(&gui, .Up, r.x + 30, r.y + 30, .Secondary)
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, ctx))
	panel := rect_of(&gui, bf.sub(ctx, core.Part.Panel))
	testing.expect(t, panel.x == r.x + 30 && panel.y == r.y + 30)
	key(&gui, .End)
	key(&gui, .Space)
	testing.expect_value(t, s.picked, 4)
	build(&gui, &s)
	testing.expect(t, !menu_open_now(&gui, ctx))

	click(&gui, 4)
	testing.expect_value(t, s.hits, Hits{1, 4})
	click(&gui, bf.sub(4, core.Part.Toggle))
	build(&gui, &s)
	split := bf.sub(4, core.Part.Menu)
	testing.expect(t, menu_open_now(&gui, split))
	key(&gui, .Up) // from Delta, where the last pick left the cursor, over the separator
	key(&gui, .Enter)
	testing.expect_value(t, s.picked, 2)
	testing.expect_value(t, s.hits, Hits{2, split})

	build(&gui, &s)
	s.palette = true
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, 5))
	type(&gui, "alp")
	key(&gui, .Enter)
	testing.expect_value(t, s.picked, 0)
	testing.expect(t, !s.palette)
	s.palette = true
	build(&gui, &s)
	key(&gui, .Escape)
	testing.expect(t, !s.palette)
}

@(test)
popups_keep_the_focus_and_tab_inside :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	s := Drop{sel = -1, picked = -1}
	defer edit.destroy(&s.text)
	menu := bf.sub(1, core.Part.Menu)
	for id in ([]u64{menu, 5}) {
		build(&gui, &s)
		if id == 5 {
			s.palette = true
		} else {
			click(&gui, 1)
		}
		build(&gui, &s)
		list := bf.sub(id, core.Part.Row)
		for shift in ([]bool{false, true, false}) {
			key(&gui, .Tab, shift = shift)
			testing.expectf(t, bf.focused(&gui) == list, "%v: Tab left the popup for %v", id, bf.focused(&gui))
		}
		// The search line cannot hold the focus.
		panel := rect_of(&gui, bf.sub(id, core.Part.Panel))
		click_at(&gui, panel.x + 40, panel.y + 12)
		testing.expect_value(t, bf.focused(&gui), list)
		key(&gui, .Escape)
		build(&gui, &s)
		testing.expectf(t, !menu_open_now(&gui, id), "%v: Escape", id)
	}
}

@(test)
click_after_typing_picks_the_row_that_is_shown :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	s := Drop{sel = -1, picked = -1}
	defer edit.destroy(&s.text)
	menu := bf.sub(1, core.Part.Menu)
	row := core.row_height(core.dark_theme())
	// "del" leaves only Delta, but the tree on screen still shows Alpha first and Gamma third.
	for c in ([]struct {
		at: f32,
		want: int,
	}{{0.5, 0}, {2.5, 2}}) {
		s.sel = -1
		build(&gui, &s)
		click(&gui, 1)
		build(&gui, &s)
		r := rect_of(&gui, bf.sub(menu, core.Part.Row))
		type(&gui, "del")
		click_at(&gui, r.x + 20, r.y + row * c.at)
		testing.expect_value(t, s.sel, c.want)
	}
}

@(private = "file")
LONG := [12]string{"Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven"}

@(private = "file")
Long :: struct {
	sel:  int,
	hits: Hits,
}

@(private = "file")
long_build :: proc(gui: ^bf.UI, s: ^Long) {
	page := test_page(gui)
	dropdown(page, core.dark_theme(), 1, options(gui, LONG[:]), &s.sel, {
		max_rows = 3, on = hit, user = &s.hits, style = {width = 200},
	})
	bf.finish(gui)
}

@(test)
long_dropdown_scrolls_to_clicks_and_far_picks :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	s := Long{sel = -1}
	menu := bf.sub(1, core.Part.Menu)
	long_build(&gui, &s)
	click(&gui, 1)
	long_build(&gui, &s)
	for _ in 0 ..< 5 do key(&gui, .Down)
	r := rect_of(&gui, bf.sub(menu, core.Part.Row))
	click_at(&gui, r.x + 20, r.y + core.row_height(core.dark_theme()) * 0.5)
	testing.expect_value(t, s.sel, 0)
	testing.expect_value(t, s.hits, Hits{1, menu})

	s.sel = 10
	long_build(&gui, &s)
	click(&gui, 1)
	long_build(&gui, &s)
	list := rect_of(&gui, bf.sub(menu, core.Part.Row))
	row := core.row_height(core.dark_theme())
	testing.expect(t, menu_open_now(&gui, menu))
	testing.expect(t, near(bf.kept(&gui, menu, Popup).scroll.y, 10 * row + row - list.h), "far selection is visible")
}

@(test)
a_release_after_a_rebuild_picks_only_the_option_pressed :: proc(t: ^testing.T) {
	for changed in ([]bool{true}) {
		gui := test_ui(t)
		defer bf.destroy(&gui)
		s := Drop{sel = -1}
		defer edit.destroy(&s.text)
		menu := bf.sub(1, core.Part.Menu)
		build(&gui, &s)
		click(&gui, 1)
		build(&gui, &s)
		at := rect_of(&gui, bf.sub(menu, core.Part.Row))
		y := at.y + core.row_height(core.dark_theme()) * 0.5
		point(&gui, .Move, at.x + 20, y)
		point(&gui, .Down, at.x + 20, y)
		if changed do type(&gui, "del")
		build(&gui, &s)
		point(&gui, .Up, at.x + 20, y)
		testing.expectf(t, s.sel == (-1 if changed else 0), "changed %v: picked %v", changed, s.sel)
		testing.expect_value(t, s.hits.n, 0 if changed else 1)
	}
}

@(test)
flag_opened_dropdowns_anchor_under_their_trigger :: proc(t: ^testing.T) {
	th := core.dark_theme()
	menu := bf.sub(1, core.Part.Menu)
	build :: proc(gui: ^bf.UI, th: core.Theme, sel: ^int, open: ^bool) {
		dropdown(test_page(gui), th, 1, ITEMS, sel, {open = open, style = {width = 200}})
		bf.finish(gui)
	}
	for initially_open in ([]bool{false, true}) {
		gui := test_ui(t)
		defer bf.destroy(&gui)
		sel, open := -1, initially_open
		build(&gui, th, &sel, &open)
		if initially_open {
			testing.expect(t, gui.dirty, "first-frame open asks for the trigger anchor frame")
			build(&gui, th, &sel, &open)
		} else {
			testing.expect(t, !menu_open_now(&gui, menu))
			open = true
			build(&gui, th, &sel, &open)
			build(&gui, th, &sel, &open)
		}
		testing.expect(t, menu_open_now(&gui, menu))
		panel, trigger := rect_of(&gui, bf.sub(menu, core.Part.Panel)), rect_of(&gui, 1)
		testing.expect(t, near(panel.x, trigger.x) && near(panel.y, trigger.y + trigger.h), "the menu sits under its trigger")
		open = false
		build(&gui, th, &sel, &open)
		testing.expect(t, !menu_open_now(&gui, menu))
	}
}

@(test)
flag_opened_combobox_and_split_menu_anchor_under_their_controls :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	text: edit.Edit
	defer edit.destroy(&text)
	sel, combo_open, split_open := -1, false, false
	build :: proc(gui: ^bf.UI, text: ^edit.Edit, sel: ^int, combo_open, split_open: ^bool) -> bf.Element {
		page := test_page(gui)
		box := combobox(page, core.dark_theme(), 2, text, ITEMS, {open = combo_open, style = {width = 200}})
		split_button(page, core.dark_theme(), 4, "Run", ITEMS, sel, {open = split_open})
		bf.finish(gui)
		return box
	}
	build(&gui, &text, &sel, &combo_open, &split_open)
	combo_open = true
	build(&gui, &text, &sel, &combo_open, &split_open)
	box := build(&gui, &text, &sel, &combo_open, &split_open)
	field := bf.bounds(box)
	combo := rect_of(&gui, bf.sub(bf.sub(2, core.Part.Menu), core.Part.Panel))
	testing.expect(t, near(combo.x, field.x) && near(combo.y, field.y + field.h), "menu anchors under combobox")
	combo_open, split_open = false, true
	build(&gui, &text, &sel, &combo_open, &split_open)
	build(&gui, &text, &sel, &combo_open, &split_open)
	main := rect_of(&gui, 4)
	split := rect_of(&gui, bf.sub(bf.sub(4, core.Part.Menu), core.Part.Panel))
	testing.expect(t, near(split.x, main.x) && near(split.y, main.y + main.h), "menu anchors under split button")
}

@(test)
a_flag_closed_by_the_caller_restores_the_focus_and_clears_the_search :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sel, open := -1, false
	menu := bf.sub(1, core.Part.Menu)
	build :: proc(gui: ^bf.UI, th: core.Theme, sel: ^int, open: ^bool) {
		dropdown(test_page(gui), th, 1, ITEMS, sel, {search = true, open = open, style = {width = 200}})
		bf.finish(gui)
	}
	build(&gui, th, &sel, &open)
	testing.expect(t, bf.focus(&gui, 1))
	build(&gui, th, &sel, &open)
	open = true
	build(&gui, th, &sel, &open)
	build(&gui, th, &sel, &open)
	testing.expect_value(t, bf.focused(&gui), bf.sub(menu, core.Part.Row))
	type(&gui, "DEL")
	build(&gui, th, &sel, &open)
	testing.expect_value(t, edit.value(&bf.kept(&gui, menu, Popup).filter), "DEL")

	open = false
	build(&gui, th, &sel, &open)
	testing.expect(t, !menu_open_now(&gui, menu))
	testing.expect_value(t, bf.focused(&gui), u64(1))
	testing.expect_value(t, edit.value(&bf.kept(&gui, menu, Popup).filter), "")
}

@(test)
dropdown_picks_once_for_two_clicks_in_one_batch :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	h, sel, open := Hits{}, -1, true
	build :: proc(gui: ^bf.UI, sel: ^int, open: ^bool, h: ^Hits) {
		dropdown(test_page(gui), core.dark_theme(), 1, ITEMS, sel, {
			open = open, on = hit, user = h, style = {width = 200},
		})
		bf.finish(gui)
	}
	build(&gui, &sel, &open, &h)
	build(&gui, &sel, &open, &h)
	r := rect_of(&gui, bf.sub(bf.sub(1, core.Part.Menu), core.Part.Row))
	click_at(&gui, r.x + 20, r.y + 14)
	click_at(&gui, r.x + 20, r.y + 14)
	testing.expect_value(t, h.n, 1)
	testing.expect_value(t, sel, 0)
	p := bf.kept(&gui, bf.sub(1, core.Part.Menu), Popup)
	testing.expect(t, p != nil && p.filter.bytes.allocator == gui.allocator, "search keeps the UI allocator")
}

@(test)
menu_release_skips_a_row_disabled_after_the_press :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	h, sel, open := Hits{}, -1, true
	enabled := []Option{{label = "One"}, {label = "Two"}}
	disabled := []Option{{label = "One"}, {label = "Two", disabled = true}}
	build :: proc(gui: ^bf.UI, items: []Option, sel: ^int, open: ^bool, h: ^Hits) {
		dropdown(test_page(gui), core.dark_theme(), 1, items, sel, {
			open = open, on = hit, user = h, style = {width = 200},
		})
		bf.finish(gui)
	}
	build(&gui, enabled, &sel, &open, &h)
	build(&gui, enabled, &sel, &open, &h)
	list := bf.sub(bf.sub(1, core.Part.Menu), core.Part.Row)
	r := rect_of(&gui, list)
	point(&gui, .Move, r.x + 20, r.y + 42)
	point(&gui, .Down, r.x + 20, r.y + 42)
	build(&gui, disabled, &sel, &open, &h)
	point(&gui, .Up, r.x + 20, r.y + 42)
	testing.expect_value(t, h.n, 0)
	testing.expect_value(t, sel, -1)
}

@(test)
command_palette_fuzzy_ranks_maps_selection_and_restores_focus :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	open, picked := true, -1
	_ = test_page(&gui, 0, 0)
	command_palette(&gui, core.dark_theme(), 90, &open, ITEMS, &picked)
	bf.finish(&gui)
	testing.expect(t, rect_of(&gui, bf.sub(90, core.Part.Panel)).w >= 0)
	open, picked = false, 1
	items := []Option{
		{label = "Gamma"},
		{label = "Giant Map", category = "Sources"},
		{label = "Alpha"},
	}
	root := test_page(&gui)
	controls.button(root, core.dark_theme(), 88, "Return focus")
	bf.finish(&gui)
	click(&gui, 88)
	build_palette :: proc(gui: ^bf.UI, open: ^bool, items: []Option, picked: ^int) {
		controls.button(test_page(gui), core.dark_theme(), 88, "Return focus")
		command_palette(gui, core.dark_theme(), 89, open, items, picked, {width = 410})
		bf.finish(gui)
	}
	build_palette(&gui, &open, items, &picked)
	open = true
	build_palette(&gui, &open, items, &picked)
	testing.expect_value(t, rect_of(&gui, bf.sub(89, core.Part.Panel)).w, f32(410))
	type(&gui, "gma")
	key(&gui, .Enter)
	testing.expect(t, !open && picked == 1)
	open = true
	build_palette(&gui, &open, items, &picked)
	type(&gui, "gma")
	key(&gui, .Down)
	key(&gui, .Enter)
	testing.expect(t, !open && picked == 0)
	open = true
	build_palette(&gui, &open, items, &picked)
	type(&gui, "src")
	key(&gui, .Enter)
	testing.expect(t, !open && picked == 1)
	open = true
	build_palette(&gui, &open, items, &picked)
	key(&gui, .Escape)
	build_palette(&gui, &open, items, &picked)
	testing.expect(t, !open)
	testing.expect_value(t, bf.focused(&gui), u64(88))
	open = true
	build_palette(&gui, &open, items, &picked)
	controls.edit_set(&bf.kept(&gui, 89, Popup).filter, "gma")
	build_palette(&gui, &open, items, &picked)
	p := bf.kept(&gui, 89, Popup)
	key_before := p.fuzzy_key
	build_palette(&gui, &open, items, &picked)
	testing.expect_value(t, p.fuzzy_key, key_before)
	items[0].label = "Closed Data"
	build_palette(&gui, &open, items, &picked)
	testing.expect(t, p.fuzzy_key != key_before && len(p.ranked) == 1 && p.ranked[0].index == 1)
}

@(test)
context_menu_receives_secondary_click_over_button :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	open := false
	hits: Hits
	th := core.dark_theme()
	area := context_menu(test_page(&gui), th, 7, ITEMS, nil, {open = &open, style = {height = 80}})
	controls.button(area, th, 8, "Action", style = {on_click = hit, user = &hits})
	bf.finish(&gui)
	click(&gui, 8)
	testing.expect_value(t, hits.n, 1)
	testing.expect(t, !open)
	r := rect_of(&gui, 8)
	point(&gui, .Down, r.x + 4, r.y + 4, .Secondary)
	point(&gui, .Up, r.x + 4, r.y + 4, .Secondary)
	testing.expect(t, open)
	testing.expect_value(t, hits.n, 1)
}
