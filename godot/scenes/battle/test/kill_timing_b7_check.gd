extends SceneTree
# Issue 4765 (BURN7-LOCK-1, Q1 slice 4): how long a kill is watched, how short the waits around it are, and what the battle
# tells the sound layer. The real battle.gd, effects, camera rig and death observer, with the sound silent and noted.
#   SWEEP   a killing shot for every faction, class, flagship or not, Reduce Motion, hurry and a wreck with no cut yet: one way
#           back to the board, the hold ends by itself, and it lasts what the ship is worth plus the slow beat when one plays
#   SHOTS   a shot's cut stays 520 ms on a target that lives and 900 ms on a kill whose wreck is not cut yet
#   RAMS    a ram that kills either ship hands over after 80 ms, one that both survive after 500 ms, and it is heard once, by
#           the struck ship's class and the share of the struck hull
#   NOVA    a nova's hits follow 60 ms after its shell, and every other ability keeps 300 ms
#   SHIELD  a hit passes the pool that is left, never its damage, and a break passes the class of the ship that lost it
#   DEBRIS  fire, tides, burns and shredding are heard in the voice of the ship they are on, for all six factions
#   ACCENT  the score lifts once per capital: on the core of a staged death, at the start of a dark hulk
#   SKIP    in the live battle one key or click ends the long boss hold, early or late, and gives no order
# Wanted figures are written out here, never read from battle.gd. The clocks run fast: every wait is compared as it was asked for.
# Run: godot --headless --path godot --script res://scenes/battle/test/kill_timing_b7_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const SCENE := preload("res://scenes/battle/battle.tscn")
const DEATH := preload("res://fx/fx_death.gd")
const SV := preload("res://render/ship_view.gd")

const SECTIONS := ["SWEEP", "SHOTS", "RAMS", "NOVA", "SHIELD", "DEBRIS", "ACCENT", "SKIP"]
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const SHEDS := ["glasswrights", "eclipse", "chorus"]   # no metal plates to patter
# class -> [drawn size, seconds on the wreck, the same for the Chorus]
const CLASSES := {"Frigate": [0.5, 0.35, 0.80], "Destroyer": [0.6, 0.35, 0.80], "Cruiser": [0.76, 0.60, 0.60], "Battleship": [1.0, 2.5, 2.5]}
const FLAGSHIP_S := 3.2
const HURRIED_S := 1.6
const CASES := 6 * 4 * 2 * 2 * 2 * 2
const FAST := 6.0        # how much faster than real time the clocks run
const STEP := 1.0 / 30.0 # the longest single effects step

var fails := 0
var finished: Array = []
var pace := {}


class StageFx extends "res://fx/fx.gd":
	var cuts_ready := true

	func kill_cut_ready(id: String) -> bool:
		return cuts_ready and super(id)


class Rig extends "res://render/camera_rig.gd":
	var returns := 0

	func return_from_cut(pose: Dictionary) -> void:
		returns += 1
		super(pose)


# The real sound node, silent, noting what the battle asks of it.
class Ear extends "res://audio/sfx.gd":
	var asked: Array = []   # [cue, options]
	var rams: Array = []    # [pos, band, share]
	var hits: Array = []    # [shield only, left]
	var breaks: Array = []  # [faction, force, left, band]

	func play(cue: String, o := {}) -> void:
		asked.append([cue, o])
		super(cue, o)

	func ram(pos, band := "small", share := 0.0) -> void:
		rams.append([pos, band, share])
		super(pos, band, share)

	func impact(fam: String, target_fac: String, pos, tier: Weight.Severity, sched: Callable, shooter := "", wid := "", shield_only := false,
			left := -1.0) -> void:
		hits.append([shield_only, left])
		super(fam, target_fac, pos, tier, sched, shooter, wid, shield_only, left)

	func shield(pos = null, big := false, fac := "", force := 0.0, left := -1.0, band := "") -> void:
		if big:
			breaks.append([fac, force, left, band])
		super(pos, big, fac, force, left, band)

	func clear() -> void:
		for list: Array in [asked, rams, hits, breaks]:
			list.clear()


# The real battle with a real HUD and no board. Its clocks take the same frame time as the engine's timers.
class Stage extends "res://scenes/battle/battle.gd":
	var event := ""           # what is playing now
	var waits: Array = []     # [event, ms]
	var holds: Array = []     # seconds each kill hold was given
	var ends: Array = []      # how long after its own mark each kill hold let go
	var accents: Array = []   # [kind, effect clock]
	var slowed := false
	var longest := 0.0        # the longest frame
	var hurry := false        # hurry as soon as the shot's cut opens
	var _mark := -1.0

	func _ready() -> void:
		cine = "key"
		kill_cam = true
		V = {"round": 1, "units": []}
		cam = Rig.new()
		add_child(cam)
		hud = HUD.new()
		add_child(hud)
		sfx = Ear.new()
		sfx.silent = true
		add_child(sfx)
		sfx.battle_accent.connect(_music_accent)
		death_audio = DeathAudio.new()
		death_audio.sfx = sfx
		add_child(death_audio)
		gfx = StageFx.new()
		gfx.manual = true
		add_child(gfx)
		gfx.setup({"quality": "low"})
		recording_cue.connect(func(kind: String, text: String) -> void:
			if hurry and kind == "cut_start" and not text.begins_with("kill"):
				skip = true
				gfx.hurry_death())

	func _process(dt: float) -> void:
		# Every signal of this frame has run and the clock has not moved since, so this is the whole hold it was given.
		if kill_hold_until >= 0.0 and kill_hold_until != _mark:
			holds.append(kill_hold_until - game_t)
		_mark = kill_hold_until
		longest = maxf(longest, dt)
		game_t += dt
		while dt > 0.0:
			gfx.step(minf(dt, STEP))
			slowed = slowed or gfx._death_slow_left > 0.0
			dt -= STEP

	func wait(ms: float, skippable_cut := false) -> void:
		waits.append([event, ms])
		await super(ms, skippable_cut)

	func _play_event(e: Dictionary, batch_view := {}, breaking_hit := false) -> void:
		event = str(e["t"])
		await super(e, batch_view, breaking_hit)

	func _play_fire(e: Dictionary, grp: Array) -> void:
		event = "fire"
		await super(e, grp)

	func _kill_let_go(restore_pose := true) -> void:
		ends.append(game_t - kill_hold_until)
		super(restore_pose)

	func _music_accent(kind: String) -> void:
		accents.append([kind, float(gfx.now)])

	func _flash(_p: Vector3, _size: float, _col: Color, _dur := 0.35, _delay := 0.0, _light := true) -> void:
		pass

	func _play_move(_id, _path: Array, _charge: bool, _ram_target := "") -> void:
		pass   # the ships already touch

	func _nova_point(q: int, r: int) -> Vector3:
		return Vector3(q, 0, r)

	func _emit_storm_drain(_unit_id: String, _batch_view := {}) -> void:
		pass

	func _sync(_view: Dictionary) -> void:
		pass

	func clear() -> void:
		for list: Array in [waits, holds, ends, accents]:
			list.clear()
		sfx.clear()
		slowed = false
		cam.returns = 0

	func asked_for(what: String) -> Array:
		return waits.filter(func(w: Array) -> bool: return w[0] == what).map(func(w: Array) -> float: return w[1])


# The live scene, counting the keys and clicks that reach the battle's own orders.
class Live extends "res://scenes/battle/battle.gd":
	var keys := 0
	var clicks := 0

	func _on_key_event(e: InputEventKey) -> void:
		keys += 1
		super(e)

	func _on_click() -> void:
		clicks += 1
		super()


# This check is about time, not pictures. Where the art was never imported, a blank stands in for each missing picture: the game
# asks for one again on every shot, and those failed reads would take most of the run. It is never asked where the art is there.
class Blank extends ResourceFormatLoader:
	func _get_recognized_extensions() -> PackedStringArray:
		return ["ctex"]

	func _handles_type(_type: StringName) -> bool:
		return true

	func _get_resource_type(path: String) -> String:
		return "Texture2D" if _recognize_path(path, &"") else ""

	func _recognize_path(path: String, _type: StringName) -> bool:
		return path.ends_with(".ctex") and not FileAccess.file_exists(path)

	func _load(_path: String, _original: String, _threads: bool, _cache: int) -> Variant:
		return ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8))


func _init() -> void:
	ResourceLoader.add_resource_format_loader(Blank.new(), true)
	GUARD.arm(self, "kill_timing_b7_check", 200.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		fails += 1


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var api := API.new()
	var error := api.load_rules()
	_check(error.is_empty(), "the rules tables load %s" % error)
	pace = api.R.TB.PACE
	Engine.time_scale = FAST
	var t := Time.get_ticks_msec()
	for section: Callable in [_sweep, _shots, _rams, _nova.bind(api.R.TB.ABILITIES), _shield, _debris, _accent, _skip]:
		await section.call()
		print("  %s took %.1f s" % [finished.back() if not finished.is_empty() else "?", (Time.get_ticks_msec() - t) / 1000.0])
		t = Time.get_ticks_msec()
	Engine.time_scale = 1.0
	_check(finished == SECTIONS, "all eight parts ran to their end (%s)" % ", ".join(finished))
	print("KILL TIMING B7 CHECK ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)


func _stage() -> Stage:
	var b := Stage.new()
	b.PACE = pace
	root.add_child(b)
	return b


func _drop(b: Node) -> void:
	b._gen += 1
	b.free()
	await process_frame


func _ship(b: Stage, id: String, faction: String, cls: String, at := Vector3.ZERO, flagship := false) -> Object:
	var size: float = CLASSES[cls][0]
	var length := 12.0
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
		"flagship": flagship, "hp": 10.0, "maxHp": 120.0, "dead": false}
	b.gfx.add_ship(id, sv, {"faction": faction, "cls": cls, "size": size, "flagship": flagship, "meshes": [mesh]})
	return b.gfx.ship(id)


# The wrecks' cuts come back from their workers before the kill, as they do in play.
func _cuts(pairs: Array) -> void:
	for pair: Array in pairs:
		DEATH.precompute(pair[0].gfx, pair[1])
	var limit := Time.get_ticks_msec() + 60000
	for pair: Array in pairs:
		while not DEATH.finish_precompute(pair[0].gfx, pair[1]):
			if Time.get_ticks_msec() > limit:
				_check(false, "the cut of %s comes back from its worker" % str(pair[1].id))
				return
			await process_frame
		pair[0].gfx.finish_death_pieces_now(pair[1], pair[1].get_meta("cut_job", {}))


func _fire(target: String, hull: float, killed := false) -> Array:
	return [{"t": "fire", "unit": "gun", "target": target, "kind": "lance", "weapon_id": "lance", "weapon": null, "shots": [true], "quad": 0, "name": "Lance"},
		{"t": "hit", "unit": "gun", "target": target, "shield": 0.0, "hull": hull, "section": "mid", "crit": false, "killed": killed}]


func _batch(b: Stage, events: Array) -> void:
	await b._play_batch({"view": b.V, "events": events})


# ---------------------------------------------------------------- SWEEP

func _wanted(faction: String, cls: String, flagship: bool) -> float:
	return FLAGSHIP_S if flagship else float(CLASSES[cls][2 if faction == "chorus" else 1])


# One battle for each comfort setting. All eight play at once, one kill after another.
func _sweep() -> void:
	var rows: Array = []
	var done: Array = []
	for calm: bool in [false, true]:
		for hurry: bool in [false, true]:
			for cold: bool in [false, true]:
				_way(calm, hurry, cold, rows, done)
	while done.size() < 8:
		await process_frame
	var seen := {}
	var kinds := {}
	var wrong: Array = []
	for row: Dictionary in rows:
		seen[row.id] = true
		for fault: String in row.faults:
			kinds[fault] = int(kinds.get(fault, 0)) + 1
			wrong.append("%s: %s (%s)" % [row.id, fault, row.seen])
	for line in wrong.slice(0, 12):
		print("  ", line)
	_check(seen.size() == CASES and rows.size() == CASES, "SWEEP: every case played (%d of %d)" % [seen.size(), CASES])
	_check(wrong.is_empty(), "SWEEP: each kill gives the board back once, ends its hold by itself and lasts what the ship is worth (%d wrong %s)" % [wrong.size(), str(kinds)])
	for want: Array in [["sunward Frigate", 0.35], ["meridian Destroyer", 0.35], ["chorus Frigate", 0.80], ["chorus Destroyer", 0.80],
			["eclipse Cruiser", 0.60], ["chorus Cruiser", 0.60], ["glasswrights Battleship", 2.5], ["hullbreakers Cruiser flagship", 3.2], ["chorus Battleship flagship", 3.2]]:
		var row: Array = rows.filter(func(r: Dictionary) -> bool: return r.id == want[0] + " calm")
		_check(row.size() == 1 and absf(float(row[0].tail) - want[1]) < 0.001, "SWEEP: a %s is watched for %.2f s after its core, with no slow beat under Reduce Motion (%s)" % [
			want[0], want[1], str(row.map(func(r: Dictionary) -> float: return r.tail))])
	finished.append("SWEEP")


func _way(calm: bool, hurry: bool, cold: bool, rows: Array, done: Array) -> void:
	var b := _stage()
	b.reduce_motion = calm
	b.gfx.reduce_motion = calm
	b.hurry = hurry
	b.gfx.cuts_ready = not cold
	_ship(b, "gun", "meridian", "Cruiser", Vector3(-30, 0, 0))
	b.VU["gun"]["side"] = "player"
	for faction: String in FACTIONS:
		# one faction's eight marks at a time, so their cuts share the workers
		var marks: Array = []
		for cls: String in CLASSES:
			for flagship: bool in [false, true]:
				var id := "%s %s%s%s%s%s" % [faction, cls, " flagship" if flagship else "", " calm" if calm else "", " hurried" if hurry else "", " cold" if cold else ""]
				marks.append([b, _ship(b, id, faction, cls, Vector3(30, 0, marks.size() * 40.0), flagship), _wanted(faction, cls, flagship)])
		await _cuts(marks)
		for mark: Array in marks:
			rows.append(await _kill(b, mark[1], mark[2], hurry, cold))
			b.gfx.remove_ship(rows.back().id)   # its wreck stays, as in play, until the effects' own limit clears it
	await _drop(b)
	done.append(true)


# One killing shot through the battle's own batch. Returns {id, tail, seen, faults}.
func _kill(b: Stage, s, worth: float, hurry: bool, cold: bool) -> Dictionary:
	var id := str(s.id)
	var big: bool = s.death_big
	b.clear()
	b.cam_director.reset()
	await _batch(b, _fire(id, 40.0, true) + [{"t": "death", "unit": id, "by": "gun", "weapon": "lance", "cause": "blast"}])
	var beat: bool = big and not b.reduce_motion and not hurry and not cold
	var want: float = HURRIED_S * b.user_speed if hurry else worth + (float(b.gfx.DEATH_SLOW_S) if beat else 0.0)
	var tail: float = b.holds.back() if not b.holds.is_empty() else -1.0
	var faults: Array = []
	if b.cam.returns != 1:
		faults.append("%d ways back to the board" % b.cam.returns)
	if b.kill_hold_until != -1.0 or not b.cine_saved.is_empty():
		faults.append("the hold is still up")
	if cold:
		# nothing to watch yet: the shot keeps its cut for 0.9 s and the kill plays on the board
		if not b.holds.is_empty() or b.asked_for("fire").has(520.0) or not b.asked_for("fire").has(900.0):
			faults.append("a cold wreck did not keep the shot's 900 ms")
	else:
		if absf(tail - want) > 0.001:
			faults.append("wrong tail")
		if b.ends.size() != 1 or absf(float(b.ends[0])) > b.longest + 0.001:
			faults.append("the hold did not end on its mark")
		if b.slowed != beat:
			faults.append("the slow beat")
	while b.gfx._death_slow_left > 0.0:
		await process_frame   # the beat ends before the next kill
	return {"id": id, "tail": tail, "faults": faults, "seen": "wanted %.2f, holds %s, ends %s, waits %s" % [want, str(b.holds), str(b.ends), str(b.waits)]}


# ---------------------------------------------------------------- SHOTS

func _shots() -> void:
	var b := _stage()
	_ship(b, "gun", "meridian", "Cruiser", Vector3(-30, 0, 0))
	_ship(b, "mark", "glasswrights", "Destroyer", Vector3(30, 0, 0))
	b.VU["gun"]["side"] = "player"
	await _batch(b, _fire("mark", 4.0))
	_check(b.asked_for("fire") == [320.0, 80.0, 520.0] and b.cam.returns == 1, "SHOTS: the cut stays 520 ms on a target that lives (%s)" % str(b.asked_for("fire")))
	b.clear()
	b.cam_director.reset()
	b.gfx.cuts_ready = false
	await _batch(b, _fire("mark", 40.0, true) + [{"t": "death", "unit": "mark", "by": "gun", "weapon": "lance", "cause": "cut"}])
	_check(b.asked_for("fire") == [320.0, 80.0, 900.0] and b.cam.returns == 1 and b.kill_cut_skipped_cold == 1,
		"SHOTS: a killing shot keeps 900 ms while its wreck has no cut (%s)" % str(b.asked_for("fire")))
	await _drop(b)
	finished.append("SHOTS")


# ---------------------------------------------------------------- RAMS

func _rams() -> void:
	var b := _stage()
	b.cine = "off"
	# [what happens, who dies in the batch, the wait]
	for row: Array in [["both live", [], 500.0], ["the target dies", ["mark"], 80.0], ["the rammer dies", ["ram"], 80.0], ["both die", ["mark", "ram"], 80.0],
			["only a ship beside them dies", ["near"], 500.0]]:
		_ship(b, "ram", "hullbreakers", "Battleship", Vector3(-6, 0, 0))
		_ship(b, "mark", "meridian", "Destroyer", Vector3(6, 0, 0))
		_ship(b, "near", "meridian", "Destroyer", Vector3(6, 0, 60))
		b.clear()
		var events: Array = [_ram(30)]
		for id: String in row[1]:
			events.append({"t": "death", "unit": id, "by": "ram", "cause": "big"})
		await _batch(b, events)
		_check(b.asked_for("ram") == [row[2]] and b.sfx.rams.size() == 1, "RAMS: when %s the ram waits %d ms (%s) and is heard once" % [row[0], int(row[2]), str(b.asked_for("ram"))])
	# [struck class, its full hull, damage, the band and share the sound is told, the level it asks for]
	for row: Array in [["Destroyer", 120.0, 30, "small", 0.25, 0.9], ["Cruiser", 200.0, 20, "cruiser", 0.10, 0.84], ["Battleship", 300.0, 240, "capital", 0.80, 1.0],
			["Cruiser", 0.0, 30, "cruiser", 0.0, 0.8], ["Cruiser", null, 30, "cruiser", 0.0, 0.8]]:
		_ship(b, "ram", "hullbreakers", "Frigate", Vector3(-6, 0, 0))   # never the class of the ship it strikes
		_ship(b, "mark", "meridian", row[0], Vector3(6, 0, 0))
		if row[1] == null:
			b.VU["mark"].erase("maxHp")
		else:
			b.VU["mark"]["maxHp"] = row[1]
		b.clear()
		await _batch(b, [_ram(row[2])])
		var told: Array = b.sfx.rams
		var cues: Array = b.sfx.asked.filter(func(a: Array) -> bool: return a[0] == "evt_ram_impact")
		_check(told.size() == 1 and told[0][0].is_equal_approx(Vector3(6, 0, 0)) and told[0][1] == row[3] and is_equal_approx(told[0][2], row[4])
			and cues.size() == 1 and is_equal_approx(cues[0][1]["gain"], row[5]),
			"RAMS: %s damage to a %s of %s hull is told as %s, %.2f of the hull, at %.2f (%s)" % [row[2], row[0], str(row[1]), row[3], row[4], row[5], str(told)])
	await _drop(b)
	finished.append("RAMS")


func _ram(dmg: int) -> Dictionary:
	return {"t": "ram", "unit": "ram", "target": "mark", "path": [], "dmg": dmg, "recoil": 4, "soak": 0, "section": "mid"}


# ---------------------------------------------------------------- NOVA

func _nova(abilities: Dictionary) -> void:
	var b := _stage()
	b.TBL = {"ABILITIES": abilities}
	_ship(b, "mark", "sunward", "Battleship")
	await b._play_event({"t": "ability", "unit": "mark", "ab": "nova", "hex": {"q": 30, "r": 0}})
	_check(b.asked_for("ability") == [60.0], "NOVA: its hits follow 60 ms after the shell (%s)" % str(b.asked_for("ability")))
	var wrong: Array = []
	# a blink and a fold play as their own moves
	var others: Array = abilities.keys().filter(func(ab: String) -> bool: return ab not in ["nova", "blink", "phase"])
	for ab: String in others:
		b.clear()
		await b._play_event({"t": "ability", "unit": "mark", "ab": ab, "hex": null})
		if b.asked_for("ability") != [300.0]:
			wrong.append([ab, b.asked_for("ability")])
	_check(others.has("surge") and others.has("overburn") and wrong.is_empty(), "NOVA: Surge, Overburn and the other %d abilities keep 300 ms (%s)" % [others.size() - 2, str(wrong)])
	await _drop(b)
	finished.append("NOVA")


# ---------------------------------------------------------------- SHIELD

func _shield() -> void:
	var b := _stage()
	b.cine = "off"
	_ship(b, "gun", "meridian", "Frigate", Vector3(-30, 0, 0))
	for cls: String in CLASSES:
		var band: String = {"Cruiser": "cruiser", "Battleship": "capital"}.get(cls, "small")
		var id := "mark " + cls
		_ship(b, id, "sunward", cls, Vector3(30, 0, 0))
		b.VU[id].merge({"shMax": 100.0, "shp": 100.0})
		b.clear()
		# four hits of 12 points each: the pool after each, and one the event leaves out
		var events: Array = [{"t": "fire", "unit": "gun", "target": id, "kind": "battery", "weapon_id": "battery", "weapon": null, "shots": [true, true, true, true], "quad": 0, "name": "Battery"}]
		for left: float in [0.66, -1.0, 0.33, 0.0]:
			var hit := {"t": "hit", "unit": "gun", "target": id, "quad": 0, "section": "mid", "shield": 12.0, "hull": 0.0, "crit": false}
			if left >= 0.0:
				hit["shieldFraction"] = left
			events.append(hit)
		events.append({"t": "shield_down", "unit": id, "quad": 0})
		await _hits(b, events)
		var lefts: Array = b.sfx.hits.map(func(h: Array) -> float: return h[1])
		_check(lefts == [0.66, -1.0, 0.33] and b.sfx.hits.all(func(h: Array) -> bool: return h[0]),
			"SHIELD: three non-breaking hits on a %s pass the pool left, or -1 when it is not known, while the breaking hit emits only shield_break (%s)" % [cls, str(lefts)])
		_check(b.sfx.breaks.size() == 1 and b.sfx.breaks[0][0] == "sunward" and b.sfx.breaks[0][1] > 0.0 and b.sfx.breaks[0][2] == -1.0 and b.sfx.breaks[0][3] == band,
			"SHIELD: the break in that volley is heard once, as a %s's (%s)" % [band, str(b.sfx.breaks)])
		b.clear()
		await b._play_event({"t": "shield_down", "unit": id, "quad": 0})
		_check(b.sfx.breaks == [["sunward", 0.0, -1.0, band]], "SHIELD: so is one with no volley, with no weapon behind it (%s)" % str(b.sfx.breaks))
	await _drop(b)
	finished.append("SHIELD")


# A volley, until its last hit has landed.
func _hits(b: Stage, events: Array) -> void:
	await b._play_fire(events[0], events.slice(1))
	var limit := Time.get_ticks_msec() + 5000
	while (b.sfx.hits.size() < 3 or b.sfx.breaks.size() < 1) and Time.get_ticks_msec() < limit:
		await process_frame


# ---------------------------------------------------------------- DEBRIS

func _debris() -> void:
	var b := _stage()
	b.cine = "off"
	# [event, the field that names its kind, kind, cue ("" for debris), level, rate]
	var rows := [["tick", "kind", "fire", "burn_tick", 0.3, 1.0], ["tick", "kind", "tidal", "burn_tick", 0.3, 0.75], ["tick", "kind", "acid", "acid_sizzle", 0.5, 1.0],
		["tick", "kind", "storm", "hit_ion", 0.45, 1.0], ["burning", "", "", "burn_tick", 0.3, 1.0], ["status_apply", "kind", "fire", "boom_s", 0.3, 1.0],
		["status_apply", "kind", "pyre", "boom_s", 0.3, 1.0], ["status_apply", "kind", "shred", "", 0.5, 1.0], ["status_apply", "kind", "acid", "acid_sizzle", 0.75, 1.0],
		["status_apply", "kind", "ion", "hit_ion", 0.45, 1.0], ["status_apply", "kind", "marked", "ui_select", 0.7, 1.0],
		["self_burn", "source", "coolant", "boom_s", 0.45, 1.0], ["self_burn", "source", "burn_stays", "acid_sizzle", 0.70, 1.0]]
	for faction: String in FACTIONS + [""]:
		var id := "mark " + faction
		_ship(b, id, faction if faction != "" else "sunward", "Cruiser")
		b.VU[id]["fac"] = faction
		var wrong: Array = []
		for row: Array in rows:
			var e := {"t": row[0], "unit": id, "hull": 0.0}
			if row[1] != "":
				e[row[1]] = row[2]
			var cue: String = row[3] if row[3] != "" else ("hit_debris_settle" if faction in SHEDS else "patter_hull")
			var voice: String = faction if cue in ["boom_s", "hit_debris_settle"] else ""
			b.clear()
			b._reset_batch_callouts()
			await b._play_event(e)
			var got: Array = b.sfx.asked.map(func(a: Array) -> Array: return [a[0], a[1].get("variant", ""), a[1]["gain"], a[1]["rate"], a[1].get("pos")])
			if got != [[cue, voice, row[4], row[5], b._pos(id)]]:
				wrong.append([row[0], row[2], got])
		var debris := "hit_debris_settle" if faction in SHEDS else "patter_hull"
		_check(wrong.is_empty(), "DEBRIS: all %d sounds of a burning, shredded %s ship are its own, and it sheds %s (%s)" % [rows.size(), faction if faction != "" else "nameless", debris, str(wrong)])
	# a blast still speaks for the fleet that threw it
	b.clear()
	b._event_sfx({"t": "aoe_blast", "kind": "ram_splash", "faction": "hullbreakers", "unit": "mark chorus"}, Vector3.ZERO)
	_check(b.sfx.asked.size() == 1 and b.sfx.asked[0][0] == "boom_s" and b.sfx.asked[0][1].get("variant") == "hullbreakers", "DEBRIS: an area blast keeps the voice of the fleet that threw it (%s)" % str(b.sfx.asked))
	await _drop(b)
	finished.append("DEBRIS")


# ---------------------------------------------------------------- ACCENT

func _accent() -> void:
	var b := _stage()
	b.cine = "off"
	# [faction, class, flagship, cause, where the one lift lands]
	for row: Array in [["eclipse", "Battleship", false, "blast", "core"], ["meridian", "Cruiser", true, "cut", "core"], ["chorus", "Battleship", false, "dark", "core"],
			["eclipse", "Battleship", false, "dark", "start"], ["hullbreakers", "Cruiser", true, "hulk", "start"], ["meridian", "Cruiser", false, "blast", "none"]]:
		var id := "%s %s" % [row[0], row[3]]
		var s = _ship(b, id, row[0], row[1], Vector3.ZERO, row[2])
		await _cuts([[b, s]])
		b.clear()
		var born: float = b.gfx.now
		b._start_death({"unit": id, "cause": row[3]}, {}, true)
		var at_start: int = b.accents.size()
		var core: float = b.gfx.death_core_at(id)
		var tl = s.get_meta("death_timeline", null)
		while b.gfx.now < born + 3.5:
			await process_frame
			core = maxf(core, b.gfx.death_core_at(id))
		var got: String = "%d at the start, %s, core %.2f" % [at_start, str(b.accents.map(func(a: Array) -> String: return "%s %.2f" % [a[0], a[1]])), core]
		var once: bool = b.accents.size() == 1 and b.accents[0][0] == "capital_death"
		match row[4]:
			"core":
				_check(once and at_start == 0 and tl != null and b.accents[0][1] >= core - 0.05 and b.accents[0][1] <= core + 0.05 + b.longest,
					"ACCENT: a staged %s %s (%s) lifts the score once, on its core (%s)" % [row[0], row[1], row[3], got])
			"start":
				_check(once and at_start == 1 and bool(s.get_meta("death_hulk", false)), "ACCENT: a dark %s %s has no core and lifts the score once, at its start (%s)" % [row[0], row[1], got])
			_:
				_check(b.accents.is_empty(), "ACCENT: a plain %s leaves the score alone (%s)" % [row[1], got])
		b.gfx.remove_ship(id)
	await _drop(b)
	finished.append("ACCENT")


# ---------------------------------------------------------------- SKIP

# The rules kill three ships, each drawn as a flagship, while the rest of the enemy fights on. After each the turn is yours
# again, so a press that fell through would give an order.
func _skip() -> void:
	var b = SCENE.instantiate()
	b.set_script(Live)
	b.external = true
	b.args.merge({"scenario": "s26", "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.cine = "key"
	b.kill_cam = true
	b.follow = false
	var r = b.api.R
	r.B["terrain"].clear()
	r.B["hunterNoRout"] = true   # the enemy fights to its last hull
	var foes: Array = r.alive("enemy").filter(func(u: Dictionary) -> bool: return not r.jt(u.get("isSq")))
	_check(foes.size() >= 4, "SKIP: the battle has three ships to lose and one to click (%d)" % foes.size())
	if foes.size() >= 4:
		# [the press, seconds of the hold still to run]
		await _boss_press(b, foes[0], foes[3], "click", 2.9)
		await _boss_press(b, foes[1], foes[3], "click", 0.4)
		await _boss_press(b, foes[2], foes[3], "key", 0.4)
		finished.append("SKIP")
	b._gen += 1
	b.queue_free()
	await process_frame


func _boss_press(b, foe: Dictionary, bystander: Dictionary, how: String, left: float) -> void:
	var r = b.api.R
	var id := str(foe["id"])
	var gunner: Dictionary = r.alive("player")[1]
	gunner.merge({"q": 2, "r": 6, "facing": 0, "crit": -100}, true)
	foe.merge({"q": 5, "r": 6, "facing": 3, "hp": 1, "ev": 0, "armor": 0, "shMax": 0, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	bystander.merge({"q": 9, "r": 3}, true)
	var gun: Dictionary = r.mkWeapon("lance", "F", {})
	gun.merge({"r": 5, "opt": 3, "acc": 100, "dmg": 24, "shots": 1, "fired": false, "cdLeft": 0, "off": 0}, true)
	gunner["weapons"] = [gun]
	b._sync(b.api.view())
	b._refresh_ui()
	b.api.take_events()
	var at: Vector2 = b.cam.unproject_position(b._pos(str(bystander["id"])))   # where the bystander is once the board is back
	var s = b.gfx.ship(id)
	s.flagship = true
	s.death_big = true
	s.death_tier = "cruiser"
	await _cuts([[b, s]])
	r.rng.rnd_seed(7919)
	_check(r.fireWeapon(gunner, 0, foe) and foe["dead"] and b.api.phase == "player", "SKIP: the rules' shot kills %s and the fight goes on" % id)
	b.cam_director.reset()
	b.batches.append({"events": b.api.take_events(), "view": b.api.view()})
	b._runner()
	var whole: float = FLAGSHIP_S + float(b.gfx.DEATH_SLOW_S)
	var tag := "SKIP: a %s with %.1f s of the %.1f s boss hold left" % [how, left, whole]
	var longest := 0.0
	var core_wait := -1.0
	var limit := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < limit:
		await process_frame
		var rest: float = b.kill_hold_until - b.game_t
		if s.death_core_pending or not s.dead or b.kill_hold_until in [-1.0, core_wait]:
			# Until the frame after the core this mark is only the longest wait for it. The first flash also loads for a while,
			# so the clock runs true here and cannot eat the hold.
			core_wait = b.kill_hold_until
			Engine.time_scale = 1.0 if s.dead else FAST
			continue
		longest = maxf(longest, rest)
		Engine.time_scale = 1.0 if rest < left + 0.8 else FAST   # slow enough to press on the mark
		if rest <= left:
			break
	var held: bool = b.kill_hold_until >= 0.0 and not b.cine_saved.is_empty() and b.busy
	_check(held and absf(longest - whole) < 0.35, "%s: the camera is still on the wreck, in a hold of %.2f s" % [tag, longest])
	b.keys = 0
	b.clicks = 0
	_press(how, at, true)
	_check(b.kill_hold_until == -1.0 and b.cine_saved.is_empty(), "%s: that one press ends it" % tag)
	Engine.time_scale = FAST
	limit = Time.get_ticks_msec() + 30000
	while (b.busy or not b._can_act() or b.cam._cut_return_elapsed < b.cam.CUT_RETURN_S) and Time.get_ticks_msec() < limit:
		await process_frame
	# the button comes back up once the turn is yours again
	var before := _orders(b)
	_press(how, at, false)
	await process_frame
	await process_frame
	_check(b._can_act() and not b._board_press and b.keys == 0 and b.clicks == 0 and _orders(b) == before,
		"%s: it gives no order (%d keys and %d clicks reached the battle)" % [tag, b.keys, b.clicks])
	# the same press on the same battle is an order when no hold is up
	at = b.cam.unproject_position(b._pos(str(bystander["id"])))
	_check(not b.hud.over_ui(at) and root.get_visible_rect().has_point(at), "SKIP: the ship to click is on the open board (%s)" % str(at))
	_press(how, at, true)
	_press(how, at, false)
	await process_frame
	await process_frame
	_check(b.keys + b.clicks == 1 and _orders(b) != before, "SKIP: the same %s with no hold up reaches the battle (%d, %d)" % [how, b.keys, b.clicks])
	b._cancel("check")
	b._refresh_ui()


# What a stray press could have changed.
func _orders(b) -> String:
	return str([b.sel, b.target, b.plan, b.inspect, b.mode, b.armed, b._pinned_uid, b.skip, b.api.version, b._threat_inputs.size()])


func _press(how: String, at: Vector2, down: bool) -> void:
	var e: InputEvent
	if how == "key":
		e = InputEventKey.new()
		e.keycode = KEY_E
	else:
		e = InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
	e.pressed = down
	root.push_input(e)
