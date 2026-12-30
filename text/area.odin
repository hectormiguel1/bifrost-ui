package ui_text

import bf "bifrost:."
import "bifrost:edit"
import bft "bifrost:text"
import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import "../core"
import "../overlays"

// Positions are logical row and UTF-8 byte offset. A resize never changes a selection.
@(private) Position :: struct {row, col: int}
@(private) Area :: struct {
	anchor, caret: Position,
	measured:      core.Measured,
	restore:       u64, // focused row before a structural edit
	reveal:        bool,
	dragging:      bool, // primary press started in this area and has not been replaced
}
@(private) Area_View :: struct {
	ui:        ^bf.UI,
	id:        u64,
	lines:     ^[dynamic]edit.Edit,
	state:     ^Area,
	runs:      [dynamic]Text_Run,
	line:      bf.Style,
	selection: bf.Color,
	history:   ^Editor_History,
	highlight: proc(user: rawptr, row: int, text: string) -> []Editor_Span,
	highlight_user: rawptr,
	gutter: bool,
	read_only, changed, disabled: bool,
}
@(private) Text_Run :: struct {
	view: ^Area_View,
	el: bf.Element,
	row, start, end: int,
}

// Caller owns the logical lines and destroys each with edit.destroy. Soft wraps
// split only the painted rows. Clipboard line endings are normalized to LF.
text_area :: proc(parent: bf.Element, th: core.Theme, id: u64, lines: ^[dynamic]edit.Edit, style := bf.Style{}) -> bf.Element {
	if len(lines) == 0 do append(lines, edit.Edit{})
	s := core.style_merge({
		padding = bf.all(th.space.sm), bg = th.colors.inset, border = th.colors.outline,
		border_width = 1, radius = th.radii.medium, font_size = th.font.body,
	}, style)
	return text_block(parent, th, id, lines, s, false)
}

// Emits one Text_Run per wrapped visual line so hit testing, caret, selection,
// reveal, and Up/Down operate on whole lines. Highlighted visual lines wrap
// adjacent non-shrinking piece labels in a zero-gap row container that owns the
// paint hook; plain and empty visual lines stay a single label.
@(private)
editor_text_block :: proc(
	parent: bf.Element, th: core.Theme, id: u64, lines: ^[dynamic]edit.Edit, style: bf.Style,
	history: ^Editor_History, highlight: proc(user: rawptr, row: int, text: string) -> []Editor_Span,
	highlight_user: rawptr, gutter, reset: bool,
) -> bf.Element {
	return text_block(parent, th, id, lines, style, false, history, highlight, highlight_user, gutter, reset)
}

// Read-only wrapped text with pointer selection, Shift+arrows and Ctrl/Cmd+C.
selectable_paragraph :: proc(parent: bf.Element, th: core.Theme, id: u64, value: string, style := bf.Style{}) -> bf.Element {
	text := area_newlines(value, parent.ui)
	if !utf8.valid_string(text) || strings.index_byte(text, 0) >= 0 {
		buf := strings.builder_make(bf.frame_allocator(parent.ui))
		for r in text do strings.write_rune(&buf, '�' if r == 0 else r)
		text = strings.to_string(buf)
	}
	lines := bf.frame_new(parent.ui, [dynamic]edit.Edit)
	lines.allocator = bf.frame_allocator(parent.ui)
	for {
		i := strings.index_byte(text, '\n')
		src := text if i < 0 else text[:i]
		e, err := edit.init(src, lines.allocator)
		if err != nil do break
		append(lines, e)
		if i < 0 do break
		text = text[i + 1:]
	}
	s := core.style_merge({align = .Stretch, fg = th.colors.text, font_size = th.font.body}, style)
	return text_block(parent, th, id, lines, s, true)
}

// reset drops selection, scroll and drag state. Only the caller knows when its document was replaced.
@(private) text_block :: proc(parent: bf.Element, th: core.Theme, id: u64, lines: ^[dynamic]edit.Edit, style: bf.Style, read_only: bool, history: ^Editor_History = nil, highlight: proc(user: rawptr, row: int, text: string) -> []Editor_Span = nil, highlight_user: rawptr = nil, gutter: bool = false, reset: bool = false) -> bf.Element {
	ui := parent.ui
	st, created := bf.keep(ui, id, Area)
	x := bf.frame_new(ui, Area_View)
	x.ui, x.id, x.lines, x.state, x.read_only = ui, id, lines, st, read_only
	x.history, x.highlight, x.highlight_user, x.gutter = history, highlight, highlight_user, gutter
	x.runs.allocator = bf.frame_allocator(ui)
	disabled := style.disabled || (parent.index >= 0 && ui.items[parent.index].style.disabled)
	x.disabled = disabled
	s := style
	if disabled {
		s.disabled = true
		s.border.a *= 0.5
		s.focusable, s.aux_buttons = false, false
		s.on_click, s.on_event = nil, nil
		s.hover, s.pressed = {}, {}
	}
	core.hook(ui, &s, x, paint = area_layout)
	box: bf.Element
	if read_only {
		s.id = id
		box = bf.div(parent, s)
	} else {
		body := bf.sub(id, core.Part.Body)
		if reset && ui.state.pressed == body do ui.state.pressed = 0
		box = overlays.scroll_view(parent, th, body, s)
	}
	if disabled {
		box_style := &ui.items[box.index].style
		box_style.focusable, box_style.aux_buttons = false, false
		box_style.on_click, box_style.on_event = nil, nil
		box_style.hover, box_style.pressed = {}, {}
		st.restore, st.reveal = 0, false
	}
	resolved := ui.items[box.index].style
	if len(lines) == 0 do return box
	if reset && !created {
		st.anchor, st.caret = {}, {}
		st.dragging, st.reveal, st.restore = false, false, 0
		if sc := bf.kept(ui, bf.sub(id, core.Part.Body), bf.Scroll); sc != nil do sc.y = 0
	}
	if created && !read_only {
		st.caret.col, st.anchor.col = lines[0].cursor, lines[0].anchor
	}
	st.caret = area_clamp(x, st.caret)
	st.anchor = area_clamp(x, st.anchor)
	if !disabled && st.restore != 0 && bf.focused(ui) == st.restore {
		ui.state.focused = area_id(x, st.caret.row)
	}
	st.restore = 0
	width := st.measured.w
	if width <= 0 do width = para_first_width(parent, s)
	p := ui.nodes[box.index].style.padding
	pad := f32(0) if read_only else th.space.sm
	width -= p.left + p.right + 2 * pad + 1.5
	x.selection = core.fade(th.colors.accent, 0.35)
	x.line = {
		clip      = true,
		font_size = resolved.font_size,
		fg        = resolved.fg,
		mono      = resolved.mono,
		bold      = resolved.bold,
	}
	m := para_metrics(&ui.font, &x.line)
	cw, _ := bft.measure(&ui.font, "0", resolved.font_size, resolved.bold, resolved.mono)
	gutter_width := f32(0)
	if gutter {
		digits := 1
		for n := len(lines); n >= 10; n /= 10 do digits += 1
		gutter_width = f32(digits + 2) * cw
		width -= gutter_width
	}
	for &line, i in lines {
		row := bf.Style{align = .Stretch, padding = bf.xy(pad, 1), focus = core.CLEAR}
		if gutter do row.direction = .Row
		if !disabled {
			row.id, row.focusable = area_id(x, i), i == st.caret.row
			row.user, row.on_event = x, area_event
		}
		container := bf.div(box, row)
		if gutter do bf.label(container, fmt.aprintf("%d", i+1, allocator = bf.frame_allocator(ui)), {width = gutter_width, text_align = .End, padding = {right = th.space.sm}, fg = th.colors.muted, bold = resolved.bold, mono = resolved.mono, font_size = resolved.font_size})
		content := container
		if gutter do content = bf.div(container, {direction = .Column, align = .Stretch, grow = 1, shrink = 1})
		value := edit.value(&line)
		spans: []Editor_Span
		if highlight != nil {
			spans = editor_normalize_spans(highlight(highlight_user, i, value), value, bf.frame_allocator(ui))
		}
		span_idx := 0
		start := 0
		for {
			end := len(value)
			if width > 0 {
				_, n := para_break(&m, value[start:], width)
				end = start + n
			}
			for span_idx < len(spans) && spans[span_idx].end <= start {
				span_idx += 1
			}
			el: bf.Element
			if end <= start || span_idx >= len(spans) || spans[span_idx].start >= end {
				el = bf.label(content, value[start:end] if end > start else " ", x.line)
			} else {
				// Zero-gap row owns the paint hook; piece labels inherit metrics and fallback fg and do not shrink.
				row_style := bf.Style{
					direction = .Row,
					gap       = 0,
					clip      = true,
					font_size = x.line.font_size,
					mono      = x.line.mono,
					bold      = x.line.bold,
					fg        = x.line.fg,
				}
				el = bf.div(content, row_style)
				at := start
				for span_idx < len(spans) {
					span := spans[span_idx]
					if span.start >= end do break
					lo, hi := max(start, span.start), min(end, span.end)
					if at < lo do bf.label(el, value[at:lo], x.line)
					st := x.line
					if span.color != {} do st.fg = span.color
					bf.label(el, value[lo:hi], st)
					at = hi
					if span.end > end do break
					span_idx += 1
				}
				if at < end do bf.label(el, value[at:end], x.line)
			}
			append(&x.runs, Text_Run{x, el, i, start, end})
			if end >= len(value) do break
			start = end
		}
	}
	// Install paint hooks only after the run array has stopped growing.
	if !disabled && bf.focused(ui) == area_id(x, st.caret.row) {
		for &run in x.runs {
			item := &ui.items[run.el.index].style
			item.user, item.paint = &run, area_paint
		}
	}
	return box
}

@(private) area_id :: proc(x: ^Area_View, row: int) -> u64 {
	return bf.sub(x.id, core.Part.Row, u64(row))
}

@(private) area_clamp :: proc(x: ^Area_View, pos: Position) -> Position {
	row := clamp(pos.row, 0, len(x.lines) - 1)
	e := x.lines[row]
	e.cursor = pos.col
	edit.normalize(&e)
	return {row, e.cursor}
}

@(private) area_range :: proc(st: ^Area) -> (Position, Position) {
	a, b := st.anchor, st.caret
	if a.row > b.row || a.row == b.row && a.col > b.col do return b, a
	return a, b
}

@(private) area_measure :: proc(x: ^Area_View, text: string) -> f32 {
	w, _ := bft.measure(&x.ui.font, text, x.line.font_size, x.line.bold, x.line.mono)
	return w
}

// The box is painted even when the caret line is fully clipped. Scroll on
// cursor changes only, so wheel scrolling can still move away from the caret.
@(private) area_layout :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Area_View)user
	st := x.state
	core.measure_hook(c, &st.measured)
	if !st.reveal || x.read_only || x.disabled do return
	st.reveal = false
	sc := bf.kept(c.ui, bf.sub(x.id, core.Part.Body), bf.Scroll)
	if sc == nil do return
	for run, i in x.runs {
		if !area_current(x, i) do continue
		b := bf.bounds(run.el)
		delta := max(0, b.y + b.h - c.bounds.y - c.bounds.h)
		if b.y < c.bounds.y do delta = b.y - c.bounds.y
		y := clamp(sc.y + delta, 0, sc.limit)
		if y != sc.y {
			sc.y = y
			bf.notify(c.ui)
		}
		break
	}
}

@(private) area_current :: proc(x: ^Area_View, i: int) -> bool {
	r, at := x.runs[i], x.state.caret
	return r.row == at.row && r.start <= at.col &&
	       (at.col < r.end || i+1 == len(x.runs) || x.runs[i+1].row != r.row)
}

@(private) area_paint :: proc(c: bf.Canvas, user: rawptr) {
	r := cast(^Text_Run)user
	x := r.view
	a, b := area_range(x.state)
	if r.row < a.row || r.row > b.row do return
	text := edit.value(&x.lines[r.row])
	lo := clamp(a.col, r.start, r.end) if r.row == a.row else r.start
	hi := clamp(b.col, r.start, r.end) if r.row == b.row else r.end
	left := area_measure(x, text[r.start:lo])
	right := area_measure(x, text[r.start:hi])
	if r.row < b.row && r.end == len(text) do right += 3
	if right > left do bf.quad(c, {left, 0, right - left, c.bounds.h}, x.selection)
	at := x.state.caret
	if !x.read_only && at.row == r.row && at.col >= r.start && (at.col < r.end || r.end == len(text)) {
		bf.quad(c, {left if at == a else right, 0, 1.5, c.bounds.h}, c.ui.items[r.el.index].style.fg)
	}
}

@(private) area_hit :: proc(x: ^Area_View, run: Text_Run, px: f32) -> Position {
	text := edit.value(&x.lines[run.row])
	start := area_clamp(x, {run.row, run.start}).col
	end := area_clamp(x, {run.row, run.end}).col
	left := px - bf.bounds(run.el).x
	m := para_metrics(&x.ui.font, &x.line)
	for i := start; i < end; {
		w, n := para_glyph_width(&m, text, i)
		if left < w / 2 do return {run.row, i}
		left -= w
		i += n
	}
	return {run.row, end}
}

@(private) area_move :: proc(x: ^Area_View, pos: Position, extend: bool) {
	st := x.state
	old := area_id(x, st.caret.row)
	st.caret = area_clamp(x, pos)
	st.reveal = true
	if !extend do st.anchor = st.caret
	row := st.caret.row
	e := &x.lines[row]
	e.cursor = st.caret.col
	e.anchor = st.anchor.col if st.anchor.row == row else e.cursor
	if x.changed do return
	// Keep just the caret row in Tab order, including during this event batch.
	id := area_id(x, row)
	if old != id {
		for &target in x.ui.targets {
			if target.id != old && target.id != id do continue
			target.focusable = target.id == id
			x.ui.items[x.ui.indices[target.id]].style.focusable = target.focusable
		}
	}
	if bf.focused(x.ui) != id do bf.focus(x.ui, id)
}

@(private) area_step :: proc(x: ^Area_View, forward: bool) -> Position {
	at := x.state.caret
	e := x.lines[at.row]
	e.cursor, e.anchor = at.col, at.col
	if forward {
		if at.col == len(e.bytes) && at.row+1 < len(x.lines) do return {at.row+1, 0}
		edit.move_right(&e)
	} else {
		if at.col == 0 && at.row > 0 do return {at.row-1, len(x.lines[at.row-1].bytes)}
		edit.move_left(&e)
	}
	return {at.row, e.cursor}
}

@(private) area_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	x := cast(^Area_View)user
	st, lines := x.state, x.lines
	if ev.kind == .Down || ev.kind == .Move {
		if x.changed || !bf.captured(x.ui, id) do return false
		if ev.kind == .Down do st.dragging = true
		if !st.dragging do return false
		for run, i in x.runs {
			b := bf.bounds(run.el)
			if ev.y < b.y+b.h || i == len(x.runs)-1 {
				area_move(x, area_hit(x, run, ev.x), ev.kind == .Move || ev.shift)
				break
			}
		}
		return true
	}
	if ev.kind != .Key_Down && ev.kind != .Text do return false
	if ev.kind == .Text {
		if x.read_only || ev.codepoint < ' ' || !utf8.valid_rune(ev.codepoint) do return false
		bytes, n := utf8.encode_rune(ev.codepoint)
		area_replace(x, string(bytes[:n]))
		return true
	}
	a, b := area_range(st)
	at := st.caret
	if !x.read_only && x.history != nil && (ev.ctrl || ev.super) && ev.key == .Z {
		return editor_history_apply(x, ev.shift)
	}
	if !x.read_only && x.history != nil && (ev.ctrl || ev.super) && ev.key == .Y {
		return editor_history_apply(x, true)
	}
	#partial switch ev.key {
	case .A, .C, .X, .V:
		if !ev.ctrl && !ev.super do return false
		clip := x.ui.clipboard
		if ev.key == .A {
			st.anchor = {}
			area_move(x, {len(lines)-1, len(lines[len(lines)-1].bytes)}, true)
		} else if ev.key == .V {
			if x.read_only || clip.get == nil do return false
			if value := clip.get(clip.user); value != "" do area_replace(x, value)
		} else {
			if clip.set == nil || a == b do return false
			buf := strings.builder_make()
			defer strings.builder_destroy(&buf)
			for i in a.row ..= b.row {
				if i > a.row do strings.write_byte(&buf, '\n')
				value := edit.value(&lines[i])
				lo := a.col if i == a.row else 0
				hi := b.col if i == b.row else len(value)
				strings.write_string(&buf, value[lo:hi])
			}
			if clip.set(clip.user, strings.to_string(buf)) && ev.key == .X && !x.read_only do area_replace(x, "")
		}
	case .Left, .Right:
		right := ev.key == .Right
		next := area_step(x, right)
		if a != b && !ev.shift do next = b if right else a
		area_move(x, next, ev.shift)
	case .Home, .End:
		area_move(x, {at.row, 0 if ev.key == .Home else len(lines[at.row].bytes)}, ev.shift)
	case .Up, .Down:
		step := 1 if ev.key == .Down else -1
		if x.changed {
			area_move(x, {at.row + step, at.col}, ev.shift)
			return true
		}
		for run, i in x.runs {
			if !area_current(x, i) do continue
			j := i + step
			if j >= 0 && j < len(x.runs) {
				dest := x.runs[j]
				text := edit.value(&lines[at.row])
				start := area_clamp(x, {at.row, run.start}).col
				px := bf.bounds(dest.el).x + area_measure(x, text[start:at.col])
				area_move(x, area_hit(x, dest, px), ev.shift)
			}
			break
		}
	case .Backspace, .Delete:
		if x.read_only do return false
		if a == b do st.anchor = area_step(x, ev.key == .Delete)
		if st.anchor != st.caret do area_replace(x, "")
	case .Enter:
		if x.read_only do return false
		area_replace(x, "\n")
	case: return false
	}
	return true
}

@(private) area_newlines :: proc(value: string, ui: ^bf.UI) -> string {
	if strings.index_byte(value, '\r') < 0 do return value
	a := bf.frame_allocator(ui)
	s, _ := strings.replace_all(value, "\r\n", "\n", a)
	s, _ = strings.replace_all(s, "\r", "\n", a)
	return s
}

// Ordinary typing stays in one Edit. For a structural edit, build every
// replacement line before touching the old array or invalidating its fields.
@(private) area_replace :: proc(x: ^Area_View, text: string) {
	a, b := area_range(x.state)
	lines := x.lines
	if a.row == b.row && strings.index_byte(text, '\n') < 0 && strings.index_byte(text, '\r') < 0 {
		e := &lines[a.row]
		e.anchor, e.cursor = a.col, b.col
		if x.history != nil do editor_history_push(x)
		if edit.insert(e, text) {
			area_move(x, {a.row, e.cursor}, false)
		}
		return
	}
	if !utf8.valid_string(text) || strings.index_byte(text, 0) >= 0 do return
	allocator := lines.allocator
	scratch := bf.frame_allocator(x.ui)
	parts, err := strings.split(area_newlines(text, x.ui), "\n", scratch)
	if err != nil do return
	old := b.row - a.row + 1
	n := len(lines) - old + len(parts)
	fresh, alloc_err := make([]edit.Edit, len(parts), scratch)
	if alloc_err != nil do return
	defer for &line in fresh do edit.destroy(&line)
	cursor := Position{a.row + len(parts)-1, 0}
	for part, i in parts {
		e := &fresh[i]
		e.bytes.allocator = allocator
		if i == 0 && !edit.insert(e, edit.value(&lines[a.row])[:a.col]) do return
		if !edit.insert(e, part) do return
		if i == len(parts)-1 {
			cursor.col = e.cursor
			if !edit.insert(e, edit.value(&lines[b.row])[b.col:]) do return
			e.anchor, e.cursor = cursor.col, cursor.col
		}
	}
	if reserve(lines, n) != nil do return
	if x.history != nil do editor_history_push(x)
	for i in a.row ..= b.row do edit.destroy(&lines[i])
	previous := len(lines)
	if n > previous do resize(lines, n)
	copy(lines[a.row+len(parts):n], lines[b.row+1:previous])
	if n < previous do resize(lines, n)
	copy(lines[a.row:], fresh)
	for &line in fresh do line = {}
	// Old row geometry no longer applies. Keep the focused target as a
	// keyboard proxy until rebuild so batched keystrokes reach the new line.
	x.changed = true
	x.state.restore = bf.focused(x.ui)
	area_move(x, cursor, false)
	bf.notify(x.ui)
}
