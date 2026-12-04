# Issue 2419: switch for optional layer experiments. The approved pilot effects run with it off (Refs #2533).
#
# Each death and hit layer (flash, core, debris, smoke, sparks, scorch; issue 2436 adds the weapon layers below) was
# reworked by its own agent, judged in its own close-up clip; the layer code lives in fx/layers/<layer>.gd and the
# existing effects call into the optional routes only when their layer is on.
#
# Turn layers on for a run with the environment variable VS_LAYER_SPLIT: "all", or a comma list such as "flash,core".
# The project setting rendering/effects/layer_split (a string, default "") does the same; it is not written to
# project.godot, so with nothing set every `on()` is false. It does not disable the default pilot paths.
# Issue 2436 adds the weapon layers: muzzle (muzzle flash and beam charge), body (the round, bolt or beam itself), trail
# (what a round leaves behind in flight), impact (a weapon hit on a hull, built on the core, debris, sparks and scorch
# layers) and shield (a weapon hit on a shield). "all" turns on every layer of both sets.
const LAYERS := ["flash", "core", "debris", "smoke", "sparks", "scorch", "muzzle", "body", "trail", "impact", "shield"]

static var _set: Dictionary = {}   # not GPU: layer names
static var _read := false   # not GPU: a flag


static func on(layer: String) -> bool:
	if not _read:
		_load()
	return _set.has(layer)


# The optional layer's script (fx/layers/<layer>.gd), or null when off. The default pilot has its own call sites.
static var _mods: Dictionary = {}


static func mod(layer: String):
	if not on(layer):
		return null
	if not _mods.has(layer):
		_mods[layer] = load("res://fx/layers/%s.gd" % layer)
	return _mods[layer]


static func any() -> bool:
	if not _read:
		_load()
	return not _set.is_empty()


# Issue 1204: drop the loaded layer scripts before quit, clearing any that cache a material (render/static_caches.gd).
static func clear_static() -> void:
	for sc in _mods.values():
		if sc != null and sc.has_method("clear_static"):
			sc.clear_static()
	_mods = {}


# tests and the bench call this after changing the variable inside one process
static func reset() -> void:
	_read = false
	_set = {}


static func _load() -> void:
	_read = true
	_set = {}
	var v := OS.get_environment("VS_LAYER_SPLIT").strip_edges().to_lower()
	if v.is_empty():
		v = str(ProjectSettings.get_setting("rendering/effects/layer_split", "")).strip_edges().to_lower()
	if v.is_empty() or v == "0" or v == "off" or v == "false":
		return
	for part in v.split(",", false):
		var k := part.strip_edges()
		if k == "all" or k == "1" or k == "true":
			for l in LAYERS:
				_set[l] = true
		elif k in LAYERS:
			_set[k] = true
