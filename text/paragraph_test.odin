#+build !js
package ui_text

import bf "bifrost:."
import bft "bifrost:text"
import "core:testing"
import "core:unicode/utf8"
import "../core"

// The line break before paragraph's per-glyph metrics: each rune measured by bft.measure.
@(private = "file")
para_break_oracle :: proc(font: ^bft.Font, src: string, width: f32, line: bf.Style) -> (end, next: int) {
	used, space := f32(0), 0
	for i := 0; i < len(src); {
		if src[i] == ' ' && (i == 0 || src[i - 1] != ' ') do space = i
		_, n := utf8.decode_rune_in_string(src[i:])
		w, _ := bft.measure(font, src[i:i + n], line.font_size, line.bold, line.mono)
		if used + w > width && i > 0 {
			if space > 0 do return space, skip_spaces(src, space)
			return i, i
		}
		used += w
		i += n
	}
	return len(src), len(src)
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
		for text in texts {
			for start := 0; start < len(text); start += 5 {
				for width in ([]f32{20, 57.5, 120, 300}) {
					end, next := para_break(&m, text[start:], width)
					wend, wnext := para_break_oracle(&gui.font, text[start:], width, line)
					testing.expectf(t, end == wend && next == wnext, "%q at %v: got %d/%d want %d/%d", text[start:], width, end, next, wend, wnext)
				}
			}
		}
	}
}

// Builds one frame of a paragraph in a box of the given width, and returns the box.
@(private = "file")
para_frame :: proc(gui: ^bf.UI, th: core.Theme, text: string, width: f32) -> bf.Element {
	box := paragraph(test_page(gui), th, 1, text, {width = width})
	bf.finish(gui)
	return box
}

@(test)
paragraph_wraps_to_the_width_its_parent_gives :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	text := "alpha beta gamma delta epsilon"
	// An explicit width is known before the first paint.
	para_frame(&gui, th, text, 120)
	testing.expect_value(t, shown(&gui, text), 0)

	box := para_frame(&gui, th, text, 120)
	testing.expect_value(t, shown(&gui, text), 0)
	testing.expect(t, bf.bounds(box).h > 2 * th.font.body, "the text runs over several lines")
	for item, i in gui.items {
		if item.value != "" do testing.expectf(t, bf.bounds({&gui, i}).w <= 120, "line %q is wider than the box", item.value)
	}
}

@(test)
paragraph_keeps_newlines_and_breaks_long_words :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	para_frame(&gui, th, "one\n\ntwo", 640)
	para_frame(&gui, th, "one\n\ntwo", 640)
	testing.expect(t, shown(&gui, "one") == 1 && shown(&gui, "two") == 1, "each line is its own label")
	testing.expect_value(t, shown(&gui, " "), 1) // the blank line keeps its height

	long := "wwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwww"
	para_frame(&gui, th, long, 60)
	para_frame(&gui, th, long, 60)
	testing.expect_value(t, shown(&gui, long), 0)
	lines := 0
	for item in gui.items do if item.value != "" do lines += 1
	testing.expect(t, lines > 1, "a word wider than the box breaks inside")
}

// A space that ends a line that fits is a break, so the line keeps its last word. Before the fix the
// line broke at the space before "bbb", because the space that would end "aaa bbb" overflowed first.
@(test)
paragraph_keeps_the_last_word_that_fits :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	fits, _ := bft.measure(&gui.font, "aaa bbb", th.font.body)
	width := fits + 0.5 // "aaa bbb" fits, "aaa bbb ccc" does not
	para_frame(&gui, th, "aaa bbb ccc", width)
	para_frame(&gui, th, "aaa bbb ccc", width)
	testing.expect(t, shown(&gui, "aaa bbb") == 1 && shown(&gui, "ccc") == 1, "the line keeps \"bbb\"")
	testing.expect_value(t, shown(&gui, "aaa"), 0)
}

// The box takes the width of a bounded parent, whatever its lines measure, so the wrap width does not
// shrink from one rebuild to the next.
@(test)
paragraph_in_a_stretched_column_wraps_without_a_width :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	text := "alpha beta gamma delta epsilon zeta eta theta iota kappa"
	build :: proc(gui: ^bf.UI, th: core.Theme, text: string) -> bf.Element {
		column := bf.div(test_page(gui), {width = 120, align = .Stretch})
		box := paragraph(column, th, 1, text)
		bf.finish(gui)
		return box
	}
	build(&gui, th, text) // measures the box
	lines := 0
	for frame in 0 ..< 6 {
		box := build(&gui, th, text)
		testing.expect_value(t, bf.bounds(box).w, f32(120))
		n := 0
		for item in gui.items do if item.value != "" do n += 1
		if frame == 0 do lines = n
		testing.expect_value(t, n, lines)
	}
	testing.expect(t, lines > 2, "the text runs over several lines")
	for item, i in gui.items {
		if item.value != "" do testing.expectf(t, bf.bounds({&gui, i}).w <= 120, "line %q is wider than the box", item.value)
	}
}

@(test)
paragraph_in_a_stretched_root_wraps_on_the_first_frame :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	root := bf.begin(&gui, 120, 500, {align = .Stretch})
	paragraph(root, th, 1, "alpha beta gamma delta epsilon zeta eta theta")
	bf.finish(&gui)
	for item, i in gui.items {
		if item.value != "" do testing.expectf(t, bf.bounds({&gui, i}).w <= 120, "line %q is wider than the root", item.value)
	}
	lines := 0
	for item in gui.items do if item.value != "" do lines += 1
	testing.expect(t, lines > 1, "bounded root width wraps the first frame")
}

@(test)
paragraph_clamped_limits_lines_with_a_utf8_ellipsis :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	root := bf.begin(&gui, 120, 200, {align = .Stretch})
	paragraph_clamped(root, th, 1, "alpha beta gamma delta epsilon zeta", 2, {width = 70})
	bf.finish(&gui)
	lines := 0
	marked := false
	for item in gui.items {
		if item.value == "" do continue
		lines += 1
		if len(item.value) >= 3 && item.value[len(item.value)-3:] == "…" do marked = true
	}
	testing.expect_value(t, lines, 2)
	testing.expect(t, marked, "the final visible line ends in a UTF-8 ellipsis")
}

@(test)
paragraph_clamped_keeps_complete_text_when_it_fits :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	root := bf.begin(&gui, 400, 200, {align = .Stretch})
	paragraph_clamped(root, th, 1, "short text", 2, {width = 300})
	bf.finish(&gui)
	testing.expect_value(t, shown(&gui, "short text"), 1)
	testing.expect_value(t, shown(&gui, "…"), 0)
}

// Ten narrow letters wrap in a mono face that is six letters wide, and not in the proportional face.
@(test)
paragraph_measures_and_draws_mono_lines :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	six, _ := bft.measure(&gui.font, "iiiiii", th.font.body, false, true)
	text := "iiiiiiiiii"
	build :: proc(gui: ^bf.UI, th: core.Theme, text: string, width: f32) {
		paragraph(test_page(gui), th, 1, text, {width = width, mono = true})
		bf.finish(gui)
	}
	build(&gui, th, text, six + 0.5)
	build(&gui, th, text, six + 0.5)
	testing.expect_value(t, shown(&gui, "iiiiii"), 1)
	testing.expect_value(t, shown(&gui, "iiii"), 1)
	for item in gui.items do if item.value != "" do testing.expect(t, item.style.mono, "each line is mono")
}
