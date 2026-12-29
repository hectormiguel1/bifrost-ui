#+build !js
package ui_text

import bf "bifrost:."
import "core:testing"
import "../core"

@(private = "file") Log_Hook_Test :: struct {
	gui: bf.UI,
	entries: [2]Log_Entry,
	matched: int,
	custom: bool,
}

@(private = "file") log_test_prefix :: proc(entry_index: int, user: rawptr) -> string {
	return "time " if entry_index == 1 else ""
}

@(private = "file") log_test_row :: proc(row: bf.Element, index: int, user: rawptr) {
	t := cast(^Log_Hook_Test)user
	t.custom = index == 1
	bf.label(row, "custom row")
}

@(test)
log_hooks_prefix_renderer_count_and_follow_transition :: proc(t: ^testing.T) {
	r := Log_Hook_Test{gui = test_ui(t), entries = {{.Info, "first"}, {.Error, "second"}}}
	defer bf.destroy(&r.gui)
	page := test_page(&r.gui, 320, 96)
	log_view(page, core.dark_theme(), 91, r.entries[:], {height = 48, filter = "second", prefix = log_test_prefix, user = &r, matched = &r.matched})
	bf.finish(&r.gui)
	testing.expect_value(t, r.matched, 1)
	testing.expect(t, shown(&r.gui, "time ") == 1 && shown(&r.gui, "second") == 1)

	log_view(test_page(&r.gui, 320, 96), core.dark_theme(), 92, r.entries[:], {height = 48, filter = "second", render = log_test_row, user = &r})
	bf.finish(&r.gui)
	testing.expect(t, r.custom && shown(&r.gui, "custom row") > 0)

	log_view(test_page(&r.gui, 320, 96), core.dark_theme(), 93, r.entries[:], {height = 24, follow = false})
	bf.finish(&r.gui)
	v := bf.kept(&r.gui, 93, core.View)
	v.scroll.y = 0
	log_view(test_page(&r.gui, 320, 96), core.dark_theme(), 93, r.entries[:], {height = 24, follow = true})
	bf.finish(&r.gui)
	testing.expect(t, v.scroll.limit > 0 && v.scroll.y == v.scroll.limit, "turning follow back on jumps to the bottom")
}
