# Browser gallery

Run these two commands from the repository root:

    tools/web.sh check
    tools/web.sh build

`tools/web.sh check` checks `examples/gallery` for `js_wasm32` and runs `odin run tools/gallery_renderer -- --check`. `tools/web.sh build` compiles the Wasm module, regenerates `docs/renderer.js` and copies the browser assets and licenses into `docs/` for GitHub Pages.

`docs/renderer.js` is generated only from `$SHARED_DIR/bifrost/docs/renderer.js`, where `SHARED_DIR` defaults to `vendor`. Do not edit files under `vendor/` or the generated `docs/renderer.js`. To update the renderer, move the `vendor/bifrost` submodule pin to the reviewed commit and run `tools/web.sh build` or `odin run tools/gallery_renderer -- --write`. Commit the pin and the regenerated `docs/renderer.js` together.

The generator changes the source dimensions from 900x520 to 1440x900, adds a generated-file header and uses gallery wording in messages. It fails unless the source contains exactly one `const WIDTH = 900;` and one `const HEIGHT = 520;`. Imports and all other behavior are copied from the pinned source.
