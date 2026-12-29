#+build !js
package ui

import bf "bifrost:."
import bft "bifrost:text"
import "core:math"
import "core:testing"
import "core"
import "overlays"
import ui_text "text"

@(private = "file")
Hex_Rig :: struct {
	gui:   bf.UI,
	data:  [4096]u8,
	count: int,
	sel:   [2]int,
	o:     Hex,
	cw:    f32,
}

// Rows are 24 high and five show. The view sits at the top left of the page.
@(private = "file")
hex_build :: proc(r: ^Hex_Rig) {
	th := dark_theme()
	o := r.o
	o.selection, o.height = &r.sel, 120
	hex_view(test_page(&r.gui, 800, 300), th, 1, r.data[:r.count], o)
	bf.finish(&r.gui)
	r.cw, _ = bft.measure(&r.gui.font, "0", th.font.body, mono = true)
}

// The middle of a byte's hex pair, or of its character in the text column.
@(private = "file")
byte_at :: proc(r: ^Hex_Rig, index: int, text := false) -> (x, y: f32) {
	cols := r.o.columns if r.o.columns > 0 else 16
	col := f32(index % cols)
	chars := ui_text.HEX_ADDRESS + col * 3 + 1
	if text do chars = ui_text.HEX_ADDRESS + f32(cols) * 3 + 1 + col + 0.5
	return ui_text.HEX_PAD + chars * r.cw, (f32(index / cols) + 0.5) * 24
}

@(test)
hex_view_shows_rows_and_selects_bytes :: proc(t: ^testing.T) {
	r := Hex_Rig{gui = test_ui(t), count = 4096, sel = {0, -1}}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	for &b, i in r.data do b = u8(i)
	hex_build(&r)
	testing.expect_value(t, shown(gui, "00000000"), 1)
	testing.expect_value(t, shown(gui, "00000010"), 1)
	testing.expect_value(t, shown(gui, "00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F "), 1)
	testing.expect_value(t, shown(gui, " !\"#$%&'()*+,-./"), 1)
	testing.expect_value(t, shown(gui, "................"), 2)
	testing.expect(t, shown(gui, "00000800") == 0 && len(gui.items) < 80, "256 rows are never built")
	testing.expect_value(t, count_color(gui.quads, dark_theme().colors.selected), 0)

	// A click picks a byte from either column, Shift extends from where the selection began, and
	// a drag sweeps. A pointer that only passes over selects nothing.
	Step :: struct {
		kind:  enum {Click, Shift_Click, Text_Click, Press, Drag, Release, Hover},
		index: int,
		want:  [2]int,
	}
	for s, i in ([]Step {
		{.Click, 18, {18, 18}}, {.Hover, 40, {18, 18}}, {.Shift_Click, 40, {18, 40}}, {.Shift_Click, 3, {3, 18}},
		{.Text_Click, 35, {35, 35}}, {.Press, 18, {18, 18}}, {.Drag, 37, {18, 37}}, {.Drag, 5, {5, 18}},
		{.Release, 5, {5, 18}}, {.Hover, 70, {5, 18}},
	}) {
		x, y := byte_at(&r, s.index, s.kind == .Text_Click)
		switch s.kind {
		case .Click, .Text_Click: click_at(gui, x, y)
		case .Shift_Click:        click_at(gui, x, y, shift = true)
		case .Press:
			point(gui, .Move, x, y)
			point(gui, .Down, x, y)
		case .Drag, .Hover: point(gui, .Move, x, y)
		case .Release:      point(gui, .Up, x, y)
		}
		testing.expectf(t, r.sel == s.want, "step %d %v at %d: %v", i, s.kind, s.index, r.sel)
		hex_build(&r)
	}
	// Bytes 5..18 touch two rows, and each row marks its hex pairs and its text.
	testing.expect_value(t, count_color(gui.quads, dark_theme().colors.selected), 4)

	// Arrows move one byte or one row, Shift grows the selection, and the view follows.
	Move :: struct {
		key:   enum {Left, Right, Up, Down},
		shift: bool,
		want:  [2]int,
	}
	click_at(gui, byte_at(&r, 18))
	for m, i in ([]Move {
		{.Right, false, {19, 19}}, {.Right, true, {19, 20}}, {.Down, true, {19, 36}}, {.Left, true, {19, 35}},
		{.Down, false, {51, 51}}, {.Up, false, {35, 35}}, {.Up, false, {19, 19}}, {.Up, false, {3, 3}},
		{.Up, false, {0, 0}}, {.Left, false, {0, 0}}, {.Up, true, {0, 0}},
	}) {
		switch m.key {
		case .Left:  key(gui, .Left, m.shift)
		case .Right: key(gui, .Right, m.shift)
		case .Up:    key(gui, .Up, m.shift)
		case .Down:  key(gui, .Down, m.shift)
		}
		testing.expectf(t, r.sel == m.want, "move %d %v: %v", i, m.key, r.sel)
		hex_build(&r)
	}
	for _ in 0 ..< 6 do key(gui, .Down)
	hex_build(&r)
	testing.expect_value(t, r.sel, [2]int{96, 96})
	testing.expect_value(t, bf.kept(gui, 1, ui_text.Hex_State).scroll.y, 48)
	testing.expect_value(t, shown(gui, "00000060"), 1)

	// The last byte is as far as it goes. Other columns and a base address change the rows.
	r.count, r.o = 20, {columns = 8, base = 0x1000}
	bf.kept(gui, 1, ui_text.Hex_State).scroll.y = 0
	hex_build(&r)
	testing.expect(t, shown(gui, "00001000") == 1 && shown(gui, "00001010") == 1 && shown(gui, "10 11 12 13 ") == 1 && shown(gui, "....") == 1)
	click_at(gui, byte_at(&r, 10))
	testing.expect_value(t, r.sel, [2]int{10, 10})
	for _ in 0 ..< 4 do key(gui, .Down)
	key(gui, .Right)
	testing.expect_value(t, r.sel, [2]int{19, 19})
	x, _ := byte_at(&r, 7)
	click_at(gui, x, 2.5 * 24)
	testing.expect_value(t, r.sel, [2]int{19, 19})

	// No data: nothing to pick, nothing to move.
	r.count, r.sel = 0, {0, -1}
	hex_build(&r)
	click_at(gui, 200, 12)
	key(gui, .Right)
	testing.expect_value(t, r.sel, [2]int{0, -1})

	// Without a caller selection the view keeps one.
	r.count = 64
	hex_view(test_page(gui, 800, 300), dark_theme(), 2, r.data[:64], {height = 120})
	bf.finish(gui)
	click_at(gui, byte_at(&r, 5))
	testing.expect_value(t, bf.kept(gui, 2, ui_text.Hex_State).sel, [2]int{5, 5})
	testing.expect_value(t, r.sel, [2]int{0, -1})
}

// Every match the window, the tail or the scan fallback gives must be the entry a plain scan finds.
@(test)
log_index_finds_each_match_at_every_scroll :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	_ = test_page(&gui)
	entries := make([]Log_Entry, 300)
	defer delete(entries)
	for &e, i in entries do e = {.Info, "keep" if i % 3 != 0 else "drop"}
	keep: [dynamic]int
	defer delete(keep)
	for e, i in entries do if e.text == "keep" do append(&keep, i)
	for top in ([]f32{0, 24 * 50, 24 * 150, 24 * 1000}) {
		for height in ([]f32{0, 96, 1000}) {
			v := core.View{h = height}
			v.scroll.y = top
			x := ui_text.Log_Ctx{entries = entries, th = dark_theme()}
			overlays.fold_set(&x.filter, "keep")
			x.n = ui_text.log_scan(&x, &gui, &v, height, 24)
			testing.expect_value(t, x.n, len(keep))
			for k in 0 ..< x.n {
				testing.expectf(t, ui_text.log_index(&x, k) == keep[k], "top %v height %v: row %d is entry %d", top, height, k, keep[k])
			}
		}
	}
}

@(private = "file")
Log_Rig :: struct {
	gui:     bf.UI,
	entries: [dynamic]Log_Entry,
	o:       Log,
}

@(private = "file")
log_build :: proc(r: ^Log_Rig) {
	o := r.o
	o.height = 96
	log_view(test_page(&r.gui), dark_theme(), 1, r.entries[:], o)
	bf.finish(&r.gui)
}

@(test)
log_view_filters_and_follows :: proc(t: ^testing.T) {
	r := Log_Rig{gui = test_ui(t)}
	defer bf.destroy(&r.gui)
	defer delete(r.entries)
	gui := &r.gui
	append(&r.entries, Log_Entry{.Info, "Loaded 3 files"}, Log_Entry{.Debug, "cache hit"}, Log_Entry{.Warning, "Disk almost full"}, Log_Entry{.Error, "Write failed: disk full"})
	for c in ([]struct {show: bit_set[Severity], filter: string, want: [4]int} {
		{{}, "", {1, 1, 1, 1}},
		{{.Warning, .Error}, "", {0, 0, 1, 1}},
		{{.Debug}, "", {0, 1, 0, 0}},
		{{}, "DISK", {0, 0, 1, 1}},
		{{.Error}, "disk", {0, 0, 0, 1}},
		{{.Info}, "disk", {0, 0, 0, 0}},
		{{}, "nothing like it", {0, 0, 0, 0}},
	}) {
		r.o = {show = c.show, filter = c.filter}
		log_build(&r)
		got: [4]int
		for e, i in r.entries do got[i] = shown(gui, e.text)
		testing.expectf(t, got == c.want, "show %v filter %q: %v", c.show, c.filter, got)
		tags := shown(gui, "INFO") + shown(gui, "DEBUG") + shown(gui, "WARN") + shown(gui, "ERROR")
		testing.expect_value(t, tags, c.want[0] + c.want[1] + c.want[2] + c.want[3])
	}

	// A new view that follows opens on the newest line and stays there as lines arrive.
	for len(r.entries) < 100 do append(&r.entries, Log_Entry{.Info, "tick"})
	r.o = {follow = true}
	scroll :: proc(gui: ^bf.UI, id: u64) -> f32 {
		return bf.kept(gui, id, core.View).scroll.y
	}
	bf.keep_drop(gui, 1)
	log_build(&r)
	testing.expect_value(t, scroll(gui, 1), 100 * 24 - 96)
	for len(r.entries) < 120 do append(&r.entries, Log_Entry{.Info, "tock"})
	log_build(&r)
	testing.expect_value(t, scroll(gui, 1), 120 * 24 - 96)
	testing.expect(t, shown(gui, "tock") >= 4 && shown(gui, "Loaded 3 files") == 0)

	// Scrolled up to read, it stays put; back at the bottom it follows again.
	bf.dispatch(gui, {kind = .Scroll, x = 100, y = 40, dy = 2})
	for len(r.entries) < 140 do append(&r.entries, Log_Entry{.Info, "tock"})
	log_build(&r)
	testing.expect_value(t, scroll(gui, 1), 120 * 24 - 96 - 72)
	bf.dispatch(gui, {kind = .Scroll, x = 100, y = 40, dy = -50})
	append(&r.entries, Log_Entry{.Error, "last"})
	log_build(&r)
	log_build(&r)
	testing.expect_value(t, scroll(gui, 1), 141 * 24 - 96)
	testing.expect_value(t, shown(gui, "last"), 1)

	// Without follow a view starts at the top.
	log_view(test_page(gui), dark_theme(), 2, r.entries[:], {height = 96})
	bf.finish(gui)
	testing.expect(t, scroll(gui, 2) == 0 && shown(gui, "Loaded 3 files") == 1 && len(gui.items) < 60)
}

@(test)
code_view_numbers_and_marks_lines :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	lines: [300]string
	build :: proc(gui: ^bf.UI, lines: []string, o: Code) {
		page := test_page(gui)
		for &line, i in lines do line = core.fstr(gui, "line %d", i) if i > 0 else "\tfirst"
		view := o
		view.height = 110
		code_view(page, dark_theme(), 1, lines, view)
		bf.finish(gui)
	}
	build(&gui, lines[:], {})
	testing.expect(t, shown(&gui, "1") == 1 && shown(&gui, "2") == 1 && shown(&gui, "    first") == 1 && shown(&gui, "line 1") == 1)
	testing.expect(t, shown(&gui, "200") == 0 && len(gui.items) < 60, "300 lines are never built")
	testing.expect_value(t, count_color(gui.quads, th.colors.selected), 0)

	// The marked line is named by the number it shows, and draws only when in view.
	for c in ([]struct {o: Code, number: string, marks: int} {
		{{marked = 3}, "3", 1},
		{{marked = 250}, "250", 0},
		{{first = 100, marked = 102}, "102", 1},
		{{first = 100, marked = 3}, "100", 0},
	}) {
		build(&gui, lines[:], c.o)
		testing.expectf(t, count_color(gui.quads, th.colors.selected) == c.marks, "%v: marks", c.o)
		testing.expectf(t, (shown(&gui, c.number) == 1) == (c.marks == 1 || c.number == "100"), "%v: number %v", c.o, c.number)
	}

	// The wheel scrolls it, and no lines is no trouble.
	bf.dispatch(&gui, {kind = .Scroll, x = 100, y = 40, dy = -10})
	build(&gui, lines[:], {})
	testing.expect_value(t, bf.kept(&gui, 1, core.View).scroll.y, 360)
	testing.expect(t, shown(&gui, "1") == 0 && shown(&gui, "18") == 1 && shown(&gui, "line 17") == 1)
	build(&gui, nil, {})
	testing.expect(t, has(&gui, 1) && shown(&gui, "1") == 0)
}

@(test)
hex_view_bounds_an_absurd_column_count :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	data := [1]u8{0xAB}
	for _ in 0 ..< 2 {
		hex_view(test_page(&gui, 800, 300), dark_theme(), 1, data[:], {columns = max(int) / 2, height = 100})
		bf.finish(&gui)
	}
	testing.expect_value(t, shown(&gui, "AB "), 1)
}

// A NaN phase and a zero box paint nothing and crash nothing.
@(test)
spinner_survives_a_nan_phase_and_an_empty_box :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	spinner(test_page(&gui), dark_theme(), math.nan_f32(), 0)
	bf.finish(&gui)
	testing.expect(t, len(gui.items) > 0)
}

// A kind outside the enum draws nothing, rather than reading past its stroke table.
@(test)
icon_draws_nothing_for_an_unknown_kind :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	icon(test_page(&gui), Icon(42), bf.Color{1, 1, 1, 1}, 16)
	bf.finish(&gui)
	testing.expect(t, len(gui.items) > 0)
}

// A severity outside the enum shows and filters as Debug.
@(test)
log_view_reads_an_unknown_severity_as_debug :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	entries := []Log_Entry{{severity = Severity(9), text = "odd"}, {severity = .Error, text = "bad"}}
	log_view(test_page(&gui), dark_theme(), 1, entries, Log{show = {.Debug}, height = 100})
	bf.finish(&gui)
	testing.expect_value(t, shown(&gui, "DEBUG"), 1)
	testing.expect_value(t, shown(&gui, "ERROR"), 0)
}

// A buffer that shrinks pulls the retained selection's pivot and end onto its last byte.
@(test)
hex_view_pulls_a_retained_selection_onto_a_shorter_buffer :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	long, short := make([]u8, 64), make([]u8, 8)
	defer delete(long)
	defer delete(short)
	hex_view(test_page(&gui), dark_theme(), 1, long)
	bf.finish(&gui)
	st := bf.kept(&gui, 1, ui_text.Hex_State)
	st.pivot, st.at = 60, 63
	hex_view(test_page(&gui), dark_theme(), 1, short)
	bf.finish(&gui)
	testing.expect_value(t, st.pivot, 7)
	testing.expect_value(t, st.at, 7)
}

@(test)
hex_view_hits_the_displayed_byte_until_rebuild :: proc(t: ^testing.T) {
	r := Hex_Rig{gui = test_ui(t), count = 4096, sel = {0, -1}}
	defer bf.destroy(&r.gui)
	r.o.style.font_size = 20
	hex_build(&r)
	r.cw, _ = bft.measure(&r.gui.font, "0", 20, mono = true)
	x, y := byte_at(&r, 5)
	bf.dispatch(&r.gui, {kind = .Scroll, x = x, y = y, dy = -2})
	click_at(&r.gui, x, y)
	testing.expect_value(t, r.sel, [2]int{5, 5})
}
