extends SceneTree
# Builds the game's ships, rocks and backdrop into Godot resources with GPU-compressed textures, once, so the game loads
# fast (no runtime glTF or WebP decoding). Run headless from the project folder:
#   godot --headless --path godot --script res://render/build_assets.gd -- --repo <folder with hulls_hi/ hulls/ rocks_hi/>
#       [--hi <folder with the 8K flagship .glb files>] [--env <folder with sky_deadstar_8k.png>] [--force]
# Writes res://gen/hulls/<code>.res (a Mesh with its material), res://gen/hi/<code>.scn (the 8K flagships as scenes),
# res://gen/rocks/<code>.res, res://gen/sky.res and res://gen/manifest.json. Textures are mipmapped and compressed
# (S3TC/RGTC) so the GPU reads them as they are.
# Issue 592: --ships-only refreshes only the ship cache (gen/ships, gen/damage, gen/wreck and the manifest's "ships") from
# assets/ships: the recipe's stage 7 install runs it, so the game reads a newly installed hull, never the cached old one, and an
# old hull's damage and wreck entries go with it. --gen DIR and --ships DIR move the cache and the ship folders (the install
# test, render/test/install_refresh_check.gd, runs in user://).

const HT := preload("res://render/hull_table.gd")
# bump when the generated files change shape; tools/pc/play_godot.bat rebuilds when gen\v<N>.txt is missing
const GEN_VERSION := 3

var repo := ""
var hi_dir := ""
var env_dir := ""
var force := false
var max_s := 0.0            # --max-seconds N: stop starting new items after N seconds (the next run carries on)
var t_start := 0
var out_of_time := false
var manifest := {"hulls": {}, "hi": {}, "rocks": {}, "sky": "", "ships": {}}
var ships_only := false
var gen_root := "res://gen"
var ships_base := "res://assets/ships"
var start_manifest_ok := false   # issue 3081: the run began from a readable manifest (the stale-part prune needs it)
var import_failures: Array = []   # issue 3081: hulls or parts this run could not import (any one stops the prune)
var shared_tex := true            # issue 4043: share compressed ship textures in gen/tex/ (VS_SHARED_SHIP_TEX=0 turns off)
var prune_hi := true              # issue 4043: skip and prune gen/hi scenes covered by gen/ships (VS_PRUNE_SUPERSEDED_HI=0 turns off)
var built_tex := {}               # key_files written or verified in gen/tex/ during this run


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		match a[i]:
			"--repo": repo = a[i + 1]; i += 1
			"--hi": hi_dir = a[i + 1]; i += 1
			"--env": env_dir = a[i + 1]; i += 1
			"--force": force = true
			"--max-seconds": max_s = float(a[i + 1]); i += 1
			"--ships-only": ships_only = true
			"--gen": gen_root = a[i + 1]; i += 1
			"--ships": ships_base = a[i + 1]; i += 1
		i += 1
	if repo == "":
		repo = ProjectSettings.globalize_path("res://").get_base_dir().get_base_dir()
	shared_tex = OS.get_environment("VS_SHARED_SHIP_TEX") != "0"
	prune_hi = OS.get_environment("VS_PRUNE_SUPERSEDED_HI") != "0"
	var t0 := Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(gen_root))
	t_start = Time.get_ticks_msec()
	var old = _read_json(gen_root.path_join("manifest.json"))
	start_manifest_ok = old is Dictionary
	if old is Dictionary and not force:
		manifest = old
		for k in ["hulls", "hi", "rocks", "ships"]:
			if not manifest.has(k):
				manifest[k] = {}
	if ships_only:
		_build_a4_ships()
		# A sliced install uses next_ship as its resume cursor. It cannot certify a full build.
		if not import_failures.is_empty():
			manifest["complete"] = false
		_save_manifest()
		print("[assets] ships refreshed: %d A4 ships in %s" % [manifest["ships"].size(), gen_root.path_join("manifest.json")])
		quit(0)
		return
	# Invalidate any previous completion before saving incremental progress.
	manifest["complete"] = false
	if not _save_manifest():
		quit(1)
		return
	for d in ["hulls", "hi", "rocks"]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(gen_root.path_join(d)))
	var codes := {}
	for k in HT.AI_HULLS:
		codes[HT.AI_HULLS[k]] = true
	for code in codes:
		_build_hull(code)
	if hi_dir != "":
		for code in HT.HI_FILES:
			_build_hi(code)
	_build_a4_ships()
	_build_rocks()
	_build_sky()
	# the A3 asteroid field placements (seed 7), used as backdrop dressing round the board (render/backdrop.gd)
	for p in [env_dir.path_join("asteroids.json"), repo.path_join("contrib/opus/enginetest/assets/env/asteroids.json")]:
		if p != "" and FileAccess.file_exists(p):
			var field_path := gen_root.path_join("asteroids.json")
			var af := FileAccess.open(field_path, FileAccess.WRITE)
			af.store_string(FileAccess.get_file_as_string(p))
			af.close()
			manifest["field"] = field_path
			break
	manifest["version"] = GEN_VERSION
	if out_of_time or manifest.has("next_ship") or not import_failures.is_empty():
		_save_manifest()
		print("[assets] incomplete: run again to finish (progress kept), failed imports: ", import_failures)
		quit(2)
		return
	manifest["complete"] = true
	if not _save_manifest():
		quit(1)
		return
	var vf := FileAccess.open(gen_root.path_join("v%d.txt" % GEN_VERSION), FileAccess.WRITE)
	if vf == null or not vf.store_string("built"):
		quit(1)
		return
	vf.close()
	print("[assets] done in %.1f s: %d hulls, %d max-detail, %d rocks, sky %s" % [(Time.get_ticks_msec() - t0) / 1000.0,
		manifest["hulls"].size(), manifest["hi"].size(), manifest["rocks"].size(), manifest["sky"] != ""])
	quit(0)


# Artoo (PR 2689): a plain fallback hull bakes its faction finish into its material, so a finish-only change must refresh
# that hull even while GEN_VERSION stays current. The finish key is checked for the hull cache only; other caches pass "".
func _cached(table: Dictionary, code: String, out: String, finish := "") -> bool:
	if force or not table.has(code) or not FileAccess.file_exists(out) or int(table[code].get("v", 0)) < GEN_VERSION:
		return false
	return finish == "" or str(table[code].get("finish", "")) == finish


# Defer uncached items past the deadline and leave the version marker unset for the next run.
func _current(table: Dictionary, code: String, out: String, finish := "") -> bool:
	if _cached(table, code, out, finish):
		return true
	if max_s > 0.0 and (Time.get_ticks_msec() - t_start) / 1000.0 > max_s:
		out_of_time = true
		return true
	_save_manifest()
	return false


func _save_manifest() -> bool:
	var f := FileAccess.open(gen_root.path_join("manifest.json"), FileAccess.WRITE)
	if f == null or not f.store_string(JSON.stringify(manifest, "  ")):
		return false
	f.flush()
	return f.get_error() == OK


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _find(name: String) -> String:
	for d in ["hulls_hi", "hulls"]:
		var p := repo.path_join(d).path_join(name)
		if FileAccess.file_exists(p):
			return p
	return ""


# ---------------------------------------------------------------- textures

func _tex(path: String, normal := false, srgb := true) -> Texture2D:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var img := Image.new()
	var bytes := FileAccess.get_file_as_bytes(path)
	var err := ERR_FILE_UNRECOGNIZED
	if path.ends_with(".webp"):
		err = img.load_webp_from_buffer(bytes)
	elif path.ends_with(".png"):
		err = img.load_png_from_buffer(bytes)
	elif path.ends_with(".jpg"):
		err = img.load_jpg_from_buffer(bytes)
	if err != OK:
		push_warning("texture not loaded: " + path)
		return null
	return _compress(img, normal, srgb)


func _normalize_image(img: Image) -> void:
	if img.is_compressed():
		img.decompress()
	if img.has_mipmaps():
		img.clear_mipmaps()
	var want_fmt := Image.FORMAT_RGBA8 if img.detect_alpha() != Image.ALPHA_NONE else Image.FORMAT_RGB8
	if img.get_format() != want_fmt:
		img.convert(want_fmt)


func _shared_tex_key(img: Image, normal: bool) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var hdr := PackedByteArray()
	hdr.resize(16)
	hdr.encode_u32(0, img.get_width())
	hdr.encode_u32(4, img.get_height())
	hdr.encode_u32(8, img.get_format())
	hdr.encode_u32(12, 1 if normal else 0)
	ctx.update(hdr)
	ctx.update(img.get_data())
	return "%s_%s.res" % [ctx.finish().hex_encode().substr(0, 20), "n" if normal else "c"]


func _shared_ship_tex(img: Image, normal: bool, used_tex: Dictionary) -> Texture2D:
	_normalize_image(img)
	var key_file := _shared_tex_key(img, normal)
	var tex_dir := gen_root.path_join("tex")
	var tex_path := tex_dir.path_join(key_file)
	var shared: Texture2D = null
	if (not force or built_tex.has(key_file)) and FileAccess.file_exists(tex_path):
		shared = ResourceLoader.load(tex_path, "Texture2D", ResourceLoader.CACHE_MODE_REUSE) as Texture2D
		if shared != null:
			var simg := shared.get_image()
			if simg == null or simg.is_empty():
				shared = null
	if shared == null:
		var built := _compress(img, normal)
		var tmp_path := tex_dir.path_join(".tmp_%d_%s" % [OS.get_process_id(), key_file])
		var save_err := ResourceSaver.save(built, tmp_path, ResourceSaver.FLAG_COMPRESS)
		if save_err != OK:
			push_warning("shared texture save failed (%d): %s" % [save_err, tmp_path])
			return null
		var tmp_abs := ProjectSettings.globalize_path(tmp_path)
		var tex_abs := ProjectSettings.globalize_path(tex_path)
		var ren_err := DirAccess.rename_absolute(tmp_abs, tex_abs)
		if ren_err != OK:
			if FileAccess.file_exists(tex_path):
				DirAccess.remove_absolute(tex_abs)
				ren_err = DirAccess.rename_absolute(tmp_abs, tex_abs)
			if ren_err != OK:
				DirAccess.remove_absolute(tmp_abs)
				push_warning("shared texture rename failed (%d): %s" % [ren_err, tex_path])
				return null
		var mode := ResourceLoader.CACHE_MODE_REPLACE if force else ResourceLoader.CACHE_MODE_REUSE
		shared = ResourceLoader.load(tex_path, "Texture2D", mode) as Texture2D
		if shared == null:
			push_warning("shared texture reload failed: %s" % tex_path)
			return null
	built_tex[key_file] = true
	used_tex[key_file] = true
	return shared


func _compress(img: Image, normal := false, _srgb := true) -> Texture2D:
	_normalize_image(img)
	img.generate_mipmaps()
	# the ship texture rule (godot/assets/ships/README.md, A4): BC7 high quality for colour, ORM and emissive; BC5 for
	# normal maps (RGTC from the normal source); mipmaps on; nothing HDR. Falls back to S3TC where BC7 is unavailable.
	if normal:
		# Issue 1777 (engine audit item): this already writes true BC5. Godot 4.7 has no Image.COMPRESS_RGTC; S3TC with the
		# normal source compresses the two normal channels as RGTC_RG (BC5, 8 bits each), measured in
		# render/test/ship_look_v2_check.gd, which fails if that ever changes.
		img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
	elif img.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC) != OK:
		img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------- the game's hull format (ships3d.js decodeAIHull)

func _decode(j: Dictionary) -> Dictionary:
	var ext: Array = j["ext"]
	var p := Marshalls.base64_to_raw(j["p"])
	var q := Marshalls.base64_to_raw(j["q"])
	var ib := Marshalls.base64_to_raw(j["i"])
	var n := p.size() / 6
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	pos.resize(n)
	nor.resize(n)
	var ex := float(ext[0]) / 32767.0
	var ey := float(ext[1]) / 32767.0
	var ez := float(ext[2]) / 32767.0
	for v in n:
		pos[v] = Vector3(p.decode_s16(v * 6) * ex, p.decode_s16(v * 6 + 2) * ey, p.decode_s16(v * 6 + 4) * ez)
		nor[v] = Vector3(q.decode_s8(v * 3), q.decode_s8(v * 3 + 1), q.decode_s8(v * 3 + 2)).normalized()
	var idx := PackedInt32Array()
	if bool(j.get("i32", false)):
		idx = ib.to_int32_array()
	else:
		idx.resize(ib.size() / 2)
		for k in idx.size():
			idx[k] = ib.decode_u16(k * 2)
	# Godot's winding is the reverse of glTF's and Babylon's: swap two corners of every triangle
	for k in range(0, idx.size() - 2, 3):
		var t := idx[k + 1]
		idx[k + 1] = idx[k + 2]
		idx[k + 2] = t
	var out := {"pos": pos, "nor": nor, "idx": idx}
	if j.has("u"):
		var u := Marshalls.base64_to_raw(j["u"])
		var uv := PackedVector2Array()
		uv.resize(n)
		for v in n:
			uv[v] = Vector2(u.decode_u16(v * 4) / 65535.0, 1.0 - u.decode_u16(v * 4 + 2) / 65535.0)
		out["uv"] = uv
	if j.has("a"):
		var a := Marshalls.base64_to_raw(j["a"])
		var col := PackedColorArray()
		col.resize(n)
		for v in n:
			var k := a[v] / 255.0
			col[v] = Color(k, k, k, 1.0)
		out["col"] = col
	return out


func _mesh(d: Dictionary, mat: Material) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = d["pos"]
	arr[Mesh.ARRAY_NORMAL] = d["nor"]
	if d.has("uv"):
		arr[Mesh.ARRAY_TEX_UV] = d["uv"]
	if d.has("col"):
		arr[Mesh.ARRAY_COLOR] = d["col"]
	arr[Mesh.ARRAY_INDEX] = d["idx"]
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	if d.has("uv"):
		# tangents for the normal map
		var st := SurfaceTool.new()
		st.create_from(am, 0)
		st.generate_tangents()
		am = st.commit()
	am.surface_set_material(0, mat)
	return am


func _fac_of(code: String) -> String:
	for k in HT.AI_HULLS:
		if HT.AI_HULLS[k] == code:
			var f: String = k.split("|")[0]
			return f
	return "hegemony"


func _build_hull(code: String) -> void:
	var out := gen_root.path_join("hulls/%s.res" % code)
	var fac := _fac_of(code)
	var fin := HT.finish(fac)
	if _current(manifest["hulls"], code, out, HT.finish_key(fin)):
		return
	var jp := _find(code + ".json")
	if jp == "":
		push_warning("hull missing: " + code)
		return
	var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(jp))
	var d := _decode(j)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(fin[0])
	m.metallic = fin[1]
	m.roughness = fin[2]
	m.vertex_color_use_as_albedo = d.has("col")  # the baked cavity and occlusion, per vertex
	var dir := jp.get_base_dir()
	if d.has("uv"):
		var nt := _tex(dir.path_join(code + "_n.webp"), true, false)
		if nt != null:
			m.normal_enabled = true
			m.normal_texture = nt
		var mt := _tex(dir.path_join(code + "_m.webp"), false, false)
		if mt != null:
			m.ao_enabled = true
			m.ao_texture = mt
			m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
			m.ao_light_affect = 0.9
	var mesh := _mesh(d, m)
	ResourceSaver.save(mesh, out, ResourceSaver.FLAG_COMPRESS)
	var aabb := mesh.get_aabb()
	manifest["hulls"][code] = {"v": GEN_VERSION, "res": out, "fac": fac, "finish": HT.finish_key(fin), "tris": idx_tris(d), "aabb": [aabb.position.x, aabb.position.y, aabb.position.z, aabb.size.x, aabb.size.y, aabb.size.z]}
	print("[assets] hull %s (%s) %d tris" % [code, jp.get_base_dir().get_file(), idx_tris(d)])


func idx_tris(d: Dictionary) -> int:
	return (d["idx"] as PackedInt32Array).size() / 3


# ---------------------------------------------------------------- the 8K flagships

func _build_hi(code: String) -> void:
	if prune_hi and FileAccess.file_exists(ships_base.path_join(code).path_join(code + ".glb")):
		print("[assets] skipped max-detail %s (superseded by A4 ship)" % code)
		return
	var out := gen_root.path_join("hi/%s.scn" % code)
	if _current(manifest["hi"], code, out):
		return
	var files: Array = HT.HI_FILES[code]
	var root := Node3D.new()
	root.name = code
	for fname in files:
		var path := hi_dir.path_join(fname)
		if not FileAccess.file_exists(path):
			root.free()
			return
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		st.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
		if doc.append_from_file(path, st) != OK:
			push_warning("glTF not loaded: " + path)
			root.free()
			return
		var jm: Array = st.json.get("materials", [])
		var mats := st.get_materials()
		var compressed := {}
		for mi in mini(jm.size(), mats.size()):
			var bm := mats[mi] as BaseMaterial3D
			if bm == null:
				continue
			if (jm[mi] as Dictionary).has("emissiveTexture") and not ((jm[mi] as Dictionary).get("extensions", {}) as Dictionary).has("KHR_materials_emissive_strength"):
				bm.emission_energy_multiplier = 4.0   # as the A2 max mode: windows and running lights reach bloom
			_compress_material(bm, compressed)
		var scene := doc.generate_scene(st)
		root.add_child(scene)
	_own(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	ResourceSaver.save(ps, out, ResourceSaver.FLAG_COMPRESS)
	root.free()
	manifest["hi"][code] = {"v": GEN_VERSION, "res": out}
	print("[assets] max-detail %s" % code)


# ---------------------------------------------------------------- A4 kit ships (godot/assets/ships/<CODE>/)

# A4's ships: the ship scene with every child kept by name (skin_<n> and skin_<n>_heavy hull patches that a breach hole
# replaces, hp_* hard points with their metadata), plus the breach parts (<CODE>_damage.glb, for G4) and the wreck chunks.
# True chirality (+Z starboard), so the battle does not mirror these. fx/API.md section 14; godot/assets/ships/README.md.
func _build_a4_ships() -> void:
	if not manifest.has("ships"):
		manifest["ships"] = {}
	for d in ["ships", "damage", "wreck"]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(gen_root.path_join(d)))
	if shared_tex:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(gen_root.path_join("tex")))
	var base := ships_base
	var da := DirAccess.open(base)
	if da == null:
		return
	var codes := da.get_directories()
	codes.sort()
	var start := codes.bsearch(str(manifest.get("next_ship", ""))) if max_s > 0.0 else 0
	var examined := false
	for i in range(start, codes.size()):
		var code := codes[i]
		var src := base.path_join(code).path_join(code + ".glb")
		if not FileAccess.file_exists(src):
			continue
		var out := gen_root.path_join("ships/%s.scn" % code)
		# A ships-only slice examines at least one hull. A full build shares its deadline with the earlier stages.
		# Once admitted, finish the ship even if hashing it uses the remaining time.
		if (examined or not ships_only) and max_s > 0.0 and (Time.get_ticks_msec() - t_start) / 1000.0 > max_s:
			manifest["next_ship"] = code
			out_of_time = true
			# Defer _check_a4_ships() until a later slice resumes at next_ship and finishes the build.
			return
		examined = true
		# A4 re-exports ships under the same names. Check geometry and paint even when the generator version is current.
		var stamp := source_stamp(base, code)
		if manifest["ships"].has(code):
			var me: Dictionary = manifest["ships"][code]
			if str(me.get("src", "")) != stamp:
				me["v"] = 0
			# A previously interrupted import can leave a current hull with a missing part.
			for part in ["damage", "wreck"]:
				var required := FileAccess.file_exists(base.path_join(code).path_join(code + "_" + part + ".glb"))
				if required and (not me.has(part) or not FileAccess.file_exists(str(me[part]))):
					me["v"] = 0
			if int(me.get("tex_pool", 0)) != (1 if shared_tex else 0):
				me["v"] = 0
			elif shared_tex:
				var tex_files = me.get("tex")
				if not (tex_files is Array):
					me["v"] = 0
				else:
					for tf in tex_files:
						if not FileAccess.file_exists(gen_root.path_join("tex").path_join(str(tf))):
							me["v"] = 0
							break
		if _cached(manifest["ships"], code, out):
			continue
		var used_tex := {}
		var tex_arg = used_tex if shared_tex else null
		var e := {"v": GEN_VERSION, "res": out, "mirror": false, "src": stamp, "tex_pool": 1 if shared_tex else 0}
		if not _glb_to_scene(src, out, code, tex_arg):
			import_failures.append(code)
		else:
			for extra in [["_damage", gen_root.path_join("damage/%s_damage.scn")], ["_wreck", gen_root.path_join("wreck/%s_wreck.scn")]]:
				var sp := base.path_join(code).path_join(code + extra[0] + ".glb")
				if not FileAccess.file_exists(sp):
					continue
				if _glb_to_scene(sp, extra[1] % code, code + extra[0], tex_arg):
					e[extra[0].substr(1)] = extra[1] % code
				else:
					import_failures.append(code + extra[0])
					e["v"] = 0   # Retry this hull even if the source stamp is unchanged.
			if shared_tex:
				var tex_list := used_tex.keys()
				tex_list.sort()
				e["tex"] = tex_list
			manifest["ships"][code] = e
			_save_manifest()
			print("[assets] A4 ship %s%s" % [code, " (+ breach parts)" if e.has("damage") else ""])
	manifest.erase("next_ship")
	_prune_stale_parts()
	_prune_stale_tex()
	_prune_superseded_hi()
	_check_a4_ships()


# Issue 3081: a hull re-exported without breach parts or wreck chunks loses its manifest's damage and wreck rows, but the
# old scene files stayed in gen/damage and gen/wreck (19 of each on the PC, Dec 6). Nothing loads them, yet the export
# packed them, and they still named maps the package no longer carries. This removes such a scene only when the refresh
# proves it was replaced on purpose (Artoo on PR 3088): the run began from a readable manifest and imported everything it
# tried, the hull has a current row (this generator, this source stamp) that names no such part, and the hull's folder
# holds no such part glb. Anything else keeps the file and prints why.
func _prune_stale_parts() -> void:
	if not start_manifest_ok:
		print("[assets] stale part prune skipped: the run began without a readable manifest")
		return
	if not import_failures.is_empty():
		print("[assets] stale part prune skipped: imports failed this run: %s" % ", ".join(PackedStringArray(import_failures)))
		return
	for d in ["damage", "wreck"]:
		var dir := gen_root.path_join(d)
		var da := DirAccess.open(dir)
		if da == null:
			continue
		for f in da.get_files():
			var suffix := "_%s.scn" % d
			if not f.ends_with(suffix):
				continue
			var p := dir.path_join(f)
			var code := f.trim_suffix(suffix)
			var e = manifest["ships"].get(code)
			var why := ""
			if not (e is Dictionary):
				why = "no manifest row for " + code
			elif str(e.get(d, "")) == p:
				continue   # the row names it: in use
			elif int(e.get("v", 0)) != GEN_VERSION or str(e.get("src", "")) != source_stamp(ships_base, code):
				why = "the row for %s is not current" % code
			elif FileAccess.file_exists(ships_base.path_join(code).path_join(code + "_" + d + ".glb")):
				why = "%s still has a %s glb" % [code, d]
			if why != "":
				print("[assets] kept %s (%s)" % [p, why])
			elif DirAccess.remove_absolute(ProjectSettings.globalize_path(p)) == OK:
				print("[assets] removed stale %s scene %s (%s has a current row with no %s part)" % [d, p, code, d])


func _prune_stale_tex() -> void:
	if not start_manifest_ok:
		print("[assets] stale tex prune skipped: the run began without a readable manifest")
		return
	if not import_failures.is_empty():
		print("[assets] stale tex prune skipped: imports failed this run: %s" % ", ".join(PackedStringArray(import_failures)))
		return
	if out_of_time or manifest.has("next_ship"):
		print("[assets] stale tex prune skipped: ship scan did not complete")
		return
	var tex_dir := gen_root.path_join("tex")
	var da := DirAccess.open(tex_dir)
	if da == null:
		return
	var referenced := {}
	var ships = manifest.get("ships")
	if ships is Dictionary:
		for code in ships:
			var row = ships[code]
			if not (row is Dictionary):
				continue
			var tex_files = row.get("tex", [])
			if tex_files is Array:
				for tf in tex_files:
					referenced[str(tf)] = true
	for f in da.get_files():
		if not f.ends_with(".res"):
			continue
		if referenced.has(f):
			continue
		var p := tex_dir.path_join(f)
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(p)) == OK:
			print("[assets] removed stale shared tex %s" % p)


func _is_current_a4_ship(code: String) -> bool:
	var ships = manifest.get("ships")
	if not (ships is Dictionary) or not ships.has(code):
		return false
	var row = ships[code]
	if not (row is Dictionary):
		return false
	var ship_res := str(row.get("res", ""))
	if int(row.get("v", 0)) != GEN_VERSION or ship_res == "" or not FileAccess.file_exists(ship_res):
		return false
	return str(row.get("src", "")) == source_stamp(ships_base, code)


func _prune_superseded_hi() -> void:
	if not prune_hi:
		return
	if not start_manifest_ok:
		print("[assets] superseded hi prune skipped: the run began without a readable manifest")
		return
	if not import_failures.is_empty():
		print("[assets] superseded hi prune skipped: imports failed this run: %s" % ", ".join(PackedStringArray(import_failures)))
		return
	if out_of_time or manifest.has("next_ship"):
		print("[assets] superseded hi prune skipped: ship scan did not complete")
		return
	var hi = manifest.get("hi")
	if not (hi is Dictionary):
		return
	var hi_dir_path := gen_root.path_join("hi")
	var hi_dir_abs := ProjectSettings.globalize_path(hi_dir_path).replace("\\", "/").simplify_path()
	var hi_prefix := hi_dir_abs + "/"
	var changed := false
	for code in hi.keys():
		var code_s := str(code)
		if not _is_current_a4_ship(code_s):
			continue
		var hi_row = hi[code]
		var candidates: Array[String] = [hi_dir_path.path_join("%s.scn" % code_s)]
		if hi_row is Dictionary:
			var hi_res := str(hi_row.get("res", ""))
			if hi_res != "" and not candidates.has(hi_res):
				candidates.append(hi_res)
		var all_removed := true
		for candidate in candidates:
			var cand_abs := ProjectSettings.globalize_path(candidate).replace("\\", "/").simplify_path()
			if not cand_abs.begins_with(hi_prefix):
				continue
			if FileAccess.file_exists(candidate):
				if DirAccess.remove_absolute(cand_abs) == OK:
					print("[assets] removed superseded hi scene %s (covered by %s)" % [candidate, str(manifest["ships"][code_s].get("res", ""))])
				else:
					push_warning("could not remove superseded hi scene: " + candidate)
					all_removed = false
		if all_removed:
			hi.erase(code)
			changed = true
	var da := DirAccess.open(hi_dir_path)
	if da != null:
		for f in da.get_files():
			if not f.ends_with(".scn"):
				continue
			var code_s := f.trim_suffix(".scn")
			if not _is_current_a4_ship(code_s):
				continue
			var p := hi_dir_path.path_join(f)
			var p_abs := ProjectSettings.globalize_path(p).replace("\\", "/").simplify_path()
			if p_abs.begins_with(hi_prefix) and DirAccess.remove_absolute(p_abs) == OK:
				print("[assets] removed superseded hi scene %s (covered by %s)" % [p, str(manifest["ships"][code_s].get("res", ""))])
				if hi.has(code_s):
					hi.erase(code_s)
					changed = true
	if changed:
		_save_manifest()


# Shared by the builder and the install readback. The new stamp format also refreshes older ship scenes once.
static func source_stamp(base: String, code: String) -> String:
	var dir := base.path_join(code)
	var sources := {}
	for suf in ["", "_damage", "_wreck"]:
		var file_name: String = code + suf + ".glb"
		var glb := dir.path_join(file_name)
		var file := FileAccess.open(glb, FileAccess.READ)
		if file == null:
			continue
		sources[file_name] = [FileAccess.get_modified_time(glb), file.get_length(), FileAccess.get_sha256(glb)]
		for image: Dictionary in _glb_json(file).get("images", []):
			var uri := ShipSourceImages.external_image_path(image)
			if uri.is_empty() or sources.has(uri):
				continue
			var path := dir.path_join(uri)
			var map := FileAccess.open(path, FileAccess.READ)
			sources[uri] = [FileAccess.get_modified_time(path), map.get_length(), FileAccess.get_sha256(path)] if map != null else []
	return JSON.stringify(sources)


static func _glb_json(file: FileAccess) -> Dictionary:
	# Read only the first (JSON) chunk. The binary chunk can hold the hull and all its baked maps.
	if file.get_length() < 20 or file.get_32() != 0x46546C67 or file.get_32() != 2:
		return {}
	file.seek(12)
	var size := file.get_32()
	if file.get_32() != 0x4E4F534A or size > file.get_length() - file.get_position():
		return {}
	var json = JSON.parse_string(file.get_buffer(size).get_string_from_utf8())
	return json if json is Dictionary else {}


# one line per A4 ship as the game will load it: skins, heavy skins, hard points, breach holes and heavies, wreck chunks
func _check_a4_ships() -> void:
	var n := 0
	for code in manifest.get("ships", {}):
		var e: Dictionary = manifest["ships"][code]
		var c := {"skin": 0, "heavy": 0, "hp": 0, "hole": 0, "hvy": 0, "chunks": 0, "mesh": 0}
		var parts := [[str(e.get("res", "")), "ship"], [str(e.get("damage", "")), "damage"], [str(e.get("wreck", "")), "wreck"]]
		var ok := true
		for pr in parts:
			if pr[0] == "":
				continue
			var ps = load(pr[0])
			if not (ps is PackedScene):
				ok = false
				continue
			var root: Node = (ps as PackedScene).instantiate()
			for nd in root.find_children("*", "", true, false):
				var nm := str(nd.name)
				if pr[1] == "ship":
					if nm.begins_with("skin_"):
						c["heavy" if nm.ends_with("_heavy") else "skin"] += 1
					elif nm.begins_with("hp_"):
						c["hp"] += 1
					elif nd is MeshInstance3D:
						c["mesh"] += 1
				elif pr[1] == "damage":
					if nm.ends_with("_hole"):
						c["hole"] += 1
					elif nm.ends_with("_heavy"):
						c["hvy"] += 1
				elif nd is MeshInstance3D:
					c["chunks"] += 1
			root.free()
		n += 1
		print("[assets] check %s loads=%s skins=%d heavy_skins=%d hardpoints=%d hull_meshes=%d holes=%d heavies=%d wreck_chunks=%d" % [code, str(ok), c["skin"], c["heavy"], c["hp"], c["mesh"], c["hole"], c["hvy"], c["chunks"]])
	print("[assets] check: %d A4 ships in the manifest" % n)


func _glb_to_scene(path: String, out: String, name: String, used_tex = null) -> bool:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	st.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if append_ship_glb(doc, path, st) != OK:
		push_warning("glTF not loaded: " + path)
		return false
	var compressed := {}
	for m in st.get_materials():
		if m is BaseMaterial3D:
			if not _compress_material(m as BaseMaterial3D, compressed, used_tex):
				return false
	for mesh in st.get_meshes():
		# Generate before glTF turns the shared ImporterMeshes into runtime ArrayMeshes.
		mesh.get_mesh().generate_lods(60.0, 25.0, [])
	var scene := doc.generate_scene(st)
	scene.name = name
	_own(scene, scene)
	var ps := PackedScene.new()
	ps.pack(scene)
	var ok := ResourceSaver.save(ps, out, ResourceSaver.FLAG_COMPRESS) == OK
	scene.free()
	return ok


static func append_ship_glb(doc: GLTFDocument, path: String, state: GLTFState) -> Error:
	state.base_path = path.get_base_dir()
	# Set the key first: reading a key that was never set prints an engine error on every good import (Artoo, PR 1103).
	state.set_additional_data(&"ship_image_error", null)
	var source_images := ShipSourceImages.new()
	GLTFDocument.register_gltf_document_extension(source_images)
	var result := doc.append_from_file(path, state)
	GLTFDocument.unregister_gltf_document_extension(source_images)
	if state.get_additional_data(&"ship_image_error") != null:
		return ERR_FILE_CANT_READ
	return result


class ShipSourceImages extends GLTFDocumentExtension:
	static func external_image_path(image: Dictionary) -> String:
		var uri := str(image.get("uri", ""))
		return "" if uri.is_empty() or uri.begins_with("data:") else uri.uri_decode().simplify_path()

	func _import_preflight(state: GLTFState, _extensions: PackedStringArray) -> Error:
		# Godot resolves external image URIs through ResourceLoader first. A stale editor
		# import can put the old hull's paint on the new UVs, even in a fresh ship cache.
		for image: Dictionary in state.json.get("images", []):
			var image_path := external_image_path(image)
			if image_path.is_empty():
				continue
			var path := state.base_path.path_join(image_path)
			var bytes := FileAccess.get_file_as_bytes(path)
			if bytes.is_empty():
				push_warning("Ship map could not be read: " + path)
				state.set_additional_data(&"ship_image_error", path)
				return ERR_FILE_CANT_READ
			var ext := path.get_extension().to_lower()
			var mime := str(image.get("mimeType", "image/" + ("jpeg" if ext == "jpg" else ext)))
			image["uri"] = "data:%s;base64,%s" % [mime, Marshalls.raw_to_base64(bytes)]
		return OK


func _compress_material(bm: BaseMaterial3D, compressed: Dictionary, used_tex = null) -> bool:
	for prop in ["albedo_texture", "normal_texture", "orm_texture", "roughness_texture", "metallic_texture", "emission_texture", "ao_texture"]:
		var t = bm.get(prop)
		if t is Texture2D and not (t is CompressedTexture2D):
			var normal: bool = prop == "normal_texture"
			var key := [t.get_instance_id(), normal]
			if not compressed.has(key):
				var img: Image = (t as Texture2D).get_image()
				if img == null or img.is_empty():
					continue
				if used_tex is Dictionary:
					var shared := _shared_ship_tex(img, normal, used_tex)
					if shared == null:
						return false
					compressed[key] = shared
				else:
					compressed[key] = _compress(img, normal)
			bm.set(prop, compressed[key])
	return true


func _own(n: Node, owner_node: Node) -> void:
	for c in n.get_children():
		c.owner = owner_node
		_own(c, owner_node)


# ---------------------------------------------------------------- rocks and the backdrop

func _build_rocks() -> void:
	var idxp := repo.path_join("rocks_hi/index.json")
	var dir := "rocks_hi"
	if not FileAccess.file_exists(idxp):
		idxp = repo.path_join("rocks/index.json")
		dir = "rocks"
	if not FileAccess.file_exists(idxp):
		return
	var index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(idxp))
	for set_name in index:
		if not HT.ROCK_TINT.has(set_name):
			continue
		for k in int(index[set_name]):
			var code := "%s%02d" % [set_name, k]
			var out := gen_root.path_join("rocks/%s.res" % code)
			if _current(manifest["rocks"], code, out):
				continue
			var jp := repo.path_join(dir).path_join(code + ".json")
			if not FileAccess.file_exists(jp):
				continue
			var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(jp))
			var d := _decode(j)
			var m := StandardMaterial3D.new()
			m.albedo_color = HT.ROCK_TINT[set_name]
			m.roughness = 0.9 if set_name != "RIC" else 0.55
			m.metallic = 0.0
			if d.has("uv"):
				var nt := _tex(repo.path_join(dir).path_join(code + "_n.webp"), true, false)
				if nt != null:
					m.normal_enabled = true
					m.normal_texture = nt
				var mt := _tex(repo.path_join(dir).path_join(code + "_m.webp"), false, false)
				if mt != null:
					m.ao_enabled = true
					m.ao_texture = mt
			var mesh := _mesh(d, m)
			ResourceSaver.save(mesh, out, ResourceSaver.FLAG_COMPRESS)
			manifest["rocks"][code] = {"v": GEN_VERSION, "res": out, "set": set_name}


func _build_sky() -> void:
	var out := gen_root.path_join("sky.res")
	if not force and manifest["sky"] != "" and FileAccess.file_exists(out) and int(manifest.get("sky_v", 0)) >= GEN_VERSION:
		return
	var cands := [env_dir.path_join("sky_deadstar_8k.png"), repo.path_join("contrib/opus/enginetest/assets/env/sky_deadstar_8k.png"),
		repo.path_join("contrib/opus/enginetest/starfield_4k.png")]
	for p in cands:
		if p != "" and FileAccess.file_exists(p):
			var t := _tex(p)
			if t != null:
				ResourceSaver.save(t, out, ResourceSaver.FLAG_COMPRESS)
				manifest["sky"] = out
				manifest["sky_v"] = GEN_VERSION
				print("[assets] sky from " + p)
				return
