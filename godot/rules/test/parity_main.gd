# A3 rules parity, Godot side. Run headless:
#   godot --headless --path godot --script res://rules/test/parity_main.gd -- prng <seed> <count> <out.txt>
#   godot --headless --path godot --script res://rules/test/parity_main.gd -- math <node_math.txt>
#   godot --headless --path godot --script res://rules/test/parity_main.gd -- scenario <name> <out.jsonl> [seed]
# The scenario harness mirrors node/golden.js line for line: same bot for your side, same activation order, same records.
extends SceneTree
# The JS port keeps JS shapes (untyped Dictionaries, JS-style numbers), so these warnings are expected here and silenced for this file only.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "shadowed_variable", "shadowed_variable_base_class", "shadowed_global_identifier", "unused_variable", "unused_parameter", "integer_division", "narrowing_conversion", "confusable_local_declaration", "confusable_local_usage", "return_value_discarded", "incompatible_ternary")
const JSM = preload("res://rules/jsm.gd")
const RulesScript = preload("res://rules/rules.gd")
const APIScript = preload("res://rules/battle_api.gd")
var R

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var code := 2
	if a.size() >= 4 and a[0] == "prng": code = prng(int(a[1]), int(a[2]), a[3])
	elif a.size() >= 2 and a[0] == "math": code = math(a[1])
	elif a.size() >= 3 and a[0] == "scenario": code = scenario(a[1], a[2], int(a[3]) if a.size() >= 4 else -1, a[4] if a.size() >= 5 else "")
	elif a.size() >= 3 and a[0] == "batch": code = batch(a[1], a[2])
	elif a.size() >= 3 and a[0] == "threat": code = threat(a[1], a[2])
	else: printerr("usage: -- prng <seed> <count> <out> | math <file> | scenario <name> <out> [seed|-1] [file.json] | batch <file.json> <outdir>")
	quit(code)

func prng(seed: int, n: int, out: String) -> int:
	var rng := JSM.RandomStream.new(); rng.rnd_seed(seed)
	var lines := PackedStringArray()
	for i in range(n):
		var d := rng.rnd(); lines.append(str(rng.rng_u32()) + " " + JSM.hex64(d))
	var f := FileAccess.open(out, FileAccess.WRITE); f.store_string("\n".join(lines) + "\n"); f.close()
	print("prng ", seed, " ", n, " -> ", out); return 0

func math(path: String) -> int:
	var bad := {}; var n := 0
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var p := line.split(" "); var fn := p[0]; var x := JSM.from_hex64(p[1]); var y := JSM.from_hex64(p[2]); var want := p[3]; var got: float
		match fn:
			"sin": got = JSM.sin(x)
			"cos": got = JSM.cos(x)
			"atan2": got = JSM.atan2(x, y)
			"exp": got = JSM.exp(x)
			"hypot": got = JSM.hypot([x, y])
			"round": got = JSM.jsround(x)
			"pow": got = JSM.pow(x, y)
		n += 1
		if JSM.hex64(got) != want: bad[fn] = int(bad.get(fn, 0)) + 1
	print("math ", n, " values, differences from Node: ", bad if bad.size() > 0 else "none")
	return 0 if bad.size() == 0 else 1

# ---------------- scenario harness (golden.js) ----------------
var stopped := false
const SKIP_U := {"t": 1, "ship": 1}
const SKIP_B := {"units": 1, "cfg": 1, "prog": 1}   # B.prog: the UI busy-watchdog counter, not a rule (see golden.js); the battle log is in the hash
func snap(turn: int, actor: String) -> Dictionary:
	if R.not_ported != "" and not stopped:
		stopped = true; printerr("NOT PORTED: this battle reached a rule the port does not carry yet: ", R.not_ported)
	var B = R.B; var parts := PackedStringArray()
	for u in B["units"]: parts.append(JSM.canon(u, "u", SKIP_U))
	var gl := {"uid": R.UID}   # rules state kept outside B, as golden.js: the board cut-outs, the set-piece hexes that block sight, the id counter
	if R.CUT != null:
		var c = R.CUT.keys(); c.sort(); gl["cut"] = c
	if R.SOLID != null:
		var so = R.SOLID.keys(); so.sort(); gl["solid"] = so
	var s := "{\"b\":" + JSM.canon(B, "b", SKIP_B) + ",\"g\":" + JSM.canon(gl, "g") + ",\"units\":[" + ",".join(parts) + "]}"
	return {"turn": turn, "round": int(B["round"]), "actor": actor, "rng": R.rng.rng_u32(), "hash": JSM.sha256(s), "state": s}

# your side's bot, through the same API calls the scene uses (golden.js pBotF)
var api
func pBot(u) -> void:
	var B = R.B
	if R.jt(B.get("over")) or R.jt(u.get("dead")): return
	var foes = R.alive("enemy")
	if foes.size() == 0: return
	var reach: Dictionary = R.computeReach(u, true, true)
	var states = reach.states; var best: Variant = null; var bs = -1e9
	R.eval_begin()
	for s in states:
		var v = R.stateView(u, s); var off = R.evalOffense(v, R.readyList(u), foes); var th = R.evalThreat(v, foes)
		var ds := []
		for f in foes: ds.append(R.hdist(v, f))
		var nd = JSM.amin(ds); var sc = off - th * 0.3 - (0.0 if off > 0 else nd * 3.0)
		if sc > bs:
			bs = sc; best = s
	R.eval_end()
	var moved: bool = best != null and (best.move_hexes > 0 or best.t > 0)
	if moved: api.move(u["id"], R.resolveReachRoute(reach, best))
	run_enemy()
	if UNDO_FIX: undo_fix(u, best if moved else null)
	for i in range(u["weapons"].size()):
		if R.jt(R.B.get("over")) or R.B["side"] != "player" or R.jt(u.get("activated")): break
		var bt = null; var bv = 0.0
		for t in R.alive("enemy"):
			if R.canFire(u, u["weapons"][i], t):
				var e = R.expectedVs(u, u["weapons"][i], t); var v = e.hull + e.shield * 0.3 + (20.0 if e.hull >= t["hp"] else 0.0)
				if v > bv:
					bv = v; bt = t
		if bt != null: api.fire(u["id"], i, bt["id"])
		run_enemy()
	if UNDO_FIX: undo_probe(u)
	if not R.jt(R.B.get("over")) and R.B["side"] == "player" and not R.jt(u.get("activated")): api.end_activation(u["id"])
	run_enemy()

# issue 1450 fixtures (scenarios with undo), golden.js undoFixF and undoProbeF: move, undo, the same move again; a turn (round 1:
# a free one), undo; after any shot or fire on the move, undo must be refused. The hook names carry canUndo, so the twins agree.
var UNDO_FIX := false
func _undo_hook(u) -> void: R.hook("undo ready" if R.canUndo(u) else "undo none", u)
func undo_probe(u) -> void:
	_undo_hook(u); api.undo(u["id"]); run_enemy()
func undo_fix(u, best) -> void:
	_undo_hook(u)
	if best != null and api.undo(u["id"]):
		run_enemy(); api.move(u["id"], best); run_enemy(); _undo_hook(u)
	if not R.jt(u.get("activated")) and not R.jt(u.get("dead")) and not R.jt(R.B.get("over")) and R.B["side"] == "player" and R.canRotate(u) and api._can_use(u):
		if int(R.B["round"]) == 1: u["treeFreeTurn"] = 1
		api.rotate(u["id"], 1); run_enemy(); _undo_hook(u); api.undo(u["id"]); run_enemy()

# the full bot (golden.js pBotFull, sim3d.js botUnit), through the same API calls the scene uses
func attackFirst(u) -> void: # golden.js attackFirstF, through api.attack_move
	if R.jt(R.B.get("over")) or R.jt(u.get("dead")) or R.jt(u.get("isSq")): return
	for w in u["weapons"]:
		if not R.weaponReady(w): continue
		for t in R.alive("enemy"):
			if R.canFire(u, w, t): return
	var es = []
	for x in R.alive("enemy"):
		if not R.jt(x.get("isSq")): es.append(x)
	if es.size() == 0: return
	var t = es[0]
	for x in es:
		if R.hdist(u, x) < R.hdist(u, t): t = x
	api.attack_move(u["id"], t["id"]); run_enemy()
func bot(u, S) -> void:
	if S.get("attack_move") == true:
		attackFirst(u)
		if UNDO_FIX and R.z0(u.get("hexMoved")) > 0: undo_probe(u)
		if R.jt(R.B.get("over")) or R.jt(u.get("dead")) or R.jt(u.get("activated")) or R.B["side"] != "player": return
	if S.get("bot") == "full": pBotFull(u)
	else: pBot(u)
func pBotFull(u) -> void: # the full bot is the API's ai_activate (golden.js pBotFull)
	api.ai_activate(u["id"]); run_enemy()

var tm_acts := []; var tm_rounds := {}; var snap_us := 0
func run_enemy() -> void: # the enemy side's steps, timed without the hash records
	while api.phase == "enemy":
		var s0 := snap_us; var t0 := Time.get_ticks_usec(); var r = int(R.B["round"])
		var q = api._queue[0] if api._queue.size() > 0 else null
		api.step()
		var ms := (Time.get_ticks_usec() - t0 - (snap_us - s0)) / 1000.0
		if q != null and not R.jt(q.get("isSq")):
			tm_acts.append({"round": r, "ms": ms}); tm_rounds[str(r)] = float(tm_rounds.get(str(r), 0.0)) + ms

# every battle in a scenario file (the sweep), one record file each; exit code 3 if any hit something not ported
func batch(file: String, outdir: String) -> int:
	var all = JSON.parse_string(FileAccess.get_file_as_string(file)); var worst := 0; var k := 0
	for name in all.keys():
		print("batch start ", name)
		var c := scenario(name, outdir.path_join(name + ".jsonl"), -1, file); worst = max(worst, c); k += 1
		print("batch result ", name, " exit ", c)
	print("batch ", k, " battles -> ", outdir)
	return worst
# threat <scenario> <out>: api.threat_map at the start of each round up to round 3, for golden.js threat (ui3d.js computeThreat)
var THREAT = null
func threat_snap() -> void:
	if THREAT == null or THREAT.has(str(int(R.B["round"]))): return
	var m = api.threat_map(); var ks = m.keys(); ks.sort(); var o := {}
	for k in ks: o[k] = JSM.hex64(m[k])
	THREAT[str(int(R.B["round"]))] = o
func threat(name: String, out: String) -> int:
	THREAT = {}
	var all = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))
	var S = all[name].duplicate(true); S.rounds = 3
	var tmp := {"__t": S}
	var f0 := FileAccess.open("user://threat_tmp.json", FileAccess.WRITE); f0.store_string(JSON.stringify(tmp)); f0.close()
	scenario("__t", "user://threat_tmp.jsonl", -1, "user://threat_tmp.json")
	var f := FileAccess.open(out, FileAccess.WRITE); f.store_string(JSON.stringify(THREAT)); f.close()
	print("threat ", name, " -> ", out); THREAT = null; return 0
func scenario(name: String, out: String, seed_override: int = -1, file: String = "") -> int:
	tm_acts = []; tm_rounds = {}; snap_us = 0; stopped = false
	api = APIScript.new()
	var err = api.load_rules()
	if err != "":
		printerr(err); return 1
	R = api.R
	var all = JSON.parse_string(FileAccess.get_file_as_string(file if file != "" else "res://rules/test/scenarios.json"))
	if not all.has(name):
		printerr("unknown scenario ", name); return 1
	var S = all[name].duplicate(true)
	if seed_override >= 0: S.seed = seed_override
	var rec := []; var turn := [0]
	R.hook_cb = func(kind, u):
		if R.B != null:
			var t0 := Time.get_ticks_usec()
			rec.append(snap(turn[0], kind + (" " + String(u["id"]) if u != null else ""))); turn[0] += 1
			snap_us += Time.get_ticks_usec() - t0
	var skill_targets: Array = S.get("skill_target_slots", [])
	api.interactive_deployment = not skill_targets.is_empty()
	api.new_battle_scenario(S, -1)
	if api.interactive_deployment:
		var targets: Array = api.view()["skill_target"].get("targets", [])
		for value in skill_targets:
			var slot := int(value)
			if slot < 0 or slot >= targets.size() or not api.pick_skill_target(targets[slot]["id"]):
				printerr("invalid skill target slot ", value, " in ", name); return 1
		if api.phase != "player":
			printerr("skill targets did not finish deployment in ", name); return 1
	var fractions: Array = S.get("fleet_hull_fraction", [])
	if not fractions.is_empty():
		var ships: Array = R.caps("player")
		if fractions.size() > ships.size():
			printerr("Too many starting hull fractions in ", name)
			return 1
		for i in range(fractions.size()):
			var fraction := float(fractions[i])
			if fraction <= 0.0 or fraction > 1.0:
				printerr("Invalid starting hull fraction in ", name)
				return 1
			ships[i]["hp"] = maxi(1, floori(ships[i]["maxHp"] * fraction))
		R.treeRoundStart()
		R.hook("damaged fleet fixture")
	if S.get("require_oblique_volley") == true:
		# Voice's forward mount reaches four hexes. Put the target 74 degrees
		# off the bow, outside normal fire and inside the skill's wider arc.
		var shooter: Dictionary = R.caps("player")[0]
		var foe: Dictionary = R.caps("enemy")[0]
		foe.merge({"q": shooter.q - 1, "r": shooter.r + 4, "facing": 3}, true)
		var gun: Dictionary = shooter.weapons[0]
		if R.canFire(shooter, gun, foe) or not R.treeArcLegal(shooter, gun, foe):
			printerr("FAIL: expected only the wider tree arc to bear in ", name)
			return 1
		R.hook("oblique volley fixture")
	if S.get("require_player_ram") == true:
		# Put a light escort three hexes ahead of the rammer on an open run-up.
		var rammer: Dictionary = R.caps("player")[0]
		var escort: Dictionary = R.caps("enemy")[-1]
		var q := 7; var r := 8
		rammer.merge({"q": q, "r": r, "facing": 0}, true)
		escort.merge({"q": q + 3, "r": r, "facing": 0}, true)
		for step in range(4): R.B["terrain"].erase(R.hkey(q + step, r))
		R.hook("ram fixture deployment")
	UNDO_FIX = S.get("undo") == true
	var g := 0
	var full: bool = S.get("bot") == "full"
	if R.jt(R.B.get("alt")):
		while not R.jt(R.B.get("over")) and R.B["round"] <= int(S.rounds) and g < 2000:
			g += 1
			threat_snap()
			var pp = api._pendingP()
			if pp.size() > 0:
				bot(pp[0], S)
			else:
				api.end_activation(null); run_enemy()
	else: # Classic mode: every ship acts, then the turn ends
		while not R.jt(R.B.get("over")) and R.B["round"] <= int(S.rounds) and g < 200:
			g += 1
			var mine = []
			for x in R.alive("player"):
				if not R.jt(x.get("isSq")): mine.append(x)
			for u in mine:
				if R.jt(R.B.get("over")): break
				bot(u, S)
			if not R.jt(R.B.get("over")):
				api.end_turn(); run_enemy()
	if S.get("require_player_ram") == true and R.z0(R.B["usage"].get("ram")) <= 0:
		printerr("FAIL: expected a player ram in ", name)
		return 1
	R.hook("end " + (str(R.B["over"]) if R.jt(R.B.get("over")) else "none"))
	R.hook_cb = null
	var f := FileAccess.open(out, FileAccess.WRITE)
	for x in rec: f.store_line(JSON.stringify(x))
	f.close()
	var ft := FileAccess.open(out + ".timing.json", FileAccess.WRITE); ft.store_string(JSON.stringify({"acts": tm_acts, "rounds": tm_rounds})); ft.close()
	print("scenario ", name, " ", rec.size(), " records ", rec[rec.size() - 1].actor, " -> ", out)
	if stopped:
		printerr("NOT PORTED: ", R.not_ported); return 3
	return 0
