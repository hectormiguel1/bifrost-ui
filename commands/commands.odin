package commands

import "../core"

import bf "bifrost:."
import "bifrost:input"
import "core:strings"
import "../controls"
import "../overlays"

// Action describes a command that can be invoked from a keyboard, palette, or menu.
Action :: struct {
	id:          string,
	label:       string,
	description: string,
	category:    string,
	invoke:      proc(user: rawptr),
	enabled:     proc(user: rawptr) -> bool,
	checked:     proc(user: rawptr) -> bool,
	user:        rawptr,
}

Key :: input.Key
Mod :: distinct u32

MOD_NONE :: Mod(0)
MOD_CTRL :: Mod(1)
MOD_SHIFT :: Mod(2)
MOD_ALT :: Mod(4)
MOD_CMD :: Mod(8)

Shortcut :: struct {key: Key, mod: Mod}

Focus :: enum u32 {None = 0, All = 0xFFFFFFFF, Editor = 1, Palette = 2, Menu = 4}
Command_Binding :: struct {action: ^Action, shortcut: Shortcut, focus: Focus}
Commands :: struct {actions: [dynamic]^Action, bindings: [dynamic]Command_Binding}

Conflict_Kind :: enum {None, Missing_ID, Duplicate_ID, Duplicate_Binding}

// One registration conflict. first is the earlier entry, second the offender. Both index Commands.actions for ID
// conflicts and Commands.bindings for binding conflicts. second is -1 for Missing_ID.
Conflict :: struct {kind: Conflict_Kind, first: int, second: int}

commands_new :: proc(ui: ^bf.UI) -> Commands {
	return {
		actions = make([dynamic]^Action, 0, 16, bf.frame_allocator(ui)),
		bindings = make([dynamic]Command_Binding, 0, 32, bf.frame_allocator(ui)),
	}
}

commands_add :: proc(c: ^Commands, a: ^Action, shortcut: Shortcut, focus: Focus) {
	if a == nil do return
	exists := false
	for existing in c.actions {
		if existing == a {
			exists = true
			break
		}
	}
	if !exists do append(&c.actions, a)
	append(&c.bindings, {a, shortcut, focus})
}

commands_get :: proc(c: Commands, id: string) -> ^Action {
	for a in c.actions do if a.id == id do return a
	return nil
}

// Scope precedence: a binding for the active scope wins over a global binding, independent of registration order.
// Within one scope the first registered binding wins, so a repeated chord there leaves the later binding dead.
commands_match :: proc(c: Commands, key: Key, mod: Mod, ctx: Focus) -> ^Action {
	if key == .Unknown do return nil
	for b in c.bindings {
		if b.shortcut.key == key && b.shortcut.mod == mod && b.focus == ctx && ctx != .All do return b.action
	}
	for b in c.bindings {
		if b.shortcut.key == key && b.shortcut.mod == mod && b.focus == .All do return b.action
	}
	return nil
}

// Opt-in registration check. Returns the first conflict in registration order and allocates nothing.
// Invalid: an action with an empty ID, two distinct actions with one ID, or two bindings with one key and modifier
// set in one scope, where only the earlier binding can run. A scoped binding may share a chord with a global one;
// the scoped binding wins. Unbound bindings with an .Unknown key never conflict.
commands_validate :: proc(c: Commands) -> Conflict {
	for a, i in c.actions {
		if a == nil || a.id == "" do return {.Missing_ID, i, -1}
		for seen, j in c.actions[:i] {
			if seen != a && seen.id == a.id do return {.Duplicate_ID, j, i}
		}
	}
	for b, i in c.bindings {
		if b.shortcut.key == .Unknown do continue
		for seen, j in c.bindings[:i] {
			if seen.shortcut == b.shortcut && seen.focus == b.focus do return {.Duplicate_Binding, j, i}
		}
	}
	return {}
}

commands_invoke :: proc(action: ^Action) -> bool {
	if action == nil do return false
	if action.enabled != nil && !action.enabled(action.user) do return false
	if action.invoke != nil do action.invoke(action.user)
	return true
}

@(private) event_modifiers :: proc(ev: bf.Event) -> Mod {
	m := MOD_NONE
	if ev.ctrl do m |= MOD_CTRL
	if ev.shift do m |= MOD_SHIFT
	if ev.alt do m |= MOD_ALT
	if ev.super do m |= MOD_CMD
	return m
}

// Dispatch a key-down event through the same scoped binding lookup used by commands_match.
// A matching disabled binding still consumes the event so outer scopes cannot fall through to it.
commands_dispatch :: proc(c: Commands, ev: bf.Event, ctx: Focus) -> bool {
	if ev.kind != .Key_Down || ev.key == .Unknown do return false
	action := commands_match(c, ev.key, event_modifiers(ev), ctx)
	if action == nil do return false
	_ = commands_invoke(action)
	return true
}

@(private) Commands_Scope :: struct {commands: Commands, focus: Focus}

// Place around a view to route its keyboard shortcuts through scoped command bindings.
commands_scope :: proc(parent: bf.Element, id: u64, commands: Commands, focus: Focus) -> bf.Element {
	parent.ui.state.key_fallback = id
	s := bf.frame_new(parent.ui, Commands_Scope)
	s^ = {commands, focus}
	return bf.div(parent, {id = id, on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
		x := cast(^Commands_Scope)user
		return commands_dispatch(x.commands, ev, x.focus)
	}, user = s})
}

action_to_option :: proc(a: ^Action, _: ^bf.UI) -> overlays.Option {
	return {
		label = a.label,
		disabled = a.enabled != nil && !a.enabled(a.user),
		checked = a.checked != nil && a.checked(a.user),
		description = a.description,
		category = a.category,
	}
}

shortcut_to_string :: proc(s: Shortcut, allocator := context.allocator) -> string {
	buf := [64]u8{}
	pos := 0
	if (u32(s.mod) & u32(MOD_CMD)) != 0 do pos += copy(buf[pos:], "Cmd+")
	if (u32(s.mod) & u32(MOD_CTRL)) != 0 do pos += copy(buf[pos:], "Ctrl+")
	if (u32(s.mod) & u32(MOD_ALT)) != 0 do pos += copy(buf[pos:], "Alt+")
	if (u32(s.mod) & u32(MOD_SHIFT)) != 0 do pos += copy(buf[pos:], "Shift+")
	pos += copy(buf[pos:], key_to_string(s.key))
	if pos == 0 do return ""
	return strings.clone(string(buf[:pos]), allocator)
}

key_to_string :: proc(key: Key) -> string {
	#partial switch key {
	case .Unknown: return ""
	case .Tab: return "Tab"
	case .Enter: return "Enter"
	case .Space: return "Space"
	case .Escape: return "Escape"
	case .Left: return "Left"
	case .Right: return "Right"
	case .Up: return "Up"
	case .Down: return "Down"
	case .Home: return "Home"
	case .End: return "End"
	case .Backspace: return "Backspace"
	case .Delete: return "Delete"
	case .Page_Up: return "Page Up"
	case .Page_Down: return "Page Down"
	case .F1: return "F1"
	case .F2: return "F2"
	case .F3: return "F3"
	case .F4: return "F4"
	case .F5: return "F5"
	case .F6: return "F6"
	case .F7: return "F7"
	case .F8: return "F8"
	case .F9: return "F9"
	case .F10: return "F10"
	case .F11: return "F11"
	case .F12: return "F12"
	case .D0: return "0"
	case .D1: return "1"
	case .D2: return "2"
	case .D3: return "3"
	case .D4: return "4"
	case .D5: return "5"
	case .D6: return "6"
	case .D7: return "7"
	case .D8: return "8"
	case .D9: return "9"
	case .Comma: return ","
	case .Period: return "."
	case .Slash: return "/"
	case .Semicolon: return ";"
	case .Apostrophe: return "'"
	case .Minus: return "-"
	case .Equal: return "="
	case .Backslash: return "\\"
	case .Bracket_Left: return "["
	case .Bracket_Right: return "]"
	case .Grave: return "`"
	case .A: return "A"
	case .B: return "B"
	case .C: return "C"
	case .D: return "D"
	case .E: return "E"
	case .F: return "F"
	case .G: return "G"
	case .H: return "H"
	case .I: return "I"
	case .J: return "J"
	case .K: return "K"
	case .L: return "L"
	case .M: return "M"
	case .N: return "N"
	case .O: return "O"
	case .P: return "P"
	case .Q: return "Q"
	case .R: return "R"
	case .S: return "S"
	case .T: return "T"
	case .U: return "U"
	case .V: return "V"
	case .W: return "W"
	case .X: return "X"
	case .Y: return "Y"
	case .Z: return "Z"
	}
	return ""
}

// Render one dropdown for each non-empty category. Each popup uses the shared dropdown primitives.
menu_bar :: proc(parent: bf.Element, th: core.Theme, id: u64, commands: Commands) -> bf.Element {
	alloc := bf.frame_allocator(parent.ui)
	bar := bf.div(parent, {id = id, direction = .Row, align = .Center, gap = th.space.xs})
	groups := make([dynamic]string, 0, len(commands.actions), alloc)
	for a in commands.actions {
		name := a.category if a.category != "" else "Other"
		found := false
		for existing in groups do if existing == name do found = true
		if !found do append(&groups, name)
	}
	for group in groups {
		items := make([dynamic]overlays.Option, 0, len(commands.actions), alloc)
		indices := make([dynamic]int, 0, len(commands.actions), alloc)
		for a, ai in commands.actions {
			name := a.category if a.category != "" else "Other"
			if name != group do continue
			o := action_to_option(a, parent.ui)
			for binding in commands.bindings {
				if binding.action == a && binding.focus == .Menu {
					o.detail = shortcut_to_string(binding.shortcut, alloc)
					break
				}
			}
			append(&items, o)
			append(&indices, ai)
		}
		selected := bf.frame_new(parent.ui, int)
		selected^ = -1
		menu := overlays.Menu{placeholder = group, max_rows = 12}
		menu_id := bf.sub(id, group)
		menu.on = proc(user: rawptr, picked: u64) {
			x := cast(^Menu_Run)user
			if x.selected^ >= 0 && x.selected^ < len(x.indices) do _ = commands_invoke(x.commands.actions[x.indices[x.selected^]])
		}
		ctx := bf.frame_new(parent.ui, Menu_Run)
		ctx^ = {commands, indices[:], selected}
		menu.user = ctx
		overlays.dropdown(bar, th, menu_id, items[:], selected, menu)
	}
	return bar
}

@(private) Menu_Run :: struct {commands: Commands, indices: []int, selected: ^int}

@(private) Recorder :: struct {shortcut: ^Shortcut, on: proc(user: rawptr, shortcut: Shortcut), user: rawptr, recording: bool}

// A focusable button that records its next key press and reports the new shortcut.
shortcut_recorder :: proc(parent: bf.Element, th: core.Theme, id: u64, shortcut: ^Shortcut, on: proc(user: rawptr, shortcut: Shortcut), user: rawptr = nil) -> bf.Element {
	r, _ := bf.keep(parent.ui, id, Recorder)
	r.shortcut, r.on, r.user = shortcut, on, user
	if r.recording && parent.ui.state.focused != id do r.recording = false
	label := shortcut_to_string(shortcut^, bf.frame_allocator(parent.ui)) if !r.recording else "Press a shortcut…"
	return controls.button(parent, th, id, label, .Outlined, {capture_tab = true, aux_buttons = true, user = r, on_click = proc(user: rawptr, _: u64) {
		x := cast(^Recorder)user
		x.recording = true
	}, on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
		x := cast(^Recorder)user
		if ev.kind == .Blur {
			x.recording = false
			return false
		}
		if !x.recording || ev.kind != .Key_Down do return false
		if ev.key == .Unknown do return true
		x.recording = false
		x.shortcut^ = shortcut_record(ev.key, event_modifiers(ev))
		if x.on != nil do x.on(x.user, x.shortcut^)
		return true
	}})
}

shortcut_record :: proc(key: Key, mod: Mod) -> Shortcut {
	if key == .Escape do return {}
	return {key, mod}
}
