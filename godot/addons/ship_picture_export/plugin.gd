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

	func _get_name() -> String:
		return "VoidswornShipPictureFilter"

	func _export_begin(_features: PackedStringArray, _debug: bool, path: String, _flags: int) -> void:
		needed.clear()
		skipped.clear()
		receipt = ""
		var preset := get_export_preset()
		if preset.get_preset_name() != "Windows Desktop" or preset.get_export_filter() != EditorExportPreset.EXPORT_ALL_RESOURCES:
			return
		var roots: Array = []
		var patterns := preset.get_exclude_filter().split(",", false)
		_scan(EditorInterface.get_resource_filesystem().get_filesystem(), patterns, roots)
		var graph := {}
		GRAPH.collect_dependencies(roots, graph)
		needed = GRAPH.referenced_ship_pictures(graph)
		receipt = path.get_basename() + ".ship-picture-excludes.txt"

	func _scan(dir: EditorFileSystemDirectory, patterns: PackedStringArray, roots: Array) -> void:
		# The all-resources preset starts from this index. The extra include filter only adds JSON data.
		for i in dir.get_file_count():
			var path := dir.get_file_path(i)
			if not GRAPH.ship_picture(path) and not GRAPH.excluded(path, patterns):
				roots.append(path)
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
		if not file.store_line("# %d unreferenced ship pictures excluded" % skipped.size()) or not file.store_string("\n".join(skipped)):
			push_error("[ship-picture-export] cannot write " + receipt)
			return
		file.close()
		print("[ship-picture-export] skipped %d unreferenced ship pictures, kept %d referenced: %s" % [skipped.size(), needed.size(), receipt])
