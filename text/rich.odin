package ui_text

import bf "bifrost:."
import bft "bifrost:text"
import "base:runtime"
import "core:fmt"
import "core:strings"
import "../core"

// Span of inline text with optional styling.
Span :: struct {
	content: string,
	bold:    bool,
	mono:    bool,
	color:   bf.Color,
}

// A single wrapped line of spans.
Line :: struct {
	spans: []Span,
	width: f32,
}

// A diff change: context, addition, or removal.
Diff_Kind :: enum {Context, Add, Remove}

// One logical line in diff_view.
Diff_Line :: struct {
	kind:    Diff_Kind,
	content: string,
	number:  int, // 0 hides the line number
}

// Options for diff_view.
Diff :: struct {
	height: f32, // 0 fills the parent
	style:  bf.Style,
}

@(private) Rich_State :: struct {
	width: f32,
}

@(private) rich_measure :: proc(c: bf.Canvas, user: rawptr) {
	p := cast(^Rich_State)user
	if p.width != c.bounds.w {
		p.width = c.bounds.w
		bf.notify(c.ui)
	}
}

@(private) Rich_Piece :: struct {
	src_idx: int,
	start:   int,
	end:     int,
	bold:    bool,
	mono:    bool,
	color:   bf.Color,
	width:   f32,
}

@(private) Rich_Pending :: struct {
	piece: Rich_Piece,
	src:   string,
}

// Styled inline text with automatic word wrapping that preserves spaces around spans.
// Uses the element's width when known, or measures on paint and requests another frame.
rich_text :: proc(parent: bf.Element, th: core.Theme, id: u64, spans: []Span, style := bf.Style{}) -> bf.Element {
	ui := parent.ui
	state, _ := bf.keep(ui, id, Rich_State)
	s := core.style_merge({align = .Stretch, fg = th.colors.text, font_size = th.font.body}, style)
	core.hook(ui, &s, state, paint = rich_measure)
	box := core.widget_box(parent, id, s)

	width := s.width if s.width > 0 else state.width
	if width <= 0 {
		width = para_first_width(parent, s)
		state.width = width
	}
	inner_w := max(0, width - s.padding.left - s.padding.right)

	alloc := bf.frame_allocator(ui)
	lines := wrap_rich_spans(&ui.font, spans, s.font_size, inner_w, alloc, s.bold, s.mono)
	for line in lines {
		row := bf.div(box, {direction = .Row, align = .Center, clip = true})
		if len(line.spans) == 0 {
			bf.label(row, " ", {font_size = s.font_size, bold = s.bold, mono = s.mono})
			continue
		}
		for sp in line.spans {
			bf.label(row, sp.content, {
				font_size = s.font_size,
				bold      = sp.bold || s.bold,
				mono      = sp.mono || s.mono,
				fg        = sp.color if sp.color != {} else s.fg,
			})
		}
	}
	return box
}

// Renders an explicit small Markdown subset:
// - ATX headings (#, ##, ###)
// - unordered bullets (- or *)
// - inline code (`code`)
// - bold (**text**)
// Blank lines add vertical spacing; all other text renders as plain wrapped lines.
markdown_view :: proc(parent: bf.Element, th: core.Theme, id: u64, source: string, style := bf.Style{}) -> bf.Element {
	ui := parent.ui
	state, _ := bf.keep(ui, id, Rich_State)
	s := core.style_merge({
		direction = .Column, align = .Stretch, gap = th.space.xs,
		fg = th.colors.text, font_size = th.font.body,
	}, style)
	core.hook(ui, &s, state, paint = rich_measure)
	box := core.widget_box(parent, id, s)

	width := s.width if s.width > 0 else state.width
	if width <= 0 {
		width = para_first_width(parent, s)
		state.width = width
	}
	inner_w := max(0, width - s.padding.left - s.padding.right)
	alloc := bf.frame_allocator(ui)
	bullet_w, _ := bft.measure(&ui.font, "•", s.font_size)

	rest := source
	line_idx := 0
	for {
		nl := strings.index_byte(rest, '\n')
		raw := rest if nl < 0 else rest[:nl]
		line := strings.trim_suffix(raw, "\r")
		line_id := bf.sub(id, "md.line", u64(line_idx))

		if strings.trim_space(line) == "" {
			if source != "" do bf.div(box, {height = th.space.sm})
		} else if strings.has_prefix(line, "# ") {
			spans := parse_markdown_inline(line[2:], th, alloc)
			rich_text(box, th, line_id, spans, {font_size = th.font.heading, bold = true, fg = s.fg, width = inner_w})
		} else if strings.has_prefix(line, "## ") {
			spans := parse_markdown_inline(line[3:], th, alloc)
			rich_text(box, th, line_id, spans, {font_size = th.font.title, bold = true, fg = s.fg, width = inner_w})
		} else if strings.has_prefix(line, "### ") {
			spans := parse_markdown_inline(line[4:], th, alloc)
			rich_text(box, th, line_id, spans, {font_size = th.font.body, bold = true, fg = s.fg, width = inner_w})
		} else if strings.has_prefix(line, "- ") || strings.has_prefix(line, "* ") {
			row := bf.div(box, {direction = .Row, align = .Start, gap = th.space.sm})
			bf.label(row, "•", {width = bullet_w, fg = th.colors.muted, font_size = s.font_size})
			spans := parse_markdown_inline(line[2:], th, alloc)
			text_w := max(0, inner_w - bullet_w - th.space.sm) if inner_w > 0 else 0
			rich_text(row, th, line_id, spans, {grow = 1, shrink = 1, font_size = s.font_size, fg = s.fg, width = text_w})
		} else {
			spans := parse_markdown_inline(line, th, alloc)
			rich_text(box, th, line_id, spans, {font_size = s.font_size, fg = s.fg, width = inner_w})
		}

		if nl < 0 do break
		rest = rest[nl + 1:]
		line_idx += 1
	}
	return box
}

// Virtualized diff viewer composed from view_list and cached_row.
// Only visible rows (plus overscan) are built.
diff_view :: proc(parent: bf.Element, th: core.Theme, id: u64, lines: []Diff_Line, o := Diff{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	v, _ := bf.keep(ui, id, core.View)
	x := bf.frame_new(ui, Diff_Ctx)
	x^ = {
		id = id, theme_key = core.row_theme_key(th), lines = lines, th = th,
		alloc = bf.frame_allocator(ui),
	}
	rh := core.row_height(th) - 6
	s := core.style_merge({bg = c.inset, fg = c.text, font_size = th.font.body}, o.style)
	max_num := len(lines)
	vh := o.height if o.height > 0 else (s.height if s.height > 0 else v.h)
	if len(lines) > 0 && rh > 0 {
		first := clamp(int(max(v.scroll.y, 0) / rh) - bf.LIST_OVERSCAN, 0, len(lines))
		extra := int(max(vh, 0) / rh) + 2 * bf.LIST_OVERSCAN + 2
		last := min(len(lines), first + extra)
		for i in first ..< last {
			if lines[i].number > max_num do max_num = lines[i].number
		}
	}
	digits := 1
	for n := max_num; n >= 10; n /= 10 do digits += 1
	cw, _ := bft.measure(&ui.font, "0", s.font_size, mono = true)
	x.gutter = f32(digits + 1) * cw
	x.marker_w = 2 * cw
	return core.view_list(parent, id, v, len(lines), rh, o.height, diff_row, x, s)
}

@(private) Diff_Ctx :: struct {
	id, theme_key: u64,
	lines:         []Diff_Line,
	th:            core.Theme,
	gutter:        f32,
	marker_w:      f32,
	alloc:         runtime.Allocator,
}

@(private) diff_kind :: proc(kind: Diff_Kind) -> Diff_Kind {
	return kind if int(kind) >= 0 && int(kind) < len(Diff_Kind) else .Context
}

@(private) diff_line_color :: proc(th: core.Theme, kind: Diff_Kind) -> bf.Color {
	switch diff_kind(kind) {
	case .Add:
		return th.colors.success
	case .Remove:
		return th.colors.danger
	case .Context:
		return th.colors.text
	}
	return th.colors.text
}

@(private) diff_line_bg :: proc(th: core.Theme, kind: Diff_Kind) -> bf.Color {
	switch diff_kind(kind) {
	case .Add:
		return core.fade(th.colors.success, 0.14)
	case .Remove:
		return core.fade(th.colors.danger, 0.14)
	case .Context:
		return {}
	}
	return {}
}

@(private) diff_prefix :: proc(kind: Diff_Kind) -> string {
	switch diff_kind(kind) {
	case .Add:
		return "+"
	case .Remove:
		return "-"
	case .Context:
		return " "
	}
	return " "
}

@(private) diff_row :: proc(row: bf.Element, index: int, user: rawptr) {
	x := cast(^Diff_Ctx)user
	entry := x.lines[index]
	kind := diff_kind(entry.kind)
	line := bf.div(row, {
		direction = .Row, align = .Stretch, grow = 1,
		bg = diff_line_bg(x.th, kind),
	})
	key := bf.hash_values(int(kind), entry.number, x.gutter, entry.content, x.theme_key)
	core.cached_row(line, x.id, index, key, diff_cells, x)
}

@(private) diff_cells :: proc(line: bf.Element, index: int, user: rawptr) {
	x := cast(^Diff_Ctx)user
	entry := x.lines[index]
	kind := diff_kind(entry.kind)
	num_text := fmt.aprintf("%d", entry.number, allocator = x.alloc) if entry.number > 0 else " "
	bf.label(line, num_text, {
		width = x.gutter, padding = {right = x.th.space.sm},
		text_align = .End, mono = true, fg = x.th.colors.muted,
	})
	ink := diff_line_color(x.th, kind)
	bf.label(line, diff_prefix(kind), {
		width = x.marker_w, text_align = .Center, mono = true, bold = kind != .Context, fg = ink,
	})
	bf.label(line, code_expand_tabs(x.alloc, entry.content), {
		grow = 1, shrink = 1, clip = true, mono = true, fg = ink,
	})
}

// Parses inline code (`...`) and bold (**...**) while preserving all surrounding spaces.
// Unclosed or empty delimiters are left as literal text. No strings are copied.
@(private) parse_markdown_inline :: proc(line: string, th: core.Theme, alloc: runtime.Allocator) -> []Span {
	if line == "" do return nil
	spans := make([dynamic]Span, alloc)
	plain_start := 0
	i := 0
	for i < len(line) {
		if line[i] == '`' {
			close_rel := strings.index_byte(line[i + 1:], '`')
			if close_rel > 0 {
				if i > plain_start {
					append(&spans, Span{content = line[plain_start:i]})
				}
				close_idx := i + 1 + close_rel
				append(&spans, Span{content = line[i + 1:close_idx], mono = true, color = th.colors.accent})
				i = close_idx + 1
				plain_start = i
				continue
			}
		} else if i + 1 < len(line) && line[i] == '*' && line[i + 1] == '*' {
			close_rel := strings.index(line[i + 2:], "**")
			if close_rel > 0 {
				if i > plain_start {
					append(&spans, Span{content = line[plain_start:i]})
				}
				close_idx := i + 2 + close_rel
				append(&spans, Span{content = line[i + 2:close_idx], bold = true})
				i = close_idx + 2
				plain_start = i
				continue
			}
		}
		i += 1
	}
	if plain_start < len(line) {
		append(&spans, Span{content = line[plain_start:]})
	}
	return spans[:]
}

@(private) span_measure :: proc(font: ^bft.Font, text: string, size: f32, bold, mono: bool) -> f32 {
	if font == nil || text == "" do return 0
	w, _ := bft.measure(font, text, size, bold = bold, mono = mono)
	return w
}

@(private) rich_append_piece :: proc(dst: ^[dynamic]Span, last: ^Rich_Piece, has_last: ^bool, src: string, p: Rich_Piece) {
	if has_last^ && last.src_idx == p.src_idx && last.end == p.start &&
		last.bold == p.bold && last.mono == p.mono && last.color == p.color {
		last.end = p.end
		last.width += p.width
		(&dst[len(dst) - 1]).content = src[last.start:last.end]
		return
	}
	append(dst, Span{content = src[p.start:p.end], bold = p.bold, mono = p.mono, color = p.color})
	last^ = p
	has_last^ = true
}

@(private) rich_flush_pending :: proc(cur: ^[dynamic]Span, last: ^Rich_Piece, has_last: ^bool, pending: ^[dynamic]Rich_Pending, line_w: ^f32) {
	for pp in pending^ {
		rich_append_piece(cur, last, has_last, pp.src, pp.piece)
		line_w^ += pp.piece.width
	}
	clear(pending)
}

@(private) rich_finish_line :: proc(lines: ^[dynamic]Line, cur: ^[dynamic]Span, line_w: ^f32, has_last: ^bool, alloc: runtime.Allocator) {
	if len(cur^) == 0 {
		append(lines, Line{nil, 0})
	} else {
		append(lines, Line{cur[:], line_w^})
		cur^ = make([dynamic]Span, alloc)
	}
	line_w^ = 0
	has_last^ = false
}

// Wraps spans into visual lines using alloc (intended for bf.frame_allocator).
// Preserves spaces around spans and coalesces adjacent slices from the same source span.
@(private) wrap_rich_spans :: proc(
	font: ^bft.Font, spans: []Span, size, max_width: f32,
	alloc: runtime.Allocator, base_bold := false, base_mono := false,
) -> []Line {
	if len(spans) == 0 do return nil
	lines := make([dynamic]Line, alloc)
	cur := make([dynamic]Span, alloc)
	pending := make([dynamic]Rich_Pending, alloc)
	defer delete(pending)

	last: Rich_Piece
	has_last := false
	line_w, pending_w: f32
	wrapped_start := false

	for sp, src_idx in spans {
		if sp.content == "" do continue
		eff_bold := sp.bold || base_bold
		eff_mono := sp.mono || base_mono
		seg_start := 0
		for seg_start <= len(sp.content) {
			nl := strings.index_byte(sp.content[seg_start:], '\n')
			has_nl := nl >= 0
			seg_end := seg_start + nl if has_nl else len(sp.content)
			if seg_end > seg_start && sp.content[seg_end - 1] == '\r' do seg_end -= 1
			seg := sp.content[seg_start:seg_end]

			for i := 0; i < len(seg); {
				is_ws := seg[i] == ' ' || seg[i] == '\t'
				tok_start := i
				for i < len(seg) && (seg[i] == ' ' || seg[i] == '\t') == is_ws do i += 1
				tok_end := i
				tok := seg[tok_start:tok_end]

				if is_ws {
					if wrapped_start do continue
					tw := span_measure(font, tok, size, eff_bold, eff_mono)
					append(&pending, Rich_Pending{
						piece = {src_idx, seg_start + tok_start, seg_start + tok_end, sp.bold, sp.mono, sp.color, tw},
						src   = sp.content,
					})
					pending_w += tw
					continue
				}

				ww := span_measure(font, tok, size, eff_bold, eff_mono)
				if max_width > 0 && (len(cur) > 0 || pending_w > 0) && line_w + pending_w + ww > max_width {
					if len(cur) > 0 do rich_finish_line(&lines, &cur, &line_w, &has_last, alloc)
					clear(&pending)
					pending_w = 0
					wrapped_start = true
				}

				if max_width > 0 && ww > max_width && font != nil {
					clear(&pending)
					pending_w = 0
					ls := bf.Style{font_size = size, bold = eff_bold, mono = eff_mono}
					mt := para_metrics(font, &ls)
					pos := 0
					for pos < len(tok) {
						chunk_start := pos
						chunk_w: f32
						for pos < len(tok) {
							gw, n := para_glyph_width(&mt, tok, pos)
							if pos > chunk_start && chunk_w + gw > max_width do break
							chunk_w += gw
							pos += n
						}
						rich_append_piece(&cur, &last, &has_last, sp.content, {
							src_idx, seg_start + tok_start + chunk_start, seg_start + tok_start + pos,
							sp.bold, sp.mono, sp.color, chunk_w,
						})
						line_w += chunk_w
						if pos < len(tok) do rich_finish_line(&lines, &cur, &line_w, &has_last, alloc)
					}
					wrapped_start = false
					continue
				}

				rich_flush_pending(&cur, &last, &has_last, &pending, &line_w)
				pending_w = 0
				rich_append_piece(&cur, &last, &has_last, sp.content, {
					src_idx, seg_start + tok_start, seg_start + tok_end,
					sp.bold, sp.mono, sp.color, ww,
				})
				line_w += ww
				wrapped_start = false
			}

			if !has_nl do break
			if !(max_width > 0 && len(cur) > 0 && line_w + pending_w > max_width) {
				rich_flush_pending(&cur, &last, &has_last, &pending, &line_w)
			} else {
				clear(&pending)
			}
			pending_w = 0
			rich_finish_line(&lines, &cur, &line_w, &has_last, alloc)
			wrapped_start = false
			seg_start += nl + 1
		}
	}

	if len(pending) > 0 {
		if !(max_width > 0 && len(cur) > 0 && line_w + pending_w > max_width) {
			rich_flush_pending(&cur, &last, &has_last, &pending, &line_w)
		} else {
			clear(&pending)
		}
	}
	if len(cur) > 0 {
		append(&lines, Line{cur[:], line_w})
	} else {
		delete(cur)
	}
	return lines[:]
}
