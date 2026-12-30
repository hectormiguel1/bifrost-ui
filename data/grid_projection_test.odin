#+build !js
package data

import bf "bifrost:."
import "bifrost:edit"
import "core:testing"
import "../core"
import "../testutil"

@(private = "file") Grid_Projection_Rig :: struct {
	gui:        bf.UI,
	edits:      [100][2]edit.Edit,
	order:      [100]int,
	keys:       [100]u64,
	rows:       int,
	projection: u64,
	keyed:      bool,
	selection:  Grid_Cell,
}

@(private = "file") grid_proj_destroy :: proc(r: ^Grid_Projection_Rig) {
	for &row in r.edits {
		for &e in row do edit.destroy(&e)
	}
	bf.destroy(&r.gui)
}

@(private = "file") grid_proj_build :: proc(r: ^Grid_Projection_Rig, id: u64, height: f32 = 140) {
	keys := r.keys[:r.rows] if r.keyed else nil
	data_grid(test_page(&r.gui), core.dark_theme(), id, {
		columns    = {{title = "A"}, {title = "B"}},
		rows       = r.rows,
		cell       = proc(user: rawptr, row, col: int) -> ^edit.Edit {
			r := cast(^Grid_Projection_Rig)user
			return &r.edits[r.order[row]][col]
		},
		selection  = &r.selection,
		user       = r,
		height     = height,
		row_keys   = keys,
		projection = r.projection,
	})
	bf.finish(&r.gui)
}

@(test)
data_grid_projection_reorder_preserves_selection_and_caller_override :: proc(t: ^testing.T) {
	id :: u64(810)
	r := Grid_Projection_Rig{
		gui = testutil.test_ui(t), rows = 3, projection = 1, keyed = true,
		order = {0 = 0, 1 = 1, 2 = 2}, keys = {0 = 10, 1 = 20, 2 = 30},
	}
	defer grid_proj_destroy(&r)

	// Positional IDs match legacy formula; keyed IDs are namespaced and stable by key+column.
	testing.expect_value(t, grid_cell_id(id, 2, 1, 0), bf.sub(id, core.Part.Item, u64(2)))
	keyed_cid := grid_cell_id(id, 2, 1, 0, r.keys[:3])
	testing.expect(t, keyed_cid != grid_cell_id(id, 2, 1, 0), "keyed cell ID must differ from positional ID")

	grid_proj_build(&r, id)
	field_20 := bf.sub(keyed_cid, core.Part.Field)
	testutil.click(&r.gui, field_20)
	testing.expect_value(t, r.selection, Grid_Cell{1, 0})
	testutil.type(&r.gui, "a")
	testing.expect_value(t, edit.value(&r.edits[1][0]), "a")

	// Reorder key 20 from row 1 to row 2 and bump projection.
	r.order = {0 = 2, 1 = 0, 2 = 1}
	r.keys = {0 = 30, 1 = 10, 2 = 20}
	r.projection = 2
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{2, 0})
	testing.expect_value(t, grid_cell_id(id, 2, 2, 0, r.keys[:3]), keyed_cid)
	testing.expect_value(t, bf.focused(&r.gui), field_20)
	testutil.type(&r.gui, "b")
	testing.expect_value(t, edit.value(&r.edits[1][0]), "ab")

	// Direct caller selection change on projection bump wins over preserved key.
	r.order = {0 = 1, 1 = 2, 2 = 0}
	r.keys = {0 = 20, 1 = 30, 2 = 10}
	r.projection = 3
	r.selection = Grid_Cell{1, 1}
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{1, 1})

	// Unchanged projection does not scan or remap selection even if keys shift.
	r.keys = {0 = 10, 1 = 20, 2 = 30}
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{1, 1})
}

@(test)
data_grid_projection_replacement_cancels_stale_focus_and_armed_row :: proc(t: ^testing.T) {
	id :: u64(820)
	r := Grid_Projection_Rig{gui = testutil.test_ui(t), rows = 100, projection = 1, keyed = true}
	defer grid_proj_destroy(&r)
	for i in 0 ..< 100 {
		r.order[i] = i
		r.keys[i] = u64(100 + i)
	}

	grid_proj_build(&r, id, height = 84)
	testing.expect(t, bf.focus(&r.gui, id))
	testutil.key(&r.gui, .End)
	testing.expect_value(t, r.selection, Grid_Cell{99, 0})
	testing.expect_value(t, bf.focused(&r.gui), id)

	rows_state := bf.kept(&r.gui, id, core.Rows)
	testing.expect(t, rows_state != nil)
	rows_state.armed = 99

	// Same-length replacement with same edit slot addresses and bumped projection.
	for i in 0 ..< 100 do r.keys[i] = u64(500 + i)
	r.projection = 2
	grid_proj_build(&r, id, height = 84)
	testing.expect_value(t, bf.focused(&r.gui), id)
	testing.expect_value(t, rows_state.armed, -1)
	testutil.type(&r.gui, "z")
	testing.expect_value(t, edit.value(&r.edits[99][0]), "")
}

@(test)
data_grid_projection_unchanged_key_click_and_edit :: proc(t: ^testing.T) {
	id :: u64(830)
	r := Grid_Projection_Rig{
		gui = testutil.test_ui(t), rows = 3, projection = 1, keyed = true,
		order = {0 = 0, 1 = 1, 2 = 2}, keys = {0 = 11, 1 = 22, 2 = 33},
	}
	defer grid_proj_destroy(&r)

	grid_proj_build(&r, id)
	cell_22_1 := grid_cell_id(id, 2, 1, 1, r.keys[:3])
	field_22_1 := bf.sub(cell_22_1, core.Part.Field)
	testutil.click(&r.gui, field_22_1)
	testing.expect_value(t, r.selection, Grid_Cell{1, 1})
	testutil.type(&r.gui, "ok")
	testing.expect_value(t, edit.value(&r.edits[1][1]), "ok")

	// Rebuild with unchanged projection keeps focus and edits the same keyed cell.
	grid_proj_build(&r, id)
	testing.expect_value(t, r.selection, Grid_Cell{1, 1})
	testing.expect_value(t, bf.focused(&r.gui), field_22_1)
	testutil.type(&r.gui, "!")
	testing.expect_value(t, edit.value(&r.edits[1][1]), "ok!")

	// Positional mode stays intact when row_keys is nil.
	r.keyed = false
	r.projection = 0
	grid_proj_build(&r, id)
	pos_field := bf.sub(bf.sub(id, core.Part.Item, u64(0)), core.Part.Field)
	testutil.click(&r.gui, pos_field)
	testing.expect_value(t, r.selection, Grid_Cell{0, 0})
	testutil.type(&r.gui, "p")
	testing.expect_value(t, edit.value(&r.edits[0][0]), "p")
	r.projection = 2
	grid_proj_build(&r, id)
	testing.expect(t, bf.focused(&r.gui) != pos_field)
	testutil.type(&r.gui, "wrong")
	testing.expect_value(t, edit.value(&r.edits[0][0]), "p")
}
