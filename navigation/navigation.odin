package ui_navigation

import bf "bifrost:."
import "core:strings"
import "../controls"
import "../core"
import "../overlays"

// Ids of the controls inside the widgets below. bf.sub derives each one from the widget's own id.
@(private) Nav_Part :: enum {Back, Forward, Prev, Next, Step, Dot, Trigger, Body, Catcher, Read, Dismiss, Clear}

// Back and forward history. The stack owns its entries array. data is borrowed: the caller frees it.
Navigation_Entry :: struct {
	id:   u64,
	data: rawptr,
}

Navigation_Stack :: struct {
	entries: [dynamic]Navigation_Entry,
	current: int, // the visible entry; 0 while the stack is empty
}

navigation_stack_new :: proc(allocator := context.allocator) -> Navigation_Stack {
	s: Navigation_Stack
	s.entries.allocator = allocator
	return s
}

navigation_stack_destroy :: proc(s: ^Navigation_Stack) {
	delete(s.entries)
	s^ = {}
}

// Drops the forward entries, then makes id the current entry. False when the entry could not be stored.
navigation_stack_push :: proc(s: ^Navigation_Stack, id: u64, data: rawptr = nil) -> bool {
	for len(s.entries) > s.current + 1 do _ = pop(&s.entries)
	_, err := append(&s.entries, Navigation_Entry{id, data})
	if err != nil do return false
	s.current = len(s.entries) - 1
	return true
}

navigation_stack_can_back :: proc(s: ^Navigation_Stack) -> bool {
	return s.current > 0 && s.current < len(s.entries)
}

navigation_stack_can_forward :: proc(s: ^Navigation_Stack) -> bool {
	return s.current + 1 < len(s.entries)
}

navigation_stack_back :: proc(s: ^Navigation_Stack) -> bool {
	if !navigation_stack_can_back(s) do return false
	s.current -= 1
	return true
}

navigation_stack_forward :: proc(s: ^Navigation_Stack) -> bool {
	if !navigation_stack_can_forward(s) do return false
	s.current += 1
	return true
}

// The visible entry, or a zero entry while the stack is empty.
navigation_stack_current :: proc(s: ^Navigation_Stack) -> Navigation_Entry {
	if s.current < 0 || s.current >= len(s.entries) do return {}
	return s.entries[s.current]
}

// Back and Forward buttons for a stack. A press moves the stack, then calls on_navigate with the entry it reached.
Navigation_Bar :: struct {
	stack:       ^Navigation_Stack,
	on_navigate: proc(user: rawptr, entry: Navigation_Entry),
	user:        rawptr,
}

@(private = "file") Nav_Go :: struct {
	nav:     Navigation_Bar,
	forward: bool,
}

navigation_bar :: proc(parent: bf.Element, th: core.Theme, id: u64, nav: Navigation_Bar) -> bf.Element {
	assert(nav.stack != nil)
	ui := parent.ui
	row := bf.div(parent, {direction = .Row, align = .Center, gap = th.space.sm})
	back := bf.frame_new(ui, Nav_Go)
	back^ = {nav, false}
	controls.button(row, th, bf.sub(id, Nav_Part.Back), "Back", .Ghost, {
		disabled = !navigation_stack_can_back(nav.stack), on_click = nav_go, user = rawptr(back),
	}, .Left)
	fwd := bf.frame_new(ui, Nav_Go)
	fwd^ = {nav, true}
	controls.button(row, th, bf.sub(id, Nav_Part.Forward), "Forward", .Ghost, {
		disabled = !navigation_stack_can_forward(nav.stack), on_click = nav_go, user = rawptr(fwd),
	}, .Right)
	return row
}

@(private = "file") nav_go :: proc(user: rawptr, _: u64) {
	g := cast(^Nav_Go)user
	moved := navigation_stack_forward(g.nav.stack) if g.forward else navigation_stack_back(g.nav.stack)
	if moved && g.nav.on_navigate != nil do g.nav.on_navigate(g.nav.user, navigation_stack_current(g.nav.stack))
}

// Numbered steps with Back and Next. current is the step shown. Each build clamps it into the steps.
Wizard :: struct {
	steps:     []string,
	current:   ^int,
	on_change: proc(user: rawptr, index: int), // after a step is picked, or Back or Next moves the wizard
	user:      rawptr,
}

@(private = "file") Wizard_Go :: struct {
	w:  Wizard,
	to: int,
}

// Builds the stepper and its Back and Next buttons into parent. Returns the root, so the caller can add the
// body of the current step to it. Steps before current show a check mark.
wizard_stepper :: proc(parent: bf.Element, th: core.Theme, id: u64, w: Wizard) -> bf.Element {
	assert(w.current != nil)
	ui := parent.ui
	root := bf.div(parent, {direction = .Column, align = .Stretch, gap = th.space.md})
	last := len(w.steps) - 1
	if last < 0 do return root
	cur := clamp(w.current^, 0, last)
	w.current^ = cur
	header := bf.div(root, {direction = .Row, align = .Center, gap = th.space.sm})
	for step, i in w.steps {
		g := bf.frame_new(ui, Wizard_Go)
		g^ = {w, i}
		variant := core.Variant.Tonal if i == cur else core.Variant.Ghost
		mark := controls.Icon.Check if i < cur else controls.Icon.None
		controls.button(header, th, bf.sub(id, Nav_Part.Step, u64(i)), step, variant, {on_click = wizard_go, user = rawptr(g)}, mark)
	}
	actions := controls.action_row(root, th)
	back := bf.frame_new(ui, Wizard_Go)
	back^ = {w, cur - 1}
	controls.button(actions, th, bf.sub(id, Nav_Part.Prev), "Back", .Outlined, {
		disabled = cur == 0, on_click = wizard_go, user = rawptr(back),
	})
	next := bf.frame_new(ui, Wizard_Go)
	next^ = {w, cur + 1}
	controls.button(actions, th, bf.sub(id, Nav_Part.Next), "Next", .Filled, {
		disabled = cur == last, on_click = wizard_go, user = rawptr(next),
	})
	return root
}

@(private = "file") wizard_go :: proc(user: rawptr, _: u64) {
	g := cast(^Wizard_Go)user
	to := clamp(g.to, 0, len(g.w.steps) - 1)
	if to == g.w.current^ do return
	g.w.current^ = to
	if g.w.on_change != nil do g.w.on_change(g.w.user, to)
}

// A stage that shows one of count slides, with Back, Next and a dot per slide.
Carousel :: struct {
	count:     int,
	current:   ^int, // the slide shown, clamped into 0 ..< count on each build
	loop:      bool, // Back from the first slide and Next from the last wrap around
	height:    f32, // of the stage; 0 fits the slide
	slide:     proc(stage: bf.Element, index: int, user: rawptr),
	on_change: proc(user: rawptr, index: int),
	user:      rawptr,
}

@(private = "file") Carousel_Go :: struct {
	c:  Carousel,
	to: int,
}

// Builds the carousel into parent and returns its root. The slide callback fills the stage with the current slide.
carousel :: proc(parent: bf.Element, th: core.Theme, id: u64, c: Carousel) -> bf.Element {
	assert(c.current != nil)
	ui := parent.ui
	root := bf.div(parent, {direction = .Column, align = .Stretch, gap = th.space.md})
	if c.count <= 0 {
		c.current^ = 0
		return root
	}
	cur := clamp(c.current^, 0, c.count - 1)
	c.current^ = cur
	stage := bf.div(root, {direction = .Row, align = .Stretch, height = c.height, clip = true})
	if c.slide != nil do c.slide(stage, cur, c.user)

	bar := bf.div(root, {direction = .Row, align = .Center, justify = .Center, gap = th.space.md})
	back_to, has_back := carousel_target(c, cur, -1)
	back := bf.frame_new(ui, Carousel_Go)
	back^ = {c, back_to}
	controls.button(bar, th, bf.sub(id, Nav_Part.Prev), "", .Ghost, {
		disabled = !has_back, on_click = carousel_go, user = rawptr(back),
	}, .Left)
	dots := bf.div(bar, {direction = .Row, align = .Center, gap = th.space.sm})
	for i in 0 ..< c.count {
		g := bf.frame_new(ui, Carousel_Go)
		g^ = {c, i}
		bf.div(dots, {
			id = bf.sub(id, Nav_Part.Dot, u64(i)), width = 8, height = 8, min_width = 8, min_height = 8, radius = 4,
			bg = th.colors.accent if i == cur else th.colors.muted, on_click = carousel_go, user = rawptr(g),
		})
	}
	next_to, has_next := carousel_target(c, cur, 1)
	next := bf.frame_new(ui, Carousel_Go)
	next^ = {c, next_to}
	controls.button(bar, th, bf.sub(id, Nav_Part.Next), "", .Ghost, {
		disabled = !has_next, on_click = carousel_go, user = rawptr(next),
	}, .Right)
	return root
}

// The slide dir steps to from cur, and whether there is one. Loop wraps it.
@(private = "file") carousel_target :: proc(c: Carousel, cur, dir: int) -> (to: int, ok: bool) {
	to = cur + dir
	if c.loop do to = (to + c.count) % c.count
	return to, to >= 0 && to < c.count
}

@(private = "file") carousel_go :: proc(user: rawptr, _: u64) {
	g := cast(^Carousel_Go)user
	to := clamp(g.to, 0, g.c.count - 1)
	if to == g.c.current^ do return
	g.c.current^ = to
	if g.c.on_change != nil do g.c.on_change(g.c.user, to)
}

// A panel under a trigger button. The caller keeps open. The trigger sets it, and Escape or a press outside clears it.
Popover :: struct {
	open:    ^bool,
	width:   f32, // 0 takes 240
	height:  f32, // 0 sizes the panel to its content. Such a panel never flips above the trigger.
	content: proc(body: bf.Element, user: rawptr),
	user:    rawptr,
}

// The state of one popover, kept under its id. The trigger's paint records where the trigger is.
@(private) Popover_State :: struct {
	ui:     ^bf.UI,
	flag:   ^bool,
	shown:  bool,
	anchor: bf.Rect,
	back:   u64, // focus to restore on close
}

// Builds the trigger into parent and returns it. When open, the panel goes on a layer above the page, so call
// it after ui.layers and after the page is built. Escape and a click outside close the panel and restore focus.
popover :: proc(parent: bf.Element, th: core.Theme, id: u64, text: string, p: Popover) -> bf.Element {
	assert(p.open != nil)
	ui := parent.ui
	st, _ := bf.keep(ui, id, Popover_State)
	st.ui, st.flag = ui, p.open
	trigger := controls.button(parent, th, bf.sub(id, Nav_Part.Trigger), text, .Outlined, {
		on_click = popover_open, paint = popover_anchor, user = st,
	})
	if !p.open^ {
		st.shown = false
		return trigger
	}
	body := bf.sub(id, Nav_Part.Body)
	if !st.shown {
		st.shown, st.back = true, bf.focused(ui)
		ui.state.focused = body // The panel is built below. Finish drops a focus it cannot find.
	}
	w := p.width if p.width > 0 else 240
	b := overlays.anchor_place(st.anchor, ui.viewport, w, p.height)
	catch := overlays.layer(ui, {
		id = bf.sub(id, Nav_Part.Catcher), padding = {left = b.x, top = b.y},
		on_click = popover_dismiss, on_event = popover_key, user = st,
	})
	panel := bf.div(catch, {
		id = body, width = b.w, height = b.h, direction = .Column, align = .Stretch, gap = th.space.sm,
		padding = bf.all(th.space.md), bg = th.colors.surface, fg = th.colors.text, border = th.colors.outline,
		border_width = 1, radius = th.radii.medium, font_size = th.font.body, clip = true, focusable = true,
	})
	if p.content != nil do p.content(panel, p.user)
	return trigger
}

@(private = "file") popover_open :: proc(user: rawptr, _: u64) {
	st := cast(^Popover_State)user
	st.flag^ = true
}

@(private = "file") popover_dismiss :: proc(user: rawptr, _: u64) {
	popover_close(cast(^Popover_State)user)
}

// Escape from the panel or anything in it. Other keys and presses pass through.
@(private = "file") popover_key :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	if ev.kind != .Key_Down || ev.key != .Escape do return false
	popover_close(cast(^Popover_State)user)
	return true
}

@(private = "file") popover_close :: proc(st: ^Popover_State) {
	st.flag^, st.shown = false, false
	if !bf.focus(st.ui, st.back) do bf.focus(st.ui, 0)
}

@(private = "file") popover_anchor :: proc(c: bf.Canvas, user: rawptr) {
	st := cast(^Popover_State)user
	if st.anchor == c.bounds do return
	st.anchor = c.bounds
	if st.shown do bf.notify(c.ui)
}

// A notice with a tone. The center owns its message until the notice is dismissed or the center is destroyed.
Notification :: struct {
	id:      u64, // nonzero, and unique within its center
	message: string,
	tone:    core.Tone,
	read:    bool,
}

Notification_Center :: struct {
	items: [dynamic]Notification,
}

notification_center_new :: proc(allocator := context.allocator) -> Notification_Center {
	nc: Notification_Center
	nc.items.allocator = allocator
	return nc
}

notification_center_destroy :: proc(nc: ^Notification_Center) {
	for n in nc.items do delete(n.message, nc.items.allocator)
	delete(nc.items)
	nc^ = {}
}

// Copies message into the center. False for id 0, an id already in use, or an allocation failure.
notification_add :: proc(nc: ^Notification_Center, id: u64, message: string, tone := core.Tone.Info) -> bool {
	if id == 0 || notification_index(nc, id) >= 0 do return false
	text, err := strings.clone(message, nc.items.allocator)
	if err != nil do return false
	_, grow := append(&nc.items, Notification{id = id, message = text, tone = tone})
	if grow != nil {
		delete(text, nc.items.allocator)
		return false
	}
	return true
}

notification_dismiss :: proc(nc: ^Notification_Center, id: u64) -> bool {
	i := notification_index(nc, id)
	if i < 0 do return false
	delete(nc.items[i].message, nc.items.allocator)
	ordered_remove(&nc.items, i)
	return true
}

notification_mark_read :: proc(nc: ^Notification_Center, id: u64) -> bool {
	i := notification_index(nc, id)
	if i < 0 do return false
	nc.items[i].read = true
	return true
}

notification_clear :: proc(nc: ^Notification_Center) {
	for n in nc.items do delete(n.message, nc.items.allocator)
	clear(&nc.items)
}

@(private) notification_index :: proc(nc: ^Notification_Center, id: u64) -> int {
	for n, i in nc.items {
		if n.id == id do return i
	}
	return -1
}

@(private = "file") Notice_Go :: struct {
	ui: ^bf.UI,
	nc: ^Notification_Center,
	id: u64,
}

// A header with Clear all, then one banner per notice. Unread notices get a Read button, and every notice
// gets a close button. Dismiss and Clear all free messages, so they invalidate the tree the last frame built.
notification_center :: proc(parent: bf.Element, th: core.Theme, id: u64, nc: ^Notification_Center) -> bf.Element {
	ui := parent.ui
	root := bf.div(parent, {direction = .Column, align = .Stretch, gap = th.space.sm, padding = bf.all(th.space.md)})
	head := bf.div(root, {direction = .Row, align = .Center, gap = th.space.md})
	bf.label(head, "Notifications", {bold = true, grow = 1})
	clear := bf.frame_new(ui, Notice_Go)
	clear^ = {ui, nc, 0}
	controls.button(head, th, bf.sub(id, Nav_Part.Clear), "Clear all", .Ghost, {
		disabled = len(nc.items) == 0, on_click = notice_clear, user = rawptr(clear),
	})
	if len(nc.items) == 0 {
		bf.label(root, "No notifications", {fg = th.colors.muted})
		return root
	}
	for n in nc.items {
		slot := overlays.status_banner(root, th, n.tone, n.message)
		if !n.read {
			g := bf.frame_new(ui, Notice_Go)
			g^ = {ui, nc, n.id}
			controls.button(slot, th, bf.sub(id, Nav_Part.Read, n.id), "Read", .Ghost, {on_click = notice_read, user = rawptr(g)})
		}
		g := bf.frame_new(ui, Notice_Go)
		g^ = {ui, nc, n.id}
		controls.icon_button(slot, th, bf.sub(id, Nav_Part.Dismiss, n.id), .Close, .Ghost, {on_click = notice_dismiss, user = rawptr(g)})
	}
	return root
}

@(private = "file") notice_read :: proc(user: rawptr, _: u64) {
	g := cast(^Notice_Go)user
	notification_mark_read(g.nc, g.id)
}

@(private = "file") notice_dismiss :: proc(user: rawptr, _: u64) {
	g := cast(^Notice_Go)user
	notification_dismiss(g.nc, g.id)
	bf.invalidate(g.ui)
}

@(private = "file") notice_clear :: proc(user: rawptr, _: u64) {
	g := cast(^Notice_Go)user
	notification_clear(g.nc)
	bf.invalidate(g.ui)
}
