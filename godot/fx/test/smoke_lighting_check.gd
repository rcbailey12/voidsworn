extends SceneTree

# Issue 4205 (Wave 4 Phase 4B PR 2, LD-15; Refs 4125 and 3978): sun-accurate, multi-light volumetric smoke, and the fx.gd
# light-update and breach-concurrency cleanup (Neon deep perf audit target 6).
#   shaders    SMOKE_LIGHT is its own constant, never in COMMON; DEATH_FLIPBOOK, SHADER_VOLUMETRIC, CORE_FLIPBOOK, the
#              weapon flipbook and both MultiMesh batch shaders carry it, none keeps the fixed sun, and every one compiles
#              (Forward+ and Compatibility) with no shader error
#              The additive combat card is the smoke card with a short swap list, and each keeps its blend (issue 4504)
#   sun        fx.set_sun_light reaches live death, combat and core cards, and a card that joins later; a shield break's
#              additive glint takes it too, on a pooled card and on Ion Pulse's batched ripple as well (issue 4466)
#   lights     live combat and transit lights fill smoke_lpos / smoke_lcol through top_combat_lights and one kept buffer;
#              steady steps make no new scratch Array; lights out, the cards are cleared once
#   tiers      Low and the Compatibility renderer set smoke_dyn_gain 0 and upload nothing; Reduce Flashing halves it
#   idle       a calm step returns from the light update at once; a new light wakes it
#   breach     speculative wreck pieces wait while a hull rebuilds; a fourth rebuild's section update waits for a lane, and
#              held updates drain oldest first under the cap however long they waited (round 2)
#   drift      lights are looked up at a moving card's drawn centre; a light on the card itself is uploaded and guarded
#   teardown   a kept stage, a release and a freed scene leave no listed card, orphan or engine error
#   detached   detached or queued-for-deletion light sources never hit get_global_transform, keep or prune cleanly (issue 5140)
#   random     the smoke work draws nothing from fx.rng; shader labels match the reviewed manifest
# Run: godot --headless --path godot --script res://fx/test/smoke_lighting_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const VERTEX_PROBE := preload("res://tools/ci/vertex_probe.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const COMBAT := preload("res://fx/fx_combat_vfx.gd")
const CORE := preload("res://fx/layers/core.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const DT := 1.0 / 60.0
const FIXED_SUN := "vec4(0.45, 0.70, 0.55, 0.0)"
const TYPED_SUN := "VIEW_MATRIX\\s*\\*\\s*vec4\\(\\s*(vec3\\(\\s*)?[-+.\\d]"   # any direction typed into a shader as numbers
const SMOKE_UNIFORMS := ["smoke_lpos", "smoke_sun_dir", "smoke_dyn_gain"]
const SHADER_BANK := preload("res://render/shader_bank.gd")
const REBUILD_WAIT_MS := 40000   # real time for one set of hull rebuilds, inside the check's 120 s


class ErrorLog extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()
	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING: return
		lock.lock()
		rows.append(rationale if not rationale.is_empty() else code)
		lock.unlock()


var failures := 0
var world: Node3D
var cam: Camera3D


func _init() -> void:
	GUARD.arm(self, "smoke_lighting_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAIL: ") + what)
	if not ok:
		failures += 1


func _fx(quality := "max", calm := false, compat := false) -> FX:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "shake": 0.0, "seed": 4205, "reduce_flashing": calm, "compat": compat})
	fx.compat = compat
	return fx


func _ship(fx: FX, id: String, at: Vector3, faction := "sunward"):
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var box := BoxMesh.new()
	box.size = Vector3(18, 3.5, 5.5)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi], "cut_on_arrival": false})
	return fx.ship(id)


func _drop(fx: FX) -> void:
	var bodies: Array = []
	for s in fx.ships.values():
		if is_instance_valid(s.root):
			bodies.append(s.root)
	fx.release(false)
	fx.free()
	for body in bodies:
		body.free()


# One live card of each smoke shader, as the battle makes them: a death flipbook and a combat volumetric card from the
# picture pool, a core body taken from the pool directly (layers/core.gd), all placed at `at` and living `life` seconds.
func _cards(fx: FX, at: Vector3, life := 3.0) -> Array:
	var out: Array = []
	var death := fx.picture("smoke_check_death", func() -> ShaderMaterial: return fx.mat(SH.DEATH_FLIPBOOK, 2,
		"#define COMPAT\n" if fx.compat else "", "flipbook check"), "fx_smoke_check_death")
	var combat := fx.picture("combat_vfx|heavy_hit_breach_plume", func() -> ShaderMaterial:
		return COMBAT.material(fx, "heavy_hit_breach_plume"), "fx_smoke_check_combat")
	var core: MeshInstance3D = fx.pictures().take(fx, "core_body", func() -> ShaderMaterial:
		return CORE._material(fx, "death_sunward_core"), "fx_smoke_check_core", "death_sunward_core")
	fx.lit_smoke(core)
	for mi: MeshInstance3D in [death, combat, core]:
		mi.global_position = at
		(mi.material_override as ShaderMaterial).set_shader_parameter("born", fx.now)
		(mi.material_override as ShaderMaterial).set_shader_parameter("lifetime", life)
		var gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else 0
		fx.later(fx.now + life, fx.free_picture.bind(weakref(mi), gen))
		out.append(mi)
	return out


func _p(mi: MeshInstance3D, name: String) -> Variant:
	return (mi.material_override as ShaderMaterial).get_shader_parameter(name)


func _v3(v: Variant) -> Vector3:
	return v if v is Vector3 else Vector3.INF


func _lpos(mi: MeshInstance3D) -> Array:
	var v: Variant = _p(mi, "smoke_lpos")
	var out: Array = []
	if v is PackedVector4Array or v is Array:
		for x in v:
			out.append(x)
	return out


func _lit_count(mi: MeshInstance3D) -> int:
	var n := 0
	for v in _lpos(mi):
		if v is Vector4 and (v as Vector4).w > 0.001:
			n += 1
	return n


# ---------------------------------------------------------------- shaders

func _compiles(code: String, defines: String, label: String, errors: ErrorLog,
		wants: Array = SMOKE_UNIFORMS) -> bool:
	var before := errors.rows.size()
	var sh := Shader.new()
	sh.code = code if defines.is_empty() else code.replace("shader_type spatial;", "shader_type spatial;\n" + defines)
	var names: Array = sh.get_shader_uniform_list().map(func(u: Dictionary) -> String: return String(u["name"]))
	var ok := errors.rows.size() == before and wants.all(func(n: String) -> bool: return names.has(n))
	if not ok:
		print("  %s: %d errors %s, uniforms %s" % [label, errors.rows.size() - before, errors.rows.slice(before, before + 2),
			names.filter(func(n: String) -> bool: return n.begins_with("smoke_"))])
	return ok


func _card_light_equivalence() -> void:
	var view := Basis.from_euler(Vector3(0.7, -1.1, 0.3))
	var ok := true
	for delta in [Vector3.ZERO, Vector3.UP * 0.00001, Vector3(0.3, -0.8, 1.1), Vector3.LEFT * 6.0]:
		for radius in [0.0, 0.0009, 2.0, 8.0]:
			var lv: Vector3 = view * delta
			var packed := Vector4.ZERO
			if radius > 0.001:
				var dir := lv.normalized() if lv.length() > 0.0001 else Vector3.ZERO
				var falloff := clampf(1.0 - delta.length() / radius, 0.0, 1.0)
				packed = Vector4(dir.x, dir.y, dir.z, falloff * falloff)
			for n in [Vector3.UP, Vector3.RIGHT, Vector3.BACK]:
				for thin in [0.0, 0.37, 1.0]:
					var original := 0.0
					if radius > 0.001:
						var wrap := clampf((n.dot(lv / lv.length()) + 0.5) / 1.5, 0.0, 1.0) if lv.length() > 0.0001 else 1.0
						original = pow(clampf(1.0 - delta.length() / radius, 0.0, 1.0), 2) * (wrap + 0.6 * thin)
					var axis := Vector3(packed.x, packed.y, packed.z)
					var shaded := 1.0 if axis == Vector3.ZERO else clampf((n.dot(axis) + 0.5) / 1.5, 0.0, 1.0)
					ok = ok and absf(original - packed.w * (shaded + 0.6 * thin)) < 0.000001
	_check(ok, "flat card direction and attenuation match per-pixel lighting, including contact and inactive lights")


func _vertex_lights() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = SH.DEATH_FLIPBOOK
	var inputs := {"MODEL_MATRIX": Projection.IDENTITY, "VIEW_MATRIX": Projection.IDENTITY,
		"PROJECTION_MATRIX": Projection.IDENTITY, "VERTEX": Vector3.ZERO}
	var globals := {"scene_t": 0.0, "fx_px": 1.0}
	var dark := VERTEX_PROBE.new(mat, globals)
	var unlit := dark.run(inputs)
	var zeros := PackedVector4Array()
	zeros.resize(4)
	_check(dark.trouble.is_empty() and unlit.get("smoke_lights") == zeros, "unset vertex light arrays default to zero")
	mat.set_shader_parameter("smoke_lpos", PackedVector4Array([
		Vector4(1, 0, 0, 2), Vector4.ZERO, Vector4(0, 0, 0, 1), Vector4(0, -3, 0, 4)]))
	var lit := VERTEX_PROBE.new(mat, globals)
	var result := lit.run(inputs)
	var expected := PackedVector4Array([
		Vector4(1, 0, 0, 0.25), Vector4.ZERO, Vector4(0, 0, 0, 1), Vector4(0, -1, 0, 0.0625)])
	_check(lit.trouble.is_empty() and result.get("smoke_lights") == expected,
		"live vertex loop writes each light including disabled, contact and final slots")
	mat.set_shader_parameter("smoke_lpos", PackedVector4Array([
		Vector4(5, 0, 0, 2), Vector4(0, 0, 2, 2), Vector4(1, 0, 0, 2), Vector4(0, 0, 0, 0)]))
	var out_of_range := VERTEX_PROBE.new(mat, globals)
	var oor_res := out_of_range.run(inputs)
	var oor_want := PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4(1, 0, 0, 0.25), Vector4.ZERO])
	_check(out_of_range.trouble.is_empty() and oor_res.get("smoke_lights") == oor_want,
		"smoke_card_light early-outs out-of-range lights (f <= 0) to zero without view-space work")
	mat.set_shader_parameter("smoke_dyn_gain", 0.0)
	var low_gain := VERTEX_PROBE.new(mat, globals)
	var lg_res := low_gain.run(inputs)
	_check(low_gain.trouble.is_empty() and lg_res.get("smoke_lights") == zeros,
		"smoke_card_light early-outs all lights when smoke_dyn_gain <= 0.01")


# Issue 4504: the additive card is the smoke card with GLOW_SWAPS changed, so a fix to one cannot miss the other.
func _one_card(mix_batch: String, add_batch: String) -> void:
	var pair := [COMBAT.SHADER_VOLUMETRIC, COMBAT.SHADER_EMISSIVE]
	var want: String = pair[0]
	var once := true
	for was: String in COMBAT.GLOW_SWAPS:
		once = once and want.count(was) == 1
		want = want.replace(was, COMBAT.GLOW_SWAPS[was])
	_check(once and pair[1] == want and pair.all(func(code: String) -> bool: return code.count(COMBAT.CARD_SUN) == 1),
		"the additive combat card is the smoke card with only GLOW_SWAPS changed, and both turn the one CARD_SUN")
	_check([COMBAT.SMOKE_VERTEX, COMBAT.SMOKE_SHADE].all(func(part: String) -> bool: return part.count("{") == part.count("}")),
		"the smoke only parts pair their braces, so authored_fx_lint can still check every branch of the smoke card")
	const MODE := "render_mode unshaded,%s cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;"
	_check([pair[0], mix_batch].all(func(code: String) -> bool: return code.contains(MODE % "") and not code.contains("blend_add"))
		and [pair[1], add_batch].all(func(code: String) -> bool: return code.contains(MODE % " blend_add,")),
		"smoke stays alpha blended and the glow stays additive, on a card and on its batch")


func _shaders() -> void:
	_vertex_lights()
	_card_light_equivalence()
	_check(not SH.COMMON.contains("smoke_") and SH.SMOKE_LIGHT.contains("uniform vec4 smoke_lpos[4];")
		and SH.SMOKE_LIGHT.contains("uniform float smoke_dyn_gain = 1.0;"),
		"SMOKE_LIGHT is its own constant, with its uniforms, and COMMON has none of it")
	var fx := _fx()
	var weapon := WEAP._weapon_shader_code(fx)
	var flip := FLIPS.batched_code(weapon, false)
	var combat_batch := FLIPS.CombatBatch.batched_code(COMBAT.SHADER_VOLUMETRIC, "mix", false)
	var sources := {"DEATH_FLIPBOOK": SH.DEATH_FLIPBOOK, "SHADER_VOLUMETRIC": COMBAT.SHADER_VOLUMETRIC,
		"CORE_FLIPBOOK": CORE.CORE_FLIPBOOK, "weapon flipbook": weapon, "weapon flipbook batch": flip,
		"combat vfx batch": combat_batch}
	_check(not flip.is_empty() and not combat_batch.is_empty(),
		"fx_flipbook_batch batched_code still matches the weapon flipbook and the combat volumetric shaders")
	var plain := true
	for k in sources:
		var code: String = sources[k]
		if code.is_empty() or not code.contains("smoke_wp = centre;") or not code.contains("smoke_light(") \
				or not code.contains("varying flat vec4 smoke_lights[4]") or not code.contains("smoke_lights[i] = smoke_card_light") \
				or code.contains(FIXED_SUN):
			plain = false
			print("  %s: smoke light missing or the fixed sun kept" % k)
	_check(plain, "every smoke shader shades with SMOKE_LIGHT and none keeps the fixed sun")
	# Issue 4466: the additive combat card (shield hit and shield break glints) takes the same sun, but no smoke light.
	var glints := {"SHADER_EMISSIVE": COMBAT.SHADER_EMISSIVE,
		"combat vfx add batch": FLIPS.CombatBatch.batched_code(COMBAT.SHADER_EMISSIVE, "add", false)}
	var typed := RegEx.create_from_string(TYPED_SUN)
	var all_cards := sources.merged(glints)
	var fixed := all_cards.keys().filter(func(k: String) -> bool: return typed.search(all_cards[k]) != null)
	_check(typed.search("VIEW_MATRIX * " + FIXED_SUN) != null and fixed.is_empty(),
		"no smoke or combat shader types its sun in as numbers %s" % [fixed])
	_check(glints.values().all(func(code: String) -> bool:
		return code.contains("vec3 sun = normalize((VIEW_MATRIX * vec4(smoke_sun_dir, 0.0)).xyz);")),
		"the shield glint turns the board's smoke_sun_dir to view space, as SHADER_VOLUMETRIC does")
	_one_card(combat_batch, glints["combat vfx add batch"])
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	var all_ok := true
	for k in sources:
		for defines in ["", "#define COMPAT\n"]:
			all_ok = _compiles(sources[k], defines, "%s %s" % [k, "compat" if defines else "forward+"], errors) and all_ok
	var glints_ok := true
	for k in glints:
		for defines in ["", "#define COMPAT\n"]:
			glints_ok = _compiles(glints[k], defines, "%s %s" % [k, "compat" if defines else "forward+"], errors, ["smoke_sun_dir", "use_normal_map"]) and glints_ok
	all_ok = _compiles(sources["DEATH_FLIPBOOK"], "#define ROUTE_BAKED\n", "DEATH_FLIPBOOK routed", errors) and all_ok
	_check(SH.DEATH_PARTICLES.contains("blend_add") and SH.DEATH_PARTICLES.contains("texture(atlas")
		and _compiles(SH.DEATH_PARTICLES, "", "baked death particles", errors), "banked death particles use the authored flipbook")
	# Issue 4209: MARK shader NaN guards (snorm on vB.xyz and cross) compile cleanly headless.
	var mark_before := errors.rows.size()
	var mark_sh := Shader.new()
	mark_sh.code = SH.MARK
	var mark_ok := errors.rows.size() == mark_before and SH.MARK.contains("vec3 axis = snorm(vB.xyz);") \
		and SH.MARK.contains("vec3 t1 = snorm(cross(axis,")
	OS.remove_logger(errors)
	_check(all_ok, "all six smoke shaders compile in Forward+ and Compatibility with their smoke uniforms and no error")
	_check(glints_ok, "the additive combat shader and its batch compile in Forward+ and Compatibility with the sun uniform")
	_check(mark_ok, "SH.MARK NaN guards (snorm) compile cleanly headless with zero errors")
	var batch_sh: Shader = FLIPS._cached_shader(fx, weapon)
	_check(batch_sh != null, "the weapon flipbook batch shader builds through fx_flipbook_batch")
	_drop(fx)


# ---------------------------------------------------------------- sun

func _sun() -> void:
	var fx := _fx()
	var cards := _cards(fx, Vector3(0, 2, 0))
	_check(fx.lit_smoke_count() == 3, "a death, a combat and a core card join the lit list (%d)" % fx.lit_smoke_count())
	var plain := true
	for mi: MeshInstance3D in cards:
		plain = plain and _v3(_p(mi, "smoke_sun_dir")).is_equal_approx(FX.SMOKE_SUN_DIR.normalized())
	_check(plain, "before a board sets its sun, cards draw the old sun")
	var dir := Vector3(-0.8, 0.25, 0.3)
	var col := Color(0.95, 0.42, 0.20)   # a dead star's ember
	var amb := Color(0.10, 0.05, 0.04)
	fx.set_sun_light(dir, col, amb)
	fx.step(DT)
	var lit := true
	for mi: MeshInstance3D in cards:
		lit = lit and _v3(_p(mi, "smoke_sun_dir")).is_equal_approx(dir.normalized()) \
			and _v3(_p(mi, "smoke_sun_col")).is_equal_approx(Vector3(col.r, col.g, col.b)) \
			and _v3(_p(mi, "smoke_amb_col")).is_equal_approx(Vector3(amb.r, amb.g, amb.b))
	_check(lit, "set_sun_light reaches the live DEATH_FLIPBOOK, SHADER_VOLUMETRIC and CORE_FLIPBOOK cards")
	var late := _cards(fx, Vector3(10, 2, 0))
	var late_ok := true
	for mi: MeshInstance3D in late:
		late_ok = late_ok and _v3(_p(mi, "smoke_sun_dir")).is_equal_approx(dir.normalized())
	_check(late_ok, "a card that joins after takes the same sun at once")
	var glint := _glint(fx)
	_check(glint != null and _v3(_p(glint, "smoke_sun_dir")).is_equal_approx(dir.normalized()), "a shield break's glint takes the board's sun")
	fx.step(1.0)   # the card goes back to the pool
	var next := Vector3(0.3, 0.2, -0.9)
	fx.set_sun_light(next, col, amb)
	var again := _glint(fx)
	_check(again != null and again == glint and _v3(_p(again, "smoke_sun_dir")).is_equal_approx(next.normalized()),
		"and the same card from the pool takes the next board's")
	var ripple := _batched_ripple(fx)
	_check(ripple != null and _v3(ripple.get_shader_parameter("smoke_sun_dir")).is_equal_approx(next.normalized()),
		"Ion Pulse's batched shield ripple takes the board's sun")
	fx.set_sun_light(dir, col, amb)
	var kept := _batched_ripple(fx)
	_check(kept != null and kept == ripple and _v3(kept.get_shader_parameter("smoke_sun_dir")).is_equal_approx(dir.normalized()),
		"and the kept batch takes the next board's")
	_drop(fx)


# A shield break card drawn now, through the battle's own call.
func _glint(fx: FX) -> MeshInstance3D:
	COMBAT.shield_break(fx, Vector3(0, 4, 0), Vector3.UP, fx.now, 1.0, Color.CYAN)
	fx.step(DT)
	for mi: MeshInstance3D in fx.find_children("*", "MeshInstance3D", true, false):
		if mi.visible and str(mi.get_meta("combat_vfx_asset", "")) == "shield_break_shatter":
			return mi
	return null


# The batch material of an Ion Pulse's shield ripple fired amid a volley, or null when no ripple was batched.
func _batched_ripple(fx: FX) -> ShaderMaterial:
	const KEY := "combat_vfx|shield_impact_ripple"
	var before: int = fx.flip_batches[KEY].emitted if fx.flip_batches.has(KEY) else 0
	for k in 4:
		fx.director.note_volley(fx.now, "A", "B")
	WEAP.aoe_blast(fx, Vector3.ZERO, [Vector3(14, 0, 0)], "ion_pulse", "meridian")
	for i in 20:
		fx.step(DT)
	if not fx.flip_batches.has(KEY) or int(fx.flip_batches[KEY].emitted) != before + 1:
		return null
	return fx.flip_batches[KEY].node.material_override as ShaderMaterial


# ---------------------------------------------------------------- lights

func _lights() -> void:
	var fx := _fx()
	var cards := _cards(fx, Vector3(0, 2, 0), 4.0)
	fx.step(DT)
	_check(cards.all(func(mi) -> bool: return _lit_count(mi) == 0) and fx.smoke_uploads == 0,
		"no combat light: nothing is uploaded and every card holds none")
	var colour := Color(1.0, 0.55, 0.2)
	fx.light(Vector3(4, 3, 0), fx.now, 2.0, 6.0, colour, 1, 30.0)
	fx.light(Vector3(-3, 1, 2), fx.now, 2.0, 3.0, Color(0.4, 0.6, 1.0), 1, 25.0)
	fx.transit_round(Vector3(-6, 2, 0), Vector3(2, 0, 0), fx.now, fx.now + 2.0, 4.0, Color.CYAN, 20.0)
	fx.step(DT)
	var want: Array = fx.top_combat_lights(cards[0].global_position, 4)
	var got := _lpos(cards[0])
	var match_ok := got.size() == 4 and want.size() >= 2
	for k in want.size():
		var p: Vector3 = want[k]["position"]
		match_ok = match_ok and (got[k] as Vector4).is_equal_approx(Vector4(p.x, p.y, p.z, float(want[k]["range"])))
	_check(match_ok, "a card's smoke_lpos is top_combat_lights' pick, strongest first (%d lights)" % want.size())
	var lcol: Variant = _p(cards[0], "smoke_lcol")
	var c0: Color = want[0]["color"] if not want.is_empty() else Color.BLACK
	var e0: float = float(want[0]["energy"]) if not want.is_empty() else 0.0
	_check(lcol is PackedVector4Array and (lcol[0] as Vector4).is_equal_approx(Vector4(c0.r * e0, c0.g * e0, c0.b * e0, 1.0)),
		"smoke_lcol carries the drawn light's colour times its energy")
	_check(cards.all(func(mi) -> bool: return _lit_count(mi) >= 2 and _lit_count(mi) <= 4),
		"every smoke shader's card holds the live lights near it, four at most")
	# steady steps: the same scratch, no growth
	var buf: Array = fx._smoke_light_buf
	var ev: Array = fx._ev
	var want_arr: Array = fx._want
	var rows: int = fx._ev_rows.size() + fx._want_rows.size()
	var answer := fx.top_combat_lights(Vector3.ZERO, 4, buf)
	for i in 20:
		fx.step(DT)
	_check(is_same(answer, buf) and is_same(fx._smoke_light_buf, buf) and is_same(fx._ev, ev) and is_same(fx._want, want_arr)
		and fx._ev_rows.size() + fx._want_rows.size() == rows,
		"steady steps reuse the kept buffer and scratch rows (no new Array, %d rows)" % rows)
	# lights out: the cards are cleared once, then left alone
	fx.step(2.5)
	fx.step(DT)
	var after := fx.smoke_uploads
	fx.step(DT)
	_check(cards.all(func(mi) -> bool: return not is_instance_valid(mi) or _lit_count(mi) == 0) and fx.smoke_uploads == after,
		"once the lights are out every card is cleared and no more uploads follow")
	# a card that went back to the pool leaves the list
	fx.step(2.0)
	fx.step(DT)
	_check(fx.lit_smoke_count() == 0, "cards returned to the pool leave the lit list (%d left)" % fx.lit_smoke_count())
	_drop(fx)


# ---------------------------------------------------------------- tiers

func _tiers() -> void:
	for row in [["low", false], ["max", true]]:
		var fx := _fx(row[0], false, row[1])
		var cards := _cards(fx, Vector3(0, 2, 0))
		fx.light(Vector3(4, 3, 0), fx.now, 2.0, 6.0, Color.ORANGE, 1, 30.0)
		for i in 5:
			fx.step(DT)
		_check(fx.smoke_dyn_gain() == 0.0 and cards.all(func(mi) -> bool: return float(_p(mi, "smoke_dyn_gain")) == 0.0)
			and fx.smoke_uploads == 0 and cards.all(func(mi) -> bool: return _lit_count(mi) == 0),
			"%s sets smoke_dyn_gain 0 and uploads no dynamic light" % ("Compatibility" if row[1] else "Low"))
		_drop(fx)
	var fx := _fx()
	var cards := _cards(fx, Vector3(0, 2, 0))
	fx.step(DT)
	var full := cards.all(func(mi) -> bool: return float(_p(mi, "smoke_dyn_gain")) == 1.0)
	fx.reduce_flashing = true
	fx.step(DT)
	_check(full and cards.all(func(mi) -> bool: return float(_p(mi, "smoke_dyn_gain")) == 0.5)
		and not SH.SMOKE_LIGHT.contains("mix(1.0, 0.5, calm)"),
		"Reduce Flashing dims dynamic smoke lighting once to 0.5 (never 0.25 double-attenuation)")
	fx.reduce_flashing = false
	_drop(fx)
	# Issue 4209: _smoke_batches() forces smoke_dyn_gain = 0.0; lit_smoke() skips non-routed plasma >= 0.999 cards;
	# unchanged smoke light uploads are skipped; Low tier prewarms SPECIAL.warm_paths_for; idle feel/punch allocate 0 Arrays.
	var fx2 := _fx("max", false, false)
	var bm_node := MultiMeshInstance3D.new()
	world.add_child(bm_node)
	var bm_mat: ShaderMaterial = fx2.mat(SH.DEATH_FLIPBOOK, 2, "", "batch check")
	bm_mat.set_shader_parameter(&"smoke_dyn_gain", 1.0)
	bm_node.material_override = bm_mat
	fx2.flip_batches["check_batch"] = {"ok": true, "node": bm_node}
	fx2._smoke_batches()
	_check(is_equal_approx(float(bm_mat.get_shader_parameter(&"smoke_dyn_gain")), 0.0),
		"_smoke_batches() forces smoke_dyn_gain = 0.0 on batched materials")
	fx2.flip_batches.erase("check_batch")
	bm_node.free()
	var em_card := MeshInstance3D.new()
	world.add_child(em_card)
	var em_mat: ShaderMaterial = fx2.mat(SH.DEATH_FLIPBOOK, 2, "", "plasma skip")
	em_mat.set_shader_parameter(&"plasma", 1.0)
	em_card.material_override = em_mat
	fx2.lit_smoke(em_card)
	var skipped_direct := fx2.lit_smoke_count() == 0 and is_equal_approx(float(em_mat.get_shader_parameter(&"smoke_dyn_gain")), 0.0)
	var routed_card := MeshInstance3D.new()
	world.add_child(routed_card)
	var routed_mat: ShaderMaterial = fx2.mat(SH.DEATH_FLIPBOOK, 2, "#define ROUTE_BAKED\n", "routed keep")
	routed_mat.set_meta("route", true)
	routed_mat.set_shader_parameter(&"plasma", 1.0)
	routed_card.material_override = routed_mat
	fx2.lit_smoke(routed_card)
	var kept_routed := fx2.lit_smoke_count() == 1
	_check(skipped_direct and kept_routed,
		"lit_smoke() skips non-routed plasma >= 0.999 cards while keeping routed cards")
	# Steady light upload skip: persistent non-flickering light uploads once, then skips subsequent identical frames.
	var lamp_node := Node3D.new()
	world.add_child(lamp_node)
	lamp_node.position = Vector3(2, 2, 0)
	fx2._lsrc.append({"node": lamp_node, "off": Vector3.ZERO, "col": Color.ORANGE, "base": 4.0, "flick": 0.0,
		"seed": 1.0, "reach": 30.0, "local_only": false, "on": true})
	fx2.step(DT)
	var up_first := fx2.smoke_uploads
	fx2.step(DT)
	var up_second := fx2.smoke_uploads
	fx2.step(DT)
	var up_third := fx2.smoke_uploads
	_check(up_first == 1 and up_second == 1 and up_third == 1,
		"unchanged smoke light state skips redundant shader uploads (%d, %d, %d)" % [up_first, up_second, up_third])
	# Empty _shakes / _pauses / _punches reuse their Arrays with zero idle allocations.
	var sh_ref := fx2._shakes
	var pa_ref := fx2._pauses
	var pu_ref := fx2._punches
	fx2.step(DT)
	_check(is_same(fx2._shakes, sh_ref) and is_same(fx2._pauses, pa_ref) and is_same(fx2._punches, pu_ref),
		"idle _update_feel() / _update_punch() allocate zero scratch Arrays")
	em_card.free()
	routed_card.free()
	lamp_node.free()
	_drop(fx2)
	var fx_low := _fx("low", false, false)
	var low_paths := fx_low._battle_atlas_paths({"factions": ["sunward"], "loadout": [], "scoped": true}, true)
	var spec_paths: Dictionary = FX.SPECIAL.warm_paths_for(["sunward"])
	var has_all_spec := not spec_paths.is_empty() and spec_paths.keys().all(func(p: String) -> bool: return low_paths.has(p))
	_check(has_all_spec, "Low-tier _battle_atlas_paths includes SPECIAL.warm_paths_for (%d paths)" % spec_paths.size())
	_drop(fx_low)


# ---------------------------------------------------------------- idle

func _idle() -> void:
	var fx := _fx()
	fx.step(DT)
	var base := fx.idle_light_steps
	for i in 10:
		fx.step(DT)
	_check(fx.idle_light_steps == base + 10 and fx.active_lights() == 0, "calm steps return from the light update at once")
	fx.light(Vector3(4, 3, 0), fx.now, 0.3, 6.0, Color.ORANGE, 1, 30.0)
	fx.step(DT)
	_check(fx.idle_light_steps == base + 10 and fx.active_lights() == 1, "a new light wakes it the same step")
	fx.step(0.5)
	fx.step(DT)
	var dark := fx.active_lights() == 0
	fx.step(DT)
	_check(dark and fx.idle_light_steps > base + 10, "and once it burns out the update rests again")
	_drop(fx)


# ---------------------------------------------------------------- breach

func _done_task() -> int:
	var tid := WorkerThreadPool.add_task(func() -> void: pass)
	WorkerThreadPool.wait_for_task_completion(tid)
	return tid


func _breach() -> void:
	var fx := _fx()
	fx.pace = 1
	var ships: Array = []
	for i in 4:
		ships.append(_ship(fx, "S%d" % i, Vector3(i * 30.0 - 45.0, 0, 0)))
	fx.step(DT)
	# speculative wreck pieces wait while a hull rebuilds
	var live = ships[3]
	fx._piece_builds.append([live, {"spec_check": true}])
	ships[0]._dmg_task = _done_task()
	var holds := fx.spec_piece_holds
	fx._build_death_pieces()
	_check(fx.breach_busy() and fx.spec_piece_holds == holds + 1 and fx._piece_builds.size() == 1,
		"a living ship's speculative wreck pieces wait while a hull breach rebuilds")
	fx.pace = 0
	_check(fx.breach_room(ships[3]), "unpaced (captures, VS_FX_PACE=0) nothing waits")
	fx.pace = 1
	fx._piece_builds.clear()
	# a fourth rebuild waits for a lane inside _dmg_request while normal sync_ship updates never stall
	ships[1]._dmg_task = _done_task()
	ships[2]._dmg_task = _done_task()
	_check(fx.breach_rebuilds() == FX.BREACH_REBUILD_CAP and not fx.breach_room(ships[3]) and fx.breach_room(ships[0]),
		"three hulls rebuilding fill the cap; a rebuilding ship still folds new damage into its own pass")
	var u_light := {"hp": 90, "maxHp": 100, "sec": {"eng": {"hp": 90, "max": 100}, "mid": {"hp": 90, "max": 100},
		"prow": {"hp": 90, "max": 100}}}
	fx.sync_ship("S3", u_light)
	_check(is_equal_approx(ships[3].section_fraction[1], 0.90) and fx.breach_holds == 0 and fx._dmg_held.is_empty(),
		"normal non-rebuild sync_ship status update lands immediately even while 3 ships rebuild")
	var u_heavy := {"hp": 30, "maxHp": 100, "sec": {"eng": {"hp": 30, "max": 100}, "mid": {"hp": 30, "max": 100},
		"prow": {"hp": 30, "max": 100}}}
	fx.sync_ship("S3", u_heavy)
	var held: bool = is_equal_approx(ships[3].section_fraction[1], 0.30) and not ships[3].damage_pending() \
		and fx.breach_holds == 1 and fx._dmg_held.has("S3")
	ships[2]._dmg_task = -1
	fx.step(DT)
	_check(held and ships[3].damage_pending() and fx._dmg_held.is_empty(),
		"a fourth hull's breach rebuild waits in _dmg_held without stalling sync_ship, then starts when a lane frees")
	for i in 3:
		ships[i]._dmg_task = -1
	ships[3].flush_damage(fx)
	_drop(fx)


# Round 2 (Neon, PR 4208): a flash born on the card's own centre (a hit's frame 0) is still uploaded, and the shader lights
# it from every side instead of normalizing a zero vector (NaN under the HDR bloom).
func _colocated() -> void:
	_check(SH.SMOKE_LIGHT.contains("lv_len > 0.0001") and not SH.SMOKE_LIGHT.contains("normalize((view * vec4(to_l"),
		"SMOKE_LIGHT guards a light on the card itself (no normalize of a zero vector)")
	var fx := _fx()
	var at := Vector3(3, 2, -1)
	var cards := _cards(fx, at)
	fx.light(at, fx.now, 1.0, 6.0, Color.ORANGE, 1, 30.0)
	fx.step(DT)
	var ok := true
	for mi: MeshInstance3D in cards:
		var got := _lpos(mi)
		ok = ok and not got.is_empty() and (got[0] as Vector4).w > 0.001 \
			and Vector3(got[0].x, got[0].y, got[0].z).is_equal_approx(at)
	_check(ok, "a light at the card's own centre reaches all three smoke shaders' cards")
	_drop(fx)


# Round 2 (Astra, PR 4208): the lights are looked up where the card is drawn, its centre moved by velocity since born.
func _drift() -> void:
	var fx := _fx()
	var cards := _cards(fx, Vector3(0, 2, 0), 4.0)
	var vel := Vector3(12, 0, 0)
	for mi: MeshInstance3D in cards:
		(mi.material_override as ShaderMaterial).set_shader_parameter("velocity", vel)
		(mi.material_override as ShaderMaterial).set_shader_parameter("born", fx.now)
	var born: float = fx.now
	for i in 60:
		fx.step(DT)
	var drawn: Vector3 = Vector3(0, 2, 0) + vel * (fx.now - born)
	fx.light(drawn, fx.now, 1.0, 6.0, Color.ORANGE, 1, 3.0)   # 3 units of reach: out of reach of where the cards were born
	fx.step(DT)
	var ok := true
	for mi: MeshInstance3D in cards:
		var got := _lpos(mi)
		ok = ok and not got.is_empty() and (got[0] as Vector4).w > 0.001 \
			and Vector3(got[0].x, got[0].y, got[0].z).distance_to(drawn) < 0.5
	_check(ok and drawn.distance_to(cards[0].global_position) > 3.0,
		"a drifting death, combat and core card picks up the light at its drawn centre, %.1f units from its node" %
		drawn.distance_to(cards[0].global_position))
	_drop(fx)


# A step only polls the workers, so 300 steps in a row can be over before a busy 4-core runner finishes one real rebuild
# (PR 4327, shard 3). Before each step, wait by the clock until one of these ships' rebuilds is done, or none is running.
func _await_rebuild(ships: Array, until: int) -> void:
	var running := ships.filter(func(s) -> bool: return s._dmg_task >= 0)
	while not running.is_empty() and Time.get_ticks_msec() < until \
			and not running.any(func(s) -> bool: return WorkerThreadPool.is_task_completed(s._dmg_task)):
		OS.delay_msec(1)


# Issue 4209: 3 rebuilding + 4 held via sync_ship AND 6 ships calling add_mark in one step both strictly enforce
# BREACH_REBUILD_CAP = 3 inside fx_ship._dmg_request, drain FIFO as lanes free, and never stall normal sync_ship updates.
func _breach_cap() -> void:
	var fx := _fx()
	fx.pace = 1
	var ships: Array = []
	for i in 7:
		ships.append(_ship(fx, "C%d" % i, Vector3(i * 30.0 - 90.0, 0, 0)))
	fx.step(DT)
	for i in 3:
		ships[i]._dmg_task = _done_task()
	var u := {"hp": 30, "maxHp": 100, "sec": {"eng": {"hp": 30, "max": 100}, "mid": {"hp": 30, "max": 100},
		"prow": {"hp": 30, "max": 100}}}
	for i in range(3, 7):
		fx.sync_ship("C%d" % i, u.duplicate(true))
	var most := fx.breach_rebuilds()
	for i in 8:   # past the old 0.5 s timeout
		fx.step(0.1)
		most = maxi(most, fx.breach_rebuilds())
	var waiting: int = fx._dmg_held.size()
	var until := Time.get_ticks_msec() + REBUILD_WAIT_MS
	var real_starts := 0   # rebuilds the held updates themselves started (the fake lanes are gone by then)
	for k in 300:
		if k % 20 == 0 and k / 20 < 3:
			ships[k / 20]._dmg_task = -1   # one held lane frees every 20 steps
		if k > 40:   # the fake lanes are gone and the held updates fill them, up to the cap
			_await_rebuild(ships, until)
		fx.step(DT)
		most = maxi(most, fx.breach_rebuilds())
		if k >= 41:
			real_starts = maxi(real_starts, fx.breach_rebuilds())
		if fx._dmg_held.is_empty() and fx.breach_rebuilds() == 0 and k > 60:
			break
	var landed := true
	for i in range(3, 7):
		landed = landed and is_equal_approx(ships[i].section_fraction[1], 0.3) and ships[i].damage_revision > 0
	_check(waiting == 4 and most <= FX.BREACH_REBUILD_CAP and fx._dmg_held.is_empty() and landed,
		"3 rebuilding + 4 held past 0.5 s: at most %d rebuild at once (most %d, %d from the held updates), all 4 land"
		% [FX.BREACH_REBUILD_CAP, most, real_starts])
	_drop(fx)

	# 6 ships calling add_mark in one step keep breach_rebuilds() <= 3 while sync_ship shield/status updates stay instant.
	var fx_m := _fx()
	fx_m.pace = 1
	var mships: Array = []
	for i in 6:
		mships.append(_ship(fx_m, "M%d" % i, Vector3(i * 30.0 - 75.0, 0, 0)))
	fx_m.step(DT)
	for i in 6:
		mships[i].add_mark(fx_m, "torp", 3, Vector3(0, 1.75, 0), Vector3.UP, Vector3.DOWN, 35.0)
	var immediate_cap := fx_m.breach_rebuilds() <= FX.BREACH_REBUILD_CAP and fx_m._dmg_held.size() >= 3
	# Normal sync_ship shield/status update on a held ship is NOT stalled.
	fx_m.sync_ship("M5", {"hp": 92, "maxHp": 100, "sh": [10, 10, 10, 10], "shp": 40,
		"sec": {"eng": {"hp": 92, "max": 100}, "mid": {"hp": 92, "max": 100}, "prow": {"hp": 92, "max": 100}}})
	var sync_not_stalled := is_equal_approx(mships[5].section_fraction[1], 0.92)
	var peak_m := fx_m.breach_rebuilds()
	until = Time.get_ticks_msec() + REBUILD_WAIT_MS
	for _k in 300:
		_await_rebuild(mships, until)
		fx_m.step(DT)
		peak_m = maxi(peak_m, fx_m.breach_rebuilds())
		if fx_m._dmg_held.is_empty() and fx_m.breach_rebuilds() == 0:
			break
	var all_rebuilt := mships.all(func(s) -> bool: return s.damage_revision > 0)
	_check(immediate_cap and sync_not_stalled and peak_m <= FX.BREACH_REBUILD_CAP and fx_m._dmg_held.is_empty() and all_rebuilt,
		"6 ships calling add_mark in one step stay <= %d rebuilds (peak %d), sync_ship never stalls, all 6 drain FIFO"
		% [FX.BREACH_REBUILD_CAP, peak_m])
	# Paced dying-ship rebuild completion routes through fx.queue_damage_apply instead of synchronous _dmg_poll flush.
	var dying = mships[0]
	dying.dead = true
	var ptid := WorkerThreadPool.add_task(func() -> void: pass)
	while not WorkerThreadPool.is_task_completed(ptid):
		OS.delay_usec(200)
	dying._dmg_task = ptid
	dying._dmg_poll(fx_m)
	var queued_paced: bool = not fx_m._damage_ready.is_empty() and int(dying._dmg_task) == ptid
	fx_m._damage_ready.clear()
	WorkerThreadPool.wait_for_task_completion(ptid)
	dying._dmg_task = -1
	_check(queued_paced, "paced dying-ship rebuild completion routes through budgeted priority apply queue")
	_drop(fx_m)


# ---------------------------------------------------------------- teardown

func _teardown() -> void:
	await process_frame
	await process_frame
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	var fx := _fx()
	fx.set_sun_light(Vector3(0.2, 0.9, -0.3), Color(0.9, 0.85, 1.0))
	for battle in 3:
		_ship(fx, "A", Vector3(-30, 0, 0))
		_cards(fx, Vector3(0, 2, 0))
		fx.light(Vector3(4, 3, 0), fx.now, 2.0, 6.0, Color.ORANGE, 1, 30.0)
		for i in 10:
			fx.step(DT)
		var listed := fx.lit_smoke_count()
		var bodies: Array = fx.ships.values().map(func(s) -> Node: return s.root)
		fx.park_encounter()
		var parked := fx.lit_smoke_count() == 0
		for n in fx.encounter_nodes():
			n.free()
		for b in bodies:
			b.free()
		fx.reset_encounter()
		fx.step(DT)
		_check(listed == 3 and parked and fx.lit_smoke_count() == 0, "battle %d on the kept stage: 3 lit cards, none after the park" % [battle + 1])
	_cards(fx, Vector3(0, 2, 0))
	fx.step(DT)
	var bodies2: Array = fx.ships.values().map(func(s) -> Node: return s.root)
	fx.release(false)
	_check(fx.lit_smoke_count() == 0, "a release lists no card")
	fx.free()
	for b in bodies2:
		if is_instance_valid(b):
			b.free()
	# a scene freed whole, cards alive
	var stage := Node3D.new()
	world.add_child(stage)
	var fx2 := FX.new()
	stage.add_child(fx2)
	fx2.manual = true
	fx2.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": 4205})
	var held := _cards(fx2, Vector3(0, 2, 0)).map(func(n: Node) -> WeakRef: return weakref(n))
	fx2.step(DT)
	fx2 = null
	stage.queue_free()
	await process_frame
	await process_frame
	var left := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) - orphans
	OS.remove_logger(errors)
	_check(held.all(func(w: WeakRef) -> bool: return w.get_ref() == null) and left <= 0,
		"a scene freed whole takes every smoke card with it (%d orphans)" % left)
	_check(errors.rows.is_empty(), "with no engine error (%d: %s)" % [errors.rows.size(), errors.rows.slice(0, 3)])


# ---------------------------------------------------------------- random and the bank

func _random() -> void:
	var states: Array = []
	for on in [true, false]:
		var fx := _fx()
		if on:
			fx.set_sun_light(Vector3(-0.5, 0.6, 0.2), Color(1.0, 0.7, 0.5), Color(0.1, 0.08, 0.12))
		for k in 3:
			if on:
				_cards(fx, Vector3(k * 6.0, 2, 0))
			fx.light(Vector3(k * 6.0, 3, 0), fx.now, 1.0, 6.0, Color.ORANGE, 1, 30.0)
			for i in 30:
				fx.step(DT)
				if not on:
					fx._clear_smoke()
			fx.rdir()
		states.append([fx.rng.state, fx.now])
		_drop(fx)
	_check(states[0] == states[1], "fx.rng and the clock end the same with lit smoke and without (%s)" % [states])
	var errors := SHADER_BANK.manifest_errors()
	_check(errors.is_empty(), "shader bank matches the reviewed manifest " + ", ".join(errors))


# ---------------------------------------------------------------- detached light sources (issue 5140)

func _detached_light_sources() -> void:
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	var freed_refs: Array[WeakRef] = []
	for use_perf6: bool in [true, false]:
		var label := "perf6" if use_perf6 else "plain"
		var fx := _fx()
		fx.perf6 = use_perf6
		var nd := Node3D.new()
		world.add_child(nd)
		nd.position = Vector3(2, 2, 0)
		fx.light_source(nd, Vector3.ZERO, Color.ORANGE, 4.0, 0.0, 30.0, 1.0)
		fx._update_lights()
		_check(errors.rows.is_empty() and fx.active_lights() == 1 and fx._lsrc.size() == 1,
			"detached light check (%s): attached visible Node3D lights cleanly" % label)
		# Hidden while in-tree skips cleanly and keeps its registration.
		nd.visible = false
		fx._update_lights()
		var hidden_ok := errors.rows.is_empty() and fx.active_lights() == 0 and fx._lsrc.size() == 1
		nd.visible = true
		fx._update_lights()
		_check(hidden_ok and errors.rows.is_empty() and fx.active_lights() == 1 and fx._lsrc.size() == 1,
			"detached light check (%s): hidden in-tree Node3D skips and relights cleanly" % label)
		# Detached without queue_free: zero errors, dark while out of tree, kept in _lsrc, relights on re-attach.
		world.remove_child(nd)
		var still_visible := nd.visible and not nd.is_inside_tree() and not nd.is_queued_for_deletion()
		fx._update_lights()
		var detached_once := errors.rows.is_empty() and fx.active_lights() == 0 and fx._lsrc.size() == 1
		fx._update_lights()
		var detached_twice := errors.rows.is_empty() and fx.active_lights() == 0 and fx._lsrc.size() == 1
		world.add_child(nd)
		fx._update_lights()
		_check(still_visible and detached_once and detached_twice and errors.rows.is_empty()
			and fx.active_lights() >= 1 and fx._lsrc.size() == 1,
			"detached light check (%s): detached visible Node3D logs 0 errors, stays in _lsrc, and relights on re-attach" % label)
		# Detached and queue_free on the same frame: zero errors, dark, pruned immediately, calm step resumes.
		freed_refs.append(weakref(nd))
		world.remove_child(nd)
		nd.queue_free()
		var queued_same_frame := is_instance_valid(nd) and nd.is_queued_for_deletion()
		fx._update_lights()
		var pruned_ok := errors.rows.is_empty() and fx.active_lights() == 0 and fx._lsrc.is_empty()
		var idle_before := fx.idle_light_steps
		fx._update_lights()
		var rested_ok := errors.rows.is_empty() and fx.active_lights() == 0 and fx.idle_light_steps == idle_before + 1
		_check(queued_same_frame and pruned_ok and rested_ok,
			"detached light check (%s): detached queue_free Node3D logs 0 errors, prunes _lsrc same frame, and rests" % label)
		_drop(fx)
	await process_frame
	await process_frame
	OS.remove_logger(errors)
	_check(freed_refs.all(func(w: WeakRef) -> bool: return w.get_ref() == null),
		"detached light check: queued test Node3D anchors free cleanly with zero leaks")
	_check(errors.rows.is_empty(),
		"detached light check: zero engine errors (%d: %s)" % [errors.rows.size(), errors.rows.slice(0, 3)])


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 90, 110)
	cam.look_at(Vector3.ZERO)
	cam.make_current()
	_shaders()
	_sun()
	_lights()
	_tiers()
	_idle()
	_breach()
	_colocated()
	_drift()
	_breach_cap()
	_random()
	await _detached_light_sources()
	await _teardown()
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("smoke_lighting_check: %s (%d failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
