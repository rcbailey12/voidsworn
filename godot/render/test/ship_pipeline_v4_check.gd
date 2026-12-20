extends SceneTree
const GUARD := preload("res://tools/ci/check_guard.gd")
# Issue 4108 (Wave 5D): Offline-Baked Ship Pipeline V4 verification.
# Proves in one self-contained headless run (zero writes to repo or user://):
#   1. Full V4 build (build_assets.gd --ships-only): bakes LOOK.hull() + canonical detail_fit +
#      imported room split into gen/ships/<code>.scn, writes gen/shields/<code>.res for shielded
#      factions only, and writes uncompressed ("RSRC") BC7/BC5 gen/tex/*.res.
#   2. 100% material parity between offline-baked LOOK.hull() and runtime LOOK.hull() across
#      authored exterior, Sunward window (p3_glow_hull), and separated interior room surfaces
#      (including HULL.interior_material_v2()), zero-duplication runtime fast path in ShipView,
#      canonical vs non-canonical detail_fit(k), and lossless fallback on V2=0 / tune / faction
#      change / stale look_baked_ver / mutated extras.
#   3. Offline shield cage gen/shields/<code>.res parity (vertex count, triangle count, bounds,
#      shield_point hit) against runtime bake_shield_geometry(), direct load without marching
#      tetrahedra, and clean fallback when missing, stale stamp, stale ver, or VS_SHIELD_LOOK=fitted.
#   4. Fast lossless in-place V3 -> V4 upgrade: RSCC -> RSRC pool texture upgrade preserves exact
#      Image format, dimensions, mipmap count, and raw bytes with zero GLB re-import, bakes
#      LOOK + rooms into existing .scn, generates gen/shields/<code>.res, and stays warm on re-run.
#   5. Bounded parallel StageIn paint priming (4 to 6 concurrent WorkerThreadPool tasks), batch
#      paint prime path, mid-flight cancel/drain with zero dangling tasks, and threaded ship scene
#      prefetch + retirement.
#   godot --headless --path godot --script res://render/test/ship_pipeline_v4_check.gd
# Prints SHIP PIPELINE V4 PASS or FAIL; exit 0 only on PASS.

const BUILDER := preload("res://render/build_assets.gd")
const LOOK := preload("res://render/look.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const HT := preload("res://render/hull_table.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FX := preload("res://fx/fx.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const SHIELD_CACHE := preload("res://fx/fx_shield_cache.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const BATTLE_SCRIPT := preload("res://scenes/battle/battle.gd")

const SHIP_A := "ZZ4108A"   # Sunward Cruiser (shielded, multi-surface with window + interior room)
const SHIP_B := "ZZ4108B"   # Chorus Frigate (unshielded, shares albedo with A)
const SHIP_C := "ZZ4108C"   # Meridian Frigate (interior-only mesh -> soft shield bake skip test)
const SHIP_D := "ZZ4108D"   # Glasswright Cruiser (textured+normal interior -> inner_finish & rib scrap parity)

var fails := 0
var scratch := ""


class GateWatchdog extends RefCounted:
	var timed_out := false
	var _disarmed := false
	var _tree: SceneTree = null
	var _gate: Semaphore = null
	var _is_released := Callable()
	var _on_timeout := Callable()
	var _start_ms := 0
	var _limit_ms := 0
	var _posted := false

	func arm(tree: SceneTree, timeout_sec: float, gate: Semaphore, is_released := Callable(), on_timeout := Callable()) -> void:
		_tree = tree
		_gate = gate
		_is_released = is_released
		_on_timeout = on_timeout
		_start_ms = Time.get_ticks_msec()
		_limit_ms = maxi(int(timeout_sec * 1000.0), 1)
		_tree.process_frame.connect(_tick)

	func release_gate() -> bool:
		if _posted or _gate == null:
			return false
		_posted = true
		_gate.post()
		return true

	func _tick() -> void:
		if _disarmed or Time.get_ticks_msec() - _start_ms < _limit_ms:
			return
		timed_out = true
		var is_rel := _is_released
		var on_to := _on_timeout
		disarm()
		var already_released := is_rel.is_valid() and bool(is_rel.call())
		if not already_released:
			release_gate()
		if on_to.is_valid():
			on_to.call()

	func disarm() -> void:
		_disarmed = true
		if _tree != null and _tree.process_frame.is_connected(_tick):
			_tree.process_frame.disconnect(_tick)
		_tree = null
		_is_released = Callable()
		_on_timeout = Callable()


class PaintProbeStage extends STAGE_IN:
	var blocked_this_step := false
	var blocked_mi: MeshInstance3D = null
	var blocked_surface := -1
	var blocked_key := ""
	var blocked_events: Array[Dictionary] = []

	func clear_step_block() -> void:
		blocked_this_step = false
		blocked_mi = null
		blocked_surface = -1
		blocked_key = ""

	func paint_surface_ready(mi: MeshInstance3D, surface: int, mat: Material, seen_shader_sigs = null) -> bool:
		var ready := super.paint_surface_ready(mi, surface, mat, seen_shader_sigs)
		if not ready:
			blocked_this_step = true
			blocked_mi = mi
			blocked_surface = surface
			var mesh := mi.mesh as ArrayMesh
			blocked_key = "%s:%d" % [_warm_material_key(mat), mesh.surface_get_format(surface)] if mesh != null else ""
			blocked_events.append({"mi": mi, "surface": surface, "key": blocked_key})
		return ready


class LateSiblingStage extends PaintProbeStage:
	var release_watchdog: GateWatchdog = null
	var release_tid := -1
	var released := false

	func take_completed_paint_sigs() -> Array[String]:
		var out := super.take_completed_paint_sigs()
		if not released and release_watchdog != null:
			released = true
			release_watchdog.release_gate()
			var t0 := Time.get_ticks_msec()
			while release_tid >= 0 and not WorkerThreadPool.is_task_completed(release_tid) \
					and Time.get_ticks_msec() - t0 < 2000:
				OS.delay_usec(100)
		return out


class BattlePaintProbe extends BATTLE_SCRIPT:
	var ship: SHIP_VIEW
	var prime_calls := 0
	var max_active := 0
	var bound_too_soon := false
	var primed_before_join := false
	var cancel_on_prime := false
	var paint_block_yields := 0
	var post_prime_forced_yields := 0
	var on_forced_yield := Callable()
	var _cancelled_once := false
	var _in_prime := false

	func _init() -> void:
		stage = PaintProbeStage.new()

	func _ready() -> void:
		set_process(false)

	func _ls_yield(gen: int, force := false) -> bool:
		if cancel_on_prime and not _cancelled_once and _paint_tid >= 0:
			_cancelled_once = true
			stop_build()
			return false
		var blocked_paint := false
		var blocked_info := {}
		if not _in_prime and stage is PaintProbeStage:
			var ps := stage as PaintProbeStage
			blocked_paint = ps.blocked_this_step
			if blocked_paint:
				blocked_info = {
					"mi": ps.blocked_mi,
					"surface": ps.blocked_surface,
					"key": ps.blocked_key,
				}
			ps.clear_step_block()
		if force and not _in_prime:
			if blocked_paint:
				paint_block_yields += 1
			else:
				post_prime_forced_yields += 1
			if on_forced_yield.is_valid():
				on_forced_yield.call(blocked_paint, blocked_info)
		return await super._ls_yield(gen, force)

	func _prime_ship_paint(gen: int, work: Dictionary) -> bool:
		prime_calls += 1
		if stage._primed_paint.has(str(work["key"])):
			primed_before_join = true
		for node in ship.meshes:
			var mi := node as MeshInstance3D
			for surface in mi.mesh.get_surface_count():
				if mi.mesh.surface_get_format(surface) == work["surface"]["format"] \
						and mi.get_surface_override_material(surface) == work["mat"]:
					bound_too_soon = true
		_in_prime = true
		var ok := await super._prime_ship_paint(gen, work)
		_in_prime = false
		return ok


func _init() -> void:
	GUARD.arm(self, "ship_pipeline_v4_check", 480.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _rm_tree(path: String) -> void:
	if path.is_empty():
		return
	var da := DirAccess.open(path)
	if da == null:
		return
	for f in da.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for d in da.get_directories():
		_rm_tree(path.path_join(d))
	DirAccess.remove_absolute(path)


func _pattern(seed_val: int) -> Image:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var h := hash(Vector3i(x, y, seed_val))
			img.set_pixel(x, y, Color8(h & 255, (h >> 8) & 255, (h >> 16) & 255))
	return img


func _normal_pattern() -> Image:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var n := Vector3(sin(x * 0.4) * 0.5, cos(y * 0.3) * 0.5, 1.0).normalized()
			img.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
	return img


func _ao_pattern() -> Image:
	var img := Image.create_empty(32, 32, false, Image.FORMAT_RGB8)
	for y in 32:
		for x in 32:
			var v := 0.25 + 0.5 * float((x + y) % 8) / 7.0
			img.set_pixel(x, y, Color(v, v, v))
	return img


# Patches glTF JSON material & node extras into an exported GLB so build_assets sees authentic paint-stack and destruct metadata.
func _patch_glb_extras(glb_path: String, extras_by_mat: Dictionary, extras_by_node: Dictionary = {}) -> bool:
	var b := FileAccess.get_file_as_bytes(glb_path)
	if b.size() < 20 or b.decode_u32(0) != 0x46546C67 or b.decode_u32(16) != 0x4E4F534A:
		return false
	var n := b.decode_u32(12)
	var j = JSON.parse_string(b.slice(20, 20 + n).get_string_from_utf8())
	if not (j is Dictionary):
		return false
	for m in (j as Dictionary).get("materials", []):
		if not (m is Dictionary):
			continue
		var nm := str((m as Dictionary).get("name", ""))
		if extras_by_mat.has(nm):
			(m as Dictionary)["extras"] = (extras_by_mat[nm] as Dictionary).duplicate(true)
	for nd in (j as Dictionary).get("nodes", []):
		if not (nd is Dictionary):
			continue
		var nn := str((nd as Dictionary).get("name", ""))
		if extras_by_node.has(nn):
			(nd as Dictionary)["extras"] = (extras_by_node[nn] as Dictionary).duplicate(true)
	var js := JSON.stringify(j).to_utf8_buffer()
	while js.size() % 4 != 0:
		js.append(0x20)
	var rest := b.slice(20 + n)
	var head := PackedByteArray()
	head.resize(20)
	head.encode_u32(0, 0x46546C67)
	head.encode_u32(4, 2)
	head.encode_u32(8, 20 + js.size() + rest.size())
	head.encode_u32(12, js.size())
	head.encode_u32(16, 0x4E4F534A)
	var f := FileAccess.open(glb_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(head + js + rest)
	f.close()
	return true


func _write_ship_a(ships_dir: String) -> String:
	var dir := ships_dir.path_join(SHIP_A)
	DirAccess.make_dir_recursive_absolute(dir)
	var r := Node3D.new()
	r.name = SHIP_A
	var mi := MeshInstance3D.new()
	mi.name = SHIP_A.to_lower() + "_hull"
	var am := ArrayMesh.new()
	# Surface 0: exterior box with albedo + normal + AO map + authored_look extras.
	var ext_box := BoxMesh.new()
	ext_box.size = Vector3(2.4, 0.55, 0.85)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ext_box.get_mesh_arrays())
	var m_ext := StandardMaterial3D.new()
	m_ext.resource_name = "v4_ext_hull"
	m_ext.albedo_color = Color(0.72, 0.68, 0.64, 1.0)
	m_ext.metallic = 0.45
	m_ext.roughness = 0.52
	m_ext.albedo_texture = ImageTexture.create_from_image(_pattern(11))
	m_ext.normal_enabled = true
	m_ext.normal_texture = ImageTexture.create_from_image(_normal_pattern())
	m_ext.ao_enabled = true
	m_ext.ao_texture = ImageTexture.create_from_image(_ao_pattern())
	m_ext.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	am.surface_set_material(0, m_ext)
	# Surface 1: Sunward window (p3_glow_hull) preserved untouched by LOOK.hull().
	var win_box := BoxMesh.new()
	win_box.size = Vector3(0.35, 0.14, 0.90)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, win_box.get_mesh_arrays())
	var m_win := StandardMaterial3D.new()
	m_win.resource_name = "p3_glow_hull"
	m_win.albedo_color = Color(0.18, 0.14, 0.12, 1.0)
	m_win.metallic = 0.1
	m_win.roughness = 0.18
	m_win.emission_enabled = true
	m_win.emission = Color(1.0, 0.72, 0.35)
	m_win.emission_energy_multiplier = 0.62
	am.surface_set_material(1, m_win)
	# Surface 2: interior room kit separated offline by HULL.separate_imported_rooms().
	var room_box := BoxMesh.new()
	room_box.size = Vector3(0.60, 0.20, 0.30)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, room_box.get_mesh_arrays())
	var m_room := StandardMaterial3D.new()
	m_room.resource_name = "v4_room_kit"
	m_room.albedo_color = Color(0.42, 0.34, 0.28, 1.0)
	m_room.metallic = 0.65
	m_room.roughness = 0.48
	m_room.emission_enabled = true
	m_room.emission = Color(0.95, 0.45, 0.15)
	m_room.emission_energy_multiplier = 0.55
	am.surface_set_material(2, m_room)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var glb := dir.path_join(SHIP_A + ".glb")
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	_check(doc.write_to_filesystem(st, glb) == OK, "wrote synthetic %s.glb" % SHIP_A)
	r.free()
	var patched := _patch_glb_extras(glb, {
		"v4_ext_hull": {"authored_look": 1, "rim_soft": 1, "rim": 0.05, "rim_tint": 0.2, "ao_light": 0.88},
		"p3_glow_hull": {"hull_surface": 1, "ps_glow": 1},
	}, {
		SHIP_A.to_lower() + "_hull": {
			"voidsworn_destruct": {
				"version": 1,
				"interior_kit": 3,
				"interior_materials": ["v4_room_kit"],
			}
		}
	})
	_check(patched, "patched authentic glTF material + destruct extras onto %s.glb" % SHIP_A)
	return glb


func _write_ship_b(ships_dir: String) -> String:
	var dir := ships_dir.path_join(SHIP_B)
	DirAccess.make_dir_recursive_absolute(dir)
	var r := Node3D.new()
	r.name = SHIP_B
	var mi := MeshInstance3D.new()
	mi.name = SHIP_B.to_lower() + "_hull"
	var am := ArrayMesh.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.6, 0.4, 0.6)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var m := StandardMaterial3D.new()
	m.resource_name = "v4_chorus_hull"
	m.albedo_color = Color(0.55, 0.50, 0.45, 1.0)
	m.metallic = 0.2
	m.roughness = 0.6
	m.albedo_texture = ImageTexture.create_from_image(_pattern(11))
	am.surface_set_material(0, m)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var glb := dir.path_join(SHIP_B + ".glb")
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	_check(doc.write_to_filesystem(st, glb) == OK, "wrote synthetic %s.glb" % SHIP_B)
	r.free()
	return glb


func _write_ship_d(ships_dir: String) -> String:
	var dir := ships_dir.path_join(SHIP_D)
	DirAccess.make_dir_recursive_absolute(dir)
	var r := Node3D.new()
	r.name = SHIP_D
	var mi := MeshInstance3D.new()
	mi.name = SHIP_D.to_lower() + "_hull"
	var am := ArrayMesh.new()
	var ext_box := BoxMesh.new()
	ext_box.size = Vector3(2.2, 0.5, 0.8)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ext_box.get_mesh_arrays())
	var m_ext := StandardMaterial3D.new()
	m_ext.resource_name = "gw_ext_hull"
	m_ext.albedo_color = Color(0.84, 0.82, 0.80, 1.0)
	m_ext.metallic = 0.55
	m_ext.roughness = 0.36
	m_ext.albedo_texture = ImageTexture.create_from_image(_pattern(23))
	am.surface_set_material(0, m_ext)
	var room_box := BoxMesh.new()
	room_box.size = Vector3(0.7, 0.24, 0.34)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, room_box.get_mesh_arrays())
	var m_room := StandardMaterial3D.new()
	m_room.resource_name = "gw_room_liner"
	m_room.albedo_color = Color(0.76, 0.72, 0.68, 1.0)
	m_room.metallic = 0.62
	m_room.roughness = 0.42
	m_room.albedo_texture = ImageTexture.create_from_image(_pattern(31))
	m_room.normal_enabled = true
	m_room.normal_scale = 0.75
	m_room.normal_texture = ImageTexture.create_from_image(_normal_pattern())
	m_room.emission_enabled = true
	m_room.emission = Color(0.55, 0.85, 1.0)
	m_room.emission_energy_multiplier = 0.48
	am.surface_set_material(1, m_room)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var glb := dir.path_join(SHIP_D + ".glb")
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	_check(doc.write_to_filesystem(st, glb) == OK, "wrote synthetic %s.glb" % SHIP_D)
	r.free()
	var patched := _patch_glb_extras(glb, {}, {
		SHIP_D.to_lower() + "_hull": {
			"voidsworn_destruct": {
				"version": 1,
				"interior_kit": 2,
				"interior_materials": ["gw_room_liner"],
				"interior_roles": {"gw_room_liner": "glass"},
			}
		}
	})
	_check(patched, "patched destruct interior extras onto %s.glb" % SHIP_D)
	return glb


func _write_ship_c_interior_only(ships_dir: String) -> String:
	var dir := ships_dir.path_join(SHIP_C)
	DirAccess.make_dir_recursive_absolute(dir)
	var r := Node3D.new()
	r.name = SHIP_C
	var mi := MeshInstance3D.new()
	mi.name = SHIP_C.to_lower() + "_hull"
	var am := ArrayMesh.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.2, 0.3, 0.4)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var m := StandardMaterial3D.new()
	m.resource_name = "v4_only_room"
	m.albedo_color = Color(0.5, 0.5, 0.5, 1.0)
	am.surface_set_material(0, m)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var glb := dir.path_join(SHIP_C + ".glb")
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	_check(doc.write_to_filesystem(st, glb) == OK, "wrote synthetic interior-only %s.glb" % SHIP_C)
	r.free()
	var patched := _patch_glb_extras(glb, {}, {
		SHIP_C.to_lower() + "_hull": {
			"voidsworn_destruct": {
				"version": 1,
				"interior_kit": 2,
				"interior_materials": ["v4_only_room"],
			}
		}
	})
	_check(patched, "patched interior-only destruct extras onto %s.glb" % SHIP_C)
	return glb


func _write_ships_manifest(ships_dir: String) -> void:
	var m := {
		"ships": {
			SHIP_A: {"faction": "sunward", "cls": "Cruiser", "files": {SHIP_A + ".glb": {}}},
			SHIP_B: {"faction": "chorus", "cls": "Frigate", "files": {SHIP_B + ".glb": {}}},
			SHIP_D: {"faction": "glasswrights", "cls": "Cruiser", "files": {SHIP_D + ".glb": {}}},
		}
	}
	var f := FileAccess.open(ships_dir.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(m))
	f.close()


func _run_builder(ships_dir: String, gen_dir: String, env := {}, extra_args: Array = []) -> String:
	for k in env:
		OS.set_environment(k, str(env[k]))
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--", "--ships-only", "--ships", ships_dir, "--gen", gen_dir] + extra_args
	var out := []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	for k in env:
		OS.unset_environment(k)
	var log := "\n".join(out)
	if code != 0 or "SCRIPT ERROR" in log or "Parse Error" in log:
		printerr(log)
	_check(code == 0 and not ("SCRIPT ERROR" in log) and not ("Parse Error" in log),
		"build_assets.gd ran cleanly into %s (%s), exit %d" % [gen_dir.get_file(), env, code])
	return log


func _write_dummy_scene(path: String, label: String) -> void:
	var n := Node3D.new()
	n.name = label
	var ps := PackedScene.new()
	ps.pack(n)
	n.free()
	var err := ResourceSaver.save(ps, path, 0)
	_check(err == OK, "wrote lightweight prefetch fixture %s" % path.get_file())


func _read_manifest(gen_dir: String) -> Dictionary:
	var p := gen_dir.path_join("manifest.json")
	if not FileAccess.file_exists(p):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	return d if d is Dictionary else {}


func _find_mat_by_name(root_node: Node, target_name: String) -> StandardMaterial3D:
	for mi: MeshInstance3D in root_node.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as StandardMaterial3D
			if m != null and m.resource_name == target_name:
				return m
	return null


func _same_color(a: Color, b: Color, eps := 0.002) -> bool:
	return absf(a.r - b.r) <= eps and absf(a.g - b.g) <= eps and absf(a.b - b.b) <= eps and absf(a.a - b.a) <= eps


func _same_mat_props(a: StandardMaterial3D, b: StandardMaterial3D, label: String) -> void:
	_check(a != null and b != null, "%s: both materials exist" % label)
	if a == null or b == null:
		return
	_check(_same_color(a.albedo_color, b.albedo_color), "%s: albedo_color matches (%s vs %s)" % [label, a.albedo_color, b.albedo_color])
	_check(is_equal_approx(a.metallic, b.metallic), "%s: metallic matches (%.4f vs %.4f)" % [label, a.metallic, b.metallic])
	_check(is_equal_approx(a.metallic_specular, b.metallic_specular), "%s: metallic_specular matches" % label)
	_check(is_equal_approx(a.roughness, b.roughness), "%s: roughness matches" % label)
	_check(is_equal_approx(a.ao_light_affect, b.ao_light_affect), "%s: ao_light_affect matches (%.4f vs %.4f)" % [label, a.ao_light_affect, b.ao_light_affect])
	_check(a.rim_enabled == b.rim_enabled and is_equal_approx(a.rim, b.rim) and is_equal_approx(a.rim_tint, b.rim_tint),
		"%s: rim settings match (%s %.4f %.4f vs %s %.4f %.4f)" % [label, a.rim_enabled, a.rim, a.rim_tint, b.rim_enabled, b.rim, b.rim_tint])
	_check(is_equal_approx(a.emission_energy_multiplier, b.emission_energy_multiplier),
		"%s: emission_energy matches (%.4f vs %.4f)" % [label, a.emission_energy_multiplier, b.emission_energy_multiplier])
	_check(a.disable_fog == b.disable_fog and a.texture_filter == b.texture_filter, "%s: disable_fog & texture_filter match" % label)
	_check(a.detail_enabled == b.detail_enabled and a.uv2_triplanar == b.uv2_triplanar, "%s: detail_enabled & uv2_triplanar match" % label)
	_check(a.uv2_scale.is_equal_approx(b.uv2_scale), "%s: uv2_scale matches (%s vs %s)" % [label, a.uv2_scale, b.uv2_scale])
	_check(a.normal_enabled == b.normal_enabled and absf(a.normal_scale - b.normal_scale) <= 0.005,
		"%s: normal_enabled & normal_scale match (%.4f vs %.4f)" % [label, a.normal_scale, b.normal_scale])
	_check(a.clearcoat_enabled == b.clearcoat_enabled and a.backlight_enabled == b.backlight_enabled, "%s: clearcoat/backlight flags match" % label)
	for meta in ["look_hull", "look_rim_soft", "look_rim_none", "look_detail", "fx_open_bay_trim"]:
		var has_a := a.has_meta(meta)
		var has_b := b.has_meta(meta)
		var va: Variant = a.get_meta(meta) if has_a else null
		var vb: Variant = b.get_meta(meta) if has_b else null
		_check(has_a == has_b and va == vb, "%s: meta %s matches (%s vs %s)" % [label, meta, va, vb])
	_check(a.has_meta("look_ao_floor") == b.has_meta("look_ao_floor"), "%s: look_ao_floor presence matches" % label)


func _load_raw_glb_scene(glb_path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if BUILDER.append_ship_glb(doc, glb_path, st) != OK:
		return null
	return doc.generate_scene(st) as Node3D


func _make_ship_view(code: String, fac: String, cls: String, scn_path: String) -> SHIP_VIEW:
	var sv := SHIP_VIEW.new()
	sv.u = {"id": code + "_u", "code": code, "tpl": code, "faction": fac, "cls": cls, "facing": 0, "side": 0}
	sv.code = code
	sv.fac = fac
	sv.L = HT.drawn_length(code, cls)
	sv.a4 = true
	sv.hull_source = "ships"
	sv.hull_res = scn_path
	sv.hull_pivot = Node3D.new()
	sv.hull_pivot.name = "hull_pivot"
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull.name = "hull"
	sv.hull_pivot.add_child(sv.hull)
	var ps := ResourceLoader.load(scn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var inst := ps.instantiate() as Node3D
	sv.hull.add_child(inst)
	sv._rooms_pending = not HULL.rooms_already_separated(sv.hull)
	if not sv._rooms_pending:
		sv._collect(sv.hull)
	sv._end_pending = true
	sv._end_pos = Vector3.ZERO
	sv._proc_was = false
	sv.set_process(false)
	return sv


func _test_look_and_ship_view(glb_a: String, scn_a: String) -> void:
	print("--- Section 2: Offline LOOK.hull() parity, zero-cost fast path, and fallback ---")
	var ps := ResourceLoader.load(scn_a, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	_check(ps != null, "baked scene loads cleanly")
	var baked_root := ps.instantiate() as Node3D
	_check(baked_root.has_meta("look_baked_ver") and int(baked_root.get_meta("look_baked_ver")) == LOOK.LOOK_BAKE_VER, "baked root carries look_baked_ver")
	_check(baked_root.has_meta("look_baked_fac") and str(baked_root.get_meta("look_baked_fac")) == "voidsworn", "baked root carries look_baked_fac=voidsworn")
	_check(baked_root.has_meta("look_baked_hash") and str(baked_root.get_meta("look_baked_hash")) == LOOK.look_config_hash("sunward"), "baked root carries matching look_baked_hash")
	_check(baked_root.has_meta("fx_rooms_separated") and bool(baked_root.get_meta("fx_rooms_separated")), "baked root carries fx_rooms_separated=true")
	_check(baked_root.find_child("interior_rooms", true, false) != null, "interior_rooms was separated offline")

	# Opus B1: look_config_hash() stays export-invariant (independent of raw detail PNG presence/bytes in Voidsworn.pck),
	# while build_assets._expected_look_sig() tracks detail PNG edits offline to invalidate stale bakes.
	var detail_copy := scratch.path_join("detail_copy")
	var detail_empty := scratch.path_join("detail_empty")
	DirAccess.make_dir_recursive_absolute(detail_copy)
	DirAccess.make_dir_recursive_absolute(detail_empty)
	for suf: String in ["_grain.png", "_n.png"]:
		var src_p := LOOK.DETAIL_DIR + "voidsworn" + suf
		var dst_p := detail_copy.path_join("voidsworn" + suf)
		var df := FileAccess.open(dst_p, FileAccess.WRITE)
		df.store_buffer(FileAccess.get_file_as_bytes(src_p))
		df.close()
	LOOK._config_hash_cache.clear()
	var cfg_before := LOOK.look_config_hash("sunward")
	var spec_sun := {"fac": "sunward", "fit_detail": true}
	var dsig_real := BUILDER.detail_files_sig("sunward", LOOK.DETAIL_DIR)
	var sig_real := BUILDER._expected_look_sig(spec_sun, LOOK.DETAIL_DIR)
	var sig_copy := BUILDER._expected_look_sig(spec_sun, detail_copy)
	var sig_empty := BUILDER._expected_look_sig(spec_sun, detail_empty)
	_check(not dsig_real.is_empty() and sig_copy == sig_real and sig_empty != sig_real,
		"build_assets._expected_look_sig tracks faction detail PNG presence and digests")
	var edited_img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	edited_img.fill(Color(0.52, 0.50, 0.48, 0.25))
	var ef := FileAccess.open(detail_copy.path_join("voidsworn_grain.png"), FileAccess.WRITE)
	ef.store_buffer(edited_img.save_png_to_buffer())
	ef.close()
	var sig_edited := BUILDER._expected_look_sig(spec_sun, detail_copy)
	LOOK._config_hash_cache.clear()
	var cfg_after := LOOK.look_config_hash("sunward")
	_check(sig_edited != sig_real and sig_edited != sig_empty,
		"build_assets._expected_look_sig shifts when a faction detail PNG changes")
	_check(cfg_after == cfg_before and cfg_after == str(baked_root.get_meta("look_baked_hash")),
		"LOOK.look_config_hash is independent of raw detail PNG bytes/presence (packaged PCK safe)")

	# Runtime reference from raw GLB
	var raw_root := _load_raw_glb_scene(glb_a)
	_check(raw_root != null, "raw reference GLB loads")
	HULL.separate_imported_rooms(raw_root)
	var fit_k := BUILDER._canonical_fit_scale(raw_root, SHIP_A, "sunward", "Cruiser")
	var raw_ext := _find_mat_by_name(raw_root, "v4_ext_hull")
	var raw_win := _find_mat_by_name(raw_root, "p3_glow_hull")
	var raw_room := _find_mat_by_name(raw_root, "v4_room_kit")
	var ref_ext := LOOK.fitted(LOOK.hull(raw_ext, "sunward", true), fit_k) as StandardMaterial3D
	var ref_win := LOOK.hull(raw_win, "sunward", true) as StandardMaterial3D
	var ref_room := LOOK.hull(raw_room, "sunward", true) as StandardMaterial3D

	var baked_ext := _find_mat_by_name(baked_root, "v4_ext_hull")
	var baked_win := _find_mat_by_name(baked_root, "p3_glow_hull")
	var baked_room := _find_mat_by_name(baked_root, "v4_room_kit")
	_same_mat_props(baked_ext, ref_ext, "exterior hull")
	_same_mat_props(baked_win, ref_win, "sunward window")
	_same_mat_props(baked_room, ref_room, "separated interior room")

	# Check HULL.interior_material_v2() parity between offline-baked room and raw room
	var iv_raw: ShaderMaterial = HULL.interior_material_v2(raw_room, Transform3D.IDENTITY, {}, {}, 10.0)
	var iv_baked: ShaderMaterial = HULL.interior_material_v2(baked_room, Transform3D.IDENTITY, {}, {}, 10.0)
	_check(_same_color(iv_raw.get_shader_parameter("base_albedo"), iv_baked.get_shader_parameter("base_albedo")),
		"interior_material_v2 base_albedo identical on offline-baked room")
	_check(is_equal_approx(float(iv_raw.get_shader_parameter("base_metal")), float(iv_baked.get_shader_parameter("base_metal"))),
		"interior_material_v2 base_metal identical on offline-baked room")
	_check(is_equal_approx(float(iv_raw.get_shader_parameter("base_emission_energy")), float(iv_baked.get_shader_parameter("base_emission_energy"))),
		"interior_material_v2 base_emission_energy identical on offline-baked room")

	# Zero-cost fast path through ShipView
	var sv := _make_ship_view(SHIP_A, "sunward", "Cruiser", scn_a)
	get_root().add_child(sv)
	_check(not sv._rooms_pending, "ShipView skipped room split on pre-separated V4 scene")
	var ok_look := sv.setup_look(-1)
	_check(ok_look and int(sv.stage_us.get("look_baked_hits", 0)) >= 3,
		"ShipView.setup_look hit baked fast path on all surfaces (hits=%d)" % int(sv.stage_us.get("look_baked_hits", 0)))
	sv.setup_end()
	var overrides := 0
	for m in sv.meshes:
		var mi := m as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			if mi.get_surface_override_material(i) != null:
				overrides += 1
	_check(overrides == 0, "ShipView bound zero surface_override_materials at canonical scale (got %d)" % overrides)
	var sv_ext := _find_mat_by_name(sv.hull, "v4_ext_hull")
	_check(sv_ext != null and LOOK.ao_floor_held(sv_ext), "ensure_ao_floor rebound AO floor on baked material at runtime")
	_check(LOOK.hull(sv_ext, "sunward", false) == sv_ext, "LOOK.hull(baked, copy=false) returns exact instance without mutation")

	# Non-canonical scale triggers detail_fit copy cleanly without mutating shared material
	var orig_uv2 := sv_ext.uv2_scale
	sv._detail_fit(fit_k * 2.0)
	var fitted_ov: StandardMaterial3D = null
	for m in sv.meshes:
		var mi := m as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var ov := mi.get_surface_override_material(i) as StandardMaterial3D
			if ov != null and ov.resource_name == "v4_ext_hull":
				fitted_ov = ov
	_check(fitted_ov != null and fitted_ov != sv_ext and fitted_ov.uv2_scale.is_equal_approx(orig_uv2 * 2.0),
		"non-canonical _detail_fit creates scaled override copy without mutating baked material")
	_check(sv_ext.uv2_scale.is_equal_approx(orig_uv2), "shared baked material uv2_scale remained untouched")

	# Seamless fallbacks on overrides / stale version / faction mismatch / mutated extras
	LOOK.v2_force = 0
	_check(not LOOK.is_hull_baked(baked_ext, "sunward"), "V2=0 bypasses baked fast path")
	var fb_v1 := LOOK.hull(baked_ext, "sunward", true) as StandardMaterial3D
	var ref_v1 := LOOK.hull(raw_ext, "sunward", true) as StandardMaterial3D
	_same_mat_props(fb_v1, ref_v1, "fallback V2=0")
	LOOK.v2_force = -1

	LOOK.tune = {"read": {"voidsworn": {"rim": 0.42}}}
	_check(not LOOK.is_hull_baked(baked_ext, "sunward"), "LOOK.tune bypasses baked fast path")
	var fb_tune := LOOK.hull(baked_ext, "sunward", true) as StandardMaterial3D
	var ref_tune := LOOK.hull(raw_ext, "sunward", true) as StandardMaterial3D
	_same_mat_props(fb_tune, ref_tune, "fallback LOOK.tune")
	LOOK.tune = {}

	_check(not LOOK.is_hull_baked(baked_ext, "meridian"), "faction mismatch bypasses baked fast path")
	var fb_fac := LOOK.hull(baked_ext, "meridian", true) as StandardMaterial3D
	var ref_fac := LOOK.hull(raw_ext, "meridian", true) as StandardMaterial3D
	_same_mat_props(fb_fac, ref_fac, "fallback faction override")

	var stale := baked_ext.duplicate() as StandardMaterial3D
	for meta in baked_ext.get_meta_list():
		stale.set_meta(meta, baked_ext.get_meta(meta))
	stale.set_meta("look_baked_ver", 0)
	_check(not LOOK.is_hull_baked(stale, "sunward"), "stale look_baked_ver bypasses baked fast path")
	var fb_stale := LOOK.fitted(LOOK.hull(stale, "sunward", true), fit_k) as StandardMaterial3D
	_same_mat_props(fb_stale, ref_ext, "fallback stale look_baked_ver")

	var mut_ex := baked_ext.duplicate() as StandardMaterial3D
	for meta in baked_ext.get_meta_list():
		mut_ex.set_meta(meta, baked_ext.get_meta(meta))
	_check(mut_ex.has_meta("look_baked_cfg") and mut_ex.has_meta("look_baked_inputs"),
		"baked material stores look_baked_cfg and look_baked_inputs for zero-JSON is_hull_baked fast path")
	mut_ex.set_meta("extras", {"authored_look": 1, "rim_soft": 1, "rim": 0.19, "rim_tint": 0.2, "ao_light": 0.88})
	_check(not LOOK.is_hull_baked(mut_ex, "sunward"), "mutated extras invalidates is_hull_baked")
	var fb_ex := LOOK.hull(mut_ex, "sunward", true) as StandardMaterial3D
	_check(absf(fb_ex.rim - 0.19 * float((LOOK.V2["read"]["voidsworn"] as Array)[1])) < 0.002,
		"mutated extras fallback recomputes authored rim accurately")

	# restore_raw restores detail_blend_mode and detail_uv_layer cleanly
	var raw_test := baked_ext.duplicate() as StandardMaterial3D
	for meta in baked_ext.get_meta_list():
		raw_test.set_meta(meta, baked_ext.get_meta(meta))
	_check(raw_test.detail_blend_mode == BaseMaterial3D.BLEND_MODE_MUL and raw_test.detail_uv_layer == BaseMaterial3D.DETAIL_UV_2,
		"baked exterior uses BLEND_MODE_MUL and DETAIL_UV_2 before restore_raw")
	_check(LOOK.restore_raw(raw_test) and raw_test.detail_blend_mode == BaseMaterial3D.BLEND_MODE_MIX
		and raw_test.detail_uv_layer == BaseMaterial3D.DETAIL_UV_1,
		"LOOK.restore_raw restores detail_blend_mode and detail_uv_layer")

	sv.queue_free()
	baked_root.free()
	raw_root.free()


func _test_fragments_and_pilot_parity(ships_dir: String, scn_d_v4: String) -> void:
	print("--- Section 2b: fx_fragments.inner_finish and pilot.gd rib scrap parity (V3 vs V4) ---")
	var gen_d_v3 := scratch.path_join("gen_d_v3")
	DirAccess.make_dir_recursive_absolute(gen_d_v3)
	_run_builder(ships_dir, gen_d_v3, {"VS_BAKE_LOOK_V4": "0", "VS_BAKE_SHIELDS_V4": "0"})
	var scn_d_v3 := str(_read_manifest(gen_d_v3)["ships"][SHIP_D]["res"])

	var host := Node3D.new()
	get_root().add_child(host)
	var fx := FX.new()
	host.add_child(fx)

	var sv_v3 := _make_ship_view(SHIP_D, "glasswrights", "Cruiser", scn_d_v3)
	host.add_child(sv_v3)
	sv_v3.setup_look(-1)
	sv_v3.setup_end()
	var sh_v3: FX_SHIP = FX_SHIP.new()
	sh_v3.setup(fx, SHIP_D + "_v3", sv_v3, {"faction": "glasswrights", "sh": 20, "maxSh": 20, "hp": 30, "maxHp": 30})

	var sv_v4 := _make_ship_view(SHIP_D, "glasswrights", "Cruiser", scn_d_v4)
	host.add_child(sv_v4)
	sv_v4.setup_look(-1)
	sv_v4.setup_end()
	var sh_v4: FX_SHIP = FX_SHIP.new()
	sh_v4.setup(fx, SHIP_D + "_v4", sv_v4, {"faction": "glasswrights", "sh": 20, "maxSh": 20, "hp": 30, "maxHp": 30})

	# Read surface_get_material directly on the separated room mesh to verify V4 really baked the interior.
	var v3_mesh_mat: BaseMaterial3D = null
	var v4_mesh_mat: BaseMaterial3D = null
	for mi: MeshInstance3D in sh_v3.meshes:
		for si in mi.mesh.get_surface_count():
			var sm := mi.mesh.surface_get_material(si) as BaseMaterial3D
			if sm != null and sm.resource_name == "gw_room_liner":
				v3_mesh_mat = sm
	for mi: MeshInstance3D in sh_v4.meshes:
		for si in mi.mesh.get_surface_count():
			var sm := mi.mesh.surface_get_material(si) as BaseMaterial3D
			if sm != null and sm.resource_name == "gw_room_liner":
				v4_mesh_mat = sm
	_check(v3_mesh_mat != null and v4_mesh_mat != null and v4_mesh_mat.has_meta("look_raw"),
		"V4 glasswright interior liner carries baked look_raw metadata")
	_check(not _same_color(v3_mesh_mat.albedo_color, v4_mesh_mat.albedo_color)
		and not is_equal_approx(v3_mesh_mat.metallic, v4_mesh_mat.metallic)
		and not is_equal_approx(v3_mesh_mat.normal_scale, v4_mesh_mat.normal_scale),
		"V4 offline bake visibly transformed interior albedo, metallic, and normal_scale vs raw V3")

	# 1. fx_fragments.inner_finish() parity
	var inner_v3 := FRAGMENTS.inner_finish(sh_v3)
	var inner_v4 := FRAGMENTS.inner_finish(sh_v4)
	_check(not inner_v3.is_empty() and not inner_v4.is_empty(), "inner_finish populated on both V3 and V4 hulls")
	_check(_same_color(inner_v3["tint"], inner_v4["tint"]),
		"fx_fragments.inner_finish tint matches V3 vs V4 (%s vs %s)" % [inner_v3["tint"], inner_v4["tint"]])
	_check((inner_v3["finish"] as Vector2).is_equal_approx(inner_v4["finish"] as Vector2),
		"fx_fragments.inner_finish roughness/metallic matches V3 vs V4 (%s vs %s)" % [inner_v3["finish"], inner_v4["finish"]])
	_check(is_equal_approx(float(inner_v3["normal_scale"]), float(inner_v4["normal_scale"])),
		"fx_fragments.inner_finish normal_scale matches V3 vs V4 (%.4f vs %.4f)" % [float(inner_v3["normal_scale"]), float(inner_v4["normal_scale"])])
	_check(bool(inner_v3["trusted"]) == bool(inner_v4["trusted"])
		and is_equal_approx(float(inner_v3["density"]), float(inner_v4["density"])),
		"fx_fragments.inner_finish trusted and density match V3 vs V4")

	# 2. layers/pilot.gd _interior_source() and rib scrap surface parity (shared baked material untouched!)
	var baked_albedo_before := v4_mesh_mat.albedo_color
	var baked_metal_before := v4_mesh_mat.metallic
	var baked_ns_before := v4_mesh_mat.normal_scale
	var rib_v3 := PILOT._interior_source(sh_v3) as BaseMaterial3D
	var rib_v4 := PILOT._interior_source(sh_v4) as BaseMaterial3D
	_check(rib_v3 != null and rib_v4 != null and rib_v4 != v4_mesh_mat,
		"pilot._interior_source returns restored private copy for V4 hull")
	_check(_same_color(v4_mesh_mat.albedo_color, baked_albedo_before)
		and is_equal_approx(v4_mesh_mat.metallic, baked_metal_before)
		and is_equal_approx(v4_mesh_mat.normal_scale, baked_ns_before)
		and v4_mesh_mat.has_meta("look_raw"),
		"pilot._interior_source leaves shared V4 scene material completely untouched")
	_check(_same_color(rib_v3.albedo_color, rib_v4.albedo_color)
		and is_equal_approx(rib_v3.metallic, rib_v4.metallic)
		and is_equal_approx(rib_v3.roughness, rib_v4.roughness)
		and rib_v3.normal_enabled == rib_v4.normal_enabled
		and is_equal_approx(rib_v3.normal_scale, rib_v4.normal_scale)
		and is_equal_approx(rib_v3.emission_energy_multiplier, rib_v4.emission_energy_multiplier)
		and rib_v3.detail_enabled == rib_v4.detail_enabled
		and rib_v3.detail_blend_mode == rib_v4.detail_blend_mode
		and rib_v3.detail_uv_layer == rib_v4.detail_uv_layer,
		"pilot._interior_source rib scrap surface matches V3 raw interior across all scalars and detail settings")
	var wreck_v3 := fx.wreck_interior(rib_v3, "glasswrights", sv_v3.L) as ShaderMaterial
	var wreck_v4 := fx.wreck_interior(rib_v4, "glasswrights", sv_v4.L) as ShaderMaterial
	_check(wreck_v3 != null and wreck_v4 != null
		and _same_color(wreck_v3.get_shader_parameter("base_albedo"), wreck_v4.get_shader_parameter("base_albedo"))
		and is_equal_approx(float(wreck_v3.get_shader_parameter("base_metal")), float(wreck_v4.get_shader_parameter("base_metal")))
		and is_equal_approx(float(wreck_v3.get_shader_parameter("base_emission_energy")), float(wreck_v4.get_shader_parameter("base_emission_energy"))),
		"pilot rib scrap wreck_interior shader parameters match V3 vs V4")

	host.queue_free()


func _build_fx_shield_probe(scn_path: String) -> Array:
	var host := Node3D.new()
	get_root().add_child(host)
	var fx := FX.new()
	host.add_child(fx)
	var sv := _make_ship_view(SHIP_A, "sunward", "Cruiser", scn_path)
	host.add_child(sv)
	sv.setup_look(-1)
	sv.setup_end()
	var sh: FX_SHIP = FX_SHIP.new()
	sh.setup(fx, SHIP_A + "_fx", sv, {"faction": "sunward", "sh": 20, "maxSh": 20, "hp": 30, "maxHp": 30})
	return [host, fx, sv, sh]


func _clear_fx_shield_caches() -> void:
	SHIELD_CACHE.clear_prebaked_cache()
	FX_SHIP._shield_skin_arrays.clear()
	FX_SHIP._session_shield_keys.clear()


func _test_prebaked_shields(gen_dir: String, scn_a: String, shield_a: String) -> void:
	print("--- Section 3: Pre-baked gen/shields/*.res parity and fallbacks ---")
	SHIELD_CACHE.off = false
	_clear_fx_shield_caches()

	# Prebaked fast path
	var pre := _build_fx_shield_probe(scn_a)
	var sh_pre: FX_SHIP = pre[3]
	var mesh_pre: ArrayMesh = sh_pre._shield_mi.mesh as ArrayMesh
	_check(sh_pre.shield_from_prebake, "FxShip loaded gen/shields/%s.res via prebake fast path" % SHIP_A)
	_check(mesh_pre != null and mesh_pre.get_surface_count() == 1, "prebaked shield produced valid ArrayMesh")
	var arr_pre := mesh_pre.surface_get_arrays(0)
	var v_pre: PackedVector3Array = arr_pre[Mesh.ARRAY_VERTEX]
	var i_pre: PackedInt32Array = arr_pre[Mesh.ARRAY_INDEX]
	var bb_pre := mesh_pre.get_aabb()
	var hit_pre: Vector3 = sh_pre.shield_point(Vector3(10.0, 0.0, 0.0)).get("p", Vector3.INF)

	# Cold runtime bake reference (SHIELD_CACHE.off = true bypasses prebake + user cache)
	SHIELD_CACHE.off = true
	_clear_fx_shield_caches()
	var cold := _build_fx_shield_probe(scn_a)
	var sh_cold: FX_SHIP = cold[3]
	var mesh_cold: ArrayMesh = sh_cold._shield_mi.mesh as ArrayMesh
	_check(not sh_cold.shield_from_prebake, "SHIELD_CACHE.off forces runtime bake")
	var arr_cold := mesh_cold.surface_get_arrays(0)
	var v_cold: PackedVector3Array = arr_cold[Mesh.ARRAY_VERTEX]
	var i_cold: PackedInt32Array = arr_cold[Mesh.ARRAY_INDEX]
	var bb_cold := mesh_cold.get_aabb()
	var hit_cold: Vector3 = sh_cold.shield_point(Vector3(10.0, 0.0, 0.0)).get("p", Vector3.INF)
	SHIELD_CACHE.off = false

	_check(v_pre.size() == v_cold.size() and i_pre.size() == i_cold.size(),
		"prebaked shield matches runtime vertex/index counts (%d/%d vs %d/%d)" % [v_pre.size(), i_pre.size(), v_cold.size(), i_cold.size()])
	_check(bb_pre.position.distance_to(bb_cold.position) < 0.01 and bb_pre.size.distance_to(bb_cold.size) < 0.01,
		"prebaked shield AABB matches runtime bake (%s vs %s)" % [bb_pre, bb_cold])
	_check(hit_pre.is_finite() and hit_cold.is_finite() and hit_pre.distance_to(hit_cold) < 0.02,
		"prebaked shield_point() hit matches runtime bake (%s vs %s)" % [hit_pre, hit_cold])

	# Fallback 1: VS_SHIELD_LOOK=fitted bypasses cage prebake
	OS.set_environment("VS_SHIELD_LOOK", "fitted")
	_clear_fx_shield_caches()
	var fit_p := _build_fx_shield_probe(scn_a)
	var sh_fit: FX_SHIP = fit_p[3]
	_check(not sh_fit.shield_from_prebake and sh_fit._shield_mi != null and sh_fit._shield_mi.mesh != null,
		"VS_SHIELD_LOOK=fitted falls back cleanly without using cage prebake")
	OS.unset_environment("VS_SHIELD_LOOK")

	# Fallback 2: stale shield_src_stamp
	var orig_bytes := FileAccess.get_file_as_bytes(shield_a)
	var bad_mesh := ResourceLoader.load(shield_a, "ArrayMesh", ResourceLoader.CACHE_MODE_IGNORE) as ArrayMesh
	bad_mesh.set_meta("shield_src_stamp", "stale-stamp")
	ResourceSaver.save(bad_mesh, shield_a, 0)
	_clear_fx_shield_caches()
	var st_p := _build_fx_shield_probe(scn_a)
	_check(not (st_p[3] as FX_SHIP).shield_from_prebake and (st_p[3] as FX_SHIP)._shield_mi.mesh != null,
		"stale shield_src_stamp falls back cleanly to runtime bake")

	# Fallback 3: stale shield_bake_ver
	bad_mesh.set_meta("shield_src_stamp", str(_read_manifest(gen_dir)["ships"][SHIP_A]["src"]))
	bad_mesh.set_meta("shield_bake_ver", 0)
	ResourceSaver.save(bad_mesh, shield_a, 0)
	_clear_fx_shield_caches()
	var ver_p := _build_fx_shield_probe(scn_a)
	_check(not (ver_p[3] as FX_SHIP).shield_from_prebake and (ver_p[3] as FX_SHIP)._shield_mi.mesh != null,
		"stale shield_bake_ver falls back cleanly to runtime bake")

	# Fallback 4: missing shield file
	DirAccess.remove_absolute(shield_a)
	_clear_fx_shield_caches()
	var mis_p := _build_fx_shield_probe(scn_a)
	_check(not (mis_p[3] as FX_SHIP).shield_from_prebake and (mis_p[3] as FX_SHIP)._shield_mi.mesh != null,
		"missing gen/shields/%s.res falls back cleanly to runtime bake" % SHIP_A)

	# Restore valid shield bytes
	var rf := FileAccess.open(shield_a, FileAccess.WRITE)
	rf.store_buffer(orig_bytes)
	rf.close()

	for p in [pre, cold, fit_p, st_p, ver_p, mis_p]:
		(p[0] as Node).queue_free()


func _test_inplace_v4_upgrade(ships_dir: String) -> void:
	print("--- Section 4: Lossless RSCC -> RSRC + fast V3 -> V4 in-place upgrade ---")
	var gen_v3 := scratch.path_join("gen_v3")
	DirAccess.make_dir_recursive_absolute(gen_v3)
	# Step A: build an authentic V3 cache (no V4 look bake, no V4 shields)
	_run_builder(ships_dir, gen_v3, {"VS_BAKE_LOOK_V4": "0", "VS_BAKE_SHIELDS_V4": "0"})
	var m_v3 := _read_manifest(gen_v3)
	_check(not (m_v3["ships"][SHIP_A] as Dictionary).has("look_bake"), "V3 baseline has no look_bake")
	_check(not FileAccess.file_exists(gen_v3.path_join("shields/%s.res" % SHIP_A)), "V3 baseline has no shield prebake")

	# Step B: re-compress every gen_v3/tex/*.res with FLAG_COMPRESS ("RSCC") and capture exact Image bytes
	var tex_dir := gen_v3.path_join("tex")
	var snapshots := {}
	var da := DirAccess.open(tex_dir)
	for f in da.get_files():
		if not f.ends_with(".res"):
			continue
		var tp := tex_dir.path_join(f)
		var tex := ResourceLoader.load(tp, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		var img := tex.get_image()
		snapshots[f] = {
			"fmt": img.get_format(),
			"w": img.get_width(),
			"h": img.get_height(),
			"mips": img.get_mipmap_count(),
			"bytes": img.get_data(),
		}
		_check(ResourceSaver.save(tex, tp, ResourceSaver.FLAG_COMPRESS) == OK, "re-saved %s as RSCC" % f)
		_check(BUILDER.is_compressed_res(tp), "%s starts with RSCC magic before V4 upgrade" % f)
	_check(snapshots.size() >= 3, "captured >= 3 pool textures for lossless RSCC->RSRC check (got %d)" % snapshots.size())

	# Step C: run default V4 builder on gen_v3 (source_stamp unchanged -> fast in-place V4 upgrade!)
	var up_log := _run_builder(ships_dir, gen_v3)
	_check(("[assets] V4 upgrade %s" % SHIP_A) in up_log, "in-place upgrade logged V4 upgrade for %s" % SHIP_A)
	_check(not ("[assets] A4 ship %s" % SHIP_A) in up_log, "in-place upgrade did NOT re-import GLB for %s" % SHIP_A)
	_check(not ("[assets] A4 ship %s" % SHIP_B) in up_log, "in-place upgrade did NOT re-import GLB for %s" % SHIP_B)

	# Verify every original pool texture is now uncompressed RSRC with bit-for-bit identical Image bytes
	for f in snapshots:
		var tp := tex_dir.path_join(f)
		_check(not BUILDER.is_compressed_res(tp), "%s upgraded to uncompressed RSRC" % f)
		var hdr := FileAccess.get_file_as_bytes(tp).slice(0, 4)
		_check(hdr == PackedByteArray([82, 83, 82, 67]), "%s 4-byte magic is RSRC" % f)
		var tex := ResourceLoader.load(tp, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		var img := tex.get_image()
		var snap: Dictionary = snapshots[f]
		_check(img.get_format() == int(snap["fmt"]) and img.get_width() == int(snap["w"])
			and img.get_height() == int(snap["h"]) and img.get_mipmap_count() == int(snap["mips"])
			and img.get_data() == (snap["bytes"] as PackedByteArray),
			"%s RSCC -> RSRC preserved exact format, size, mipmaps, and raw BC7/BC5 bytes" % f)

	# Verify upgraded scene & shield
	var m_up := _read_manifest(gen_v3)
	var up_a: Dictionary = m_up["ships"][SHIP_A]
	_check(not str(up_a.get("look_bake", "")).is_empty(), "upgraded manifest records look_bake")
	_check(FileAccess.file_exists(gen_v3.path_join("shields/%s.res" % SHIP_A)), "upgraded cache generated gen/shields/%s.res" % SHIP_A)
	var up_scn_path := gen_v3.path_join("ships/%s.scn" % SHIP_A)
	var up_deps := "\n".join(ResourceLoader.get_dependencies(up_scn_path)) + "\n"
	var deps_ok := true
	for tf in up_a.get("tex", []):
		if not (("/%s\n" % str(tf)) in up_deps):
			deps_ok = false
	_check(deps_ok and not (up_a.get("tex", []) as Array).is_empty(),
		"in-place upgraded scene keeps all %d pool textures as external ExtResources (no inlining)" % (up_a.get("tex", []) as Array).size())
	var ps_up := ResourceLoader.load(up_scn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var r_up := ps_up.instantiate() as Node3D
	_check(r_up.has_meta("look_baked_ver") and int(r_up.get_meta("look_baked_ver")) == LOOK.LOOK_BAKE_VER
		and r_up.has_meta("fx_rooms_separated") and bool(r_up.get_meta("fx_rooms_separated")),
		"in-place upgraded scene carries look_baked_ver and fx_rooms_separated")
	r_up.free()

	# Step D: second V4 run is 100% warm no-op
	var warm_log := _run_builder(ships_dir, gen_v3)
	_check(not ("[assets] A4 ship " in warm_log) and not ("[assets] V4 upgrade " in warm_log),
		"second V4 run is a 100% warm no-op")

	# Step D2 (Opus B1 end-to-end): editing a faction detail PNG triggers offline V4 look upgrade while
	# runtime LOOK.is_hull_baked() remains valid (export-invariant look_config_hash).
	var detail_e2e := scratch.path_join("detail_e2e")
	DirAccess.make_dir_recursive_absolute(detail_e2e)
	for fac_d: String in LOOK.DETAIL_FACTIONS:
		for suf: String in ["_grain.png", "_n.png"]:
			var sp := LOOK.DETAIL_DIR + fac_d + suf
			if FileAccess.file_exists(sp):
				var df := FileAccess.open(detail_e2e.path_join(fac_d + suf), FileAccess.WRITE)
				df.store_buffer(FileAccess.get_file_as_bytes(sp))
				df.close()
	var warm_detail_log := _run_builder(ships_dir, gen_v3, {}, ["--detail", detail_e2e])
	_check(not ("[assets] V4 upgrade " in warm_detail_log) and not ("[assets] A4 ship " in warm_detail_log),
		"matching detail PNG copy keeps V4 cache warm with zero upgrades")
	var mod_grain := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	mod_grain.fill(Color(0.54, 0.51, 0.49, 0.25))
	var mgf := FileAccess.open(detail_e2e.path_join("voidsworn_grain.png"), FileAccess.WRITE)
	mgf.store_buffer(mod_grain.save_png_to_buffer())
	mgf.close()
	var edited_detail_log := _run_builder(ships_dir, gen_v3, {}, ["--detail", detail_e2e])
	var m_detail := _read_manifest(gen_v3)
	var expected_edited_sig := BUILDER._expected_look_sig({"fac": "sunward", "fit_detail": true}, detail_e2e)
	_check(("[assets] V4 upgrade %s (look)" % SHIP_A) in edited_detail_log
		and not ("[assets] A4 ship %s" % SHIP_A) in edited_detail_log
		and str(m_detail["ships"][SHIP_A].get("look_bake", "")) == expected_edited_sig,
		"editing voidsworn_grain.png triggers offline V4 look re-bake without GLB re-import")
	var ps_detail := ResourceLoader.load(up_scn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var r_detail := ps_detail.instantiate() as Node3D
	var mat_detail := _find_mat_by_name(r_detail, "v4_ext_hull")
	_check(mat_detail != null and LOOK.is_hull_baked(mat_detail, "sunward"),
		"scene baked with modified detail PNG still passes runtime LOOK.is_hull_baked() (PCK invariant)")
	r_detail.free()
	# Restore gen_v3 against canonical detail maps before Step E backup recovery tests
	_run_builder(ships_dir, gen_v3)

	# Step E: .bak crash recovery (both direct recover_backup() and automatic recovery during builder run)
	var snap_keys := snapshots.keys()
	var bak_tex := tex_dir.path_join(str(snap_keys[0]))
	var bak_tex_bytes := FileAccess.get_file_as_bytes(bak_tex)
	_check(DirAccess.rename_absolute(bak_tex, bak_tex + ".bak") == OK and not FileAccess.file_exists(bak_tex),
		"simulated crash gap: moved pool texture to .bak")
	_check(BUILDER.recover_backup(bak_tex) and FileAccess.file_exists(bak_tex)
		and not FileAccess.file_exists(bak_tex + ".bak")
		and FileAccess.get_file_as_bytes(bak_tex) == bak_tex_bytes,
		"BUILDER.recover_backup restored missing pool texture from .bak byte-for-byte")
	var bak_tex2 := tex_dir.path_join(str(snap_keys[1]))
	var bak_tex2_bytes := FileAccess.get_file_as_bytes(bak_tex2)
	var bak_scn_bytes := FileAccess.get_file_as_bytes(up_scn_path)
	_check(DirAccess.rename_absolute(bak_tex2, bak_tex2 + ".bak") == OK
		and DirAccess.rename_absolute(up_scn_path, up_scn_path + ".bak") == OK,
		"simulated crash gap: moved second pool texture and .scn to .bak")
	var rec_log := _run_builder(ships_dir, gen_v3)
	_check(FileAccess.file_exists(bak_tex2) and not FileAccess.file_exists(bak_tex2 + ".bak")
		and FileAccess.get_file_as_bytes(bak_tex2) == bak_tex2_bytes
		and FileAccess.file_exists(up_scn_path) and not FileAccess.file_exists(up_scn_path + ".bak")
		and FileAccess.get_file_as_bytes(up_scn_path) == bak_scn_bytes
		and not ("[assets] A4 ship " in rec_log),
		"builder recovered both .res.bak and .scn.bak automatically without GLB re-import")

	# Step F: soft shield bake failure in _upgrade_ship_v4_in_place (no hard failure, no infinite retry loop)
	var soft_ships := scratch.path_join("ships_soft")
	var soft_gen := scratch.path_join("gen_soft")
	DirAccess.make_dir_recursive_absolute(soft_ships)
	DirAccess.make_dir_recursive_absolute(soft_gen)
	_write_ship_c_interior_only(soft_ships)
	var sm_f := FileAccess.open(soft_ships.path_join("manifest.json"), FileAccess.WRITE)
	sm_f.store_string(JSON.stringify({"ships": {SHIP_C: {"faction": "meridian", "cls": "Frigate", "files": {SHIP_C + ".glb": {}}}}}))
	sm_f.close()
	var seed_soft := FileAccess.open(soft_gen.path_join("manifest.json"), FileAccess.WRITE)
	seed_soft.store_string(JSON.stringify({"version": BUILDER.GEN_VERSION, "complete": true,
		"hulls": {}, "hi": {}, "rocks": {}, "sky": "", "ships": {}}))
	seed_soft.close()
	_run_builder(soft_ships, soft_gen, {"VS_BAKE_LOOK_V4": "0", "VS_BAKE_SHIELDS_V4": "0"})
	var soft_up_log := _run_builder(soft_ships, soft_gen)
	var m_soft := _read_manifest(soft_gen)
	var row_c: Dictionary = m_soft.get("ships", {}).get(SHIP_C, {})
	_check(bool(m_soft.get("complete", false)) and not row_c.has("shield")
		and bool(row_c.get("shield_skipped", false)) and not str(row_c.get("look_bake", "")).is_empty()
		and ("shield:skipped" in soft_up_log),
		"in-place V4 upgrade treats failed shield bake softly without breaking manifest completion")
	var soft_warm_log := _run_builder(soft_ships, soft_gen)
	_check(not ("[assets] V4 upgrade " in soft_warm_log) and not ("[assets] A4 ship " in soft_warm_log),
		"subsequent V4 run after soft shield skip is a warm no-op (no infinite retry loop)")


func _test_parallel_stage_in_and_prefetch(scn_a: String, _scn_b: String) -> void:
	print("--- Section 5: Main-thread parallel StageIn + battle.gd paint prime, cancel, and prefetch ---")
	var conc := STAGE_IN.paint_prime_concurrency()
	_check(conc >= STAGE_IN.PAINT_PRIME_MIN and conc <= STAGE_IN.PAINT_PRIME_MAX,
		"paint_prime_concurrency is bounded in [4, 6] (got %d)" % conc)

	var fmts := [
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TEX_UV2,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_COLOR,
	]

	# 5.0 Real bake_paint_prime() serial unit test (single joined task -> zero headless DummyRenderer RID races)
	var serial_stage := STAGE_IN.new()
	var serial_mat := StandardMaterial3D.new()
	serial_mat.emission_enabled = true
	var serial_mi := MeshInstance3D.new()
	var serial_tri := STAGE_IN._triangle(int(fmts[0]))
	serial_tri.surface_set_material(0, serial_mat)
	serial_mi.mesh = serial_tri
	_check(not serial_stage.queue_paint_prime(serial_mi, 0, serial_mat), "serial bake_paint_prime job queued")
	var serial_work := serial_stage.take_paint_prime()
	_check(not serial_work.is_empty(), "take_paint_prime returned serial job for real bake_paint_prime()")
	var serial_tid := WorkerThreadPool.add_task(STAGE_IN.bake_paint_prime.bind(serial_work), true, "serial paint prime check")
	var serial_err := WorkerThreadPool.wait_for_task_completion(serial_tid)
	serial_stage.finish_paint_prime(str(serial_work["key"]))
	_check(serial_err == OK and serial_stage.paint_surface_ready(serial_mi, 0, serial_mat),
		"real StageIn.bake_paint_prime() completed cleanly on a serial worker task")
	serial_mi.free()

	# Under headless DummyRenderer, concurrent RenderingServer mesh/shader allocations from multiple worker
	# threads race on non-thread-safe DummyRenderer RID owners. Exercise parallel WorkerThreadPool dispatch,
	# concurrency cap, cancellation, join, and look_shader_sigs bookkeeping with a CPU-only worker stub.
	var is_headless := DisplayServer.get_name() == "headless"
	var stub_mu := Mutex.new()
	var stub_state := {"in_flight": 0, "peak": 0, "done": []}
	var make_stub_worker := func(delay_us: int) -> Callable:
		return func(work: Dictionary) -> void:
			stub_mu.lock()
			stub_state["in_flight"] = int(stub_state["in_flight"]) + 1
			stub_state["peak"] = maxi(int(stub_state["peak"]), int(stub_state["in_flight"]))
			stub_mu.unlock()
			if delay_us > 0:
				OS.delay_usec(delay_us)
			stub_mu.lock()
			stub_state["in_flight"] = int(stub_state["in_flight"]) - 1
			(stub_state["done"] as Array).append(str(work["key"]))
			stub_mu.unlock()

	# 5a. Bounded concurrent WorkerThreadPool queue + full drain + confirmed join before priming
	var stage := STAGE_IN.new()
	if is_headless:
		stage.paint_prime_worker = make_stub_worker.call(4000)
	var test_meshes: Array = []
	var mats: Array = []
	for idx in 6:
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx % 2 == 1)
		m.ao_enabled = (idx >= 3)
		var mi := MeshInstance3D.new()
		var tri := STAGE_IN._triangle(int(fmts[idx]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		test_meshes.append(mi)
		mats.append(m)
		var already := stage.queue_paint_prime(mi, 0, m)
		_check(not already, "cold paint job %d queued" % idx)
	_check(stage.paint_prime_pending_count() == 6 and stage._primed_paint.is_empty(),
		"6 distinct cold paint jobs queued and zero marked primed before worker join")
	stage.pump_paint_primes()
	var active_now := stage.paint_prime_active_count()
	_check(active_now <= conc, "active paint prime tasks stay within concurrency cap (%d <= %d)" % [active_now, conc])
	stage.drain_paint_primes()
	_check(stage.paint_prime_active_count() == 0 and stage.paint_prime_pending_count() == 0,
		"drain_paint_primes completed all 6 jobs cleanly")
	if is_headless:
		_check((stub_state["done"] as Array).size() == 6 and int(stub_state["peak"]) <= conc,
			"parallel worker pool ran all 6 jobs within cap (peak=%d <= %d)" % [int(stub_state["peak"]), conc])
	var all_primed := true
	for idx in 6:
		if not stage.paint_surface_ready(test_meshes[idx], 0, mats[idx]):
			all_primed = false
	_check(all_primed, "all 6 concurrently primed shader/layout pairs are marked ready after confirmed join")

	# 5b. Actual battle.gd _setup_ship_paint() -> _prime_ship_paint() main-thread parallel sibling dispatch
	var sv := SHIP_VIEW.new()
	sv.fac = "glasswrights"
	for idx in 6:
		var mi := MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx % 2 == 1)
		m.ao_enabled = (idx >= 2)
		m.roughness = 0.2 + 0.1 * idx
		var tri := STAGE_IN._triangle(int(fmts[idx]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		sv.add_child(mi)
		sv.meshes.append(mi)
	sv._end_pending = true
	var battle := BattlePaintProbe.new()
	battle.ship = sv
	battle.stage.parallel_paint_override = 1
	if is_headless:
		battle.stage.paint_prime_worker = make_stub_worker.call(2000)
	battle._ls = {"frames": 0, "worst_stretch": 0}
	battle._ls_t = Time.get_ticks_usec()
	get_root().add_child(battle)
	var seen := {}
	var ok_battle := await battle._setup_ship_paint(sv, battle._build_gen, seen, true)
	var all_bound := true
	var all_sigs_seen := true
	for mi: MeshInstance3D in sv.meshes:
		var ov := mi.get_surface_override_material(0)
		if ov == null:
			all_bound = false
		elif not seen.has(STAGE_IN._warm_material_key(ov)):
			all_sigs_seen = false
	_check(ok_battle and all_bound and not battle.bound_too_soon and not battle.primed_before_join,
		"actual battle._setup_ship_paint primed and bound all 6 cold surfaces safely after worker join")
	_check(battle.prime_calls <= 2 and battle._paint_tid < 0 and battle.stage.paint_prime_pending_count() == 0,
		"battle._prime_ship_paint completed 6 cold surfaces in %d parallel main-thread rounds (vs 6 serial)" % battle.prime_calls)
	_check(all_sigs_seen and seen.size() >= 4
		and battle.paint_block_yields == battle.prime_calls
		and battle.post_prime_forced_yields == 0,
		"worker-primed sibling shaders recorded into look_shader_sigs (%d sigs, %d extra forced frames)" % [seen.size(), battle.post_prime_forced_yields])

	# 5b2. Multi-round parallel priming (conc + 2 distinct cold surfaces -> guaranteed 2 rounds on every CPU count)
	var multi_count := conc + 2
	var sv_multi := SHIP_VIEW.new()
	sv_multi.fac = "glasswrights"
	for idx in multi_count:
		var mi := MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx % 2 == 1)
		m.ao_enabled = (((idx >> 1) & 1) == 1)
		m.roughness = 0.2 + 0.08 * idx
		var tri := STAGE_IN._triangle(int(fmts[idx % fmts.size()]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		sv_multi.add_child(mi)
		sv_multi.meshes.append(mi)
	sv_multi._end_pending = true
	var battle_multi := BattlePaintProbe.new()
	battle_multi.ship = sv_multi
	battle_multi.stage.parallel_paint_override = 1
	if is_headless:
		battle_multi.stage.paint_prime_worker = make_stub_worker.call(1500)
	battle_multi._ls = {"frames": 0, "worst_stretch": 0}
	battle_multi._ls_t = Time.get_ticks_usec()
	get_root().add_child(battle_multi)
	var seen_multi := {}
	var ok_multi := await battle_multi._setup_ship_paint(sv_multi, battle_multi._build_gen, seen_multi, true)
	var all_multi_bound := true
	for mi: MeshInstance3D in sv_multi.meshes:
		var ov := mi.get_surface_override_material(0)
		if ov == null or not seen_multi.has(STAGE_IN._warm_material_key(ov)):
			all_multi_bound = false
	_check(ok_multi and all_multi_bound and battle_multi.prime_calls == 2
		and battle_multi.paint_block_yields == 2
		and battle_multi.post_prime_forced_yields == 0 and battle_multi.stage.paint_prime_pending_count() == 0,
		"multi-round parallel paint (%d surfaces, %d rounds) finished with 0 extra forced frames" % [multi_count, battle_multi.prime_calls])

	# 5b3. Deterministic slow-sibling timing:
	#   (a) mi1 finishes after round 1 and before round 2 setup_look; mi2 finishes after the pre-setup_look drain
	#       and before paint_surface_ready checks it inside round 2 setup_look (mi3 follows so any sig miss yields).
	var sv_late := SHIP_VIEW.new()
	sv_late.fac = "glasswrights"
	var late_mats: Array = []
	for idx in 4:
		var mi := MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx % 2 == 1)
		m.ao_enabled = (idx >= 2)
		m.roughness = 0.25 + 0.1 * idx
		var tri := STAGE_IN._triangle(int(fmts[idx]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		sv_late.add_child(mi)
		sv_late.meshes.append(mi)
		late_mats.append(LOOK.hull(m, sv_late.fac, true))
	sv_late._end_pending = true
	var late_stage := LateSiblingStage.new()
	late_stage.parallel_paint_override = 1
	var key0 := "%s:%d" % [STAGE_IN._warm_material_key(late_mats[0]), sv_late.meshes[0].mesh.surface_get_format(0)]
	var key1 := "%s:%d" % [STAGE_IN._warm_material_key(late_mats[1]), sv_late.meshes[1].mesh.surface_get_format(0)]
	var key2 := "%s:%d" % [STAGE_IN._warm_material_key(late_mats[2]), sv_late.meshes[2].mesh.surface_get_format(0)]
	var key3 := "%s:%d" % [STAGE_IN._warm_material_key(late_mats[3]), sv_late.meshes[3].mesh.surface_get_format(0)]
	var sig0 := STAGE_IN._warm_material_key(late_mats[0])
	var sig1 := STAGE_IN._warm_material_key(late_mats[1])
	var sig2 := STAGE_IN._warm_material_key(late_mats[2])
	var sig3 := STAGE_IN._warm_material_key(late_mats[3])
	var gate_late := Semaphore.new()
	late_stage.paint_prime_worker = func(work: Dictionary) -> void:
		if str(work["key"]) == key2:
			gate_late.wait()
	late_stage.finish_paint_prime(key0)
	late_stage.finish_paint_prime(key3)
	late_stage.queue_paint_prime(sv_late.meshes[1], 0, late_mats[1])
	late_stage.queue_paint_prime(sv_late.meshes[2], 0, late_mats[2])
	late_stage.pump_paint_primes(2)
	var tid1 := int(late_stage._active_paint_tasks[key1]["tid"])
	var tid2 := int(late_stage._active_paint_tasks[key2]["tid"])
	var wait_late_t0 := Time.get_ticks_msec()
	while not WorkerThreadPool.is_task_completed(tid1) and Time.get_ticks_msec() - wait_late_t0 < 2000:
		OS.delay_usec(100)
	var watchdog_late := GateWatchdog.new()
	late_stage.release_watchdog = watchdog_late
	late_stage.release_tid = tid2
	var battle_late := BattlePaintProbe.new()
	battle_late.stage = late_stage
	battle_late.ship = sv_late
	battle_late.prime_calls = 1
	battle_late._ls = {"frames": 0, "worst_stretch": 0}
	battle_late._ls_t = Time.get_ticks_usec()
	get_root().add_child(battle_late)
	watchdog_late.arm(self, 2.0, gate_late,
		func() -> bool: return late_stage.released,
		func() -> void:
			late_stage.release_watchdog = null
			if is_instance_valid(battle_late):
				battle_late.stop_build())
	var seen_late := {sig0: true, sig3: true}
	var ok_late := await battle_late._setup_ship_paint(sv_late, battle_late._build_gen, seen_late, true)
	watchdog_late.disarm()
	if not late_stage.released:
		watchdog_late.release_gate()
		late_stage.drain_paint_primes()
	if watchdog_late.timed_out:
		SHIP_VIEW.drain_build()
	var late_all_bound := true
	for mi: MeshInstance3D in sv_late.meshes:
		if mi.get_surface_override_material(0) == null:
			late_all_bound = false
	_check(not watchdog_late.timed_out and late_stage.released,
		"slow-sibling pre-setup drain released gate_late within watchdog budget")
	_check(ok_late and late_all_bound
		and seen_late.has(sig1) and seen_late.has(sig2)
		and battle_late.prime_calls == 1 and battle_late.paint_block_yields == 0
		and late_stage.blocked_events.is_empty() and battle_late.post_prime_forced_yields == 0
		and late_stage.paint_prime_pending_count() == 0 and late_stage.take_completed_paint_sigs().is_empty(),
		"slow siblings finishing before and during round 2 setup_look record sigs with 0 extra forced frames")

	#   (b) Sibling still in flight when setup_look reaches its surface waits cleanly without premature bind or sig-miss yield.
	var sv_flight := SHIP_VIEW.new()
	sv_flight.fac = "glasswrights"
	var flight_mats: Array = []
	for idx in 3:
		var mi := MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx == 1)
		m.ao_enabled = (idx == 2)
		m.roughness = 0.3 + 0.1 * idx
		var tri := STAGE_IN._triangle(int(fmts[idx]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		sv_flight.add_child(mi)
		sv_flight.meshes.append(mi)
		flight_mats.append(LOOK.hull(m, sv_flight.fac, true))
	sv_flight._end_pending = true
	var battle_flight := BattlePaintProbe.new()
	battle_flight.ship = sv_flight
	battle_flight.stage.parallel_paint_override = 1
	var gate_flight := Semaphore.new()
	var f_key0 := "%s:%d" % [STAGE_IN._warm_material_key(flight_mats[0]), sv_flight.meshes[0].mesh.surface_get_format(0)]
	var f_key1 := "%s:%d" % [STAGE_IN._warm_material_key(flight_mats[1]), sv_flight.meshes[1].mesh.surface_get_format(0)]
	var f_key2 := "%s:%d" % [STAGE_IN._warm_material_key(flight_mats[2]), sv_flight.meshes[2].mesh.surface_get_format(0)]
	var f_sig0 := STAGE_IN._warm_material_key(flight_mats[0])
	var f_sig1 := STAGE_IN._warm_material_key(flight_mats[1])
	var f_sig2 := STAGE_IN._warm_material_key(flight_mats[2])
	battle_flight.stage.paint_prime_worker = func(work: Dictionary) -> void:
		if str(work["key"]) == f_key1:
			gate_flight.wait()
	battle_flight.stage.finish_paint_prime(f_key0)
	battle_flight.stage.finish_paint_prime(f_key2)
	battle_flight.stage.queue_paint_prime(sv_flight.meshes[1], 0, flight_mats[1])
	battle_flight.stage.pump_paint_primes(1)
	var f_tid1 := int(battle_flight.stage._active_paint_tasks[f_key1]["tid"])
	var flight_state := {
		"blocked_surface_reached": false,
		"released": false,
		"unbound_while_in_flight": false,
	}
	var watchdog_flight := GateWatchdog.new()
	battle_flight.on_forced_yield = func(blocked_paint: bool, blocked_info: Dictionary) -> void:
		if not blocked_paint:
			return
		if blocked_info.get("mi") != sv_flight.meshes[1] or int(blocked_info.get("surface", -1)) != 0 \
				or str(blocked_info.get("key", "")) != f_key1:
			return
		flight_state["blocked_surface_reached"] = true
		if not bool(flight_state["released"]):
			flight_state["released"] = true
			flight_state["unbound_while_in_flight"] = (sv_flight.meshes[1].get_surface_override_material(0) == null)
			watchdog_flight.release_gate()
			var t0 := Time.get_ticks_msec()
			while not WorkerThreadPool.is_task_completed(f_tid1) and Time.get_ticks_msec() - t0 < 2000:
				OS.delay_usec(100)
	battle_flight.prime_calls = 1
	battle_flight._ls = {"frames": 0, "worst_stretch": 0}
	battle_flight._ls_t = Time.get_ticks_usec()
	get_root().add_child(battle_flight)
	watchdog_flight.arm(self, 2.0, gate_flight,
		func() -> bool: return bool(flight_state["released"]),
		func() -> void:
			if is_instance_valid(battle_flight):
				battle_flight.stop_build())
	var seen_flight := {f_sig0: true, f_sig2: true}
	var ok_flight := await battle_flight._setup_ship_paint(sv_flight, battle_flight._build_gen, seen_flight, true)
	watchdog_flight.disarm()
	if not bool(flight_state["released"]):
		watchdog_flight.release_gate()
		battle_flight.stage.drain_paint_primes()
	if watchdog_flight.timed_out:
		SHIP_VIEW.drain_build()
	var flight_all_bound := true
	for mi: MeshInstance3D in sv_flight.meshes:
		if mi.get_surface_override_material(0) == null:
			flight_all_bound = false
	var flight_stage := battle_flight.stage as PaintProbeStage
	_check(not watchdog_flight.timed_out and bool(flight_state["blocked_surface_reached"])
		and bool(flight_state["released"]) and bool(flight_state["unbound_while_in_flight"])
		and flight_stage != null and not flight_stage.blocked_events.is_empty()
		and str(flight_stage.blocked_events[0]["key"]) == f_key1,
		"in-flight sibling reached blocked surface (mi1) while unbound before releasing worker gate")
	_check(ok_flight and flight_all_bound and seen_flight.has(f_sig1)
		and battle_flight.prime_calls == 1 and battle_flight.paint_block_yields >= 1
		and battle_flight.post_prime_forced_yields == 0
		and battle_flight.stage.paint_prime_pending_count() == 0,
		"in-flight sibling waits safely until join and binds remaining surfaces with 0 extra forced frames")

	# 5c. Actual battle.gd mid-flight cancellation (stop_build during _prime_ship_paint)
	var sv_cancel := SHIP_VIEW.new()
	sv_cancel.fac = "meridian"
	for idx in 6:
		var mi := MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx % 2 == 0)
		m.ao_enabled = (idx >= 1)
		m.metallic = 0.15 * idx
		var tri := STAGE_IN._triangle(int(fmts[idx]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		sv_cancel.add_child(mi)
		sv_cancel.meshes.append(mi)
	sv_cancel._end_pending = true
	var battle_c := BattlePaintProbe.new()
	battle_c.ship = sv_cancel
	battle_c.stage.parallel_paint_override = 1
	if is_headless:
		battle_c.stage.paint_prime_worker = make_stub_worker.call(15000)
	battle_c.cancel_on_prime = true
	battle_c._ls = {"frames": 0, "worst_stretch": 0}
	battle_c._ls_t = Time.get_ticks_usec()
	get_root().add_child(battle_c)
	var ok_cancel := await battle_c._setup_ship_paint(sv_cancel, battle_c._build_gen, {}, true)
	_check(not ok_cancel and battle_c._paint_tid < 0
		and battle_c.stage.paint_prime_active_count() == 0
		and battle_c.stage.paint_prime_pending_count() == 0
		and battle_c.stage._primed_paint.is_empty()
		and battle_c.stage.take_completed_paint_sigs().is_empty(),
		"battle.stop_build() mid-prime cancelled cleanly with zero keys falsely marked primed")
	SHIP_VIEW.drain_build()
	_check(SHIP_VIEW.retired_build_count() == 0, "zero dangling retired tasks after battle mid-prime cancel + drain")

	battle.free()
	battle_multi.free()
	battle_late.free()
	battle_flight.free()
	battle_c.free()
	for mi in test_meshes:
		(mi as Node).free()
	sv.free()
	sv_multi.free()
	sv_late.free()
	sv_flight.free()
	sv_cancel.free()

	# 5d. Threaded ship scene prefetch + collection + retirement + single-ownership race regression (Astra R2)
	# First verify real baked ship scene prefetch serially (zero concurrent headless DummyRenderer RID races).
	var stage_real := STAGE_IN.new()
	var pf_real: Array[String] = stage_real.prefetch_ship_scenes([scn_a, scn_a])
	_check(pf_real.size() == 1, "prefetch_ship_scenes deduplicated real ship scene %s" % SHIP_A)
	var ps_a := SHIP_VIEW.collect_prefetched_scene(scn_a)
	_check(ps_a != null and ps_a is PackedScene and not SHIP_VIEW.has_prefetched_scene(scn_a)
		and not SHIP_VIEW.has_retired_load(scn_a),
		"collect_prefetched_scene returned valid PackedScene for %s with clean ownership" % SHIP_A)
	stage_real.stop()

	# Exercise concurrent multi-scene prefetch, stop/retire, cancel->re-request->reap_build single-ownership,
	# and shutdown drain on lightweight Node3D PackedScenes (real ResourceLoader threaded load, zero DummyRenderer races).
	var pf_dir := scratch.path_join("prefetch")
	DirAccess.make_dir_recursive_absolute(pf_dir)
	var pf_1 := pf_dir.path_join("pf_1.scn")
	var pf_2 := pf_dir.path_join("pf_2.scn")
	var pf_3 := pf_dir.path_join("pf_3.scn")
	var pf_4 := pf_dir.path_join("pf_4.scn")
	var pf_5 := pf_dir.path_join("pf_5.scn")
	_write_dummy_scene(pf_1, "Pf1")
	_write_dummy_scene(pf_2, "Pf2")
	_write_dummy_scene(pf_3, "Pf3")
	_write_dummy_scene(pf_4, "Pf4")
	_write_dummy_scene(pf_5, "Pf5")

	var stage_c := STAGE_IN.new()
	var prefetched: Array[String] = stage_c.prefetch_ship_scenes([pf_1, pf_2, pf_1])
	_check(prefetched.size() == 2, "prefetch_ship_scenes deduplicated and requested 2 distinct scenes (got %d)" % prefetched.size())
	var ps_1 := SHIP_VIEW.collect_prefetched_scene(pf_1)
	_check(ps_1 != null and ps_1 is PackedScene, "collect_prefetched_scene returned valid PackedScene for pf_1")
	stage_c.stop()
	SHIP_VIEW.drain_build()
	_check(SHIP_VIEW.retired_build_count() == 0 and not SHIP_VIEW.has_prefetched_scene(pf_2)
		and not SHIP_VIEW.has_retired_load(pf_2),
		"stage.stop() retired remaining prefetched scene cleanly")

	# Astra R2 regression: cancel (retire_prefetched_scenes) -> immediate re-request (prefetch_ship_scenes) -> reap_build()
	var started_3 := SHIP_VIEW.prefetch_ship_scenes([pf_3])
	_check(started_3.size() == 1 and SHIP_VIEW.has_prefetched_scene(pf_3), "pf_3 prefetched before cancel")
	SHIP_VIEW.retire_prefetched_scenes([pf_3])
	var re_3 := SHIP_VIEW.prefetch_ship_scenes([pf_3])
	SHIP_VIEW.reap_build()
	_check(not SHIP_VIEW.has_retired_load(pf_3) and (re_3 == [pf_3] or ResourceLoader.has_cached(pf_3)),
		"cancel -> immediate re-request -> reap_build leaves zero retired ownership conflict on pf_3")
	var ps_3 := SHIP_VIEW.collect_prefetched_scene(pf_3)
	_check(ps_3 != null and ps_3 is PackedScene and not SHIP_VIEW.has_prefetched_scene(pf_3)
		and not SHIP_VIEW.has_retired_load(pf_3),
		"collect_prefetched_scene succeeded cleanly after cancel + immediate re-request on pf_3")

	# Deterministic in-flight overlap: pf_4 is in _retired_loads when prefetch_ship_scenes re-claims it before reap_build().
	_check(ResourceLoader.load_threaded_request(pf_4, "", false) == OK, "started raw threaded load for pf_4")
	SHIP_VIEW.retire_build([pf_4], [])
	_check(SHIP_VIEW.has_retired_load(pf_4) and not SHIP_VIEW.has_prefetched_scene(pf_4),
		"pf_4 is queued in _retired_loads before re-request")
	var adopted_4 := SHIP_VIEW.prefetch_ship_scenes([pf_4])
	_check(adopted_4 == [pf_4] and not SHIP_VIEW.has_retired_load(pf_4) and SHIP_VIEW.has_prefetched_scene(pf_4),
		"prefetch_ship_scenes adopted retired threaded load without duplicate request and cleared _retired_loads")
	var wait_t0 := Time.get_ticks_msec()
	while ResourceLoader.load_threaded_get_status(pf_4) == ResourceLoader.THREAD_LOAD_IN_PROGRESS \
			and Time.get_ticks_msec() - wait_t0 < 2000:
		OS.delay_usec(1000)
	# Also exercise reap_build()'s single-ownership guard directly while pf_4 is THREAD_LOAD_LOADED in _prefetched_loads.
	SHIP_VIEW._retired_loads.append(pf_4)
	SHIP_VIEW.reap_build()
	_check(not SHIP_VIEW.has_retired_load(pf_4) and SHIP_VIEW.has_prefetched_scene(pf_4)
		and ResourceLoader.load_threaded_get_status(pf_4) == ResourceLoader.THREAD_LOAD_LOADED,
		"reap_build never steals a live _prefetched_loads entry and preserves THREAD_LOAD_LOADED for collection")
	var ps_4 := SHIP_VIEW.collect_prefetched_scene(pf_4)
	_check(ps_4 != null and ps_4 is PackedScene and not SHIP_VIEW.has_prefetched_scene(pf_4)
		and not SHIP_VIEW.has_retired_load(pf_4),
		"collect_prefetched(pf_4) succeeded cleanly after reap_build()")

	# Shutdown drain_build() also cleans any remaining _prefetched_loads, and _free_inst handles non-node payloads safely.
	var started_5 := SHIP_VIEW.prefetch_ship_scenes([pf_5])
	_check(started_5 == [pf_5] and SHIP_VIEW.has_prefetched_scene(pf_5), "pf_5 prefetched for shutdown drain test")
	SHIP_VIEW.drain_build()
	_check(not SHIP_VIEW.has_prefetched_scene(pf_5) and SHIP_VIEW.retired_build_count() == 0,
		"drain_build() cleanly retired and drained remaining _prefetched_loads")
	SHIP_VIEW._free_inst({})
	SHIP_VIEW._free_inst({"out": []})
	SHIP_VIEW._free_inst({"out": ["debris_data"]})
	var tmp_inst := Node.new()
	SHIP_VIEW._free_inst({"out": [tmp_inst]})
	_check(not is_instance_valid(tmp_inst), "ShipView._free_inst frees unparented Node and ignores non-node payloads")


func _test_meridian_f0_lift_v4_pool(gen_dir: String) -> void:
	print("--- Section 5b: Meridian (hegemony) F0-lift BC7 pool bake + zero look_raw VRAM pin ---")
	var res_gen_abs := ProjectSettings.globalize_path("res://gen")
	var res_gen_existed_before := DirAccess.dir_exists_absolute(res_gen_abs)
	var res_gen_entries_before: PackedStringArray = PackedStringArray()
	if res_gen_existed_before:
		var da_before := DirAccess.open(res_gen_abs)
		if da_before != null:
			res_gen_entries_before = da_before.get_files()
			res_gen_entries_before.append_array(da_before.get_directories())
			res_gen_entries_before.sort()
	BUILDER.library_only = true
	var b := BUILDER.new()
	BUILDER.library_only = false
	b.gen_root = gen_dir
	b.detail_dir = LOOK.DETAIL_DIR
	b.shared_tex = true
	var aimg := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	var dark_steel := Color(0.015, 0.018, 0.022).linear_to_srgb()
	var paint_col := Color(0.03, 0.03, 0.03).linear_to_srgb()
	for y in 8:
		for x in 8:
			aimg.set_pixel(x, y, dark_steel if x < 4 else paint_col)
	var mimg := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	for y in 8:
		for x in 8:
			mimg.set_pixel(x, y, Color(1.0, 0.55, 0.95 if x < 4 else 0.05))
	var pre_alb := b._pooled(aimg.duplicate(), false)
	var pre_met := b._pooled(mimg.duplicate(), false)
	_check(pre_alb != null and pre_met != null, "seeded Meridian pre-lift pool textures")
	var pre_alb_file := pre_alb.resource_path.get_file()
	var pre_met_file := pre_met.resource_path.get_file()

	var scene := Node3D.new()
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color.WHITE
	mat.albedo_texture = pre_alb
	mat.metallic = 1.0
	mat.metallic_texture = pre_met
	mat.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	mat.metallic_specular = 0.5
	mat.set_meta("extras", {"authored_look": 1})
	mesh.material = mat
	mi.mesh = mesh
	scene.add_child(mi)

	var used_tex := {pre_alb_file: true, pre_met_file: true}
	var spec := {"fac": "hegemony", "cls": "frigate", "bake_look": true, "fit_detail": false}
	var ok: bool = b._bake_scene_v4_look(scene, "H_TEST_4125", spec, used_tex)
	_check(ok, "Meridian _bake_scene_v4_look succeeded in pool mode")
	var pool_dir := gen_dir.path_join("tex") + "/"
	var lifted_tex := mat.albedo_texture
	_check(lifted_tex != null and not lifted_tex.resource_path.is_empty() and lifted_tex.resource_path.begins_with(pool_dir),
		"baked Meridian lifted albedo_texture is pooled inside gen/tex/ (got '%s')" % (lifted_tex.resource_path if lifted_tex != null else "null"))
	var lifted_img := lifted_tex.get_image() if lifted_tex != null else null
	_check(lifted_img != null and lifted_img.is_compressed(),
		"baked Meridian lifted albedo_texture is GPU-compressed BC7 (compressed=%s)" % str(lifted_img != null and lifted_img.is_compressed()))
	var lifted_file := lifted_tex.resource_path.get_file() if lifted_tex != null else ""
	_check(not lifted_file.is_empty() and lifted_file != pre_alb_file and used_tex.has(lifted_file),
		"baked Meridian lifted texture '%s' is registered in used_tex" % lifted_file)
	_check(not used_tex.has(pre_alb_file),
		"replaced pre-lift Meridian texture '%s' is pruned from used_tex when unreferenced" % pre_alb_file)
	var raw_meta: Variant = mat.get_meta("look_raw") if mat.has_meta("look_raw") else {}
	_check(raw_meta is Dictionary and not (raw_meta as Dictionary).has("at"),
		"baked Meridian look_raw does not pin pre-lift albedo_texture in VRAM")
	if lifted_img != null:
		var check_img := lifted_img.duplicate() as Image
		if check_img.is_compressed():
			check_img.decompress()
		var met_lin: Color = check_img.get_pixel(1, 1).srgb_to_linear()
		var diel_lin: Color = check_img.get_pixel(6, 1).srgb_to_linear()
		_check(maxf(met_lin.r, maxf(met_lin.g, met_lin.b)) >= 0.14 and maxf(diel_lin.r, maxf(diel_lin.g, diel_lin.b)) < 0.05,
			"pooled BC7 Meridian texture preserves metallic F0 lift (%.3f) and dark dielectric (%.3f)" % [
				maxf(met_lin.r, maxf(met_lin.g, met_lin.b)), maxf(diel_lin.r, maxf(diel_lin.g, diel_lin.b))])
	scene.free()
	b.free()
	var res_gen_exists_after := DirAccess.dir_exists_absolute(res_gen_abs)
	if not res_gen_existed_before:
		_check(not res_gen_exists_after, "BUILDER.library_only=true did not create res://gen")
	else:
		var res_gen_entries_after: PackedStringArray = PackedStringArray()
		var da_after := DirAccess.open(res_gen_abs)
		if da_after != null:
			res_gen_entries_after = da_after.get_files()
			res_gen_entries_after.append_array(da_after.get_directories())
			res_gen_entries_after.sort()
		_check(res_gen_exists_after and res_gen_entries_after == res_gen_entries_before,
			"BUILDER.library_only=true did not modify res://gen")


func _run() -> void:
	scratch = OS.get_temp_dir().path_join("vs_pipeline_v4_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var ships_dir := scratch.path_join("ships")
	var gen_dir := scratch.path_join("gen")
	DirAccess.make_dir_recursive_absolute(ships_dir)
	DirAccess.make_dir_recursive_absolute(gen_dir)
	var seed_f := FileAccess.open(gen_dir.path_join("manifest.json"), FileAccess.WRITE)
	seed_f.store_string(JSON.stringify({"version": BUILDER.GEN_VERSION, "complete": true,
		"hulls": {}, "hi": {}, "rocks": {}, "sky": "", "ships": {}}))
	seed_f.close()

	print("--- Section 1: Full V4 build (build_assets.gd --ships-only) ---")
	var glb_a := _write_ship_a(ships_dir)
	_write_ship_b(ships_dir)
	_write_ship_d(ships_dir)
	_write_ships_manifest(ships_dir)
	_run_builder(ships_dir, gen_dir)

	var m := _read_manifest(gen_dir)
	_check(int(m.get("version", 0)) == BUILDER.GEN_VERSION, "manifest version stays GEN_VERSION=%d" % BUILDER.GEN_VERSION)
	var row_a: Dictionary = m.get("ships", {}).get(SHIP_A, {})
	var row_b: Dictionary = m.get("ships", {}).get(SHIP_B, {})
	var row_d: Dictionary = m.get("ships", {}).get(SHIP_D, {})
	_check(int(row_a.get("v", 0)) == BUILDER.GEN_VERSION and int(row_b.get("v", 0)) == BUILDER.GEN_VERSION
		and int(row_d.get("v", 0)) == BUILDER.GEN_VERSION,
		"ship rows record GEN_VERSION=%d" % BUILDER.GEN_VERSION)
	var scn_a := str(row_a.get("res", ""))
	var scn_b := str(row_b.get("res", ""))
	var scn_d := str(row_d.get("res", ""))
	var shield_a := str(row_a.get("shield", ""))
	_check(not str(row_a.get("look_bake", "")).is_empty(), "%s manifest row carries look_bake signature" % SHIP_A)
	_check(not str(row_b.get("look_bake", "")).is_empty(), "%s manifest row carries look_bake signature" % SHIP_B)
	_check(not shield_a.is_empty() and FileAccess.file_exists(shield_a), "%s built gen/shields/%s.res" % [SHIP_A, SHIP_A])
	_check(str(row_a.get("shield_tag", "")) == SHIELD_CACHE.prebake_tag(CAGE.shape_tag(true)),
		"%s shield_tag matches prebake_tag(CAGE.shape_tag(true))" % SHIP_A)
	_check(not row_b.has("shield") and not FileAccess.file_exists(gen_dir.path_join("shields/%s.res" % SHIP_B)),
		"unshielded Chorus ship %s skips shield cage prebake" % SHIP_B)

	var tex_dir := gen_dir.path_join("tex")
	var da := DirAccess.open(tex_dir)
	var tex_files := da.get_files() if da != null else PackedStringArray()
	_check(tex_files.size() >= 3, "gen/tex pool populated (%d files)" % tex_files.size())
	var saw_bc7 := false
	var saw_bc5 := false
	var all_rsrc := true
	for f in tex_files:
		if not f.ends_with(".res"):
			continue
		var tp := tex_dir.path_join(f)
		if BUILDER.is_compressed_res(tp):
			all_rsrc = false
		var tex := ResourceLoader.load(tp, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		var img := tex.get_image() if tex != null else null
		if img != null and img.has_mipmaps():
			if img.get_format() == Image.FORMAT_BPTC_RGBA:
				saw_bc7 = true
			elif img.get_format() == Image.FORMAT_RGTC_RG:
				saw_bc5 = true
	_check(all_rsrc, "every gen/tex/*.res uses uncompressed RSRC format (zero RSCC)")
	_check(saw_bc7 and saw_bc5, "gen/tex/*.res preserves mipmapped BC7 color and BC5 normal formats")

	_test_look_and_ship_view(glb_a, scn_a)
	_test_fragments_and_pilot_parity(ships_dir, scn_d)
	_test_prebaked_shields(gen_dir, scn_a, shield_a)
	_test_inplace_v4_upgrade(ships_dir)
	_test_meridian_f0_lift_v4_pool(gen_dir)
	await _test_parallel_stage_in_and_prefetch(scn_a, scn_b)

	await process_frame
	SHIP_VIEW.clear_static()
	LOOK.clear_static()
	_clear_fx_shield_caches()
	_rm_tree(scratch)

	if fails == 0:
		print("SHIP PIPELINE V4 PASS")
		quit(0)
	else:
		printerr("SHIP PIPELINE V4 FAIL (%d failures)" % fails)
		quit(1)
