#+test
#+build !js
package ui

import bf "shared:bifrost"
import "controls"
import "core"
import "core:testing"

// Drives one checkbox through the controls import, then rebuilds it through the root alias on the same bool.
@(test)
package_imports_checkbox_shares_model_across_aliases :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	on: bool

	_ = controls.checkbox(test_page(&gui), th, 1, "Check", &on)
	bf.finish(&gui)
	first := gui.indices[1]
	click(&gui, 1)
	testing.expect(t, on)

	_ = checkbox(test_page(&gui), th, 1, "Check", &on)
	bf.finish(&gui)
	testing.expect_value(t, gui.indices[1], first)
	testing.expect(t, on)
	click(&gui, 1)
	testing.expect(t, !on)
}
