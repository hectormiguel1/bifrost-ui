#+build !js
package forms

import bf "bifrost:."
import "core:mem"
import "core:testing"
import "../core"

// Controlled Tag_Input keeps caller strings on the caller allocator.
// Seeded words, keyboard dispatch, chip close, rebuild mutates nothing,
// UI destroy keeps caller data.
@(test)
tag_input_controlled_tags_stay_with_caller :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	alloc := mem.tracking_allocator(&track)
	tags := make([dynamic]string, alloc)

	gui := test_ui(t)
	th := core.dark_theme()
	log: Form_Log

	build :: proc(gui: ^bf.UI, th: core.Theme, tags: ^[dynamic]string, log: ^Form_Log) {
		page := test_page(gui)
		tag_input_field(page, th, 1, {
			on_change = proc(user: rawptr, _: u64, got: []string) {
				l := cast(^Form_Log)user
				l.n += 1
				l.idx = len(got)
				if len(got) > 0 do l.last = got[len(got) - 1]
			},
			user = log,
			tags = tags,
		})
		bf.finish(gui)
	}

	build(&gui, th, &tags, &log)
	click(&gui, 1)
	type(&gui, "rust")
	key(&gui, .Enter)
	build(&gui, th, &tags, &log)
	testing.expect(t, len(tags) == 1 && tags[0] == "rust", "Enter appends a caller-owned tag")
	testing.expect(t, log.n == 1 && log.idx == 1, "change fires once per add")

	n := log.n
	build(&gui, th, &tags, &log)
	testing.expect(t, log.n == n, "pure rebuild mutates nothing")

	type(&gui, "systems")
	key(&gui, .Enter)
	build(&gui, th, &tags, &log)
	testing.expect(t, len(tags) == 2 && tags[1] == "systems", "second tag appends")

	click(&gui, bf.sub(1, core.Part.Item, 0))
	build(&gui, th, &tags, &log)
	testing.expect(t, len(tags) == 1 && tags[0] == "systems", "chip close removes that tag")

	key(&gui, .Backspace)
	build(&gui, th, &tags, &log)
	testing.expect(t, len(tags) == 0, "Backspace in an empty field removes the last tag")

	type(&gui, "kept")
	key(&gui, .Enter)
	build(&gui, th, &tags, &log)
	testing.expect(t, len(tags) == 1, "one tag before destroy")

	bf.destroy(&gui)
	testing.expect(t, len(tags) == 1 && tags[0] == "kept", "UI cleanup keeps caller data")
	for s in tags do delete(s, alloc)
	delete(tags)
	testing.expect(t, len(track.allocation_map) == 0, "removal freed each string, nothing leaks")
}

// Controlled Multi_Select picks by key across reorder and hiding.
// Seeded keys, click and keyboard dispatch, disabled keeps the list closed
// with the selection intact, UI destroy keeps caller data.
@(test)
multi_select_controlled_keys_survive_reorder_and_hide :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	alloc := mem.tracking_allocator(&track)
	picked := make([dynamic]u64, alloc)

	gui := test_ui(t)
	th := core.dark_theme()
	log: Form_Log
	options := []string{"Alpha", "Beta", "Gamma"}
	keys := []u64{101, 202, 303}

	build :: proc(gui: ^bf.UI, th: core.Theme, opts: []string, keys: []u64, picked: ^[dynamic]u64, log: ^Form_Log) {
		page := test_page(gui)
		multi_select_field(page, th, 1, {
			options = opts,
			on_pick = proc(user: rawptr, _: u64, idx: int) {
				l := cast(^Form_Log)user
				l.n += 1
				l.idx = idx
			},
			user = log,
			keys = keys,
			picked_keys = picked,
		})
		bf.finish(gui)
	}

	build(&gui, th, options, keys, &picked, &log)
	click(&gui, 1)
	build(&gui, th, options, keys, &picked, &log)
	click(&gui, bf.sub(1, core.Part.Item, 1))
	build(&gui, th, options, keys, &picked, &log)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "click picks Beta by key")
	testing.expect(t, log.n == 1 && log.idx == 1, "callback reports the row index")
	testing.expect(t, shown(&gui, "1 selected") == 1, "trigger counts one")

	n := log.n
	build(&gui, th, options, keys, &picked, &log)
	testing.expect(t, log.n == n && len(picked) == 1, "pure rebuild mutates nothing")

	re_opts := []string{"Beta", "Gamma", "Alpha"}
	re_keys := []u64{202, 303, 101}
	build(&gui, th, re_opts, re_keys, &picked, &log)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "reorder keeps the key")
	testing.expect(t, log.n == n, "reorder alone fires nothing")
	testing.expect(t, shown(&gui, "1 selected") == 1, "count survives reorder")

	key(&gui, .Space)
	build(&gui, th, re_opts, re_keys, &picked, &log)
	testing.expect(t, len(picked) == 0, "keyboard toggles the cursor row off")
	testing.expect(t, log.n == n + 1 && log.idx == 0, "keyboard toggle fires once")
	key(&gui, .Space)
	build(&gui, th, re_opts, re_keys, &picked, &log)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "keyboard toggles it back on")

	hide_opts := []string{"Alpha", "Gamma"}
	hide_keys := []u64{101, 303}
	build(&gui, th, hide_opts, hide_keys, &picked, &log)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "hiding Beta keeps its key")
	testing.expect(t, shown(&gui, "1 selected") == 1, "count includes hidden picks")

	build(&gui, th, re_opts, re_keys, &picked, &log)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "unhiding restores the row")

	page := test_page(&gui)
	multi_select_field(page, th, 1, {
		options = re_opts, keys = re_keys, picked_keys = &picked,
		style = {disabled = true},
	})
	bf.finish(&gui)
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "disabled closes the list")
	testing.expect(t, len(picked) == 1, "disabled keeps the selection")

	bf.destroy(&gui)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "UI cleanup keeps caller picks")
	delete(picked)
	testing.expect(t, len(track.allocation_map) == 0, "caller backing freed once, nothing leaks")
}
