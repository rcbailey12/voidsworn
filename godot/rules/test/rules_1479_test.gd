# Issue 1479: Eclipse wrecks that can reassemble keep a battle alive.
#   godot --headless --path godot --script res://rules/test/rules_1479_test.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
var api
var R
var B: Dictionary
var P: Array
var E: Array

func fresh(fleet: Array, fac: String, enemies: Array, pfac: String = "sunward") -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": pfac, "fleet": fleet, "fac": fac, "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	B = R.B; B["terrain"] = {}; B["log"] = []
	R._tc = {}
	P = []; E = []
	for u in B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true; continue
		if u["side"] == "player": P.append(u)
		else: E.append(u)
	for i in range(P.size()): P[i]["q"] = 8; P[i]["r"] = 6 + 3 * i; P[i]["facing"] = 0
	for i in range(E.size()): E[i]["q"] = 16; E[i]["r"] = 6 + 3 * i; E[i]["facing"] = 3
	B["cp0"] = null   # no rout check: these cases are about who is left
	R.events_on = true; R.events.clear()

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	var cases := [
		["3: the last Eclipse ship of yours reassembling keeps the fight open, and it rises", c_rise_player],
		["3: the last enemy Eclipse ship reassembling is not a win yet", c_rise_enemy],
		["3: a wreck with no room to rise lets the fight end", c_rise_stuck],
		["3: a ship rising next round counts toward a breakthrough", c_rise_break],
		["3: a big wreck rising next round holds the enemy above the rout line", c_rise_rout],
		["3: a small wreck rising does not stop a fleet that has broken (guard)", c_rise_rout_small],
		["4552: an Eclipse ship that falls in its own winning ram comes back", c_rise_ram],
		["4552: an Eclipse ship that falls as its braced counter-fire wins comes back", c_rise_riposte],
		["4552: a dearer ship takes the rise a mote was waiting for, in whole turns too", c_rise_upgrade],
		["4552: a mote never takes a rise a dearer ship is waiting for (guard)", c_rise_no_downgrade],
	]
	var ok := 0; var bad := 0
	for c in cases:
		var r: Array = c[1].call()
		if r[0]: ok += 1; print("ok    ", c[0])
		else: bad += 1; printerr("FAIL  ", c[0], ": ", r[1])
	print("Issue 1479 rules tests (rules.gd): ", ok, " ok, ", bad, " FAIL")
	quit(1 if bad > 0 else 0)

func _legion(side: String) -> void:
	B["legion"][side]["max"] = 1; B["legion"][side]["used"] = 0
func c_rise_player() -> Array:
	fresh(["d_jackal"], "meridian", ["h_picket"], "eclipse"); var u = P[0]; u["pflag"] = false; _legion("player")
	u["hp"] = 0; R.killUnit(u, E[0])
	var open: bool = not R.jt(B.get("over")) and u.get("riseAt") != null
	B["round"] = int(u["riseAt"]); R.legionTurn("player")
	return [open and not R.jt(u.get("dead")) and not R.jt(B.get("over")), "open " + str(open) + ", over " + str(B.get("over")) + ", dead " + str(u.get("dead"))]
func c_rise_enemy() -> Array:
	fresh(["penitent"], "eclipse", ["d_jackal"]); var t = E[0]; _legion("enemy")
	t["hp"] = 0; R.killUnit(t, P[0])
	return [not R.jt(B.get("over")) and t.get("riseAt") != null, "over " + str(B.get("over")) + ", riseAt " + str(t.get("riseAt"))]
func c_rise_stuck() -> Array:
	fresh(["penitent"], "eclipse", ["d_jackal"]); var t = E[0]; _legion("enemy")
	t["hp"] = 0; R.killUnit(t, P[0])
	for h in R.boardHexes(): B["terrain"][R.hkey(h.q, h.r)] = "rock"   # nowhere to reassemble
	R._tc = {}
	B["round"] = int(t["riseAt"]); R.legionTurn("enemy")
	return [str(B.get("over")) == "win" and R.jt(t.get("dead")), "over " + str(B.get("over")) + ", dead " + str(t.get("dead"))]
func c_rise_break() -> Array:
	fresh(["d_jackal", "d_jackal"], "meridian", ["h_picket"], "eclipse"); var a = P[0]; var b = P[1]; b["pflag"] = false; _legion("player")
	B["obj"] = {"type": "break", "need": 2}
	a["exited"] = true; a["dead"] = true; a["fled"] = true
	b["hp"] = 0; R.killUnit(b, E[0])
	return [not R.jt(B.get("over")) and b.get("riseAt") != null, "over " + str(B.get("over")) + ", riseAt " + str(b.get("riseAt"))]
# Artoo on PR 1621: with the real starting strength and the rout rule on, a pending rise counts toward the rout line too
func _cp0() -> void:
	B["cp0"] = {"player": R.sideCP("player"), "enemy": R.sideCP("enemy")}
func c_rise_rout() -> Array:
	fresh(["penitent"], "eclipse", ["d_jackal"]); var t = E[0]; _legion("enemy"); _cp0()
	t["hp"] = 0; R.killUnit(t, P[0])
	return [not R.jt(B.get("over")) and t.get("riseAt") != null, "over " + str(B.get("over")) + ", cp0 " + str(B["cp0"])]
func c_rise_rout_small() -> Array:
	fresh(["penitent"], "eclipse", ["d_scythe", "d_jackal", "d_jackal"]); _legion("enemy"); _cp0()
	E[1]["reanimated"] = true; E[2]["reanimated"] = true   # these two stay down
	E[1]["hp"] = 0; R.killUnit(E[1], P[0]); E[2]["hp"] = 0; R.killUnit(E[2], P[0])
	var t = E[0]; t["hp"] = 0; R.killUnit(t, P[0])
	return [str(B.get("over")) == "win" and t.get("riseAt") != null, "over " + str(B.get("over")) + ", riseAt " + str(t.get("riseAt")) + ", cp0 " + str(B["cp0"])]
# Issue 4552: the winning blow and the ship it cost land together, so the win brings that ship back too
func _back(u) -> Array:
	return [str(B.get("over")) == "win" and not R.jt(u.get("dead")) and u["hp"] == R.JSM.jsround(u["maxHp"] * R.TB.LEGION_HP),
		"over " + str(B.get("over")) + ", dead " + str(u.get("dead")) + ", hull " + str(u["hp"]) + "/" + str(u["maxHp"])]
func _last_blow() -> Dictionary:   # your Eclipse ship and the last enemy face each other two hexes apart, both nearly gone
	fresh(["penitent", "d_jackal"], "meridian", ["h_picket"], "eclipse"); _legion("player")
	var u = P[1]; u["pflag"] = false
	for x in [u, E[0]]:
		x["hp"] = 1; x["shp"] = 0; R.syncShields(x)
	u["q"] = 12; u["r"] = 8; u["facing"] = 0; E[0]["q"] = 14; E[0]["r"] = 8; E[0]["facing"] = 3
	return u
func c_rise_ram() -> Array:
	var u := _last_blow(); u["mp"] = 5
	if not R.ramUnit(u): return [false, "no ram"]
	return _back(u)
func c_rise_riposte() -> Array:
	var u := _last_blow(); u["braced"] = true; u["fx"]["riposte"] = 50
	var w = R.mkWeapon("battery", "T", {}); w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": 6, "dmg": 100, "acc": 999}, true)
	E[0]["weapons"] = [w]
	if not R.fireWeapon(E[0], 0, u): return [false, "no volley"]
	return _back(u)
func c_rise_upgrade() -> Array:   # whole turns: the enemy mote falls in your round 2, the battleship in your round 3, before their turn starts
	fresh(["penitent"], "eclipse", ["d_scythe", "d_totality", "h_picket"]); _legion("enemy")
	var mote = E[0]; var big = E[1]
	B["round"] = 2; mote["hp"] = 0; R.killUnit(mote, P[0])
	B["round"] = 3; big["hp"] = 0; R.killUnit(big, P[0])
	var booked: bool = mote.get("riseAt") == null and big.get("riseAt") == 4 and B["legion"]["enemy"]["used"] == 1
	R.legionTurn("enemy"); var early: bool = not R.jt(big.get("dead")) or not R.jt(mote.get("dead"))
	B["round"] = 4; R.legionTurn("enemy")
	return [booked and not early and not R.jt(big.get("dead")) and R.jt(mote.get("dead")), "riseAt mote " + str(mote.get("riseAt")) + ", big " + str(big.get("riseAt")) + ", used " + str(B["legion"]["enemy"]["used"])]
func c_rise_no_downgrade() -> Array:
	fresh(["penitent", "d_harvester", "d_scythe"], "meridian", ["h_picket"], "eclipse"); _legion("player")
	for u in [P[1], P[2]]: u["pflag"] = false; u["hp"] = 0; R.killUnit(u, E[0])
	return [P[1].get("riseAt") != null and P[2].get("riseAt") == null and not R.legionCan(P[2]), "riseAt " + str(P[1].get("riseAt")) + "/" + str(P[2].get("riseAt"))]
