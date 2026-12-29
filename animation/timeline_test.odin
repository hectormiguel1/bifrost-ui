#+build !js
package ui_animation

import bf "bifrost:."
import "core:math"
import "core:testing"
import "../controls"
import "../core"
import "../overlays"
import "../testutil"

@(private = "file")
Edit_Report :: struct {
	phase: core.Phase,
	clip:  int,
}

// A hundred units of time across 500 pixels to the right of a 96 pixel header: five pixels a
// unit. The ruler is the top 28 pixels and each lane the next 28.
@(private = "file")
Timeline_Rig :: struct {
	gui:      bf.UI,
	clips:    [3]Clip,
	count:    int, // the clips in use, the front of clips
	playhead: f64,
	view:     [2]f64,
	snap:     f64,
	kept:     bool, // the timeline keeps its own view
	no_lanes: bool, // the lanes are gone, so every clip is on a bad lane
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
		lanes = lanes[:0] if r.no_lanes else lanes[:], clips = r.clips[:r.count], length = 100, playhead = &r.playhead, snap = r.snap, user = r,
		on = proc(user: rawptr, phase: core.Phase, clip: int) {
			r := cast(^Timeline_Rig)user
			r.reports[r.n] = {phase, clip}
			r.n += 1
		},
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

// Presses at x on lane 0, moves by dx and releases under the lanes, away from every clip.
@(private = "file")
drag :: proc(r: ^Timeline_Rig, x, dx: f32) {
	testutil.point(&r.gui, .Move, x, 42)
	testutil.point(&r.gui, .Down, x, 42)
	testutil.point(&r.gui, .Move, x + dx, 42)
	testutil.point(&r.gui, .Move, x + dx, 200)
	testutil.point(&r.gui, .Up, x + dx, 200)
}

@(test)
timeline_moves_and_trims_clips :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	reset(&r)
	clip, ruler := testutil.rect_of(gui, clip_id(0)), testutil.rect_of(gui, bf.sub(1, core.Part.Ruler))
	testing.expect_value(t, ruler, bf.Rect{96, 0, 500, 28})
	testing.expect(t, testutil.near(clip.x, 146) && testutil.near(clip.w, 100) && clip.y == 30 && clip.h == 24, "a clip spans its time on its lane")
	testing.expect(t, testutil.rect_of(gui, clip_id(1)).y == 58 && !testutil.has(gui, clip_id(2)), "a locked clip is not a target")

	// Where the press lands picks the part: the body moves, an end trims. Limits hold.
	for c in ([]struct {x, dx: f32, snap: f64, start, length: f64} {
		{196, 50, 0, 20, 20},    // body
		{196, -400, 0, 0, 20},   // stops at the start
		{196, 900, 0, 80, 20},   // and at the end
		{148, 25, 0, 15, 15},    // left end: the right end stays
		{148, 300, 0, 29, 1},    // and never crosses it
		{244, 50, 0, 10, 30},    // right end
		{244, 900, 0, 10, 90},
		{244, -300, 0, 10, 1},
		{196, 37, 5, 15, 20},    // 17.4 snaps to 15
		{244, 12, 5, 10, 20},    // 32.4 snaps back to 30
	}) {
		r.snap = c.snap
		reset(&r)
		drag(&r, c.x, c.dx)
		got := r.clips[0]
		testing.expectf(t, abs(got.start - c.start) < 1e-3 && abs(got.length - c.length) < 1e-3, "press %v by %v: start %v length %v", c.x, c.dx, got.start, got.length)
		testing.expectf(t, r.reports[r.n - 1] == Edit_Report{.Commit, 0} && !any_phase(&r, .Cancel), "press %v: %v", c.x, r.reports[:r.n])
		testing.expect(t, r.clips[1] == START[1] && r.clips[2] == START[2])
	}
	r.snap = 0

	// A release over the clip commits, with no cancel before it.
	reset(&r)
	testutil.point(gui, .Move, 196, 42)
	testutil.point(gui, .Down, 196, 42)
	testutil.point(gui, .Move, 206, 42)
	testing.expect_value(t, r.clips[0].start, 12)
	testutil.point(gui, .Up, 206, 42)
	testing.expect_value(t, r.clips[0].start, 12)
	testing.expect_value(t, r.n, 3)
	testing.expect_value(t, r.reports[2], Edit_Report{.Commit, 0})
	testing.expect(t, !any_phase(&r, .Cancel))

	// A locked clip takes nothing.
	reset(&r)
	testutil.point(gui, .Move, 520, 70)
	testutil.point(gui, .Down, 520, 70)
	testutil.point(gui, .Move, 420, 70)
	testutil.point(gui, .Up, 420, 200)
	testing.expect(t, r.clips == START && r.n == 0)

	// Arrows nudge the focused clip by a hundredth, or by the snap, inside the timeline.
	reset(&r)
	testing.expect(t, bf.focus(gui, clip_id(0)))
	testutil.key(gui, .Right)
	testing.expect_value(t, r.clips[0].start, 11)
	r.snap = 5
	timeline_build(&r)
	testutil.key(gui, .Left)
	testutil.key(gui, .Left)
	testutil.key(gui, .Left)
	testing.expect_value(t, r.clips[0].start, 0)
	testing.expect_value(t, r.clips[0].length, 20)

	// Numbers that are not usable are cleaned when built.
	r.clips[0].start, r.clips[1].length, r.playhead = math.nan_f64(), math.inf_f64(1), math.nan_f64()
	timeline_build(&r)
	testing.expect(t, r.clips[0].start == 0 && r.clips[1].length == 50 && r.playhead == 0)
}

@(test)
timeline_rolls_back_every_lost_drag :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	Loss :: enum {Escape, Blur, Capture, Rebuild, Press_Elsewhere}
	// A move, a trim of each end, and a scrub of the playhead on the ruler.
	for c in ([]struct {x, y: f32, start, length, playhead: f64} {
		{196, 42, 20, 20, 0}, {148, 42, 20, 10, 0}, {244, 42, 10, 30, 0}, {346, 14, 10, 20, 60},
	}) {
		for loss in Loss {
			r.playhead = 25
			reset(&r)
			testutil.point(gui, .Move, c.x, c.y)
			testutil.point(gui, .Down, c.x, c.y)
			testutil.point(gui, .Move, c.x + 50, c.y)
			live := r.clips[0]
			testing.expectf(t, live.start == c.start && live.length == c.length, "%v at %v: preview %v %v", loss, c.x, live.start, live.length)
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
			testing.expectf(t, r.clips == START && r.playhead == 25, "%v at %v: clip %v %v, playhead %v", loss, c.x, r.clips[0].start, r.clips[0].length, r.playhead)
			testing.expectf(t, r.reports[r.n - 1].phase == .Cancel && !any_phase(&r, .Commit), "%v at %v: %v", loss, c.x, r.reports[:r.n])
			testutil.point(gui, .Up, 300, 250)
			timeline_build(&r)
			testing.expectf(t, r.clips == START && r.playhead == 25, "%v at %v: after rebuild", loss, c.x)
		}
	}
}

@(test)
timeline_scrubs_pans_and_zooms :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	reset(&r)
	// The ruler scrubs the playhead, snapped, and reports clip -1.
	r.snap = 10
	timeline_build(&r)
	testutil.point(gui, .Move, 346, 14)
	testutil.point(gui, .Down, 346, 14)
	testing.expect_value(t, r.playhead, 50)
	testutil.point(gui, .Move, 212, 14)
	testing.expect_value(t, r.playhead, 20)
	testutil.point(gui, .Move, 0, 200)
	testutil.point(gui, .Up, 0, 200)
	testing.expect_value(t, r.playhead, 0)
	testing.expect_value(t, r.reports[r.n - 1], Edit_Report{.Commit, -1})
	testutil.key(gui, .Right)
	testing.expect_value(t, r.playhead, 10)
	testing.expect_value(t, testutil.count_color(gui.quads, core.dark_theme().colors.warning), 3) // the ruler's marker and a line on each lane

	// Ctrl and the wheel zoom about the pointer; the wheel alone pans; both stay inside the timeline.
	nan := f32(math.nan_f64())
	for c in ([]struct {dy: f32, ctrl: bool, x: f32, want: [2]f64} {
		{-1, false, 346, {0, 100}},     // nowhere to pan when everything shows
		{1, true, 346, {7.5, 92.5}},
		{-1, false, 346, {15, 100}},
		{1, false, 346, {6.5, 91.5}},
		{nan, true, 346, {6.5, 91.5}},
		{nan, false, 346, {6.5, 91.5}},
		{1, true, 96, {6.5, 78.75}},    // the time under the pointer stays put
		{-40, true, 346, {0, 100}},
		{400, true, 346, {49.95, 50.05}}, // a thousandth is as close as it gets
	}) {
		bf.dispatch(gui, {kind = .Scroll, x = c.x, y = 42, dy = c.dy, ctrl = c.ctrl})
		testing.expectf(t, abs(r.view[0] - c.want[0]) < 1e-6 && abs(r.view[1] - c.want[1]) < 1e-6, "wheel %v ctrl %v: view %v", c.dy, c.ctrl, r.view)
		timeline_build(&r)
	}

	// Clips are laid out in the visible span, and those outside it are not built.
	r.view = {5, 55}
	timeline_build(&r)
	clip := testutil.rect_of(gui, clip_id(0))
	testing.expect(t, testutil.near(clip.x, 146) && testutil.near(clip.w, 200))
	r.view = {40, 100}
	timeline_build(&r)
	testing.expect(t, !testutil.has(gui, clip_id(0)) && testutil.has(gui, clip_id(1)))
	// A drag is measured in the zoomed scale: 50 pixels are now six units.
	r.snap = 0
	reset(&r)
	at := testutil.rect_of(gui, clip_id(1))
	testutil.point(gui, .Move, at.x + 40, 70)
	testutil.point(gui, .Down, at.x + 40, 70)
	testutil.point(gui, .Move, at.x + 90, 70)
	testutil.point(gui, .Up, at.x + 90, 200)
	testing.expect(t, abs(r.clips[1].start - 56) < 1e-3)

	// A view that is not a span shows everything, and so does a timeline that keeps its own.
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
timeline_cancels_a_drag_whose_clip_is_no_longer_built :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	// The same clip, still in place, is shown off screen, on a lane that is gone, or locked: each restores it.
	Removal :: enum {Scrolled, Lane_Gone, Locked}
	for how in Removal {
		r.view, r.no_lanes = {0, 100}, false
		reset(&r)
		testutil.point(gui, .Move, 196, 42)
		testutil.point(gui, .Down, 196, 42)
		testutil.point(gui, .Move, 296, 42)
		testing.expect_value(t, r.clips[0].start, 30)
		switch how {
		case .Scrolled:  r.view = {70, 100}
		case .Lane_Gone: r.no_lanes = true
		case .Locked:    r.clips[0].locked = true
		}
		timeline_build(&r)
		testing.expectf(t, r.clips[0].start == 10 && r.clips[0].length == 20, "%v: restored, got %v", how, r.clips[0])
		testing.expectf(t, r.reports[r.n - 1] == Edit_Report{.Cancel, 0}, "%v: %v", how, r.reports[:r.n])
		testutil.point(gui, .Up, 296, 200)
		testing.expectf(t, !any_phase(&r, .Commit), "%v: no commit", how)
	}

	// A clip the caller relabels or moves to another lane is not the clip the drag took. The drag ends
	// without a phase, and nothing is written to the clip.
	r.no_lanes = false
	reset(&r)
	testutil.point(gui, .Move, 196, 42)
	testutil.point(gui, .Down, 196, 42)
	testutil.point(gui, .Move, 296, 42)
	r.clips[0].lane = 1
	timeline_build(&r)
	testing.expect_value(t, r.clips[0].start, 30)
	testutil.point(gui, .Up, 296, 200)
	testing.expect(t, !any_phase(&r, .Commit) && !any_phase(&r, .Cancel))
}

// Deleting the clip a drag took shifts the next clip into its index. The drag must not write its values
// onto the shifted clip, whether it is rebuilt first or not, and whether the clips have ids or not.
@(test)
timeline_drag_does_not_write_a_clip_that_shifted_into_its_index :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	End :: enum {Move, Release, Escape}
	for with_ids in ([]bool{false, true}) {
		for rebuild in ([]bool{false, true}) {
			for end in End {
				reset(&r)
				if with_ids {
					for &c, i in r.clips do c.id = u64(11 + i)
					timeline_build(&r)
				}
				testutil.point(gui, .Move, 196, 42)
				testutil.point(gui, .Down, 196, 42)
				testutil.point(gui, .Move, 246, 42)
				testing.expect_value(t, r.clips[0].start, 20)
				// The first clip is deleted; the one after it moves up, and the last slot is empty.
				r.clips = {r.clips[1], r.clips[2], {lane = -1}}
				if rebuild do timeline_build(&r)
				r.n = 0
				switch end {
				case .Move:    testutil.point(gui, .Move, 296, 42)
				case .Release: testutil.point(gui, .Up, 296, 200)
				case .Escape:  testutil.key(gui, .Escape)
				}
				want := START[1]
				if with_ids do want.id = 12
				testing.expectf(t, r.clips[0] == want, "%v, ids %v, rebuild %v: clip 0 is now %v", end, with_ids, rebuild, r.clips[0])
				testing.expectf(t, r.n == 0, "%v, ids %v, rebuild %v: reported %v", end, with_ids, rebuild, r.reports[:r.n])
				testutil.point(gui, .Up, 296, 200)
			}
		}
	}
}

// Two zero-id clips in one lane with the same label. The drag moves clip 0 onto clip 1's start and length.
// The caller then deletes clip 0 and rebuilds, so clip 1 sits at index 0 with exactly the drag's values.
// The drag must not write on.
@(test)
timeline_zero_id_drag_does_not_write_an_equal_clip_that_shifted_into_its_index :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 2}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	End :: enum {Move, Release, Escape}
	for end in End {
		r.clips = {{lane = 0, start = 10, length = 10, label = "Hit"}, {lane = 0, start = 50, length = 10, label = "Hit"}, {}}
		r.count, r.n = 2, 0
		timeline_build(&r)
		// The press takes clip 0 in its middle, and the drag moves it 40 units right, onto clip 1.
		testutil.point(gui, .Move, 171, 42)
		testutil.point(gui, .Down, 171, 42)
		testutil.point(gui, .Move, 371, 42)
		testing.expect_value(t, r.clips[0].start, 50)
		r.clips = {r.clips[1], {}, {}}
		r.count = 1
		timeline_build(&r)
		r.n = 0
		switch end {
		case .Move:    testutil.point(gui, .Move, 296, 42)
		case .Release: testutil.point(gui, .Up, 296, 200)
		case .Escape:  testutil.key(gui, .Escape)
		}
		want := Clip{lane = 0, start = 50, length = 10, label = "Hit"}
		testing.expectf(t, r.clips[0] == want, "%v: clip 0 is now %v", end, r.clips[0])
		testing.expectf(t, r.n == 0, "%v: reported %v", end, r.reports[:r.n])
		testutil.point(gui, .Up, 296, 200)
	}
}

@(test)
timeline_key_is_a_mark_that_drags_as_a_point :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	r.clips = START
	r.clips[1].length = 0
	r.count = 3
	timeline_build(&r)
	testing.expect_value(t, testutil.rect_of(gui, clip_id(1)).w, f32(8))
	testing.expect(t, !testutil.has(gui, bf.sub(1, core.Part.Clip, 9)) && testutil.shown(gui, "Hit") == 0, "a key has no label")

	// A drag of 20 pixels from the mark's center moves it four units, and its length stays zero.
	m := testutil.rect_of(gui, clip_id(1))
	x := m.x + m.w / 2
	testutil.point(gui, .Move, x, 70)
	testutil.point(gui, .Down, x, 70)
	testutil.point(gui, .Move, x + 20, 70)
	testutil.point(gui, .Move, x + 20, 200)
	testutil.point(gui, .Up, x + 20, 200)
	testing.expect(t, abs(r.clips[1].start - 54) < 1e-3 && r.clips[1].length == 0, "a key moves as a point")
	testing.expect_value(t, r.reports[r.n - 1], Edit_Report{.Commit, 1})
}

@(test)
timeline_lane_head_gets_each_lane_header :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	view := [2]f64{0, 100}
	clips := [1]Clip{{lane = 0, start = 10, length = 20, label = "Intro"}}
	timeline(test_page(&gui, 596, 300), core.dark_theme(), 1, Timeline{
		lanes = lanes[:], clips = clips[:], length = 100, view = &view,
		lane_head = proc(slot: bf.Element, _: int, _: rawptr) {bf.label(slot, "Head")},
	})
	bf.finish(&gui)
	testing.expect_value(t, testutil.shown(&gui, "Head"), 2)
}

// A disabled timeline disables the controls its lane headers hold, as it does its clips.
@(test)
timeline_lane_head_controls_follow_the_timeline_disabled :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	view := [2]f64{0, 100}
	clips := [1]Clip{{lane = 0, start = 10, length = 20, label = "Intro"}}
	hits := testutil.Hits{}
	build :: proc(gui: ^bf.UI, view: ^[2]f64, clips: []Clip, off: bool, hits: ^testutil.Hits) {
		timeline(test_page(gui, 596, 300), core.dark_theme(), 1, Timeline{
			lanes = lanes[:], clips = clips, length = 100, view = view, user = hits, style = {disabled = off},
			lane_head = proc(slot: bf.Element, lane: int, user: rawptr) {
				bf.label(slot, "M", {id = 50 + u64(lane), on_click = testutil.hit, user = user})
			},
		})
		bf.finish(gui)
	}
	build(&gui, &view, clips[:], false, &hits)
	testutil.click(&gui, 50)
	testing.expect_value(t, hits.n, 1)
	build(&gui, &view, clips[:], true, &hits)
	testutil.click(&gui, 50)
	testing.expect_value(t, hits.n, 1)
}

@(test)
timeline_new_clip_press_cancels_the_previous_clip :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	reset(&r)
	testutil.point(gui, .Down, 196, 42)
	testutil.point(gui, .Move, 246, 42)
	testing.expect_value(t, r.clips[0].start, 20)

	testutil.point(gui, .Down, 371, 70)
	testing.expect_value(t, r.clips[0], START[0])
	testing.expect_value(t, r.reports[r.n - 2], Edit_Report{.Cancel, 0})
	testing.expect_value(t, r.reports[r.n - 1], Edit_Report{.Preview, 1})
	testutil.point(gui, .Up, 421, 70)
	testing.expect_value(t, r.clips[1].start, 60)
	testing.expect_value(t, r.reports[r.n - 1], Edit_Report{.Commit, 1})
}

// Keys and presses reach a clip the caller has shortened away: nothing is written past the clips.
@(test)
timeline_key_past_a_shortened_clip_list_writes_nothing :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	reset(&r)
	bf.focus(gui, clip_id(1))
	r.count = 1
	timeline_build(&r)
	testutil.key(gui, .Right)
	testutil.key(gui, .Left)
	testing.expect_value(t, r.clips[0], START[0])

	// The same keys and apply, aimed at an index past the clips the timeline now holds.
	x := Timeline_Ctx{t = Timeline{clips = r.clips[:1]}}
	k := Clip_Ctx{x = &x, index = 2}
	testing.expect(t, !clip_keys(&k.g, {kind = .Key_Down, key = .Right}))
	clip_apply(&k.g, .Commit)
	testing.expect_value(t, r.clips[0], START[0])
}

// From the second frame on, clips pack into rows at their pixel positions: touching clips share a row,
// an overlapping one takes the next, a key sits centered on its time, and a resized track is laid out at
// its new width on the frame after the resize.
@(test)
timeline_packs_clips_at_pixel_positions_from_the_second_frame :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	clips := [?]Clip{
		{lane = 0, start = 0, length = 10, label = "A"},
		{lane = 0, start = 10, length = 10, label = "B"},
		{lane = 0, start = 15, length = 10, label = "C"},
		{lane = 0, start = 50, length = 0},
		{lane = 0, start = 90, length = 10, label = "D"},
	}
	pack :: proc(gui: ^bf.UI, clips: []Clip, w: f32) {
		timeline(test_page(gui, w, 300), core.dark_theme(), 1, Timeline{lanes = lanes[:], clips = clips, length = 100})
		bf.finish(gui)
	}
	pack(&gui, clips[:], 596) // the first frame lays out by flex and paints the track's width
	pack(&gui, clips[:], 596)
	a, b, c := testutil.rect_of(&gui, clip_id(0)), testutil.rect_of(&gui, clip_id(1)), testutil.rect_of(&gui, clip_id(2))
	testing.expect(t, testutil.near(a.x, 96) && testutil.near(a.w, 50), "a clip at the track's start")
	testing.expect(t, testutil.near(b.x, a.x + a.w) && testutil.near(b.w, 50), "a touching clip packs after the one before it")
	testing.expect(t, testutil.near(c.x, 171) && testutil.near(c.w, 50), "an overlapping clip takes a row of its own")
	key := testutil.rect_of(&gui, clip_id(3))
	testing.expect(t, testutil.near(key.x, 96 + 246) && testutil.near(key.w, 8), "a key is centered on its time")
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(4)).x, 96 + 450), "a clip late in the track")

	// A wider track: the frame of the resize keeps the old packing, and the next one lays out at 700 pixels.
	pack(&gui, clips[:], 796)
	pack(&gui, clips[:], 796)
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(0)).w, 70), "a resized track settles on the next frame")
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(3)).x, 96 + 346), "keys follow the new width")
}

// A drag that is in progress when the frame it runs on packs its clips at pixel positions is cancelled
// by the next frame's build, when the caller locks the clip it took.
@(test)
timeline_cancels_a_drag_on_a_packed_frame :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {0, 100}, count = 3}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	reset(&r)
	timeline_build(&r)
	clip := testutil.rect_of(gui, clip_id(0))
	testutil.point(gui, .Move, clip.x + clip.w / 2, 42)
	testutil.point(gui, .Down, clip.x + clip.w / 2, 42)
	testutil.point(gui, .Move, clip.x + clip.w / 2 + 20, 42)
	testing.expect(t, testutil.near(f32(r.clips[0].start), 14), "the drag previews on the packed frame")
	r.clips[0].locked = true
	timeline_build(&r)
	testing.expect(t, r.clips[0].start == 10 && r.reports[r.n - 1] == Edit_Report{.Cancel, 0}, "the drag rolls back")
	testutil.point(gui, .Up, clip.x + clip.w / 2 + 20, 200)
	testing.expect(t, !any_phase(&r, .Commit), "no commit after the cancel")
}

// The ruler scrolls out of a scroll view while the lanes stay in it. Resizing the view then reaches the
// clips, since a painted lane records the track's width as the ruler does.
@(test)
timeline_in_a_scroll_view_packs_at_a_resized_width_with_the_ruler_scrolled_away :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	clips := [1]Clip{{lane = 0, start = 10, length = 20, label = "Intro"}}
	scroll: bf.Scroll
	build :: proc(gui: ^bf.UI, content_width: f32, scroll: ^bf.Scroll, clips: []Clip) {
		w := content_width + 8 // Keep the same track width beside the scrollbar.
		page := test_page(gui, w, 300)
		box := overlays.scroll_view(bf.div(page, {width = w, height = 40, align = .Stretch}), core.dark_theme(), 2, {}, scroll)
		timeline(box, core.dark_theme(), 1, Timeline{lanes = lanes[:], clips = clips, length = 100})
		bf.finish(gui)
	}
	build(&gui, 596, &scroll, clips[:])
	build(&gui, 596, &scroll, clips[:])
	scroll.y = 30 // the ruler is the top 28 pixels, so it is above the view and both lanes are in it
	build(&gui, 596, &scroll, clips[:])
	build(&gui, 596, &scroll, clips[:])
	testing.expect(t, testutil.near(testutil.rect_of(&gui, clip_id(0)).x, 146), "the clip is laid out at the 500 pixel track")
	build(&gui, 1096, &scroll, clips[:])
	build(&gui, 1096, &scroll, clips[:])
	clip := testutil.rect_of(&gui, clip_id(0))
	testing.expectf(t, testutil.near(clip.x, 196) && testutil.near(clip.w, 200), "a clip in the resized track: x %v, w %v", clip.x, clip.w)
}

// A clip too short to see keeps a positive width, so its label does not size it.
@(test)
timeline_micro_clip_keeps_a_positive_width_and_not_its_label_width :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	clips := [1]Clip{{lane = 0, start = 50, length = 1e-6, label = "Long label"}}
	pack :: proc(gui: ^bf.UI, clips: []Clip) {
		timeline(test_page(gui, 596, 300), core.dark_theme(), 1, Timeline{lanes = lanes[:], clips = clips, length = 100})
		bf.finish(gui)
	}
	pack(&gui, clips[:])
	pack(&gui, clips[:])
	w := testutil.rect_of(&gui, clip_id(0)).w
	testing.expectf(t, w > 0 && w < 10, "a micro clip is %v wide", w)
}

@(test)
timeline_clamps_view_after_length_shrinks :: proc(t: ^testing.T) {
	r := Timeline_Rig{gui = testutil.test_ui(t), view = {100, 110}}
	defer bf.destroy(&r.gui)
	timeline_build(&r)
	testing.expect_value(t, r.view, [2]f64{99.9, 100})
	testing.expect(t, controls.valid_span(r.view))
}
