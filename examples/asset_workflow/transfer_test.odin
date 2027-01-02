#+test
#+build !js
package asset_workflow

@(require) import bf "shared:bifrost"
@(require) import "core:testing"
@(require) import w "shared:weave"

// Requires sibling checkouts with both owned APIs.
when #config(WORKFLOW_OWNED, false) {
	Transfer :: struct {
		queue:    w.Dispatcher,
		target:   bf.Target(Workflow_Model),
		bytes:    [8]byte,
		releases: int,
		applied, stale, discarded: int,
	}

	Payload :: struct {
		probe: ^Transfer,
		blob:  w.Blob,
	}

	transfer_apply :: proc(m: ^Workflow_Model, p: Payload, disp: bf.Update_Disposition) {
		if disp == .Applied {
			p.probe.applied += 1
			m.loaded_id = Asset_ID(9001)
		} else if disp == .Stale {
			p.probe.stale += 1
		}
		w.blob_release(p.blob)
	}

	transfer_deliver :: proc(p: ^Transfer, v: w.Blob, err: w.Error) {
		if err != .None {
			w.blob_release(v)
			return
		}
		result := bf.set_state_owned(p.target, Payload{p, v}, transfer_apply)
		if result == .Full || result == .Failed do w.blob_release(v)
	}

	transfer_discard :: proc(p: ^Transfer, v: w.Blob, _: w.Error) {
		p.discarded += 1
		w.blob_release(v)
	}

	transfer_publish :: proc(p: ^Transfer) -> w.Error {
		b := w.blob_adopt(w.Byte_Lease{bytes = p.bytes[:], user = p, release = proc(user: rawptr, _: []byte) {
			(cast(^Transfer)user).releases += 1
		}}) or_return
		f := w.ready_future(b)
		if f.failed {
			w.blob_release(b)
			_, err := w.await(f)
			return err
		}
		if err := w.then_on_owned(f, &p.queue, p, transfer_deliver, transfer_discard); err != .None {
			v, _ := w.await(f)
			w.blob_release(v)
			return err
		}
		return .None
	}

	@(test)
	workflow_owned_transfer_releases_once :: proc(t: ^testing.T) {
		gui: bf.UI
		if !testing.expect(t, bf.init(&gui)) do return
		defer bf.destroy(&gui)
		model := Workflow_Model{widget = bf.stateful(Workflow_Model)}
		root := bf.begin(&gui, VIEW_W, VIEW_H)
		bf.mount(root, &model, proc(parent: bf.Element, _: ^Workflow_Model) {
			bf.label(parent, "transfer")
		})
		bf.finish(&gui)

		p := Transfer{target = model.widget.target}
		if !testing.expect_value(t, w.dispatcher_init(&p.queue, 1), w.Error.None) do return
		testing.expect_value(t, w.dispatcher_attach(&p.queue), w.Error.None)
		for step in 0 ..< 3 {
			testing.expect_value(t, w.run_with_data(transfer_publish, &p, {workers = 1, max_tasks = 8}), w.Error.None)
			if step == 1 {
				// Unmount after publication, before the host pumps the pending result.
				bf.begin(&gui, VIEW_W, VIEW_H)
				bf.finish(&gui)
			}
			if step == 2 {
				testing.expect_value(t, w.dispatcher_close(&p.queue, true), w.Error.None)
			} else {
				ran, err := w.dispatcher_pump(&p.queue, 1)
				testing.expect_value(t, err, w.Error.None)
				testing.expect_value(t, ran, 1)
			}
			testing.expect_value(t, p.releases, step + 1)
			testing.expect_value(t, p.applied, 1)
			testing.expect_value(t, model.loaded_id, Asset_ID(9001))
		}
		testing.expect_value(t, p.stale, 1)
		testing.expect_value(t, p.discarded, 1)
		testing.expect_value(t, w.dispatcher_destroy(&p.queue), w.Error.None)
	}
}
