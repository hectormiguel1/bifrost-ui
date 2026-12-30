package ui_text

import bf "bifrost:."
import bft "bifrost:text"
import "base:runtime"
import "core:strings"
import "core:unicode/utf8"
import "../core"

// The measured width and a stable address for the wrapped lines.
@(private) Para :: struct {
	width: f32,
	lines: Para_Lines,
}

// Every input the wrapped labels depend on. The wrap width is the box's width less its padding.
@(private) Para_Lines :: struct {
	using widget: bf.Widget(Para_Lines),
	text:       string,
	scratch:    runtime.Allocator,
	max_lines:  int,
	wrap:       f32,
	font_size:  f32,
	bold, mono: bool,
	text_align: bf.Text_Align,
}

// Use a fixed width or stretch the paragraph in a bounded column. When the
// width depends on layout, the first paint requests a frame with the measured width.
paragraph :: proc(parent: bf.Element, th: core.Theme, id: u64, text: string, style := bf.Style{}) -> bf.Element {
	return paragraph_render(parent, th, id, text, 0, style)
}

// Like paragraph, but keeps at most max_lines rendered lines. A final UTF-8 ellipsis marks clipped text.
// A non-positive max_lines leaves the paragraph unclamped.
paragraph_clamped :: proc(parent: bf.Element, th: core.Theme, id: u64, text: string, max_lines: int, style := bf.Style{}) -> bf.Element {
	return paragraph_render(parent, th, id, text, max_lines, style)
}

@(private) paragraph_render :: proc(parent: bf.Element, th: core.Theme, id: u64, text: string, max_lines: int, style: bf.Style) -> bf.Element {
	ui := parent.ui
	state, created := bf.keep(ui, id, Para)
	if created do state.lines.widget = bf.widget(para_lines_key)
	s := core.style_merge({align = .Stretch, fg = th.colors.text, font_size = th.font.body}, style)
	core.hook(ui, &s, state, paint = para_measure)
	box := core.widget_box(parent, id, s)

	width := state.width
	if width <= 0 {
		width = para_first_width(parent, s)
		state.width = width
	}
	width -= s.padding.left + s.padding.right
	// The component reads the text only while it builds, so the kept model never holds a stale string.
	lines := &state.lines
	lines.text, lines.scratch = text, bf.frame_allocator(ui)
	lines.max_lines, lines.wrap, lines.font_size = max_lines, width, s.font_size
	lines.bold, lines.mono, lines.text_align = s.bold, s.mono, s.text_align
	bf.mount(box, lines, para_lines)
	lines.text, lines.scratch = "", {}
	return box
}

// Bifröst copies label text into the snapshot, including any ellipsis built in scratch.
@(private) para_lines :: proc(box: bf.Element, m: ^Para_Lines) {
	ui := box.ui
	line := bf.Style{clip = true, bold = m.bold, mono = m.mono, font_size = m.font_size, text_align = m.text_align}
	mt := para_metrics(&ui.font, &line)
	rendered := 0
	rest := m.text
	for {
		i := strings.index_byte(rest, '\n')
		src := strings.trim_suffix(rest if i < 0 else rest[:i], "\r")
		for {
			end, next := len(src), len(src)
			if m.wrap > 0 do end, next = para_break(&mt, src, m.wrap)
			value := src[:end]
			rendered += 1
			if rendered == m.max_lines && (next < len(src) || i >= 0) {
				value = para_ellipsis(m.scratch, &mt, value, m.wrap)
			}
			bf.label(box, value if value != "" else " ", line)
			if rendered == m.max_lines do return
			if next >= len(src) do break
			src = src[next:]
		}
		if i < 0 do break
		rest = rest[i + 1:]
	}
}

@(private) para_lines_key :: proc(m: ^Para_Lines) -> u64 {
	return bf.hash_values(m.text, m.max_lines, m.wrap, m.font_size, m.bold, m.mono, m.text_align)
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

@(private) para_ellipsis :: proc(scratch: runtime.Allocator, m: ^Metrics, src: string, width: f32) -> string {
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
	line, err := strings.concatenate({src[:end], ellipsis}, scratch)
	return line if err == nil else ellipsis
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
