#+build !js
package picker

import "core:testing"
import "core:strings"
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
	m: Mock
	p: Picker
	init(&p, 66, {user = &m, start = mock_start, poll = mock_poll, cancel = mock_cancel})
	defer destroy(&p)
	log: Result_Log
	open(&p, "/root", .Directory, user = &log, on_result = record_result)
	first := p.token

	gui: bf.UI
	if !testing.expect(t, bf.init(&gui), "UI init") do testing.fail_now(t)
	defer bf.destroy(&gui)

	frame_card(&gui, &p)
	testing.expect(t, p.pending, "listing starts pending")
	testing.expect(t, text_present(&gui, "Loading folder") && !text_present(&gui, "Folder is empty"), "pending shows loading, never empty")

	m.result = {error = strings.clone("Permission denied", p.allocator)}
	m.ready_token = first
	frame_card(&gui, &p)
	testing.expect(t, !p.pending && p.error == "Permission denied", "poll completes with the listing error")

	click_id(&gui, bf.sub(p.id, Picker_Part.Item, 6))
	testing.expect(t, !log.called, "disabled Choose does not accept a failed listing")
	testing.expect(t, p.open, "picker stays open after rejected Choose")

	click_id(&gui, bf.sub(p.id, Picker_Part.Item, 15))
	testing.expect(t, p.token != first && p.pending && m.dir == "/root", "Retry starts a new listing token")

	frame_card(&gui, &p)
	testing.expect(t, text_present(&gui, "Loading folder") && !text_present(&gui, "Folder is empty"), "retry pending shows loading, never empty")

	m.result = {entries = make([]Entry, 1, p.allocator)}
	m.result.entries[0] = owned_entry(p.allocator, "sub", "/root/sub", true)
	m.ready_token = p.token
	frame_card(&gui, &p)
	testing.expect(t, !p.pending && p.error == "", "retry poll succeeds")
	list := bf.bounds({&gui, gui.indices[bf.sub(p.id, Picker_Part.List)]})
	testing.expect_value(t, list.h, f32(120))

	click_id(&gui, bf.sub(p.id, Picker_Part.Item, 6))
	testing.expect(t, log.called && log.accepted, "Choose accepts after a successful retry")
}
