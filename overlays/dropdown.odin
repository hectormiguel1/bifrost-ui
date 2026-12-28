package overlays

import bf "bifrost:."
import "bifrost:edit"
import "base:intrinsics"
import "base:runtime"
import "core:simd"
import "core:slice"
import "core:unicode/utf8"
import "../controls"
import "../core"

// A choice in a dropdown, a menu or the command palette.
Option :: struct {
	label:     string,
	detail:    string, // right side: a shortcut or a badge
	tone:      core.Tone,   // colors detail
	disabled:  bool,
	separator: bool,   // a rule; label is ignored
	checked:   bool,
	description: string,
	category:    string,
}

Menu :: struct {
	placeholder: string, // trigger text with nothing picked, and the hint of the search line
	search:      bool,   // typing filters the options
	width:       f32,    // 0 takes the anchor's width, at least 160
	max_rows:    int,    // 0 is 8
	on:          proc(user: rawptr, id: u64), // after a pick
	user:        rawptr,
	open:        ^bool,    // the open flag: set it to open, and a pick or Escape clears it; nil keeps it inside. dropdown, combobox and split_button open under their trigger; context_menu opens at the pointer
	style:       bf.Style, // of the trigger
	fuzzy:       bool, // rank command palette options by subsequence score
}

// Options from plain labels, in frame memory.
options :: proc(ui: ^bf.UI, labels: []string) -> []Option {
	out := bf.frame_slice(ui, Option, len(labels))
	for &o, i in out do o.label = labels[i]
	return out
}

// Retained per popup, under the popup's id.
Popup :: struct {
	using rows:  core.Rows,
	open, shown: bool,
	flag:        ^bool, // the caller's open flag, or nil; menu_open sets it too
	anchor:      bf.Rect,
	back:        u64, // focus to restore on close
	filter:      edit.Edit,
	fuzzy_key:   uintptr,
	ranked:      [dynamic]Ranked_Option,
	armed_item:  int, // the option the press landed on; a rebuild that puts another under the row disarms it
}

@(private) Ranked_Option :: struct {index, score: int}

@(private) Popup_Ctx :: struct {
	using rc: core.Rows_Ctx,
	p:        ^Popup,
	menu:     u64, // the popup's id; rc.id is the list's
	trigger:  bf.Element,
	open:     ^bool,
	items:    []Option,
	visible:  []int, // row to item, a prefix of slots
	built:    []int, // visible as the finished tree shows it
	slots:    []int, // one per item
	ident:    bool,  // nothing filters: row is the item, and visible, built and slots stay empty
	picked:   ^int,
	filter:   ^edit.Edit, // the popup's search text, or a combobox's own text
	field:    bool,       // a combobox: its field keeps the focus and takes the picked label
	o:        Menu,
}

// What a trigger needs to open its popup. p is the popup's state, kept by the trigger for its paint.
@(private) Anchor :: struct {
	ui:   ^bf.UI,
	menu: u64,
	el:   bf.Element,
	p:    ^Popup,
}

// Opens the popup built under id, below anchor. Call it from a callback.
menu_open :: proc(ui: ^bf.UI, id: u64, anchor: bf.Rect) {
	if p := bf.kept(ui, id, Popup); p != nil {
		p.open, p.anchor = true, anchor
		if p.flag != nil do p.flag^ = true
	}
}

@(private) anchor_open :: proc(user: rawptr, _: u64) {
	a := cast(^Anchor)user
	menu_open(a.ui, a.menu, bf.bounds(a.el))
}

// The trigger's bounds from its last paint, so a menu opened by its flag alone lands under it.
@(private) anchor_paint :: proc(c: bf.Canvas, user: rawptr) {
	a := cast(^Anchor)user
	move_anchor(a.ui, a.p, c.bounds)
}

// A menu that is open when its trigger moves is placed again on the next frame.
@(private) move_anchor :: proc(ui: ^bf.UI, p: ^Popup, at: bf.Rect) {
	if p.anchor == at do return
	p.anchor = at
	if p.shown do bf.notify(ui)
}

// A combobox's paint is its field's bounds, and its user is the popup.
@(private) combo_paint :: proc(c: bf.Canvas, user: rawptr) {
	ctx := cast(^Popup_Ctx)user
	move_anchor(ctx.ui, ctx.p, c.bounds)
}

// The popup's state under id, kept for this frame. A trigger keeps it before it builds, for its paint.
@(private) popup_state :: proc(ui: ^bf.UI, id: u64) -> ^Popup {
	p, created := bf.keep(ui, id, Popup, proc(state: rawptr) {
		popup := cast(^Popup)state
		edit.destroy(&popup.filter)
		delete(popup.ranked)
	})
	// Retained state uses the UI's allocator, whatever the context is when it is freed.
	if created {
		p.filter.bytes.allocator = ui.allocator
		p.ranked.allocator = ui.allocator
	}
	return p
}

// The trigger for a popup under id: its anchor, with the popup's state held for paint.
@(private) trigger :: proc(ui: ^bf.UI, id: u64) -> ^Anchor {
	a := bf.frame_new(ui, Anchor)
	a.ui, a.menu = ui, bf.sub(id, core.Part.Menu)
	a.p = popup_state(ui, a.menu)
	return a
}

// Down and Up open a closed popup from its focused trigger.
@(private) anchor_keys :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	if ev.kind != .Key_Down || (ev.key != .Down && ev.key != .Up) do return false
	anchor_open(user, id)
	return true
}

@(private) popup :: proc(
	ui: ^bf.UI, th: core.Theme, id: u64, items: []Option, picked: ^int, o: Menu, filter: ^edit.Edit = nil,
) -> ^Popup_Ctx {
	p := popup_state(ui, id)
	c := bf.frame_new(ui, Popup_Ctx)
	c.ui, c.menu, c.th, c.p, c.items, c.picked, c.o = ui, id, th, p, items, picked, o
	p.flag = o.open
	c.open = o.open if o.open != nil else &p.open
	c.filter, c.field = filter if filter != nil else &p.filter, filter != nil
	c.r, c.row_h, c.quick = &p.rows, core.row_height(th), true
	c.enabled, c.activate, c.keys, c.render, c.owner = popup_enabled, popup_pick, popup_keys, popup_row, c
	c.pointer, c.press = popup_pointer, popup_press
	// Closed, nothing is listed, so the items are neither searched nor copied.
	c.ident = !o.search && filter == nil
	if !c.open^ do return c
	if c.ident {
		c.count = len(items)
		popup_cursor(c)
		return c
	}
	c.slots = bf.frame_slice(ui, int, len(items))
	popup_filter(c)
	c.built = bf.frame_slice(ui, int, c.count)
	copy(c.built, c.visible)
	return c
}

// Runs at build and before each key, so a pick always maps through the text as typed.
@(private) popup_filter :: proc(c: ^Popup_Ctx) {
	if c.ident || !c.open^ do return
	needle := edit.value(c.filter) if c.o.search || c.field else ""
	f: Fold_Needle
	fold_set(&f, needle)
	n := 0
	if c.o.fuzzy && f.n > 0 {
		rank_commands(c.p, c.items, needle)
		n = len(c.p.ranked)
		for e, i in c.p.ranked do c.slots[i] = e.index
	} else {
		for item, i in c.items {
			if f.n > 0 && (item.separator || !fold_contains(item.label, &f)) do continue
			c.slots[n], n = i, n + 1
		}
	}
	c.visible, c.count = c.slots[:n], n
	popup_cursor(c)
}

// Keep only the sorted indices and scores. Option text can change in place.
@(private) rank_commands :: proc(p: ^Popup, items: []Option, needle: string) {
	key := uintptr(bf.hash_values(needle, len(items)))
	for &item in items {
		key = runtime.default_hasher_string(&item.label, key ~ uintptr(item.separator))
		key = runtime.default_hasher_string(&item.description, key)
		key = runtime.default_hasher_string(&item.category, key)
	}
	if size_of(uintptr) == 8 && key == p.fuzzy_key && key != 0 do return

	p.fuzzy_key = 0
	clear(&p.ranked)
	if reserve(&p.ranked, len(items)) != nil do return
	for &item, i in items {
		if item.separator do continue
		best, matched := fuzzy_score(needle, item.label)
		for text in ([2]string{item.description, item.category}) {
			if text == "" do continue
			if score, ok := fuzzy_score(needle, text); ok && (!matched || score > best) {
				best, matched = score, true
			}
		}
		if matched do append(&p.ranked, Ranked_Option{i, best})
	}
	slice.sort_by(p.ranked[:], proc(a, b: Ranked_Option) -> bool {
		if a.score != b.score do return a.score > b.score
		return a.index < b.index
	})
	p.fuzzy_key = key
}

@(private)
fuzzy_score :: proc(query, candidate: string) -> (int, bool) {
	qi, score, previous, run := 0, 0, -2, 0
	for ci := 0; ci < len(candidate) && qi < len(query); ci += 1 {
		if fold_byte(candidate[ci]) != fold_byte(query[qi]) do continue
		score += 10
		if ci == 0 do score += 16
		if ci == qi do score += 8
		if ci == previous + 1 {
			run += 1
			score += 12 + min(run, 4) * 2
		} else {
			run = 0
			if ci > 0 && palette_word_boundary(candidate[ci - 1]) do score += 14
			if previous >= 0 do score -= min(ci - previous - 1, 12)
		}
		previous, qi = ci, qi + 1
	}
	if qi < len(query) do return 0, false
	return score - min(len(candidate) - len(query), 40), true
}

@(private)
palette_word_boundary :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '/' || c == '\\' || c == '_' || c == '-' || c == '.' || c == ':' || c == '('
}

// The cursor stays on a row that exists after the items or the search change.
@(private) popup_cursor :: proc(c: ^Popup_Ctx) {
	if !core.rows_ok(c, c.p.cursor) do c.p.cursor = core.rows_step(c, -1, 1)
}

// The item under row. Rows map through visible, or one to one when nothing filters.
@(private) item_row :: proc(c: ^Popup_Ctx, row: int) -> int {
	if c.ident do return row
	return c.visible[row]
}

// The item the finished tree shows under row, or -1 past its end.
@(private) built_item :: proc(c: ^Popup_Ctx, row: int) -> int {
	if c.ident do return row if row < len(c.items) else -1
	return c.built[row] if row < len(c.built) else -1
}

// A click lands on a row of the finished tree, however much was typed since it was built.
@(private) popup_pointer :: proc(owner: rawptr) {
	c := cast(^Popup_Ctx)owner
	if !c.ident do c.visible, c.count = c.built, len(c.built)
}

// A press remembers the option it landed on, so a release after a rebuild cannot pick another one.
@(private) popup_press :: proc(owner: rawptr, row: int, _: bf.Event) -> bool {
	c := cast(^Popup_Ctx)owner
	c.p.armed_item = item_row(c, row)
	return false
}

// Lowered once per search, for ASCII case-insensitive matching. A needle past buf uses contains_fold.
// A byte b matches buf[j] when (b | mask[j]) == buf[j]: mask is 0x20 on a letter, which admits both cases,
// and 0 elsewhere, which admits only the byte itself.
Fold_Needle :: struct {
	raw:    string,
	buf:    [128]u8,
	mask:   [128]u8,
	n:      int,
	// The first and last bytes of buf and mask, splatted for the lane scans. fold_set fills them.
	fm, fv, lm, lv:       #simd[16]u8,
	fm8, fv8, lm8, lv8:   #simd[8]u8,
}

fold_set :: proc(f: ^Fold_Needle, needle: string) {
	f.raw, f.n = needle, len(needle)
	if f.n > len(f.buf) do return
	for i in 0 ..< f.n {
		b := fold_byte(needle[i])
		f.buf[i], f.mask[i] = b, 0x20 if b >= 'a' && b <= 'z' else 0
	}
	if f.n == 0 do return
	fm, fv := f.mask[0], f.buf[0]
	lm, lv := f.mask[f.n - 1], f.buf[f.n - 1]
	f.fm, f.fv = (#simd[16]u8)(fm), (#simd[16]u8)(fv)
	f.lm, f.lv = (#simd[16]u8)(lm), (#simd[16]u8)(lv)
	f.fm8, f.fv8 = (#simd[8]u8)(fm), (#simd[8]u8)(fv)
	f.lm8, f.lv8 = (#simd[8]u8)(lm), (#simd[8]u8)(lv)
}

@(private) fold_byte :: proc(b: u8) -> u8 {return b + 32 if b >= 'A' && b <= 'Z' else b}

// Same answer as contains_fold, with the needle already lowered. The first and last bytes are tested
// first, sixteen or eight starts at a time when the string has them, then the middle bytes of each candidate.
fold_contains :: #force_inline proc(s: string, f: ^Fold_Needle) -> bool {
	if f.n > len(f.buf) do return contains_fold(s, f.raw)
	if f.n == 0 do return true
	if f.n > len(s) do return false
	starts := len(s) - f.n + 1
	if starts >= 16 do return fold_scan(s, f, f.fm, f.fv, f.lm, f.lv)
	if starts >= 8 do return fold_scan(s, f, f.fm8, f.fv8, f.lm8, f.lv8)
	last := f.n - 1
	// i < starts, so i and i + last both index inside s.
	#no_bounds_check for i in 0 ..< starts {
		if (s[i] | f.mask[0]) != f.buf[0] || (s[i + last] | f.mask[last]) != f.buf[last] do continue
		if fold_middle(s, i, f) do return true
	}
	return false
}

// Lanes of starts at a time: bit j says the first byte matches at start p + j and the last at p + j + n - 1.
// The final block slides back over the starts already tried, so it stays inside s. The hits are a bit
// mask, so each hit costs one count-trailing-zeros.
@(private) fold_scan :: #force_inline proc(s: string, f: ^Fold_Needle, fm, fv, lm, lv: $V) -> bool {
	w, last := len(fm), f.n - 1
	starts := len(s) - f.n + 1
	base := cast([^]u8)raw_data(s)
	#no_bounds_check for p := 0; p < starts; {
		// The block at q is w starts. Its loads end by q + last + w <= len(s), so they stay inside s.
		q := min(p, starts - w)
		a := intrinsics.unaligned_load(cast(^V)&base[q])
		b := intrinsics.unaligned_load(cast(^V)&base[q + last])
		hits := simd.extract_msbs(simd.lanes_eq(simd.bit_or(a, fm), fv) & simd.lanes_eq(simd.bit_or(b, lm), lv))
		mask: u32
		when size_of(V) == 16 {
			#assert(size_of(hits) == 2)
			mask = u32(transmute(u16)hits)
		} else {
			#assert(size_of(hits) == 1)
			mask = u32(transmute(u8)hits)
		}
		mask &= ~u32(0) << uint(p - q) // the starts before p were tried by the block before
		for mask != 0 {
			j := intrinsics.count_trailing_zeros(mask)
			mask &= mask - 1
			if fold_middle(s, q + int(j), f) do return true
		}
		p = q + w
	}
	return false
}

// The bytes between the first and last, which the lanes do not test. pos + n <= len(s) holds for every caller.
@(private) fold_middle :: #force_inline proc(s: string, pos: int, f: ^Fold_Needle) -> bool {
	#no_bounds_check for j in 1 ..< f.n - 1 {
		if (s[pos + j] | f.mask[j]) != f.buf[j] do return false
	}
	return true
}

// ASCII case-insensitive substring test.
@(private) contains_fold :: proc(s, needle: string) -> bool {
	outer: for i in 0 ..= len(s) - len(needle) {
		for j in 0 ..< len(needle) {
			if fold_byte(s[i + j]) != fold_byte(needle[j]) do continue outer
		}
		return true
	}
	return false
}

@(private) popup_enabled :: proc(owner: rawptr, row: int) -> bool {
	c := cast(^Popup_Ctx)owner
	item := c.items[item_row(c, row)]
	return !item.disabled && !item.separator
}

@(private) popup_close :: proc(c: ^Popup_Ctx) {
	c.open^, c.p.shown = false, false
	if !c.field do controls.edit_set(c.filter, "")
	// The popup held the focus. Hand it back, or drop it when the old holder is gone.
	if !bf.focus(c.ui, c.p.back) do bf.focus(c.ui, 0)
}

@(private) popup_pick :: proc(owner: rawptr, row: int) {
	c := cast(^Popup_Ctx)owner
	if !c.open^ do return // a second click in the same batch must not pick again
	item := item_row(c, row)
	if c.picked != nil do c.picked^ = item
	if c.field do controls.edit_set(c.filter, c.items[item].label)
	popup_close(c)
	if c.o.on != nil do c.o.on(c.o.user, c.menu)
}

// With a search line, Space is text. Without one it picks, like Enter.
@(private) popup_keys :: proc(owner: rawptr, ev: bf.Event) -> bool {
	c := cast(^Popup_Ctx)owner
	popup_filter(c)
	if ev.key != .Space do return false
	if !c.o.search && core.rows_ok(c, c.p.cursor) do popup_pick(c, c.p.cursor)
	return true
}

// Keys and text the list did not take bubble to the panel.
@(private) popup_event :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Popup_Ctx)user
	#partial switch ev.kind {
	case .Down:
		// A press on something that cannot hold the focus leaves it with the popup.
		if bf.focused(c.ui) == 0 do bf.focus(c.ui, c.p.back if c.field else bf.sub(c.menu, core.Part.Row))
	case .Text:
		if !c.o.search || ev.codepoint < ' ' do return false
		bytes, n := utf8.encode_rune(ev.codepoint)
		if edit.insert(c.filter, string(bytes[:n])) && c.o.fuzzy do c.p.cursor = -1
		popup_filter(c)
		return true
	case .Key_Down:
		if ev.key == .Escape {
			popup_close(c)
			return true
		}
		if ev.key == .Backspace && c.o.search {
			if c.o.fuzzy && len(edit.value(c.filter)) > 0 do c.p.cursor = -1
			edit.backspace(c.filter)
			popup_filter(c)
			return true
		}
	}
	return false
}

// Tab landed on a trap at either end of the popup: send it back to the list.
@(private) popup_trap :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	c := cast(^Popup_Ctx)user
	return focus_trap(c.ui, bf.sub(c.menu, core.Part.Row), ev)
}

@(private) popup_dismiss :: proc(user: rawptr, _: u64) {
	c := cast(^Popup_Ctx)user
	if !c.open^ do return // a click queued behind the one that closed it
	popup_close(c)
}

@(private) popup_row :: proc(cell: bf.Element, index: int, user: rawptr) {
	c := cast(^Popup_Ctx)user
	item := c.items[item_row(c, index)]
	col := c.th.colors
	if item.separator {
		bf.div(cell, {grow = 1, height = 1, bg = col.divider})
		return
	}
	ink := core.fade(col.text, 0.45 if item.disabled else 1)
	mark := bf.div(cell, {width = 14, height = 14})
	if item.checked do controls.icon(mark, .Check, core.fade(col.accent, ink.a), 14)
	bf.label(cell, item.label, {grow = 1, shrink = 1, clip = true, fg = ink})
	if item.detail != "" {
		tone := col.muted if item.tone == .Neutral else core.tone_color(c.th, item.tone)
		bf.label(cell, item.detail, {fg = core.fade(tone, ink.a), font_size = c.th.font.caption})
	}
	if item.description != "" do bf.label(cell, item.description, {shrink = 1, clip = true, fg = core.fade(col.muted, ink.a), font_size = c.th.font.caption})
	if item.category != "" do bf.label(cell, item.category, {shrink = 1, clip = true, fg = core.fade(col.muted, ink.a), font_size = c.th.font.caption})
}

// Where a w by h box goes for an anchor: under it, above it when there is no room, inside the viewport.
anchor_place :: proc(anchor, viewport: bf.Rect, w, h: f32) -> bf.Rect {
	bw, bh := min(w, viewport.w), min(h, viewport.h)
	y := anchor.y + anchor.h
	if y + bh > viewport.y + viewport.h do y = anchor.y - bh
	return {
		clamp(anchor.x, viewport.x, viewport.x + viewport.w - bw),
		clamp(y, viewport.y, viewport.y + viewport.h - bh), bw, bh,
	}
}

// The caller cleared the flag: the search clears and the focus goes back, as a pick or Escape would leave
// it. Build cannot call bf.focus, so the state is set directly; finish drops a focus it cannot find.
@(private) popup_lapse :: proc(ui: ^bf.UI, p: ^Popup, menu: u64, field: bool) {
	if p.shown && !field {
		controls.edit_set(&p.filter, "")
		if list := bf.sub(menu, core.Part.Row); bf.focused(ui) == list do ui.state.focused = p.back
	}
	p.shown = false
}

// Builds the open popup on its own layer. centered is the command palette's placement.
@(private) popup_build :: proc(c: ^Popup_Ctx, centered := false) -> bool {
	ui, th, p, col := c.ui, c.th, c.p, c.th.colors
	if !c.open^ {
		popup_lapse(ui, p, c.menu, c.field)
		return false
	}
	// A combobox closes when the focus goes anywhere but its field or this list.
	list := bf.sub(c.menu, core.Part.Row)
	if c.field && p.shown && bf.focused(ui) != p.back && bf.focused(ui) != list && bf.pressed(ui) != list {
		c.open^, p.shown = false, false
		return false
	}
	if !p.shown {
		p.shown, p.back, p.scroll = true, bf.focused(ui), {}
		p.cursor, p.last_cursor = -1, -1 // a fresh open reveals its cursor, whatever the last open left
		for row in 0 ..< c.count {
			// Each item sits under one row at most, so the first match is the only one.
			if c.picked != nil && item_row(c, row) == c.picked^ && core.rows_ok(c, row) {
				p.cursor = row
				break
			}
		}
		if p.cursor < 0 do p.cursor = core.rows_step(c, -1, 1)
		if !c.field do ui.state.focused = list // The list is built below; finish drops a focus it cannot find.
	} else if !c.field {
		overlay_focus(ui, list)
	}
	pad := th.space.sm
	shown := min(c.count, c.o.max_rows if c.o.max_rows > 0 else 8)
	head := c.row_h + 1 if c.o.search else 0
	vp := ui.viewport
	b: bf.Rect
	if centered {
		w := min(c.o.width if c.o.width > 0 else 520, max(vp.w - 2 * th.space.xl, 0))
		b = {(vp.w - w) / 2, vp.h * 0.15, w, min(f32(shown) * c.row_h + head + 2 * pad, vp.h * 0.8)}
	} else {
		w := max(c.o.width if c.o.width > 0 else p.anchor.w, 160)
		b = anchor_place(p.anchor, vp, w, f32(shown) * c.row_h + head + 2 * pad)
	}
	root := layer(ui, {
		id = bf.sub(c.menu, core.Part.Scrim), padding = {left = b.x, top = b.y},
		bg = col.scrim if centered else bf.Color{}, on_click = popup_dismiss, on_event = popup_event, user = c,
	})
	// A combobox leaves Tab alone: the focus stays in its field and Tab moves on.
	trap := bf.Style{id = bf.sub(c.menu, core.Part.Trap), focusable = true, on_event = popup_trap, user = c}
	if !c.field do bf.div(root, trap)
	panel := bf.div(root, {
		id = bf.sub(c.menu, core.Part.Panel), width = b.w, height = b.h, padding = bf.all(pad), align = .Stretch,
		bg = col.surface, fg = col.text, border = col.outline, border_width = 1, radius = th.radii.medium, clip = true,
		font_size = th.font.body, on_event = popup_event, user = c,
	})
	if c.o.search {
		line := bf.div(panel, {direction = .Row, align = .Center, height = c.row_h, padding = bf.xy(th.space.md, 0)})
		text := edit.value(c.filter)
		bf.label(line, text if text != "" else c.o.placeholder, {fg = col.text if text != "" else col.muted})
		bf.div(line, {width = 1.5, height = th.font.body + 2, bg = col.accent})
		bf.div(panel, {height = 1, bg = col.divider})
	}
	// A rebuild that puts another option under the armed row disarms the press.
	if p.armed >= 0 && built_item(c, p.armed) != p.armed_item do p.armed = -1
	core.rows(panel, th, list, &c.rc, max(b.h - head - 2 * pad, 1))
	trap.id = bf.sub(c.menu, core.Part.Trap, 1)
	if !c.field do bf.div(root, trap)
	return true
}

// A menu on its own layer above the page. Build it every frame; it shows after menu_open. Arrows,
// Home and End move, Enter and Space pick, Escape or a click outside closes. A pick stores the item
// index in picked and calls o.on. Returns whether it is open.
// The handlers read items, so keep the slice until the next frame is built.
popup_menu :: proc(ui: ^bf.UI, th: core.Theme, id: u64, items: []Option, picked: ^int, o := Menu{}) -> bool {
	return popup_list(ui, th, popup_state(ui, id), id, items, picked, o)
}

// popup_menu for a popup whose state p is already kept this frame. Closed, the context is not built:
// nothing is listed, so nothing needs the items or the search.
@(private) popup_list :: proc(
	ui: ^bf.UI, th: core.Theme, p: ^Popup, id: u64, items: []Option, picked: ^int, o: Menu,
) -> bool {
	p.flag = o.open
	open := o.open if o.open != nil else &p.open
	if !open^ {
		popup_lapse(ui, p, id, false)
		return false
	}
	return popup_build(popup(ui, th, id, items, picked, o))
}

// An area that opens a menu at the pointer on a secondary click. Returns the area to build into.
// Children that capture auxiliary buttons handle their own secondary clicks.
context_menu :: proc(
	parent: bf.Element, th: core.Theme, id: u64, items: []Option, picked: ^int, o := Menu{},
) -> bf.Element {
	ui := parent.ui
	a := trigger(ui, id)
	s := core.style_merge({}, o.style) // clamps SQUARE and NONE, which a raw style would pass on as negative
	s.id, s.aux_buttons = id, true
	core.hook(ui, &s, a, on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
		if ev.kind != .Up || ev.button != .Secondary do return false
		anchor := cast(^Anchor)user
		menu_open(anchor.ui, anchor.menu, {ev.x, ev.y, 0, 0})
		return true
	})
	area := bf.div(parent, s)
	m := o
	if m.width == 0 do m.width = 200
	popup_list(ui, th, a.p, a.menu, items, picked, m) // trigger kept the state this frame
	return area
}

// A button showing the picked option that opens the list under itself.
dropdown :: proc(parent: bf.Element, th: core.Theme, id: u64, items: []Option, selected: ^int, o := Menu{}) -> bf.Element {
	ui, col := parent.ui, th.colors
	a := trigger(ui, id)
	s: bf.Style
	controls.init_button_style(&s, th, .Outlined)
	s.justify, s.bg, s.min_width = .Start, col.inset, 120
	core.style_apply(&s, o.style)
	s.id, s.focusable = id, true
	core.hook(ui, &s, a, on_event = anchor_keys, on_click = anchor_open, paint = anchor_paint)
	off := s.disabled
	if off do core.inert_disabled(&s)
	a.el = bf.div(parent, s)
	chosen := selected != nil && selected^ >= 0 && selected^ < len(items)
	bf.label(a.el, items[selected^].label if chosen else o.placeholder, {
		grow = 1, shrink = 1, clip = true, fg = s.fg if chosen else core.fade(col.muted, 0.5 if off else 1),
	})
	controls.icon(a.el, .Down, core.fade(col.muted, 0.5 if off else 1))
	popup_list(ui, th, a.p, a.menu, items, selected, o)
	return a.el
}

select_menu :: dropdown

// A text field with a list of matching options under it. Typing filters, Down opens, Enter takes the
// highlighted option into the text, Escape closes.
combobox :: proc(
	parent: bf.Element, th: core.Theme, id: u64, editor: ^edit.Edit, items: []Option,
	o := Menu{}, picked: ^int = nil,
) -> bf.Element {
	c := popup(parent.ui, th, bf.sub(id, core.Part.Menu), items, picked, o, filter = editor)
	style := o.style
	core.hook(parent.ui, &style, c, on_event = combo_event, paint = combo_paint)
	c.trigger = controls.text_field(parent, th, id, editor, {placeholder = o.placeholder, style = style}).box
	popup_build(c)
	return c.trigger
}

@(private) combo_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	c := cast(^Popup_Ctx)user
	live := c.open^ && c.p.shown
	show :: proc(c: ^Popup_Ctx) {
		c.open^, c.p.anchor = true, bf.bounds(c.trigger)
	}
	#partial switch ev.kind {
	case .Text:
		show(c) // The field edits its text after this returns.
	case .Key_Down:
		#partial switch ev.key {
		case .Up, .Down:
			if live do return core.rows_event(&c.rc, c.rc.id, ev)
			show(c)
			return true
		case .Enter:
			return live && core.rows_event(&c.rc, c.rc.id, ev)
		case .Escape:
			if !c.open^ do return false
			c.open^ = false
			bf.focus(c.ui, id)
			return true
		}
	}
	return false
}

// A searchable list of commands over a scrim. Set open to show it; a pick or Escape clears it.
command_palette :: proc(
	ui: ^bf.UI, th: core.Theme, id: u64, open: ^bool, commands: []Option, picked: ^int, o := Menu{},
) -> bool {
	m := o
	m.search, m.open = true, open
	m.fuzzy = true
	if m.placeholder == "" do m.placeholder = "Type a command"
	if m.max_rows == 0 do m.max_rows = 10
	return popup_build(popup(ui, th, id, commands, picked, m), centered = true)
}

// The main action plus a chevron that opens a menu of items. A pick stores the index in picked and
// calls o.on. o.style styles the main button and carries its on_click.
split_button :: proc(
	parent: bf.Element, th: core.Theme, id: u64, text: string, items: []Option, picked: ^int,
	o := Menu{}, variant := core.Variant.Filled,
) -> bf.Element {
	ui := parent.ui
	anchor := trigger(ui, id)
	// The row's paint records its bounds, so a menu opened by its flag lands under the whole control.
	row := bf.div(parent, {direction = .Row, gap = 1, paint = anchor_paint, user = anchor})
	anchor.el = row
	base := controls.button_style(th, variant)
	main := core.style_merge(base, o.style)
	controls.button_from(row, id, text, main)
	side := base
	side.width, side.min_width, side.padding, side.disabled = side.height, side.height, {}, main.disabled
	side.on_click, side.user = anchor_open, anchor
	controls.button_from(row, bf.sub(id, core.Part.Toggle), "", side, .Down)
	popup_list(ui, th, anchor.p, anchor.menu, items, picked, o) // trigger kept the state this frame
	return row
}
