# Picker

Reusable file and directory picker widgets for [Bifröst UI](../README.md). The package imports only `bifrost-ui`, [Bifröst](https://github.com/hectormiguel1/bifrost) (`bifrost:.`) and Odin's `base:` and `core:` libraries.

## Lifecycle

Call `init`, then `open` when the user needs to choose a path. Build `view` each frame for a full dialog, or `card_view` inside a modal owned by your application. Both poll for completed directory listings. Pass `return_focus` to either view procedure to restore keyboard focus to the trigger after dismissal. Call `destroy` when the picker is no longer needed.

Set `title` on either view to name the operation. The list defaults to 260 pixels. Set `list_height = 0` to fill a bounded container, or supply a positive height.

Press Enter in **Path** to navigate or Down to focus the first available row. While a listing is pending, Enter and Choose cannot confirm a selection. The picker ignores callbacks from an earlier directory listing. In **File name**, typing clears the previous row selection and Enter confirms the filename. Open mode requires a file in the current listing that matches the active filter.

## Listing backends

`Lister.start` receives the picker allocator and the lister's `show_hidden` flag. A lister must allocate jobs, entries, names, paths and errors with that allocator. `poll` transfers ownership of `List_Result` to the picker.

The built-in `os_lister` reads directories synchronously during `start` and returns the result on the next `poll`. Set `os_lister.show_hidden = true` to include dotfiles. It caps listings at 4,096 entries, sorts directories first and follows directory symlinks. For very large folders or virtual filesystems, implement `Lister` to run scans off the UI thread, for example on a [Weave](https://github.com/hectormiguel1/weave) worker.

`os_places(allocator)` returns Home, Downloads and Desktop when available, plus the system root. Every returned path is allocated with `allocator`.

## Modes and ownership

- `Mode.Directory` lists only folders.
- `Mode.Open_File` requires an existing listed file and resolves through that entry's owned path.
- `Mode.Save_File` accepts a valid typed filename and gives the edited name priority over a highlighted row. Directories stay visible in file modes.

The picker clones supplied shortcuts and file suffix filters on `open` and frees them on `close`. `Picker.on_result` receives an accepted path or a rejected result after Escape or Cancel; copy `Result.path` inside the callback if you keep it beyond the call. Replaced listings and paths stay alive until the next view build so the finished Bifröst tree can finish input dispatch cleanly.

## Tests

```sh
odin test picker -collection:bifrost=vendor/bifrost -vet -strict-style \
  -define:ODIN_TEST_TRACK_MEMORY=true -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true
```
