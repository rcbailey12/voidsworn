extends SceneTree
# Issue 4438 (Playtest 9 note 002: a derelict pile of Eclipse plates glowed lavender). Dead wreckage of all six factions is
# charred, ashen and dimmer than a live ship, wherever its finish comes from.
#   1. A burnt hulk (assets/ships/a4_props.gd derelict): scorch patches, saturation cap, luminance band, live paint untouched.
#   2. A real kit pile (world/blocker_visuals.gd hulk_fallback, the prop in the note): the same on every surface it draws.
#   3. The shader wrecks (render/dead_wreck.gd) and drifting scraps (world/world_living.gd): one shared cap, and it compiles.
#   4. render/look_rim.gd: piles and pieces take the dim front fill, never none, never the rims; live hulls and hulks as before.
# The floor: Eclipse obsidian holds R421's 0.04 where its paint allows. The rest hold the wreck band's 0.005, because R425 (a
# wreck is never lighter than 60 percent of its live paint) and the Chorus ceiling of 0.03 forbid 0.04 for them. A dark
# texture that cannot reach its floor (D20_23) stays ashen and off black instead.
# Run: godot --headless --path godot --script res://fx/test/wreck_material_parity_pt9_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const LOOK := preload("res://render/look.gd")
const RIM := preload("res://render/look_rim.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const BV := preload("res://world/blocker_visuals.gd")
const LIVING := preload("res://world/world_living.gd")
const WS := preload("res://world/world_shaders.gd")
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const VIVID := [Color(0.55, 0.2, 0.95), Color(0.1, 0.85, 0.95), Color(0.95, 0.7, 0.1), Color(0.8, 0.15, 0.08), Color(0.9, 0.9, 0.95)]
# Linear means of D20_23, the one Eclipse hulk (its base and parts maps), then dark violet plate and Hullbreaker rust
const DARK := [Vector3(0.0069, 0.0038, 0.0139), Vector3(0.0084, 0.0049, 0.0158), Vector3(0.0212, 0.0123, 0.0482), Vector3(0.02, 0.004, 0.003)]
const RIMS := LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER


class ErrorLog extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()
	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, type: int,
			_traces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING: return
		lock.lock()
		rows.append(rationale if rationale != "" else code)
		lock.unlock()


var failures := 0
var errors := ErrorLog.new()


func _init() -> void:
	GUARD.arm(self, "wreck_material_parity_pt9_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAIL: ") + what)
	if not ok:
		failures += 1


func _run() -> void:
	OS.add_logger(errors)
	for fac: String in FACTIONS:
		_hulks(fac)
		_pile(fac)
	_tints()
	_shaders()
	_scraps()
	_front_fill()
	await process_frame
	OS.remove_logger(errors)
	_check(errors.rows.is_empty(), "no script or shader error %s" % str(errors.rows.slice(0, 3)))
	print("wreck_material_parity_pt9_check: %s" % ("PASS" if failures == 0 else "FAIL"))
	quit(0 if failures == 0 else 1)


func _sat(c: Vector3) -> float:
	var hi := c[c.max_axis_index()]
	return (hi - c[c.min_axis_index()]) / maxf(hi, 1e-9)


# the linear albedo a material's mean texel lights with
func _paint(b: BaseMaterial3D) -> Vector3:
	var m := DEAD.texture_mean(b).srgb_to_linear()
	var t := b.albedo_color.srgb_to_linear()
	return Vector3(m.r * t.r, m.g * t.g, m.b * t.b)


func _luma(c: Vector3) -> float:
	return c.dot(Vector3(0.2126, 0.7152, 0.0722))


# What is still alive about one wreck material, or "".
func _alive(m: Material, src: BaseMaterial3D, floor_y: float, ceiling: float) -> String:
	var b := m as BaseMaterial3D
	if b == null or not DEAD.is_dead_material(b):
		return "not a dead material"
	var burn := b.detail_albedo as NoiseTexture2D
	if not b.detail_enabled or b.detail_blend_mode != BaseMaterial3D.BLEND_MODE_MUL or burn == null:
		return "no scorch"
	if burn.color_ramp.offsets[1] < 0.4 or burn.color_ramp.colors[0].srgb_to_linear().get_luminance() > A4P.SCORCH_MAX_MUL + 0.02:
		return "faint scorch"
	if b.normal_enabled and b.detail_normal != b.normal_texture:
		return "scorch flattens the relief"
	var c := _paint(b)
	var y := _luma(c)
	if _sat(c) > DEAD.CHROMA_MAX + 0.01:
		return "saturation %.2f" % _sat(c)
	if y > ceiling + 1e-3 or y < floor_y - 1e-3:
		return "luminance %.4f outside %.3f to %.3f" % [y, floor_y, ceiling]
	if y > maxf(_luma(_paint(src)), floor_y) + 1e-4:
		return "lighter than its live paint"
	return ""


func _hulks(fac: String) -> void:
	var band := A4P.OBSIDIAN_BAND if fac == "eclipse" else DEAD.hulk_band(fac)
	var bad: Array[String] = []
	for tint: Color in VIVID:
		var src := StandardMaterial3D.new()
		src.albedo_color = tint
		src.normal_enabled = true
		src.normal_texture = PlaceholderTexture2D.new()
		var why := _alive(A4P.derelict(src, fac), src, band.x, band.y)
		if why != "":
			bad.append("%s: %s" % [tint.to_html(false), why])
		if src.albedo_color != tint or src.detail_enabled or DEAD.is_dead_material(src):
			bad.append("the live paint changed")
	for mean: Vector3 in DARK:   # textured paint darker than the band
		var src := StandardMaterial3D.new()
		var img := Image.create(8, 8, false, Image.FORMAT_RGBF)
		img.fill(Color(mean.x, mean.y, mean.z).linear_to_srgb())
		src.albedo_texture = ImageTexture.create_from_image(img)
		var why := _alive(A4P.derelict(src, fac), src, DEAD.NOT_BLACK, band.y)
		if why != "":
			bad.append("texture %s: %s" % [str(mean), why])
	_check(bad.is_empty(), "%s hulks are charred and ashen from any paint %s" % [fac, "; ".join(bad)])


func _pile(fac: String) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4438
	var host := Node3D.new()
	root.add_child(host)
	var pile := BV.hulk_fallback(host, Vector3.ZERO, rng, fac)
	var bad: Array[String] = []
	var seen := 0
	var live_sat := 0.0
	var dead_sat := 0.0
	for mi: MeshInstance3D in pile.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i) as BaseMaterial3D
			var m := mi.get_active_material(i)
			# a kit surface already darker than the band's floor cannot be lifted by a tint: its live paint is its floor
			var why := _alive(m, src, minf(DEAD.hulk_band(fac).x, _luma(_paint(src))), DEAD.hulk_band(fac).y)
			if why != "" and why not in bad:
				bad.append(why)
			seen += 1
			live_sat = maxf(live_sat, _sat(_paint(src)))
			dead_sat = maxf(dead_sat, _sat(_paint(m as BaseMaterial3D)))
			if src.detail_enabled or DEAD.is_dead_material(src):
				bad.append("the shared kit changed")
	_check(bad.is_empty() and seen >= 9, "%s kit pile: %d surfaces charred, saturation %.2f live to %.2f dead %s" % [fac, seen,
		live_sat, dead_sat, "; ".join(bad)])
	if fac == "eclipse":   # the control: the old rule only scaled the paint, which keeps its saturation
		_check(live_sat > DEAD.CHROMA_MAX * 2.0, "the Eclipse kit is vivid enough to fail this check without the cap (%.2f)" % live_sat)
	host.free()


# Any texture, tint and band, put through the rule twice as derelict() does.
func _tints() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 44382
	var vivid := 0
	var dark := 0
	var lit := 0
	var moved := 0
	for i in 4000:
		var hi := pow(10.0, rng.randf_range(-2.0, 0.0))
		var m := Vector3(rng.randf_range(0.2, 1.0), rng.randf_range(0.2, 1.0), rng.randf_range(0.2, 1.0)) * hi
		var empty := i % 4 == 0
		if empty:
			m[i / 4 % 3] = 0.0
		var mean := Color(m.x, m.y, m.z).linear_to_srgb()
		var band: Vector2 = [DEAD.HULK_BAND, DEAD.CHORUS_HULK_BAND, A4P.OBSIDIAN_BAND, DEAD.SCRAP_BAND][rng.randi() % 4]
		var tint := Color.WHITE if i % 2 == 0 else Color(rng.randf_range(0.4, 1.0), rng.randf_range(0.4, 1.0), rng.randf_range(0.4, 1.0))
		var once := DEAD.into_band(tint, mean, band)
		var twice := DEAD.into_band(once, mean, band)
		var t := twice.srgb_to_linear()
		var c := m * Vector3(t.r, t.g, t.b)
		vivid += int(not empty and _sat(c) > DEAD.CHROMA_MAX + 0.01)
		dark += int(_luma(c) < minf(DEAD.NOT_BLACK, _luma(m) * DEAD.DARK_KEEP) * 0.98 and _luma(c) < DEAD.effective_luma(mean, tint) * 0.98)
		lit += int(_luma(c) > band.y + 1e-3)
		moved += int(not empty and absf(once.r - twice.r) + absf(once.g - twice.g) + absf(once.b - twice.b) > 0.01)
	_check(vivid + dark + lit + moved == 0, "4000 textures and tints: %d vivid, %d crushed to black, %d over the band, %d moved by a second pass" % [
		vivid, dark, lit, moved])


func _shaders() -> void:
	var made := DEAD.cold_code("shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.5, 0.2, 0.9); }\n")
	var board := DEAD.cold_code(LIVING.WRECK_SHADER.replace("%NOISE%", WS.NOISE))
	for pair in [["a hull chunk's", made], ["a board wreck's", board]]:
		var code: String = pair[1]
		var sh := Shader.new()
		sh.code = code
		var names := sh.get_shader_uniform_list().map(func(u): return u["name"])
		_check(code.count("vec3 dead_ash(") == 1 and code.rfind("dead_ash(ALBEDO") > code.rfind("dead_wreck_limits.z")
			and DEAD.LIMITS in names, "%s shader caps saturation in the cold rule, once, and builds" % pair[0])


func _scraps() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4438
	var worst := 0.0
	var drift := 0.0
	for i in 2000:
		var paint := Vector3(rng.randf_range(0.002, 1.0), rng.randf_range(0.002, 1.0), rng.randf_range(0.002, 1.0))
		worst = maxf(worst, maxf(_sat(LIVING.cold_scrap_albedo(paint)), _sat(DEAD.ash(paint))))
		drift = maxf(drift, absf(_luma(DEAD.ash(paint)) - _luma(paint)))
	_check(worst <= DEAD.CHROMA_MAX + 1e-3 and drift < 1e-4,
		"any paint ends at most %.2f saturated and the cap alone never darkens it (worst %.3f, drift %.5f)" % [DEAD.CHROMA_MAX, worst, drift])
	# single texels with an empty channel, as the shipped Glasswright and Sunward maps have
	var texels: Array[String] = []
	for paint: Vector3 in [Vector3(0.25, 0.167, 0.0), Vector3(0.254, 0.0, 0.216), Vector3(0.1, 0.02, 0.0), Vector3(0.004, 0.004, 0.0),
			Vector3(0.0, 0.0, 0.3), Vector3(1.0, 0.0, 0.0)]:
		var c: Vector3 = LIVING.cold_scrap_albedo(paint)
		if c[c.min_axis_index()] <= 0.0 or _luma(c) < 0.2 * minf(_luma(paint), 0.1) or _luma(c) > _luma(paint) + 1e-6 or _sat(c) > DEAD.CHROMA_MAX + 1e-3:
			texels.append("%s to %s" % [str(paint), str(c)])
	_check(texels.is_empty() and not LIVING.SCRAP_COLD.contains("room"), "a scrap texel with an empty channel goes grey, never black %s" % "; ".join(texels))
	for fac: String in FACTIONS:
		var least := 1.0
		var seen := 0
		for entry: Dictionary in LIVING.faction_wreck_pieces(fac):
			for i in (entry["mesh"] as Mesh).get_surface_count():
				var live := _paint((entry["mesh"] as Mesh).surface_get_material(i) as BaseMaterial3D)
				least = minf(least, _luma(LIVING.cold_scrap_albedo(live)) / _luma(live) if _luma(live) < 0.05 else 1.0)
				seen += 1
		_check(seen > 0 and least > 0.4, "%s scraps go ashen, not black (dark paint keeps %.0f%% of its light)" % [fac, least * 100.0])


func _box(meta: String, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	mi.material_override = m
	if meta != "":
		mi.set_meta(meta, true)
	root.add_child(mi)
	return mi


func _front_fill() -> void:
	var rim: DirectionalLight3D = RIM.new()
	var front: DirectionalLight3D = RIM.new()
	front.set("front", true)
	root.add_child(rim)
	root.add_child(front)
	_check(front.get_child_count() == 0, "a battle with no loose wreckage has no extra light")
	var bad: Array[String] = []
	var parts: Array[Node] = []
	for fac: String in FACTIONS:
		var plain := StandardMaterial3D.new()
		plain.albedo_texture = PlaceholderTexture2D.new()
		plain.set_meta("albedo_mean", Color(0.5, 0.5, 0.5))
		var paint := LOOK.hull(plain.duplicate() as StandardMaterial3D, fac)   # it dresses the material it is given
		var cold := DEAD.cold(paint, fac)
		for row in [["", paint, 0], ["", cold, LOOK.FRONT_LAYER], ["hulk_faction", cold, LOOK.FRONT_LAYER],
				["solid_derelict", cold, RIM.WRECK_FRONT_LAYER], ["wreck_piece", cold, RIM.WRECK_FRONT_LAYER],
				["wreck_piece", plain, RIM.WRECK_FRONT_LAYER]]:
			var mi := _box(row[0], row[1])
			parts.append(mi)
			for light in [rim, front, rim]:
				light.call("_mark", mi)
			var live: bool = row[1] == paint
			if mi.layers & (LOOK.FRONT_LAYER | RIM.WRECK_FRONT_LAYER) != row[2] or (not live and mi.layers & RIMS != 0) \
					or (live and fac != "glasswrights" and mi.layers & RIMS == 0):
				bad.append("%s '%s' on layers %d" % [fac, row[0], mi.layers])
	_check(bad.is_empty(), "piles and pieces take the dim front fill, hulks the full one, live hulls their rims %s" % "; ".join(bad))
	var dim := front.get_node_or_null("WreckFront") as DirectionalLight3D
	_check(dim != null and front.get_child_count() == 1 and rim.get_child_count() == 0, "one dim front light, on the front fill only")
	if dim != null:
		var even := true
		for radius: float in [26.0, 60.0, 170.0]:
			front.call("_update_front_for_radius", radius)
			even = even and dim.light_energy > 0.0 and is_equal_approx(dim.light_energy, front.light_energy * RIM.WRECK_FRONT_SHARE)
		front.call("set_landmark", Color(1.0, 0.5, 0.2), 1.0, 0.0)
		_check(even and dim.light_color == front.light_color and RIM.WRECK_FRONT_SHARE <= 0.6 and RIM.WRECK_FRONT_SHARE >= 0.3
			and front.light_cull_mask & RIM.WRECK_FRONT_LAYER == 0,
			"it follows the front fill's camera distance and landmark colour at %.0f%%" % (RIM.WRECK_FRONT_SHARE * 100.0))
	for n in parts + [rim, front]:
		n.free()
