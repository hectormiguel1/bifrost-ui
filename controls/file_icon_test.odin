#+build !js
package controls

import bf "bifrost:."
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
quads_in :: proc(t: ^testing.T, gui: ^bf.UI, slot: bf.Rect) {
	found := 0
	for q in gui.quads {
		if q.bounds.x + q.bounds.w <= slot.x || q.bounds.x >= slot.x + slot.w do continue
		found += 1
		inside := q.bounds.x >= slot.x && q.bounds.y >= slot.y &&
			q.bounds.x + q.bounds.w <= slot.x + slot.w &&
			q.bounds.y + q.bounds.h <= slot.y + slot.h
		testing.expectf(t, inside, "quad %v overflows icon slot %v", q.bounds, slot)
	}
	testing.expectf(t, found > 0, "expected drawn quads inside %v", slot)
}

@(test)
file_icon_classifies_common_extensions :: proc(t: ^testing.T) {
	for c in ([]struct {
		name: string,
		kind: File_Kind,
	} {
		{"main.odin", .Source}, {"photo.PNG", .Image}, {"pack.tar.gz", .Archive},
		{"song.flac", .Music}, {"config.toml", .Data}, {"notes.md", .Text}, {"README", .Generic},
	}) {
		testing.expectf(t, file_kind(c.name) == c.kind, "%s: got %v want %v", c.name, file_kind(c.name), c.kind)
	}
}

@(test)
file_icon_siblings_are_eighteen_pixels_and_draw_themed_fills :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	th := core.dark_theme()
	c := th.colors
	samples := []string{"main.odin", "logo.png", "pack.zip", "theme.ogg", "tokens.json", "notes.md", "LICENSE"}

	page := test_page(&gui, 200, 40)
	row := bf.div(page, {direction = .Row})
	for name in samples do file_icon(row, th, name, false, false)
	bf.finish(&gui)

	testing.expect_value(t, len(gui.components), 0)
	testing.expect_value(t, len(gui.states), 0)
	testing.expect_value(t, len(gui.targets), 0)

	count := 0
	for node in gui.nodes {
		if node.parent != row.index do continue
		testing.expect_value(t, node.bounds, bf.Rect{f32(count) * 18, 0, 18, 18})
		quads_in(t, &gui, node.bounds)
		count += 1
	}
	testing.expect_value(t, count, len(samples))

	for want in ([]bf.Color{
		c.surface, c.info, c.success, c.warning, c.danger, c.accent, c.text,
		core.mix(c.surface, c.muted, 0.45),
	}) {
		testing.expectf(t, testutil.count_color(gui.quads, want) > 0, "expected fill %v to be drawn", want)
	}
}

@(test)
file_icon_folders_open_and_closed_are_tabbed_amber_and_themed :: proc(t: ^testing.T) {
	for th in ([]core.Theme{core.light_theme(), core.dark_theme()}) {
		gui := testutil.test_ui(t)
		c := th.colors
		back := core.mix(c.raised, c.warning, 0.62)

		page := test_page(&gui, 80, 40)
		row := bf.div(page, {direction = .Row})
		file_icon(row, th, "assets", true, false)
		file_icon(row, th, "src", true, true)
		bf.finish(&gui)

		slots: [2]bf.Rect
		count := 0
		for node in gui.nodes {
			if node.parent != row.index do continue
			slots[count] = node.bounds
			testing.expect_value(t, node.bounds, bf.Rect{f32(count) * 18, 0, 18, 18})
			quads_in(t, &gui, node.bounds)
			count += 1
		}
		testing.expect_value(t, count, 2)
		testing.expect(t, testutil.count_color(gui.quads, c.warning) >= 2, "both folders use theme warning amber")
		testing.expect(t, testutil.count_color(gui.quads, back) >= 4, "both folders draw tabbed amber backs")
		testing.expect(t, testutil.count_color(gui.quads, c.surface) > 0, "open folder draws peeking sheet")

		// Closed folder: left-aligned tab narrower than back, front overlaps back.
		closed_tab, closed_back, closed_front: bf.Rect
		for q in gui.quads {
			if q.bounds.x >= slots[0].x + slots[0].w do continue
			if q.color == back && closed_tab.w == 0 {
				closed_tab = q.bounds
			} else if q.color == back {
				closed_back = q.bounds
			} else if q.color == c.warning {
				closed_front = q.bounds
			}
		}
		testing.expect_value(t, closed_tab.x, closed_back.x)
		testing.expect(t, closed_tab.w < closed_back.w, "tab is narrower than folder body")
		testing.expect(t,
			closed_front.y > closed_back.y && closed_front.y < closed_back.y + closed_back.h,
			"front overlaps back",
		)
		bf.destroy(&gui)
	}
}

@(test)
file_icon_preserves_parent_cached_row :: proc(t: ^testing.T) {
	Ctx :: struct {
		th:    core.Theme,
		calls: int,
	}
	render :: proc(parent: bf.Element, _: int, user: rawptr) {
		ctx := cast(^Ctx)user
		ctx.calls += 1
		file_icon(parent, ctx.th, "main.odin", false, false)
	}

	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	ctx := Ctx{th = core.dark_theme()}

	page := test_page(&gui, 80, 40)
	core.cached_row(page, 42, 0, 1, render, &ctx)
	bf.finish(&gui)
	first_nodes := len(gui.nodes)
	testing.expect_value(t, ctx.calls, 1)
	testing.expect_value(t, len(gui.components), 1)
	testing.expect(t, testutil.count_color(gui.quads, ctx.th.colors.info) > 0, "first frame draws source fill")

	page = test_page(&gui, 80, 40)
	core.cached_row(page, 42, 0, 1, render, &ctx)
	bf.finish(&gui)
	testing.expect_value(t, ctx.calls, 1)
	testing.expect_value(t, len(gui.components), 1)
	testing.expect_value(t, len(gui.nodes), first_nodes)
	testing.expect(t, testutil.count_color(gui.quads, ctx.th.colors.info) > 0, "replayed row retains source fill")
}
