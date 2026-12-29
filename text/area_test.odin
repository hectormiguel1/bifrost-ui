#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:testing"
import "core:strings"
import "../core"

@(private) Area_Clip :: struct { value: string }

@(private) area_clip_get :: proc(user: rawptr) -> string { return (cast(^Area_Clip)user).value }
@(private) area_clip_set :: proc(user: rawptr, value: string) -> bool {
	c := cast(^Area_Clip)user
	delete(c.value)
	c.value = strings.clone(value)
	return true
}

@(test)
text_area_selects_copies_and_replaces_across_rows :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer { for &line in lines do edit.destroy(&line); delete(lines) }
	for value in ([]string{"ab", "cd"}) {
		line, err := edit.init(value)
		testing.expect_value(t, err, runtime.Allocator_Error.None)
		append(&lines, line)
	}
	clip := Area_Clip{}
	defer delete(clip.value)
	gui.clipboard = {&clip, area_clip_get, area_clip_set}
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		text_area(test_page(gui), core.dark_theme(), 1, lines, {height = 100})
		bf.finish(gui)
	}
	build(&gui, &lines)
	click(&gui, bf.sub(1, core.Part.Row, 0))
	key(&gui, .End)
	key(&gui, .Right, shift = true)
	key(&gui, .C, ctrl = true)
	testing.expect_value(t, clip.value, "\n")
	area_clip_set(&clip, "X\r\nY")
	key(&gui, .V, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 2)
	testing.expect_value(t, edit.value(&lines[0]), "abX")
	testing.expect_value(t, edit.value(&lines[1]), "Ycd")
	key(&gui, .A, ctrl = true)
	key(&gui, .X, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 1)
	testing.expect_value(t, edit.value(&lines[0]), "")
	testing.expect_value(t, clip.value, "abX\nYcd")
}

@(test)
text_area_keeps_batched_input_and_reveals_wrapped_caret :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer {
		for &line in lines do edit.destroy(&line)
		delete(lines)
	}
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		root := test_page(gui, 120, 120)
		text_area(root, core.dark_theme(), 1, lines, {width = 120, height = 60, max_height = 60})
		bf.div(root, {id = 2, focusable = true, height = 20})
		bf.finish(gui)
	}
	build(&gui, &lines)
	click(&gui, bf.sub(1, core.Part.Row, 0))
	type(&gui, "é")
	key(&gui, .Enter)
	type(&gui, "a very long second line that wraps over many visual rows")
	key(&gui, .Enter)
	type(&gui, "tail")
	key(&gui, .Up)
	key(&gui, .End)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 3)
	testing.expect_value(t, edit.value(&lines[0]), "é")
	testing.expect_value(t, edit.value(&lines[2]), "tail")
	testing.expect_value(t, bf.focused(&gui), bf.sub(1, core.Part.Row, 1))
	sc := bf.kept(&gui, bf.sub(1, core.Part.Body), bf.Scroll)
	testing.expect(t, sc.y > 0 && sc.y < sc.limit, "the last wrapped run of the middle line is visible")
	build(&gui, &lines)
	key(&gui, .Tab)
	testing.expect_value(t, bf.focused(&gui), u64(2))
	key(&gui, .Tab, shift = true)
	key(&gui, .Delete)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 2)
	testing.expect(t, strings.has_suffix(edit.value(&lines[1]), "rowstail"))
	key(&gui, .Home)
	key(&gui, .Backspace)
	key(&gui, .Backspace)
	testing.expect_value(t, len(lines), 1)
	testing.expect(t, strings.has_prefix(edit.value(&lines[0]), "a very"))
}

@(test)
selectable_paragraph_copies_normalized_lines_without_editing :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	clip := Area_Clip{}
	defer delete(clip.value)
	gui.clipboard = {&clip, area_clip_get, area_clip_set}
	selectable_paragraph(test_page(&gui), core.dark_theme(), 1, "a\rb\r\nc\x00\xff\nd")
	bf.finish(&gui)
	testing.expect(t, bf.focus(&gui, bf.sub(1, core.Part.Row, 0)))
	key(&gui, .A, ctrl = true)
	type(&gui, "ignored")
	key(&gui, .C, ctrl = true)
	testing.expect_value(t, clip.value, "a\nb\nc��\nd")
}

@(test)
text_area_drag_selection_survives_resize_and_invalid_paste :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer {
		for &line in lines do edit.destroy(&line)
		delete(lines)
	}
	for value in ([]string{"one", "two", "three"}) {
		line, err := edit.init(value)
		testing.expect_value(t, err, runtime.Allocator_Error.None)
		append(&lines, line)
	}
	clip := Area_Clip{}
	defer delete(clip.value)
	gui.clipboard = {&clip, area_clip_get, area_clip_set}
	text_area(test_page(&gui), core.dark_theme(), 7, &lines)
	bf.finish(&gui)
	a := rect_of(&gui, bf.sub(7, core.Part.Row, 0))
	b := rect_of(&gui, bf.sub(7, core.Part.Row, 1))
	point(&gui, .Down, a.x+1, a.y+a.h/2)
	point(&gui, .Move, b.x+b.w-1, b.y+b.h/2)
	point(&gui, .Up, b.x+b.w-1, b.y+b.h/2)
	text_area(test_page(&gui, 160, 200), core.dark_theme(), 7, &lines)
	bf.finish(&gui)
	area_clip_set(&clip, "bad\n\x00paste")
	key(&gui, .V, ctrl = true)
	key(&gui, .C, ctrl = true)
	testing.expect_value(t, clip.value, "one\ntwo")
	area_clip_set(&clip, "x\ny\nz")
	key(&gui, .V, ctrl = true)
	testing.expect_value(t, len(lines), 4)
	for value, i in ([]string{"x", "y", "z", "three"}) do testing.expect_value(t, edit.value(&lines[i]), value)
}
