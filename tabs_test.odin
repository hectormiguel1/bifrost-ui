#+build !js
package ui
import bf "bifrost:."
import "bifrost:input"
import "core:testing"
import "core"

@(test)
tab_keys_move_focus_and_selection :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	selected := 1
	build :: proc(gui: ^bf.UI, th: Theme, selected: ^int, vertical: bool) {
		tab_bar(test_page(gui), th, 10, {"One", "Two", "Three", "Four"}, selected, Tabs{vertical = vertical})
		bf.finish(gui)
	}
	build(&gui, th, &selected, false)
	testing.expect(t, bf.focus(&gui, bf.sub(10, core.Part.Item, 1)))
	build(&gui, th, &selected, false)
	for c in ([]struct {
		k: input.Key,
		ctrl: bool,
		vertical: bool,
		want: int,
	}{
		{.Right, true, false, 1}, {.Right, false, false, 2}, {.End, false, false, 3},
		{.Up, false, true, 2}, {.Home, false, true, 0}, {.Up, false, true, 3}, {.Down, false, true, 0},
	}) {
		build(&gui, th, &selected, c.vertical)
		key(&gui, c.k, ctrl = c.ctrl)
		want_focus := bf.sub(10, core.Part.Item, u64(c.want))
		testing.expectf(t, selected == c.want && bf.focused(&gui) == want_focus, "%v: %v vs %v", c.k, selected, c.want)
	}
}
