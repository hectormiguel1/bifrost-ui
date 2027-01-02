#+test
#+build !js
package overlays

import bf "shared:bifrost"
import "../testutil"

test_ui :: testutil.test_ui
has :: testutil.has
rect_of :: testutil.rect_of
point :: testutil.point
click_at :: testutil.click_at
click :: testutil.click
key :: testutil.key
type :: testutil.type
shown :: testutil.shown
near :: testutil.near
Hits :: testutil.Hits
hit :: testutil.hit

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return layers(bf.begin(gui, w, h))
}
