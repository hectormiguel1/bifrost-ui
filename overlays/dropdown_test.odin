#+build !js
package overlays

import bf "bifrost:."
import "bifrost:edit"
import "core:strings"
import "core:testing"
import "../controls"
import "../core"

// The lowered needle must find what contains_fold finds, including the first-byte shortcut and past the buffer.
@(test)
fold_contains_matches_contains_fold :: proc(t: ^testing.T) {
	long := strings.repeat("ab", 70) // past the needle buffer
	defer delete(long)
	hays := []string{"", "Disk full", "disk FULL!", "xdisk", "dis", "\u00c4\u00d6 disk", "@[`{}", "a\x7fA", "ABABAB"}
	needles := []string{"", "disk", "DISK", "full", "k f", "@[", "`{", "zz", "disk full!", "a", "ab", long}
	for h in hays {
		for nd in needles {
			f: Fold_Needle
			fold_set(&f, nd)
			testing.expectf(t, fold_contains(h, &f) == contains_fold(h, nd), "%q in %q", nd, h)
		}
	}
}

// ASCII folding written out per byte, as the reference for the differential test below.
@(private = "file")
ref_lower :: proc(b: u8) -> u8 {
	return b | 0x20 if b >= 'A' && b <= 'Z' else b
}

@(private = "file")
ref_contains :: proc(s, nd: string) -> bool {
	outer: for i in 0 ..= len(s) - len(nd) {
		for j in 0 ..< len(nd) {
			if ref_lower(s[i + j]) != ref_lower(nd[j]) do continue outer
		}
		return true
	}
	return false
}

@(private = "file")
fold_check :: proc(t: ^testing.T, hay, nd: string) {
	f: Fold_Needle
	fold_set(&f, nd)
	testing.expectf(t, fold_contains(hay, &f) == ref_contains(hay, nd), "%q in %q", nd, hay)
}

// Every byte value, in both cases, as a needle and between other bytes; then needles of every length
// up to 40 cut from the bytes at every third start, with a prefix before each so the match ends the
// haystack. Needles past the 128-byte buffer take the contains_fold path.
@(test)
fold_contains_agrees_with_a_plain_fold_scan :: proc(t: ^testing.T) {
	all, other: [256]u8
	for i in 0 ..< 256 {
		all[i] = u8(i)
		other[i] = (u8(i) ~ 0x20) if ref_lower(u8(i)) >= 'a' && ref_lower(u8(i)) <= 'z' else u8(i)
	}
	hay, flip := string(all[:]), string(other[:])
	for i in 0 ..< 256 {
		b := u8(i)
		fold_check(t, string([]u8{b}), string([]u8{b}))
		fold_check(t, string([]u8{'x', b, '@'}), string([]u8{b ~ 0x20}))
		fold_check(t, string([]u8{'[', '`', b}), string([]u8{b}))
	}
	buf: [256]u8
	for start := 0; start < 256; start += 3 {
		for n in 1 ..= 40 {
			if start + n > 256 do break
			for nd in ([2]string{hay[start:start + n], flip[start:start + n]}) {
				fold_check(t, hay, nd)
				fold_check(t, flip, nd)
				for p in ([4]int{0, 1, 3, 17}) {
					copy(buf[:p], hay)
					copy(buf[p:], nd)
					fold_check(t, string(buf[:p + len(nd)]), nd)
				}
			}
		}
	}
	fold_check(t, "", "")
	fold_check(t, hay, "")
	fold_check(t, "", "a")
	fold_check(t, hay, hay[:1])
	fold_check(t, hay, flip[:1])
	// Past the buffer: a needle of 128 bytes, found with a prefix and in a different case, and one of 129.
	fold_check(t, hay[:128], flip[:128])
	copy(buf[:5], hay[:5])
	long := string(buf[:5 + 128])
	copy(buf[5:], hay[:128])
	fold_check(t, long, hay[:128])
	fold_check(t, long, hay[:129])
	fold_check(t, hay[:128], hay[:129])
	fold_check(t, hay[:129], hay[:129])
	fold_check(t, hay[:129], flip[:129])
}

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
	dropdown(page, th, 1, ITEMS, &s.sel, {search = true, placeholder = "Pick", on = hit, user = &s.hits, style = {width = 200}})
	combobox(page, th, 2, &s.text, ITEMS, {style = {width = 200}})
	area := context_menu(page, th, 3, ITEMS, &s.picked, {style = {height = 60, bg = th.colors.raised}})
	bf.label(area, "secondary click here")
	split_button(page, th, 4, "Run", ITEMS, &s.picked, {on = hit, user = &s.hits, style = {on_click = hit, user = &s.hits}})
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

	// A click opens it and the list takes the focus. Down skips the disabled option.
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

	// Down on the focused trigger opens it. Typing filters; Enter takes the only match.
	key(&gui, .Down)
	build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, menu))
	type(&gui, "DEL")
	build(&gui, &s)
	testing.expect_value(t, rect_of(&gui, list).h, core.row_height(core.dark_theme())) // one row left
	key(&gui, .Enter)
	testing.expect_value(t, s.sel, 4)
	build(&gui, &s)

	// Escape and a click outside close without a pick. Home and End reach the ends.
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

	// A click on a disabled option or the separator does nothing; a click on an option picks it.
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

	// Typing opens the list under the field and filters it. Enter takes the match into the text.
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

	// A secondary click opens the menu at the pointer. Up wraps nowhere: End goes to the last option.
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

	// The main half runs the action, the chevron opens the menu.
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

	// The palette opens from a flag, filters as typed and clears the flag on a pick.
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
	for c in ([]struct {at: f32, want: int}{{0.5, 0}, {2.5, 2}}) {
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

// A dropdown of twelve options that shows three rows at a time.
@(private = "file")
long_build :: proc(gui: ^bf.UI, s: ^Long) {
	page := test_page(gui)
	dropdown(page, core.dark_theme(), 1, options(gui, LONG[:]), &s.sel, {max_rows = 3, on = hit, user = &s.hits, style = {width = 200}})
	bf.finish(gui)
}

@(test)
keys_that_scroll_the_list_then_a_click_picks_the_row_on_screen :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	s := Long{sel = -1}
	menu := bf.sub(1, core.Part.Menu)
	long_build(&gui, &s)
	click(&gui, 1)
	long_build(&gui, &s)
	testing.expect(t, menu_open_now(&gui, menu))
	// Five Downs scroll the list to its fifth row. Nothing is rebuilt before the click, which lands on the
	// row still drawn at the top: Zero.
	for _ in 0 ..< 5 do key(&gui, .Down)
	r := rect_of(&gui, bf.sub(menu, core.Part.Row))
	click_at(&gui, r.x + 20, r.y + core.row_height(core.dark_theme()) * 0.5)
	testing.expect_value(t, s.sel, 0)
	testing.expect_value(t, s.hits, Hits{1, menu})
}

// A press on a row, then a filter that moves another option into that row, a rebuild, and a release there.
// Without the filter the release picks the option pressed; with it, nothing is picked.
@(test)
a_release_after_a_rebuild_picks_only_the_option_pressed :: proc(t: ^testing.T) {
	for changed in ([]bool{false, true}) {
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
dropdown_open_flag_shows_the_menu_under_its_trigger :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sel, open := -1, false
	menu := bf.sub(1, core.Part.Menu)
	build :: proc(gui: ^bf.UI, th: core.Theme, sel: ^int, open: ^bool) {
		dropdown(test_page(gui), th, 1, ITEMS, sel, {open = open, style = {width = 200}})
		bf.finish(gui)
	}
	build(&gui, th, &sel, &open)
	testing.expect(t, !menu_open_now(&gui, menu))

	// The trigger's paint places the menu, so it lands under the trigger on the frame after the flag is set.
	open = true
	build(&gui, th, &sel, &open)
	build(&gui, th, &sel, &open)
	testing.expect(t, menu_open_now(&gui, menu))
	panel, trigger := rect_of(&gui, bf.sub(menu, core.Part.Panel)), rect_of(&gui, 1)
	testing.expect(t, near(panel.x, trigger.x) && near(panel.y, trigger.y + trigger.h), "the menu sits under the trigger")

	open = false
	build(&gui, th, &sel, &open)
	testing.expect(t, !menu_open_now(&gui, menu))
}

// A flag already set on the first frame places the menu at the zero anchor, as no trigger has painted yet.
// The trigger's paint then records its bounds and asks for a frame, so the menu lands under the trigger
// without a second caller frame.
@(test)
flag_open_on_the_first_frame_asks_for_the_next_frame :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sel, open := -1, true
	menu := bf.sub(1, core.Part.Menu)
	build :: proc(gui: ^bf.UI, th: core.Theme, sel: ^int, open: ^bool) {
		dropdown(test_page(gui), th, 1, ITEMS, sel, {open = open, style = {width = 200}})
		bf.finish(gui)
	}
	build(&gui, th, &sel, &open)
	testing.expect(t, gui.dirty, "the trigger's paint moved the anchor, so the menu needs another frame")
	build(&gui, th, &sel, &open)
	panel, trigger := rect_of(&gui, bf.sub(menu, core.Part.Panel)), rect_of(&gui, 1)
	testing.expect(t, near(panel.x, trigger.x) && near(panel.y, trigger.y + trigger.h), "the menu sits under the trigger")
}

// combobox and split_button place a flag-opened menu under their trigger too.
@(test)
flag_open_combobox_and_split_button_sit_under_their_trigger :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sel := -1
	text: edit.Edit
	defer edit.destroy(&text)
	open_combo, open_split := false, false
	// Returns the combobox's box: its id is the field inside, and the menu anchors to the box.
	build :: proc(gui: ^bf.UI, th: core.Theme, sel: ^int, text: ^edit.Edit, open_combo, open_split: ^bool) -> bf.Element {
		page := test_page(gui)
		box := combobox(page, th, 2, text, ITEMS, {open = open_combo, style = {width = 200}})
		split_button(page, th, 4, "Run", ITEMS, sel, {open = open_split})
		bf.finish(gui)
		return box
	}
	// One menu at a time: a flag-opened list takes the focus, and that closes the other one.
	build(&gui, th, &sel, &text, &open_combo, &open_split)
	open_combo = true
	build(&gui, th, &sel, &text, &open_combo, &open_split)
	box := build(&gui, th, &sel, &text, &open_combo, &open_split)
	field := bf.bounds(box)
	combo := rect_of(&gui, bf.sub(bf.sub(2, core.Part.Menu), core.Part.Panel))
	testing.expect(t, near(combo.x, field.x) && near(combo.y, field.y + field.h), "the combobox list sits under its field")

	open_combo, open_split = false, true
	build(&gui, th, &sel, &text, &open_combo, &open_split)
	build(&gui, th, &sel, &text, &open_combo, &open_split)
	main := rect_of(&gui, 4)
	split := rect_of(&gui, bf.sub(bf.sub(4, core.Part.Menu), core.Part.Panel))
	testing.expect(t, near(split.x, main.x) && near(split.y, main.y + main.h), "the split menu sits under the whole control")
}

// A caller who clears the flag closes the menu the way a pick or Escape does: the focus goes back to the
// trigger and the search text clears.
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

// A menu that opens with its cursor on a row far down shows that row. Opening twice does the same.
@(test)
a_menu_opened_on_a_far_pick_scrolls_to_show_it :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	row := core.row_height(core.dark_theme())
	s := Long{sel = 10}
	menu := bf.sub(1, core.Part.Menu)
	long_build(&gui, &s)
	for _ in 0 ..< 2 {
		click(&gui, 1)
		long_build(&gui, &s)
		testing.expect(t, menu_open_now(&gui, menu))
		list := rect_of(&gui, bf.sub(menu, core.Part.Row))
		// "Ten" is row 10. It is the last row the list shows, so the list scrolls to end on it.
		testing.expect(t, near(bf.kept(&gui, menu, Popup).scroll.y, 10 * row + row - list.h), "the picked row is on screen")
		key(&gui, .Escape)
		long_build(&gui, &s)
	}
}

// Two clicks in one batch: the first picks and closes the menu, so the second, which lands on the stale
// rows, must not pick again. The search line's state sits on the UI's allocator.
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

// A row that goes disabled between the press and the release does not pick on the release.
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

// A command palette in an empty viewport has a panel that is not negative wide.
@(test)
command_palette_width_stays_positive_in_an_empty_viewport :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	open, picked := true, -1
	_ = test_page(&gui, 0, 0)
	command_palette(&gui, core.dark_theme(), 5, &open, ITEMS, &picked)
	bf.finish(&gui)
	testing.expect(t, rect_of(&gui, bf.sub(5, core.Part.Panel)).w >= 0)
}

@(test)
command_palette_fuzzy_ranks_maps_selection_and_restores_focus :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	open, picked := false, 1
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
}

@(test)
command_palette_reuses_rankings_and_tracks_mutable_option_text :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	open, picked := true, -1
	items := []Option{{label = "Open File"}, {label = "Close File"}, {label = "Other", description = "Open recent"}}
	build_fn :: proc(gui: ^bf.UI, open: ^bool, items: []Option, picked: ^int) {
		_ = test_page(gui)
		command_palette(gui, core.dark_theme(), 90, open, items, picked)
		bf.finish(gui)
	}
	build_fn(&gui, &open, items, &picked)
	controls.edit_set(&bf.kept(&gui, 90, Popup).filter, "Open")
	build_fn(&gui, &open, items, &picked)
	p := bf.kept(&gui, 90, Popup)
	key_before := p.fuzzy_key
	testing.expect_value(t, len(p.ranked), 2)
	build_fn(&gui, &open, items, &picked)
	testing.expect_value(t, p.fuzzy_key, key_before)
	items[0].label = "Closed Data"
	items[2].description = "é"
	build_fn(&gui, &open, items, &picked)
	testing.expect_value(t, len(p.ranked), 0)

	items[1].category = "Open"
	build_fn(&gui, &open, items, &picked)
	testing.expect(t, len(p.ranked) == 1 && p.ranked[0].index == 1)
	items[1].separator = true
	build_fn(&gui, &open, items, &picked)
	testing.expect_value(t, len(p.ranked), 0)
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
