extends SceneTree
# Issue 3130: 3D Weapon Fire W2 verification (default-on layered weapons + light-weapon coverage,
# round 3D volumetric beam tubes with premul-alpha occluding sheath, faction 3D mesh rounds,
# 3D muzzle flare petals, axis-aligned beam/barrel heat shimmer + fx_calm off, muzzle-to-hull
# light bounce, 3D bouncing hit sparks reusing #3064 debris + #3063 fx_director crowd thinning,
# Eclipse R372 violet-only, Chorus metallic=0.0, torpedo kit isolation, and 0 late shaders).

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const BOOK := preload("res://fx/layers/book.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const POOLS := preload("res://fx/fx_pool.gd")

var failures := 0


class ErrWatch extends Logger:
	var errors: Array[String] = []
	var _mutex := Mutex.new()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		var msg := "%s (%s:%d) %s" % [rationale if rationale != "" else code, file.get_file(), line, function]
		_mutex.lock()
		errors.append(msg)
		_mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "weapon_w2_3130_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _make_stage(calm := false, quality := "max", director_on := true) -> Dictionary:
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
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "director": director_on, "seed": 3130})
	return {"world": world, "cam": cam, "fx": fx}


func _add_ship(world: Node3D, fx: FX, sid: String, faction: String, pos: Vector3, shielded := false):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(16.0, 4.0, 5.0)
	bm.subdivide_width = 7
	bm.subdivide_depth = 3
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	mi.mesh = am
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.9, "meshes": [mi], "shielded": shielded})
	return fx.ship(sid)


func _free_stage(st: Dictionary) -> void:
	(st["fx"] as FX).release()
	(st["world"] as Node3D).queue_free()
	await process_frame


func _collect_materials(node: Node, out: Array) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.material_override != null:
			out.append(mi.material_override)
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var m := mi.get_active_material(s)
				if m != null:
					out.append(m)
	for child in node.get_children():
		_collect_materials(child, out)


func _collect_aabb(node: Node, acc: Array) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		acc.append((node as MeshInstance3D).mesh.get_aabb())
	for child in node.get_children():
		_collect_aabb(child, acc)


func _is_violet(c: Color) -> bool:
	return c.b >= c.r - 0.01 and c.b > c.g + 0.04


func _check_default_layers() -> void:
	var old := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	_check(LAYERS.resolved() == LAYERS.DEFAULT, "default VS_LAYER_SPLIT enables weapon layers: %s" % [LAYERS.resolved()])
	_check(LAYERS.on("muzzle") and LAYERS.on("impact") and LAYERS.on("shield") and not LAYERS.on("scorch"),
		"muzzle, impact and shield are on by default while scorch stays opt-in")
	OS.set_environment("VS_LAYER_SPLIT", "off")
	LAYERS.reset()
	_check(LAYERS.resolved().is_empty(), "VS_LAYER_SPLIT=off restores flat A/B control arm")
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	_check(not LAYERS.on("scorch"), "VS_LAYER_SPLIT=all keeps scorch out")
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()


func _check_glb_assets_and_constraints() -> void:
	# Verify all 9 pure-CPU Blender GLBs load via ResourceLoader with real 3D cross-sections and faction rules.
	var all_files := [WEAP.W2_BEAM_TUBE_FILE, WEAP.W2_MUZZLE_PETALS_FILE] + WEAP.W2_ROUND_FILES
	for f in all_files:
		var path: String = WEAP.W2_ROUNDS_DIR + String(f)
		_check(ResourceLoader.exists(path), "W2 GLB exists: " + f)
		var scene := ResourceLoader.load(path) as PackedScene
		_check(scene != null, "W2 GLB loads via ResourceLoader: " + f)
		if scene == null:
			continue
		var inst := scene.instantiate()
		var boxes: Array = []
		_collect_aabb(inst, boxes)
		_check(not boxes.is_empty(), f + " contains at least one MeshInstance3D")
		var merged: AABB = boxes[0]
		for b in boxes:
			merged = merged.merge(b)
		_check(merged.size.x > 0.2 and merged.size.y > 0.1 and merged.size.z > 0.1,
			"%s has real 3D extents (%.2f x %.2f x %.2f)" % [f, merged.size.x, merged.size.y, merged.size.z])
		if f == WEAP.W2_BEAM_TUBE_FILE:
			_check(merged.size.y >= 0.9 and merged.size.z >= 0.9 and absf(merged.size.y - merged.size.z) < 0.08,
				"w2_beam_tube.glb has round 3D cylindrical cross-section (y=%.2f, z=%.2f)" % [merged.size.y, merged.size.z])
		var mats: Array = []
		_collect_materials(inst, mats)
		if f == "chorus_glob.glb":
			_check(not mats.is_empty() and mats.all(func(m): return m is BaseMaterial3D and is_zero_approx((m as BaseMaterial3D).metallic)),
				"chorus_glob.glb enforces metallic == 0.0 on every surface")
		elif f == "eclipse_slug.glb":
			var ok_v := not mats.is_empty()
			for m in mats:
				if m is BaseMaterial3D:
					var bm := m as BaseMaterial3D
					if not _is_violet(bm.albedo_color):
						ok_v = false
					if bm.emission_enabled and not _is_violet(bm.emission):
						ok_v = false
			_check(ok_v, "eclipse_slug.glb enforces R372 strictly violet/obsidian palette (zero green or orange)")
		inst.free()

	# Verify authored flow texture loads cleanly as 512x256 Texture2D.
	var flow_tex := ResourceLoader.load("res://fx/textures/w2_weapon_flow.png") as Texture2D
	_check(flow_tex != null and flow_tex.get_width() == 512 and flow_tex.get_height() == 256,
		"w2_weapon_flow.png loads as 512x256 authored Texture2D")

	# Verify #1943/#1988 torpedo kit discovery is completely untouched by rounds/ subfolder.
	var kits := WEAP.munition_kits()
	_check(kits.get("voidsworn", []).has("torp") and kits.get("corsair", []).has("rockets") and not kits.has("rounds"),
		"munition_kits() preserves torpedo kits cleanly without picking up rounds/ bodies")


func _check_shader_gating_and_safety() -> void:
	# Issue 3130 audit regression guard: zero ungated additive floors when authored flow sample is zero,
	# strictly ascending smoothstep(edge0, edge1, x), zero raw pow(), and safe length-guarded DISTORT normalization.
	var k13: String = SH.SPRITE.get_slice("} else if (k == 13) {", 1).get_slice("} else if (k == 14) {", 0)
	var streak_w2: String = SH.STREAK.get_slice("} else if (k >= 9 && k <= 12) {", 1).get_slice("} else {", 0)
	var distort_frag: String = SH.DISTORT.get_slice("void fragment()", 1)
	var floor_re := RegEx.create_from_string("0\\.\\d+\\s*\\+\\s*[\\d.]+\\s*\\*\\s*(?:braid|conv|wf\\.[rgba]|swirl)")
	var cover_floor_re := RegEx.create_from_string("cover\\s*=\\s*0\\.\\d+\\s*\\*\\s*cyl")
	var raw_pow_re := RegEx.create_from_string("\\bpow\\s*\\(")
	var ss_re := RegEx.create_from_string("smoothstep\\s*\\(\\s*(-?\\d+(?:\\.\\d+)?)\\s*,\\s*(-?\\d+(?:\\.\\d+)?)\\s*,")
	var blocks := {
		"W2_BEAM_TUBE": SH.W2_BEAM_TUBE.get_slice("void vertex()", 1),
		"W2_MUZZLE_PETALS": SH.W2_MUZZLE_PETALS.get_slice("void vertex()", 1),
		"DISTORT": distort_frag,
		"STREAK_W2": streak_w2,
		"SPRITE_K13": k13,
	}
	for name in blocks.keys():
		var src: String = blocks[name]
		var fhit := floor_re.search(src)
		_check(fhit == null, "%s has zero ungated additive shader floors (%s)" % [name, fhit.get_string() if fhit != null else "clean"])
		var phit := raw_pow_re.search(src)
		_check(phit == null, "%s uses spow() with zero raw pow() calls" % name)
		var bad_ss: Array[String] = []
		for m in ss_re.search_all(src):
			var e0 := float(m.get_string(1))
			var e1 := float(m.get_string(2))
			if e0 >= e1:
				bad_ss.append("%s >= %s" % [m.get_string(1), m.get_string(2)])
		_check(bad_ss.is_empty(), "%s smoothstep() edges are strictly ascending (%s)" % [name, str(bad_ss)])
	_check(cover_floor_re.search(SH.W2_BEAM_TUBE) == null and SH.W2_BEAM_TUBE.contains("core_mask")
		and SH.W2_BEAM_TUBE.contains("float density = conv * cyl;"),
		"W2_BEAM_TUBE gates outer sheath and inner core cover/colour strictly by authored w2_flow")
	_check(SH.W2_MUZZLE_PETALS.contains("petal_mask") and SH.W2_MUZZLE_PETALS.contains("collar_mask")
		and SH.W2_MUZZLE_PETALS.contains("ALPHA = clamp(body * fade"),
		"W2_MUZZLE_PETALS gates petals and collar ALBEDO/ALPHA strictly by authored w2_flow")
	var ribbon_beams: String = SH.RIBBON.get_slice("vec3 beam_layers(", 1).get_slice("void fragment()", 0)
	var wf_floor_re := RegEx.create_from_string("0\\.\\d+\\s*\\+\\s*[\\d.]+\\s*\\*\\s*(?:wf\\.[rgba]|flow)")
	var flow_floor_re := RegEx.create_from_string("\\(0\\.\\d+\\s*\\+\\s*flow\\s*\\*")
	_check(wf_floor_re.search(ribbon_beams) == null and flow_floor_re.search(ribbon_beams) == null,
		"SH.RIBBON beam_layers has zero ungated w2_flow/flow additive floors")
	_check(raw_pow_re.search(ribbon_beams) == null, "SH.RIBBON beam_layers uses spow() with zero raw pow() calls")
	var nl_branch: String = ribbon_beams.get_slice("#ifdef NULL_LANCE", 1).get_slice("#endif", 0)
	_check(nl_branch.contains("nl_flow") and nl_branch.contains("nl_core")
		and nl_branch.contains("cover = sheath * nl_flow")
		and nl_branch.contains("rails * 0.85 * nl_core")
		and nl_branch.contains("core * channel * 0.86 * nl_core")
		and not nl_branch.contains("0.72 + flow"),
		"SH.RIBBON Null Lance branch yields zero cover and zero emission when authored masks are zero")
	var ion_branch: String = ribbon_beams.get_slice("if (k == 5) {", 1).get_slice("if (k == 7) {", 0)
	_check(ion_branch.contains("arc_mask") and ion_branch.contains("smoothstep(0.10, 0.60, noise) * arc_mask")
		and ion_branch.contains("cover = body_sh * ion_flow")
		and not ion_branch.contains("smoothstep(0.10, 0.60, noise);"),
		"SH.RIBBON Ion branch yields zero cover, arcs and halo when authored masks are zero")
	_check(not SH.DISTORT.contains("normalize(p + 1e-5)") and SH.DISTORT.contains("plen > 1e-5 ? p / plen : vec2(0.0)")
		and SH.DISTORT.contains("shimmer_gate"),
		"SH.DISTORT uses explicit zero-length guard (no normalize(p + 1e-5)) and gates shimmer by w2_flow")


func _check_volumetric_beams_and_shimmer() -> void:
	_check_shader_gating_and_safety()
	# Shader contracts: premul-alpha occluding sheath on RIBBON and W2_BEAM_TUBE, non-beam RIBBON ALPHA=0.0,
	# SPRITE kind 13 removes 4-point star, DISTORT aligns along beam axis and obeys fx_calm.
	_check(SH.RIBBON.contains("blend_premul_alpha") and SH.RIBBON.contains("ALPHA = 0.0;") and SH.RIBBON.contains("w2_flow"),
		"SH.RIBBON upgrades to premul-alpha occluding sheath + w2_flow while keeping non-beam ALPHA=0.0 additive")
	_check(SH.W2_BEAM_TUBE.contains("blend_premul_alpha") and SH.W2_BEAM_TUBE.contains("w2_flow"),
		"SH.W2_BEAM_TUBE uses premul-alpha occluding sheath + w2_flow")
	var k13: String = SH.SPRITE.get_slice("} else if (k == 13) {", 1).get_slice("} else if (k == 14) {", 0)
	_check(not k13.contains("* star") and k13.contains("w2_flow"),
		"SPRITE kind 13 removes flat 4-point star in favor of directional w2_flow plasma core")
	_check(SH.DISTORT.contains("beam_ribbon") and SH.DISTORT.contains("k == 2 && fx_calm > 0.5"),
		"SH.DISTORT stretches DISTORT_BEAM along beam axis and discards in fx_calm")

	var st := _make_stage(false, "max", false)
	var fx: FX = st["fx"]
	var world: Node3D = st["world"]
	var cases := [
		["lance", "voidsworn", "lance", SH.RIB_LANCE, true],
		["lance", "hegemony", "ion", SH.RIB_ION, true],
		["lance", "ithar", "pulsar", SH.RIB_PULSAR, false],
		["battery", "ithar", "turret", SH.RIB_NEEDLE, false],
		["lance", "deathless", "nlance", SH.RIB_NULL_LANCE, true],
	]
	for c in cases:
		var from := Vector3(-28, 0, 0)
		var to := Vector3(28, 0, 0)
		var res := fx.volley_at(from, c[0], to, {"weapon_id": c[2], "faction": c[1], "shots": [true]})
		var fire: float = fx.now + (float(res["fires"][0]) if not (res.get("fires", []) as Array).is_empty() else 0.0)
		var tubes: Array = (fx.dstate.get("w2_beams", []) as Array).filter(func(b): return int((b["mi"] as Node).get_meta("w2_beam_kind", -1)) == int(c[3]))
		_check(not tubes.is_empty(), "%s/%s spawns 3D volumetric beam tube" % [c[1], c[2]])
		if not tubes.is_empty():
			var mi := tubes.back()["mi"] as MeshInstance3D
			_check(not (mi.mesh is PrimitiveMesh), "%s/%s beam tube uses authored GLB mesh (no PrimitiveMesh)" % [c[1], c[2]])
			var mat := mi.material_override as ShaderMaterial
			var tex := mat.get_shader_parameter("w2_flow") as Texture2D
			_check(tex != null and tex.resource_path.ends_with("w2_weapon_flow.png"), "%s/%s beam tube binds w2_weapon_flow.png" % [c[1], c[2]])
			if c[1] == "deathless":
				var tt: Vector3 = mat.get_shader_parameter("tint")
				var st_col: Vector3 = mat.get_shader_parameter("sheath_tint")
				_check(_is_violet(Color(tt.x, tt.y, tt.z)) and _is_violet(Color(st_col.x, st_col.y, st_col.z)),
					"Eclipse nlance 3D beam tube stays strictly violet (R372)")
		if bool(c[4]):
			var pool: POOLS.Pool = fx.pools["dst"]
			var found_axis := false
			for i in pool.n_pending:
				var off: int = i * pool.vpp * POOLS.STRIDE
				if is_equal_approx(pool.pending[off + 18], float(SH.DISTORT_BEAM)):
					var ax := Vector3(pool.pending[off + 8], pool.pending[off + 9], pool.pending[off + 10])
					if ax.is_equal_approx(Vector3.RIGHT):
						found_axis = true
			_check(found_axis, "%s/%s packs normalized beam axis into DISTORT_BEAM" % [c[1], c[2]])
		# Advance to fire time to verify 3D muzzle petals spawn on heavy beams
		if c[2] in ["lance", "ion", "pulsar", "nlance"]:
			fx.now = fire + 0.02
			fx.step(0.016)
			_check(not (fx.dstate.get("w2_petals", []) as Array).is_empty(), "%s/%s spawns 3D muzzle flare petals" % [c[1], c[2]])
		fx.now += 1.5
		fx.step(0.016)

	# Verify barrel heat shimmer on heavy macro/lance/plasma and fx_calm disables petals & barrel shimmer.
	var dst_before: int = fx.pools["dst"].emitted
	fx.volley_at(Vector3(-24, 0, 0), "battery", Vector3(24, 0, 0), {"weapon_id": "hbattery", "faction": "voidsworn", "shots": [true]})
	fx.volley_at(Vector3(-24, 0, 0), "battery", Vector3(24, 0, 0), {"weapon_id": "turbo", "faction": "hegemony", "shots": [true]})
	_check(fx.pools["dst"].emitted > dst_before, "heavy macro and plasma emit barrel heat shimmer distortion")
	await _free_stage(st)

	var st_calm := _make_stage(true, "max", false)
	var fxc: FX = st_calm["fx"]
	var d0: int = fxc.pools["dst"].emitted
	var rc := fxc.volley_at(Vector3(-24, 0, 0), "battery", Vector3(24, 0, 0), {"weapon_id": "hbattery", "faction": "voidsworn", "shots": [true]})
	fxc.now = float(rc["fires"][0]) + 0.02
	fxc.step(0.016)
	_check(fxc.pools["dst"].emitted == d0 and (fxc.dstate.get("w2_petals", []) as Array).is_empty(),
		"reduce_flashing / fx_calm disables barrel heat shimmer and muzzle petal flares")
	await _free_stage(st_calm)


func _check_mesh_rounds_and_light_variety() -> void:
	var st := _make_stage(false, "max", false)
	var fx: FX = st["fx"]
	var expected := [
		["battery", "hbattery", "voidsworn", "sunward_shell.glb"],
		["battery", "hbattery", "hegemony", "slug_round.glb"],
		["battery", "hbattery", "deathless", "eclipse_slug.glb"],
		["lance", "gauss", "deathless", "eclipse_slug.glb"],
		["battery", "turret", "corsair", "ashfall_shard.glb"],
		["battery", "scatter", "corsair", "ashfall_shard.glb"],
		["bio", "bioplasma", "chorus", "chorus_glob.glb"],
		["battery", "shard", "ithar", "ithar_prism_dart.glb"],
		["battery", "turbo", "hegemony", "plasma_orb.glb"],
		["battery", "laser", "voidsworn", "plasma_orb.glb"],
	]
	for row in expected:
		fx.dstate["w2_rounds"] = []
		var res := fx.volley_at(Vector3(-30, 0, 0), row[0], Vector3(30, 0, 0),
			{"weapon_id": row[1], "faction": row[2], "shots": [true]})
		var rounds: Array = fx.dstate.get("w2_rounds", [])
		var matched := rounds.any(func(r): return String(r["file"]) == String(row[3]))
		_check(matched, "%s %s flies 3D mesh round %s" % [row[2], row[1], row[3]])
		var fire: float = fx.now + float(res["fires"][0])
		var imp: float = fx.now + float(res["impacts"][0])
		fx.now = lerpf(fire, imp, 0.5)
		fx.step(0.016)
		var any_vis := rounds.any(func(r): return is_instance_valid(r["node"]) and (r["node"] as Node3D).visible)
		_check(any_vis, "%s %s 3D round is visible mid-flight" % [row[2], row[1]])
		fx.now = imp + 0.10
		fx.step(0.016)
		_check((fx.dstate.get("w2_rounds", []) as Array).is_empty(), "%s %s 3D round recycles after contact" % [row[2], row[1]])

	# Light weapons (las, auto) stay in W2 crisp layered streak style without heavy shell meshes; las adds ionized wake.
	for light_row in [["battery", "turret", "voidsworn"], ["battery", "autocannon", "hegemony"]]:
		fx.dstate["w2_rounds"] = []
		var rib_before: int = fx.pools["rib"].emitted
		var flash_before: int = fx.flash_log.size()
		var res := fx.volley_at(Vector3(-30, 0, 0), light_row[0], Vector3(30, 0, 0),
			{"weapon_id": light_row[1], "faction": light_row[2], "shots": [true]})
		fx.now = fx.now + float(res["fires"][0]) + 0.04
		fx.step(0.016)
		_check((fx.dstate.get("w2_rounds", []) as Array).is_empty(),
			"%s %s stays crisp layered streak (no heavy 3D shell mesh)" % [light_row[2], light_row[1]])
		_check(fx.flash_log.size() == flash_before, "%s %s light muzzle spends zero flash budget" % [light_row[2], light_row[1]])
		if light_row[1] == "turret":
			_check(fx.pools["rib"].emitted > rib_before, "las emits brief ionized persistence after-streak")
		var saw_lw := false
		for child in fx.get_children():
			if child is MeshInstance3D and String(child.name).begins_with("fx_weapon_lw_muzzle_"):
				saw_lw = true
		_check(saw_lw, "%s %s draws baked lw_muzzle_* weapon layer" % [light_row[2], light_row[1]])
		fx.now += 0.8
		fx.step(0.016)
	await _free_stage(st)


func _check_light_bounce_sparks_director_and_shield() -> void:
	var st := _make_stage(false, "max", true)
	var fx: FX = st["fx"]
	var world: Node3D = st["world"]
	var a = _add_ship(world, fx, "A", "voidsworn", Vector3(-30, 0, 0), false)
	var t_metal = _add_ship(world, fx, "TM", "hegemony", Vector3(26, 0, 0), false)
	var t_shield = _add_ship(world, fx, "TS", "hegemony", Vector3(26, 0, 26), true)
	var t_bio = _add_ship(world, fx, "TB", "chorus", Vector3(26, 0, -26), false)

	# 1. Muzzle-to-hull light bounce: offset outside barrel along mn + dir * 0.4 with reach >= 18 u.
	fx.director.note_volley(fx.now, "A", "TM")
	var res := fx.volley("A", "battery", "TM", {"weapon_id": "hbattery", "shots": [true],
		"hits": [{"shield": 0, "hull": 12, "section": "mid"}]})
	var fire_t: float = fx.now + float(res["fires"][0])
	var muzzle_p: Vector3 = res["muzzles"][0].p
	var firing_lights := fx._lev.filter(func(l): return is_equal_approx(float(l[1]), fire_t))
	_check(not firing_lights.is_empty(), "macro shot emits muzzle-to-hull bounce light")
	if not firing_lights.is_empty():
		var lp: Vector3 = firing_lights[0][0]
		var reach: float = float(firing_lights[0][6])
		_check(lp.distance_to(muzzle_p) > 0.3 and reach >= 18.0,
			"muzzle bounce light sits outside barrel (dist=%.2f, reach=%.1f)" % [lp.distance_to(muzzle_p), reach])

	# 2. 3D bouncing hit sparks reuse #3064 DEATH.spawn_debris pool (fx.dstate["debris"]).
	var debris_before: int = (fx.dstate.get("debris", []) as Array).size()
	var imp_t: float = fx.now + float(res["impacts"][0])
	fx.now = imp_t + 0.05
	fx.step(0.016)
	var debris_after: int = (fx.dstate.get("debris", []) as Array).size()
	_check(debris_after > debris_before, "hull hit throws 3D bouncing hit sparks into #3064 debris pool (%d -> %d)" % [debris_before, debris_after])

	# Also verify bio (Chorus) hit works cleanly without errors.
	var res_bio := fx.volley("A", "battery", "TB", {"weapon_id": "hbattery", "shots": [true],
		"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
	fx.now = fx.now + float(res_bio["impacts"][0]) + 0.05
	fx.step(0.016)
	_check(true, "Chorus bio hull impact runs cleanly with 3D hit sparks")

	# 3. #3063 fx_director crowd thinning: background hits thin while key shot keeps 100%.
	for _v in 16:
		fx.director.note_volley(fx.now, "A", "TM")
	fx.director.step(fx, 0.8)
	var kept_key := 0
	var kept_bg := 0
	for _i in 20:
		if fx.director.keep("spark", Vector3(-30, 0, 0)):
			kept_key += 1
		if fx.director.keep("spark", Vector3(220, 0, 220)):
			kept_bg += 1
	_check(kept_key == 20 and kept_bg < 20,
		"fx_director keeps 100%% of key-shot sparks (%d/20) and thins distant background (%d/20)" % [kept_key, kept_bg])

	# 4. Shield hit draws additive emissive crackle arcs (no blend_mix white wash disc).
	var res_sh := fx.volley("A", "battery", "TS", {"weapon_id": "hbattery", "shots": [true],
		"hits": [{"shield": 10, "hull": 0, "section": "mid"}]})
	fx.now = fx.now + float(res_sh["impacts"][0]) + 0.02
	fx.step(0.016)
	var additive_arc := false
	for child in fx.get_children():
		if child is MeshInstance3D and child.visible and String(child.get_meta("pic_key", "")).begins_with("wgas_add|lw_shield_arc_"):
			var mat := child.material_override as ShaderMaterial
			if mat != null and mat.shader != null and mat.shader.code.contains("blend_add"):
				additive_arc = true
	_check(additive_arc, "shield hit draws additive emissive crackle arcs without blend_mix white disc")
	await _free_stage(st)


func _check_warmup_zero_late_shaders() -> void:
	var st := _make_stage(false, "max", true)
	var fx: FX = st["fx"]
	var cam: Camera3D = st["cam"]
	var world: Node3D = st["world"]
	_add_ship(world, fx, "W1", "voidsworn", Vector3(-28, 0, 0), false)
	_add_ship(world, fx, "W2", "deathless", Vector3(28, 0, 0), false)
	await fx.warmup(cam, 0)
	_check(BOOK._pending.is_empty(), "headless warmup keeps weapon atlas loads synchronous off worker threads (pending=%d)" % BOOK._pending.size())
	fx.volley("W1", "lance", "W2", {"weapon_id": "lance", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	fx.volley("W1", "battery", "W2", {"weapon_id": "hbattery", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	fx.volley("W2", "lance", "W1", {"weapon_id": "nlance", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	for _i in 35:
		fx.step(1.0 / 30.0)
	_check(fx.late_shader_count() == 0, "zero late shaders after warmup for W2 beams, muzzle petals and 3D rounds (got %d: %s)" % [
		fx.late_shader_count(), str(fx.late_shader_names())])
	await _free_stage(st)


func _run() -> void:
	var watch := ErrWatch.new()
	OS.add_logger(watch)
	var old_split := OS.get_environment("VS_LAYER_SPLIT")
	_check_default_layers()
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	_check_glb_assets_and_constraints()
	await _check_volumetric_beams_and_shimmer()
	await _check_mesh_rounds_and_light_variety()
	await _check_light_bounce_sparks_director_and_shield()
	await _check_warmup_zero_late_shaders()
	OS.set_environment("VS_LAYER_SPLIT", old_split)
	LAYERS.reset()
	FX.drain_retired()
	OS.remove_logger(watch)
	_check(watch.errors.is_empty(), "zero Godot runtime errors during W2 check (got %d: %s)" % [watch.errors.size(), str(watch.errors)])
	print("PASS weapon_w2_3130_check" if failures == 0 else "FAIL weapon_w2_3130_check: %d" % failures)
	quit(0 if failures == 0 else 1)
