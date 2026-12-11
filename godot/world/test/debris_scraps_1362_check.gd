extends SceneTree
# Issue 1362: verifies faction-authentic debris-hex wreck scraps across all 6 factions:
#   - All 18 faction scrap GLBs (6 factions x 3 silhouettes) exist with lossless .glb.import sidecars
#     (gltf/texture_map_mode=1, gltf/embedded_image_handling=3) and pass GLB v2 + lossless PNG binary audit.
#   - Every GLB loads in Godot with zero fallback boxes, lean triangle counts, unit-sphere radius <= 1.01,
#     multi-surface authored PBR StandardMaterial3D materials, and zero script/shader errors.
#   - Faction material invariants: Chorus metal == 0.0 (zero soot), Glasswright metal == 0.0 (zero soot),
#     Eclipse strictly violet-only (R372, zero green dominance, zero gold/orange), Sunward warm ember only,
#     Meridian cool blue only, Hullbreakers dirty-red/salvage.
#   - Faction-matched spawning selects scraps from the active battle's participating factions across all
#     6 factions (plus deterministic fallback to voidsworn/corsair when uninitialized), preserves 4-unit
#     ship clearance, tumbles smoothly in _process(dt), and leaves 0 GPU static leaks after clear_static().

const GUARD := preload("res://tools/ci/check_guard.gd")
const WORLD := preload("res://world/world.gd")
const LIVING := preload("res://world/world_living.gd")
const BV := preload("res://world/blocker_visuals.gd")
const BOARD := preload("res://render/board.gd")
const BL := preload("res://world/board_look.gd")

const PNG_MAGIC := [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
const HS := 10.0
const HW := 17.320508

class StubRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w

class _ErrorLogger extends Logger:
	var count := 0
	var lines: Array[String] = []
	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool,
			kind: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SCRIPT or kind == ERROR_TYPE_SHADER:
			count += 1
			lines.append(code + " " + why)

var failures := 0
var _err_log := _ErrorLogger.new()


func _init() -> void:
	GUARD.arm(self, "debris_scraps_1362_check", 120.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: ", msg)
	else:
		failures += 1
		printerr("  FAIL: ", msg)


func _hw(q: float, r: float) -> Vector3:
	return Vector3(HW * (q + r / 2.0), 0.0, 1.5 * HS * r)


func _import_param(path: String, key: String) -> String:
	var f := FileAccess.open(path + ".import", FileAccess.READ)
	if f == null:
		return ""
	for line in f.get_as_text().split("\n"):
		if line.begins_with(key + "="):
			return line.substr(key.length() + 1).strip_edges()
	return ""


func _u32(bytes: PackedByteArray, offset: int) -> int:
	return int(bytes[offset]) | (int(bytes[offset + 1]) << 8) | (int(bytes[offset + 2]) << 16) | (int(bytes[offset + 3]) << 24)


func _image_mean_rgb(tex: Texture2D) -> Vector3:
	if tex == null:
		return Vector3(-1.0, -1.0, -1.0)
	var img := tex.get_image()
	if img == null or img.is_empty():
		return Vector3(-1.0, -1.0, -1.0)
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	var step_x := maxi(1, w / 16)
	var step_y := maxi(1, h / 16)
	var acc := Vector3.ZERO
	var n := 0
	for y in range(0, h, step_y):
		for x in range(0, w, step_x):
			var c := img.get_pixel(x, y)
			acc += Vector3(c.r, c.g, c.b)
			n += 1
	return acc / float(maxi(n, 1))


func _image_max_b(tex: Texture2D) -> float:
	if tex == null:
		return 0.0
	var img := tex.get_image()
	if img == null or img.is_empty():
		return 0.0
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	var step_x := maxi(1, w / 32)
	var step_y := maxi(1, h / 32)
	var hi := 0.0
	for y in range(0, h, step_y):
		for x in range(0, w, step_x):
			hi = maxf(hi, img.get_pixel(x, y).b)
	return hi


func _audit_glb_binary(path: String) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 28:
		return {"ok": false, "why": "file too small"}
	var magic := bytes.slice(0, 4).get_string_from_ascii()
	var ver := _u32(bytes, 4)
	if magic != "glTF" or ver != 2:
		return {"ok": false, "why": "bad GLB v2 header (%s v%d)" % [magic, ver]}
	var json_len := _u32(bytes, 12)
	var json_type := _u32(bytes, 16)
	if json_type != 0x4E4F534A or 20 + json_len + 8 > bytes.size():
		return {"ok": false, "why": "missing JSON chunk"}
	var gltf = JSON.parse_string(bytes.slice(20, 20 + json_len).get_string_from_utf8())
	if not (gltf is Dictionary):
		return {"ok": false, "why": "invalid glTF JSON"}
	var bin_off := 20 + json_len
	var bin_len := _u32(bytes, bin_off)
	var bin_type := _u32(bytes, bin_off + 4)
	if bin_type != 0x004E4942:
		return {"ok": false, "why": "missing BIN chunk"}
	var bin_start := bin_off + 8
	var images: Array = gltf.get("images", [])
	var bviews: Array = gltf.get("bufferViews", [])
	var textures: Array = gltf.get("textures", [])
	var materials: Array = gltf.get("materials", [])
	if images.is_empty() or materials.is_empty():
		return {"ok": false, "why": "missing images or materials"}
	var png_n := 0
	for i in images.size():
		var im: Dictionary = images[i]
		if str(im.get("mimeType", "")) != "image/png" or not im.has("bufferView"):
			return {"ok": false, "why": "image %d not embedded PNG (%s)" % [i, str(im.get("mimeType", ""))]}
		var bv: Dictionary = bviews[int(im["bufferView"])]
		var off := bin_start + int(bv.get("byteOffset", 0))
		if off + 8 > bytes.size() or bytes.slice(off, off + 8) != PackedByteArray(PNG_MAGIC):
			return {"ok": false, "why": "image %d failed PNG magic-byte check" % i}
		png_n += 1
	var lossless_slots := 0
	for mat in materials:
		var pbr: Dictionary = mat.get("pbrMetallicRoughness", {})
		for ref in [mat.get("normalTexture"), pbr.get("metallicRoughnessTexture"), mat.get("occlusionTexture"), mat.get("emissiveTexture")]:
			if ref is Dictionary and ref.has("index"):
				var src := int((textures[int(ref["index"])] as Dictionary).get("source", -1))
				if src < 0 or src >= images.size():
					return {"ok": false, "why": "dangling texture source index"}
				lossless_slots += 1
	return {"ok": true, "pngs": png_n, "materials": materials.size(), "slots": lossless_slots}


func _check_assets_and_materials() -> void:
	_check(FileAccess.file_exists("res://world/wreckage/faction_scraps.json"), "faction_scraps.json manifest exists")
	for fac in LIVING.FACTION_SCRAP_FACTIONS:
		var paths := LIVING.faction_wreck_paths(fac)
		_check(paths.size() == LIVING.FACTION_SCRAP_PIECES.size(), "%s exposes %d scrap paths" % [fac, LIVING.FACTION_SCRAP_PIECES.size()])
		for p in paths:
			_check(FileAccess.file_exists(p), "GLB exists: %s" % p)
			_check(FileAccess.file_exists(p + ".import"), "import sidecar exists: %s.import" % p)
			_check(_import_param(p, "gltf/texture_map_mode") == "1", "%s has gltf/texture_map_mode=1" % p.get_file())
			_check(_import_param(p, "gltf/embedded_image_handling") == "3", "%s has lossless uncompressed gltf/embedded_image_handling=3" % p.get_file())
			var bin_res := _audit_glb_binary(p)
			_check(bool(bin_res.get("ok", false)), "%s passes GLB v2 + lossless PNG magic audit (%s)" % [p, str(bin_res)])

		var entries := LIVING.faction_wreck_pieces(fac)
		_check(entries.size() == LIVING.FACTION_SCRAP_PIECES.size(), "%s loads all %d authored scrap meshes" % [fac, LIVING.FACTION_SCRAP_PIECES.size()])
		for entry in entries:
			var mesh: Mesh = entry["mesh"] as Mesh
			var label := "%s/%s" % [fac, String(entry["name"])]
			_check(mesh != null and not (mesh is PrimitiveMesh), "%s is an authored non-primitive Mesh" % label)
			var tris := mesh.get_faces().size() / 3
			var rad := LIVING._piece_radius(mesh)
			_check(tris >= 100 and tris <= 2500, "%s has lean instanced triangle count (%d)" % [label, tris])
			_check(rad >= 0.80 and rad <= 1.01, "%s fits unit-sphere AS18 radius cap (%.3f)" % [label, rad])
			_check(mesh.get_surface_count() >= 2, "%s has multi-surface authored PBR geometry (%d surfaces)" % [label, mesh.get_surface_count()])
			for si in mesh.get_surface_count():
				var mat := mesh.surface_get_material(si) as StandardMaterial3D
				_check(mat != null, "%s surface %d has StandardMaterial3D" % [label, si])
				if mat == null:
					continue
				_check(mat.normal_enabled and mat.normal_texture != null, "%s surface %d binds lossless normal map" % [label, si])
				_check(mat.roughness_texture != null, "%s surface %d binds ORM roughness texture" % [label, si])
				if fac == "chorus" or fac == "ithar":
					var eff_metal := mat.metallic * (_image_max_b(mat.metallic_texture) if mat.metallic_texture != null else 1.0)
					_check(mat.metallic <= 0.001 and eff_metal <= 0.001, "%s surface %d keeps metal=0.0 (factor=%.4f, eff=%.4f)" % [label, si, mat.metallic, eff_metal])
					var alb := _image_mean_rgb(mat.albedo_texture)
					_check(alb.x > 0.04 or alb.y > 0.04 or alb.z > 0.04, "%s surface %d has zero matte-black soot crush (mean=%s)" % [label, si, str(alb)])
				elif fac == "deathless":
					var alb := _image_mean_rgb(mat.albedo_texture)
					_check(alb.z > alb.x and alb.z > alb.y and alb.y <= alb.x * 0.98,
						"%s surface %d stays strictly violet-only on albedo (mean=%s)" % [label, si, str(alb)])
					if mat.emission_enabled:
						var em := _image_mean_rgb(mat.emission_texture) if mat.emission_texture != null else Vector3(mat.emission.r, mat.emission.g, mat.emission.b)
						_check(em.z > em.x and em.z > em.y * 1.4,
							"%s surface %d emission stays strictly violet-only (mean=%s)" % [label, si, str(em)])
				elif fac == "voidsworn" and mat.emission_enabled:
					var em := _image_mean_rgb(mat.emission_texture) if mat.emission_texture != null else Vector3(mat.emission.r, mat.emission.g, mat.emission.b)
					_check(em.x > em.z * 2.0, "%s surface %d ember emission has no blue light (mean=%s)" % [label, si, str(em)])
				elif fac == "hegemony" and mat.emission_enabled:
					var em := _image_mean_rgb(mat.emission_texture) if mat.emission_texture != null else Vector3(mat.emission.r, mat.emission.g, mat.emission.b)
					_check(em.z > em.x * 1.2, "%s surface %d conduit emission stays cool blue (mean=%s)" % [label, si, str(em)])
				elif fac == "corsair" and mat.emission_enabled:
					var em := _image_mean_rgb(mat.emission_texture) if mat.emission_texture != null else Vector3(mat.emission.r, mat.emission.g, mat.emission.b)
					_check(em.x > em.y * 1.5 and em.x > em.z * 2.0, "%s surface %d emission stays dirty red (mean=%s)" % [label, si, str(em)])


func _build_debris_world(units: Array, opts_extra: Dictionary, seed_v: int) -> WORLD:
	var w: WORLD = WORLD.new()
	root.add_child(w)
	var view := {
		"round": 1,
		"units": units,
		"terrain": {"-1,0": "debris", "1,0": "debris", "0,1": "debris"},
		"map": {},
	}
	var opts := {
		"biome": {"rock": "stone", "planet": 0},
		"hex_world": _hw,
		"quality": "max",
		"seed": seed_v,
	}
	for k in opts_extra:
		opts[k] = opts_extra[k]
	await w.build(view, opts)
	return w


func _check_faction_matching_spawns() -> void:
	var matchups := [
		["voidsworn", "chorus", 13621],
		["deathless", "ithar", 13622],
		["hegemony", "corsair", 13623],
	]
	var debris_hexes := [_hw(-1, 0), _hw(1, 0), _hw(0, 1)]

	for pair in matchups:
		var p_fac := String(pair[0])
		var e_fac := String(pair[1])
		var seed_v := int(pair[2])
		var units := [
			{"id": "p1", "side": "player", "fac": p_fac, "q": -3, "r": 0},
			{"id": "e1", "side": "enemy", "fac": e_fac, "q": 3, "r": 0},
		]
		var w := await _build_debris_world(units, {"fac": e_fac}, seed_v)
		var expected := [p_fac, e_fac]
		_check(w.battle_factions() == expected, "world.battle_factions() records %s vs %s (got %s)" % [p_fac, e_fac, str(w.battle_factions())])
		var living = w._living
		_check(living != null, "%s vs %s built WorldLiving" % [p_fac, e_fac])
		if living != null:
			var scrap_nodes: Array = []
			var legacy_nodes: Array = []
			var seen_factions := {}
			var total_instances := 0
			var clear_ok := true
			var rate_ok := true
			for child in living.get_children():
				if child is MultiMeshInstance3D:
					var mmi := child as MultiMeshInstance3D
					if mmi.name.begins_with("WreckScrap_"):
						scrap_nodes.append(mmi)
						var wf := String(mmi.get_meta("wreck_faction", ""))
						seen_factions[wf] = int(seen_factions.get(wf, 0)) + mmi.multimesh.instance_count
						total_instances += mmi.multimesh.instance_count
						_check(mmi.material_override == null, "%s renders authored PBR surfaces natively (material_override == null)" % mmi.name)
						_check(mmi.has_meta("wreck_piece"), "%s sets wreck_piece meta for LookRim front fill" % mmi.name)
						_check(not (mmi.multimesh.mesh is PrimitiveMesh), "%s uses authored mesh, no fallback box" % mmi.name)
					elif mmi.name.begins_with("WreckKit_"):
						legacy_nodes.append(mmi)
			_check(not scrap_nodes.is_empty() and legacy_nodes.is_empty(),
				"%s vs %s spawns authored WreckScrap batches only (scraps=%d, legacy=%d, total_instances=%d)" % [p_fac, e_fac, scrap_nodes.size(), legacy_nodes.size(), total_instances])
			_check(living._wreck_tumble_batches.size() == scrap_nodes.size(),
				"%s vs %s registers tumble batch for every WreckScrap MultiMesh (%d)" % [p_fac, e_fac, living._wreck_tumble_batches.size()])
			for batch in living._wreck_tumble_batches:
				var bmmi: MultiMeshInstance3D = batch["mmi"]
				var rad_base := LIVING._piece_radius(bmmi.multimesh.mesh)
				for item in batch["items"]:
					var orig: Vector3 = item["origin"]
					var sc: float = float(item["scale"])
					var rate: float = float(item["rate"])
					if rate > LIVING.tumble_rate(sc) + 1e-5:
						rate_ok = false
					var near_hex: Vector3 = debris_hexes[0]
					var best_d := INF
					for hp in debris_hexes:
						var d := Vector2(orig.x - hp.x, orig.z - hp.z).length()
						if d < best_d:
							best_d = d
							near_hex = hp
					if not LIVING._clear_of_hexes(orig - near_hex, rad_base * sc):
						clear_ok = false
			var only_expected := true
			for wf in seen_factions.keys():
				if not expected.has(wf):
					only_expected = false
			_check(only_expected and seen_factions.has(p_fac) and seen_factions.has(e_fac),
				"%s vs %s spawns scraps strictly from both participating factions (%s)" % [p_fac, e_fac, str(seen_factions)])
			_check(clear_ok, "%s vs %s preserves the 4-unit ship clear zone on every debris scrap" % [p_fac, e_fac])
			_check(rate_ok, "%s vs %s obeys AS14 tumble rate cap on every debris scrap" % [p_fac, e_fac])
			# Step _process(dt) and verify smooth tumble without drift or NaNs
			var probe_item: Dictionary = living._wreck_tumble_batches[0]["items"][0]
			var before_xf: Transform3D = probe_item["xf"]
			living._process(0.5)
			var after_xf: Transform3D = probe_item["xf"]
			_check(before_xf.origin.is_equal_approx(after_xf.origin) and not before_xf.basis.is_equal_approx(after_xf.basis) and after_xf.is_finite(),
				"%s vs %s debris scraps tumble smoothly about their origin with finite transforms" % [p_fac, e_fac])
		w.free()

	# Uninitialized world (no units, no opts["fac"]) -> deterministic fallback to voidsworn/corsair
	var w_fb := await _build_debris_world([], {}, 13629)
	var fb_facs := LIVING.resolve_debris_factions(w_fb, 13629)
	_check(fb_facs == ["voidsworn", "corsair"], "uninitialized world deterministically falls back to voidsworn/corsair (got %s)" % str(fb_facs))
	var fb_seen := {}
	for child in w_fb._living.get_children():
		if child is MultiMeshInstance3D and child.name.begins_with("WreckScrap_"):
			fb_seen[String(child.get_meta("wreck_faction", ""))] = true
	_check(fb_seen.size() == 2 and fb_seen.has("voidsworn") and fb_seen.has("corsair"),
		"uninitialized fallback spawns voidsworn and corsair scraps (%s)" % str(fb_seen.keys()))
	w_fb.free()

	# BlockerVisuals debris_scatter & Board _wreck_bits match active battle factions when present
	var hexes := []
	for q in range(-3, 4):
		for r in range(-3, 4):
			if absi(q + r) <= 3:
				hexes.append({"q": q, "r": r})
	var rules := StubRules.new()
	rules.v = {
		"hexes": hexes,
		"terrain": {"1,0": "hulk"},
		"units": [
			{"id": "p1", "side": "player", "fac": "ithar", "q": -2, "r": 0},
			{"id": "e1", "side": "enemy", "fac": "deathless", "q": 2, "r": 0},
		],
		"map": {},
	}
	rules.w = {"seed": 1362, "biome": {"rock": "stone", "planet": 0}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	var bits: Array = board.find_children("*", "MeshInstance3D", true, false).filter(func(n): return n.has_meta("wreck_bit"))
	var bit_facs_ok := not bits.is_empty() and bits.all(func(n: MeshInstance3D):
		var wf := String(n.get_meta("wreck_faction", ""))
		return (wf == "ithar" or wf == "deathless") and n.material_override == null)
	_check(bit_facs_ok, "board._wreck_bits() draws authored faction-matched scraps in an ithar vs deathless battle (%d bits)" % bits.size())
	board.free()

	var holder := Node3D.new()
	root.add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1362
	var scatter := BV.debris_scatter(holder, Vector3.ZERO, rng, ["chorus", "hegemony"])
	var sc_parts: Array = scatter.find_children("*", "MeshInstance3D", true, false)
	var sc_ok := sc_parts.size() == 5 and sc_parts.all(func(n: MeshInstance3D):
		var wf := String(n.get_meta("wreck_faction", ""))
		return (wf == "chorus" or wf == "hegemony") and n.material_override == null)
	_check(sc_ok, "BV.debris_scatter() draws authored faction-matched scraps when battle factions are passed")
	holder.free()


func _check_static_teardown() -> void:
	LIVING.clear_static()
	BV.clear_static()
	_check(LIVING._faction_wreck_cache.is_empty() and LIVING._wreck_mesh_cache.is_empty()
		and LIVING._wreck_kit_strict_cache.is_empty() and LIVING._piece_radii.is_empty() and LIVING._bolt_card == null,
		"LIVING.clear_static() leaves 0 GPU static leaks")


func _run() -> void:
	OS.add_logger(_err_log)
	_check_assets_and_materials()
	await _check_faction_matching_spawns()
	_check_static_teardown()
	OS.remove_logger(_err_log)
	_check(_err_log.count == 0, "zero script or shader errors (%d: %s)" % [_err_log.count, "; ".join(_err_log.lines)])
	print("debris_scraps_1362_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)
