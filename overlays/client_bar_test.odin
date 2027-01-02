#+test
#+build !js
package overlays

import bf "shared:bifrost"
import "core:testing"
import "../core"

@(test)
dropdown_below_client_bar_spacer_uses_window_space :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	selected := -1
	items := []Option{{label = "Alpha"}, {label = "Beta"}}
	menu := bf.sub(1, core.Part.Menu)

	build :: proc(gui: ^bf.UI, th: core.Theme, selected: ^int, items: []Option) {
		base := bf.div(layers(bf.begin(gui, 640, 480)), {direction = .Column, align = .Stretch})
		bf.div(base, {height = 36})
		dropdown(base, th, 1, items, selected, {style = {width = 200}})
		bf.finish(gui)
	}

	build(&gui, th, &selected, items)
	click(&gui, 1)
	build(&gui, th, &selected, items)

	trigger := rect_of(&gui, 1)
	panel := rect_of(&gui, bf.sub(menu, core.Part.Panel))
	testing.expect(t, near(trigger.y, 36), "the client bar is 36 high, so the trigger sits at y 36")
	testing.expect(t, has(&gui, bf.sub(menu, core.Part.Panel)))
	testing.expect(t, near(panel.x, trigger.x), "the popup aligns with its trigger in window space")
	testing.expect(t, near(panel.y, trigger.y + trigger.h), "the popup sits flush below its trigger: the default gap is 0")
}
