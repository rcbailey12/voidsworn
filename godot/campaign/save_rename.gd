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
# original is never rotated away (PR 4072 round 2). Pending backups are kept per save file and survive failed reloads, and a
# backup path that cannot be read is never written over (round 3).
# Where each container came from (checked against all 30 saved campaign runs, the Hunter scenario file and every old-save
# fixture, Dec 17 2026): RUN root, RUN.map.cols[][] nodes, RUN.reward.summary and its cfg, RUN.reward.victory.summary,
# RUN.last_battle_report, RUN.carry.inheritance (the end-of-run debrief), RUN.eventQueue entries and their state.
# META holds no Hunter key. The campaign save's round snapshot ("battle") is refused by its fingerprint anyway.
# R590 (issue 4070, Wave 3 Sub-PR 3.2): saves written before Sub-PR 3.2 name factions by their old ids (voidsworn, corsair,
# ithar, deathless, hegemony). faction_meta, faction_run, faction_career and faction_tree rename them to the game ids
# (godot/rules/faction_ids.gd). Unlike the Hunter step this walks the whole container, because a faction id sits in many
# places (fac, map.fac, foes, node fac, the hunters registry keys, captains, event needs and fights, unlocked, heatBest,
# won_facs, arc_rewards, paint_on, telemetry). It renames whole strings only, never inside one: compound ids keep their stem
# (arc_voidsworn_1 flags and seen events, nem_corsair_4 portrait ids, nem:<stem>:<moment> and sit:<cat>:<stem>:<key> spoken
# memory), and so do the format tags, uid and ship codes. Key order and container identity are kept; idempotent.

const HUNTER_RUN := {"nem": "hunter", "nems": "hunters", "nemAssign": "hunterAssign", "nemClock": "hunterClock",
	"nemStrike": "hunterStrike", "nemEscapes": "hunterEscapes"}
const HUNTER_NODE := {"nemEvent": "hunterEvent", "nemCleared": "hunterCleared"}
const HUNTER_REPORT := {"nem": "hunter", "nemExploited": "hunterExploited", "nemFound": "hunterFound", "nemWarn": "hunterWarn",
	"nemFeed": "hunterFeed", "nemesis": "hunter"}
const HUNTER_EFFECT := {"nemIntel": "hunterIntel", "nemClock": "hunterClock"}
const HUNTER_CFG := {"nemesis": "hunter"}
const HUNTER_MEDAL := {"nemesis_slain": "hunter_slain"}
const BACKUP_TAG := ".pre_wave3.json"
const FactionIds = preload("res://rules/faction_ids.gd")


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


# R590 (PR 4080 round 2): keys whose string values are names, never faction ids. The player names the flagship
# (story.gd rename_flagship, the only text the player types), and the game copies a ship's name whole under these keys:
# fleet, reserve and battle unit "name"; fallen, loss, xp and wing perk "ship"; reserve "from"; the reward summary's
# "flagName"; a captured hull's "killedBy"; a wreck credit's "by" (the ship that sank it, kept in RUN.reward.wrecks until
# salvage is settled; the rules' combat events put a unit id, x0<n>, under "by"); the boon modal's "ships" list; combat
# record "ship_name", "attacker_name" and "killer_ship_name"; the career's history "flagship", admiral "flagships", live and
# chronicle "first_lost"; the end screen's "flagship", "prior_flagship", "fallen_name" and "best_captain"; the voice's
# "flagship_name". Captain, admiral, rival and title names ("full_name", "callsign", a defeat summary's "escaped" captains,
# "admiral_name", "you", "rival", "title_name") are display text too. A string under one of them is never renamed or
# counted (checked against every fixture and saved result: none holds a faction id there, Dec 18 2026). PR 4080 round 3
# added "by", "prior_flagship", "callsign", "escaped" and "you" after auditing every key the game copies a name into.
const TEXT_KEYS := {"name": true, "ship": true, "ships": true, "from": true, "flagName": true, "killedBy": true, "by": true,
	"ship_name": true, "attacker_name": true, "killer_ship_name": true, "flagship": true, "flagships": true,
	"flagship_name": true, "prior_flagship": true, "first_lost": true, "fallen_name": true, "best_captain": true,
	"full_name": true, "callsign": true, "escaped": true, "admiral_name": true, "you": true, "rival": true, "title_name": true}


# R590: any container a save holds (META, RUN, SAVED_RUN, a career profile, a text playtest state block). One line per
# container that changed goes to `notes`, so the caller backs the original up once (the same backup_once as R589). Names
# under TEXT_KEYS stay as written and are not counted, so a player-named flagship never triggers a rename or a backup.
static func faction_tree(v, notes: Array, where: String) -> void:
	if v is Dictionary or v is Array: FactionIds.migrate_in_place(v, notes, where, TEXT_KEYS)   # "<where>: N faction ids renamed (...)"


static func faction_meta(m, notes: Array) -> void:
	faction_tree(m, notes, "meta")


static func faction_run(r, notes: Array) -> void:
	faction_tree(r, notes, "run")


static func faction_career(p, notes: Array) -> void:
	faction_tree(p, notes, "career")


# user://voidsworn_campaign.json -> user://voidsworn_campaign.pre_wave3.json (keeps the old voidsworn_ prefix).
static func backup_path(save_path: String) -> String:
	return save_path.get_basename() + BACKUP_TAG


# What sits at a backup path (PR 4072 round 3, Astra 6.3 R2). "present": a file this process can read, holding at least one
# byte: the backup. "missing", or "empty" (a zero-byte file is not a backup): backup_once may publish there. "blocked" (a
# folder, or no path at all) and "unreadable" (a file that exists but will not open for reading, such as one another program
# holds open sharing only delete, on Windows): backup_once never writes there, because the rename would replace a backup
# nobody could check.
static func backup_state(path: String) -> String:
	if path.is_empty() or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)): return "blocked"
	if not FileAccess.file_exists(path): return "missing"
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null: return "unreadable"
	return "empty" if f.get_length() == 0 else "present"


# True when a backup is on disk (backup_state "present").
static func has_backup(path: String) -> bool:
	return backup_state(path) == "present"


# The staged copy reads back as exactly these bytes: a short or damaged write fails here.
static func staged_matches(path: String, bytes: PackedByteArray) -> bool:
	return FileAccess.file_exists(path) and FileAccess.get_file_as_bytes(path) == bytes


# Writes the original text once. True when the backup is on disk, written now or by an earlier load; one already there is
# never overwritten, and neither is a file that cannot be read or a folder (backup_state). The text goes whole to <path>.tmp,
# is read back byte for byte, then renamed into place, so the backup is either the complete original or absent. The state is
# checked again just before the rename, so a backup that appeared or became unreadable meanwhile is not replaced. On any
# failure the .tmp is removed and the result is false: the caller keeps the text and retries it before its next save.
static func backup_once(path: String, text: String) -> bool:
	var state := backup_state(path)
	if state == "present": return true
	if state != "missing" and state != "empty":
		push_warning("SaveRename: the pre-Wave-3 backup %s is %s, so it is not written" % [path, state])
		return false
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
	if ok:
		state = backup_state(path)
		if state == "missing" or state == "empty":
			ok = DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) == OK
		else:
			ok = state == "present"   # written meanwhile: kept. Blocked or unreadable: refused.
	if FileAccess.file_exists(tmp) and DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp)) != OK:
		push_warning("SaveRename: could not remove " + tmp)
	if not ok: push_warning("SaveRename: could not write the pre-Wave-3 backup %s (%s)" % [path, state])
	return ok and has_backup(path)


# Campaign and Career keep the backups a load could not write in one dictionary, one entry per save file (PR 4072 round 3):
# pending_key(save) -> {"save", "bak", "text"} (Campaign adds "src", the file to read again if the text came back empty).
# An entry leaves only when its backup is on disk. A later load of the same file, failed or not, and a load of another file
# never drop or replace it, because the file on disk may by then be a fallback, damaged, or gone.
# The key is the save file's absolute, simplified path (lower case on Windows, whose paths ignore case).
static func pending_key(save_path: String) -> String:
	var p := ProjectSettings.globalize_path(save_path).replace("\\", "/").simplify_path()
	return p.to_lower() if OS.get_name() == "Windows" else p


static func has_pending(pending: Dictionary, save_path: String) -> bool:
	return pending.get(pending_key(save_path)) is Dictionary


# Records a backup a load could not write. An entry already pending for the same file is kept: it holds the older original.
static func keep_pending(pending: Dictionary, save_path: String, entry: Dictionary) -> void:
	var key := pending_key(save_path)
	if not has_pending(pending, save_path): pending[key] = entry


# Tries the pending backup for `save_path` again. True when nothing is pending for that file or the backup is now on disk
# (only then is its entry erased). Entries for other files are never touched.
static func retry_pending(pending: Dictionary, save_path: String) -> bool:
	var key := pending_key(save_path)
	var entry = pending.get(key)
	if not (entry is Dictionary): return true
	var text := str(entry.get("text", ""))
	if text.is_empty() and entry.get("src") is String: text = FileAccess.get_file_as_string(entry["src"])
	if not backup_once(str(entry.get("bak", "")), text): return false
	pending.erase(key)
	return true


# Call it before every write to `save_path`. False means the caller must write nothing, so the original file is still on disk
# for the next try. A pending backup for another file never holds a save back.
static func pending_backup_ready(pending: Dictionary, save_path: String) -> bool:
	if retry_pending(pending, save_path): return true
	push_warning("SaveRename: %s was not saved because its pre-Wave-3 backup %s still cannot be written; the original file is kept" % [save_path, str(pending[pending_key(save_path)].get("bak", ""))])
	return false
