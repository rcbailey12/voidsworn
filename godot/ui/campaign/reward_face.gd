extends RefCounted
## Issues 4525 and 4595: the one reader for a reward card's mark, figures and short line (REWARD_FACE in
## campaign_tables.json). The table names an effect and how to print it, so every number comes from the live effect row and
## is never typed twice. A second figure (fig2) stands on its own pill when the rule has a second effect worth a look, or
## when a rarer copy adds one. The hover is the full text the game already has. Checked by ui/test/reward_face_test.gd.

# family: "boon" (a protocol, with its rarity), "perk" or "refit". C is the campaign.
# {icon, on, figure, pills, short, hover}: icon and on are keel_icons.gd names, and on (the corner mark) may be "". pills
# is [{text, tone}], one or two, and figure is the first one's text. short is "" when the pills say it all.
static func of(C, family: String, id: String, rarity := 0) -> Dictionary:
	var fx: Dictionary
	var full: String
	match family:
		"boon":
			fx = C.BOON_FX[id][rarity]
			full = C.BOON_D[id][rarity]
		"perk":
			fx = C.PERKS[id]["fx"]
			full = C.PERKS[id]["d"]
		"refit":
			fx = C.MODULES[id]["fx"]
			full = C.MODULES[id]["d"]
	var row: Dictionary = C.REWARD_FACE.get(family + ":" + id, {})
	if row.is_empty():   # a gap still leaves the player a card with its full text
		push_error("REWARD_FACE has no row for %s:%s" % [family, id])
		return {"icon": "", "on": "", "figure": "", "pills": [], "short": full, "hover": full}
	var face := row.merged(row.get("tier", {}).get(str(rarity), {}), true)   # with what a Rare or Epic copy says differently
	var said := pills(face, func(fig: Dictionary) -> String: return figure(fig, fx))
	var result := {"icon": face["icon"], "on": face.get("on", ""), "figure": said[0]["text"], "pills": said, "short": face["short"], "hover": full}
	if family == "boon":
		if C.BOONS[id].has("duo"):
			result["pair"] = C.BOONS[id]["duo"].map(func(core): return Color(C.PATRONS[core]["col"]))
		match id:
			"d_hunter", "r_jink": result["steps"] = {"solid": 3}
			"r_burn": result["steps"] = {"solid": 3, "ghosts": int(fx["speed"])}
			"r_mom":
				# The battle counts the first four hexes this turn (rules.gd, momPct).
				const LIMIT := 4
				result["steps"] = {"solid": LIMIT, "peak": "+" + _pct(fx["momPct"] * LIMIT) + " max dmg"}
	return result


# A row's one or two figures as pills. print_fig turns a fig cell into words. A tone is one of the kit's PILL_TONES, and a
# row leaves it out for a plain gain.
static func pills(row: Dictionary, print_fig: Callable) -> Array:
	var out := []
	for at in ["", "2"]:
		if row.has("fig" + at): out.append({"text": print_fig.call(row["fig" + at]), "tone": StringName(row.get("tone" + at, "good"))})
	return out


# fig: {fix} is printed as it stands. Else k names the effect, as the format, u the unit ("wing|wings" is one and many),
# x a whole number the rules multiply the effect by, and plus a second effect the rules add to it.
static func figure(fig: Dictionary, fx: Dictionary) -> String:
	if fig.has("fix"): return fig["fix"]
	if not fx.has(fig["k"]):
		push_error("REWARD_FACE names a missing effect: %s" % fig["k"])
		return ""
	var v := float(fx[fig["k"]]) * float(fig.get("x", 1)) + float(fx.get(fig.get("plus", ""), 0))
	var n := ""
	match fig["as"]:
		"pct+": n = "+" + _pct(v)
		"pct-": n = "-" + _pct(v)
		"pct": n = _pct(v)
		"pts+": n = "+%d%%" % roundi(v)
		"add": n = "+%d" % roundi(v)
		"sub": n = "-%d" % roundi(v)
		"flat": n = "%d" % roundi(v)
	var units: PackedStringArray = str(fig["u"]).split("|")
	return n + " " + units[0 if units.size() == 1 or roundi(v) == 1 else 1]


# A fraction as a percent. A half stays ("37.5%"); anything else is a whole number.
static func _pct(v: float) -> String:
	var p := v * 100.0
	var half := roundf(p * 2.0) / 2.0
	if absf(p - half) < 0.01 and half != floorf(half): return "%.1f%%" % half
	return "%d%%" % roundi(p)
