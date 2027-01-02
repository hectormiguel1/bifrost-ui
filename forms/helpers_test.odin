#+test
#+build !js
package forms

import bf "shared:bifrost"
import "../overlays"
import "../testutil"

test_ui :: testutil.test_ui
has :: testutil.has
click_at :: testutil.click_at
click :: testutil.click
key :: testutil.key
type :: testutil.type
shown :: testutil.shown

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return overlays.layers(bf.begin(gui, w, h))
}
