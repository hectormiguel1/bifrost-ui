#+build !js
package overlays

import "core:testing"

@(test)
rank_commands_reuses_an_unchanged_query :: proc(t: ^testing.T) {
	p: Popup
	defer delete(p.ranked)
	items := []Option{{label = "Open File"}, {label = "Other", description = "Open recent"}}
	rank_commands(&p, items, "op")
	key := p.fuzzy_key
	testing.expect(t, p.fuzzy_cached)
	testing.expect_value(t, len(p.ranked), 2)
	expected_score, _ := fuzzy_score("op", "Open File")

	p.ranked[0].score += 1000
	rank_commands(&p, items, "op")
	testing.expect_value(t, p.fuzzy_key, key)
	testing.expect_value(t, p.ranked[0].score, 1000 + expected_score)
}

@(test)
rank_commands_invalidates_changed_inputs :: proc(t: ^testing.T) {
	p: Popup
	defer delete(p.ranked)
	items := []Option{{label = "Alpha Beta"}, {label = "Other", description = "Open recent"}}
	rank_commands(&p, items, "ab")
	key := p.fuzzy_key
	testing.expect(t, len(p.ranked) == 1 && p.ranked[0].index == 0)

	items[0].label = "Nothing"
	rank_commands(&p, items, "ab")
	testing.expect(t, p.fuzzy_key != key && len(p.ranked) == 0)

	items[1].description = "Alpha Beta"
	rank_commands(&p, items, "ab")
	key = p.fuzzy_key
	testing.expect(t, len(p.ranked) == 1 && p.ranked[0].index == 1)

	items[1].category = "About"
	rank_commands(&p, items, "ab")
	testing.expect(t, p.fuzzy_key != key && len(p.ranked) == 1)
	key = p.fuzzy_key

	items[0], items[1] = items[1], items[0]
	rank_commands(&p, items, "ab")
	testing.expect(t, p.fuzzy_key != key && len(p.ranked) == 1 && p.ranked[0].index == 0)
	key = p.fuzzy_key

	rank_commands(&p, items, "zz")
	testing.expect(t, p.fuzzy_key != key && len(p.ranked) == 0)

	rank_commands(&p, items, "ab")
	items[0].separator = true
	key = p.fuzzy_key
	rank_commands(&p, items, "ab")
	testing.expect(t, p.fuzzy_key != key && len(p.ranked) == 0)
}
