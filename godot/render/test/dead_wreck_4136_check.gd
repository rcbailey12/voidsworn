extends SceneTree
# Issue 4136 (Phase 2C, Ryan's pick 2 = A): the one cold wreck rule, render/dead_wreck.gd, and every place that uses it.
#   1. All six factions: a hulk, a kit scrap and any copied material are matte (metal at most 0.25, none on Chorus and
#      Glasswright wrecks, roughness 0.86 with no roughness map, specular at most 0.20), unlit, inside their paint band and
#      free of the live look metas. The live material they came from is never touched.
#   2. The shader half of the rule compiles, comes last in fragment() and clears what the source lights itself with.
#   3. render/look_rim.gd: a wreck leaves both rim layers and takes the front fill, Glasswright glass included. A wreck in
#      another 3D world (the campaign map) keeps its own layers.
#   4. The debris cutter: an inside surface that still wears a live ship's glowing material goes cold on the chunk only.
#   5. A hulk hole: one parent named HoleHulk with 3 to 5 broken pieces of its own hull, solid wreckage on the outer hexes.
#   6. The campaign map: a stop's ships dim with the stop, never the shared paint and never twice; wrecks stay cold; the
#      map's tier layers are kept and the battle's front layer is never used there.
# GitHub has no built ships, so a hull made here stands in for every hulk code.

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const MESH_RETIRE := preload("res://render/mesh_retire.gd")
const LOOK := preload("res://render/look.gd")
const RIM := preload("res://render/look_rim.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const HD := preload("res://world/hull_debris.gd")
const BV := preload("res://world/blocker_visuals.gd")
const LIVING := preload("res://world/world_living.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const System := preload("res://ui/campaign/map3d_system.gd")
const MapSH := preload("res://ui/campaign/map3d_shaders.gd")

const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const EXPECTED_HULKS := {"B20_11": "chorus", "B21_11": "chorus", "C14s_23": "hullbreakers", "D20_23": "eclipse",
	"H8_23": "meridian", "I11_37": "glasswrights", "I15_11": "glasswrights", "V15_37": "sunward"}
const DONOR_GLOW_SHADER := "shader_type spatial;\nuniform vec4 tint : source_color = vec4(0.9, 0.8, 0.6, 1.0);\nvoid fragment() {\n\tALBEDO = tint.rgb; METALLIC = 0.9; ROUGHNESS = 0.1; SPECULAR = 0.9;\n\tRIM = 1.0; CLEARCOAT = 1.0; BACKLIGHT = vec3(0.8, 0.4, 0.2); SSS_STRENGTH = 0.6; EMISSION = vec3(5.0);\n}\n"
const HULK_SCENE := "res://dead_wreck_4136_hull.tscn"   # never written: the packed stand-in takes over the path
const RIMS := LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER
const HS := 10.0
const HW := 17.320508   # sqrt(3) * HS, render/board.gd hex_world


class _Errors extends Logger:
	var shader: Array[String] = []

	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool, kind: int,
			_traces: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SHADER or code.contains("Shader compilation failed"):
			shader.append(code + " " + why)

	func _log_message(_message: String, _error: bool) -> void:
		pass


class MapHost extends RefCounted:
	var C := {"RUN": {"sector": 1, "pos": "a"}}
	func px(value): return value


var failures := 0
var _errs := _Errors.new()
var _keep: Array = []


func _init() -> void:
	GUARD.arm(self, "dead_wreck_4136_check", 120.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _report(ok: bool, what: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		failures += 1


func _run() -> void:
	OS.add_logger(_errs)
	_materials()
	_shared_copies()
	_shaders()
	_rim_layers()
	_debris_inside()
	_hole_hulk()
	_map_stop()
	_map_wrecks()
	_report(_errs.shader.is_empty(), "every cold shader compiles %s" % "; ".join(_errs.shader.slice(0, 2)))
	OS.remove_logger(_errs)
	_keep.clear()
	A4P._man = {}
	await process_frame
	quit(0 if failures == 0 else 1)


# ---------------- what to make ----------------
func _tex(c: Color) -> ImageTexture:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return ImageTexture.create_from_image(img)


# a live hull's paint with everything a dead one must lose
func _live(paint := Color(0.8, 0.7, 0.5)) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	_dress(m, paint)
	m.metallic = 0.9
	m.metallic_texture = _tex(Color(0.5, 0.5, 0.5))
	m.roughness = 0.15
	m.roughness_texture = _tex(Color(0.3, 0.3, 0.3))
	return m


func _dress(m: BaseMaterial3D, paint: Color) -> void:
	m.albedo_color = paint
	m.albedo_texture = _tex(Color(0.9, 0.9, 0.9))
	m.metallic_specular = 0.8
	m.clearcoat_enabled = true
	m.clearcoat = 1.0
	m.rim_enabled = true
	m.rim = 1.0
	m.anisotropy_enabled = true
	m.anisotropy = 0.7
	m.backlight_enabled = true
	m.backlight = Color.WHITE
	m.subsurf_scatter_enabled = true
	m.emission_enabled = true
	m.emission = Color(1.0, 0.6, 0.2)
	m.emission_energy_multiplier = 6.0
	m.next_pass = StandardMaterial3D.new()
	for key in ["look_hull", "look_rim_soft", "look_rim_none", "look_raw", "look_baked_k", "look_baked_fac", "look_baked_hash"]:
		m.set_meta(key, true)
	m.set_meta("own_note", 7)


func _state(m: Material) -> Dictionary:
	var out := {}
	for p in m.get_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_STORAGE:
			out[p["name"]] = m.get(p["name"])
	for key in m.get_meta_list():
		out["meta|" + key] = m.get_meta(key)
	return out


# Its paint is unbound first, as main.gd does, or the renderer reads a cold override that has already gone.
func _free_wreck(n: Node) -> void:
	MESH_RETIRE.detach_tree(n)
	n.free()


# What breaks the rule in one wreck material, or "" when it holds.
func _cold(m: Material, fac: String, band: Vector2) -> String:
	if m == null:
		return "no material"
	if not DEAD.is_dead_material(m):
		return "not tagged"
	if m.next_pass != null:
		return "a second pass"
	for key in m.get_meta_list():
		if String(key) in ["look_hull", "look_rim_soft", "look_rim_none", "look_raw"] or String(key).begins_with("look_baked"):
			return "live meta " + key
	var metal_cap := 0.0 if fac in ["chorus", "glasswrights"] else 0.25
	if m is ShaderMaterial and (m as ShaderMaterial).shader.code == MapSH.ROCK:
		return _cold_rock(m as ShaderMaterial, fac, band)
	if m is ShaderMaterial:
		var limits: Variant = (m as ShaderMaterial).get_shader_parameter("dead_wreck_limits")
		if not (limits is Vector4):
			return "a shader with no limits"
		if limits.z > metal_cap + 1e-5 or limits.y > band.y + 1e-5:
			return "shader limits %s" % str(limits)
		return _cold_text((m as ShaderMaterial).shader.code)
	if not m is StandardMaterial3D:
		return "a " + m.get_class()
	var b := m as StandardMaterial3D
	if b.metallic > metal_cap + 1e-5:
		return "metal %.2f" % b.metallic
	if b.roughness < DEAD.ROUGHNESS - 1e-5 or b.roughness_texture != null:
		return "roughness %.2f, map %s" % [b.roughness, b.roughness_texture]
	if b.metallic_specular > 0.20 + 1e-5:
		return "specular %.2f" % b.metallic_specular
	if b.emission_enabled or b.emission_energy_multiplier != 0.0:
		return "emission"
	if b.clearcoat_enabled or b.rim_enabled or b.anisotropy_enabled or b.backlight_enabled or b.subsurf_scatter_enabled:
		return "shine"
	if b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return "unshaded"
	var y := DEAD.effective_luma(DEAD.texture_mean(b), b.albedo_color)
	if y < band.x - 1e-3 or y > band.y + 1e-3:
		return "paint %.4f outside %s" % [y, str(band)]
	return ""


# The map's rock shader is cold through its settings alone, worked out here at the worst its noise can do.
func _cold_rock(m: ShaderMaterial, fac: String, band: Vector2) -> String:
	var metal := float(m.get_shader_parameter("metal"))
	var rf_val: Variant = m.get_shader_parameter("rough_floor")
	var rfloor := float(rf_val) if rf_val != null else 0.34
	var peak: float = (0.48 + 0.72) * (0.82 + 0.36)
	if metal > (0.0 if fac in ["chorus", "glasswrights"] else 0.25) or maxf(0.92 - metal * 0.44 - 0.08, rfloor) < DEAD.ROUGHNESS - 1e-4 or lerpf(0.14, 0.36, metal) > 0.20:
		return "rock metal %.2f rough_floor %.2f" % [metal, rfloor]
	if float(m.get_shader_parameter("ember")) != 0.0 or float(m.get_shader_parameter("rim_strength")) != 0.0:
		return "a lit rock"
	var y := DEAD.linear_luma(m.get_shader_parameter("tint")) * peak
	return "" if y <= band.y + 1e-3 else "rock paint %.4f" % y


# the rule has to be the last thing a shader's fragment() does
func _cold_text(code: String) -> String:
	var at := code.rfind("dead_wreck_limits.z")
	if at < 0:
		return "no clamp"
	var rule := code.substr(at)
	if not (rule.contains("ROUGHNESS = max(ROUGHNESS, 0.86)") and rule.contains("SPECULAR = min(SPECULAR, 0.20)")):
		return "a loose clamp"
	if code.count("EMISSION") > 0 and not code.contains("uniform bool cold_debris") and not rule.contains("EMISSION = vec3(0.0);"):
		return "lit"
	return ""


# ---------------- 1. materials ----------------
func _materials() -> void:
	for fac: String in FACTIONS:
		var band := Vector2(0.005, 0.03) if fac == "chorus" else Vector2(0.005, 0.045)
		var bad: Array[String] = []
		for paint: Color in [Color(0.95, 0.95, 1.0), Color(0.8, 0.5, 0.3), Color(0.25, 0.3, 0.5)]:
			var src := _live(paint)
			var before := _state(src)
			var got := {"hulk": _cold(A4P.derelict(src, fac), fac, band), "copy": _cold(DEAD.cold(src, fac, band), fac, band),
				"scrap": _cold(DEAD.cold(src, fac, DEAD.SCRAP_BAND, DEAD.DEAD_DIM), fac, Vector2(0.0, 0.045))}
			for what in got:
				if got[what] != "":
					bad.append("%s %s: %s" % [what, str(paint), got[what]])
			if _state(src) != before:
				bad.append("the live material changed")
		var orm := ORMMaterial3D.new()
		_dress(orm, Color(0.8, 0.7, 0.6))
		orm.orm_texture = _tex(Color(1.0, 0.2, 0.9))
		var orm_before := _state(orm)
		var from_orm := DEAD.cold(orm, fac, band) as StandardMaterial3D
		if _cold(from_orm, fac, band) != "" or from_orm.ao_texture != orm.orm_texture or from_orm.albedo_texture != orm.albedo_texture \
				or from_orm.uv1_triplanar or _state(orm) != orm_before:
			bad.append("a packed-map material: " + _cold(from_orm, fac, band))
		var orm_hulk := A4P.derelict(orm, fac)
		if not (orm_hulk is StandardMaterial3D) or (orm_hulk is ORMMaterial3D) or _cold(orm_hulk, fac, band) != "" \
				or _state(orm) != orm_before:
			bad.append("derelict ORM material: %s (%s)" % [orm_hulk.get_class(), _cold(orm_hulk, fac, band)])
		if _cold(DEAD.cold(null, fac, band), fac, band) != "":
			bad.append("a surface with no material")
		_report(bad.is_empty(), "%s wrecks are matte, unlit and dark, and the live paint is untouched %s" % [fac, "; ".join(bad)])
	# End-to-end check: a Glasswright hull carrying ORMMaterial3D passed through A4P.hulk() and DEAD.apply() converts to StandardMaterial3D.
	var gw_orm := ORMMaterial3D.new()
	_dress(gw_orm, Color(0.85, 0.9, 0.95))
	gw_orm.orm_texture = _tex(Color(1.0, 0.15, 0.85))
	var gw_before := _state(gw_orm)
	var gw_mesh := _hull_mesh(gw_orm, gw_orm)
	var gw_mi := MeshInstance3D.new()
	gw_mi.mesh = gw_mesh
	var gw_root := Node3D.new()
	gw_root.add_child(gw_mi)
	gw_mi.owner = gw_root
	var gw_ps := PackedScene.new()
	gw_ps.pack(gw_root)
	gw_root.free()
	var gw_hulk := A4P.hulk("I11_37", {"scene": gw_ps, "paint": {}})
	var gw_ok := gw_hulk != null
	if gw_ok:
		for n in gw_hulk.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			for s in mi.mesh.get_surface_count():
				var am := mi.get_active_material(s)
				gw_ok = gw_ok and (am is StandardMaterial3D) and not (am is ORMMaterial3D) and _cold(am, "glasswrights", DEAD.HULK_BAND) == ""
		_free_wreck(gw_hulk)
	var gw_apply := Node3D.new()
	var gw_apply_mi := MeshInstance3D.new()
	gw_apply_mi.mesh = gw_mesh
	gw_apply.add_child(gw_apply_mi)
	DEAD.apply(gw_apply, "glasswrights", DEAD.HULK_BAND)
	for s in gw_apply_mi.mesh.get_surface_count():
		var am := gw_apply_mi.get_active_material(s)
		gw_ok = gw_ok and (am is StandardMaterial3D) and not (am is ORMMaterial3D) and _cold(am, "glasswrights", DEAD.HULK_BAND) == ""
	gw_apply.free()
	_report(gw_ok and _state(gw_orm) == gw_before,
		"Glasswright ORMMaterial3D converts to cold StandardMaterial3D through A4P.hulk() and DEAD.apply() with source untouched")
	# hue and pattern stay: blue paint is still blue, its map is still there, and other notes on the material survive
	var blue := _live(Color(0.2, 0.35, 0.9))
	var dead := DEAD.cold(blue, "meridian") as StandardMaterial3D
	_report(dead.albedo_color.b > dead.albedo_color.g and dead.albedo_color.g > dead.albedo_color.r
		and dead.albedo_texture == blue.albedo_texture and dead.metallic_texture == blue.metallic_texture
		and dead.get_meta("own_note") == 7, "a wreck keeps its faction hue, its paint map and its other notes")
	var lit := LOOK.hull(_live(), "glasswrights", true)
	_report(lit.has_meta("look_hull") and _cold(A4P.derelict(lit as BaseMaterial3D, "glasswrights"), "glasswrights", DEAD.HULK_BAND) == ""
		and lit.has_meta("look_hull"), "a real LOOK.hull Glasswright finish goes cold on the wreck and stays on the ship")


func _shared_copies() -> void:
	var src := _live()
	var a := DEAD.cold_shared(src, "sunward")
	var same := DEAD.cold_shared(src, "sunward")
	var other := DEAD.cold_shared(src, "chorus", DEAD.CHORUS_HULK_BAND)
	var again := DEAD.cold_shared(a, "sunward")
	_report(a == same and a != src and other != a and again == a,
		"wrecks of one hull share one cold copy, another faction gets its own, and a cold material is not copied twice")
	var held: WeakRef = weakref(a)
	a = null
	same = null
	again = null
	_report(held.get_ref() == null, "the cache does not keep a cold copy alive")


# ---------------- 2. shaders ----------------
func _shaders() -> void:
	var glowing := "shader_type spatial;\nuniform vec4 tint : source_color = vec4(1.0);\nvoid fragment() {\n\tALBEDO = tint.rgb; // }\n" \
		+ "\tMETALLIC = 1.0;\n\tROUGHNESS = 0.05;\n\tSPECULAR = 1.0;\n\tRIM = 1.0;\n\tCLEARCOAT = 1.0;\n\tEMISSION = vec3(4.0);\n\tif (tint.a < 0.5) { ALBEDO *= 0.5; }\n}\n" \
		+ "void light() {\n\tDIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR;\n}\n"
	var live := ShaderMaterial.new()
	live.shader = Shader.new()
	live.shader.code = glowing
	live.set_shader_parameter("tint", Color(0.2, 0.4, 0.9))
	live.set_meta("look_hull", "meridian")
	var cold := DEAD.cold(live, "glasswrights") as ShaderMaterial
	var code := cold.shader.code
	var rule := code.substr(code.rfind("dead_wreck_limits.z"))
	_report(_cold(cold, "glasswrights", DEAD.HULK_BAND) == "" and rule.contains("RIM = 0.0;") and rule.contains("CLEARCOAT = 0.0;")
		and code.find("dead_wreck_limits.z") > code.find("ALBEDO *= 0.5") and code.find("dead_wreck_limits.z") < code.find("void light()")
		and cold.get_shader_parameter("tint") == Color(0.2, 0.4, 0.9)
		and live.shader.code == glowing and live.has_meta("look_hull") and live.get_shader_parameter("dead_wreck_limits") == null,
		"a shader wreck is held to the rule at the end of fragment(), and the live shader keeps its own code and settings")
	_report(DEAD.cold_code(code) == code and DEAD.cold_code(glowing.replace("\n", "\r\n")) == code, "the rule is added once, whatever the line ends")
	# the uniform list is empty when a shader fails to build, so this proves the cold text really compiled
	for pair in [["a glowing hull", code], ["a map hull", MapSH.dead_hull(false)], ["a torn map hull", MapSH.dead_hull(true)],
			["a hole's plain wreck", (BV._cold_plain() as ShaderMaterial).shader.code]]:
		var sh := Shader.new()
		sh.code = pair[1]
		var names := sh.get_shader_uniform_list().map(func(u): return str(u["name"]))
		_report("dead_wreck_limits" in names and _cold_text(pair[1]) == "", "%s shader builds with the cold rule last %s" % [pair[0], _cold_text(pair[1])])

	# the figures _cold_rock() is worked out from
	for line in ["ALBEDO = tint * (0.48 + 0.72 * n) * (0.82 + 0.36 * g);", "ROUGHNESS = clamp(0.92 - metal * 0.44 + (0.5 - g) * 0.16, rough_floor, 0.96);",
			"METALLIC = metal * (0.65 + 0.35 * g);", "SPECULAR = mix(0.14, 0.36, metal);"]:
		_report(MapSH.ROCK.contains(line), "the map's rock shader still reads " + line)
	_report(not DEAD.is_dead_material(BV.wreck_material()) and BV.wreck_material().shader.code == LIVING.WRECK_SHADER.replace("%NOISE%", BV.WS.NOISE),
		"the field's shared wreck shader itself is left as it was")


# ---------------- 3. rim light layers ----------------
func _box(m: Material, layers := 1) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	mi.material_override = m
	mi.layers = layers
	return mi


func _rim_layers() -> void:
	var rim: Node3D = RIM.new()
	root.add_child(rim)
	var bad: Array[String] = []
	for fac: String in FACTIONS:
		var plain := StandardMaterial3D.new()
		plain.albedo_texture = _tex(Color(0.5, 0.5, 0.5))
		var paint := LOOK.hull(plain, fac)
		var ship := _box(paint)
		root.add_child(ship)
		rim._mark(ship)
		var live_layers := ship.layers
		for start in [1, 1 | LOOK.RIM_LAYER, 1 | LOOK.RIM_SOFT_LAYER, 1 | RIMS | LOOK.FRONT_LAYER]:
			var wreck := _box(DEAD.cold(paint, fac), start)
			root.add_child(wreck)
			rim._mark(wreck)
			if wreck.layers != (1 | LOOK.FRONT_LAYER):
				bad.append("%s from %d: %d" % [fac, start, wreck.layers])
			wreck.free()
		if fac != "glasswrights" and live_layers & RIMS == 0:
			bad.append("%s live hull lost its rim" % fac)
		ship.free()
	# a tagged parent is enough, and so is the tag alone when the paint still says "look_rim_none"
	var hulk := Node3D.new()
	DEAD.tag(hulk)
	var glass := StandardMaterial3D.new()
	glass.set_meta("look_hull", "glasswrights")
	glass.set_meta("look_rim_none", true)
	var part := _box(glass, 1 | LOOK.RIM_LAYER)
	hulk.add_child(part)
	root.add_child(hulk)
	rim._mark(part)
	_report(bad.is_empty() and part.layers == (1 | LOOK.FRONT_LAYER),
		"wrecks of all six factions leave both rim layers and take the front fill; live hulls keep theirs %s" % "; ".join(bad))
	# a wreck StageIn is still holding back keeps waiting and gets the right layers with its first draw
	part.set_meta(STAGE_IN.META, 1 | LOOK.RIM_LAYER)
	part.layers = STAGE_IN.BIT
	rim._mark(part)
	_report(part.layers == STAGE_IN.BIT and int(part.get_meta(STAGE_IN.META)) == (1 | LOOK.FRONT_LAYER), "a wreck waiting for its first draw stays hidden")
	# the campaign map draws in its own world: the battle's layer never lands on it
	var vp := SubViewport.new()
	vp.own_world_3d = true
	root.add_child(vp)
	var bad_map := 0
	for layer in [Map3D.LAYER_AHEAD, Map3D.LAYER_BEHIND, Map3D.LAYER_SCENERY]:
		var far := _box(DEAD.cold(_live(), "eclipse"), layer)
		vp.add_child(far)
		rim._mark(far)
		bad_map += int(far.layers != layer)
	_report(bad_map == 0, "a wreck in the campaign map's own world keeps its map layer")
	for n in [hulk, vp, rim]:
		n.free()


# ---------------- 4. the debris cutter ----------------
# A small ship hull about one unit long: a plated skin and a glowing room inside, in two surfaces.
func _hull_mesh(skin: Material, room: Material) -> ArrayMesh:
	var out := ArrayMesh.new()
	for part in [[Vector3(1.0, 0.24, 0.34), skin], [Vector3(0.7, 0.1, 0.16), room]]:
		var box := BoxMesh.new()
		box.size = part[0]
		box.subdivide_width = 15
		box.subdivide_height = 3
		box.subdivide_depth = 5
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		out.surface_set_material(out.get_surface_count() - 1, part[1])
	return out


func _debris_inside() -> void:
	for fac: String in FACTIONS:
		var skin := LOOK.hull(_live(), fac, true)
		var room := _live(Color(0.9, 0.8, 0.6))
		var room_before := _state(room)
		var mesh := _hull_mesh(skin, room)
		var surfs: Array = []
		for i in mesh.get_surface_count():
			surfs.append({"arrays": mesh.surface_get_arrays(i), "xf": Transform3D(Basis.from_scale(Vector3.ONE * 20.0), Vector3.ZERO),
				"mat": mesh.surface_get_material(i), "fmt": mesh.surface_get_format(i), "interior": i == 1})   # the cutter leaves a room its own material
		var bad: Array[String] = []
		var rooms := 0
		for chunk: Dictionary in HD.cut_source({"faction": fac, "surfs": surfs, "placeholder": false}):
			var plain := HD.DEATH._piece_mesh(chunk.duplicate(), true)   # the cutter's own finish, before the cold rule
			for i in plain.get_surface_count():
				rooms += int(plain.surface_get_material(i) == room)
			var built := HD.build_mesh(chunk)
			for i in built.get_surface_count():
				var m := built.surface_get_material(i)
				var why := _cold(m, fac, Vector2(0.0, 0.10))
				if why != "":
					bad.append(why)
				elif m is ShaderMaterial and (float(m.get_shader_parameter("fx_power") if m.get_shader_parameter("fx_power") != null else 0.0) != 0.0):
					bad.append("powered")
		_report(bad.is_empty() and rooms > 0, "%s debris: %d pieces would wear the ship's lit rooms, every chunk surface is cold %s" % [fac, rooms, "; ".join(bad.slice(0, 3))])
		_report(_state(room) == room_before and room.emission_enabled and skin.has_meta("look_hull"), "%s ship keeps its lit rooms and its finish" % fac)


# ---------------- 5. the hulk hole ----------------
func _hw(q: float, r: float) -> Vector3:
	return Vector3(HW * (q + r / 2.0), 0.0, 1.5 * HS * r)


# Synthetic donor materials for `fac`: ORM exterior, LOOK.hull finish, unshaded emissive glass/sac/window,
# glowing spatial shader, and glowing material_overlay so A4P.hulk() runs hermetically without installed GLBs.
func _donor_materials(fac: String) -> Array[Material]:
	var paint := Color(0.92, 0.95, 1.0) if fac == "glasswrights" else (Color(0.88, 0.72, 0.56) if fac == "chorus" else Color(0.8, 0.7, 0.5))
	var orm := ORMMaterial3D.new()
	_dress(orm, paint)
	orm.orm_texture = _tex(Color(1.0, 0.15, 0.85))
	var accent := _live(Color(0.82, 0.96, 1.0, 0.65) if fac == "glasswrights" else (Color(0.92, 0.72, 0.52) if fac == "chorus" else Color(0.9, 0.82, 0.65)))
	accent.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	accent.emission_energy_multiplier = 8.0 if fac == "glasswrights" else (7.0 if fac == "chorus" else 6.0)
	accent.emission_texture = _tex(Color(0.8, 0.95, 1.0) if fac == "glasswrights" else Color(1.0, 0.65, 0.35))
	accent.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if fac == "glasswrights" else BaseMaterial3D.TRANSPARENCY_DISABLED
	if fac == "chorus": accent.backlight = Color(1.0, 0.45, 0.25)
	var glow := ShaderMaterial.new()
	glow.shader = Shader.new()
	glow.shader.code = DONOR_GLOW_SHADER
	glow.set_shader_parameter("tint", Color(0.75, 0.95, 1.0) if fac == "glasswrights" else Color(0.95, 0.68, 0.42))
	glow.next_pass = StandardMaterial3D.new()
	glow.set_meta("look_hull", fac)
	return [orm, LOOK.hull(_live(paint), fac, true), accent, glow, _live(Color(1.0, 0.8, 0.4))]


func _check_donor_hulk(code: String, fac: String, band: Vector2) -> String:
	var orphans0 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var sources := _donor_materials(fac)
	var before := sources.map(func(src): return _state(src))
	var mesh := ArrayMesh.new()
	var arrays := BoxMesh.new().get_mesh_arrays()
	for i in 4:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(i, sources[i])
	var mi_src := MeshInstance3D.new()
	mi_src.mesh = mesh
	mi_src.material_overlay = sources[4]
	var root_src := Node3D.new()
	root_src.add_child(mi_src)
	mi_src.owner = root_src
	var scene := PackedScene.new()
	scene.pack(root_src)
	root_src.free()
	var hulk := A4P.hulk(code, {"scene": scene, "paint": {}})
	if hulk == null: return "A4P.hulk returned null"
	var bad: Array[String] = []
	if str(hulk.get_meta("hulk_faction", "")) != fac or not DEAD.is_dead(hulk): bad.append("root meta or dead tag")
	var seen := 0
	for mi: MeshInstance3D in hulk.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null: continue
		if not DEAD.is_dead(mi) or mi.material_overlay != null: bad.append("mesh not dead or overlay kept")
		for s in mi.mesh.get_surface_count():
			seen += 1
			var am := mi.get_active_material(s)
			var why := "stayed ORM" if am is ORMMaterial3D else ("not dead material" if not DEAD.is_dead_material(am) else _cold(am, fac, band))
			if why != "":
				bad.append("surface %d: %s" % [s, why])
			elif am is ShaderMaterial:
				var sh := (am as ShaderMaterial).shader
				var names: Array = sh.get_shader_uniform_list().map(func(u): return str(u["name"]))
				var rule := sh.code.substr(sh.code.rfind("dead_wreck_limits.z"))
				if not ("dead_wreck_limits" in names and ["RIM = 0.0;", "CLEARCOAT = 0.0;", "BACKLIGHT = vec3(0.0);", "SSS_STRENGTH = 0.0;"].all(func(k): return rule.contains(k))):
					bad.append("shader surface %d incomplete blackout" % s)
	if seen != 4: bad.append("checked %d/4 surfaces" % seen)
	_free_wreck(hulk)
	if int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) > orphans0: bad.append("leaked orphan node")
	for i in sources.size():
		if _state(sources[i]) != before[i]: bad.append("live source %d mutated" % i)
	return "; ".join(bad)


func _hole_hulk() -> void:
	var room := _live(Color(0.9, 0.8, 0.6))
	var mi := MeshInstance3D.new()
	mi.mesh = _hull_mesh(_live(), room)
	var scene_root := Node3D.new()
	scene_root.add_child(mi)
	mi.owner = scene_root
	var scene := PackedScene.new()
	scene.pack(scene_root)
	scene_root.free()
	scene.take_over_path(HULK_SCENE)
	_keep.append(scene)
	var ships := {}
	var donor_owner := {}
	var donors: Array[String] = []
	var dups := 0
	for fac_key in A4P.HULKS:
		for raw_code in A4P.HULKS[fac_key]:
			var donor_code := str(raw_code)
			ships[donor_code] = {"res": HULK_SCENE}
			dups += int(donor_owner.has(donor_code))
			donor_owner[donor_code] = str(fac_key)
			if donor_code not in donors: donors.append(donor_code)
	donors.sort()
	A4P._man = {"ships": ships}
	var all_facs := A4P.HULKS.size() == FACTIONS.size() and FACTIONS.all(func(f): return A4P.HULKS.has(f))
	_report(all_facs and dups == 0 and donors.size() == EXPECTED_HULKS.size() and donor_owner == EXPECTED_HULKS,
		"A4P.HULKS maps all 8 derelict donors across 6 factions to their exact expected owners including Wave 4A cruisers B21_11 and I15_11 (%s)" % str(donor_owner))
	var cells: Array = []
	for q in range(-2, 3):
		for r in range(-2, 3):
			if absi(q + r) <= 2:
				cells.append([q, r])
	cells.append_array([[3, -1], [3, -2], [-3, 2], [-3, 3]])   # a ragged edge past the round core
	for code: String in donors:
		var expected_fac := str(EXPECTED_HULKS.get(code, ""))
		var fac := A4P.hulk_faction(code)
		var band := DEAD.hulk_band(fac)
		var want_band := DEAD.CHORUS_HULK_BAND if expected_fac == "chorus" else DEAD.HULK_BAND
		_report(expected_fac != "" and str(donor_owner.get(code, "")) == expected_fac and fac == expected_fac
			and band == want_band and band.x > 0.0 and band.y > band.x,
			"%s resolves expected faction %s (got %s) and valid hulk band %s" % [code, expected_fac, fac, str(band)])
		var check_fac := expected_fac if expected_fac != "" else fac
		var check_band := want_band if expected_fac != "" else band
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(code)
		var hulk := BV.broken_hulk(code, rng)
		var bad := "" if hulk != null else "no hulk"
		var sizes: Array[float] = []
		if hulk != null:
			var along: Array[float] = []
			if not DEAD.is_dead(hulk): bad = "broken hulk not dead"
			for piece: MeshInstance3D in hulk.get_children():
				if not DEAD.is_dead(piece) and bad == "": bad = "broken piece not dead"
				var box := piece.mesh.get_aabb()
				sizes.append(box.size.x * box.size.y * box.size.z)
				along.append((piece.transform * box).get_center().x)
				for i in piece.mesh.get_surface_count():
					var why := _cold(piece.get_active_material(i), check_fac, check_band)
					if why != "":
						bad = why
			if sizes.size() < 3 or sizes.size() > 5:
				bad = "%d pieces" % sizes.size()
			elif sizes.max() < sizes.min() * 1.25:
				bad = "even slices"
			elif along.max() - along.min() < BV.HULK_HOLE_MAX_LEN * 0.5:
				bad = "a heap, not a ship"
			_free_wreck(hulk)
		_report(bad == "", "%s %s breaks into %d uneven cold pieces laid out along the ship %s" % [check_fac, code, sizes.size(), bad])
		var donor_bad := _check_donor_hulk(code, check_fac, check_band)
		_report(donor_bad == "", "%s %s A4P.hulk blacks out live, ORM, emissive/glass/sac and shader surfaces %s" % [check_fac, code, donor_bad])
	var board: Node3D = BV.new()
	root.add_child(board)
	board.build({"map": {"holes": [{"kind": "hulk", "cells": cells}]}}, _hw)
	var hulks := board.find_children("*", "Node3D", true, false).filter(func(n): return n.has_meta("hole_piece"))
	var pieces := 0
	var outer := {}
	var lit := ""
	for cell in cells:
		var n: Node3D = board.visuals.get("%d,%d" % [cell[0], cell[1]])
		if n == null:
			lit = "a hex with nothing on it"
		elif not n.has_meta("hole_piece"):
			outer[n] = true
	for g: GeometryInstance3D in board.find_children("*", "GeometryInstance3D", true, false):
		if g is MeshInstance3D and DEAD.is_dead(g):
			for i in (g as MeshInstance3D).mesh.get_surface_count():
				if not DEAD.is_dead_material(g.material_override if g.material_override != null else (g as MeshInstance3D).get_active_material(i)):
					lit = "a live surface under " + str(g.get_parent().name)
	if hulks.size() == 1:
		pieces = hulks[0].find_children("*", "MeshInstance3D", true, false).size()
	_report(hulks.size() == 1 and hulks[0].name == "HoleHulk" and hulks[0].get_parent() == board and pieces >= 3 and pieces <= 5 and lit == "",
		"a %d hex hulk hole keeps one HoleHulk parent, its ship in %d pieces, all cold %s" % [cells.size(), pieces, lit])
	var thin := 0
	for n: Node3D in outer:
		var solid := n.find_children("*", "MeshInstance3D", true, false).filter(func(p): return p.transform.basis.get_scale().x * p.get_aabb().size.length() > 8.0)
		thin += int(solid.size() < 3)
	_report(outer.size() > 0 and thin == 0, "each of its %d outer hexes holds a solid heap of wreckage" % outer.size())
	board.free()


# ---------------- 6. the campaign map ----------------
func _map_stop() -> void:
	var chart := Map3D.new()
	chart.ui = MapHost.new()
	chart.backdrop = true
	root.add_child(chart)
	chart.set_process(false)
	var world := Node3D.new()
	chart.vp.add_child(world)
	var shared := _live()   # one ship paint worn by two stops and by a battle ship
	var docked_mesh_mat := _live(Color(0.5, 0.6, 0.8))   # V4-baked docked ship: emissive StandardMaterial3D on mesh only, no override
	var docked_base := docked_mesh_mat.emission_energy_multiplier
	var system := System.new()
	var stops: Array = []
	for i in 2:
		var stop := Node3D.new()
		var ship := MeshInstance3D.new()
		ship.mesh = _hull_mesh(StandardMaterial3D.new(), StandardMaterial3D.new())
		ship.set_surface_override_material(0, shared)
		ship.set_surface_override_material(1, shared)
		stop.add_child(ship)
		var docked := MeshInstance3D.new()
		docked.mesh = _hull_mesh(docked_mesh_mat, StandardMaterial3D.new())
		stop.add_child(docked)
		var rock := _box(system.mat("ROCK", {"rim_strength": 0.6, "ember": 0.5}))
		stop.add_child(rock)
		var wreck := _box(DEAD.cold(_live(), "hullbreakers"))
		stop.add_child(wreck)
		world.add_child(stop)
		stops.append({"obj": stop, "ship": ship, "docked": docked, "rock": rock.material_override, "wreck": wreck})
	var first: Dictionary = stops[0]
	var base := shared.emission_energy_multiplier
	var ok := true
	var docked_ok := true
	var layers := true
	for tier in [1, 2, 1, 0, 2, 2, 1]:
		chart._set_tier(first, tier)
		var worn := (first["ship"] as MeshInstance3D).get_surface_override_material(0) as StandardMaterial3D
		var k: float = Map3D.TIER_LIGHT[tier]
		ok = ok and worn != shared and worn == first["ship"].get_surface_override_material(1) and is_equal_approx(worn.emission_energy_multiplier, base * k)
		ok = ok and is_equal_approx(float(first["rock"].get_shader_parameter("rim_strength")), 0.6 * k)
		var docked_mi := first["docked"] as MeshInstance3D
		var docked_worn := docked_mi.get_surface_override_material(0) as StandardMaterial3D
		docked_ok = docked_ok and docked_worn != null and docked_worn != docked_mesh_mat and is_equal_approx(docked_worn.emission_energy_multiplier, docked_base * k)
		docked_ok = docked_ok and docked_mi.mesh.surface_get_material(0) == docked_mesh_mat and is_equal_approx(docked_mesh_mat.emission_energy_multiplier, docked_base) and not docked_mesh_mat.has_meta(Map3D.MAP_OWN)
		var want: int = [1, Map3D.LAYER_AHEAD, Map3D.LAYER_BEHIND][tier]
		for v: VisualInstance3D in first["obj"].find_children("*", "VisualInstance3D", true, false):
			layers = layers and v.layers == want and v.layers & LOOK.FRONT_LAYER == 0
	_report(ok, "a stop's ship windows and rock rims dim with its tier, from the full value every time")
	_report(docked_ok and (stops[1]["docked"] as MeshInstance3D).get_surface_override_material(0) == null,
		"a V4-baked docked ship with mesh-only emissive material dims with its stop tier and leaves the shared mesh material untouched")
	_report(layers, "each tier keeps its own map layer, wrecks included, and never the battle's front layer")
	var other := (stops[1]["ship"] as MeshInstance3D).get_surface_override_material(0)
	_report(is_equal_approx(shared.emission_energy_multiplier, base) and other == shared and not shared.has_meta(Map3D.MAP_OWN),
		"dimming one stop leaves the shared paint and the other stop alone")
	# gathering a dimmed stop again starts from the full glow, not the dimmed one
	chart._set_tier(first, 2)
	var parts: Dictionary = chart._parts(first["obj"])
	_report(parts["std"].size() == 2 and parts["std"].all(func(row): return is_equal_approx(float(row[1]), base)), "gathering a dimmed stop again never dims it twice")
	var wreck_mat: Material = first["wreck"].material_override
	var touched: bool = parts["std"].any(func(row): return row[0] == wreck_mat) or parts["gains"].any(func(row): return row[0] == wreck_mat)
	_report(not touched and _cold(wreck_mat, "hullbreakers", DEAD.HULK_BAND) == "", "a wreck at a stop has no light to dim and stays cold")
	chart.free()


func _map_wrecks() -> void:
	var chart := Map3D.new()
	chart.ui = MapHost.new()
	chart.backdrop = true
	root.add_child(chart)
	chart.set_process(false)
	var world := Node3D.new()
	chart.vp.add_child(world)
	var system := System.new()
	system.rng = RandomNumberGenerator.new()
	system.rng.seed = 4136
	system.set_sector(1)
	chart.sys = system
	for fac: String in FACTIONS:
		var field := Node3D.new()
		world.add_child(field)
		system.wreck_scraps(field, 5, 2.4, chart._wreck_scorch_tint(fac), null, fac)
		var glowing := 0
		for batch in field.get_children():
			glowing += int(batch is MultiMeshInstance3D and float(batch.material_override.get_shader_parameter("rim_strength")) > 0.0)
		chart._cool_scraps(field, fac)
		var bad := ""
		var count := 0
		for batch in field.get_children():
			if batch is MultiMeshInstance3D:
				count += 1
				var m := batch.material_override as ShaderMaterial
				var why := _cold(m, fac, DEAD.SCRAP_BAND)
				if why != "" or float(m.get_shader_parameter("rim_strength")) != 0.0:
					bad = why if why != "" else "a sun rim"
		_report(count > 0 and glowing > 0 and bad == "", "%s scraps on the map lose their orange edge (%d batches) %s" % [fac, count, bad])
		field.free()
	var clean := true
	for split in [false, true]:
		var names: Array = chart._dead_hull_shader(split).get_shader_uniform_list().map(func(u): return str(u["name"]))
		clean = clean and "dead_wreck_limits" in names and not names.any(func(n): return n in ["rim_col", "rim_strength", "sun_pos"])
		clean = clean and _cold_text(chart._dead_hull_shader(split).code) == ""
	_report(clean, "a dead map hull has no sun rim to set and ends on the cold rule")
	chart.free()
