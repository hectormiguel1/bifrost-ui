#+build !js
package ui

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"

@(private = "file")
Records :: struct {
	ids: [3]u64,
	names: [3]string,
	versions: [3]u64,
	calls: [3]int,
}

@(private = "file")
record_version :: proc(user: rawptr, row: int) -> u64 {
	return (cast(^Records)user).versions[row]
}

@(test)
table_reuses_only_unchanged_records :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	filter: edit.Edit
	defer edit.destroy(&filter)
	r := Records{ids = {7, 4, 9}, names = {"Bob", "Sue", "Hal"}, versions = {1, 1, 1}}
	cursor, selected := -1, u64(4)
	frame :: proc(gui: ^bf.UI, r: ^Records, cursor: ^int, selected: ^u64, filter: ^edit.Edit, n := 3) {
		key_of :: proc(user: rawptr, row: int) -> u64 {return (cast(^Records)user).ids[row]}
		cell :: proc(user: rawptr, row, _: int) -> string {
			r := cast(^Records)user
			r.calls[row] += 1
			return r.names[row]
		}
		keyed_table(test_page(gui), dark_theme(), 33, {
			columns = []Column{{title = "Name"}}, height = 140, cursor = cursor, cell = cell,
			rows = n, user = r, revision = record_version, quick = true,
		}, selected, key_of, filter)
		bf.finish(gui)
	}
	frame(&gui, &r, &cursor, &selected, &filter)
	testing.expect(t, has(&gui, bf.sub(33, "filter")) && cursor == 1)
	frame(&gui, &r, &cursor, &selected, &filter)
	testing.expect_value(t, r.calls, [3]int{1, 1, 1})
	r.ids[0], r.ids[1] = r.ids[1], r.ids[0]
	r.names[0], r.names[1] = r.names[1], r.names[0]
	frame(&gui, &r, &cursor, &selected, &filter)
	testing.expect_value(t, cursor, 0)
	testing.expect_value(t, r.calls, [3]int{2, 2, 1})
	testing.expect(t, bf.focus(&gui, 33))
	key(&gui, .Down)
	testing.expect_value(t, selected, u64(7))
	frame(&gui, &r, &cursor, &selected, &filter, 1)
	testing.expect(t, cursor == -1 && selected == 7)
	frame(&gui, &r, &cursor, &selected, &filter)
	testing.expect(t, cursor == 1 && shown(&gui, "Bob") == 1)
	r.names[1], r.versions[1] = "Robert", 2
	frame(&gui, &r, &cursor, &selected, &filter)
	testing.expect(t, shown(&gui, "Bob") == 0 && shown(&gui, "Robert") == 1)
	list := rect_of(&gui, 33)
	point(&gui, .Move, list.x + 10, list.y + 12)
	testing.expect_value(t, selected, u64(4))
	frame(&gui, &r, &cursor, &selected, &filter)
	testing.expect_value(t, cursor, 0)
}

@(test)
list_live_and_cached_rows :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	r := Records{names = {"one", "two", "three"}, versions = {1, 0, 1}}
	render :: proc(row: bf.Element, index: int, user: rawptr) {
		r := cast(^Records)user
		r.calls[index] += 1
		bf.label(row, r.names[index])
	}
	for i in 0 ..< 3 {
		if i == 2 do r.versions[2] += 1
		list_view(test_page(&gui), dark_theme(), 62, 3, render, {height = 120, user = &r, revision = record_version})
		bf.finish(&gui)
	}
	testing.expect_value(t, r.calls, [3]int{1, 3, 2})
}

@(test)
tree_and_log_reuse_visible_text :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	nodes := [?]Tree_Node{{label = "Root", badge = "3", tone = .Warning}, {label = "Child", depth = 1}}
	open := [?]bool{true, false}
	entries := [?]Log_Entry{{.Info, "Loaded"}, {.Warning, "Missing"}}
	for i in 0 ..< 5 {
		switch i {
		case 2:
			nodes[0].badge = "2"
			entries[0] = {.Error, "Retry"}
		case 3:
			open[0] = false
			th.colors.danger = bf.rgb(0xf00001)
		}
		page := test_page(&gui)
		tree_view(page, th, 11, nodes[:], {expanded = open[:], height = 100})
		log_view(page, th, 12, entries[:], {height = 100})
		bf.finish(&gui)
		if i == 1 || i == 4 do testing.expect(t, gui.layout_cache.replaying)
		if i >= 2 {
			testing.expect(t, shown(&gui, "2") == 1 && shown(&gui, "3") == 0)
			testing.expect(t, shown(&gui, "Retry") == 1 && shown(&gui, "Loaded") == 0)
			testing.expect(t, count_color(gui.quads, th.colors.danger) > 0)
		}
		testing.expect_value(t, shown(&gui, "Child"), 1 if open[0] else 0)
		testing.expect_value(t, len(gui.components), 4 if open[0] else 3)
	}
	test_page(&gui)
	bf.finish(&gui)
	testing.expect_value(t, len(gui.components), 0)
}
