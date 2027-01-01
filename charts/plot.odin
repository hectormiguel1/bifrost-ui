package charts

import bf "shared:bifrost"
import "core:math"
import "../core"

Plot_Kind :: enum {Line, Bar, Scatter}

Plot_Point :: struct {x, y: f64}

Plot :: struct {
	kind:           Plot_Kind,
	points:         []Plot_Point,
	x_range, y_range: [2]f64,
	tone:           core.Tone,
	grid:           bool,
	style:          bf.Style,
}

// Draws a bounded line, bar, or scatter plot. At most one mark per horizontal pixel column is
// emitted for line plots; scatter plots are capped to keep an untrusted slice from flooding a frame.
chart :: proc(parent: bf.Element, th: core.Theme, id: u64, p: Plot) -> bf.Element {
	x := bf.frame_new(parent.ui, Plot_Ctx)
	x.th, x.p = th, p
	x.xr = plot_range(p.x_range, p.points, true)
	x.yr = plot_range(p.y_range, p.points, false)
	s := core.style_merge({height = 180, bg = th.colors.inset, radius = th.radii.small, clip = true}, p.style)
	s.id = id
	core.hook(parent.ui, &s, x, paint = plot_paint)
	return bf.div(parent, s)
}

@(private) Plot_Ctx :: struct {th: core.Theme, p: Plot, xr, yr: [2]f64}

@(private) plot_range :: proc(r: [2]f64, pts: []Plot_Point, x_axis: bool) -> [2]f64 {
	if core.valid_span(r) do return r
	lo, hi := max(f64), -max(f64)
	for p in pts {
		if !(core.finite(p.x) && core.finite(p.y)) do continue
		v := p.x if x_axis else p.y
		lo, hi = min(lo, v), max(hi, v)
	}
	return core.fit_range(r, lo, hi)
}

@(private) plot_xy :: proc(x: ^Plot_Ctx, p: Plot_Point, w, h: f32) -> (f32, f32, bool) {
	if !(core.finite(p.x) && core.finite(p.y)) do return 0, 0, false
	dx, dy := x.xr[1] - x.xr[0], x.yr[1] - x.yr[0]
	if !(dx > 0 && dy > 0 && core.finite(dx) && core.finite(dy)) do return 0, 0, false
	px := f32((p.x - x.xr[0]) / dx) * w
	py := f32(1 - (p.y - x.yr[0]) / dy) * h
	return px, py, core.finite(f64(px)) && core.finite(f64(py))
}

@(private) plot_paint :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Plot_Ctx)user
	w, h := c.bounds.w, c.bounds.h
	if w <= 1 || h <= 1 do return
	col := core.tone_color(x.th, x.p.tone)
	pts := x.p.points
	if x.p.grid {
		for i in 1 ..< 5 {
			bf.quad(c, {w * f32(i) / 5, 0, 1, h}, x.th.colors.divider)
			bf.quad(c, {0, h * f32(i) / 5, w, 1}, x.th.colors.divider)
		}
	}
	if x.p.kind == .Scatter {
		stride := max(1, (len(pts) + 4095) / 4096)
		for i := 0; i < len(pts); i += stride {
			px, py, ok := plot_xy(x, pts[i], w, h)
			if ok do bf.quad(c, {px - 2, py - 2, 4, 4}, col, 2)
		}
		return
	}
	base := h * f32(1 - (0 - x.yr[0]) / (x.yr[1] - x.yr[0]))
	base = clamp(base, 0, h)
	if x.p.kind == .Bar {
		n := min(len(pts), max(1, int(w)))
		for j in 0 ..< n {
			i := j * len(pts) / n
			px, py, ok := plot_xy(x, pts[i], w, h)
			if ok {
				bw := max(1, w / f32(n) - 1)
				bf.quad(c, {px - bw / 2, min(py, base), bw, max(1, abs(base - py))}, col, 1)
			}
		}
		return
	}
	// Per-pixel X envelope: projects actual X with linear interpolation while bounding geometry by width.
	if len(pts) == 0 do return
	dx, dy := x.xr[1] - x.xr[0], x.yr[1] - x.yr[0]
	if !(dx > 0 && dy > 0 && core.finite(dx) && core.finite(dy)) do return
	cols := clamp(int(math.ceil(f64(w))), 1, 4096)
	col_w := w / f32(cols)
	env, err := make([][2]f32, cols, bf.frame_allocator(c.ui)) // the frame arena lives until the next begin
	if err != nil do return
	for &e in env do e = {max(f32), -max(f32)}
	// Limit full-width backtracking while preserving every segment endpoint.
	interpolation_budget := 4 * cols
	add :: proc(env: [][2]f32, j: int, y: f32) {
		if j >= 0 && j < len(env) && core.finite(f64(y)) {
			env[j][0] = min(env[j][0], y)
			env[j][1] = max(env[j][1], y)
		}
	}
	y_at :: proc(a, b: Plot_Point, span_x, t_x: f64) -> f64 {
		t := clamp((t_x - a.x) / span_x, 0, 1)
		return a.y + (b.y - a.y) * t
	}
	have_prev := false
	prev: Plot_Point
	for p in pts {
		if !(core.finite(p.x) && core.finite(p.y)) {
			have_prev = false
			continue
		}
		if !have_prev {
			px := (p.x - x.xr[0]) / dx * f64(cols)
			py := f32((1 - (p.y - x.yr[0]) / dy) * f64(h))
			if px >= 0 && px <= f64(cols) do add(env, clamp(int(math.floor(px)), 0, cols - 1), py)
			prev, have_prev = p, true
			continue
		}
		a, b := prev, p
		prev = p
		if a.x > b.x do a, b = b, a
		if b.x < x.xr[0] || a.x > x.xr[1] do continue
		lo_x, hi_x := max(a.x, x.xr[0]), min(b.x, x.xr[1])
		j0 := clamp(int(math.floor((lo_x - x.xr[0]) / dx * f64(cols))), 0, cols - 1)
		j1 := clamp(int(math.floor((hi_x - x.xr[0]) / dx * f64(cols))), 0, cols - 1)
		span_x := b.x - a.x
		if span_x <= 0 {
			add(env, j0, f32((1 - (a.y - x.yr[0]) / dy) * f64(h)))
			add(env, j0, f32((1 - (b.y - x.yr[0]) / dy) * f64(h)))
			continue
		}
		add(env, j0, f32((1 - (y_at(a, b, span_x, lo_x) - x.yr[0]) / dy) * f64(h)))
		add(env, j1, f32((1 - (y_at(a, b, span_x, hi_x) - x.yr[0]) / dy) * f64(h)))
		steps := min(j1 - j0, interpolation_budget)
		for j in j0 ..< j0 + steps {
			edge_x := x.xr[0] + f64(j + 1) / f64(cols) * dx
			edge_y := f32((1 - (y_at(a, b, span_x, edge_x) - x.yr[0]) / dy) * f64(h))
			add(env, j, edge_y)
			add(env, j + 1, edge_y)
		}
		interpolation_budget -= steps
	}
	for e, j in env {
		if e[0] > e[1] || e[1] < 0 || e[0] > h do continue
		top := clamp(e[0], 0, h - 1)
		bot := clamp(e[1], top, h)
		bf.quad(c, {f32(j) * col_w, top, max(1, col_w), max(1, bot - top)}, col)
	}
}

// The centres of the 48 segments on a unit circle, from the top clockwise.
@(private) UNIT_RING: [48][2]f32

@(private, init) unit_ring_init :: proc "contextless" () {
	for &p, i in UNIT_RING {
		a := f64(i) * math.PI * 2 / 48 - math.PI / 2
		p = {f32(math.cos(a)), f32(math.sin(a))}
	}
}

// A circular indicator. Non-finite values are empty; all other values clamp to 0..1.
circular_progress :: proc(parent: bf.Element, th: core.Theme, fraction: f32, tone := core.Tone.Accent, style := bf.Style{}) -> bf.Element {
	v := fraction if core.finite(f64(fraction)) else 0
	x := bf.frame_new(parent.ui, Circular_Ctx)
	x.th, x.tone = th, tone
	x.v = clamp(v, 0, 1)
	s := core.style_merge({width = 36, height = 36, min_width = 36}, style)
	core.hook(parent.ui, &s, x, paint = circular_paint)
	return bf.div(parent, s)
}

@(private) Circular_Ctx :: struct {th: core.Theme, v: f32, tone: core.Tone}

@(private) circular_paint :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Circular_Ctx)user
	r := min(c.bounds.w, c.bounds.h) / 2 - 2
	if r <= 1 do return
	// 48 short arc segments avoid dependence on backend line primitives.
	count := int(math.round(f64(x.v * 48)))
	for unit, i in UNIT_RING {
		px := c.bounds.w / 2 + r * unit.x
		py := c.bounds.h / 2 + r * unit.y
		if i < count {
			bf.quad(c, {px - 1.5, py - 1.5, 3, 3}, core.tone_color(x.th, x.tone), 1)
		} else {
			bf.quad(c, {px - 1, py - 1, 2, 2}, x.th.colors.divider, 1)
		}
	}
}

// A clipped placeholder with a caller-driven shimmer phase in [0,1).
skeleton :: proc(parent: bf.Element, th: core.Theme, phase: f32 = 0, style := bf.Style{}) -> bf.Element {
	x := bf.frame_new(parent.ui, Skeleton_Ctx)
	x.th = th
	x.phase = phase if core.finite(f64(phase)) else 0
	s := core.style_merge({height = 18, bg = th.colors.raised, radius = th.radii.small, clip = true}, style)
	core.hook(parent.ui, &s, x, paint = skeleton_paint)
	return bf.div(parent, s)
}

@(private) Skeleton_Ctx :: struct {th: core.Theme, phase: f32}

@(private) skeleton_paint :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Skeleton_Ctx)user
	w, h := c.bounds.w, c.bounds.h
	if w <= 0 || h <= 0 do return
	p := x.phase - math.floor(x.phase)
	center := (p * 1.5 - 0.25) * w
	width := max(8, w * 0.22)
	left := max(0, center - width / 2)
	right := min(w, center + width / 2)
	if right > left do bf.quad(c, {left, 0, right - left, h}, core.mix(x.th.colors.raised, x.th.colors.hover, 0.5))
}

Node :: struct {x, y, w, h: f32, label: string}

Node_Edge :: struct {from, to: int}

Node_Editor :: struct {nodes: []Node, edges: ^[dynamic]Node_Edge, style: bf.Style}

@(private) Node_View :: struct {selected, dragging: int, last_x, last_y, pan_x, pan_y: f32, panning: bool}

@(private) Node_Ctx :: struct {
	th:    core.Theme,
	nodes: []Node,
	edges: ^[dynamic]Node_Edge,
	view:  ^Node_View,
	el:    bf.Element,
}

// Nodes can be selected and dragged with the primary button, connected by Ctrl-clicking a source
// then destination, and panned with the middle button or by dragging empty canvas with primary.
node_editor :: proc(parent: bf.Element, th: core.Theme, id: u64, e: Node_Editor) -> bf.Element {
	x := bf.frame_new(parent.ui, Node_Ctx)
	x.th, x.nodes, x.edges = th, e.nodes, e.edges
	view, created := bf.keep(parent.ui, id, Node_View)
	if created {
		view.selected, view.dragging = -1, -1
	}
	x.view = view
	if !node_held(parent.ui, id) do view.dragging, view.panning = -1, false
	s := core.style_merge({height = 260, bg = th.colors.inset, clip = true, focus = th.colors.accent}, e.style)
	s.id, s.focusable, s.aux_buttons = id, true, true
	core.hook(parent.ui, &s, x, on_event = node_event, paint = node_paint)
	if s.disabled {
		view.dragging, view.panning = -1, false
		core.inert_disabled(&s)
	}
	x.el = bf.div(parent, s)
	// Stack zero-advance anchors using existing gap positioning; nodes clip to their own and the editor's bounds.
	overlay := bf.div(x.el, {width = 1, height = 1, gap = -1})
	for n, i in e.nodes {
		if n.w <= 0 || n.h <= 0 do continue
		xx, yy := n.x + view.pan_x, n.y + view.pan_y
		if !(core.finite(f64(xx)) && core.finite(f64(yy)) && core.finite(f64(n.w)) && core.finite(f64(n.h))) do continue
		if xx + n.w <= 0 || yy + n.h <= 0 do continue
		if s.width > 0 && xx >= s.width do continue
		if s.height > 0 && yy >= s.height do continue
		anchor := bf.div(overlay, {width = 1, height = 1, gap = yy - s.padding.top})
		bf.div(anchor, {})
		row := bf.div(anchor, {direction = .Row, gap = xx - s.padding.left})
		bf.div(row, {})
		// Paint each body and its caption together, in hit-test order.
		label := n.label if n.w > 8 && n.h > 4 else ""
		bf.label(row, label, {
			width = n.w, height = n.h, padding = {left = 4, top = 4, right = 4}, clip = true,
			fg = th.colors.text, font_size = th.font.caption, radius = th.radii.small,
			bg = th.colors.selected if i == view.selected else th.colors.raised,
			border = th.colors.outline, border_width = 1, user = x, paint = node_accent,
		})
	}
	return x.el
}

@(private) node_accent :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Node_Ctx)user
	bf.quad(c, {0, 0, c.bounds.w, 4}, x.th.colors.accent, x.th.radii.small)
}

@(private) node_hit :: proc(x: ^Node_Ctx, px, py: f32) -> int {
	for i := len(x.nodes) - 1; i >= 0; i -= 1 {
		n := x.nodes[i]
		if px >= n.x + x.view.pan_x && px <= n.x + n.w + x.view.pan_x && py >= n.y + x.view.pan_y && py <= n.y + n.h + x.view.pan_y do return i
	}
	return -1
}

// The editor holds the primary press or a middle drag. A press on a child does not count.
@(private) node_held :: proc(ui: ^bf.UI, id: u64) -> bool {
	return bf.captured(ui, id) || (ui.state.aux == id && ui.state.button == .Middle)
}

@(private) node_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	x := cast(^Node_Ctx)user
	ui := x.el.ui
	#partial switch ev.kind {
	case .Down:
		if !node_held(ui, id) do return false
		x.view.last_x, x.view.last_y = ev.x, ev.y
		if ev.button == .Middle {
			x.view.panning = true
			return true
		}
		if ev.button != .Primary do return false
		b := bf.bounds(x.el)
		hit := node_hit(x, ev.x - b.x, ev.y - b.y)
		if ev.ctrl && hit >= 0 {
			if x.view.selected >= 0 && x.view.selected < len(x.nodes) && hit != x.view.selected {
				if x.edges != nil do append(x.edges, Node_Edge{x.view.selected, hit})
				x.view.selected = -1
			} else {
				x.view.selected = hit
			}
			return true
		}
		x.view.selected, x.view.dragging = hit, hit
		x.view.panning = hit < 0
		return true
	case .Move:
		if !node_held(ui, id) {
			x.view.dragging, x.view.panning = -1, false
			return false
		}
		dx, dy := ev.x - x.view.last_x, ev.y - x.view.last_y
		x.view.last_x, x.view.last_y = ev.x, ev.y
		if x.view.panning {
			x.view.pan_x += dx
			x.view.pan_y += dy
			return true
		}
		if x.view.dragging >= 0 && x.view.dragging < len(x.nodes) && bf.captured(ui, id) {
			x.nodes[x.view.dragging].x += dx
			x.nodes[x.view.dragging].y += dy
			return true
		}
	case .Up:
		if ev.button != .Primary && ev.button != .Middle do return false
		x.view.dragging, x.view.panning = -1, false
		return ev.button == .Middle || bf.released_from(ui) == id
	case .Key_Down:
		if ev.key == .Escape do x.view.dragging, x.view.panning = -1, false
	case .Blur:
		x.view.dragging, x.view.panning = -1, false
	}
	return false
}

// The edges. The nodes are elements above them.
@(private) node_paint :: proc(c: bf.Canvas, user: rawptr) {
	x := cast(^Node_Ctx)user
	if c.bounds.w <= 0 || c.bounds.h <= 0 do return
	if x.edges != nil {
		for edge in x.edges {
			if edge.from < 0 || edge.to < 0 || edge.from >= len(x.nodes) || edge.to >= len(x.nodes) do continue
			a, b := x.nodes[edge.from], x.nodes[edge.to]
			ax, ay := a.x + a.w / 2 + x.view.pan_x, a.y + a.h / 2 + x.view.pan_y
			bx, by := b.x + b.w / 2 + x.view.pan_x, b.y + b.h / 2 + x.view.pan_y
			steps := min(256, max(1, int(max(abs(bx - ax), abs(by - ay)))))
			for j in 0 ..< steps {
				t := f32(j) / f32(steps)
				bf.quad(c, {ax + (bx - ax) * t - 1, ay + (by - ay) * t - 1, 2, 2}, x.th.colors.muted)
			}
		}
	}
}
