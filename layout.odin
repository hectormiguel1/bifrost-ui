package ui

import bf "bifrost:."

Scaffold_Part :: enum {Top, Left, Right, Bottom}

Scaffold :: struct {
	top, left, main, right, bottom: bf.Element,
}

// The frame of a page: a bar on top and bottom, a sidebar each side and the content between.
// A part left out of parts is a zero element.
scaffold :: proc(
	parent: bf.Element, th: Theme, parts := bit_set[Scaffold_Part]{.Top, .Left, .Right, .Bottom},
	left: f32 = 240, right: f32 = 280, style := bf.Style{},
) -> (s: Scaffold) {
	c := th.colors
	page := bf.div(parent, style_merge({
		align = .Stretch, grow = 1, shrink = 1, clip = true, bg = c.canvas, fg = c.text, font_size = th.font.body,
	}, style))
	bar := bf.Style{direction = .Row, align = .Center, bg = c.surface, clip = true}
	side := bf.Style{align = .Stretch, shrink = 1, bg = c.surface, clip = true}
	if .Top in parts {
		s.top = bf.div(page, bar)
		divider(page, th)
	}
	mid := bf.div(page, {direction = .Row, align = .Stretch, grow = 1, shrink = 1, clip = true})
	if .Left in parts {
		side.width = left
		s.left = bf.div(mid, side)
		divider(mid, th, true)
	}
	s.main = bf.div(mid, {align = .Stretch, grow = 1, shrink = 1, clip = true})
	if .Right in parts {
		divider(mid, th, true)
		side.width = right
		s.right = bf.div(mid, side)
	}
	if .Bottom in parts {
		divider(page, th)
		s.bottom = bf.div(page, bar)
	}
	return
}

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

// A title bar. leading sits before the title and actions at the far end.
app_bar :: proc(
	parent: bf.Element, th: Theme, title: string, subtitle := "", style := bf.Style{},
) -> (leading, actions: bf.Element) {
	c := th.colors
	bar := bf.div(parent, style_merge({
		direction = .Row, align = .Center, gap = th.space.md, grow = 1, shrink = 1, clip = true,
		height = control_height(th) + th.space.lg, padding = bf.xy(th.space.lg, 0),
		bg = c.surface, fg = c.text, font_size = th.font.body,
	}, style))
	leading = bf.div(bar, {direction = .Row, align = .Center, gap = th.space.sm})
	bf.label(bar, title, {bold = true, font_size = th.font.title, shrink = 1, clip = true})
	bf.label(bar, subtitle, {grow = 1, shrink = 100, clip = true, fg = c.muted})
	actions = bf.div(bar, {direction = .Row, align = .Center, gap = th.space.sm})
	return
}

// Tabs options. A dirty tab shows a dot. on_close adds a close button to each tab, and Ctrl+W or
// Delete closes the focused tab.
Tabs :: struct {
	vertical: bool,
	dirty:    []bool,                         // dot on each tab whose flag is set
	on_close: proc(user: rawptr, index: int), // close button on each tab; nil has none
	user:     rawptr,                         // for on_close
	style:    bf.Style,                       // sizes the bar; on_click and user run on a pick, disabled holds every tab
}

@(private) Tab :: struct {
	ui:       ^bf.UI,
	id:       u64,
	index, count: int,
	selected: ^int,
	vertical: bool,
	on_pick:  proc(user: rawptr, id: u64),
	on_close: proc(user: rawptr, index: int),
	pick_user, close_user: rawptr,
	focus: u64,
}

// One tab per label. A click stores the index in selected, then runs o.style.on_click.
tab_bar :: proc(parent: bf.Element, th: Theme, id: u64, labels: []string, selected: ^int, o := Tabs{}) -> bf.Element {
	style, c := o.style, th.colors
	b := style_merge({direction = .Column if o.vertical else .Row, align = .Stretch, gap = th.space.xs}, style)
	b.on_click = nil
	if b.disabled do inert_disabled(&b) // the tabs below carry the flag
	bar := widget_box(parent, id, b)
	for text, i in labels {
		s := button_style(th, .Tonal if i == selected^ else .Ghost)
		s.bold, s.disabled = i == selected^, style.disabled
		if o.vertical do s.justify, s.text_align = .Start, .Start
		k := bf.frame_new(parent.ui, Tab)
		k^ = {parent.ui, id, i, len(labels), selected, o.vertical, style.on_click, o.on_close, style.user, o.user, bf.focused(parent.ui)}
		s.id, s.focusable = bf.sub(id, Part.Item, u64(i)), true
		s.user, s.on_click, s.on_event = k, pick_tab, tab_keys
		if s.disabled do inert_disabled(&s)
		tab := bf.div(bar, s)
		if i < len(o.dirty) && o.dirty[i] do icon(tab, .Dot, c.warning, 8)
		bf.label(tab, text, {bold = s.bold})
		if o.on_close != nil {
			x := bf.Style{
				id = bf.sub(id, Part.Close, u64(i)), width = 16, min_width = 16, height = 16, radius = th.radii.small,
				align = .Center, justify = .Center, hover = c.hover, pressed = c.pressed, user = k, on_click = close_tab,
			}
			if style.disabled do inert_disabled(&x)
			// The icon inside has no id, so the press is the box's.
			icon(bf.div(tab, x), .Close, c.muted, 12)
		}
	}
	return bar
}

@(private) pick_tab :: proc(user: rawptr, _: u64) {
	k := cast(^Tab)user
	k.selected^ = k.index
	if k.on_pick != nil do k.on_pick(k.pick_user, k.id)
}

@(private) tab_keys :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	k := cast(^Tab)user
	if ev.kind != .Key_Down do return false
	if k.on_close != nil && (ev.key == .Delete || ev.key == .W && ev.ctrl) {
		close_tab(user, 0)
		return true
	}
	if ev.ctrl || ev.alt || ev.super do return false
	i := k.index
	#partial switch ev.key {
	case .Home: i = 0
	case .End:  i = k.count - 1
	case .Left, .Right, .Up, .Down:
		if k.vertical != (ev.key == .Up || ev.key == .Down) do return false
		step := -1 if ev.key == .Left || ev.key == .Up else 1
		i = (i + step + k.count) % k.count
	case: return false
	}
	if bf.focus(k.ui, bf.sub(k.id, Part.Item, u64(i))) {
		k.selected^ = i
		if k.on_pick != nil do k.on_pick(k.pick_user, k.id)
	}
	return true
}

@(private) close_tab :: proc(user: rawptr, _: u64) {
	k := cast(^Tab)user
	focus := k.focus
	if k.index == k.count-1 && k.index > 0 && focus == bf.sub(k.id, Part.Item, u64(k.index)) {
		focus = bf.sub(k.id, Part.Item, u64(k.index-1))
	}
	k.on_close(k.close_user, k.index)
	if focus != 0 do bf.focus(k.ui, focus)
}

// A column of tabs down the side of a page.
nav_rail :: proc(
	parent: bf.Element, th: Theme, id: u64, labels: []string, selected: ^int, style := bf.Style{},
) -> bf.Element {
	return tab_bar(parent, th, id, labels, selected, Tabs{vertical = true, style = style_merge({
		width = 180, padding = bf.all(th.space.md), bg = th.colors.surface,
	}, style)})
}

// A tab bar over a body. Returns the body: fill it for the tab in selected. o takes the bar's options:
// dirty dots, close buttons, and style.on_click, which runs on a pick.
tab_view :: proc(
	parent: bf.Element, th: Theme, id: u64, labels: []string, selected: ^int, o := Tabs{},
) -> bf.Element {
	s := style_merge({align = .Stretch, grow = 1, shrink = 1, clip = true}, o.style)
	s.on_click = nil
	off := s.disabled
	if off do inert_disabled(&s)
	col := widget_box(parent, id, s)
	bar := o
	bar.style = {padding = bf.xy(th.space.md, th.space.sm), on_click = o.style.on_click, user = o.style.user, disabled = off}
	tab_bar(col, th, id, labels, selected, bar)
	divider(col, th)
	return bf.div(col, {align = .Stretch, grow = 1, shrink = 1, clip = true, disabled = off}) // the caller's body
}

// A path of links. A click on any part but the last stores its index in picked, then runs style.on_click.
breadcrumbs :: proc(
	parent: bf.Element, th: Theme, id: u64, parts: []string, picked: ^int, style := bf.Style{},
) -> bf.Element {
	c := th.colors
	b := style_merge({direction = .Row, align = .Center, fg = c.text, font_size = th.font.body, shrink = 1, clip = true}, style)
	b.on_click = nil
	if b.disabled do inert_disabled(&b) // the links below carry the flag
	row := widget_box(parent, id, b)
	for text, i in parts {
		if i > 0 do icon(row, .Right, c.muted, 14)
		if i == len(parts) - 1 {
			bf.label(row, text, {bold = true, padding = bf.xy(th.space.md, 0)})
			break
		}
		s := button_style(th, .Ghost)
		s.padding, s.fg, s.disabled = bf.xy(th.space.md, 0), c.muted, style.disabled
		s.on_click, s.user = style.on_click, style.user
		bind(parent.ui, &s, id, pick = picked, index = i)
		button_from(row, bf.sub(id, Part.Item, u64(i)), text, s)
	}
	return row
}

// The clickable title of an expansion_tile or of one accordion section.
@(private) fold_head :: proc(
	box: bf.Element, th: Theme, id, part: u64, title: string, open: bool, style: bf.Style,
	flag: ^bool = nil, pick: ^int = nil, index := 0,
) {
	c := th.colors
	s := style_merge({
		direction = .Row, align = .Center, gap = th.space.md, height = control_height(th), padding = bf.xy(th.space.md, 0),
		radius = th.radii.small, fg = c.text, font_size = th.font.body, hover = c.hover, focus = c.accent,
	}, style)
	s.id, s.focusable = part, true
	bind(box.ui, &s, id, flag, pick, index)
	if s.disabled do inert_disabled(&s)
	head := bf.div(box, s)
	icon(head, .Down if open else .Right, c.muted)
	bf.label(head, title, {grow = 1, shrink = 1, clip = true, bold = true})
}

@(private) fold_body :: proc(box: bf.Element, th: Theme) -> bf.Element {
	return bf.div(box, {
		align = .Stretch, gap = th.space.md,
		padding = {left = th.space.xl, top = th.space.sm, right = th.space.md, bottom = th.space.md},
	})
}

// A title that shows or hides a body. open nil keeps the flag inside. The body of a closed tile is
// a zero element: fill it only when is_open.
expansion_tile :: proc(
	parent: bf.Element, th: Theme, id: u64, title: string, open: ^bool = nil, style := bf.Style{},
) -> (body: bf.Element, is_open: bool) {
	flag := kept_or(parent.ui, bf.sub(id, Part.Toggle), open, false)
	box := bf.div(parent, {align = .Stretch})
	fold_head(box, th, id, id, title, flag^, style, flag = flag)
	if !flag^ do return
	return fold_body(box, th), true
}

// Sections of which one is open. open holds its index, -1 for none; nil keeps it inside. Returns
// the open section's body and index. With none open the body is a zero element.
accordion :: proc(
	parent: bf.Element, th: Theme, id: u64, titles: []string, open: ^int = nil, style := bf.Style{},
) -> (body: bf.Element, index: int) {
	at := kept_or(parent.ui, bf.sub(id, Part.Toggle), open, -1)
	box := bf.div(parent, {align = .Stretch})
	index = at^ if at^ >= 0 && at^ < len(titles) else -1
	for title, i in titles {
		fold_head(box, th, id, bf.sub(id, Part.Item, u64(i)), title, i == index, style, pick = at, index = -1 if i == index else i)
		if i == index do body = fold_body(box, th)
	}
	return
}

// Fills only the padding and gap the caller left out. Merging the whole style here would turn a
// SQUARE or NONE into zero before sheet sees it.
@(private)
edge_sheet :: proc(ui: ^bf.UI, th: Theme, id: u64, open: ^bool, o: Sheet, side: Side) -> (body: bf.Element, visible: bool) {
	s := o
	s.side = side
	if s.style.padding == {} do s.style.padding = bf.all(th.space.lg)
	if s.style.gap == 0 do s.style.gap = th.space.md
	return sheet(ui, th, id, open, s)
}

// A sheet from the left edge over a scrim. Escape or a click outside clears open.
drawer :: proc(ui: ^bf.UI, th: Theme, id: u64, open: ^bool, o := Sheet{}) -> (body: bf.Element, visible: bool) {
	return edge_sheet(ui, th, id, open, o, .Left)
}

// A sheet from the right edge.
side_sheet :: proc(ui: ^bf.UI, th: Theme, id: u64, open: ^bool, o := Sheet{}) -> (body: bf.Element, visible: bool) {
	return edge_sheet(ui, th, id, open, o, .Right)
}

// A sheet from the bottom edge, as tall as its content unless o.size is set.
bottom_sheet :: proc(ui: ^bf.UI, th: Theme, id: u64, open: ^bool, o := Sheet{}) -> (body: bf.Element, visible: bool) {
	return edge_sheet(ui, th, id, open, o, .Bottom)
}

Split :: struct {
	vertical: bool, // one pane over the other
	ratio:    ^f64, // the first pane's share; nil keeps it inside, starting at a half
	min, max: f64,  // limits of the share; zero is 0.1 and 0.9
	style:    bf.Style,
}

@(private) Split_Ctx :: struct {
	using g: Dragger,
	o:       Split,
	ratio:   ^f64,
}

// Two panes with a divider to drag. Arrows move the focused divider. The divider takes id.
split_pane :: proc(parent: bf.Element, th: Theme, id: u64, o := Split{}) -> (first, second: bf.Element) {
	ui, c := parent.ui, th.colors
	x := bf.frame_new(ui, Split_Ctx)
	x.o, x.ratio = o, o.ratio
	if x.o.min <= 0 || x.o.min >= 1 || x.o.min != x.o.min do x.o.min = 0.1
	if x.o.max <= x.o.min || x.o.max >= 1 || x.o.max != x.o.max do x.o.max = max(0.9, x.o.min)
	x.ratio = kept_or(ui, bf.sub(id, Part.Second), x.ratio, 0.5)
	x.seek, x.keys, x.apply = split_seek, split_keys, split_apply
	d := drag_keep(ui, id, x)
	if !d.active {
		x.ratio^ = clamp(x.ratio^ if x.ratio^ == x.ratio^ else 0.5, x.o.min, x.o.max)
		d.value[0] = x.ratio^
	}
	r := f32(d.value[0])
	box := style_merge({direction = .Column if o.vertical else .Row, align = .Stretch, grow = 1, shrink = 1, clip = true}, o.style)
	off := box.disabled
	if off do inert_disabled(&box)
	x.el = widget_box(parent, bf.sub(id, Part.Panel), box)
	// Near-zero bases split the room by the grow factors, so no size is needed at build.
	pane := bf.Style{align = .Stretch, clip = true, grow = r * 1000, disabled = off} // the panes are the caller's
	bar := bf.Style{bg = c.divider, hover = c.accent, pressed = c.accent, focus = c.accent}
	pane.width, pane.height = (0 if o.vertical else FLEX_BASIS), (FLEX_BASIS if o.vertical else 0)
	bar.width, bar.height = (0 if o.vertical else 5), (5 if o.vertical else 0)
	first = bf.div(x.el, pane)
	drag_style(&bar, id, x)
	if off do inert_disabled(&bar)
	bf.div(x.el, bar)
	pane.grow = (1 - r) * 1000
	second = bf.div(x.el, pane)
	return
}

@(private) split_seek :: proc(g: ^Dragger, ev: bf.Event, _: bool) -> bool {
	x := cast(^Split_Ctx)g
	b := bf.bounds(g.el)
	t := axis(ev.y, b.y, b.h) or_return if x.o.vertical else axis(ev.x, b.x, b.w) or_return
	g.d.value[0] = clamp(t, x.o.min, x.o.max)
	return true
}

@(private) split_keys :: proc(g: ^Dragger, ev: bf.Event) -> bool {
	x := cast(^Split_Ctx)g
	step: f64
	#partial switch ev.key {
	case .Left, .Up:    step = -0.02
	case .Right, .Down: step = 0.02
	case: return false
	}
	g.d.value[0] = clamp(g.d.value[0] + step, x.o.min, x.o.max)
	g.apply(g, .Commit)
	return true
}

@(private) split_apply :: proc(g: ^Dragger, _: Phase) {
	(cast(^Split_Ctx)g).ratio^ = g.d.value[0]
}

// Previous and next around "page / pages". page counts from zero. A click stores the new page,
// then runs style.on_click.
pager :: proc(parent: bf.Element, th: Theme, id: u64, page: ^int, pages: int, style := bf.Style{}) -> bf.Element {
	ui := parent.ui
	last := max(pages - 1, 0)
	page^ = clamp(page^, 0, last)
	b := style_merge({direction = .Row, align = .Center, gap = th.space.sm, fg = th.colors.text, font_size = th.font.body}, style)
	b.on_click = nil
	if b.disabled do inert_disabled(&b) // the arrows below carry the flag
	row := widget_box(parent, id, b)
	step :: proc(row: bf.Element, th: Theme, id: u64, part: Part, kind: Icon, page: ^int, to: int, style: bf.Style) {
		s := icon_btn_style(th, control_height(th))
		s.disabled = style.disabled || to == page^
		s.on_click, s.user = style.on_click, style.user
		bind(row.ui, &s, id, pick = page, index = to)
		button_from(row, bf.sub(id, part), "", s, kind)
	}
	step(row, th, id, .Less, .Left, page, max(page^ - 1, 0), style)
	bf.label(row, fstr(ui, "%d / %d", page^ + 1, max(pages, 1)), {padding = bf.xy(th.space.md, 0)})
	step(row, th, id, .More, .Right, page, min(page^ + 1, last), style)
	return row
}

Studio :: struct {
	canvas, top, left, center, right, bottom: bf.Element,
}

// A full-bleed view with floating slots around a free center. image is the sampled view to show,
// or 0 for none. The canvas takes id and style, including the on_event that drives the view. The
// center has no id, so the pointer there reaches the canvas. Put glass or panel in the slots.
studio :: proc(parent: bf.Element, th: Theme, id: u64, image: u32, style := bf.Style{}) -> (s: Studio) {
	md := th.space.md
	base := bf.Style{
		align = .Stretch, grow = 1, shrink = 1, clip = true, padding = bf.all(md), gap = md,
		fg = th.colors.text, font_size = th.font.body,
	}
	if image == 0 do base.bg = th.colors.canvas
	st := style_merge(base, style)
	st.id = id
	s.canvas = bf.image(parent, image, st) if image != 0 else bf.div(parent, st)
	row := bf.Style{direction = .Row, align = .Start, gap = md, shrink = 1, clip = true}
	col := bf.Style{align = .Stretch, gap = md, shrink = 1, clip = true}
	s.top = bf.div(s.canvas, row)
	mid := bf.div(s.canvas, {direction = .Row, align = .Stretch, gap = md, grow = 1, shrink = 1, clip = true})
	s.left = bf.div(mid, col)
	s.center = bf.div(mid, {grow = 1, shrink = 1})
	s.right = bf.div(mid, col)
	s.bottom = bf.div(s.canvas, row)
	return
}
