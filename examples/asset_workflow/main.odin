#+build !js
package asset_workflow

import bf "shared:bifrost"
import "shared:bifrost/edit"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import ui "../.."
import w "shared:weave"

TIMEOUT :: 5 * time.Second
VIEW_W :: f32(820)
VIEW_H :: f32(420)

ID_SEARCH :: u64(100)
ID_GRID :: u64(200)
ID_INSPECTOR :: u64(300)
ID_NOTE :: u64(301)
ID_INSPECTOR_APPLY :: u64(302)
ID_INSPECTOR_DISCARD :: u64(303)
ID_VIEWER :: u64(400)
ID_CANCEL :: u64(500)
ID_REMOVE :: u64(501)

Asset_ID :: distinct u64

Asset :: struct {
	id:      Asset_ID,
	name:    string,
	tag:     string,
	note:    string, // heap-owned copy when owned is true
	owned:   bool,
	tint:    bf.Color,
	fail:    bool,
	removed: bool,
}

Preview :: struct {
	asset_id: Asset_ID,
	bars:     [4]bf.Color,
}

Load_Gate :: struct {
	entered: sync.Sema,
	release: w.Chan(w.Unit),
	ready:   bool,
}

gate_init :: proc(g: ^Load_Gate) -> w.Error {
	ch, err := w.chan_make(w.Unit, 1)
	if err != .None do return err
	g^ = {release = ch, ready = true}
	return .None
}

gate_destroy :: proc(g: ^Load_Gate) {
	if g == nil || !g.ready do return
	_ = w.close_channel(&g.release)
	_ = w.chan_destroy(&g.release)
	g.ready = false
}

Cmd_Kind :: enum {
	Select,
	Cancel,
}

Cmd :: struct {
	kind:     Cmd_Kind,
	asset_id: Asset_ID,
	gen:      u64,
	tint:     bf.Color,
	fail:     bool,
	gate:     ^Load_Gate,
}

Progress_Event :: struct {
	asset_id: Asset_ID,
	gen:      u64,
	step:     int,
	total:    int,
}

Load_Result :: struct {
	asset_id: Asset_ID,
	gen:      u64,
	preview:  Preview,
}

Coord_Req :: struct {
	cmd:        Cmd,
	progress:   w.Sink(Progress_Event),
	dispatcher: ^w.Dispatcher,
	app:        ^Workflow_App,
}

Load_Capture :: struct {
	app:      ^Workflow_App,
	asset_id: Asset_ID,
	gen:      u64,
}

Backend :: struct {
	app:        ^Workflow_App,
	commands:   w.Chan(Cmd),
	progress:   w.Stream(Progress_Event),
	dispatcher: w.Dispatcher,
	runner:     ^thread.Thread,
	wake:       sync.Sema,
	run_err:    w.Error,
	ready:      bool,
}

Workflow_Model :: struct {
	using widget:        bf.Widget(Workflow_Model),
	owner_thread:        int,
	owner_mutations:     int,
	off_owner_mutations: int,
	assets:              [dynamic]Asset,
	visible_ids:         [dynamic]Asset_ID,
	visible_selected:    [dynamic]bool,
	search_edit:         edit.Edit,
	note_edit:           edit.Edit,
	selected_id:         Asset_ID,
	loaded_id:           Asset_ID,
	has_preview:         bool,
	preview:             Preview,
	viewer:              ui.Image_Viewer_State,
	active_gen:          u64,
	loading:             bool,
	progress:            f32,
	last_error:          w.Error,
	cancelled_events:    int,
	stale_dropped:       int,
	removed_dropped:     int,
	status:              string, // borrowed literal or status_buf
	status_buf:          [128]u8,
}

Workflow_App :: struct {
	gui:     bf.UI,
	th:      ui.Theme,
	model:   Workflow_Model,
	backend: Backend,
	// Optional gate attached to the next select triggered by UI click.
	next_gate: ^Load_Gate,
	ui_ready:  bool,
}

set_edit :: proc(e: ^edit.Edit, text: string) {
	edit.select_all(e)
	edit.insert(e, text)
}

set_status :: proc(m: ^Workflow_Model, msg: string) {
	n := min(len(msg), len(m.status_buf))
	copy(m.status_buf[:n], msg[:n])
	m.status = string(m.status_buf[:n])
}

record_owner :: proc(m: ^Workflow_Model) {
	if sync.current_thread_id() == m.owner_thread {
		m.owner_mutations += 1
	} else {
		m.off_owner_mutations += 1
	}
}

asset_index :: proc(m: ^Workflow_Model, id: Asset_ID) -> int {
	for a, i in m.assets {
		if a.id == id do return i
	}
	return -1
}

selected_asset :: proc(m: ^Workflow_Model) -> ^Asset {
	if m.selected_id == 0 do return nil
	i := asset_index(m, m.selected_id)
	if i < 0 || m.assets[i].removed do return nil
	return &m.assets[i]
}

is_removed :: proc(m: ^Workflow_Model, id: Asset_ID) -> bool {
	i := asset_index(m, id)
	return i < 0 || m.assets[i].removed
}

matches_filter :: proc(a: Asset, filter: string) -> bool {
	if a.removed do return false
	if filter == "" do return true
	// Case-insensitive substring match without heap allocation.
	if contains_fold(a.name, filter) || contains_fold(a.tag, filter) do return true
	return false
}

contains_fold :: proc(haystack, needle: string) -> bool {
	if len(needle) == 0 do return true
	if len(needle) > len(haystack) do return false
	lower :: proc(b: u8) -> u8 {
		return b + 32 if b >= 'A' && b <= 'Z' else b
	}
	for i := 0; i <= len(haystack) - len(needle); i += 1 {
		ok := true
		for j := 0; j < len(needle); j += 1 {
			if lower(haystack[i + j]) != lower(needle[j]) {
				ok = false
				break
			}
		}
		if ok do return true
	}
	return false
}

refresh_visible :: proc(m: ^Workflow_Model) {
	clear(&m.visible_ids)
	clear(&m.visible_selected)
	q := edit.value(&m.search_edit)
	for a in m.assets {
		if !matches_filter(a, q) do continue
		append(&m.visible_ids, a.id)
		append(&m.visible_selected, a.id == m.selected_id)
	}
}

wake_host :: proc(data: rawptr) {
	sync.sema_post(cast(^sync.Sema)data)
}

load_asset :: proc(req: Coord_Req) -> (Load_Result, w.Error) {
	c := req.cmd
	if err := w.check_cancel(); err != .None do return {}, err
	if err := w.emit(req.progress, Progress_Event{c.asset_id, c.gen, 1, 2}, w.deadline_after(TIMEOUT)); err != .None {
		return {}, err
	}
	if c.gate != nil {
		sync.sema_post(&c.gate.entered)
		if _, err := w.chan_recv_deadline(&c.gate.release, w.deadline_after(TIMEOUT)); err != .None {
			return {}, err
		}
	}
	if err := w.check_cancel(); err != .None do return {}, err
	if c.fail do return {}, .IO
	if err := w.emit(req.progress, Progress_Event{c.asset_id, c.gen, 2, 2}, w.deadline_after(TIMEOUT)); err != .None {
		return {}, err
	}
	res := Load_Result{
		asset_id = c.asset_id,
		gen      = c.gen,
		preview = Preview{
			asset_id = c.asset_id,
			bars = {
				c.tint,
				bf.Color{c.tint[0] * 0.75, c.tint[1] * 0.75, c.tint[2] * 0.75, 1},
				bf.Color{min(c.tint[0] + 0.2, 1), min(c.tint[1] + 0.2, 1), min(c.tint[2] + 0.2, 1), 1},
				bf.Color{c.tint[0] * 0.45, c.tint[1] * 0.45, c.tint[2] * 0.45, 1},
			},
		},
	}
	return res, .None
}

coord_task :: proc(req: Coord_Req) -> w.Error {
	f := w.async(load_asset, req)
	capture := Load_Capture{app = req.app, asset_id = req.cmd.asset_id, gen = req.cmd.gen}
	return w.then_on(f, req.dispatcher, capture, on_loaded)
}

reap_coords :: proc(coords: ^[dynamic]w.Future(w.Error), block: bool) -> w.Error {
	first_err := w.Error.None
	i := 0
	for i < len(coords^) {
		if block {
			_, err := w.await(coords^[i])
			if err != .None && err != .Cancelled && first_err == .None do first_err = err
			ordered_remove(coords, i)
		} else {
			_, err, done := w.try_await(coords^[i])
			if done {
				if err != .None && err != .Cancelled && first_err == .None do first_err = err
				ordered_remove(coords, i)
			} else {
				i += 1
			}
		}
	}
	return first_err
}

backend_root :: proc(b: ^Backend) -> w.Error {
	coords: [dynamic]w.Future(w.Error)
	defer delete(coords)
	active: w.Future(w.Error)
	has_active := false
	active_gen: u64
	first_err := w.Error.None

	for {
		cmd, err := w.chan_recv(&b.commands)
		if err == .Closed do break
		if err != .None {
			if first_err == .None do first_err = err
			break
		}
		if rerr := reap_coords(&coords, false); rerr != .None && first_err == .None do first_err = rerr

		switch cmd.kind {
		case .Select:
			if has_active {
				_ = w.cancel(active)
				has_active = false
			}
			req := Coord_Req{
				cmd        = cmd,
				progress   = w.sink(&b.progress),
				dispatcher = &b.dispatcher,
				app        = b.app,
			}
			f := w.async(coord_task, req)
			if f.failed {
				if first_err == .None do first_err = f.ready_error
				continue
			}
			active = f
			active_gen = cmd.gen
			has_active = true
			append(&coords, f)
		case .Cancel:
			if has_active && (cmd.gen == 0 || cmd.gen == active_gen) {
				_ = w.cancel(active)
				has_active = false
			}
		}
	}

	if has_active do _ = w.cancel(active)
	if rerr := reap_coords(&coords, true); rerr != .None && first_err == .None do first_err = rerr
	_ = w.close_stream(&b.progress)
	return first_err
}

backend_runner :: proc(data: rawptr) {
	app := cast(^Workflow_App)data
	app.backend.run_err = w.run_with_data(backend_root, &app.backend, {workers = 2, max_tasks = 32})
	_ = w.close_stream(&app.backend.progress)
}

// Progress callback runs on the UI owner thread inside dispatcher_pump.
on_progress :: proc(app: ^Workflow_App, ev: Progress_Event) {
	_ = bf.set_state(&app.model, ev, proc(m: ^Workflow_Model, ev: Progress_Event) {
		record_owner(m)
		if is_removed(m, ev.asset_id) {
			m.removed_dropped += 1
			return
		}
		if ev.gen != m.active_gen || !m.loading {
			m.stale_dropped += 1
			return
		}
		if ev.total > 0 {
			m.progress = clamp(f32(ev.step) / f32(ev.total), 0, 1)
		}
		set_status(m, fmt.tprintf("Loading #%d (%d/%d)", u64(ev.asset_id), ev.step, ev.total))
	})
}

Load_Outcome :: struct {
	asset_id: Asset_ID,
	gen:      u64,
	res:      Load_Result,
	err:      w.Error,
}

Select_Args :: struct {
	id:   Asset_ID,
	gen:  u64,
	note: string,
}

// Completion callback runs on the UI owner thread inside dispatcher_pump.
on_loaded :: proc(cap: Load_Capture, res: Load_Result, err: w.Error) {
	outcome := Load_Outcome{asset_id = cap.asset_id, gen = cap.gen, res = res, err = err}
	_ = bf.set_state(&cap.app.model, outcome, proc(m: ^Workflow_Model, o: Load_Outcome) {
		record_owner(m)
		if is_removed(m, o.asset_id) {
			m.removed_dropped += 1
			if o.err == .Cancelled do m.cancelled_events += 1
			return
		}
		if o.gen != m.active_gen {
			m.stale_dropped += 1
			if o.err == .Cancelled do m.cancelled_events += 1
			return
		}
		m.loading = false
		m.last_error = o.err
		#partial switch o.err {
		case .None:
			m.loaded_id = o.asset_id
			m.preview = o.res.preview
			m.has_preview = true
			m.progress = 1
			set_status(m, fmt.tprintf("Loaded #%d", u64(o.asset_id)))
		case .Cancelled:
			m.cancelled_events += 1
			m.progress = 0
			set_status(m, "Cancelled")
		case:
			m.has_preview = false
			m.loaded_id = 0
			m.progress = 0
			set_status(m, fmt.tprintf("Load failed: %v", o.err))
		}
	})
}

app_init :: proc(app: ^Workflow_App) -> w.Error {
	app^ = {}
	app.th = ui.dark_theme()
	if !bf.init(&app.gui) do return .Out_Of_Memory
	app.ui_ready = true

	m := &app.model
	m.widget = bf.stateful(Workflow_Model)
	m.owner_thread = sync.current_thread_id()
	m.viewer.zoom = 1
	m.status = "Idle"
	append(&m.assets,
		Asset{id = 1, name = "hero_tex", tag = "texture", note = "albedo", tint = bf.rgb(0x3b82f6)},
		Asset{id = 2, name = "moss_mat", tag = "material", note = "damp", tint = bf.rgb(0x22c55e)},
		Asset{id = 3, name = "broken_mesh", tag = "mesh", note = "bad", tint = bf.rgb(0xef4444), fail = true},
		Asset{id = 4, name = "ui_atlas", tag = "texture", note = "icons", tint = bf.rgb(0xf59e0b)},
	)

	b := &app.backend
	b.app = app
	if ch, err := w.chan_make(Cmd, 16); err != .None {
		app_destroy(app)
		return err
	} else {
		b.commands = ch
	}
	if st, err := w.stream_make(Progress_Event, 16); err != .None {
		_ = w.close_channel(&b.commands)
		_ = w.chan_destroy(&b.commands)
		app_destroy(app)
		return err
	} else {
		b.progress = st
	}
	if err := w.dispatcher_init(&b.dispatcher, 32, wake_host, &b.wake); err != .None {
		_ = w.close_stream(&b.progress)
		_ = w.stream_destroy(&b.progress)
		_ = w.close_channel(&b.commands)
		_ = w.chan_destroy(&b.commands)
		app_destroy(app)
		return err
	}
	if err := w.dispatcher_attach(&b.dispatcher); err != .None {
		_ = w.dispatcher_close(&b.dispatcher, true)
		_ = w.dispatcher_destroy(&b.dispatcher)
		_ = w.close_stream(&b.progress)
		_ = w.stream_destroy(&b.progress)
		_ = w.close_channel(&b.commands)
		_ = w.chan_destroy(&b.commands)
		app_destroy(app)
		return err
	}
	if err := w.listen(w.source(&b.progress), &b.dispatcher, app, on_progress, batch = 8); err != .None {
		_ = w.close_stream(&b.progress)
		_ = w.dispatcher_close(&b.dispatcher, true)
		_ = w.dispatcher_destroy(&b.dispatcher)
		_ = w.stream_destroy(&b.progress)
		_ = w.close_channel(&b.commands)
		_ = w.chan_destroy(&b.commands)
		app_destroy(app)
		return err
	}
	b.runner = thread.create_and_start_with_data(app, backend_runner, context)
	if b.runner == nil {
		_ = w.close_channel(&b.commands)
		_ = w.close_stream(&b.progress)
		_, _ = w.dispatcher_pump(&b.dispatcher, 32)
		_ = w.dispatcher_close(&b.dispatcher, true)
		_ = w.dispatcher_destroy(&b.dispatcher)
		_ = w.stream_destroy(&b.progress)
		_ = w.chan_destroy(&b.commands)
		app_destroy(app)
		return .Out_Of_Memory
	}
	b.ready = true
	return .None
}

Shutdown_Report :: struct {
	dispatcher_close_refused:   w.Error,
	dispatcher_destroy_refused: w.Error,
	stream_destroy_refused:     w.Error,
	chan_destroy_refused:       w.Error,
	runner_err:                 w.Error,
	dispatcher_close_err:       w.Error,
	dispatcher_destroy_err:     w.Error,
	stream_destroy_err:         w.Error,
	chan_destroy_err:           w.Error,
	post_after_destroy_err:     w.Error,
}

app_shutdown :: proc(app: ^Workflow_App) -> Shutdown_Report {
	rep: Shutdown_Report
	b := &app.backend
	if b.ready {
		// Cleanup calls must refuse while live resources remain attached/open.
		rep.dispatcher_close_refused = w.dispatcher_close(&b.dispatcher)
		rep.dispatcher_destroy_refused = w.dispatcher_destroy(&b.dispatcher)
		rep.stream_destroy_refused = w.stream_destroy(&b.progress)
		rep.chan_destroy_refused = w.chan_destroy(&b.commands)

		_ = w.close_channel(&b.commands)
		thread.join(b.runner)
		thread.destroy(b.runner)
		b.runner = nil
		rep.runner_err = b.run_err

		for {
			_, _ = w.dispatcher_pump(&b.dispatcher, 32)
			err := w.dispatcher_close(&b.dispatcher)
			if err != .Busy {
				rep.dispatcher_close_err = err
				break
			}
			_ = sync.sema_wait_with_timeout(&b.wake, TIMEOUT)
		}
		rep.dispatcher_destroy_err = w.dispatcher_destroy(&b.dispatcher)
		rep.stream_destroy_err = w.stream_destroy(&b.progress)
		rep.chan_destroy_err = w.chan_destroy(&b.commands)
		rep.post_after_destroy_err = w.dispatcher_post(&b.dispatcher, proc(_: rawptr) {}, nil)
		b.ready = false
	}
	app_destroy(app)
	return rep
}

app_destroy :: proc(app: ^Workflow_App) {
	if app.ui_ready {
		bf.destroy(&app.gui)
		app.ui_ready = false
	}
	m := &app.model
	for &a in m.assets {
		if a.owned {
			delete(a.note)
			a.owned = false
		}
	}
	delete(m.assets)
	delete(m.visible_ids)
	delete(m.visible_selected)
	edit.destroy(&m.search_edit)
	edit.destroy(&m.note_edit)
}

select_asset :: proc(app: ^Workflow_App, id: Asset_ID, gate: ^Load_Gate = nil) -> w.Error {
	m := &app.model
	idx := asset_index(m, id)
	if idx < 0 || m.assets[idx].removed do return .Invalid
	a := m.assets[idx]
	gen := m.active_gen + 1
	w.chan_try_send(&app.backend.commands, Cmd{
		kind     = .Select,
		asset_id = id,
		gen      = gen,
		tint     = a.tint,
		fail     = a.fail,
		gate     = gate,
	}) or_return
	_ = bf.set_state(m, Select_Args{id, gen, a.note}, proc(m: ^Workflow_Model, s: Select_Args) {
		record_owner(m)
		m.selected_id = s.id
		m.active_gen = s.gen
		m.loading = true
		m.progress = 0
		m.last_error = .None
		set_edit(&m.note_edit, s.note)
		set_status(m, fmt.tprintf("Loading #%d", u64(s.id)))
	})
	return .None
}

Refusal_Args :: struct {
	action: string,
	err:    w.Error,
}

report_refusal :: proc(app: ^Workflow_App, action: string, err: w.Error) {
	if err == .None do return
	_ = bf.set_state(&app.model, Refusal_Args{action, err}, proc(m: ^Workflow_Model, r: Refusal_Args) {
		record_owner(m)
		set_status(m, fmt.tprintf("%s refused: %v", r.action, r.err))
	})
}

cancel_active :: proc(app: ^Workflow_App) -> w.Error {
	gen := app.model.active_gen
	w.chan_try_send(&app.backend.commands, Cmd{kind = .Cancel, gen = gen}) or_return
	_ = bf.set_state(&app.model, gen, proc(m: ^Workflow_Model, g: u64) {
		record_owner(m)
		if m.loading && m.active_gen == g {
			m.loading = false
			m.progress = 0
			set_status(m, "Cancel requested")
		}
	})
	return .None
}

remove_selected :: proc(app: ^Workflow_App) -> w.Error {
	m := &app.model
	id := m.selected_id
	if selected_asset(m) == nil do return .Invalid
	gen := m.active_gen
	w.chan_try_send(&app.backend.commands, Cmd{kind = .Cancel, gen = gen}) or_return
	_ = bf.set_state(m, id, proc(m: ^Workflow_Model, id: Asset_ID) {
		record_owner(m)
		i := asset_index(m, id)
		if i < 0 || m.assets[i].removed do return
		m.assets[i].removed = true
		m.selected_id = 0
		if m.loaded_id == id {
			m.loaded_id = 0
			m.has_preview = false
		}
		m.active_gen += 1
		m.loading = false
		m.progress = 0
		m.last_error = .None
		set_edit(&m.note_edit, "")
		set_status(m, "Removed")
	})
	return .None
}

on_tile_select :: proc(user: rawptr, index: int, _: bool) {
	app := cast(^Workflow_App)user
	if index < 0 || index >= len(app.model.visible_ids) {
		report_refusal(app, "Select", .Invalid)
		return
	}
	if err := select_asset(app, app.model.visible_ids[index], app.next_gate); err != .None {
		report_refusal(app, "Select", err)
		return
	}
	app.next_gate = nil
}

on_apply_note :: proc(user: rawptr, _: u64) {
	app := cast(^Workflow_App)user
	_ = bf.set_state(&app.model, proc(m: ^Workflow_Model) {
		record_owner(m)
		a := selected_asset(m)
		if a == nil do return
		next := strings.clone(edit.value(&m.note_edit))
		if a.owned do delete(a.note)
		a.note = next
		a.owned = true
		set_status(m, "Saved")
	})
}

on_discard_note :: proc(user: rawptr, _: u64) {
	app := cast(^Workflow_App)user
	_ = bf.set_state(&app.model, proc(m: ^Workflow_Model) {
		record_owner(m)
		a := selected_asset(m)
		if a == nil do return
		set_edit(&m.note_edit, a.note)
		set_status(m, "Reverted")
	})
}

on_cancel_click :: proc(user: rawptr, _: u64) {
	app := cast(^Workflow_App)user
	if err := cancel_active(app); err != .None {
		report_refusal(app, "Cancel", err)
	}
}

on_remove_click :: proc(user: rawptr, _: u64) {
	app := cast(^Workflow_App)user
	if err := remove_selected(app); err != .None {
		report_refusal(app, "Remove", err)
	}
}

render_tile :: proc(cell: bf.Element, index: int, user: rawptr) {
	app := cast(^Workflow_App)user
	if index < 0 || index >= len(app.model.visible_ids) do return
	i := asset_index(&app.model, app.model.visible_ids[index])
	if i < 0 do return
	a := app.model.assets[i]
	bf.div(cell, {height = 10, bg = a.tint})
	bf.label(cell, a.name, {padding = bf.xy(4, 2), clip = true})
	bf.label(cell, a.tag, {padding = bf.xy(4, 0), fg = app.th.colors.muted, font_size = app.th.font.caption, clip = true})
}

paint_preview :: proc(c: bf.Canvas, user: rawptr) {
	app := cast(^Workflow_App)user
	if !app.model.has_preview {
		bf.quad(c, {0, 0, c.bounds.w, c.bounds.h}, app.th.colors.inset)
		return
	}
	bw := c.bounds.w / 4
	for color, i in app.model.preview.bars {
		bf.quad(c, {f32(i) * bw, 0, bw, c.bounds.h}, color)
	}
}

build_view :: proc(parent: bf.Element, m: ^Workflow_Model) {
	app := cast(^Workflow_App)rawptr(uintptr(m) - offset_of(Workflow_App, model))
	th := app.th
	refresh_visible(m)

	root := bf.div(parent, {direction = .Row, width = VIEW_W, height = VIEW_H, gap = 12, padding = bf.all(10), bg = th.colors.canvas, fg = th.colors.text})

	left := bf.div(root, {direction = .Column, width = 340, gap = 8, align = .Stretch})
	ui.search_bar(left, th, ID_SEARCH, &m.search_edit, "Filter assets")
	if len(m.visible_ids) == 0 {
		ui.empty_state(left, th, "No assets", "Clear filter to browse")
	} else {
		ui.asset_grid(left, th, ID_GRID, {
			count     = len(m.visible_ids),
			columns   = 2,
			tile      = 72,
			gap       = 6,
			height    = 320,
			selected  = m.visible_selected[:],
			render    = render_tile,
			on_select = on_tile_select,
			user      = app,
		})
	}

	right := bf.div(root, {direction = .Column, grow = 1, gap = 8, align = .Stretch})
	sel := selected_asset(m)
	dirty := sel != nil && edit.value(&m.note_edit) != sel.note
	row := [1]ui.Form_Row{{id = ID_NOTE, label = "Note", edit = &m.note_edit, disabled = sel == nil}}
	ui.inspector_view(right, th, ID_INSPECTOR, {
		rows       = row[:],
		dirty      = dirty,
		busy       = sel == nil,
		apply_id   = ID_INSPECTOR_APPLY,
		discard_id = ID_INSPECTOR_DISCARD,
		on_apply   = on_apply_note,
		on_discard = on_discard_note,
		user       = app,
		message    = m.status,
	})

	tone := ui.Tone.Accent
	if m.last_error == .IO do tone = .Danger
	else if m.last_error == .Cancelled do tone = .Warning
	else if m.has_preview && !m.loading do tone = .Success
	ui.progress_bar(right, th, m.progress, tone)

	actions := bf.div(right, {direction = .Row, gap = 8})
	ui.button(actions, th, ID_CANCEL, "Cancel", .Outlined, {on_click = on_cancel_click, user = app, disabled = !m.loading})
	ui.button(actions, th, ID_REMOVE, "Remove", .Danger, {on_click = on_remove_click, user = app, disabled = sel == nil})

	ui.status_banner(right, th, tone, m.status)
	ui.image_viewer(right, th, ID_VIEWER, {
		width  = 160,
		height = 72,
		state  = &m.viewer,
		paint  = paint_preview,
		user   = app,
	})
}

render_frame :: proc(app: ^Workflow_App) {
	bf.flush_updates(&app.gui)
	root := bf.begin(&app.gui, VIEW_W, VIEW_H)
	bf.mount(root, &app.model, build_view)
	bf.finish(&app.gui)
}

pump_until :: proc(app: ^Workflow_App, pred: proc(^Workflow_App) -> bool) -> bool {
	for _ in 0 ..< 64 {
		_, _ = w.dispatcher_pump(&app.backend.dispatcher, 32)
		bf.flush_updates(&app.gui)
		if pred(app) do return true
		if !sync.sema_wait_with_timeout(&app.backend.wake, TIMEOUT) do return false
	}
	return pred(app)
}

run_demo :: proc() -> bool {
	app: Workflow_App
	if app_init(&app) != .None do return false
	render_frame(&app)

	gate_a: Load_Gate
	if gate_init(&gate_a) != .None {
		_ = app_shutdown(&app)
		return false
	}
	defer gate_destroy(&gate_a)

	if select_asset(&app, 1, &gate_a) != .None {
		_ = app_shutdown(&app)
		return false
	}
	if !sync.sema_wait_with_timeout(&gate_a.entered, TIMEOUT) {
		_ = app_shutdown(&app)
		return false
	}
	_ = pump_until(&app, proc(a: ^Workflow_App) -> bool { return a.model.progress >= 0.5 })
	if select_asset(&app, 2) != .None {
		_ = app_shutdown(&app)
		return false
	}
	ok := pump_until(&app, proc(a: ^Workflow_App) -> bool {
		return !a.model.loading && a.model.loaded_id == 2 && a.model.cancelled_events >= 1
	})
	render_frame(&app)
	fmt.printfln("loaded=#%d progress=%.2f cancelled=%d stale=%d owner_mut=%d off_owner=%d",
		u64(app.model.loaded_id), app.model.progress, app.model.cancelled_events,
		app.model.stale_dropped, app.model.owner_mutations, app.model.off_owner_mutations)
	rep := app_shutdown(&app)
	return ok &&
		app.model.loaded_id == 2 &&
		app.model.off_owner_mutations == 0 &&
		rep.dispatcher_close_refused == .Busy &&
		rep.dispatcher_destroy_refused == .Busy &&
		rep.stream_destroy_refused == .Busy &&
		rep.chan_destroy_refused == .Busy &&
		rep.dispatcher_close_err == .None &&
		rep.dispatcher_destroy_err == .None &&
		rep.stream_destroy_err == .None &&
		rep.chan_destroy_err == .None &&
		rep.post_after_destroy_err == .Closed
}

main :: proc() {
	if !run_demo() {
		fmt.eprintln("asset_workflow failed")
		os.exit(1)
	}
}
