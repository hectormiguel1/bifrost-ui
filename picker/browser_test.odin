#+build !js
package picker

import "core:strings"
import "core:testing"
import bf "bifrost:."
import "../core"
import "../overlays"

text_present :: proc(gui: ^bf.UI, text: string) -> bool {
	for item in gui.items do if item.value == text do return true
	return false
}

click_id :: proc(gui: ^bf.UI, id: u64) {
	rect := bf.bounds({gui, gui.indices[id]})
	x, y := rect.x + rect.w / 2, rect.y + rect.h / 2
	bf.dispatch(gui, {kind = .Move, x = x, y = y})
	bf.dispatch(gui, {kind = .Down, button = .Primary, x = x, y = y})
	bf.dispatch(gui, {kind = .Up, button = .Primary, x = x, y = y})
}

frame_card :: proc(gui: ^bf.UI, p: ^Picker) {
	card_view(overlays.layers(bf.begin(gui, 1000, 900)), p, core.dark_theme(), list_height = 120)
	bf.finish(gui)
}

@(test)
failed_directory_listing_blocks_choose_until_retry_succeeds :: proc(t: ^testing.T) {
	r: Rig
	rig_init(&r, 66)
	defer rig_destroy(&r)
	rig_gui(t, &r)
	open(&r.p, "/root", .Directory, user = &r.log, on_result = record_result)
	first := r.p.token
	frame_card(&r.gui, &r.p)
	testing.expect(t, r.p.pending, "listing starts pending")
	loading := text_present(&r.gui, "Loading folder") && !text_present(&r.gui, "Folder is empty")
	testing.expect(t, loading, "pending shows loading, never empty")
	r.m.result = {error = strings.clone("Permission denied", r.p.allocator)}
	r.m.ready_token = first
	frame_card(&r.gui, &r.p)
	testing.expect(t, !r.p.pending && r.p.error == "Permission denied", "poll completes with the listing error")
	click_id(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 6))
	testing.expect(t, !r.log.called, "disabled Choose does not accept a failed listing")
	testing.expect(t, r.p.open, "picker stays open after rejected Choose")
	click_id(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 15))
	testing.expect(t, r.p.token != first && r.p.pending && r.m.dir == "/root", "Retry starts a new listing token")
	frame_card(&r.gui, &r.p)
	loading = text_present(&r.gui, "Loading folder") && !text_present(&r.gui, "Folder is empty")
	testing.expect(t, loading, "retry pending shows loading, never empty")
	mock_result(&r.m, &r.p, "", {{"sub", "/root/sub", true, 0}})
	frame_card(&r.gui, &r.p)
	testing.expect(t, !r.p.pending && r.p.error == "", "retry poll succeeds")
	click_id(&r.gui, bf.sub(r.p.id, Picker_Part.Item, 6))
	testing.expect(t, r.log.called && r.log.accepted, "Choose accepts after a successful retry")
}
