#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:mem"
import "core:testing"
import "../core"

@(private)
EDITOR_TEST_SPANS: [1]Editor_Span = {{start = 0, end = 1, color = bf.Color{1, 0, 0, 1}}}

@(private)
editor_highlight_test :: proc(_: rawptr, row: int, text: string) -> []Editor_Span {
	if row != 0 || len(text) == 0 do return nil
	return EDITOR_TEST_SPANS[:]
}

@(test)
code_editor_accepts_input_selection_and_undo_redo :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer { for &line in lines do edit.destroy(&line); delete(lines) }
	line, err := edit.init("abc")
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
	append(&lines, line)
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		code_editor(test_page(gui), core.dark_theme(), 31, lines, {history_limit = 4, highlight = editor_highlight_test})
		bf.finish(gui)
	}
	build(&gui, &lines)
	testing.expect(t, shown(&gui, "1") > 0, "line number is drawn")
	colored := false
	for item in gui.items do if item.value == "a" && item.style.fg.r == 1 do colored = true
	testing.expect(t, colored, "highlight callback colors a text span")
	click(&gui, bf.sub(31, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abc")
	bf.dispatch(&gui, {kind = .Key_Down, key = .Y, super = true})
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abc")
	key(&gui, .Z, ctrl = true, shift = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
	key(&gui, .Y, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
	key(&gui, .A, ctrl = true)
	type(&gui, "x")
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "x")
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
}

@(test)
code_editor_history_is_bounded_and_released_with_ui :: proc(t: ^testing.T) {
	gui := test_ui(t)
	lines: [dynamic]edit.Edit
	line, err := edit.init("")
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) {
		bf.destroy(&gui)
		return
	}
	append(&lines, line)
	defer { for &e in lines do edit.destroy(&e); delete(lines) }
	code_editor(test_page(&gui), core.dark_theme(), 42, &lines, {history_limit = 2})
	bf.finish(&gui)
	click(&gui, bf.sub(42, core.Part.Row, 0))
	for value in ([]string{"a", "b", "c"}) {type(&gui, value); code_editor(test_page(&gui), core.dark_theme(), 42, &lines, {history_limit = 2}); bf.finish(&gui)}
	h := bf.kept(&gui, bf.sub(42, "editor.history"), Editor_History)
	testing.expect_value(t, len(h.undo), 2)
	key(&gui, .Z, ctrl = true)
	code_editor(test_page(&gui), core.dark_theme(), 42, &lines, {history_limit = 2})
	bf.finish(&gui)
	key(&gui, .Z, ctrl = true)
	code_editor(test_page(&gui), core.dark_theme(), 42, &lines, {history_limit = 2})
	bf.finish(&gui)
	testing.expect_value(t, edit.value(&lines[0]), "a")
	bf.destroy(&gui)
}

@(test)
code_editor_history_uses_tracked_ui_allocator :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui, mem.tracking_allocator(&track))) {
		mem.tracking_allocator_destroy(&track)
		return
	}
	lines: [dynamic]edit.Edit
	line, err := edit.init("abc")
	defer {
		bf.destroy(&gui)
		for &e in lines do edit.destroy(&e)
		delete(lines)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
		mem.tracking_allocator_destroy(&track)
	}
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
	append(&lines, line)
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		code_editor(test_page(gui), core.dark_theme(), 61, lines, {history_limit = 4})
		bf.finish(gui)
	}
	build(&gui, &lines)
	click(&gui, bf.sub(61, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	key(&gui, .Enter)
	build(&gui, &lines)
	type(&gui, "e")
	build(&gui, &lines)
	h := bf.kept(&gui, bf.sub(61, "editor.history"), Editor_History)
	testing.expect(t, h != nil && h.allocator == gui.allocator && h.undo.allocator == gui.allocator && h.redo.allocator == gui.allocator, "history uses the UI allocator")
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abc")
	key(&gui, .Y, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
}

@(test)
code_editor_history_clears_on_document_change :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui, mem.tracking_allocator(&track))) {
		mem.tracking_allocator_destroy(&track)
		return
	}
	a, b: [dynamic]edit.Edit
	la, ea := edit.init("abc")
	lb, eb := edit.init("xyz")
	defer {
		bf.destroy(&gui)
		for &e in a do edit.destroy(&e)
		for &e in b do edit.destroy(&e)
		delete(a)
		delete(b)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
		mem.tracking_allocator_destroy(&track)
	}
	if !testing.expect_value(t, ea, runtime.Allocator_Error.None) || !testing.expect_value(t, eb, runtime.Allocator_Error.None) do return
	append(&a, la)
	append(&b, lb)
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		code_editor(test_page(gui), core.dark_theme(), 62, lines, {history_limit = 4})
		bf.finish(gui)
	}
	build(&gui, &a)
	click(&gui, bf.sub(62, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	build(&gui, &a)
	h := bf.kept(&gui, bf.sub(62, "editor.history"), Editor_History)
	testing.expect_value(t, len(h.undo), 1)
	build(&gui, &b)
	testing.expect(t, h.document == &b && len(h.undo) == 0 && len(h.redo) == 0, "history is cleared for a new document")
	click(&gui, bf.sub(62, core.Part.Row, 0))
	key(&gui, .Z, ctrl = true)
	build(&gui, &b)
	testing.expect_value(t, edit.value(&b[0]), "xyz")
	testing.expect_value(t, edit.value(&a[0]), "abcd")
}

@(test)
code_editor_undo_and_redo_keep_the_documents_allocator :: proc(t: ^testing.T) {
	ui_track, doc_track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&ui_track, context.allocator)
	mem.tracking_allocator_init(&doc_track, context.allocator)
	defer mem.tracking_allocator_destroy(&ui_track)
	defer mem.tracking_allocator_destroy(&doc_track)
	ui_track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	doc_track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array

	doc := mem.tracking_allocator(&doc_track)
	lines := make([dynamic]edit.Edit, doc)
	line, err := edit.init("abc", doc)
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
	append(&lines, line)

	gui: bf.UI
	if !testing.expect(t, bf.init(&gui, mem.tracking_allocator(&ui_track))) do return
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		code_editor(test_page(gui), core.dark_theme(), 33, lines)
		bf.finish(gui)
	}
	build(&gui, &lines)
	click(&gui, bf.sub(33, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	build(&gui, &lines)
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abc")
	key(&gui, .Y, ctrl = true)
	build(&gui, &lines)
	bf.destroy(&gui)

	testing.expect_value(t, len(ui_track.allocation_map), 0)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
	for &l in lines do edit.destroy(&l)
	delete(lines)
	testing.expect_value(t, len(doc_track.allocation_map), 0)
	testing.expect_value(t, len(ui_track.bad_free_array) + len(doc_track.bad_free_array), 0)
}
