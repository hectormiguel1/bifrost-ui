package ui

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"

@(test)
password_field_masks_enabled_and_disabled_input :: proc(t: ^testing.T) {
	gui := test_ui(t)
	defer bf.destroy(&gui)
	th := dark_theme()
	e, disabled := edit.Edit{}, edit.Edit{}
	defer edit.destroy(&e)
	defer edit.destroy(&disabled)
	edit.insert(&e, "sécret🙂")
	edit.insert(&disabled, "locked🙂")

	build :: proc(gui: ^bf.UI, th: Theme, e, disabled: ^edit.Edit) -> (Field_Parts, Field_Parts) {
		page := test_page(gui, 420, 180)
		a := password_field(page, th, 71, e, {label = "Password", style = {width = 260}})
		b := password_field(page, th, 72, disabled, {label = "Disabled password", style = {width = 260, disabled = true}})
		bf.finish(gui)
		return a, b
	}
	active, off := build(&gui, th, &e, &disabled)
	testing.expect(t, active.field.index >= 0 && off.field.index >= 0)
	testing.expect_value(t, gui.items[active.field.index].value, "*******")
	testing.expect_value(t, gui.items[off.field.index].value, "*******")
	testing.expect(t, !gui.items[active.field.index].style.disabled && gui.items[off.field.index].style.disabled, "disabled state is applied to masked field")

	click(&gui, 71)
	type(&gui, "x")
	testing.expect_value(t, edit.value(&e), "sécret🙂x")
	click(&gui, 72)
	type(&gui, "y")
	testing.expect_value(t, edit.value(&disabled), "locked🙂")
	active, off = build(&gui, th, &e, &disabled)
	testing.expect_value(t, gui.items[active.field.index].value, "********")
	testing.expect_value(t, gui.items[off.field.index].value, "*******")
}
