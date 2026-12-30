#+build !js
package controls

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(test)
file_icon_classifies_common_extensions :: proc(t: ^testing.T) {
	for c in ([]struct {
		name: string,
		kind: File_Kind,
	}{
		{"main.odin", .Source}, {"photo.PNG", .Image}, {"pack.tar.gz", .Archive},
		{"song.flac", .Music}, {"config.toml", .Data}, {"notes.md", .Text}, {"README", .Generic},
	}) {
		testing.expectf(t, file_kind(c.name) == c.kind, "%s: got %v want %v", c.name, file_kind(c.name), c.kind)
	}
}

@(private = "file")
check_slots :: proc(t: ^testing.T, gui: ^bf.UI, parent: int) -> int {
	count := 0
	for node in gui.nodes {
		if node.parent != parent do continue
		slot := bf.Rect{f32(count) * 18, 0, 18, 18}
		testing.expect_value(t, node.bounds, slot)
		found := 0
		for q in gui.quads {
			if q.bounds.x + q.bounds.w <= slot.x || q.bounds.x >= slot.x + slot.w do continue
			found += 1
			inside := q.bounds.x >= slot.x && q.bounds.y >= slot.y &&
				q.bounds.x + q.bounds.w <= slot.x + slot.w && q.bounds.y + q.bounds.h <= slot.y + slot.h
			testing.expectf(t, inside, "quad %v overflows icon slot %v", q.bounds, slot)
		}
		testing.expectf(t, found > 0, "expected drawn quads inside %v", slot)
		count += 1
	}
	return count
}

@(test)
file_icon_siblings_are_eighteen_pixels_and_draw_themed_fills :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	c := th.colors
	samples := []string{"main.odin", "logo.png", "pack.zip", "theme.ogg", "tokens.json", "notes.md", "LICENSE"}
	row := bf.div(test_page(&gui, 200, 40), {direction = .Row})
	for name in samples do file_icon(row, th, name, false, false)
	bf.finish(&gui)
	// Stateless drawing preserves parent cached rows.
	testing.expect_value(t, len(gui.components), 0)
	testing.expect_value(t, len(gui.states), 0)
	testing.expect_value(t, len(gui.targets), 0)
	testing.expect_value(t, check_slots(t, &gui, row.index), len(samples))
	for want in ([]bf.Color{
		c.surface, c.info, c.success, c.warning, c.danger, c.accent, c.text, core.mix(c.surface, c.muted, 0.45),
	}) {
		testing.expectf(t, testutil.count_color(gui.quads, want) > 0, "expected fill %v to be drawn", want)
	}
	back := core.mix(c.raised, c.warning, 0.62)
	folders := bf.div(test_page(&gui, 80, 40), {direction = .Row})
	file_icon(folders, th, "assets", true, false)
	file_icon(folders, th, "src", true, true)
	bf.finish(&gui)
	testing.expect_value(t, check_slots(t, &gui, folders.index), 2)
	testing.expect(t, testutil.count_color(gui.quads, c.warning) >= 2, "both folders use theme warning amber")
	testing.expect(t, testutil.count_color(gui.quads, back) >= 4, "both folders draw tabbed amber backs")
	testing.expect(t, testutil.count_color(gui.quads, c.surface) > 0, "open folder draws peeking sheet")
}
