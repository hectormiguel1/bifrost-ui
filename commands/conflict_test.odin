#+build !js
package commands

import bf "bifrost:."
import "core:testing"
import "../testutil"

// Invoke count and enabled gate for one action under test.
@(private = "file") Probe :: struct {
	hits: int,
	open: bool,
}

@(private = "file") probe_invoke :: proc(user: rawptr) {
	p := cast(^Probe)user
	p.hits += 1
}

@(private = "file") probe_enabled :: proc(user: rawptr) -> bool {
	return (cast(^Probe)user).open
}

@(test)
commands_validate_reports_id_conflicts :: proc(t: ^testing.T) {
	commands := Commands{
		actions = make([dynamic]^Action),
		bindings = make([dynamic]Command_Binding),
	}
	defer delete(commands.actions)
	defer delete(commands.bindings)

	bold := Action{id = "edit.bold", label = "Bold"}
	twin := Action{id = "edit.bold", label = "Other bold"}
	unnamed := Action{label = "No id"}

	// Distinct actions may not share an ID. Indices address Commands.actions, earlier entry first.
	append(&commands.actions, &bold)
	append(&commands.actions, &twin)
	testing.expect_value(t, commands_validate(commands), Conflict{.Duplicate_ID, 0, 1})

	twin.id = "edit.italic"
	testing.expect_value(t, commands_validate(commands), Conflict{})

	// An action without an ID is the first conflict after its registration.
	append(&commands.actions, &unnamed)
	testing.expect_value(t, commands_validate(commands), Conflict{.Missing_ID, 2, -1})

	// The same action pointer twice is one action, not a duplicate.
	unnamed.id = "edit.plain"
	append(&commands.actions, &bold)
	testing.expect_value(t, commands_validate(commands), Conflict{})
}

@(test)
commands_validate_reports_same_scope_binding_conflicts :: proc(t: ^testing.T) {
	commands := Commands{
		actions = make([dynamic]^Action),
		bindings = make([dynamic]Command_Binding),
	}
	defer delete(commands.actions)
	defer delete(commands.bindings)

	bold := Action{id = "edit.bold", label = "Bold"}
	italic := Action{id = "edit.italic", label = "Italic"}

	// One key and modifier set per scope. Indices address Commands.bindings, earlier entry first.
	commands_add(&commands, &bold, {.B, MOD_CTRL}, .Editor)
	commands_add(&commands, &italic, {.B, MOD_CTRL}, .Editor)
	testing.expect_value(t, commands_validate(commands), Conflict{.Duplicate_Binding, 0, 1})

	// Other modifiers, keys and scopes are separate bindings.
	commands.bindings[1].shortcut = {.B, MOD_CTRL | MOD_SHIFT}
	commands_add(&commands, &italic, {.I, MOD_CTRL}, .Editor)
	commands_add(&commands, &italic, {.B, MOD_CTRL}, .Menu)
	testing.expect_value(t, commands_validate(commands), Conflict{})

	// Unbound bindings are not keyboard shortcuts.
	commands_add(&commands, &bold, {}, .Editor)
	commands_add(&commands, &italic, {}, .Editor)
	testing.expect_value(t, commands_validate(commands), Conflict{})
}

@(test)
commands_validate_allows_scope_to_override_global_chord :: proc(t: ^testing.T) {
	commands := Commands{
		actions = make([dynamic]^Action),
		bindings = make([dynamic]Command_Binding),
	}
	defer delete(commands.actions)
	defer delete(commands.bindings)

	global := Action{id = "global.bold", label = "Bold"}
	scoped := Action{id = "editor.bold", label = "Bold"}

	// One chord may have a global binding and one binding per scope.
	commands_add(&commands, &scoped, {.B, MOD_CTRL}, .Editor)
	commands_add(&commands, &global, {.B, MOD_CTRL}, .All)
	testing.expect_value(t, commands_validate(commands), Conflict{})

	// The scope wins its chord. Every other scope still gets the global binding.
	testing.expect(t, commands_match(commands, .B, MOD_CTRL, .Editor) == &scoped)
	testing.expect(t, commands_match(commands, .B, MOD_CTRL, .Palette) == &global)
}

@(test)
commands_disabled_action_does_not_fire :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	state := Probe{}
	bold := Action{id = "edit.bold", label = "Bold", invoke = probe_invoke, enabled = probe_enabled, user = &state}
	commands := Commands{
		actions = make([dynamic]^Action),
		bindings = make([dynamic]Command_Binding),
	}
	defer delete(commands.actions)
	defer delete(commands.bindings)
	commands_add(&commands, &bold, {.B, MOD_CTRL}, .All)

	// A disabled action owns its chord, yet no key event or direct invoke runs it.
	page := test_page(&gui)
	commands_scope(page, 700, commands, .Editor)
	bf.finish(&gui)
	ctrl_b := bf.Event{kind = .Key_Down, key = .B, ctrl = true}
	bf.dispatch(&gui, ctrl_b)
	testing.expect(t, commands_dispatch(commands, ctrl_b, .Editor))
	testing.expect(t, !commands_invoke(&bold))
	testing.expect_value(t, state.hits, 0)

	// Enabling the action lets each path run it exactly once per call.
	state.open = true
	bf.dispatch(&gui, ctrl_b)
	testing.expect_value(t, state.hits, 1)
	testing.expect(t, commands_dispatch(commands, ctrl_b, .Editor))
	testing.expect_value(t, state.hits, 2)
	testing.expect(t, commands_invoke(&bold))
	testing.expect_value(t, state.hits, 3)
}

@(test)
commands_disabled_scope_chord_blocks_outer_global :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	global_state := Probe{open = true}
	scoped_state := Probe{open = false}
	global := Action{id = "global.bold", label = "Global", invoke = probe_invoke, enabled = probe_enabled, user = &global_state}
	scoped := Action{id = "editor.bold", label = "Scoped", invoke = probe_invoke, enabled = probe_enabled, user = &scoped_state}
	fallback := Action{id = "global.save", label = "Save", invoke = probe_invoke, enabled = probe_enabled, user = &global_state}

	outer := Commands{actions = make([dynamic]^Action), bindings = make([dynamic]Command_Binding)}
	inner := Commands{actions = make([dynamic]^Action), bindings = make([dynamic]Command_Binding)}
	defer delete(outer.actions)
	defer delete(outer.bindings)
	defer delete(inner.actions)
	defer delete(inner.bindings)

	commands_add(&outer, &global, {.B, MOD_CTRL}, .All)
	commands_add(&outer, &fallback, {.S, MOD_CTRL}, .All)
	commands_add(&inner, &scoped, {.B, MOD_CTRL}, .Editor)

	page := test_page(&gui)
	outer_el := commands_scope(page, 700, outer, .All)
	commands_scope(outer_el, 701, inner, .Editor)
	bf.finish(&gui)

	// Disabled matching inner scope chord consumes Ctrl+B so outer global does not fire.
	bf.dispatch(&gui, {kind = .Key_Down, key = .B, ctrl = true})
	testing.expect_value(t, scoped_state.hits, 0)
	testing.expect_value(t, global_state.hits, 0)

	// Unmatched chord still bubbles to the outer global scope.
	bf.dispatch(&gui, {kind = .Key_Down, key = .S, ctrl = true})
	testing.expect_value(t, global_state.hits, 1)

	// Enabling the inner scope chord invokes only the scoped action.
	scoped_state.open = true
	bf.dispatch(&gui, {kind = .Key_Down, key = .B, ctrl = true})
	testing.expect_value(t, scoped_state.hits, 1)
	testing.expect_value(t, global_state.hits, 1)
}
