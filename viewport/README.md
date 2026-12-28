# Viewport

A 3D viewport package for [Bifröst](https://github.com/hectormiguel1/bifrost) applications. It renders meshes offscreen with Vulkan and presents the output in a `bifrost.image` slot. The camera, picking and input controller have no Vulkan dependency and work standalone.

| File | Contents |
| --- | --- |
| `camera.odin` | `Camera`, framing, orbit, zoom, pan, matrices, `Frame` |
| `picking.odin` | `View`: `project`, `project_segment`, `unproject` |
| `fly.odin`, `controller.odin` | WASDQE flight and one input handler for Orbit, Fly and Top modes |
| `mesh.odin`, `resources.odin` | `Vertex`, `Bounds`, `Mesh_Slice`, mesh and texture upload |
| `context.odin` | Command buffer, staging, images, buffers, synchronous submit |
| `renderer.odin` | Pipelines, `Target`, `Draw`, descriptor cache, `render` |
| `stage.odin` | `Stage`: render-thread hooks and Bifröst image slots |

## Usage

This minimal window connects a stage to the threaded desktop loop. The image fills the window, so its requested size is the logical viewport size multiplied by the pixel ratio. With no meshes loaded, the stage draws only its background. Use the [same collections as the quick start](../README.md#quick-start).

```odin
package main

import bf "bifrost:."
import "bifrost:desktop"
import "bifrost_ui:viewport"

view :: proc(root: bf.Element, model: rawptr) {
	stage := cast(^viewport.Stage)model
	size := root.ui.viewport
	scale := root.ui.pixel_ratio
	bf.image(root, u32(viewport.Slot.View), {grow = 1})
	viewport.request(stage, u32(size.w * scale), u32(size.h * scale), viewport.DEFAULT_CAMERA)
}

main :: proc() {
	stage: viewport.Stage
	result := desktop.run_threaded(
		{title = "Viewport", width = 960, height = 540, root = {align = .Stretch}},
		view, &stage, viewport.client(&stage),
	)
	if result != .SUCCESS do panic("Viewport failed")
}
```

`viewport.client` installs the stage's poll and close callbacks. To load meshes, supply your own `desktop.Render_Hooks` instead. Call `viewport.poll` on the render thread and check `stage.ready` before uploading. After a successful upload, call `viewport.set_draws` with the new scene. Forward the close callback to `viewport.close`.

For interactive views, keep the camera and controller on the UI thread. Give the image a stable ID, enable `focusable` and `aux_buttons`, and pass input to `controller_event` in the image's `on_event` handler. Pass the updated camera to `request` on each build.

## Camera

- `frame_bounds` fits the bounding sphere to the vertical field of view. `fit_bounds` fits it for the aspect ratio with a 10% margin and frames a zero-size box as a sphere of radius 0.001. Invalid bounds return `DEFAULT_CAMERA`.
- `projection = .Orthographic` matches the perspective height at the target, so switching projections keeps scale. Set `pitch` for an elevated angle or call `top_down`. Call `top_down` again after changing projection because the pitch limits differ (1.55 rad in perspective, 1.5707 rad in orthographic).
- Drawing and projection sanitize non-finite camera fields back to defaults.
- `camera_frame` returns eye, target, up and clip planes for custom renderers. Its planes sit at 0.01 and 100 times the distance in perspective, and ±1000 times the distance from the target in orthographic. `bounds_frame` derives its planes from the bounds instead.
- `view_projection` computes in `f32`, so a target far from the origin loses precision. `sanitize` clamps each target component to 1e12.

## Picking and overlays

`view_of(camera, width, height)` builds a `View` for one image size and returns `ok = false` for non-positive or non-finite sizes. Coordinates start at the image's top-left corner, so subtract the element origin from pointer positions. `project` drops points closer than `View.near`. `unproject` returns an `f64` ray with unit direction. Intersect it against your scene geometry.

## Controller

The zero value is ready to use, but `slop` starts at 0, so a primary press counts as a click only when the pointer does not move at all. Set `slop` in pixels for touch or jittery input. `controller_event` returns `used` when it handles the event and `clicked` when a primary release finishes within `slop` pixels.

| Mode | Primary drag | Secondary drag | Wheel | Keys |
| --- | --- | --- | --- | --- |
| `Orbit` | Turn, or pan with Shift | Pan, or look and fly with `secondary_look` | Zoom | Arrows turn |
| `Fly` | Look | Look | Speed | WASDQE and arrows move, Shift is 4x |
| `Top` | Pan the ground | Pan the ground | Zoom | Arrows pan |

Middle drag matches secondary drag without `secondary_look`. `controller_set_mode` saves the pose on entering `Top` and restores it on leaving. Call `controller_tick` while its wait is non-negative, sleeping `wait_ms` between calls. Set `controller.fly.speed = fly_speed_for(bounds)` when the scene changes. Call `controller_release` if the element disappears mid-drag.

## Stage

- `request` is thread-safe and never blocks on the GPU. It keeps only the latest request. Publish a UI frame afterwards to wake the render thread. Keep rendering, uploads, image changes and teardown on the render thread.
- `Slot.View` displays the rendered scene. `Slot.Preview` displays the texture from `set_preview`, or white.
- Resizing renders into a replacement target and swaps it in only after drawing and publication succeed.
- If initialization fails, close the stage before trying again. If drawing fails after initialization, the stage waits for a new `request`, a call to `set_draws` or a change of look before retrying.
- `view_yield` lends `Slot.View` to another renderer. Call it only after `poll` has set `stage.ready`. While yielded, the stage neither renders nor publishes `Slot.View`. Publish your image with `desktop.render_set_image`, then call `view_reclaim` and keep your image alive until it returns `.SUCCESS`. `view_reclaim` republishes the stage's own image, and it returns `.ERROR_INITIALIZATION_FAILED` if the stage never became ready. A failed reclaim leaves the stage yielded.
- Meshes, textures and draw slices stay borrowed until the next `set_draws` or `close`. Call `set_draws(&stage, nil)` and check that `set_preview(&stage, render, nil)` succeeds before destroying resources. `set_preview` returns `.SUCCESS` only when `Slot.Preview` names the new view, so free the old texture only then.
- `close` resets the render-thread state, so the same `Stage` can open again. Set the draws again after reopening.

## Rendering

- Each `render` and upload waits for its GPU work to finish. A frame supports up to `MAX_DRAWS` (256) draws with `u16` indices.
- `Vertex` is 40 bytes. Shaders ignore `joints` and `weights`, so skin on the CPU before upload.
- `upload_meshes` is transactional. A rejected batch leaves all slots untouched.
- For `Draw.alpha`, `Opaque` ignores texture alpha. `Test` discards texels on the wrong side of `alpha_cutoff` and writes depth. `alpha_inclusive` chooses whether the cutoff itself is kept. `Blend` draws after the opaque draws, sorted back to front by view depth of the bounds centre, with no depth write. `Blend` discards texels only when `alpha_cutoff > 0`.
- `specular` and `shininess` apply to `Look.Portrait` only.
- `Look.Basic` uses fixed-direction Lambert shading. `Look.Portrait` shades in linear space with camera-following key, fill, ambient and rim lights plus specular highlights.
- Supported image transfer formats include `R8G8B8A8` and `B8G8R8A8` (`UNORM` and `SRGB`), and BC1, BC2 and BC3 (`UNORM` and `SRGB`). Enable `textureCompressionBC` on the Vulkan device for BC textures.
- If a fence wait fails after submit, the context holds the render thread. It retries the fence, then waits for the queue to idle, until one of them confirms completion or the device is lost. It never frees memory the GPU may still read.

## Shaders

Compiled SPIR-V ships beside the GLSL sources. Run `glslc` from the repository root to rebuild them.

```sh
glslc --target-env=vulkan1.0 -O viewport/mesh.vert -o viewport/mesh.vert.spv
glslc --target-env=vulkan1.0 -O viewport/mesh.frag -o viewport/mesh.frag.spv
```

## Tests

From the bifrost-ui root, run the device-independent suite. GPU tests skip unless `VIEWPORT_GPU=1`. Run them on one test thread.

```sh
odin test viewport -collection:bifrost=vendor/bifrost -vet -strict-style
VIEWPORT_GPU=1 odin test viewport -collection:bifrost=vendor/bifrost -vet -strict-style -define:ODIN_TEST_THREADS=1
```
