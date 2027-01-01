package gallery

import bf "shared:bifrost"
import ui "../.."
import controls "../../controls"
import "core:strings"

TREE_VIEW_ID       :: u64(10001)
TREE_TABLE_ID      :: u64(10002)
TREE_EXPAND_ALL_ID :: u64(10010)
TREE_COLLAPSE_ID   :: u64(10011)
TREE_RESET_ID      :: u64(10012)

TREE_NODE_COUNT :: 19

@(private)
Tree_Meta :: struct {
	kind:     string,
	size:     string,
	modified: string,
	is_dir:   bool,
}

@(private)
TREE_DEFAULT_NODES := [TREE_NODE_COUNT]ui.Tree_Node{
	{label = "bifrost-studio", depth = 0},
	{label = "src", depth = 1},
	{label = "app", depth = 2},
	{label = "main.odin", depth = 3, badge = "entry", tone = .Accent},
	{label = "state.odin", depth = 3, badge = "mod", tone = .Warning},
	{label = "render", depth = 2},
	{label = "atlas.odin", depth = 3},
	{label = "pipeline.odin", depth = 3},
	{label = "assets", depth = 1},
	{label = "logo.svg", depth = 2},
	{label = "preview.png", depth = 2},
	{label = "theme.ogg", depth = 2},
	{label = "config", depth = 1},
	{label = "app.toml", depth = 2},
	{label = "tokens.json", depth = 2, badge = "sync", tone = .Success},
	{label = "releases", depth = 1},
	{label = "v0.4.tar.gz", depth = 2},
	{label = "README.md", depth = 1},
	{label = "LICENSE", depth = 1},
}

@(private)
TREE_META := [TREE_NODE_COUNT]Tree_Meta{
	{kind = "Folder",  size = "10.3 MB", modified = "2026-12-28", is_dir = true},
	{kind = "Folder",  size = "68.2 KB", modified = "2026-12-28", is_dir = true},
	{kind = "Folder",  size = "24.0 KB", modified = "2026-12-28", is_dir = true},
	{kind = "Source",  size = "14.8 KB", modified = "2026-12-28"},
	{kind = "Source",  size = "9.2 KB",  modified = "2026-12-28"},
	{kind = "Folder",  size = "44.2 KB", modified = "2026-12-27", is_dir = true},
	{kind = "Source",  size = "18.3 KB", modified = "2026-12-27"},
	{kind = "Source",  size = "25.9 KB", modified = "2026-12-26"},
	{kind = "Folder",  size = "1.9 MB",  modified = "2026-12-24", is_dir = true},
	{kind = "Image",   size = "4.6 KB",  modified = "2026-12-22"},
	{kind = "Image",   size = "412 KB",  modified = "2026-12-24"},
	{kind = "Audio",   size = "1.48 MB", modified = "2026-12-19"},
	{kind = "Folder",  size = "5.4 KB",  modified = "2026-12-27", is_dir = true},
	{kind = "Data",    size = "1.5 KB",  modified = "2026-12-27"},
	{kind = "Data",    size = "3.9 KB",  modified = "2026-12-28"},
	{kind = "Folder",  size = "8.4 MB",  modified = "2026-12-15", is_dir = true},
	{kind = "Archive", size = "8.4 MB",  modified = "2026-12-15"},
	{kind = "Text",    size = "5.8 KB",  modified = "2026-12-28"},
	{kind = "File",    size = "1.1 KB",  modified = "2026-11-30"},
}

@(private)
TREE_DEFAULT_OPEN := [TREE_NODE_COUNT]bool{
	0 = true,  // bifrost-studio
	1 = true,  // src
	2 = true,  // app
	5 = false, // render (closed)
	8 = true,  // assets
	12 = true, // config
	15 = false, // releases (closed)
}

@(private)
TREE_COLUMNS := [4]ui.Column{
	{title = "Name", width = 0},
	{title = "Kind", width = 76},
	{title = "Size", width = 78, align = .End, mono = true},
	{title = "Modified", width = 96, align = .End, mono = true},
}

@(private)
Icon_Sample :: struct {
	name:     string,
	label:    string,
	folder:   bool,
	expanded: bool,
}

@(private)
TREE_ICON_SAMPLES := [7]Icon_Sample{
	{name = "folder", label = "Folder", folder = true, expanded = false},
	{name = "main.odin", label = "Source"},
	{name = "tokens.json", label = "Data"},
	{name = "logo.svg", label = "Image"},
	{name = "theme.ogg", label = "Audio"},
	{name = "v0.4.tar.gz", label = "Archive"},
	{name = "README.md", label = "Text"},
}

Trees :: struct {
	nodes:     [TREE_NODE_COUNT]ui.Tree_Node,
	expanded:  [TREE_NODE_COUNT]bool,
	cursor:    int,
	activated: int,
}

trees_init :: proc(d: ^Trees) {
	d^ = {
		nodes     = TREE_DEFAULT_NODES,
		expanded  = TREE_DEFAULT_OPEN,
		cursor    = 3, // src/app/main.odin
		activated = -1,
	}
}

trees_destroy :: proc(d: ^Trees) {
	d^ = {}
}

trees_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Trees) {
	c := th.colors

	hero := bf.div(parent, {direction = .Row, align = .Stretch, shrink = 0, gap = 16, clip = true})

	table_body_h := f32(448)
	tree_body_h := table_body_h + ui.row_height(th) + 1

	left := section(hero, th, "Workspace tree", {grow = 1, shrink = 1, min_width = 300, clip = true})
	tree_frame := bf.div(left, {
		align        = .Stretch,
		bg           = c.surface,
		border       = c.divider,
		border_width = 1,
		radius       = th.radii.medium,
		clip         = true,
	})
	ui.tree_view(tree_frame, th, TREE_VIEW_ID, d.nodes[:], {
		expanded = d.expanded[:],
		cursor   = &d.cursor,
		activate = tree_on_activate,
		user     = d,
		height   = tree_body_h,
	})

	right := section(hero, th, "Metadata tree table", {grow = 1.45, shrink = 1, min_width = 460, clip = true})
	ui.tree_table(right, th, TREE_TABLE_ID, d.nodes[:], d.expanded[:],
		cursor  = &d.cursor,
		height  = table_body_h,
		columns = TREE_COLUMNS[:],
		cell    = tree_table_cell,
		user    = d,
	)

	detail := section(parent, th, "Selected entry", {shrink = 0})
	top := bf.div(detail, {direction = .Row, align = .Center, gap = th.space.lg})

	idx := clamp(d.cursor, 0, TREE_NODE_COUNT - 1)
	if d.cursor < 0 || d.cursor >= TREE_NODE_COUNT {
		bf.label(top, "Select an entry in either view to inspect its metadata.", {grow = 1, fg = c.muted})
	} else {
		node := d.nodes[idx]
		meta := TREE_META[idx]
		path := tree_node_path(d, idx, bf.frame_allocator(parent.ui))

		controls.file_icon(top, th, node.label, meta.is_dir, meta.is_dir && d.expanded[idx])

		info := bf.div(top, {grow = 1, shrink = 1, gap = th.space.xs, clip = true})
		title_row := bf.div(info, {direction = .Row, align = .Center, gap = th.space.sm})
		bf.label(title_row, node.label, {bold = true, font_size = th.font.body})
		if node.badge != "" do ui.pill(title_row, th, node.badge, node.tone)
		bf.label(title_row, meta.kind, {fg = c.muted, font_size = th.font.caption})
		bf.label(title_row, meta.size, {fg = c.muted, font_size = th.font.caption, mono = true})
		bf.label(title_row, meta.modified, {fg = c.muted, font_size = th.font.caption, mono = true})
		bf.label(info, path, {fg = c.muted, font_size = th.font.caption, mono = true, clip = true})
	}

	actions := bf.div(top, {direction = .Row, align = .Center, gap = th.space.sm, shrink = 0})
	ui.button(actions, th, TREE_EXPAND_ALL_ID, "Expand all", .Outlined, {
		height = 28, padding = bf.xy(th.space.md, 0), font_size = th.font.caption,
		on_click = tree_expand_all, user = d,
	})
	ui.button(actions, th, TREE_COLLAPSE_ID, "Collapse", .Outlined, {
		height = 28, padding = bf.xy(th.space.md, 0), font_size = th.font.caption,
		on_click = tree_collapse_folders, user = d,
	})
	ui.button(actions, th, TREE_RESET_ID, "Reset", .Flat, {
		height = 28, padding = bf.xy(th.space.md, 0), font_size = th.font.caption,
		on_click = tree_reset, user = d,
	})

	legend := bf.div(detail, {direction = .Row, align = .Center, gap = th.space.lg, clip = true})
	for sample in TREE_ICON_SAMPLES {
		chip := bf.div(legend, {direction = .Row, align = .Center, gap = th.space.xs, shrink = 0})
		controls.file_icon(chip, th, sample.name, sample.folder, sample.expanded)
		bf.label(chip, sample.label, {fg = c.muted, font_size = th.font.caption})
	}
	if d.activated >= 0 && d.activated < TREE_NODE_COUNT {
		bf.div(legend, {grow = 1})
		label_text := strings.concatenate({"Last activated: ", d.nodes[d.activated].label}, bf.frame_allocator(parent.ui))
		bf.label(legend, label_text, {shrink = 0, fg = c.accent, font_size = th.font.caption, mono = true})
	}
}

@(private)
tree_on_activate :: proc(user: rawptr, node: int) {
	d := cast(^Trees)user
	if node >= 0 && node < TREE_NODE_COUNT do d.activated = node
}

@(private)
tree_table_cell :: proc(user: rawptr, node, column: int) -> string {
	d := cast(^Trees)user
	if node < 0 || node >= TREE_NODE_COUNT do return ""
	switch column {
	case 0: return d.nodes[node].label
	case 1: return TREE_META[node].kind
	case 2: return TREE_META[node].size
	case 3: return TREE_META[node].modified
	}
	return ""
}

@(private)
tree_expand_all :: proc(user: rawptr, _: u64) {
	d := cast(^Trees)user
	for meta, i in TREE_META do if meta.is_dir do d.expanded[i] = true
}

@(private)
tree_collapse_folders :: proc(user: rawptr, _: u64) {
	d := cast(^Trees)user
	for &flag in d.expanded do flag = false
	d.expanded[0] = true
	if d.cursor > 0 && d.nodes[d.cursor].depth > 1 do d.cursor = 0
}

@(private)
tree_reset :: proc(user: rawptr, _: u64) {
	d := cast(^Trees)user
	d.expanded = TREE_DEFAULT_OPEN
	d.cursor = 3
	d.activated = -1
}

@(private)
tree_node_path :: proc(d: ^Trees, index: int, allocator := context.temp_allocator) -> string {
	if index < 0 || index >= TREE_NODE_COUNT do return ""
	parts: [8]string
	depth := d.nodes[index].depth
	count := 0
	for target := depth; target >= 0 && count < len(parts); target -= 1 {
		for i := index; i >= 0; i -= 1 {
			if d.nodes[i].depth == target {
				parts[count] = d.nodes[i].label
				count += 1
				break
			}
		}
	}
	ordered: [8]string
	for i in 0 ..< count do ordered[i] = parts[count - 1 - i]
	joined, _ := strings.join(ordered[:count], "/", allocator)
	return joined
}
