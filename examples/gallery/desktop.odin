#+build !js
package gallery

import sdl "shared:bifrost/desktop/sdl"
import "core:fmt"
import "core:os"

main :: proc() {
	if len(os.args) >= 2 && os.args[1] == "--capture" {
		if len(os.args) != 3 || os.args[2] == "" {
			fmt.eprintln("usage: gallery [--capture <output-dir>]")
			os.exit(2)
		}
		if !capture_all(os.args[2]) do os.exit(1)
		return
	}
	if len(os.args) != 1 {
		fmt.eprintln("usage: gallery [--capture <output-dir>]")
		os.exit(2)
	}
	g: Gallery
	gallery_init(&g)
	defer gallery_destroy(&g)
	result := sdl.run({
		title               = "Bifröst UI Gallery",
		width               = WINDOW_W,
		height              = WINDOW_H,
		fullscreen_shortcut = true,
		root                = {align = .Stretch},
	}, gallery_view, &g)
	if result != .SUCCESS {
		fmt.eprintln("Could not run Bifröst UI Gallery:", result)
		os.exit(1)
	}
}
