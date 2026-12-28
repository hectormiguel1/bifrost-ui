# Changelog

## Unreleased

- Updated Bifröst to [1e9bd90](https://github.com/hectormiguel1/bifrost/commit/1e9bd90580af83e81607212777e1d556236c0f9c) with typed widget models, cached subtrees and SDL3 client-side window decorations.
- Paragraphs and visible rows in hex, code, tree, log and picker views reuse unchanged content. Command palettes reuse search rankings.
- Added optional row revisions to lists and tables, key-based table selection, a responsive workbench and an inspector with Apply and Discard actions.
- Hex views can reveal an external cursor or selection. Log views support custom prefixes, row rendering, match counts and resuming follow mode.
- Command palettes rank matches across labels, descriptions and categories. Escape restores focus.
- File pickers accept custom titles and list heights. Down moves from the path to the list, and stale row callbacks are ignored.
- Text areas wrap, select across lines, and accept multiline paste. Added selectable paragraphs and previews with a line limit.
- Added draggable scrollbars, arrow-key navigation for tabs, reverse focus wrapping in dialogs, and four-column tab stops in code views.
- Added optional delayed tooltips, timed toasts and clock-driven spinners. Tooltips and context menus work over child controls.
- Fixed callback forwarding on panels and glass surfaces, hex selection after scrolling, and file selection after editing a filename.
- Mesh uploads reject non-finite vertex positions.

## 0.1.0 · 2026-12-27

Initial public release built on [Bifröst](https://github.com/hectormiguel1/bifrost) 0.1.1.

### Root `ui` package

- Light and dark themes, compact spacing and per-widget style overrides.
- Layouts for application windows, split panes and floating tool panels.
- Text and numeric inputs, sliders, color controls, menus, dialogs and notifications.
- Virtualized tables, trees and lists, plus timelines, curves and viewers for code, logs and binary data.

### `picker` package

- Reusable open-file, save-file and directory picker usable as a standalone modal (`view`) or embedded inside an app dialog (`card_view`).
- Pluggable `Lister` interface for synchronous or background directory loading, plus a built-in `os_lister` and `os_places`.

### `viewport` package

- Offscreen Vulkan 3D mesh renderer (`Context`, `Renderer`, `Stage`) drawing into Bifröst image slots with `Basic` and `Portrait` lighting, RGBA8/BGRA8 and BC1/BC2/BC3 texture uploads and descriptor caching.
- Renderer-independent perspective and orthographic `Camera`, `f64` screen-space `picking`, and unified Orbit, Fly and Top input `Controller`.
