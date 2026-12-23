extends RefCounted
# Shared by headless checks. The reviewed list is test data, never a runtime dependency.
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const MANIFEST := "res://render/test/shader_bank_manifest.txt"


static func manifest_errors(required: Array = [], built = null) -> PackedStringArray:
	var errors := PackedStringArray()
	var listed := {}
	for line in FileAccess.get_file_as_string(MANIFEST).split("\n"):
		var label := line.strip_edges()
		if label.is_empty() or label.begins_with("#"):
			continue
		if listed.has(label):
			errors.append("duplicate manifest label " + label)
		listed[label] = true
	if listed.is_empty():
		errors.append("empty or missing " + MANIFEST)

	var bank := BUILD_ASSETS.collect_production_shaders()
	var live := {}
	for label in bank.values():
		if live.has(label):
			errors.append("duplicate production label " + label)
		live[label] = true
		if not listed.has(label):
			errors.append("unexpected production label " + label)
	for label in listed:
		if not live.has(label):
			errors.append("missing production label " + label)
	for label in required:
		if not live.has(label) or not listed.has(label):
			errors.append("required in bank and manifest: " + label)
	if built != null and (not built.get("ok", false) or built.get("count") != bank.size()):
		errors.append("expected %d built shaders, got %s" % [bank.size(), built])
	return errors
