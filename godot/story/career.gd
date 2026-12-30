extends RefCounted
# The career profile (R37 step 1): records per admiral, medals, earned titles and a short run history, kept across runs in
# its own file, user://voidsworn_career.json (plus a .bak one save behind). It is separate from the campaign save on
# purpose: nothing here is read by the campaign or battle rules, so campaign parity and battle parity never see it.
#
# Pure logic, no nodes: story.gd feeds it battles and run ends; tests feed it dictionaries (godot/story/test/).
#
# Battle input (record_battle): the rules' B after a campaign battle (fields the rules already keep: cfg, units with side,
# dead, fled, isSq, flagship, hunterFlag, captured; usage with kind, fire, aim, ram, board, cap, ord, ab, cmd), plus the run.
# Run input (record_run_end): the campaign's run dictionary at its end screen (fac, admiral, sector, stats, fleet, flagUid,
# heat, t0, aspect, boons, relics) and whether it was a victory.
#
# Issue 4857: each history row keeps a "build" (BUILD_BLANK), read through build_of. P.seals keeps the highest Threat won per
# faction and per admiral, apart from the capped history: {"facs" or "admirals": {id: {"standard" or "veteran": score}}}.

const SaveRename = preload("res://campaign/save_rename.gd")   # R589, R590: the Wave 3 medal id and faction id renames for old profiles
const SAVE_PATH := "user://voidsworn_career.json"
# 2: R589 (Wave 3) renamed the medal nemesis_slain to hunter_slain (SaveRename.hunter_career).
# 3: R590 (Wave 3.2) renamed the old faction ids to the game ids (SaveRename.faction_career): won_facs, history and chronicle
#    fac and rival_fac, live.fac, arc_rewards and paint_on keys. arc_seen and live.spoken hold compound ids built from the
#    stems (arc_voidsworn_1, sit:by_enemy:voidsworn:corsair), which stay valid unchanged.
const VERSION := 3
const HISTORY_MAX := 40
const BUILD_VERSION := 1
const RAM_HITS := ["ram", "ram_overflow", "ram_splash"]   # the hull rammed, then the two ways a ram reaches the next one
# A build with nothing in it. v 0 marks a run from before builds were kept, so a screen can say so and never guess.
const BUILD_BLANK := {"v": 0, "aspect": "", "boons": [], "relics": [], "heat": {"score": 0, "mods": []}, "difficulty": "",
	"playtest_all": false, "fleet": [], "top_boon": {}}

var titles_data: Dictionary = {}
var medals_data: Dictionary = {}
var threat_rows: Dictionary = {}   # the rules' HEAT table (story.gd hands it over; read from the tables when it has not)
var P: Dictionary = {}          # the profile
var save_path := SAVE_PATH
var persist := false            # write the file on every change (the game); tests and bot runs keep it in memory
var new_medals: Array = []      # medal ids earned since the last take_new_medals() (for a toast)
# R589: the pre-Wave-3 backups load_profile could not write, one per profile file (SaveRename.pending_key -> {"save", "bak",
# "text"}). save_profile retries the one for its file first and writes nothing while it still fails, so the old profile is
# never rotated away (SaveRename.pending_backup_ready). An entry leaves only once its backup is on disk: a later load of
# the same file (even one that fails) or of another file never drops it (PR 4072 round 3).
var _pre_wave3_backups: Dictionary = {}


func _init() -> void:
	titles_data = _json("res://story/data/titles.json")
	medals_data = _json("res://story/data/medals.json")
	P = default_profile()


static func _json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("story: missing " + path)
		return {}
	var d = JSON.parse_string(f.get_as_text())
	return d if d is Dictionary else {}


static func default_profile() -> Dictionary:
	return {"v": VERSION, "admirals": {}, "medals": {}, "history": [], "live": {}, "won_facs": [],
		"totals": {"runs": 0, "wins": 0, "battles": 0, "kills": 0, "lost": 0,  "flag_kills": 0}, "chronicle": [],
		"arc_rewards": {}, "paint_on": {}, "seals": {"facs": {}, "admirals": {}}}


# ---------------------------------------------------------------- faction arcs (cosmetic rewards; data/arcs.json)

var arcs_data: Dictionary = {}


func arcs() -> Dictionary:
	if arcs_data.is_empty():
		arcs_data = _json("res://story/data/arcs.json")
	return arcs_data


# Every medal the profile can hold: the base twelve plus one per faction arc.
func all_medals() -> Array:
	var out: Array = medals_data.get("medals", []).duplicate()
	for fac in arcs():
		if arcs()[fac] is Dictionary and arcs()[fac].get("medal") is Dictionary:
			out.append(arcs()[fac]["medal"])
	return out


# A faction arc's ending (beat 3 fought). won: the Hunter's last fight was won, which finishes the arc and pays its
# rewards: the arc medal, the arc title, the flagship paint (switched on), and the unlock id stream B's rules read.
# choices: {beat: option key}, kept for the Chronicle. Returns the Chronicle row.
func record_arc_end(fac: String, admiral: String, rival: String, choices: Dictionary, won: bool, rival_fac: String = "", run_id: String = "") -> Dictionary:
	var L: Dictionary = P.get("live", {}) if P.get("live") is Dictionary else {}
	if run_id != "":
		var settled_runs = P.get("arc_runs")
		if settled_runs is Dictionary and settled_runs.has(run_id):
			for existing in P.get("chronicle", []):
				if existing is Dictionary and str(existing.get("run_key", "")) == run_id:
					return existing
			return {}
		for existing in P.get("chronicle", []):
			if existing is Dictionary and str(existing.get("run_key", "")) == run_id:
				return existing
	var A: Dictionary = arcs().get(fac, {})
	var row := {"t": int(Time.get_unix_time_from_system()), "fac": fac, "arc": str(A.get("arc", fac)), "admiral": admiral, "rival": rival, "choices": choices, "won": won}
	if run_id != "":
		row["run_key"] = run_id
	# the run facts the Chronicle shows (outlines.md, "What a Chronicle entry records")
	row["said"] = L.get("arc_labels", {}).duplicate() if L.get("arc_labels") is Dictionary else {}
	row["first_lost"] = str(L.get("first_lost", ""))
	row["rival_fac"] = rival_fac
	P["chronicle"].append(row)
	if P["chronicle"].size() > 60:
		P["chronicle"] = P["chronicle"].slice(P["chronicle"].size() - 60)
	if run_id != "":
		if not (P.get("arc_runs") is Dictionary):
			P["arc_runs"] = {}
		P["arc_runs"][run_id] = true
	if won and not A.is_empty():
		award(str(A["medal"]["id"]))
		var first: bool = not P["arc_rewards"].has(fac)
		var prior := arc_reward(fac)
		var who := _ids(prior.get("admirals"))
		if admiral != "" and not who.has(admiral):
			who.append(admiral)
			if L.get("admiral") == admiral: L["arc_title"] = A.get("title", "")
		P["arc_rewards"][fac] = {"title": str(A.get("title", "")), "paint": str(A.get("paint", {}).get("id", "")), "unlock": str(A.get("unlock_variant", "")),
			"first": prior.get("first", row.get("t")), "count": int(_number(prior.get("count"))) + 1, "admirals": who}
		if first:
			P["paint_on"][fac] = true
	save_profile()
	return row


# The flagship paint for a faction: {id, n, hull, trim, glow, pattern} when earned and switched on, else {}.
func flagship_paint(fac: String) -> Dictionary:
	if not P["arc_rewards"].has(fac) or not bool(P["paint_on"].get(fac, false)):
		return {}
	return arcs().get(fac, {}).get("paint", {})


func set_paint(fac: String, on: bool) -> void:
	if P["arc_rewards"].has(fac):
		P["paint_on"][fac] = on
		save_profile()


# Hull variant ids earned by finishing arcs (stream B's rules decide what they do; see godot/story/unlocks.md).
func arc_unlocks() -> Array:
	var out: Array = []
	for fac in P["arc_rewards"]:
		var u: Variant = arc_reward(fac).get("unlock")
		if u is String and u != "":
			out.append(u)
	return out


# The arc title for a faction; with an admiral id, only when that admiral is the one who finished the arc.
func arc_title(fac: String, admiral: String = "") -> String:
	var rw := arc_reward(fac)
	if admiral != "" and not _ids(rw.get("admirals")).has(admiral):
		return ""
	return rw["title"] if rw.get("title") is String else ""


func arc_reward(fac: String) -> Dictionary:
	var rewards: Variant = P.get("arc_rewards")
	return rewards[fac] if rewards is Dictionary and rewards.get(fac) is Dictionary else {}


# A beat card was shown (variants prefer the version seen less) and a choice made (kept for the Chronicle).
func note_arc_choice(run: Dictionary, beat_id: String, beat_no: int, key: String, label: String = "") -> void:
	if not P.get("arc_seen") is Dictionary:
		P["arc_seen"] = {}
	P["arc_seen"][beat_id] = int(_number(P["arc_seen"].get(beat_id))) + 1
	var L := _live(run)
	if not L.has("arc_choices"):
		L["arc_choices"] = {}
	L["arc_choices"][str(beat_no)] = key
	if not L.has("arc_labels"):
		L["arc_labels"] = {}
	L["arc_labels"][str(beat_no)] = label if label != "" else key
	save_profile()


# How many times an arc of this faction has been played to its end (won or lost).
func arcs_finished(fac: String) -> int:
	return P["chronicle"].filter(func(e): return e is Dictionary and str(e.get("fac", "")) == fac).size()


# The last finished run with this faction: {} or its history row.
func last_run_of(fac: String) -> Dictionary:
	for i in range(P["history"].size() - 1, -1, -1):
		var row = P["history"][i]
		if row is Dictionary and str(row.get("fac", "")) == fac and not bool(row.get("abandoned", false)):
			return row
	return {}


# ---------------------------------------------------------------- load and save

func load_profile() -> void:
	P = default_profile()
	# R589: an original an earlier load kept for this file is retried as it was kept, whatever this load reads (the file may
	# be gone, unreadable or damaged now); it leaves only once its backup is on disk.
	var had_pending := SaveRename.has_pending(_pre_wave3_backups, save_path)
	if had_pending: SaveRename.retry_pending(_pre_wave3_backups, save_path)
	var rejected: Array[String] = []
	var text := ""
	var d := {}
	for path in [save_path, save_path + ".bak"]:
		if not FileAccess.file_exists(path): continue
		text = FileAccess.get_file_as_string(path)
		d = _read_profile(text)
		if not d.is_empty(): break
		if persist and not _keep_corrupt(path):
			push_warning("Career: could not preserve " + path + ". Will retry before saving.")
		rejected.append(text)
	# Only after both strict reads fail. Keep one snapshot, including its totals even if no rows survive.
	if d.is_empty():
		for original in rejected:
			var candidate := _read_profile(original, true)
			if candidate.is_empty(): continue
			if not d.is_empty() and candidate["history"].is_empty(): continue
			d = candidate
			text = original
			if not d["history"].is_empty(): break
	if d.is_empty(): return
	var renamed := []
	P = _migrate(d, renamed)
	# R589: keep the unedited source of the selected profile, including any rejected rows.
	var bak := SaveRename.backup_path(save_path)
	if persist and not renamed.is_empty() and not had_pending and not SaveRename.backup_once(bak, text):
		SaveRename.keep_pending(_pre_wave3_backups, save_path, {"save": save_path, "bak": bak, "text": text})


static func _read_profile(text: String, salvage := false) -> Dictionary:
	var j := JSON.new()
	if j.parse(text) != OK or not (j.data is Dictionary): return {}
	var d: Dictionary = j.data
	var v: Variant = d.get("v")
	if not (v is int or v is float) or v < 1 or v > VERSION or v != floor(v): return {}
	var base := default_profile()
	for k in base:
		if k != "v" and d.has(k) and typeof(d[k]) != typeof(base[k]): return {}
	if salvage:
		d["history"] = d.get("history", []).filter(valid_history_row)
		return d
	for row in d.get("history", []):
		if not valid_history_row(row):
			return {}
	return d


# Older saves can omit later fields. Check every present value before the History tab converts it.
static func valid_history_row(row: Variant) -> bool:
	if not row is Dictionary or not row.get("fac") is String or row["fac"].is_empty():
		return false
	for key in ["admiral", "admiral_name", "fac", "title", "title_name", "flagship"]:
		if row.has(key) and not row[key] is String:
			return false
	for key in ["t", "sector", "battles", "kills", "lost", "captures", "mins"]:
		var n: Variant = row.get(key, 0)
		# Keep timestamps within calendar years 1970 through 9999 and counts within signed 32 bits.
		var limit := 253402300799 if key == "t" else 2147483647
		if not (n is int or n is float) or not is_finite(n) or n < 0 or n != floor(n) or n > limit:
			return false
	return not row.has("victory") or row["victory"] is bool


func _migrate(d: Dictionary, renamed: Array = []) -> Dictionary:
	if float(d.get("v", 0)) < 3: SaveRename.faction_career(d, renamed)
	if float(d.get("v", 0)) < 2: SaveRename.hunter_career(d, renamed)
	var base := default_profile()
	for k in base.keys():
		if d.get(k) == null or typeof(d[k]) != typeof(base[k]):
			d[k] = base[k]
	for k in base["totals"].keys():
		d["totals"][k] = _number(d["totals"].get(k))
	for group in ["admirals", "medals", "arc_rewards"]:
		for id in d[group].keys():
			if not d[group][id] is Dictionary: d[group].erase(id)
	for a in d["admirals"].values():
		if not a.get("titles") is Dictionary: a["titles"] = {}
		a["flagships"] = _ids(a.get("flagships"))
		for title in a["titles"]: a["titles"][title] = _number(a["titles"][title])
		for key in ["runs", "wins", "best", "battles", "kills", "lost"]: a[key] = _number(a.get(key))
	var live: Dictionary = d["live"]
	if live.has("key"):
		if live["key"] is String and not (live["key"] as String).is_empty(): live["key"] = _norm_live_key(live["key"])
		else: live.erase("key")
	if live.get("fight") is String: live["fight"] = _id_text(live["fight"])
	for key in ["arc_choices", "arc_labels"]:
		if live.has(key) and not live[key] is Dictionary: live[key] = {}
	for key in ["kind", "fire", "ord", "ab", "boons"]:
		if live.has(key) or live.has("key"):
			if not live.get(key) is Dictionary: live[key] = {}
			for id in live[key]: live[key][id] = _number(live[key][id])
	for key in ["sector", "sector_lost", "sector_battles", "battles", "kills", "lost", "unscarred", "aim", "ram", "cmd"]:
		if live.has(key) or live.has("key"):
			live[key] = _number(live.get(key))
	if live.has("new_medals"): live["new_medals"] = _ids(live["new_medals"])
	for kind in base["seals"]:
		if not d["seals"].get(kind) is Dictionary: d["seals"][kind] = {}
	d["v"] = VERSION
	return d


func save_profile() -> void:
	if not persist:
		return
	# R589: a pending pre-Wave-3 backup goes to disk first. While it cannot, nothing is written and the old profile stays.
	if not SaveRename.pending_backup_ready(_pre_wave3_backups, save_path):
		return
	var path := ProjectSettings.globalize_path(save_path)
	var backup := path + ".bak"
	var previous := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	var rotate := not _read_profile(previous).is_empty()
	# Recheck on disk even if load ran without persistence. Never rotate a salvaged profile as a good original.
	if not rotate and not _keep_corrupt(path):
		push_warning("Career: save blocked to protect the damaged profile.")
		return
	if FileAccess.file_exists(backup) and _read_profile(FileAccess.get_file_as_string(backup)).is_empty() and not _keep_corrupt(backup):
		push_warning("Career: save blocked to protect the damaged backup.")
		return
	var tmp := path + ".tmp"
	if not _stage_profile(tmp, JSON.stringify(P, " ").to_utf8_buffer()):
		push_warning("Career: could not write the new profile.")
		return
	if rotate:
		if not _stage_profile(backup + ".tmp", previous.to_utf8_buffer()) or not _publish(backup):
			DirAccess.remove_absolute(tmp)
			push_warning("Career: could not refresh the backup; the current profile was kept.")
			return
	if not _publish(path):
		push_warning("Career: could not replace the profile.")


# Compare bytes, not decoded JSON. Repeated loads reuse only an identical copy.
static func _keep_corrupt(path: String) -> bool:
	if not FileAccess.file_exists(path): return true
	var src := FileAccess.open(path, FileAccess.READ)
	if src == null: return false
	var bytes := src.get_buffer(src.get_length())
	if bytes.size() != src.get_length(): return false
	var stem := ProjectSettings.globalize_path(path).trim_suffix(".json") + ".corrupt"
	var dest := stem + ".json"
	var n := 0
	while not DirAccess.dir_exists_absolute(dest) and FileAccess.file_exists(dest):
		if SaveRename.staged_matches(dest, bytes): return true
		n += 1
		dest = stem + ".%d.json" % n
	if not _stage_profile(dest + ".tmp", bytes): return false
	return _publish(dest, bytes)


static func _publish(path: String, original: Variant = null) -> bool:
	var tmp := path + ".tmp"
	var ready := not DirAccess.dir_exists_absolute(path)
	if original is PackedByteArray:
		ready = SaveRename.staged_matches(tmp, original) and SaveRename.backup_state(path) == "missing"
	if ready and DirAccess.rename_absolute(tmp, path) == OK:
		return true
	DirAccess.remove_absolute(tmp)
	return false


static func _stage_profile(path: String, bytes: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null: return false
	var ok := f.store_buffer(bytes)
	f.flush()
	ok = ok and f.get_error() == OK and f.get_length() == bytes.size()
	f.close()
	if not ok: DirAccess.remove_absolute(path)
	return ok


# ---------------------------------------------------------------- the live run

static func _id_text(v) -> String:
	if v is int: return str(v)
	if v is float and is_finite(v) and v == floor(v) and absf(v) < 9007199254740992.0: return str(int(v))
	if v is String:
		var s: String = v
		if s.ends_with(".0") and s.left(-2).is_valid_int(): return s.left(-2)
		return s
	return str(v)


static func _norm_live_key(v) -> String:
	if not (v is String): return ""
	var parts := (v as String).split(":", true, 1)
	return "%s:%s" % [_id_text(parts[0]), parts[1]] if parts.size() == 2 else v


static func run_key(run) -> String:
	if not (run is Dictionary):
		return ""
	return "%s:%s" % [_id_text(run.get("t0", 0)), str(run.get("admiral", ""))]


func _live(run: Dictionary) -> Dictionary:
	var key := run_key(run)
	if _norm_live_key(P["live"].get("key", "")) != key:
		P["live"] = {"key": key, "fac": str(run.get("fac", "")), "admiral": str(run.get("admiral", "")), "sector": int(run.get("sector", 1)),
			"sector_lost": 0, "sector_battles": 0, "battles": 0, "kills": 0, "lost": 0, "unscarred": 0,
			"kind": {}, "fire": {}, "aim": 0, "ram": 0, "ord": {}, "ab": {}, "cmd": 0}
	elif P["live"].get("key", "") != key:
		P["live"]["key"] = key
	return P["live"]


static func _number(x: Variant) -> float:
	return float(x) if (x is int or x is float) and is_finite(x) and x >= 0 else 0.0


static func _add(d: Dictionary, k: String, n) -> void:
	d[k] = _number(d.get(k)) + _number(n)


static func _addmap(dst: Dictionary, src) -> void:
	if src is Dictionary:
		for k in src.keys():
			_add(dst, str(k), src[k])


func _adm(id: String) -> Dictionary:
	if not P["admirals"].has(id):
		P["admirals"][id] = {"runs": 0, "wins": 0, "best": 0, "battles": 0, "kills": 0, "lost": 0, "titles": {}, "last_title": "", "flagships": []}
	return P["admirals"][id]


func award(id: String, note: String = "") -> void:
	var m: Dictionary = P["medals"].get(id, {})
	if m.is_empty():
		new_medals.append(id)
		# The signal queue drains each screen. Keep this run's first awards across Continue.
		var live: Dictionary = P["live"]
		if live.has("key"):
			if not live.has("new_medals"): live["new_medals"] = []
			live["new_medals"].append(id)
		m = {"count": 0, "first": int(Time.get_unix_time_from_system()), "note": note}
	m["count"] = int(_number(m.get("count"))) + 1
	P["medals"][id] = m


func take_new_medals() -> Array:
	var out := new_medals.duplicate()
	new_medals.clear()
	return out


# The sector changed: an Unbroken medal when the sector before was cleared without a loss.
func note_sector(run: Dictionary) -> void:
	var L := _live(run)
	var s := int(run.get("sector", 1))
	if s > int(L["sector"]):
		if int(L["sector_lost"]) == 0 and int(L["sector_battles"]) > 0:
			award("unbroken", "sector %d" % int(L["sector"]))
		L["sector"] = s
		L["sector_lost"] = 0
		L["sector_battles"] = 0


# Two readings of the enemy AI level as one: "standard" when either is, "" (unknown) when they do not settle it.
static func both_levels(a: String, b: String) -> String:
	return a if a == b else ("standard" if "standard" in [a, b] else "")


static func _fight_seed(B: Dictionary) -> String:
	return _id_text(B["cfg"].get("seed")) if B.get("cfg") is Dictionary else ""


# The level of one fight, saved as it is set up and again on every Continue. The setting can change in between, each Continue
# writes the new setting into the next round save, and a fight saved with its result comes back without being set up. So only
# this record knows the level the enemy fleet was rolled at. A fight met part way with no record is unknown.
func note_fight(run: Dictionary, B: Dictionary, level: String) -> void:
	var L := _live(run)
	var seed_id := _fight_seed(B)
	var was := fight_level(run, B) if _id_text(L.get("fight", "")) == seed_id or int(B.get("round", 1)) > 1 else level
	L.merge({"fight": seed_id, "fight_ai": both_levels(was, level)}, true)
	save_profile()


func fight_level(run: Dictionary, B: Dictionary) -> String:
	var L := _live(run)
	return str(L.get("fight_ai", "")) if _id_text(L.get("fight", "")) == _fight_seed(B) else ""


# The level of the battle about to be recorded. A run counts as Veteran only when every battle was.
func note_level(run: Dictionary, level: String) -> void:
	var L := _live(run)
	L["difficulty"] = both_levels(str(L.get("difficulty", "")) if float(L["battles"]) > 0 else level, level)


# One finished campaign battle. result: "win", "loss" or "retreat".
func record_battle(run: Dictionary, B: Dictionary, result: String) -> Dictionary:
	var L := _live(run)
	note_sector(run)
	if not L.get("down") is Array: L["down"] = []   # [uid, row] of every ship the run has lost: the campaign strikes them from run.fleet
	var lost := 0
	var kills := 0
	var alive := 0
	var flag_kill := false
	var hunter_kill := false
	for u in B.get("units", []):
		if not (u is Dictionary) or _t(u.get("isSq")):
			continue
		var dead := _t(u.get("dead")) and not _t(u.get("fled"))
		if str(u.get("side", "")) == "player":
			if _t(u.get("reinf")): continue
			if dead:
				lost += 1
				if u.get("ship") is Dictionary:
					var uid := str(u["ship"].get("uid", ""))
					L["down"] = L["down"].filter(func(x): return x is Array and x.size() == 2 and x[0] != uid) + [[uid, _ship_row(u["ship"], false)]]
				if str(L.get("first_lost", "")) == "" and str(u.get("name", "")) != "":
					L["first_lost"] = str(u["name"])
			elif not dead and not _t(u.get("fled")):
				alive += 1
		elif dead:
			kills += 1
			if _t(u.get("boss")):
				flag_kill = true
			if _t(u.get("hunterFlag")):
				hunter_kill = true
	var us: Dictionary = B.get("usage", {}) if B.get("usage") is Dictionary else {}
	_addmap(L["kind"], us.get("kind"))
	_addmap(L["fire"], us.get("fire"))
	_addmap(L["ord"], us.get("ord"))
	_addmap(L["ab"], us.get("ab"))
	if not L.get("boons") is Dictionary: L["boons"] = {}   # a run already under way when builds arrived
	if B.get("boonStats") is Dictionary:   # counted while the run still holds it: a Chorus fleet can eat the core later
		for b in _boons(run): _add(L["boons"], b["id"], B["boonStats"].get(b["id"], 0))
	for k in ["aim", "ram", "cmd"]:
		_add(L, k, us.get(k, 0) if us.get(k) != null else 0)
	_add(L, "battles", 1)
	_add(L, "kills", kills)
	_add(L, "lost", lost)
	_add(L, "sector_battles", 1)
	_add(L, "sector_lost", lost)
	if lost == 0:
		_add(L, "unscarred", 1)
	var T: Dictionary = P["totals"]
	_add(T, "battles", 1)
	_add(T, "kills", kills)
	_add(T, "lost", lost)
	var A := _adm(str(run.get("admiral", "")))
	_add(A, "battles", 1)
	_add(A, "kills", kills)
	_add(A, "lost", lost)
	var kind := str(B.get("cfg", {}).get("kind", "")) if B.get("cfg") is Dictionary else ""
	if result == "win":
		award("first_blood")
		if kind == "boss" or flag_kill:
			_add(T, "flag_kills", 1)
			award("flag_breaker")
		if int(B.get("round", 99)) <= 3:
			award("lightning")
		if alive == 1:
			award("last_stand")
		# issue 1480: only the kill that ends him (the campaign has settled the fight by now); the Eclipse rival's first
		# Sector 3 kill only makes him reassemble for one last fight
		var hunter_dead: bool = run.get("hunter") is Dictionary and _t(run["hunter"].get("dead"))
		if hunter_kill and int(run.get("sector", 1)) >= 3 and hunter_dead:
			award("hunter_slain")
		var facts := battle_facts(B)
		facts.merge({"boss": int(kind == "boss" and flag_kill), "kills": kills, "lost": lost})   # a Vault guard flies a flagship hull in an elite fight
		_award_feats("battle", str(run.get("fac", "")), facts)
	if float(T["kills"]) >= 100 and not P["medals"].has("centurion"):
		award("centurion")
	save_profile()
	return {"kills": kills, "lost": lost, "alive": alive, "result": result, "flag_kill": flag_kill, "hunter_kill": hunter_kill}


static func _t(x) -> bool:
	if x == null:
		return false
	if x is bool:
		return x
	if x is int or x is float:
		return x != 0
	if x is String:
		return x != ""
	return true


# ---------------------------------------------------------------- faction feats (issue 4857; medals.json rows with a fac)

# What the battle feats read, all from fields the rules already keep: units, usage and the hit records (combat_events). A
# battle without hit records (a stand-in fight, an older save) shows no ram or wing kills and never counts as untouched.
static func battle_facts(B: Dictionary) -> Dictionary:
	var ours := {}
	var wings := {}
	var foes := {}
	var out := {"rounds": int(B.get("round", 99)), "risen": 0, "ram_kills": 0, "wing_kills": 0}
	for u in B.get("units", []):
		if not u is Dictionary: continue
		var id := str(u.get("id", ""))
		if str(u.get("side", "")) != "player":
			if not _t(u.get("isSq")): foes[id] = true
		elif _t(u.get("reinf")): continue   # a Garrison ally is not the player's ship. Enemy reinforcements count as kills.
		elif _t(u.get("isSq")): wings[id] = true
		else:
			ours[id] = true
			if u.get("risen") != null and not _t(u.get("dead")): out["risen"] += 1
	var hits: Array = B["combat_events"] if B.get("combat_events") is Array else []
	var untouched := not hits.is_empty()
	for e in hits:
		if not e is Dictionary or not e.get("target_ship_id") is String:
			untouched = false
			continue
		if ours.has(e["target_ship_id"]):
			# Unknown damage cannot prove an untouched hull or cancel a real hit.
			var hull: Variant = e.get("hull_applied")
			if not (hull is float or hull is int) or hull != 0: untouched = false
		elif foes.has(e.get("target_ship_id")) and _t(e.get("is_killing_blow")):
			if wings.has(e.get("source_unit_id")): out["wing_kills"] += 1
			elif e.get("weapon_id") in RAM_HITS and ours.has(e.get("attacker_ship_id")): out["ram_kills"] += 1
	out["untouched"] = int(untouched)
	var us: Dictionary = B["usage"] if B.get("usage") is Dictionary else {}
	for k in ["ram", "ion"]: out[k] = _number(us.get(k))
	var fire: Dictionary = us["fire"] if us.get("fire") is Dictionary else {}
	out["flank"] = _number(fire.get("Port flank")) + _number(fire.get("Starboard flank"))
	for k in (us["ab"] if us.get("ab") is Dictionary else {}): out["ab_" + str(k)] = _number(us["ab"][k])
	return out


# What the run feats read from a won run's build.
static func run_facts(build: Dictionary) -> Dictionary:
	var home: Array = build["fleet"].filter(func(s): return s["survived"])
	return {"threat": build["heat"]["score"], "ships": home.size(), "mk2": home.filter(func(s): return s["mk"] >= 2).size(),
		"mk3": home.filter(func(s): return s["mk"] >= 3).size(), "linked": build["boons"].filter(func(b): return b["id"].begins_with("d_")).size()}


# Every feat of this faction whose facts reach each "need" and stay within each "cap".
func _award_feats(on: String, fac: String, facts: Dictionary) -> void:
	for m in medals_data.get("medals", []):
		if fac == "" or m.get("fac") != fac or m.get("on") != on: continue
		var need: Dictionary = m.get("need", {})
		var cap: Dictionary = m.get("cap", {})
		if need.keys().all(func(k): return float(facts.get(k, 0)) >= float(need[k])) and cap.keys().all(func(k): return float(facts.get(k, INF)) <= float(cap[k])):
			award(str(m["id"]))


# ---------------------------------------------------------------- the build of a finished run, and Threat seals (issue 4857)

static func _ids(list) -> Array:
	return list.filter(func(x): return x is String) if list is Array else []


static func _ship_row(s: Dictionary, survived: bool) -> Dictionary:
	var cap: Dictionary = s["cap"] if s.get("cap") is Dictionary else {}
	return {"hull": str(s.get("tpl", "")), "name": str(s.get("name", "")), "mk": int(s.get("mk", 1)), "refits": _ids(s.get("mods")),
		"captain": str(cap.get("full_name", "")), "rank": int(cap.get("rank", 0)), "perks": _ids(cap.get("perks")), "survived": survived}


static func _boons(run: Dictionary) -> Array:
	return (run["boons"] if run.get("boons") is Array else []).filter(func(b): return b is Dictionary and b.get("id") is String).map(
		func(b): return {"id": b["id"], "tier": int(b.get("r", 0))})


# The build for a run at its end screen. The fleet is every ship still flying, then every ship lost on the way, in order. A
# ship sold or handed over is in neither. top_boon can be a protocol the run no longer holds.
func _build(run: Dictionary, L: Dictionary, playtest_all: bool) -> Dictionary:
	var top := {}
	var counts: Dictionary = L["boons"] if L.get("boons") is Dictionary else {}
	var ids := counts.keys()
	ids.sort()   # a tie goes the same way after a reload
	for id in ids:
		if int(counts[id]) > int(top.get("count", 0)): top = {"id": id, "count": int(counts[id])}
	var fleet := []
	var flying := []
	for s in run.get("fleet", []):
		if not s is Dictionary: continue
		fleet.append(_ship_row(s, true))
		flying.append(str(s.get("uid", "")))
	for x in (L["down"] if L.get("down") is Array else []):
		if x is Array and x.size() == 2 and not x[0] in flying: fleet.append(x[1])
	var mods := _ids(run.get("heat"))
	return _whole({"v": BUILD_VERSION, "aspect": str(run["aspect"]) if run.get("aspect") is String else "", "boons": _boons(run), "relics": _ids(run.get("relics")),
		"heat": {"score": threat_score(mods), "mods": mods}, "difficulty": str(L.get("difficulty", "")), "playtest_all": playtest_all,
		"fleet": fleet, "top_boon": top})


# A history row's build, safe to draw. A row from before builds, or a damaged part of one, reads as BUILD_BLANK.
static func build_of(row: Dictionary) -> Dictionary:
	var out: Dictionary = _fit(_whole(row.get("build")), BUILD_BLANK)
	for k in ["boons", "fleet"]: out[k] = out[k].filter(func(x): return x is Dictionary)
	return out


# A deep copy with whole numbers: every number in a build is one, and a saved profile hands them back as 3.0.
static func _whole(x):
	if x is Array: return x.map(_whole)
	if x is Dictionary:
		var out := {}
		for k in x: out[k] = _whole(x[k])
		return out
	return int(x) if x is float else x


# x where it has the shape of blank, and a copy of blank where it does not.
static func _fit(x, blank):
	if blank is Dictionary and not blank.is_empty():
		var out := {}
		for k in blank: out[k] = _fit(x.get(k) if x is Dictionary else null, blank[k])
		return out
	return x if typeof(x) == typeof(blank) else _whole(blank)


# The campaign's heatLevel(): the points of each Threat modifier added up, 9 with all seven on.
func threat_score(mods: Array) -> int:
	if threat_rows.is_empty() and not mods.is_empty():
		threat_rows = _json("res://rules/data/tables.json").get("tables", {}).get("HEAT", {})
	var total := 0
	for id in mods: total += int(threat_rows.get(id, {}).get("w", 0))
	return total


# The seal for the highest Threat won. Below 0 means not won yet.
static func threat_seal(score: int) -> String:
	if score < 0: return "none"
	return "crown" if score >= 9 else ("gold" if score >= 6 else ("silver" if score >= 3 else "bronze"))


# The highest Threat won, or -1. kind: "facs" or "admirals". difficulty: "standard" or "veteran".
func best_threat(kind: String, id: String, difficulty: String) -> int:
	var row = P.get("seals", {}).get(kind, {}).get(id)
	var n = row.get(difficulty) if row is Dictionary else null
	return int(n) if n is int or n is float else -1


# A win whose level nobody knows counts as Standard, so a Veteran seal is always a run fought on Veteran throughout.
func _note_seals(fac: String, admiral: String, build: Dictionary) -> void:
	var level := "veteran" if build["difficulty"] == "veteran" else "standard"
	for pair in [["facs", fac], ["admirals", admiral]]:
		var rows: Dictionary = P["seals"][pair[0]]
		if pair[1] == "": continue
		var best := maxi(best_threat(pair[0], pair[1], level), int(build["heat"]["score"]))
		if not rows.get(pair[1]) is Dictionary: rows[pair[1]] = {}
		rows[pair[1]][level] = best


# ---------------------------------------------------------------- titles

static func _sum(d) -> float:
	var s := 0.0
	if d is Dictionary:
		for v in d.values():
			s += _number(v)
	return s if is_finite(s) else 0.0


# The numbers each title rule reads, from a live-run record.
static func title_stats(L: Dictionary) -> Dictionary:
	var kind: Dictionary = L["kind"] if L.get("kind") is Dictionary else {}
	var fire: Dictionary = L["fire"] if L.get("fire") is Dictionary else {}
	var ord: Dictionary = L["ord"] if L.get("ord") is Dictionary else {}
	var tot := _sum(kind)
	var ftot := _sum(fire)
	var b := maxf(1.0, _number(L.get("battles", 0)))
	return {
		"ram": _number(L.get("ram", 0)),
		"share_lance": (_number(kind.get("lance", 0)) + _number(kind.get("gauss", 0))) / tot if tot > 0 else 0.0,
		"share_torp": _number(kind.get("torp", 0)) / tot if tot > 0 else 0.0,
		"share_sq": _number(kind.get("sq", 0)) / tot if tot > 0 else 0.0,
		"share_battery": _number(kind.get("battery", 0)) / tot if tot > 0 else 0.0,
		"share_broad": (_number(fire.get("Port flank", 0)) + _number(fire.get("Starboard flank", 0)) + _number(fire.get("Port broadside", 0)) + _number(fire.get("Starboard broadside", 0))) / ftot if ftot > 0 else 0.0,
		"aimed": _number(L.get("aim", 0)),
		"braces": _number(ord.get("brace", 0)),
		"unscarred": _number(L.get("unscarred", 0)),
		"kills_per_battle": _number(L.get("kills", 0)) / b,
		"abilities_per_battle": _sum(L.get("ab")) / b,
	}


# The title a live-run record earns: {id, name, rule, score}.
func title_for(L: Dictionary, fac: String) -> Dictionary:
	var fb: Dictionary = titles_data.get("fallback", {})
	var best := {"id": str(fb.get("id", "steadfast")), "name": str(fb.get("n", {}).get(fac, "the Steadfast")), "rule": str(fb.get("rule", "")), "score": 0.0}
	if _number(L.get("battles", 0)) < float(titles_data.get("min_battles", 3)):
		return best
	var st := title_stats(L)
	for t in titles_data.get("titles", []):
		var need := float(t.get("need", 1))
		var sc := float(st.get(str(t.get("stat", "")), 0.0)) / need if need > 0 else 0.0
		if sc >= 1.0 and sc > float(best["score"]):
			best = {"id": str(t["id"]), "name": str(t.get("n", {}).get(fac, t["id"])), "rule": str(t.get("rule", "")), "score": sc}
	return best


func title_name(id: String, fac: String) -> String:
	var fb: Dictionary = titles_data.get("fallback", {})
	if id == str(fb.get("id", "")):
		return str(fb.get("n", {}).get(fac, id))
	for t in titles_data.get("titles", []):
		if str(t["id"]) == id:
			return str(t.get("n", {}).get(fac, id))
	return id


# ---------------------------------------------------------------- the end of a run

static func flagship_name(run: Dictionary) -> String:
	var fu = run.get("flagUid")
	for s in run.get("fleet", []):
		if s is Dictionary and fu != null and str(s.get("uid", "")) == str(fu):
			return str(s.get("name", ""))
	return ""


const LEGACY_PLAYTIME_CAP_MS := 6.0 * 3600000.0


# Called once per run, at its end screen. Returns the summary row it added to the history.
func record_run_end(run: Dictionary, victory: bool, admiral_name: String = "", abandoned := false, active_mins = null, playtest_all := false) -> Dictionary:
	var L := _live(run)
	if bool(L.get("ended", false)):
		return P["history"][P["history"].size() - 1] if P["history"].size() > 0 else {}
	var fac := str(run.get("fac", ""))
	var adm_id := str(run.get("admiral", ""))
	if victory:
		# the last sector counts for Unbroken too
		if int(L["sector_lost"]) == 0 and int(L["sector_battles"]) > 0:
			award("unbroken", "sector %d" % int(L["sector"]))
	var title := title_for(L, fac)
	var A := _adm(adm_id)
	if not A["titles"].has(title["id"]):
		L["new_title"] = {"n": title["name"], "d": title["rule"]}
	if not abandoned: _add(A, "runs", 1)
	A["best"] = maxi(int(A.get("best", 0)), int(run.get("sector", 1)))
	A["titles"][title["id"]] = int(A["titles"].get(title["id"], 0)) + 1
	A["last_title"] = title["id"]
	var fname := flagship_name(run)
	if fname != "" and not A["flagships"].has(fname):
		A["flagships"].append(fname)
		if A["flagships"].size() > 12:
			A["flagships"] = A["flagships"].slice(A["flagships"].size() - 12)
	var build := _build(run, L, playtest_all)
	if victory and not abandoned:
		_note_seals(fac, adm_id, build)
		_award_feats("run", fac, run_facts(build))
	var T: Dictionary = P["totals"]
	if not abandoned: _add(T, "runs", 1)
	if victory:
		_add(A, "wins", 1)
		_add(T, "wins", 1)
		award("victor")
		var heat = run.get("heat", [])
		if heat is Array and heat.size() > 0:
			award("heat_victor")
		if fac != "" and not P["won_facs"].has(fac):
			P["won_facs"].append(fac)
		if P["won_facs"].size() >= 6 and not P["medals"].has("six_banners"):
			award("six_banners")
	if not abandoned and float(T["runs"]) >= 10 and not P["medals"].has("long_service"):
		award("long_service")
	var mins := 0
	if active_mins is int or active_mins is float:
		mins = maxi(0, int(round(float(active_mins)))) if float(active_mins) >= 0.0 else 0
	elif float(run.get("t0", 0)) > 0:
		var wall_ms := Time.get_unix_time_from_system() * 1000.0 - float(run["t0"])
		if wall_ms > 0.0 and wall_ms <= LEGACY_PLAYTIME_CAP_MS:
			mins = maxi(1, int(round(wall_ms / 60000.0)))
	var row := {"t": int(Time.get_unix_time_from_system()), "admiral": adm_id, "admiral_name": admiral_name, "fac": fac, "victory": victory,
		"abandoned": abandoned, "sector": int(run.get("sector", 1)), "battles": int(L["battles"]), "kills": int(L["kills"]), "lost": int(L["lost"]),
		"title": title["id"], "title_name": title["name"], "flagship": fname, "mins": mins, "build": build}
	P["history"].append(row)
	if P["history"].size() > HISTORY_MAX:
		P["history"] = P["history"].slice(P["history"].size() - HISTORY_MAX)
	L["ended"] = true
	save_profile()
	return row
