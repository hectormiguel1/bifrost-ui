#+test
#+build !js
package ui
import bf "shared:bifrost"
import "testutil"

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
quad_of :: testutil.quad_of
count_color :: testutil.count_color
Hits :: testutil.Hits
hit :: testutil.hit

// The page of a new frame.
test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return layers(bf.begin(gui, w, h))
}
