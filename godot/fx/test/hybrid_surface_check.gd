extends SceneTree
# Issue 4396 (Refs #4366): the hybrid hull surface. One shader draws the intact hull, the wounded hull, the wreck and the popped
# plate; a glb that says micro_lib: 1 wears its faction's five micro-materials, picked per vertex by COLOR_0 alpha.
#    1 packed ORM     one shared texture gives the same roughness, metal and AO (its floor included) as three separate ones
#    2 one fetch      and is read once
#    3 slots          alpha 16 + 32 * slot decodes with 15 bytes of error either way; 255 is the legacy grain
#    4 part space     intact, wreck and popped plate light alike within 0.25 degrees at scale 14.5, turned and mirrored, on a
#                     surface with baked relief, through the real cutter, plate worker and mesh upload
#    5 tilt           a ramp tile leans the right way on all six faces
#    6 roughness      a hybrid hull's baked roughness comes out as it went in
#    7 opt in         a hull without micro_lib gives the plain formula's numbers, whatever its alpha bytes say
#    8 plate tone     bake_plates tones a surface whose alphas differ and leaves every alpha byte alone
#    9 six factions   every faction's wreck keeps its paint, its micro-materials and its part space; only three may be waited for
#   10 bank           the reviewed shader labels are unchanged and a hybrid hull brings no shader of its own
#   11 frame          no hull shader writes TANGENT or BINORMAL, but for the one repair of a frame that is lost (issue 4908)
#   12 no bad number  a blend so sharp that no plane counts, a collapsed normal and a mesh without tangents still give a colour
#   13 pilot off      VS_VISUAL_PILOT_B=0: a hybrid hull is drawn by the hull shader from ShipView.setup() on, with the pilot out
#   14 damage template  fx.gd hull_damage_template(): plain, hybrid and coated-again paint never share one, and the same paint does
#   15 key elevation  VS_KEY_ELEV unset, blank or no number leaves the V2 key at its locked 14 degrees (R596); 7.5 tips it back to 7.5 on its own bearing
#   refit             a hull fitted to another size keeps its wrapper, unless anything else about it changed too
#   baker             build_assets.gd bake_micro_arrays() and LOOK.micro_arrays() for all six factions, on 128 pixel cuts of the real
#                     tiles: layer order, linear and Toksvig mips, incremental, sliced, pruned, a missing tile, missing arrays,
#                     a damaged array, a library with a faction or a slot missing, a slot that is no whole number, a library that
#                     went missing (arrays kept, --force or not), and the exit code of --ships-only
# A row that reads the shader runs twice: on the live text it must hold, and on a copy with the named mistake planted it must fail.
# The maths is the live materials' own text on the CPU (tools/ci/vertex_probe.gd). No source file is read as text. The headless
# renderer still parses every shader, so a GLSL error shows here. Needs no built hulls and no GPU.
# Run: godot --headless --path godot --script res://fx/test/hybrid_surface_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const SHADER_BANK := preload("res://render/shader_bank.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const SURF := preload("res://render/look_hull_surface.gd")
const LOOK := preload("res://render/look.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const SV := preload("res://render/ship_view.gd")
const FactionIds := preload("res://rules/faction_ids.gd")

const FACTIONS := {"sunward": "V15_37", "hullbreakers": "C14s_23", "meridian": "H7_23", "glasswrights": "I8_37", "chorus": "B16_23",
	"eclipse": "D9_23"}
const FIT := 14.5         # a cruiser's fitted scale: game units per model unit
const LEGACY := 7.0
const CUT := 128          # the side of the tiles the baker is run on here
const LIBRARY := "res://assets/ships/micro"
const FRAME_GUARD := "if (hull_frame_lost(NORMAL, TANGENT, BINORMAL)) {"   # the head of the one block that may write them (issue 4908)
const FRAME_REPAIR := FRAME_GUARD + " vec3 frame_n = dot(NORMAL, NORMAL) >= 1e-8 && dot(NORMAL, NORMAL) <= 1e4" \
	+ " ? normalize(NORMAL) : vec3(0.0, 1.0, 0.0); TANGENT = normalize(hull_cross(abs(frame_n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), frame_n));" \
	+ " BINORMAL = hull_cross(frame_n, TANGENT); }"   # and all of it, spaces folded
const UNSAFE := {"hull_unit(wreck_normal_to_part * TANGENT)": "normalize(wreck_normal_to_part * TANGENT)"}   # a zero tangent gives NaN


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

	# Takes the errors that name `what` out of the list and returns how many there were.
	func claim(what: String) -> int:
		lock.lock()
		var before := errors.size()
		errors = errors.filter(func(row: String) -> bool: return not row.contains(what))
		var n := before - errors.size()
		lock.unlock()
		return n


# The repo's GLSL runner with what the hull shader adds: vector maths, derivatives, and textures that may be functions of where
# they are read. stage "body" runs the hull part of fragment(), which the intact and the damaged shader share word for word.
class Lens:
	extends "res://tools/ci/vertex_probe.gd"
	var maps := {}    # sampler -> its texel, or a Callable from the coordinate to one
	var reads := {}   # sampler -> how many times it was read
	static var bodies := {}   # not GPU: shader text -> its parsed hull fragment

	func _init(mat: ShaderMaterial, body := false) -> void:
		super(mat, {})
		if body:
			var code := mat.shader.code
			if not bodies.has(code):
				var from := code.find("\tALBEDO = hull_albedo.rgb")
				var last := "* hull_emission_energy;\n"
				var text := code.substr(from, code.find(last, from) + last.length() - from) if from >= 0 else ""
				bodies[code] = _parse(code.replace("void vertex()", "void vertex_stage()") + "\nvoid vertex() {\n" + text + "}\n")
			_defines = bodies[code]["defines"]
			_funcs = bodies[code]["funcs"]
			_body = bodies[code]["body"]
		for row in mat.shader.get_shader_uniform_list():
			var value = mat.get_shader_parameter(row["name"])
			if row["type"] == TYPE_OBJECT: env[row["name"]] = str(row["name"])
			elif value is Transform3D: env[row["name"]] = Projection(value)
			elif value is int or value is Projection or value is Basis: env[row["name"]] = value
			elif value is Color: env[row["name"]] = Vector4(value.r, value.g, value.b, value.a)
			elif value == null and row["type"] == TYPE_PROJECTION: env[row["name"]] = Projection.IDENTITY   # as the engine starts them
			elif value == null and row["type"] == TYPE_BASIS: env[row["name"]] = Basis.IDENTITY

	func _read(sampler: String, at: Variant) -> Vector4:
		reads[sampler] = int(reads.get(sampler, 0)) + 1
		var texel: Variant = maps.get(sampler, Vector4(1, 1, 1, 1))
		return texel.call(at) if texel is Callable else texel

	func _call(name: String, a: Array) -> Variant:
		match name:
			"texture", "textureGrad": return _read(a[0], a[1])
			"dFdx", "dFdy": return a[0] * 0.0
			"dot": return a[0].dot(a[1])
			"normalize": if a[0].length_squared() == 0.0: return a[0] * NAN   # as a GPU does; Godot's own gives zero
			"sqrt": return sqrt(a[0])
			"floor": return floorf(a[0])
			"abs": if not a[0] is float: return a[0].abs()
			"pow": if not a[0] is float: return Vector3(pow(a[0].x, a[1].x), pow(a[0].y, a[1].y), pow(a[0].z, a[1].z))
		return super(name, a)


# One vertex as the mesh gives it: place, normal, tangent and its sign, UV and COLOR_0.
class Point:
	var v := Vector3.ZERO
	var n := Vector3.BACK
	var t := Vector3.RIGHT
	var w := 1.0
	var uv := Vector2.ZERO
	var slot := 0

	func _init(at: Vector3, normal: Vector3, tangent: Vector3, sign_ := 1.0, slot_ := 0) -> void:
		v = at
		n = normal.normalized()
		t = (tangent - n * n.dot(tangent)).normalized()
		w = sign_
		slot = slot_

	func b() -> Vector3:
		return n.cross(t) * w


var failures := 0
var logger := ErrorCapture.new()
var world: Node3D
var temp := ""
var rng := RandomNumberGenerator.new()
var note := ""   # what the last failing row found


func _init() -> void:
	GUARD.arm(self, "hybrid_surface_check")
	OS.add_logger(logger)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


# Holds on the live shader text and fails on the planted one. `row` is a Callable from a material to whether the row holds.
func _row(name: String, row: Callable, mat: ShaderMaterial, plants: Dictionary) -> void:
	note = ""
	var holds: bool = row.call(mat)
	_check(holds, name if holds or note.is_empty() else "%s (%s)" % [name, note])
	for what: String in plants:
		var bad := _planted(mat, plants[what])
		_check(bad != null and not row.call(bad), "%s: the row catches it when %s" % [name.get_slice(":", 0), what])


# The same material on a copy of its shader with text swapped. Every target must be there, or the plant is out of date.
func _planted(mat: ShaderMaterial, swaps: Dictionary) -> ShaderMaterial:
	var code := mat.shader.code
	for from: String in swaps:
		if not code.contains(from):
			_check(false, "the planted mistake still finds its line: " + from)
			return null
		code = code.replace(from, swaps[from])
	var made := ShaderMaterial.new()
	made.shader = Shader.new()
	made.shader.code = code
	for row in mat.shader.get_shader_uniform_list():
		var value = mat.get_shader_parameter(row["name"])
		if value != null: made.set_shader_parameter(row["name"], value)
	return made


# ---------------------------------------------------------------- fixtures

func _tex(col: Color) -> ImageTexture:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


# A hull paint as the glb importer makes it: AO in red, roughness in green, metal in blue, from one texture or from three.
func _paint(faction: String, extras := {}, one_texture := true) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = FACTIONS[faction] + "_hull"
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _tex(Color(0.4, 0.42, 0.45))
	var orm := _tex(Color(0.9, 0.5, 0.2))
	m.roughness_texture = orm
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.metallic = 1.0
	m.metallic_texture = orm if one_texture else _tex(Color(0.9, 0.5, 0.2))
	m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	m.ao_enabled = true
	m.ao_texture = orm if one_texture else _tex(Color(0.9, 0.5, 0.2))
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.normal_enabled = true
	m.normal_texture = _tex(Color(0.5, 0.5, 1.0))
	m.vertex_color_use_as_albedo = true
	if not extras.is_empty(): m.set_meta("extras", extras)
	return m


func _fitted(faction: String, extras := {}, one_texture := true) -> BaseMaterial3D:
	return LOOK.fitted(LOOK.hull(_paint(faction, extras, one_texture), faction, true), FIT) as BaseMaterial3D


func _skin(faction: String, extras := {}, one_texture := true) -> ShaderMaterial:
	return SURF.wrap(_fitted(faction, extras, one_texture)) as ShaderMaterial


func _byte(slot: int) -> int:
	return 255 if slot == LEGACY else 16 + 32 * slot


# The varyings vertex() leaves for one point.
func _vertex(mat: ShaderMaterial, p: Point, alpha := -1) -> Dictionary:
	var lens := Lens.new(mat)
	var out := lens.run({"UV": p.uv, "COLOR": Vector4(1, 1, 1, (alpha if alpha >= 0 else _byte(p.slot)) / 255.0), "NORMAL": p.n, "VERTEX": p.v,
		"TANGENT": p.t, "BINORMAL": p.b()})
	if not lens.trouble.is_empty(): _check(false, "vertex() runs on the CPU (%s)" % lens.trouble)
	return out


# The whole hull surface for one point: vertex(), then the hull part of fragment(). Returns what it wrote, plus "reads".
func _shade(mat: ShaderMaterial, p: Point, maps := {}, alpha := -1) -> Dictionary:
	var made := _vertex(mat, p, alpha)
	var lens := Lens.new(mat, true)
	lens.maps = {"hull_color": Vector4(0.4, 0.5, 0.6, 1), "hull_rough": Vector4(0.9, 0.5, 0.2, 1), "hull_metal": Vector4(0.9, 0.5, 0.2, 1),
		"hull_ao": Vector4(0.9, 0.5, 0.2, 1), "hull_normal": Vector4(0.5, 0.5, 1, 1), "hull_detail_albedo": Vector4(0.7, 0.7, 0.7, 0.4),
		"hull_detail_normal": Vector4(0.5, 0.5, 1, 1), "hull_emission": Vector4(0, 0, 0, 1), "micro_a": Vector4(0.5, 0.5, 0.5, 0.5),
		"micro_n": Vector4(0.5, 0.5, 1, 1)}
	lens.maps.merge(maps, true)
	var inputs := {"MODEL_MATRIX": Projection.IDENTITY, "NORMAL": p.n, "NORMAL_MAP": Vector3(0.5, 0.5, 1), "NORMAL_MAP_DEPTH": 1.0,
		"CLEARCOAT": 0.0, "ROUGHNESS": 1.0, "METALLIC": 0.0, "AO": 1.0}
	for key in ["UV", "hull_color_v", "hull_tp_pos", "hull_tp_w", "hull_tp_n", "hull_tp_t", "hull_tp_b", "hull_slot"]: inputs[key] = made[key]
	var out := lens.run(inputs)
	if not lens.trouble.is_empty(): _check(false, "the hull fragment runs on the CPU (%s)" % lens.trouble)
	out["reads"] = lens.reads
	return out


# The normal Godot lights with: its own unpacking of NORMAL_MAP and NORMAL_MAP_DEPTH in the vertex's frame.
func _lit(out: Dictionary, p: Point) -> Vector3:
	var m: Vector3 = out["NORMAL_MAP"]
	var x := m.x * 2.0 - 1.0
	var y := m.y * 2.0 - 1.0
	var mapped := p.t * x + p.b() * y + p.n * sqrt(maxf(0.0, 1.0 - x * x - y * y))
	return p.n.lerp(mapped, out["NORMAL_MAP_DEPTH"]).normalized()


func _angle(a: Vector3, b: Vector3) -> float:
	return rad_to_deg(atan2(a.cross(b).length(), a.dot(b)))   # exact near zero, where acos is not


func _packed_normal(slope: Vector2) -> Vector4:
	var n := Vector3(slope.x, slope.y, 1.0).normalized() * 0.5 + Vector3.ONE * 0.5
	return Vector4(n.x, n.y, 1.0, 1.0)   # rg normal, b cavity 1


# ---------------------------------------------------------------- 1 and 2, the packed maps

func _orm_matches(packed: ShaderMaterial, separate: ShaderMaterial) -> bool:
	rng.seed = 4396
	var p := Point.new(Vector3(0.1, 0.2, 0.3), Vector3.UP, Vector3.RIGHT, 1.0, 7)
	for i in 64:
		var texel := Vector4(rng.randf(), rng.randf(), rng.randf(), 1.0)
		if i == 0: texel.x = 0.0   # a pocket baked black: only the floor is left
		var one := _shade(packed, p, {"hull_rough": texel, "hull_metal": Vector4.ZERO, "hull_ao": Vector4.ZERO})
		var three := _shade(separate, p, {"hull_rough": texel, "hull_metal": texel, "hull_ao": texel})
		for out in ["ROUGHNESS", "METALLIC", "AO", "CLEARCOAT"]:
			if one[out] != three[out]: return false
		if i == 0 and not is_equal_approx(one["AO"], float(LOOK.v2_of("ao_floor"))): return false
	return true


func _orm_reads(mat: ShaderMaterial) -> int:
	var n := 0
	var reads: Dictionary = _shade(mat, Point.new(Vector3.ZERO, Vector3.UP, Vector3.RIGHT, 1.0, 7))["reads"]
	for sampler in ["hull_orm", "hull_rough", "hull_metal", "hull_ao"]: n += int(reads.get(sampler, 0))
	return n


func _check_packed() -> void:
	var packed := _skin("meridian")
	var separate := _skin("meridian", {}, false)
	_check(packed.get_shader_parameter("hull_packed") == true and separate.get_shader_parameter("hull_packed") == null,
		"a hull is packed only when roughness, metal and AO are one texture")
	var no_ao := _paint("meridian")
	no_ao.ao_enabled = false
	var orm := ORMMaterial3D.new()
	orm.orm_texture = _tex(Color(0.9, 0.5, 0.2))
	_check(HULL.intact_material(no_ao).get_shader_parameter("hull_packed") == null and HULL.intact_material(orm).get_shader_parameter("hull_packed") == null
		and HULL.intact_material(orm).get_shader_parameter("hull_has_orm") == true, "a hull with no AO and an ORM material are not")
	_row("1 packed ORM: 64 texels give the numbers of three separate maps, AO floor included", _orm_matches.bind(separate), packed,
		{"two channels are swapped": {"METALLIC = hull_metallic * dot(o, hull_metal_channel);": "METALLIC = hull_metallic * dot(o, hull_rough_channel);"}})
	_row("2 one fetch: a packed hull reads its ORM once", func(mat: ShaderMaterial) -> bool: return _orm_reads(mat) == 1, packed,
		{"the second fetch comes back": {"AO = dot(o, hull_ao_channel);": "AO = dot(texture(hull_ao, UV), hull_ao_channel);"}})
	_check(_orm_reads(separate) == 3, "and an unpacked one reads its three maps")


# ---------------------------------------------------------------- 3, the slot byte

func _decodes(mat: ShaderMaterial, bytes: Dictionary) -> bool:
	for byte: int in bytes:
		if _vertex(mat, Point.new(Vector3.ZERO, Vector3.UP, Vector3.RIGHT), byte)["hull_slot"] != float(bytes[byte]): return false
	return true


func _check_slots(hybrid: ShaderMaterial) -> void:
	var bytes := {255: 7}
	for slot in LOOK.MICRO_LAYERS:
		for error in range(-15, 16): bytes[_byte(slot) + error] = slot
	_check(_decodes(hybrid, bytes), "3 slots: 0 to 4 decode at every byte up to 15 off, and 255 is the legacy grain")
	_check(not _decodes(hybrid, {(_byte(0) + _byte(4)) / 2: 0}) and not _decodes(hybrid, {(_byte(0) + _byte(4)) / 2: 4}),
		"3 slots: the row catches it when two IDs are averaged")
	# The averaging happens in the rasteriser unless the varying is flat.
	_row("3 slots: and no pixel ever averages two of them", func(mat: ShaderMaterial) -> bool: return mat.shader.code.contains("varying flat float hull_slot;"),
		hybrid, {"the slot is interpolated": {"varying flat float hull_slot;": "varying float hull_slot;"}})
	var layers := {}
	for slot in LOOK.MICRO_LAYERS:
		var seen: Array = []
		var noted := func(q: Vector3, texel: Vector4) -> Vector4:
			seen.append(q.z)
			return texel
		_shade(hybrid, Point.new(Vector3(0.1, 0.2, 0.3), Vector3(1, 1, 1), Vector3.RIGHT, 1.0, slot),
			{"micro_a": noted.bind(Vector4(0.5, 0.5, 0.5, 0.5)), "micro_n": noted.bind(Vector4(0.5, 0.5, 1, 1))})
		layers[slot] = seen.size() == 6 and seen.all(func(z: float) -> bool: return z == float(slot))
	_check(layers.values().all(func(ok: bool) -> bool: return ok), "each slot reads its own array layer on all three planes %s" % layers)


# ---------------------------------------------------------------- 5, which way a tile leans

# Every face a tile can lie flat on: its normal, then which way the tile's right and its up run there.
const FACES := [[Vector3.BACK, Vector3.RIGHT, Vector3.UP], [Vector3.FORWARD, Vector3.RIGHT, Vector3.UP],
	[Vector3.UP, Vector3.RIGHT, Vector3.FORWARD], [Vector3.DOWN, Vector3.RIGHT, Vector3.FORWARD],
	[Vector3.RIGHT, Vector3.FORWARD, Vector3.UP], [Vector3.LEFT, Vector3.FORWARD, Vector3.UP]]


# The tangent runs askew and may be left-handed, as a hull's own UVs do.
func _ramp_leans(mat: ShaderMaterial) -> bool:
	var slope := Vector2(0.12, 0.05)
	for face: Array in FACES:
		var n: Vector3 = face[0]
		for spin: float in [0.0, 0.6, 2.4]:
			for handed: float in [1.0, -1.0]:
				var p := Point.new(Vector3(0.03, 0.07, -0.05), n, (face[1] as Vector3).rotated(n, spin), handed)
				var want: Vector3 = (n + (face[1] as Vector3) * slope.x + (face[2] as Vector3) * slope.y).normalized()
				if _angle(_lit(_shade(mat, p, {"micro_n": _packed_normal(slope)}), p), want) > 0.05: return false
	return true


func _check_tilt(hybrid: ShaderMaterial) -> void:
	_row("5 tilt: a ramp tile leans the right way on all six faces", _ramp_leans, hybrid, {"the tile normal is mixed in raw": {
		"g += w.z * vec3(-s.x, -s.y, 0.0);": "g += w.z * (hull_tp_t * -s.x + hull_tp_b * -s.y);",
		"g += w.y * vec3(-s.x, 0.0, s.y);": "g += w.y * (hull_tp_t * -s.x + hull_tp_b * -s.y);",
		"g += w.x * vec3(0.0, -s.y, s.x);": "g += w.x * (hull_tp_t * -s.x + hull_tp_b * -s.y);"}})
	# The baked relief keeps its full depth beside the tile: LOOK had raised its scale for the old grain mix.
	var p := Point.new(Vector3(0.03, 0.07, -0.05), Vector3.BACK, Vector3.RIGHT)
	var both := _lit(_shade(hybrid, p, {"hull_normal": _packed_normal(Vector2(0.2, -0.1)), "micro_n": _packed_normal(Vector2(0.12, 0.05))}), p)
	_check(_angle(both, Vector3(0.32, -0.05, 1.0).normalized()) < 0.05, "baked relief and tile add up as slopes, the relief at its own depth (%.3f degrees off)"
		% _angle(both, Vector3(0.32, -0.05, 1.0).normalized()))


# ---------------------------------------------------------------- 6 and 7, what a hybrid hull and a plain hull give

func _roughness_passes(mat: ShaderMaterial) -> bool:
	for slot: int in [0, 4, 7]:
		for k in 19:
			var rough := lerpf(0.08, 0.98, k / 18.0)
			for metal: float in [0.0, 1.0]:
				var out := _shade(mat, Point.new(Vector3(0.1, 0.2, 0.3), Vector3(1, 2, 3), Vector3.RIGHT, 1.0, slot), {"hull_rough": Vector4(1.0, rough, metal, 1.0)})
				if absf(out["ROUGHNESS"] - rough) > 1e-6: return false
	return true


# The plain hull surface, written out here from its published formulas (Godot's detail layer and issue 4355's living finish).
func _plain(p: Dictionary, t: Dictionary) -> Dictionary:
	var grain: Vector4 = t["grain"]
	var a := grain.w
	var tone: Vector3 = Vector3(t["color"].x, t["color"].y, t["color"].z) * p["tint"]
	var orm: Vector4 = t["orm"]
	var rough: float = orm.y * p["rough"]
	var metal: float = orm.z * p["metal"]
	var out := {"ALBEDO": tone * (1.0 - a) + tone * Vector3(grain.x, grain.y, grain.z) * a,
		"NORMAL_MAP": Vector3(t["normal"].x, t["normal"].y, t["normal"].z) * (1.0 - a) + Vector3(t["bump"].x, t["bump"].y, t["bump"].z) * a,
		"NORMAL_MAP_DEPTH": p["scale"], "METALLIC": metal, "AO": p["floor"] + (1.0 - p["floor"]) * orm.x}
	var profile: Array = SURF.PROFILES[p["faction"]]["rough"]
	var dev := clampf(((grain.x + grain.y + grain.z) / 3.0 - p["grain"].x) * p["grain"].y, -2.0, 2.0)
	out["ROUGHNESS"] = clampf(profile[0] + (rough - profile[0]) * profile[1] + p["grain"].z - dev * (profile[2] + profile[3] * metal), 0.08, 0.98)
	return out


# Every alpha byte is tried: only the glb's own micro_lib may turn the micro-materials on.
func _reads_plain(mat: ShaderMaterial, faction: String, paint: BaseMaterial3D) -> bool:
	rng.seed = 7
	var known := {"faction": faction, "scale": paint.normal_scale, "floor": float(LOOK.v2_of("ao_floor")), "grain": mat.get_shader_parameter("hull_grain"),
		"tint": Vector3(paint.albedo_color.r, paint.albedo_color.g, paint.albedo_color.b), "rough": paint.roughness, "metal": paint.metallic}
	for slot: int in [0, 1, 2, 3, 4, 7]:
		for i in 6:
			var t := {}
			for key in ["color", "orm", "normal", "grain", "bump"]: t[key] = Vector4(rng.randf(), rng.randf(), rng.randf(), rng.randf_range(0.1, 0.5))
			t["orm"].w = 1.0   # an RGB map: the AO floor rides on its alpha
			var out := _shade(mat, Point.new(Vector3(rng.randf(), rng.randf(), rng.randf()), Vector3(1, 2, -1), Vector3.RIGHT, 1.0, slot),
				{"hull_color": t["color"], "hull_rough": t["orm"], "hull_metal": t["orm"], "hull_ao": t["orm"], "hull_normal": t["normal"],
				"hull_detail_albedo": t["grain"], "hull_detail_normal": t["bump"], "micro_a": Vector4(0.2, 0.3, 0.4, 0.9), "micro_n": Vector4(0.7, 0.3, 0.2, 1)})
			var want := _plain(known, t)
			for name: String in want:
				var gap: Variant = out[name] - want[name]
				if (gap.length() if gap is Vector3 else absf(gap)) > 1e-5:
					note = "%s is %s, not %s" % [name, out[name], want[name]]
					return false
			if out["reads"].has("micro_a") or out["reads"].has("micro_n"): return false
	return true


func _check_finish(hybrid: ShaderMaterial) -> void:
	_row("6 roughness: a hybrid hull's baked roughness passes through within 1e-6 from 0.08 to 0.98", _roughness_passes, hybrid,
		{"its contrast is 1.05": {"(rough - hull_micro.x) * hull_micro.y": "(rough - hull_micro.x) * 1.05"}})
	for faction: String in FACTIONS:
		var paint := _fitted(faction)
		var plain := SURF.wrap(paint) as ShaderMaterial
		_check(plain.get_shader_parameter("hull_hybrid") == null and plain.get_shader_parameter("micro_a") == null and not SURF.is_hybrid(paint),
			"%s: a hull that does not opt in is bound to no micro-material" % faction)
		_row("7 opt in: %s without micro_lib gives the plain formula's numbers for every alpha byte" % faction,
			_reads_plain.bind(faction, paint), plain,
			{"the switch defaults to on": {"uniform bool hull_hybrid = false;": "uniform bool hull_hybrid = true;"}} if faction == "sunward" else {})
	for extra in [{"micro_lib": 0}, {"micro_lib": 2}, {"micro_lib": "1"}, {"coat": 0.2}]:
		_check(not SURF.is_hybrid(_fitted("eclipse", extra)), "only micro_lib: 1 opts a hull in, not %s" % extra)
	# a legacy face on a hybrid hull: the grain, at the depth the plain hull has
	var p := Point.new(Vector3(0.1, 0.2, 0.3), Vector3(1, 2, 3), Vector3.RIGHT, 1.0, 7)
	var grain: float = LOOK.detail_maps("meridian")[2]
	var texels := {"hull_normal": Vector4(0.6, 0.45, 0.98, 1), "hull_detail_albedo": Vector4(0.7, 0.8, 0.9, grain), "hull_detail_normal": Vector4(0.4, 0.5, 0.95, 1)}
	var a := _shade(hybrid, p, texels)
	var b := _shade(_skin("meridian"), p, texels)
	var gap := 0.0
	for name in ["ALBEDO", "NORMAL_MAP"]: gap = maxf(gap, (a[name] - b[name]).length())
	for name in ["NORMAL_MAP_DEPTH", "METALLIC", "AO"]: gap = maxf(gap, absf(a[name] - b[name]))
	_check(gap < 1e-5 and not a["reads"].has("micro_a"), "a legacy face (alpha 255) on a hybrid hull draws the plain grain (%.6f off)" % gap)
	# tint, roughness change and cavity all land
	var worn := _shade(hybrid, Point.new(Vector3(0.1, 0.2, 0.3), Vector3(1, 2, 3), Vector3.RIGHT),
		{"micro_a": Vector4(0.25, 0.5, 0.75, 0.7), "micro_n": Vector4(0.5, 0.5, 0.8, 1), "hull_color": Vector4(0.4, 0.4, 0.4, 1)})
	var tint: Color = hybrid.get_shader_parameter("hull_albedo")
	_check((worn["ALBEDO"] - Vector3(0.2 * tint.r, 0.4 * tint.g, 0.6 * tint.b)).length() < 1e-5 and absf(worn["ROUGHNESS"] - 0.6) < 1e-5
		and absf(worn["AO"] - 0.8 * (float(LOOK.v2_of("ao_floor")) + (1.0 - float(LOOK.v2_of("ao_floor"))) * 0.9)) < 1e-5,
		"a tile's tint, roughness change and cavity reach the light at their coded size")


# ---------------------------------------------------------------- 12, no bad number

# Corners, a normal that is not there, and no tangents, read in the hull's space and a piece's. Every output must be a number, and
# a plain tile must still colour the face.
func _all_numbers(mat: ShaderMaterial) -> bool:
	var tint: Color = mat.get_shader_parameter("hull_albedo")
	for sharp: float in [4.0, 32.0, 400.0]:
		for loose in [false, true]:
			var skin := mat.duplicate() as ShaderMaterial
			skin.set_shader_parameter("hull_detail_sharpness", sharp)
			if loose: HULL.set_part_space(skin, Transform3D(Basis(Vector3.UP, 0.4)), Basis(Vector3.UP, 0.4))
			for n: Vector3 in [Vector3.ONE, Vector3(1, -1, 0.98), Vector3.RIGHT, Vector3.ZERO]:
				for tangents in [true, false]:
					var p := Point.new(Vector3(0.1, 0.2, 0.3), n, Vector3(1, -1, 0.2) if tangents else Vector3.ZERO)
					var out := _shade(skin, p, {"micro_a": Vector4(0.25, 0.25, 0.25, 0.7), "micro_n": Vector4(0.6, 0.45, 0.8, 1), "hull_color": Vector4(0.4, 0.4, 0.4, 1),
						"hull_normal": Vector4(0.6, 0.55, 1, 1)})
					out.merge(_vertex(skin, p))   # one bad vertex would spoil its whole triangle
					for name in ["ALBEDO", "NORMAL_MAP", "ROUGHNESS", "AO", "hull_tp_w", "hull_tp_n", "hull_tp_t", "hull_tp_b"]:
						var v: Variant = out[name]
						if not (v.is_finite() if v is Vector3 else is_finite(v)):
							note = "%s is %s at sharpness %s, normal %s" % [name, v, sharp, n]
							return false
					if (out["ALBEDO"] - Vector3(tint.r, tint.g, tint.b) * 0.2).length() > 1e-5 or absf(out["ROUGHNESS"] - 0.6) > 1e-5:
						note = "the tile is lost at sharpness %s, normal %s: %s" % [sharp, n, out["ALBEDO"]]
						return false
	return true


# On a corner the three planes share the face however sharp the blend is: no one plane takes it over where the weights are tiny.
func _corner_shares(mat: ShaderMaterial) -> bool:
	var skin := mat.duplicate() as ShaderMaterial
	skin.set_shader_parameter("hull_detail_sharpness", 32.0)
	var seen: Array = []
	var by_plane := func(q: Vector3) -> Vector4:
		seen.append(q)
		return Vector4(0.1 * seen.size(), 0.5, 0.5, 0.5)
	var out := _shade(skin, Point.new(Vector3(0.1, 0.2, 0.3), Vector3.ONE, Vector3(1, -1, 0)), {"micro_a": by_plane, "hull_color": Vector4(0.4, 0.4, 0.4, 1)})
	var tint: Color = mat.get_shader_parameter("hull_albedo")
	return seen.size() == 3 and absf(out["ALBEDO"].x - 0.4 * tint.r * 0.4) < 1e-5


func _check_numbers(hybrid: ShaderMaterial) -> void:
	_row("12 no bad number: any blend sharpness, normal and tangent gives a colour", _all_numbers, hybrid,
		{"no plane counts and the sum is zero": {"if (!(most > 0.02))": "if (most > 2.0)"},
		"a zero normal is normalized": {"if (dot(hull_tp_n, hull_tp_n) > 1e-8)": "if (dot(hull_tp_n, hull_tp_n) > -1.0)"},
		"a piece normalizes a zero normal": {"if (dot(NORMAL, NORMAL) < 1e-8)": "if (dot(NORMAL, NORMAL) < -1.0)"},
		"a piece normalizes a zero tangent and the lost-frame guard is off": UNSAFE.merged({FRAME_GUARD: "if (false) {"})})
	_check(_all_numbers(_planted(hybrid, UNSAFE)), "12 no bad number: the guard alone covers a piece that normalizes a zero tangent")
	_row("12 no bad number: a corner at sharpness 32 still blends its three planes", _corner_shares, hybrid,
		{"the fallback is one fixed plane": {"if (most > 0.0) { w = hull_tp_w / most; }": ""}})


# ---------------------------------------------------------------- binding

func _check_binding() -> void:
	for faction: String in FACTIONS:
		var paint := _fitted(faction, {"micro_lib": 1.0})   # a glTF number is always a float
		var plain := _fitted(faction)
		var pair := LOOK.micro_arrays(faction)
		var skin := SURF.wrap(paint) as ShaderMaterial
		var hurt := HULL.damage_material(skin, Transform3D.IDENTITY, {}, 9.5, faction == "chorus")
		var moved := PackedStringArray()
		for row in skin.shader.get_shader_uniform_list():
			if skin.get_shader_parameter(row["name"]) != hurt.get_shader_parameter(row["name"]): moved.append(row["name"])
		_check(pair.size() == 2 and skin.get_shader_parameter("hull_hybrid") == true and skin.get_shader_parameter("micro_a") == pair[0]
			and skin.get_shader_parameter("micro_n") == pair[1] and moved.is_empty(),
			"%s: an opted in hull is bound to its faction's arrays, and its first hit changes no hull uniform %s" % [faction, moved])
		_check(is_equal_approx(skin.get_shader_parameter("hull_normal_scale"), _paint(faction).normal_scale)
			and paint.normal_scale > 1.0 and (SURF.wrap(plain) as ShaderMaterial).get_shader_parameter("hull_normal_scale") == plain.normal_scale,
			"%s: its baked relief takes back its own depth, and a plain hull keeps the raised one" % faction)
		_check(skin.next_pass == null and skin.shader == (SURF.wrap(plain) as ShaderMaterial).shader, "%s: it draws in one pass with the shader every hull has" % faction)
		_check(skin.get_shader_parameter("hull_coat") == (SURF.wrap(plain) as ShaderMaterial).get_shader_parameter("hull_coat")
			and skin.get_shader_parameter("hull_pilot") == 1.0, "%s: it keeps its coat and its impact heat" % faction)
	# opting in later, or a new bake, makes a new wrapper; nothing else does
	var paint := _fitted("eclipse")
	var first := SURF.wrap(paint)
	paint.set_meta("extras", {"micro_lib": 1})
	var second := SURF.wrap(paint)
	_check(first != second and SURF.wrap(paint) == second, "a wrapper is remade when its hull opts in, then shared")
	var fresh := LOOK.micro_arrays("eclipse").map(func(t: Texture2DArray) -> Resource: return ResourceLoader.load(t.resource_path, "", ResourceLoader.CACHE_MODE_IGNORE))
	LOOK._micro["deathless"] = fresh
	_check(SURF.wrap(paint) != second and (SURF.wrap(paint) as ShaderMaterial).get_shader_parameter("micro_a") == fresh[0], "and when the arrays are baked and loaded again")


# LOOK.detail_fit() moves a worn wrapper's grain and nothing else. Whatever changed under the wrapper before it, the next wrap()
# makes a new one, and that one agrees with the damage surface the hull would get now, so the first hit switches nothing.
func _check_refit() -> void:
	OS.unset_environment(SURF.ENV_TOGGLE)
	var stem := FactionIds.stem("meridian")
	var baked := LOOK.micro_arrays("meridian")
	var again := baked.map(func(t: Texture2DArray) -> Resource: return ResourceLoader.load(t.resource_path, "", ResourceLoader.CACHE_MODE_IGNORE))
	var changes := {   # what changes: [the hull's extras before, the change, whether it is hybrid after]
		"nothing changed, hybrid": [{"micro_lib": 1}, func(_p: Material) -> void: pass, true],
		"nothing changed, plain": [{}, func(_p: Material) -> void: pass, false],
		"it opted out": [{"micro_lib": 1}, func(p: Material) -> void: p.set_meta("extras", {"micro_lib": 0}), false],
		"it opted in": [{}, func(p: Material) -> void: p.set_meta("extras", {"micro_lib": 1}), true],
		"both arrays were replaced": [{"micro_lib": 1}, func(_p: Material) -> void: LOOK._micro[stem] = again, true],
		"its coat was authored": [{"micro_lib": 1}, func(p: Material) -> void: p.set_meta("extras", {"micro_lib": 1, "coat": 0.1}), true],
		"the pilot was turned off": [{"micro_lib": 1}, func(_p: Material) -> void: _pilot(false), true],
	}
	for what: String in changes:
		for fits: Array in [[9.0], [FIT], [9.0, FIT]]:   # to a new size, to the size it had, and there and back
			var paint := _fitted("meridian", changes[what][0])
			var worn := SURF.wrap(paint) as ShaderMaterial
			changes[what][1].call(paint)
			for k: float in fits: LOOK.detail_fit(worn, k)
			var moved: bool = worn.get_shader_parameter("hull_detail_scale") == paint.uv2_scale
			var next := SURF.wrap(paint) as ShaderMaterial
			var hurt := HULL.damage_material(paint, Transform3D.IDENTITY, {}, 9.5, false)
			var differs := PackedStringArray()
			for row in next.shader.get_shader_uniform_list():
				if next.get_shader_parameter(row["name"]) != hurt.get_shader_parameter(row["name"]): differs.append(row["name"])
			_check(moved and differs.is_empty() and (next == worn) == what.begins_with("nothing") and (next.get_shader_parameter("hull_hybrid") == true) == changes[what][2]
				and SURF.wrap(paint) == next, "refit to %s after %s: the wrapper is %s, and the first hit changes no hull uniform %s" % [fits, what, "kept" if next == worn else "remade", differs])
			LOOK._micro[stem] = baked
			OS.unset_environment(SURF.ENV_TOGGLE)
	var paint := _fitted("meridian")
	var small := SURF.wrap(paint)
	LOOK.detail_fit(paint, 9.0)
	_check(SURF.wrap(paint) != small and (SURF.wrap(paint) as ShaderMaterial).get_shader_parameter("hull_detail_scale") == paint.uv2_scale,
		"refit of the paint alone: its wrapper did not follow, so the next one is made at the new size")


# ---------------------------------------------------------------- 13, pilot off

# A ship through the real ShipView.setup(), wearing one hull paint.
func _view(faction: String, paint: Material, map := false) -> SV:
	var kit := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.name = "plating"
	mi.mesh = ArrayMesh.new()
	(mi.mesh as ArrayMesh).add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	mi.mesh.surface_set_material(0, paint)
	kit.add_child(mi)
	SV._manifest = {"ships": {FACTIONS[faction]: {"res": "res://fixture/%s.scn" % FACTIONS[faction]}}}
	var sv := SV.new()
	sv.campaign_map = map
	sv.pre_inst = kit
	world.add_child(sv)
	sv.setup({"id": "hybrid_" + faction, "fac": faction, "cls": "Cruiser", "facing": 0, "tpl": "", "code": FACTIONS[faction]}, Vector3.ZERO, false)
	return sv


func _worn(sv: SV) -> Material:
	for m in sv.meshes:
		if String(m.name) == "plating": return m.get_active_material(0)
	return null


func _pilot(on: bool) -> void:
	OS.set_environment(SURF.ENV_TOGGLE, "1" if on else "0")


func _check_pilot_off() -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "max"})
	fx.manual = true
	for faction: String in FACTIONS:
		_pilot(false)
		var sv := _view(faction, _paint(faction, {"micro_lib": 1}))
		var skin := _worn(sv) as ShaderMaterial
		var hurt: ShaderMaterial = fx.hull_damage_template(skin, 9.5, faction == "chorus") if skin != null else null
		var dressed := skin != null and SURF.is_wrapped(skin)
		for m: ShaderMaterial in [skin, hurt] if dressed else []:
			dressed = dressed and m.get_shader_parameter("hull_hybrid") == true and m.get_shader_parameter("micro_a") == LOOK.micro_arrays(faction)[0] and m.get_shader_parameter("hull_pilot") == null
		_check(dressed, "13 pilot off: %s: ShipView draws an opted in hull with its micro-materials before and after the first hit, and no pilot" % faction)
		var plain := _view(faction, _paint(faction))
		var map := _view(faction, _paint(faction, {"micro_lib": 1}), true)
		_check(_worn(plain) is BaseMaterial3D and not plain.stage_us.has("surface_wraps") and _worn(map) is BaseMaterial3D, "13 pilot off: %s: a hull that does not opt in, and the campaign map, keep Godot's own material" % faction)
		for made: SV in [sv, plain, map]: made.free()
	# one paint, the pilot turned on and off under it: never the other's wrapper
	var paint := _fitted("meridian", {"micro_lib": 1})
	var seen: Array = []
	for on in [true, false, true, false]:
		_pilot(on)
		var skin := SURF.wrap(paint) as ShaderMaterial
		seen.append(skin.get_shader_parameter("hull_pilot"))
		_check(SURF.wrap(paint) == skin and skin.get_shader_parameter("hull_hybrid") == true, "13 pilot off: and a wrapper is shared while the pilot stays %s" % ("on" if on else "off"))
	_check(seen == [1.0, null, 1.0, null], "13 pilot off: turning the pilot on or off makes a new wrapper of the same paint %s" % [seen])
	# a refit in between does not pass the old one off as new
	_pilot(true)
	var before := SURF.wrap(paint)
	_pilot(false)
	SURF.refit(before, paint)
	_check((SURF.wrap(paint) as ShaderMaterial).get_shader_parameter("hull_pilot") == null, "13 pilot off: nor does a refit hand the old wrapper on")
	_pilot(true)
	_check(SURF.wrap(_fitted("meridian")) is ShaderMaterial, "13 pilot off: and on again wraps every hull")
	OS.unset_environment(SURF.ENV_TOGGLE)
	fx.release()
	fx.free()


# ---------------------------------------------------------------- 14, one damage template per look

func _check_template() -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "max"})
	fx.manual = true
	for on in [true, false]:
		_pilot(on)
		var row := "14 damage template, pilot %s: " % ("on" if on else "off")
		var paint := _fitted("meridian")
		var plain: ShaderMaterial = fx.hull_damage_template(paint, 9.5, false)
		var plain_dying: ShaderMaterial = fx.hull_damage_template(paint, 9.5, false, true)
		_check(plain.get_shader_parameter("hull_hybrid") != true, row + "a hull that does not opt in keeps its grain")
		_check(fx.hull_damage_template(paint, 9.5, false) == plain and fx.hull_damage_template(paint, 9.5, false, true) == plain_dying,
			row + "asking again for the same paint gives the same two templates")
		# the very same material opts in: the game reads a new file into a paint it already holds
		paint.set_meta("extras", {"micro_lib": 1})
		var hybrid: ShaderMaterial = fx.hull_damage_template(paint, 9.5, false)
		var hybrid_dying: ShaderMaterial = fx.hull_damage_template(paint, 9.5, false, true)
		_check(hybrid != plain and hybrid.get_shader_parameter("hull_hybrid") == true and hybrid.get_shader_parameter("micro_a") == LOOK.micro_arrays("meridian")[0],
			row + "opted in, it gets a template with its micro-materials, not the plain one")
		_check(hybrid_dying != plain_dying and hybrid_dying.get_shader_parameter("hull_hybrid") == true, row + "and so does its power-down template")
		_check(fx.hull_damage_template(SURF.wrap(paint), 9.5, false) == hybrid, row + "the wrapper finds its source's template")
		# coated again
		paint.set_meta("extras", {"micro_lib": 1, "coat": 0.11})
		var coated: ShaderMaterial = fx.hull_damage_template(paint, 9.5, false)
		_check(coated != hybrid and (not on or is_equal_approx(coated.get_shader_parameter("hull_coat"), 0.11)), row + "coated again, it gets a template with the new coat")
		paint.set_meta("extras", {})
		_check(fx.hull_damage_template(paint, 9.5, false) == plain, row + "and opted out again it has its first one back")
	OS.unset_environment(SURF.ENV_TOGGLE)
	fx.release()
	fx.free()


# ---------------------------------------------------------------- 15, the comparison key

const KEY_ELEV := "VS_KEY_ELEV"

func _check_key_elevation() -> void:
	var was := OS.get_environment(KEY_ELEV) if OS.has_environment(KEY_ELEV) else ""
	var v2_was: int = LOOK.v2_force
	LOOK.v2_force = 1
	var sun := -Vector3(-0.70, -0.246822, -0.70).normalized()
	OS.unset_environment(KEY_ELEV)
	_check(LOOK.V2_KEY_DIR == Vector3(-0.70, -0.246822, -0.70), "15 key elevation: the locked key is R596's to the last bit")
	_check(absf(rad_to_deg(asin(LOOK.sun_direction().y)) - 14.0) < 1e-3, "15 key elevation: unset, the V2 key stands 14 degrees up (R596)")
	_check(Vector2(LOOK.V2_KEY_DIR.x, LOOK.V2_KEY_DIR.z) == Vector2(-0.70, -0.70), "15 key elevation: and it keeps R545's bearing exactly")
	_check(LOOK.sun_direction() == sun and LOOK.graze_up() == absf(sun.y), "15 key elevation: unset, the V2 key and its grazing angle are the locked key's to the last bit")
	for raw in ["", "  ", "steep", "nan", "inf", "14deg"]:
		OS.set_environment(KEY_ELEV, raw)
		_check(LOOK.sun_direction() == sun and LOOK.graze_up() == absf(sun.y), "15 key elevation: '%s' is no angle and changes nothing" % raw)
	for deg in [14.0, 7.5, 30.0, 0.0]:
		OS.set_environment(KEY_ELEV, str(deg))
		var ray := LOOK.sun_direction()
		var turn := Vector2(ray.x, ray.z).angle_to(Vector2(sun.x, sun.z))
		_check(ray.is_normalized() and absf(rad_to_deg(asin(ray.y)) - deg) < 1e-3 and absf(turn) < 1e-5, "15 key elevation: %s stands the key %s degrees up on its own bearing (%s)" % [deg, deg, ray])
		_check(absf(LOOK.graze_up() - sin(deg_to_rad(deg))) < 1e-6 and absf(LOOK.graze_dir(Vector3(0.3, -0.4, 0.8)).y - LOOK.graze_up()) < 1e-6,
			"15 key elevation: and a sky sun under the board grazes it at %s degrees too" % deg)
	OS.set_environment(KEY_ELEV, "14")
	var landmark := Vector3(0.2, 0.9, -0.1)
	_check(LOOK.sun_direction(landmark) == landmark.normalized(), "15 key elevation: a battle with its own Hollow Sun keeps that sun's ray")
	LOOK.v2_force = v2_was
	OS.unset_environment(KEY_ELEV)
	if not was.is_empty(): OS.set_environment(KEY_ELEV, was)


# ---------------------------------------------------------------- 4 and 9, wreck and popped plate

# A relief that turns with where it is read: the same place on the hull must find the same slope on every piece of it.
func _relief(q: Vector3) -> Vector4:
	return _packed_normal(Vector2(0.10 * sin(TAU * q.x) + 0.02 * q.z, 0.08 * cos(TAU * (q.y + 0.2 * q.x))))


# Flat faces, bevels and odd angles, at places a turned or shifted frame would show.
func _points() -> Array[Point]:
	var out: Array[Point] = []
	var normals := [Vector3.BACK, Vector3.FORWARD, Vector3.UP, Vector3.DOWN, Vector3.RIGHT, Vector3.LEFT, Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(-2, 1, 0.4), Vector3(0.3, -1, 0.8)]
	for i in normals.size() * 3:
		var n: Vector3 = (normals[i / 3] as Vector3).normalized()
		var p := Point.new(Vector3(0.31 * sin(i * 2.1), 0.13 * cos(i * 1.7), 0.22 * sin(i * 0.9 + 1.0)), n, n.cross(Vector3(0.3, 0.7, -0.6)).rotated(n, i * 0.8),
			1.0 if i % 2 == 0 else -1.0, i / 3 % 5)
		p.uv = Vector2(i, i * 0.5)
		out.append(p)
	for i in range(0, out.size(), 3):   # wound to face out, as a hull is
		if (out[i + 2].v - out[i].v).cross(out[i + 1].v - out[i].v).dot(out[i].n) < 0.0:
			var spare := out[i + 1]
			out[i + 1] = out[i + 2]
			out[i + 2] = spare
	return out


func _arrays(points: Array[Point]) -> Array:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array(points.map(func(p: Point) -> Vector3: return p.v))
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array(points.map(func(p: Point) -> Vector3: return p.n))
	var tangents := PackedFloat32Array()
	for p in points: tangents.append_array([p.t.x, p.t.y, p.t.z, p.w])
	arr[Mesh.ARRAY_TANGENT] = tangents
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array(points.map(func(p: Point) -> Vector2: return p.uv))
	arr[Mesh.ARRAY_COLOR] = PackedColorArray(points.map(func(p: Point) -> Color: return Color(1, 1, 1, _byte(p.slot) / 255.0)))
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array(range(points.size()))
	return arr


# Baked relief that leans both ways and changes over the UV chart, so a flipped tangent or binormal shows.
func _baked(uv: Vector2) -> Vector4:
	return _packed_normal(Vector2(0.15 * sin(uv.x), 0.2 * cos(uv.x * 1.3)))


# The points of a mesh surface as the engine stored them. UV names the vertex: the compressed format rounds it.
func _read_back(arr: Array) -> Array[Point]:
	var out: Array[Point] = []
	var T: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
	for i in (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size():
		var q := Point.new(arr[Mesh.ARRAY_VERTEX][i], arr[Mesh.ARRAY_NORMAL][i], Vector3(T[i * 4], T[i * 4 + 1], T[i * 4 + 2]), T[i * 4 + 3],
			int(roundi(arr[Mesh.ARRAY_COLOR][i].a8 - 16) / 32))
		q.uv = (arr[Mesh.ARRAY_TEX_UV][i] as Vector2).snapped(Vector2.ONE * 0.5)
		out.append(q)
	return out


# A real wreck piece of those points: fx_death.gd's own surface cutter and mesh upload, plain or in the glb importer's compressed
# format. Returns [the piece, its mesh].
func _cut_piece(points: Array[Point], pose: Transform3D, skin: Material, faction: String, squeeze: bool) -> Array:
	var pc := {"surfs": [], "n": 0, "pts": PackedVector3Array(), "edge": PackedVector3Array(), "faction": faction, "organic": faction == "chorus"}
	var fmt := Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES if squeeze else 0
	DEATH._cut_surface({"faction": faction, "organic": faction == "chorus", "L": 9.5}, {"arrays": _arrays(points), "xf": pose, "mat": skin, "interior": false,
		"source_slot": Vector2i.ZERO, "fmt": fmt}, [pc], 1, {}, [], PackedVector3Array([Vector3.ZERO]), null)
	var mesh := ArrayMesh.new()
	if (pc["surfs"] as Array).size() == 1: DEATH._upload_piece_surface(mesh, pc, 0, [])
	return [pc, mesh]


# Seen from outside, every triangle turns the way Godot draws.
func _faces_out(mesh: ArrayMesh) -> bool:
	var arr := mesh.surface_get_arrays(0)
	var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var I: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	for i in range(0, I.size(), 3):
		if (P[I[i + 2]] - P[I[i]]).cross(P[I[i + 1]] - P[I[i]]).dot(arr[Mesh.ARRAY_NORMAL][I[i]]) < 0.0: return false
	return true


# A real popped plate of those points: fx_breach.gd's own worker and paint. [its points, its material].
func _popped(fx: FX, ship, points: Array[Point], pose: Transform3D, worn: Material) -> Array:
	var arr := _arrays(points)
	var torn := BREACH.Torn.new()
	torn.arr = arr
	torn.P = pose * (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	torn.idx = arr[Mesh.ARRAY_INDEX]
	torn.N = arr[Mesh.ARRAY_NORMAL]
	torn.nb = pose.basis.inverse().transposed()
	torn.xf = pose
	torn.basis = pose.basis
	torn.flip = pose.basis.determinant() < 0.0
	torn.mat = worn
	torn.worn = worn
	torn.tris = PackedInt32Array(range(points.size() / 3))
	torn.dist.resize(torn.tris.size())
	var ent := BREACH.Ent.new()
	ent.R = 2.0
	var plates := BREACH._torn_plates({0: [torn]}, [ent], 1e-4, null)
	if plates.size() != 1: return []
	return [_read_back(plates[0]["src"][0][0]), BREACH._plate_skin(fx, ship, plates[0]["worn"][0], plates[0]["parts"][0])]


# The largest angle between the hull's own lit normals, carried by `pose`, and the piece's. UV names the vertex.
func _worst(hull: Dictionary, piece: Array[Point], mat: ShaderMaterial, pose: Transform3D) -> float:
	var worst := 0.0 if piece.size() == hull.size() else 180.0
	var nb := pose.basis.inverse().transposed()
	for p in piece:
		worst = maxf(worst, _angle(_lit(_shade(mat, p, {"micro_n": _relief, "hull_normal": _baked}), p), (nb * (hull[p.uv] as Vector3)).normalized()))
	return worst


func _hull_normals(mat: ShaderMaterial, points: Array[Point]) -> Dictionary:
	var out := {}
	for p in points: out[p.uv] = _lit(_shade(mat, p, {"micro_n": _relief, "hull_normal": _baked}), p)
	return out


# The intact hull against the tile itself: on a flat face the light must lean by the tile's own slope, whatever the hull's scale.
func _true_to_tile(mat: ShaderMaterial, points: Array[Point]) -> bool:
	for i in 18:
		var p := points[i]
		var face: Array = FACES[i / 3]
		var q := Vector3.ZERO
		var tiles: float = (mat.get_shader_parameter("hull_detail_scale") as Vector3).x
		q.x = p.v.dot(face[1]) * tiles
		q.y = -p.v.dot(face[2]) * tiles   # an image runs down
		q.z = p.slot
		var n := _relief(q)
		var m := Vector2(n.x, n.y) * 2.0 - Vector2.ONE
		var want: Vector3 = (p.n * sqrt(1.0 - m.length_squared()) + (face[1] as Vector3) * m.x + (face[2] as Vector3) * m.y).normalized()
		if _angle(_lit(_shade(mat, p, {"micro_n": _relief}), p), want) > 0.25: return false
	return true


# A loose piece in part space with the hull's own micro-materials.
func _wears(piece: ShaderMaterial, hull: ShaderMaterial) -> bool:
	for key in ["hull_hybrid", "micro_a", "micro_n"]:
		if piece.get_shader_parameter(key) == null or piece.get_shader_parameter(key) != hull.get_shader_parameter(key): return false
	return piece.get_shader_parameter("wreck_part_space") == true


func _check_pieces() -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max"})
	var points := _points()
	var poses := {"turned": Transform3D(Basis(Vector3(0.3, 1, 0.2).normalized(), 0.7).scaled(Vector3.ONE * FIT), Vector3(3.0, 0.4, -2.0))}
	poses["mirrored"] = (poses["turned"] as Transform3D) * Transform3D(Basis.from_scale(Vector3(1, 1, -1)))
	for faction: String in FACTIONS:
		var skin := _skin(faction, {"micro_lib": 1})
		var hull := _hull_normals(skin, points)
		if faction == "meridian":
			_row("4 part space: at scale 14.5 a flat face leans by its tile's own slope within 0.25 degrees", _true_to_tile.bind(points), skin,
				{"the slope is multiplied by the scale": {"g /= sum;": "g /= sum;\n\t\tg *= hull_detail_scale.x;"}})
		var body := Node3D.new()
		world.add_child(body)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(points))
		mesh.surface_set_material(0, skin)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		body.add_child(mi)
		fx.add_ship(faction, body, {"meshes": [mi], "shielded": false, "faction": faction})
		var ship = fx.ships[faction]
		mi.set_surface_override_material(0, HULL.damage_material(skin, Transform3D.IDENTITY, {}, 9.5, faction == "chorus"))
		_check(DEATH._keep_wreck_paint(faction), "9 six factions: %s's wreck keeps the hull's own paint" % faction)
		for turn: String in poses:
			var pose: Transform3D = poses[turn]
			var made := _cut_piece(points, pose, skin, faction, turn == "mirrored")
			var pc: Dictionary = made[0]
			var cut: ArrayMesh = made[1]
			_check(cut.get_surface_count() == 1 and _faces_out(cut), "%s, %s: the real cutter makes a piece that faces out" % [faction, turn])
			if cut.get_surface_count() != 1: continue
			var piece := _read_back(cut.surface_get_arrays(0))
			# the piece's first paint, then the hull's own over it
			DEATH._piece_materials(cut, pc, false, fx)
			var bare := cut.surface_get_material(0) as ShaderMaterial
			DEATH._prepare_wreck_surface(ship, pc, cut, 0, [], {})
			var wreck := cut.surface_get_material(0) as ShaderMaterial
			var pair := _popped(fx, ship, points, pose, skin)
			_check(pair.size() == 2, "%s, %s: a plate pops" % [faction, turn])
			if pair.is_empty(): continue
			var plate := pair[1] as ShaderMaterial
			var mine := [bare, wreck, plate].map(_wears.bind(skin))
			_check(wreck != bare and mine == [true, true, true], "9 six factions: %s, %s: the bare piece, the painted wreck and the popped plate keep its micro-materials in part space %s" % [faction, turn, mine])
			var gaps := [_worst(hull, piece, bare, pose), _worst(hull, piece, wreck, pose), _worst(hull, pair[0], plate, pose)]
			_check(gaps.max() <= 0.25, "4 part space: %s, %s: bare piece, wreck and popped plate light as the hull did (%.4f, %.4f, %.4f degrees)" % [faction, turn, gaps[0], gaps[1], gaps[2]])
			# a hull that does not opt in has the same cutter under it: its baked relief must follow the mirror too
			var grained := _skin(faction)
			var worn := grained.duplicate() as ShaderMaterial
			HULL.set_part_space(worn, pose.affine_inverse(), pose.basis.transposed())
			_check(_worst(_hull_normals(grained, points), piece, worn, pose) <= 0.25, "4 part space: %s, %s: and so does a wreck in the plain grain" % [faction, turn])
			if faction != "meridian": continue
			if turn == "mirrored":
				var unturned: Array[Point] = []
				for p in piece:
					var q := Point.new(p.v, p.n, p.t, -p.w, p.slot)
					q.uv = p.uv
					unturned.append(q)
				_check(_worst(hull, unturned, wreck, pose) > 5.0, "4 part space: the row catches it when a mirrored piece keeps its tangent's sign (%.2f degrees)" % _worst(hull, unturned, wreck, pose))
			# the plate's frame without the step from its own middle back to the hull
			var lost := plate.duplicate() as ShaderMaterial
			HULL.set_part_space(lost, pose.affine_inverse(), pose.basis.transposed())
			_check(_worst(hull, pair[0], lost, pose) > 0.25, "4 part space: the row catches it when a %s plate forgets where its middle was" % turn)
			var still := wreck.duplicate() as ShaderMaterial
			still.set_shader_parameter("wreck_part_space", false)
			_check(_worst(hull, piece, still, pose) > 0.25, "4 part space: the row catches it when a %s wreck reads its own space" % turn)
			_check((pair[0] as Array[Point]).all(func(p: Point) -> bool: return p.slot == points[int(p.uv.x)].slot), "a %s plate carries every slot byte" % turn)
		# The split is due and the ship's lights-out is still queued, so nothing is painted yet. Three factions may be waited for; the
		# others must have their pieces now, in the paint the cutter gave them.
		ship.dead = true
		ship.set_meta("death_split", fx.now)
		ship.set_meta("death_power_queue", [{}])
		var due: Dictionary = _cut_piece(points, poses["mirrored"], skin, faction, true)[0]
		var job := {"meshes": [], "out": [due]}
		var ready := DEATH.build_pieces(fx, ship, job, -1)
		var waits: bool = faction in ["sunward", "glasswrights", "meridian"]
		_check(job.get("built", false) and ready != waits and DEATH._waits_for_paint(faction) == waits and is_equal_approx(DEATH._wreck_paint_deadline(ship), fx.now + (0.25 if waits else 0.0))
			and _wears((job["meshes"][0] as ArrayMesh).surface_get_material(0), skin), "9 six factions: %s's due split %s, and its pieces wear the micro-materials either way" % [faction, "may wait for the paint" if waits else "waits for nothing"])
		ship.remove_meta("death_power_queue")
		fx.remove_ship(faction)
		body.queue_free()
	_check(not DEATH._keep_wreck_paint("") and DEATH.WRECK_PAINT.size() == FACTIONS.size(), "9 six factions: those six and no other")
	fx.release()
	fx.queue_free()


# ---------------------------------------------------------------- 8, plate tone

# Six separate boxes of one paint, so their tones differ. rgb: one colour, or one per vertex.
func _plated(varied_rgb: bool, coloured := true) -> Node3D:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var idx := PackedInt32Array()
	var col := PackedColorArray()
	for k in 6:
		var box := BoxMesh.new()
		box.size = Vector3(0.12, 0.05, 0.08 + 0.01 * k)
		var part := box.get_mesh_arrays()
		for i: int in part[Mesh.ARRAY_INDEX]: idx.append(i + pos.size())
		for v: Vector3 in part[Mesh.ARRAY_VERTEX]:
			pos.append(v + Vector3(k * 0.2 - 0.5, 0, 0))
			col.append(Color(0.5 + 0.05 * (pos.size() % 7) if varied_rgb else 1.0, 1, 1, _byte([0, 1, 2, 3, 4, 7][(k + pos.size() / 4) % 6]) / 255.0))
		nor.append_array(part[Mesh.ARRAY_NORMAL])
	arr[Mesh.ARRAY_VERTEX] = pos
	arr[Mesh.ARRAY_NORMAL] = nor
	arr[Mesh.ARRAY_INDEX] = idx
	if coloured: arr[Mesh.ARRAY_COLOR] = col
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, _paint("sunward"))
	var ship := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	ship.add_child(mi)
	return ship


func _colours(ship: Node3D) -> PackedColorArray:
	return ((ship.get_child(0) as MeshInstance3D).mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_COLOR]


func _toned(before: PackedColorArray, after: PackedColorArray) -> bool:
	var tones := {}
	for i in before.size():
		if after[i].a8 != before[i].a8: return false
		tones[after[i].r8] = true
	return tones.size() > 1


func _check_plate_tone() -> void:
	var ship := _plated(false)
	var before := _colours(ship)
	var stat := BUILD_ASSETS.bake_plates(ship, "sunward", FIT)
	var after := _colours(ship)
	_check(stat["surfaces"] == 1 and stat["authored"] == 0 and _toned(before, after), "8 plate tone: a surface with six slot bytes takes its plate tone and keeps every byte (%s)" % stat)
	# what the old rule left behind (a whole-colour compare calls it authored and skips it), and a bake that writes one alpha
	var one := after.duplicate()
	for i in one.size(): one[i].a = before[0].a
	_check(not _toned(before, before) and not _toned(before, one), "8 plate tone: the row catches it when whole colours are compared, or one alpha is written for all")
	BUILD_ASSETS.bake_plates(ship, "sunward", FIT)
	_check(_colours(ship) == after, "8 plate tone: baking twice changes nothing")
	var authored := _plated(true)
	var own := _colours(authored)
	var left := BUILD_ASSETS.bake_plates(authored, "sunward", FIT)
	_check(left["authored"] == 1 and left["surfaces"] == 0 and _colours(authored) == own, "8 plate tone: a surface with its own colours is still left alone")
	var plain := _plated(false, false)
	BUILD_ASSETS.bake_plates(plain, "sunward", FIT)
	_check(Array(_colours(plain)).all(func(c: Color) -> bool: return c.a8 == 255), "8 plate tone: a hull with no COLOR_0 gets 255, the legacy grain")
	for node: Node3D in [ship, authored, plain]: node.free()


# ---------------------------------------------------------------- 10 and 11, the shader texts

# FRAME_REPAIR may write them once, word for word. A second block, another condition or one more line in it is a write like any
# other. That a sound frame passes the guard untouched is measured by pt10_hull_tangent_nan_guard_check.gd.
func _keeps_frame(mat: ShaderMaterial) -> bool:
	var code := RegEx.create_from_string("//[^\\n]*").sub(mat.shader.code, "", true)
	code = RegEx.create_from_string("\\s+").sub(code, " ", true)
	var from := code.find(FRAME_REPAIR)
	if from >= 0: code = code.erase(from, FRAME_REPAIR.length())
	return RegEx.create_from_string("\\b(?:TANGENT|BINORMAL)\\b\\s*(?:\\.\\w+\\s*|\\[[^\\]]*\\]\\s*)?[-+*/]?=(?!=)").search(code) == null


func _check_shaders() -> void:
	var errors := SHADER_BANK.manifest_errors()
	_check(errors.is_empty(), "10 bank: the reviewed shader labels are unchanged " + ", ".join(errors))
	_check(not SHADER_BANK.manifest_errors(["render:hull_surface_hybrid"]).is_empty(), "10 bank: the row catches it when one more label is expected")
	var bank := BUILD_ASSETS.collect_production_shaders()
	var glass := _paint("glasswrights")
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	var bent := _fitted("eclipse", {"micro_lib": 1})
	bent.bent_normal_enabled = true
	bent.bent_normal_texture = _tex(Color(0.5, 0.5, 1.0))
	var skin := _skin("eclipse", {"micro_lib": 1})
	var mats := {"intact": skin, "intact bent": SURF.wrap(bent), "wounded": HULL.damage_material(skin, Transform3D.IDENTITY, {}, 9.5),
		"wounded bent": HULL.damage_material(bent, Transform3D.IDENTITY, {}, 9.5), "see-through": HULL.damage_material(glass, Transform3D.IDENTITY, {}, 9.5),
		"organic": HULL.damage_material(_skin("chorus", {"micro_lib": 1}), Transform3D.IDENTITY, {}, 9.5, true)}
	var wreck := ShaderMaterial.new()
	wreck.shader = HULL.wreck_copy_shader((mats["wounded"] as ShaderMaterial).shader)
	mats["wreck copy"] = wreck
	for name: String in mats:
		var mat: ShaderMaterial = mats[name]
		_check(bank.has(mat.shader.code) or bank.has(mat.shader), "10 bank: the %s shader of a hybrid hull is one the bank holds" % name)
		_row("11 frame: the %s shader never writes TANGENT or BINORMAL, but to repair a lost frame" % name, _keeps_frame, mat,
			{"one write is added": {"void vertex() {": "void vertex() {\n\tTANGENT = vec3(1.0, 0.0, 0.0);"},
			"one write is added after the guard": {"hull_tp_t = TANGENT;": "TANGENT = vec3(1.0, 0.0, 0.0); hull_tp_t = TANGENT;"},
			"the repair is open to every vertex": {FRAME_GUARD: "if (true) {"},
			"the repair starts with one more write": {FRAME_GUARD: FRAME_GUARD + " TANGENT.x = 1.0;"},
			"the repair ends with another frame": {"BINORMAL = hull_cross(frame_n, TANGENT);": "BINORMAL = frame_n;"},
			"a second repair is added": {"void vertex() {": "void vertex() {\n\t%s TANGENT = NORMAL; }" % FRAME_GUARD}})
	_check(not _keeps_frame(_planted(skin, {"void vertex() {": "void vertex() {\n\tBINORMAL.x *= 2.0;"})), "11 frame: a write to one part of it counts too")


# ---------------------------------------------------------------- the baker

# The real builder, counting what it bakes, with the shader bank left out: it is not this check's and takes most of a refresh.
class Counted extends "res://render/build_assets.gd":
	var bakes := 0

	func _bake_micro_pair(tiles: Array, pivot: float, outs: Dictionary) -> bool:
		bakes += 1
		return super(tiles, pivot, outs)

	func _build_shader_bank() -> Dictionary:
		return {"ok": true}


func _builder(ships: String, gen: String) -> Counted:
	var b := Counted.new()
	b.ships_base = ships
	b.gen_root = gen
	b.start_manifest_ok = true
	b.t_start = Time.get_ticks_msec()
	return b


# The real library with a CUT x CUT corner of every tile. Returns the ship folder it sits in.
func _library() -> String:
	var ships := temp.path_join("ships")
	DirAccess.make_dir_recursive_absolute(ships.path_join("micro"))
	var lib: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIBRARY.path_join("micro_libs.json")))
	var f := FileAccess.open(ships.path_join("micro/micro_libs.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(lib))
	f.close()
	for faction: String in lib["factions"]:
		for m: Dictionary in lib["factions"][faction]["materials"]:
			for part in ["a", "n"]:
				var file: String = m["files"][part]["file"]
				var img := Image.new()
				img.load_png_from_buffer(FileAccess.get_file_as_bytes(LIBRARY.path_join(file)))
				_write_tile(img.get_region(Rect2i(0, 0, CUT, CUT)), ships.path_join("micro").path_join(file))
	return ships


# A test tile for the baker to read, never a review picture, so it is written as bytes and carries no picture stamp.
static func _write_tile(img: Image, path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(img.save_png_to_buffer())
	f.close()


# Where each layer's pixels sit in a saved array, or -1. The headless renderer keeps no layer pixels, so the file is read itself.
func _layers_in(path: String, layers: Array) -> Array:
	var bytes := FileAccess.get_file_as_bytes(path)
	var hex := bytes.hex_encode()
	return layers.map(func(img: Image) -> int:
		var data := img.get_data()
		var at := hex.find(data.slice(0, 256).hex_encode())
		return at / 2 if at >= 0 and bytes.slice(at / 2, at / 2 + data.size()) == data else -1)


func _check_baker() -> void:
	var ships := _library()
	var gen := temp.path_join("gen")
	var tex := gen.path_join("tex/")
	DirAccess.make_dir_recursive_absolute(tex)
	LOOK.micro_dir = tex
	LOOK._micro.clear()

	# nothing baked: one error a faction, and an opted in hull keeps its plain grain
	var lost := _fitted("eclipse", {"micro_lib": 1})
	var skin := SURF.wrap(lost) as ShaderMaterial
	HULL.damage_material(lost, Transform3D.IDENTITY, {}, 9.5)
	SURF.wrap(_fitted("eclipse", {"micro_lib": 1}))
	var plain := _skin("eclipse")
	var same := true
	for row in plain.shader.get_shader_uniform_list():
		if row["type"] != TYPE_OBJECT: same = same and skin.get_shader_parameter(row["name"]) == plain.get_shader_parameter(row["name"])
	_check(LOOK.micro_arrays("eclipse") == [] and logger.claim("no micro-materials") == 1 and same,
		"baker: without its arrays an opted in hull keeps the plain grain, and the log says so once")

	var b := _builder(ships, gen)
	_check(b.bake_micro_arrays() and b.import_failures.is_empty() and (b.manifest["micro"] as Dictionary).size() == 6, "baker: all six factions bake (%s)" % [b.import_failures])
	LOOK._micro.clear()
	var lib: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ships.path_join("micro/micro_libs.json")))
	for faction: String in FACTIONS:
		var stem := FactionIds.stem(faction)
		var pair := LOOK.micro_arrays(faction)
		var good := pair.size() == 2 and pair == LOOK.micro_arrays(stem)
		for t: Texture2DArray in pair:
			good = good and t.get_class() == "Texture2DArray" and t.get_script() == null and t.get_layers() == LOOK.MICRO_LAYERS and t.get_format() == Image.FORMAT_BPTC_RGBA \
				and t.has_mipmaps() and t.get_width() == CUT and t.get_height() == CUT and ResourceLoader.get_dependencies(t.resource_path).is_empty()
		_check(good, "baker: %s: LOOK.micro_arrays() loads two plain five layer BC7 arrays with mips, by game id or stem" % faction)
		# slot order, and every mip as micro_rough_mips makes it
		var want := {"a": [], "n": []}
		var pivot: float = SURF.PROFILES[faction]["rough"][0]
		for m: Dictionary in lib["factions"][faction]["materials"] + lib["factions"]["shared"]["materials"]:
			var a := Image.load_from_file(ships.path_join("micro").path_join(m["files"]["a"]["file"]))
			var n := Image.load_from_file(ships.path_join("micro").path_join(m["files"]["n"]["file"]))
			_check(int(m["slot"]) == want["a"].size(), "baker: %s: %s is slot %d" % [faction, m["name"], want["a"].size()])
			n.convert(Image.FORMAT_RGBA8)
			a = BUILD_ASSETS.micro_rough_mips(a, n, pivot)
			n.generate_mipmaps()
			for img: Image in [a, n]: img.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC)
			want["a"].append(a)
			want["n"].append(n)
		for part: String in want:
			var at := _layers_in(tex + "micro_%s_%s.res" % [stem, part], want[part])
			var sorted := at.duplicate()
			sorted.sort()
			_check(at.size() == 5 and at[0] > 0 and at == sorted and at[4] > at[0], "baker: %s: micro_%s_%s.res holds the five tiles in slot order, every mip byte for byte %s" % [faction, stem, part, at])
	_check_mips()

	# a second run touches nothing; a new pixel rebakes only its own faction
	var rows := (b.manifest["micro"] as Dictionary).duplicate(true)
	_check(b.bakes == 6 and b.bake_micro_arrays() and b.bakes == 6 and b.manifest["micro"] == rows and not b.micro_owed, "baker: unchanged tiles are not baked again")
	var one: String = ships.path_join("micro").path_join(lib["factions"]["chorus"]["materials"][1]["files"]["n"]["file"])
	var img := Image.load_from_file(one)
	img.set_pixel(3, 3, Color(0.9, 0.4, 0.8))
	_write_tile(img, one)
	b.bake_micro_arrays()
	var moved: Array = rows.keys().filter(func(stem: String) -> bool: return b.manifest["micro"][stem] != rows[stem])
	_check(b.bakes == 7 and moved == ["chorus"], "baker: one new pixel bakes its own faction again, and no other %s" % [moved])
	# files that are not the ones it wrote: nine bytes of junk, a swapped array, one gone, and a row from before the hashes
	rows = (b.manifest["micro"] as Dictionary).duplicate(true)
	var harm := {
		"nine bytes of junk": func() -> void: _put(tex + "micro_chorus_n.res", "untouched".to_ascii_buffer()),
		"another faction's array": func() -> void: _put(tex + "micro_chorus_a.res", FileAccess.get_file_as_bytes(tex + "micro_ithar_a.res")),
		"a missing array": func() -> void: DirAccess.remove_absolute(tex + "micro_chorus_a.res"),
		"a row without hashes": func() -> void: b.manifest["micro"]["chorus"] = {"key": rows["chorus"]["key"]},
		"a row of empty hashes for two arrays that are gone": func() -> void:
			for part in ["a", "n"]: DirAccess.remove_absolute(tex + "micro_chorus_%s.res" % part)
			b.manifest["micro"]["chorus"] = {"key": rows["chorus"]["key"], "a": "", "n": ""},
	}
	for what: String in harm:
		var was := b.bakes
		harm[what].call()
		_check(b.bake_micro_arrays() and b.bakes == was + 1 and b.manifest["micro"] == rows, "baker: %s is baked again, and comes back the same" % what)

	# the pool's prune keeps them, whatever the manifest says of them, and still takes a file nobody names
	FileAccess.open(tex + "stray.res", FileAccess.WRITE).store_string("x")
	b.manifest.erase("micro")
	b._prune_stale_tex()
	b.manifest["micro"] = rows
	_check(not FileAccess.file_exists(tex + "stray.res") and FileAccess.file_exists(tex + "micro_chorus_a.res") and FileAccess.file_exists(tex + "micro_ithar_n.res"),
		"baker: the pool prune keeps the arrays")

	# slices: each run past its time still finishes one faction, then all six
	var sliced := _builder(ships, temp.path_join("sliced"))
	sliced.max_s = 0.001
	OS.delay_msec(5)
	var steps: Array = []
	while steps.size() < 8:
		sliced.out_of_time = false
		sliced.bake_micro_arrays()
		steps.append((sliced.manifest["micro"] as Dictionary).size())
		if not sliced.out_of_time: break
	_check(steps == [1, 2, 3, 4, 5, 6], "baker: --max-seconds slices each finish a faction and the last says so %s" % [steps])
	_check_refresh(ships, lib)

	# a tile that is gone fails its faction out loud; a ship folder with no library has nothing to do
	DirAccess.remove_absolute(one)
	_check(not b.bake_micro_arrays() and b.import_failures == ["micro:chorus"] and not b.manifest["micro"].has("chorus") and b.manifest["micro"].size() == 5
		and logger.claim("could not be baked") == 1, "baker: a missing tile fails its own faction only (%s)" % [b.import_failures])
	var empty := _builder(temp.path_join("no_ships"), temp.path_join("no_gen"))
	_check(empty.bake_micro_arrays() and not empty.micro_owed and not empty.manifest.has("micro") and not DirAccess.dir_exists_absolute(temp.path_join("no_gen")), "baker: a ship folder without a library bakes nothing")
	empty.manifest["micro"] = {"chorus": {}}
	_check(not empty.bake_micro_arrays() and empty.micro_owed and empty.import_failures == ["micro"] and logger.claim("is not a micro library") == 1, "baker: but one that lost its library is not finished")
	for made: BUILD_ASSETS in [b, sliced, empty]: made.free()

	# the rest of the check wears freshly baked arrays
	_write_tile(img, one)
	var last := _builder(ships, gen)
	DirAccess.remove_absolute(tex + "micro_corsair_n.res")
	last.bake_micro_arrays()
	last.free()
	LOOK._micro.clear()


func _put(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


# The arrays in a folder and what is in them, and any half-written file beside them.
func _arrays_in(tex: String) -> Dictionary:
	var found := {}
	for f in DirAccess.get_files_at(tex):
		if f.contains("micro_"): found[f] = FileAccess.get_sha256(tex + f)
	return found


# --ships-only from end to end: what _refresh_ships() returns is the process's exit code. Every fault is tried on a finished cache,
# which must not stay certified, and on one that never was, which has no "complete" to lose and must still not exit 0. finished is
# null to go on from the manifest as the last run left it.
func _check_refresh(ships: String, lib: Dictionary) -> void:
	var gen := temp.path_join("refresh")
	var tex := gen.path_join("tex/")
	var list := ships.path_join("micro/micro_libs.json")
	var own := JSON.stringify(lib)
	var run := func(finished: Variant, slice := 0.0, force := false) -> Array:
		var b := _builder(ships, gen)
		b.ships_only = true
		b.force = force
		b.max_s = slice
		var old: Variant = b._read_json(gen.path_join("manifest.json"))
		if old is Dictionary and finished != null:
			old.erase("ships_refresh")
			old["version"] = BUILD_ASSETS.GEN_VERSION
			old["complete"] = finished
		b._start_manifest(old)
		var code: int = b._refresh_ships()
		var disk: Dictionary = b._read_json(gen.path_join("manifest.json"))
		var got := [code, disk["complete"], (disk.get("micro", {}) as Dictionary).size(), b.bakes]
		b.free()
		return got
	DirAccess.make_dir_recursive_absolute(gen)
	OS.delay_msec(5)
	var got: Array = run.call(false, 0.001)
	_check(got == [2, false, 1, 1], "exit code: a slice that leaves arrays for the next exits 2, though the build never finished %s" % [got])
	got = run.call(false)
	_check(got == [0, false, 6, 5], "exit code: the run that bakes the rest exits 0 and certifies nothing it cannot %s" % [got])
	got = run.call(true)
	_check(got == [0, true, 6, 0], "exit code: a finished build with whole arrays stays finished %s" % [got])
	_put(tex + "micro_chorus_n.res", "untouched".to_ascii_buffer())
	got = run.call(true)
	_check(got == [0, true, 6, 1] and FileAccess.get_file_as_bytes(tex + "micro_chorus_n.res").size() > 1000, "exit code: nine bytes for a normal array are replaced before the build is called finished %s" % [got])
	var broken := func(edit: Callable) -> void:
		var copy := lib.duplicate(true)
		edit.call(copy["factions"])
		_put(list, JSON.stringify(copy).to_utf8_buffer())
	var faults := {
		"no Chorus in the library": [func() -> void: broken.call(func(f: Dictionary) -> void: f.erase("chorus")), 5],
		"no shared tiles": [func() -> void: broken.call(func(f: Dictionary) -> void: f.erase("shared")), 6],
		"a slot with no tile": [func() -> void: broken.call(func(f: Dictionary) -> void: f["chorus"]["materials"].pop_back()), 5],
		"a slot named twice": [func() -> void: broken.call(func(f: Dictionary) -> void: f["chorus"]["materials"][0]["slot"] = 1), 5],
		"a tile without its normal": [func() -> void: broken.call(func(f: Dictionary) -> void: f["chorus"]["materials"][2]["files"].erase("n")), 5],
		"a library that is not JSON": [func() -> void: _put(list, "{".to_ascii_buffer()), 6],
		"an array that cannot be written": [func() -> void:
			DirAccess.remove_absolute(tex + "micro_chorus_n.res")
			DirAccess.make_dir_absolute(tex + "micro_chorus_n.res"), 5],
		"a tile whose file is a number": [func() -> void: broken.call(func(f: Dictionary) -> void: f["chorus"]["materials"][2]["files"]["a"]["file"] = 5), 5],
	}
	# each sits on the material that int() would have put in the right slot
	for bad: Array in [[0, -0.5], [1, 1.5], [0, "0"], [1, true]]:
		faults["slot %s" % JSON.stringify(bad[1])] = [func() -> void: broken.call(func(f: Dictionary) -> void: f["chorus"]["materials"][bad[0]]["slot"] = bad[1]), 5]
	for what: String in faults:
		for finished in [true, false]:
			faults[what][0].call()
			got = run.call(finished)
			_check(got[0] == 2 and got[1] == false and got[2] == faults[what][1], "exit code: %s, on a %s build: exits 2 and is not certified %s" % [what, "finished" if finished else "never finished", got])
			_check(not _arrays_in(tex).keys().any(func(f: String) -> bool: return f.begins_with("tmp_")), "exit code: and leaves no half-written file behind")
			_put(list, own.to_utf8_buffer())
			if DirAccess.dir_exists_absolute(tex + "micro_chorus_n.res"): DirAccess.remove_absolute(tex + "micro_chorus_n.res")
			got = run.call(true)
			_check(got[0] == 0 and got[1] == true and got[2] == 6, "exit code: and the next run repairs it %s" % [got])
	_check([0, 4, 0.0, 4.0].map(BUILD_ASSETS._micro_slot) == [0, 4, 0, 4] and [-1, 5, -0.5, 1.5, 4.5, 5.0, NAN, INF, -INF, "0", "", true, false, null, [], {}].all(
		func(raw: Variant) -> bool: return BUILD_ASSETS._micro_slot(raw) == -1), "exit code: a slot is a whole number from 0 to 4 and nothing else")
	var sha := "0123456789abcdef".repeat(4)
	var whole := {"key": sha, "a": sha.to_upper(), "n": sha}
	_check(BUILD_ASSETS._micro_whole(whole) and ["+" + sha.left(63), "-" + sha.left(63), "0x" + sha.left(62), " " + sha.left(63), sha.left(63) + "g", sha.left(63), sha + "0", "", 5, null].all(
		func(bad: Variant) -> bool: return whole.keys().all(func(k: String) -> bool: return not BUILD_ASSETS._micro_whole(whole.merged({k: bad}, true)))),
		"exit code: a hash is 64 hex digits, with no sign or prefix, and nothing else")
	_check_lost_library(ships, gen, run)
	logger.claim("could not be baked")
	logger.claim("is not a micro library")
	logger.claim("Parse JSON failed")


# The library goes missing from a cache that has its arrays. No refresh may call that finished or prune the arrays, --force or not,
# however often it is tried: --force empties the manifest's rows, so the rows alone cannot say what this cache needs.
func _check_lost_library(ships: String, gen: String, run: Callable) -> void:
	var tex := gen.path_join("tex/")
	var home := ships.path_join("micro")
	var away := temp.path_join("micro_away")
	var file := gen.path_join("manifest.json")
	var got: Array = run.call(true)
	var whole := _arrays_in(tex)
	_check(got == [0, true, 6, 0] and whole.size() == 12, "lost library: a finished cache holds twelve arrays %s" % [got])
	var kept := func(what: String, got_now: Array, want: Array) -> void: _check(got_now == want and _arrays_in(tex) == whole, "lost library: %s: exits 2, is not certified and keeps all twelve %s" % [what, got_now])
	DirAccess.rename_absolute(home, away)
	got = run.call(true)
	kept.call("a refresh", got, [2, false, 6, 0])
	for what in ["then --force", "and --force again"]:
		got = run.call(null, 0.0, true)
		kept.call(what, got, [2, false, 0, 0])
	got = run.call(null)
	kept.call("and a plain retry", got, [2, false, 0, 0])
	for finished in [true, false]:
		got = run.call(finished, 0.0, true)
		kept.call("--force first, on a %s build" % ["finished" if finished else "never finished"], got, [2, false, 0, 0])
	# only the files are left to say so
	var bare: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	bare.erase("micro")
	_put(file, JSON.stringify(bare).to_utf8_buffer())
	got = run.call(true, 0.0, true)
	kept.call("a manifest that never heard of them", got, [2, false, 0, 0])
	# the folder is back, its list is not
	DirAccess.make_dir_absolute(home)
	got = run.call(true, 0.0, true)
	kept.call("an empty micro folder", got, [2, false, 0, 0])
	DirAccess.remove_absolute(home)
	# a full --force build starts from an empty manifest
	for base: String in [ships, temp.path_join("no_ships")]:
		var b := _builder(base, gen)
		b.force = true
		b._start_manifest(JSON.parse_string(FileAccess.get_file_as_string(file)))
		b._build_a4_ships()
		_check(b.import_failures == (["micro"] if base == ships else ["ships_folder"]) and _arrays_in(tex) == whole, "lost library: a full --force build is not finished and keeps all twelve %s" % [b.import_failures])
		b.free()
	# only the manifest is left to say so
	bare["micro"] = {"chorus": {}}
	_put(file, JSON.stringify(bare).to_utf8_buffer())
	for f: String in whole: DirAccess.remove_absolute(tex + f)
	for finished: Variant in [true, null]:
		got = run.call(finished, 0.0, true)
		_check(got == [2, false, 0, 0], "lost library: nor is a cache whose arrays are gone as well, at the first --force or the next %s" % [got])
	DirAccess.rename_absolute(away, home)
	got = run.call(true)
	_check(got == [0, true, 6, 6] and _arrays_in(tex) == whole, "lost library: with the library back the next run bakes what --force owed, the same twelve, and finishes %s" % [got])
	got = run.call(null, 0.0, true)
	_check(got == [0, true, 6, 6] and _arrays_in(tex) == whole, "lost library: and --force with its library bakes all six and finishes %s" % [got])


# The first texel of one mip level.
func _texel(img: Image, level: int) -> Color:
	var data := img.get_data()
	var at := img.get_mipmap_offset(level)
	return Color8(data[at], data[at + 1], data[at + 2], data[at + 3])


func _check_mips() -> void:
	# tint and roughness change are data: a black and white checker averages to half, never to the sRGB 188
	var checker := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	var flat := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	flat.fill(Color(0.5, 0.5, 1.0))
	var ridged := flat.duplicate() as Image
	for y in 16:
		for x in 16:
			checker.set_pixel(x, y, Color(1, 1, 1, 0.5) if (x + y) % 2 == 0 else Color(0, 0, 0, 0.5))
			ridged.set_pixel(x, y, Color(0.75 if x % 2 == 0 else 0.25, 0.5, 1.0))   # 30 degrees each way: one level down they cancel
	var calm := BUILD_ASSETS.micro_rough_mips(checker, flat, 0.5)
	var far: Color = _texel(calm, 1)
	_check(absi(far.r8 - 128) <= 1 and absi(far.a8 - 128) <= 1 and calm.get_mipmap_count() == 4, "baker: a level down is a linear average, and flat tiles gain no roughness (%d, %d)" % [far.r8, far.a8])
	var grey := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	grey.fill(Color(0.5, 0.5, 0.5, 0.5))
	var rough := BUILD_ASSETS.micro_rough_mips(grey, ridged, 0.5)
	var length := sqrt(0.75)
	var want := (BUILD_ASSETS.toksvig_roughness(0.5, length) - 0.5) * 2.0 + 0.5
	var got: Color = _texel(rough, 1)
	_check(absf(got.a - want) < 0.015 and _texel(rough, 0) == grey.get_pixel(0, 0) and absi(got.r8 - 128) <= 1,
		"baker: ridges a level down become the roughness Toksvig gives them (alpha %.3f, want %.3f), and level 0 stays" % [got.a, want])


# ----------------------------------------------------------------

func _run() -> void:
	BUILD_ASSETS.library_only = true
	world = Node3D.new()
	root.add_child(world)
	temp = OS.get_user_data_dir().path_join("hybrid_surface_4396_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(temp)
	var dir_was := LOOK.micro_dir
	_check_baker()
	var hybrid := _skin("meridian", {"micro_lib": 1})
	_check(hybrid.get_shader_parameter("hull_hybrid") == true, "the fixture hull is hybrid")
	_check_packed()
	_check_slots(hybrid)
	_check_tilt(hybrid)
	_check_finish(hybrid)
	_check_numbers(hybrid)
	_check_binding()
	_check_refit()
	_check_pilot_off()
	_check_template()
	_check_key_elevation()
	_check_plate_tone()
	_check_pieces()
	_check_shaders()

	hybrid = null
	world.queue_free()
	await process_frame
	await process_frame
	FX.clear_static()
	STATIC_CACHES.clear_all()
	_check(LOOK._micro.is_empty(), "clearing the static caches lets the arrays go")
	LOOK.micro_dir = dir_was
	_remove_tree(temp)
	_check(logger.errors.is_empty(), "no engine or shader error in the whole check (%d) %s" % [logger.errors.size(), logger.errors.slice(0, 5)])
	OS.remove_logger(logger)
	print("HYBRID_SURFACE_4396 %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


func _remove_tree(dir: String) -> void:
	if not dir.contains("hybrid_surface_4396_") or not DirAccess.dir_exists_absolute(dir): return
	for name in DirAccess.get_files_at(dir): DirAccess.remove_absolute(dir.path_join(name))
	for name in DirAccess.get_directories_at(dir): _remove_tree(dir.path_join(name))
	DirAccess.remove_absolute(dir)
