#+build !js
package ui_text

import bf "bifrost:."
import "bifrost:edit"
import "bifrost:input"
import "bifrost:scene"
import bft "bifrost:text"
import "core:strings"
import "core:testing"
import "../core"

@(private = "file") Disabled_Kind :: enum { Area, Editor, Paragraph }
@(private = "file") Disabled_Hook :: enum { Click, Paint, Event }
@(private = "file") Disabled_Sem :: struct {
	t: ^testing.T,
	box_id: u64,
	found_box: bool,
	desc_count: int,
}
@(private = "file") DISABLED_ZERO_SPAN := [1]Editor_Span{{start = 0, end = 2}}
@(private = "file") disabled_event :: proc(user: rawptr, _: u64, _: bf.Event) -> bool {
	(cast(^Hits)user).n += 1
	return false
}

@(private = "file") disabled_paint :: proc(_: bf.Canvas, user: rawptr) { (cast(^Hits)user).n += 1 }
@(private = "file") disabled_zero_hl :: proc(_: rawptr, row: int, text: string) -> []Editor_Span {
	return DISABLED_ZERO_SPAN[:] if row == 0 && len(text) >= 2 else nil
}

@(private = "file")
disabled_sem_visit :: proc(node: bf.Semantic_Node, user: rawptr) -> bool {
	chk := cast(^Disabled_Sem)user
	if node.id == chk.box_id || node.parent_id == chk.box_id {
		testing.expect(chk.t, node.state.disabled && !node.state.focusable, "semantic disabled and unfocusable")
		if node.id == chk.box_id do chk.found_box = true
		else do chk.desc_count += 1
	}
	return true
}

@(private = "file")
disabled_expect_tree :: proc(t: ^testing.T, gui: ^bf.UI, box_id: u64) {
	root, ok := gui.indices[box_id]
	if !testing.expect(t, ok, "widget box exists") do return
	desc := 0
	for item, i in gui.items {
		if !is_under(gui, i, root) do continue
		if i != root do desc += 1
		testing.expect(t, item.style.disabled && !item.style.focusable, "node disabled and unfocusable")
		testing.expect(t, item.style.on_event == nil && item.style.on_click == nil, "node hooks stripped")
	}
	chk := Disabled_Sem{t = t, box_id = box_id}
	testing.expect(t, desc > 0 && bf.visit_semantics(gui, disabled_sem_visit, &chk))
	testing.expect(t, chk.found_box && chk.desc_count > 0, "box and descendants in semantics")
}

@(private = "file") disabled_expect_dimmed :: proc(t: ^testing.T, quads: []scene.Quad, bg, fg: bf.Color) {
	dim := proc(q: bf.Color, c: bf.Color) -> bool {
		return near(q.r, c.r) && near(q.g, c.g) && near(q.b, c.b) && near(q.a, c.a * 0.5)
	}
	found_bg, found_fg := bg.a == 0, fg.a == 0
	for q in quads {
		if q.uv == {} && dim(q.color, bg) do found_bg = true
		if q.uv != {} && dim(q.color, fg) do found_fg = true
	}
	testing.expect(t, found_bg && found_fg, "quads dimmed once")
}

@(private = "file")
disabled_probe :: proc(t: ^testing.T, gui: ^bf.UI, box_id, row0_id: u64) {
	testing.expect(t, !bf.focus(gui, box_id) && !bf.focus(gui, row0_id), "refuses focus")
	click(gui, box_id)
	for k in ([]input.Key{.A, .C, .V, .X, .Z, .Y}) do key(gui, k, ctrl = true)
	for k in ([]input.Key{.Enter, .Backspace, .Delete, .F1}) do key(gui, k)
	type(gui, "Q")
	testing.expect_value(t, bf.focused(gui), u64(0))
}

@(private = "file")
disabled_build :: proc(
	gui: ^bf.UI, th: core.Theme, kind: Disabled_Kind, id: u64, lines: ^[dynamic]edit.Edit,
	fg: bf.Color, self_off, anc_off: bool, hook: Disabled_Hook, user: rawptr,
) -> []scene.Quad {
	parent := test_page(gui)
	if anc_off do parent = bf.div(parent, {align = .Stretch, disabled = true})
	st := bf.Style{height = 100, fg = fg, disabled = self_off, user = user}
	switch hook {
	case .Click: st.on_click = hit
	case .Paint: st.paint = disabled_paint
	case .Event: st.on_event = disabled_event
	}
	switch kind {
	case .Area:      text_area(parent, th, id, lines, st)
	case .Editor:    code_editor(parent, th, id, lines, {highlight = disabled_zero_hl, style = st})
	case .Paragraph: selectable_paragraph(parent, th, id, "copy me", st)
	}
	return bf.finish(gui)
}

@(test)
text_widgets_disabled_initially_focused_ancestor_and_reenabled :: proc(t: ^testing.T) {
	th := core.dark_theme()
	cases := []struct{
		kind: Disabled_Kind,
		id: u64,
		bg, fg: bf.Color,
		initial, clip: string,
	}{
		{.Area, 10, th.colors.inset, th.colors.text, "alpha", "keep"},
		{.Editor, 20, {}, {0.2, 0.9, 0.5, 1}, "let x = 1", "saved"},
		{.Paragraph, 30, {}, th.colors.text, "", "unchanged"},
	}
	for c in cases {
		gui := test_ui(t)
		lines := init_lines(t, c.initial, "beta") if c.kind == .Area else init_lines(t, c.initial)
		clip := Area_Clip{}
		area_clip_set(&clip, c.clip)
		gui.clipboard = {&clip, area_clip_get, area_clip_set}
		clicks, events, paints: Hits
		box_id := c.id if c.kind == .Paragraph else bf.sub(c.id, core.Part.Body)
		row0_id := bf.sub(c.id, core.Part.Row, 0)
		quads := disabled_build(&gui, th, c.kind, c.id, &lines, c.fg, true, false, .Click, &clicks)
		disabled_expect_tree(t, &gui, box_id)
		disabled_expect_dimmed(t, quads, c.bg, c.fg)
		if c.kind == .Editor {
			sp, _, has_sp := find_item(&gui, "le")
			testing.expect(t, has_sp && sp.fg == c.fg, "zero-color highlight falls back to fg")
		}
		disabled_probe(t, &gui, box_id, row0_id)
		testing.expect(t, (c.kind == .Paragraph || edit.value(&lines[0]) == c.initial) && clip.value == c.clip)
		testing.expect_value(t, clicks.n, 0)
		disabled_build(&gui, th, c.kind, c.id, &lines, c.fg, true, false, .Paint, &paints)
		testing.expect(t, paints.n > 0, "paint hook preserved while disabled")
		disabled_build(&gui, th, c.kind, c.id, &lines, c.fg, true, false, .Event, &events)
		disabled_expect_tree(t, &gui, box_id)
		disabled_probe(t, &gui, box_id, row0_id)
		testing.expect_value(t, events.n, 0)
		disabled_build(&gui, th, c.kind, c.id, &lines, c.fg, false, false, .Event, &events)
		click(&gui, row0_id)
		testing.expect_value(t, bf.focused(&gui), row0_id)
		if c.kind == .Paragraph {
			for k in ([]input.Key{.A, .C}) do key(&gui, k, ctrl = true)
			key(&gui, .F1)
			testing.expect_value(t, clip.value, "copy me")
			area_clip_set(&clip, "blocked")
		} else {
			key(&gui, .End)
			type(&gui, "!")
			key(&gui, .F1)
			testing.expect(t, strings.has_suffix(edit.value(&lines[0]), "!"))
			key(&gui, .Enter)
		}
		testing.expect(t, events.n > 0, "caller on_event preserved when enabled")
		nlines := len(lines)
		events.n = 0
		for pair in ([][2]bool{{true, false}, {false, true}}) {
			disabled_build(&gui, th, c.kind, c.id, &lines, c.fg, pair[0], pair[1], .Event, &events)
			testing.expect_value(t, bf.focused(&gui), u64(0))
			disabled_expect_tree(t, &gui, box_id)
			disabled_probe(t, &gui, box_id, row0_id)
			testing.expect(t, len(lines) == nlines && events.n == 0)
			if c.kind == .Paragraph do testing.expect_value(t, clip.value, "blocked")
		}
		disabled_build(&gui, th, c.kind, c.id, &lines, c.fg, false, false, .Event, &events)
		click(&gui, row0_id)
		switch c.kind {
		case .Paragraph:
			for k in ([]input.Key{.A, .C}) do key(&gui, k, ctrl = true)
			testing.expect_value(t, clip.value, "copy me")
		case .Editor:
			key(&gui, .Z, ctrl = true)
			testing.expect(t, len(lines) == 1 && edit.value(&lines[0]) == "let x = 1!")
		case .Area:
			key(&gui, .End)
			type(&gui, "?")
			testing.expect(t, strings.has_suffix(edit.value(&lines[0]), "?"))
		}
		delete(clip.value)
		destroy_lines(&lines)
		bf.destroy(&gui)
	}
}

@(test)
code_editor_glyph_click_uses_resolved_font_size :: proc(t: ^testing.T) {
	default_th := core.dark_theme()
	inh_th := default_th
	inh_th.font.body, inh_th.colors.text = 0, {}
	explicit := bf.Style{font_size = 24, fg = {0.9, 0.7, 0.2, 1}, bold = true, mono = true}
	Case :: struct {
		id: u64,
		th: core.Theme,
		pfs: f32,
		pfg: bf.Color,
		st: bf.Style,
		wfs: f32,
		wfg: bf.Color,
	}
	cases := []Case{
		{41, default_th, 0, {}, {}, default_th.font.body, default_th.colors.text},
		{42, default_th, 0, {}, explicit, 24, explicit.fg},
		{43, inh_th, 20, {0.3, 0.8, 0.9, 1}, {}, 20, {0.3, 0.8, 0.9, 1}},
	}
	build :: proc(gui: ^bf.UI, c: Case, lines: ^[dynamic]edit.Edit) {
		p := test_page(gui)
		if c.pfs > 0 || c.pfg != {} do p = bf.div(p, {align = .Stretch, font_size = c.pfs, fg = c.pfg})
		code_editor(p, c.th, c.id, lines, {style = c.st})
		bf.finish(gui)
	}
	for c in cases {
		gui := test_ui(t)
		lines := init_lines(t, "abcdef")
		build(&gui, c, &lines)
		body := gui.items[gui.indices[bf.sub(c.id, core.Part.Body)]].style
		gs, _, has_g := find_item(&gui, "1")
		ts, r, has_t := find_item(&gui, "abcdef")
		testing.expect(t, body.font_size == c.wfs && body.fg == c.wfg)
		testing.expect(t, has_g && gs.font_size == c.wfs && gs.mono == c.st.mono && gs.bold == c.st.bold)
		if testing.expect(t, has_t && ts.font_size == c.wfs && ts.fg == c.wfg) {
			pw, _ := bft.measure(&gui.font, "ab", c.wfs, c.st.bold, c.st.mono)
			gw, _ := bft.measure(&gui.font, "c", c.wfs, c.st.bold, c.st.mono)
			click_at(&gui, r.x + pw + gw * 0.25, r.y + r.h * 0.5)
			type(&gui, "Z")
			build(&gui, c, &lines)
			testing.expect_value(t, edit.value(&lines[0]), "abZcdef")
		}
		destroy_lines(&lines)
		bf.destroy(&gui)
	}
}
