# Viewport

The native desktop stage renders a scene to a Vulkan texture and displays it with `bf.image`. Its mesh uploads, texture bindings and render hooks require Vulkan, including MoltenVK on macOS. The package has no Metal or browser stage.

## When to use the bundled renderer

Use the stage for inspecting individual assets and small scenes. It accepts up to 256 draws per frame and uses 16-bit mesh indices. The caller skins vertices on the CPU. Uploads and draws wait for GPU completion on the render thread. That keeps the UI thread free while limiting how much GPU work can overlap. Transparent meshes are sorted by their bounds centers, so intersecting surfaces can blend in the wrong order.

For larger scenes or continuous animation, you can keep the [camera](#camera), [controller](#controller) and [picking math](#picking-and-overlays) while supplying your own renderer. If you already use the desktop stage, [lend its image slot](#stage-and-resource-lifetimes) to that renderer.

## Open a viewport

This window starts with an empty scene. The image fills the window, so multiply its logical dimensions by the pixel ratio when requesting a render target. Start with a zeroed `Stage` and keep it at a stable address until the threaded desktop app closes. Use the [quick start's Odin collections](../README.md#quick-start).

```odin
package main

import bf "shared:bifrost"
import "shared:bifrost/desktop"
import "shared:bifrost-ui/viewport"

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

`viewport.client` installs the stage's poll and close callbacks. To load meshes, supply your own `desktop.Render_Hooks` instead. Call `viewport.poll` on the render thread, then check `stage.ready` before creating GPU resources. Upload meshes and call `viewport.set_draws` on that render thread. Forward shutdown to `viewport.close`. Resources created for a stage belong to its Vulkan device and must be recreated after reopening.

For interactive views, keep the camera and controller on the UI thread. Give the image a stable ID, enable `focusable` and `aux_buttons`, and pass input to `controller_event` in the image's `on_event` handler. Pass the updated camera to `request` on each build. Call `controller_release` if the image disappears while a button is held. `Blur` also releases drags and fly keys.

## Camera

To frame an imported model, call `fit_bounds` with the viewport aspect ratio. It leaves a 10% margin. `frame_bounds` fits the vertical field of view alone, so a wide mesh can extend past the sides of a narrow panel.

Switching to `.Orthographic` preserves the apparent height at the target. For a plan view, call `top_down` after changing projection. Perspective and orthographic cameras have different pitch limits.

`camera_frame` sets clip distances relative to the target distance. Use `bounds_frame` when the scene needs tighter clip planes. `view_projection` uses `f32`, so keep the target near the origin to preserve precision.

## Picking and overlays

`view_of(camera, width, height)` builds a `View` for one image size and returns `ok = false` for non-positive or non-finite sizes. Coordinates start at the image's top-left corner, so subtract the element origin from pointer positions. `project` drops points closer than `View.near`. `unproject` returns an `f64` ray with unit direction. Your application intersects that ray with the meshes in your scene.

## Controller

The zero value is ready to use, but `slop` starts at 0, so a primary press counts as a click only when the pointer does not move at all. Set `slop` in pixels for touch or jittery input. `controller_event` returns `used` when it handles the event and `clicked` when a primary release finishes within `slop` pixels.

| Mode | Primary drag | Secondary drag | Wheel | Keys |
| --- | --- | --- | --- | --- |
| `Orbit` | Turn, or pan with Shift | Pan, or look and fly with `secondary_look` | Zoom | Arrows turn |
| `Fly` | Look | Look | Speed | WASDQE and arrows move, Shift is 4x |
| `Top` | Pan the ground | Pan the ground | Zoom | Arrows pan |

Middle drag matches secondary drag without `secondary_look`. `controller_set_mode` saves the pose on entering `Top` and restores it on leaving. While a fly key is held, pass the current time in milliseconds to `controller_tick`. Request a new view when `moved` is true. Schedule the next tick after `wait_ms` milliseconds, stopping when it returns a negative wait. Set `controller.fly.speed = fly_speed_for(bounds)` when the scene changes. Modified arrow shortcuts (Alt, Ctrl or Super) pass through to the application.

## Stage and resource lifetimes

`request` stores the latest size and camera. Calling it in the view is enough because publishing the frame wakes the renderer. For camera motion between UI updates, call `request` from a worker and then `desktop.render_wake(render)`. Keep the stage and render handle alive until that worker stops.

The render thread skips drawing when the camera and target size are unchanged and the scene is clean. After a successful draw, `poll` calls `desktop.render_redraw` to show the new image with the last UI draw list. A resize keeps the previous image visible until the new one is ready.

Keep meshes, textures and draw slices alive until the next `set_draws` or `close`. Before freeing a scene, clear its draws with `set_draws(&stage, nil)`. If a texture also appears in `Slot.Preview`, wait for `set_preview(&stage, render, nil)` to succeed before freeing it.

To lend `Slot.View` to another renderer, wait for `stage.ready`, call `view_yield` and publish the replacement with `desktop.render_set_image`. Keep the replacement alive until `view_reclaim` succeeds. A failed reclaim leaves the other renderer in charge of the slot.

The stage tries to initialize once per window. If that fails, initialization is not retried within that window. Close it and reopen with the stage hooks installed. After a draw failure, send a new request, change the look or call `set_draws` to retry. Reopening a closed stage requires supplying the draws again. By default the stage owns the render image-slot slice for the window lifetime, so keep `render.images` intact. Use `view_yield` and `view_reclaim` for temporary ownership of `Slot.View`.

## Host-owned image binding

For a host-owned `Render.images` slice, bind the stage instead. Preinitialize valid descriptors, then set distinct one-based `bind_view` and `bind_preview` indices, a nonzero `bind_generation` lease and `bind_current` pointing at the stable host generation. Leave `bind_current` nil for the default stage-owned path. The stage checks the lease and both indices before drawing or publishing and routes to `desktop.render_set_image`, so View and Preview updates keep their retire-then-swap order. Start never overwrites the host slice. Close never clears it.

Retire both descriptors and stop readers before closing or destroying the stage, or before reassigning the generation. A stale lease fails publication and keeps the old descriptors. Never free a stage image while a reader or the other descriptor may still name it.

## Meshes and materials

A frame accepts up to 256 draws with `u16` indices. Skin vertices on the CPU before upload. The shaders ignore joint indices and weights. If `upload_meshes` rejects a batch, it leaves the previous meshes intact.

Uploads and rendering wait for GPU completion. If a fence wait fails after submission, the render thread can block until the fence or queue confirms completion or the device is lost.

Use `Look.Basic` for fixed directional lighting. `Look.Portrait` moves the lights with the camera and uses `specular` and `shininess`. Textures can be RGBA8, BGRA8, BC1, BC2 or BC3 in UNORM or sRGB. BC formats require `textureCompressionBC` on the device.

| `Draw.alpha` | Behavior |
| --- | --- |
| `Opaque` | Ignore texture alpha. |
| `Test` | Keep texels above `alpha_cutoff` and write depth. Set `alpha_inclusive` to keep the cutoff value too. |
| `Blend` | Draw back to front by the depth of each mesh's bounds center, without writing depth. A positive cutoff also applies the alpha test. |

## Shaders

Compiled SPIR-V ships beside the GLSL sources. Run `glslc` from the repository root to rebuild them.

```sh
glslc --target-env=vulkan1.0 -O viewport/mesh.vert -o viewport/mesh.vert.spv
glslc --target-env=vulkan1.0 -O viewport/mesh.frag -o viewport/mesh.frag.spv
```
