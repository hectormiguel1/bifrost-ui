#+test
#+build !js
package controls

import bf "shared:bifrost"

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return bf.begin(gui, w, h)
}
