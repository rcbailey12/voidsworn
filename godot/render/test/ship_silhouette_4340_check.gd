extends SceneTree
# Issue 4340 (Refs #4255): headless verification for the Godot 4.5+ stencil occluded ship
# silhouettes proxy (render/ship_silhouette.gd wired into render/ship_view.gd).
# Verifies:
#   1. exact Godot 4.7.2 stencil_mode shader compilation, single shared stencil ref,
#      render_priority ordering, and Pass 1 -> Pass 2 next_pass wiring;
#   2. warmup under the loading cover leaves late_shader_count == 0 and SKEEP.made empty
#      on first selection/targeting, and warm proxy builds cleanly;
#   3. on-demand attach/detach across selection, target, death, flee, and revive with zero
#      proxy nodes on unselected ships and full preservation of existing selection rings;
#   4. zero mutation of hull material_override, material_overlay, surface overrides,
#      surface material next_pass, or cast_shadow;
#   5. exact shared Mesh references (zero duplication), SHADOW_CASTING_SETTING_OFF,
#      GI_MODE_DISABLED, fx_* naming, and skip of interior rooms and breach cutaways;
#   6. auto-sync across damage mesh swaps (fx_breach style), sub-mesh visibility changes,
#      reduce_motion (calm), and cinematic cut-in fade;
#   7. leak-free teardown (zero orphan nodes) and clean StaticCaches.clear_all().

const GUARD := preload("res://tools/ci/check_guard.gd")
const SILHOUETTE := preload("res://render/ship_silhouette.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const LINE_STYLE := preload("res://render/line_style.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const HULL := preload("res://fx/fx_hull.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails: Array[String] = []


func _init() -> void:
	GUARD.arm(self, "ship_silhouette_4340_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		fails.append(msg)
		print("FAIL: " + msg)


func _make_box_mesh(size: Vector3, mat: Material) -> ArrayMesh:
	var bm := BoxMesh.new()
	bm.size = size
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	am.surface_set_material(0, mat)
	return am


func _build_fixture_ship(id: String) -> Dictionary:
	var sv := SHIP_VIEW.new()
	sv.name = "ship_" + id
	sv.u = {"id": id, "fac": "sunward", "cls": "Cruiser", "facing": 0}
	sv.fac = "sunward"
	sv.code = "V16_37"
	sv.L = 16.0
	sv.hull_pivot = Node3D.new()
	sv.hull_pivot.name = "hull_pivot"
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull.name = "hull"
	sv.hull_pivot.add_child(sv.hull)

	var body_base_mat := StandardMaterial3D.new()
	body_base_mat.albedo_color = Color(0.25, 0.25, 0.28)
	var body_override := StandardMaterial3D.new()
	body_override.albedo_color = Color(0.32, 0.29, 0.27)
	var body_overlay := StandardMaterial3D.new()
	body_overlay.albedo_color = Color(0.8, 0.2, 0.1, 0.35)
	var body_mesh := _make_box_mesh(Vector3(1.0, 0.28, 0.36), body_base_mat)
	var body := MeshInstance3D.new()
	body.name = "skin_0"
	body.mesh = body_mesh
	body.set_surface_override_material(0, body_override)
	body.material_overlay = body_overlay
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	sv.hull.add_child(body)

	var turret_mat := StandardMaterial3D.new()
	turret_mat.albedo_color = Color(0.4, 0.35, 0.3)
	var turret_mesh := _make_box_mesh(Vector3(0.22, 0.12, 0.16), turret_mat)
	var turret := MeshInstance3D.new()
	turret.name = "turret_bow"
	turret.mesh = turret_mesh
	turret.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	sv.hull.add_child(turret)

	var pod_mat := StandardMaterial3D.new()
	var pod_mesh := _make_box_mesh(Vector3(0.3, 0.14, 0.14), pod_mat)
	var pod := MeshInstance3D.new()
	pod.name = "engine_pod"
	pod.mesh = pod_mesh
	pod.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	sv.hull.add_child(pod)

	# Skipped nodes: interior rooms, sealed interior, and breach cutaways must never spawn proxies.
	var rooms := MeshInstance3D.new()
	rooms.name = "interior_rooms"
	rooms.mesh = _make_box_mesh(Vector3(0.4, 0.12, 0.14), StandardMaterial3D.new())
	sv.hull.add_child(rooms)

	var sealed := MeshInstance3D.new()
	sealed.name = "sealed_deck"
	sealed.mesh = _make_box_mesh(Vector3(0.3, 0.1, 0.1), StandardMaterial3D.new())
	sealed.set_meta("fx_sealed_interior", true)
	sv.hull.add_child(sealed)

	var cutaway := MeshInstance3D.new()
	cutaway.name = "fx_damage_inside"
	cutaway.mesh = _make_box_mesh(Vector3(0.2, 0.1, 0.1), StandardMaterial3D.new())
	sv.hull.add_child(cutaway)

	var marks := MeshInstance3D.new()
	marks.name = "fx_damage_marks"
	marks.mesh = _make_box_mesh(Vector3(0.2, 0.1, 0.1), StandardMaterial3D.new())
	sv.hull.add_child(marks)

	sv.meshes = [body, turret, pod, rooms, sealed, cutaway, marks]
	sv._ring()
	sv.set_marker(true)
	sv.set_process(false)
	root.add_child(sv)
	return {
		"sv": sv,
		"body": body,
		"turret": turret,
		"pod": pod,
		"rooms": rooms,
		"sealed": sealed,
		"cutaway": cutaway,
		"marks": marks,
		"body_mesh": body_mesh,
		"turret_mesh": turret_mesh,
		"pod_mesh": pod_mesh,
		"body_base_mat": body_base_mat,
		"body_override": body_override,
		"body_overlay": body_overlay,
		"turret_mat": turret_mat,
	}


func _count_proxy_nodes(node: Node) -> int:
	var count := 0
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi != null and not mi.is_queued_for_deletion() and (mi.has_meta(SILHOUETTE.PROXY_META) or String(mi.name) == String(SILHOUETTE.PROXY_NAME)):
			count += 1
	return count


func _check_shaders_and_warmup() -> void:
	HULL.reset_late()
	SKEEP.clear_static()
	var warmed := SHIP_VIEW.warm_silhouette_shaders()
	_check(warmed.size() == 2 and warmed[0] != null and warmed[1] != null,
		"warm_silhouette_shaders compiles both writer and reader shaders")
	_check(warmed[0].get_rid().is_valid() and warmed[1].get_rid().is_valid(),
		"both stencil shaders produce valid shader RIDs")

	var ref_str := str(SILHOUETTE.STENCIL_REF)
	_check(SILHOUETTE.STENCIL_REF > 0 and SILHOUETTE.STENCIL_REF <= 255,
		"shared stencil ref is a valid non-zero 8-bit value (%d)" % SILHOUETTE.STENCIL_REF)
	_check(SILHOUETTE.WRITER_SHADER.contains("stencil_mode write, compare_always, " + ref_str + ";"),
		"Pass 1 writer stamps the shared stencil ref with normal depth test")
	_check(not SILHOUETTE.WRITER_SHADER.contains("depth_test_disabled"),
		"Pass 1 writer keeps normal depth testing enabled against blockers")
	_check(SILHOUETTE.WRITER_SHADER.contains("depth_draw_never") and SILHOUETTE.WRITER_SHADER.contains("ALPHA = 0.0;"),
		"Pass 1 writer is invisible and never mutates scene depth")
	_check(SILHOUETTE.READER_SHADER.contains("stencil_mode read, write, compare_not_equal, " + ref_str + ";"),
		"Pass 2 reader compares not equal to shared stencil ref and writes stencil to block double-blending")
	_check(SILHOUETTE.READER_SHADER.contains("depth_test_disabled") and SILHOUETTE.READER_SHADER.contains("depth_draw_never"),
		"Pass 2 reader ignores depth and never writes depth")
	_check(SILHOUETTE.WRITER_SHADER.contains("shadows_disabled") and SILHOUETTE.READER_SHADER.contains("shadows_disabled"),
		"both stencil shaders disable shadows")
	_check(SILHOUETTE.WRITER_SHADER.contains("fog_disabled") and SILHOUETTE.READER_SHADER.contains("fog_disabled"),
		"both stencil shaders disable fog")

	var mats := SILHOUETTE.make_materials(SHIP_VIEW.EMBER, false, 1.0)
	_check(mats.size() == 2 and mats[0].shader == warmed[0] and mats[1].shader == warmed[1],
		"make_materials reuses the exact cached writer and reader shaders")
	_check(mats[0].render_priority == SILHOUETTE.PASS1_PRIORITY and mats[1].render_priority == SILHOUETTE.PASS2_PRIORITY
		and mats[0].render_priority < mats[1].render_priority,
		"Pass 1 render_priority (%d) strictly precedes Pass 2 (%d)" % [mats[0].render_priority, mats[1].render_priority])
	_check(mats[0].next_pass == mats[1] and mats[1].next_pass == null,
		"Pass 1 links directly to Pass 2 via next_pass on the proxy material only")

	var warm_proxy := SILHOUETTE.make_warm_proxy()
	_check(warm_proxy.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and warm_proxy.layers == STAGE_IN.BIT
		and warm_proxy.has_meta(&"pipeline_warm")
		and warm_proxy.material_override is ShaderMaterial
		and (warm_proxy.material_override as ShaderMaterial).next_pass != null,
		"make_warm_proxy builds a shadowless layer-20 pipeline_warm proxy carrying both passes")
	warm_proxy.free()

	# Start late-shader tracking after warmup and prove selection causes zero late shaders.
	HULL.start_late_watch()
	SKEEP.watch = true
	SKEEP.made.clear()


func _check_hull_untouched(fix: Dictionary, phase: String) -> void:
	var body: MeshInstance3D = fix["body"]
	var turret: MeshInstance3D = fix["turret"]
	var pod: MeshInstance3D = fix["pod"]
	_check(body.material_override == null, phase + ": body material_override stays null")
	_check(body.material_overlay == fix["body_overlay"], phase + ": body material_overlay is untouched")
	_check(body.get_surface_override_material(0) == fix["body_override"], phase + ": body surface override is untouched")
	_check(fix["body_override"].next_pass == null and fix["body_base_mat"].next_pass == null,
		phase + ": body material next_pass is untouched")
	_check(turret.material_override == null and turret.material_overlay == null and fix["turret_mat"].next_pass == null,
		phase + ": turret materials and next_pass are untouched")
	_check(body.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		and turret.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		and pod.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON,
		phase + ": live hull shadow casting stays ON")


func _run() -> void:
	_check_shaders_and_warmup()

	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var fix_a := _build_fixture_ship("a")
	var fix_b := _build_fixture_ship("b")
	var sv_a: SHIP_VIEW = fix_a["sv"]
	var sv_b: SHIP_VIEW = fix_b["sv"]

	# 1. Unselected ships create zero proxies.
	_check(not sv_a.has_silhouette() and _count_proxy_nodes(sv_a) == 0,
		"unselected ship A starts with zero silhouette proxies")
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"unselected ship B starts with zero silhouette proxies")

	# 2. Selecting ship A attaches proxies only to the 3 eligible exterior hull meshes.
	var ring_mat_before := sv_a.ring.material_override
	sv_a.set_selected(true, SHIP_VIEW.EMBER)
	_check(sv_a.has_silhouette() and sv_a.silhouette_proxy().proxy_count() == 3 and _count_proxy_nodes(sv_a) == 3,
		"selecting ship A attaches proxies only to 3 exterior hull meshes (skipping interior rooms and breach cutaways)")
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"unselected ship B still has zero proxies while ship A is selected")
	_check(sv_a.ring.visible and sv_a.ring.material_override == ring_mat_before,
		"existing selection ring and its material are preserved intact")
	_check(HULL.late_shader_count() == 0 and SKEEP.made.is_empty(),
		"attaching silhouette proxy after warmup triggers zero late shaders (late=%d, made=%d)" % [
			HULL.late_shader_count(), SKEEP.made.size()])

	# Verify shared mesh identity, shadowless setting, GI off, layers, fx_* naming, and zero hull mutation.
	var eligible: Array[MeshInstance3D] = [fix_a["body"], fix_a["turret"], fix_a["pod"]]
	var proxies := sv_a.silhouette_proxy().proxies()
	_check(proxies.size() == 3, "silhouette reports 3 live proxy instances")
	for p in proxies:
		var src := p.get_parent() as MeshInstance3D
		_check(src in eligible, "proxy parent is one of the 3 eligible exterior hull meshes")
		_check(is_same(p.mesh, src.mesh) and p.mesh.get_rid() == src.mesh.get_rid(),
			"proxy shares exact Mesh resource with hull (zero mesh duplication)")
		_check(p.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"proxy is shadowless (SHADOW_CASTING_SETTING_OFF)")
		_check(p.gi_mode == GeometryInstance3D.GI_MODE_DISABLED,
			"proxy disables GI contribution")
		_check(p.layers == 1 and p.transform == Transform3D.IDENTITY,
			"proxy uses layer 1 and identity local transform under its hull mesh")
		_check(String(p.name).begins_with("fx_"), "proxy node uses fx_ prefix so hull/fx walks ignore it")
		_check(p.material_overlay == null and p.material_override == sv_a.silhouette_proxy().pass1_material(),
			"proxy uses Pass 1 material_override with null material_overlay")
	_check_hull_untouched(fix_a, "selected")

	# 3. Verify reduce_motion (calm) and cinematic cut-in alpha fade.
	var p2 := sv_a.silhouette_proxy().pass2_material()
	_check(is_equal_approx(float(p2.get_shader_parameter("pulse_amp")), SILHOUETTE.PULSE_AMP),
		"normal motion enables subtle restrained pulse_amp")
	sv_a.calm = true
	_check(is_equal_approx(float(p2.get_shader_parameter("pulse_amp")), 0.0),
		"reduce_motion (calm=true) disables silhouette pulse immediately")
	sv_a.calm = false
	_check(is_equal_approx(float(p2.get_shader_parameter("pulse_amp")), SILHOUETTE.PULSE_AMP),
		"clearing calm restores restrained pulse_amp")

	sv_a.set_cut_overlay_alpha(0.0)
	_check(is_equal_approx(float(p2.get_shader_parameter("fade")), 0.0)
		and proxies.all(func(p: MeshInstance3D) -> bool: return not p.visible),
		"cut_overlay_alpha=0 hides silhouette proxies cleanly")
	sv_a.set_cut_overlay_alpha(1.0)
	_check(is_equal_approx(float(p2.get_shader_parameter("fade")), 1.0)
		and proxies.all(func(p: MeshInstance3D) -> bool: return p.visible),
		"restoring cut_overlay_alpha=1 shows silhouette proxies cleanly")

	# 4. Damage mesh swap (fx_breach style) and visibility sync.
	var damaged_body_mesh := _make_box_mesh(Vector3(0.95, 0.25, 0.34), fix_a["body_base_mat"])
	(fix_a["body"] as MeshInstance3D).mesh = damaged_body_mesh
	(fix_a["pod"] as MeshInstance3D).visible = false
	sv_a._step_motion(0.016)
	var body_proxy: MeshInstance3D = (fix_a["body"] as MeshInstance3D).get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	var pod_proxy: MeshInstance3D = (fix_a["pod"] as MeshInstance3D).get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	_check(body_proxy != null and is_same(body_proxy.mesh, damaged_body_mesh),
		"damage mesh swap syncs proxy.mesh to the new shared cut ArrayMesh automatically")
	_check(pod_proxy != null and not pod_proxy.visible,
		"hiding a hull sub-mesh hides its silhouette proxy")
	(fix_a["pod"] as MeshInstance3D).visible = true
	sv_a.sync_silhouette()
	_check(pod_proxy.visible, "restoring sub-mesh visibility restores its silhouette proxy")
	_check_hull_untouched(fix_a, "after damage swap")

	# 5. Target tint priority and selection switch from A to B.
	var target_col := LINE_STYLE.col("target")
	sv_a.set_targeted(true, target_col)
	var got_target_tint: Vector3 = p2.get_shader_parameter("tint")
	_check(got_target_tint.is_equal_approx(Vector3(target_col.r, target_col.g, target_col.b)),
		"targeted state applies target palette tint")
	sv_a.set_targeted(false)
	var got_sel_tint: Vector3 = p2.get_shader_parameter("tint")
	_check(got_sel_tint.is_equal_approx(Vector3(SHIP_VIEW.EMBER.r, SHIP_VIEW.EMBER.g, SHIP_VIEW.EMBER.b)),
		"untargeting a selected ship restores selection ember tint")

	sv_a.set_selected(false)
	sv_b.set_selected(true, LINE_STYLE.col("select_enemy"))
	_check(not sv_a.has_silhouette() and _count_proxy_nodes(sv_a) == 0,
		"deselecting ship A detaches and frees all its proxies immediately")
	_check(sv_b.has_silhouette() and sv_b.silhouette_proxy().proxy_count() == 3 and _count_proxy_nodes(sv_b) == 3,
		"selecting ship B attaches 3 proxies cleanly")
	_check_hull_untouched(fix_a, "after deselect")

	# 6. Targeted-only ship (unselected) attaches and detaches cleanly.
	sv_a.set_targeted(true, target_col)
	_check(sv_a.has_silhouette() and _count_proxy_nodes(sv_a) == 3,
		"targeting an unselected ship attaches silhouette proxies")
	sv_a.set_targeted(false)
	_check(not sv_a.has_silhouette() and _count_proxy_nodes(sv_a) == 0,
		"clearing target on unselected ship detaches silhouette proxies")

	# 7. Death, flee, dead-select guard, and revive cycle.
	sv_b.die(true)
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"die(true) detaches and frees all silhouette proxies immediately")
	sv_b.set_selected(true, SHIP_VIEW.EMBER)
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"selecting a dead ship never creates silhouette proxies")
	sv_b.revive()
	sv_b.set_selected(true, SHIP_VIEW.EMBER)
	_check(sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 3,
		"reviving and re-selecting ship B attaches silhouette proxies cleanly")
	sv_b.flee()
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"flee() detaches and frees all silhouette proxies immediately")

	# 8. Warm helper on ShipView and live-selected tree teardown.
	var sv_warm := sv_a.prepare_silhouette_warm()
	_check(sv_warm != null and is_same(sv_warm.mesh, damaged_body_mesh)
		and sv_warm.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"ShipView.prepare_silhouette_warm reuses an eligible hull mesh without shadows")
	sv_warm.free()

	sv_a.set_selected(true, SHIP_VIEW.EMBER)
	_check(sv_a.has_silhouette() and _count_proxy_nodes(sv_a) == 3, "ship A active before tree exit")
	sv_a.queue_free()
	sv_b.queue_free()
	await process_frame
	await process_frame

	_check(HULL.late_shader_count() == 0 and SKEEP.made.is_empty(),
		"entire lifecycle incurred zero late shaders (late=%d, made=%d)" % [
			HULL.late_shader_count(), SKEEP.made.size()])

	SKEEP.watch = false
	HULL.reset_late()
	StaticCaches.clear_all()
	_check(SKEEP.kept_codes().is_empty(), "StaticCaches.clear_all releases all cached stencil shaders")

	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after <= orphans_before,
		"zero orphan nodes leaked (before=%d, after=%d)" % [orphans_before, orphans_after])

	if fails.is_empty():
		print("PASS: ship_silhouette_4340_check (stencil compile, warmup, attach/detach, zero hull mutation, damage sync, teardown)")
		quit(0)
	else:
		print("FAIL: %d failure(s) in ship_silhouette_4340_check" % fails.size())
		quit(1)
