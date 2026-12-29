#+build !js
package ui

import bf "bifrost:."
import "core:testing"
import "core"

@(test)
scroll_thumb_paints_and_drags_across_frames :: proc(t: ^testing.T) {
	build :: proc(gui: ^bf.UI, sc: ^bf.Scroll, h: f32) {
		v := scroll_view(test_page(gui, 100, 100), dark_theme(), 1, {}, sc)
		bf.div(v, {height = h, bg = bf.rgb(0xabcdef)})
		bf.finish(gui)
	}
	gui := test_ui(t)
	defer bf.destroy(&gui)
	sc: bf.Scroll
	build(&gui, &sc, 400)
	testing.expect_value(t, sc.limit, 300)
	_, painted := quad_of(gui.quads, {94, 0, 4, 25})
	testing.expect(t, painted)
	point(&gui, .Down, 96, 10)
	point(&gui, .Move, 96, 35)
	testing.expect(t, near(sc.y, 100))
	build(&gui, &sc, 400)
	point(&gui, .Move, 120, 180)
	point(&gui, .Up, 120, 180)
	testing.expect_value(t, sc.y, 300)
	point(&gui, .Move, 96, 0)
	testing.expect_value(t, sc.y, 300)

	click_at(&gui, 96, 50)
	testing.expect(t, near(sc.y, 150))
	build(&gui, &sc, 100.00003)
	testing.expect_value(t, len(gui.quads), 1)
	build(&gui, &sc, 50)
	testing.expect_value(t, sc.y, 0)
	testing.expect_value(t, len(gui.quads), 1)
}

@(test)
scroll_thumb_does_not_select_rows :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	cursor := -1
	list_view(test_page(&gui, 200, 100), dark_theme(), 42, 1000,
	          proc(row: bf.Element, index: int, user: rawptr) {}, {cursor = &cursor, height = 100, row_height = 20})
	bf.finish(&gui)
	testing.expect(t, len(gui.nodes) < 40)
	click_at(&gui, 196, 50)
	testing.expect_value(t, cursor, -1)
	r := bf.kept(&gui, 42, core.Rows)
	testing.expect(t, near(r.scroll.y, 9950))
	point(&gui, .Down, 196, 50)
	key(&gui, .Escape)
	point(&gui, .Move, 196, 90)
	testing.expect(t, near(r.scroll.y, 9950))
}
