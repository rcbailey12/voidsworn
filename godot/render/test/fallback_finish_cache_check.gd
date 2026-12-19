extends SceneTree
const GUARD := preload("res://tools/ci/check_guard.gd")
const HT := preload("res://render/hull_table.gd")
# Artoo (PR 2689, issue 2392): the faction finish is baked into every plain fallback hull in gen/hulls. The builder's cache
# used to key only on GEN_VERSION, so a changed finish left the old colour on a reused build. This proves a fresh build
# bakes the current finish, a cache entry carrying another finish is rebuilt, and a matching entry is kept.
# Runs the real builder against a temp repo holding only the Chorus bio-titan JSON, in its own user:// folder.
#   godot --headless --path godot --script res://render/test/fallback_finish_cache_check.gd
const CODE := "B16_23"   # the Chorus bio-titan, the hull this change recolours
const PROJECT_MANIFEST := "res://gen/manifest.json"
var fails := 0
var run := ""


func _init() -> void:
	GUARD.arm(self, "fallback_finish_cache_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func repo_root() -> String:
	return ProjectSettings.globalize_path("res://").path_join("..").simplify_path()


func builder() -> String:
	var out := []
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--", "--repo", run.path_join("repo"), "--ships", run.path_join("ships"),
		"--gen", run.path_join("gen")], out, true)
	var log := "\n".join(out)
	var script_error := "SCRIPT ERROR" in log
	if code != 0 or script_error:
		printerr(log)
	check(code == 0 and not script_error, "the asset builder ran without script errors, exit %d" % code)
	return log


func remove_scratch(path: String) -> bool:
	var dir := DirAccess.open(path)
	if dir == null:
		return false
	var ok := true
	dir.include_hidden = true
	for file in dir.get_files():
		ok = dir.remove(file) == OK and ok
	for child in dir.get_directories():
		if dir.is_link(child):
			ok = dir.remove(child) == OK and ok
		else:
			ok = remove_scratch(path.path_join(child)) and ok
	return DirAccess.remove_absolute(path) == OK and ok


func manifest() -> Dictionary:
	var m = JSON.parse_string(FileAccess.get_file_as_string(run.path_join("gen/manifest.json")))
	return m if m is Dictionary else {}


func entry() -> Dictionary:
	return manifest().get("hulls", {}).get(CODE, {})


func write_manifest(m: Dictionary) -> void:
	var f := FileAccess.open(run.path_join("gen/manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(m, "  "))
	f.close()


func albedo(res: String) -> Color:
	var mesh = ResourceLoader.load(res, "Mesh", ResourceLoader.CACHE_MODE_IGNORE)
	check(mesh is Mesh, "the cached fallback hull loads")
	if not (mesh is Mesh) or (mesh as Mesh).get_surface_count() == 0:
		return Color.BLACK
	var mat = (mesh as Mesh).surface_get_material(0)
	check(mat is StandardMaterial3D, "the cached fallback hull holds a material")
	if not (mat is StandardMaterial3D):
		return Color.BLACK
	return (mat as StandardMaterial3D).albedo_color


func material(res: String) -> StandardMaterial3D:
	var mesh = ResourceLoader.load(res, "Mesh", ResourceLoader.CACHE_MODE_IGNORE)
	if not (mesh is Mesh) or (mesh as Mesh).get_surface_count() == 0:
		return null
	return (mesh as Mesh).surface_get_material(0) as StandardMaterial3D


func _run() -> void:
	var had_project_manifest := FileAccess.file_exists(PROJECT_MANIFEST)
	var project_manifest := FileAccess.get_file_as_bytes(PROJECT_MANIFEST) if had_project_manifest else PackedByteArray()
	run = "user://fallback_finish_cache_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var hull_dir := run.path_join("repo/hulls")
	for d in [hull_dir, run.path_join("ships"), run.path_join("gen")]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(d))
	var src := repo_root().path_join("hulls").path_join(CODE + ".json")
	check(FileAccess.file_exists(src), "the real %s hull source is in the checkout" % CODE)
	if FileAccess.file_exists(src):
		var out := FileAccess.open(hull_dir.path_join(CODE + ".json"), FileAccess.WRITE)
		out.store_buffer(FileAccess.get_file_as_bytes(src))
		out.close()
	# Neon (review 7346228380): the fallback finish is a mid-dark weathered horn, and both FACTIONS copies carry the
	# same hull hex, so a drift in any one of the three files fails here.
	var want_hex := "#574a38"
	var finish := HT.finish("chorus")
	check(str(finish[0]) == want_hex, "the Chorus fallback finish is the weathered horn %s" % want_hex)
	# Neon (review at 12e53fe0): Chorus is a non-metal matte hard shell, so the finish and the baked material must both
	# carry metallic 0.0 and roughness 0.58.
	check(is_equal_approx(float(finish[1]), 0.0), "the Chorus fallback finish is non-metal (metallic 0.0)")
	check(is_equal_approx(float(finish[2]), 0.58), "the Chorus fallback finish is matte (roughness 0.58)")
	# Neon (review 7346228380) & issue 4099: FACTIONS lives solely in tables.json (disjoint from campaign_tables.json),
	# and its Chorus hull hex matches the fallback finish.
	var rules_doc = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	check(rules_doc is Dictionary, "reads res://rules/data/tables.json")
	if rules_doc is Dictionary:
		var fac: Dictionary = rules_doc.get("tables", {}).get("FACTIONS", {}).get("chorus", {})
		check(str(fac.get("hull", "")) == want_hex, "res://rules/data/tables.json Chorus hull is the weathered horn %s" % want_hex)
	var camp_doc = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
	check(camp_doc is Dictionary and not camp_doc.get("tables", {}).has("FACTIONS"), "campaign_tables.json keeps no duplicate FACTIONS copy")
	var want := Color.html(str(finish[0]))
	var key := HT.finish_key(finish)
	# 1. a fresh build bakes the current finish and records it in the cache entry
	builder()
	check(manifest().has("version"), "the full build finished the manifest under --gen")
	var e1 := entry()
	check(e1.get("res", "") == run.path_join("gen/hulls/%s.res" % CODE), "the fresh build cached %s under --gen" % CODE)
	check(str(e1.get("finish", "")) == key, "the cache entry records the finish it was baked with")
	check(albedo(str(e1.get("res", ""))).is_equal_approx(want), "the fresh fallback hull is the weathered horn finish %s" % want.to_html(false))
	var mat1 := material(str(e1.get("res", "")))
	check(mat1 != null, "the fresh fallback hull holds a StandardMaterial3D")
	if mat1 != null:
		check(is_equal_approx(mat1.metallic, float(finish[1])), "the fresh fallback hull metallic is %s" % finish[1])
		check(is_equal_approx(mat1.roughness, float(finish[2])), "the fresh fallback hull roughness is %s" % finish[2])
	# 2. a reused entry from another finish is rebuilt, restoring the current colour
	var m := manifest()
	var hulls: Dictionary = m.get("hulls", {})
	if hulls.has(CODE):
		hulls[CODE]["finish"] = "#000000|0|0"   # any finish other than the current one, as an older cache would carry
		write_manifest(m)
		var log2 := builder()
		check("[assets] hull %s" % CODE in log2, "a reused cache entry with another finish rebuilds the fallback hull")
		var e2 := entry()
		check(str(e2.get("finish", "")) == key, "the rebuilt cache entry records the current finish")
		check(albedo(str(e2.get("res", ""))).is_equal_approx(want), "the rebuilt fallback hull is the weathered horn finish")
		# 3. a matching entry is kept: the next build does not bake the hull again
		var log3 := builder()
		check(not ("[assets] hull %s" % CODE in log3), "a matching finish keeps the warm fallback cache")
	check(remove_scratch(run), "removed the fallback test's scratch folder")
	check(FileAccess.file_exists(PROJECT_MANIFEST) == had_project_manifest
		and (not had_project_manifest or FileAccess.get_file_as_bytes(PROJECT_MANIFEST) == project_manifest),
		"the project gen/manifest.json is unchanged")
	print("FALLBACK FINISH CACHE %s (%s)" % ["PASS" if fails == 0 else "FAIL: %d" % fails, ProjectSettings.globalize_path(run)])
	quit(0 if fails == 0 else 1)
