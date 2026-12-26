extends SceneTree
# Issue 4540 (audit burn 5, slice CF-3a; Refs 4366), headless, on box stand-ins:
#   shake     a torpedo and a capital kill move the view a few pixels at radius 170 and 1080p, for the A5 lengths, the same
#             at 60 and 144 fps; a salvo and a far blast stay bounded; Reduce Motion, Reduced and Off are obeyed
#   kick      a big hull's punch and shake land on its core flash, a small hull's on its break
#   station   a falling station books boom_l, boom_m, boom_m at 0 / 0.22 / 0.44 s with one mix dip; pause and teardown hold
#   hulk      a burnt-out hulk's wounds are its own dark copies; the live ship's materials keep their glow
#   smoke     every shader patched from DEATH_FLIPBOOK still takes its patches and shades a turned card the right way round
# Run: godot --headless --path godot --script res://fx/test/feel_shaders_burn5_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const SHIELD := preload("res://fx/layers/shield.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const FPS := 60.0

var failures := 0


class Errors extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()
	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING: return
		lock.lock()
		rows.append(rationale if rationale != "" else code)
		lock.unlock()


class Host extends Node3D:
	var sfx: Node


class Sound extends Node:
	var fx
	var plays: Array = []
	var ducks: Array = []
	func play(cue: String, opts := {}) -> void:
		plays.append([fx.now, cue, opts])
	func mix_duck(db: float, seconds: float) -> void:
		ducks.append([fx.now, db, seconds])


class RecFX extends "res://fx/fx.gd":
	var punches: Array = []
	var shakes: Array = []
	func punch(t: float, amount: float, pos := Vector3.INF) -> void:
		punches.append([t, amount, pos])
		super(t, amount, pos)
	func shake(t: float, amount: float, pos: Vector3) -> void:
		shakes.append([t, amount, pos])
		super(t, amount, pos)


# Runs a slice of a live fragment() on the CPU. dFdx and dFdy read what the caller measured across the drawn card.
class CardProbe extends "res://tools/ci/vertex_probe.gd":
	func slice(mat: ShaderMaterial, from: String, to: String) -> void:
		var a := mat.shader.code.find(from)
		var b := mat.shader.code.find(to, a)
		if a < 0 or b < 0: trouble = "shader text not found: " + from
		else: _body = _parse("void vertex() {\n%s\n}\n" % mat.shader.code.substr(a, b + to.length() - a))["body"]
	func _primary() -> Variant:
		var side := _peek()
		if side != "dFdx" and side != "dFdy": return super()
		_next()
		_eat("(")
		var of := _next()
		_eat(")")
		return env[side + " " + of]
	func _call(name: String, a: Array) -> Variant:
		return signf(a[0]) if name == "sign" else super(name, a)
	func _apply(op: String, a: Variant, b: Variant) -> Variant:   # vec2 - float, which GDScript does not have
		return super(op, a, Vector2(b, b) if a is Vector2 and b is float and op in ["+", "-"] else b)


func _init() -> void:
	GUARD.arm(self, "feel_shaders_burn5_check", 150.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("ok   " if ok else "FAIL ") + message)
	if not ok: failures += 1


func _run() -> void:
	_shake()
	await _kick()
	await _station()
	await _hulk()
	_smoke()
	FX.clear_static()
	await process_frame
	print("FEEL_SHADERS_BURN5 " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)


func _stage(fx: FX, opts := {}) -> Host:
	var host := Host.new()
	root.add_child(host)
	host.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"}.merged(opts))
	return host


func _drop(host: Host, fx: FX) -> void:
	fx.release()
	host.queue_free()
	await process_frame


# ---------------------------------------------------------------- 1: shake

# A battle camera (camera_rig.gd _set_pose) at this range from the board's middle, in a 1080-line picture.
func _view(range_to: float) -> Camera3D:
	var pic := SubViewport.new()
	pic.size = Vector2i(1920, 1080)
	root.add_child(pic)
	var cam := Camera3D.new()
	cam.fov = 45.0
	pic.add_child(cam)
	cam.look_at_from_position(Vector3(0, cos(0.98), sin(0.98)) * range_to, Vector3.ZERO)
	return cam


# How far a point on the board has moved on screen, in pixels.
func _px(cam: Camera3D) -> Vector2:
	var moved := cam.unproject_position(Vector3.ZERO)
	var h := cam.h_offset
	var v := cam.v_offset
	cam.h_offset = 0.0
	cam.v_offset = 0.0
	var still := cam.unproject_position(Vector3.ZERO)
	cam.h_offset = h
	cam.v_offset = v
	return moved - still


# The biggest move in pixels (middle, least and most) and the last age it still moved, of what `hit` books at 60 start
# times. The noise runs on the clock, so every caller gets the same start times, a little ahead as a volley books them.
func _peaks(cam: Camera3D, fx: FX, hit: Callable, fps := FPS) -> Dictionary:
	var peaks: Array[float] = []
	var last := 0.0
	for n in 60:
		fx.now = 10.0 + n * 0.7137
		var t0: float = fx.now + 0.02 + fmod(n * 0.0047, 1.0 / 60.0)
		hit.call(t0)
		var peak := 0.0
		while fx.now < t0 + 0.6:
			fx.step(1.0 / fps)
			var move := _px(cam).length()
			peak = maxf(peak, move)
			if move > 0.0: last = maxf(last, fx.now - t0)
		peaks.append(peak)
	peaks.sort()
	return {"mid": peaks[30], "max": peaks[-1], "min": peaks[0], "last": last}


func _shake() -> void:
	var cam := _view(170.0)
	var fx := FX.new()
	var host := _stage(fx, {"camera": cam})
	var torp := func(t: float) -> void: fx.shake(t, 0.40, Vector3.ZERO)
	var big := func(t: float) -> void: fx.later(t, fx._big_death_kick.bind(Vector3.ZERO))
	var one := _peaks(cam, fx, torp)
	_check(one.mid >= 3.0 and one.mid <= 6.0 and one.min > 1.0 and one.max <= 10.0 and one.last >= 0.18 and one.last <= 0.28,
		"a heavy torpedo at radius 170 moves the view 3 to 6 px for 0.18 to 0.28 s: %s" % one)
	var kill := _peaks(cam, fx, big)
	_check(kill.mid >= 6.0 and kill.mid <= 10.0 and kill.max <= 14.0 and kill.last >= 0.35 and kill.last <= 0.45,
		"a capital kill moves it 6 to 10 px for 0.35 to 0.45 s: %s" % kill)
	var beat := _peaks(cam, fx, func(t: float) -> void:
		fx.later(t, func() -> void:
			fx.death_slowmo()
			fx._big_death_kick(Vector3.ZERO)))
	_check(beat.mid >= 6.0 and beat.mid <= 10.0 and beat.max <= 14.0, "with the slow beat on, a capital kill keeps its weight: %s" % beat)
	for fps: float in [60.0, 144.0]:
		fx.now = 20.0
		fx._death_slow_left = FX.DEATH_SLOW_S
		fx._big_death_kick(Vector3.ZERO)
		var frames := 1
		while frames < 300:
			fx.step(1.0 / fps)
			if _px(cam).length() == 0.0: break
			frames += 1
		_check(absf(frames / fps - 0.45) < 0.03, "with the slow beat on, a capital kill still shakes for 0.45 real seconds at %d fps: %.3f" % [fps, frames / fps])
		for i in 60: fx.step(1.0 / 60.0)
	var fast := _peaks(cam, fx, torp, 144.0)
	_check(absf(fast.mid - one.mid) < one.mid * 0.1, "144 fps peaks like 60 fps: %.2f and %.2f px" % [fast.mid, one.mid])
	var salvo := _peaks(cam, fx, func(t: float) -> void:
		for i in 12: torp.call(t))
	_check(salvo.mid > one.mid and salvo.mid <= kill.mid * 1.25 and salvo.max <= 14.0 and salvo.last <= 0.28,
		"twelve torpedoes together shake no harder than a capital kill, give or take: %s" % salvo)
	fx.shake_scale = 0.5
	var reduced := _peaks(cam, fx, torp)
	fx.shake_scale = 0.0
	var off := _peaks(cam, fx, torp)
	fx.shake_scale = 1.0
	_check(absf(reduced.mid / one.mid - 0.5) < 0.001 and off.max == 0.0, "Screen Shake Reduced halves it and Off stops it")
	fx.reduce_motion = true
	_check(_peaks(cam, fx, torp).max == 0.0 and _peaks(cam, fx, big).max == 0.0,
		"Reduce Motion stops every shake")
	fx.reduce_motion = false
	torp.call(fx.now)
	fx.step(1.0 / FPS)
	var before := _px(cam).length()
	fx.reduce_motion = true
	fx.step(1.0 / FPS)
	_check(before > 0.0 and _px(cam).length() == 0.0, "turning Reduce Motion on stops a shake already running")
	fx.reduce_motion = false
	# the same clock at 60 and 144 fps, read every twelfth of a second: the same picture, and a light hit shows at both
	var rows := []
	for fps: float in [60.0, 144.0]:
		var run := FX.new()
		var run_host := _stage(run, {"camera": cam})
		var row: Array[Vector2] = []
		run.shake(run.now, 0.03, Vector3.ZERO)
		run.step(1.0 / fps)
		row.append(Vector2.ONE if _px(cam).length() > 0.0 else Vector2.ZERO)
		for i in int(fps / 12.0) - 1: run.step(1.0 / fps)
		for i in 3: run.step(1.0 / 12.0)
		run.shake(run.now, 0.40, Vector3.ZERO)
		for k in 3:
			for i in int(fps / 12.0): run.step(1.0 / fps)
			row.append(_px(cam))
		rows.append(row)
		run.release()
		run_host.queue_free()
	var apart := 0.0
	for k in 4: apart = maxf(apart, rows[0][k].distance_to(rows[1][k]))
	_check(rows[0][0] == Vector2.ONE and rows[1][0] == Vector2.ONE and rows[0][1].length() > 0.2 and apart < 0.02,
		"60 and 144 fps show the same shake at the same moment, light hits too (%.4f px apart)" % apart)
	# zoomed in: a hit on the ship in view is strong, a far-off one must not throw the view about
	var close := _view(40.0)
	fx.camera = close
	var near := _peaks(close, fx, torp)
	var far := _peaks(close, fx, func(t: float) -> void: fx.shake(t, 0.40, Vector3(0, 0, -200)))
	_check(near.mid <= 14.0 and far.mid < near.mid * 0.35, "zoomed in, a hit 200 away fades: %.2f px against %.2f" % [far.mid, near.mid])
	fx.release()
	host.queue_free()
	cam.get_parent().queue_free()
	close.get_parent().queue_free()


# ---------------------------------------------------------------- 2: the kick of a kill

func _box(size: Vector3) -> ArrayMesh:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	return mesh


func _ship(host: Node3D, fx: FX, id: String, faction: String, cls: String, size: float):
	var body := Node3D.new()
	host.add_child(body)
	body.position = Vector3(40, 0, -25)
	var hull := MeshInstance3D.new()
	hull.mesh = _box(Vector3(12, 3, 4))
	body.add_child(hull)
	fx.add_ship(id, body, {"faction": faction, "cls": cls, "size": size, "meshes": [hull], "shielded": false})
	return fx.ship(id)


func _kick() -> void:
	# [faction, class, size, big, core delay, punch, shake] (issue 4748: each tier has its own kick)
	for row: Array in [["meridian", "Cruiser", 1.0, true, 0.28, 0.014, 0.42], ["sunward", "Dreadnought", 1.18, true, 0.0, 0.018, 0.45],
			["chorus", "Cruiser", 1.0, true, 0.1, 0.014, 0.42], ["meridian", "Destroyer", 0.6, false, 0.0, 0.009, 0.28]]:
		var fx := RecFX.new()
		var host := _stage(fx)
		fx.kill_slowmo = true
		var s = _ship(host, fx, "T", row[0], row[1], row[2])
		DEATH.precompute(fx, s)
		while not DEATH.finish_precompute(fx, s): await process_frame
		fx.punches.clear()
		fx.shakes.clear()
		fx.death("T", "blast")
		var split := -1.0
		var core := -1.0
		var slow := -1.0
		var t_end := Time.get_ticks_msec() + 30000
		while fx.now < 6.0 and Time.get_ticks_msec() < t_end:
			fx.step(1.0 / FPS)
			await process_frame
			if split < 0.0 and s.has_meta("death_hidden"): split = fx.now
			if core < 0.0 and not s.death_core_pending: core = fx.death_core_at("T")
			if slow < 0.0 and fx._death_slow_left > 0.0: slow = fx.now
			if core >= 0.0 and fx.now > core + 0.5: break
		var name := "%s %s" % [row[0], row[1]]
		var big: bool = row[3]
		var due := core if big else split
		var kicks := fx.punches.filter(func(p: Array) -> bool: return is_equal_approx(p[1], row[5]))
		var shakes := fx.shakes.filter(func(p: Array) -> bool: return is_equal_approx(p[1], row[6]))
		_check(split >= 0.0 and core >= split - 0.001 and absf(core - split - float(row[4])) < 0.05 and (slow >= 0.0) == big,
			"%s: breaks at %.2f s and its core goes at %.2f s" % [name, split, core])
		_check(kicks.size() == 1 and shakes.size() == 1 and absf(kicks[0][0] - due) < 0.001 and absf(shakes[0][0] - due) < 0.001
			and (not big or absf(slow - due) < 0.001) and (kicks[0][2] as Vector3).distance_to(s.to_world(s.hull.c)) < float(s.hull.L),
			"%s: one punch and one shake, on the %s: %s %s" % [name, "core flash and slow beat" if big else "break", kicks, shakes])
		_check(big or not fx.shakes.any(func(p: Array) -> bool: return p[1] >= 0.42), "%s: only a big hull gets the big kick" % name)
		await _drop(host, fx)


# ---------------------------------------------------------------- 3: the station

func _fall(sound: bool, soft := false) -> Array:
	var fx := FX.new()
	var host := _stage(fx, {"reduce_flashing": soft})
	var ear := Sound.new()
	ear.fx = fx
	host.add_child(ear)
	if sound: host.sfx = ear
	var station := MeshInstance3D.new()
	station.mesh = _box(Vector3(6, 6, 6))
	host.add_child(station)
	fx.step(1.0 / FPS)
	var sites := FRAGMENTS.station_sites(station, 3)
	var t0: float = fx.now
	fx.station_fall(station, "sunward")
	return [fx, host, ear, sites, t0]


func _station() -> void:
	var run := _fall(true)
	var fx: FX = run[0]
	var ear: Sound = run[2]
	while fx.now < run[4] + 0.1: fx.step(1.0 / FPS)
	for i in 30: await process_frame   # the battle is paused: frames pass and the effect clock does not
	var held := ear.plays.size()
	while fx.now < run[4] + 1.0: fx.step(1.0 / FPS)
	var ok: bool = held == 1 and ear.plays.size() == 3
	for k in mini(3, ear.plays.size()):
		var row: Array = ear.plays[k]
		ok = ok and row[1] == ["boom_l", "boom_m", "boom_m"][k] and absf(row[0] - run[4] - 0.22 * k) < 1.01 / FPS \
			and row[2].get("pos") == run[3][k].p and row[2].get("death", false) and row[2].get("variant") == "sunward"
	_check(ok, "a station's fall plays boom_l, boom_m, boom_m on its three blasts, 0.22 s apart, and a pause holds them: %s"
		% [ear.plays.map(func(p: Array) -> String: return "%s %.2f" % [p[1], p[0] - run[4]])])
	_check(ear.ducks.size() == 1 and is_equal_approx(ear.ducks[0][0], run[4]) and ear.ducks[0][1] < 0.0, "the first blast dips the mix once")
	await _drop(run[1], fx)
	run = _fall(true, true)
	for i in 60: run[0].step(1.0 / FPS)
	_check(run[2].plays.size() == 3 and run[2].ducks.size() == 1 and is_equal_approx(run[2].ducks[0][0], run[4]) and run[2].ducks[0][1] < 0.0,
		"Reduce Flashing keeps the sound and the dip, as on a ship's core")
	await _drop(run[1], run[0])
	run = _fall(true)
	run[0].reset_encounter()
	for i in 60: run[0].step(1.0 / FPS)
	_check(run[2].plays.size() == 1, "a new battle drops the blasts still waiting")
	await _drop(run[1], run[0])
	run = _fall(false)
	for i in 60: run[0].step(1.0 / FPS)
	_check(run[2].plays.is_empty(), "no sound node: the fall still plays, in silence")
	await _drop(run[1], run[0])


# ---------------------------------------------------------------- 4: the burnt-out hulk

func _hulk() -> void:
	var errors := Errors.new()
	OS.add_logger(errors)
	var fx := FX.new()
	var host := _stage(fx, {"quality": "high"})
	fx.dstate["wreck_fate_force"] = "hulk"
	var s = _ship(host, fx, "H", "eclipse", "Cruiser", 1.0)
	var hurt := {"hp": 30.0, "maxHp": 100.0, "sec": {}}
	for part: String in ["prow", "mid", "eng"]: hurt.sec[part] = {"hp": 10.0, "max": 100}
	s.sync(fx, hurt)
	var t_end := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < t_end and (s._dmg_task >= 0 or s._dmg_root.get_node_or_null("fx_damage_marks") == null):
		if s._dmg_task >= 0: s.flush_damage(fx)
		fx.step(0.02)
		await process_frame
	var live := {}
	for part: String in ["fx_damage_inside", "fx_damage_marks"]:
		var mi := s._dmg_root.get_node_or_null(part) as MeshInstance3D
		if mi != null: live[part] = mi.material_override
	fx.death("H", "dark")
	for i in 60:
		fx.step(1.0 / 30.0)
		await process_frame
	var hulk := fx.find_children("fx_hulk_H", "Node3D", true, false)
	var dark := 0
	for part: String in live:
		var mine := (hulk[0].get_node(part) as MeshInstance3D).material_override as ShaderMaterial if not hulk.is_empty() else null
		var was: ShaderMaterial = live[part]
		if mine != null and mine != was and mine.shader == was.shader and mine.get_shader_parameter("fx_power") == 0.0 \
				and mine.get_shader_parameter("glow") == was.get_shader_parameter("glow") and was.get_shader_parameter("fx_power") == null:
			dark += 1
	_check(live.size() == 2 and dark == 2, "a hulk's wounds and burns are its own copies with the power at 0, the live ones untouched (%d of %d)" % [dark, live.size()])
	for code: String in [SH.HOLE, SH.MARK]:
		var mat := fx.mat(code)
		var glow := mat.shader.code.get_slice("\tEMISSION = ", 1).get_slice(";", 0)
		_check(RenderingServer.shader_get_parameter_default(mat.shader.get_rid(), "fx_power") in [1.0, null]
			and mat.shader.code.count("uniform float fx_power = 1.0;") == 1 and mat.shader.code.count("\tEMISSION = ") == 1
			and glow.ends_with(" * clamp(fx_power, 0.0, 1.0)"), "the %s shader's whole glow follows its power, full by default" % ("wound" if code == SH.HOLE else "burn"))
	await _drop(host, fx)
	OS.remove_logger(errors)
	_check(errors.rows.is_empty(), "the hulk builds and frees with no engine error %s" % [errors.rows.slice(0, 3)])


# ---------------------------------------------------------------- 5: the smoke card

# The card's lean for a thickness that rises by `rise` along the picture's own right and down, from the live shader text.
func _lean(mat: ShaderMaterial, view: Dictionary, rise: Vector2, up_rows: bool) -> Dictionary:
	var spots := []
	var uvs := []
	var seen := []
	var passed := {}   # every name vertex() left behind, varyings included, for the fragment slices
	for corner: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)]:
		var env := view.merged({"VERTEX": Vector3(corner.x - 0.5, 0.5 - corner.y, 0.0), "UV": corner})
		var v := CardProbe.new(mat, {"scene_t": 0.1, "fx_px": 1.0, "fx_calm": 0.0, "fx_gain": 1.0})
		var out := v.run(env)
		if v.trouble != "": return {"trouble": v.trouble}
		var at: Vector4 = out["POSITION"]
		seen.append(Vector2(at.x * 16.0 / 9.0, at.y) / at.w)   # x right and y up, as the eye sees it
		spots.append(out["card_spot"])
		passed = out.duplicate()
		v.slice(mat, "vec2 uv = ", ";")
		uvs.append(v.run({})["uv"])
		if v.trouble != "": return {"trouble": v.trouble}
	# screen derivatives of a flat card, for a picture whose rows run up or down (Godot's differ by renderer)
	var flip := Vector2(1, 1 if up_rows else -1) * 540.0
	var e1: Vector2 = (seen[1] - seen[0]) * flip
	var e2: Vector2 = (seen[2] - seen[0]) * flip
	var slopes := {}
	for pair: Array in [["card_spot", spots], ["uv", uvs]]:
		var q1: Vector2 = pair[1][1] - pair[1][0]
		var q2: Vector2 = pair[1][2] - pair[1][0]
		slopes["dFdx " + pair[0]] = (q1 * e2.y - q2 * e1.y) / e1.cross(e2)
		slopes["dFdy " + pair[0]] = (q2 * e1.x - q1 * e2.x) / e1.cross(e2)
	var frag := CardProbe.new(mat, passed.merged(slopes, true))
	frag.slice(mat, "vec2 spot_x = ", "card_up /= max(length(card_up), 1e-9);")
	frag.run({})
	frag.slice(mat, "vec3 normal = ", ";")
	var normal = frag.run({"dx": rise.x, "dy": rise.y}).get("normal")
	if frag.trouble != "": return {"trouble": frag.trouble}
	# the truth, from where the picture's own right and down were drawn
	var u1: Vector2 = uvs[1] - uvs[0]
	var u2: Vector2 = uvs[2] - uvs[0]
	var right := ((seen[1] - seen[0]) * u2.y - (seen[2] - seen[0]) * u1.y) / u1.cross(u2) as Vector2
	var down := ((seen[2] - seen[0]) * u1.x - (seen[1] - seen[0]) * u2.x) / u1.cross(u2) as Vector2
	return {"trouble": "", "got": Vector2(normal.x, normal.y).normalized(), "want": (-right.normalized() * rise.x - down.normalized() * rise.y).normalized(),
		"old": Vector2(-rise.x, rise.y).normalized()}


func _smoke() -> void:
	var errors := Errors.new()
	OS.add_logger(errors)
	var fx := FX.new()
	var host := _stage(fx, {"quality": "high"})
	var weapon := ShaderMaterial.new()
	weapon.shader = WEAP._weapon_shader(fx)
	var star := ShaderMaterial.new()
	star.shader = WEAP._weapon_body_shader(fx)
	var lean := {"directional": 1.0, "tear_normal": Vector3(1.0, 0.3, 0.2)}
	var fall := {"directional": 1.0, "tear_normal": Vector3(-0.4, -1.0, 0.1), "root_shift": 0.4}
	var cards := {
		"death": [fx.mat(SH.DEATH_FLIPBOOK, 2, "#define ROUTE_BAKED\n"), [{}, {"pic_spin": 0.9}, {"pic_spin": -2.4, "pic_shape": Vector2(1.3, 0.8)}, lean, fall, fall.merged({"pic_spin": 0.7})]],
		"weapon": [weapon, [{}, {"spin": 1.3}, {"spin": -2.0}, lean.merged({"aspect": 2.2}), fall]],
		"star torpedo": [star, [{}]],
		"hull impact": [WEAP.hull_impact_material(fx, ""), [{}, {"pic_spin": 2.0}, lean, fall]],
		"pilot": [PILOT.card_material(fx, {}), [{}, {"pic_spin": 1.0}, lean, fall, lean.merged({"pic_shape": Vector2(1, -1)}), {"impact_cell_end": 11.0, "pic_spin": 0.6}]],
		"pilot glow": [PILOT.card_material(fx, {}, true), [lean, fall]],
	}
	var shield := fx.mat(SHIELD.emissive_shader_code(fx.dstate["weapon_flipbook_code"]))
	var cam := _view(170.0)
	var view := {"MODEL_MATRIX": Projection(Transform3D(Basis(Vector3.UP, 0.8), Vector3(12, 3, -20))),
		"VIEW_MATRIX": Projection(cam.get_camera_transform().affine_inverse()), "PROJECTION_MATRIX": Projection.create_perspective(45.0, 16.0 / 9.0, 1.0, 2000.0)}
	for name: String in cards:
		var plain: Dictionary = {}
		var worst := 0.0
		var turned := 0
		var n := 0
		var trouble := ""
		for look: Dictionary in cards[name][1]:
			var mat: ShaderMaterial = cards[name][0].duplicate()
			for key: String in look: mat.set_shader_parameter(key, look[key])
			for rise: Vector2 in [Vector2(0.04, 0), Vector2(0, 0.04), Vector2(-0.03, 0.02)]:
				for up_rows: bool in [false, true]:
					var got := _lean(mat, view, rise, up_rows)
					n += 1
					if got.trouble != "":
						trouble = got.trouble
						continue
					worst = maxf(worst, (got.got as Vector2).distance_to(got.want))
					turned += int((got.old as Vector2).distance_to(got.want) > 0.2)
					if look.is_empty() and name != "star torpedo" and not (got.old as Vector2).distance_to(got.got) < 0.001: plain = got
		_check(trouble == "" and n > 0 and worst < 0.01 and plain.is_empty() and (turned > 0),
			"%s smoke leans from its thick side as drawn on %d cards, %d of them wrong before (off by %.4f) %s" % [name, n, turned, worst, trouble])
		_check(not (cards[name][0] as ShaderMaterial).shader.get_shader_uniform_list().is_empty(), "%s smoke compiles" % name)
	_check(not shield.shader.get_shader_uniform_list().is_empty(), "the shield flash made from the weapon card compiles")
	# fx_weapons.gd names a missed patch in an error (caught below). pilot.gd's plain replaces miss in silence, so the shared
	# shader has to keep, once each, every line they look for. A patch pilot.gd drops later leaves its line here unharmed.
	var held := ["varying float elapsed;", "size /= size_divisor;", "vec2 axis = (VIEW_MATRIX * vec4(tear_normal, 0.0)).xy;",
		"vec2 offset = (right * local.x * mix(1.0, 0.6, directional) + up * local.y) * size;",
		"POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);", "particle_depth = -view_c.z;",
		"max(extent * 0.1, 0.05)", "float a = floor(frame);",
		"atlas_rect.xy + vec2(UV.x, mix(UV.y, 1.0 - UV.y, directional)) * atlas_rect.zw", "vec2 fa =",
		"vec2 ua = cell_uv(uv - fa * blend, a);", "vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);",
		"vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);",
		"vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);", "gas.a * fade * soft *",
		"keep = clamp(thick.b, 0.0, 1.0);"]
	var lost := held.filter(func(text: String) -> bool: return SH.DEATH_FLIPBOOK.count(text) != 1)
	_check(lost.is_empty(), "the shared smoke shader keeps all %d lines the pilot card patches %s" % [held.size(), lost])
	cam.get_parent().queue_free()
	fx.release()
	host.queue_free()
	OS.remove_logger(errors)
	_check(errors.rows.is_empty(), "every patch of the shared smoke shader lands and compiles %s" % [errors.rows.slice(0, 3)])
