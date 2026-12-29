#+build !js
package ui

import bf "bifrost:."
import "core:testing"
import "core"

@(test)
tab_keys_move_focus_and_selection :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	selected := 1
	build :: proc(gui: ^bf.UI, th: Theme, selected: ^int, vertical: bool) {
		tab_bar(test_page(gui), th, 10, {"One", "Two", "Three", "Four"}, selected,
			Tabs{vertical = vertical})
		bf.finish(gui)
	}
	build(&gui, th, &selected, false)
	testing.expect(t, bf.focus(&gui, bf.sub(10, core.Part.Item, 1)))
	build(&gui, th, &selected, false)
	key(&gui, .Right, ctrl = true)
	testing.expect_value(t, selected, 1)
	key(&gui, .Right)
	testing.expect_value(t, selected, 2)
	testing.expect_value(t, bf.focused(&gui), bf.sub(10, core.Part.Item, 2))
	build(&gui, th, &selected, false)
	key(&gui, .End)
	testing.expect_value(t, selected, 3)
	build(&gui, th, &selected, true)
	key(&gui, .Up)
	testing.expect_value(t, selected, 2)
	build(&gui, th, &selected, true)
	key(&gui, .Home)
	testing.expect_value(t, selected, 0)
	key(&gui, .Up)
	testing.expect_value(t, selected, 3)
	key(&gui, .Down)
	testing.expect_value(t, selected, 0)
}

@(test)
code_view_expands_tabs_to_four_column_stops :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	code_view(test_page(&gui), dark_theme(), 31, []string{"a\tb\t"}, {height = 64})
	bf.finish(&gui)
	testing.expect_value(t, shown(&gui, "a   b   "), 1)
}
