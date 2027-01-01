// Generates the public Bifröst UI API data used by docs/api.html.
//
// Usage: odin run tools/gen_api_docs -- --write | --check
package gen_api_docs

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

OUTPUT :: "docs/site/api-data.js"
REPO_URL :: "https://github.com/hectormiguel1/bifrost-ui/blob/next"
MAX_FIELDS :: 32

Package_Info :: struct {
	name:    string,
	summary: string,
}

// Output order.
PACKAGES := [?]Package_Info {
	{"core", "Theme values, layout helpers, scrolling, folding, and shared row primitives."},
	{"controls", "Buttons, fields, selection controls, sliders, color tools, and file icons."},
	{"forms", "Calendar, time, validation, autocomplete, tags, and multi-select fields."},
	{"layout", "Responsive studio layouts and split-pane composition."},
	{"navigation", "Tabs, breadcrumbs, navigation rails, and page switching."},
	{"overlays", "Menus, popups, sheets, dialogs, notifications, and status surfaces."},
	{"commands", "Command registration, bindings, search, and command palette support."},
	{"data", "Tables, grids, trees, lists, and data-oriented navigation."},
	{"text", "Rich text, code, logs, diffs, and text editing components."},
	{"workspace", "Docking, workbench panels, asset browsing, and workspace state."},
	{"charts", "Plots, chart primitives, node views, and data visualization helpers."},
	{"animation", "Curves, timelines, transports, and animation controls."},
	{"picker", "Optional browser and file picker integrations."},
	{"viewport", "Optional camera, renderer, stage, and picking APIs for native builds."},
}

Symbol :: struct {
	name:       string,
	kind:       string,
	sig:        string,
	root_alias: Maybe(string),
	doc:        string,
	fields:     []string, // every field; output is capped at MAX_FIELDS
	file:       string,
	line:       int,
	build:      []string,
}

Package :: struct {
	info:    Package_Info,
	deps:    []string,
	files:   []string,
	symbols: []Symbol, // in file, line order
}

// "pkg.symbol" as re-exported by aliases.odin -> root name.
Aliases :: map[string]string

main :: proc() {
	// One-shot tool: everything lives in the temp arena until exit.
	context.allocator = context.temp_allocator

	if len(os.args) != 2 || (os.args[1] != "--write" && os.args[1] != "--check") {
		fmt.eprintln("usage: gen_api_docs (--write | --check)")
		os.exit(2)
	}

	root, root_err := filepath.clean(#directory + "../..", context.allocator)
	if root_err != nil {
		fail(#directory, root_err)
	}
	output := generate(root)
	path := join(root, OUTPUT)

	if os.args[1] == "--write" {
		if err := os.make_directory_all(join(root, "docs/site")); err != nil && err != .Exist {
			fail("docs/site", err)
		}
		if err := os.write_entire_file(path, output); err != nil {
			fail(path, err)
		}
		fmt.println("wrote", OUTPUT)
		return
	}

	current, err := os.read_entire_file(path, context.allocator)
	if err != nil || string(current) != output {
		fmt.eprintln(OUTPUT, "is out of date; run: odin run tools/gen_api_docs -- --write")
		os.exit(1)
	}
	fmt.println(OUTPUT, "matches generated output")
}

fail :: proc(path: string, err: any) -> ! {
	fmt.eprintfln("gen_api_docs: %s: %v", path, err)
	os.exit(1)
}

join :: proc(elems: ..string) -> string {
	path, err := filepath.join(elems, context.allocator)
	if err != nil {
		fail(elems[0], err)
	}
	return path
}

read_source :: proc(path: string) -> string {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fail(path, err)
	}
	return string(data)
}

// Sorted non-test sources of a package, as "pkg/file.odin".
package_files :: proc(root, pkg: string) -> []string {
	dir := join(root, pkg)
	infos, err := os.read_directory_by_path(dir, -1, context.allocator)
	if err != nil {
		fail(dir, err)
	}
	files: [dynamic]string
	for info in infos {
		name := info.name
		if info.type == .Directory || strings.has_prefix(name, ".") {
			continue
		}
		if strings.has_suffix(name, ".odin") && !strings.has_suffix(name, "_test.odin") {
			append(&files, fmt.aprintf("%s/%s", pkg, name))
		}
	}
	slice.sort(files[:])
	return files[:]
}

generate :: proc(root: string) -> string {
	aliases := parse_aliases_source(read_source(join(root, "aliases.odin")))
	version := strings.trim_space(read_source(join(root, "odin-version.txt")))

	packages: [len(PACKAGES)]Package
	for info, i in PACKAGES {
		symbols: [dynamic]Symbol
		deps: [dynamic]string
		files := package_files(root, info.name)
		for file in files {
			parse_file_source(info.name, file, read_source(join(root, file)), aliases, &symbols, &deps)
		}
		slice.sort(deps[:])
		packages[i] = {info, slice.unique(deps[:]), files, symbols[:]}
	}
	return render(version, packages[:])
}

is_ident_byte :: proc(c: u8) -> bool {
	switch c {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
		return true
	}
	return false
}

// Splits a leading identifier off s.
take_ident :: proc(s: string) -> (ident, rest: string, ok: bool) {
	n := 0
	for n < len(s) && is_ident_byte(s[n]) {
		n += 1
	}
	if n == 0 || (s[0] >= '0' && s[0] <= '9') {
		return "", s, false
	}
	return s[:n], s[n:], true
}

// `name :: rhs`, starting at column 0.
parse_decl :: proc(line: string) -> (name, rhs: string, ok: bool) {
	ident, rest := take_ident(line) or_return
	rest = strings.trim_left_space(rest)
	if !strings.has_prefix(rest, "::") {
		return
	}
	return ident, strings.trim_left_space(rest[2:]), true
}

// `import [alias] "path"`, on a trimmed line.
parse_import :: proc(line: string) -> (alias, path: string, ok: bool) {
	rest := strings.trim_prefix(line, "import")
	if len(rest) == len(line) {
		return
	}
	spaced := strings.trim_left_space(rest)
	if !strings.has_prefix(spaced, `"`) {
		if len(spaced) == len(rest) {
			return
		}
		ident, after := take_ident(spaced) or_return
		alias = ident
		spaced = strings.trim_left_space(after)
		if len(spaced) == len(after) {
			return
		}
	} else if len(spaced) == len(rest) {
		return
	}
	if !strings.has_prefix(spaced, `"`) {
		return
	}
	end := strings.index_byte(spaced[1:], '"')
	if end <= 0 {
		return
	}
	return alias, spaced[1:][:end], true
}

parse_aliases_source :: proc(source: string) -> Aliases {
	imports: map[string]string
	rest := source
	for line in strings.split_lines_iterator(&rest) {
		if alias, path, ok := parse_import(strings.trim_space(line)); ok {
			base := path[strings.last_index_byte(path, '/') + 1:]
			imports[alias if alias != "" else base] = path
		}
	}

	aliases: Aliases
	rest = source
	for line in strings.split_lines_iterator(&rest) {
		name, rhs := parse_decl(line) or_continue
		pkg_alias, dotted := take_ident(rhs) or_continue
		if !strings.has_prefix(dotted, ".") {
			continue
		}
		symbol, tail := take_ident(dotted[1:]) or_continue
		if strings.trim_space(tail) != "" {
			continue
		}
		pkg := imports[pkg_alias] or_else pkg_alias
		for info in PACKAGES {
			if info.name == pkg {
				aliases[fmt.aprintf("%s.%s", pkg, symbol)] = name
				break
			}
		}
	}
	return aliases
}

kind_of :: proc(rhs: string) -> string {
	value := strings.trim_left_space(rhs)
	if strings.has_prefix(value, "distinct ") {
		return "type"
	}
	for kind in ([]string{"proc", "struct", "enum", "bit_set", "union", "type", "const"}) {
		if strings.has_prefix(value, kind) && (len(value) == len(kind) || !is_ident_byte(value[len(kind)])) {
			return kind
		}
	}
	return "const"
}

clean_comment :: proc(lines: []string) -> string {
	b := strings.builder_make()
	for line, i in lines {
		text := strings.trim_prefix(strings.trim_left_space(line), "//")
		if i > 0 {
			strings.write_byte(&b, '\n')
		}
		strings.write_string(&b, strings.trim_right_space(strings.trim_prefix(text, " ")))
	}
	return strings.trim_space(strings.to_string(b))
}

brace_delta :: proc(line: string) -> int {
	return strings.count(line, "{") - strings.count(line, "}")
}

// Appends the public declarations and import paths of one file.
// Results reference `source` and context.allocator.
parse_file_source :: proc(
	pkg, file, source: string,
	aliases: Aliases,
	symbols: ^[dynamic]Symbol,
	imports: ^[dynamic]string,
) {
	lines: [dynamic]string
	build: [dynamic]string
	rest := source
	for line in strings.split_lines_iterator(&rest) {
		append(&lines, line)
		stripped := strings.trim_space(line)
		if strings.has_prefix(stripped, "#+build") && (len(stripped) == 7 || !is_ident_byte(stripped[7])) {
			append(&build, stripped)
		}
		if _, path, ok := parse_import(stripped); ok {
			append(imports, path)
		}
	}

	comments: [dynamic]string
	private_next := false
	for i := 0; i < len(lines); {
		raw := lines[i]
		stripped := strings.trim_space(raw)
		i += 1

		if stripped == "" {
			clear(&comments)
			private_next = false
			continue
		}
		if strings.has_prefix(stripped, "//") {
			append(&comments, raw)
			continue
		}
		if strings.has_prefix(stripped, "@(") {
			private_next = strings.contains(stripped, "private")
			continue
		}
		if strings.trim_left_space(raw) != raw {
			clear(&comments)
			continue
		}
		name, rhs, ok := parse_decl(raw)
		if !ok || name[0] == '_' || private_next {
			clear(&comments)
			private_next = false
			continue
		}

		kind := kind_of(rhs)
		has_body := kind == "struct" || kind == "enum" || kind == "bit_set" || kind == "union"
		braced := has_body || kind == "proc"
		line := i
		braces := brace_delta(raw)

		inline_body := ""
		if open := strings.index_byte(raw, '{'); open >= 0 {
			if close := strings.last_index_byte(raw, '}'); close > open {
				inline_body = strings.trim_space(raw[open + 1:close])
			}
		}

		// A signature runs until the line that opens its body.
		sig_b := strings.builder_make()
		strings.write_string(&sig_b, stripped)
		opened := strings.contains(raw, "{")
		for braced && !opened && i < len(lines) {
			strings.write_byte(&sig_b, ' ')
			strings.write_string(&sig_b, strings.trim_space(lines[i]))
			opened = strings.contains(lines[i], "{")
			braces += brace_delta(lines[i])
			i += 1
		}
		sig := strings.to_string(sig_b)
		if brace := strings.index_byte(sig, '{'); braced && brace >= 0 {
			sig = strings.trim_right_space(sig[:brace])
		}

		fields: [dynamic]string
		if has_body && braces > 0 {
			for depth := braces; i < len(lines) && depth > 0; i += 1 {
				depth += brace_delta(lines[i])
				body := strings.trim_space(lines[i])
				if depth > 0 && body != "" && !strings.has_prefix(body, "//") {
					append(&fields, body)
				}
			}
		} else if has_body && inline_body != "" {
			append(&fields, inline_body)
		}

		key := fmt.aprintf("%s.%s", pkg, name)
		root_alias: Maybe(string)
		if alias, found := aliases[key]; found {
			root_alias = alias
		}
		append(
			symbols,
			Symbol {
				name = name,
				kind = kind,
				sig = sig,
				root_alias = root_alias,
				doc = clean_comment(comments[:]),
				fields = fields[:],
				file = file,
				line = line,
				build = build[:],
			},
		)
		clear(&comments)
		private_next = false
	}
}

// Minimal two-space indented JSON writer: empty containers stay "[]" / "{}".
Writer :: struct {
	b:     strings.Builder,
	depth: int,
	empty: bool, // the open container has no items yet
}

newline :: proc(w: ^Writer) {
	strings.write_byte(&w.b, '\n')
	for _ in 0 ..< w.depth {
		strings.write_string(&w.b, "  ")
	}
}

open :: proc(w: ^Writer, bracket: byte) {
	strings.write_byte(&w.b, bracket)
	w.depth += 1
	w.empty = true
}

close :: proc(w: ^Writer, bracket: byte) {
	w.depth -= 1
	if !w.empty {
		newline(w)
	}
	strings.write_byte(&w.b, bracket)
	w.empty = false
}

// Starts the next item of the open container.
item :: proc(w: ^Writer, key := "") {
	if !w.empty {
		strings.write_byte(&w.b, ',')
	}
	w.empty = false
	newline(w)
	if key != "" {
		write_string(w, key)
		strings.write_string(&w.b, ": ")
	}
}

write_string :: proc(w: ^Writer, s: string) {
	strings.write_byte(&w.b, '"')
	for i in 0 ..< len(s) {
		switch c := s[i]; c {
		case '"':
			strings.write_string(&w.b, `\"`)
		case '\\':
			strings.write_string(&w.b, `\\`)
		case '\b':
			strings.write_string(&w.b, `\b`)
		case '\f':
			strings.write_string(&w.b, `\f`)
		case '\n':
			strings.write_string(&w.b, `\n`)
		case '\r':
			strings.write_string(&w.b, `\r`)
		case '\t':
			strings.write_string(&w.b, `\t`)
		case 0 ..< 0x20:
			fmt.sbprintf(&w.b, "\\u%04x", c)
		case:
			strings.write_byte(&w.b, c) // UTF-8 passes through
		}
	}
	strings.write_byte(&w.b, '"')
}

field_string :: proc(w: ^Writer, key, value: string) {
	item(w, key)
	write_string(w, value)
}

field_raw :: proc(w: ^Writer, key: string, value: $T) {
	item(w, key)
	fmt.sbprint(&w.b, value)
}

field_strings :: proc(w: ^Writer, key: string, values: []string) {
	item(w, key)
	open(w, '[')
	for value in values {
		item(w)
		write_string(w, value)
	}
	close(w, ']')
}

write_symbol :: proc(w: ^Writer, s: Symbol) {
	item(w)
	open(w, '{')
	field_string(w, "name", s.name)
	field_string(w, "kind", s.kind)
	field_string(w, "sig", s.sig)
	if alias, ok := s.root_alias.?; ok {
		field_string(w, "root_alias", alias)
	} else {
		field_raw(w, "root_alias", "null")
	}
	field_string(w, "doc", s.doc)
	field_strings(w, "fields", s.fields[:min(len(s.fields), MAX_FIELDS)])
	field_raw(w, "field_count", len(s.fields))
	field_string(w, "file", s.file)
	field_raw(w, "line", s.line)
	field_strings(w, "build", s.build)
	close(w, '}')
}

write_package :: proc(w: ^Writer, p: Package) {
	name := p.info.name
	item(w)
	open(w, '{')
	field_string(w, "name", name)
	field_string(w, "import_path", fmt.aprintf("shared:bifrost-ui/%s", name))
	field_raw(w, "root_reexported", name != "picker" && name != "viewport")
	field_raw(w, "portable", name != "viewport")
	field_string(w, "summary", p.info.summary)
	field_strings(w, "deps", p.deps)

	internal: [dynamic]string
	for dep in p.deps {
		if strings.has_prefix(dep, "../") {
			append(&internal, dep[3:])
		}
	}
	slice.sort(internal[:])
	field_strings(w, "internal_deps", internal[:])

	field_strings(w, "files", p.files)
	item(w, "symbols")
	open(w, '[')
	for symbol in p.symbols {
		write_symbol(w, symbol)
	}
	close(w, ']')
	close(w, '}')
}

render :: proc(odin_version: string, packages: []Package) -> string {
	symbols, root_aliases, portable: int
	for p in packages {
		symbols += len(p.symbols)
		portable += int(p.info.name != "viewport")
		for s in p.symbols {
			root_aliases += int(s.root_alias != nil)
		}
	}

	w: Writer
	strings.write_string(&w.b, "// Generated by tools/gen_api_docs. Do not edit.\nwindow.BIFROST_UI_API = ")
	open(&w, '{')
	field_string(&w, "generated_from", "next")
	field_string(&w, "odin_version", odin_version)
	field_string(&w, "repo_url", REPO_URL)
	item(&w, "totals")
	open(&w, '{')
	field_raw(&w, "packages", len(packages))
	field_raw(&w, "symbols", symbols)
	field_raw(&w, "root_aliases", root_aliases)
	field_raw(&w, "portable_packages", portable)
	field_raw(&w, "native_packages", len(packages) - portable)
	close(&w, '}')
	item(&w, "packages")
	open(&w, '[')
	for p in packages {
		write_package(&w, p)
	}
	close(&w, ']')
	close(&w, '}')
	strings.write_string(&w.b, ";\n")
	return strings.to_string(w.b)
}
