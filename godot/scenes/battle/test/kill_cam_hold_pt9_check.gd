extends SceneTree
# Issue 4471 (Playtest 9 notes 001 and 015). Headless.
#   1. One size rule, by class (HT.fx_band), for the kill and volley cuts, the capital frame, the shockwave and the music:
#      every hull in the rules tables, all six factions by four classes. No wing gets a kill camera.
#   2. A small hull of every faction holds the kill camera until it breaks, then 0.35 s (Chorus 0.80 s, issue 4765), with no
#      slow motion (R73).
#   3. A killing shot hands its cut to the kill cut: the camera goes back to the board once, after the wreck has broken.
#      A wreck with no cut ready, the player's own camera, K and a hurried turn keep their old ways out.
#   4. The last kill of a real battle: the top bar says "Battle over" with the result, never while the ship still breaks.
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const SCENE := preload("res://scenes/battle/battle.tscn")
const DEATH := preload("res://fx/fx_death.gd")
const SV := preload("res://render/ship_view.gd")
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const DT := 1.0 / 60.0

var failures := 0
var pace := {}   # the rules' own pace table


class StageFx extends "res://fx/fx.gd":
	var cuts_ready := true

	func kill_cut_ready(id: String) -> bool:
		return cuts_ready and super(id)


class Rig extends "res://render/camera_rig.gd":
	var returns: Array[Dictionary] = []

	func return_from_cut(pose: Dictionary) -> void:
		returns.append(pose)
		super(pose)


# The real battle script with a real HUD and silent sound. The check steps its clocks.
class Stage extends "res://scenes/battle/battle.gd":
	var waits: Array[float] = []
	var accents: Array[String] = []
	var cues: Array[String] = []
	var played := false
	var broke_first := false   # the wreck had broken when the camera last went back to the board

	func _ready() -> void:
		set_process(false)
		cine = "key"
		kill_cam = true
		V = {"round": 1, "units": []}
		cam = Rig.new()
		add_child(cam)
		hud = HUD.new()
		add_child(hud)
		sfx = Sfx.new()
		sfx.silent = true
		add_child(sfx)
		death_audio = DeathAudio.new()
		death_audio.sfx = sfx
		add_child(death_audio)
		gfx = StageFx.new()
		gfx.manual = true
		add_child(gfx)
		gfx.setup({"quality": "low"})
		recording_cue.connect(func(kind: String, text: String) -> void:
			cues.append((kind + " " + text.get_slice(":", 0)).strip_edges())
			var mark = gfx.ship("mark") if gfx != null else null
			broke_first = kind == "cut_end" and mark != null and mark.dead and not mark.death_core_pending)

	func wait(ms: float, skippable_cut := false) -> void:
		waits.append(ms)
		await super(ms, skippable_cut)

	func _music_accent(kind: String) -> void:
		accents.append(kind)

	func _flash(_p: Vector3, _size: float, _col: Color, _dur := 0.35, _delay := 0.0, _light := true) -> void:
		pass

	func step(dt: float) -> void:
		game_t += dt
		gfx.step(dt)

	func play(batch: Dictionary) -> void:
		await _play_batch(batch)
		played = true


func _init() -> void:
	GUARD.arm(self, "kill_cam_hold_pt9_check", 170.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_class_rule()
	await _class_frame()
	for faction: String in FACTIONS:
		await _small_hold(faction)
	await _big_beat()
	await _small_causes()
	await _handoffs()
	await _last_kill(true)
	await _last_kill(false)
	print("kill_cam_hold_pt9_check: %d failed" % failures)
	quit(1 if failures != 0 else 0)


func _stage() -> Stage:
	var b := Stage.new()
	b.PACE = pace
	root.add_child(b)
	return b


func _ship(b: Stage, id: String, faction: String, cls: String, size: float, at := Vector3.ZERO, length := 12.0) -> Object:
	var sv := SV.new()
	b.add_child(sv)
	sv.set_process(false)
	sv.position = at
	sv.L = length
	sv._ring()
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, length * 0.25, length * 0.34)
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	mesh.mesh = box
	mesh.material_override = StandardMaterial3D.new()
	sv.hull.add_child(mesh)
	sv.meshes = [mesh]
	sv._remember_live_hull()
	b.views[id] = sv
	b.VU[id] = {"id": id, "name": id, "side": "enemy", "fac": faction, "cls": cls, "size": size, "squadron": false,
		"flagship": false, "hp": 10.0, "maxHp": 100.0, "dead": false}
	b.gfx.add_ship(id, sv, {"faction": faction, "cls": cls, "size": size, "meshes": [mesh]})
	return b.gfx.ship(id)


# A wreck's cut comes back from its worker before the kill, as it does in play.
func _cut_ready(b: Stage, s) -> void:
	DEATH.precompute(b.gfx, s)
	var limit := Time.get_ticks_msec() + 60000
	while not DEATH.finish_precompute(b.gfx, s):
		if Time.get_ticks_msec() > limit:
			_check(false, "the cut of %s comes back from its worker" % str(s.id))
			return
		await process_frame
	b.gfx.finish_death_pieces_now(s, s.get_meta("cut_job", {}))


func _drop(b: Node) -> void:
	b._gen += 1
	b.free()
	await process_frame


# ---------------------------------------------------------------- 1. one class rule

func _class_rule() -> void:
	var api := API.new()
	var error := api.load_rules()
	_check(error.is_empty(), "the rules tables load %s" % error)
	pace = api.R.TB.PACE
	var b := _stage()
	b.VU["flag"] = {"cls": "Dreadnought", "size": 1.18, "flagship": true, "hp": 100.0, "maxHp": 100.0}
	b.VU["low"] = {"cls": "Frigate", "size": 0.5, "hp": 30.0, "maxHp": 100.0}
	var cells := {}
	var wrong: Array[String] = []
	var wings := 0
	for code: String in api.R.TB.HULLS:
		var hull: Dictionary = api.R.TB.HULLS[code]
		var cls := str(hull["cls"])
		var u := {"cls": cls, "size": float(hull["size"]), "squadron": cls == "Squadron", "hp": 100.0, "maxHp": 100.0}
		b.VU[code] = u
		if cls == "Squadron":
			wings += 1
			if b._cine_wants("kill", "low", code) or b._cine_wants("kill", "flag", code):
				wrong.append(code + " kill")
			continue
		var band := "small" if cls in ["Frigate", "Destroyer"] else ("cruiser" if cls == "Cruiser" else "capital")
		cells["%s %s" % [str(hull["fac"]), cls if band != "capital" else band]] = true
		if BATTLE._unit_fx_band(u) != band or b._unit_is_big(code) != (band != "small") or b._unit_is_capital(code) != (band == "capital"):
			wrong.append("%s %s is %s" % [code, cls, BATTLE._unit_fx_band(u)])
		for brisk: bool in [false, true]:
			b.brisk_camera = brisk
			if not b._cine_wants("kill", null, code) or not b._cine_wants("kill", "low", code):
				wrong.append("%s kill, brisk %s" % [code, brisk])
			# A big ship's guns cut in on a hull that is nearly gone, in Brisk too.
			if b._cine_wants("volley", code, "low") != (band != "small"):
				wrong.append("%s volley at a low hull, brisk %s" % [code, brisk])
		b.brisk_camera = false
		if b._cine_wants("volley", code, "flag") != (band != "small"):
			wrong.append(code + " volley at a flagship")
		b.cine = "off"
		if b._cine_wants("kill", null, code):
			wrong.append(code + " kill with cut-ins off")
		b.cine = "key"
	_check(cells.size() == 24 and wrong.is_empty() and wings > 0,
		"every hull of six factions by four classes (%d cells) follows its class, and every kill but a wing's gets the camera %s" % [cells.size(), str(wrong)])
	var harvester: Dictionary = b.VU["d_harvester"]
	var blade: Dictionary = b.VU["i_blade"]
	_check(is_equal_approx(harvester["size"], 0.82) and BATTLE._unit_fx_band(harvester) == "cruiser" and not b._unit_is_capital("d_harvester"),
		"an Eclipse cruiser (size %.2f) is not a capital" % harvester["size"])
	_check(is_equal_approx(blade["size"], 0.58) and b._cine_wants("kill", null, "i_blade"), "a Glasswright destroyer (size %.2f) gets a kill cut" % blade["size"])
	b.VU["d_harvester"]["flagship"] = true
	_check(b._unit_is_capital("d_harvester"), "a cruiser flagship counts as a capital")
	var bare := [0.5, 0.7, 0.8, 0.9].map(func(size: float) -> String: return BATTLE._unit_fx_band({"size": size}))
	_check(bare == ["small", "cruiser", "cruiser", "capital"] and BATTLE._unit_fx_band({}) == "small", "a row with no class falls back on its size %s" % str(bare))
	_check(not b._cine_wants("kill", null, "nobody"), "an unknown ship gets no kill cut")
	b._gen += 1
	b.free()


# The frame, the shockwave and the fallback's music take the same rule.
func _class_frame() -> void:
	var b := _stage()
	_ship(b, "cruiser", "eclipse", "Cruiser", 0.82, Vector3.ZERO, 30.0)
	_ship(b, "capital", "eclipse", "Battleship", 1.0, Vector3(0, 0, 80), 30.0)
	var frames := {}
	for id: String in ["cruiser", "capital"]:
		frames[id] = b.cam.impact_cut(b.views[id].visual_position(), 30.0, id == "capital", [], false)["r"]
		b._kill_frame(id)
		frames[id + " cut"] = b.cam.r
		b._cine_release()
	_check(is_equal_approx(frames["cruiser"], frames["cruiser cut"]) and is_equal_approx(frames["capital"], frames["capital cut"])
		and absf(frames["cruiser"] - frames["capital"]) > 1.0, "an Eclipse cruiser's death gets the cruiser frame and a battleship's the capital frame %s" % str(frames))
	b._lens_shock = true
	for id: String in ["cruiser", "capital"]:
		b._start_death({"unit": id}, {}, true)
	_check(b._shock_deaths.keys() == ["capital"], "only the battleship's core sends the capital shockwave %s" % str(b._shock_deaths.keys()))
	await _drop(b)
	b = _stage()
	for id: String in ["cruiser", "capital"]:
		_ship(b, id, "eclipse", id.capitalize() if id == "cruiser" else "Battleship", 0.82 if id == "cruiser" else 1.0)
	var fx: Node = b.gfx
	b.gfx = null
	b._start_death({"unit": "cruiser"}, {}, true)
	var after_cruiser := b.accents.duplicate()
	b._start_death({"unit": "capital"}, {}, true)
	_check(after_cruiser.is_empty() and b.accents == ["capital_death"], "with no effects only the battleship gets the capital death music %s" % str(b.accents))
	b.gfx = fx
	await _drop(b)


# ---------------------------------------------------------------- 2. the small hull hold

# One kill through the battle's own calls. Returns what the camera and the clock did.
func _kill(b: Stage, s) -> Dictionary:
	var id := str(s.id)
	var fx: Node = b.gfx
	await _cut_ready(b, s)
	var opened: bool = b._open_kill_cut({"unit": id})
	b._start_death({"unit": id}, {}, true)
	var planned: float = BATTLE.planned_core_at(s)
	var row := {"opened": opened, "armed": s.death_core_pending, "slow_core": s.slow_core, "held": true, "slowed": false,
		"planned": planned - fx.now, "core_at": fx.death_core_at(id) - fx.now}
	var began: float = b.game_t
	b._kill_hold(id)
	while s.death_core_pending and b.game_t < began + 8.0:
		row["held"] = row["held"] and b.kill_hold_until >= 0.0 and not b.cine_saved.is_empty()
		b.step(DT)
		row["slowed"] = row["slowed"] or fx._death_slow_left > 0.0
		await process_frame
	row["late"] = fx.now - planned
	row["broke"] = s.has_meta("death_hidden")
	var fired: float = b.game_t
	for i in 3:
		await process_frame
	row["tail"] = b.kill_hold_until - fired
	# the tail itself runs on the real clock
	var limit := Time.get_ticks_msec() + 5000
	while b.kill_hold_until >= 0.0 and Time.get_ticks_msec() < limit:
		await process_frame
	row["released"] = b.cine_saved.is_empty() and b.kill_hold_until < 0.0
	while fx._death_slow_left > 0.0:
		b.step(DT)   # the beat ends before the next kill
	return row


func _small_hold(faction: String) -> void:
	var b := _stage()
	for cls: String in ["Frigate", "Destroyer"]:
		var s = _ship(b, "%s %s" % [faction, cls], faction, cls, 0.5 if cls == "Frigate" else 0.6)
		var row: Dictionary = await _kill(b, s)
		_check(row["opened"] and row["armed"] and not row["slow_core"] and is_equal_approx(row["planned"], row["core_at"]) and row["planned"] > 0.0,
			"%s: its kill camera opens and waits on a break planned %.2f s in, with no slow beat armed" % [s.id, row["planned"]])
		_check(row["held"] and row["broke"] and row["late"] >= 0.0 and row["late"] < 0.3 and b.kill_core_capped == 0,
			"%s: the camera holds until the hull breaks (%.2f s after its plan), never capped" % [s.id, row["late"]])
		var tail: float = BATTLE.kill_tail(s)
		_check(is_equal_approx(tail, 0.80 if faction == "chorus" else 0.35) and not row["slowed"] and absf(row["tail"] - tail) < 0.03 and row["released"],
			"%s: no slow motion, then %.2f s on the wreck and the board again" % [s.id, row["tail"]])
	await _drop(b)


# The other side of the rule: a cruiser keeps its beat, and the hold covers it. Reduce motion has neither.
func _big_beat() -> void:
	var b := _stage()
	var s = _ship(b, "big", "hullbreakers", "Cruiser", 0.74)
	var row: Dictionary = await _kill(b, s)
	var tail: float = BATTLE.kill_tail(s) + float(b.gfx.DEATH_SLOW_S)
	_check(is_equal_approx(BATTLE.kill_tail(s), 0.60) and row["armed"] and row["slow_core"] and row["slowed"] and absf(row["tail"] - tail) < 0.03 and row["released"],
		"a cruiser still slows time, and its hold covers the beat (%.2f s)" % row["tail"])
	b.reduce_motion = true
	s = _ship(b, "calm", "hullbreakers", "Cruiser", 0.74)
	row = await _kill(b, s)
	_check(not row["slowed"] and absf(row["tail"] - BATTLE.kill_tail(s)) < 0.03 and row["released"], "reduce motion takes the beat out of both (%.2f s)" % row["tail"])
	await _drop(b)


# Every way a small hull goes ends its wait. A burnt-out hulk and a wing never start one.
func _small_causes() -> void:
	var b := _stage()
	var fx: Node = b.gfx
	fx.kill_slowmo = true
	var ships := {}
	for faction: String in FACTIONS:
		for cause: String in ["blast", "cut", "big", "ram", "tidal", "melt", "flay"]:
			var id := "%s %s" % [faction, cause]
			ships[id] = _ship(b, id, faction, "Frigate", 0.5, Vector3(ships.size() * 40.0, 0, 0))
			await _cut_ready(b, ships[id])
	var hulk = _ship(b, "hulk", "sunward", "Frigate", 0.5, Vector3(0, 0, 60))
	var wing = _ship(b, "wing", "sunward", "Squadron", 0.34, Vector3(0, 0, 90))
	var unarmed: Array[String] = []
	for id: String in ships:
		fx.death(id, id.get_slice(" ", 1))
		if not ships[id].death_core_pending or ships[id].slow_core:
			unarmed.append(id)
	fx.death("hulk", "dark")
	fx.death("wing", "blast")
	_check(unarmed.is_empty() and not hulk.death_core_pending and not wing.death_core_pending,
		"all %d small deaths wait on their break, a dark hulk and a wing do not %s" % [ships.size(), str(unarmed)])
	var slowed := false
	for i in 120:
		fx.step(DT)
		slowed = slowed or fx._death_slow_left > 0.0
		if i % 10 == 0:
			await process_frame
	var stuck: Array = ships.keys().filter(func(id: String) -> bool: return ships[id].death_core_pending or fx.death_core_at(id) > fx.now)
	_check(stuck.is_empty() and not slowed, "every one of them has broken within 2 s, with no slow motion %s" % str(stuck))
	await _drop(b)


# ---------------------------------------------------------------- 3. the killing shot's cut becomes the kill cut

func _handoffs() -> void:
	var stages := {}
	var boards := {}
	for way: String in ["follow", "hurried", "K", "cold", "manual", "off"]:
		var b := _stage()
		stages[way] = b
		var mark = _ship(b, "mark", "glasswrights", "Destroyer", 0.58, Vector3(30, 0, 0))
		_ship(b, "gun", "meridian", "Cruiser", 0.78, Vector3(-30, 0, 0), 20.0)
		b.VU["gun"]["side"] = "player"
		await _cut_ready(b, mark)
		b.gfx.cuts_ready = way != "cold"
		b.cam.focus(Vector3(5, 0, 5))
		b.cam.snap()
		boards[way] = b.cam.cut_pose()
		b.recording_cue.connect(_leave_shot.bind(b, way), CONNECT_DEFERRED)
		b.play({"view": {"round": 1, "units": []}, "events": [
			{"t": "fire", "unit": "gun", "target": "mark", "kind": "lance", "weapon_id": "lance", "weapon": null, "shots": [true], "quad": 0, "name": "Lance"},
			{"t": "hit", "unit": "gun", "target": "mark", "shield": 0.0, "hull": 40.0, "section": "mid", "crit": false, "killed": true},
			{"t": "death", "unit": "mark", "by": "gun", "weapon": "lance", "cause": "cut"}]})
	var limit := Time.get_ticks_msec() + 40000
	var prev := Time.get_ticks_usec()
	while stages.values().any(func(b: Stage) -> bool: return not b.played) and Time.get_ticks_msec() < limit:
		await process_frame
		var now := Time.get_ticks_usec()
		for b: Stage in stages.values():
			b.step(minf((now - prev) / 1000000.0, 0.05))
		prev = now
	for way: String in stages:
		var b: Stage = stages[way]
		var returns: Array[Dictionary] = b.cam.returns
		var home: bool = returns.all(func(pose: Dictionary) -> bool: return pose == boards[way])
		var seen := "%s, back %d times, waits %s" % [str(b.cues), returns.size(), str(b.waits)]
		_check(b.played and b.cine_saved.is_empty() and b.kill_hold_until < 0.0 and home and b.cam_director.chain_active == false,
			"%s: the batch ends with the camera free, and any way back was to the board's own view" % way)
		match way:
			"follow", "hurried":
				_check(b.cues == ["cut_start lance", "cut_end", "cut_start kill", "cut_end"] and returns.size() == 1 and not b.waits.has(900.0),
					"%s: the killing shot goes straight to the kill cut (%s)" % [way, seen])
				if way == "follow":
					_check(b.broke_first, "follow: the one return to the board comes after the ship has broken")
			"K":
				_check(b.cues == ["cut_start lance", "cut_end", "cut_start kill", "cut_end"] and returns.size() == 2 and b._skipped_camera_kinds.has("lance"),
					"K: the skipped shot gives the board back, and the kill still gets its own cut (%s)" % seen)
			"cold":
				_check(b.cues == ["cut_start lance", "cut_end"] and returns.size() == 1 and b.waits.has(900.0) and b.kill_cut_skipped_cold == 1,
					"cold: with no cut to break on, the shot keeps its tail and lets go, and the kill plays on the board (%s)" % seen)
			"manual":
				_check(b.cues == ["cut_start lance", "cut_end"] and returns.is_empty(),
					"manual: once the player moves the camera nothing takes it back (%s)" % seen)
			"off":
				_check(b.cues == ["cut_start lance", "cut_end"] and returns.size() == 1 and b.waits.has(900.0),
					"off: cut-ins turned off during the shot end with the shot (%s)" % seen)
		await _drop(b)
	# A kill cut refused after the shot has already handed over: the shot's cut goes at once, not when the batch ends.
	var b := _stage()
	_ship(b, "mark", "glasswrights", "Cruiser", 0.74)
	var board: Dictionary = b.cam.cut_pose()
	b._cine_frame("mark", "mark", "lance")
	b.gfx.cuts_ready = false
	_check(not b._open_kill_cut({"unit": "mark"}) and b.cine_saved.is_empty() and b.cam.returns == [board], "a refused kill cut lets the shot's cut go")
	await _drop(b)


# What the player does while the killing shot flies.
func _leave_shot(kind: String, _text: String, b: Stage, way: String) -> void:
	if kind != "cut_start" or b.gfx.ship("mark").dead:
		return
	match way:
		"K":
			b._skip_current_camera_kind()
		"manual":
			b._on_manual_camera()
		"off":
			b.cine = "off"
		"hurried":
			b.skip = true
			b.gfx.hurry_death()


# ---------------------------------------------------------------- 4. the last kill of a real battle

func _last_kill(enabled: bool) -> void:
	var b = SCENE.instantiate()
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 1875, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.cine = "key"
	b.kill_cam = enabled
	var r = b.api.R
	var gunner: Dictionary = r.alive("player")[1]
	var last: Dictionary = {}
	for ship: Dictionary in r.alive("enemy"):
		if last.is_empty() and str(ship["cls"]) in ["Frigate", "Destroyer"]:
			last = ship
		else:
			ship.merge({"dead": true, "hp": 0}, true)
	_check(not last.is_empty(), "the battle has an enemy escort to lose")
	if last.is_empty():
		quit(1)
		return
	gunner.merge({"q": 2, "r": 6, "facing": 0, "crit": -100}, true)
	last.merge({"q": 5, "r": 6, "facing": 3, "hp": 1, "ev": 0, "armor": 0, "shMax": 0, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	r.B["terrain"].clear()
	var gun: Dictionary = r.mkWeapon("lance", "F", {})
	gun.merge({"r": 5, "opt": 3, "acc": 100, "dmg": 24, "shots": 1, "fired": false, "cdLeft": 0, "off": 0}, true)
	gunner["weapons"] = [gun]
	b._sync(b.api.view())
	b._refresh_ui()
	b.api.take_events()
	var before: String = b.hud._last["set_top"][1]
	r.rng.rnd_seed(7919)
	_check(r.fireWeapon(gunner, 0, last) and last["dead"], "the rules' shot kills the last enemy")
	r.checkEnd()
	b.api._finish()
	b.batches.append({"events": b.api.take_events(), "view": b.api.view()})
	b._runner()
	var words: Array[String] = []
	var early := 0
	var held := 0
	var with_banner := ""
	var limit := Time.get_ticks_msec() + 60000
	while not is_instance_valid(b.hud.endcard) and Time.get_ticks_msec() < limit:
		if with_banner == "" and b.hud.banner_lbl.text != "VICTORY":
			b._refresh_ui()   # a click, a key or a hover can ask for this at any moment
			held += int(b._kill_cut_holding())
			early += int(b.hud._last["set_top"][1] == "Battle over")
		var word: String = b.hud._last["set_top"][1]
		if words.is_empty() or words.back() != word:
			words.append(word)
		if with_banner == "" and b.hud.banner_lbl.text == "VICTORY":
			with_banner = word
		await process_frame
	_check(b.api.phase == "over" and (held > 0 if enabled else held == 0) and early == 0,
		"the rules are over at the shot, and the top bar waits for the breakup (Death camera %s, %d frames held, %d early)" % [enabled, held, early])
	_check(words == [before, "Battle over"] and with_banner == "Battle over" and b.ended,
		"the bar keeps \"%s\" to the end and changes with the Victory banner %s" % [before, str(words)])
	b._gen += 1
	b.queue_free()
	await process_frame
