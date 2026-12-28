package ui_text

import "../core"

import bf "bifrost:."
import "bifrost:edit"
import "base:runtime"
import "core:strings"

Editor_Span :: struct {
	start, end: int, // UTF-8 byte range within one logical line
	color: bf.Color,
}

Editor_Highlight :: #type proc(user: rawptr, row: int, text: string) -> []Editor_Span

Code_Editor :: struct {
	history_limit: int, // snapshots per direction; zero uses 100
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
	allocator:  runtime.Allocator,
	document:   ^[dynamic]edit.Edit,
}

// A numbered editable text area. The caller owns each edit.Edit in lines and
// destroys it just like text_area. Highlight spans are byte ranges, clipped to
// each wrapped visual run before colored labels are emitted.
code_editor :: proc(
	parent: bf.Element, th: core.Theme, id: u64, lines: ^[dynamic]edit.Edit, o := Code_Editor{},
) -> bf.Element {
	if len(lines) == 0 do append(lines, edit.Edit{})
	limit := o.history_limit if o.history_limit > 0 else 100
	h, created := bf.keep(parent.ui, bf.sub(id, "editor.history"), Editor_History, editor_history_drop)
	h.limit = limit
	if created {
		h.allocator = parent.ui.allocator
		h.undo.allocator = parent.ui.allocator
		h.redo.allocator = parent.ui.allocator
		h.document = lines
	} else if h.document != lines {
		editor_history_clear(&h.undo, h.allocator)
		editor_history_clear(&h.redo, h.allocator)
		h.document = lines
	}
	return editor_text_block(parent, th, id, lines, o.style, h, o.highlight, o.highlight_user, true)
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
	buf, berr := strings.builder_make(x.ui.allocator)
	if berr != nil do return {}, false
	defer strings.builder_destroy(&buf)
	for &line, i in x.lines {
		if i > 0 {
			if _, err := strings.write_byte(&buf, '\n'); err != nil do return {}, false
		}
		if _, err := strings.write_string(&buf, edit.value(&line)); err != nil do return {}, false
	}
	text, err := strings.clone(strings.to_string(buf), x.ui.allocator)
	if err != nil do return {}, false
	return {text, x.state.anchor, x.state.caret}, true
}

@(private)
editor_history_clear :: proc(stack: ^[dynamic]Editor_Snapshot, allocator: runtime.Allocator) {
	for &s in stack do delete(s.text, allocator)
	clear(stack)
}

@(private)
editor_history_sync :: proc(x: ^Area_View) {
	h := x.history
	if h.document != x.lines {
		editor_history_clear(&h.undo, h.allocator)
		editor_history_clear(&h.redo, h.allocator)
		h.document = x.lines
	}
}

@(private)
editor_history_push_to :: proc(x: ^Area_View, stack: ^[dynamic]Editor_Snapshot) -> bool {
	allocator := x.history.allocator
	s, ok := editor_snapshot(x)
	if !ok do return false
	if n, err := append(stack, s); err != nil {
		if n > 0 do pop(stack)
		delete(s.text, allocator)
		return false
	}
	for len(stack) > x.history.limit {
		delete(stack[0].text, allocator)
		copy(stack[:], stack[1:])
		pop(stack)
	}
	return true
}

@(private)
editor_history_push :: proc(x: ^Area_View) {
	if x.history == nil do return
	editor_history_sync(x)
	if editor_history_push_to(x, &x.history.undo) do editor_history_clear(&x.history.redo, x.history.allocator)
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
	if !editor_history_push_to(x, dest) do return false
	pop(source)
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
