# Changelog

## 0.2.0 · 2026-12-30

This release needs the pinned Bifröst revision, `3015e99`. Run `git submodule update --init --recursive` after upgrading.

- Added `commands_validate` to find missing IDs, duplicate IDs and duplicate shortcuts in a scope.
- A disabled scoped shortcut now consumes its key, so a global binding does not run in its place. Shortcut recording captures Tab and stops when the recorder loses focus.
- Editable grids follow the selected row across reorders when you supply `row_keys`.
- Tag fields and multi-selects can keep their choices in caller-owned arrays, so they survive unmounts.
- Code editors clear history and selection when `document_generation` changes.
- Custom file listers can supply their own path and filename rules with `Path_Policy`. Added `background_init_with_wake`, a [Weave example](picker/README.md#weave-example) and an [asset workflow example](examples/asset_workflow/).
- Plots skip points with a non-finite coordinate when choosing axis ranges, and bound the work for segments that fold back across the plot.
- The browser gallery accepts plain-text pastes up to 64 KiB, and a multiline paste undoes in one step.

- Native file pickers stop after detecting a 4,097th visible entry. Open an omitted file by typing its exact name. The [Weave example](picker/README.md#weave-example) demonstrates background scans of virtual folders.

- The [browser gallery](https://hectormiguel1.github.io/bifrost-ui/) runs the desktop gallery's Odin views in WebAssembly. It uses WebGPU with a WebGL 2 fallback.

- The [desktop gallery](README.md#widget-gallery) uses SDL3 and Vulkan. It can capture each page in light and dark themes.
- Trees and tree tables now draw branch guides, chevrons and file icons. Supply your own icons for other kinds of trees.
- The file picker highlights the current place and shows file types beside names. Press Ctrl or Super + H to toggle dotfiles, or Backspace in the list to go up a folder.

- Widgets are grouped [by family](README.md#widgets). Existing applications can keep their `ui` import.

- Added scoped keyboard shortcuts, a menu bar, shortcut recording and a two-pane document dock.
- Added editable grids, tree tables, a code editor with undo and redo, styled text, Markdown and diff views.
- Added masked and validated fields, autocomplete, tags, multiple selection, a calendar and 24-hour time entry.
- Added navigation history, a stepper, a carousel, popovers and a notification center.
- Added thumbnail browsing, image zoom and pan, reorderable lists, charts, a node editor and progress indicators.
- [`animated_switch`](README.md#animation-and-timers) slides the thumb and blends colors without moving the hit area. Spinners, toasts and tooltips use the same frame clock.
- Paragraphs and visible rows in hex, code, tree, log and picker views reuse unchanged content. Command palettes reuse search rankings.
- Added optional row revisions to lists and tables, key-based table selection, a responsive workbench and an inspector with Apply and Discard actions.
- Hex views can reveal an external cursor or selection. Log views support custom prefixes, row rendering, match counts and resuming follow mode.
- Command palettes rank matches across labels, descriptions and categories. Escape restores focus.
- The [file picker](picker/README.md) adds history, search, sorting, shortcuts, save validation, configurable titles and list heights, and retry on failure. Native apps can list folders in the background. Browser apps supply a virtual lister.
- Text areas wrap, select across lines, and accept multiline paste. Added selectable paragraphs and previews with a line limit.
- Added draggable scrollbars, arrow-key navigation for tabs, reverse focus wrapping in dialogs, and four-column tab stops in code views.
- Added optional delayed tooltips, timed toasts and clock-driven spinners. Tooltips and context menus work over child controls.
- Fixed callback forwarding on panels and glass surfaces, hex selection after scrolling, and file selection after editing a filename.
- Mesh uploads reject non-finite vertex positions.

## 0.1.0 · 2026-12-27

The first release includes themed controls, layouts, virtualized lists and tables, a [file picker](picker/README.md) and a [3D viewport](viewport/README.md). It uses [Bifröst](https://github.com/hectormiguel1/bifrost) 0.1.1.
