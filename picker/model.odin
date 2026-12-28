package picker

import "base:runtime"
import bf "bifrost:."
import "bifrost:edit"
import "core:fmt"
import "core:slice"
import "core:strings"

Sort :: enum {Default, Name, Size}

MAX_HISTORY :: 64

can_back :: proc(p: ^Picker) -> bool {
	return p.history_index > 0 && len(p.history) > 1
}

can_forward :: proc(p: ^Picker) -> bool {
	return p.history_index >= 0 && p.history_index + 1 < len(p.history)
}

back :: proc(p: ^Picker) {
	if !p.open || !can_back(p) do return
	p.history_index -= 1
	navigate_internal(p, p.history[p.history_index], false)
}

forward :: proc(p: ^Picker) {
	if !p.open || !can_forward(p) do return
	p.history_index += 1
	navigate_internal(p, p.history[p.history_index], false)
}

refresh :: proc(p: ^Picker) {
	if !p.open do return
	dir := current_path(p)
	if dir != "" && edit.value(&p.path) != dir {
		retire(&p.retired_paths, p.allocator, &p.path)
		p.path, _ = edit.init(dir, p.allocator)
	}
	request(p)
}

toggle_hidden :: proc(p: ^Picker) {
	p.lister.show_hidden = !p.lister.show_hidden
	if p.open do refresh(p)
}

set_sort :: proc(p: ^Picker, sort: Sort) {
	if p.sort == sort {
		p.descending = false if sort == .Default else !p.descending
	} else {
		p.sort = sort
		p.descending = false
	}
	p.view_dirty = true
	sync_view(p, false)
}

visible_rows :: proc(p: ^Picker) -> (visible: []int, count: int) {
	if p.view_generation != p.generation || p.view_entries_ptr != raw_data(p.entries) || p.view_entries_len != len(p.entries) {
		clear_selection_tracking(p)
	}
	sync_view(p, true)
	p.view_built = true
	p.view_built_slot = p.view_slot
	if identity_rows(p) do return nil, len(p.entries)
	buf := p.view_bufs[p.view_slot][:]
	return buf, len(buf)
}

@(private) current_path :: proc(p: ^Picker) -> string {
	if p.current_dir != "" do return p.current_dir
	return edit.value(&p.path)
}

@(private) set_current_dir :: proc(p: ^Picker, dir: string) {
	if p.current_dir == dir do return
	cloned, err := strings.clone(dir, p.allocator)
	if err != nil do return
	delete(p.current_dir, p.allocator)
	p.current_dir = cloned
}

@(private) history_clear :: proc(p: ^Picker) {
	for item in p.history do delete(item, p.allocator)
	clear(&p.history)
	p.history_index = -1
}

@(private) history_destroy :: proc(p: ^Picker) {
	for item in p.history do delete(item, p.allocator)
	delete(p.history)
	p.history = nil
	p.history_index = -1
	delete(p.current_dir, p.allocator)
	p.current_dir = ""
}

@(private) history_push :: proc(p: ^Picker, dir: string) {
	if dir == "" do return
	if p.history_index >= 0 && p.history_index < len(p.history) && p.history[p.history_index] == dir do return
	cloned, err := strings.clone(dir, p.allocator)
	if err != nil do return
	keep := clamp(p.history_index + 1, 0, len(p.history))
	for i := keep; i < len(p.history); i += 1 {
		delete(p.history[i], p.allocator)
	}
	resize(&p.history, keep)
	if p.history.allocator.procedure == nil do p.history.allocator = p.allocator
	append(&p.history, cloned)
	for len(p.history) > MAX_HISTORY {
		delete(p.history[0], p.allocator)
		ordered_remove(&p.history, 0)
	}
	p.history_index = len(p.history) - 1
}

@(private) history_sync_current :: proc(p: ^Picker, dir: string) {
	if dir == "" do return
	set_current_dir(p, dir)
	if p.history_index < 0 || p.history_index >= len(p.history) do return
	if p.history[p.history_index] == dir do return
	cloned, err := strings.clone(dir, p.allocator)
	if err != nil do return
	delete(p.history[p.history_index], p.allocator)
	p.history[p.history_index] = cloned
}

@(private) reset_search :: proc(p: ^Picker) {
	if len(p.search.bytes) == 0 do return
	retire(&p.retired_paths, p.allocator, &p.search)
	p.search, _ = edit.init("", p.allocator)
	p.view_dirty = true
}

@(private) set_filename :: proc(p: ^Picker, name: string) {
	if edit.value(&p.filename) == name do return
	retire(&p.retired_paths, p.allocator, &p.filename)
	p.filename, _ = edit.init(name, p.allocator)
}

@(private) clear_selection_tracking :: proc(p: ^Picker) {
	p.selected_source = -1
	p.selected_hidden = false
	p.last_selected = -1
	p.last_filled_source = -1
}

@(private) view_destroy :: proc(p: ^Picker) {
	delete(p.view_bufs[0])
	delete(p.view_bufs[1])
	delete(p.view_query)
	p.view_bufs = {}
	p.view_query = nil
	p.view_slot, p.view_built_slot, p.view_built = 0, 0, false
	p.view_dirty = false
}

@(private) has_folder_collision :: proc(p: ^Picker, name: string) -> bool {
	for e in p.entries do if e.is_dir && filename_equal(e.name, name) do return true
	return false
}

@(private) name_contains_fold :: proc(name, query: string) -> bool {
	if len(query) == 0 do return true
	if len(query) > len(name) do return false
	for start := 0; start <= len(name) - len(query); start += 1 {
		matched := true
		for j in 0 ..< len(query) {
			a, b := name[start + j], query[j]
			if a >= 'A' && a <= 'Z' do a += 'a' - 'A'
			if b >= 'A' && b <= 'Z' do b += 'a' - 'A'
			if a != b { matched = false; break }
		}
		if matched do return true
	}
	return false
}

@(private) row_matches :: proc(p: ^Picker, e: Entry, query: string) -> bool {
	if !filtered(p, e) do return false
	if len(query) == 0 do return true
	return name_contains_fold(e.name, query)
}

@(private) compare_entry_index :: proc(ia, ib: int, user_data: rawptr) -> bool {
	p := cast(^Picker)user_data
	a, b := p.entries[ia], p.entries[ib]
	if a.is_dir != b.is_dir do return a.is_dir
	cmp := 0
	#partial switch p.sort {
	case .Name:
		cmp = name_compare_fold(a.name, b.name)
	case .Size:
		if !a.is_dir {
			cmp = -1 if a.size < b.size else (1 if a.size > b.size else 0)
		}
		if cmp == 0 do cmp = name_compare_fold(a.name, b.name)
	}
	if p.descending do cmp = -cmp
	return cmp < 0 if cmp != 0 else ia < ib
}

@(private) filter_signature :: proc(filter: []string) -> u64 {
	h := bf.hash_values(len(filter))
	for ext in filter do h = bf.hash_values(h, ext)
	return h
}

@(private) view_is_fresh :: proc(p: ^Picker, query: string, filter_sig: u64) -> bool {
	if p.view_dirty do return false
	if p.view_generation != p.generation do return false
	if p.view_mode != p.mode do return false
	if p.view_sort != p.sort || p.view_descending != p.descending do return false
	if p.view_entries_ptr != raw_data(p.entries) || p.view_entries_len != len(p.entries) do return false
	if p.view_filter_sig != filter_sig do return false
	return string(p.view_query[:]) == query
}

@(private) view_source_at :: proc(p: ^Picker, visual: int) -> int {
	if visual < 0 do return -1
	if p.view_mode != .Directory && p.view_filter_sig == bf.hash_values(0) && len(p.view_query) == 0 && p.view_sort == .Default {
		return visual if visual < len(p.entries) else -1
	}
	buf := p.view_bufs[p.view_slot][:]
	if visual >= len(buf) do return -1
	return buf[visual]
}

@(private) find_in_view :: proc(p: ^Picker, source: int) -> int {
	if source < 0 || source >= len(p.entries) do return -1
	if identity_rows(p) do return source
	for s, i in p.view_bufs[p.view_slot] {
		if s == source do return i
	}
	return -1
}

@(private) sync_save_filename :: proc(p: ^Picker) {
	if p.mode != .Save_File do return
	if p.selected < 0 {
		if !p.selected_hidden do p.last_filled_source = -1
		return
	}
	src := p.selected if identity_rows(p) else -1
	if !identity_rows(p) {
		buf := p.view_bufs[p.view_slot][:]
		if p.selected < len(buf) do src = buf[p.selected]
	}
	if src < 0 || src >= len(p.entries) || p.entries[src].is_dir || src == p.last_filled_source do return
	set_filename(p, p.entries[src].name)
	p.last_filled_source = src
}

@(private) sync_view :: proc(p: ^Picker, for_build: bool) {
	entries_changed := p.view_generation != p.generation || p.view_entries_ptr != raw_data(p.entries) || p.view_entries_len != len(p.entries)
	if entries_changed {
		clear_selection_tracking(p)
	} else if p.selected != p.last_selected {
		if p.selected >= 0 {
			p.selected_source = view_source_at(p, p.selected)
			p.selected_hidden = false
		} else {
			p.selected_source = -1
			p.selected_hidden = false
		}
	} else if p.selected < 0 && !p.selected_hidden {
		p.selected_source = -1
	}

	query := edit.value(&p.search)
	fsig := filter_signature(p.filter)
	if view_is_fresh(p, query, fsig) {
		p.last_selected = p.selected
		if for_build do sync_save_filename(p)
		return
	}

	// Write to the alternate buffer when a built Row_Ctx may still reference view_built_slot.
	next_slot := p.view_slot
	if p.view_built && next_slot == p.view_built_slot {
		next_slot = 1 - p.view_built_slot
	}
	if !identity_rows(p) {
		buf := &p.view_bufs[next_slot]
		if buf.allocator.procedure == nil do buf.allocator = p.allocator
		clear(buf)
		for e, i in p.entries {
			if row_matches(p, e, query) do append(buf, i)
		}
		if p.sort != .Default {
			slice.sort_by_with_data(buf[:], compare_entry_index, p)
		}
	}
	p.view_slot = next_slot
	p.view_generation = p.generation
	p.view_mode = p.mode
	p.view_sort = p.sort
	p.view_descending = p.descending
	p.view_entries_ptr = raw_data(p.entries)
	p.view_entries_len = len(p.entries)
	p.view_filter_sig = fsig
	p.view_dirty = false
	if p.view_query.allocator.procedure == nil do p.view_query.allocator = p.allocator
	resize(&p.view_query, len(query))
	copy(p.view_query[:], query)

	if p.selected_source >= 0 {
		if idx := find_in_view(p, p.selected_source); idx >= 0 {
			p.selected = idx
			p.selected_hidden = false
		} else {
			p.selected = -1
			p.selected_hidden = true
		}
	}
	p.last_selected = p.selected
	if for_build do sync_save_filename(p)
}

@(private) format_size :: proc(size: i64, allocator: runtime.Allocator) -> string {
	if size < 0 do return ""
	if size < 1024 do return fmt.aprintf("%d B", size, allocator = allocator)
	units := [?]string{"KB", "MB", "GB", "TB"}
	value := f64(size) / 1024
	unit_idx := 0
	for value >= 1024 && unit_idx < len(units) - 1 {
		value /= 1024
		unit_idx += 1
	}
	if value < 10 {
		return fmt.aprintf("%.1f %s", value, units[unit_idx], allocator = allocator)
	}
	return fmt.aprintf("%.0f %s", value, units[unit_idx], allocator = allocator)
}

@(private) default_list_height :: proc(viewport_h, requested: f32) -> f32 {
	if requested != 260 do return max(0, requested)
	if viewport_h <= 0 do return 260
	return clamp(viewport_h - 300, 120, 260)
}
