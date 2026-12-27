extends RefCounted
# Issue 1454 part REF-1: the in-game rules reference. Every number on the page is read from the live rules tables
# (res://rules/data/tables.json) through the rules port itself (Rules.derive, Rules.nameWeapons, the same calls a battle
# makes), never typed here. The page sits in How to play under "Rules reference". It uses the shared orders kit roles
# (screen "Help") for its words. Issue 3894 run 1 (R585): its section heads and row hairlines are the Tier 3 kit's
# (T3.section_head over a fine engraved tick rule, the setting row's hairline), the utility style. The How to play frame
# and topic tabs around it live in campaign_ui.gd and move to the kit when the open desk, shipyard and map PRs land.

const Rules := preload("res://rules/rules.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")

const TOPIC := "Rules reference"

static var _rules: RefCounted = null


static func clear_static() -> void:
	_rules = null


# One verified rules instance with no run loaded, so every ship and gun reads at Mark I with no modules, perks or relics.
static func rules() -> RefCounted:
	if _rules == null:
		var r: RefCounted = Rules.new()
		if str(r.load_tables(Rules.TABLES_PATH)) != "":
			return null
		_rules = r
	return _rules


static func _n(v: Variant) -> String:
	var f := float(v)
	return str(int(f)) if is_equal_approx(f, roundf(f)) else str(snappedf(f, 0.1))


static func _pct(v: Variant) -> String:
	return str(int(roundf(float(v) * 100.0))) + "%"


static func _signed(v: Variant) -> String:
	var f := float(v)
	return ("+" if f > 0.0 else "-" if f < 0.0 else "") + _n(absf(f))


# A weapon as the battle sees it at Mark I: faction name, faction trait applied.
static func weapon(r: RefCounted, fac: String, id: String) -> Dictionary:
	var w: Dictionary = r.mkWeapon(id, "F", {})
	r.nameWeapons(fac, [w])
	return w


static func weapon_value(w: Dictionary) -> String:
	return "%s x %s" % [_n(w["shots"]), _n(w["dmg"])]


# with_trait false leaves the trait out: the faction group's lead states a trait that several guns share once (issue 1454
# run 1b, Neon: no sentence repeated row after row).
static func weapon_detail(r: RefCounted, w: Dictionary, with_trait := true) -> String:
	var tb: Dictionary = r.TB
	var parts: Array[String] = []
	parts.append(str(tb.KIND_NAME.get(str(w["k"]), str(w["k"]))))
	if float(w["opt"]) < float(w["r"]):
		parts.append("range %s, best %s" % [_n(w["r"]), _n(w["opt"])])
	else:
		parts.append("range %s" % _n(w["r"]))
	var aim := "aim %s" % _n(w["acc"])
	if float(w["fall"]) > 0.0 and float(w["opt"]) < float(w["r"]):
		aim += ", -%s a hex past best" % _n(w["fall"])
	parts.append(aim)
	if float(w.get("crit", 0)) > 0.0:
		parts.append("crit %s%%" % _n(w["crit"]))
	if float(w.get("pierce", 0)) > 0.0:
		parts.append("%s goes through shields" % _pct(w["pierce"]))
	if float(w.get("ion", 0)) > 0.0:
		parts.append("x%s damage to shields" % _n(w["ion"]))
	if float(w.get("cd", 0)) > 0.0:
		parts.append("reloads %s rounds" % _n(w["cd"]))
	if float(w.get("vsSq", 0)) > 0.0:
		parts.append("x%s against Wings" % _n(w["vsSq"]))
	if float(w.get("vsCap", 0)) > 0.0:
		parts.append("x%s against ships" % _n(w["vsCap"]))
	if float(w.get("evMult", 0)) > 0.0:
		parts.append("target evasion counts x%s" % _n(w["evMult"]))
	var text := str(parts[0]) + ": " + ", ".join(parts.slice(1)) + "."
	var tk := str(w.get("trait", ""))
	if with_trait and tk != "" and tb.WTRAITS.has(tk):
		text += " Trait, already counted: " + str(tb.WTRAITS[tk]["d"]) + "."
	return text


static func _arc_word(r: RefCounted, arc: String) -> String:
	return str(r.ARC_NAME.get(arc, arc)).get_slice("(", 0).strip_edges().to_lower()


static func ship(r: RefCounted, id: String) -> Dictionary:
	return r.derive({"tpl": id, "uid": "", "mk": 1, "mods": [], "cap": {"perks": []}})


static func ship_detail(r: RefCounted, id: String) -> String:
	var t: Dictionary = r.HULLS[id]
	var s := ship(r, id)
	var parts: Array[String] = ["Hull %s" % _n(s["maxHp"])]
	if float(s["shMax"]) > 0.0:
		parts.append("shields %s (+%s a turn)" % [_n(s["shMax"]), _n(s["regen"])])
	else:
		parts.append("no shields")
	parts.append("armor %s" % _pct(s["armor"]))
	parts.append("speed %s" % _n(s["speed"]))
	parts.append("turns %s" % _n(s["turns"]))
	parts.append("evasion %s" % _n(s["ev"]))
	var guns: Array[String] = []
	for w in s["weapons"]:
		guns.append("%s (%s)" % [str(w["n"]), _arc_word(r, str(w["arc"]))])
	# stats, guns and ability as three sentences, so a long line breaks between them, never mid-name
	var text := ", ".join(parts) + "."
	if not guns.is_empty():
		text += " Guns: " + ", ".join(guns) + "."
	var ab := str(t.get("ab", ""))
	if ab != "" and r.ABILITIES.has(ab):
		text += " Ability: " + str(r.ABILITIES[ab]["n"]) + "."
	return text


# Traits that two or more of a faction's guns carry, each as one lead sentence: {trait: sentence}. "Every battery: ..." when
# the trait is on every gun of that kind in the pool, else the guns by name.
static func shared_traits(r: RefCounted, guns: Array) -> Dictionary:
	var tb: Dictionary = r.TB
	var by_trait := {}
	for w in guns:
		var tk := str(w.get("trait", ""))
		if tk == "" or not tb.WTRAITS.has(tk): continue
		if not by_trait.has(tk): by_trait[tk] = []
		by_trait[tk].append(w)
	var out := {}
	for tk in by_trait:
		var ws: Array = by_trait[tk]
		if ws.size() < 2: continue
		var kind := str(ws[0]["k"])
		var whole_kind := ws.all(func(w): return str(w["k"]) == kind)
		if whole_kind:
			for w in guns:
				if str(w["k"]) == kind and str(w.get("trait", "")) != tk: whole_kind = false
		var who := ""
		if whole_kind:
			who = "Every " + str(tb.KIND_NAME.get(kind, kind)).to_lower()
		else:
			var names: Array[String] = []
			for w in ws: names.append(str(w["n"]))
			who = ", ".join(names.slice(0, names.size() - 1)) + " and " + names[-1]
		out[tk] = "%s: %s (already counted)." % [who, str(tb.WTRAITS[tk]["d"])]
	return out


# R560 near-range cost as To hit rows (issue 1454 run 2, Astra finding 3; Artoo on PR 3875): RANGE_STEP aim a hex from the
# 2nd hex up to the gun's best range; past best range that cost stays at its cap and the gun's own falloff comes on top.
# Worked examples on the Sunward lance at its best range and one hex past it, computed by the rules' own nearRangeCost
# and the falloff term of _hitChance_raw (over x fall).
const NEAR_EXAMPLE := ["sunward", "lance"]


static func near_range_example(r: RefCounted, past := 0) -> Dictionary:
	var w := weapon(r, NEAR_EXAMPLE[0], NEAR_EXAMPLE[1])
	var best := int(w["opt"])
	var d := best + past
	var cost: float = r.nearRangeCost({"fx": {}}, w, d)
	var fall: float = maxf(0.0, float(d) - float(w["opt"])) * float(w["fall"])
	return {"name": str(w["n"]), "acc": float(w["acc"]), "best": best, "d": d, "range": int(w["r"]), "cost": cost,
		"fall": fall, "aim": float(w["acc"]) - cost - fall}


static func near_range_rows(r: RefCounted) -> Array:
	var step := float(r.TB.RANGE_STEP)
	var ex := near_range_example(r)
	var rows: Array = [["From 2 hexes to best range", "-%s aim a hex" % _n(step),
		"Example: %s, aim %s, best %s: %s - %s x %s = %s at %s hexes, before other changes." % [
		ex["name"], _n(ex["acc"]), _n(ex["best"]), _n(ex["acc"]), _n(int(ex["best"]) - 1), _n(step), _n(ex["aim"]), _n(ex["best"])]]]
	var far := near_range_example(r, 1)
	var detail := "The cost above stops growing and each gun's own falloff comes on top (listed under Weapons)."
	if int(far["d"]) <= int(far["range"]) and float(far["fall"]) > 0.0:
		detail += " %s at %s hexes: %s - %s = %s." % [far["name"], _n(far["d"]), _n(ex["aim"]), _n(far["fall"]), _n(far["aim"])]
	rows.append(["Past best range", "plus falloff", detail])
	return rows


# The Wing penalty lives inside hitChance. Compare two guns away from point-blank
# and the hit limits on a private board, leaving the caller's battle untouched.
static func _wing_penalty(source: RefCounted) -> float:
	var r := Rules.new()
	# Share the page's verified tables read-only. Only the probe owns this board.
	r._bind_tables(source.TB)
	r.B = {"terrain": {}, "round": 1, "units": []}
	var u := {"q": 0, "r": 0, "side": "player", "id": "a", "aim": 0, "fx": {}, "hexMoved": 1}
	var t := {"q": 3, "r": 0, "side": "enemy", "id": "b", "ev": 0, "isSq": true}
	var w := {"k": "battery", "acc": 60, "opt": 3, "fall": 0}
	var hit := r.hitChance(u, w, t)
	w["k"] = "flak"
	return hit - r.hitChance(u, w, t)


# The page as data, so a check can read it without building any Control:
# [{"title", "lead", "rows": [[label, value, detail]], "groups": [{"title", "rows", "lead" (optional)}]}]
static func sections(r: RefCounted = null) -> Array:
	if r == null: r = rules()
	if r == null: return []
	var tb: Dictionary = r.TB
	var out: Array = []
	var mb: Dictionary = r.MOVE_BASE
	var cs: Dictionary = tb.CALLED_SHOT
	var to_hit: Array = [
		["Target's evasion", "minus its evasion", "Each ship's evasion is listed under Ships."],
		["Larger hulls", "up to %s Aim" % _signed(r.targetSizeHit({"boss": true})), ""],
		["Target held still", "%s Aim" % _signed(mb["still"]), ""],
		["Target moved %s+ hexes" % _n(mb["evadeAt"]), "%s Aim" % _signed(-float(mb["evade"])), ""],
		["Firing ship held still", "%s Aim" % _signed(r.shooterAimHit({"hexMoved": 0})), ""],
		["Ship against ship", "%s Aim at 1 hex" % _signed(r.pointBlankHit({"hexMoved": 1}, {}, {}, 1)),
			"%s Aim at 2 hexes. Neither bonus applies to Wings." % _signed(r.pointBlankHit({"hexMoved": 1}, {}, {}, 2))],
		["Against Wings", "%s Aim" % _signed(_wing_penalty(r)), "All guns except flak and Wing guns."],
		["Flak against rockets", "%s a shot" % _pct(Rules.PD_INTERCEPT_CHANCE),
			"A ship with flak can shoot down up to %s a round within its flak range. Firing at a Wing uses one up." % _n(Rules.PD_INTERCEPTS)],
	]
	to_hit.append_array(near_range_rows(r))
	to_hit.append_array([
		["Called shot (pick a section)", "%s aim, %s crit" % [_signed(-float(cs["aim"])), _signed(cs["crit"])], ""],
		["Flank guns after moving 2+ hexes", "+%s damage" % _pct(mb["rake"]), "Port and starboard mounts only. Some factions change this: see Faction rules."],
	])
	out.append({"title": "To hit", "lead": "Each gun starts from its aim number, then these change it.", "rows": to_hit, "groups": []})
	# terrain with the same effect shares one row ("Asteroids, Wreck, Station, Planet: blocks movement and line of fire")
	var terrain_rows: Array = []
	var fx_row := {}
	for key in tb.TERRAIN_INFO:
		var ti: Dictionary = tb.TERRAIN_INFO[key]
		var fx := str(ti.get("fx", ""))
		if fx != "" and fx_row.has(fx):
			var row: Array = terrain_rows[int(fx_row[fx])]
			row[0] = str(row[0]) + ", " + str(ti["n"])
			continue
		fx_row[fx] = terrain_rows.size()
		terrain_rows.append([str(ti["n"]), "", fx])
	out.append({"title": "Terrain", "lead": "", "rows": terrain_rows, "groups": []})
	out.append({"title": "Movement", "lead": "Moving one hex forward costs 1. Turning 60 degrees costs 1 and uses a turn.", "rows": [
		["Sideslip one hex", "%s movement" % _n(mb["slip"]), ""],
		["Back off one hex", "%s movement" % _n(mb["rev"]), ""],
		# rules.gd reach: the extra point is charged for an enemy ship, an asteroid or a wreck; a friendly ship is free
		# (issue 1454 run 2, Astra finding 3)
		["Move through an enemy ship, rock or wreck", "+%s movement" % _n(mb["over"]), ""],
	], "groups": []})
	var fac_groups: Array = []
	var weapon_groups: Array = []
	var ship_groups: Array = []
	for fac in r.FACTIONS:
		var f: Dictionary = r.FACTIONS[fac]
		var name := str(f["n"])
		var rules_rows: Array = []
		if tb.FAC_RULES.has(fac):
			rules_rows.append([str(tb.FAC_RULES[fac]["n"]), "", str(tb.FAC_RULES[fac]["d"])])
		if r.MOVE_RULES.has(fac):
			rules_rows.append([str(r.MOVE_RULES[fac]["n"]), "", str(r.MOVE_RULES[fac]["d"])])
		fac_groups.append({"title": name, "rows": rules_rows})
		var guns: Array = []
		for id in tb.FAC_WPOOL.get(fac, []):
			if not r.WPN.has(id): continue
			guns.append(weapon(r, fac, str(id)))
		var shared := shared_traits(r, guns)
		var wrows: Array = []
		for w in guns:
			wrows.append([str(w["n"]), weapon_value(w), weapon_detail(r, w, not shared.has(str(w.get("trait", ""))))])
		weapon_groups.append({"title": name, "lead": " ".join(shared.values()), "rows": wrows})
		var srows: Array = []
		for id in f.get("roster", []):
			if not r.HULLS.has(id): continue
			var t: Dictionary = r.HULLS[id]
			srows.append([str(t["n"]), str(tb.CLS_NAME.get(str(t["cls"]), str(t["cls"]))), ship_detail(r, str(id))])
		ship_groups.append({"title": name, "rows": srows})
	out.append({"title": "Faction rules", "lead": "", "rows": [], "groups": fac_groups})
	out.append({"title": "Weapons", "lead": "Shots x damage per shot, at Mark I with no modules.", "rows": [], "groups": weapon_groups})
	out.append({"title": "Ships", "lead": "Each faction's line at Mark I with no modules or perks.", "rows": [], "groups": ship_groups})
	return out


static func _row(parent: Control, row: Array, k: float) -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", Kit.px(12, k))
	var l := Kit.role_label(str(row[0]), "Help", "label", k, GS.TEXT)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	if str(row[1]) != "":
		var v := Kit.role_label(str(row[1]), "Help", "key", k, GS.TEXT, Kit.mono_font())
		v.autowrap_mode = TextServer.AUTOWRAP_OFF
		h.add_child(v)
	parent.add_child(h)
	if str(row[2]) != "":
		Kit.append_text(parent, str(row[2]), "Help", "detail", k)


# A faint hairline between two rows, so a name tracks across to its value (issue 1454 run 1b, Neon).
static func _divider(parent: Control, k: float) -> void:
	var d := ColorRect.new()
	d.color = Color(T3.colour(&"edge"), 0.55)   # the kit's setting row hairline
	d.custom_minimum_size = Vector2(0, maxi(1, Kit.px(1, k)))
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	d.set_meta("rules_divider", true)
	parent.add_child(d)


static func _rows(parent: Control, rows: Array, k: float) -> void:
	for i in rows.size():
		if i > 0: _divider(parent, k)
		_row(parent, rows[i], k)


# Builds the page into parent (the How to play text column). Faction groups fold behind a disclosure each so the page
# stays short; open_all unfolds them (the picture job and the check).
static func build(parent: VBoxContainer, k: float, open_all := false) -> void:
	var secs := sections()
	if secs.is_empty():
		Kit.append_text(parent, "The rules tables could not be read.", "Help", "body", k)
		return
	Kit.append_text(parent, "Every number here comes from the game's own rules tables.", "Help", "body", k)
	for sec in secs:
		var gap := Control.new()   # air above each kit section head, so a section reads as its own block
		gap.custom_minimum_size.y = Kit.px(10, k)
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(gap)
		var head := T3.section_head(str(sec["title"]), k)
		head.set_meta("rules_section", str(sec["title"]))
		parent.add_child(head)
		if str(sec["lead"]) != "":
			Kit.append_text(parent, str(sec["lead"]), "Help", "detail", k)
		_rows(parent, sec["rows"], k)
		for g in sec["groups"]:
			var box := Kit.disclosure(parent, str(g["title"]), "Help", k)
			box.set_meta("rules_group", str(sec["title"]) + "/" + str(g["title"]))
			if str(g.get("lead", "")) != "":
				Kit.append_text(box, str(g["lead"]), "Help", "detail", k)
			_rows(box, g["rows"], k)
			if open_all:
				box.show()
