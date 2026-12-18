extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 4043: the shared ship texture pool (gen/tex) and the superseded gen/hi prune in render/build_assets.gd. With its own
# ship folders and caches in user://, it runs the real builder (--ships-only) as a separate Godot process:
#   1. two hulls that share an albedo and a normal map write one pool file for each, both scenes name it as a dependency,
#      loading both scenes gives the same Texture2D instance, and every map's compressed bytes and format (BC7 colour,
#      BC5 normal, mipmaps) equal a VS_SHARED_SHIP_TEX=0 build's inline copy;
#   2. repainting the one map only hull B carries writes a new pool file and the prune removes the orphan, keeping the
#      shared files;
#   3. a gen/hi row whose A4 ship is current loses its scene and row, a gen/hi row with no A4 ship keeps both;
#   4. the export ship check passes the pooled cache with no failures.
#   godot --headless --path godot --script res://render/test/shared_ship_tex_check.gd
# Prints SHARED SHIP TEX PASS or FAIL; exit 0 only on PASS.

const CHECK := preload("res://main/export_ship_check.gd")
const BUILDER := preload("res://render/build_assets.gd")
const A := "ZZ4043A"
const B := "ZZ4043B"
const H := "ZZ4043H"   # a max-detail row with no A4 ship folder
const S := "station_outpost"   # a directly installed station scene whose source folder is later removed

var fails := 0
var run := ""


func _init() -> void:
	GUARD.arm(self, "shared_ship_tex_check", 480.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func builder(gen: String, env := {}, extra_args: Array = []) -> String:
	for k in env:
		OS.set_environment(k, env[k])
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--", "--ships-only", "--ships", run.path_join("ships"), "--gen", gen]
	args.append_array(extra_args)
	var out := []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	for k in env:
		OS.unset_environment(k)
	var log := "\n".join(out)
	if "SCRIPT ERROR" in log or code != 0:
		printerr(log)
	check(code == 0 and not "SCRIPT ERROR" in log, "the asset builder ran into %s %s, exit %d" % [gen.get_file(), env, code])
	return log


# A deterministic, busy RGB pattern (so BC7 and BC5 have real work) in a seed's own colours.
func pattern(seed: int) -> Image:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var h := hash(Vector3i(x, y, seed))
			img.set_pixel(x, y, Color8(h & 255, (h >> 8) & 255, (h >> 16) & 255))
	return img


func normal_pattern() -> Image:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var n := Vector3(sin(x * 0.4) * 0.5, cos(y * 0.3) * 0.5, 1.0).normalized()
			img.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
	return img


# One textured box hull: albedo and normal always, an emission map when given (only hull B has one).
func write_hull(code: String, emission: Image) -> void:
	var dir := run.path_join("ships").path_join(code)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var r := Node3D.new()
	r.name = code
	var mi := MeshInstance3D.new()
	mi.name = code.to_lower() + "_hull"
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(pattern(1))
	mat.normal_enabled = true
	mat.normal_texture = ImageTexture.create_from_image(normal_pattern())
	if emission != null:
		mat.emission_enabled = true
		mat.emission_texture = ImageTexture.create_from_image(emission)
	am.surface_set_material(0, mat)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	check(doc.write_to_filesystem(st, ProjectSettings.globalize_path(dir.path_join(code + ".glb"))) == OK, "wrote %s.glb" % code)
	r.free()


func manifest(gen: String) -> Dictionary:
	var m = JSON.parse_string(FileAccess.get_file_as_string(gen.path_join("manifest.json")))
	return m if m is Dictionary else {}


func pool_files(gen: String) -> PackedStringArray:
	var da := DirAccess.open(gen.path_join("tex"))
	return da.get_files() if da != null else PackedStringArray()


func material(scene_path: String) -> StandardMaterial3D:
	var ps := ResourceLoader.load(scene_path, "PackedScene") as PackedScene
	if ps == null:
		return null
	var root := ps.instantiate()
	var mi := root.find_children("*", "MeshInstance3D", true, false)
	var m: StandardMaterial3D = (mi[0] as MeshInstance3D).get_active_material(0) if not mi.is_empty() else null
	root.free()
	return m


func same_payload(a: Texture2D, b: Texture2D) -> bool:
	if a == null or b == null:
		return false
	var ia := a.get_image()
	var ib := b.get_image()
	return ia.get_format() == ib.get_format() and ia.has_mipmaps() and ib.has_mipmaps() and ia.get_data() == ib.get_data()


func deps(path: String) -> String:
	return "\n".join(ResourceLoader.get_dependencies(path)) + "\n"


func blank_scene(path: String) -> void:
	var r := Node3D.new()
	r.name = "Max"
	var mi := MeshInstance3D.new()
	mi.name = "Hull"
	mi.mesh = BoxMesh.new()
	r.add_child(mi)
	mi.owner = r
	var ps := PackedScene.new()
	ps.pack(r)
	ResourceSaver.save(ps, path)
	r.free()


func _run() -> void:
	run = "user://shared_ship_tex_check/%d" % int(Time.get_unix_time_from_system())
	var pooled := run.path_join("gen")
	var inline := run.path_join("gen_inline")
	for d in [pooled.path_join("hi"), inline]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(d))
	write_hull(A, null)
	write_hull(B, pattern(2))
	# A complete starting manifest with two max-detail rows: A4's (superseded once A4 is current) and H's (no ship folder).
	for c in [A, H]:
		blank_scene(pooled.path_join("hi/%s.scn" % c))
	var start := {"version": 3, "complete": true, "hulls": {}, "rocks": {}, "sky": "", "ships": {},
		"hi": {A: {"v": 3, "res": pooled.path_join("hi/%s.scn" % A)}, H: {"v": 3, "res": pooled.path_join("hi/%s.scn" % H)}}}
	var f := FileAccess.open(pooled.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(start))
	f.close()

	# 1. one pool file per shared map, the same instance in both scenes, bytes equal to the inline build
	builder(pooled)
	builder(inline, {"VS_SHARED_SHIP_TEX": "0"})
	var m := manifest(pooled)
	var ra: Dictionary = m.get("ships", {}).get(A, {})
	var rb: Dictionary = m.get("ships", {}).get(B, {})
	var tex_a: Array = ra.get("tex", [])
	var tex_b: Array = rb.get("tex", [])
	check(int(ra.get("tex_pool", 0)) == 1 and int(rb.get("tex_pool", 0)) == 1, "both rows say tex_pool 1")
	check(tex_a.size() == 2 and tex_b.size() == 3, "A names 2 pool files and B 3 (albedo, normal, emission): %s %s" % [tex_a, tex_b])
	var files := pool_files(pooled)
	check(files.size() == 3, "three distinct maps write three pool files, not five: %s" % files)
	var shared: Array = tex_a.filter(func(x): return tex_b.has(x))
	check(shared.size() == 2 and shared.any(func(x): return str(x).ends_with("_n.res")) and shared.any(func(x): return str(x).ends_with("_c.res")),
		"A and B share the albedo and the normal pool files: %s" % [shared])
	var sa := str(ra.get("res", ""))
	var sb := str(rb.get("res", ""))
	for c in shared:
		check(("/%s\n" % c) in deps(sa) and ("/%s\n" % c) in deps(sb), "both scenes list %s in get_dependencies" % c)
	var ma := material(sa)
	var mb := material(sb)
	check(ma != null and mb != null and ma.albedo_texture != null and ma.albedo_texture == mb.albedo_texture
		and ma.normal_texture == mb.normal_texture, "both scenes load the same albedo and normal Texture2D instances")
	var ia := material(str(manifest(inline)["ships"][A]["res"]))
	var ib := material(str(manifest(inline)["ships"][B]["res"]))
	check(ia != null and ib != null and ia.albedo_texture != ib.albedo_texture, "the inline build still embeds a copy per scene")
	check(pool_files(inline).is_empty() and not "tex/" in deps(str(manifest(inline)["ships"][A]["res"])), "VS_SHARED_SHIP_TEX=0 writes no pool")
	check(int(manifest(inline)["ships"][A].get("tex_pool", -1)) == 0, "the inline row says tex_pool 0")
	if ma != null and ia != null and mb != null and ib != null:
		check(same_payload(ma.albedo_texture, ia.albedo_texture) and same_payload(mb.emission_texture, ib.emission_texture),
			"pooled colour maps equal the inline ones byte for byte")
		check(same_payload(ma.normal_texture, ia.normal_texture), "pooled normal map equals the inline one byte for byte")
		check(ma.albedo_texture.get_image().get_format() == Image.FORMAT_BPTC_RGBA, "the pooled albedo is BC7")
		check(ma.normal_texture.get_image().get_format() == Image.FORMAT_RGTC_RG, "the pooled normal map is BC5 (RGTC_RG)")
	var warm := builder(pooled)
	check(not "[assets] A4 ship " in warm, "an unchanged pooled cache stays warm")

	# 2. repaint B's own map: a new pool file, the orphan pruned, the shared files kept
	var old_own: Array = tex_b.filter(func(x): return not tex_a.has(x))
	OS.delay_msec(1100)
	write_hull(B, pattern(3))
	var log := builder(pooled)
	var tex_b2: Array = manifest(pooled)["ships"][B].get("tex", [])
	files = pool_files(pooled)
	check("[assets] A4 ship %s" % B in log and not "[assets] A4 ship %s" % A in log, "the repaint rebuilds only B")
	check(old_own.size() == 1 and not files.has(old_own[0]) and "removed 1 stale pool textures" in log,
		"the orphaned pool file %s is pruned" % [old_own])
	check(shared.all(func(x): return files.has(x)) and tex_b2.size() == 3 and tex_b2.all(func(x): return files.has(x)) and files.size() == 3,
		"the shared files stay and B's new map is in the pool: %s" % files)
	var lost: String = shared[0] if not shared.is_empty() else ""
	if lost != "":
		DirAccess.remove_absolute(ProjectSettings.globalize_path(pooled.path_join("tex").path_join(lost)))
		log = builder(pooled)
		check(FileAccess.file_exists(pooled.path_join("tex").path_join(lost)) and "[assets] A4 ship %s" % A in log,
			"a lost pool file rebuilds the hulls that name it")

	# 3. the superseded max-detail scene and row go, the other stays
	m = manifest(pooled)
	check(not m.get("hi", {}).has(A) and not FileAccess.file_exists(pooled.path_join("hi/%s.scn" % A)), "the superseded gen/hi scene and row are pruned")
	check(m.get("hi", {}).has(H) and FileAccess.file_exists(pooled.path_join("hi/%s.scn" % H)), "a gen/hi row with no A4 ship stays")

	# 4. the export ship check on the pooled cache (the source GLBs moved out, as the export leaves them)
	var srcs := run.path_join("sources")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(srcs))
	var installed := {}
	for c in [A, B]:
		installed[c] = {"files": {c + ".glb": {}}, "faction": "hullbreakers", "cls": "Frigate"}
	var sm_path := run.path_join("ship_manifest.json")
	f = FileAccess.open(sm_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"ships": installed}))
	f.close()
	CHECK.WING.ship_manifest_path = sm_path
	CHECK.WING.ship_cache_dir = pooled.path_join("ships")
	var r: Dictionary = CHECK.check(pooled.path_join("manifest.json"), srcs, pooled)
	check(r["fails"].is_empty(), "export_ship_check passes the pooled cache: %s %s" % [r["fails"], r["notes"]])

	# 5. --force rebuilds: mismatched hi paths stay untouched, VS_PRUNE_SUPERSEDED_HI=0 keeps hi & non-ship metadata,
	#    normal --force prunes superseded hi, and removing a source folder keeps its surviving scene's unique pool texture.
	blank_scene(pooled.path_join("hi/%s.scn" % A))
	var field_file := pooled.path_join("asteroids.json")
	f = FileAccess.open(field_file, FileAccess.WRITE)
	f.store_string("[]")
	f.close()
	var sky_file := pooled.path_join("sky.res")
	ResourceSaver.save(ImageTexture.create_from_image(pattern(1)), sky_file)
	m["field"] = field_file
	m["sky"] = sky_file
	m["sky_v"] = 4
	m["hi"][A] = {"v": 3, "res": pooled.path_join("hi/%s.scn" % H)}   # mismatched path: must not delete hi/H.scn
	f = FileAccess.open(pooled.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(m))
	f.close()
	builder(pooled)
	m = manifest(pooled)
	check(FileAccess.file_exists(pooled.path_join("hi/%s.scn" % H)) and m.get("hi", {}).has(A),
		"a mismatched gen/hi manifest row never deletes another hi scene")

	m["hi"][A] = {"v": 3, "res": pooled.path_join("hi/%s.scn" % A)}
	f = FileAccess.open(pooled.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(m))
	f.close()
	builder(pooled, {"VS_PRUNE_SUPERSEDED_HI": "0"}, ["--force"])
	m = manifest(pooled)
	check(m.get("hi", {}).has(A) and FileAccess.file_exists(pooled.path_join("hi/%s.scn" % A))
		and m.get("hi", {}).has(H) and FileAccess.file_exists(pooled.path_join("hi/%s.scn" % H)),
		"--ships-only --force with VS_PRUNE_SUPERSEDED_HI=0 preserves gen/hi rows and files")
	check(m.get("complete") == true and int(m.get("version", 0)) == 3 and str(m.get("field", "")) == field_file
		and str(m.get("sky", "")) == pooled.path_join("sky.res") and int(m.get("sky_v", 0)) == 4,
		"--ships-only --force preserves non-ship manifest metadata including sky_v")

	# 6. immutable working pool on --force + failed replacement recovery (failed rename, failed reload, failed restore)
	var target_tex := pooled.path_join("tex").path_join(shared[0])
	var orig_bytes := FileAccess.get_file_as_bytes(target_tex)
	var orig_mtime := FileAccess.get_modified_time(target_tex)
	OS.delay_msec(1100)
	builder(pooled, {}, ["--force"])
	check(FileAccess.file_exists(target_tex) and FileAccess.get_modified_time(target_tex) == orig_mtime
		and FileAccess.get_file_as_bytes(target_tex) == orig_bytes,
		"--force leaves valid immutable content-addressed pool textures untouched on disk (zero gap)")
	var alt_img := pattern(7)
	alt_img.generate_mipmaps()
	var alt_tex := ImageTexture.create_from_image(alt_img)
	var fail_tmp := pooled.path_join("tex/tmp_fail_" + shared[0])
	check(ResourceSaver.save(alt_tex, fail_tmp, ResourceSaver.FLAG_COMPRESS) == OK, "wrote alternate tmp texture for replacement-failure test")
	var dst_abs := ProjectSettings.globalize_path(target_tex)
	var tmp_abs := ProjectSettings.globalize_path(fail_tmp)
	var fail_rename := func(src: String, dst: String) -> int:
		if src == tmp_abs and dst == dst_abs:
			return ERR_FILE_CANT_WRITE
		return DirAccess.rename_absolute(src, dst)
	var rep_fail := BUILDER._replace_pool_file(fail_tmp, target_tex, fail_rename)
	check(rep_fail == null and FileAccess.file_exists(target_tex) and FileAccess.get_file_as_bytes(target_tex) == orig_bytes,
		"failed tmp->dst rename restores the original working pool texture byte for byte")
	check(not FileAccess.file_exists(fail_tmp) and Array(pool_files(pooled)).all(func(x): return not str(x).begins_with("bak_") and not str(x).begins_with("tmp_")),
		"failed replacement leaves no leftover tmp or bak files")
	var reload_tmp := pooled.path_join("tex/tmp_reload_" + shared[0])
	check(ResourceSaver.save(alt_tex, reload_tmp, ResourceSaver.FLAG_COMPRESS) == OK, "wrote tmp texture for failed-reload test")
	var fail_reload := func(path: String, mode: ResourceLoader.CacheMode) -> Variant:
		if path == target_tex and mode == ResourceLoader.CACHE_MODE_REPLACE:
			return null
		return ResourceLoader.load(path, "Texture2D", mode)
	var rep_reload := BUILDER._replace_pool_file(reload_tmp, target_tex, Callable(), fail_reload)
	check(rep_reload == null and FileAccess.file_exists(target_tex) and FileAccess.get_file_as_bytes(target_tex) == orig_bytes,
		"failed post-rename reload removes bad file and restores original pool texture byte for byte")
	# Also verify failed backup restore path on a throwaway file returns null cleanly and never touches live pool entries.
	var scratch_dst := pooled.path_join("tex/zz_restore_fail.res")
	var scratch_tmp := pooled.path_join("tex/tmp_restore_fail.res")
	ResourceSaver.save(alt_tex, scratch_dst, ResourceSaver.FLAG_COMPRESS)
	ResourceSaver.save(alt_tex, scratch_tmp, ResourceSaver.FLAG_COMPRESS)
	var sdst_abs := ProjectSettings.globalize_path(scratch_dst)
	var stmp_abs := ProjectSettings.globalize_path(scratch_tmp)
	var fail_both := func(src: String, dst: String) -> int:
		if dst == sdst_abs:
			return ERR_FILE_CANT_WRITE   # fails both tmp->dst and bak->dst restore
		return DirAccess.rename_absolute(src, dst)
	var rep_restore_fail := BUILDER._replace_pool_file(scratch_tmp, scratch_dst, fail_both)
	check(rep_restore_fail == null and not FileAccess.file_exists(scratch_tmp),
		"failed backup restore fails closed without crashing")
	for fn in pool_files(pooled):
		if str(fn).contains("restore_fail"):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(pooled.path_join("tex").path_join(fn)))
	var sa_reload = ResourceLoader.load(sa, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	var sb_reload = ResourceLoader.load(sb, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	var ma_after: StandardMaterial3D = null
	var mb_after: StandardMaterial3D = null
	if sa_reload is PackedScene:
		var inst_a: Node = (sa_reload as PackedScene).instantiate()
		for n in inst_a.find_children("*", "MeshInstance3D", true, false):
			if n.mesh != null and n.mesh.get_surface_count() > 0:
				ma_after = n.mesh.surface_get_material(0)
				break
		inst_a.free()
	if sb_reload is PackedScene:
		var inst_b: Node = (sb_reload as PackedScene).instantiate()
		for n in inst_b.find_children("*", "MeshInstance3D", true, false):
			if n.mesh != null and n.mesh.get_surface_count() > 0:
				mb_after = n.mesh.surface_get_material(0)
				break
		inst_b.free()
	check(ma_after != null and mb_after != null and ma_after.albedo_texture != null and mb_after.albedo_texture != null
		and not ma_after.albedo_texture.get_image().is_empty() and not mb_after.albedo_texture.get_image().is_empty(),
		"previous scenes still load valid textures from disk after failed pool replacements")
	# Corrupt pool file is automatically repaired on --force rebuild.
	var cf := FileAccess.open(target_tex, FileAccess.WRITE)
	cf.store_string("corrupt")
	cf.close()
	builder(pooled, {}, ["--force"])
	var repaired = ResourceLoader.load(target_tex, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE)
	check(repaired is Texture2D and not (repaired as Texture2D).get_image().is_empty(),
		"corrupt pool file is cleanly repaired on rebuild")
	r = CHECK.check(pooled.path_join("manifest.json"), srcs, pooled)
	check(r["fails"].is_empty(), "export_ship_check passes after immutability, failure-recovery and repair checks: %s" % [r["fails"]])

	builder(pooled, {}, ["--force"])
	m = manifest(pooled)
	check(not m.get("hi", {}).has(A) and not FileAccess.file_exists(pooled.path_join("hi/%s.scn" % A)), "a --force rebuild still prunes a superseded gen/hi scene and row")
	check(m.get("hi", {}).has(H) and FileAccess.file_exists(pooled.path_join("hi/%s.scn" % H)), "a --force rebuild keeps a gen/hi row with no A4 ship")

	# Removed source folder + --force: the surviving .scn on disk keeps its unique pool texture and passes export_ship_check.
	write_hull(S, pattern(4))
	builder(pooled)
	var tex_s: Array = manifest(pooled).get("ships", {}).get(S, {}).get("tex", [])
	var s_own: Array = tex_s.filter(func(x): return not tex_a.has(x) and not tex_b2.has(x))
	var s_dir := ProjectSettings.globalize_path(run.path_join("ships").path_join(S))
	DirAccess.remove_absolute(s_dir.path_join(S + ".glb"))
	DirAccess.remove_absolute(s_dir)
	builder(pooled, {}, ["--force"])
	m = manifest(pooled)
	check(not m.get("ships", {}).has(S) and FileAccess.file_exists(pooled.path_join("ships/%s.scn" % S)),
		"removing %s source drops its manifest row while its scene survives on disk" % S)
	check(s_own.size() == 1 and pool_files(pooled).has(s_own[0]),
		"a --force rebuild retains the unique pool texture %s for a surviving scene on disk" % [s_own])
	r = CHECK.check(pooled.path_join("manifest.json"), srcs, pooled)
	check(r["fails"].is_empty(), "export_ship_check still passes after source removal and --force: %s" % [r["fails"]])
	print("SHARED SHIP TEX %s (%s)" % ["PASS" if fails == 0 else "FAIL: %d" % fails, ProjectSettings.globalize_path(run)])
	quit(0 if fails == 0 else 1)
