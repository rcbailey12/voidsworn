extends RefCounted
# Callers load it as `const SaveRename = preload("res://campaign/save_rename.gd")`: the project keeps no class_name scripts,
# because the global class list lives in the untracked .godot folder.
# R589 (issue 4069, Wave 3 Sub-PR 3.1): saves written before Wave 3 name the Hunter with nem, NEM and nemesis keys. This module
# renames those keys to hunter on load. Rules:
# - Exact keys in named containers only. Never blind recursion, never inside strings. So the portrait ids nem_<fac>_<n>
#   (cap.portrait_id, the Hunter record's portrait), arc flags, the rival's saved memory ids nem:<fac>:<moment> and the
#   telemetry history in META.tel and the save's "tel" block stay exactly as written (telemetry readers accept both names).
# - Key order is kept: a dict is rebuilt in place, so other references to it stay valid and JSON writes keep their order.
# - When both the old and the new key are present the new one is kept and the old one dropped, and `notes` says so.
# - Idempotent: running any step twice changes nothing the second time.
# - Collisions that already exist on main are never touched: reward.rw.hunter, the boon modal's data.hunter, PERKS.hunter,
#   d_hunter. reward.rw is not one of the containers below.
# Every step appends one line per change to `notes`, so callers know whether anything moved (and write a backup once).
# A backup that cannot be written stays pending, and the caller refuses every save to that file until it is written, so the
# original is never rotated away (PR 4072 round 2).
# Where each container came from (checked against all 30 saved campaign runs, the Hunter scenario file and every old-save
# fixture, Dec 17 2026): RUN root, RUN.map.cols[][] nodes, RUN.reward.summary and its cfg, RUN.reward.victory.summary,
# RUN.last_battle_report, RUN.carry.inheritance (the end-of-run debrief), RUN.eventQueue entries and their state.
# META holds no Hunter key. The campaign save's round snapshot ("battle") is refused by its fingerprint anyway.

const HUNTER_RUN := {"nem": "hunter", "nems": "hunters", "nemAssign": "hunterAssign", "nemClock": "hunterClock",
	"nemStrike": "hunterStrike", "nemEscapes": "hunterEscapes"}
const HUNTER_NODE := {"nemEvent": "hunterEvent", "nemCleared": "hunterCleared"}
const HUNTER_REPORT := {"nem": "hunter", "nemExploited": "hunterExploited", "nemFound": "hunterFound", "nemWarn": "hunterWarn",
	"nemFeed": "hunterFeed", "nemesis": "hunter"}
const HUNTER_EFFECT := {"nemIntel": "hunterIntel", "nemClock": "hunterClock"}
const HUNTER_CFG := {"nemesis": "hunter"}
const HUNTER_MEDAL := {"nemesis_slain": "hunter_slain"}
const BACKUP_TAG := ".pre_wave3.json"


# Renames the keys of `d` named in `map`, in place and in order. Returns how many keys moved.
static func rename_keys(d, map: Dictionary, notes: Array, where: String) -> int:
	if not (d is Dictionary): return 0
	var hit := false
	for k in d:
		if map.has(k):
			hit = true
			break
	if not hit: return 0
	var keys: Array = d.keys()
	var vals: Array = d.values()
	var kept := {}
	var moved := 0
	for i in keys.size():
		var k = keys[i]
		var nk = map.get(k, k) if k is String else k
		if nk != k and (d.has(nk) or kept.has(nk)):
			notes.append("%s: hunter key both present, kept %s and dropped %s" % [where, nk, k])
			continue
		if nk != k:
			moved += 1
			notes.append("%s: %s -> %s" % [where, k, nk])
		kept[nk] = vals[i]
	d.clear()
	for k in kept: d[k] = kept[k]
	return moved


# RUN (or SAVED_RUN, or a checkpoint run): the root keys, then every container a save is known to hold them in.
static func hunter_run(r, notes: Array) -> void:
	if not (r is Dictionary): return
	rename_keys(r, HUNTER_RUN, notes, "run")
	var m = r.get("map")
	if m is Dictionary:
		for key in ["cols", "nodes"]:
			var rows = m.get(key)
			if not (rows is Array): continue
			for row in rows:
				if row is Array:
					for n in row: rename_keys(n, HUNTER_NODE, notes, "map node")
				else:
					rename_keys(row, HUNTER_NODE, notes, "map node")
	var rw = r.get("reward")
	if rw is Dictionary:   # never rw["rw"]: its "hunter" bool is the boon-hunter flag, not the Hunter
		var s = rw.get("summary")
		if s is Dictionary:
			rename_keys(s, HUNTER_REPORT, notes, "reward summary")
			rename_keys(s.get("cfg"), HUNTER_CFG, notes, "reward summary cfg")
		var v = rw.get("victory")
		if v is Dictionary: rename_keys(v.get("summary"), HUNTER_REPORT, notes, "reward victory summary")
	rename_keys(r.get("last_battle_report"), HUNTER_REPORT, notes, "last battle report")
	var carry = r.get("carry")
	if carry is Dictionary: rename_keys(carry.get("inheritance"), HUNTER_REPORT, notes, "run end debrief")
	var q = r.get("eventQueue")
	if q is Array:
		for e in q:
			if e is Dictionary:
				rename_keys(e, HUNTER_EFFECT, notes, "queued event")
				rename_keys(e.get("state"), HUNTER_EFFECT, notes, "queued event state")


# META: no container holds a Hunter key today (checked Dec 17 2026); the hook keeps the load order fixed for later passes.
# Telemetry history (META.tel) keeps its old names on purpose: readers accept both (contrib/opus/tools/playlog_report.js).
static func hunter_meta(m, notes: Array) -> void:
	if not (m is Dictionary): return


# A battle cfg (the campaign's pending battle or the reward flow's cfg): only the Hunter settings key.
static func hunter_cfg(cfg, notes: Array) -> void:
	rename_keys(cfg, HUNTER_CFG, notes, "battle cfg")


# An event card on screen (campaign cur_event): each option's results can carry the Hunter intel and clock effects.
static func hunter_event(ev, notes: Array) -> void:
	if not (ev is Dictionary) or not (ev.get("o") is Array): return
	for o in ev["o"]:
		if o is Dictionary: rename_keys(o.get("r"), HUNTER_EFFECT, notes, "event option")


# A page or modal's data as the text playtest stores it (a copy, not a reference to RUN): the report, battle cfg, run copy
# and event card it can hold. Its own top-level keys are never renamed: the boon modal's data.hunter is the boon flag.
static func hunter_view(data, notes: Array) -> void:
	if not (data is Dictionary): return
	rename_keys(data.get("summary"), HUNTER_REPORT, notes, "screen summary")
	hunter_cfg(data.get("cfg"), notes)
	hunter_run(data.get("run"), notes)
	hunter_event(data.get("ev"), notes)


# The career profile (godot/story/career.gd): the medal id, where the profile stores ids (P.medals keys, live.new_medals).
# live.spoken is an anti-repeat memory and is not migrated: the rival's ids keep their nem: prefix by design.
static func hunter_career(p, notes: Array) -> void:
	if not (p is Dictionary): return
	rename_keys(p.get("medals"), HUNTER_MEDAL, notes, "career medals")
	var live = p.get("live")
	if live is Dictionary and live.get("new_medals") is Array:
		var ids: Array = live["new_medals"]
		for i in ids.size():
			if ids[i] is String and HUNTER_MEDAL.has(ids[i]):
				notes.append("career new medal: %s -> %s" % [ids[i], HUNTER_MEDAL[ids[i]]])
				ids[i] = HUNTER_MEDAL[ids[i]]


# user://voidsworn_campaign.json -> user://voidsworn_campaign.pre_wave3.json (keeps the old voidsworn_ prefix).
static func backup_path(save_path: String) -> String:
	return save_path.get_basename() + BACKUP_TAG


# True when a backup is on disk: a file holding at least one byte. An empty file is not a backup, so backup_once replaces it.
static func has_backup(path: String) -> bool:
	if not FileAccess.file_exists(path): return false
	var f := FileAccess.open(path, FileAccess.READ)
	return f != null and f.get_length() > 0


# The staged copy reads back as exactly these bytes: a short or damaged write fails here.
static func staged_matches(path: String, bytes: PackedByteArray) -> bool:
	return FileAccess.file_exists(path) and FileAccess.get_file_as_bytes(path) == bytes


# Writes the original text once. True when the backup is on disk, written now or by an earlier load; one already there is
# never overwritten. The text goes whole to <path>.tmp, is read back byte for byte, then renamed into place, so the backup
# is either the complete original or absent. On any failure (open, short write, rename, a folder in the way) the .tmp is
# removed and the result is false: the caller keeps the text and retries it before its next save (pending_backup_ready).
static func backup_once(path: String, text: String) -> bool:
	if has_backup(path): return true
	if text.is_empty(): return false
	var bytes := text.to_utf8_buffer()
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:   # nothing was created, so nothing is removed (the .tmp path may even be someone's folder)
		push_warning("SaveRename: could not write the pre-Wave-3 backup " + path)
		return false
	var ok := f.store_buffer(bytes)
	f.flush()
	ok = ok and f.get_error() == OK and f.get_length() == bytes.size()
	f.close()
	ok = ok and staged_matches(tmp, bytes)
	if ok and not has_backup(path):
		ok = DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) == OK
	if FileAccess.file_exists(tmp) and DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp)) != OK:
		push_warning("SaveRename: could not remove " + tmp)
	if not ok: push_warning("SaveRename: could not write the pre-Wave-3 backup " + path)
	return ok and has_backup(path)


# A backup a load could not write yet, kept by Campaign and Career as {"save", "bak", "text"} (Campaign adds "src", the file
# to read again if the text came back empty). Call it before every write to `save_path`. True when nothing is pending for
# that path or the retry has just written the backup (the dict is then cleared). False means the caller must write nothing,
# so the original file is still on disk for the next try. A pending backup for another path never holds a save back.
static func pending_backup_ready(pending: Dictionary, save_path: String) -> bool:
	if pending.is_empty() or pending.get("save") != save_path: return true
	var text := str(pending.get("text", ""))
	if text.is_empty() and pending.get("src") is String: text = FileAccess.get_file_as_string(pending["src"])
	if backup_once(str(pending.get("bak", "")), text):
		pending.clear()
		return true
	push_warning("SaveRename: %s was not saved because its pre-Wave-3 backup %s still cannot be written; the original file is kept" % [save_path, str(pending.get("bak", ""))])
	return false
