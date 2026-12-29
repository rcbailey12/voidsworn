extends SceneTree
# Issue 4908: a collapsed face leaves a tangent parallel to its normal, the auto LODs reuse that vertex on faces you can see, and the
# anisotropic light in fx/fx_hull.gd EXTERIOR then writes NaN, which glow spreads into a white flash (H10_23 on the RTX 5080).
#   1 sound frames    every vertex value is bit for bit what the text without the guard gives, down to a sine of 1.2e-4
#   2 lost frames     parallel, near parallel, zero, NaN, endless and folded frames come out as a finite, unit, square, right-handed
#                     one, and the frame the micro-materials read follows it, on a whole hull and on a turned or mirrored piece
#   3 every shader    zero default bank shaders or default faction skins write ANISOTROPY (issue 4971), zero-feature hulls omit
#                     BACKLIGHT/CLEARCOAT/RIM across intact, damage and wreck paths while enabled materials restore them (issue 4979),
#                     all hull exterior bank shaders and six faction skins keep the frame guard, and bank labels stay unique
#   4 it compiles     no engine or shader error, and a planted GLSL mistake is seen
# The live vertex() text runs on the CPU (tools/ci/vertex_probe.gd), and normalize() of nothing is NaN, as on a GPU. Rows 1 and 2
# run again on copies with a mistake planted and must fail there. Needs no built hulls and no GPU.
# Run: godot --headless --path godot --script res://fx/test/pt10_hull_tangent_nan_guard_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const SURF := preload("res://render/look_hull_surface.gd")
const LOOK := preload("res://render/look.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FX := preload("res://fx/fx.gd")

const FACTIONS := {"sunward": "V15_37", "hullbreakers": "C14s_23", "meridian": "H10_23", "glasswrights": "I8_37", "chorus": "B16_23",
	"eclipse": "D9_23"}
const HOLE := Vector3(NAN, NAN, NAN)   # what Godot's vertex stage hands over as the binormal of a parallel frame
const HEAD := "\tif (hull_frame_lost(NORMAL, TANGENT, BINORMAL)) {"
const REPAIR_B := "\t\tBINORMAL = hull_cross(frame_n, TANGENT);\n"


class ErrorCapture:
	extends Logger
	var errors: Array[String] = []
	var lock := Mutex.new()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type == ERROR_TYPE_WARNING: return
		lock.lock()
		errors.append("%s:%d %s %s" % [file, line, code, rationale])
		lock.unlock()


class Lens:
	extends "res://tools/ci/vertex_probe.gd"

	func _init(mat: ShaderMaterial) -> void:
		super(mat, {})
		for row in mat.shader.get_shader_uniform_list():
			var value = mat.get_shader_parameter(row["name"])
			if value is Transform3D: env[row["name"]] = Projection(value)
			elif value is int or value is Projection or value is Basis: env[row["name"]] = value
			elif value is Color: env[row["name"]] = Vector4(value.r, value.g, value.b, value.a)
			elif value == null and row["type"] == TYPE_PROJECTION: env[row["name"]] = Projection.IDENTITY   # as the engine starts them
			elif value == null and row["type"] == TYPE_BASIS: env[row["name"]] = Basis.IDENTITY

	func _call(name: String, a: Array) -> Variant:
		match name:
			"dot": return a[0].dot(a[1])
			"normalize": return a[0] / a[0].length() if a[0].length_squared() != 0.0 else HOLE
			"floor": return floorf(a[0])
			"inverse": return a[0].inverse()
			"abs": if not a[0] is float: return a[0].abs()
			"pow": if not a[0] is float: return Vector3(pow(a[0].x, a[1].x), pow(a[0].y, a[1].y), pow(a[0].z, a[1].z))
		return super(name, a)


# One vertex frame as the shader receives it.
class Frame:
	var n: Vector3
	var t: Vector3
	var b: Vector3

	func _init(normal: Vector3, tangent: Vector3, binormal: Vector3) -> void:
		n = normal
		t = tangent
		b = binormal


var failures := 0
var logger := ErrorCapture.new()
var note := ""
var rng := RandomNumberGenerator.new()


func _init() -> void:
	GUARD.arm(self, "pt10_hull_tangent_nan_guard_check")
	OS.add_logger(logger)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	failures += int(not ok)


func _row(name: String, row: Callable, mat: ShaderMaterial, plants := {}) -> void:
	note = ""
	var holds: bool = row.call(mat)
	_check(holds, name if holds else "%s (%s)" % [name, note])
	for what: String in plants:
		var bad := _with_text(mat, plants[what])
		_check(bad != null and not row.call(bad), "%s: the row catches it when %s" % [name.get_slice(":", 0), what])


# The same material on a copy of its shader with text swapped, or null when a text to swap is not there.
func _with_text(mat: ShaderMaterial, swaps: Dictionary) -> ShaderMaterial:
	var code := mat.shader.code
	for from: String in swaps:
		if not code.contains(from): return null
		code = code.replace(from, swaps[from])
	var made := mat.duplicate() as ShaderMaterial
	made.shader = Shader.new()
	made.shader.code = code
	for row in mat.shader.get_shader_uniform_list():
		made.set_shader_parameter(row["name"], mat.get_shader_parameter(row["name"]))
	return made


# main's vertex text: everything but the guard. The shader itself when it has none.
func _without_guard(mat: ShaderMaterial) -> ShaderMaterial:
	var code := mat.shader.code
	var from := code.find(HEAD)
	if from < 0: return mat
	return _with_text(mat, {code.substr(from, code.find("\n\t}\n", from) + 4 - from): ""})


func _vertex(mat: ShaderMaterial, f: Frame) -> Dictionary:
	var lens := Lens.new(mat)
	var out := lens.run({"UV": Vector2(0.25, 0.75), "COLOR": Vector4(1, 1, 1, 0.5), "VERTEX": Vector3(1, 2, 3),
		"NORMAL": f.n, "TANGENT": f.t, "BINORMAL": f.b, "MODEL_MATRIX": Projection.IDENTITY})
	if not lens.trouble.is_empty(): note = lens.trouble
	return out if lens.trouble.is_empty() else {}


func _turn() -> Basis:
	return Basis(Quaternion(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn()).normalized())


# A frame whose normal and tangent meet at this sine, with the binormal Godot derives from them.
func _leaning(sine: float) -> Frame:
	var turn := _turn()
	var n := turn.z
	var t := (turn.x * sine + n * sqrt(1.0 - sine * sine) * (1.0 if rng.randf() < 0.5 else -1.0)).normalized()
	return Frame.new(n, t, n.cross(t).normalized() * (1.0 if rng.randf() < 0.5 else -1.0))


func _sound_frames(count: int) -> Array[Frame]:
	var bevel := Vector3(0, 1, -1).normalized()   # where a triplanar frame would fold flat (render/look_hull_surface.gd)
	var out: Array[Frame] = []
	for n: Vector3 in [Vector3.UP, bevel]: out.append(Frame.new(n, Vector3.RIGHT, n.cross(Vector3.RIGHT)))
	for i in count: out.append(_leaning([1.0, 1.0, 0.3, 0.01, 0.001, 0.0002, 0.00012][i % 7]))
	return out


func _lost_frames(full: bool) -> Array[Frame]:
	var x := Vector3.RIGHT
	# the pilot's own fault first: tangent +X on a normal of +X or -X
	var out: Array[Frame] = [Frame.new(x, x, HOLE), Frame.new(-x, x, HOLE), Frame.new(Vector3.UP, -Vector3.UP, HOLE),
		Frame.new(Vector3.BACK, Vector3.ZERO, HOLE), Frame.new(Vector3.BACK, x, HOLE), Frame.new(Vector3.ZERO, Vector3.ZERO, HOLE)]
	if not full: return out
	for i in 27:   # every axis, edge and corner direction, and no normal at all
		var n := Vector3(i % 3 - 1, i / 3 % 3 - 1, i / 9 - 1).normalized()
		var side := n.cross(Vector3(0.36, 0.48, 0.8)).normalized()
		for t: Vector3 in [n, -n, Vector3.ZERO, side * 1e-4, side]:
			out.append_array([Frame.new(n, t, HOLE), Frame.new(n, t, Vector3.ZERO)])
		for b: Vector3 in [Vector3.ONE * INF, Vector3.ONE * -INF, Vector3.ONE * 1e30, n, -n, side, -side, (n + side) * 0.7]:
			out.append(Frame.new(n, side, b))   # endless, or folded onto the normal, the tangent or between them
		out.append(Frame.new(n, side * 1e30, n.cross(side)))
	out.append(Frame.new(Vector3.ONE * INF, x, HOLE))
	for sine: float in [1e-7, 1e-6, 3.052e-5, 8e-5]:   # 3.052e-5: the widest of the pilot's bad frames after Godot packed them
		for i in 8: out.append(_leaning(sine))
	return out


# ---------------------------------------------------------------- the rows

func _keeps_sound(mat: ShaderMaterial, frames: Array[Frame]) -> bool:
	var plain := _without_guard(mat)
	for f in frames:
		var out := _vertex(mat, f)
		var was := _vertex(plain, f)
		if out.is_empty() or was.is_empty(): return false
		if out["TANGENT"] != f.t or out["BINORMAL"] != f.b:
			note = "normal %s tangent %s became %s" % [f.n, f.t, out["TANGENT"]]
			return false
		for name: String in was:
			if out[name] != was[name]:
				note = "%s moved from %s to %s" % [name, was[name], out[name]]
				return false
	return true


static func _is_frame(n: Vector3, t: Vector3, b: Vector3) -> bool:
	return t.is_finite() and b.is_finite() and absf(t.length() - 1.0) < 1e-5 and absf(b.length() - 1.0) < 1e-5 \
		and absf(t.dot(b)) < 1e-5 and absf(t.dot(n)) < 1e-5 and absf(b.dot(n)) < 1e-5


func _repairs_lost(mat: ShaderMaterial, frames: Array[Frame]) -> bool:
	for f in frames:
		var out := _vertex(mat, f)
		if out.is_empty(): return false
		var n := f.n if f.n.is_finite() and f.n != Vector3.ZERO else Vector3.UP
		var t: Vector3 = out["TANGENT"]
		var b: Vector3 = out["BINORMAL"]
		var piece: bool = mat.get_shader_parameter("wreck_part_space") == true
		var turned: Basis = mat.get_shader_parameter("wreck_normal_to_part") if piece else Basis.IDENTITY
		if not _is_frame(n, t, b) or n.cross(t).dot(b) < 0.999 or not (turned * t).is_equal_approx(out["hull_tp_t"]) \
				or not (turned * b).is_equal_approx(out["hull_tp_b"]):
			note = "normal %s tangent %s binormal %s gave %s, %s, tiles %s, %s" % [f.n, f.t, f.b, t, b, out["hull_tp_t"], out["hull_tp_b"]]
			return false
	return true


func _check_rows() -> void:
	var hull := _skin("meridian")
	rng.seed = 4908
	var sound := _sound_frames(350)
	var lost := _lost_frames(true)
	_row("1 sound frames: %d of them pass through bit for bit" % sound.size(), _keeps_sound.bind(sound), hull, {
		"every frame is rebuilt": {HEAD: "\tif (true) {"},
		"a slightly leaning one is rebuilt": {"sine >= 1e-8": "sine >= 1e-4"}})
	_row("2 lost frames: %d of them come out whole" % lost.size(), _repairs_lost.bind(lost), hull, {
		"the guard is gone": {HEAD: "\tif (false) {"},
		"only the tangent is rebuilt": {REPAIR_B: ""},
		"parallel frames are let by": {"sine >= 1e-8 && ": ""},
		"endless frames are let by": {" && size <= 1e4": ""},
		"folded binormals are let by": {" && along * along >= 0.25 * sine * dot(b, b)": ""},
		"it asks if the frame is bad": {
			"!(sine >= 1e-8 && dot(t, t) >= 1e-6 && dot(b, b) >= 1e-6 && size <= 1e4 && along * along >= 0.25 * sine * dot(b, b))":
			"(sine < 1e-8 || dot(t, t) < 1e-6 || dot(b, b) < 1e-6 || size > 1e4 || along * along < 0.25 * sine * dot(b, b))"},
		"one axis serves every normal": {"abs(frame_n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)": "vec3(0.0, 1.0, 0.0)"},
		"a missing normal is used": {"dot(NORMAL, NORMAL) >= 1e-8 && ": ""},
		"an endless normal is used": {" && dot(NORMAL, NORMAL) <= 1e4": ""},
		"the tiles keep the old frame": {"hull_tp_b = BINORMAL;": "hull_tp_b = vec3(0.0);"}})
	for turn: Basis in [Basis(Vector3(1, 2, 3).normalized(), 0.7), Basis.from_scale(Vector3(1, 1, -1))]:
		var piece := hull.duplicate() as ShaderMaterial
		HULL.set_part_space(piece, Transform3D(turn), turn)
		var what := "mirrored" if turn.determinant() < 0.0 else "turned"
		_row("1 sound frames: a %s piece" % what, _keeps_sound.bind(_sound_frames(40)), piece)
		_row("2 lost frames: a %s piece" % what, _repairs_lost.bind(lost), piece)


# ---------------------------------------------------------------- every shader

func _tex(col: Color) -> ImageTexture:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


func _paint(faction: String, bent := false, extras := {}) -> BaseMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = FACTIONS[faction] + "_hull"
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _tex(Color(0.4, 0.42, 0.45))
	m.normal_enabled = true
	m.normal_texture = _tex(Color(0.5, 0.5, 1.0))
	if not extras.is_empty():
		m.set_meta("extras", extras)
	var fitted := LOOK.fitted(LOOK.hull(m, faction, true), 14.5) as BaseMaterial3D
	if bent:
		fitted.bent_normal_enabled = true
		fitted.bent_normal_texture = _tex(Color(0.5, 0.5, 1.0))
	return fitted


func _skin(faction: String, bent := false, extras := {}) -> ShaderMaterial:
	return SURF.wrap(_paint(faction, bent, extras)) as ShaderMaterial


func _writes(code: String, pattern: String) -> bool:
	var bare := RegEx.create_from_string("//[^\\n]*").sub(code, "", true)
	return RegEx.create_from_string(pattern).search(bare) != null


func _writes_light(code: String) -> bool:
	return _writes(code, "\\bANISOTROPY(?:_FLOW)?\\s*[-+*/]?=(?!=)")


func _writes_coat(code: String) -> bool:
	return _writes(code, "\\bCLEARCOAT(?:_ROUGHNESS)?\\s*[-+*/]?=(?!=)")


func _writes_back(code: String) -> bool:
	return _writes(code, "\\bBACKLIGHT\\s*[-+*/]?=(?!=)")


func _writes_rim(code: String) -> bool:
	return _writes(code, "\\bRIM(?:_TINT)?\\s*[-+*/]?=(?!=)")


func _feat_flags(code: String) -> Array:
	return [_writes_rim(code), _writes_coat(code), _writes_back(code), _writes_light(code)]


func _check_every_shader() -> void:
	var sound := _sound_frames(7)
	var lost := _lost_frames(false)
	var whole := func(mat: ShaderMaterial) -> bool: return _keeps_sound(mat, sound) and _repairs_lost(mat, lost)
	var bank := BUILD_ASSETS.collect_production_shaders()
	var seen := 0
	var aniso_bank := PackedStringArray()
	var dup_labels := PackedStringArray()
	var seen_labels := {}
	var checked_verts := {}
	var bad := PackedStringArray()
	for code: String in bank:
		var lbl := str(bank[code])
		if seen_labels.has(lbl): dup_labels.append(lbl)
		seen_labels[lbl] = true
		if _writes_light(code): aniso_bank.append(lbl)
		if not code.contains("uniform vec4 hull_albedo"): continue
		seen += 1
		var mat := ShaderMaterial.new()
		mat.shader = Shader.new()
		mat.shader.code = code
		if mat.shader.get_shader_uniform_list().is_empty():
			bad.append("%s (compile failed)" % lbl)
			continue
		var frag_at := code.find("void fragment()")
		var vkey := code.substr(0, frag_at) if frag_at > 0 else code
		if checked_verts.has(vkey): continue
		checked_verts[vkey] = true
		note = ""
		if not whole.call(mat): bad.append("%s (%s)" % [lbl, note])
	_check(dup_labels.is_empty(), "3 every shader: zero duplicate shader bank labels (%d) %s" % [dup_labels.size(), dup_labels.slice(0, 3)])
	_check(aniso_bank.is_empty(),
		"3 every shader: zero default bank shaders write ANISOTROPY (%d) %s" % [aniso_bank.size(), aniso_bank.slice(0, 3)])
	_check(seen >= 40 and bad.is_empty(),
		"3 every shader: %d hull exterior bank shaders compile and keep the guard (%d bad) %s" % [seen, bad.size(), bad.slice(0, 3)])
	for trial in [false, true]:
		OS.set_environment(SURF.ENV_STAGE1, "1" if trial else "0")
		for faction: String in FACTIONS:
			for bent in [false, true]:
				var skin := _skin(faction, bent)
				var organic := faction == "chorus"
				var wounded := HULL.damage_material(skin, Transform3D(Basis(Vector3.UP, 0.4), Vector3(1, 2, 3)), {}, 9.5, organic)
				var chunk := HULL.damage_material(skin, Transform3D.IDENTITY, {}, 9.5, organic, true)
				var worn := {"whole": skin, "wounded": wounded, "broken up": chunk}
				bad.clear()
				for what: String in worn:
					note = ""
					if _writes_light(worn[what].shader.code): bad.append("%s (writes ANISOTROPY)" % what)
					elif not whole.call(worn[what]): bad.append("%s (%s)" % [what, note])
				var kind := ("bent" if bent else "plain") + " normal map" + (", Stage 1 trial" if trial else "")
				_check(bad.is_empty(), "3 every shader: %s, %s %s" % [faction, kind, bad.slice(0, 1)])
	OS.unset_environment(SURF.ENV_STAGE1)
	var opt := _paint("meridian")
	opt.anisotropy_enabled = true
	opt.anisotropy = 0.5
	var opt_skin := SURF.wrap(opt) as ShaderMaterial
	var opt_wounded := HULL.damage_material(opt_skin, Transform3D(Basis(Vector3.UP, 0.4), Vector3(1, 2, 3)), {}, 9.5, false)
	var opt_chunk := HULL.damage_material(opt_skin, Transform3D.IDENTITY, {}, 9.5, false, true)
	var opt_worn := {"whole": opt_skin, "wounded": opt_wounded, "broken up": opt_chunk}
	bad.clear()
	for what: String in opt_worn:
		var mat: ShaderMaterial = opt_worn[what]
		var val: Variant = mat.get_shader_parameter("hull_aniso")
		var aniso_ok := (val is float or val is int) and float(val) > 0.0
		var writes_both := _writes_light(mat.shader.code) and mat.shader.code.contains("ANISOTROPY =") and mat.shader.code.contains("ANISOTROPY_FLOW =")
		note = ""
		if not (writes_both and aniso_ok and whole.call(mat)):
			bad.append("%s (writes=%s aniso=%s %s)" % [what, writes_both, str(val), note])
	var opt_wreck_copy := HULL.wreck_copy_shader(opt_wounded.shader)
	if opt_wreck_copy == null or not _writes_light(opt_wreck_copy.code):
		bad.append("wreck_copy (missing ANISOTROPY)")
	else:
		opt_wreck_copy.get_shader_uniform_list()
	_check(bad.is_empty(), "3 every shader: opt-in anisotropy keeps ANISOTROPY, hull_aniso and the guard %s" % [bad.slice(0, 3)])
	var zero_opt := _paint("meridian")
	zero_opt.anisotropy_enabled = true
	zero_opt.anisotropy = 0.0
	var zero_skin := SURF.wrap(zero_opt) as ShaderMaterial
	var zero_dmg := HULL.damage_material(zero_skin, Transform3D.IDENTITY, {}, 9.5, false)
	_check(not _writes_light(zero_skin.shader.code) and not _writes_light(zero_dmg.shader.code),
		"3 every shader: enabled anisotropy at 0.0 omits ANISOTROPY")
	var bare_aniso := ShaderMaterial.new()
	bare_aniso.shader = HULL.shared_shader(HULL.EXTERIOR, "exterior")
	bare_aniso.set_shader_parameter("hull_aniso", 0.5)
	var bare_dmg := HULL.damage_material(bare_aniso, Transform3D.IDENTITY, {}, 9.5, false)
	var bare_val: Variant = bare_dmg.get_shader_parameter("hull_aniso")
	_check(_writes_light(bare_dmg.shader.code) and (bare_val is float or bare_val is int) and float(bare_val) > 0.0 and whole.call(bare_dmg),
		"3 every shader: standalone ShaderMaterial with hull_aniso > 0 keeps ANISOTROPY on damage")
	_check_opt_in_features(whole)


func _check_opt_in_features(whole: Callable) -> void:
	# Issue 4979: all 16 bitmasks produce distinct suffixes and distinct shader texts.
	var suffixes := {}
	var codes := {}
	for mask in 16:
		suffixes[HULL.feature_suffix(mask)] = true
		codes[HULL.exterior_code(false, false, mask)] = true
	_check(suffixes.size() == 16 and codes.size() == 16,
		"3 opt-in features: all 16 bitmasks yield unique suffixes (%d) and shader texts (%d)" % [suffixes.size(), codes.size()])
	# Zero-feature base templates and wrapped zero-feature hull omit RIM, CLEARCOAT, BACKLIGHT and ANISOTROPY everywhere.
	var zero_bad := PackedStringArray()
	for pair in [["EXTERIOR", HULL.EXTERIOR], ["alpha", HULL.exterior_alpha_code()],
		["bent", HULL.exterior_bent_normal_code(false)], ["intact", HULL.intact_code(false)]]:
		if _feat_flags(pair[1]) != [false, false, false, false]:
			zero_bad.append("%s=%s" % [pair[0], str(_feat_flags(pair[1]))])
	var zero_hull := _skin("glasswrights", false, {"authored_look": 1, "coat": 0.0})
	var zero_dmg := HULL.damage_material(zero_hull, Transform3D.IDENTITY, {}, 9.5, false)
	var zero_wreck := HULL.damage_material(zero_hull, Transform3D.IDENTITY, {}, 9.5, false, true)
	var zero_wcopy := HULL.wreck_copy_shader(zero_dmg.shader)
	var zero_cold := DEAD.cold_code(zero_wreck.shader.code)
	for pair in [["zero intact", zero_hull.shader.code], ["zero damage", zero_dmg.shader.code],
		["zero wreck", zero_wreck.shader.code], ["zero wreck copy", zero_wcopy.code], ["zero cold wreck", zero_cold]]:
		if _feat_flags(pair[1]) != [false, false, false, false]:
			zero_bad.append("%s=%s" % [pair[0], str(_feat_flags(pair[1]))])
	# Enabled flags at zero value must also omit all four compile-time writes.
	var ez := StandardMaterial3D.new()
	ez.rim_enabled = true; ez.rim = 0.0
	ez.clearcoat_enabled = true; ez.clearcoat = 0.0
	ez.backlight_enabled = true; ez.backlight = Color(0.0, 0.0, 0.0, 1.0)
	ez.anisotropy_enabled = true; ez.anisotropy = 0.0
	var ez_dmg := HULL.damage_material(ez, Transform3D.IDENTITY, {}, 9.5, false)
	if _feat_flags(ez_dmg.shader.code) != [false, false, false, false]:
		zero_bad.append("enabled_zero=%s" % [str(_feat_flags(ez_dmg.shader.code))])
	_check(zero_bad.is_empty() and whole.call(zero_hull) and whole.call(zero_dmg) and whole.call(zero_wreck),
		"3 opt-in features: zero-feature intact/damage/wreck/cold paths omit RIM/CLEARCOAT/BACKLIGHT/ANISOTROPY %s" % [zero_bad])
	# Faction feature parity: [rim, coat, back, aniso] across intact, damage, fixed wreck and wreck copy.
	var expect := [
		["sunward", {}, [true, false, false, false]],
		["glasswrights", {}, [false, true, false, false]],
		["meridian", {}, [true, true, false, false]],
		["chorus", {}, [true, true, true, false]],
		["eclipse", {"authored_look": 1, "coat": 0.0}, [true, false, false, false]],
	]
	var fac_bad := PackedStringArray()
	for row in expect:
		var skin := _skin(row[0], false, row[1])
		var organic: bool = row[0] == "chorus"
		var dmg := HULL.damage_material(skin, Transform3D.IDENTITY, {}, 9.5, organic)
		var wreck := HULL.damage_material(skin, Transform3D.IDENTITY, {}, 9.5, organic, true)
		var wcopy := HULL.wreck_copy_shader(dmg.shader)
		for pair in [["intact", skin.shader.code], ["dmg", dmg.shader.code], ["wreck", wreck.shader.code], ["wcopy", wcopy.code]]:
			if _feat_flags(pair[1]) != row[2]:
				fac_bad.append("%s/%s got=%s want=%s" % [row[0], pair[0], str(_feat_flags(pair[1])), str(row[2])])
		if row[0] == "glasswrights" and not dmg.shader.code.contains(HULL.GLASS_COAT_LINE):
			fac_bad.append("glasswrights missing GLASS_COAT_LINE")
	_check(fac_bad.is_empty(), "3 opt-in features: faction feature parity across intact/damage/wreck %s" % [fac_bad.slice(0, 4)])
	# All 4 enabled together + standalone ShaderMaterial promotion.
	var full := _paint("meridian")
	full.backlight_enabled = true; full.backlight = Color(0.3, 0.1, 0.08)
	full.anisotropy_enabled = true; full.anisotropy = 0.5
	var full_skin := SURF.wrap(full) as ShaderMaterial
	var full_dmg := HULL.damage_material(full_skin, Transform3D.IDENTITY, {}, 9.5, false)
	var full_wreck := HULL.damage_material(full_skin, Transform3D.IDENTITY, {}, 9.5, false, true)
	var full_wcopy := HULL.wreck_copy_shader(full_dmg.shader)
	var full_ok := true
	for m in [full_skin, full_dmg, full_wreck]:
		full_ok = full_ok and _feat_flags(m.shader.code) == [true, true, true, true] and not m.shader.get_shader_uniform_list().is_empty() and whole.call(m)
	full_ok = full_ok and full_wcopy != null and _feat_flags(full_wcopy.code) == [true, true, true, true] and not full_wcopy.get_shader_uniform_list().is_empty()
	var bare_all := ShaderMaterial.new()
	bare_all.shader = HULL.shared_shader(HULL.EXTERIOR, "exterior")
	bare_all.set_shader_parameter("hull_rim", 0.2)
	bare_all.set_shader_parameter("hull_coat", 0.3)
	bare_all.set_shader_parameter("hull_back", Color(0.2, 0.1, 0.1))
	bare_all.set_shader_parameter("hull_aniso", 0.4)
	var bare_all_dmg := HULL.damage_material(bare_all, Transform3D.IDENTITY, {}, 9.5, false)
	full_ok = full_ok and _feat_flags(bare_all_dmg.shader.code) == [true, true, true, true] and not bare_all_dmg.shader.get_shader_uniform_list().is_empty()
	_check(full_ok, "3 opt-in features: enabled RIM/CLEARCOAT/BACKLIGHT/ANISOTROPY restore cleanly on intact, damage, wreck and standalone paths")


func _run() -> void:
	OS.unset_environment(SURF.ENV_TOGGLE)
	OS.set_environment(SURF.ENV_STAGE1, "0")
	_check_rows()
	_check_every_shader()
	_check(logger.errors.is_empty(), "4 it compiles: no engine or shader error (%d) %s" % [logger.errors.size(), logger.errors.slice(0, 3)])
	var clean := logger.errors.size()
	print("The shader errors below are planted")   # get_rid(): Godot reads a shader text only when it is asked for
	_with_text(_skin("meridian"), {"void vertex() {": "void vertex() {\n\tTANGENT = 4908;"}).shader.get_rid()
	_check(logger.errors.size() > clean, "4 it compiles: a planted GLSL mistake is seen")
	await process_frame
	FX.clear_static()
	STATIC_CACHES.clear_all()
	OS.remove_logger(logger)
	print("PT10_HULL_TANGENT_NAN_GUARD %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
