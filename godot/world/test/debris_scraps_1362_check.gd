extends SceneTree
# Issue 1362: verifies kit-sourced faction debris-hex wreck scraps across all 6 factions:
#   - All 18 faction scrap GLBs (6 factions x 3 silhouettes) exist with lossless .glb.import sidecars
#     (gltf/texture_map_mode=1, gltf/embedded_image_handling=3), real tools/blender/kits/ provenance in
#     faction_scraps.json, watertight 1200 to 6000 tri geometry, and GLB v2 + lossless PNG binary audit.
#   - Independent metallicFactor == 0.0 AND raw ORM blue channel == 0 (no masking product) on every
#     Chorus and Glasswright material slot (binary PNG AND loaded Godot textures), zero matte-black soot,
#     and strict per-texel violet-only check on every Eclipse albedo (R372). No emission in exports, loaded surfaces or scatter shaders.
#   - Unified faction resolver (LIVING.resolve_debris_factions) across world.gd, world_living.gd,
#     blocker_visuals.gd, and board.gd; sky opts["fac"] never hijacks participating battle ship factions;
#     real multi-hex void hole builds and real board.add_wreck() calls spawn faction-matched scraps.
#   - GPU vertex-shader PBR tumble in WRECK_SHADER with ZERO per-frame CPU set_instance_transform calls,
#     zero first-frame snap (phase active at t = 0), AS14 wreck_tumble() rate cap, and zero node or
#     RenderingServer/resource leaks across repeated battle build/free cycles (#3055).
#   - Issue 4529: the board's own loose scraps (debris hexes, hulk hexes, fresh kills) are cold, tagged wrecks no lighter
#     than a charred derelict, on copies that leave the shared kit meshes as they were.

const GUARD := preload("res://tools/ci/check_guard.gd")
const WORLD := preload("res://world/world.gd")
const LIVING := preload("res://world/world_living.gd")
const BV := preload("res://world/blocker_visuals.gd")
const BOARD := preload("res://render/board.gd")
const BL := preload("res://world/board_look.gd")
const DEAD := preload("res://render/dead_wreck.gd")

const PNG_MAGIC := [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
const MIN_TRIS := 1200
const MAX_TRIS := 6000
const MAX_BYTES := 1_800_000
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


func _disk(c: Vector2i, rings: int) -> Array:
	var out: Array = []
	for q in range(-rings, rings + 1):
		for r in range(-rings, rings + 1):
			if absi(q + r) <= rings:
				out.append([c.x + q, c.y + r])
	return out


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
	var step_x := maxi(1, w / 24)
	var step_y := maxi(1, h / 24)
	var acc := Vector3.ZERO
	var n := 0
	for y in range(0, h, step_y):
		for x in range(0, w, step_x):
			var c := img.get_pixel(x, y)
			acc += Vector3(c.r, c.g, c.b)
			n += 1
	return acc / float(maxi(n, 1))


func _image_raw_max_blue_u8(img: Image) -> int:
	if img == null or img.is_empty():
		return -1
	if img.is_compressed():
		img.decompress()
	var hi := 0
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			var b8 := img.get_pixel(x, y).b8
			if b8 > hi:
				hi = b8
	return hi


func _check_eclipse_per_texel_albedo(img: Image) -> String:
	if img == null or img.is_empty():
		return "missing albedo image"
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y)
			if c.b8 <= c.r8 or c.b8 <= c.g8 or c.g8 > c.r8:
				return "albedo texel (%d,%d) RGB8=(%d,%d,%d) violates violet-only" % [x, y, c.r8, c.g8, c.b8]
	return ""


func _cold_albedo(img: Image, fac := "", metal_edge := false) -> bool:
	# Also catch painted lava. Allow oxidised bronze, pale bone and muted rust.
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if metal_edge and maxi(c.r8, maxi(c.g8, c.b8)) > 128:
				return false
			if fac == "hullbreakers" and c.r8 >= 80 and c.g8 < c.r8 * 0.68 and c.b8 < c.r8 * 0.68:
				return false
			if c.r8 >= 200 and c.g8 < c.r8 * 0.75 and c.b8 < c.r8 * 0.40:
				return false
	return true


func _vec3i_lt(a: Vector3i, b: Vector3i) -> bool:
	if a.x != b.x:
		return a.x < b.x
	if a.y != b.y:
		return a.y < b.y
	return a.z < b.z


func _shell_volumes(verts: PackedVector3Array, indices: PackedInt32Array, edge_faces: Dictionary) -> Array[float]:
	var neighbours: Array[Array] = []
	for t in indices.size() / 3:
		neighbours.append([])
	for faces in edge_faces.values():
		neighbours[faces[0]].append(faces[1])
		neighbours[faces[1]].append(faces[0])
	var seen := {}
	var volumes: Array[float] = []
	for start in neighbours.size():
		if seen.has(start):
			continue
		var origin := verts[indices[3 * start]]
		var pending: Array[int] = [start]
		seen[start] = true
		var volume := 0.0
		while not pending.is_empty():
			var t: int = pending.pop_back()
			var a := verts[indices[t * 3]] - origin
			var b := verts[indices[t * 3 + 1]] - origin
			var c := verts[indices[t * 3 + 2]] - origin
			# Godot imports glTF triangles with clockwise front faces.
			volume += a.dot(c.cross(b))
			for other in neighbours[t]:
				if not seen.has(other):
					seen[other] = true
					pending.append(other)
		volumes.append(volume / 6.0)
	return volumes


func _audit_mesh_welded_topology(mesh: Mesh) -> Dictionary:
	var all_verts: PackedVector3Array = PackedVector3Array()
	var all_indices: PackedInt32Array = PackedInt32Array()
	var voff := 0
	for si in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx = arrays[Mesh.ARRAY_INDEX]
		all_verts.append_array(verts)
		if idx is PackedInt32Array and not (idx as PackedInt32Array).is_empty():
			for v_i in (idx as PackedInt32Array):
				all_indices.append(v_i + voff)
		else:
			for v_i in verts.size():
				all_indices.append(v_i + voff)
		voff += verts.size()
	var tri_count := all_indices.size() / 3
	if tri_count <= 0:
		return {"ok": false, "open_edges": -1, "non_manifold_edges": -1, "degenerate_tris": -1, "tris": 0}
	var worst_open := 0
	var worst_nm := 0
	var worst_degen := 0
	var shells := 0
	var nonpositive := 0
	var reversed_edges := 0
	for scale in [1000000.0, 100000.0, 10000.0]:
		var qkeys: Array[Vector3i] = []
		qkeys.resize(all_verts.size())
		for i in all_verts.size():
			var p := all_verts[i]
			qkeys[i] = Vector3i(roundi(p.x * scale), roundi(p.y * scale), roundi(p.z * scale))
		var edge_faces := {}
		var balance := {}
		var degen := 0
		for t in tri_count:
			var ka := qkeys[all_indices[t * 3]]
			var kb := qkeys[all_indices[t * 3 + 1]]
			var kc := qkeys[all_indices[t * 3 + 2]]
			if ka == kb or kb == kc or kc == ka:
				degen += 1
				continue
			for pair in [[ka, kb], [kb, kc], [kc, ka]]:
				var u: Vector3i = pair[0]
				var v: Vector3i = pair[1]
				var a: Vector3i = u if _vec3i_lt(u, v) else v
				var b: Vector3i = v if _vec3i_lt(u, v) else u
				var ekey := "%d,%d,%d|%d,%d,%d" % [a.x, a.y, a.z, b.x, b.y, b.z]
				if not edge_faces.has(ekey):
					edge_faces[ekey] = []
				edge_faces[ekey].append(t)
				balance[ekey] = int(balance.get(ekey, 0)) + (1 if u == a else -1)
		var op := 0
		var nm := 0
		for faces in edge_faces.values():
			if faces.size() == 1:
				op += 1
			elif faces.size() > 2:
				nm += 1
		if op == 0 and nm == 0 and degen == 0:
			reversed_edges = maxi(reversed_edges, balance.values().count(2) + balance.values().count(-2))
			var volumes := _shell_volumes(all_verts, all_indices, edge_faces)
			shells = volumes.size()
			nonpositive = maxi(nonpositive, volumes.filter(func(v): return not (v > 0.0)).size())
		worst_open = maxi(worst_open, op)
		worst_nm = maxi(worst_nm, nm)
		worst_degen = maxi(worst_degen, degen)
	return {
		"ok": worst_open == 0 and worst_nm == 0 and worst_degen == 0 and nonpositive == 0 and reversed_edges == 0,
		"reversed_edges": reversed_edges,
		"shells": shells,
		"nonpositive": nonpositive,
		"open_edges": worst_open,
		"non_manifold_edges": worst_nm,
		"degenerate_tris": worst_degen,
		"tris": tri_count,
	}


func _audit_glb_binary(path: String, fac: String) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() >= MAX_BYTES:
		return {"ok": false, "why": "scrap must be under 1.8 MB"}
	if bytes.size() < 28:
		return {"ok": false, "why": "file too small"}
	var magic := bytes.slice(0, 4).get_string_from_ascii()
	var ver := _u32(bytes, 4)
	var total_len := _u32(bytes, 8)
	if magic != "glTF" or ver != 2 or total_len != bytes.size():
		return {"ok": false, "why": "bad GLB v2 header (%s v%d len=%d/%d)" % [magic, ver, total_len, bytes.size()]}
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

	var img_decoded: Array[Image] = []
	for i in images.size():
		var im: Dictionary = images[i]
		if str(im.get("mimeType", "")) != "image/png" or not im.has("bufferView"):
			return {"ok": false, "why": "image %d not embedded PNG (%s)" % [i, str(im.get("mimeType", ""))]}
		var bv: Dictionary = bviews[int(im["bufferView"])]
		var off := bin_start + int(bv.get("byteOffset", 0))
		var bl := int(bv.get("byteLength", 0))
		if off + 8 > bytes.size() or off + bl > bin_start + bin_len:
			return {"ok": false, "why": "image %d bufferView out of range" % i}
		var png_buf := bytes.slice(off, off + bl)
		if png_buf.slice(0, 8) != PackedByteArray(PNG_MAGIC):
			return {"ok": false, "why": "image %d failed PNG magic-byte check" % i}
		var dec := Image.new()
		if dec.load_png_from_buffer(png_buf) != OK:
			return {"ok": false, "why": "image %d failed PNG decode" % i}
		img_decoded.append(dec)

	var lossless_slots := 0
	var max_raw_blue := 0
	var max_mf := 0.0
	for mat in materials:
		var mname := str(mat.get("name", ""))
		var pbr: Dictionary = mat.get("pbrMetallicRoughness", {})
		var mf := float(pbr.get("metallicFactor", 1.0))
		max_mf = maxf(max_mf, mf)
		var orm_ref = pbr.get("metallicRoughnessTexture")
		if not (orm_ref is Dictionary and orm_ref.has("index")):
			return {"ok": false, "why": "%s missing metallicRoughnessTexture" % mname}
		var orm_src := int((textures[int(orm_ref["index"])] as Dictionary).get("source", -1))
		if orm_src < 0 or orm_src >= img_decoded.size():
			return {"ok": false, "why": "%s dangling ORM texture source" % mname}
		var raw_b := _image_raw_max_blue_u8(img_decoded[orm_src])
		if raw_b < 0:
			return {"ok": false, "why": "%s invalid ORM image" % mname}
		max_raw_blue = maxi(max_raw_blue, raw_b)
		var metal_edge := fac not in ["chorus", "glasswrights"] and mname.ends_with("_edge")
		if metal_edge or fac == "eclipse":
			var orm: Image = img_decoded[orm_src]
			var factor := float(pbr.get("roughnessFactor", 1.0))
			for y in orm.get_height():
				for x in orm.get_width():
					if orm.get_pixel(x, y).g * factor < 0.62:
						return {"ok": false, "why": "%s glossy cut at (%d,%d)" % [mname, x, y]}
		if fac == "chorus" or fac == "glasswrights":
			if mf > 0.0001:
				return {"ok": false, "why": "%s %s metallicFactor=%.4f (expected 0.0)" % [fac, mname, mf]}
			if raw_b != 0:
				return {"ok": false, "why": "%s %s raw ORM blue max=%d (expected 0)" % [fac, mname, raw_b]}
		if mat.has("emissiveTexture") or mat.get("extensions", {}).has("KHR_materials_emissive_strength") \
				or mat.get("emissiveFactor", []).any(func(v): return float(v) != 0.0):
			return {"ok": false, "why": "%s emits light" % mname}
		var bc_ref: Dictionary = pbr.get("baseColorTexture", {})
		var bc_idx := int(bc_ref.get("index", -1))
		if bc_idx < 0 or bc_idx >= textures.size():
			return {"ok": false, "why": "%s missing albedo" % mname}
		var bc_src := int(textures[bc_idx].get("source", -1))
		if bc_src < 0 or bc_src >= img_decoded.size() or not _cold_albedo(img_decoded[bc_src], fac, metal_edge):
			return {"ok": false, "why": "%s invalid, hot or pale cut albedo" % mname}
		if fac == "eclipse":
			var why_bc := _check_eclipse_per_texel_albedo(img_decoded[bc_src])
			if why_bc != "":
				return {"ok": false, "why": "%s: %s" % [mname, why_bc]}
		for ref in [mat.get("normalTexture"), orm_ref, mat.get("occlusionTexture"), bc_ref]:
			if ref is Dictionary and ref.has("index"):
				var src := int((textures[int(ref["index"])] as Dictionary).get("source", -1))
				if src < 0 or src >= images.size():
					return {"ok": false, "why": "dangling texture source index"}
				if mname.ends_with("_armor") and (img_decoded[src].get_width() < 512 or img_decoded[src].get_height() < 512):
					return {"ok": false, "why": "%s exterior map below 512 square" % mname}
				lossless_slots += 1
	return {
		"ok": true, "pngs": img_decoded.size(), "materials": materials.size(),
		"slots": lossless_slots, "max_mf": max_mf, "max_raw_orm_blue": max_raw_blue,
	}


func _has_cold_finish(mat: ShaderMaterial) -> bool:
	var code := mat.shader.code
	var guard := "if (cold_debris) { EMISSION = vec3(0.0); }"
	return mat.get_shader_parameter("cold_debris") == true \
		and code.contains("uniform bool cold_debris = false;") \
		and code.contains(guard) and code.rfind("EMISSION") == code.rfind(guard) + guard.find("EMISSION")


func _check_hull_chunks() -> void:
	# One scatter slot per hex can be replaced by a weathered cut from a live ship.
	var source := StandardMaterial3D.new()
	source.emission_enabled = true
	source.emission = Color.WHITE
	source.emission_energy_multiplier = 3.0
	var arrays := BoxMesh.new().get_mesh_arrays()
	var live := LIVING.DEATH._piece_mesh({"faction": "chorus", "organic": true, "cap_kind": LIVING.DEATH.CAP_FLESH,
		"surfs": [{"mat": source, "arrays": arrays}], "cap": arrays})
	for fac in LIVING.FACTION_SCRAP_FACTIONS:
		var chunk := {"faction": fac, "surfs": [{"mat": source, "arrays": arrays}], "cap": arrays}
		var mesh := LIVING.HD.build_mesh(chunk)
		var skin := mesh.surface_get_material(0) as ShaderMaterial
		var cap := mesh.surface_get_material(1) as ShaderMaterial
		_check(_has_cold_finish(skin) and _has_cold_finish(cap),
			"%s field skin and cap both force the final emission to zero" % fac)
		var kind := LIVING.DEATH.CAP_FLESH if fac == "chorus" else (LIVING.DEATH.CAP_GLASS if fac == "glasswrights" else LIVING.DEATH.CAP_METAL)
		_check(skin.get_shader_parameter("fx_power") == 0.0 and skin.get_shader_parameter("interior_light") == Vector3.ZERO
			and cap.get_shader_parameter("heat") == 0.0 and cap.get_shader_parameter("interior_light") == Vector3.ZERO
			and cap.get_shader_parameter("cap_kind") == kind, "%s hull insert has a cold skin and faction cut face" % fac)
	var live_skin := live.surface_get_material(0) as ShaderMaterial
	var live_cap := live.surface_get_material(1) as ShaderMaterial
	_check(not live_skin.shader.code.contains("cold_debris") and live_cap.get_shader_parameter("cold_debris") != true,
		"live Chorus death skin and cap stay outside the field override")
	_check(source.emission_enabled and source.emission == Color.WHITE and source.emission_energy_multiplier == 3.0,
		"live hull stays powered")


func _check_missing_hulks() -> void:
	var parent := Node3D.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1362
	for fac in ["chorus", "glasswrights"]:
		var kit := LIVING.faction_wreck_pieces(fac)
		var cluster := BV.hulk_fallback(parent, Vector3.ZERO, rng, fac)
		var parts := cluster.get_children()
		var matched := parts.size() == 9
		for part: MeshInstance3D in parts:
			matched = matched and part.material_override == null and part.get_meta("wreck_faction", "") == fac \
				and kit.any(func(entry): return entry.mesh == part.mesh)
			for si in part.mesh.get_surface_count():
				# Issue 4136: the kit's own paint and relief on a cold copy, the shared kit material left as it was
				var kit_mat := part.mesh.surface_get_material(si) as StandardMaterial3D
				var mat := part.get_active_material(si) as StandardMaterial3D
				matched = matched and mat != null and mat != kit_mat and mat.has_meta("dead_wreck") \
					and mat.albedo_texture != null and mat.albedo_texture == kit_mat.albedo_texture \
					and mat.normal_texture != null and mat.normal_texture == kit_mat.normal_texture \
					and mat.roughness_texture == null and kit_mat.roughness_texture != null and not kit_mat.has_meta("dead_wreck")
		_check(matched, "missing %s hulk uses nine pieces with its own kit geometry and PBR maps" % fac)
	# Simulate an unavailable kit without changing any files.
	var saved: Array = LIVING._faction_wreck_cache["chorus"]
	LIVING._faction_wreck_cache["chorus"] = []
	var fallback := BV.hulk_fallback(parent, Vector3.ZERO, rng, "chorus")
	LIVING._faction_wreck_cache["chorus"] = saved
	_check(fallback.get_child_count() == 9 and fallback.get_children().all(func(part: MeshInstance3D):
		var mat := part.material_override as ShaderMaterial
		return LIVING.wreck_pieces().has(part.mesh) and mat != null \
			and mat.get_shader_parameter("use_faction_paint") == true \
			and mat.get_shader_parameter("fallback_metallic") == 0.0),
		"unavailable Chorus kit uses generic pieces with non-metallic faction paint")
	parent.free()


func _check_assets_and_materials() -> void:
	_check(not BV.wreck_material().shader.code.contains("EMISSION"), "fallback wreck shader has no emission")
	var lava := Image.create_empty(2, 2, false, Image.FORMAT_RGB8)
	lava.set_pixel(1, 1, Color(1.0, 0.34, 0.02))
	_check(not _cold_albedo(lava), "a single painted lava texel fails the albedo check")
	lava.set_pixel(1, 1, Color8(132, 60, 43))
	_check(not _cold_albedo(lava, "hullbreakers"), "saturated rust below the general orange limit fails on Ashfall")
	lava.set_pixel(1, 1, Color8(168, 176, 184))
	_check(not _cold_albedo(lava, "meridian", true), "pale exposed metal fails on a torn edge")
	# Self-test: prove welded cross-surface topology audit catches open + >2-face non-manifold edges.
	var probe := ArrayMesh.new()
	var s0 := []
	s0.resize(Mesh.ARRAY_MAX)
	s0[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0),
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, 1),
	])
	probe.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, s0)
	var s1 := []
	s1.resize(Mesh.ARRAY_MAX)
	s1[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, -1, 0),
	])
	probe.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, s1)
	var probe_res := _audit_mesh_welded_topology(probe)
	_check(not bool(probe_res.get("ok", true)) and int(probe_res.get("open_edges", 0)) == 6 and int(probe_res.get("non_manifold_edges", 0)) == 1,
		"welded topology auditor catches cross-surface open + non-manifold edges (%s)" % str(probe_res))

	# A small inverted shell must fail even when a larger one keeps the total positive.
	var pair := ArrayMesh.new()
	var box := BoxMesh.new().get_mesh_arrays()
	pair.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box)
	_check(_audit_mesh_welded_topology(pair).ok, "outward closed box passes the signed volume audit")
	var flipped := ArrayMesh.new()
	var broken := box.duplicate(true)
	var indices: PackedInt32Array = broken[Mesh.ARRAY_INDEX]
	var first := indices[0]
	indices[0] = indices[1]
	indices[1] = first
	broken[Mesh.ARRAY_INDEX] = indices
	flipped.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, broken)
	var winding := _audit_mesh_welded_topology(flipped)
	_check(not winding.ok and winding.reversed_edges == 3, "one reversed triangle fails on its three edges")
	var small := Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.25), Vector3.RIGHT * 2.0)
	box[Mesh.ARRAY_VERTEX] = small * (box[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	box[Mesh.ARRAY_INDEX].reverse()
	pair.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box)
	var inverted := _audit_mesh_welded_topology(pair)
	_check(not inverted.ok and inverted.shells == 2 and inverted.nonpositive == 1,
		"one inverted closed box fails independently of its larger neighbour (%s)" % str(inverted))

	var man_path := "res://world/wreckage/faction_scraps.json"
	_check(FileAccess.file_exists(man_path), "faction_scraps.json manifest exists")
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(man_path)) if FileAccess.file_exists(man_path) else null
	_check(manifest is Dictionary and str(manifest.get("kits_root", "")) == "tools/blender/kits",
		"faction_scraps.json records kits_root = tools/blender/kits")
	var man_factions: Dictionary = manifest.get("factions", {}) if manifest is Dictionary else {}

	var non_metal_slots := 0
	var shell_count := 0
	for fac in LIVING.FACTION_SCRAP_FACTIONS:
		var paths := LIVING.faction_wreck_paths(fac)
		_check(paths.size() == LIVING.FACTION_SCRAP_PIECES.size(), "%s exposes %d scrap paths" % [fac, LIVING.FACTION_SCRAP_PIECES.size()])
		var rows: Array = man_factions.get(WORLD.FactionIds.stem(fac), [])   # R590: the scrap manifest keeps the old stems
		_check(rows.size() == LIVING.FACTION_SCRAP_PIECES.size(), "%s manifest has %d provenance entries" % [fac, LIVING.FACTION_SCRAP_PIECES.size()])
		for row in rows:
			var rname := "%s/%s" % [fac, str(row.get("name", ""))]
			var kfiles: Array = row.get("kit_files", [])
			var kbuilders: Array = row.get("kit_builders", [])
			var szones = row.get("stack_zones", {})
			var sfile := str(row.get("stack_file", ""))
			var kit_ok := not kfiles.is_empty() and kfiles.all(func(kf): return str(kf).begins_with("tools/blender/kits/"))
			kit_ok = kit_ok and sfile.begins_with("tools/blender/kits/") and sfile.ends_with("/stack.py")
			kit_ok = kit_ok and str(row.get("ship_sheet", "")).begins_with("tools/blender/build_sheets/ships/")
			kit_ok = kit_ok and not kbuilders.is_empty() and (szones is Dictionary) and not (szones as Dictionary).is_empty()
			var objects: Array = row.get("source_objects", [])
			kit_ok = kit_ok and "variants.build" in kbuilders and "paint_stack.zone_material" in kbuilders
			kit_ok = kit_ok and not objects.is_empty() and row.get("cut_bounds", []).size() == 6
			kit_ok = kit_ok and int(row.get("cut_faces", 0)) > 0 and int(row.get("projecting_ribs", 0)) >= 3
			if fac == "glasswrights" and row.name != "conduit_module":
				kit_ok = kit_ok and "ithar_GL1_mosaic_core" in objects and "H.gw_pearl" in szones
				kit_ok = kit_ok and objects.any(func(o): return str(o).begins_with("gw_mullions_"))
			_check(kit_ok, "%s provenance cites real kit files, builders, and stack zones (%s)" % [rname, ",".join(kbuilders)])
			_check(bool(row.get("watertight", false)) and int(row.get("open_edges", -1)) == 0 and int(row.get("non_manifold_edges", -1)) == 0,
				"%s manifest records watertight 2-manifold geometry (open=%d, non_manifold=%d)" % [rname, int(row.get("open_edges", -1)), int(row.get("non_manifold_edges", -1))])
			var count := int(row.get("triangles", -1))
			_check(count >= MIN_TRIS and count <= MAX_TRIS, "%s manifest triangle count in range (%d)" % [rname, count])
			if fac == "chorus" or fac == "glasswrights":
				_check(float(row.get("max_metallic_factor", 1.0)) <= 0.0001 and int(row.get("raw_orm_blue_max", 255)) == 0,
					"%s manifest records metallicFactor=0.0 AND raw_orm_blue_max=0" % rname)

		for p in paths:
			_check(FileAccess.file_exists(p), "GLB exists: %s" % p)
			_check(FileAccess.file_exists(p + ".import"), "import sidecar exists: %s.import" % p)
			_check(_import_param(p, "gltf/texture_map_mode") == "1", "%s has gltf/texture_map_mode=1" % p.get_file())
			_check(_import_param(p, "gltf/embedded_image_handling") == "3", "%s has lossless uncompressed gltf/embedded_image_handling=3" % p.get_file())
			_check(_import_param(p, "meshes/force_disable_compression") == "true", "%s preserves full float32 seams (meshes/force_disable_compression=true)" % p.get_file())
			var bin_res := _audit_glb_binary(p, fac)
			_check(bool(bin_res.get("ok", false)), "%s passes binary GLB v2 + lossless PNG + raw ORM/per-texel audit (%s)" % [p, str(bin_res)])

		var entries := LIVING.faction_wreck_pieces(fac)
		_check(entries.size() == LIVING.FACTION_SCRAP_PIECES.size(), "%s loads all %d authored scrap meshes" % [fac, LIVING.FACTION_SCRAP_PIECES.size()])
		for entry in entries:
			var mesh: Mesh = entry["mesh"] as Mesh
			var label := "%s/%s" % [fac, String(entry["name"])]
			_check(mesh != null and not (mesh is PrimitiveMesh), "%s is an authored non-primitive Mesh" % label)
			var tris := mesh.get_faces().size() / 3
			var rad := LIVING._piece_radius(mesh)
			_check(tris >= MIN_TRIS and tris <= MAX_TRIS, "%s has detailed hull geometry within budget (%d)" % [label, tris])
			_check(rad >= 0.78 and rad <= 0.98, "%s fits AS18 radius cap (%.3f)" % [label, rad])
			_check(mesh.get_surface_count() >= 2, "%s has multi-surface authored PBR geometry (%d surfaces)" % [label, mesh.get_surface_count()])
			var topo := _audit_mesh_welded_topology(mesh)
			shell_count += int(topo.get("shells", 0))
			var recorded := rows.filter(func(row): return row.name == entry.name)
			_check(recorded.size() == 1 and int(recorded[0].triangles) == tris
				and absf(float(recorded[0].radius) - rad) < 0.0001
				and int(recorded[0].materials) == mesh.get_surface_count(),
				"%s imported triangles, radius and surfaces match manifest" % label)
			_check(recorded.size() == 1 and int(recorded[0].get("positive_shells", -1)) == topo.shells,
				"%s imported shell count matches the binary audit" % label)
			_check(bool(topo.get("ok", false)),
				"%s passes welded-position 2-manifold watertight audit across all surfaces (%s)" % [label, str(topo)])
			for si in mesh.get_surface_count():
				var mat := mesh.surface_get_material(si) as StandardMaterial3D
				_check(mat != null, "%s surface %d has StandardMaterial3D" % [label, si])
				if mat == null:
					continue
				_check(mat.normal_enabled and mat.normal_texture != null, "%s surface %d binds lossless normal map" % [label, si])
				_check(mat.roughness_texture != null, "%s surface %d binds ORM roughness texture" % [label, si])
				if fac == "chorus" or fac == "glasswrights":
					non_metal_slots += 1
					var orm_tex: Texture2D = mat.roughness_texture if mat.roughness_texture != null else mat.metallic_texture
					var orm_img := orm_tex.get_image() if orm_tex != null else null
					var raw_b := _image_raw_max_blue_u8(orm_img)
					_check(mat.metallic <= 0.001, "%s surface %d metallicFactor == 0.0 (got %.4f)" % [label, si, mat.metallic])
					_check(raw_b == 0, "%s surface %d raw ORM blue channel == 0 in every texel (max=%d)" % [label, si, raw_b])
					var alb := _image_mean_rgb(mat.albedo_texture)
					_check(alb.x > 0.04 or alb.y > 0.04 or alb.z > 0.04, "%s surface %d has zero matte-black soot crush (mean=%s)" % [label, si, str(alb)])
				elif fac == "eclipse":
					var alb_img := mat.albedo_texture.get_image() if mat.albedo_texture != null else null
					var why_a := _check_eclipse_per_texel_albedo(alb_img)
					_check(why_a == "", "%s surface %d albedo strictly violet-only per texel (%s)" % [label, si, "ok" if why_a == "" else why_a])
				var energy := mat.emission_energy_multiplier if mat.emission_enabled else 0.0
				_check(energy == 0.0 and mat.emission_texture == null,
					"%s surface %d has zero emission energy and no emission map" % [label, si])
	print("Imported closed shells: ", shell_count)
	_check(non_metal_slots >= 20, "audited all %d Chorus + Glasswright material slots independently (metallicFactor=0 and raw ORM blue=0)" % non_metal_slots)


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


func _check_faction_matching_and_resolver() -> void:
	# 1. Shared resolver consistency across Array / String / null / unknown inputs
	_check(LIVING.resolve_debris_factions([]) == ["sunward", "hullbreakers"], "resolve_debris_factions([]) -> voidsworn/corsair")
	_check(LIVING.resolve_debris_factions(["bogus", ""]) == ["sunward", "hullbreakers"], "resolve_debris_factions(unknown) -> voidsworn/corsair")
	_check(LIVING.resolve_debris_factions(null) == ["sunward", "hullbreakers"], "resolve_debris_factions(null) -> voidsworn/corsair")
	_check(LIVING.resolve_debris_factions(["glasswrights", "chorus", "glasswrights"]) == ["glasswrights", "chorus"], "resolve_debris_factions deduplicates participating factions")

	# 2. Sky opts["fac"] isolation (e.g. look_bench passing sky fac with position-only units)
	for sky_fac in ["sunward", "glasswrights", "chorus"]:
		var w_sky := await _build_debris_world([{"q": 0, "r": 0}], {"fac": sky_fac}, 13628)
		_check(w_sky.battle_factions().is_empty(),
			"sky opts['fac']='%s' with position-only units does not hijack battle_factions() (got %s)" % [sky_fac, str(w_sky.battle_factions())])
		var res_sky := LIVING.resolve_debris_factions(w_sky, 13628)
		_check(res_sky == ["sunward", "hullbreakers"],
			"sky opts['fac']='%s' with position-only units falls back to voidsworn/corsair (got %s)" % [sky_fac, str(res_sky)])
		var seen_sky := {}
		for child in w_sky._living.get_children():
			if child is MultiMeshInstance3D and child.name.begins_with("WreckScrap_"):
				seen_sky[String(child.get_meta("wreck_faction", ""))] = true
		_check(seen_sky.size() == 2 and seen_sky.has("sunward") and seen_sky.has("hullbreakers"),
			"sky-only '%s' build spawns deterministic two-faction voidsworn+corsair scraps (%s)" % [sky_fac, str(seen_sky.keys())])
		w_sky.free()

	# 3. Participating battle factions across all 6 factions (3 matchups) + GPU shader tumble checks
	var matchups := [
		["sunward", "chorus", 13621],
		["eclipse", "glasswrights", 13622],
		["meridian", "hullbreakers", 13623],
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
		# Deliberately set sky opts["fac"] to a DIFFERENT faction to prove sky selection never leaks in
		var w := await _build_debris_world(units, {"fac": "meridian" if p_fac != "meridian" and e_fac != "meridian" else "sunward"}, seed_v)
		var expected := [p_fac, e_fac]
		_check(w.battle_factions() == expected, "world.battle_factions() records %s vs %s (got %s)" % [p_fac, e_fac, str(w.battle_factions())])
		var living = w._living
		_check(living != null, "%s vs %s built WorldLiving" % [p_fac, e_fac])
		if living != null:
			var scrap_nodes: Array = []
			var legacy_nodes: Array = []
			var seen_factions := {}
			var total_instances := 0
			var gpu_pbr_ok := true
			var phase_and_rate_ok := true
			for child in living.get_children():
				if child is MultiMeshInstance3D:
					var mmi := child as MultiMeshInstance3D
					if mmi.name.begins_with("WreckScrap_"):
						scrap_nodes.append(mmi)
						var wf := String(mmi.get_meta("wreck_faction", ""))
						seen_factions[wf] = int(seen_factions.get(wf, 0)) + mmi.multimesh.instance_count
						total_instances += mmi.multimesh.instance_count
						_check(mmi.material_override == null, "%s renders per-surface GPU PBR tumble materials (material_override == null)" % mmi.name)
						_check(mmi.has_meta("wreck_piece"), "%s sets wreck_piece meta for LookRim front fill" % mmi.name)
						_check(not (mmi.multimesh.mesh is PrimitiveMesh), "%s uses authored mesh, no fallback box" % mmi.name)
						var mm: MultiMesh = mmi.multimesh
						var sc_mesh: Mesh = mm.mesh
						if not mm.use_custom_data or mm.instance_count <= 0:
							gpu_pbr_ok = false
						for si in sc_mesh.get_surface_count():
							var sm := sc_mesh.surface_get_material(si) as ShaderMaterial
							if sm == null or sm.shader == null or sm.shader.code.contains("EMISSION") \
									or sm.get_shader_parameter("use_pbr_maps") != true \
									or sm.get_shader_parameter("pbr_has_albedo") != true \
									or sm.get_shader_parameter("pbr_has_orm") != true \
									or sm.get_shader_parameter("pbr_has_normal") != true \
									or absf(float(sm.get_shader_parameter("tumble_k")) - LIVING.TUMBLE_K) > 1e-5 \
									or float(sm.get_shader_parameter("tumble_clock")) >= 0.0:
								gpu_pbr_ok = false
					elif mmi.name.begins_with("WreckKit_"):
						legacy_nodes.append(mmi)
			var clear_ok: bool = not living._wreck_slots.is_empty()
			for slot in living._wreck_slots:
				var sc_v := float(slot["scale"])
				var cd: Color = slot["cd"]
				var rate := Vector3(cd.r, cd.g, cd.b).length()
				var cap_rate := LIVING.tumble_rate(sc_v)
				if cd.a < -1e-4 or cd.a >= 1.0 + 1e-4 or rate <= 0.0 or rate > cap_rate + 1e-5:
					phase_and_rate_ok = false
				# Verify continuous smooth rotation from t = 0 with zero first-step snap (no 120-deg jump!)
				var a0 := LIVING.wreck_tumble_angle(cd, sc_v, 0.0)
				var a_step := LIVING.wreck_tumble_angle(cd, sc_v, 1.0 / 60.0)
				var a_sec := LIVING.wreck_tumble_angle(cd, sc_v, 1.0)
				var d_step := absf(a_step - a0)
				var d_sec := absf(a_sec - a0)
				if absf(a0 - cd.a * 6.2831) > 1e-5:
					phase_and_rate_ok = false
				if d_step <= 0.0 or d_step > cap_rate * (1.0 / 60.0) + 1e-5:
					phase_and_rate_ok = false
				if d_sec <= 0.0 or d_sec > cap_rate + 1e-5:
					phase_and_rate_ok = false
				# Preserve #1359 4-unit ship clear zone on spawned hero slots
				var smmi: MultiMeshInstance3D = slot["mmi"]
				var rad_s := LIVING._piece_radius(smmi.multimesh.mesh) * sc_v
				var orig: Vector3 = (slot["xf"] as Transform3D).origin
				var near_hex: Vector3 = debris_hexes[0]
				var best_d := INF
				for hp in debris_hexes:
					var d := Vector2(orig.x - hp.x, orig.z - hp.z).length()
					if d < best_d:
						best_d = d
						near_hex = hp
				if not LIVING._clear_of_hexes(orig - near_hex, rad_s):
					clear_ok = false
			_check(not scrap_nodes.is_empty() and legacy_nodes.is_empty(),
				"%s vs %s spawns authored WreckScrap batches only (scraps=%d, legacy=%d, total_instances=%d)" % [p_fac, e_fac, scrap_nodes.size(), legacy_nodes.size(), total_instances])
			# Max quality places 9 to 13 small scraps and 3 to 6 larger ones per hex.
			_check(living._wreck_slots.size() == debris_hexes.size()
				and total_instances >= 12 * debris_hexes.size() and total_instances <= 19 * debris_hexes.size(),
				"%s vs %s keeps the scatter density across %d hexes (%d pieces)" % [p_fac, e_fac, debris_hexes.size(), total_instances])
			var only_expected := true
			for wf in seen_factions.keys():
				if not expected.has(wf):
					only_expected = false
			_check(only_expected and seen_factions.has(p_fac) and seen_factions.has(e_fac),
				"%s vs %s spawns scraps strictly from both participating factions (%s)" % [p_fac, e_fac, str(seen_factions)])
			_check(gpu_pbr_ok, "%s vs %s wraps every multi-material surface with GPU PBR vertex-tumble shader" % [p_fac, e_fac])
			_check(phase_and_rate_ok, "%s vs %s GPU tumble starts continuously at t=0 (zero snap) within AS14 cap" % [p_fac, e_fac])
			_check(clear_ok, "%s vs %s preserves the 4-unit ship clear zone on spawned debris hexes" % [p_fac, e_fac])
			# Step _process() to verify zero runtime script/shader errors under GPU tumble
			living._process(1.0 / 60.0)
			living._process(0.5)
		w.free()

	# Verify original cached meshes in faction_wreck_pieces() were NOT mutated by tumble shader wrapping
	for fac in LIVING.FACTION_SCRAP_FACTIONS:
		var raw_entries := LIVING.faction_wreck_pieces(fac)
		var still_std := raw_entries.all(func(e):
			var m := e["mesh"] as Mesh
			return m.get_surface_count() > 0 and m.surface_get_material(0) is StandardMaterial3D)
		_check(still_std, "%s static faction_wreck_pieces() retains unmodified StandardMaterial3D surfaces" % fac)

	# 4. Real multi-hex void hole built through BOARD + BV.build() (populated roster AND empty roster)
	var hexes := []
	for q in range(-5, 6):
		for r in range(-5, 6):
			if absi(q + r) <= 5:
				hexes.append({"q": q, "r": r})
	var hole_cells := _disk(Vector2i(0, 0), 2) + [[3, -1], [3, -2]]

	var rules_hole := StubRules.new()
	rules_hole.v = {
		"hexes": hexes,
		"terrain": {},
		"units": [
			{"id": "p1", "side": "player", "fac": "chorus", "q": -4, "r": 0},
			{"id": "e1", "side": "enemy", "fac": "eclipse", "q": 4, "r": 0},
		],
		"map": {"holes": [{"kind": "hulk", "cells": hole_cells}]},
	}
	rules_hole.w = {"seed": 1362, "biome": {"rock": "stone", "planet": 0}}
	var board_hole: Node3D = BOARD.new()
	root.add_child(board_hole)
	board_hole.build(rules_hole)
	var hole_debris: Array = board_hole.find_children("*", "Node3D", true, false).filter(func(n): return n.has_meta("hole_debris"))
	var hole_meshes: Array = []
	for hd in hole_debris:
		hole_meshes.append_array(hd.find_children("*", "MeshInstance3D", true, false))
	var hole_ok := not hole_debris.is_empty() and not hole_meshes.is_empty() and hole_meshes.all(func(mi: MeshInstance3D):
		var wf := String(mi.get_meta("wreck_faction", ""))
		return (wf == "chorus" or wf == "eclipse") and mi.material_override == null and not (mi.mesh is PrimitiveMesh))
	_check(hole_ok, "real multi-hex void hole (BOARD -> BV.build) spawns authored chorus/deathless scraps (%d hexes, %d pieces)" % [hole_debris.size(), hole_meshes.size()])
	board_hole.free()

	# Real multi-hex void hole with empty roster -> consistent deterministic voidsworn/corsair authored scraps
	var rules_empty_hole := StubRules.new()
	rules_empty_hole.v = {
		"hexes": hexes,
		"terrain": {},
		"units": [],
		"map": {"holes": [{"kind": "hulk", "cells": hole_cells}]},
	}
	rules_empty_hole.w = {"seed": 1362, "biome": {"rock": "stone", "planet": 0}}
	var board_empty_hole: Node3D = BOARD.new()
	root.add_child(board_empty_hole)
	board_empty_hole.build(rules_empty_hole)
	var empty_hole_debris: Array = board_empty_hole.find_children("*", "Node3D", true, false).filter(func(n): return n.has_meta("hole_debris"))
	var empty_hole_meshes: Array = []
	for hd in empty_hole_debris:
		empty_hole_meshes.append_array(hd.find_children("*", "MeshInstance3D", true, false))
	var empty_hole_ok := not empty_hole_meshes.is_empty() and empty_hole_meshes.all(func(mi: MeshInstance3D):
		var wf := String(mi.get_meta("wreck_faction", ""))
		return (wf == "sunward" or wf == "hullbreakers") and mi.material_override == null)
	_check(empty_hole_ok, "real multi-hex void hole with empty roster uses unified voidsworn/corsair authored scraps (%d pieces)" % empty_hole_meshes.size())
	board_empty_hole.free()

	# 5. Real board.add_wreck() calls (explicit fac, unit fac lookup, battle fallback, empty roster fallback)
	var rules_w := StubRules.new()
	rules_w.v = {
		"hexes": hexes,
		"terrain": {"-2,0": "hulk"},
		"units": [
			{"id": "u_ithar", "side": "player", "fac": "glasswrights", "q": -3, "r": 0},
			{"id": "u_heg", "side": "enemy", "fac": "meridian", "q": 3, "r": 0},
		],
		"map": {},
	}
	rules_w.w = {"seed": 1362, "biome": {"rock": "stone", "planet": 0}}
	var board_w: Node3D = BOARD.new()
	root.add_child(board_w)
	board_w.build(rules_w)

	var snap_bits := func(bd: Node3D) -> Dictionary:
		var out := {}
		for n in bd.props.get_children():
			if not n.has_meta("wreck_bit"):
				continue
			if n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null:
				var mmi := n as MultiMeshInstance3D
				out[mmi.get_instance_id()] = {
					"count": mmi.multimesh.instance_count,
					"faction": String(mmi.get_meta("wreck_faction", "")),
					"mat_override": mmi.material_override,
				}
			elif n is MeshInstance3D:
				out[n.get_instance_id()] = {
					"count": 1,
					"faction": String(n.get_meta("wreck_faction", "")),
					"mat_override": (n as MeshInstance3D).material_override,
				}
		return out
	var diff_bits := func(before_s: Dictionary, after_s: Dictionary) -> Array:
		var added: Array = []
		for id in after_s:
			var a_row: Dictionary = after_s[id]
			var prev_n: int = int((before_s.get(id, {}) as Dictionary).get("count", 0))
			for _k in maxi(0, int(a_row["count"]) - prev_n):
				added.append(a_row)
		return added

	var before_explicit: Dictionary = snap_bits.call(board_w)
	board_w.add_wreck("kill_explicit", 1, 0, false, "chorus")
	var added_explicit: Array = diff_bits.call(before_explicit, snap_bits.call(board_w))
	_check(added_explicit.size() == 2 and added_explicit.all(func(r: Dictionary):
		return String(r["faction"]) == "chorus" and r["mat_override"] == null),
		"real board.add_wreck(explicit='chorus') spawns authored chorus scraps (%d bits)" % added_explicit.size())

	var before_unit: Dictionary = snap_bits.call(board_w)
	board_w.add_wreck("u_ithar", -1, 1)
	var added_unit: Array = diff_bits.call(before_unit, snap_bits.call(board_w))
	_check(added_unit.size() == 2 and added_unit.all(func(r: Dictionary):
		return String(r["faction"]) == "glasswrights" and r["mat_override"] == null),
		"real board.add_wreck(unit_id='u_ithar') spawns authored ithar scraps (%d bits)" % added_unit.size())

	var before_battle: Dictionary = snap_bits.call(board_w)
	board_w.add_wreck("unknown_ship", 0, 1)
	var added_battle: Array = diff_bits.call(before_battle, snap_bits.call(board_w))
	_check(added_battle.size() == 2 and added_battle.all(func(r: Dictionary):
		var wf := String(r["faction"])
		return (wf == "glasswrights" or wf == "meridian") and r["mat_override"] == null),
		"real board.add_wreck(unknown id) spawns battle-matched ithar/hegemony scraps (%d bits)" % added_battle.size())
	board_w.free()

	# Real board.add_wreck() with empty roster -> consistent deterministic voidsworn/corsair authored scraps
	var rules_empty_w := StubRules.new()
	rules_empty_w.v = {"hexes": hexes, "terrain": {}, "units": [], "map": {}}
	rules_empty_w.w = {"seed": 1362, "biome": {"rock": "stone", "planet": 0}}
	var board_empty_w: Node3D = BOARD.new()
	root.add_child(board_empty_w)
	board_empty_w.build(rules_empty_w)
	var before_fb: Dictionary = snap_bits.call(board_empty_w)
	board_empty_w.add_wreck("kill_fb", 1, 0)
	var added_fb: Array = diff_bits.call(before_fb, snap_bits.call(board_empty_w))
	_check(added_fb.size() == 2 and added_fb.all(func(r: Dictionary):
		var wf := String(r["faction"])
		return (wf == "sunward" or wf == "hullbreakers") and r["mat_override"] == null),
		"real board.add_wreck() on empty roster uses unified voidsworn/corsair authored scraps (%d bits)" % added_fb.size())
	board_empty_w.free()


# Issue 4529: what keeps one loose board scrap from matching the charred derelicts, or "" when it does.
const CHARRED_MAX := 0.045   # the derelicts' own ceiling (DEAD.HULK_BAND), written out so the test cannot drift with it

func _scrap_fault(mmi: MultiMeshInstance3D) -> String:
	var fac := String(mmi.get_meta("wreck_faction", ""))
	if not mmi.has_meta(DEAD.META):
		return "%s: no dead_wreck tag" % mmi.name
	if mmi.material_override != null or mmi.multimesh.mesh.get_surface_count() < 2:
		return "%s: lost its own surfaces" % mmi.name
	for si in mmi.multimesh.mesh.get_surface_count():
		var m := mmi.multimesh.mesh.surface_get_material(si) as StandardMaterial3D
		if m == null or not DEAD.is_dead_material(m):
			return "%s surface %d: live paint" % [mmi.name, si]
		var luma := DEAD.effective_luma(DEAD.texture_mean(m), m.albedo_color)
		if luma > CHARRED_MAX + 1e-4 or luma <= 0.0:
			return "%s surface %d: luminance %.4f" % [mmi.name, si, luma]
		if m.metallic > DEAD.metallic_cap(fac) + 1e-5 or m.roughness < DEAD.ROUGHNESS - 1e-5 or m.roughness_texture != null \
				or m.metallic_specular > DEAD.SPECULAR_MAX + 1e-5 or m.emission_enabled:
			return "%s surface %d: shiny" % [mmi.name, si]
		if not m.detail_enabled or m.detail_albedo == null:
			return "%s surface %d: no scorch" % [mmi.name, si]
	return ""


func _loose_scraps(board: Node3D) -> Array:
	return board.props.get_children().filter(func(n): return n is MultiMeshInstance3D and n.has_meta("wreck_bit"))


func _check_charred_board_scraps() -> void:
	_check(DEAD.HULK_BAND.y <= CHARRED_MAX + 1e-6 and DEAD.SCRAP_BAND.y <= CHARRED_MAX + 1e-6 and LIVING.SCRAP_ALBEDO_MAX <= CHARRED_MAX + 1e-6,
		"loose scraps share the charred derelicts' %.3f ceiling (scrap band %.3f, drifting scrap %.3f)" % [CHARRED_MAX, DEAD.SCRAP_BAND.y, LIVING.SCRAP_ALBEDO_MAX])
	var hexes := []
	for h in _disk(Vector2i.ZERO, 3):
		hexes.append({"q": h[0], "r": h[1]})
	for pair in [["sunward", "hullbreakers"], ["eclipse", "meridian"], ["glasswrights", "chorus"]]:
		var kit := {}
		for entry in LIVING.faction_wreck_entries(pair):
			var paint := []
			for si in entry["mesh"].get_surface_count():
				var m := entry["mesh"].surface_get_material(si) as StandardMaterial3D
				paint.append([m, m.albedo_color, m.metallic, m.roughness, m.roughness_texture, m.detail_enabled, m.has_meta(DEAD.META)])
			kit[entry["mesh"]] = paint
		for terrain: String in ["debris", "hulk"]:
			var rules := StubRules.new()
			rules.v = {"hexes": hexes, "terrain": {"-2,0": terrain, "0,-2": terrain, "2,0": terrain}, "map": {}, "units": [
				{"id": "p", "side": "player", "fac": pair[0], "q": -3, "r": 0},
				{"id": "e", "side": "enemy", "fac": pair[1], "q": 3, "r": 0}]}
			rules.w = {"seed": 4529, "biome": {"rock": "stone", "planet": 0}}
			var board: Node3D = BOARD.new()
			board.props_world = false   # the board draws its own debris hexes
			root.add_child(board)
			board.build(rules)
			var scraps := _loose_scraps(board)
			var pieces := 0
			for mmi: MultiMeshInstance3D in scraps:
				pieces += mmi.multimesh.instance_count
			var faults := scraps.map(_scrap_fault).filter(func(why): return why != "")
			_check(pieces == (15 if terrain == "debris" else 6) and faults.is_empty(),
				"%s hexes, %s: %d loose scraps in %d batches are charred wrecks %s" % [terrain, " and ".join(pair), pieces, scraps.size(), "; ".join(faults)])
			if terrain == "debris":
				for fac: String in pair:
					board.add_wreck("kill_" + fac, 0, 1 if fac == pair[0] else 2, false, fac)
				var after := _loose_scraps(board)
				var late := after.map(_scrap_fault).filter(func(why): return why != "")
				# batches that differ only in shadow wear one cooled copy
				var copies := {}
				for mmi: MultiMeshInstance3D in after:
					copies[mmi.multimesh.mesh] = true
				_check(late.is_empty() and copies.size() <= kit.size(),
					"fresh kills, %s: scraps are charred and share %d cooled meshes for %d kit pieces %s" % [" and ".join(pair), copies.size(), kit.size(), "; ".join(late)])
			board.free()
		var touched := 0
		for mesh: Mesh in kit:
			for si in mesh.get_surface_count():
				var m := mesh.surface_get_material(si) as StandardMaterial3D
				touched += int([m, m.albedo_color, m.metallic, m.roughness, m.roughness_texture, m.detail_enabled, m.has_meta(DEAD.META)] != kit[mesh][si])
		_check(kit.size() == 6 and touched == 0, "cooling leaves the shared %s kit as it was (%d surfaces changed)" % [" and ".join(pair), touched])


func _check_zero_cpu_tumble_and_leaks() -> void:
	# 1. Verify zero per-frame CPU set_instance_transform tumble loop in world_living.gd
	var liv_src := FileAccess.get_file_as_string("res://world/world_living.gd")
	_check(not liv_src.contains("_step_wreck_tumbles") and not liv_src.contains("_wreck_tumble_batches"),
		"world_living.gd has zero CPU per-frame wreck tumble loop")
	var proc_idx := liv_src.find("func _process(")
	var proc_end := liv_src.find("\nfunc ", proc_idx + 1)
	var proc_body := liv_src.substr(proc_idx, proc_end - proc_idx) if proc_idx >= 0 and proc_end > proc_idx else ""
	_check(proc_body != "" and not proc_body.contains("set_instance_transform"),
		"world_living.gd:_process() has ZERO per-frame set_instance_transform calls")
	_check(liv_src.contains("TANGENT = R * TANGENT;") and liv_src.contains("BINORMAL = R * BINORMAL;"),
		"WRECK_SHADER rotates TANGENT and BINORMAL alongside VERTEX and NORMAL for lossless normal maps")

	# 2. Repeated battle build/free cycles (#3055 battle reuse): verify RenderingServer & node counts do not leak
	var cycle_matchups := [
		["sunward", "hullbreakers", 2001],
		["chorus", "glasswrights", 2002],
		["eclipse", "meridian", 2003],
		["sunward", "chorus", 2004],
	]
	var children_after_2 := 0
	var nodes_after_2 := 0
	var orphans_after_2 := 0
	var rs_objs_after_2 := 0
	var res_after_2 := 0
	for ci in cycle_matchups.size():
		var pair: Array = cycle_matchups[ci]
		var units := [
			{"id": "p", "side": "player", "fac": String(pair[0]), "q": -3, "r": 0},
			{"id": "e", "side": "enemy", "fac": String(pair[1]), "q": 3, "r": 0},
		]
		var w := await _build_debris_world(units, {}, int(pair[2]))
		if w._living != null:
			w._living._process(1.0 / 60.0)
			w._living._process(1.0 / 60.0)
		w.free()
		await process_frame
		await process_frame
		if ci == 1:
			children_after_2 = root.get_child_count()
			nodes_after_2 = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
			orphans_after_2 = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
			rs_objs_after_2 = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
			res_after_2 = int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var children_after_4 := root.get_child_count()
	var nodes_after_4 := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans_after_4 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var rs_objs_after_4 := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
	var res_after_4 := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	_check(children_after_4 == children_after_2,
		"repeated battle cycles keep root child count constant in steady state (%d == %d)" % [children_after_4, children_after_2])
	_check(nodes_after_4 <= nodes_after_2 and orphans_after_4 == 0 and orphans_after_2 == 0,
		"repeated battle cycles leak zero nodes or orphans (nodes %d->%d, orphans %d->%d)" % [nodes_after_2, nodes_after_4, orphans_after_2, orphans_after_4])
	_check(rs_objs_after_4 <= rs_objs_after_2,
		"repeated battle cycles leak zero RenderingServer frame objects (%d->%d)" % [rs_objs_after_2, rs_objs_after_4])
	_check(res_after_4 <= res_after_2,
		"repeated battle cycles leak zero steady-state resources (%d->%d)" % [res_after_2, res_after_4])

	# 3. Static cache teardown
	LIVING.clear_static()
	BV.clear_static()
	_check(LIVING._faction_wreck_cache.is_empty() and LIVING._faction_tumble_cache.is_empty()
		and LIVING._wreck_mesh_cache.is_empty() and LIVING._wreck_kit_strict_cache.is_empty()
		and LIVING._piece_radii.is_empty(),
		"LIVING.clear_static() clears all wreck and tumble GPU caches cleanly")


func _run() -> void:
	OS.add_logger(_err_log)
	_check_assets_and_materials()
	_check_hull_chunks()
	_check_missing_hulks()
	await _check_faction_matching_and_resolver()
	_check_charred_board_scraps()
	await _check_zero_cpu_tumble_and_leaks()
	OS.remove_logger(_err_log)
	_check(_err_log.count == 0, "zero script or shader errors (%d: %s)" % [_err_log.count, "; ".join(_err_log.lines)])
	print("debris_scraps_1362_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)
