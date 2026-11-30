# Issue 2419: the layer-split effects experiment switch. OFF by default, so the game and the playtest exe are unchanged.
#
# Each effect layer (flash, core, debris, smoke, sparks, scorch) was reworked by its own agent, judged in its own close-up
# clip; the layer code lives in fx/layers/<layer>.gd and the existing effects call into it only when its layer is on.
#
# Turn layers on for a run with the environment variable VS_LAYER_SPLIT: "all", or a comma list such as "flash,core".
# The project setting rendering/effects/layer_split (a string, default "") does the same; it is not written to
# project.godot, so with nothing set every `on()` is false and no effect code path, random draw or node count changes.
const LAYERS := ["flash", "core", "debris", "smoke", "sparks", "scorch"]

static var _set: Dictionary = {}   # not GPU: layer names
static var _read := false   # not GPU: a flag


static func on(layer: String) -> bool:
	if not _read:
		_load()
	return _set.has(layer)


# The layer's script (fx/layers/<layer>.gd), or null when the layer is off. Loaded only when on, so a layer file is never
# parsed in a normal game run. Call sites: `var L = LAYERS.mod("flash"); if L != null: L.something(...)`.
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
