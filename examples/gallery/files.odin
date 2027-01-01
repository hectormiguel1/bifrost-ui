package gallery

import "base:runtime"
import bf "shared:bifrost"
import ui "../.."
import picker "../../picker"
import "core:fmt"
import "core:strings"

FILES_PICKER_ID       :: u64(20001)
FILES_REOPEN_ID       :: u64(20010)
FILES_MODE_OPEN_ID    :: u64(20011)
FILES_FILTER_ALL_ID   :: u64(20014)
FILES_REOPEN_EMPTY_ID :: u64(20017)

FILES_ROOT :: "/bifrost-studio"
@(private)
Synthetic_Item :: struct {
	dir:    string,
	name:   string,
	is_dir: bool,
	size:   i64,
}

@(private)
SYNTHETIC_SHORTCUTS := [5]picker.Shortcut{
	{label = "Project",  path = "/bifrost-studio"},
	{label = "Source",   path = "/bifrost-studio/src"},
	{label = "Assets",   path = "/bifrost-studio/assets"},
	{label = "Config",   path = "/bifrost-studio/config"},
	{label = "Releases", path = "/bifrost-studio/releases"},
}

@(private)
SYNTHETIC_ITEMS := [?]Synthetic_Item{
	// /bifrost-studio
	{dir = "/", name = "bifrost-studio", is_dir = true},
	{dir = "/bifrost-studio", name = "assets",        is_dir = true},
	{dir = "/bifrost-studio", name = "config",        is_dir = true},
	{dir = "/bifrost-studio", name = "releases",      is_dir = true},
	{dir = "/bifrost-studio", name = "src",           is_dir = true},
	{dir = "/bifrost-studio", name = ".editorconfig", size = 246},
	{dir = "/bifrost-studio", name = ".gitignore",    size = 94},
	{dir = "/bifrost-studio", name = "LICENSE",            size = 1080},
	{dir = "/bifrost-studio", name = "Makefile",           size = 1920},
	{dir = "/bifrost-studio", name = "README.md",          size = 5840},
	{dir = "/bifrost-studio", name = "build.odin",         size = 14820},
	{dir = "/bifrost-studio", name = "cover.png",          size = 412670},
	{dir = "/bifrost-studio", name = "intro.ogg",          size = 1482750},
	{dir = "/bifrost-studio", name = "project.toml",       size = 648},
	{dir = "/bifrost-studio", name = "studio-v0.4.tar.gz", size = 8412160},

	// /bifrost-studio/src
	{dir = "/bifrost-studio/src", name = "app",        is_dir = true},
	{dir = "/bifrost-studio/src", name = "render",     is_dir = true},
	{dir = "/bifrost-studio/src", name = "widgets",    is_dir = true},
	{dir = "/bifrost-studio/src", name = ".modignore", size = 148},

	// /bifrost-studio/src/app
	{dir = "/bifrost-studio/src/app", name = "commands.odin", size = 4780},
	{dir = "/bifrost-studio/src/app", name = "main.odin",     size = 14820},
	{dir = "/bifrost-studio/src/app", name = "router.odin",   size = 6412},
	{dir = "/bifrost-studio/src/app", name = "state.odin",    size = 9105},

	// /bifrost-studio/src/render
	{dir = "/bifrost-studio/src/render", name = "shaders",       is_dir = true},
	{dir = "/bifrost-studio/src/render", name = "atlas.odin",    size = 18340},
	{dir = "/bifrost-studio/src/render", name = "pipeline.odin", size = 22910},
	{dir = "/bifrost-studio/src/render", name = "text.odin",     size = 11260},

	// /bifrost-studio/src/render/shaders
	{dir = "/bifrost-studio/src/render/shaders", name = "ui.frag.glsl", size = 3490},
	{dir = "/bifrost-studio/src/render/shaders", name = "ui.vert.glsl", size = 1820},

	// /bifrost-studio/src/widgets
	{dir = "/bifrost-studio/src/widgets", name = "browser.odin", size = 12480},
	{dir = "/bifrost-studio/src/widgets", name = "icons.odin",   size = 3740},
	{dir = "/bifrost-studio/src/widgets", name = "tree.odin",    size = 8920},

	// /bifrost-studio/assets
	{dir = "/bifrost-studio/assets", name = "audio",       is_dir = true},
	{dir = "/bifrost-studio/assets", name = "icons",       is_dir = true},
	{dir = "/bifrost-studio/assets", name = "banner.webp", size = 196420},
	{dir = "/bifrost-studio/assets", name = "preview.png", size = 412670},

	// /bifrost-studio/assets/icons
	{dir = "/bifrost-studio/assets/icons", name = "folder.svg",  size = 1240},
	{dir = "/bifrost-studio/assets/icons", name = "logo.svg",    size = 4620},
	{dir = "/bifrost-studio/assets/icons", name = "sprites.png", size = 84320},

	// /bifrost-studio/assets/audio
	{dir = "/bifrost-studio/assets/audio", name = "click.wav", size = 28640},
	{dir = "/bifrost-studio/assets/audio", name = "theme.ogg", size = 1482750},

	// /bifrost-studio/config
	{dir = "/bifrost-studio/config", name = ".env.example", size = 312},
	{dir = "/bifrost-studio/config", name = "app.toml",     size = 1480},
	{dir = "/bifrost-studio/config", name = "keymaps.yaml", size = 2140},
	{dir = "/bifrost-studio/config", name = "tokens.json",  size = 3920},

	// /bifrost-studio/releases
	{dir = "/bifrost-studio/releases", name = "CHANGELOG.md",  size = 12480},
	{dir = "/bifrost-studio/releases", name = "checksums.txt", size = 640},
	{dir = "/bifrost-studio/releases", name = "v0.4.tar.gz",   size = 8412160},
}

@(private)
SYNTHETIC_DIRS := [?]string{
	"/",
	"/bifrost-studio",
	"/bifrost-studio/assets",
	"/bifrost-studio/assets/audio",
	"/bifrost-studio/assets/icons",
	"/bifrost-studio/config",
	"/bifrost-studio/releases",
	"/bifrost-studio/src",
	"/bifrost-studio/src/app",
	"/bifrost-studio/src/render",
	"/bifrost-studio/src/render/shaders",
	"/bifrost-studio/src/widgets",
}

@(private)
FILTER_ODIN := [1]string{".odin"}

@(private)
FILTER_MEDIA := [5]string{".png", ".svg", ".webp", ".ogg", ".wav"}

@(private)
Synthetic_Job :: struct {
	allocator: runtime.Allocator,
	result:    picker.List_Result,
}

Files :: struct {
	allocator: runtime.Allocator,
	browser:   picker.Picker,
	mode:      int,
	filter:    int,
	has_event: bool,
	accepted:  bool,
	last_path: string,
}

files_init :: proc(d: ^Files) {
	d^ = {
		allocator = context.allocator,
		mode      = int(picker.Mode.Open_File),
		filter    = 0,
	}
	lister := picker.Lister{
		start  = synthetic_start,
		poll   = synthetic_poll,
		cancel = synthetic_cancel,
	}
	picker.init(&d.browser, FILES_PICKER_ID, lister, d.allocator)
	files_open_browser(d)
}

files_destroy :: proc(d: ^Files) {
	picker.destroy(&d.browser)
	if d.last_path != "" {
		delete(d.last_path, d.allocator)
		d.last_path = ""
	}
	d^ = {}
}

files_page :: proc(parent: bf.Element, th: ui.Theme, d: ^Files) {
	c := th.colors

	controls_card := section(parent, th, "File browser", {shrink = 0})
	bar := bf.div(controls_card, {direction = .Row, align = .Center, gap = th.space.sm})

	group_style := bf.Style{height = 28, padding = bf.xy(th.space.md, 0), font_size = th.font.caption, on_click = files_mode_changed, user = d}
	ui.segmented_button(bar, th, FILES_MODE_OPEN_ID, {"Directory", "Open file", "Save file"}, &d.mode, group_style)

	ui.divider(bar, th, vertical = true, style = {height = 20})

	ui.segmented_button(bar, th, FILES_FILTER_ALL_ID, {"All files", ".odin", "Media"}, &d.filter, {
		height = 28, padding = bf.xy(th.space.md, 0), font_size = th.font.caption,
		disabled = d.mode == int(picker.Mode.Directory), on_click = files_filter_changed, user = d,
	})

	bf.div(bar, {grow = 1})

	reopen_label := "Reopen" if !d.browser.open else "Reset browser"
	reopen_variant := ui.Variant.Filled if !d.browser.open else ui.Variant.Tonal
	ui.button(bar, th, FILES_REOPEN_ID, reopen_label, reopen_variant, {
		height = 28, padding = bf.xy(th.space.lg, 0), font_size = th.font.caption,
		on_click = files_reopen, user = d,
	})

	status := bf.div(controls_card, {direction = .Row, align = .Center, gap = th.space.sm, clip = true})
	if !d.has_event {
		ui.pill(status, th, "Sample project", .Neutral)
		bf.label(status, "No path selected yet.", {
			grow = 1, shrink = 1, clip = true, fg = c.muted, font_size = th.font.caption,
		})
	} else if d.accepted {
		ui.pill(status, th, "Selected", .Success)
		bf.label(status, d.last_path, {grow = 1, shrink = 1, clip = true, fg = c.text, font_size = th.font.caption, mono = true})
	} else {
		ui.pill(status, th, "Cancelled", .Warning)
		bf.label(status, "Picker closed without choosing a path. Use Reopen to browse again.", {
			grow = 1, shrink = 1, clip = true, fg = c.muted, font_size = th.font.caption,
		})
	}

	if d.browser.open {
		picker.card_view(parent, &d.browser, th,
			style        = {grow = 1, shrink = 1},
			return_focus = FILES_REOPEN_ID,
			title        = "Project files",
			list_height  = 0,
		)
	} else {
		holder := ui.card(parent, th, {grow = 1, shrink = 1, align = .Stretch, justify = .Center})
		heading := "Selection accepted" if d.accepted else "Browser closed"
		detail := d.last_path if d.accepted else "Reopen the browser to pick another file or folder."
		slot := ui.empty_state(holder, th, heading, detail)
		ui.button(slot, th, FILES_REOPEN_EMPTY_ID, "Reopen browser", .Filled, {
			on_click = files_reopen, user = d,
		})
	}
}

@(private)
files_open_browser :: proc(d: ^Files) {
	filter: []string
	switch d.filter {
	case 0: filter = nil
	case 1: filter = FILTER_ODIN[:]
	case 2: filter = FILTER_MEDIA[:]
	}
	picker.open(&d.browser, FILES_ROOT, picker.Mode(d.mode), filter, SYNTHETIC_SHORTCUTS[:], d, files_on_result, direct_path = true)
}

@(private)
files_on_result :: proc(user: rawptr, result: picker.Result) {
	d := cast(^Files)user
	d.has_event = true
	d.accepted = result.accepted
	if d.last_path != "" {
		delete(d.last_path, d.allocator)
		d.last_path = ""
	}
	if result.accepted && result.path != "" {
		d.last_path, _ = strings.clone(result.path, d.allocator)
	}
}

@(private)
files_reopen :: proc(user: rawptr, _: u64) {
	files_open_browser(cast(^Files)user)
}

@(private)
files_mode_changed :: proc(user: rawptr, _: u64) {
	d := cast(^Files)user
	files_open_browser(d)
}

@(private)
files_filter_changed :: proc(user: rawptr, _: u64) {
	d := cast(^Files)user
	files_open_browser(d)
}

@(private)
normalize_dir :: proc(dir: string) -> string {
	out := dir
	for len(out) > 1 && (out[len(out) - 1] == '/' || out[len(out) - 1] == '\\') {
		out = out[:len(out) - 1]
	}
	return out
}

@(private)
synthetic_dir_exists :: proc(dir: string) -> bool {
	for d in SYNTHETIC_DIRS do if d == dir do return true
	return false
}

@(private)
synthetic_count :: proc(dir: string, show_hidden: bool) -> int {
	count := 0
	for item in SYNTHETIC_ITEMS {
		if item.dir == dir && (show_hidden || len(item.name) == 0 || item.name[0] != '.') do count += 1
	}
	return count
}

@(private)
synthetic_fill :: proc(entries: []picker.Entry, dir: string, show_hidden: bool, allocator: runtime.Allocator) {
	at := 0
	for item in SYNTHETIC_ITEMS {
		if item.dir != dir || (!show_hidden && len(item.name) > 0 && item.name[0] == '.') do continue
		name, _ := strings.clone(item.name, allocator)
		path := fmt.aprintf("%s%s%s", dir, "/" if dir != "/" else "", item.name, allocator = allocator)
		entries[at] = {name = name, path = path, is_dir = item.is_dir, size = item.size}
		at += 1
	}
}

@(private)
synthetic_start :: proc(_: rawptr, dir: string, allocator: runtime.Allocator, show_hidden: bool) -> (u64, bool) {
	job, err := new(Synthetic_Job, allocator)
	if err != nil do return 0, false
	job.allocator = allocator
	clean := normalize_dir(dir)
	job.result.path, _ = strings.clone(clean, allocator)
	if !synthetic_dir_exists(clean) {
		job.result.error = fmt.aprintf("Folder not found: %s", clean, allocator = allocator)
		return u64(uintptr(rawptr(job))), true
	}
	count := synthetic_count(clean, show_hidden)
	if count > 0 {
		entries, alloc_err := make([]picker.Entry, count, allocator)
		if alloc_err != nil {
			job.result.error, _ = strings.clone("Out of memory", allocator)
			return u64(uintptr(rawptr(job))), true
		}
		synthetic_fill(entries, clean, show_hidden, allocator)
		job.result.entries = entries
	}
	return u64(uintptr(rawptr(job))), true
}

@(private)
synthetic_poll :: proc(_: rawptr, token: u64) -> (picker.List_Result, bool) {
	job := cast(^Synthetic_Job)rawptr(uintptr(token))
	if job == nil do return {}, true
	defer free(job, job.allocator)
	return job.result, true
}

@(private)
synthetic_cancel :: proc(_: rawptr, token: u64) {
	job := cast(^Synthetic_Job)rawptr(uintptr(token))
	if job == nil do return
	for e in job.result.entries {
		delete(e.name, job.allocator)
		delete(e.path, job.allocator)
	}
	delete(job.result.entries, job.allocator)
	delete(job.result.path, job.allocator)
	delete(job.result.error, job.allocator)
	free(job, job.allocator)
}
