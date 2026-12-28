# Bifröst UI

Desktop widgets, file pickers and a 3D Vulkan viewport for [Bifröst](https://github.com/hectormiguel1/bifrost), written in Odin. The root package is `ui`. It uses Bifröst’s declarative, immediate-mode API. Your application owns the model. The toolkit keeps interaction state and can reuse unchanged parts of a view.

[Quick start](#quick-start) · [Stack](#how-the-packages-fit) · [Themes and styles](#themes-and-style-overrides) · [Layers and overlays](#layers-and-overlays) · [Widgets](#widgets) · [Editor views](#reusable-editor-views) · [Caching](#what-gets-cached) · [Text and input](#text-and-input) · [Studio layout](#studio-layout) · [Verify](#verify-a-checkout) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md)

![Dark theme widget gallery built with Bifröst UI, showing buttons, inputs, color picker, alerts, data table and an open dropdown menu.](docs/gallery-dark.png)

## Quick start

Use the [pinned Odin compiler](odin-version.txt) (`dev-2026-12-nightly:709b1cf`) with its matching SDK. Clone with submodules initialized to use [Bifröst 1e9bd90](https://github.com/hectormiguel1/bifrost/commit/1e9bd90580af83e81607212777e1d556236c0f9c), the version pinned in `vendor/bifrost`.

```sh
git clone --recurse-submodules https://github.com/hectormiguel1/bifrost-ui.git
cd bifrost-ui
tools/verify.sh unit
```

If you already have a checkout, run `git submodule update --init --recursive` after pulling. If you supply Bifröst separately, use the pinned commit above. The widgets use the typed model API in that revision.

Bifröst UI imports Bifröst through an Odin collection (`import bf "bifrost:."`). Pass `-collection:bifrost=vendor/bifrost` when building inside this repository, or point `-collection:bifrost=...` at your application's single Bifröst checkout so your app and `bifrost-ui` share the same Bifröst types.

```odin
package main

import "core:fmt"
import bf "bifrost:."
import "bifrost:desktop"
import "bifrost:edit"
import ui "bifrost_ui:."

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
	ui.checkbox(box, th, bf.sub(app.id, "mute"), "Mute", &app.mute)
	bf.mount(box, app, summary)
}

main :: proc() {
	app := App{widget = bf.widget(summary_hash), theme = ui.dark_theme(), volume = 50}
	defer edit.destroy(&app.name)
	desktop.run({title = "Bifröst UI", width = 480, height = 360}, view, &app)
}
```

The model gets its ID once. Each control derives a stable ID from it with `bf.sub`. Typing a name leaves the volume summary unchanged, so `bf.mount` can skip its builder. Moving the slider or toggling Mute changes the hash. The controls stay outside the cached subtree so their input handlers always see the current state.

For an app with both repositories under `vendor/`, run the following command from the app directory.

```sh
odin run . -collection:bifrost=vendor/bifrost -collection:bifrost_ui=vendor/bifrost-ui
```

Call `ui.layers` once per frame on the root element before adding widgets. It returns the page container and sets up the overlay stack above it.

For a title bar drawn by Bifröst, replace the desktop import with `import desktop "bifrost:desktop/sdl"` and add `decorations = .Client` to the window options. SDL3 handles drag and resize gestures, including on Wayland. The widget code stays the same. See the [SDL3 setup and example](https://github.com/hectormiguel1/bifrost/tree/1e9bd90580af83e81607212777e1d556236c0f9c/desktop/sdl).

## How the packages fit

In an MVVM app, pass the view model to the view and let handlers call its commands. When data arrives outside input dispatch, update the model on the UI thread and call `bf.notify`. The next frame checks each mounted model’s hash. Bifröst does not watch properties in the background. See [how Bifröst builds a frame](https://github.com/hectormiguel1/bifrost/blob/1e9bd90580af83e81607212777e1d556236c0f9c/docs/architecture.md).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/figures/stack.light@2x.png">
  <img src="docs/figures/stack@2x.png" width="100%" alt="Your Odin application calls ui, picker and viewport, which build on Bifröst through -collection:bifrost=vendor/bifrost. Optional Weave tasks handle background I/O and async Lister jobs.">
</picture>

The repository has three packages and one offscreen gallery example:

| Package | Depends on | Role |
| --- | --- | --- |
| `ui` (root) | [Bifröst](https://github.com/hectormiguel1/bifrost), Odin `base:` and `core:` | Themes, controls, layouts, overlays, virtualized tables/trees/logs, timeline and curve editor |
| [`picker`](picker/README.md) | `ui`, Bifröst, Odin `base:` and `core:` | Reusable open-file, save-file and folder picker with a pluggable `Lister` |
| [`viewport`](viewport/README.md) | Bifröst, `vendor:vulkan`, Odin `base:` and `core:` | Offscreen Vulkan 3D mesh renderer, camera, `f64` picking and Orbit/Fly/Top controller |
| [`examples/showcase`](examples/showcase/main.odin) | `ui`, Bifröst offscreen Vulkan path | Renders the dark gallery, light gallery and studio workspace to 1440x900 PNGs |

For background tasks that should not block the UI thread, such as async directory scans behind a custom `picker.Lister` or parallel file loads, pair Bifröst UI with [Weave](https://github.com/hectormiguel1/weave).

## Themes and style overrides

A `Theme` is a plain value containing colors, corner radii, spacing, font sizes, density and blur. Pass it to each widget; different panels in the same window can use different themes.

```odin
th := ui.dark_theme()           // or ui.light_theme()
th.colors.accent = bf.rgb(0x7C4DFF)
th.radii.medium = 2
dense := ui.compact(th)         // smaller controls and 75% spacing
```

`Tone` names semantic colors (`Neutral`, `Accent`, `Success`, `Warning`, `Danger`, `Info`) returned by `ui.tone_color(th, tone)`. `Variant` selects button styling (`Flat`, `Filled`, `Tonal`, `Outlined`, `Danger`, `Ghost`).

Every widget accepts a `bf.Style` override directly or through its options struct. Each nonzero field replaces the widget default, while zero keeps the default:

```odin
ui.button(row, th, 7, "Delete", .Danger, {width = 120, radius = ui.SQUARE, bold = true})
ui.button(row, th, 8, "Clear", .Ghost, {bg = ui.CLEAR})
ui.panel(side, th, 9, "Layers", {style = {width = 260, bg = th.colors.canvas}})
```

- `ui.NONE` (`-1`) clears a default `border_width`.
- `ui.SQUARE` (`-1`) clears a default corner `radius`.
- `ui.CLEAR` is a transparent color that counts as set, preventing a default fill.
- `ui.button_style(th, variant)` and `ui.style_merge(base, over)` let custom widgets reuse the same merge rules.

![Light theme widget gallery with brand accent, open modal dialog and toast notification.](docs/gallery-light.png)

## Layers and overlays

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/figures/layers.light@2x.png">
  <img src="docs/figures/layers@2x.png" width="100%" alt="ui.layers builds the page layer first, then overlays stacked in build order: dialogs and menus, followed by tooltips and toasts built last.">
</picture>

Interactive widgets take a nonzero `u64` ID unique within the frame. Multi-part widgets derive child IDs with `bf.sub`, so caller IDs never collide and never need offset arithmetic. `ui.LAYERS_ID` is reserved.

Overlay layers stack in build order, so build tooltips and toasts last if they should paint above dialogs. `dialog`, `drawer`, `side_sheet`, `bottom_sheet`, `sheet`, `toast` and `snackbar` take `^bf.UI` and a pointer to an `open` flag; call them every frame and populate them only when they report visible. `popup_menu` and `command_palette` also take `^bf.UI` and return whether they are open; a pick is stored in `picked` and calls `Menu.on`. Build them every frame: `command_palette` takes an `open` flag, while `popup_menu` shows after `menu_open` or when the optional `Menu.open` flag is set. `tooltip` takes `^bf.UI` and the ID of the hovered element. `modal_card` builds the dialog card without a layer and takes a parent `bf.Element`.

```odin
if body, footer, visible := ui.dialog(gui, th, 20, &app.confirm, "Delete file?"); visible {
	bf.label(body, "This cannot be undone.")
	ui.button(footer, th, 21, "Cancel", style = {on_click = close_confirm, user = app})
	ui.button(footer, th, 22, "Delete", .Danger, {on_click = delete_file, user = app})
}
```

- Dialogs and sheets take keyboard focus on open, trap Tab inside, close on Escape or outside clicks unless `sticky`, shrink with a scrollable body in small windows and restore focus on close.
- `dropdown`, `combobox`, `split_button` and `context_menu` manage their own popup state. Setting `Menu.open` opens the menu under its anchor; picking an item, pressing Escape or clearing the flag closes it, restores focus and clears the filter text.
- Value-bound controls (`checkbox`, `radio`, `toggle_switch`, `toggle_button`, `chip`, `segmented_button`, `tab_bar`, `breadcrumbs`, `pager`, `expansion_tile`) update the bound value first, then call `style.on_click(style.user, id)`.
- Draggable widgets (`slider`, `range_slider`, `split_pane`, `color_picker`, `timeline`, `curve_plot`, `transport_track`) report `Preview` while dragging, `Commit` on a matching release and `Cancel` on Escape, focus loss, external clicks or removed targets, restoring the prior value. Non-finite numbers never reach caller state.

Strings and slices passed into widgets are borrowed until the next `bf.begin` call. Data owned by the app or allocated from Bifröst frame memory (`bf.frame_slice`, `ui.options`) stays valid through event dispatch.

## Studio layout

`studio` arranges floating slots (`top`, `left`, `center`, `right`, `bottom`) over a full-bleed canvas such as a `viewport` image. The center slot carries no ID, so pointer and wheel events reach the canvas underneath, while `panel` and `glass` blocks intercept input over tool panels.

![Studio workspace built with Bifröst UI, combining a scene tree, transform inspector, hex viewer, code viewer, transport bar, multi-lane timeline, curve editor and log console.](docs/studio.png)

Render all three screenshots locally on a headless Vulkan device:

```sh
mkdir -p build/shots
odin run examples/showcase -collection:bifrost=vendor/bifrost -o:speed -out:build/showcase -- build/shots
```

## Widgets

| File | Widgets and helpers |
| --- | --- |
| `theme.odin` | `Theme`, `dark_theme`, `light_theme`, `compact`, `control_height`, `row_height`, `tone_color`, `style_merge`, `NONE`, `SQUARE`, `CLEAR` |
| `surface.odin` | `surface`, `card`, `glass`, `panel`, `divider`, `badge`, `pill`, `status_banner`, `empty_state`, `progress_bar`, `spinner`, `tooltip`, `scroll_view` |
| `paragraph.odin` | `paragraph`, `paragraph_clamped` |
| `area.odin` | `text_area`, `selectable_paragraph` |
| `timing.odin` | `timed_toast`, `hover_tooltip`, `clock_spinner` |
| `button.odin` | `button`, `flat_button`, `filled_button`, `tonal_button`, `outlined_button`, `icon_button`, `toggle_button`, `segmented_button`, `split_button`, `chip`, `action_row`, `toolbar`, `icon` |
| `input.odin` | `text_field`, `search_bar`, `number_stepper`, `vec_row`, `prop_row`, `path_row`, `checkbox`, `radio`, `toggle_switch` |
| `dropdown.odin` | `dropdown` (`select_menu`), `combobox`, `popup_menu`, `context_menu`, `command_palette` |
| `slider.odin` | `slider`, `range_slider`, `slider_paint` |
| `color.odin` | `color_swatch`, `color_picker`, `hsv_to_rgb`, `rgb_to_hsv` |
| `layout.odin` | `row`, `column`, `spacer`, `fill`, `FLEX_BASIS`, `scaffold`, `app_bar`, `tab_bar` (`Tabs`), `nav_rail`, `tab_view`, `breadcrumbs`, `expansion_tile`, `accordion`, `drawer`, `side_sheet`, `bottom_sheet`, `split_pane`, `pager`, `studio` |
| `table.odin` | `data_table`, `keyed_table` |
| `workbench.odin` | `workbench_view`, `inspector_view` |
| `tree.odin` | `tree_view`, `list_view`, `list_tile`, `property_grid` |
| `overlay.odin` | `layers`, `layer`, `sheet`, `dialog`, `modal_card`, `toast`, `snackbar` |
| `transport.odin` | `transport_bar`, `transport_buttons`, `transport_track`, `transport_clock`, `transport_time` |
| `timeline.odin` | `timeline` (multi-lane clips, zero-length key markers and `lane_head` slots) |
| `curve.odin` | `curve_plot`, `curve_eval` |
| `hex.odin` | `hex_view` |
| `log.odin` | `log_view` |
| `code.odin` | `code_view` |

Container widgets return the child elements to build into (`scaffold` returns `top, left, main, right, bottom`; `panel` returns `body, actions, open`; `dialog` returns `body, footer, visible`; `split_pane` returns `first, second`). Check returned visibility flags before filling optional slots.

`data_table`, `tree_view`, `list_view`, `hex_view`, `log_view` and `code_view` build only visible rows. Pass an explicit `height`, or leave it zero to fill a bounded parent (measured on paint, settling on the next frame).

Widgets keep internal UI state (open popups, active drags, scroll positions, cursors, split ratios, tree expansion) under their ID. Pass explicit pointers in options (`Split.ratio`, `Tree.expanded`, `List.cursor`, `Table.cursor`, `Panel.collapsed`, `Hex.selection`, `Timeline.view`) when the application owns that state.

## Reusable editor views

Use `workbench_view` for a list and an inspector. Pass the available width and height, two tab labels and a pointer to the selected tab index. At 760 pixels and above, both slots in `page` are available. Below that width, build only the populated slot. Set `narrow_w` to change the breakpoint and `side_w` to size the sidebar.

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

records_view :: proc(parent: bf.Element, th: ui.Theme, b: ^Browser) {
	ui.keyed_table(parent, th, 42, {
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

Bifröst UI automatically reuses wrapped paragraphs, visible hex and code labels, tree labels and badges, default log text, and file picker rows. A change to one visible line rebuilds that line. Selection highlights, tree arrows and scroll positions stay live. Rows outside the built range leave the cache. Command palettes reuse their ranking while the search text and searchable options stay the same.

Keep building your view on each requested frame. The kit still runs custom log renderers and prefix callbacks, and scans filtered logs so edits to existing entries are visible. Editors, drag handlers and other controls with live input keep their current event bindings.

### Reuse custom rows

`Table.revision` and `List.revision` opt visible rows into Bifröst subtree caching. Return zero or omit the callback to build live content every frame. A nonzero revision must change whenever the rendered content changes, including custom styles and column layout. `keyed_table` also checks the record key. For positional lists and tables, include the record identity in the revision yourself.

The row background, focus and scrolling stay live. Bifröst can rebuild cells that depend on frame-local state even if the revision matches. Call `bf.notify` when data changes outside input dispatch. For larger groups, [mount a widget model](https://github.com/hectormiguel1/bifrost/blob/1e9bd90580af83e81607212777e1d556236c0f9c/docs/views.md#mount-a-widget-model) or use [Bifröst components](https://github.com/hectormiguel1/bifrost/blob/1e9bd90580af83e81607212777e1d556236c0f9c/docs/views.md#reuse-a-component) and call `bf.set_state` with your component ID to force a rebuild. See the [selection and reuse tests](row_cache_test.odin) for examples of reordering, filtering and updating one record.

### Navigation and commands

- Write a byte offset to `Hex.cursor` or an inclusive range to `Hex.selection` to reveal it. Home and End move within a row, Ctrl+Home and Ctrl+End move across the buffer, and Page Up and Page Down move by one viewport. Hold Shift to extend the selection. Only user changes trigger `on_select`.
- Set `Log.follow` back to true to jump to the latest entry. Use `matched` for the filtered count and `prefix` for timestamps or subsystem names. A custom `render` replaces the entire row. Both callbacks receive the original entry index.
- `command_palette` ranks subsequence matches across the label, `description` and `category`. A pick returns the original option index. Set `Menu.width` to size the panel. Escape restores the previous focus.
- The [file picker](picker/README.md) accepts a custom title and list height for both standalone and embedded dialogs.

## Text and input

Use `paragraph` for wrapped prose, `paragraph_clamped` for a short preview, and `selectable_paragraph` for text the reader can select and copy. A fixed width or a stretched column with a known width lets text wrap on the first frame. When the width depends on layout, the widget measures it during paint and requests another frame.

```odin
ui.paragraph_clamped(page, th, 30, summary, 3, {width = 360})
ui.selectable_paragraph(page, th, 31, details, {width = 360})
```

For editable text, keep a `[dynamic]edit.Edit` in the application model. Each entry holds one logical line. Resizing the editor changes the visual wraps and preserves the underlying lines. The editor accepts LF, CRLF and CR line endings on paste. Drag or hold Shift with the arrow keys to select across lines. Ctrl or Command with A, C, X and V uses the editor selection and the host clipboard.

```odin
// In the view, with notes stored on the application model
ui.text_area(page, th, 32, &app.notes, {height = 180, max_height = 180})
```

The editor can insert and remove lines. Keep the array alive between frames and avoid retaining pointers to its individual entries. Release the current contents when the model is destroyed.

```odin
for &line in app.notes do edit.destroy(&line)
delete(app.notes)
```

### Navigation and pointer input

- Scroll with the wheel, Page Up and Page Down, or drag the scrollbar. Scrolling columns reserve at least eight logical pixels of right padding for the thumb. Virtual lists reserve this space when their content overflows.
- Use Left and Right in horizontal tab bars or Up and Down in vertical bars. The selection wraps. Home and End jump to the first and last tabs. With `on_close` set, Delete or Ctrl+W closes the focused tab.
- Tab and Shift+Tab cycle inside an open dialog or sheet. A text area occupies one Tab stop regardless of line count.
- A secondary click on a button or field inside `context_menu` opens the menu. A child with its own `aux_buttons` capture takes precedence.
- `code_view` expands tabs to four-column stops on visible lines. Each Unicode code point counts as one column.

Widget handlers run before callbacks supplied in `style`. An event handled by the widget stops there. Caller callbacks receive the caller's `style.user`.

### Timed feedback

Build the tooltip and toast after the controls they cover. With `core:time` imported, a save action can show a hint after half a second of hover and dismiss its confirmation after two seconds.

```odin
ui.hover_tooltip(gui, th, 5, "Save changes", 500 * time.Millisecond)
ui.timed_toast(gui, th, 33, &app.saved, "Saved", 2 * time.Second, .Success)
```

Set `app.saved` to true when the save succeeds. The toast clears the flag at expiry. Call `ui.clock_spinner(page, th)` while work is pending. It turns once per second by default.

These helpers request redraws while a timer is waiting or a spinner is running. If the host schedules its own wakeups, use `tooltip`, `toast` and `spinner` to control timing from the application loop.

## Platform support

| Target | Verification |
| --- | --- |
| Linux x86-64 | Tracked-memory unit tests, AddressSanitizer tests, live Vulkan `viewport` tests and offscreen PNG renders |
| Windows x86-64 | Cross-target `odin check -vet -strict-style` for `ui`, `picker`, `viewport` and `examples/showcase` |
| macOS Apple Silicon | Cross-target `odin check -vet -strict-style` for `ui`, `picker`, `viewport` and `examples/showcase` |

Windows and macOS have compile-check coverage only; native windowing and GPU runs on those platforms are pending.

## Verify a checkout

```sh
tools/verify.sh unit
tools/verify.sh asan
tools/verify.sh gpu
tools/verify.sh platforms
tools/verify.sh bench
tools/verify.sh all
```

- `unit` runs tracked-memory tests with `-vet -strict-style` for root `ui`, `picker` and `viewport` without a display.
- `asan` runs the same three suites under AddressSanitizer.
- `gpu` runs live Vulkan tests in `viewport` (`VIEWPORT_GPU=1`, single-threaded for GLFW).
- `platforms` compiles strict cross-target checks for `linux_amd64`, `windows_amd64` and `darwin_arm64`.
- `bench` runs the `-o:speed` frame benchmarks in `bench_test.odin`.
- `all` runs `unit`, `asan`, `gpu` and `platforms`. Set `ODIN` if the pinned compiler is not the default `odin` on `PATH`.

## Development and contributions

[Hector R.](https://github.com/hectormiguel1) designed Bifröst UI's architecture, made the engineering decisions and guided development through review and feedback. Large language models generated the code under his direction.

We welcome human-written, AI-assisted and AI-generated contributions, including bug reports, tests, documentation and code. The [contribution guide](CONTRIBUTING.md) explains how to report a problem, run checks and submit a change.

## License

Bifröst UI uses the [MIT license](LICENSE). The vendored [Bifröst](https://github.com/hectormiguel1/bifrost) submodule uses the MIT license and bundles Liberation Sans and Liberation Mono under the SIL Open Font License 1.1.
