# Issue 4572 (Wave B3): the rule fixes and the hull and price tuning that came with them.
#   godot --headless --path godot --script res://rules/test/wave_b3_balance_test.gd
# Every case fails on main e2328cc44c, except the "guard" cases, which hold the edge of a rule in place. The rule cases play the
# same battle from one seed with and without the skill, relic or doctrine, through the real shot, move, ram and Command calls.
# The last case is the property test for review tier 2 (RULEBOOK 2.10): it checks every step against the rule in plain words.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
var api
var R
var B: Dictionary
var P: Array   # your ships, without wings
var E: Array   # theirs
var why := []

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	var cases := [
		["1 Filed in Armor: a further 15% off every shot, small ones included, and the card says so", c_filed],
		["1 Filed in Armor: a wall at its limit still lets 5% of a hit through", c_filed_floor],
		["guard: Filed in Armor ends once the ship fires, and only your ships have it", c_filed_edges],
		["2 Stationary Volley: a Glasswright paid for holding still slips 1 hex at most", c_still_doctrine],
		["2 Locked Fire Table: the same limit, also under The Light Splits Three Ways", c_still_relic],
		["2 a second gun that earns the bonus takes back the slip the first gun left", c_still_second],
		["property: a second Scatter the light respects the remaining stationary slip, including after undo", c_second_scatter],
		["2 Fleet Elsewhere cannot buy back a stationary slip spent turning", c_still_grants],
		["guard: without the bonus the slip after firing is unchanged", c_slip_plain],
		["3 The Long Focus: the Meridian boss volley never gains it", c_boss_focus],
		["3 Inherited Aim: the Meridian boss volley never gains it", c_boss_aim],
		["guard: your own volley still gains both", c_own_volley],
		["4 Eclipse zenith: more staying power per command point than the flare", c_zenith],
		["5 Dominion: tougher per command point than the Vector cruiser, and its heavy battery keeps up with the Crusade's", c_dominion],
		["6 Gutship: a ram leaves its prow, and its rockets, in working order", c_ram_prow],
		["6 Gutship: the hull still pays the whole recoil, and a worn prow stays unbroken", c_ram_hull],
		["6 Hullbreaker and Glasswright yards: the markups are gone", c_prices],
		["guard: every hull and variant costs its value times its faction's price", c_cost_rule],
		["guard: each tuned variant is its base hull plus the changes its shipyard row lists, and its text says so", c_variant_rows],
		["property: 60 random battles under random legal orders keep every rule fix at every step", c_random],
	]
	var ok := 0; var bad := 0
	for c in cases:
		why = []
		c[1].call()
		if why.is_empty(): ok += 1; print("ok    ", c[0])
		else: bad += 1; printerr("FAIL  ", c[0], ": ", "; ".join(why))
	print("Issue 4572 balance tests: ", ok, " ok, ", bad, " FAIL")
	quit(1 if bad > 0 else 0)

func want(ok: bool, msg: String) -> void:
	if not ok: why.append(msg)

# ---------------- fixtures ----------------
# An open board with no rout line: your ships in a column at q 8, theirs at q 16.
func fresh(adm: String, fleet: Array, enemies: Array, picks := [], cap = null, more := {}) -> void:
	var fac: String = R.ADMIRALS[adm]["fac"]
	api.new_battle_scenario({"seed": 7, "admiral": adm, "fac_player": fac, "fleet": fleet, "fac": "hullbreakers" if fac == "meridian" else "meridian",
		"enemies": enemies, "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
		"lineage": {"id": adm, "picks": picks, "capstone": cap, "mastery": 0}}.merged(more, true))
	B = R.B; B["terrain"] = {}; B["cp0"] = null; R._tc = {}
	P = B["units"].filter(func(u): return u["side"] == "player" and not R.jt(u.get("isSq")))
	E = B["units"].filter(func(u): return u["side"] == "enemy" and not R.jt(u.get("isSq")))
	for i in P.size(): put(P[i], 8, 4 + 3 * i, 0)
	for i in E.size(): put(E[i], 16, 4 + 3 * i, 3)
	R.events_on = true; R.events.clear()

func put(u, q: int, r: int, f := -1) -> void:
	u["q"] = q; u["r"] = r
	if f >= 0: u["facing"] = f

func dummy(t, hull := 99999) -> void:   # a target that only takes damage
	t.merge({"weapons": [], "hp": hull, "maxHp": hull, "shp": 0, "shMax": 0, "sh": [0, 0, 0, 0], "armor": 0, "sec": null, "hullRegen": 0, "ev": 0}, true)

func gun(kind: String, shots: int, damage := 100, reach := 20, arc := "T") -> Dictionary:   # never misses
	var w: Dictionary = R.mkWeapon(kind, arc, {})
	w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": shots, "acc": 999, "dmg": damage, "r": reach, "opt": reach}, true)
	return w

func order() -> bool: R.rng.rnd_seed(7); return R.useCommand("player")
func next_round() -> void:
	R.rng.rnd_seed(7); B["round"] += 1; R.roundStartBoth()
func shoot(u, i: int, t) -> void: R.rng.rnd_seed(7); R.fireWeapon(u, i, t)
func volley(u, t, w: Dictionary) -> Array:   # the damage of each shot that lands
	var from: int = B.get("combat_events", []).size()
	u["weapons"] = [w]; shoot(u, 0, t)
	return B.get("combat_events", []).slice(from).map(func(e): return e["damage_applied"])
func acted(key: String) -> int: return int(B["treeStats"].get(key, 0))
func each(a: Array, b: Array, low: float, high: float) -> bool:   # shot by shot, a is b times a factor in this band
	if a.is_empty() or a.size() != b.size(): return false
	for i in a.size():
		if a[i] < b[i] * low or a[i] > b[i] * high: return false
	return true

# ---------------- 1 Filed in Armor ----------------
func walled(picks: Array, damage: int, cap = null, tier := 0) -> Array:   # each shot at a ship behind the wall that has not fired
	fresh("maren", ["h_dominion", "h_picket"], ["c_hulk"], picks, cap); dummy(P[0]); put(P[0], 8, 8, 0); put(P[1], 3, 14, 0); put(E[0], 12, 8, 3)
	want(order(), "fixture: the Command was refused"); B["cmd"]["tier"] = tier
	return volley(E[0], P[0], gun("autocannon", 6, damage))

func c_filed() -> void:
	for damage in [100, 20]:   # 40% off becomes 55% off, so each shot does three quarters of what it did
		var plain := walled([], damage); var filed := walled(["A:2:1"], damage)
		want(each(filed, plain, 0.70, 0.80), "shots of %d: %s with the skill, %s without" % [damage, filed, plain])
		want(acted("maren:A:2:1") > 0, "shots of %d: the skill is not counted" % damage)
	var said: String = R.LINEAGE_TREES["maren"]["branches"]["A"]["tiers"][2][1]["d"]
	want(said.contains("%d%% less hull damage" % roundi(100.0 * float(R.TREE_FX["maren:A:2:1"]["n"]))), "the card says: " + said)

func c_filed_floor() -> void:   # The Standard Covers All and a full-power wall take the cut past its limit
	fresh("maren", ["h_dominion"], ["c_hulk"]); dummy(P[0]); put(P[0], 8, 8, 0); put(E[0], 12, 8, 3)
	var open := volley(E[0], P[0], gun("autocannon", 6)); var shut := walled(["A:2:1"], 100, 0, 2)
	want(open.size() == shut.size() and not shut.is_empty() and range(shut.size()).all(func(i): return shut[i] >= roundi(open[i] * 0.05) and shut[i] > 0),
		"shots of %s in the open do %s behind the wall" % [open, shut])

func c_filed_edges() -> void:
	var plain := walled([], 100); var before := walled(["A:2:1"], 100)
	fresh("maren", ["h_dominion", "h_picket"], ["c_hulk"], ["A:2:1"]); dummy(P[0]); put(P[0], 8, 8, 0); put(P[1], 3, 14, 0); dummy(E[0]); put(E[0], 12, 8, 3)
	order(); volley(P[0], E[0], gun("autocannon", 1))
	want(volley(E[0], P[0], gun("autocannon", 6)) == plain and before != plain, "the cut outlives the ship's first shot")
	B["cmdE"] = {"id": "iron", "side": "enemy", "round": B["round"], "tier": 0}; E[0]["treeRoundFired"] = 0
	want(is_equal_approx(R.cmdTaken(E[0]), 1.0 - R.cmdPow("iron", 0)), "an enemy wall takes %.2f" % R.cmdTaken(E[0]))

# ---------------- 2 hold still, fire, slip ----------------
# A prism fires, then flies as far as the rules let it. Gives [movement left for the slip, hexes flown, its evasion against a shot].
func slip(relic := false, doctrine := false, guns := [["battery", "T"]], adm := "aelith", picks := [], moved := 0) -> Array:
	fresh(adm, ["i_song"], ["h_dominion"], picks, null, {"relics": ["gunnery"] if relic else []})
	var u = P[0]; dummy(E[0]); put(u, 6, 10, 0); put(E[0], 12, 10, 3)
	if adm == "thorne": want(order(), "fixture: the Command was refused")
	if doctrine: u["fx"]["stillPct"] = 0.25
	u["hexMoved"] = moved; u["weapons"] = guns.map(func(g): return gun(g[0], 1, 100, 20, g[1]))
	for i in guns.size(): shoot(u, i, E[0])
	var left := int(R.postFireMp(u)); var far = null
	for state in R.computeReach(u).states:
		if far == null or R.moveHexCount(state) > R.moveHexCount(far): far = state
	if far != null and R.moveHexCount(far) > 0: R.moveUnit(u, far)
	return [left, int(u["hexMoved"]) - moved, R.hitChance(E[0], gun("battery", 1, 100, 20), u)]

func c_still_doctrine() -> void:
	var got := slip(false, true); want(got[0] == 1 and got[1] == 1, "movement left and hexes flown: " + str(got))
	fresh("aelith", ["i_song"], ["h_dominion"]); var u = P[0]; dummy(E[0]); put(u, 6, 10, 0); put(E[0], 12, 10, 3)
	u["fx"]["stillPct"] = 0.25; var w := gun("battery", 1); w["acc"] = 60
	var before: int = R.dmgMult(u, w, E[0], false) * 100
	u["fx"]["stillPct"] = 0; want(before - int(R.dmgMult(u, w, E[0], false) * 100) >= 20, "fixture: the doctrine should raise damage")

func c_still_relic() -> void:
	var got := slip(true); want(got[0] == 1 and got[1] == 1, "movement left and hexes flown: " + str(got))
	var split := slip(true, false, [["battery", "T"]], "thorne", ["A:1:1"])
	want(split[0] == 1 and split[1] == 1 and acted("thorne:A:1:1") == 0, "with the light split three ways: %s, counted %d" % [split, acted("thorne:A:1:1")])

func c_still_second() -> void:   # Stationary Volley pays flank and battery guns only, so the prow gun leaves the full slip
	var one := slip(false, true, [["pulsar", "F"]]); var two := slip(false, true, [["pulsar", "F"], ["battery", "T"]])
	want(one[0] >= 2 and two[0] == 1 and two[1] == 1, "after the prow gun %s, after the battery too %s" % [one, two])

func one_step(u) -> void:
	for st in R.computeReach(u).states:
		if R.moveHexCount(st) == 1 and st.cost == 1:
			R.moveUnit(u, st); return
	want(false, "fixture: no one-point step available")

func c_second_scatter() -> void:
	for hull in ["i_wisp", "i_blade", "i_song"]:
		for bonus in ["doctrine", "relic", "plain"]:
			for spent in [0, 1]:
				for undo in [false, true]:
					scatter_case(hull, bonus, spent, undo)

func scatter_case(hull: String, bonus: String, spent: int, undo: bool) -> void:
	var tag := "%s %s, spent %d, undo %s: " % [hull, bonus, spent, undo]
	fresh("thorne", [hull], ["h_dominion"], [], null, {"relics": ["spare", "gunnery"] if bonus == "relic" else ["spare"], "undo": true})
	var u = P[0]; dummy(E[0])
	want(order(), tag + "first Command refused"); next_round()
	if bonus == "doctrine": u["fx"]["stillPct"] = 0.5
	u["weapons"] = [gun("battery", 1)]
	if undo:
		B["activeUnit"] = u; one_step(u)
		want(R.undoMove(u) and u["hexMoved"] == 0, tag + "the pre-fire move did not come back")
	var half := floori(float(u["mp"]) * 0.5)
	shoot(u, 0, E[0])
	want(R.jt(u.get("postFire")) and R.postFireMp(u) == (half if bonus == "plain" else 1), tag + "wrong initial slip")
	if spent: one_step(u)
	want(not R.canUndo(u), tag + "firing must still lock undo")
	want(order() and R.jt(B.get("spareUsed")), tag + "second Command refused")
	var due := (half + 2 if bonus == "plain" else 1) - spent
	var far := 0
	for st in R.computeReach(u).states: far = maxi(far, R.moveHexCount(st))
	want(R.postFireMp(u) == due and u["postMp"] == due and far == due, tag + "expected %d, got %s MP and %d hexes" % [due, u["postMp"], far])
	if bonus != "plain":
		want(R._undoPick(u).get("stillMp") == due, tag + "undo snapshot lost the remaining slip")
		next_round()
		want(R._undoPick(u).get("stillMp") == null and R.postFireMp(u) == u["mp"], tag + "the limit carried into a new round")

func c_still_grants() -> void:
	fresh("thorne", ["i_song"], ["h_dominion"], [], 0)
	var u = P[0]; dummy(E[0]); u["fx"]["stillPct"] = 0.5
	u["weapons"] = [gun("battery", 1), gun("battery", 1)]
	want(R.treeExtraShot(u, 0, E[0], {}) and not R.jt(u.get("postFire")) and u.get("stillMp") == null, "a free shot left a limit behind")
	shoot(u, 0, E[0]); u["pivotUsed"] = true
	want(R.canRotate(u), "fixture: cannot turn after the shot")
	R.rotateUnit(u, 1)
	want(R.postFireMp(u) == 0, "fixture: the turn should cost the slip")
	shoot(u, 1, E[0])
	volley(E[0], u, gun("autocannon", 1, 1))
	want(acted("thorne:cap:0") == 1 and R.postFireMp(u) == 0 and u["postMp"] == 0, "Fleet Elsewhere returned %s MP" % u["postMp"])

func c_slip_plain() -> void:
	fresh("aelith", ["i_song"], ["h_dominion"]); var half := int(floor(float(P[0]["mp"]) * 0.5))
	var plain := slip(); want(half >= 2 and plain[0] == half and plain[1] == half, "half of its movement is %d, slip %s" % [half, plain])
	var split := slip(false, false, [["battery", "T"]], "thorne", ["A:1:1"])
	want(split[0] > half and acted("thorne:A:1:1") > 0, "with the light split three ways: " + str(split))
	for relic in [false, true]:   # it moved first, so neither bonus is paid
		var late := slip(relic, not relic, [["battery", "T"]], "aelith", [], 2)
		want(late[0] == half, "after a move of 2 hexes: " + str(late))
	fresh("vex", ["penitent"], ["h_dominion"]); dummy(E[0]); put(P[0], 6, 10, 0); put(E[0], 12, 10, 3); volley(P[0], E[0], gun("battery", 1))
	want(int(P[0]["postMp"]) == 0, "a Crusade cruiser may move after firing: %s" % P[0]["postMp"])

# ---------------- 3 the boss volley ----------------
# The Meridian boss gives the same Command as Saro and Vex. Its warning, the order and the shots run through the real calls.
func boss_volley(own: String, picks: Array) -> Array:
	fresh(own, ["i_song" if own == "vaelen" else "penitent"], ["h_dominion"], picks, null, {"fac": "meridian"})
	E[0]["t"] = E[0]["t"].duplicate(true); E[0]["t"]["boss"] = true; dummy(P[0]); dummy(E[0])
	put(P[0], 5, 8, 0); put(E[0], 17, 8, 3); E[0]["weapons"] = [gun("autocannon", 6)]
	B["round"] = 3; R.bossCmdTick(); next_round()
	var from: int = B.get("combat_events", []).size(); R.rng.rnd_seed(7); R.bossCmdFire()
	want(R.cmdActive("enemy", "barrage") and not R.cmdActive("player", "barrage"), "fixture: the boss Command should be running alone")
	return B.get("combat_events", []).slice(from).map(func(e): return e["damage_applied"])

func boss_case(own: String, slot: String) -> void:
	var plain := boss_volley(own, []); var with := boss_volley(own, [slot])
	want(plain.size() >= 4 and with == plain, "the boss does %s, and %s when %s has the skill" % [plain, with, own])
	want(acted("%s:%s" % [own, slot]) == 0, "your skill is counted for the boss")

func c_boss_focus() -> void: boss_case("vaelen", "A:0:0")
func c_boss_aim() -> void: boss_case("vex", "A:1:1")

func c_own_volley() -> void:
	for f in [["vaelen", "i_song", "A:0:0"], ["vex", "penitent", "A:1:1"]]:
		var out := []
		for picks in [[], [f[2]]]:
			fresh(f[0], [f[1]], ["h_dominion"], picks); dummy(E[0]); put(P[0], 5, 8, 0); put(E[0], 17, 8, 3); P[0]["weapons"] = [gun("autocannon", 6)]
			var from: int = B.get("combat_events", []).size(); order()
			out.append(B.get("combat_events", []).slice(from).map(func(e): return e["damage_applied"]))
		want(each(out[1], out[0], 1.08, 1.25), "%s: %s with the skill, %s without" % [f[0], out[1], out[0]])

# ---------------- 4 and 5 hulls ----------------
func toughness(id: String, rounds := 5) -> float:   # hull damage to sink it bow on over five rounds, for each command point
	var h: Dictionary = R.HULLS[id]
	var shield: float = 2.0 * float(R.z0(h.get("sh"))) + (rounds - 1) * float(R.z0(h.get("rg")))
	return (shield + (float(h["hp"]) + (rounds - 1) * float(R.z0(h.get("regen")))) / (1.0 - float(h["ar"]))) / float(h["cp"])

func c_zenith() -> void:
	for id in ["d_harvester", "d_harvester_t"]:
		want(toughness(id) >= toughness("d_jackal") * 1.2, "%s: %.1f a point, the flare %.1f" % [id, toughness(id), toughness("d_jackal")])

func c_dominion() -> void:
	want(toughness("h_dominion") >= toughness("h_vanguard") * 1.15, "%.1f a point, the Vector cruiser %.1f" % [toughness("h_dominion"), toughness("h_vanguard")])
	var heavy: Dictionary = R.WPN["hturbo"]; var crusade: Dictionary = R.WPN["hbattery"]
	var ours: float = heavy["shots"] * heavy["dmg"]; var theirs: float = crusade["shots"] * crusade["dmg"]   # 12 a shot would move it out of its look and sound band (weapon_weight_check)
	want(ours >= 0.9 * theirs and heavy["r"] > crusade["r"], "its heavy battery fires %s a salvo out to %s, the Crusade's %s out to %s" % [ours, heavy["r"], theirs, crusade["r"]])
	want(R.HULLS["h_dominion"]["ab"] == "ionpulse" and not R.jt(R.HULLS["h_dominion"].get("hangar")), "the Dominion keeps its ion pulse and has no hangar")

# ---------------- 6 Hullbreakers ----------------
func ram(wear := 1.0) -> Dictionary:   # two hexes of open space, then the bow
	fresh("sable", ["c_reaver"], ["h_dominion"]); var u = P[0]; put(u, 8, 8, 0); put(E[0], 11, 8, 3); E[0]["weapons"] = []
	u["hp"] = u["maxHp"]; u["sec"]["prow"]["hp"] = R.JSM.jsround(u["sec"]["prow"]["max"] * wear)
	var guess: Dictionary = R.ramRunEstimate(u, R.ramInfo(u)); var hull := float(u["hp"])
	R.rng.rnd_seed(7); want(R.ramUnit(u), "fixture: the ram was refused")
	return {"ship": u, "recoil": float(guess["recoil"]), "paid": hull - float(u["hp"])}

func c_ram_prow() -> void:
	var got := ram(); var u: Dictionary = got.ship
	want(not R.jt(u["sec"]["prow"].get("broken")) and float(u["sec"]["prow"]["hp"]) >= 1.0, "the prow after the ram: " + str(u["sec"]["prow"]))
	next_round(); put(u, 6, 8, 0); put(E[0], 11, 8, 3); R._tc = {}
	want(u["weapons"].any(func(w): return w["k"] == "torp" and R.canFire(u, w, E[0])), "the rocket rack is out of action")

func c_ram_hull() -> void:
	for wear in [1.0, 0.1]:
		var got := ram(wear)
		want(got.recoil > 0 and is_equal_approx(got.paid, got.recoil), "prow at %d%%: recoil %s, hull paid %s" % [int(wear * 100), got.recoil, got.paid])
		if wear < 1.0: want(not R.jt(got.ship["sec"]["prow"].get("broken")), "a worn prow broke on its own ram")

func price(fac: String) -> float: return float(R.TB.SHOP_DISCOUNT[fac])
func c_prices() -> void:
	want(price("hullbreakers") <= 1.2 and price("glasswrights") <= 1.0, "Hullbreakers %.2f, Glasswrights %.2f" % [price("hullbreakers"), price("glasswrights")])

func c_cost_rule() -> void:
	var seen := 0
	for id in R.HULLS:
		var h: Dictionary = R.HULLS[id]
		if h.get("cost") == null or h.get("val") == null: continue
		seen += 1
		var due: float = R.JSM.jsround(float(h["val"]) * price(h["fac"]) / 5.0) * 5.0
		want(float(h["cost"]) == due, "%s costs %s, not %s" % [id, h["cost"], due])
		if h.get("base") != null: want(h["cost"] == R.HULLS[h["base"]]["cost"], "%s and its base hull differ in price" % id)
	want(seen >= 30, "fixture: %d hulls" % seen)

func c_variant_rows() -> void:
	for id in ["i_song_w", "i_carrier_a", "d_harvester_t", "c_reaver_t", "c_hulk_g", "c_marauder_g", "d_jackal_h"]:
		var row: Dictionary = R.TB.HULL_VARIANTS[id]; var h: Dictionary = R.HULLS[id]; var mod: Dictionary = row.get("mod", {})
		for k in mod: want(R.z0(h.get(k)) == R.z0(mod[k]), "%s %s: hull %s, row %s" % [id, k, h.get(k), mod[k]])
		for k in ["hp", "sh", "rg", "ar", "sp", "ev", "regen"]:
			if not mod.has(k): want(h.get(k) == R.HULLS[row["base"]].get(k), "%s %s: hull %s, base %s" % [id, k, h.get(k), R.HULLS[row["base"]].get(k)])
	var rig: Dictionary = R.TB.HULL_VARIANTS["i_carrier_a"]
	want(rig["d"].contains("(%d)" % int(rig["mod"]["sh"])), "Ringing aperture says: " + rig["d"])
	var guard: Dictionary = R.TB.HULL_VARIANTS["d_jackal_h"]
	want(guard["mod"]["hp"] == R.HULLS["d_jackal"]["hp"] - 15 and guard["mod"]["hp"] == 67 and guard["d"].contains("(67)"), "Archive guard frame: " + guard["d"])

# ---------------- any battle, any orders ----------------
const PILOTS := [["thorne", "A:1:1"], ["vaelen", "A:0:0"], ["vex", "A:1:1"], ["maren", "A:2:1"], ["sable", "A:0:0"]]
var dice := RandomNumberGenerator.new()
var seen := {}
func roll(a: Array): return a[dice.randi_range(0, a.size() - 1)]
func count(key: String) -> void: seen[key] = int(seen.get(key, 0)) + 1
func fleet_of(fac: String) -> Array:   # four random hulls from its yard that cover one hex
	var pool: Array = R.HULLS.keys().filter(func(id): return R.HULLS[id].get("fac") == fac and R.HULLS[id].get("cost") != null and not R.TWO_HEX_CLS.has(R.HULLS[id]["cls"]))
	return range(4).map(func(_i): return roll(pool))
func bare(ask: Callable) -> float:   # the same question in the same battle, with no admiral skill
	var tree = B["tree"]; B["tree"] = []
	var got := float(ask.call()); B["tree"] = tree
	return got

func c_random() -> void:
	seen = {}
	for s in range(1, 61):
		dice.seed = s
		var pilot: Array = PILOTS[s % PILOTS.size()]; var foe: String = roll(["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"])
		var relic := dice.randf() < 0.5; var doctrine := dice.randf() < 0.5
		fresh(pilot[0], fleet_of(R.ADMIRALS[pilot[0]]["fac"]), fleet_of(foe), [pilot[1]], null, {"fac": foe, "seed": s, "relics": ["gunnery"] if relic else []})
		if doctrine:
			for u in P + E: u["fx"]["stillPct"] = 0.25
		R.rng.rnd_seed(s)
		for n in 5:
			if dice.randf() < 0.6 and R.useCommand("player"): count("orders")
			var line := P + E
			for i in range(line.size() - 1, 0, -1):
				var j := dice.randi_range(0, i); var held = line[i]; line[i] = line[j]; line[j] = held
			for u in line: random_turn(u, relic, doctrine)
			if R.jt(B.get("over")): break
			B["round"] += 1; R.roundStartBoth()
		if not why.is_empty():
			want(false, "in battle %d, %s against %s" % [s, pilot[0], foe]); return
	for need in [["rams", 40], ["bonus shots", 80], ["plain shots", 80], ["slips after a bonus", 20], ["shots in their volley", 400], ["hits filed", 40], ["hits not filed", 400]]:
		want(int(seen.get(need[0], 0)) >= need[1], "fixture: only %d %s" % [int(seen.get(need[0], 0)), need[0]])

func random_turn(u, relic: bool, doctrine: bool) -> void:   # move, ram, fire every gun, slip: each only sometimes
	if dice.randf() < 0.6: random_move(u, 99)
	if dice.randf() < 0.5: random_ram(u)
	var paid := false
	for i in u["weapons"].size():
		check_skills()
		if R.jt(B.get("over")) or R.jt(u.get("dead")): return
		var w: Dictionary = u["weapons"][i]; var marks: Array = (E if u["side"] == "player" else P).filter(func(t): return R.canFire(u, w, t))
		if marks.is_empty(): continue
		# The rule in plain words: a bonus for holding still leaves 1 hex at most, else the first shot leaves half the movement, all of it under Thorne's skill.
		var still: bool = R.z0(u.get("hexMoved")) == 0
		var bonus: bool = still and ((relic and u["side"] == "player") or (doctrine and (w["arc"] in ["P", "S"] or w["k"] == "battery")))
		var left := float(u["postMp"]) if R.jt(u.get("postFire")) else float(u["mp"]) if u["side"] == "player" and acted_skill("splitThree") and R.cmdActive("player", "surge") else floorf(float(u["mp"]) * 0.5)
		if u["fac"] != "glasswrights": left = 0.0
		elif bonus: left = minf(left, 1.0)
		if not R.fireWeapon(u, i, roll(marks)) or R.jt(u.get("dead")): continue
		paid = paid or bonus
		want(is_equal_approx(float(u["postMp"]), left), "%s fires %s%s and keeps %s to slip, not %s" % [u["name"], w["k"], " with a hold-still bonus" if bonus else "", u["postMp"], left])
		if u["fac"] == "glasswrights": count("bonus shots" if bonus else "plain shots")
	if paid and u["fac"] == "glasswrights":
		var before := int(R.z0(u.get("hexMoved"))); random_move(u, 1)
		if int(R.z0(u.get("hexMoved"))) > before: count("slips after a bonus")

func acted_skill(key: String) -> bool: return B["tree"].any(func(k): return k.get("k") == key)

func random_move(u, most: int) -> void:   # to any place it can reach, more often toward an enemy
	if R.jt(B.get("over")) or R.jt(u.get("dead")): return
	var states: Array = R.computeReach(u).states.filter(func(st): return R.moveHexCount(st) > 0)
	if states.is_empty(): return
	for st in states: want(R.moveHexCount(st) <= most, "%s may still fly %d hexes" % [u["name"], R.moveHexCount(st)])
	var goal = roll(states); var foes: Array = (E if u["side"] == "player" else P).filter(func(t): return not R.jt(t.get("dead")))
	if dice.randf() < 0.7 and not foes.is_empty():
		var foe = roll(foes)
		for st in states:
			if R.hdist(st, foe) < R.hdist(goal, foe): goal = st
	R.moveUnit(u, goal)

func random_ram(u) -> void:   # turn the bow on a neighbour first, so rams are common
	if R.jt(B.get("over")) or R.jt(u.get("dead")): return
	for f in 6:
		u["facing"] = f
		if R.ramInfo(u) != null: break
	var prow = u["sec"].get("prow") if R.jt(u.get("sec")) else null
	if R.ramInfo(u) == null or not R.jt(prow) or R.jt(prow.get("broken")): return
	var before := float(prow["hp"])
	if R.ramUnit(u) and not R.jt(u.get("dead")):
		count("rams"); want(not R.jt(prow.get("broken")) and float(prow["hp"]) >= minf(1.0, before), "%s broke its own prow in a ram: %s, was %s" % [u["name"], prow, before])

func check_skills() -> void:   # asked, not played: your skills never help their volley, and Filed in Armor adds 15 points to the cut
	var us: Array = P.filter(func(t): return not R.jt(t.get("dead"))); var them: Array = E.filter(func(t): return not R.jt(t.get("dead")) and not t["weapons"].is_empty())
	if us.is_empty() or them.is_empty(): return
	var t = roll(us); var e = roll(them); var w: Dictionary = roll(e["weapons"]); var was = B.get("volleyMul"); B["volleyMul"] = {"side": "enemy", "m": 1.0}
	var hit := func(): return R.dmgMult(e, w, t, false)
	want(is_equal_approx(hit.call(), bare(hit)), "your skill moves %s's volley from %s to %s" % [e["name"], bare(hit), hit.call()]); B["volleyMul"] = was; count("shots in their volley")
	for u in [t, e]:
		var taken := func(): return R.cmdTaken(u)
		var filed: bool = acted_skill("filedArmor") and u["side"] == "player" and R.cmdActive("player", "iron") and not R.jt(u.get("treeRoundFired"))
		var due := maxf(0.05, bare(taken) - 0.15) if filed else bare(taken)
		want(is_equal_approx(taken.call(), due), "%s takes %s of a hit, not %s" % [u["name"], taken.call(), due]); count("hits filed" if filed else "hits not filed")
