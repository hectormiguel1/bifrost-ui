package ui_text

import bf "bifrost:."
import "core:math"
import "core:hash"
import "../core"
import "../overlays"

Severity :: enum {Debug, Info, Warning, Error}

Log_Entry :: struct {
	severity: Severity,
	text:     string,
}

Log :: struct {
	show:   bit_set[Severity], // empty shows every severity
	filter: string,            // keeps entries that contain it, ignoring ASCII case
	follow: bool,              // stays on the newest entry while the view is at the bottom
	height: f32,               // 0 fills the parent
	style:  bf.Style,
	// Optional per-row prefix, suitable for timestamps or subsystem names.
	prefix: proc(entry_index: int, user: rawptr) -> string,
	// Receives the original entry index even when filtered. Replaces prefix and text.
	render: bf.List_Row,
	user:   rawptr,
	// Receives the number of rows that pass show and filter, when non-nil.
	matched: ^int,
}

@(private) LOG_ALL :: bit_set[Severity]{.Debug, .Info, .Warning, .Error}

Log_Ctx :: struct {
	id, theme_key: u64,
	entries: []Log_Entry,
	show:    bit_set[Severity],
	filter:  overlays.Fold_Needle,
	th:      core.Theme,
	n:       int, // matches
	want:    int, // match number of held[0]: the first row at the top of the scroll, less overscan
	win:     int, // rows in each half of held
	held:    []int, // the window of matches, then the last win matches as a ring; nil when every entry shows
	prefix:  proc(entry_index: int, user: rawptr) -> string,
	render:  bf.List_Row,
	user:    rawptr,
}

// Log lines with a severity tag, filtered by severity and text. Only rows in view are built.
log_view :: proc(parent: bf.Element, th: core.Theme, id: u64, entries: []Log_Entry, o := Log{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	v, _ := bf.keep(ui, id, core.View)
	x := bf.frame_new(ui, Log_Ctx)
	x.id, x.theme_key = id, core.row_theme_key(th)
	x.entries, x.th, x.show, x.prefix, x.render, x.user = entries, th, o.show, o.prefix, o.render, o.user
	rh := core.row_height(th) - 4
	// At the bottom, stay there as entries arrive: bf.list clamps this to the new end.
	if o.follow && (!v.follow || v.scroll.y >= v.scroll.limit) do v.scroll.y = max(f32)
	v.follow = o.follow
	n := len(entries)
	s := core.style_merge({bg = c.inset, fg = c.text, font_size = th.font.body}, o.style)
	if o.filter != "" || (o.show != {} && o.show != LOG_ALL) {
		overlays.fold_set(&x.filter, o.filter)
		n = log_scan(x, ui, v, max(o.height, s.height, v.h), rh, s.padding.top)
	}
	x.n = n
	if o.matched != nil do o.matched^ = n
	return core.view_list(parent, id, v, n, rh, o.height, log_row, x, s)
}

// One pass counts the matches and keeps the rows at the top of the scroll, and the last rows, which a
// follow or a clamp at the end shows. The window is sized for the viewport, so the frame cost follows
// its height, not the entry count.
log_scan :: proc(x: ^Log_Ctx, ui: ^bf.UI, v: ^core.View, height, rh: f32, pad_top: f32 = 0) -> int {
	// Bounded before the int conversions: an infinite height would make them undefined, and NaN is no height.
	h := clamp(height, 0, f32(1 << 30)) if height == height else 0
	// Never more rows than entries: a huge viewport must not size the window past the list.
	win := clamp(int(math.ceil(h / rh)) + 2 * bf.LIST_OVERSCAN + 2, 1, max(len(x.entries), 1))
	top := min(max(v.scroll.y - pad_top, 0) / rh, f32(1 << 30))
	want := max(int(top) - bf.LIST_OVERSCAN, 0)
	x.win, x.want = win, want
	held := bf.frame_slice(ui, int, 2 * win)
	x.held = held
	// Locals keep the loop's inputs in registers, and the writes into held cannot alias them.
	f, show := x.filter, x.show
	filter_sev := show != {} && show != LOG_ALL
	filter_text := f.n > 0
	k, tail := 0, 0 // tail is k % win, kept without a divide
	for &e, i in x.entries {
		if filter_sev && log_sev(e.severity) not_in show do continue
		if filter_text && !overlays.fold_contains(e.text, &f) do continue
		if uint(k - want) < uint(win) do held[k - want] = i
		held[win + tail] = i
		k, tail = k + 1, tail + 1
		if tail == win do tail = 0
	}
	return k
}

// The entry under row, which counts matches. The window and the tail answer from memory; any other
// row costs a scan of the entries, exact but slow, for a viewport taller than the window.
log_index :: proc(x: ^Log_Ctx, row: int) -> int {
	if x.held == nil do return row
	if row >= x.want && row - x.want < x.win do return x.held[row - x.want]
	if row >= x.n - x.win do return x.held[x.win + row % x.win]
	k := row
	for e, i in x.entries {
		if (x.show != {} && log_sev(e.severity) not_in x.show) || !overlays.fold_contains(e.text, &x.filter) do continue
		if k == 0 do return i
		k -= 1
	}
	return 0
}

// A severity outside the enum reads as Debug, so a bad entry cannot index past the tables.
@(private) log_sev :: proc(s: Severity) -> Severity {
	return s if int(s) >= 0 && int(s) < len(Severity) else .Debug
}

@(rodata, private) LOG_TONE := [Severity]core.Tone{
	.Debug = .Neutral, .Info = .Info, .Warning = .Warning, .Error = .Danger,
}

@(rodata, private) LOG_NAME := [Severity]string{
	.Debug = "DEBUG", .Info = "INFO", .Warning = "WARN", .Error = "ERROR",
}

@(private) log_row :: proc(row: bf.Element, index: int, user: rawptr) {
	x := cast(^Log_Ctx)user
	entry_index := log_index(x, index)
	if x.render != nil {
		x.render(row, entry_index, x.user)
		return
	}
	line := bf.div(row, {direction = .Row, align = .Center, grow = 1, gap = x.th.space.md, padding = bf.xy(x.th.space.md, 0)})
	if x.prefix != nil {
		if prefix := x.prefix(entry_index, x.user); prefix != "" {
			bf.label(line, prefix, {shrink = 1, clip = true, fg = x.th.colors.muted, mono = true})
		}
	}
	e := x.entries[entry_index]
	key := hash.fnv64a(transmute([]byte)e.text, x.theme_key ~ u64(log_sev(e.severity)))
	core.cached_row(line, x.id, entry_index, key, log_content, x)
}

@(private) log_content :: proc(line: bf.Element, index: int, user: rawptr) {
	x := cast(^Log_Ctx)user
	e := x.entries[index]
	sev := log_sev(e.severity)
	ink := core.tone_color(x.th, LOG_TONE[sev])
	bf.label(line, LOG_NAME[sev], {width = 48, fg = ink, bold = true, font_size = x.th.font.caption})
	text_ink := ink if sev >= .Warning else x.th.colors.text
	bf.label(line, e.text, {grow = 1, shrink = 1, clip = true, mono = true, fg = text_ink})
}
