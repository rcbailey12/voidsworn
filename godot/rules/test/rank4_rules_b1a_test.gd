# Issue 4552 (Rank 4, Wave B1-A): battle-end races, boss and AI specials, and the Eclipse rise order.
#   godot --headless --path godot --script res://rules/test/rank4_rules_b1a_test.gd
# Each case names its audit row. "guard" cases already passed before the change and hold the edge of a rule in place.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
var api
var R
var B: Dictionary
var P: Array
var E: Array
var why := []

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	var cases := [
		["s2_05 H1: the last enemy and your last ship burn out at one round start: a win", c_tick_last_enemy],
		["s2_05 H1: a wreck with no room to rise does not lose to a boss that burns out in the same tick", c_tick_no_room],
		["s2_05 H1 guard: a dead fleet does not win because a burning escort takes them past the rout line", c_tick_rout],
		["s2_05 H1 guard: a dead fleet does not win because the Hunter leaves", c_tick_hunter],
		["s2_05 H2: no fire, acid or gravity after the objective is won", c_objective_ticks],
		["s2_05 H3: every Eclipse ship lost on the winning blow comes back", c_win_revives],
		["3A 4: a ram that takes the last ship of both sides is a win both ways", c_mutual_ram],
		["3A 4 guard: a ram that leaves an enemy still loses", c_ram_edges],
		["one blow: a dead fleet never wins because the enemies left are past the rout line", c_blow_rout],
		["one blow: the target of the battle dying with your last ship is a win both ways", c_blow_target],
		["one blow: the dearest ship lost on the winning blow comes back, not a cheaper wreck", c_blow_rise],
		["a new battle starts with no hold left over", c_hold_reset],
		["s2_04 H1: a burning boss gains nothing from Commands, feeding, bites or an ally", c_burning_repair],
		["s2_04 H1: a burning Glasswright boss does not refill its shields", c_burning_glass],
		["s2_04 H1: a burning boss alone does not announce a restore it cannot use", c_burning_command],
		["s2_04 H2: the patrol judges range from the hex the ship entered", c_patrol_range],
		["s2_04 H2: a ship the patrol kills stops there and spends no Drill Revision", c_patrol_kill],
		["s2_04 H2 guard: a ship that fires on the move is struck once, after its shot", c_patrol_late],
		["s2_04 M1: the spinal blast skips a ship the same blast already killed", c_nova_dead],
		["s2_04 M2: a reserve off the board gives and takes no cover, aura or feed", c_reserve],
		["s2_04 M3: a pinned ship stays on its hex whatever it uses", c_pin],
		["s2_04 M3: a pinned ship's own turn never moves it", c_pin_ai],
		["b5_t2_04 E5: the rises always go to the highest CP that fell this round, and a tie to the first", c_rise_order],
		["b5_t2_04 E5: a displaced wreck stays dark, a tie keeps the first, and a spent rise stays spent", c_rise_edges],
		["b5_t2_04 E5: with two rises the last of equal wrecks gives way, whatever the fleet order", c_rise_two],
	]
	var ok := 0; var bad := 0
	for c in cases:
		why = []
		c[1].call()
		if why.is_empty(): ok += 1; print("ok    ", c[0])
		else: bad += 1; printerr("FAIL  ", c[0], ": ", "; ".join(why))
	print("Issue 4552 rank 4 rules tests: ", ok, " ok, ", bad, " FAIL")
	quit(1 if bad > 0 else 0)

func want(ok: bool, msg: String) -> void:
	if not ok: why.append(msg)

# An empty board: your ships in a column at q 8, theirs in columns from q 16, no wings and no rout line.
func fresh(pfac: String, fleet: Array, fac: String, enemies: Array, more := {}) -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": pfac, "fleet": fleet, "fac": fac, "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1}.merged(more, true))
	B = R.B; B["terrain"] = {}; B["log"] = []; R._tc = {}
	B["cp0"] = null
	P = []; E = []
	for u in B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true; continue
		if u["side"] == "player": P.append(u)
		else: E.append(u)
	for i in P.size(): put(P[i], 8, 4 + 3 * i, 0)
	for i in E.size(): put(E[i], 16 + 3 * (i / 4), 4 + 3 * (i % 4), 3)
	for u in P + E: want(R.onBoard(u["q"], u["r"]), "fixture: %s starts off the board" % u["name"])
	R.events_on = true; R.events.clear()

func put(u, q: int, r: int, f := -1) -> void:
	u["q"] = q; u["r"] = r
	if f >= 0: u["facing"] = f

func bare(u, hp := 1) -> void:   # no shields and this much hull
	u["hp"] = hp; u["shp"] = 0
	if u.get("sh") != null:
		for i in u["sh"].size(): u["sh"][i] = 0

func gun(shots := 6, dmg := 100, acc := 999, reach := 20) -> Dictionary:
	var w = R.mkWeapon("battery", "T", {})
	w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": shots, "dmg": dmg, "acc": acc, "r": reach, "opt": reach}, true)
	return w

func burn(u) -> void:
	bare(u); u["hullRegen"] = 0; u["st"]["fire"] = 2; u["st"]["fireDmg"] = 9

func ended() -> String: return "%s/%s" % [str(B.get("over")), R.end_cause if R.jt(B.get("over")) else ""]
func dead(u) -> bool: return R.jt(u.get("dead"))
func legion(side: String, n := 1) -> void: B["legion"][side] = {"max": n, "used": 0}
func logged(text: String) -> bool: return B["log"].any(func(e): return text in str(e["m"]))

# ---------------- one round start is one blow ----------------
func c_tick_last_enemy() -> void:
	fresh("sunward", ["penitent"], "meridian", ["h_picket"])
	burn(P[0]); burn(E[0])
	api._next_round()
	want(dead(P[0]) and dead(E[0]) and ended() == "win/enemy_gone", "ended " + ended())

func c_tick_no_room() -> void:
	fresh("eclipse", ["d_jackal"], "meridian", ["h_boss"], {"kind": "boss"})
	var u = P[0]; u["pflag"] = false; legion("player")
	u["hp"] = 0; R.killUnit(u, E[0])
	want(u.get("riseAt") != null and not R.jt(B.get("over")), "fixture: the wreck should be due to rise")
	for h in R.boardHexes(): B["terrain"][R.hkey(h.q, h.r)] = "rock"
	R._tc = {}
	burn(E[0])
	api._next_round()
	want(dead(E[0]) and ended() == "win/boss", "ended " + ended())

func c_tick_rout() -> void:
	fresh("sunward", ["penitent"], "meridian", ["h_picket", "h_picket"])
	B["cp0"] = {"player": 3.0, "enemy": 4.0}   # two pickets hold the line, one does not
	burn(P[0]); burn(E[0])
	api._next_round()
	want(dead(P[0]) and ended() == "loss/fleet_lost", "ended " + ended())

func c_tick_hunter() -> void:
	fresh("sunward", ["penitent"], "hullbreakers", ["c_marauder"])
	var h = E[0]; h["hunterFlag"] = true; bare(h, 5); h["hullRegen"] = 0
	B["hunter"] = {"fac": "hullbreakers"}; B["hunterFlee"] = {"hull": 0.5}
	burn(P[0])
	api._next_round()
	want(dead(P[0]) and ended() == "loss/fleet_lost", "ended " + ended())

# ---------------- nothing happens after the win ----------------
func c_objective_ticks() -> void:
	for kind in ["fire", "acid", "gravity"]:
		fresh("sunward", ["penitent", "warden"], "meridian", ["h_picket", "h_picket"])
		B["obj"] = {"type": "hold", "hex": {"q": 8, "r": 4}, "score": 2, "escore": 0, "rounds": 6}
		var u = P[1]; bare(u, 3); u["hullRegen"] = 0
		if kind == "gravity": B["well"] = {"q": int(u["q"]), "r": int(u["r"]) + 1}
		else: u["st"][kind] = 2
		api._next_round()
		want(ended() == "win/relay_held", kind + ": ended " + ended())
		want(not dead(u) and u["hp"] == 3, "%s: hull 3 became %s after the win" % [kind, u["hp"]])

func c_win_revives() -> void:
	for blow in ["ram", "rammed", "counter-fire", "own blast", "same tick"]:
		fresh("eclipse", ["penitent", "d_jackal"], "meridian", ["h_picket"])
		legion("player")
		var u = P[1]; var t = E[0]; u["pflag"] = false; bare(u); bare(t)
		match blow:
			"ram": want(ram(u, t), blow + ": no ram")
			"rammed": want(ram(t, u), blow + ": no ram")
			"counter-fire":
				put(u, 12, 7); put(t, 14, 7, 3); u["braced"] = true; u["fx"]["riposte"] = 50
				t["weapons"] = [gun()]; R.fireWeapon(t, 0, u)
			"own blast":
				var n = P[0]; n["ab"] = "nova"; n["abCd"] = 0; put(n, 8, 7, 0); put(t, 13, 7); put(u, 14, 7)
				R.useAbility(n, {"hex": {"q": 13, "r": 7}})
			"same tick":
				burn(u); burn(t); burn(P[0])
				api._next_round()
		want(dead(t) and str(B.get("over")) == "win", "%s: ended %s" % [blow, ended()])
		want(not dead(u) and u["hp"] > 1, "%s: the Eclipse ship stayed dead" % blow)

# ---------------- rams ----------------
func ram(u, t) -> bool:   # line the bow up on the target two hexes away and ram, both at 1 hull
	put(t, 12, 7, 0); put(u, 14, 7, 3)
	u.merge({"mp": 5, "rammed": false, "braced": false, "postFire": false}, true)
	var info = R.ramInfo(u)
	return info != null and is_same(info.t, t) and R.ramUnit(u)

func c_mutual_ram() -> void:
	for ours in [true, false]:
		fresh("sunward", ["penitent"], "meridian", ["h_vanguard"])
		bare(P[0]); bare(E[0])
		want(ram(P[0], E[0]) if ours else ram(E[0], P[0]), "no ram")
		want(dead(P[0]) and dead(E[0]) and ended() == "win/enemy_gone", "%s ram: ended %s" % ["your" if ours else "their", ended()])

func c_ram_edges() -> void:
	for ours in [true, false]:
		fresh("sunward", ["penitent"], "meridian", ["h_vanguard", "h_picket"])
		bare(P[0]); bare(E[0])
		if ours: ram(P[0], E[0])
		else: ram(E[0], P[0])
		want(dead(P[0]) and dead(E[0]) and ended() == "loss/fleet_lost", "an enemy is left: ended " + ended())
	fresh("sunward", ["penitent"], "meridian", ["h_vanguard"])
	bare(P[0]); ram(E[0], P[0])
	want(not dead(E[0]) and ended() == "loss/fleet_lost", "the rammer lives: ended " + ended())

# ---------------- one blow, several deaths ----------------
# Both ships die in one blow: "ram" and "rammed" by who rammed, "counter-fire" by your braced ship's reply to the shot that kills it, "tick" by fire at one round start.
func blow(how: String, u, t) -> void:
	bare(u); bare(t)
	match how:
		"ram": want(ram(u, t), how + ": no ram")
		"rammed": want(ram(t, u), how + ": no ram")
		"counter-fire":
			put(u, 12, 7, 0); put(t, 14, 7, 3); u["braced"] = true; u["fx"]["riposte"] = 50
			t["weapons"] = [gun()]; R.fireWeapon(t, 0, u)
		"tick":
			burn(u); burn(t); api._next_round()
	want(dead(u) or u.get("risen") != null, how + ": fixture: your ship lived")
	want(dead(t), how + ": fixture: the enemy lived")
	want(held().is_empty(), how + ": still holding after the blow: " + str(held()))

func held() -> Array: return ["_end_hold", "_loss_waits"].filter(func(k): return R.get(k) == true)

func c_blow_rout() -> void:
	for how in ["ram", "rammed", "counter-fire", "tick"]:
		fresh("sunward", ["penitent"], "meridian", ["h_vanguard", "h_picket"])
		B["cp0"] = {"player": R.sideCP("player"), "enemy": R.sideCP("enemy")}
		var left := cp(E[1])
		want(left <= B["cp0"]["enemy"] * 0.35, "fixture: the picket alone should be past the rout line")
		blow(how, P[0], E[0])
		want(ended() == "loss/fleet_lost", "%s: ended %s" % [how, ended()])
	fresh("sunward", ["penitent", "warden"], "meridian", ["h_vanguard", "h_picket"])   # guard: with a ship left it is still a rout
	B["cp0"] = {"player": R.sideCP("player"), "enemy": R.sideCP("enemy")}
	blow("ram", P[0], E[0])
	want(ended() == "win/rout", "guard: a fleet with a ship left: ended " + ended())

func c_blow_target() -> void:
	for how in ["ram", "rammed", "counter-fire", "tick"]:
		for type in ["hunt", "flagship", "intercept"]:
			fresh("sunward", ["penitent"], "meridian", ["h_vanguard", "h_picket"])
			B["obj"] = {"type": type, "rounds": 6, "need": 1, "total": 1, "kill": 0, "esc": 0, "exitR": 5}
			E[0]["transport" if type == "intercept" else "flagship"] = true
			blow(how, P[0], E[0])
			want(ended() == ("win/convoy_broken" if type == "intercept" else "win/flagship"), "%s, %s: ended %s" % [type, how, ended()])

# The Mote falls first and holds the only rise. Then the Totality falls on the blow that wins.
func c_blow_rise() -> void:
	for how in ["ram", "rammed", "counter-fire", "own blast", "ram shock", "tick"]:
		var boss: bool = how == "ram shock"
		fresh("eclipse", ["penitent", "d_scythe", "d_totality"], "meridian", ["h_boss", "h_picket"] if boss else ["h_picket"], {"kind": "boss"} if boss else {})
		legion("player")
		var mote = P[1]; var big = P[2]; var t = E[0]
		for u in P: u["pflag"] = is_same(u, P[0])
		if how == "tick": burn(mote)   # it burns out first in the same tick: a rise from an earlier round is already spent
		else: mote["hp"] = 0; R.killUnit(mote, t)
		want(how == "tick" or mote.get("riseAt") != null and not R.jt(B.get("over")), how + ": fixture: the Mote should hold the rise")
		match how:
			"own blast":
				var n = P[0]; n["ab"] = "nova"; n["abCd"] = 0; put(n, 8, 7, 0); put(t, 12, 7); put(big, 14, 7)
				bare(t); bare(big); B["units"].erase(t); B["units"].push_front(t)   # the enemy is hit first
				R.useAbility(n, {"hex": {"q": 13, "r": 7}})
			"ram shock":   # the shock kills the boss beside the ship it rams, before the recoil kills the rammer
				bare(big); bare(t); bare(E[1], 2000); E[1]["maxHp"] = 2000.0; big["fx"]["ramSplash"] = 0.5
				put(t, 12, 8, 0)
				want(ram(big, E[1]), how + ": no ram")
			_: blow(how, big, t)
		want(dead(t) and str(B.get("over")) == "win", "%s: ended %s" % [how, ended()])
		want(not dead(big) and big["hp"] > 1 and dead(mote), "%s: Totality %s, Mote %s" % [how, "dead" if dead(big) else "back", "dead" if dead(mote) else "back"])
		want(held().is_empty(), how + ": still holding after the blow")
		want(B["legion"]["player"]["used"] == 1 and R.risers("player") == 0, how + ": one rise should be spent and none waiting")

func c_hold_reset() -> void:
	fresh("sunward", ["penitent"], "meridian", ["h_picket"])
	for k in ["_end_hold", "_loss_waits", "_loss_due"]: R.set(k, true)
	fresh("sunward", ["penitent"], "meridian", ["h_picket"])
	want(held().is_empty() and R.get("_loss_due") != true, "a hold survived into a new battle")
	E[0]["hp"] = 0; R.killUnit(E[0], P[0])
	want(ended() == "win/enemy_gone", "the new battle ended " + ended())

# ---------------- a burning boss ----------------
func boss_fight(fac: String, hulls: Array) -> void:
	fresh("sunward", ["penitent", "warden"], fac, hulls, {"kind": "boss"})
	E[0]["hp"] = 100.0; E[0]["burning"] = true; B["escortsFled"] = true

func c_burning_repair() -> void:
	boss_fight("chorus", ["b_boss", "b_razor"])
	var boss = E[0]; var kin = E[1]; kin["hp"] = 50.0
	for k in boss["sec"]: boss["sec"][k]["hp"] = 1.0
	var secs := str(boss["sec"])
	R.runCommand("enemy", R.BOSS_CMD["chorus"], 1)
	want(boss["hp"] == 100.0 and str(boss["sec"]) == secs and R.z0(boss.get("tempHp")) == 0, "the restore Command healed it to %s" % boss["hp"])
	want(kin["hp"] > 50.0, "guard: the restore Command must still heal its escort")
	boss["hp"] = 100.0; put(boss, 8, 7, 0); P[0]["hp"] = 0; R.killUnit(P[0], boss)
	want(boss["hp"] == 100.0, "feeding on a kill healed it to %s" % boss["hp"])
	boss["hp"] = 100.0; put(boss, 10, 7, 3); put(P[1], 8, 7); bare(P[1], 900); P[1]["maxHp"] = 900.0; P[1]["ev"] = 0
	boss["frenzy"] = true; boss["weapons"] = [gun(3, 20)]
	want(R.chorusBiteEst(boss, P[1], 100.0) == 0.0, "the forecast still counts a bite")
	R.fireWeapon(boss, 0, P[1])
	want(P[1]["hp"] < 900 and boss["hp"] == 100.0, "biting healed it to %s" % boss["hp"])
	boss_fight("eclipse", ["d_boss", "d_harvester"])
	var frame = E[1]; put(frame, 14, 4); frame["abCd"] = 0; E[0]["hp"] = 100.0
	want(not R.canAbility(frame) and not R.useAbility(frame) and E[0]["hp"] == 100.0, "the Spare frame link healed it to %s" % E[0]["hp"])
	E[0]["burning"] = false
	want(R.useAbility(frame) and E[0]["hp"] > 100.0, "guard: the link must still heal a boss that is not burning")

func c_burning_glass() -> void:
	for burning in [true, false]:
		boss_fight("glasswrights", ["i_boss"])
		var boss = E[0]; boss["burning"] = burning; boss["regen"] = 0
		boss["shp"] = 10.0; R.syncShields(boss); boss["shHit"] = [0, 0, 0, 0]
		R.startSideTurn("enemy")
		want(boss["shp"] == (10.0 if burning else boss["shMax"]), "burning %s: shields went from 10 to %s of %s" % [burning, boss["shp"], boss["shMax"]])

func c_burning_command() -> void:
	for burning in [true, false]:
		boss_fight("chorus", ["b_boss"])
		E[0]["burning"] = burning; B["round"] = 4
		R.bossCmdTick()
		want((B.get("cmdENext") == null) == burning, "burning %s: next Command %s" % [burning, B.get("cmdENext")])
	boss_fight("chorus", ["b_boss", "b_razor"]); E[1]["hp"] = 50.0; B["round"] = 4
	R.bossCmdTick()
	want(B.get("cmdENext") != null, "guard: it may still restore a ship beside it")

# ---------------- the patrol ----------------
func patrol(tpl: String, from: int, to: int, hp: float, late = null) -> Dictionary:   # late: what it does on the move
	fresh("sunward", ["reliquary", "penitent"], "meridian", [tpl, "h_picket"],
		{"admiral": "maren", "lineage": {"id": "maren", "picks": ["maren:B:0:1"], "capstone": null}})
	B["tree"].append({"k": "standingGroup", "key": "maren:B:0:1"})
	var cv = P[0]; var e = E[0]
	put(cv, 4, 7); cv["weapons"] = [gun(1, 1, 999, 6)]
	put(P[1], 4, 12); P[1]["hp"] = 20.0   # Drill Revision moves this one
	var sq = R.makeWing(cv, {"q": 5, "r": 7}, R.wingKind(cv)); sq["treePatrol"] = 1; sq["weapons"] = [gun(8, 60)]
	put(e, from, 7, 3 if to < from else 0); put(E[1], 16, 12)
	bare(e, int(hp)); e["maxHp"] = maxf(hp, e["maxHp"]); e["ev"] = 0; e["mp"] = 6; e["speed"] = 6; e["turnsLeft"] = 0
	var reach = R.computeReach(e)
	for st in reach.states:
		if st.q == to and st.r == 7:
			R.moveUnit(e, st, null if late == null else {"onLate": late.bind(e, sq)}); break
	want(e["q"] == to, "fixture: the ship never reached its hex")
	return {"e": e, "sq": sq}

func c_patrol_range() -> void:
	var into := patrol("h_picket", 13, 10, 5000.0)
	want(into.sq.get("treePatrolRound") == B["round"] and into.e["hp"] < 5000.0, "it did not strike a ship that came into range")
	want(R.jt(B.get("treeDrillUsed")), "guard: a ship that lives still answers with Drill Revision")
	var out := patrol("h_picket", 10, 13, 5000.0)
	want(out.sq.get("treePatrolRound") == null and out.e["hp"] == 5000.0, "it struck a ship that left its range")

func c_patrol_kill() -> void:
	var hit := patrol("h_vanguard", 10, 8, 1.0)
	want(dead(hit.e), "fixture: the patrol should kill it")
	want(not R.jt(B.get("treeDrillUsed")) and P[1]["q"] == 4 and P[1]["r"] == 12, "a dead ship spent Drill Revision")
	want(B["terrain"].get(R.hkey(8, 7)) == "hulk" and B["terrain"].get(R.hkey(10, 7)) == null, "its wreck is not where it stopped: " + str(B["terrain"]))

func c_patrol_late() -> void:
	var seen := []
	var hit := patrol("h_picket", 13, 10, 1.0, func(e, sq): seen.append([int(e["q"]), dead(e), sq.get("treePatrolRound")]))
	want(seen == [[10, false, null]], "its shot should come once, from the hex it entered and before the patrol: " + str(seen))
	want(dead(hit.e) and hit.sq.get("treePatrolRound") == B["round"], "the patrol should strike after the shot")
	want(B["log"].filter(func(x): return " fires " in str(x["m"])).size() == 1, "the patrol should strike once")

# ---------------- the spinal blast ----------------
func c_nova_dead() -> void:
	fresh("sunward", ["ascendant"], "meridian", ["h_picket", "h_picket", "h_picket"])
	var u = P[0]; put(u, 6, 7, 0); u["ab"] = "nova"; u["abCd"] = 0; u["fx"]["chainBoom"] = 40
	put(E[0], 12, 7); put(E[1], 13, 7); put(E[2], 20, 12)
	bare(E[0]); bare(E[1]); E[1]["name"] = "Second picket"
	R.useAbility(u, {"hex": {"q": 12, "r": 7}})
	want(dead(E[0]) and dead(E[1]), "fixture: the reactor blast should take the second picket")
	want(not logged("Spinal shell hits " + str(E[1]["name"])), "the shell hit a ship that was already destroyed")

# ---------------- reserves ----------------
# A reserve reads the same parked beside the ship as far away, and not as it would if it stood there on the board.
func c_reserve() -> void:
	var line := func(): fresh("sunward", ["penitent", "warden", "cathedral"], "meridian", ["h_vanguard", "h_picket"])
	var net := func():
		fresh("meridian", ["h_vanguard", "h_picket", "h_interdictor"], "sunward", ["penitent"])
		for u in P: u["anchor"] = false
	var tree := func(k: String, more := {}):
		B["tree"] = [{"k": k, "key": "vex:B:0:0"}.merged(more)]
		if B.get("tr") == null: B["tr"] = {}
		for u in P: u["pflag"] = is_same(u, P[2])
	var rows := [
		["guard aura", line, func(a, x): x["fx"]["guardAura"] = 0.2; return R.guardMul(a)],
		["line guard", line, func(a, x): a["fx"]["lineGuard"] = 0.2; return R.guardMul(a)],
		["guard aura in an AI search", line, func(a, x):
			x["fx"]["guardAura"] = 0.2; R.eval_begin(); var m = R.guardMul(a); R.eval_end(); return m],
		["line evasion", line, func(a, x): a["fx"]["lineEv"] = 20; return R.hitChance(E[0], gun(1, 1, 60), a)],
		["brace cover", line, func(a, x): x["facing"] = a["facing"]; return R.braceCover(a).size()],
		["relay cover", line, func(a, x): a["fx"]["relayCover"] = 0.2; x["hp"] = 1; R.relayCover(a); return x.get("relayBy") != null],
		["sync hub", net, func(a, x): x["anchor"] = true; return R.inSync(a)],
		["second sync node", net, func(a, x): return R.m3Relay(a) != null],
		["flagship aim aura", line, func(a, x): tree.call("throatDeep", {"n": 10}); return R.hitChance(a, gun(1, 1, 40), E[0])],
		["flagship reroll", line, func(a, x):
			tree.call("standardReroll"); put(E[0], 12, 4); a["weapons"] = [gun(9, 1, -999)]; R.fireWeapon(a, 0, E[0]); return R.jt(B["tr"].get("standardUsed"))],
		["flagship takes the first hit", line, func(a, x):
			tree.call("firstScar"); put(E[0], 12, 4); E[0]["weapons"] = [gun(9, 5)]; R.fireWeapon(E[0], 0, a); return x["hp"] < x["maxHp"] or x["shp"] < x["shMax"]],
		["flagship line", line, func(a, x): tree.call("flagshipStandard"); put(P[1], 9, 10); return R.treeInFlagLine(a)],
		["flagship column", line, func(a, x):
			tree.call("flagshipStandard"); put(P[1], 11, 4); return R.treeInColumn(a)],
		["Maren's rider", line, func(a, x):
			tree.call("flagshipStandard"); B["rider"] = {"k": "maren", "r": B["round"]}; B["cmd"] = {"id": "iron", "side": "player", "round": B["round"], "tier": 1}
			return R.cmdTaken(a)],
		["feeding", line, func(a, x):
			x["fac"] = "chorus"; x["hp"] = 50.0; put(E[1], 10, 4); E[1]["hp"] = 0; R.killUnit(E[1], a); return x["hp"]],
	]
	for row in rows:
		var read := {}
		for spot in ["there", "away", "on the board"]:
			row[1].call()
			put(P[1], 8, 20)
			put(P[2], 40 if spot == "away" else 9, 9 if spot == "away" else 4)
			P[2]["treeOff"] = 0 if spot == "on the board" else 1
			read[spot] = str(row[2].call(P[0], P[2]))
		want(read["there"] == read["away"] and read["there"] != read["on the board"], "%s: %s" % [row[0], read])

# ---------------- pins ----------------
const RUNNERS := [["hullbreakers", "c_raider"], ["glasswrights", "i_wisp"], ["meridian", "h_picket"], ["eclipse", "d_scythe"]]

func stuck(u, label: String) -> void:   # no movement, no other hex and no ram
	var hexes := {}
	for st in R.computeReach(u, true).states: hexes[R.hkey(st.q, st.r)] = 1
	want(u["mp"] == 0 and hexes.size() <= 1 and R.ramInfo(u) == null, "%s: pinned with %s movement and %d hexes" % [label, u["mp"], hexes.size()])

func c_pin() -> void:
	for row in RUNNERS:
		for pinned in [true, false]:
			fresh("sunward", ["penitent"], row[0], [row[1]])
			var u = E[0]; put(P[0], 10, 4)
			if pinned: u["m3Pin"] = B["round"] + 1
			B["well"] = {"q": 16, "r": 10}   # six hexes: the slingshot, not the pull
			api._next_round()
			if u["side"] != "enemy" or dead(u): want(false, "fixture")
			var at := [u["q"], u["r"]]; u["abCd"] = 0
			if pinned: stuck(u, row[1] + " at its turn start")
			else: want(u["mp"] > 0, row[1] + ": guard: a free ship has movement")
			var used = R.useAbility(u)
			if pinned:
				stuck(u, row[1] + " after its ability")
				want(at == [u["q"], u["r"]], row[1] + ": its ability moved it off the pin")
				want(used == (row[1] in ["h_picket", "d_scythe"]), "%s: ability used %s" % [row[1], used])
				R.runCommand("enemy", {"id": "surge", "n": "Surge"}, 1)
				stuck(u, row[1] + " after a surge Command")
			else: want(used, row[1] + ": guard: a free ship can use it")

func c_pin_ai() -> void:
	for row in RUNNERS:
		for hp in [1.0, 0.3]:
			for q in [9, 12, 14]:
				fresh("sunward", ["penitent", "warden"], row[0], [row[1], row[1]])
				var u = E[0]; put(P[0], q, 4); put(P[1], q, 6)
				u["hp"] = maxf(1.0, floorf(u["maxHp"] * hp)); u["m3Pin"] = B["round"]; u["mp"] = 0; u["abCd"] = 0
				R.aiUnit(u)
				want(dead(u) or (u["q"] == 16 and u["r"] == 4), "%s at %d%% hull went to %s,%s" % [row[1], int(hp * 100), u["q"], u["r"]])

# ---------------- who reassembles ----------------
func cp(u) -> float: return float(u["t"]["cp"])

func c_rise_order() -> void:
	var rng := RandomNumberGenerator.new(); rng.seed = 4552
	var hulls := ["d_scythe", "d_jackal", "d_harvester", "d_totality", "d_scythe", "d_harvester_t"]
	for n in 60:
		var fleet := []
		for i in rng.randi_range(2, 8): fleet.append(hulls[rng.randi() % hulls.size()])
		fresh("sunward", ["penitent"], "eclipse", fleet + ["h_picket"])
		var ships := E.filter(func(u): return u["fac"] == "eclipse")
		var slots := int(B["legion"]["enemy"]["max"])
		var fallen := []
		for i in rng.randi_range(1, ships.size()):
			var t = ships.pop_at(rng.randi() % ships.size())
			t["hp"] = 0; R.killUnit(t, P[0]); fallen.append(t)
			# The plain rule, by ship and not only by CP: of everything that has fallen this round the dearest rise, and of equals the first to fall.
			var rank := range(fallen.size())
			rank.sort_custom(func(a, b): return a < b if cp(fallen[a]) == cp(fallen[b]) else cp(fallen[a]) > cp(fallen[b]))
			var best := rank.slice(0, slots); best.sort()
			var due := range(fallen.size()).filter(func(k): return fallen[k].get("riseAt") != null)
			want(due == best, "%d rises, %s fell %s: numbers %s rise, not %s" % [slots, fleet, fallen.map(cp), due, best])
			want(B["legion"]["enemy"]["used"] == best.size(), "%s rises booked for %d ships" % [B["legion"]["enemy"]["used"], best.size()])
		var up := fallen.filter(func(u): return u.get("riseAt") != null)
		api._next_round()
		for u in fallen: want(dead(u) != up.has(u), "%s (CP %s) should be %s" % [u["name"], cp(u), "up" if up.has(u) else "dark"])
		if not why.is_empty(): return

func c_rise_edges() -> void:
	fresh("sunward", ["penitent"], "eclipse", ["d_harvester", "d_harvester", "d_totality", "d_scythe", "h_picket"])
	want(B["legion"]["enemy"]["max"] == 1, "fixture: one rise")
	var a = E[0]; var b = E[1]; var big = E[2]; var mote = E[3]
	for u in [mote, a, b]: u["hp"] = 0; R.killUnit(u, P[0])
	want(mote.get("riseAt") == null and a.get("riseAt") != null and b.get("riseAt") == null, "the first of two equal ships should hold the rise")
	want(B["terrain"].get(R.hkey(b["q"], b["r"])) == "hulk", "guard: a cruiser that never held a rise leaves its wreck")
	want(R.legionCan(big), "the screen should still say the battleship can return")
	want(not R.legionCan(E[4]), "guard: a picket never returns")
	want(logged("stays dark"), "the log should say the lost rise")
	api._next_round()
	want(not dead(a) and dead(mote), "the cruiser should be back and the mote dark")
	want(not R.legionCan(big), "a rise already used is spent")
	big["hp"] = 0; R.killUnit(big, P[0])
	want(big.get("riseAt") == null, "the battleship has no rise left")
	want(R.risers("enemy") == 0, "nothing else is due")

func c_rise_two() -> void:
	for back in [false, true]:   # the two Motes fall in fleet order, then against it
		fresh("sunward", ["penitent"], "eclipse", ["d_scythe", "d_scythe", "d_harvester", "d_harvester", "d_totality", "d_jackal", "h_picket"])
		legion("enemy", 2)
		var first = E[1 if back else 0]; var last = E[0 if back else 1]
		var up := func(): return E.filter(func(u): return u.get("riseAt") != null)
		var fall := func(u): u["hp"] = 0; R.killUnit(u, P[0])
		fall.call(first); fall.call(last)
		want(up.call().size() == 2, "fixture: both Motes should hold a rise")
		fall.call(E[3 if back else 2])
		want(first.get("riseAt") != null and last.get("riseAt") == null, "back %s: the last Mote to fall should give way" % back)
		fall.call(E[2 if back else 3])
		var a = E[3 if back else 2]; var b = E[2 if back else 3]
		want(first.get("riseAt") == null and a.get("riseAt") != null and b.get("riseAt") != null, "back %s: both cruisers should hold the rises" % back)
		fall.call(E[4])
		want(a.get("riseAt") != null and b.get("riseAt") == null and E[4].get("riseAt") != null, "back %s: the last cruiser to fall should give way" % back)
		api._next_round()
		want(not dead(a) and not dead(E[4]) and dead(b) and dead(first) and dead(last), "back %s: the first cruiser and the Totality should be back" % back)
		for u in E: want(not u.has("riseOrd"), "%s keeps a rise order it no longer needs" % u["name"])
