package data

import bf "shared:bifrost"
import "core:bytes"
import "core:math"
import "core:mem"
import "../controls"
import "../core"

TREE_CHEVRON_W :: f32(16)
TREE_ICON_GAP  :: f32(2)
TREE_ICON_SIZE :: f32(18)
TREE_PREFIX_BASE :: TREE_CHEVRON_W + TREE_ICON_GAP + TREE_ICON_SIZE

// Retained scratch for computing tree connector lines across the visible window in linear time.
@(private) Tree_Branches :: struct {
	nodes:    []Tree_Node,
	visible:  []int, // nil when all nodes are open
	count:    int,
	row_h:    f32,
	view_h:   f32,
	first:    int,
	last:     int,
	ready:    bool,
	offsets:  [dynamic]int,
	flags:    [dynamic]bool,
	has_next: [dynamic]bool,
}

@(private) Tree_Prefix :: struct {
	flags:    []bool, // 1-based depth flags stored as 0 ..< depth
	depth:    int,
	parent:   bool,
	expanded: bool,
	guide:    bf.Color,
	chevron:  bf.Color,
}

@(private) tree_branches_init :: proc(b: ^Tree_Branches, alloc: mem.Allocator) {
	b.offsets.allocator = alloc
	b.flags.allocator = alloc
	b.has_next.allocator = alloc
}

@(private) tree_branches_destroy :: proc(b: ^Tree_Branches) {
	delete(b.offsets)
	delete(b.flags)
	delete(b.has_next)
}

@(private) tree_branches_clear :: proc(b: ^Tree_Branches) {
	b.nodes, b.visible = nil, nil
	b.count, b.first, b.last, b.ready = 0, 0, 0, false
}

@(private) tree_branches_reset :: proc(
	b: ^Tree_Branches, nodes: []Tree_Node, visible: []int, count: int, row_h, view_h: f32,
) {
	tree_branches_clear(b)
	b.nodes, b.visible, b.count = nodes, visible, count
	b.row_h, b.view_h = row_h, view_h
}

@(private) tree_visible_rows :: proc(
	nodes: []Tree_Node, open: []bool, visible: ^[dynamic]int, target: int,
) -> (out: []int, count, row: int) {
	n := len(nodes)
	row = -1
	#assert(size_of(bool) == 1) // the flags are read as bytes below
	if bytes.index_byte(transmute([]u8)open, 0) < 0 {
		if target >= 0 && target < n do row = target
		return nil, n, row
	}
	err := non_zero_resize(visible, n)
	assert(err == nil)
	// Nodes deeper than `closed` sit inside a collapsed node.
	closed := max(int)
	for &node, i in nodes {
		if node.depth > closed do continue
		closed = max(int) if open[i] else node.depth
		if i == target do row = count
		visible[count] = i
		count += 1
	}
	return visible[:count], count, row
}

@(private) tree_is_parent :: proc(nodes: []Tree_Node, node: int) -> bool {
	return node >= 0 && node + 1 < len(nodes) && nodes[node + 1].depth > nodes[node].depth
}

// A table clips the arrow to its first cell, so `first` stops the hit at that cell's rendered edge.
// A zero `first` (tree_view) leaves the arrow's own box as the target.
@(private) tree_chevron_hit :: proc(list_el: bf.Element, th: core.Theme, depth: int, x: f32, first: bf.Element) -> bool {
	left := bf.bounds(list_el).x + th.space.md + f32(max(depth, 0)) * TREE_INDENT
	right := left + TREE_CHEVRON_W
	if first.ui != nil {
		cell := bf.bounds(first)
		left, right = max(left, cell.x), min(right, cell.x + cell.w)
	}
	return x >= left && x < right
}

@(private) tree_branch_depth :: proc(b: ^Tree_Branches, row: int) -> int {
	i := row if b.visible == nil else b.visible[row]
	return clamp(b.nodes[i].depth, 0, row)
}

// Computes exact has-next-sibling flags for every depth 1..=depth(r) on rows [first, last).
// One forward lookahead from `last` resolves offscreen ancestors; one reverse pass fills the window.
@(private) tree_branches_fill :: proc(b: ^Tree_Branches, first, last: int) {
	hi := min(last, b.count)
	lo := clamp(first, 0, hi)
	win := hi - lo
	if win <= 0 {
		b.first, b.last, b.ready = lo, hi, true
		return
	}
	err := non_zero_resize(&b.offsets, win)
	assert(err == nil)
	total, max_d := 0, 0
	for r in lo ..< hi {
		d := tree_branch_depth(b, r)
		b.offsets[r - lo] = total
		total += d
		if d > max_d do max_d = d
	}
	err = non_zero_resize(&b.flags, total)
	assert(err == nil)
	err = non_zero_resize(&b.has_next, max_d + 1)
	assert(err == nil)
	for &f in b.has_next do f = false

	tail_d := tree_branch_depth(b, hi - 1)
	unresolved := tail_d
	for j := hi; j < b.count && unresolved >= 1; j += 1 {
		dj := tree_branch_depth(b, j)
		if dj <= unresolved {
			if dj >= 1 do b.has_next[dj] = true
			unresolved = dj - 1
		}
	}

	prev_d := tail_d
	for r := hi - 1; r >= lo; r -= 1 {
		d := tree_branch_depth(b, r)
		if r < hi - 1 {
			if d == prev_d {
				if d >= 1 do b.has_next[d] = true
			} else if d > prev_d {
				for l := prev_d + 1; l <= d; l += 1 do b.has_next[l] = false
				if prev_d >= 1 do b.has_next[prev_d] = true
			}
		}
		if d > 0 {
			off := b.offsets[r - lo]
			copy(b.flags[off:off + d], b.has_next[1:d + 1])
		}
		prev_d = d
	}
	b.first, b.last, b.ready = lo, hi, true
}

@(private) tree_branches_flags :: proc(b: ^Tree_Branches, row, depth: int) -> []bool {
	d := clamp(depth, 0, row)
	if d <= 0 do return nil
	if !b.ready || row < b.first || row >= b.last {
		est := 32
		if b.view_h > 0 && b.row_h > 0 do est = max(1, int(math.ceil(b.view_h / b.row_h)))
		tree_branches_fill(b, row, row + est + 8)
	}
	off := b.offsets[row - b.first]
	return b.flags[off:off + d]
}

@(private) tree_prefix :: proc(
	parent: bf.Element, th: core.Theme, b: ^Tree_Branches, row, node_i: int, open: bool,
	icon: proc(slot: bf.Element, th: core.Theme, user: rawptr, node: int, expanded: bool) = nil,
	user: rawptr = nil,
) -> bf.Element {
	node := b.nodes[node_i]
	depth := clamp(node.depth, 0, row)
	is_parent := tree_is_parent(b.nodes, node_i)
	expanded := is_parent && open
	p := bf.frame_new(parent.ui, Tree_Prefix)
	raw := tree_branches_flags(b, row, depth)
	copied: []bool
	if len(raw) > 0 {
		copied = bf.frame_slice(parent.ui, bool, len(raw))
		copy(copied, raw)
	}
	p^ = {
		flags = copied,
		depth = depth,
		parent = is_parent,
		expanded = expanded,
		guide = core.fade(th.colors.muted, 0.20),
		chevron = th.colors.muted,
	}
	el := bf.div(parent, {
		direction = .Row,
		align = .Center,
		justify = .End,
		width = f32(depth) * TREE_INDENT + TREE_PREFIX_BASE,
		min_width = TREE_PREFIX_BASE,
		height = b.row_h,
		shrink = 0,
		paint = tree_prefix_paint,
		user = p,
	})
	if icon != nil {
		slot := bf.div(el, {
			width = TREE_ICON_SIZE, height = TREE_ICON_SIZE,
			direction = .Column, align = .Center, justify = .Center, shrink = 0,
		})
		icon(slot, th, user, node_i, expanded)
	} else {
		controls.file_icon(el, th, node.label, is_parent, expanded)
	}
	return el
}

@(private) tree_prefix_paint :: proc(c: bf.Canvas, user: rawptr) {
	p := cast(^Tree_Prefix)user
	h := c.bounds.h
	mid := math.floor(h * 0.5)
	for l in 0 ..< p.depth {
		x := math.floor(f32(l) * TREE_INDENT + TREE_CHEVRON_W * 0.5)
		has_more := l < len(p.flags) && p.flags[l]
		if l < p.depth - 1 {
			if has_more do bf.quad(c, {x, 0, 1, h}, p.guide)
			continue
		}
		// Avoid overlapping the corner pixel so translucent guide strokes keep uniform density.
		bf.quad(c, {x, 0, 1, h if has_more else mid + 1}, p.guide)
		x_end := f32(p.depth) * TREE_INDENT + (2 if p.parent else TREE_CHEVRON_W - 2)
		if x_end > x + 1 do bf.quad(c, {x + 1, mid, x_end - (x + 1), 1}, p.guide)
	}
	if !p.parent do return
	cx := math.floor(f32(p.depth) * TREE_INDENT + TREE_CHEVRON_W * 0.5) + 0.5
	cy := mid + 0.5
	stroke :: f32(1.2)
	half :: stroke * 0.5
	steps :: 6
	for i in 0 ..= steps {
		t := f32(i) * 0.5
		if p.expanded {
			bf.quad(c, {cx - 3 + t - half, cy - 1.5 + t - half, stroke, stroke}, p.chevron)
			if i > 0 do bf.quad(c, {cx + t - half, cy + 1.5 - t - half, stroke, stroke}, p.chevron)
		} else {
			bf.quad(c, {cx - 1.5 + t - half, cy - 3 + t - half, stroke, stroke}, p.chevron)
			if i > 0 do bf.quad(c, {cx + 1.5 - t - half, cy + t - half, stroke, stroke}, p.chevron)
		}
	}
}
