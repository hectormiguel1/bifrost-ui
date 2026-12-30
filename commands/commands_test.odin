#+build !js
package commands

import bf "bifrost:."
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

// Local test state for action execution (never shared across parallel tests).
@(private = "file") Test_State :: struct {
	value:     i32,
	selection: bool,
	is_bold:   bool,
	invoked:   [dynamic]string, // log of action ids invoked
}

@(private = "file") Record_Log :: struct {
	n:    int,
	last: Shortcut,
}

@(private = "file") test_make_bold :: proc(user: rawptr) {
	s := cast(^Test_State)user
	s.is_bold = !s.is_bold
	append(&s.invoked, "edit.bold")
}

@(private = "file") test_bold_enabled :: proc(user: rawptr) -> bool {
	s := cast(^Test_State)user
	return s.selection
}

@(private = "file") test_bold_checked :: proc(user: rawptr) -> bool {
	s := cast(^Test_State)user
	return s.is_bold
}

@(private = "file") test_increment :: proc(user: rawptr) {
	s := cast(^Test_State)user
	s.value += 1
	append(&s.invoked, "value.increment")
}

@(private = "file") test_on_record :: proc(user: rawptr, shortcut: Shortcut) {
	log := cast(^Record_Log)user
	log.n += 1
	log.last = shortcut
}

@(private = "file") test_state :: proc() -> Test_State {
	return {invoked = make([dynamic]string)}
}

@(private = "file") test_commands :: proc() -> Commands {
	return {
		actions = make([dynamic]^Action),
		bindings = make([dynamic]Command_Binding),
	}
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

@(private = "file") increment_action :: proc(state: ^Test_State) -> Action {
	return {
		id = "value.increment",
		label = "Increment",
		invoke = test_increment,
		user = state,
	}
}

@(private = "file") MENU_BAR_ID :: u64(900)
@(private = "file") REC_ID :: u64(950)
@(private = "file") REC_OTHER_ID :: u64(951)
@(private = "file") REC_WRAP_ID :: u64(952)

@(private = "file") menu_bar_build :: proc(gui: ^bf.UI, th: core.Theme, save, bold, ping: ^Action, include_file := true) {
	page := test_page(gui)
	cmds := commands_new(gui)
	if include_file do commands_add(&cmds, save, {.S, MOD_CTRL}, .Menu)
	commands_add(&cmds, bold, {.B, MOD_CTRL}, .Menu)
	commands_add(&cmds, bold, {.B, MOD_CTRL | MOD_SHIFT}, .Editor)
	commands_add(&cmds, ping, {}, .All)
	menu_bar(page, th, MENU_BAR_ID, cmds)
}

@(private = "file") recorder_build :: proc(gui: ^bf.UI, th: core.Theme, sc: ^Shortcut, log: ^Record_Log, bubbled: ^int = nil) {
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
}

@(test)
commands_match_shortcut_all_context :: proc(t: ^testing.T) {
	state := test_state()
	defer delete(state.invoked)

	bold := bold_action(&state)
	bold.description = "Make text bold"
	bold.category = "Edit"

	commands := test_commands()
	defer delete(commands.actions)
	defer delete(commands.bindings)

	commands_add(&commands, &bold, {.B, MOD_CTRL}, .All)

	// Match in Editor context
	action := commands_match(commands, .B, MOD_CTRL, .Editor)
	testing.expect(t, action != nil, "should match Ctrl+B in Editor context")
	testing.expect(t, action.id == "edit.bold", "matched action should be bold")

	// Match in Palette context
	action = commands_match(commands, .B, MOD_CTRL, .Palette)
	testing.expect(t, action != nil, "should match Ctrl+B in Palette context")

	// Match in Menu context
	action = commands_match(commands, .B, MOD_CTRL, .Menu)
	testing.expect(t, action != nil, "should match Ctrl+B in Menu context")

	// No match for different shortcut
	action = commands_match(commands, .S, MOD_CTRL, .Editor)
	testing.expect(t, action == nil, "should not match Ctrl+S")
}

@(test)
commands_match_shortcut_specific_context :: proc(t: ^testing.T) {
	state := test_state()
	defer delete(state.invoked)

	increment := increment_action(&state)

	commands := test_commands()
	defer delete(commands.actions)
	defer delete(commands.bindings)

	// Register shortcut for Editor context only
	commands_add(&commands, &increment, {.K, MOD_CTRL}, .Editor)

	// Match in Editor context
	action := commands_match(commands, .K, MOD_CTRL, .Editor)
	testing.expect(t, action != nil, "should match Ctrl+K in Editor context")

	// No match in Palette context
	action = commands_match(commands, .K, MOD_CTRL, .Palette)
	testing.expect(t, action == nil, "should not match Ctrl+K in Palette context")
}

@(test)
commands_invoke_enabled_check :: proc(t: ^testing.T) {
	state := test_state()
	defer delete(state.invoked)

	bold := bold_action(&state)

	// Bold should be disabled (no selection)
	ok := commands_invoke(&bold)
	testing.expect(t, !ok, "invoke should return false when disabled")
	testing.expect(t, len(state.invoked) == 0, "action should not be invoked when disabled")

	// Enable selection
	state.selection = true

	// Now bold should work
	ok = commands_invoke(&bold)
	testing.expect(t, ok, "invoke should return true when enabled")
	testing.expect(t, len(state.invoked) == 1, "action should be invoked once")
	testing.expect(t, state.invoked[0] == "edit.bold", "correct action invoked")
	testing.expect(t, state.is_bold == true, "bold state should toggle")
}

@(test)
commands_checked_state :: proc(t: ^testing.T) {
	state := test_state()
	state.selection = true
	defer delete(state.invoked)

	bold := bold_action(&state)

	testing.expect(t, !bold.checked(bold.user), "bold should start unchecked")

	commands_invoke(&bold)
	testing.expect(t, bold.checked(bold.user), "bold should be checked after invoke")

	commands_invoke(&bold)
	testing.expect(t, !bold.checked(bold.user), "bold should toggle back unchecked")
}

@(test)
commands_get_by_id :: proc(t: ^testing.T) {
	commands := test_commands()
	defer delete(commands.actions)
	defer delete(commands.bindings)

	bold := Action{id = "edit.bold", label = "Bold"}
	save := Action{id = "file.save", label = "Save"}

	append(&commands.actions, &bold)
	append(&commands.actions, &save)

	found := commands_get(commands, "edit.bold")
	testing.expect(t, found != nil && found.id == "edit.bold", "should find bold action")

	found = commands_get(commands, "file.save")
	testing.expect(t, found != nil && found.id == "file.save", "should find save action")

	found = commands_get(commands, "nonexistent")
	testing.expect(t, found == nil, "should not find nonexistent action")
}

@(test)
commands_shortcut_to_string :: proc(t: ^testing.T) {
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

	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	for _ in 0 ..< 5 {
		_ = test_page(&gui)
		s := shortcut_to_string({.S, MOD_CTRL | MOD_SHIFT}, bf.frame_allocator(&gui))
		testing.expect_value(t, s, "Ctrl+Shift+S")
		bf.finish(&gui)
	}
}

@(test)
commands_action_to_option :: proc(t: ^testing.T) {
	state := test_state()
	state.is_bold = true
	state.selection = true
	defer delete(state.invoked)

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
	testing.expect(t, option.checked == true, "option checked should reflect state")
	testing.expect(t, !option.disabled, "option should be enabled")
}

@(test)
commands_multiple_bindings :: proc(t: ^testing.T) {
	state := test_state()
	defer delete(state.invoked)

	increment := increment_action(&state)

	commands := test_commands()
	defer delete(commands.actions)
	defer delete(commands.bindings)

	commands_add(&commands, &increment, {.K, MOD_CTRL}, .Editor)
	commands_add(&commands, &increment, {.Up, MOD_ALT}, .All)
	commands_add(&commands, nil, {.Z, MOD_CTRL}, .All)

	testing.expect_value(t, len(commands.actions), 1)
	testing.expect_value(t, len(commands.bindings), 2)

	// Both shortcuts should trigger the same action
	action1 := commands_match(commands, .K, MOD_CTRL, .Editor)
	action2 := commands_match(commands, .Up, MOD_ALT, .Editor)

	testing.expect(t, action1 != nil && action1.id == "value.increment", "Ctrl+K should match")
	testing.expect(t, action2 != nil && action2.id == "value.increment", "Alt+Up should match")
	testing.expect(t, action1 == action2, "both should reference the same action")
}

@(test)
commands_shortcut_record :: proc(t: ^testing.T) {
	recorded := shortcut_record(.S, MOD_CTRL | MOD_SHIFT)
	testing.expect(t, recorded.key == .S, "key should be S")
	testing.expect_value(t, u32(recorded.mod), u32(MOD_CTRL | MOD_SHIFT))

	// Escape clears the recording
	cleared := shortcut_record(.Escape, MOD_NONE)
	testing.expect(t, cleared.key == .Unknown, "escape should return empty shortcut")
	testing.expect_value(t, u32(cleared.mod), u32(MOD_NONE))
}

@(test)
commands_dispatch_uses_real_scoped_key_event :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := test_state()
	defer delete(state.invoked)
	global := Action{id = "global", label = "Global", invoke = test_increment, user = &state}
	scoped := Action{id = "scoped", label = "Scoped", invoke = test_make_bold, user = &state}
	commands := test_commands()
	defer delete(commands.actions)
	defer delete(commands.bindings)
	commands_add(&commands, &global, {.B, MOD_CTRL}, .All)
	commands_add(&commands, &scoped, {.B, MOD_CTRL}, .Editor)
	commands_add(&commands, &global, {.S, MOD_CTRL}, .All)
	page := test_page(&gui)
	commands_scope(page, 700, commands, .Editor)
	bf.finish(&gui)

	// Non-key-down events should not dispatch.
	testing.expect(t, !commands_dispatch(commands, {kind = .Key_Up, key = .B, ctrl = true}, .Editor))
	testing.expect(t, !state.is_bold && state.value == 0)

	// Scoped binding wins over global binding on the same chord.
	bf.dispatch(&gui, {kind = .Key_Down, key = .B, ctrl = true})
	testing.expect(t, state.is_bold, "scope binding should win over global binding")
	testing.expect(t, state.value == 0, "global binding should not run when a scope binding matches")

	// Global binding still dispatches when no scoped binding matches.
	bf.dispatch(&gui, {kind = .Key_Down, key = .S, ctrl = true})
	testing.expect_value(t, state.value, i32(1))
}

@(test)
commands_reject_unknown_key_before_lookup :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := test_state()
	defer delete(state.invoked)
	unbound := Action{id = "unbound", label = "Unbound", invoke = test_increment, user = &state}
	commands := test_commands()
	defer delete(commands.actions)
	defer delete(commands.bindings)
	commands_add(&commands, &unbound, {}, .All)
	commands_add(&commands, &unbound, {.Unknown, MOD_CTRL}, .Editor)

	page := test_page(&gui)
	commands_scope(page, 700, commands, .Editor)
	bf.finish(&gui)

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
	state := test_state()
	state.selection = true
	defer delete(state.invoked)

	save := Action{id = "file.save", label = "Save", category = "File", invoke = test_increment, user = &state}
	bold := bold_action(&state)
	bold.category = "Edit"
	ping := Action{id = "misc.ping", label = "Ping", invoke = test_increment, user = &state}

	file_id := bf.sub(MENU_BAR_ID, "File")
	edit_id := bf.sub(MENU_BAR_ID, "Edit")
	other_id := bf.sub(MENU_BAR_ID, "Other")
	edit_popup := bf.sub(edit_id, core.Part.Menu)
	other_popup := bf.sub(other_id, core.Part.Menu)

	// Render multiple frames to verify frame allocator usage leaves no leaks.
	for _ in 0 ..< 4 {
		menu_bar_build(&gui, th, &save, &bold, &ping)
		quads := bf.finish(&gui)
		testing.expect(t, len(quads) > 0, "menu_bar should draw quads")
	}

	// Trigger labels must be set from categories (and "Other" when empty).
	testing.expect_value(t, testutil.shown(&gui, "File"), 1)
	testing.expect_value(t, testutil.shown(&gui, "Edit"), 1)
	testing.expect_value(t, testutil.shown(&gui, "Other"), 1)
	testing.expect(t, !testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should start closed")

	// Open the Edit menu by clicking its trigger.
	testutil.click(&gui, edit_id)
	menu_bar_build(&gui, th, &save, &bold, &ping)
	quads := bf.finish(&gui)
	testing.expect(t, len(quads) > 0, "open menu_bar should draw quads")
	testing.expect(t, testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should open on click")
	testing.expect_value(t, testutil.shown(&gui, "Bold"), 1) // no duplicate from multi-bind
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+B"), 1)

	// Click the Bold row to dispatch the action.
	row := testutil.rect_of(&gui, bf.sub(edit_popup, core.Part.Row))
	testutil.click_at(&gui, row.x + 20, row.y + core.row_height(th) * 0.5)
	testing.expect(t, state.is_bold, "clicking menu item should invoke bold")
	testing.expect_value(t, len(state.invoked), 1)
	testing.expect_value(t, state.invoked[0], "edit.bold")

	// Next frame closes the popup and keeps the category trigger label.
	menu_bar_build(&gui, th, &save, &bold, &ping)
	bf.finish(&gui)
	testing.expect(t, !testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should close after pick")
	testing.expect_value(t, testutil.shown(&gui, "Edit"), 1)

	// Open the Other menu (uncategorized action) and click Ping.
	testutil.click(&gui, other_id)
	menu_bar_build(&gui, th, &save, &bold, &ping)
	bf.finish(&gui)
	testing.expect(t, testutil.has(&gui, bf.sub(other_popup, core.Part.Panel)), "other popup should open on click")
	testing.expect_value(t, testutil.shown(&gui, "Ping"), 1)
	other_row := testutil.rect_of(&gui, bf.sub(other_popup, core.Part.Row))
	testutil.click_at(&gui, other_row.x + 20, other_row.y + core.row_height(th) * 0.5)
	testing.expect_value(t, state.value, i32(1))
	testing.expect_value(t, len(state.invoked), 2)
	testing.expect_value(t, state.invoked[1], "value.increment")

	// Verify File trigger is still intact and clickable too.
	menu_bar_build(&gui, th, &save, &bold, &ping)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "File"), 1)
	testutil.click(&gui, file_id)
	menu_bar_build(&gui, th, &save, &bold, &ping)
	bf.finish(&gui)
	testing.expect(t, testutil.has(&gui, bf.sub(bf.sub(file_id, core.Part.Menu), core.Part.Panel)), "file popup should open on click")
	testing.expect_value(t, testutil.shown(&gui, "Save"), 1)
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+S"), 1)

	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	menu_bar_build(&gui, th, &save, &bold, &ping)
	bf.finish(&gui)

	// Removing File shifts category order, yet Edit keeps its identity and popup.
	testutil.click(&gui, edit_id)
	menu_bar_build(&gui, th, &save, &bold, &ping, include_file = false)
	bf.finish(&gui)
	testing.expect(t, testutil.has(&gui, bf.sub(edit_popup, core.Part.Panel)), "edit popup should survive category removal")
	testing.expect_value(t, testutil.shown(&gui, "Bold"), 1)
}

@(test)
commands_shortcut_recorder_draws_clicks_and_records :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sc := Shortcut{.B, MOD_CTRL}
	log := Record_Log{}

	// Render multiple frames to verify frame allocator usage leaves no leaks.
	for _ in 0 ..< 4 {
		recorder_build(&gui, th, &sc, &log)
		quads := bf.finish(&gui)
		testing.expect(t, len(quads) > 0, "shortcut_recorder should draw quads")
	}
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+B"), 1)

	// Click to start recording.
	testutil.click(&gui, REC_ID)
	recorder_build(&gui, th, &sc, &log)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)

	// Press Ctrl+Shift+S to record a new shortcut.
	bf.dispatch(&gui, {kind = .Key_Down, key = .S, ctrl = true, shift = true})
	testing.expect_value(t, sc, Shortcut{.S, MOD_CTRL | MOD_SHIFT})
	testing.expect_value(t, log.n, 1)
	testing.expect_value(t, log.last, Shortcut{.S, MOD_CTRL | MOD_SHIFT})

	recorder_build(&gui, th, &sc, &log)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Ctrl+Shift+S"), 1)

	// Click again and press Escape to clear the shortcut.
	testutil.click(&gui, REC_ID)
	recorder_build(&gui, th, &sc, &log)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)

	bf.dispatch(&gui, {kind = .Key_Down, key = .Escape})
	testing.expect_value(t, sc, Shortcut{})
	testing.expect_value(t, log.n, 2)
	testing.expect_value(t, log.last, Shortcut{})

	recorder_build(&gui, th, &sc, &log)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 0)
}

@(test)
commands_shortcut_recorder_ignores_unknown_and_handles_tab :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	sc := Shortcut{.B, MOD_CTRL}
	log := Record_Log{}
	bubbled := 0

	recorder_build(&gui, th, &sc, &log, &bubbled)
	bf.finish(&gui)

	// Click recorder, then press a modifier-only Unknown key: consume it and keep recording.
	testutil.click(&gui, REC_ID)
	recorder_build(&gui, th, &sc, &log, &bubbled)
	bf.finish(&gui)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Unknown, ctrl = true})
	testing.expect_value(t, bubbled, 0)
	testing.expect_value(t, sc, Shortcut{.B, MOD_CTRL})
	testing.expect_value(t, log.n, 0)

	recorder_build(&gui, th, &sc, &log, &bubbled)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)

	// Tab while focused and recording records Tab and keeps focus on the recorder.
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, sc, Shortcut{.Tab, MOD_NONE})
	testing.expect_value(t, log.n, 1)
	testing.expect_value(t, log.last, Shortcut{.Tab, MOD_NONE})
	testing.expect_value(t, gui.state.focused, REC_ID)

	// Tab while idle traverses focus normally instead of recording.
	recorder_build(&gui, th, &sc, &log, &bubbled)
	bf.finish(&gui)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, gui.state.focused, REC_OTHER_ID)
	testing.expect_value(t, log.n, 1)

	// Clicking away cancels recording immediately so Tab entering focus does not record.
	testutil.click(&gui, REC_ID)
	recorder_build(&gui, th, &sc, &log, &bubbled)
	bf.finish(&gui)
	testutil.click(&gui, REC_OTHER_ID)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, gui.state.focused, REC_ID)
	testing.expect_value(t, sc, Shortcut{.Tab, MOD_NONE})
	testing.expect_value(t, log.n, 1)

	// Rebuilding after focus loss clears the recording label as well.
	testutil.click(&gui, REC_ID)
	recorder_build(&gui, th, &sc, &log, &bubbled)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 1)
	testutil.click(&gui, REC_OTHER_ID)
	recorder_build(&gui, th, &sc, &log, &bubbled)
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Press a shortcut…"), 0)
	bf.dispatch(&gui, {kind = .Key_Down, key = .Tab})
	testing.expect_value(t, gui.state.focused, REC_ID)
	testing.expect_value(t, log.n, 1)
}
