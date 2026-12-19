extends RefCounted
# Issue 1438: the export check for ship files. main.gd --check-export runs it on the exported build (the PC export job,
# tools/pc/jobs/g2_export.bat, gates on that exit code). The preset (godot/export_presets.cfg) leaves the source ship GLBs
# (assets/ships/<CODE>/*.glb) out of the package, because the game loads only the generated scenes the manifest names
# (render/build_assets.gd writes them). This check proves the package still holds everything the game reads:
#   - every row of res://gen/manifest.json loads: ship, damage and wreck scenes, max-detail scenes, hull and rock meshes,
#     the sky and the asteroid field (the old check only looked for the gen folder);
#   - every file those resources depend on is in the package (the generated C19_51 scene, the A16 Hullbreaker barge,
#     names its seven source JPG maps: drop one and its paint goes);
#   - every ship scene still has painted materials (an albedo texture on at least one surface);
#   - the squadron wing selector (render/squadron_wing.gd) still reads res://assets/ships/manifest.json and every wing
#     model it picks is a loadable scene;
#   - no source ship GLB went into the package (the size win this issue made stays).
# Issue 3081: many generated scenes embed their paint, but some damage and wreck scenes reference external imports.
# Keep those imports and reject unreferenced ship pictures. Detail maps are also kept because look.gd loads them by path.
# Check the whole gen folder and its dependency graph, not just the manifest rows.
# Static functions only; nothing here changes an asset. check() returns {"fails": [...], "notes": [...]}.

const GEN_MANIFEST := "res://gen/manifest.json"
const GRAPH := preload("res://main/ship_export_graph.gd")
const SHIP_SOURCES := GRAPH.SHIP_SOURCES
const WING := preload("res://render/squadron_wing.gd")
const PROPS := preload("res://assets/ships/a4_props.gd")


static func _read(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var j := JSON.new()
	return j.data if j.parse(FileAccess.get_file_as_string(path)) == OK else null


# Every dependency of `path` that the package cannot provide.
static func missing_deps(path: String) -> Array:
	var out: Array = []
	for d in ResourceLoader.get_dependencies(path):
		var p := GRAPH.dep_path(str(d))
		if p == "" or not ResourceLoader.exists(p):
			out.append(p if p != "" else str(d))
	return out


static func _painted(root: Node) -> bool:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as BaseMaterial3D
			if m != null and m.albedo_texture != null:
				return true
	return false


# Loads one manifest file reference. kind: "scene", "mesh" or "texture". Returns "" or the reason it fails.
static func _load_one(path: String, kind: String, want_paint := false) -> String:
	if path == "":
		return "empty path"
	if not ResourceLoader.exists(path):
		return "not in the package"
	var gone := missing_deps(path)
	if not gone.is_empty():
		return "missing dependencies " + JSON.stringify(gone)
	var r = ResourceLoader.load(path)
	match kind:
		"scene":
			if not (r is PackedScene):
				return "not a scene"
			var root: Node = (r as PackedScene).instantiate()
			if root == null:
				return "does not instantiate"
			var painted := _painted(root)
			root.free()
			if want_paint and not painted:
				return "no painted surface (no albedo texture)"
		"mesh":
			if not (r is Mesh):
				return "not a mesh"
		"texture":
			if not (r is Texture2D):
				return "not a texture"
	return ""


# The builder records station GLBs as ships, but the board loads these optional scenes by path. Station installers
# can also write them straight into the cache without a generated row. Only accept the board's exact filenames.
static func _check_ship_cache(cache: String, ships: Dictionary, installed: Dictionary, fails: Array) -> void:
	var paths := [PROPS.T2_PATH, PROPS.T2_DEBRIS_PATH, PROPS.OUTPOST_PATH]
	for kind in PROPS.STATION_KINDS.values():
		paths.append(kind.scene)
	var stations := {}
	for path: String in paths:
		stations[path.get_file().get_basename()] = cache.path_join(path.get_file())
	for code in ships:
		if stations.has(code):
			if ships[code] is Dictionary and ships[code].get("res") != stations[code]:
				fails.append("ships/%s expected station scene: %s" % [code, stations[code]])
		elif not installed.has(code):
			fails.append("unexpected generated ship: " + code)

	var files: Array = []
	GRAPH.files_under(cache, files)
	for path: String in files:
		var code := path.get_file().get_basename()
		var row = ships.get(code)
		if row is Dictionary and row.get("res") == path and path == cache.path_join(code + ".scn"):
			continue # The manifest loop already loaded and checked its paint.
		if stations.get(code) != path:
			fails.append("unexpected generated ship file: " + path)
			continue
		var why := _load_one(path, "scene", true)
		if why != "":
			fails.append("station %s: %s" % [path, why])


# gen_manifest and sources move the cache and the ship folders for the fixture test (main/test/export_ship_check_test.gd); the
# wing part reads WING.ship_manifest_path and WING.ship_cache_dir, the same statics the selector reads.
static func check(gen_manifest := GEN_MANIFEST, sources := SHIP_SOURCES, gen_dir := "") -> Dictionary:
	var fails: Array = []
	var notes: Array = []
	var m = _read(gen_manifest)
	if not (m is Dictionary):
		fails.append("missing or unreadable: " + gen_manifest)
		return {"fails": fails, "notes": notes}
	if m.get("complete") != true or m.get("version") != 3 or m.has("next_ship"):
		fails.append("incomplete generation (version, complete or next_ship): " + gen_manifest)
	if not m.get("ships") is Dictionary or m["ships"].is_empty():
		fails.append("missing or empty ships: " + gen_manifest)
		return {"fails": fails, "notes": notes}
	var root := gen_dir if gen_dir != "" else gen_manifest.get_base_dir()
	var hulls_prefix := root.path_join("hulls/")
	var n := {"ships": 0, "damage": 0, "wreck": 0, "hi": 0, "hulls": 0, "hulls_shadowed": 0, "rocks": 0, "gen": 0}
	var checked := {}   # gen files the manifest rows already checked
	var ships: Dictionary = m["ships"]
	for code in ships:
		var row = ships[code]
		if not (row is Dictionary):
			fails.append("ships/%s: row is not an object" % code)
			continue
		for part in ["res", "damage", "wreck"]:
			if part != "res" and not row.has(part):
				continue
			checked[str(row.get(part, ""))] = true
			var why := _load_one(str(row.get(part, "")), "scene", part == "res")
			if why != "":
				fails.append("ships/%s %s %s: %s" % [code, part, str(row.get(part, "")), why])
				continue
			n["ships" if part == "res" else part] += 1
		# the source files the build read: not shipped (they are build input, never loaded by the game)
		for suf in ["", "_damage", "_wreck"]:
			var glb := sources.path_join(str(code)).path_join(str(code) + suf + ".glb")
			if ResourceLoader.exists(glb) or FileAccess.file_exists(glb):
				fails.append("source ship glb shipped: " + glb)
	for sec in [["hi", "scene"], ["hulls", "mesh"], ["rocks", "mesh"]]:
		var t = m.get(sec[0], {})
		if not (t is Dictionary):
			continue
		for code in t:
			var p := str(t[code].get("res", "")) if t[code] is Dictionary else ""
			# Issue 4101: gen/hulls/* is excluded from Voidsworn.pck whenever 100%-shadowed by gen/ships/*.
			# Reject any shadowed gen/hulls mesh that leaks back into the package; still require unshadowed hulls.
			if sec[0] == "hulls" and ships.has(code) and (p.begins_with(hulls_prefix) or p.begins_with("res://gen/hulls/")):
				if ResourceLoader.exists(p) or FileAccess.file_exists(p):
					fails.append("shadowed hull mesh shipped: " + p)
				else:
					n["hulls_shadowed"] += 1
				continue
			checked[p] = true
			var why := _load_one(p, sec[1])
			if why != "":
				fails.append("%s/%s %s: %s" % [sec[0], code, p, why])
			else:
				n[sec[0]] += 1
	if str(m.get("sky", "")) != "":
		var why := _load_one(str(m["sky"]), "texture")
		if why != "":
			fails.append("sky %s: %s" % [m["sky"], why])
	if str(m.get("field", "")) != "" and not FileAccess.file_exists(str(m["field"])):
		fails.append("field %s: not in the package" % m["field"])
	# Validate every generated resource, including damage and wrecks not listed in the manifest.
	var gen_roots := GRAPH.resource_roots(root)
	for p in gen_roots:
		if str(p).begins_with(hulls_prefix) and ships.has(str(p).get_file().get_basename()):
			fails.append("shadowed hull mesh shipped: " + str(p))
	var graph := {}
	GRAPH.collect_dependencies(gen_roots + checked.keys(), graph)
	for p in gen_roots:
		if not graph.has(p):
			fails.append("gen %s: not in the package" % p)
		elif not checked.has(p) and missing_deps(p).is_empty():
			n["gen"] += 1
	for p in graph:
		if checked.has(p):
			continue # _load_one already checked the direct edges of manifest rows.
		var gone: Array = []
		for dep in graph[p]:
			if not ResourceLoader.exists(dep):
				gone.append(dep)
		if not gone.is_empty():
			fails.append("gen %s: missing dependencies %s" % [p, JSON.stringify(gone)])

	var gen_pictures := GRAPH.referenced_ship_pictures(graph, sources)
	# A picture may also be needed by a packed resource outside gen.
	if sources == SHIP_SOURCES:
		var packed: Array = []
		GRAPH.files_under("res://", packed)
		GRAPH.collect_dependencies(packed.filter(func(p: String) -> bool: return not GRAPH.ship_picture(p)), graph)
	var needed := GRAPH.referenced_ship_pictures(graph, sources)
	var resolved := 0
	for p in needed:
		if ResourceLoader.exists(p):
			if ResourceLoader.load(p) is Texture2D:
				resolved += 1
			else:
				fails.append("referenced ship picture does not load as a texture: " + p)
		elif not gen_pictures.has(p):
			fails.append("referenced ship picture not in the package: " + p)
	var src_files: Array = []
	GRAPH.files_under(sources, src_files)
	for p in src_files:
		if GRAPH.ship_picture(p, sources) and not needed.has(p):
			fails.append("source ship picture shipped: " + p)
	notes.append("referenced ship picture imports loaded: %d" % resolved)
	# the squadron wing selector reads the tracked ship manifest, then loads gen/ships/<code>.scn for each wing it picks
	var ship_manifest := WING.ship_manifest_path
	var sm = _read(ship_manifest)
	if not (sm is Dictionary) or not (sm.get("ships") is Dictionary) or sm["ships"].is_empty():
		fails.append("missing or unreadable: " + ship_manifest + " (the wing selector reads it)")
	else:
		_check_ship_cache(root.path_join("ships"), ships, sm["ships"], fails)
		var wings := 0
		var seen := {}
		for code in sm["ships"]:
			var row = sm["ships"][code]
			if not row is Dictionary or not row.get("files") is Dictionary or not row["files"].has(code + ".glb"):
				fails.append("invalid installed ship: " + code)
				continue
			if not ships.has(code):
				fails.append("missing installed ship: " + code)
			elif ships[code] is Dictionary:
				for part in ["damage", "wreck"]:
					if row["files"].has(code + "_" + part + ".glb") and not ships[code].has(part):
						fails.append("ships/%s missing required %s" % [code, part])
			if row.get("cls") != "Squadron" or not row.has("wing_role"):
				continue
			var key := "%s|%s" % [row.get("faction", ""), row["wing_role"]]
			if seen.has(key):
				continue
			seen[key] = true
			var pick: String = WING._model_code(str(row.get("faction", "")), str(row["wing_role"]))
			if pick == "":
				continue   # an ambiguous pair: the wing draws the code-built craft on purpose
			var p := WING.ship_cache_dir.path_join(pick + ".scn")
			if not ships.has(pick):
				fails.append("wing %s missing generated model %s" % [key, pick])
				continue
			var why := _load_one(p, "scene")
			if why != "":
				fails.append("wing %s model %s: %s" % [key, p, why])
			else:
				wings += 1
		notes.append("wing models loaded: %d" % wings)
	notes.append("loaded: ships %d (each painted), damage %d, wreck %d, hi %d, hulls %d (shadowed excluded %d), rocks %d" % [
		n["ships"], n["damage"], n["wreck"], n["hi"], n["hulls"], n["hulls_shadowed"], n["rocks"]])
	notes.append("other gen resources with every dependency packed: %d" % n["gen"])
	return {"fails": fails, "notes": notes}
