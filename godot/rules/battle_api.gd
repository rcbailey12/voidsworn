# The battle rules API for the game side (scenes, render, UI). See API.md for the contract.
# The renderer never writes rules state: it sends commands here, reads view(), and plays take_events().
# The turn flow is a port of the game's ui3d.js (guard, act, endActivation, aiStep, nextRound), alternating activations.
extends RefCounted
# The JS port keeps JS shapes (untyped Dictionaries, JS-style numbers), so the untyped-code warnings are silenced for this file only.
# Of the six classes the project leaves on, three stay ON here and give 0 warnings (Oct 26, checked by turning them into errors):
# integer_division and narrowing_conversion (the JS-port number traps) and unsafe_property_access. The other three are silenced
# because they are the JS shapes themselves (65 call arguments, 449 method calls, 16 discarded results at Oct 26): unsafe_call_argument
# (Variant into a typed float), unsafe_method_access (calls on untyped values) and return_value_discarded (JS ignores results the same way).
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "shadowed_variable", "shadowed_variable_base_class", "shadowed_global_identifier", "unused_variable", "unused_parameter", "confusable_local_declaration", "confusable_local_usage", "return_value_discarded", "incompatible_ternary")
const JSM = preload("res://rules/jsm.gd")
const RulesScript = preload("res://rules/rules.gd")
const TableCache = RulesScript.TableCache
const TABLES_PATH := RulesScript.TABLES_PATH
const Snap = preload("res://rules/battle_snapshot.gd")
const TERRAIN_WORDS = preload("res://rules/terrain_words.gd")   # issue 2464 (RC10): the one terrain words lookup

var R                       # the rules (rules.gd); read-only for the game side, use view()
var phase := "none"         # "deployment" | "player" | "enemy" | "over" | "none" | "halted" (hard stop, see below)
var interactive_deployment := false  # only the human battle entry points opt in
var structured_events := false       # Wave 1.2 consumers opt in to receive structured combat events inline from take_events()
var _pending_start: Dictionary = {}
var _queue: Array = []      # enemy units still to act in the current enemy step
var _mutex := Mutex.new()    # recursive: every public call below holds it (see "Threads" in API.md)
var _hexes: Array = []       # every playable hex {q, r} of this battle's board (fixed at setup; view().hexes, read-only)
var _alt := true              # alternating activations (the game's default) or Classic mode (whole turns)
var _c_order: Array = []; var _c_i := 0; var _c_g := 0; var _c_done: Array = []   # Classic mode: the enemy turn in progress (battle.js aiTurn)

# ---------------- setup ----------------
# ---------------- threads, errors and the hard stop ----------------
# Every public function is a thin wrapper: lock, run the body (_i_<name>), check, unlock. So step() or threat_map() may run on a
# worker thread while the scene calls view(), ui_info() or anything else: the other caller waits for the lock instead of reading
# half-changed state. A runtime error inside the rules returns from the failing function with a default value and execution goes
# on (GDScript has no exceptions), so the wrapper always reaches its unlock; the error itself is caught by a Logger that counts
# script errors raised in res://rules/ during the call. Release builds can omit VM diagnostics, so the outermost mutation
# also checks the resulting battle while it still holds the lock.
# Hard stop (on by default in every build): an impossible battle state, a rules script error or a NOT PORTED rule
# (rules.gd np() or an unported maths branch in jsm.gd) during any call halts the battle: phase becomes "halted", view().halt says
# why, an event {t: "halt", why} is emitted, and every command and step() does nothing until the next new_battle. With hard_stop
# off the error is still logged and counted, and play goes on.
# Issue 2161 follow-up: on in release builds too. Playing on after a rules error ran the battle on half-changed state with
# nothing on screen; halting shows the player the battle scene's "Battle stopped" menu and its safe exit instead.
var hard_stop := true
var load_error := ""          # why load_rules failed ("" when the tables loaded); every new battle halts on it
var halted := ""              # why the battle was halted ("" while it runs)
var version := 0              # bumped after every call that can change the battle; caches below are per version
var _depth := 0
var _err0 := 0
var _ui_cache := {}; var _ui_ver := -1
var _threat_cache := {}; var _threat_ver := -1

# The objective may be lost while the fleet still escapes. Keep the raw rules result for playback and parity.
static func settled_result(raw: String, battle: Dictionary) -> String:
	if raw == "loss" and RulesScript.jt(battle.get("withdraw")) and RulesScript.count_player_survivors(battle["units"]) > 0:
		return "retreat"
	return raw

static func hunter_entry(table: Dictionary, key, fac) -> Variant:
	return RulesScript.hunter_entry(table, key, fac)

static func hunter_entry_name(table: Dictionary, key, fac) -> String:
	return RulesScript.hunter_entry_name(table, key, fac)

func battle_result() -> String:
	_mutex.lock()
	var raw := str(R.B.get("over"))
	var outcome := settled_result(raw, R.B) if RulesScript.jt(R.B.get("campaign")) else raw
	_mutex.unlock()
	return outcome

func is_boss_battle() -> bool:
	_mutex.lock()
	var boss_battle: bool = R != null and R.B is Dictionary and R.B.get("cfg") is Dictionary and RulesScript.is_boss_battle(R.B["cfg"])
	_mutex.unlock()
	return boss_battle

class RulesErrors extends Logger:
	var n := 0
	var first := ""
	var mutex := Mutex.new()
	func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING: return
		var mine := file.begins_with("res://rules/")
		if not mine:
			for bt in script_backtraces:
				if bt is ScriptBacktrace and bt.get_frame_count() > 0 and String(bt.get_frame_file(0)).begins_with("res://rules/"): mine = true
		if not mine: return
		mutex.lock()
		n += 1
		if first == "": first = "%s (%s:%d %s)" % [rationale if rationale != "" else code, file.get_file(), line, function]
		mutex.unlock()
	func count() -> int:
		mutex.lock(); var c := n; mutex.unlock(); return c
	func first_msg() -> String:
		mutex.lock(); var f := first; first = ""; mutex.unlock(); return f
static var _errlog: RulesErrors = null
static var _errlog_mutex := Mutex.new()
static func _errors() -> RulesErrors:
	_errlog_mutex.lock()
	if _errlog == null:
		_errlog = RulesErrors.new(); OS.add_logger(_errlog)
	_errlog_mutex.unlock()
	return _errlog
func _enter() -> void:
	_mutex.lock()
	_depth += 1
	if _depth == 1:
		_err0 = _errors().count(); _errors().first_msg()   # forget an older error's text
# Return the result under the lock so restore_round can report a failed handoff to the host.
func _leave(changes: bool) -> String:
	if _depth == 1:
		if changes: version += 1
		if halted == "" and R != null:
			var why := ""
			if _errors().count() > _err0: why = "rules script error: " + _errors().first_msg()
			elif R.not_ported != "": why = "NOT PORTED: " + R.not_ported
			elif changes and hard_stop: why = _battle_fault()
			if why != "" and hard_stop: _halt(why)
	var fault := halted
	_depth -= 1
	_mutex.unlock()
	return fault

const _SHIP_NUMBERS := ["hp", "maxHp", "shp", "shMax", "q", "r", "facing", "turnsLeft"]
static func _finite_number(value: Variant) -> bool:
	# A release VM can leave null behind without logging the failed operation.
	return value is int or (value is float and is_finite(value))

# Check survivors through the final blow, before campaign settlement. Deployment,
# overkill, off-board positions and overshields all have legitimate uses.
func _battle_fault() -> String:
	if R.B == null or phase not in ["player", "enemy", "over"]: return ""
	if not R.B is Dictionary or not R.B.get("units") is Array: return "invalid battle roster"
	var battle: Dictionary = R.B
	var turn = battle.get("round")
	if not _finite_number(turn) or turn < 1 or turn != floor(turn):
		return "invalid battle round"
	if battle.get("side") not in ["player", "enemy"]: return "invalid battle side"
	for u in battle["units"]:
		if not u is Dictionary: return "invalid battle unit"
		if R.jt(u.get("dead")) or R.jt(u.get("treeOff")) or R.jt(u.get("fled")) or R.jt(u.get("isSq")): continue
		for key in _SHIP_NUMBERS:
			var value = u.get(key)
			if not _finite_number(value) or (key == "maxHp" and value < 0):
				return "invalid %s on ship %s" % [key, u.get("id")]
		# sh holds the four facing values derived from the shield pool (shp).
		var shields = u.get("sh")
		if not shields is Array or shields.size() != 4: return "invalid sh on ship %s" % u.get("id")
		for shield in shields:
			if not _finite_number(shield): return "invalid sh on ship %s" % u.get("id")
	return ""

func _halt(why: String) -> void:
	halted = why; phase = "halted"; _queue.clear(); version += 1
	# _player_handoff may already have packed this turn. Leave the last checkpoint on disk untouched.
	round_snap = PackedByteArray(); round_snap_size = 0; round_snap_round = 0
	if R != null: R.emit({"t": "halt", "why": why})
	printerr("BATTLE HALTED (hard stop): ", why)

func load_rules(tables_path: String = TABLES_PATH, cache: TableCache = null) -> String:
	_enter(); halted = ""
	if R != null: R.not_ported = ""   # a new battle starts clean
	var r = _i_load_rules(tables_path, cache); load_error = r; _leave(true); return r
func _i_load_rules(tables_path: String = TABLES_PATH, cache: TableCache = null) -> String:
	R = RulesScript.new()
	return R.load_tables(tables_path, cache)

# A battle from a test scenario (rules/test/scenarios.json) or a scenario dictionary with the same fields.
func new_battle_scenario(sc, seed_override: int = -1) -> void:
	_enter(); halted = ""
	if R != null: R.not_ported = ""   # a new battle starts clean
	if load_error != "": _halt("rules tables are broken: " + load_error); _leave(true); return
	_i_new_battle_scenario(sc, seed_override); _leave(true)
func _i_new_battle_scenario(sc, seed_override: int = -1) -> void:
	var S = sc
	if sc is String:
		S = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))[sc]
	var seed := int(S.seed) if seed_override < 0 else seed_override
	R.UID = 1; R.rng.rnd_seed(seed)
	R.AI_LEVEL = S.get("ai") if S.get("ai") != null else "veteran"
	var boons := []
	for x in S.get("boons", []): boons.append(x.duplicate())
	var run := {"admiral": S.admiral, "fac": S.get("fac_player") if S.get("fac_player") != null else "sunward", "credits": 0, "cpCap": 40, "sector": int(S.sector), "relics": S.get("relics", []).duplicate(), "inventory": [], "fleet": [], "boons": boons, "patrons": [], "stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}, "fallen": []}
	if S.has("encounterCurve"): run["encounterCurve"] = S["encounterCurve"]
	if R.jt(S.get("aspect")): run["aspect"] = S.aspect
	if S.get("heat") != null: run["heat"] = S.heat.duplicate()
	if S.get("lineage") != null: run["lineage"] = S.lineage.duplicate(true)   # issue #305: the run snapshot of the flown admiral's tree
	if S.get("cmdOverride") != null: run["cmdOverride"] = S.cmdOverride.duplicate(true)   # issue 1651: a Command swapped in by Mastery III (its own rider follows it)
	R.RUN = run
	for t in S.fleet: run["fleet"].append(R.newShip(t, R.jt(S.get("vet"))))
	if S.get("mods") is Array:   # issue 1653: refits per fleet ship, in fleet order
		for i in range(min(S.mods.size(), run["fleet"].size())): run["fleet"][i]["mods"] = S.mods[i].duplicate()
	run["flagUid"] = run["fleet"][0]["uid"]
	var cfg := {"kind": S.kind, "fac": S.fac, "col": 3 if S.get("col") == null else S.col, "seed": seed, "obj": S.obj, "shape": S.shape, "map": S.map, "dep": S.dep}
	if R.jt(S.get("arch")): cfg["arch"] = S.arch
	if R.jt(S.get("mod")): cfg["mod"] = S.mod
	if S.get("hunter") != null: cfg["hunter"] = S.hunter.duplicate(true)
	if R.jt(S.get("verb")): cfg["verb"] = S.verb
	if R.jt(S.get("noStar")): cfg["noStar"] = true   # R1: campaign sector 1 never fields the dead star
	for key in ["teachingGate", "teachingBattle", "edgeFeature", "arena", "storyMods", "finale", "fightGrade"]:
		if S.has(key): cfg[key] = S[key]
	if S.get("treeChoices") != null: cfg["treeChoices"] = S.treeChoices.duplicate(true)   # issue #305: H1 answers for a fixture
	if S.get("cmdRound") != null: cfg["cmdRound"] = S.cmdRound   # issue #305: pin the round the fixture uses the Command
	for key in ["treeMay", "treeRoles", "treeRoleChange"]:   # issue 529: prompt answers for a fixture
		if S.get(key) != null: cfg[key] = S[key].duplicate(true)
	if R.jt(S.get("cmdAfterMove")): cfg["cmdAfterMove"] = true   # issue 529: the Command after the first move of its round
	if S.get("alt") != null: cfg["alt"] = S.alt   # passed through untouched, so new_battle's type-safe cfg.alt!==false is what decides (s41: a Dictionary)
	if R.jt(S.get("campaign")):
		cfg["campaign"] = true; cfg["event_force"] = S.get("event_force"); cfg["event_war"] = S.get("event_war")
	if S.get("enemies") != null:
		var en := []
		for tpl in S.enemies: en.append({"tpl": tpl})
		cfg["enemies"] = en
	new_battle(run, cfg)
	R.UNDO_ON = S.get("undo") == true   # Quick Battle and Undo fixtures opt in without changing other scenarios.

# The config is the one input the rules take from outside (G3's campaign, G2's scenes, saves). The rules compare these fields with
# string literals, and GDScript stops the call on a cross-type ==, so a wrong type is reported here and dropped (treated as unset,
# as JS would treat an unknown value) instead of stopping a battle halfway through its setup. StringName becomes String.
const CFG_STRINGS := ["kind", "fac", "obj", "shape", "map", "dep", "arch", "mod", "verb", "event_force", "biome", "approach", "arena", "fightGrade"]
var cfg_errors: Array = []   # what _clean_cfg dropped in the last new_battle (also pushed as engine errors)
func _clean_cfg(cfg: Dictionary) -> Dictionary:
	cfg_errors = []
	var c := cfg.duplicate()
	for k in CFG_STRINGS:
		if not c.has(k) or c[k] == null: continue
		if c[k] is StringName: c[k] = String(c[k])
		elif not (c[k] is String):
			cfg_errors.append("battle config %s must be a String or null, got %s (%s): dropped" % [k, type_string(typeof(c[k])), str(c[k]).left(60)])
			c.erase(k)
	for k in ["seed", "col", "budgetMult"]:
		if c.has(k) and c[k] != null and not (c[k] is int or c[k] is float):
			cfg_errors.append("battle config %s must be a number, got %s: dropped" % [k, type_string(typeof(c[k]))]); c.erase(k)
	for k in ["enemies"]:
		if c.has(k) and c[k] != null and not (c[k] is Array):
			cfg_errors.append("battle config %s must be an Array, got %s: dropped" % [k, type_string(typeof(c[k]))]); c.erase(k)
	for k in ["hunter"]:
		if c.has(k) and c[k] != null and not (c[k] is Dictionary):
			cfg_errors.append("battle config %s must be a Dictionary, got %s: dropped" % [k, type_string(typeof(c[k]))]); c.erase(k)
	if not (c.get("fac") is String and R.FACTIONS.has(c["fac"])):
		cfg_errors.append("battle config fac must name a faction, got %s: the battle cannot be set up" % str(c.get("fac")))
	elif c.get("enemies") == null and c.get("col") == null:
		cfg_errors.append("battle config col (map column) missing for a generated fleet: using 3"); c["col"] = 3
	for e in cfg_errors: push_error(e)
	return c

# A battle from a campaign run (the RUN dictionary: admiral, fac, sector, fleet of ships, relics, boons, ...) and a battle config
# (kind, fac, col, seed, obj, shape, map, dep, arch, mod; enemies optional: without it the enemy fleet is generated).
# The enemy AI level, "standard" or "veteran" (anything else is Veteran). Set it before new_battle: the enemy fleet is rolled
# there at this level (battle.js genEnemyFleet reads AI_LEVEL), issue 1336.
func set_ai_level(level: String) -> void:
	_enter()
	R.AI_LEVEL = level if level in ["standard", "veteran"] else "veteran"
	_leave(false)
func new_battle(run: Dictionary, cfg: Dictionary) -> void:
	_enter(); halted = ""
	if R != null: R.not_ported = ""   # a new battle starts clean
	if load_error != "": _halt("rules tables are broken: " + load_error); _leave(true); return
	_i_new_battle(run, cfg); _leave(true)
func _i_new_battle(run: Dictionary, cfg: Dictionary) -> void:
	cfg = _clean_cfg(cfg)
	if not (cfg.get("fac") is String and R.FACTIONS.has(cfg["fac"])):
		R.events.clear(); R.structured_events_q.clear(); R._volleyExtraQ.clear(); _queue.clear(); _halt(cfg_errors[-1]); return
	R.RUN = run; R.events.clear(); R.structured_events_q.clear(); R._volleyExtraQ.clear(); _queue.clear()
	R.UNDO_ON = true; R.UNDO = null   # issue 1450: the game can take a move back (a scenario sets its own, below)
	var start := {"campaign": R.jt(cfg.get("campaign")), "force": cfg.get("event_force"), "war": R.jt(cfg.get("event_war"))}
	_alt = not R.js_false(cfg.get("alt"))   # JS cfg.alt!==false (type-safe: any other value, even a Dictionary, means alternating)
	cfg = cfg.duplicate(); cfg.erase("campaign"); cfg.erase("event_force"); cfg.erase("event_war"); cfg.erase("alt")
	R.startBattle(cfg, interactive_deployment)
	if R.B == null:
		_halt(R.not_ported)
		return
	_hexes = []
	for h in R.boardHexes(): _hexes.append({"q": int(h.q), "r": int(h.r)})
	_pending_start = {}
	if R.B.has("skillTarget"):
		_pending_start = start
		phase = "deployment"
		if start["campaign"]: R.B["campaign"] = true  # the campaign host reads this before showing the battle
		round_snap = PackedByteArray()
		round_snap_round = 0
		round_snap_error = ""
	else:
		_finish_setup(start)

func _finish_setup(start: Dictionary) -> void:
	if start["campaign"]: # campaign3d.js battleScreen: a campaign battle may roll a mid-battle event
		var cfg: Dictionary = R.B["cfg"]
		var force = start["force"]
		R.B["campaign"] = true
		if start["war"]: force = ("reinf_enemy" if R.rnd() < 0.6 else "reinf_ally") if not RulesScript.is_boss_battle(cfg) else null   # a sector at war: drawn after setup, as the browser does
		R.B["event"] = R.rollBattleEvent(cfg, force)
	R.hook("start")
	_prep()

# An empty ID skips the deployment skill. The first accepted pick only records a target.
func pick_skill_target(id: String) -> bool:
	_enter()
	var accepted: bool = halted == "" and phase == "deployment" and R.pickSkillTarget(id)
	return _resolve_skill_pick(accepted)

func pick_skill_hex(q: int, r: int) -> bool:
	_enter()
	var accepted: bool = halted == "" and phase == "deployment" and R.pickSkillHex(q, r)
	return _resolve_skill_pick(accepted)

func _resolve_skill_pick(accepted: bool) -> bool:
	if accepted and not R.B.has("skillTarget"):
		_finish_setup(_pending_start)
		_pending_start = {}
	_leave(accepted)
	return accepted

func _prep() -> void: # ui3d.js prepBattle
	var B = R.B
	B["alt"] = _alt
	for x in B["units"]: x["activated"] = false
	if _alt:
		R.startSideTurn("enemy"); R.flush_deferred()
	B["busy"] = true; R.swarmPhase("player"); R.flush_deferred(); B["busy"] = false
	R.emit({"t": "round", "round": int(B["round"])})
	_player_handoff()

# ---------------- reading state ----------------
func unit(id: String) -> Variant:
	_enter()
	var r = _i_unit(id); _leave(false); return r
func _i_unit(id: String) -> Variant:
	for u in R.B["units"]:
		if u["id"] == id: return u
	return null

# A plain copy for drawing. Safe to keep; never changes behind your back.
func view() -> Dictionary:
	_enter()
	var r = _i_view(); _leave(false); return r

# Kept out of view() so drawing the HUD does not copy the hit history on every call.
func combat_report() -> Dictionary:
	_enter()
	var out := {}
	if R != null and R.B != null:
		var battle: Dictionary = R.B
		out = {"combat_events": battle.get("combat_events", []).duplicate(true),
			"ship_rollups": R.CombatRecords.rollups(battle),
			"lost_ship_records": battle.get("lost_ship_records", []).duplicate(true)}
	_leave(false)
	return out

func _i_view() -> Dictionary:
	# Recovery can request a view even when the roster or round itself is broken.
	if halted != "":
		return {"phase": phase, "halt": halted, "round": 0, "side": "", "over": null, "units": [],
			"ask": null, "skill_target": {}, "terrain": {}, "map": {}, "obj": null, "focus": null,
			"arena": "", "cut": [], "hexes": [], "zones": {}, "enemy_cp": 0, "enemy_start_cp": 0,
			"no_rout": false, "endCause": "", "locked_blast": {}}
	var B = R.B; var us := []
	for u in B["units"]:
		if R.jt(u.get("treeOff")): continue   # issue #305: a reserve held off the field is not drawn or listed until it arrives
		var ws := []
		for i in range(u["weapons"].size()):
			var w = u["weapons"][i]
			ws.append({"i": i, "id": w["id"], "name": w.get("n"), "kind": w["k"], "arc": w["arc"], "range": w["r"], "ready": not R.unitDisarmed(u) and not R.braceBlocksFire(u) and R.weaponReady(w), "cd": w.get("cdLeft"), "off": w.get("off")})   # get(): B-20 refits lack them
		us.append({"id": u["id"], "side": u["side"], "tpl": u["tpl"], "name": u["name"], "cls": u.get("cls"), "fac": u["fac"], "size": u["size"], "squadron": R.jt(u.get("isSq")),
			"captain": u["ship"]["cap"].duplicate(true) if u.get("ship") is Dictionary else null,
			"wing_parent": str(u["parent"]) if u.get("parent") != null else "",
			"wing_target": str(u["wingOrder"]["id"]) if u.get("wingOrder") is Dictionary else "",
			"q": int(u["q"]), "r": int(u["r"]), "facing": int(u["facing"]), "hp": u["hp"], "maxHp": u["maxHp"], "sh": u["sh"].duplicate(), "shMax": u["shMax"], "shp": u.get("shp"),
			"two_hex": R.hx2(u), "foot": R.footOf(u).map(func(h): return {"q": int(h.q), "r": int(h.r)}),   # R497: the hexes this ship covers (pivot first, then bow)
			"cov": u["cov"].duplicate() if u.get("cov") is Array else null,   # issue 1446: shield coverage for the HUD and the bubble
			"regenLock": R.jt(u.get("regenLock")), "st": {"acid": R.z0(u["st"].get("acid"))},
			"sec": u.get("sec").duplicate(true) if u.get("sec") != null else null, "dead": R.jt(u.get("dead")), "fled": R.jt(u.get("fled")),
			"activated": R.jt(u.get("activated")), "active": B.get("activeUnit") != null and is_same(B["activeUnit"], u), "braced": R.jt(u.get("braced")), "fold": R.jt(u.get("fold")), "brace_blocks_fire": R.braceBlocksFire(u), "mp": u["mp"], "turnsLeft": u["turnsLeft"],
			"ab": u.get("ab"), "abCd": u["abCd"], "abReady": R.canAbility(u) if not R.jt(u.get("dead")) else false, "burning": R.z0(u["st"].get("fire")) > 0,
			"fire": R.z0(u["st"].get("fire")), "fireDmg": u["st"]["fireDmg"] if R.jt(u["st"].get("fireDmg")) else 6,
			"engHit": R.z0(u["st"].get("engine")) > 0, "shieldOff": R.z0(u["st"].get("shieldOff")) > 0, "flagship": R.jt(u.get("flagship")) or R.jt(u.get("pflag")) or R.jt(u.get("boss")), "weapons": ws,
			"role": R.treeRole(u), "canRole": R.treeCanChangeRole(u), "moveLeft": R.postFireMp(u), "fired": R.jt(u.get("postFire")), "stance": (u.get("stance") if R.jt(u.get("stance")) else "strike") if (u.get("ab") == "launch" or R.jt(R.g(u.get("fx"), "hive"))) else null, "canStance": R.canStance(u),
			"anchor": R.jt(u.get("anchor")), "inSync": R.inSync(u), "rising": u.get("riseAt"), "hunter": R.jt(u.get("hunterFlag")), "covered": u.get("coverBy"),
			"undo": phase == "player" and u["side"] == "player" and R.canUndo(u)})   # issue 1450: this ship's last move or turn can be taken back
	return {"ask": B["treeAsk"].duplicate(true) if B.get("treeAsk") is Dictionary else null, "skill_target": R.skillTargetView(), "round": int(B["round"]), "side": B["side"], "phase": phase, "over": B["over"] if R.jt(B.get("over")) else null, "terrain": B["terrain"].duplicate(), "map": B["map"].duplicate(true),
		"obj": B["obj"].duplicate(true) if B.get("obj") != null else null, "units": us, "focus": B["aiFocus"]["id"] if B.get("aiFocus") != null else null, "arena": B["arena"], "cut": R.CUT.keys() if R.CUT != null else [], "hexes": _hexes, "zones": _zones(), "halt": halted if halted != "" else null,
		"enemy_cp": R.sideCP("enemy") + R.riserCP("enemy"), "enemy_start_cp": R.z0(R.g(B.get("cp0"), "enemy")),
		"no_rout": R.jt(B.get("hunterNoRout")),
		"locked_blast": B.get("locked_blast", {}).duplicate(true),   # {} or {shooter: id, center: {q, r}, due_round}
		"endCause": R.end_cause if R.jt(B.get("over")) else ""}
func _zones() -> Dictionary: # battle.js objZone: "exit" (breakthrough: jump clear here), "texit" (intercept: transports escape here), "guard" (defend: the ring 2 hexes out)
	var o := {}
	if R.B.get("obj") == null: return o
	for h in _hexes:
		var z = R.objZone(h.q, h.r)
		if z != null: o[str(h.q) + "," + str(h.r)] = z
	return o

# Everything that happened since the last call, in order (API.md lists the event types).
func take_events() -> Array:
	_enter()
	var r = _i_take_events(); _leave(false); return r
func _i_take_events() -> Array:
	var raw: Array = R.events; R.events = []
	if structured_events:
		return raw
	var legacy := []
	for ev in raw:
		if not (ev is Dictionary and R.STRUCTURED_EVENT_TYPES.has(ev.get("t"))):
			legacy.append(ev)
	return legacy
func take_structured_events() -> Array:
	_enter()
	var out: Array = []
	if R != null:
		out = R.structured_events_q
		R.structured_events_q = []
	_leave(false)
	return out

# ---------------- previews for the UI (no state change) ----------------
func reach(id: String) -> Array:
	_enter()
	var r = _i_reach(id); _leave(false); return r
func _i_reach(id: String) -> Array:          # every end state the ship can move to: {q, r, f, cost, t, path}
	var u = unit(id)
	if u == null or not _can_use(u): return []
	return R.computeReach(u).states
func can_fire(id: String, wi: int, target_id: String) -> bool:
	_enter()
	var r = _i_can_fire(id, wi, target_id); _leave(false); return r
func _i_can_fire(id: String, wi: int, target_id: String) -> bool:
	var u = unit(id); var t = unit(target_id)
	return t != null and _has_gun(u, wi) and R.canFire(u, u["weapons"][wi], t)
# Issue 4987: asked before the guard, so a gun that is not there never starts an activation. Index -1 would be the last gun.
func _has_gun(u, wi: int) -> bool: return u != null and wi >= 0 and wi < u["weapons"].size()
func preview_fire(id: String, wi: int, target_id: String) -> Dictionary:
	_enter()
	var r = _i_preview_fire(id, wi, target_id); _leave(false); return r
# Keep the AI's cached expectedVs record untouched. These are single-weapon UI reads.
func _preview_damage(u, w, t) -> Dictionary:
	var e = R.expectedVs(u, w, t)
	var folded: bool = R.previewFold(u, t)
	return {"hit": 0.0 if folded else R.hitChance(u, w, t), "folded": folded,
		"shield": 0.0 if folded else e.shield, "hull": 0.0 if folded else e.hull,
		"quad": e.quad, "rear": e.rear, "dmgMult": e.dmgMult}

func _i_preview_fire(id: String, wi: int, target_id: String) -> Dictionary:   # hit %, expected shield and hull damage, facing quadrant
	var u = unit(id); var t = unit(target_id)
	if t == null or not _has_gun(u, wi): return {}
	var w = u["weapons"][wi]
	var shot := _preview_damage(u, w, t)
	shot["can"] = R.canFire(u, w, t)
	return shot

# ---------------- player commands (the same path the UI uses: ui3d.js guard + act) ----------------
func _can_use(u) -> bool: # ui3d.js canUse
	var B = R.B
	if not R.jt(B.get("alt")) or R.jt(u.get("isSq")): return true
	if R.jt(u.get("activated")): return false
	return B.get("activeUnit") == null or is_same(B["activeUnit"], u)
# Passing the guard is not yet an order: the rules can still refuse it. So each command below checks that its order will go ahead,
# then calls R.huntStart, then acts. A refused order must leave the battle, and every ship's undo, as they were (issue 4743).
func _guard(u) -> bool:
	if phase != "player" or u == null or u["side"] != "player" or R.jt(u.get("dead")) or R.jt(R.B.get("busy")): return false
	if _can_use(u):
		if R.jt(R.B.get("alt")) and not R.jt(u.get("isSq")) and R.B.get("activeUnit") == null:
			R.B["activeUnit"] = u; R.emit({"t": "activation", "unit": u["id"], "side": "player"})
		return true
	return false
func _after_act() -> void: # ui3d.js act(): end the activation once the acting ship is done or dead
	var B = R.B
	B["busy"] = false
	if R.jt(B.get("over")):
		_finish(); return
	var a = B.get("activeUnit")
	if not R.jt(B.get("alt")): return
	if a == null:
		if _pendingP().is_empty(): _ai_step_begin()
		return
	if R.jt(a.get("dead")): end_activation(); return
	# Issue 2463 (Astra on PR 2470): a ship a person plays is never ended under them by the rules' old test. The battle
	# scene hands it over from the shared verdict (rules.gd canStillAct through ui_info "can_act"), with its "nothing left"
	# toast, so a last shot never throws away a useful Shield surge, or Brace. Bots and the saved-results driver
	# keep _done_raw (human_handoff off), so every saved battle plays exactly as before (R405).
	# Brace is the one order that ends the activation by itself. Juggernaut's Brace after a ram leaves the guns to fire (issue 4837).
	if human_handoff and a.get("side") == "player" and not R.braceBlocksFire(a): return
	if _done_raw(a): end_activation()
# ui3d.js isDoneRaw: the rules' end of an alternating activation, tied byte for byte to the saved results (R405). The
# battle screen's "nothing left" is a different, wider question (rules.gd canStillAct, issue 2463), read through ui_info.
func _done_raw(u) -> bool:
	if R.jt(u.get("dead")) or R.braceBlocksFire(u): return true
	if u["mp"] > 0 and not R.ramBraced(u): return false
	for w in u["weapons"]:
		if R.weaponReady(w):
			for t in R.alive("enemy"):
				if R.canFire(u, w, t): return false
	return true

# state: one of reach(id). opts.late_fire = {weapons: [indices], target: id} fires those guns during the burn, as the game's
# attack-move does (about two-thirds of the way along; the move event then has late_fire true and the fire events follow it).
func move(id: String, state: Dictionary, opts: Dictionary = {}) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_move(id, state, opts); _leave(true); return r
# issue 1560: a move is applied only if its end (hex and facing) is still reachable now at no more than its cost, so a stale
# state (worked out before a turn, or before another ship moved) can never end on a taken hex or spend the wrong movement.
# Use the same canonical routes as reach(id), including the R466 tie-break. Keep an exact live preview when it still matches,
# otherwise commit today's cheapest route to the same hex and facing, never the stale submitted steps (Artoo, PR 1564).
func _same_path(a, b) -> bool:
	if not (a is Array) or not (b is Array) or a.size() != b.size(): return false
	for i in a.size():
		var x = a[i]; var y = b[i]
		if int(x.get("q", 0)) != int(y.get("q", 0)) or int(x.get("r", 0)) != int(y.get("r", 0)) or int(x.get("f", 0)) != int(y.get("f", 0)) or R.jt(x.get("rot")) != R.jt(y.get("rot")): return false
	return true
func _reachable(u, state: Dictionary):
	if state.get("q") == null or state.get("r") == null or state.get("f") == null or state.get("cost") == null: return null
	var best = null
	var reach: Dictionary = R.computeReach(u, true, true)
	for s in reach.states:
		if int(s.q) != int(state.q) or int(s.r) != int(state.r) or int(s.f) != int(state.f) or float(s.cost) > float(state.cost) + 1e-9: continue
		if state.get("path") is Array and _same_path(R.resolveReachRoute(reach, s).path, state.path): return s # today's cost, turns and dive flags, not the cached ones (Artoo, PR 1566)
		if best == null or float(s.cost) < float(best.cost): best = s
	return R.resolveReachRoute(reach, best) if best != null else null
func _i_move(id: String, state: Dictionary, opts: Dictionary = {}) -> bool:
	var u = unit(id)
	if not _guard(u): return false
	var live_state = _reachable(u, state)
	if live_state == null or live_state.path.is_empty(): return false   # issue 4696: a second press of the same move. The ship is already there, and an empty path halted the battle
	state = live_state
	R.huntStart(u); R.B["busy"] = true
	var lf = opts.get("late_fire")
	if lf != null:
		var t = unit(lf.get("target")); var idx = lf.get("weapons", [])
		R.moveUnit(u, state, {"onLate": func():
			var live = R.liveFrom(u)
			if t == null: return
			var fs = []
			for i in idx:
				if R.canFire(u, u["weapons"][int(i)], t): fs.append(int(i))
			for i in fs:
				if R.jt(t.get("dead")) or R.jt(u.get("dead")) or R.jt(R.B.get("over")) or not live.call(): break
				R.fireWeapon(u, i, t)})
	else: R.moveUnit(u, state)
	_after_act(); return true
# ui3d.js attackMovePlan: the best reachable state from which the given guns (default: every ready gun but flak) reach the target.
# Returns {state, guns, of} or null. attack_move(id, target_id) burns there and opens fire on the way, as tapping an enemy does.
func attack_plan(id: String, target_id: String, weapons = null) -> Variant:
	_enter()
	var r = _i_attack_plan(id, target_id, weapons); _leave(false); return r
func _i_attack_plan(id: String, target_id: String, weapons = null) -> Variant:
	var s = unit(id); var t = unit(target_id)
	if s == null or t == null or R.jt(s.get("isSq")) or R.braceBlocksFire(s) or R.unitDisarmed(s) or R.jt(t.get("dead")): return null
	var idx = []
	for i in (weapons if weapons != null else range(s["weapons"].size())):
		var w = s["weapons"][int(i)]
		if w["k"] != "flak" and R.weaponReady(w): idx.append(int(i))
	if idx.size() == 0: return null
	var best = null
	R.eval_begin()
	var reach: Dictionary = R.computeReach(s, true, true)
	for st in reach.states:
		if st.q == s["q"] and st.r == s["r"]: continue
		var v = R.stateView(s, st); var n = 0
		for i in idx:
			if R.inReach(v, s["weapons"][i], t): n += 1
		if n == 0: continue
		var sc = n * 100 - st.cost * 3 - R.z0(st.get("t")) + (4 if st.move_hexes >= 2 else 0)
		if best == null or sc > best.sc: best = {"state": st, "guns": n, "sc": sc, "of": idx.size()}
	R.eval_end()
	if best != null: R.resolveReachRoute(reach, best.state)
	return best
func attack_move(id: String, target_id: String, weapons = null) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_attack_move(id, target_id, weapons); _leave(true); return r
func _i_attack_move(id: String, target_id: String, weapons = null) -> bool:
	var s = unit(id)
	if s == null or s["side"] != "player" or not _can_use(s): return false
	var am = attack_plan(id, target_id, weapons)
	if am == null: return false
	var idx = weapons if weapons != null else range(s["weapons"].size())
	return move(id, am.state, {"late_fire": {"weapons": idx, "target": target_id}})
func fire(id: String, wi: int, target_id: String, called_section = null) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_fire(id, wi, target_id, called_section); _leave(true); return r
func _i_fire(id: String, wi: int, target_id: String, called_section = null) -> bool:
	var u = unit(id); var t = unit(target_id)
	if t == null or not _has_gun(u, wi) or not _guard(u): return false
	var ok: bool = R.shotOk(u, u["weapons"][wi], t)   # asked first, because fireWeapon spends the undo before it refuses
	R.B["busy"] = true
	if ok: R.huntStart(u); ok = R.fireWeapon(u, wi, t, {"called": called_section} if called_section != null else {})
	_after_act(); return ok
func ability(id: String, arg = null) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_ability(id, arg); _leave(true); return r
func _i_ability(id: String, arg = null) -> bool:       # arg: {hex: {q, r}} for nova and blink; player wings launch automatically
	var u = unit(id)
	if not _guard(u): return false
	R.B["busy"] = true; var ok = R.useAbility(u, arg); _after_act(); return ok
func order(id: String, kind: String) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_order(id, kind); _leave(true); return r
func _i_order(id: String, kind: String) -> bool:       # "brace"
	var u = unit(id)
	if u == null or not R.canOrder(u, kind) or not _guard(u): return false
	R.huntStart(u); R.B["busy"] = true; R.giveOrder(u, kind); _after_act(); return true
func ram(id: String) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_ram(id); _leave(true); return r
func _i_ram(id: String) -> bool:
	var u = unit(id)
	if not _guard(u): return false
	if R.ramInfo(u) != null: R.huntStart(u)
	R.B["busy"] = true; var ok = R.ramUnit(u); _after_act(); return ok
# Issue 1450 (Ryan, Nov 21 2026): take back the ship's last move or turn, while nothing else has happened since (no shot, ram,
# ability, order, Command, dice or other change: rules.gd canUndo). view().units[i].undo says when it is allowed.
# Each call takes back one move or turn; undoing the first one also lets another ship go first. Emits {t: "undo", unit, q, r, f}.
# The battle version moves on, so every per-version cache (ui_info, threat_map, the scene's reads) is rebuilt after it.
func undo(id: String) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_undo(id); _leave(true); return r
func _i_undo(id: String) -> bool:
	var u = unit(id)
	if phase != "player" or u == null or u["side"] != "player" or R.jt(R.B.get("busy")): return false
	var ok: bool = R.undoMove(u)
	if ok: R.structured_events_q.clear()
	return ok
# Issue 2463: true when a person plays the player side (the battle scene sets it), so the rules leave the hand-over to
# the scene's shared "nothing left" verdict instead of _done_raw. Off for bots, sims and the saved-results driver.
var human_handoff := false
func set_undo(on: bool) -> void:   # new_battle turns undo on and a test scenario sets its own; the battle scene turns it on for --scenario too
	_enter(); R.UNDO_ON = on; R.UNDO = null; _leave(true)
func can_undo(id: String) -> bool:
	_enter()
	var u = unit(id); var r = phase == "player" and u != null and u["side"] == "player" and R.canUndo(u); _leave(false); return r
func rotate(id: String, dir: int) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_rotate(id, dir); _leave(true); return r
func _i_rotate(id: String, dir: int) -> bool:          # +1 or -1: turn in place
	var u = unit(id)
	if not _guard(u): return false                  # as the game: the ship becomes the active one even if it cannot turn
	var ok = R.canRotate(u) and R.turnRoom(u, dir)   # R497: a two-hex ship's turn is refused when its bow has no room
	if ok: R.huntStart(u)
	R.B["busy"] = true; R.rotateUnit(u, dir); _after_act(); return ok   # called even when refused, to say there is no room
# A standing order for one of your wings (ui3d.js wing select then tap): an enemy ship = strike it until it dies,
# one of your own ships = guard it. Pass target_id = null to do nothing. Orders take effect in the wing's next swarm phase.
func wing_order(wing_id: String, target_id: String) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_wing_order(wing_id, target_id); _leave(true); return r
func _i_wing_order(wing_id: String, target_id: String) -> bool:
	var w = unit(wing_id); var u = unit(target_id)
	if phase == "over" or w == null or u == null or w["side"] != "player" or not R.jt(w.get("isSq")) or R.jt(w.get("dead")): return false
	if is_same(u, w) or (u["side"] == "player" and R.jt(u.get("isSq"))): return false
	if R.jt(u.get("dead")) or R.jt(u.get("treeOff")): return false   # issue 4987: a wreck or a ship held in reserve is no target
	w["wingOrder"] = {"kind": "strike" if u["side"] == "enemy" else "guard", "id": u["id"]}
	if R.jt(R.B.get("usage")): R.B["usage"]["wingOrders"] = R.z0(R.B["usage"].get("wingOrders")) + 1
	R.hook("wing order", w); return true
# B4 wing doctrines: a carrier's stance for its wings ("strike", "screen" or "hunt"), one free change per round (ACT.stance)
func stance(id: String, st: String) -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_stance(id, st); _leave(true); return r
func _i_stance(id: String, st: String) -> bool:
	var u = unit(id)
	if phase != "player" or u == null or u["side"] != "player" or R.jt(R.B.get("busy")) or R.jt(R.B.get("over")) or not R.canStance(u): return false
	return R.setStance(u, st)
func can_command() -> bool:
	_enter()
	var r = _i_can_command(); _leave(false); return r
func _i_can_command() -> bool: return phase == "player" and R.canCommand("player")
func command_info() -> Dictionary:
	_enter()
	var info := {}
	if R != null and R.B != null:
		var cmd = R.commandFor("player")
		if cmd != null:
			var fac = R.RUN.get("fac", "sunward") if R.RUN != null else "sunward"
			var used_first: bool = R.jt(R.B.get("cmdUsed"))
			var has_spare: bool = R.rfx("spare") > 0 and not R.jt(R.B.get("spareUsed"))
			var reserve_ready: bool = R.spareReady()
			var reserve_pending: bool = used_first and has_spare and not reserve_ready
			var is_reserve: bool = reserve_ready or reserve_pending
			var tier: int = 0 if is_reserve else int(R.cmdTier())
			var next: int = 0 if is_reserve else int(R.cmdTier(1))
			info = {
				"id": str(cmd["id"]),
				"label": str(cmd["n"]),
				"power": tier + 1,
				"effect": R.cmdDesc(cmd, tier, fac),
				"next": R.cmdDesc(cmd, next, fac) if next > tier else "",
				"used": used_first and not reserve_ready,
				"reserve": reserve_ready,
				"reserve_pending": reserve_pending,
				"rider": "" if is_reserve else R.riderLine(cmd),   # issue 1651: the Command's rider line (no second rider on Reserve)
			}
			if str(cmd["id"]) == "barrage" and not info["used"]:
				var prev: Array = R.barragePreview("player")
				info["preview"] = prev
				info["targets_text"] = _barrage_preview_text(prev)
	_leave(false)
	return info
static func _barrage_preview_text(prev: Array) -> String:
	var lines := PackedStringArray()
	var any_shot := false
	for row in prev:
		var ts: Array = row.get("targets", [])
		if ts.is_empty(): continue
		any_shot = true
		var parts := PackedStringArray()
		for t in ts:
			var gn := int(t.get("guns", 1))
			parts.append("%s (%d gun%s)" % [str(t.get("name", "")), gn, "" if gn == 1 else "s"])
		lines.append("%s -> %s" % [str(row.get("ship", "")), ", ".join(parts)])
	if not any_shot:
		return "Likely targets (ships can retarget): no enemy in arc and range."
	return "Likely targets (ships can retarget):\n" + "\n".join(lines)
func command() -> bool:
	_enter()
	if halted != "": var h = false; _leave(false); return h
	var r = _i_command(); _leave(true); return r
func _i_command() -> bool:                             # the Admiral's Command (once per battle, from round 1)
	if not can_command() or R.jt(R.B.get("busy")): return false
	R.B["busy"] = true; var ok = R.useCommand("player"); _after_act(); return ok
# ---------------- issue 529: the tree prompts (a "you may" skill asks yes or no; the Chorus roles at battle start) ----------------
# The open prompt lives in the rules state (B.treeAsk, plain data), so a battle kept mid-prompt comes back to the same prompt.
# command_or_ask() is the screen's Command button: it opens the first unanswered "you may" prompt for the Command, or gives the
# Command at once when nothing is left to ask. answer(opt) answers the open prompt; after the last "you may" answer the Command is
# given. The bot keeps command(), so seeded bot battles never see a prompt and take each skill's old default.
func ask() -> Dictionary:
	_enter()
	var a = R.B.get("treeAsk") if R != null and R.B != null else null
	var r = a.duplicate(true) if a is Dictionary else {}
	_leave(false); return r
func command_or_ask() -> String:
	_enter()
	if halted != "": _leave(false); return ""
	var r = _i_command_or_ask(); _leave(true); return r
func _i_command_or_ask() -> String:   # "ask" when a prompt opened, "command" when the Command was given, "" when neither
	if not can_command() or R.jt(R.B.get("busy")): return ""
	if R.treeAskCommand("player"): return "ask"
	return "command" if _i_command() else ""
func answer(opt: String) -> bool:
	_enter()
	if halted != "": _leave(false); return false
	var r = _i_answer(opt); _leave(true); return r
func _i_answer(opt: String) -> bool:
	var a = R.B.get("treeAsk")
	if a == null or phase != "player" or R.jt(R.B.get("busy")): return false
	var then = a.get("then"); var kind = a.get("kind")
	if not R.treeAnswer(opt): return false
	if then == "command":
		if R.treeAskCommand("player"): return true
		if can_command(): _i_command()
	elif kind == "role":
		R.treeRoleAsk()   # the next ship's role, until every ship has one
	return true
func roles_open() -> bool:   # the battle-start role prompt (the screen calls it once the battle is shown; the bot never does)
	_enter()
	if halted != "": _leave(false); return false
	var r = phase == "player" and R.treeRoleAsk(); _leave(true); return r
func can_change_role(id: String) -> bool:
	_enter()
	var u = unit(id); var r = phase == "player" and u != null and R.treeCanChangeRole(u); _leave(false); return r
func change_role(id: String) -> bool:   # opens the change-role prompt for one ship (once per battle per ship)
	_enter()
	if halted != "": _leave(false); return false
	var u = unit(id); var r = phase == "player" and u != null and not R.jt(R.B.get("busy")) and R.treeRoleChangeAsk(u); _leave(true); return r
func role_of(id: String) -> String:
	_enter()
	var u = unit(id); var r = R.treeRole(u) if u != null else null; _leave(false); return str(r) if r != null else ""
# ---------------- previews and the threat map (read-only, fresh copies) ----------------
# compute_reach(id) -> {states: [...], map: {"q,r": state}}: every end state the ship can move to (reach() returns the states only).
func compute_reach(id: String) -> Dictionary:
	_enter()
	var r = _i_compute_reach(id); _leave(false); return r
func _i_compute_reach(id: String) -> Dictionary:
	var u = unit(id)
	if u == null: return {"states": [], "map": {}}
	return R.computeReach(u).duplicate(true)
# state_view(id, state) -> a copy of the ship as it would stand at one of compute_reach's states (q, r, facing, hexes moved).
func state_view(id: String, state: Dictionary) -> Dictionary:
	_enter()
	var r = _i_state_view(id, state); _leave(false); return r
func _i_state_view(id: String, state: Dictionary) -> Dictionary:
	var u = unit(id)
	if u == null: return {}
	var v = R.stateView(u, state); var o = v.duplicate(false); o.erase("__view"); return o
# in_reach(id, wi, target_id, state = null) -> range, arc and line of sight for gun wi on the target, from the ship's hex or from a state.
func in_reach(id: String, wi: int, target_id: String, state = null) -> bool:
	_enter()
	var r = _i_in_reach(id, wi, target_id, state); _leave(false); return r
func _i_in_reach(id: String, wi: int, target_id: String, state = null) -> bool:
	var u = unit(id); var t = unit(target_id)
	if u == null or t == null or wi < 0 or wi >= u["weapons"].size(): return false
	var v = R.stateView(u, state) if state != null else u
	return R.inReach(v, u["weapons"][wi], t)

# ---------------- UI state for one ship (read-only, fresh copies) ----------------
# ui_info(id): everything the ship's buttons, tooltips and target markers need, so the scene never reads rules.gd directly.
#   orders {brace}: can give it; rotate, stance, command: can use; ram: the run-up {target, path, dmg, recoil, soak, section} or null;
#   ram.splash {target, name, dmg} only when a Hullbreaker carries excess force into a neighbor.
#   ability {id, ready, cooldown, hexes: [{q, r}] for nova and blink};
#   weapons: [{i, ready, targets: [{id, can, range, inRange, inArc, los, hit, shield, hull, quad, rear, dmgMult}]}] against every living enemy.
func ui_info(id: String) -> Dictionary:
	_enter()
	var r = _i_ui_info(id); _leave(false); return r
func _i_ui_info(id: String) -> Dictionary:
	if _ui_ver != version: _ui_cache.clear(); _ui_ver = version
	if not _ui_cache.has(id): _ui_cache[id] = _ui_info_raw(id)
	return _ui_cache[id].duplicate(true)
func _ui_info_raw(id: String) -> Dictionary:
	var u = unit(id)
	if u == null: return {}
	var o := {"orders": {}, "rotate": R.canRotate(u), "turn_room": {"left": R.turnRoom(u, -1), "right": R.turnRoom(u, 1)}, "stance": R.canStance(u), "command": can_command()}   # R497 turn_room
	for k in R.ORDERS: o["orders"][k] = R.canOrder(u, k)
	var ri = R.ramInfo(u)
	if ri != null:
		var e = R.ramRunEstimate(u, ri)
		o["ram"] = {"target": ri.t["id"], "path": ri.path.duplicate(true), "dmg": e.dmg, "recoil": e.recoil, "soak": e.soak, "section": e.sec}
		var overflow: Dictionary = R.ramOverflow(u, ri.t, e.over)
		if not overflow.is_empty():
			o["ram"]["splash"] = {"target": overflow.unit["id"], "name": overflow.unit["name"], "dmg": overflow.loss.hull}
	else: o["ram"] = null
	var hx := []
	if u.get("ab") == "nova": hx = R.novaTargets(u)
	elif u.get("ab") == "blink": hx = R.blinkHexes(u)
	var hs := []
	for h in hx: hs.append({"q": int(h.q), "r": int(h.r)})
	o["ability"] = {"id": null if u.get("ab") == "launch" else u.get("ab"), "ready": R.canAbility(u) if not R.jt(u.get("dead")) else false, "cooldown": u.get("abCd"), "hexes": hs,
		"useful": R.abilityUseful(u) if not R.jt(u.get("dead")) else false}   # issue 2463: would pressing it do something now
	o["can_act"] = R.canStillAct(u)   # issue 2463: the one "this ship can still do something" answer (rules.gd canStillAct)
	var ws := []
	var foes := []
	for t in R.alive("enemy" if u["side"] == "player" else "player"): foes.append(t)
	for i in range(u["weapons"].size()):
		var w = u["weapons"][i]; var ts := []
		for t in foes:
			var d = R.hdist(u, t)
			var shot := _preview_damage(u, w, t)
			shot.merge({"id": t["id"], "can": R.canFire(u, w, t), "range": d, "inRange": d >= 1 and d <= w["r"], "inArc": R.inArc(u, t, w["arc"]) or R.chaserArc(u, w, t), "los": R.los(u, t)})
			ts.append(shot)
		ws.append({"i": i, "ready": R.weaponReady(w), "targets": ts})
	o["weapons"] = ws
	return o
# threat_map(only_id = null) -> {"q,r": damage}: the game's threat overlay (ui3d.js computeThreat). For every living enemy ship (or only
# the given one), each hex it could reach and face on its next turn (_threat_mover), the raw damage of its guns (ready or ready next turn)
# that reach the hex in arc with line of sight, taking the best end state per ship and summing over ships.
func threat_map(only_id = null) -> Dictionary:
	_enter()
	var r = _i_threat_map(only_id); _leave(false); return r
func _i_threat_map(only_id = null) -> Dictionary:
	if _threat_ver != version: _threat_cache.clear(); _threat_ver = version
	var ck = str(only_id)
	if not _threat_cache.has(ck): _threat_cache[ck] = _threat_map_raw(only_id)
	return _threat_cache[ck].duplicate()
# threat_both(): the threat map and, per hex, the count and IDs of enemies that can bring guns on it next turn. The counts
# give the reach hatching and the IDs let danger badges count each ship once across a footprint. Read-only, one pass.
func threat_both(only_id = null) -> Dictionary:
	_enter()
	var r = _i_threat_both(only_id); _leave(false); return r
func _i_threat_both(only_id = null) -> Dictionary:
	if _threat_ver != version: _threat_cache.clear(); _threat_ver = version
	var ck = "both|" + str(only_id)
	if not _threat_cache.has(ck):
		var b = _threat_map_raw(only_id, true)
		_threat_cache[ck] = b
		_threat_cache[str(only_id)] = b["dmg"]
	var c = _threat_cache[ck]
	return {"dmg": c["dmg"].duplicate(), "n": c["n"].duplicate(), "attackers": c["attackers"].duplicate(true)}
# preview_fire_at(id, wi, target_id, state): preview_fire as the ship would stand at one of compute_reach's states (the
# planned hex): hit %, expected shield and hull damage, the facing hit, and whether the gun bears from there. Read-only.
# Issue 4093: also this gun's planned-shot geometry, so the battle scene never redoes the rules' targeting maths: range
# (hexes from the planned hex), inRange, inArc (its own arc or a chaser arc), blocked (the sight line crosses a blocker,
# the outline line_blockers draws) and reject, the first of "range", "arc", "blocked", "stealth" or "quiet" that fails
# ("" when all pass). quad and rear stay the shield side struck and whether that is its rear arc (forecast_at gives them
# without a gun). Never changes the battle and never draws a random number.
func preview_fire_at(id: String, wi: int, target_id: String, state: Dictionary) -> Dictionary:
	_enter()
	var r = _i_preview_fire_at(id, wi, target_id, state); _leave(false); return r
func _i_preview_fire_at(id: String, wi: int, target_id: String, state: Dictionary) -> Dictionary:
	var u = unit(id); var t = unit(target_id)
	if u == null or t == null or wi < 0 or wi >= u["weapons"].size(): return {}
	var v = R.stateView(u, state); var w = u["weapons"][wi]
	var shot := _preview_damage(v, w, t)
	var d = R.hdist(v, t)
	var in_range: bool = d >= 1 and d <= w["r"]
	var in_arc: bool = R.inArc(v, t, w["arc"]) or R.chaserArc(v, w, t)
	var blocked: bool = not line_blockers(v, t).is_empty()
	var stealth: bool = R.treeDeepBlocks(v, t)
	var quiet: bool = R.quietBlocks(v, t)
	var reject := "range" if not in_range else ("arc" if not in_arc else ("blocked" if blocked else ("stealth" if stealth else ("quiet" if quiet else ""))))
	shot.merge({"bears": R.inReach(v, w, t) and R.weaponReady(w) and not R.unitDisarmed(u) and not R.braceBlocksFire(u),
		"range": d, "inRange": in_range, "inArc": in_arc, "blocked": blocked, "reject": reject})
	return shot
# forecast_at(id, target_id, state) -> {range, quad, rear, blockers}: issue 4093, the planned shot's geometry whichever gun
# fires, as the ship would stand at one of compute_reach's states: hexes to the target, the shield side the shot strikes
# (shieldQuad, 0 prow to 3 port), whether that counts as its rear arc (treeIsRear) and the line blockers on the sight line
# (line_blockers). {} when either ship is missing. Never changes the battle and never draws a random number.
func forecast_at(id: String, target_id: String, state: Dictionary) -> Dictionary:
	_enter()
	var r = _i_forecast_at(id, target_id, state); _leave(false); return r
func _i_forecast_at(id: String, target_id: String, state: Dictionary) -> Dictionary:
	var u = unit(id); var t = unit(target_id)
	if u == null or t == null: return {}
	var v = R.stateView(u, state)
	var quad = R.shieldQuad(t, v)
	return {"range": R.hdist(v, t), "quad": quad, "rear": R.treeIsRear(v, t, quad), "blockers": line_blockers(v, t)}
# Issue 4613: a hex keeps the most damage one enemy can bring to it, so a step, facing or gun that cannot beat what the hex
# already holds is never tried. The answer is the full search's, to the last bit and in the same key order: poses go in reach
# order, hexes in board order, and guns add up in the ship's order.
func _threat_map_raw(only_id = null, both := false) -> Variant:
	var out := {}
	var cnt := {}
	var attackers := {}
	var hexes: Array = R.boardHexes()
	var list = []
	if only_id != null:
		var o = unit(only_id)
		if o != null: list = [o]
	else: list = R.alive("enemy")
	R.eval_begin()
	var keys: Array[String] = []
	var place := PackedInt32Array()   # row * BW + column -> its number in hexes, or -1 off the board
	place.resize(int(R.BW) * int(R.BH)); place.fill(-1)
	for h in hexes:
		place[int(h.r) * int(R.BW) + int(h.q) + (int(h.r) >> 1)] = keys.size()
		keys.append(R.hkey(h.q, h.r))
	for e in list:
		var ws = []
		for w in e["weapons"]:
			if w["k"] != "flak" and R.le(w.get("off"), 1) and R.le(w.get("cdLeft"), 1): ws.append(w)   # JS: undefined <= 1 is false (B-20 refits never count)
		if ws.size() == 0: continue
		var all = [{"q": e["q"], "r": e["r"], "f": e["facing"], "cost": 0, "path": []}]
		var mover := _threat_mover(e)
		var turrets: bool = ws.all(func(gun): return gun["arc"] == "T")
		var leash := Callable()
		if R.jt(e.get("isSq")): leash = R.sqLeash(mover, R.sqOrder(mover)).allows
		all += R.computeReach(mover, true).states
		var two: bool = R.hx2(e)   # R497: a two-hex ship's reach and sight depend on its facing
		var maxR = 0.0
		for w in ws: maxR = max(maxR, w["r"])
		var span := int(maxR) + 1
		var dmg := _threat_table(ws, e["dmg"] if R.jt(e.get("dmg")) else 1, span)
		var best := PackedFloat64Array()   # by hex number: the most damage any pose so far brings to it
		best.resize(hexes.size()); best.fill(0.0)
		var hit := PackedInt32Array()      # hex numbers in the order they were first hit
		var seen := {}; var cells := {}    # poses tried; stopping hex -> what a further facing there could still raise
		for st in all:
			if leash.is_valid() and not leash.call(st): continue
			var cell := Vector3i(int(st.q), int(st.r), int(st.f))
			if seen.has(cell): continue
			seen[cell] = true
			if not two: cell.z = 0
			var known: bool = cells.has(cell)
			if known and cells[cell].is_empty(): continue
			var at: Dictionary = R.posView(e, st.q, st.r, st.f)
			var open: PackedInt32Array = cells[cell] if known else _threat_near(at, span, dmg, best, place)
			var still := PackedInt32Array()
			for n in open:
				var i := n >> 8; var d := n & 255; var had := best[i]
				var val := dmg[d]
				if val <= had: continue
				if not turrets:
					val = dmg[R._arc_bits(R._relative_bearing(R.angTo(at, hexes[i]), float(st.f))) * span + d]
					if val <= had: still.append(n); continue
				if not R.los(at, hexes[i]): continue   # blocked from here whichever way a one-hex ship turns
				if had == 0.0: hit.append(i)
				best[i] = val
				if val < dmg[d]: still.append(n)
			cells[cell] = still
		for i in hit:
			var k := keys[i]
			out[k] = float(out.get(k, 0.0)) + best[i]
			if both:
				if not attackers.has(k): attackers[k] = []
				attackers[k].append(e["id"])
				cnt[k] = attackers[k].size()
	R.eval_end()
	return {"dmg": out, "n": cnt, "attackers": attackers} if both else out
# Issue 4637: the ship as the next turn it can fire on will find it, for the reach search. A warship still to act this round
# holds that turn's movement already (a boss's first round, a Surge, a pin, an engine hit that only bites next round), so it
# comes back as it is. One that has acted, fired or braced gets a copy with the fresh movement rules.gd startSideTurn hands
# out, and so does every wing. The live ship is only read. Movement an ability or a warned Command would add is left out.
func _threat_mover(e: Dictionary) -> Dictionary:
	var ahead := int(_alt or phase == "enemy")   # rounds until a fresh turn: Classic starts the enemy's later in your round
	var spent: bool = ahead == 0 or R.jt(e.get("activated")) or R.jt(e.get("braced")) or R.jt(e.get("postFire"))
	if not R.jt(e.get("isSq")) and (e["side"] == "player" or not spent): return e   # your own ship is asked about as it stands
	var next := e.duplicate()
	next.merge({"mp": max(1, e["speed"] - e["st"]["engine"]), "turnsLeft": e["turns"], "braced": false, "moved": false,
		"postFire": false, "postMp": 0, "pivotUsed": false, "noTurn": false}, true)
	if ahead == 0: R._pkg3aEnemyMp(next)
	if next.get("m3Pin") != null and next["m3Pin"] == R.B["round"] + ahead: next["mp"] = 0
	return next
# The raw damage of guns ws at each distance under span: [bits * span + distance] for the arcs that bear (rules.gd _arc_bits),
# and [distance] for the most any facing brings.
func _threat_table(ws: Array, mul, span: int) -> PackedFloat64Array:
	var dmg := PackedFloat64Array()
	dmg.resize(12 * span); dmg.fill(0.0)
	for bits: int in [1, 3, 5, 7, 9, 11]:   # every answer _arc_bits gives: T always bears, and S never with P
		for d in range(1, span):
			var val := 0.0
			for w in ws:
				if d <= w["r"] and bits & int(R.ARC_BIT.get(w["arc"], 0)): val += w["shots"] * w["dmg"] * mul
			dmg[bits * span + d] = val
			dmg[d] = maxf(dmg[d], val)
	return dmg
# The board hexes a ship standing at `at` could still raise, in board order, each as its number * 256 + distance.
func _threat_near(at: Dictionary, span: int, dmg: PackedFloat64Array, best: PackedFloat64Array, place: PackedInt32Array) -> PackedInt32Array:
	var near := PackedInt32Array()
	var foot: Array = R.footOf(at); var wide := int(R.BW); var far := span - 1
	var q0 := int(foot[0].q); var r0 := int(foot[0].r); var q1 := int(foot[-1].q); var r1 := int(foot[-1].r)
	for r in range(maxi(0, mini(r0, r1) - far), mini(int(R.BH) - 1, maxi(r0, r1) + far) + 1):
		var a := r - r0; var b := r - r1; var col := r >> 1
		var lo := maxi(-col, mini(q0 + maxi(-far, -far - a), q1 + maxi(-far, -far - b)))
		var hi := mini(wide - 1 - col, maxi(q0 + mini(far, far - a), q1 + mini(far, far - b)))
		for q in range(lo, hi + 1):
			var i := place[r * wide + col + q]
			if i < 0: continue
			var d := (absi(q - q0) + absi(a) + absi(q - q0 + a)) >> 1
			if foot.size() > 1: d = mini(d, (absi(q - q1) + absi(b) + absi(q - q1 + b)) >> 1)
			if d > 0 and d < span and dmg[d] > best[i]: near.append(i << 8 | d)
	return near
# world_info(): what the scene needs to build the battlefield beyond view(): the biome (rock kind, planet, station look) and the battle seed.
# issue 1444: the nova forecast for a centre hex: every live ship within 1 hex, with the raw damage the shell would deal it
# (rules.gd novaDamage, the same call the hit makes: centre or ring, x1.5 on craft, the player's story damage modifier)
func nova_preview(id: String, q: int, r: int) -> Array:
	_enter()
	var o = _i_nova_preview(id, q, r); _leave(false); return o
func _i_nova_preview(id: String, q: int, r: int) -> Array:
	var u = unit(id)
	var o := []
	if u == null: return o
	var c := {"q": q, "r": r}
	for x in R.alive():
		if R.hdist(x, c) <= 1: o.append({"id": x["id"], "centre": R.hdist(x, c) == 0, "dmg": R.novaDamage(u, x, c)})
	return o
func world_info() -> Dictionary:
	_enter()
	var r = _i_world_info(); _leave(false); return r
func _i_world_info() -> Dictionary:
	var B = R.B
	return {"biome": B["biome"].duplicate(true) if B.get("biome") is Dictionary else B.get("biome"), "seed": B.get("seed"), "shape": B.get("shape"), "well": B["well"].duplicate(true) if B.get("well") is Dictionary else B.get("well")}

# Presentation-only teaching context, copied under the same lock as view().
func teaching_info() -> Dictionary:
	_enter()
	var run = R.RUN if R.RUN is Dictionary else {}
	var seen = run.get("teachingBattles", [])
	var cfg = R.B.get("cfg", {})
	var n = cfg.get("runBattle", cfg.get("teachingBattle", max(1, seen.size())))
	var ev = R.B.get("event")
	var out = {"battle": n, "arrived": R.jt(run.get("teachingReinforced")), "event": ev.duplicate(true) if ev is Dictionary else null}
	_leave(false)
	return out

# Issue 1289: the hulls a battle will bring in after it starts (the rules' reinforcement event, known when the battle
# starts), so the battle can load and draw them under the loading cover instead of in the frame they arrive. Read only:
# no dice, no ids taken, so the battle plays exactly as without it. Same fields ShipView.setup reads from a view unit.
func arrival_previews() -> Array:
	_enter()
	var out: Array = []
	var B = R.B
	var e = B.get("event") if B is Dictionary else null
	if e is Dictionary and e.get("k") in ["reinf_enemy", "reinf_ally"] and not R.jt(e.get("done")):
		var side := "enemy" if e["k"] == "reinf_enemy" else "player"
		var run = R.RUN if R.RUN is Dictionary else {}
		var fac = B.get("cfg", {}).get("fac") if side == "enemy" else (run["fac"] if R.jt(run.get("fac")) else "sunward")
		var tpl = R.cheapHull(fac)
		var t: Dictionary = R.HULLS.get(tpl, {})
		if not t.is_empty():
			out.append({"id": "arrival_warm_0", "side": side, "tpl": tpl, "fac": t["fac"] if R.jt(t.get("fac")) else fac,
				"cls": t.get("cls"), "size": t.get("size", 1.0), "facing": 0 if side == "player" else 3, "squadron": false,
				"flagship": false, "hp": t.get("hp", 1), "maxHp": t.get("hp", 1)})
	_leave(false)
	return out

# Issue 1446: where the next reinforcements will come in, while the warning is up (from the warning round until they
# arrive). The rules pick the arrival hex when the wave lands (edgeHex: the free edge hex on that side's own approach), so
# this asks the same question now and returns that hex and the clear board hexes within 2 of it: a strip on the edge.
# Read only: no dice, no state change. {} when no wave is coming; else {side, round (when they land), hexes: [{q, r}]}.
# Next round only. Rank open rear hexes by the same distance as _pkg3aRearHex,
# retaining board order for ties. Do not call the spawn handler or roll a hull.
func _pursuit_strip(B: Dictionary) -> Dictionary:
	if R.jt(B.get("over")) or not B.get("obj") is Dictionary or B.obj.get("type") != "break": return {}
	var next := int(B.round) + 1
	var wave: int = R.PKG3A_BREAK_WAVES.find(next)
	if wave < 0 or int(B.obj.get("waves", 0)) > wave: return {}
	var bb = R.boardBounds()
	var occ = R.occMap()
	var mid := floorf((bb.r0 + bb.r1) * 0.5)
	var cells := []
	for h in R.boardHexes():
		var col := float(h.q) + floorf(h.r * 0.5) - float(bb.c0)
		if col > 2 or R.blocks(R.terr(h.q, h.r)) or occ.has(R.hkey(h.q, h.r)): continue
		var score := absf(h.r - mid) + col * 0.5
		var at := 0
		while at < cells.size() and cells[at].score <= score: at += 1
		cells.insert(at, {"q": h.q, "r": h.r, "score": score})
		if cells.size() > wave + 1: cells.pop_back()
	return {"round": next, "hexes": cells} if not cells.is_empty() else {}


func arrival_strip() -> Dictionary:
	_enter()
	var out := {}
	var B = R.B
	var e = B.get("event") if B is Dictionary else null
	if e is Dictionary and e.get("k") in ["reinf_enemy", "reinf_ally"] and not R.jt(e.get("done")) and not R.jt(B.get("over")) \
			and int(B["round"]) >= int(R.z0(e.get("warnR"))) and int(B["round"]) < int(R.z0(e.get("r"))):
		var side := "enemy" if e["k"] == "reinf_enemy" else "player"
		var h = R.edgeHex(side)
		if h != null:
			var hexes: Array = []
			for c in R.boardHexes():
				if R.hdist(c, h) <= 2 and not R.blocks(R.terr(c.q, c.r)):
					hexes.append({"q": int(c.q), "r": int(c.r)})
			out = {"side": side, "round": int(e["r"]), "hexes": hexes}
	if B is Dictionary:
		var rear := _pursuit_strip(B)
		if not rear.is_empty(): out["pursuit"] = rear
	_leave(false)
	return out

# ---------------- the game's own player-side AI ----------------
# ai_activate(id): one player ship acts on its own, as the game's battle sim plays your side (sim3d.js botUnit: the Admiral's
# Command when it pays, abilities, rams, the best move for its guns and the objective, every gun at its best target,
# brace when hurt), plus one turn in place when no gun bears. It goes through the same commands as the player, so the
# activation then ends as usual (alternating mode). The game's enemy AI (aiUnit) only ever plays the enemy side.
# Stops early if the enemy phase starts or the round changes.
func ai_activate(id: String) -> void:
	_enter()
	if halted != "": _leave(false); return
	_i_ai_activate(id); _leave(true)
func _i_ai_activate(id: String) -> void:
	var u = unit(id)
	if u == null or u["side"] != "player" or phase != "player": return
	# the AI plays this ship, so the rules' own end applies whoever started the battle (issue 2463, Astra round 3)
	var handoff := human_handoff
	human_handoff = false
	_ai_activate(u)
	human_handoff = handoff
func _botObj(v) -> float:
	var o = R.B.get("obj")
	if o == null: return 0.0
	if o.type == "hold": return R.hdist(v, o.hex) * 1.6
	if o.type == "break": return max(0.0, o.exitC - (v.q + floor(v.r / 2.0))) * 6.0
	if o.type == "defend": return max(0.0, R.hdist(v, o.hex) - 3) * 1.2
	if o.type == "intercept":
		var tr = []
		for x in R.alive("enemy"):
			if R.jt(x.get("transport")): tr.append(x)
		return R._mind(v, tr) * 2.5 if tr.size() > 0 else 0.0
	if o.type == "hunt":
		for x in R.alive("enemy"):
			if R.jt(x.get("flagship")): return R.hdist(v, x) * 2.5
		return 0.0
	return 0.0
func _ai_activate(u) -> void:
	var r0 = R.B["round"]
	var gone = func(): return R.jt(R.B.get("over")) or R.jt(u.get("dead")) or R.jt(u.get("activated")) or R.B["side"] != "player" or phase != "player" or R.B["round"] != r0
	if gone.call(): return
	if R.canStance(u): R.aiStance(u)
	var cfA = R.B.get("cfg"); var rc = cfA.get("treeRoleChange") if cfA is Dictionary else null
	if rc is Dictionary and R.B["round"] == rc.get("round"):   # issue 529: a fixture changes one ship's role (the change-role action)
		var xr = unit(str(rc.get("id")))
		if xr != null: R.treeSetRole(xr, rc.get("role"), true)
	var late = cfA is Dictionary and R.jt(cfA.get("cmdAfterMove"))
	if not late and R.canCommand("player") and not R.jt(R.B.get("busy")):
		var c = R.commandFor("player"); var pl = []; var en = []
		for x in R.alive("player"):
			if not R.jt(x.get("isSq")): pl.append(x)
		for x in R.alive("enemy"):
			if not R.jt(x.get("isSq")): en.append(x)
		if c != null and pl.size() > 0 and en.size() > 0:
			var near = 0
			for e in en:
				for p in pl:
					if R.hdist(p, e) <= 8:
						near += 1; break
			var hp = 0.0; var mx = 0.0; var hurt = false
			for p in pl:
				hp += p["hp"]; mx += p["maxHp"]
				if p["hp"] < p["maxHp"] * 0.5: hurt = true
			var hpR = hp / maxf(1.0, mx); var id = c["id"]; var off = id in ["barrage", "hunt", "scramble", "surge"]
			var cf = R.B.get("cfg"); var cr = cf.get("cmdRound") if cf is Dictionary else null
			if (cr != null and (R.B["round"] == cr or (R.spareReady() and R.B["round"] == cr + 1))) or (cr == null and ((off and (near >= 2 or R.B["round"] >= 4)) or (id == "restore" and hpR < 0.6) or (id == "iron" and (hurt or near >= 2)) or R.B["round"] >= 6)):
				command()
	if gone.call(): return
	_bot_ability(u, false)
	if gone.call(): return
	var hit = R.ramInfo(u) if not R.jt(u.get("isSq")) else null
	if hit != null: _bot_act(u, R._ai_would_ram(u, hit), func(): return R.tacticRam(u))
	if gone.call(): return
	var foes = R.alive("enemy")
	if foes.size() == 0: return
	var reach: Dictionary = R.computeReach(u, true, true)
	var states = reach.states; var best: Variant = null; var bs = -1e9
	R.eval_begin()
	for s in states:
		var v = R.stateView(u, s); var off2 = R.evalOffense(v, R.readyList(u), foes); var th = R.evalThreat(v, foes)
		var nd = R._mind(v, foes); var sc = off2 - th * 0.3 - (0.0 if off2 > 0 else nd * 3.0) - _botObj(v) - R.syncPull(u, v) * 1.5
		if sc > bs:
			bs = sc; best = s
	R.eval_end()
	if best != null and (best.move_hexes > 0 or best.t > 0): move(u["id"], R.resolveReachRoute(reach, best))
	if gone.call(): return
	if late and cfA.get("cmdRound") == R.B["round"] and R.canCommand("player") and not R.jt(R.B.get("busy")) and R.z0(u.get("hexMoved")) > 0:
		command()
	if gone.call(): return
	var canAny = false
	for w in u["weapons"]:
		if not R.weaponReady(w): continue
		for t in R.alive("enemy"):
			if R.canFire(u, w, t):
				canAny = true; break
		if canAny: break
	if not canAny and R.canRotate(u) and R.turnRoom(u, 1): rotate(u["id"], 1)
	if gone.call(): return
	_bot_ability(u, true)
	if gone.call(): return
	if R.botShouldBrace(u):
		order(u["id"], "brace")
		if not gone.call(): end_activation(u["id"])
		return
	for i in range(u["weapons"].size()):
		if gone.call(): return
		var bt = null; var bv = 0.0
		for t in R.alive("enemy"):
			if R.canFire(u, u["weapons"][i], t):
				var e = R.expectedVs(u, u["weapons"][i], t); var v = e.hull + e.shield * 0.3 + (20.0 if e.hull >= t["hp"] else 0.0)
				if v > bv:
					bv = v; bt = t
		if bt != null: fire(u["id"], i, bt["id"])
		pass
	if gone.call(): return
	if not gone.call() and not R.jt(u.get("isSq")) and R.canFade(u):
		var route = R.fadeRoute(u); _bot_act(u, route != null, func(): return R.fadeTo(u, route))
	if not gone.call(): end_activation(u["id"])

func _bot_ability(u, after_move: bool) -> void:
	if not _can_use(u): return
	var arg: Variant = R.botAbility(u, after_move)
	if arg != null: ability(u["id"], arg)

# A rules call run as one player action, with the same guard and auto end as the commands (ai_activate's rams and fades). goes says
# whether the call will do anything.
func _bot_act(u, goes: bool, fn: Callable) -> Variant:
	if not _guard(u): return null
	if goes: R.huntStart(u)
	R.B["busy"] = true; var r = fn.call(); _after_act(); return r
func hurry() -> void:
	_enter()
	if halted != "": _leave(false); return
	_i_hurry(); _leave(true)
func _i_hurry() -> void:                               # Enter or Space: presentation only, the rules do not change
	pass

# ui3d.js endActivation: the acting ship (or the given one, as "Pass") is done, then the enemy side takes its step
func end_activation(id = null) -> void:
	_enter()
	if halted != "": _leave(false); return
	_i_end_activation(id); _leave(true)
func _i_end_activation(id = null) -> void:
	var B = R.B
	if not _alt or phase != "player" or R.jt(B.get("over")): return
	if B.get("activeUnit") != null:
		R.huntStart(B["activeUnit"]); B["activeUnit"]["activated"] = true; B["activeUnit"] = null   # every order it gave may have been refused
	elif id != null:
		var u = unit(id)
		# Issue 4987: an id with no pass to give ends nothing, so it must not hand the enemy a free step. A wreck's own pass still counts:
		# the saved bot gives one when its ship falls after acting last in a round (s5, round 5).
		if u == null or u["side"] != "player" or R.jt(u.get("isSq")) or R.jt(u.get("activated")) or R.jt(u.get("treeOff")): return
		R.huntStart(u); u["activated"] = true   # a pass is a whole activation (issue 4743)
	B["sel"] = null; B["reach"] = null; B["armed"] = null; B["mode"] = null
	R.hook("end activation")
	_ai_step_begin()

# ---------------- the enemy side ----------------
# After end_activation, phase is "enemy" while enemy ships still have to act. Call step() once per enemy activation; each call
# runs one ship's whole activation (and the round change when a round ends) and returns its events. step() is safe to run on a
# worker thread while the scene animates earlier events, as long as the scene does not call anything else here meanwhile.
func step() -> Array:
	_enter()
	if halted != "": var h = take_events(); _leave(false); return h
	var r = _i_step(); _leave(true); return r
func _i_step() -> Array:
	var B = R.B
	if phase == "enemy" and not _alt: _c_step()
	elif phase == "enemy" and _queue.size() > 0:
		var u = _queue.pop_front()
		if R.jt(B.get("over")):
			_queue.clear()
		else:
			# Issue 4696: a ship can fall to one that acted earlier in this batch. A wreck takes no turn, so no event names it.
			# The hook still runs, because the saved battles hold one record for each queued ship.
			if not R.jt(u.get("dead")):
				R.emit({"t": "activation", "unit": u["id"], "side": "enemy"})
				R.aiUnit(u)
			u["activated"] = true; R.hook("activation", u)
		if _queue.size() == 0: _end_batch()
	var e = take_events()
	return e

# ---------------- Classic mode (cfg.alt = false): whole turns, ui3d.js endTurn ----------------
# The player moves and fires with any ships in any order, then calls end_turn(). The enemy turn is then stepped one ship per
# step() call, exactly as battle.js aiTurn orders it: its squadrons first, then each next ship picked by opportunity.
func end_turn() -> void:
	_enter()
	if halted != "": _leave(false); return
	_i_end_turn(); _leave(true)
func _i_end_turn() -> void:
	var B = R.B
	if _alt or phase != "player" or R.jt(B.get("over")) or R.jt(B.get("busy")): return
	B["busy"] = true; B["sel"] = null; B["armed"] = null; B["mode"] = null; B["inspect"] = null; B["reach"] = null
	B["side"] = "enemy"; R.emit({"t": "side", "side": "enemy"})
	R.turnStart("enemy")
	R.hook("end turn")
	_c_order = R.alive("enemy")
	JSM.ssort(_c_order, func(a, b):
		var d = (0 if R.jt(a.get("isSq")) else 1) - (0 if R.jt(b.get("isSq")) else 1)
		return d if d != 0 else b["speed"] - a["speed"])
	_c_i = 0; _c_g = 0; _c_done = []
	phase = "enemy"
	if R.jt(B.get("over")) or not _c_more(): _c_end()
func _c_left() -> Array:
	var l := []
	for u in _c_order:
		if not R.jt(u.get("isSq")) and not R.jt(u.get("dead")) and not JSM.has_same(_c_done, u): l.append(u)
	return l
func _c_more() -> bool: # is there another enemy activation this turn (aiTurn's loops, looked ahead without side effects)
	for k in range(_c_i, _c_order.size()):
		var u = _c_order[k]
		if not R.jt(u.get("dead")) and R.jt(u.get("isSq")): return true
	return _c_g < _c_order.size() and _c_left().size() > 0
func _c_step() -> void:
	var B = R.B
	var u = null
	while _c_i < _c_order.size():
		var x = _c_order[_c_i]; _c_i += 1
		if not R.jt(x.get("dead")) and R.jt(x.get("isSq")):
			u = x; break
	if u == null:
		_c_g += 1; u = R.aiPickActivation(_c_left()); _c_done.append(u)
	R.emit({"t": "activation", "unit": u["id"], "side": "enemy"})
	R.aiUnit(u)
	if R.jt(B.get("over")) or not _c_more(): _c_end()
func _c_end() -> void:
	var B = R.B
	B["aiActive"] = null; _c_order = []; _c_done = []
	if R.jt(B.get("over")):
		B["busy"] = false; _finish(); return
	B["round"] = B["round"] + 1; B["side"] = "player"; R.emit({"t": "round", "round": int(B["round"])})
	R.turnStart("player")
	if R.jt(B.get("over")):
		B["busy"] = false; _finish(); return
	R.swarmPhase("player"); R.flush_deferred()
	B["busy"] = false; R.hook("round")
	if R.jt(B.get("over")):
		_finish(); return
	_player_handoff()

func _pendingP() -> Array:
	var o := []
	for u in R.alive("player"):
		if not R.jt(u.get("isSq")) and not R.jt(u.get("activated")) and not (R.B.get("activeUnit") != null and is_same(u, R.B["activeUnit"])): o.append(u)
	return o
func _pendingE() -> Array:
	var o := []
	for u in R.alive("enemy"):
		if not R.jt(u.get("isSq")) and not R.jt(u.get("activated")): o.append(u)
	return o
func _ai_step_begin() -> void: # ui3d.js aiStep, first half
	var B = R.B
	var pe = _pendingE(); var pp = _pendingP()
	if pe.size() > 0:
		B["busy"] = true; B["side"] = "enemy"; R.emit({"t": "side", "side": "enemy"})
		var sqs := []
		for u in R.alive("enemy"):
			if R.jt(u.get("isSq")) and not R.jt(u.get("activated")): sqs.append(u)
		var batch: Array
		if pp.size() > 0:
			JSM.ssort(pe, func(a, b): return b["speed"] - a["speed"])
			batch = [R.aiPickActivation(pe)]
		else: batch = pe
		_queue = sqs + batch; phase = "enemy"
	else: _after_batch()
func _end_batch() -> void: # ui3d.js aiStep, second half
	var B = R.B
	B["aiActive"] = null; B["side"] = "player"; B["busy"] = false
	if R.jt(B.get("over")):
		_finish(); return
	R.emit({"t": "side", "side": "player"})
	_after_batch()
func _after_batch() -> void:
	if _pendingP().size() == 0 and _pendingE().size() == 0: _next_round()
	elif _pendingP().size() == 0: _ai_step_begin()
	else: phase = "player"
func _next_round() -> void: # ui3d.js nextRound
	var B = R.B
	B["round"] = B["round"] + 1
	for x in B["units"]: x["activated"] = false
	B["activeUnit"] = null; B["busy"] = true
	R.emit({"t": "round", "round": int(B["round"])})
	R.roundStartBoth()   # battle.js owns the round start: ticks for both sides, then travelling torpedoes
	if R.jt(B.get("over")):
		B["busy"] = false; _finish(); return
	B["busy"] = true; R.swarmPhase("player")
	if not R.jt(B.get("over")): R.swarmPhase("enemy")
	R.flush_deferred()
	B["busy"] = false
	R.hook("round")
	if R.jt(B.get("over")):
		_finish(); return
	_player_handoff()

# A wreck can burn out after the round's reassembly tick. Let the normal enemy
# queue play out, even across step() calls. A permanently blocked reserve must
# eventually concede, including when neither side can field an activation.
const MAX_EMPTY_ROUNDS := 8

func _player_handoff(restored := false) -> void:
	var B = R.B
	if R.jt(B.get("over")):
		_finish()
		return
	phase = "player"
	if not _pendingP().is_empty():
		B.erase("emptyRounds")
		R.emit({"t": "side", "side": "player"})
		if not restored: _round_capture()
		return
	R.checkEnd()
	if not R.jt(B.get("over")) and B.get("emptyRounds", 0) >= MAX_EMPTY_ROUNDS and not R.isFinalHoldRound():
		# Boss battles cannot settle as a retreat.
		if B.get("cfg") is Dictionary and RulesScript.is_boss_battle(B["cfg"]):
			R.logm("No ships can return to the field. The battle is lost.", "e")
		else:
			B["withdraw"] = true
			R.logm("No ships can return to the field. Your remaining ships withdraw.", "e")
		R._set_battle_end("loss", "fleet_lost")
	if R.jt(B.get("over")):
		_finish()
		return
	if not restored: _round_capture()
	B["emptyRounds"] = B.get("emptyRounds", 0) + 1
	if _alt: _ai_step_begin()
	else: _i_end_turn()

func _finish() -> void:
	phase = "over"; _queue.clear(); R.emit({"t": "end", "result": R.B["over"]})

# ---------------- issue 1451: round-start snapshots (R378, RULEBOOK 9.18) ----------------
# With round_saves on (campaign battles), the whole rules state is packed the moment each round starts (after the round-start
# ticks, the swarm phase and the round hook, when the player is about to act), including the shared random stream, so a battle
# restored from it plays on with the same dice. The scene writes it to disk later, once the round's animations have settled
# (battle.gd round_save_cb); taking the bytes here keeps what is saved independent of when the scene gets to it.
const SNAP_V := 1            # bump when the snapshot's shape changes: an older snapshot then restarts the fight instead
var round_saves := false
var round_snap := PackedByteArray()   # the newest round start, packed (empty when packing failed: the last good one stays on disk)
var round_snap_size := 0
var round_snap_round := 0             # read without the lock by the scene: which round round_snap holds (0: none)
var round_snap_error := ""
var round_snap_ms := 0.0
static var _fp_cache := ""

func _round_capture() -> void:
	if not round_saves or phase != "player" or R.jt(R.B.get("over")): return
	var t0 := Time.get_ticks_usec()
	if not R.deferred.is_empty():
		round_snap = PackedByteArray(); round_snap_error = "round %d started with deaths still pending" % int(R.B["round"]); return
	var root := {"v": SNAP_V, "run": R.RUN, "B": R.B, "arena": R.ARENA, "cut": R.CUT, "solid": R.SOLID, "tmeta": R.TERRAIN_META, "meta": R.META,
		"uid": R.UID, "ai": R.AI_LEVEL, "rng": R.rng.rng_s, "phase": phase, "queue": _queue, "hexes": _hexes, "alt": _alt,
		"c": [_c_order, _c_i, _c_g, _c_done]}
	var p := Snap.pack(root)
	if p.has("error"):
		round_snap = PackedByteArray(); round_snap_error = str(p["error"]); push_warning("round save skipped: " + round_snap_error); return
	round_snap = p["bytes"]; round_snap_size = int(p["size"]); round_snap_error = ""
	round_snap_round = int(R.B["round"])
	round_snap_ms = (Time.get_ticks_usec() - t0) / 1000.0

# The newest round-start snapshot: {"round", "bytes", "size", "fp", "ms"}, or {} when there is none.
func take_round_snapshot() -> Dictionary:
	_enter()
	var o := {}
	if not round_snap.is_empty():
		o = {"round": round_snap_round, "bytes": round_snap, "size": round_snap_size, "fp": snapshot_fingerprint(), "ms": round_snap_ms}
	_leave(false)
	return o

# Which rules a snapshot belongs to: the snapshot version, the tables and, where the build carries them, the rules sources and the
# build's commit. A snapshot from other rules is not restored (the fight restarts from its pre-battle save instead).
static func snapshot_fingerprint() -> String:
	if _fp_cache != "": return _fp_cache
	var parts := ["snap%d" % SNAP_V]
	for f in ["res://rules/data/tables.json", "res://rules/rules.gd", "res://rules/battle_api.gd", "res://rules/battle_snapshot.gd",
			"res://rules/map_gen.gd", "res://rules/jsm.gd", "res://rules/combat_records.gd", "res://rules/captain_data.gd", "res://rules/derive.gd", "res://rules/tables_loader.gd"]:
		if FileAccess.file_exists(f): parts.append(FileAccess.get_file_as_string(f).md5_text().left(12))
	if FileAccess.file_exists("res://build_info.json"):
		var bi = JSON.parse_string(FileAccess.get_file_as_string("res://build_info.json"))
		if bi is Dictionary: parts.append(str(bi.get("commit", "")))
	_fp_cache = ":".join(PackedStringArray(parts))
	return _fp_cache

# Put back a battle from take_round_snapshot() (after load_rules on a fresh API). Returns "" or why it cannot be restored. The
# restored battle is at the start of its round, the player to act; the scene gets a round and a side event, as at any round start.
func restore_round(bytes: PackedByteArray, size: int, fp: String) -> String:
	_enter()
	if load_error != "":
		_halt("rules tables are broken: " + load_error); _leave(true); return "rules tables are broken: " + load_error
	var e := _i_restore_round(bytes, size, fp)
	var fault := _leave(e.is_empty())
	return fault if e.is_empty() else e
func _i_restore_round(bytes: PackedByteArray, size: int, fp: String) -> String:
	if R == null: return "rules not loaded"
	if fp != snapshot_fingerprint(): return "the snapshot is from other rules"
	var u := Snap.unpack(bytes, size)
	if u.has("error"): return str(u["error"])
	var S = u["root"]
	if not _round_snapshot_has_shape(S): return "the snapshot has the wrong shape"
	# Settle against the decoded board with fresh caches before touching the live battle.
	var board := RulesScript.new()
	board.BW = R.BW; board.BH = R.BH; board.DIRS = R.DIRS; board.BLOCKING = R.BLOCKING
	board.B = S["B"]; board.CUT = S["cut"]
	if board.B.has("locked_blast"):
		var h: Dictionary = board.B["locked_blast"]["center"]
		if not board._onBoard_raw(h["q"], h["r"]):
			return "the snapshot has the wrong shape"
		var hexes: Array = S["hexes"]
		if not hexes.any(func(x): return x is Dictionary and x.get("q") == h["q"] and x.get("r") == h["r"]):
			return "the snapshot has the wrong shape"
	var blocked := board.settleAllFeet()
	if not blocked.is_empty():
		var why := "two-hex ship %s has no legal position" % str(blocked["id"])
		push_warning("round restore refused: " + why)
		return why
	halted = ""
	R.not_ported = ""
	R.RUN = S["run"]; R.B = S["B"]; R.ARENA = S["arena"]; R.CUT = S["cut"]; R.SOLID = S["solid"]; R.TERRAIN_META = S["tmeta"]; R.META = S["meta"]
	R.end_cause = ""
	R.UID = S["uid"]; R.AI_LEVEL = S["ai"]; R.rng.rng_s = int(S["rng"])
	R.deferred = []; R.events.clear(); R.structured_events_q.clear(); R._volleyExtraQ.clear(); R._runfx = null; R._ob.clear()
	phase = str(S["phase"]); _queue = S["queue"]; _hexes = S["hexes"]; _alt = bool(S["alt"])
	_c_order = S["c"][0]; _c_i = int(S["c"][1]); _c_g = int(S["c"][2]); _c_done = S["c"][3]
	round_snap = bytes; round_snap_size = size; round_snap_round = int(R.B["round"]); round_snap_error = ""
	R.emit({"t": "round", "round": int(R.B["round"])})
	_player_handoff(true)
	return ""

func _round_snapshot_has_shape(s: Variant) -> bool:
	# Check what restore reads or installs, including the fields used to settle footprints on the decoded board.
	# A script error even on that scratch board would make _leave halt the live battle.
	if not (s is Dictionary and s.get("v") is int and s["v"] == SNAP_V): return false
	for key in ["B", "run", "arena", "tmeta", "meta"]:
		if not s.get(key) is Dictionary: return false
	for key in ["cut", "solid"]:
		if not s.has(key) or not (s[key] == null or s[key] is Dictionary): return false
	if not (s.get("uid") is int and s.get("rng") is int and s.get("ai") is String): return false
	if not (s.get("phase") is String and s.get("alt") is bool): return false
	if not (s.get("queue") is Array and s.get("hexes") is Array and s.get("c") is Array): return false
	var c: Array = s["c"]
	if not (c.size() == 4 and c[0] is Array and c[1] is int and c[2] is int and c[3] is Array): return false
	var b: Dictionary = s["B"]
	if not (b.get("units") is Array and b.get("terrain") is Dictionary and b.get("cfg") is Dictionary): return false
	if not (b.get("round") is int and b["round"] >= 1 and b.get("side") in ["player", "enemy"]): return false
	if not _finite_number(b.get("emptyRounds", 0)): return false   # the handoff counts on from it
	if not b.get("blast_cancellations", []) is Array: return false
	var shooter_found := not b.has("locked_blast")
	if b.has("locked_blast"):
		var shot = b["locked_blast"]
		if not (shot is Dictionary and shot.get("shooter") is String and not (shot["shooter"] as String).is_empty() and shot.get("due_round") is int and int(shot["due_round"]) >= 1): return false
		if not shot.get("center") is Dictionary: return false
		var center: Dictionary = shot["center"]
		for axis in ["q", "r"]:
			var n = center.get(axis)
			if not _finite_number(n) or floorf(n) != n: return false
	for u in b["units"]:
		if not u is Dictionary: return false
		if R.jt(u.get("dead")) or R.jt(u.get("treeOff")): continue
		if not (u.get("id") is String and u.get("side") is String): return false
		if not shooter_found and u["id"] == b["locked_blast"]["shooter"] and u.get("ab") == "nova" and not R.jt(u.get("fled")) and R.daybreakBoss(u, b["cfg"]): shooter_found = true
		for axis in ["q", "r"]:
			if not _finite_number(u.get(axis)): return false
		if R.hx2(u) and not _finite_number(u.get("facing")): return false
	return shooter_found

# Presentation queries use the same hex line and blocker predicates as combat.
# They return copies and never consume random numbers or change battle state.
func line_blockers(a: Dictionary, b: Dictionary) -> Array:
	_enter()
	var out: Array = []
	# R497 (sol review on PR 2508): a two-hex ship sees from either hex, as combat's los does. A clear pair means no blockers;
	# otherwise the outline follows the shortest pair.
	var fa: Array = _foot_of(a); var fb: Array = _foot_of(b)
	if fa.size() > 1 or fb.size() > 1:
		var best = null; var bd := 1e9
		for x in fa:
			for y in fb:
				if R._los_raw(x, y):
					_leave(false); return out
				var d: float = R.hdist(x, y)
				if d < bd: bd = d; best = [x, y]
		a = best[0]; b = best[1]
	var line: Array = R.hexLine(a, b)
	for i in range(1, line.size() - 1):
		var h = line[i]
		if R.sightBlocked(h.q, h.r):
			out.append({"q": int(h.q), "r": int(h.r), "kind": _blocker_kind(h.q, h.r)})
	_leave(false)
	return out

# Issue 3111 run 2 (Ryan, Dec 6 playtest: "couldnt shoot the pyre barge... blocked by station"): a map hole (station,
# asteroid, moon, hulk, comet) blocks every one of its cells, though it draws as one piece plus loose rocks (2459). The
# whole area of each hole a blocked line crosses, so the board can show what actually blocks. The station map's big station
# (R314, 19 hexes of station terrain) counts as one area too; other single terrain cells: none.
func blocker_area(blockers: Array) -> Array:
	_enter()
	var out: Array = []; var seen := {}
	var terrain: Dictionary = R.B.get("terrain", {})
	var holes: Array = R.B.get("map", {}).get("holes", [])
	for h in blockers:
		var hq := int(h["q"]); var hr := int(h["r"])
		# the station map's big station (R314) is terrain, not a hole: it blocks every hex within 2 of its centre
		if str(R.terr(hq, hr)) == "station" and not seen.has("station"):
			seen["station"] = true
			for k in terrain:
				if str(terrain[k]) != "station": continue
				var qr := String(k).split(",")
				out.append({"q": int(qr[0]), "r": int(qr[1]), "kind": "station"})
			continue
		for hole_idx in holes.size():
			if seen.has(hole_idx): continue
			var hole: Dictionary = holes[hole_idx]
			var cells: Array = hole.get("cells", [])
			var inside := false
			for cell in cells:
				if int(cell[0]) == hq and int(cell[1]) == hr: inside = true; break
			if not inside: continue
			seen[hole_idx] = true
			for cell in cells: out.append({"q": int(cell[0]), "r": int(cell[1]), "kind": str(hole.get("kind", "asteroid"))})
	_leave(false)
	return out

func _foot_of(u: Dictionary) -> Array:
	if bool(u.get("two_hex", false)) or R.hx2(u):
		return R.footAt(u["q"], u["r"], int(u.get("facing", 0)))
	return [{"q": float(u["q"]), "r": float(u["r"])}]

func _blocker_kind(q: int, r: int) -> String:
	var terrain = R.terr(q, r)
	if R.blocks(terrain): return str(terrain)
	for hole in R.B.get("map", {}).get("holes", []):
		for cell in hole.get("cells", []):
			if int(cell[0]) == q and int(cell[1]) == r: return str(hole.get("kind", "asteroid"))
	return "obstacle"

# issue 2464 (RC10): a blocker's word comes from the one terrain words lookup (rules/terrain_words.gd), so the tooltip,
# the terrain key, the firing tooltip and this line name the same thing; the dead star keeps its run name
func _blocker_word(kind: String) -> String:
	if kind == "deadstar":
		return R.dead_star_name(R.RUN, true)
	return TERRAIN_WORDS.noun(R.TB, kind, 1)

func entry_reason(id: String, q: int, r: int) -> String:
	_enter()
	var why := ""
	var u = unit(id)
	if (R.SOLID != null and R.SOLID.has(R.hkey(q, r))) or R.blocks(R.terr(q, r)):
		why = "Blocked by the %s on this hex." % [_blocker_word(_blocker_kind(q, r))]   # Council 29 (issue 1401): no hex numbers on the board
	elif not R.onBoard(q, r):
		why = "Outside the playable area."
	elif u != null:
		var occupant = R.unitAt(q, r)
		if occupant != null and occupant != u: why = "Occupied by %s." % str(occupant.get("name", "another ship"))
		elif R.jt(u.get("activated")): why = "This ship has already acted this round."
		elif R.jt(u.get("braced")): why = "This ship is braced."
		elif R.postFireMp(u) <= 0: why = "No movement left for this ship."
		elif R.hx2(u): why = "No route within the movement left with room for both hexes, including turns and terrain costs."   # R497
		else: why = "No route within the movement left, including turns and terrain costs."
	_leave(false)
	return why
