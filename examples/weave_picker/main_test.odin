#+test
#+build !js
package weave_picker

import "core:testing"

@(test)
weave_picker_latest_folder_wins :: proc(t: ^testing.T) {
	testing.expect(t, run(), "Only the current virtual folder should reach the picker")
}
