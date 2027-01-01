package core

import bf "shared:bifrost"

// The width of a flex child: near zero, so siblings share the room by their grow factors.
FLEX_BASIS :: f32(0.001)

// A row of controls, centered, with the small gap.
row :: proc(parent: bf.Element, th: Theme, style := bf.Style{}) -> bf.Element {
	return bf.div(parent, style_merge({direction = .Row, align = .Center, gap = th.space.sm}, style))
}

// A column that shares the width left over with its siblings.
column :: proc(parent: bf.Element, th: Theme, style := bf.Style{}) -> bf.Element {
	return bf.div(parent, style_merge({
		direction = .Column, align = .Stretch, gap = th.space.lg, width = FLEX_BASIS, grow = 1, shrink = 1,
	}, style))
}

// Empty room that takes what is left over.
spacer :: proc(parent: bf.Element, style := bf.Style{}) -> bf.Element {
	return bf.div(parent, style_merge({grow = 1}, style))
}

// A stretched child that takes the room left over and clips what overflows.
fill :: proc(parent: bf.Element, style := bf.Style{}) -> bf.Element {
	return bf.div(parent, style_merge({align = .Stretch, grow = 1, shrink = 1, clip = true}, style))
}

// Fill, border and ink of a soft tinted chip in a tone.
tone_soft :: proc(th: Theme, tone: Tone) -> (fill, border, ink: bf.Color) {
	c := th.colors
	if tone == .Neutral do return c.raised, c.outline, c.muted
	ink = tone_color(th, tone)
	return mix(c.surface, ink, 0.16), mix(c.surface, ink, 0.45), ink
}
