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

```odin
import bf "bifrost:."
import "bifrost:desktop"
import "path/to/bifrost-ui/viewport"

stage: viewport.Stage
controller: viewport.Controller
camera := viewport.DEFAULT_CAMERA

desktop.open_threaded(&app, options, viewport.client(&stage))

// In the view, on the main thread:
bf.image(root, u32(viewport.Slot.View), {
	id = 1, focusable = true, aux_buttons = true, on_event = on_event, grow = 1,
})
viewport.request(&stage, width_px, height_px, camera)

// In on_event:
used, clicked := viewport.controller_event(&controller, &camera, event)

// On the render thread, inside your desktop.Render_Hooks:
viewport.poll(render, &stage)
if stage.ready {
	viewport.upload_mesh(&stage.gpu, &mesh, vertices, indices)
	viewport.set_draws(&stage, draws)
}
```

An app that uploads meshes provides its own `desktop.Render_Hooks` and calls `viewport.poll` and `viewport.close` from them.

## Camera

- `frame_bounds` fits the bounding sphere to the vertical field of view. `fit_bounds` accounts for aspect ratio, adds a 10% margin and accepts a zero-size box.
- `projection = .Orthographic` matches the perspective height at the target so switching projections keeps scale. Set `pitch` for an elevated angle or call `top_down`. Call `top_down` again after changing projection because the pitch limits differ (1.55 rad in perspective, 1.5707 rad in orthographic).
- Drawing and projection sanitize non-finite camera fields back to defaults.
- `camera_frame` and `bounds_frame` return eye, target, up and clip planes for custom renderers. `view_projection` scales planes with distance (0.01 to 100 distances in perspective, 1,000 units around the eye in orthographic).
- `view_projection` uses `f32`; keep the target magnitude below roughly `1e6` times scene size.

## Picking and overlays

`view_of(camera, width, height)` builds a `View` for one image size. Coordinates start at the image's top-left corner, so subtract the element origin from pointer positions. `unproject` returns an `f64` ray; intersect it against your scene geometry.

## Controller

The zero value is ready to use. `controller_event` returns `used` when it handles the event and `clicked` when a primary release finishes within `slop` pixels.

| Mode | Primary drag | Secondary drag | Wheel | Keys |
| --- | --- | --- | --- | --- |
| `Orbit` | Turn, or pan with Shift | Pan, or look and fly with `secondary_look` | Zoom | Arrows turn |
| `Fly` | Look | Look | Speed | WASDQE and arrows move, Shift is 4x |
| `Top` | Pan the ground | Pan the ground | Zoom | Arrows pan |

Middle drag matches secondary drag without `secondary_look`. Switch modes with `controller_set_mode` to save and restore pose across `Top`. Call `controller_tick` while its wait is non-negative, set `controller.fly.speed = fly_speed_for(bounds)` on scene changes and call `controller_release` if the element disappears mid-drag.

## Stage

- `request` is thread-safe and never blocks on the GPU; publish a UI frame afterwards to wake the render thread. All other `Stage` procedures run on the render thread.
- `Slot.View` displays the rendered scene; `Slot.Preview` displays the preview texture from `set_preview` (or white).
- Resizing renders into a replacement target and swaps only after drawing and publication succeed.
- `view_yield` lends `Slot.View` to another renderer. Publish your image with `desktop.render_set_image` and call `view_reclaim` when finished, keeping your image alive until it returns `.SUCCESS`.
- Meshes, textures and draw slices stay borrowed until the next `set_draws`. Clear them with `set_draws(nil)` and `set_preview(nil)` before destroying resources and calling `close`.

## Rendering

- Each `render` and upload waits for GPU completion. A frame supports up to 256 draws with `u16` indices.
- `Vertex` is 40 bytes. Shaders ignore `joints` and `weights`; skin on the CPU before upload.
- `upload_meshes` is transactional: a rejected batch leaves all slots untouched.
- `Draw.alpha`: `Opaque` ignores texture alpha, `Test` discards below `alpha_cutoff`, `Blend` sorts back to front by bounds center.
- `Look.Basic` uses fixed-direction lambert shading. `Look.Portrait` shades in linear space with camera-following key, fill, ambient and rim lights plus specular highlights.
- Image uploads and downloads validate explicit transfer formats: `R8G8B8A8` / `B8G8R8A8` (`UNORM` and `SRGB`) and BC1/BC2/BC3 (`UNORM` and `SRGB`). Enable `textureCompressionBC` on the Vulkan device for BC textures.
- If a fence wait fails after submit, the context waits until idle or device loss rather than freeing memory the GPU may still read.

## Shaders

Compiled SPIR-V ships beside the GLSL sources. Rebuild with `glslc`:

```sh
glslc --target-env=vulkan1.0 -O viewport/mesh.vert -o viewport/mesh.vert.spv
glslc --target-env=vulkan1.0 -O viewport/mesh.frag -o viewport/mesh.frag.spv
```

## Tests

From the repository root, run the device-independent suite or opt into live Vulkan tests (one thread for GLFW):

```sh
odin test viewport -collection:bifrost=vendor/bifrost -vet -strict-style
VIEWPORT_GPU=1 odin test viewport -collection:bifrost=vendor/bifrost -vet -strict-style -define:ODIN_TEST_THREADS=1
```
