package forms

import bf "bifrost:."
import "bifrost:edit"
import "core:fmt"
import "core:strings"
import "../controls"
import "../core"
import "../overlays"

// Form validation feedback for a field
Validation :: struct {
	valid:   bool,
	message: string,
}

// Validation rules applied to field values
Validator :: struct {
	check: proc(value: string) -> Validation, // nil is always valid
}

// text_field with validation feedback. An invalid value takes the danger tone unless o sets one.
validated_field :: proc(
	parent: bf.Element, th: core.Theme, id: u64, editor: ^edit.Edit,
	validator := Validator{}, o := controls.Field{},
) -> (p: controls.Field_Parts, v: Validation) {
	v = Validation{valid = true}
	if validator.check != nil do v = validator.check(edit.value(editor))
	f := o
	if !v.valid && f.tone == .Neutral do f.tone = .Danger
	if v.message != "" do f.hint = v.message
	p = controls.text_field(parent, th, id, editor, f)
	return
}

// Autocomplete field: the combobox filters options as you type. Enter or a click takes one into the text.
Autocomplete :: struct {
	options: []string, // available options to filter
	on_pick: proc(user: rawptr, id: u64, picked: string), // called when option selected
	user:    rawptr,
	style:   bf.Style,
}

@(private) Autocomplete_State :: struct {
	picked: int, // index into options, -1 until a pick
}

@(private) Autocomplete_Ctx :: struct {
	state:   ^Autocomplete_State,
	id:      u64,
	options: []string,
	on_pick: proc(user: rawptr, id: u64, picked: string),
	user:    rawptr,
}

autocomplete_field :: proc(
	parent: bf.Element, th: core.Theme, id: u64, editor: ^edit.Edit, o := Autocomplete{},
) -> bf.Element {
	ui := parent.ui
	state, created := bf.keep(ui, id, Autocomplete_State)
	if created do state.picked = -1

	ctx := bf.frame_new(ui, Autocomplete_Ctx)
	ctx^ = {state = state, id = id, options = o.options, on_pick = o.on_pick, user = o.user}
	return overlays.combobox(parent, th, id, editor, overlays.options(ui, o.options), {
		style = o.style, on = autocomplete_pick, user = ctx,
	}, &state.picked)
}

@(private) autocomplete_pick :: proc(user: rawptr, _: u64) {
	ctx := cast(^Autocomplete_Ctx)user
	i := ctx.state.picked
	if ctx.on_pick != nil && i >= 0 && i < len(ctx.options) {
		ctx.on_pick(ctx.user, ctx.id, ctx.options[i])
	}
}

// Tag input field: manage multiple string tags.
// tags is an optional controlled store. When nil the widget keeps UI-owned
// copies and frees them on cleanup. When set, the caller owns the array and
// every string in it: the caller makes the array with its allocator, the
// widget clones each added tag on that allocator, removal deletes the string
// with that allocator, and UI cleanup never frees caller data.
Tag_Input :: struct {
	on_change: proc(user: rawptr, id: u64, tags: []string), // called when tags change
	user:      rawptr,
	style:     bf.Style,
	tags:      ^[dynamic]string,
}

// The tags are owned copies on the UI's allocator. The editor holds the text being typed.
@(private) Tag_Input_State :: struct {
	tags:   [dynamic]string,
	editor: edit.Edit,
}

@(private) Tag_Input_Ctx :: struct {
	ui:        ^bf.UI,
	id:        u64,
	state:     ^Tag_Input_State,
	on_change: proc(user: rawptr, id: u64, tags: []string),
	user:      rawptr,
	index:     int, // of the chip, for its close button
	bound:     ^[dynamic]string, // borrowed caller store for this frame, nil when uncontrolled
}

// Active tag store for this frame. Caller storage when bound, else UI-owned state.
@(private) tag_input_store :: proc(c: ^Tag_Input_Ctx) -> ^[dynamic]string {
	if c.bound != nil do return c.bound
	return &c.state.tags
}

tag_input_field :: proc(parent: bf.Element, th: core.Theme, id: u64, o := Tag_Input{}) -> bf.Element {
	ui := parent.ui
	state, created := bf.keep(ui, id, Tag_Input_State, proc(s: rawptr) {
		state := cast(^Tag_Input_State)s
		// Frees only the UI-owned store. Caller data in Tag_Input.tags stays with the caller.
		for tag in state.tags do delete(tag, state.tags.allocator)
		delete(state.tags)
		edit.destroy(&state.editor)
	})
	if created {
		state.tags.allocator = ui.allocator
		state.editor.bytes.allocator = ui.allocator
	}

	ctx := bf.frame_new(ui, Tag_Input_Ctx)
	ctx^ = {ui = ui, id = id, state = state, on_change = o.on_change, user = o.user, bound = o.tags}
	tags := tag_input_store(ctx)

	c := th.colors
	box_style := core.style_merge({
		direction = .Row, align = .Center, gap = th.space.sm, min_height = core.control_height(th),
		padding = bf.xy(th.space.md, th.space.sm), bg = c.inset, border = c.outline, border_width = 1,
		radius = th.radii.medium, clip = true,
	}, o.style)
	box := bf.div(parent, box_style)

	for tag, i in tags^ {
		chip := bf.div(box, {
			direction = .Row, align = .Center, gap = th.space.xs, padding = bf.xy(th.space.sm, th.space.xs),
			bg = c.accent, fg = c.on_accent, radius = th.radii.small,
		})
		bf.label(chip, tag, {fg = c.on_accent, font_size = th.font.caption})

		close := bf.frame_new(ui, Tag_Input_Ctx)
		close^ = ctx^
		close.index = i
		s := controls.icon_btn_style(th, 14)
		s.user, s.on_click = close, proc(user: rawptr, _: u64) {
			ctx := cast(^Tag_Input_Ctx)user
			bf.focus(ctx.ui, ctx.id)
			tag_input_remove(ctx, ctx.index)
		}
		controls.button_from(chip, bf.sub(id, core.Part.Item, u64(i)), "", s, .Close)
	}

	bf.field(box, id, &state.editor, {
		grow = 1, shrink = 1, width = 1, padding = bf.xy(0, 0), bg = core.CLEAR, focus = core.CLEAR,
		mono = box_style.mono, on_event = tag_input_event, user = ctx,
	})
	return box
}

// Enter adds the typed text as a tag. Backspace in an empty field removes the last tag.
@(private) tag_input_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Tag_Input_Ctx)user
	tags := tag_input_store(c)
	if ev.kind != .Key_Down do return false
	#partial switch ev.key {
	case .Enter:
		text := strings.trim_space(edit.value(&c.state.editor))
		if text == "" {
			controls.edit_set(&c.state.editor, "") // blank text is cleared, and adds nothing
			return true
		}
		append(tags, strings.clone(text, tags^.allocator))
		controls.edit_set(&c.state.editor, "")
		tag_input_changed(c)
		return true
	case .Backspace:
		if len(edit.value(&c.state.editor)) > 0 || len(tags^) == 0 do return false
		tag_input_remove(c, len(tags^) - 1)
		return true
	}
	return false
}

@(private) tag_input_remove :: proc(c: ^Tag_Input_Ctx, i: int) {
	tags := tag_input_store(c)
	if i < 0 || i >= len(tags^) do return
	delete(tags^[i], tags^.allocator)
	ordered_remove(tags, i)
	tag_input_changed(c)
}

@(private) tag_input_changed :: proc(c: ^Tag_Input_Ctx) {
	if c.on_change != nil do c.on_change(c.user, c.id, tag_input_store(c)^[:])
}

// Multi-select dropdown: pick multiple options.
// keys and picked_keys are an optional controlled store. keys aligns with
// options and holds a unique key per row. picked_keys holds the selected keys
// and stays valid across reorder and hiding. The caller makes picked_keys with
// its allocator and owns it: the widget only appends or removes keys on user
// action, and UI cleanup never frees it. Both set with matching lengths
// selects by key. Any other combination keeps the index-based store.
Multi_Select :: struct {
	options:     []string, // available options
	on_pick:     proc(user: rawptr, id: u64, picked: int), // called with the option index when its selection toggles
	user:        rawptr,
	style:       bf.Style,
	keys:        []u64,
	picked_keys: ^[dynamic]u64,
}

@(private) Multi_Select_State :: struct {
	selected: [dynamic]bool, // one per option
	cursor_key: u64,
	keyed:      bool,
	open:     bool,
	cursor:   int, // the option Up, Down, Space and Enter act on
}

@(private) Multi_Select_Ctx :: struct {
	ui:         ^bf.UI,
	id:         u64,
	state:      ^Multi_Select_State,
	on_pick:    proc(user: rawptr, id: u64, picked: int),
	user:       rawptr,
	index:      int, // of the option row
	keys:       []u64, // borrowed key per row for this frame
	picked:     ^[dynamic]u64, // borrowed caller selection for this frame, nil when uncontrolled
	controlled: bool, // keys and picked select by key
}

// True when the row's key is in the caller selection.
@(private) multi_select_has_key :: proc(picked: ^[dynamic]u64, key: u64) -> bool {
	for k in picked^ do if k == key do return true
	return false
}

multi_select_field :: proc(parent: bf.Element, th: core.Theme, id: u64, o := Multi_Select{}) -> bf.Element {
	ui := parent.ui
	state, created := bf.keep(ui, id, Multi_Select_State, proc(s: rawptr) {
		state := cast(^Multi_Select_State)s
		// Frees only the index-based store. Caller data in picked_keys stays with the caller.
		delete(state.selected)
	})
	if created {
		state.selected.allocator = ui.allocator
	}
	// Controlled selection needs both stores with keys aligned to options.
	controlled := o.picked_keys != nil && o.keys != nil && len(o.keys) == len(o.options)
	state.cursor = clamp(state.cursor, 0, max(len(o.options) - 1, 0))
	count := 0
	if controlled {
		count = len(o.picked_keys^)
		if state.keyed && state.open {
			for k, i in o.keys {
				if k == state.cursor_key {
					state.cursor = i
					break
				}
			}
		}
	} else {
		resize(&state.selected, len(o.options))
		for sel in state.selected do if sel do count += 1
	}
	state.keyed = controlled && len(o.options) > 0
	if state.keyed do state.cursor_key = o.keys[state.cursor]

	ctx := bf.frame_new(ui, Multi_Select_Ctx)
	ctx^ = {ui = ui, id = id, state = state, on_pick = o.on_pick, user = o.user, keys = o.keys, picked = o.picked_keys, controlled = controlled}

	c := th.colors
	trigger_style := core.style_merge({
		direction = .Row, align = .Center, justify = .Space_Between, gap = th.space.md,
		height = core.control_height(th), padding = bf.xy(th.space.md, 0), bg = c.inset, fg = c.text,
		border = c.outline, border_width = 1, radius = th.radii.medium, font_size = th.font.body,
	}, o.style)
	trigger_style.id, trigger_style.focusable = id, true
	core.hook(ui, &trigger_style, ctx, on_event = multi_select_key, on_click = multi_select_toggle_open)
	trigger := bf.div(parent, trigger_style)
	// The resolved disabled flag includes an inherited parent. A disabled trigger closes its list, which stays closed after re-enable.
	if ui.items[trigger.index].style.disabled do state.open = false

	text := "Select items"
	if count > 0 do text = fmt.aprintf("%d selected", count, allocator = bf.frame_allocator(ui))
	bf.label(trigger, text, {fg = c.text})

	if state.open && len(o.options) > 0 {
		menu := bf.div(parent, {
			direction = .Column, gap = 0, bg = c.surface, border = c.outline,
			border_width = 1, radius = th.radii.small, padding = bf.xy(4, 4),
		})
		for opt, i in o.options {
			row_ctx := bf.frame_new(ui, Multi_Select_Ctx)
			row_ctx^ = ctx^
			row_ctx.index = i
			row := bf.div(menu, {
				id = bf.sub(id, core.Part.Item, u64(i)), direction = .Row, align = .Center, gap = th.space.sm,
				padding = bf.xy(th.space.sm, th.space.xs), radius = th.radii.small,
				bg = c.hover if i == state.cursor else bf.Color{},
				on_click = multi_select_row_click, user = row_ctx,
			})
			picked := multi_select_has_key(ctx.picked, ctx.keys[i]) if ctx.controlled else state.selected[i]
			check := bf.div(row, {
				width = 16, height = 16, radius = th.radii.small, border_width = 1,
				border = c.accent if picked else c.outline,
				bg = c.accent if picked else bf.Color{},
			})
			if picked do controls.icon(check, .Check, c.on_accent)
			bf.label(row, opt, {fg = c.text})
		}
	}
	return trigger
}

@(private) multi_select_row_click :: proc(user: rawptr, _: u64) {
	ctx := cast(^Multi_Select_Ctx)user
	bf.focus(ctx.ui, ctx.id)
	multi_select_toggle(ctx, ctx.index)
}

@(private) multi_select_toggle_open :: proc(user: rawptr, _: u64) {
	ctx := cast(^Multi_Select_Ctx)user
	ctx.state.open = !ctx.state.open
}

// Down and Up move the cursor, Space and Enter toggle it, Escape closes. The first press opens the list.
@(private) multi_select_key :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	ctx := cast(^Multi_Select_Ctx)user
	if ev.kind != .Key_Down do return false
	s := ctx.state
	n := len(ctx.keys) if ctx.controlled else len(s.selected)
	#partial switch ev.key {
	case .Down, .Up, .Space, .Enter:
		if !s.open {
			s.open = true
			return true
		}
		#partial switch ev.key {
		case .Down: if n > 0 do s.cursor = (s.cursor + 1) % n
		case .Up:   if n > 0 do s.cursor = (s.cursor - 1 + n) % n
		case:
			multi_select_toggle(ctx, s.cursor)
			return true
		}
		if ctx.controlled && n > 0 do s.cursor_key = ctx.keys[s.cursor]
		return true
	case .Escape:
		if !s.open do return false
		s.open = false
		return true
	}
	return false
}

@(private) multi_select_toggle :: proc(ctx: ^Multi_Select_Ctx, i: int) {
	if ctx.controlled {
		if i < 0 || i >= len(ctx.keys) do return
		key := ctx.keys[i]
		ctx.state.cursor_key = key
		found := false
		for k, j in ctx.picked^ {
			if k == key {
				ordered_remove(ctx.picked, j)
				found = true
				break
			}
		}
		if !found do append(ctx.picked, key)
	} else {
		if i < 0 || i >= len(ctx.state.selected) do return
		ctx.state.selected[i] = !ctx.state.selected[i]
	}
	ctx.state.cursor = i
	if ctx.on_pick != nil do ctx.on_pick(ctx.user, ctx.id, i)
}
