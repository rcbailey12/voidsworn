extends SceneTree
# Issue 4843 (BLENDER-10X Stage 1B): the side-sun, high-contrast trial, off unless VS_STAGE1_LIGHT=1.
#    1 off            nothing set (or 0, blank, any other word): the sun, the shadow blur, the AO floor, SSIL, the front fill, the
#                     seeded sky and the text of every hull shader are the shipped ones
#    2 rig            on: the key stands at 110 degrees and still 14 degrees up (R596), shadow blur 0.6, AO floor 0.15, High SSIL
#                     always on at Max and never below it, 40 percent of the front fill, AgX kept
#    3 azimuth        VS_SUN_AZIMUTH holds 90 to 115, works alone and moves nothing else; a word or a blank is no angle
#    4 Hollow Sun     the visible Sun turns with the key and keeps its height, size and the rest of the seeded sky; a pinned pose wins
#    5 bake           a hull baked with the trial on is the hull baked with it off
#    6 text           both skins of every faction compile, the intact fragment sits word for word in the damaged one, and only
#                     Chorus and Glasswright skins gain more than the power switch
#    7 Chorus         wet folds, dry ridges, scatter, and warm light through grazing edges only
#    8 Glasswrights   always opaque; the second layer is read where Snell's law puts it; ribs, rough and shut-in glass stay out of it;
#                     a rainbow at the rim; two highlights; steady stones far away; no bad number at any angle
#    9 blackout       fx_power 0 puts out the whole fragment of hull and parts, intact and damaged; the wreck's own switch reaches it
# A row that reads a shader runs twice: on the live text it must hold, and on a copy with the named mistake planted it must fail.
# The maths is the live materials' own text on the CPU (tools/ci/vertex_probe.gd). The headless renderer still parses every shader,
# so a GLSL error shows here (row 6 proves it does). What the picture looks like is judged on the PC, never here.
# Run: godot --headless --path godot --script res://render/test/stage1_living_shaders_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const SURF := preload("res://render/look_hull_surface.gd")
const LOOK := preload("res://render/look.gd")
const RIM := preload("res://render/look_rim.gd")
const SKY := preload("res://world/world_sky.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BENT := preload("res://render/look_bent_normal.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const FLAG := "VS_STAGE1_LIGHT"
const AZIMUTH := "VS_SUN_AZIMUTH"
const FACTIONS := {"sunward": "V15_37", "hullbreakers": "C14s_23", "meridian": "H7_23", "glasswrights": "I15_11", "chorus": "B16_23",
	"eclipse": "D9_23"}
const LIVING := ["chorus", "glasswrights"]
const HEAD_ON := Vector3.BACK


class ErrorCapture:
	extends Logger
	var errors: Array[String] = []
	var lock := Mutex.new()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type != ERROR_TYPE_WARNING:
			lock.lock()
			errors.append("%s:%d %s %s" % [file, line, code, rationale])
			lock.unlock()

	# Empties the list and returns how many errors it held.
	func take() -> int:
		lock.lock()
		var n := errors.size()
		errors.clear()
		lock.unlock()
		return n


# The repo's GLSL runner with what these skins add: vector maths, derivatives of a chosen size and texels by sampler.
# whole = false runs the hull's own part of fragment(), to the end of its glow. whole = true runs all of it, without its loops over
# wound mouths, which do nothing on a hull that has none.
class Lens:
	extends "res://tools/ci/vertex_probe.gd"
	var maps := {}
	var px := 0.001          # how far one pixel steps across the grain tile, and a hundredth of it across the UV
	var stones: Array = []   # every place the second layer was read at
	var panes: Array = []    # every UV the glow map was read at
	static var read := {}    # not GPU: shader text -> its parsed fragment

	func _init(mat: ShaderMaterial, whole: bool) -> void:
		super(mat, {})
		var code := mat.shader.code
		var key := [code, whole]
		if not read.has(key):
			var text := _unlooped(_inside(code, "void fragment() {"))
			if not whole: text = text.substr(0, text.find("* hull_emission_energy;\n") + 25)
			read[key] = _parse(code.replace("void vertex()", "void vertex_stage()").replace("void fragment()", "void fragment_stage()") + "\nvoid vertex() {\n" + text + "\n}\n")
		_defines = read[key]["defines"]
		_funcs = read[key]["funcs"]
		_body = read[key]["body"]
		for row in mat.shader.get_shader_uniform_list():
			var value = mat.get_shader_parameter(row["name"])
			if row["type"] == TYPE_OBJECT: env[row["name"]] = str(row["name"])
			elif value is Transform3D: env[row["name"]] = Projection(value)
			elif value is Color: env[row["name"]] = Vector4(value.r, value.g, value.b, value.a)
			elif value != null and row["type"] != TYPE_PACKED_VECTOR4_ARRAY: env[row["name"]] = value
			elif value == null and row["type"] == TYPE_PROJECTION: env[row["name"]] = Projection.IDENTITY
			elif value == null and row["type"] == TYPE_BASIS: env[row["name"]] = Basis.IDENTITY
			elif value == null and row["type"] == TYPE_INT and not env.has(row["name"]):
				var set_to = RenderingServer.shader_get_parameter_default(mat.shader.get_rid(), row["name"])
				env[row["name"]] = set_to if set_to != null else 0

	# The text inside the braces that `head` opens.
	static func _inside(code: String, head: String) -> String:
		var at := code.find(head) + head.length()
		var depth := 1
		var end := at
		while depth > 0 and end < code.length():
			depth += 1 if code[end] == "{" else (-1 if code[end] == "}" else 0)
			end += 1
		return code.substr(at, end - at - 1)

	static func _unlooped(text: String) -> String:
		text = RegEx.create_from_string("//[^\\n]*").sub(text, "", true)
		var from := text.find("for (")
		while from >= 0:
			var open := text.find("{", from)
			var body := _inside(text.substr(from), text.substr(from, open + 1 - from))
			text = text.substr(0, from) + text.substr(open + body.length() + 2)
			from = text.find("for (")
		return text

	static func _each(v: Variant, f: Callable) -> Variant:
		if v is float: return f.call(v)
		if v is Vector2: return Vector2(f.call(v.x), f.call(v.y))
		return Vector3(f.call(v.x), f.call(v.y), f.call(v.z))

	# GLSL adds and takes a number to and from every part of a vector.
	func _apply(op: String, a: Variant, b: Variant) -> Variant:
		if op in ["+", "-"] and a is float and b is Vector3: a = Vector3.ONE * a
		elif op in ["+", "-"] and a is Vector3 and b is float: b = Vector3.ONE * b
		return super(op, a, b)

	func _call(name: String, a: Array) -> Variant:
		match name:
			"texture", "textureGrad":
				if a[0] == "hull_emission": panes.append(a[1])
				return maps.get(a[0], Vector4(1, 1, 1, 1))
			"stage_stone": stones.append(a[0])
			"dFdx", "fwidth": return Vector3(px, 0, 0) if a[0] is Vector3 else (Vector2(px * 0.01, 0) if a[0] is Vector2 else 0.0)
			"dFdy": return Vector3(0, px, 0) if a[0] is Vector3 else (Vector2(0, px * 0.01) if a[0] is Vector2 else 0.0)
			"dot": return a[0].dot(a[1])
			"cross": return a[0].cross(a[1])
			"sqrt": return sqrt(a[0])
			"inversesqrt": return 1.0 / sqrt(a[0])
			"determinant": return (a[0] as Basis).determinant()
			"mat3": if a[0] is Basis: return a[0]
			"normalize": if a[0].length_squared() == 0.0: return a[0] * NAN   # as a GPU does
			"fract": return _each(a[0], func(x: float) -> float: return x - floorf(x))
			"floor", "abs", "cos", "sin", "step", "min", "max", "clamp", "pow":
				if not (a[-1] is float and a[0] is float): return _wide(name, a)
				if name == "floor": return floorf(a[0])
				if name == "pow": return pow(a[0], a[1]) if a[0] >= 0.0 else NAN   # undefined below zero in GLSL
				if name == "step": return 0.0 if a[1] < a[0] else 1.0
			"refract":
				var cosi: float = a[1].dot(a[0])
				var k: float = 1.0 - a[2] * a[2] * (1.0 - cosi * cosi)
				return Vector3.ZERO if k < 0.0 else a[0] * a[2] - a[1] * (a[2] * cosi + sqrt(k))
		return super(name, a)

	func _wide(name: String, a: Array) -> Variant:
		var n := 2 if a[0] is Vector2 or a[-1] is Vector2 else 3
		var f: Array = []
		for i in n: f.append(_call(name, a.map(func(v: Variant) -> float: return v if v is float else v[i])))
		return _vec(f)


var failures := 0
var done := 0
var logger := ErrorCapture.new()
var world: Node3D
var note := ""


func _init() -> void:
	GUARD.arm(self, "stage1_living_shaders_check")
	OS.add_logger(logger)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok: failures += 1


# Holds on the live shader text and fails on the planted one. `row` is a Callable from a material to whether the row holds.
func _row(name: String, row: Callable, mat: ShaderMaterial, plants: Dictionary) -> void:
	note = ""
	var holds: bool = row.call(mat)
	_check(holds, name if holds or note.is_empty() else "%s (%s)" % [name, note])
	for what: String in plants:
		var bad := _planted(mat, plants[what])
		_check(bad != null and not row.call(bad), "%s: the row catches it when %s" % [name.get_slice(":", 0), what])


func _planted(mat: ShaderMaterial, swaps: Dictionary) -> ShaderMaterial:
	var code := mat.shader.code
	for from: String in swaps:
		if not code.contains(from):
			_check(false, "the planted mistake still finds its line: " + from)
			return null
		code = code.replace(from, swaps[from])
	var made := mat.duplicate() as ShaderMaterial
	made.shader = Shader.new()
	made.shader.code = code
	return made


func _trial(flag: Variant, azimuth: Variant = null) -> void:
	for pair in [[FLAG, flag], [AZIMUTH, azimuth]]:
		if pair[1] == null: OS.unset_environment(pair[0])
		else: OS.set_environment(pair[0], pair[1])


# ---------------------------------------------------------------- fixtures

func _tex(col: Color) -> ImageTexture:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


# Hull or parts paint as the glb importer makes it, through LOOK.hull() and with the AO floor of a hull in the scene.
func _paint(faction: String, role := "hull") -> BaseMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = "%s_%s" % [FACTIONS[faction], role]
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _tex(Color(0.4, 0.42, 0.45))
	var orm := _tex(Color(0.9, 0.5, 0.2))
	m.roughness_texture = orm
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.metallic = 1.0
	m.metallic_texture = orm
	m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	m.ao_enabled = true
	m.ao_texture = orm
	m.normal_enabled = true
	m.normal_texture = _tex(Color(0.5, 0.5, 1.0))
	m.emission_enabled = true
	m.emission = Color.BLACK
	m.emission_texture = _tex(Color(0.5, 0.3, 0.6))
	m.emission_energy_multiplier = 4.0
	var done_paint := LOOK.hull(m, faction, true) as BaseMaterial3D
	LOOK.ensure_ao_floor(done_paint)
	return done_paint


func _intact(faction: String, role := "hull") -> ShaderMaterial:
	return SURF.wrap(_paint(faction, role)) as ShaderMaterial


func _damaged(faction: String, role := "hull", fixed := false) -> ShaderMaterial:
	var mat := HULL.damage_material(_paint(faction, role), Transform3D.IDENTITY, {}, 9.5, faction == "chorus", fixed)
	HULL.set_v2(mat, BREACH.wound_of(faction))   # its own wound look, as a battle binds it
	return mat


# One texel of the live fragment. rough, metal and ao are what the maps hold; view points from the surface to the eye, in the
# surface's own frame. Leaves the probe in `last`.
var last: Lens
func _shade(mat: ShaderMaterial, rough: float, metal: float, ao: float, view := HEAD_ON, more := {}, whole := false) -> Dictionary:
	last = Lens.new(mat, whole)
	last.px = more.get("px", 0.001)
	last.maps = {"hull_color": Vector4(0.4, 0.42, 0.45, 1), "hull_rough": Vector4(ao, rough, metal, 1), "hull_metal": Vector4(ao, rough, metal, 1),
		"hull_ao": Vector4(ao, rough, metal, 1), "hull_normal": Vector4(0.5, 0.5, 1, 1), "hull_detail_albedo": Vector4(1, 1, 1, 0),
		"hull_detail_normal": Vector4(0.5, 0.5, 1, 1), "hull_emission": more.get("pane", Vector4(0, 0, 0, 1))}
	last.env["hull_metallic"] = 1.0   # the metal asked for is the metal the surface has, whatever LOOK's own scale is
	var out := last.run({"UV": Vector2(0.5, 0.5), "hull_tp_w": Vector3(0, 0, 1), "hull_tp_pos": more.get("at", Vector3(0.31, -0.17, 0.23)),
		"hull_color_v": Vector4(1, 1, 1, 1), "hull_slot": 7.0, "hull_tp_n": Vector3.BACK, "hull_tp_t": Vector3.RIGHT, "hull_tp_b": Vector3.UP,
		"MODEL_MATRIX": Projection.IDENTITY, "VIEW_MATRIX": Projection.IDENTITY, "FRONT_FACING": true, "VIEW": view.normalized(), "NORMAL": Vector3.BACK, "TANGENT": Vector3.RIGHT,
		"BINORMAL": Vector3.UP, "NORMAL_MAP": Vector3(0.5, 0.5, 1), "NORMAL_MAP_DEPTH": 1.0, "CLEARCOAT": 0.0, "CLEARCOAT_ROUGHNESS": 0.0, "ROUGHNESS": 1.0,
		"METALLIC": 0.0, "SPECULAR": 0.5, "AO": 1.0, "SSS_STRENGTH": 0.0, "EMISSION": Vector3.ZERO, "BACKLIGHT": Vector3.ZERO, "RIM": 0.0,
		"FRAGCOORD": Vector4(0, 0, 0.5, 1), "fx_hull_p": Vector3(1, 2, 3), "fx_hull_n": Vector3.BACK, "VERTEX": Vector3(0, 0, -100),
		"scene_t": 1.0, "fx_calm": 0.0, "fx_px": 0.001, "fx_flick": 1.0})
	if not last.trouble.is_empty():
		note = last.trouble
		out["trouble"] = last.trouble
	return out


static func _tilt(deg: float, toward := Vector3.RIGHT) -> Vector3:
	return Vector3.BACK * cos(deg_to_rad(deg)) + toward.normalized() * sin(deg_to_rad(deg))


static func _bearing(d: Vector3) -> float:
	return fposmod(rad_to_deg(atan2(d.x, -d.z)), 360.0)


static func _height(d: Vector3) -> float:
	return rad_to_deg(asin(d.normalized().y))


# ---------------------------------------------------------------- 1 to 3: the light rig

# The whole rig through LOOK.apply(), as a battle builds it.
func _rig(quality := "max") -> Dictionary:
	var stage := Node3D.new()
	world.add_child(stage)
	var env := Environment.new()
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	stage.add_child(key)
	stage.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": quality})
	var front := stage.get_node("LookFront") as DirectionalLight3D
	front.call("_light_wrecks")
	var fronts: Array = []
	for radius in [26.0, 90.0, 170.0]:
		front.call("_update_front_for_radius", radius)
		fronts.append(front.light_energy)
	var paint := _paint("sunward")
	var out := {"key": key.basis.z, "energy": key.light_energy, "colour": key.light_color, "blur": key.shadow_blur, "ssil": env.ssil_enabled, "ssil_quality": LOOK.ssil_quality(),
		"tonemap": env.tonemap_mode, "exposure": env.tonemap_exposure, "white": env.tonemap_white, "ambient": env.ambient_light_energy,
		"fill": fill.light_energy, "fronts": fronts, "wreck_front": (front.get_node("WreckFront") as DirectionalLight3D).light_energy, "front_spec": front.light_specular,
		"ao": paint.get_meta("look_ao_floor", -1.0), "ssil_step": LOOK.step_battle_ssil(env, quality, false, false, 0.0, 0.1)}
	stage.free()
	return out


func _check_rig() -> void:
	_trial(null)
	var plain := _rig()
	var shipped := -LOOK.V2_KEY_DIR.normalized()
	_check(LOOK.ship_look_v2_enabled() and not LOOK.stage1() and is_nan(LOOK.sun_azimuth()) and LOOK.sun_direction() == shipped
		and plain.key.is_equal_approx(shipped) and absf(_bearing(plain.key) - 135.0) < 0.01 and absf(_height(plain.key) - 14.0) < 0.02,
		"off: the key is the locked one, bearing %.2f, %.2f up" % [_bearing(plain.key), _height(plain.key)])
	_check(is_equal_approx(plain.blur, 1.6) and is_equal_approx(plain.ao, 0.4) and not plain.ssil and plain.ssil_step == 0.0
		and plain.ssil_quality == RenderingServer.ENV_SSIL_QUALITY_MEDIUM, "off: shadow blur %.2f, AO floor %.2f, SSIL medium and resting (%s, %.2f)" % [plain.blur, plain.ao, plain.ssil, plain.ssil_step])
	var share := RIM.front_response(170.0).x
	_check(is_equal_approx(plain.fronts[2], share * LOOK.key_energy()) and plain.fronts[0] > 0.0, "off: the front fill keeps its whole share (%.3f)" % plain.fronts[2])
	for word in ["0", "", "true", "2", " 1"]:
		_trial(word)
		_check(_rig() == plain, "off: VS_STAGE1_LIGHT=\"%s\" changes nothing" % word)

	_trial("1")
	var lit := _rig()
	_check(absf(_bearing(lit.key) - 110.0) < 0.01 and absf(_height(lit.key) - _height(plain.key)) < 0.001 and lit.key.x > 0.9,
		"rig: the key stands at 110 degrees, screen right, and still %.2f up (%.2f)" % [_height(lit.key), _bearing(lit.key)])
	var sun := LOOK.sun_direction()   # the reflections read this one, and nothing lifts it back to 14 degrees
	_check(absf(_bearing(sun) - 110.0) < 0.01 and absf(_height(sun) - _height(shipped)) < 0.001 and is_equal_approx(sun.length(), 1.0),
		"rig: the Sun the sky and the reflections read turns the same way, %.2f up" % _height(sun))
	_check(is_equal_approx(lit.blur, 0.6) and is_equal_approx(lit.ao, 0.15), "rig: shadow blur %.2f, AO floor %.2f" % [lit.blur, lit.ao])
	_check(lit.ssil and lit.ssil_step == 1.0 and lit.ssil_quality == RenderingServer.ENV_SSIL_QUALITY_HIGH, "rig: SSIL is on at rest at Max, at High")
	for quality in ["high", "low"]:
		var lower := _rig(quality)
		_check(not lower.ssil and lower.ssil_step == 0.0, "rig: quality %s has no SSIL" % quality)
	var cut := true
	for i in 3: cut = cut and is_equal_approx(lit.fronts[i], plain.fronts[i] * 0.4)
	_check(cut and is_equal_approx(lit.wreck_front, plain.wreck_front * 0.4), "rig: the front fill drops 60 percent near and far, on wrecks too %s" % [lit.fronts])
	var same := true
	for name in ["energy", "colour", "tonemap", "exposure", "white", "ambient", "fill"]: same = same and lit[name] == plain[name]
	_check(same and lit.tonemap == Environment.TONE_MAPPER_AGX, "rig: key strength, fill, ambient and the AgX curve are the shipped ones")

	for row in [["90", 90.0], ["97.5", 97.5], ["115", 115.0], ["135", 115.0], ["-40", 90.0], [" 100 ", 100.0]]:
		_trial(null, row[0])
		var side := _rig()
		var key: Vector3 = side.key
		side.key = plain.key
		_check(absf(_bearing(key) - row[1]) < 0.01 and absf(_height(key) - _height(plain.key)) < 0.001 and side == plain,
			"azimuth: VS_SUN_AZIMUTH=%s alone puts the key at %.1f and moves nothing else" % [row[0], _bearing(key)])
	for word in ["", "  ", "side", "nan", "inf"]:
		_trial(null, word)
		_check(_rig() == plain, "azimuth: \"%s\" is no angle" % word)
		_trial("1", word)
		_check(_rig() == lit, "azimuth: with the trial on, \"%s\" leaves its 110" % word)
	_trial("1", "95")
	_check(absf(_bearing(_rig().key) - 95.0) < 0.01, "azimuth: it wins over the trial's own angle")
	OS.set_environment("VS_KEY_ELEV", "30")
	var tipped := LOOK.sun_direction()
	OS.unset_environment("VS_KEY_ELEV")
	_check(absf(_bearing(tipped) - 95.0) < 0.01 and absf(_height(tipped) - 30.0) < 0.01, "azimuth: VS_KEY_ELEV still tips the turned key on its own bearing")
	LOOK.v2_force = 0
	_check(LOOK.sun_direction() == -LOOK.KEY_DIR.normalized(), "azimuth: the look from before V2 keeps its own key")
	LOOK.v2_force = -1
	_trial(null)
	done += 1


# ---------------------------------------------------------------- 4: the visible Sun

func _check_sky() -> void:
	var kept := true
	var turned := true
	var apart := true
	var level := true
	var lit := true
	for battle_seed in range(1, 41):
		var yaw := battle_seed * 0.37
		_trial(null)
		var was := SKY.place_landmarks(battle_seed, {}, yaw)
		_trial("1")
		var now := SKY.place_landmarks(battle_seed, {}, yaw)
		var sun: Vector3 = now.hs_world
		turned = turned and absf(_bearing(sun) - 110.0) < 0.01 and absf(_height(sun) - _height(was.hs_world)) < 0.01 \
			and (Basis(Vector3.UP, yaw) * (now.hs_dir as Vector3)).is_equal_approx(sun)
		for name in ["hs_size_scale", "gal_plate", "gal_half_w", "gal_half_h", "gal_roll_deg"]: kept = kept and now[name] == was[name]
		var frame := SKY.BATTLE_VIEW_DIAGONAL + asin(HS.sky_disc_extent(3, now.hs_size_scale).x)
		apart = apart and SKY.hero_separation(sun, now.gal_world) > frame + deg_to_rad(SKY.GALAXY_HERO_RADIUS_DEG) \
			and SKY.hero_separation(sun, now.bank_world) > frame + deg_to_rad(SKY.NEBULA_HERO_RADIUS_DEG)
		level = level and absf(_height(now.gal_world) - _height(was.gal_world)) < 0.01 and now.bank_world.y < 0.0
		var key := DirectionalLight3D.new()
		LOOK.aim_key(key, sun)
		lit = lit and absf(_bearing(key.basis.z) - 110.0) < 0.01 and absf(_height(key.basis.z) - 14.0) < 0.02
		key.free()
	_check(turned, "Hollow Sun: on 40 seeds it stands at 110 degrees at its own seeded height")
	_check(kept and apart, "Hollow Sun: its size and the galaxy's plate, size and roll stay, and no view holds it with the galaxy or the gas bank")
	_check(level, "Hollow Sun: the galaxy goes opposite at its own seeded height, where a player's camera can frame it")
	_check(lit, "Hollow Sun: the key aimed at it comes from 110 degrees, 14 up")
	var pose := Vector3(0.2, -0.1, -0.9).normalized()
	var pinned := SKY.place_landmarks(7, {}, 0.0, Vector3.ZERO, 0.0, {"hs_dir_world": pose})
	_check((pinned.hs_world as Vector3).is_equal_approx(pose), "Hollow Sun: a pose pinned by a shot still wins")
	_trial(null)
	done += 1


# ---------------------------------------------------------------- 5: the bake

func _baked() -> Array:
	LOOK._config_hash_cache.clear()
	var m := StandardMaterial3D.new()
	m.resource_name = "B16_23_hull"
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _tex(Color(0.4, 0.42, 0.45))
	m.roughness_texture = _tex(Color(0.9, 0.5, 0.2))
	m.ao_enabled = true
	m.ao_texture = m.roughness_texture
	var out := LOOK.bake_hull_material(m, "chorus", 9.5) as BaseMaterial3D
	return [out.get_meta("look_ao_floor", -1.0), out.albedo_color, out.roughness, out.metallic, out.metallic_specular, out.rim, out.normal_scale,
		out.emission_energy_multiplier, out.uv2_scale, out.get_meta("extras", {}), LOOK.look_config_hash("chorus")]


func _check_bake() -> void:
	_trial(null)
	var plain := _baked()
	_trial("1", "95")
	var trial := _baked()
	_check(plain == trial and is_equal_approx(float(LOOK.v2_of("ao_floor")), 0.15), "bake: a hull baked with the trial on is the shipped one, and its config hash too")
	_trial(null)
	done += 1


# ---------------------------------------------------------------- 6: the text of the skins

# "" when the shader parses, or what went wrong.
func _parse_fault(mat: ShaderMaterial) -> String:
	logger.take()
	var copy := Shader.new()
	copy.code = mat.shader.code
	var names := copy.get_shader_uniform_list().size()
	var found := logger.errors.duplicate()
	return "" if logger.take() == 0 and names > 20 else "%d uniforms %s" % [names, found.slice(0, 2)]


func _hull_part(code: String, tail := "") -> String:
	var from := code.find("\tALBEDO = hull_albedo.rgb")
	var last_line := "* hull_emission_energy;\n" + tail
	return code.substr(from, code.find(last_line, from) + last_line.length() - from)


func _check_text() -> void:
	var broken := _intact("chorus")
	print("the next SHADER ERROR is planted")
	_check(_parse_fault(broken) == "" and _parse_fault(_planted(broken, {"BACKLIGHT = hull_back.rgb;": "BACKLIGHT = hull_backs.rgb;"})) != "",
		"text: the headless renderer reports a GLSL error, so a silent run means the skins compile")
	var clean := "" if HULL.EXTERIOR.find("stage_") < 0 and HULL.EXTERIOR.find("fx_power") < 0 else "EXTERIOR "
	for faction: String in FACTIONS:
		for role in ["hull", "parts"]:
			_trial(null)
			var off := [_intact(faction, role), _damaged(faction, role), _damaged(faction, role, true)]
			var off_src := SURF.source_of(off[0]) as BaseMaterial3D
			var foggy := HULL.intact_code(false, HULL.feature_mask(off_src, SURF.params(off_src)))
			if not (off[0] as ShaderMaterial).shader.code in [foggy, foggy.replace("shader_type spatial;", "shader_type spatial;\nrender_mode fog_disabled;")]: clean += faction + " intact "
			for mat: ShaderMaterial in off:
				if mat.shader.code.contains("stage_"): clean += "%s %s " % [faction, role]
			_trial("1")
			var on := [_intact(faction, role), _damaged(faction, role), _damaged(faction, role, true)]
			var faults := PackedStringArray()
			for mat: ShaderMaterial in on:
				var fault := _parse_fault(mat)
				if fault != "": faults.append(fault)
			_check(faults.is_empty(), "text: %s %s compiles intact, damaged and as a cold piece %s" % [faction, role, faults])
			var own: Array = SURF.STAGE.get(faction, ["", "", ""])
			var part := _hull_part(on[0].shader.code, own[2])
			_check(part.length() > 1500 and on[1].shader.code.contains(part) and on[2].shader.code.contains(part) and part.contains("stage_") == (faction in LIVING),
				"text: %s %s, the intact skin sits word for word in the damaged one" % [faction, role])
			if not faction in LIVING:
				var bare: String = on[0].shader.code.replace(HULL.STAGE_POWER, "").replace("\tEMISSION *= clamp(fx_power, 0.0, 1.0);\n", "")
				_check(bare == off[0].shader.code and on[1].shader.code == off[1].shader.code and on[2].shader.code == off[2].shader.code,
					"text: %s %s gains the power switch and nothing else" % [faction, role])
	for faction: String in LIVING:
		var paint := _paint(faction)
		BENT.bind(paint, _tex(Color(0.55, 0.48, 0.99)))
		var intact := SURF.wrap(paint) as ShaderMaterial
		var damaged := HULL.damage_material(intact, Transform3D.IDENTITY, {}, 9.5, faction == "chorus")
		_check(_parse_fault(intact) == "" and _parse_fault(damaged) == "" and intact.shader.code.contains("BENT_NORMAL_MAP =")
			and damaged.shader.code.contains(_hull_part(intact.shader.code, SURF.STAGE[faction][2])) and intact.shader.code.contains("float stage_open"),
			"text: %s with a bent normal map wears the same skin and compiles" % faction)
		_trial(null)
		var plain := SURF.wrap(paint) as ShaderMaterial
		_trial("1")
		_check(not plain.shader.code.contains("stage_") and (SURF.wrap(paint) as ShaderMaterial).shader == intact.shader,
			"text: the same %s paint wears the skin of the moment, never a kept one" % faction)
	_check(clean == "", "off: every hull shader is the shipped text " + clean)
	_trial("1")
	var glassy := _paint("glasswrights")
	glassy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var pane := HULL.damage_material(glassy, Transform3D.IDENTITY, {}, 9.5)
	OS.set_environment(SURF.ENV_TOGGLE, "0")
	var pilot_off := HULL.damage_material(_paint("chorus"), Transform3D.IDENTITY, {}, 9.5)
	OS.unset_environment(SURF.ENV_TOGGLE)
	_check(not pane.shader.code.contains("stage_") and not pilot_off.shader.code.contains("stage_"), "text: a see-through pane and a hull with the living surface off get no skin")
	_trial(null)
	done += 1


# ---------------------------------------------------------------- 7: Chorus

func _check_chorus() -> void:
	_trial("1")
	for worn in [["intact", _intact("chorus")], ["damaged", _damaged("chorus")], ["parts", _intact("chorus", "parts")], ["damaged parts", _damaged("chorus", "parts")]]:
		var mat: ShaderMaterial = worn[1]
		_row("Chorus %s: a fold is wet and a ridge is dry" % worn[0], func(m: ShaderMaterial) -> bool:
			var fold := _shade(m, 0.5, 0.0, 0.0)
			var ridge := _shade(m, 0.5, 0.0, 1.0)
			note += "fold coat %.2f at %.2f, ridge %.2f at rough %.2f" % [fold.CLEARCOAT, fold.CLEARCOAT_ROUGHNESS, ridge.CLEARCOAT, ridge.ROUGHNESS]
			return not fold.has("trouble") and fold.CLEARCOAT > 0.8 and absf(fold.CLEARCOAT_ROUGHNESS - 0.10) < 0.02 and ridge.CLEARCOAT == 0.0 \
				and absf(ridge.ROUGHNESS - 0.85) < 0.06 and ridge.ROUGHNESS > fold.ROUGHNESS + 0.1,
			mat, {"the mask is upside down": {"float stage_wet = 1.0 - smoothstep(0.15, 0.55, stage_open(AO));": "float stage_wet = smoothstep(0.15, 0.55, stage_open(AO));"},
				"the coat covers everything": {"CLEARCOAT = 0.9 * stage_wet;": "CLEARCOAT = 0.9;"},
				"the ridge keeps its sheen": {"ROUGHNESS = mix(ROUGHNESS, 0.85, 0.92 * (1.0 - stage_wet));": ""}})
		_row("Chorus %s: light scatters under the skin and comes warm through thin edges" % worn[0], func(m: ShaderMaterial) -> bool:
			var face := _shade(m, 0.5, 0.0, 1.0)
			var edge := _shade(m, 0.5, 0.0, 1.0, _tilt(82.0))
			var shut := _shade(m, 0.5, 0.0, 0.0, _tilt(82.0))
			var base := Vector3(m.get_shader_parameter("hull_back").r, m.get_shader_parameter("hull_back").g, m.get_shader_parameter("hull_back").b) \
				if m.get_shader_parameter("hull_back") is Color else Vector3.ZERO
			var through: Vector3 = edge.BACKLIGHT - base
			note += "scatter %.2f then %.2f, through %s" % [face.SSS_STRENGTH, edge.SSS_STRENGTH, through]
			return face.SSS_STRENGTH > 0.2 and edge.SSS_STRENGTH > face.SSS_STRENGTH + 0.2 and edge.SSS_STRENGTH <= 1.0 and through.x > 0.2 \
				and through.x > through.y and through.y > through.z and (face.BACKLIGHT - base).length() < 0.001 and (shut.BACKLIGHT - base).length() < 0.001,
			mat, {"nothing scatters": {"SSS_STRENGTH = 0.35 + 0.45 * stage_thin;": "SSS_STRENGTH = 0.0;"},
				"the edge is lit face on": {"pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.5) * smoothstep(0.35": "pow(clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.5) * smoothstep(0.35"},
				"a shut fold glows": {" * smoothstep(0.35, 0.80, stage_open(AO));": ";"}})
	_trial(null)
	done += 1


# ---------------------------------------------------------------- 8: Glasswrights

const GLASS_ROUGH := 0.18
func _check_glass() -> void:
	_trial("1")
	var see := RegEx.create_from_string("\\bALPHA\\b|ALPHA_|hint_screen_texture|hint_depth_texture|SCREEN_TEXTURE|blend_(mix|add|sub|mul|premul)|depth_draw_never|depth_test_disabled")
	for worn in [["intact", _intact("glasswrights")], ["damaged", _damaged("glasswrights")], ["parts", _intact("glasswrights", "parts")], ["damaged parts", _damaged("glasswrights", "parts")]]:
		var mat: ShaderMaterial = worn[1]
		var source := SURF.source_of(mat) as BaseMaterial3D
		_row("Glass %s: opaque" % worn[0], func(m: ShaderMaterial) -> bool:
			var code := RegEx.create_from_string("//[^\\n]*").sub(m.shader.code, "", true)
			var hit := see.search(code)
			note += hit.get_string() if hit != null else ""
			return hit == null and source != null and source.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED and m.render_priority == 0 and m.next_pass == null,
			mat, {"it turns see-through": {"CLEARCOAT_ROUGHNESS = 0.05;": "CLEARCOAT_ROUGHNESS = 0.05; ALPHA = 0.6;"},
				"it reads the screen": {"uniform vec2 stage_cut": "uniform sampler2D stage_back : hint_screen_texture;\nuniform vec2 stage_cut"}})
		_row("Glass %s: the inner stones lie where Snell's law puts them" % worn[0], _snell, mat,
			{"the layer is painted on the skin": {"stage_way * stage_cut.y) * stage_cut.x": "stage_way * 0.0) * stage_cut.x"},
			"the ray never bends": {"vec3(0.0, 0.0, 1.0), 0.66)": "vec3(0.0, 0.0, 1.0), 1.0)"},
			"it slides the wrong way": {"refract(-normalize(vec3(dot(VIEW, TANGENT), dot(VIEW, BINORMAL)": "refract(-normalize(vec3(-dot(VIEW, TANGENT), -dot(VIEW, BINORMAL)"},
			"the tile's own flip is lost": {"* vec3(1.0, -1.0, 1.0);\n\tvec4 stage_gem": "* vec3(1.0, 1.0, 1.0);\n\tvec4 stage_gem"},
			"the dye stays on the skin": {"texture(hull_emission, UV + stage_slide)": "texture(hull_emission, UV)"}})
		_row("Glass %s: the picture under the skin moves with the camera" % worn[0], func(m: ShaderMaterial) -> bool:
			var moved := 0
			for i in 24:
				var at := Vector3(0.13 * i, -0.07 * i, 0.05 * i)
				var a: Vector3 = _shade(m, GLASS_ROUGH, 0.0, 1.0, _tilt(25.0), {"at": at}).ALBEDO
				var b: Vector3 = _shade(m, GLASS_ROUGH, 0.0, 1.0, _tilt(25.0, Vector3.LEFT), {"at": at}).ALBEDO
				if (a - b).length() > 0.02: moved += 1   # the same tilt either way: a plain skin and its rainbow give the same colour
			note += "%d of 24 places" % moved
			return moved >= 8, mat, {"the stones are never drawn": {"ALBEDO = mix(ALBEDO, min(stage_deep, vec3(0.9)), stage_glass * 0.85 * (1.0 - stage_rim));": ""}})
		_row("Glass %s: ribs, rough glass and shut-in folds keep their own face" % worn[0], func(m: ShaderMaterial) -> bool:
			var own := Vector3(0.4, 0.42, 0.45) * Vector3(m.get_shader_parameter("hull_albedo").r, m.get_shader_parameter("hull_albedo").g, m.get_shader_parameter("hull_albedo").b)
			var glass := _shade(m, GLASS_ROUGH, 0.0, 1.0)
			var rib := _shade(m, GLASS_ROUGH, 0.39, 1.0)
			var chalk := _shade(m, 0.7, 0.0, 1.0)
			var fold := _shade(m, GLASS_ROUGH, 0.0, 0.0)
			note += "glass %s, rib %s, own %s" % [glass.ALBEDO, rib.ALBEDO, own]
			return (glass.ALBEDO - own).length() > 0.03 and (rib.ALBEDO - own).length() < 0.002 and (chalk.ALBEDO - own).length() < 0.002 and (fold.ALBEDO - own).length() < 0.002,
			mat, {"metal is not asked": {"stage_skin * (1.0 - smoothstep(0.10, 0.30, METALLIC));": "stage_skin;"},
				"roughness is not asked": {"(1.0 - smoothstep(0.26, 0.40, ROUGHNESS)) * smoothstep(0.40": "smoothstep(0.40"},
				"the fold is not asked": {" * smoothstep(0.40, 0.75, stage_open(AO));": ";"}})
		_row("Glass %s: the rainbow lies on the rim and turns with the angle" % worn[0], func(m: ShaderMaterial) -> bool:
			var seen := {}
			for deg in [72.0, 76.0, 80.0, 84.0]:
				var c: Vector3 = _shade(m, GLASS_ROUGH, 0.39, 1.0, _tilt(deg)).ALBEDO
				seen[c.max_axis_index()] = true
				if c.max_axis_index() != c.min_axis_index() and c[c.max_axis_index()] - c[c.min_axis_index()] < 0.08: return false
			var flat: Vector3 = _shade(m, GLASS_ROUGH, 0.39, 1.0).ALBEDO
			note += "%d hues, face on %s" % [seen.size(), flat]
			return seen.size() >= 2 and flat[flat.max_axis_index()] - flat[flat.min_axis_index()] < 0.08,
			mat, {"the film has one colour": {"vec3(0.0, 0.33, 0.67) + vec3(2.5 * stage_face": "vec3(0.0) + vec3(2.5 * stage_face"},
				"it covers the whole face": {"ALBEDO = mix(ALBEDO, stage_film, 0.55 * stage_skin * stage_rim);": "ALBEDO = mix(ALBEDO, stage_film, 0.55 * stage_skin);"}})
		_row("Glass %s: two highlights, a sharp one over a wide one" % worn[0], func(m: ShaderMaterial) -> bool:
			var glass := _shade(m, GLASS_ROUGH, 0.0, 1.0)
			var bent := 0
			for i in 12:
				var n: Vector3 = _shade(m, GLASS_ROUGH, 0.0, 1.0, HEAD_ON, {"at": Vector3(0.21 * i, 0.11 * i, 0)}).NORMAL_MAP
				if Vector2(n.x - 0.5, n.y - 0.5).length() > 0.01: bent += 1
			note += "coat %.2f at %.2f over %.2f, %d of 12 bent" % [glass.CLEARCOAT, glass.CLEARCOAT_ROUGHNESS, glass.ROUGHNESS, bent]
			return glass.CLEARCOAT > 0.8 and glass.CLEARCOAT_ROUGHNESS <= 0.06 and glass.ROUGHNESS >= glass.CLEARCOAT_ROUGHNESS + 0.12 and bent >= 9 \
				and _shade(m, 0.7, 0.0, 1.0).CLEARCOAT < 0.05,
			mat, {"there is no coat": {"CLEARCOAT = max(CLEARCOAT, 0.85 * stage_skin);": ""}, "the stones bend neither": {"* 0.06 * stage_glass * (1.0 - stage_far);": "* 0.0;"},
				"the wide one shrinks onto the sharp one": {"ROUGHNESS = max(ROUGHNESS, 0.20 * stage_glass);": ""}})
		_row("Glass %s: far stones melt into one steady tone" % worn[0], func(m: ShaderMaterial) -> bool:
			var first: Vector3 = _shade(m, GLASS_ROUGH, 0.0, 1.0, HEAD_ON, {"px": 0.3}).ALBEDO
			var spread := 0.0
			for i in 12: spread = maxf(spread, (_shade(m, GLASS_ROUGH, 0.0, 1.0, HEAD_ON, {"px": 0.3, "at": Vector3(0.17 * i, 0.31, 0.09 * i)}).ALBEDO - first).length())
			note += "spread %.4f" % spread
			return spread < 0.04, mat, {"they never fade": {"float stage_far = clamp(stage_step * stage_cut.x * 2.0, 0.0, 1.0);": "float stage_far = 0.0;"}})
		_check(_shade(mat, GLASS_ROUGH, 0.0, 1.0, _tilt(60.0), {}, true).EMISSION == Vector3.ZERO, "Glass %s: stones and rainbow are paint, they add no light" % worn[0])
		_check(_steady(mat), "Glass %s: every number is finite and in range at every angle (%s)" % [worn[0], note])
	_trial(null)
	done += 1


# The bent ray, from the law itself: sin(inside) = sin(outside) * 0.66, one depth down, away from the eye. Tile space flips Y.
func _snell(m: ShaderMaterial) -> bool:
	var at := Vector3(0.31, -0.17, 0.23)
	for deg: float in [0.0, 20.0, 45.0, 70.0]:
		for toward: Vector3 in [Vector3.RIGHT, Vector3.UP, Vector3(-1, 1, 0).normalized()]:
			_shade(m, GLASS_ROUGH, 0.0, 1.0, _tilt(deg, toward), {"at": at})
			var side := tan(asin(sin(deg_to_rad(deg)) * 0.66))
			var want := (at + Vector3(-toward.x * side, toward.y * side, -1.0) * 0.06) * 4.0
			if last.stones.size() != 1 or not (last.stones[0] as Vector3).is_equal_approx(want):
				note += "at %.0f degrees read %s, wanted %s" % [deg, last.stones, want]
				return false
			# the dye: a hundredth of a UV a pixel to a tile step, image v runs against the binormal
			var slid: Vector2 = last.panes[0] - Vector2(0.5, 0.5) if last.panes.size() == 2 else Vector2.INF
			if not slid.is_equal_approx(Vector2(-toward.x, toward.y) * side * 0.06 * 0.01):
				note += "at %.0f degrees the dye slid %s" % [deg, slid]
				return false
	return true


func _steady(mat: ShaderMaterial) -> bool:
	note = ""
	for deg: float in [0.0, 30.0, 60.0, 85.0, 90.0, 120.0, 180.0]:
		for ao: float in [0.0, 0.5, 1.0]:
			for px: float in [0.0, 0.01, 5.0]:
				var out := _shade(mat, GLASS_ROUGH, 0.0, ao, _tilt(deg, Vector3(1, 2, 0)), {"px": px, "at": Vector3.ZERO, "pane": Vector4(1, 1, 1, 1)})
				if out.has("trouble"): return false
				for name in ["ALBEDO", "ROUGHNESS", "METALLIC", "CLEARCOAT", "NORMAL_MAP", "EMISSION"]:
					var v: Variant = out[name]
					var parts: Array = [v] if v is float else [v.x, v.y, v.z]
					for x: float in parts:
						if not is_finite(x) or x < -0.2 or (x > 1.2 and name != "EMISSION"):
							note = "%s is %s at %.0f degrees" % [name, v, deg]
							return false
	return true


# ---------------------------------------------------------------- 9: dead ships are dark

func _dark(m: ShaderMaterial) -> bool:
	var live := m.duplicate() as ShaderMaterial
	live.set_shader_parameter("fx_power", 1.0)
	var dead := m.duplicate() as ShaderMaterial
	dead.set_shader_parameter("fx_power", 0.0)
	for ao: float in [0.0, 1.0]:
		for view: Vector3 in [HEAD_ON, _tilt(80.0)]:
			var pane := {"pane": Vector4(0.5, 0.3, 0.6, 1)}
			var lit := _shade(live, GLASS_ROUGH, 0.0, ao, view, pane, true)
			var out := _shade(dead, GLASS_ROUGH, 0.0, ao, view, pane, true)
			if lit.has("trouble") or out.has("trouble"): return false
			note = "lit %s, dead %s" % [lit.EMISSION, out.EMISSION]
			if lit.EMISSION.length() < 0.5 or out.EMISSION != Vector3.ZERO: return false
	return true


func _check_dark() -> void:
	_trial("1")
	for faction: String in FACTIONS:
		for role in ["hull", "parts"]:
			_row("blackout %s %s: an intact skin at power 0 gives no light" % [faction, role], _dark, _intact(faction, role),
				{"the switch is lost": {"\tEMISSION *= clamp(fx_power, 0.0, 1.0);\n": ""}})
			_row("blackout %s %s: a damaged skin at power 0 gives no light" % [faction, role], _dark, _damaged(faction, role),
				{"the damage pass forgets it": {"clamp(fx_power, 0.0, 1.0) * fx_flick": "fx_flick"}} if faction != "eclipse" else {})
		if faction in LIVING:
			_row("blackout %s cold piece: at power 0 it gives no light" % faction, _dark, _damaged(faction, "hull", true), {"the damage pass forgets it": {" * clamp(fx_power, 0.0, 1.0);": ";"}})
	# The craze and the inner glow of broken glass kept 15 percent of their light with the power gone.
	var glass := _damaged("glasswrights")
	_check(not glass.shader.code.contains("mix(0.15, 1.0, clamp(fx_power") and glass.shader.code.contains("* (1.0 - fx_kept) * clamp(fx_power, 0.0, 1.0);"),
		"blackout: a dead Glasswright wound keeps no lit craze")
	_trial(null)
	_check(_damaged("glasswrights").shader.code.contains("mix(0.15, 1.0, clamp(fx_power"), "off: the shipped wound keeps its faint craze")
	_trial("1")
	for faction: String in LIVING:
		var worn := _intact(faction)
		var piece := worn.duplicate() as ShaderMaterial   # fx_death.gd paints a piece with a copy, then switches the copy off
		DEATH._wreck_power_off(piece)
		_check(piece.get_shader_parameter("fx_power") == 0.0 and worn.get_shader_parameter("fx_power") == null
			and _shade(piece, GLASS_ROUGH, 0.0, 1.0, _tilt(80.0), {"pane": Vector4(1, 1, 1, 1)}, true).EMISSION == Vector3.ZERO, "blackout: %s, the wreck's own switch reaches the skin and leaves the shared one lit" % faction)
		for strain in [false, true]:
			var dying := _damaged(faction)
			dying.shader = Shader.new()
			dying.shader.code = DEATH.power_code(_damaged(faction).shader.code, strain)
			_check(_parse_fault(dying) == "", "blackout: %s, the dying ship's own version compiles%s" % [faction, " under strain" if strain else ""])
	_trial(null)
	done += 1


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	_check(not OS.has_environment(FLAG) and not OS.has_environment(AZIMUTH), "the launch set no trial")
	_check_rig()
	_check_sky()
	_check_bake()
	var quiet := logger.errors.duplicate()
	_check_text()
	_check_chorus()
	_check_glass()
	_check_dark()
	quiet.append_array(logger.errors.filter(func(row: String) -> bool: return not row.contains("placeholder")))
	_check(quiet.is_empty(), "no engine or shader error in the whole check %s" % [quiet.slice(0, 4)])
	_check(done == 7, "every section ran to its end (%d of 7)" % done)
	world.queue_free()
	last = null
	Lens.read.clear()
	await process_frame
	STATIC_CACHES.clear_all()
	OS.remove_logger(logger)
	print("STAGE1_LIVING_SHADERS %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
