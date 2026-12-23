extends SceneTree
# Issue 4352 (Post-Export-5 Visual Pilot C, Refs #4255): weapon punch, shield rings and hot ordnance, headless, no GPU.
#   1. VS_VISUAL_PILOT_C=0 and the default draw with the same shader text, the same nodes and the same lights; only
#      uniforms and the hot lights' colour, glint and slide differ.
#   2. Muzzle and hull-hit lights of all six factions start whiter with a harder glint and cool back; energy never changes.
#   3. Reduce Flashing, at spawn and turned on mid-shot (paused, as Settings leaves the game, and after), draws the older
#      look to the bit on Low and Max.
#   4. Real shield hits (flak, battery, lance, torpedo) climb a tier ladder; each faction's wave keeps its own two tones.
#   5. Rounds cool from nose to tail and a heavy hit's fire has a molten heart under its hull's own peak.
#   6. Every shader it touches is in the shipped bank, nothing compiles late, and VS_LOSSLESS_PERF6=0 matches to the bit.
# The shader sums are not restated here: _exec runs the gated blocks of the live materials' own code.
# Run: godot --headless --path godot --script res://fx/test/visual_pilot_c_4352_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const TOGGLE := "VS_VISUAL_PILOT_C"
const PERF6 := "VS_LOSSLESS_PERF6"
# [faction, volley kind, weapon id]: each faction's own heavy gun
const GUNS := [["sunward", "battery", "hbattery"], ["meridian", "gauss", "gauss"], ["hullbreakers", "battery", "turret"],
	["glasswrights", "battery", "hturbo"], ["eclipse", "lance", "doom"], ["chorus", "bio", "bioplasma"]]
const LANE := 60.0   # world units between two gunners, so a light belongs to the nearest one
const STEP := 0.03

var failures := 0


class _ErrLog extends Logger:
	var errors: Array[String] = []
	var _lock := Mutex.new()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_notify: bool, error_type: int, _traces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		var msg := "%s (%s:%d) %s" % [rationale if rationale != "" else code, file.get_file(), line, function]
		_lock.lock()
		errors.append(msg)
		_lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


var _log := _ErrLog.new()


func _init() -> void:
	GUARD.arm(self, "visual_pilot_c_4352_check", 120.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: " + msg)
	else:
		failures += 1
		printerr("  FAIL: " + msg)


# ---------------------------------------------------------------- stages

func _with_env(name: String, value: String, body: Callable) -> void:
	var had := OS.has_environment(name)
	var before := OS.get_environment(name)
	if value.is_empty():
		OS.unset_environment(name)
	else:
		OS.set_environment(name, value)
	body.call()
	if had:
		OS.set_environment(name, before)
	else:
		OS.unset_environment(name)


func _make_stage(pilot: bool, calm := false, perf6 := "", quality := "max") -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 120, 96), Vector3.ZERO)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	_with_env(TOGGLE, "" if pilot else "0", func() -> void:
		_with_env(PERF6, perf6, func() -> void:
			fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "director": false, "seed": 4352})))
	return {"world": world, "cam": cam, "fx": fx}


func _add_ship(st: Dictionary, sid: String, faction: String, pos: Vector3, shielded := false) -> void:
	var body := Node3D.new()
	(st["world"] as Node3D).add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(16.0, 4.0, 5.0)
	bm.subdivide_width = 5
	bm.subdivide_depth = 3
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	mi.mesh = am
	body.add_child(mi)
	(st["fx"] as FX).add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.9, "meshes": [mi], "shielded": shielded})


func _free_stage(st: Dictionary) -> void:
	(st["fx"] as FX).release(true)
	(st["world"] as Node3D).queue_free()
	await process_frame


# Six gunners down the board's left, six targets down its right, every gun fired at once.
func _six_guns(st: Dictionary) -> void:
	for i in GUNS.size():
		var z := (float(i) - 2.5) * LANE
		_add_ship(st, "G%d" % i, GUNS[i][0], Vector3(-40, 0, z))
		_add_ship(st, "T%d" % i, GUNS[i][0], Vector3(40, 0, z))
	for i in GUNS.size():
		(st["fx"] as FX).volley("G%d" % i, GUNS[i][1], "T%d" % i, {"weapon_id": GUNS[i][2], "shots": [true],
			"hits": [{"shield": 0, "hull": 14, "section": "mid"}]})


# ---------------------------------------------------------------- running a shader's own statements

# The gated block of `code` that holds `needle`: {"gate": the right side of its `float live = ...`, "body": its statements}.
func _block(code: String, needle: String) -> Dictionary:
	var at := code.find(needle)
	var open := code.rfind("if (live > 0.0) {", at)
	var gate := code.rfind("float live = ", at)
	if at < 0 or open < 0 or gate < 0 or gate > open:
		_check(false, "a block gated by live holds '%s'" % needle)
		return {"gate": "0.0", "body": ""}
	var from := code.find("{", open) + 1
	var depth := 1
	var to := from
	while depth > 0:
		depth += {"{": 1, "}": -1}.get(code[to], 0)
		to += 1
	gate += "float live = ".length()
	return {"gate": code.substr(gate, code.find(";", gate) - gate), "body": code.substr(from, to - 1 - from)}


func _sub(text: String, pattern: String, with: String) -> String:
	return RegEx.create_from_string(pattern).sub(text, with, true)


# One GLSL expression through Godot's own Expression: the same operators and functions under Godot's names.
func _eval(glsl: String, vars: Dictionary) -> Variant:
	var e := glsl.replace("UV - 0.5", "UV")   # callers give UV from the card's middle
	e = _sub(e, "\\(style == 3 \\? ([0-9.]+) : ([0-9.]+)\\)", "$1" if int(vars.get("style", 0)) == 3 else "$2")
	e = _sub(e, "\\b(ALBEDO|vCol)\\.rgb\\b", "$1")
	for c in [["r", "x"], ["g", "y"], ["b", "z"]]:
		e = _sub(e, "\\b(ALBEDO|vCol)\\.%s\\b" % c[0], "$1." + c[1])
	e = _sub(e, "\\blength\\(([^(),]+)\\)", "($1).length()")
	e = _sub(e, "\\bvec3\\(([^(),]+)\\)", "(Vector3(1, 1, 1) * ($1))")
	e = _sub(_sub(e, "\\bmix\\(", "lerp("), "\\bspow\\(", "pow(")
	var ex := Expression.new()
	var err := ex.parse(e, PackedStringArray(vars.keys()))
	var out: Variant = ex.execute(vars.values(), null, false) if err == OK else null
	if err != OK or ex.has_execute_failed():
		_check(false, "shader statement runs: %s (%s)" % [glsl, ex.get_error_text()])
		return 0.0
	return out


# `vars` after the block has run on them, `live` included. A gate at zero leaves them alone, as the shader does.
func _exec(block: Dictionary, vars: Dictionary) -> Dictionary:
	var out := vars.duplicate()
	out["live"] = _eval(block["gate"], out)
	if float(out["live"]) <= 0.0:
		return out
	var line := RegEx.create_from_string("^(?:(?:float|vec3)\\s+)?(\\w+)\\s*([*+]?)=\\s*(.+)$")
	for raw in _sub(_sub(block["body"], "//[^\\n]*", ""), "\\s+", " ").split(";", false):
		var stmt := String(raw).strip_edges()
		if stmt.is_empty():
			continue
		var m := line.search(stmt)
		if m == null:
			_check(false, "shader statement is understood: %s" % stmt)
			continue
		var value: Variant = _eval(m.get_string(3), out)
		match m.get_string(2):
			"*": value = out[m.get_string(1)] * value
			"+": value = out[m.get_string(1)] + value
		out[m.get_string(1)] = value
	return out


func _v(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)


func _top(v: Vector3) -> float:
	return v[v.max_axis_index()]


# 0 a pure colour, 1 white
func _white(v: Vector3) -> float:
	return v[v.min_axis_index()] / maxf(_top(v), 0.0001)


# `block` with Reduce Flashing on: every variable comes out as it went in.
func _calm_is_main(block: Dictionary, vars: Dictionary) -> bool:
	var v := vars.duplicate()
	v["fx_calm"] = 1.0
	var out := _exec(block, v)
	for k in v:
		if out[k] != v[k]:
			return false
	return float(out["live"]) == 0.0


# ---------------------------------------------------------------- 1 to 3: the lights and the switch

# The drawn rows after a step, each with the event it came from ([event, row]).
func _rows(fx: FX) -> Array:
	var out: Array = []
	for e in fx._lev:
		if fx.now - float(e[1]) >= 0.0:
			out.append([e, fx._ev_rows[out.size()]])
	return out


func _pool_state(fx: FX) -> Array:
	var out: Array = []
	for l: OmniLight3D in fx._lpool + fx._tpool:
		out.append([l.visible, l.position, l.light_energy, l.light_color, l.light_specular, l.omni_range, l.shadow_enabled]
			if l.visible else [false])
	return out


func _drawn_nodes(fx: FX) -> int:
	return fx.find_children("*", "GeometryInstance3D", true, false).size()


func _check_lights() -> void:
	var on := _make_stage(true)
	var off := _make_stage(false)
	var old6 := _make_stage(true, false, "0")
	var fon: FX = on["fx"]
	var foff: FX = off["fx"]
	var f6: FX = old6["fx"]
	_check(fon.visual_pilot_c and not foff.visual_pilot_c, "VS_VISUAL_PILOT_C=0 turns the pilot off; unset leaves it on")
	_check(fon.perf6 and not f6.perf6 and f6.visual_pilot_c, "the pilot is independent of VS_LOSSLESS_PERF6")
	for st in [on, off, old6]:
		_six_guns(st)
	var same_count := true
	var same_energy := true
	var same_nodes := true
	var same_perf6 := true
	var off_capped := true
	var seen := {}   # "G0".."T5" -> what its lights did
	for _i in 60:
		for f in [fon, foff, f6]:
			(f as FX).step(STEP)
		if _i % 3 == 0:
			same_nodes = same_nodes and _drawn_nodes(fon) == _drawn_nodes(foff)
		same_perf6 = same_perf6 and _pool_state(fon) == _pool_state(f6)
		var a := _rows(fon)
		var b := _rows(foff)
		if a.size() != b.size():
			same_count = false
			continue
		for k in a.size():
			var e: Array = a[k][0]
			var row: Array = a[k][1]
			var was: Array = b[k][1]
			same_energy = same_energy and row[1] == was[1] and row[3] == was[3] and row[5] == was[5]
			off_capped = off_capped and float(was[7]) <= 2.2
			if e.size() <= 13 or int(e[5]) == 3:
				continue
			var lane := clampi(roundi((e[0] as Vector3).z / LANE + 2.5), 0, 5)
			var who := ("G%d" if (e[0] as Vector3).x < 0.0 else "T%d") % lane
			var s: Dictionary = seen.get_or_add(who, {"spec": 0.0, "whiter": 0.0, "slide": 0.0, "cooled": false})
			var age: float = fon.now - float(e[1])
			s["spec"] = maxf(s["spec"], row[7])
			s["whiter"] = maxf(s["whiter"], _white(_v(row[2])) - _white(_v(was[2])))
			s["slide"] = maxf(s["slide"], (row[0] as Vector3).distance_to(was[0]))
			if age > FX.HOT_LIGHT_S:
				s["cooled"] = s["cooled"] or (row[2] == e[14] and is_equal_approx(row[7], was[7]))
	_check(same_count and same_energy, "every light keeps its energy, reach and shadow with the pilot on (flash and SSIL budgets as before)")
	_check(same_nodes, "the pilot adds no drawn node through the volleys (zero extra draw calls)")
	_check(same_perf6, "VS_LOSSLESS_PERF6=0 and the default give identical pool and transit lights with the pilot on")
	_check(off_capped, "with VS_VISUAL_PILOT_C=0 no light passes the 2.2 specular of main")
	for i in GUNS.size():
		var s: Dictionary = seen.get("G%d" % i, {})
		if s.is_empty():
			_check(false, "%s's %s books a hot muzzle light" % [GUNS[i][0], GUNS[i][2]])
			continue
		_check(float(s["spec"]) > 2.3 and float(s["spec"]) <= FX.HOT_SPEC_HEAVY and float(s["whiter"]) > 0.05 and s["cooled"],
			"%s muzzle light ignites whiter (+%.2f) with glint %.2f, then cools to its colour" % [GUNS[i][0], s["whiter"], s["spec"]])
	_check_recoil(fon)
	_check_hull_light(fon)

	# the switch reaches every material as a uniform, and never as other shader text
	var trail_mats: Array = []
	for f in [fon, foff]:
		var p := {"lk": "torp", "k": 1.0, "eng": Color(1.0, 0.6, 0.3), "seed": 0.5, "faction": "sunward"}
		WEAP._kit_trail_start(f, p, {"trail": 0})
		trail_mats.append((p["trail"]["mi"] as MeshInstance3D).material_override)
	var pairs := {
		"ignite": [WEAP._weapon_burst_material(fon, "flash"), WEAP._weapon_burst_material(foff, "flash")],
		"molten": [WEAP.hull_impact_material(fon, "weapons/macro/flash_"), WEAP.hull_impact_material(foff, "weapons/macro/flash_")],
		"bolt_heat": [fon.pools["stk"].mi.material_override, foff.pools["stk"].mi.material_override],
		"core_heat": trail_mats,
		"punch": [CAGE.material(fon, 0), CAGE.material(foff, 0)],
	}
	for key in pairs:
		var hot := pairs[key][0] as ShaderMaterial
		var cold := pairs[key][1] as ShaderMaterial
		_check(float(hot.get_shader_parameter(key)) >= 1.0 and not cold.get_shader_parameter(key)
			and hot.shader.code == cold.shader.code, "%s is on with the pilot, 0 without, over one shader text" % key)
	for st in [on, off, old6]:
		await _free_stage(st)


# These bare boxes have no hard points, so their guns sit on the end face. A real deck gun's normal points up.
func _check_recoil(fx: FX) -> void:
	for row in [["a deck gun", "macro", Vector3.UP, -WEAP.RECOIL_GLARE], ["a gun in the hull's side", "macro", Vector3.RIGHT, 0.0],
			["a beam", "lance", Vector3.UP, 0.0]]:
		fx._lev.clear()
		var muzzle := Vector3(3, 2, 1)
		var event := fx.light(muzzle + Vector3.UP, fx.now, 0.3, 7.8, Color(1.0, 0.6, 0.3), 1, 22.0)
		var far := fx.light(muzzle + Vector3.RIGHT * 30.0, fx.now, 0.3, 7.8, Color(1.0, 0.6, 0.3), 1, 22.0)
		WEAP._recoil_glare(fx, 0, muzzle, row[2], Vector3.RIGHT, 1.0, Color(1.0, 0.5, 0.2), row[1], true)
		fx.step(0.02)
		var start: Vector3 = fx._ev_rows[0][0]
		fx.step(FX.HOT_LIGHT_S)
		var moved: Vector3 = (fx._ev_rows[0][0] as Vector3) - (event[0] as Vector3)
		_check(start.is_equal_approx(event[0]) and moved.is_equal_approx(Vector3(row[3], 0, 0)) and far.size() == 13,
			"%s's glare runs %.1f along the bore as it cools, and lights off the muzzle are left alone" % [row[0], moved.x])


# One heavy battery alone (six at once spend the flash budget, and a softened light stays main's).
func _check_hull_light(fx: FX) -> void:
	fx._lev.clear()
	fx.volley("G0", "battery", "T0", {"weapon_id": "hbattery", "shots": [true], "hits": [{"shield": 0, "hull": 14, "section": "mid"}]})
	var wound: Array = []
	for _i in 60:
		fx.step(STEP)
		for er in _rows(fx):
			if er[0].size() > 13 and int(er[0][5]) == 0 and (er[0][0] as Vector3).x > 0.0:
				wound.append([er[1][7], er[1][2], (er[1][0] as Vector3).distance_to(er[0][0]), er[0][4]])
	_check(wound.size() > 2 and float(wound[0][0]) > 2.3 and _white(_v(wound[0][1])) > _white(_v(wound[0][3]))
		and wound[-1][1] == wound[0][3] and wound.all(func(r) -> bool: return is_zero_approx(r[2])),
		"a heavy battery's hull hit lights the wound molten, stays on it, and cools to the hit's colour")


# Low has 8 lights. Seven bright ones leave one slot for two equal lights, and the nearer (red) takes it. Its glare slides
# it behind the other (blue), which must not cost it the slot it has on main.
func _check_slot_order() -> void:
	for perf6 in ["", "0"]:
		var kept: Array = []
		for pilot in [true, false]:
			var st := _make_stage(pilot, false, perf6, "low")
			var fx: FX = st["fx"]
			var eye := (st["cam"] as Camera3D).global_position
			var away := -eye.normalized()
			for i in fx._lpool.size() - 1:
				fx.light(eye + away * 90.0, fx.now, 1.0, 7.0, Color.WHITE, 1)
			var red := fx.light(eye + away * 100.0, fx.now, 1.0, 4.0, Color.RED, 1)
			fx.light(eye + away * 101.0, fx.now, 1.0, 4.0, Color.BLUE, 1)
			fx.hot_light(red, Color.RED, Color.RED, FX.HOT_SPEC, away * 2.0)
			fx.step(FX.HOT_LIGHT_S)
			fx.step(STEP)
			kept.append(fx._lpool.map(func(l: OmniLight3D) -> Color: return l.light_color if l.visible else Color.BLACK))
			await _free_stage(st)
		_check(kept[0] == kept[1] and kept[1].count(Color.RED) == 1 and not kept[1].has(Color.BLUE),
			"a full Low pool keeps the lights main keeps, however far a glare slides%s" % (" (VS_LOSSLESS_PERF6=0)" if perf6 == "0" else ""))


# What the lit smoke cards were last given (their nearest lights' places and colours).
func _smoke_state(fx: FX) -> Array:
	return [fx._smoke_last_lpos, fx._smoke_last_lcol, fx._smoke_gain_last]


# Everything a redraw must leave alone: the clock, the steps taken, the booked events and the random stream.
func _clock_state(fx: FX) -> Array:
	return [fx.now, fx.step_count, fx._lev.duplicate(true), fx.rng.state, fx.flash_log.size()]


# Reduce Flashing draws main's lights exactly: from the first frame, and from the moment it is turned on mid-shot. Settings
# pauses the game, so that moment comes before any step.
func _check_calm_lights() -> void:
	for quality in ["max", "low"]:
		for perf6 in ["", "0"]:
			await _calm_run(quality, perf6, true)
		await _calm_run(quality, "", false)


func _calm_run(quality: String, perf6: String, mid_shot: bool) -> void:
	var on := _make_stage(true, not mid_shot, perf6, quality)
	var off := _make_stage(false, not mid_shot, perf6, quality)
	var fon: FX = on["fx"]
	var foff: FX = off["fx"]
	var who := "%s%s" % [quality, ", VS_LOSSLESS_PERF6=0" if perf6 == "0" else ""]
	_six_guns(on)
	_six_guns(off)
	var same := true
	var same_slots := true
	var stays_cool := true
	var lit := 0
	for i in 50:
		if mid_shot and i == 9:   # muzzles lit, rounds in flight
			await _paused_switch(fon, foff, who)
		fon.step(STEP)
		foff.step(STEP)
		if mid_shot and i < 9:
			for k in fon._lpool.size():
				same_slots = same_slots and fon._lpool[k].visible == foff._lpool[k].visible \
					and fon._lpool[k].light_energy == foff._lpool[k].light_energy
			continue
		same = same and _pool_state(fon) == _pool_state(foff) and _smoke_state(fon) == _smoke_state(foff)
		for l: OmniLight3D in fon._lpool:
			if l.visible:
				lit += 1
				same = same and l.light_specular <= FX.LIGHT_SPEC_CALM_CAP
		var calm := _pool_state(fon)   # the last step drew no heat, so switching it off and on in a pause has none to give back
		for v in [false, true]:
			fon.reduce_flashing = v
			stays_cool = stays_cool and _pool_state(fon) == calm
	_check(stays_cool, "after a calm step, switching Reduce Flashing off and on in a pause heats no light (%s)" % who)
	_check(same and lit > 0, "Reduce Flashing %s (%s): every step draws main's lights to the bit, glint at most 0.5" % [
		"turned on mid-shot" if mid_shot else "at spawn", who])
	if mid_shot:
		_check(same_slots, "the pilot fills the same light slots in the same order as main (%s)" % who)
	await _free_stage(on)
	await _free_stage(off)


# Reduce Flashing turned on, off and on again in a paused game: no step runs, so the switch itself must redraw the lights.
func _paused_switch(fon: FX, foff: FX, who: String) -> void:
	paused = true
	var hot := _pool_state(fon)
	var hot_smoke := _smoke_state(fon)
	var clock := _clock_state(fon)
	var glint := 0.0
	var hotter := 0
	for k in fon._lpool.size():
		if fon._lpool[k].visible and fon._lpool[k].light_specular > foff._lpool[k].light_specular:
			hotter += 1
			glint = maxf(glint, fon._lpool[k].light_specular)
	fon.reduce_flashing = true
	foff.reduce_flashing = true
	await process_frame
	await process_frame
	_check(hotter > 0 and _pool_state(fon) == _pool_state(foff),
		"Reduce Flashing in a paused game (%s): %d hot lights (glint %.2f) go to main's place, energy, colour and glint before any step" % [who, hotter, glint])
	_check(_smoke_state(fon) == _smoke_state(foff), "and the smoke beside them is lit as main's (%s, %d cards)" % [who, fon._smoke_nodes.size()])
	fon.reduce_flashing = false
	foff.reduce_flashing = false
	_check(_pool_state(fon) == hot and _smoke_state(fon) == hot_smoke, "turned off again before a step, the hot lights are back to the bit (%s)" % who)
	fon.reduce_flashing = true
	foff.reduce_flashing = true
	_check(_pool_state(fon) == _pool_state(foff) and _clock_state(fon) == clock,
		"the switch moves no clock, books or changes no event and draws no random number (%s)" % who)
	paused = false


# ---------------------------------------------------------------- 2: ignition

func _check_ignition() -> void:
	var st := _make_stage(true)
	var fx: FX = st["fx"]
	var mat := WEAP._weapon_burst_material(fx, "flash")
	var block := _block(mat.shader.code, "float heart = smoothstep(ignite_band.x")
	var card := {"ignite": mat.get_shader_parameter("ignite"), "ignite_band": mat.get_shader_parameter("ignite_band"),
		"ignite_reach": mat.get_shader_parameter("ignite_reach"), "fx_calm": 0.0, "softened": 0.0, "age": 0.05,
		"gas": Color(0.8, 0.8, 0.8, 0.55), "UV": Vector2(0.02, 0.0)}
	for faction in CAGE.RING_TONES:
		var tint: Vector3 = _v(CAGE.RING_TONES[faction][0]) * 1.6
		var gain := {}
		var ok := true
		for power in [2.4, 3.8, 5.5]:   # organic, light and heavy muzzles
			card["power"] = power
			card["ALBEDO"] = tint * power
			card["UV"] = Vector2(0.02, 0.0)
			var heart: Vector3 = _exec(block, card)["ALBEDO"]
			card["UV"] = Vector2(0.30, 0.0)
			var sheath: Vector3 = _exec(block, card)["ALBEDO"]
			gain[power] = _white(heart) - _white(tint)
			ok = ok and _white(sheath) < _white(tint) and _top(heart) <= _top(tint * power) * 1.15 + 0.001
		_check(ok and gain[5.5] > gain[3.8] and gain[3.8] > gain[2.4] and gain[2.4] > 0.0 and _white(tint) + gain[5.5] > 0.99,
			"%s heavy flash has a white heart in a deeper %s sheath, lighter guns less (%.2f, %.2f, %.2f)" % [
				faction, faction, gain[2.4], gain[3.8], gain[5.5]])
	card["UV"] = Vector2(0.02, 0.0)
	var held := card.duplicate()
	held["softened"] = 1.0   # a flash the budget refused
	var late := card.duplicate()
	late["age"] = 0.75
	_check(_calm_is_main(block, card) and _exec(block, held)["ALBEDO"] == held["ALBEDO"]
		and (_exec(block, late)["ALBEDO"] as Vector3).is_equal_approx(late["ALBEDO"]),
		"Reduce Flashing, a refused flash and the cooled gas past 0.7 of its life keep main's colour")
	for kind in WEAP.IGNITE:
		if (kind as String).begins_with("lw_"):
			_check(ResourceLoader.exists(WEAP.WATLAS_DIR + "%s/%s_color.png" % [kind, kind]), "%s ignites an authored atlas" % kind)
	var batch = WEAP._burst_batch(fx, "flash", WEAP.SOFT_FLASH_POWER, 0.0)
	_check(batch != null, "crowded volleys still batch the ignited flash")
	await _free_stage(st)


# ---------------------------------------------------------------- 4: the cage

func _check_shield() -> void:
	var st := _make_stage(true)
	var fx: FX = st["fx"]
	_add_ship(st, "A", "sunward", Vector3(-36, 0, 0))
	_add_ship(st, "B", "meridian", Vector3(36, 0, 0), true)
	var B = fx.ship("B")
	var mat: ShaderMaterial = B._shield_mat
	var code := mat.shader.code
	var tier_block := _block(code, "tier = 0.55")
	var pinch_block := _block(code, "float pin = ")
	# what the ship's own shield is really told by each weapon: strength and life
	var ladder: Array = []
	for gun in [["flak", "flak"], ["battery", "turret"], ["battery", "hbattery"], ["lance", "lance"], ["torp", "torp"]]:
		for i in 6:
			B._hitw[i] = Vector4.ZERO
		fx.volley("A", gun[0], "B", {"weapon_id": gun[1], "shots": [true], "hits": [{"shield": 14, "hull": 0, "section": "mid"}]})
		var hit := Vector4.ZERO
		for _i in 130:
			fx.step(STEP)
			for w: Vector4 in B._hitw:
				if w.x > hit.x:
					hit = w
			if hit.x > 0.0:
				break
		var v := {"punch": mat.get_shader_parameter("punch"), "ring_power": mat.get_shader_parameter("ring_power"), "fx_calm": 0.0,
			"S": hit.x, "life": hit.y, "ring": 1.2, "crest": 0.0, "wv": Color(0.8, 0.5, 0.2, 0.3), "m": 1.0, "fade": 0.8, "tier": 0.0}
		var r := _exec(tier_block, v)
		var p := {"punch": 1.0, "fx_calm": 0.0, "tier": r["tier"], "cuv": Vector2(0.03, 0.0), "pinch": 0.0, "splash": 1.0,
			"age": 0.02, "side": 1.0}
		var point: float = _exec(pinch_block, p)["pinch"]
		p["cuv"] = Vector2(0.5, 0.0)
		var wide: float = _exec(pinch_block, p)["pinch"]
		p["cuv"] = Vector2(0.03, 0.0)
		p["age"] = 0.16
		ladder.append({"gun": gun[1], "S": hit.x, "tier": r["tier"], "ring": float(r["ring"]) * minf(hit.x, 1.8), "main": 1.2 * minf(hit.x, 1.8),
			"pinch": point, "tight": wide == 0.0 and float(_exec(pinch_block, p)["pinch"]) == 0.0})
		_check(hit.x > 0.0 and _calm_is_main(tier_block, v) and _calm_is_main(pinch_block, p),
			"%s: a real shield hit (strength %.2f, %.2f s) gives tier %.2f, and main's wave under Reduce Flashing" % [gun[1], hit.x, hit.y, r["tier"]])
		for _i in 30:
			fx.step(0.1)
	var rises := true
	for i in range(1, ladder.size() - 1):   # flak, light gun, heavy battery, lance; the torpedo shares the lance's top rung
		rises = rises and float(ladder[i]["ring"]) > float(ladder[i - 1]["ring"]) and float(ladder[i]["pinch"]) >= float(ladder[i - 1]["pinch"])
	var flak: Dictionary = ladder[0]
	var heavy: Dictionary = ladder[2]
	var lance: Dictionary = ladder[3]
	var torp: Dictionary = ladder[4]
	_check(rises and float(heavy["tier"]) > float(flak["tier"]) + 0.3 and float(lance["tier"]) > float(heavy["tier"]) + 0.2
		and float(torp["tier"]) >= float(lance["tier"]) - 0.02, "light flak, heavy battery and capital lance or torpedo stand on separate rungs")
	_check(float(lance["ring"]) / float(flak["ring"]) > 1.5 * float(lance["main"]) / float(flak["main"]),
		"the ladder is at least 1.5 times as steep as main's (lance to flak %.1f, was %.1f)" % [
			float(lance["ring"]) / float(flak["ring"]), float(lance["main"]) / float(flak["main"])])
	_check(float(torp["pinch"]) > 2.0 and float(flak["pinch"]) < 0.5 and ladder.all(func(r) -> bool: return r["tight"]),
		"the white pinch is a point (nothing at half the splash), gone by 0.16 s, and strong only for heavy hits")

	# six factions, two tones each
	var tone_block := _block(code, "vec3 tone = ")
	var tones := {}
	for faction in CAGE.RING_TONES:
		var m := ShaderMaterial.new()
		m.shader = mat.shader
		CAGE.ring_tone(m, faction)
		var col := Vector3(1.0, 0.9, 0.95) * 2.2
		var v := {"punch": m.get_shader_parameter("punch"), "fx_calm": 0.0, "ring_crest": m.get_shader_parameter("ring_crest"),
			"ring_wake": m.get_shader_parameter("ring_wake"), "crest": 0.9, "lit": 0.8, "col": col, "C": col, "style": 0}
		var crest: Vector3 = _exec(tone_block, v)["C"]
		v["crest"] = 0.0
		var wake: Vector3 = _exec(tone_block, v)["C"]
		var unlit := v.duplicate()
		unlit["lit"] = 0.0
		tones[faction] = [crest.normalized(), wake.normalized()]
		_check((v["ring_crest"] as Vector3).is_normalized() and crest.normalized().distance_to(wake.normalized()) > 0.08
			and crest.length() <= col.length() * 1.001 and _exec(tone_block, unlit)["C"] == col and _calm_is_main(tone_block, v),
			"%s: crest and wake differ, never brighter than the shield's colour, only where a hit lights it" % faction)
	var nearest := INF
	for a in tones:
		for b in tones:
			if a != b:
				nearest = minf(nearest, (tones[a][0] as Vector3).distance_to(tones[b][0]) + (tones[a][1] as Vector3).distance_to(tones[b][1]))
	_check(nearest > 0.2, "all six factions' waves tell apart (closest pair %.2f)" % nearest)
	var hue := func(faction: String) -> Vector3: return tones[faction][0]
	_check(hue.call("sunward").x > hue.call("sunward").z and hue.call("hullbreakers").x > hue.call("hullbreakers").y * 1.2
		and hue.call("meridian").z > hue.call("meridian").x and hue.call("glasswrights").y > hue.call("glasswrights").x
		and hue.call("eclipse").z > hue.call("eclipse").y * 1.2 and hue.call("chorus").y > hue.call("chorus").z,
		"gold, ember, cyan steel, teal, violet and jade each lead with their own channel")
	for i in CAGE.FACTIONS.size():
		var crest_c: Color = CAGE.RING_TONES[CAGE.FACTIONS[i]][0]
		_check((CAGE.material(fx, i).get_shader_parameter("ring_crest") as Vector3).is_equal_approx(_v(crest_c).normalized()),
			"the live %s cage carries its own ring" % CAGE.FACTIONS[i])

	# the break
	var flare_block := _block(code, "add *= ")
	var b := {"punch": 1.0, "fx_calm": 0.0, "add": 0.9, "hot": 0.0, "pinch": 0.0, "open_burst": 0.8, "ba": 0.03}
	var flare := _exec(flare_block, b)
	_check(float(flare["add"]) > 1.4 * 0.9 and float(flare["hot"]) > 0.3 and float(flare["pinch"]) > 0.8 and _calm_is_main(flare_block, b),
		"a shield break flares %.1f times as hard with a white heart, and as main under Reduce Flashing" % (float(flare["add"]) / 0.9))
	await _free_stage(st)


# ---------------------------------------------------------------- 5: rounds and hull hits

func _check_ordnance() -> void:
	var st := _make_stage(true)
	var fx: FX = st["fx"]
	var bolt := _block((fx.pools["stk"].mi.material_override as ShaderMaterial).shader.code, "nose * 0.85")
	var trail := _block(WEAP.kit_trail_shader_code(), "vec3(peak) * exp(")
	for faction in CAGE.RING_TONES:
		var tint: Vector3 = _v(CAGE.RING_TONES[faction][0]) * 6.0
		var peak := _top(tint)
		var v := {"bolt_heat": 1.0, "fx_calm": 0.0, "vUv": Vector2(0.97, 0.0), "peak": peak,
			"hot": tint.lerp(Vector3.ONE * peak, 0.42), "sheath": tint, "core_w": 0.3}
		var nose := _exec(bolt, v)
		v["vUv"] = Vector2(0.1, 0.0)
		var tail := _exec(bolt, v)
		_check(_white(nose["hot"]) > _white(v["hot"]) and _top(nose["hot"]) <= peak + 0.001 and float(nose["core_w"]) > 0.3
			and nose["sheath"] == tint and _white(tail["sheath"]) < _white(tint) and tail["hot"] == v["hot"] and _calm_is_main(bolt, v),
			"%s bolt: white nose, own colour amidships, deeper wake, none of it under Reduce Flashing" % faction)
		var eng: Vector3 = _v(CAGE.RING_TONES[faction][0])
		var t := {"core_heat": 1.0, "fx_calm": 0.0, "vCol": eng, "x": 0.0, "s": 0.03, "col": eng, "hot": eng * 0.5}
		var head := _exec(trail, t)
		t["s"] = 0.38
		t["col"] = eng.lerp(Vector3(0.30, 0.38, 0.60), 0.77)
		var body := _exec(trail, t)
		t["s"] = 0.9
		var end := _exec(trail, t)
		_check(_white(head["hot"]) > 0.95 and _top(head["hot"]) > _top(eng) and body["hot"] == t["hot"]
			and (body["col"] as Vector3).distance_to(eng * 0.85) < (t["col"] as Vector3).distance_to(eng * 0.85)
			and end["col"] == t["col"] and end["hot"] == t["hot"] and _calm_is_main(trail, t),
			"%s torpedo wake: white at the nozzle, its own colour through the body, main's cold tail" % faction)
	_add_ship(st, "A", "sunward", Vector3.ZERO)
	fx.step(STEP)
	var wakes: Array = root.find_children("*", "MeshInstance3D", true, false).map(func(n) -> Material: return n.material_override).filter(
		func(m) -> bool: return m is ShaderMaterial and m.shader.code == SH.ship_trail_code(FX_SHIP.TRAIL_PTS))
	_check(SH.ship_trail_code(FX_SHIP.TRAIL_PTS).contains("uniform float core_heat = 0.0;")
		and wakes.all(func(m) -> bool: return m.get_shader_parameter("core_heat") == null), "ships' engine wakes stay on main's look")

	var molten := _block(WEAP.hull_impact_material(fx, "weapons/macro/flash_").shader.code, "vec3 melt = ")
	for faction in WEAP.HIT_HEART:
		var row: Array = WEAP.HIT_HEART[faction]
		var peak: float = row[1]
		var tint := _v(row[0]) * _v(row[0]) * _v(row[0])   # the hit's own colour: the heart's, deeper
		var v := {"molten": 1.0, "softened": 0.0, "fx_calm": 0.0, "extent": 12.0, "age": 0.1, "luminance": 0.95, "thick": Color(0, 0, 0.9),
			"impact_heart": _v(row[0]), "impact_peak": peak, "ALBEDO": tint * peak / _top(tint)}
		var heart: Vector3 = _exec(molten, v)["ALBEDO"]
		v["luminance"] = 0.4
		var skin: Vector3 = _exec(molten, v)["ALBEDO"]
		v["luminance"] = 0.95
		var small := v.duplicate()
		small["extent"] = 5.0
		var held := v.duplicate()
		held["softened"] = 1.0
		_check(_white(heart) > _white(tint) + 0.1 and _top(heart) <= peak + 0.001 and _white(skin) <= _white(tint)
			and _exec(molten, small)["ALBEDO"] == v["ALBEDO"] and _exec(molten, held)["ALBEDO"] == v["ALBEDO"] and _calm_is_main(molten, v),
			"%s heavy hit: molten heart under its %.1f peak in a deeper skin; light, softened and calm hits as main" % [faction, peak])
	await _free_stage(st)


# ---------------------------------------------------------------- 6: the bank

func _check_bank() -> void:
	var st := _make_stage(true)
	var fx: FX = st["fx"]
	_add_ship(st, "A", "sunward", Vector3(-36, 0, 0), true)
	_add_ship(st, "B", "glasswrights", Vector3(36, 0, 0), true)
	var bank: Dictionary = BUILD_ASSETS.collect_production_shaders()
	HULL.reset_late()   # the bank builds every shader there is; the watch is for what a fight builds after its warm-up
	await fx.warmup(st["cam"], 0)
	var live := {
		"weapon flipbook": WEAP._weapon_burst_material(fx, "flash").shader.code,
		"gas flipbook": WEAP._weapon_gas_material(fx, "lw_muzzle_pop").shader.code,
		"streaks": (fx.pools["stk"].mi.material_override as ShaderMaterial).shader.code,
		"kit trail": WEAP.kit_trail_shader_code(),
		"hull impact": WEAP.hull_impact_material(fx, "weapons/macro/flash_").shader.code,
		"shield cage": (fx.ship("B")._shield_mat as ShaderMaterial).shader.code,
	}
	var misses: Array = live.keys().filter(func(k) -> bool: return not bank.has(live[k]))
	_check(misses.is_empty(), "all %d live shaders are in the %d-entry production bank (misses: %s)" % [live.size(), bank.size(), str(misses)])
	for code in live.values():
		var sh := Shader.new()
		sh.code = code
		_check(not sh.get_shader_uniform_list().is_empty(), "a bank shader compiles (%d characters)" % (code as String).length())
	for gun in [["battery", "hbattery"], ["lance", "lance"], ["torp", "torp"], ["gauss", "gauss"], ["flak", "flak"]]:
		for hit in [{"shield": 12, "hull": 0, "section": "mid"}, {"shield": 0, "hull": 12, "section": "mid"}]:
			fx.volley("A", gun[0], "B", {"weapon_id": gun[1], "shots": [true], "hits": [hit]})
	fx.ship("B").shield_break(fx, 0)
	for _i in 60:
		fx.step(0.05)
	_check(fx.late_shader_count() == 0, "no shader compiles late over guns, shields, a break and torpedoes (%s)" % str(fx.late_shader_names()))
	await _free_stage(st)


func _run() -> void:
	OS.add_logger(_log)
	await _check_lights()
	await _check_slot_order()
	await _check_calm_lights()
	await _check_ignition()
	await _check_shield()
	await _check_ordnance()
	await _check_bank()
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	OS.remove_logger(_log)
	_check(_log.errors.is_empty(), "no Godot runtime or shader error (got %d: %s)" % [_log.errors.size(), str(_log.errors.slice(0, 6))])
	print("VISUAL_PILOT_C_4352 failures=%d" % failures)
	quit(1 if failures else 0)
