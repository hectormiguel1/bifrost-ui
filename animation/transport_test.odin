#+build !js
package ui_animation

import bf "bifrost:."
import "bifrost:input"
import "core:testing"
import "../controls"
import "../core"
import "../testutil"

@(private = "file")
Report :: struct {
	action: Transport_Action,
	value:  f64,
}

@(private = "file")
Transport_Rig :: struct {
	gui:     bf.UI,
	t:       Transport,
	split:   bool, // buttons and track built apart, not as a bar
	reports: [32]Report,
	n:       int,
	slot:    bf.Element,
}

@(private = "file")
transport_build :: proc(r: ^Transport_Rig) {
	th := core.dark_theme()
	t := r.t
	t.user = r
	t.on = proc(user: rawptr, action: Transport_Action, value: f64) {
		r := cast(^Transport_Rig)user
		r.reports[r.n] = {action, value}
		r.n += 1
	}
	page := test_page(&r.gui, 600, 200)
	if r.split {
		transport_track(page, th, 1, t)
		transport_buttons(bf.div(page, {direction = .Row}), th, 1, t)
	} else {
		r.slot = transport_bar(page, th, 1, t)
		controls.button(r.slot, th, 2, "Export")
	}
	bf.finish(&r.gui)
}

@(private = "file")
part_id :: proc(part: Transport_Part) -> u64 {
	return bf.sub(1, core.Part.Item, u64(part))
}

@(private = "file")
last :: proc(r: ^Transport_Rig) -> Report {
	return r.reports[r.n - 1] if r.n > 0 else {}
}

@(test)
transport_buttons_report_what_was_asked :: proc(t: ^testing.T) {
	r := Transport_Rig{gui = testutil.test_ui(t)}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	speeds := [2]f64{1, 4}
	for c in ([]struct {t: Transport, part: Transport_Part, want: Report} {
		{{}, .Play, {.Play, 0}},
		{{playing = true}, .Play, {.Pause, 0}},
		{{playing = true}, .Stop, {.Stop, 0}},
		{{range = {0, 50}}, .Step_Back, {.Step_Back, -0.5}},
		{{range = {0, 50}, step = 2}, .Step_Forward, {.Step_Forward, 2}},
		{{}, .Loop, {.Loop, 1}},
		{{looping = true}, .Loop, {.Loop, 0}},
		{{speed = 1}, .Speed, {.Speed, 2}},
		{{speed = 2}, .Speed, {.Speed, 0.25}},
		{{speed = 1, speeds = speeds[:]}, .Speed, {.Speed, 4}},
	}) {
		r.t, r.n = c.t, 0
		transport_build(&r)
		testutil.click(gui, part_id(c.part))
		testing.expectf(t, r.n == 1 && last(&r) == c.want, "%v: got %v", c.want, r.reports[:r.n])
	}

	// Without a speed there is no speed button; parts picks what is built; the slot comes last.
	r.t = {}
	transport_build(&r)
	testing.expect(t, !testutil.has(gui, part_id(.Speed)) && testutil.has(gui, part_id(.Loop)) && testutil.has(gui, part_id(.Track)))
	track, slot := testutil.rect_of(gui, part_id(.Track)), testutil.rect_of(gui, 2)
	testing.expect(t, track.w > 100 && slot.x > track.x + track.w && slot.x + slot.w <= 600)
	r.t = {parts = {.Play, .Track}, speed = 1}
	transport_build(&r)
	for part in Transport_Part {
		if part == .Clock do continue
		testing.expectf(t, testutil.has(gui, part_id(part)) == (part == .Play || part == .Track), "%v", part)
	}

	// A disabled bar reports nothing.
	r.t, r.n = {speed = 1, style = {disabled = true}}, 0
	transport_build(&r)
	for part in Transport_Part {
		if testutil.has(gui, part_id(part)) do testutil.click(gui, part_id(part))
	}
	testutil.key(gui, .Space)
	testing.expect_value(t, r.n, 0)

	// The parts also build one by one, sharing the id.
	r.t, r.split = {speed = 1}, true
	transport_build(&r)
	track, slot = testutil.rect_of(gui, part_id(.Track)), testutil.rect_of(gui, part_id(.Play))
	testing.expect(t, slot.y >= track.y + track.h, "the buttons are where the caller put them")
	testutil.click(gui, part_id(.Play))
	testing.expect_value(t, last(&r), Report{.Play, 0})
}

@(test)
transport_track_seeks_previews_and_cancels :: proc(t: ^testing.T) {
	r := Transport_Rig{gui = testutil.test_ui(t), split = true}
	defer bf.destroy(&r.gui)
	gui := &r.gui
	// The track spans the page, so x / 60 is the position.
	r.t = {range = {0, 10}, step = 1, position = 2}
	transport_build(&r)
	track := testutil.rect_of(gui, part_id(.Track))
	testing.expect_value(t, track.w, 600)
	y := track.y + track.h / 2

	// The transport never writes the caller's position: it reports, and shows the pointer meanwhile.
	testutil.point(gui, .Move, 181, y)
	testutil.point(gui, .Down, 181, y)
	testing.expect_value(t, last(&r), Report{.Seek_Preview, 3})
	testutil.point(gui, .Move, 425, y)
	testing.expect_value(t, last(&r), Report{.Seek_Preview, 7})
	transport_build(&r)
	testing.expect_value(t, r.t.position, 2)
	testing.expect_value(t, bf.kept(gui, bf.sub(1, core.Part.Body), f64)^, 7)
	testutil.point(gui, .Move, 425, 190)
	testutil.point(gui, .Up, 425, 190)
	testing.expect_value(t, last(&r), Report{.Seek, 7})
	// Until the caller moves its position, the next frame shows the old one.
	transport_build(&r)
	testing.expect_value(t, bf.kept(gui, bf.sub(1, core.Part.Body), f64)^, 2)

	// A lost drag reports the position it started from.
	for loss in 0 ..< 2 {
		r.n = 0
		testutil.point(gui, .Move, 500, y)
		testutil.point(gui, .Down, 500, y)
		testing.expect_value(t, last(&r), Report{.Seek_Preview, 8})
		if loss == 0 {
			testutil.key(gui, .Escape)
		} else {
			bf.dispatch(gui, {kind = .Blur})
		}
		testing.expect_value(t, last(&r), Report{.Seek_Cancel, 2})
		testutil.point(gui, .Up, 500, 190)
		transport_build(&r)
		for rep in r.reports[:r.n] do testing.expect(t, rep.action != .Seek)
	}

	// Keys on the focused track: Space plays or pauses, arrows step, the caller's keys go first.
	testing.expect(t, bf.focus(gui, part_id(.Track)))
	r.t.keys = proc(_: rawptr, ev: bf.Event, value: f64) -> (f64, bool) {
		return 9, ev.key == .K
	}
	for c in ([]struct {key: input.Key, playing: bool, want: Report} {
		{.Space, false, {.Play, 0}},
		{.Space, true, {.Pause, 0}},
		{.Right, false, {.Seek, 3}},
		{.Left, false, {.Seek, 1}},
		{.End, false, {.Seek, 10}},
		{.K, false, {.Seek, 9}},
	}) {
		r.t.playing, r.n = c.playing, 0
		transport_build(&r)
		testutil.key(gui, c.key)
		testing.expectf(t, r.n == 1 && last(&r) == c.want, "%v: got %v", c.key, r.reports[:r.n])
	}
}

@(test)
transport_time_formats_each_unit :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)
	nan := 0.0
	nan /= nan
	test_page(&gui)
	for c in ([]struct {t: Transport, position: f64, want: string} {
		{{range = {0, 120}}, 65.25, "01:05.250 / 02:00.000"},
		{{range = {10, 20}}, 15, "00:05.000 / 00:10.000"},
		{{range = {0, 90_000}, unit = .Milliseconds}, 1500, "00:01.500 / 01:30.000"},
		{{range = {0, 240}, unit = .Frames}, 12.9, "12 / 240"},
		{{range = {0, 240}, unit = .Frames}, -5, "0 / 240"},
		{{range = {0, 240}, unit = .Frames}, nan, "0 / 240"},
		{{range = {nan, 3}}, 0.5, "00:00.500 / 00:01.000"}, // a bad range falls back to 0..1
		{{range = {0, 8}, clock = proc(_: rawptr, at, length: f64) -> string {
			return "bar 3" if at == 2 && length == 8 else "wrong"
		}}, 2, "bar 3"},
	}) {
		testing.expect_value(t, transport_time(&gui, c.position, c.t), c.want)
	}
	bf.finish(&gui)
	for c in ([]struct {speed, want: f64}{{0.25, 0.5}, {0.5, 1}, {1, 2}, {2, 0.25}, {0.3, 0.5}, {99, 0.25}}) {
		testing.expect_value(t, transport_next_speed(c.speed), c.want)
	}
}
