# Issue 5183 (P6-03, Slice M1): Ninefold Maw Bio-fleet regrowth readout checks.
extends SceneTree
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")
const Guard := preload("res://tools/ci/check_guard.gd")
const Kit := preload("res://tools/ci/fuzz_kit.gd")
const Card := preload("res://ui/battle/battle_plan_card.gd")
const HUNTER := {"fac": "eclipse", "name": "Valk", "title": "Marshal", "persona": "proud", "traits": ["gunnery"], "weak": [], "revealed": [], "adapt": [], "scars": 0}
var K := Kit.new("boss_readout", "res://ui/battle/test/boss_readout_check.gd")
var R: Variant:
	get: return K.R
var bad := 0

func _init() -> void:
	Guard.arm(self, "boss_readout_check")
	var err := K.load_rules(); if err != "": printerr("FAIL  ", err); quit(1); return
	for m: Dictionary in (Card.BossReadout as GDScript).get_script_method_list(): check(int(m["flags"]) & METHOD_FLAG_STATIC != 0, "static " + str(m["name"]))
	for p: Dictionary in (Card.BossReadout as GDScript).get_script_property_list(): check(int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE == 0, "stateless " + str(p["name"]))
	_maw_parity(); _guards()
	var fault := K._faults.take(); check(fault == "", "engine fault: " + fault); K.close(); print("boss_readout_check: %s (%d failures)" % ["PASS" if bad == 0 else "FAIL", bad]); quit(1 if bad > 0 else 0)
func check(ok: bool, what: String) -> bool:
	if not ok: bad += 1; printerr("FAIL  ", what)
	return ok
func _state() -> String: return var_to_str([R.B, R.RUN, R.META, R.UID, R.rng.rng_s, R.events, R._ob, K.api.phase, K.api.version])
func _deal(seed_n: int, fac: String, enemies: Array, extra := {}) -> void: K.deal({"seed": seed_n, "kind": "boss", "fac": fac, "admiral": "malek", "fleet": ["penitent", "harrow"], "enemies": enemies}.merged(extra, true))
func _warn() -> void: R.B["cmdENext"] = null; R.B["cmdEUsed"] = false; R.B["round"] = 3; R.bossCmdTick()
func _plain(v: Variant) -> bool:
	if v is Object: return false
	if v is Dictionary: return (v as Dictionary).is_read_only() and (v as Dictionary).values().all(_plain)
	return ((v as Array).is_read_only() and (v as Array).all(_plain)) if v is Array else true
func _fire_gains() -> Dictionary:
	var live: Dictionary = R.B; R.B = live.duplicate(true); var before := {}; var gains := {}
	for u_v: Variant in R.B["units"]: before[str(u_v["id"])] = float(u_v["hp"])
	R.B["round"] = int(R.B["cmdENext"]); R.bossCmdFire()
	for u_v: Variant in R.B["units"]:
		var d := float(u_v["hp"]) - float(before[str(u_v["id"])]); if d > 0.0: gains[str(u_v["id"])] = int(Card.BossReadout.JSM.jsround(d))
	R.B = live; R.events.clear(); R.structured_events_q.clear(); return gains
func _maw_parity() -> void:
	var kits: Array = []
	for alt: bool in [true, false]:
		R.UID = 1; _deal(5183, "chorus", ["b_boss", "b_razor", "b_spitter", "b_drone", "b_drone", "b_drone", "b_drone"], {"alt": alt})
		var boss: Dictionary = K.boss(); var pid := str(K.P[0]["id"]); var wings := K.wings(); check(wings.size() >= 1 and str(wings[0]["tpl"]) == "spore", "spore wing present")
		for w_v: Variant in wings: w_v["hp"] = 10.0
		boss["hp"] = float(boss["maxHp"]) - 40.0; boss["st"]["fire"] = 2; K.E[1]["hp"] = 10.0; K.E[2]["hp"] = 20.0; K.E[2]["st"]["fire"] = 3
		K.E[3]["hp"] = 10.0; K.E[3]["burning"] = true; K.E[3]["st"]["fire"] = 0; K.E[4]["sec"]["prow"]["hp"] = 1.0
		K.E[5]["hp"] = 10.0; K.E[5]["dead"] = true; K.E[5]["riseAt"] = 4; K.E[6]["hp"] = 10.0; K.E[6]["treeOff"] = 1; K.P[0]["hp"] = 10.0; K.P[1]["hp"] = 10.0
		R.B["cmdENext"] = null; R.B["cmdEUsed"] = false; R.B["round"] = 3; check(not Card.spec_for(R, pid).has("kit"), "unwarned emits no kit")
		R.bossCmdTick(); var before := _state(); var spec := Card.spec_for(R, pid)
		check(_state() == before and spec.get("threat") == Card.ThreatWatch.read(R, pid, alt) and spec.has("kit"), "pure read and untouched threat")
		var kit: Dictionary = spec.get("kit", {}); var got := {}; var ids: Array = []; check(_plain(kit) and str(kit.get("unit", "")) == str(boss["id"]) and kit.get("order") == &"restore", "immutable kit")
		for item: Dictionary in kit.get("recipients", []):
			var uid := str(item["id"]); var is_b := uid == str(boss["id"]); ids.append(uid); got[uid] = int(item["heal"])
			check(item["kind"] == (&"boss" if is_b else &"capital") and (item["foot"] as Array).size() == (2 if is_b else 1), "kind/foot")
		check(ids == [str(boss["id"]), str(K.E[1]["id"]), str(K.E[2]["id"])] and got == _fire_gains(), "membership and heal parity: %s" % [got])
		R.B["round"] = int(R.B["cmdENext"]) + 1; check(Card.spec_for(R, pid).get("kit") == kit, "skipped activation keeps kit")
		kits.append(kit); R.bossCmdFire(); check(not Card.spec_for(R, pid).has("kit"), "spent order clears kit")
	check(kits.size() == 2 and kits[0] == kits[1], "Classic and Alternating parity")
func _guards() -> void:
	_deal(5184, "chorus", ["b_boss", "b_razor"], {"hunter": HUNTER.duplicate(true)})
	var jb: Dictionary = K.boss(); var hs := K.E.filter(func(u): return R.jt(u.get("hunterFlag"))); var jpid := str(K.P[0]["id"])
	if check(hs.size() == 1, "joined Hunter present"):
		var hu: Dictionary = hs[0]; jb["hp"] = float(jb["maxHp"]) - 30.0; hu["hp"] = 10.0; _warn()
		var jk: Dictionary = Card.spec_for(R, jpid).get("kit", {})
		check(not R.jt(jb.get("hunter")) and R.jt(hu.get("hunter")) and (jk.get("recipients", []) as Array).map(func(x): return str(x["id"])) == [str(jb["id"]), str(hu["id"])], "joined Hunter included")
		R.B["hunter"]["weak"] = R.TB["HUNTER_WEAK"].keys(); check(Card.spec_for(R, jpid).get("kit", {}) == jk, "no hidden Hunter leak")
	for fac: String in ["sunward", "hullbreakers", "glasswrights", "eclipse", "meridian"]:
		_deal(5185, fac, [str(R.HULLS.keys().filter(func(id): return R.HULLS[id].get("fac") == fac and R.jt(R.HULLS[id].get("boss")))[0])])
		K.boss()["hp"] = float(K.boss()["maxHp"]) - 20.0; _warn(); check(R.B.get("cmdENext") != null and not Card.spec_for(R, str(K.P[0]["id"])).has("kit"), "non-Maw " + fac)
	_deal(5186, "chorus", ["b_razor"], {"kind": "battle", "hunter": HUNTER.duplicate(true)})
	K.E[0]["t"]["boss"] = false; K.E[0]["boss"] = false; check(not Card.spec_for(R, str(K.P[0]["id"])).has("kit"), "pure Hunter")
	_deal(5187, "chorus", ["b_boss", "b_razor"]); var boss: Dictionary = K.boss(); var esc: Dictionary = K.E[1]; var pid := str(K.P[0]["id"])
	boss["hp"] = float(boss["maxHp"]) - 20.0; esc["hp"] = 20.0; _warn(); check(Card.BossReadout.read(R, esc).is_empty() and Card.BossReadout.read(R, boss, {"kind": &"hunter", "unit": str(boss["id"])}).is_empty(), "wrong owner")
	for p: Array in [["hunterFlag", true], ["side", "player"], ["fac", "eclipse"], ["tpl", "b_razor"], ["boss", false], ["dead", true], ["fled", true], ["treeOff", 1], ["q", -99]]: _probe(boss, str(p[0]), p[1], boss)
	var bq: Variant = boss["q"]; var br: Variant = boss["r"]; var bf: Variant = boss["facing"]; boss.merge({"q": 0, "r": 0, "facing": 3}, true); check(Card.BossReadout.read(R, boss).is_empty(), "bow off-board"); boss.merge({"q": bq, "r": br, "facing": bf}, true)
	for p: Array in [["hp", null], ["hp", NAN], ["burning", "yes"], ["q", -99]]: _probe(esc, str(p[0]), p[1], boss)
	boss["burning"] = true; esc["hp"] = esc["maxHp"]; var ek: Dictionary = Card.spec_for(R, pid).get("kit", {}); check(not ek.is_empty() and (ek["recipients"] as Array).is_empty(), "empty recipients")
	R.B["over"] = true; check(Card.BossReadout.read(R, boss).is_empty(), "over"); R.B["over"] = false; var held: Variant = R.B; R.B = null; check(Card.BossReadout.read(R, boss).is_empty(), "null B"); R.B = held
func _probe(t: Dictionary, key: String, val: Variant, boss: Dictionary) -> void:
	var had := t.has(key); var old: Variant = t.get(key)
	if val == null: t.erase(key)
	else: t[key] = val
	check(Card.BossReadout.read(R, boss).is_empty(), "reject " + key)
	if had: t[key] = old
	else: t.erase(key)
