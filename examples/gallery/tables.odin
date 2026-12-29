// The tables gallery page: data tables, keyed search, editable grid, inspector rows and lists.
// Every widget reads and writes Tables, so sorting, filtering, selection and edits persist.
package gallery

import bf "bifrost:."
import "bifrost:edit"
import "core:strings"
import ui "../.."

// Tables ids run 70000..79999.
@(private)
TABLES_DATA_ID :: u64(70000)
@(private)
TABLES_KEYED_ID :: u64(70100)
@(private)
TABLES_KEYED_FILTER_ID :: u64(70101)
@(private)
TABLES_GRID_ID :: u64(70200)
@(private)
TABLES_TILES_ID :: u64(70300)
@(private)
TABLES_LIST_ID :: u64(70400)
@(private)
TABLES_REORDER_ID :: u64(70500)

@(private)
Tables_Asset_Row :: struct {
	name, kind, size, status: string,
	bytes:                    int,
	tone:                     ui.Tone,
}

@(private)
TABLES_ASSET_COUNT :: 9
@(private)
TABLES_ASSETS := [TABLES_ASSET_COUNT]Tables_Asset_Row{
	{"Scene camera", "Camera", "4.2 KB", "Ready", 4300, .Success},
	{"Key light", "Light", "1.1 KB", "Review", 1126, .Warning},
	{"Floor mesh", "Mesh", "318 KB", "Ready", 325632, .Success},
	{"Sound bank", "Audio", "12.6 MB", "Failed", 13212058, .Danger},
	{"Particle preset", "Effect", "9.8 KB", "Draft", 10035, .Neutral},
	{"Material grid", "Material", "64 KB", "Ready", 65536, .Success},
	{"Rig controller", "Script", "3.4 KB", "Ready", 3482, .Success},
	{"Lens profile", "Config", "780 B", "Draft", 780, .Neutral},
	{"Shadow map", "Texture", "16 MB", "Review", 16777216, .Warning},
}

@(private)
TABLES_ASSET_COLUMNS := [?]ui.Column{
	{title = "Name", sortable = true},
	{title = "Type", width = 62, sortable = true},
	{title = "Size", width = 58, align = .End, mono = true, sortable = true},
	{title = "Status", width = 74, sortable = true},
}

@(private)
Tables_Job_Row :: struct {
	id:          u64,
	name, owner: string,
	state:       string,
	tone:        ui.Tone,
}

@(private)
TABLES_JOB_COUNT :: 9
@(private)
TABLES_JOBS := [TABLES_JOB_COUNT]Tables_Job_Row{
	{101, "Hero shot", "Ada", "Queued", .Info},
	{102, "Turntable", "Marcus", "Rendering", .Accent},
	{103, "Interior wide", "Priya", "Done", .Success},
	{104, "Close-up macro", "Lena", "Failed", .Danger},
	{105, "Product spin", "Theo", "Queued", .Info},
	{106, "Floor plan", "Noor", "Rendering", .Accent},
	{107, "Lighting pass", "Sam", "Review", .Warning},
	{108, "Title card", "Iris", "Done", .Success},
	{109, "Banner crop", "Owen", "Paused", .Neutral},
}

@(private)
TABLES_JOB_COLUMNS := [?]ui.Column{
	{title = "Job", sortable = true},
	{title = "Owner", width = 80, sortable = true},
	{title = "State", width = 88, sortable = true},
}

@(private)
TABLES_GRID_ROWS :: 7
@(private)
TABLES_GRID_COLS :: 3
@(private)
TABLES_GRID_COLUMNS := [?]ui.Column{
	{title = "Pass"},
	{title = "Samples", width = 82, align = .End},
	{title = "Budget", width = 76, align = .End},
}
@(private)
TABLES_GRID_SEED := [TABLES_GRID_ROWS * TABLES_GRID_COLS]string{
	"Shadow map", "2048", "4.2 ms",
	"GBuffer", "1024", "2.8 ms",
	"SSAO", "512", "1.6 ms",
	"Bloom mips", "768", "1.1 ms",
	"Tonemap", "1024", "0.9 ms",
	"FXAA", "1", "0.4 ms",
	"UI composite", "1024", "0.6 ms",
}

@(private)
TABLES_PROPS := [?]ui.Property{
	{name = "Output", header = true},
	{name = "Format", value = "OpenEXR · 16-bit", tone = .Accent},
	{name = "Resolution", value = "3840 × 2160"},
	{name = "Range", value = "0.0 - 16.0"},
	{name = "Color", header = true},
	{name = "View transform", value = "AgX · Medium High"},
	{name = "Exposure", value = "+0.35", dirty = true, tone = .Warning},
	{name = "Look", value = "None"},
}

@(private)
Tables_Tile_Info :: struct {
	title, subtitle, badge: string,
	tone:                   ui.Tone,
}

@(private)
TABLES_TILE_COUNT :: 4
@(private)
TABLES_TILES := [TABLES_TILE_COUNT]Tables_Tile_Info{
	{"Render queue", "6 jobs waiting for the GPU", "6", .Accent},
	{"Texture cache", "128 assets · 412 MB on disk", "OK", .Success},
	{"Export presets", "4 targets · EXR, PNG, MP4", "4", .Info},
	{"Review links", "2 links expire in 24 hours", "2", .Warning},
}

@(private)
Tables_List_Info :: struct {
	name, meta, badge: string,
	tone:              ui.Tone,
}

@(private)
TABLES_LIST_COUNT :: 12
@(private)
TABLES_LIST_ROWS := [TABLES_LIST_COUNT]Tables_List_Info{
	{"hero_shot.exr", "4K · 18 MB", "Done", .Success},
	{"turntable.mp4", "1080p · 64 MB", "Done", .Success},
	{"interior_wide.exr", "4K · 22 MB", "Rendering", .Accent},
	{"lighting_pass.exr", "2K · 9 MB", "Review", .Warning},
	{"closeup_macro.exr", "4K · 21 MB", "Failed", .Danger},
	{"product_spin.mp4", "1080p · 41 MB", "Queued", .Info},
	{"title_card.png", "4K · 3 MB", "Done", .Success},
	{"banner_crop.png", "2K · 2 MB", "Paused", .Neutral},
	{"floor_plan.exr", "2K · 8 MB", "Done", .Success},
	{"palette.png", "1K · 420 KB", "Done", .Success},
	{"contact_sheet.png", "2K · 1.8 MB", "Ready", .Accent},
	{"poster_frame.exr", "4K · 19 MB", "Queued", .Info},
}

@(private)
TABLES_REORDER_COUNT :: 5
@(private)
TABLES_REORDER_SEED := [TABLES_REORDER_COUNT]string{"Background", "Shadows", "Lighting", "Post FX", "UI overlay"}

Tables :: struct {
	th:              ui.Theme,
	asset_order:     [TABLES_ASSET_COUNT]int,
	asset_cursor:    int,
	asset_sort:      ui.Sort,
	keyed_filter:    edit.Edit,
	keyed_visible:   [TABLES_JOB_COUNT]int,
	keyed_count:     int,
	keyed_cursor:    int,
	keyed_selected:  u64,
	keyed_sort:      ui.Sort,
	grid_cells:      []edit.Edit,
	grid_widths:     [TABLES_GRID_COLS]f32,
	grid_selection:  ui.Grid_Cell,
	tile_selected:   int,
	list_cursor:     int,
	reorder_items:   [TABLES_REORDER_COUNT]string,
}

@(private)
tables_lower :: proc(c: u8) -> u8 {
	return c + 32 if c >= 'A' && c <= 'Z' else c
}

@(private)
tables_contains_fold :: proc(haystack, needle: string) -> bool {
	if len(needle) == 0 do return true
	if len(needle) > len(haystack) do return false
	for i in 0 ..= len(haystack) - len(needle) {
		match := true
		for j in 0 ..< len(needle) {
			if tables_lower(haystack[i + j]) != tables_lower(needle[j]) {
				match = false
				break
			}
		}
		if match do return true
	}
	return false
}

@(private)
tables_asset_less :: proc(a, b: Tables_Asset_Row, col: int) -> bool {
	switch col {
	case 0: return strings.compare(a.name, b.name) < 0
	case 1: return strings.compare(a.kind, b.kind) < 0
	case 2: return a.bytes < b.bytes
	case 3: return strings.compare(a.status, b.status) < 0
	}
	return strings.compare(a.name, b.name) < 0
}

@(private)
tables_sort_assets :: proc(d: ^Tables) {
	for i in 0 ..< TABLES_ASSET_COUNT do d.asset_order[i] = i
	s := d.asset_sort
	if s.order == .None || s.column < 0 || s.column >= len(TABLES_ASSET_COLUMNS) do return
	for i in 1 ..< TABLES_ASSET_COUNT {
		key := d.asset_order[i]
		j := i - 1
		for j >= 0 {
			a, b := TABLES_ASSETS[d.asset_order[j]], TABLES_ASSETS[key]
			move := tables_asset_less(b, a, s.column) if s.order == .Ascending else tables_asset_less(a, b, s.column)
			if !move do break
			d.asset_order[j + 1] = d.asset_order[j]
			j -= 1
		}
		d.asset_order[j + 1] = key
	}
}

@(private)
tables_asset_cell :: proc(user: rawptr, row, col: int) -> string {
	d := cast(^Tables)user
	if row < 0 || row >= TABLES_ASSET_COUNT do return ""
	a := TABLES_ASSETS[d.asset_order[row]]
	switch col {
	case 0: return a.name
	case 1: return a.kind
	case 2: return a.size
	case 3: return a.status
	}
	return ""
}

@(private)
tables_asset_render :: proc(cell: bf.Element, row, col: int, user: rawptr) -> bool {
	d := cast(^Tables)user
	if col != 3 || row < 0 || row >= TABLES_ASSET_COUNT do return false
	a := TABLES_ASSETS[d.asset_order[row]]
	ui.pill(cell, d.th, a.status, a.tone)
	return true
}

@(private)
tables_asset_tone :: proc(user: rawptr, row: int) -> ui.Tone {
	d := cast(^Tables)user
	if row < 0 || row >= TABLES_ASSET_COUNT do return .Neutral
	return .Danger if TABLES_ASSETS[d.asset_order[row]].tone == .Danger else .Neutral
}

@(private)
tables_job_less :: proc(a, b: Tables_Job_Row, col: int) -> bool {
	switch col {
	case 0: return strings.compare(a.name, b.name) < 0
	case 1: return strings.compare(a.owner, b.owner) < 0
	case 2: return strings.compare(a.state, b.state) < 0
	}
	return strings.compare(a.name, b.name) < 0
}

@(private)
tables_keyed_rebuild :: proc(d: ^Tables) {
	query := edit.value(&d.keyed_filter)
	d.keyed_count = 0
	for job, i in TABLES_JOBS {
		if len(query) > 0 && !tables_contains_fold(job.name, query) &&
		   !tables_contains_fold(job.owner, query) && !tables_contains_fold(job.state, query) {
			continue
		}
		d.keyed_visible[d.keyed_count] = i
		d.keyed_count += 1
	}
	s := d.keyed_sort
	if s.order == .None || s.column < 0 || s.column >= len(TABLES_JOB_COLUMNS) do return
	for i in 1 ..< d.keyed_count {
		key := d.keyed_visible[i]
		j := i - 1
		for j >= 0 {
			a, b := TABLES_JOBS[d.keyed_visible[j]], TABLES_JOBS[key]
			move := tables_job_less(b, a, s.column) if s.order == .Ascending else tables_job_less(a, b, s.column)
			if !move do break
			d.keyed_visible[j + 1] = d.keyed_visible[j]
			j -= 1
		}
		d.keyed_visible[j + 1] = key
	}
}

@(private)
tables_keyed_cell :: proc(user: rawptr, row, col: int) -> string {
	d := cast(^Tables)user
	if row < 0 || row >= d.keyed_count do return ""
	job := TABLES_JOBS[d.keyed_visible[row]]
	switch col {
	case 0: return job.name
	case 1: return job.owner
	case 2: return job.state
	}
	return ""
}

@(private)
tables_keyed_render :: proc(cell: bf.Element, row, col: int, user: rawptr) -> bool {
	d := cast(^Tables)user
	if col != 2 || row < 0 || row >= d.keyed_count do return false
	job := TABLES_JOBS[d.keyed_visible[row]]
	ui.pill(cell, d.th, job.state, job.tone)
	return true
}

@(private)
tables_keyed_key :: proc(user: rawptr, row: int) -> u64 {
	d := cast(^Tables)user
	if row < 0 || row >= d.keyed_count do return 0
	return TABLES_JOBS[d.keyed_visible[row]].id
}

@(private)
tables_grid_cell :: proc(user: rawptr, row, col: int) -> ^edit.Edit {
	d := cast(^Tables)user
	return &d.grid_cells[row * TABLES_GRID_COLS + col]
}

@(private)
Tables_Tile_Ctx :: struct {
	d:     ^Tables,
	index: int,
}

@(private)
tables_tile_click :: proc(user: rawptr, _: u64) {
	ctx := cast(^Tables_Tile_Ctx)user
	ctx.d.tile_selected = ctx.index
}

@(private)
tables_list_row :: proc(row: bf.Element, index: int, user: rawptr) {
	d := cast(^Tables)user
	if index < 0 || index >= TABLES_LIST_COUNT do return
	item := TABLES_LIST_ROWS[index]
	ui.icon(row, .Dot, ui.tone_color(d.th, item.tone), 8)
	bf.label(row, item.name, {grow = 1, shrink = 1, clip = true})
	bf.label(row, item.meta, {shrink = 0, mono = true, fg = d.th.colors.muted, font_size = d.th.font.caption})
	ui.pill(row, d.th, item.badge, item.tone)
}

@(private)
tables_reorder_move :: proc(user: rawptr, from, to: int) {
	d := cast(^Tables)user
	if from < 0 || from >= TABLES_REORDER_COUNT || to < 0 || to >= TABLES_REORDER_COUNT || from == to do return
	item := d.reorder_items[from]
	if from < to {
		for i in from ..< to do d.reorder_items[i] = d.reorder_items[i + 1]
	} else {
		for i := from; i > to; i -= 1 do d.reorder_items[i] = d.reorder_items[i - 1]
	}
	d.reorder_items[to] = item
}

@(private)
tables_reorder_row :: proc(row: bf.Element, index: int, user: rawptr) {
	d := cast(^Tables)user
	if index < 0 || index >= TABLES_REORDER_COUNT do return
	c := d.th.colors
	line := bf.div(row, {
		direction = .Row,
		align     = .Center,
		gap       = d.th.space.sm,
		height    = 30,
		padding   = bf.xy(d.th.space.md, 0),
		bg        = c.raised if index % 2 == 1 else c.surface,
	})
	ui.icon(line, .Dot, c.muted, 8)
	bf.label(line, d.reorder_items[index], {grow = 1, shrink = 1, clip = true})
	bf.label(line, "Layer", {shrink = 0, fg = c.muted, font_size = d.th.font.caption})
}

@(private)
tables_note :: proc(parent: bf.Element, th: ui.Theme, text: string) {
	bf.label(parent, text, {fg = th.colors.muted, font_size = th.font.caption})
}

tables_init :: proc(d: ^Tables) {
	d^ = {
		th             = ui.dark_theme(),
		asset_cursor   = 0,
		asset_sort     = {column = 0, order = .Ascending},
		keyed_cursor   = -1,
		keyed_selected = TABLES_JOBS[0].id,
		keyed_sort     = {column = 0, order = .Ascending},
		grid_widths    = {150, 78, 76},
		grid_selection = {0, 0},
		tile_selected  = 0,
		list_cursor    = 0,
		reorder_items  = TABLES_REORDER_SEED,
	}
	d.keyed_filter, _ = edit.init("")
	d.grid_cells = make([]edit.Edit, TABLES_GRID_ROWS * TABLES_GRID_COLS)
	for value, i in TABLES_GRID_SEED {
		cell, _ := edit.init(value)
		d.grid_cells[i] = cell
	}
	tables_sort_assets(d)
	tables_keyed_rebuild(d)
}

tables_destroy :: proc(d: ^Tables) {
	edit.destroy(&d.keyed_filter)
	for &cell in d.grid_cells do edit.destroy(&cell)
	delete(d.grid_cells)
	d^ = {}
}

tables_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Tables) {
	d.th = th
	tables_sort_assets(d)
	tables_keyed_rebuild(d)

	page := bf.div(parent, {width = 1150, height = 740, direction = .Column, align = .Stretch, gap = 16})
	cols := bf.div(page, {direction = .Row, align = .Start, gap = 16, grow = 1, shrink = 1})
	left := ui.column(cols, th, {gap = 16})
	middle := ui.column(cols, th, {gap = 16})
	right := ui.column(cols, th, {gap = 16})

	// Left: sortable data table with status pills and a searchable keyed table.
	card := section(left, th, "Data table")
	ui.data_table(card, th, TABLES_DATA_ID, ui.Table{
		columns = TABLES_ASSET_COLUMNS[:],
		rows    = TABLES_ASSET_COUNT,
		cell    = tables_asset_cell,
		render  = tables_asset_render,
		tone    = tables_asset_tone,
		cursor  = &d.asset_cursor,
		sort    = &d.asset_sort,
		user    = d,
		height  = 196,
	})
	tables_note(card, th, "Click a header to sort. Failed assets carry a soft danger tint.")

	card = section(left, th, "Keyed table")
	ui.keyed_table(card, th, TABLES_KEYED_ID, ui.Table{
		columns = TABLES_JOB_COLUMNS[:],
		rows    = d.keyed_count,
		cell    = tables_keyed_cell,
		render  = tables_keyed_render,
		cursor  = &d.keyed_cursor,
		sort    = &d.keyed_sort,
		empty   = "No jobs match the filter",
		user    = d,
		height  = 168,
	}, &d.keyed_selected, tables_keyed_key, &d.keyed_filter, TABLES_KEYED_FILTER_ID)
	tables_note(card, th, "Type to filter. The selected record keeps its key when hidden.")

	// Middle: editable cells with resizable columns and a read-only property grid.
	card = section(middle, th, "Editable data grid")
	ui.data_grid(card, th, TABLES_GRID_ID, ui.Grid{
		columns   = TABLES_GRID_COLUMNS[:],
		rows      = TABLES_GRID_ROWS,
		cell      = tables_grid_cell,
		widths    = d.grid_widths[:],
		selection = &d.grid_selection,
		user      = d,
		height    = 196,
		style     = {border = th.colors.divider, border_width = 1, radius = th.radii.medium},
	})
	tables_note(card, th, "Drag header edges to resize. Tab moves between live cell editors.")

	card = section(middle, th, "Property grid")
	ui.property_grid(card, th, TABLES_PROPS[:], 104, {
		border       = th.colors.divider,
		border_width = 1,
		radius       = th.radii.medium,
		clip         = true,
	})
	tables_note(card, th, "Grouped inspector rows. A dirty value shows an amber dot.")

	// Right: selectable tiles, a virtual list and a drag-reorder list.
	card = section(right, th, "List tiles")
	tiles := bf.div(card, {direction = .Column, align = .Stretch})
	for tile, i in TABLES_TILES {
		ctx := bf.frame_new(card.ui, Tables_Tile_Ctx)
		ctx^ = {d, i}
		row := ui.list_tile(tiles, th, TABLES_TILES_ID + u64(i), tile.title, tile.subtitle, d.tile_selected == i, {
			on_click = tables_tile_click,
			user     = ctx,
		})
		ui.icon(row.leading, .Dot, ui.tone_color(th, tile.tone), 10)
		ui.pill(row.trailing, th, tile.badge, tile.tone)
	}

	card = section(right, th, "Virtual list")
	ui.list_view(card, th, TABLES_LIST_ID, TABLES_LIST_COUNT, tables_list_row, {
		cursor = &d.list_cursor,
		user   = d,
		height = 168,
		style  = {
			bg           = th.colors.surface,
			border       = th.colors.divider,
			border_width = 1,
			radius       = th.radii.medium,
		},
	})

	card = section(right, th, "Reorderable list")
	ui.reorderable_list(card, th, TABLES_REORDER_ID, {
		count      = TABLES_REORDER_COUNT,
		height     = 150,
		row_height = 30,
		user       = d,
		render     = tables_reorder_row,
		move       = tables_reorder_move,
		style      = {
			border       = th.colors.divider,
			border_width = 1,
			radius       = th.radii.medium,
			clip         = true,
		},
	})
}
