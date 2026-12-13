extends RefCounted
# Shared by the Windows export filter and the packed game's ship check.

const SHIP_SOURCES := "res://assets/ships"
const PICTURES := ["png", "jpg", "jpeg", "webp"]
const RESOURCES := ["scn", "tscn", "res", "tres"]


# The path part of a ResourceLoader.get_dependencies entry ("uid://...::Type::res://path", or a plain path).
static func dep_path(dep: String) -> String:
	var head := dep.get_slice("::", 0)
	var stored := dep.get_slice("::", 2)
	if head.begins_with("uid://"):
		# A generated scene copied from another checkout can have a UID that names a different file here.
		# If the stored resource still exists, follow it. A UID can still recover a moved resource.
		if not stored.is_empty() and (FileAccess.file_exists(stored) or ResourceLoader.exists(stored)):
			return stored
		var uid := ResourceUID.text_to_id(head)
		if ResourceUID.has_id(uid):
			var resolved := ResourceUID.get_id_path(uid)
			if ResourceLoader.exists(resolved):
				return resolved
		return stored
	return head


# Godot matches export filter patterns against both versions of the path, ignoring case.
static func excluded(path: String, patterns: PackedStringArray) -> bool:
	var bare := path.trim_prefix("res://")
	for entry in patterns:
		var pattern := entry.strip_edges()
		if path.matchn(pattern) or bare.matchn(pattern):
			return true
	return false


static func resource_roots(dir: String) -> Array:
	var files: Array = []
	files_under(dir, files)
	return files.filter(func(p: String) -> bool: return p.get_extension() in RESOURCES)


# Walk each resource once, but retain the edges to missing files so a stale cache cannot hide them.
static func collect_dependencies(roots: Array, graph: Dictionary) -> void:
	var pending := roots.duplicate()
	while not pending.is_empty():
		var p: String = pending.pop_back()
		if graph.has(p) or not ResourceLoader.exists(p):
			continue
		var deps := PackedStringArray()
		for entry in ResourceLoader.get_dependencies(p):
			var dep := dep_path(entry)
			deps.append(dep if dep != "" else entry)
			if not dep.is_empty():
				pending.append(dep)
		graph[p] = deps


static func referenced_ship_pictures(graph: Dictionary, sources := SHIP_SOURCES) -> Dictionary:
	var pictures := {}
	for p in graph:
		for dep in graph[p]:
			if ship_picture(dep, sources):
				pictures[dep] = true
	return pictures


# A raw ship picture: a map or preview under the ship sources, never the micro-detail maps the game loads (issue 3081).
static func ship_picture(path: String, sources := SHIP_SOURCES) -> bool:
	if not path.begins_with(sources + "/"):
		return false
	var rel := path.trim_prefix(sources + "/")
	if rel.begins_with("detail/") or rel.begins_with("test/"):
		return false
	return path.get_extension().to_lower() in PICTURES


# Every file under `dir` as the game sees it: an exported package lists an imported picture as "<name>.import" and a
# converted scene as "<name>.remap", so both are read back as the source name.
static func files_under(dir: String, out: Array) -> void:
	var da := DirAccess.open(dir)
	if da == null or FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	da.include_hidden = false
	var names := {}
	for f in da.get_files():
		names[f.trim_suffix(".remap").trim_suffix(".import")] = true
	for name in names:
		out.append(dir.path_join(name))
	for d in da.get_directories():
		if not d.begins_with("."):
			files_under(dir.path_join(d), out)


