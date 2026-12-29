extends Node
# The story layer (R37 step 1, story stream): admiral lines, the flagship's name, titles earned from how you fight, and the
# career profile with records and medals. README.md in this folder is the contract with the campaign (G3) and the game
# shell and battle (G2).
#
# It watches the campaign object (godot/campaign/campaign.gd) through its `changed` and `battle_requested` signals and never
# calls act(), so campaign parity is untouched. The one thing it writes into the campaign is the flagship's name, and only
# when the player renames it (rename_flagship). Everything else lives in its own file (career.gd).

const Career := preload("res://story/career.gd")
const Voice := preload("res://story/battle_voice.gd")
const RENAME_UI := "res://ui/career/rename_dialog.gd"
const CAREER_UI := "res://ui/career/career_screen.gd"

signal medal_earned(id: String, name: String)   # for a toast; the host or UI may connect it
signal title_earned(row: Dictionary)            # at the end of a run, with the history row (title_name, admiral_name ...)

var C = null                    # the campaign
var career = Career.new()
var V: Dictionary = {}          # voices.json
var SIT: Dictionary = {}        # situations.json
var prompt_rename := false      # do not auto-stack Name your flagship over Sector I Intro (issue 3616; Fleet Manifest keeps Rename flagship)
var _last_B = null              # the last battle B already recorded
var _held_B = null              # the battle B being played
var _awaiting := false          # a campaign battle is being played
var _run_ended_key := ""
var _prompted_key := ""
var _ui_layer: Node = null


var ADM: Dictionary = {}        # admiral id -> {n, fac, doc} (names only, from the campaign tables)
var FAC: Dictionary = {}        # faction id -> {n, glow}
var FACS: Array = []            # the six run factions in order


static var _catalog: Dictionary = _load_catalog() # not GPU: immutable JSON only


static func _freeze(value: Variant) -> void:
	if not (value is Dictionary or value is Array): return
	for child in (value.values() if value is Dictionary else value):
		_freeze(child)
	value.make_read_only()


static func _load_catalog() -> Dictionary:
	var t: Dictionary = Career._json("res://rules/data/tables.json").get("tables", {})
	var data := {"voices": Career._json("res://story/data/voices.json"), "situations": Career._json("res://story/data/situations.json"),
		"admirals": {}, "factions": {}, "heat": t.get("HEAT", {}),
		"order": t.get("RUN_FACTIONS", ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"])}
	for id in t.get("ADMIRALS", {}):
		var a: Dictionary = t["ADMIRALS"][id]
		data.admirals[id] = {"n": str(a.get("n", id)), "fac": str(a.get("fac", "sunward")), "doc": str(a.get("doc", ""))}
	for id in t.get("FACTIONS", {}):
		data.factions[id] = {"n": str(t["FACTIONS"][id].get("n", id)), "glow": str(t["FACTIONS"][id].get("glow", "#d0a64b"))}
	_freeze(data)
	return data


func _init() -> void:
	V = _catalog.voices
	SIT = _catalog.situations
	ADM = _catalog.admirals.duplicate(true) # Career can customize the roster and individual names.
	FAC = _catalog.factions
	FACS = _catalog.order
	career.threat_rows = _catalog.heat.duplicate(true)


# The career screen from anywhere (the title screen has no campaign): Story.open_standalone(parent).
static func open_standalone(parent: Node) -> Node:
	var s = load("res://story/story.gd").new()
	s.name = "Story"
	parent.add_child(s)
	s.career.persist = true
	s.career.load_profile()
	var scr = s.open_career()
	if scr != null and scr.has_signal("closed"):
		scr.closed.connect(s.queue_free)
	return scr


# host: the node the rename prompt and the career screen go under (campaign_host). persist: write the career file
# (false for bot runs and tests).
func attach(campaign, persist := true) -> void:
	C = campaign
	career.persist = persist
	if persist:
		career.load_profile()
		# Player Continue runs before the campaign UI exists. Bots only observe the run.
		C.bind_story_arcs(self)
	if not C.changed.is_connected(_on_changed):
		C.changed.connect(_on_changed)
	if not C.battle_requested.is_connected(_on_battle):
		C.battle_requested.connect(_on_battle)


# The enemy AI level as a battle is set up or continued (campaign_host.gd): the one its rules were set up or restored with, and
# the setting, which battle.gd puts in place for the turns still to come.
func _battle_level() -> String:
	var host := get_parent()
	if host == null or not host.has_method("ai_level"): return ""
	var api = host.get("api_now")
	return Career.both_levels(str(api.R.AI_LEVEL) if api != null and api.R != null else "", str(host.ai_level()))


func _on_battle() -> void:
	_awaiting = true
	if C.RUN is Dictionary and C.B is Dictionary: career.note_fight(C.RUN, C.B, _battle_level())
	if C.B is Dictionary and not is_same(C.B, _last_B):
		_held_B = C.B


func _on_changed() -> void:
	if C == null:
		return
	# a campaign battle: hold on to its B while it is up (the campaign drops its own reference inside finishBattle,
	# before the next screen shows), then record it once finishBattle has marked it finished
	if C.B is Dictionary and not is_same(C.B, _held_B) and not is_same(C.B, _last_B):
		_held_B = C.B
	var B = _held_B
	if B is Dictionary and B.get("finished") == true and not is_same(B, _last_B):
		_last_B = B
		_held_B = null
		_awaiting = false
		var run = C.RUN
		var pd: Dictionary = C.page.get("data", {}) if C.page.get("data") is Dictionary else {}
		if run == null and pd.get("run") is Dictionary:
			run = pd["run"]
		if run is Dictionary:
			career.note_level(run, career.fight_level(run, B))
			career.record_battle(run, B, B["campaignResult"])
	if C.RUN is Dictionary:
		career.note_sector(C.RUN)
	# the run's end screen
	if C.page.get("kind", "") == "end" and C.page.get("data") is Dictionary and C.page["data"].get("run") is Dictionary:
		var run: Dictionary = C.page["data"]["run"]
		var key := Career.run_key(run)
		if key != _run_ended_key:
			_run_ended_key = key
			var outcome: Dictionary = C.page.data
			var active_mins: Variant = (outcome["mins"] if outcome["mins"] != null else -1) if outcome.has("mins") else null
			var row: Dictionary = career.record_run_end(run, bool(outcome.get("victory", false)),
				admiral_name(str(run.get("admiral", ""))), bool(outcome.get("abandoned", false)), active_mins, C.playtestAll())
			if not row.is_empty():
				title_earned.emit(row)
	for id in career.take_new_medals():
		medal_earned.emit(id, medal_name(id))
	# the first sector intro of a run: offer to name the flagship
	if prompt_rename and C.modal_d is Dictionary and C.modal_d.get("kind", "") == "intro" and C.RUN is Dictionary:
		var k := Career.run_key(C.RUN)
		if k != _prompted_key:
			_prompted_key = k
			open_rename.call_deferred()


# ---------------------------------------------------------------- lines for the campaign's text boxes

func admiral_name(id: String) -> String:
	return str(ADM.get(id, {}).get("n", id))


func admiral_fac(id: String) -> String:
	return str(ADM.get(id, {}).get("fac", "sunward"))


func _fill(t: String, run) -> String:
	var flag := ""
	var rival := ""
	if run is Dictionary:
		flag = Career.flagship_name(run)
		var hunter = C.hunterRead(run) if C != null else run.get("hunter")
		if hunter is Dictionary:
			rival = preload("res://story/tokens.gd").full_name(hunter)
	var flag_out := flag if flag != "" else "the flagship"
	var out := t.replace("{flagship}", flag_out).replace("{rival}", rival if rival != "" else "the enemy commander").replace("{enemy}", "the enemy")
	if flag_out.begins_with("The ") or flag_out.begins_with("MDV "):
		out = out.replace("the " + flag_out, flag_out).replace("The " + flag_out, flag_out)
	return out


# The admiral's raw line for a moment (pick, sector, start, boss, hunter, kill_flag, lost, flag_hurt, command, win, loss).
func line(admiral_id: String, moment: String, run = null, seed := 0) -> String:
	var lines: Dictionary = V.get("admirals", {}).get(admiral_id, {})
	var t = Voice.player_pool(lines, run.get("flags") if run is Dictionary else null, moment)
	if t is Array:
		t = t[absi(seed) % t.size()] if t.size() > 0 else null
	return _fill(str(t), run) if t != null else ""


# The same line with its speaker, ready for a text box: Admiral Roderic Vex: "Form the line."
func said(admiral_id: String, moment: String, run = null, seed := 0) -> String:
	var t := line(admiral_id, moment, run, seed)
	return "%s: \"%s\"" % [admiral_name(admiral_id), t] if t != "" else ""


# Issue 4269 (Playtest 7 note 001) & Issue 4388 (note 006): your admiral on this sector as one concise voice beat.
# Speak to the faction holding the gate (situations.json by_enemy), falling back to by_cond only when by_enemy is missing
# (the sector condition already has its own dedicated row above).
func sector_line(run) -> String:
	if not (run is Dictionary):
		return ""
	var fac := str(run.get("fac", ""))
	var map: Dictionary = run["map"] if run.get("map") is Dictionary else {}
	var pick := maxi(0, int(run.get("sector", 1)) - 1)
	var beat := ""
	var pool = Voice.player_pool(SIT.get("by_enemy", {}).get(fac, {}), run.get("flags"), str(map.get("fac", "")))
	if pool is Array and not pool.is_empty():
		beat = _fill(str(pool[pick % pool.size()]), run)
	if beat == "":
		var cond = map.get("cond")
		var on_cond := str(SIT.get("by_cond", {}).get(fac, {}).get(cond, "")) if cond is String else ""
		if on_cond != "":
			beat = _fill(on_cond, run)
	if beat == "":
		return said(str(run.get("admiral", "")), "sector", run, pick)
	return "%s: \"%s\"" % [admiral_name(str(run.get("admiral", ""))), beat]


# One line for the campaign screen the UI is drawing now ("" when none):
#   page "admiral"          the picked admiral's pick line
#   modal "intro"/"sector"  your admiral on the faction holding this gate and on the sector's condition
#   page "end"              your admiral's win or loss line, then the title earned this run
func campaign_line() -> String:
	if C == null:
		return ""
	if C.modal_d is Dictionary and C.modal_d.get("kind", "") in ["intro", "sector"] and C.RUN is Dictionary:
		return sector_line(C.RUN)
	var kind: String = str(C.page.get("kind", ""))
	if kind == "admiral":
		return said(str(C.picked_admiral), "pick")
	if kind == "end" and C.page.get("data") is Dictionary and C.page["data"].get("run") is Dictionary:
		var run: Dictionary = C.page["data"]["run"]
		var end_seed := int(float(run.get("t0", 0))) % 100000
		var s := said(str(run.get("admiral", "")), "win" if bool(C.page["data"].get("victory", false)) else "loss", run, end_seed)
		var t := earned_title_text(run)
		return s + ("\n" + t if t != "" else "")
	return ""


# "Title earned: Admiral Roderic Vex the Breacher (4 or more rams in the run)."
func earned_title_text(run: Dictionary) -> String:
	var h: Array = career.P.get("history", [])
	if h.is_empty():
		return ""
	var row: Dictionary = h[h.size() - 1]
	if str(row.get("admiral", "")) != str(run.get("admiral", "")):
		return ""
	var rule := ""
	for t in career.titles_data.get("titles", []):
		if str(t["id"]) == str(row.get("title", "")):
			rule = str(t.get("rule", ""))
	var base_name := admiral_name(str(row["admiral"]))
	var tname := str(row.get("title_name", ""))
	var sep := ", " if (base_name.contains(", ") or base_name.contains(" the ") or base_name.contains(" of ")) else " "
	return "Title earned: %s%s%s%s" % [base_name, sep, tname, (" (" + rule.trim_suffix(".") + ").") if rule != "" else "."]


# The admiral's name with their latest earned title, for the map sidebar or the admiral card ("" title when none yet).
func titled_name(admiral_id: String) -> String:
	var a: Dictionary = career.P.get("admirals", {}).get(admiral_id, {})
	var t := str(a.get("last_title", ""))
	var at: String = career.arc_title(admiral_fac(admiral_id), admiral_id)
	var base := admiral_name(admiral_id)
	var out := base
	if t != "":
		var sep := ", " if (base.contains(", ") or base.contains(" the ") or base.contains(" of ")) else " "
		out += sep + career.title_name(t, admiral_fac(admiral_id))
	if at != "":
		out += ", " + at
	return out


func medal_name(id: String) -> String:
	for m in career.all_medals():
		if str(m["id"]) == id:
			return str(m["n"])
	return id


func distinctions(run: Dictionary) -> Array:
	var live: Dictionary = career.P["live"]
	var lines := []
	if live.get("key") != Career.run_key(run): return lines
	if live.get("new_title") is Dictionary and live.new_title.has_all(["n", "d"]):
		lines.append("Title: %s. %s" % [live.new_title.n, live.new_title.d])
	if live.get("arc_title", "") != "":
		lines.append("Title: %s. Completed the faction story." % live.arc_title)
	for medal in career.all_medals():
		if live.get("new_medals", []).has(medal["id"]):
			lines.append("Medal: %s. %s" % [medal.n, medal.d])
	return lines


# ---------------------------------------------------------------- arc rewards (cosmetic; the unlock's rules are stream B's)

# The flagship paint scheme to draw for a faction (default: the current run's), or {} for the faction's normal colours.
# {id, n, hull, trim, glow, pattern}, colours as hex. For the ship renderer (G2, G4 look, A4 ships): tint the player's
# flagship with it when not empty.
func flagship_paint(fac: String = "") -> Dictionary:
	if fac == "" and C != null and C.RUN is Dictionary:
		fac = str(C.RUN.get("fac", ""))
	return career.flagship_paint(fac)


func set_paint(fac: String, on: bool) -> void:
	career.set_paint(fac, on)


func arc_unlocks() -> Array:
	return career.arc_unlocks()


# ---------------------------------------------------------------- arc beats (plumbing; arc files arrive after approval)

const ArcScript := preload("res://story/arc.gd")


# Everything a card's tokens and conditions read, from the campaign run and the career profile.
func arc_context(run = null) -> Dictionary:
	if run == null and C != null:
		run = C.RUN
	if not (run is Dictionary):
		return {}
	var fac := str(run.get("fac", ""))
	var L: Dictionary = career.P.get("live", {}) if str(career.P.get("live", {}).get("key", "")) == career.run_key(run) else {}
	var best := ""
	var bx := -1.0
	for s in run.get("fleet", []):
		if s is Dictionary and s.get("cap") is Dictionary and float(s["cap"].get("xp", 0)) > bx:
			bx = float(s["cap"].get("xp", 0))
			best = str(s["cap"].get("full_name", ""))
	var first_lost := str(L.get("first_lost", ""))
	if first_lost == "" and run.get("fallen") is Array and run["fallen"].size() > 0:
		first_lost = str(run["fallen"][0].get("ship", ""))
	var fallen := ""
	if C != null and C.META is Dictionary and C.META.get("fallen") is Array:
		var cur: Array = run.get("fallen", []) if run.get("fallen") is Array else []
		for i in range(C.META["fallen"].size() - 1, -1, -1):
			var f = C.META["fallen"][i]
			if not (f is Dictionary) or cur.has(f): continue
			var cap: Dictionary = f["cap"] if f.get("cap") is Dictionary else {}
			if str(cap.get("fac", f.get("fac", ""))) == fac:
				fallen = str(cap.get("full_name", f.get("name", "")))
				break
	var last: Dictionary = career.last_run_of(fac)
	return {"hunter": C.hunterRead(run) if C != null else run.get("hunter"), "flags": run.get("flags", {}) if run.get("flags") is Dictionary else {}, "seed": int(float(run.get("t0", 0))) % 100000,
		"first_lost": first_lost, "best_captain": best, "fallen_name": fallen, "flagship": Career.flagship_name(run), "you": admiral_name(str(run.get("admiral", ""))),
		"prior_flagship": str(last.get("flagship", "")) if not bool(last.get("victory", true)) else "",
		"prior_loss": not last.is_empty() and not bool(last.get("victory", false)), "prior_win": bool(last.get("victory", false)),
		"seen": career.P.get("arc_seen", {}), "arcs_finished": career.arcs_finished(fac)}


# The arc card for a beat (1, 2 or 3) of the current run's faction, as an event-shaped dictionary, or {} when that
# faction's arc file does not exist yet.
func arc_beat(beat_no: int) -> Dictionary:
	if C == null or not (C.RUN is Dictionary):
		return {}
	if beat_no == 3:
		return C.beat3Card()
	var a = ArcScript.new()
	if not a.load_arc(str(C.RUN.get("fac", ""))):
		return {}
	var ctx := arc_context()
	var pending = C.RUN.get("pendingArc")
	if pending is Dictionary and pending.get("beat") == beat_no: ctx["variant"] = pending.get("variant", "")
	return a.render(beat_no, ctx)


# Record a choice on an arc card (after the campaign applied its outcome): the variant counts as seen and the choice
# is kept for the Chronicle.
func arc_chose(ev: Dictionary, key: String) -> void:
	if C == null or not (C.RUN is Dictionary) or not bool(ev.get("arc", false)):
		return
	var id := str(ev.get("id", ""))
	career.note_arc_choice(C.RUN, id, int(ev.get("beat", int(id.substr(id.length() - 2, 1)) if id.length() >= 2 else 0)), key, str(ev.get("labels", {}).get(key, key)))


# Called when a faction arc's beat 3 is decided (step 3 wiring). Emits medal_earned for the arc medal.
func arc_end(won: bool, choices: Dictionary = {}) -> Dictionary:
	if C == null or not (C.RUN is Dictionary):
		return {}
	var run: Dictionary = C.RUN
	var hunter = C.hunterRead(run)
	var rival: String = preload("res://story/tokens.gd").full_name(hunter)
	if choices.is_empty() and str(career.P.get("live", {}).get("key", "")) == career.run_key(run):
		choices = career.P["live"].get("arc_choices", {}).duplicate()
	var rfac := str(FAC.get(str(hunter.get("fac", "")), {}).get("n", "")) if hunter is Dictionary else ""
	var run_id: String = C._run_identity(run) if C != null and C.has_method("_run_identity") else Career.run_key(run)
	var row: Dictionary = career.record_arc_end(str(run.get("fac", "")), str(run.get("admiral", "")), rival, choices, won, rfac, run_id)
	for id in career.take_new_medals():
		medal_earned.emit(id, medal_name(id))
	return row


# A fresh battle voice for the battle scene (see battle_voice.gd).
func battle_voice():
	return Voice.new()


# ---------------------------------------------------------------- the flagship's name

static func clean_name(s: String) -> String:
	var out := ""
	for ch in s.strip_edges():
		if ch in "[]{}<>\\\"" or ch.unicode_at(0) < 32 or ch == "\u2014" or ch == "\u2013":
			continue
		out += ch
	return out.substr(0, 28).strip_edges()


# Renames the run's flagship. Writes ship.name in the campaign run (a plain field every screen and the battle already
# show), then saves the run. Returns the name used, or "" when nothing changed.
func rename_flagship(new_name: String) -> String:
	if C == null or not (C.RUN is Dictionary):
		return ""
	var n := clean_name(new_name)
	if n == "":
		return ""
	var f = C.flagshipOf()
	if not (f is Dictionary):
		return ""
	f["name"] = n
	C.saveRun()
	C.persist_save()
	C.changed.emit()
	return n


func flagship_name() -> String:
	if C == null or not (C.RUN is Dictionary):
		return ""
	return Career.flagship_name(C.RUN)


# ---------------------------------------------------------------- screens (godot/ui/career/)

func _layer() -> Node:
	if _ui_layer == null or not is_instance_valid(_ui_layer):
		_ui_layer = CanvasLayer.new()
		_ui_layer.layer = 40
		add_child(_ui_layer)
	return _ui_layer


func open_rename() -> void:
	if not is_inside_tree() or not ResourceLoader.exists(RENAME_UI) or flagship_name() == "":
		return
	var d = load(RENAME_UI).new()
	_layer().add_child(d)
	d.open(self)


var _career: WeakRef = null


func open_career() -> Node:
	if not is_inside_tree() or not ResourceLoader.exists(CAREER_UI):
		return null
	# issue 1559 item 14: one Career at a time; a second open (a tab or key behind it) gets the open one
	var cur = _career.get_ref() if _career != null else null
	if cur != null and is_instance_valid(cur) and not cur.is_queued_for_deletion():
		return cur
	var s = load(CAREER_UI).new()
	_layer().add_child(s)
	s.open(self)
	_career = weakref(s)
	return s
