extends SceneTree
# Issue 4355 (Refs #4255), Visual Pilot B: the living hull exterior (render/look_hull_surface.gd).
#   wrap       ShipView.setup() puts the pilot shader on hull and parts paint only; glow, windows, open bays, rooms, joints,
#              glass, the campaign map and strike craft keep the material they had; VS_VISUAL_PILOT_B=0 changes nothing
#   maths      the live shaders' own functions, run on the CPU (tools/ci/vertex_probe.gd): roughness stays in 0.08 to 0.98,
#              the six factions differ, no coat on rough, occluded or authored-zero paint or on Meridian's raw metal, none
#              ever on Sunward or Hullbreakers, the grain's mean moves nothing
#   zero pop   the whole intact fragment() sits word for word in the damaged shader, every hull uniform is equal after a
#              real first hit, and both vertex() texts leave the mesh's own tangent frame alone (a frame that folds flat on
#              a bevel sent the highlight to infinity: white bloom on the RTX 5080)
#   off        with hull_pilot at 0 the same fragment gives main's plain numbers
#   hybrid     a hull in the faction's micro-materials (issue 4396) keeps its selective coat and its impact heat
#   toggle     one effects node gives the living damage surface with the pilot on and main's with it off, both ways
#   LOOK       fitted, detail_fit, is_hull_baked, ao_floor_held and hull work through the wrapper; one wrapper per source,
#              gone with its last ship
#   heat       a hit warms its rim, cools to nothing in 6 to 8 s, obeys Reduce flashing at spawn, in play and while paused,
#              is the same under VS_LOSSLESS_PERF6=0 and 1, and never reaches damaged glow, window, bay, room or glass
#   death      a dying ship leaves no shared intact skin behind, keeps its hull frame, and a risen one wears it again
#   bank       reviewed shader labels, no bank miss, no late shader, nothing left after the caches clear
# The fixtures are small boxes in the shipped detail tiles, so it needs no built hulls. No source file is read as text.
# Run: godot --headless --path godot --script res://fx/test/visual_pilot_b_4355_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const PROBE := preload("res://tools/ci/vertex_probe.gd")
const SURF := preload("res://render/look_hull_surface.gd")
const BN := preload("res://render/look_bent_normal.gd")
const LOOK := preload("res://render/look.gd")
const SV := preload("res://render/ship_view.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const SHADER_BANK := preload("res://render/shader_bank.gd")
const BOARD := preload("res://render/board.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const FX := preload("res://fx/fx.gd")

const PERF6 := "VS_LOSSLESS_PERF6"
const DT := 1.0 / 60.0
const CODES := {"sunward": "V15_37", "hullbreakers": "C14s_23", "meridian": "H7_23", "glasswrights": "I8_37", "chorus": "B16_23",
	"eclipse": "D9_23"}
const COATED := ["meridian", "glasswrights", "chorus", "eclipse"]
# paint that must never be wrapped: node name -> material name
const OTHER := {"glow": "p3_glow", "hull_glow": "p3_glow_hull", "window": "p3_sun_window", "bay": "%s_parts", "room": "%s_inside_1",
	"joint": "%s_joint", "glass": "%s_hull"}
const HEALTHY := {"hp": 100, "max": 100}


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


# The repo's GLSL runner with what a hull shader needs on top: vector maths, flat derivatives and textures (one flat colour a
# sampler, a texture array included).
# fragment = true runs the fragment() text in vertex()'s place.
class HullProbe:
	extends "res://tools/ci/vertex_probe.gd"
	var maps := {}   # sampler name -> the texel it returns
	static var read := {}   # not GPU: shader text -> its parsed fragment()

	func _init(mat: ShaderMaterial, globals: Dictionary, fragment := false) -> void:
		super(mat, globals)
		if fragment:
			var code := mat.shader.code
			if not read.has(code): read[code] = _parse(code.replace("void vertex()", "void vertex_stage()").replace("void fragment()", "void vertex()"))
			_defines = read[code]["defines"]
			_funcs = read[code]["funcs"]
			_body = read[code]["body"]
		for row in mat.shader.get_shader_uniform_list():
			var value = mat.get_shader_parameter(row["name"])
			if row["type"] == TYPE_OBJECT: env[row["name"]] = str(row["name"])
			elif value is Transform3D: env[row["name"]] = Projection(value)
			elif value is int or value is Projection: env[row["name"]] = value
			elif value is Color: env[row["name"]] = Vector4(value.r, value.g, value.b, value.a)

	func call_shader(name: String, args: Array) -> Variant:
		return _call(name, args)

	func _call(name: String, a: Array) -> Variant:
		match name:
			"texture", "textureGrad":
				return maps.get(a[0], Vector4(1, 1, 1, 1))
			"dFdx", "dFdy": return a[0] * 0.0
			"dot": return a[0].dot(a[1])
			"sqrt": return sqrt(a[0])
			"floor": return floorf(a[0])
			"determinant": return (a[0] as Basis).determinant()
			"abs": if not a[0] is float: return a[0].abs()
			"pow": if not a[0] is float: return Vector3(pow(a[0].x, a[1].x), pow(a[0].y, a[1].y), pow(a[0].z, a[1].z))
		return super(name, a)


var failures := 0
var logger := ErrorCapture.new()
var world: Node3D
var temp_dir := ""
var flat := {}   # colour -> its 4 x 4 fixture texture


func _init() -> void:
	GUARD.arm(self, "visual_pilot_b_4355_check")
	OS.add_logger(logger)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _pilot(on: bool) -> void:
	if on: OS.unset_environment(SURF.ENV_TOGGLE)
	else: OS.set_environment(SURF.ENV_TOGGLE, "0")


func _tex(col: Color) -> Texture2D:
	if not flat.has(col):
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(col)
		flat[col] = ImageTexture.create_from_image(img)
	return flat[col]


func _paint(name: String, extras := {}) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = name
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _tex(Color(0.4, 0.42, 0.45))
	m.roughness_texture = _tex(Color(0.5, 0.5, 0.5))
	m.metallic = 1.0
	m.metallic_texture = _tex(Color(0.2, 0.2, 0.2))
	m.ao_enabled = true
	m.ao_texture = _tex(Color(0.9, 0.9, 0.9))
	m.normal_enabled = true
	m.normal_texture = _tex(Color(0.5, 0.5, 1.0))
	if not extras.is_empty():
		m.set_meta("extras", extras)
	return m


func _box(size: Vector3, at: Vector3, paints: Array) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	for i in paints.size():
		var box := BoxMesh.new()
		box.size = size
		box.subdivide_width = 11
		box.subdivide_height = 3
		box.subdivide_depth = 5
		var arrays := box.get_mesh_arrays()
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for j in points.size(): points[j].x += (i - (paints.size() - 1) * 0.5) * size.x
		arrays[Mesh.ARRAY_VERTEX] = points
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(i, paints[i])
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = at
	return mi


# A ship through the real ShipView.setup(): a two-surface hull and one node for each kind of paint the pilot must not touch.
func _ship(faction: String, extras := {}, map := false) -> SV:
	var code: String = CODES[faction]
	var kit := Node3D.new()
	kit.add_child(_box(Vector3(6, 1.6, 3), Vector3.ZERO, [_paint(code + "_hull", extras), _paint(code + "_parts", extras)]))
	kit.get_child(0).name = "plating"
	var x := -4.0
	for key: String in OTHER:
		var name: String = OTHER[key]
		var m := _paint(name % code if name.contains("%s") else name)
		match key:
			"glow", "hull_glow": m.set_meta("extras", {"ps_glow": 1})
			"bay": m.set_meta("fx_open_bay_trim", true)
			"room": m.set_meta("fx_authored_interior", true)
			"joint": m.cull_mode = BaseMaterial3D.CULL_BACK
			"glass": m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var mi := _box(Vector3(0.3, 0.3, 0.3), Vector3(x, 0.9, 0), [m])
		mi.name = key
		kit.add_child(mi)
		x += 1.2
	SV._manifest = {"ships": {code: {"res": "res://fixture/%s.scn" % code}}}
	var sv := SV.new()
	sv.campaign_map = map
	sv.pre_inst = kit
	world.add_child(sv)
	sv.setup({"id": "ship_" + faction, "fac": faction, "cls": "Cruiser", "facing": 0, "tpl": "", "code": code}, Vector3.ZERO, false)
	return sv


func _part(sv: SV, name: String) -> MeshInstance3D:
	for m in sv.meshes:
		if String(m.name) == name: return m
	return null


func _skin(sv: SV, si := 0) -> Material:
	return _part(sv, "plating").get_active_material(si)


func _add(fx: FX, sv: SV, faction: String) -> void:
	fx.add_ship(faction, sv, {"faction": faction, "cls": "Cruiser", "code": sv.code})


func _effects(calm := false) -> FX:
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "max", "reduce_flashing": calm})
	fx.manual = true
	fx.defer_initial_cuts = true
	return fx


# The load cover's own work. Its piece builder runs in _process(), so the hand-stepped clock waits until it is done.
func _prepare(fx: FX) -> void:
	fx.manual = false
	_check(await fx.prepare_battle_hulls(), "the load cover finishes every hull")
	fx.manual = true


# ---------------------------------------------------------------- the bank

func _check_bank() -> void:
	temp_dir = OS.get_temp_dir().path_join("visual_pilot_b_4355_%d" % OS.get_process_id())
	var bank := temp_dir.path_join("shader_bank")
	var built := BUILD_ASSETS.build_shader_bank(bank)
	var errors := SHADER_BANK.manifest_errors([
		"render:hull_surface_intact", "render:hull_surface_intact_bent",
		"board:relay_signal_column", "board:relay_capture_crown",
	], built)
	_check(errors.is_empty(), "built bank matches manifest including both intact hull forms and relay " + ", ".join(errors))
	SKEEP.clear_static()
	HULL.clear_shader_cache()
	SKEEP.set_bank_dir(bank)
	_check_relay_bank()


func _check_relay_bank() -> void:
	# First use is at boot. Rebuilding the board in battle must reuse both kept shaders.
	HULL.reset_late()
	for phase in ["boot", "battle"]:
		if phase == "battle":
			HULL.start_late_watch()
		var board := BOARD.new()
		board.props = Node3D.new()
		board.add_child(board.props)
		board._build_relay_fx(Vector3.ZERO)
		_check(SKEEP.has(BOARD.RELAY_BEAM_SHADER) and SKEEP.has(BOARD.RELAY_CROWN_SHADER)
			and SKEEP.bank_hits == 2 and SKEEP.bank_misses == 0 and HULL.late_shader_count() == 0,
			"relay %s: %d hits, %d misses, %d late" % [phase, SKEEP.bank_hits, SKEEP.bank_misses, HULL.late_shader_count()])
		board.free()
	HULL.reset_late()


# ---------------------------------------------------------------- which paint is wrapped

func _check_wrap(faction: String) -> void:
	_pilot(true)
	var sv := _ship(faction)
	var plating := _part(sv, "plating")
	var good := plating != null
	for si in 2:
		var worn := plating.get_active_material(si)
		var paint := SURF.source_of(worn) as BaseMaterial3D
		good = good and SURF.is_wrapped(worn) and worn is ShaderMaterial and paint != null and plating.mesh.surface_get_material(si) is StandardMaterial3D \
			and worn.get_meta("look_hull", "") == paint.get_meta("look_hull", "none") and worn.resource_name == paint.resource_name \
			and (worn as ShaderMaterial).shader.code.contains("fog_disabled")
	_check(good and int(sv.stage_us.get("surface_wraps", 0)) == 2, "%s: setup() wraps the hull and parts paint and keeps each source" % faction)
	var touched := PackedStringArray()
	for key: String in OTHER:
		var mi := _part(sv, key)
		if mi == null or not mi.get_active_material(0) is BaseMaterial3D or SURF.is_wrapped(mi.get_active_material(0)): touched.append(key)
	_check(touched.is_empty(), "%s: glow, windows, bays, rooms, joints and glass keep plain materials %s" % [faction, touched])
	sv.free()

	_pilot(false)
	var off := _ship(faction)
	var plain := true
	for m in off.meshes:
		for si in (m as MeshInstance3D).mesh.get_surface_count(): plain = plain and m.get_active_material(si) is BaseMaterial3D
	var dmg := HULL.damage_material(_skin(off), Transform3D.IDENTITY, {}, 9.5)
	var clean := true
	for name in ["hull_pilot", "hull_micro", "hull_grain", "hull_coat_band", "hull_coat_cut", "fx_impact_count", "fx_impact"]:
		clean = clean and dmg.get_shader_parameter(name) == null
	_check(plain and clean and not off.stage_us.has("surface_wraps"), "%s: VS_VISUAL_PILOT_B=0 keeps every material plain and the damaged hull unset" % faction)
	off.free()
	_pilot(true)


func _check_never_wrapped() -> void:
	var map := _ship("sunward", {}, true)
	_check(_skin(map) is BaseMaterial3D, "the campaign map keeps plain materials")
	map.free()
	var bare := _paint("V15_37_hull")
	_check(SURF.wrap(bare) == bare and SURF.wrap(null) == null, "paint LOOK.hull() never dressed, and no paint at all, come back as they are")
	var station := LOOK.hull(_paint("station_hull"), "station", true)
	_check(SURF.wrap(station) == station, "a station's hull has no faction profile and stays plain")
	var plain := LOOK.hull(_paint("V15_37_hull"), "sunward", true) as BaseMaterial3D
	var taken := PackedStringArray()
	for feature in ["refraction_enabled", "subsurf_scatter_enabled", "proximity_fade_enabled", "no_depth_test", "grow"]:
		plain.set(feature, true)
		if SURF.qualifies(plain): taken.append(feature)
		plain.set(feature, false)
	_check(taken.is_empty() and SURF.qualifies(plain), "hull paint with refraction, scatter, a fade, no depth test or grow is left alone %s" % taken)
	_check(not SURF.qualifies(HULL.damage_material(bare, Transform3D.IDENTITY, {}, 9.5)), "a damage surface is never wrapped")


# ---------------------------------------------------------------- the maths, from the live shader text

func _check_maths() -> void:
	var prints := {}
	for faction: String in CODES:
		var paint := LOOK.hull(_paint(CODES[faction] + "_hull"), faction, true) as BaseMaterial3D
		var intact := SURF.wrap(paint) as ShaderMaterial
		var damaged := HULL.damage_material(intact, Transform3D.IDENTITY, {}, 9.5)
		var a := HullProbe.new(intact, {})
		var b := HullProbe.new(damaged, {})
		var grain: Vector4 = intact.get_shader_parameter("hull_grain")
		var floor_ao := grain.w
		var strength := float(intact.get_shader_parameter("hull_coat"))
		var inside := true
		var same := true
		var bare := true
		var most := 0.0
		var fingerprint: Array = []
		for rough: float in [0.0, 0.15, 0.3, 0.5, 0.7, 0.9, 1.0]:
			for metal: float in [0.0, 0.5, 1.0]:
				for share: float in [0.35, 0.8, 1.0]:   # darker grain, near its mean, bright
					var dev = a.call_shader("hull_grain_dev", [Vector3.ONE * grain.x * share])
					var r = a.call_shader("hull_micro_rough", [rough, metal, dev])
					inside = inside and r >= SURF.ROUGH_MIN - 1e-6 and r <= SURF.ROUGH_MAX + 1e-6
					same = same and r == b.call_shader("hull_micro_rough", [rough, metal, dev])
					fingerprint.append(r)
					for ao: float in [0.0, 0.3, 0.6, 1.0]:
						var c = a.call_shader("hull_coat_mask", [rough, lerpf(floor_ao, 1.0, ao), metal, dev])
						same = same and c == b.call_shader("hull_coat_mask", [rough, lerpf(floor_ao, 1.0, ao), metal, dev])
						most = maxf(most, c * strength)
						if rough >= 0.7 or ao <= 0.3 or (faction == "meridian" and metal == 1.0): bare = bare and c * strength == 0.0
		prints[faction] = fingerprint
		_check(a.trouble.is_empty() and b.trouble.is_empty() and same, "%s: the intact and the damaged shader give equal roughness and coat (%s%s)" % [faction, a.trouble, b.trouble])
		_check(inside, "%s: roughness stays inside %.2f to %.2f" % [faction, SURF.ROUGH_MIN, SURF.ROUGH_MAX])
		_check(bare and (strength > 0.0) == (faction in COATED) and most >= strength * 0.9,
			"%s: the coat (%.2f) is %s" % [faction, strength, "whole on a smooth open face, none on a rough or shut-in one" + (", none on raw metal" if faction == "meridian" else "") if strength > 0.0 else "absent"])
		var pivot: float = (intact.get_shader_parameter("hull_micro") as Vector4).x
		_check(is_equal_approx(a.call_shader("hull_micro_rough", [pivot, 0.4, a.call_shader("hull_grain_dev", [Vector3.ONE * grain.x])]), pivot + grain.z),
			"%s: grain at its mean leaves the pivot roughness where it was, so distance never shifts the finish" % faction)
		_check(is_equal_approx(floor_ao, float(LOOK.v2_of("ao_floor"))), "%s: the coat mask undoes LOOK's AO floor (%.2f)" % [faction, floor_ao])
	var alike := PackedStringArray()
	for f: String in prints:
		for g: String in prints:
			var gap := 0.0
			for i in prints[f].size(): gap = maxf(gap, absf(prints[f][i] - prints[g][i]))
			if f < g and gap < 0.02: alike.append(f + " " + g)
	_check(alike.is_empty(), "each faction's roughness response is its own %s" % alike)


func _check_authored_coat() -> void:
	for faction: String in COATED:
		var none := SURF.wrap(LOOK.hull(_paint(CODES[faction] + "_hull", {"authored_look": 1, "coat": 0.0}), faction, true)) as ShaderMaterial
		var own := SURF.wrap(LOOK.hull(_paint(CODES[faction] + "_hull", {"authored_look": 1, "coat": 0.5, "coat_rough": 0.4}), faction, true)) as ShaderMaterial
		_check(none.get_shader_parameter("hull_coat") == 0.0 and _fragment(none)["CLEARCOAT"] == 0.0 and is_equal_approx(own.get_shader_parameter("hull_coat"), 0.5)
			and is_equal_approx(own.get_shader_parameter("hull_coat_rough"), 0.4), "%s: an authored coat of 0 means none, another value is the strength" % faction)
	for faction: String in CODES:
		if faction in COATED: continue
		var shiny := SURF.wrap(LOOK.hull(_paint(CODES[faction] + "_hull", {"authored_look": 1, "coat": 0.5}), faction, true)) as ShaderMaterial
		_check(shiny.get_shader_parameter("hull_coat") == 0.0 and _fragment(shiny)["CLEARCOAT"] == 0.0, "%s: an authored coat of 0.5 still gives none" % faction)
	var raw := SURF.wrap(LOOK.hull(_paint("H7_23_hull"), "meridian", true)) as ShaderMaterial
	_check(_fragment(raw, {"hull_metal": Vector4(1, 1, 1, 1)})["CLEARCOAT"] == 0.0 and _fragment(raw)["CLEARCOAT"] > 0.1,
		"meridian: raw metal takes no coat and enamel does, through the whole fragment")


# The whole live fragment() on a smooth, open, painted texel. Returns what it wrote. slot: the vertex's micro-material, 7 for the grain.
func _fragment(mat: ShaderMaterial, texels := {}, slot := 7.0) -> Dictionary:
	var probe := HullProbe.new(mat, {}, true)
	probe.maps = {"hull_color": Vector4(0.4, 0.5, 0.6, 1), "hull_rough": Vector4(0.2, 0.2, 0.2, 1), "hull_metal": Vector4(0.1, 0.1, 0.1, 1),
		"hull_ao": Vector4(1, 1, 1, 1), "hull_normal": Vector4(0.6, 0.5, 0.9, 1), "hull_detail_albedo": Vector4(0.7, 0.7, 0.7, 0.4),
		"hull_detail_normal": Vector4(0.4, 0.5, 0.9, 1), "hull_emission": Vector4(0, 0, 0, 1),
		"micro_a": Vector4(0.5, 0.5, 0.5, 0.5), "micro_n": Vector4(0.5, 0.5, 1, 1)}
	probe.maps.merge(texels, true)
	var out := probe.run({"UV": Vector2.ZERO, "hull_tp_w": Vector3(0, 0, 1), "hull_tp_pos": Vector3.ZERO, "hull_color_v": Vector4(1, 1, 1, 1),
		"hull_slot": slot, "hull_tp_n": Vector3.BACK, "hull_tp_t": Vector3.RIGHT, "hull_tp_b": Vector3.UP,
		"MODEL_MATRIX": Projection.IDENTITY, "NORMAL": Vector3.BACK, "NORMAL_MAP": Vector3(0.5, 0.5, 1),
		"CLEARCOAT": 0.0, "ROUGHNESS": 1.0, "RIM": 0.0, "BACKLIGHT": Vector3.ZERO})
	if not probe.trouble.is_empty(): _check(false, "the fragment runs on the CPU (%s)" % probe.trouble)
	return out


func _check_fragment() -> void:
	var paint := LOOK.hull(_paint("H7_23_hull"), "meridian", true) as BaseMaterial3D
	paint.clearcoat_enabled = true   # so the plain path has a coat to compare
	paint.clearcoat = 0.4
	var on := SURF.wrap(paint) as ShaderMaterial
	_pilot(false)
	var off := HULL.intact_material(paint)
	_pilot(true)
	var lit := _fragment(on)
	var main := _fragment(off)
	_check(absf(main["ROUGHNESS"] - 0.2) < 1e-6 and is_equal_approx(main["CLEARCOAT"], 0.4) and not main.has("TANGENT"),
		"hull_pilot 0: the baked roughness and the flat coat reach the light unchanged")
	var equal := true
	for name in ["ALBEDO", "METALLIC", "AO", "SPECULAR", "RIM", "NORMAL_MAP", "NORMAL_MAP_DEPTH", "BACKLIGHT", "EMISSION"]:
		equal = equal and lit[name] == main[name]
	_check(equal, "the pilot moves only roughness and coat: paint, metal, AO, normals, rim and emission are equal")
	_check(lit["ROUGHNESS"] != main["ROUGHNESS"] and lit["CLEARCOAT"] > 0.1, "a smooth enamel panel takes the coat (%.3f, roughness %.3f)" % [lit["CLEARCOAT"], lit["ROUGHNESS"]])
	_check(_fragment(on, {"hull_rough": Vector4(0.8, 0.8, 0.8, 1)})["CLEARCOAT"] == 0.0 and _fragment(on, {"hull_ao": Vector4(0, 0, 0, 1)})["CLEARCOAT"] == 0.0,
		"matte ceramic and a dark crevice take none, through the whole fragment")
	var mirrored := HullProbe.new(on, {}, true)
	mirrored.maps = {}
	var turned := mirrored.run({"UV": Vector2.ZERO, "hull_tp_w": Vector3(0, 0, 1), "hull_tp_pos": Vector3.ZERO, "hull_color_v": Vector4(1, 1, 1, 1), "hull_slot": 7.0,
		"MODEL_MATRIX": Projection(Transform3D(Basis.from_scale(Vector3(1, 1, -1)), Vector3.ZERO)), "NORMAL": Vector3.BACK, "NORMAL_MAP": Vector3(0.5, 0.5, 1)})
	_check(turned["NORMAL"] == Vector3.FORWARD, "a hull fitted with a mirrored scale gets the damage shader's normal correction")


# Issue 4396: a hybrid hull's tiles carry the roughness, so the living finish hands the baked value through, but the coat still
# picks out smooth open enamel and a hit still glows.
func _check_hybrid_finish() -> void:
	var layers: Array[Image] = []
	for i in LOOK.MICRO_LAYERS: layers.append(Image.create(4, 4, false, Image.FORMAT_RGBA8))
	var arrays := [Texture2DArray.new(), Texture2DArray.new()]
	for made: Texture2DArray in arrays: made.create_from_images(layers)
	LOOK._micro["hegemony"] = arrays
	var mat := SURF.wrap(LOOK.hull(_paint("H7_23_hull", {"micro_lib": 1}), "meridian", true)) as ShaderMaterial
	_check(mat.get_shader_parameter("hull_hybrid") == true and mat.get_shader_parameter("hull_pilot") == 1.0, "a hybrid hull keeps the living surface switched on, heat and all")
	var enamel := _fragment(mat, {}, 0.0)
	_check(absf(enamel["ROUGHNESS"] - 0.2) < 1e-6 and enamel["CLEARCOAT"] > 0.1
		and _fragment(mat, {"hull_rough": Vector4(0.8, 0.8, 0.8, 1)}, 0.0)["CLEARCOAT"] == 0.0 and _fragment(mat, {"hull_metal": Vector4(1, 1, 1, 1)}, 0.0)["CLEARCOAT"] == 0.0,
		"its smooth enamel takes the coat, matte ceramic and raw metal take none (%.3f)" % enamel["CLEARCOAT"])
	LOOK._micro.clear()


# ---------------------------------------------------------------- no pop at the first hit

func _body(code: String) -> String:
	var from := code.find("\tALBEDO = hull_albedo.rgb")
	var last := "* hull_emission_energy;\n"
	return code.substr(from, code.find(last, from) + last.length() - from) if from >= 0 else ""


func _check_no_pop_text() -> void:
	for bent in [false, true]:
		var paint := LOOK.hull(_paint("B16_23_hull"), "chorus", true) as BaseMaterial3D
		if bent: BN.bind(paint, _tex(Color(0.55, 0.48, 0.99)))
		var intact := SURF.wrap(paint) as ShaderMaterial
		var damaged := HULL.damage_material(intact, Transform3D(Basis(Vector3.UP, 0.4), Vector3(1, 2, 3)), {}, 9.5, true)
		var body := _body(intact.shader.code)
		_check(body.length() > 1500 and body.contains("hull_micro_rough(ROUGHNESS") and damaged.shader.code.contains(body)
			and body.contains("BENT_NORMAL_MAP") == bent, "the intact %sfragment sits word for word in the damaged shader" % ("bent normal " if bent else ""))
		var frames: Array = []
		var bevel := Vector3(0, 1, -1).normalized()   # where Godot's triplanar frame folds flat
		for mat: ShaderMaterial in [intact, damaged]:
			var probe := HullProbe.new(mat, {})
			var out := probe.run({"UV": Vector2(0.25, 0.75), "COLOR": Vector4(1, 1, 1, 1), "NORMAL": bevel, "VERTEX": Vector3(1, 2, 3),
				"TANGENT": Vector3.RIGHT, "BINORMAL": bevel.cross(Vector3.RIGHT)})
			_check(probe.trouble.is_empty(), "the vertex text runs on the CPU (%s)" % probe.trouble)
			frames.append([out["UV"], out["TANGENT"], out["BINORMAL"], out["hull_tp_w"], out["hull_tp_pos"], out["hull_tp_n"], out["hull_tp_t"], out["hull_tp_b"],
				out["hull_slot"]])
		_check(frames[0] == frames[1] and frames[0][1] == Vector3.RIGHT and frames[0][2] == bevel.cross(Vector3.RIGHT)
			and absf(Basis(frames[0][1], frames[0][2], bevel).determinant()) > 0.99, "both read the baked maps in the mesh's own tangent frame, whole on a 45 degree bevel")
		_check(damaged.get_shader_parameter("hull_has_bent_normal") == (true if bent else null) and intact.get_shader_parameter("hull_bent_normal") == paint.bent_normal_texture,
			"the bent normal map is %s on both" % ("bound" if bent else "absent"))
		# the cold wreck route: a chunk cut from this hull, cooled as the board does it
		var chunk := HULL.damage_material(intact, Transform3D.IDENTITY, {}, 9.5, true, true)
		var cold := DEAD.cold_shared(chunk, "chorus") as ShaderMaterial
		_check(cold != null and not cold.has_meta(SURF.META_WRAPPED) and not chunk.shader.code.contains("fx_impact"), "a cold chunk of it carries no wrapper and no heat")


func _hit(fx: FX, faction: String, look := "torp") -> void:
	var s = fx.ships[faction]
	var spot := {"p": Vector3(0.5, s.hull.box.end.y, 0.2), "n": Vector3.UP}
	s.add_mark(fx, look, 3, spot.p, spot.n, Vector3.DOWN, 20.0)
	fx.sync_ship(faction, {"hp": 60, "maxHp": 100, "sec": {"eng": HEALTHY, "mid": {"hp": 50, "max": 100}, "prow": HEALTHY}})
	s.flush_damage(fx)


func _check_first_hit(fx: FX, views: Dictionary) -> void:
	for faction: String in views:
		var sv: SV = views[faction]
		var before := _skin(sv) as ShaderMaterial
		_hit(fx, faction)
		var after := _skin(sv) as ShaderMaterial
		var moved := PackedStringArray()
		for row in before.shader.get_shader_uniform_list():
			if before.get_shader_parameter(row["name"]) != after.get_shader_parameter(row["name"]): moved.append(row["name"])
		_check(SURF.is_wrapped(before) and not SURF.is_wrapped(after) and SURF.source_of(after) == SURF.source_of(before) and moved.is_empty(),
			"%s: the first hit changes no hull uniform %s" % [faction, moved])
		_check_cold_fittings(fx, sv, faction)
		var paint_ok: bool = not fx.ships[faction].hull.bvh_ranges.is_empty()
		for range_row in fx.ships[faction].hull.bvh_ranges: paint_ok = paint_ok and range_row["paint"] is BaseMaterial3D
		_check(paint_ok, "%s: the contact map still names the fitted paint" % faction)


# True when the live shader's own condition lets this surface glow with one fresh impact in its arrays.
func _can_glow(mat: ShaderMaterial) -> bool:
	var code := mat.shader.code
	var end := code.find(") { EMISSION += fx_impact_glow(")
	if end < 0: return false
	var from := code.rfind("if (", end) + 4
	var probe := HullProbe.new(mat, {"scene_t": 0.0, "fx_calm": 0.0})
	probe.env.merge({"fx_impact_count": 1, "fx_impact_until": 99.0}, true)
	var open := bool(probe._value(PROBE._tokens(code.substr(from, end - from))))
	if not probe.trouble.is_empty(): _check(false, "the glow's gate runs on the CPU (%s)" % probe.trouble)
	return open


# After a real hit: the plating holds the impact and can glow, and every other paint, though damaged too, does neither.
func _check_cold_fittings(fx: FX, sv: SV, faction: String) -> void:
	var hot := 0
	for si in 2:
		var skin := _skin(sv, si) as ShaderMaterial
		if skin.get_shader_parameter("fx_impact_count") is int and skin.get_shader_parameter("fx_impact_count") > 0 and _can_glow(skin): hot += 1
	var worn := PackedStringArray()
	var warm := PackedStringArray()
	for key: String in OTHER:
		var mi := _part(sv, key)
		var entry: Array = fx.ships[faction]._damage_surfaces.get([mi.get_instance_id(), 0], [])
		for mat in [mi.get_active_material(0), entry[1] if not entry.is_empty() else null]:
			if not mat is ShaderMaterial: continue
			if not worn.has(key): worn.append(key)
			var count = mat.get_shader_parameter("fx_impact_count")
			if (count != null and count != 0) or mat.get_shader_parameter("hull_pilot") != null or _can_glow(mat): warm.append(key)
	_check(hot == 2 and worn.size() >= 5 and warm.is_empty(), "%s: the hit warms both plating surfaces and no fitting (damaged: %s, warm: %s)" % [faction, ", ".join(worn), warm])


# ---------------------------------------------------------------- the toggle, LOOK, the fit and sharing

func _check_toggle() -> void:
	var fx := _effects()
	var paint := LOOK.hull(_paint("I8_37_hull"), "glasswrights", true)
	var seen: Array = []
	for on in [true, false, true, false]:
		_pilot(on)
		var hurt: ShaderMaterial = fx.hull_damage_template(paint, 9.5, false)
		var dying: ShaderMaterial = fx.hull_damage_template(paint, 9.5, false, true)
		seen.append([hurt, dying, hurt.get_shader_parameter("hull_pilot") == 1.0, dying.get_shader_parameter("hull_pilot") == 1.0,
			hurt.get_shader_parameter("hull_micro") != null, _can_glow(hurt)])
	_pilot(true)
	_check(seen[0].slice(2) == [true, true, true, true] and seen[1].slice(2) == [false, false, false, false], "one effects node: on, then off, gives main's damage and power-down surfaces")
	_check(seen[2] == seen[0] and seen[3] == seen[1] and seen[0][0] != seen[1][0], "and off, then on, gives the living ones back, each kept and never shared")
	fx.release()
	fx.free()


func _check_look() -> void:
	var sv := _ship("glasswrights")
	var twin := _ship("glasswrights")
	var worn := _skin(sv) as ShaderMaterial
	var paint := SURF.source_of(worn) as BaseMaterial3D
	_check(LOOK.ao_floor_held(worn) and LOOK.ao_floor_held(paint), "LOOK.ao_floor_held() sees the floor through the wrapper")
	_check(LOOK.is_hull_baked(worn, "glasswrights") == LOOK.is_hull_baked(paint, "glasswrights") and LOOK.is_detail_fitted(worn, 1.0) == LOOK.is_detail_fitted(paint, 1.0),
		"the baked and fitted tests answer for the paint underneath")
	_check(SURF.wrap(paint) == worn and SURF.wrap(worn) == worn, "one paint has one wrapper, and a wrapper is never wrapped")
	var copied := LOOK.hull_copy(paint)
	_check(SURF.wrap(copied) != worn and SURF.source_of(SURF.wrap(copied)) == copied, "a copy of the paint gets its own")
	var scale: Vector3 = worn.get_shader_parameter("hull_detail_scale")
	_check(scale.is_equal_approx(paint.uv2_scale), "the wrapper holds the hull's fitted grain scale")
	var bigger := LOOK.fitted(worn, 3.0)
	_check(SURF.is_wrapped(bigger) and (bigger as ShaderMaterial).get_shader_parameter("hull_detail_scale") == (SURF.source_of(bigger) as BaseMaterial3D).uv2_scale
		and bigger != worn, "LOOK.fitted() fits the paint and wraps the result")
	sv._detail_fit(3.0)
	_check(SURF.is_wrapped(_skin(sv)) and (_skin(sv) as ShaderMaterial).get_shader_parameter("hull_detail_scale") != scale and _skin(twin) is ShaderMaterial
		and (_skin(twin) as ShaderMaterial).get_shader_parameter("hull_detail_scale") == scale, "a refit reaches this ship's wrapper and no other's")
	LOOK.detail_fit(bigger, 5.0)
	_check((bigger as ShaderMaterial).get_shader_parameter("hull_detail_scale") == (SURF.source_of(bigger) as BaseMaterial3D).uv2_scale
		and SURF.wrap(SURF.source_of(bigger)) == bigger, "LOOK.detail_fit() moves both, and the paint keeps its wrapper")
	var lacquer := LOOK.hull(_paint("I8_37_hull", {"authored_look": 1, "coat": 0.3, "coat_rough": 0.2}), "glasswrights", true)
	var first := SURF.wrap(lacquer)
	lacquer.set_meta("extras", {"authored_look": 1, "coat": 0.3, "coat_rough": 0.5})
	_check(SURF.wrap(lacquer) != first and is_equal_approx((SURF.wrap(lacquer) as ShaderMaterial).get_shader_parameter("hull_coat_rough"), 0.5),
		"a new authored coat roughness makes a new wrapper")
	_check(SURF.is_wrapped(LOOK.hull(worn, "glasswrights", true)), "LOOK.hull() on a wrapper dresses the paint and wraps it")
	# the selection silhouette is a separate proxy: the hull's own materials do not move
	var skin := _skin(twin)
	twin.set_selected(true)
	_check(twin._silhouette != null and _skin(twin) == skin and skin.next_pass == null and _part(twin, "plating").material_overlay == null,
		"a selected wrapped ship draws its silhouette and keeps its skin")
	twin.set_selected(false)
	_check(twin._silhouette == null and _skin(twin) == skin, "and deselected, only the silhouette goes")
	var watch: WeakRef = weakref(worn)
	worn = null; bigger = null; copied = null; skin = null
	sv.free()
	twin.free()
	SV.clear_look_cache()
	_check(watch.get_ref() == null, "the wrapper goes with the last ship that wears it")


# ---------------------------------------------------------------- heat

func _glow(fx: FX, sv: SV, at := -1.0) -> float:
	var skin := _skin(sv) as ShaderMaterial
	var probe := HullProbe.new(skin, {"scene_t": fx.now if at < 0.0 else at, "fx_calm": 1.0 if fx.reduce_flashing else 0.0})
	if not probe.env.get("fx_impact_count") is int or probe.env["scene_t"] >= probe.env["fx_impact_until"]: return 0.0
	var most := 0.0
	for i in int(probe.env["fx_impact_count"]):
		var spot: Vector4 = probe.env["fx_impact"][i]
		var c: Vector3 = probe.call_shader("fx_impact_glow", [Vector3(spot.x, spot.y, spot.z), 1.0])
		most = maxf(most, c.x)
	if not probe.trouble.is_empty(): _check(false, "the glow runs on the CPU (%s)" % probe.trouble)
	return most


func _check_heat(fx: FX, views: Dictionary) -> void:
	for faction: String in views:
		var sv: SV = views[faction]
		var hot := _glow(fx, sv)
		var born: float = fx.now
		var curve: Array = []
		for k in 9: curve.append(_glow(fx, sv, born + k))
		var falls := true
		for k in 8: falls = falls and (curve[k + 1] < curve[k] or curve[k] == 0.0)
		_check(hot > 1.0 and falls and curve[4] > 0.01 and curve[8] == 0.0, "%s: the wound glows and cools to nothing inside 8 s (%s)" % [faction,
			", ".join(curve.map(func(v: float) -> String: return "%.2f" % v))])
		var col: Vector3 = (_skin(sv) as ShaderMaterial).get_shader_parameter("fx_impact_col")
		_check(col.x > col.y and col.y > col.z and col.x > 0.8, "%s: the glow stays amber, leaning to its own torn-edge colour (%.2f %.2f %.2f)" % [faction, col.x, col.y, col.z])
	# Reduce flashing thrown while the battle is paused: no step runs, the next drawn frame is already calm.
	var sun: SV = views["sunward"]
	var paused_at: float = fx.now
	var bright := _glow(fx, sun)
	fx.reduce_flashing = true
	var calm := _glow(fx, sun)
	_check(fx.now == paused_at and calm < 0.5 and calm < bright * 0.4 and calm > 0.0, "Reduce flashing thrown on a paused battle calms the glow at once (%.2f to %.2f)" % [bright, calm])
	_hit(fx, "sunward", "lance")
	_check(_glow(fx, sun) <= calm + 1e-4, "a hit landing with it on starts calm")
	fx.reduce_flashing = false
	_check(_glow(fx, sun) > 1.0, "and thrown off again, the heat is back")
	# nothing is written while a wound cools
	var key: Array = fx.ships["sunward"]._heat_key
	for k in 30: fx.step(DT)
	_check(is_same(fx.ships["sunward"]._heat_key, key), "no script work while it cools")
	# an old campaign scar, a repair and an ion mark stay cold
	var s = fx.ships["sunward"]
	var kept: Array = s._marks.duplicate()
	s._marks.clear()
	s._ents = [[], [], []]
	for style in [BREACH.S_PATCH, BREACH.S_ION, BREACH.S_ACID]:
		var e = BREACH.surface(Vector3.ZERO, Vector3.UP, 1.0, 0.3, style)
		e.t0 = fx.now
		s._marks.append(e)
	var old = BREACH.surface(Vector3.ZERO, Vector3.UP, 1.0, 0.3, BREACH.S_SCORCH)
	old.t0 = fx.now - 60.0
	s._marks.append(old)
	_check(s._impact_rows(fx.now).is_empty(), "a repair, an ion mark, acid and an old scar are never hot")
	for k in 12:
		var e = BREACH.surface(Vector3(k, 0, 0), Vector3.UP, 1.0, 0.3, BREACH.S_SHELL)
		e.t0 = fx.now - k * 0.1
		s._marks.append(e)
	var rows: Array = s._impact_rows(fx.now)
	_check(rows.size() == SURF.HEAT_MAX and rows[0][0] == fx.now and rows[-1][0] > fx.now - 0.75, "past eight impacts the newest eight stay warm")
	s._marks = kept


func _check_heat_off_and_parity() -> void:
	var sides: Array = []
	for flag in ["1", "0", "off"]:
		_pilot(flag != "off")
		OS.set_environment(PERF6, "0" if flag == "0" else "1")
		BREACH.perf6 = flag != "0"
		var fx := _effects()
		fx.rng.seed = 4355
		var sv := _ship("hullbreakers")
		_add(fx, sv, "hullbreakers")
		fx.step(DT)
		fx.sync_ship("hullbreakers", {"hp": 100, "maxHp": 100, "sec": {"eng": HEALTHY, "mid": HEALTHY, "prow": HEALTHY}})
		for k in 6: fx.step(DT)
		_hit(fx, "hullbreakers")
		for k in 20: fx.step(DT)
		_hit(fx, "hullbreakers", "gauss")
		var skin := _skin(sv) as ShaderMaterial
		var state: Array = []
		for name in ["fx_impact_count", "fx_impact_until", "fx_impact", "fx_impact_at", "fx_impact_col", "hull_micro", "hull_grain", "hull_coat", "hull_coat_band"]:
			state.append(skin.get_shader_parameter(name))
		sides.append([fx.perf6, state, _glow(fx, sv)])
		fx.release()
		fx.free()
		sv.free()
	OS.unset_environment(PERF6)
	BREACH.perf6 = true
	_pilot(true)
	_check(sides[0][0] and not sides[1][0] and sides[0][1][0] is int and sides[0][1] == sides[1][1], "VS_LOSSLESS_PERF6=0 and 1 hold the same heat and finish to the bit")
	_check(sides[2][1][0] == null and sides[2][1][2] == null and sides[2][1][5] == null and sides[2][2] == 0.0, "VS_VISUAL_PILOT_B=0: the same two hits leave no heat and no pilot finish")


# ---------------------------------------------------------------- death

func _check_death(fx: FX, views: Dictionary) -> void:
	# A fresh ship that dies with every surface still intact: the hard case.
	var faction := "eclipse"
	var sv := _ship(faction)
	fx.remove_ship(faction)
	views[faction].queue_free()
	views[faction] = sv
	_add(fx, sv, faction)
	await _prepare(fx)
	fx.step(DT)
	var skin := _skin(sv)
	_check(SURF.is_wrapped(skin), "the fresh ship wears the intact skin")
	fx.death(faction, "blast")
	var frames := true
	for si in 2:
		var worn := _part(sv, "plating").get_active_material(si) as ShaderMaterial
		frames = frames and worn != null and not SURF.is_wrapped(worn) and SURF.source_of(worn) is BaseMaterial3D \
			and worn.get_shader_parameter("fx_hull_frame") is Transform3D and worn.get_shader_parameter("hull_pilot") == 1.0
		if worn != null:
			var pose: Transform3D = sv.global_transform.affine_inverse() * _part(sv, "plating").global_transform
			frames = frames and (worn.get_shader_parameter("fx_hull_frame") as Transform3D).is_equal_approx(pose)
	_check(frames, "a ship killed untouched hands its skin to its own damage surfaces, in the hull's frame")
	_check(not (skin as ShaderMaterial).shader.code.contains("death_age") and (skin as ShaderMaterial).get_shader_parameter("fx_power") == null,
		"the shared intact skin itself is never powered down")
	for k in 90: fx.step(DT)
	sv.revive()
	_check(SURF.is_wrapped(_skin(sv)), "an Eclipse ship that stands up again wears it")


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 60, 60)
	world.add_child(cam)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var manifest_was = SV._manifest
	_check(SURF.enabled(), "the pilot is on by default")
	_check_bank()
	for faction: String in CODES: _check_wrap(faction)
	_check_never_wrapped()
	_check_maths()
	_check_authored_coat()
	_check_fragment()
	_check_hybrid_finish()
	_check_no_pop_text()
	_check_look()
	_check_toggle()

	var fx := _effects()
	var views := {}
	for faction: String in CODES:
		views[faction] = _ship(faction)
		views[faction].position.x = 40.0 * views.size()
		_add(fx, views[faction], faction)
	await _prepare(fx)
	await fx.warmup(cam, 0)
	HULL.reset_late()
	HULL.start_late_watch()
	for faction: String in views: fx.sync_ship(faction, {"hp": 100, "maxHp": 100, "sec": {"eng": HEALTHY, "mid": HEALTHY, "prow": HEALTHY}})
	for k in 6: fx.step(DT)
	_check_first_hit(fx, views)
	_check_heat(fx, views)
	await _check_death(fx, views)
	_check(HULL.late_shader_count() == 0, "no late shader in the fight %s" % [HULL.late_shader_names()])
	HULL.reset_late()
	fx.release()
	fx.queue_free()
	for faction: String in views: views[faction].queue_free()
	await process_frame
	_check_heat_off_and_parity()
	_check(SKEEP.bank_misses == 0 and SKEEP.bank_hits > 0, "every shader came from the bank (%d hits, %d misses) %s" % [SKEEP.bank_hits, SKEEP.bank_misses, SKEEP.miss_report()])

	SV._manifest = manifest_was
	world.queue_free()
	await process_frame
	await process_frame
	FX.clear_static()
	STATIC_CACHES.clear_all()
	SKEEP.set_bank_dir("res://gen/shaders")
	_remove_tree(temp_dir)
	_check(SV._look_cache.is_empty() and not SKEEP.has(HULL.intact_code(false)), "StaticCaches.clear_all() leaves no look and no intact shader behind")
	var placeholder := logger.errors.filter(func(row: String) -> bool: return not row.contains("placeholder hull"))
	_check(placeholder.is_empty(), "no engine or shader error in the whole check (%d) %s" % [placeholder.size(), placeholder.slice(0, 5)])
	OS.remove_logger(logger)
	flat.clear()
	print("VISUAL_PILOT_B_4355 %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


func _remove_tree(dir: String) -> void:
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir): return
	for name in DirAccess.get_files_at(dir): DirAccess.remove_absolute(dir.path_join(name))
	for name in DirAccess.get_directories_at(dir): _remove_tree(dir.path_join(name))
	DirAccess.remove_absolute(dir)
