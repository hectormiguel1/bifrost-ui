#+build !js
package commands

import bf "bifrost:."
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

// Test state for actions and the recorder. value counts value.increment, selection gates edit.bold,
// invoked and calls log the ids run, records and last are what shortcut_recorder reported.
@(private = "file") Test_State :: struct {
	value:     i32,
	selection: bool,
	is_bold:   bool,
	invoked:   [4]string,
	calls:     int,
	records:   int,
	last:      Shortcut,
}

@(private = "file") log_invoke :: proc(s: ^Test_State, id: string) {
	s.invoked[s.calls] = id
	s.calls += 1
}

@(private = "file") test_make_bold :: proc(user: rawptr) {
	s := cast(^Test_State)user
	s.is_bold = !s.is_bold
	log_invoke(s, "edit.bold")
}

@(private = "file") test_increment :: proc(user: rawptr) {
	s := cast(^Test_State)user
	s.value += 1
	log_invoke(s, "value.increment")
}

@(private = "file") test_bold_enabled :: proc(user: rawptr) -> bool { return (cast(^Test_State)user).selection }

@(private = "file") test_bold_checked :: proc(user: rawptr) -> bool { return (cast(^Test_State)user).is_bold }

@(private = "file") test_on_record :: proc(user: rawptr, shortcut: Shortcut) {
	s := cast(^Test_State)user
	s.records += 1
	s.last = shortcut
}

@(private = "file") test_commands :: proc() -> Commands {
	return {actions = make([dynamic]^Action), bindings = make([dynamic]Command_Binding)}
}

@(private = "file") free_commands :: proc(c: ^Commands) {
	delete(c.actions)
	delete(c.bindings)
}

@(private = "file") bold_action :: proc(state: ^Test_State) -> Action {
	return {
		id = "edit.bold",
		label = "Bold",
		invoke = test_make_bold,
		enabled = test_bold_enabled,
		checked = test_bold_checked,
		user = state,
	}
}

@(private = "file") MENU_BAR_ID :: u64(900)
@(private = "file") REC_ID :: u64(950)
@(private = "file") REC_OTHER_ID :: u64(951)
@(private = "file") REC_WRAP_ID :: u64(952)

// One frame of the menu bar. Returns the quad count so callers can check that it drew.
@(private = "file") menu_frame :: proc(
	gui: ^bf.UI,
	th: core.Theme,
	save, bold, ping: ^Action,
	include_file := true,
) -> int {
	page := test_page(gui)
	cmds := commands_new(gui)
	if include_file do commands_add(&cmds, save, {.S, MOD_CTRL}, .Menu)
	commands_add(&cmds, bold, {.B, MOD_CTRL}, .Menu)
	commands_add(&cmds, bold, {.B, MOD_CTRL | MOD_SHIFT}, .Editor)
	commands_add(&cmds, ping, {}, .All)
	menu_bar(page, th, MENU_BAR_ID, cmds)
	return len(bf.finish(gui))
}

// Clicks the first row of a popup.
@(private = "file") click_first_row :: proc(gui: ^bf.UI, th: core.Theme, popup: u64) {
	row := testutil.rect_of(gui, bf.sub(popup, core.Part.Row))
	testutil.click_at(gui, row.x + 20, row.y + core.row_height(th) * 0.5)
}

// One frame of the shortcut recorder. A wrapper with bubbled counts the key events it sees.
@(private = "file") recorder_frame :: proc(
	gui: ^bf.UI,
	th: core.Theme,
	sc: ^Shortcut,
	log: ^Test_State,
	bubbled: ^int = nil,
) -> int {
	page := test_page(gui)
	host := page
	if bubbled != nil {
		host = bf.div(page, {id = REC_WRAP_ID, user = bubbled, on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
			if ev.kind == .Key_Down do (cast(^int)user)^ += 1
			return false
		}})
	}
	controls.button(host, th, REC_OTHER_ID, "Other", .Outlined)
	shortcut_recorder(host, th, REC_ID, sc, test_on_record, log)
	return len(bf.finish(gui))
}

// One frame with the commands scoped at id 700 over the given focus.
@(private = "file") scope_frame :: proc(gui: ^bf.UI, commands: Commands, focus: Focus) {
	commands_scope(test_page(gui), 700, commands, focus)
	bf.finish(gui)
}

@(test)
commands_match_scopes_and_lookup_by_id :: proc(t: ^testing.T) {
	bold := Action{id = "edit.bold", label = "Bold"}
	increment := Action{id = "value.increment", label = "Increment"}
	commands := test_commands()
	defer free_commands(&commands)
	commands_add(&commands, &bold, {.B, MOD_CTRL}, .All)
	commands_add(&commands, &increment, {.K, MOD_CTRL}, .Editor)

	// An .All binding matches in every context; a scoped binding only in its own.
	cases := []struct {
		focus: Focus,
		key:   Key,
		want:  ^Action,
	}{
		{.Editor, .B, &bold},
		{.Palette, .B, &bold},
		{.Menu, .B, &bold},
		{.Editor, .S, nil},
		{.Editor, .K, &increment},
		{.Palette, .K, nil},
	}
	for c in cases {
		got := commands_match(commands, c.key, MOD_CTRL, c.focus)
		testing.expectf(t, got == c.want, "match %v in %v: got %p, want %p", c.key, c.focus, got, c.want)
	}
	testing.expect(t, commands_get(commands, "edit.bold") == &bold, "should find bold action")
	testing.expect(t, commands_get(commands, "nonexistent") == nil, "should not find nonexistent action")
}

@(test)
commands_invoke_respects_enabled_and_checked :: proc(t: ^testing.T) {
	state := Test_State{}
	bold := bold_action(&state)

	// A disabled action is not invoked and starts unchecked.
	testing.expect(t, !commands_invoke(&bold), "invoke should return false when disabled")
	testing.expect(t, state.calls == 0, "action should not be invoked when disabled")
	testing.expect(t, !bold.checked(bold.user), "bold should start unchecked")

	state.selection = true
	testing.expect(t, commands_invoke(&bold), "invoke should return true when enabled")
	testing.expect(t, state.calls == 1 && state.invoked[0] == "edit.bold", "correct action invoked")
	testing.expect(t, bold.checked(bold.user), "bold should be checked after invoke")
	commands_invoke(&bold)
	testing.expect(t, !bold.checked(bold.user), "bold should toggle back unchecked")
}

@(test)
commands_shortcut_text_and_record :: proc(t: ^testing.T) {
	tests := []struct {
		s:    Shortcut,
		want: string,
	}{
		{{}, ""},
		{{.B, MOD_CTRL}, "Ctrl+B"},
		{{.S, MOD_CTRL | MOD_SHIFT}, "Ctrl+Shift+S"},
		{{.K, MOD_CMD}, "Cmd+K"},
		{{.Enter, MOD_NONE}, "Enter"},
		{{.Space, MOD_ALT}, "Alt+Space"},
		{{.F1, MOD_CTRL | MOD_ALT}, "Ctrl+Alt+F1"},
	}
	for tc in tests {
		result := shortcut_to_string(tc.s)
		defer delete(result)
		testing.expectf(t, result == tc.want, "shortcut_to_string(%v): got %q, want %q", tc.s, result, tc.want)
	}

	// The frame-allocated string stays valid across frames.
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	for _ in 0 ..< 5 {
		_ = test_page(&gui)
		s := shortcut_to_string({.S, MOD_CTRL | MOD_SHIFT}, bf.frame_allocator(&gui))
		testing.expect_value(t, s, "Ctrl+Shift+S")
		bf.finish(&gui)
	}

	// Recording keeps the chord; Escape clears it.
	testing.expect_value(t, shortcut_record(.S, MOD_CTRL | MOD_SHIFT), Shortcut{.S, MOD_CTRL | MOD_SHIFT})
	testing.expect_value(t, shortcut_record(.Escape, MOD_NONE), Shortcut{})
}

@(test)
commands_action_to_option :: proc(t: ^testing.T) {
	state := Test_State{is_bold = true, selection = true}
	bold := Action{
		id = "edit.bold",
		label = "Bold",
		description = "Make text bold",
		category = "Edit",
		enabled = test_bold_enabled,
		checked = test_bold_checked,
		user = &state,
	}

	option := action_to_option(&bold, nil)
	testing.expect(t, option.label == "Bold", "option label should match action")
	testing.expect(t, option.description == "Make text bold", "option description should match")
	testing.expect(t, option.category == "Edit", "option category should match")
	testing.expect(t, option.checked, "option checked should reflect state")
	testing.expect(t, !option.disabled, "option should be enabled")
}

@(test)
commands_multiple_bindings :: proc(t: ^testing.T) {
	state := Test_State{}
	increment := Action{id = "value.increment", label = "Increment", invoke = test_increment, user = &state}
	commands := test_commands()
	defer free_commands(&commands)
	commands_add(&commands, &increment, {.K, MOD_CTRL}, .Editor)
	commands_add(&commands, &increment, {.Up, MOD_ALT}, .All)
	commands_add(&commands, nil, {.Z, MOD_CTRL}, .All) // a nil action registers nothing
	testing.expect_value(t, len(commands.actions), 1)
	testing.expect_value(t, len(commands.bindings), 2)

	// Both shortcuts trigger the same action.
	action1 := commands_match(commands, .K, MOD_CTRL, .Editor)
	action2 := commands_match(commands, .Up, MOD_ALT, .Editor)
	testing.expect(t, action1 == &increment && action2 == &increment, "both shortcuts should reference the same action")
}

@(test)
commands_dispatch_uses_real_scoped_key_event :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := Test_State{}
	global := Action{id = "global", label = "Global", invoke = test_increment, user = &state}
	scoped := Action{id = "scoped", label = "Scoped", invoke = test_make_bold, user = &state}
	commands := test_commands()
	defer free_commands(&commands)
	commands_add(&commands, &global, {.B, MOD_CTRL}, .All)
	commands_add(&commands, &scoped, {.B, MOD_CTRL}, .Editor)
	commands_add(&commands, &global, {.S, MOD_CTRL}, .All)
	scope_frame(&gui, commands, .Editor)

	// Non-key-down events do not dispatch.
	testing.expect(t, !commands_dispatch(commands, {kind = .Key_Up, key = .B, ctrl = true}, .Editor))
	testing.expect(t, !state.is_bold && state.value == 0)

	// The scoped binding wins over the global one on the same chord.
	bf.dispatch(&gui, {kind = .Key_Down, key = .B, ctrl = true})
	testing.expect(t, state.is_bold, "scope binding should win over global binding")
	testing.expect(t, state.value == 0, "global binding should not run when a scope binding matches")

	// A chord with no scoped binding still reaches the global one.
	bf.dispatch(&gui, {kind = .Key_Down, key = .S, ctrl = true})
	testing.expect_value(t, state.value, i32(1))
}

@(test)
commands_reject_unknown_key_before_lookup :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := Test_State{}
	unbound := Action{id = "unbound", label = "Unbound", invoke = test_increment, user = &state}
	commands := test_commands()
	defer free_commands(&commands)
	commands_add(&commands, &unbound, {}, .All)
	commands_add(&commands, &unbound, {.Unknown, MOD_CTRL}, .Editor)
	scope_frame(&gui, commands, .Editor)

	testing.expect(t, commands_match(commands, .Unknown, MOD_NONE, .Editor) == nil)
	testing.expect(t, commands_match(commands, .Unknown, MOD_CTRL, .Editor) == nil)
	testing.expect(t, !commands_dispatch(commands, {kind = .Key_Down, key = .Unknown}, .Editor))
	testing.expect(t, !commands_dispatch(commands, {kind = .Key_Down, key = .Unknown, ctrl = true}, .Editor))
	bf.dispatch(&gui, {kind = .Key_Down, key = .Unknown, ctrl = true})
	testing.expect_value(t, state.value, i32(0))
}

@(test)
commands_menu_bar_draws_labels_opens_and_dispatches :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	state := Test_State{selection = true}
	save := Action{id = "file.save", label = "Save", category = "File", invoke = test_increment, user = &state}
	bold := bold_action(&state)
	bold.category = "Edit"
	ping := Action{id = "misc.ping", label = "Ping", invoke = test_increment, user = &state}

	file_id := bf.sub(MENU_BAR_ID, "File")
	edit_id := bf.sub(MENU_BAR_ID, "Edit")
	other_id := bf.sub(MENU_BAR_ID, "Other")
	edit_popup := bf.sub(edit_id, core.Part.Menu)
	other_popup := bf.sub(other_id, core.Part.Menu)

	// Several frames check that the frame allocator leaves nothing behind.
	for _ in 0 ..< 4 do testing.expect(t, menu_frame(&gui, th, &save, &bold, &ping) > 0, "menu_bar should draw quads")

	// Trigger labels come from categories, and "Other" covers uncategorized actions.
	testing.expect_value(t, testutil.shown(&gui, "File"), 1)
	testing.expect_value(t, testutil.shown(&gui, "Edit"), 1)
	testing.expect_value(t, testutil.shown(&gui, "Other"), 1)
	testing.expect(t, !testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should start closed")

	// A click on the Edit trigger opens its popup; Bold shows once, with its shortcut.
	testutil.click(&gui, edit_id)
	testing.expect(t, menu_frame(&gui, th, &save, &bold, &ping) > 0, "open menu_bar should draw quads")
	testing.expect(t, testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should open on click")
	testing.expect_value(t, testutil.shown(&gui, "Bold"), 1) // no duplicate from multi-bind
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+B"), 1)

	// Clicking the Bold row invokes it; the next frame closes the popup and keeps the trigger label.
	click_first_row(&gui, th, edit_popup)
	testing.expect(t, state.is_bold, "clicking menu item should invoke bold")
	testing.expect(t, state.calls == 1 && state.invoked[0] == "edit.bold", "bold invoked once")
	menu_frame(&gui, th, &save, &bold, &ping)
	testing.expect(t, !testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should close after pick")
	testing.expect_value(t, testutil.shown(&gui, "Edit"), 1)

	// The Other menu holds the uncategorized action; clicking its row invokes it.
	testutil.click(&gui, other_id)
	menu_frame(&gui, th, &save, &bold, &ping)
	testing.expect(t, testutil.has(&gui, bf.sub(other_popup, core.Part.Panel)), "other popup should open on click")
	testing.expect_value(t, testutil.shown(&gui, "Ping"), 1)
	click_first_row(&gui, th, other_popup)
	testing.expect_value(t, state.value, i32(1))
	testing.expect(t, state.calls == 2 && state.invoked[1] == "value.increment", "ping invoked second")

	// The File trigger is still intact and clickable.
	menu_frame(&gui, th, &save, &bold, &ping)
	testing.expect_value(t, testutil.shown(&gui, "File"), 1)
	testutil.click(&gui, file_id)
	menu_frame(&gui, th, &save, &bold, &ping)
	file_popup := bf.sub(bf.sub(file_id, core.Part.Menu), core.Part.Panel)
	testing.expect(t, testutil.has(&gui, file_popup), "file popup should open on click")
	testing.expect_value(t, testutil.shown(&gui, "Save"), 1)
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+S"), 1)

	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	menu_frame(&gui, th, &save, &bold, &ping)

	// Removing File shifts the category order, yet Edit keeps its identity and popup.
	testutil.click(&gui, edit_id)
	menu_frame(&gui, th, &save, &bold, &ping, include_file = false)
	testing.expect(t, testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should survive removal")
	testing.expect_value(t, testutil.shown(&gui, "Bold"), 1)
}

@(test)
commands_shortcut_recorder_draws_clicks_and_records :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sc := Shortcut{.B, MOD_CTRL}
	log := Test_State{}

	// Several frames check that the frame allocator leaves nothing behind.
	for _ in 0 ..< 4 do testing.expect(t, recorder_frame(&gui, th, &sc, &log) > 0, "shortcut_recorder should draw quads")
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+B"), 1)

	// A click starts recording; Ctrl+Shift+S records that chord.
	testutil.click(&gui, REC_ID)
	recorder_frame(&gui, th, &sc, &log)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)
	bf.dispatch(&gui, {kind = .Key_Down, key = .S, ctrl = true, shift = true})
	testing.expect_value(t, sc, Shortcut{.S, MOD_CTRL | MOD_SHIFT})
	testing.expect_value(t, log.records, 1)
	testing.expect_value(t, log.last, Shortcut{.S, MOD_CTRL | MOD_SHIFT})
	recorder_frame(&gui, th, &sc, &log)
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+Shift+S"), 1)

	// A second click and Escape clear the shortcut.
	testutil.click(&gui, REC_ID)
	recorder_frame(&gui, th, &sc, &log)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	testing.expect_value(t, sc, Shortcut{})
	testing.expect_value(t, log.records, 2)
	testing.expect_value(t, log.last, Shortcut{})
	recorder_frame(&gui, th, &sc, &log)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 0)
}

@(test)
commands_shortcut_recorder_ignores_unknown_and_handles_tab :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sc := Shortcut{.B, MOD_CTRL}
	log := Test_State{}
	bubbled := 0

	recorder_frame(&gui, th, &sc, &log, &bubbled)

	// Click the recorder, then press a modifier-only Unknown key: consume it and keep recording.
	testutil.click(&gui, REC_ID)
	recorder_frame(&gui, th, &sc, &log, &bubbled)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Unknown, ctrl = true})
	testing.expect_value(t, bubbled, 0)
	testing.expect_value(t, sc, Shortcut{.B, MOD_CTRL})
	testing.expect_value(t, log.records, 0)
	recorder_frame(&gui, th, &sc, &log, &bubbled)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)

	// Tab while focused and recording records Tab and keeps focus on the recorder.
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, sc, Shortcut{.Tab, MOD_NONE})
	testing.expect_value(t, log.records, 1)
	testing.expect_value(t, log.last, Shortcut{.Tab, MOD_NONE})
	testing.expect_value(t, gui.state.focused, REC_ID)

	// Tab while idle traverses focus normally instead of recording.
	recorder_frame(&gui, th, &sc, &log, &bubbled)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, gui.state.focused, REC_OTHER_ID)
	testing.expect_value(t, log.records, 1)

	// Clicking away cancels recording, so the Tab that enters focus does not record.
	testutil.click(&gui, REC_ID)
	recorder_frame(&gui, th, &sc, &log, &bubbled)
	testutil.click(&gui, REC_OTHER_ID)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, gui.state.focused, REC_ID)
	testing.expect_value(t, sc, Shortcut{.Tab, MOD_NONE})
	testing.expect_value(t, log.records, 1)

	// Rebuilding after focus loss clears the recording label as well.
	testutil.click(&gui, REC_ID)
	recorder_frame(&gui, th, &sc, &log, &bubbled)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)
	testutil.click(&gui, REC_OTHER_ID)
	recorder_frame(&gui, th, &sc, &log, &bubbled)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 0)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, gui.state.focused, REC_ID)
	testing.expect_value(t, log.records, 1)
}

@(test)
commands_validate_reports_conflicts :: proc(t: ^testing.T) {
	// Distinct actions may not share an ID. Indices address Commands.actions, earlier entry first.
	ids := test_commands()
	defer free_commands(&ids)
	bold := Action{id = "edit.bold", label = "Bold"}
	twin := Action{id = "edit.bold", label = "Other bold"}
	unnamed := Action{label = "No id"}
	append(&ids.actions, &bold)
	append(&ids.actions, &twin)
	testing.expect_value(t, commands_validate(ids), Conflict{.Duplicate_ID, 0, 1})
	twin.id = "edit.italic"
	testing.expect_value(t, commands_validate(ids), Conflict{})

	// An action without an ID is the first conflict after its registration.
	append(&ids.actions, &unnamed)
	testing.expect_value(t, commands_validate(ids), Conflict{.Missing_ID, 2, -1})

	// The same action pointer twice is one action, not a duplicate.
	unnamed.id = "edit.plain"
	append(&ids.actions, &bold)
	testing.expect_value(t, commands_validate(ids), Conflict{})

	// One key and modifier set per scope. Indices address Commands.bindings, earlier entry first.
	keys := test_commands()
	defer free_commands(&keys)
	italic := Action{id = "edit.italic", label = "Italic"}
	commands_add(&keys, &bold, {.B, MOD_CTRL}, .Editor)
	commands_add(&keys, &italic, {.B, MOD_CTRL}, .Editor)
	testing.expect_value(t, commands_validate(keys), Conflict{.Duplicate_Binding, 0, 1})

	// Other modifiers, keys and scopes are separate bindings.
	keys.bindings[1].shortcut = {.B, MOD_CTRL | MOD_SHIFT}
	commands_add(&keys, &italic, {.I, MOD_CTRL}, .Editor)
	commands_add(&keys, &italic, {.B, MOD_CTRL}, .Menu)
	testing.expect_value(t, commands_validate(keys), Conflict{})

	// Unbound bindings are not keyboard shortcuts.
	commands_add(&keys, &bold, {}, .Editor)
	commands_add(&keys, &italic, {}, .Editor)
	testing.expect_value(t, commands_validate(keys), Conflict{})

	// One chord may have a global binding and one per scope. The scope wins its chord.
	override := test_commands()
	defer free_commands(&override)
	global := Action{id = "global.bold", label = "Bold"}
	scoped := Action{id = "editor.bold", label = "Bold"}
	commands_add(&override, &scoped, {.B, MOD_CTRL}, .Editor)
	commands_add(&override, &global, {.B, MOD_CTRL}, .All)
	testing.expect_value(t, commands_validate(override), Conflict{})
	testing.expect(t, commands_match(override, .B, MOD_CTRL, .Editor) == &scoped)
	testing.expect(t, commands_match(override, .B, MOD_CTRL, .Palette) == &global)
}

@(test)
commands_disabled_action_does_not_fire :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := Test_State{}
	bold := Action{id = "edit.bold", label = "Bold", invoke = test_increment, enabled = test_bold_enabled, user = &state}
	commands := test_commands()
	defer free_commands(&commands)
	commands_add(&commands, &bold, {.B, MOD_CTRL}, .All)

	// A disabled action owns its chord, yet no key event or direct invoke runs it.
	scope_frame(&gui, commands, .Editor)
	ctrl_b := bf.Event{kind = .Key_Down, key = .B, ctrl = true}
	bf.dispatch(&gui, ctrl_b)
	testing.expect(t, commands_dispatch(commands, ctrl_b, .Editor))
	testing.expect(t, !commands_invoke(&bold))
	testing.expect_value(t, state.value, i32(0))

	// Enabling the action lets each path run it exactly once per call.
	state.selection = true
	bf.dispatch(&gui, ctrl_b)
	testing.expect_value(t, state.value, i32(1))
	testing.expect(t, commands_dispatch(commands, ctrl_b, .Editor))
	testing.expect_value(t, state.value, i32(2))
	testing.expect(t, commands_invoke(&bold))
	testing.expect_value(t, state.value, i32(3))
}

@(test)
commands_disabled_scope_chord_blocks_outer_global :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	global_state := Test_State{selection = true}
	scoped_state := Test_State{}
	global := Action{id = "global.bold", label = "Global", invoke = test_increment, enabled = test_bold_enabled}
	global.user = &global_state
	scoped := Action{id = "editor.bold", label = "Scoped", invoke = test_increment, enabled = test_bold_enabled}
	scoped.user = &scoped_state
	fallback := Action{id = "global.save", label = "Save", invoke = test_increment, enabled = test_bold_enabled}
	fallback.user = &global_state

	outer := test_commands()
	defer free_commands(&outer)
	inner := test_commands()
	defer free_commands(&inner)
	commands_add(&outer, &global, {.B, MOD_CTRL}, .All)
	commands_add(&outer, &fallback, {.S, MOD_CTRL}, .All)
	commands_add(&inner, &scoped, {.B, MOD_CTRL}, .Editor)

	page := test_page(&gui)
	outer_el := commands_scope(page, 700, outer, .All)
	commands_scope(outer_el, 701, inner, .Editor)
	bf.finish(&gui)

	// A disabled matching inner chord consumes Ctrl+B, so the outer global does not fire.
	bf.dispatch(&gui, {kind = .Key_Down, key = .B, ctrl = true})
	testing.expect_value(t, scoped_state.value, i32(0))
	testing.expect_value(t, global_state.value, i32(0))

	// An unmatched chord still bubbles to the outer global scope.
	bf.dispatch(&gui, {kind = .Key_Down, key = .S, ctrl = true})
	testing.expect_value(t, global_state.value, i32(1))

	// Enabling the inner chord invokes only the scoped action.
	scoped_state.selection = true
	bf.dispatch(&gui, {kind = .Key_Down, key = .B, ctrl = true})
	testing.expect_value(t, scoped_state.value, i32(1))
	testing.expect_value(t, global_state.value, i32(1))
}
