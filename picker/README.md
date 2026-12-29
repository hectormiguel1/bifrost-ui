# File and folder picker

Use `picker.view` for a dialog or `picker.card_view` inside a modal. Both use the same `Picker` and listing code.

The picker UI works in native and JavaScript builds. Native builds default to `os_lister` and provide `os_places`. In browser builds, `os_lister` is empty and `os_places` returns no shortcuts. Supply a `Lister` backed by your virtual or remote files in web builds. The [Files gallery](../examples/gallery/files.odin) demonstrates an in-memory project.

![File picker showing project folders, a Places sidebar and file sizes.](../docs/files.png)

Try the **Files** page in the [widget gallery](../README.md#widget-gallery) to switch between opening a file, choosing a folder and saving a file.

## Open a dialog

Keep a `picker.Picker` in your model at a stable address for as long as it is in use. Call `picker.init(&p, id)` once with a nonzero, UI-unique ID, then call `picker.open(&p, path, .Open_File, on_result = picked)` when the user clicks Open. `open` copies filter and shortcut strings into the picker allocator. Call it again to start a new selection.

Build `picker.view(root, &p, th, return_focus = button_id)` every frame, including after dismissal, to return focus to the button. Pass `title` to change the heading. The list height adapts from 120 to 260 pixels by default. Set `list_height` to override it. Zero fills a bounded container.

`picked` has the signature `proc(user: rawptr, result: picker.Result)`. The picker closes before the callback runs, so it can open another dialog. Copy `result.path` before returning if you need it later because it uses the temporary allocator. Escape, Cancel, and dismissal of the dialog return `accepted = false`. Keep the picker model and callback `user` data alive through the callback.

Call `picker.destroy(&p)` when the model goes away. `close` cancels a pending listing and retires picker-owned state. Normal view building releases retired allocations on a later frame. `destroy` releases all remaining state. If you use a background lister, destroy the picker before stopping and joining its worker.

## What the picker returns

| Mode | Selection |
| --- | --- |
| `.Directory` | The folder in **Path** |
| `.Open_File` | A listed file matching the filter. Editing **File name** clears row selection. |
| `.Save_File` | The typed name joined to the current folder, or the highlighted file when the name is blank |

Directory mode shows folders only. Filters match suffixes without case sensitivity. Folders stay visible, and an empty filter shows every file.

Open stays disabled until the user selects a file or types the name of a matching file. Save rejects empty names, `.` and `..`, illegal characters, trailing dots or spaces, and names that match a listed folder. On Windows it also rejects reserved device names. Your application decides whether to overwrite an existing file.

## Browse, search and sort

Click Name or Size to sort. Click the same heading again to reverse the order. Folders stay first and the selection follows the file. Search and name sorting ignore differences in ASCII letter case.

Back and Forward revisit folders. Up opens the parent of the current folder, even while you're editing Path. Hidden toggles dotfiles and rereads the folder.

| Keys | Action |
| --- | --- |
| Ctrl or Super + L | Focus Path |
| Ctrl or Super + F | Focus Search |
| Ctrl or Super + H | Show or hide dotfiles |
| Backspace in the file list | Visit the parent |
| Alt + Left or Right | Walk history |
| Alt + Up | Visit the parent |
| F5 | Refresh |
| Enter in Path | Open the typed folder when no scan is pending |
| Down in Path, or Down or Enter in Search | Move to the list |
| Up or Down | Move row selection |
| Enter in File name | Confirm |
| Escape in focused Search | Clear the query, or cancel if it's already empty |
| Escape elsewhere | Cancel the dialog |

## Directory listings

### Native filesystems

The default `os_lister` reads the directory before `start` returns. Its `poll` collects the result immediately. Both bundled listers follow directory symlinks and return up to 4,096 entries. A banner appears when more entries exist. Set `p.lister.show_hidden = true` after initialization to show dotfiles.

Use `os_places(allocator)` for shortcuts to Home, Downloads, Desktop and the system root. If Home cannot be resolved, only the root remains. The caller owns the returned paths.

If a folder cannot be read, click Retry or press F5. You can navigate away during a scan. The picker disables confirmation while loading and after a failed scan.

### Background scans

On native hosts with slow disks, use the bundled background lister. `background_init` starts a worker thread, and `background_lister` wraps it for `picker.init`. `background_destroy` stops and joins the thread.

Give `picker.init` a thread-safe allocator because the worker uses it for result data. Pass `open` an absolute folder path with the bundled background lister to avoid host path resolution and `stat` calls on the UI thread. Relative paths may still trigger that lookup. Resolve any initial file name yourself before opening. Direct paths are treated as folders and do not prefill a file name.

The worker calls your wake procedure when a result is ready. Request a frame on the UI thread so the picker can poll it. Keep the `Picker` and `Background_Lister` at fixed addresses after initialization.

```odin
App :: struct { p: picker.Picker, bg: picker.Background_Lister }

// App lives at a fixed address. wake_ui wakes the UI thread. safe_alloc is thread safe.
ok := picker.background_init(&app.bg, wake_ui)
lister := picker.os_lister
if ok do lister = picker.background_lister(&app.bg)
picker.init(&app.p, 7, lister, safe_alloc)
picker.open(&app.p, absolute_folder_path, .Open_File)
// on shutdown
picker.destroy(&app.p)
picker.background_destroy(&app.bg)
```

Destroy the picker before the background lister on shutdown. That leaves no pending scan owned by the picker while the worker joins.

### Custom listers

Implement `Lister` to list from another source. [Weave](https://github.com/hectormiguel1/weave) can run the job. Wake the UI thread when a scan finishes so the next frame polls the result.

For virtual folders, pass `direct_path = true` to `picker.open`. The picker sends the starting folder straight to your lister. It skips the local filesystem lookup and leaves the filename blank. The lister must validate the path and return failures through `List_Result`. Set `truncated` to warn about an incomplete listing. The [gallery browser](../examples/gallery/files.odin) uses this option to open its sample project.

* `start(user, dir, allocator, show_hidden)` starts a scan and returns a token. Allocate jobs and results with the supplied allocator.
* `poll(user, token)` reports completion. When done, ownership of the `List_Result` passes to the picker.
* `cancel(user, token)` tells the lister to discard the request when the user changes folders or closes the dialog. The background worker can finish an in-progress disk read. It frees obsolete results without publishing them.
