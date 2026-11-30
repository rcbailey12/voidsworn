extends SceneTree
# Issue 2436, R492: every kind a weapon layer recipe defines (tools/blender/vfx/weapon_layers/<layer>.py, keys
# 'lw_<layer>_<piece>') has its packed colour, flow and thickness atlas under fx/atlases/weapons/<kind>/, and every
# kind a layer script draws through fx/layers/book.gd comes from a recipe. Run headless after an import.

const DELIVERED := ["muzzle", "impact", "shield"]   # the layers this wave delivers; body and trail join after PR 2357


func _init() -> void:
	var fails := 0
	var root := ProjectSettings.globalize_path("res://").path_join("../tools/blender/vfx/weapon_layers").simplify_path()
	var kinds := {}
	var re := RegEx.create_from_string("(?m)^\\s*'(lw_[a-z0-9_]+)'\\s*:")
	var d := DirAccess.open(root)
	if d == null:
		print("WEAPON_LAYER_ATLAS FAIL: no recipe folder at " + root)
		quit(1)
		return
	for f in d.get_files():
		if f.ends_with(".py") and f != "common.py":
			for m in re.search_all(FileAccess.get_file_as_string(root.path_join(f))):
				kinds[m.get_string(1)] = f
	for kind in kinds:
		for ch in ["color", "flow", "thickness"]:
			var path := "res://fx/atlases/weapons/%s/%s_%s.png" % [kind, kind, ch]
			if not ResourceLoader.exists(path):
				print("  FAIL missing atlas %s (recipe %s)" % [path, kinds[kind]])
				fails += 1
	var used := RegEx.create_from_string("\"(lw_[a-z0-9_]+)\"")
	for layer in ["muzzle", "impact", "shield", "body", "trail"]:
		var src := FileAccess.get_file_as_string("res://fx/layers/%s.gd" % layer)
		var drawn := 0
		for m in used.search_all(src):
			drawn += 1
			if not kinds.has(m.get_string(1)):
				print("  FAIL layer %s draws %s, which no recipe bakes" % [layer, m.get_string(1)])
				fails += 1
		# Artoo on PR 2461: an empty recipe folder or a layer that draws nothing must not pass. Each delivered layer
		# needs its recipe with at least one kind and at least one baked kind drawn from its script.
		if layer in DELIVERED:
			var own := kinds.keys().filter(func(k): return k.begins_with("lw_%s_" % layer))
			if own.is_empty():
				print("  FAIL layer %s has no recipe kinds (tools/blender/vfx/weapon_layers/%s.py)" % [layer, layer])
				fails += 1
			if drawn == 0:
				print("  FAIL layer %s draws no baked lw_ kind" % layer)
				fails += 1
	print("WEAPON_LAYER_ATLAS %s: %d kinds, %d failures" % ["PASS" if fails == 0 else "FAIL", kinds.size(), fails])
	quit(0 if fails == 0 else 1)
