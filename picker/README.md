# File and folder picker

Use `picker.view` for a standalone dialog or `picker.card_view` inside a modal you already own. Both use the same `Picker`, so switching the layout leaves the listing code alone.

## Open a dialog

Keep a `picker.Picker` in your model. Call `picker.init(&p, id)` once with a nonzero ID, then `picker.open(&p, path, .Open_File, on_result = picked)` when the user clicks Open.

Build `picker.view(root, &p, th, return_focus = button_id)` every frame, including the frame after dismissal. That's when focus returns to the button. Pass `title` to change the heading and `list_height` to change the default 260-pixel list. Zero fills a bounded container.

Give `picked` the signature `proc(user: rawptr, result: picker.Result)`. The picker closes before calling it, so the callback can open another dialog. Copy `result.path` before returning if you need it later. The path uses the temporary allocator. Escape and Cancel return `accepted = false`.

Call `picker.destroy(&p)` when the model goes away. Closing cancels any pending listing and frees the copies of your filter and shortcuts.

## What Choose returns

| Mode | Selection |
| --- | --- |
| `.Directory` | The folder in **Path** |
| `.Open_File` | A listed file that matches the filter. Editing **File name** clears the row selection. |
| `.Save_File` | The typed name joined to the current folder, or the highlighted file if the name is blank |

Filters match suffixes without regard to case. Folders stay visible. Press Enter in **Path** to visit a directory, Down to move into its list, or Enter in **File name** to confirm. During a scan, Choose is disabled and Enter has no effect.

## Directory listings

The default `os_lister` reads the directory before `start` returns. Its `poll` call collects the result immediately. It puts folders first, follows directory symlinks and sorts names case-insensitively. Listings stop at 4,096 entries. To show dotfiles, set `p.lister.show_hidden = true` after initialization.

Use `os_places(allocator)` for shortcuts to Home, Downloads, Desktop and the system root. When Home can't be resolved, only the root remains. The caller owns the returned paths.

### Background scans

For slow disks or virtual filesystems, pass a custom `Lister` to `init`. Have `start` queue the scan on a worker and return a token right away. When the scan finishes, [wake the UI thread](https://github.com/hectormiguel1/bifrost/tree/main/desktop#requesting-a-frame) so the next frame polls the result. [Weave](https://github.com/hectormiguel1/weave) can run the job.

- `start(user, dir, allocator, show_hidden)` starts the scan and returns a token. Allocate jobs and result data with the supplied allocator.
- `poll(user, token)` reports whether the scan has finished. On completion, ownership of the `List_Result` passes to the picker.
- `cancel(user, token)` stops a pending scan when the user changes folders or closes the dialog.
