package picker

import bf "bifrost:."
import "bifrost:edit"

// Ctrl and Super both work. Alt Left and Right walk history, Alt Up goes to the parent.
@(private) keyboard_shortcut :: proc(p: ^Picker, gui: ^bf.UI, ev: bf.Event) -> bool {
	if !p.open || ev.kind != .Key_Down do return false
	if ev.ctrl || ev.super {
		#partial switch ev.key {
		case .L: focus_text(gui, p, 1, &p.path); return true
		case .F: focus_text(gui, p, 10, &p.search); return true
		case .H: toggle_hidden(p); return true
		}
		return false
	}
	if ev.alt {
		#partial switch ev.key {
		case .Left: back(p); return true
		case .Right: forward(p); return true
		case .Up: on_up(p, 0); return true
		}
		return false
	}
	if ev.key == .F5 {
		refresh(p)
		return true
	}
	return false
}

@(private) clear_search :: proc(p: ^Picker) {
	clear(&p.search.bytes)
	p.search.cursor, p.search.anchor = 0, 0
	p.selected = -1
}

// Down and Enter move into the list. Both are consumed when there is nothing to select.
@(private) search_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	c := cast(^Footer_Ctx)user
	p := c.picker
	if !p.open || p.generation != c.generation do return true
	if keyboard_shortcut(p, c.ui, ev) do return true
	if ev.kind == .Key_Down {
		#partial switch ev.key {
		case .Escape:
			// Empty search falls through to on_event, which cancels the picker.
			if len(p.search.bytes) == 0 do return on_event(p, id, ev)
			clear_search(p)
			bf.focus(c.ui, id) // Escape cleared focus before the handler.
			return true
		case .Down, .Enter:
			_, count := visible_rows(p)
			if !p.pending && count > 0 && bf.focus(c.ui, bf.sub(p.id, Picker_Part.List)) do p.selected = 0
			return true
		}
	}
	// Edits change which rows are visible, so the old selection no longer applies.
	if ev.kind == .Text || (ev.kind == .Key_Down && (ev.key == .Backspace || ev.key == .Delete ||
		((ev.ctrl || ev.super) && (ev.key == .X || ev.key == .V)))) {
		p.selected = -1
	}
	return false
}

@(private) focus_text :: proc(gui: ^bf.UI, p: ^Picker, item: u64, e: ^edit.Edit) {
	if bf.focus(gui, bf.sub(p.id, Picker_Part.Item, item)) do edit.select_all(e)
}
