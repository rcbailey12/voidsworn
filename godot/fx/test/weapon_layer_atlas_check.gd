extends SceneTree
# Issue 2436, R492: every kind a weapon layer recipe defines (tools/blender/vfx/weapon_layers/<layer>.py, keys
# 'lw_<layer>_<piece>') has its packed colour, flow and thickness atlas under fx/atlases/weapons/<kind>/, and every
# kind a layer script draws through fx/layers/book.gd comes from a recipe. Run headless after an import.

const DELIVERED := ["muzzle", "impact", "shield"]   # the layers this wave delivers; body and trail join after PR 2357
const PILOT_CHECKS := preload("res://fx/test/pilot_layer_checks.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")


func _init() -> void:
	GUARD.arm(self, "weapon_layer_atlas_check")
	_run.call_deferred()


func _run() -> void:
	var fails := 0
	var recipes := ProjectSettings.globalize_path("res://").path_join("../tools/blender/vfx/weapon_layers").simplify_path()
	var kinds := {}
	var re := RegEx.create_from_string("(?m)^\\s*'(lw_[a-z0-9_]+)'\\s*:")
	var d := DirAccess.open(recipes)
	if d == null:
		print("WEAPON_LAYER_ATLAS FAIL: no recipe folder at " + recipes)
		quit(1)
		return
	for f in d.get_files():
		if f.ends_with(".py") and f != "common.py":
			for m in re.search_all(FileAccess.get_file_as_string(recipes.path_join(f))):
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
	fails += _shield_lit()
	fails += PILOT_CHECKS.new().run(root, "--pilot-unbound" in OS.get_cmdline_user_args())
	print("WEAPON_LAYER_ATLAS %s: %d kinds, %d failures" % ["PASS" if fails == 0 else "FAIL", kinds.size(), fails])
	quit(0 if fails == 0 else 1)


# Codex on PR 2461: the shield arc's drawing floor comes from each bake's measured lit share (shield.gd "lit"), so the
# drawn tree and its flash booking are one footprint. Re-measure it on the committed atlas, conservatively: every texel
# with any alpha, in any of the 16 cells, at full resolution, reaching one texel further on each side (linear filtering
# can carry a texel's alpha that far), from the cell centre with the directional quad's 0.6 width, as a share of the cell.
func _shield_lit() -> int:
	var SHIELD = load("res://fx/layers/shield.gd")
	var fails := 0
	for spec in [SHIELD.TORP, SHIELD.SHELL, SHIELD.GAUSS]:
		var kind: String = spec["kind"]
		var img := Image.load_from_file(ProjectSettings.globalize_path("res://fx/atlases/weapons/%s/%s_color.png" % [kind, kind]))
		if img == null or img.is_empty():
			print("  FAIL cannot read the %s colour atlas" % kind)
			fails += 1
			continue
		img.convert(Image.FORMAT_RGBA8)
		var data := img.get_data()
		var w: int = img.get_width()
		var c: int = w / 4
		var best := 0.0
		for f in 16:
			var ox: int = (f % 4) * c
			var oy: int = (f / 4) * c
			for y in c:
				var row: int = ((oy + y) * w + ox) * 4 + 3
				for x in c:
					if data[row + x * 4] > 0:
						var dx := absf((x + 0.5) / c - 0.5) + 1.0 / c
						var dy := absf((y + 0.5) / c - 0.5) + 1.0 / c
						best = maxf(best, Vector2(dx * 0.6, dy).length())
		var lit := 2.0 * best
		if lit > float(spec["lit"]) + 0.0005:
			print("  FAIL %s lights %.4f of its cell, past shield.gd's lit %.3f: the arc would draw past its booking" % [kind, lit, float(spec["lit"])])
			fails += 1
		else:
			print("  %s lit share %.4f (shield.gd %.3f)" % [kind, lit, float(spec["lit"])])
	return fails
