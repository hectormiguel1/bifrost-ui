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

The first release includes themed controls, layouts, virtualized lists and tables, a [file picker](picker/README.md) and a [3D viewport](viewport/README.md). It uses [Bifröst](https://github.com/hectormiguel1/bifrost) 0.1.1.
