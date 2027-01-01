extends SceneTree
# Issue 4748 (Burn 7, Q1 slice 1), headless, on box stand-ins: the view kicks on the hit, not after it, and big things kick more.
#   punch     the zoom punch runs in real time, so it peaks inside its own hit-stop. One booked ahead still waits for its moment
#   heavy     six heavy shells in 0.25 s give one stop and one 0.24 jolt
#   guns      every battery, gauss and lance in the rules, fired for real: only the heavy battery and the null cannon jolt
#   lance     a heavy lance shakes 0.18 and never stops the clock (Ryan's pick 1A)
#   crit      a crit's own beat shakes 0.22 on every kind of hull
#   shield    a break kicks by the hull's weight, and the field is heard closing unless the ship died first
#   section   a lost hull third shakes 0.28 and is heard
#   kills     frigate, destroyer, cruiser, capital and flagship kick harder in that order. Small ones never stop the clock (R73)
# Reduce Motion takes every one of these down to no movement and keeps the stop. Reduce Flashing halves them.
# The amounts are written out here on purpose: a check that read them from the game's own tables could not see a wrong one.
# Run: godot --headless --path godot --script res://fx/test/hit_weight_b7_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const DT := 1.0 / 60.0
const SECTIONS := 10
# Every gun of these kinds in the rules tables: [kind, the shakes at its contact, whether it stops the clock]
const GUNS := {
	"autocannon": ["battery", [0.04], false], "scatter": ["battery", [0.04], false], "battery": ["battery", [0.08], true],
	"hbattery": ["battery", [0.08, 0.24], true], "turret": ["battery", [0.06], false], "laser": ["battery", [0.06], false],
	"turbo": ["battery", [0.06], false], "hturbo": ["battery", [0.06], false], "shard": ["battery", [0.06], false],
	"gauss": ["gauss", [0.12, 0.24], true], "nlance": ["gauss", [0.18], false], "lance": ["lance", [0.18], false],
	"ion": ["lance", [0.18], false], "pulsar": ["lance", [0.18], false], "doom": ["lance", [0.18], false],
}

var failures := 0
var finished := 0


class Host extends Node3D:
	var sfx: Node


class Sound extends Node:
	var fx
	var plays: Array = []
	func play(cue: String, opts := {}) -> void:
		plays.append([fx.now, cue, opts])
	func mix_duck(_db: float, _seconds: float) -> void:
		pass


# The real effects layer, with every stop, punch, shake and sound it is asked for written down.
class RecFX extends "res://fx/fx.gd":
	var stops: Array = []
	var punches: Array = []
	var shakes: Array = []
	var ear: Sound
	func hit_pause(t: float, frames: int) -> void:
		stops.append([t, frames])
		super(t, frames)
	func punch(t: float, amount: float, pos := Vector3.INF) -> void:
		punches.append([t, amount])
		super(t, amount, pos)
	func shake(t: float, amount: float, pos: Vector3) -> void:
		shakes.append([t, amount])
		super(t, amount, pos)


func _init() -> void:
	GUARD.arm(self, "hit_weight_b7_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("ok   " if ok else "FAIL ") + message)
	if not ok: failures += 1


func _run() -> void:
	for section: Callable in [_punch, _booked, _heavy, _guns, _lance, _crit, _shield, _closing, _section]:
		section.call()
	await _kills()
	FX.clear_static()
	await process_frame
	_check(finished == SECTIONS, "all %d parts ran to their end (%d)" % [SECTIONS, finished])
	print("HIT_WEIGHT_B7 " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- the stage

func _open(mode := "", camera: Camera3D = null) -> RecFX:
	var host := Host.new()
	root.add_child(host)
	var fx := RecFX.new()
	host.add_child(fx)
	fx.ear = Sound.new()
	fx.ear.fx = fx
	host.add_child(fx.ear)
	host.sfx = fx.ear
	fx.manual = true
	fx.setup({"quality": "low", "camera": camera, "reduce_flashing": mode == "calm", "director": false, "seed": 4748})
	fx.reduce_motion = mode == "still"
	return fx


func _close(fx: RecFX) -> void:
	var host := fx.get_parent()
	fx.release()
	host.free()


func _ship(fx: RecFX, faction: String, cls := "Cruiser", size := 0.9, shielded := false, flagship := false,
		id := "T", place := Vector3.ZERO):
	var body := Node3D.new()
	fx.get_parent().add_child(body)
	body.position = place
	var box := BoxMesh.new()
	box.size = Vector3(16, 4, 5)
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var hull := MeshInstance3D.new()
	hull.mesh = mesh
	body.add_child(hull)
	fx.add_ship(id, body, {"faction": faction, "cls": cls, "size": size, "meshes": [hull], "shielded": shielded, "flagship": flagship})
	return fx.ship(id)


# The living hull recipe is opt-in (fx_layers.gd), and its hits take their own way through _impact_at. A row that wants it
# switches it on, and checks that the ship really has it.
func _living(on: bool) -> void:
	if on: OS.set_environment("VS_LAYER_SPLIT", "all,scorch")
	else: OS.unset_environment("VS_LAYER_SPLIT")
	LAYERS.reset()


# One hit on the ship's plating (or its shield) at `at`, as a volley lands it. A volley notes its gun's force first: a shell
# here is a heavy battery's (force 10, weight 2).
func _hit(fx: RecFX, ship, look: String, w: int, at: float, crit := false, on_shield := false) -> void:
	var hd := {"shield": 20 if on_shield else 0, "hull": 0 if on_shield else 20, "section": "mid", "crit": crit}
	var contact: Dictionary = WEAP._target(fx, ship, ship.to_world(ship.hull.core), Vector3(-60, 0, 0), true, hd, 0, 1.0)
	WEAP.note_force(fx, 10.0)
	WEAP._impact(fx, look, w, ship, contact, at, Color.WHITE, Vector3.RIGHT, hd, 1.0, 0.0)


# Steps `seconds` of real time and writes down what the view did. A frame is [real seconds since `at`, effect seconds since `at`,
# the punch, how far the view moved, whether the clock was held]. Everything asked for comes back counted from `at` too.
func _watch(fx: RecFX, at: float, seconds: float, dt := DT) -> Dictionary:
	var frames: Array = []
	var age := -1.0
	for i in ceili(seconds / dt):
		fx.step(dt)
		age = age + dt if age >= 0.0 else fx.now - at
		if age >= 0.0:
			frames.append([age, fx.now - at, fx.punch_now(), fx.shake_offset().length(), fx._speed < 0.1])
	var since := func(rows: Array) -> Array: return rows.map(func(r: Array) -> Array: return [snappedf(float(r[0]) - at, 0.001), r[1]])
	return {"frames": frames, "stops": since.call(fx.stops), "punches": since.call(fx.punches), "shakes": since.call(fx.shakes),
		"plays": fx.ear.plays.map(func(p: Array) -> Array: return [float(p[0]) - at, p[1], p[2]]),
		"zoom": _most(frames, 2), "moved": _most(frames, 3)}


func _most(frames: Array, column: int) -> float:
	return frames.reduce(func(top: float, f: Array) -> float: return maxf(top, f[column]), 0.0)


# Plays one thing on a fresh stage. `act` sets it off and returns the moment it lands.
func _once(act: Callable, seconds := 0.35, mode := "") -> Dictionary:
	var fx := _open(mode)
	var got := _watch(fx, act.call(fx), seconds)
	_close(fx)
	return got


# Plays the same thing with both settings off, then with each on.
func _modes(name: String, act: Callable) -> Dictionary:
	var got := {}
	for mode: String in ["", "calm", "still"]:
		got[mode] = _once(act, 0.35, mode)
	var full: Dictionary = got[""]
	var calm: Dictionary = got["calm"]
	var still: Dictionary = got["still"]
	_check(full.moved > 0.0 and still.zoom == 0.0 and still.moved == 0.0 and still.stops == full.stops,
		"%s: Reduce Motion gives no zoom and no movement, and keeps the stop (%.4f, %.4f)" % [name, still.zoom, still.moved])
	_check(absf(calm.zoom - full.zoom * 0.5) < 1e-5 and absf(calm.moved - full.moved * 0.5) < 1e-5 and calm.stops == full.stops,
		"%s: Reduce Flashing halves the zoom and the shake (%.4f of %.4f, %.4f of %.4f)" % [name, calm.zoom, full.zoom, calm.moved, full.moved])
	return full


# Rows of `rows` with this amount, to a thousandth.
func _of(rows: Array, amount: float) -> Array:
	return rows.filter(func(r: Array) -> bool: return absf(float(r[1]) - amount) < 0.0005)


# ---------------------------------------------------------------- the punch

func _punch() -> void:
	# [look, punch, shake, frames held, frame rates]
	for row: Array in [["torp", 0.012, 0.40, 4, [60.0, 30.0, 144.0]], ["ram", 0.018, 0.55, 6, [60.0]]]:
		for fps: float in row[4]:
			var fx := _open()
			var at: float = fx.now + 0.05
			_hit(fx, _ship(fx, "sunward"), row[0], 3, at)
			var got := _watch(fx, at, 0.72, 1.0 / fps)
			_close(fx)
			var name := "%s at %d fps" % [row[0], fps]
			var held: Array = got.frames.filter(func(f: Array) -> bool: return f[4])
			_check(got.stops == [[0.0, row[3]]] and _of(got.punches, row[1]).size() == 1 and _of(got.shakes, row[2]).size() == 1
				and held.size() >= int(row[3] * fps / 60.0),
				"%s: one stop of %d frames, its own punch and shake (%s, %s, %s)" % [name, row[3], got.stops, got.punches, got.shakes])
			_check(_most(held, 2) >= 0.95 * float(row[1]), "%s: the punch reaches 95 percent of its size before the stop ends (%.5f of %.3f)"
				% [name, _most(held, 2), row[1]])
			var mid: Array = got.frames.filter(func(f: Array) -> bool: return absf(f[0] - 0.325) <= 0.51 / fps)
			var late: Array = got.frames.filter(func(f: Array) -> bool: return f[0] > 0.6)
			_check(not mid.is_empty() and absf(mid[0][2] / float(row[1]) - 0.5) < 0.06 and not late.is_empty() and _most(late, 2) == 0.0,
				"%s: it is halfway back 0.325 real seconds after the contact and gone at 0.6" % name)
			# the shake stays on the effect clock: the view holds its first shove through the stop, then shakes as long as ever
			var shaking: Array = got.frames.filter(func(f: Array) -> bool: return f[3] > 0.0)
			_check(shaking[-1][1] > 0.18 and shaking[-1][0] - shaking[-1][1] > float(row[3]) / 60.0 * 0.85,
				"%s: the stop does not eat into the shake (%.3f effect seconds, %.3f real)" % [name, shaking[-1][1], shaking[-1][0]])
	_modes("a torpedo", func(fx: RecFX) -> float:
		var at: float = fx.now + 0.05
		_hit(fx, _ship(fx, "sunward"), "torp", 3, at)
		return at)
	# on a real camera the field of view itself narrows inside the stop, and Reduce Motion leaves the camera alone
	for mode: String in ["", "still"]:
		var cam := Camera3D.new()
		cam.fov = 45.0
		root.add_child(cam)
		cam.look_at_from_position(Vector3(0, 141, 95), Vector3.ZERO)
		var fx := _open(mode, cam)
		fx.hit_pause(fx.now, 4)
		fx.punch(fx.now, 0.012)
		fx.shake(fx.now, 0.4, Vector3.ZERO)
		var least := 45.0
		var moved := 0.0
		for i in 4:
			fx.step(DT)
			least = minf(least, cam.fov)
			moved = maxf(moved, absf(cam.h_offset) + absf(cam.v_offset))
		_check((least == 45.0 and moved == 0.0) if mode == "still" else (absf(least - 45.0 * 0.988) < 0.03 and moved > 0.0),
			"on a camera%s: 45 degrees go to %.3f within a 4-frame stop, and it moves %.3f" % [" with Reduce Motion" if mode == "still" else "", least, moved])
		for i in 60: fx.step(DT)
		_check(cam.fov == 45.0, "and the camera gets its own field of view back")
		_close(fx)
		cam.free()
	# the slow beat of a big kill is no stop, and does not stretch the punch either
	var slow := _open()
	slow.death_slowmo()
	slow._big_death_kick(Vector3.ZERO)
	var beat := _watch(slow, slow.now, 0.7)
	_close(slow)
	var top: Array = beat.frames.filter(func(f: Array) -> bool: return f[2] >= 0.95 * 0.018)
	_check(not top.is_empty() and top[0][0] <= 0.07 and _most(beat.frames.filter(func(f: Array) -> bool: return f[0] > 0.6), 2) == 0.0,
		"on a big kill's slow beat the punch peaks by 0.07 real seconds and is gone at 0.6")
	finished += 1


# A punch booked 0.2 s ahead, with a six-frame stop before it.
func _booked() -> void:
	var fx := _open()
	var at: float = fx.now + 0.2
	fx.punch(at, 0.012)
	fx.hit_pause(fx.now + 0.05, 6)
	var waited := 0.0
	var early := 0.0
	while fx.now + DT < at:
		fx.step(DT)
		waited += DT
		early = maxf(early, fx.punch_now())
	var got := _watch(fx, at, 0.7)
	_close(fx)
	_check(waited > 0.26 and early == 0.0, "a punch booked 0.2 s ahead is zero until its moment, with a stop in between (%.3f real seconds, %.5f)" % [waited, early])
	var top: Array = got.frames.filter(func(f: Array) -> bool: return f[2] >= 0.95 * 0.012)
	_check(not top.is_empty() and top[0][0] <= 0.05 + DT and got.frames[-1][2] == 0.0, "then it plays whole")
	finished += 1


# ---------------------------------------------------------------- the hits

func _heavy() -> void:
	for row: Array in [["macro", "sunward"], ["gauss", "sunward"], ["macro", "chorus"]]:
		var got := _once(func(fx: RecFX) -> float:
			var ship = _ship(fx, row[1])
			var at: float = fx.now + 0.05
			for k in 6: _hit(fx, ship, row[0], 2, at + 0.05 * k)
			_hit(fx, ship, row[0], 2, at + 0.36)
			return at, 0.55)
		var jolts := _of(got.shakes, 0.24)
		_check(jolts == [[0.0, 0.24], [0.36, 0.24]] and got.stops == [[0.0, 2], [0.36, 2]],
			"six heavy %s shells in 0.25 s ask %s for one jolt and one stop, and one 0.36 s in asks again (%s, %s)" % [row[0], row[1], jolts, got.stops])
	var one := _modes("a heavy shell", func(fx: RecFX) -> float:
		var at: float = fx.now + 0.05
		_hit(fx, _ship(fx, "sunward"), "macro", 2, at)
		return at)
	_check(one.punches == [[0.0, 0.004]] and one.stops == [[0.0, 2]], "a heavy shell keeps its 0.4 percent punch and its two frames (%s, %s)" % [one.punches, one.stops])
	# what is no heavy penetration gets no jolt: a light gun, and a heavy shell the shield takes
	for row: Array in [["auto", 1, false], ["macro", 2, true]]:
		var got := _once(func(fx: RecFX) -> float:
			var at: float = fx.now + 0.05
			_hit(fx, _ship(fx, "sunward", "Cruiser", 0.9, row[2]), row[0], row[1], at, false, row[2])
			return at)
		_check(got.stops.is_empty() and got.punches.is_empty() and not got.shakes.any(func(s: Array) -> bool: return s[1] > 0.12),
			"%s%s: no jolt and no stop (%s)" % [row[0], " on a shield" if row[2] else "", got.shakes])
		_check(one.moved > got.moved, "and a heavy shell on plating moves the view more (%.5f against %.5f)" % [one.moved, got.moved])
	finished += 1


# Fires a real gun at the ship and watches its first hit land.
func _fire(id: String, shots := 1, target := "sunward") -> Dictionary:
	return _once(func(fx: RecFX) -> float:
		_ship(fx, "meridian", "Cruiser", 0.9, false, false, "A", Vector3(60, 0, 0))
		_ship(fx, target)
		var landed := []
		var hits := []
		for i in shots:
			landed.append(true)
			hits.append({"shield": 0, "hull": 20, "section": "mid", "crit": false})
		var from: float = fx.now
		return from + float(fx.volley("A", GUNS[id][0], "T", {"weapon_id": id, "shots": landed, "hits": hits}).impacts.min()), 0.9 + 0.3 * shots)


# What was asked for as the hit landed, without the gun's own kick at the muzzle.
func _landed(rows: Array) -> Array:
	return rows.filter(func(r: Array) -> bool: return absf(r[0]) < 0.02).map(func(r: Array) -> float: return snappedf(r[1], 0.001))


func _guns() -> void:
	var table: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]["W"]
	var real := table.keys().filter(func(id: String) -> bool: return table[id]["k"] in ["battery", "gauss", "lance"])
	real.sort()
	var known := GUNS.keys()
	known.sort()
	_check(real == known, "every battery, gauss and lance in the rules is judged here (%s)" % [real.filter(func(id: String) -> bool: return not id in known)])
	var moved := {}
	for id: String in GUNS:
		var got := _fire(id)
		moved[id] = got.moved
		_check(_landed(got.shakes) == GUNS[id][1] and _landed(got.stops) == ([2.0] if GUNS[id][2] else []) and _landed(got.punches) == ([0.004] if GUNS[id][2] else []),
			"one real %s hit shakes %s, %s (%s, %s, %s)" % [id, GUNS[id][1], "with two frames held and a 0.4 percent punch" if GUNS[id][2] else "with no stop",
				_landed(got.shakes), _landed(got.stops), _landed(got.punches)])
	_check(moved["hbattery"] > moved["battery"] * 4.0, "a heavy battery moves the view far more than an ordinary one (%.5f over %.5f)" % [moved["hbattery"], moved["battery"]])
	# whole volleys: the ordinary battery stops the clock and never jolts, the heavy one jolts exactly when it stops
	for row: Array in [["battery", 4, "sunward"], ["hbattery", 5, "sunward"], ["battery", 4, "living chorus"], ["hbattery", 5, "living chorus"]]:
		_living(row[2] == "living chorus")
		var got := _fire(row[0], row[1], row[2].trim_prefix("living "))
		var jolts := _of(got.shakes, 0.24).map(func(r: Array) -> float: return r[0])
		var stops: Array = got.stops.map(func(r: Array) -> float: return r[0])
		_check(not stops.is_empty() and jolts == (stops if row[0] == "hbattery" else []),
			"a real %d-shell %s volley on %s jolts %s (%s, stops %s)" % [row[1], row[0], row[2], "with each stop" if row[0] == "hbattery" else "never", jolts, stops])
	_living(false)
	# the same guns outside a volley, by the names the rules give a single hit. Counter-fire and stations strike like heavy guns
	for row: Array in [["battery", "battery", false], ["hbattery", "battery", true], ["", "riposte", true], ["station", "battery", true]]:
		var got := _once(func(fx: RecFX) -> float:
			_ship(fx, "sunward")
			fx.standalone_hit("T", {"weapon": row[0], "fx_look": row[1], "shield": 0.0, "hull": 20.0, "crit": false, "section": "mid",
				"armorFraction": 0.0, "shieldFraction": -1.0, "faction": "meridian"}, Vector3(60, 0, 0), false)
			return fx.now)
		_check(_of(got.shakes, 0.24).size() == (1 if row[2] else 0) and _of(got.shakes, 0.08).size() == 1 and got.stops.size() == 1,
			"a single %s hit stops once and %s (%s, %s)" % [row[0] if row[0] != "" else row[1], "jolts" if row[2] else "does not jolt", got.shakes, got.stops])
	finished += 1


func _lance() -> void:
	for target: String in ["sunward", "chorus", "living chorus"]:
		_living(target == "living chorus")
		for w: int in [2, 3]:
			var act := func(fx: RecFX) -> float:
				var at: float = fx.now + 0.05
				var ship = _ship(fx, target.trim_prefix("living "))
				if DEATH.rupture_palette(ship).is_empty() == (target == "living chorus"): _check(false, "%s has the wrong look" % target)
				_hit(fx, ship, "lance", w, at)
				return at
			var got := _modes("a weight 3 lance on " + target, act) if w == 3 and target != "chorus" else _once(act)
			_check(got.stops.is_empty() and got.punches.is_empty() and got.shakes == [[0.0, 0.18 if w == 3 else 0.1]] and not got.frames.any(func(f: Array) -> bool: return f[4]),
				"a weight %d lance hull hit on %s asks for 0 stops and one %.2f shake (%s, %s)" % [w, target, 0.18 if w == 3 else 0.1, got.stops, got.shakes])
	_living(false)
	finished += 1


func _crit() -> void:
	# plating struck by a shell, plating struck by a living round, living hull: three different ways to the same beat
	for row: Array in [["macro", 2, "sunward", [[0.0, 3]]], ["spine", 2, "sunward", [[0.12, 2]]], ["macro", 2, "living chorus", [[0.0, 3]]]]:
		var living: bool = row[2] == "living chorus"
		_living(living)
		var act := func(fx: RecFX) -> float:
			var at: float = fx.now + 0.05
			var ship = _ship(fx, "chorus" if living else row[2])
			if DEATH.rupture_palette(ship).is_empty() == living: _check(false, "%s has the wrong look" % row[2])
			_hit(fx, ship, row[0], row[1], at, true)
			return at
		var got := _modes("a %s crit" % row[0], act) if row[0] == "spine" else _once(act)
		_check(_of(got.shakes, 0.22) == [[0.12, 0.22]] and _of(got.punches, 0.006) == [[0.12, 0.006]] and got.stops == row[3],
			"a %s crit on %s shakes 0.22 once, 0.12 s after the contact, with its one stop (%s, %s)" % [row[0], row[2], got.shakes, got.stops])
	_living(false)
	finished += 1


# ---------------------------------------------------------------- what gives way

func _shield() -> void:
	# craft, light, medium, heavy, capital: [punch, shake]
	var want := [[0.004, 0.10], [0.006, 0.16], [0.008, 0.20], [0.010, 0.24], [0.012, 0.30]]
	var before := {"zoom": 0.0, "moved": 0.0}
	for w in 5:
		var act := func(fx: RecFX) -> float:
			var ship = _ship(fx, "sunward", "Cruiser", 0.9, true)
			ship.weight = w
			fx.step(DT)
			fx.shield_break("T", 0)
			return fx.now
		var got := _modes("a capital's shield break", act) if w == 4 else _once(act)
		_check(got.punches.size() == 1 and _of(got.punches, want[w][0]).size() == 1 and got.shakes.size() == 1 and _of(got.shakes, want[w][1]).size() == 1
			and got.stops == [[0.0, 2]], "a shield break at weight %d asks for %s and two frames (%s, %s, %s)" % [w, want[w], got.punches, got.shakes, got.stops])
		_check(got.zoom > before.zoom and got.moved > before.moved, "it kicks the view harder than the weight below (%.4f over %.4f, %.5f over %.5f)"
			% [got.zoom, before.zoom, got.moved, before.moved])
		before = got
	finished += 1


func _closing() -> void:
	# [name, when the ship dies after the break (-1 never), closing sounds heard, the older look it plays instead]
	for row: Array in [["a broken shield", -1.0, 1, 2], ["a ship killed 0.5 s after its shield breaks", 0.5, 0, 2],
			["a ship killed after the field has closed", 1.3, 1, 2], ["the first look", -1.0, 0, 0], ["the shear look", -1.0, 0, 1]]:
		var fx := _open()
		var ship = _ship(fx, "glasswrights", "Cruiser", 0.9, true)
		ship._fail_look = row[3]
		fx.step(DT)
		var at: float = fx.now
		fx.shield_break("T", 0)
		if row[1] >= 0.0:
			fx.later(at + row[1], func() -> void: fx.death("T", "blast"))
		var got := _watch(fx, at, 1.5)
		var heard: Array = got.plays.filter(func(p: Array) -> bool: return p[1] == "shield")
		_check(heard.size() == row[2] and ship.dead == (row[1] >= 0.0), "%s: %d closing sound (%s)" % [row[0], row[2], heard])
		if not heard.is_empty():
			var o: Dictionary = heard[0][2]
			_check(absf(heard[0][0] - 1.225) <= DT and o.get("gain") == 0.6 and o.get("rate") == 0.72 and o.get("variant") == "glasswrights"
				and (o.get("pos") as Vector3).distance_to(ship.to_world(ship.hull.c)) < 20.0, "it is quiet, low and its faction's own, as the band closes (%s)" % [heard[0]])
		if row[3] != 2:
			_check(got.shakes == [[0.0, 0.18 if row[3] == 0 else 0.16]], "%s keeps its own shake (%s)" % [row[0], got.shakes])
		_close(fx)
	finished += 1


func _section() -> void:
	var act := func(fx: RecFX) -> float:
		_ship(fx, "hullbreakers")
		fx.step(DT)
		fx.section_break("T", "eng")
		return fx.now
	var got := _modes("a lost hull third", act)
	_check(got.stops == [[0.0, 2]] and got.punches == [[0.0, 0.008]] and got.shakes == [[0.0, 0.28]],
		"a lost hull third shakes 0.28 with its punch and two frames (%s, %s, %s)" % [got.shakes, got.punches, got.stops])
	var booms: Array = got.plays.filter(func(p: Array) -> bool: return p[1] == "boom_m")
	_check(booms.size() == 1 and booms[0][0] == 0.0 and booms[0][2].get("gain") == 0.5 and booms[0][2].get("rate") == 0.9
		and booms[0][2].get("variant") == "hullbreakers" and (booms[0][2].get("pos") as Vector3).length() < 20.0, "and one boom is heard at the breach (%s)" % [booms])
	var fx := _open()
	fx.get_parent().sfx = null
	fx._sfx = null
	_ship(fx, "sunward", "Cruiser", 0.9, true)
	fx.shield_break("T", 0)
	fx.section_break("T", "mid")
	_check(_watch(fx, fx.now, 1.4).moved > 0.0 and fx.ear.plays.is_empty(), "with no sound node both still play, in silence")
	fx.death("T", "blast")
	var asked := fx.shakes.size()
	fx.section_break("T", "prow")
	_check(fx.shakes.size() == asked, "a dead ship loses no more sections")
	_close(fx)
	finished += 1


# ---------------------------------------------------------------- the kills

# One real death from the killing blow to 0.7 s past its break or core flash.
func _kill(cls: String, size: float, flagship: bool, mode := "") -> Dictionary:
	var fx := _open(mode)
	fx.kill_slowmo = mode != "still"   # as the battle sets it
	var ship = _ship(fx, "meridian", cls, size, false, flagship)
	DEATH.precompute(fx, ship)
	while not DEATH.finish_precompute(fx, ship): await process_frame
	fx.death("T", "blast")
	var big: bool = ship.death_big
	var end := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < end and (ship.death_core_pending if big else not ship.has_meta("death_hidden")):
		fx.step(DT)
		await process_frame
	var got := _watch(fx, fx.now, 0.7)
	got["due"] = fx.death_core_at("T") - (fx.now - float(got.frames[-1][1])) if big else 0.0
	_close(fx)
	return got


func _kills() -> void:
	# [name, class, size, flagship, punch, shake], lightest first
	var rows := [["a frigate", "Frigate", 0.5, false, 0.006, 0.22], ["a destroyer", "Destroyer", 0.6, false, 0.009, 0.28],
		["a cruiser", "Cruiser", 0.9, false, 0.014, 0.42], ["a capital", "Dreadnought", 1.18, false, 0.018, 0.45],
		["a cruiser flagship", "Cruiser", 0.9, true, 0.024, 0.55], ["a capital flagship", "Dreadnought", 1.18, true, 0.024, 0.55]]
	var pairs: Array = []
	for row: Array in rows:
		var got: Dictionary = await _kill(row[1], row[2], row[3])
		# the kick is the biggest punch and shake of the whole death, on the break or the core flash
		var kick: Array = got.punches.filter(func(p: Array) -> bool: return absf(p[0]) < 0.002)
		var jolt: Array = got.shakes.filter(func(p: Array) -> bool: return absf(p[0]) < 0.002)
		var top_kick: float = got.punches.reduce(func(m: float, p: Array) -> float: return maxf(m, p[1]), 0.0)
		var top_jolt: float = got.shakes.reduce(func(m: float, p: Array) -> float: return maxf(m, p[1]), 0.0)
		_check(_of(kick, row[4]).size() == 1 and _of(jolt, row[5]).size() == 1 and is_equal_approx(top_kick, row[4]) and is_equal_approx(top_jolt, row[5])
			and absf(got.due) < 0.002, "%s kicks %.3f and shakes %.2f as it goes (%s, %s)" % [row[0], row[4], row[5], got.punches, got.shakes])
		_check(got.stops.is_empty() and got.moved > 0.0 and got.zoom >= 0.9 * float(row[4]), "with no hit-stop, and the view shows it (%.4f)" % got.zoom)
		pairs.append([top_kick, top_jolt])
	for i in range(1, 5):
		_check(pairs[i][0] > pairs[i - 1][0] and pairs[i][1] > pairs[i - 1][1], "%s kicks harder than %s (%s over %s)" % [rows[i][0], rows[i - 1][0], pairs[i], pairs[i - 1]])
	for i in [1, 5]:
		var still: Dictionary = await _kill(rows[i][1], rows[i][2], rows[i][3], "still")
		_check(still.zoom == 0.0 and still.moved == 0.0 and not still.shakes.is_empty(), "%s: Reduce Motion gives no zoom and no movement" % rows[i][0])
	# callers that name no tier keep the capital's kick
	var fx := _open()
	fx._big_death_kick(Vector3.ZERO)
	fx._big_death_kick(Vector3.ZERO, "no such tier")
	_check(fx.punches.map(func(p: Array) -> float: return p[1]) == [0.018, 0.018] and fx.shakes.map(func(p: Array) -> float: return p[1]) == [0.45, 0.45],
		"a kick with no tier, or an unknown one, is a capital's")
	_close(fx)
	finished += 1
