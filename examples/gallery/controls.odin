// The controls gallery page: buttons, chips, toolbars, toggles, sliders and color controls.
// Every control reads and writes Controls, so the page keeps its state across frames.
package gallery

import bf "shared:bifrost"
import ui "../.."
import "core:fmt"

// Controls ids run 30000..39999. Forms uses 40000..49999, so the two pages never share an id.
CONTROLS_ID_BASE :: 30000
// The six swatches have fixed ids, so a click maps back to its palette slot.
SWATCH_ID :: 39900

EXPORT_FORMATS := [?]string{"PNG", "SVG", "PDF"}
VOLUME_MARKS := [?]f64{0, 25, 50, 75, 100}

// Built in a proc because bf.rgb needs a context, which global scope lacks.
controls_palette :: proc() -> [6]bf.Color {
	return {
		bf.rgb(0x5B9DFF), bf.rgb(0x4CC38A), bf.rgb(0xF2B551),
		bf.rgb(0xF2667A), bf.rgb(0x9B7BFF), bf.rgb(0x56C2E6),
	}
}

Controls :: struct {
	next:          u64, // last id handed out this frame
	applied:       int, // Apply clicks
	exports:       int, // main Export clicks
	export_format: int, // split button pick, an index into EXPORT_FORMATS
	span:          int, // segmented: 0 Day, 1 Week, 2 Month
	alignment:     int, // segmented: 0 Left, 1 Center, 2 Right
	density:       int, // radio: 0 Compact, 1 Default, 2 Comfortable
	mute, pin:     bool,
	bold, italic, underline: bool,
	status:        [3]bool, // filter chips: Draft, Published, Archived
	channel:       [3]bool, // choice chips: Email, SMS, Push
	digests, news, security: bool,
	dark, wifi:    bool, // toggle switches
	autosave, sync: bool, // animated switches
	volume:        f64,
	brightness:    f64,
	price:         [2]f64,
	pan:           f64,
	color:         bf.Color,
}

// Sets the starting values. Controls owns no heap memory, so init allocates nothing.
controls_init :: proc(d: ^Controls) {
	d^ = {
		span = 1, density = 1, export_format = 0,
		digests = true, security = true, dark = true, autosave = true,
		status = {false, true, false}, channel = {true, false, true},
		volume = 40, brightness = 65, price = {120, 340}, pan = 0,
		color = controls_palette()[0],
	}
}

// Controls holds no heap memory. Clearing the struct drops the state, so the next init starts clean.
controls_destroy :: proc(d: ^Controls) {
	d^ = {}
}

// Each page rebuilds its ids from one base every frame, so each widget finds its own state again.
controls_id :: proc(d: ^Controls) -> u64 {
	d.next += 1
	return d.next
}

controls_apply :: proc(user: rawptr, _: u64) {
	d := cast(^Controls)user
	d.applied += 1
}

controls_export :: proc(user: rawptr, _: u64) {
	d := cast(^Controls)user
	d.exports += 1
}

controls_pick_swatch :: proc(user: rawptr, id: u64) {
	d := cast(^Controls)user
	palette := controls_palette()
	i := int(id) - SWATCH_ID
	if i >= 0 && i < len(palette) do d.color = palette[i]
}

// Muted text under a section title.
section_note :: proc(parent: bf.Element, th: ui.Theme, text: string) {
	bf.label(parent, text, {fg = th.colors.muted, font_size = th.font.caption})
}

// A name on the left and its current value on the right. The value is copied into frame memory.
section_reading :: proc(parent: bf.Element, th: ui.Theme, name, value: string) {
	row := bf.div(parent, {direction = .Row, align = .Center, justify = .Space_Between})
	bf.label(row, name, {fg = th.colors.muted, font_size = th.font.caption})
	bf.label(row, bf.frame_string(parent.ui, value), {font_size = th.font.caption, mono = true})
}

// One page column. The column scrolls when its cards outgrow the 740 px page.
page_column :: proc(grid: bf.Element, th: ui.Theme, id: u64) -> bf.Element {
	return ui.scroll_view(grid, th, id, {direction = .Column, align = .Stretch, gap = 16, width = ui.FLEX_BASIS})
}

controls_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Controls) {
	d.next = CONTROLS_ID_BASE
	page := bf.div(parent, {width = 1150, height = 740, direction = .Column, align = .Stretch, gap = 16})
	grid := bf.div(page, {direction = .Row, align = .Stretch, gap = 16, grow = 1, shrink = 1})
	controls_left(page_column(grid, th, controls_id(d)), th, d)
	controls_middle(page_column(grid, th, controls_id(d)), th, d)
	controls_right(page_column(grid, th, controls_id(d)), th, d)
}

controls_left :: proc(col: bf.Element, th: ui.Theme, d: ^Controls) {
	box := section(col, th, "Button variants")
	r := ui.row(box, th)
	ui.button(r, th, controls_id(d), "Flat", .Flat)
	ui.button(r, th, controls_id(d), "Filled", .Filled)
	ui.button(r, th, controls_id(d), "Tonal", .Tonal)
	r = ui.row(box, th)
	ui.button(r, th, controls_id(d), "Outlined", .Outlined)
	ui.button(r, th, controls_id(d), "Danger", .Danger)
	ui.button(r, th, controls_id(d), "Ghost", .Ghost)
	r = ui.row(box, th)
	ui.button(r, th, controls_id(d), "Add", .Filled, {}, .Plus)
	ui.button(r, th, controls_id(d), "Upload", .Outlined, {}, .Up)
	ui.button(r, th, controls_id(d), "Sort", .Tonal, {}, .Down)
	r = ui.row(box, th)
	ui.icon_button(r, th, controls_id(d), .Plus, .Filled)
	ui.icon_button(r, th, controls_id(d), .Minus, .Tonal)
	ui.icon_button(r, th, controls_id(d), .Search, .Outlined)
	ui.icon_button(r, th, controls_id(d), .Close, .Ghost)
	r = ui.row(box, th)
	ui.button(r, th, controls_id(d), "Publish", .Filled, {disabled = true})
	ui.button(r, th, controls_id(d), "Archive", .Outlined, {disabled = true})
	section_note(box, th, "Style overrides win field by field over the variant.")
	r = ui.row(box, th)
	ui.button(r, th, controls_id(d), "Emerald", .Filled, {bg = bf.rgb(0x10B981), fg = bf.rgb(0x04261A), border = bf.rgb(0x6EE7B7), border_width = 1, radius = ui.SQUARE})
	ui.button(r, th, controls_id(d), "Violet", .Filled, {bg = bf.rgb(0x7C3AED), fg = bf.rgb(0xFFFFFF), radius = 16})
	r = ui.row(box, th)
	ui.button(r, th, controls_id(d), "Outline", .Outlined, {border = bf.rgb(0xF59E0B), border_width = 2, fg = bf.rgb(0xF59E0B), radius = ui.SQUARE})

	box = section(col, th, "Chips")
	r = ui.row(box, th)
	ui.chip(r, th, controls_id(d), "Share")
	ui.chip(r, th, controls_id(d), "Duplicate")
	r = ui.row(box, th)
	ui.chip(r, th, controls_id(d), "Draft", .Filter, &d.status[0])
	ui.chip(r, th, controls_id(d), "Published", .Filter, &d.status[1])
	ui.chip(r, th, controls_id(d), "Archived", .Filter, &d.status[2])
	r = ui.row(box, th)
	ui.chip(r, th, controls_id(d), "Email", .Choice, &d.channel[0])
	ui.chip(r, th, controls_id(d), "SMS", .Choice, &d.channel[1])
	ui.chip(r, th, controls_id(d), "Push", .Choice, &d.channel[2])

	box = section(col, th, "Toolbars")
	bar := ui.toolbar(box, th)
	ui.icon_button(bar, th, controls_id(d), .Minus)
	ui.icon_button(bar, th, controls_id(d), .Plus)
	ui.icon_button(bar, th, controls_id(d), .Search)
	ui.divider(bar, th, true, {height = 20})
	ui.toggle_button(bar, th, controls_id(d), "Bold", &d.bold)
	ui.toggle_button(bar, th, controls_id(d), "Italic", &d.italic)
	bar = ui.toolbar(box, th)
	ui.segmented_button(bar, th, controls_id(d), []string{"Left", "Center", "Right"}, &d.alignment)
	ui.toggle_button(bar, th, controls_id(d), "Underline", &d.underline)
}

controls_middle :: proc(col: bf.Element, th: ui.Theme, d: ^Controls) {
	box := section(col, th, "Toggles", {gap = 8})
	section_note(box, th, "Notifications")
	ui.checkbox(box, th, controls_id(d), "Email digests", &d.digests)
	ui.checkbox(box, th, controls_id(d), "Product news", &d.news)
	ui.checkbox(box, th, controls_id(d), "Security alerts", &d.security)
	section_note(box, th, "Density")
	r := ui.row(box, th)
	ui.radio(r, th, controls_id(d), "Compact", &d.density, 0)
	ui.radio(r, th, controls_id(d), "Default", &d.density, 1)
	ui.radio(r, th, controls_id(d), "Comfortable", &d.density, 2)
	ui.toggle_switch(box, th, controls_id(d), "Dark mode", &d.dark)
	ui.toggle_switch(box, th, controls_id(d), "Wi-Fi", &d.wifi)
	ui.animated_switch(box, th, controls_id(d), "Auto save", &d.autosave)
	ui.animated_switch(box, th, controls_id(d), "Sync on launch", &d.sync)

	box = section(col, th, "Actions")
	r = ui.row(box, th)
	ui.button(r, th, controls_id(d), "Apply", .Filled, {on_click = controls_apply, user = d})
	section_reading(box, th, "Applied", fmt.tprintf("%d times", d.applied))
	r = ui.row(box, th)
	ui.split_button(r, th, controls_id(d), "Export", ui.options(r.ui, EXPORT_FORMATS[:]), &d.export_format, {style = {on_click = controls_export, user = d}})
	section_reading(box, th, "Format", EXPORT_FORMATS[d.export_format])
	section_reading(box, th, "Exported", fmt.tprintf("%d times", d.exports))
	ui.segmented_button(box, th, controls_id(d), []string{"Day", "Week", "Month"}, &d.span)
	r = ui.row(box, th)
	ui.toggle_button(r, th, controls_id(d), "Mute", &d.mute)
	ui.toggle_button(r, th, controls_id(d), "Pin", &d.pin)
}

// A 0..1 channel as a 0..255 byte, for the hex readout.
color_byte :: proc(v: f32) -> int {
	return int(clamp(v, 0, 1) * 255 + 0.5)
}

controls_right :: proc(col: bf.Element, th: ui.Theme, d: ^Controls) {
	box := section(col, th, "Sliders")
	section_reading(box, th, "Volume", fmt.tprintf("%.0f", d.volume))
	ui.slider(box, th, controls_id(d), &d.volume, {range = {0, 100}, snap = 5, markers = VOLUME_MARKS[:]})
	section_reading(box, th, "Brightness", fmt.tprintf("%.0f%%", d.brightness))
	ui.slider(box, th, controls_id(d), &d.brightness, {range = {0, 100}})
	section_reading(box, th, "Price", fmt.tprintf("$%.0f to $%.0f", d.price[0], d.price[1]))
	ui.range_slider(box, th, controls_id(d), &d.price[0], &d.price[1], {range = {0, 500}, snap = 10})
	r := ui.row(box, th)
	ui.slider(r, th, controls_id(d), &d.pan, {vertical = true, range = {-1, 1}, snap = 0.25, style = {height = 120}})
	side := bf.div(r, {direction = .Column, grow = 1, shrink = 1, gap = 8})
	section_reading(side, th, "Pan", fmt.tprintf("%+.2f", d.pan))
	section_note(side, th, "Drag the vertical track. Arrow keys step by 0.25.")

	box = section(col, th, "Color")
	ui.color_picker(box, th, controls_id(d), &d.color, {alpha = true})
	r = ui.row(box, th)
	palette := controls_palette()
	for c, i in palette {
		style := bf.Style{on_click = controls_pick_swatch, user = d}
		if c == d.color do style.border, style.border_width = th.colors.text, 2
		ui.color_swatch(r, th, u64(SWATCH_ID + i), c, style)
	}
	section_reading(box, th, "Hex", fmt.tprintf("#%02X%02X%02X", color_byte(d.color.r), color_byte(d.color.g), color_byte(d.color.b)))
	section_reading(box, th, "Alpha", fmt.tprintf("%d%%", color_byte(d.color.a)))
}
