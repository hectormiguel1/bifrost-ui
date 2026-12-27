package ui

import bf "bifrost:."
import bft "bifrost:text"
import "core:strings"
import "core:unicode/utf8"

// The box's width from its last paint, kept between frames under the paragraph's id.
@(private) Para :: struct {
	width: f32,
}

// Text in lines that fit the width the parent gives the box. Newlines stay, a word that does not fit
// moves to the next line, and a word wider than a line breaks inside. The width is known after the
// first paint, so a new paragraph shows one frame unwrapped. Wrapping needs a bounded width: an explicit
// width, or a .Stretch box in a parent that has one. An auto-sized box (.Start, or a row parent) takes
// the full unwrapped width, so nothing wraps. Give each paragraph its own id.
paragraph :: proc(parent: bf.Element, th: Theme, id: u64, text: string, style := bf.Style{}) -> bf.Element {
	ui := parent.ui
	state, _ := bf.keep(ui, id, Para)
	s := style_merge({align = .Stretch, fg = th.colors.text, font_size = th.font.body}, style)
	hook(ui, &s, state, paint = para_measure)
	box := bf.div(parent, s)

	width := state.width - s.padding.left - s.padding.right
	line := bf.Style{clip = true, bold = s.bold, mono = s.mono, font_size = s.font_size, text_align = s.text_align}
	m := para_metrics(&ui.font, &line)
	rest := text
	for {
		i := strings.index_byte(rest, '\n')
		src := rest if i < 0 else rest[:i]
		para_lines(box, &m, strings.trim_suffix(src, "\r"), width)
		if i < 0 do break
		rest = rest[i + 1:]
	}
	return box
}

@(private) para_measure :: proc(c: bf.Canvas, user: rawptr) {
	p := cast(^Para)user
	if p.width != c.bounds.w {
		p.width = c.bounds.w
		bf.notify(c.ui)
	}
}

// What a paragraph measures its glyphs with, read once per paragraph. The advances are the ones
// bft.measure uses, so a width here is the width of that text. ratio is the size over the bake size.
@(private) Metrics :: struct {
	font:  ^bft.Font,
	adv:   ^[256]f32,
	ratio: f32,
	line:  ^bf.Style,
}

// shortcut: BAKE_SIZE is private to bifrost/text, so it is copied here as 32. Paragraph's test compares
// the widths with bft.measure, so a change to the bake shows as a failure.
@(private) para_metrics :: proc(font: ^bft.Font, line: ^bf.Style) -> Metrics {
	face := 2 if line.mono && font.has_mono else int(line.bold && font.has_bold)
	ratio: f32
	if font.ready && line.font_size > 0 do ratio = line.font_size / 32
	return {font, &font.advances[face], ratio, line}
}

// One label per wrapped line of src, which has no newline. A width of zero or less keeps src whole.
@(private) para_lines :: proc(box: bf.Element, m: ^Metrics, src: string, width: f32) {
	rest := src
	for {
		end, next := len(rest), len(rest)
		if width > 0 do end, next = para_break(m, rest, width)
		bf.label(box, rest[:end] if end > 0 else " ", m.line^) // bf.label measures "" as no height
		if next >= len(rest) do break
		rest = rest[next:]
	}
}

// The end of the line that starts at src[0], and where the next one starts. A line breaks at its
// last space run that fits, or inside the word when no run does. A space counts as a break before
// it is measured, so a line that fills the width exactly does not give up its last word.
@(private) para_break :: proc(m: ^Metrics, src: string, width: f32) -> (end, next: int) {
	used, space := f32(0), 0
	for i := 0; i < len(src); {
		if src[i] == ' ' && (i == 0 || src[i - 1] != ' ') do space = i
		n, w := 1, f32(0)
		if c := src[i]; c >= 32 && c <= 126 {
			// Printable ASCII: one advance, as bft.measure resolves it, with '?' for a glyph the font lacks.
			w = m.adv[c] if m.adv[c] != 0 else m.adv['?']
			w *= m.ratio
		} else {
			_, n = utf8.decode_rune_in_string(src[i:])
			w, _ = bft.measure(m.font, src[i:i + n], m.line.font_size, m.line.bold, m.line.mono)
		}
		if used + w > width && i > 0 {
			if space > 0 do return space, skip_spaces(src, space)
			return i, i
		}
		used += w
		i += n
	}
	return len(src), len(src)
}

@(private) skip_spaces :: proc(src: string, from: int) -> int {
	k := from
	for k < len(src) && src[k] == ' ' do k += 1
	return k
}
