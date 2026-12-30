#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "bifrost:scene"
import bft "bifrost:text"
import "base:runtime"
import "core:strings"
import "core:testing"
import "../core"

@(private)
Disabled_Event_Log :: struct {
	n:  int,
	id: u64,
}

@(private)
disabled_on_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	_ = ev
	log := cast(^Disabled_Event_Log)user
	log.n += 1
	log.id = id
	return false
}

@(private)
disabled_on_paint :: proc(c: bf.Canvas, user: rawptr) {
	_ = c
	h := cast(^Hits)user
	h.n += 1
}

@(private)
DISABLED_ZERO_SPAN := [1]Editor_Span{{start = 0, end = 2, color = {}}}

@(private)
disabled_zero_highlight :: proc(_: rawptr, row: int, text: string) -> []Editor_Span {
	if row != 0 || len(text) < 2 do return nil
	return DISABLED_ZERO_SPAN[:]
}

@(private)
Disabled_Semantics_Check :: struct {
	t:          ^testing.T,
	box_id:     u64,
	found_box:  bool,
	desc_count: int,
}

@(private)
disabled_semantics_visitor :: proc(node: bf.Semantic_Node, user: rawptr) -> bool {
	chk := cast(^Disabled_Semantics_Check)user
	if node.id == chk.box_id {
		chk.found_box = true
		testing.expect(chk.t, node.state.disabled, "box reports semantic disabled")
		testing.expect(chk.t, !node.state.focusable, "box is not semantically focusable")
	} else if node.parent_id == chk.box_id {
		chk.desc_count += 1
		testing.expect(chk.t, node.state.disabled, "descendant reports semantic disabled")
		testing.expect(chk.t, !node.state.focusable, "descendant is not semantically focusable")
	}
	return true
}

@(private)
disabled_is_under :: proc(gui: ^bf.UI, index, root: int) -> bool {
	for i := index; i >= 0; i = gui.nodes[i].parent {
		if i == root do return true
	}
	return false
}

@(private)
disabled_expect_tree :: proc(t: ^testing.T, gui: ^bf.UI, box_id: u64, expect_descendants: bool) {
	root, ok := gui.indices[box_id]
	if !testing.expect(t, ok, "widget box exists") do return
	testing.expect(t, gui.items[root].style.disabled, "box style stays disabled")
	testing.expect(t, gui.items[root].style.on_event == nil, "disabled box has no on_event hook")
	testing.expect(t, gui.items[root].style.on_click == nil, "disabled box has no on_click hook")
	testing.expect(t, !gui.items[root].style.focusable, "disabled box is not focusable")
	descendants := 0
	for item, i in gui.items {
		if i == root || !disabled_is_under(gui, i, root) do continue
		descendants += 1
		testing.expect(t, item.style.disabled, "descendant style is disabled")
		testing.expect(t, !item.style.focusable, "descendant is not focusable")
		testing.expect(t, item.style.on_event == nil, "descendant has no on_event hook")
		testing.expect(t, item.style.on_click == nil, "descendant has no on_click hook")
	}
	if expect_descendants do testing.expect(t, descendants > 0, "widget has descendants")
	chk := Disabled_Semantics_Check{t = t, box_id = box_id}
	testing.expect(t, bf.visit_semantics(gui, disabled_semantics_visitor, &chk), "semantics available")
	testing.expect(t, chk.found_box, "box appears in semantics")
	if expect_descendants do testing.expect(t, chk.desc_count > 0, "descendants appear in semantics")
}

@(private)
disabled_expect_dimmed_quads :: proc(t: ^testing.T, quads: []scene.Quad, bg, fg: bf.Color) {
	found_bg, found_fg := false, false
	for q in quads {
		if q.uv == {} && near(q.color.r, bg.r) && near(q.color.g, bg.g) && near(q.color.b, bg.b) {
			if near(q.color.a, bg.a * 0.5) do found_bg = true
		}
		if q.uv != {} && near(q.color.r, fg.r) && near(q.color.g, fg.g) && near(q.color.b, fg.b) {
			if near(q.color.a, fg.a * 0.5) do found_fg = true
		}
	}
	if bg.a > 0 do testing.expect(t, found_bg, "background quad is dimmed once")
	if fg.a > 0 do testing.expect(t, found_fg, "glyph quad is dimmed once")
}

@(private)
disabled_probe_input :: proc(t: ^testing.T, gui: ^bf.UI, box_id: u64, row_id: u64) {
	testing.expect(t, !bf.focus(gui, box_id), "disabled box refuses focus")
	testing.expect(t, !bf.focus(gui, row_id), "disabled row refuses focus")
	click(gui, box_id)
	testing.expect_value(t, bf.focused(gui), u64(0))
	key(gui, .A, ctrl = true)
	key(gui, .C, ctrl = true)
	key(gui, .V, ctrl = true)
	key(gui, .X, ctrl = true)
	key(gui, .Z, ctrl = true)
	key(gui, .Y, ctrl = true)
	key(gui, .Enter)
	key(gui, .Backspace)
	key(gui, .Delete)
	key(gui, .F1)
	type(gui, "Q")
	testing.expect_value(t, bf.focused(gui), u64(0))
}

@(private)
disabled_init_lines :: proc(t: ^testing.T, values: ..string) -> [dynamic]edit.Edit {
	lines: [dynamic]edit.Edit
	for v in values {
		e, err := edit.init(v)
		if testing.expect_value(t, err, runtime.Allocator_Error.None) do append(&lines, e)
	}
	return lines
}

@(private)
disabled_destroy_lines :: proc(lines: ^[dynamic]edit.Edit) {
	for &e in lines do edit.destroy(&e)
	delete(lines^)
}

@(private)
disabled_find_label :: proc(gui: ^bf.UI, exact: string) -> (el: bf.Element, ok: bool) {
	for item, i in gui.items {
		if item.value == exact do return {ui = gui, index = i}, true
	}
	return
}

@(test)
text_area_disabled_initially_focused_ancestor_and_reenabled :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines := disabled_init_lines(t, "alpha", "beta")
	defer disabled_destroy_lines(&lines)
	clip := Area_Clip{}
	defer delete(clip.value)
	area_clip_set(&clip, "keep")
	gui.clipboard = {&clip, area_clip_get, area_clip_set}
	th := core.dark_theme()
	clicks: Hits
	paints: Hits
	events: Disabled_Event_Log
	build :: proc(
		gui: ^bf.UI, th: core.Theme, lines: ^[dynamic]edit.Edit,
		self_disabled, ancestor_disabled: bool,
		clicks: ^Hits,
	) -> []scene.Quad {
		parent := test_page(gui)
		if ancestor_disabled do parent = bf.div(parent, {align = .Stretch, disabled = true})
		text_area(parent, th, 10, lines, {
			height   = 100,
			fg       = th.colors.text,
			disabled = self_disabled,
			user     = clicks,
			on_click = hit,
		})
		return bf.finish(gui)
	}
	build_hooks :: proc(
		gui: ^bf.UI, th: core.Theme, lines: ^[dynamic]edit.Edit,
		self_disabled, ancestor_disabled: bool,
		events: ^Disabled_Event_Log,
	) -> []scene.Quad {
		parent := test_page(gui)
		if ancestor_disabled do parent = bf.div(parent, {align = .Stretch, disabled = true})
		text_area(parent, th, 10, lines, {
			height   = 100,
			fg       = th.colors.text,
			disabled = self_disabled,
			user     = events,
			on_event = disabled_on_event,
		})
		return bf.finish(gui)
	}
	build_paint :: proc(
		gui: ^bf.UI, th: core.Theme, lines: ^[dynamic]edit.Edit,
		self_disabled: bool, paints: ^Hits,
	) -> []scene.Quad {
		text_area(test_page(gui), th, 10, lines, {
			height   = 100,
			fg       = th.colors.text,
			disabled = self_disabled,
			user     = paints,
			paint    = disabled_on_paint,
		})
		return bf.finish(gui)
	}

	body_id := bf.sub(10, core.Part.Body)
	row0_id := bf.sub(10, core.Part.Row, 0)

	// Disabled initially with click hook.
	quads := build(&gui, th, &lines, true, false, &clicks)
	disabled_expect_tree(t, &gui, body_id, true)
	disabled_expect_dimmed_quads(t, quads, th.colors.inset, th.colors.text)
	disabled_probe_input(t, &gui, body_id, row0_id)
	testing.expect_value(t, edit.value(&lines[0]), "alpha")
	testing.expect_value(t, edit.value(&lines[1]), "beta")
	testing.expect_value(t, clip.value, "keep")
	testing.expect_value(t, clicks.n, 0)

	// Paint hook stays alive while disabled.
	build_paint(&gui, th, &lines, true, &paints)
	testing.expect(t, paints.n > 0, "paint hook preserved while disabled")

	// Event hook is suppressed while disabled.
	build_hooks(&gui, th, &lines, true, false, &events)
	disabled_expect_tree(t, &gui, body_id, true)
	disabled_probe_input(t, &gui, body_id, row0_id)
	testing.expect_value(t, events.n, 0)

	// Re-enable works normally and preserves caller on_event.
	build_hooks(&gui, th, &lines, false, false, &events)
	click(&gui, row0_id)
	testing.expect_value(t, bf.focused(&gui), row0_id)
	key(&gui, .End)
	type(&gui, "!")
	key(&gui, .F1)
	testing.expect_value(t, edit.value(&lines[0]), "alpha!")
	testing.expect(t, events.n > 0, "caller on_event preserved after re-enable")

	// Structural edit sets st.restore; disabling must clear focus and block restore.
	key(&gui, .Enter)
	events.n = 0
	build_hooks(&gui, th, &lines, true, false, &events)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	disabled_expect_tree(t, &gui, body_id, true)
	line_count := len(lines)
	disabled_probe_input(t, &gui, body_id, row0_id)
	testing.expect_value(t, len(lines), line_count)
	testing.expect_value(t, events.n, 0)

	// Ancestor disable behaves identically.
	build_hooks(&gui, th, &lines, false, true, &events)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	disabled_expect_tree(t, &gui, body_id, true)
	disabled_probe_input(t, &gui, body_id, row0_id)
	testing.expect_value(t, len(lines), line_count)
	testing.expect_value(t, events.n, 0)

	// Re-enable after ancestor disable works normally.
	build_hooks(&gui, th, &lines, false, false, &events)
	click(&gui, row0_id)
	testing.expect_value(t, bf.focused(&gui), row0_id)
	key(&gui, .End)
	type(&gui, "?")
	testing.expect(t, strings.has_suffix(edit.value(&lines[0]), "?"), "editing works after re-enable")
}

@(test)
code_editor_disabled_initially_focused_ancestor_and_reenabled :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines := disabled_init_lines(t, "let x = 1")
	defer disabled_destroy_lines(&lines)
	clip := Area_Clip{}
	defer delete(clip.value)
	area_clip_set(&clip, "saved")
	gui.clipboard = {&clip, area_clip_get, area_clip_set}
	th := core.dark_theme()
	events: Disabled_Event_Log
	paints: Hits
	custom_fg := bf.Color{0.2, 0.9, 0.5, 1}
	build :: proc(
		gui: ^bf.UI, th: core.Theme, lines: ^[dynamic]edit.Edit,
		self_disabled, ancestor_disabled: bool,
		fg: bf.Color, events: ^Disabled_Event_Log,
	) -> []scene.Quad {
		parent := test_page(gui)
		if ancestor_disabled do parent = bf.div(parent, {align = .Stretch, disabled = true})
		code_editor(parent, th, 20, lines, {
			highlight = disabled_zero_highlight,
			style     = {
				height   = 100,
				fg       = fg,
				disabled = self_disabled,
				user     = events,
				on_event = disabled_on_event,
			},
		})
		return bf.finish(gui)
	}

	body_id := bf.sub(20, core.Part.Body)
	row0_id := bf.sub(20, core.Part.Row, 0)

	// Disabled initially, including gutter and zero-color highlight span fallback.
	quads := build(&gui, th, &lines, true, false, custom_fg, &events)
	disabled_expect_tree(t, &gui, body_id, true)
	disabled_expect_dimmed_quads(t, quads, {}, custom_fg)
	span_el, has_span := disabled_find_label(&gui, "le")
	testing.expect(t, has_span, "zero-color highlight span label is built")
	if has_span do testing.expect_value(t, gui.items[span_el.index].style.fg, custom_fg)
	disabled_probe_input(t, &gui, body_id, row0_id)
	testing.expect_value(t, edit.value(&lines[0]), "let x = 1")
	testing.expect_value(t, clip.value, "saved")
	testing.expect_value(t, events.n, 0)

	// Paint hook preserved while disabled.
	code_editor(test_page(&gui), th, 20, &lines, {
		style = {height = 100, disabled = true, user = &paints, paint = disabled_on_paint},
	})
	bf.finish(&gui)
	testing.expect(t, paints.n > 0, "code editor paint hook preserved while disabled")

	// Enable, focus, mutate, and create undo snapshot.
	build(&gui, th, &lines, false, false, custom_fg, &events)
	click(&gui, row0_id)
	key(&gui, .End)
	type(&gui, "0")
	key(&gui, .F1)
	testing.expect_value(t, edit.value(&lines[0]), "let x = 10")
	testing.expect(t, events.n > 0, "code editor on_event preserved when enabled")

	// Structural edit + disable must not restore focus or allow undo/redo.
	key(&gui, .Enter)
	events.n = 0
	build(&gui, th, &lines, true, false, custom_fg, &events)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	disabled_expect_tree(t, &gui, body_id, true)
	line_count := len(lines)
	disabled_probe_input(t, &gui, body_id, row0_id)
	testing.expect_value(t, len(lines), line_count)
	testing.expect_value(t, edit.value(&lines[0]), "let x = 10")
	testing.expect_value(t, events.n, 0)

	// Ancestor disable keeps everything inert.
	build(&gui, th, &lines, false, true, custom_fg, &events)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	disabled_expect_tree(t, &gui, body_id, true)
	disabled_probe_input(t, &gui, body_id, row0_id)
	testing.expect_value(t, len(lines), line_count)
	testing.expect_value(t, events.n, 0)

	// Re-enable restores undo/redo and typing.
	build(&gui, th, &lines, false, false, custom_fg, &events)
	click(&gui, row0_id)
	key(&gui, .Z, ctrl = true)
	testing.expect_value(t, len(lines), 1)
	testing.expect_value(t, edit.value(&lines[0]), "let x = 10")
}

@(test)
selectable_paragraph_disabled_initially_focused_ancestor_and_reenabled :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	clip := Area_Clip{}
	defer delete(clip.value)
	area_clip_set(&clip, "unchanged")
	gui.clipboard = {&clip, area_clip_get, area_clip_set}
	th := core.dark_theme()
	events: Disabled_Event_Log
	paints: Hits
	build :: proc(
		gui: ^bf.UI, th: core.Theme, self_disabled, ancestor_disabled: bool,
		events: ^Disabled_Event_Log,
	) -> []scene.Quad {
		parent := test_page(gui)
		if ancestor_disabled do parent = bf.div(parent, {align = .Stretch, disabled = true})
		selectable_paragraph(parent, th, 30, "copy me", {
			fg       = th.colors.text,
			disabled = self_disabled,
			user     = events,
			on_event = disabled_on_event,
		})
		return bf.finish(gui)
	}

	row0_id := bf.sub(30, core.Part.Row, 0)

	// Disabled initially.
	quads := build(&gui, th, true, false, &events)
	disabled_expect_tree(t, &gui, 30, true)
	disabled_expect_dimmed_quads(t, quads, {}, th.colors.text)
	disabled_probe_input(t, &gui, 30, row0_id)
	testing.expect_value(t, clip.value, "unchanged")
	testing.expect_value(t, events.n, 0)

	// Paint hook preserved while disabled.
	selectable_paragraph(test_page(&gui), th, 30, "copy me", {
		disabled = true,
		user     = &paints,
		paint    = disabled_on_paint,
	})
	bf.finish(&gui)
	testing.expect(t, paints.n > 0, "selectable paragraph paint hook preserved while disabled")

	// Enabled: focus, select, copy, and unhandled key bubble.
	build(&gui, th, false, false, &events)
	click(&gui, row0_id)
	testing.expect_value(t, bf.focused(&gui), row0_id)
	key(&gui, .A, ctrl = true)
	key(&gui, .C, ctrl = true)
	key(&gui, .F1)
	testing.expect_value(t, clip.value, "copy me")
	testing.expect(t, events.n > 0, "selectable paragraph on_event preserved when enabled")

	// Disable while focused.
	area_clip_set(&clip, "blocked")
	events.n = 0
	build(&gui, th, true, false, &events)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	disabled_expect_tree(t, &gui, 30, true)
	disabled_probe_input(t, &gui, 30, row0_id)
	testing.expect_value(t, clip.value, "blocked")
	testing.expect_value(t, events.n, 0)

	// Ancestor disable while previously focused.
	build(&gui, th, false, true, &events)
	testing.expect_value(t, bf.focused(&gui), u64(0))
	disabled_expect_tree(t, &gui, 30, true)
	disabled_probe_input(t, &gui, 30, row0_id)
	testing.expect_value(t, clip.value, "blocked")
	testing.expect_value(t, events.n, 0)

	// Re-enable copies normally.
	build(&gui, th, false, false, &events)
	click(&gui, row0_id)
	key(&gui, .A, ctrl = true)
	key(&gui, .C, ctrl = true)
	testing.expect_value(t, clip.value, "copy me")
}

@(private)
check_editor_glyph_click :: proc(
	t: ^testing.T, id: u64, th: core.Theme, parent_font_size: f32, parent_fg: bf.Color,
	o: Code_Editor, expected_font_size: f32, expected_fg: bf.Color,
) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	lines := disabled_init_lines(t, "abcdef")
	defer disabled_destroy_lines(&lines)
	build :: proc(gui: ^bf.UI, id: u64, th: core.Theme, parent_font_size: f32, parent_fg: bf.Color, lines: ^[dynamic]edit.Edit, o: Code_Editor) {
		parent := test_page(gui)
		if parent_font_size > 0 || parent_fg != {} {
			parent = bf.div(parent, {align = .Stretch, font_size = parent_font_size, fg = parent_fg})
		}
		code_editor(parent, th, id, lines, o)
		bf.finish(gui)
	}
	build(&gui, id, th, parent_font_size, parent_fg, &lines, o)
	body_style := gui.items[gui.indices[bf.sub(id, core.Part.Body)]].style
	testing.expect_value(t, body_style.font_size, expected_font_size)
	testing.expect_value(t, body_style.fg, expected_fg)

	gutter_el, has_gutter := disabled_find_label(&gui, "1")
	testing.expect(t, has_gutter, "gutter label is built")
	if has_gutter {
		testing.expect_value(t, gui.items[gutter_el.index].style.font_size, expected_font_size)
		testing.expect_value(t, gui.items[gutter_el.index].style.mono, o.style.mono)
		testing.expect_value(t, gui.items[gutter_el.index].style.bold, o.style.bold)
	}

	target_el, has_text := disabled_find_label(&gui, "abcdef")
	testing.expect(t, has_text, "text label is built")
	if !has_text do return
	testing.expect_value(t, gui.items[target_el.index].style.font_size, expected_font_size)
	testing.expect_value(t, gui.items[target_el.index].style.fg, expected_fg)

	r := bf.bounds(target_el)
	prefix_w, _ := bft.measure(&gui.font, "ab", expected_font_size, o.style.bold, o.style.mono)
	glyph_w, _ := bft.measure(&gui.font, "c", expected_font_size, o.style.bold, o.style.mono)
	click_at(&gui, r.x + prefix_w + glyph_w * 0.25, r.y + r.h * 0.5)
	type(&gui, "Z")
	build(&gui, id, th, parent_font_size, parent_fg, &lines, o)
	testing.expect_value(t, edit.value(&lines[0]), "abZcdef")
}

@(test)
code_editor_glyph_click_uses_resolved_font_size :: proc(t: ^testing.T) {
	default_th := core.dark_theme()
	// Default code_editor inherits theme body font_size and text fg via scroll_view.
	check_editor_glyph_click(t, 41, default_th, 0, {}, {}, default_th.font.body, default_th.colors.text)

	// Explicit font_size, bold, mono, and fg on Code_Editor.style.
	explicit_fg := bf.Color{0.9, 0.7, 0.2, 1}
	check_editor_glyph_click(t, 42, default_th, 0, {}, {
		style = {font_size = 24, fg = explicit_fg, bold = true, mono = true},
	}, 24, explicit_fg)

	// Inherited font_size and fg from parent when theme defaults are zero.
	inherited_th := default_th
	inherited_th.font.body = 0
	inherited_th.colors.text = {}
	inherited_fg := bf.Color{0.3, 0.8, 0.9, 1}
	check_editor_glyph_click(t, 43, inherited_th, 20, inherited_fg, {}, 20, inherited_fg)
}
