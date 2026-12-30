#+build !js
package ui_text

import bf "bifrost:."
import bft "bifrost:text"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import "../core"

@(private = "file") para_break_oracle :: proc(f: ^bft.Font, src: string, width: f32, s: bf.Style) -> (end, next: int) {
	used, space := f32(0), 0
	for i := 0; i < len(src); {
		if src[i] == ' ' && (i == 0 || src[i - 1] != ' ') do space = i
		_, n := utf8.decode_rune_in_string(src[i:])
		w, _ := bft.measure(f, src[i:i + n], s.font_size, s.bold, s.mono)
		if used + w > width && i > 0 {
			if space > 0 do return space, skip_spaces(src, space)
			return i, i
		}
		used += w
		i += n
	}
	return len(src), len(src)
}

@(private = "file") para_frame :: proc(g: ^bf.UI, id: u64, txt: string, s: bf.Style, lim := 0) -> (bf.Element, bool) {
	box := paragraph_clamped(test_page(g), core.dark_theme(), id, txt, lim, s)
	bf.finish(g)
	return box, g.layout_cache.replaying
}

@(private = "file") para_two :: proc(gui: ^bf.UI, id: u64, text: string, style: bf.Style) -> bf.Element {
	para_frame(gui, id, text, style)
	box, _ := para_frame(gui, id, text, style)
	return box
}

@(private = "file") para_labels :: proc(gui: ^bf.UI) -> string {
	values := make([dynamic]string, context.temp_allocator)
	for item in gui.items do if item.value != "" do append(&values, item.value)
	return strings.join(values[:], "|", context.temp_allocator)
}

@(test)
para_break_matches_the_measured_line_breaks :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	texts := []string{
		"alpha beta gamma delta epsilon", "WWW iiii  mmm\tx \u00e9\u00fc \u6f22\u5b57 end", "  lead  ~{}[]\\^`@ ok",
	}
	for &line in ([]bf.Style{{font_size = 12}, {font_size = 16, bold = true}, {font_size = 20, mono = true}}) {
		m := para_metrics(&gui.font, &line)
		for text in texts do for start := 0; start < len(text); start += 5 do for w in ([]f32{20, 57.5, 120, 300}) {
			end, next := para_break(&m, text[start:], w)
			wend, wnext := para_break_oracle(&gui.font, text[start:], w, line)
			testing.expectf(t, end == wend && next == wnext, "%q@%v: %d/%d != %d/%d", text[start:], w, end, next, wend, wnext)
		}
	}
}

@(test)
paragraph_wrapping_newlines_and_clamping :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	text := "alpha beta gamma delta epsilon"
	box := para_two(&gui, 1, text, {width = 120})
	testing.expect(t, shown(&gui, text) == 0 && bf.bounds(box).h > 2 * th.font.body)
	for item, i in gui.items do if item.value != "" do testing.expect(t, bf.bounds({&gui, i}).w <= 120)
	para_two(&gui, 2, "one\n\ntwo", {width = 640})
	testing.expect(t, shown(&gui, "one") == 1 && shown(&gui, "two") == 1 && shown(&gui, " ") == 1)
	long := "wwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwww"
	para_two(&gui, 3, long, {width = 60})
	testing.expect(t, shown(&gui, long) == 0 && label_count(&gui) > 1)
	fits, _ := bft.measure(&gui.font, "aaa bbb", th.font.body)
	para_two(&gui, 4, "aaa bbb ccc", {width = fits + 0.5})
	testing.expect(t, shown(&gui, "aaa bbb") == 1 && shown(&gui, "ccc") == 1 && shown(&gui, "aaa") == 0)
	col_build :: proc(gui: ^bf.UI, th: core.Theme, txt: string) -> bf.Element {
		b := paragraph(bf.div(test_page(gui), {width = 120, align = .Stretch}), th, 5, txt)
		bf.finish(gui)
		return b
	}
	col_txt := "alpha beta gamma delta epsilon zeta eta theta iota kappa"
	col_build(&gui, th, col_txt)
	lines := 0
	for frame in 0 ..< 6 {
		b := col_build(&gui, th, col_txt)
		n := label_count(&gui)
		if frame == 0 do lines = n
		testing.expect(t, bf.bounds(b).w == 120 && n == lines)
	}
	testing.expect(t, lines > 2)
	paragraph(bf.begin(&gui, 120, 500, {align = .Stretch}), th, 6, "alpha beta gamma delta epsilon zeta eta theta")
	bf.finish(&gui)
	testing.expect(t, label_count(&gui) > 1)
	for item, i in gui.items do if item.value != "" do testing.expect(t, bf.bounds({&gui, i}).w <= 120)
	para_frame(&gui, 7, "alpha beta gamma delta epsilon zeta", {width = 70}, 2)
	testing.expect(t, label_count(&gui) == 2 && strings.has_suffix(para_labels(&gui), "…"))
	para_frame(&gui, 8, "short text", {width = 300}, 2)
	testing.expect(t, shown(&gui, "short text") == 1 && shown(&gui, "…") == 0)
	six, _ := bft.measure(&gui.font, "iiiiii", th.font.body, false, true)
	para_two(&gui, 9, "iiiiiiiiii", {width = six + 0.5, mono = true})
	testing.expect(t, shown(&gui, "iiiiii") == 1 && shown(&gui, "iiii") == 1)
	for item in gui.items do if item.value != "" do testing.expect(t, item.style.mono)
}

@(test)
paragraph_cache_replay_and_empty_model :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	txt := "alpha beta gamma delta epsilon zeta eta theta iota kappa"
	_, h0 := para_frame(&gui, 1, txt, {width = 120})
	wide := para_labels(&gui)
	_, h1 := para_frame(&gui, 1, txt, {width = 120})
	_, h2 := para_frame(&gui, 1, txt, {width = 60})
	_, h3 := para_frame(&gui, 1, txt, {width = 60})
	narrow := para_labels(&gui)
	_, h4 := para_frame(&gui, 1, txt, {width = 60})
	testing.expect(t, !h0 && h1 && h2 && !h3 && h4 && narrow != wide)
	for s in ([]struct{
		id: u64,
		txt: string,
		st: bf.Style,
		max_l: int,
		want: bool,
	}{
		{2, "one two", {width = 60}, 0, false}, {2, "one two", {width = 60}, 0, true},
		{2, "one two", {width = 60, font_size = 20}, 0, false},
		{2, "one two", {width = 60, font_size = 20, bold = true}, 0, false},
		{2, "one two", {width = 60, font_size = 20, bold = true, mono = true}, 0, false},
		{2, "one two", {width = 60, font_size = 20, bold = true, mono = true}, 0, true},
		{3, txt, {width = 120}, 1, false}, {3, txt, {width = 120}, 1, true}, {3, txt, {width = 120}, 2, false},
	}) {
		_, hit := para_frame(&gui, s.id, s.txt, s.st, s.max_l)
		testing.expectf(t, hit == s.want, "%q max=%d: %v != %v", s.txt, s.max_l, hit, s.want)
		if s.max_l == 1 do testing.expect(t, strings.has_suffix(para_labels(&gui), "…"))
	}
	state := bf.kept(&gui, 3, Para)
	testing.expect(t, state != nil && state.lines.text == "" && state.lines.wrap == 120)
}
