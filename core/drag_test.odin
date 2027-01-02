#+test
#+build !js
package core

import "core:math"
import "core:testing"

@(test)
fit_range_keeps_spans_pads_flat_data_and_falls_back :: proc(t: ^testing.T) {
	for c in ([]struct {
		range: [2]f64,
		lo, hi: f64,
		want: [2]f64,
	} {
		{{1, 5}, 2, 6, {1, 5}},
		{{0, 0}, 2, 6, {2, 6}},
		{{5, 1}, 4, 4, {3, 5}},
		{{math.nan_f64(), 1}, max(f64), -max(f64), {0, 1}},
		{{}, -1e308, 1e308, {0, 1}},
	}) {
		testing.expect_value(t, fit_range(c.range, c.lo, c.hi), c.want)
	}
	span := fit_range({}, 1e20, 1e20)
	testing.expect(t, valid_span(span) && span[0] < 1e20 && span[1] > 1e20, "a large constant still gets a span")
}
