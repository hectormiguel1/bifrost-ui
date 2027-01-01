package picker

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "../controls"
import "../core"
import "../data"
import "../layout"
import "../overlays"
import "core:fmt"
import "core:strings"

// Icon slot in each row. The header's name inset is built from it so headings line up with names.
@(private) ROW_ICON_SLOT :: f32(18)
// Size column width, shared by the header and the rows so their right edges line up.
@(private) SIZE_COLUMN :: f32(64)

@(private) browser_contents :: proc(body, footer: bf.Element, p: ^Picker, th: core.Theme, list_height: f32) {
	visible, count := visible_rows(p)
	// Rows render and activate after the view may have changed again, so they keep this frame's order.
	shown := bf.frame_slice(body.ui, int, len(visible)) if visible != nil else nil
	copy(shown, visible)
	actions := bf.frame_new(footer.ui, Footer_Ctx)
	actions^ = {p, p.generation, body.ui}
	c := th.colors
	btn_h := min(core.control_height(th), f32(26))
	header_h := max(th.font.caption + 8, f32(20))
	nav_style := bf.Style{height = btn_h, padding = bf.xy(th.space.sm, 0), gap = th.space.sm, font_size = th.font.caption}
	path := current_path(p)
	at_root := picker_parent_path(p, path) == path

	top := bf.div(body, {align = .Stretch, gap = th.space.xs})
	path_style := bf.Style{grow = 1, shrink = 1, min_width = 120, height = btn_h, on_event = path_event, user = actions}
	// Below 600 the path field takes a row of its own.
	narrow := body.ui.viewport.w < 600
	bar := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs, clip = true})
	browser_nav_buttons(bar, th, p, actions, nav_style, at_root)
	if narrow {
		bf.div(bar, {grow = 1})
	} else {
		controls.text_field(bar, th, bf.sub(p.id, Picker_Part.Item, 1), &p.path,
			{placeholder = "Folder path", style = path_style})
	}
	refresh_s := nav_style
	browser_bind(&refresh_s, actions, .Refresh)
	controls.button(bar, th, bf.sub(p.id, Picker_Part.Item, 9), "Refresh", .Flat, refresh_s)
	if narrow {
		path_row := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs})
		path_style.min_width = 100
		controls.text_field(path_row, th, bf.sub(p.id, Picker_Part.Item, 1), &p.path,
			{placeholder = "Folder path", style = path_style})
	}

	parts := picker_crumb_parts(p, path, bf.frame_allocator(body.ui))
	crumb_offset := max(0, len(parts) - 3)
	crumb_ctx := bf.frame_new(body.ui, Crumb_Ctx)
	crumb_ctx^ = {p, p.generation, crumb_offset}
	crumbs := bf.div(top, {direction = .Row, align = .Center, clip = true})
	if crumb_offset > 0 {
		bf.label(crumbs, "…", {shrink = 0, fg = c.muted, font_size = th.font.caption, padding = bf.xy(th.space.xs, 0)})
	}
	layout.breadcrumbs(crumbs, th, bf.sub(p.id, Picker_Part.Breadcrumb), parts[crumb_offset:], &p.crumb,
		{shrink = 1, on_click = browser_crumb, user = crumb_ctx})

	search_row := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs, clip = true})
	search_style := bf.Style{grow = 1, shrink = 1, min_width = 80, height = btn_h, on_event = search_event, user = actions}
	controls.text_field(search_row, th, bf.sub(p.id, Picker_Part.Item, 10), &p.search,
		{placeholder = "Search", icon = .Search, style = search_style})
	clear_s := nav_style
	clear_s.disabled = len(edit.value(&p.search)) == 0
	browser_bind(&clear_s, actions, .Clear_Search)
	controls.button(search_row, th, bf.sub(p.id, Picker_Part.Item, 11), "Clear", .Flat, clear_s)
	hidden_s := nav_style
	browser_bind(&hidden_s, actions, .Hidden)
	controls.button(search_row, th, bf.sub(p.id, Picker_Part.Item, 12), "Hidden",
		.Tonal if p.lister.show_hidden else .Flat, hidden_s)

	wide_places := len(p.shortcuts) > 0 && body.ui.viewport.w >= 720
	if len(p.shortcuts) > 0 && !wide_places {
		places := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs, clip = true})
		browser_places(places, th, p, path, false, btn_h - 2)
	}

	invalid_name := p.mode != .Directory && p.filename.bytes != nil && len(edit.value(&p.filename)) > 0 && !picker_valid_filename(p, edit.value(&p.filename))
	if p.error != "" && !p.listing_error && !(invalid_name && p.error == "Enter a valid file name") {
		overlays.status_banner(body, th, .Danger, p.error)
	}
	if !p.listing_error && p.truncated {
		overlays.status_banner(body, th, .Warning, "Some entries were hidden")
	}

	show_list := !p.listing_error && !p.pending && count > 0
	main_style := bf.Style{direction = .Row, align = .Stretch, gap = th.space.sm, clip = true}
	if list_height <= 0 do main_style.grow, main_style.shrink = 1, 1
	main := bf.div(body, main_style)
	if wide_places {
		// The inset well sets the Places apart from the list without a divider.
		rail_style := bf.Style{width = 132, shrink = 0, align = .Stretch, gap = th.space.xs, clip = true,
			bg = c.inset, radius = th.radii.medium, padding = bf.all(th.space.xs)}
		// Cap to the list side so many shortcuts scroll without inflating main height.
		if list_height > 0 do rail_style.max_height = list_height + (header_h + th.space.xs if show_list else 0)
		rail := bf.div(main, rail_style)
		bf.label(rail, "Places", {shrink = 0, padding = bf.xy(th.space.sm, th.space.xs), fg = c.muted, font_size = th.font.caption})
		places_scroll := overlays.scroll_view(rail, th, bf.sub(p.id, Picker_Part.Item, 16), {gap = th.space.xs})
		browser_places(places_scroll, th, p, path, true, btn_h - 2)
	}

	content_col := bf.div(main, {align = .Stretch, grow = 1, shrink = 1, gap = th.space.xs, clip = true})
	state_style := bf.Style{min_height = list_height} if list_height > 0 else bf.Style{}
	if p.listing_error {
		slot := overlays.empty_state(content_col, th, "Could not load folder", p.error, state_style)
		retry_s := bf.Style{height = btn_h, padding = bf.xy(th.space.md, 0), font_size = th.font.caption}
		browser_bind(&retry_s, actions, .Refresh)
		controls.button(slot, th, bf.sub(p.id, Picker_Part.Item, 15), "Retry", .Tonal, retry_s)
	} else if p.pending {
		overlays.empty_state(content_col, th, "Checking file" if p.checking_file else "Loading folder", style = state_style)
	} else if count == 0 {
		empty_title := "Folder is empty"
		if len(edit.value(&p.search)) > 0 {
			empty_title = "No matching items"
		} else if len(p.entries) > 0 {
			empty_title = "No subfolders" if p.mode == .Directory else "No matching files"
		}
		overlays.empty_state(content_col, th, empty_title, style = state_style)
	} else {
		header := bf.div(content_col, {direction = .Row, align = .Center, gap = th.space.md})
		// Match core/rows md padding and md gap so headings line up over file names.
		name_s := bf.Style{
			grow = 1, shrink = 1, height = header_h, justify = .Start, text_align = .Start,
			padding = {left = th.space.md + ROW_ICON_SLOT + th.space.md, right = th.space.xs},
		}
		browser_heading(header, th, p, actions, .Name, name_s)
		size_s := bf.Style{
			shrink = 0, height = header_h, min_width = SIZE_COLUMN, justify = .End, text_align = .End,
			padding = {left = th.space.sm, right = th.space.md},
		}
		browser_heading(header, th, p, actions, .Size, size_s)
		ctx := bf.frame_new(content_col.ui, Row_Ctx)
		theme_key := bf.hash_values(core.row_theme_key(th), th.density, th.space.sm, th.space.xs,
			th.radii.small, th.font.body)
		ctx^ = {p, th, shown, p.generation, theme_key}
		list_style := bf.Style{clip = true, on_event = browser_list_event, user = actions}
		data.list_view(content_col, th, bf.sub(p.id, Picker_Part.List), count, row_render,
			{height = max(0, list_height), user = ctx, cursor = &p.selected, activate = row_activate,
			revision = row_revision, style = list_style})
	}

	filter_hint := "Folders only" if p.mode == .Directory else (strings.join(p.filter, ", ", bf.frame_allocator(body.ui)) if len(p.filter) > 0 else "")
	show_count := !p.pending && !p.listing_error
	if filter_hint != "" || show_count {
		meta := bf.div(content_col, {direction = .Row, align = .Center, justify = .End, gap = th.space.md,
			padding = bf.xy(th.space.md, 0), clip = true})
		if filter_hint != "" {
			bf.label(meta, filter_hint, {shrink = 1, clip = true, text_align = .End, fg = c.muted, font_size = th.font.caption})
		}
		if show_count {
			total := len(p.entries)
			count_text := fmt.tprintf("%d/%d items", count, total) if (len(p.search.bytes) > 0 && count != total) else ("1 item" if count == 1 else fmt.tprintf("%d items", count))
			bf.label(meta, count_text, {shrink = 0, text_align = .End, fg = c.muted, font_size = th.font.caption})
		}
	}

	if p.mode != .Directory {
		name_row := bf.div(body, {direction = .Row, align = .Center, gap = th.space.sm})
		bf.label(name_row, "File name", {shrink = 0, fg = c.muted, font_size = th.font.caption})
		name_style := bf.Style{grow = 1, shrink = 1, min_width = 100, height = btn_h, on_event = filename_event, user = actions}
		controls.text_field(name_row, th, bf.sub(p.id, Picker_Part.Item, 2), &p.filename,
			{placeholder = "Enter a file name", style = name_style})
		if invalid_name {
			overlays.status_banner(body, th, .Danger, "Enter a valid file name")
		}
	}

	controls.button(footer, th, bf.sub(p.id, Picker_Part.Item, 5), "Cancel", .Flat,
		{on_click = on_cancel, user = actions})
	label := "Select"
	if p.mode == .Open_File do label = "Open"
	if p.mode == .Save_File do label = "Save"
	controls.button(footer, th, bf.sub(p.id, Picker_Part.Item, 6), label, .Filled,
		{disabled = p.pending || p.listing_error || !choose_enabled(p), on_click = on_choose, user = actions})
}

// Icon plus word, so each control keeps a text name for assistive tech.
@(private) browser_nav_buttons :: proc(parent: bf.Element, th: core.Theme, p: ^Picker, actions: ^Footer_Ctx, base: bf.Style, at_root: bool) {
	back_s := base
	back_s.disabled = !can_back(p)
	browser_bind(&back_s, actions, .Back)
	controls.button(parent, th, bf.sub(p.id, Picker_Part.Item, 7), "Back", .Flat, back_s, .Left)
	fwd_s := base
	fwd_s.disabled = !can_forward(p)
	browser_bind(&fwd_s, actions, .Forward)
	controls.button(parent, th, bf.sub(p.id, Picker_Part.Item, 8), "Forward", .Flat, fwd_s, .Right)
	up_s := base
	up_s.disabled, up_s.on_click, up_s.user = at_root, on_up, p
	controls.button(parent, th, bf.sub(p.id, Picker_Part.Item, 3), "Up", .Flat, up_s, .Up)
}

// One Place in the sidebar: a folder mark and a name. The Place for the current folder is highlighted.
@(private) browser_place :: proc(rail: bf.Element, th: core.Theme, id: u64, shortcut: Shortcut, active: bool, height: f32, on_click: proc(user: rawptr, id: u64), user: rawptr) {
	c := th.colors
	bg := c.selected if active else core.CLEAR
	hover := core.mix(c.selected, c.text, 0.12) if active else c.hover
	pressed := core.mix(c.selected, c.canvas, 0.25) if active else c.pressed
	item := bf.div(rail, {direction = .Row, align = .Center, gap = th.space.sm, height = height, shrink = 0, clip = true,
		padding = bf.xy(th.space.sm, 0), radius = th.radii.small,
		bg = bg, hover = hover, pressed = pressed, focus = c.accent,
		id = id, focusable = true, on_click = on_click, user = user})
	controls.file_icon(item, th, shortcut.label, true, active)
	bf.label(item, shortcut.label, {grow = 1, shrink = 1, clip = true, justify = .Start, text_align = .Start,
		font_size = th.font.caption, fg = c.text if active else c.muted})
}

// A column heading that sorts by it and shows the direction.
@(private) browser_heading :: proc(
	header: bf.Element, th: core.Theme, p: ^Picker, actions: ^Footer_Ctx, sort: Sort, style: bf.Style,
) {
	// button_from keeps a .Start justify and text_align, which a merge would read as unset.
	s := controls.button_style(th, .Ghost)
	s.justify, s.text_align, s.padding, s.height = style.justify, style.text_align, style.padding, style.height
	s.grow, s.shrink, s.min_width, s.font_size = style.grow, style.shrink, style.min_width, th.font.caption
	s.fg = th.colors.text if p.sort == sort else th.colors.muted
	browser_bind(&s, actions, .Sort_Name if sort == .Name else .Sort_Size)
	arrow := ""
	if p.sort == sort do arrow = " ↓" if p.descending else " ↑"
	id := bf.sub(p.id, Picker_Part.Item, 13 if sort == .Name else 14)
	controls.button_from(header, id, core.fstr(header.ui, "%v%s", sort, arrow), s)
}

// The shortcuts, as a column in the Places rail or as chips in a row.
@(private) browser_places :: proc(
	parent: bf.Element, th: core.Theme, p: ^Picker, path: string, rail: bool, height: f32,
) {
	for shortcut, i in p.shortcuts {
		ctx := bf.frame_new(parent.ui, Shortcut_Ctx)
		ctx^ = {p, i, p.generation}
		active := filename_equal(shortcut.path, path)
		id := bf.sub(p.id, Picker_Part.Item, u64(100 + i))
		if rail {
			browser_place(parent, th, id, shortcut, active, height, on_shortcut, ctx)
		} else {
			controls.button(parent, th, id, shortcut.label, .Tonal if active else .Ghost, {
				height = height, min_width = 40, shrink = 1, clip = true, padding = bf.xy(th.space.sm, 0),
				font_size = th.font.caption, on_click = on_shortcut, user = ctx,
			})
		}
	}
}

@(private) browser_list_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	p := browser_action_picker(user)
	if p == nil do return true
	c := cast(^Footer_Ctx)user
	if ev.kind == .Key_Down && ev.key == .Backspace && !ev.ctrl && !ev.super && !ev.alt && !ev.shift {
		on_up(p, 0)
		return true
	}
	return keyboard_shortcut(p, c.ui, ev)
}

@(private) browser_action_picker :: proc(user: rawptr) -> ^Picker {
	c := cast(^Footer_Ctx)user
	if c == nil || c.picker == nil do return nil
	return c.picker if c.picker.open && c.picker.generation == c.generation else nil
}

@(private) Crumb_Ctx :: struct {
	picker:     ^Picker,
	generation: u64,
	offset:     int,
}

@(private) browser_crumb :: proc(user: rawptr, id: u64) {
	c := cast(^Crumb_Ctx)user
	if c == nil || c.picker == nil || !c.picker.open || c.picker.generation != c.generation do return
	if c.picker.crumb < 0 do return
	c.picker.crumb += c.offset
	on_crumb(c.picker, id)
}
@(private) Browser_Action :: enum {Back, Forward, Refresh, Hidden, Clear_Search, Sort_Name, Sort_Size}

@(private) Action_Ctx :: struct {
	footer: ^Footer_Ctx,
	action: Browser_Action,
}

@(private) browser_bind :: proc(s: ^bf.Style, footer: ^Footer_Ctx, action: Browser_Action) {
	ctx := bf.frame_new(footer.ui, Action_Ctx)
	ctx^ = {footer, action}
	s.on_click, s.user = browser_act, ctx
}

// Ignored once the picker has closed or listed another folder.
@(private) browser_act :: proc(user: rawptr, _: u64) {
	c := cast(^Action_Ctx)user
	p := browser_action_picker(c.footer)
	if p == nil do return
	switch c.action {
	case .Back:         back(p)
	case .Forward:      forward(p)
	case .Refresh:      refresh(p)
	case .Hidden:       toggle_hidden(p)
	case .Clear_Search: clear_search(p)
	case .Sort_Name:    set_sort(p, .Name)
	case .Sort_Size:    set_sort(p, .Size)
	}
}
