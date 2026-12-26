# R246 shield pool (issue 371): replay the saved hits and shield turns.
# Saved from contrib/opus/tools/shield_pool_tests.js at the R405 cutover.
# Replay the saved baseline with -- res://rules/test/shield_pool_cases.json.
# Issue 4651 (row 01.6): then the Chain Lightning cases, live. The cut waits for the next recharge the broken shield really gets.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
const JSM = preload("res://rules/jsm.gd")

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Expected the saved fixture JSON path"); quit(2); return
	var fx = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if not fx is Dictionary:
		printerr("Cannot read saved fixtures"); quit(2); return
	var api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	var R = api.R
	fx = R._dec(fx)   # the browser writes non-integers as exact IEEE hex
	var bad := 0; var steps := 0
	for row in fx.cov:
		var got = R.shieldCov(row.fac, row.cls)
		if JSM.canon(got) != JSM.canon(row.cov):
			printerr("coverage ", row.tpl, ": got ", got, ", expected ", row.cov); bad += 1
	for q in fx.seqs:
		api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": q.pfac, "fleet": [q.p], "fac": q.efac, "enemies": [q.e],
			"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
		R.B["terrain"] = {}
		var t = null; var a = null
		for u in R.B["units"]:
			if R.jt(u.get("isSq")): u["dead"] = true; continue
			if u["side"] == "player" and t == null: t = u
			if u["side"] == "enemy" and a == null: a = u
		var start = {"shMax": t["shMax"], "regen": t["regen"], "cov": t["cov"]}
		if JSM.canon(start) != JSM.canon(q.start):
			printerr(q.note, ": start ", start, ", expected ", q.start); bad += 1; continue
		var want: Array = q.steps
		for i in range(want.size()):
			if i > 0:
				var op = q.ops[i - 1]
				if op[0] == "hit": R.applyHit(a, a["weapons"][int(op[3])], t, float(op[1]), int(op[2]))
				elif op[0] == "turn": R.startSideTurn(op[1])
				elif op[0] == "set": t["shp"] = op[1]; R.syncShields(t)
			var snap = {"shp": t["shp"], "sh": t["sh"]}
			steps += 1
			if JSM.canon(snap) != JSM.canon(want[i]):
				printerr(q.note, ": step ", i, " ", (q.ops[i - 1] if i > 0 else "start"), ": got ", snap, ", expected ", want[i]); bad += 1; break
	print("Shield pool: ", fx.cov.size(), " coverage rows and ", fx.seqs.size(), " sequences (", steps, " steps) against the saved cases; failures: ", bad)
	var chain := chain_cases(api) + chain_random(api)
	quit(1 if bad + chain > 0 else 0)

# ---------------- issue 4651: Chain Lightning's cut ----------------
# Each row: name, the target's fields, then one [shield gained, cut left] per turn start. The shield is broken and holds 400,
# an ordinary recharge gives 100 and Storm Capacitors 18% (72). Both wait through the last disabled turn.
const CHAIN := [
	["a Meridian ion lock: the cut waits one turn, then halves one recharge", {"chainCut": 0.5, "regenLock": 1}, [[0, 0.5], [50, 0], [100, 0]]],
	["a generator down for 2 turns: the cut waits for the first recharge", {"chainCut": 0.5, "off": 2}, [[0, 0.5], [0, 0.5], [50, 0], [100, 0]]],
	["a burnt out generator never uses the cut up", {"chainCut": 0.5, "off": 999}, [[0, 0.5], [0, 0.5], [0, 0.5]]],
	["locked and down with Storm Capacitors: both wait two turns and share the cut", {"chainCut": 0.5, "regenLock": 1, "off": 2, "storm": 0.18}, [[0, 0.5], [0, 0.5], [86, 0]]],
	["guard: both recharges wait through the final disabled turn", {"off": 1, "storm": 0.18}, [[0, 0], [172, 0]]],
	["guard: the cut waits for both recharges", {"chainCut": 0.5, "off": 1, "storm": 0.18}, [[0, 0.5], [86, 0]]],
	["guard: ordinary and storm recharge on one turn share one cut", {"chainCut": 0.5, "storm": 0.18}, [[86, 0], [172, 0]]],
	["guard: a cut that rounds the recharge to nothing is still used up", {"chainCut": 0.75, "regen": 1}, [[0, 0], [1, 0]]],
	["guard: a full cut on both recharges is used up in one turn", {"chainCut": 1.0, "storm": 0.18}, [[0, 0], [172, 0]]],
	["guard: a ship with no cut recharges in full", {}, [[100, 0], [100, 0]]],
]
func chain_cases(api) -> int:
	var bad := 0
	for row in CHAIN:
		var t = chain_target(api, "c_reaver"); var set: Dictionary = row[1]; var got := []
		if set.has("chainCut"): t["chainCut"] = set.chainCut
		if set.has("regenLock"): t["regenLock"] = set.regenLock
		if set.has("storm"): t["fx"] = t["fx"].duplicate(); t["fx"]["stormRegen"] = set.storm
		t["regen"] = set.get("regen", 100); t["st"]["shieldOff"] = set.get("off", 0)
		for i in row[2].size(): got.append(chain_turn(api.R, t))
		if JSM.canon(got) != JSM.canon(row[2]): printerr("chain: ", row[0], ": [gained, cut left] ", got, ", expected ", row[2]); bad += 1
	# The whole thing with real guns: one Meridian ion volley breaks the shield, so the same volley sets the cut and the lock.
	var R = api.R; var t = chain_target(api, "c_reaver"); var a = null
	for u in R.B["units"]:
		if u["side"] == "player" and not R.jt(u.get("isSq")): a = u; break
	a["fx"] = a["fx"].duplicate(); a["fx"]["chainSh"] = 0.5; a["crit"] = -1000; t["regen"] = 100; t["shp"] = 5; R.syncShields(t)
	var w = R.mkWeapon("ion", "T", {}); w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": 4, "acc": 999, "dmg": 60, "r": 20, "opt": 20}, true)
	a["weapons"] = [w]; R.rng.rnd_seed(7); R.fireWeapon(a, 0, t)
	if not (t["shp"] <= 0.5 and R.jt(t.get("regenLock")) and t.get("chainCut") == 0.5):
		printerr("chain: fixture: the ion volley left shield ", t["shp"], ", lock ", t.get("regenLock"), ", cut ", t.get("chainCut")); bad += 1
	var shot := []
	for i in 3: shot.append(chain_turn(R, t))
	if JSM.canon(shot) != JSM.canon([[0, 0.5], [50, 0], [100, 0]]): printerr("chain: a real ion volley: [gained, cut left] ", shot); bad += 1
	print("Chain Lightning: ", CHAIN.size() + 1, " cases; failures: ", bad)
	return bad

# Review tier 2 (RULEBOOK 2.10): 60 random runs of 12 turns. Two equal ships lose their shields, are locked, knocked out and given Storm
# Capacitors together, and only the first is ever cut. The second one shows which recharges really came that turn, so the rule needs no
# second copy here: the cut ship gets each of those recharges less its cut, and the cut is used up on that turn and on no other.
func chain_random(api) -> int:
	var dice := RandomNumberGenerator.new(); var bad := 0; var waits := 0; var final_waits := 0; var both := 0
	for run in 60:
		dice.seed = 4651 + run
		chain_target(api, "c_reaver", 2); var R = api.R
		var pair: Array = R.B["units"].filter(func(u): return u["side"] == "enemy" and not R.jt(u.get("isSq")))
		var regen := dice.randi_range(1, 60); var storm: float = [0.0, 0.18, 0.27][dice.randi_range(0, 2)]
		R.B["condRegen"] = [1, 1, 0.5][dice.randi_range(0, 2)]
		for u in pair:
			u.merge({"shMax": 400, "shp": 0, "hp": 9999, "maxHp": 9999, "sec": null, "regen": regen, "fx": u["fx"].duplicate()}, true)
			if storm > 0: u["fx"]["stormRegen"] = storm
		for turn in 12:
			if dice.randf() < 0.4: pair[0]["chainCut"] = maxf(float(R.z0(pair[0].get("chainCut"))), [1.0 / 3.0, 0.5, 2.0 / 3.0, 1.0][dice.randi_range(0, 3)])
			var lock := dice.randf() < 0.3; var off := dice.randi_range(1, 3) if dice.randf() < 0.25 else 0
			for u in pair:
				u["shp"] = 0; R.syncShields(u)   # broken again, so no recharge meets the top of the pool
				if lock: u["regenLock"] = 1
				u["st"]["shieldOff"] = maxi(u["st"]["shieldOff"], off)
			var last_off: bool = pair[0]["st"]["shieldOff"] == 1 and storm > 0 and not lock
			var cut := float(R.z0(pair[0].get("chainCut"))); R.events_on = true; R.events.clear(); R.startSideTurn("enemy")
			var came := {}
			for e in R.events:
				if e["t"] == "shield_regen" and e["unit"] == pair[1]["id"]: came[e["source"]] = e["amount"]
			var due := 0.0
			for k in came: due += JSM.jsround(came[k] * (1.0 - cut)) if cut > 0 else came[k]   # only a cut recharge is rounded
			var left := cut if came.is_empty() else 0.0
			if last_off and not came.is_empty():
				printerr("chain: random run ", run, " turn ", turn, " recharged while disabled: ", came); bad += 1; break
			waits += int(cut > 0 and came.is_empty()); final_waits += int(cut > 0 and last_off); both += int(cut > 0 and came.size() == 2)
			if absf(float(pair[0]["shp"]) - due) > 1e-9 or absf(float(pair[0]["chainCut"]) - left) > 1e-9:
				printerr("chain: random run ", run, " turn ", turn, ": cut ", cut, ", recharges ", came, ": gained ", pair[0]["shp"], ", expected ", due, "; cut left ", pair[0]["chainCut"], ", expected ", left); bad += 1; break
	if waits < 60 or final_waits < 15 or both < 40: printerr("chain: random fixture: only ", waits, " waits, ", final_waits, " final waits, ", both, " with both"); bad += 1
	print("Chain Lightning, random: 60 runs, ", waits, " waits, ", final_waits, " on the last disabled turn with Storm, ", both, " shared cuts; failures: ", bad)
	return bad

func chain_target(api, tpl: String, ships := 1) -> Dictionary:   # an enemy with a broken shield that can hold 400
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "meridian", "fleet": ["h_picket"], "fac": "hullbreakers", "enemies": [tpl, tpl].slice(0, ships),
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	api.R.B["terrain"] = {}
	for u in api.R.B["units"]:
		if u["side"] == "enemy" and not api.R.jt(u.get("isSq")):
			u.merge({"shMax": 400, "shp": 0, "hp": 9999, "maxHp": 9999, "sec": null}, true); api.R.syncShields(u)
			return u
	return {}

func chain_turn(R, t) -> Array:   # one turn start: what the shield gained, and the cut that is left
	var before := float(t["shp"]); R.startSideTurn("enemy")
	return [float(t["shp"]) - before, t["chainCut"]]
