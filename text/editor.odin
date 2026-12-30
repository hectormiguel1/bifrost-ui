package ui_text

import "../core"

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:slice"

// A highlight byte range within one logical line. Ranges are clamped to
// [0, len(text)] and valid UTF-8 byte boundaries, invalid/empty ranges are
// skipped, spans are ordered by start (preserving tie order), and the earlier
// span wins on overlap. Zero color falls back to the editor foreground color.
Editor_Span :: struct {
	start, end: int, // UTF-8 byte range within one logical line
	color: bf.Color,
}

// Returns highlight spans for one logical line. The editor does not mutate
// the returned slice and reuses it without allocation when already valid,
// non-overlapping, and ordered.
Editor_Highlight :: #type proc(user: rawptr, row: int, text: string) -> []Editor_Span

Code_Editor :: struct {
	history_limit: int, // snapshots per direction; zero uses 100
	history_bytes: int, // text bytes per direction; zero is unlimited
	// Bump after replacing the contents behind lines in place. A change drops undo, redo,
	// selection, scroll and drag state. Ordinary edits, wrap and style changes keep them.
	document_generation: u64,
	highlight: Editor_Highlight,
	highlight_user: rawptr,
	style: bf.Style,
}

@(private)
Editor_Snapshot :: struct {
	text: string,
	anchor, caret: Position,
}

@(private)
Editor_History :: struct {
	undo, redo: [dynamic]Editor_Snapshot,
	limit:      int,
	byte_limit: int,
	undo_bytes: int,
	redo_bytes: int,
	allocator:  runtime.Allocator,
	document:   ^[dynamic]edit.Edit,
	generation: u64,
}

// A numbered editable text area. The caller owns each edit.Edit in lines and
// destroys it just like text_area. Highlight spans are normalized once per
// logical line (see Editor_Span), then clipped to each wrapped visual line
// without omitting or duplicating text.
code_editor :: proc(
	parent: bf.Element, th: core.Theme, id: u64, lines: ^[dynamic]edit.Edit, o := Code_Editor{},
) -> bf.Element {
	if len(lines) == 0 do append(lines, edit.Edit{})
	limit := o.history_limit if o.history_limit > 0 else 100
	h, created := bf.keep(parent.ui, bf.sub(id, "editor.history"), Editor_History, editor_history_drop)
	h.limit = limit
	h.byte_limit = max(o.history_bytes, 0)
	if created {
		h.allocator = parent.ui.allocator
		h.undo.allocator = parent.ui.allocator
		h.redo.allocator = parent.ui.allocator
	}
	// A new binding or generation means snapshots and the selection belong to replaced text.
	replaced := !created && (h.document != lines || h.generation != o.document_generation)
	if created || replaced {
		editor_history_clear(&h.undo, h.allocator)
		editor_history_clear(&h.redo, h.allocator)
		h.undo_bytes, h.redo_bytes = 0, 0
		h.document, h.generation = lines, o.document_generation
	}
	editor_history_trim(&h.undo, &h.undo_bytes, h.byte_limit, h.limit, h.allocator)
	editor_history_trim(&h.redo, &h.redo_bytes, h.byte_limit, h.limit, h.allocator)
	return editor_text_block(parent, th, id, lines, o.style, h, o.highlight, o.highlight_user, true, replaced)
}

@(private)
editor_utf8_boundary :: proc(text: string, idx: int) -> int {
	i := clamp(idx, 0, len(text))
	for i > 0 && i < len(text) && text[i]&0xc0 == 0x80 do i -= 1
	return i
}

@(private)
editor_is_utf8_boundary :: proc(text: string, idx: int) -> bool {
	return idx >= 0 && idx <= len(text) && (idx == 0 || idx == len(text) || text[idx]&0xc0 != 0x80)
}

// Normalizes caller-owned spans without mutating raw. Reuses raw directly
// when it is already valid, non-overlapping, and ordered by start.
@(private)
editor_normalize_spans :: proc(raw: []Editor_Span, text: string, allocator: runtime.Allocator) -> []Editor_Span {
	if len(raw) == 0 || len(text) == 0 do return nil
	prev_end := 0
	valid := true
	for sp in raw {
		if sp.start < prev_end || sp.end <= sp.start || sp.end > len(text) ||
			!editor_is_utf8_boundary(text, sp.start) || !editor_is_utf8_boundary(text, sp.end) {
			valid = false
			break
		}
		prev_end = sp.end
	}
	if valid do return raw

	tmp, err := make([dynamic]Editor_Span, 0, len(raw), allocator)
	if err != nil do return nil
	for sp in raw {
		if sp.end <= sp.start || sp.end <= 0 || sp.start >= len(text) do continue
		lo := editor_utf8_boundary(text, sp.start)
		hi := editor_utf8_boundary(text, sp.end)
		if hi <= lo do continue
		if _, aerr := append(&tmp, Editor_Span{lo, hi, sp.color}); aerr != nil do return nil
	}
	if len(tmp) == 0 do return nil
	slice.stable_sort_by(tmp[:], proc(a, b: Editor_Span) -> bool { return a.start < b.start })
	out := 0
	cursor := 0
	for sp in tmp {
		lo := max(sp.start, cursor)
		if sp.end <= lo do continue
		tmp[out] = {lo, sp.end, sp.color}
		out += 1
		cursor = sp.end
	}
	return tmp[:out]
}

@(private)
editor_history_drop :: proc(raw: rawptr) {
	h := cast(^Editor_History)raw
	editor_history_clear(&h.undo, h.allocator)
	editor_history_clear(&h.redo, h.allocator)
	delete(h.undo)
	delete(h.redo)
}

@(private)
editor_snapshot :: proc(x: ^Area_View) -> (s: Editor_Snapshot, ok: bool) {
	size := 0
	for &line, i in x.lines {
		value := edit.value(&line)
		if len(value) > max(int)-size do return {}, false
		size += len(value)
		if i > 0 {
			if size == max(int) do return {}, false
			size += 1
		}
	}
	buf, err := make([]u8, size, x.ui.allocator)
	if err != nil do return {}, false
	offset := 0
	for &line, i in x.lines {
		if i > 0 { buf[offset] = '\n'; offset += 1 }
		value := edit.value(&line)
		copy(buf[offset:], transmute([]u8)value)
		offset += len(value)
	}
	return {string(buf), x.state.anchor, x.state.caret}, true
}

@(private)
editor_history_clear :: proc(stack: ^[dynamic]Editor_Snapshot, allocator: runtime.Allocator) {
	for &s in stack do delete(s.text, allocator)
	clear(stack)
}

@(private)
editor_history_trim :: proc(stack: ^[dynamic]Editor_Snapshot, byte_count: ^int, byte_limit, limit: int, allocator: runtime.Allocator) {
	for len(stack) > limit || (byte_limit > 0 && byte_count^ > byte_limit) {
		byte_count^ -= len(stack[0].text)
		delete(stack[0].text, allocator)
		copy(stack[:], stack[1:])
		pop(stack)
	}
}

@(private)
editor_history_sync :: proc(x: ^Area_View) {
	h := x.history
	if h.document != x.lines {
		editor_history_clear(&h.undo, h.allocator)
		editor_history_clear(&h.redo, h.allocator)
		h.undo_bytes, h.redo_bytes = 0, 0
		h.document = x.lines
	}
}

@(private)
editor_history_push_to :: proc(x: ^Area_View, stack: ^[dynamic]Editor_Snapshot, byte_count: ^int) -> bool {
	allocator := x.history.allocator
	s, ok := editor_snapshot(x)
	if !ok do return false
	if x.history.byte_limit > 0 && len(s.text) > x.history.byte_limit {
		delete(s.text, allocator)
		return false
	}
	if len(s.text) > max(int)-byte_count^ {
		delete(s.text, allocator)
		return false
	}
	if reserve(stack, len(stack)+1) != nil {
		delete(s.text, allocator)
		return false
	}
	for x.history.byte_limit > 0 && len(stack) > 0 && byte_count^ > x.history.byte_limit-len(s.text) {
		byte_count^ -= len(stack[0].text)
		delete(stack[0].text, allocator)
		copy(stack[:], stack[1:])
		pop(stack)
	}
	append(stack, s)
	byte_count^ += len(s.text)
	editor_history_trim(stack, byte_count, x.history.byte_limit, x.history.limit, allocator)
	return true
}

@(private)
editor_history_push :: proc(x: ^Area_View) {
	if x.history == nil do return
	editor_history_sync(x)
	if editor_history_push_to(x, &x.history.undo, &x.history.undo_bytes) {
		editor_history_clear(&x.history.redo, x.history.allocator)
		x.history.redo_bytes = 0
	} else {
		editor_history_clear(&x.history.undo, x.history.allocator)
		editor_history_clear(&x.history.redo, x.history.allocator)
		x.history.undo_bytes, x.history.redo_bytes = 0, 0
	}
}

@(private)
editor_history_apply :: proc(x: ^Area_View, redo: bool) -> bool {
	if x.history == nil do return false
	editor_history_sync(x)
	source := &x.history.undo
	dest := &x.history.redo
	if redo {source, dest = &x.history.redo, &x.history.undo}
	if len(source) == 0 do return true
	allocator := x.history.allocator
	dest_bytes := &x.history.redo_bytes
	if redo do dest_bytes = &x.history.undo_bytes
	s := source[len(source)-1]
	// Build every line before touching the stacks or the document.
	fresh: [dynamic]edit.Edit
	fresh.allocator = x.ui.allocator
	defer {
		for &e in fresh do edit.destroy(&e)
		delete(fresh)
	}
	start := 0
	for {
		end := start
		for end < len(s.text) && s.text[end] != '\n' do end += 1
		line, err := edit.init(s.text[start:end], x.ui.allocator)
		if err != nil do return false
		if n, aerr := append(&fresh, line); aerr != nil {
			if n == 0 do edit.destroy(&line)
			return false
		}
		if end == len(s.text) do break
		start = end + 1
	}
	if !editor_history_push_to(x, dest, dest_bytes) do return false
	source_bytes := &x.history.undo_bytes
	if redo do source_bytes = &x.history.redo_bytes
	pop(source)
	source_bytes^ -= len(s.text)
	for &line in x.lines do edit.destroy(&line)
	delete(x.lines^)
	x.lines^ = fresh
	fresh = nil
	x.state.anchor = area_clamp(x, s.anchor)
	x.state.caret = area_clamp(x, s.caret)
	x.state.reveal = true
	x.changed = true
	x.state.restore = bf.focused(x.ui)
	delete(s.text, allocator)
	bf.notify(x.ui)
	return true
}
