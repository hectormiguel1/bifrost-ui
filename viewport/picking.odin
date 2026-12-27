// World to pixel and back, for overlays and picking. Uses f64, so large targets keep their precision.
package viewport

import "core:math"
import "core:math/linalg"

// A camera's basis for one image size. Matches view_projection. Pixels start at the top left of the image.
View :: struct {
	eye, right, up, forward: [3]f64,
	half:                    [2]f64, // half the image, in world units (orthographic) or per unit of depth (perspective)
	size:                    [2]f64, // pixels
	near:                    f64, // project drops points closer than this; callers may lower it
	orthographic:            bool,
}

Ray :: struct {
	origin, direction: [3]f64, // direction has length 1
}

// Sanitizes the camera. False when width or height is not a positive finite number.
view_of :: proc(c: Camera, width, height: f32) -> (v: View, ok: bool) {
	if !finite(width) || !finite(height) || width <= 0 || height <= 0 do return
	s := sanitize(c)
	yaw, pitch, distance := f64(s.yaw), f64(s.pitch), f64(s.distance)
	sy, cy, sp, cp := math.sin(yaw), math.cos(yaw), math.sin(pitch), math.cos(pitch)
	v.forward = {-cp * sy, -sp, -cp * cy}
	v.right = {cy, 0, -sy}
	v.up = {-sp * sy, cp, -sp * cy}
	v.eye = linalg.array_cast(s.target, f64) - v.forward * distance
	v.orthographic = s.projection == .Orthographic
	v.half.y = math.tan(f64(s.fov_y) * 0.5) * (distance if v.orthographic else 1)
	v.half.x = v.half.y * f64(safe_aspect(width / height))
	v.size = {f64(width), f64(height)}
	v.near = distance * (-ORTHO_DEPTH if v.orthographic else 0.01)
	return v, true
}

// Camera space: x right, y up, z depth.
@(private) to_camera :: proc(v: View, p: [3]f32) -> [3]f64 {
	rel := linalg.array_cast(p, f64) - v.eye
	return {linalg.dot(rel, v.right), linalg.dot(rel, v.up), linalg.dot(rel, v.forward)}
}

@(private) to_pixels :: proc(v: View, p: [3]f64) -> [2]f64 {
	n := p.xy / (v.half * (1 if v.orthographic else p.z))
	return {(1 + n.x) * 0.5, (1 - n.y) * 0.5} * v.size
}

@(private) valid_view :: proc(v: View) -> bool {
	return finite(v.size.x) && finite(v.size.y) && v.size.x > 0 && v.size.y > 0 &&
		finite(v.half.x) && finite(v.half.y) && v.half.x > 0 && v.half.y > 0 &&
		finite3(v.eye) && finite3(v.right) && finite3(v.up) && finite3(v.forward) &&
		finite(v.near) && (v.orthographic || v.near > 0) && linalg.length2(v.forward) > 0
}

// px may lie outside the image. False for an invalid view, a point closer than near, or one with no finite pixel.
project :: proc(v: View, p: [3]f32) -> (px: [2]f32, depth: f32, ok: bool) {
	if !valid_view(v) do return
	at := to_camera(v, p)
	if !(at.z >= v.near) do return
	px = linalg.array_cast(to_pixels(v, at), f32)
	if !finite(px.x) || !finite(px.y) do return {}, 0, false
	return px, f32(at.z), true
}

// The visible part of the segment a to b in pixels, cut at the near plane and then at the image edges.
project_segment :: proc(v: View, a, b: [3]f32) -> (pa, pb: [2]f32, ok: bool) {
	if !valid_view(v) || !finite3(a) || !finite3(b) do return
	ca, cb := to_camera(v, a), to_camera(v, b)
	if ca.z < v.near && cb.z < v.near do return
	if ca.z < v.near do ca = linalg.lerp(cb, ca, (cb.z - v.near) / (cb.z - ca.z))
	if cb.z < v.near do cb = linalg.lerp(ca, cb, (ca.z - v.near) / (ca.z - cb.z))
	p := to_pixels(v, ca)
	d := to_pixels(v, cb) - p
	if !finite(p.x) || !finite(p.y) || !finite(d.x) || !finite(d.y) do return
	// Liang-Barsky.
	t0, t1 := f64(0), f64(1)
	for i in 0 ..< 2 {
		if d[i] == 0 {
			if p[i] < 0 || p[i] > v.size[i] do return
			continue
		}
		e0, e1 := -p[i] / d[i], (v.size[i] - p[i]) / d[i]
		t0, t1 = max(t0, min(e0, e1)), min(t1, max(e0, e1))
	}
	if !(t0 <= t1) do return
	pa, pb = linalg.array_cast(p + d * t0, f32), linalg.array_cast(p + d * t1, f32)
	if !finite(pa.x) || !finite(pa.y) || !finite(pb.x) || !finite(pb.y) do return {}, {}, false
	return pa, pb, true
}

// The world ray under a pixel. It starts at the eye in perspective and on the near plane in orthographic, so a hit
// in front of the camera always has a positive parameter. False for an invalid view or a non-finite pixel.
unproject :: proc(v: View, px: [2]f32) -> (ray: Ray, ok: bool) {
	if !valid_view(v) || !finite(px.x) || !finite(px.y) do return
	n := linalg.array_cast(px, f64) / v.size * 2 - 1
	offset := v.right * (n.x * v.half.x) - v.up * (n.y * v.half.y)
	if v.orthographic {
		origin := v.eye + offset + v.forward * v.near
		dir := linalg.normalize(v.forward)
		if !finite3(origin) || !finite3(dir) do return
		return {origin, dir}, true
	}
	dir := linalg.normalize(v.forward + offset)
	if !finite3(dir) do return
	return {v.eye, dir}, true
}
