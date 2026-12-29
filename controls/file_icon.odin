package controls

import bf "bifrost:."
import "../core"

@(private)
File_Kind :: enum u8 {Generic, Source, Image, Archive, Music, Data, Text}

// Pure static bf.div geometry so sibling icons need no IDs and parent cached rows replay cleanly.
file_icon :: proc(parent: bf.Element, th: core.Theme, name: string, folder, expanded: bool) {
	c := th.colors
	// layout.Direction has only .Column/.Row, so fixed 18x18 children with gap = -18 stack inside the slot.
	slot := bf.div(parent, {width = 18, height = 18, direction = .Column, gap = -18})
	if folder {
		back := core.mix(c.raised, c.warning, 0.62)
		crease := core.mix(c.raised, c.warning, 0.35)
		icon_rect(slot, 1, 3, 6, 4, back, 1)
		if expanded {
			icon_rect(slot, 1, 5, 15, 10, back, 2)
			icon_rect(slot, 2, 6, 13, 3, crease, 1)
			icon_rect(slot, 3, 6, 11, 3, c.surface)
			icon_rect(slot, 2, 8, 15, 7, c.warning, 2)
		} else {
			icon_rect(slot, 1, 5, 16, 10, back, 2)
			icon_rect(slot, 2, 6, 14, 1, crease)
			icon_rect(slot, 1, 7, 16, 8, c.warning, 2)
		}
		return
	}

	kind := file_kind(name)
	paper := c.surface
	ink := c.muted
	switch kind {
	case .Source:  ink = c.info
	case .Image:   ink = c.success
	case .Archive: ink = c.warning
	case .Music:   ink = c.danger
	case .Data:    ink = c.accent
	case .Text:    ink = c.text
	case .Generic: ink = c.muted
	}
	edge := core.mix(paper, ink, 0.7)
	fold := core.mix(paper, ink, 0.35)
	soft := core.mix(paper, ink, 0.45)

	// Notched folded-page silhouette (transparent top-right corner outside the dog-ear).
	icon_rect(slot, 4, 3, 7, 3, paper)
	icon_rect(slot, 4, 6, 10, 9, paper)
	icon_rect(slot, 3, 2, 1, 14, edge)
	icon_rect(slot, 4, 2, 8, 1, edge)
	icon_rect(slot, 14, 5, 1, 10, edge)
	icon_rect(slot, 4, 15, 11, 1, edge)
	icon_rect(slot, 11, 3, 1, 3, edge)
	icon_rect(slot, 12, 5, 2, 1, edge)
	icon_rect(slot, 12, 3, 1, 2, fold)
	icon_rect(slot, 13, 4, 1, 1, fold)

	switch kind {
	case .Source:
		// </>
		icon_rect(slot, 6, 9, 1, 1, ink)
		icon_rect(slot, 5, 10, 1, 2, ink)
		icon_rect(slot, 6, 12, 1, 1, ink)
		icon_rect(slot, 9, 9, 1, 2, soft)
		icon_rect(slot, 8, 11, 1, 2, soft)
		icon_rect(slot, 11, 9, 1, 1, ink)
		icon_rect(slot, 12, 10, 1, 2, ink)
		icon_rect(slot, 11, 12, 1, 1, ink)
	case .Image:
		// Framed landscape with golden sun and twin peaks.
		icon_rect(slot, 5, 7, 8, 7, core.mix(paper, ink, 0.22))
		icon_rect(slot, 10, 8, 2, 2, c.warning, 1)
		icon_rect(slot, 6, 9, 2, 1, ink)
		icon_rect(slot, 5, 10, 4, 2, ink)
		icon_rect(slot, 10, 11, 2, 1, ink)
		icon_rect(slot, 5, 12, 8, 2, ink)
	case .Archive:
		// Zipper teeth running down to a pull tab.
		icon_rect(slot, 7, 5, 2, 1, ink)
		icon_rect(slot, 9, 6, 2, 1, ink)
		icon_rect(slot, 7, 7, 2, 1, ink)
		icon_rect(slot, 9, 8, 2, 1, ink)
		icon_rect(slot, 7, 9, 2, 1, ink)
		icon_rect(slot, 9, 10, 2, 1, ink)
		icon_rect(slot, 7, 11, 4, 3, ink, 1)
		icon_rect(slot, 8, 12, 2, 1, paper)
	case .Music:
		// Beamed eighth notes.
		icon_rect(slot, 10, 7, 3, 1, ink)
		icon_rect(slot, 7, 8, 6, 1, ink)
		icon_rect(slot, 7, 9, 1, 4, ink)
		icon_rect(slot, 12, 9, 1, 3, ink)
		icon_rect(slot, 10, 10, 3, 2, ink, 1)
		icon_rect(slot, 5, 11, 3, 2, ink, 1)
	case .Data:
		// Three-column bar chart with baseline.
		icon_rect(slot, 5, 10, 2, 3, soft)
		icon_rect(slot, 8, 7, 2, 6, ink)
		icon_rect(slot, 11, 9, 2, 4, ink)
		icon_rect(slot, 5, 13, 8, 1, edge)
	case .Text:
		icon_rect(slot, 5, 7, 4, 1, ink)
		icon_rect(slot, 5, 9, 8, 1, soft)
		icon_rect(slot, 5, 11, 8, 1, soft)
		icon_rect(slot, 5, 13, 5, 1, soft)
	case .Generic:
		icon_rect(slot, 5, 9, 7, 1, soft)
		icon_rect(slot, 5, 11, 5, 1, soft)
	}
}

@(private)
icon_rect :: proc(slot: bf.Element, x, y, w, h: f32, bg: bf.Color, radius: f32 = 0) {
	at := bf.div(slot, {width = 18, height = 18, padding = {left = x, top = y}})
	bf.div(at, {width = w, height = h, bg = bg, radius = radius})
}

@(private)
file_kind :: proc(name: string) -> File_Kind {
	dot := -1
	for i in 0 ..< len(name) do if name[i] == '.' do dot = i
	if dot < 0 || dot + 1 >= len(name) do return .Generic
	ext := name[dot + 1:]
	for suffix in ([]string{"odin", "go", "rs", "c", "h", "cpp", "js", "ts", "py", "lua", "java", "cs", "zig", "sh"}) {
		if ext_eq(ext, suffix) do return .Source
	}
	for suffix in ([]string{"png", "jpg", "jpeg", "gif", "webp", "bmp", "svg", "ico", "tif", "tiff"}) {
		if ext_eq(ext, suffix) do return .Image
	}
	for suffix in ([]string{"zip", "7z", "rar", "tar", "gz", "bz2", "xz", "tgz"}) {
		if ext_eq(ext, suffix) do return .Archive
	}
	for suffix in ([]string{"mp3", "wav", "flac", "ogg", "m4a", "aac", "mid", "midi"}) {
		if ext_eq(ext, suffix) do return .Music
	}
	for suffix in ([]string{"json", "toml", "yaml", "yml", "csv", "db", "sqlite", "xml"}) {
		if ext_eq(ext, suffix) do return .Data
	}
	for suffix in ([]string{"txt", "md", "log", "rst", "pdf", "doc", "docx"}) {
		if ext_eq(ext, suffix) do return .Text
	}
	return .Generic
}

@(private)
ext_eq :: proc(a, b: string) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) {
		c := a[i]
		if c >= 'A' && c <= 'Z' do c += 'a' - 'A'
		if c != b[i] do return false
	}
	return true
}
