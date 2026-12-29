#+build js
package gallery

import "base:runtime"
import bf "bifrost:."
import input "bifrost:input"
import sc "bifrost:scene"

@(private = "file") g_ui: bf.UI
@(private = "file") g_gallery: Gallery
@(private = "file") g_quads: []sc.Quad
@(private = "file") g_copy: [dynamic]u8
@(private = "file") g_ready: bool

main :: proc() {}

@(private = "file")
finite :: proc "contextless" (v: f32) -> bool {
	return v >= -max(f32) && v <= max(f32)
}

@(private = "file")
web_clip_set :: proc(user: rawptr, value: string) -> bool {
	context = runtime.default_context()
	_ = user
	clear(&g_copy)
	if len(value) == 0 do return true
	if resize(&g_copy, len(value)) != nil {
		clear(&g_copy)
		return false
	}
	copy(g_copy[:], value)
	return true
}

@(export)
web_init :: proc "c" () -> i32 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	if g_ready do return 1
	if !bf.init(&g_ui) {
		g_ui = {}
		return 0
	}
	g_ui.clipboard = {nil, nil, web_clip_set}
	gallery_init(&g_gallery)
	g_quads = nil
	g_ready = true
	return 1
}

@(export)
web_frame :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready || !g_ui.font.ready || g_ui.building do return 0
	free_all(context.temp_allocator)
	root := bf.begin(&g_ui, WINDOW_W, WINDOW_H, {align = .Stretch})
	gallery_view(root, &g_gallery)
	g_quads = bf.finish(&g_ui)
	return i32(len(g_quads))
}

@(export)
web_quads :: proc "c" () -> rawptr {
	context = runtime.default_context()
	if !g_ready || len(g_quads) == 0 do return nil
	return rawptr(raw_data(g_quads))
}

@(export)
web_pixels :: proc "c" () -> rawptr {
	context = runtime.default_context()
	if !g_ready || !g_ui.font.ready || len(g_ui.font.pixels) == 0 do return nil
	return rawptr(raw_data(g_ui.font.pixels))
}

@(export)
web_atlas_width :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready || !g_ui.font.ready do return 0
	return i32(g_ui.font.width)
}

@(export)
web_atlas_height :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready || !g_ui.font.ready do return 0
	return i32(g_ui.font.height)
}

@(export)
web_generation :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready || !g_ui.font.ready do return 0
	return i32(g_ui.font.atlas_gen)
}

@(export)
web_page :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready do return 0
	return i32(clamp(g_gallery.page, 0, len(PAGES) - 1))
}

@(export)
web_light :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready do return 0
	return 1 if g_gallery.light else 0
}

@(export)
web_focused :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready do return 0
	return 1 if bf.focused(&g_ui) != 0 else 0
}

@(export)
web_copy_ptr :: proc "c" () -> rawptr {
	context = runtime.default_context()
	if !g_ready || len(g_copy) == 0 do return nil
	return rawptr(raw_data(g_copy))
}

@(export)
web_copy_len :: proc "c" () -> i32 {
	context = runtime.default_context()
	if !g_ready do return 0
	return i32(len(g_copy))
}

@(export)
web_event :: proc "c" (kind: i32, x, y, dx, dy: f32, key, mods, codepoint, button: i32) {
	context = runtime.default_context()
	clear(&g_copy)
	if !g_ready || !g_ui.font.ready || g_ui.building do return
	if kind < 0 || kind > i32(max(input.Kind)) do return
	k := input.Kind(kind)

	ev := bf.Event{
		kind  = k,
		shift = mods & 1 != 0,
		ctrl  = mods & 2 != 0,
		alt   = mods & 4 != 0,
		super = mods & 8 != 0,
	}

	switch k {
	case .Move, .Down, .Up, .Scroll:
		if !finite(x) || !finite(y) do return
		ev.x, ev.y = x, y
		if k == .Scroll {
			if !finite(dx) || !finite(dy) do return
			ev.dx, ev.dy = dx, dy
		} else if k == .Down || k == .Up {
			if button < 0 || button > i32(max(input.Button)) do return
			ev.button = input.Button(button)
		}
	case .Key_Down, .Key_Up:
		if key < 0 || key > i32(max(input.Key)) do return
		ev.key = input.Key(key)
	case .Text:
		if codepoint < 0 || codepoint > 0x10ffff do return
		ev.codepoint = rune(codepoint)
	case .Blur, .Leave:
	}

	_ = bf.dispatch(&g_ui, ev)
}

@(export)
web_destroy :: proc "c" () {
	context = runtime.default_context()
	if g_ready {
		gallery_destroy(&g_gallery)
		bf.destroy(&g_ui)
	}
	delete(g_copy)
	g_copy = nil
	g_quads = nil
	g_ready = false
	free_all(context.temp_allocator)
}
