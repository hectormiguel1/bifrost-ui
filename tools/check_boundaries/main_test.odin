#+test
package check_boundaries

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

@(test)
build_constraints :: proc(t: ^testing.T) {
	cases := [?]struct {
		lines: []string,
		js:    bool,
	}{
		{nil, true},
		{{"#+build !js"}, false},
		{{"#+build js"}, true},
		{{"#+build linux, darwin"}, false},
		{{"#+build !windows, js"}, true},
		{{"#+build linux, wasm32 !windows", "#+build js"}, true},
		{{"#+build js", "#+build !wasm32"}, false},
		{{"#+build js !wasm32"}, false},
		{{"  // header", "#+feature x", "package example", "#+build !js"}, true},
		{{"#+buildlinux,\tjs"}, true},
		{{"#+build"}, true},
		{{"#+build !!js"}, false},
	}
	for item in cases {
		testing.expect_value(t, admits_js(item.lines), item.js)
	}
}

@(test)
resolve_paths :: proc(t: ^testing.T) {
	cases := [?]struct {
		dir, input, collection, path, local: string,
	}{
		{".", "shared:other:target", "shared", "other:target", ""},
		{".", ":foo", "", "foo", ""},
		{".", "", "", "", "."},
		{"controls", "./../viewport/./render", "", "", "viewport/render"},
		{"controls", "..", "", "", "."},
		{"controls", "../..", "", "", ""},
		{"controls", "../../other", "", "", ""},
		{"controls", "/viewport/..", "", "", "/"},
		{"controls", "//viewport", "", "", "//viewport"},
		{"controls", "foo\\bar", "", "", "controls/foo\\bar"},
	}
	for item in cases {
		collection, path, local := resolve(item.dir, item.input, context.temp_allocator)
		testing.expect_value(t, collection, item.collection)
		testing.expect_value(t, path, item.path)
		testing.expect_value(t, local, item.local)
	}
}

Fixture :: struct {
	path, text: string,
}

make_fixture :: proc(t: ^testing.T, files: []Fixture) -> string {
	tmp, join_err := filepath.join({#directory, "../..", "build", "tmp"}, context.temp_allocator)
	testing.expect_value(t, join_err, nil)
	dir_err := os.make_directory_all(tmp)
	testing.expect(t, dir_err == nil || dir_err == .Exist)
	root, err := os.make_directory_temp(tmp, "check-boundaries-*", context.temp_allocator)
	testing.expect_value(t, err, nil)
	if err != nil {
		return ""
	}
	for file in files {
		path, path_err := filepath.join({root, file.path}, context.temp_allocator)
		testing.expect_value(t, path_err, nil)
		fixture_dir_err := os.make_directory_all(filepath.dir(path))
		testing.expect(t, fixture_dir_err == nil || fixture_dir_err == .Exist)
		testing.expect_value(t, os.write_entire_file(path, file.text), nil)
	}
	return root
}

@(test)
clean_root :: proc(t: ^testing.T) {
	root := make_fixture(t, {
		{"aliases.odin", "package ui\r\nimport \"controls\"\r\nAlpha :: actual_name.Aé // comment\r\n"},
		{"controls/a.odin", "package actual_name\u2028  @(x) @(y) Aé : int\n\timport \"core:os\"\nimport \"shared:weave_extra\""},
		{"controls/b.odin", " \n// header\n#+build !js\npackage later\nimport \"core:os/sub\""},
		{"viewport/a.odin", "package viewport\nimport \"vendor:vulkan\""},
		{"controls/no_test.odin", "import \"..\""},
		{"controls/.hidden/skip.odin", "import \"../..\""},
		{"controls/docs/skip.odin", "import \"core:os\""},
	})
	if root == "" {
		return
	}
	defer testing.expect_value(t, os.remove_all(root), nil)

	output, status, stderr := check_root(root)
	defer delete(output)
	testing.expect_value(t, status, 0)
	testing.expect_value(t, stderr, false)
	testing.expect_value(t, output,
		"portable: (root), controls; native: viewport\n" +
		"check-boundaries: OK; 4 production files, 5 imports, 3 JS-capable, 1 simple facade aliases checked, 0 other root declarations\n",
	)
}

@(test)
rule_violations :: proc(t: ^testing.T) {
	root := make_fixture(t, {
		{"aliases.odin", "package ui\nimport c \"controls\"\nimport d \"controls\"\nimport _ \"controls\"\nA :: c.Okay\nA :: c.Missing\nB :: d.Okay\nC :: _.Okay\nCompound :: c.Okay + 1"},
		{"controls/a.odin", "package controls\nimport \"..\"\nimport v \"../viewport/child\"\n  import \"shared:bifrost/desktop/sub\"\nimport . \"shared:bifrost/present\"\nimport \"vendor:vulkan\"\nimport \"shared:weave/x\"\nimport \"core:os/sub\"\nOkay : int"},
		{"controls/a/deep.odin", "package deep\nimport \"../..\""},
		{"z.odin", "import \"viewport\"\nA :: 1"},
		{"viewport/z_test.odin", "package viewport"},
	})
	if root == "" {
		return
	}
	defer testing.expect_value(t, os.remove_all(root), nil)

	output, status, stderr := check_root(root)
	defer delete(output)
	testing.expect_value(t, status, 1)
	testing.expect_value(t, stderr, false)
	testing.expect_value(t, output, ```
		portable: (root), controls, controls/a; native: none
		z.odin:1: portable package imports native dir 'viewport'
		controls/a.odin:2: subpackage imports root facade
		controls/a.odin:3: portable package imports native dir 'viewport/child'
		controls/a.odin:4: portable package imports shared:bifrost/desktop/sub
		controls/a.odin:5: portable package imports shared:bifrost/present
		controls/a.odin:6: portable package imports vendor:vulkan
		controls/a.odin:7: portable package imports shared:weave/x
		controls/a.odin:8: JS-capable file imports core:os
		controls/a/deep.odin:2: subpackage imports root facade
		aliases.odin:6: duplicate facade declaration 'A' (line 5)
		aliases.odin:6: stale alias 'A': 'c.Missing' is not declared in 'controls'
		aliases.odin:7: duplicate alias 'B' of 'controls.Okay' (also 'A')
		aliases.odin:8: alias 'C' targets '_', which the facade does not import
		z.odin:2: duplicate facade declaration 'A' (line 5)
		tools/check_boundaries/main.odin:0: native dir 'viewport' has no production files; update NATIVE_DIR
		check-boundaries: FAIL, 15 violation(s); 4 production files, 12 imports, 4 JS-capable, 4 simple facade aliases checked, 2 other root declarations
		``` + "\n",
	)
}

@(test)
missing_facade :: proc(t: ^testing.T) {
	root := make_fixture(t, {{"aliases.odin/nested.odin", "package nested"}})
	if root == "" {
		return
	}
	defer testing.expect_value(t, os.remove_all(root), nil)
	output, status, stderr := check_root(root)
	defer delete(output)
	testing.expect_value(t, status, 2)
	testing.expect_value(t, stderr, true)
	testing.expect_value(t, output, strings.concatenate({"check-boundaries: no root facade aliases.odin under ", root, "\n"}, context.temp_allocator))
}

@(test)
invalid_utf8_replacement :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	text := "a\xff\xfe\xe1\x80b\xf0\x90\x80c\xed\xa0\x80d"
	testing.expect_value(t, replace_invalid_utf8(text), "a\ufffd\ufffd\ufffdb\ufffdc\ufffd\ufffd\ufffdd")
}
