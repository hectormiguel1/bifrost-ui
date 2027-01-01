// Pointer and key input for a Camera: orbit, pan, zoom, fly and a locked view from above.
package viewport

import "core:math"
import "shared:bifrost/input"

ORBIT_RATE :: 0.01 // radians per dragged pixel
KEY_ORBIT :: 0.05 // radians per arrow key press
KEY_PAN :: 24 // pixels of drag per arrow key press in Top mode
WHEEL_ZOOM :: 0.1 // zoom exponent per wheel step
FLY_TICK_MS :: f64(16) // wait between ticks while a fly key is held
HOME_YAW :: 30 * math.RAD_PER_DEG // pose on leaving Top when no usable one was saved
HOME_PITCH :: 25 * math.RAD_PER_DEG

Mode :: enum u8 {
	Orbit, // drag turns about the target; shift, middle or secondary drag pans; arrows turn
	Fly, // drag looks about the eye; WASDQE and arrows move; wheel sets the speed
	Top, // looks straight down; drag and arrows pan across the ground
}

Drag :: enum u8 {
	None,
	Press, // primary button down, still within slop
	Turn,
	Pan,
	Look, // secondary drag in Orbit mode with secondary_look: fly until released
}

// The zero value is ready to use.
Controller :: struct {
	mode:           Mode, // change with controller_set_mode
	secondary_look: bool, // a secondary drag in Orbit mode looks and flies instead of panning
	slop:           f32, // pixels a primary press may move and still be a click
	fly:            Fly, // speed 0 flies at FLY_SPEED; fly_speed_for gives one that suits the scene
	drag:           Drag,
	button:         input.Button, // the button that started drag
	last:           [2]f32,
	saved:          [2]f32, // yaw and pitch before Top
	tick_ms:        f64, // 0 while no fly key is held
}

@(private) flying :: proc(k: ^Controller) -> bool { return k.mode == .Fly || k.drag == .Look }
@(private) fly_speed :: proc(f: Fly) -> f32 { return f.speed if finite(f.speed) && f.speed > 0 else FLY_SPEED }
@(private) within_slop :: proc(k: ^Controller, ev: input.Event) -> bool {
	d := [2]f32{ev.x, ev.y} - k.last
	return d == {} || d.x * d.x + d.y * d.y < k.slop * k.slop
}

// Ends any drag and lets go of the fly keys. Call it when the element loses its capture without an Up or Blur.
controller_release :: proc(k: ^Controller) {
	k.drag = .None
	k.fly.held, k.fly.fast = {}, false
	k.tick_ms = 0
}

// Entering Top saves yaw and pitch, leaving it restores them. Target and distance stay.
controller_set_mode :: proc(k: ^Controller, c: ^Camera, mode: Mode) {
	controller_release(k)
	if k.mode == .Top && mode != .Top {
		c.yaw, c.pitch = k.saved.x, k.saved.y
		if abs(c.pitch) > PITCH_LIMIT - 0.05 do c.yaw, c.pitch = HOME_YAW, HOME_PITCH
	} else if k.mode != .Top && mode == .Top {
		k.saved = {c.yaw, c.pitch}
	}
	if mode == .Top do top_down(c)
	k.mode = mode
}

// used is true for an event the camera took, so it should not reach parents. clicked is true on the release of a
// primary press that never became a drag. Alt, Ctrl and Super keys pass through as shortcuts.
controller_event :: proc(k: ^Controller, c: ^Camera, ev: input.Event) -> (used, clicked: bool) {
	c^ = sanitize(c^)
	#partial switch ev.kind {
	case .Blur:
		controller_release(k)
	case .Down:
		if k.drag == .Look do controller_release(k)
		k.button, k.last = ev.button, {ev.x, ev.y}
		k.drag = .Pan
		if ev.button == .Primary && !ev.shift do k.drag = .Press
		if ev.button == .Secondary && k.secondary_look && k.mode == .Orbit do k.drag = .Look
		return true, false
	case .Move:
		if k.drag == .None do return
		if k.drag == .Press {
			// last still holds the press position, so the first turn covers the slop too.
			if within_slop(k, ev) do return true, false
			k.drag = .Turn
		}
		d := [2]f32{ev.x, ev.y} - k.last
		k.last = {ev.x, ev.y}
		switch {
		case flying(k):                  fly_look(c, d.x, d.y)
		case k.mode == .Top:             pan_ground(c, d.x, d.y)
		case k.drag == .Pan || ev.shift: pan(c, d.x, d.y)
		case:                            orbit(c, d.x * ORBIT_RATE, d.y * ORBIT_RATE)
		}
		return true, false
	case .Up:
		if k.drag == .None || ev.button != k.button do return
		clicked = k.drag == .Press && within_slop(k, ev)
		if k.drag == .Look do controller_release(k)
		k.drag = .None
		return true, clicked
	case .Scroll:
		if k.mode == .Fly do k.fly.speed = fly_speed_wheel(fly_speed(k.fly), ev.dy)
		else do zoom(c, math.exp(-ev.dy * WHEEL_ZOOM))
		return true, false
	case .Key_Down, .Key_Up:
		return controller_key(k, c, ev), false
	}
	return
}

@(private) controller_key :: proc(k: ^Controller, c: ^Camera, ev: input.Event) -> bool {
	if ev.kind == .Key_Down && ev.key == .Escape {
		if k.drag == .None && k.fly.held == {} do return false
		controller_release(k)
		return true
	}
	shortcut := ev.alt || ev.ctrl || ev.super
	if flying(k) {
		k.fly.fast = ev.shift
		if key, ok := fly_key(ev.key, k.mode == .Fly); ok {
			if ev.kind == .Key_Up { k.fly.held -= {key}; return true }
			if !shortcut { k.fly.held += {key}; return true }
		}
	}
	if ev.kind == .Key_Up || shortcut do return false
	step: [2]f32
	#partial switch ev.key {
	case .Left:  step.x = -1
	case .Right: step.x = 1
	case .Up:    step.y = -1
	case .Down:  step.y = 1
	case:        return false
	}
	if k.mode == .Top do pan_ground(c, -step.x * KEY_PAN, -step.y * KEY_PAN)
	else do orbit(c, step.x * KEY_ORBIT, step.y * KEY_ORBIT)
	return true
}

@(private) fly_key :: proc(key: input.Key, arrows: bool) -> (Fly_Key, bool) {
	#partial switch key {
	case .W: return .Forward, true
	case .S: return .Back, true
	case .A: return .Left, true
	case .D: return .Right, true
	case .E: return .Up, true
	case .Q: return .Down, true
	case .Up:    return .Forward, arrows
	case .Down:  return .Back, arrows
	case .Left:  return .Left, arrows
	case .Right: return .Right, arrows
	}
	return {}, false
}

// Moves the camera by the held fly keys. Returns whether it moved and the wait until the next tick, -1 for none.
controller_tick :: proc(k: ^Controller, c: ^Camera, now_ms: f64) -> (moved: bool, wait_ms: f64) {
	if !flying(k) || k.fly.held == {} {
		k.tick_ms = 0
		return false, -1
	}
	dt := FLY_TICK_MS if k.tick_ms == 0 else now_ms - k.tick_ms
	k.tick_ms = now_ms
	f := k.fly
	f.speed = fly_speed(f)
	return fly_step(c, f, f32(dt / 1000)), FLY_TICK_MS
}
