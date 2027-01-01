#!/usr/bin/env python3
"""Read-only static boundary gate (AUI-01, XA-06, UL-08).

Run: python3 -B tools/check-boundaries.py [ROOT]
Exit: 0 pass, 1 violations, 2 usage error. Stdlib only. Writes nothing.

Scope: production *.odin under ROOT, minus *_test.odin, hidden dirs and SKIP_DIRS.
Untracked production files are scanned too, so no git call is needed.

Rules:
  1. A subpackage must not import the root facade (".").
  2. A portable package (every package dir except NATIVE_DIRS, root included) must not
     import a native dir.
  3. A portable package must not import shared:bifrost/desktop, shared:bifrost/present,
     vendor:vulkan or shared:weave.
  4. A JS-capable file (#+build constraints admit js) must not import core:os.
     Native guards such as "#+build !js" are exempt.
  5. Root facade "NAME :: pkg.SYM" lines: NAME unique, pkg imported by the facade,
     SYM declared in pkg's production files, no two names for one symbol.

Limits: line regexes, no Odin parser. Declarations count at any indent, so a local name
can hide a stale alias (false negative). Compound alias forms are skipped. Indented
imports skip rule 4 because their guard is not evaluated. Block comments are not stripped.
#+build (as in base/runtime and vendor examples): comma = OR, space = AND, lines = AND,
"!" = NOT. Target tags for JS: js and wasm32.
"""

import os
import posixpath
import re
import sys
from pathlib import Path

NATIVE_DIRS = frozenset({"viewport"})
SKIP_DIRS = frozenset({"vendor", "examples", "tests", "testutil", "docs", "tools", "build", "graphs", "graphify-out"})
FORBIDDEN_PORTABLE = (("shared", "bifrost/desktop"), ("shared", "bifrost/present"), ("vendor", "vulkan"), ("shared", "weave"))
JS_TAGS = frozenset({"js", "wasm32"})

IMPORT_RE = re.compile(r'^(\s*)import\s+(?:([A-Za-z_]\w*|\.)\s+)?"([^"]*)"')
TOP_DECL_RE = re.compile(r'^([A-Za-z_]\w*)\s*::')
ALIAS_RE = re.compile(r'^([A-Za-z_]\w*)\s*::\s*([A-Za-z_]\w*)\.([A-Za-z_]\w*)\s*(?://.*)?$')
DECL_RE = re.compile(r'^\s*(?:@\([^)]*\)\s*)*([A-Za-z_]\w*)\s*:')
PACKAGE_RE = re.compile(r'^package\s+(\w+)')


def production_files(root):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if not d.startswith(".") and d not in SKIP_DIRS)
        for name in sorted(filenames):
            if name.endswith(".odin") and not name.endswith("_test.odin"):
                yield Path(dirpath, name)


def resolve(file_dir, path):
    """Return (collection, rest, local_dir). Local dir is None for collections and for paths leaving ROOT."""
    if ":" in path:
        collection, rest = path.split(":", 1)
        return collection, rest, None
    local = posixpath.normpath(posixpath.join(file_dir, path))
    if local == ".." or local.startswith("../"):
        return None, None, None
    return None, None, local


def build_constraints(lines):
    out = []
    for line in lines:
        s = line.strip()
        if s.startswith("#+build"):
            out.append(s[len("#+build"):].strip())
        elif s and not s.startswith(("//", "#+")):
            break
    return out


def _alt_holds(alt):
    neg = alt.startswith("!")
    return (alt.lstrip("!") in JS_TAGS) != neg


def admits_js(constraints):
    for line in constraints:
        for term in re.sub(r",\s*", ",", line).split():  # space = AND
            if not any(_alt_holds(a) for a in term.split(",")):  # comma = OR
                return False
    return True


def main(argv):
    if len(argv) > 2:
        print("usage: check-boundaries.py [ROOT]", file=sys.stderr)
        return 2
    root = Path(argv[1]).resolve() if len(argv) == 2 else Path(__file__).resolve().parent.parent
    if not (root / "aliases.odin").is_file():
        print(f"check-boundaries: no root facade aliases.odin under {root}", file=sys.stderr)
        return 2

    findings = []
    dirs, pkg_name, decls, parsed = set(), {}, {}, []
    for path in production_files(root):
        d = path.parent.relative_to(root).as_posix()
        rel = path.relative_to(root).as_posix()
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        dirs.add(d)
        names = decls.setdefault(d, set())
        for line in lines:
            if m := PACKAGE_RE.match(line):
                pkg_name.setdefault(d, m.group(1))
            if m := DECL_RE.match(line):
                names.add(m.group(1))
        parsed.append((rel, d, lines, admits_js(build_constraints(lines))))

    imports = js_files = 0
    for rel, d, lines, js in parsed:
        js_files += js
        portable = d not in NATIVE_DIRS
        for lineno, line in enumerate(lines, 1):
            m = IMPORT_RE.match(line)
            if not m:
                continue
            imports += 1
            indent, path = m.group(1), m.group(3)
            collection, rest, local = resolve(d, path)
            if local is not None:
                if d != "." and local == ".":
                    findings.append((rel, lineno, "subpackage imports root facade"))
                if portable and local.split("/")[0] in NATIVE_DIRS:
                    findings.append((rel, lineno, f"portable package imports native dir '{local}'"))
            if collection is not None and portable:
                for c, prefix in FORBIDDEN_PORTABLE:
                    if collection == c and (not prefix or rest == prefix or rest.startswith(prefix + "/")):
                        findings.append((rel, lineno, f"portable package imports {collection}:{rest}"))
            if js and not indent and collection == "core" and (rest == "os" or rest.startswith("os/")):
                findings.append((rel, lineno, "JS-capable file imports core:os"))

    facade_pkgs = {}
    for rel, d, lines, _ in parsed:
        if d != ".":
            continue
        for line in lines:
            m = IMPORT_RE.match(line)
            if not m:
                continue
            local = resolve(".", m.group(3))[2]
            name = m.group(2) or pkg_name.get(local)
            if local is not None and name and name not in (".", "_"):
                facade_pkgs[name] = local

    seen, targets, simple, other = {}, {}, 0, 0
    for rel, d, lines, _ in parsed:
        if d != ".":
            continue
        for lineno, line in enumerate(lines, 1):
            m = TOP_DECL_RE.match(line)
            if not m:
                continue
            name = m.group(1)
            if name in seen:
                findings.append((rel, lineno, f"duplicate facade declaration '{name}' (line {seen[name]})"))
            else:
                seen[name] = lineno
            a = ALIAS_RE.match(line)
            if not a:
                other += 1
                continue
            simple += 1
            _, pkg, sym = a.groups()
            target = facade_pkgs.get(pkg)
            if target is None:
                findings.append((rel, lineno, f"alias '{name}' targets '{pkg}', which the facade does not import"))
            elif sym not in decls.get(target, ()):
                findings.append((rel, lineno, f"stale alias '{name}': '{pkg}.{sym}' is not declared in '{target}'"))
            elif (target, sym) in targets:
                findings.append((rel, lineno, f"duplicate alias '{name}' of '{target}.{sym}' (also '{targets[(target, sym)]}')"))
            else:
                targets[(target, sym)] = name

    for n in sorted(NATIVE_DIRS - dirs):
        findings.append(("tools/check-boundaries.py", 0, f"native dir '{n}' has no production files; update NATIVE_DIRS"))

    portable_names = ", ".join("(root)" if d == "." else d for d in sorted(dirs - NATIVE_DIRS))
    print(f"portable: {portable_names}; native: {', '.join(sorted(NATIVE_DIRS & dirs)) or 'none'}")
    summary = (f"{len(parsed)} production files, {imports} imports, {js_files} JS-capable, "
               f"{simple} simple facade aliases checked, {other} other root declarations")
    for rel, lineno, msg in findings:
        print(f"{rel}:{lineno}: {msg}")
    if findings:
        print(f"check-boundaries: FAIL, {len(findings)} violation(s); {summary}")
        return 1
    print(f"check-boundaries: OK; {summary}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
