#+build !js
package picker

import "core:strings"
import "core:testing"
import bf "bifrost:."
import "bifrost:edit"
import "../testutil"

policy_copy_buf :: proc(buf: []u8, text: string) -> string {
	n := min(len(buf), len(text))
	copy(buf[:n], text[:n])
	return string(buf[:n])
}

policy_parent :: proc(user: rawptr, path: string) -> string {
	m := cast(^Mock)user
	if m.disagree do return policy_copy_buf(m.parent_buf[:], "vault:root")
	if strings.has_prefix(path, "vault:") do return policy_copy_buf(m.parent_buf[:], "vault:")
	if strings.has_prefix(path, "v:") do return policy_copy_buf(m.parent_buf[:], "v:")
	if strings.has_prefix(path, "pack") {
		if i := strings.last_index(path, "/"); i >= 0 do return policy_copy_buf(m.parent_buf[:], path[:i])
		return policy_copy_buf(m.parent_buf[:], path)
	}
	return path
}

policy_join :: proc(user: rawptr, dir, name: string) -> string {
	m := cast(^Mock)user
	joined, _ := strings.concatenate({dir, ":", name}, context.temp_allocator)
	return policy_copy_buf(m.join_buf[:], joined)
}

policy_valid_name :: proc(_: rawptr, name: string) -> bool {
	if name == "" || name == "forbidden" do return false
	return !strings.contains(name, "~")
}

policy :: proc(direct := true) -> Path_Policy {
	return {direct = direct, parent = policy_parent, join = policy_join, valid_name = policy_valid_name}
}

expect_parts :: proc(t: ^testing.T, p: ^Picker, path: string, want: []string) {
	parts := picker_crumb_parts(p, path, context.temp_allocator)
	testing.expect_value(t, len(parts), len(want))
	for w, i in want {
		if i < len(parts) do testing.expect_value(t, parts[i], w)
	}
}

@(test)
vault_open_up_root_and_opaque_breadcrumb :: proc(t: ^testing.T) {
	r: Rig
	init(&r.p, 110, mock_lister(&r.m), path_policy = policy())
	defer rig_destroy(&r)
	rig_gui(t, &r)
	shortcuts := [1]Shortcut{{"Home", "vault:"}}
	open(&r.p, "vault:chapter", .Directory, shortcuts = shortcuts[:])
	testing.expect_value(t, r.m.dir, "vault:chapter")
	testing.expect_value(t, edit.value(&r.p.path), "vault:chapter")
	testing.expect_value(t, edit.value(&r.p.filename), "")
	expect_parts(t, &r.p, "vault:chapter", {"vault:chapter"})
	_ = policy_parent(&r.m, "v:other")
	testing.expect_value(t, edit.value(&r.p.path), "vault:chapter")
	frame_card(&r.gui, &r.p)
	up_id := bf.sub(r.p.id, Picker_Part.Item, 3)
	testing.expect(t, bf.focus(&r.gui, up_id), "Up accepts focus below the root")
	testutil.click(&r.gui, up_id)
	testing.expect_value(t, r.m.dir, "vault:")
	testing.expect_value(t, edit.value(&r.p.path), "vault:")
	r.m.disagree = true
	open(&r.p, "pack/a/b", .Directory)
	expect_parts(t, &r.p, "pack/a/b", {"pack/a/b"})
	r.m.disagree = false
	open(&r.p, "pack/a/b", .Directory)
	expect_parts(t, &r.p, "pack/a/b", {"pack", "a", "b"})
	r.p.crumb = 1
	on_crumb(&r.p, 0)
	testing.expect_value(t, r.m.dir, "pack/a")
	open(&r.p, "v:chapter", .Directory)
	expect_parts(t, &r.p, "v:chapter", {"v:chapter"})
}

@(test)
vault_save_uses_custom_validation_and_join :: proc(t: ^testing.T) {
	r: Rig
	paths: Mock
	pol := policy()
	pol.user = &paths
	init(&r.p, 111, mock_lister(&r.m), path_policy = pol)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "vault:chapter", .Save_File, user = &r.result, on_result = store_result)
	mock_result(&r.m, &r.p, "vault:chapter", {})
	poll(&r.p)
	set_filename(&r.p, "note:1")
	frame_card(&r.gui, &r.p)
	testing.expect(t, testutil.shown(&r.gui, "Enter a valid file name") == 0, "policy allows ':' in file names")
	choose(&r.p)
	testing.expect(t, r.result.accepted)
	testing.expect_value(t, r.result.path, "vault:chapter:note:1")
	testing.expect(t, paths.join_buf[0] != 0 && r.m.join_buf[0] == 0)
	_ = policy_join(&paths, "other", "x")
	testing.expect_value(t, r.result.path, "vault:chapter:note:1")
	r.result = {}
	open(&r.p, "vault:chapter", .Save_File, user = &r.result, on_result = store_result)
	mock_result(&r.m, &r.p, "vault:chapter", {})
	poll(&r.p)
	set_filename(&r.p, "bad~name")
	frame_card(&r.gui, &r.p)
	testing.expect(t, testutil.shown(&r.gui, "Enter a valid file name") > 0, "policy rejects '~' in file names")
	choose(&r.p)
	testing.expect(t, !r.result.accepted && r.p.open)
	testing.expect_value(t, r.p.error, "Enter a valid file name")
	r.p.path_policy.join = proc(_: rawptr, _, _: string) -> string { return "" }
	set_filename(&r.p, "valid")
	choose(&r.p)
	testing.expect(t, r.p.open && !r.result.accepted && r.p.error == "Cannot build the save path")
}

@(test)
vault_truncated_open_never_probes_host :: proc(t: ^testing.T) {
	r: Rig
	init(&r.p, 112, mock_lister(&r.m), path_policy = policy())
	defer rig_destroy(&r)
	open(&r.p, "vault:chapter", .Open_File, user = &r.result, on_result = store_result)
	mock_result(&r.m, &r.p, "vault:chapter", {{"note:1", "vault:chapter:note:1", false, 0}}, truncated = true)
	poll(&r.p)
	testing.expect(t, r.p.truncated, "truncation flag preserved")
	set_filename(&r.p, "note:2")
	testing.expect(t, !can_check_file(&r.p, "note:2"), "custom lister never probes host")
	testing.expect(t, !choose_enabled(&r.p), "unlisted custom file disables Choose")
	choose(&r.p)
	testing.expect(t, !r.result.accepted && !r.p.pending && r.p.open)
	testing.expect_value(t, r.p.error, "Choose an existing file")
	set_filename(&r.p, "note:1")
	testing.expect(t, choose_enabled(&r.p))
	choose(&r.p)
	testing.expect(t, r.result.accepted)
	testing.expect_value(t, r.result.path, "vault:chapter:note:1")
}

