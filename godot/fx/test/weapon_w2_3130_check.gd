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


func _check_protected_mounts() -> void:
	var hull = preload("res://fx/fx_hull.gd").new()
	hull.turrets = [{"full": true}, {"full": true, "fitted_weapon": true, "slot": 4, "weapon": "pulsar"}]
	hull.flank_sacs.append(0)
	hull.flex_mounts.append(1)
	var aim := Vector3.RIGHT * 50.0
	hull.points["gun"] = [
		{"name": "iris", "iris": true, "slot": 0, "weapon": "pulsar", "f": Vector3.RIGHT, "n": Vector3.RIGHT},
		{"name": "sac", "tur": 0, "slot": 1, "weapon": "tendril", "p": Vector3.ZERO},
		{"name": "ordinary", "slot": 2, "weapon": "ion", "f": Vector3.RIGHT, "n": Vector3.RIGHT},
		{"name": "socket", "tur": 1, "slot": 4, "weapon": "pulsar"},
	]
	for row in [[0, "lance", "ordinary"], [-1, "lance", "ordinary"], [2, "pulsar", "ordinary"],
			[0, "pulsar", "iris"], [1, "tendril", "sac"], [4, "pulsar", "socket"],
			[4, "lance", ""], [1, "bioplasma", ""], [-1, "bioplasma", ""], [3, "tendril", ""]]:
		var points: Array = hull._gun_points(row[0], row[1], aim, Vector3.RIGHT)
		var names := points.map(func(pt): return pt["name"])
		var expected := [] if row[2] == "" else [row[2]]
		_check(names == expected, "slot %d %s selects %s (got %s)" % [row[0], row[1], expected, names])


func _check_layer_objects() -> void:
	for arm in ["off", "", "all"]:
		OS.set_environment("VS_LAYER_SPLIT", arm)
		LAYERS.reset()
		var st := _make_stage(false, "max", false)
		var fx: FX = st["fx"]
		for row in [["lance", "lance"], ["battery", "hbattery"]]:
			fx.volley_at(Vector3(-45, 0, 0), row[0], Vector3(45, 0, 0),
				{"weapon_id": row[1], "faction": "sunward", "shots": [true]})
		var seen := {}
		for i in 30:
			fx.step(0.02)
			for key in ["w2_beams", "w2_rounds", "w2_petals"]:
				for item in fx.dstate.get(key, []):
					var node: Node3D = item.get("mi", item.get("node"))
					if is_instance_valid(node) and node.visible:
						seen[key] = true
		_check(seen.size() == (0 if arm == "off" else 3),
			"%s emits expected W2 tubes, rounds and petals: %s" % [arm if arm else "default", seen.keys()])
		await _free_stage(st)
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	var low := _make_stage(false, "low", false)
	var tracer: ShaderMaterial = low["fx"].pools["null"].mi.material_override
	var flow := tracer.get_shader_parameter("w2_flow") as Texture2D
	_check(flow != null and flow.resource_path.ends_with("w2_weapon_flow.png")
		and SH.NULL_SLUG.contains("texture(w2_flow") and SH.NULL_SLUG.contains("smoothstep(0.0, 5.0, muzzle_px)"),
		"low quality null tracer samples authored wake with five-pixel start fade")
	await _free_stage(low)


func _check_moving_beam() -> void:
	for scenario in [[false, true], [false, false], [true, true], [true, false]]:
		var lance: bool = scenario[0]
		var hit: bool = scenario[1]
		var st := _make_stage(false, "max", false)
		var fx: FX = st["fx"]
		var a = _add_armed_ship(st["world"], fx, "A", "sunward" if lance else "glasswrights", Vector3(-30, 0, 0), [
			{"name": "hp_w2_lance_F_0" if lance else "hp_w0_pulsar_F_0", "pos": Vector3(8, 0, -1), "rot_y": -PI * 0.5, "r": 0.036}])
		var b = _add_ship(st["world"], fx, "B", "meridian", Vector3(30, 0, 0), false)
		var res := fx.volley("A", "lance", "B", {"weapon_id": "lance" if lance else "pulsar", "shots": [hit],
			"hits": [{"shield": 0, "hull": 4, "section": "mid"}] if hit else []})
		var fire := float(res["fires"][0])
		var start_local: Vector3 = a.xf().affine_inverse() * res["muzzles"][0]["p"]
		var end_local: Vector3 = b.xf().affine_inverse() * res["points"][0]
		var normal_local: Vector3 = a.xf().basis.inverse() * fx.dstate["beam_poses"].back()["normal"]
		for moment in [fire * 0.5, fire + 0.025, fire + 0.16, fire + 0.23]:
			a.root.position += Vector3(1.2, 0.4, -0.3)
			a.root.rotate_y(0.045)
			b.root.position += Vector3(-0.6, 0.8, 0.75)
			b.root.rotate_y(-0.035)
			fx.now = moment
			fx.step(0.001)
			var p: Vector3 = a.to_world(start_local)
			var q: Vector3 = b.to_world(end_local)
			var axis := (q - p).normalized()
			var pose: Dictionary = fx.dstate["beam_poses"].back()
			var charging: bool = moment < fire
			var muzzle_light := false
			var impact_light := false
			for light in pose["lights"]:
				var event: Array = light["event"]
				if not fx._lev.has(event):
					continue
				if light.has("site"):
					impact_light = true
					var normal: Vector3 = pose["contact"]["n"]
					_check(event[0].distance_to(q + normal * light["lift"]) < 0.001, "impact light stays above moving plate")
				elif light["charge"] == charging:
					muzzle_light = true
					var mn: Vector3 = a.xf().basis * normal_local
					var offset := axis + mn * float(light["distance"]) if charging else (mn + axis * 0.4).normalized() * float(light["distance"])
					_check(event[0].distance_to(p + offset) < 0.001, "light follows rotating barrel and live aim")
			_check(muzzle_light, "live charge light" if charging else "live sustained light")
			if hit and moment > fire + 0.1:
				_check(impact_light, "moving hull has a sustained contact light")
			if lance and not charging:
				var lenses := 0
				for part in pose["particles"]:
					if part["role"] != "lens" or part["fraction"] < 0.0:
						continue
					var packet: PackedFloat32Array = part["data"]
					var center := Vector3(packet[4], packet[5], packet[6])
					var aim := Vector3(packet[8], packet[9], packet[10])
					_check(center.distance_to(p.lerp(q, (lenses + 0.5) / 3.0)) < 0.001 and aim.distance_to(axis) < 0.001
						and absf(packet[16] - p.distance_to(q) * 1.38 / 3.0 * 0.9 * fx.unit) < 0.001,
						"distortion follows live beam center, axis and span")
					lenses += 1
				_check(lenses == 3, "all three lance distortion lenses follow the moving beam")
			var heat := false
			var found := false
			for pic in pose["pictures"]:
				var mi := pic["mi"] as MeshInstance3D
				if pic["end"] > fx.now and mi.visible:
					if pic["tip_lift"] >= 0.0:
						var n: Vector3 = pose["contact"]["n"]
						_check(mi.global_position.distance_to(q + n * pic["tip_lift"]) < 0.001,
							"target effect keeps its surface lift as the hull turns")
						if "lw_muzzle_heat" in str(mi.get_meta("pic_key")):
							heat = true
						continue
					found = true
					_check(mi.global_position.distance_to(p + axis * float(pic["offset"])) < 0.001,
						"charging or sustained emitter tracks live muzzle")
			_check(found, "moving beam has a live emitter at %.3f" % moment)
			if hit and moment > fire + 0.1:
				_check(heat, "live heat picture on moving target")
			if charging:
				if lance and not hit:
					break
				continue
			var tube: MeshInstance3D = fx.dstate["w2_beams"].back()["mi"]
			_check(tube.global_position.distance_to(p) < 0.001 and (tube.global_transform * Vector3.RIGHT).distance_to(q) < 0.001,
				"tube follows moving shooter and target at %.3f (hit=%s)" % [moment, hit])
			var ribbons: Array = pose["particles"].filter(func(part): return part["role"] == "ribbon")
			_check(ribbons.size() == 1, "one live ribbon per beam")
			if ribbons.size() == 1:
				var data: PackedFloat32Array = ribbons[0]["data"]
				var origin := Vector3(data[4], data[5], data[6])
				var tip := origin + Vector3(data[8], data[9], data[10]) * data[11]
				_check(origin.distance_to(p) < 0.001 and tip.distance_to(q) < 0.001,
					"packed ribbon follows both endpoints at %.3f (hit=%s)" % [moment, hit])
				_check(is_equal_approx(data[16], 0.036 * 2.35) and data[17] <= data[16]
					and is_equal_approx(tube.global_basis.y.length(), data[16]),
					"0.036 bore caps tube and ribbon diameter before quad padding")
		fx.park_encounter()
		_check(not fx.dstate.has("beam_poses"), "park clears beam poses immediately during %s" % ("charge" if fx.now < fire else "fire"))
		await _free_stage(st)
	_check(SH.RIBBON.contains("vInfo2 = vec2(L, diameter_px)") and SH.RIBBON.contains("vCol.a * aperture"),
		"projected bore bounds both ribbon colour and alpha independently of quad padding")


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
		if f in [WEAP.W2_BEAM_TUBE_FILE, WEAP.W2_MUZZLE_PETALS_FILE]:
			var mesh := WEAP._find_first_mesh(inst)
			var classes := {}
			for surface in mesh.get_surface_count():
				var colors = mesh.surface_get_arrays(surface)[Mesh.ARRAY_COLOR]
				if colors != null:
					for c in colors:
						for mask in [0.0, 0.5, 1.0]:
							var blue := 1.0 if f == WEAP.W2_MUZZLE_PETALS_FILE and mask == 0.0 else 0.0
							if absf(c.r - mask) < 0.005 and absf(c.b - blue) < 0.005:
								classes[mask] = true
			var expected := [0.0, 0.5, 1.0] if f == WEAP.W2_BEAM_TUBE_FILE else [0.0, 1.0]
			_check(classes.has_all(expected), "%s imported COLOR_0 has all linear mask classes %s" % [f, classes.keys()])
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
	_check(kits.get("sunward", []).has("torp") and kits.get("hullbreakers", []).has("rockets") and not kits.has("rounds"),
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
		["lance", "sunward", "lance", SH.RIB_LANCE, true],
		["lance", "meridian", "ion", SH.RIB_ION, true],
		["lance", "glasswrights", "pulsar", SH.RIB_PULSAR, false],
		["battery", "glasswrights", "turret", SH.RIB_NEEDLE, false],
		["lance", "eclipse", "nlance", SH.RIB_NULL_LANCE, true],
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
			if c[1] == "eclipse":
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
	fx.volley_at(Vector3(-24, 0, 0), "battery", Vector3(24, 0, 0), {"weapon_id": "hbattery", "faction": "sunward", "shots": [true]})
	fx.volley_at(Vector3(-24, 0, 0), "battery", Vector3(24, 0, 0), {"weapon_id": "turbo", "faction": "meridian", "shots": [true]})
	_check(fx.pools["dst"].emitted > dst_before, "heavy macro and plasma emit barrel heat shimmer distortion")
	await _free_stage(st)

	var st_calm := _make_stage(true, "max", false)
	var fxc: FX = st_calm["fx"]
	var d0: int = fxc.pools["dst"].emitted
	var rc := fxc.volley_at(Vector3(-24, 0, 0), "battery", Vector3(24, 0, 0), {"weapon_id": "hbattery", "faction": "sunward", "shots": [true]})
	fxc.now = float(rc["fires"][0]) + 0.02
	fxc.step(0.016)
	_check(fxc.pools["dst"].emitted == d0 and (fxc.dstate.get("w2_petals", []) as Array).is_empty(),
		"reduce_flashing / fx_calm disables barrel heat shimmer and muzzle petal flares")
	await _free_stage(st_calm)


func _check_mesh_rounds_and_light_variety() -> void:
	var st := _make_stage(false, "max", false)
	var fx: FX = st["fx"]
	var expected := [
		["battery", "hbattery", "sunward", "sunward_shell.glb"],
		["battery", "hbattery", "meridian", "slug_round.glb"],
		["battery", "hbattery", "eclipse", "eclipse_slug.glb"],
		["lance", "gauss", "eclipse", "eclipse_slug.glb"],
		["battery", "turret", "hullbreakers", "ashfall_shard.glb"],
		["battery", "scatter", "hullbreakers", "ashfall_shard.glb"],
		["bio", "bioplasma", "chorus", "chorus_glob.glb"],
		["battery", "shard", "glasswrights", "ithar_prism_dart.glb"],
		["battery", "turbo", "meridian", "plasma_orb.glb"],
		["battery", "laser", "sunward", "plasma_orb.glb"],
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
	for light_row in [["battery", "turret", "sunward"], ["battery", "autocannon", "meridian"]]:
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
	var a = _add_ship(world, fx, "A", "sunward", Vector3(-30, 0, 0), false)
	var t_metal = _add_ship(world, fx, "TM", "meridian", Vector3(26, 0, 0), false)
	var t_shield = _add_ship(world, fx, "TS", "meridian", Vector3(26, 0, 26), true)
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

	# The default Chorus response sheds wet drops and mist instead of metal sparks.
	fx.spr_kinds = {}
	fx.director.note_volley(fx.now, "A", "TB")
	var res_bio := fx.volley("A", "battery", "TB", {"weapon_id": "hbattery", "shots": [true],
		"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
	fx.now = fx.now + float(res_bio["impacts"][0]) + 0.05
	fx.step(0.016)
	_check(fx.spr_kinds.has(15) and fx.spr_kinds.has(20), "Chorus hull hit emits wet drops and mist")
	fx.spr_kinds = null

	# 3. A busy volley keeps every spark until frame cost rises. Manual clocks skip measurement.
	for _v in 16:
		fx.director.note_volley(fx.now, "A", "TM")
	fx.director.step(fx, 0.8)
	_check(fx.director.thin_at(Vector3(220, 0, 220)) == 0.0, "busy W2 volley keeps distant sparks on fast frames")
	fx.director.frame_ms = fx.director.FRAME_FULL_MS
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
	fx.director.frame_ms = 0.0
	fx.director.strain = 0.0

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
	_add_ship(world, fx, "W1", "sunward", Vector3(-28, 0, 0), false)
	_add_ship(world, fx, "W2", "eclipse", Vector3(28, 0, 0), false)
	await fx.warmup(cam, 0)
	var trail_warm := false
	for draw in fx.get_node("fx_warmup").find_children("*", "MeshInstance3D", true, false):
		if draw.mesh != WEAP.kit_trail_strip(fx): continue
		var mat := draw.material_override as ShaderMaterial
		trail_warm = mat != null and mat.shader.code.contains("uniform vec4 pts[64]") and mat.get_shader_parameter("count") == 64
		if trail_warm: break
	_check(trail_warm, "W2 warms the same 64-point strip and shader as live missiles")
	_check(BOOK._pending.is_empty(), "headless warmup keeps weapon atlas loads synchronous off worker threads (pending=%d)" % BOOK._pending.size())
	fx.volley("W1", "lance", "W2", {"weapon_id": "lance", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	fx.volley("W1", "battery", "W2", {"weapon_id": "hbattery", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	fx.volley("W2", "lance", "W1", {"weapon_id": "nlance", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	for _i in 35:
		fx.step(1.0 / 30.0)
	_check(fx.late_shader_count() == 0, "zero late shaders after warmup for W2 beams, muzzle petals and 3D rounds (got %d: %s)" % [
		fx.late_shader_count(), str(fx.late_shader_names())])
	await _free_stage(st)


func _add_armed_ship(world: Node3D, fx: FX, sid: String, faction: String, pos: Vector3, hps: Array, shielded := false, dims := Vector3(16.0, 4.0, 5.0)):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = dims
	bm.subdivide_width = 7
	bm.subdivide_depth = 3
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	mi.mesh = am
	body.add_child(mi)
	var hp_nodes: Dictionary = {}
	for spec in hps:
		var parent_node: Node3D = body
		if spec.has("turret"):
			var tname := String(spec["turret"])
			var tnode := body.get_node_or_null(tname) as Node3D
			if tnode == null:
				tnode = Node3D.new()
				tnode.name = tname
				tnode.position = spec["turret_pos"]
				tnode.basis = Basis(Vector3.UP, -PI * 0.5)
				body.add_child(tnode)
				var turn := Node3D.new()
				turn.name = tname + "_turn"
				tnode.add_child(turn)
			parent_node = tnode
		var hp := Node3D.new()
		hp.name = String(spec["name"])
		hp.position = spec["pos"]
		if spec.has("rot_y"):
			hp.basis = Basis(Vector3.UP, float(spec["rot_y"]))
		hp.set_meta("extras", {"radius": float(spec["r"])})
		parent_node.add_child(hp)
		hp_nodes[hp.name] = hp
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.9, "meshes": [mi], "shielded": shielded})
	var ship = fx.ship(sid)
	ship.set_meta("test_hps", hp_nodes)
	return ship


func _check_systemic_w2_visual_invariants() -> void:
	# Systemic regression guard for all 4 W2 visual defect classes across all weapon families and all 6 factions:
	#   1. Barrel-proportional beam sheath & bolt/round widths
	#   2. Conformal shield-surface anchoring across all weapon hits & shield breaks
	#   3. Barrel-flush muzzle sparks, embers, flashes and petals (no lingering detached whiskers)
	#   4. Exact firing-barrel hardpoint origin & zero empty-space launch gap across all 6 factions
	_check(not SH.NULL_SLUG.contains("smoothstep(0.0, 0.14, s)") and SH.NULL_SLUG.contains("muzzle_px = s * vShape.y"),
		"SH.NULL_SLUG anchors gauss traces flush at muzzle via pixel distance (no 14 pct empty-space gap)")
	_check(SH.W2_BEAM_TUBE.contains("edge_s = clamp(0.22 / max(beam_len") and SH.W2_BEAM_TUBE.contains("smoothstep(0.0, 0.45, ndv)"),
		"SH.W2_BEAM_TUBE anchors beam ends in world units and tapers outer sheath smoothly to zero at silhouette")
	_check(SH.RIBBON.contains("edge_s = clamp(0.20 / max(vInfo2.x") and SH.ECLIPSE_ARC.contains("edge_s = clamp(0.22 / max(vLen"),
		"SH.RIBBON and SH.ECLIPSE_ARC anchor beam origins in world units independent of target range")

	var st := _make_stage(false, "max", false)
	var fx: FX = st["fx"]
	var world: Node3D = st["world"]

	# Build multi-hardpoint ships representative of all 6 factions (with realistic GLB bore radii in world units).
	var sun = _add_armed_ship(world, fx, "sys_sun", "sunward", Vector3(-40, 0, 0), [
		{"name": "hp_w0_battery_P_0", "pos": Vector3(2.0, 0.0, -2.5), "r": 0.045},
		{"name": "hp_w1_battery_S_0", "pos": Vector3(2.0, 0.0, 2.5), "rot_y": PI, "r": 0.045},
		{"name": "hp_w2_lance_F_0", "pos": Vector3(8.0, -0.3, 0.0), "rot_y": -PI * 0.5, "r": 0.258},
	], true)
	var ecl = _add_armed_ship(world, fx, "sys_ecl", "eclipse", Vector3(-40, 0, 30), [
		{"name": "hp_w0_gauss_T_0", "pos": Vector3(0.15, 0.6, -2.0), "turret": "turret_1", "turret_pos": Vector3(3.8, 0.8, 0.0), "r": 0.047},
		{"name": "hp_w1_gauss_T_0", "pos": Vector3(0.15, 0.6, -2.0), "turret": "turret_2", "turret_pos": Vector3(-1.5, 0.8, 0.0), "r": 0.047},
		{"name": "hp_w2_doom_F_0", "pos": Vector3(7.4, 0.2, 0.0), "rot_y": -PI * 0.5, "r": 0.322},
		{"name": "hp_w3_gsentry_T_0", "pos": Vector3(0.08, 0.9, -1.2), "turret": "turret_0", "turret_pos": Vector3(-5.5, 1.1, 0.0), "r": 0.033},
	], false)
	var mer = _add_armed_ship(world, fx, "sys_mer", "meridian", Vector3(25, 0, 0), [
		{"name": "hp_w0_turbo_T_0", "pos": Vector3(-4.0, 1.3, 0.0), "rot_y": -PI * 0.5, "r": 0.310},
		{"name": "hp_w1_turbo_T_0", "pos": Vector3(4.2, 0.8, 0.0), "rot_y": -PI * 0.5, "r": 0.310},
		{"name": "hp_w2_ion_F_0", "pos": Vector3(6.8, 0.5, 0.0), "rot_y": -PI * 0.5, "r": 0.310},
	], true)
	var cor = _add_armed_ship(world, fx, "sys_cor", "hullbreakers", Vector3(25, 0, 30), [
		{"name": "hp_w0_scatter_P_0", "pos": Vector3(1.5, 0.2, -2.5), "r": 0.052},
		{"name": "hp_w1_scatter_S_0", "pos": Vector3(1.5, 0.2, 2.5), "rot_y": PI, "r": 0.052},
		{"name": "hp_w2_torp_F_0", "pos": Vector3(2.3, 2.0, 0.0), "rot_y": -PI * 0.5, "r": 0.142},
		{"name": "hp_w3_flak_T_0", "pos": Vector3(-5.0, 2.1, 0.0), "rot_y": -PI * 0.5, "r": 0.054},
	], true)
	var ith = _add_armed_ship(world, fx, "sys_ith", "glasswrights", Vector3(-40, 0, -30), [
		{"name": "hp_w0_pulsar_F_0", "pos": Vector3(8.0, 0.0, -2.0), "rot_y": -PI * 0.5, "r": 0.036},
		{"name": "hp_w1_pulsar_F_0", "pos": Vector3(8.0, 0.0, 2.0), "rot_y": -PI * 0.5, "r": 0.036},
		{"name": "hp_w2_turret_T_0", "pos": Vector3(2.5, 1.5, 0.0), "rot_y": -PI * 0.5, "r": 0.062},
	], true)
	var cho = _add_armed_ship(world, fx, "sys_cho", "chorus", Vector3(25, 0, -30), [
		{"name": "hp_w1_bioplasma_F_0", "pos": Vector3(7.5, -0.3, -1.4), "rot_y": -PI * 0.5, "r": 0.685},
		{"name": "hp_w1_bioplasma_F_1", "pos": Vector3(7.5, -0.3, 1.4), "rot_y": -PI * 0.5, "r": 0.685},
	], false)
	var broad_tgt = _add_ship(world, fx, "sys_broad", "meridian", Vector3(-40, 0, -60), true)
	var fwd_tgt = _add_ship(world, fx, "sys_fwd", "meridian", Vector3(90, 0, 0), true)

	# --- Invariant 1 & 4: Exact hardpoint origins + barrel-proportional beam sheaths across all 6 factions
	var origin_beam_cases := [
		[sun, "sys_sun", "sys_fwd", "lance", "lance", "hp_w2_lance_F_0", true],
		[sun, "sys_sun", "sys_broad", "battery", "hbattery", "hp_w0_battery_P_0", false],
		[ecl, "sys_ecl", "sys_cor", "lance", "gauss", "hp_w0_gauss_T_0", false],
		[ecl, "sys_ecl", "sys_cor", "lance", "doom", "hp_w2_doom_F_0", false],
		[ecl, "sys_ecl", "sys_cor", "lance", "nlance", "hp_w2_doom_F_0", true],
		[mer, "sys_mer", "sys_fwd", "lance", "ion", "hp_w2_ion_F_0", true],
		[mer, "sys_mer", "sys_fwd", "battery", "hturbo", "hp_w0_turbo_T_0", false],
		[cor, "sys_cor", "sys_fwd", "torp", "htorp", "hp_w2_torp_F_0", false],
		[cor, "sys_cor", "sys_sun", "battery", "hbattery", "hp_w0_scatter_P_0", false],
		[ith, "sys_ith", "sys_cho", "lance", "pulsar", "hp_w0_pulsar_F_0", true],
		[ith, "sys_ith", "sys_cho", "battery", "turret", "hp_w2_turret_T_0", true],
		[ith, "sys_ith", "sys_cho", "battery", "shard", "hp_w2_turret_T_0", false],
		[cho, "sys_cho", "sys_fwd", "bio", "bioplasma", "hp_w1_bioplasma_F_0", false],
	]
	for row in origin_beam_cases:
		var attacker = row[0]
		var att_id: String = row[1]
		var tgt_id: String = row[2]
		var kind: String = row[3]
		var wid: String = row[4]
		var expect_hp: String = row[5]
		var has_tube: bool = row[6]
		var hps_map: Dictionary = attacker.get_meta("test_hps")
		var hp_node: Node3D = hps_map[expect_hp]
		var expected_r: float = float((hp_node.get_meta("extras") as Dictionary)["radius"])
		var beams_before: int = (fx.dstate.get("w2_beams", []) as Array).size()
		var rounds_before: int = (fx.dstate.get("w2_rounds", []) as Array).size()
		var res := fx.volley(att_id, kind, tgt_id, {"weapon_id": wid, "shots": [true],
			"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
		var muzzles: Array = res.get("muzzles", [])
		_check(not muzzles.is_empty(), "systemic %s/%s resolved a firing muzzle" % [attacker.faction, wid])
		if not muzzles.is_empty():
			var mp: Vector3 = muzzles[0]["p"]
			# Check against every compatible hardpoint node on attacker (guns() rotates through matching points).
			var min_hp_dist := INF
			for hname in hps_map:
				var hn: Node3D = hps_map[hname]
				min_hp_dist = minf(min_hp_dist, mp.distance_to(hn.global_position))
			var tol := 0.25 if expect_hp.contains("_T_") and attacker == ecl else 0.05
			_check(min_hp_dist <= tol,
				"systemic %s/%s starts flush on authored barrel hardpoint (gap=%.4f <= %.2f)" % [attacker.faction, wid, min_hp_dist, tol])
		var fire_t: float = fx.now + float(res["fires"][0])
		fx.now = fire_t + 0.02
		fx.step(0.016)
		if has_tube:
			var beams: Array = fx.dstate.get("w2_beams", [])
			_check(beams.size() > beams_before, "systemic %s/%s spawned W2 volumetric beam tube" % [attacker.faction, wid])
			if beams.size() > beams_before:
				var b: Dictionary = beams.back()
				var diam: float = float(b.get("sheath_diameter", 999.0))
				var ship_beam: float = float(attacker.hull.W)
				_check(diam <= 0.45 * ship_beam + 1e-4,
					"systemic %s/%s sheath diameter %.3f <= 0.45 * ship_beam (%.3f)" % [attacker.faction, wid, diam, 0.45 * ship_beam])
				_check(diam <= 2.5 * expected_r + 1e-4,
					"systemic %s/%s sheath diameter %.3f <= 2.5 * muzzle_radius (%.3f)" % [attacker.faction, wid, diam, 2.5 * expected_r])
				_check((b["from"] as Vector3).distance_to(muzzles[0]["p"]) < 0.01,
					"systemic %s/%s beam tube origin matches muzzle with zero gap" % [attacker.faction, wid])
		var rounds: Array = fx.dstate.get("w2_rounds", [])
		if rounds.size() > rounds_before:
			var rd: Dictionary = rounds.back()
			_check(float(rd["sc"]) <= float(attacker.hull.W) * 0.14 + 0.001,
				"systemic %s/%s 3D round scale %.3f stays hull-proportional" % [attacker.faction, wid, float(rd["sc"])])
		fx.now += 1.6
		fx.step(0.016)

	# --- Invariant 2: Conformal shield-surface anchoring across ALL weapon kinds & ALL 4 shielded factions
	var shield_targets := [sun, mer, cor, ith]
	var shield_weapons := [
		["battery", "turret", "sunward"],
		["lance", "lance", "sunward"],
		["lance", "ion", "meridian"],
		["lance", "gauss", "eclipse"],
		["battery", "hbattery", "sunward"],
		["battery", "autocannon", "meridian"],
		["battery", "turbo", "meridian"],
		["battery", "shard", "glasswrights"],
		["torp", "torp", "sunward"],
		["torp", "htorp", "hullbreakers"],
		["torp", "startorp", "glasswrights"],
	]
	var checked_ripples := 0
	var checked_breaks := 0
	for s_idx in shield_targets.size():
		var stgt = shield_targets[s_idx]
		var sc: Vector3 = stgt.hull.shield_centre()
		var rad: Vector3 = stgt.hull.shield_radii()
		var inv_s: Transform3D = stgt.xf().affine_inverse()
		var hit_from: Vector3 = stgt.to_world(sc + Vector3(0.0, 2.0, 45.0))
		for wrow in shield_weapons:
			var wkind: String = wrow[0]
			var wid: String = wrow[1]
			var wfac: String = wrow[2]
			var spt: Dictionary = stgt.shield_point(hit_from)
			var lk: String = WEAP.look_of(wkind, wid, wfac)
			var torp := lk in ["torp", "rockets", "star"]
			var beam := lk in ["lance", "ion", "pulsar", "doom", "nlance", "needle"]
			var light := lk in ["las", "auto", "flak"]
			var hit_t: float = fx.now + 0.02
			WEAP._shield_impact(fx, lk, 2, stgt, spt.duplicate(), hit_t, (spt["p"] - hit_from).normalized(),
				stgt.scale_k(), 0.35 if beam else 0.0, torp, beam, false, light, Color.WHITE, 0.5, false)
			fx.now = hit_t + 0.04
			fx.step(0.016)
			var found_ripple := false
			for child in fx.get_children():
				if child is MeshInstance3D and child.visible and String(child.get_meta("combat_vfx_asset", "")) == "shield_impact_ripple":
					var mi := child as MeshInstance3D
					var mat := mi.material_override as ShaderMaterial
					if mat == null or not is_equal_approx(float(mat.get_shader_parameter("born")), hit_t):
						continue
					found_ripple = true
					checked_ripples += 1
					var smode := float(mat.get_shader_parameter("surface_mode"))
					var curve: Vector2 = mat.get_shader_parameter("dome_curve")
					var vel: Vector3 = mat.get_shader_parameter("velocity")
					var lp: Vector3 = (inv_s * mi.global_position) - sc
					var surf_err: float = mi.global_position.distance_to(spt["p"])
					var expect_n: Vector3 = (spt["n"] as Vector3).normalized()
					var ndot: float = mi.global_basis.z.normalized().dot(expect_n)
					_check(is_equal_approx(smode, 1.0) and curve.x > 0.0 and curve.y > 0.0 and vel.length() < 0.001,
						"shield ripple %s/%s uses conformal surface_mode with dome curvature and zero drift" % [stgt.faction, wid])
					if stgt._shield_tm != null:
						_check(surf_err <= 0.05 and ndot >= 0.96,
							"shield ripple %s/%s sits flush ON rendered shield cage (err=%.4f, ndot=%.3f)" % [stgt.faction, wid, surf_err, ndot])
					else:
						var ellip_d: float = (lp / rad).length()
						_check(absf(ellip_d - 1.0) <= 0.04 and ndot >= 0.96,
							"shield ripple %s/%s lies ON shield ellipsoid (ellip=%.3f, ndot=%.3f)" % [stgt.faction, wid, ellip_d, ndot])
					_check(mi.mesh is QuadMesh and (mi.mesh as QuadMesh).subdivide_width >= 4,
						"shield ripple %s/%s uses subdivided conformal patch mesh" % [stgt.faction, wid])
			_check(found_ripple, "shield ripple spawned for %s hit by %s" % [stgt.faction, wid])
			fx.now += 0.9
			fx.step(0.016)
		# Shield break conformal check on each shielded faction (plus live target-motion follower check)
		var bpt: Dictionary = stgt.shield_point(hit_from)
		var bt: float = fx.now + 0.02
		load("res://fx/layers/shield.gd").break_shock(fx, bpt["p"], bpt["n"], bt, stgt.scale_k(), Color(0.4, 0.8, 1.0), 3.0, 0.30, true, stgt)
		fx.now = bt + 0.04
		fx.step(0.016)
		var break_nodes: Array = []
		for child in fx.get_children():
			if child is MeshInstance3D and child.visible and (String(child.get_meta("combat_vfx_asset", "")) == "shield_break_shatter"
					or String(child.name).begins_with("fx_weapon_lw_shield_break_ring")):
				var mi := child as MeshInstance3D
				var mat := mi.material_override as ShaderMaterial
				if mat == null or not is_equal_approx(float(mat.get_shader_parameter("born")), bt):
					continue
				checked_breaks += 1
				break_nodes.append(mi)
				var smode := float(mat.get_shader_parameter("surface_mode"))
				var vel: Vector3 = mat.get_shader_parameter("velocity")
				var surf_err: float = mi.global_position.distance_to(bpt["p"])
				var expect_n: Vector3 = (bpt["n"] as Vector3).normalized()
				var ndot: float = mi.global_basis.z.normalized().dot(expect_n)
				_check(is_equal_approx(smode, 1.0) and vel.length() < 0.001 and surf_err <= 0.05 and ndot >= 0.96,
					"shield break %s/%s lies conformal ON shield surface (err=%.4f, ndot=%.3f)" % [stgt.faction, mi.name, surf_err, ndot])
		# Verify follower tracking when the target ship bobs/moves mid-break
		if not break_nodes.is_empty():
			var shift := Vector3(0.0, 1.25, -0.75)
			stgt.root.position += shift
			fx.step(0.016)
			for bnode in break_nodes:
				var mi := bnode as MeshInstance3D
				var moved_err: float = mi.global_position.distance_to((bpt["p"] as Vector3) + shift)
				_check(moved_err <= 0.05, "shield break %s/%s tracks moving target dome (err=%.4f)" % [stgt.faction, mi.name, moved_err])
			stgt.root.position -= shift
		fx.now += 0.9
		fx.step(0.016)
	# Also verify pure ellipsoid fallback (when _shield_tm == null) keeps normalized ellipsoid distance ~1.0
	var saved_tm = mer._shield_tm
	mer._shield_tm = null
	var e_from: Vector3 = mer.to_world(mer.hull.shield_centre() + Vector3(0.0, 2.0, 45.0))
	var ept: Dictionary = mer.shield_point(e_from)
	var et: float = fx.now + 0.02
	WEAP._shield_impact(fx, "las", 2, mer, ept.duplicate(), et, (ept["p"] - e_from).normalized(),
		mer.scale_k(), 0.0, false, false, false, true, Color.WHITE, 0.5, false)
	fx.now = et + 0.04
	fx.step(0.016)
	var ellip_checked := false
	for child in fx.get_children():
		if child is MeshInstance3D and child.visible and String(child.get_meta("combat_vfx_asset", "")) == "shield_impact_ripple":
			var mi := child as MeshInstance3D
			var mat := mi.material_override as ShaderMaterial
			if mat != null and is_equal_approx(float(mat.get_shader_parameter("born")), et):
				var lp: Vector3 = (mer.xf().affine_inverse() * mi.global_position) - mer.hull.shield_centre()
				var rad_m: Vector3 = mer.hull.shield_radii()
				var ed: float = (lp / rad_m).length()
				var en: Vector3 = (mer.xf().basis * (lp / (rad_m * rad_m)).normalized()).normalized()
				var nd: float = mi.global_basis.z.normalized().dot(en)
				ellip_checked = true
				_check(absf(ed - 1.0) <= 0.03 and nd >= 0.98,
					"ellipsoid shield ripple lies ON ellipsoid shell (ellip=%.4f, ndot=%.4f)" % [ed, nd])
	mer._shield_tm = saved_tm
	_check(ellip_checked, "verified conformal ellipsoid shield fallback distance ~1.0")
	fx.now += 0.9
	fx.step(0.016)
	_check(checked_ripples == shield_targets.size() * shield_weapons.size(),
		"verified conformal shield ripples across all %d faction x weapon pairs" % [checked_ripples])
	_check(checked_breaks >= shield_targets.size() * 2,
		"verified conformal shield break shatter + ring across all 4 shielded factions (%d checked)" % [checked_breaks])

	# --- Invariant 3: Barrel-flush muzzle embers/sparks/flashes across kinetic, energy, gauss & beam weapons
	var ember_cases := [
		["sys_sun", "sys_broad", "battery", "hbattery"],
		["sys_cor", "sys_sun", "battery", "autocannon"],
		["sys_cor", "sys_sun", "battery", "scatter"],
	]
	var embers_checked := 0
	for erow in ember_cases:
		var res := fx.volley(erow[0], erow[2], erow[1], {"weapon_id": erow[3], "shots": [true],
			"hits": [{"shield": 0, "hull": 6, "section": "mid"}]})
		var mp: Vector3 = res["muzzles"][0]["p"]
		var ft: float = fx.now + float(res["fires"][0])
		fx.now = ft
		var seen_this := {}
		for _s in 8:
			fx.step(0.016)
			for child in fx.get_children():
				if child is MeshInstance3D and child.visible and String(child.name).begins_with("fx_weapon_lw_muzzle_embers_macro"):
					var mi := child as MeshInstance3D
					var key := "%d:%d" % [mi.get_instance_id(), int(mi.get_meta("pic_gen", 0))]
					if seen_this.has(key):
						continue
					seen_this[key] = true
					var mat := mi.material_override as ShaderMaterial
					var life := float(mat.get_shader_parameter("lifetime"))
					var dist_m := mi.global_position.distance_to(mp)
					embers_checked += 1
					_check(life <= 0.30 and dist_m <= 0.85,
						"muzzle embers %s/%s stay flush at barrel mouth and flash-coupled (life=%.2f, dist=%.2f)" % [erow[0], erow[3], life, dist_m])
		_check(not seen_this.is_empty(), "muzzle embers spawned for %s/%s" % [erow[0], erow[3]])
		fx.now += 0.6
		fx.step(0.016)
	_check(embers_checked >= ember_cases.size(), "verified muzzle ember anchoring across kinetic weapon types (%d checked)" % [embers_checked])

	# --- Invariant 4b: _find_bow() catches a low bow cannon below box.get_center().y (e.g. V16_37 lance nose)
	var prow_body := Node3D.new()
	world.add_child(prow_body)
	prow_body.position = Vector3(-40, 0, -90)
	var upper_hull := MeshInstance3D.new()
	var ub := BoxMesh.new()
	ub.size = Vector3(12.0, 4.0, 4.0)
	var uam := ArrayMesh.new()
	uam.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ub.get_mesh_arrays())
	upper_hull.mesh = uam
	upper_hull.position = Vector3(0.0, 1.0, 0.0)
	prow_body.add_child(upper_hull)
	var low_cannon := MeshInstance3D.new()
	var lb := BoxMesh.new()
	lb.size = Vector3(5.0, 0.8, 0.8)
	var lam := ArrayMesh.new()
	lam.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, lb.get_mesh_arrays())
	low_cannon.mesh = lam
	low_cannon.position = Vector3(7.0, -0.6, 0.0)
	prow_body.add_child(low_cannon)
	fx.add_ship("sys_prow", prow_body, {"faction": "sunward", "cls": "Cruiser", "size": 0.9,
		"meshes": [upper_hull, low_cannon], "shielded": false})
	var prow_ship = fx.ship("sys_prow")
	_check(prow_ship.hull.bow.x >= 9.0,
		"_find_bow() finds low bow cannon tip (bow.x=%.2f >= 9.0, not upper brow at 6.0)" % [prow_ship.hull.bow.x])

	await _free_stage(st)


func _run() -> void:
	var watch := ErrWatch.new()
	OS.add_logger(watch)
	var old_split := OS.get_environment("VS_LAYER_SPLIT")
	_check_default_layers()
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	_check_glb_assets_and_constraints()
	_check_protected_mounts()
	await _check_layer_objects()
	await _check_moving_beam()
	await _check_volumetric_beams_and_shimmer()
	await _check_mesh_rounds_and_light_variety()
	await _check_light_bounce_sparks_director_and_shield()
	await _check_systemic_w2_visual_invariants()
	await _check_warmup_zero_late_shaders()
	OS.set_environment("VS_LAYER_SPLIT", old_split)
	LAYERS.reset()
	FX.drain_retired()
	OS.remove_logger(watch)
	_check(watch.errors.is_empty(), "zero Godot runtime errors during W2 check (got %d: %s)" % [watch.errors.size(), str(watch.errors)])
	print("PASS weapon_w2_3130_check" if failures == 0 else "FAIL weapon_w2_3130_check: %d" % failures)
	quit(0 if failures == 0 else 1)
