package picker

import bf "bifrost:."
import "bifrost:edit"
import ui ".."
import "core:fmt"
import "core:strings"

@(private) browser_contents :: proc(body, footer: bf.Element, p: ^Picker, th: ui.Theme, list_height: f32) {
	visible, count := visible_rows(p)
	actions := bf.frame_new(footer.ui, Footer_Ctx)
	actions^ = {p, p.generation, body.ui}
	c := th.colors
	btn_h := min(ui.control_height(th), f32(26))
	header_h := max(th.font.caption + 8, f32(20))
	nav_style := bf.Style{height = btn_h, padding = bf.xy(th.space.md, 0), font_size = th.font.caption}
	path := current_path(p)
	at_root := parent_path(path) == path

	top := bf.div(body, {align = .Stretch, gap = th.space.xs})
	path_style := bf.Style{grow = 1, shrink = 1, min_width = 120, height = btn_h, on_event = path_event, user = actions}
	if body.ui.viewport.w >= 600 {
		toolbar := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs})
		browser_nav_buttons(toolbar, th, p, actions, nav_style, at_root)
		ui.text_field(toolbar, th, bf.sub(p.id, Picker_Part.Item, 1), &p.path,
			{placeholder = "Folder path", style = path_style})
		refresh_s := nav_style
		refresh_s.on_click, refresh_s.user = browser_refresh, actions
		ui.button(toolbar, th, bf.sub(p.id, Picker_Part.Item, 9), "Refresh", .Flat, refresh_s)
	} else {
		nav_row := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs})
		browser_nav_buttons(nav_row, th, p, actions, nav_style, at_root)
		bf.div(nav_row, {grow = 1})
		refresh_s := nav_style
		refresh_s.on_click, refresh_s.user = browser_refresh, actions
		ui.button(nav_row, th, bf.sub(p.id, Picker_Part.Item, 9), "Refresh", .Flat, refresh_s)
		path_row := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs})
		path_style.min_width = 100
		ui.text_field(path_row, th, bf.sub(p.id, Picker_Part.Item, 1), &p.path,
			{placeholder = "Folder path", style = path_style})
	}

	parts := path_parts(path, bf.frame_allocator(body.ui))
	crumb_offset := max(0, len(parts) - 3)
	crumb_ctx := bf.frame_new(body.ui, Crumb_Ctx)
	crumb_ctx^ = {p, p.generation, crumb_offset}
	crumbs := bf.div(top, {direction = .Row, align = .Center, clip = true})
	if crumb_offset > 0 {
		bf.label(crumbs, "…", {shrink = 0, fg = c.muted, font_size = th.font.caption, padding = bf.xy(th.space.xs, 0)})
	}
	ui.breadcrumbs(crumbs, th, bf.sub(p.id, Picker_Part.Breadcrumb), parts[crumb_offset:], &p.crumb,
		{shrink = 1, on_click = browser_crumb, user = crumb_ctx})

	search_row := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs})
	search_style := bf.Style{grow = 1, shrink = 1, min_width = 100, height = btn_h, on_event = search_event, user = actions}
	ui.text_field(search_row, th, bf.sub(p.id, Picker_Part.Item, 10), &p.search,
		{placeholder = "Search files", icon = .Search, style = search_style})
	clear_s := nav_style
	clear_s.disabled = len(edit.value(&p.search)) == 0
	clear_s.on_click, clear_s.user = browser_clear_search, actions
	ui.button(search_row, th, bf.sub(p.id, Picker_Part.Item, 11), "Clear", .Flat, clear_s)
	hidden_s := nav_style
	hidden_s.on_click, hidden_s.user = browser_hidden, actions
	ui.button(search_row, th, bf.sub(p.id, Picker_Part.Item, 12),
		"Hidden: on" if p.lister.show_hidden else "Hidden: off",
		.Tonal if p.lister.show_hidden else .Flat, hidden_s)

	wide_places := len(p.shortcuts) > 0 && body.ui.viewport.w >= 720
	if len(p.shortcuts) > 0 && !wide_places {
		places := bf.div(top, {direction = .Row, align = .Center, gap = th.space.xs, clip = true})
		for shortcut, i in p.shortcuts {
			ctx := bf.frame_new(places.ui, Shortcut_Ctx)
			ctx^ = {{p, i}, p.generation}
			ui.button(places, th, bf.sub(p.id, Picker_Part.Item, u64(100+i)), shortcut.label, .Ghost,
				{height = btn_h - 2, min_width = 40, shrink = 1, clip = true, padding = bf.xy(th.space.sm, 0),
				font_size = th.font.caption, on_click = on_shortcut, user = ctx})
		}
	}

	invalid_name := p.mode != .Directory && p.filename.bytes != nil && len(edit.value(&p.filename)) > 0 && !valid_filename(edit.value(&p.filename))
	if p.error != "" && !p.listing_error && !(invalid_name && p.error == "Enter a valid file name") {
		ui.status_banner(body, th, .Danger, p.error)
	}
	if !p.listing_error && p.truncated {
		ui.status_banner(body, th, .Warning, "Some entries were hidden")
	}

	main_style := bf.Style{direction = .Row, align = .Stretch, gap = th.space.sm, clip = true}
	if list_height <= 0 do main_style.grow, main_style.shrink = 1, 1
	main := bf.div(body, main_style)
	if wide_places {
		rail := bf.div(main, {width = 132, shrink = 0, align = .Stretch, gap = th.space.xs, clip = true})
		bf.label(rail, "Places", {padding = bf.xy(th.space.sm, th.space.xs), fg = c.muted, font_size = th.font.caption})
		for shortcut, i in p.shortcuts {
			ctx := bf.frame_new(rail.ui, Shortcut_Ctx)
			ctx^ = {{p, i}, p.generation}
			browser_link_button(rail, th, bf.sub(p.id, Picker_Part.Item, u64(100+i)), shortcut.label,
				{height = btn_h - 2, padding = bf.xy(th.space.sm, 0), justify = .Start, text_align = .Start,
				font_size = th.font.caption, clip = true, on_click = on_shortcut, user = ctx})
		}
		ui.divider(main, th, vertical = true)
	}

	content_col := bf.div(main, {align = .Stretch, grow = 1, shrink = 1, gap = th.space.xs, clip = true})
	state_style := bf.Style{min_height = list_height} if list_height > 0 else bf.Style{}
	if p.listing_error {
		slot := ui.empty_state(content_col, th, "Could not load this folder", p.error, state_style)
		ui.button(slot, th, bf.sub(p.id, Picker_Part.Item, 15), "Retry", .Tonal,
			{height = btn_h, padding = bf.xy(th.space.md, 0), font_size = th.font.caption, on_click = browser_refresh, user = actions})
	} else if p.pending {
		ui.empty_state(content_col, th, "Loading folder", style = state_style)
	} else if count == 0 {
		empty_title := "Folder is empty"
		if len(edit.value(&p.search)) > 0 {
			empty_title = "No files match your search"
		} else if len(p.entries) > 0 {
			empty_title = "No subfolders" if p.mode == .Directory else "No matching files"
		}
		ui.empty_state(content_col, th, empty_title, style = state_style)
	} else {
		header := bf.div(content_col, {direction = .Row, align = .Center, gap = th.space.xs})
		name_direction := ""
		if p.sort == .Name do name_direction = " ↑" if !p.descending else " ↓"
		browser_link_button(header, th, bf.sub(p.id, Picker_Part.Item, 13),
			fmt.tprintf("Name%s", name_direction),
			{grow = 1, shrink = 1, height = header_h, padding = {left = th.space.md, right = th.space.xs},
			justify = .Start, text_align = .Start, font_size = th.font.caption,
			fg = c.text if p.sort == .Name else c.muted, on_click = browser_sort_name, user = actions})
		size_direction := ""
		if p.sort == .Size do size_direction = " ↑" if !p.descending else " ↓"
		browser_link_button(header, th, bf.sub(p.id, Picker_Part.Item, 14),
			fmt.tprintf("Size%s", size_direction),
			{shrink = 0, height = header_h, padding = {left = th.space.sm, right = th.space.md},
			justify = .End, text_align = .End, font_size = th.font.caption,
			fg = c.text if p.sort == .Size else c.muted, on_click = browser_sort_size, user = actions})
		rows := Row_Ctx{p, th, visible, p.generation}
		ctx := bf.frame_new(content_col.ui, Row_Ctx)
		ctx^ = rows
		list_style := bf.Style{clip = true, on_event = browser_list_event, user = actions}
		ui.list_view(content_col, th, bf.sub(p.id, Picker_Part.List), count, row_render,
			{height = max(0, list_height), user = ctx, cursor = &p.selected, activate = row_activate, revision = row_revision, style = list_style})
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
		name_style := bf.Style{grow = 1, shrink = 1, min_width = 120, height = btn_h, on_event = filename_event, user = actions}
		ui.text_field(name_row, th, bf.sub(p.id, Picker_Part.Item, 2), &p.filename,
			{placeholder = "Enter a file name", style = name_style})
		if invalid_name {
			ui.status_banner(body, th, .Danger, "Enter a valid file name")
		}
	}

	ui.button(footer, th, bf.sub(p.id, Picker_Part.Item, 5), "Cancel", .Flat,
		{on_click = on_cancel, user = actions})
	label := "Select folder"
	if p.mode == .Open_File do label = "Open"
	if p.mode == .Save_File do label = "Save"
	ui.button(footer, th, bf.sub(p.id, Picker_Part.Item, 6), label, .Filled,
		{disabled = p.pending || p.listing_error || !choose_enabled(p), on_click = on_choose, user = actions})
}

@(private) browser_nav_buttons :: proc(parent: bf.Element, th: ui.Theme, p: ^Picker, actions: ^Footer_Ctx, base: bf.Style, at_root: bool) {
	back_s := base
	back_s.disabled, back_s.on_click, back_s.user = !can_back(p), browser_back, actions
	ui.button(parent, th, bf.sub(p.id, Picker_Part.Item, 7), "Back", .Flat, back_s)
	fwd_s := base
	fwd_s.disabled, fwd_s.on_click, fwd_s.user = !can_forward(p), browser_forward, actions
	ui.button(parent, th, bf.sub(p.id, Picker_Part.Item, 8), "Forward", .Flat, fwd_s)
	up_s := base
	up_s.disabled, up_s.on_click, up_s.user = at_root, on_up, p
	ui.button(parent, th, bf.sub(p.id, Picker_Part.Item, 3), "Up", .Flat, up_s)
}

// Bypasses style_apply because Text_Align.Start and Justify.Start are zero values.
@(private) browser_link_button :: proc(parent: bf.Element, th: ui.Theme, id: u64, text: string, style: bf.Style) {
	s := ui.button_style(th, .Ghost)
	s.justify, s.text_align = style.justify, style.text_align
	s.padding, s.height, s.font_size = style.padding, style.height, style.font_size
	if style.fg != {} do s.fg = style.fg
	s.grow, s.shrink, s.clip = style.grow, style.shrink, style.clip
	s.id, s.focusable = id, true
	s.on_click, s.user = style.on_click, style.user
	bf.label(parent, text, s)
}

@(private) browser_list_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	p := browser_action_picker(user)
	if p == nil do return true
	c := cast(^Footer_Ctx)user
	return keyboard_shortcut(p, c.ui, ev)
}

@(private) browser_action_picker :: proc(user: rawptr) -> ^Picker {
	c := cast(^Footer_Ctx)user
	if c == nil || c.picker == nil do return nil
	return c.picker if c.picker.open && c.picker.generation == c.generation else nil
}

@(private) Crumb_Ctx :: struct { picker: ^Picker, generation: u64, offset: int }

@(private) browser_crumb :: proc(user: rawptr, id: u64) {
	c := cast(^Crumb_Ctx)user
	if c == nil || c.picker == nil || !c.picker.open || c.picker.generation != c.generation do return
	if c.picker.crumb < 0 do return
	c.picker.crumb += c.offset
	on_crumb(c.picker, id)
}
@(private) browser_back :: proc(user: rawptr, _: u64) { if p := browser_action_picker(user); p != nil do back(p) }
@(private) browser_forward :: proc(user: rawptr, _: u64) { if p := browser_action_picker(user); p != nil do forward(p) }
@(private) browser_refresh :: proc(user: rawptr, _: u64) { if p := browser_action_picker(user); p != nil do refresh(p) }
@(private) browser_hidden :: proc(user: rawptr, _: u64) { if p := browser_action_picker(user); p != nil do toggle_hidden(p) }
@(private) browser_clear_search :: proc(user: rawptr, _: u64) { if p := browser_action_picker(user); p != nil do clear_search(p) }
@(private) browser_sort_name :: proc(user: rawptr, _: u64) { if p := browser_action_picker(user); p != nil do set_sort(p, .Name) }
@(private) browser_sort_size :: proc(user: rawptr, _: u64) { if p := browser_action_picker(user); p != nil do set_sort(p, .Size) }
