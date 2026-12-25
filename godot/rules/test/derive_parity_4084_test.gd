# Issue 4084 (Tech Debt Wave 1B): derive() parity. rules.gd (the battle) and campaign.gd (the run) each have a derive(): a
# ship's hull, shields, armour, speed, guns and summed effects from its hull, Mark, modules, captain perks, the flagship
# Aspect, relics, the admiral (and capstone Mastery), protocols (boons) at each rarity and an eaten core.
# Since issue 4099 both are one call to Derive.derive() (rules/derive.gd), so this check cannot see a wrong formula (the
# saved battles do). It sees a caller that passes the wrong tables, run or ship, or changes the result on its way out.
#   godot --headless --path godot --script res://rules/test/derive_parity_4084_test.gd
# It compares C.derive and R.derive field by field on the same run and ship:
#   A. one input at a time, on every hull: Mark 1 to 3 and a missing Mark; each module; each perk; each Aspect on the
#      flagship and on another ship; each relic; each admiral at Mastery 0, I and III; each protocol at each rarity; each
#      eaten core and a core with no CORE_EAT_FX row. So every row of every table derive() reads is read on both sides.
#   R. hand-picked mid-campaign loadouts of four to seven inputs besides the hull, none summing an effect to its FX_CAPS
#      cap (REGRESSION below), so a cap cannot hide a small delta. effect_caps_test.gd holds both ports to the caps.
# It also compares boon_fx() with the BOON_FX table for every protocol and rarity. The protocol screens read that table, so
# a change to one alone would show the player an effect the battle does not give.
# Equality is strict: the same keys on both sides (a key holding null on one side only is a difference), the same type and
# the same value, all the way down.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded", "integer_division")
const RulesScript = preload("res://rules/rules.gd")
const CampaignScript = preload("res://campaign/campaign.gd")
const JSM = preload("res://rules/jsm.gd")
# Section R (review round 3, issue 4084): mid-campaign ships whose effect sums stay under every FX_CAPS cap, so a small
# delta in a sum cannot hide behind a cap. The first is the review's own: penitent with auspex, the broad perk, the
# admiral Aspect on the flagship and i_broad at rarity 0 (the review planted aim 20 against 21). The rest are one per
# faction. The run fails if an id here is missing from the tables, or if two or more of a loadout's inputs
# ever sum an effect to its cap.
const REGRESSION := [
	{"tpl": "penitent", "mods": ["auspex"], "perks": ["broad"], "aspect": "admiral", "flag": true, "boons": [["i_broad", 0]]},
	{"tpl": "harrow", "mk": 2, "mods": ["auspex", "loaders"], "perks": ["gunnery"], "admiral": "vex", "mastery": 1,
		"boons": [["i_broad", 1], ["a_aim", 0]]},
	{"tpl": "h_interdictor", "mk": 2, "mods": ["capacitor"], "perks": ["deflector"], "aspect": "storm", "flag": true,
		"admiral": "vorn", "boons": [["s_cap", 1]]},
	{"tpl": "c_reaver", "mk": 2, "mods": ["prow"], "perks": ["ironhull"], "aspect": "ram", "flag": true, "admiral": "grax",
		"relics": ["ram"], "boons": [["r_mom", 0]]},
	{"tpl": "b_brood", "mods": ["hangar"], "perks": ["wing"], "aspect": "hive", "flag": true, "admiral": "matriarch",
		"boons": [["h_chitin", 1]], "core": "hunger"},
	{"tpl": "i_song", "mk": 2, "mods": ["crystal"], "perks": ["lanceadept"], "aspect": "lancer", "flag": true,
		"admiral": "vaelen", "mastery": 1, "boons": [["a_lance", 0]]},
	{"tpl": "d_harvester", "mk": 3, "mods": ["regen"], "perks": ["stubborn"], "aspect": "bulwark", "flag": false,
		"admiral": "nekhet", "relics": ["phylactery"], "boons": [["e_war", 0]]},
]
var R
var C
var failures: Array = []  # divergences, as printable lines
var cases := 0
var L := {}               # sorted id lists: hulls, mods, perks, asps, relics, adms, boons, cores


func _show(v) -> String:
	return JSM.canon(v, "", {}, true).substr(0, 80)


# ---------------------------------------------------------------- strict comparison (rules.gd value first)
# Records path -> what differs: a key only one side has (even when it holds null), a different length, a different type
# (an int against an equal float is one) or a different value.
func _strict(path: String, a, b, found: Dictionary) -> void:
	var ta := typeof(a); var tb := typeof(b)
	if ta == TYPE_DICTIONARY and tb == TYPE_DICTIONARY:
		for k in a:
			if b.has(k): _strict(path + "." + str(k), a[k], b[k], found)
			else: found[path + "." + str(k)] = "only rules.gd has the key (%s)" % _show(a[k])
		for k in b:
			if not a.has(k): found[path + "." + str(k)] = "only campaign.gd has the key (%s)" % _show(b[k])
		return
	if ta == TYPE_ARRAY and tb == TYPE_ARRAY:
		if a.size() != b.size():
			found[path] = "%d entries against %d" % [a.size(), b.size()]
			return
		for i in a.size(): _strict("%s[%d]" % [path, i], a[i], b[i], found)
		return
	if ta != tb:
		found[path] = "%s %s against %s %s" % [type_string(ta), _show(a), type_string(tb), _show(b)]
		return
	if a != b: found[path] = "%s against %s" % [_show(a), _show(b)]


func _say(found: Dictionary, paths: Array) -> String:
	var parts := PackedStringArray()
	for p in paths.slice(0, 3): parts.append("%s: %s" % [p, found[p]])
	return "; ".join(parts) + (" (and %d more)" % (paths.size() - 3) if paths.size() > 3 else "")


# field -> detail for every top-level field the two results do not share strictly
func _compare(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	var keys := {}
	for k in a: keys[k] = true
	for k in b: keys[k] = true
	for k in keys:
		var found := {}
		if a.has(k) and b.has(k): _strict(str(k), a[k], b[k], found)
		else: found[str(k)] = "only %s has the field" % ("rules.gd" if a.has(k) else "campaign.gd")
		if not found.is_empty():
			var paths: Array = found.keys(); paths.sort()
			out[k] = _say(found, paths)
	return out


# ---------------------------------------------------------------- one case: a spec of inputs, turned into a run and a ship
func _spec(tpl: String) -> Dictionary:
	return {"tpl": tpl, "mk": 1, "mods": [], "perks": [], "aspect": null, "flag": false, "relics": [], "admiral": "",
		"mastery": 0, "boons": [], "core": null}


func _run_of(sp: Dictionary) -> Dictionary:
	var boons := []
	for b in sp["boons"]: boons.append({"id": b[0], "r": b[1]})
	return {"relics": sp["relics"].duplicate(), "admiral": sp["admiral"], "boons": boons, "aspect": sp["aspect"],
		"flagUid": "s1" if sp["flag"] else "s2", "eatenCore": sp["core"],
		"lineage": {"capstone": 0, "mastery": sp["mastery"]} if sp["mastery"] > 0 else null}


func _ship_of(sp: Dictionary) -> Dictionary:
	var s := {"uid": "s1", "tpl": sp["tpl"], "mods": sp["mods"].duplicate(), "cap": {"perks": sp["perks"].duplicate()}}
	if sp["mk"] != null: s["mk"] = sp["mk"]
	return s


func _inputs(sp: Dictionary) -> Array:
	var o := ["hull:" + sp["tpl"]]
	if sp["mk"] != 1: o.append("mk:" + ("none" if sp["mk"] == null else str(sp["mk"])))
	for m in sp["mods"]: o.append("mod:" + m)
	for p in sp["perks"]: o.append("perk:" + p)
	if sp["aspect"] != null: o.append(("aspect:" if sp["flag"] else "aspect_off:") + sp["aspect"])
	for r in sp["relics"]: o.append("relic:" + r)
	if sp["admiral"] != "": o.append("adm:%s:m%d" % [sp["admiral"], sp["mastery"]])
	for b in sp["boons"]: o.append("boon:%s:%d" % [b[0], b[1]])
	if sp["core"] != null: o.append("core:" + sp["core"])
	return o


# The spec with one input taken out. A hull is never passed here: there is no ship without one.
func _without(sp: Dictionary, input: String) -> Dictionary:
	var o := sp.duplicate(true)
	var kind := input.split(":")[0]
	var id := input.split(":")[1] if input.contains(":") else ""
	match kind:
		"hull": push_error("derive parity: _without cannot take a hull out (%s)" % input)
		"mk": o["mk"] = 1
		"mod": o["mods"].erase(id)
		"perk": o["perks"].erase(id)
		"aspect", "aspect_off": o["aspect"] = null; o["flag"] = false
		"relic": o["relics"].erase(id)
		"adm": o["admiral"] = ""; o["mastery"] = 0
		"boon": o["boons"] = o["boons"].filter(func(b): return "boon:%s:%d" % [b[0], b[1]] != input)
		"core": o["core"] = null
	return o


func _diff(sp: Dictionary) -> Dictionary:
	R.RUN = _run_of(sp); C.RUN = _run_of(sp)
	return _compare(R.derive(_ship_of(sp)), C.derive(_ship_of(sp)))


func _case(label: String, sp: Dictionary) -> void:
	cases += 1
	var diffs := _diff(sp)
	for field in diffs:
		failures.append("%s [inputs %s]: %s differs: %s" % [label, ", ".join(_inputs(sp)), field, diffs[field]])


# ---------------------------------------------------------------- the sweep
func _section_a() -> void:
	for h in L.hulls:
		_case("A " + h, _spec(h))
		for mk in [null, 2, 3]:
			var sp := _spec(h); sp["mk"] = mk; _case("A %s mk %s" % [h, str(mk)], sp)
		for m in L.mods:
			var sp := _spec(h); sp["mods"] = [m]; _case("A %s mod %s" % [h, m], sp)
		for p in L.perks:
			var sp := _spec(h); sp["perks"] = [p]; _case("A %s perk %s" % [h, p], sp)
		for a in L.asps:
			for flag in [true, false]:
				var sp := _spec(h); sp["aspect"] = a; sp["flag"] = flag; _case("A %s aspect %s flag %s" % [h, a, str(flag)], sp)
		for rl in L.relics:
			var sp := _spec(h); sp["relics"] = [rl]; _case("A %s relic %s" % [h, rl], sp)
		for ad in L.adms:
			for ms in [0, 1, 3]:
				var sp := _spec(h); sp["admiral"] = ad; sp["mastery"] = ms; _case("A %s admiral %s mastery %d" % [h, ad, ms], sp)
		for b in L.boons:
			for r in 4:
				var sp := _spec(h); sp["boons"] = [[b, r]]; _case("A %s boon %s r%d" % [h, b, r], sp)
		for c in L.cores + ["no_row"]:
			var sp := _spec(h); sp["core"] = c; _case("A %s core %s" % [h, c], sp)


# derive()'s summed effects for a spec with the FX_CAPS caps lifted (rules.gd; both ports cap with the same min())
func _raw_fx(sp: Dictionary) -> Dictionary:
	var caps: Dictionary = R.TB.FX_CAPS
	R.RUN = _run_of(sp); R.TB.FX_CAPS = {}
	var raw: Dictionary = R.derive(_ship_of(sp))["fx"]
	R.TB.FX_CAPS = caps
	return raw


func _section_r() -> void:
	var caps: Dictionary = R.TB.FX_CAPS
	for i in REGRESSION.size():
		var sp := _spec(REGRESSION[i]["tpl"])
		for k in REGRESSION[i]: sp[k] = REGRESSION[i][k].duplicate(true) if REGRESSION[i][k] is Array else REGRESSION[i][k]
		var ids := [["hull", L.hulls, [sp["tpl"]]], ["module", L.mods, sp["mods"]], ["perk", L.perks, sp["perks"]],
			["Aspect", L.asps, [] if sp["aspect"] == null else [sp["aspect"]]], ["relic", L.relics, sp["relics"]],
			["admiral", L.adms, [] if sp["admiral"] == "" else [sp["admiral"]]], ["protocol", L.boons, sp["boons"].map(func(b): return b[0])],
			["core", L.cores, [] if sp["core"] == null else [sp["core"]]]]
		var missing: Array = []
		for kind in ids:
			for id in kind[2]:
				if not kind[1].has(id): missing.append("%s %s" % [kind[0], id])
		if not missing.is_empty():
			failures.append("setup: REGRESSION %d names %s, which the tables do not hold" % [i, ", ".join(missing)])
		_case("R %d %s" % [i, ", ".join(_inputs(sp))], sp)
		# With the caps lifted, no effect two or more of these inputs add up to may reach its cap, or a delta there could
		# hide. A key one input supplies alone is a switch (cmdTier 1 from the admiral Aspect, hive 1 from the hive
		# Aspect): its value is that input's own, which section A compares, so it may sit at its cap.
		var raw := _raw_fx(sp)
		var ins := _inputs(sp).slice(1)   # every input but the hull
		var alone := {}                   # key -> the largest value one input gives on this hull
		for inp in ins:
			var one := sp
			for other in ins:
				if other != inp: one = _without(one, other)
			var r1 := _raw_fx(one)
			for k in r1: alone[k] = maxf(float(alone.get(k, -INF)), float(r1[k]))
		for k in caps:
			if raw.has(k) and float(raw[k]) >= float(caps[k]) and float(raw[k]) > float(alone.get(k, -INF)):
				failures.append("setup: REGRESSION %d sums %s to its cap (%s of %s), so a delta there could hide; change the loadout" % [
					i, k, str(raw[k]), str(caps[k])])


# ---------------------------------------------------------------- the protocol effects against the table the screens read
func _boon_table() -> void:
	if _sorted(C.BOON_FX) != L.boons:
		failures.append("setup: BOON_FX lists %s, BOONS lists %s" % [str(_sorted(C.BOON_FX)), str(L.boons)])
		return
	for b in L.boons:
		var found := {}
		_strict(b, range(4).map(func(r): return R.boon_fx(b, float(R.RARITY[r]["m"]))), C.BOON_FX[b], found)
		if not found.is_empty(): failures.append("boon_fx() differs from BOON_FX: " + _say(found, found.keys()))


func _sorted(d: Dictionary) -> Array:
	var k: Array = d.keys(); k.sort(); return k


func _init() -> void:
	var t0 := Time.get_ticks_msec()
	R = RulesScript.new()
	C = CampaignScript.new()
	var err: String = R.load_tables(RulesScript.TABLES_PATH)
	if err == "": err = C.load_tables()
	if err != "":
		printerr("FAIL: derive parity: ", err); quit(1); return
	C.persist_on = false
	L = {"hulls": _sorted(R.HULLS), "mods": _sorted(R.MODULES), "perks": _sorted(R.PERKS), "asps": _sorted(R.ASPECTS),
		"relics": _sorted(R.RELICS), "adms": _sorted(R.ADMIRALS), "boons": _sorted(R.TB.BOONS), "cores": _sorted(R.TB.CORE_EAT_FX)}
	for k in L:
		if L[k].is_empty(): failures.append("setup: no %s to sweep" % k)
	_section_a()
	var singles := cases
	_section_r()
	_boon_table()
	print("derive parity: %d hulls, %d modules, %d perks, %d Aspects, %d relics, %d admirals, %d protocols x 4 rarities, %d cores" % [
		L.hulls.size(), L.mods.size(), L.perks.size(), L.asps.size(), L.relics.size(), L.adms.size(), L.boons.size(), L.cores.size()])
	# setup problems always print; divergences print their first 40
	var head := failures.filter(func(x): return str(x).begins_with("setup"))
	var rest := failures.filter(func(x): return not head.has(x))
	for line in head: printerr("FAIL: ", line)
	for line in rest.slice(0, 40): printerr("FAIL: ", line)
	if rest.size() > 40: printerr("FAIL: ... and %d more" % (rest.size() - 40))
	print("CI_CHECK_REPORT: derive parity: cases A %d, R %d, BOON_FX rows %d, strict (keys, types, values), %d failures" % [
		singles, cases - singles, L.boons.size() * 4, failures.size()])
	print("derive parity: %s in %d ms" % ["PASS" if failures.is_empty() else "FAIL (%d)" % failures.size(), Time.get_ticks_msec() - t0])
	quit(1 if not failures.is_empty() else 0)
