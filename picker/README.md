# Picker

Reusable file and directory picker widgets for [Bifröst UI](../README.md). The package imports `bifrost-ui`, [Bifröst](https://github.com/hectormiguel1/bifrost) (`bifrost:.` and `bifrost:edit`) and Odin's `base:` and `core:` libraries.

## Lifecycle

`init` stores the picker id, lister and allocator. The id must be nonzero. `open` starts a listing at a path. Build `view` each frame for a full dialog, or `card_view` inside a modal your application owns. Both views call `poll`. If a background listing completes while the window is idle, arrange for the UI thread to request a frame. Pass `return_focus` to either view to restore focus to the trigger after dismissal. `close` cancels a pending listing and frees the options that `open` cloned. `destroy` frees everything.

`title` names the operation. Both views default to "Choose a location". `card_view` also uses that default when `title` is empty. `list_height` defaults to 260 pixels. Pass 0 to fill a bounded container.

## Pending listings and rows

Press Enter in **Path** to open the typed directory. Up, breadcrumbs, shortcuts and folder activation also start a new listing. While the picker shows "Loading folder", Choose is disabled and Enter in either field is ignored. Once rows are available, press Down in **Path** to focus the list and select its first row.

Each navigation clears the selection and removes the previous rows. A generation number prevents queued callbacks from activating or rendering rows from an earlier directory.

Replaced rows and paths stay alive until the next view build, because Bifröst may still dispatch input that refers to them. `destroy` frees the rest.

## Listing backends

A `Lister` has three procedures. `start(user, dir, allocator, show_hidden)` returns a token. `poll(user, token)` returns a `List_Result` and whether the listing is done. `cancel(user, token)` stops a listing the picker no longer needs, which happens when a newer request replaces it and when the picker closes. A lister allocates jobs, entries, names, paths and errors with the allocator passed to `start`. `poll` transfers ownership of the `List_Result` to the picker.

`os_lister` reads the directory inside `start` and returns the result on the next `poll`. It skips dotfiles unless `show_hidden` is set on the picker's lister, for example `p.lister.show_hidden = true` after `init`. It caps a listing at 4,096 entries and shows "Some entries were hidden" when it hits the cap. It sorts folders first, then names case-insensitively, and treats a symlink to a folder as a folder. For large folders or virtual filesystems, implement `Lister` so scans run off the UI thread, for example on a [Weave](https://github.com/hectormiguel1/weave) worker.

`os_places(allocator)` returns Home, Downloads and Desktop, then the system root. Downloads and Desktop appear only when Home resolves. Every returned path is allocated with `allocator`.

## Modes and selection

- `Mode.Directory` lists only folders. Choose returns the path in **Path**.
- `Mode.Open_File` returns a listed file that matches the filter. The highlighted row wins. Otherwise a typed name that matches a listed file wins. Anything else shows an error. The result uses that entry's path.
- `Mode.Save_File` returns the typed name joined to the folder in **Path**. A typed name wins over the highlighted row unless the name is blank or matches that row. Invalid names show an error.

Folders stay visible in file modes. The filter matches file suffixes case-insensitively. In **File name**, typing, Backspace, Delete, cut and paste clear the row selection, and Enter confirms the name.

## Results and ownership

`open` clones `filter` and `shortcuts`, and `close` frees the clones. `on_result` receives an accepted path, or `{accepted = false}` after Escape or Cancel. The picker closes before it calls `on_result`, so the callback may call `open` again. The accepted path uses the temp allocator, so copy `Result.path` if it must outlive the callback.

## Tests

Run this command from the Bifröst UI repository root.

```sh
odin test picker -collection:bifrost=vendor/bifrost -vet -strict-style \
  -define:ODIN_TEST_TRACK_MEMORY=true -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true
```
