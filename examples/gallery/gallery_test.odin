#+test
#+build !js
package gallery

import bf "shared:bifrost"
import "../../testutil"
import "core:testing"

gallery_frame :: proc(gui: ^bf.UI, g: ^Gallery) {
	gallery_view(bf.begin(gui, WINDOW_W, WINDOW_H), g)
	_ = bf.finish(gui)
}

@(test)
sidebar_navigation_clicks :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)

	g: Gallery
	gallery_init(&g)
	defer gallery_destroy(&g)
	gallery_frame(&gui, &g)

	testutil.click(&gui, ID_THEME_TOGGLE)
	gallery_frame(&gui, &g)
	testing.expect(t, g.light, "light toggle turns on")

	for i in 0 ..< len(PAGES) {
		testutil.click(&gui, ID_NAV_BASE + u64(i))
		testing.expect_value(t, g.page, i)
		gallery_frame(&gui, &g)
		testing.expect_value(t, g.page, i)
		testing.expect(t, g.light, "light theme persists across navigation")
		// Sidebar label and page header both show the page title.
		testing.expect(t, testutil.shown(&gui, PAGES[i]) >= 2, "page title rendered")
	}

	testutil.click(&gui, ID_NAV_BASE)
	gallery_frame(&gui, &g)
	testing.expect_value(t, g.page, 0)
	testing.expect(t, testutil.shown(&gui, PAGES[0]) >= 2, "returned to Trees")
	testing.expect(t, g.light, "light theme persists after returning to Trees")
}

@(test)
files_page_shows_project_root :: proc(t: ^testing.T) {
	gui := testutil.test_ui(t)
	defer bf.destroy(&gui)

	g: Gallery
	gallery_init(&g)
	defer gallery_destroy(&g)
	gallery_frame(&gui, &g)

	testutil.click(&gui, ID_NAV_BASE + 1)
	for _ in 0 ..< 3 do gallery_frame(&gui, &g)

	testing.expect_value(t, PAGES[g.page], "Files")
	testing.expect_value(t, g.files.browser.current_dir, FILES_ROOT)
	testing.expect(t, testutil.shown(&gui, "README.md") >= 1, "README.md listed")
	testing.expect(t, testutil.shown(&gui, "assets") >= 1, "assets folder listed")
}
