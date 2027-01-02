#+test
#+build !js
package ui
import bf "shared:bifrost"
import "core:testing"
import "core"

@(private = "file") Log_Rig :: struct {
	gui: bf.UI,
	entries: [dynamic]Log_Entry,
	o: Log,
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
	append(&r.entries, Log_Entry{.Info, "Loaded 3 files"}, Log_Entry{.Debug, "cache hit"})
	append(&r.entries, Log_Entry{.Warning, "Disk almost full"}, Log_Entry{.Error, "Write failed: disk full"})
	for c in ([]struct {
		show: bit_set[Severity],
		filter: string,
		want: [4]int,
	} {
		{{}, "", {1, 1, 1, 1}}, {{.Warning, .Error}, "", {0, 0, 1, 1}}, {{}, "DISK", {0, 0, 1, 1}},
	}) {
		r.o = {show = c.show, filter = c.filter}
		log_build(&r)
		got: [4]int
		for e, i in r.entries do got[i] = shown(gui, e.text)
		testing.expect(t, got == c.want)
	}
	scroll :: proc(gui: ^bf.UI, id: u64) -> f32 { return bf.kept(gui, id, core.View).scroll.y }
	for len(r.entries) < 100 do append(&r.entries, Log_Entry{.Info, "tick"})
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
	testing.expect(t, shown(&gui, "1") == 1 && shown(&gui, "2") == 1)
	testing.expect(t, shown(&gui, "    first") == 1 && shown(&gui, "line 1") == 1)
	testing.expect(t, shown(&gui, "200") == 0 && len(gui.items) < 60, "300 lines are never built")
	testing.expect_value(t, count_color(gui.quads, th.colors.selected), 0)
	for c in ([]struct {
		o: Code,
		number: string,
		marks: int,
	} {
		{{marked = 3}, "3", 1}, {{marked = 250}, "250", 0},
	}) {
		build(&gui, lines[:], c.o)
		testing.expectf(t, count_color(gui.quads, th.colors.selected) == c.marks, "%v: marks", c.o)
		testing.expectf(t, (shown(&gui, c.number) == 1) == (c.marks == 1 || c.number == "100"), "%v", c.o)
	}
	code_view(test_page(&gui), dark_theme(), 31, []string{"a\tb\t"}, {height = 64})
	bf.finish(&gui)
	testing.expect_value(t, shown(&gui, "a   b   "), 1)
}

// Hex navigation, selection, cursor and cache live in text/hex_test; log scan
// matches are covered there too, so this file keeps only view-level checks.
