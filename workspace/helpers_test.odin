#+test
#+build !js
package workspace

import bf "shared:bifrost"
import "../overlays"

@(private) test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return overlays.layers(bf.begin(gui, w, h))
}
