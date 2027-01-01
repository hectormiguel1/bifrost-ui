package overlays

import bf "shared:bifrost"
import "../controls"
import "../core"

// Reserved: the library keeps the layer stack under this id.
LAYERS_ID :: u64(0xB1F0_0000_0000_0001)

Side :: enum {Center, Left, Right, Top, Bottom}

@(private) Layers :: struct {
	stack:   bf.Element,
	frame, grabbed: u64, // the overlay that took an unowned focus this frame
}

// Call once per frame on the element from bf.begin, before any other widget. Returns the page to
// build into. Dialogs, menus, tooltips and toasts go on layers above it, in the order they are built.
layers :: proc(root: bf.Element, style := bf.Style{}) -> bf.Element {
	ui := root.ui
	l, _ := bf.keep(ui, LAYERS_ID, Layers)
	// Each layer is one viewport high and the gap takes that height back, so every layer starts at the top.
	l.stack = bf.div(root, {width = ui.viewport.w, height = ui.viewport.h, gap = -ui.viewport.h})
	l.frame, l.grabbed = ui.frame_gen, 0
	return layer(ui, core.style_merge({align = .Stretch}, style))
}

// A viewport-sized layer above everything built so far. Without an id it lets the pointer through.
layer :: proc(ui: ^bf.UI, style := bf.Style{}) -> bf.Element {
	l := bf.kept(ui, LAYERS_ID, Layers)
	assert(l != nil && l.frame == ui.frame_gen, "ui.layers must wrap the root before an overlay is built")
	s := style
	s.width, s.height, s.grow, s.shrink = ui.viewport.w, ui.viewport.h, 0, 0
	return bf.div(l.stack, s)
}

// Gives an open overlay the focus when nothing has it. The one built last, on top, wins.
overlay_focus :: proc(ui: ^bf.UI, id: u64) {
	l := bf.kept(ui, LAYERS_ID, Layers)
	if l == nil do return // no layers this frame, so there is no grab to record
	if ui.state.focused == 0 || ui.state.focused == l.grabbed do ui.state.focused, l.grabbed = id, id
}

Sheet :: struct {
	side:   Side,
	size:   f32,  // width of a dialog or side sheet, height of a top or bottom sheet; 0 picks one
	sticky: bool, // Escape and a click outside do not close it
	style:  bf.Style, // of the card
}

@(private) Sheet_State :: struct {
	shown: bool,
	back:  u64, // focus to restore on close
}

@(private) Sheet_Ctx :: struct {
	ui:     ^bf.UI,
	id:     u64,
	open:   ^bool,
	st:     ^Sheet_State,
	sticky: bool,
}

// A card on its own layer over a scrim: the base of dialog, drawer, side_sheet and bottom_sheet.
// Build it every frame and fill the card only when visible.
// A raw disabled bf.div inside takes the press without bubbling, so the focus drops until the next rebuild returns it here.
sheet :: proc(ui: ^bf.UI, th: core.Theme, id: u64, open: ^bool, o := Sheet{}) -> (card: bf.Element, visible: bool) {
	col, vp, pad := th.colors, ui.viewport, th.space.xl
	root := bf.Style{bg = col.scrim, clip = true}
	base := bf.Style{
		align = .Stretch, shrink = 1, clip = true, bg = col.surface, fg = col.text, font_size = th.font.body,
		border = col.outline, border_width = 1, focus = col.outline,
	}
	switch o.side {
	case .Center:
		root.direction, root.align, root.justify, root.padding = .Row, .Center, .Center, bf.all(pad)
		base.width, base.max_height, base.radius = o.size if o.size > 0 else 480, max(vp.h - 2 * pad, 1), th.radii.large
	case .Left, .Right:
		root.direction, root.align, root.justify = .Row, .Stretch, .End if o.side == .Right else .Start
		base.width = o.size if o.size > 0 else 320
	case .Top, .Bottom:
		root.align, root.justify = .Stretch, .End if o.side == .Bottom else .Start
		base.height, base.max_height = o.size, vp.h
	}
	return layer_card(ui, id, open, root, core.style_merge(base, o.style), o.sticky)
}

// A card on a new layer styled as root. While open is set the card takes the focus, keeps Tab inside and
// closes on Escape or a press on the layer, unless sticky. However it closes, the focus goes back.
// Build it every frame and fill the card only when visible.
layer_card :: proc(
	ui: ^bf.UI, id: u64, open: ^bool, root, card: bf.Style, sticky := false,
) -> (el: bf.Element, visible: bool) {
	st, _ := bf.keep(ui, id, Sheet_State)
	if !open^ {
		if st.shown && bf.focused(ui) not_in ui.indices do ui.state.focused = st.back
		st.shown = false
		return
	}
	if !st.shown {
		st.shown, st.back = true, bf.focused(ui)
		ui.state.focused = id // The card is built below; finish drops a focus it cannot find.
	} else {
		overlay_focus(ui, id)
	}
	c := bf.frame_new(ui, Sheet_Ctx)
	c^ = {ui, id, open, st, sticky}
	under, s := root, card
	under.id, under.on_click, under.on_event, under.user = bf.sub(id, core.Part.Scrim), sheet_dismiss, sheet_event, c
	s.id, s.focusable = id, true
	core.hook(ui, &s, c, on_event = sheet_event)
	scrim := layer(ui, under)
	trap := bf.Style{focusable = true, on_event = sheet_trap, user = c}
	trap.id = bf.sub(id, core.Part.Trap)
	bf.div(scrim, trap)
	el = bf.div(scrim, s)
	trap.id = bf.sub(id, core.Part.Trap, 1)
	bf.div(scrim, trap)
	return el, true
}

@(private) sheet_close :: proc(c: ^Sheet_Ctx) {
	c.open^, c.st.shown = false, false
	if !bf.focus(c.ui, c.st.back) do bf.focus(c.ui, 0)
}

@(private) sheet_dismiss :: proc(user: rawptr, _: u64) {
	c := cast(^Sheet_Ctx)user
	if !c.sticky do sheet_close(c)
}

// On the card and the scrim. Escape reaches it from whatever inside had the focus.
@(private) sheet_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Sheet_Ctx)user
	// A press on something that cannot hold the focus leaves it with the card.
	if ev.kind == .Down && bf.focused(c.ui) == 0 do bf.focus(c.ui, c.id)
	if ev.kind != .Key_Down || ev.key != .Escape do return false
	if c.sticky {
		bf.focus(c.ui, c.id) // Escape cleared it.
	} else {
		sheet_close(c)
	}
	return true
}

// Tab landed on a trap at either end of a card or menu: send the focus to target, inside it.
@(private) focus_trap :: proc(ui: ^bf.UI, target: u64, ev: bf.Event) -> bool {
	if ev.kind != .Key_Down || ev.key != .Tab do return false
	bf.focus(ui, target)
	return true
}

// The last enabled focusable target between the front trap and the back trap, in tree order.
// The card's subtree is contiguous in ui.targets, so this reads the last frame's controls. Card when there are none.
@(private) last_stop :: proc(ui: ^bf.UI, card: u64) -> u64 {
	front, back := bf.sub(card, core.Part.Trap), bf.sub(card, core.Part.Trap, 1)
	last, inside := card, false
	for t in ui.targets {
		if t.id == back do break
		if inside && t.id != 0 && t.focusable && !t.disabled do last = t.id
		if t.id == front do inside = true
	}
	return last
}

@(private) sheet_trap :: proc(user: rawptr, trap: u64, ev: bf.Event) -> bool {
	c := cast(^Sheet_Ctx)user
	// Shift+Tab from the card's first stop wraps to the last control, as Tab from the last one does.
	if trap == bf.sub(c.id, core.Part.Trap) && ev.shift do return focus_trap(c.ui, last_stop(c.ui, c.id), ev)
	return focus_trap(c.ui, c.id, ev)
}

// A title, a scrolling body and a footer for buttons, built into card.
@(private)
card_parts :: proc(card: bf.Element, th: core.Theme, id: u64, title, subtitle: string) -> (body, footer: bf.Element) {
	pad := th.space.xl
	if title != "" {
		head := bf.div(card, {padding = bf.xy(pad, th.space.lg), gap = th.space.xs, clip = true})
		bf.label(head, title, {bold = true, font_size = th.font.title})
		if subtitle != "" do bf.label(head, subtitle, {fg = th.colors.muted, font_size = th.font.caption})
		divider(card, th)
	}
	part := bf.sub(id, core.Part.Body)
	body = scroll_view(card, th, part, {gap = th.space.md, padding = bf.all(pad)})
	divider(card, th)
	footer = bf.div(card, {
		direction = .Row, align = .Center, justify = .End, gap = th.space.md, padding = bf.xy(pad, th.space.lg), clip = true,
	})
	return
}

// The card of a dialog without the layer, for placing in a page. In a narrow or short parent it
// shrinks: the body scrolls and clips, the title and footer stay.
modal_card :: proc(
	parent: bf.Element, th: core.Theme, id: u64, title: string, subtitle := "", style := bf.Style{},
) -> (body, footer: bf.Element) {
	col := th.colors
	card := core.widget_box(parent, id, core.style_merge({
		align = .Stretch, shrink = 1, clip = true, bg = col.surface, fg = col.text, font_size = th.font.body,
		border = col.outline, border_width = 1, radius = th.radii.large,
	}, style))
	return card_parts(card, th, id, title, subtitle)
}

// A centered modal_card over a scrim. Escape or a click on the scrim clears open.
dialog :: proc(
	ui: ^bf.UI, th: core.Theme, id: u64, open: ^bool, title: string, o := Sheet{}, subtitle := "",
) -> (body, footer: bf.Element, visible: bool) {
	card := sheet(ui, th, id, open, o) or_return
	body, footer = card_parts(card, th, id, title, subtitle)
	return body, footer, true
}

// A notice in a corner that leaves the page usable. Returns a slot for buttons. The library holds
// no clock: clear open when the notice should go.
toast :: proc(
	ui: ^bf.UI, th: core.Theme, id: u64, open: ^bool, message: string,
	tone := core.Tone.Neutral, side := Side.Top, style := bf.Style{},
) -> (actions: bf.Element, visible: bool) {
	if !open^ do return
	col := th.colors
	root := layer(ui, {
		padding = bf.all(th.space.xl), justify = .End if side == .Bottom else .Start,
		align = .Center if side == .Bottom else .End,
	})
	s := core.style_merge({
		direction = .Row, align = .Stretch, gap = th.space.md, max_width = 420, shrink = 1, clip = true,
		bg = col.raised, fg = col.text, font_size = th.font.body, border = col.outline, border_width = 1,
		radius = th.radii.medium, padding = {right = th.space.sm},
	}, style)
	s.id = id
	card := bf.div(root, s)
	bf.div(card, {width = 3, bg = core.tone_color(th, tone)})
	bf.label(card, message, {grow = 1, shrink = 1, clip = true, padding = bf.xy(0, th.space.lg)})
	actions = bf.div(card, {direction = .Row, align = .Center, gap = th.space.sm})
	side_slot := bf.div(card, {direction = .Row, align = .Center})
	close := controls.icon_btn_style(th, 24)
	core.bind(ui, &close, id, flag = open)
	controls.button_from(side_slot, bf.sub(id, core.Part.Close), "", close, .Close)
	return actions, true
}
