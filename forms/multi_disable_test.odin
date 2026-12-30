#+build !js
package forms

import bf "bifrost:."
import "core:testing"
import "../core"

@(private = "file")
Trigger_Probe :: struct { clicks: int }

// Builds one multi-select at id 1. A disabled parent disables the trigger through inheritance.
@(private = "file")
multi_disable_build :: proc(gui: ^bf.UI, style: bf.Style, parent_disabled := false) {
	page := test_page(gui)
	host := page
	if parent_disabled do host = bf.div(page, {disabled = true})
	multi_select_field(host, core.dark_theme(), 1, {options = []string{"Alpha", "Beta"}, style = style})
	bf.finish(gui)
}

@(test)
multi_select_field_disable_closes_open_list_and_stays_closed :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	multi_disable_build(&gui, {})
	click(&gui, 1)
	multi_disable_build(&gui, {})
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "a click opens the list")

	multi_disable_build(&gui, {disabled = true})
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "disabling omits the open list")
	testing.expect(t, has(&gui, 1), "the trigger stays in the tree")

	multi_disable_build(&gui, {})
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "re-enabling leaves the list closed")

	click(&gui, 1)
	multi_disable_build(&gui, {})
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "a real click reopens after re-enable")
}

@(test)
multi_select_field_disabled_parent_closes_open_list :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	multi_disable_build(&gui, {})
	click(&gui, 1)
	multi_disable_build(&gui, {})
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "a click opens the list")

	multi_disable_build(&gui, {}, true)
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "a disabled parent omits the open list")

	click(&gui, 1)
	multi_disable_build(&gui, {}, true)
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "a click under a disabled parent does not open the list")

	multi_disable_build(&gui, {})
	testing.expect(t, !has(&gui, bf.sub(1, core.Part.Item, 0)), "enabling the parent leaves the list closed")
}

@(test)
multi_select_field_keeps_caller_trigger_click :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	probe: Trigger_Probe
	style := bf.Style{user = &probe, on_click = proc(user: rawptr, _: u64) {
		(cast(^Trigger_Probe)user).clicks += 1
	}}
	multi_disable_build(&gui, style)
	click(&gui, 1)
	multi_disable_build(&gui, style)
	testing.expect(t, probe.clicks == 1, "the caller's on_click still runs")
	testing.expect(t, has(&gui, bf.sub(1, core.Part.Item, 0)), "the widget's own click still opens the list")
}
