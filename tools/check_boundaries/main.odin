package check_boundaries

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:path/slashpath"
import "core:slice"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

NATIVE_DIR :: "viewport"
SKIP_DIRS :: []string{"vendor", "examples", "tests", "testutil", "docs", "tools", "build", "graphs", "graphify-out"}

Collection_Path :: struct {
	collection, path: string,
}

FORBIDDEN_PORTABLE :: [?]Collection_Path{
	{"shared", "bifrost/desktop"},
	{"shared", "bifrost/present"},
	{"vendor", "vulkan"},
	{"shared", "weave"},
}

Source :: struct {
	rel, dir: string,
	lines:    []string,
}

Package_Symbol :: struct {
	dir, name: string,
}

Import :: struct {
	name, path: string,
	indented:   bool,
}

main :: proc() {
	os.exit(run(os.args[1:]))
}

run :: proc(args: []string) -> int {
	if len(args) > 1 {
		fmt.fprint(os.stderr, "usage: odin run tools/check_boundaries -- [ROOT]\n")
		return 2
	}

	// Resolve the compiled source directory even when the executable runs elsewhere.
	if len(args) == 0 {
		path := filepath.clean(#directory + "../..") or_else ""
		defer delete(path)
		return run_at(path)
	}
	return run_at(args[0])
}

run_at :: proc(path: string) -> int {
	root := absolute_root(path)
	defer delete(root)
	output, status, stderr := check_root(root)
	defer delete(output)
	if stderr {
		fmt.fprint(os.stderr, output)
	} else {
		fmt.print(output)
	}
	return status
}

absolute_root :: proc(path: string) -> string {
	if resolved, err := os.get_absolute_path(path, context.allocator); err == nil {
		return resolved
	}
	// realpath can fail for a missing root. Resolve its existing parent for diagnostics.
	parent := filepath.dir(path)
	if parent != path && len(parent) < len(path) {
		resolved_parent := absolute_root(parent)
		defer delete(resolved_parent)
		joined := filepath.join({resolved_parent, filepath.base(path)}) or_else ""
		return joined
	}
	return filepath.clean(path) or_else strings.clone(path)
}

// The caller owns output. Scratch data lives for one scan.
check_root :: proc(root: string, allocator := context.allocator) -> (output: string, status: int, stderr: bool) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	facade := filepath.join({root, "aliases.odin"}) or_else ""
	if !os.is_file(facade) {
		return fmt.aprintf("check-boundaries: no root facade aliases.odin under %s\n", root, allocator = allocator), 2, true
	}

	sources: [dynamic]Source
	if path, err := read_sources(root, ".", &sources); err != nil {
		return fmt.aprintf("check-boundaries: cannot read %s: %v\n", path, err, allocator = allocator), 1, true
	}

	dirs := make(map[string]string)
	decls := make(map[Package_Symbol]bool)
	for source in sources {
		if _, exists := dirs[source.dir]; !exists {
			dirs[source.dir] = ""
		}
		for line in source.lines {
			if dirs[source.dir] == "" {
				if rest, ok := after_keyword(line, "package"); ok {
					dirs[source.dir] = leading(rest, is_word)
				}
			}
			if name := declared_name(line); name != "" {
				decls[{source.dir, name}] = true
			}
		}
	}

	findings := strings.builder_make()
	violations, imports, js_files := 0, 0, 0
	facade_pkgs := make(map[string]string)
	for source in sources {
		js := admits_js(source.lines)
		js_files += int(js)
		portable := source.dir != NATIVE_DIR
		for line, index in source.lines {
			entry, ok := parse_import(line)
			if !ok {
				continue
			}
			imports += 1
			collection, path, local := resolve(source.dir, entry.path)
			if source.dir == "." && local != "" {
				name := entry.name if entry.name != "" else dirs[local]
				if name != "" && name != "." && name != "_" {
					facade_pkgs[name] = local
				}
			}

			if source.dir != "." && local == "." {
				find(&findings, &violations, source.rel, index + 1, "subpackage imports root facade")
			}
			first, _, _ := strings.partition(local, "/")
			if portable && first == NATIVE_DIR {
				find(&findings, &violations, source.rel, index + 1, "portable package imports native dir '%s'", local)
			}
			if portable {
				for forbidden in FORBIDDEN_PORTABLE {
					if collection == forbidden.collection && path_matches(path, forbidden.path) {
						find(&findings, &violations, source.rel, index + 1, "portable package imports %s:%s", collection, path)
					}
				}
			}
			if js && !entry.indented && collection == "core" && path_matches(path, "os") {
				find(&findings, &violations, source.rel, index + 1, "JS-capable file imports core:os")
			}
		}
	}

	seen := make(map[string]int)
	targets := make(map[Package_Symbol]string)
	simple, other := 0, 0
	for source in sources {
		if source.dir != "." {
			continue
		}
		for line, index in source.lines {
			name := identifier(line)
			rest := skip_space(line[len(name):])
			if name == "" || !strings.has_prefix(rest, "::") {
				continue
			}
			line_no := index + 1
			if previous, exists := seen[name]; exists {
				find(&findings, &violations, source.rel, line_no, "duplicate facade declaration '%s' (line %d)", name, previous)
			} else {
				seen[name] = line_no
			}

			pkg, symbol, simple_alias := parse_alias(skip_space(rest[2:]))
			if !simple_alias {
				other += 1
				continue
			}
			simple += 1
			target, imported := facade_pkgs[pkg]
			key := Package_Symbol{target, symbol}
			if !imported {
				find(&findings, &violations, source.rel, line_no, "alias '%s' targets '%s', which the facade does not import", name, pkg)
			} else if !decls[key] {
				find(&findings, &violations, source.rel, line_no, "stale alias '%s': '%s.%s' is not declared in '%s'", name, pkg, symbol, target)
			} else if previous, exists := targets[key]; exists {
				find(&findings, &violations, source.rel, line_no, "duplicate alias '%s' of '%s.%s' (also '%s')", name, target, symbol, previous)
			} else {
				targets[key] = name
			}
		}
	}

	native := NATIVE_DIR
	if _, exists := dirs[NATIVE_DIR]; !exists {
		native = "none"
		find(&findings, &violations, "tools/check_boundaries/main.odin", 0, "native dir '%s' has no production files; update NATIVE_DIR", NATIVE_DIR)
	}

	portable_dirs := make([dynamic]string, 0, len(dirs))
	for dir in dirs {
		if dir != NATIVE_DIR {
			append(&portable_dirs, dir)
		}
	}
	slice.sort(portable_dirs[:])
	for &dir in portable_dirs {
		if dir == "." {
			dir = "(root)"
		}
	}

	result := strings.builder_make()
	fmt.sbprintf(&result, "portable: %s; native: %s\n", strings.join(portable_dirs[:], ", "), native)
	strings.write_string(&result, strings.to_string(findings))
	if violations == 0 {
		strings.write_string(&result, "check-boundaries: OK; ")
	} else {
		fmt.sbprintf(&result, "check-boundaries: FAIL, %d violation(s); ", violations)
		status = 1
	}
	fmt.sbprintf(
		&result,
		"%d production files, %d imports, %d JS-capable, %d simple facade aliases checked, %d other root declarations\n",
		len(sources), imports, js_files, simple, other,
	)
	output = strings.clone(strings.to_string(result), allocator)
	return
}

find :: proc(
	findings: ^strings.Builder, violations: ^int, rel: string, line: int, format: string, args: ..any,
) {
	violations^ += 1
	fmt.sbprintf(findings, "%s:%d: ", rel, line)
	fmt.sbprintf(findings, format, ..args, newline = true)
}

read_sources :: proc(root, dir: string, sources: ^[dynamic]Source) -> (path: string, err: os.Error) {
	path = filepath.join({root, dir}) or_else ""
	entries, read_err := os.read_directory_by_path(path, -1, context.allocator)
	if read_err != nil {
		// os.walk skips directories it cannot list.
		return "", nil
	}
	defer os.file_info_slice_delete(entries, context.allocator)
	slice.sort_by(entries, proc(a, b: os.File_Info) -> bool { return a.name < b.name })

	// Match os.walk's order: files in this directory, then child directories.
	for entry in entries {
		if entry.type == .Directory ||
		   !strings.has_suffix(entry.name, ".odin") ||
		   strings.has_suffix(entry.name, "_test.odin") {
			continue
		}
		if entry.type == .Symlink && os.is_directory(entry.fullpath) {
			continue
		}
		data, file_err := os.read_entire_file(entry.fullpath, context.allocator)
		if file_err != nil {
			return strings.clone(entry.fullpath), file_err
		}
		rel := slashpath.join({dir, entry.name})
		lines: [dynamic]string
		rest := replace_invalid_utf8(string(data))
		for line in next_line(&rest) {
			append(&lines, line)
		}
		append(sources, Source{rel, dir, lines[:]})
	}
	for entry in entries {
		if entry.type != .Directory || strings.has_prefix(entry.name, ".") ||
		   slice.contains(SKIP_DIRS, entry.name) {
			continue
		}
		child := slashpath.join({dir, entry.name})
		if failed, child_err := read_sources(root, child, sources); child_err != nil {
			return failed, child_err
		}
	}
	return "", nil
}

// Python replaces each malformed UTF-8 sequence independently, including a
// truncated sequence whose continuation bytes were valid up to that point.
replace_invalid_utf8 :: proc(text: string) -> string {
	if utf8.valid_string(text) {
		return text
	}
	result := strings.builder_make()
	for rest := text; rest != ""; {
		r, width := utf8.decode_rune_in_string(rest)
		if r != utf8.RUNE_ERROR || width != 1 {
			strings.write_string(&result, rest[:width])
		} else {
			strings.write_rune(&result, utf8.RUNE_ERROR)
			lead := rest[0]
			// A bad second byte can include an overlong value, surrogate, or
			// value above U+10FFFF. Preserve it for its own replacement.
			if 0xe0 <= lead && lead <= 0xf4 && len(rest) >= 2 {
				second := rest[1]
				low := u8(0xa0 if lead == 0xe0 else 0x90 if lead == 0xf0 else 0x80)
				high := u8(0x9f if lead == 0xed else 0x8f if lead == 0xf4 else 0xbf)
				if low <= second && second <= high {
					width = 2
					if lead >= 0xf0 && len(rest) >= 3 && 0x80 <= rest[2] && rest[2] <= 0xbf {
						width = 3
					}
				}
			}
		}
		rest = rest[width:]
	}
	return strings.to_string(result)
}

// Match splitlines, including the Unicode separators accepted by the Python gate.
next_line :: proc(text: ^string) -> (line: string, ok: bool) {
	if len(text^) == 0 {
		return "", false
	}
	for r, i in text^ {
		switch r {
		case '\n', '\r', '\v', '\f', 0x1c, 0x1d, 0x1e, 0x85, 0x2028, 0x2029:
			end := i + utf8.rune_size(r)
			if r == '\r' && end < len(text^) && text^[end] == '\n' {
				end += 1
			}
			line, text^ = text^[:i], text^[end:]
			return line, true
		}
	}
	line, text^ = text^, ""
	return line, true
}

resolve :: proc(dir, path: string, allocator := context.allocator) -> (collection, rest, local: string) {
	head, colon, tail := strings.partition(path, ":")
	if colon != "" {
		return head, tail, ""
	}
	// POSIX absolute imports replace the directory. Exactly two leading slashes survive normpath.
	if slashpath.is_abs(path) {
		local = slashpath.clean(path, allocator)
		if strings.has_prefix(path, "//") && !strings.has_prefix(path, "///") {
			local = strings.concatenate({"/", local}, allocator)
		}
	} else {
		local = slashpath.join({dir, path}, allocator)
	}
	if path_matches(local, "..") {
		return "", "", ""
	}
	return
}

path_matches :: proc(path, prefix: string) -> bool {
	return path == prefix || (len(path) > len(prefix) && path[len(prefix)] == '/' && strings.has_prefix(path, prefix))
}

admits_js :: proc(lines: []string) -> bool {
	for line in lines {
		text := skip_space(line)
		if !strings.has_prefix(text, "#+build") {
			if text == "" || strings.has_prefix(text, "//") || strings.has_prefix(text, "#+") {
				continue
			}
			break
		}

		rest := skip_space(text[len("#+build"):])
		for rest != "" {
			term_holds := false
			for {
				alt := leading(rest, proc(r: rune) -> bool { return r != ',' && !is_space(r) })
				tag := strings.trim_left(alt, "!")
				is_js := tag == "js" || tag == "wasm32"
				term_holds = term_holds || (is_js != strings.has_prefix(alt, "!"))
				rest = rest[len(alt):]
				if !strings.has_prefix(rest, ",") {
					break
				}
				rest = skip_space(rest[1:])
			}
			if !term_holds {
				return false
			}
			rest = skip_space(rest)
		}
	}
	return true
}

parse_import :: proc(line: string) -> (entry: Import, ok: bool) {
	text := skip_space(line)
	rest, matched := after_keyword(text, "import")
	if !matched {
		return {}, false
	}
	entry.indented = len(text) != len(line)

	if strings.has_prefix(rest, ".") {
		entry.name = "."
	} else {
		entry.name = identifier(rest)
	}
	if entry.name != "" {
		after_name := rest[len(entry.name):]
		rest = skip_space(after_name)
		if len(rest) == len(after_name) {
			return {}, false
		}
	}
	if !strings.has_prefix(rest, "\"") {
		return {}, false
	}
	path, quote, _ := strings.partition(rest[1:], "\"")
	entry.path = path
	return entry, quote != ""
}

parse_alias :: proc(text: string) -> (pkg, symbol: string, ok: bool) {
	pkg = identifier(text)
	if pkg == "" || len(pkg) == len(text) || text[len(pkg)] != '.' {
		return
	}
	rest := text[len(pkg) + 1:]
	symbol = identifier(rest)
	trailing := skip_space(rest[len(symbol):])
	ok = symbol != "" && (trailing == "" || strings.has_prefix(trailing, "//"))
	return
}

declared_name :: proc(line: string) -> string {
	rest := skip_space(line)
	for strings.has_prefix(rest, "@(") {
		_, close, after := strings.partition(rest[2:], ")")
		if close == "" {
			return ""
		}
		rest = skip_space(after)
	}
	name := identifier(rest)
	if strings.has_prefix(skip_space(rest[len(name):]), ":") {
		return name
	}
	return ""
}

after_keyword :: proc(text, keyword: string) -> (rest: string, ok: bool) {
	if !strings.has_prefix(text, keyword) {
		return "", false
	}
	suffix := text[len(keyword):]
	rest = skip_space(suffix)
	return rest, len(rest) < len(suffix)
}

identifier :: proc(text: string) -> string {
	if text == "" {
		return ""
	}
	c := text[0]
	if c == '_' || 'A' <= c && c <= 'Z' || 'a' <= c && c <= 'z' {
		return leading(text, is_word)
	}
	return ""
}

is_word :: proc(r: rune) -> bool {
	return r == '_' || unicode.is_letter(r) || unicode.is_number(r)
}

is_space :: proc(r: rune) -> bool {
	return unicode.is_space(r) || 0x1c <= r && r <= 0x1f
}

skip_space :: proc(text: string) -> string {
	return text[len(leading(text, is_space)):]
}

leading :: proc(text: string, accepts: proc(rune) -> bool) -> string {
	for r, i in text {
		if !accepts(r) {
			return text[:i]
		}
	}
	return text
}
