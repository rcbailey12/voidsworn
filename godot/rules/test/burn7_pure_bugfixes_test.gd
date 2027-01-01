# Issue 4767. Exercise the orders on open boards and inspect the shots and repairs they actually produced.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")

class Probe extends "res://rules/rules.gd":
	var searches := 0
	var hunts := 0
	var chosen
	func autoBlink(u):
		searches += 1
		chosen = super.autoBlink(u)
		return chosen
	func huntStart(u) -> void:
		hunts += 1
		super.huntStart(u)

var api = API.new()
var R = Probe.new()
var B: Dictionary
var P: Array
var E: Array
var bad := 0
var checks := 0

func _init() -> void:
	GUARD.arm(self, "burn7_pure_bugfixes_test")
	api.R = R
	var err: String = R.load_tables(API.TABLES_PATH)
	if err != "":
		printerr(err); quit(2); return
	pods()
	copy_shot()
	rotation()
	carrier_frame()
	wall()
	wall_mounts()
	reserve()
	growth()
	feast()
	armor()
	vector()
	cards()
	blink()
	print("Issue 4767: %d checks, %d failures" % [checks, bad])
	quit(1 if bad else 0)

func want(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		bad += 1
		printerr("FAIL ", msg)

func fresh(adm: String, fleet: Array, enemies, picks := [], more := {}) -> void:
	api.new_battle_scenario({"seed": 7, "sector": 1, "admiral": adm, "fac_player": R.ADMIRALS[adm]["fac"], "fleet": fleet,
		"fac": "hullbreakers", "enemies": enemies, "obj": "rout", "shape": "open", "map": "open", "dep": "line",
		"kind": "battle", "undo": true, "lineage": {"id": adm, "picks": picks, "capstone": null}}.merged(more, true))
	B = R.B; B["terrain"] = {}; B["cp0"] = null; R._tc = {}
	P = R.caps("player"); E = R.caps("enemy")
	for i in P.size(): P[i].merge({"q": 8, "r": 4 + 4 * i, "facing": 0}, true)
	for i in E.size(): E[i].merge({"q": 12, "r": 4 + 3 * i, "facing": 3}, true)
	R.events.clear(); R.rng.rnd_seed(7)
	want(api.halted.is_empty() and not E.is_empty(), adm + " battle setup")

func gun(damage: int, arc := "T", reach := 8) -> Dictionary:
	return R.mkWeapon("autocannon", arc, {}).merged({"shots": 1, "dmg": damage, "r": reach, "opt": reach, "acc": 999,
		"off": 0, "fired": false, "cdLeft": 0}, true)

func pods() -> void:
	fresh("matriarch", ["b_brood", "b_brood", "b_brood"], ["c_raider"], ["A:0:0"])
	P[1]["hangar"] += 1
	B["round"] = 2
	want(R.cmdTier() == 1 and R.useCommand("player"), "Spore surge at tier 1")
	var counts := []
	for pod in P:
		counts.append(B["units"].filter(func(x): return x.get("parent") == pod["id"] and R.jt(x.get("extra"))).size())
	want(counts == [1, 2, 1], "Choose the Carrier, extra wings by pod " + str(counts))

func copy_shot() -> void:
	for forward in [true, false]:
		fresh("sekhmar", ["d_harvester"], ["c_raider", "c_raider"], ["A:1:0"])
		E[0].merge({"q": 10, "r": 3, "hp": 1, "shp": 0}, true)
		R.syncShields(E[0])
		E[1].merge({"q": 12 if forward else 4, "r": 4, "hp": 1000, "maxHp": 1000, "sec": null}, true)
		for w in P[0]["weapons"]: w["acc"] = 999
		want(R.useCommand("player") and R.jt(E[0].get("dead")), "Zenith must kill the first ship")
		var shots = R.events.filter(func(e): return e.t == "fire" and e.target == E[1]["id"])
		want(B["treeStats"].get("sekhmar:A:1:0") == 1 and not shots.is_empty() and shots.back().weapon_id == ("doom" if forward else "gauss"),
			"The Copy Fires Again, forward %s, shots %s" % [forward, shots.map(func(e): return e.weapon_id)])

func rotation() -> void:
	for gain in [-1, 0, 1]:
		fresh("maren", ["h_picket", "h_picket"], ["c_raider"], ["A:1:1"])
		var u = P[0]; var v = P[1]
		want(R.useCommand("player"), "Maren command")
		v["q"] = 9; v["r"] = 4; v["weapons"] = [gun(10, "T", 3)]
		E[0]["q"] = 12 if gain < 0 else (5 if gain > 0 else 16)
		R.treeRotSwap(u)
		want(u.q == (9 if gain > 0 else 8) and v.q == (8 if gain > 0 else 9) and R.jt(u.get("treeRotUsed")) == (gain > 0),
			"Standard Rotation, gain sign %d" % gain)

func carrier_frame() -> void:
	# Generated opponents are the only ones eligible for the flak refit.
	for adm in ["sekhmar", "matriarch"]:
		fresh(adm, ["d_harvester"] if adm == "sekhmar" else ["b_brood"], null, [], {"aspect": "hive" if adm == "sekhmar" else null, "sector": 3})
		var refits = E.filter(func(u): return R.jt(u.get("pdRefit")) and R._has_flak(u))
		want(not refits.is_empty() if adm == "matriarch" else refits.is_empty() and not B.has("adaptWings"), "Carrier Frame refits for " + adm)

func hit_shield(torp := false) -> Array:
	var t = P[0]; var att = E[0]
	t["shp"] = 1; R.syncShields(t)
	att["weapons"] = [R.mkWeapon("torp", "T", {}).merged({"acc": 999, "off": 0, "fired": false, "cdLeft": 0}, true) if torp else gun(5)]
	R.events.clear(); R.rng.rnd_seed(7)
	want(R.fireWeapon(att, 0, t) and t.shp == 0, "hit must empty the shield")
	return R.events.filter(func(e): return e.t == "fire" and e.unit == t.id and e.target == att.id).map(func(e): return e.weapon)

func wall() -> void:
	for braced in [true, false]:
		fresh("thale", ["penitent"], ["c_raider"], ["A:2:1"])
		var t = P[0]; var att = E[0]
		want(R.useCommand("player"), "Thale command")
		t["braced"] = braced; t["facing"] = 3
		t["weapons"] = [gun(99, "F"), gun(100, "T", 2)]
		want(hit_shield().is_empty() and not t.get("treeAnswerUsed"), "out of arc and range must save the answer")
		t.weapons.append_array([gun(80).merged({"off": 1}, true), gun(70).merged({"cdLeft": 1}, true),
			gun(60).merged({"fired": true}, true), gun(50).merged({"k": "flak"}, true), gun(12),
			gun(5).merged({"shots": 3}, true), gun(15)])
		if braced:
			want(not R.shotOk(t, t.weapons[6], att) and not R.fireWeapon(t, 6, att) and not R.treeExtraShot(t, 6, att, {}), "ordinary braced shots")
		att.merge({"hp": 500, "maxHp": 500, "sec": null, "shp": 0}, true)
		R.syncShields(att)
		var reply := hit_shield()
		want(reply == [7] and t.get("treeAnswerUsed") == 1 and att.hp < 500, "strongest ready answer, first on ties: " + str(reply))
		want(t.braced == braced and not t.weapons[7].fired and hit_shield().is_empty(), "answer is free, once per battle")
	for torp in [false, true]:
		fresh("thale", ["penitent"], ["c_raider"], ["A:2:1"])
		want(R.useCommand("player"), "Thale final duel")
		P[0]["weapons"] = [gun(100), gun(200).merged({"cdLeft": 1}, true)]
		want(api.order(P[0].id, "brace") and P[0].braced and P[0].weapons[0].fired, "Brace locks the guns")
		E[0]["hp"] = 1
		want(hit_shield(torp) == [0] and E[0].dead and B.get("over") == "win" and P[0].get("treeAnswerUsed") == 1, "killing answer ends battle, torpedo %s" % torp)
		want(P[0].braced and P[0].weapons[0].fired and P[0].weapons[1].cdLeft == 1, "answer preserves Brace and cooldowns")

# All 16 availability masks, facing toward and away. The list gives the expected rank independently of the shot chooser.
func wall_mounts() -> void:
	fresh("thale", ["penitent"], ["c_raider"], ["A:2:1"])
	var t = P[0]; var att = E[0]
	want(R.useCommand("player"), "mount sweep command")
	t["braced"] = true
	att.merge({"hp": 9999, "maxHp": 9999, "sec": null}, true)
	for facing in [0, 3]:
		t["facing"] = facing
		for mask in 16:
			t["weapons"] = [gun(5), gun(16, "F"), gun(6).merged({"shots": 2}, true), gun(12)]
			for i in 4: t.weapons[i]["off"] = 0 if mask & (1 << i) else 1
			var order := [1, 2, 3, 0] if facing == 0 else [2, 3, 0]
			var expected := order.filter(func(i): return mask & (1 << i)).slice(0, 1)
			R.events.clear()
			var answered = R.treeWallAnswer(t, att)
			var shots = R.events.filter(func(e): return e.t == "fire").map(func(e): return e.weapon)
			want(shots == expected and answered == (expected.size() == 1), "answer facing %d mask %d: %s vs %s" % [facing, mask, shots, expected])

func reserve() -> void:
	fresh("thale", ["warden", "penitent"], ["c_raider"], ["B:0:1"])
	var u = api.unit(B.treeReserve[0]); var prow = u.sec.prow; var forward = u.weapons[2]
	u["hp"] = 10; R.damageSection(u, "prow", prow.max, E[0]); R.damageSection(u, "mid", 3, E[0])
	for h in R.boardHexes(): B["terrain"][R.hkey(h.q, h.r)] = "rock"
	B["round"] = 2; R.treeRoundStart()
	want(u.treeOff == 1 and u.hp == 10 and prow.broken and forward.off >= 99, "blocked reserve must stay damaged")
	B["terrain"] = {}; B["round"] = 3; R.treeRoundStart()
	want(u.treeOff == 0 and u.hp == u.maxHp and u.sec.values().all(func(s): return s.hp == s.max and not s.get("broken")) and forward.off == 0,
		"reserve enters with every section and its prow gun restored")
	fresh("thale", ["warden", "ascendant"], ["c_raider"], ["B:0:1"])
	u = api.unit(B.treeReserve[0])
	R.damageSection(u, "prow", u.sec.prow.max, E[0])
	var edge = R.edgeHex("player")
	for h in R.boardHexes():
		if h.q != edge.q or h.r != edge.r: B.terrain[R.hkey(h.q, h.r)] = "rock"
	want(R.hx2(u) and R.edgeHex("player") != null, "one empty hex for a two-hex reserve")
	B["round"] = 2; R.treeRoundStart()
	want(u.treeOff == 1 and B.treeReserve.has(u.id) and u.sec.prow.broken, "no room for the bow, no reserve repair")

func growth() -> void:
	fresh("mending", ["b_brood", "b_brood", "b_brood"], ["c_raider"], ["A:0:0", "A:1:1"])
	var plain = P[0]; var chosen = P[1]; var deep = P[2].sec.prow
	B["treeChoices"] = {"ship": chosen.id}
	for u in [plain, chosen]: R.damageSection(u, "prow", 1, E[0])
	R.damageSection(P[2], "prow", deep.max - 1, E[0])
	want(R.useCommand("player") and plain.sec.prow.hp == plain.sec.prow.max and chosen.sec.prow.hp == chosen.sec.prow.max, "surge fills both prows")
	var first = deep.hp - 1
	# Only the prows were damaged during the surge. Both ships take the same new wound before the repeat.
	for u in [plain, chosen]:
		R.damageSection(u, "mid", 5, E[0])
		want(u.sec.mid.hp == u.sec.mid.max - 5, "new midships damage before the repeat")
	B["round"] += 1; R.treeRoundStart()
	want(chosen.sec.mid.hp == chosen.sec.mid.max, "Grow Where It Hurts redirects the repeat to the new wound")
	want(plain.sec.mid.hp == plain.sec.mid.max - 5, "a whole prow on an unchosen ship cannot pass its repair to midships")
	want(first > 0 and deep.hp == 1 + 2 * first, "a still damaged section gets the same repair twice")

func feast() -> void:
	for missing in [50, 2]:
		fresh("matriarch", ["b_brood"], ["c_raider", "c_raider"], ["B:0:0"])
		var pod = P[0]; pod["treeRole"] = "mend"; pod["maxHp"] = 200; pod["hp"] = 200 - missing
		# A wing kill isolates Spore feast from the fleet's separate feed on ship kills.
		R.killUnit(R.makeWing(E[0], {"q": 11, "r": 5}, "fighter"), R.squadronsOf(pod)[0])
		var heals = R.events.filter(func(e): return e.t == "heal" and e.source == "feast" and e.unit == pod.id)
		var due := mini(missing, 13) # 6% of 200 is 12. Mend adds one.
		want(pod.hp == 200 - missing + due and heals.size() == 1 and heals[0].amount == due, "Spore feast, missing %d" % missing)

func armor() -> void:
	fresh("maren", ["h_vanguard"], ["c_raider"], ["A:2:1"])
	var ship = P[0]; var wing = R.squadronsOf(ship)[0]
	want(R.useCommand("player"), "Iron wall")
	wing.erase("treeRoundFired")
	want(not R._filed_armor(wing) and R._filed_armor(ship) and R.cmdTaken(ship) < R.cmdTaken(wing), "Filed armor is ship only")
	ship["treeRoundFired"] = 1
	want(not R._filed_armor(ship), "firing ends the extra cut")

func vector() -> void:
	for air in [false, true]:
		fresh("maren", ["h_vanguard"], ["b_brood" if air else "c_raider"])
		var u = P[0]; var wings = R.squadronsOf(u)
		want(wings.size() == 1 and wings[0].t.sq == ("fighter" if air else "bomber"), "Vector first launch, air %s" % air)
		want(R.wingKind(u) == "bomber", "Vector with a screen or no enemy air")
		wings[0]["dead"] = true
		if not air: R.makeWing(E[0], {"q": 13, "r": 5}, "fighter")
		want(R.wingKind(u) == "fighter", "Vector replacement against hostile air")

func cards() -> void:
	var row: Dictionary = R.TB.HULL_VARIANTS["d_jackal_h"]
	var hp = R.HULLS["d_jackal_h"].hp
	var lines := FileAccess.get_file_as_string("res://story/unlocks.md").split("\n")
	want(hp == 67 and hp == R.HULLS["d_jackal"].hp - 15 and row.mod.hp == hp and row.d.contains("(67)") and
		Array(lines).any(func(line): return line.contains("d_jackal_h") and line.contains("15 less hull (67)")), "Archive guard hull and unlock text")
	var trees = R.LINEAGE_TREES
	want(trees.matriarch.branches.A.tiers[0][0].d == "Your largest pod releases one more spore wing than the others.", "largest pod card")
	var repeat: String = trees.mending.branches.A.tiers[1][1].d
	want(repeat.contains("same amount at the start of the next round") and repeat.contains("Only the ship chosen for Grow Where It Hurts can heal another damaged section"), "Growth Holds the Wound fallback")
	var answer: String = trees.thale.branches.A.tiers[2][1].d.to_lower()
	want(answer.contains("strongest") and answer.contains("braced") and answer.contains("once per ship per battle"), "Wall Answers card")

func blink() -> void:
	for via_api in [true, false]:
		for mode in ["explicit", "null", "empty", "invalid", "blocked"]:
			fresh("malek", ["penitent", "warden"], ["c_raider"], ["A:2:0"])
			var u = P[0]; var tag := "blink %s via API %s" % [mode, via_api]
			u["ab"] = "blink"; u["abCd"] = 0
			if mode == "blocked":
				for h in R.blinkHexes(u): B["terrain"][R.hkey(h.q, h.r)] = "rock"
			var arg = null
			if mode == "empty": arg = {}
			if mode == "explicit": arg = {"hex": R.blinkHexes(u)[0]}
			if mode == "invalid": arg = {"hex": {"q": u.q, "r": u.r}}
			R.searches = 0; R.hunts = 0; R.chosen = null
			var ok = api.ability(u.id, arg) if via_api else R.useAbility(u, arg)
			want(R.searches == (1 if mode in ["null", "empty"] else 0), tag + " searches " + str(R.searches))
			if mode in ["invalid", "blocked"]:
				want(not ok and R.hunts == 0 and u.get("treePreyRear") == null, tag + " refusal must skip hunt")
			else:
				var dest = arg.hex if mode == "explicit" else R.chosen
				want(ok and dest != null and u.q == dest.q and u.r == dest.r, tag + " must land on the chosen hex")
				if via_api: want(R.hunts == 1 and u.get("treePreyRear") != null, tag + " must start the hunt once")
			# Same check after u rotates in place, so its own undo stays live on refusal and clears on success.
			fresh("malek", ["penitent", "warden"], ["c_raider"], ["A:2:0"])
			u = P[0]; u["ab"] = "blink"; u["abCd"] = 0
			if mode == "blocked":
				for h in R.blinkHexes(u): B["terrain"][R.hkey(h.q, h.r)] = "rock"
			if mode == "explicit": arg = {"hex": R.blinkHexes(u)[0]}
			if mode == "invalid": arg = {"hex": {"q": u.q, "r": u.r}}
			want(api.rotate(u.id, 1) and R.canUndo(u), tag + " needs an active undo")
			R.searches = 0; R.hunts = 0; R.chosen = null
			ok = api.ability(u.id, arg) if via_api else R.useAbility(u, arg)
			want(R.searches == (1 if mode in ["null", "empty"] else 0), tag + " undo searches " + str(R.searches))
			if mode in ["invalid", "blocked"]:
				want(not ok and R.hunts == 0 and api.undo(u.id), tag + " refusal must preserve undo and skip hunt")
			else:
				var dest = arg.hex if mode == "explicit" else R.chosen
				want(ok and dest != null and u.q == dest.q and u.r == dest.r and not R.canUndo(u), tag + " undo pass must land and spend undo")
				if via_api: want(R.hunts == 1, tag + " undo pass must call huntStart once")
