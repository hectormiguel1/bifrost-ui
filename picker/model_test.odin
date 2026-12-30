#+build !js
package picker

import "core:os"
import "core:strings"
import "core:testing"
import "bifrost:edit"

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

expect_names :: proc(t: ^testing.T, p: ^Picker, want: []string) {
	names := row_names(t, p)
	testing.expect_value(t, len(names), len(want))
	for w, i in want {
		if i < len(names) do testing.expect_value(t, names[i], w)
	}
}

@(test)
history_back_forward_branch_and_reopen :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 101)
	defer rig_destroy(&r)
	open(&r.p, "/", .Directory)
	testing.expect(t, !can_back(&r.p) && !can_forward(&r.p), "fresh picker has no history")
	navigate(&r.p, "/history-a")
	land_listing(&r.m, &r.p)
	navigate(&r.p, "/history-b")
	land_listing(&r.m, &r.p)
	testing.expect(t, can_back(&r.p), "navigations enable back")
	back(&r.p)
	land_listing(&r.m, &r.p)
	testing.expect_value(t, r.m.dir, "/history-a")
	testing.expect(t, can_forward(&r.p), "back enables forward")
	forward(&r.p)
	land_listing(&r.m, &r.p)
	testing.expect_value(t, r.m.dir, "/history-b")
	back(&r.p)
	land_listing(&r.m, &r.p)
	navigate(&r.p, "/history-c")
	land_listing(&r.m, &r.p)
	testing.expect(t, !can_forward(&r.p), "branch drops forward entries")
	testing.expect_value(t, r.m.dir, "/history-c")
	back(&r.p)
	land_listing(&r.m, &r.p)
	testing.expect_value(t, r.m.dir, "/history-a")
	open(&r.p, "/", .Directory)
	testing.expect(t, !can_back(&r.p) && !can_forward(&r.p), "reopen resets history")
	hdir := r.m.dir
	back(&r.p)
	forward(&r.p)
	testing.expect_value(t, r.m.dir, hdir)
}

@(test)
search_matches_case_insensitively_and_combines_with_suffix :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 102)
	defer rig_destroy(&r)
	open(&r.p, "/", .Open_File)
	land_listing(&r.m, &r.p)
	set_entries(&r.p, {
		{"alpha.dat", "/root/alpha.dat", false, 0},
		{"beta.txt", "/root/beta.txt", false, 0},
		{"gamma.DAT", "/root/gamma.DAT", false, 0},
	})
	for c in ([]struct {
		search: string,
		want: []string,
	}{
		{"dat", {"alpha.dat", "gamma.DAT"}},
		{"ALPHA", {"alpha.dat"}},
	}) {
		set_search(&r.p, c.search)
		expect_names(t, &r.p, c.want)
	}
	// Unfiltered rows are nil identity; out-of-range source_index returns -1.
	set_search(&r.p, "")
	vis, cnt := visible_rows(&r.p)
	testing.expect(t, vis == nil && cnt == 3)
	for v in 0 ..< 3 do testing.expect_value(t, source_index(&r.p, v), v)
	for v in ([3]int{-1, 3, 99}) do testing.expect_value(t, source_index(&r.p, v), -1)
	r.p.filter = make([]string, 1, r.p.allocator)
	r.p.filter[0], _ = strings.clone(".dat", r.p.allocator)
	set_search(&r.p, "beta")
	_, count := visible_rows(&r.p)
	testing.expect_value(t, count, 0)
	set_search(&r.p, "")
	expect_names(t, &r.p, {"alpha.dat", "gamma.DAT"})
}

@(test)
sort_by_size_toggles_direction_and_keeps_folders_first :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 103)
	defer rig_destroy(&r)
	open(&r.p, "/", .Open_File, user = &r.result, on_result = store_result)
	land_listing(&r.m, &r.p)
	set_entries(&r.p, {
		{"big.dat", "/root/big.dat", false, 100},
		{"dir", "/root/dir", true, 9999},
		{"small.dat", "/root/small.dat", false, 10},
		{"mid.dat", "/root/mid.dat", false, 50},
	})
	wants := [2][4]string{
		{"dir", "small.dat", "mid.dat", "big.dat"},
		{"dir", "big.dat", "mid.dat", "small.dat"},
	}
	for wi in 0 ..< 2 {
		set_sort(&r.p, .Size)
		expect_names(t, &r.p, wants[wi][:])
	}
	r.p.selected = 1 // visual index of big.dat while descending
	choose(&r.p)
	testing.expect(t, r.result.accepted, "sorted Choose accepts the mapped file")
	testing.expect_value(t, r.result.path, "/root/big.dat")
}

type_name :: proc(p: ^Picker, text: string) {
	edit.select_all(&p.filename)
	_ = edit.insert(&p.filename, text)
	p.selected = -1
	clear_selection_tracking(p)
}

@(test)
save_file_folder_collision_then_corrected_name :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 106)
	defer rig_destroy(&r)
	open(&r.p, "/", .Save_File, user = &r.result, on_result = store_result)
	land_listing(&r.m, &r.p)
	set_entries(&r.p, {{"docs", "/root/docs", true, 0}})
	type_name(&r.p, "docs")
	choose(&r.p)
	testing.expect(t, r.p.open && !r.result.accepted, "folder collision keeps the picker open")
	testing.expect_value(t, r.p.error, "A folder with that name already exists")
	type_name(&r.p, "notes.txt")
	want, _ := os.join_path({r.p.current_dir, "notes.txt"}, context.temp_allocator)
	choose(&r.p)
	testing.expect_value(t, r.result.path, want)
	open(&r.p, "/", .Save_File)
	land_listing(&r.m, &r.p)
	set_entries(&r.p, {
		{"zeta.txt", "/root/zeta.txt", false, 0},
		{"alpha.txt", "/root/alpha.txt", false, 0},
		{"mid.txt", "/root/mid.txt", false, 0},
	})
	visible_rows(&r.p)
	r.p.selected = 0
	visible_rows(&r.p)
	testing.expect_value(t, edit.value(&r.p.filename), "zeta.txt")
	set_sort(&r.p, .Name)
	testing.expect_value(t, source_index(&r.p, r.p.selected), 0)
}
