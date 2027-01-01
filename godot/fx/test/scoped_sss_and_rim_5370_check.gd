extends SceneTree
# Issue 5370 (Carry-Through Order 6): headless check for standalone Forward+ masked PBR-SSS
# (Chorus and Glasswrights ONLY, decoupled from VS_STAGE1_LIGHT) and opt-in Eclipse/Hullbreakers
# hull_rim contrast floor (VS_HULL_RIM_FLOOR, default OFF).
#   1. Candidate path mapping for Chorus (_base -> _hull_thin / _thin, _parts_base -> _parts_thin),
#      Glasswrights (_base -> _hull_sss / _hull_thin, _parts_base -> _parts_sss / _parts_thin),
#      pooled gen/tex/ paths, and hard rejection of hard-surface factions, dead wrecks, interiors, alpha panes.
#   2. Decoupled masked PBR-SSS with VS_STAGE1_LIGHT unset/0: compiles cleanly intact and damaged,
#      binds sss_mask, unique shader labels, exact calibrated SSS_STRENGTH and BACKLIGHT evaluated from live GLSL.
#   3. Zero SSS_STRENGTH token on sunward, meridian, hullbreakers, eclipse (even if mask files exist on disk),
#      on dead wrecks (DEAD.cold, dead_wreck meta, fixed_wreck=true), and when mask files are absent.
#   4. Compatibility with VS_STAGE1_LIGHT=1 (no duplicate fx_power or shader compile errors).
#   5. VS_HULL_RIM_FLOOR default OFF no-op parity across all 6 factions, and opt-in activation strictly
#      on live eclipse and hullbreakers hulls (wrapper invalidation, FEAT_RIM emission, zero effect elsewhere).
# Run: godot --headless --path godot --script res://fx/test/scoped_sss_and_rim_5370_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const SURF := preload("res://render/look_hull_surface.gd")
const LOOK := preload("res://render/look.gd")
const HULL := preload("res://fx/fx_hull.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const FACTIONS := {
	"sunward": "V15_37",
	"meridian": "H7_23",
	"hullbreakers": "C14s_23",
	"eclipse": "D9_23",
	"chorus": "B20_11",
	"glasswrights": "I16_11",
}
const HARD_SURFACE := ["sunward", "meridian", "hullbreakers", "eclipse"]
const HEAD_ON := Vector3.BACK


class ErrorCapture:
	extends Logger
	var errors: Array[String] = []

	func _log_error(_fn: String, file: String, line: int, code: String, why: String, _notify: bool, kind: int,
			_traces: Array[ScriptBacktrace]) -> void:
		if kind != ERROR_TYPE_WARNING:
			errors.append("%s:%d %s %s" % [file, line, code, why])


# Evaluates the live compiled hull fragment shader on the CPU via vertex_probe.gd.
class SssProbe:
	extends "res://tools/ci/vertex_probe.gd"
	var maps := {}

	func _init(mat: ShaderMaterial) -> void:
		super(mat, {})
		var code := mat.shader.code
		var text := _inside(code, "void fragment() {")
		var start := text.find("\tALBEDO = hull_albedo.rgb")
		if start > 0:
			text = text.substr(start)
		var tail := "* hull_emission_energy;\n"
		var cut := text.find(tail)
		if cut > 0:
			text = text.substr(0, cut + tail.length())
		var parsed := _parse(code.replace("void vertex()", "void vertex_stage()").replace("void fragment()", "void fragment_stage()") + "\nvoid vertex() {\n" + text + "\n}\n")
		_defines = parsed["defines"]
		_funcs = parsed["funcs"]
		_body = parsed["body"]
		for row in mat.shader.get_shader_uniform_list():
			var val = mat.get_shader_parameter(row["name"])
			if row["type"] == TYPE_OBJECT:
				env[row["name"]] = str(row["name"])
			elif val is Transform3D:
				env[row["name"]] = Projection(val)
			elif val is Color:
				env[row["name"]] = Vector4(val.r, val.g, val.b, val.a)
			elif val != null and row["type"] != TYPE_PACKED_VECTOR4_ARRAY:
				env[row["name"]] = val

	static func _inside(code: String, head: String) -> String:
		var at := code.find(head) + head.length()
		var depth := 1
		var end := at
		while depth > 0 and end < code.length():
			depth += 1 if code[end] == "{" else (-1 if code[end] == "}" else 0)
			end += 1
		return code.substr(at, end - at - 1)

	func _call(name: String, a: Array) -> Variant:
		match name:
			"texture", "textureGrad":
				return maps.get(a[0], Vector4(1.0, 1.0, 1.0, 1.0))
			"dFdx", "dFdy":
				return a[0] * 0.0
			"dot":
				return a[0].dot(a[1])
			"sqrt":
				return sqrt(a[0])
			"floor":
				return floorf(a[0])
			"determinant":
				return (a[0] as Basis).determinant()
			"pow":
				return pow(a[0], a[1]) if a[0] >= 0.0 else NAN
		return super(name, a)


var failures := 0
var checks := 0
var logger := ErrorCapture.new()
var temp_dir := ""
var _path_tex: Dictionary = {}


func _init() -> void:
	GUARD.arm(self, "scoped_sss_and_rim_5370_check")
	OS.add_logger(logger)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _tex(col: Color, res_path := "") -> ImageTexture:
	if not res_path.is_empty() and _path_tex.has(res_path):
		return _path_tex[res_path] as ImageTexture
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	var t := ImageTexture.create_from_image(img)
	if not res_path.is_empty():
		t.resource_path = res_path
		_path_tex[res_path] = t
	return t


func _write_png(abs_path: String, col: Color) -> bool:
	var dir := abs_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	var bytes := img.save_png_to_buffer()
	if bytes.is_empty():
		return false
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	f.close()
	return FileAccess.file_exists(abs_path)


func _rm_tree(abs_dir: String) -> void:
	if abs_dir.is_empty() or not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.list_dir_begin()
	var item := d.get_next()
	while not item.is_empty():
		if item != "." and item != "..":
			var child := abs_dir.path_join(item)
			if d.current_is_dir():
				_rm_tree(child)
			else:
				DirAccess.remove_absolute(child)
		item = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(abs_dir)


func _paint(faction: String, role := "hull", albedo_path := "", extras := {}) -> BaseMaterial3D:
	var code: String = FACTIONS[faction]
	var m := StandardMaterial3D.new()
	m.resource_name = "%s_%s" % [code, role]
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _tex(Color(0.4, 0.42, 0.45), albedo_path)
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
	m.emission_texture = _tex(Color(0.2, 0.2, 0.2))
	m.emission_energy_multiplier = 2.0
	if not extras.is_empty():
		m.set_meta("extras", extras)
	var dressed := LOOK.hull(m, faction, true) as BaseMaterial3D
	LOOK.ensure_ao_floor(dressed)
	return dressed


func _compiles(mat: ShaderMaterial) -> bool:
	var before := logger.errors.size()
	var sh := Shader.new()
	sh.code = mat.shader.code
	var uniforms := sh.get_shader_uniform_list().size()
	return logger.errors.size() == before and uniforms > 20


func _eval_sss(mat: ShaderMaterial, mask_val: float, angle_deg: float) -> Dictionary:
	var probe := SssProbe.new(mat)
	probe.maps = {
		"hull_color": Vector4(0.4, 0.42, 0.45, 1.0),
		"hull_rough": Vector4(0.9, 0.5, 0.1, 1.0),
		"hull_metal": Vector4(0.9, 0.5, 0.1, 1.0),
		"hull_ao": Vector4(0.9, 0.5, 0.1, 1.0),
		"hull_normal": Vector4(0.5, 0.5, 1.0, 1.0),
		"hull_detail_albedo": Vector4(1.0, 1.0, 1.0, 0.0),
		"hull_detail_normal": Vector4(0.5, 0.5, 1.0, 1.0),
		"hull_emission": Vector4(0.0, 0.0, 0.0, 1.0),
		"sss_mask": Vector4(mask_val, mask_val, mask_val, 1.0),
	}
	var view := Vector3.BACK * cos(deg_to_rad(angle_deg)) + Vector3.RIGHT * sin(deg_to_rad(angle_deg))
	var out := probe.run({
		"UV": Vector2(0.5, 0.5),
		"hull_tp_w": Vector3(0.0, 0.0, 1.0),
		"hull_tp_pos": Vector3(0.1, 0.2, 0.3),
		"hull_color_v": Vector4(1.0, 1.0, 1.0, 1.0),
		"hull_slot": 7.0,
		"hull_tp_n": Vector3.BACK,
		"hull_tp_t": Vector3.RIGHT,
		"hull_tp_b": Vector3.UP,
		"MODEL_MATRIX": Projection.IDENTITY,
		"VIEW": view.normalized(),
		"NORMAL": Vector3.BACK,
		"TANGENT": Vector3.RIGHT,
		"BINORMAL": Vector3.UP,
		"NORMAL_MAP": Vector3(0.5, 0.5, 1.0),
		"NORMAL_MAP_DEPTH": 1.0,
		"CLEARCOAT": 0.0,
		"CLEARCOAT_ROUGHNESS": 0.0,
		"ROUGHNESS": 1.0,
		"METALLIC": 0.0,
		"SPECULAR": 0.5,
		"AO": 1.0,
		"SSS_STRENGTH": 0.0,
		"EMISSION": Vector3.ZERO,
		"BACKLIGHT": Vector3.ZERO,
		"RIM": 0.0,
	})
	if not probe.trouble.is_empty():
		out["trouble"] = probe.trouble
	return out


func _check_candidates() -> void:
	var c_hull := _paint("chorus", "hull", "res://assets/ships/B20_11/B20_11_base.png")
	var c_parts := _paint("chorus", "parts", "res://assets/ships/B20_11/B20_11_parts_base.png")
	_check(Array(SURF.sss_mask_candidates(c_hull)) == [
		"res://assets/ships/B20_11/B20_11_hull_thin.png",
		"res://assets/ships/B20_11/B20_11_thin.png",
	], "chorus _base.png maps to _hull_thin.png with _thin.png fallback")
	_check(Array(SURF.sss_mask_candidates(c_parts)) == [
		"res://assets/ships/B20_11/B20_11_parts_thin.png",
	], "chorus _parts_base.png maps to _parts_thin.png")

	var g_hull := _paint("glasswrights", "hull", "res://assets/ships/I16_11/I16_11_base.png")
	var g_parts := _paint("glasswrights", "parts", "res://assets/ships/I16_11/I16_11_parts_base.png")
	_check(Array(SURF.sss_mask_candidates(g_hull)) == [
		"res://assets/ships/I16_11/I16_11_hull_sss.png",
		"res://assets/ships/I16_11/I16_11_hull_thin.png",
	], "glasswrights _base.png maps to _hull_sss.png with _hull_thin.png fallback")
	_check(Array(SURF.sss_mask_candidates(g_parts)) == [
		"res://assets/ships/I16_11/I16_11_parts_sss.png",
		"res://assets/ships/I16_11/I16_11_parts_thin.png",
	], "glasswrights _parts_base.png maps to _parts_sss.png with _parts_thin.png fallback")

	# Legacy stem "ithar" canonicalizes to glasswrights.
	g_hull.set_meta("look_hull", "ithar")
	_check(SURF.sss_faction(g_hull) == "glasswrights", "legacy stem ithar canonicalizes to glasswrights")

	# Pooled gen/tex/ lookup resolves to ship asset candidates, never gen/tex/.
	var pooled := _paint("chorus", "hull", "res://gen/tex/abcd1234_c.res")
	var pooled_cands := Array(SURF.sss_mask_candidates(pooled))
	_check(pooled_cands.has("res://assets/ships/B20_11/B20_11_hull_thin.png")
		and not pooled_cands.any(func(p: String) -> bool: return p.begins_with("res://gen/tex/")),
		"pooled gen/tex/ resolves to ship asset thin mask candidates")

	# Hard-surface factions, dead wrecks, interiors and transparent panes always return empty.
	for fac: String in HARD_SURFACE:
		var code: String = FACTIONS[fac]
		var m := _paint(fac, "hull", "res://assets/ships/%s/%s_base.png" % [code, code])
		_check(SURF.sss_mask_candidates(m).is_empty(), "%s hard-surface faction never resolves SSS candidates" % fac)

	var dead_m := _paint("chorus", "hull", "res://assets/ships/B20_11/B20_11_base.png")
	dead_m.set_meta(DEAD.META, true)
	_check(SURF.sss_mask_candidates(dead_m).is_empty(), "dead_wreck tagged chorus material never resolves SSS candidates")

	var interior_m := _paint("chorus", "hull", "res://assets/ships/B20_11/B20_11_base.png")
	interior_m.set_meta("fx_authored_interior", true)
	_check(SURF.sss_mask_candidates(interior_m).is_empty(), "authored interior never resolves SSS candidates")

	var alpha_m := _paint("glasswrights", "hull", "res://assets/ships/I16_11/I16_11_base.png")
	alpha_m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_check(SURF.sss_mask_candidates(alpha_m).is_empty(), "transparent glasswright sail membrane never resolves SSS candidates")


func _check_masked_sss() -> void:
	OS.unset_environment(SURF.ENV_STAGE1)
	OS.unset_environment(SURF.ENV_TOGGLE)
	OS.unset_environment(SURF.ENV_RIM_FLOOR)

	# Stage fixture mask PNGs in a clean temp directory (never user://, never res://).
	var c_dir := temp_dir.path_join("chorus")
	var g_dir := temp_dir.path_join("glasswrights")
	var h_dir := temp_dir.path_join("hard_surface")
	var missing_dir := temp_dir.path_join("missing")
	var c_base := c_dir.path_join("B20_11_base.png")
	var c_parts_base := c_dir.path_join("B20_11_parts_base.png")
	var c_fallback_base := c_dir.path_join("B21_11_base.png")
	var g_base := g_dir.path_join("I16_11_base.png")
	var g_parts_base := g_dir.path_join("I16_11_parts_base.png")
	var g_fallback_base := g_dir.path_join("I15_11_base.png")
	_check(_write_png(c_dir.path_join("B20_11_hull_thin.png"), Color(1.0, 1.0, 1.0, 1.0))
		and _write_png(c_dir.path_join("B20_11_parts_thin.png"), Color(0.8, 0.8, 0.8, 1.0))
		and _write_png(c_dir.path_join("B21_11_thin.png"), Color(0.9, 0.9, 0.9, 1.0))
		and _write_png(g_dir.path_join("I16_11_hull_sss.png"), Color(1.0, 1.0, 1.0, 1.0))
		and _write_png(g_dir.path_join("I16_11_parts_sss.png"), Color(0.75, 0.75, 0.75, 1.0))
		and _write_png(g_dir.path_join("I15_11_hull_thin.png"), Color(0.85, 0.85, 0.85, 1.0)),
		"staged temporary chorus and glasswrights SSS mask PNGs")

	# Even if a hard-surface faction somehow has matching mask files on disk, it MUST emit zero SSS_STRENGTH.
	for fac: String in HARD_SURFACE:
		var code: String = FACTIONS[fac]
		_write_png(h_dir.path_join(code + "_hull_thin.png"), Color(1.0, 1.0, 1.0, 1.0))
		_write_png(h_dir.path_join(code + "_hull_sss.png"), Color(1.0, 1.0, 1.0, 1.0))
		var src := _paint(fac, "hull", h_dir.path_join(code + "_base.png"))
		var intact := SURF.wrap(src) as ShaderMaterial
		var dmg := HULL.damage_material(intact, Transform3D.IDENTITY, {}, 9.5, false)
		var wreck := HULL.damage_material(intact, Transform3D.IDENTITY, {}, 9.5, false, true)
		_check(not intact.shader.code.contains("SSS_STRENGTH")
			and not dmg.shader.code.contains("SSS_STRENGTH")
			and not wreck.shader.code.contains("SSS_STRENGTH")
			and intact.get_shader_parameter("sss_mask") == null
			and _compiles(intact) and _compiles(dmg),
			"%s hard-surface emits zero SSS_STRENGTH intact/damaged/wreck even when mask files exist" % fac)

	# Chorus & Glasswrights with MISSING mask file fall back cleanly to zero SSS_STRENGTH.
	for pair: Array in [["chorus", missing_dir.path_join("B20_11_base.png")], ["glasswrights", missing_dir.path_join("I16_11_base.png")]]:
		var p_fac: String = str(pair[0])
		var p_path: String = str(pair[1])
		var src := _paint(p_fac, "hull", p_path)
		var intact := SURF.wrap(src) as ShaderMaterial
		var dmg := HULL.damage_material(intact, Transform3D.IDENTITY, {}, 9.5, p_fac == "chorus")
		_check(not intact.shader.code.contains("SSS_STRENGTH")
			and not dmg.shader.code.contains("SSS_STRENGTH")
			and intact.get_shader_parameter("sss_mask") == null,
			"%s with missing mask falls back to zero SSS_STRENGTH" % p_fac)

	# Chorus WITH mask file (VS_STAGE1_LIGHT OFF -> decoupled!): intact, parts, fallback _thin.png, damaged, and wreck.
	var c_unmasked := SURF.wrap(_paint("chorus", "hull", missing_dir.path_join("B20_11_base.png"))) as ShaderMaterial
	var c_src := _paint("chorus", "hull", c_base)
	var c_intact := SURF.wrap(c_src) as ShaderMaterial
	var c_dmg := HULL.damage_material(c_intact, Transform3D.IDENTITY, {}, 9.5, true, false)
	var c_wreck := HULL.damage_material(c_intact, Transform3D.IDENTITY, {}, 9.5, true, true)
	var c_cold := DEAD.cold(c_src, "chorus")
	var c_parts_intact := SURF.wrap(_paint("chorus", "parts", c_parts_base)) as ShaderMaterial
	var c_fb_intact := SURF.wrap(_paint("chorus", "hull", c_fallback_base)) as ShaderMaterial
	_check(c_intact.shader != c_unmasked.shader
		and c_intact.shader.code.contains("uniform sampler2D sss_mask")
		and c_intact.shader.code.contains("SSS_STRENGTH = chitin_weight")
		and c_intact.get_shader_parameter("sss_mask") is Texture2D
		and c_dmg.shader.code.contains("SSS_STRENGTH = chitin_weight")
		and c_dmg.shader.code.contains("SSS_STRENGTH = 0.0;")
		and c_dmg.shader.code.contains("BACKLIGHT = vec3(0.0);")
		and c_dmg.get_shader_parameter("sss_mask") is Texture2D
		and c_parts_intact.shader.code.contains("SSS_STRENGTH = chitin_weight")
		and c_fb_intact.shader.code.contains("SSS_STRENGTH = chitin_weight")
		and _compiles(c_intact) and _compiles(c_dmg) and _compiles(c_wreck),
		"chorus masked SSS activates decoupled from VS_STAGE1_LIGHT across hull, parts, _thin fallback, and damage")
	_check(not c_wreck.shader.code.contains("SSS_STRENGTH")
		and c_wreck.get_shader_parameter("sss_mask") == null
		and DEAD.is_dead_material(c_cold) and not (c_cold as BaseMaterial3D).subsurf_scatter_enabled,
		"chorus dead wrecks (fixed_wreck and DEAD.cold) emit zero SSS_STRENGTH")

	# Evaluate live Chorus masked SSS GLSL math on CPU.
	var c_zero := _eval_sss(c_intact, 0.0, 80.0)
	var c_face := _eval_sss(c_intact, 1.0, 0.0)
	var c_edge := _eval_sss(c_intact, 1.0, 80.0)
	var c_base_raw: Variant = c_intact.get_shader_parameter("hull_back")
	var c_base_v := Vector3((c_base_raw as Color).r, (c_base_raw as Color).g, (c_base_raw as Color).b) if c_base_raw is Color else Vector3.ZERO
	var c_edge_add: Vector3 = c_edge["BACKLIGHT"] - c_base_v
	_check(not c_zero.has("trouble") and not c_face.has("trouble") and not c_edge.has("trouble")
		and is_equal_approx(float(c_zero["SSS_STRENGTH"]), 0.0)
		and is_equal_approx(float(c_face["SSS_STRENGTH"]), 0.095)
		and float(c_edge["SSS_STRENGTH"]) > 0.15 and float(c_edge["SSS_STRENGTH"]) < 0.21
		and c_edge_add.x > c_edge_add.y and c_edge_add.y > c_edge_add.z and c_edge_add.x > 0.10,
		"chorus masked SSS evaluates zero at mask=0 and warm amber-crimson chitin scatter at mask=1")

	# Glasswrights WITH mask file (VS_STAGE1_LIGHT OFF -> decoupled!): intact, parts, fallback _hull_thin.png, damaged, and wreck.
	var g_unmasked := SURF.wrap(_paint("glasswrights", "hull", missing_dir.path_join("I16_11_base.png"))) as ShaderMaterial
	var g_src := _paint("glasswrights", "hull", g_base)
	var g_intact := SURF.wrap(g_src) as ShaderMaterial
	var g_dmg := HULL.damage_material(g_intact, Transform3D.IDENTITY, {}, 9.5, false, false)
	var g_wreck := HULL.damage_material(g_intact, Transform3D.IDENTITY, {}, 9.5, false, true)
	var g_parts_intact := SURF.wrap(_paint("glasswrights", "parts", g_parts_base)) as ShaderMaterial
	var g_fb_intact := SURF.wrap(_paint("glasswrights", "hull", g_fallback_base)) as ShaderMaterial
	_check(g_intact.shader != g_unmasked.shader
		and g_intact.shader != c_intact.shader
		and g_intact.shader.code.contains("uniform sampler2D sss_mask")
		and g_intact.shader.code.contains("SSS_STRENGTH = pearl_weight")
		and g_intact.get_shader_parameter("sss_mask") is Texture2D
		and g_dmg.shader.code.contains("SSS_STRENGTH = pearl_weight")
		and g_dmg.shader.code.contains("SSS_STRENGTH = 0.0;")
		and g_dmg.shader.code.contains("BACKLIGHT = vec3(0.0);")
		and g_dmg.get_shader_parameter("sss_mask") is Texture2D
		and g_parts_intact.shader.code.contains("SSS_STRENGTH = pearl_weight")
		and g_fb_intact.shader.code.contains("SSS_STRENGTH = pearl_weight")
		and _compiles(g_intact) and _compiles(g_dmg) and _compiles(g_wreck),
		"glasswrights masked SSS activates decoupled from VS_STAGE1_LIGHT across hull, parts, _hull_thin fallback, and damage")
	_check(not g_wreck.shader.code.contains("SSS_STRENGTH")
		and not g_wreck.shader.code.contains("BACKLIGHT")
		and g_wreck.get_shader_parameter("sss_mask") == null,
		"glasswrights dead wrecks (fixed_wreck=true) emit zero SSS_STRENGTH and zero BACKLIGHT")

	# Evaluate live Glasswrights masked SSS GLSL math on CPU.
	var g_zero := _eval_sss(g_intact, 0.0, 80.0)
	var g_face := _eval_sss(g_intact, 1.0, 0.0)
	var g_edge := _eval_sss(g_intact, 1.0, 80.0)
	var g_edge_b: Vector3 = g_edge["BACKLIGHT"]
	_check(not g_zero.has("trouble") and not g_face.has("trouble") and not g_edge.has("trouble")
		and is_equal_approx(float(g_zero["SSS_STRENGTH"]), 0.0)
		and is_equal_approx(float(g_face["SSS_STRENGTH"]), 0.08)
		and float(g_edge["SSS_STRENGTH"]) > 0.13 and float(g_edge["SSS_STRENGTH"]) < 0.18
		and g_edge_b.z > g_edge_b.y and g_edge_b.y > g_edge_b.x and g_edge_b.z > 0.08,
		"glasswrights masked SSS evaluates zero at mask=0 and cool alabaster-pearl scatter at mask=1")

	# Dark-death / powered-off hulks: duplicating active intact or damaged masked SSS materials and passing
	# them through fx_death._wreck_power_off() must zero both SSS_STRENGTH and BACKLIGHT (leaving live originals lit).
	for pair: Array in [["chorus", c_intact, c_dmg], ["glasswrights", g_intact, g_dmg]]:
		var fac_name: String = str(pair[0])
		var live_intact := pair[1] as ShaderMaterial
		var live_dmg := pair[2] as ShaderMaterial
		var off_intact := live_intact.duplicate() as ShaderMaterial
		var off_dmg := live_dmg.duplicate() as ShaderMaterial
		DEATH._wreck_power_off(off_intact)
		DEATH._wreck_power_off(off_dmg)
		var ev_intact := _eval_sss(off_intact, 1.0, 80.0)
		var ev_dmg := _eval_sss(off_dmg, 1.0, 80.0)
		var dying := ShaderMaterial.new()
		dying.shader = Shader.new()
		dying.shader.code = DEATH.power_code(live_dmg.shader.code, fac_name == "glasswrights")
		_check(live_intact.get_shader_parameter("fx_power") == null
			and is_equal_approx(float(off_intact.get_shader_parameter("fx_power")), 0.0)
			and is_equal_approx(float(off_dmg.get_shader_parameter("fx_power")), 0.0)
			and not ev_intact.has("trouble") and not ev_dmg.has("trouble")
			and is_equal_approx(float(ev_intact["SSS_STRENGTH"]), 0.0)
			and (ev_intact["BACKLIGHT"] as Vector3).is_equal_approx(Vector3.ZERO)
			and is_equal_approx(float(ev_dmg["SSS_STRENGTH"]), 0.0)
			and (ev_dmg["BACKLIGHT"] as Vector3).is_equal_approx(Vector3.ZERO)
			and live_dmg.shader.code.count("uniform float fx_power") == 1
			and _compiles(dying),
			"%s dark-death _wreck_power_off zeroes SSS_STRENGTH and BACKLIGHT on intact/damaged copies and power_code compiles" % fac_name)

	# Cache invalidation: mutating albedo_texture or look_hull on the same material never returns a stale mask path.
	var mut_m := _paint("chorus", "hull", c_base)
	var path1: String = SURF.sss_mask_path(mut_m)
	mut_m.albedo_texture = _tex(Color(0.4, 0.4, 0.4), missing_dir.path_join("B20_11_base.png"))
	var path2: String = SURF.sss_mask_path(mut_m)
	mut_m.albedo_texture = _tex(Color(0.4, 0.4, 0.4), g_base)
	var path3: String = SURF.sss_mask_path(mut_m)
	mut_m.set_meta("look_hull", "glasswrights")
	var path4: String = SURF.sss_mask_path(mut_m)
	mut_m.set_meta("look_hull", "sunward")
	var path5: String = SURF.sss_mask_path(mut_m)
	_check(path1.ends_with("B20_11_hull_thin.png") and path2.is_empty() and path3.is_empty()
		and path4.ends_with("I16_11_hull_sss.png") and path5.is_empty(),
		"sss_mask_path cache invalidates cleanly when albedo_texture or look_hull changes")

	# VS_STAGE1_LIGHT=1 compatibility with masked SSS (no duplicate fx_power, compiles cleanly).
	OS.set_environment(SURF.ENV_STAGE1, "1")
	var c_s1 := SURF.wrap(_paint("chorus", "hull", c_base)) as ShaderMaterial
	var g_s1 := SURF.wrap(_paint("glasswrights", "hull", g_base)) as ShaderMaterial
	_check(_compiles(c_s1) and _compiles(g_s1)
		and c_s1.shader.code.count("uniform float fx_power") == 1
		and g_s1.shader.code.count("uniform float fx_power") == 1
		and c_s1.shader.code.contains("SSS_STRENGTH = chitin_weight")
		and g_s1.shader.code.contains("SSS_STRENGTH = pearl_weight")
		and g_s1.shader.code.contains("stage_stone"),
		"VS_STAGE1_LIGHT=1 composes cleanly with masked chorus and glasswrights SSS with zero duplicate uniforms")
	OS.unset_environment(SURF.ENV_STAGE1)


func _check_rim_floor() -> void:
	OS.unset_environment(SURF.ENV_STAGE1)
	OS.unset_environment(SURF.ENV_TOGGLE)
	OS.unset_environment(SURF.ENV_RIM_FLOOR)

	# Capture baseline (unset) across all 6 factions with authored low rim.
	var base := {}
	for fac: String in FACTIONS:
		var src := _paint(fac, "hull", "", {"authored_look": 1})
		var mat := SURF.wrap(src) as ShaderMaterial
		base[fac] = [mat.shader.code, mat.get_shader_parameter("hull_rim"), mat.get_shader_parameter("hull_rim_tint")]

	# Non-"1" values must be exact no-op parity with unset.
	for word: String in ["0", "", "true", "2"]:
		OS.set_environment(SURF.ENV_RIM_FLOOR, word)
		_check(not SURF.rim_floor_enabled(), "VS_HULL_RIM_FLOOR=\"%s\" stays OFF" % word)
		for fac: String in ["eclipse", "hullbreakers"]:
			var mat := SURF.wrap(_paint(fac, "hull", "", {"authored_look": 1})) as ShaderMaterial
			_check(mat.shader.code == base[fac][0]
				and is_equal_approx(float(mat.get_shader_parameter("hull_rim")), float(base[fac][1]))
				and is_equal_approx(float(mat.get_shader_parameter("hull_rim_tint")), float(base[fac][2])),
				"%s with VS_HULL_RIM_FLOOR=\"%s\" keeps exact baseline parity" % [fac, word])

	# Opt-in ON: lifts strictly eclipse and hullbreakers; other 4 factions and dead wrecks untouched.
	OS.set_environment(SURF.ENV_RIM_FLOOR, "1")
	_check(SURF.rim_floor_enabled(), "VS_HULL_RIM_FLOOR=1 enables opt-in rim contrast floor")
	for fac: String in FACTIONS:
		var src := _paint(fac, "hull", "", {"authored_look": 1})
		var intact := SURF.wrap(src) as ShaderMaterial
		var dmg := HULL.damage_material(intact, Transform3D.IDENTITY, {}, 9.5, fac == "chorus", false)
		var rim_val := float(intact.get_shader_parameter("hull_rim"))
		var tint_val := float(intact.get_shader_parameter("hull_rim_tint"))
		if fac in ["eclipse", "hullbreakers"]:
			var want: Array = SURF.RIM_FLOOR[fac]
			_check(rim_val >= float(want[0]) - 1e-5 and rim_val > float(base[fac][1])
				and tint_val >= float(want[1]) - 1e-5
				and intact.shader.code.contains("RIM = hull_rim;")
				and dmg.shader.code.contains("RIM = hull_rim;")
				and is_equal_approx(float(dmg.get_shader_parameter("hull_rim")), rim_val)
				and _compiles(intact) and _compiles(dmg),
				"%s lifts hull_rim to %.2f (from %.3f) intact and damaged when VS_HULL_RIM_FLOOR=1" % [fac, rim_val, float(base[fac][1])])
		else:
			_check(intact.shader.code == base[fac][0]
				and is_equal_approx(rim_val, float(base[fac][1]))
				and is_equal_approx(tint_val, float(base[fac][2])),
				"%s stays 100%% untouched when VS_HULL_RIM_FLOOR=1" % fac)

	# Turning rim_enabled=false on Eclipse still activates FEAT_RIM when VS_HULL_RIM_FLOOR=1,
	# and toggling back OFF produces a fresh wrapper without stale cached rim.
	var dark_ecl := _paint("eclipse", "hull", "", {"authored_look": 1})
	dark_ecl.rim_enabled = false
	dark_ecl.rim = 0.0
	var lifted := SURF.wrap(dark_ecl) as ShaderMaterial
	var wreck_ecl := HULL.damage_material(dark_ecl, Transform3D.IDENTITY, {}, 9.5, false, true)
	OS.unset_environment(SURF.ENV_RIM_FLOOR)
	var plain := SURF.wrap(dark_ecl) as ShaderMaterial
	_check(lifted != plain
		and lifted.shader.code.contains("RIM = hull_rim;")
		and float(lifted.get_shader_parameter("hull_rim")) >= 0.28 - 1e-5
		and not plain.shader.code.contains("RIM = hull_rim;")
		and is_equal_approx(float(plain.get_shader_parameter("hull_rim")), 0.0)
		and not wreck_ecl.shader.code.contains("RIM = hull_rim;"),
		"VS_HULL_RIM_FLOOR toggles wrapper cleanly on rimless Eclipse and never touches fixed wrecks")


func _run() -> void:
	temp_dir = OS.get_temp_dir().path_join("scoped_sss_5370_%d" % OS.get_process_id())
	_check_candidates()
	_check_masked_sss()
	_check_rim_floor()
	_rm_tree(temp_dir)
	for tex_item in _path_tex.values():
		if tex_item is Resource:
			(tex_item as Resource).resource_path = ""
	_path_tex.clear()
	OS.unset_environment(SURF.ENV_STAGE1)
	OS.unset_environment(SURF.ENV_TOGGLE)
	OS.unset_environment(SURF.ENV_RIM_FLOOR)
	STATIC_CACHES.clear_all()
	_check(logger.errors.is_empty(), "zero engine or shader errors during check %s" % [logger.errors.slice(0, 3)])
	OS.remove_logger(logger)
	print("SCOPED_SSS_AND_RIM_5370 %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
