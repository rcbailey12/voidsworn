# Issue 4084 (Tech Debt Wave 1B): derive() parity sweep. rules.gd (the battle) and campaign.gd (the run) each keep their
# own derive(): a ship's hull, shields, armour, speed, guns and summed effects from its hull, Mark, modules, captain perks,
# the flagship Aspect, relics, the admiral (and capstone Mastery I), protocols (boons) at each rarity and an eaten core.
# Wave 3 plans to merge them into one rules/derive.gd; this check is the ground truth for that merge.
#   godot --headless --path godot --script res://rules/test/derive_parity_4084_test.gd
# It compares C.derive and R.derive field by field on the same run and ship, over:
#   A. every hull against every single input: Mark 1 to 3 and a missing Mark; each module; each perk; each Aspect on the
#      flagship and on another ship; each relic; each admiral at Mastery 0, I and III; each protocol at each rarity; each
#      eaten core and a core with no CORE_EAT_FX row
#   B. every hull x protocol x rarity, each with two modules, two perks, an Aspect, two relics, an admiral and Mastery
#      level, a Mark, a second protocol and an eaten core rotated through their lists
#   C. every hull x rarity x Aspect with every module, perk, relic and protocol at once (every FX_CAPS cap binds)
#   D. 3000 seeded random ships and runs (RandomNumberGenerator seed 4084)
#   E. the helpers derive stands on: protocol effects (boon_fx against the BOON_FX table) for every protocol and rarity,
#      fleetFxList, runFx, coreEatFx, factionOfTpl, wName, nameWeapons, mkWeapon and lockerSpeed
# Equality is JSM.canon, the form the saved battle and campaign records hash, so 2 and 2.0 are equal; the run prints, for
# information only, which fields and fx keys differ only as int against float (rules.gd keeps ints that campaign.gd makes floats).
# ALLOWED is the reviewed baseline of intentional divergences, keyed "<input>|<field>" with a reason each. It is empty:
# the sweep found no divergence on main 0e1414b25. A divergence it does not cover fails, an entry that no case needs
# fails as stale, and a case whose divergence an entry covers must agree again once that input is taken out, so an entry
# can never hide a second, unreviewed difference. A self-test plants a divergence first and fails the run if the sweep
# misses it.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const RulesScript = preload("res://rules/rules.gd")
const CampaignScript = preload("res://campaign/campaign.gd")
const JSM = preload("res://rules/jsm.gd")
const SEED := 4084
const RANDOM_CASES := 3000
# "<input>|<field>" -> reason. Inputs are named as the failure lines list them: hull:<id>, mk:<n>, mod:<id>, perk:<id>,
# aspect:<id> (on the flagship), aspect_off:<id>, relic:<id>, adm:<id>:m<0 to 3>, boon:<id>:<rarity>, core:<id>;
# a helper row's input is its label, helper:<name>:<argument>. Fields are derive()'s keys (maxHp, shMax, fx, weapons, ...).
const ALLOWED := {}

var R
var C
var allowed: Dictionary = ALLOWED.duplicate()
var used := {}            # allowlist key -> cases it explained
var failures: Array = []  # unexplained divergences, as printable lines
var cases := 0
var typed := {}           # field -> [count, first hull, rules type, campaign type]: int against float (information only)
var track_typed := false  # the typing report reads section A only; B to D compare values alone
var helper_checks := 0
var L := {}               # sorted id lists: hulls, mods, perks, asps, relics, adms, boons, cores


func _canon(v) -> String:
	return JSM.canon(v, "", {}, true)


# canon that keeps int and float apart, for the information-only typing report
func _typed(v) -> String:
	match typeof(v):
		TYPE_INT: return "i" + str(v)
		TYPE_FLOAT: return "f" + JSM.num(v)
		TYPE_ARRAY:
			var parts := PackedStringArray()
			for x in v: parts.append(_typed(x))
			return "[" + ",".join(parts) + "]"
		TYPE_DICTIONARY:
			var ks: Array = []
			for k in v:
				if v[k] != null: ks.append(str(k))
			ks.sort()
			var parts := PackedStringArray()
			for k in ks: parts.append(k + ":" + _typed(v[k]))
			return "{" + ",".join(parts) + "}"
	return _canon(v)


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


# the spec with one input taken out (a hull stays: there is no ship without one)
func _without(sp: Dictionary, input: String) -> Dictionary:
	var o := sp.duplicate(true)
	var kind := input.split(":")[0]
	var id := input.split(":")[1] if input.contains(":") else ""
	match kind:
		"mk": o["mk"] = 1
		"mod": o["mods"].erase(id)
		"perk": o["perks"].erase(id)
		"aspect", "aspect_off": o["aspect"] = null; o["flag"] = false
		"relic": o["relics"].erase(id)
		"adm": o["admiral"] = ""; o["mastery"] = 0
		"boon": o["boons"] = o["boons"].filter(func(b): return "boon:%s:%d" % [b[0], b[1]] != input)
		"core": o["core"] = null
	return o


# field -> [rules canon, campaign canon, detail] for every field the two derives disagree on
func _diff(sp: Dictionary) -> Dictionary:
	R.RUN = _run_of(sp); C.RUN = _run_of(sp)
	var a: Dictionary = R.derive(_ship_of(sp))
	var b: Dictionary = C.derive(_ship_of(sp))
	var out := {}
	var keys := {}
	for k in a: keys[k] = true
	for k in b: keys[k] = true
	for k in keys:
		var ca := _canon(a.get(k)); var cb := _canon(b.get(k))
		if ca != cb:
			out[k] = [ca, cb, _detail(k, a.get(k), b.get(k))]
		elif track_typed:
			_note_typed(str(k), a.get(k), b.get(k), sp)
	return out


# information only: which fields (and which fx keys) hold an int on one side and a float of the same value on the other
func _note_typed(field: String, a, b, sp: Dictionary) -> void:
	if a is Dictionary and b is Dictionary:
		for k in a:
			if b.has(k) and _typed(a[k]) != _typed(b[k]): _note_typed(field + "." + str(k), a[k], b[k], sp)
		return
	if _typed(a) == _typed(b): return
	if not typed.has(field): typed[field] = [0, sp["tpl"], typeof(a), typeof(b)]
	typed[field][0] += 1


func _detail(field: String, a, b) -> String:
	if a is Dictionary and b is Dictionary:
		var ks := {}
		for k in a: ks[k] = true
		for k in b: ks[k] = true
		var d: Array = []
		for k in ks:
			if _canon(a.get(k)) != _canon(b.get(k)): d.append(str(k))
		d.sort()
		return field + "." + ",".join(d)
	if a is Array and b is Array:
		var d: Array = []
		for i in maxi(a.size(), b.size()):
			if _canon(a[i] if i < a.size() else null) != _canon(b[i] if i < b.size() else null): d.append(str(i))
		return field + "[" + ",".join(d) + "]"
	return field


# Compare one case. Each divergent field must be covered by an ALLOWED entry for one of the case's inputs, and the case
# with every covering input taken out must agree, so an entry never covers a second difference. Returns unexplained lines.
func _judge(label: String, sp: Dictionary) -> Array:
	cases += 1
	var diffs := _diff(sp)
	if diffs.is_empty(): return []
	var bad: Array = []
	var cover := {}
	var ins := _inputs(sp)
	for field in diffs:
		var hit := ""
		for input in ins:
			if allowed.has(input + "|" + field): hit = input + "|" + field; break
		if hit == "":
			var named := ", ".join(ins.slice(0, 12)) + (", ..." if ins.size() > 12 else "")
			bad.append("%s [inputs %s]: %s differs (%s)  rules=%s  campaign=%s" % [label, named, field, diffs[field][2], diffs[field][0].substr(0, 200), diffs[field][1].substr(0, 200)])
		else:
			cover[hit.split("|")[0]] = true
			used[hit] = int(used.get(hit, 0)) + 1
	if bad.is_empty() and not cover.is_empty():
		var clean := sp
		for input in cover: clean = _without(clean, input)
		var rest := _diff(clean)
		for field in rest:
			bad.append("%s: %s still differs with %s taken out (%s), so an ALLOWED entry is hiding another difference" % [label, field, ", ".join(cover.keys()), rest[field][2]])
	return bad


func _case(label: String, sp: Dictionary) -> void:
	failures.append_array(_judge(label, sp))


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


func _two(list: Array, i: int, j: int) -> Array:
	var a = list[i % list.size()]; var b = list[j % list.size()]
	return [a] if a == b else [a, b]


func _section_b() -> void:
	var nb: int = L.boons.size()
	var core_cycle: Array = L.cores + [null]
	for hi in L.hulls.size():
		for bi in nb:
			for r in 4:
				var i := bi * 4 + r
				var sp := _spec(L.hulls[hi])
				sp["mk"] = [1, 2, 3][(i + hi) % 3]
				sp["mods"] = _two(L.mods, i + hi, i * 7 + 3 + hi)
				sp["perks"] = _two(L.perks, i * 5 + hi, i * 3 + 1)
				sp["aspect"] = L.asps[(i + hi) % L.asps.size()]; sp["flag"] = i % 2 == 0
				sp["relics"] = _two(L.relics, i * 11 + hi, i * 13 + 5)
				sp["admiral"] = L.adms[(i + hi * 5) % L.adms.size()]; sp["mastery"] = [0, 1, 3][i % 3]
				var b2: String = L.boons[(bi * 17 + 7 + r) % nb]
				sp["boons"] = [[L.boons[bi], r]] if b2 == L.boons[bi] else [[L.boons[bi], r], [b2, (r + 1) % 4]]
				sp["core"] = core_cycle[(i + hi) % core_cycle.size()]
				_case("B %s boon %s r%d" % [L.hulls[hi], L.boons[bi], r], sp)


func _section_c() -> void:
	for hi in L.hulls.size():
		for r in 4:
			for a in L.asps:
				var sp := _spec(L.hulls[hi])
				sp["mk"] = 3; sp["mods"] = L.mods.duplicate(); sp["perks"] = L.perks.duplicate()
				sp["aspect"] = a; sp["flag"] = true; sp["relics"] = L.relics.duplicate()
				sp["admiral"] = L.adms[hi % L.adms.size()]; sp["mastery"] = 3
				sp["boons"] = L.boons.map(func(b): return [b, r])
				sp["core"] = L.cores[hi % L.cores.size()]
				_case("C %s every input r%d aspect %s" % [L.hulls[hi], r, a], sp)


func _pick_some(rng: RandomNumberGenerator, list: Array, most: int) -> Array:
	var out: Array = []
	for n in rng.randi_range(0, most):
		var x = list[rng.randi_range(0, list.size() - 1)]
		if not out.has(x): out.append(x)
	return out


func _section_d() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	for n in RANDOM_CASES:
		var sp := _spec(L.hulls[rng.randi_range(0, L.hulls.size() - 1)])
		sp["mk"] = [null, 1, 2, 3][rng.randi_range(0, 3)]
		sp["mods"] = _pick_some(rng, L.mods, 4)
		sp["perks"] = _pick_some(rng, L.perks, 3)
		if rng.randf() < 0.6: sp["aspect"] = L.asps[rng.randi_range(0, L.asps.size() - 1)]; sp["flag"] = rng.randf() < 0.7
		sp["relics"] = _pick_some(rng, L.relics, 6)
		if rng.randf() < 0.85: sp["admiral"] = L.adms[rng.randi_range(0, L.adms.size() - 1)]; sp["mastery"] = [0, 1, 2, 3][rng.randi_range(0, 3)]
		for b in _pick_some(rng, L.boons, 8): sp["boons"].append([b, rng.randi_range(0, 3)])
		if rng.randf() < 0.4: sp["core"] = (L.cores + ["no_row"])[rng.randi_range(0, L.cores.size())]
		_case("D random %d (%s)" % [n, sp["tpl"]], sp)


# ---------------------------------------------------------------- E. the helpers, compared directly
func _helper(label: String, field: String, a, b) -> void:
	helper_checks += 1
	var ca := _canon(a); var cb := _canon(b)
	if ca == cb: return
	var key := label + "|" + field
	if allowed.has(key):
		used[key] = int(used.get(key, 0)) + 1
		return
	failures.append("%s: %s differs  rules=%s  campaign=%s" % [label, field, ca.substr(0, 200), cb.substr(0, 200)])


func _section_e() -> void:
	for b in L.boons:
		for r in 4:
			_helper("helper:boon_fx:%s:%d" % [b, r], "fx", R.boon_fx(b, float(R.RARITY[r]["m"])), C.BOON_FX[b][r])
	var runs := [_spec(L.hulls[0])]
	for rl in L.relics:
		var sp := _spec(L.hulls[0]); sp["relics"] = [rl]; runs.append(sp)
	var every := _spec(L.hulls[0]); every["relics"] = L.relics.duplicate(); runs.append(every)
	for ad in L.adms:
		for ms in [0, 1, 3]:
			var sp := _spec(L.hulls[0]); sp["admiral"] = ad; sp["mastery"] = ms; runs.append(sp)
	for b in L.boons:
		for r in 4:
			var sp := _spec(L.hulls[0]); sp["boons"] = [[b, r]]; runs.append(sp)
	for sp in runs:
		R.RUN = _run_of(sp); C.RUN = _run_of(sp); R._runfx = null
		var label := "helper:run:" + ",".join(_inputs(sp))
		_helper(label, "fleetFxList", R.fleetFxList(), C.fleetFxList())
		_helper(label, "runFx", R.runFx(), C.runFx())
	R.RUN = null; C.RUN = null; R._runfx = null
	_helper("helper:runFx:no_run", "runFx", R.runFx(), C.runFx())
	_helper("helper:fleetFxList:no_run", "fleetFxList", R.fleetFxList(), C.fleetFxList())
	for h in L.hulls:
		_helper("helper:factionOfTpl:" + h, "faction", R.factionOfTpl(h), C.factionOfTpl(h))
		for c in L.cores + ["no_row", null]:
			var sp := _spec(h); sp["core"] = c
			R.RUN = _run_of(sp); C.RUN = _run_of(sp)
			_helper("helper:coreEatFx:%s:%s" % [h, str(c)], "fx", R.coreEatFx(_ship_of(sp)), C.coreEatFx(_ship_of(sp)))
	R.RUN = null; C.RUN = null
	_helper("helper:factionOfTpl:unknown_hull", "faction", R.factionOfTpl("no_such_hull"), C.factionOfTpl("no_such_hull"))
	var weapons: Array = R.WPN.keys(); weapons.sort()
	var facs: Array = R.FACTIONS.keys(); facs.sort()
	for f in facs + [null]:
		for w in weapons:
			_helper("helper:wName:%s:%s" % [str(f), w], "name", R.wName(f, w), C.wName(f, w))
		var ra: Array = []; var ca: Array = []
		for w in weapons:
			ra.append(R.mkWeapon(w, "F", {})); ca.append(C.mkWeapon(w, "F", {}))
		_helper("helper:nameWeapons:" + str(f), "weapons", R.nameWeapons(f, ra), C.nameWeapons(f, ca))
	var fxs := [{}, {"battShots": 1}, {"flakPlus": 1}, {"flakPlus": 2}, {"torpCd": 1}, {"torpCd": 3}, {"prowRange": 1},
		{"lanceRange": 1}, {"battShots": 2, "flakPlus": 1, "torpCd": 1, "prowRange": 1, "lanceRange": 1}]
	for w in weapons:
		for arc in ["F", "S", "P", "A", "T"]:
			for i in fxs.size():
				_helper("helper:mkWeapon:%s:%s:%d" % [w, arc, i], "weapon", R.mkWeapon(w, arc, fxs[i]), C.mkWeapon(w, arc, fxs[i]))
	for slow in [{}, {"lockerSlow": 1}]:
		for half in 25:
			var sp := float(half) * 0.5
			_helper("helper:lockerSpeed:%s:%s" % [str(sp), str(slow.size())], "speed", R.lockerSpeed(sp, slow), C.lockerSpeed(sp, slow))


# ---------------------------------------------------------------- self-test: the sweep must catch a planted divergence
func _self_test() -> Array:
	var bad: Array = []
	var saved_fx = C.BOON_FX
	var saved_mods = C.MODULES
	var h: String = L.hulls[0]
	var mod: String = L.mods[0]
	var boon := "e_spread" if C.BOON_FX.has("e_spread") else str(L.boons[0])
	var planted: Dictionary = saved_fx.duplicate(true)
	planted[boon][1] = {"spread": 0.0123}   # a one-copy table edit, like TREE_FX["khepra:A:0:0"]
	C.BOON_FX = planted
	var sp := _spec(h); sp["boons"] = [[boon, 1]]
	var caught := _judge("self-test", sp)
	if caught.is_empty() or not str(caught[0]).contains("fx differs"):
		bad.append("self-test: a planted BOON_FX difference was not reported (%s)" % str(caught))
	sp["boons"] = [[boon, 0]]
	if not _judge("self-test", sp).is_empty(): bad.append("self-test: an untouched rarity was reported")
	# an ALLOWED entry covers its own input and field only...
	allowed["boon:%s:1|fx" % boon] = "self-test"
	sp["boons"] = [[boon, 1]]
	if not _judge("self-test", sp).is_empty(): bad.append("self-test: an ALLOWED entry did not cover its input")
	# ...and cannot hide a second, unreviewed difference in the same case: one in a field the entry does not name...
	var planted_mods: Dictionary = saved_mods.duplicate(true)
	var mod_fx: Dictionary = planted_mods[mod]["fx"]
	mod_fx["hpPct"] = float(saved_mods[mod]["fx"].get("hpPct", 0.0)) + 0.0456
	C.MODULES = planted_mods
	sp["mods"] = [mod]
	var hidden := _judge("self-test", sp)
	if not hidden.any(func(x): return str(x).contains("maxHp differs")):
		bad.append("self-test: an ALLOWED entry hid an unreviewed module hull difference (%s)" % str(hidden))
	# ...or one in the same field, found by taking the covered input out and comparing again
	mod_fx.erase("hpPct")
	if saved_mods[mod]["fx"].has("hpPct"): mod_fx["hpPct"] = saved_mods[mod]["fx"]["hpPct"]
	mod_fx["feast"] = float(saved_mods[mod]["fx"].get("feast", 0.0)) + 0.0456   # feast reaches only the fx field
	hidden = _judge("self-test", sp)
	if not hidden.any(func(x): return str(x).contains("still differs with boon:")):
		bad.append("self-test: an ALLOWED entry hid an unreviewed module effect difference (%s)" % str(hidden))
	allowed.erase("boon:%s:1|fx" % boon)
	used.erase("boon:%s:1|fx" % boon)
	C.BOON_FX = saved_fx
	C.MODULES = saved_mods
	sp = _spec(h); sp["boons"] = [[boon, 1]]; sp["mods"] = [mod]
	if not _judge("self-test", sp).is_empty(): bad.append("self-test: the restored tables still differ")
	cases = 0
	typed.clear()
	return bad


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
	for k in ALLOWED:
		if str(ALLOWED[k]).strip_edges().length() < 20: failures.append("ALLOWED %s needs a real reason" % k)
	var st := _self_test()
	failures.append_array(st)
	var counts := {}
	track_typed = true
	_section_a(); counts["A"] = cases
	track_typed = false
	_section_b(); counts["B"] = cases - counts["A"]
	_section_c(); counts["C"] = cases - counts["A"] - counts["B"]
	_section_d(); counts["D"] = cases - counts["A"] - counts["B"] - counts["C"]
	_section_e()
	for k in ALLOWED:
		if not used.has(k): failures.append("ALLOWED %s is stale: no case needed it, so remove it" % k)
	print("derive parity: %d hulls, %d modules, %d perks, %d Aspects, %d relics, %d admirals, %d protocols x 4 rarities, %d cores" % [
		L.hulls.size(), L.mods.size(), L.perks.size(), L.asps.size(), L.relics.size(), L.adms.size(), L.boons.size(), L.cores.size()])
	print("derive parity: cases A %d, B %d, C %d, D %d (%d in all), %d helper comparisons, self-test %s" % [
		counts["A"], counts["B"], counts["C"], counts["D"], cases, helper_checks, "PASS" if st.is_empty() else "FAIL"])
	var by_types := {}   # "rules type|campaign type" -> ["field count", ...]
	for k in _sorted(typed):
		var pair := "%s|%s" % [type_string(typed[k][2]), type_string(typed[k][3])]
		if not by_types.has(pair): by_types[pair] = []
		by_types[pair].append("%s %d" % [k, typed[k][0]])
	for pair in _sorted(by_types):
		print("derive parity: information: %d fields are %s in rules.gd and %s in campaign.gd at the same value (section A cases): %s" % [
			by_types[pair].size(), pair.split("|")[0], pair.split("|")[1], ", ".join(by_types[pair])])
	for line in failures.slice(0, 40): printerr("FAIL: ", line)
	if failures.size() > 40: printerr("FAIL: ... and %d more" % (failures.size() - 40))
	var allowed_n := 0
	for k in used: allowed_n += int(used[k])
	print("CI_CHECK_REPORT: derive parity: %d cases and %d helper comparisons, %d divergences, %d covered by %d ALLOWED entries" % [
		cases, helper_checks, failures.size(), allowed_n, ALLOWED.size()])
	print("derive parity: %s in %d ms" % ["PASS" if failures.is_empty() else "FAIL (%d)" % failures.size(), Time.get_ticks_msec() - t0])
	quit(1 if not failures.is_empty() else 0)
