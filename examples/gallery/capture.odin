#+build !js
package gallery

import bf "shared:bifrost"
import "shared:bifrost/gpu"
import sc "shared:bifrost/scene"
import "shared:bifrost/tests/offscreen"
import ui "../.."
import "core:fmt"
import "core:image"
import "core:image/png"
import "core:os"
import "core:strings"

write_png :: proc(path: string, pixels: []u8) -> bool {
	if len(pixels) != WINDOW_W * WINDOW_H * 4 do return false
	img := image.Image{width = WINDOW_W, height = WINDOW_H, channels = 4, depth = 8}
	defer delete(img.pixels)
	reserve(&img.pixels, len(pixels))
	append_elems(&img.pixels, ..pixels)
	return png.save_to_file(path, &img) == nil
}

capture_page :: proc(handles: gpu.Handles, output: ^offscreen.Target, path: string, page: int, light: bool) -> bool {
	gui: bf.UI
	if !bf.init(&gui) do return false
	defer bf.destroy(&gui)

	g: Gallery
	gallery_init(&g)
	defer gallery_destroy(&g)
	g.page, g.light = page, light

	// Three passes settle the page so the atlas holds every glyph before gpu.init.
	quads: []sc.Quad
	for _ in 0 ..< 3 {
		gallery_view(bf.begin(&gui, WINDOW_W, WINDOW_H), &g)
		quads = bf.finish(&gui)
	}

	renderer: gpu.Renderer
	if gpu.init(&renderer, handles, output.pass, gui.font.pixels, gui.font.width, gui.font.height, srgb = true) != .SUCCESS do return false
	defer gpu.destroy(&renderer)
	th := ui.dark_theme()
	if light do th = ui.light_theme()
	clear := cast([4]f32)th.colors.canvas
	cmd, result := offscreen.begin(output, clear)
	if result != .SUCCESS do return false
	if gpu.record(&renderer, cmd, output.extent, WINDOW_W, WINDOW_H, quads) != .SUCCESS do return false
	if offscreen.end(output) != .SUCCESS do return false
	return write_png(path, offscreen.pixels(output))
}

capture_all :: proc(dir: string) -> bool {
	if os.make_directory_all(dir) != nil do return false
	device: offscreen.Headless
	if offscreen.open(&device) != .SUCCESS {
		fmt.eprintln("headless Vulkan device unavailable")
		return false
	}
	defer offscreen.close(&device)

	output: offscreen.Target
	if offscreen.init(&output, device.handles, {WINDOW_W, WINDOW_H}, readback = true, srgb = true) != .SUCCESS {
		fmt.eprintln("offscreen target failed")
		return false
	}
	defer offscreen.destroy(&output)

	pages := PAGES[:]
	for page_index in 0 ..< len(pages) {
		for theme_index in 0 ..< 2 {
			light := theme_index == 1
			theme := "dark"
			if light do theme = "light"
			page_name, err := strings.to_lower(pages[page_index], context.temp_allocator)
			if err != nil do return false
			path := fmt.tprintf("%s/%02d-%s-%s.png", dir, page_index + 1, page_name, theme)
			if !capture_page(device.handles, &output, path, page_index, light) {
				fmt.eprintln("render failed:", path)
				return false
			}
			fmt.println(path)
		}
	}
	return true
}
