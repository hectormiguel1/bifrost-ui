#+build !js
package ui_text

import bf "bifrost:."
import bft "bifrost:text"
import "core:testing"
import "../core"

// Rows are 24 high and five show in a 120 high view, so a page is five rows of 16 bytes.
@(private = "file")
Hex_Nav_Rig :: struct {
	gui:   bf.UI,
	data:  [4096]u8,
	sel:   [2]int,
	calls: int,
	last:  [2]int,
}

@(private = "file")
nav_build :: proc(r: ^Hex_Nav_Rig) {
	o := Hex{selection = &r.sel, height = 120, on_select = nav_record, user = r}
	hex_view(test_page(&r.gui, 800, 300), core.dark_theme(), 1, r.data[:], o)
	bf.finish(&r.gui)
}

@(private = "file")
nav_record :: proc(user: rawptr, sel: [2]int) {
	r := cast(^Hex_Nav_Rig)user
	r.calls += 1
	r.last = sel
}

// The middle of the hex pair of a byte.
@(private = "file")
nav_click :: proc(r: ^Hex_Nav_Rig, index: int) {
	cw, _ := bft.measure(&r.gui.font, "0", core.dark_theme().font.body, mono = true)
	x := HEX_PAD + (HEX_ADDRESS + f32(index % 16) * 3 + 1) * cw
	click_at(&r.gui, x, (f32(index / 16) + 0.5) * 24)
}

@(test)
hex_view_home_end_and_page_keys_move_the_cursor :: proc(t: ^testing.T) {
	r := Hex_Nav_Rig{gui = test_ui(t), sel = {0, -1}}
	defer bf.destroy(&r.gui)
	nav_build(&r)
	nav_click(&r, 18)
	nav_build(&r)
	testing.expect_value(t, r.sel, [2]int{18, 18})

	// Home and End stay in the row: byte 16 is its first, byte 31 its last.
	Step :: struct {
		key:   enum {Home, End, Ctrl_Home, Ctrl_End, Page_Up, Page_Down},
		want:  int,
		calls: int,
	}
	for s, i in ([]Step {
		{.Home, 16, 2}, {.Home, 16, 2}, {.End, 31, 3}, {.Ctrl_Home, 0, 4}, {.Ctrl_End, 4095, 5},
		{.Page_Up, 4015, 6}, {.Page_Down, 4095, 7}, {.Page_Down, 4095, 7}, {.Page_Up, 4015, 8},
	}) {
		switch s.key {
		case .Home:      key(&r.gui, .Home)
		case .End:       key(&r.gui, .End)
		case .Ctrl_Home: key(&r.gui, .Home, false, true)
		case .Ctrl_End:  key(&r.gui, .End, false, true)
		case .Page_Up:   key(&r.gui, .Page_Up)
		case .Page_Down: key(&r.gui, .Page_Down)
		}
		nav_build(&r)
		testing.expectf(t, r.sel == [2]int{s.want, s.want}, "step %d %v: %v", i, s.key, r.sel)
		testing.expectf(t, r.calls == s.calls, "step %d %v reported %d calls, want %d", i, s.key, r.calls, s.calls)
	}

	// The view follows the cursor to the last row: its top is 6120 and 6024 shows it at the bottom.
	key(&r.gui, .End, false, true)
	nav_build(&r)
	testing.expect_value(t, bf.kept(&r.gui, 1, Hex_State).scroll.y, f32(6024))

	// Ctrl on the arrows stays a no-op. Shift extends from the pivot, here byte 40 from Home's row.
	key(&r.gui, .Left, false, true)
	nav_build(&r)
	testing.expect_value(t, r.sel, [2]int{4095, 4095})
	key(&r.gui, .Home, false, true)
	nav_build(&r)
	nav_click(&r, 40)
	nav_build(&r)
	key(&r.gui, .Home, true)
	nav_build(&r)
	testing.expect_value(t, r.sel, [2]int{32, 40})
}

@(test)
hex_view_follows_an_external_selection :: proc(t: ^testing.T) {
	r := Hex_Nav_Rig{gui = test_ui(t), sel = {0, -1}}
	defer bf.destroy(&r.gui)
	nav_build(&r)
	nav_click(&r, 0) // focuses the view, so keys reach it
	nav_build(&r)
	r.calls = 0

	// Byte 200 sits in row 12, at 288. A 120 high view scrolls to 192 so that row is the last shown.
	r.sel = {200, 200}
	nav_build(&r)
	testing.expect_value(t, bf.kept(&r.gui, 1, Hex_State).scroll.y, f32(192))
	testing.expect_value(t, r.sel, [2]int{200, 200})
	testing.expect_value(t, r.calls, 0) // the caller's own write is not reported back

	// The arrows continue from the external cursor, not from where the view was before.
	key(&r.gui, .Right)
	nav_build(&r)
	testing.expect_value(t, r.sel, [2]int{201, 201})
	testing.expect_value(t, r.calls, 1)

	// An empty external selection puts the cursor on its first byte.
	r.sel = {0, -1}
	nav_build(&r)
	key(&r.gui, .Right)
	nav_build(&r)
	testing.expect_value(t, r.sel, [2]int{1, 1})

	// A selection past the end of the data is clamped to the last byte for navigation.
	r.sel = {5000, 5000}
	nav_build(&r)
	key(&r.gui, .Home)
	nav_build(&r)
	testing.expect_value(t, r.sel, [2]int{4080, 4080})
}

@(test)
hex_view_reports_only_user_selection_changes :: proc(t: ^testing.T) {
	r := Hex_Nav_Rig{gui = test_ui(t), sel = {0, -1}}
	defer bf.destroy(&r.gui)
	nav_build(&r)
	nav_click(&r, 18)
	nav_build(&r)
	testing.expect_value(t, r.calls, 1)
	testing.expect_value(t, r.last, [2]int{18, 18})

	// A key that leaves the selection where it was reports nothing.
	key(&r.gui, .Left, false, true)
	nav_build(&r)
	key(&r.gui, .Right)
	nav_build(&r)
	testing.expect_value(t, r.calls, 2)
	testing.expect_value(t, r.last, [2]int{19, 19})
	key(&r.gui, .Right, false, true)
	nav_build(&r)
	testing.expect_value(t, r.calls, 2)
}

@(test)
hex_reveals_initial_selection_after_measure :: proc(t: ^testing.T) {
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
}

@(test)
hex_single_cursor_round_trip :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	data: [4096]u8
	cursor := 3500
	hex_view(test_page(&gui), core.dark_theme(), 1, data[:], {cursor = &cursor, height = 120})
	bf.finish(&gui)
	testing.expect(t, bf.kept(&gui, 1, Hex_State).scroll.y > 0)
	testing.expect(t, bf.focus(&gui, 1))
	key(&gui, .Left)
	testing.expect_value(t, cursor, 3499)
	cursor = 33
	hex_view(test_page(&gui), core.dark_theme(), 1, data[:], {cursor = &cursor, height = 120})
	bf.finish(&gui)
	key(&gui, .Right)
	testing.expect_value(t, cursor, 34)
}
