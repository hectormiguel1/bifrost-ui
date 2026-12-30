#+build !js
package ui_text

import bf "bifrost:."
import bft "bifrost:text"
import "core:strings"
import "core:testing"
import "../core"

@(private = "file") join_line_text :: proc(line: Line, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for sp in line.spans do strings.write_string(&b, sp.content)
	return strings.to_string(b)
}

@(private = "file") free_lines :: proc(lines: []Line) {
	for line in lines do delete(line.spans)
	delete(lines)
}

@(private = "file") rich_sample :: proc(color: bf.Color) -> [5]Span {
	return {
		{content = "Hello "}, {content = "bold", bold = true}, {content = " "},
		{content = "code", mono = true, color = color}, {content = "  world"},
	}
}

@(private = "file") diff_frame :: proc(gui: ^bf.UI, th: core.Theme, lines: []Diff_Line) {
	diff_view(test_page(gui), th, 30, lines, {height = 110})
	bf.finish(gui)
}

@(test)
wrap_rich_spans_styles_wrapping_and_newlines :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	spans := rich_sample(bf.rgb(0x55AAFF))
	lines := wrap_rich_spans(&gui.font, spans[:], 14, 600, context.allocator)
	defer free_lines(lines)
	joined := join_line_text(lines[0], context.allocator)
	defer delete(joined)
	found_bold, found_mono := false, false
	for sp in lines[0].spans {
		if sp.content == "bold" && sp.bold do found_bold = true
		if sp.content == "code" && sp.mono && sp.color == bf.rgb(0x55AAFF) do found_mono = true
	}
	testing.expect(t, len(lines) == 1 && joined == "Hello bold code  world" && found_bold && found_mono)
	aw, _ := bft.measure(&gui.font, "alpha", 14)
	bw, _ := bft.measure(&gui.font, "beta", 14, bold = true)
	gw, _ := bft.measure(&gui.font, "gamma", 14)
	max_w := max(aw, bw, gw) + 1
	in_s := []Span{{content = "alpha "}, {content = "beta", bold = true}, {content = " gamma"}}
	wrapped := wrap_rich_spans(&gui.font, in_s, 14, max_w, context.allocator)
	defer free_lines(wrapped)
	testing.expect_value(t, len(wrapped), 3)
	for want, i in ([]string{"alpha", "beta", "gamma"}) {
		txt := join_line_text(wrapped[i], context.allocator)
		defer delete(txt)
		testing.expect(t, txt == want && wrapped[i].width <= max_w)
	}
	eu_w, _ := bft.measure(&gui.font, "ééé", 14)
	mb := wrap_rich_spans(&gui.font, []Span{{content = "éééééééééé"}}, 14, eu_w + 0.5, context.allocator)
	defer free_lines(mb)
	rebuilt := strings.builder_make(context.allocator)
	defer strings.builder_destroy(&rebuilt)
	for line in mb do for sp in line.spans do strings.write_string(&rebuilt, sp.content)
	testing.expect(t, len(mb) >= 3 && strings.to_string(rebuilt) == "éééééééééé")
	empty := wrap_rich_spans(&gui.font, nil, 14, 200, context.allocator)
	defer free_lines(empty)
	nl := wrap_rich_spans(&gui.font, []Span{{content = "one\n\ntwo"}}, 14, 400, context.allocator)
	defer free_lines(nl)
	ok_nl := len(nl) == 3 && nl[0].spans[0].content == "one" && len(nl[1].spans) == 0 && nl[2].spans[0].content == "two"
	testing.expect(t, len(empty) == 0 && ok_nl)
}

@(test)
rich_text_renders_styled_spans_and_rewraps :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	accent := bf.rgb(0xFF8844)
	spans := rich_sample(accent)
	box := rich_text(test_page(&gui), th, 10, spans[:4], {width = 400})
	bf.finish(&gui)
	hs, hr, ok1 := find_item(&gui, "Hello ")
	bs, br, ok2 := find_item(&gui, "bold")
	_, sr, ok3 := find_item(&gui, " ")
	cs, cr, ok4 := find_item(&gui, "code")
	testing.expect(t, bf.bounds(box).w == 400 && ok1 && ok2 && ok3 && ok4)
	testing.expect(t, !hs.bold && !hs.mono && bs.bold && !bs.mono && sr.w > 0 && cs.mono && cs.fg == accent)
	testing.expect(t, near(br.x, hr.x + hr.w) && near(cr.x, sr.x + sr.w))
	rich_text(test_page(&gui), th, 10, []Span{{content = "alpha beta gamma delta"}}, {width = 60})
	bf.finish(&gui)
	testing.expect(t, label_count(&gui) >= 2)
	for it, i in gui.items do if it.value != "" do testing.expect(t, bf.bounds({&gui, i}).w <= 60)
}

@(test)
markdown_view_subset_empty_and_wrapped_bullet :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	src := "# Heading 1\n## Heading 2\n### Heading 3\n\n- Bullet **one**\n* Bullet `two`\n" +
		"Use `a **b** c` and **bold** text\nUnclosed `code and **bold\nEmpty ``"
	markdown_view(test_page(&gui), th, 20, src, {width = 500})
	bf.finish(&gui)
	f := th.font
	for h in ([]struct{
		s: string,
		fs: f32,
	}{{"Heading 1", f.heading}, {"Heading 2", f.title}, {"Heading 3", f.body}}) {
		st, _, ok := find_item(&gui, h.s)
		testing.expect(t, ok && st.bold && st.font_size == h.fs)
	}
	bo, _, oko := find_item(&gui, "one")
	ct, _, okt := find_item(&gui, "two")
	testing.expect(t, shown(&gui, "•") == 2 && oko && bo.bold && okt && ct.mono && ct.fg == th.colors.accent)
	_, ur, oku := find_item(&gui, "Use ")
	ls, lr, okl := find_item(&gui, "a **b** c")
	_, ar, oka := find_item(&gui, " and ")
	bs, br, okb := find_item(&gui, "bold")
	_, tr, okx := find_item(&gui, " text")
	testing.expect(t, oku && okl && oka && okb && okx && ls.mono && !ls.bold && bs.bold && !bs.mono)
	adj := near(lr.x, ur.x + ur.w) && near(ar.x, lr.x + lr.w)
	testing.expect(t, adj && near(br.x, ar.x + ar.w) && near(tr.x, br.x + br.w))
	testing.expect(t, shown(&gui, "Unclosed `code and **bold") == 1 && shown(&gui, "Empty ``") == 1)
	markdown_view(test_page(&gui), th, 21, "", {width = 300})
	bf.finish(&gui)
	testing.expect_value(t, label_count(&gui), 0)
	markdown_view(test_page(&gui), th, 21, "- alpha beta gamma delta epsilon zeta eta theta", {width = 120})
	bf.finish(&gui)
	bl := 0
	for it, i in gui.items {
		if it.value == "" || it.value == "•" do continue
		bl += 1
		testing.expect(t, bf.bounds({&gui, i}).w <= 120)
	}
	testing.expect(t, bl >= 2)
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
	diff_frame(&gui, th, lines)
	testing.expect(t, shown(&gui, "same") >= 1 && shown(&gui, "added   line") >= 1 && shown(&gui, "removed") >= 1)
	testing.expect(t, shown(&gui, "1") == 1 && shown(&gui, "2") == 1 && shown(&gui, "0") == 0)
	testing.expect(t, shown(&gui, "1500") == 0 && len(gui.items) < 80)
	testing.expect(t, count_color(gui.quads, core.fade(th.colors.success, 0.14)) >= 1)
	testing.expect(t, count_color(gui.quads, core.fade(th.colors.danger, 0.14)) >= 1)
	cl := th.colors
	for c in ([]struct{
		s: string,
		fg: bf.Color,
	}{{"added   line", cl.success}, {"removed", cl.danger}, {"same", cl.text}}) {
		st, _, ok := find_item(&gui, c.s)
		testing.expect(t, ok && st.fg == c.fg && st.mono)
	}
	diff_frame(&gui, th, lines)
	testing.expect(t, gui.layout_cache.replaying)
	lines[0].content = "updated"
	diff_frame(&gui, th, lines)
	testing.expect_value(t, shown(&gui, "updated"), 1)
	bf.kept(&gui, 30, core.View).scroll.y = f32(1000) * (core.row_height(th) - 6)
	diff_frame(&gui, th, lines)
	testing.expect(t, shown(&gui, "1001") == 1 && shown(&gui, "1") == 0 && len(gui.items) < 80)
	diff_frame(&gui, th, nil)
	testing.expect_value(t, len(gui.components), 0)
}

@(private = "file") Log_Hook_Test :: struct {
	gui: bf.UI,
	entries: [2]Log_Entry,
	matched: int,
	custom: bool,
}
@(private = "file") log_test_prefix :: proc(i: int, _: rawptr) -> string { return "time " if i == 1 else "" }
@(private = "file") log_test_row :: proc(row: bf.Element, i: int, user: rawptr) {
	(cast(^Log_Hook_Test)user).custom = i == 1
	bf.label(row, "custom row")
}

@(test)
log_hooks_prefix_renderer_count_and_follow_transition :: proc(t: ^testing.T) {
	r := Log_Hook_Test{gui = test_ui(t), entries = {{.Info, "first"}, {.Error, "second"}}}
	defer bf.destroy(&r.gui)
	frame :: proc(r: ^Log_Hook_Test, id: u64, o: Log) {
		log_view(test_page(&r.gui, 320, 96), core.dark_theme(), id, r.entries[:], o)
		bf.finish(&r.gui)
	}
	frame(&r, 91, {height = 48, filter = "second", prefix = log_test_prefix, user = &r, matched = &r.matched})
	testing.expect(t, r.matched == 1 && shown(&r.gui, "time ") == 1 && shown(&r.gui, "second") == 1)
	frame(&r, 92, {height = 48, filter = "second", render = log_test_row, user = &r})
	testing.expect(t, r.custom && shown(&r.gui, "custom row") > 0)
	frame(&r, 93, {height = 24, follow = false})
	v := bf.kept(&r.gui, 93, core.View)
	v.scroll.y = 0
	frame(&r, 93, {height = 24, follow = true})
	testing.expect(t, v.scroll.limit > 0 && v.scroll.y == v.scroll.limit)
}
