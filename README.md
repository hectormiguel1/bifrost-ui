# Bifröst UI

Bifröst UI is a set of Odin controls for [Bifröst](https://github.com/hectormiguel1/bifrost/tree/next). Use it to build a settings panel, browse a large table or put an inspector beside a live 3D scene.

[Quick start](#quick-start) · [Widgets](#widgets) · [Editor views](#reusable-editor-views) · [Caching](#what-gets-cached) · [Text and input](#text-and-input) · [Animation](#animation-and-timers) · [File picker](picker/README.md) · [3D viewport](viewport/README.md) · [Changelog](CHANGELOG.md)

**[Try the interactive gallery in your browser](https://hectormiguel1.github.io/bifrost-ui/)** · [Docs](https://hectormiguel1.github.io/bifrost-ui/docs.html) · [Architecture](https://hectormiguel1.github.io/bifrost-ui/architecture.html) · [Usage](https://hectormiguel1.github.io/bifrost-ui/usage.html) · [API](https://hectormiguel1.github.io/bifrost-ui/api.html) · [Wiki](https://hectormiguel1.github.io/bifrost-ui/wiki.html) · [Gallery source](examples/gallery/) · [Bifröst engine playground](https://hectormiguel1.github.io/bifrost/)

[![A project tree and a tree table sharing the same selection in the Bifröst UI gallery.](docs/trees.png)](https://hectormiguel1.github.io/bifrost-ui/)

## Widget gallery

The browser and desktop apps share all 12 gallery pages. Try expanding a folder, editing a table cell or dragging a clip along the timeline. The browser runs the Odin widgets in WebAssembly and draws them with Bifröst's WebGPU renderer. When WebGPU is unavailable, the gallery uses WebGL 2.

| [File picker](docs/files.png) | [Controls](docs/controls.png) | [Asset browser](docs/assets.png) |
| --- | --- | --- |
| [![Places, project files and sizes](docs/files.png)](docs/files.png) | [![Buttons, switches and a color picker](docs/controls.png)](docs/controls.png) | [![Thumbnail grid, image preview and layers](docs/assets.png)](docs/assets.png) |

### Desktop

Use the [pinned Odin SDK](odin-version.txt) and clone with `--recurse-submodules`. In an existing checkout, run `git submodule update --init --recursive` first.

The [desktop gallery](examples/gallery/desktop.odin) uses SDL3 and Vulkan. On macOS, this executable needs MoltenVK. The [browser gallery](https://hectormiguel1.github.io/bifrost-ui/) needs no desktop dependencies.

Run these commands from the repository root.

```sh
mkdir -p build/tmp
export TMPDIR="$PWD/build/tmp" TMP="$PWD/build/tmp" TEMP="$PWD/build/tmp"
odin build examples/gallery -collection:shared=vendor -out:build/widget-gallery
build/widget-gallery
```

Pick a page in the sidebar, switch themes at the bottom or press F11 for fullscreen. In **Trees**, fold a folder in one view and watch the other follow. **Files** uses a sample project so you can try opening and saving files without changing anything on disk.

Run `build/widget-gallery --capture build/shots` to save a 1440 × 900 PNG of each page in both themes. Capture uses an offscreen Vulkan target and needs no desktop window.

### WebAssembly

Run `tools/web.sh check` to check the browser target or `tools/web.sh build` to regenerate the [GitHub Pages site](docs/index.html) with the pinned SDK. Run `node tools/test-web.mjs` to check the module, sidebar navigation, theme switch and editor paste/undo. GitHub Pages publishes the checked-in `docs/` directory on `next`. Regenerate and commit the browser assets when the views or renderer change.

For release checks, initialize submodules in a clean checkout, build the site, run the smoke test and check `git diff --exit-code -- docs`. Serve the repository root over localhost and open [the browser input test](tools/test-browser.html). It dispatches DOM events at two canvas sizes, checks widget state and forces a second run on WebGL 2. Check the reported preferred backend before counting WebGPU as tested. This test covers committed input events only. It does not exercise a native IME.

Both versions call the same [gallery view](examples/gallery/main.odin). The [browser host](examples/gallery/web_js.odin) passes pointer, keyboard and text events to Bifröst. The browser gallery accepts plain-text pastes up to 64 KiB in UTF-8. Larger pastes leave the selection unchanged. In the code editor, a multiline paste takes one undo step. The file picker uses an in-memory project. It cannot read or change files on your computer.

## Quick start

The mixer below uses Bifröst's `desktop.run` host. Install the [matching Odin SDK](odin-version.txt), SDL3 and Vulkan. On macOS this Vulkan host uses MoltenVK.

The widget packages build elements independently of the renderer. For native Metal on macOS, follow Bifröst's [experimental Metal example](https://github.com/hectormiguel1/bifrost/blob/next/docs/renderers.md#experimental-metal-on-macos). It uses a separate frame loop without MoltenVK. To reuse the mixer controls, keep your model and `view` procedure and call the view between `bf.begin` and `bf.finish` in that loop. The host must translate keyboard and text events and provide clipboard access for editing. The [3D viewport](viewport/README.md) still requires Vulkan.

Make your app a Git repository with Bifröst and Bifröst UI as submodules side by side under `vendor/`. Both packages then resolve through one `shared` collection, so your app and the widgets use the same Odin types.

```sh
mkdir mixer
cd mixer
git init
git submodule add https://github.com/hectormiguel1/bifrost.git vendor/bifrost
git submodule add --branch next https://github.com/hectormiguel1/bifrost-ui.git vendor/bifrost-ui
git -C vendor/bifrost checkout "$(git -C vendor/bifrost-ui rev-parse HEAD:vendor/bifrost)"
git add vendor/bifrost
```

The last two commands pin `vendor/bifrost` to the revision that `vendor/bifrost-ui` records. The copy inside `vendor/bifrost-ui/vendor` is for `bifrost-ui`'s own tests. Your build does not use it.

Save this as `main.odin` in the new directory.

```odin
package main

import "core:fmt"
import bf "shared:bifrost"
import "shared:bifrost/desktop"
import "shared:bifrost/edit"
import ui "shared:bifrost-ui"

App :: struct {
	using widget: bf.Widget(App),
	theme:        ui.Theme,
	name:         edit.Edit,
	volume:       f64,
	mute:         bool,
}

summary_hash :: proc(self: ^App) -> u64 {
	return bf.hash_values(self.volume, self.mute)
}

summary :: proc(parent: bf.Element, app: ^App) {
	bf.label(parent, "Muted" if app.mute else fmt.tprintf("Volume %d", int(app.volume)))
}

view :: proc(root: bf.Element, model: rawptr) {
	app := cast(^App)model
	th := app.theme
	page := ui.layers(root)
	box := ui.card(page, th, {width = 340})
	ui.text_field(box, th, bf.sub(app.id, "name"), &app.name, {label = "Name", placeholder = "Untitled"})
	ui.slider(box, th, bf.sub(app.id, "volume"), &app.volume, {range = {0, 100}, snap = 1})
	ui.animated_switch(box, th, bf.sub(app.id, "mute"), "Mute", &app.mute)
	bf.mount(box, app, summary)
}

main :: proc() {
	app := App{widget = bf.widget(summary_hash), theme = ui.dark_theme(), volume = 50}
	defer edit.destroy(&app.name)
	result := desktop.run({title = "Bifröst UI", width = 480, height = 360}, view, &app)
	if result != .SUCCESS do fmt.eprintln("Could not open the mixer", result)
}
```

Add this `ols.json` at the client root so editors resolve the same imports.

```json
{"collections": [{"name": "shared", "path": "vendor"}]}
```

Run the mixer from that directory.

```sh
mkdir -p build/tmp
export TMPDIR="$PWD/build/tmp" TMP="$PWD/build/tmp" TEMP="$PWD/build/tmp"
odin run . -out:build/mixer -collection:shared=vendor
```

Type a name, then drag the slider. The view builds the live controls on each update. Only the summary is mounted. Its hash includes volume and mute, so typing in the name field can reuse the summary. The controls keep their IDs because `bf.sub` derives them from the same `app.id` each time.

When you update the library, move the `vendor/bifrost` pin in your client to the revision that `vendor/bifrost-ui` records, then run `git submodule update --init`.

For a client-drawn title bar, set `decorations = .Client` in the window options passed to `desktop.run`. For menus anchored in window coordinates, see the manual title bar instructions in [desktop setup](https://github.com/hectormiguel1/bifrost/tree/next/desktop#client-side-decorations). To use GLFW instead of SDL3, see Bifröst's [GLFW host](https://github.com/hectormiguel1/bifrost/tree/next/desktop/glfw).

## How the packages fit

The mixer uses `bf` for input, layout and painting, `ui` for the controls and `desktop` for the window and Vulkan presentation. Your application owns the model. Use `bf.widget` with a hash when controls edit the model directly, as they do in the mixer. Use `bf.stateful` when every visible change goes through `set_state`.

To deliver results from a worker, copy the mounted widget's `target` on the UI thread. The worker passes that copy, its result and a callback to `bf.set_state`. The [two-counter example](https://github.com/hectormiguel1/bifrost/tree/next/examples/updates) shows how to [wake the desktop loop](https://github.com/hectormiguel1/bifrost/tree/next/desktop#requesting-a-frame) and stop workers before closing the window.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/figures/stack.light@2x.png">
  <img src="docs/figures/stack@2x.png" width="100%" alt="Your Odin application calls ui, picker and viewport, which build on Bifröst through -collection:shared=vendor. Optional Weave tasks handle background I/O and async Lister jobs.">
</picture>

The root `ui` package gives you all the [widget families](#widgets) through one import. In a file that only builds a tree, you can import `data "shared:bifrost-ui/data"` and call `data.tree_view`. Both imports use the same theme, selection and row callback types. Import [`picker`](picker/README.md) for file dialogs or [`viewport`](viewport/README.md) for mesh rendering, camera controls and picking. The optional [Weave example](picker/README.md#weave-example) scans virtual folders in the background and drops stale results.

## Themes and style overrides

Start with `ui.dark_theme()` or `ui.light_theme()`. To give one panel a different accent and tighter spacing, make a compact copy of the mixer theme.

```odin
dense := ui.compact(app.theme)
dense.colors.accent = bf.rgb(0x7C4DFF)
dense.radii.medium = 2
ui.panel(page, dense, bf.sub(app.id, "layers"), "Layers", {style = {width = 260}})
```

A zero style field keeps the widget default. To remove a default, use `ui.NONE` for the border width, `ui.SQUARE` for the corner radius or `ui.CLEAR` for the background. For example, these buttons share a row but override different defaults.

```odin
row := ui.row(box, th)
ui.button(row, th, bf.sub(app.id, "delete"), "Delete", .Danger, {width = 120, radius = ui.SQUARE, bold = true})
ui.button(row, th, bf.sub(app.id, "clear"), "Clear", .Ghost, {bg = ui.CLEAR})
```

See [the theme definitions](core/theme.odin) for the color tones, button variants and style merge rules.

![Light theme widget gallery with brand accent, open modal dialog and toast notification.](docs/gallery-light.png)

## Layers and overlays

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/figures/layers.light@2x.png">
  <img src="docs/figures/layers@2x.png" width="100%" alt="ui.layers builds the page layer first, then overlays stacked in build order: dialogs and menus, followed by tooltips and toasts built last.">
</picture>

Give each interactive control a distinct nonzero ID. Use `bf.sub(app.id, "confirm")` to derive a stable ID from a widget model. Reserve `ui.LAYERS_ID` for the overlay stack.

Call `ui.layers` once at the start of the view. Build the page first, then add overlays in paint order. Put tooltips and toasts last if they should appear above dialogs.

To add a confirmation dialog, store `confirm: bool` on the model. Call `ui.dialog` each frame, including the frame after it closes, so it can restore focus. Both callbacks receive the application pointer and should clear `app.confirm` when done.

```odin
confirm_id := bf.sub(app.id, "confirm")
if body, footer, visible := ui.dialog(root.ui, th, confirm_id, &app.confirm, "Delete file?"); visible {
	bf.label(body, "This cannot be undone.")
	ui.button(footer, th, bf.sub(confirm_id, "cancel"), "Cancel", style = {on_click = close_confirm, user = app})
	ui.button(footer, th, bf.sub(confirm_id, "delete"), "Delete", .Danger, {on_click = delete_file, user = app})
}
```

Dialogs and sheets keep Tab and Shift+Tab inside the overlay. Escape and clicks outside dismiss it unless `sticky` is set. Use `modal_card` to build the contents inside your own overlay.

For menus, call `popup_menu` or `command_palette` each frame. Open a popup with `menu_open` or `Menu.open`. The palette takes its own `open` pointer. Picking an option writes its original index to `picked` and invokes `Menu.on`.

### Handling changes

Value-bound controls such as `checkbox` and `toggle_switch` update the model before calling `style.on_click`. Drag controls report `Preview` while moving and `Commit` on a matching release. A cancelled drag restores the previous value. Save changes on commit if the operation is expensive.

Strings and slices passed into widgets are borrowed until the next `bf.begin` call. Data owned by the app or allocated from Bifröst frame memory (`bf.frame_slice`, `ui.options`) stays valid through event dispatch.

## Studio layout

`studio` arranges floating slots (`top`, `left`, `center`, `right`, `bottom`) over a full-bleed canvas such as a `viewport` image. The center slot carries no ID, so pointer and wheel events reach the canvas underneath, while `panel` and `glass` blocks intercept input over tool panels.

![Studio workspace built with Bifröst UI, combining a scene tree, transform inspector, hex viewer, code viewer, transport bar, multi-lane timeline, curve editor and log console.](docs/studio.png)

The smaller [showcase](examples/showcase/) uses offscreen Vulkan to render three fixed scenes, including the studio layout above. Run it from the library root.

```sh
mkdir -p build/shots
odin run examples/showcase -collection:shared=vendor -o:speed -out:build/showcase -- build/shots
```

## Widgets

| Package | Widgets and helpers |
| --- | --- |
| [core](core/) | `dark_theme`, `light_theme`, `row`, `column`, `fill` |
| [controls](controls/) | `button`, `icon`, `file_icon`, `icon_button`, `toggle_button`, `segmented_button`, `chip`, `toolbar`, `action_row` |
| [controls](controls/) | `text_field`, `password_field`, `search_bar`, `number_stepper`, `vec_row`, `prop_row`, `path_row`, `checkbox`, `radio`, `toggle_switch`, `animated_switch`, `slider`, `range_slider`, `color_swatch`, `color_picker` |
| [forms](forms/) | `validated_field`, `autocomplete_field`, `tag_input_field`, `multi_select_field`, `calendar`, `time_field` |
| [layout](layout/) | `scaffold`, `app_bar`, `tab_bar`, `tab_view`, `nav_rail`, `breadcrumbs`, `expansion_tile`, `accordion`, `drawer`, `side_sheet`, `bottom_sheet`, `split_pane`, `pager`, `studio` |
| [navigation](navigation/) | `navigation_bar`, `wizard_stepper`, `carousel`, `popover`, `notification_center` |
| [overlays](overlays/) | `layers`, `surface`, `card`, `glass`, `panel`, `scroll_view`, `divider`, `badge`, `pill`, `status_banner`, `empty_state`, `progress_bar`, `spinner`, `clock_spinner` |
| [overlays](overlays/) | `dialog`, `modal_card`, `sheet`, `toast`, `timed_toast`, `tooltip`, `hover_tooltip`, `split_button`, `dropdown`, `combobox`, `popup_menu`, `context_menu`, `command_palette` |
| [commands](commands/) | `commands_scope`, `menu_bar`, `shortcut_recorder` |
| [data](data/) | `list_view`, `list_tile`, `property_grid`, `tree_view`, `data_table`, `keyed_table`, `data_grid`, `tree_table` |
| [text](text/) | `paragraph`, `paragraph_clamped`, `selectable_paragraph`, `text_area`, `rich_text`, `markdown_view`, `code_editor`, `diff_view`, `hex_view`, `code_view`, `log_view` |
| [workspace](workspace/) | `document_tabs`, `dock_area`, `workbench_view`, `inspector_view`, `asset_grid`, `image_viewer`, `reorderable_list` |
| [charts](charts/) | `chart`, `node_editor`, `circular_progress`, `skeleton` |
| [animation](animation/) | `timeline`, `transport_bar`, `transport_buttons`, `transport_track`, `transport_clock`, `transport_time`, `curve_plot`, `curve_eval` |

Build children in the elements returned by a container. For example, `split_pane` returns `first, second` and `panel` returns `body, actions, open`. Check `open` before populating a collapsible panel.

`data_table`, `tree_view`, `list_view`, `hex_view`, `log_view` and `code_view` build the visible rows plus a small margin for scrolling. Pass a fixed `height` or leave it zero to fill a bounded parent. In the latter case, the first paint measures the available height for the next frame.

By default, widgets remember scroll positions, open panels and tree expansion by ID. To save a workspace across launches, keep those values in your model. Pass pointers for `Split.ratio` and `Panel.collapsed`. For `Tree.expanded`, supply a `[]bool` with one flag per node in source order.

`tree_view` and `tree_table` draw lines between parents and children. A chevron opens or closes a branch. Both views use `file_icon` by default. For a scene graph or another hierarchy, pass `Tree.icon` or the `icon` argument to `tree_table`. The callback gets an 18 × 18 slot, the theme, your user pointer, the original node index and its expanded state.

## Reusable editor views

The [Assets page](examples/gallery/assets.odin) shows how to draw thumbnails without uploading textures. Set `Asset_Grid.count` and `Asset_Grid.render` to build the visible tiles. Pass `Image_Viewer.paint` to draw the selected item on a canvas that follows zoom and pan. For GPU textures, use `Asset_Grid.images` and `Image_Viewer.image`. These hold one-based image IDs. The host must bind the matching textures and keep them alive until the GPU finishes drawing. See [Vulkan image bindings](https://github.com/hectormiguel1/bifrost/blob/next/docs/embedding.md#external-images) or the [WebGPU and Metal guides](https://github.com/hectormiguel1/bifrost/blob/next/docs/renderers.md).

Automatic asset columns use the grid's measured width minus padding. A width change requests another frame. Specify `columns` to fix the count. Disabling the grid also disables interactive descendants. Home and the viewer’s **100%** button reset zoom and pan to show the top left at natural size.

For `reorderable_list`, increment `revision` whenever a different sequence replaces the current one at the same length. A count or revision change cancels an active drag. Keep column widths in stable storage during a resize. Replacing that storage ends the drag.

Use `data_grid` when each cell has its own editor. Supply a `Grid.cell` callback that returns the corresponding `^edit.Edit` and keep those editors alive through input dispatch. To let users drag column boundaries, supply one `Grid.widths` entry per column. Otherwise leave the slice empty. For a hierarchy with extra columns, give `tree_table` the nodes in preorder with a depth for each node.

For an editable grid that can reorder, supply one unique `Grid.row_keys` value per row. Increment `projection` when replacing or reordering rows. The grid follows the selected key when present and cancels pending focus from the previous projection. Omit keys for positional identity.

To share an action between a menu and a keyboard shortcut, create a registry with `commands_new` each frame. Register the same action pointer with `commands_add` for each binding. Pass the registry to `menu_bar` and build the editor inside `commands_scope`. A shortcut for the current scope takes precedence over an `.All` binding. To show a shortcut in the menu, register a `.Menu` binding for the action. Keep the actions and their callback data alive until the next frame.

Call `commands_validate(registry)` during setup or in tests to find missing IDs, duplicate IDs on distinct actions, or duplicate bindings in a scope. It returns the first conflict and its indices. A disabled scoped action still takes precedence and leaves the shortcut inactive.

Use `workbench_view` for a list and an inspector. Pass the available width and height, two tab labels and a pointer to the selected tab index. At 760 logical units and above, both slots in `page` are available. Below that width, build only the populated slot. Set `narrow_w` to change the breakpoint and `side_w` to size the sidebar.

`inspector_view` takes a slice of `Form_Row` values. Each row pairs a label with an editor owned by your model. Set `dirty` to enable Apply and Discard, and `busy` to lock the form during a save. The callbacks decide how to commit or revert the draft.

### Keep selection across sorting and filtering

`keyed_table` tracks a record by a unique nonzero key. A filter can hide the record without clearing the selection. Pass an optional `^edit.Edit` for the search field. Your model supplies the matching rows in display order.

```odin
Record :: struct {
	id, revision: u64,
	name: string,
}

Browser :: struct {
	visible:  []Record,
	selected: u64,
	filter:   edit.Edit,
}

records_view :: proc(parent: bf.Element, th: ui.Theme, id: u64, b: ^Browser) {
	ui.keyed_table(parent, th, id, {
		columns = []ui.Column{{title = "Name"}}, rows = len(b.visible), user = b,
		cell = proc(user: rawptr, row, _: int) -> string {
			return (cast(^Browser)user).visible[row].name
		},
		revision = proc(user: rawptr, row: int) -> u64 {
			return (cast(^Browser)user).visible[row].revision
		},
	}, &b.selected, proc(user: rawptr, row: int) -> u64 {
		return (cast(^Browser)user).visible[row].id
	}, &b.filter)
}
```

Keep `Browser` and its visible rows alive through event dispatch. Recompute `visible` from `edit.value(&b.filter)` before building the table and call `edit.destroy(&b.filter)` on teardown.

### What gets cached

Bifröst UI uses `bf.mount` for wrapped paragraph text and for the contents of visible rows in hex, code, diff, tree, log and picker views. For example, moving a hex selection repaints the highlight while reusing unchanged byte labels. Rows leave the cache when they leave the built range.

The command palette caches its ranking separately. Editing the query or searchable options invalidates that ranking. Filtered logs scan the entries on each build so edits are visible. A custom `Log.render` replaces the whole row and bypasses `Log.prefix`. With the default renderer, `prefix` runs for each built row, even when the message text comes from the cache.

### Reuse custom rows

For the browser above, start each record's `revision` at 1 and increment it when a displayed value changes. `keyed_table` also checks the record key, so two records can share a revision without sharing their cells. For a positional `Table` or `List`, include the record identity in the revision.

The revision covers only the content your row builder emits. Include any external inputs that change the result, such as a number format, custom colors or column widths. Omit `revision` or return zero to run the builder on every visit. Selection, focus and scrolling stay live in either case.

For larger views, [mount a widget model](https://github.com/hectormiguel1/bifrost/blob/next/docs/views.md#mount-a-widget-model) around the parts that change together. Keep editors and scroll containers outside that builder or in their own child widgets. A builder that uses frame memory or kept state runs again on the next visit. Use `bf.set_state(root.ui, widget.id)` to force a rebuild when a hash would otherwise match.

### Navigation and commands

- Write a byte offset to `Hex.cursor` or an inclusive range to `Hex.selection` to reveal it. Home and End move within a row, Ctrl+Home and Ctrl+End move across the buffer, and Page Up and Page Down move by one viewport. Hold Shift to extend the selection. Only user changes trigger `on_select`.
- Set `Log.follow` back to true to jump to the latest entry. Use `matched` for the filtered count and `prefix` for timestamps or subsystem names. A custom `render` replaces the entire row. Both callbacks receive the original entry index.
- `command_palette` ranks subsequence matches across the label, `description` and `category`. A pick returns the original option index. Set `Menu.width` to size the panel. Escape restores the previous focus.
- The [file picker](picker/README.md) works as a dialog or inside an existing modal. Users can revisit folders, search by name and sort by size. On native hosts, use `picker.background_lister` for slow disks. In WebAssembly, supply a `picker.Lister` for the files your application exposes.

## Text and input

To preserve tags across unmounts, pass `Tag_Input.tags` a pointer to a dynamic string array. Allocate each starting tag with the array allocator. Removal frees that tag. Free the remaining strings and the array after the field retires.

For persistent multi-select choices, pass aligned unique `Multi_Select.keys` and a pointer to the caller’s dynamic `picked_keys` array. Filtering keeps hidden selections. The callback receives the current option index. Without matching keys, the widget tracks positions locally.

`password_field` masks the displayed characters and blocks copy and cut. Your editor still holds the original text.

`markdown_view` supports headings up to level three, unordered lists, bold and inline code. `diff_view` shows one virtualized column. Supply context, added and removed lines in display order. To compare two columns, build a separate view for each side.

`code_editor` adds line numbers and undo history to the same line array used by `text_area`. Highlight callbacks return UTF-8 byte ranges within a line. Each history entry stores a copy of the document and selection. Set `Code_Editor.history_limit` to cap the number of entries in each direction. The default is 100.

When reloading text into the same array, increment `Code_Editor.document_generation` and rebuild before dispatching more input. Replacement clears history, selection, scrolling and active drags. Keep the generation stable for ordinary edits, wrapping and theme changes.

Use `paragraph` for wrapped prose, `paragraph_clamped` for a short preview, and `selectable_paragraph` for text the reader can select and copy. A fixed width or a stretched column with a known width lets text wrap on the first frame. When the width depends on layout, the widget measures it during paint and requests another frame.

```odin
ui.paragraph_clamped(page, th, bf.sub(app.id, "preview"), excerpt, 3, {width = 360})
ui.selectable_paragraph(page, th, bf.sub(app.id, "details"), details, {width = 360})
```

For editable text, keep a `[dynamic]edit.Edit` in the application model. Each entry holds one logical line. Resizing the editor changes the visual wraps and preserves the underlying lines. The editor accepts LF, CRLF and CR line endings from a host clipboard. The [browser gallery](docs/input.js) sends printable characters individually and drops pasted line breaks. Drag or hold Shift with the arrow keys to select across lines. Ctrl or Command with A, C, X and V uses the editor selection and the host clipboard.

```odin
// In the view, with notes stored on the application model
ui.text_area(page, th, bf.sub(app.id, "notes"), &app.notes, {height = 180, max_height = 180})
```

The editor can insert and remove lines. Keep the array alive between frames and avoid retaining pointers to its individual entries. Release the current contents when the model is destroyed.

```odin
for &line in app.notes do edit.destroy(&line)
delete(app.notes)
```

### Navigation and pointer input

- Scroll with the wheel, Page Up and Page Down, or drag the scrollbar. Scrolling columns reserve at least eight logical pixels of right padding for the thumb. Virtual lists reserve this space when their content overflows.
- Use Left and Right in horizontal tab bars or Up and Down in vertical bars. The selection wraps. Home and End jump to the first and last tabs. With `on_close` set, Delete or Ctrl+W closes the focused tab.
- Tab and Shift+Tab cycle inside an open dialog or sheet. In the browser, click the canvas to give it keyboard focus. The browser can reserve some shortcuts. A text area occupies one Tab stop regardless of line count.
- A secondary click on a button or field inside `context_menu` opens the menu. A child with its own `aux_buttons` capture takes precedence.
- `code_view` expands tabs to four-column stops on visible lines. Each Unicode code point counts as one column.

When a widget forwards `style.on_event`, its own handler runs first. Only unhandled events reach the caller with `style.user`. Some controls own the trigger callbacks. For example, use `on_pick` and `user` on `multi_select_field` to receive selection changes.

### Animation and timers

Toggle **Mute** in the mixer. The value changes on click, and the thumb slides to its new position over 160 ms. Clicking again reverses the slide from its current position. The switch keeps the same hit area throughout. Pass `duration = 0` for reduced motion or use `ui.toggle_switch` for an instant change.

While a save is in progress, call `ui.clock_spinner(box, th)` from the mixer view. It turns once per second and requests the next frame. Stop building it when the save finishes. To synchronize several indicators, calculate one phase from 0 to 1 and pass it to each `ui.spinner`.

For custom motion, [`bf.animate`](https://github.com/hectormiguel1/bifrost/tree/next#animating-a-widget) moves a value toward a target. Switches, spinners, tooltips and toasts share the timestamp in `root.ui.frame_time`. For keyframes, [`ui.curve_eval`](animation/curve.odin) samples a sorted set of keys with linear or cubic interpolation. Your app advances the playhead.

To add a delayed hint to the mixer, import `"core:time"` and place this call after the switch. Use the same ID as the control.

```odin
ui.hover_tooltip(root.ui, th, bf.sub(app.id, "mute"), "Silence audio", 500 * time.Millisecond)
```

For a save confirmation, store `saved: bool` on the model. Set it when the save succeeds and call `timed_toast` every frame. The toast clears the flag after two seconds.

```odin
ui.timed_toast(root.ui, th, bf.sub(app.id, "saved"), &app.saved, "Saved", 2 * time.Second, .Success)
```

A pending tooltip or a visible timed toast requests frames until its timer expires. If the host schedules its own wakeups, use `tooltip`, `toast` and `spinner` to control timing from the application loop.

## Contributing

See [release verification](tools/release-evidence.md) for native and browser checks. The [asset workflow](examples/asset_workflow/) combines asset browsing, a Weave worker, progress and cancellation with a CPU preview and an editable inspector.

[Hector R.](https://github.com/hectormiguel1) designed the widget library and directed its development. Language models generated the code with his engineering feedback and review.

If a widget misbehaves, a small view that reproduces it helps. See [Contributing](CONTRIBUTING.md) for bug reports, tests and pull requests.

## License

Bifröst UI uses the [MIT license](LICENSE). The vendored [Bifröst](https://github.com/hectormiguel1/bifrost) submodule uses the MIT license and bundles Liberation Sans and Liberation Mono under the SIL Open Font License 1.1.
