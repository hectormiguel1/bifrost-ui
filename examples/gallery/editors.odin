// The editors gallery page: editable code and prose, hex bytes, logs, diffs and formatted text.
// Every widget reads and writes Editors, so code edits, byte selection, filters and tabs persist.
package gallery

import bf "bifrost:."
import "bifrost:edit"
import ui "../.."

// Editors ids run 80000..89999.
@(private)
EDITORS_CODE_ID :: u64(80000)
@(private)
EDITORS_AREA_ID :: u64(80010)
@(private)
EDITORS_CODE_VIEW_ID :: u64(80020)
@(private)
EDITORS_HEX_ID :: u64(80100)
@(private)
EDITORS_LOG_ID :: u64(80200)
@(private)
EDITORS_LOG_CHIP_BASE :: u64(80210)
@(private)
EDITORS_DIFF_ID :: u64(80300)
@(private)
EDITORS_TEXT_TAB_ID :: u64(80400)
@(private)
EDITORS_MARKDOWN_ID :: u64(80410)
@(private)
EDITORS_RICH_ID :: u64(80420)
@(private)
EDITORS_PARAGRAPH_ID :: u64(80430)
@(private)
EDITORS_CLAMPED_ID :: u64(80440)
@(private)
EDITORS_SELECTABLE_ID :: u64(80450)

@(private)
EDITORS_CODE_SEED := [?]string{
	"package scene",
	"",
	"import \"core:fmt\"",
	"",
	"Clip :: struct {",
	"  start, length: f64,",
	"}",
	"",
	"// Trims a clip to end at time t.",
	"cut :: proc(c: Clip, t: f64) -> Clip {",
	"  stop := clamp(t, c.start, c.end)",
	"  n := stop - c.start",
	"  return {start = c.start, length = n}",
	"}",
	"",
	"main :: proc() {",
	"  c := Clip{start = 0, length = 4}",
	"  head := cut(c, 2)",
	"  fmt.println(head)",
	"}",
}

@(private)
EDITORS_CODE_VIEW_LINES := [?]string{
	"package scene",
	"",
	"cut :: proc(c: Clip, t: f64) -> Clip {",
	"  stop := clamp(t, c.start, c.end)",
	"  n := stop - c.start",
	"  return {start = c.start, length = n}",
	"}",
}

@(private)
EDITORS_NOTE_SEED := [?]string{
	"Review checklist",
	"1. Confirm the split keeps both halves inside the source range.",
	"2. Export light and dark captures once the layout settles.",
	"3. Delete temporary build artifacts before opening the PR.",
}

@(private)
EDITORS_HEX_BYTES := [?]u8{
	0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
	0x00, 0x00, 0x03, 0x20, 0x00, 0x00, 0x01, 0xE0, 0x08, 0x06, 0x00, 0x00, 0x00, 0x4A, 0x78, 0x9C,
	0x1D, 0x00, 0x00, 0x00, 0x09, 0x70, 0x48, 0x59, 0x73, 0x00, 0x00, 0x0B, 0x13, 0x00, 0x00, 0x0B,
	0x13, 0x01, 0x00, 0x9A, 0x9C, 0x18, 0x00, 0x00, 0x00, 0x07, 0x74, 0x49, 0x4D, 0x45, 0x07, 0xE8,
	0x0A, 0x1E, 0x0C, 0x2B, 0x1A, 0x5F, 0x4C, 0x3D, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54,
}

@(private)
EDITORS_LOG_ENTRIES := [?]ui.Log_Entry{
	{.Info, "Opened project 'Nyx Studio'"},
	{.Debug, "Loaded 128 glyphs in 6 ms"},
	{.Debug, "Compiled shader lit_pbr in 42 ms"},
	{.Info, "Autosave wrote scene.odin"},
	{.Warning, "brick_normal has no mip chain"},
	{.Warning, "FX Bloom target is 16-bit only"},
	{.Info, "Preview frame: 16.6 ms GPU"},
	{.Error, "Export failed: disk full at 98%"},
	{.Info, "Retry with smaller tiles"},
	{.Info, "Export finished: 24 tiles"},
}

@(private)
EDITORS_DIFF_LINES := [?]ui.Diff_Line{
	{.Context, "split :: proc(c: Clip, t: f64) -> (left, right: Clip) {", 12},
	{.Remove, "    left = {start = c.start, length = t - c.start}", 13},
	{.Remove, "    right = {start = t, length = c.start + c.length - t}", 14},
	{.Add, "    cut := clamp(t, c.start, c.start + c.length)", 13},
	{.Add, "    left = {start = c.start, length = cut - c.start}", 14},
	{.Add, "    right = {start = cut, length = c.start + c.length - cut}", 15},
	{.Context, "    return", 16},
	{.Context, "}", 17},
	{.Context, "", 18},
	{.Add, "// Both halves stay inside the source clip.", 19},
}

@(private)
EDITORS_MARKDOWN_SOURCE :: "# Release notes\nBuild **0.9.4** adds the table and editor views.\n\n- Tables resize columns and keep keys across filters\n- Editors support `Ctrl+Z` history and drag selection\n- Hex rows align bytes with their text column\n\n## Known limits\nSoft wraps stay inside one logical line."

@(private)
EDITORS_PROSE_TEXT :: "Paragraph wraps to the width of its container and keeps every explicit line break. Resize the window and the text reflows without rebuilding the caller's state."

@(private)
EDITORS_PROSE_LONG :: "Clamped paragraphs stop after the requested number of lines and mark the cut with an ellipsis. This longer sample keeps going so the second line is cut cleanly at the right edge of the card."

@(private)
EDITORS_SELECTABLE_TEXT :: "Selectable paragraphs are read-only. Drag across lines to select, Shift with the arrow keys extends the range, and Ctrl+C copies normalized text to the clipboard."

Editors :: struct {
	th:              ui.Theme,
	code_lines:      [dynamic]edit.Edit,
	note_lines:      [dynamic]edit.Edit,
	highlight_spans: [96]ui.Editor_Span,
	hex_data:        [len(EDITORS_HEX_BYTES)]u8,
	hex_selection:   [2]int,
	hex_cursor:      int,
	log_show:        [4]bool,
	text_tab:        int,
}

@(private)
editors_add_span :: proc(d: ^Editors, n: ^int, start, end: int, color: bf.Color) {
	if n^ >= len(d.highlight_spans) || start >= end do return
	d.highlight_spans[n^] = {start = start, end = end, color = color}
	n^ += 1
}

@(private)
editors_keyword :: proc(word: string) -> bool {
	switch word {
	case "package", "import", "proc", "struct", "enum", "union", "if", "else", "for", "in",
	     "return", "do", "switch", "case", "defer", "using", "true", "false", "nil":
		return true
	}
	return false
}

@(private)
editors_type :: proc(word: string) -> bool {
	switch word {
	case "int", "f32", "f64", "u8", "u32", "u64", "bool", "string", "Clip", "Edit":
		return true
	}
	return false
}

// Tokenizes one code editor line. Spans borrow Editors' buffer and are copied into labels at once.
@(private)
editors_highlight :: proc(user: rawptr, _: int, text: string) -> []ui.Editor_Span {
	d := cast(^Editors)user
	c := d.th.colors
	n := 0
	i := 0
	for i < len(text) && n < len(d.highlight_spans) {
		ch := text[i]
		if ch == '/' && i + 1 < len(text) && text[i + 1] == '/' {
			editors_add_span(d, &n, i, len(text), c.muted)
			break
		}
		if ch == '"' {
			j := i + 1
			for j < len(text) && text[j] != '"' do j += 1
			if j < len(text) do j += 1
			editors_add_span(d, &n, i, j, c.success)
			i = j
			continue
		}
		if (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '_' {
			j := i + 1
			for j < len(text) {
				next := text[j]
				if !((next >= 'a' && next <= 'z') || (next >= 'A' && next <= 'Z') || (next >= '0' && next <= '9') || next == '_') do break
				j += 1
			}
			word := text[i:j]
			if editors_keyword(word) {
				editors_add_span(d, &n, i, j, c.accent)
			} else if editors_type(word) {
				editors_add_span(d, &n, i, j, c.info)
			}
			i = j
			continue
		}
		if ch >= '0' && ch <= '9' {
			j := i + 1
			for j < len(text) && ((text[j] >= '0' && text[j] <= '9') || text[j] == '.') do j += 1
			editors_add_span(d, &n, i, j, c.warning)
			i = j
			continue
		}
		i += 1
	}
	return d.highlight_spans[:n]
}

@(private)
editors_note :: proc(parent: bf.Element, th: ui.Theme, text: string) {
	bf.label(parent, text, {fg = th.colors.muted, font_size = th.font.caption})
}

editors_init :: proc(d: ^Editors) {
	d^ = {
		th            = ui.dark_theme(),
		hex_data      = EDITORS_HEX_BYTES,
		hex_selection = {13, 20},
		hex_cursor    = 20,
		log_show      = {true, true, true, true},
		text_tab      = 0,
	}
	d.code_lines = make([dynamic]edit.Edit, 0, len(EDITORS_CODE_SEED))
	for line in EDITORS_CODE_SEED {
		e, _ := edit.init(line)
		append(&d.code_lines, e)
	}
	d.note_lines = make([dynamic]edit.Edit, 0, len(EDITORS_NOTE_SEED))
	for line in EDITORS_NOTE_SEED {
		e, _ := edit.init(line)
		append(&d.note_lines, e)
	}
}

editors_destroy :: proc(d: ^Editors) {
	for &line in d.code_lines do edit.destroy(&line)
	delete(d.code_lines)
	for &line in d.note_lines do edit.destroy(&line)
	delete(d.note_lines)
	d^ = {}
}

editors_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Editors) {
	d.th = th
	c := th.colors

	page := bf.div(parent, {width = 1150, height = 740, direction = .Column, align = .Stretch, gap = 16})
	cols := bf.div(page, {direction = .Row, align = .Start, gap = 16, grow = 1, shrink = 1})
	left := ui.column(cols, th, {gap = 16})
	middle := ui.column(cols, th, {gap = 16})
	right := ui.column(cols, th, {gap = 16})

	// Left: editable code, editable prose and a compact read-only code view.
	card := section(left, th, "Code editor")
	ui.code_editor(card, th, EDITORS_CODE_ID, &d.code_lines, {
		history_limit  = 80,
		highlight      = editors_highlight,
		highlight_user = d,
		style          = {
			height       = 188,
			bg           = c.inset,
			fg           = c.text,
			border       = c.outline,
			border_width = 1,
			radius       = th.radii.medium,
			padding      = bf.all(th.space.sm),
			font_size    = th.font.body,
			mono         = true,
		},
	})
	editors_note(card, th, "Live lines with syntax colors. Ctrl+Z undoes, Ctrl+Y redoes.")

	card = section(left, th, "Text area")
	ui.text_area(card, th, EDITORS_AREA_ID, &d.note_lines, {height = 96, font_size = th.font.body})
	editors_note(card, th, "Soft wraps keep one logical line. Drag to select, then copy or paste.")

	card = section(left, th, "Code view")
	ui.code_view(card, th, EDITORS_CODE_VIEW_ID, EDITORS_CODE_VIEW_LINES[:], {
		marked = 3,
		height = 140,
		style  = {
			bg           = c.inset,
			border       = c.outline,
			border_width = 1,
			radius       = th.radii.medium,
			padding      = bf.xy(th.space.sm, th.space.xs),
		},
	})

	// Middle: byte-level hex selection and a severity-filtered log.
	card = section(middle, th, "Hex viewer")
	ui.hex_view(card, th, EDITORS_HEX_ID, d.hex_data[:], {
		base      = 0x1000,
		columns   = 7,
		selection = &d.hex_selection,
		cursor    = &d.hex_cursor,
		height    = 188,
		style     = {
			bg           = c.inset,
			border       = c.outline,
			border_width = 1,
			radius       = th.radii.medium,
			padding      = bf.all(th.space.sm),
		},
	})
	editors_note(card, th, "Click or drag bytes. Shift extends; arrows and Page keys move the cursor.")

	card = section(middle, th, "Log console")
	chips := bf.div(card, {direction = .Row, align = .Center, gap = th.space.xs})
	ui.chip(chips, th, EDITORS_LOG_CHIP_BASE + 0, "Debug", .Filter, &d.log_show[0])
	ui.chip(chips, th, EDITORS_LOG_CHIP_BASE + 1, "Info", .Filter, &d.log_show[1])
	ui.chip(chips, th, EDITORS_LOG_CHIP_BASE + 2, "Warn", .Filter, &d.log_show[2])
	ui.chip(chips, th, EDITORS_LOG_CHIP_BASE + 3, "Error", .Filter, &d.log_show[3])

	show: bit_set[ui.Severity]
	if d.log_show[0] do show += {.Debug}
	if d.log_show[1] do show += {.Info}
	if d.log_show[2] do show += {.Warning}
	if d.log_show[3] do show += {.Error}
	ui.log_view(card, th, EDITORS_LOG_ID, EDITORS_LOG_ENTRIES[:], {
		show   = show,
		follow = true,
		height = 212,
		style  = {
			bg           = c.inset,
			border       = c.outline,
			border_width = 1,
			radius       = th.radii.medium,
			padding      = bf.xy(th.space.sm, th.space.xs),
		},
	})
	editors_note(card, th, "Severity chips filter the stream. The view follows new entries at the bottom.")

	// Right: a virtualized diff and formatted text behind one tab strip.
	card = section(right, th, "Diff viewer")
	ui.diff_view(card, th, EDITORS_DIFF_ID, EDITORS_DIFF_LINES[:], {
		height = 184,
		style  = {
			bg           = c.inset,
			border       = c.outline,
			border_width = 1,
			radius       = th.radii.medium,
			padding      = bf.xy(th.space.sm, th.space.xs),
		},
	})
	editors_note(card, th, "Removed lines are tinted red, added lines green. Scroll for the rest.")

	card = section(right, th, "Formatted text")
	tabs := [?]string{"Markdown", "Rich", "Prose", "Select"}
	body := ui.tab_view(card, th, EDITORS_TEXT_TAB_ID, tabs[:], &d.text_tab, ui.Tabs{style = {height = 270}})
	switch d.text_tab {
	case 0:
		ui.markdown_view(body, th, EDITORS_MARKDOWN_ID, EDITORS_MARKDOWN_SOURCE, {padding = bf.all(th.space.md)})
	case 1:
		rich := bf.frame_new(body.ui, [7]ui.Span)
		rich^ = {
			{content = "Release "},
			{content = "0.9.4", bold = true},
			{content = " adds "},
			{content = "code_editor", mono = true, color = c.accent},
			{content = ", "},
			{content = "hex_view", mono = true, color = c.accent},
			{content = " and diff tabs with shared undo history."},
		}
		ui.rich_text(body, th, EDITORS_RICH_ID, rich^[:], {padding = bf.all(th.space.md)})
	case 2:
		prose := bf.div(body, {
			direction = .Column,
			align     = .Stretch,
			gap       = th.space.sm,
			padding   = bf.all(th.space.md),
		})
		ui.paragraph(prose, th, EDITORS_PARAGRAPH_ID, EDITORS_PROSE_TEXT)
		bf.label(prose, "Clamped to two lines", {fg = c.muted, font_size = th.font.caption})
		ui.paragraph_clamped(prose, th, EDITORS_CLAMPED_ID, EDITORS_PROSE_LONG, 2, {fg = c.muted})
	case 3:
		sel := bf.div(body, {
			direction = .Column,
			align     = .Stretch,
			gap       = th.space.sm,
			padding   = bf.all(th.space.md),
		})
		ui.selectable_paragraph(sel, th, EDITORS_SELECTABLE_ID, EDITORS_SELECTABLE_TEXT)
		bf.label(sel, "Drag to select, then Ctrl+C to copy.", {fg = c.muted, font_size = th.font.caption})
	}
}
