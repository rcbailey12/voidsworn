extends SceneTree
# Issue 4445 (PT9 slice 6b): every faction has its own sound on every death, shield, torpedo and lance cue it can reach.
# The factions, their shielded hulls and their weapons come from the rules tables, so a new faction, a first Eclipse
# shield or a new torpedo fails here until it has a sound. A cell with no sound of its own must be in one of the lists below.
const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # cues.json keys its variants by the old stems
const CLIPS := "res://audio/clips/"
const DEATH_CUES := ["boom_s", "boom_m", "boom_l", "pop", "death_powerdown", "death_vent", "death_crack", "death_tail",
	"wreck", "chunk_cool", "death_run", "hulk_vent"]
const SHIELD_CUES := ["shield", "shield_break"]
# Ryan, Dec 1 2026 (contrib/opus/sound/waveh_picks_ryan_1201.json, "shield_rule"): these two have no shields, so no
# shield sound is wired for them. gate3_check and wave_hi_mix_check hold the same rule.
const NO_SHIELD := ["chorus", "eclipse"]
const NO_LANCE := ["chorus", "hullbreakers"]   # no lance or ion weapon in their pools
const OWN_CUE := {"torp_sac": "chorus"}   # a whole cue that belongs to one faction needs no variant

var fails := 0
var cells := 0
var tables: Dictionary
var index: Dictionary
var arms: Array = []   # [faction, weapon id, family ("torp", "lance" or "ion")]
var s: Node


func _init() -> void:
	GUARD.arm(self, "audio_parity_6f_pt9_check")
	_run.call_deferred()


func _ok(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		print("  FAIL ", message)


func _run() -> void:
	tables = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]
	index = JSON.parse_string(FileAccess.get_file_as_string(CLIPS + "index.json"))
	s = Sfx.new()
	root.add_child(s)
	await process_frame
	_read_arms()
	var need := _needed()
	cells = need.size()
	for gap in _gaps(s.cues, need):
		_ok(false, gap)
	_distinct()
	_routes()
	# The gate itself: with any one cell taken out, the audit must name it.
	for cell in need:
		var broken: Dictionary = s.cues.duplicate()
		broken[cell[0]] = s.cues[cell[0]].duplicate()
		broken[cell[0]]["variants"] = s.cues[cell[0]].get("variants", {}).duplicate()
		broken[cell[0]]["variants"].erase(cell[1])
		_ok(_gaps(broken, need).size() == 1, "taking out %s:%s fails the audit" % cell)
	s.stop_all()
	s.free()
	print("AUDIO PARITY 6F CHECK %s (%d faction cells, %d failed)" % ["PASS" if fails == 0 else "FAIL", cells, fails])
	quit(0 if fails == 0 else 1)


# Every torpedo, lance and ion weapon a faction can mount, by the family the battle gives it.
func _read_arms() -> void:
	var battle = load("res://scenes/battle/battle.gd").new()
	var lanceless := []
	for fac in tables["FACTIONS"]:
		var fams := []
		for wid in tables["FAC_WPOOL"][fac]:
			var kind: String = tables["W"][wid]["k"]
			var fam: String = battle._wfam({"fac": fac, "squadron": kind == "sq"}, {"kind": kind, "weapon_id": wid})
			if fam in ["torp", "lance", "ion"]:
				arms.append([fac, wid, fam])
				fams.append(fam)
		_ok(fams.has("torp"), fac + " has a torpedo to hear")
		if not fams.has("lance") and not fams.has("ion"):
			lanceless.append(fac)
	battle.free()
	lanceless.sort()
	_ok(lanceless == NO_LANCE, "NO_LANCE matches the weapon tables (%s)" % str(lanceless))


# Every [cue, variant] the rules let a player hear.
func _needed() -> Array:
	var out := []
	var unshielded := []
	_ok(tables["FACTIONS"].size() == 6, "the rules hold six factions")
	for fac in tables["FACTIONS"]:
		var stem := FactionIds.stem(fac)
		for cue in DEATH_CUES:
			out.append([cue, stem])
		var hulls: Array = tables["HULLS"].values().filter(func(h): return h.get("fac", "") == fac)
		if hulls.any(func(h): return _num(h.get("sh", 0)) > 0.0):
			for cue in SHIELD_CUES:
				out.append([cue, stem])
		else:
			unshielded.append(fac)
			for cue in SHIELD_CUES:
				_ok(not s.cues[cue]["variants"].has(stem), "%s has no shield, so no %s sound" % [fac, cue])
	unshielded.sort()
	_ok(unshielded == NO_SHIELD, "NO_SHIELD matches the hull tables (%s)" % str(unshielded))
	for arm in arms:
		var variant := FactionIds.stem(arm[0]) + "." + str(arm[1])
		var shot := _shot_cue(arm[0], arm[2])
		if OWN_CUE.get(shot, "") != arm[0]:
			out.append([shot, variant])
		out.append(["torp_charge" if arm[2] == "torp" else "lance_charge", variant])
	return out


# A table number: plain, or an encoded float ("#d:<hex>"), which is never a plain zero.
func _num(v) -> float:
	return 1.0 if v is String else float(v)


func _shot_cue(fac: String, fam: String) -> String:
	if fam == "torp":
		return str(Sfx.TORP_BY_FACTION.get(fac, ""))
	return "lance_dark" if fac == "eclipse" else "lance_choir" if fac == "glasswrights" else "lance_ion" if fam == "ion" else "lance"


# One line for each needed cell that is missing, still carries the base sound under it, or names a clip that is not there.
func _gaps(cues: Dictionary, need: Array) -> Array:
	var out := []
	for cell in need:
		var v: Dictionary = cues.get(cell[0], {}).get("variants", {}).get(cell[1], {})
		var layers: Array = v.get("layers", [])
		var missing := layers.filter(func(l): return not _on_disk(str(l["s"])))
		if layers.is_empty() or not bool(v.get("replace", false)) or not missing.is_empty():
			out.append("%s:%s has no sound of its own on disk (%s)" % [cell[0], cell[1], str(missing)])
	return out


func _on_disk(clip_set: String) -> bool:
	var files: Array = index.get(clip_set, [])
	return not files.is_empty() and files.all(func(f): return FileAccess.file_exists(CLIPS + str(f)))


# A variant that only copies another faction's layers, or the base's, is a gap with a name on it.
func _distinct() -> void:
	for cue in DEATH_CUES + SHIELD_CUES:
		var seen := {str(s.cues[cue]["layers"]): "the base"}
		for v in s.cues[cue]["variants"]:
			var key := str(s.cues[cue]["variants"][v]["layers"])
			_ok(not seen.has(key), "%s:%s is not a copy of %s" % [cue, v, seen.get(key, "")])
			seen[key] = v


# The real calls the battle makes, for the game id and the old stem alike.
func _routes() -> void:
	var heard := []
	s.cue_started.connect(func(cue, o): heard.append([cue, str(o.get("variant", ""))]))
	var at_once := func(_t: float, f: Callable) -> void: f.call()
	for fac in tables["FACTIONS"]:
		var stem := FactionIds.stem(fac)
		for cue in DEATH_CUES:
			_heard(heard, func(): s.play(cue, {"pos": Vector3.ZERO, "variant": fac}), [[cue, stem]])
		if not fac in NO_SHIELD:
			_heard(heard, func(): s.shield(Vector3.ZERO, false, fac, 20.0), [["shield", stem]])
			_heard(heard, func(): s.shield(Vector3.ZERO, true, fac, 20.0), [["shield_break", stem]])
	for arm in arms:
		var variant := FactionIds.stem(arm[0]) + "." + str(arm[1])
		var shot := _shot_cue(arm[0], arm[2])
		var want := [["torp_charge" if arm[2] == "torp" else "lance_charge", variant],
			[shot, "" if OWN_CUE.get(shot, "") == arm[0] else variant]]
		for id in [arm[0], FactionIds.stem(arm[0])]:
			if arm[2] == "torp":
				_heard(heard, func(): s.torp(id, Vector3.ZERO, 0.0, at_once, arm[1]), want)
			else:
				_heard(heard, func(): s.lance(arm[2] == "ion", id, Vector3.ZERO, 0.0, at_once, [], arm[1]), want)


func _heard(heard: Array, act: Callable, want: Array) -> void:
	s.stop_all()
	heard.clear()
	act.call()
	for row in want:
		_ok(row in heard, "%s:%s starts (heard %s)" % [row[0], row[1], str(heard)])
		var branch: Dictionary = s.cues[row[0]] if row[1] == "" else s.cues[row[0]]["variants"][row[1]]
		var voices: Array = s.by_cue.get(row[0], [])
		var playing: Array = voices[0]["players"].map(func(p): return p.stream) if not voices.is_empty() else []
		for layer in branch["layers"]:
			_ok(playing.any(func(st): return st in s.clips.get(layer["s"], [])), "%s:%s plays %s" % [row[0], row[1], layer["s"]])
