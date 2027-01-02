#+test
#+build !js
package asset_workflow

import "../../core"
import bf "shared:bifrost"
import "shared:bifrost/edit"
import "shared:bifrost/input"
import "core:sync"
import "core:testing"
import "core:thread"
import ui "../.."
import w "shared:weave"

click_id :: proc(gui: ^bf.UI, id: u64) {
	idx, ok := gui.indices[id]
	assert(ok, "missing click target")
	r := bf.bounds({gui, idx})
	x, y := r.x + r.w / 2, r.y + r.h / 2
	assert(bf.hit_test(gui, x, y) == id, "unexpected click target")
	for kind in ([]input.Kind{.Move, .Down, .Up}) {
		bf.dispatch(gui, {kind = kind, x = x, y = y, button = .Primary})
	}
}

type_text :: proc(gui: ^bf.UI, text: string) {
	for r in text do bf.dispatch(gui, {kind = .Text, codepoint = r})
}

shown :: proc(gui: ^bf.UI, text: string) -> bool {
	for item in gui.items {
		if item.value == text do return true
	}
	return false
}

has_quad_color :: proc(gui: ^bf.UI, color: bf.Color) -> bool {
	for q in gui.quads {
		if q.color == color && q.bounds.h == 72 do return true
	}
	return false
}

tile_id :: proc(index: int) -> u64 {
	return bf.sub(ID_GRID, core.Part.Item, u64(index))
}

@(test)
asset_workflow_browse_filter_supersede_inspect_error_remove_and_shutdown :: proc(t: ^testing.T) {
	app: Workflow_App
	gate_a, gate_c, gate_r: Load_Gate
	if !testing.expect(t, app_init(&app) == .None) do return
	defer {
		if app.ui_ready do _ = app_shutdown(&app)
		gate_destroy(&gate_a)
		gate_destroy(&gate_c)
		gate_destroy(&gate_r)
	}
	render_frame(&app)

	// Browse and filter through the UI search bar.
	testing.expect(t, shown(&app.gui, "hero_tex") && shown(&app.gui, "moss_mat"))
	click_id(&app.gui, ID_SEARCH)
	type_text(&app.gui, "moss")
	render_frame(&app)
	testing.expect(t, len(app.model.visible_ids) == 1 && app.model.visible_ids[0] == 2)
	testing.expect(t, shown(&app.gui, "moss_mat") && !shown(&app.gui, "hero_tex"))

	// Clear filter by editing the UI search bar.
	edit.select_all(&app.model.search_edit)
	bf.dispatch(&app.gui, {kind = .Key_Down, key = .Backspace})
	render_frame(&app)
	testing.expect_value(t, len(app.model.visible_ids), 4)

	// Select A via asset_grid tile click while holding A at its cooperative gate.
	testing.expect_value(t, gate_init(&gate_a), w.Error.None)
	app.next_gate = &gate_a
	click_id(&app.gui, tile_id(0))
	testing.expect(t, sync.sema_wait_with_timeout(&gate_a.entered, TIMEOUT))
	testing.expect(t, pump_until(&app, proc(a: ^Workflow_App) -> bool { return a.model.progress >= 0.5 }))
	render_frame(&app)
	testing.expect(t, app.model.selected_id == 1 && app.model.loading && app.model.progress == 0.5)
	testing.expect(t, shown(&app.gui, "Loading #1 (1/2)"))

	// Selecting B supersedes A: A cancels cooperatively and B owns state and CPU preview quads.
	click_id(&app.gui, tile_id(1))
	testing.expect(t, pump_until(&app, proc(a: ^Workflow_App) -> bool {
		return !a.model.loading && a.model.loaded_id == 2 && a.model.cancelled_events >= 1
	}))
	render_frame(&app)
	testing.expect(t, app.model.selected_id == 2 && app.model.loaded_id == 2 && app.model.has_preview)
	testing.expect(t, app.model.progress == 1.0 && app.model.last_error == .None)
	testing.expect(t, has_quad_color(&app.gui, bf.rgb(0x22c55e)), "CPU UI preview renders asset B tint")
	testing.expect(t, !has_quad_color(&app.gui, bf.rgb(0x3b82f6)), "Asset A preview never overwrote B")

	// Late stale progress/completion for A is dropped.
	stale_ev := Progress_Event{asset_id = 1, gen = 1, step = 2, total = 2}
	on_progress(&app, stale_ev)
	on_loaded(Load_Capture{&app, 1, 1}, Load_Result{asset_id = 1}, .None)
	testing.expect(t, app.model.loaded_id == 2 && app.model.stale_dropped >= 2)

	// Inspector edit: Discard reverts, Apply commits on owner thread.
	click_id(&app.gui, ID_NOTE)
	edit.select_all(&app.model.note_edit)
	type_text(&app.gui, "dry")
	render_frame(&app)
	click_id(&app.gui, ID_INSPECTOR_DISCARD)
	render_frame(&app)
	testing.expect_value(t, edit.value(&app.model.note_edit), "damp")

	click_id(&app.gui, ID_NOTE)
	edit.select_all(&app.model.note_edit)
	type_text(&app.gui, "wet")
	render_frame(&app)
	click_id(&app.gui, ID_INSPECTOR_APPLY)
	render_frame(&app)
	if !testing.expect(t, selected_asset(&app.model) != nil) do return
	testing.expect_value(t, selected_asset(&app.model).note, "wet")

	// Error path: broken_mesh returns .IO and clears preview.
	click_id(&app.gui, tile_id(2))
	testing.expect(t, pump_until(&app, proc(a: ^Workflow_App) -> bool {
		return !a.model.loading && a.model.last_error == .IO
	}))
	render_frame(&app)
	testing.expect(t, !app.model.has_preview && shown(&app.gui, "Load failed: IO"))

	// Cancel button path on a gated load.
	testing.expect_value(t, gate_init(&gate_c), w.Error.None)
	app.next_gate = &gate_c
	click_id(&app.gui, tile_id(3))
	testing.expect(t, sync.sema_wait_with_timeout(&gate_c.entered, TIMEOUT))
	render_frame(&app)
	click_id(&app.gui, ID_CANCEL)
	testing.expect(t, pump_until(&app, proc(a: ^Workflow_App) -> bool {
		return a.model.cancelled_events >= 2
	}))

	// Safe removal while a load is in flight: late completion for removed asset is dropped.
	testing.expect_value(t, gate_init(&gate_r), w.Error.None)
	app.next_gate = &gate_r
	click_id(&app.gui, tile_id(0))
	testing.expect(t, sync.sema_wait_with_timeout(&gate_r.entered, TIMEOUT))
	render_frame(&app)
	click_id(&app.gui, ID_REMOVE)
	render_frame(&app)
	testing.expect(t, app.model.selected_id == 0 && !app.model.has_preview && is_removed(&app.model, 1))
	testing.expect(t, pump_until(&app, proc(a: ^Workflow_App) -> bool {
		return a.model.removed_dropped >= 1
	}))
	on_progress(&app, Progress_Event{asset_id = 1, gen = 99, step = 1, total = 2})
	testing.expect(t, app.model.selected_id == 0 && app.model.removed_dropped >= 2)

	// Wrong-thread dispatcher pump is refused.
	Pump_Probe :: struct {
		d:   ^w.Dispatcher,
		err: w.Error,
	}
	probe := Pump_Probe{d = &app.backend.dispatcher}
	pt := thread.create_and_start_with_data(&probe, proc(data: rawptr) {
		p := cast(^Pump_Probe)data
		_, p.err = w.dispatcher_pump(p.d, 1)
	}, context)
	thread.join(pt)
	thread.destroy(pt)
	testing.expect_value(t, probe.err, w.Error.Invalid)

	// Owner-thread Bifröst update queue: cross-thread post queues without mutating model.
	Update_Probe :: struct {
		target: bf.Target(Workflow_Model),
		result: bf.Update_Result,
	}
	up := Update_Probe{target = app.model.widget.target}
	before_muts := app.model.owner_mutations
	ut := thread.create_and_start_with_data(&up, proc(data: rawptr) {
		p := cast(^Update_Probe)data
		p.result = bf.set_state(p.target, 7, proc(m: ^Workflow_Model, _: int) {
			record_owner(m)
		})
	}, context)
	thread.join(ut)
	thread.destroy(ut)
	testing.expect_value(t, up.result, bf.Update_Result.Queued)
	testing.expect(t, bf.pending_updates(&app.gui))
	testing.expect_value(t, app.model.owner_mutations, before_muts)
	bf.flush_updates(&app.gui)
	testing.expect(t, !bf.pending_updates(&app.gui))
	testing.expect_value(t, app.model.owner_mutations, before_muts + 1)
	testing.expect_value(t, app.model.off_owner_mutations, 0)

	// Explicit cleanup refusals and clean shutdown.
	rep := app_shutdown(&app)
	testing.expect_value(t, rep.dispatcher_close_refused, w.Error.Busy)
	testing.expect_value(t, rep.dispatcher_destroy_refused, w.Error.Busy)
	testing.expect_value(t, rep.stream_destroy_refused, w.Error.Busy)
	testing.expect_value(t, rep.chan_destroy_refused, w.Error.Busy)
	testing.expect_value(t, rep.runner_err, w.Error.None)
	testing.expect_value(t, rep.dispatcher_close_err, w.Error.None)
	testing.expect_value(t, rep.dispatcher_destroy_err, w.Error.None)
	testing.expect_value(t, rep.stream_destroy_err, w.Error.None)
	testing.expect_value(t, rep.chan_destroy_err, w.Error.None)
	testing.expect_value(t, rep.post_after_destroy_err, w.Error.Closed)
}

@(test)
asset_workflow_full_command_channel_refuses_without_mutating_state :: proc(t: ^testing.T) {
	app: Workflow_App
	gate: Load_Gate
	app.th = ui.dark_theme()
	if !testing.expect(t, bf.init(&app.gui)) do return
	app.ui_ready = true
	m := &app.model
	m.widget = bf.stateful(Workflow_Model)
	m.owner_thread = sync.current_thread_id()
	m.selected_id = 1
	m.active_gen = 7
	m.loading = true
	m.progress = 0.5
	set_status(m, "Loading #1 (1/2)")
	append(&m.assets,
		Asset{id = 1, name = "hero_tex", tag = "texture", note = "albedo", tint = bf.rgb(0x3b82f6)},
		Asset{id = 2, name = "gone", tag = "mesh", note = "old", removed = true},
		Asset{id = 3, name = "other"},
	)

	ch, err := w.chan_make(Cmd, 1)
	if !testing.expect_value(t, err, w.Error.None) {
		app_destroy(&app)
		return
	}
	app.backend.commands = ch
	defer {
		_ = w.close_channel(&app.backend.commands)
		_ = w.chan_destroy(&app.backend.commands)
		app_destroy(&app)
	}
	testing.expect_value(t, w.chan_try_send(&app.backend.commands, Cmd{kind = .Cancel, gen = 99}), w.Error.None)
	app.next_gate = &gate
	render_frame(&app)

	// Invalid and removed selections are rejected before touching the full channel.
	testing.expect_value(t, select_asset(&app, 2), w.Error.Invalid)
	testing.expect_value(t, select_asset(&app, 999), w.Error.Invalid)
	m.selected_id = 2
	testing.expect_value(t, remove_selected(&app), w.Error.Invalid)
	m.selected_id = 999
	testing.expect_value(t, remove_selected(&app), w.Error.Invalid)
	m.selected_id = 1

	// Full channel refuses select/cancel/remove via UI clicks and keeps state and next_gate intact.
	click_id(&app.gui, tile_id(1))
	render_frame(&app)
	testing.expect(t, len(m.visible_selected) == 2 && m.visible_selected[0] && !m.visible_selected[1])
	testing.expect_value(t, m.status, "Select refused: Busy")
	testing.expect(t, app.next_gate == &gate)
	testing.expect(t, m.selected_id == 1 && m.active_gen == 7 && m.loading && m.progress == 0.5 && !m.assets[0].removed)

	click_id(&app.gui, ID_CANCEL)
	testing.expect_value(t, m.status, "Cancel refused: Busy")
	testing.expect(t, m.selected_id == 1 && m.active_gen == 7 && m.loading && m.progress == 0.5 && !m.assets[0].removed)

	click_id(&app.gui, ID_REMOVE)
	testing.expect_value(t, m.status, "Remove refused: Busy")
	testing.expect(t, m.selected_id == 1 && m.active_gen == 7 && m.loading && m.progress == 0.5 && !m.assets[0].removed)

	// Sentinel remains queued; once drained, admitted clicks commit and enqueue generation-specific commands.
	cmd, recv_err := w.chan_try_recv(&app.backend.commands)
	testing.expect_value(t, recv_err, w.Error.None)
	testing.expect(t, cmd.kind == .Cancel && cmd.gen == 99)

	click_id(&app.gui, tile_id(0))
	testing.expect(t, app.next_gate == nil)
	testing.expect(t, m.selected_id == 1 && m.active_gen == 8 && m.loading && m.progress == 0)
	cmd, recv_err = w.chan_try_recv(&app.backend.commands)
	testing.expect_value(t, recv_err, w.Error.None)
	testing.expect(t, cmd.kind == .Select && cmd.asset_id == 1 && cmd.gen == 8 && cmd.gate == &gate)

	click_id(&app.gui, ID_CANCEL)
	testing.expect(t, !m.loading && m.progress == 0 && m.status == "Cancel requested")
	cmd, recv_err = w.chan_try_recv(&app.backend.commands)
	testing.expect_value(t, recv_err, w.Error.None)
	testing.expect(t, cmd.kind == .Cancel && cmd.gen == 8)

	click_id(&app.gui, ID_REMOVE)
	testing.expect(t, m.selected_id == 0 && m.active_gen == 9 && is_removed(m, 1) && m.status == "Removed")
	cmd, recv_err = w.chan_try_recv(&app.backend.commands)
	testing.expect_value(t, recv_err, w.Error.None)
	testing.expect(t, cmd.kind == .Cancel && cmd.gen == 8)
}
