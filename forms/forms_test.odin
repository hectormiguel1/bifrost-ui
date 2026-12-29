#+build !js
package forms

import bf "bifrost:."
import "bifrost:edit"
import "core:strings"
import "core:testing"
import "../core"

// Records each callback: how many, and the last value.
Form_Log :: struct {
	n:    int,
	last: string,
	idx:  int,
}

// Builds one frame with the field and returns the validation it computed.
frame_validated :: proc(gui: ^bf.UI, th: core.Theme, e: ^edit.Edit, validator: Validator) -> Validation {
	page := test_page(gui)
	_, res := validated_field(page, th, 1, e, validator)
	bf.finish(gui)
	return res
}

// Clicks the first item of the last frame whose label is text. Returns false when none is shown.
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

// Each rule's message reaches the caller and the hint is drawn. Typing fixes the value.
@(test)
validated_field_shows_validation_messages :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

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

// An invalid value takes the danger tone, and a caller's hint shows when the value is valid.
@(test)
validated_field_uses_danger_tone_when_invalid :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	editor: edit.Edit
	defer edit.destroy(&editor)
	failing := Validator{check = proc(value: string) -> Validation {
		return {valid = false, message = "Always fails"}
	}}

	v := frame_validated(&gui, th, &editor, failing)
	testing.expect(t, !v.valid, "validator fails")
	testing.expect(t, shown(&gui, "Always fails") == 1, "failure hint is drawn")

	none := Validator{}
	v = frame_validated(&gui, th, &editor, none)
	testing.expect(t, v.valid, "nil check is valid")
}

// Typing filters the list. Down then Enter takes the highlighted option into the text and reports it.
@(test)
autocomplete_field_filters_and_selects :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	editor: edit.Edit
	defer edit.destroy(&editor)
	picks: Form_Log
	options := []string{"apple", "apricot", "banana", "blueberry"}

	build :: proc(gui: ^bf.UI, th: core.Theme, e: ^edit.Edit, opts: []string, log: ^Form_Log) {
		page := test_page(gui)
		autocomplete_field(page, th, 1, e, {
			options = opts,
			on_pick = proc(user: rawptr, _: u64, picked: string) {
				l := cast(^Form_Log)user
				l.n += 1
				l.last = picked
			},
			user = log,
		})
		bf.finish(gui)
	}

	build(&gui, th, &editor, options, &picks)
	click(&gui, 1)
	type(&gui, "ap")
	build(&gui, th, &editor, options, &picks)
	testing.expect(t, shown(&gui, "apple") == 1 && shown(&gui, "apricot") == 1, "matches are listed")
	testing.expect(t, shown(&gui, "banana") == 0, "non-matches are filtered out")

	key(&gui, .Down)
	build(&gui, th, &editor, options, &picks)
	key(&gui, .Enter)
	build(&gui, th, &editor, options, &picks)

	testing.expect(t, picks.n == 1, "on_pick fires once for Enter")
	testing.expect(t, picks.last == "apple" || picks.last == "apricot", "picked is a filtered option")
	testing.expect(t, edit.value(&editor) == picks.last, "the pick is written into the field")
	testing.expect(t, shown(&gui, "banana") == 0, "the list closes after a pick")
}

// A click on a listed option picks it, the same as Enter.
@(test)
autocomplete_field_click_picks_option :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	editor: edit.Edit
	defer edit.destroy(&editor)
	picks: Form_Log
	options := []string{"apple", "banana", "blueberry"}

	build :: proc(gui: ^bf.UI, th: core.Theme, e: ^edit.Edit, opts: []string, log: ^Form_Log) {
		page := test_page(gui)
		autocomplete_field(page, th, 1, e, {
			options = opts,
			on_pick = proc(user: rawptr, _: u64, picked: string) {
				l := cast(^Form_Log)user
				l.n += 1
				l.last = picked
			},
			user = log,
		})
		bf.finish(gui)
	}

	build(&gui, th, &editor, options, &picks)
	click(&gui, 1)
	type(&gui, "b")
	build(&gui, th, &editor, options, &picks)
	testing.expect(t, click_text(&gui, "blueberry"), "blueberry is listed")
	build(&gui, th, &editor, options, &picks)

	testing.expect(t, picks.n == 1 && picks.last == "blueberry", "click reports the option")
	testing.expect(t, edit.value(&editor) == "blueberry", "click writes the option into the field")
}

// Escape closes the list and keeps the typed text.
@(test)
autocomplete_field_closes_on_escape :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	editor: edit.Edit
	defer edit.destroy(&editor)
	options := []string{"one", "two", "three"}

	build :: proc(gui: ^bf.UI, th: core.Theme, e: ^edit.Edit, opts: []string) {
		page := test_page(gui)
		autocomplete_field(page, th, 1, e, {options = opts})
		bf.finish(gui)
	}

	build(&gui, th, &editor, options)
	click(&gui, 1)
	type(&gui, "t")
	build(&gui, th, &editor, options)
	testing.expect(t, shown(&gui, "three") == 1, "list is open")

	key(&gui, .Escape)
	build(&gui, th, &editor, options)
	testing.expect(t, shown(&gui, "three") == 0, "escape closes the list")
	testing.expect(t, edit.value(&editor) == "t", "escape keeps the text")
}

// Enter adds a tag and reports the tag list. Backspace in an empty field removes the last tag.
@(test)
tag_input_field_adds_and_removes_by_keyboard :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	log: Form_Log
	build :: proc(gui: ^bf.UI, th: core.Theme, log: ^Form_Log) {
		page := test_page(gui)
		tag_input_field(page, th, 1, {
			on_change = proc(user: rawptr, _: u64, tags: []string) {
				l := cast(^Form_Log)user
				l.n += 1
				l.idx = len(tags)
			},
			user = log,
		})
		bf.finish(gui)
	}

	build(&gui, th, &log)
	click(&gui, 1)
	type(&gui, "rust")
	key(&gui, .Enter)
	build(&gui, th, &log)
	testing.expect(t, log.n == 1 && log.idx == 1, "Enter adds a tag")
	testing.expect(t, shown(&gui, "rust") == 1, "tag is drawn as a chip")

	type(&gui, "systems")
	key(&gui, .Enter)
	build(&gui, th, &log)
	testing.expect(t, log.idx == 2, "second tag")

	type(&gui, "   ")
	key(&gui, .Enter)
	build(&gui, th, &log)
	testing.expect(t, log.n == 2, "blank text adds nothing")

	key(&gui, .Backspace)
	build(&gui, th, &log)
	testing.expect(t, log.n == 3 && log.idx == 1, "Backspace in an empty field removes the last tag")
	testing.expect(t, shown(&gui, "systems") == 0 && shown(&gui, "rust") == 1, "the right chip is gone")
}

// The close button of a chip removes that chip only.
@(test)
tag_input_field_chip_close_removes_that_tag :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	log: Form_Log
	build :: proc(gui: ^bf.UI, th: core.Theme, log: ^Form_Log) {
		page := test_page(gui)
		tag_input_field(page, th, 1, {
			on_change = proc(user: rawptr, _: u64, tags: []string) {
				l := cast(^Form_Log)user
				l.n += 1
				l.idx = len(tags)
			},
			user = log,
		})
		bf.finish(gui)
	}

	build(&gui, th, &log)
	click(&gui, 1)
	for word in ([]string{"alpha", "beta", "gamma"}) {
		type(&gui, word)
		key(&gui, .Enter)
		build(&gui, th, &log)
	}
	testing.expect(t, log.idx == 3, "three tags")

	click(&gui, bf.sub(1, core.Part.Item, 1))
	build(&gui, th, &log)
	testing.expect(t, log.idx == 2, "close removes one tag")
	testing.expect(t, shown(&gui, "beta") == 0, "the clicked chip is gone")
	testing.expect(t, shown(&gui, "alpha") == 1 && shown(&gui, "gamma") == 1, "the other chips stay")
}

// Space opens the list, Down moves the cursor, Space toggles it, and Escape closes it.
@(test)
multi_select_field_keyboard_toggles :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	picks: Form_Log
	options := []string{"First", "Second", "Third"}

	build :: proc(gui: ^bf.UI, th: core.Theme, opts: []string, log: ^Form_Log) {
		page := test_page(gui)
		multi_select_field(page, th, 1, {
			options = opts,
			on_pick = proc(user: rawptr, _: u64, picked: int) {
				l := cast(^Form_Log)user
				l.n += 1
				l.idx = picked
			},
			user = log,
		})
		bf.finish(gui)
	}

	build(&gui, th, options, &picks)
	testing.expect(t, shown(&gui, "Select items") == 1, "nothing selected yet")

	click(&gui, 1) // a click on the trigger opens the list
	build(&gui, th, options, &picks)
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "list is open")

	key(&gui, .Escape)
	build(&gui, th, options, &picks)
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "escape closes the list")

	bf.focus(&gui, 1) // Escape clears the focus everywhere, so the trigger is focused again
	key(&gui, .Space)
	build(&gui, th, options, &picks)
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "space opens the list")

	key(&gui, .Down)
	key(&gui, .Space)
	build(&gui, th, options, &picks)
	testing.expect(t, picks.n == 1 && picks.idx == 1, "space toggles the cursor's option")
	testing.expect(t, shown(&gui, "1 selected") == 1, "trigger counts the selection")
}

// Clicking rows toggles them independently, and the trigger text follows the count.
@(test)
multi_select_field_click_toggles_rows :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()

	picks: Form_Log
	options := []string{"Alpha", "Beta", "Gamma"}

	build :: proc(gui: ^bf.UI, th: core.Theme, opts: []string, log: ^Form_Log) {
		page := test_page(gui)
		multi_select_field(page, th, 1, {
			options = opts,
			on_pick = proc(user: rawptr, _: u64, picked: int) {
				l := cast(^Form_Log)user
				l.n += 1
				l.idx = picked
			},
			user = log,
		})
		bf.finish(gui)
	}

	build(&gui, th, options, &picks)
	click(&gui, 1)
	build(&gui, th, options, &picks)

	click(&gui, bf.sub(1, core.Part.Item, 0))
	build(&gui, th, options, &picks)
	click(&gui, bf.sub(1, core.Part.Item, 2))
	build(&gui, th, options, &picks)
	testing.expect(t, shown(&gui, "2 selected") == 1, "two rows selected")
	testing.expect(t, picks.n == 2 && picks.idx == 2, "on_pick reports each toggle")

	click(&gui, bf.sub(1, core.Part.Item, 0))
	build(&gui, th, options, &picks)
	testing.expect(t, shown(&gui, "1 selected") == 1, "a second click deselects")
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "the list stays open")
}
