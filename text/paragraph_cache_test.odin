#+build !js
package ui_text

import bf "bifrost:."
import "core:strings"
import "core:testing"
import "../core"

// Builds one frame of a paragraph and reports whether the component replayed its cached labels.
@(private = "file")
para_cache_frame :: proc(gui: ^bf.UI, id: u64, text: string, style: bf.Style, max_lines := 0) -> (hit: bool) {
	paragraph_clamped(test_page(gui), core.dark_theme(), id, text, max_lines, style)
	bf.finish(gui)
	return gui.layout_cache.replaying
}

// The non-empty label values of the last frame, joined with "|".
@(private = "file")
para_cache_labels :: proc(gui: ^bf.UI) -> string {
	values := make([dynamic]string, context.temp_allocator)
	for item in gui.items do if item.value != "" do append(&values, item.value)
	return strings.join(values[:], "|", context.temp_allocator)
}

@(private = "file")
para_cache_text :: "alpha beta gamma delta epsilon zeta eta theta iota kappa"

// A box measures its width on paint, so a changed style width reaches the wrap one frame later.
// Until then the cached labels are still the right ones for the old width.
@(test)
paragraph_lines_replay_until_an_input_changes :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	narrow := bf.Style{width = 120}
	testing.expect(t, !para_cache_frame(&gui, 1, para_cache_text, narrow), "the first frame builds")
	wide_labels := para_cache_labels(&gui)
	testing.expect(t, para_cache_frame(&gui, 1, para_cache_text, narrow), "an identical frame replays")
	testing.expect_value(t, para_cache_labels(&gui), wide_labels)

	// The measured width lags one frame, so the old wrap replays and the new one rebuilds.
	narrower := bf.Style{width = 60}
	testing.expect(t, para_cache_frame(&gui, 1, para_cache_text, narrower), "the width lands a frame later, so the old wrap replays")
	testing.expect(t, !para_cache_frame(&gui, 1, para_cache_text, narrower), "the new wrap width rebuilds")
	narrow_labels := para_cache_labels(&gui)
	testing.expect(t, narrow_labels != wide_labels, "the narrower wrap changes the lines")
	testing.expect(t, para_cache_frame(&gui, 1, para_cache_text, narrower), "the new wrap replays")

	testing.expect(t, !para_cache_frame(&gui, 1, "one two", narrower), "new text rebuilds")
	testing.expect(t, para_cache_frame(&gui, 1, "one two", narrower), "the new text replays")
	testing.expect(t, !para_cache_frame(&gui, 1, "one two", bf.Style{width = 60, font_size = 20}), "a new font size rebuilds")
	testing.expect(t, !para_cache_frame(&gui, 1, "one two", bf.Style{width = 60, font_size = 20, bold = true}), "bold rebuilds")
	testing.expect(t, !para_cache_frame(&gui, 1, "one two", bf.Style{width = 60, font_size = 20, bold = true, mono = true}), "mono rebuilds")
	testing.expect(t, para_cache_frame(&gui, 1, "one two", bf.Style{width = 60, font_size = 20, bold = true, mono = true}), "the styled text replays")
}

@(test)
clamped_paragraph_reuses_the_ellipsis :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	narrow := bf.Style{width = 120}
	testing.expect(t, !para_cache_frame(&gui, 1, para_cache_text, narrow, 1), "a clamped paragraph builds")
	testing.expect(t, strings.has_suffix(para_cache_labels(&gui), "…"), "the last line ends in an ellipsis")
	testing.expect(t, para_cache_frame(&gui, 1, para_cache_text, narrow, 1))
	testing.expect(t, strings.has_suffix(para_cache_labels(&gui), "…"))

	fits := bf.Style{width = 640}
	testing.expect(t, !para_cache_frame(&gui, 2, "one", fits, 2), "the unclamped line builds")
	testing.expect(t, para_cache_frame(&gui, 2, "one", fits, 2), "text within max_lines replays")
	testing.expect_value(t, para_cache_labels(&gui), "one")
	testing.expect(t, !para_cache_frame(&gui, 2, "one", fits, 1), "a changed clamp rebuilds")
}

@(test)
paragraph_model_holds_no_text_between_frames :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	para_cache_frame(&gui, 1, para_cache_text, bf.Style{width = 120})
	state := bf.kept(&gui, 1, Para)
	testing.expect(t, state != nil, "the paragraph keeps its state")
	testing.expect_value(t, state.lines.text, "")
	testing.expect_value(t, state.lines.wrap, f32(120))
}
