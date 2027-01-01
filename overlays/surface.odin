package overlays

import bf "shared:bifrost"
import bft "shared:bifrost/text"
import "core:math"
import "../controls"
import "../core"

// A themed container: surface fill, text color and body font.
surface :: proc(parent: bf.Element, th: core.Theme, style := bf.Style{}) -> bf.Element {
	c := th.colors
	return bf.div(parent, core.style_merge({align = .Stretch, bg = c.surface, fg = c.text, font_size = th.font.body}, style))
}

// A bordered, padded surface.
card :: proc(parent: bf.Element, th: core.Theme, style := bf.Style{}) -> bf.Element {
	return surface(parent, th, core.style_merge({
		border = th.colors.divider, border_width = 1, radius = th.radii.large,
		padding = bf.all(th.space.lg), gap = th.space.md,
	}, style))
}

@(private)
shell :: proc(parent: bf.Element, th: core.Theme, id: u64, style: bf.Style, solid, keys: bool) -> bf.Element {
	c := th.colors
	base := bf.Style{
		align = .Stretch, bg = c.glass, fg = c.text, font_size = th.font.body, backdrop_blur = th.blur,
		border = c.outline, border_width = 1, radius = th.radii.medium, clip = true,
	}
	if solid do base.bg, base.backdrop_blur = c.surface, 0
	s := core.style_merge(base, style)
	s.id = id
	core.hook(parent.ui, &s, nil, on_event = shield_keys if keys else shield)
	return bf.div(parent, s)
}

// A translucent container that blurs the image behind it. It keeps the pointer and the wheel from
// the view underneath, after any scrolling child has had the wheel. keys also keeps unmodified keys.
glass :: proc(parent: bf.Element, th: core.Theme, id: u64, style := bf.Style{}, keys := false) -> bf.Element {
	return shell(parent, th, id, style, false, keys)
}

shield :: proc(_: rawptr, _: u64, ev: bf.Event) -> bool {
	return ev.kind == .Move || ev.kind == .Down || ev.kind == .Up || ev.kind == .Scroll
}

shield_keys :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	plain := !ev.ctrl && !ev.alt && !ev.super
	return shield(user, id, ev) || (plain && (ev.kind == .Key_Down || ev.kind == .Key_Up))
}

Panel :: struct {
	subtitle, badge: string,
	tone:            core.Tone,  // of the badge
	collapsible:     bool,
	collapsed:       ^bool, // nil keeps the flag inside
	solid:           bool,  // an opaque surface in place of glass
	scroll:          bool,  // the body scrolls
	keys:            bool,  // as glass
	style:           bf.Style,
}

// A floating panel with a title bar, or without one when title is empty. Returns the body, the
// title bar's slot for the caller's controls, and whether the body is showing. A collapsed panel
// has no body and a panel without a title has no actions: both are zero elements.
panel :: proc(
	parent: bf.Element, th: core.Theme, id: u64, title: string, o := Panel{},
) -> (body, actions: bf.Element, open: bool) {
	ui, c := parent.ui, th.colors
	toggle := bf.sub(id, core.Part.Toggle)
	flag: ^bool
	if title != "" && o.collapsible do flag = core.kept_or(ui, toggle, o.collapsed, false)
	open = flag == nil || !flag^
	s := o.style
	if !open do s.height, s.min_height, s.grow = 0, 0, 0
	box := shell(parent, th, id, s, o.solid, o.keys)
	if title != "" {
		head := bf.div(box, {
			direction = .Row, align = .Center, gap = th.space.md, height = core.row_height(th) + 4,
			padding = {left = th.space.lg, right = th.space.sm},
		})
		bf.label(head, title, {bold = true, shrink = 1, clip = true})
		bf.label(head, o.subtitle, {grow = 1, shrink = 100, clip = true, fg = c.muted, font_size = th.font.caption})
		if o.badge != "" do pill(head, th, o.badge, o.tone)
		actions = bf.div(head, {direction = .Row, align = .Center, gap = th.space.sm})
		if flag != nil {
			t := controls.icon_btn_style(th, 22)
			core.bind(ui, &t, id, flag = flag)
			controls.button_from(head, toggle, "", t, .Down if open else .Right)
		}
		if open do bf.div(box, {height = 1, bg = c.divider})
	}
	if !open do return
	b := bf.Style{align = .Stretch, gap = th.space.md, padding = bf.all(th.space.lg), grow = 1, shrink = 1, clip = true}
	if o.scroll {
		b.id = bf.sub(id, core.Part.Body)
		b.scroll, _ = bf.keep(ui, b.id, bf.Scroll)
		core.with_bar(ui, &b, th.colors.muted)
	}
	return bf.div(box, b), actions, true
}

// A one pixel rule. A vertical rule needs a parent that stretches it, or a height in style.
divider :: proc(parent: bf.Element, th: core.Theme, vertical := false, style := bf.Style{}) -> bf.Element {
	base := bf.Style{bg = th.colors.divider, width = 1 if vertical else 0, height = 0 if vertical else 1}
	return bf.div(parent, core.style_merge(base, style))
}

// A small filled label, for counts and states.
badge :: proc(parent: bf.Element, th: core.Theme, text: string, tone := core.Tone.Accent, style := bf.Style{}) -> bf.Element {
	h := th.font.caption + 6
	return bf.label(parent, text, core.style_merge({
		height = h, min_width = h, radius = h / 2, padding = bf.xy(th.space.sm + 2, 0), text_align = .Center,
		bg = core.tone_color(th, tone), fg = th.colors.on_accent, font_size = th.font.caption, bold = true,
	}, style))
}

// A small tinted label with a border.
pill :: proc(parent: bf.Element, th: core.Theme, text: string, tone := core.Tone.Neutral, style := bf.Style{}) -> bf.Element {
	fill, border, ink := core.tone_soft(th, tone)
	h := th.font.caption + 8
	return bf.label(parent, text, core.style_merge({
		height = h, radius = h / 2, padding = bf.xy(th.space.md, 0), text_align = .Center,
		bg = fill, fg = ink, border = border, border_width = 1, font_size = th.font.caption,
	}, style))
}

// A one-line notice with a colored edge. Returns a slot for buttons.
status_banner :: proc(parent: bf.Element, th: core.Theme, tone: core.Tone, message: string, style := bf.Style{}) -> bf.Element {
	fill, border, ink := core.tone_soft(th, tone)
	strip := bf.div(parent, core.style_merge({
		direction = .Row, align = .Stretch, gap = th.space.md, min_height = core.control_height(th) + 2,
		padding = {right = th.space.sm}, bg = fill, fg = th.colors.text, font_size = th.font.body,
		border = border, border_width = 1, radius = th.radii.small, clip = true,
	}, style))
	bf.div(strip, {width = 3, bg = ink, radius = 1.5})
	bf.label(strip, message, {grow = 1, shrink = 1, clip = true})
	return bf.div(strip, {direction = .Row, align = .Center, gap = th.space.sm})
}

// A centered title and detail for a view with nothing in it. Returns a slot for buttons.
empty_state :: proc(parent: bf.Element, th: core.Theme, title: string, detail := "", style := bf.Style{}) -> bf.Element {
	box := bf.div(parent, core.style_merge({
		align = .Center, justify = .Center, grow = 1, shrink = 1, gap = th.space.sm, padding = bf.all(th.space.xl),
		clip = true, fg = th.colors.text, font_size = th.font.body,
	}, style))
	bf.label(box, title, {bold = true, font_size = th.font.title})
	if detail != "" do bf.label(box, detail, {fg = th.colors.muted})
	return bf.div(box, {direction = .Row, align = .Center, gap = th.space.md, padding = {top = th.space.md}})
}

// A bar filled to fraction, clamped to 0..1. Not a number shows it empty.
progress_bar :: proc(
	parent: bf.Element, th: core.Theme, fraction: f32, tone := core.Tone.Accent, style := bf.Style{},
) -> bf.Element {
	f := clamp(fraction, 0, 1) if fraction == fraction else 0
	s := core.style_merge({direction = .Row, align = .Stretch, height = 6, radius = 3, bg = th.colors.inset, clip = true}, style)
	track := bf.div(parent, s)
	// Two near-zero bases split the width by their grow factors, so no width is needed at build.
	// The fill takes the track's radius, so its ends round like the track's.
	bf.div(track, {width = core.FLEX_BASIS, grow = f * 1000, bg = core.tone_color(th, tone), radius = s.radius})
	bf.div(track, {width = core.FLEX_BASIS, grow = (1 - f) * 1000})
	return track
}

@(private) Spin :: struct {
	phase: f32,
	color: bf.Color,
}

// Eight dots, the brightest at phase turns around the ring. The library holds no clock: pass a
// phase that grows with time.
spinner :: proc(parent: bf.Element, th: core.Theme, phase: f32, size: f32 = 20, tone := core.Tone.Accent, style := bf.Style{}) -> bf.Element {
	s := bf.frame_new(parent.ui, Spin)
	s^ = {phase if core.finite(f64(phase)) else 0, core.tone_color(th, tone)}
	out := core.style_merge({width = size, height = size, min_width = size}, style)
	core.hook(parent.ui, &out, s, paint = spin_paint) // the caller's user and paint stay the caller's
	return bf.div(parent, out)
}

// Unit circle at the eight steps, so a frame needs no sin or cos.
@(private, rodata)
SPIN_DIR := [8][2]f32{
	{1, 0}, {0.70710678, 0.70710678}, {0, 1}, {-0.70710678, 0.70710678},
	{-1, 0}, {-0.70710678, -0.70710678}, {0, -1}, {0.70710678, -0.70710678},
}

@(private) spin_paint :: proc(c: bf.Canvas, user: rawptr) {
	spin := cast(^Spin)user
	r := min(c.bounds.w, c.bounds.h) / 2
	if r <= 0 do return // nothing to draw in a zero box
	dot := r / 3
	for i in 0 ..< 8 {
		age := spin.phase - f32(i) / 8
		age -= math.floor(age)
		dir := SPIN_DIR[i]
		x, y := r + (r - dot) * dir[0], r + (r - dot) * dir[1]
		bf.quad(c, {x - dot / 2, y - dot / 2, dot, dot}, core.fade(spin.color, 1 - 0.85 * age), dot / 2)
	}
}

// Hover comes from the last finished frame. Follow the current parent chain
// so an interactive child can also show the container's hint.
tooltip_hovered :: proc(ui: ^bf.UI, id: u64) -> bool {
	hover := bf.hovered(ui)
	if hover == 0 do return false
	if hover == id do return true
	i, ok := ui.indices[hover]
	if !ok do return false
	for i = ui.nodes[i].parent; i >= 0; i = ui.nodes[i].parent {
		if ui.items[i].style.id == id do return true
	}
	return false
}

// Text beside the pointer while this element or a descendant is hovered.
tooltip :: proc(ui: ^bf.UI, th: core.Theme, id: u64, text: string, style := bf.Style{}) {
	if text == "" || !tooltip_hovered(ui, id) do return
	c := th.colors
	// Merged first, so a caller's font size or padding is what gets measured and fits.
	s := core.style_merge({
		padding = bf.xy(th.space.md, th.space.sm), clip = true, font_size = th.font.caption,
		bg = c.raised, fg = c.text, border = c.outline, border_width = 1, radius = th.radii.small,
	}, style)
	w, h := bft.measure(&ui.font, text, s.font_size, s.bold, s.mono)
	pad := s.padding
	b := anchor_place({ui.state.x, ui.state.y, 0, 20}, ui.viewport, w + pad.left + pad.right, h + pad.top + pad.bottom)
	root := layer(ui, {padding = {left = b.x, top = b.y}})
	if s.width == 0 do s.width = b.w
	if s.height == 0 do s.height = b.h
	bf.label(root, text, s)
}

// A scrolling column. scroll nil keeps the position inside.
scroll_view :: proc(parent: bf.Element, th: core.Theme, id: u64, style := bf.Style{}, scroll: ^bf.Scroll = nil) -> bf.Element {
	s := core.style_merge({align = .Stretch, grow = 1, shrink = 1, fg = th.colors.text, font_size = th.font.body}, style)
	s.id, s.clip, s.scroll = id, true, core.kept_or(parent.ui, id, scroll, bf.Scroll{})
	core.with_bar(parent.ui, &s, th.colors.muted)
	return bf.div(parent, s)
}
