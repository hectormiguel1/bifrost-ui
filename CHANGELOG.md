# Changelog

## Unreleased

- Text areas wrap, select across lines, and accept multiline paste. Added selectable paragraphs and previews with a line limit.
- Added draggable scrollbars, arrow-key navigation for tabs, reverse focus wrapping in dialogs, and four-column tab stops in code views.
- Added optional delayed tooltips, timed toasts and clock-driven spinners. Tooltips and context menus work over child controls.
- Fixed callback forwarding on panels and glass surfaces, hex selection after scrolling, and file selection after editing a filename.
- Mesh uploads reject non-finite vertex positions.

## 0.1.0 · 2026-12-27

Initial public release built on [Bifröst](https://github.com/hectormiguel1/bifrost) 0.1.1.

### Root `ui` package

- Theme system with `dark_theme`, `light_theme`, `compact`, semantic tones, button variants and per-widget `bf.Style` overrides (`NONE`, `SQUARE`, `CLEAR`).
- Layout and surface primitives: `row`, `column`, `spacer`, `fill`, `scaffold`, `studio`, `app_bar`, `tab_bar`, `nav_rail`, `tab_view`, `breadcrumbs`, `expansion_tile`, `accordion`, `split_pane`, `pager`, `card`, `glass`, `panel`, `paragraph`, `status_banner`, `empty_state`, `progress_bar`, `spinner` and `scroll_view`.
- Controls and inputs: buttons, chips, segmented and split buttons, `text_field`, `search_bar`, `text_area`, `number_stepper`, `vec_row`, `prop_row`, `path_row`, `checkbox`, `radio`, `toggle_switch`, `slider`, `range_slider`, `color_swatch` and `color_picker`.
- Overlays and menus: `layers`, `dialog`, `modal_card`, `drawer`, `side_sheet`, `bottom_sheet`, `dropdown`, `combobox`, `popup_menu`, `context_menu`, `command_palette`, `tooltip`, `toast` and `snackbar`.
- Virtualized data and media widgets: `data_table`, `tree_view`, `list_view`, `property_grid`, `transport_bar`, `timeline`, `curve_plot`, `hex_view`, `log_view` and `code_view`.

### `picker` package

- Reusable open-file, save-file and directory picker usable as a standalone modal (`view`) or embedded inside an app dialog (`card_view`).
- Pluggable `Lister` interface for synchronous or background directory loading, plus a built-in `os_lister` and `os_places`.

### `viewport` package

- Offscreen Vulkan 3D mesh renderer (`Context`, `Renderer`, `Stage`) drawing into Bifröst image slots with `Basic` and `Portrait` lighting, RGBA8/BGRA8 and BC1/BC2/BC3 texture uploads and descriptor caching.
- Renderer-independent perspective and orthographic `Camera`, `f64` screen-space `picking`, and unified Orbit, Fly and Top input `Controller`.
