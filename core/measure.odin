package core

import bf "shared:bifrost"

// The size a box was last painted at. A widget that sizes itself from it builds against it on the next frame.
Measured :: struct {
	w, h: f32,
}

// Records one side of a painted box. A change asks for another frame.
measure :: proc(c: bf.Canvas, side: ^f32, size: f32) {
	if side^ != size {
		side^ = size
		bf.notify(c.ui)
	}
}

// A paint that records the width. user is a ^Measured.
measure_hook :: proc(c: bf.Canvas, user: rawptr) {
	measure(c, &(cast(^Measured)user).w, c.bounds.w)
}
