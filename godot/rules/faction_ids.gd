extends RefCounted
# Callers load it as `const FactionIds = preload("res://rules/faction_ids.gd")`: the project keeps no class_name scripts,
# because the global class list lives in the untracked .godot folder (the same as godot/campaign/save_rename.gd).
# R590 (issue 4070, Wave 3 Sub-PR 3.2): faction ids come in two tiers, translated only here.
# - Game ids: Godot code, both rules tables, saves and tests. sunward, hullbreakers, glasswrights, eclipse, meridian, chorus.
# - Stems: asset files and asset-pipeline data. voidsworn, corsair, ithar, deathless, hegemony, chorus. Ship codes, glb,
#   texture and folder names, faction_looks.json, cues.json, music.json, stem_pairs.json, voices.json, the portraits, the
#   wreckage kits, the ship manifest's "faction" field and the user://voidsworn_* files keep them.
# The map lives in res://rules/data/faction_ids.json, which tools/recipe/gamedata.py and the Node checks read too.
# canon() gives the game id and stem() the stem, for either form of an id. Both pass chorus and any unknown text through
# unchanged, and running either twice gives the same answer.
# The stem rule: a string built from a faction id that is then hashed, used as a seed or salt, saved inside a compound id
# (arc_<stem>_<n>, nem_<stem>_<n>, sit:<cat>:<stem>:<key>) or used to name an asset is built from stem(), so every seed, saved
# id and warm cache is exactly what it was before the rename.
# migrate_tree() renames whole strings only: dictionary keys and string values that equal an old id. Never substrings, so the
# compound ids nem_corsair_4 and arc_voidsworn_1, the format tag voidsworn-godot-campaign, the store key voidsworn.v1, ship
# codes and paths stay as written. Saves also pass SaveRename.TEXT_KEYS, so a name the player typed (a flagship called
# "corsair") stays as written. Key and item order is kept (never re-sorted). This file is not part of
# battle_api.snapshot_fingerprint(): it changes no rules result.

const PATH := "res://rules/data/faction_ids.json"

# Filled once when the script loads and only read afterwards, so effect worker threads can call canon() and stem().
static var _to_new: Dictionary = {}
static var _to_stem: Dictionary = {}


static func _static_init() -> void:
	var raw = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	var m = raw.get("legacy_to_new") if raw is Dictionary else null
	if not (m is Dictionary) or (m as Dictionary).is_empty():
		push_error("FactionIds: cannot read " + PATH)
		return
	for old in m:
		_to_new[str(old)] = str(m[old])
		_to_stem[str(m[old])] = str(old)


static func _text(id) -> String:
	if id == null: return ""
	return String(id) if (id is String or id is StringName) else str(id)


# The game id: "corsair" and "hullbreakers" both give "hullbreakers"; "chorus" and unknown text come back unchanged.
static func canon(id) -> String:
	var s := _text(id)
	return str(_to_new.get(s, s))


# The asset stem: "hullbreakers" and "corsair" both give "corsair"; "chorus" and unknown text come back unchanged.
static func stem(id) -> String:
	var s := _text(id)
	return str(_to_stem.get(s, s))


# True for an old id (a stem that differs from its game id).
static func is_legacy(id) -> bool:
	return _to_new.has(_text(id))


# A copy of the old -> new map (tests and the bridge check).
static func legacy_map() -> Dictionary:
	return _to_new.duplicate()


# A deep copy of `v` with every old id renamed (whole dictionary keys and whole string values). One line per call that
# renamed anything goes to `log`. The tables rewrite and the tests use it; saves use migrate_in_place. The caller's `v` is
# never changed, a top-level PackedStringArray included (packed arrays are shared by reference, PR 4080 round 2).
static func migrate_tree(v, log: Array = [], where := "", text_keys: Dictionary = {}) -> Variant:
	var copy = v
	if v is Dictionary or v is Array: copy = v.duplicate(true)
	elif v is PackedStringArray: copy = (v as PackedStringArray).duplicate()
	return migrate_in_place(copy, log, where, text_keys)


# The same rename, done inside `v`: dictionaries and arrays keep their identity (other references stay valid) and a
# dictionary keeps its key order. Returns `v` (or the renamed string). When a dictionary holds both an old key and its new
# key, the new key's value is kept, the old key is dropped and `log` says so.
# `text_keys` (PR 4080 round 2): dictionary keys whose strings are names the player typed or the game wrote as display text
# (SaveRename.TEXT_KEYS: ship, flagship and captain names), never faction ids. A string under one of them, or a string item
# of an array under one, is left as written and not counted, so a flagship the player named "corsair" keeps its name and
# triggers no migration or backup. A dictionary under one (a battle unit's "ship" record) is still walked by its own keys.
static func migrate_in_place(v, log: Array = [], where := "", text_keys: Dictionary = {}) -> Variant:
	var counts := {}
	var notes := []
	var out = _walk(v, counts, notes, text_keys)
	var total := 0
	var parts := PackedStringArray()
	for old in _to_new:
		if counts.has(old):
			total += int(counts[old])
			parts.append("%s -> %s %d" % [old, _to_new[old], int(counts[old])])
	var label := where if where != "" else "tree"
	if total > 0:
		log.append("%s: %d faction ids renamed (%s)" % [label, total, ", ".join(parts)])
	for n in notes:
		log.append("%s: %s" % [label, n])
	return out


static func _is_text_key(k, text_keys: Dictionary) -> bool:
	return not text_keys.is_empty() and (k is String or k is StringName) and text_keys.has(String(k))


# A value under a text key: its strings, at any depth of arrays, stay as written; a dictionary inside is walked as usual.
static func _walk_text(v, counts: Dictionary, notes: Array, text_keys: Dictionary) -> Variant:
	if v is Dictionary: return _walk(v, counts, notes, text_keys)
	if v is Array:
		var a: Array = v
		for i in a.size():
			if a[i] is Array or a[i] is Dictionary:
				a[i] = _walk_text(a[i], counts, notes, text_keys)
	return v


static func _walk(v, counts: Dictionary, notes: Array, text_keys: Dictionary = {}) -> Variant:
	if v is String:
		if _to_new.has(v):
			counts[v] = int(counts.get(v, 0)) + 1
			return _to_new[v]
		return v
	if v is StringName:
		var s := String(v)
		if _to_new.has(s):
			counts[s] = int(counts.get(s, 0)) + 1
			return StringName(_to_new[s])
		return v
	if v is Array:
		var a: Array = v
		for i in a.size():
			if a[i] is String or a[i] is StringName or a[i] is Array or a[i] is Dictionary or a[i] is PackedStringArray:
				a[i] = _walk(a[i], counts, notes, text_keys)
		return a
	if v is PackedStringArray:
		var p: PackedStringArray = v
		for i in p.size():
			if _to_new.has(p[i]):
				counts[p[i]] = int(counts.get(p[i], 0)) + 1
				p[i] = _to_new[p[i]]
		return p
	if v is Dictionary:
		var d: Dictionary = v
		var hit := false
		for k in d:
			if (k is String or k is StringName) and _to_new.has(String(k)):
				hit = true
				break
		if hit:
			var keys: Array = d.keys()
			var vals: Array = d.values()
			var kept := {}
			for i in keys.size():
				var k = keys[i]
				var nk = k
				if (k is String or k is StringName) and _to_new.has(String(k)):
					nk = _to_new[String(k)] if k is String else StringName(_to_new[String(k)])
				if nk != k and (d.has(nk) or kept.has(nk)):
					notes.append("faction key both present, kept %s and dropped %s" % [nk, k])
					continue
				if nk != k: counts[String(k)] = int(counts.get(String(k), 0)) + 1
				kept[nk] = vals[i]
			d.clear()
			for k in kept: d[k] = kept[k]
		for k in d:
			var x = d[k]
			if _is_text_key(k, text_keys):
				if x is Array or x is Dictionary: d[k] = _walk_text(x, counts, notes, text_keys)
				continue
			if x is String or x is StringName or x is Array or x is Dictionary or x is PackedStringArray:
				d[k] = _walk(x, counts, notes, text_keys)
		return d
	return v
