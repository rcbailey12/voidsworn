extends SceneTree
# godot --headless --path godot --script res://fx/test/layer_default_3212_check.gd
# Issue 3212 (R485, Ryan Nov 30 2026: "Layered effects seems significantly better, let's ensure we're using that"): the
# shipped game draws every effect layer "all" gives. A plain run, with no VS_LAYER_SPLIT and the real project settings
# (what the exported exe and an editor run see), must have every layer on but scorch (NEVER_ALL). This fails if the
# default ever goes back to off, to the weapon layers only, or if project.godot, the export presets or a root launcher
# starts setting the switch.

const GUARD := preload("res://tools/ci/check_guard.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const DEATH := preload("res://fx/fx_death.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "layer_default_3212_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


func _run() -> void:
	var old := OS.get_environment("VS_LAYER_SPLIT")
	OS.unset_environment("VS_LAYER_SPLIT")
	LAYERS.reset()
	var want: Array = LAYERS.LAYERS.filter(func(l): return not LAYERS.NEVER_ALL.has(l))
	var got: Array = LAYERS.resolved()
	_check(got == want, "a plain run draws every layer but scorch: want %s, got %s" % [want, got])
	for l in want:
		_check(LAYERS.on(l) and LAYERS.mod(l) != null, "plain run: layer %s is on and its script loads" % l)
	_check(not LAYERS.on("scorch"), "plain run: scorch stays off (PR 3051, Neon blocker on issue 3146)")
	_check(LAYERS.DEFAULT == want, "DEFAULT names the same set as \"all\"")
	# Artoo on PR 3215: the layered Chorus death (R506) is the rupture recipe. A plain run must take it, with its own
	# wound lips and pockets, while the broad scorch shader patches (PR 3051) stay off.
	_check(RUPTURE.enabled(), "plain run: the Chorus rupture recipe is on")
	_check(RUPTURE.wound_parts() != null, "plain run: the rupture's wound lips and pockets load without the scorch switch")
	_check(LAYERS.mod("scorch") == null, "plain run: the broad scorch shader patches stay unloaded")
	_check(not DEATH.rupture_palette(null, "chorus").is_empty(), "plain run: a Chorus death gets the rupture palette, not the legacy path")
	# The project setting is the second way to change the default; the shipped project must not write it.
	var ps := str(ProjectSettings.get_setting("rendering/effects/layer_split", "")).strip_edges()
	_check(ps.is_empty(), "project.godot leaves rendering/effects/layer_split unset (got \"%s\")" % ps)
	_check(not _text("res://project.godot").contains("layer_split"), "project.godot has no layer_split line")
	_check(not _text("res://export_presets.cfg").contains("VS_LAYER_SPLIT"), "export presets do not set VS_LAYER_SPLIT")
	# The player launchers at the repo root (RUN_*.bat) must not switch the layers off.
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var d := DirAccess.open(root)
	var bats := 0
	if d != null:
		for f in d.get_files():
			if f.get_extension().to_lower() == "bat":
				bats += 1
				var t := _text(root.path_join(f))
				_check(not t.contains("VS_LAYER_SPLIT"), "%s does not set VS_LAYER_SPLIT" % f)
	_check(d != null, "found the repo root to scan launchers (%d .bat files)" % bats)
	# "off" still gives the legacy single-pass path for before/after runs.
	OS.set_environment("VS_LAYER_SPLIT", "off")
	LAYERS.reset()
	_check(LAYERS.resolved().is_empty() and not LAYERS.any(), "VS_LAYER_SPLIT=off still runs the legacy path")
	_check(not RUPTURE.enabled() and RUPTURE.wound_parts() == null, "VS_LAYER_SPLIT=off keeps the legacy Chorus death")
	if old.is_empty():
		OS.unset_environment("VS_LAYER_SPLIT")
	else:
		OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	print("layer_default_3212_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)
