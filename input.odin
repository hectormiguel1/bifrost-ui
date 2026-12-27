package ui

import bf "bifrost:."
import "bifrost:edit"
import bft "bifrost:text"
import "core:fmt"
import "core:strconv"

Field :: struct {
	label, placeholder, hint: string,
	tone:  Tone, // Neutral is the plain look; any other colors the border and the hint
	icon:  Icon, // leading mark
	clear: bool, // a button that empties the text while there is some
	style: bf.Style, // of the box: colors, border, radius, size, mono, disabled, on_event and user
}

Field_Parts :: struct {
	box, field, prefix, suffix: bf.Element,
}

@(private) Field_Ctx :: struct {
	ui:     ^bf.UI,
	id:     u64,
	editor: ^edit.Edit,
}

// One line of editable text in a box. The caller owns the editor, which is the value. prefix and
// suffix are slots inside the box, either side of the text.
text_field :: proc(parent: bf.Element, th: Theme, id: u64, editor: ^edit.Edit, o := Field{}) -> (p: Field_Parts) {
	ui, c, sm := parent.ui, th.colors, th.space.sm
	host := parent
	if o.label != "" || o.hint != "" {
		host = bf.div(parent, {align = .Stretch, gap = th.space.xs, grow = o.style.grow, shrink = o.style.shrink})
		if o.label != "" do bf.label(host, o.label, {fg = c.muted, font_size = th.font.caption})
	}
	// The box shows the focus, one frame after it moves.
	ink := c.accent if bf.focused(ui) == id else c.outline
	if o.tone != .Neutral do ink = tone_color(th, o.tone)
	box := style_merge({
		direction = .Row, align = .Stretch, height = control_height(th), padding = bf.xy(th.space.md, 0), clip = true,
		bg = c.inset, fg = c.text, border = ink, border_width = 1, radius = th.radii.medium, font_size = th.font.body,
	}, o.style)
	inner := bf.Style{
		grow = 1, shrink = 1, width = 1, padding = bf.xy(sm, 0), bg = CLEAR, focus = CLEAR,
		mono = box.mono, bold = box.bold, aux_buttons = box.aux_buttons, on_event = box.on_event, on_click = box.on_click, user = box.user,
	}
	off := box.disabled
	box.on_event, box.on_click, box.aux_buttons = nil, nil, false // user stays for a caller's paint
	if off {
		// The box stands in for the field, so a press on it still stops here, and no edit can reach the text.
		box.id = id
		inert_disabled(&box)
	}
	p.box = bf.div(host, box)
	p.prefix = bf.div(p.box, {direction = .Row, align = .Center})
	if o.icon != .None do icon(p.prefix, o.icon, c.muted)
	// The placeholder lies under the field: the cell's negative gap pulls the field back over it.
	under: f32
	if o.placeholder != "" && len(editor.bytes) == 0 {
		under, _ = bft.measure(&ui.font, o.placeholder, box.font_size, mono = box.mono)
		under += 2 * sm
	}
	cell := bf.div(p.box, {direction = .Row, align = .Stretch, grow = 1, shrink = 1, gap = -under, clip = true})
	if under > 0 do bf.label(cell, o.placeholder, {width = under, padding = bf.xy(sm, 0), fg = c.muted, mono = box.mono})
	if off {
		p.field = bf.label(cell, edit.value(editor), {padding = bf.xy(sm, 0), mono = box.mono, bold = box.bold})
	} else {
		p.field = bf.field(cell, id, editor, inner)
	}
	if o.clear && len(editor.bytes) > 0 {
		x := bf.frame_new(ui, Field_Ctx)
		x^ = {ui, id, editor}
		slot := bf.div(p.box, {direction = .Row, align = .Center})
		s := icon_btn_style(th, 20)
		s.disabled = off
		s.user, s.on_click = x, proc(user: rawptr, _: u64) {
			f := cast(^Field_Ctx)user
			edit_set(f.editor, "")
			bf.focus(f.ui, f.id)
		}
		button_from(slot, bf.sub(id, Part.Clear), "", s, .Close)
	}
	p.suffix = bf.div(p.box, {direction = .Row, align = .Center})
	if o.hint != "" do bf.label(host, o.hint, {fg = tone_color(th, o.tone), font_size = th.font.caption})
	return
}

// Replaces the editor's text. The selection goes, and the text is the new one.
@(private) edit_set :: proc(e: ^edit.Edit, text: string) {
	edit.select_all(e)
	edit.insert(e, text)
}

// A text field with a search mark and a clear button.
search_bar :: proc(
	parent: bf.Element, th: Theme, id: u64, editor: ^edit.Edit,
	placeholder := "Search", style := bf.Style{},
) -> Field_Parts {
	return text_field(parent, th, id, editor, {placeholder = placeholder, icon = .Search, clear = true, style = style})
}

@(private) Area :: struct {
	want: int, // line to focus after a split or join, plus one
}

@(private) Area_Ctx :: struct {
	ui:    ^bf.UI,
	id:    u64,
	lines: ^[dynamic]edit.Edit,
	st:    ^Area,
}

// Lines of text, one editor each. Enter splits a line, Backspace at its start joins it to the one
// above, Up and Down move between lines. The caller owns lines and frees each with edit.destroy.
// shortcut: no selection across lines, no soft wrap, and a paste holding line breaks is refused;
// lift this when Bifröst has a multi-line editor.
text_area :: proc(parent: bf.Element, th: Theme, id: u64, lines: ^[dynamic]edit.Edit, style := bf.Style{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	st, _ := bf.keep(ui, id, Area)
	if len(lines) == 0 do append(lines, edit.Edit{})
	x := bf.frame_new(ui, Area_Ctx)
	x^ = {ui, id, lines, st}
	if st.want > 0 {
		ui.state.focused = bf.sub(id, Part.Row, u64(st.want - 1)) // Built below.
		st.want = 0
	}
	area := style_merge({
		padding = bf.all(th.space.sm), bg = c.inset, border = c.outline, border_width = 1, radius = th.radii.medium,
	}, style)
	off := area.disabled
	if off do inert_disabled(&area)
	box := scroll_view(parent, th, bf.sub(id, Part.Body), area)
	for &line, i in lines {
		// Disabled, the lines are labels, as text_field shows them; a field would be editable.
		if off {
			bf.label(box, edit.value(&line), {padding = bf.xy(th.space.sm, 1), mono = style.mono})
			continue
		}
		bf.field(box, bf.sub(id, Part.Row, u64(i)), &line, {
			padding = bf.xy(th.space.sm, 1), bg = CLEAR, focus = CLEAR, mono = style.mono, on_event = area_event, user = x,
		})
	}
	return box
}

@(private) area_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	if ev.kind != .Key_Down do return false
	x := cast(^Area_Ctx)user
	lines := x.lines
	i := 0
	for i < len(lines) && bf.sub(x.id, Part.Row, u64(i)) != id do i += 1
	if i == len(lines) do return false
	e := &lines[i]
	#partial switch ev.key {
	case .Enter:
		edit.normalize(e)
		hi := max(e.cursor, e.anchor) // normalized above, so this is the selection's end
		tail, err := edit.init(edit.value(e)[hi:], lines.allocator) // the text after any selection
		if err != nil do return true
		// The new line's room is taken before the line is cut, so an out of memory leaves the text where it was.
		if reserve(lines, len(lines) + 1) != nil {
			edit.destroy(&tail)
			return true
		}
		e = &lines[i] // reserve may have moved the array
		edit.insert(e, "") // Drops a selection first.
		e.anchor = len(e.bytes)
		edit.insert(e, "")
		tail.cursor, tail.anchor = 0, 0
		inject_at(lines, i + 1, tail)
		x.st.want = i + 2
	case .Backspace:
		edit.normalize(e)
		if i == 0 || e.cursor != 0 || e.anchor != 0 do return false
		above := &lines[i - 1]
		at := len(above.bytes)
		edit.end(above)
		if !edit.insert(above, edit.value(e)) do return true // out of memory: both lines stay
		above.cursor, above.anchor = at, at
		edit.destroy(e)
		ordered_remove(lines, i)
		x.st.want = i
	case .Up, .Down:
		j := i + (1 if ev.key == .Down else -1)
		if j >= 0 && j < len(lines) {
			lines[j].cursor = min(e.cursor, len(lines[j].bytes))
			lines[j].anchor = lines[j].cursor
			bf.focus(x.ui, bf.sub(x.id, Part.Row, u64(j)))
		}
		return true
	case: return false
	}
	// The fields of the finished tree point into the old array.
	bf.invalidate(x.ui)
	return true
}

Stepper :: struct {
	min, max:  f64,  // both zero is unbounded
	step:      f64,  // 0 is 1
	precision: int,  // decimals shown
	plain:     bool, // no minus and plus buttons
	tag:       string, // a short label inside the box, such as an axis name
	tone:      Tone, // of the tag
	on:        proc(user: rawptr, id: u64), // after the value changes
	user:      rawptr,
	style:     bf.Style,
}

@(private) Number :: struct {
	text:  edit.Edit,
	shown: f64,
}

@(private) Number_Ctx :: struct {
	ui:    ^bf.UI,
	id:    u64,
	n:     ^Number,
	value: ^f64,
	o:     Stepper,
}

// A number that can be typed, stepped with Up and Down or the two buttons, and is held inside its
// bounds. Typed text takes effect on Enter or when the field loses the focus. Text that is not a
// number, NaN and infinities leave the value as it was.
number_stepper :: proc(parent: bf.Element, th: Theme, id: u64, value: ^f64, o := Stepper{}) -> bf.Element {
	ui := parent.ui
	n, created := bf.keep(ui, id, Number, proc(state: rawptr) {edit.destroy(&(cast(^Number)state).text)})
	if created do n.text.bytes.allocator = ui.allocator // retained state lives on the UI's allocator
	x := bf.frame_new(ui, Number_Ctx)
	x^ = {ui, id, n, value, o}
	value^ = number_sane(o, value^, 0)
	if created || (bf.focused(ui) != id && n.shown != value^) do number_show(x)
	style := o.style
	style.aux_buttons = true // delivers .Blur
	hook(ui, &style, x, on_event = number_event)
	parts := text_field(parent, th, id, &n.text, {style = style})
	if o.tag != "" {
		bf.label(parts.prefix, o.tag, {fg = tone_color(th, o.tone), bold = true, font_size = th.font.caption})
	}
	if !o.plain {
		s := icon_btn_style(th, 20)
		s.user, s.disabled = x, o.style.disabled
		s.on_click = proc(user: rawptr, _: u64) {number_step(cast(^Number_Ctx)user, -1)}
		button_from(parts.suffix, bf.sub(id, Part.Less), "", s, .Minus)
		s.on_click = proc(user: rawptr, _: u64) {number_step(cast(^Number_Ctx)user, 1)}
		button_from(parts.suffix, bf.sub(id, Part.More), "", s, .Plus)
	}
	return parts.box
}

// One-sided infinite bounds still clamp. NaN, inverted bounds, same-sign infinities and {0, 0} leave the value unbounded.
@(private) number_sane :: proc(o: Stepper, v, old: f64) -> f64 {
	r := v if finite(v) else old
	bounded := o.min <= o.max && (o.min != 0 || o.max != 0) &&
		(finite(o.min) || o.min < 0) && (finite(o.max) || o.max > 0)
	return clamp(r, o.min, o.max) if bounded else r
}

@(private) number_show :: proc(x: ^Number_Ctx) {
	buf: [400]u8 // every finite f64 at a field's precision fits, so a large value is never cut short
	edit_set(&x.n.text, fmt.bprintf(buf[:], "%.*f", max(x.o.precision, 0), x.value^))
	x.n.shown = x.value^
}

// The typed text if it is a number, else the value, moved by delta steps.
@(private) number_step :: proc(x: ^Number_Ctx, delta: f64) {
	typed, ok := strconv.parse_f64(edit.value(&x.n.text))
	step := x.o.step if x.o.step > 0 && finite(x.o.step) else 1
	next := number_sane(x.o, (typed if ok else x.value^) + delta * step, x.value^)
	changed := next != x.value^
	x.value^ = next
	number_show(x)
	if changed && x.o.on != nil do x.o.on(x.o.user, x.id)
}

@(private) number_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	x := cast(^Number_Ctx)user
	if ev.kind == .Blur do number_step(x, 0)
	if ev.kind != .Key_Down do return false
	#partial switch ev.key {
	case .Up:    number_step(x, 1)
	case .Down:  number_step(x, -1)
	case .Enter: number_step(x, 0)
	case: return false
	}
	return true
}

// A label and one plain number field per value, tagged X, Y, Z, W.
vec_row :: proc(
	parent: bf.Element, th: Theme, id: u64, label: string, values: []f64,
	o := Stepper{}, label_width: f32 = 72,
) -> bf.Element {
	row := bf.div(parent, {direction = .Row, align = .Center, gap = th.space.sm})
	bf.label(row, label, {width = label_width, shrink = 1, clip = true, fg = th.colors.muted, font_size = th.font.caption})
	tags := [4]string{"X", "Y", "Z", "W"}
	tones := [4]Tone{.Danger, .Success, .Info, .Warning}
	item := o
	item.plain, item.style = true, style_merge({grow = 1, shrink = 1, width = 24}, o.style)
	for &v, i in values {
		item.tag, item.tone = o.tag, o.tone // a component past the four keeps the caller's tag
		if i < len(tags) do item.tag, item.tone = tags[i], tones[i]
		number_stepper(row, th, bf.sub(id, Part.Item, u64(i)), &v, item)
	}
	return row
}

Prop :: struct {
	dirty:      bool,
	tone:       Tone,       // colors the value
	id:         u64,        // the field's id, with editor
	editor:     ^edit.Edit, // makes the value editable
	name_width: f32,        // 0 is 120
	style:      bf.Style,   // of the value
}

// An inspector row: a dot when dirty, the name, then the value as text or as a field. Returns the
// value's slot, so any other control can go there in place of a value.
prop_row :: proc(parent: bf.Element, th: Theme, name, value: string, o := Prop{}) -> bf.Element {
	c := th.colors
	row := bf.div(parent, {
		direction = .Row, align = .Center, min_height = row_height(th), gap = th.space.md,
		padding = bf.xy(th.space.md, 0), fg = c.text, font_size = th.font.body,
	})
	mark := bf.div(row, {width = 8, height = 8})
	if o.dirty do icon(mark, .Dot, c.warning, 8)
	bf.label(row, name, {width = o.name_width if o.name_width > 0 else 120, shrink = 1, clip = true, fg = c.muted})
	slot := bf.div(row, {direction = .Row, align = .Center, grow = 1, shrink = 1, gap = th.space.sm, clip = true})
	if o.editor != nil {
		text_field(slot, th, o.id, o.editor, {
			tone = o.tone, style = style_merge({grow = 1, shrink = 1, height = row_height(th) - 4}, o.style),
		})
	} else if value != "" {
		ink := c.text if o.tone == .Neutral else tone_color(th, o.tone)
		bf.label(slot, value, style_merge({grow = 1, shrink = 1, clip = true, fg = ink}, o.style))
	}
	return slot
}

// An editable path and a Browse button. on_browse opens the caller's picker and writes the editor.
path_row :: proc(
	parent: bf.Element, th: Theme, id: u64, editor: ^edit.Edit,
	on_browse: proc(user: rawptr, id: u64), user: rawptr = nil, o := Field{},
) -> bf.Element {
	row := bf.div(parent, {direction = .Row, align = .End, gap = th.space.md})
	f := o
	f.style = style_merge({grow = 1, shrink = 1, mono = true}, o.style)
	text_field(row, th, id, editor, f)
	if on_browse != nil {
		button(row, th, bf.sub(id, Part.Browse), "Browse", .Flat, {on_click = on_browse, user = user, disabled = o.style.disabled})
	}
	return row
}

// The clickable row shared by checkbox, radio and toggle_switch.
@(private) option_row :: proc(
	parent: bf.Element, th: Theme, id: u64, style: bf.Style,
	flag: ^bool = nil, pick: ^int = nil, index := 0,
) -> (row: bf.Element, dim: f32) {
	c := th.colors
	s := style_merge({
		direction = .Row, align = .Center, gap = th.space.md, height = control_height(th), padding = bf.xy(th.space.sm, 0),
		radius = th.radii.small, fg = c.text, font_size = th.font.body, hover = c.hover, focus = c.accent,
	}, style)
	s.id, s.focusable = id, true
	bind(parent.ui, &s, id, flag, pick, index)
	// The marks are not Bifröst's, so they fade here, by the same amount as the row.
	dim = 0.5 if s.disabled else 1
	if s.disabled do inert_disabled(&s)
	return bf.div(parent, s), dim
}

// Flips value when clicked, then runs style.on_click.
checkbox :: proc(parent: bf.Element, th: Theme, id: u64, text: string, value: ^bool, style := bf.Style{}) -> bf.Element {
	c := th.colors
	row, dim := option_row(parent, th, id, style, flag = value)
	box := bf.div(row, {
		width = 16, height = 16, radius = th.radii.small, border_width = 1,
		border = fade(c.accent if value^ else c.outline, dim), bg = fade(c.accent, dim) if value^ else bf.Color{},
	})
	if value^ do icon(box, .Check, fade(c.on_accent, dim))
	if text != "" do bf.label(row, text)
	return row
}

// One of a group that shares selected. A click stores index, then runs style.on_click.
radio :: proc(
	parent: bf.Element, th: Theme, id: u64, text: string, selected: ^int, index: int, style := bf.Style{},
) -> bf.Element {
	c := th.colors
	on := selected^ == index
	row, dim := option_row(parent, th, id, style, pick = selected, index = index)
	ring := bf.div(row, {width = 16, height = 16, radius = 8, border_width = 1, border = fade(c.accent if on else c.outline, dim)})
	if on do icon(ring, .Dot, fade(c.accent, dim))
	if text != "" do bf.label(row, text)
	return row
}

// Flips value when clicked, then runs style.on_click.
toggle_switch :: proc(parent: bf.Element, th: Theme, id: u64, text: string, value: ^bool, style := bf.Style{}) -> bf.Element {
	c := th.colors
	row, dim := option_row(parent, th, id, style, flag = value)
	track := bf.div(row, {
		direction = .Row, align = .Center, justify = .End if value^ else .Start, width = 32, height = 18, radius = 9,
		padding = bf.xy(2, 0), bg = fade(c.accent if value^ else c.outline, dim),
	})
	bf.div(track, {width = 14, height = 14, radius = 7, bg = fade(c.on_accent if value^ else c.text, dim)})
	if text != "" do bf.label(row, text)
	return row
}
