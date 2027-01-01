#!/usr/bin/env python3
"""Generate the public Bifröst UI API data used by docs/api.html."""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "docs/site/api-data.js"
PACKAGES = ["core", "controls", "forms", "layout", "navigation", "overlays", "commands", "data", "text", "workspace", "charts", "animation", "picker", "viewport"]
SUMMARIES = {
    "core": "Theme values, layout helpers, scrolling, folding, and shared row primitives.",
    "controls": "Buttons, fields, selection controls, sliders, color tools, and file icons.",
    "forms": "Calendar, time, validation, autocomplete, tags, and multi-select fields.",
    "layout": "Responsive studio layouts and split-pane composition.",
    "navigation": "Tabs, breadcrumbs, navigation rails, and page switching.",
    "overlays": "Menus, popups, sheets, dialogs, notifications, and status surfaces.",
    "commands": "Command registration, bindings, search, and command palette support.",
    "data": "Tables, grids, trees, lists, and data-oriented navigation.",
    "text": "Rich text, code, logs, diffs, and text editing components.",
    "workspace": "Docking, workbench panels, asset browsing, and workspace state.",
    "charts": "Plots, chart primitives, node views, and data visualization helpers.",
    "animation": "Curves, timelines, transports, and animation controls.",
    "picker": "Optional browser and file picker integrations.",
    "viewport": "Optional camera, renderer, stage, and picking APIs for native builds.",
}
DECL = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)\s*::\s*(.*)$")
IMPORT = re.compile(r'^import(?:\s+([A-Za-z_][A-Za-z0-9_]*))?\s+"([^"]+)"')


def clean_comment(lines):
    return "\n".join(re.sub(r"^\s*// ?", "", line).rstrip() for line in lines).strip()


def kind_of(rhs):
    value = rhs.lstrip()
    if value.startswith("distinct "):
        return "type"
    for kind in ("proc", "struct", "enum", "bit_set", "union", "type", "const"):
        if value.startswith(kind) and (len(value) == len(kind) or not (value[len(kind)].isalnum() or value[len(kind)] == "_")):
            return kind
    return "const"


def root_aliases():
    imports, aliases = {}, {}
    for line in (ROOT / "aliases.odin").read_text().splitlines():
        match = IMPORT.match(line.strip())
        if match:
            alias, path = match.groups()
            imports[alias or path.rsplit("/", 1)[-1]] = path
    for line in (ROOT / "aliases.odin").read_text().splitlines():
        match = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*::\s*([A-Za-z_][A-Za-z0-9_]*)\.([A-Za-z_][A-Za-z0-9_]*)\s*$", line)
        if match:
            name, pkg_alias, symbol = match.groups()
            pkg = imports.get(pkg_alias, pkg_alias)
            if pkg in PACKAGES:
                aliases[(pkg, symbol)] = name
    return aliases


def parse_file(pkg, path, aliases):
    lines = path.read_text().splitlines()
    rel = path.relative_to(ROOT).as_posix()
    build = [line.strip() for line in lines if re.match(r"^\s*#\+build\b", line)]
    imports = []
    for line in lines:
        match = IMPORT.match(line.strip())
        if match:
            imports.append(match.group(2))
    symbols = []
    comments = []
    private_next = False
    i = 0
    while i < len(lines):
        raw = lines[i]
        stripped = raw.strip()
        if not stripped:
            comments = []
            private_next = False
            i += 1
            continue
        if stripped.startswith("//"):
            comments.append(raw)
            i += 1
            continue
        if stripped.startswith("@("):
            private_next = "private" in stripped
            i += 1
            continue
        if raw[:1].isspace():
            comments = []
            i += 1
            continue
        match = DECL.match(raw)
        if not match or match.group(1).startswith("_") or private_next:
            comments = []
            private_next = False
            i += 1
            continue
        name, rhs = match.groups()
        kind = kind_of(rhs)
        start = i
        sig_lines = [raw.rstrip()]
        braces = raw.count("{") - raw.count("}")
        opening = raw.find("{")
        inline_body = ""
        if opening >= 0 and "}" in raw[opening + 1:]:
            inline_body = raw[opening + 1:raw.rfind("}")].strip()
        i += 1
        while i < len(lines) and "{" not in "\n".join(sig_lines) and kind in ("proc", "struct", "enum", "bit_set", "union"):
            sig_lines.append(lines[i].rstrip())
            braces += lines[i].count("{") - lines[i].count("}")
            i += 1
        sig = " ".join(part.strip() for part in sig_lines)
        if kind in ("proc", "struct", "enum", "bit_set", "union") and "{" in sig:
            sig = sig.split("{", 1)[0].rstrip()
        fields = []
        if kind in ("struct", "enum", "bit_set", "union") and braces > 0:
            depth = braces
            while i < len(lines) and depth > 0:
                body = lines[i]
                depth += body.count("{") - body.count("}")
                if depth > 0 and body.strip() and not body.lstrip().startswith("//"):
                    fields.append(body.strip())
                i += 1
        elif kind in ("struct", "enum", "bit_set", "union") and inline_body:
            fields.append(inline_body)
        symbols.append({"name": name, "kind": kind, "sig": sig, "root_alias": aliases.get((pkg, name)), "doc": clean_comment(comments), "fields": fields[:32], "field_count": len(fields), "file": rel, "line": start + 1, "build": build})
        comments = []
        private_next = False
    return symbols, imports


def generate():
    aliases = root_aliases()
    packages = []
    for pkg in PACKAGES:
        files = sorted(p for p in (ROOT / pkg).glob("*.odin") if not p.name.endswith("_test.odin"))
        symbols, imports = [], []
        for path in files:
            file_symbols, file_imports = parse_file(pkg, path, aliases)
            symbols.extend(file_symbols)
            imports.extend(file_imports)
        symbols.sort(key=lambda s: (s["file"], s["line"], s["name"]))
        deps = sorted(set(imports))
        internal = sorted({dep[3:] for dep in deps if dep.startswith("../")})
        packages.append({"name": pkg, "import_path": f"shared:bifrost-ui/{pkg}", "root_reexported": pkg not in ("picker", "viewport"), "portable": pkg != "viewport", "summary": SUMMARIES[pkg], "deps": deps, "internal_deps": internal, "files": [p.relative_to(ROOT).as_posix() for p in files], "symbols": symbols})
    symbols = sum(len(p["symbols"]) for p in packages)
    aliases_total = sum(1 for p in packages for s in p["symbols"] if s["root_alias"] is not None)
    data = {"generated_from": "next", "odin_version": (ROOT / "odin-version.txt").read_text().strip(), "repo_url": "https://github.com/hectormiguel1/bifrost-ui/blob/next", "totals": {"packages": len(packages), "symbols": symbols, "root_aliases": aliases_total, "portable_packages": sum(p["portable"] for p in packages), "native_packages": sum(not p["portable"] for p in packages)}, "packages": packages}
    return "// Generated by tools/gen-api-docs.py. Do not edit.\nwindow.BIFROST_UI_API = " + json.dumps(data, ensure_ascii=False, indent=2) + ";\n"


def main():
    parser = argparse.ArgumentParser(add_help=True)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("--write", action="store_true")
    modes.add_argument("--check", action="store_true")
    try:
        args = parser.parse_args()
    except SystemExit as exc:
        return 2 if exc.code else 0
    output = generate()
    if args.write:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_text(output)
        print(f"wrote {OUTPUT.relative_to(ROOT)}")
        return 0
    if not OUTPUT.exists() or OUTPUT.read_text() != output:
        print("docs/site/api-data.js is out of date; run: python3 -B tools/gen-api-docs.py --write", file=sys.stderr)
        return 1
    print("docs/site/api-data.js matches generated output")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
