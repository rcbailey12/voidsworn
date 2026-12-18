extends SceneTree
## Replays the Corsair seed 7 battle with the torpedo timing tags and no image readbacks.
## With --blink-frame-report, measures a single Glasswright Blink after the normal battle load.
## With --require-round-4-split, checks the r4_x05 window and the V16_37 split plus its next frame (issue 2319).
## Run through the kill_frame_1829 or round_2_compile_1843 PC job on the Board's GPU queue.


class TimedBattle extends "res://scenes/battle/battle.gd":
	const FRAME_BUDGET_MS := 1000.0 / 60.0
	const CONTROL_HITCH_MS := 100.0   # Allow variation around the original 150 to 190 ms, not a small frame-budget miss.
	const ROUND_4_SALVO := "r4_x05"
	const ROUND_4_LIMIT_MS := 50.0
	const SHADOW_MODES := ["off", "on", "double_sided", "shadows_only"]
	const TRANSPARENCY_MODES := ["disabled", "alpha", "alpha_scissor", "alpha_hash", "alpha_depth_prepass"]
	const PIPE_INFO := {
		"canvas": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS,
		"mesh": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
		"surface": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE,
		"draw": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
		"specialization": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION,
	}
	const VERDICT_FAILED := 3   # Valid trace, failed acceptance. The launcher records the miss and keeps measuring.

	var _last_frame := 0
	var _last_pipes := {}
	var _last_battle_usec := 0
	var _last_bot_usec := 0
	var _last_bot_rules_usec := 0
	var _in_bot_step := false
	var _last_tag := ""
	var _events: Array[Dictionary] = []
	var _spikes: Array[Dictionary] = []
	var _round_2_compile_frames: Array[Dictionary] = []
	var _round_2_frames := 0
	var _round_4_split_frames: Array[Dictionary] = []
	var _round_4_salvo_compiles: Array[Dictionary] = []
	var _after_round_4_split := false
	var _draw_round := 0
	var _headless := false
	var _r4_vis := {}   # instance ID -> is_visible_in_tree() at the preceding draw
	var _r4_tracking := false
	var _r4_drew_split := false
	var _r4_draws_done := false
	var _r4_draw := {}
	var _last_battle_end := 0
	var _known_stage := {}
	var _tag_max := {}
	var _blink_active := false
	var _blink_frames := 0
	var _blink_echo_frames := 0
	var _blink_echo_drawn := false
	var _blink_compiles: Array[Dictionary] = []

	func _ready() -> void:
		external = "--blink-frame-report" in OS.get_cmdline_user_args()
		super._ready()
		_headless = DisplayServer.get_name() == "headless"
		if not _headless:
			RenderingServer.frame_pre_draw.connect(_mark_draw_round)
			if not external:
				RenderingServer.frame_post_draw.connect(_finish_draw)
		if external:
			_run_blink.call_deferred()
			return
		# The salvo logger is enabled after _ready reads its capture options, so
		# the original torpedo windows run with the screenshot directory empty.
		args["torp-shots"] = true
		args["torp-ft"] = true

	func _mark_draw_round() -> void:
		_draw_round = int(V.get("round", 0))
		if not external:
			_capture_round_4_draw()
			return
		_blink_echo_drawn = false
		if _blink_active:
			var echo: Node3D = gfx.get_node_or_null("fx_warp_echo")
			if echo != null:
				for part in echo.get_children():
					var mesh := part as MeshInstance3D
					if mesh != null and mesh.mesh is ArrayMesh and mesh.is_visible_in_tree() \
							and (mesh.layers & cam.cull_mask) != 0 and cam.is_position_in_frustum(mesh.global_position):
						_blink_echo_drawn = true
						break


	func _capture_round_4_draw() -> void:
		if _r4_draws_done or warming or gfx == null:
			return
		var ship = gfx.ship("x04")
		if not _r4_drew_split and (ship == null or not ship.dead or ship.hull.code != "V16_37"
				or ship.get_meta("death_cause", "") != "blast"):
			_r4_tracking = false
			_r4_vis.clear()
			return
		var start := Time.get_ticks_usec()
		var split: bool = not _r4_drew_split and ship.has_meta("death_hidden")
		var wanted := split or _r4_drew_split
		var snapshot := {}
		var added: Array[Dictionary] = []
		_collect_visuals(self, snapshot, added, wanted)
		if not is_ancestor_of(gfx):
			_collect_visuals(gfx, snapshot, added, wanted)
		if wanted:
			var end := Time.get_ticks_usec()
			_r4_draw = {"draw_frame": Engine.get_process_frames() - int(_headless), "new_visuals": added,
				"visual_baseline": _r4_tracking, "visual_snapshot_usec": end - start,
				"after_battle_before_draw_usec": start - _last_battle_end if not _headless else null}
			if not _headless:
				_r4_draw["pre_draw_tick"] = end
		_r4_vis = snapshot
		_r4_tracking = true
		_r4_draws_done = _r4_drew_split
		_r4_drew_split = split

	func _finish_draw() -> void:
		if not _r4_draw.has("pre_draw_tick"):
			return
		var end := Time.get_ticks_usec()
		_r4_draw["pre_to_post_draw_usec"] = end - int(_r4_draw["pre_draw_tick"])
		_r4_draw["post_draw_tick"] = end

	func _collect_visuals(parent: Node, snapshot: Dictionary, added: Array[Dictionary], describe: bool) -> void:
		for child in parent.get_children(true):
			var visual := child as VisualInstance3D
			if visual != null:
				var id := visual.get_instance_id()
				var shown := visual.is_visible_in_tree()
				snapshot[id] = shown
				if describe and (not _r4_vis.has(id) or (shown and not _r4_vis[id])):
					added.append(_visual_row(visual, "added" if not _r4_vis.has(id) else "shown"))
			_collect_visuals(child, snapshot, added, describe)

	func _visual_row(visual: VisualInstance3D, change: String) -> Dictionary:
		var row := {"change": change, "path": str(visual.get_path()),
			"class": visual.get_class(), "visible_in_tree": visual.is_visible_in_tree(), "layers": visual.layers}
		var parents: Array[String] = []
		var node := visual.get_parent()
		while node != null:
			parents.push_front("%s (%s)" % [node.name, node.get_class()])
			if not row.has("scene") and not node.scene_file_path.is_empty():
				row["scene"] = node.scene_file_path
			node = node.get_parent()
		row["parent_chain"] = parents
		row["mesh"] = null
		row["transparency"] = null
		row["shadow_mode"] = null
		row["materials"] = []
		if visual is GeometryInstance3D:
			row["transparency"] = visual.transparency
			row["shadow_mode"] = SHADOW_MODES[visual.cast_shadow]
			row["material_override"] = _material_row(visual.material_override)
			row["material_overlay"] = _material_row(visual.material_overlay)
		if visual is MeshInstance3D:
			row["mesh"] = _mesh_row(visual.mesh, visual.material_override, visual)
			if visual.has_meta("pic_key"):
				row["picture_key"] = visual.get_meta("pic_key")
		elif visual is MultiMeshInstance3D and visual.multimesh != null:
			row["mesh"] = _mesh_row(visual.multimesh.mesh, visual.material_override)
		elif visual is GPUParticles3D:
			row["process_material"] = _material_row(visual.process_material)
			var passes: Array = []
			for i in visual.draw_passes:
				passes.append(_mesh_row(visual.get_draw_pass_mesh(i), visual.material_override))
			row["draw_passes"] = passes
		elif visual is CPUParticles3D:
			row["process_material"] = {"shader": "built-in (CPU particles)"}
			row["mesh"] = _mesh_row(visual.mesh, visual.material_override)
		elif visual is SpriteBase3D:
			row["materials"] = [{"shader": "built-in (sprite)",
				"alpha_cut": visual.alpha_cut, "transparent": visual.transparent, "shaded": visual.shaded}]
		elif visual is Light3D:
			row["shadow_mode"] = "enabled" if visual.shadow_enabled else "disabled"
			row["light_cull_mask"] = visual.light_cull_mask
			row["shadow_caster_mask"] = visual.shadow_caster_mask
			row["volumetric_fog_energy"] = visual.light_volumetric_fog_energy
			if visual is OmniLight3D:
				row["range"] = visual.omni_range
		elif visual is Decal:
			row["materials"] = [{"shader": "built-in (decal)", "albedo_mix": visual.albedo_mix}]
		elif visual is FogVolume:
			row["materials"] = [_material_row(visual.material)]
		return row

	func _mesh_row(mesh: Mesh, override: Material, instance: MeshInstance3D = null) -> Variant:
		if mesh == null:
			return null
		var surfaces: Array[Dictionary] = []
		for i in mesh.get_surface_count():
			var material := override
			if material == null:
				material = instance.get_active_material(i) if instance != null else mesh.surface_get_material(i)
			var surface := {"material": _material_row(material)}
			if mesh is ArrayMesh:
				surface["format"] = mesh.surface_get_format(i)
				surface["primitive"] = mesh.surface_get_primitive_type(i)
			surfaces.append(surface)
		return {"class": mesh.get_class(), "path": mesh.resource_path, "name": mesh.resource_name, "surfaces": surfaces}

	func _material_row(material: Material) -> Dictionary:
		if material == null:
			return {"shader": "built-in (default)", "transparency": "none"}
		var passes: Array[Dictionary] = []
		while material != null:
			var pass_row := {"class": material.get_class(), "path": material.resource_path,
				"name": material.resource_name, "render_priority": material.render_priority, "shader": "built-in"}
			if material is ShaderMaterial and material.shader != null:
				var shader: Shader = material.shader
				pass_row["shader"] = shader.resource_path if not shader.resource_path.is_empty() else "generated"
				pass_row["shader_name"] = shader.resource_name
				pass_row["shader_hash"] = str(shader.code.hash())
				pass_row["render_modes"] = Array(shader.code.split("\n")).filter(
					func(line: String) -> bool: return line.strip_edges().begins_with("render_mode "))
				pass_row["transparency"] = "shader-defined (ALPHA referenced)" if shader.code.contains("ALPHA") else "none in shader"
			elif material is BaseMaterial3D:
				pass_row["transparency"] = TRANSPARENCY_MODES[material.transparency]
				pass_row["billboard_mode"] = material.billboard_mode
				pass_row["cull_mode"] = material.cull_mode
			passes.append(pass_row)
			material = material.next_pass
		var first := passes.pop_front() as Dictionary
		if not passes.is_empty():
			first["next_passes"] = passes
		return first

	func _run_blink() -> void:
		var a := API.new()
		if a.load_rules() != "":
			_blink_failed("could not load rules")
			return
		# No bot, deployment screen or other attacks: measure the first Blink on a live Sliver.
		a.new_battle_scenario({"seed": 7, "sector": 1, "admiral": "aelith", "fac_player": "glasswrights",
			"fleet": ["i_wisp"], "fac": "hullbreakers", "enemies": ["c_raider"],
			"obj": "ambush", "shape": "open", "dep": "ambush", "kind": "battle", "map": "open"})
		begin_with(a)
		var deadline := Time.get_ticks_msec() + 180000
		while warming or busy or not batches.is_empty() or a.phase != "player":
			if Time.get_ticks_msec() >= deadline or not errors.is_empty():
				_blink_failed("did not reach the player's turn")
				return
			await get_tree().process_frame
		var id := ""
		for u in V.get("units", []):
			if u["side"] == "player" and u["fac"] == "glasswrights" and a.unit(str(u["id"])).get("ab") == "blink":
				id = str(u["id"])
				break
		var view: ShipView = views.get(id)
		if view == null or view.hull_res.is_empty() or gfx == null:
			_blink_failed("missing imported Glasswright hull or effects")
			return
		var targets: Array = a.ui_info(id).get("ability", {}).get("hexes", [])
		if targets.is_empty():
			_blink_failed("no legal Blink destination")
			return
		var hex: Dictionary = targets[0]
		var dst: Vector3 = board.hex_world(int(hex["q"]), int(hex["r"]))
		cam.t = view.visual_position()
		cam.snap()
		for i in 6:
			await get_tree().process_frame
		_blink_active = true
		if not _cmd(func() -> bool: return a.ability(id, {"hex": hex})):
			_blink_failed("rules refused the legal Blink")
			return
		deadline = Time.get_ticks_msec() + 10000
		while busy and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		for i in 3:
			await get_tree().process_frame
		_blink_active = false
		if busy or not errors.is_empty() or not view.position.is_equal_approx(dst) or _blink_echo_frames == 0:
			_blink_failed("Blink did not finish with a visible imported echo")
			return
		var renderer := RenderingServer.get_current_rendering_method()
		if DisplayServer.get_name() == "headless" or renderer != "forward_plus":
			_blink_failed("measurement needs windowed Forward+")
			return
		var out := FileAccess.open(str(args["blink-frame-report"]), FileAccess.WRITE)
		if out == null:
			_blink_failed("could not open the report")
			return
		out.store_string(JSON.stringify({"hull": view.code, "hull_resource": view.hull_res,
			"adapter": RenderingServer.get_video_adapter_name(), "renderer": renderer,
			"blink_frames": _blink_frames, "imported_echo_frames": _blink_echo_frames,
			"blink_compile_frames": _blink_compiles}, "  ") + "\n")
		out.close()
		print("KILL_FRAME blink_frames=%d imported_echo_frames=%d compile_frames=%d" % [
			_blink_frames, _blink_echo_frames, _blink_compiles.size()])
		_quit()


	func _blink_failed(reason: String) -> void:
		_blink_active = false
		push_error("KILL_FRAME Blink: " + reason)
		_quit(1)

	func _process(dt: float) -> void:
		var stamp := Time.get_ticks_usec()
		if _headless and not external:
			_mark_draw_round()   # Dummy renderer has no draw signals. Sample the preceding process instead.
		if warming or gfx == null or not gfx.has_method("prof_take"):
			_last_frame = 0
		else:
			var profile: Dictionary = gfx.prof_take()
			var pipes := {}
			var changes := {}
			for kind in PIPE_INFO:
				pipes[kind] = RenderingServer.get_rendering_info(PIPE_INFO[kind])
				changes[kind] = int(pipes[kind]) - int(_last_pipes.get(kind, 0))
			if _last_frame > 0:
				_sample(stamp, dt, profile, changes)
			_last_frame = stamp
			_last_pipes = pipes
		_r4_draw = {}
		_last_bot_usec = 0
		_last_bot_rules_usec = 0
		var battle_start := Time.get_ticks_usec()
		super._process(dt)
		_last_battle_end = Time.get_ticks_usec()
		_last_battle_usec = _last_battle_end - battle_start

	func _bot_step() -> void:
		var started := Time.get_ticks_usec()
		_in_bot_step = true
		super._bot_step()
		_in_bot_step = false
		_last_bot_usec = Time.get_ticks_usec() - started

	func _cmd(action: Callable) -> bool:
		if not _in_bot_step:
			return super._cmd(action)
		return super._cmd(func():
			var started := Time.get_ticks_usec()
			var ok = action.call()
			_last_bot_rules_usec += Time.get_ticks_usec() - started
			return ok)

	func _sample(stamp: int, dt: float, profile: Dictionary, pipe_changes: Dictionary) -> void:
		var wall_ms := float(stamp - _last_frame) / 1000.0
		var pipes := int(pipe_changes["draw"]) + int(pipe_changes["specialization"])
		if args.has("blink-frame-report"):
			if _blink_active:
				_blink_frames += 1
				if _blink_echo_drawn:
					_blink_echo_frames += 1
				if pipes > 0:
					_blink_compiles.append({"frame": Engine.get_process_frames(), "wall_ms": wall_ms,
						"draw_and_specialization_pipelines": pipes, "imported_echo_in_view": _blink_echo_drawn})
			return
		var round_no := int(V.get("round", 0))
		# The sample reads the previous draw. The rules view can advance between that draw and this process step.
		var drawn_round := _draw_round if _draw_round > 0 else round_no
		var round_2_compile := drawn_round == 2 and pipes > 0
		if drawn_round == 2:
			_round_2_frames += 1
		var tag := str(torp_ft.get("tag", ""))
		var frame_tag := tag if tag != "" else _last_tag
		_last_tag = tag
		if frame_tag != "":
			_tag_max[frame_tag] = maxf(wall_ms, float(_tag_max.get(frame_tag, 0.0)))
		var events: Array[Dictionary] = []
		var round_4_split := false
		for ship in gfx.ships.values():
			if not ship.dead:
				_known_stage.erase(ship.id)
				continue
			var stage := "split" if ship.has_meta("death_hidden") else "kill"
			if _known_stage.get(ship.id) == stage:
				continue
			_known_stage[ship.id] = stage
			events.append({"ship": ship.id, "hull": ship.hull.code, "stage": stage,
				"cause": ship.get_meta("death_cause", ""), "cut_built": ship.get_meta("cut_job", {}).get("built", false)})
			if stage == "split" and ship.id == "x04" and ship.hull.code == "V16_37" \
					and ship.get_meta("death_cause", "") == "blast":
				round_4_split = true
				events.back()["wreck_pieces"] = gfx.wreck_pieces(ship.id)
		# The control trace can lose the tag or reach round 5 before the split. Follow the death itself.
		var round_4_split_window := round_4_split or _after_round_4_split
		_after_round_4_split = round_4_split
		var round_4_salvo_compile := frame_tag == ROUND_4_SALVO and pipes > 0
		if wall_ms < FRAME_BUDGET_MS and events.is_empty() and not round_2_compile \
				and not round_4_split_window and not round_4_salvo_compile:
			return
		var row := {"frame": Engine.get_process_frames(), "round": round_no, "draw_round": drawn_round, "salvo": frame_tag,
			"wall_ms": wall_ms, "process_delta_ms": dt * 1000.0, "draw_and_specialization_pipelines": pipes,
			"battle_process_usec": _last_battle_usec, "bot_step_usec": _last_bot_usec, "bot_rules_usec": _last_bot_rules_usec,
			"engine_process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			"engine_physics_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			"fx_usec": profile, "deaths": events}
		if not events.is_empty():
			_events.append(row)
		if wall_ms >= FRAME_BUDGET_MS:
			_spikes.append(row)
		if round_2_compile:
			_round_2_compile_frames.append(row)
		if round_4_split_window:
			row["pipeline_compilations"] = pipe_changes
			row["msaa_3d"] = get_viewport().msaa_3d
			row["taa"] = get_viewport().use_taa
			if _r4_draw.has("post_draw_tick"):
				_r4_draw["after_draw_before_process_usec"] = stamp - int(_r4_draw["post_draw_tick"])
			_r4_draw.erase("post_draw_tick")
			_r4_draw.erase("pre_draw_tick")
			row.merge(_r4_draw)
			_round_4_split_frames.append(row)
		if round_4_salvo_compile:
			_round_4_salvo_compiles.append(row)

	func _has_round_2_hitch() -> bool:
		return _round_2_compile_frames.any(func(row: Dictionary) -> bool: return row["wall_ms"] >= CONTROL_HITCH_MS)

	func _round_4_verdict() -> String:
		if not _tag_max.has(ROUND_4_SALVO) or _round_4_split_frames.size() != 2:
			return "missing r4_x05 or the V16_37 split and its next frame"
		if _tag_max[ROUND_4_SALVO] > ROUND_4_LIMIT_MS \
				or _round_4_split_frames.any(func(row: Dictionary) -> bool: return row["wall_ms"] > ROUND_4_LIMIT_MS):
			return "r4_x05 or the V16_37 split window exceeded %.0f ms" % ROUND_4_LIMIT_MS
		if not _round_4_salvo_compiles.is_empty() \
				or _round_4_split_frames.any(func(row: Dictionary) -> bool: return row["draw_and_specialization_pipelines"] > 0):
			return "pipelines compiled during r4_x05 or the V16_37 split window"
		return ""

	func _quit_report() -> void:
		var output := FileAccess.open(str(args.get("kill-frame-report", "")), FileAccess.WRITE)
		var x09 := _tag_max.keys().any(func(tag: String) -> bool: return tag.ends_with("_x09"))
		if output == null or result.is_empty() or _events.is_empty() or _tag_max.is_empty() or _round_2_frames == 0 or not errors.is_empty():
			push_error("KILL_FRAME incomplete replay, missing timings or deaths, or battle errors")
			_quit(1)
			return
		var report := {"adapter": RenderingServer.get_video_adapter_name(),
			"renderer": RenderingServer.get_current_rendering_method(), "godot": Engine.get_version_info().string,
			"resolution": DisplayServer.window_get_size(), "vsync": DisplayServer.window_get_vsync_mode(),
			"fps_cap": Engine.max_fps, "x09_present": x09, "max_ms_by_salvo": _tag_max, "death_frames": _events,
			"frames_over_16_7_ms": _spikes, "round_2_frames": _round_2_frames,
			"round_2_compile_frames": _round_2_compile_frames, "control_hitch_threshold_ms": CONTROL_HITCH_MS,
			"round_4_split_frames": _round_4_split_frames, "round_4_salvo_compile_frames": _round_4_salvo_compiles,
			"late_shaders": gfx.late_shader_names()}
		output.store_string(JSON.stringify(report, "  ") + "\n")
		output.close()
		for frame in _round_4_split_frames:
			for visual in frame.get("new_visuals", []):
				print("KILL_FRAME_NEW ", JSON.stringify({"frame": frame["frame"],
					"draw_frame": frame["draw_frame"], "visual": visual}))
		print("KILL_FRAME deaths=%d long_frames=%d" % [_events.size(), _spikes.size()])
		print("KILL_FRAME round_2_frames=%d compile_frames=%d" % [_round_2_frames, _round_2_compile_frames.size()])
		var expect_hitch := args.has("require-round-2-hitch")
		var expect_no_compiles := args.has("require-no-round-2-compiles")
		var expect_round_4 := args.has("require-round-4-split")
		if expect_hitch or expect_no_compiles:
			if DisplayServer.get_name() == "headless" or report["renderer"] != "forward_plus":
				push_error("KILL_FRAME round 2 check needs a windowed Forward+ replay")
				_quit(1)
				return
		if expect_round_4:
			if DisplayServer.get_name() == "headless" or report["renderer"] != "forward_plus":
				push_error("KILL_FRAME round 4 check needs a windowed Forward+ replay")
				_quit(1)
				return
			print("KILL_FRAME round_4_salvo_max_ms=%.3f split_frames=%d salvo_compile_frames=%d" % [
				float(_tag_max.get(ROUND_4_SALVO, 0.0)), _round_4_split_frames.size(), _round_4_salvo_compiles.size()])
		var verdict_miss := ""
		if expect_hitch and not _has_round_2_hitch():
			verdict_miss = "control did not reproduce a round 2 compile hitch of at least %.0f ms" % CONTROL_HITCH_MS
		elif expect_no_compiles and not _round_2_compile_frames.is_empty():
			verdict_miss = "candidate compiled pipelines in round 2 after the load cover"
		elif expect_round_4:
			verdict_miss = _round_4_verdict()
		if not verdict_miss.is_empty():
			print("KILL_FRAME VERDICT_FAILED ", verdict_miss)
			_quit(VERDICT_FAILED)
			return
		super._quit_report()


func _initialize() -> void:
	_start.call_deferred()


func _start() -> void:
	var battle := TimedBattle.new()
	battle.name = "Battle"
	root.add_child(battle)
