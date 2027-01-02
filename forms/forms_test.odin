#+test
#+build !js
package forms

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "shared:bifrost/input"
import "core:mem"
import "core:strings"
import "core:testing"
import "../core"

Form_Log :: struct {
	n, idx: int,
	last:   string,
}

frame_validated :: proc(gui: ^bf.UI, th: core.Theme, e: ^edit.Edit, validator: Validator) -> Validation {
	_, res := validated_field(test_page(gui), th, 1, e, validator)
	bf.finish(gui)
	return res
}

click_text :: proc(gui: ^bf.UI, text: string) -> bool {
	for item, i in gui.items {
		if item.value != text do continue
		r := bf.bounds({gui, i})
		click_at(gui, r.x + r.w / 2, r.y + r.h / 2)
		return true
	}
	return false
}

@(private) required_min_valid :: proc(value: string) -> Validation {
	switch {
	case len(value) == 0: return {valid = false, message = "Required"}
	case len(value) < 3: return {valid = false, message = "Minimum 3 characters"}
	case !strings.contains(value, "valid"): return {valid = false, message = "Must contain 'valid'"}
	}
	return {valid = true}
}

@(private = "file") autocomplete_on_pick :: proc(user: rawptr, _: u64, picked: string) {
	l := cast(^Form_Log)user
	l.n, l.last = l.n + 1, picked
}

@(private = "file") tag_on_change :: proc(user: rawptr, _: u64, tags: []string) {
	l := cast(^Form_Log)user
	l.n, l.idx = l.n + 1, len(tags)
}

@(private = "file") multi_on_pick :: proc(user: rawptr, _: u64, picked: int) {
	l := cast(^Form_Log)user
	l.n, l.idx = l.n + 1, picked
}

@(private = "file") Ac_Rig :: struct {
	editor:  edit.Edit,
	options: []string,
	picks:   Form_Log,
}

@(private = "file") ac_build :: proc(gui: ^bf.UI, th: core.Theme, r: ^Ac_Rig) {
	autocomplete_field(test_page(gui), th, 1, &r.editor, {
		options = r.options, on_pick = autocomplete_on_pick, user = &r.picks,
	})
	bf.finish(gui)
}

@(private = "file") tag_input_build :: proc(gui: ^bf.UI, th: core.Theme, log: ^Form_Log, tags: ^[dynamic]string = nil) {
	tag_input_field(test_page(gui), th, 1, {on_change = tag_on_change, user = log, tags = tags})
	bf.finish(gui)
}

@(private = "file")
tag_enter :: proc(gui: ^bf.UI, th: core.Theme, log: ^Form_Log, word: string, tags: ^[dynamic]string = nil) {
	type(gui, word)
	key(gui, .Enter)
	tag_input_build(gui, th, log, tags)
}

@(private = "file") multi_select_build :: proc(
	gui: ^bf.UI, th: core.Theme, log: ^Form_Log, m: Multi_Select, parent_disabled := false,
) {
	host := test_page(gui)
	if parent_disabled do host = bf.div(host, {disabled = true})
	w := m
	w.on_pick, w.user = multi_on_pick, log
	multi_select_field(host, th, 1, w)
	bf.finish(gui)
}

@(private = "file") multi_click :: proc(gui: ^bf.UI, th: core.Theme, log: ^Form_Log, m: Multi_Select, id: u64) {
	click(gui, id)
	multi_select_build(gui, th, log, m)
}

@(private = "file") multi_key :: proc(gui: ^bf.UI, th: core.Theme, log: ^Form_Log, m: Multi_Select, k: input.Key) {
	key(gui, k)
	multi_select_build(gui, th, log, m)
}

@(test)
validated_field_shows_messages_and_danger_tone :: proc(t: ^testing.T) {
	gui, th := test_ui(t), core.dark_theme()
	defer bf.destroy(&gui)
	editor: edit.Edit
	defer edit.destroy(&editor)
	validator := Validator{check = required_min_valid}
	v := frame_validated(&gui, th, &editor, validator)
	testing.expect(t, !v.valid && v.message == "Required" && shown(&gui, "Required") == 1)
	click(&gui, 1)
	for s in ([]struct {
		all:      bool,
		txt, msg: string,
		ok:       bool,
	}{{false, "ab", "Minimum 3 characters", false}, {true, "valid", "", true}}) {
		if s.all do key(&gui, .A, ctrl = true)
		type(&gui, s.txt)
		v = frame_validated(&gui, th, &editor, validator)
		testing.expect(t, v.valid == s.ok && v.message == s.msg)
		if !s.ok do testing.expect(t, shown(&gui, s.msg) == 1)
	}
	testing.expect(t, frame_validated(&gui, th, &editor, Validator{}).valid)
}

@(test)
autocomplete_field_filters_picks_and_escapes :: proc(t: ^testing.T) {
	gui, th := test_ui(t), core.dark_theme()
	defer bf.destroy(&gui)
	r := Ac_Rig{options = []string{"apple", "apricot", "banana", "blueberry"}}
	defer edit.destroy(&r.editor)
	ac_build(&gui, th, &r)
	click(&gui, 1)
	type(&gui, "ap")
	ac_build(&gui, th, &r)
	testing.expect(t, shown(&gui, "apple") == 1 && shown(&gui, "apricot") == 1 && shown(&gui, "banana") == 0)
	for k in ([]input.Key{.Down, .Enter}) {
		key(&gui, k)
		ac_build(&gui, th, &r)
	}
	picked := r.picks.last
	testing.expect(t, r.picks.n == 1 && (picked == "apple" || picked == "apricot"))
	testing.expect_value(t, edit.value(&r.editor), picked)
	key(&gui, .A, ctrl = true)
	type(&gui, "b")
	ac_build(&gui, th, &r)
	testing.expect(t, click_text(&gui, "blueberry"))
	ac_build(&gui, th, &r)
	testing.expect(t, r.picks.n == 2 && edit.value(&r.editor) == "blueberry")
	key(&gui, .A, ctrl = true)
	type(&gui, "a")
	ac_build(&gui, th, &r)
	key(&gui, .Escape)
	ac_build(&gui, th, &r)
	testing.expect(t, shown(&gui, "apple") == 0 && edit.value(&r.editor) == "a")
}

@(test)
tag_input_controlled_and_uncontrolled_chips :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	alloc := mem.tracking_allocator(&track)
	tags := make([dynamic]string, alloc)
	gui, th, log := test_ui(t), core.dark_theme(), Form_Log{}
	tag_input_build(&gui, th, &log, &tags)
	click(&gui, 1)
	tag_enter(&gui, th, &log, "rust", &tags)
	testing.expect(t, len(tags) == 1 && tags[0] == "rust", "Enter appends a caller-owned tag")
	testing.expect_value(t, shown(&gui, "rust"), 1)
	tag_enter(&gui, th, &log, "   ", &tags)
	testing.expect_value(t, len(tags), 1)
	tag_enter(&gui, th, &log, "systems", &tags)
	click(&gui, bf.sub(1, core.Part.Item, 0))
	tag_input_build(&gui, th, &log, &tags)
	testing.expect(t, len(tags) == 1 && tags[0] == "systems", "chip close removes that tag")
	key(&gui, .Backspace)
	tag_input_build(&gui, th, &log, &tags)
	testing.expect_value(t, len(tags), 0)
	tag_enter(&gui, th, &log, "kept", &tags)
	bf.destroy(&gui)
	testing.expect(t, len(tags) == 1 && tags[0] == "kept", "UI cleanup keeps caller data")
	for s in tags do delete(s, alloc)
	delete(tags)
	testing.expect(t, len(track.allocation_map) == 0, "removal freed each string, nothing leaks")
}

@(test)
multi_select_controlled_keys_survive_reorder_and_hide :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	alloc := mem.tracking_allocator(&track)
	picked := make([dynamic]u64, alloc)
	gui, th, log := test_ui(t), core.dark_theme(), Form_Log{}
	o := Multi_Select{options = []string{"Alpha", "Beta", "Gamma"}, keys = []u64{101, 202, 303}, picked_keys = &picked}
	multi_select_build(&gui, th, &log, o)
	multi_click(&gui, th, &log, o, 1)
	multi_click(&gui, th, &log, o, bf.sub(1, core.Part.Item, 1))
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "click picks Beta by key")
	n := log.n
	re := Multi_Select{options = []string{"Beta", "Gamma", "Alpha"}, keys = []u64{202, 303, 101}, picked_keys = &picked}
	multi_select_build(&gui, th, &log, re)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "reorder keeps the key")
	testing.expect_value(t, log.n, n)
	multi_key(&gui, th, &log, re, .Space)
	testing.expect_value(t, len(picked), 0)
	multi_key(&gui, th, &log, re, .Space)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "keyboard toggles it back on")
	hide := Multi_Select{options = []string{"Alpha", "Gamma"}, keys = []u64{101, 303}, picked_keys = &picked}
	multi_select_build(&gui, th, &log, hide)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "hiding Beta keeps its key")
	testing.expect_value(t, shown(&gui, "1 selected"), 1)
	bf.destroy(&gui)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "UI cleanup keeps caller picks")
	delete(picked)
	testing.expect_value(t, len(track.allocation_map), 0)
}

@(test)
multi_select_field_disabled_closes_open_list :: proc(t: ^testing.T) {
	gui, th := test_ui(t), core.dark_theme()
	defer bf.destroy(&gui)
	log: Form_Log
	o := Multi_Select{options = []string{"Alpha", "Beta"}}
	item := bf.sub(1, core.Part.Item, 0)
	multi_select_build(&gui, th, &log, o)
	multi_click(&gui, th, &log, o, 1)
	testing.expect(t, has(&gui, item))
	o.style.disabled = true
	multi_select_build(&gui, th, &log, o)
	testing.expect(t, !has(&gui, item))
	o.style.disabled = false
	multi_select_build(&gui, th, &log, o)
	testing.expect(t, !has(&gui, item))
	multi_click(&gui, th, &log, o, 1)
	testing.expect(t, has(&gui, item))
	multi_select_build(&gui, th, &log, o, true)
	testing.expect(t, !has(&gui, item))
	clicks := 0
	o.style = {user = &clicks, on_click = proc(user: rawptr, _: u64) { (cast(^int)user)^ += 1 }}
	multi_select_build(&gui, th, &log, o)
	multi_click(&gui, th, &log, o, 1)
	testing.expect_value(t, clicks, 1)
	testing.expect(t, has(&gui, item))
}

@(test)
tag_input_field_adds_removes_and_closes_chips :: proc(t: ^testing.T) {
	gui, th, log := test_ui(t), core.dark_theme(), Form_Log{}
	defer bf.destroy(&gui)
	tag_input_build(&gui, th, &log)
	click(&gui, 1)
	tag_enter(&gui, th, &log, "rust")
	testing.expect(t, log.n == 1 && log.idx == 1 && shown(&gui, "rust") == 1)
	tag_enter(&gui, th, &log, "systems")
	tag_enter(&gui, th, &log, "   ")
	testing.expect(t, log.n == 2 && log.idx == 2)
	key(&gui, .Backspace)
	tag_input_build(&gui, th, &log)
	testing.expect(t, log.n == 3 && log.idx == 1 && shown(&gui, "systems") == 0 && shown(&gui, "rust") == 1)
	for word in ([]string{"alpha", "beta", "gamma"}) do tag_enter(&gui, th, &log, word)
	testing.expect_value(t, log.idx, 4)
	click(&gui, bf.sub(1, core.Part.Item, 2))
	tag_input_build(&gui, th, &log)
	testing.expect(t, log.idx == 3 && shown(&gui, "beta") == 0 && shown(&gui, "alpha") == 1 && shown(&gui, "gamma") == 1)
}

@(test)
multi_select_field_keyboard_and_click_toggles :: proc(t: ^testing.T) {
	gui, th, picks := test_ui(t), core.dark_theme(), Form_Log{}
	defer bf.destroy(&gui)
	o := Multi_Select{options = []string{"First", "Second", "Third"}}
	item := bf.sub(1, core.Part.Item, 0)
	multi_select_build(&gui, th, &picks, o)
	testing.expect_value(t, shown(&gui, "Select items"), 1)
	multi_click(&gui, th, &picks, o, 1)
	testing.expect(t, has(&gui, item))
	multi_key(&gui, th, &picks, o, .Escape)
	testing.expect(t, !has(&gui, item))
	bf.focus(&gui, 1)
	multi_key(&gui, th, &picks, o, .Space)
	testing.expect(t, has(&gui, item))
	key(&gui, .Down)
	multi_key(&gui, th, &picks, o, .Space)
	testing.expect(t, picks.n == 1 && picks.idx == 1 && shown(&gui, "1 selected") == 1)
	for id in ([]u64{item, bf.sub(1, core.Part.Item, 2)}) do multi_click(&gui, th, &picks, o, id)
	testing.expect(t, picks.n == 3 && picks.idx == 2 && shown(&gui, "3 selected") == 1)
	multi_click(&gui, th, &picks, o, item)
	testing.expect(t, shown(&gui, "2 selected") == 1 && has(&gui, item))
}
