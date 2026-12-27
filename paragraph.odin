package ui

import bf "bifrost:."
import bft "bifrost:text"
import "core:strings"
import "core:unicode/utf8"

// The box's width from its last paint, kept between frames under the paragraph's id.
@(private) Para :: struct {
	width: f32,
}

// Use a fixed width or stretch the paragraph in a bounded column. When the
// width depends on layout, the first paint requests a frame with the measured width.
paragraph :: proc(parent: bf.Element, th: Theme, id: u64, text: string, style := bf.Style{}) -> bf.Element {
	return paragraph_render(parent, th, id, text, 0, style)
}

// Like paragraph, but keeps at most max_lines rendered lines. A final UTF-8 ellipsis marks clipped text.
// A non-positive max_lines leaves the paragraph unclamped.
paragraph_clamped :: proc(parent: bf.Element, th: Theme, id: u64, text: string, max_lines: int, style := bf.Style{}) -> bf.Element {
	return paragraph_render(parent, th, id, text, max_lines, style)
}

@(private) paragraph_render :: proc(parent: bf.Element, th: Theme, id: u64, text: string, max_lines: int, style: bf.Style) -> bf.Element {
	ui := parent.ui
	state, _ := bf.keep(ui, id, Para)
	s := style_merge({align = .Stretch, fg = th.colors.text, font_size = th.font.body}, style)
	hook(ui, &s, state, paint = para_measure)
	box := widget_box(parent, id, s)

	width := state.width
	if width <= 0 {
		width = para_first_width(parent, s)
		state.width = width
	}
	width -= s.padding.left + s.padding.right
	line := bf.Style{clip = true, bold = s.bold, mono = s.mono, font_size = s.font_size, text_align = s.text_align}
	m := para_metrics(&ui.font, &line)
	rendered := 0
	rest := text
	for {
		i := strings.index_byte(rest, '\n')
		src := strings.trim_suffix(rest if i < 0 else rest[:i], "\r")
		for {
			end, next := len(src), len(src)
			if width > 0 do end, next = para_break(&m, src, width)
			value := src[:end]
			rendered += 1
			if rendered == max_lines && (next < len(src) || i >= 0) {
				value = para_ellipsis(ui, &m, value, width)
			}
			bf.label(box, value if value != "" else " ", line)
			if rendered == max_lines do return box
			if next >= len(src) do break
			src = src[next:]
		}
		if i < 0 do break
		rest = rest[i + 1:]
	}
	return box
}

// Known widths can be used on the first frame. A stretched child in a column inherits a
// bounded parent's inner width; row children have no such cross-axis bound.
@(private) para_first_width :: proc(parent: bf.Element, s: bf.Style) -> f32 {
	if s.width > 0 do return s.width
	if parent.index < 0 do return parent.ui.viewport.w
	p := parent.ui.nodes[parent.index].style
	if p.direction != .Column || p.align != .Stretch do return 0
	w := p.width
	if w <= 0 && parent.index == 0 do w = parent.ui.viewport.w
	if w <= 0 do return 0
	if p.max_width > 0 do w = min(w, p.max_width)
	return w - p.padding.left - p.padding.right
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

@(private) para_ellipsis :: proc(ui: ^bf.UI, m: ^Metrics, src: string, width: f32) -> string {
	ellipsis := "…"
	end := len(src)
	if width > 0 {
		ew, _ := bft.measure(m.font, ellipsis, m.line.font_size, m.line.bold, m.line.mono)
		if ew > width do return " "
		end = 0
		used := f32(0)
		for i := 0; i < len(src); {
			w, n := para_glyph_width(m, src, i)
			if used + w + ew > width do break
			used += w
			i += n
			end = i
		}
	}
	b := strings.builder_make(bf.frame_allocator(ui))
	strings.write_string(&b, src[:end])
	strings.write_string(&b, ellipsis)
	return strings.to_string(b)
}

@(private) para_glyph_width :: proc(m: ^Metrics, src: string, i: int) -> (width: f32, size: int) {
	if c := src[i]; c >= 32 && c <= 126 {
		width = m.adv[c] if m.adv[c] != 0 else m.adv['?']
		return width * m.ratio, 1
	}
	_, size = utf8.decode_rune_in_string(src[i:])
	width, _ = bft.measure(m.font, src[i:i + size], m.line.font_size, m.line.bold, m.line.mono)
	return
}

// The end of the line that starts at src[0], and where the next one starts. A line breaks at its
// last space run that fits, or inside the word when no run does. A space counts as a break before
// it is measured, so a line that fills the width exactly does not give up its last word.
@(private) para_break :: proc(m: ^Metrics, src: string, width: f32) -> (end, next: int) {
	used, space := f32(0), 0
	for i := 0; i < len(src); {
		if src[i] == ' ' && (i == 0 || src[i - 1] != ' ') do space = i
		w, n := para_glyph_width(m, src, i)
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
