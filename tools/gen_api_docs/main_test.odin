#+test
package gen_api_docs

import "core:slice"
import "core:testing"

@(test)
kinds :: proc(t: ^testing.T) {
	testing.expect_value(t, kind_of("proc(a: int) {"), "proc")
	testing.expect_value(t, kind_of("struct($T: typeid) {"), "struct")
	testing.expect_value(t, kind_of("bit_set[Flag]"), "bit_set")
	testing.expect_value(t, kind_of("distinct u32"), "type")
	testing.expect_value(t, kind_of("procedure_count"), "const")
	testing.expect_value(t, kind_of("core.row"), "const")
}

@(test)
file_source :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `#+build !js
package demo

import "../core"
import mu "vendor:microui"

// Adds.
//   indented
add :: proc(
	a: int,
	b: int,
) -> int {
	LOCAL :: 1
}

@(private)
hidden :: proc() {}

_skipped :: 1

Point :: struct {
	// comment
	x: int,

	y: int,
}

Mode :: enum {A, B}
`
	aliases: Aliases
	aliases["demo.add"] = "sum"
	symbols: [dynamic]Symbol
	imports: [dynamic]string
	parse_file_source("demo", "demo/a.odin", source, aliases, &symbols, &imports)

	testing.expect(t, slice.equal(imports[:], []string{"../core", "vendor:microui"}))
	if !testing.expect_value(t, len(symbols), 3) {
		return
	}
	add, point, mode := symbols[0], symbols[1], symbols[2]
	testing.expect_value(t, add.sig, "add :: proc( a: int, b: int, ) -> int")
	testing.expect_value(t, add.kind, "proc")
	testing.expect_value(t, add.doc, "Adds.\n  indented")
	testing.expect_value(t, add.root_alias.? or_else "", "sum")
	testing.expect_value(t, add.line, 9)
	testing.expect_value(t, len(add.fields), 0)
	testing.expect(t, slice.equal(add.build, []string{"#+build !js"}))
	testing.expect_value(t, point.sig, "Point :: struct")
	testing.expect(t, slice.equal(point.fields, []string{"x: int,", "y: int,"}))
	testing.expect(t, point.root_alias == nil)
	testing.expect_value(t, mode.sig, "Mode :: enum")
	testing.expect(t, slice.equal(mode.fields, []string{"A, B"}))
}

@(test)
aliases_source :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	aliases := parse_aliases_source(
		`package ui
import "core"
import l "layout"
row :: core.row
Studio :: l.Studio
other :: strings.other
N :: 1
	indented :: core.indented
`,
	)
	testing.expect_value(t, len(aliases), 2)
	testing.expect_value(t, aliases["core.row"], "row")
	testing.expect_value(t, aliases["layout.Studio"], "Studio")
}

@(test)
json_strings_nulls_and_empty_arrays :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	w: Writer
	write_string(&w, "a\"\\\n\t\x01ö")
	testing.expect_value(t, string(w.b.buf[:]), `"a\"\\\n\t\u0001ö"`)

	w = {}
	open(&w, '[')
	write_symbol(&w, {name = "x"})
	close(&w, ']')
	testing.expect_value(
		t,
		string(w.b.buf[:]),
		`[
  {
    "name": "x",
    "kind": "",
    "sig": "",
    "root_alias": null,
    "doc": "",
    "fields": [],
    "field_count": 0,
    "file": "",
    "line": 0,
    "build": []
  }
]`,
	)
}
