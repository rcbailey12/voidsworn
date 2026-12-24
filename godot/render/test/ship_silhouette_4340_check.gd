extends SceneTree
# Issue 4340 (Refs #4255): headless verification for the Godot 4.5+ stencil occluded ship
# silhouettes proxy (render/ship_silhouette.gd wired into render/ship_view.gd and battle.gd).
# Verifies:
#   1. exact Godot 4.7.2 stencil_mode shader compilation, single shared stencil ref,
#      cull_disabled Pass 1 writer, depth_test_disabled Pass 2 reader, render_priority
#      ordering, Pass 1 -> Pass 2 next_pass, and Pass 1 writer-only interior material;
#   2. shader bank registration in build_assets.gd collect_production_shaders() and
#      shader_bank_manifest.txt (render:ship_silhouette_writer, render:ship_silhouette_reader);
#   3. production battle warmup handoff: real Battle._make_views_sliced() submits shadowless
#      silhouette warm proxies (exterior Pass 1+2 and interior writer-only) to stage.warm_meshes()
#      with valid StageIn.warm_keys_for() entries and zero post-warmup leaks;
#   4. production battle.gd set_targeted() caller across enemy hover, hover-out, pin, target,
#      target switch, volley aim on/off, enemy death, and encounter reset;
#   5. wounded ship breach interiors (interior_rooms, fx_sealed_interior, fx_damage/fx_damage_inside)
#      stamp Pass 1 writer-only without Pass 2 reader (preventing breach self-tint), while
#      fx_damage_marks stays skipped and damage mesh swaps / hit rebuilds auto-sync, two rebuilds in
#      one frame included (issue 4402: the retired wound gives up its name);
#   6. zero mutation of hull material_override, material_overlay, surface overrides,
#      surface material next_pass, or cast_shadow; exact shared Mesh identity;
#   7. freed hull part resilience (no script errors on freed entries in sv.meshes),
#      NOTIFICATION_PREDELETE cleanup, _exit_tree -> _enter_tree restoration, zero orphans,
#      and clean StaticCaches.clear_all().

const GUARD := preload("res://tools/ci/check_guard.gd")
const SILHOUETTE := preload("res://render/ship_silhouette.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const LINE_STYLE := preload("res://render/line_style.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const MANIFEST_PATH := "res://render/test/shader_bank_manifest.txt"

var fails: Array[String] = []


class ErrorSpy extends Logger:
	var errors: Array[String] = []
	var lock := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_notify: bool, type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING:
			return
		var msg := rationale if not rationale.is_empty() else code
		if msg.begins_with("placeholder hull:"):
			return
		lock.lock()
		errors.append(msg)
		lock.unlock()


class WarmSpyStage extends STAGE_IN:
	var sil_calls := 0
	var sil_ext_nodes := 0
	var sil_writer_only_nodes := 0
	var sil_keys := 0
	var sil_unsupported := 0
	var sil_node_refs: Array = []

	func warm_meshes(host: Node3D, nodes: Array, label: String, keep_going := Callable(), lit := false,
			step_frame := Callable(), key_light: DirectionalLight3D = null, root_node: Node3D = null) -> bool:
		var sil_nodes: Array = []
		for raw in nodes:
			if is_instance_valid(raw) and raw is MeshInstance3D and (raw as MeshInstance3D).has_meta(SILHOUETTE.PROXY_META):
				var mi := raw as MeshInstance3D
				sil_nodes.append(mi)
				sil_node_refs.append(mi)
				var mat := mi.material_override as ShaderMaterial
				if mat != null and mat.next_pass != null:
					sil_ext_nodes += 1
				elif mat != null:
					sil_writer_only_nodes += 1
		if not sil_nodes.is_empty():
			sil_calls += 1
			var info := STAGE_IN.warm_keys_for(sil_nodes, lit, root_node)
			sil_keys += (info["keys"] as Array).size()
			sil_unsupported += int(info["unsupported"])
		return await super.warm_meshes(host, nodes, label, keep_going, lit, step_frame, key_light, root_node)


class TargetBattleFixture extends BATTLE:
	func _ready() -> void:
		set_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)


# What BREACH.clear_nodes reads of a wounded ship (fx_ship.gd owns the same two lists).
class WoundHost extends RefCounted:
	var _hole_nodes: Array = []
	var _hole_lights: Array = []


var _err_spy: ErrorSpy = null


func _init() -> void:
	GUARD.arm(self, "ship_silhouette_4340_check", 120.0)
	_err_spy = ErrorSpy.new()
	OS.add_logger(_err_spy)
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


func _build_fixture_ship(id: String, add_to_root := true) -> Dictionary:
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

	# Opaque interior meshes: stamp Pass 1 stencil writer-only so visible wounds never self-tint.
	var rooms := MeshInstance3D.new()
	rooms.name = "interior_rooms"
	rooms.mesh = _make_box_mesh(Vector3(0.4, 0.12, 0.14), StandardMaterial3D.new())
	rooms.visible = false
	sv.hull.add_child(rooms)

	var sealed := MeshInstance3D.new()
	sealed.name = "sealed_deck"
	sealed.mesh = _make_box_mesh(Vector3(0.3, 0.1, 0.1), StandardMaterial3D.new())
	sealed.set_meta("fx_sealed_interior", true)
	sealed.visible = false
	sv.hull.add_child(sealed)

	# Breach damage root under body (exact fx_ship.gd _attach layout): fx_damage_inside gets
	# writer-only stencil stamp; fx_damage_marks stays completely skipped.
	var dmg_root := Node3D.new()
	dmg_root.name = "fx_damage"
	body.add_child(dmg_root)

	var marks := MeshInstance3D.new()
	marks.name = "fx_damage_marks"
	marks.mesh = _make_box_mesh(Vector3(0.2, 0.1, 0.1), StandardMaterial3D.new())
	dmg_root.add_child(marks)

	sv.meshes = [body, turret, pod, rooms, sealed]
	sv._ring()
	sv.set_marker(true)
	sv.set_process(false)
	if add_to_root:
		root.add_child(sv)
	return {
		"sv": sv,
		"body": body,
		"turret": turret,
		"pod": pod,
		"rooms": rooms,
		"sealed": sealed,
		"dmg_root": dmg_root,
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


func _check_shaders_bank_and_warmup() -> void:
	# 1. Verify shader bank registration in build_assets.gd and shader_bank_manifest.txt.
	var bank: Dictionary = BUILD_ASSETS.collect_production_shaders()
	_check(str(bank.get(SILHOUETTE.WRITER_SHADER, "")) == "render:ship_silhouette_writer",
		"collect_production_shaders registers render:ship_silhouette_writer")
	_check(str(bank.get(SILHOUETTE.READER_SHADER, "")) == "render:ship_silhouette_reader",
		"collect_production_shaders registers render:ship_silhouette_reader")

	var manifest_labels: Array[String] = []
	for line in FileAccess.get_file_as_string(MANIFEST_PATH).split("\n"):
		var t := line.strip_edges()
		if not t.is_empty() and not t.begins_with("#"):
			manifest_labels.append(t)
	_check("render:ship_silhouette_writer" in manifest_labels and "render:ship_silhouette_reader" in manifest_labels,
		"shader_bank_manifest.txt lists both render:ship_silhouette_writer and render:ship_silhouette_reader")

	# 2. Verify Godot 4.7.2 stencil_mode compilation and material setup.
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
	_check(SILHOUETTE.WRITER_SHADER.contains("cull_disabled"),
		"Pass 1 writer uses cull_disabled so two-sided hull faces and breach interiors stamp stencil")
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
	_check(mats.size() == 3 and mats[0].shader == warmed[0] and mats[1].shader == warmed[1] and mats[2].shader == warmed[0],
		"make_materials reuses exact cached shaders for pass1, pass2, and writer_only")
	_check(mats[0].render_priority == SILHOUETTE.PASS1_PRIORITY and mats[1].render_priority == SILHOUETTE.PASS2_PRIORITY
		and mats[2].render_priority == SILHOUETTE.PASS1_PRIORITY and mats[0].render_priority < mats[1].render_priority,
		"Pass 1 render_priority (%d) strictly precedes Pass 2 (%d)" % [mats[0].render_priority, mats[1].render_priority])
	_check(mats[0].next_pass == mats[1] and mats[1].next_pass == null and mats[2].next_pass == null,
		"Pass 1 exterior links to Pass 2 via next_pass; writer_only has null next_pass")

	var warm_proxy := SILHOUETTE.make_warm_proxy(null, false)
	var warm_writer := SILHOUETTE.make_warm_proxy(null, true)
	_check(warm_proxy.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and warm_proxy.layers == STAGE_IN.BIT
		and warm_proxy.has_meta(&"pipeline_warm")
		and warm_proxy.material_override is ShaderMaterial
		and (warm_proxy.material_override as ShaderMaterial).next_pass != null,
		"make_warm_proxy(false) builds a shadowless layer-20 pipeline_warm proxy carrying Pass 1+2")
	_check(warm_writer.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and warm_writer.layers == STAGE_IN.BIT
		and warm_writer.material_override is ShaderMaterial
		and (warm_writer.material_override as ShaderMaterial).next_pass == null,
		"make_warm_proxy(true) builds a shadowless layer-20 writer-only proxy with null next_pass")
	warm_proxy.free()
	warm_writer.free()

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


func _check_grouped_interior_and_warmup_gaps() -> void:
	# A. Grouped interior child (fx_ship.gd _group_interior_rooms): differently named mesh
	#    reparented under Node3D("interior_rooms") must be writer-only in both warmup and live sync.
	var sv_grp := SHIP_VIEW.new()
	sv_grp.name = "ship_grouped_interior"
	sv_grp.u = {"id": "grp", "fac": "sunward", "cls": "Cruiser", "facing": 0}
	sv_grp.fac = "sunward"
	sv_grp.code = "V15_37"
	sv_grp.hull_pivot = Node3D.new()
	sv_grp.hull_pivot.name = "hull_pivot"
	sv_grp.add_child(sv_grp.hull_pivot)
	sv_grp.hull = Node3D.new()
	sv_grp.hull.name = "hull"
	sv_grp.hull_pivot.add_child(sv_grp.hull)

	var ext_arr := BoxMesh.new().get_mesh_arrays()
	var ext_compressed := ArrayMesh.new()
	ext_compressed.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ext_arr, [], {}, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	var ext_mi := MeshInstance3D.new()
	ext_mi.name = "V15_37_hull"
	ext_mi.mesh = ext_compressed
	sv_grp.hull.add_child(ext_mi)

	var room_group := Node3D.new()
	room_group.name = "interior_rooms"
	room_group.set_meta("interior_rooms", true)
	sv_grp.hull.add_child(room_group)

	var liner_compressed := ArrayMesh.new()
	liner_compressed.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ext_arr, [], {}, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	var liner_mi := MeshInstance3D.new()
	liner_mi.name = "V15_37_inside_skin"
	liner_mi.mesh = liner_compressed
	room_group.add_child(liner_mi)

	sv_grp.meshes = [ext_mi, liner_mi]
	sv_grp._ring()
	sv_grp.set_process(false)
	root.add_child(sv_grp)

	_check(not SILHOUETTE.is_exterior_mesh(liner_mi) and SILHOUETTE.is_interior_writer_mesh(liner_mi),
		"grouped child V15_37_inside_skin under interior_rooms is classified as interior writer-only")

	# Warmup check: liner_mi gets writer-only (next_pass == null) AND uncompressed plain writer
	# stand-in is STILL emitted even though liner_compressed is compressed (Opus R2 B1 Gap A).
	var grp_warm := sv_grp.prepare_silhouette_warm_nodes()
	var saw_liner_writer := false
	var saw_liner_reader := false
	var saw_uncompressed_writer := false
	for w in grp_warm:
		var mat := w.material_override as ShaderMaterial
		var has_reader := mat != null and mat.next_pass != null
		if is_same(w.mesh, liner_compressed):
			if has_reader:
				saw_liner_reader = true
			else:
				saw_liner_writer = true
		if not has_reader and w.mesh is ArrayMesh and (w.mesh as ArrayMesh).get_surface_count() > 0:
			var wfmt := (w.mesh as ArrayMesh).surface_get_format(0)
			if (wfmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) == 0:
				saw_uncompressed_writer = true
	var grp_info := STAGE_IN.warm_keys_for(grp_warm, true, sv_grp)
	_check(saw_liner_writer and not saw_liner_reader,
		"warmup classifies grouped V15_37_inside_skin as writer-only with null next_pass")
	_check(saw_uncompressed_writer and int(grp_info["unsupported"]) == 0,
		"compressed-interior hull still warms uncompressed plain writer stand-in for fx_damage_inside (unsupported=%d)" % int(grp_info["unsupported"]))
	SHIP_VIEW.release_silhouette_warm_nodes(grp_warm)

	# Live sync check: grouped child under interior_rooms gets writer_only_material (null next_pass).
	sv_grp.set_selected(true, SHIP_VIEW.EMBER)
	var sil_grp := sv_grp.silhouette_proxy()
	var liner_proxy: MeshInstance3D = liner_mi.get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	var ext_proxy: MeshInstance3D = ext_mi.get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	_check(sil_grp != null and sil_grp.exterior_proxy_count() == 1 and sil_grp.interior_writer_count() == 1,
		"live sync gives 1 exterior proxy and 1 interior writer-only proxy for grouped interior ship")
	_check(liner_proxy != null and liner_proxy.material_override == sil_grp.writer_only_material()
		and (liner_proxy.material_override as ShaderMaterial).next_pass == null,
		"live sync attaches writer-only proxy (next_pass == null) to grouped V15_37_inside_skin")
	_check(ext_proxy != null and ext_proxy.material_override == sil_grp.pass1_material()
		and (ext_proxy.material_override as ShaderMaterial).next_pass == sil_grp.pass2_material(),
		"live sync keeps Pass 1+2 reader proxy on exterior V15_37_hull")
	sv_grp.set_selected(false)
	sv_grp.queue_free()

	# B. Custom vertex channel surface (Opus R2 B1 Gap B, e.g. B21_11): StageIn._triangle_supported
	#    is false on raw_fmt, so prepare_silhouette_warm_nodes must emit a reduced-format triangle
	#    proxy with unsupported == 0 for both Pass 1+2 exterior warmup and uncompressed writer stand-in.
	var sv_custom := SHIP_VIEW.new()
	sv_custom.name = "ship_custom_channels"
	sv_custom.u = {"id": "b21", "fac": "chorus", "cls": "Cruiser", "facing": 0}
	sv_custom.fac = "chorus"
	sv_custom.code = "B21_11"
	sv_custom.hull_pivot = Node3D.new()
	sv_custom.hull_pivot.name = "hull_pivot"
	sv_custom.add_child(sv_custom.hull_pivot)
	sv_custom.hull = Node3D.new()
	sv_custom.hull.name = "hull"
	sv_custom.hull_pivot.add_child(sv_custom.hull)

	var custom_arrays := []
	custom_arrays.resize(Mesh.ARRAY_MAX)
	custom_arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(0, 1, 0), Vector3.RIGHT])
	custom_arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	custom_arrays[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1])
	custom_arrays[Mesh.ARRAY_CUSTOM0] = PackedFloat32Array([0.1, 0.2, 0.3, 0.4, 0.1, 0.2, 0.3, 0.4, 0.1, 0.2, 0.3, 0.4])
	var custom_mesh := ArrayMesh.new()
	custom_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES, custom_arrays, [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	)
	var raw_custom_fmt := custom_mesh.surface_get_format(0)
	_check(not STAGE_IN._triangle_supported(raw_custom_fmt),
		"custom-channel fixture reproduces StageIn._triangle_supported(fmt) == false (fmt=%x)" % raw_custom_fmt)

	var custom_mi := MeshInstance3D.new()
	custom_mi.name = "B21_11_body"
	custom_mi.mesh = custom_mesh
	sv_custom.hull.add_child(custom_mi)
	sv_custom.meshes = [custom_mi]
	sv_custom._ring()
	sv_custom.set_process(false)
	root.add_child(sv_custom)

	var custom_warm := sv_custom.prepare_silhouette_warm_nodes()
	var custom_info := STAGE_IN.warm_keys_for(custom_warm, true, sv_custom)
	var saw_custom_ext_supported := false
	for w in custom_warm:
		var mat := w.material_override as ShaderMaterial
		if mat != null and mat.next_pass != null and w.mesh is ArrayMesh and (w.mesh as ArrayMesh).get_surface_count() > 0:
			var wf := (w.mesh as ArrayMesh).surface_get_format(0)
			if STAGE_IN._triangle_supported(wf) and (wf & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) == (raw_custom_fmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES):
				saw_custom_ext_supported = true
	_check(saw_custom_ext_supported and int(custom_info["unsupported"]) == 0 and (custom_info["keys"] as Array).size() >= 2,
		"custom-channel exterior hull emits compatible reduced-format warmup proxy with unsupported=0 (keys=%d, unsupported=%d)" % [
			(custom_info["keys"] as Array).size(), int(custom_info["unsupported"])])
	SHIP_VIEW.release_silhouette_warm_nodes(custom_warm)
	sv_custom.queue_free()
	await process_frame
	await process_frame


func _check_skinned_and_blend_shape_sync() -> void:
	# Opus R3 B1: rigged aiming turrets (B21_11, I15_11, I16_11) and animated iris blend shapes
	# must mirror skin, Skeleton3D binding, and live blend-shape weights onto their proxies.
	var sv_rig := SHIP_VIEW.new()
	sv_rig.name = "ship_skinned_rig"
	sv_rig.u = {"id": "rig", "fac": "glasswrights", "cls": "Cruiser", "facing": 0}
	sv_rig.fac = "glasswrights"
	sv_rig.code = "I15_11"
	sv_rig.hull_pivot = Node3D.new()
	sv_rig.hull_pivot.name = "hull_pivot"
	sv_rig.add_child(sv_rig.hull_pivot)
	sv_rig.hull = Node3D.new()
	sv_rig.hull.name = "hull"
	sv_rig.hull_pivot.add_child(sv_rig.hull)

	var skel := Skeleton3D.new()
	skel.name = "turret_rig"
	var bone_idx := skel.add_bone("turret_yaw")
	skel.set_bone_rest(bone_idx, Transform3D.IDENTITY)
	skel.set_bone_pose_rotation(bone_idx, Quaternion(Vector3.UP, 0.75))
	sv_rig.hull.add_child(skel)

	var skin := Skin.new()
	skin.add_named_bind("turret_yaw", Transform3D.IDENTITY)

	var skinned_arrays := []
	skinned_arrays.resize(Mesh.ARRAY_MAX)
	skinned_arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(0, 1, 0), Vector3.RIGHT])
	skinned_arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	skinned_arrays[Mesh.ARRAY_BONES] = PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	skinned_arrays[Mesh.ARRAY_WEIGHTS] = PackedFloat32Array([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
	var skinned_mesh := ArrayMesh.new()
	skinned_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, skinned_arrays)

	var turret_mi := MeshInstance3D.new()
	turret_mi.name = "rigged_turret"
	turret_mi.mesh = skinned_mesh
	turret_mi.skin = skin
	skel.add_child(turret_mi)
	turret_mi.skeleton = NodePath("..")

	# Blend-shape iris mesh with 1 blend shape target.
	var bs_base := []
	bs_base.resize(Mesh.ARRAY_MAX)
	bs_base[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(0, 1, 0), Vector3.RIGHT])
	bs_base[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	var bs_delta := []
	bs_delta.resize(Mesh.ARRAY_MAX)
	bs_delta[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0, 0, 0.2), Vector3(0, 1.2, 0.2), Vector3(1.2, 0, 0.2)])
	bs_delta[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	var bs_mesh := ArrayMesh.new()
	bs_mesh.add_blend_shape("iris_open")
	bs_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bs_base, [bs_delta])

	var iris_mi := MeshInstance3D.new()
	iris_mi.name = "iris_blades"
	iris_mi.mesh = bs_mesh
	iris_mi.set_blend_shape_value(0, 0.35)
	sv_rig.hull.add_child(iris_mi)

	sv_rig.meshes = [turret_mi, iris_mi]
	sv_rig._ring()
	sv_rig.set_process(false)
	root.add_child(sv_rig)

	sv_rig.set_selected(true, SHIP_VIEW.EMBER)
	var turret_proxy: MeshInstance3D = turret_mi.get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	var iris_proxy: MeshInstance3D = iris_mi.get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	_check(turret_proxy != null and turret_proxy.skin == skin,
		"skinned turret proxy shares exact Skin resource with source")
	_check(turret_proxy != null and turret_proxy.get_node_or_null(turret_proxy.skeleton) == skel,
		"skinned turret proxy skeleton path resolves to the exact same Skeleton3D node")
	_check(turret_proxy != null and turret_proxy.get_skin_reference() != null
		and turret_mi.get_skin_reference() != null
		and turret_proxy.get_skin_reference().get_skeleton() == turret_mi.get_skin_reference().get_skeleton(),
		"skinned turret proxy holds a live SkinReference bound to the exact same Skeleton3D RID")
	_check(iris_proxy != null and iris_proxy.skeleton == NodePath(""),
		"unskinned iris proxy leaves skeleton empty rather than binding to non-Skeleton3D parent")
	_check(iris_proxy != null and is_equal_approx(iris_proxy.get_blend_shape_value(0), 0.35),
		"blend-shape proxy copies initial blend-shape weight on spawn (got %.3f)" % (
			iris_proxy.get_blend_shape_value(0) if iris_proxy != null else -1.0))

	# Live animation update: change blend shape weight and step sync.
	iris_mi.set_blend_shape_value(0, 0.85)
	sv_rig._step_motion(0.016)
	_check(iris_proxy != null and is_equal_approx(iris_proxy.get_blend_shape_value(0), 0.85),
		"blend-shape proxy tracks live blend-shape weight updates in sync (got %.3f)" % (
			iris_proxy.get_blend_shape_value(0) if iris_proxy != null else -1.0))

	sv_rig.set_selected(false)
	sv_rig.queue_free()
	await process_frame
	await process_frame


func _check_production_battle_warmup() -> void:
	var api := API.new()
	var err := api.load_rules()
	_check(err.is_empty(), "production warmup: load_rules succeeds (%s)" % err)
	if not err.is_empty():
		return
	api.new_battle_scenario("s1", 101)
	var b := BATTLE.new()
	b.external = true
	b.args = {"sliced-load": true, "bot": true, "seed": 101}
	var spy := WarmSpyStage.new()
	b.stage = spy
	root.add_child(b)
	b._begin(api)
	var deadline := Time.get_ticks_msec() + 30000
	while b.warming and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(not b.warming, "production warmup: sliced battle load completed under cover")
	_check(spy.sil_calls >= 1, "production warmup: stage.warm_meshes received silhouette warm calls (%d)" % spy.sil_calls)
	_check(spy.sil_ext_nodes >= 1 and spy.sil_writer_only_nodes >= 1,
		"production warmup: submitted both exterior Pass 1+2 (%d) and writer-only (%d) warm proxies" % [
			spy.sil_ext_nodes, spy.sil_writer_only_nodes])
	_check(spy.sil_keys >= 2 and spy.sil_unsupported == 0,
		"production warmup: StageIn.warm_keys_for accepted all silhouette warm proxies (keys=%d, unsupported=%d)" % [
			spy.sil_keys, spy.sil_unsupported])
	var leaked_warm := 0
	for raw in spy.sil_node_refs:
		if is_instance_valid(raw):
			leaked_warm += 1
	_check(leaked_warm == 0, "production warmup: every temporary silhouette warm proxy was freed after warm_meshes (%d left)" % leaked_warm)
	b.stop_build()
	b.queue_free()
	await process_frame
	await process_frame


func _check_production_battle_targeting() -> void:
	var b := TargetBattleFixture.new()
	var api := API.new()
	api.phase = "player"
	b.api = api
	b.warming = false
	b.busy = false
	b.ended = false
	b.quitting = false
	b.retiring = false
	root.add_child(b)

	var p_fix := _build_fixture_ship("player_0", false)
	var e1_fix := _build_fixture_ship("enemy_1", false)
	var e2_fix := _build_fixture_ship("enemy_2", false)
	var sv_p: SHIP_VIEW = p_fix["sv"]
	var sv_e1: SHIP_VIEW = e1_fix["sv"]
	var sv_e2: SHIP_VIEW = e2_fix["sv"]
	b.add_child(sv_p)
	b.add_child(sv_e1)
	b.add_child(sv_e2)

	b.views = {"p0": sv_p, "e1": sv_e1, "e2": sv_e2}
	b.VU = {
		"p0": {"id": "p0", "side": "player", "dead": false},
		"e1": {"id": "e1", "side": "enemy", "dead": false},
		"e2": {"id": "e2", "side": "enemy", "dead": false},
	}
	b.sel = "p0"
	sv_p.set_selected(true, SHIP_VIEW.EMBER)
	b._sync_target_silhouette()
	_check(sv_p.has_silhouette() and not sv_e1.is_targeted() and not sv_e2.is_targeted(),
		"battle target wiring: starts with selected player silhouette only")

	# Hovering an enemy attaches target silhouette; hovering a player does not target the player.
	b._hover_uid = "p0"
	b._sync_target_silhouette()
	_check(not sv_p.is_targeted() and not sv_e1.is_targeted(),
		"battle target wiring: hovering friendly ship does not mark it targeted")

	b._hover_uid = "e1"
	b._sync_target_silhouette()
	_check(sv_e1.is_targeted() and sv_e1.has_silhouette() and not sv_e2.is_targeted(),
		"battle target wiring: hovering enemy e1 attaches target silhouette")

	# Explicit target takes priority over hover and switches cleanly.
	b.target = "e2"
	b._sync_target_silhouette()
	_check(not sv_e1.is_targeted() and not sv_e1.has_silhouette() and sv_e2.is_targeted() and sv_e2.has_silhouette(),
		"battle target wiring: active target e2 switches silhouette off e1 onto e2")

	# Clearing target falls back to pinned/hovered enemy, then hover-out clears completely.
	b.target = ""
	b._pinned_uid = "e1"
	b._sync_target_silhouette()
	_check(sv_e1.is_targeted() and not sv_e2.is_targeted(),
		"battle target wiring: pinned enemy e1 receives target silhouette")

	b._pinned_uid = ""
	b._clear_board_hover()
	_check(not sv_e1.is_targeted() and not sv_e1.has_silhouette() and not sv_e2.is_targeted(),
		"battle target wiring: _clear_board_hover detaches target silhouette cleanly")

	# Volley aim on/off drives target silhouette during combat playback.
	var land := {"id": "volley_1"}
	b._aim_on("p0", "e2", land)
	_check(sv_e2.is_targeted() and sv_e2.has_silhouette(),
		"battle target wiring: _aim_on attaches target silhouette to volley target e2")
	b._aim_off(land)
	_check(not sv_e2.is_targeted() and not sv_e2.has_silhouette(),
		"battle target wiring: _aim_off detaches target silhouette after volley finishes")

	# Death clears target silhouette immediately.
	b.target = "e1"
	b._sync_target_silhouette()
	_check(sv_e1.is_targeted() and sv_e1.has_silhouette(), "battle target wiring: e1 targeted before death")
	sv_e1.die(true)
	b.VU["e1"]["dead"] = true
	b._sync_target_silhouette()
	_check(not sv_e1.is_targeted() and not sv_e1.has_silhouette() and b._target_sil_uid == "",
		"battle target wiring: enemy death clears target silhouette and battle tracking id")

	# Encounter cleanup clears active target state.
	b.target = "e2"
	b._sync_target_silhouette()
	_check(sv_e2.is_targeted(), "battle target wiring: e2 targeted before clear")
	b._clear_target_silhouette()
	_check(not sv_e2.is_targeted() and not sv_e2.has_silhouette() and b._target_sil_uid == "",
		"battle target wiring: _clear_target_silhouette resets target silhouette cleanly")

	b.queue_free()
	await process_frame
	await process_frame


func _run() -> void:
	_check_shaders_bank_and_warmup()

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

	# 2. Selecting intact ship A attaches 3 exterior proxies (Pass 1+2) + 2 writer-only interior
	#    proxies (hidden while intact) and skips fx_damage_marks.
	var ring_mat_before := sv_a.ring.material_override
	sv_a.set_selected(true, SHIP_VIEW.EMBER)
	var sil_a := sv_a.silhouette_proxy()
	_check(sv_a.has_silhouette() and sil_a.exterior_proxy_count() == 3 and sil_a.interior_writer_count() == 2
		and sil_a.proxy_count() == 5 and _count_proxy_nodes(sv_a) == 5,
		"selecting ship A attaches 3 exterior Pass 1+2 proxies + 2 interior writer-only proxies (skipping fx_damage_marks)")
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"unselected ship B still has zero proxies while ship A is selected")
	_check(sv_a.ring.visible and sv_a.ring.material_override == ring_mat_before,
		"existing selection ring and its material are preserved intact")
	_check(HULL.late_shader_count() == 0 and SKEEP.made.is_empty(),
		"attaching silhouette proxy after warmup triggers zero late shaders (late=%d, made=%d)" % [
			HULL.late_shader_count(), SKEEP.made.size()])

	var exterior: Array[MeshInstance3D] = [fix_a["body"], fix_a["turret"], fix_a["pod"]]
	var interior: Array[MeshInstance3D] = [fix_a["rooms"], fix_a["sealed"]]
	for p in sil_a.proxies():
		var src := p.get_parent() as MeshInstance3D
		_check(src in exterior or src in interior, "proxy parent is an exterior hull or interior writer mesh")
		_check(is_same(p.mesh, src.mesh) and p.mesh.get_rid() == src.mesh.get_rid(),
			"proxy shares exact Mesh resource with source (zero mesh duplication)")
		_check(p.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"proxy is shadowless (SHADOW_CASTING_SETTING_OFF)")
		_check(p.gi_mode == GeometryInstance3D.GI_MODE_DISABLED,
			"proxy disables GI contribution")
		_check(p.layers == 1 and p.transform == Transform3D.IDENTITY,
			"proxy uses layer 1 and identity local transform under its source mesh")
		_check(String(p.name).begins_with("fx_"), "proxy node uses fx_ prefix so hull/fx walks ignore it")
		if src in exterior:
			_check(p.material_overlay == null and p.material_override == sil_a.pass1_material()
				and (p.material_override as ShaderMaterial).next_pass == sil_a.pass2_material(),
				"exterior proxy uses Pass 1 writer + Pass 2 reader next_pass")
		else:
			_check(p.material_overlay == null and p.material_override == sil_a.writer_only_material()
				and (p.material_override as ShaderMaterial).next_pass == null and not p.visible,
				"intact hidden interior mesh gets hidden Pass 1 writer-only proxy (no Pass 2 reader)")
	_check((fix_a["marks"] as MeshInstance3D).get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME)) == null,
		"fx_damage_marks stays skipped with zero silhouette proxy")
	_check_hull_untouched(fix_a, "selected")

	# 3. Wounded ship breach interior test: opening rooms + spawning fx_damage_inside attaches
	#    visible writer-only stencil stamps so wounds never self-tint, and updates on rebuild.
	(fix_a["rooms"] as MeshInstance3D).visible = true
	(fix_a["sealed"] as MeshInstance3D).visible = true
	var dmg_inside_1 := MeshInstance3D.new()
	dmg_inside_1.name = "fx_damage_inside"
	var inside_mesh_1 := _make_box_mesh(Vector3(0.25, 0.12, 0.14), StandardMaterial3D.new())
	dmg_inside_1.mesh = inside_mesh_1
	(fix_a["dmg_root"] as Node3D).add_child(dmg_inside_1)
	sv_a._step_motion(0.016)
	var rooms_proxy: MeshInstance3D = (fix_a["rooms"] as MeshInstance3D).get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	var sealed_proxy: MeshInstance3D = (fix_a["sealed"] as MeshInstance3D).get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	var inside_proxy_1: MeshInstance3D = dmg_inside_1.get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	_check(sil_a.interior_writer_count() == 3 and sil_a.exterior_proxy_count() == 3,
		"wounded ship stamps 3 interior writer-only meshes (rooms, sealed, fx_damage_inside) alongside 3 exterior proxies")
	_check(rooms_proxy != null and rooms_proxy.visible and sealed_proxy != null and sealed_proxy.visible,
		"visible wounded interior rooms activate their Pass 1 writer-only proxies")
	_check(inside_proxy_1 != null and inside_proxy_1.visible and is_same(inside_proxy_1.mesh, inside_mesh_1)
		and inside_proxy_1.material_override == sil_a.writer_only_material()
		and (inside_proxy_1.material_override as ShaderMaterial).next_pass == null,
		"fx_damage_inside receives a visible Pass 1 writer-only proxy with shared mesh and null next_pass")

	# Simulate a second hit rebuilding fx_damage_inside (free old node, add fresh node).
	dmg_inside_1.get_parent().remove_child(dmg_inside_1)
	dmg_inside_1.free()
	var dmg_inside_2 := MeshInstance3D.new()
	dmg_inside_2.name = "fx_damage_inside"
	var inside_mesh_2 := _make_box_mesh(Vector3(0.32, 0.14, 0.16), StandardMaterial3D.new())
	dmg_inside_2.mesh = inside_mesh_2
	(fix_a["dmg_root"] as Node3D).add_child(dmg_inside_2)
	sv_a._step_motion(0.016)
	var inside_proxy_2: MeshInstance3D = dmg_inside_2.get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
	_check(inside_proxy_2 != null and is_same(inside_proxy_2.mesh, inside_mesh_2) and sil_a.interior_writer_count() == 3,
		"rebuilt fx_damage_inside cleanly replaces old writer-only proxy with zero stale entries")

	# Issue 4402 (note_030, I8_37): two rebuilds through the real BREACH.clear_nodes with no frame between. It only queues
	# the old wound's free, so that node is still a child when BREACH.apply adds the next one. If it keeps its name, Godot
	# renames the new wound, the exact-name lookup misses it, and the red target tint paints over the open breach.
	var dmg_root := fix_a["dmg_root"] as Node3D
	var wounded := WoundHost.new()
	wounded._hole_nodes = [dmg_inside_2]
	for rebuild in 2:
		var retired: MeshInstance3D = wounded._hole_nodes[0]
		BREACH.clear_nodes(wounded)
		var fresh := MeshInstance3D.new()
		fresh.name = "fx_damage_inside"
		fresh.mesh = _make_box_mesh(Vector3(0.3, 0.12, 0.15), StandardMaterial3D.new())
		dmg_root.add_child(fresh)
		wounded._hole_nodes.append(fresh)
		sv_a._step_motion(0.016)
		_check(is_instance_valid(retired) and retired.is_queued_for_deletion() and retired.get_parent() == dmg_root,
			"rebuild %d ran with the retired wound still in the tree (no frame between)" % (rebuild + 1))
		_check(fresh.name == &"fx_damage_inside" and dmg_root.get_node_or_null("fx_damage_inside") == fresh,
			"rebuild %d keeps the exact name fx_damage_inside (got %s)" % [rebuild + 1, fresh.name])
		var fresh_proxy: MeshInstance3D = fresh.get_node_or_null(NodePath(SILHOUETTE.PROXY_NAME))
		_check(fresh_proxy != null and fresh_proxy.visible and is_same(fresh_proxy.mesh, fresh.mesh)
			and fresh_proxy.material_override == sil_a.writer_only_material() and sil_a.interior_writer_count() == 3,
			"rebuild %d gives the new wound its Pass 1 writer-only proxy (%d interior writers)" % [
				rebuild + 1, sil_a.interior_writer_count()])

	# 4. Verify reduce_motion (calm) and cinematic cut-in alpha fade.
	var p2 := sil_a.pass2_material()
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
		and sil_a.proxies().all(func(p: MeshInstance3D) -> bool: return not p.visible),
		"cut_overlay_alpha=0 hides silhouette proxies cleanly")
	sv_a.set_cut_overlay_alpha(1.0)
	_check(is_equal_approx(float(p2.get_shader_parameter("fade")), 1.0)
		and sil_a.proxies().all(func(p: MeshInstance3D) -> bool: return p.visible),
		"restoring cut_overlay_alpha=1 shows silhouette proxies cleanly")

	# 5. Damage mesh swap (fx_breach style) and visibility sync.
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

	# 6. Freed hull part resilience (Opus P2 #5 & gemini-code-assist high): freeing a part inside
	#    sv.meshes while selected must never emit script errors on sync/count/visible/detach.
	var expendable := MeshInstance3D.new()
	expendable.name = "expendable_fin"
	expendable.mesh = _make_box_mesh(Vector3(0.15, 0.1, 0.1), StandardMaterial3D.new())
	sv_a.hull.add_child(expendable)
	sv_a.meshes.append(expendable)
	sv_a.sync_silhouette()
	_check(sil_a.exterior_proxy_count() == 4, "newly added exterior mesh receives a silhouette proxy")
	expendable.get_parent().remove_child(expendable)
	expendable.free()
	sv_a._step_motion(0.016)
	_check(sil_a.exterior_proxy_count() == 3 and sil_a.proxies().size() == 6,
		"freed entry inside sv.meshes is pruned cleanly without errors (ext=%d, total=%d)" % [
			sil_a.exterior_proxy_count(), sil_a.proxies().size()])
	sv_a.set_cut_overlay_alpha(0.5)
	sv_a.set_cut_overlay_alpha(1.0)
	sv_a.meshes.pop_back()

	# 7. Target tint priority, selection switch, and _exit_tree -> _enter_tree re-attach.
	var target_col := LINE_STYLE.col("target")
	sv_a.set_targeted(true, target_col)
	var got_target_tint: Vector3 = p2.get_shader_parameter("tint")
	_check(got_target_tint.is_equal_approx(Vector3(target_col.r, target_col.g, target_col.b)),
		"targeted state applies target palette tint")
	sv_a.set_targeted(false)
	var got_sel_tint: Vector3 = p2.get_shader_parameter("tint")
	_check(got_sel_tint.is_equal_approx(Vector3(SHIP_VIEW.EMBER.r, SHIP_VIEW.EMBER.g, SHIP_VIEW.EMBER.b)),
		"untargeting a selected ship restores selection ember tint")

	# Reparenting / re-entering tree restores silhouette when selection is still active.
	root.remove_child(sv_a)
	_check(not sv_a.has_silhouette(), "_exit_tree detaches silhouette cleanly")
	root.add_child(sv_a)
	_check(sv_a.has_silhouette() and sv_a.silhouette_proxy().exterior_proxy_count() == 3,
		"_enter_tree restores silhouette when ship re-enters tree while selected")

	sv_a.set_selected(false)
	sv_b.set_selected(true, LINE_STYLE.col("select_enemy"))
	_check(not sv_a.has_silhouette() and _count_proxy_nodes(sv_a) == 0,
		"deselecting ship A detaches and frees all its proxies immediately")
	_check(sv_b.has_silhouette() and sv_b.silhouette_proxy().exterior_proxy_count() == 3,
		"selecting ship B attaches 3 exterior proxies cleanly")
	_check_hull_untouched(fix_a, "after deselect")

	# 8. Death, flee, dead-select guard, revive, and NOTIFICATION_PREDELETE leak guard.
	sv_b.die(true)
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"die(true) detaches and frees all silhouette proxies immediately")
	sv_b.set_selected(true, SHIP_VIEW.EMBER)
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"selecting a dead ship never creates silhouette proxies")
	sv_b.revive()
	sv_b.set_selected(true, SHIP_VIEW.EMBER)
	_check(sv_b.has_silhouette() and sv_b.silhouette_proxy().exterior_proxy_count() == 3,
		"reviving and re-selecting ship B attaches silhouette proxies cleanly")
	sv_b.flee()
	_check(not sv_b.has_silhouette() and _count_proxy_nodes(sv_b) == 0,
		"flee() detaches and frees all silhouette proxies immediately")

	var gc_sil := SILHOUETTE.new()
	gc_sil.attach(sv_a.meshes, SHIP_VIEW.EMBER, true, 1.0, true, sv_a)
	_check(_count_proxy_nodes(sv_a) > 0, "standalone silhouette attaches proxies before GC test")
	gc_sil = null
	_check(_count_proxy_nodes(sv_a) == 0,
		"NOTIFICATION_PREDELETE cleans up proxies automatically when silhouette is GC'd without detach()")

	# 9. ShipView warm node builder & live-selected tree teardown.
	var sv_warm_nodes := sv_a.prepare_silhouette_warm_nodes()
	_check(sv_warm_nodes.size() >= 2,
		"prepare_silhouette_warm_nodes builds deduplicated exterior + writer-only warm proxies (%d)" % sv_warm_nodes.size())
	SHIP_VIEW.release_silhouette_warm_nodes(sv_warm_nodes)

	sv_a.set_selected(true, SHIP_VIEW.EMBER)
	sv_a.queue_free()
	sv_b.queue_free()
	await process_frame
	await process_frame

	_check(HULL.late_shader_count() == 0 and SKEEP.made.is_empty(),
		"silhouette lifecycle incurred zero late shaders (late=%d, made=%d)" % [
			HULL.late_shader_count(), SKEEP.made.size()])

	# Pause late_watch while instantiating a fresh Battle for warmup integration tests
	# (Battle._ready builds FX pools before fx.warmup runs).
	SKEEP.watch = false
	HULL.pause_late_watch()

	# 9b. Grouped interior_rooms children + compressed-interior & custom-channel warmup gaps (R2 blockers).
	await _check_grouped_interior_and_warmup_gaps()

	# 9c. Skinned aiming turret (skin + Skeleton3D) and live blend-shape sync (Opus R3 B1).
	await _check_skinned_and_blend_shape_sync()

	# 10. Production battle warmup and battle.gd set_targeted() integration checks.
	await _check_production_battle_warmup()
	await _check_production_battle_targeting()

	HULL.reset_late()
	StaticCaches.clear_all()
	_check(SKEEP.kept_codes().is_empty(), "StaticCaches.clear_all releases all cached stencil shaders")

	_err_spy.lock.lock()
	var logged_errors := _err_spy.errors.duplicate()
	_err_spy.lock.unlock()
	_check(logged_errors.is_empty(), "zero engine/script errors during entire check (%s)" % [str(logged_errors)])

	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after <= orphans_before,
		"zero orphan nodes leaked (before=%d, after=%d)" % [orphans_before, orphans_after])

	if fails.is_empty():
		print("PASS: ship_silhouette_4340_check (stencil compile, bank and manifest, battle warmup, battle targeting, wounded breach writer-only, freed-part safe, teardown)")
		quit(0)
	else:
		print("FAIL: %d failure(s) in ship_silhouette_4340_check" % fails.size())
		quit(1)
