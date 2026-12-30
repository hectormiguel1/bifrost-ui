#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:mem"
import "core:strings"
import "core:testing"
import "../core"

@(private = "file") HL_RED :: bf.Color{1, 0, 0, 1}
@(private = "file") HL_KEYWORD := [1]Editor_Span{{start = 0, end = 3, color = HL_RED}}
@(private = "file") HL_OVERLAP := [2]Editor_Span{{0, 5, HL_RED}, {3, 8, {0, 0, 1, 1}}}
@(private = "file") hl_keyword :: proc(_: rawptr, row: int, text: string) -> []Editor_Span {
	return HL_KEYWORD[:] if row == 0 && len(text) >= 3 else nil
}

@(private = "file") hl_overlap :: proc(_: rawptr, row: int, text: string) -> []Editor_Span {
	return HL_OVERLAP[:] if row == 0 && len(text) >= 8 else nil
}

@(private = "file") editor_frame :: proc(g: ^bf.UI, id: u64, l: ^[dynamic]edit.Edit, o := Code_Editor{}, w: f32 = 640) {
	code_editor(test_page(g, w), core.dark_theme(), id, l, o)
	bf.finish(g)
}

@(private = "file") editor_undo :: proc(g: ^bf.UI, id: u64, l: ^[dynamic]edit.Edit, o := Code_Editor{}) {
	key(g, .Z, ctrl = true)
	editor_frame(g, id, l, o)
}

@(private = "file") HL_Label :: struct {
	text: string,
	rect: bf.Rect,
	fg: bf.Color,
}
// Content labels of one logical row in paint order (skipping gutter), plus visual-line info.
@(private = "file") hl_row :: proc(gui: ^bf.UI, row: u64) -> (out: []HL_Label, line_count, first_len: int) {
	row_idx, ok := gui.indices[row]
	if !ok do return
	buf := make([dynamic]HL_Label, context.temp_allocator)
	gutter := true
	for item, i in gui.items {
		if item.value == "" || !is_under(gui, gui.nodes[i].parent, row_idx) do continue
		if gutter {
			gutter = false
			continue
		}
		r := bf.bounds(bf.Element{ui = gui, index = i})
		if len(buf) == 0 || !near(r.y, buf[len(buf) - 1].rect.y) do line_count += 1
		if line_count == 1 do first_len += len(item.value)
		append(&buf, HL_Label{item.value, r, item.style.fg})
	}
	return buf[:], line_count, first_len
}

@(private = "file") hl_spells :: proc(labels: []HL_Label, text: string) -> bool {
	at := 0
	for l in labels {
		if at + len(l.text) > len(text) || text[at:at + len(l.text)] != l.text do return false
		at += len(l.text)
	}
	return at == len(text)
}

@(test)
code_editor_accepts_input_selection_and_undo_redo :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines := init_lines(t, "abc")
	defer destroy_lines(&lines)
	o := Code_Editor{history_limit = 4, highlight = hl_keyword}
	editor_frame(&gui, 31, &lines, o)
	kw_s, _, has_kw := find_item(&gui, "abc")
	testing.expect(t, shown(&gui, "1") > 0 && has_kw && kw_s.fg == HL_RED)
	click(&gui, bf.sub(31, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	editor_frame(&gui, 31, &lines, o)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
	for step in ([]struct{
		ev: bf.Event,
		want: string,
	}{
		{{kind = .Key_Down, key = .Z, ctrl = true}, "abc"}, {{kind = .Key_Down, key = .Y, super = true}, "abcd"},
		{{kind = .Key_Down, key = .Z, ctrl = true}, "abc"}, {{kind = .Key_Down, key = .Z, ctrl = true, shift = true}, "abcd"},
		{{kind = .Key_Down, key = .Y, ctrl = true}, "abcd"},
	}) {
		bf.dispatch(&gui, step.ev)
		editor_frame(&gui, 31, &lines, o)
		testing.expect_value(t, edit.value(&lines[0]), step.want)
	}
	key(&gui, .A, ctrl = true)
	type(&gui, "x")
	editor_frame(&gui, 31, &lines, o)
	testing.expect_value(t, edit.value(&lines[0]), "x")
	editor_undo(&gui, 31, &lines, o)
	testing.expect_value(t, edit.value(&lines[0]), "abcd")
}

@(test)
code_editor_history_bounds_allocator_and_document_change :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	gui: bf.UI
	if !testing.expect(t, bf.init(&gui, mem.tracking_allocator(&track))) {
		mem.tracking_allocator_destroy(&track)
		return
	}
	a := init_lines(t, "abc")
	b := init_lines(t, "xyz")
	defer {
		bf.destroy(&gui)
		destroy_lines(&a)
		destroy_lines(&b)
		testing.expect(t, len(track.allocation_map) == 0 && len(track.bad_free_array) == 0)
		mem.tracking_allocator_destroy(&track)
	}
	o := Code_Editor{history_limit = 2}
	editor_frame(&gui, 42, &a, o)
	click(&gui, bf.sub(42, core.Part.Row, 0))
	key(&gui, .End)
	for v in ([]string{"1", "2", "3"}) {
		type(&gui, v)
		editor_frame(&gui, 42, &a, o)
	}
	h := bf.kept(&gui, bf.sub(42, "editor.history"), Editor_History)
	same_alloc := h != nil && h.allocator == gui.allocator
	testing.expect(t, same_alloc && h.undo.allocator == gui.allocator && h.redo.allocator == gui.allocator)
	testing.expect_value(t, len(h.undo), 2)
	for _ in 0 ..< 2 do editor_undo(&gui, 42, &a, o)
	testing.expect_value(t, edit.value(&a[0]), "abc1")
	key(&gui, .Y, ctrl = true)
	editor_frame(&gui, 42, &a, o)
	testing.expect_value(t, edit.value(&a[0]), "abc12")
	editor_frame(&gui, 42, &b, o)
	testing.expect(t, h.document == &b && len(h.undo) == 0 && len(h.redo) == 0)
	click(&gui, bf.sub(42, core.Part.Row, 0))
	editor_undo(&gui, 42, &b, o)
	testing.expect(t, edit.value(&b[0]) == "xyz" && edit.value(&a[0]) == "abc12")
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
	editor_frame(&gui, 33, &lines)
	click(&gui, bf.sub(33, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	editor_frame(&gui, 33, &lines)
	editor_undo(&gui, 33, &lines)
	testing.expect_value(t, edit.value(&lines[0]), "abc")
	key(&gui, .Y, ctrl = true)
	editor_frame(&gui, 33, &lines)
	bf.destroy(&gui)
	testing.expect(t, len(ui_track.allocation_map) == 0 && edit.value(&lines[0]) == "abcd")
	destroy_lines(&lines)
	testing.expect(t, len(doc_track.allocation_map) == 0)
	testing.expect_value(t, len(ui_track.bad_free_array) + len(doc_track.bad_free_array), 0)
}

@(test)
code_editor_generation_and_history_byte_budget :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	doc := init_lines(t, "abc")
	defer destroy_lines(&doc)
	editor_frame(&gui, 81, &doc, {history_limit = 4, document_generation = 0})
	click(&gui, bf.sub(81, core.Part.Row, 0))
	key(&gui, .End)
	type(&gui, "d")
	editor_frame(&gui, 81, &doc, {history_limit = 4, document_generation = 0}, 320)
	h := bf.kept(&gui, bf.sub(81, "editor.history"), Editor_History)
	st, sc := bf.kept(&gui, 81, Area), bf.kept(&gui, bf.sub(81, core.Part.Body), bf.Scroll)
	testing.expect(t, h != nil && len(h.undo) == 1 && st != nil && sc != nil)
	gui.state.pressed = bf.sub(81, core.Part.Body)
	st.dragging, sc.y, st.anchor, st.caret = true, 12, {0, 1}, {0, 2}
	for &l in doc do edit.destroy(&l)
	clear(&doc)
	if l, err := edit.init("xyz"); testing.expect_value(t, err, runtime.Allocator_Error.None) do append(&doc, l)
	editor_frame(&gui, 81, &doc, {history_limit = 4, document_generation = 1})
	testing.expect(t, len(h.undo) == 0 && h.undo_bytes == 0 && h.generation == 1)
	testing.expect(t, !st.dragging && sc.y == 0 && gui.state.pressed == 0 && st.anchor == {} && st.caret == {})
	editor_undo(&gui, 81, &doc, {history_limit = 4, document_generation = 1})
	testing.expect_value(t, edit.value(&doc[0]), "xyz")

	// Empty snapshot (0 bytes), UTF-8 multiline (5 bytes), eviction, oversized inverse.
	for c in ([]struct{
		id: u64,
		init: string,
		o: Code_Editor,
		seq: string,
		split: bool,
	}{
		{70, "", {history_bytes = 1}, "x", false}, {71, "é", {history_bytes = 5}, "x", true},
		{72, "", {history_limit = 8, history_bytes = 3}, "abc\b", false}, {73, "a", {history_bytes = 1}, "b", false},
	}) {
		d := init_lines(t, c.init)
		defer destroy_lines(&d)
		editor_frame(&gui, c.id, &d, c.o)
		click(&gui, bf.sub(c.id, core.Part.Row, 0))
		key(&gui, .End)
		if c.split {
			key(&gui, .Enter)
			editor_frame(&gui, c.id, &d, c.o)
			click(&gui, bf.sub(c.id, core.Part.Row, 1))
			key(&gui, .End)
		}
		for ch in c.seq {
			if ch == '\b' do key(&gui, .Backspace)
			else do type(&gui, string([]u8{u8(ch)}))
			editor_frame(&gui, c.id, &d, c.o)
		}
		hb := bf.kept(&gui, bf.sub(c.id, "editor.history"), Editor_History)
		switch c.id {
		case 70:
			testing.expect(t, len(hb.undo) == 1 && hb.undo_bytes == 0)
			editor_undo(&gui, c.id, &d, c.o)
			testing.expect_value(t, edit.value(&d[0]), "")
		case 71:
			testing.expect_value(t, hb.undo_bytes, 5)
			editor_undo(&gui, c.id, &d, c.o)
			testing.expect(t, len(d) == 2 && edit.value(&d[0]) == "é" && edit.value(&d[1]) == "")
			editor_undo(&gui, c.id, &d, c.o)
			testing.expect(t, len(d) == 1 && edit.value(&d[0]) == "é")
		case 72:
			testing.expect(t, hb.undo_bytes == 3 && len(hb.undo) == 1 && hb.undo[0].text == "abc")
			editor_undo(&gui, c.id, &d, c.o)
			testing.expect_value(t, hb.redo_bytes, 2)
		case 73:
			editor_undo(&gui, c.id, &d, c.o)
			testing.expect(t, edit.value(&d[0]) == "ab" && len(hb.undo) == 1 && len(hb.redo) == 0 && hb.redo_bytes == 0)
			type(&gui, "c")
			editor_frame(&gui, c.id, &d, c.o)
			testing.expect(t, len(hb.undo) == 0 && len(hb.redo) == 0)
		}
	}
}

@(test)
code_editor_highlight_layout_and_overlap :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	let_text :: "let value = 42"
	lines := init_lines(t, let_text)
	defer destroy_lines(&lines)
	editor_frame(&gui, 91, &lines, {highlight = hl_keyword})
	ks, kr, has_k := find_item(&gui, "let")
	ts, tr, has_t := find_item(&gui, " value = 42")
	if testing.expect(t, has_k && has_t) {
		testing.expect(t, ks.fg == HL_RED && ts.fg != HL_RED)
		testing.expect(t, near(kr.y, tr.y) && near(kr.h, tr.h) && near(tr.x, kr.x + kr.w))
		click_at(&gui, tr.x + tr.w / 2, tr.y + tr.h / 2)
		type(&gui, "Z")
		editor_frame(&gui, 91, &lines, {highlight = hl_keyword})
		got := edit.value(&lines[0])
		testing.expect(t, strings.index_byte(got, 'Z') > 3 && len(got) == len(let_text) + 1)
	}
	wrap_text := "abcdefghijabcdefghijabcdefghijabcdefghijabcdefghij"
	wlines := init_lines(t, wrap_text, "zz")
	defer destroy_lines(&wlines)
	wrap := Code_Editor{highlight = hl_keyword, style = {width = 120}}
	editor_frame(&gui, 93, &wlines, wrap)
	row := bf.sub(93, core.Part.Row, 0)
	first, flines, n := hl_row(&gui, row)
	if testing.expect(t, flines >= 2 && hl_spells(first, wrap_text)) {
		testing.expect(t, first[0].fg == HL_RED && first[1].fg != HL_RED)
		click(&gui, row)
		key(&gui, .Home)
		key(&gui, .Down)
		type(&gui, "X")
		editor_frame(&gui, 93, &wlines, wrap)
		got := edit.value(&wlines[0])
		testing.expect(t, len(got) == len(wrap_text) + 1 && got[n] == 'X' && got[:n] == wrap_text[:n])
	}
	olines := init_lines(t, "abcdefghij")
	defer destroy_lines(&olines)
	editor_frame(&gui, 94, &olines, {highlight = hl_overlap})
	olabels, olines_n, _ := hl_row(&gui, bf.sub(94, core.Part.Row, 0))
	testing.expect(t, hl_spells(olabels, "abcdefghij") && olines_n == 1)
}

@(test)
code_view_replays_edits_and_theme_changes :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	build :: proc(gui: ^bf.UI, th: core.Theme, lines: []string) -> uint {
		code_view(test_page(gui), th, 2, lines, Code{height = 120})
		bf.finish(gui)
		return gui.frame.total_used
	}
	lines := []string{"alpha", "beta", "gamma"}
	cold := build(&gui, core.dark_theme(), lines)
	warm := build(&gui, core.dark_theme(), lines)
	testing.expect(t, warm < cold && shown(&gui, "beta") == 1)
	lines[1] = "delta"
	changed := build(&gui, core.dark_theme(), lines)
	testing.expect(t, changed > warm && shown(&gui, "delta") == 1 && shown(&gui, "beta") == 0)
	dark := build(&gui, core.dark_theme(), lines)
	light := build(&gui, core.light_theme(), lines)
	again := build(&gui, core.light_theme(), lines)
	testing.expect(t, light > dark && again < light)
}
