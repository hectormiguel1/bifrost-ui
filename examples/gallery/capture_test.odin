#+test
#+build !js
package gallery

@(require) import "../../tests"

import "core:os"
import "core:testing"

@(test)
capture_gallery :: proc(t: ^testing.T) {
	dir := os.get_env("GALLERY_OUTPUT", context.temp_allocator)
	if dir == "" do return
	testing.expect(t, capture_all(dir))
}
