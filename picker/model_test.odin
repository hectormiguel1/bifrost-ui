#+build !js
package picker

import "core:testing"
import "core:strings"
import "bifrost:edit"
import "core:os"

land_listing :: proc(m: ^Mock, p: ^Picker) { m.ready_token = p.token; poll(p) }

set_search :: proc(p: ^Picker, text: string) {
	edit.select_all(&p.search)
	_ = edit.insert(&p.search, text)
}

// Names through source_index, checking visible_rows agrees when it maps.
row_names :: proc(t: ^testing.T, p: ^Picker) -> []string {
	visible, count := visible_rows(p)
	names := make([]string, count, context.temp_allocator)
	for v in 0..<count {
		src := source_index(p, v)
		if visible != nil do testing.expect_value(t, visible[v], src)
		names[v] = p.entries[src].name if src >= 0 else ""
	}
	return names
}

@(test)
history_back_forward_branch_and_reopen :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 101, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/", .Directory)
	testing.expect(t, !can_back(&p) && !can_forward(&p), "fresh picker has no history")
	navigate(&p, "/history-a")
	land_listing(&m, &p)
	navigate(&p, "/history-b")
	land_listing(&m, &p)
	testing.expect(t, can_back(&p), "navigations enable back")
	testing.expect(t, !can_forward(&p), "newest entry has no forward")
	back(&p)
	land_listing(&m, &p)
	testing.expect_value(t, m.dir, "/history-a")
	testing.expect(t, can_forward(&p), "back enables forward")
	forward(&p)
	land_listing(&m, &p)
	testing.expect_value(t, m.dir, "/history-b")
	testing.expect(t, !can_forward(&p), "forward returns to newest")
	back(&p)
	land_listing(&m, &p)
	navigate(&p, "/history-c")
	land_listing(&m, &p)
	testing.expect(t, !can_forward(&p), "branch drops forward entries")
	testing.expect_value(t, m.dir, "/history-c")
	back(&p)
	land_listing(&m, &p)
	testing.expect_value(t, m.dir, "/history-a")
	open(&p, "/", .Directory)
	testing.expect(t, !can_back(&p) && !can_forward(&p), "reopen resets history")
	dir := m.dir
	back(&p)
	forward(&p)
	testing.expect_value(t, m.dir, dir)
}

@(test)
search_matches_case_insensitively_and_combines_with_suffix :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 102, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/", .Open_File)
	land_listing(&m, &p)
	p.entries = make([]Entry, 3, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "alpha.dat", "/root/alpha.dat", false)
	p.entries[1] = owned_entry(p.allocator, "beta.txt", "/root/beta.txt", false)
	p.entries[2] = owned_entry(p.allocator, "gamma.DAT", "/root/gamma.DAT", false)
	set_search(&p, "dat")
	names := row_names(t, &p)
	testing.expect_value(t, len(names), 2)
	testing.expect_value(t, names[0], "alpha.dat")
	testing.expect_value(t, names[1], "gamma.DAT")
	visible, _ := visible_rows(&p)
	testing.expect(t, visible != nil, "filtered rows materialize a map")
	set_search(&p, "ALPHA")
	names = row_names(t, &p)
	testing.expect_value(t, len(names), 1)
	testing.expect_value(t, names[0], "alpha.dat")
	testing.expect_value(t, source_index(&p, 1), -1)
	p.filter = make([]string, 1, p.allocator)
	p.filter[0], _ = strings.clone(".dat", p.allocator)
	set_search(&p, "beta")
	_, count := visible_rows(&p)
	testing.expect_value(t, count, 0)
	set_search(&p, "")
	names = row_names(t, &p)
	testing.expect_value(t, len(names), 2)
	testing.expect_value(t, names[0], "alpha.dat")
	testing.expect_value(t, names[1], "gamma.DAT")
}

@(test)
sort_by_size_toggles_direction_and_keeps_folders_first :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 103, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	result: Result
	open(&p, "/", .Open_File, user = &result, on_result = proc(user: rawptr, r: Result) {
		(cast(^Result)user)^ = r
	})
	land_listing(&m, &p)
	p.entries = make([]Entry, 4, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "big.dat", "/root/big.dat", false)
	p.entries[0].size = 100
	p.entries[1] = owned_entry(p.allocator, "dir", "/root/dir", true)
	p.entries[1].size = 9999
	p.entries[2] = owned_entry(p.allocator, "small.dat", "/root/small.dat", false)
	p.entries[2].size = 10
	p.entries[3] = owned_entry(p.allocator, "mid.dat", "/root/mid.dat", false)
	p.entries[3].size = 50
	set_sort(&p, .Size)
	names := row_names(t, &p)
	want := [4]string{"dir", "small.dat", "mid.dat", "big.dat"}
	testing.expect_value(t, len(names), len(want))
	for w, i in want do testing.expect_value(t, names[i], w)
	set_sort(&p, .Size)
	names = row_names(t, &p)
	want = [4]string{"dir", "big.dat", "mid.dat", "small.dat"}
	testing.expect_value(t, len(names), len(want))
	for w, i in want do testing.expect_value(t, names[i], w)
	p.selected = 1 // visual index of big.dat while descending
	choose(&p)
	testing.expect(t, result.accepted, "sorted Choose accepts the mapped file")
	testing.expect_value(t, result.path, "/root/big.dat")
}

@(test)
visible_rows_identity_and_source_bounds :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 104, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/", .Open_File)
	land_listing(&m, &p)
	p.entries = make([]Entry, 2, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "a.dat", "/root/a.dat", false)
	p.entries[1] = owned_entry(p.allocator, "b.dat", "/root/b.dat", false)
	visible, count := visible_rows(&p)
	testing.expect(t, visible == nil, "unfiltered rows are identity")
	testing.expect_value(t, count, 2)
	for v in 0..<2 do testing.expect_value(t, source_index(&p, v), v)
	for v in ([3]int{-1, 2, 99}) {
		testing.expect_value(t, source_index(&p, v), -1)
	}
}

type_name :: proc(p: ^Picker, text: string) {
	edit.select_all(&p.filename)
	_ = edit.insert(&p.filename, text)
	p.selected = -1
	clear_selection_tracking(p)
}

@(test)
save_file_select_fills_filename_and_survives_sort :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 105, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	open(&p, "/", .Save_File)
	land_listing(&m, &p)
	p.entries = make([]Entry, 3, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "zeta.txt", "/root/zeta.txt", false)
	p.entries[1] = owned_entry(p.allocator, "alpha.txt", "/root/alpha.txt", false)
	p.entries[2] = owned_entry(p.allocator, "mid.txt", "/root/mid.txt", false)
	visible_rows(&p)
	p.selected = 0 // user moves to zeta.txt
	visible_rows(&p) // records the selected source and fills the file name
	testing.expect_value(t, edit.value(&p.filename), "zeta.txt")
	set_sort(&p, .Name)
	testing.expect_value(t, source_index(&p, p.selected), 0)
}

@(test)
save_file_folder_collision_then_corrected_name :: proc(t: ^testing.T) {
	m: Mock
	p: Picker
	init(&p, 106, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	result: Result
	open(&p, "/", .Save_File, user = &result, on_result = proc(user: rawptr, r: Result) { (cast(^Result)user)^ = r })
	land_listing(&m, &p)
	p.entries = make([]Entry, 1, p.allocator)
	p.entries[0] = owned_entry(p.allocator, "docs", "/root/docs", true)
	type_name(&p, "docs")
	choose(&p)
	testing.expect(t, p.open && !result.accepted, "folder collision keeps the picker open")
	testing.expect_value(t, p.error, "A folder with that name already exists")
	type_name(&p, "notes.txt")
	want, _ := os.join_path({p.current_dir, "notes.txt"}, context.temp_allocator)
	choose(&p)
	testing.expect_value(t, result.path, want)
}
