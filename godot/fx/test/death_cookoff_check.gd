extends SceneTree
# Issue 1875: compare the real pooled flashes and wrecks on the same hull, hit and seed.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const MOMENTS := "res://bench/look_moments_cookoff_1875.json"
const STEP := 1.0 / 60.0
var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_cookoff_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, detail: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + detail)
	if not ok: failures += 1


func _run() -> void:
	await _compare("Cruiser", "cruiser", Vector3(-7, 0, 2.5), Vector3.FORWARD)
	await _compare("Battleship", "capital", Vector3(7, 0, -2.5), Vector3.BACK)
	_check_moments()
	print("DEATH_COOKOFF failures=%d" % failures)
	quit(0 if failures == 0 else 1)


func _check_moments() -> void:
	var cfg = JSON.parse_string(FileAccess.get_file_as_string(MOMENTS))
	var valid: bool = cfg is Dictionary and cfg.get("rows", []).size() == 8 and cfg.get("cameras", []) == [170.0, 26.0]
	_check(valid, "bench rows load as four pairs at 170 and 26")
	if not valid: return
	var dir := OS.get_user_data_dir().path_join("cookoff_bench_%d" % Time.get_ticks_usec())
	var args := PackedStringArray(["--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"),
		"res://bench/look_bench.tscn", "--", "--out", dir, "--part", "moments", "--moments", MOMENTS, "--allow-blocks", "--no-warm"])
	var output := []
	var code := OS.execute(OS.get_executable_path(), args, output, true)
	var log := str(output[0]) if not output.is_empty() else ""
	var ok := code == 0 and log.contains("LOOK_BENCH_DONE") and not log.contains("SCRIPT ERROR")
	_check(ok, "the headless look bench plays the rows (exit %d)" % code)
	if not ok:
		for line in log.split("\n"):
			if line.contains("LOOK_BENCH") or line.contains("SCRIPT ERROR"): print(line)
		return
	var report = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("bench.json")))
	var stills: Array = report.get("stills", []) if report is Dictionary else []
	_check(stills.size() == 16, "bench reports 8 clip rows at both cameras")
	var clips := {}
	for clip in stills:
		clips[[str(clip["id"]), int(clip["cam"])]] = clip
	for row in cfg.get("rows", []):
		var id := str(row["id"])
		var plain := id.ends_with("_plain")
		var expected := "three" if plain else "cookoff"
		for cam in [170, 26]:
			var clip: Dictionary = clips.get([id, cam], {})
			var cells: Array = clip.get("cells", [])
			var hit: Array = clip.get("death_hit", [])
			_check(clip.get("death_breakup") == expected and cells.size() == 121 and is_equal_approx(float(cells.back()["t"]), 4.0),
				"%s at %d: picked %s, %d frames" % [id, cam, clip.get("death_breakup", "<missing>"), cells.size()])
			if not plain:
				var paired: Dictionary = clips.get([id.trim_suffix("_cookoff") + "_plain", cam], {})
				_check(hit.size() == 3 and hit == paired.get("death_hit"), "%s at %d: same hull hit as the plain kill" % [id, cam])


func _compare(cls: String, tier: String, hit: Vector3, shot: Vector3) -> void:
	var last := [hit, shot, 0.0]
	var seen := {}
	var sid := ""
	var repeatable := true
	for i in 96:
		var id := "cookoff_%d" % i
		var pick := DEATH._pick_breakup_for(id, tier, last, "blast", true)
		repeatable = repeatable and pick == DEATH._pick_breakup_for(id, tier, last.duplicate(), "blast", true)
		seen[pick] = int(seen.get(pick, 0)) + 1
		if pick == "cookoff" and sid.is_empty(): sid = id
	_check(repeatable and seen.size() == 4 and not sid.is_empty(), "%s: seeded fleet mix %s" % [tier, str(seen)])
	if sid.is_empty(): return
	var plain := await _kill(cls, sid, hit, shot, true)
	var cooked := await _kill(cls, sid, hit, shot, false)
	if tier == "capital":
		var calm := await _kill(cls, sid, hit, shot, false, true)
		_check(cooked["pose_matches"] and cooked["listed"] and cooked["flashes"].size() == 4,
			"capital cook-off spawns all four blasts in the drawn listing pose, applied once")
		_check(calm["pose_matches"] and not calm["listed"] and calm["flashes"].size() == 4 and calm["alpha_fade"],
			"with comfort flags on, all four blasts follow the steady hull and fade opacity")
		_check(calm["secondary_fades"] > 0 and not calm["secondary_opaque"],
			"post-split secondary flashes also soften by fading opacity")
	var flashes: Array = cooked["flashes"].values()
	var times: Array = cooked["flashes"].keys()
	var plain_flashes: Dictionary = plain["flashes"]
	var plain_min := INF
	var plain_max := -INF
	for flash in plain_flashes.values():
		plain_min = minf(plain_min, flash[0].x)
		plain_max = maxf(plain_max, flash[0].x)
	var direction := -signf(hit.x)
	var walks := flashes.size() >= 2 and flashes.size() <= 4
	var violet := walks
	if walks:
		walks = (flashes[0][0] as Vector3).distance_to(hit) < 0.02 and float(times[0]) >= 0.25
		for i in flashes.size():
			var fire: Color = flashes[i][1]
			violet = violet and fire.is_equal_approx(cooked["fire"]) and fire.b > fire.g and fire.b > fire.r
			if i > 0:
				walks = walks and direction * (flashes[i][0].x - flashes[i - 1][0].x) > 1.0
				walks = walks and float(times[i]) - float(times[i - 1]) > 0.2
		var travel: float = direction * (flashes.back()[0].x - hit.x)
		walks = walks and travel > 10.0 and travel > plain_max - plain_min + 2.0
		walks = walks and float(times.back()) < float(cooked["split"]) - 0.2
	_check(cooked["pick"] == "cookoff" and walks and violet, "%s %s: %d violet flashes from the hit along the hull at %s" % [tier, sid, flashes.size(), str(times)])
	_check(plain["pick"] == "three" and plain_flashes.size() >= 2 and float(plain_flashes.keys().front()) >= 0.48, "%s: plain kill starts with seam blasts at %s" % [tier, str(plain_flashes.keys())])
	_check(plain["split"] > 0.0 and is_equal_approx(cooked["split"], plain["split"]) and cooked["pieces"] == plain["pieces"] and cooked["pieces"].size() == 3,
		"%s: both deaths split into the same three unglued pieces at %.2f s" % [tier, cooked["split"]])
	_check(cooked["core"] > cooked["split"] and is_equal_approx(cooked["core"], plain["core"]), "%s: the normal core flash follows the split at %.2f s" % [tier, cooked["core"]])


func _kill(cls: String, sid: String, hit: Vector3, shot: Vector3, plain: bool, calm := false) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 5)
	box.subdivide_width = 39
	box.subdivide_height = 3
	box.subdivide_depth = 7
	mi.mesh = box
	mi.material_override = StandardMaterial3D.new()
	holder.add_child(mi)
	var core := Node3D.new()
	core.name = "hp_core"
	holder.add_child(core)
	holder.set_meta("voidsworn_destruct", {"version": 1, "seams": [{"p": [-4, 0, 0], "n": [1, 0, 0]}, {"p": [4, 0, 0], "n": [1, 0, 0]}], "interior_materials": []})
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "death_story": "strain", "shake": 0.0})
	fx.reduce_motion = calm
	fx.reduce_flashing = calm
	fx.defer_initial_cuts = true
	fx.add_ship(sid, holder, {"faction": "deathless", "cls": cls, "size": 1.0})
	var s = fx.ship(sid)
	DEATH.precompute(fx, s, "blast", true)
	var job: Dictionary = s.get_meta("cut_job", {})
	var wall_start := Time.get_ticks_msec()
	while not bool(job.get("built", false)) and Time.get_ticks_msec() - wall_start < 10000:
		DEATH.finish_precompute(fx, s)
		fx.step(0.0)
		await process_frame
	_check(bool(job.get("built", false)), "%s: cut ready before the kill" % cls)
	var start: float = fx.now
	s.set_meta("last_hit", [hit, shot, start])
	fx.rng.seed = 1875
	if plain:
		s.set_meta("breakup_force", "three")
	else:
		_check_exclusions(fx, s, job)
	fx.death(sid, "blast")
	_check(not fx.get_children().any(func(pic): return pic.has_meta("death_core_tier")),
		"%s: no flash spawned on the kill frame" % cls)
	var result := {"pick": s.get_meta("death_breakup"), "flashes": {}, "split": -1.0, "pieces": [], "core": -1.0,
		"fire": preload("res://fx/faction_look.gd").core(s.faction), "pose_matches": true, "listed": false, "alpha_fade": true,
		"secondary_fades": 0, "secondary_opaque": false}
	var initial_basis: Basis = s.xf().basis
	for _i in int((float(s.get_meta("death_timeline").cut) + (2.0 if calm else 0.6)) / STEP):
		# Timed blasts run before the death step, so the on-screen mesh is still in this frame.
		var drawn: Transform3D = s.xf()
		fx.step(STEP)
		var pictures: Array = fx.get_children()
		for wreck in fx.dstate["wrecks"]:
			for piece in wreck["nodes"]:
				if is_instance_valid(piece): pictures.append_array(piece.get_children())
		for pic in pictures:
			if not pic is MeshInstance3D or not pic.visible or not pic.has_meta("death_core_tier"): continue
			var beat := float(pic.get_meta("death_core_beat"))
			var mat: ShaderMaterial = pic.material_override
			var t := float(mat.get_shader_parameter("born")) - start
			if s.has_meta("death_hidden"):
				if beat == 1.0: result["core"] = t
				elif calm and t > result["split"] and result["split"] >= 0.0 and beat < 1.0:
					if float(mat.get_shader_parameter("soft_flash")) == 1.0:
						result["secondary_fades"] += 1
					else:
						result["secondary_opaque"] = true
			elif beat < 1.0 and not result["flashes"].has(t):
				var frame: Transform3D = pic.get_meta("spawn_frame")
				result["pose_matches"] = result["pose_matches"] and frame.is_equal_approx(drawn)
				result["listed"] = result["listed"] or not drawn.basis.is_equal_approx(initial_basis)
				result["alpha_fade"] = result["alpha_fade"] and float(mat.get_shader_parameter("soft_flash")) == 1.0
				var rgb: Vector3 = mat.get_shader_parameter("mid_col")
				result["flashes"][t] = [frame.affine_inverse() * pic.global_position, Color(rgb.x, rgb.y, rgb.z)]
		if result["split"] < 0.0 and not fx.dstate["wrecks"].is_empty():
			var wreck: Dictionary = fx.dstate["wrecks"][0]
			result["split"] = float(wreck["t0"]) - start
			for nd in wreck["nodes"]:
				if not nd.has_meta("glued"): result["pieces"].append(nd.get_meta("piece_cen"))
		await process_frame
	fx.release()
	world.queue_free()
	await process_frame
	return result


func _check_exclusions(fx, s, job: Dictionary) -> void:
	# Force the roll so these cases exercise the gates rather than getting lucky on their seed.
	s.set_meta("breakup_force", "cookoff")
	for cause in ["melt", "ram", "board", "ion", "cut", "flay", "tidal", "dark"]:
		_check(DEATH._pick_breakup(fx, s, cause, job) != "cookoff", "%s keeps its own death" % cause)
	var faction: String = s.faction
	for other in ["chorus", "ithar"]:
		s.faction = other
		_check(DEATH._pick_breakup(fx, s, "blast", job) != "cookoff", "%s gets no metal cook-off" % other)
	s.faction = faction
	var last: Array = s.get_meta("last_hit")
	s.set_meta("last_hit", [last[0], last[1], fx.now - 2.1])
	_check(DEATH._pick_breakup(fx, s, "blast", job) != "cookoff", "a stale hit does not start a cook-off")
	s.set_meta("last_hit", last)
	s.remove_meta("breakup_force")
