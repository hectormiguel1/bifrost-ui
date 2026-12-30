#+build !js
package data

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

// Keys travel with their rows. After a reorder the selection stays on its key, and a click picks the row under the pointer.
@(test)
keyed_table_selection_follows_key_across_reorder :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	ids := [3]u64{7, 4, 9}
	selection: u64
	cursor := -1
	frame :: proc(gui: ^bf.UI, ids: ^[3]u64, selection: ^u64, cursor: ^int) {
		key_of :: proc(user: rawptr, row: int) -> u64 {return (cast(^[3]u64)user)[row]}
		cell :: proc(_: rawptr, _, _: int) -> string {return "row"}
		keyed_table(test_page(gui), core.dark_theme(), 33, {
			columns = []Column{{title = "Name"}}, rows = 3, height = 140, cursor = cursor, cell = cell, user = ids,
		}, selection, key_of)
		bf.finish(gui)
	}
	click_row :: proc(gui: ^bf.UI, row: int) {
		list := testutil.rect_of(gui, 33)
		testutil.click_at(gui, list.x + 100, list.y + (f32(row) + 0.5) * core.row_height(core.dark_theme()))
	}

	frame(&gui, &ids, &selection, &cursor)
	click_row(&gui, 1)
	testing.expect_value(t, selection, u64(4))
	testing.expect_value(t, cursor, 1)

	ids = [3]u64{4, 9, 7} // Key 4 moves from row 1 to row 0.
	frame(&gui, &ids, &selection, &cursor)
	testing.expect_value(t, selection, u64(4))
	testing.expect_value(t, cursor, 0)

	click_row(&gui, 1) // Now row 1 holds key 9.
	testing.expect_value(t, selection, u64(9))
	testing.expect_value(t, cursor, 1)

	frame(&gui, &ids, &selection, &cursor)
	click_row(&gui, 0)
	testing.expect_value(t, selection, u64(4))
	testing.expect_value(t, cursor, 0)
}
