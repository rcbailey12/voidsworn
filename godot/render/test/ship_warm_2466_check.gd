extends SceneTree
# Issue 2466: hull materials start fog-disabled before warm-up, setup_look paces unseen
# shader signatures one per frame, StageIn triangle proxies preserve shadow_mesh formats,
# room partitioning builds interior_rooms from interior surfaces only, and sliced debris
# gathering matches the direct gather.
const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const HULL := preload("res://fx/fx_hull.gd")
const HD := preload("res://world/hull_debris.gd")
const ALT_BAND := preload("res://render/altitude_band.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const LOAD_BENCH := preload("res://bench/load_1434.gd")
const BATTLE_SCRIPT := preload("res://scenes/battle/battle.gd")

var fails: Array[String] = []


class FakeHud extends Node:
	var load_cover: ColorRect = null


class FakeBattle extends Node:
	signal cover_dropped(surface_mesh_pipes: int, drop_us: int)
	var warming := true
	var pipe_base := -1
	var hud: Node = null


class PaintBattle extends BATTLE_SCRIPT:
	var ship: SHIP_VIEW
	var prime_frames: Array[int] = []
	var primes: Array[Dictionary] = []
	var bound_too_soon := false
	var forced_after_paint := 0

	func _ready() -> void:
		set_process(false)

	func _ls_yield(gen: int, force := false) -> bool:
		if force and ship._looked:
			forced_after_paint += 1
		return await super._ls_yield(gen, force)

	func _prime_ship_paint(gen: int, work: Dictionary) -> bool:
		prime_frames.append(Engine.get_process_frames())
		primes.append(work)
		for node in ship.meshes:
			var mi := node as MeshInstance3D
			for surface in mi.mesh.get_surface_count():
				if mi.mesh.surface_get_format(surface) == work["surface"]["format"] \
						and mi.get_surface_override_material(surface) == work["mat"]:
					bound_too_soon = true
		return await super._prime_ship_paint(gen, work)


class GlideProbe extends SHIP_VIEW:
	var full_probes := 0
	var fast_probes := 0

	func _gl_clear_pose(t: float) -> Array:
		full_probes += 1
		return super._gl_clear_pose(t)

	func _gl_clear_pos(t: float) -> Array:
		fast_probes += 1
		return super._gl_clear_pos(t)


func _init() -> void:
	GUARD.arm(self, "ship_warm_2466_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		fails.append(msg)
		print("FAIL: " + msg)


func _box_mesh(surfaces: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var arr := BoxMesh.new().get_mesh_arrays()
	for entry in surfaces:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var si := mesh.get_surface_count() - 1
		mesh.surface_set_material(si, entry["mat"])
		mesh.surface_set_name(si, entry["name"])
	return mesh


func _check_destruct_warm() -> void:
	var arrays := BoxMesh.new().get_mesh_arrays()
	var labels := PackedFloat32Array()
	labels.resize(2 * arrays[Mesh.ARRAY_VERTEX].size())
	arrays[Mesh.ARRAY_CUSTOM0] = labels
	var rg := Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	for compression: int in [0, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES]:
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, rg | compression)
		mesh.surface_set_material(0, StandardMaterial3D.new())
		var fmt := mesh.surface_get_format(0)
		_check((fmt & Mesh.ARRAY_FORMAT_CUSTOM0) != 0 and (fmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) == compression
			and STAGE_IN._triangle_supported(fmt), "destruct v2 label layout supported (fmt %x)" % fmt)
		var warm := STAGE_IN.warm_keys_for([mesh])
		_check(warm.unsupported == 0 and warm.keys.size() == 1, "destruct v2 warmed once (fmt %x)" % fmt)
		var proxy := STAGE_IN._triangle(fmt)
		_check(proxy != null and proxy.surface_get_format(0) == fmt, "destruct v2 proxy preserves fmt %x" % fmt)
	var rgba := Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	for extra: int in [rgba, Mesh.ARRAY_FORMAT_CUSTOM1, Mesh.ARRAY_FORMAT_CUSTOM2, Mesh.ARRAY_FORMAT_CUSTOM3]:
		var unsupported := Mesh.ARRAY_FORMAT_VERTEX | extra
		_check(not STAGE_IN._triangle_supported(unsupported) and STAGE_IN._triangle(unsupported) == null,
			"skip unsupported custom layout %x" % unsupported)


func _check_paint_prime_pacing() -> void:
	# Cold run 6 had a new turret layout using the same gem shader as the exterior,
	# followed by a new interior shader. Shader-only pacing put both in one frame.
	var shell := StandardMaterial3D.new()
	var gem := StandardMaterial3D.new()
	gem.emission_enabled = true
	var room := StandardMaterial3D.new()
	room.ao_enabled = true
	var skin := MeshInstance3D.new()
	skin.mesh = _box_mesh([{"name": "shell", "mat": shell}, {"name": "gem", "mat": gem},
		{"name": "same_layout", "mat": gem}])
	var turret := MeshInstance3D.new()
	var turret_mesh := STAGE_IN._triangle(Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL)
	turret_mesh.surface_set_material(0, gem)
	turret.mesh = turret_mesh
	var rooms := MeshInstance3D.new()
	rooms.mesh = _box_mesh([{"name": "room", "mat": room}])
	var sv := SHIP_VIEW.new()
	sv.fac = "glasswrights"
	for mi in [skin, turret, rooms]:
		sv.add_child(mi)
		sv.meshes.append(mi)
	sv._end_pending = true
	var battle := PaintBattle.new()
	battle.ship = sv
	battle._ls = {"frames": 0, "worst_stretch": 0}
	battle._ls_t = Time.get_ticks_usec()
	root.add_child(battle)
	var seen := {}
	var ok := await battle._setup_ship_paint(sv, battle._build_gen, seen, true)
	var per_frame := {}
	for frame in battle.prime_frames:
		per_frame[frame] = int(per_frame.get(frame, 0)) + 1
	var peak := 0
	for n in per_frame.values():
		peak = maxi(peak, int(n))
	_check(ok and battle.primes.size() == 4 and peak == 1,
		"covered ship paint primes four cold shader/layout pairs at one per frame (got %d, peak %d)" % [battle.primes.size(), peak])
	_check(not battle.bound_too_soon and skin.get_surface_override_material(1) != null
		and skin.get_surface_override_material(1) == skin.get_surface_override_material(2)
		and skin.get_surface_override_material(1) == turret.get_surface_override_material(0)
		and rooms.get_surface_override_material(0) != null,
		"paint binds only after priming, reuses the exact gem material, and paints the interior")
	if battle.primes.size() == 4:
		_check(battle.primes[1]["mat"] == battle.primes[2]["mat"]
			and battle.primes[1]["surface"]["format"] != battle.primes[2]["surface"]["format"],
			"same shader in the new turret layout gets a separate prime")
		for job in battle.primes:
			_check(job["surface"]["vertex_count"] == 3, "each prime carries only one tiny surface")
	# Revisit the same shader/layout set as another cold model. A small CPU
	# pass needs no forced frame once each layout is proven ready.
	for mi in [skin, turret, rooms]:
		for surface in mi.mesh.get_surface_count():
			mi.set_surface_override_material(surface, null)
	battle._ls_t = Time.get_ticks_usec()
	sv._looked = false
	ok = await battle._setup_ship_paint(sv, battle._build_gen, seen, true)
	_check(ok and battle.primes.size() == 4 and battle.forced_after_paint == 0,
		"completed paint needs no forced frame on either a fresh or a primed layout")
	print("covered paint prime pacing: %d jobs across %d frames, peak %d" % [battle.primes.size(), per_frame.size(), peak])
	sv.free()
	battle.free()


# A prime is one job, not one pipeline. Replay the GPU bench's full-frame count,
# which includes every source before and during the draw. The source list is
# diagnostic only: it covers just the draw. Headless Godot cannot measure either.
func _covered_pipeline_failures(trace: String, roster: Dictionary, budget: int) -> Array[String]:
	var failures: Array[String] = []
	var row := RegEx.create_from_string(r"^([\d.]+) ms \| ([^|]*) \| \d+ ms (?:ships|ship_warm)(?:->[^ ]*)? \(began at \d+ ms\):")
	var count := RegEx.create_from_string(r", (\d+) pipelines compiled,")
	var seen := {}
	var peaks := {}
	var lines := trace.split("\n")
	for i in lines.size():
		var line := lines[i]
		var covered := row.search(line)
		if covered == null:
			continue
		var elapsed_ms := float(covered.get_string(1))
		var code := covered.get_string(2)
		var sample := count.search(line)
		if sample == null:
			failures.append("line %d %s: missing full-frame pipeline count" % [i + 1, code])
			continue
		seen[code] = true
		var total := int(sample.get_string(1))
		var best: Vector2 = peaks[code][0] if peaks.has(code) else Vector2.ZERO
		if total > budget and (total > best.x or (total == best.x and elapsed_ms > best.y)):
			peaks[code] = [Vector2(total, elapsed_ms), "line %d: %d > %d pipelines | %s" % [i + 1, total, budget, line.strip_edges()]]
	for peak in peaks.values():
		failures.append(peak[1])
	for code in roster:
		if not seen.has(code):
			failures.append("no covered ship frames for %s" % code)
	return failures


func _eclipse_warm_roster() -> Dictionary:
	var api := BATTLE_SCRIPT.API.new()
	var error := api.load_rules()
	_check(error.is_empty(), "load the Eclipse bench rules: " + error)
	if not error.is_empty():
		return {}
	var cfg := LOAD_BENCH.ECLIPSE_2466
	api.new_battle_scenario(cfg, int(cfg["seed"]))
	var roster := {}
	for unit in api.view()["units"]:
		var path := SHIP_VIEW.hull_path(unit)
		var code: String = path.get_file().get_basename() if not path.is_empty() else HT.code_for(unit["fac"], unit["cls"])
		_check(not code.is_empty(), "Eclipse bench unit has a hull code: " + str(unit["id"]))
		if not code.is_empty():
			roster[code] = true
	_check(not roster.is_empty(), "Eclipse bench has a warm roster")
	return roster


func _check_covered_pipeline_trace(roster: Dictionary) -> void:
	var rows := PackedStringArray()
	var format := ("16.000 ms | %s | 16 ms %s (began at 100 ms): draw 8 ms, "
		+ "%d pipelines compiled, 0 world bakes pending (inside the draw by source: %s)")
	for code in roster:
		rows.append(format % [code, "ships", 2, "surface 1, mesh 1"])
	var clean := "\n".join(rows)
	_check(_covered_pipeline_failures(clean, roster, 2).is_empty(), "all warm ships pass at the exact pipeline budget")
	for code in roster:
		for source in ["mesh 3", "surface 3", "draw 3", "canvas 3", "specialization 3", "mesh 1, surface 2", "-"]:
			# "-" also tests submissions entirely before the draw.
			var burst := format % [code, "ship_warm->ships", 3, source]
			var result := _covered_pipeline_failures(clean + "\n" + burst, roster, 2)
			_check(result.size() == 1 and result[0].contains("| %s |" % code),
				"reject a covered burst on %s with draw sources %s" % [code, source])
	if not rows.is_empty():
		var bad_count := rows[0].replace("2 pipelines compiled", "no count")
		_check(_covered_pipeline_failures(clean + "\n" + bad_count, roster, 2).size() == 1,
			"missing full-frame count fails even when the same ship has other samples")
		var outside := rows[0].replace("16 ms ships", "16 ms world_build->ships").replace("2 pipelines compiled", "9 pipelines compiled")
		_check(_covered_pipeline_failures(clean + "\n" + outside, roster, 2).is_empty(),
			"covered warm phase follows the phase at the start of the frame")
		rows.remove_at(rows.size() - 1)
		_check(_covered_pipeline_failures("\n".join(rows), roster, 2).size() == 1, "missing warm ship fails trace check")
	print("covered pipeline trace fixtures checked %d ships and all five pipeline sources" % roster.size())


func _check_two_hex_sliced(mesh: ArrayMesh) -> void:
	var original_manifest = SHIP_VIEW._manifest
	SHIP_VIEW._manifest = {"ships": {"sliced_two_hex": {"res": "fixture"}}}
	var kit := Node3D.new()
	kit.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["room_mat_0", "room_mat_1"]})
	var skin := MeshInstance3D.new()
	skin.mesh = mesh
	kit.add_child(skin)
	var sv := SHIP_VIEW.new()
	sv.pre_inst = kit  # Use the same handoff as the battle's worker-made kit.
	var stern := Vector3(14.0, 0.0, 32.0)
	var unit := {"id": "sliced_two_hex", "code": "sliced_two_hex", "fac": "hullbreakers",
		"cls": "Battle-barge", "two_hex": true, "facing": 1}
	sv.setup_begin(unit, stern, true, true)
	SHIP_VIEW._manifest = original_manifest
	_check(sv._rooms_pending and skin.get_node_or_null("interior_rooms") == null,
		"two-hex setup defers its kit room split")
	var ok: bool = await SHIP_VIEW.setup_rooms(sv, func(_force: bool, _step: String) -> bool:
		await process_frame
		return true)
	_check(ok and skin.get_node_or_null("interior_rooms") in sv.meshes,
		"two-hex sliced setup collects the split kit rooms")
	var seen_sigs := {}
	while not sv.setup_look(1, seen_sigs):
		await process_frame
	sv.setup_end()
	sv.set_marker(true)
	root.add_child(sv)
	var half_hex := HT.HEX_ACROSS * 0.5
	var centre := stern + Basis(Vector3.UP, SHIP_VIEW.yaw_of(1)) * Vector3(half_hex, 0.0, 0.0)
	_check(sv.position == stern and sv.footprint_position().is_equal_approx(centre)
		and is_equal_approx(sv.marker.position.x, half_hex)
		and sv.marker.mesh.get_aabb().size.x > HT.HEX_ACROSS,
		"sliced two-hex hull and marker keep main's offset from the stern")
	sv.free()


func _check_room_teardown(mesh: ArrayMesh) -> void:
	var sv := SHIP_VIEW.new()
	var kit := Node3D.new()
	kit.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["room_mat_0", "room_mat_1"]})
	sv.add_child(kit)
	var skin := MeshInstance3D.new()
	skin.mesh = mesh
	kit.add_child(skin)
	sv.hull = kit
	sv._end_pending = true
	sv._rooms_pending = true
	var tid := [-1]
	var ok: bool = await SHIP_VIEW.setup_rooms(sv, func(_force: bool, _step: String) -> bool:
		await process_frame
		sv.free()
		return true, func(worker: int) -> void: tid[0] = worker)
	if tid[0] >= 0:
		WorkerThreadPool.wait_for_task_completion(tid[0])
	_check(not ok and not is_instance_valid(sv), "sliced room setup cancels if its ship is freed during a checkpoint")


func _check_offscreen_overlay() -> void:
	var host := Node3D.new()
	var camera := Camera3D.new()
	host.add_child(camera)
	root.add_child(host)
	var stage := STAGE_IN.new()
	stage.cam = camera
	stage.start(host)
	var mesh := _box_mesh([{"name": "base", "mat": StandardMaterial3D.new()}])
	var warmed := MeshInstance3D.new()
	warmed.mesh = mesh
	warmed.position.z = 40.0  # Behind the camera.
	var overlay := MeshInstance3D.new()
	overlay.mesh = mesh
	overlay.position = warmed.position
	overlay.material_overlay = StandardMaterial3D.new()
	stage._mark_warmed_mesh(warmed)  # Substitute for the Forward+ warm draw in this headless probe.
	host.add_child(warmed)
	host.add_child(overlay)
	_check(not stage._in_view(warmed) and not stage._in_view(overlay), "StageIn overlay probe is off-camera")
	stage._on_post()
	_check(warmed.layers == 1 and not warmed.has_meta(STAGE_IN.META), "the warmed instance releases off-camera")
	_check(overlay.layers == STAGE_IN.BIT and overlay.has_meta(STAGE_IN.META),
		"off-camera instance with the same base/layout and an unwarmed overlay stays staged")
	stage._mark_warmed_mesh(overlay)
	stage._on_post()
	_check(overlay.layers == 1 and not overlay.has_meta(STAGE_IN.META), "the overlay releases once its instance is warmed")
	stage.stop()
	host.free()


func _legacy_lift_acc(view: SHIP_VIEW, p: float) -> float:
	const E := 1.0 / 240.0
	var y0 := (view._gl_pose(maxf(p - E, 0.0))[0] as Vector3).y
	var y1 := (view._gl_pose(p)[0] as Vector3).y
	var y2 := (view._gl_pose(minf(p + E, 1.0))[0] as Vector3).y
	return (y2 - 2.0 * y1 + y0) / (E * E)


func _check_ram_lift(view: SHIP_VIEW, steps: Array, opts: Dictionary) -> void:
	view.play_glide(steps, 0.55, opts)
	var legacy_peak := 0.0
	var coarse_peak := 0.0
	for k in 241:
		legacy_peak = maxf(legacy_peak, absf(_legacy_lift_acc(view, k / 240.0)))
	for k in 81:
		coarse_peak = maxf(coarse_peak, absf(_legacy_lift_acc(view, k / 80.0)))
	_check(not view.gl_clearance.is_empty() and legacy_peak > 1e-4, "ram lift A/B has a real clearance climb")
	_check(absf(coarse_peak - legacy_peak) > 1e-3, "ram lift A/B distinguishes the 81- and 241-sample scans")
	var dt := 1.0 / 60.0
	var blend := 1.0 - exp(-dt * SHIP_VIEW.JET_K)
	var legacy_level := 0.0
	var coarse_level := 0.0
	var max_delta := 0.0
	var puffs := 0
	var threshold_changes := 0
	var coarse_threshold_changes := 0
	var frames := ceili(view.path_dur / dt)
	for i in range(1, frames + 1):
		view.gl_p = minf(i * dt / view.path_dur, 1.0)
		var acc := _legacy_lift_acc(view, view.gl_p)
		legacy_level = lerpf(legacy_level, clampf(acc / maxf(legacy_peak, 1e-4), -1.0, 1.0), blend)
		coarse_level = lerpf(coarse_level, clampf(acc / maxf(coarse_peak, 1e-4), -1.0, 1.0), blend)
		view._glide_thrusters([view._gl_pose(view.gl_p)], dt)
		max_delta = maxf(max_delta, absf(view.jet_lift - legacy_level))
		var legacy_puff := absf(legacy_level) > SHIP_VIEW.JET_ON
		puffs += int(legacy_puff)
		threshold_changes += int(legacy_puff != (absf(view.jet_lift) > SHIP_VIEW.JET_ON))
		coarse_threshold_changes += int(legacy_puff != (absf(coarse_level) > SHIP_VIEW.JET_ON))
	_check(is_equal_approx(view.gl_vypk, legacy_peak) and max_delta < 1e-6 and threshold_changes == 0,
		"ram lift matches legacy 241-sample peak and puff threshold")
	_check(coarse_threshold_changes > 0, "ram lift fixture catches the coarse scan changing puff decisions")
	print("ram lift A/B: peak %.6f vs legacy %.6f (81-sample %.6f), max level delta %.6f, %d/%d frames over threshold, %d differences (81-sample %d)" %
		[view.gl_vypk, legacy_peak, coarse_peak, max_delta, puffs, frames, threshold_changes, coarse_threshold_changes])


func _run() -> void:
	# Replay a Board capture without needing a GPU or the installed hulls:
	# --script res://render/test/ship_warm_2466_check.gd -- <frames_2466.txt> <pipelines-per-frame>
	var roster := _eclipse_warm_roster()
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		if args.size() != 2 or not args[1].is_valid_int() or int(args[1]) < 0 or not FileAccess.file_exists(args[0]):
			printerr("Usage: ship_warm_2466_check.gd -- <frames_2466.txt> <nonnegative pipelines-per-frame>")
			quit(1)
			return
		for failure in _covered_pipeline_failures(FileAccess.get_file_as_string(args[0]), roster, int(args[1])):
			_check(false, failure)
		if fails.is_empty():
			print("PASS covered pipeline trace: %d ships, at most %d pipelines per frame" % [roster.size(), int(args[1])])
		quit(0 if fails.is_empty() else 1)
		return
	_check_covered_pipeline_trace(roster)
	# 1. LOOK.hull sets disable_fog = true up front so NebulaHulls never mutates warmed materials.
	var src_pearl := StandardMaterial3D.new()
	src_pearl.resource_name = "I15_11_hull"
	var look_pearl := LOOK.hull(src_pearl, "glasswrights", true) as BaseMaterial3D
	_check(look_pearl != null and look_pearl.disable_fog, "LOOK.hull sets disable_fog = true for ithar")
	var src_eclipse := StandardMaterial3D.new()
	var look_eclipse := LOOK.hull(src_eclipse, "eclipse", true) as BaseMaterial3D
	_check(look_eclipse != null and look_eclipse.disable_fog, "LOOK.hull sets disable_fog = true for deathless")
	var fitted := LOOK.fitted(look_pearl, 2.0) as BaseMaterial3D
	_check(fitted != null and fitted.disable_fog, "LOOK.fitted preserves disable_fog = true")

	# 2. StageIn._triangle preserves shadow_mesh vertex format and CW front-face winding.
	_check_destruct_warm()
	var fmt := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var shadow_fmt := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var proxy := STAGE_IN._triangle(fmt, shadow_fmt)
	_check(proxy != null and proxy.get_surface_count() == 1, "StageIn._triangle builds 1 surface")
	_check(proxy != null and proxy.shadow_mesh != null and proxy.shadow_mesh.get_surface_count() == 1, "StageIn._triangle attaches shadow_mesh when shadow_fmt is given")
	if proxy != null and proxy.shadow_mesh != null:
		var got_shadow := proxy.shadow_mesh.surface_get_format(0)
		_check((got_shadow & Mesh.ARRAY_FORMAT_VERTEX) != 0 and (got_shadow & Mesh.ARRAY_FORMAT_NORMAL) == 0,
			"shadow_mesh proxy keeps vertex-only format")
	_check(STAGE_IN._warm_material_key(null) == "-" and STAGE_IN._warm_shader_name(null) == "default",
		"StageIn material helpers handle null")
	var g0 := StandardMaterial3D.new()
	var g1 := StandardMaterial3D.new()
	g1.grow = true
	_check(STAGE_IN.shader_sig(g0) != STAGE_IN.shader_sig(g1), "shader_sig distinguishes grow")
	var ch0 := StandardMaterial3D.new()
	var ch1 := StandardMaterial3D.new()
	ch1.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	var ch2 := StandardMaterial3D.new()
	ch2.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	var ch3 := StandardMaterial3D.new()
	ch3.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_ALPHA
	_check(STAGE_IN.shader_sig(ch0) != STAGE_IN.shader_sig(ch1)
		and STAGE_IN.shader_sig(ch0) != STAGE_IN.shader_sig(ch2)
		and STAGE_IN.shader_sig(ch0) != STAGE_IN.shader_sig(ch3),
		"shader_sig distinguishes metallic/roughness/ao texture channels")

	# 2b. _warm_viewport keeps the proxy triangle inside [near, far] even when battle_cam.near is 15.0,
	# and mirrors battle Forward+ specialization inputs (fill directional light, omni light, decal, spot light, shadow atlas).
	var vp_host := Node3D.new()
	root.add_child(vp_host)
	var fake_cam := Camera3D.new()
	fake_cam.near = 15.0
	fake_cam.far = 2500.0
	fake_cam.fov = 45.0
	var fake_env := Environment.new()
	fake_cam.environment = fake_env
	vp_host.add_child(fake_cam)
	var host_spot := SpotLight3D.new()
	vp_host.add_child(host_spot)
	var warm_vp := STAGE_IN._warm_viewport(vp_host, null, fake_cam)
	var warm_cam: Camera3D = null
	var has_fill := false
	var has_omni := false
	var has_decal := false
	var has_spot := false
	for child in warm_vp.get_children():
		if child is Camera3D:
			warm_cam = child as Camera3D
		elif child.name == "WarmFillLight" and child is DirectionalLight3D and (child as Light3D).light_cull_mask == STAGE_IN.BIT:
			has_fill = true
		elif child.name == "WarmOmniLight" and child is OmniLight3D and (child as Light3D).light_cull_mask == STAGE_IN.BIT:
			has_omni = true
		elif child.name == "WarmDecal" and child is Decal and (child as Decal).cull_mask == STAGE_IN.BIT:
			has_decal = true
		elif child.name == "WarmSpotLight" and child is SpotLight3D and (child as Light3D).light_cull_mask == STAGE_IN.BIT:
			has_spot = true
	_check(warm_cam != null and warm_cam.near <= 1.0 and warm_cam.near < warm_cam.position.z and warm_cam.far > warm_cam.position.z,
		"_warm_viewport keeps proxy at z=0 inside camera [near, far] even when battle_cam.near=15")
	_check(warm_vp.world_3d != null and warm_vp.world_3d.environment == fake_env,
		"_warm_viewport copies battle environment to world_3d")
	_check(warm_vp.positional_shadow_atlas_size == vp_host.get_viewport().positional_shadow_atlas_size
		and warm_vp.positional_shadow_atlas_16_bits == vp_host.get_viewport().positional_shadow_atlas_16_bits,
		"_warm_viewport copies positional shadow atlas settings from source viewport")
	_check(has_fill and has_omni and has_spot and (not STAGE_IN._warm_decals_enabled() or has_decal),
		"_warm_viewport mirrors fill/omni/spot/decal specialization inputs on layer BIT (fill=%s omni=%s spot=%s decal=%s)" % [has_fill, has_omni, has_spot, has_decal])
	vp_host.free()

	# 2b2. Off-screen warmed meshes release immediately on attach+1 (D20_23 late reveal fix) while
	# un-warmed off-screen meshes stay staged until in-view or drain.
	var os_host := Node3D.new()
	root.add_child(os_host)
	var os_cam := Camera3D.new()
	os_cam.position = Vector3(0, 0, 10)
	os_cam.near = 0.5
	os_cam.far = 100.0
	os_host.add_child(os_cam)
	var os_stage := STAGE_IN.new()
	os_stage.cam = os_cam
	os_stage.start(os_host)
	var mat_unwarmed := StandardMaterial3D.new()
	var mat_warmed := StandardMaterial3D.new()
	var mi_unwarmed := MeshInstance3D.new()
	mi_unwarmed.mesh = _box_mesh([{"name": "u", "mat": mat_unwarmed}])
	mi_unwarmed.position = Vector3(0, 0, 50)   # behind os_cam -> _in_view == false
	var mi_warmed := MeshInstance3D.new()
	mi_warmed.mesh = _box_mesh([{"name": "w", "mat": mat_warmed}])
	mi_warmed.position = Vector3(0, 0, 50)     # behind os_cam -> _in_view == false
	os_stage._mark_warmed_mesh(mi_warmed)
	os_host.add_child(mi_unwarmed)
	os_host.add_child(mi_warmed)
	_check(mi_unwarmed.layers == STAGE_IN.BIT and mi_warmed.layers == STAGE_IN.BIT,
		"StageIn stages newly added meshes before first post-draw")
	os_stage._on_post()
	_check(mi_warmed.layers != STAGE_IN.BIT and not mi_warmed.has_meta(STAGE_IN.META),
		"warmed off-screen mesh releases on attach+1 instead of stalling until pull_back")
	_check(mi_unwarmed.layers == STAGE_IN.BIT and mi_unwarmed.has_meta(STAGE_IN.META),
		"un-warmed off-screen mesh remains staged until in view or drain")
	os_stage.stop()
	os_host.free()

	# 2b3. RCS cone-jet mesh/material can be warmed by StageIn._triangle before first ship attach,
	# and later faction puffs create zero new shaders.
	var rcs_warm := SHIP_VIEW.build_rcs_jet("sunward", Vector3.RIGHT, 1.0, 0.2, 0.5, 0.01, 0.5)
	var rcs_am := rcs_warm.mesh as ArrayMesh
	var rcs_fmt := rcs_am.surface_get_format(0) if rcs_am != null and rcs_am.get_surface_count() > 0 else 0
	var rcs_tri := STAGE_IN._triangle(rcs_fmt, 0)
	_check(rcs_am != null and rcs_am.surface_get_primitive_type(0) == Mesh.PRIMITIVE_TRIANGLES
		and rcs_tri != null and rcs_tri.get_surface_count() == 1,
		"StageIn._triangle supports RCS cone-jet ArrayMesh format")
	var rcs_warm_key := STAGE_IN._warm_material_key(rcs_warm.material_override)
	var rcs_watch_was := SKEEP.watch
	SKEEP.watch = true
	SKEEP.made.clear()
	var rcs_live := SHIP_VIEW.build_rcs_jet("eclipse", Vector3.LEFT, 2.0, 0.3, 0.9, 0.7, 0.3)
	var rcs_shaders := SKEEP.made.duplicate()
	SKEEP.made.clear()
	SKEEP.watch = rcs_watch_was
	_check(rcs_shaders.is_empty() and STAGE_IN._warm_material_key(rcs_live.material_override) == rcs_warm_key,
		"warmed RCS jet shader is reused with zero new shaders by other factions (got %s)" % str(rcs_shaders))
	rcs_warm.free()
	rcs_live.free()

	# 2c. Capital with preferred height 0 warms real drop-line/dot shaders before attach,
	# drops temporary nodes so an unlifted capital stays drop == null, and creates zero new
	# shaders when clearance lifts the capital after attach.
	var cap_u := {"id": "cap_2466", "cls": "Battleship", "fac": "glasswrights"}
	_check(is_zero_approx(ALT_BAND.height(cap_u)), "capital preferred altitude is 0 (below DROP_MIN)")
	var drop_sv := SHIP_VIEW.new()
	drop_sv.process_mode = Node.PROCESS_MODE_DISABLED
	drop_sv.prepare_drop()
	_check(drop_sv.drop != null and drop_sv.drop_dot != null and not drop_sv.drop.visible and not drop_sv.drop_dot.visible,
		"prepare_drop creates hidden fx_drop and fx_drop_dot when band_y is 0")
	var warmed_drop_key := ""
	var warmed_dot_key := ""
	if drop_sv.drop != null and drop_sv.drop_dot != null:
		warmed_drop_key = STAGE_IN._warm_material_key(drop_sv.drop.material_override)
		warmed_dot_key = STAGE_IN._warm_material_key(drop_sv.drop_dot.material_override)
		for pm_mi: MeshInstance3D in [drop_sv.drop, drop_sv.drop_dot]:
			var raw := RenderingServer.mesh_get_surface(pm_mi.mesh.get_rid(), 0)
			var p_fmt := int(raw.get("format", 0))
			var p_tri := STAGE_IN._triangle(p_fmt, 0)
			_check(int(raw.get("primitive", -1)) == Mesh.PRIMITIVE_TRIANGLES and p_tri != null and p_tri.get_surface_count() == 1,
				"StageIn._triangle supports PrimitiveMesh %s" % pm_mi.name)
	drop_sv.release_drop()
	_check(drop_sv.drop == null and drop_sv.drop_dot == null, "release_drop keeps unlifted capital drop == null")
	var watch_was := SKEEP.watch
	SKEEP.watch = true
	SKEEP.made.clear()
	drop_sv.set_band(4.5)   # simulates clearance lift in battle._set_rest_band
	# issue 3067 (R554): built hidden at rest; hovering shows them, with no new shader either
	_check(drop_sv.drop != null and not drop_sv.drop.visible and drop_sv.drop_dot != null and not drop_sv.drop_dot.visible,
		"lifted capital builds its drop-line and dot after attach, hidden at rest")
	drop_sv.set_hot(true)
	drop_sv._drop_step(1.0)
	var lift_shaders := SKEEP.made.duplicate()
	SKEEP.made.clear()
	SKEEP.watch = watch_was
	_check(drop_sv.drop != null and drop_sv.drop.visible and drop_sv.drop_dot != null and drop_sv.drop_dot.visible,
		"hovering the lifted capital shows its drop-line and dot")
	_check(lift_shaders.is_empty(), "lifted capital creates zero new shaders after warm-up (got %s)" % str(lift_shaders))
	if drop_sv.drop != null and drop_sv.drop_dot != null:
		_check(STAGE_IN._warm_material_key(drop_sv.drop.material_override) == warmed_drop_key
			and STAGE_IN._warm_material_key(drop_sv.drop_dot.material_override) == warmed_dot_key,
			"lifted capital drop-line and dot reuse the exact warmed shader keys")
	drop_sv.free()

	# 2d. load_1434 live-layer attribution waits past attach+2 when StageIn keeps meshes hidden.
	var staged_ship := SHIP_VIEW.new()
	staged_ship.process_mode = Node.PROCESS_MODE_DISABLED
	staged_ship.code = "CAP_DELAYED"
	var sm0 := MeshInstance3D.new()
	sm0.mesh = BoxMesh.new()
	var sm1 := MeshInstance3D.new()
	sm1.mesh = BoxMesh.new()
	staged_ship.add_child(sm0)
	staged_ship.add_child(sm1)
	staged_ship.meshes = [sm0, sm1]
	# Hide both on StageIn.BIT just like StageIn._added() does on attach.
	for gm: GeometryInstance3D in [sm0, sm1]:
		gm.set_meta(STAGE_IN.META, gm.layers)
		gm.layers = STAGE_IN.BIT
	root.add_child(staged_ship)
	staged_ship.set_process(false)
	var live_watch := {}
	var early_reveals := 0
	for frame_i in range(1, 5):
		early_reveals += LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], frame_i).size()
	_check(early_reveals == 0, "staged ship logs zero live reveals while StageIn holds meshes past attach+2")
	# Reveal first mesh on frame 5 (attach+4), second mesh on frame 7 (attach+6).
	sm0.layers = int(sm0.get_meta(STAGE_IN.META))
	sm0.remove_meta(STAGE_IN.META)
	var rev5 := LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], 5)
	_check(rev5.size() == 1 and bool(rev5[0]["first"]) and int(rev5[0]["delay"]) == 4
		and int(rev5[0]["live_count"]) == 1 and int(rev5[0]["visible_total"]) == 2,
		"first live-layer draw is attributed at attach+4 when StageIn releases mesh 0")
	if rev5.size() == 1:
		var e5: Dictionary = rev5[0]["entry"]
		for gid: int in rev5[0]["newly_live"]:
			(e5["live_seen"] as Dictionary)[gid] = true
		e5["first_logged"] = true
	_check(LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], 6).is_empty(),
		"no duplicate live reveal on frame 6 while mesh 1 stays staged")
	sm1.layers = int(sm1.get_meta(STAGE_IN.META))
	sm1.remove_meta(STAGE_IN.META)
	var rev7 := LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], 7)
	_check(rev7.size() == 1 and not bool(rev7[0]["first"]) and int(rev7[0]["delay"]) == 6
		and int(rev7[0]["live_count"]) == 2 and int(rev7[0]["visible_total"]) == 2,
		"late live-layer draw is attributed at attach+6 when StageIn releases mesh 1")
	staged_ship.free()
	_check_offscreen_overlay()

	# 3. ShipView.setup_look paces unseen shader signatures to one per call.
	var m_a1 := StandardMaterial3D.new()
	var m_a2 := StandardMaterial3D.new()
	var m_b := StandardMaterial3D.new()
	m_b.emission_enabled = true
	var m_c := StandardMaterial3D.new()
	m_c.ao_enabled = true
	var sv := SHIP_VIEW.new()
	sv.fac = "glasswrights"
	var mi := MeshInstance3D.new()
	mi.mesh = _box_mesh([
		{"name": "s0", "mat": m_a1},
		{"name": "s1", "mat": m_a2},
		{"name": "s2", "mat": m_b},
		{"name": "s3", "mat": m_c},
	])
	sv.add_child(mi)
	sv.meshes = [mi]
	sv._end_pending = true
	var seen_sigs := {}
	var calls := 0
	while calls < 10:
		calls += 1
		if sv.setup_look(250000, seen_sigs):
			break
	# Surfaces 0 (new A) -> yield before 1; surface 1 (same sig A) + surface 2 (new B) -> yield before 3; surface 3 (new C) -> done.
	_check(calls == 3 and seen_sigs.size() == 3, "setup_look paced 3 unique shader sigs across 3 calls (got %d calls, %d sigs)" % [calls, seen_sigs.size()])
	for si in 4:
		var om := mi.get_surface_override_material(si) as BaseMaterial3D
		_check(om != null and om.disable_fog, "surface %d override has disable_fog = true" % si)
	sv.free()
	await _check_paint_prime_pacing()

	# 4. separate_imported_rooms builds interior_rooms from interior surfaces only, preserves LODs and paired shadow_mesh.
	var hull_root := Node3D.new()
	hull_root.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["room_mat_0", "room_mat_1"]})
	var ext_mat := StandardMaterial3D.new()
	ext_mat.resource_name = "hull_ext"
	var in0 := StandardMaterial3D.new()
	in0.resource_name = "room_mat_0"
	var in1 := StandardMaterial3D.new()
	in1.resource_name = "room_mat_1"
	var sphere := SphereMesh.new()
	sphere.radial_segments = 24
	sphere.rings = 12
	var sphere_arr := sphere.get_mesh_arrays()
	var imp := ImporterMesh.new()
	imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays(), [], {}, ext_mat, "ext0")
	imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere_arr, [], {}, in0, "in0")
	imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere_arr, [], {}, in1, "in1")
	imp.generate_lods(60.0, 25.0, [])
	var mixed := imp.get_mesh()
	var src_lod0: Array = RenderingServer.mesh_get_surface(mixed.get_rid(), 1).get("lods", [])
	var src_lod1: Array = RenderingServer.mesh_get_surface(mixed.get_rid(), 2).get("lods", [])
	var shadow := ArrayMesh.new()
	shadow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mixed.surface_get_arrays(0))
	shadow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mixed.surface_get_arrays(1))
	shadow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mixed.surface_get_arrays(2))
	mixed.shadow_mesh = shadow
	var mixed_mi := MeshInstance3D.new()
	mixed_mi.mesh = mixed
	hull_root.add_child(mixed_mi)
	HULL.separate_imported_rooms(hull_root)
	var rooms_node := mixed_mi.get_node_or_null("interior_rooms") as MeshInstance3D
	_check(rooms_node != null and rooms_node.mesh != null and rooms_node.mesh.get_surface_count() == 2,
		"interior_rooms gets 2 interior surfaces")
	_check(rooms_node != null and rooms_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"interior_rooms disables shadow casting")
	_check(mixed_mi.mesh.get_surface_count() == 1 and mixed_mi.mesh.shadow_mesh != null and mixed_mi.mesh.shadow_mesh.get_surface_count() == 1,
		"exterior skin keeps 1 surface and paired 1-surface shadow_mesh")
	var lod_summary := "0/0"
	if rooms_node != null and rooms_node.mesh != null:
		var got_lod0: Array = RenderingServer.mesh_get_surface(rooms_node.mesh.get_rid(), 0).get("lods", [])
		var got_lod1: Array = RenderingServer.mesh_get_surface(rooms_node.mesh.get_rid(), 1).get("lods", [])
		lod_summary = "%d/%d" % [got_lod0.size(), got_lod1.size()]
		_check(src_lod0.size() > 0 and src_lod1.size() > 0,
			"LOD fixture generated interior LODs (got %d, %d)" % [src_lod0.size(), src_lod1.size()])
		_check(got_lod0.size() == src_lod0.size() and got_lod1.size() == src_lod1.size(),
			"interior_rooms keeps source LOD counts (got %d/%d, want %d/%d)" % [got_lod0.size(), got_lod1.size(), src_lod0.size(), src_lod1.size()])
		if got_lod0.size() == src_lod0.size():
			for k in src_lod0.size():
				var a: Dictionary = src_lod0[k]
				var b: Dictionary = got_lod0[k]
				_check(is_equal_approx(float(a.get("edge_length", -1.0)), float(b.get("edge_length", -2.0)))
					and a.get("index_data", PackedByteArray()) == b.get("index_data", PackedByteArray()),
					"interior_rooms LOD %d matches source edge_length and index_data" % k)
	hull_root.free()

	# 4b. separate_imported_rooms_sliced decodes LODs on a worker thread, yields between surfaces,
	# matches direct separate_imported_rooms, and aborts cleanly when checkpoint returns false.
	var imp_s := ImporterMesh.new()
	imp_s.add_surface(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays(), [], {}, ext_mat, "ext0")
	imp_s.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere_arr, [], {}, in0, "in0")
	imp_s.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere_arr, [], {}, in1, "in1")
	imp_s.generate_lods(60.0, 25.0, [])
	var mixed_s := imp_s.get_mesh()
	var src_s_lod0: Array = RenderingServer.mesh_get_surface(mixed_s.get_rid(), 1).get("lods", [])
	var shadow_s := ArrayMesh.new()
	for si in mixed_s.get_surface_count():
		shadow_s.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mixed_s.surface_get_arrays(si))
	mixed_s.shadow_mesh = shadow_s
	for before_worker in [true, false]:
		var cancel_root := Node3D.new()
		cancel_root.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["room_mat_0", "room_mat_1"]})
		var cancel_mi := MeshInstance3D.new()
		cancel_mi.mesh = mixed_s
		cancel_root.add_child(cancel_mi)
		var worker := [-1, false]  # active task, ever started
		var cancel_ok: bool = await HULL.separate_imported_rooms_sliced(cancel_root, func(_force: bool, step: String) -> bool:
			return not before_worker and step == "read interior surface", func(tid: int) -> void:
			worker[0] = tid
			if tid >= 0:
				worker[1] = true)
		if worker[0] >= 0:
			WorkerThreadPool.wait_for_task_completion(worker[0])
		_check(not cancel_ok and cancel_mi.get_node_or_null("interior_rooms") == null
			and bool(worker[1]) != before_worker,
			"sliced room setup cancels without attaching rooms %s the LOD worker starts" % ["before" if before_worker else "after"])
		cancel_root.free()

	await _check_room_teardown(mixed_s.duplicate() as ArrayMesh)
	await _check_two_hex_sliced(mixed_s.duplicate() as ArrayMesh)

	var sliced_root := Node3D.new()
	sliced_root.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["room_mat_0", "room_mat_1"]})
	var sliced_mi := MeshInstance3D.new()
	sliced_mi.mesh = mixed_s
	sliced_root.add_child(sliced_mi)
	var room_steps: Array[String] = []
	var worker_tids: Array[int] = []
	var sliced_ok: bool = await HULL.separate_imported_rooms_sliced(sliced_root, func(_force: bool, step: String) -> bool:
		room_steps.append(step)
		await process_frame
		return true, func(tid: int) -> void:
		worker_tids.append(tid))
	var sliced_room := sliced_mi.get_node_or_null("interior_rooms") as MeshInstance3D
	var got_s_lod0: Array = RenderingServer.mesh_get_surface(sliced_room.mesh.get_rid(), 0).get("lods", []) if sliced_room != null and sliced_room.mesh != null else []
	_check(sliced_ok and room_steps.slice(0, 2) == ["read interior surface", "read interior surface"]
		and worker_tids.size() == 2 and worker_tids[0] >= 0 and worker_tids[1] == -1,
		"sliced room setup checkpoints both raw reads and runs its LOD worker (steps=%s tids=%s)" % [str(room_steps), str(worker_tids)])
	_check(sliced_room != null and sliced_room.mesh.get_surface_count() == 2 and sliced_mi.mesh.get_surface_count() == 1
		and sliced_mi.mesh.shadow_mesh != null and sliced_mi.mesh.shadow_mesh.get_surface_count() == 1
		and got_s_lod0.size() == src_s_lod0.size(),
		"separate_imported_rooms_sliced preserves interior surfaces, LODs, and paired shadow_mesh")
	sliced_root.free()

	# 4c. play_glide + AltitudeBand broadphase skips full poses when clear and matches exact
	# clearance when blocked (issue 2655 run 6 live#23 fix + Artoo comment 7347461706).
	var compare_clearance := func(pose_at: Callable, pos_only_at: Callable, dur: float, half: Vector3, obs: Array, ram_at: float, label: String, require_nonempty := true) -> void:
		var fast_records: Array = []
		var tracked_fast := func(t: float) -> Array:
			var arr: Array = pos_only_at.call(t)
			fast_records.append([arr, arr.duplicate(true)])
			return arr
		var exact_sol := ALT_BAND.clearance_profile(pose_at, dur, half, 0.0, obs, ram_at)
		var fast_sol := ALT_BAND.clearance_profile(pose_at, dur, half, 0.0, obs, ram_at, tracked_fast)
		var exact_h: PackedFloat32Array = exact_sol["height"]
		var fast_h: PackedFloat32Array = fast_sol["height"]
		var max_diff := 0.0
		if exact_h.size() == fast_h.size():
			for hi in exact_h.size():
				max_diff = maxf(max_diff, absf(exact_h[hi] - fast_h[hi]))
		var mutated := false
		for rec in fast_records:
			if rec[0] != rec[1]:
				mutated = true
				break
		_check(not mutated, "%s keeps fast endpoint arrays immutable" % label)
		_check((not require_nonempty or not exact_h.is_empty())
			and exact_h.size() == fast_h.size()
			and is_equal_approx(float(exact_sol["lead"]), float(fast_sol["lead"]))
			and max_diff < 1e-4,
			"%s matches old full sweep (n=%d/%d, lead=%.2f/%.2f, max_diff=%.6f)" % [
				label, fast_h.size(), exact_h.size(), float(fast_sol["lead"]), float(exact_sol["lead"]), max_diff])

	var glide_sv := GlideProbe.new()
	glide_sv.process_mode = Node.PROCESS_MODE_DISABLED
	glide_sv.fac = "glasswrights"
	glide_sv.L = 22.0
	glide_sv.half_w = 5.0
	glide_sv.half_h = 3.0
	glide_sv.flight_half = Vector3(11.0, 3.0, 5.0)
	glide_sv.position = Vector3.ZERO
	glide_sv.cur_yaw = 0.0
	var g_steps: Array = [
		{"kind": "turn", "yaw": PI / 3.0, "w": 0.9},
		{"kind": "move", "p": Vector3(17.32, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(34.64, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(51.96, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(69.28, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(86.60, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "turn", "yaw": 0.0, "w": 0.9},
	]
	var clear_obs: Array = [{"pos": Vector3(45.0, 0.0, 120.0), "yaw": 0.0, "half": Vector3(8.0, 4.0, 8.0), "ram_target": false}]
	var block_obs: Array = [{"pos": Vector3(43.3, 0.0, 0.0), "yaw": 0.0, "half": Vector3(8.0, 4.0, 8.0), "ram_target": false}]
	var g_opts := {
		"mass": 0.7, "cap": 7.0, "thrusters": false, "nose_first": true,
		"corner_pace": 0.28, "bank_degrees": 1.5, "end_band": 0.0,
		"clear_half": Vector3(11.2, 3.3, 5.2), "obstacles": clear_obs, "charge": false, "wing": false,
	}
	glide_sv.play_glide(g_steps, 0.55, g_opts)
	var expected_probes := maxi(ceili(glide_sv.gl_T * 45.0), 3) + 1
	var fast_probes := glide_sv.fast_probes
	var full_probes := glide_sv.full_probes
	_check(fast_probes == expected_probes and full_probes == 0
		and glide_sv.gl_vpk > 0.0 and glide_sv.gl_apk > 0.0 and glide_sv.gl_clearance.is_empty(),
		"6-hex play_glide with a clear obstacle uses only %d fast endpoint probes (got %d fast / %d full)"
			% [expected_probes, fast_probes, full_probes])
	compare_clearance.call(glide_sv._gl_clear_pose, glide_sv._gl_clear_pos, glide_sv.gl_T, g_opts["clear_half"], block_obs, INF,
		"6-hex blocked obstacle broadphase")
	glide_sv.free()

	# 4d. Big shifted two-hex hull near a large hull's bow (negative yaw + foot_shift + rest_shift/yaw/scale)
	# and on a ram approach with a non-target blocker straddling the impact leg (Artoo comment 7347461706).
	var big_sv := SHIP_VIEW.new()
	big_sv.process_mode = Node.PROCESS_MODE_DISABLED
	big_sv.fac = "sunward"
	big_sv.L = 34.0
	big_sv.half_w = 7.0
	big_sv.half_h = 4.0
	big_sv.flight_half = Vector3(17.0, 4.0, 7.0)
	big_sv.foot_shift = Vector3(8.66, 0.0, 0.0)   # R497 two-hex shift (half a hex ahead of stern)
	big_sv.position = Vector3.ZERO
	big_sv.cur_yaw = -2.2
	big_sv.rest_yaw = -0.25
	big_sv.rest_shift = Vector3(1.5, 0.0, -1.2)
	big_sv._rest_y = -0.25
	big_sv._rest_s = Vector3(1.5, 0.0, -1.2)
	big_sv._rest_k = 0.88
	var bow_steps: Array = [
		{"kind": "turn", "yaw": -2.0943951, "w": 0.9},
		{"kind": "move", "p": Vector3(-8.66, 0.0, 15.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(-17.32, 0.0, 30.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(-25.98, 0.0, 45.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(-34.64, 0.0, 60.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(-43.30, 0.0, 75.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(-51.96, 0.0, 90.0), "w": 1.0, "slide": false},
		{"kind": "turn", "yaw": -1.0471975, "w": 0.9},
	]
	var big_half := Vector3(17.2, 4.3, 7.2)
	# Two obstacles clear of start/end endpoints along the shifted bow edge: first triggers full_poses cache
	# on shared endpoints, second sits in the bow graze zone where overwriting slot 1 with negative yaw drops shift_pad.
	var bow_obs: Array = [
		{"pos": Vector3(-21.6, 0.0, 37.5), "yaw": -0.4, "half": Vector3(8.0, 4.0, 5.0), "ram_target": false},
		{"pos": Vector3(-29.0, 0.0, 59.0), "yaw": 0.3, "half": Vector3(8.0, 4.0, 5.0), "ram_target": false},
	]
	var bow_opts := {
		"mass": 1.15, "cap": 4.0, "thrusters": false, "nose_first": true,
		"corner_pace": 0.28, "bank_degrees": 1.2, "end_band": 0.0,
		"rest_yaw": 0.2, "rest_shift": Vector3(-1.2, 0.0, 1.4), "rest_scale": 0.92,
		"clear_half": big_half, "obstacles": bow_obs, "charge": false, "wing": false,
	}
	big_sv.prepare_glide(bow_steps, 0.55, bow_opts)
	compare_clearance.call(big_sv._gl_clear_pose, big_sv._gl_clear_pos, big_sv.gl_T, big_half, bow_obs, INF,
		"two-hex big hull near bow")

	# Ram approach on the same shifted two-hex hull: non-target obstacles clear of start/end (one mid-run,
	# one grazing the bow near ram_at), plus ram_target at the impact hex.
	var ram_steps: Array = [
		{"kind": "move", "p": Vector3(17.32, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(34.64, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(51.96, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(69.28, 0.0, 0.0), "w": 1.0, "slide": false},
		{"kind": "move", "p": Vector3(86.60, 0.0, 0.0), "w": 1.0, "slide": false},
	]
	big_sv.cur_yaw = 0.0
	big_sv._rest_y = 0.0
	big_sv._rest_s = Vector3.ZERO
	big_sv._rest_k = 1.0
	var ram_obs: Array = [
		{"pos": Vector3(42.0, 0.0, 4.0), "yaw": 0.25, "half": Vector3(8.0, 3.5, 4.5), "ram_target": false},
		{"pos": Vector3(64.0, 0.0, 9.5), "yaw": -0.2, "half": Vector3(8.0, 3.5, 4.5), "ram_target": false},
		{"pos": Vector3(95.26, 0.0, 0.0), "yaw": 0.0, "half": Vector3(12.0, 4.0, 6.0), "ram_target": true},
	]
	var ram_opts := {
		"mass": 1.15, "cap": 4.0, "thrusters": false, "nose_first": true,
		"corner_pace": 0.28, "bank_degrees": 1.2, "end_band": 0.0,
		"clear_half": big_half, "obstacles": ram_obs, "charge": true, "wing": false,
	}
	big_sv.prepare_glide(ram_steps, 0.55, ram_opts)
	var ram_at := big_sv.gl_T * 0.72
	compare_clearance.call(big_sv._gl_clear_pose, big_sv._gl_clear_pos, big_sv.gl_T, big_half, ram_obs, ram_at,
		"two-hex ram approach")
	var ram_sol := ALT_BAND.clearance_profile(big_sv._gl_clear_pose, big_sv.gl_T, big_half, 0.0, ram_obs, ram_at, big_sv._gl_clear_pos)
	var ram_h: PackedFloat32Array = ram_sol["height"]
	_check(not ram_h.is_empty() and is_equal_approx(ram_h[-1], 0.0),
		"two-hex ram approach clears blocker and settles at impact height (end=%.4f)" % (ram_h[-1] if not ram_h.is_empty() else -999.0))
	_check_ram_lift(big_sv, ram_steps, ram_opts)
	big_sv.free()

	# Synthetic regression directly targeting slot-1 yaw vs shift_bound aliasing:
	# negative yaw (-2.5 rad) + large shift_bound (+9.0) where obstacle 1 populates full_poses[i+1]
	# and obstacle 2 sits strictly inside the shifted bow reach of the very next slice.
	var syn_half := Vector3(6.0, 2.0, 3.0)
	var syn_shift := 9.0
	var syn_yaw := -2.5
	var syn_pose := func(t: float) -> Array:
		var base := Vector3(t * 25.0, 0.0, 0.0)
		var off := Vector3(cos(syn_yaw) * syn_shift, 0.0, -sin(syn_yaw) * syn_shift)
		return [base + off, syn_yaw, 1.0]
	var syn_fast := func(t: float) -> Array:
		return [Vector3(t * 25.0, 0.0, 0.0), syn_shift, 1.0]
	var syn_obs: Array = [
		{"pos": Vector3(18.0, 0.0, 5.4), "yaw": 0.0, "half": Vector3(4.0, 2.0, 4.0), "ram_target": false},
		{"pos": Vector3(35.0, 0.0, 11.5), "yaw": 0.0, "half": Vector3(4.0, 2.0, 4.0), "ram_target": false},
	]
	compare_clearance.call(syn_pose, syn_fast, 3.0, syn_half, syn_obs, INF,
		"negative-yaw shifted endpoint cache regression")

	# 5. HullDebris.gather_sliced matches HullDebris.gather and yields at checkpoint.
	var ship_a := SHIP_VIEW.new()
	ship_a.process_mode = Node.PROCESS_MODE_DISABLED
	ship_a.fac = "glasswrights"
	var mesh_a := MeshInstance3D.new()
	mesh_a.mesh = _box_mesh([{"name": "a0", "mat": ext_mat}, {"name": "a1", "mat": ext_mat}])
	ship_a.add_child(mesh_a)
	ship_a.meshes = [mesh_a]
	root.add_child(ship_a)
	ship_a.set_process(false)
	var direct := HD.gather([ship_a])
	var yields := [0]
	var sliced: Array = await HD.gather_sliced([ship_a], func() -> bool:
		yields[0] += 1
		await process_frame
		return true, 0)
	_check(sliced.size() == direct.size() and sliced[0]["surfs"].size() == direct[0]["surfs"].size() and yields[0] >= 1,
		"gather_sliced matches gather (%d surfs, %d yields)" % [sliced[0]["surfs"].size() if not sliced.is_empty() else 0, yields[0]])
	ship_a.free()
	SHIP_VIEW.clear_look_cache()

	# 6. load_1434 cover-drop handoff, completed uncovered draw collector, and 50 ms gates (issue 2655 runs 3-5).
	var battle_res: Script = BATTLE_SCRIPT
	var has_drop_sig := false
	for s in battle_res.get_script_signal_list():
		if str(s.get("name", "")) == "cover_dropped":
			has_drop_sig = true
			break
	var has_sm_helper := false
	for m in battle_res.get_script_method_list():
		if str(m.get("name", "")) == "_pipe_surface_mesh_count":
			has_sm_helper = true
			break
	_check(has_drop_sig and has_sm_helper,
		"battle.gd exposes cover_dropped signal and _pipe_surface_mesh_count helper")

	# Muse note 3: tie the bench's cover check to battle.gd's real HUD.load_cover node and fail closed
	# when hud is missing or load_cover is renamed.
	var real_hud = BATTLE_SCRIPT.HUD.new()
	var real_b := FakeBattle.new()
	real_b.warming = false
	real_b.hud = null
	root.add_child(real_b)
	_check(not LOAD_BENCH._is_battle_uncovered(real_b),
		"missing hud fails closed as covered")
	var renamed_hud := Node.new()
	real_b.add_child(renamed_hud)
	real_b.set("hud", renamed_hud)
	_check(not LOAD_BENCH._is_battle_uncovered(real_b),
		"hud without load_cover property fails closed as covered")
	renamed_hud.free()
	real_b.add_child(real_hud)
	real_b.set("hud", real_hud)
	_check("load_cover" in real_hud,
		"battle.gd real HUD exposes load_cover")
	real_hud.loading(true)
	_check(real_hud.load_cover is ColorRect and real_hud.load_cover.is_visible_in_tree()
		and not LOAD_BENCH._is_battle_uncovered(real_b),
		"battle.gd real HUD loading(true) creates visible load_cover and marks battle covered")
	real_hud.loading(false)
	_check(real_hud.load_cover == null and LOAD_BENCH._is_battle_uncovered(real_b),
		"battle.gd real HUD loading(false) clears load_cover and marks battle uncovered")
	real_b.free()

	var base_gate := {
		"trace_written": true,
		"station": true,
		"outlier": true,
		"enemy_fac": "eclipse",
		"warm_rows": 14,
		"outlier_rows": 9,
		"ship_warm_frames": 14,
		"build_us": 37077,
		"covered_ship_frame": 43000,
		"cover_ok": true,
		"live_reveal_count": 9,
		"live_reveal_worst_us": 2937,
		"cover_dropped": true,
		"pipe_base_set": true,
		"visible_frames": 60,
		"visible_worst_us": 12000,
		"visible_surface_mesh_pipes": 0,
	}

	var run_handoff := func(cfg: Dictionary) -> Dictionary:
		var fb := FakeBattle.new()
		var fh := FakeHud.new()
		var cover := ColorRect.new()
		fh.load_cover = cover
		fh.add_child(cover)
		fb.hud = fh
		fb.add_child(fh)
		root.add_child(fb)
		var pipes := {"SURFACE": 12, "MESH": 8, "DRAW": 4, "SPECIALIZATION": 2, "CANVAS": 1}
		var pipe_reader := func() -> Dictionary:
			return pipes.duplicate()
		var collector := LOAD_BENCH.LiveGateCollector.new(LOAD_BENCH.LIVE_FRAMES_2466)
		var cb: Callable = LOAD_BENCH._attach_live_gate(fb, collector, pipe_reader)
		# Covered slow/compiling draw BEFORE cover drop must be ignored by the live gate.
		var covered_uncovered: bool = LOAD_BENCH._is_battle_uncovered(fb)
		collector.on_pre_draw(800000, covered_uncovered, pipes)
		pipes["SURFACE"] += 5
		collector.on_post_draw(920000, covered_uncovered, pipes)
		var pre_drop_draws := collector.draws.size()
		# Cover drop mirrors battle.gd:1383-1388 synchronously before any uncovered draw.
		var drop_us := 1000000
		if bool(cfg.get("emit_drop", true)):
			fb.pipe_base = int(cfg.get("pipe_base", 10))
			var base_sm := int(pipes["SURFACE"]) + int(pipes["MESH"])
			fh.load_cover.queue_free()
			fh.load_cover = null
			fb.warming = false
			fb.cover_dropped.emit(base_sm, drop_us)
		else:
			fh.load_cover.queue_free()
			fh.load_cover = null
			fb.warming = false
		var t_us := drop_us
		# Planted compile or delay in the transition gap BEFORE the first uncovered pre_draw.
		pipes["SURFACE"] += int(cfg.get("gap_surface", 0))
		pipes["MESH"] += int(cfg.get("gap_mesh", 0))
		var count := int(cfg.get("draw_count", LOAD_BENCH.LIVE_FRAMES_2466))
		for i in count:
			var before_us: int = int(cfg.get("gap_delay_us", 2000)) if i == 0 else 8000
			var draw_us: int = int(cfg.get("first_draw_us", 8000)) if i == 0 else 8000
			var pre_t := t_us + before_us
			var unc: bool = LOAD_BENCH._is_battle_uncovered(fb)
			collector.on_pre_draw(pre_t, unc, pipes)
			if i == 0:
				pipes["SURFACE"] += int(cfg.get("first_draw_surface", 0))
				pipes["MESH"] += int(cfg.get("first_draw_mesh", 0))
			var post_t := pre_t + draw_us
			collector.on_post_draw(post_t, unc, pipes)
			t_us = post_t
		if bool(cfg.get("extra_covered_draw", false)):
			var cover2 := ColorRect.new()
			fh.load_cover = cover2
			fh.add_child(cover2)
			var unc2: bool = LOAD_BENCH._is_battle_uncovered(fb)
			collector.on_pre_draw(t_us + 8000, unc2, pipes)
			collector.on_post_draw(t_us + 16000, unc2, pipes)
		collector.finish(pipes)
		if cb.is_valid() and fb.is_connected("cover_dropped", cb):
			fb.disconnect("cover_dropped", cb)
		fb.free()
		var gate_in := base_gate.duplicate()
		var lf := collector.gate_fields()
		for k in lf:
			gate_in[k] = lf[k]
		return {
			"pre_drop_draws": pre_drop_draws,
			"collector": collector,
			"gate": LOAD_BENCH._eval_2466_gate(gate_in),
		}

	# 6a. Clean cover-drop handoff + 60 real uncovered draws (including transition draw #1) passes.
	var h_clean: Dictionary = run_handoff.call({})
	_check(int(h_clean["pre_drop_draws"]) == 0
		and (h_clean["collector"] as LOAD_BENCH.LiveGateCollector).draws.size() == 60
		and (h_clean["collector"] as LOAD_BENCH.LiveGateCollector).surface_mesh_delta() == 0
		and bool((h_clean["gate"] as Dictionary)["ok"]),
		"handoff collector ignores covered draws and passes clean 60 uncovered draws (got %s)" % str((h_clean["gate"] as Dictionary)["reasons"]))

	# CPU spans belong to one uncovered draw, including work after cover-drop and before draw #1.
	var cpu_col := LOAD_BENCH.LiveGateCollector.new(2)
	var cpu_pipes := {"SURFACE": 0, "MESH": 0}
	cpu_col.record_cpu_span("covered", 98_000, 99_000)
	cpu_col.on_cover_drop(0, 100_000, 0, cpu_pipes)
	cpu_col.record_cpu_span("play_glide[I15_11]", 101_000, 111_000)
	cpu_col.on_pre_draw(112_000, true, cpu_pipes)
	cpu_col.on_post_draw(116_000, true, cpu_pipes)
	cpu_col.record_cpu_span("world.step", 118_000, 118_600)
	cpu_col.on_pre_draw(122_000, true, cpu_pipes)
	cpu_col.on_post_draw(124_000, true, cpu_pipes)
	_check(cpu_col.draws[0]["cpu_spans"] == ["play_glide[I15_11] 10.000 ms"]
		and cpu_col.draws[1]["cpu_spans"] == ["world.step 0.600 ms"],
		"CPU attribution captures the transition and does not leak into the next draw")

	# 6b. Planted SURFACE compile in the cover-drop -> first-uncovered-draw gap must FAIL.
	var h_gap_compile: Dictionary = run_handoff.call({"gap_surface": 1})
	_check((h_gap_compile["collector"] as LOAD_BENCH.LiveGateCollector).surface_mesh_delta() == 1
		and not bool((h_gap_compile["gate"] as Dictionary)["ok"]),
		"handoff collector catches SURFACE compile in cover-drop transition gap (delta=%d reasons=%s)" % [
			(h_gap_compile["collector"] as LOAD_BENCH.LiveGateCollector).surface_mesh_delta(),
			str((h_gap_compile["gate"] as Dictionary)["reasons"])])

	# 6c. Planted MESH compile during the first uncovered draw must FAIL.
	var h_first_compile: Dictionary = run_handoff.call({"first_draw_mesh": 1})
	_check((h_first_compile["collector"] as LOAD_BENCH.LiveGateCollector).surface_mesh_delta() == 1
		and not bool((h_first_compile["gate"] as Dictionary)["ok"]),
		"handoff collector catches MESH compile on first uncovered draw (delta=%d reasons=%s)" % [
			(h_first_compile["collector"] as LOAD_BENCH.LiveGateCollector).surface_mesh_delta(),
			str((h_first_compile["gate"] as Dictionary)["reasons"])])

	# 6d. Planted slow delay in the cover-drop -> first-uncovered-draw gap must FAIL.
	var h_gap_delay: Dictionary = run_handoff.call({"gap_delay_us": 62000, "first_draw_us": 2000})
	_check((h_gap_delay["collector"] as LOAD_BENCH.LiveGateCollector).worst_frame_us() == 64000
		and not bool((h_gap_delay["gate"] as Dictionary)["ok"]),
		"handoff collector catches slow delay in cover-drop gap (worst=%d us reasons=%s)" % [
			(h_gap_delay["collector"] as LOAD_BENCH.LiveGateCollector).worst_frame_us(),
			str((h_gap_delay["gate"] as Dictionary)["reasons"])])

	# 6e. Planted slow draw on the first uncovered frame itself must FAIL.
	var h_first_slow: Dictionary = run_handoff.call({"gap_delay_us": 2000, "first_draw_us": 58000})
	_check((h_first_slow["collector"] as LOAD_BENCH.LiveGateCollector).worst_frame_us() == 60000
		and not bool((h_first_slow["gate"] as Dictionary)["ok"]),
		"handoff collector catches slow first uncovered draw (worst=%d us reasons=%s)" % [
			(h_first_slow["collector"] as LOAD_BENCH.LiveGateCollector).worst_frame_us(),
			str((h_first_slow["gate"] as Dictionary)["reasons"])])

	# 6f. 60 real process_frame ticks with ZERO uncovered draws after cover release must FAIL on timeout.
	var fb0 := FakeBattle.new()
	var fh0 := FakeHud.new()
	fb0.hud = fh0
	fb0.add_child(fh0)
	root.add_child(fb0)
	var pipes0 := {"SURFACE": 20, "MESH": 5}
	var col0 := LOAD_BENCH.LiveGateCollector.new(LOAD_BENCH.LIVE_FRAMES_2466)
	var cb0: Callable = LOAD_BENCH._attach_live_gate(fb0, col0, func() -> Dictionary: return pipes0.duplicate())
	fb0.pipe_base = 10
	fb0.warming = false
	fb0.cover_dropped.emit(25, 1000000)
	for _tick in 60:
		await process_frame
	pipes0["SURFACE"] += 1
	var wait_ok: bool = await LOAD_BENCH._wait_live_draws(self, col0, 30)
	col0.finish(pipes0)
	if cb0.is_valid() and fb0.is_connected("cover_dropped", cb0):
		fb0.disconnect("cover_dropped", cb0)
	fb0.free()
	var zero_gate_in := base_gate.duplicate()
	var lf0 := col0.gate_fields()
	for k in lf0:
		zero_gate_in[k] = lf0[k]
	var zero_res: Dictionary = LOAD_BENCH._eval_2466_gate(zero_gate_in)
	_check(not wait_ok and col0.draws.size() == 0 and col0.surface_mesh_delta() == 1 and not bool(zero_res["ok"]),
		"60 process ticks with 0 uncovered draws fails on timeout and keeps post-cover compile (draws=%d sm=%d reasons=%s)" % [
			col0.draws.size(), col0.surface_mesh_delta(), str(zero_res["reasons"])])

	# 6g. 59 uncovered draws + 1 covered draw (load_cover visible) must NOT reach 60 and must FAIL.
	var h_cov59: Dictionary = run_handoff.call({"draw_count": 59, "extra_covered_draw": true})
	_check((h_cov59["collector"] as LOAD_BENCH.LiveGateCollector).draws.size() == 59
		and not bool((h_cov59["gate"] as Dictionary)["ok"]),
		"covered draw does not count toward 60 uncovered draws (got %d reasons=%s)" % [
			(h_cov59["collector"] as LOAD_BENCH.LiveGateCollector).draws.size(),
			str((h_cov59["gate"] as Dictionary)["reasons"])])

	# 6h. Missing cover_dropped hook must FAIL.
	var h_nodrop: Dictionary = run_handoff.call({"emit_drop": false})
	_check((h_nodrop["collector"] as LOAD_BENCH.LiveGateCollector).draws.size() == 0
		and not bool((h_nodrop["gate"] as Dictionary)["ok"]),
		"missing cover_dropped hook fails gate (got %s)" % str((h_nodrop["gate"] as Dictionary)["reasons"]))

	# 6i. Exact 50 ms boundary passes; remaining gate predicates fail individually.
	var res_edge: Dictionary = base_gate.duplicate()
	res_edge["build_us"] = 50000
	res_edge["covered_ship_frame"] = 50000
	res_edge["live_reveal_worst_us"] = 50000
	res_edge["visible_worst_us"] = 50000
	var eval_edge: Dictionary = LOAD_BENCH._eval_2466_gate(res_edge)
	_check(bool(eval_edge["ok"]),
		"2466 gate accepts exact 50 ms on the build slice, covered frame, live reveal, and live draw (got %s)" % str(eval_edge["reasons"]))

	var slow_covered := base_gate.duplicate()
	slow_covered["covered_ship_frame"] = 89000
	var covered_result := LOAD_BENCH._eval_2466_gate(slow_covered)
	_check(not bool(covered_result["ok"]) and covered_result["reasons"] == ["covered ship frame 89.000 ms > 50 ms"],
		"2466 gate rejects an 89 ms covered frame on its own (got %s)" % str(covered_result["reasons"]))

	var fail_cases := [
		["slow live-layer reveal draw", {"live_reveal_worst_us": 50001}],
		["missing live-layer reveal draws", {"live_reveal_count": 0}],
		["pipe_base unset", {"pipe_base_set": false}],
		["slow CPU build slice", {"build_us": 50001}],
		["covered ship frame one microsecond over", {"covered_ship_frame": 50001}],
		["missing timed covered ship frames", {"covered_ship_frame": 0}],
		["cover check failed", {"cover_ok": false}],
		["missing warm rows", {"warm_rows": 0}],
		["missing I15_11 warm rows", {"outlier_rows": 0}],
	]
	for fc in fail_cases:
		var label: String = fc[0]
		var patch: Dictionary = fc[1]
		var case_m := base_gate.duplicate()
		for k in patch:
			case_m[k] = patch[k]
		var r: Dictionary = LOAD_BENCH._eval_2466_gate(case_m)
		_check(not bool(r["ok"]) and not (r["reasons"] as Array).is_empty(),
			"2466 gate fails on %s (got ok=%s reasons=%s)" % [label, str(r["ok"]), str(r["reasons"])])

	if fails.is_empty():
		print("PASS ship_warm_2466_check: sliced two-hex setup, room checkpoints and teardown (LODs %s), %d fast / %d full glide probes, covered and live gates, warm-up and debris"
			% [lod_summary, fast_probes, full_probes])
	quit(0 if fails.is_empty() else 1)
