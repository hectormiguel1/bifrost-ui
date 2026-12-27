package ui

import bf "bifrost:."

Icon :: enum {None, Check, Close, Plus, Minus, Dot, Up, Down, Left, Right, Search}

Chip_Kind :: enum {Action, Filter, Choice}

// Up to two strokes per icon on a 16 unit grid: x0, y0, x1, y1.
@(private, rodata) ICON_STROKES := [Icon][2][4]f32{
	.None   = {},
	.Check  = {{3, 8, 6, 11}, {6, 11, 13, 4}},
	.Close  = {{4, 4, 12, 12}, {12, 4, 4, 12}},
	.Plus   = {{8, 3, 8, 13}, {3, 8, 13, 8}},
	.Minus  = {{3, 8, 13, 8}, {}},
	.Dot    = {},
	.Up     = {{4, 10, 8, 6}, {8, 6, 12, 10}},
	.Down   = {{4, 6, 8, 10}, {8, 10, 12, 6}},
	.Left   = {{10, 4, 6, 8}, {6, 8, 10, 12}},
	.Right  = {{6, 4, 10, 8}, {10, 8, 6, 12}},
	.Search = {{10, 10, 13, 13}, {}},
}

@(private) Glyph :: struct {
	icon:  Icon,
	color: bf.Color,
}

// A square mark drawn with quads, so it needs no icon font.
// The caller's user and paint are the caller's: hook keeps them apart from the glyph.
icon :: proc(parent: bf.Element, kind: Icon, color: bf.Color, size: f32 = 16, style := bf.Style{}) -> bf.Element {
	g := bf.frame_new(parent.ui, Glyph)
	g^ = {kind, color}
	s := bf.Style{width = size, height = size, min_width = size}
	style_apply(&s, style)
	hook(parent.ui, &s, g, paint = icon_paint)
	return bf.div(parent, s)
}

@(private) icon_paint :: proc(c: bf.Canvas, user: rawptr) {
	g := cast(^Glyph)user
	if int(g.icon) < 0 || int(g.icon) >= len(Icon) do return // a bad value draws nothing, not past ICON_STROKES
	u := min(c.bounds.w, c.bounds.h) / 16
	ox, oy := (c.bounds.w - 16 * u) / 2, (c.bounds.h - 16 * u) / 2
	#partial switch g.icon {
	case .Dot:    bf.quad(c, {ox + 5 * u, oy + 5 * u, 6 * u, 6 * u}, g.color, 3 * u)
	case .Search: bf.quad(c, {ox + 3 * u, oy + 3 * u, 8 * u, 8 * u}, {}, 4 * u, g.color, 1.5 * u)
	}
	for s in ICON_STROKES[g.icon] {
		if s[0] == s[2] && s[1] == s[3] do continue // no stroke
		// An axis-aligned stroke is one quad over its run: the squares it would stack cover exactly that.
		if s[0] == s[2] || s[1] == s[3] {
			x0, x1 := min(s[0], s[2]) - 1, max(s[0], s[2]) + 1
			y0, y1 := min(s[1], s[3]) - 1, max(s[1], s[3]) + 1
			bf.quad(c, {ox + x0 * u, oy + y0 * u, (x1 - x0) * u, (y1 - y0) * u}, g.color)
			continue
		}
		n := int(max(abs(s[2] - s[0]), abs(s[3] - s[1])))
		for i in 0 ..= n {
			t := f32(i) / f32(n)
			x, y := s[0] + (s[2] - s[0]) * t, s[1] + (s[3] - s[1]) * t
			bf.quad(c, {ox + (x - 1) * u, oy + (y - 1) * u, 2 * u, 2 * u}, g.color)
		}
	}
}

// The look of a button, for callers that style their own element the same way.
button_style :: proc(th: Theme, variant: Variant) -> bf.Style {
	s: bf.Style
	init_button_style(&s, th, variant)
	return s
}

// button_style in place, so a button builds its look without returning a copy.
@(private) init_button_style :: #force_inline proc(s: ^bf.Style, th: Theme, variant: Variant) {
	c := th.colors
	s^ = {
		direction = .Row, align = .Center, justify = .Center, text_align = .Center,
		height = control_height(th), padding = bf.xy(th.space.lg, 0), gap = th.space.md,
		radius = th.radii.medium, font_size = th.font.body,
		bg = c.raised, fg = c.text, hover = c.hover, pressed = c.pressed, focus = c.accent,
	}
	fill :: proc(s: ^bf.Style, bg, fg, canvas: bf.Color) {
		s.bg, s.fg, s.focus = bg, fg, fg
		s.hover, s.pressed = mix(bg, fg, 0.18), mix(bg, canvas, 0.25)
	}
	switch variant {
	case .Flat:
	case .Filled:   fill(s, c.accent, c.on_accent, c.canvas)
	case .Danger:   fill(s, c.danger, c.on_accent, c.canvas)
	case .Tonal:    fill(s, c.accent_soft, c.accent, c.canvas)
	case .Outlined: s.bg, s.border, s.border_width = {}, c.outline, 1
	case .Ghost:    s.bg = {}
	}
}

// One button for every variant. Nonzero fields of style replace the variant's: colors, border,
// radius, padding, size. Set style.on_click and style.user to react, style.disabled to switch it off.
button :: proc(
	parent: bf.Element, th: Theme, id: u64, text: string,
	variant := Variant.Flat, style := bf.Style{}, icon := Icon.None,
) -> bf.Element {
	s: bf.Style
	init_button_style(&s, th, variant)
	style_apply(&s, style)
	return button_at(parent, id, text, &s, icon)
}

@(private) button_from :: proc(
	parent: bf.Element, id: u64, text: string, style: bf.Style, kind := Icon.None,
) -> bf.Element {
	s := style
	return button_at(parent, id, text, &s, kind)
}

// button_from on a style the caller built in place, so no copy of it is made. It takes the style over.
@(private) button_at :: proc(
	parent: bf.Element, id: u64, text: string, s: ^bf.Style, kind: Icon,
) -> bf.Element {
	s.id, s.focusable = id, true
	if s.disabled do inert_disabled(s)
	if kind == .None do return bf.label(parent, text, s^)
	el := bf.div(parent, s^)
	icon(el, kind, s.fg, s.font_size + 2)
	if text != "" do bf.label(el, text)
	return el
}

flat_button :: proc(parent: bf.Element, th: Theme, id: u64, text: string, style := bf.Style{}) -> bf.Element {
	return button(parent, th, id, text, .Flat, style)
}

filled_button :: proc(parent: bf.Element, th: Theme, id: u64, text: string, style := bf.Style{}) -> bf.Element {
	return button(parent, th, id, text, .Filled, style)
}

tonal_button :: proc(parent: bf.Element, th: Theme, id: u64, text: string, style := bf.Style{}) -> bf.Element {
	return button(parent, th, id, text, .Tonal, style)
}

outlined_button :: proc(parent: bf.Element, th: Theme, id: u64, text: string, style := bf.Style{}) -> bf.Element {
	return button(parent, th, id, text, .Outlined, style)
}

// A square button holding one icon.
icon_button :: proc(
	parent: bf.Element, th: Theme, id: u64, kind: Icon,
	variant := Variant.Ghost, style := bf.Style{},
) -> bf.Element {
	base := icon_btn_style(th, control_height(th), variant)
	return button_from(parent, id, "", style_merge(base, style), kind)
}

// A square button's look at size, for the close and step marks of the other widgets.
@(private) icon_btn_style :: proc(th: Theme, size: f32, variant := Variant.Ghost) -> bf.Style {
	s := button_style(th, variant)
	s.width, s.min_width, s.height, s.padding = size, size, size, {}
	return s
}

// Flips on when clicked. The caller's style.on_click runs after the flip.
toggle_button :: proc(
	parent: bf.Element, th: Theme, id: u64, text: string, on: ^bool,
	style := bf.Style{}, icon := Icon.None,
) -> bf.Element {
	s := style_merge(button_style(th, .Tonal if on^ else .Outlined), style)
	bind(parent.ui, &s, id, flag = on)
	return button_from(parent, id, text, s, icon)
}

// One row of exclusive choices. A click stores the index in selected, then runs style.on_click.
// style sizes the group.
segmented_button :: proc(
	parent: bf.Element, th: Theme, id: u64, labels: []string, selected: ^int, style := bf.Style{},
) -> bf.Element {
	g := style_merge({direction = .Row, radius = th.radii.medium, border = th.colors.outline, border_width = 1, clip = true}, style)
	g.on_click = nil
	if g.disabled do inert_disabled(&g) // the segments below carry the flag
	group := widget_box(parent, id, g)
	for text, i in labels {
		s := button_style(th, .Tonal if i == selected^ else .Ghost)
		s.radius, s.grow, s.disabled = 0, 1, style.disabled
		s.on_click, s.user = style.on_click, style.user
		bind(parent.ui, &s, id, pick = selected, index = i)
		button_from(group, bf.sub(id, Part.Item, u64(i)), text, s)
	}
	return group
}

// The main action plus a chevron that opens a menu of items. A pick stores the index in picked and
// calls o.on. o.style styles the main button and carries its on_click.
split_button :: proc(
	parent: bf.Element, th: Theme, id: u64, text: string, items: []Option, picked: ^int,
	o := Menu{}, variant := Variant.Filled,
) -> bf.Element {
	ui := parent.ui
	anchor := trigger(ui, id)
	// The row's paint records its bounds, so a menu opened by its flag lands under the whole control.
	row := bf.div(parent, {direction = .Row, gap = 1, paint = anchor_paint, user = anchor})
	anchor.el = row
	base := button_style(th, variant)
	main := style_merge(base, o.style)
	button_from(row, id, text, main)
	side := base
	side.width, side.min_width, side.padding, side.disabled = side.height, side.height, {}, main.disabled
	side.on_click, side.user = anchor_open, anchor
	button_from(row, bf.sub(id, Part.Toggle), "", side, .Down)
	popup_list(ui, th, anchor.p, anchor.menu, items, picked, o) // trigger kept the state this frame
	return row
}

// A small rounded control. Filter and Choice flip on when clicked; Filter also shows a check.
chip :: proc(
	parent: bf.Element, th: Theme, id: u64, text: string,
	kind := Chip_Kind.Action, on: ^bool = nil, style := bf.Style{},
) -> bf.Element {
	c := th.colors
	h := control_height(th) - 6
	active := on != nil && on^
	base := button_style(th, .Tonal if active else .Outlined)
	base.height, base.radius, base.padding, base.font_size = h, h / 2, bf.xy(th.space.lg, 0), th.font.caption
	if active do base.border, base.border_width = c.accent, 1
	s := style_merge(base, style)
	if kind != .Action do bind(parent.ui, &s, id, flag = on)
	return button_from(parent, id, text, s, .Check if kind == .Filter && active else .None)
}

// A right-aligned row for buttons.
action_row :: proc(parent: bf.Element, th: Theme, style := bf.Style{}) -> bf.Element {
	return bf.div(parent, style_merge({direction = .Row, align = .Center, justify = .End, gap = th.space.md}, style))
}

// A surface-colored bar of controls.
toolbar :: proc(parent: bf.Element, th: Theme, style := bf.Style{}) -> bf.Element {
	return bf.div(parent, style_merge({
		direction = .Row, align = .Center, gap = th.space.sm, padding = bf.xy(th.space.md, th.space.sm),
		bg = th.colors.surface, fg = th.colors.text, font_size = th.font.body,
	}, style))
}
