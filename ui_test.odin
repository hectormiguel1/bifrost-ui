package ui

import bf "bifrost:."
import "bifrost:input"
import "bifrost:scene"
import "core:testing"

// Shared by every test. Each caller defers bf.destroy on the returned UI.
test_ui :: proc(t: ^testing.T) -> bf.UI {
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	return gui
}

// The page of a new frame.
test_page :: proc(gui: ^bf.UI, w: f32 = 640, h: f32 = 480) -> bf.Element {
	return layers(bf.begin(gui, w, h))
}

has :: proc(gui: ^bf.UI, id: u64) -> bool {
	return id in gui.indices
}

// Bounds of the element with this id in the finished tree.
rect_of :: proc(gui: ^bf.UI, id: u64) -> bf.Rect {
	return bf.bounds({gui, gui.indices[id]})
}

point :: proc(gui: ^bf.UI, kind: input.Kind, x, y: f32, button := input.Button.Primary) {
	bf.dispatch(gui, {kind = kind, x = x, y = y, button = button})
}

click_at :: proc(gui: ^bf.UI, x, y: f32, shift := false, ctrl := false) {
	for kind in ([]input.Kind{.Move, .Down, .Up}) {
		bf.dispatch(gui, {kind = kind, x = x, y = y, shift = shift, ctrl = ctrl})
	}
}

click :: proc(gui: ^bf.UI, id: u64) {
	r := rect_of(gui, id)
	click_at(gui, r.x + r.w / 2, r.y + r.h / 2)
}

key :: proc(gui: ^bf.UI, k: input.Key, shift := false, ctrl := false) {
	bf.dispatch(gui, {kind = .Key_Down, key = k, shift = shift, ctrl = ctrl})
}

type :: proc(gui: ^bf.UI, text: string) {
	for r in text do bf.dispatch(gui, {kind = .Text, codepoint = r})
}

// How many labels with exactly this text the last frame built.
shown :: proc(gui: ^bf.UI, text: string) -> (n: int) {
	for item in gui.items {
		if item.value == text do n += 1
	}
	return
}

// Equal but for the rounding of layout.
near :: proc(a, b: f32) -> bool {
	return abs(a - b) < 0.01
}

// The first quad drawn with exactly these bounds.
quad_of :: proc(quads: []scene.Quad, rect: bf.Rect) -> (q: scene.Quad, ok: bool) {
	for quad in quads {
		if quad.bounds == rect do return quad, true
	}
	return
}

count_color :: proc(quads: []scene.Quad, color: bf.Color) -> (n: int) {
	for q in quads {
		if q.color == color do n += 1
	}
	return
}

// Counts hook calls and remembers the last id.
Hits :: struct {
	n:  int,
	id: u64,
}

hit :: proc(user: rawptr, id: u64) {
	h := cast(^Hits)user
	h.n += 1
	h.id = id
}
