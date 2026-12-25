# Issue 4572 (Wave B3): the rule fixes and the hull and price tuning that came with them.
#   godot --headless --path godot --script res://rules/test/wave_b3_balance_test.gd
# Every case fails on main e2328cc44c, except the "guard" cases, which hold the edge of a rule in place. The rule cases play the
# same battle from one seed with and without the skill, relic or doctrine, through the real shot, move, ram and Command calls.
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
	for id in ["i_song_w", "i_carrier_a", "d_harvester_t", "c_reaver_t", "c_hulk_g", "c_marauder_g"]:
		var row: Dictionary = R.TB.HULL_VARIANTS[id]; var h: Dictionary = R.HULLS[id]; var mod: Dictionary = row.get("mod", {})
		for k in mod: want(R.z0(h.get(k)) == R.z0(mod[k]), "%s %s: hull %s, row %s" % [id, k, h.get(k), mod[k]])
		for k in ["hp", "sh", "rg", "ar", "sp", "ev", "regen"]:
			if not mod.has(k): want(h.get(k) == R.HULLS[row["base"]].get(k), "%s %s: hull %s, base %s" % [id, k, h.get(k), R.HULLS[row["base"]].get(k)])
	var rig: Dictionary = R.TB.HULL_VARIANTS["i_carrier_a"]
	want(rig["d"].contains("(%d)" % int(rig["mod"]["sh"])), "Ringing aperture says: " + rig["d"])
