// The forms gallery page: every field widget, validation, a calendar and a time picker.
// Each field reads and writes Forms. The editors that back the text fields are freed by forms_destroy.
package gallery

import bf "shared:bifrost"
import "shared:bifrost/edit"
import ui "../.."
import "core:fmt"
import "core:strings"

// Forms ids run 40000..49999. Controls uses 30000..39999.
FORMS_ID_BASE :: 40000

FOLDERS := [?]string{"~/Projects/lumen", "~/Documents/exports", "/Volumes/Archive/renders"}
QUALITY := [?]string{"Low", "Medium", "High", "Ultra"}
TIMEZONES := [?]string{"UTC", "Europe/Berlin", "America/New_York", "Asia/Tokyo", "Australia/Sydney"}
CITIES := [?]string{"Lisbon", "London", "Lyon", "Montreal", "Nairobi", "Osaka"}
COUNTRIES := [?]string{"Canada", "Chile", "Denmark", "Egypt", "France", "Germany", "Japan", "Kenya"}
CHANNELS := [?]string{"Email", "SMS", "Push", "Slack"}

Forms :: struct {
	next:          u64, // last id handed out this frame
	project, search, password, folder, slug, email, layer, city, country: edit.Edit,
	quantity, budget: f64,
	position:      [3]f64,
	quality, timezone: int,
	quality_open, timezone_open: bool,
	city_pick:     int, // combobox pick, -1 until one is chosen
	country_pick:  string, // last autocomplete pick
	tags:          int, // tags in the Labels field
	channels:      [4]bool, // mirrors the Multi_Select picks, which start empty
	folder_index:  int, // the next entry of FOLDERS that Browse writes
	due:           ui.Date,
	meeting:       ui.Time,
	saves:         int,
}

// An editor that holds s. Its bytes come from the default allocator, so forms_destroy frees them.
forms_text :: proc(s: string) -> edit.Edit {
	e, _ := edit.init(s)
	return e
}

// Sets the starting values and creates the editors. Call forms_destroy when the page closes.
forms_init :: proc(d: ^Forms) {
	d^ = {
		project = forms_text("Lumen"),
		search = forms_text(""),
		password = forms_text("correct horse"),
		folder = forms_text(FOLDERS[0]),
		slug = forms_text("lumen-project"),
		email = forms_text("ada@lumen"),
		layer = forms_text("Background"),
		city = forms_text(""),
		country = forms_text(""),
		quantity = 3, budget = 1250.5, position = {12.5, -4, 0},
		quality = 2, timezone = 1, city_pick = -1,
		due = {2027, 1, 15}, meeting = {14, 30},
	}
}

// Frees every editor, then clears the state.
forms_destroy :: proc(d: ^Forms) {
	edit.destroy(&d.project)
	edit.destroy(&d.search)
	edit.destroy(&d.password)
	edit.destroy(&d.folder)
	edit.destroy(&d.slug)
	edit.destroy(&d.email)
	edit.destroy(&d.layer)
	edit.destroy(&d.city)
	edit.destroy(&d.country)
	d^ = {}
}

forms_id :: proc(d: ^Forms) -> u64 {
	d.next += 1
	return d.next
}

// A slug has lowercase letters, digits and dashes only.
forms_check_slug :: proc(value: string) -> ui.Validation {
	if value == "" do return {message = "Slug is required"}
	for ch in value {
		ok := (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-'
		if !ok do return {message = "Use lowercase letters, digits and dashes"}
	}
	return {valid = true, message = "Looks good"}
}

// An address needs a name before the @, and a dot in the domain that is not at its end.
forms_check_email :: proc(value: string) -> ui.Validation {
	if value == "" do return {message = "Email is required"}
	at := strings.index_byte(value, '@')
	dot := strings.last_index_byte(value, '.')
	if at > 0 && dot > at + 1 && dot < len(value) - 1 do return {valid = true}
	return {message = "Use a form like name@company.com"}
}

forms_save :: proc(user: rawptr, _: u64) {
	d := cast(^Forms)user
	if forms_check_slug(edit.value(&d.slug)).valid && forms_check_email(edit.value(&d.email)).valid {
		d.saves += 1
	}
}

forms_browse :: proc(user: rawptr, _: u64) {
	d := cast(^Forms)user
	d.folder_index = (d.folder_index + 1) % len(FOLDERS)
	edit.select_all(&d.folder)
	_ = edit.insert(&d.folder, FOLDERS[d.folder_index])
}

forms_country_picked :: proc(user: rawptr, _: u64, picked: string) {
	d := cast(^Forms)user
	d.country_pick = picked
}

forms_labels_changed :: proc(user: rawptr, _: u64, tags: []string) {
	d := cast(^Forms)user
	d.tags = len(tags)
}

forms_channel_picked :: proc(user: rawptr, _: u64, picked: int) {
	d := cast(^Forms)user
	if picked >= 0 && picked < len(d.channels) do d.channels[picked] = !d.channels[picked]
}

forms_count :: proc(flags: []bool) -> int {
	n := 0
	for on in flags do if on do n += 1
	return n
}

forms_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Forms) {
	d.next = FORMS_ID_BASE
	page := bf.div(parent, {width = 1150, height = 740, direction = .Column, align = .Stretch, gap = 16})
	grid := bf.div(page, {direction = .Row, align = .Stretch, gap = 16, grow = 1, shrink = 1})
	forms_left(page_column(grid, th, forms_id(d)), th, d)
	forms_middle(page_column(grid, th, forms_id(d)), th, d)
	forms_right(page_column(grid, th, forms_id(d)), th, d)
}

forms_left :: proc(col: bf.Element, th: ui.Theme, d: ^Forms) {
	box := section(col, th, "Text fields")
	ui.text_field(box, th, forms_id(d), &d.project, {label = "Project name", hint = "Shown in the sidebar and in exports"})
	ui.search_bar(box, th, forms_id(d), &d.search, "Search assets")
	ui.password_field(box, th, forms_id(d), &d.password, {label = "Password", placeholder = "At least 8 characters"})
	ui.path_row(box, th, forms_id(d), &d.folder, forms_browse, d, {label = "Export folder"})

	box = section(col, th, "Validation")
	_, slug := ui.validated_field(box, th, forms_id(d), &d.slug, {check = forms_check_slug}, {label = "Project slug", placeholder = "lumen-project"})
	_, email := ui.validated_field(box, th, forms_id(d), &d.email, {check = forms_check_email}, {label = "Email", placeholder = "name@company.com"})
	valid := slug.valid && email.valid
	if valid {
		ui.status_banner(box, th, .Success, "Project details are valid.")
	} else {
		ui.status_banner(box, th, .Warning, "Fix the highlighted fields before you save.")
	}
	r := ui.row(box, th)
	ui.button(r, th, forms_id(d), "Save", .Filled, {on_click = forms_save, user = d, disabled = !valid})
	section_reading(box, th, "Saved", fmt.tprintf("%d times", d.saves))
}

forms_middle :: proc(col: bf.Element, th: ui.Theme, d: ^Forms) {
	box := section(col, th, "Choices")
	section_note(box, th, "Quality")
	ui.dropdown(box, th, forms_id(d), ui.options(box.ui, QUALITY[:]), &d.quality, {placeholder = "Choose quality", open = &d.quality_open})
	section_note(box, th, "Timezone")
	ui.dropdown(box, th, forms_id(d), ui.options(box.ui, TIMEZONES[:]), &d.timezone, {placeholder = "Pick a timezone", search = true, open = &d.timezone_open})
	section_note(box, th, "City")
	ui.combobox(box, th, forms_id(d), &d.city, ui.options(box.ui, CITIES[:]), {placeholder = "Type to filter cities"}, &d.city_pick)
	section_note(box, th, "Country")
	ui.autocomplete_field(box, th, forms_id(d), &d.country, {options = COUNTRIES[:], on_pick = forms_country_picked, user = d})
	section_reading(box, th, "Last pick", d.country_pick if d.country_pick != "" else "none")
	section_note(box, th, "Labels")
	ui.tag_input_field(box, th, forms_id(d), {on_change = forms_labels_changed, user = d})
	section_reading(box, th, "Tags", fmt.tprintf("%d", d.tags))
	section_note(box, th, "Channels")
	ui.multi_select_field(box, th, forms_id(d), {options = CHANNELS[:], on_pick = forms_channel_picked, user = d})
	section_reading(box, th, "Selected", fmt.tprintf("%d of %d", forms_count(d.channels[:]), len(CHANNELS)))
}

forms_right :: proc(col: bf.Element, th: ui.Theme, d: ^Forms) {
	box := section(col, th, "Date and time")
	section_note(box, th, "Due date, between Dec 2026 and Mar 2027")
	ui.calendar(box, th, forms_id(d), &d.due, {min = {2026, 12, 1}, max = {2027, 3, 31}})
	section_reading(box, th, "Due", fmt.tprintf("%04d-%02d-%02d", d.due.year, d.due.month, d.due.day))
	section_note(box, th, "Meeting time, 24-hour clock")
	ui.time_field(box, th, forms_id(d), &d.meeting)
	section_reading(box, th, "Meeting", fmt.tprintf("%02d:%02d", d.meeting.hour, d.meeting.minute))

	box = section(col, th, "Numbers", {gap = 4})
	ui.number_stepper(box, th, forms_id(d), &d.quantity, {min = 0, max = 99, step = 1, precision = 0, tag = "Qty"})
	ui.number_stepper(box, th, forms_id(d), &d.budget, {min = 0, max = 5000, step = 25, precision = 2, tag = "USD"})
	ui.vec_row(box, th, forms_id(d), "Position", d.position[:], {step = 0.5, precision = 2})
	ui.prop_row(box, th, "Opacity", "80%", {dirty = true, tone = .Accent})
	ui.prop_row(box, th, "Layer", "", {id = forms_id(d), editor = &d.layer})
}
