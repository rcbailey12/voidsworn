# Issue 2419: the effect layers, one script per layer in fx/layers/<layer>.gd. The approved pilot deaths run their own
# default paths (Refs #2533) whatever this switch says.
#
# Each death and hit layer (flash, core, debris, smoke, sparks, scorch; issue 2436 adds the weapon layers below) was
# reworked by its own agent, judged in its own close-up clip; the existing effects call into a layer only when it is on.
# Issue 2436 adds the weapon layers: muzzle (muzzle flash and beam charge), body (the round, bolt or beam itself), trail
# (what a round leaves behind in flight), impact (a weapon hit on a hull, built on the core, debris, sparks and scorch
# layers) and shield (a weapon hit on a shield). Issue 2822 wires torpedoes, rockets and the Glasswright star into body
# and trail.
#
# Issue 3123 (R485, R486) made the weapon layers the default; issue 3212 widens it to every layer "all" gives, so the
# shipped game (exported exe, editor run, no environment variable) draws the same layered deaths and hits every approved
# look was captured with (Chorus death R506, weapon layers 2436). With nothing set, on() is true for DEFAULT.
# The environment variable VS_LAYER_SPLIT (or the project setting rendering/effects/layer_split, a string not written
# to project.godot) picks another set for a run:
#   unset or empty   DEFAULT: every layer but scorch, the same as "all" (what the player sees)
#   "off"            no layers at all: the old single-pass look, for a before/after control arm
#   "all"            every layer but scorch (NEVER_ALL)
#   "weapons"        only the weapon layers (WEAPONS, the issue 3123 default), for comparisons
#   a comma list     exactly those layers, e.g. "muzzle,impact" or "weapons,sparks"
# A before/after run must set "off" for its control arm, never empty (Artoo on issue 3123), and log resolved().
const LAYERS := ["flash", "core", "debris", "smoke", "sparks", "scorch", "muzzle", "body", "trail", "impact", "shield"]
const WEAPONS := ["muzzle", "body", "trail", "impact", "shield"]   # issue 3123: the layered weapon effects
# Issue 3123 (Neon blocker 3 on issue 3146): the scorch layer would undo PR 3051 (flat orange patches on broken hulls),
# so "all" leaves it out; a run that needs it (the Chorus rupture recipe) names it: "all,scorch".
const NEVER_ALL := ["scorch"]
# Issue 3212: the game's default is "all" (layer_default_3212_check fails if a plain run ever loses a layer).
const DEFAULT := ["flash", "core", "debris", "smoke", "sparks", "muzzle", "body", "trail", "impact", "shield"]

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


# The layers this run draws with, in LAYERS order, for receipts (look bench, scene gate, frame-time runs).
static func resolved() -> Array:
	return LAYERS.filter(func(l): return on(l))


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
	if v.is_empty() or v == "default":
		for l in DEFAULT:
			_set[l] = true
		return
	if v == "0" or v == "off" or v == "false" or v == "none":
		return
	for part in v.split(",", false):
		var k := part.strip_edges()
		if k == "all" or k == "1" or k == "true":
			for l in LAYERS:
				if not l in NEVER_ALL:
					_set[l] = true
		elif k == "weapons":
			for l in WEAPONS:
				_set[l] = true
		elif k == "default":
			for l in DEFAULT:
				_set[l] = true
		elif k in LAYERS:
			_set[k] = true
