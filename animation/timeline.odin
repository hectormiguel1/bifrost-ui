package ui_animation

import bf "bifrost:."
import "core:hash"
import "core:math"
import "../controls"
import "../core"

Clip :: struct {
	lane:          int,
	start, length: f64,
	label:         string,
	tone:          core.Tone,
	locked:        bool, // shown faded; takes no input
	// Set a nonzero id if the clip slice changes length during a drag; with id zero, a length change drops the drag unwritten.
	id:            u64,  // zero is none. A drag that loses its clip to a shift is told apart by this, else by lane and label
}

Timeline :: struct {
	lanes:       []string, // one row per name
	clips:       []Clip,   // a drag writes start and length in place and a lost drag puts them back
	length:      f64,      // of the whole timeline
	playhead:    ^f64,     // nil hides it; the ruler scrubs it
	snap:        f64,      // clips and the playhead land on multiples of this; 0 is free
	view:        ^[2]f64,  // the visible span; nil keeps it inside, starting with everything
	on:          proc(user: rawptr, phase: core.Phase, clip: int), // clip is -1 for the playhead
	user:        rawptr,
	header:      f32,      // width of the lane names; 0 is 96
	lane_height: f32,      // 0 is the theme's row height
	lane_head:   proc(slot: bf.Element, lane: int, user: rawptr), // optional: fills the header of each lane after its name
	style:       bf.Style,
}

// What a press on a clip takes.
@(private) Clip_Part :: enum {Body, Start, End}

@(private) Timeline_Ctx :: struct {
	t:     Timeline,
	view:  ^[2]f64,
	ruler: bf.Element,
	fine:  f64, // shortest clip and the arrow step
	th:    core.Theme,
	id:    u64,            // the timeline's id: each clip's id is a part of it
	td:    ^Timeline_Drag, // kept under id
}

@(private) Timeline_Drag :: struct {
	drag:    controls.Drag,
	clip:    int,
	track_w: f32, // the track's width at the last paint; 0 until the first, and rows flex until then
}

// One per visible unlocked clip, and one for the playhead with index -1.
@(private) Clip_Ctx :: struct {
	using g: controls.Dragger,
	x:       ^Timeline_Ctx,
	index:   int,
	td:      ^Timeline_Drag,
}

// Lanes of clips over a time ruler. Drag a clip to move it, or either end to trim it; drag the
// ruler to scrub. The wheel pans and Ctrl with the wheel zooms about the pointer. Every drag
// previews in place and rolls back like a slider. Arrows nudge the focused clip or the playhead.
timeline :: proc(parent: bf.Element, th: core.Theme, id: u64, t: Timeline) -> bf.Element {
	ui, c := parent.ui, th.colors
	x := bf.frame_new(ui, Timeline_Ctx)
	x.t, x.th, x.view, x.id = t, th, t.view, id
	x.t.length, x.t.snap = controls.positive(t.length), controls.positive(t.snap)
	if x.t.length == 0 do x.t.length = 1
	total := x.t.length
	x.fine = x.t.snap if x.t.snap > 0 else total / 100
	if x.view == nil do x.view, _ = bf.keep(ui, bf.sub(id, core.Part.Body), [2]f64)
	v := x.view
	if !controls.valid_span(v^) do v^ = {0, total}
	min_span := total / 1000
	v[0] = clamp(v[0], 0, total - min_span)
	v[1] = clamp(v[1], v[0] + min_span, total)
	if !controls.valid_span(v^) do v^ = {0, total}
	header := t.header if t.header > 0 && core.finite(f64(t.header)) else 96
	lane_h := t.lane_height if t.lane_height > 0 && core.finite(f64(t.lane_height)) else core.row_height(th)

	box := core.style_merge({align = .Stretch, clip = true, bg = c.surface, fg = c.text, font_size = th.font.caption}, t.style)
	box.id = id
	core.hook(ui, &box, x, on_event = timeline_wheel)
	off := box.disabled // the clips and the ruler below are made inert too
	if off do core.inert_disabled(&box)
	root := bf.div(parent, box)

	top := bf.div(root, {direction = .Row, align = .Stretch, height = lane_h, bg = c.raised})
	bf.div(top, {width = header})
	k := bf.frame_new(ui, Clip_Ctx)
	k.x, k.index = x, -1
	ruler := bf.Style{grow = 1, width = 1, clip = true, focus = c.accent, paint = ruler_paint, user = k}
	if t.playhead != nil {
		k.seek, k.keys, k.apply = playhead_seek, clip_keys, clip_apply
		rid := bf.sub(id, core.Part.Ruler)
		d := controls.drag_keep(ui, rid, k)
		if !d.active {
			t.playhead^ = clamp(t.playhead^, 0, total) if t.playhead^ == t.playhead^ else 0
			d.value[0] = t.playhead^
		}
		controls.drag_style(&ruler, rid, k)
	}
	if off do core.inert_disabled(&ruler)
	x.ruler = bf.div(top, ruler)
	k.el = x.ruler

	span := v[1] - v[0]
	inv_span := 1 / span
	// Before any row is built: a dragged clip that this frame will not offer as a target goes back
	// first, so it is built at its old place if that one is in view.
	td, _ := bf.keep(ui, bf.sub(id, core.Part.Action), Timeline_Drag)
	x.td = td
	active_id: u64
	if td.drag.active {
		i := td.clip
		ck := clip_context(x, td, i)
		active_id = bf.sub(id, core.Part.Clip, u64(i))
		if !bf.captured(ui, active_id) || controls.drag_moved(&ck.g) {
			controls.drag_cancel(&ck.g)
		} else {
			clip := t.clips[i]
			if clip.locked || clip.lane < 0 || clip.lane >= len(t.lanes) || !clip_in_view(clip, v^) do controls.drag_cancel(&ck.g)
		}
	}
	drag_clip := td.clip if td.drag.active else -1
	heads := bf.frame_slice(ui, int, len(t.lanes))
	next := bf.frame_slice(ui, int, len(t.clips))
	// Store index + 1 and prepend in reverse to keep the original overlap order.
	for i := len(t.clips) - 1; i >= 0; i -= 1 {
		clip := &t.clips[i]
		if drag_clip != i {
			clip.start = clamp(clip.start, 0, total) if clip.start == clip.start else 0
			clip.length = clamp(clip.length, 0, total - clip.start) if clip.length == clip.length else 0
		}
		lane := clip.lane
		if lane < 0 || lane >= len(heads) || !clip_in_view(clip^, v^) do continue
		next[i], heads[lane] = heads[lane], i + 1
	}
	// fill, border, ink and hover for each tone, so a clip costs no color math.
	tones: [core.Tone][4]bf.Color
	for tone in core.Tone {
		fill, border, ink := core.tone_soft(th, tone if tone != .Neutral else .Accent)
		tones[tone] = {fill, border, ink, core.mix(fill, ink, 0.2)}
	}
	tw := td.track_w
	for name, lane in t.lanes {
		row := bf.div(root, {direction = .Row, align = .Stretch, height = lane_h})
		// The caller's controls in the header follow the timeline's disabled flag, which the box does not pass on.
		head := bf.div(row, {width = header, direction = .Row, align = .Center, gap = th.space.sm, padding = bf.xy(th.space.md, 0), clip = true, disabled = off})
		bf.label(head, name, {grow = 1, shrink = 1, clip = true, fg = c.muted})
		if t.lane_head != nil do t.lane_head(head, lane, t.user)
		// Every clip gets its own row and the gap takes each row's height back, so clips may overlap.
		track := bf.div(row, {grow = 1, width = 1, gap = -lane_h, align = .Stretch, clip = true, bg = c.inset, border = c.divider, border_width = 1, paint = track_paint, user = x})
		// Once the track has a width, clips pack at their pixel positions: a row takes each clip that
		// starts at or after the end of the clips already in it, so overlapping clips take later rows.
		cur: bf.Element
		cur_x: f32 = -1 // where the open row's last clip ends; -1 until a row is open
		for link := heads[lane]; link != 0; link = next[link - 1] {
			i := link - 1
			clip := &t.clips[i]
			a, b := clip.start - v[0], clip.start + clip.length - v[0]
			if core.finite(inv_span) {
				a, b = a * inv_span, b * inv_span
			} else {
				a, b = a / span, b / span
			}
			tone := tones[.Neutral]
			if 0 <= int(clip.tone) && int(clip.tone) < len(core.Tone) do tone = tones[clip.tone]
			s := bf.Style{
				direction = .Row, align = .Center, padding = bf.xy(th.space.sm, 0), radius = th.radii.small, clip = true,
				bg = tone[0], fg = tone[2], border = tone[1], border_width = 1, hover = tone[3], focus = c.accent,
			}
			if clip.length == 0 { // a key: a small mark with no room for a label
				s.padding, s.min_width, s.radius, s.bg, s.border = {}, 8, 4, tone[2], tone[2]
			}
			if clip.locked {
				s.bg, s.fg, s.hover = core.fade(tone[0], 0.5), core.fade(tone[2], 0.5), {}
			} else {
				s.id, s.focusable, s.aux_buttons = active_id if drag_clip == i else bf.sub(id, core.Part.Clip, u64(i)), true, true
				s.on_event, s.user = clip_event, x
				if off do core.inert_disabled(&s)
			}
			label := clip.label if clip.length > 0 else ""
			if tw <= 0 {
				timeline_place(track, lane_h, f32(a), f32(b), s, label)
				continue
			}
			lo, hi := clamp(f32(a), 0, 1), clamp(f32(b), 0, 1)
			x0, width := clamp(lo * tw, 0, tw), (hi - lo) * tw
			if clip.length == 0 do x0, width = clamp(lo * tw - 4, 0, max(tw - 8, 0)), 8
			if cur_x < 0 || x0 < cur_x {
				cur = rigid_row(track, lane_h, x0)
			} else if x0 > cur_x {
				bf.div(cur, {width = x0 - cur_x})
			}
			s.width = max(width, 1e-3) // zero would be auto width, which sizes the clip to its label
			cur_x = x0 + max(width, s.min_width, s.padding.left + s.padding.right)
			_ = bf.div(cur, s) if label == "" else bf.label(cur, label, s)
		}
		if t.playhead != nil {
			delta := k.d.value[0] - v[0]
			p := f32(delta * inv_span if core.finite(inv_span) else delta / span)
			if p >= 0 && p <= 1 {
				if tw > 0 {
					bf.div(rigid_row(track, lane_h, clamp(p * tw - 1, 0, max(tw - 2, 0))), {width = 2, min_width = 2, bg = c.warning})
				} else {
					timeline_place(track, lane_h, p, p, {min_width = 2, bg = c.warning})
				}
			}
		}
	}
	return root
}

@(private) clip_in_view :: proc(clip: Clip, view: [2]f64) -> bool {
	if clip.length == 0 do return clip.start >= view[0] && clip.start <= view[1]
	return clip.start + clip.length > view[0] && clip.start < view[1]
}

// One element spanning the fractions a..b of a row. Near-zero bases share the row by their grow
// factors, so no pixel width is needed at build.
@(private) timeline_place :: proc(track: bf.Element, h, a, b: f32, style: bf.Style, label := "") {
	lo, hi := clamp(a, 0, 1), clamp(b, 0, 1)
	row := bf.div(track, {direction = .Row, align = .Stretch, height = h, padding = bf.xy(0, 2)})
	if lo > 0 do bf.div(row, {width = core.FLEX_BASIS, grow = lo * 1000})
	s := style
	s.width, s.grow = core.FLEX_BASIS, (hi - lo) * 1000
	_ = bf.div(row, s) if label == "" else bf.label(row, label, s)
	if hi < 1 do bf.div(row, {width = core.FLEX_BASIS, grow = (1 - hi) * 1000})
}

// A row of track that starts left pixels in. Its clips and spacers have fixed widths.
@(private) rigid_row :: proc(track: bf.Element, h, left: f32) -> bf.Element {
	return bf.div(track, {direction = .Row, align = .Stretch, height = h, padding = {left = left, top = 2, bottom = 2}})
}

// Time per pixel along the ruler, or false when the ruler has no usable width.
@(private) timeline_scale :: proc(x: ^Timeline_Ctx, px: f32) -> (scale: f64, ok: bool) {
	w := bf.bounds(x.ruler).w
	return (x.view[1] - x.view[0]) / f64(w), core.finite(f64(px)) && w > 0 && core.finite(f64(w))
}

@(private) timeline_snap :: proc(x: ^Timeline_Ctx, time: f64) -> f64 {
	return math.round(time / x.t.snap) * x.t.snap if x.t.snap > 0 else time
}

@(private) clip_context :: proc(x: ^Timeline_Ctx, td: ^Timeline_Drag, i: int) -> Clip_Ctx {
	return {{ui = x.ruler.ui, d = &td.drag, take = clip_take, seek = clip_seek, keys = clip_keys, apply = clip_apply, same = clip_same}, x, i, td}
}

// The clip the element id names. The drag's clip is checked first and without a length test, so a drag
// whose clip was shortened away still reaches drag_moved and ends there.
@(private) clip_index :: proc(x: ^Timeline_Ctx, id: u64) -> (int, bool) {
	if x.td.drag.active && bf.sub(x.id, core.Part.Clip, u64(x.td.clip)) == id do return x.td.clip, true
	for j in 0 ..< len(x.t.clips) do if bf.sub(x.id, core.Part.Clip, u64(j)) == id do return j, true
	return 0, false
}

// The clip's events arrive with the timeline's context as user. Its Clip_Ctx is built here, on the
// stack, from the clip the element names; the drag itself lives in the kept Timeline_Drag.
@(private) clip_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	x := cast(^Timeline_Ctx)user
	if !x.td.drag.active && ev.kind != .Down && !(ev.kind == .Key_Down && (ev.key == .Left || ev.key == .Right)) do return false
	i, ok := clip_index(x, id)
	at, found := x.ruler.ui.indices[id]
	if !ok || !found do return false
	k := clip_context(x, x.td, i)
	k.el = {x.ruler.ui, at}
	if k.d.active && x.td.clip != i {
		if ev.kind == .Key_Down && ev.key != .Escape {
			d: controls.Drag
			ck := k
			ck.d = &d
			return clip_keys(&ck.g, ev)
		}
		if ev.kind != .Down || ev.button != .Primary || !bf.captured(x.ruler.ui, id) do return false
		ck := clip_context(x, x.td, x.td.clip)
		controls.drag_cancel(&ck.g)
	}
	return controls.drag_event(&k, id, ev)
}

// Whether the clip at the drag's index is still the one it took, unchanged. Deleting a clip shifts the
// next one into its index, so a drag that wrote on would move the wrong clip.
@(private) clip_same :: proc(g: ^controls.Dragger) -> bool {
	k := cast(^Clip_Ctx)g
	clips := k.x.t.clips
	if k.index >= len(clips) do return false
	c, d := clips[k.index], g.d
	if d.id == 0 && len(clips) != d.count do return false // a shift the values cannot show
	return (d.id == 0 || c.id == d.id) && c.start == d.value[0] && c.length == d.value[1] && clip_tag(c) == d.tag
}

// Names a clip without an id by its lane and label. A hash, since a label string is gone next frame.
@(private) clip_tag :: proc(c: Clip) -> u64 {
	return hash.fnv64a(transmute([]u8)c.label) ~ u64(c.lane)
}

@(private) clip_take :: proc(g: ^controls.Dragger, ev: bf.Event) -> bool {
	k := cast(^Clip_Ctx)g
	clips := k.x.t.clips
	if k.index >= len(clips) do return false // the caller shortened the clips since the build
	clip := &clips[k.index]
	k.td.clip = k.index
	g.d.value[0], g.d.value[1] = clip.start, clip.length
	g.d.id, g.d.tag, g.d.count = clip.id, clip_tag(clip^), len(clips)
	b := bf.bounds(g.el)
	part := Clip_Part.Body
	if clip.length > 0 { // a key has no ends to trim
		edge := min(6, b.w / 3)
		if ev.x < b.x + edge do part = .Start
		else if ev.x > b.x + b.w - edge do part = .End
	}
	g.d.part = int(part)
	return true
}

@(private) clip_seek :: proc(g: ^controls.Dragger, ev: bf.Event, down: bool) -> bool {
	k := cast(^Clip_Ctx)g
	x, d := k.x, g.d
	scale := timeline_scale(x, ev.x) or_return
	if down do return true // The press only takes hold; the clip moves with the pointer.
	shift := (f64(ev.x) - d.grab[0]) * scale
	start, length, total := d.saved[0], d.saved[1], x.t.length
	switch Clip_Part(d.part) {
	case .Body:
		d.value[0] = clamp(timeline_snap(x, start + shift), 0, max(total - length, 0))
	case .Start:
		end := start + length
		d.value[0] = clamp(timeline_snap(x, start + shift), 0, max(end - x.fine, 0))
		d.value[1] = end - d.value[0]
	case .End:
		d.value[1] = clamp(timeline_snap(x, start + length + shift) - start, min(x.fine, total - start), total - start)
	}
	return true
}

@(private) playhead_seek :: proc(g: ^controls.Dragger, ev: bf.Event, _: bool) -> bool {
	x := (cast(^Clip_Ctx)g).x
	b := bf.bounds(g.el)
	t := controls.axis(ev.x, b.x, b.w) or_return
	g.d.value[0] = clamp(timeline_snap(x, x.view[0] + t * (x.view[1] - x.view[0])), 0, x.t.length)
	return true
}

// Left and Right move the focused clip or the playhead by one snap, or a hundredth.
@(private) clip_keys :: proc(g: ^controls.Dragger, ev: bf.Event) -> bool {
	k := cast(^Clip_Ctx)g
	if ev.key != .Left && ev.key != .Right do return false
	if k.index >= len(k.x.t.clips) do return false // the caller shortened the clips since the build
	if k.index >= 0 && !g.d.active {
		clip := &k.x.t.clips[k.index]
		g.d.value[0], g.d.value[1] = clip.start, clip.length
	}
	step := k.x.fine if ev.key == .Right else -k.x.fine
	room := k.x.t.length - (g.d.value[1] if k.index >= 0 else 0)
	g.d.value[0] = clamp(g.d.value[0] + step, 0, max(room, 0))
	g.apply(g, .Commit)
	return true
}

@(private) clip_apply :: proc(g: ^controls.Dragger, phase: core.Phase) {
	k := cast(^Clip_Ctx)g
	if k.index >= len(k.x.t.clips) do return
	t := k.x.t
	if k.index < 0 {
		t.playhead^ = g.d.value[0]
	} else {
		t.clips[k.index].start, t.clips[k.index].length = g.d.value[0], g.d.value[1]
	}
	if t.on != nil do t.on(t.user, phase, k.index)
}

// The wheel pans the view; with Ctrl it zooms about the pointer.
@(private) timeline_wheel :: proc(user: rawptr, _: u64, ev: bf.Event) -> bool {
	x := cast(^Timeline_Ctx)user
	if ev.kind != .Scroll do return false
	b := bf.bounds(x.ruler)
	v, total := x.view, x.t.length
	span := v[1] - v[0]
	if ev.ctrl {
		at, ok := controls.axis(ev.x, b.x, b.w)
		if !ok || !core.finite(f64(ev.dy)) do return true
		next := clamp(span * math.pow(0.85, f64(ev.dy)), total / 1000, total)
		v[0] = clamp(v[0] + at * (span - next), 0, total - next)
		v[1] = v[0] + next
	} else if d := f64(ev.dx - ev.dy); core.finite(d) {
		v[0] = clamp(v[0] + d * span * 0.1, 0, total - span)
		v[1] = v[0] + span
	}
	return true
}

// A paint of the track records its width, and a change to it builds the next frame at pixel positions.
@(private) record_track_width :: proc(x: ^Timeline_Ctx, c: bf.Canvas) {
	if x.td.track_w != c.bounds.w {
		x.td.track_w = c.bounds.w
		bf.notify(c.ui)
	}
}

// Each track records the width too: a scroll view can take the ruler out of view while the lanes stay in it.
@(private) track_paint :: proc(c: bf.Canvas, user: rawptr) {
	record_track_width(cast(^Timeline_Ctx)user, c)
}

// Ticks on round times, and the playhead's marker.
@(private) ruler_paint :: proc(c: bf.Canvas, user: rawptr) {
	k := cast(^Clip_Ctx)user
	x := k.x
	record_track_width(x, c)
	col := x.th.colors
	v := x.view
	span := v[1] - v[0]
	if !(span > 0) || c.bounds.w <= 0 do return
	// The largest 1, 2 or 5 times a power of ten that gives about ten ticks.
	step := math.pow(10, math.floor(math.log10(span / 10)))
	step *= f64(5 if step * 5 <= span / 10 else 2 if step * 2 <= span / 10 else 1)
	if !(step > 0 && core.finite(step)) do return
	for t := math.ceil(v[0] / step) * step; t <= v[1]; t += step {
		bf.quad(c, {f32((t - v[0]) / span) * c.bounds.w, c.bounds.h - 6, 1, 6}, col.muted)
		if t + step == t do break
	}
	if x.t.playhead != nil {
		p := f32((k.d.value[0] - v[0]) / span) * c.bounds.w
		bf.quad(c, {p - 4, 2, 8, c.bounds.h - 4}, col.warning, 2)
	}
}
