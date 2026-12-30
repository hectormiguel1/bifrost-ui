#+build !js
package ui_layout

import bf "bifrost:."
import "bifrost:input"
import "core:math"
import "core:testing"
import "../controls"
import "../core"
import "../overlays"
import "../testutil"

@(private = "file")
press_move :: proc(gui: ^bf.UI, x, y, x2, y2: f32) {
	testutil.point(gui, .Move, x, y)
	testutil.point(gui, .Down, x, y)
	testutil.point(gui, .Move, x2, y2)
}

@(private = "file")
layout_open :: proc(t: ^testing.T) -> (gui: bf.UI, th: core.Theme) {
	return testutil.test_ui(t), core.dark_theme()
}

@(test)
scaffold_tabs_breadcrumbs_pager_and_folds :: proc(t: ^testing.T) {
	gui, th := layout_open(t)
	defer bf.destroy(&gui)
	s := scaffold(test_page(&gui), th)
	leading, actions := app_bar(s.top, th, "Title", "Subtitle")
	controls.icon_button(leading, th, 1, .Left)
	controls.button(actions, th, 2, "Save")
	bf.label(s.bottom, "Ready", {height = 24})
	bf.finish(&gui)
	top, left, main, right, bottom := bf.bounds(s.top), bf.bounds(s.left), bf.bounds(s.main),
		bf.bounds(s.right), bf.bounds(s.bottom)
	testing.expect_value(t, top, bf.Rect{0, 0, 640, core.control_height(th) + th.space.lg})
	testing.expect_value(t, bottom, bf.Rect{0, 456, 640, 24})
	testing.expect_value(t, left, bf.Rect{0, top.h + 1, 240, 480 - top.h - 26})
	testing.expect_value(t, main, bf.Rect{241, top.h + 1, 118, left.h})
	testing.expect_value(t, right, bf.Rect{360, top.h + 1, 280, left.h})
	back, save := testutil.rect_of(&gui, 1), testutil.rect_of(&gui, 2)
	testing.expect_value(t, back.x, th.space.lg)
	testing.expect_value(t, save.x + save.w, 640 - th.space.lg)
	s = scaffold(test_page(&gui), th, {.Top}, style = {bg = th.colors.inset})
	bf.finish(&gui)
	testing.expect(t, s.left.ui == nil && s.right.ui == nil && s.bottom.ui == nil)
	testing.expect_value(t, bf.bounds(s.main), bf.Rect{0, 1, 640, 479})
	labels := []string{"One", "Two", "Three"}
	tab, rail, crumb, page_at := 0, 0, 2, 0
	hits: testutil.Hits
	body: bf.Element
	build :: proc(gui: ^bf.UI, th: core.Theme, labels: []string, tab, rail, crumb, page_at: ^int,
		hits: ^testutil.Hits) -> bf.Element {
		page := test_page(gui)
		row := bf.div(page, {direction = .Row, align = .Stretch, grow = 1})
		nav_rail(row, th, 2, labels, rail)
		body := tab_view(row, th, 1, labels, tab, Tabs{style = {on_click = testutil.hit, user = hits}})
		bf.label(body, labels[tab^], {id = 9})
		breadcrumbs(body, th, 3, labels, crumb, {on_click = testutil.hit, user = hits})
		pager(body, th, 4, page_at, 3, {on_click = testutil.hit, user = hits})
		bf.finish(gui)
		return body
	}
	body = build(&gui, th, labels, &tab, &rail, &crumb, &page_at, &hits)
	one, two := testutil.rect_of(&gui, bf.sub(1, core.Part.Item, 0)), testutil.rect_of(&gui, bf.sub(1, core.Part.Item, 1))
	testing.expect(t, two.x > one.x && two.y == one.y, "a tab bar runs across")
	testing.expect(t, bf.bounds(body).y > one.y + one.h, "the body sits under the tabs")
	one, two = testutil.rect_of(&gui, bf.sub(2, core.Part.Item, 0)), testutil.rect_of(&gui, bf.sub(2, core.Part.Item, 1))
	testing.expect(t, two.y > one.y && two.x == one.x && one.w == 180 - 2 * th.space.md, "a rail runs down")
	testutil.click(&gui, bf.sub(1, core.Part.Item, 2))
	testing.expect_value(t, tab, 2)
	testing.expect_value(t, hits, testutil.Hits{1, 1})
	testutil.click(&gui, bf.sub(2, core.Part.Item, 1))
	testing.expect_value(t, rail, 1)
	testing.expect_value(t, hits.n, 1) // the rail has no hook
	testing.expect(t, !testutil.has(&gui, bf.sub(3, core.Part.Item, 2)))
	testutil.click(&gui, bf.sub(3, core.Part.Item, 0))
	testing.expect_value(t, crumb, 0)
	testing.expect_value(t, hits, testutil.Hits{2, 3})
	testutil.click(&gui, bf.sub(4, core.Part.Less))
	testing.expect_value(t, page_at, 0)
	testing.expect_value(t, hits.n, 2)
	for want in ([]int{1, 2, 2}) {
		testutil.click(&gui, bf.sub(4, core.Part.More))
		testing.expect_value(t, page_at, want)
		build(&gui, th, labels, &tab, &rail, &crumb, &page_at, &hits)
	}
	testing.expect_value(t, hits, testutil.Hits{4, 4})
	page_at = 40
	build(&gui, th, labels, &tab, &rail, &crumb, &page_at, &hits)
	testing.expect_value(t, page_at, 2)
	testutil.click(&gui, bf.sub(4, core.Part.Less))
	testing.expect_value(t, page_at, 1)
	titles := []string{"First", "Second", "Third"}
	Out :: struct {
		tile, section: bf.Element,
		tile_open:     bool,
		index:         int,
	}
	held := true
	fold_build :: proc(gui: ^bf.UI, th: core.Theme, titles: []string, held: ^bool) -> (o: Out) {
		page := test_page(gui)
		o.tile, o.tile_open = expansion_tile(page, th, 1, "Kept inside")
		if o.tile_open do bf.label(o.tile, "inside", {id = 10, height = 20})
		if body, open := expansion_tile(page, th, 2, "Held by the caller", held); open do bf.label(body, "held", {id = 11})
		o.section, o.index = accordion(page, th, 3, titles)
		if o.index >= 0 do bf.label(o.section, titles[o.index], {id = 12, height = 20})
		bf.finish(gui)
		return
	}
	o := fold_build(&gui, th, titles, &held)
	testing.expect(t, !o.tile_open && o.tile.ui == nil && !testutil.has(&gui, 10), "a tile starts closed")
	testing.expect(t, testutil.has(&gui, 11), "the caller's flag opens the second")
	testing.expect(t, o.index == -1 && o.section.ui == nil, "an accordion starts with none open")
	testutil.click(&gui, 1)
	testutil.click(&gui, 2)
	o = fold_build(&gui, th, titles, &held)
	testing.expect(t, o.tile_open && testutil.has(&gui, 10) && !held && !testutil.has(&gui, 11))
	testutil.key(&gui, .Tab, shift = true)
	testing.expect_value(t, bf.focused(&gui), u64(1))
	testutil.key(&gui, .Enter)
	o = fold_build(&gui, th, titles, &held)
	testing.expect(t, !o.tile_open)
	for c in ([]struct {click, want: int}{{1, 1}, {2, 2}, {2, -1}, {0, 0}}) {
		testutil.click(&gui, bf.sub(3, core.Part.Item, u64(c.click)))
		o = fold_build(&gui, th, titles, &held)
		testing.expectf(t, o.index == c.want, "click %d: open %d, want %d", c.click, o.index, c.want)
		testing.expect_value(t, testutil.has(&gui, 12), c.want >= 0)
		if c.want < 0 do continue
		head, body := testutil.rect_of(&gui, bf.sub(3, core.Part.Item, u64(c.want))), testutil.rect_of(&gui, 12)
		testing.expect(t, body.y >= head.y + head.h, "the body is under its own title")
		if c.want < 2 do testing.expect(t,
			testutil.rect_of(&gui, bf.sub(3, core.Part.Item, u64(c.want + 1))).y >= body.y + body.h)
	}
}

@(private = "file")
Split_Rig :: struct {
	gui:           bf.UI,
	ratio:         f64,
	o:             Split,
	first, second: bf.Rect,
}

@(test)
studio_center_passes_through_and_slots_clip_when_narrow :: proc(t: ^testing.T) {
	r := Studio_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	studio_build(&r, 640, 480)
	canvas, left, center, right := bf.bounds(r.s.canvas), bf.bounds(r.s.left), bf.bounds(r.s.center), bf.bounds(r.s.right)
	testing.expect_value(t, canvas, bf.Rect{0, 0, 640, 480})
	testing.expect(t, left.w == 180 && right.w == 180 && right.x + right.w == 632)
	testing.expect(t, center.x > left.x + left.w && center.x + center.w < right.x && center.w > 200)
	testing.expect(t, testutil.rect_of(gui, 5).y == 8 && testutil.rect_of(gui, 6).y + 24 == 472)
	testutil.click_at(gui, center.x + center.w / 2, center.y + center.h / 2)
	testing.expect_value(t, bf.hovered(gui), u64(1))
	testing.expect_value(t, r.downs, 1)
	glass_at := testutil.rect_of(gui, 4)
	testutil.click_at(gui, glass_at.x + 20, glass_at.y + 20)
	testing.expect_value(t, bf.hovered(gui), u64(4))
	testutil.click_at(gui, left.x + 20, left.y + 10)
	testing.expect_value(t, r.downs, 1)
	testutil.click(gui, 3)
	testing.expect_value(t, r.downs, 1)
	testutil.click_at(gui, left.x + 20, left.y + left.h - 10)
	testing.expect_value(t, r.downs, 2)
	studio_build(&r, 220, 200)
	canvas, left, right = bf.bounds(r.s.canvas), bf.bounds(r.s.left), bf.bounds(r.s.right)
	testing.expect_value(t, canvas, bf.Rect{0, 0, 220, 200})
	testing.expect(t, left.x >= 8 && left.w < 180 && right.w < 180 && right.x >= left.x + left.w)
	testing.expectf(t, right.x + right.w <= 212, "right slot ends at %v", right.x + right.w)
	testing.expect(t, bf.bounds(r.s.center).w >= 0)
	testing.expect(t, testutil.rect_of(gui, 6).y + 24 <= 192)
}

@(private = "file")
split_build :: proc(r: ^Split_Rig) {
	o := r.o
	o.ratio = &r.ratio
	first, second := split_pane(test_page(&r.gui, 405, 300), core.dark_theme(), 1, o)
	bf.finish(&r.gui)
	r.first, r.second = bf.bounds(first), bf.bounds(second)
}

@(test)
split_pane_drags_clamps_steps_and_rolls_back :: proc(t: ^testing.T) {
	r := Split_Rig{gui = testutil.test_ui(t), ratio = 0.5}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	split_build(&r)
	// 400 of the 405 are the panes; the divider takes five.
	testing.expect_value(t, r.first, bf.Rect{0, 0, 200, 300})
	testing.expect_value(t, r.second, bf.Rect{205, 0, 200, 300})
	press_move(gui, 202, 100, 101.25, 100)
	testing.expect_value(t, r.ratio, 0.25)
	testutil.point(gui, .Up, 101.25, 100)
	split_build(&r)
	testing.expect(t, r.ratio == 0.25 && testutil.near(r.first.w, 100))
	// After a rebuild the divider is under the pointer: the release rolls back, the click commits.
	press_move(gui, 102, 100, 303.75, 100)
	split_build(&r)
	testing.expect(t, testutil.near(r.first.w, 300))
	testutil.point(gui, .Up, 303.75, 100)
	testing.expect_value(t, r.ratio, 0.75)
	for c in ([]struct {
		min, max: f64,
		x: f32,
		want: f64,
	}{
		{0, 0, 0, 0.1}, {0, 0, 405, 0.9}, {0.3, 0.6, 0, 0.3}, {0.3, 0.6, 405, 0.6},
	}) {
		r.ratio, r.o = 0.5, {min = c.min, max = c.max}
		split_build(&r)
		press_move(gui, 202, 100, c.x, 100)
		testutil.point(gui, .Up, c.x, 100)
		testing.expectf(t, r.ratio == c.want, "%v..%v at %v: got %v", c.min, c.max, c.x, r.ratio)
	}
	Loss :: enum {Escape, Blur, Capture}
	r.o = {}
	for loss in Loss {
		r.ratio = 0.5
		split_build(&r)
		press_move(gui, 202, 100, 81, 100)
		testing.expectf(t, r.ratio == 0.2, "%v: preview", loss)
		switch loss {
		case .Escape: testutil.key(gui, .Escape)
		case .Blur:   bf.dispatch(gui, {kind = .Blur})
		case .Capture:
			gui.state.pressed = 0
			testutil.point(gui, .Move, 202, 150)
		}
		testing.expectf(t, r.ratio == 0.5, "%v: got %v", loss, r.ratio)
		testutil.point(gui, .Up, 81, 200)
		split_build(&r)
		testing.expectf(t, r.ratio == 0.5 && r.first.w == 200, "%v: after rebuild", loss)
	}
	testing.expect(t, bf.focus(gui, 1))
	testutil.key(gui, .Right)
	testing.expect_value(t, r.ratio, 0.52)
	testutil.key(gui, .Up)
	testutil.key(gui, .Left)
	testing.expect_value(t, r.ratio, 0.48)
	r.ratio = 0
	r.ratio /= r.ratio
	split_build(&r)
	testing.expect_value(t, r.ratio, 0.5)
	// A NaN ratio lands on the nearest limit, not on a half that the limits exclude.
	r.ratio = math.nan_f64()
	r.o = {min = 0.6, max = 0.9}
	split_build(&r)
	testing.expect_value(t, r.ratio, 0.6)
	first, second := split_pane(test_page(gui, 300, 405), core.dark_theme(), 2, {vertical = true})
	bf.finish(gui)
	testing.expect_value(t, bf.bounds(first), bf.Rect{0, 0, 300, 200})
	testing.expect_value(t, bf.bounds(second), bf.Rect{0, 205, 300, 200})
	press_move(gui, 100, 202, 290, 101.25)
	testutil.point(gui, .Up, 290, 101.25)
	first, _ = split_pane(test_page(gui, 300, 405), core.dark_theme(), 2, {vertical = true})
	bf.finish(gui)
	testing.expect(t, testutil.near(bf.bounds(first).h, 100))
}

@(private = "file")
Studio_Rig :: struct {
	gui:   bf.UI,
	downs: int,
	s:     Studio,
}

@(private = "file")
studio_build :: proc(r: ^Studio_Rig, w, h: f32) {
	th := core.dark_theme()
	r.s = studio(test_page(&r.gui, w, h), th, 1, 0,
		{user = r, on_event = proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
		if ev.kind == .Down do (cast(^Studio_Rig)user).downs += 1
		return ev.kind == .Down
	}})
	body, _, _ := overlays.panel(r.s.left, th, 2, "Outline", {style = {width = 180}})
	controls.button(body, th, 3, "Add")
	overlays.glass(r.s.right, th, 4, {width = 180, height = 120})
	bf.label(r.s.top, "Top", {id = 5, height = 24})
	bf.label(r.s.bottom, "Bottom", {id = 6, height = 24})
	bf.finish(&r.gui)
}

@(private = "file")
close_hit :: proc(user: rawptr, index: int) {
	h := cast(^testutil.Hits)user
	h.n, h.id = h.n + 1, u64(index)
}

@(private = "file")
dirty_tabs_build :: proc(gui: ^bf.UI, th: core.Theme, sel: ^int, picks, closes: ^testutil.Hits, view, disabled: bool) {
	o := Tabs{dirty = {false, true}, user = closes, on_close = close_hit,
		style = {disabled = disabled, on_click = testutil.hit, user = picks}}
	if view do tab_view(test_page(gui), th, 1, {"One", "Two"}, sel, o)
	else do tab_bar(test_page(gui), th, 1, {"One", "Two"}, sel, o)
	bf.finish(gui)
}

@(private = "file")
close_tabs_build :: proc(gui: ^bf.UI, th: core.Theme, sel: ^int, closes: ^testutil.Hits, on_close: bool) {
	o := Tabs{user = closes}
	if on_close do o.on_close = close_hit
	tab_bar(test_page(gui), th, 1, {"One", "Two"}, sel, o)
	bf.finish(gui)
}

@(test)
tabs_dirty_disabled_close_focus_and_dialog :: proc(t: ^testing.T) {
	gui, th := layout_open(t)
	defer bf.destroy(&gui)
	sel := 0
	picks, closes := testutil.Hits{}, testutil.Hits{}
	for view in ([]bool{false, true}) {
		sel, picks, closes = 0, {}, {}
		dirty_tabs_build(&gui, th, &sel, &picks, &closes, view, false)
		testing.expect_value(t, testutil.count_color(gui.quads, th.colors.warning), 1)
		testutil.click(&gui, bf.sub(1, core.Part.Close, 1))
		dirty_tabs_build(&gui, th, &sel, &picks, &closes, view, false)
		testing.expect(t, closes == testutil.Hits{1, 1} && picks.n == 0 && sel == 0)
		testutil.click(&gui, bf.sub(1, core.Part.Item, 1))
		testing.expect(t, sel == 1 && picks.n == 1)
	}
	sel, picks, closes = 0, {}, {}
	dirty_tabs_build(&gui, th, &sel, &picks, &closes, true, true)
	testutil.click(&gui, bf.sub(1, core.Part.Item, 1))
	testutil.click(&gui, bf.sub(1, core.Part.Close, 1))
	testing.expect(t, sel == 0 && picks.n == 0 && closes.n == 0)
	sel, closes = 0, {}
	close_tabs_build(&gui, th, &sel, &closes, true)
	testing.expect(t, bf.focus(&gui, bf.sub(1, core.Part.Item, 0)))
	close_tabs_build(&gui, th, &sel, &closes, true)
	testutil.click(&gui, bf.sub(1, core.Part.Close, 1))
	testing.expect(t, closes == testutil.Hits{1, 1} && bf.focused(&gui) == bf.sub(1, core.Part.Item, 0) && sel == 0)
	for c in ([]struct {
		item: int,
		key: input.Key,
		ctrl, on_close: bool,
		want: testutil.Hits,
	} {
		{1, .Delete, false, true, {2, 1}}, {0, .W, true, true, {3, 0}}, {1, .Delete, false, false, {3, 0}},
	}) {
		close_tabs_build(&gui, th, &sel, &closes, c.on_close)
		testing.expect(t, bf.focus(&gui, bf.sub(1, core.Part.Item, u64(c.item))))
		close_tabs_build(&gui, th, &sel, &closes, c.on_close)
		testutil.key(&gui, c.key, ctrl = c.ctrl)
		testing.expect_value(t, closes, c.want)
	}
	open := true
	sel, closes = 0, {}
	dialog_build :: proc(gui: ^bf.UI, th: core.Theme, open: ^bool, sel: ^int, closes: ^testutil.Hits) {
		_ = test_page(gui) // dialog builds on the page the frame begins
		body, footer, visible := overlays.dialog(gui, th, 5, open, "Tabs")
		if visible {
			tab_bar(body, th, 1, {"One", "Two"}, sel, Tabs{user = closes, on_close = close_hit})
			controls.button(footer, th, 2, "Done")
		}
		bf.finish(gui)
	}
	dialog_build(&gui, th, &open, &sel, &closes) // the dialog opens and takes the focus
	dialog_build(&gui, th, &open, &sel, &closes)
	testing.expect(t, bf.focus(&gui, bf.sub(1, core.Part.Item, 0)))
	dialog_build(&gui, th, &open, &sel, &closes)
	testutil.click(&gui, bf.sub(1, core.Part.Close, 1))
	testing.expect(t, closes == testutil.Hits{1, 1} && bf.focused(&gui) == bf.sub(1, core.Part.Item, 0) && open)
}
