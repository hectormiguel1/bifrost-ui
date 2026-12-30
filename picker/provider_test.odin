#+build !js
package picker

import "base:runtime"
import "core:strings"
import "core:testing"
import bf "bifrost:."
import "bifrost:edit"

@(private) Vault_State :: struct {
	next:        u64,
	pending:     u64,
	ready_token: u64,
	cancelled:   u64,
	last_dir:    string,
	result:      List_Result,
	parent_buf:  [128]u8,
	join_buf:    [128]u8,
	disagree:    bool,
}

@(private) vault_start :: proc(user: rawptr, dir: string, _: runtime.Allocator, _: bool) -> (u64, bool) {
	v := cast(^Vault_State)user
	v.next += 1
	v.pending = v.next
	v.last_dir = dir
	return v.pending, true
}

@(private) vault_poll :: proc(user: rawptr, token: u64) -> (List_Result, bool) {
	v := cast(^Vault_State)user
	if token != v.pending || token != v.ready_token do return {}, false
	return v.result, true
}

@(private) vault_cancel :: proc(user: rawptr, token: u64) {
	v := cast(^Vault_State)user
	v.cancelled = token
}

@(private) vault_copy_buf :: proc(buf: []u8, text: string) -> string {
	n := min(len(buf), len(text))
	copy(buf[:n], text[:n])
	return string(buf[:n])
}

@(private) vault_parent :: proc(user: rawptr, path: string) -> string {
	v := cast(^Vault_State)user
	if v.disagree do return vault_copy_buf(v.parent_buf[:], "vault:root")
	if strings.has_prefix(path, "vault:") {
		return vault_copy_buf(v.parent_buf[:], "vault:")
	}
	if strings.has_prefix(path, "v:") {
		return vault_copy_buf(v.parent_buf[:], "v:")
	}
	if strings.has_prefix(path, "pack") {
		if i := strings.last_index(path, "/"); i >= 0 {
			return vault_copy_buf(v.parent_buf[:], path[:i])
		}
		return vault_copy_buf(v.parent_buf[:], path)
	}
	return path
}

@(private) vault_join :: proc(user: rawptr, dir, name: string) -> string {
	v := cast(^Vault_State)user
	joined, _ := strings.concatenate({dir, ":", name}, context.temp_allocator)
	return vault_copy_buf(v.join_buf[:], joined)
}

@(private) vault_valid_name :: proc(_: rawptr, name: string) -> bool {
	if name == "" || name == "forbidden" do return false
	return !strings.contains(name, "~")
}

@(private) vault_policy :: proc(direct := true) -> Path_Policy {
	return {
		direct = direct,
		parent = vault_parent,
		join = vault_join,
		valid_name = vault_valid_name,
	}
}

@(test)
vault_open_up_root_and_opaque_breadcrumb :: proc(t: ^testing.T) {
	v: Vault_State
	p: Picker
	init(&p, 110, {user = &v, start = vault_start, poll = vault_poll, cancel = vault_cancel}, path_policy = vault_policy())
	defer destroy(&p)
	shortcuts := [1]Shortcut{{"Home", "vault:"}}
	open(&p, "vault:chapter", .Directory, shortcuts = shortcuts[:])
	testing.expect_value(t, v.last_dir, "vault:chapter")
	testing.expect_value(t, edit.value(&p.path), "vault:chapter")
	testing.expect_value(t, edit.value(&p.filename), "")

	parts := picker_crumb_parts(&p, "vault:chapter", context.temp_allocator)
	testing.expect_value(t, len(parts), 1)
	testing.expect_value(t, parts[0], "vault:chapter")
	testing.expect_value(t, picker_parent_path(&p, "vault:chapter"), "vault:")
	testing.expect_value(t, picker_parent_path(&p, "vault:"), "vault:")

	// Verify Vault_State received via p.lister.user and borrowed buffer overwrites do not affect Picker.
	_ = vault_parent(&v, "v:other")
	testing.expect_value(t, current_path(&p), "vault:chapter")

	starts := v.next
	p.crumb = 0
	on_crumb(&p, 0)
	testing.expect_value(t, v.next, starts)

	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)
	frame_card(&gui, &p)
	up_id := bf.sub(p.id, Picker_Part.Item, 3)
	testing.expect(t, bf.focus(&gui, up_id), "Up accepts focus below the root")
	click_id(&gui, up_id)
	testing.expect_value(t, v.last_dir, "vault:")
	testing.expect_value(t, edit.value(&p.path), "vault:")

	// Overwrite the borrowed buffer again before building the root frame.
	_ = vault_parent(&v, "pack/other")
	frame_card(&gui, &p)
	testing.expect(t, !bf.focus(&gui, up_id), "Up refuses focus at the root")
	starts = v.next
	click_id(&gui, up_id)
	testing.expect_value(t, v.next, starts)
	testing.expect_value(t, current_path(&p), "vault:")
	root_parts := picker_crumb_parts(&p, "vault:", context.temp_allocator)
	testing.expect_value(t, len(root_parts), 1)
	testing.expect_value(t, root_parts[0], "vault:")
}

@(test)
vault_save_uses_custom_validation_and_join :: proc(t: ^testing.T) {
	v: Vault_State
	p: Picker
	policy := vault_policy()
	paths: Vault_State
	policy.user = &paths
	init(&p, 111, {user = &v, start = vault_start, poll = vault_poll, cancel = vault_cancel}, path_policy = policy)
	defer destroy(&p)
	result: Result
	open(&p, "vault:chapter", .Save_File, user = &result, on_result = proc(user: rawptr, r: Result) {
		(cast(^Result)user)^ = r
	})
	v.result = {path = strings.clone("vault:chapter", p.allocator)}
	v.ready_token = p.token
	poll(&p)

	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)

	// Host validation rejects ':', while the vault policy accepts it.
	set_filename(&p, "note:1")
	frame_card(&gui, &p)
	testing.expect(t, !text_present(&gui, "Enter a valid file name"), "policy allows ':' in file names")
	choose(&p)
	testing.expect(t, result.accepted)
	testing.expect_value(t, result.path, "vault:chapter:note:1")

	// Overwriting the borrowed join buffer must not mutate the delivered Result.path.
	testing.expect(t, paths.join_buf[0] != 0 && v.join_buf[0] == 0)
	_ = vault_join(&paths, "other", "x")
	testing.expect_value(t, result.path, "vault:chapter:note:1")

	// Host validation accepts '~', while the vault policy rejects it.
	result = {}
	open(&p, "vault:chapter", .Save_File, user = &result, on_result = proc(user: rawptr, r: Result) {
		(cast(^Result)user)^ = r
	})
	v.result = {path = strings.clone("vault:chapter", p.allocator)}
	v.ready_token = p.token
	poll(&p)
	p.path_policy.join = proc(_: rawptr, _, _: string) -> string { return "" }
	set_filename(&p, "valid")
	choose(&p)
	testing.expect(t, p.open && !result.accepted && p.error == "Cannot build the save path")
	set_filename(&p, "bad~name")
	frame_card(&gui, &p)
	testing.expect(t, text_present(&gui, "Enter a valid file name"), "policy rejects '~' in file names")
	choose(&p)
	testing.expect(t, !result.accepted && p.open)
	testing.expect_value(t, p.error, "Enter a valid file name")
}

@(test)
vault_truncated_open_never_probes_host :: proc(t: ^testing.T) {
	v: Vault_State
	p: Picker
	init(&p, 112, {user = &v, start = vault_start, poll = vault_poll, cancel = vault_cancel}, path_policy = vault_policy())
	defer destroy(&p)
	result: Result
	open(&p, "vault:chapter", .Open_File, user = &result, on_result = proc(user: rawptr, r: Result) {
		(cast(^Result)user)^ = r
	})
	v.result = {
		path = strings.clone("vault:chapter", p.allocator),
		entries = make([]Entry, 1, p.allocator),
		truncated = true,
	}
	v.result.entries[0] = owned_entry(p.allocator, "note:1", "vault:chapter:note:1", false)
	v.ready_token = p.token
	poll(&p)
	testing.expect(t, p.truncated, "truncation flag preserved")

	set_filename(&p, "note:2")
	testing.expect(t, !can_check_file(&p, "note:2"), "custom lister never probes host")
	testing.expect(t, !choose_enabled(&p), "unlisted custom file disables Choose")
	choose(&p)
	testing.expect(t, !result.accepted && !p.pending && p.open)
	testing.expect_value(t, p.error, "Choose an existing file")

	set_filename(&p, "note:1")
	testing.expect(t, choose_enabled(&p))
	choose(&p)
	testing.expect(t, result.accepted)
	testing.expect_value(t, result.path, "vault:chapter:note:1")
}

@(test)
custom_parent_breadcrumb_agreement_and_fallback :: proc(t: ^testing.T) {
	v: Vault_State
	p: Picker
	init(&p, 113, {user = &v, start = vault_start, poll = vault_poll, cancel = vault_cancel}, path_policy = vault_policy())
	defer destroy(&p)
	open(&p, "pack/a/b", .Directory)
	parts := picker_crumb_parts(&p, "pack/a/b", context.temp_allocator)
	testing.expect_value(t, len(parts), 3)
	testing.expect_value(t, parts[0], "pack")
	testing.expect_value(t, parts[1], "a")
	testing.expect_value(t, parts[2], "b")
	p.crumb = 1
	on_crumb(&p, 0)
	testing.expect_value(t, v.last_dir, "pack/a")

	// When parent disagrees with inferred slash prefixes, show only the active segment.
	v.disagree = true
	open(&p, "pack/a/b", .Directory)
	fallback := picker_crumb_parts(&p, "pack/a/b", context.temp_allocator)
	testing.expect_value(t, len(fallback), 1)
	testing.expect_value(t, fallback[0], "pack/a/b")

	// Single-letter scheme paths must not split on ':' when parent returns the scheme root.
	v.disagree = false
	open(&p, "v:chapter", .Directory)
	scheme := picker_crumb_parts(&p, "v:chapter", context.temp_allocator)
	testing.expect_value(t, len(scheme), 1)
	testing.expect_value(t, scheme[0], "v:chapter")
}
