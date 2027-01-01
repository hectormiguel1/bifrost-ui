// Overlays & commands gallery page: menus, palette, shortcuts, dialogs, sheets, and feedback.
package gallery

import bf "shared:bifrost"
import ui "../.."
import "core:fmt"
import "core:time"

@(private = "file")
OVERLAYS_ID_TAB :: u64(50000)
@(private = "file")
OVERLAYS_ID_MENU_BAR :: u64(50001)
@(private = "file")
OVERLAYS_ID_DROPDOWN :: u64(50002)
@(private = "file")
OVERLAYS_ID_SPLIT :: u64(50003)
@(private = "file")
OVERLAYS_ID_POPUP_BTN :: u64(50004)
@(private = "file")
OVERLAYS_ID_POPUP_MENU :: u64(50005)
@(private = "file")
OVERLAYS_ID_CONTEXT :: u64(50006)
@(private = "file")
OVERLAYS_ID_TIP_INSTANT :: u64(50007)
@(private = "file")
OVERLAYS_ID_TIP_DELAYED :: u64(50008)
@(private = "file")
OVERLAYS_ID_PALETTE_BTN :: u64(50009)
@(private = "file")
OVERLAYS_ID_PALETTE :: u64(50010)
@(private = "file")
OVERLAYS_ID_SCOPE :: u64(50011)
@(private = "file")
OVERLAYS_ID_RECORDER :: u64(50012)
@(private = "file")
OVERLAYS_ID_ACT_NEW :: u64(50013)
@(private = "file")
OVERLAYS_ID_ACT_GRID :: u64(50014)
@(private = "file")
OVERLAYS_ID_ACT_RESET :: u64(50015)

@(private = "file")
OVERLAYS_ID_OPEN_DIALOG :: u64(50020)
@(private = "file")
OVERLAYS_ID_OPEN_DRAWER :: u64(50021)
@(private = "file")
OVERLAYS_ID_OPEN_SIDE :: u64(50022)
@(private = "file")
OVERLAYS_ID_OPEN_BOTTOM :: u64(50023)
@(private = "file")
OVERLAYS_ID_DIALOG :: u64(50024)
@(private = "file")
OVERLAYS_ID_REMEMBER :: u64(50025)
@(private = "file")
OVERLAYS_ID_DIALOG_KEEP :: u64(50026)
@(private = "file")
OVERLAYS_ID_DIALOG_DISCARD :: u64(50027)
@(private = "file")
OVERLAYS_ID_DRAWER :: u64(50028)
@(private = "file")
OVERLAYS_ID_DRAWER_CLOSE :: u64(50029)
@(private = "file")
OVERLAYS_ID_SIDE_SHEET :: u64(50030)
@(private = "file")
OVERLAYS_ID_SIDE_CLOSE :: u64(50031)
@(private = "file")
OVERLAYS_ID_BOTTOM_SHEET :: u64(50032)
@(private = "file")
OVERLAYS_ID_BOTTOM_CLOSE :: u64(50033)
@(private = "file")
OVERLAYS_ID_INLINE_MODAL :: u64(50034)
@(private = "file")
OVERLAYS_ID_INLINE_REMEMBER :: u64(50035)
@(private = "file")
OVERLAYS_ID_INLINE_KEEP :: u64(50036)
@(private = "file")
OVERLAYS_ID_INLINE_DISCARD :: u64(50037)
@(private = "file")
OVERLAYS_ID_SHEETS_RESET :: u64(50038)
@(private = "file")
OVERLAYS_ID_OPEN_DIALOG_BTN :: u64(50039)

@(private = "file")
OVERLAYS_ID_TOAST_BTN :: u64(50040)
@(private = "file")
OVERLAYS_ID_TIMED_BTN :: u64(50041)
@(private = "file")
OVERLAYS_ID_SNACKBAR_BTN :: u64(50042)
@(private = "file")
OVERLAYS_ID_TOAST :: u64(50043)
@(private = "file")
OVERLAYS_ID_TOAST_ACT :: u64(50044)
@(private = "file")
OVERLAYS_ID_TIMED_TOAST :: u64(50045)
@(private = "file")
OVERLAYS_ID_TIMED_ACT :: u64(50046)
@(private = "file")
OVERLAYS_ID_SNACKBAR :: u64(50047)
@(private = "file")
OVERLAYS_ID_SNACKBAR_ACT :: u64(50048)
@(private = "file")
OVERLAYS_ID_PROG_DEC :: u64(50049)
@(private = "file")
OVERLAYS_ID_PROG_INC :: u64(50050)
@(private = "file")
OVERLAYS_ID_EMPTY_RETRY :: u64(50051)
@(private = "file")
OVERLAYS_ID_BANNER_ACT :: u64(50052)

@(private = "file")
OVERLAYS_TABS := [?]string{"Menus & palette", "Dialogs & sheets", "Feedback"}

@(private = "file")
OVERLAYS_MENU_ITEMS := [?]ui.Option{
	{label = "Open project", detail = "Ctrl+O", category = "File"},
	{label = "Save all", detail = "Ctrl+Shift+S", category = "File"},
	{label = "Export review", detail = "Ctrl+E", category = "File"},
	{label = "Duplicate scene", detail = "Ctrl+D", category = "Edit"},
}

@(private = "file")
OVERLAYS_EXPORT_ITEMS := [?]ui.Option{
	{label = "Review bundle (.zip)", detail = "Assets + notes"},
	{label = "Image sequence (.png)", detail = "Lossless"},
	{label = "Web preview (.html)", detail = "Read-only"},
}

@(private = "file")
OVERLAYS_CONTEXT_ITEMS := [?]ui.Option{
	{label = "Inspect asset", detail = "Enter"},
	{label = "Rename", detail = "F2"},
	{separator = true},
	{label = "Copy link", detail = "Ctrl+L"},
	{label = "Archive", tone = .Warning},
}

@(private = "file")
OVERLAYS_POPUP_ITEMS := [?]ui.Option{
	{label = "Add camera", detail = "View"},
	{label = "Add key light", detail = "Lighting"},
	{label = "Insert reference", detail = "Assets"},
	{separator = true},
	{label = "Frame selection", detail = "F"},
}

@(private = "file")
OVERLAYS_PALETTE_ITEMS := [?]ui.Option{
	{label = "Toggle grid", category = "View", description = "Show or hide the alignment grid", detail = "Ctrl+G"},
	{label = "New scene", category = "File", description = "Create a blank scene in this project", detail = "Ctrl+N"},
	{label = "Save project", category = "File", description = "Write pending scene changes to disk", detail = "Ctrl+S"},
	{label = "Rename selected asset", category = "Assets", description = "Edit the active asset name"},
	{label = "Export current scene", category = "Project", description = "Build a review package", detail = "Ctrl+E"},
}

Overlays :: struct {
	tab:              int,
	dropdown_pick:    int,
	export_pick:      int,
	context_pick:     int,
	popup_pick:       int,
	command_pick:     int,
	export_count:     int,
	action_count:     int,
	show_grid:        bool,
	remember_discard: bool,
	dialog_open:      bool,
	drawer_open:      bool,
	side_sheet_open:  bool,
	sheet_open:       bool,
	toast_open:       bool,
	timed_toast_open: bool,
	snackbar_open:    bool,
	palette_open:     bool,
	progress:         f32,
	shortcut:         ui.Shortcut,
	popup_anchor:     bf.Rect,
	last_action:      string,
	actions:          [4]ui.Action,
}

@(private = "file")
overlays_action_new :: proc(user: rawptr) {
	d := cast(^Overlays)user
	d.action_count += 1
	d.last_action = "New scene"
}

@(private = "file")
overlays_action_save :: proc(user: rawptr) {
	d := cast(^Overlays)user
	d.action_count += 1
	d.last_action = "Save project"
	d.snackbar_open = true
}

@(private = "file")
overlays_action_grid :: proc(user: rawptr) {
	d := cast(^Overlays)user
	d.show_grid = !d.show_grid
	d.action_count += 1
	d.last_action = "Grid shown" if d.show_grid else "Grid hidden"
}

@(private = "file")
overlays_action_grid_checked :: proc(user: rawptr) -> bool {
	return (cast(^Overlays)user).show_grid
}

@(private = "file")
overlays_action_export :: proc(user: rawptr) {
	d := cast(^Overlays)user
	d.export_count += 1
	d.last_action = "Export queued"
	d.timed_toast_open = true
}

@(private = "file")
overlays_split_click :: proc(user: rawptr, _: u64) {
	overlays_action_export(user)
}

@(private = "file")
overlays_popup_paint :: proc(c: bf.Canvas, user: rawptr) {
	ctx := cast(^Popup_Open_Ctx)user
	ctx.d.popup_anchor = c.bounds
}

@(private = "file")
overlays_popup_open :: proc(user: rawptr, _: u64) {
	ctx := cast(^Popup_Open_Ctx)user
	ui.menu_open(ctx.ui, OVERLAYS_ID_POPUP_MENU, ctx.d.popup_anchor)
}

@(private = "file")
Popup_Open_Ctx :: struct {
	ui: ^bf.UI,
	d:  ^Overlays,
}

@(private = "file")
overlays_shortcut_set :: proc(user: rawptr, sc: ui.Shortcut) {
	d := cast(^Overlays)user
	d.shortcut = sc
	d.last_action = "Shortcut updated"
}

@(private = "file")
overlays_reset :: proc(user: rawptr, _: u64) {
	d := cast(^Overlays)user
	d.dropdown_pick = 0
	d.export_pick = 0
	d.context_pick = -1
	d.popup_pick = -1
	d.command_pick = -1
	d.action_count = 0
	d.export_count = 0
	d.show_grid = true
	d.last_action = "State reset"
}

@(private = "file")
overlays_new_btn :: proc(user: rawptr, _: u64) {
	overlays_action_new(user)
}

@(private = "file")
overlays_grid_btn :: proc(user: rawptr, _: u64) {
	overlays_action_grid(user)
}

@(private = "file")
overlays_close_sheets :: proc(user: rawptr, _: u64) {
	d := cast(^Overlays)user
	d.dialog_open = false
	d.drawer_open = false
	d.side_sheet_open = false
	d.sheet_open = false
}

@(private = "file")
overlays_open_dialog :: proc(user: rawptr, _: u64) {
	(cast(^Overlays)user).dialog_open = true
}

@(private = "file")
overlays_prog_dec :: proc(user: rawptr, _: u64) {
	d := cast(^Overlays)user
	d.progress = clamp(d.progress - 0.1, 0, 1)
}

@(private = "file")
overlays_prog_inc :: proc(user: rawptr, _: u64) {
	d := cast(^Overlays)user
	d.progress = clamp(d.progress + 0.1, 0, 1)
}

@(private = "file")
overlays_trigger_timed :: proc(user: rawptr, _: u64) {
	(cast(^Overlays)user).timed_toast_open = true
}

@(private = "file")
overlays_pick_label :: proc(items: []ui.Option, idx: int) -> string {
	if idx < 0 || idx >= len(items) do return "None"
	if items[idx].separator do return "None"
	return items[idx].label
}

// Keep all modal flags closed at init so nothing blocks sidebar navigation.
overlays_init :: proc(d: ^Overlays) {
	d^ = {
		context_pick = -1,
		popup_pick   = -1,
		command_pick = -1,
		show_grid    = true,
		progress     = 0.68,
		shortcut     = {.G, ui.MOD_CTRL},
		last_action  = "Ready",
		actions = {
			{id = "new", label = "New scene", category = "File", description = "Create a scene", invoke = overlays_action_new},
			{id = "save", label = "Save project", category = "File", description = "Save all changes", invoke = overlays_action_save},
			{id = "grid", label = "Toggle grid", category = "View", description = "Show the alignment grid", invoke = overlays_action_grid, checked = overlays_action_grid_checked},
			{id = "export", label = "Export review", category = "File", description = "Queue review package", invoke = overlays_action_export},
		},
	}
	for &action in d.actions do action.user = d
}

overlays_destroy :: proc(d: ^Overlays) {
	d^ = {}
}

overlays_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Overlays) {
	for &action in d.actions do action.user = d

	commands := ui.commands_new(parent.ui)
	ui.commands_add(&commands, &d.actions[0], {.N, ui.MOD_CTRL}, .Menu)
	ui.commands_add(&commands, &d.actions[1], {.S, ui.MOD_CTRL}, .Menu)
	ui.commands_add(&commands, &d.actions[2], d.shortcut, .Editor)
	ui.commands_add(&commands, &d.actions[2], d.shortcut, .Menu)
	ui.commands_add(&commands, &d.actions[3], {.E, ui.MOD_CTRL}, .All)

	ui.tab_bar(parent, th, OVERLAYS_ID_TAB, OVERLAYS_TABS[:], &d.tab)
	grid := bf.div(parent, {direction = .Row, align = .Stretch, gap = 16, grow = 1})

	switch d.tab {
	case 0:
		overlays_tab_menus(grid, th, d, commands)
	case 1:
		overlays_tab_sheets(grid, th, d)
	case 2:
		overlays_tab_feedback(grid, th, d)
	}

	// Render active overlays outside the tab switch so launchers work from every tab.
	overlays_popups(parent.ui, th, d)
}

@(private = "file")
overlays_tab_menus :: proc(grid: bf.Element, th: ui.Theme, d: ^Overlays, commands: ui.Commands) {
	left := ui.column(grid, th, {gap = 16})
	mid := ui.column(grid, th, {gap = 16})
	right := ui.column(grid, th, {gap = 16})

	// Left column: menus, pickers, and tooltips.
	menus := section(left, th, "Menus & pickers")
	section_note(menus, th, "Category menus backed by persistent actions.")
	ui.menu_bar(menus, th, OVERLAYS_ID_MENU_BAR, commands)
	ui.dropdown(menus, th, OVERLAYS_ID_DROPDOWN, OVERLAYS_MENU_ITEMS[:], &d.dropdown_pick, {placeholder = "Choose an action", search = true, max_rows = 6})
	section_reading(menus, th, "Selected", overlays_pick_label(OVERLAYS_MENU_ITEMS[:], d.dropdown_pick))

	split_row := ui.row(menus, th)
	ui.split_button(split_row, th, OVERLAYS_ID_SPLIT, "Export", OVERLAYS_EXPORT_ITEMS[:], &d.export_pick, {
		placeholder = "Export format",
		style       = {on_click = overlays_split_click, user = d},
	})
	pop_ctx := bf.frame_new(menus.ui, Popup_Open_Ctx)
	pop_ctx^ = {menus.ui, d}
	ui.button(split_row, th, OVERLAYS_ID_POPUP_BTN, "Popup menu", .Outlined, {
		paint    = overlays_popup_paint,
		on_click = overlays_popup_open,
		user     = pop_ctx,
	})
	section_reading(menus, th, "Export format", overlays_pick_label(OVERLAYS_EXPORT_ITEMS[:], d.export_pick))
	section_reading(menus, th, "Popup pick", overlays_pick_label(OVERLAYS_POPUP_ITEMS[:], d.popup_pick))

	ctx := ui.context_menu(menus, th, OVERLAYS_ID_CONTEXT, OVERLAYS_CONTEXT_ITEMS[:], &d.context_pick, {
		width = 220,
		style = {
			direction    = .Row,
			align        = .Center,
			justify      = .Space_Between,
			padding      = bf.xy(12, 14),
			bg           = th.colors.inset,
			border       = th.colors.outline,
			border_width = 1,
			radius       = th.radii.medium,
		},
	})
	bf.label(ctx, "Right-click for asset actions", {fg = th.colors.muted, font_size = th.font.caption})
	ui.pill(ctx, th, overlays_pick_label(OVERLAYS_CONTEXT_ITEMS[:], d.context_pick), .Neutral)

	tips := section(left, th, "Tooltips")
	section_note(tips, th, "Separate targets prevent stacked hints.")
	tip_row := ui.row(tips, th)
	ui.button(tip_row, th, OVERLAYS_ID_TIP_INSTANT, "Instant tip", .Outlined)
	ui.button(tip_row, th, OVERLAYS_ID_TIP_DELAYED, "Delayed tip", .Tonal)
	ui.tooltip(tips.ui, th, OVERLAYS_ID_TIP_INSTANT, "Immediate hint shown on hover.")
	ui.hover_tooltip(tips.ui, th, OVERLAYS_ID_TIP_DELAYED, "Appears after resting for 500 ms.")

	// Middle column: command palette, scoped shortcuts, and shortcut recorder.
	cmd := section(mid, th, "Command palette")
	section_note(cmd, th, "Fuzzy-filtered action overlay with keyboard navigation.")
	cmd_head := ui.row(cmd, th, {justify = .Space_Between})
	ui.toggle_button(cmd_head, th, OVERLAYS_ID_PALETTE_BTN, "Open palette", &d.palette_open)
	ui.pill(cmd_head, th, "Grid On" if d.show_grid else "Grid Off", .Success if d.show_grid else .Neutral)
	section_reading(cmd, th, "Last action", d.last_action)
	section_reading(cmd, th, "Palette pick", overlays_pick_label(OVERLAYS_PALETTE_ITEMS[:], d.command_pick))
	section_reading(cmd, th, "Invocations", fmt.tprintf("%d actions · %d exports", d.action_count, d.export_count))
	quick := ui.action_row(cmd, th)
	ui.button(quick, th, OVERLAYS_ID_ACT_NEW, "New", .Flat, {on_click = overlays_new_btn, user = d})
	ui.button(quick, th, OVERLAYS_ID_ACT_GRID, "Grid", .Outlined, {on_click = overlays_grid_btn, user = d})
	ui.button(quick, th, OVERLAYS_ID_ACT_RESET, "Reset", .Ghost, {on_click = overlays_reset, user = d})

	sc_box := section(mid, th, "Shortcuts & scope")
	section_note(sc_box, th, "commands_scope routes Editor shortcuts when unfocused or focused inside.")
	scope := ui.commands_scope(sc_box, OVERLAYS_ID_SCOPE, commands, .Editor)
	scoped_card := bf.div(scope, {
		direction    = .Column,
		align        = .Stretch,
		gap          = 6,
		padding      = bf.all(10),
		bg           = th.colors.inset,
		border       = th.colors.divider,
		border_width = 1,
		radius       = th.radii.medium,
	})
	bf.label(scoped_card, "Active bindings (.Editor scope)", {font_size = th.font.caption, bold = true, fg = th.colors.muted})
	ui.prop_row(scoped_card, th, "New scene", "Ctrl+N")
	ui.prop_row(scoped_card, th, "Save project", "Ctrl+S")
	ui.prop_row(scoped_card, th, "Toggle grid", ui.shortcut_to_string(d.shortcut, bf.frame_allocator(sc_box.ui)))
	rec_row := ui.row(sc_box, th, {justify = .Space_Between})
	bf.label(rec_row, "Toggle grid key", {fg = th.colors.muted, font_size = th.font.caption})
	ui.shortcut_recorder(rec_row, th, OVERLAYS_ID_RECORDER, &d.shortcut, overlays_shortcut_set, d)
	section_note(sc_box, th, "Click the recorder, then press a key. Escape clears.")

	// Right column: non-blocking quick launchers and live feedback preview.
	sheets := section(right, th, "Dialogs & sheets")
	section_note(sheets, th, "All modals start closed so navigation stays unblocked.")
	srow1 := ui.row(sheets, th)
	ui.toggle_button(srow1, th, OVERLAYS_ID_OPEN_DIALOG, "Dialog", &d.dialog_open, {grow = 1})
	ui.toggle_button(srow1, th, OVERLAYS_ID_OPEN_DRAWER, "Left drawer", &d.drawer_open, {grow = 1})
	srow2 := ui.row(sheets, th)
	ui.toggle_button(srow2, th, OVERLAYS_ID_OPEN_SIDE, "Side sheet", &d.side_sheet_open, {grow = 1})
	ui.toggle_button(srow2, th, OVERLAYS_ID_OPEN_BOTTOM, "Bottom sheet", &d.sheet_open, {grow = 1})
	ui.status_banner(sheets, th, .Info, "Escape or clicking outside dismisses any open sheet.")

	feed := section(right, th, "Transient feedback")
	frow := ui.row(feed, th)
	ui.toggle_button(frow, th, OVERLAYS_ID_TOAST_BTN, "Toast", &d.toast_open, {grow = 1})
	ui.toggle_button(frow, th, OVERLAYS_ID_TIMED_BTN, "Timed 4s", &d.timed_toast_open, {grow = 1})
	ui.toggle_button(frow, th, OVERLAYS_ID_SNACKBAR_BTN, "Snackbar", &d.snackbar_open, {grow = 1})
	section_reading(feed, th, "Sync progress", fmt.tprintf("%.0f%%", d.progress * 100))
	ui.progress_bar(feed, th, d.progress, .Accent)
	spin_row := ui.row(feed, th, {gap = 16, padding = bf.xy(0, 4)})
	s1 := ui.row(spin_row, th, {gap = 8})
	ui.spinner(s1, th, 0.35, 22, .Info)
	bf.label(s1, "spinner (static)", {fg = th.colors.muted, font_size = th.font.caption})
	s2 := ui.row(spin_row, th, {gap = 8})
	ui.clock_spinner(s2, th, 22, time.Second, .Accent)
	bf.label(s2, "clock_spinner", {fg = th.colors.muted, font_size = th.font.caption})
}

@(private = "file")
overlays_tab_sheets :: proc(grid: bf.Element, th: ui.Theme, d: ^Overlays) {
	left := ui.column(grid, th, {gap = 16})
	right := ui.column(grid, th, {gap = 16})

	box := section(left, th, "Dialogs and edge sheets")
	section_note(box, th, "Toggle any overlay to inspect scrim dimming, focus trapping, and Escape dismissal.")
	r1 := ui.row(box, th)
	ui.toggle_button(r1, th, OVERLAYS_ID_OPEN_DIALOG, "Confirmation dialog", &d.dialog_open, {grow = 1})
	ui.toggle_button(r1, th, OVERLAYS_ID_OPEN_DRAWER, "Left drawer", &d.drawer_open, {grow = 1})
	r2 := ui.row(box, th)
	ui.toggle_button(r2, th, OVERLAYS_ID_OPEN_SIDE, "Right side sheet", &d.side_sheet_open, {grow = 1})
	ui.toggle_button(r2, th, OVERLAYS_ID_OPEN_BOTTOM, "Bottom share sheet", &d.sheet_open, {grow = 1})
	ui.status_banner(box, th, .Warning, "Unsaved edits will be lost when this scene is closed.")
	acts := ui.action_row(box, th)
	ui.button(acts, th, OVERLAYS_ID_SHEETS_RESET, "Close all", .Ghost, {on_click = overlays_close_sheets, user = d})
	ui.button(acts, th, OVERLAYS_ID_OPEN_DIALOG_BTN, "Open dialog", .Filled, {on_click = overlays_open_dialog, user = d})

	spec := section(left, th, "Overlay behavior")
	ui.prop_row(spec, th, "dialog", "Centered modal card over scrim")
	ui.prop_row(spec, th, "drawer", "Left edge sheet, 340 px")
	ui.prop_row(spec, th, "side_sheet", "Right edge sheet, 360 px")
	ui.prop_row(spec, th, "bottom_sheet", "Bottom edge sheet, auto height")
	ui.prop_row(spec, th, "Dismissal", "Escape or backdrop click")

	preview := section(right, th, "Inline modal_card preview")
	mbody, mfooter := ui.modal_card(preview, th, OVERLAYS_ID_INLINE_MODAL, "Discard changes?", "Intro Scene · modified 2 minutes ago")
	bf.label(mbody, "Your recent camera and lighting edits have not been written to disk.", {fg = th.colors.muted})
	ui.checkbox(mbody, th, OVERLAYS_ID_INLINE_REMEMBER, "Remember my choice", &d.remember_discard)
	ui.button(mfooter, th, OVERLAYS_ID_INLINE_KEEP, "Keep editing", .Outlined)
	ui.button(mfooter, th, OVERLAYS_ID_INLINE_DISCARD, "Discard", .Danger)

	state_box := section(right, th, "Active overlay")
	any_open := d.dialog_open || d.drawer_open || d.side_sheet_open || d.sheet_open
	status := "An overlay is currently open above the page." if any_open else "Open a dialog or sheet to preview its focus and dismissal behavior."
	ui.empty_state(state_box, th, "Overlay active" if any_open else "No active modal", status)
}

@(private = "file")
overlays_tab_feedback :: proc(grid: bf.Element, th: ui.Theme, d: ^Overlays) {
	left := ui.column(grid, th, {gap = 16})
	right := ui.column(grid, th, {gap = 16})

	box := section(left, th, "Transient feedback")
	section_note(box, th, "Non-blocking corner notices. timed_toast auto-closes after 4 seconds.")
	r := ui.row(box, th)
	ui.toggle_button(r, th, OVERLAYS_ID_TOAST_BTN, "Export toast", &d.toast_open, {grow = 1})
	ui.toggle_button(r, th, OVERLAYS_ID_TIMED_BTN, "Timed toast (4s)", &d.timed_toast_open, {grow = 1})
	ui.toggle_button(r, th, OVERLAYS_ID_SNACKBAR_BTN, "Save snackbar", &d.snackbar_open, {grow = 1})

	banners := section(left, th, "Status banners")
	ui.status_banner(banners, th, .Success, "All 24 assets are synced.")
	info_act := ui.status_banner(banners, th, .Info, "Preview rendering at 60 frames per second.")
	ui.button(info_act, th, OVERLAYS_ID_BANNER_ACT, "Notify", .Ghost, {on_click = overlays_trigger_timed, user = d})
	ui.status_banner(banners, th, .Warning, "Two textures are missing mipmaps.")
	ui.status_banner(banners, th, .Danger, "Export failed: destination is read only.")
	ui.status_banner(banners, th, .Neutral, "Background indexing paused on battery.")

	prog := section(right, th, "Progress & activity")
	section_reading(prog, th, "Completion", fmt.tprintf("%.0f%%", d.progress * 100))
	ui.progress_bar(prog, th, d.progress, .Accent)
	ui.progress_bar(prog, th, 1.0, .Success)
	ui.progress_bar(prog, th, 0.45, .Warning)
	ui.progress_bar(prog, th, 0.2, .Danger)
	pacts := ui.action_row(prog, th)
	ui.button(pacts, th, OVERLAYS_ID_PROG_DEC, "-10%", .Outlined, {on_click = overlays_prog_dec, user = d})
	ui.button(pacts, th, OVERLAYS_ID_PROG_INC, "+10%", .Filled, {on_click = overlays_prog_inc, user = d})
	spin_row := ui.row(prog, th, {gap = 20, padding = bf.xy(0, 6)})
	ui.spinner(spin_row, th, 0.4, 24, .Info)
	ui.clock_spinner(spin_row, th, 20, 800 * time.Millisecond, .Accent)
	ui.clock_spinner(spin_row, th, 28, 1600 * time.Millisecond, .Success)
	ui.clock_spinner(spin_row, th, 24, 1200 * time.Millisecond, .Warning)
	section_note(prog, th, "Left: fixed-phase spinner. Right: monotonic clock_spinner rings.")

	empty := section(right, th, "Empty state")
	empty_act := ui.empty_state(empty, th, "No background jobs", "Exports and asset uploads will appear here.")
	ui.button(empty_act, th, OVERLAYS_ID_EMPTY_RETRY, "Run sample job", .Tonal, {on_click = overlays_trigger_timed, user = d})
}

@(private = "file")
overlays_popups :: proc(g_ui: ^bf.UI, th: ui.Theme, d: ^Overlays) {
	_ = ui.popup_menu(g_ui, th, OVERLAYS_ID_POPUP_MENU, OVERLAYS_POPUP_ITEMS[:], &d.popup_pick, {width = 220})

	if d.palette_open {
		_ = ui.command_palette(g_ui, th, OVERLAYS_ID_PALETTE, &d.palette_open, OVERLAYS_PALETTE_ITEMS[:], &d.command_pick)
	}

	if body, footer, visible := ui.dialog(g_ui, th, OVERLAYS_ID_DIALOG, &d.dialog_open, "Discard changes?", {size = 430}, "Your changes to Intro Scene have not been saved."); visible {
		ui.checkbox(body, th, OVERLAYS_ID_REMEMBER, "Remember my choice", &d.remember_discard)
		acts := ui.action_row(footer, th)
		ui.toggle_button(acts, th, OVERLAYS_ID_DIALOG_KEEP, "Keep editing", &d.dialog_open)
		ui.toggle_button(acts, th, OVERLAYS_ID_DIALOG_DISCARD, "Discard", &d.dialog_open)
	}

	if body, visible := ui.drawer(g_ui, th, OVERLAYS_ID_DRAWER, &d.drawer_open, {size = 340}); visible {
		bf.label(body, "Project explorer", {bold = true, font_size = th.font.title})
		ui.prop_row(body, th, "Project", "Northstar Studio")
		ui.prop_row(body, th, "Active scene", "Intro Scene")
		ui.prop_row(body, th, "Modified", "Today, 10:42 AM")
		acts := ui.action_row(body, th)
		ui.toggle_button(acts, th, OVERLAYS_ID_DRAWER_CLOSE, "Close drawer", &d.drawer_open)
	}

	if body, visible := ui.side_sheet(g_ui, th, OVERLAYS_ID_SIDE_SHEET, &d.side_sheet_open, {size = 360}); visible {
		bf.label(body, "Asset inspector", {bold = true, font_size = th.font.title})
		ui.prop_row(body, th, "Name", "Hero Camera")
		ui.prop_row(body, th, "Focal length", "35 mm")
		ui.prop_row(body, th, "Aperture", "f/2.8")
		acts := ui.action_row(body, th)
		ui.toggle_button(acts, th, OVERLAYS_ID_SIDE_CLOSE, "Close sheet", &d.side_sheet_open)
	}

	if body, visible := ui.bottom_sheet(g_ui, th, OVERLAYS_ID_BOTTOM_SHEET, &d.sheet_open); visible {
		bf.label(body, "Share scene", {bold = true, font_size = th.font.title})
		bf.label(body, "Invite teammates or copy a read-only review link.", {fg = th.colors.muted})
		acts := ui.action_row(body, th)
		ui.toggle_button(acts, th, OVERLAYS_ID_BOTTOM_CLOSE, "Done", &d.sheet_open)
	}

	if actions, visible := ui.toast(g_ui, th, OVERLAYS_ID_TOAST, &d.toast_open, "Export complete · 3 files written", .Success, .Top); visible {
		ui.button(actions, th, OVERLAYS_ID_TOAST_ACT, "Open folder", .Ghost)
	}

	if actions, visible := ui.timed_toast(g_ui, th, OVERLAYS_ID_TIMED_TOAST, &d.timed_toast_open, "Review package queued (auto-closes in 4s)", 4 * time.Second, .Info, .Top); visible {
		ui.button(actions, th, OVERLAYS_ID_TIMED_ACT, "View", .Ghost)
	}

	if actions, visible := ui.toast(g_ui, th, OVERLAYS_ID_SNACKBAR, &d.snackbar_open, "Scene saved", .Info, .Bottom); visible {
		ui.button(actions, th, OVERLAYS_ID_SNACKBAR_ACT, "Undo", .Ghost)
	}
}
