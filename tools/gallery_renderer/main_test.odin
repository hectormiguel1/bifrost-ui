#+test
package gallery_renderer

import "core:fmt"
import "core:mem"
import "core:testing"

WIDTH_LINE :: "const WIDTH = 900;"
HEIGHT_LINE :: "const HEIGHT = 520;"
SOURCE_HEAD :: "// Bifröst engine playground renderer. this demo has none.\n"
SOURCE_TAIL :: "the playground demo has no image textures"
SOURCE :: SOURCE_HEAD + WIDTH_LINE + "\n" + HEIGHT_LINE + "\n" + SOURCE_TAIL
EXPECTED :: HEADER +
           "// Gallery renderer. the gallery has none.\n" +
           "const WIDTH = 1440;\nconst HEIGHT = 900;\n" +
           "the gallery renderer supports no image textures"

// Rows: missing WIDTH, missing HEIGHT, duplicate WIDTH.
BAD_SOURCES :: []struct{ source, needle: string, found: int }{
	{SOURCE_HEAD + HEIGHT_LINE + "\n" + SOURCE_TAIL, WIDTH_LINE, 0},
	{SOURCE_HEAD + WIDTH_LINE + "\n" + SOURCE_TAIL, HEIGHT_LINE, 0},
	{SOURCE + "\n" + WIDTH_LINE, WIDTH_LINE, 2},
}

@(test)
transform_adds_the_header_and_every_rewrite :: proc(t: ^testing.T) {
	output, _, ok := transform_renderer(SOURCE)
	if ok {
		defer mem.delete(output)
	}
	testing.expect_value(t, output, EXPECTED)
}

@(test)
transform_requires_each_size_exactly_once :: proc(t: ^testing.T) {
	for bad in BAD_SOURCES {
		_, err_msg, ok := transform_renderer(bad.source)
		expected := fmt.aprintf("must contain exactly one `%s` (found %d)", bad.needle, bad.found)
		testing.expect_value(t, err_msg, expected)
		mem.delete(expected)
		if !ok {
			mem.delete(err_msg)
		}
	}
}
