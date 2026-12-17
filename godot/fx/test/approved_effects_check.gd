extends SceneTree
# godot --headless --path godot --script res://fx/test/approved_effects_check.gd
# Battle effects audit (Ryan, Nov 21 2026: "make sure all of the damage, death, hit effects, etc are being appropriately
# brought in and used"). Approved looks had been built and then not shown: a default left off, or an fx call that
# battle.gd never makes. This check fails on both, from fx/test/approved_effects.json:
# 1. Defaults: every approved look is what the game plays with no option or environment switch set.
# 2. Wiring: every fx call in fx/API.md section 11 ("Rules events to fx calls") is made when battle.gd plays that event.
#    The real battle scene (test battle s1) plays one of each simple event (shield_down, tick, ability, command, ram,
#    board, fled) through its own _play_event with a recording fx stand-in, so the call must come from that event, not
#    from anywhere in the file (Artoo on PR 1523). A call that names a weapon_id must pass it. Rows the scene cannot play
#    alone (battle start, move, fire, death, batch end) keep a source inventory: gfx.<call>( somewhere in battle.gd.
#    A missing call fails unless the registry's "unwired" list names it with its job; a listed call that is made now also
#    fails, so the list cannot go stale.
#    Looks proven by their own check are listed under "covered": that check must exist and be registered for CI.
# 3. Prints the approved looks still waiting on an open pull request.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const SHIP := preload("res://fx/fx_ship.gd")
const REG := "res://fx/test/approved_effects.json"
const ENV := ["VS_DEATH_STORY", "VS_SHIELD_FAILURE", "VS_SHIELD_FAILURE_Q", "VS_SHIELD_CLOSE", "VS_SHIELD_SHAPE", "VS_SHIELD_LOOK", "VS_SHIELD_REST"]
var failures := 0


func _init() -> void:
	GUARD.arm(self, "approved_effects_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


func _probe(name: String, fx) -> Variant:
	match name:
		"death_story":
			return fx.death_story
		"eclipse_only_dim":
			# R389 (issue 1509): no general scene dim option is left (no scene_dim switch, no VS_DEATH_DIM), the dim itself
			# still works, and fx_death.gd calls it once, for the Eclipse (peel) style only.
			var fx_src := _text("res://fx/fx.gd")
			var general: bool = ("scene_dim" in fx) or fx_src.contains("VS_DEATH_DIM")
			var cam := Camera3D.new()
			root.add_child(cam)
			fx.camera = cam
			fx.dim_scene(fx.now)
			var eclipse: bool = fx._dim_t0 >= 0.0
			var death_src := _text("res://fx/fx_death.gd")
			var wired: bool = death_src.count("fx.dim_scene(") == 1 and death_src.contains('if style == "peel": fx.dim_scene(fx.now + 0.20)')
			fx.camera = null
			cam.queue_free()
			return "general %s, eclipse %s, peel only %s" % [general, eclipse, wired]
		"shield_failure":
			return SHIP.FAIL_LOOKS[SHIP.fail_look_setting()]
		"shield_close":
			return snappedf(SHIP.collapse_close_setting(), 0.001)
		"shield_shape":
			# fx_ship.gd reads the setting with its code default; both must give the approved shape
			var src := _text("res://fx/fx_ship.gd")
			var m := RegEx.create_from_string('"rendering/effects/shield_shape", "([a-z]+)"').search(src)
			var code_default := m.get_string(1) if m != null else "?"
			return str(ProjectSettings.get_setting("rendering/effects/shield_shape", code_default))
		"shield_look":
			var cage := preload("res://fx/fx_shield_cage.gd")
			return "%s, rest %s" % ["cage" if cage.on() else "fitted", "edge" if cage.rest_edge() else "clear"]
		"kill_slowmo_wired":
			return _text("res://scenes/battle/battle.gd").contains("gfx.kill_slowmo = not reduce_motion")
	return null


func _faction_deaths() -> Dictionary:
	var looks = JSON.parse_string(_text("res://fx/faction_looks.json"))
	return looks if looks is Dictionary else {}


# fx/API.md section 11: [{event, calls: [name], ids: [weapon ids]}]
func _api_rows() -> Array:
	var md := _text("res://fx/API.md")
	var i := md.find("## 11.")
	var j := md.find("\n## ", i + 5)
	var sec := md.substr(i, j - i) if i >= 0 else ""
	var out: Array = []
	var tick := RegEx.create_from_string("`([^`]+)`")
	var call := RegEx.create_from_string("(^|[^.a-z_])([a-z_]+)\\(")
	var wid := RegEx.create_from_string('weapon_id: "([a-z_]+)"')
	for line in sec.split("\n"):
		if not line.begins_with("| ") or line.begins_with("| Event") or line.begins_with("|---"):
			continue
		var cols := line.split("|")
		if cols.size() < 3:
			continue
		var row := {"event": cols[1].replace("`", "").strip_edges(), "calls": [], "ids": []}
		for t in tick.search_all(cols[2]):
			var code := t.get_string(1)
			if code.begins_with("world."):
				continue   # the world's own call (world.gd), not fx
			for c in call.search_all(code):
				if not (c.get_string(2) in row["calls"]):
					row["calls"].append(c.get_string(2))
			for w in wid.search_all(code):
				row["ids"].append(w.get_string(1))
		out.append(row)
	return out


func _run() -> void:
	for k in ENV:
		OS.set_environment(k, "")
	var reg = JSON.parse_string(_text(REG))
	_check(reg is Dictionary, "the registry %s parses" % REG)
	if not (reg is Dictionary):
		quit(1)
		return
	var fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high"})
	var looks := _faction_deaths()

	print("-- 1. approved looks are the default")
	for d in reg.get("defaults", []):
		var tag := "%s (%s)" % [str(d["ruling"]), str(d["what"])]
		match str(d["probe"]):
			"faction_death":
				for fac in (d["want"] as Dictionary):
					var got := str(looks.get(fac, {}).get("death", {}).get("style", "none"))
					_check(got == str(d["want"][fac]), "%s: %s dies as %s (got %s)" % [tag, fac, str(d["want"][fac]), got])
			"death_smoke":
				for fac in (d["want"] as Dictionary):
					var got := float(looks.get(fac, {}).get("death", {}).get("smoke", -1.0))
					_check(is_equal_approx(got, float(d["want"][fac])), "%s: %s smoke %.2f (got %.2f)" % [tag, fac, float(d["want"][fac]), got])
			"pd_shot_down":
				pass   # played in the battle scene in section 2, checked there
			_:
				var got = _probe(str(d["probe"]), fx)
				var want = d["want"]
				var ok: bool = (is_equal_approx(float(got), float(want)) if want is float else str(got) == str(want)) if got != null else false
				_check(ok, "%s: %s is %s (got %s)" % [tag, str(d["probe"]), str(want), str(got)])

	print("-- 2. battle.gd makes every fx call in API.md section 11")
	var battle := _text("res://scenes/battle/battle.gd")
	var listed := {}
	for u in reg.get("unwired", []):
		_check(str(u.get("job", "")) != "", "unwired %s names its job" % str(u["event"]))
		listed[str(u["event"]) + "|" + str(u["call"])] = u
	var rows := _api_rows()
	_check(rows.size() >= 10, "API.md section 11 has its mapping table (%d rows)" % rows.size())
	var played: Dictionary = await _play_events()
	var seen := {}
	for row in rows:
		var names: Array = []
		for x in str(row["event"]).split(","):
			names.append(x.strip_edges())
		var needs: Array = []
		for c in row["calls"]:
			if str(c) == "volley" and not (row["ids"] as Array).is_empty():
				continue   # the weapon_id need below is the stricter form of this call
			needs.append([str(c), str(c), ""])
		for w in row["ids"]:
			needs.append(["volley weapon_id " + str(w), "volley", str(w)])
		for n in needs:
			# Artoo on PR 1523: the evidence is the one event that owns the call. A row naming several events gives each call
			# to the event of the same name (ability -> ability, command -> command, tick -> tick); otherwise to the row's
			# single played event.
			var ev := str(n[1]) if str(n[1]) in names else ""
			if ev == "":
				var live_names := names.filter(func(x): return played.has(x))
				ev = str(live_names[0]) if live_names.size() == 1 else str(row["event"])
			var key := ev + "|" + str(n[0])
			var wired: bool
			var how: String
			if played.has(ev):
				wired = _recorded(played[ev], str(n[1]), str(n[2]))
				how = "playing %s in the battle scene calls %s" % [ev, n[0]]
			else:
				wired = battle.contains("gfx.%s(" % n[1]) and (n[2] == "" or battle.contains('"weapon_id": "%s"' % n[2]))
				how = "battle.gd calls gfx.%s( (source only)" % n[0]
			seen[key] = true
			if listed.has(key):
				_check(not wired, "%s -> %s is still unwired (job %s); delete its registry row once wired" % [ev, n[0], str(listed[key]["job"])])
				if not wired:
					print("INFO not shown in battle yet: %s" % str(listed[key]["what"]))
			else:
				_check(wired, "%s -> %s" % [ev, how])
	for key in listed:
		_check(seen.has(key), "registry unwired row %s matches an API.md row" % key)

	for d in reg.get("defaults", []):
		if str(d["probe"]) == "pd_shot_down":
			var got := str(played.get("_pd", "not played"))
			_check(got == str(d["want"]), "%s (%s): pd_shot_down is %s (got %s)" % [str(d["ruling"]), str(d["what"]), str(d["want"]), got])
	# looks proven by their own registered check (linked, not repeated here): the check file exists and CI runs it
	var ci := _text("res://tools/ci/godot_checks.txt")
	for c in reg.get("covered", []):
		var path := str(c["check"])
		_check(FileAccess.file_exists("res://" + path) and ci.contains("headless|%s|" % path),
			"%s (%s): proven by %s, a registered headless check" % [str(c["ruling"]), str(c["what"]), path])

	print("-- 3. approved looks waiting on an open pull request")
	for w in reg.get("waiting", []):
		print("INFO waiting%s: %s" % [(" on PR %d" % int(w["pr"])) if int(w.get("pr", 0)) > 0 else "", str(w["what"])])

	fx.release()
	print("APPROVED_EFFECTS %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


# The fx stand-in: records every call battle.gd makes on gfx while the events play (variadic, Godot 4.5+).
class Rec extends Node:
	var calls: Array = []
	var now := 0.0
	var reduce_flashing := false
	var kill_slowmo := false
	var shake_scale := 1.0
	func _r(n: String, a: Array) -> void:
		calls.append([n, a])
	func pop(...a: Array) -> void: _r("pop", a)
	func light(...a: Array) -> void: _r("light", a)
	func shield_break(...a: Array) -> void: _r("shield_break", a)
	func tick(...a: Array) -> void: _r("tick", a)
	func ability(...a: Array) -> void: _r("ability", a)
	func command(...a: Array) -> void: _r("command", a)
	func jump_out(...a: Array) -> float:
		_r("jump_out", a)
		return now
	func set_engine(...a: Array) -> void: _r("set_engine", a)
	func sync_ship(...a: Array) -> void: _r("sync_ship", a)
	func hull_mark(...a: Array) -> void: _r("hull_mark", a)
	func volley(...a: Array) -> Dictionary:
		_r("volley", a)
		return {"done": 0.0}
	func board(...a: Array) -> float:
		_r("board", a)
		return 0.0


func _recorded(calls: Array, name: String, weapon: String) -> bool:
	for c in calls:
		if str(c[0]) != name:
			continue
		if weapon == "":
			return true
		for x in (c[1] as Array):
			if x is Dictionary and str(x.get("weapon_id", "")) == weapon:
				return true
	return false


# Plays one of each simple rules event through the live battle scene's own _play_event; returns {event kind: calls}.
func _play_events() -> Dictionary:
	var out := {}
	var b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	var t0 := Time.get_ticks_msec()
	while (b.api == null or b.warming or b.busy or b.api.phase != "player") and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	_check(b.api != null and b.api.phase == "player", "the battle scene reached the player's turn")
	if b.api == null:
		return out
	var mine := ""
	var foe := ""
	for u in b.V["units"]:
		if u["dead"] or u["squadron"]:
			continue
		if u["side"] == "player" and mine == "":
			mine = str(u["id"])
		elif u["side"] == "enemy" and foe == "":
			foe = str(u["id"])
	_check(mine != "" and foe != "", "test battle s1 has a player ship and an enemy ship")
	var ab := ""
	for k in (b.TBL.get("ABILITIES", {}) as Dictionary):
		if not (str(k) in ["blink", "nova", "launch"]):
			ab = str(k)
			break
	var cmd := ""
	var adms = b.TBL.get("ADMIRALS", {})
	for a in (adms.values() if adms is Dictionary else adms):
		var c = a.get("cmd") if a is Dictionary else null
		if c is Dictionary and c.has("id"):
			cmd = str(c["id"])
			break
	var real = b.gfx
	var rec := Rec.new()
	root.add_child(rec)
	b.gfx = rec
	b.speed = 0.05
	var u0: Dictionary = b.VU.get(mine, {})
	var here := {"q": int(u0.get("q", 0)), "r": int(u0.get("r", 0)), "f": int(u0.get("facing", 0))}
	var events := [
		[{"t": "shield_down", "unit": foe, "quad": 0}],
		[{"t": "tick", "unit": foe, "kind": "fire", "hull": 1}],
		[{"t": "ability", "unit": mine, "ab": ab}],
		[{"t": "command", "unit": mine, "id": cmd, "side": "player"}],
		[{"t": "ram", "unit": mine, "target": foe, "path": [here], "dmg": 1, "section": "mid", "recoil": 1}],
		[{"t": "board", "unit": mine, "target": foe, "result": "repelled", "kill": 1, "loss": 1}],
		[{"t": "fled", "unit": foe}],
	]
	for row in events:
		var e: Dictionary = row[0]
		rec.calls.clear()
		await b._play_event(e)
		out[str(e["t"])] = rec.calls.duplicate()   # keyed by the event itself, never pooled across a grouped API row
		var names: Array = []
		for c in rec.calls:
			names.append(c[0])
		print("INFO %s played, fx calls: %s" % [str(e["t"]), ", ".join(names) if not names.is_empty() else "none"])
	b.gfx = real
	out["_pd"] = await _pd_probe(b, mine, foe)
	return out


# R392 (PD-C): a torpedo the point defence stops is drawn shot down: the round is marked to die short of the hull and,
# when it does, the same round's body turns as it tumbles away (fx_weapons._shot_down and _shot_down_step). Torpedoes only:
# rockets share the code but are not played here. Played as a real fire event through battle.gd with the real fx,
# so the check also proves the battle hands the rules' pd count to the volley.
func _pd_probe(b, mine: String, foe: String) -> String:
	var e := {"t": "fire", "unit": mine, "target": foe, "kind": "torp", "name": "PD probe", "weapon": 0, "weapon_id": "",
		"shots": [false, false], "quad": 0, "pd": 2, "pd_by_shot": {0: foe, 1: foe}}
	b._play_fire(e, [])   # not awaited: the rounds are read while they fly
	var near_ship := false
	var marked := false
	var down: Dictionary = {}
	for i in 1200:
		near_ship = near_ship or (b.gfx.dstate.get("pd_puff_ends", []) as Array).size() == 3
		for p in b.gfx.dstate.get("proj", []):
			if str(p.get("lk", "")) == "torp" and float(p.get("dead_at", INF)) < float(p.get("t1", 0.0)):
				marked = true
			if down.is_empty() and p.has("down_p") and is_instance_valid(p.get("mesh")):
				down = p
		if not down.is_empty():
			break
		await process_frame
	# Artoo on PR 1548: entering the shot-down state is not the tumble. Follow that same round's body over the next
	# frames: its orientation (scale taken out, the fade shrinks it) must turn.
	var turned := false
	if not down.is_empty():
		var n3 := down["mesh"] as Node3D
		var q0 := n3.global_basis.orthonormalized().get_rotation_quaternion()
		for i in 20:
			await process_frame
			if not is_instance_valid(n3):
				break
			if n3.global_basis.orthonormalized().get_rotation_quaternion().angle_to(q0) > 0.05:
				turned = true
				break
	_check(near_ship, "issue 2249: battle forwards the firing ship IDs and plays one PD-C cue for the volley")
	return "marked %s, shot down %s, body turns %s" % [marked, not down.is_empty(), turned]
