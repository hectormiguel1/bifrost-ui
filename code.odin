package ui

import bf "bifrost:."
import bft "bifrost:text"

Code :: struct {
	first:  int, // number of the first line; 0 is 1
	marked: int, // number of a line to highlight, as shown; 0 is none
	height: f32, // 0 fills the parent
	style:  bf.Style,
}

@(private) Code_Ctx :: struct {
	ui:     ^bf.UI,
	lines:  []string,
	first:  int, // number of the first line, at least 1
	marked: int, // number of the line to highlight, as shown
	th:     Theme,
	gutter: f32,
}

// Numbered lines in monospace. Only rows in view are built.
// shortcut: a tab draws as one character; expand tabs before passing lines if that matters.
code_view :: proc(parent: bf.Element, th: Theme, id: u64, lines: []string, o := Code{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	v, _ := bf.keep(ui, id, View)
	x := bf.frame_new(ui, Code_Ctx)
	first := o.first if o.first != 0 else 1
	x^ = {ui = ui, lines = lines, th = th, first = first, marked = o.marked}
	digits := 1
	for n := first + len(lines); n >= 10; n /= 10 do digits += 1
	cw, _ := bft.measure(&ui.font, "0", th.font.body, mono = true)
	x.gutter = f32(digits + 2) * cw
	s := style_merge({bg = c.inset, fg = c.text, font_size = th.font.body}, o.style)
	return view_list(parent, id, v, len(lines), row_height(th) - 6, o.height, code_row, x, s)
}

@(private) code_row :: proc(row: bf.Element, index: int, user: rawptr) {
	x := cast(^Code_Ctx)user
	c := x.th.colors
	number := x.first + index
	line := bf.div(row, {direction = .Row, align = .Stretch, grow = 1, bg = c.selected if number == x.marked else bf.Color{}})
	bf.label(line, fstr(x.ui, "%d", number), {
		width = x.gutter, padding = {right = x.th.space.md}, text_align = .End, mono = true, fg = c.muted,
	})
	bf.label(line, x.lines[index], {grow = 1, shrink = 1, clip = true, mono = true})
}
