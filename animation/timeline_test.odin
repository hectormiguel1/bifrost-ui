#+test
#+build !js
package ui_animation

import bf "shared:bifrost"
import "core:testing"
import "../core"
import "../testutil"

@(private = "file")
Edit_Report :: struct {
	phase: core.Phase,
	clip:  int,
}

@(private = "file")
Timeline_Rig :: struct {
	gui:               bf.UI,
	clips:             [3]Clip,
	count, head, n:    int,
	playhead, snap:    f64,
	view:              [2]f64,
	kept, no_lanes, off: bool,
	hits:              testutil.Hits,
	reports:           [32]Edit_Report,
}

@(private = "file")
START :: [3]Clip{
	{lane = 0, start = 10, length = 20, label = "Intro"},
	{lane = 1, start = 50, length = 10, label = "Hit", tone = .Success},
	{lane = 1, start = 80, length = 10, label = "Fixed", locked = true},
}

@(private = "file")
lanes := [2]string{"A", "B"}

@(private = "file")
timeline_build :: proc(r: ^Timeline_Rig) {
	t := Timeline{
		lanes = lanes[:0] if r.no_lanes else lanes[:], clips = r.clips[:r.count], length = 100,
		playhead = &r.playhead, snap = r.snap, user = r,
		on = proc(user: rawptr, phase: core.Phase, clip: int) {
			r := cast(^Timeline_Rig)user
			r.reports[r.n] = {phase, clip}
			r.n += 1
		},
	}
	if r.off do t.style = {disabled = true}
	if r.head > 0 {
		t.lane_head = proc(slot: bf.Element, lane: int, user: rawptr) {
			r := cast(^Timeline_Rig)user
			if r.head == 2 do bf.label(slot, "M", {id = 50 + u64(lane), on_click = testutil.hit, user = &r.hits})
			else do bf.label(slot, "Head")
		}
	}
	if !r.kept do t.view = &r.view
	timeline(test_page(&r.gui, 596, 300), core.dark_theme(), 1, t)
	bf.finish(&r.gui)
}

@(private = "file")
reset :: proc(r: ^Timeline_Rig) {
	r.clips, r.count, r.n = START, 3, 0
	timeline_build(r)
}

@(private = "file")
clip_id :: proc(i: int) -> u64 { return bf.sub(1, core.Part.Clip, u64(i)) }

@(private = "file")
any_phase :: proc(r: ^Timeline_Rig, phase: core.Phase) -> bool {
	for rep in r.reports[:r.n] do if rep.phase == phase do return true
	return false
}

@(private = "file")
pack_build :: proc(gui: ^bf.UI, clips: []Clip, w: f32 = 596) {
	timeline(test_page(gui, w, 300), core.dark_theme(), 1, Timeline{lanes = lanes[:], clips = clips, length = 100})
	bf.finish(gui)
}

@(test)
timeline_moves_trims_rolls_back_scrubs_pans_and_zooms :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	reset(&r)
	clip := testutil.rect_of(gui, clip_id(0))
	testing.expect(t, testutil.near(clip.x, 146) && testutil.near(clip.w, 100) && clip.y == 30 && clip.h == 24)
	testing.expect(t, testutil.rect_of(gui, clip_id(1)).y == 58 && !testutil.has(gui, clip_id(2)))
	for c in ([]struct {
		x, dx: f32,
		snap, start, length: f64,
	}{
		{196, 50, 0, 20, 20}, {196, -400, 0, 0, 20}, {196, 900, 0, 80, 20}, {148, 25, 0, 15, 15},
		{244, 50, 0, 10, 30}, {244, -300, 0, 10, 1}, {196, 37, 5, 15, 20}, {244, 12, 5, 10, 20},
	}) {
		r.snap = c.snap
		reset(&r)
		press_move(gui, c.x, 42, c.x + c.dx, 42)
		testutil.point(gui, .Move, c.x + c.dx, 200)
		testutil.point(gui, .Up, c.x + c.dx, 200)
		got := r.clips[0]
		testing.expectf(t, abs(got.start - c.start) < 1e-3 && abs(got.length - c.length) < 1e-3,
			"press %v by %v: start %v length %v", c.x, c.dx, got.start, got.length)
		testing.expectf(t, r.reports[r.n - 1] == Edit_Report{.Commit, 0} && !any_phase(&r, .Cancel),
			"press %v: %v", c.x, r.reports[:r.n])
	}
	r.snap = 0
	reset(&r)
	press_move(gui, 196, 42, 206, 42)
	testing.expect_value(t, r.clips[0].start, 12)
	testutil.point(gui, .Up, 206, 42)
	testing.expect(t, r.clips[0].start == 12 && r.n == 3 && r.reports[2] == Edit_Report{.Commit, 0} &&
		!any_phase(&r, .Cancel))
	reset(&r)
	testing.expect(t, bf.focus(gui, clip_id(0)))
	testutil.key(gui, .Right)
	testing.expect_value(t, r.clips[0].start, 11)
	r.snap = 0
	Loss :: enum {Escape, Blur, Rebuild}
	for c in ([]struct {
		x, y: f32,
		start, length, playhead: f64,
	}{
		{196, 42, 20, 20, 0}, {148, 42, 20, 10, 0}, {244, 42, 10, 30, 0}, {346, 14, 10, 20, 60},
	}) {
		for loss in Loss {
			r.playhead = 25
			reset(&r)
			press_move(gui, c.x, c.y, c.x + 50, c.y)
			live := r.clips[0]
			testing.expectf(t, live.start == c.start && live.length == c.length,
				"%v at %v: preview %v %v", loss, c.x, live.start, live.length)
			if c.playhead != 0 do testing.expect_value(t, r.playhead, c.playhead)
			switch loss {
			case .Escape: testutil.key(gui, .Escape)
			case .Blur:   bf.dispatch(gui, {kind = .Blur})
			case .Rebuild:
				bf.invalidate(gui)
				timeline_build(&r)
			}
			testing.expectf(t, r.clips == START && r.playhead == 25,
				"%v at %v: clip %v %v, playhead %v", loss, c.x, r.clips[0].start, r.clips[0].length, r.playhead)
			testing.expectf(t, r.reports[r.n - 1].phase == .Cancel && !any_phase(&r, .Commit),
				"%v at %v: %v", loss, c.x, r.reports[:r.n])
			testutil.point(gui, .Up, 300, 250)
			timeline_build(&r)
			testing.expectf(t, r.clips == START && r.playhead == 25, "%v at %v: after rebuild", loss, c.x)
		}
	}
	reset(&r)
	r.snap = 10
	timeline_build(&r)
	press_at(gui, 346, 14)
	testing.expect_value(t, r.playhead, 50)
	testutil.point(gui, .Move, 212, 14)
	testing.expect_value(t, r.playhead, 20)
	testutil.point(gui, .Move, 0, 200)
	testutil.point(gui, .Up, 0, 200)
	testing.expect(t, r.playhead == 0 && r.reports[r.n - 1] == Edit_Report{.Commit, -1})
	testutil.key(gui, .Right)
	testing.expect_value(t, r.playhead, 10)
	testing.expect_value(t, testutil.count_color(gui.quads, core.dark_theme().colors.warning), 3)
	for c in ([]struct {
		dy, x: f32,
		ctrl: bool,
		want: [2]f64,
	}{
		{-1, 346, false, {0, 100}}, {1, 346, true, {7.5, 92.5}}, {-1, 346, false, {15, 100}},
		{1, 346, false, {6.5, 91.5}}, {1, 96, true, {6.5, 78.75}}, {-40, 346, true, {0, 100}},
	}) {
		bf.dispatch(gui, {kind = .Scroll, x = c.x, y = 42, dy = c.dy, ctrl = c.ctrl})
		testing.expectf(t, abs(r.view[0] - c.want[0]) < 1e-6 && abs(r.view[1] - c.want[1]) < 1e-6,
			"wheel %v ctrl %v: view %v", c.dy, c.ctrl, r.view)
		timeline_build(&r)
	}
	r.view = {40, 100}
	timeline_build(&r)
	testing.expect(t, !testutil.has(gui, clip_id(0)) && testutil.has(gui, clip_id(1)))
	r.snap = 0
	reset(&r)
	at := testutil.rect_of(gui, clip_id(1))
	press_move(gui, at.x + 40, 70, at.x + 90, 70)
	testutil.point(gui, .Up, at.x + 90, 200)
	testing.expect(t, abs(r.clips[1].start - 56) < 1e-3)
	r.view = {70, 20}
	timeline_build(&r)
	testing.expect_value(t, r.view, [2]f64{0, 100})
	r.kept, r.view = true, {1, 2}
	reset(&r)
	testing.expect_value(t, bf.kept(gui, bf.sub(1, core.Part.Body), [2]f64)^, [2]f64{0, 100})
	testing.expect(t, testutil.near(testutil.rect_of(gui, clip_id(0)).w, 100) && r.view == [2]f64{1, 2})
}

@(test)
timeline_cancels_drags_whose_clip_moves_away_and_shifted_drags :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	Removal :: enum {Scrolled, Lane_Gone, Locked}
	for how in Removal {
		r.view, r.no_lanes = {0, 100}, false
		reset(&r)
		px, dx, want := f32(196), f32(100), f64(30)
		press_move(gui, px, 42, px + dx, 42)
		testing.expectf(t, abs(r.clips[0].start - want) < 1e-3, "%v: preview %v", how, r.clips[0].start)
		switch how {
		case .Scrolled:  r.view = {70, 100}
		case .Lane_Gone: r.no_lanes = true
		case .Locked:    r.clips[0].locked = true
		}
		timeline_build(&r)
		testing.expectf(t, r.clips[0].start == 10 && r.clips[0].length == 20, "%v: restored, got %v", how, r.clips[0])
		testing.expectf(t, r.reports[r.n - 1] == Edit_Report{.Cancel, 0}, "%v: %v", how, r.reports[:r.n])
		testutil.point(gui, .Up, px + dx, 200)
		testing.expectf(t, !any_phase(&r, .Commit), "%v: no commit", how)
	}
	r.no_lanes = false
	for with_ids in ([]bool{false, true}) {
		for end in Drag_End {
			reset(&r)
			if with_ids {
				for &c, i in r.clips do c.id = u64(11 + i)
				timeline_build(&r)
			}
			press_move(gui, 196, 42, 246, 42)
			testing.expect_value(t, r.clips[0].start, 20)
			want := r.clips[1]
			r.clips = {r.clips[1], r.clips[2], {lane = -1}}
			r.n = 0
			finish_drag(gui, end, 296, 42, 296, 200)
			testing.expectf(t, r.clips[0] == want,
				"%v ids %v: clip 0 is now %v", end, with_ids, r.clips[0])
			testing.expectf(t, r.n == 0, "%v: reported %v", end, r.reports[:r.n])
			testutil.point(gui, .Up, 296, 200)
		}
	}
	r.clips = START
	r.clips[1].length = 0
	r.count = 3
	timeline_build(&r)
	testing.expect_value(t, testutil.rect_of(gui, clip_id(1)).w, f32(8))
	testing.expect(t, !testutil.has(gui, bf.sub(1, core.Part.Clip, 9)) && testutil.shown(gui, "Hit") == 0)
	reset(&r)
	testutil.point(gui, .Down, 196, 42)
	testutil.point(gui, .Move, 246, 42)
	testing.expect_value(t, r.clips[0].start, 20)
	testutil.point(gui, .Down, 371, 70)
	testing.expect(t, r.clips[0] == START[0] && r.reports[r.n - 2] == Edit_Report{.Cancel, 0} &&
		r.reports[r.n - 1] == Edit_Report{.Preview, 1})
	testutil.point(gui, .Up, 421, 70)
	testing.expect(t, r.clips[1].start == 60 && r.reports[r.n - 1] == Edit_Report{.Commit, 1})
	r.count, r.view = 0, {100, 110}
	timeline_build(&r)
	testing.expect(t, r.view == [2]f64{99.9, 100} && core.valid_span(r.view))
	r.head, r.count, r.off, r.hits, r.view = 2, 1, false, {}, {0, 100}
	r.clips = {{lane = 0, start = 10, length = 20, label = "Intro"}, {}, {}}
	timeline_build(&r)
	testutil.click(gui, 50)
	testing.expect_value(t, r.hits.n, 1)
	r.off = true
	timeline_build(&r)
	testutil.click(gui, 50)
	testing.expect_value(t, r.hits.n, 1)
}

@(test)
timeline_packs_clips_at_pixel_positions :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	clips := [?]Clip{
		{lane = 0, start = 0, length = 10, label = "A"}, {lane = 0, start = 10, length = 10, label = "B"},
		{lane = 0, start = 15, length = 10, label = "C"}, {lane = 0, start = 50, length = 0},
		{lane = 0, start = 90, length = 10, label = "D"},
	}
	pack_build(&gui, clips[:])
	pack_build(&gui, clips[:])
	a, b := testutil.rect_of(&gui, clip_id(0)), testutil.rect_of(&gui, clip_id(1))
	c, key := testutil.rect_of(&gui, clip_id(2)), testutil.rect_of(&gui, clip_id(3))
	testing.expect(t, testutil.near(a.x, 96) && testutil.near(a.w, 50) &&
		testutil.near(b.x, a.x + a.w) && testutil.near(b.w, 50))
	testing.expect(t, testutil.near(c.x, 171) && testutil.near(c.w, 50) &&
		testutil.near(key.x, 96 + 246) && testutil.near(key.w, 8))
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(4)).x, 96 + 450))
}
