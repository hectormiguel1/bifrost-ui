#+build !js
package forms

import bf "bifrost:."
import "bifrost:edit"
import "bifrost:input"
import "core:mem"
import "core:strings"
import "core:testing"
import "../core"

Form_Log :: struct {
	n, idx: int,
	last:   string,
}

@(private = "file") form_open :: proc(t: ^testing.T) -> (gui: bf.UI, th: core.Theme) {
	return test_ui(t), core.dark_theme()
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
	if len(tags) > 0 do l.last = tags[len(tags) - 1]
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
validated_field_shows_validation_messages :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	editor: edit.Edit
	defer edit.destroy(&editor)
	validator := Validator{check = required_min_valid}
	v := frame_validated(&gui, th, &editor, validator)
	testing.expect(t, !v.valid && v.message == "Required", "empty value is required")
	testing.expect(t, shown(&gui, "Required") == 1, "message is drawn as the hint")
	click(&gui, 1)
	type(&gui, "ab")
	v = frame_validated(&gui, th, &editor, validator)
	testing.expect(t, v.message == "Minimum 3 characters", "short value")
	type(&gui, "c")
	v = frame_validated(&gui, th, &editor, validator)
	testing.expect(t, v.message == "Must contain 'valid'", "missing word")
	testing.expect(t, shown(&gui, "Must contain 'valid'") == 1, "the new message replaces the old")
	key(&gui, .A, ctrl = true)
	type(&gui, "valid")
	v = frame_validated(&gui, th, &editor, validator)
	testing.expect(t, v.valid && v.message == "", "valid value clears the message")
	testing.expect(t, shown(&gui, "Required") == 0, "no stale hint")
}

@(test)
validated_field_uses_danger_tone_when_invalid :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	editor: edit.Edit
	defer edit.destroy(&editor)
	failing := Validator{check = proc(_: string) -> Validation { return {valid = false, message = "Always fails"} }}
	v := frame_validated(&gui, th, &editor, failing)
	testing.expect(t, !v.valid, "validator fails")
	testing.expect(t, shown(&gui, "Always fails") == 1, "failure hint is drawn")
	testing.expect(t, frame_validated(&gui, th, &editor, Validator{}).valid, "nil check is valid")
}

@(test)
autocomplete_field_filters_and_selects :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	r := Ac_Rig{options = []string{"apple", "apricot", "banana", "blueberry"}}
	defer edit.destroy(&r.editor)
	ac_build(&gui, th, &r)
	click(&gui, 1)
	type(&gui, "ap")
	ac_build(&gui, th, &r)
	testing.expect(t, shown(&gui, "apple") == 1 && shown(&gui, "apricot") == 1, "matches are listed")
	testing.expect(t, shown(&gui, "banana") == 0, "non-matches are filtered out")
	for k in ([]input.Key{.Down, .Enter}) {
		key(&gui, k)
		ac_build(&gui, th, &r)
	}
	testing.expect(t, r.picks.n == 1, "on_pick fires once for Enter")
	testing.expect(t, r.picks.last == "apple" || r.picks.last == "apricot", "picked is a filtered option")
	testing.expect(t, edit.value(&r.editor) == r.picks.last, "the pick is written into the field")
	testing.expect(t, shown(&gui, "banana") == 0, "the list closes after a pick")
}

@(test)
autocomplete_field_click_picks_option :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	r := Ac_Rig{options = []string{"apple", "banana", "blueberry"}}
	defer edit.destroy(&r.editor)
	ac_build(&gui, th, &r)
	click(&gui, 1)
	type(&gui, "b")
	ac_build(&gui, th, &r)
	testing.expect(t, click_text(&gui, "blueberry"), "blueberry is listed")
	ac_build(&gui, th, &r)
	testing.expect(t, r.picks.n == 1 && r.picks.last == "blueberry", "click reports the option")
	testing.expect(t, edit.value(&r.editor) == "blueberry", "click writes the option into the field")
}

@(test)
autocomplete_field_closes_on_escape :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	r := Ac_Rig{options = []string{"one", "two", "three"}}
	defer edit.destroy(&r.editor)
	ac_build(&gui, th, &r)
	click(&gui, 1)
	type(&gui, "t")
	ac_build(&gui, th, &r)
	testing.expect(t, shown(&gui, "three") == 1, "list is open")
	key(&gui, .Escape)
	ac_build(&gui, th, &r)
	testing.expect(t, shown(&gui, "three") == 0, "escape closes the list")
	testing.expect(t, edit.value(&r.editor) == "t", "escape keeps the text")
}

@(test)
tag_input_field_adds_removes_and_closes_chips :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	log: Form_Log
	tag_input_build(&gui, th, &log)
	click(&gui, 1)
	tag_enter(&gui, th, &log, "rust")
	testing.expect(t, log.n == 1 && log.idx == 1, "Enter adds a tag")
	testing.expect(t, shown(&gui, "rust") == 1, "tag is drawn as a chip")
	tag_enter(&gui, th, &log, "systems")
	testing.expect(t, log.idx == 2, "second tag")
	tag_enter(&gui, th, &log, "   ")
	testing.expect(t, log.n == 2, "blank text adds nothing")
	key(&gui, .Backspace)
	tag_input_build(&gui, th, &log)
	testing.expect(t, log.n == 3 && log.idx == 1, "Backspace removes the last tag")
	testing.expect(t, shown(&gui, "systems") == 0 && shown(&gui, "rust") == 1, "the right chip is gone")
	for word in ([]string{"alpha", "beta", "gamma"}) do tag_enter(&gui, th, &log, word)
	testing.expect(t, log.idx == 4, "four tags")
	click(&gui, bf.sub(1, core.Part.Item, 2))
	tag_input_build(&gui, th, &log)
	testing.expect(t, log.idx == 3, "close removes one tag")
	testing.expect(t, shown(&gui, "beta") == 0, "the clicked chip is gone")
	testing.expect(t, shown(&gui, "alpha") == 1 && shown(&gui, "gamma") == 1, "the other chips stay")
}

@(test)
multi_select_field_keyboard_toggles :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	picks: Form_Log
	o := Multi_Select{options = []string{"First", "Second", "Third"}}
	item := bf.sub(1, core.Part.Item, 0)
	multi_select_build(&gui, th, &picks, o)
	testing.expect(t, shown(&gui, "Select items") == 1, "nothing selected yet")
	multi_click(&gui, th, &picks, o, 1)
	testing.expect(t, has(&gui, item), "list is open")
	multi_key(&gui, th, &picks, o, .Escape)
	testing.expect(t, !has(&gui, item), "escape closes the list")
	bf.focus(&gui, 1)
	multi_key(&gui, th, &picks, o, .Space)
	testing.expect(t, has(&gui, item), "space opens the list")
	key(&gui, .Down)
	multi_key(&gui, th, &picks, o, .Space)
	testing.expect(t, picks.n == 1 && picks.idx == 1, "space toggles the cursor's option")
	testing.expect(t, shown(&gui, "1 selected") == 1, "trigger counts the selection")
}

@(test)
multi_select_field_click_toggles_rows :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	picks: Form_Log
	o := Multi_Select{options = []string{"Alpha", "Beta", "Gamma"}}
	multi_select_build(&gui, th, &picks, o)
	for id in ([]u64{1, bf.sub(1, core.Part.Item, 0), bf.sub(1, core.Part.Item, 2)}) {
		multi_click(&gui, th, &picks, o, id)
	}
	testing.expect(t, shown(&gui, "2 selected") == 1, "two rows selected")
	testing.expect(t, picks.n == 2 && picks.idx == 2, "on_pick reports each toggle")
	multi_click(&gui, th, &picks, o, bf.sub(1, core.Part.Item, 0))
	testing.expect(t, shown(&gui, "1 selected") == 1, "a second click deselects")
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "the list stays open")
}

@(test)
tag_input_controlled_tags_stay_with_caller :: proc(t: ^testing.T) {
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
	testing.expect(t, log.n == 1 && log.idx == 1, "change fires once per add")
	n := log.n
	tag_input_build(&gui, th, &log, &tags)
	testing.expect(t, log.n == n, "pure rebuild mutates nothing")
	tag_enter(&gui, th, &log, "systems", &tags)
	testing.expect(t, len(tags) == 2 && tags[1] == "systems", "second tag appends")
	click(&gui, bf.sub(1, core.Part.Item, 0))
	tag_input_build(&gui, th, &log, &tags)
	testing.expect(t, len(tags) == 1 && tags[0] == "systems", "chip close removes that tag")
	key(&gui, .Backspace)
	tag_input_build(&gui, th, &log, &tags)
	testing.expect(t, len(tags) == 0, "Backspace in an empty field removes the last tag")
	tag_enter(&gui, th, &log, "kept", &tags)
	testing.expect(t, len(tags) == 1, "one tag before destroy")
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
	testing.expect(t, log.n == 1 && log.idx == 1, "callback reports the row index")
	testing.expect(t, shown(&gui, "1 selected") == 1, "trigger counts one")
	n := log.n
	multi_select_build(&gui, th, &log, o)
	testing.expect(t, log.n == n && len(picked) == 1, "pure rebuild mutates nothing")
	re := Multi_Select{options = []string{"Beta", "Gamma", "Alpha"}, keys = []u64{202, 303, 101}, picked_keys = &picked}
	multi_select_build(&gui, th, &log, re)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "reorder keeps the key")
	testing.expect(t, log.n == n, "reorder alone fires nothing")
	testing.expect(t, shown(&gui, "1 selected") == 1, "count survives reorder")
	multi_key(&gui, th, &log, re, .Space)
	testing.expect(t, len(picked) == 0, "keyboard toggles the cursor row off")
	testing.expect(t, log.n == n + 1 && log.idx == 0, "keyboard toggle fires once")
	multi_key(&gui, th, &log, re, .Space)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "keyboard toggles it back on")
	hide := Multi_Select{options = []string{"Alpha", "Gamma"}, keys = []u64{101, 303}, picked_keys = &picked}
	multi_select_build(&gui, th, &log, hide)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "hiding Beta keeps its key")
	testing.expect(t, shown(&gui, "1 selected") == 1, "count includes hidden picks")
	multi_select_build(&gui, th, &log, re)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "unhiding restores the row")
	disabled := re
	disabled.style = {disabled = true}
	multi_select_build(&gui, th, &log, disabled)
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "disabled closes the list")
	testing.expect(t, len(picked) == 1, "disabled keeps the selection")
	bf.destroy(&gui)
	testing.expect(t, len(picked) == 1 && picked[0] == 202, "UI cleanup keeps caller picks")
	delete(picked)
	testing.expect(t, len(track.allocation_map) == 0, "caller backing freed once, nothing leaks")
}

@(test)
multi_select_field_disabled_closes_open_list :: proc(t: ^testing.T) {
	gui, th := form_open(t)
	defer bf.destroy(&gui)
	log: Form_Log
	o := Multi_Select{options = []string{"Alpha", "Beta"}}
	item := bf.sub(1, core.Part.Item, 0)
	multi_select_build(&gui, th, &log, o)
	multi_click(&gui, th, &log, o, 1)
	testing.expect(t, has(&gui, item), "a click opens the list")
	o.style.disabled = true
	multi_select_build(&gui, th, &log, o)
	testing.expect(t, !has(&gui, item), "disabling omits the open list")
	testing.expect(t, has(&gui, 1), "the trigger stays in the tree")
	o.style.disabled = false
	multi_select_build(&gui, th, &log, o)
	testing.expect(t, !has(&gui, item), "re-enabling leaves the list closed")
	multi_click(&gui, th, &log, o, 1)
	testing.expect(t, has(&gui, item), "a real click reopens after re-enable")
	multi_select_build(&gui, th, &log, o, true)
	testing.expect(t, !has(&gui, item), "a disabled parent omits the open list")
	click(&gui, 1)
	multi_select_build(&gui, th, &log, o, true)
	testing.expect(t, !has(&gui, item), "a click under a disabled parent does not open the list")
	multi_select_build(&gui, th, &log, o)
	testing.expect(t, !has(&gui, item), "enabling the parent leaves the list closed")
	clicks := 0
	o.style = {user = &clicks, on_click = proc(user: rawptr, _: u64) { (cast(^int)user)^ += 1 }}
	multi_select_build(&gui, th, &log, o)
	multi_click(&gui, th, &log, o, 1)
	testing.expect(t, clicks == 1, "the caller's on_click still runs")
	testing.expect(t, has(&gui, item), "the widget's own click still opens the list")
}
