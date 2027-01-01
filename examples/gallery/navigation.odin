// Navigation & layout gallery page: history, breadcrumbs, wizard, carousel, notifications, scaffold, and studio.
package gallery

import bf "shared:bifrost"
import ui "../.."
import "core:fmt"

@(private = "file")
NAV_ID_TAB :: u64(60000)
@(private = "file")
NAV_ID_BAR :: u64(60001)
@(private = "file")
NAV_ID_PUSH :: u64(60002)
@(private = "file")
NAV_ID_CRUMBS :: u64(60003)
@(private = "file")
NAV_ID_CAROUSEL :: u64(60004)
@(private = "file")
NAV_ID_WIZARD :: u64(60005)
@(private = "file")
NAV_ID_EXP_SCENE :: u64(60006)
@(private = "file")
NAV_ID_EXP_RENDER :: u64(60007)
@(private = "file")
NAV_ID_NOTIF_CENTER :: u64(60008)
@(private = "file")
NAV_ID_NOTIF_INFO :: u64(60009)
@(private = "file")
NAV_ID_NOTIF_OK :: u64(60010)
@(private = "file")
NAV_ID_NOTIF_WARN :: u64(60011)
@(private = "file")
NAV_ID_NOTIF_ERR :: u64(60012)

@(private = "file")
NAV_ID_APP_TABS :: u64(60020)
@(private = "file")
NAV_ID_APP_SEARCH :: u64(60021)
@(private = "file")
NAV_ID_APP_SHARE :: u64(60022)
@(private = "file")
NAV_ID_RAIL :: u64(60023)
@(private = "file")
NAV_ID_ACCORDION :: u64(60024)
@(private = "file")
NAV_ID_POPOVER :: u64(60025)
@(private = "file")
NAV_ID_SPLIT :: u64(60026)

@(private = "file")
NAV_ID_SECTION_TABS :: u64(60030)
@(private = "file")
NAV_ID_PAGER :: u64(60031)
@(private = "file")
NAV_ID_TAB_VIEW :: u64(60032)
@(private = "file")
NAV_ID_PAGE_RESET :: u64(60033)

@(private = "file")
NAV_ID_STUDIO :: u64(60040)
@(private = "file")
NAV_ID_GLASS_TOP :: u64(60041)
@(private = "file")
NAV_ID_GLASS_BOTTOM :: u64(60042)
@(private = "file")
NAV_ID_PANEL_LAYERS :: u64(60043)
@(private = "file")
NAV_ID_PANEL_INSPECT :: u64(60044)
@(private = "file")
NAV_ID_STUDIO_FIT :: u64(60045)
@(private = "file")
NAV_ID_STUDIO_RENDER :: u64(60046)
@(private = "file")
NAV_ID_STUDIO_EXP :: u64(60047)

@(private = "file")
NAV_TABS := [?]string{"History & steps", "App layout", "Paging", "Studio & glass"}
@(private = "file")
NAV_CRUMBS := [?]string{"Studio", "Scenes", "Intro", "Lighting"}
@(private = "file")
NAV_WIZARD_STEPS := [?]string{"Project", "Assets", "Review"}
@(private = "file")
NAV_SLIDE_TITLES := [?]string{"01  Establishing shot", "02  Asset review", "03  Final handoff"}
@(private = "file")
NAV_SLIDE_NOTES := [?]string{
	"Wide camera framing the harbor skyline at dusk.",
	"Verify hero shader materials and LOD transitions.",
	"Bundle final sequences for client review.",
}
@(private = "file")
NAV_APP_TABS := [?]string{"Scene", "Assets", "Review"}
@(private = "file")
NAV_RAIL_LABELS := [?]string{"Overview", "Scenes", "Assets", "Settings"}
@(private = "file")
NAV_ACCORDION_TITLES := [?]string{"Scene settings", "Asset access", "Render options"}
@(private = "file")
NAV_SECTION_TABS := [?]string{"Overview", "Activity", "Members", "Settings", "Integrations"}
@(private = "file")
NAV_VIEW_TABS := [?]string{"Canvas", "Timeline", "Notes"}

@(private = "file")
Icon_Demo :: struct {
	kind:  ui.Icon,
	label: string,
}

@(private = "file")
NAV_ICONS := [?]Icon_Demo{
	{.Check, "Check"},
	{.Close, "Close"},
	{.Plus, "Plus"},
	{.Minus, "Minus"},
	{.Dot, "Dot"},
	{.Up, "Up"},
	{.Down, "Down"},
	{.Left, "Left"},
	{.Right, "Right"},
	{.Search, "Search"},
}

@(private = "file")
NAV_LAYERS := [?]struct {
	name: string,
	kind: string,
	icon: ui.Icon,
}{
	{"Hero Camera", "Camera", .Search},
	{"Key Light", "Light", .Dot},
	{"Harbor Mesh", "Geometry", .Plus},
	{"Atmosphere", "Volume", .Check},
}

Navigation :: struct {
	stack:           ui.Navigation_Stack,
	next_scene:      u64,
	notifications:   ui.Notification_Center,
	next_notice:     u64,
	tab:             int,
	crumb:           int,
	wizard:          int,
	slide:           int,
	app_tab:         int,
	rail:            int,
	accordion:       int,
	section_tab:     int,
	pager:           int,
	view:            int,
	expand_scene:    bool,
	expand_render:   bool,
	studio_expand:   bool,
	panel_collapsed: bool,
	popover_open:    bool,
	split:           f64,
}

@(private = "file")
Notice_Add_Ctx :: struct {
	d:    ^Navigation,
	tone: ui.Tone,
	msg:  string,
}

@(private = "file")
nav_push_scene :: proc(user: rawptr, _: u64) {
	d := cast(^Navigation)user
	if ui.navigation_stack_push(&d.stack, d.next_scene) {
		d.next_scene += 1
	}
}

@(private = "file")
nav_add_notice :: proc(user: rawptr, _: u64) {
	ctx := cast(^Notice_Add_Ctx)user
	if ui.notification_add(&ctx.d.notifications, ctx.d.next_notice, ctx.msg, ctx.tone) {
		ctx.d.next_notice += 1
	}
}

@(private = "file")
nav_reset_paging :: proc(user: rawptr, _: u64) {
	d := cast(^Navigation)user
	d.section_tab = 0
	d.pager = 0
	d.view = 0
}

navigation_init :: proc(d: ^Navigation) {
	d^ = {
		stack         = ui.navigation_stack_new(),
		next_scene    = 4,
		notifications = ui.notification_center_new(),
		next_notice   = 4,
		expand_scene  = true,
		studio_expand = true,
		split         = 0.56,
	}
	_ = ui.navigation_stack_push(&d.stack, 1)
	_ = ui.navigation_stack_push(&d.stack, 2)
	_ = ui.navigation_stack_push(&d.stack, 3)
	_ = ui.notification_add(&d.notifications, 1, "Node 04 finished frame 180.", .Success)
	_ = ui.notification_add(&d.notifications, 2, "Review link expires in 48h.", .Warning)
	_ = ui.notification_add(&d.notifications, 3, "Synced with Northstar Cloud.", .Info)
}

navigation_destroy :: proc(d: ^Navigation) {
	ui.navigation_stack_destroy(&d.stack)
	ui.notification_center_destroy(&d.notifications)
	d^ = {}
}

navigation_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Navigation) {
	ui.tab_bar(parent, th, NAV_ID_TAB, NAV_TABS[:], &d.tab)
	grid := bf.div(parent, {direction = .Row, align = .Stretch, gap = 16, grow = 1})

	switch d.tab {
	case 0:
		navigation_tab_overview(grid, th, d)
	case 1:
		navigation_tab_layout(grid, th, d)
	case 2:
		navigation_tab_paging(grid, th, d)
	case 3:
		navigation_tab_studio(grid, th, d)
	}
}

@(private = "file")
navigation_tab_overview :: proc(grid: bf.Element, th: ui.Theme, d: ^Navigation) {
	left := ui.column(grid, th, {gap = 16})
	mid := ui.column(grid, th, {gap = 16})
	right := ui.column(grid, th, {gap = 16})

	// Left column: history stack, breadcrumbs, and carousel.
	box := section(left, th, "History & breadcrumbs")
	bar_row := ui.row(box, th, {justify = .Space_Between})
	ui.navigation_bar(bar_row, th, NAV_ID_BAR, {stack = &d.stack})
	ui.button(bar_row, th, NAV_ID_PUSH, "Push scene", .Tonal, {on_click = nav_push_scene, user = d})
	current := ui.navigation_stack_current(&d.stack)
	entry_label := bf.frame_string(box.ui, fmt.tprintf("Scene %d", current.id))
	meta_row := ui.row(box, th, {justify = .Space_Between})
	ui.badge(meta_row, th, entry_label, .Accent)
	bf.label(meta_row, bf.frame_string(box.ui, fmt.tprintf("Entry %d of %d", d.stack.current + 1, len(d.stack.entries))), {fg = th.colors.muted, font_size = th.font.caption, mono = true})
	ui.breadcrumbs(box, th, NAV_ID_CRUMBS, NAV_CRUMBS[:], &d.crumb)
	crumb_idx := clamp(d.crumb, 0, len(NAV_CRUMBS) - 1)
	section_reading(box, th, "Breadcrumb target", NAV_CRUMBS[crumb_idx])

	car := section(left, th, "Scene tour")
	slide_user := bf.frame_new(car.ui, ui.Theme)
	slide_user^ = th
	ui.carousel(car, th, NAV_ID_CAROUSEL, {count = len(NAV_SLIDE_TITLES), current = &d.slide, loop = true, height = 148, slide = navigation_slide, user = slide_user})

	// Middle column: wizard stepper, expansion tiles, and icon glyphs.
	steps := section(mid, th, "Guided setup")
	wizard := ui.wizard_stepper(steps, th, NAV_ID_WIZARD, {steps = NAV_WIZARD_STEPS[:], current = &d.wizard})
	switch d.wizard {
	case 0:
		bf.label(wizard, "Choose a project name, location, and default frame rate.", {fg = th.colors.muted})
		ui.prop_row(wizard, th, "Project", "Northstar Studio")
		ui.prop_row(wizard, th, "Frame rate", "24 fps")
	case 1:
		bf.label(wizard, "Select the models, textures, and audio clips to include.", {fg = th.colors.muted})
		ui.prop_row(wizard, th, "Selected", "14 assets · 640 MB")
		ui.prop_row(wizard, th, "Missing", "0 references")
	case:
		bf.label(wizard, "Review output settings before publishing the scene.", {fg = th.colors.muted})
		ui.status_banner(wizard, th, .Success, "All checks passed. Ready to publish.")
	}

	disc := section(mid, th, "Disclosures & icons")
	if body, open := ui.expansion_tile(disc, th, NAV_ID_EXP_SCENE, "Scene details", &d.expand_scene); open {
		ui.prop_row(body, th, "Resolution", "1920 × 1080")
		ui.prop_row(body, th, "Color space", "ACEScg")
	}
	if body, open := ui.expansion_tile(disc, th, NAV_ID_EXP_RENDER, "Render overrides", &d.expand_render); open {
		ui.prop_row(body, th, "Samples", "128 spp")
		ui.prop_row(body, th, "Denoiser", "Enabled")
	}
	ui.divider(disc, th)
	section_note(disc, th, "ui.icon built-in quad glyphs")
	icon_row_top := ui.row(disc, th, {justify = .Space_Between, padding = bf.xy(4, 2)})
	icon_row_bot := ui.row(disc, th, {justify = .Space_Between, padding = bf.xy(4, 2)})
	for item, i in NAV_ICONS {
		row := icon_row_top if i < 5 else icon_row_bot
		cell := bf.div(row, {direction = .Column, align = .Center, gap = 4, min_width = 48})
		ui.icon(cell, item.kind, th.colors.accent if i < 5 else th.colors.text, 16)
		bf.label(cell, item.label, {font_size = 11, fg = th.colors.muted})
	}

	// Right column: interactive notification center.
	notif := section(right, th, "Notification center")
	section_note(notif, th, "Add, mark read, dismiss, or clear persistent notices.")
	add_row := ui.action_row(notif, th, {justify = .Start, gap = 6})
	tones := [?]struct {
		id:    u64,
		label: string,
		tone:  ui.Tone,
		msg:   string,
	}{
		{NAV_ID_NOTIF_INFO, "Info", .Info, "Snapshot saved to local cache."},
		{NAV_ID_NOTIF_OK, "Ok", .Success, "Shader compile completed in 1.2s."},
		{NAV_ID_NOTIF_WARN, "Warn", .Warning, "Low disk space on scratch drive."},
		{NAV_ID_NOTIF_ERR, "Err", .Danger, "Upload timed out; retry queued."},
	}
	for spec in tones {
		ctx := bf.frame_new(notif.ui, Notice_Add_Ctx)
		ctx^ = {d, spec.tone, spec.msg}
		ui.button(add_row, th, spec.id, spec.label, .Outlined, {on_click = nav_add_notice, user = ctx, grow = 1})
	}
	nc_wrap := bf.div(notif, {
		align        = .Stretch,
		bg           = th.colors.inset,
		border       = th.colors.divider,
		border_width = 1,
		radius       = th.radii.medium,
		clip         = true,
	})
	ui.notification_center(nc_wrap, th, NAV_ID_NOTIF_CENTER, &d.notifications)
}

@(private = "file")
navigation_tab_layout :: proc(grid: bf.Element, th: ui.Theme, d: ^Navigation) {
	left := ui.column(grid, th, {gap = 16, grow = 1.35})
	right := ui.column(grid, th, {gap = 16, grow = 1})

	box := section(left, th, "Scaffold, app bar & rail")
	section_note(box, th, "ui.scaffold composes top, left, main, right, and bottom regions.")
	frame := bf.div(box, {
		height       = 440,
		align        = .Stretch,
		border       = th.colors.outline,
		border_width = 1,
		radius       = th.radii.medium,
		clip         = true,
	})
	sc := ui.scaffold(frame, th, {.Top, .Left, .Right, .Bottom}, left = 136, right = 172)
	leading, actions := ui.app_bar(sc.top, th, "Northstar", "Intro Scene")
	ui.tab_bar(leading, th, NAV_ID_APP_TABS, NAV_APP_TABS[:], &d.app_tab)
	ui.icon_button(actions, th, NAV_ID_APP_SEARCH, .Search)
	ui.button(actions, th, NAV_ID_APP_SHARE, "Share", .Outlined)

	ui.nav_rail(sc.left, th, NAV_ID_RAIL, NAV_RAIL_LABELS[:], &d.rail, {width = 136})

	main_body := bf.div(sc.main, {direction = .Column, align = .Stretch, gap = 10, padding = bf.all(14)})
	rail_idx := clamp(d.rail, 0, len(NAV_RAIL_LABELS) - 1)
	app_idx := clamp(d.app_tab, 0, len(NAV_APP_TABS) - 1)
	head := ui.row(main_body, th, {justify = .Space_Between})
	bf.label(head, NAV_RAIL_LABELS[rail_idx], {bold = true, font_size = th.font.title})
	ui.pill(head, th, NAV_APP_TABS[app_idx], .Accent)
	bf.label(main_body, "Each region uses independent state: rail switches sections while app bar tabs switch view mode.", {fg = th.colors.muted})
	ui.empty_state(main_body, th, "Workspace canvas", "Main scaffold slot stretches to fill remaining space.")

	insp := bf.div(sc.right, {direction = .Column, align = .Stretch, gap = 8, padding = bf.all(12)})
	bf.label(insp, "Inspector", {bold = true, font_size = th.font.caption, fg = th.colors.muted})
	ui.prop_row(insp, th, "Rail", NAV_RAIL_LABELS[rail_idx])
	ui.prop_row(insp, th, "Mode", NAV_APP_TABS[app_idx])
	ui.prop_row(insp, th, "Zoom", "100%")

	status := ui.row(sc.bottom, th, {gap = 8, padding = bf.xy(12, 6), grow = 1, justify = .Space_Between})
	left_st := ui.row(status, th, {gap = 6})
	ui.icon(left_st, .Dot, th.colors.success, 10)
	bf.label(left_st, "Ready", {font_size = th.font.caption, fg = th.colors.muted})
	bf.label(status, "60 fps", {font_size = th.font.caption, fg = th.colors.muted, mono = true})

	tiles := section(right, th, "Accordion & popover")
	body, opened := ui.accordion(tiles, th, NAV_ID_ACCORDION, NAV_ACCORDION_TITLES[:], &d.accordion)
	switch opened {
	case 0: bf.label(body, "Grid snapping, unit scale, and frame rate settings.", {fg = th.colors.muted})
	case 1: bf.label(body, "Share permissions and linked asset library paths.", {fg = th.colors.muted})
	case 2: bf.label(body, "Ray depth, denoiser profile, and tile dimensions.", {fg = th.colors.muted})
	}
	ui.divider(tiles, th)
	ui.popover(tiles, th, NAV_ID_POPOVER, "Quick actions", {open = &d.popover_open, content = navigation_popover_content})

	pane := section(right, th, "Resizable split_pane")
	section_reading(pane, th, "Split ratio", fmt.tprintf("%.0f%% / %.0f%%", d.split * 100, (1 - d.split) * 100))
	first, second := ui.split_pane(pane, th, NAV_ID_SPLIT, {ratio = &d.split, style = {height = 170, border = th.colors.divider, border_width = 1, radius = th.radii.medium}})
	first_box := bf.div(first, {align = .Stretch, grow = 1, gap = 6, padding = bf.all(12), bg = th.colors.inset})
	bf.label(first_box, "Scene tree", {bold = true})
	bf.label(first_box, "Drag the divider or press arrows when focused.", {fg = th.colors.muted, font_size = th.font.caption})
	second_box := bf.div(second, {align = .Stretch, grow = 1, gap = 6, padding = bf.all(12), bg = th.colors.raised})
	bf.label(second_box, "Properties", {bold = true})
	bf.label(second_box, "Adapts smoothly as the split ratio changes.", {fg = th.colors.muted, font_size = th.font.caption})
}

@(private = "file")
navigation_tab_paging :: proc(grid: bf.Element, th: ui.Theme, d: ^Navigation) {
	left := ui.column(grid, th, {gap = 16})
	right := ui.column(grid, th, {gap = 16})

	box := section(left, th, "Tabs and page controls")
	ui.tab_bar(box, th, NAV_ID_SECTION_TABS, NAV_SECTION_TABS[:], &d.section_tab)
	sec_idx := clamp(d.section_tab, 0, len(NAV_SECTION_TABS) - 1)
	section_reading(box, th, "Active section", NAV_SECTION_TABS[sec_idx])
	ui.divider(box, th)
	prow := ui.row(box, th, {justify = .Space_Between})
	bf.label(prow, "Result page", {fg = th.colors.muted, font_size = th.font.caption})
	ui.pager(prow, th, NAV_ID_PAGER, &d.pager, 12)
	ui.divider(box, th)
	view := ui.tab_view(box, th, NAV_ID_TAB_VIEW, NAV_VIEW_TABS[:], &d.view, {style = {height = 200, border = th.colors.divider, border_width = 1, radius = th.radii.medium}})
	vbody := bf.div(view, {direction = .Column, align = .Stretch, gap = 8, padding = bf.all(14)})
	switch d.view {
	case 0:
		bf.label(vbody, "Canvas view", {bold = true})
		bf.label(vbody, "Interactive viewport and spatial overlays for the active shot.", {fg = th.colors.muted})
	case 1:
		bf.label(vbody, "Timeline view", {bold = true})
		bf.label(vbody, "Keyframes, markers, and shot duration across 240 frames.", {fg = th.colors.muted})
	case:
		bf.label(vbody, "Notes view", {bold = true})
		bf.label(vbody, "Review comments tied to the current destination.", {fg = th.colors.muted})
	}

	prev := section(right, th, "Destination preview")
	ui.status_banner(prev, th, .Info, "Section tabs, pager, and tab_view each maintain independent state.")
	summary := bf.frame_string(prev.ui, fmt.tprintf("%s · Page %d of 12 · %s", NAV_SECTION_TABS[sec_idx], d.pager + 1, NAV_VIEW_TABS[clamp(d.view, 0, len(NAV_VIEW_TABS) - 1)]))
	eact := ui.empty_state(prev, th, NAV_SECTION_TABS[sec_idx], summary)
	ui.button(eact, th, NAV_ID_PAGE_RESET, "Reset paging", .Outlined, {on_click = nav_reset_paging, user = d})
}

@(private = "file")
navigation_studio_paint :: proc(c: bf.Canvas, user: rawptr) {
	th := (cast(^ui.Theme)user)^
	w, h := c.bounds.w, c.bounds.h
	// Soft horizon bands and subtle grid behind translucent glass and panel widgets.
	bf.quad(c, {0, 0, w, h}, th.colors.canvas)
	bf.quad(c, {0, h * 0.56, w, h * 0.44}, th.colors.inset)
	bf.quad(c, {w * 0.24, h * 0.16, w * 0.52, h * 0.52}, th.colors.accent_soft, 28)
	step := f32(48)
	for x := step; x < w; x += step {
		bf.quad(c, {x, 0, 1, h}, th.colors.divider)
	}
	for y := step; y < h; y += step {
		bf.quad(c, {0, y, w, 1}, th.colors.divider)
	}
	// Focal subject card in the free center.
	cx, cy := w * 0.5, h * 0.5
	bf.quad(c, {cx - 72, cy - 72, 144, 144}, th.colors.accent, 20)
	bf.quad(c, {cx - 44, cy - 44, 88, 88}, th.colors.info, 12)
}

@(private = "file")
navigation_tab_studio :: proc(grid: bf.Element, th: ui.Theme, d: ^Navigation) {
	theme_copy := bf.frame_new(grid.ui, ui.Theme)
	theme_copy^ = th
	frame := bf.div(grid, {
		grow         = 1,
		min_height   = 620,
		align        = .Stretch,
		border       = th.colors.outline,
		border_width = 1,
		radius       = th.radii.large,
		clip         = true,
	})
	st := ui.studio(frame, th, NAV_ID_STUDIO, 0, {paint = navigation_studio_paint, user = theme_copy})

	top_bar := ui.glass(st.top, th, NAV_ID_GLASS_TOP, {direction = .Row, align = .Center, gap = 10, padding = bf.xy(12, 8), grow = 1})
	ui.icon(top_bar, .Search, th.colors.accent, 16)
	bf.label(top_bar, "Studio viewport", {bold = true})
	ui.pill(top_bar, th, "ui.glass + ui.panel", .Info)
	ui.spacer(top_bar)
	ui.button(top_bar, th, NAV_ID_STUDIO_FIT, "Fit view", .Outlined)
	ui.button(top_bar, th, NAV_ID_STUDIO_RENDER, "Render", .Filled)

	if lbody, _, open := ui.panel(st.left, th, NAV_ID_PANEL_LAYERS, "Scene layers", {badge = "4", tone = .Accent, collapsible = true, collapsed = &d.panel_collapsed, style = {width = 224}}); open {
		for layer in NAV_LAYERS {
			lrow := ui.row(lbody, th, {justify = .Space_Between, padding = bf.xy(6, 4), bg = th.colors.inset, radius = th.radii.small})
			left_g := ui.row(lrow, th, {gap = 8})
			ui.icon(left_g, layer.icon, th.colors.accent, 14)
			bf.label(left_g, layer.name, {font_size = th.font.caption})
			bf.label(lrow, layer.kind, {font_size = 11, fg = th.colors.muted})
		}
	}

	if rbody, _, open := ui.panel(st.right, th, NAV_ID_PANEL_INSPECT, "Inspector", {subtitle = "glass", scroll = true, style = {width = 248}}); open {
		ui.prop_row(rbody, th, "Camera", "35 mm")
		ui.prop_row(rbody, th, "Exposure", "+0.3 EV")
		if ebody, eopen := ui.expansion_tile(rbody, th, NAV_ID_STUDIO_EXP, "Lighting", &d.studio_expand); eopen {
			ui.prop_row(ebody, th, "Key light", "5600 K")
			ui.prop_row(ebody, th, "Fill ratio", "1 : 4")
		}
	}

	bot_bar := ui.glass(st.bottom, th, NAV_ID_GLASS_BOTTOM, {direction = .Row, align = .Center, gap = 12, padding = bf.xy(12, 6), grow = 1})
	ui.badge(bot_bar, th, "LIVE", .Success)
	bf.label(bot_bar, "Floating slots sit around an unobstructed studio center.", {fg = th.colors.muted, font_size = th.font.caption})
	ui.spacer(bot_bar)
	bf.label(bot_bar, "x 0.0  y 1.8  z 6.4", {font_size = th.font.caption, fg = th.colors.muted, mono = true})
}

navigation_slide :: proc(stage: bf.Element, index: int, user: rawptr) {
	th := (cast(^ui.Theme)user)^
	i := clamp(index, 0, len(NAV_SLIDE_TITLES) - 1)
	card := bf.div(stage, {
		grow         = 1,
		direction    = .Column,
		align        = .Center,
		justify      = .Center,
		gap          = 6,
		padding      = bf.all(16),
		bg           = th.colors.inset,
		border       = th.colors.divider,
		border_width = 1,
		radius       = th.radii.medium,
	})
	ui.pill(card, th, bf.frame_string(stage.ui, fmt.tprintf("Slide %d / %d", i + 1, len(NAV_SLIDE_TITLES))), .Accent)
	bf.label(card, NAV_SLIDE_TITLES[i], {bold = true, font_size = th.font.title})
	bf.label(card, NAV_SLIDE_NOTES[i], {fg = th.colors.muted, font_size = th.font.caption})
}

navigation_popover_content :: proc(body: bf.Element, _: rawptr) {
	bf.label(body, "Quick actions", {bold = true})
	bf.label(body, "Duplicate scene")
	bf.label(body, "Copy share link")
	bf.label(body, "Open asset folder")
}
