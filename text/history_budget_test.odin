#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:testing"
import "../core"

@(test)
code_editor_history_byte_budget_stores_empty_snapshot :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	line, err := edit.init("")
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
	append(&lines, line)
	defer { for &e in lines do edit.destroy(&e); delete(lines) }
	code_editor(test_page(&gui), core.dark_theme(), 70, &lines, {history_bytes = 1})
	bf.finish(&gui)
	click(&gui, bf.sub(70, core.Part.Row, 0))
	type(&gui, "x")
	code_editor(test_page(&gui), core.dark_theme(), 70, &lines, {history_bytes = 1})
	bf.finish(&gui)
	h := bf.kept(&gui, bf.sub(70, "editor.history"), Editor_History)
	testing.expect(t, len(h.undo) == 1 && h.undo_bytes == 0, "empty text uses zero history bytes")
	key(&gui, .Z, ctrl = true)
	code_editor(test_page(&gui), core.dark_theme(), 70, &lines, {history_bytes = 1})
	bf.finish(&gui)
	testing.expect_value(t, edit.value(&lines[0]), "")
}

@(test)
code_editor_history_byte_budget_preserves_empty_and_multiline_utf8_snapshots :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	line, err := edit.init("é")
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
	append(&lines, line)
	defer { for &e in lines do edit.destroy(&e); delete(lines) }
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		code_editor(test_page(gui), core.dark_theme(), 71, lines, {history_bytes = 5})
		bf.finish(gui)
	}
	build(&gui, &lines)
	click(&gui, bf.sub(71, core.Part.Row, 0))
	key(&gui, .End)
	key(&gui, .Enter)
	build(&gui, &lines)
	click(&gui, bf.sub(71, core.Part.Row, 1))
	key(&gui, .End)
	type(&gui, "x")
	build(&gui, &lines)
	h := bf.kept(&gui, bf.sub(71, "editor.history"), Editor_History)
	testing.expect_value(t, h.undo_bytes, 5)
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 2)
	testing.expect_value(t, edit.value(&lines[0]), "é")
	testing.expect_value(t, edit.value(&lines[1]), "")
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, len(lines), 1)
	testing.expect_value(t, edit.value(&lines[0]), "é")
}

@(test)
code_editor_history_byte_budget_evicts_oldest_and_refuses_oversized_inverse :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	line, err := edit.init("")
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return
	append(&lines, line)
	defer { for &e in lines do edit.destroy(&e); delete(lines) }
	build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		code_editor(test_page(gui), core.dark_theme(), 72, lines, {history_limit = 8, history_bytes = 3})
		bf.finish(gui)
	}
	build(&gui, &lines)
	click(&gui, bf.sub(72, core.Part.Row, 0))
	for value in ([]string{"a", "b", "c"}) {
		type(&gui, value)
		build(&gui, &lines)
	}
	key(&gui, .Backspace)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "ab")
	h := bf.kept(&gui, bf.sub(72, "editor.history"), Editor_History)
	testing.expect_value(t, h.undo_bytes, 3)
	testing.expect_value(t, len(h.undo), 1)
	testing.expect_value(t, h.undo[0].text, "abc")
	key(&gui, .Z, ctrl = true)
	build(&gui, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abc")
	h = bf.kept(&gui, bf.sub(72, "editor.history"), Editor_History)
	testing.expect_value(t, h.redo_bytes, 2)

	gui2 := test_ui(t)
	defer bf.destroy(&gui2)
	lines2: [dynamic]edit.Edit
	line2, err2 := edit.init("a")
	if !testing.expect_value(t, err2, runtime.Allocator_Error.None) do return
	append(&lines2, line2)
	defer { for &e in lines2 do edit.destroy(&e); delete(lines2) }
	build2 :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit) {
		code_editor(test_page(gui), core.dark_theme(), 73, lines, {history_bytes = 1})
		bf.finish(gui)
	}
	build2(&gui2, &lines2)
	click(&gui2, bf.sub(73, core.Part.Row, 0))
	key(&gui2, .End)
	type(&gui2, "b")
	build2(&gui2, &lines2)
	h2 := bf.kept(&gui2, bf.sub(73, "editor.history"), Editor_History)
	key(&gui2, .Z, ctrl = true)
	build2(&gui2, &lines2)
	testing.expect_value(t, edit.value(&lines2[0]), "ab")
	testing.expect(t, len(h2.undo) == 1 && len(h2.redo) == 0 && h2.undo_bytes == 1 && h2.redo_bytes == 0, "oversized inverse leaves history intact")
	type(&gui2, "c")
	build2(&gui2, &lines2)
	testing.expect(t, len(h2.undo) == 0 && len(h2.redo) == 0, "oversized pre-edit snapshot clears both histories")
}
