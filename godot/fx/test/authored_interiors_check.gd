extends SceneTree
# issue 1077: these checks measure the multi-cut split (two cuts, three sections, staged parting), which stays the
# death_story="off" path; the default one-crack strained death has its own check, fx/test/death_story_check.gd.
# Issue 557: the written GLB drives the same reader used by damage and death.
const HULL = preload("res://fx/fx_hull.gd")
const DEATH = preload("res://fx/fx_death.gd")
const BREACH = preload("res://fx/fx_breach.gd")
const FX = preload("res://fx/fx.gd")
const GUARD = preload("res://tools/ci/check_guard.gd")
const ROOT = preload("res://tools/ci/world_root.gd")
const HT = preload("res://render/hull_table.gd")
const CRAFT_GLB = preload("res://tools/ci/craft_glb.gd")
const CUT_UV = preload("res://fx/test/death_interiors_check.gd")
const RULE_TABLES = "res://rules/data/tables.json"
var failures := 0


class _RouteProbe:
	var faction := ""
	var hull: Object

func _init() -> void:
	GUARD.arm(self, "authored_interiors_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)

func _valid_cut_uv(arr: Array, pixels: float, density: float) -> bool:
	# On near-collinear caps the float32 projection can lose the entire
	# short axis. Measure the stored vertices and UVs in scalar doubles.
	if not arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array: return false
	if arr[Mesh.ARRAY_TEX_UV].size() != arr[Mesh.ARRAY_VERTEX].size(): return false
	var stats := CUT_UV._cut_uv_array_stats_double(arr, pixels)
	return stats.checked > 0 and is_finite(stats.min_s_min) and stats.min_s_min >= density and stats.max_stretch <= 1.25


static func _game_ship_from_bytes(bytes: PackedByteArray) -> String:
	if bytes.size() < 20 or bytes.slice(0, 4).get_string_from_ascii() != "glTF":
		return ""
	var chunk_len := bytes.decode_u32(12)
	if bytes.size() < 20 + chunk_len:
		return ""
	var doc: Variant = JSON.parse_string(bytes.slice(20, 20 + chunk_len).get_string_from_utf8())
	if not doc is Dictionary:
		return ""
	var asset: Variant = (doc as Dictionary).get("asset", {})
	var ex: Variant = (asset as Dictionary).get("extras", {}) if asset is Dictionary else {}
	var gs: Variant = (ex as Dictionary).get("game_ship", "") if ex is Dictionary else ""
	return gs if gs is String else ""


# The data.js id a written ship was exported for (export7 writes it in the asset extras), read from the GLB's JSON chunk.
static func _game_ship(path: String) -> String:
	if path.is_empty():
		return ""
	var bytes := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".gz") and not bytes.is_empty():
		bytes = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	return _game_ship_from_bytes(bytes)


static func _fake_glb(json_text: String) -> PackedByteArray:
	var json_bytes := json_text.to_utf8_buffer()
	var buf := PackedByteArray()
	buf.resize(20)
	buf.encode_u32(0, 0x46546C67)   # "glTF" little-endian
	buf.encode_u32(4, 2)
	buf.encode_u32(8, 20 + json_bytes.size())
	buf.encode_u32(12, json_bytes.size())
	buf.encode_u32(16, 0x4E4F534A)  # "JSON" little-endian
	buf.append_array(json_bytes)
	return buf


static func _load_hulls() -> Dictionary:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(RULE_TABLES))
	if not doc is Dictionary:
		return {}
	var tables: Variant = (doc as Dictionary).get("tables", {})
	if not tables is Dictionary:
		return {}
	var hulls: Variant = (tables as Dictionary).get("HULLS", {})
	return hulls as Dictionary if hulls is Dictionary else {}


# Match death_seam_check.gd: resolve faction and class from the GLB's game_ship in rules tables,
# falling back to HT.AI_HULLS by code and then to the built-in Hullbreaker cruiser fixture.
static func _ship_info(gs: String, code: String, hulls: Dictionary) -> Dictionary:
	if not gs.is_empty() and hulls.has(gs) and hulls[gs] is Dictionary:
		var row: Dictionary = hulls[gs]
		var fac: Variant = row.get("fac", "")
		var cls: Variant = row.get("cls", "")
		if fac is String and cls is String and not fac.is_empty() and not cls.is_empty():
			return {"faction": fac, "cls": cls, "size": 0.8}
	if not code.is_empty():
		for key in HT.AI_HULLS:
			if str(HT.AI_HULLS[key]) != code:
				continue
			var parts := str(key).split("|")
			if parts.size() == 2 and parts[0] != "craft" and parts[0] != "obj":
				return {"faction": parts[0], "cls": parts[1], "size": 0.8}
	return {"faction": "hullbreakers", "cls": "Cruiser", "size": 0.8}


func _check_ship_info_and_route(hulls: Dictionary) -> void:
	check(not hulls.is_empty(), "rules tables HULLS loaded for ship faction/class resolution")
	check(_game_ship("") == "", "empty ship path resolves no game_ship")
	check(_game_ship_from_bytes(_fake_glb('{"asset":{"extras":{"game_ship":"h_picket"}}}')) == "h_picket",
		"GLB JSON chunk reader extracts asset.extras.game_ship")
	check(_game_ship_from_bytes(_fake_glb('{"asset":{}}')) == "",
		"GLB JSON chunk without extras resolves no game_ship")
	var open_bay_v2 := [
		["h_picket", "H7_23", "meridian", "Frigate", false],
		["h_interdictor", "H8_23", "meridian", "Destroyer", false],
		["cathedral", "V17_37", "sunward", "Battleship", true],
		["reliquary", "V18_51", "sunward", "Carrier", true],
	]
	for spec in open_bay_v2:
		var gs: String = spec[0]
		var code: String = spec[1]
		var want_fac: String = spec[2]
		var want_cls: String = spec[3]
		var has_span: bool = spec[4]
		var info := _ship_info(gs, code, hulls)
		check(str(info["faction"]) == want_fac and str(info["cls"]) == want_cls,
			"%s (%s) resolves to %s %s (got %s %s)" % [code, gs, want_fac, want_cls, info["faction"], info["cls"]])
		var by_code := _ship_info("", code, hulls)
		check(str(by_code["faction"]) == want_fac and str(by_code["cls"]) == want_cls,
			"%s code fallback resolves to %s %s (got %s %s)" % [code, want_fac, want_cls, by_code["faction"], by_code["cls"]])
		var h := HULL.new()
		h.destruct_v2 = {"version": 2}
		h.wreck_skin_ratio = 0.011
		h.seams = [{"at": Vector3.ZERO}]
		if has_span:
			h.seams.append({"at": Vector3.ZERO, "span": [-1.0, 1.0]})
		var probe := _RouteProbe.new()
		probe.faction = str(info["faction"])
		probe.hull = h
		check(not DEATH._uses_label_split(probe),
			"%s (%s open-bay v2) routes through _cut, not _split_labels" % [code, want_fac])
	var v16 := _ship_info("penitent", "V16_37", hulls)
	var v16_code := _ship_info("", "V16_37", hulls)
	check(str(v16["faction"]) == "sunward" and str(v16["cls"]) == "Cruiser"
		and str(v16_code["faction"]) == "sunward" and str(v16_code["cls"]) == "Cruiser",
		"V16_37 resolves to sunward Cruiser")
	var h_v16 := HULL.new()
	h_v16.wreck_skin_ratio = 0.011
	var p_v16 := _RouteProbe.new()
	p_v16.faction = str(v16["faction"])
	p_v16.hull = h_v16
	check(not DEATH._uses_label_split(p_v16), "V16_37 (sunward open-bay v1) routes through _cut, not _split_labels")
	h_v16.destruct_v2 = {"version": 2}
	check(not DEATH._uses_label_split(p_v16), "V16_37 (sunward open-bay v2) routes through _cut, not _split_labels")
	var fallback := _ship_info("", "", hulls)
	check(str(fallback["faction"]) == "hullbreakers" and str(fallback["cls"]) == "Cruiser",
		"built-in fixture falls back to hullbreakers Cruiser")
	var v2_fix := _ship_info("", "destruct_v2_fixture", hulls)
	check(str(v2_fix["faction"]) == "hullbreakers" and str(v2_fix["cls"]) == "Cruiser",
		"zero-skin v2 fixture falls back to hullbreakers Cruiser")
	var h_noskin := HULL.new()
	h_noskin.destruct_v2 = {"version": 2}
	h_noskin.wreck_skin_ratio = 0.0
	var p_noskin := _RouteProbe.new()
	p_noskin.faction = str(v2_fix["faction"])
	p_noskin.hull = h_noskin
	check(DEATH._uses_label_split(p_noskin), "zero-skin v2 fixture stays on _split_labels")
	var eclipse := _ship_info("d_harvester", "D21_23", hulls)
	check(str(eclipse["faction"]) == "eclipse" and str(eclipse["cls"]) == "Cruiser",
		"D21_23 resolves to eclipse Cruiser")
	var h_eclipse := HULL.new()
	h_eclipse.destruct_v2 = {"version": 2}
	h_eclipse.wreck_skin_ratio = 0.011
	var p_eclipse := _RouteProbe.new()
	p_eclipse.faction = str(eclipse["faction"])
	p_eclipse.hull = h_eclipse
	check(DEATH._uses_label_split(p_eclipse), "Eclipse v2 cruiser stays on _split_labels")
	var noisy_break := {
		"at": Vector3.ZERO, "n": Vector3.RIGHT, "side": Vector3.FORWARD,
		"zk": 0.0, "k": 0.0, "waves": [[Vector3.ZERO, PI * 1.5, 0.05]],
	}
	var shifted_break := noisy_break.duplicate()
	shifted_break["at"] = Vector3(0.04, 0.0, 0.0)
	var p0 := {"breaks": [noisy_break]}
	var p1 := {"breaks": [shifted_break]}
	var probe_q := Vector3(0.012, 0.0, 0.0)
	check(DEATH._plan_main(p0, probe_q) == DEATH._plan_main(p1, probe_q),
		"opposing tear wave masks tight seam probe before wave stripping")
	var p0_flat := _plan_without_waves(p0)
	var p1_flat := _plan_without_waves(p1)
	check(DEATH._plan_main(p0_flat, probe_q) == 1 and DEATH._plan_main(p1_flat, probe_q) == 0,
		"wave-stripped seam plan detects ownership flip on tight seams")
	check(not (p0["breaks"][0]["waves"] as Array).is_empty(),
		"_plan_without_waves preserves original plan waves")

func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var ship: Node3D
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] != "--legacy-cache" and CRAFT_GLB.is_craft(args[0]):
		print("AUTHORED_INTERIORS skipped: %s is a strike craft (cls Squadron): no rooms, its death is a hidden spark (fx_death.gd _wing_death)" % args[0])
		print("AUTHORED_INTERIORS failures=0 interior_triangles=0")
		quit(0)
		return
	if not args.is_empty() and args[0] == "--legacy-cache":
		var manifest = JSON.parse_string(FileAccess.get_file_as_string("res://gen/manifest.json"))
		var count := 0
		for code in manifest.get("ships", {}):
			var old_ship: Node3D = load(manifest.ships[code].res).instantiate()
			world.add_child(old_ship)
			var h := HULL.new()
			h._authored(old_ship)
			check(not h.authored and h.seams.is_empty(), "legacy asset must keep #167: " + code)
			var meshes: Array = old_ship.find_children("*", "MeshInstance3D", true, false)
			var native := PackedVector3Array()
			for mi in meshes: native.append_array((old_ship.global_transform.affine_inverse() * mi.global_transform) * mi.mesh.get_faces())
			check(native == HULL.faces_of(old_ship, meshes), "legacy outside BVH triangles unchanged: " + code)
			old_ship.free()
			count += 1
		check(count >= 33, "legacy PC cache coverage must not silently skip missing assets")
		world.queue_free()
		print("LEGACY_CACHE ships=%d failures=%d" % [count, failures])
		quit(1 if failures else 0)
		return
	var ship_path := ""
	if not args.is_empty():
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		ship_path = args[0].replace("\\", "/")
		if ship_path.ends_with(".gz"):
			var raw := FileAccess.get_file_as_bytes(ship_path)
			var bytes := raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP) if not raw.is_empty() else PackedByteArray()
			check(not bytes.is_empty() and doc.append_from_buffer(bytes, ship_path.get_base_dir(), state) == OK, "written GLB loads")
		else:
			check(doc.append_from_file(ship_path, state) == OK, "written GLB loads")
		ship = doc.generate_scene(state)
	else:
		ship = Node3D.new()
		var mi := MeshInstance3D.new()
		var mesh := ArrayMesh.new()
		var box := BoxMesh.new()
		box.size = Vector3(30, 6, 10)
		box.subdivide_width = 39; box.subdivide_depth = 13; box.subdivide_height = 9
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		var deck := BoxMesh.new()
		deck.size = Vector3(28, 0.3, 8)
		deck.subdivide_width = 39
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, deck.get_mesh_arrays())
		var interior := StandardMaterial3D.new()
		interior.resource_name = "fixture_inside_0"
		mesh.surface_set_material(1, interior)
		mi.mesh = mesh
		ship.add_child(mi)
		ship.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["fixture_inside_0"],
			"seams": [{"p": [-7, 0, 0], "n": [1, 0, 0]}, {"p": [5, 0, 0], "n": [1, 0, 0]},
				{"p": [0, 0, 0], "n": [0, 1, 0], "span": [-7, 5]}]})
	HULL.separate_imported_rooms(ship)
	# Issues 1309 and 1355: rooted the way the game roots it (tools/ci/world_root.gd): an unscaled node at world size, the
	# ship scaled under it (scaling the root left a written GLB, about one unit long, analysed at file size)
	# A written GLB is held at the length the game draws it (its code and class); only the built fixture keeps a fixed scale.
	var holder := ROOT.hold(world, ship, -1.0, 1.7 if args.is_empty() else -1.0)
	holder.position = Vector3(2, 3, 4)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "off", "quality": "low", "camera": null, "shake": 0.0})
	var hulls := _load_hulls()
	_check_ship_info_and_route(hulls)
	var gs := _game_ship(ship_path)
	var cc := ROOT.code_and_class(ship)
	var code := str(cc[0]) if not str(cc[0]).is_empty() else (ship_path.get_file().trim_suffix(".gz").get_basename() if not ship_path.is_empty() else "")
	var pilot := not args.is_empty() and (code == "V16_37" or args[0].get_file().get_basename() == "V16_37")
	var info := _ship_info(gs, code, hulls)
	print("AUTHORED_INTERIORS runs as %s %s (%s)" % [info["faction"], info["cls"], gs if not gs.is_empty() else (code if not code.is_empty() else "fixture")])
	fx.add_ship("authored", holder, info)
	var s = fx.ship("authored")
	check(ROOT.at_game_size(s, ROOT.held_length(s.root)), ROOT.size_note(s, ROOT.held_length(s.root)))
	check(s.hull.authored, "GLB extras reached hull reader")
	if "--open-bays" in args or "--require-paint" in args:
		check(pilot and s.hull.wreck_skin_ratio > 0.0, "V16_37 has the open bay export marker and authored skin thickness")
	# issue 532 (R225 (c): a check reads the ship's own numbers): the seams the ship carries, counted from its own
	# voidsworn_destruct record, never the fixture's two transverse and one longitudinal (A17 has two transverse, A16 three)
	var own_seams := 0
	for nd in [ship] + ship.find_children("*", "Node3D", true, false):
		var ex = nd.get_meta("extras", {})
		var dc = nd.get_meta("voidsworn_destruct", ex.get("voidsworn_destruct", {}) if ex is Dictionary else {})
		if not dc is Dictionary or int(dc.get("version", 0)) != 1: continue
		own_seams += (dc.get("seams", []) as Array).size()
	check(own_seams > 0 and s.hull.seams.size() == own_seams, "every authored seam survived (%d of %d)" % [s.hull.seams.size(), own_seams])
	var labelled: bool = DEATH._uses_label_split(s)
	var job: Dictionary
	if labelled:
		fx.death("authored", "big")
		var until := Time.get_ticks_msec() + 15000
		while not s.has_meta("death_split_route") and Time.get_ticks_msec() < until:
			fx.step(1.0 / 60.0)
			await process_frame
		check(s.get_meta("death_split_route", "") == "labels", "the written ship opens its authored Stage 7 joints")
		job = s.get_meta("cut_job", {})
	else:
		job = await _legacy_cut(fx, s, holder, own_seams)
	if not job.has("surfs") or not job.get("out") is Array:
		check(false, "the cut returned room surfaces and wreck pieces")
		quit(1)
		return
	var interior_triangles := 0
	var original_area := 0.0
	var piece_area := 0.0
	var cut_faces := 0
	var metrics := Vector2.ZERO
	var density := 0.0
	if s.hull.wreck_skin_ratio > 0.0:
		metrics = DEATH._cut_texel_maps(job.surfs)
		density = DEATH._hull_texel_density(job.surfs, metrics.x)
	if "--require-paint" in args:
		check(density > 0.0 and metrics.y > 0.0, "painted proof has measured hull atlas and cut trim density")
		var fixtures := {}
		for sd in job.surfs:
			var material := sd.mat as BaseMaterial3D
			if not sd.interior or material == null or fixtures.has(material) or not material.emission_enabled:
				continue
			check(material.emission_texture != null, "each physical light has an emission map, never a flat fill")
			fixtures[material] = int(HULL.interior_role(material)[0])
		check(fixtures.size() == 2 and fixtures.values().has(2) and fixtures.values().has(0),
			"only the Vigil's two mapped fixture materials emit, one for reactor lenses and one for service lamps")
	for sd in job.surfs:
		if sd.interior and not sd.has("joint_face"):
			original_area += _area(sd.arrays[Mesh.ARRAY_VERTEX], sd.arrays[Mesh.ARRAY_INDEX], sd.xf)
	# Labelled hulls can have only joint faces. Check their unbaked charts
	# against the same physical scale as caps when no atlas is present.
	var pixels := metrics.y if metrics.y > 0.0 else 1.0
	var floor_density := density if density > 0.0 else 0.98 * DEATH._section_texel_scale(s.hull.L)
	for pc in job.out:
		check(pc.authored, "cut retains authored interior ownership")
		for sd in pc.surfs:
			if sd.has("joint_face") and (density > 0.0 or s.hull.wreck_skin_ratio > 0.0):
				cut_faces += 1
				check(_valid_cut_uv(sd.arrays, pixels, floor_density), "joint trim meets hull texel density and stretch")
			if sd.interior and not sd.has("joint_face"):
				interior_triangles += sd.arrays[Mesh.ARRAY_INDEX].size() / 3
				piece_area += _area(sd.arrays[Mesh.ARRAY_VERTEX], sd.arrays[Mesh.ARRAY_INDEX], Transform3D.IDENTITY)
				check(HULL.interior_material(sd.mat), "cut retains authored material")
		if pc.has("cap") and (s.hull.wreck_skin_ratio > 0.0):
			cut_faces += 1
			check(_valid_cut_uv(pc.cap, pixels, floor_density), "cap trim meets hull texel density and stretch")
	if s.hull.wreck_skin_ratio > 0.0:
		check(cut_faces > 0, "the open bay cut still carries skin rims")
		print("CUT_UV surfaces=%d hull_texels_per_unit=%.2f trim_px=%.0f" % [cut_faces, density, metrics.y])
	check(interior_triangles > 0, "cut contains real interior triangles")
	# issue 600: the insides tear with the hull (split along the tear, the strip it runs through blown away), so the pieces
	# keep almost all of the authored inside area rather than every original triangle
	check(piece_area >= original_area * 0.9 and piece_area <= original_area * 1.0001,
		"the wreck pieces keep the authored insides (%.1f percent of their area)" % (100.0 * piece_area / maxf(original_area, 1e-9)))
	var outline := PackedVector3Array([Vector3(0, -2, -3), Vector3(0, 2, -3), Vector3(0, 2, 3), Vector3(0, -2, 3)])
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	DEATH._cap_outline(cap, outline, AABB(Vector3(-5, -2, -3), Vector3(5, 4, 6)), 0.000001,
		{"authored": true, "cap_loops": 0, "cap_fallbacks": 0, "plan": {"L": 5.0, "breaks": [], "bite": {}}})
	var largest := 0.0
	for i in range(0, cap.v.size(), 3): largest = maxf(largest, (cap.v[i + 1] - cap.v[i]).cross(cap.v[i + 2] - cap.v[i]).length() * 0.5)
	check(largest < 1.0, "an existing opening stays open rather than receiving a tear bulkhead")
	var originals: Array = BREACH.gather(s)
	check(originals.any(func(sd): return sd.interior), "breach reader recognises authored rooms")
	var wound = BREACH.hole(null, s.hull.c + Vector3.UP * s.hull.H * 0.5, Vector3.UP, s.hull.L * 0.08, 0.8, 0.1, 73.0)
	var damage := BREACH.compute({"surfs": originals, "ents": [wound], "q": 0.001, "hull": s.hull, "mesh_on_worker": false})
	for i in originals.size():
		if originals[i].interior: check(damage.surfs[i] == null, "wound preserves authored decks and machinery")
	# No extras is the old #167 path, including the same sealed backing.
	var legacy := HULL.new()
	ship.remove_meta("voidsworn_destruct")
	legacy.analyse(holder, s.meshes, 33)
	if args.is_empty(): check(not legacy.authored and legacy.seams.is_empty(), "legacy hull stays on fallback")
	fx.remove_ship("authored")
	world.queue_free()
	print("AUTHORED_INTERIORS failures=%d interior_triangles=%d retained_area=%.2f%%" % [failures, interior_triangles,
		100.0 * piece_area / maxf(original_area, 1e-9)])
	quit(1 if failures else 0)


# The v1 cut starts ahead of the kill. The v2 route above must instead read
# the label job created at death and must not require a procedural bite.
func _legacy_cut(fx, s, holder: Node3D, own_seams: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 190
	var plan: Dictionary = DEATH.fracture_plan(fx, s, rng)
	check(plan.n_main == own_seams + 1, "piece count follows authored structure, not the legacy cruiser count (%d)" % plan.n_main)
	if (s.death_big or DEATH._small_open_bay(s)) and s.faction != "chorus":
		check(plan.n_frag > 0 and not plan.bite.is_empty(), "authored seams retain missing bite and fragments")
	var breaks: Array = plan.get("breaks", [])
	check(not breaks.is_empty() and not s.hull.seams.is_empty(), "the fracture plan has a seam break to move (%d breaks, %d seams)" % [breaks.size(), s.hull.seams.size()])
	if not breaks.is_empty() and not s.hull.seams.is_empty():
		_move_first_seam(fx, s, plan, rng)
	var moving_mesh: MeshInstance3D = s.meshes[0]
	var analysis_pose: Transform3D = holder.global_transform.affine_inverse() * moving_mesh.global_transform
	moving_mesh.position.y += 0.4
	DEATH.precompute(fx, s)
	if s.has_meta("cut_task"):
		while not WorkerThreadPool.is_task_completed(s.get_meta("cut_task")): await process_frame
		DEATH._prebuild(fx, s)
	var job: Dictionary = s.get_meta("cut_job", {})
	if not job.get("surfs", []).is_empty():
		check(job.surfs[0].xf.is_equal_approx(analysis_pose), "authored seams stay aligned when ShipView bobs the mesh")
	return job


# Copy a fracture plan with every break's jagged tear waves removed so piece-ownership
# probes test the moved base seam split rather than RNG wave-tooth luck on tight seams (A16).
static func _plan_without_waves(plan: Dictionary) -> Dictionary:
	var flat_breaks: Array = []
	for b: Dictionary in plan.get("breaks", []):
		var copy := b.duplicate()
		copy["waves"] = []
		flat_breaks.append(copy)
	var copy_plan := plan.duplicate()
	copy_plan["breaks"] = flat_breaks
	return copy_plan


# issue 592 / 600 body, moved here by issue 632 so it runs only when there is a first seam and a first break to move.
func _move_first_seam(fx, s, plan: Dictionary, rng: RandomNumberGenerator) -> void:
	var point: Vector3 = plan.breaks[0].at
	# issue 592 (R225: a check reads the ship's own numbers): move the first seam by 0.14 of the length, or by half the gap to
	# the next seam when they are closer (A16's castle seams are 0.08 apart), so it stays the first seam
	var shift: float = s.hull.L * 0.14
	if plan.breaks.size() > 1:
		shift = minf(shift, 0.5 * (float(plan.breaks[1].at.x) - point.x))
	var collar_breakout: bool = DEATH._small_open_bay(s) and DEATH._straight_seam(s.hull.seams[0], s.hull.L)
	var plan_flat := _plan_without_waves(plan)
	var before: int = DEATH._plan_main(plan_flat, point + Vector3.RIGHT * shift * 0.36)
	var seam0: Vector3 = s.hull.seams[0].at
	var path0 = s.hull.seams[0].get("path")
	s.hull.seams[0].at += Vector3.RIGHT * shift
	if path0 != null:
		# issue 600: a seam with a plan path moves with its path (the cut follows the path)
		var moved_path := PackedVector2Array()
		for q in (path0 as PackedVector2Array): moved_path.append(q + Vector2(shift, 0.0))
		s.hull.seams[0].path = moved_path
	rng.seed = 190
	var moved: Dictionary = DEATH.fracture_plan(fx, s, rng)
	var moved_flat := _plan_without_waves(moved)
	if collar_breakout:
		if plan.breaks[0].has("seam_x") and moved.breaks[0].has("seam_x"):
			check(absf(float(moved.breaks[0]["seam_x"]) - float(plan.breaks[0]["seam_x"]) - shift) < 0.0001,
				"moving authored seam moves fracture anchor")
		else:
			check(float(moved.breaks[0].at.x) > point.x, "moving authored seam moves fracture anchor")
		var x_before: float = DEATH._break_x(plan.breaks[0], point.z)
		var x_after: float = DEATH._break_x(moved.breaks[0], point.z)
		var probe_p := Vector3((x_before + x_after) * 0.5, point.y, point.z)
		check(x_after > x_before and DEATH._plan_main(moved_flat, probe_p) != DEATH._plan_main(plan_flat, probe_p),
			"moving seam changes actual piece ownership")
	else:
		check(absf(moved.breaks[0].at.x - point.x - shift) < 0.0001, "moving authored seam moves fracture anchor")
		check(DEATH._plan_main(moved_flat, point + Vector3.RIGHT * shift * 0.36) != before, "moving seam changes actual piece ownership")
	s.hull.seams[0].at = seam0
	if path0 != null: s.hull.seams[0].path = path0


static func _area(v: PackedVector3Array, idx: PackedInt32Array, xf: Transform3D) -> float:
	var a := 0.0
	for t in range(0, idx.size() - 2, 3):
		a += (xf * v[idx[t + 1]] - xf * v[idx[t]]).cross(xf * v[idx[t + 2]] - xf * v[idx[t]]).length() * 0.5
	return a
