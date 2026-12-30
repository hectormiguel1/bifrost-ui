#+build !js
package ui_text

import bf "bifrost:."
import "core:testing"
import "../core"

// Cache hits skip the scratch buffers used to format visible labels.
@(private = "file")
hex_frame :: proc(gui: ^bf.UI, th: core.Theme, data: []u8, sel: ^[2]int) -> uint {
	hex_view(test_page(gui), th, 1, data, Hex{selection = sel, height = 120})
	bf.finish(gui)
	return gui.frame.total_used
}

@(private = "file")
code_frame :: proc(gui: ^bf.UI, th: core.Theme, lines: []string) -> uint {
	code_view(test_page(gui), th, 2, lines, Code{height = 120})
	bf.finish(gui)
	return gui.frame.total_used
}

@(test)
hex_rows_replay_unchanged_labels :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	data: [512]u8
	for &b, i in data do b = u8(i)
	sel := [2]int{0, -1}
	cold := hex_frame(&gui, core.dark_theme(), data[:], &sel)
	warm := hex_frame(&gui, core.dark_theme(), data[:], &sel)
	testing.expect(t, warm < cold, "an unchanged frame should replay its labels")
	testing.expect_value(t, shown(&gui, "00000010"), 1)
	sel = {2, 2}
	hex_frame(&gui, core.dark_theme(), data[:], &sel)
	testing.expect(t, gui.layout_cache.replaying && count_color(gui.quads, core.dark_theme().colors.selected) == 2)
	data[0] = 'A'
	hex_frame(&gui, core.dark_theme(), data[:], &sel)
	testing.expect_value(t, shown(&gui, "A..............."), 1)
	testing.expect(t, gui.layout_cache.replaying, "unchanged rows still replay")
}

@(test)
hex_theme_change_rebuilds_then_replays :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	data: [512]u8
	sel := [2]int{0, -1}
	hex_frame(&gui, core.dark_theme(), data[:], &sel)
	dark := hex_frame(&gui, core.dark_theme(), data[:], &sel)
	light := hex_frame(&gui, core.light_theme(), data[:], &sel)
	testing.expect(t, light > dark, "a new theme should rebuild the labels")
	again := hex_frame(&gui, core.light_theme(), data[:], &sel)
	testing.expect(t, again < light, "the same theme again should replay")
}

@(test)
hex_scroll_shows_the_rows_in_view :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	data: [512]u8
	sel := [2]int{0, -1}
	hex_frame(&gui, core.dark_theme(), data[:], &sel)
	// Byte 480 is row 30. Selecting it scrolls the list there, so row 0 leaves the built range.
	sel = {480, 480}
	hex_frame(&gui, core.dark_theme(), data[:], &sel)
	testing.expect_value(t, shown(&gui, "000001E0"), 1)
	testing.expect_value(t, shown(&gui, "00000000"), 0)
	sel = {0, 0}
	hex_frame(&gui, core.dark_theme(), data[:], &sel)
	testing.expect_value(t, shown(&gui, "00000000"), 1)
	testing.expect_value(t, shown(&gui, "000001E0"), 0)
}

@(test)
code_lines_replay_and_rebuild_on_edit :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines := []string{"alpha", "beta", "gamma"}
	cold := code_frame(&gui, core.dark_theme(), lines)
	warm := code_frame(&gui, core.dark_theme(), lines)
	testing.expect(t, warm < cold, "unchanged lines should replay their labels")
	testing.expect_value(t, shown(&gui, "beta"), 1)

	// Edited in place: the same slice, new contents.
	lines[1] = "delta"
	changed := code_frame(&gui, core.dark_theme(), lines)
	testing.expect(t, changed > warm, "an edited line should rebuild")
	testing.expect_value(t, shown(&gui, "delta"), 1)
	testing.expect_value(t, shown(&gui, "beta"), 0)
	testing.expect_value(t, shown(&gui, "2"), 1)
}

@(test)
code_theme_change_rebuilds_then_replays :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines := []string{"alpha", "beta", "gamma"}
	code_frame(&gui, core.dark_theme(), lines)
	dark := code_frame(&gui, core.dark_theme(), lines)
	light := code_frame(&gui, core.light_theme(), lines)
	testing.expect(t, light > dark, "a new theme should rebuild the labels")
	again := code_frame(&gui, core.light_theme(), lines)
	testing.expect(t, again < light, "the same theme again should replay")
}
