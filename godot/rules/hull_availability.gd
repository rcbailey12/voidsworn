extends RefCounted
## Keep unreleased hulls available to explicit scenarios, but out of live rosters and yards.


static func is_released(hull: Dictionary) -> bool:
	return not hull.get("unreleased", false)


# A missing id is not released: an older save can name a hull that was later renamed or removed (issue 3634 R1 crash,
# Artoo on PR 3357 Dec 11). Dropping it here keeps every live yard and roster lookup (C.HULLS[id]) safe.
static func released_roster(roster: Array, hulls: Dictionary) -> Array:
	return roster.filter(func(id): return hulls.has(id) and is_released(hulls[id]))


static func live_factions(factions: Dictionary, hulls: Dictionary) -> Dictionary:
	var live := factions.duplicate()
	for id in factions:
		var faction: Dictionary = factions[id]
		if not faction.get("roster") is Array: continue
		var roster := released_roster(faction["roster"], hulls)
		if roster.size() == faction["roster"].size(): continue
		live[id] = faction.duplicate()
		live[id]["roster"] = roster
	return live
