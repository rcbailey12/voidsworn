# Issues 4651 and 4673 (OPUS-DEEP-DIVE-14 A11, rows 01.3, 01.4 and 01.12): a critical fire names the ship that lit it, a repair shows
# the hull it really gave, and a move that lights Afterburn can be taken back. Row 01.6 (Chain Lightning) is in shield_pool_test.gd.
#   godot --headless --path godot --script res://rules/test/deep_dive_combat_test.gd
# The numbered cases fail on main 93b9ece1a5. The "guard" cases hold the edge of a rule in place. Every case goes through the real
# shot, ram, death, Command, move and undo calls.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
const JSM = preload("res://rules/jsm.gd")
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
		["01.3 a critical shot that starts a fire is named on every tick of that fire", c_fire_shot],
		["01.3 a wing's critical fire names the wing and its launch ship", c_fire_wing],
		["01.3 a ram that starts a fire is named on every tick of that fire", c_fire_ram],
		["01.3 a fresh critical fire replaces the name left by a fire that was put out, and an equal fire takes the newest name", c_fire_stale],
		["guard: a stronger fire keeps its own name, damage and turns", c_fire_stronger],
		["guard: a critical fire that kills gives no ship a kill, a killer's name or captain pay", c_fire_kill],
		["guard: a fleet loss names fire as the cause and keeps the source on the hit", c_fire_loss],
		["guard: Eclipse reassembly reverses a direct kill, preserves earlier kills after fire and clears the fleet loss", c_fire_reassembly],
		["property: 60 burns after a critical count the remaining hull once and give no ship a kill", c_fire_credit],
		["01.4 Feast shows the hull the carrier really gained, with its wing", c_feast],
		["01.4 their Restore shows the hull each ship really gained, and nothing on a whole ship", c_restore],
		["01.12 a last step that lights Afterburn can be undone, and every field is as it was", c_undo_afterburn],
		["01.12 with two moves, both come back in order, and the same move again gives the same battle", c_undo_two],
		["guard: Afterburn does not reopen undo for a move that drew dice, used a skill or changed another ship", c_undo_sealed],
		["01.12 Afterburn or evasion that changes after the move still blocks undo", c_undo_after],
		["property: 120 random runs of moves and turns come back step by step, and play the same again", c_undo_random],
		["property: 120 random repairs show exactly the hull each ship gained", c_repairs_random],
	]
	var ok := 0; var bad := 0
	for c in cases:
		why = ["the case did not finish"]
		c[1].call()
		why.pop_front()
		if why.is_empty(): ok += 1; print("ok    ", c[0])
		else: bad += 1; printerr("FAIL  ", c[0], ": ", "; ".join(why.slice(0, 6)))
	print("Issues 4651 and 4673 combat tests: ", ok, " ok, ", bad, " FAIL")
	quit(1 if bad > 0 else 0)

func want(ok: bool, msg: String) -> void:
	if not ok: why.append(msg)

# ---------------- fixtures ----------------
# An open board with no rout line: your ships in a column at q 8, theirs at q 16.
func fresh(fleet: Array, enemies: Array, more := {}) -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "sunward", "fleet": fleet, "fac": "hullbreakers", "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1}.merged(more, true))
	B = R.B; B["terrain"] = {}; B["cp0"] = null; R._tc = {}; R._runfx = null
	P = B["units"].filter(func(u): return u["side"] == "player" and not R.jt(u.get("isSq")))
	E = B["units"].filter(func(u): return u["side"] == "enemy" and not R.jt(u.get("isSq")))
	for i in P.size(): put(P[i], 8, 4 + 3 * i, 0)
	for i in E.size(): put(E[i], 16, 4 + 3 * i, 3)
	R.events_on = true; R.events.clear()

func put(u, q: int, r: int, f: int) -> void:
	u["q"] = q; u["r"] = r; u["facing"] = f

func tough(t, hull := 9999.0) -> void:   # a target with no shields, sections or guns, so every system hit is a fire
	t.merge({"weapons": [], "hp": hull, "maxHp": hull, "armor": 0, "sec": null, "hullRegen": 0, "regen": 0, "ev": 0, "shMax": 0, "shp": 0, "sh": [0, 0, 0, 0]}, true)

func gun(damage := 8) -> Dictionary:   # one shot that never misses
	var w: Dictionary = R.mkWeapon("autocannon", "T", {})
	w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": 1, "acc": 999, "dmg": damage, "r": 20, "opt": 20}, true)
	return w

func crit_shot(u, t) -> void:   # a real shot that is always critical and always hits a system
	u["fx"] = u["fx"].duplicate(); u["fx"]["critSys"] = 1; u["crit"] = 1000; u["weapons"] = [gun()]
	R.rng.rnd_seed(7); R.fireWeapon(u, 0, t)

func lit(t) -> Dictionary: return B.get("combat_status", {}).get(t["id"], {}).get("fire", {})
func texts(u) -> Array: return R.events.filter(func(e): return e["t"] == "float" and e["unit"] == u["id"]).map(func(e): return e["text"])
func heals(u, source: String) -> Array: return R.events.filter(func(e): return e["t"] == "heal" and e["unit"] == u["id"] and e["source"] == source).map(func(e): return float(e["amount"]))

func burn(side := "enemy") -> Dictionary:   # one turn start; the hit record its fire left
	var from: int = B.get("combat_events", []).size()
	R.startSideTurn(side); R.flush_deferred()
	if side == "player" and B != null and not R.jt(B.get("over")):
		R.treeRoundFx(); R.flush_deferred()
	var hits: Array = B.get("combat_events", []).slice(from)
	want(hits.size() == 1, "fixture: one fire tick should leave one record, not %d" % hits.size())
	return hits[0] if hits.size() == 1 else {}

func named(hit: Dictionary, ship, weapon: String, what: String) -> void:
	want(hit.get("attacker_ship_id") == ship["id"] and hit.get("attacker_name") == ship["name"] and hit.get("weapon_id") == weapon and hit.get("hazard_name") == "",
		"%s names '%s' with '%s', hazard '%s', not '%s' with '%s'" % [what, hit.get("attacker_name"), hit.get("weapon_id"), hit.get("hazard_name"), ship["name"], weapon])
	want(float(hit.get("hull_credited", -1.0)) == 0.0, "%s pays the captain %s" % [what, hit.get("hull_credited")])

# ---------------- 01.3 critical fire ----------------
func c_fire_shot() -> void:
	fresh(["warden"], ["c_reaver"]); tough(E[0]); crit_shot(P[0], E[0])
	want(E[0]["st"]["fire"] == 2, "fixture: the critical started no fire")
	var dealt = P[0]["dealt"]
	for n in 2: named(burn(), P[0], "autocannon", "tick %d" % (n + 1))
	want(P[0]["dealt"] == dealt, "the fire added %s to the ship's damage" % (P[0]["dealt"] - dealt))
	want(E[0]["st"]["fire"] == 0 and lit(E[0]).is_empty(), "the name stays after the fire is out: %s" % lit(E[0]))

func c_fire_wing() -> void:
	fresh(["reliquary"], ["c_reaver"]); tough(E[0])
	var wing = R.makeWing(P[0], {"q": 14, "r": 4}, "fighter"); wing["weapons"] = [gun()]; wing["crit"] = 1000
	P[0]["fx"] = P[0]["fx"].duplicate(); P[0]["fx"]["critSys"] = 1
	R.rng.rnd_seed(7); R.fireWeapon(wing, 0, E[0])
	want(E[0]["st"]["fire"] == 2, "fixture: the critical started no fire")
	var hit := burn(); named(hit, P[0], "autocannon", "the tick")
	want(hit.get("source_unit_id") == wing["id"], "the tick's own source is '%s', not the wing" % hit.get("source_unit_id"))

func c_fire_ram() -> void:
	for s in range(1, 60):
		fresh(["warden"], ["c_reaver"]); tough(E[0]); put(P[0], 8, 8, 0); put(E[0], 11, 8, 3)
		P[0]["mp"] = 6; P[0]["sec"] = null; P[0]["weapons"] = []
		R.rng.rnd_seed(s)
		want(R.ramUnit(P[0]), "fixture: no ram")
		if E[0]["st"]["fire"] == 0: continue
		for n in 2: named(burn(), P[0], "ram", "ram tick %d" % (n + 1))
		return
	want(false, "fixture: no ram started a fire")

func c_fire_stale() -> void:
	for row in [[0, 0], [0, 10], [3, 0], [3, 6]]:   # extinguished, then burning at the implicit or explicit six damage
		fresh(["warden", "penitent"], ["c_reaver"]); tough(E[0]); old_fire(row[1], row[0])
		crit_shot(P[0], E[0]); named(burn(), P[0], "autocannon", "after %d old turns, the tick" % row[0])

func old_fire(damage: int, turns: int) -> void:   # your second ship lit it
	E[0]["st"]["fire"] = turns; E[0]["st"]["fireDmg"] = damage
	R._combat_status(E[0], "fire", R._combat_source(P[1], {"id": "old", "n": "Old fire"}))

func c_fire_stronger() -> void:
	for row in [[10, 3], [7, 1]]:
		fresh(["warden", "penitent"], ["c_reaver"]); tough(E[0]); old_fire(row[0], row[1]); crit_shot(P[0], E[0])
		want(E[0]["st"]["fireDmg"] == row[0] and E[0]["st"]["fire"] == maxi(2, row[1]), "a %d damage fire became %s for %s turns" % [row[0], E[0]["st"]["fireDmg"], E[0]["st"]["fire"]])
		var hit := burn(); named(hit, P[1], "old", "a %d damage fire" % row[0])
		want(hit.get("hull_applied") == float(row[0]), "a %d damage fire burned %s" % [row[0], hit.get("hull_applied")])

func c_fire_kill() -> void:
	fresh(["warden"], ["c_reaver", "c_reaver"]); tough(E[0]); crit_shot(P[0], E[0])
	E[0]["hp"] = 3.0; var dealt = P[0]["dealt"]; R.events.clear()
	var before: float = B["ship_rollups"][P[0]["id"]]["damage_dealt"]
	var hit := burn()
	want(R.jt(E[0].get("dead")), "fixture: the fire should kill")
	want(P[0]["kills"] == 0 and not E[0].has("killedBy") and P[0]["dealt"] == dealt, "the ship took %s kills, killer '%s'" % [P[0]["kills"], E[0].get("killedBy")])
	want(float(hit.get("hull_credited", -1.0)) == 0.0, "the captain is paid %s" % hit.get("hull_credited"))
	want(hit.get("is_killing_blow") and hit.get("attacker_ship_id") == P[0]["id"] and hit.get("weapon_id") == "autocannon", "fatal fire lost its source")
	var row: Dictionary = api.combat_report()["ship_rollups"][P[0]["id"]]
	want(row["damage_dealt"] == before + 3 and row["kills"] == 0 and row["captain_xp"] == 0, "fire rollup: %s" % row)
	var deaths: Array = R.events.filter(func(e): return e["t"] == "death")
	want(deaths.size() == 1 and deaths[0]["by"] == null and deaths[0]["weapon"] == "", "the death event names a killer: %s" % [deaths])

func c_fire_loss() -> void:
	fresh(["warden", "penitent"], ["c_reaver"]); tough(P[0], 3.0)
	R.RUN["timeline"] = []
	P[0]["st"]["fire"] = 1
	R._combat_status(P[0], "fire", R._combat_source(E[0], gun()))
	var hit := burn("player")
	var report: Dictionary = api.combat_report()
	want(report["ship_rollups"][E[0]["id"]]["kills"] == 0, "a named fire gave the enemy a kill")
	want(report["lost_ship_records"].size() == 1 and R.RUN["timeline"] == report["lost_ship_records"], "missing or inconsistent loss record")
	if report["lost_ship_records"].is_empty(): return
	var loss: Dictionary = report["lost_ship_records"][0]
	want(loss["hazard_name"] == "Fire" and loss["killer_ship_id"] == "" and loss["killer_ship_name"] == "" and loss["killer_ship_class"] == "", "the loss names a ship as killer")
	want(loss["fatal_event"] == hit and hit.get("attacker_ship_id") == E[0]["id"] and loss["final_damage"] == 3, "the loss lost its hit or damage")

func c_fire_reassembly() -> void:
	for side in ["enemy", "player"]:
		for direct in [false, true]:
			# Leave another ship standing. The player's flagship cannot reassemble.
			if side == "enemy": fresh(["warden"], ["d_harvester", "d_harvester"], {"fac": "eclipse"})
			else: fresh(["d_jackal", "d_harvester"], ["c_reaver"], {"fac_player": "eclipse"})
			var u = P[0] if side == "enemy" else E[0]
			var t = E[0] if side == "enemy" else P[1]
			var at := "%s %s: " % [side, "direct" if direct else "fire"]
			tough(t); B["legion"][side] = {"max": 1, "used": 0}; R.RUN["timeline"] = []
			# This earlier kill must survive even when the fatal fire names its source.
			u["kills"] = 1; R.CombatRecords.ship_rollup(B, u["id"])["kills"] = 1
			if direct:
				t["hp"] = 1.0; u["weapons"] = [gun()]; R.rng.rnd_seed(7)
				want(R.fireWeapon(u, 0, t), at + "fixture could not fire")
			else:
				crit_shot(u, t); t["hp"] = 3.0
				var hit := burn(side)
				want(hit.get("hazard_name") == "Fire" and hit.get("attacker_ship_id") == u["id"], at + "fatal fire lost its source")
			R.flush_deferred()
			var before: Dictionary = api.combat_report()
			var earned := 2 if direct else 1
			want(u["kills"] == earned and before["ship_rollups"][u["id"]]["kills"] == earned, at + "wrong kill credit before the rise")
			want(R.jt(t.get("dead")) and t.get("riseAt") != null, at + "no wreck due to rise")
			if t.get("riseAt") == null: continue
			var fatal: Dictionary = B["combat_events"].back()
			want(fatal["target_ship_id"] == t["id"] and fatal["is_killing_blow"], at + "missing killing blow")
			if side == "player":
				var losses: Array = before["lost_ship_records"]
				want(losses.size() == 1 and losses[0]["battle_unit_id"] == t["id"] and losses == R.RUN["timeline"], at + "missing fleet loss")
			B["round"] = int(t["riseAt"]); R.legionTurn(side)
			var after: Dictionary = api.combat_report()
			var kills = after["ship_rollups"][u["id"]]["kills"]
			want(not R.jt(t.get("dead")) and not after["ship_rollups"][t["id"]]["lost"], at + "wreck did not rise")
			want(u["kills"] == 1 and kills == 1, at + "kills after rise on ship %s, in report %s" % [u["kills"], kills])
			want(not t.has("killedBy") and not t.has("killCause"), at + "risen ship still names a killer")
			want(not after["combat_events"].any(func(e): return e["target_ship_id"] == t["id"] and e["is_killing_blow"]), at + "killing blow on a living ship")
			want(after["lost_ship_records"].is_empty() and R.RUN["timeline"].is_empty(), at + "fleet loss survived reassembly")

func c_fire_credit() -> void:
	for turns in 5:
		for damage in [0, 6, 7, 10]:
			for hull in [1, 3, 6]:
				fresh(["warden", "penitent"], ["c_reaver", "c_reaver"]); tough(E[0])
				old_fire(damage, turns); crit_shot(P[0], E[0])
				var source = P[1] if turns > 0 and damage > 6 else P[0]
				var before: Dictionary = api.combat_report()["ship_rollups"]
				E[0]["hp"] = float(hull)
				var hit := burn()
				var after: Dictionary = api.combat_report()["ship_rollups"]
				var at := "%d turns at %d damage, %d hull" % [turns, damage, hull]
				want(hit.get("is_killing_blow") and hit.get("attacker_ship_id") == source["id"] and hit.get("hull_credited") == 0, at + ": wrong fatal hit")
				for ship in P:
					var id = ship["id"]
					var gain = after[id]["damage_dealt"] - before[id]["damage_dealt"]
					want(gain == (hull if id == source["id"] else 0), at + ": wrong damage for " + id)
					want(ship["kills"] == 0 and after[id]["kills"] == 0, at + ": kill credited to " + id)

# ---------------- 01.4 repairs show what they gave ----------------
func c_feast() -> void:
	for row in [[50.0, 10.0], [97.0, 3.0], [100.0, 0.0]]:   # hull before, hull gained
		fresh(["reliquary"], ["c_reaver", "c_reaver"])
		var ship = P[0]; ship["fx"] = ship["fx"].duplicate(); ship["fx"]["feast"] = 0.1; ship["maxHp"] = 100.0; ship["hp"] = row[0]; ship["spare"] = 0
		var wing = R.makeWing(ship, {"q": 14, "r": 4}, "fighter"); R.events.clear()
		R.killUnit(E[0], wing); R.flush_deferred()
		var shown := texts(ship).filter(func(t): return t.contains(" wing"))
		want(ship["hp"] == row[0] + row[1] and ship["spare"] == 1, "fixture: %s hull and %s spare" % [ship["hp"], ship["spare"]])
		want(shown.size() == 1 and shown[0].ends_with("+%d hull, +1 wing" % row[1]), "from %d hull it gained %d and shows %s" % [row[0], row[1], shown])
		want(heals(ship, "feast") == ([row[1]] if row[1] > 0 else []), "the repair event says %s" % [heals(ship, "feast")])

func c_restore() -> void:
	fresh(["warden"], ["c_reaver", "c_reaver", "c_reaver"])
	var command: Dictionary = R.BOSS_CMD.values().filter(func(c): return c["id"] == "restore")[0]
	for i in 3: E[i].merge({"maxHp": 1000.0, "hp": [500.0, 997.0, 1000.0][i], "sec": null}, true)
	R.events.clear(); R.runCommand("enemy", command, 1)
	for i in 3:
		var gained: float = float(E[i]["hp"]) - [500.0, 997.0, 1000.0][i]
		var shown := texts(E[i]).filter(func(t): return t.ends_with(" hull"))
		want(shown == (["+%d hull" % gained] if gained > 0 else []), "a ship that gained %d shows %s" % [gained, shown])
		want(heals(E[i], "restore") == ([gained] if gained > 0 else []), "the repair event says %s" % [heals(E[i], "restore")])
	want(E[0]["hp"] > 503.0 and E[1]["hp"] == 1000.0, "fixture: hulls %s and %s" % [E[0]["hp"], E[1]["hp"]])

# ---------------- 01.12 undo after Afterburn ----------------
func afterburn(more := {}) -> void:
	fresh(["warden", "penitent"], ["c_reaver"], {"relics": ["afterburn"], "undo": true}.merged(more, true))
	put(P[0], 4, 9, 0); B["activeUnit"] = P[0]

# Every key and value of the battle, the dice and the id counter. Unlike the parity print it also shows a key that holds nothing.
func whole() -> String:
	var ships: Array = B["units"].map(func(u): return u.keys().filter(func(k): return k not in ["t", "ship"]).map(func(k): return [k, typeof(u[k]) if k == "evBuff" else 0, JSM.canon({"v": u[k]}, "x")]))
	for s in ships: s.sort()
	return JSM.canon(B, "b", {"units": 1, "cfg": 1, "prog": 1}) + str(ships) + str(R.rng.rng_u32()) + str(R.UID)

func one_hex(u): return R.computeReach(u).states.filter(func(st): return R.moveHexCount(st) == 1 and st.t == 0)[0]
func last_step(u, opts = null) -> void:   # the move that spends the last of its movement
	var st = one_hex(u); u["mp"] = st.cost
	R.moveUnit(u, st, opts)
	want(R.jt(u.get("afterburnOn")) and u["mp"] == 0, "fixture: Afterburn did not light")

func c_undo_afterburn() -> void:
	for had in [null, 0, 15, 40.0]:   # evasion before the move: never set, none, some, close to the limit
		afterburn(); var u = P[0]
		if had == null: u.erase("evBuff")
		else: u["evBuff"] = had
		u["mp"] = one_hex(u).cost
		var before := whole(); last_step(u)
		want(u["evBuff"] == minf(45.0, float(R.z0(had)) + 10.0), "fixture: evasion %s became %s" % [had, u["evBuff"]])
		want(R.canUndo(u) and R.undoDepth(u) == 1, "evasion %s: the move cannot be undone" % had)
		want(R.undoMove(u), "evasion %s: undo refused" % had)
		want(not u.has("afterburnOn") and u.has("evBuff") == (had != null), "evasion %s: undo left afterburnOn %s and evBuff %s" % [had, u.get("afterburnOn"), u.get("evBuff")])
		want(B["activeUnit"] == null, "evasion %s: the ship should be free again" % had); B["activeUnit"] = u
		want(whole() == before, "evasion %s: the battle is not as it was" % had)
	formation([]); want(P[0]["evBuff"] == 10 and R.canUndo(P[0]), "beside two ships, without the formation skill, the move cannot be undone")

func c_undo_two() -> void:
	afterburn(); var u = P[0]; u["mp"] = 2 * one_hex(u).cost
	var stops := [whole()]; R.moveUnit(u, one_hex(u))
	want(not u.has("afterburnOn") and R.undoDepth(u) == 1, "fixture: the first move should leave movement")
	var second = one_hex(u); stops.append(whole()); R.moveUnit(u, second); var after := whole()
	want(u.has("afterburnOn") and R.undoDepth(u) == 2, "after the last step %d moves are kept" % R.undoDepth(u))
	want(R.undoMove(u) and whole() == stops[1], "the last step did not come back")
	R.moveUnit(u, second); want(whole() == after and R.undoDepth(u) == 2, "the same step again gives another battle")
	want(R.undoMove(u) and whole() == stops[1] and R.undoMove(u), "the two moves did not come back in order")
	want(B["activeUnit"] == null, "the ship should be free again"); B["activeUnit"] = u
	want(whole() == stops[0] and not R.canUndo(u), "the first move did not come back, or a third undo is offered")

func formation(picks: Array) -> void:   # an Eclipse ship ends its last step beside two others
	afterburn({"admiral": "nekhet", "fac_player": "eclipse", "fac": "meridian", "fleet": ["d_jackal", "d_jackal", "d_jackal"], "enemies": ["h_picket"],
		"lineage": {"id": "nekhet", "picks": picks, "capstone": null, "mastery": 0}})
	var st = one_hex(P[0]); var end: Dictionary = st.path[-1]
	put(P[1], end.q + 1, end.r, 0); put(P[2], end.q + 1, end.r - 1, 0)
	for i in [1, 2]: want(R.hdist(P[i], end) == 1, "fixture: a wingmate is %s hexes away" % R.hdist(P[i], end))
	P[0]["mp"] = st.cost; R.moveUnit(P[0], st)

func refused(what: String) -> void:   # sealed at the move itself, not only turned down when asked
	want(R.jt(P[0].get("afterburnOn")) and R.UNDO.spent and R.UNDO.stack.is_empty(), what + " did not close undo")
	want(not R.canUndo(P[0]) and not R.undoMove(P[0]), what + " came back")
func c_undo_sealed() -> void:
	afterburn(); last_step(P[0], {"onLate": func(): R.rnd()}); refused("a move that drew dice")
	afterburn(); last_step(P[0], {"onLate": func(): P[1]["evBuff"] = 10}); refused("a move that changed another ship's evasion")
	afterburn(); last_step(P[0], {"onLate": func(): P[0]["hp"] -= 1}); refused("a move that cost hull")
	# The Eclipse formation skill also gives evasion on a move. It counts as used, so that move stays made.
	formation(["B:0:0"]); want(P[0]["evBuff"] == 20, "fixture: both should give evasion, not %s" % P[0]["evBuff"]); refused("a move that used a skill")

func c_undo_after() -> void:
	for change in ["evBuff", "afterburnOn"]:
		afterburn(); var u = P[0]; last_step(u)
		want(R.canUndo(u), "fixture: the move should come back first")
		if change == "evBuff": u["evBuff"] += 5
		else: u.erase("afterburnOn")
		want(not R.canUndo(u) and not R.undoMove(u), "%s changed after the move, and it still came back" % change)

# ---------------- random proof for review tier 2 (RULEBOOK 2.10): fixed seeds, fixed counts, and floors so a case cannot go quiet ----------------
var dice := RandomNumberGenerator.new()

# A ship with Afterburn takes random moves and turns until its movement is gone. Without anything else, every step comes back in order
# with every field as it was, and the same steps again end in the same battle. With one other change on the way, nothing comes back.
func c_undo_random() -> void:
	var lit := 0; var steps := 0; var sealed := 0
	for n in 120:
		dice.seed = 4651 + n; afterburn(); var u = P[0]
		put(u, dice.randi_range(4, 8), dice.randi_range(6, 10), dice.randi_range(0, 5))
		var had = [null, 0, 10, 20.0, 40, 45][dice.randi_range(0, 5)]
		if had == null: u.erase("evBuff")
		else: u["evBuff"] = had
		var breaks: String = ["", "", "", "dice", "hull", "evasion", "log"][dice.randi_range(0, 6)]
		var stops := [whole()]; var played := []
		while u["mp"] > 0 and played.size() < 8:
			var turns := [1, -1].filter(func(d): return R.canRotate(u) and R.turnRoom(u, d))
			var states: Array = R.computeReach(u).states.filter(func(st): return st.path.size() > 0)
			var step = turns[dice.randi_range(0, turns.size() - 1)] if not turns.is_empty() and (states.is_empty() or dice.randf() < 0.3) else (states[dice.randi_range(0, states.size() - 1)] if not states.is_empty() else null)
			if step == null: break
			play(u, step); played.append(step); stops.append(whole())
		if played.is_empty(): continue
		steps += played.size(); lit += int(R.jt(u.get("afterburnOn")))
		want(R.undoDepth(u) == played.size(), "run %d: %d of %d steps can come back" % [n, R.undoDepth(u), played.size()])
		if breaks != "":
			match breaks:
				"dice": R.rnd()
				"hull": u["hp"] -= 1
				"evasion": P[1]["evBuff"] = float(R.z0(P[1].get("evBuff"))) + 1.0
				"log": R.logm("something else happened")
			sealed += 1; want(not R.canUndo(u) and not R.undoMove(u), "run %d: a step came back after a change to the %s" % [n, breaks]); continue
		for i in range(played.size() - 1, -1, -1):
			want(R.undoMove(u), "run %d: step %d was refused" % [n, i])
			if i == 0: B["activeUnit"] = u   # the first step undone frees the ship
			want(whole() == stops[i], "run %d: step %d did not put everything back" % [n, i])
		for i in played.size():
			play(u, played[i]); want(whole() == stops[i + 1], "run %d: step %d played differently the second time" % [n, i])
	want(lit >= 40 and steps >= 200 and sealed >= 30, "fixture: only %d runs with Afterburn, %d steps and %d changes" % [lit, steps, sealed])

func play(u, step) -> void:
	if step is int: R.rotateUnit(u, step)
	else: R.moveUnit(u, step)

func c_repairs_random() -> void:
	var command: Dictionary = R.BOSS_CMD.values().filter(func(c): return c["id"] == "restore")[0]
	var capped := 0; var whole_ships := 0
	fresh(["reliquary"], ["c_reaver", "c_reaver", "c_reaver"])
	for n in 40:
		dice.seed = 4651 + n; var before := []
		for u in E:
			var most := float(dice.randi_range(20, 900)); var hull: float = most if dice.randf() < 0.2 else float(dice.randi_range(1, int(most)))
			u.merge({"maxHp": most, "hp": hull, "sec": null}, true); before.append(hull)
		R.events.clear(); R.runCommand("enemy", command, dice.randi_range(0, 2))
		for i in E.size():
			var gained: float = float(E[i]["hp"]) - before[i]
			var shown := texts(E[i]).filter(func(t): return t.ends_with(" hull"))
			capped += int(gained > 0 and E[i]["hp"] == E[i]["maxHp"]); whole_ships += int(gained == 0)
			want(shown == (["+%d hull" % gained] if gained > 0 else []) and heals(E[i], "restore") == ([gained] if gained > 0 else []), "round %d: a ship that gained %d shows %s" % [n, gained, shown])
	want(capped >= 15 and whole_ships >= 10, "fixture: only %d capped repairs and %d whole ships" % [capped, whole_ships])
