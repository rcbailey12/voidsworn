extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1077 (prototype, off by default): first, a box hull of each tier (capital, cruiser, frigate) is killed with the
# switch off and on, and every power-down material must carry that tier's own lights-out bands (death_steps). Then kill A16 (C19_51) twice, once on today's path and once with the strain story
# (fx setup "death_story": "strain", the same switch as rendering/effects/death_story or VS_DEATH_STORY). Checks:
#   off: the tear overlay and the power-down materials are today's shaders, with no strain code in them;
#   on: the tear overlay and every hull power-down material carry the strain, on the hull's own break lines, the strain
#     is set before the split, and the hull groans along those lines;
#   on: 14 s after the kill the main pieces sit within MAIN_MAX of the length from where they broke, and the thrown
#     fragments within FRAG_MAX of the break's middle; both paths' numbers are printed side by side.
# The kill runs twice per path: at quality low (kinematic pieces) here, and at quality high (physics pieces, Jolt) in a
# child process started with --fixed-fps 60, so the physics steps keep pace with the effect clock (the PC clip at 1236bbc3
# found the physics pieces undamped, 1.9 L apart, while the low-quality check passed).
# The ship: the GLB path after "--", else the installed res://assets/ships/C19_51/C19_51.glb, else the unpainted fixture
# (the same choice as death_seam_check.gd, which also guards the fixture's freshness).
const FX := preload("res://fx/fx.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"
const INSTALLED := "res://assets/ships/C19_51/C19_51.glb"
const MAIN_MAX := 0.35
const FRAG_MAX := 0.6   # from the middle of the pieces as they broke; a fragment starts up to about a third of the length out
const REPLAY_ID := "five_sections"
const GAS_KIND := "split_gas"
var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_story_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)


func _load_ship() -> Node3D:
	var args := Array(OS.get_cmdline_user_args()).filter(func(a: String) -> bool: return a != "--hi")
	var path: String = args[0] if not args.is_empty() else (INSTALLED if FileAccess.file_exists(INSTALLED) else FIXTURE)
	var bytes := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".gz"): bytes = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if bytes.is_empty() or doc.append_from_buffer(bytes, path.replace("\\", "/").get_base_dir(), state) != OK: return null
	print("DEATH_STORY ship ", path)
	return doc.generate_scene(state)


func _run() -> void:
	var hi := "--hi" in OS.get_cmdline_user_args()
	var quality := "high" if hi else "low"
	if not hi:
		# the lights-out bands are today's on every tier, switch off or on (Fable on PR 1171: a misplaced branch once gave the
		# capital and cruiser the small hull's single band, with the switch off)
		for story in [false, true]:
			for row in [["Battle-barge", Vector3(5.0, 0.12, 0.15)], ["Cruiser", Vector3(4.0, 0.06, 0.12)], ["Frigate", Vector3(1.0, 0.0, 0.001)]]:
				await _bands(row[0], row[1], story)
		await _split_replay()
	var off := await _kill(false, quality)
	var on := await _kill(true, quality)
	if not off.is_empty() and not on.is_empty():
		print("DEATH_STORY %s travel_in_lengths main_max off=%.2f on=%.2f frag_max off=%.2f on=%.2f frags=%d" % [
			quality, off["main"], on["main"], off["frag"], on["frag"], int(on["frags"])])
		check(float(on["main"]) <= MAIN_MAX, "%s: strained wreck: main pieces within %.2f L of the break (%.2f)" % [quality, MAIN_MAX, on["main"]])
		check(float(on["frag"]) <= FRAG_MAX, "%s: strained wreck: fragments within %.2f L of the break (%.2f)" % [quality, FRAG_MAX, on["frag"]])
		check(float(on["main"]) < float(off["main"]), "%s: the strained wreck stays more grouped than today's" % quality)
	if not hi:
		var out := []
		var args := ["--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"), "--script",
			"res://fx/test/death_story_check.gd", "--", "--hi"] + Array(OS.get_cmdline_user_args())
		var code := OS.execute(OS.get_executable_path(), PackedStringArray(args), out, true)
		var log := "\n".join(out)
		var script_error := "SCRIPT ERROR" in log
		if script_error:
			printerr(log)
		for line in log.split("\n"):
			if line.begins_with("DEATH_STORY") or "ERROR" in line and "strain" in line: print("  [high] ", line)
		check(code == 0 and not script_error, "quality high (physics pieces) passes without script errors (exit %d)" % code)
	print("DEATH_STORY failures=%d" % failures)
	quit(1 if failures else 0)


func _box_ship(fx, world: Node3D, id: String, cls: String, joints := []) -> Variant:
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	if not joints.is_empty():
		box.subdivide_width = 39
		box.subdivide_height = 3
		box.subdivide_depth = 7
		var seams: Array = []
		for x in joints: seams.append({"p": [x, 0.0, 0.0], "n": [1.0, 0.0, 0.0]})
		holder.set_meta("voidsworn_destruct", {"version": 1, "seams": seams, "interior_materials": [], "machines": []})
	mi.mesh = box
	holder.add_child(mi)
	fx.add_ship(id, holder, {"faction": "sunward", "cls": cls, "size": 1.0, "cut_on_arrival": false})
	return fx.ship(id)


# One box hull of a class killed; every hull power-down material must carry that tier's death_steps (main's values).
func _bands(cls: String, want: Vector3, story: bool) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": null, "shake": 0.0, "death_story": "strain" if story else "off"})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	var s = _box_ship(fx, world, "b", cls)
	var probe_lean := story and cls == "Battle-barge"
	var hit := Vector3(s.hull.L * 0.27, 0, s.hull.W * 0.45)
	if probe_lean: s.set_meta("last_hit", [s.hull.c - hit, Vector3.FORWARD, fx.now])
	fx.death("b", "big", {"contact": s.hull.c + hit} if probe_lean else {})
	for i in 4:
		fx.step(1.0 / 60.0)
		await process_frame
	var mats: Array = s.get_meta("death_power", [])
	var good := 0
	for m in mats:
		var got = (m as ShaderMaterial).get_shader_parameter("death_steps")
		if got is Vector3 and (got as Vector3).is_equal_approx(want): good += 1
	print("DEATH_STORY bands %s %s tier=%s ok=%d of %d" % ["on" if story else "off", cls, s.death_tier, good, mats.size()])
	check(not mats.is_empty() and good == mats.size(), "%s %s: lights-out bands are the tier's own %s (%d of %d)" % [
		"on" if story else "off", cls, str(want), good, mats.size()])
	if probe_lean:
		fx.now = float(s.get_meta("death_start")) + 1.5
		DEATH._update_dying(fx, s)
		var lean: Transform3D = s.get_meta("death_motion")
		check(lean.basis.y.dot(Vector3(1, 0, 1)) < -0.03, "drawn capital pose tips away from the fatal contact")
		fx.reduce_motion = true
		DEATH._update_dying(fx, s)
		check((s.get_meta("death_motion") as Transform3D).is_equal_approx(Transform3D.IDENTITY),
			"Reduce Motion skips the extra capital list and sag")
	world.queue_free()
	await process_frame


func _lean_fallbacks(fx, world: Node3D) -> void:
	var last = _box_ship(fx, world, "fallback", "Battle-barge")
	last.set_meta("last_hit", [last.hull.c - Vector3(5, 0, 2), Vector3.FORWARD, fx.now])
	fx.death(last.id, "dark", {"contact": null})
	var lean: Vector3 = last.get_meta("death_lean")
	check(lean.x > 0.0 and lean.z < 0.0, "no fatal contact: the last hit sets the pitch and roll signs")
	var seen := {}
	var quadrants := {}
	var bounded := true
	for i in 20:
		var s = _box_ship(fx, world, "no_hit_%d" % i, "Battle-barge")
		fx.death(s.id, "dark")
		lean = s.get_meta("death_lean")
		seen[lean] = true
		quadrants[Vector2(signf(lean.x), signf(lean.z))] = true
		bounded = bounded and absf(lean.x) <= deg_to_rad(10.0) and absf(lean.z) <= deg_to_rad(5.0) and lean.y == 0.0
	check(bounded and seen.size() == 20 and quadrants.size() == 4, "no contact: ship IDs give bounded, varied leans in all four directions")


func _split_replay() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"seed": 2388, "quality": "low", "camera": null, "shake": 0.0, "death_story": "off"})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.kill_slowmo = false
	var first := await _five_section_kill(fx, world, 1.0)
	fx.step(DEATH.SPLIT_GAS_MAX_LIFE + 0.1)
	var first_gens := {}
	for plume: MeshInstance3D in first.get("cards", []):
		var returned := not plume.is_queued_for_deletion() and plume.get_parent() == fx and not plume.visible
		check(returned and not plume.has_meta("fx_picture_kind") and plume.transform == Transform3D.IDENTITY and plume.extra_cull_margin == 0.0,
			"expired split gas is detached, hidden and reset in the picture pool")
		first_gens[plume] = int(plume.get_meta("pic_gen", -1))
	var replay := await _five_section_kill(fx, world, 8.0)
	if not first.is_empty() and not replay.is_empty():
		print("DEATH_STORY replay roll degrees t=1 %.3f t=8 %.3f" % [rad_to_deg(first["lean"].x), rad_to_deg(replay["lean"].x)])
		check(first["lean"] == replay["lean"], "same public fatal contact gives the same lean at different playback times")
		check(first["gas"] == replay["gas"], "same kill gives the same gas roots, axes, dimensions, densities and phases at different playback times")
		var cards: Array = replay["cards"]
		var reused := 0
		for plume: MeshInstance3D in cards:
			if first_gens.has(plume) and int(plume.get_meta("pic_gen", -1)) == int(first_gens[plume]) + 1:
				reused += 1
		print("DEATH_STORY split gas reused %d of %d cards" % [reused, cards.size()])
		check(cards.size() == 8 and reused == cards.size(), "the replay reuses every gas card with a fresh generation")
		fx.clear_wreck(REPLAY_ID)
		await process_frame
		var returned := 0
		for plume in cards:
			if is_instance_valid(plume) and plume.get_parent() == fx and not plume.visible: returned += 1
		check(returned == cards.size(), "clearing a wreck returns live split gas to the pool before freeing the sections")
		if returned > 0:
			# Borrow a returned card before its previous timer runs. That timer must not even move the new attachment.
			var borrowed: MeshInstance3D = fx.picture(GAS_KIND, Callable(), "BorrowedSplitGas")
			borrowed.reparent(world, false)
			fx.step(DEATH.SPLIT_GAS_MAX_LIFE + 0.1)
			check(borrowed.get_parent() == world and borrowed.visible, "a stale gas timer leaves the next use attached and visible")
			borrowed.reparent(fx, false)
			fx.free_picture(weakref(borrowed), int(borrowed.get_meta("pic_gen")))
	_lean_fallbacks(fx, world)
	world.queue_free()
	await process_frame


# Four transverse joints use the real staged releases with the death story switched off.
func _five_section_kill(fx, world: Node3D, at: float) -> Dictionary:
	fx.clear_wreck(REPLAY_ID)
	var old = fx.ship(REPLAY_ID)
	if old != null:
		old.root.queue_free()
		fx.remove_ship(REPLAY_ID)
	var s = _box_ship(fx, world, REPLAY_ID, "Battle-barge", [-6.0, -2.0, 2.0, 6.0])
	DEATH.precompute(fx, s, "blast", true)
	var job: Dictionary = s.get_meta("cut_job", {})
	var deadline := Time.get_ticks_msec() + 5000
	while not job.get("built", false) and Time.get_ticks_msec() < deadline:
		DEATH.finish_precompute(fx, s)
		fx.step(0.0)
		await process_frame
	check(job.get("built", false) and int(job.get("plan", {}).get("n_main", 0)) == 5, "the replay fixture has five cut sections")
	if not job.get("built", false): return {}
	fx.now = at
	var contact: Vector3 = s.hull.c + Vector3(5, 0, 2)
	fx.death(REPLAY_ID, "big", {"weapon": "htorp", "by": "attacker", "contact": contact})
	var gas := {}
	var cards := []
	var last_born := INF
	var last_open := INF
	var premature := 0
	# Give the staggered sections the same observation window after the actual scheduled break.
	var cut: float = s.get_meta("death_timeline").cut
	for frame in ceili((cut + 1.30) * 120.0):
		fx.step(1.0 / 120.0)
		for wreck: Dictionary in fx.dstate["wrecks"]:
			if wreck["id"] != REPLAY_ID: continue
			var opened := {}
			for event: Dictionary in wreck["cut_events"]: opened[event["section"]] = event["t"]
			for node: Node3D in wreck["nodes"]:
				var i := int(node.get_meta("piece_i"))
				for child in DEATH._split_gas_cards(node):
					if child.get_meta("fx_picture_kind", "") != GAS_KIND or child in cards: continue
					var plume := child as MeshInstance3D
					var mat := plume.material_override as ShaderMaterial
					var p: Vector3 = plume.position + node.get_meta("piece_cen")
					var joint := i if i < 4 and absf(DEATH._break_f(job["plan"]["breaks"][i], p)) < s.hull.L * 0.07 else i - 1
					var born := float(mat.get_shader_parameter("born"))
					var open := minf(opened.get(joint, INF), opened.get(joint + 1, INF))
					if born < open: premature += 1
					if joint == 3: last_born = minf(last_born, born - float(wreck["t0"]))
					gas[Vector2i(i, joint)] = [p, mat.get_shader_parameter("phase"), mat.get_shader_parameter("axis_local"),
						mat.get_shader_parameter("dimensions"), mat.get_shader_parameter("density")]
					cards.append(plume)
			last_open = minf(opened.get(3, INF), opened.get(4, INF)) - float(wreck["t0"])
	print("DEATH_STORY five sections last joint gas +%.3fs opens +%.3fs premature=%d" % [last_born, last_open, premature])
	check(gas.size() == 8 and premature == 0 and last_born >= last_open and last_born < last_open + 0.1,
		"both faces of every staged joint vent only when it opens, including the last held pair")
	return {"lean": s.get_meta("death_lean"), "gas": gas, "cards": cards}


func _kill(story: bool, quality: String) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var ship := _load_ship()
	check(ship != null, "A16 loads")
	if ship == null: return {}
	# as ShipView draws it (tools/ci/world_root.gd): the hull scaled to its game length under an unscaled root, so the hull's
	# numbers are world lengths (scaling the root instead would leave L at the file's own unit and the speeds a scale off)
	ship = ROOT.hold(world, ship)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": quality, "camera": null, "shake": 0.0, "death_story": "strain" if story else "off"})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	check(fx.death_story == story, "the switch reads %s" % story)
	fx.add_ship("a16", ship, {"faction": "hullbreakers", "cls": "Battle-barge", "size": 1.22})
	var s = fx.ship("a16")
	check(ROOT.at_game_size(s, ROOT.held_length(s.root)), ROOT.size_note(s, ROOT.held_length(s.root)))
	var t_wait := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_wait < 120000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false): break
	var job: Dictionary = s.get_meta("cut_job", {})
	check(job.get("built", false), "the cut finished before the kill")
	var L: float = s.hull.L
	var plan: Dictionary = job.get("plan", {})
	var probe_snap := story and quality == "low"
	if probe_snap: s.set_meta("breakup_force", "late")
	fx.death("a16", "big")
	if probe_snap: check(s.get_meta("death_breakup") == "late", "A16 exercises a late snap as well as its first split")
	var tag := ("on" if story else "off") + " " + quality
	# the strain is on the hull's own break lines, before the split
	check(s.has_meta("death_strain") == story, "%s: strain set at the kill" % tag)
	if story:
		var lines: Array = s.get_meta("death_strain")["lines"]
		var brs: Array = plan.get("breaks", [])
		check(not lines.is_empty() and not brs.is_empty(), "on: strain lines from the fracture plan")
		for line in lines:
			var near := false
			for b in brs:
				if (line[0] as Vector3).is_equal_approx(b["at"]): near = true
			check(near, "on: each strain line is one of the plan's breaks")
	var overlay_ok := 0
	var overlay_n := 0
	for mm in s.meshes:
		var mi := mm as MeshInstance3D
		if not is_instance_valid(mi) or mi.material_overlay == null: continue
		overlay_n += 1
		var code: String = (mi.material_overlay as ShaderMaterial).shader.code
		if code.contains("fx_strain_offset") == story: overlay_ok += 1
	check(overlay_n > 0 and overlay_ok == overlay_n, "%s: tear overlays %s strain (%d of %d)" % [tag, "carry" if story else "carry no", overlay_ok, overlay_n])
	var groan_debris := 0
	var debris_before: int = (fx.dstate.get("debris", []) as Array).size()
	var power_checked := false
	var hidden_at := -1.0
	var t0: float = fx.now
	var starts := {}
	var gas_starts := {}
	var gas_checked := false
	var snap_checked := not probe_snap
	for i in 14 * 60:
		fx.step(1.0 / 60.0)
		await process_frame
		if not power_checked and not s.has_meta("death_power_queue"):
			power_checked = true
			var mats: Array = s.get_meta("death_power", [])
			var good := 0
			for m in mats:
				var c: String = (m as ShaderMaterial).shader.code
				var k = (m as ShaderMaterial).get_shader_parameter("fx_strain_k")
				if story and c.contains("fx_strain_offset") and k is Vector3 and (k as Vector3).x > 0.0: good += 1
				elif not story and not c.contains("fx_strain"): good += 1
			check(not mats.is_empty() and good == mats.size(), "%s: power-down materials %s (%d of %d)" % [tag, "strain" if story else "unchanged", good, mats.size()])
		if hidden_at < 0.0 and s.has_meta("death_hidden"):
			hidden_at = fx.now - t0
			for w in fx.dstate["wrecks"]:
				if w["id"] != "a16": continue
				for nd in w["nodes"] + w.get("frags", []):
					if is_instance_valid(nd): starts[nd] = (nd as Node3D).global_position
		if hidden_at >= 0.0 and not gas_checked and fx.now - t0 >= hidden_at + 0.55:
			gas_starts = _split_gas_probe(fx, s, job, tag)
			gas_checked = true
		if not gas_starts.is_empty() and fx.now - t0 >= hidden_at + 0.9:
			for plume: MeshInstance3D in gas_starts:
				var parent := plume.get_parent() as Node3D
				check(plume.global_position.is_equal_approx(parent.to_global(plume.position))
					and plume.global_position.distance_to(gas_starts[plume]) > 0.005, "%s: the gas follows the moving section" % tag)
			gas_starts.clear()
		if hidden_at >= 0.0 and not snap_checked and fx.now - t0 >= hidden_at + DEATH.BREAKUP_SNAP_S + 0.2:
			_split_gas_probe(fx, s, job, tag + " late snap", t0 + hidden_at + DEATH.BREAKUP_SNAP_S - 0.01)
			snap_checked = true
	check(hidden_at > 0.0, "%s: A16 broke up (at %.2f s)" % [tag, hidden_at])
	check(gas_checked and gas_starts.is_empty() and snap_checked, "%s: passed through the split gas observation window" % tag)
	# the strained wreck's torn insides are sooted (pass 3: they read as flat grey slabs up close); today's are unchanged
	var sooted := 0
	for w in fx.dstate["wrecks"]:
		if w["id"] != "a16": continue
		for nd in w["nodes"]:
			if not is_instance_valid(nd): continue
			for mi in (nd as Node3D).find_children("*", "MeshInstance3D", true, false):
				var m: Mesh = (mi as MeshInstance3D).mesh
				for k in (m.get_surface_count() if m != null else 0):
					if fx._wreck_interiors.values().has(m.surface_get_material(k)): sooted += 1
	print("DEATH_STORY %s sooted_inside_surfaces=%d" % [tag, sooted])
	check((sooted > 0) == story, "%s: the wreck's insides are %s" % [tag, "sooted" if story else "today's"])
	var main_max := 0.0
	var frag_max := 0.0
	var frags := 0
	var mid := Vector3.ZERO
	var n_mid := 0
	for nd in starts:
		mid += starts[nd]
		n_mid += 1
	if n_mid > 0: mid /= n_mid
	for w in fx.dstate["wrecks"]:
		if w["id"] != "a16": continue
		for nd in w["nodes"]:
			if is_instance_valid(nd) and starts.has(nd):
				main_max = maxf(main_max, (nd as Node3D).global_position.distance_to(starts[nd]) / L)
		for nd in w.get("frags", []):
			if is_instance_valid(nd):
				frags += 1
				frag_max = maxf(frag_max, (nd as Node3D).global_position.distance_to(mid) / L)
	print("DEATH_STORY %s split_at=%.2f main_travel_max=%.2fL frag_from_middle_max=%.2fL frags=%d L=%.2f k=%.2f" % [tag, hidden_at, main_max, frag_max, frags, L, s.scale_k()])
	world.queue_free()
	await process_frame
	return {"main": main_max, "frag": frag_max, "frags": frags}


func _split_gas_probe(fx, s, job: Dictionary, tag: String, snap_time := INF) -> Dictionary:
	var positions := {}
	var densities := {}
	var pieces := {}
	var plan: Dictionary = job["plan"]
	var held := int(s.get_meta("death_glued_break", -1))
	for w in fx.dstate["wrecks"]:
		if w["id"] != s.id: continue
		for node: Node3D in w["nodes"]:
			var piece := int(node.get_meta("piece_i"))
			for child in DEATH._split_gas_cards(node):
				if child.get_meta("fx_picture_kind", "") != "split_gas": continue
				var plume := child as MeshInstance3D
				var mat := plume.material_override as ShaderMaterial
				if snap_time < INF and float(mat.get_shader_parameter("born")) < snap_time: continue
				var axis: Vector3 = mat.get_shader_parameter("axis_local")
				var dims: Vector2 = mat.get_shader_parameter("dimensions")
				var p: Vector3 = plume.position + node.get_meta("piece_cen")
				var near_open := false
				for i in (plan["breaks"] as Array).size():
					if (i == held) != (snap_time < INF) or piece not in [i, i + 1]: continue
					var seam: Dictionary = plan["breaks"][i]
					var n: Vector3 = seam["n"]
					if absf(DEATH._break_f(seam, p)) <= s.hull.L * 0.07 and axis.dot(n) * (1.0 if i == piece else -1.0) > 0.25:
						near_open = true
				check(near_open and dims.y > dims.x * 2.0 and float(mat.get_shader_parameter("density")) > 0.0,
					"%s: gas is narrow, dense and points into a real open crack" % tag)
				check(mat.get_shader_parameter("split_stream") == true,
					"%s: the real hull's torn faces use rooted gas playback" % tag)
				densities[mat.get_shader_parameter("density")] = true
				positions[plume] = plume.global_position
				pieces[piece] = true
	check(pieces.size() >= 2 and densities.size() >= 2, "%s: unequal gas wisps ride at least two torn sections" % tag)
	return positions
