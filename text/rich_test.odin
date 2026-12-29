#+build !js
package ui_text

import bf "bifrost:."
import bft "bifrost:text"
import "core:strings"
import "core:testing"
import "../core"

@(private = "file")
join_line_text :: proc(line: Line, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for sp in line.spans {
		strings.write_string(&b, sp.content)
	}
	return strings.to_string(b)
}

@(private = "file")
free_lines :: proc(lines: []Line) {
	for line in lines {
		delete(line.spans)
	}
	delete(lines)
}

@(private = "file")
find_item :: proc(gui: ^bf.UI, value: string) -> (style: bf.Style, bounds: bf.Rect, ok: bool) {
	for it, i in gui.items {
		if it.value == value {
			return it.style, bf.bounds({gui, i}), true
		}
	}
	return
}

@(test)
wrap_rich_spans_preserves_spaces_and_styles :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)

	spans := []Span{
		{content = "Hello "},
		{content = "bold", bold = true},
		{content = " "},
		{content = "code", mono = true, color = bf.rgb(0x55AAFF)},
		{content = "  world"},
	}

	lines := wrap_rich_spans(&gui.font, spans, 14, 600, context.allocator)
	defer free_lines(lines)

	testing.expect_value(t, len(lines), 1)
	joined := join_line_text(lines[0], context.allocator)
	defer delete(joined)
	testing.expect_value(t, joined, "Hello bold code  world")

	found_bold, found_mono := false, false
	for sp in lines[0].spans {
		if sp.content == "bold" && sp.bold do found_bold = true
		if sp.content == "code" && sp.mono && sp.color == bf.rgb(0x55AAFF) do found_mono = true
	}
	testing.expect(t, found_bold, "bold span preserved")
	testing.expect(t, found_mono, "mono span and color preserved")
}

@(test)
wrap_rich_spans_wraps_drops_break_ws_and_splits_utf8 :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)

	// Narrow width wraps between spans and drops pending break whitespace.
	spans := []Span{
		{content = "alpha "},
		{content = "beta", bold = true},
		{content = " gamma"},
	}
	alpha_w, _ := bft.measure(&gui.font, "alpha", 14)
	beta_w, _ := bft.measure(&gui.font, "beta", 14, bold = true)
	gamma_w, _ := bft.measure(&gui.font, "gamma", 14)
	max_word_w := max(alpha_w, beta_w, gamma_w) + 1
	lines := wrap_rich_spans(&gui.font, spans, 14, max_word_w, context.allocator)
	defer free_lines(lines)
	testing.expect_value(t, len(lines), 3)
	for line, i in lines {
		text := join_line_text(line, context.allocator)
		defer delete(text)
		switch i {
		case 0: testing.expect_value(t, text, "alpha")
		case 1: testing.expect_value(t, text, "beta")
		case 2: testing.expect_value(t, text, "gamma")
		}
		testing.expect(t, line.width <= max_word_w, "wrapped line stays within width")
	}

	// Over-long multibyte word breaks at UTF-8 rune boundaries.
	long := []Span{{content = "éééééééééé"}}
	max_w, _ := bft.measure(&gui.font, "ééé", 14)
	wrapped := wrap_rich_spans(&gui.font, long, 14, max_w + 0.5, context.allocator)
	defer free_lines(wrapped)
	testing.expect(t, len(wrapped) >= 3, "over-long word wraps into multiple lines")
	rebuilt := strings.builder_make(context.allocator)
	defer strings.builder_destroy(&rebuilt)
	for line in wrapped {
		for sp in line.spans do strings.write_string(&rebuilt, sp.content)
	}
	testing.expect_value(t, strings.to_string(rebuilt), "éééééééééé")
}

@(test)
wrap_rich_spans_empty_and_newlines :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)

	empty := wrap_rich_spans(&gui.font, nil, 14, 200, context.allocator)
	defer free_lines(empty)
	testing.expect_value(t, len(empty), 0)

	lines := wrap_rich_spans(&gui.font, []Span{{content = "one\n\ntwo"}}, 14, 400, context.allocator)
	defer free_lines(lines)
	testing.expect_value(t, len(lines), 3)
	testing.expect_value(t, lines[0].spans[0].content, "one")
	testing.expect_value(t, len(lines[1].spans), 0)
	testing.expect_value(t, lines[2].spans[0].content, "two")
}

@(test)
rich_text_renders_styled_spans_with_spacing :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	accent := bf.rgb(0xFF8844)
	spans := []Span{
		{content = "Hello "},
		{content = "bold", bold = true},
		{content = " "},
		{content = "code", mono = true, color = accent},
	}

	box := rich_text(test_page(&gui), th, 10, spans, {width = 400})
	bf.finish(&gui)
	testing.expect(t, bf.bounds(box).w == 400, "explicit width honored")

	hello_s, hello_r, ok1 := find_item(&gui, "Hello ")
	bold_s, bold_r, ok2 := find_item(&gui, "bold")
	_, space_r, ok3 := find_item(&gui, " ")
	code_s, code_r, ok4 := find_item(&gui, "code")
	testing.expect(t, ok1 && ok2 && ok3 && ok4, "all spans rendered verbatim")
	testing.expect(t, !hello_s.bold && !hello_s.mono)
	testing.expect(t, bold_s.bold && !bold_s.mono)
	testing.expect(t, space_r.w > 0)
	testing.expect(t, code_s.mono && code_s.fg == accent)
	testing.expect(t, near(bold_r.x, hello_r.x + hello_r.w), "bold follows trailing space")
	testing.expect(t, near(code_r.x, space_r.x + space_r.w), "code follows space span")

	// Resizing explicit width takes effect on the next frame immediately.
	rich_text(test_page(&gui), th, 10, []Span{{content = "alpha beta gamma delta"}}, {width = 60})
	bf.finish(&gui)
	label_count := 0
	for it, i in gui.items {
		if it.value == "" do continue
		label_count += 1
		testing.expectf(t, bf.bounds({&gui, i}).w <= 60, "line %q exceeds width", it.value)
	}
	testing.expect(t, label_count >= 2, "text wraps after width shrinks")
}

@(test)
markdown_view_renders_subset_and_preserves_spaces :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	source := "# Heading 1\n## Heading 2\n### Heading 3\n\n- Bullet **one**\n* Bullet `two`\nUse `a **b** c` and **bold** text\nUnclosed `code and **bold\nEmpty ``"

	markdown_view(test_page(&gui), th, 20, source, {width = 500})
	bf.finish(&gui)

	h1, _, ok_h1 := find_item(&gui, "Heading 1")
	h2, _, ok_h2 := find_item(&gui, "Heading 2")
	h3, _, ok_h3 := find_item(&gui, "Heading 3")
	testing.expect(t, ok_h1 && h1.bold && h1.font_size == th.font.heading)
	testing.expect(t, ok_h2 && h2.bold && h2.font_size == th.font.title)
	testing.expect(t, ok_h3 && h3.bold && h3.font_size == th.font.body)

	testing.expect_value(t, shown(&gui, "•"), 2)
	b_one, _, ok_one := find_item(&gui, "one")
	testing.expect(t, ok_one && b_one.bold)
	c_two, _, ok_two := find_item(&gui, "two")
	testing.expect(t, ok_two && c_two.mono && c_two.fg == th.colors.accent)

	// Spaces around inline code and bold stay intact and bold inside code stays literal.
	_, use_r, ok_use := find_item(&gui, "Use ")
	lit_s, lit_r, ok_lit := find_item(&gui, "a **b** c")
	_, and_r, ok_and := find_item(&gui, " and ")
	bold_s, bold_r, ok_bold := find_item(&gui, "bold")
	_, text_r, ok_text := find_item(&gui, " text")
	testing.expect(t, ok_use && ok_lit && ok_and && ok_bold && ok_text, "inline spans and spaces rendered")
	testing.expect(t, lit_s.mono && !lit_s.bold, "bold inside inline code stays literal")
	testing.expect(t, bold_s.bold && !bold_s.mono)
	testing.expect(t, near(lit_r.x, use_r.x + use_r.w))
	testing.expect(t, near(and_r.x, lit_r.x + lit_r.w))
	testing.expect(t, near(bold_r.x, and_r.x + and_r.w))
	testing.expect(t, near(text_r.x, bold_r.x + bold_r.w))

	testing.expect_value(t, shown(&gui, "Unclosed `code and **bold"), 1)
	testing.expect_value(t, shown(&gui, "Empty ``"), 1)
}

@(test)
markdown_view_empty_and_wrapped_bullet :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	markdown_view(test_page(&gui), th, 21, "", {width = 300})
	bf.finish(&gui)
	labels := 0
	for it in gui.items do if it.value != "" do labels += 1
	testing.expect_value(t, labels, 0)

	markdown_view(test_page(&gui), th, 21, "- alpha beta gamma delta epsilon zeta eta theta", {width = 120})
	bf.finish(&gui)
	bullet_lines := 0
	for it, i in gui.items {
		if it.value == "" || it.value == "•" do continue
		bullet_lines += 1
		testing.expectf(t, bf.bounds({&gui, i}).w <= 120, "bullet line %q exceeds width", it.value)
	}
	testing.expect(t, bullet_lines >= 2, "bullet text wraps on first frame when width is known")
}

@(test)
diff_view_virtualizes_and_renders_kinds :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	lines := make([]Diff_Line, 2000)
	defer delete(lines)
	for &l, i in lines {
		switch i % 3 {
		case 0: l = {kind = .Context, content = "same", number = i + 1}
		case 1: l = {kind = .Add, content = "added\tline", number = i + 1}
		case 2: l = {kind = .Remove, content = "removed", number = 0}
		}
	}

	diff_view(test_page(&gui), th, 30, lines, {height = 110})
	bf.finish(&gui)

	testing.expect(t, shown(&gui, "same") >= 1 && shown(&gui, "added   line") >= 1 && shown(&gui, "removed") >= 1)
	testing.expect(t, shown(&gui, "1") == 1 && shown(&gui, "2") == 1)
	testing.expect(t, shown(&gui, "0") == 0, "zero line number stays hidden")
	testing.expect(t, shown(&gui, "1500") == 0 && len(gui.items) < 80, "off-screen diff rows are not built")
	testing.expect(t, count_color(gui.quads, core.fade(th.colors.success, 0.14)) >= 1, "add tint drawn")
	testing.expect(t, count_color(gui.quads, core.fade(th.colors.danger, 0.14)) >= 1, "remove tint drawn")

	add_s, _, ok_add := find_item(&gui, "added   line")
	rem_s, _, ok_rem := find_item(&gui, "removed")
	ctx_s, _, ok_ctx := find_item(&gui, "same")
	testing.expect(t, ok_add && add_s.fg == th.colors.success && add_s.mono)
	testing.expect(t, ok_rem && rem_s.fg == th.colors.danger && rem_s.mono)
	testing.expect(t, ok_ctx && ctx_s.fg == th.colors.text && ctx_s.mono)

	// Rebuilding unchanged rows hits cache; updating a visible row reflects immediately.
	diff_view(test_page(&gui), th, 30, lines, {height = 110})
	bf.finish(&gui)
	testing.expect(t, gui.layout_cache.replaying, "unchanged diff rows are cached")
	lines[0].content = "updated"
	diff_view(test_page(&gui), th, 30, lines, {height = 110})
	bf.finish(&gui)
	testing.expect(t, shown(&gui, "updated") == 1)

	// Scrolling reveals far rows while keeping built item count bounded.
	v := bf.kept(&gui, 30, core.View)
	testing.expect(t, v != nil)
	v.scroll.y = f32(1000) * (core.row_height(th) - 6)
	diff_view(test_page(&gui), th, 30, lines, {height = 110})
	bf.finish(&gui)
	testing.expect(t, shown(&gui, "1001") == 1 && shown(&gui, "1") == 0)
	testing.expect(t, len(gui.items) < 80, "scrolled diff remains virtualized")

	// Empty diff builds cleanly.
	diff_view(test_page(&gui), th, 30, nil, {height = 110})
	bf.finish(&gui)
	testing.expect_value(t, len(gui.components), 0)
}
