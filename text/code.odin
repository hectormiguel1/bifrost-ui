package ui_text

import bf "shared:bifrost"
import bft "shared:bifrost/text"
import "base:runtime"
import "core:fmt"
import "core:strings"
import "../core"

Code :: struct {
	first:  int, // number of the first line; 0 is 1
	marked: int, // number of a line to highlight, as shown; 0 is none
	height: f32, // 0 fills the parent
	style:  bf.Style,
}

@(private) Code_Ctx :: struct {
	id, theme_key: u64,
	lines:  []string,
	first:  int, // number of the first line, at least 1
	marked: int, // number of the line to highlight, as shown
	th:     core.Theme,
	gutter: f32,
	alloc:  runtime.Allocator, // frame memory, captured before any row builds
}

// Numbered lines in monospace. Only rows in view are built.
code_view :: proc(parent: bf.Element, th: core.Theme, id: u64, lines: []string, o := Code{}) -> bf.Element {
	ui, c := parent.ui, th.colors
	v, _ := bf.keep(ui, id, core.View)
	x := bf.frame_new(ui, Code_Ctx)
	first := o.first if o.first != 0 else 1
	x^ = {
		id = id, theme_key = core.row_theme_key(th), lines = lines, th = th,
		first = first, marked = o.marked, alloc = bf.frame_allocator(ui),
	}
	s := core.style_merge({bg = c.inset, fg = c.text, font_size = th.font.body}, o.style)
	cw, _ := bft.measure(&ui.font, "0", s.font_size, mono = true)
	x.gutter = gutter_width(first + len(lines), 2, cw)
	return core.view_list(parent, id, v, len(lines), core.row_height(th) - 6, o.height, code_row, x, s)
}

// Width of a right aligned number column that holds values up to largest, plus pad characters.
@(private) gutter_width :: proc(largest, pad: int, cw: f32) -> f32 {
	digits := 1
	for n := largest; n >= 10; n /= 10 do digits += 1
	return f32(digits + pad) * cw
}

@(private) code_row :: proc(row: bf.Element, index: int, user: rawptr) {
	x := cast(^Code_Ctx)user
	c := x.th.colors
	number := x.first + index
	line := bf.div(row, {direction = .Row, align = .Stretch, grow = 1, bg = c.selected if number == x.marked else bf.Color{}})
	key := bf.hash_values(number, x.gutter, x.lines[index], x.theme_key)
	core.cached_row(line, x.id, index, key, code_cells, x)
}

@(private) code_cells :: proc(line: bf.Element, index: int, user: rawptr) {
	x := cast(^Code_Ctx)user
	number := x.first + index
	bf.label(line, fmt.aprintf("%d", number, allocator = x.alloc), {
		width = x.gutter, padding = {right = x.th.space.md}, text_align = .End, mono = true, fg = x.th.colors.muted,
	})
	bf.label(line, code_expand_tabs(x.alloc, x.lines[index]), {grow = 1, shrink = 1, clip = true, mono = true})
}

@(private)
code_expand_tabs :: proc(alloc: runtime.Allocator, value: string) -> string {
	if strings.index_byte(value, '\t') < 0 do return value
	expanded, err := strings.expand_tabs(value, 4, alloc)
	return expanded if err == nil else value
}
