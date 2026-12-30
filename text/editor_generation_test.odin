#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:testing"
import "../core"

// Builds the editor over caller-owned storage with the given generation.
@(private)
generation_build :: proc(gui: ^bf.UI, lines: ^[dynamic]edit.Edit, id, generation: u64, w: f32 = 640, style := bf.Style{}) {
	code_editor(test_page(gui, w), core.dark_theme(), id, lines, {history_limit = 4, document_generation = generation, style = style})
	bf.finish(gui)
}

@(private)
generation_doc :: proc(t: ^testing.T, lines: ^[dynamic]edit.Edit, text: string) -> bool {
	line, err := edit.init(text)
	if !testing.expect_value(t, err, runtime.Allocator_Error.None) do return false
	append(lines, line)
	return true
}

// Replaces the contents in place. The caller must bump the generation before the next build.
@(private)
generation_replace :: proc(t: ^testing.T, lines: ^[dynamic]edit.Edit, text: string) -> bool {
	for &line in lines do edit.destroy(&line)
	clear(lines)
	return generation_doc(t, lines, text)
}

@(test)
code_editor_generation_replacement_cannot_resurrect_undo :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	doc: [dynamic]edit.Edit
	defer { for &line in doc do edit.destroy(&line); delete(doc) }
	if !generation_doc(t, &doc, "abc") do return
	generation_build(&gui, &doc, 81, 0)
	click(&gui, bf.sub(81, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	generation_build(&gui, &doc, 81, 0)
	testing.expect_value(t, edit.value(&doc[0]), "abcd")
	if !generation_replace(t, &doc, "xyz") do return
	generation_build(&gui, &doc, 81, 1)
	h := bf.kept(&gui, bf.sub(81, "editor.history"), Editor_History)
	testing.expect(t, h != nil && len(h.undo) == 0 && h.undo_bytes == 0 && h.generation == 1, "replacement drops undo snapshots")
	key(&gui, .Z, ctrl = true)
	generation_build(&gui, &doc, 81, 1)
	testing.expect_value(t, edit.value(&doc[0]), "xyz")
	st := bf.kept(&gui, 81, Area)
	testing.expect(t, st != nil && st.caret == Position{} && st.anchor == Position{}, "replacement resets selection to the new start")
}

@(test)
code_editor_generation_keeps_undo_across_wrap_and_style :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	doc: [dynamic]edit.Edit
	defer { for &line in doc do edit.destroy(&line); delete(doc) }
	if !generation_doc(t, &doc, "abc") do return
	generation_build(&gui, &doc, 82, 5)
	click(&gui, bf.sub(82, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	generation_build(&gui, &doc, 82, 5, 320, bf.Style{font_size = 22})
	h := bf.kept(&gui, bf.sub(82, "editor.history"), Editor_History)
	testing.expect(t, h != nil && len(h.undo) == 1, "wrap and style changes keep the undo snapshot")
	key(&gui, .Z, ctrl = true)
	generation_build(&gui, &doc, 82, 5, 320, bf.Style{font_size = 22})
	testing.expect_value(t, edit.value(&doc[0]), "abc")
	key(&gui, .Y, ctrl = true)
	generation_build(&gui, &doc, 82, 5)
	testing.expect_value(t, edit.value(&doc[0]), "abcd")
}

@(test)
code_editor_generation_resets_scroll_and_drag :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	doc: [dynamic]edit.Edit
	defer { for &line in doc do edit.destroy(&line); delete(doc) }
	if !generation_doc(t, &doc, "abc") do return
	generation_build(&gui, &doc, 83, 0)
	st := bf.kept(&gui, 83, Area)
	sc := bf.kept(&gui, bf.sub(83, core.Part.Body), bf.Scroll)
	if !testing.expect(t, st != nil && sc != nil, "editor keeps selection and scroll state") do return
	gui.state.pressed = bf.sub(83, core.Part.Body)
	st.dragging, sc.y = true, 12
	st.anchor, st.caret = Position{0, 1}, Position{0, 2}
	generation_build(&gui, &doc, 83, 1)
	testing.expect(t, !st.dragging && sc.y == 0 && gui.state.pressed == 0, "generation change ends the drag and resets scroll")
	testing.expect(t, st.anchor == Position{} && st.caret == Position{}, "generation change resets the selection")
}
