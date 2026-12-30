#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:strings"
import "core:testing"
import "../core"

// These checks read only the finished frame: labels from gui.items and their
// bounds from gui.nodes. They do not depend on how the editor records runs.

@(private) HL_LET := "let value = 42"
@(private) HL_WRAP := "abcdefghijabcdefghijabcdefghijabcdefghijabcdefghij"

HL_Label :: struct {
	text: string,
	rect: bf.Rect,
	fg:   bf.Color,
}

@(private) HL_RED := bf.Color{1, 0, 0, 1}
@(private) HL_KEYWORD := [1]Editor_Span{{start = 0, end = 3, color = bf.Color{1, 0, 0, 1}}}
@(private) HL_OVERLAP := [2]Editor_Span{
	{start = 0, end = 5, color = bf.Color{1, 0, 0, 1}},
	{start = 3, end = 8, color = bf.Color{0, 0, 1, 1}},
}

@(private)
hl_keyword :: proc(_: rawptr, row: int, text: string) -> []Editor_Span {
	if row != 0 || len(text) < 3 do return nil
	return HL_KEYWORD[:]
}

@(private)
hl_overlap :: proc(_: rawptr, row: int, text: string) -> []Editor_Span {
	if row != 0 || len(text) < 8 do return nil
	return HL_OVERLAP[:]
}

@(private)
hl_append :: proc(t: ^testing.T, lines: ^[dynamic]edit.Edit, value: string) {
	line, err := edit.init(value)
	if testing.expect_value(t, err, runtime.Allocator_Error.None) do append(lines, line)
}

@(private)
hl_build :: proc(gui: ^bf.UI, id: u64, lines: ^[dynamic]edit.Edit, o: Code_Editor) {
	code_editor(test_page(gui), core.dark_theme(), id, lines, o)
	bf.finish(gui)
}

// Content labels of one logical row in paint order. The gutter label comes first and is skipped.
@(private)
hl_row :: proc(gui: ^bf.UI, row: u64) -> []HL_Label {
	row_idx, ok := gui.indices[row]
	if !ok do return nil
	out := make([dynamic]HL_Label, context.temp_allocator)
	gutter := true
	for item, i in gui.items {
		if item.value == "" do continue
		inside := false
		for p := gui.nodes[i].parent; p >= 0; p = gui.nodes[p].parent {
			if p == row_idx {
				inside = true
				break
			}
		}
		if !inside do continue
		if gutter {
			gutter = false
			continue
		}
		append(&out, HL_Label{text = item.value, rect = bf.bounds(bf.Element{ui = gui, index = i}), fg = item.style.fg})
	}
	return out[:]
}

// First label in the frame whose text contains needle.
@(private)
hl_find :: proc(gui: ^bf.UI, needle: string) -> (l: HL_Label, ok: bool) {
	for item, i in gui.items {
		if !strings.contains(item.value, needle) do continue
		return HL_Label{text = item.value, rect = bf.bounds(bf.Element{ui = gui, index = i}), fg = item.style.fg}, true
	}
	return
}

// Byte length of the visual line that starts at labels[0].
@(private)
hl_line_len :: proc(labels: []HL_Label) -> (n: int) {
	for l, i in labels {
		if i > 0 && !near(l.rect.y, labels[0].rect.y) do break
		n += len(l.text)
	}
	return
}

// A visual line starts wherever the label top moves.
@(private)
hl_count_lines :: proc(labels: []HL_Label) -> (n: int) {
	for l, i in labels {
		if i == 0 || !near(l.rect.y, labels[i - 1].rect.y) do n += 1
	}
	return
}

// True when the labels, read in paint order, spell out text exactly once.
@(private)
hl_spells :: proc(labels: []HL_Label, text: string) -> bool {
	at := 0
	for l in labels {
		end := at + len(l.text)
		if end > len(text) || text[at:end] != l.text do return false
		at = end
	}
	return at == len(text)
}

@(test)
highlight_keeps_colored_label_and_plain_tail_on_one_line :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer { for &line in lines do edit.destroy(&line); delete(lines) }
	hl_append(t, &lines, HL_LET)
	hl_build(&gui, 91, &lines, {highlight = hl_keyword})
	keyword, has_keyword := hl_find(&gui, "let")
	tail, has_tail := hl_find(&gui, " value = 42")
	if !testing.expect(t, has_keyword && has_tail, "keyword and tail labels are drawn") do return
	testing.expect(t, keyword.fg == HL_RED, "the keyword label carries the span color")
	testing.expect(t, tail.fg != HL_RED, "the tail label keeps the plain color")
	testing.expect(t, near(keyword.rect.y, tail.rect.y) && near(keyword.rect.h, tail.rect.h), "keyword and tail share one visual line")
	testing.expect(t, near(tail.rect.x, keyword.rect.x + keyword.rect.w), "the tail starts where the keyword label ends")
}

@(test)
highlight_click_past_first_token_then_typing_edits_later_token :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer { for &line in lines do edit.destroy(&line); delete(lines) }
	hl_append(t, &lines, HL_LET)
	hl_build(&gui, 92, &lines, {highlight = hl_keyword})
	tail, has_tail := hl_find(&gui, " value = 42")
	if !testing.expect(t, has_tail, "tail label is drawn") do return
	click_at(&gui, tail.rect.x + tail.rect.w / 2, tail.rect.y + tail.rect.h / 2)
	type(&gui, "Z")
	hl_build(&gui, 92, &lines, {highlight = hl_keyword})
	got := edit.value(&lines[0])
	k := strings.index_byte(got, 'Z')
	testing.expect(t, k > 3, "the Z lands after the keyword token")
	testing.expect_value(t, len(got), len(HL_LET) + 1)
	if k >= 0 && len(got) == len(HL_LET) + 1 {
		after := k + 1
		testing.expect(t, got[:k] == HL_LET[:k] && got[after:] == HL_LET[k:], "only the Z is inserted")
	}
	zlabel, has_z := hl_find(&gui, "Z")
	keyword, _ := hl_find(&gui, "let")
	testing.expect(t, has_z && zlabel.rect.x + 0.01 >= keyword.rect.x + keyword.rect.w, "the Z is drawn after the keyword label")
}

@(test)
highlight_down_moves_to_next_visual_line_not_next_row :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer { for &line in lines do edit.destroy(&line); delete(lines) }
	hl_append(t, &lines, HL_WRAP)
	hl_append(t, &lines, "zz")
	wrap := Code_Editor{highlight = hl_keyword, style = bf.Style{width = 120}}
	hl_build(&gui, 93, &lines, wrap)
	row := bf.sub(93, core.Part.Row, 0)
	first := hl_row(&gui, row)
	if !testing.expect(t, hl_count_lines(first) >= 2, "the first row wraps into visual lines") do return
	testing.expect(t, hl_spells(first, HL_WRAP), "the row labels spell the document line")
	testing.expect(t, first[0].text == HL_WRAP[:3] && first[0].fg == HL_RED, "the first piece carries the keyword color")
	testing.expect(t, first[1].fg != HL_RED, "the second piece keeps the plain color")
	testing.expect(t, near(first[0].rect.y, first[1].rect.y) && near(first[0].rect.h, first[1].rect.h), "the first two pieces share one visual line")
	testing.expect(t, near(first[1].rect.x, first[0].rect.x + first[0].rect.w), "the second piece starts where the keyword ends")
	n := hl_line_len(first)
	click(&gui, row)
	key(&gui, .Home)
	key(&gui, .Down)
	type(&gui, "X")
	hl_build(&gui, 93, &lines, wrap)
	rest := n + 1
	got := edit.value(&lines[0])
	testing.expect(t, len(got) == len(HL_WRAP) + 1 && got[:n] == HL_WRAP[:n] && got[n] == 'X' && got[rest:] == HL_WRAP[n:], "Down from the first visual line types at the start of the second")
	testing.expect_value(t, len(lines), 2)
	testing.expect_value(t, edit.value(&lines[1]), "zz")
	after := hl_row(&gui, row)
	x, has_x := hl_find(&gui, "X")
	testing.expect(t, has_x && hl_count_lines(after) >= 2 && x.rect.y > after[0].rect.y, "the X is drawn on a later visual line")
}

@(test)
highlight_overlapping_spans_do_not_duplicate_text :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines: [dynamic]edit.Edit
	defer { for &line in lines do edit.destroy(&line); delete(lines) }
	hl_append(t, &lines, "abcdefghij")
	hl_build(&gui, 94, &lines, {highlight = hl_overlap})
	labels := hl_row(&gui, bf.sub(94, core.Part.Row, 0))
	testing.expect(t, hl_spells(labels, "abcdefghij"), "overlapping spans paint each byte exactly once")
	testing.expect_value(t, hl_count_lines(labels), 1)
}
