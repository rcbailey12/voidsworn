# Issue 2464 (RC10, Codex sol review of PR 2473): the one lookup for what the game calls a terrain or blocker kind, read
# from the rules tables' TERRAIN_INFO (its "one" and "many" nouns, its "fx" words) and TERRAIN_ALIAS (a solid hole's kind,
# such as "asteroid", to its terrain code). The hex tooltip, the terrain key, the blocked-move line, the firing tooltip and
# the wreck log all name things through here, so a single rock hex says "the asteroid" and two say "asteroids". Words
# only: nothing here reaches a rules result.
extends RefCounted


static func _info(tb: Dictionary, kind: String) -> Dictionary:
	var k := str(tb.get("TERRAIN_ALIAS", {}).get(kind, kind))
	var info = tb.get("TERRAIN_INFO", {}).get(k, null)
	return info if info is Dictionary else {}


# the noun for n of this kind ("asteroid", "asteroids"); a kind the table does not know keeps its own word
static func noun(tb: Dictionary, kind: String, n := 1) -> String:
	var info := _info(tb, kind)
	var one := str(info.get("one", str(info.get("n", kind)).to_lower())) if not info.is_empty() else kind
	if n == 1:
		return one
	return str(info.get("many", one + "s"))


# what the kind does, in the table's words ("Blocks movement and line of fire.")
static func does(tb: Dictionary, kind: String) -> String:
	return str(_info(tb, kind).get("fx", ""))


static func hole_does(tb: Dictionary, kind: String) -> String:
	return str(_info(tb, kind).get("hole_fx", ""))


# the terrain code a kind counts as (a solid hole's "asteroid" is rock), so mixed blockers of one look count together
static func canon(tb: Dictionary, kind: String) -> String:
	return str(tb.get("TERRAIN_ALIAS", {}).get(kind, kind))


# the firing tooltip's blocker list: kinds counted after their aliases resolve, in first-seen order, each named in the
# singular or plural ("the marked asteroid", "2 marked asteroids"); special names a kind the table does not word itself
# (the dead star's run name)
static func marked(tb: Dictionary, kinds: Array, special := {}) -> PackedStringArray:
	var counts := {}
	var order: Array = []
	for k in kinds:
		var c := canon(tb, str(k))
		if not counts.has(c):
			counts[c] = 0
			order.append(c)
		counts[c] = int(counts[c]) + 1
	var out := PackedStringArray()
	for c in order:
		var n := int(counts[c])
		var word: String = str(special[c]) if special.has(c) else noun(tb, c, n)
		out.append(("the marked %s" % word) if n == 1 else ("%d marked %s" % [n, word]))
	return out


# the line the log shows when a hull becomes a wreck: its name, then what a wreck does, in the table's words
static func wreck_line(tb: Dictionary, ship_name: String) -> String:
	return ("The wreck of %s breaks into tumbling wreckage. %s" % [ship_name, does(tb, "hulk")]).strip_edges()
