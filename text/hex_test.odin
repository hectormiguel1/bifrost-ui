#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:input"
import bft "bifrost:text"
import "core:testing"
import "../core"

@(private = "file") Hex_Rig :: struct {
	gui: bf.UI,
	data: [4096]u8,
	sel: [2]int,
	calls: int,
	last: [2]int,
}
@(private = "file") hex_record :: proc(user: rawptr, sel: [2]int) {
	r := cast(^Hex_Rig)user
	r.calls += 1
	r.last = sel
}

@(private = "file") hex_build :: proc(r: ^Hex_Rig) {
	hex_view(test_page(&r.gui, 800, 300), core.dark_theme(), 1, r.data[:], {
		selection = &r.sel, height = 120, on_select = hex_record, user = r,
	})
	bf.finish(&r.gui)
}

@(private = "file") hex_click :: proc(r: ^Hex_Rig, index: int) {
	cw, _ := bft.measure(&r.gui.font, "0", core.dark_theme().font.body, mono = true)
	click_at(&r.gui, HEX_PAD + (HEX_ADDRESS + f32(index % 16) * 3 + 1) * cw, (f32(index / 16) + 0.5) * 24)
}

@(test)
hex_view_navigation_and_selection_reporting :: proc(t: ^testing.T) {
	r := Hex_Rig{gui = test_ui(t), sel = {0, -1}}
	defer bf.destroy(&r.gui)
	hex_build(&r)
	hex_click(&r, 18)
	hex_build(&r)
	testing.expect(t, r.sel == {18, 18} && r.calls == 1 && r.last == {18, 18})
	for s, i in ([]struct{
		k: input.Key,
		ctrl: bool,
		want, calls: int,
	}{
		{.Home, false, 16, 2}, {.Home, false, 16, 2}, {.End, false, 31, 3},
		{.Home, true, 0, 4}, {.End, true, 4095, 5}, {.Page_Up, false, 4015, 6},
		{.Page_Down, false, 4095, 7}, {.Page_Down, false, 4095, 7}, {.Page_Up, false, 4015, 8},
	}) {
		key(&r.gui, s.k, false, s.ctrl)
		hex_build(&r)
		testing.expectf(t, r.sel == {s.want, s.want} && r.calls == s.calls, "step %d: %v (%d)", i, r.sel, r.calls)
	}
	key(&r.gui, .End, false, true)
	hex_build(&r)
	testing.expect_value(t, bf.kept(&r.gui, 1, Hex_State).scroll.y, f32(6024))
	key(&r.gui, .Left, false, true)
	hex_build(&r)
	testing.expect_value(t, r.sel, [2]int{4095, 4095})
	key(&r.gui, .Home, false, true)
	hex_build(&r)
	hex_click(&r, 40)
	hex_build(&r)
	key(&r.gui, .Home, true)
	hex_build(&r)
	testing.expect_value(t, r.sel, [2]int{32, 40})
	r.calls = 0
	for c in ([]struct{
		ext: [2]int,
		k: input.Key,
		want: [2]int,
	}{
		{{200, 200}, .Right, {201, 201}}, {{0, -1}, .Right, {1, 1}}, {{5000, 5000}, .Home, {4080, 4080}},
	}) {
		r.sel = c.ext
		hex_build(&r)
		if c.ext == {200, 200} do testing.expect(t, bf.kept(&r.gui, 1, Hex_State).scroll.y == 192 && r.calls == 0)
		key(&r.gui, c.k)
		hex_build(&r)
		testing.expect_value(t, r.sel, c.want)
	}
	key(&r.gui, .Right, false, true)
	hex_build(&r)
	testing.expect_value(t, r.sel, [2]int{4080, 4080})
}

@(test)
hex_view_reveals_selection_cursor_and_cache :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	data: [4096]u8
	sel := [2]int{4095, 4095}
	for _ in 0 ..< 2 {
		hex_view(test_page(&gui, 640, 120), core.dark_theme(), 1, data[:], {selection = &sel})
		bf.finish(&gui)
	}
	s := bf.kept(&gui, 1, Hex_State)
	testing.expect(t, s.scroll.limit > 0 && s.scroll.y == s.scroll.limit)
	cursor := 3500
	hex_view(test_page(&gui), core.dark_theme(), 2, data[:], {cursor = &cursor, height = 120})
	bf.finish(&gui)
	testing.expect(t, bf.kept(&gui, 2, Hex_State).scroll.y > 0 && bf.focus(&gui, 2))
	key(&gui, .Left)
	testing.expect_value(t, cursor, 3499)
	cursor = 33
	hex_view(test_page(&gui), core.dark_theme(), 2, data[:], {cursor = &cursor, height = 120})
	bf.finish(&gui)
	key(&gui, .Right)
	testing.expect_value(t, cursor, 34)
	build :: proc(gui: ^bf.UI, th: core.Theme, data: []u8, sel: ^[2]int) -> uint {
		hex_view(test_page(gui), th, 3, data, {selection = sel, height = 120})
		bf.finish(gui)
		return gui.frame.total_used
	}
	small: [512]u8
	for &b, i in small do b = u8(i)
	csel := [2]int{0, -1}
	cold := build(&gui, core.dark_theme(), small[:], &csel)
	warm := build(&gui, core.dark_theme(), small[:], &csel)
	testing.expect(t, warm < cold && shown(&gui, "00000010") == 1)
	csel = {2, 2}
	build(&gui, core.dark_theme(), small[:], &csel)
	testing.expect(t, gui.layout_cache.replaying && count_color(gui.quads, core.dark_theme().colors.selected) == 2)
	small[0] = 'A'
	build(&gui, core.dark_theme(), small[:], &csel)
	testing.expect(t, shown(&gui, "A...............") == 1 && gui.layout_cache.replaying)
	dark := build(&gui, core.dark_theme(), small[:], &csel)
	light := build(&gui, core.light_theme(), small[:], &csel)
	again := build(&gui, core.light_theme(), small[:], &csel)
	testing.expect(t, light > dark && again < light)
	csel = {480, 480}
	build(&gui, core.dark_theme(), small[:], &csel)
	testing.expect(t, shown(&gui, "000001E0") == 1 && shown(&gui, "00000000") == 0)
	csel = {0, 0}
	build(&gui, core.dark_theme(), small[:], &csel)
	testing.expect(t, shown(&gui, "00000000") == 1 && shown(&gui, "000001E0") == 0)
}
