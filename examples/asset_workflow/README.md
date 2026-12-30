# Asset workflow

The [example](main.odin) drives a headless Bifröst UI tree with a Weave backend. It uses a CPU-painted preview. See [release checks](../../tools/release-evidence.md#three-repository-workflow) for the pinned build and the opt-in owned transfer test.

## Who owns a selection

Keep `Workflow_App` at a stable address until shutdown returns. The host thread owns the UI and model. The backend receives a copy of each command. An optional test gate stays borrowed until the child finishes. Never release a gate just because a new selection superseded it.

A filtered row identifies an asset through `visible_ids`. Selecting the same asset twice creates two request generations. Keep the asset ID, request generation and mounted widget target separate. Removing the asset makes the old ID ineligible. Unmounting the widget makes the target stale even if an application later reuses its address.

| Message | Admission and delivery | Failure handling |
| --- | --- | --- |
| Select, cancel, remove | A 16-slot channel accepts commands in order. Removal changes the local record and requests cancellation of the old generation. | A full channel returns `.Busy`. Keep the previous selection and load state until admission succeeds. |
| Progress | A 16-event stream delivers up to eight events per dispatcher item. Each emit has a five-second deadline. | Ignore removed assets and older requests. A late progress event cannot reopen a finished load. |
| Completion | The 32-slot dispatcher reserves a slot before `then_on` consumes the future. The host applies the result during a pump. | The generation check protects the newer preview. The backend records coordinator failures for shutdown. |
| Owned result | The [transfer test](transfer_test.odin) uses a separate one-slot dispatcher. Each Blob has a release counter. | After admission, either delivery or discard owns cleanup. A stale widget releases the Blob without writing the model. |

A cancellation request can race completion. Treat the terminal outcome as authoritative. Never infer that the worker has stopped from the button state.

## Shutdown

Close command admission first. The backend cancels the active coordinator, joins outstanding work and closes progress. The host joins the backend, pumps remaining items until the dispatcher can close, then destroys the queues and UI. Keep callbacks and borrowed state alive throughout.

The [workflow test](main_test.odin) holds a load behind a gate, selects another asset, edits a note, injects an I/O error, cancels work and removes an asset. It checks refusal of premature cleanup and the final shutdown results. The example uses bounded waits for its test gates and progress sends. A provider that can block indefinitely needs its own shutdown policy. A fixed number of queue slots alone cannot bound the memory used by arbitrary file payloads.
