#+build !js
package ui_animation

import bf "bifrost:."
import "core:math"
import "core:testing"
import "../core"
import "../overlays"
import "../testutil"

@(private = "file")
Edit_Report :: struct {
	phase: core.Phase,
	clip:  int,
}

// A hundred units over 500 pixels right of a 96 pixel header: five pixels a unit.
// The ruler is the top 28 pixels and each lane the next 28.
@(private = "file")
Timeline_Rig :: struct {
	gui:      bf.UI,
	clips:    [3]Clip,
	count:    int, // clips in use, the front of clips
	playhead: f64,
	view:     [2]f64,
	snap:     f64,
	kept:     bool, // the timeline keeps its own view
	no_lanes: bool, // lanes gone, so every clip is on a bad lane
	head:     int, // lane header fill: 0 none, 1 label, 2 clickable label
	off:      bool, // timeline disabled
	hits:     testutil.Hits,
	reports:  [32]Edit_Report,
	n:        int,
}

@(private = "file")
START :: [3]Clip {
	{lane = 0, start = 10, length = 20, label = "Intro"},
	{lane = 1, start = 50, length = 10, label = "Hit", tone = .Success},
	{lane = 1, start = 80, length = 10, label = "Fixed", locked = true},
}

@(private = "file")
lanes := [2]string{"A", "B"}

@(private = "file")
timeline_build :: proc(r: ^Timeline_Rig) {
	t := Timeline {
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
clip_id :: proc(i: int) -> u64 {
	return bf.sub(1, core.Part.Clip, u64(i))
}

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
	clip, ruler := testutil.rect_of(gui, clip_id(0)), testutil.rect_of(gui, bf.sub(1, core.Part.Ruler))
	testing.expect_value(t, ruler, bf.Rect{96, 0, 500, 28})
	testing.expect(t, testutil.near(clip.x, 146) && testutil.near(clip.w, 100) && clip.y == 30 && clip.h == 24,
		"a clip spans its time on its lane")
	testing.expect(t, testutil.rect_of(gui, clip_id(1)).y == 58 && !testutil.has(gui, clip_id(2)),
		"a locked clip is not a target")
	for c in ([]struct {
		x, dx: f32,
		snap: f64,
		start, length: f64,
	} {
		{196, 50, 0, 20, 20}, {196, -400, 0, 0, 20}, {196, 900, 0, 80, 20}, {148, 25, 0, 15, 15}, {148, 300, 0, 29, 1},
		{244, 50, 0, 10, 30}, {244, 900, 0, 10, 90}, {244, -300, 0, 10, 1}, {196, 37, 5, 15, 20}, {244, 12, 5, 10, 20},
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
		testing.expect(t, r.clips[1] == START[1] && r.clips[2] == START[2])
	}
	r.snap = 0
	reset(&r)
	press_move(gui, 196, 42, 206, 42)
	testing.expect_value(t, r.clips[0].start, 12)
	testutil.point(gui, .Up, 206, 42)
	testing.expect(t, r.clips[0].start == 12 && r.n == 3 && r.reports[2] == Edit_Report{.Commit, 0} &&
		!any_phase(&r, .Cancel))
	reset(&r)
	press_move(gui, 520, 70, 420, 70)
	testutil.point(gui, .Up, 420, 200)
	testing.expect(t, r.clips == START && r.n == 0)
	reset(&r)
	testing.expect(t, bf.focus(gui, clip_id(0)))
	testutil.key(gui, .Right)
	testing.expect_value(t, r.clips[0].start, 11)
	r.snap = 5
	timeline_build(&r)
	for _ in 0 ..< 3 do testutil.key(gui, .Left)
	testing.expect(t, r.clips[0].start == 0 && r.clips[0].length == 20)
	r.clips[0].start, r.clips[1].length, r.playhead = math.nan_f64(), math.inf_f64(1), math.nan_f64()
	timeline_build(&r)
	testing.expect(t, r.clips[0].start == 0 && r.clips[1].length == 50 && r.playhead == 0)
	r.snap = 0
	Loss :: enum {Escape, Blur, Capture, Rebuild, Press_Elsewhere}
	for c in ([]struct {
		x, y: f32,
		start, length, playhead: f64,
	} {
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
			case .Escape:          testutil.key(gui, .Escape)
			case .Blur:            bf.dispatch(gui, {kind = .Blur})
			case .Press_Elsewhere: testutil.point(gui, .Down, 300, 250)
			case .Rebuild:
				bf.invalidate(gui)
				timeline_build(&r)
			case .Capture:
				// The press is gone without a word, as after a relayout; the next move finds out.
				gui.state.pressed = 0
				testutil.point(gui, .Move, c.x, c.y)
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
	testing.expect_value(t, testutil.count_color(gui.quads,
		core.dark_theme().colors.warning), 3) // the ruler's marker and a line on each lane
	nan := f32(math.nan_f64())
	for c in ([]struct {
		dy: f32,
		ctrl: bool,
		x: f32,
		want: [2]f64,
	} {
		{-1, false, 346, {0, 100}}, {1, true, 346, {7.5, 92.5}}, {-1, false, 346, {15, 100}}, {1, false, 346, {6.5, 91.5}},
		{nan, true, 346, {6.5, 91.5}}, {nan, false, 346, {6.5, 91.5}}, {1, true, 96, {6.5, 78.75}},
		{-40, true, 346, {0, 100}},
		{400, true, 346, {49.95, 50.05}},
	}) {
		bf.dispatch(gui, {kind = .Scroll, x = c.x, y = 42, dy = c.dy, ctrl = c.ctrl})
		testing.expectf(t, abs(r.view[0] - c.want[0]) < 1e-6 && abs(r.view[1] - c.want[1]) < 1e-6,
			"wheel %v ctrl %v: view %v", c.dy, c.ctrl, r.view)
		timeline_build(&r)
	}
	r.view = {5, 55}
	timeline_build(&r)
	clip = testutil.rect_of(gui, clip_id(0))
	testing.expect(t, testutil.near(clip.x, 146) && testutil.near(clip.w, 200))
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
	r.kept = true
	r.view = {1, 2}
	reset(&r)
	testing.expect_value(t, bf.kept(gui, bf.sub(1, core.Part.Body), [2]f64)^, [2]f64{0, 100})
	testing.expect(t, testutil.near(testutil.rect_of(gui, clip_id(0)).w, 100) && r.view == [2]f64{1, 2})
}

@(test)
timeline_cancels_drags_whose_clip_moves_away_and_shifted_drags :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	Removal :: enum {Scrolled, Lane_Gone, Locked, Packed_Locked}
	for how in Removal {
		r.view, r.no_lanes = {0, 100}, false
		reset(&r)
		px, dx, want := f32(196), f32(100), f64(30)
		if how == .Packed_Locked {
			timeline_build(&r)
			c := testutil.rect_of(gui, clip_id(0))
			px, dx, want = c.x + c.w / 2, 20, 14
		}
		press_move(gui, px, 42, px + dx, 42)
		testing.expectf(t, abs(r.clips[0].start - want) < 1e-3, "%v: preview %v", how, r.clips[0].start)
		switch how {
		case .Scrolled:       r.view = {70, 100}
		case .Lane_Gone:      r.no_lanes = true
		case .Locked, .Packed_Locked: r.clips[0].locked = true
		}
		timeline_build(&r)
		testing.expectf(t, r.clips[0].start == 10 && r.clips[0].length == 20, "%v: restored, got %v", how, r.clips[0])
		testing.expectf(t, r.reports[r.n - 1] == Edit_Report{.Cancel, 0}, "%v: %v", how, r.reports[:r.n])
		testutil.point(gui, .Up, px + dx, 200)
		testing.expectf(t, !any_phase(&r, .Commit), "%v: no commit", how)
	}
	r.no_lanes = false
	reset(&r)
	press_move(gui, 196, 42, 296, 42)
	r.clips[0].lane = 1
	timeline_build(&r)
	testing.expect_value(t, r.clips[0].start, 30)
	testutil.point(gui, .Up, 296, 200)
	testing.expect(t, !any_phase(&r, .Commit) && !any_phase(&r, .Cancel))
	for equal in ([]bool{false, true}) {
		for with_ids in ([]bool{false, true}) {
			for rebuild in ([]bool{false, true}) {
				if equal && (with_ids || !rebuild) do continue
				for end in Drag_End {
					want := Clip{}
					if equal {
						r.clips = {
						{lane = 0, start = 10, length = 10, label = "Hit"},
						{lane = 0, start = 50, length = 10, label = "Hit"}, {},
					}
						r.count, r.n = 2, 0
						timeline_build(&r)
						press_move(gui, 171, 42, 371, 42)
						testing.expect_value(t, r.clips[0].start, 50)
						r.clips = {r.clips[1], {}, {}}
						r.count = 1
						want = Clip{lane = 0, start = 50, length = 10, label = "Hit"}
					} else {
						reset(&r)
						if with_ids {
							for &c, i in r.clips do c.id = u64(11 + i)
							timeline_build(&r)
						}
						press_move(gui, 196, 42, 246, 42)
						testing.expect_value(t, r.clips[0].start, 20)
						want = r.clips[1]
						r.clips = {r.clips[1], r.clips[2], {lane = -1}}
					}
					if rebuild do timeline_build(&r)
					r.n = 0
					finish_drag(gui, end, 296, 42, 296, 200)
					testing.expectf(t, r.clips[0] == want,
						"%v equal %v ids %v rebuild %v: clip 0 is now %v", end, equal, with_ids, rebuild, r.clips[0])
					testing.expectf(t, r.n == 0, "%v equal %v: reported %v", end, equal, r.reports[:r.n])
					testutil.point(gui, .Up, 296, 200)
				}
			}
		}
	}
	r.clips = START
	r.clips[1].length = 0
	r.count = 3
	timeline_build(&r)
	testing.expect_value(t, testutil.rect_of(gui, clip_id(1)).w, f32(8))
	testing.expect(t, !testutil.has(gui, bf.sub(1, core.Part.Clip, 9)) && testutil.shown(gui, "Hit") == 0,
		"a key has no label")
	m := testutil.rect_of(gui, clip_id(1))
	x := m.x + m.w / 2
	press_move(gui, x, 70, x + 20, 70)
	testutil.point(gui, .Move, x + 20, 200)
	testutil.point(gui, .Up, x + 20, 200)
	testing.expect(t, abs(r.clips[1].start - 54) < 1e-3 && r.clips[1].length == 0, "a key moves as a point")
	testing.expect_value(t, r.reports[r.n - 1], Edit_Report{.Commit, 1})
	reset(&r)
	testutil.point(gui, .Down, 196, 42)
	testutil.point(gui, .Move, 246, 42)
	testing.expect_value(t, r.clips[0].start, 20)
	testutil.point(gui, .Down, 371, 70)
	testing.expect(t, r.clips[0] == START[0] && r.reports[r.n - 2] == Edit_Report{.Cancel, 0} &&
		r.reports[r.n - 1] == Edit_Report{.Preview, 1})
	testutil.point(gui, .Up, 421, 70)
	testing.expect(t, r.clips[1].start == 60 && r.reports[r.n - 1] == Edit_Report{.Commit, 1})
	reset(&r)
	bf.focus(gui, clip_id(1))
	r.count = 1
	timeline_build(&r)
	testutil.key(gui, .Right)
	testutil.key(gui, .Left)
	testing.expect_value(t, r.clips[0], START[0])
	r.count, r.view = 0, {100, 110}
	timeline_build(&r)
	testing.expect(t, r.view == [2]f64{99.9, 100} && core.valid_span(r.view))
	r.head, r.count, r.off, r.hits, r.view = 1, 1, false, {}, {0, 100}
	r.clips = {{lane = 0, start = 10, length = 20, label = "Intro"}, {}, {}}
	timeline_build(&r)
	testing.expect_value(t, testutil.shown(gui, "Head"), 2)
	r.head = 2
	timeline_build(&r)
	testutil.click(gui, 50)
	testing.expect_value(t, r.hits.n, 1)
	r.off = true
	timeline_build(&r)
	testutil.click(gui, 50)
	testing.expect_value(t, r.hits.n, 1)
}

@(test)
timeline_packs_clips_at_pixel_positions_and_in_a_scroll_view :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	clips := [?]Clip {
		{lane = 0, start = 0, length = 10, label = "A"}, {lane = 0, start = 10, length = 10, label = "B"},
		{lane = 0, start = 15, length = 10, label = "C"}, {lane = 0, start = 50, length = 0},
		{lane = 0, start = 90, length = 10, label = "D"},
	}
	pack_build(&gui, clips[:])
	pack_build(&gui, clips[:]) // the first frame lays out by flex and paints the track's width
	a := testutil.rect_of(&gui, clip_id(0))
	b := testutil.rect_of(&gui, clip_id(1))
	c := testutil.rect_of(&gui, clip_id(2))
	key := testutil.rect_of(&gui, clip_id(3))
	testing.expect(t, testutil.near(a.x, 96) && testutil.near(a.w, 50) &&
		testutil.near(b.x, a.x + a.w) && testutil.near(b.w, 50), "touching clips share a row")
	testing.expect(t, testutil.near(c.x, 171) && testutil.near(c.w, 50) &&
		testutil.near(key.x, 96 + 246) && testutil.near(key.w, 8), "overlap row, key centered")
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(4)).x, 96 + 450), "a clip late in the track")
	pack_build(&gui, clips[:], 796)
	pack_build(&gui, clips[:], 796)
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(0)).w, 70) &&
		testutil.near(testutil.rect_of(&gui, clip_id(3)).x, 96 + 346), "resized track settles on the next frame")
	clips[0] = {lane = 0, start = 50, length = 1e-6, label = "Long label"}
	pack_build(&gui, clips[:])
	pack_build(&gui, clips[:])
	w := testutil.rect_of(&gui, clip_id(0)).w
	testing.expectf(t, w > 0 && w < 10, "a micro clip is %v wide", w)
	sclips := [1]Clip{{lane = 0, start = 10, length = 20, label = "Intro"}}
	scroll: bf.Scroll
	build :: proc(gui: ^bf.UI, content_width: f32, scroll: ^bf.Scroll, clips: []Clip) {
		w := content_width + 8 // Keep the same track width beside the scrollbar.
		page := test_page(gui, w, 300)
		box := overlays.scroll_view(bf.div(page, {width = w, height = 40, align = .Stretch}),
			core.dark_theme(), 2, {}, scroll)
		timeline(box, core.dark_theme(), 1, Timeline{lanes = lanes[:], clips = clips, length = 100})
		bf.finish(gui)
	}
	for _ in 0 ..< 2 do build(&gui, 596, &scroll, sclips[:])
	scroll.y = 30 // the ruler is the top 28 pixels, so it is above the view and both lanes are in it
	for _ in 0 ..< 2 do build(&gui, 596, &scroll, sclips[:])
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(0)).x, 146),
		"the clip is laid out at the 500 pixel track")
	for _ in 0 ..< 2 do build(&gui, 1096, &scroll, sclips[:])
	clip := testutil.rect_of(&gui, clip_id(0))
	testing.expectf(t, testutil.near(clip.x, 196) && testutil.near(clip.w, 200),
		"a clip in the resized track: x %v, w %v", clip.x, clip.w)
}
