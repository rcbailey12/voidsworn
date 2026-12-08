@tool
extends EditorPlugin

const GRAPH := preload("res://main/ship_export_graph.gd")

var filter: EditorExportPlugin


func _enter_tree() -> void:
	filter = ShipPictureFilter.new()
	add_export_plugin(filter)


func _exit_tree() -> void:
	remove_export_plugin(filter)


class ShipPictureFilter extends EditorExportPlugin:
	var needed := {}
	var skipped := PackedStringArray()
	var receipt := ""
	var stats := ""

	func _get_name() -> String:
		return "VoidswornShipPictureFilter"

	func _export_begin(_features: PackedStringArray, _debug: bool, path: String, _flags: int) -> void:
		needed.clear()
		skipped.clear()
		receipt = ""
		var preset := get_export_preset()
		if preset.get_preset_name() != "Windows Desktop" or preset.get_export_filter() != EditorExportPreset.EXPORT_ALL_RESOURCES:
			return
		var patterns := preset.get_exclude_filter().split(",", false)
		var roots := {}
		_scan(EditorInterface.get_resource_filesystem().get_filesystem(), patterns, roots)

		# The generated cache is copied between checkouts. Read its roots from disk as well as the editor index.
		var wreck_roots: Array = []
		var damage_roots: Array = []
		for root in GRAPH.resource_roots("res://gen"):
			if GRAPH.excluded(root, patterns):
				continue
			roots[root] = true
			if root.begins_with("res://gen/wreck/"):
				wreck_roots.append(root)
			elif root.begins_with("res://gen/damage/"):
				damage_roots.append(root)

		var wreck_graph := {}
		var damage_graph := {}
		GRAPH.collect_dependencies(wreck_roots, wreck_graph)
		GRAPH.collect_dependencies(damage_roots, damage_graph)
		var wreck_pictures := GRAPH.referenced_ship_pictures(wreck_graph)
		var damage_pictures := GRAPH.referenced_ship_pictures(damage_graph)
		var gen_pictures := wreck_pictures.duplicate()
		gen_pictures.merge(damage_pictures)
		var missing_sources := gen_pictures.keys().filter(func(p: String) -> bool: return not FileAccess.file_exists(p))
		stats = "roots %d, gen/wreck pictures %d, gen/damage pictures %d, missing generated ship picture sources %d" % [
			roots.size(), wreck_pictures.size(), damage_pictures.size(), missing_sources.size()]
		if not missing_sources.is_empty():
			missing_sources.sort()
			push_warning("[ship-picture-export] generated scenes reference ship pictures absent on disk. Example: " + missing_sources[0])

		var graph := wreck_graph
		graph.merge(damage_graph)
		GRAPH.collect_dependencies(roots.keys(), graph)
		needed = GRAPH.referenced_ship_pictures(graph)
		receipt = path.get_basename() + ".ship-picture-excludes.txt"

	func _scan(dir: EditorFileSystemDirectory, patterns: PackedStringArray, roots: Dictionary) -> void:
		# The all-resources preset starts from this index. The extra include filter only adds JSON data.
		for i in dir.get_file_count():
			var path := dir.get_file_path(i)
			if not GRAPH.ship_picture(path) and not GRAPH.excluded(path, patterns):
				roots[path] = true
		for i in dir.get_subdir_count():
			_scan(dir.get_subdir(i), patterns, roots)

	func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
		if not receipt.is_empty() and GRAPH.ship_picture(path) and not needed.has(path):
			skipped.append(path)
			skip()

	func _export_end() -> void:
		if receipt.is_empty():
			return
		skipped.sort()
		var file := FileAccess.open(receipt, FileAccess.WRITE)
		if file == null:
			push_error("[ship-picture-export] cannot write " + receipt)
			return
		# Write a header even with no exclusions, so the job can require a nonempty receipt.
		if not file.store_line("# %d unreferenced ship pictures excluded; %s" % [skipped.size(), stats]) \
				or not file.store_string("\n".join(skipped)):
			push_error("[ship-picture-export] cannot write " + receipt)
			return
		file.close()
		print("[ship-picture-export] skipped %d unreferenced ship pictures, %d referenced; %s: %s" % [
			skipped.size(), needed.size(), stats, receipt])
