extends RefCounted

const PreviewOp = preload("res://campaign/preview_op.gd")
const CombatRecords = preload("res://rules/combat_records.gd")
const CaptainData = preload("res://rules/captain_data.gd")
const SaveRename = preload("res://campaign/save_rename.gd")   # R589, R590: the Wave 3 Hunter key and faction id renames for old saves
const FactionIds = preload("res://rules/faction_ids.gd")   # R590: game ids here; portrait and arc ids keep the old stems
const HullAvailability = preload("res://rules/hull_availability.gd")
const TablesLoader = preload("res://rules/tables_loader.gd")
const Derive = preload("res://rules/derive.gd")
const Words = preload("res://rules/words.gd")   # issue 4093: hull_text and ship_with_article live there; the forwards below keep every caller
# Voidsworn campaign (G3): the rules of a run and its screen flow, a GDScript port of the browser game's core.js (run parts),
# campaign_run.js, campaign_meta.js and campaign3d.js (the root game files). Same names, same order, same maths as the JS.
#
# How the screens work: every place the JS calls show(html) or modal(html), this port calls page()/modal() with a screen kind,
# the data the screen needs and its buttons, in the same order as the browser's buttons: [act, arg, enabled]. The Godot UI
# (godot/ui/campaign/) draws the current page and modal; a click (or a bot, or a test) calls act(name, arg). Nothing else
# changes campaign state, so every choice in a run can be made by a function call.
#
# Parity: test/parity_campaign.gd plays the same seeded runs as the JS (test/node/golden_campaign.js) and compares the state
# after every click. Battles go through one function, start_battle(), which uses the stub battle until real battles are hooked in.

signal changed            # the page or the modal changed
signal battle_requested   # a battle page is up (external mode): the battle side reads pending_battle and calls finish_battle()
signal fleet_results(lost: bool, ranked_up: bool)  # one report per settled battle, never on a reopened reward panel

const BattleAPI = preload("res://rules/battle_api.gd")   # the rules are reached only through the battle API (rules/API.md)
const Snap = BattleAPI.Snap   # packs a battle with its run, keeping every ship shared between the two
const JSM = BattleAPI.JSM   # shared JS maths and PRNG algorithm, with a separate stream per campaign
const MK_STEP: float = BattleAPI.RulesScript.MK_STEP   # issue 4049 Package 2A: one Mark step for hull, shields and damage (rules.gd owns it)
const TABLES_PATH := "res://campaign/data/campaign_tables.json"

# ---------------- tables ----------------
var TB: Dictionary = {}
var W_; var HULLS; var FACTIONS; var MODULES; var PERKS; var RELICS; var ADMIRALS; var RANKS; var RANK_XP; var PATRONS; var BOONS
var BOON_FX; var BOON_D; var BOON_NEED; var RARITY; var ASPECTS; var HEAT; var HULL_VARIANTS; var MASTERY_PERKS; var LINEAGE_XP; var LINEAGE_TREES; var TREE_FX; var CAPSTONE_MASTERY_PERKS; var CAPSTONE_MASTERY_FX; var MASTERY_I_FX
var FAVOUR_TIERS; var SECTOR_CONDS; var SECTOR_POOL; var EVENTS; var CAPTAINS; var SHIP_NAMES; var MORE_SHIP_NAMES; var FNAMES
var MOD_NEED; var MOD_NAMES; var RELIC_NAMES; var RUN_WORD; var ENCOUNTERS; var ENC_POOL; var ENC_SPECIAL; var REGIONS; var FAC_REGION
var REGION_BIOME; var ROCK_KINDS; var DEEP_MAPS; var FAC_MAP; var BEVENTS; var KILL_CAUSES; var FAC_WNAMES; var FAC_WTRAIT; var WTRAITS
var ABILITIES; var ARC_NAME; var NODE_INFO; var NODE_MODS; var ARCHETYPES; var SHAPES; var REWARD_DEF; var MAP_NAME; var WIN_TITLE; var REWARD_FACE; var RELIC_CARDS
var LEGACY; var CMD_TEXT; var CAUSE_WORD; var RUN_FACTIONS
var HUNTER_TRAITS; var HUNTER_PERSONA; var HUNTER_FAC; var HUNTER_ADAPT_FAC; var HUNTER_LINES; var HUNTER_BEAT_WORD; var ARC_VARIANT; var HUNTER_VOICE; var HUNTER_BEAT_COUNTER
var HUNTER_WEAK; var HUNTER_ADAPT; var HUNTER_CLOCK; var FAC_VERBS; var WING_PERKS; var WING_XP; var EVENT_FALLBACK; var FAC_GATES; var KIND_WORD; var CINDER_PRIZES; var CINDER_FIRST_RUN

# ---------------- state ----------------
var META: Dictionary = {}
var RUN = null          # the run (Dictionary) or null
var SAVED_RUN = null    # the last saved copy of the run
var _broken_run := false
var _aspect_setup: Dictionary = {}   # the offer and launch RNG while the flagship choice is pending
# Issue 1451 (R378): the battle in progress, saved at the start of its newest round: {"node", "round", "fp", "size", "data"} (data:
# the rules snapshot, base64), or null. It belongs with SAVED_RUN (the last checkpoint, usually the map before the stop; kept as the fallback) and clears
# when the battle is settled. Continue resumes that round when the snapshot fits the game's rules (battle_restore).
# Issue 4590: once the fight is decided it holds the finished battle and an "outcome" instead, and Continue settles that result.
var saved_battle = null
# R589: what the Wave 3 Hunter key rename moved on the last load (SaveRename); empty for any save written since.
# A round snapshot from an older build is refused by its fingerprint, so only the checkpoint run needs the rename.
var last_load_renamed: Array = []
# R589: the pre-Wave-3 backups persist_load could not write, one per save file (SaveRename.pending_key -> {"save", "bak",
# "src", "text"}). While one is pending every write to that file retries it first and is refused if it still fails, so the
# original is never rotated away (SaveRename.pending_backup_ready). An entry leaves only once its backup is on disk: a later
# load of the same file (even one that fails) or of another file never drops it (PR 4072 round 3).
var _pre_wave3_backups: Dictionary = {}
var battle_restore: Callable = Callable()   # external mode: battle_restore(saved_battle) -> {"B", "run"} or {"error"}
var saved_in_yard := true   # issue 1175: the save was taken inside a shipyard (Continue reopens it); old saves count as in the yard
var B = null            # the battle in progress (the stub's, or the rules' B handed back by finish_battle)
var UID := 1
var W: Dictionary = {}  # the JS window._* transients: rewardCfg, rw, relicChoice, wrecks, boonOffer, modOffer, aspOffer
var promote_after: Callable = Callable()
var cur_event = null
# Story arcs (godot/story/README.md "Story arcs"): a faction arc card at the start of each sector, drawn by the event screen.
# Issue 1990 run 3: ON, so the beat 3 choices Ryan kept (Pick Sheet, Nov 24 2026) are reached through the outlines.md beats
# 1 and 2 (godot/story/data/arcs/<fac>.json). Only a host that binds story arcs shows cards, so the sims
# and campaign parity run unchanged. Set false to hide beats 1 and 2 again; beat 3 then offers its fallback choices.
var arcs_on := true
var arc_source = null    # Callable(beat 1..3) -> event-shaped card (story.arc_beat), {} when the faction has no arc file
var arc_chose_cb = null  # Callable(card, key) (story.arc_chose), after the campaign applied the choice
var arc_end_cb = null    # Callable(won) (story.arc_end), at the end of a run whose beat 3 was played
var yard_node = null
var picked_admiral := "vex"
var picked_faction := "sunward"
var run_opt := {"alt": false, "cmdAlt": false, "heat": []}
var map_trial_choice := false
var prog_tab := "variants"
var page := {"kind": "none", "data": {}, "acts": []}
var modal_d = null       # {kind, data, acts} or null
var toasts: Array = []   # messages for the UI to show (and clear)
var ended := false       # endRun ran (the end screen is up)
var battle_mode := "stub"   # "stub": act("battle", outcome) resolves fights; "external": the battle scene plays them
var pending_battle = null   # external mode: the battle config waiting for the battle scene
var fixed_clock := false    # the parity harness pins the clock to 0, like the JS harness pins Date.now()
var persist_on := false     # write the save file on every save (the game); the harness keeps saves in memory
var teaching_tips := false  # supplied by the host; bots and parity leave it off
const SAVE_PATH := "user://voidsworn_campaign.json"
const LEGACY_PLAYTIME_CAP_MS := 6.0 * 3600000.0   # 6-hour sanity guard on legacy wall-clock t0 fallback (issue 4388)
var save_path := SAVE_PATH
var tel_log: Array = []     # a slim run log (events only), kept with the save; not part of parity
var run_active_ms: float = 0.0    # active focused playtime for the live run, outside RUN/SAVED_RUN/META (issue 4388)
var _run_active_tag: String = ""
var _run_active_state: String = ""   # "" untracked/fixed_clock, "known" tracked >= 0 ms, "unknown" >6h legacy or mismatched tag

static func _active_run_tag(r) -> String:
	if not (r is Dictionary): return ""
	var sd = r.get("seed")
	var t0 = r.get("t0")
	var sd_s := str(sd) if sd is int else (str(int(round(sd))) if sd is float else str(sd if sd != null else ""))
	var t0_s := str(t0) if t0 is int else (str(int(round(t0))) if t0 is float else str(t0 if t0 != null else ""))
	return sd_s + ":" + t0_s

func tick_active_play(dt: float) -> void:
	if RUN == null or fixed_clock or dt <= 0.0: return
	var tag := _active_run_tag(RUN)
	if tag != _run_active_tag:
		run_active_ms = 0.0
		_run_active_tag = tag
		_run_active_state = "known"
	elif _run_active_state == "unknown":
		return
	elif _run_active_state == "":
		_run_active_state = "known"
	run_active_ms += clampf(dt, 0.0, 1.0) * 1000.0

# ======================= setup =======================
# load_tables requires these keys in the merged Godot rules and campaign tables.
# After editing either JSON file, run res://rules/tools/reseal_tables.gd.
const REQUIRED_TABLES = ["ABILITIES", "ADMIRALS", "ARCHETYPES", "ARC_NAME", "ARC_VARIANT", "ASPECTS", "BEVENTS", "BOONS", "BOON_D", "BOON_FX", "BOON_NEED", "BOSS_DMG", "BOSS_ENC", "BOSS_FAC", "BOSS_SCALE", "CAPTAINS", "CAUSE_WORD", "CINDER_FIRST_RUN", "CINDER_PRIZES", "CMD_TEXT", "CORE_EAT_FX", "CORE_EAT_HULL", "DEEP_MAPS", "ENCOUNTERS", "ENC_POOL", "ENC_SPECIAL", "EVENTS", "EVENT_FALLBACK", "FACTIONS", "FAC_GATES", "FAC_MAP", "FAC_REGION", "FAC_VERBS", "FAC_WNAMES", "FAC_WTRAIT", "FAVOUR_TIERS", "FNAMES", "FX_CAPS", "HEAT", "HULLS", "HULL_VARIANTS", "KILL_CAUSES", "KIND_WORD", "LEGACY", "MAP_NAME", "MASTERY_PERKS", "LINEAGE_XP", "LINEAGE_TREES", "CAPSTONE_MASTERY_PERKS", "CAPSTONE_MASTERY_FX", "MASTERY_I_FX", "MK_TRAITS", "MODULES", "MOD_NAMES", "MOD_NEED", "MORE_SHIP_NAMES", "HUNTER_ADAPT", "HUNTER_ADAPT_FAC", "HUNTER_BEAT_WORD", "HUNTER_CLOCK", "HUNTER_FAC", "HUNTER_LINES", "HUNTER_PERSONA", "HUNTER_TRAITS", "HUNTER_VOICE", "HUNTER_WEAK", "NODE_INFO", "NODE_MODS", "PATRONS", "PERKS", "RAMP", "RANKS", "RANK_XP", "RARITY", "REGIONS", "REGION_BIOME", "RELICS", "RELIC_CARDS", "RELIC_NAMES", "REWARD_DEF", "REWARD_FACE", "ROCK_KINDS", "RUN_FACTIONS", "RUN_WORD", "SECTOR_CONDS", "SECTOR_POOL", "SHAPES", "SHIP_NAMES", "TREE_FX", "W", "WING_PERKS", "WING_XP", "WIN_TITLE", "WTRAITS", "LATE_SHOP", "CULLET", "BIO_KILL"]
func load_tables(path: String = TABLES_PATH, rules_path: String = TablesLoader.RULES_TABLES_PATH) -> String:
	flush_async_saves()
	var res := TablesLoader.load_campaign_merged(path, rules_path, REQUIRED_TABLES)
	if not bool(res["ok"]): return str(res["error"])
	TB = res["tables"]
	W_ = TB.W; HULLS = TB.HULLS; MODULES = TB.MODULES; PERKS = TB.PERKS; RELICS = TB.RELICS; ADMIRALS = TB.ADMIRALS
	FACTIONS = HullAvailability.live_factions(TB.FACTIONS, HULLS)
	RANKS = TB.RANKS; RANK_XP = TB.RANK_XP; PATRONS = TB.PATRONS; BOONS = TB.BOONS; BOON_FX = TB.BOON_FX; BOON_D = TB.BOON_D; BOON_NEED = TB.BOON_NEED
	RARITY = TB.RARITY; ASPECTS = TB.ASPECTS; HEAT = TB.HEAT; HULL_VARIANTS = TB.HULL_VARIANTS; MASTERY_PERKS = TB.MASTERY_PERKS; LINEAGE_XP = TB.LINEAGE_XP; LINEAGE_TREES = TB.LINEAGE_TREES; TREE_FX = TB.TREE_FX
	CAPSTONE_MASTERY_PERKS = TB.CAPSTONE_MASTERY_PERKS; CAPSTONE_MASTERY_FX = TB.CAPSTONE_MASTERY_FX; MASTERY_I_FX = TB.MASTERY_I_FX
	FAVOUR_TIERS = TB.FAVOUR_TIERS; SECTOR_CONDS = TB.SECTOR_CONDS; SECTOR_POOL = TB.SECTOR_POOL; EVENTS = TB.EVENTS; CAPTAINS = TB.CAPTAINS
	SHIP_NAMES = TB.SHIP_NAMES; MORE_SHIP_NAMES = TB.MORE_SHIP_NAMES; FNAMES = TB.FNAMES; MOD_NEED = TB.MOD_NEED; MOD_NAMES = TB.MOD_NAMES
	RELIC_NAMES = TB.RELIC_NAMES; RUN_WORD = TB.RUN_WORD; ENCOUNTERS = TB.ENCOUNTERS; ENC_POOL = TB.ENC_POOL; ENC_SPECIAL = TB.ENC_SPECIAL
	REGIONS = TB.REGIONS; FAC_REGION = TB.FAC_REGION; REGION_BIOME = TB.REGION_BIOME; ROCK_KINDS = TB.ROCK_KINDS; DEEP_MAPS = TB.DEEP_MAPS
	FAC_MAP = TB.FAC_MAP; BEVENTS = TB.BEVENTS; KILL_CAUSES = TB.KILL_CAUSES; FAC_WNAMES = TB.FAC_WNAMES; FAC_WTRAIT = TB.FAC_WTRAIT; WTRAITS = TB.WTRAITS
	ABILITIES = TB.ABILITIES; ARC_NAME = TB.ARC_NAME; NODE_INFO = TB.NODE_INFO; NODE_MODS = TB.NODE_MODS; ARCHETYPES = TB.ARCHETYPES; SHAPES = TB.SHAPES
	REWARD_DEF = TB.REWARD_DEF; MAP_NAME = TB.MAP_NAME; WIN_TITLE = TB.WIN_TITLE; LEGACY = TB.LEGACY; CMD_TEXT = TB.CMD_TEXT; CAUSE_WORD = TB.CAUSE_WORD
	RUN_FACTIONS = TB.RUN_FACTIONS; REWARD_FACE = TB.REWARD_FACE; RELIC_CARDS = TB.RELIC_CARDS
	HUNTER_TRAITS = TB.HUNTER_TRAITS; HUNTER_PERSONA = TB.HUNTER_PERSONA; HUNTER_FAC = TB.HUNTER_FAC; HUNTER_ADAPT_FAC = TB.HUNTER_ADAPT_FAC; HUNTER_LINES = TB.HUNTER_LINES; HUNTER_BEAT_WORD = TB.HUNTER_BEAT_WORD; ARC_VARIANT = TB.ARC_VARIANT; HUNTER_VOICE = TB.HUNTER_VOICE; HUNTER_BEAT_COUNTER = TB.HUNTER_BEAT_COUNTER
	HUNTER_WEAK = TB.HUNTER_WEAK; HUNTER_ADAPT = TB.HUNTER_ADAPT; HUNTER_CLOCK = TB.HUNTER_CLOCK; FAC_VERBS = TB.FAC_VERBS; WING_PERKS = TB.WING_PERKS; WING_XP = TB.WING_XP
	EVENT_FALLBACK = TB.EVENT_FALLBACK; FAC_GATES = TB.FAC_GATES; KIND_WORD = TB.KIND_WORD
	CINDER_PRIZES = TB.CINDER_PRIZES; CINDER_FIRST_RUN = TB.CINDER_FIRST_RUN   # R78 Q9: captured Hegemony and Eclipse hulls at the Crusade yards from run 3
	META = defaultMeta(); META["backfilled"] = 1; META["wonFix41"] = 1   # a fresh Godot profile has no browser history to back-fill
	return ""
# Issue 4477: the player may type a name that looks like an encoded number ("#d:Dawn"), so the save writes any text that starts
# with "#" behind this mark. The name dialog strips square brackets, so no typed name in an older save can start with it.
const TEXT_MARK := "#[text]"
# Reads a save. Sealed tables keep their own decoder (TablesLoader.decode).
static func _dec(v):
	if v is Dictionary:
		var o := {}
		for k in v:
			if v[k] != null: o[k] = _dec(v[k])   # _enc never writes an empty key, so one in a file is damage (issue 4690)
		return o
	if v is Array:
		var a := []
		for x in v: a.append(_dec(x))
		return a
	if v is String and v.begins_with("#"):
		if v.begins_with(TEXT_MARK): return v.substr(TEXT_MARK.length())
		# Older saves wrote such text bare. Only "#d:" and all 16 digits is a number there.
		if v.begins_with("#d:") and v.length() == 19 and v.substr(3).is_valid_hex_number(): return TablesLoader.decode(v)
	return v

# ======================= JS helpers =======================
static func jt(x) -> bool: # JS truthiness
	if x == null: return false
	match typeof(x):
		TYPE_BOOL: return x
		TYPE_INT: return x != 0
		TYPE_FLOAT: return x != 0.0 and not is_nan(x)
		TYPE_STRING: return x != ""
	return true
func z0(x) -> Variant: return x if jt(x) else 0
func or_(a, b) -> Variant: return a if jt(a) else b
var rng := JSM.RandomStream.new()
func seed_rng(seed: int) -> void: rng.rnd_seed(seed)
func rnd() -> float: return rng.rnd()
func ri(a, b) -> float: return float(a) + floor(rnd() * (float(b) - float(a) + 1.0))
func pick(a: Array) -> Variant:
	var i = int(floor(rnd() * a.size()))
	return a[i] if i < a.size() else null
func shuffle(a: Array) -> Array:
	var i = a.size() - 1
	while i > 0:
		var j = int(floor(rnd() * (i + 1))); var t = a[i]; a[i] = a[j]; a[j] = t
		i -= 1
	return a
func clampv(v, a, b) -> float: return max(float(a), min(float(b), float(v)))
func jsround(x) -> float: return JSM.jsround(float(x))
func ssort(a: Array, cmp: Callable) -> Array: return JSM.ssort(a, cmp)
func keys(d: Dictionary) -> Array: return d.keys()
func clone(v) -> Variant: return v.duplicate(true) if (v is Dictionary or v is Array) else v
func now_ms() -> float: return 0.0 if fixed_clock else floor(Time.get_unix_time_from_system() * 1000.0)
func b36(n: int) -> String:
	if n == 0: return "0"
	var s = ""; var d = "0123456789abcdefghijklmnopqrstuvwxyz"
	while n > 0:
		s = d[n % 36] + s; n = n / 36
	return s
func new_id() -> String:
	var id = "x" + b36(int(now_ms())) + str(UID); UID += 1; return id
func roman(n) -> String:
	var r = ["", "I", "II", "III", "IV"]; var i = int(n)
	return r[i] if i >= 0 and i < r.size() else str(i)
func pct(n) -> String: return str(int(jsround(float(n) * 100.0))) + "%"
func numstr(n) -> String: # a JS number as the browser prints it in text
	var f = float(n)
	if f == floor(f) and absf(f) < 1e15: return str(int(f))
	return str(f)
static func hull_text(n) -> String: return Words.hull_text(n)   # issue 4093: rules/words.gd owns it (issue 932)
static func ship_with_article(ship_name: String, sentence_start := false) -> String: return Words.ship_with_article(ship_name, sentence_start)
static func ship_bare(ship_name: String) -> String: # after "a fresh": no article, and a leading "The" dropped (issue 1551)
	return ship_name.substr(4) if ship_name.to_lower().begins_with("the ") else ship_name
func toast(msg: String) -> void: toasts.append(msg)
func tel(ev: String, d: Dictionary = {}) -> void:
	var e = {"t": now_ms(), "ev": ev, "sector": RUN["sector"] if RUN != null else 0}
	for k in d.keys(): e[k] = d[k]
	tel_log.append(e)
	if tel_log.size() > 600: tel_log = tel_log.slice(tel_log.size() - 600)
# F1 play log (feel pass; announced in contrib/opus/compute/port_notes.md): the battle scene hands over one entry per battle
# with every player activation (scenes/battle/play_log.gd); only the newest 40 battles keep their activations (save size)
func tel_battle(pl: Dictionary) -> void:
	tel("battle_play", pl)
	var n = 0
	for i in range(tel_log.size() - 1, -1, -1):
		if tel_log[i].get("ev") == "battle_play":
			n += 1
			if n > 40: tel_log[i].erase("acts")
func unknown_id(_kind, _id) -> Variant: return null

# ======================= screens (the JS show/modal) =======================
func show_page(kind: String, data: Dictionary, acts: Array) -> void:
	modal_d = null; page = {"kind": kind, "data": data, "acts": acts}; changed.emit()
func show_modal(kind: String, data: Dictionary, acts: Array) -> void:
	modal_d = {"kind": kind, "data": data, "acts": acts}; changed.emit()
func close_modal() -> void:
	if save_failure_open():
		_show_save_failure()
		return
	modal_d = null; changed.emit()
func screen_acts() -> Array: return modal_d["acts"] if modal_d != null else page["acts"]
func A(list: Array, act: String, arg = "", on: bool = true) -> void: list.append([act, str(arg), 1 if on else 0])

# ======================= data.js helpers =======================
func wName(fac, id) -> Variant:
	return Derive.w_name(fac, id, FAC_WNAMES, W_)
# B3 roster gates: what a faction cannot field (Corsairs and lance weapons, Chorus and steel hulls). Returns the reason, or null.
func factionGate(fac, tpl) -> Variant:
	var h = HULLS.get(tpl) if tpl != null else null
	if h == null: return null
	if fac == "chorus" and h.get("fac") != "chorus":
		return "The Chorus cannot crew steel hulls."
	var G = FAC_GATES.get(fac) if fac != null else null
	if G == null: return null
	if jt(G.get("noKind")):
		for e in h["w"]:
			if W_.has(e[0]) and G["noKind"].has(W_[e[0]].get("k")): return G["d"]
	return null
# R78 Q9 (issue 41): from run 3 the Crusade's Cinder Line yards sell captured Hegemony and Eclipse hulls, links ripped
# out, at Crusade prices. A 'ripped' ship loses the Hegemony sync and Eclipse Archive restore in battle (rules.gd).
func cinderOpen() -> bool:
	return RUN != null and RUN.get("fac") == "sunward" and META != null and META.get("stats") != null and int(z0(META["stats"].get("runs"))) >= int(z0(CINDER_FIRST_RUN))
# the price of a captured hull at the Cinder Line yards: the Crusade's own ladder (base cost before the owner's faction
# pricing, times the Crusade class price), then the yard price multiplier, like any other hull for sale there.
# Issue 4564: a Flare has half again a Harrow's guns, so its base is its full value, not its price before the Eclipse markup.
const CINDER_FULL_VALUE := ["d_jackal"]
func capturedHullPrice(t: Dictionary) -> float:
	var full: bool = CINDER_FULL_VALUE.any(func(h): return is_same(HULLS.get(h), t))
	var base = float(t["cost0"]) if t.get("cost0") != null and not full else (float(t["val"]) if t.get("val") != null else float(t["cost"]))   # issue 1354: val is the price before the shop discount
	var ladder = (TB.FAC_PRICE["sunward"].get(t.get("cls")) if jt(TB.FAC_PRICE.get("sunward")) else null)
	var disc = float(TB.SHOP_DISCOUNT["sunward"])   # issue 1384: the Crusade's own hulls carry the shop discount, so a captured hull does too
	return jsround(jsround(jsround(base * (float(ladder) if ladder != null else 1.0) / 5.0) * 5.0 * disc / 5.0) * 5.0 * priceMult())
# R78 Q9 (Board call, Nov 15): the captured draw is gated by the same class unlocks as normal stock (legacyHullOn, so
# the playtest switch keeps working), so a captured battleship waits for u_battleship like the Cathedral.
func cinderPool() -> Array:
	var out := []
	for h in CINDER_PRIZES:
		var cl = HULLS[h].get("cls")
		if cl == "Carrier" and not legacyHullOn("u_carrier"): continue
		if cl == "Battleship" and not legacyHullOn("u_battleship"): continue
		if cl == "Dreadnought" and not legacyHullOn("u_dread"): continue
		out.append(h)
	return out
func trait_fx(tk: String, w: Dictionary) -> void: # canonical weapon trait effects in godot/rules/derive.gd (issue 4099)
	Derive.trait_fx(tk, w)
func nameWeapons(fac, list: Array) -> Array:
	return Derive.name_weapons(fac, list, FAC_WNAMES, FAC_WTRAIT, W_, WTRAITS)

# ======================= core.js: persistence =======================
const SAVE_VERSION := 2
func defaultMeta() -> Dictionary:
	return {"v": SAVE_VERSION, "renown": 0, "unlocked": {}, "admirals": {"vex": true}, "fallen": [], "stats": {"runs": 0, "best": 0, "wins": 0}, "opts": {}, "tel": [], "updated": 0,
		"mastery": {}, "favour": {}, "variants": {}, "heatBest": {}}
# Issue 4049 Package 2A: Legacy unlocks retired from the screen. An old profile that bought one gets its renown back once and
# loses the unlock (War chest II and III fold into the single War chest; Recovery crews is cut).
const RETIRED_LEGACY := {"chest2": 40, "chest3": 65, "salvagers": 40}
const WAR_CHEST := 150   # the single War chest's starting credits (biomass for the Chorus)
# Issue 4049 Package 2A: one mastery bar per admiral. Benched admirals of the flown faction take this flat share of a run's
# mastery XP; there is no heir to name and no shadow pool to bank.
const BENCH_SHARE := 0.25
func _pay_shadow_pool(m: Dictionary, fac, amount) -> void:
	if not (amount is int or amount is float) or not is_finite(amount) or amount <= 0: return
	# Share the bank evenly. Pay admirals nearest their cap first so their
	# unused share goes to the others without lowering existing XP.
	var ids := benchAdmirals(fac, "")
	var room := {}
	for id in ids:
		room[id] = maxf(0.0, masteryXPCap(id, m) - masteryXP(id, m))
	ids.sort_custom(func(a, b): return room[a] < room[b])
	var left := float(amount)
	for i in ids.size():
		var id = ids[i]
		var gain := minf(room[id], left / (ids.size() - i))
		if gain > 0.0: m["mastery"][id] = masteryXP(id, m) + gain
		left -= gain

func _migrate_package_2a_meta(m: Dictionary) -> void:
	var bank = m.get("shadowPool")
	if bank is Dictionary:
		for fac in bank: _pay_shadow_pool(m, fac, bank[fac])
	m.erase("heirs"); m.erase("shadowPool")
	var unlocked = m.get("unlocked")
	if not (unlocked is Dictionary): return
	var refund := 0.0
	for id in RETIRED_LEGACY:
		if jt(unlocked.get(id)):
			refund += float(RETIRED_LEGACY[id])
			unlocked.erase(id)
	if refund > 0.0: m["renown"] = float(z0(m.get("renown"))) + refund
# The browser's mastery and favour back-fill of old run logs (backfilled, wonFix41) is not carried: a Godot profile never had a
# browser log (R33: old saves are not migrated). The loss back-fill is carried: a Godot profile saved before the Heat gate still
# has its run log, and Heat must open on the next load.
# R590: `renamed` collects one line per container whose old faction ids moved (persist_load backs the save up once).
func migrateMeta(m: Dictionary, log: Array = [], renamed: Array = []) -> Dictionary:
	SaveRename.faction_meta(m, renamed)   # R590 first: unlocked, heatBest, stats.wonFacs, fallen captains, opts, telemetry
	SaveRename.hunter_meta(m, renamed)   # R589: the Wave 3 key rename (META holds no Hunter key today)
	_mend(m, META_SHAPE)
	var d = defaultMeta()
	for k in d.keys():
		if k != "v" and m.get(k) == null: m[k] = d[k]
	if not (m["stats"] is Dictionary): m["stats"] = d["stats"]
	for k in d["stats"].keys():
		var v = m["stats"].get(k)
		if not (v is int or v is float): m["stats"][k] = z0(d["stats"][k])
	# #246: a profile that lost runs before the Heat gate has no loss count. Count the run_end entries that were
	# neither a win nor abandoned, so Heat opens on the next load. Only written when above 0, so old fixtures stay unchanged.
	if not (m["stats"].get("losses") is int or m["stats"].get("losses") is float):
		var losses = 0
		var entries = log if log.size() > 0 else (m.get("tel") if m.get("tel") is Array else [])
		for e in entries:
			if e is Dictionary and e.get("ev") == "run_end" and not jt(e.get("victory")) and not jt(e.get("abandoned")): losses += 1
		if losses > 0: m["stats"]["losses"] = losses
	if not jt(m.get("v")) or float(m["v"]) < 2:
		m["opts"] = or_(m.get("opts"), {}); m["tel"] = or_(m.get("tel"), []); m["v"] = 2
	for k in ["mastery", "favour", "variants", "heatBest"]: m[k] = or_(m.get(k), {})
	if not jt(m.get("backfilled")): m["backfilled"] = 1
	if not jt(m.get("wonFix41")): m["wonFix41"] = 1
	m["fallen"] = _migrate_fallen(m["fallen"], "sunward", "hall")
	_migrate_package_2a_meta(m)
	return m
# R589, R590: `renamed` collects one line per Hunter key, and per container of old faction ids, the Wave 3 renames moved
# (persist_load backs the old save up once when any did).
# Old content can also be nested in yard stock, held offers and pending rewards.
# Migrate IDs before validation, including stocked yards and pending offers.
# A player can name a captain or a ship "locker".
func _migrate_close_action(value, field := "") -> void:
	if value is Dictionary:
		for key in value:
			var item = value[key]
			if item is String:
				if key in ["id", "mod", "module"] and item == "locker": value[key] = "impact_bracing"
				elif key in ["id", "boon", "giftBoon"] and item == "h_board": value[key] = "h_carapace"
				elif key == "r" and item == "derelictBoard": value[key] = "derelictProbe"
			else: _migrate_close_action(item, str(key))
	elif value is Array:
		for i in value.size():
			if value[i] is String:
				if field in ["inventory", "mods", "modOffer"] and value[i] == "locker": value[i] = "impact_bracing"
			else: _migrate_close_action(value[i], field)

func _migrate_hunter_orders(n) -> void:
	if not n is Dictionary: return
	for k in ["weak", "revealed", "traits", "lessons"]:
		if n.get(k) is Array:
			n[k] = n[k].filter(func(x): return x.get("w") != "board" if x is Dictionary else x not in ["board", "boarders"])
	for k in ["seen", "adaptSeen"]:
		if n.get(k) is Dictionary:
			n[k].erase("board")
			for key in n[k]:
				var record = n[k][key]
				if record is Dictionary: record.erase("board")
				elif record is Array: n[k][key] = record.filter(func(order): return order != "board")
	for k in ["beat", "last_beat"]:
		if n.get(k) == "board": n.erase(k)

func _settle_old_prizes(run: Dictionary, reward: Dictionary) -> void:
	if reward.get("stage") == "prize":
		var amount := 0.0
		if reward.get("prizes") is Array:
			for item in reward["prizes"]:
				if item is Dictionary and HULLS.has(item.get("tpl")): amount += shipScrapValue(item["tpl"])
		if amount > 0:
			_add_currency(amount, run)
			if not reward.get("victory") is Dictionary: reward["victory"] = {}
			var receipt = reward["victory"]
			receipt["extra"] = (str(receipt.get("extra", "")) + " Recovered hulls: +%d %s." % [amount, "biomass" if run.get("fac") == "chorus" else "credits"]).strip_edges()
		reward["stage"] = "salvage" if reward.get("wrecks") is Array and not reward["wrecks"].is_empty() else "victory"
	reward.erase("prizes")
	reward.erase("prizeSel")

# Issue 4690: a damaged save can hold any kind of value anywhere. These shapes are what the campaign reads without asking first:
# 0.0 a number (not NaN or infinite), "" a text, false a flag, [] any list, {} any record, [x] a list of x, {"key": x} a record whose
# named keys hold x, with "*" for every key. What does not fit is dropped on load, before anything reads it, and the usual default
# stands in. The map's stops and lines are the exception: saneRun has judged them, and a run without them goes to the recovery window.
const HUNTER_SHAPE := {"fac": "", "name": "", "title": "", "persona": "", "traits": [""], "weak": [""], "revealed": [""], "adapt": [""], "scarKinds": [""],
	"epithets": [""], "signatures": [""], "lessons": [], "seen": {"*": 0.0}, "adaptSector": 0.0, "met": 0.0, "beaten": 0.0, "scars": 0.0, "fed": 0.0,
	"riches": 0.0, "loot": 0.0, "honed": 0.0, "clock": 0.0}
const STOP_SHAPE := {"col": 0.0, "row": 0.0, "n": 0.0, "y": 0.0, "seed": 0.0, "enc": "", "shape": "", "map": "", "arch": "", "mod": "", "evId": "", "hunterEvent": "",
	"evState": {}, "evSeed": 0.0, "queuedEv": {"evId": "", "state": {}, "seed": 0.0}, "relicOffer": [""], "rw": {"k": "", "p": "", "min": 0.0},
	"stock": {"hulls": [""], "mods": [], "sold": [0.0], "cap": [""], "late": {"relics": [""], "bought": [""]}}}
const RUN_SHAPE := {"v": 0.0, "t0": 0.0, "cpCap": 0.0, "mastery": 0.0, "reinf": 0.0, "verbUsed": 0.0, "verbNext": "", "boonRerolls": 0.0, "lateCp": 0.0,
	"encounterCurve": 0.0, "teachingGate": false, "teachingBattleBase": 0.0, "mapTrial": false, "storyLegacy": false, "flagUid": "", "inYard": "", "eatenCore": "",
	"stats": {"battles": 0.0, "elites": 0.0, "bosses": 0.0, "kills": 0.0, "lost": 0.0}, "flags": {}, "storyNext": {"overfeed": 0.0}, "coreSync": {"*": 0.0},
	"cores": [""], "fleet": [{"uid": "", "tpl": "", "mk": 0.0, "corePaid": 0.0, "purchasePaid": 0.0}], "boons": [{"r": 0.0}], "eventQueue": [{"afterStops": 0.0}],
	"hunterAssign": [], "hunterClock": 0.0, "hunterEscapes": 0.0, "hunter": HUNTER_SHAPE, "hunters": {"*": HUNTER_SHAPE},
	"lineage": {"id": "", "picks": [""], "mastery": 0.0}, "map": {"region": "", "cond": "", "biome": {}, "cols": [[STOP_SHAPE]]},
	"reward": {"kind": "", "stage": "", "node": "", "rw": {"k": "", "p": "", "min": 0.0, "hunter": false}, "boonOffer": [{"r": 0.0}],
		"wrecks": [{"tpl": "", "name": "", "yield": {"cred": 0.0}}], "victory": {"summary": {}, "credits": 0.0, "extra": ""}, "summary": {}}}
const META_SHAPE := {"v": 0.0, "renown": 0.0, "mastery": {"*": 0.0}, "favour": {"*": 0.0}, "heatBest": {"*": 0.0},
	"stats": {"runs": 0.0, "best": 0.0, "wins": 0.0, "losses": 0.0, "finishedRuns": 0.0, "wonFacs": [""]}}
const SAVE_SHAPE := {"storyGuard": false, "yard": false, "uid": 0.0, "tel": [{"ev": "", "t": 0.0, "sector": 0.0, "result": ""}],
	"battle": {"round": 0.0, "size": 0.0}, "aspectSetup": {"offer": [], "launchRng": 0.0}}
static func _mend(v, shape) -> bool:   # false: v itself does not fit
	if shape is float: return (v is float or v is int) and is_finite(float(v))
	if typeof(v) != typeof(shape): return false
	if v is Array and not shape.is_empty():
		for i in range(v.size() - 1, -1, -1):
			if not _mend(v[i], shape[0]): v.remove_at(i)
	elif v is Dictionary:
		for key in (v.keys() if shape.has("*") else shape.keys()):
			if v.has(key) and not _mend(v[key], shape.get("*", shape.get(key))): v.erase(key)
	return true

func migrateRun(r, renamed: Array = []) -> Variant:
	if r is Dictionary: SaveRename.faction_run(r, renamed)   # R590 first: repairRunIds below would reset an old fac it cannot find
	if r is Dictionary: SaveRename.hunter_run(r, renamed)   # R589: the defaults below would add an empty "hunter" beside an old "nem"
	_mend(r, RUN_SHAPE)
	if r != null and not jt(r.get("fac")): r["fac"] = "sunward"
	if r != null and (not jt(r.get("v")) or float(r["v"]) < 2):
		r["v"] = 2; r["stats"] = or_(r.get("stats"), {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}); r["fallen"] = or_(r.get("fallen"), [])
	r = normalizeRun(r)
	if r is Dictionary:
		r.erase("balancePack")   # Older checkpoints may still carry the retired switch.
		_migrate_ledger(r)
	return r

static func _finite_cap(run: Dictionary) -> bool:
	var cap = run.get("cpCap")
	return (cap is int or cap is float) and is_finite(float(cap))

# Old checkpoints and round snapshots included the equipped Ledger in permanent capacity.
func _migrate_ledger(run: Dictionary) -> void:
	var relics = run.get("relics")
	if relics is Array and relics.has("ledger2") and not run.get("ledgerBaseCap", false) and _finite_cap(run):
		run["cpCap"] = float(run["cpCap"]) - 1.0
		run["ledgerBaseCap"] = true
func runDefaults() -> Dictionary:
	return {"fac": "sunward", "foes": null, "admiral": "vex", "credits": 0, "cpCap": 10, "sector": 1, "relics": [], "inventory": [], "fleet": [], "pos": null,
		"stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0, "lost": 0}, "t0": 0.0, "fallen": [], "timeline": [], "ambush": false, "over": false, "boons": [], "patrons": [],
		"aspect": null, "flagUid": null, "heat": [], "mastery": 0, "altFleet": false, "cmdOverride": null, "giftBoon": null, "reserve": [], "seenEvents": [],
		"eventQueue": [], "regionsUsed": [], "condsUsed": [], "curNode": null, "reinf": 0, "flags": {}, "hunter": null, "verbUsed": 0, "verbNext": null, "boonRerolls": 0,
		"eatenCore": null, "eatCoreSeen": false}
func normalizeRun(r) -> Variant:
	if not (r is Dictionary): return r
	_migrate_close_action(r)
	r.erase("ransoms")
	_migrate_hunter_orders(r.get("hunter"))
	if r.get("hunters") is Dictionary:
		for hunter in r["hunters"].values(): _migrate_hunter_orders(hunter)
	if r.get("reward") is Dictionary: _settle_old_prizes(r, r["reward"])
	var d = runDefaults()
	for k in d.keys():
		if r.get(k) == null: r[k] = d[k]
	for k in ["relics", "inventory", "fleet", "fallen", "timeline", "boons", "patrons", "heat", "reserve", "seenEvents", "eventQueue", "regionsUsed", "condsUsed"]:
		if not (r[k] is Array): r[k] = []
	if not (r["stats"] is Dictionary): r["stats"] = {}
	for k in d["stats"].keys():
		var v = r["stats"].get(k)
		if not (v is int or v is float): r["stats"][k] = 0
	var fl = []; var taken := {}
	for s in r["fleet"]:
		if not s is Dictionary: continue
		if s.has("uid"):   # issue 4690: every order names a ship by its uid. A ship listed twice is one ship, another ship gets a uid of its own
			var first = taken.get(s["uid"])
			if first != null and str(first.get("tpl")) == str(s.get("tpl")) and str(first.get("name")) == str(s.get("name")): continue
			while taken.has(s["uid"]): s["uid"] += "b"
			taken[s["uid"]] = s
		fl.append(s)
	r["fleet"] = fl
	for s in r["fleet"]:
		if not (s.get("mods") is Array): s["mods"] = []
		var mk := float(z0(s.get("mk")))
		if mk != clampf(floorf(mk), 1.0, 3.0): s["mk"] = clampf(floorf(mk), 1.0, 3.0)
	_migrate_class_tracks(r)
	return repairRunIds(r)
# Issue 4049 Package 2A: class refit tracks are merged into Mk. An older run's levels are refunded at list price (60, 110, 160)
# into its purse, which repairRunIds folds into biomass for the Chorus; repairRunIds then trims hull the track no longer holds.
func _migrate_class_tracks(r: Dictionary) -> void:
	var tracks = r.get("classTrack")
	r.erase("classTrack")
	if not (tracks is Dictionary): return
	var paid := 0.0
	for cls in tracks:
		var lv = tracks[cls]
		if not (lv is int or lv is float) or not is_finite(float(lv)): continue
		for i in range(clampi(int(lv), 0, 3)): paid += 60.0 + 50.0 * float(i)
	if paid <= 0.0: return
	var purse = r.get("credits")
	r["credits"] = (float(purse) if (purse is int or purse is float) and is_finite(float(purse)) else 0.0) + paid
	r["_trackRefund"] = float(z0(r.get("_trackRefund"))) + paid
func _keep(arr: Array, T: Dictionary, kind: String, rep: Array, get_id: Callable = Callable()) -> Array:
	var out = []
	for x in arr:
		var id = get_id.call(x) if get_id.is_valid() else x
		if id != null and (id is String) and T.has(id): out.append(x)
		else: rep.append(kind + " " + str(id).substr(0, 40))
	return out
func _migrate_fallen(rows: Array, fac: String, scope: String) -> Array:
	var out := []
	for f in rows:
		if not (f is Dictionary): continue
		if not (f.get("cap") is Dictionary) and not (f.get("name") is String): continue
		if not (f.get("cap") is Dictionary):
			var legacy := {}
			for key in ["name", "rank", "xp", "fac", "perks"]:
				if f.has(key): legacy[key] = f[key]; f.erase(key)
			f["cap"] = legacy
		f["cap"] = CaptainData.migrate(f["cap"], "captain:legacy:%s:%d" % [scope, out.size()], fac, PERKS)
		out.append(f)
	return out

func _migrate_report(summary: Dictionary, r: Dictionary) -> void:
	for key in ["lost", "xp"]:
		var rows = summary.get(key)
		if not (rows is Array): continue
		for i in range(rows.size()):
			var row = rows[i]
			if not (row is Dictionary) or row.get("cap") is Dictionary: continue
			var legacy := {"name": row.get("cap"), "rank": row.get("rank", 0)}
			row["cap"] = CaptainData.migrate(legacy, "captain:legacy:report:%s:%d" % [key, i], r["fac"], PERKS)
			row.erase("rank")

func repairRunIds(r) -> Variant:
	if not (r is Dictionary) or jt(r.get("none")): return r
	var rep = []
	if not FACTIONS.has(r["fac"]): rep.append("faction " + str(r["fac"])); r["fac"] = "sunward"
	if r.has("sunwardNames"):
		var raw = r["sunwardNames"]
		var valid: bool = (raw is int or raw is float) and is_finite(float(raw)) and r.get("fac") == "sunward"
		var names := int(clampf(float(raw), 0.0, 3.0)) if valid else 0
		if names == 0: r.erase("sunwardNames")
		else: r["sunwardNames"] = names
		if names == 0 or names != raw: rep.append("sunwardNames")
	if not ADMIRALS.has(r["admiral"]):
		var a = "vex"
		for k in ADMIRALS.keys():
			if or_(ADMIRALS[k].get("fac"), "sunward") == r["fac"]: a = k; break
		rep.append("admiral " + str(r["admiral"]).substr(0, 40)); r["admiral"] = a
	if r.get("foes") != null and not (r["foes"] is Array): r["foes"] = null
	if r.get("foes") is Array:
		for f in r["foes"]:
			if not FACTIONS.has(f): rep.append("sector foes"); r["foes"] = null; break
	if r.has("cores"): r["cores"] = _keep(r["cores"], HULLS, "core", rep)
	_repair_hunters(r)
	r["relics"] = _keep(r["relics"], RELICS, "relic", rep); r["inventory"] = _keep(r["inventory"], MODULES, "refit", rep); r["heat"] = _keep(r["heat"], HEAT, "heat", rep)
	var ev_ids := {}
	for e in EVENTS:
		if e is Dictionary and e.get("id") is String: ev_ids[e["id"]] = true
	var q_clean := []
	for item in r["eventQueue"]:
		if not (item is Dictionary): continue
		var qid = item.get("evId")
		if not (qid is String) or not ev_ids.has(qid):
			rep.append("queued event " + str(qid).substr(0, 40)); continue
		var clean_item := {"evId": qid, "afterStops": maxi(0, int(z0(item.get("afterStops"))))}
		if item.get("state") is Dictionary and not (item["state"] as Dictionary).is_empty():
			clean_item["state"] = (item["state"] as Dictionary).duplicate(true)
		if item.get("lastNode") is String and str(item["lastNode"]) != "":
			clean_item["lastNode"] = str(item["lastNode"])
		if item.get("evFight") != null:
			clean_item["evFight"] = item["evFight"]
		if item.get("seed") is int or item.get("seed") is float:
			clean_item["seed"] = float(item["seed"])
		if jt(item.get("retry")):
			clean_item["retry"] = true
		q_clean.append(clean_item)
	r["eventQueue"] = q_clean
	if r.get("map") is Dictionary and r["map"].get("cols") is Array:
		for i in r["map"]["cols"].size():
			var col_nodes = r["map"]["cols"][i]
			if not (col_nodes is Array): continue
			for j in col_nodes.size():
				var nd = col_nodes[j]
				if not (nd is Dictionary): continue
				# Issue 4690: a stop's place is its place in the lists, so a lost figure is not a lost stop.
				nd.merge({"col": float(i), "row": float(j), "n": float(col_nodes.size()), "y": (j + 0.5) / col_nodes.size()})
				if nd.get("type") == "field": nd["type"] = "drydock"   # issue 4049 Package 2A: one repair stop type now
				if nd.has("stock"): _repair_stock(nd, rep)
				for key in ["evId", "hunterEvent"]:
					if nd.has(key) and not ev_ids.has(nd[key]): rep.append("event " + str(nd[key]).substr(0, 40)); nd.erase(key)
				if nd.get("queuedEv") is Dictionary:
					var nqid = nd["queuedEv"].get("evId")
					if not (nqid is String) or not ev_ids.has(nqid):
						rep.append("pending queued event " + str(nqid).substr(0, 40)); nd.erase("queuedEv")
	var bs = []
	for b in r["boons"]:
		if b is Dictionary: bs.append(b)
	r["boons"] = _keep(bs, BOONS, "boon", rep, func(b): return b.get("id"))
	_repair_rarities(r["boons"])
	if not KEYSTONE_II.has(r.get("keystone")) or not r.boons.any(func(b): return b.id == r.keystone):
		r.erase("keystone"); r.erase("keystoneII")
	var reward = r.get("reward")
	if reward is Dictionary and reward.get("boonOffer") is Array:
		reward["boonOffer"] = reward["boonOffer"].filter(func(o): return o is Dictionary and BOONS.has(o.get("id")))
		_repair_rarities(reward["boonOffer"])
	r["patrons"] = _keep(r["patrons"], PATRONS, "patron", rep)
	if r.get("aspect") != null and not ASPECTS.has(r["aspect"]): rep.append("aspect " + str(r["aspect"])); r["aspect"] = null
	if r.get("giftBoon") != null and not BOONS.has(r["giftBoon"]): r["giftBoon"] = null
	var before = r["fleet"].size()
	r["fleet"] = _keep(r["fleet"], HULLS, "ship hull", rep, func(s): return s.get("tpl"))
	var active_captains := []
	for i in range(r["fleet"].size()):
		var s: Dictionary = r["fleet"][i]
		s["cap"] = CaptainData.migrate(s.get("cap"), "captain:" + str(s.get("uid", i)), r["fac"], PERKS)
		active_captains.append(s["cap"])
		s["mods"] = _keep(s["mods"], MODULES, "refit", rep)
		var fitted := []
		for m in s["mods"]:
			if _refit_suits(s, m): fitted.append(m)
			else:
				r["inventory"].append(m)
				rep.append("unfit refit " + m)
		s["mods"] = fitted
		if not (s.get("name") is String): s["name"] = HULLS[s["tpl"]]["n"]
		if not (s.get("hp") is int or s.get("hp") is float) or not (float(s["hp"]) > 0): s["hp"] = 1
		if s.has("hpOwed") or s.has("flagOwed"): _set_hull_debt(s, _hull_debt(s))   # issue 4564: settle an older save's record now, so a stale one never wakes at the same hull
	var res = []
	for x in r["reserve"]:
		if not (x is Dictionary): continue
		x["cap"] = CaptainData.migrate(x.get("cap"), "captain:legacy:reserve:%d" % res.size(), r["fac"], PERKS)
		active_captains.append(x["cap"])
		res.append(x)
	CaptainData.restore_portraits(active_captains)
	r["reserve"] = res
	r["fallen"] = _migrate_fallen(r["fallen"], r["fac"], "fallen")
	if r.get("flagUid") != null:
		var ok = false
		for s in r["fleet"]:
			if s.get("uid") == r["flagUid"]: ok = true
		if not ok: r["flagUid"] = null
	if not (r.get("credits") is int or r.get("credits") is float) or is_nan(float(r["credits"])) or is_inf(float(r["credits"])): rep.append("credits"); r["credits"] = 0
	if r.get("fac") == "chorus":   # issues 1178 & 3627: Chorus keeps a single biomass purse; fold legacy or stray credits into bio once
		var bio_ok := (r.get("bio") is int or r.get("bio") is float) and not is_nan(float(r["bio"])) and not is_inf(float(r["bio"]))
		var stray := float(r["credits"])
		if not bio_ok:
			r["bio"] = stray
			r["credits"] = 0.0
		elif stray > 0.0:
			r["bio"] = float(r["bio"]) + stray
			r["credits"] = 0.0
		elif stray < 0.0:
			r["credits"] = 0.0
	if r.get("reward") != null:
		var R = r["reward"]
		if not (R is Dictionary): r["reward"] = null
		elif _is_finale(r):
			if R.get("summary") is Dictionary: _migrate_report(R["summary"], r)
			else: R["summary"] = {}
		else:
			if not (R.get("stage") in ["salvage", "victory", "pick", "relic", "promo"]): R["stage"] = "promo"
			if R.get("victory") is Dictionary and R["victory"].get("summary") is Dictionary:
				_migrate_report(R["victory"]["summary"], r)
			if not (R.get("rw") is Dictionary): R["rw"] = {}
			# The pending speaker survives Continue until the ordinary reward is claimed.
			if R.has("bonusBoon") and (not PATRONS.has(R["bonusBoon"]) or R["bonusBoon"] == r.get("eatenCore") or R["stage"] in ["relic", "promo"] or jt(R["rw"].get("hunter"))):
				R.erase("bonusBoon")
			R["relics"] = _keep(R["relics"], RELICS, "relic", rep) if R.get("relics") is Array else []
			var wr = []
			if R.get("wrecks") is Array:
				for w in R["wrecks"]:
					if w is Dictionary and w.get("yield") is Dictionary: wr.append(w)
			R["wrecks"] = wr
			for w in R["wrecks"]:
				if w["yield"].get("mod") != null and not MODULES.has(w["yield"]["mod"]): w["yield"]["mod"] = null
				if not HULLS.has(w.get("tpl")): w["yield"]["tow"] = false
			if R.get("boonOffer") != null:
				var bad = not (R["boonOffer"] is Array)
				if not bad:
					for o in R["boonOffer"]:
						if not (o is Dictionary) or not BOONS.has(o.get("id")): bad = true
				if bad: R["boonOffer"] = null
			if R.get("modOffer") != null:
				var bad2 = not (R["modOffer"] is Array) or R["modOffer"].is_empty()
				if not bad2:
					for m in R["modOffer"]:
						if not MODULES.has(m): bad2 = true
				if bad2: R["modOffer"] = null
	if r["fleet"].size() < before: r["_shipsDropped"] = float(z0(r.get("_shipsDropped"))) + (before - r["fleet"].size())
	# No ship holds more hull than its maximum. A refunded class refit track no longer lifts it (issue 4049 Package 2A), nor does a refit
	# the game dropped, and a damaged save can hold any figure (issue 4690), so every load is trimmed.
	var keep = RUN
	RUN = r
	for s in r["fleet"]:
		if not s.has("uid"): continue   # that run goes to the recovery window
		var hp := clampf(float(s["hp"]), 1.0, maxf(1.0, float(derive(s)["maxHp"])))
		if hp != float(s["hp"]): s["hp"] = hp
	RUN = keep
	if rep.size() > 0:
		var all = (r["_repairs"] if r.get("_repairs") is Array else []) + rep
		r["_repairs"] = all.slice(max(0, all.size() - 20))
	return r
# Issue 4690: a yard's shelf. A refit the game no longer has leaves it, and the places marked sold move up with the rest. A shelf
# that lost its lists is dealt again when the yard opens. Hulls are checked there too (shipyardStock).
func _repair_stock(stop: Dictionary, rep: Array) -> void:
	var stock = stop["stock"]
	if not (stock is Dictionary and stock.get("hulls") is Array and stock.get("mods") is Array):
		stop.erase("stock"); return
	if not (stock.get("sold") is Array): stock["sold"] = []
	var mods: Array = _keep(stock["mods"], MODULES, "yard refit", rep)
	if mods.size() < stock["mods"].size():
		var sold := []
		var place := 0.0
		for i in stock["mods"].size():
			if not MODULES.has(stock["mods"][i]): continue
			if _has_num(stock["sold"], i): sold.append(place)
			place += 1.0
		stock["mods"] = mods; stock["sold"] = sold
	var late = stock.get("late")
	if not (late is Dictionary): return
	if not (late.get("relics") is Array): stock.erase("late"); return
	late["relics"] = _keep(late["relics"], RELICS, "yard relic", rep)
	if not (late.get("bought") is Array): late["bought"] = []
	late["cp"] = jt(late.get("cp"))
# Issue 4690: a rarity picks its row of the table.
func _repair_rarities(boons: Array) -> void:
	for b in boons:
		var rarity := float(z0(b.get("r")))
		var fair := clampf(floorf(rarity), 0.0, RARITY.size() - 1.0)
		if rarity != fair: b["r"] = fair
# Issue 4690: a commander of no known faction cannot be met, so the run draws another when it needs one. A known one keeps what is left of
# his record, under the faction the run looks him up by. A run from before the registry holds one commander with no persona, and
# hunterMigrate gives him his.
const HUNTER_BLANK := {"name": "", "title": "", "traits": [], "weak": [], "revealed": [], "adapt": [], "seen": {}, "adaptSector": 0, "met": 0, "beaten": 0,
	"scars": 0, "fed": 0, "riches": 0, "loot": 0, "honed": 0}
func _repair_hunters(r: Dictionary) -> void:
	if r.get("hunterAssign") is Array:
		if r["hunterAssign"].is_empty(): r.erase("hunterAssign")
		else: r["hunterAssign"] = r["hunterAssign"].map(func(f): return f if HUNTER_FAC.has(f) else null)
	var known := func(N: Dictionary, fac) -> bool:
		if not HUNTER_FAC.has(fac): return false
		N["fac"] = fac
		if not jt(N.get("persona")): N["persona"] = HUNTER_FAC[fac]["personas"][0]
		N.merge(HUNTER_BLANK.duplicate(true))
		return true
	var met: Dictionary = r["hunters"] if r.get("hunters") is Dictionary else {}
	var old: bool = met.is_empty() and r.get("hunter") is Dictionary and not jt(r["hunter"].get("persona"))
	if r.get("hunter") is Dictionary and not old and not known.call(r["hunter"], r["hunter"].get("fac")): r["hunter"] = null
	for fac in met.keys():
		if not known.call(met[fac], fac): met.erase(fac)
static func saneMeta(m) -> bool:
	if not (m is Dictionary): return false
	for k in ["unlocked", "admirals", "stats", "opts", "mastery", "lineage", "heirs", "shadowPool", "favour", "variants", "heatBest"]:
		if m.get(k) != null and not (m[k] is Dictionary): return false
	for k in ["tel", "fallen"]:
		if m.get(k) != null and not (m[k] is Array): return false
	return m.get("renown") == null or m["renown"] is int or m["renown"] is float
static func saneRun(r) -> bool:
	if r == null: return true
	if not (r is Dictionary): return false
	if jt(r.get("none")): return true
	var m = r.get("map")
	if not (r.get("fleet") is Array and m is Dictionary and m.get("cols") is Array and m.get("edges") is Array): return false
	if m["cols"].is_empty() or not (m["cols"][0] is Array) or m["cols"][0].is_empty(): return false
	var columns := {}
	var nodes := {}
	var next := {}
	for i in m["cols"].size():
		var col = m["cols"][i]
		if not (col is Array) or not col.all(func(n): return n is Dictionary and n.get("id") is String and n.get("type") is String): return false
		for n in col:
			var nid: String = n["id"]
			if nid.is_empty() or columns.has(nid): return false
			columns[nid] = i
			nodes[nid] = n
			next[nid] = []
	for key in ["pos", "curNode"]:
		if r.get(key) != null and not columns.has(r[key]): return false
	for e in m["edges"]:
		if not (e is Array) or e.size() < 2 or not columns.has(e[0]) or not columns.has(e[1]): return false
		if columns[e[0]] >= columns[e[1]]: return false
		next[e[0]].append(e[1])
	if jt(r.get("over")): return true
	# Follow the same forward jumps as availableNodes. A boss stop needs a resumable fight, boss reward or completion.
	var reachable := {}
	for i in range(m["cols"].size() - 1, -1, -1):
		for n in m["cols"][i]:
			var nid: String = n["id"]
			if n["type"] == "boss" or next[nid].any(func(dest): return reachable.has(dest)): reachable[nid] = true
	if r.get("pos") != null:
		var cur: Dictionary = nodes[r["pos"]]
		if cur["type"] == "boss":
			var rw = r.get("reward")
			return jt(cur.get("done")) or r.get("curNode") == r["pos"] or (rw is Dictionary and str(rw.get("kind")) == "boss")
		return reachable.has(r["pos"])
	return m["cols"][0].any(func(n): return reachable.has(n["id"]))
static func saneSave(o) -> bool:
	return o is Dictionary and (o.has("run") or o.get("meta") != null) and (o.get("meta") == null or saneMeta(o["meta"])) and saneRun(o.get("run"))

static func _complete_save(o) -> bool:
	return saneSave(o) and saneMeta(o.get("meta"))

static func _has_run(r) -> bool:
	return r is Dictionary and not jt(r.get("none")) and not jt(r.get("over"))

# The Godot save (a fresh format; browser saves are not carried over, R33): one JSON file in user://, plus a backup one save behind.
# Godot's JSON number parser can land one unit in the last place off, so every non-integer number is written as "#d:" + its exact
# IEEE hex (the same trick as the data tables) and read back exactly.
func _enc(v):
	if v is Dictionary:
		var o = {}
		for k in v.keys():
			if v[k] != null and typeof(v[k]) != TYPE_CALLABLE: o[k] = _enc(v[k])
		return o
	if v is Array:
		var a = []
		for x in v: a.append(_enc(x))
		return a
	if v is float and (v != floor(v) or absf(v) >= 9007199254740992.0): return "#d:" + JSM.hex64(v)
	if v is String and v.begins_with("#"): return TEXT_MARK + v
	return v
func save_text(round_data = null) -> String:
	if round_data == null: round_data = saved_battle
	# storyGuard (issue 1338): saves from this build on never need the old story-buff repair (_restore_legacy_story_modifier)
	var data = {"format": "voidsworn-godot-campaign", "v": 1, "uid": UID, "meta": META, "run": SAVED_RUN if SAVED_RUN != null else {"none": true}, "yard": saved_in_yard, "tel": tel_log,
		"battle": round_data if SAVED_RUN != null else null, "storyGuard": true}
	if _broken_run: data["brokenRun"] = true
	if not _aspect_setup.is_empty() and _aspect_pending(SAVED_RUN): data["aspectSetup"] = _aspect_setup
	if SAVED_RUN != null and _run_active_tag == _active_run_tag(SAVED_RUN):
		if _run_active_state == "known":
			data["runPlayMs"] = int(round(maxf(0.0, run_active_ms)))
			data["runPlayTag"] = _run_active_tag
		elif _run_active_state == "unknown":
			data["runPlayMs"] = -1
			data["runPlayTag"] = _run_active_tag
	return JSON.stringify(_enc(data))
# The worker owns only its mailbox. It never holds a Campaign reference, so even
# dropping the last campaign reference can join it safely from PREDELETE.
class RoundWriter:
	var thread := Thread.new()
	var lock := Mutex.new()
	var ready := Semaphore.new()
	var jobs: Array[Array] = []
	var results: Array[int] = [] # signed revision, negative on failure

	func enqueue(path: String, payload: String, rev: int) -> void:
		lock.lock()
		jobs.append([path, payload, rev])
		lock.unlock()
		ready.post()

	func drain() -> void:
		enqueue("", "", 0)
		thread.wait_to_finish()

	func take_results() -> Array[int]:
		lock.lock()
		var done := results
		results = []
		lock.unlock()
		return done

static func _write_rounds(writer: RoundWriter) -> void:
	while true:
		writer.ready.wait()
		writer.lock.lock()
		var job: Array = writer.jobs.pop_front()
		writer.lock.unlock()
		var rev: int = job[2]
		if rev == 0: return # FIFO fence after the final queued round
		var ok := _commit_save(job[0], job[1], false)
		writer.lock.lock()
		writer.results.append(rev if ok else -rev)
		writer.lock.unlock()

var _writer: RoundWriter
var _round_rev := 0
var _pending_rounds := {} # main thread only, keyed by revision

func _collect_rounds() -> void:
	if _writer == null or _pending_rounds.is_empty(): return
	for result in _writer.take_results():
		var rev := absi(result)
		if result > 0: saved_battle = _pending_rounds[rev]
		_pending_rounds.erase(rev)
		_report_write(result > 0)

# A negative value means a newer round is still in flight. Menu and exit
# boundaries may wait. Ordinary battle frames only poll the mailbox.
func durable_round(wait := false) -> int:
	if wait: flush_async_saves()
	else: _collect_rounds()
	if not _pending_rounds.is_empty(): return -1
	return int(saved_battle.get("round", 0)) if saved_battle != null else 0

func flush_async_saves() -> void:
	if _writer == null: return
	_writer.drain()
	_collect_rounds()
	_writer = null

func _notification(what: int) -> void:
	# At refcount zero Godot forbids calls on self. Only the mailbox still needs joining.
	if what == NOTIFICATION_PREDELETE and _writer != null: _writer.drain()

var last_save_ok := true   # issue 1451: did the newest persist_save reach the disk (true while saves are off)
var _failed_save_snapshot := ""
func persist_save(meta_only: bool = false) -> void:
	_persist_save(meta_only, false)
func _persist_save(meta_only: bool, cleared_run: bool) -> void:
	flush_async_saves()
	# A tip dismissal can log and autosave while the failure dialog opens. Only Retry may write then.
	if save_failure_open(): return
	_stamp_save(meta_only)
	if not persist_on:
		last_save_ok = true
		return
	_write_save(save_text(), cleared_run)

func _write_save(data: String, cleared_run: bool) -> void:
	flush_async_saves()
	# R589: a pending pre-Wave-3 backup goes to disk first. While it cannot, the save fails and the old file stays as it is.
	if not SaveRename.pending_backup_ready(_pre_wave3_backups, save_path):
		_report_write(false)
		return
	_report_write(_commit_save(save_path, data, cleared_run))

func _stamp_save(meta_only: bool) -> void:
	var now = now_ms()
	META["updated"] = now
	if not meta_only: META["runAt"] = now

func _report_write(ok: bool) -> void:
	last_save_ok = ok
	if not ok: toast("This computer could not save the game (is the disk full?).")

static func _keep_corrupt(path: String) -> bool:
	if not FileAccess.file_exists(path): return true
	var src := FileAccess.open(path, FileAccess.READ)
	if src == null: return false
	var want := src.get_length()
	var bytes := src.get_buffer(want)
	src.close()
	if bytes.size() != want: return false
	var stem := ProjectSettings.globalize_path(path).trim_suffix(".json") + ".corrupt"
	var dest := stem + ".json"
	var n := 0
	while not DirAccess.dir_exists_absolute(dest) and FileAccess.file_exists(dest):
		if SaveRename.staged_matches(dest, bytes): return true
		n += 1
		dest = stem + ".%d.json" % n
	var tmp := dest + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null: return false
	var ok := f.store_buffer(bytes)
	f.flush()
	ok = ok and f.get_error() == OK and f.get_length() == bytes.size()
	f.close()
	if ok and SaveRename.staged_matches(tmp, bytes) and SaveRename.backup_state(dest) == "missing" \
			and DirAccess.rename_absolute(tmp, dest) == OK:
		return true
	DirAccess.remove_absolute(tmp)
	return false

static func _commit_save(path: String, data: String, cleared_run: bool) -> bool:
	# Atomic: the new save is written whole to a temp file, flushed and checked, then renamed over the old one, so a crash or a
	# power cut mid-write leaves either the old save or the new one, never half a file. The save before it becomes the .bak.
	var backup := path + ".bak"
	if cleared_run:
		# Prepare a profile-only backup first so a successful abandon cannot be undone by a damaged primary later.
		# Until the primary write succeeds it still takes precedence over the staged backup.
		for copy in [path, backup]:
			if FileAccess.file_exists(copy) and not _complete_save(_dec(_json_quiet(FileAccess.get_file_as_string(copy)))):
				if not _keep_corrupt(copy):
					push_warning("campaign: save blocked to protect the damaged save")
					return false
		var prior := FileAccess.get_file_as_string(backup) if FileAccess.file_exists(backup) else ""
		if _write_atomic(backup, data):
			if _write_atomic(path, data): return true
			if prior.is_empty(): prior = FileAccess.get_file_as_string(path)
			if not prior.is_empty() and not _write_atomic(backup, prior):
				push_warning("campaign: could not restore the prior backup after the failed write")
		return false
	if FileAccess.file_exists(path):
		var prev = FileAccess.get_file_as_string(path)
		# Only a complete primary may replace the backup used for profile recovery.
		if prev != data:
			if _complete_save(_dec(_json_quiet(prev))):
				if FileAccess.file_exists(backup) and not _complete_save(_dec(_json_quiet(FileAccess.get_file_as_string(backup)))):
					if not _keep_corrupt(backup):
						push_warning("campaign: save blocked to protect the damaged backup")
						return false
				if not _write_atomic(backup, prev):
					push_warning("campaign: could not refresh the backup save")
					return false
			elif not _keep_corrupt(path):
				push_warning("campaign: save blocked to protect the damaged save")
				return false
	return _write_atomic(path, data)

static func _write_atomic(path: String, text: String) -> bool:
	var tmp = path + ".tmp"
	var f = FileAccess.open(tmp, FileAccess.WRITE)
	if f == null: return false
	f.store_string(text); f.flush()
	var ok = f.get_error() == OK and f.get_length() == text.to_utf8_buffer().size()
	f.close()
	if not ok:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp)); return false
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp)); return false
	return true
static func _json_quiet(t: String) -> Variant:   # a damaged save is expected now and then: parse without an engine error
	var j = JSON.new()
	return j.data if j.parse(t) == OK else null
static func _id_text(v) -> String:
	if v is int: return str(v)
	if v is float and is_finite(v) and v == floor(v) and absf(v) < 9007199254740992.0: return str(int(v))
	if v is String:
		var s: String = v
		if s.ends_with(".0") and s.left(-2).is_valid_int(): return s.left(-2)
		return s
	return str(v)
static func _norm_identity(v) -> String:
	if not (v is String): return ""
	var parts := (v as String).split("|", true, 1)
	return _id_text(parts[0]) + "|" + parts[1] if parts.size() == 2 else v
# Issue 2217: single-slot save invariant. One profile owns one save path plus its .bak, and _persist_save
# only ever writes .bak from that same path, so a backup with no run is this slot's profile from before the
# run started (or the abandon snapshot) and belongs to the same save. Identity metadata in a backup run
# (t0, fac, admiral) must agree with the primary run; a backup holding another save's run is rejected.
static func _run_identity(r) -> String:
	if not (r is Dictionary): return ""
	var t0 = r.get("t0")
	var fac = r.get("fac")
	var admiral = r.get("admiral")
	if t0 == null and fac == null and admiral == null: return ""
	# R590: the faction part is the stem, so an identity saved before Wave 3.2 (META.lastVictoryReward) still matches its run
	return str(t0) + "|" + (FactionIds.stem(fac) if fac != null else "<null>") + "|" + str(admiral)
static func _same_save(primary: Dictionary, backup) -> bool:
	if not (backup is Dictionary): return false
	var b_run = backup.get("run")
	var b_id := _norm_identity(_run_identity(b_run))
	if not _has_run(b_run):
		# Profile-only backup: the same slot's pre-run profile. Reject any identity metadata it still carries
		# unless it matches the primary run.
		return b_id == "" or b_id == _norm_identity(_run_identity(primary.get("run")))
	return _has_run(primary.get("run")) and b_id != "" and _norm_identity(_run_identity(primary.get("run"))) == b_id
# A complete primary wins even if it is profile-only. A readable primary that kept its run but lost its
# profile takes the profile from the backup of the same save (issue 2217), never from a different save.
# A valid primary run is never replaced by another save's run: when the profile cannot be borrowed, the
# malformed profile is dropped so the run loads with the default profile. If neither copy is sound,
# recover the profile from a same-save copy.
static func _resolve_save(primary, backup, recovery: Dictionary = {}) -> Dictionary:
	var primary_run_ok: bool = primary is Dictionary and _has_run(primary.get("run")) and saneRun(primary.get("run"))
	if primary_run_ok and not saneMeta(primary.get("meta")):
		var kept: Dictionary = primary.duplicate(true)
		if backup is Dictionary and saneMeta(backup.get("meta")) and _same_save(primary, backup):
			kept["meta"] = backup["meta"]
		else:
			kept.erase("meta")
		return kept
	if saneSave(primary): return primary
	if saneSave(backup):
		recovery["used_backup"] = true
		return backup
	var resolved: Dictionary = primary if primary is Dictionary else {}
	if not saneMeta(resolved.get("meta")):
		resolved.erase("meta")
		# Here the primary has no usable run (a usable run returned above), so the slot's own backup is the only
		# profile left and is recovered even when its run is broken. The identity check guards only a usable run.
		var run = resolved.get("run")
		var run_usable: bool = _has_run(run) and saneRun(run)
		if backup is Dictionary and saneMeta(backup.get("meta")) and (not run_usable or _same_save(resolved, backup)):
			# Keep a usable primary run. Otherwise take the backup profile and its telemetry together.
			if run == null or not saneRun(run):
				resolved = backup
				recovery["used_backup"] = true
			else:
				resolved["meta"] = backup["meta"]
	if not saneRun(resolved.get("run")):
		resolved.erase("run")
		resolved["brokenRun"] = true
	if (primary != null or backup != null) and not saneSave(resolved) and not saneMeta(resolved.get("meta")) and not _has_run(resolved.get("run")):
		return {"brokenRun": true}
	return resolved

static func _read_save(path: String, recovery: Dictionary = {}) -> Dictionary:
	var primary = _dec(_json_quiet(FileAccess.get_file_as_string(path)))
	var resolved := _resolve_save(primary, _dec(_json_quiet(FileAccess.get_file_as_string(path + ".bak"))), recovery)
	if not saneSave(resolved) and not saneMeta(resolved.get("meta")) and not _has_run(resolved.get("run")) \
			and (FileAccess.file_exists(path) or FileAccess.file_exists(path + ".bak")):
		resolved["brokenRun"] = true
	return resolved

static func has_saved_run(path: String = SAVE_PATH) -> bool:
	var data := _read_save(path)
	return (_has_run(data.get("run")) and not _finale_paid(data.get("run"), data.get("meta"))) or jt(data.get("brokenRun"))

func _apply_save(o: Dictionary) -> void:
	last_load_renamed = []
	_mend(o, SAVE_SHAPE)
	tel_log = o["tel"] if o.get("tel") is Array else []
	if o.get("meta") is Dictionary:
		var m = defaultMeta()
		for k in o["meta"].keys(): m[k] = o["meta"][k]
		META = migrateMeta(m, tel_log, last_load_renamed)
	var r = o.get("run")
	SAVED_RUN = migrateRun(r, last_load_renamed) if _has_run(r) else null
	# Recovery can pair an intact checkpoint with the backup's already-paid profile.
	if _finale_paid(SAVED_RUN, META):
		SAVED_RUN = null
	_broken_run = jt(o.get("brokenRun")) or _unplayable_run(SAVED_RUN)
	_aspect_setup = o["aspectSetup"] if _aspect_pending(SAVED_RUN) and o.get("aspectSetup") is Dictionary else {}
	_launch_rng = int(z0(_aspect_setup.get("launchRng"))) if _aspect_setup.has("launchRng") else -1
	var sb = o.get("battle")
	saved_battle = sb if (SAVED_RUN != null and sb is Dictionary and sb.get("data") is String and sb.get("node") is String and sb.get("fp") is String) else null
	# Issue 1338: only a save written before storyGuard may be missing a story buff the old mid-battle checkpoint erased
	if SAVED_RUN != null and o.get("storyGuard") != true: SAVED_RUN["storyLegacy"] = true
	# Older builds showed the line on every Sector III win. Use the saved log when it can prove it already appeared.
	if SAVED_RUN != null and not _broken_run and not SAVED_RUN.has("beat3DebriefSeen") and _beat3_line(SAVED_RUN, "debrief") != "":
		var started: float = float(z0(SAVED_RUN.get("t0")))
		if started > 0 and tel_log.any(func(e): return e is Dictionary and e.get("ev") == "battle_end" and e.get("result") == "win" and e.get("sector") == 3 and float(z0(e.get("t"))) >= started):
			SAVED_RUN["beat3DebriefSeen"] = true
	saved_in_yard = o.get("yard") != false
	if o.get("uid") is float or o.get("uid") is int: UID = max(UID, int(o["uid"]))
	run_active_ms = 0.0
	_run_active_tag = ""
	_run_active_state = ""
	if SAVED_RUN != null:
		var expected_tag := _active_run_tag(SAVED_RUN)
		_run_active_tag = expected_tag
		if o.has("runPlayMs"):
			var saved_ms = o.get("runPlayMs")
			if str(o.get("runPlayTag", "")) == expected_tag and (saved_ms is float or saved_ms is int):
				if float(saved_ms) >= 0.0:
					run_active_ms = float(saved_ms)
					_run_active_state = "known"
				else:
					_run_active_state = "unknown"
			else:
				_run_active_state = "unknown"
		elif not fixed_clock:
			var raw_t0 = SAVED_RUN.get("t0")
			if (raw_t0 is float or raw_t0 is int) and float(raw_t0) > 0.0:
				var wall_ms := now_ms() - float(raw_t0)
				if wall_ms >= 0.0 and wall_ms <= LEGACY_PLAYTIME_CAP_MS:
					run_active_ms = wall_ms
					_run_active_state = "known"
				else:
					_run_active_state = "unknown"
			else:
				_run_active_state = "unknown"

func load_save_text(s: String, bak: String = "") -> void:
	flush_async_saves()
	var recovery := {}
	var data := _resolve_save(_dec(_json_quiet(s)), _dec(_json_quiet(bak)), recovery)
	_apply_save(data)
	if recovery.get("used_backup", false) and not s.is_empty():
		_toast_backup_recovery(data)
func persist_load() -> void:
	flush_async_saves()
	if persist_on:
		for copy in [save_path, save_path + ".bak"]:
			if FileAccess.file_exists(copy) and not _complete_save(_dec(_json_quiet(FileAccess.get_file_as_string(copy)))):
				if not _keep_corrupt(copy):
					push_warning("campaign: could not preserve " + copy + ". Will retry before saving.")
	var recovery := {}
	var data := _read_save(save_path, recovery)
	_apply_save(data)
	if SaveRename.has_pending(_pre_wave3_backups, save_path):
		# R589: an original an earlier load kept for this file is retried as it was kept, whatever this load read (the file may
		# be gone, unreadable or damaged now); it leaves only once its backup is on disk.
		SaveRename.retry_pending(_pre_wave3_backups, save_path)
	elif not last_load_renamed.is_empty():
		# R589: the first load of a pre-Wave-3 save keeps a copy of the file it came from, written once and never deleted.
		# When it cannot be written now it stays pending, and saves to this path retry it first (_write_save).
		var src := save_path + ".bak" if recovery.get("used_backup", false) else save_path
		var bak := SaveRename.backup_path(save_path)
		var text := FileAccess.get_file_as_string(src)
		if not SaveRename.backup_once(bak, text):
			SaveRename.keep_pending(_pre_wave3_backups, save_path, {"save": save_path, "bak": bak, "src": src, "text": text})
	if recovery.get("used_backup", false):
		_toast_backup_recovery(data, FileAccess.get_modified_time(save_path + ".bak"))

func _toast_backup_recovery(data: Dictionary, fallback_time := 0) -> void:
	var meta = data.get("meta")
	var updated = meta.get("updated") if meta is Dictionary else null
	var seconds := int(float(updated) / 1000.0) if (updated is int or updated is float) and updated > 0 else fallback_time
	var when := " from " + Time.get_datetime_string_from_unix_time(seconds, true) + " UTC" if seconds > 0 else ""
	var recovered := "backup profile" if jt(data.get("brokenRun")) else "backup"
	toast("Your last save could not be loaded. Loaded the %s%s." % [recovered, when])

# ======================= core.js: run state =======================
func capName(fac) -> String:
	var C = CAPTAINS.get(fac) if CAPTAINS.has(fac) else CAPTAINS["sunward"]
	var used = {}
	if RUN != null and RUN.get("fleet") != null:
		for s in RUN["fleet"]: used[String(s["cap"]["full_name"]).split(" ")[0]] = true
	var n = ""
	for i in range(8):
		if jt(C.get("names")):
			n = String(pick(C["names"])) + ((" " + String(pick(C["epithets"]))) if jt(C.get("epithets")) else "")
		else:
			var f = String(pick(C["first"])); n = f + " " + String(pick(C["last"]))
		if not used.has(n.split(" ")[0]): break
	return n
func rankName(c) -> String:
	var fac = c.get("fac") if c is Dictionary and jt(c.get("fac")) else "sunward"
	var R = (CAPTAINS.get(fac) if CAPTAINS.has(fac) else CAPTAINS["sunward"])["ranks"]
	var rk = int(z0(c.get("rank"))) if c is Dictionary else 0
	return R[max(0, min(R.size() - 1, rk))]
func factionOfTpl(tpl) -> String:
	return Derive.faction_of_tpl(tpl, HULLS, FACTIONS)
func shipName(fac) -> String:
	var used = {}
	if RUN != null:
		for s in RUN["fleet"]: used[s["name"]] = true
	var base: Array
	if not jt(fac) or fac == "sunward": base = SHIP_NAMES
	else: base = or_(FNAMES.get(fac), []) + or_(MORE_SHIP_NAMES.get(fac), [])
	var pool = []
	for n in (base if base.size() > 0 else SHIP_NAMES):
		if not used.has(n): pool.append(n)
	return pick(pool if pool.size() > 0 else SHIP_NAMES)
func newCaptain(vet, fac, uid: String, ship: Dictionary = {}) -> Dictionary:
	var faction := str(fac) if jt(fac) else "sunward"
	var name := capName(fac)
	var perks: Array = []
	# Issue 4049 Package 2A: a veteran starts at Captain (rank 2) with that rank's behavior perk.
	var c := CaptainData.make("captain:" + uid, faction, name, RANK_XP[CaptainData.VET_RANK] if jt(vet) else 0, CaptainData.VET_RANK if jt(vet) else 0, perks)
	if jt(vet) and not ship.is_empty():
		ship["cap"] = c
		_roll_captain_perk(ship)
	CaptainData.update_trait(c, PERKS)
	CaptainData.assign_portrait(c, CaptainData.used_portraits(RUN))
	return c

func _newShip(tpl, vet) -> Dictionary:
	var fac = factionOfTpl(tpl)
	var uid := new_id()
	var s = {"uid": uid, "tpl": tpl, "name": shipName(fac), "mk": 1, "hp": 0, "mods": []}
	s["cap"] = newCaptain(vet, fac, uid, s)
	s["hp"] = derive(s)["maxHp"]
	return s
# campaign3d.js: wounded captains take the next hull (not during a battle, not a veteran hire)
func newShip(tpl, vet = false) -> Dictionary:
	var sh = _newShip(tpl, vet)
	if B == null and not jt(vet) and RUN != null and RUN.get("reserve") is Array and RUN["reserve"].size() > 0:
		var r = RUN["reserve"].pop_front(); var f = float(sh["hp"]) / max(1.0, float(derive(sh)["maxHp"]))
		sh["cap"] = r["cap"]; sh["hp"] = max(1.0, jsround(float(derive(sh)["maxHp"]) * f))
		toast(str(r["cap"]["full_name"]) + " recovers and takes command of " + ship_with_article(str(sh["name"])) + ".")
	return sh
func sumFx(list: Array) -> Dictionary:
	return Derive.sum_fx(list, TB.FX_CAPS)
func boon_fx(id, m: float) -> Dictionary:
	return Derive.boon_fx(id, m)
func fleetFxList() -> Array:
	return Derive.fleet_fx_list(RUN, RELICS, ADMIRALS, MASTERY_I_FX, BOONS, RARITY)
# Issue 1650 (R404) Mastery I: from capstone mastery I the admiral's doctrine bonus is the authored row in MASTERY_I_FX
func runCapMastery() -> int:
	return Derive.cap_mastery(RUN)
func admiralFx(id) -> Variant:
	return Derive.admiral_fx(RUN, ADMIRALS, MASTERY_I_FX, id)
func _draw_patrons(kit: Dictionary) -> Array:
	var fit := {}
	for p in PATRONS: fit[p] = 0
	for id in BOONS:
		var p = BOONS[id].get("p")
		if fit.has(p) and p != RUN.get("eatenCore") and not jt(BOONS[id].get("leg")) and not hasBoon(id) and boonUseful(id, kit, 0):
			fit[p] += 1
	# Prefer a full three-card offer, then a partial one. Stable sorting keeps the seeded shuffle within each band.
	for p in fit: fit[p] = 2 if fit[p] >= 3 else mini(1, fit[p])
	return ssort(shuffle(PATRONS.keys()), func(a, b): return fit[b] - fit[a]).slice(0, 4)
func ensurePatrons() -> void:
	if RUN == null: return
	if not jt(RUN.get("boons")): RUN["boons"] = []
	if not jt(RUN.get("patrons")) or RUN["patrons"].size() == 0: RUN["patrons"] = _draw_patrons(fleetKit())
func hasBoon(id) -> bool:
	if RUN == null or RUN.get("boons") == null: return false
	for b in RUN["boons"]:
		if b["id"] == id: return true
	return false
func boonPatrons() -> Dictionary:
	var s = {}
	if RUN != null:
		for b in or_(RUN.get("boons"), []):
			if BOONS.has(b["id"]) and jt(BOONS[b["id"]].get("p")): s[BOONS[b["id"]]["p"]] = true
	return s
# Ordinary cards from this core only. Linked and Legendary replacements have no rarity roll.
func ordinaryRarity(p, minR: int) -> Dictionary:
	var ft := favourTier(p)
	var sector := float(RUN["sector"]) if RUN != null else 1.0
	var rare := 0.24 + 0.06 * (sector - 1.0) + (0.12 if ft >= 1 else 0.0)
	var epic := 0.06 + 0.03 * (sector - 1.0) + (0.03 if ft >= 1 else 0.0)
	if minR >= 2: epic = 1.0
	if minR >= 1 or ft >= 3: rare = 1.0 - epic
	return {"rare": roundi(rare * 100), "epic": roundi(epic * 100)}

func rollRarity(minR, s, p = null) -> int:
	var ft = favourTier(p) if jt(p) else 0
	var x = rnd(); var sv = float(or_(s, 1))
	var rare = 0.24 + 0.06 * (sv - 1.0) + (0.12 if ft >= 1 else 0.0)
	var epic = 0.06 + 0.03 * (sv - 1.0) + (0.03 if ft >= 1 else 0.0)
	var r = 2 if x < epic else (1 if x < epic + rare else 0)
	if ft >= 3: r = max(r, 1)
	return max(int(z0(minR)), r)
func _fleet_or_empty() -> Array:
	return RUN["fleet"] if RUN != null and RUN.get("fleet") is Array else []
func fleetKit(fleet: Array = _fleet_or_empty()) -> Dictionary:
	var k = {}
	for sh in fleet:
		k.merge(_ship_kit(HULLS[sh["tpl"]], derive(sh)))
	return k
# Only the inputs derive needs for an unfitted hull. No IDs, names, captains or rolls.
static func _bare_hull(tpl) -> Dictionary:
	return {"tpl": tpl, "uid": null, "mods": [], "cap": {"perks": []}}
const FIXED_ARCS := ["F", "P", "S"]   # the fore and flank mounts that Swivel Arc Mounts can turn
func _ship_kit(hull: Dictionary, d: Dictionary) -> Dictionary:
	var k := {}
	for w in d["weapons"]:
		if w["k"] == "torp": k["torp"] = 1
		if w["k"] == "lance": k["lance"] = 1
		if jt(w.get("ion")): k["ion"] = 1
		if w["k"] == "battery": k["batt"] = 1
		if w["k"] == "flak": k["flak"] = 1
		if w["arc"] == "P" or w["arc"] == "S": k["broad"] = 1
		if w["arc"] == "P" or w["arc"] == "S" or w["k"] == "battery": k["still"] = 1
		if w["arc"] in FIXED_ARCS: k["chaser"] = 1   # issue 4564: Swivel Arc Mounts never entered the refit pool without this
	if d["shMax"] > 0: k["shields"] = 1
	if _hull_can_brace(hull): k["brace"] = 1
	if jt(hull.get("hangar")): k["carrier"] = 1
	if jt(d["hangar"]): k["sq"] = 1
	# Every ship can collide. Reserve ram-only cards for a fleet built to charge.
	if not jt(hull.get("sq")) and (jt(TB.RAM_FAC.get(hull.get("fac"))) or hull.get("ab") == "overburn" \
			or jt(d["fx"].get("ramPct")) or jt(d["fx"].get("ramGuard")) or jt(d["fx"].get("ramSplash")) \
			or (RUN != null and RUN.get("relics", []).has("ram"))):
		k["ram"] = 1
	return k

# The offer card explains an existing pick. Only the kit is shared with offer eligibility:
# caps and possible future fits here never add, remove or reweight an offer.
func boonFleetRelevance(id: String, rarity: int) -> Dictionary:
	if RUN == null: return {}
	if id in ["d_jugg", "L_rook"] and W.get("rw") is Dictionary and W.rw.get("k") == "keystone": return {}
	# These three protocols only act when a hull braces.
	var brace: bool = id in ["d_bastion", "i_brace", "i_wall"]
	var raw_need: String = str(BOON_NEED[id]) if jt(BOON_NEED.get(id)) else ""
	var need: String = "brace" if brace else raw_need
	var extra_need: String = raw_need if brace and raw_need != "" and raw_need != "brace" else ""
	if need == "": return {}
	var fx: Dictionary = BOON_FX[id][rarity]
	var ships := PackedStringArray()
	var capped := false
	var can_brace := false
	for sh in RUN["fleet"]:
		if brace and not _boon_can_brace(sh["tpl"]): continue
		if brace: can_brace = true
		var d: Dictionary = derive(sh)
		var sk: Dictionary = _ship_kit(HULLS[sh["tpl"]], d)
		if (need != "brace" and not sk.has(need)) or (extra_need != "" and not sk.has(extra_need)): continue
		if _boon_has_room(d, fx): ships.append(sh["name"])
		else: capped = true
	if brace and not can_brace: return {"brace_blocked": true}
	var result := {"need": need, "ships": ships, "capped": capped}
	if not ships.is_empty() or capped: return result
	for mod in or_(RUN.get("inventory"), []):
		for sh in RUN["fleet"]:
			if not canFitModule(sh, mod): continue
			var refitted: Dictionary = sh.duplicate()
			refitted["mods"] = sh["mods"] + [mod]
			if _boon_fits_ship(refitted, need, fx, extra_need):
				result["refit"] = mod
				return result
	for tpl in HULLS:
		if factionGate(RUN.get("fac"), tpl) != null: continue
		if _boon_fits_ship(_bare_hull(tpl), need, fx, extra_need):
			result["hull"] = true
			break
	return result

func _boon_fits_ship(ship: Dictionary, need: String, fx: Dictionary, extra_need: String = "") -> bool:
	if (need == "brace" or extra_need == "brace") and not _boon_can_brace(ship["tpl"]): return false
	var d: Dictionary = derive(ship)
	var sk: Dictionary = _ship_kit(HULLS[ship["tpl"]], d)
	if need != "" and need != "brace" and not sk.has(need): return false
	if extra_need != "" and extra_need != "brace" and not sk.has(extra_need): return false
	return _boon_has_room(d, fx)

func _boon_can_brace(tpl) -> bool:
	return _hull_can_brace(HULLS[tpl])

func _hull_can_brace(hull: Dictionary) -> bool:
	return not jt(hull.get("sq")) and not jt(FAC_GATES.get(hull.get("fac"), {}).get("noBrace"))

func _boon_has_room(derived: Dictionary, fx: Dictionary) -> bool:
	var current: Dictionary = derived["fx"]
	var with_boon := sumFx([current, fx])
	for key in fx:
		if with_boon[key] <= z0(current.get(key)): continue
		if key == "bastion" and derived["shMax"] <= 0: continue
		if key == "armor" and float(derived["armor"]) >= 0.6 - 1e-6: continue
		if key == "ev" and float(derived["ev"]) >= 45.0 - 1e-6: continue
		# Hot Tubes can hit the weapon's reload floor before the stacked bonus cap.
		if key == "torpCd" and not derived["weapons"].any(func(w): return w["k"] == "torp" and w["cd"] > 1): continue
		return true
	return false

func boonUseful(id, kit: Dictionary, min_r: int = 0) -> bool:
	if id == "d_ionlance" and RUN != null and (RUN.get("keystone") == "L_star" or hasBoon("L_star")): return false
	if id == "L_star" and RUN != null and RUN.get("keystone") == "d_ionlance": return false
	var brace: bool = id in ["i_brace", "i_wall", "d_bastion"]
	if brace and not kit.has("brace"): return false
	var n = BOON_NEED.get(id)
	if jt(n) and not jt(kit.get(n)): return false
	if RUN != null and RUN.get("fleet") is Array and not RUN["fleet"].is_empty() and BOON_FX.has(id) and BOONS.has(id):
		var b = BOONS[id]
		var eff_r := 3 if jt(b.get("leg")) else (0 if jt(b.get("duo")) else clampi(maxi(int(min_r), 1 if (jt(b.get("p")) and favourTier(b["p"]) >= 3) else 0), 0, 2))
		var fx_rows = BOON_FX[id]
		if fx_rows is Array and eff_r < fx_rows.size() and fx_rows[eff_r] is Dictionary and not fx_rows[eff_r].is_empty():
			var fx: Dictionary = fx_rows[eff_r]
			var need_str: String = "brace" if brace else (str(n) if jt(n) else "")
			var extra_need: String = str(n) if brace and jt(n) and str(n) != "brace" else ""
			var any_room := false
			for sh in RUN["fleet"]:
				if need_str != "":
					if _boon_fits_ship(sh, need_str, fx, extra_need): any_room = true; break
				else:
					if _boon_has_room(derive(sh), fx): any_room = true; break
			if not any_room: return false
	return true
func boonOfferPool(p, kit: Dictionary = fleetKit(), min_r: int = 0) -> Array:
	var pool = []
	var eaten = RUN.get("eatenCore")
	for id in BOONS.keys():
		var b = BOONS[id]; var bp = b.get("p")
		if jt(bp) and not jt(b.get("leg")) and (bp == p or RUN["patrons"].has(bp)) and not hasBoon(id) and boonUseful(id, kit, min_r) and bp != eaten: pool.append(id)
	return pool
func boonOfferDuos(p, kit: Dictionary = fleetKit()) -> Array:
	var have = boonPatrons(); var duos = []
	for id in BOONS.keys():
		var b = BOONS[id]
		if not jt(b.get("duo")) or hasBoon(id) or not boonUseful(id, kit, 0) or not b["duo"].has(p) or b["duo"].has(RUN.get("eatenCore")): continue
		var all_ok = true; var some = false
		for q in b["duo"]:
			if not (have.has(q) or q == p): all_ok = false
			if q != p and have.has(q): some = true
		if all_ok and some: duos.append(id)
	return duos
func rollBoonOffer(p, minR) -> Array:
	ensurePatrons()
	var s = RUN["sector"] if RUN != null else 1
	var kit := fleetKit()
	var pool = boonOfferPool(p, kit, int(z0(minR))); var out = []
	# First take up to two from the speaker. Keep the 3 to 1 weighting for the remaining ordinary cards.
	var own = pool.filter(func(id): return BOONS[id].get("p") == p)
	while out.size() < 2 and not own.is_empty():
		var oid = pick(own); own.erase(oid); pool.erase(oid); out.append({"id": oid, "r": rollRarity(minR, s, BOONS[oid]["p"])})
	while out.size() < 3 and not pool.is_empty():
		var total = 0
		for id in pool: total += 3 if BOONS[id].get("p") == p else 1
		var x = rnd() * total; var at = 0
		while at < pool.size() - 1:
			var weight = 3 if BOONS[pool[at]].get("p") == p else 1
			if x < weight: break
			x -= weight; at += 1
		var id = pool[at]; pool.remove_at(at); out.append({"id": id, "r": rollRarity(minR, s, BOONS[id]["p"])})
	# Append a special after any remaining ordinary cards, even if it is the only offer.
	var duos = boonOfferDuos(p, kit); var L = legendaryFor(p, minR, kit); var special = null
	if L != null: special = {"id": pick(duos), "r": 0} if (not duos.is_empty() and rnd() < 0.45) else {"id": L, "r": 3}
	elif not duos.is_empty() and (out.size() < 3 or rnd() < 0.45): special = {"id": pick(duos), "r": 0}
	if special != null:
		# Duos have a fixed effect; fleet_power_for weights Duos at Common so honouring the rare floor never inflates fleet power.
		if BOONS[special["id"]].get("duo", []).any(func(core): return favourTier(core) >= 3): special["r"] = 1
		special["r"] = maxi(int(special["r"]), int(z0(minR)))
		if out.size() >= 3: out[2] = special
		else: out.append(special)
	return out
# R1 (RWD-6): every protocol an offer from this core could show, so a reroll that cannot change the offer is refused before it charges
func boonOfferCan(p, minR) -> Array:
	ensurePatrons()
	var kit := fleetKit()
	var pool := boonOfferPool(p, kit, int(z0(minR)))
	var L = legendaryFor(p, minR, kit)
	if L != null:
		# The last slot is always special here. With two speaker cards, a reroll
		# cannot reach another Core's ordinary cards, even if the pool still has them.
		var own := pool.filter(func(id): return BOONS[id].get("p") == p)
		if own.size() >= 2: pool = own
		pool.append(L)
	return pool + boonOfferDuos(p, kit)
func legendaryFor(p, minR, kit: Dictionary = fleetKit()) -> Variant:
	if not (float(z0(minR)) >= 1): return null
	if RUN != null and p == RUN.get("eatenCore"): return null
	return eligibleLegendary(p, kit) if coreProtocolCount(p) >= 2 else null
func eligibleLegendary(p, kit: Dictionary = fleetKit()) -> Variant:
	for id in BOONS:
		var b = BOONS[id]
		if jt(b.get("leg")) and b.get("p") == p and not hasBoon(id) and boonUseful(id, kit, 3): return id
	return null
func coreProtocolCount(p) -> int:
	var n := 0
	for b in or_(RUN.get("boons"), []):
		if BOONS.has(b["id"]) and BOONS[b["id"]].get("p") == p and not jt(BOONS[b["id"]].get("leg")): n += 1
	return n

const KEYSTONE_II := BattleAPI.RulesScript.KEYSTONE_II

func flagshipOffersKeystone() -> bool:
	return RUN.sector <= 2 and not hasBoon(RUN.get("keystone"))

func keystoneOffer() -> Array:
	var kit := fleetKit()
	var pool := []
	var reserve := []
	for id in KEYSTONE_II:
		if hasBoon(id) or (jt(RUN.get("eatenCore")) and eatsCoreBoon({"id": id}, RUN.eatenCore)): continue
		if (id == "L_star" and hasBoon("d_ionlance")) or (id == "d_ionlance" and hasBoon("L_star")): continue
		if boonUseful(id, kit): pool.append(id)
		# Even a fleet without a ram build can collide. Both powers give it a guarded ram.
		elif id in ["d_jugg", "L_rook"] and not kit.has("ram") and RUN.fleet.any(func(sh):
			return _boon_has_room(derive(sh), BOON_FX[id][0])): reserve.append(id)
	if pool.size() < 3: pool.append_array(reserve)
	var counts := {}
	for core in PATRONS:
		counts[core] = RUN.boons.filter(func(b): return eatsCoreBoon(b, core)).size()
	var aspect = ASPECT_CORE.get(RUN.get("aspect"))
	var top := counts.values().max()
	var first := pool.filter(func(id): return PATRONS.keys().any(func(core):
		return top > 0 and counts[core] == top and eatsCoreBoon({"id": id}, core)))
	var second := pool.filter(func(id): return aspect != null and eatsCoreBoon({"id": id}, aspect))
	# Leave a sole Aspect match for the second slot when the first can use another.
	if second.size() == 1 and first.size() > 1: first.erase(second[0])
	var offer := []
	for slot in [first, second, pool]:
		if pool.is_empty(): break
		var options = slot.filter(func(id): return pool.has(id))
		if options.is_empty():
			options = pool.duplicate()
			if offer.is_empty() and second.size() == 1 and options.size() > 1: options.erase(second[0])
		var id = pick(options)
		pool.erase(id)
		offer.append({"id": id, "r": 3 if BOONS[id].has("leg") else 1})
	return offer

func keystoneTitle() -> String:
	var id = RUN.get("keystone")
	if not KEYSTONE_II.has(id): return ""
	return "Keystone: " + str(BOONS[id].n) + (" Mk II" if RUN.get("keystoneII") == true else "")

func keystoneNote() -> Dictionary:
	var id = RUN.get("keystone")
	if not KEYSTONE_II.has(id): return {}
	return {"slot": _offer_ids(RUN.boons).find(id), "title": keystoneTitle(),
		"bonus": " " + KEYSTONE_II[id][1] + "." if RUN.get("keystoneII") == true else ""}

func rollNodeReward(type) -> Dictionary:
	ensurePatrons()
	var ps = RUN["patrons"].filter(func(q): return q != RUN.get("eatenCore"))
	var p = pick(ps if not ps.is_empty() else RUN["patrons"])
	if type == "elite" or type == "boss": return {"k": "boon", "p": p, "min": 1}
	var x = rnd()
	if x < 0.62: return {"k": "boon", "p": p}
	if x < 0.78: return {"k": "mod"}
	if x < 0.9: return {"k": "cred"}
	return {"k": "repair"}
func flagshipOf() -> Variant:
	if RUN == null or RUN.get("fleet") == null: return null
	for s in RUN["fleet"]:
		if s["uid"] == RUN.get("flagUid"): return s
	return null
func shipValue(tpl) -> float:
	var H = HULLS.get(tpl)
	if H != null and (H.get("val") is int or H.get("val") is float): return float(H["val"])   # issue 1354: shop discounts do not lower prize, strip or scrap values
	if H != null and (H.get("cost") is int or H.get("cost") is float): return float(H["cost"])
	return 40.0 * float(or_(H.get("cp") if H != null else null, 1))
func shipScrapValue(tpl) -> float: return jsround(shipValue(tpl) * 0.35)
# issue 1290: what decommissioning pays; a ship regrown from an Eclipse core pays nothing until it has fought (core.js sellValue)
# issue 1384: after it has fought, a regrown ship pays at most what its regrow cost (corePaid), so regrow, fight, sell never profits
func sellValue(s) -> float:
	if s != null and s.get("regrown"): return 0.0
	if s != null and s.get("corePaid") != null: return minf(float(s["corePaid"]), shipScrapValue(s["tpl"]))
	var value = shipScrapValue(s["tpl"])
	return minf(value, float(s.get("purchasePaid", value)))
# Issue 4212: the one flagship auto-promotion rule for a bought hull, shared by ACT_buyHull and the shipyard preview
# (campaign/preview_op.gd), so a replacement flagship's preview carries the Aspect it will fly under.
func _outranks_fallback_flag(tpl: String, cur_flag) -> bool:
	return cur_flag is Dictionary and jt(RUN.get("flagFallback")) \
		and float(or_(HULLS[tpl].get("cp"), 1)) > float(or_(HULLS[cur_flag["tpl"]].get("cp"), 1))
# True when `incoming`, bought now, takes the flag: with no flagship it must win ensureFlagship's order (command points, then
# hull; the fleet keeps a tie, as the stable sort does), and over a fallback flagship it must have more command points.
func buy_takes_flag(incoming: Dictionary) -> bool:
	if RUN == null or not (RUN.get("fleet") is Array) or not HULLS.has(incoming.get("tpl")): return false
	var cur = flagshipOf()
	if cur != null: return _outranks_fallback_flag(str(incoming["tpl"]), cur)
	var cp_new := float(or_(HULLS[incoming["tpl"]].get("cp"), 1))
	var hp_new := float(derive(incoming)["maxHp"])
	for sh in RUN["fleet"]:
		var cp_s := float(or_(HULLS[sh["tpl"]].get("cp"), 1))
		if cp_s > cp_new or (cp_s == cp_new and float(derive(sh)["maxHp"]) >= hp_new): return false
	return true
func ensureFlagship(mark_fallback: bool = false) -> Variant:
	if RUN == null or RUN.get("fleet") == null or RUN["fleet"].size() == 0: return null
	if flagshipOf() == null:
		var f = ssort(RUN["fleet"].duplicate(), func(a, b): return or_(float(or_(HULLS[b["tpl"]].get("cp"), 1)) - float(or_(HULLS[a["tpl"]].get("cp"), 1)), float(derive(b)["maxHp"]) - float(derive(a)["maxHp"])))[0]
		RUN["flagUid"] = f["uid"]
		if mark_fallback and float(or_(HULLS[f["tpl"]].get("cp"), 1)) <= 2.0:
			RUN["flagFallback"] = true
		else:
			RUN.erase("flagFallback")
		return f
	return flagshipOf()
func runFx() -> Dictionary:
	return Derive.run_fx(RUN, RELICS)
func mkWeapon(id, arc, fx) -> Dictionary:
	return Derive.mk_weapon(id, arc, fx, W_)
func derive(ship: Dictionary) -> Dictionary:
	var stats := Derive.derive(ship, RUN, TB, HULLS, FACTIONS, MODULES, PERKS, ASPECTS, RELICS, ADMIRALS, W_, FAC_WNAMES, FAC_WTRAIT, RARITY)
	return BattleAPI.RulesScript.withKeystone(stats, RUN, TB.FX_CAPS)
# Issues 1556, 4212 and 4564: hull debt. A change that would take the hull under 1 records what it could not take, and any
# later gain in max hull pays that back first, so stripping a refit or the flag, repairing and putting it back never adds
# hull. It stays through battles, paid repairs, repair stops, partial heals and damage. Only a free full restore ends it: that
# would have filled the unstripped ship too. Issue 4590: a battle used to end it, so strip, fight and refit was free hull.
# One hull adjustment for every max-hull change, one ship (changeShip) or the fleet (changeFleet: relics, protocols, the Aspect).
func changeShip(ship: Dictionary, fn: Callable) -> void:
	var before = derive(ship)["maxHp"]; fn.call(ship); adjustHull(ship, before, derive(ship)["maxHp"])
func adjustHull(ship: Dictionary, before, after) -> void:
	var owed := _hull_debt(ship)
	var hp = float(ship["hp"]) + (after - before)
	if after > before:
		var pay := minf(owed, float(after - before))
		hp -= pay; owed -= pay
	if hp < 1:
		owed += 1 - hp
		hp = 1
	ship["hp"] = clampv(hp, 1, after)
	_set_hull_debt(ship, owed)
# hpOwed is [amount]. Older saves wrote [amount, the hull it left], which counts only while the hull still matches, and kept
# the flagship's share apart in flagOwed.
static func _hull_debt(ship: Dictionary) -> float:
	var flag = ship.get("flagOwed")
	var owed := maxf(0.0, float(flag)) if flag is float or flag is int else 0.0
	var record = ship.get("hpOwed")
	if record is Array and not record.is_empty() and record.all(func(v): return v is float or v is int):
		if record.size() == 1 or float(ship["hp"]) == float(record[1]): owed += maxf(0.0, float(record[0]))
	return owed
static func _set_hull_debt(ship: Dictionary, owed: float) -> void:
	ship.erase("flagOwed")
	if owed > 0.0: ship["hpOwed"] = [owed]
	else: ship.erase("hpOwed")
func changeFleet(fn: Callable) -> void:
	var b = []
	for s in RUN["fleet"]: b.append(derive(s)["maxHp"])
	fn.call()
	for i in range(RUN["fleet"].size()):
		var s = RUN["fleet"][i]; adjustHull(s, b[i], derive(s)["maxHp"])
func commandCap() -> float:
	if RUN == null: return 0.0
	var base: float = float(RUN["cpCap"]) if _finite_cap(RUN) else 0.0
	var relics = RUN.get("relics")
	if not relics is Array: return base
	return base + (1.0 if relics.has("ledger2") else 0.0) + float(z0(runFx().get("bossCp")))   # issue 4942 Mandate Registry Relay
func fleetCP() -> float:
	var t = 0.0
	for s in RUN["fleet"]: t += float(HULLS[s["tpl"]]["cp"])
	return t
func _warn_over_command_limit(out: Array) -> void:
	if fleetCP() > commandCap():
		out.append("Your fleet is over its command limit. You keep every ship, but need room before adding another.")
func priceMult() -> float:
	var c = sectorCond()
	return (0.85 if jt(META["unlocked"].get("wrights")) else 1.0) * (1.25 if heatOn("h_coffers") else 1.0) * float(or_(c.get("price") if c != null else null, 1))
func hullDiscount() -> float:
	if RUN == null or RUN.get("fac") != "sunward": return 0.0
	return float(clampi(int(z0(RUN.get("sunwardNames"))), 0, 3) * 30)
func heatOn(k) -> bool: return RUN != null and RUN.get("heat") is Array and RUN["heat"].has(k)
const PKG3A_PATCH := 0.11           # the free hull patch after a win
const PKG3A_EXTRACT_BONUS := 0.4    # a Breakthrough won by getting ships out pays this much more...
const PKG3A_EXTRACT_MIN := 35.0     # ...and at least this many credits more
func repairMult() -> float:
	var c = sectorCond()
	return (0.5 if heatOn("h_repair") else 1.0) * float(or_(c.get("repair") if c != null else null, 1))
# issue 1178 (R335, the 1085 sim pick): the Chorus pay for hull work (repairs, new hulls, Marks) in biomass; everyone else in credits.
# Twin of core.js hullKey / hullFunds / hullPay.
func hullKey() -> String: return "bio" if RUN != null and RUN.get("fac") == "chorus" else "credits"
func hullFunds() -> float: return float(z0(RUN.get(hullKey()))) if RUN != null else 0.0
func hullPay(c) -> void: RUN[hullKey()] = hullFunds() - float(c)
func hullWord() -> String: return "biomass" if hullKey() == "bio" else "credits"
func _is_chorus() -> bool: return RUN != null and RUN.get("fac") == "chorus"
func _add_currency(amount: float, run = RUN) -> void:
	var k := "bio" if run.get("fac") == "chorus" else "credits"
	run[k] = float(z0(run.get(k))) + amount
# issue 1484 (R382) & issue 3627: the Chorus pay for refits, protocol rerolls and the late market in biomass only.
# Every other fleet pays these in credits.
func shopKey(_c = 0) -> String: return "bio" if RUN != null and RUN.get("fac") == "chorus" else "credits"
func shopCan(c) -> bool: return RUN != null and float(z0(RUN.get(shopKey(c)))) >= float(c)
func shopPay(c) -> void:
	var k = shopKey(c); RUN[k] = float(z0(RUN.get(k))) - float(c)
func shopWord(_c = 0) -> String:
	if RUN == null or RUN.get("fac") != "chorus": return ""
	return " biomass"
func mkCost(s) -> float: return jsround((40.0 * float(HULLS[s["tpl"]]["cp"]) * float(s["mk"]) + 30.0) * priceMult())
# Issue 4049 Package 2A: a captain chooses a behavior perk only on reaching Captain (rank 2) and Fleet captain (rank 4);
# the ranks between still raise the title and count toward the next perk.
const PERK_RANKS := [2, 4]
func perksDueAt(rank) -> int:
	var n := 0
	for r in PERK_RANKS:
		if float(rank) >= float(r): n += 1
	return n
func addXp(ship, n) -> void:
	var c = ship["cap"]; c["xp"] = float(c["xp"]) + jsround(float(n) * (1.0 + float(z0(runFx().get("xpPct")))))
	while float(c["rank"]) < RANKS.size() - 1 and float(c["xp"]) >= float(RANK_XP[int(c["rank"]) + 1]):
		c["rank"] = float(c["rank"]) + 1
		if PERK_RANKS.has(int(c["rank"])): c["pending"] = float(c["pending"]) + 1
func modulePool() -> Array:
	var kit = fleetKit(); var all = MODULES.keys(); var ok = []
	for m in all:
		if (not jt(MOD_NEED.get(m)) or jt(kit.get(MOD_NEED[m]))) and not _refit_spent(m): ok.append(m)
	return ok if ok.size() >= 3 else all
# Issue 4564: true when every ship this refit suits already has all of its effect, so another copy would do nothing.
func _refit_spent(m: String) -> bool:
	var ships: Array = (RUN["fleet"] if RUN != null else []).filter(func(s): return _refit_suits(s, m))
	return not ships.is_empty() and not ships.any(func(s): return _refit_adds(s, m))
func randomModule() -> Variant: return pick(modulePool())
func modName(m) -> String:
	var f = RUN["fac"] if RUN != null and jt(RUN.get("fac")) else "sunward"
	if MOD_NAMES.has(f) and jt(MOD_NAMES[f].get(m)): return MOD_NAMES[f][m]
	return MODULES[m]["n"]
# issue 1653: the effect line, then the flavour line when the salvage has one (the card footer)
func relicDesc(r) -> String:
	var d := str(RELICS[r]["d"])
	if _is_chorus():
		if r == "ledger": return "+25% " + hullWord() + " from battles."
		if r == "salvage": return "After each battle, gain 15 " + hullWord() + " and regrow 8% carapace."
		if r == "ledger2": return "+1 fleet command point, but battles yield 10% less " + hullWord() + "."
		d = d.replace("credits", hullWord())
	return d
func relicText(r) -> String: return relicDesc(r) + (("\n" + str(RELICS[r]["fl"])) if jt(RELICS[r].get("fl")) else "")
# Issue 4525: what a relic's card shows (RELIC_CARDS): its mark, its figure, one short line and one flavour sentence.
func relicIcon(r) -> String: return str(RELIC_CARDS[r]["icon"])
func relicFigure(r) -> String: return str(RELIC_CARDS[r]["fig"]).replace("credits", hullWord())
func relicShort(r) -> String:
	if _is_chorus() and r == "salvage": return "Regrows 8% carapace after each win."
	return str(RELIC_CARDS[r]["short"])
func relicFlavour(r) -> String: return str(or_(RELICS[r].get("fl"), RELIC_CARDS[r].get("fl", "")))
func relicName(r) -> String:
	var f = RUN["fac"] if RUN != null and jt(RUN.get("fac")) else "sunward"
	if RELIC_NAMES.has(f) and jt(RELIC_NAMES[f].get(r)): return RELIC_NAMES[f][r]
	return RELICS[r]["n"]
func runWord(fac = null) -> String:
	var f = fac if jt(fac) else (RUN["fac"] if RUN != null and jt(RUN.get("fac")) else "sunward")
	return or_(RUN_WORD.get(f), "run")
func _is_late_sector3() -> bool:
	if RUN == null or int(z0(RUN.get("sector"))) < 3 or not (RUN.get("map") is Dictionary): return false
	var id = or_(RUN.get("curNode"), RUN.get("pos"))
	var node = findNode(id) if id != null else null
	# Last two stops before the sector flagship, including the flagship column.
	return node != null and int(node["col"]) >= RUN["map"]["cols"].size() - 3
# Usefulness for existing saves is separate from eligibility for new drops.
func relicUseful(r, fleet: Array = _fleet_or_empty()) -> bool:
	if r == "lattice": return jt(fleetKit(fleet).get("shields"))
	if r == "logbook":
		if _is_late_sector3(): return false
		return _logbook_ranks_open(fleet)
	if r == "martyr" or r == "lastlight": return fleet.size() > 1
	# issue 1653 offer gates for the new salvage: each needs the fleet shape it works with
	if r == "spotter": return fleet.any(func(s): return HULLS.has(s["tpl"]) and HULLS[s["tpl"]].get("ab") == "launch")
	if r == "coolant": return fleet.any(func(s): return HULLS.has(s["tpl"]) and jt(HULLS[s["tpl"]].get("ab")) and HULLS[s["tpl"]].get("ab") != "launch")
	if r == "ram":
		if fleet.is_empty(): return RUN != null and jt(TB.RAM_FAC.get(RUN.get("fac")))
		return jt(fleetKit(fleet).get("ram"))
	if r == "armourweave":
		if fleet.is_empty(): return RUN != null and not jt(FAC_GATES.get(RUN.get("fac"), {}).get("noBrace"))
		return jt(fleetKit(fleet).get("brace"))
	return true
# the Logbook can still teach a captain: one below the top rank
func _logbook_ranks_open(fleet: Array = _fleet_or_empty()) -> bool:
	return fleet.any(func(s): return s.get("cap") is Dictionary and float(z0(s["cap"].get("rank"))) < RANKS.size() - 1)
const UNIQUE_REFITS := ["chaser", "impact_bracing", "relay"]
# R1 (MOD-3, Codex PR #1): a refit fits only where it can do something: a free slot, the hull type it is for, the weapon or system it improves
func canFitModule(sh, m) -> bool:
	if not (sh is Dictionary) or not (m is String) or not MODULES.has(m): return false
	var t = HULLS.get(sh.get("tpl"))
	if t == null or not (sh.get("mods") is Array) or sh["mods"].size() >= int(z0(t.get("slots"))): return false
	if not _refit_suits(sh, m): return false
	if m in UNIQUE_REFITS and sh["mods"].has(m): return false
	return _refit_adds(sh, m)
# the hull has the weapon or system this refit improves
func _refit_suits(sh: Dictionary, m: String) -> bool:
	var t: Dictionary = HULLS[sh["tpl"]]
	var md = MODULES[m]
	if jt(md.get("only")) and t.get("ab") != md["only"]: return false
	var need = MOD_NEED.get(m)
	if need == "shields": return float(z0(t.get("sh"))) > 0.0
	if need == "carrier": return t.get("ab") == "launch" and float(z0(t.get("hangar"))) > 0.0
	if need == "brace": return not (FAC_GATES.has(t.get("fac")) and jt(FAC_GATES[t["fac"]].get("noBrace")))   # issue 1653: never on hulls that cannot brace
	if need == "chaser":   # issue 1653: a fixed fore or flank weapon to swivel
		return t.get("w", []).any(func(pair): return W_.has(pair[0]) and pair[1] in FIXED_ARCS)
	var kind = {"batt": "battery", "lance": "lance", "torp": "torp", "flak": "flak"}.get(need)
	if kind == null: return not jt(need)
	return t.get("w", []).any(func(pair): return W_.has(pair[0]) and W_[pair[0]].get("k") == kind)
# Blocks duplicate copies of non-stacking or already-capped refits on one ship. Issue 4564: salvage, protocols, the admiral
# and the Aspect fill the same limits as the refits do, so the ship's whole effect total is what counts.
func _refit_adds(sh: Dictionary, m: String) -> bool:
	if m == "impact_bracing" and _ram_recoil_immune(sh): return false   # issue 4212: no recoil left to cut
	var mfx = MODULES[m].get("fx")
	if not (mfx is Dictionary) or mfx.is_empty(): return true
	var full: bool = _is_full_ship(sh)
	var derived: Dictionary = derive(sh) if full else {}
	var cur: Dictionary = derived["fx"] if full else sumFx(sh["mods"].map(func(x): return MODULES.get(x, {}).get("fx")))
	var nxt := sumFx([cur, mfx])
	for k in mfx.keys():
		if float(z0(nxt.get(k))) <= float(z0(cur.get(k))) + 1e-9: continue
		if full and k == "armor" and float(derived["armor"]) >= 0.6 - 1e-6: continue
		if full and k == "ev" and float(derived["ev"]) >= 45.0 - 1e-6: continue
		return true
	return false
# derive() reads these. A yard probe or a catalog card may hold only a hull and its refits.
func _is_full_ship(sh: Dictionary) -> bool:
	return sh.has("uid") and HULLS.has(sh.get("tpl")) and sh.get("cap") is Dictionary and sh["cap"].has("perks")
# Issue 4212: a ship that already takes no ram recoil, from the Iron Ram Charter (rules.gd ramInfo: no recoil on a player
# ram) or a full ramGuard from its other sources (Ramming Rig, Juggernaut, Rook). Impact Bracing would do nothing on it.
func _ram_recoil_immune(sh: Dictionary) -> bool:
	if RUN is Dictionary and RUN.get("relics") is Array and (RUN["relics"] as Array).has("ram"): return true
	return _is_full_ship(sh) and float(z0(derive(sh)["fx"].get("ramGuard"))) >= 1.0
# Issue 2029 item 8: why a refit cannot go on a ship, in words ("" when it fits). The item that fills the slot is named, or
# the class is said to have no slot of the kind the refit needs. Never changes what canFitModule answers.
func fitBlock(sh, m) -> String:
	if canFitModule(sh, m): return ""
	var t = HULLS.get(sh.get("tpl")) if sh is Dictionary else null
	if t == null or not (m is String) or not MODULES.has(m): return "That refit cannot go there."
	var cls = str(t.get("n", "ship")); cls = cls if cls.begins_with("The ") else "The " + cls
	if int(z0(t.get("slots"))) <= 0: return cls + " has no refit slot."
	if m == "impact_bracing" and _ram_recoil_immune(sh): return "This ship already takes no ram recoil, so " + modName(m) + " has nothing to do."
	if not _refit_suits(sh, m):
		var md = MODULES[m]; var need = MOD_NEED.get(m)
		if jt(md.get("only")) and t.get("ab") != md["only"]: return cls + " has no " + {"launch": "launch bay"}.get(md["only"], "slot of that kind") + " for this refit."
		if need == "brace": return cls + " cannot brace, so this refit has nothing to do."
		var what = {"shields": "shield", "carrier": "hangar", "chaser": "fore or flank gun to swivel", "batt": "battery", "lance": "lance", "torp": "torpedo tube", "flak": "flak gun"}.get(need, "slot of that kind")
		return cls + " has no " + what + " for this refit."
	if sh.get("mods") is Array and sh["mods"].size() < int(z0(t.get("slots"))):
		if sh["mods"].has(m): return modName(m) + " is already fitted on this ship."
		return modName(m) + " is already at its limit on this ship."
	var held = []
	for x in sh["mods"]: held.append(modName(x) if MODULES.has(x) else str(x))
	return ("Slot taken by " if held.size() == 1 else "Slots taken by ") + " and ".join(held) + "."
# The same three retired pieces stay readable on old fleets. Never roll them again,
# even to refill an old preview or a Hunter's pair.
const RETIRED_DROP_RELICS := ["ledger", "logbook", "salvage"]
func relicPool(fleet: Array = _fleet_or_empty()) -> Array:
	return RELICS.keys().filter(func(r): return not RETIRED_DROP_RELICS.has(r) and not jt(RELICS[r].get("boss")) and not RUN["relics"].has(r) and relicUseful(r, fleet))
# Issue 4942: the six trophies come only from a flagship's vault. "fill" is the ordinary pool, for a late run that holds nearly all six.
func bossRelicPool(fill: Array, fleet: Array = _fleet_or_empty()) -> Array:
	var pool: Array = RELICS.keys().filter(func(r): return jt(RELICS[r].get("boss")) and not RUN["relics"].has(r) and relicUseful(r, fleet))
	return pool if pool.size() >= 3 else pool + fill
func randomRelic(fleet: Array = _fleet_or_empty()) -> Variant:
	var pool := relicPool(fleet)
	return pick(pool) if pool.size() > 0 else null
# Issue 4397: what a piece's "fit" tags are read against: the fleet's kit, "wide" for four or more ships and "active" for
# three or more with an ability to use.
func _relic_build() -> Dictionary:
	var build := fleetKit()
	var ships: Array = RUN["fleet"]
	if ships.size() >= 4: build["wide"] = 1
	if ships.filter(func(s): return jt(HULLS[s["tpl"]].get("ab")) and HULLS[s["tpl"]]["ab"] != "launch").size() >= 3: build["active"] = 1
	return build
# Issue 4397: a flagship's vault leans toward pieces from the faction you beat ("src") and pieces your fleet can use ("fit").
# It offers one of each and an open slot, or whatever a short pool has left. The caller has already shuffled the pool, so the
# campaign's later rolls stay where they were and the picks come from a side stream, as the elite previews do.
const VAULT_SRC_WEIGHT := 2.0
const VAULT_FIT_WEIGHT := 2.0
func _vault_offer(pool: Array, foe: String) -> Array:
	var stream := JSM.RandomStream.new()
	stream.rnd_seed((rng.rng_u32() ^ 0x5B1D4397) & 0xFFFFFFFF)
	var build := _relic_build()
	var from_foe := func(r): return RELICS[r].get("src", []).has(foe)
	var fits := func(r): return RELICS[r].get("fit", []).any(func(tag): return build.has(tag))
	var left := pool.duplicate()
	var offer := []
	for slot in [from_foe, fits, func(_r): return true]:
		if left.is_empty(): break
		var choices := left.filter(slot)
		if choices.is_empty(): choices = left
		var weights := choices.map(func(r): return 1.0 + (VAULT_SRC_WEIGHT if from_foe.call(r) else 0.0) + (VAULT_FIT_WEIGHT if fits.call(r) else 0.0))
		var roll: float = stream.rnd() * weights.reduce(func(sum, w): return sum + w, 0.0)
		var at := 0
		while at < choices.size() - 1 and roll >= weights[at]:
			roll -= weights[at]; at += 1
		offer.append(choices[at]); left.erase(choices[at])
	return offer

# Issue 4049 Package 3A: each elite stop's two-piece salvage offer is rolled with the map and shown on it, so a route can aim at
# a known piece. A side stream seeded from the campaign stream's state (read, never advanced) keeps the map and every later
# campaign roll independent of the previews. Elites in one sector offer different pieces while the pool allows.
# Returns the side stream's seed; genSector keeps it on the map as pkg3aSeed, so a
# Hunter stop's pair (eliteRelicOffer) is rolled from it later without the campaign stream.
func _pkg3a_preview_relics(cols: Array, s: int) -> int:
	var base := (rng.rng_u32() ^ JSM.imul(s + 7, 0x9E3779B9) ^ 0x2545F491) & 0xFFFFFFFF
	if not (RUN is Dictionary) or not (RUN.get("relics") is Array) or not (RUN.get("fleet") is Array): return base
	var stream := JSM.RandomStream.new()
	stream.rnd_seed(base)
	var shown := []
	var available := relicPool(); available.sort()
	for col in cols:
		for n in col:
			if n["type"] != "elite": continue
			var pool := available.duplicate()
			_pkg3a_shuffle(pool, stream)
			var offer: Array = pool.filter(func(r): return not shown.has(r)).slice(0, 2)
			for r in pool:
				if offer.size() >= 2: break
				if not offer.has(r): offer.append(r)
			n["relicOffer"] = offer; shown.append_array(offer)
	return base
func _pkg3a_shuffle(pool: Array, stream) -> void:
	for i in range(pool.size() - 1, 0, -1):   # Fisher-Yates on the side stream
		var j := int(floor(stream.rnd() * float(i + 1))); var t = pool[i]; pool[i] = pool[j]; pool[j] = t
# The salvage a stop offers, read without a random draw so the map, the hover, the lock and the win agree.
# An elite stop offers its previewed pair, less any piece you have taken since. A Hunter fight on any stop but the flagship's
# (battle_node_kind makes it an elite fight) offers a pair rolled on a side stream seeded from the map's pkg3aSeed and the
# stop's id, so the stop he starts on and a stop his full clock moves him to both name their pair before you commit. A gap
# is filled by the first eligible piece by name that no other unvisited elite shows, and only then by one it does; the
# elites are filled in map order first, so two of them never fill the same gap with the same piece while the pool allows.
# A previewed piece stays even if a ship loss makes it less useful; _enter_battle_node locks the pair before the fight for
# that reason. [] for a stop that pays no elite salvage.
func eliteRelicOffer(n: Dictionary) -> Array:
	var stored: bool = n.get("relicOffer") is Array
	if not stored and not _offers_elite_salvage(n): return []
	var cols: Array = RUN["map"]["cols"] if RUN.get("map") is Dictionary else []
	var keys := relicPool(); keys.sort()
	var elites := []; var locked_hunters := []; var held := {}
	for col in cols:
		for m in col:
			if jt(m.get("done")) or not (m.get("relicOffer") is Array): continue
			if m["type"] == "elite":
				var kept := _pkg3a_kept(m["relicOffer"]); elites.append([m, kept])
				for r in kept: held[r] = true
			elif _offers_elite_salvage(m):
				# Astra 6.3 R3: a Hunter stop locked on entry and retreated from stays unbeaten on the map,
				# so reserve its locked pair alongside elites before rolling any other unlocked Hunter stop.
				var hkept := _pkg3a_kept(m["relicOffer"]); locked_hunters.append([m, hkept])
				for r in hkept: held[r] = true
	for e in elites:
		_pkg3a_fill(e[1], keys, held)
		if is_same(e[0], n): return e[1]
	for h in locked_hunters:
		_pkg3a_fill(h[1], keys, held)
		if is_same(h[0], n): return h[1]
	if stored:   # an off-map stop, or a locked stop the Hunter no longer holds
		var pair := _pkg3a_kept(n["relicOffer"])
		_pkg3a_fill(pair, keys, held)
		return pair
	# Astra 6.3 R2/R3: his unlocked stops roll in map order after elites and locked unbeaten Hunter stops,
	# each kept off every reserved piece before it so two routes onto him never duplicate while the pool allows.
	var elite_held := held.duplicate()
	for col in cols:
		for m in col:
			if m.get("relicOffer") is Array or not _offers_elite_salvage(m): continue
			var roll := _pkg3a_hunter_roll(m, keys, held)
			if is_same(m, n): return roll
			for r in roll: held[r] = true
	return _pkg3a_hunter_roll(n, keys, elite_held)   # a stop that is not on the map
# His pair for one unlocked stop: the eligible pieces shuffled on the stop's side stream, the first two no other stop holds,
# else the first two at all.
func _pkg3a_hunter_roll(n: Dictionary, keys: Array, held: Dictionary) -> Array:
	var pool := keys.duplicate()
	var stream := JSM.RandomStream.new()
	stream.rnd_seed(_pkg3a_stop_seed(n))
	_pkg3a_shuffle(pool, stream)
	var roll: Array = pool.filter(func(r): return not held.has(r)).slice(0, 2)
	for r in pool:
		if roll.size() >= 2: break
		if not roll.has(r): roll.append(r)
	return roll
# Older maps lack previews. Roll their elites on the same deterministic side stream as Hunter stops.
func _offers_elite_salvage(n: Dictionary) -> bool:
	if n.get("type") == "boss" or jt(n.get("done")) or not (RUN.get("map") is Dictionary): return false
	if n.get("type") == "elite": return true
	var N = hunterRead()
	return jt(N) and hunterNodeIs(n, N)
func _pkg3a_kept(offer: Array) -> Array:
	var pair := []
	for r in offer:
		if RELICS.has(r) and not RETIRED_DROP_RELICS.has(r) and not RUN["relics"].has(r) and not pair.has(r): pair.append(r)
	return pair
func _pkg3a_fill(pair: Array, keys: Array, held: Dictionary) -> void:
	for shared in [false, true]:
		for r in keys:
			if pair.size() >= 2: return
			if pair.has(r) or (held.has(r) and not shared): continue
			pair.append(r); held[r] = true
# The side stream seed for one stop: the map's pkg3aSeed (a map rolled before it was kept uses its sector) mixed with the id.
func _pkg3a_stop_seed(n: Dictionary) -> int:
	var m = RUN.get("map")
	var base: int = int(z0(m.get("pkg3aSeed"))) if m is Dictionary and m.has("pkg3aSeed") else JSM.imul(int(z0(RUN.get("sector"))) + 7, 0x9E3779B9)
	var h := (base ^ 0x811C9DC5) & 0xFFFFFFFF
	for b in str(n.get("id", "")).to_utf8_buffer(): h = JSM.imul(h ^ b, 0x01000193)
	return h
func equivHull(tpl, fac) -> Variant:
	if not jt(fac) or fac == "sunward" or HULLS[tpl].get("fac") == fac: return tpl
	var T = HULLS[tpl]; var ros = []
	for h in (FACTIONS[fac].get("roster") if FACTIONS.has(fac) and FACTIONS[fac].get("roster") != null else []):
		if HULLS.has(h) and not jt(HULLS[h].get("boss")): ros.append(h)
	if ros.size() == 0: return tpl
	var pool = ros
	if T.get("ab") == "launch":
		pool = []
		for h in ros:
			if HULLS[h].get("ab") == "launch": pool.append(h)
	if pool.size() == 0: pool = ros
	var a = pool[0]
	for h in pool:
		var dh = absf(float(HULLS[h]["cp"]) - float(T["cp"])); var da = absf(float(HULLS[a]["cp"]) - float(T["cp"]))
		if dh < da or (dh == da and float(HULLS[h]["cp"]) > float(HULLS[a]["cp"])): a = h
	return a
# The two lesson fights have fixed enemies. Issue 4564: a player who flies one of them meets the Crusade in its place.
func _lesson_foe(number: int) -> String:
	var foe := "meridian" if number == 1 else "hullbreakers"
	return "sunward" if RUN.get("fac") == foe else foe
func nodeFaction(n) -> String:
	var main = RUN["map"]["fac"]
	if n["type"] in ["battle", "elite"]:
		var lesson := node_teaching_battle(n, n["type"])
		if lesson in [1, 2]: return _lesson_foe(lesson)
	if not jt(RUN.get("foes")) or n["type"] != "battle": return main
	var h = 0
	for ch in (String(n["id"]) + numstr(RUN["sector"])): h = (h * 31 + ch.unicode_at(0)) & 0xFFFFFFFF
	var hs = h if h < 0x80000000 else h - 0x100000000   # JS h>>3 is a signed 32-bit shift
	return RUN["foes"][3 + (hs >> 3) % 2] if h % 5 == 0 else main

# ---------------- battle.js helpers the campaign uses ----------------
func rollBattleEvent(cfg, force) -> Variant:
	if cfg == null or (cfg.get("teachingGate") == true and cfg.get("teachingBattle") == 1) or (cfg is Dictionary and BattleAPI.RulesScript.is_boss_battle(cfg)): return null
	if cfg.get("teachingGate") == true and cfg.get("teachingBattle") == 2: force = "reinf_enemy"
	if not jt(force) and rnd() > 0.45: return null
	var k = force if (jt(force) and BEVENTS.has(force)) else pick(BEVENTS.keys())
	return {"k": k, "warnR": 2, "r": ri(3, 4)}
func cheapHull(fac) -> Variant:
	var F = FACTIONS.get(fac) if FACTIONS.has(fac) else FACTIONS["sunward"]
	var l = []
	for id in F["roster"]:
		if HULLS.has(id) and not jt(HULLS[id].get("boss")) and HULLS[id].get("ab") != "launch": l.append(id)
	l = ssort(l, func(a, b): return or_(float(or_(HULLS[a].get("cp"), 1)) - float(or_(HULLS[b].get("cp"), 1)), float(HULLS[a]["hp"]) - float(HULLS[b]["hp"])))
	return l[0] if l.size() > 0 else F["roster"][0]
func pickRegion(fac) -> Variant:
	var used = RUN["regionsUsed"] if RUN != null and RUN.get("regionsUsed") != null else []
	var base = FAC_REGION.get(fac) if FAC_REGION.has(fac) else REGIONS.keys()
	var pool = []
	for k in base:
		if not used.has(k): pool.append(k)
	var r = pick(pool if pool.size() > 0 else (FAC_REGION.get(fac) if FAC_REGION.has(fac) else ["frontier"]))
	if RUN != null: RUN["regionsUsed"] = used + [r]
	return r
func regionMap(reg, c, COLS) -> Variant:
	if not REGIONS.has(reg): return null
	var R = REGIONS[reg]["route"]
	return R[min(R.size() - 1, int(floor(float(c) / float(or_(COLS, 7)) * R.size())))]
func rollBiome(region) -> Dictionary:
	var R = REGION_BIOME.get(region) if region != null and REGION_BIOME.has(region) else {"rock": ROCK_KINDS.keys(), "planet": [0, 1, 2, 3, 4, 5, 6, 7], "station": ["ring", "rig", "spire"]}
	var rock = pick(R["rock"]); var planet = pick(R["planet"]); var station = pick(R["station"])
	return {"rock": rock, "planet": planet, "station": station}
# R1 (Nov 1, Ryan): never the dead star in sector 1; it stays a set piece for later sectors (sec defaults to the run's sector)
func fitEncounter(n, sec = null) -> void:
	if n == null or not jt(n.get("enc")): return
	if n["enc"] == "defend": n["map"] = "station"
	var s1 = float(sec if sec != null else (or_(RUN.get("sector"), 1) if RUN != null else 1)) == 1.0
	if n.get("shape") == "deadstar" and (s1 or (jt(n.get("map")) and not DEEP_MAPS.has(n["map"]))):
		var sh = []
		for x in ENCOUNTERS[n["enc"]]["shapes"]:
			if x != "deadstar": sh.append(x)
		n["shape"] = pick(sh if sh.size() > 0 else ["open"])
func bossEncounter() -> Dictionary:
	var enc = pick(TB.BOSS_ENC); var sh = []   # R63 boss objective table (battle.js BOSS_ENC): no Decapitation
	for s in ["open", "ring", "archipelago", "shoals"]:
		if ENCOUNTERS[enc]["shapes"].has(s): sh.append(s)
	return {"enc": enc, "shape": pick(sh if sh.size() > 0 else ["open"])}
func rollEncounter(kind, col) -> Dictionary:
	if kind == "boss": return bossEncounter()
	var enc = "rout" if float(col) == 0 else pick(ENC_POOL)
	return {"enc": enc, "shape": pick(ENCOUNTERS[enc]["shapes"])}
func effArch(arch, fac) -> Variant:
	return BattleAPI.RulesScript.enemy_archetype(arch, fac, FACTIONS, HULLS)

# ---------------- sector map generation ----------------
func _is(n, types: Array) -> bool: return types.has(n["type"])
# Issue 3615: count stops of one type in a column.
func _col_type_count(col: Array, t: String) -> int:
	var n := 0
	for stop in col:
		if stop["type"] == t: n += 1
	return n
# Issue 3615: check per-column encounter invariants before committing an inter-column swap.
func _col_constraints_ok(col: Array, ci: int) -> bool:
	var fights := 0
	var rests := 0
	var has_shipyard := false
	var has_elite := false
	for stop in col:
		var t: String = str(stop["type"])
		if ci == 1 and (t == "elite" or t == "drydock"): return false
		if t == "battle" or t == "elite": fights += 1
		# Issue 4049 Package 2A: the mid-sector repair dock (once Field repairs) may share a column with a shipyard, as before
		if t == "shipyard": rests += 1
		if t == "shipyard": has_shipyard = true
		if t == "elite": has_elite = true
	return fights >= 1 and rests <= 1 and (ci != 3 or has_shipyard) and (ci != 4 or has_elite)
# Issue 3615: satisfy per-column copy limits (<= ceil(N/2)) via type-conserving swaps across columns 1..4 first,
# preserving the sector encounter mix without consuming RNG; fall back to a single-stop rewrite only when no legal swap exists.
func _rebalance_sector_types(cols: Array) -> void:
	const SWAP_PREF := ["battle", "event", "drydock", "elite", "shipyard"]
	for ci in range(1, 5):
		var col: Array = cols[ci]
		var max_c := mini(cols[ci - 1].size(), ceili(float(col.size()) * 0.5))
		for stop in col:
			var t: String = str(stop["type"])
			if _col_type_count(col, t) <= max_c: continue
			var swapped := false
			for want_t in SWAP_PREF:
				if want_t == t or _col_type_count(col, want_t) >= max_c: continue
				for cj in range(1, 5):
					if cj == ci: continue
					var other: Array = cols[cj]
					var max_other := mini(cols[cj - 1].size(), ceili(float(other.size()) * 0.5))
					if _col_type_count(other, t) >= max_other: continue
					for o in other:
						if o["type"] != want_t: continue
						stop["type"] = want_t
						o["type"] = t
						if _col_constraints_ok(col, ci) and _col_constraints_ok(other, cj):
							swapped = true
							break
						stop["type"] = t
						o["type"] = want_t
					if swapped: break
				if swapped: break
			if not swapped:
				var replacement := "event" if t == "battle" else "battle"
				# A three-way opening needs all three legal types.
				if ci == 1 and _col_type_count(col, replacement) >= max_c:
					replacement = "shipyard"
				stop["type"] = replacement
	var c5: Array = cols[5]
	var max_c5 := mini(cols[4].size(), ceili(float(c5.size()) * 0.5))
	for stop in c5:
		var t5: String = str(stop["type"])
		if _col_type_count(c5, t5) <= max_c5: continue
		var best_r := "drydock"
		var best_cnt := 99
		for cand_r in ["shipyard", "drydock"]:
			if cand_r == t5: continue
			var cnt := _col_type_count(c5, cand_r)
			if cnt < best_cnt:
				best_cnt = cnt
				best_r = cand_r
		stop["type"] = best_r
# Issue 3615: interleave repeated stop types so adjacent lanes stay distinct without consuming RNG.
func _interleave_col(col: Array) -> Array:
	var n := col.size()
	if n <= 2: return col
	var adjacent_repeat := false
	for i in range(n - 1):
		if col[i]["type"] == col[i + 1]["type"]:
			adjacent_repeat = true
			break
	if not adjacent_repeat: return col
	var buckets := {}
	var order: Array = []
	for stop in col:
		var t: String = str(stop["type"])
		if not buckets.has(t):
			buckets[t] = []
			order.append(t)
		buckets[t].append(stop)
	var out: Array = []
	var prev_type := ""
	for _k in range(n):
		var best_t := ""
		var best_cnt := -1
		for t in order:
			if buckets[t].is_empty() or t == prev_type: continue
			if buckets[t].size() > best_cnt:
				best_cnt = buckets[t].size()
				best_t = t
		if best_t.is_empty():
			for t in order:
				if not buckets[t].is_empty():
					best_t = t
					break
		out.append(buckets[best_t].pop_front())
		prev_type = best_t
	return out
# Exact zero-crossing bipartite route enumerator and seeded sampler between consecutive columns (M <= 4, N <= 4).
# Issue 3634: enumerate all planar full-coverage plans with |drow| <= 1 and distinct-type 2-exit forks, then sample
# deterministically from a map-derived stream so sectors vary across split corridors, selective branches, and mid-map merges.
func _planar_gap_collect(i: int, min_j: int, from_col: Array, to_col: Array, cur: Array, out: Array) -> void:
	var m := from_col.size()
	var n := to_col.size()
	if i == m:
		if min_j == n - 1:
			out.append(cur.duplicate(true))
		return
	var start_lo := 0 if i == 0 else min_j
	var start_hi := 0 if i == 0 else mini(n - 1, min_j + 1)
	for j1 in range(start_lo, start_hi + 1):
		if absi(j1 - i) > 1 or absi((n - 1 - j1) - (m - 1 - i)) > 1: continue
		cur.append([j1])
		_planar_gap_collect(i + 1, j1, from_col, to_col, cur, out)
		cur.pop_back()
		var j2 := j1 + 1
		if j2 < n and absi(j2 - i) <= 1 and absi((n - 1 - j2) - (m - 1 - i)) <= 1 and to_col[j1]["type"] != to_col[j2]["type"]:
			cur.append([j1, j2])
			_planar_gap_collect(i + 1, j2, from_col, to_col, cur, out)
			cur.pop_back()
func _planar_gap_plan_weight(plan: Array, from_col: Array, to_col: Array, style: String, prev_cut: int) -> float:
	var m := from_col.size()
	var n := to_col.size()
	var two_cnt := 0
	var edge_cnt := 0
	var dy_sum := 0.0
	var in_deg: Array = []
	for _j in range(n): in_deg.append(0)
	var split_cnt := 0
	var has_center_split := false
	var keeps_cut := false
	var center_lo := maxi(0, (m - 2) >> 1)
	var center_hi := maxi(0, (m - 1) >> 1)
	for i in range(m):
		var exits: Array = plan[i]
		if exits.size() == 2: two_cnt += 1
		edge_cnt += exits.size()
		var ay := float(from_col[i]["y"])
		for j_raw in exits:
			var j := int(j_raw)
			in_deg[j] = int(in_deg[j]) + 1
			dy_sum += absf(float(to_col[j]["y"]) - ay)
		if i + 1 < m:
			var next_exits: Array = plan[i + 1]
			if int(next_exits[0]) > int(exits[exits.size() - 1]):
				split_cnt += 1
				if i >= center_lo and i <= center_hi: has_center_split = true
				if i == prev_cut: keeps_cut = true
	var max_in_deg := 0
	for d in in_deg:
		if int(d) > max_in_deg: max_in_deg = int(d)
	var two_ratio := float(two_cnt) / float(maxi(1, m))
	var avg_dy := dy_sum / float(maxi(1, edge_cnt))
	var target_ratio := 0.58 if style == "split" else (0.76 if style == "merge" else 0.68)
	var w := exp(-absf(two_ratio - target_ratio) * 3.6) * exp(-avg_dy * 1.5)
	if two_cnt == 0:
		w *= 0.45
	elif two_cnt == m:
		w *= 0.40 if style == "split" else (1.25 if style == "merge" else 0.75)
	if style == "split":
		if keeps_cut: w *= 3.0
		elif has_center_split: w *= 2.0
		elif split_cnt >= 1: w *= 1.4
		else: w *= 0.35
	elif style == "merge":
		if prev_cut >= 0 and prev_cut < m - 1 and not keeps_cut: w *= 2.2
		if split_cnt == 0 and two_cnt < m: w *= 1.6
	else:
		if split_cnt >= 1: w *= 1.35
	if max_in_deg >= 3: w *= 0.25
	return maxf(w, 1e-6)
func _planar_gap_next_cut(plan: Array, n: int, prev_cut: int, route_rng: JSM.RandomStream) -> int:
	var m := plan.size()
	var cuts: Array = []
	for i in range(m - 1):
		var a_exits: Array = plan[i]
		var b_exits: Array = plan[i + 1]
		if int(b_exits[0]) > int(a_exits[a_exits.size() - 1]):
			var j_cut := int(a_exits[a_exits.size() - 1])
			if i == prev_cut: return j_cut
			cuts.append(j_cut)
	if cuts.is_empty(): return -1
	var mid := float(n - 2) * 0.5
	var best_dist := 1e9
	var best_cuts: Array = []
	for j_cut in cuts:
		var dist := absf(float(j_cut) - mid)
		if dist < best_dist - 1e-6:
			best_dist = dist
			best_cuts = [int(j_cut)]
		elif absf(dist - best_dist) <= 1e-6:
			best_cuts.append(int(j_cut))
	return int(best_cuts[int(floor(route_rng.rnd() * best_cuts.size()))])
func _planar_gap_routes(from_col: Array, to_col: Array, route_rng: JSM.RandomStream, style: String, prev_cut: int, require_yard := false) -> Array:
	# A two-row width change needs the outer lanes to move two row indices.
	# Pair adjacent lanes on the wide side, keeping each half together.
	if from_col.size() == 2 and to_col.size() == 4: return [[0, 1], [2, 3]]
	if from_col.size() == 4 and to_col.size() == 2: return [[0], [0], [1], [1]]
	var plans: Array = []
	_planar_gap_collect(0, 0, from_col, to_col, [], plans)
	if require_yard:
		# Forks already have two different stop types. A single exit must lead to a yard.
		plans = plans.filter(func(plan): return plan.all(func(exits):
			return exits.size() == 2 or to_col[exits[0]]["type"] == "shipyard"))
	if plans.is_empty(): return []
	if plans.size() == 1: return plans[0]
	var weights: Array = []
	var total := 0.0
	for plan in plans:
		var w := _planar_gap_plan_weight(plan, from_col, to_col, style, prev_cut)
		weights.append(w)
		total += w
	var roll := route_rng.rnd() * total
	var acc := 0.0
	for idx in range(plans.size()):
		acc += float(weights[idx])
		if roll < acc: return plans[idx]
	return plans[plans.size() - 1]
# The single-stop pinch is a fight before the Shipyard column.
const SECTOR_WIDTHS := [
	[1, 2, 1, 3, 4, 4, 1],
	[1, 2, 4, 2, 4, 3, 1],
	[1, 2, 4, 3, 2, 3, 1],
	[1, 2, 2, 4, 3, 4, 1],
	[1, 2, 3, 4, 3, 2, 1],
	[1, 3, 4, 4, 3, 4, 1],
	[1, 2, 3, 3, 4, 4, 1],
	[1, 2, 3, 4, 4, 3, 1],
]
func genSector(s: int) -> Dictionary:
	var fac = RUN["foes"][s - 1] if RUN != null and RUN.get("foes") is Array and s - 1 < RUN["foes"].size() and jt(RUN["foes"][s - 1]) else pick(SECTOR_POOL[s - 1])
	# Pick widths and routes on the same local stream without advancing campaign.rng.
	var route_rng := JSM.RandomStream.new()
	route_rng.rnd_seed((rng.rng_u32() ^ JSM.imul(s + 1, 0x9E3779B9) ^ 0x85EBCA6B) & 0xFFFFFFFF)
	var widths: Array = SECTOR_WIDTHS[int(route_rng.rnd() * SECTOR_WIDTHS.size())]
	var cols = []; var COLS = 7
	for c in range(COLS):
		var n: int = widths[c]
		var col = []
		for i in range(n):
			var type
			if c == 0: type = "shipyard" if s >= 2 else "battle"
			elif c == COLS - 1: type = "boss"
			elif c == COLS - 2: type = pick(["shipyard", "drydock"])   # issue 4049 Package 2A: one repair stop type
			else:
				var x = rnd()
				type = "battle" if x < 0.48 else ("elite" if x < 0.61 else ("event" if x < 0.78 else ("shipyard" if x < 0.9 else "drydock")))
				if c == 1 and (type == "elite" or type == "drydock"): type = "battle"
			col.append({"id": str(c) + "-" + str(i), "col": c, "row": i, "n": n, "y": (float(i) + 0.5) / float(n), "type": type, "done": false})
		cols.append(col)
	var c4 = cols[COLS - 3]
	if not c4.any(func(n): return n["type"] == "elite"):
		var b = null
		for n in c4:
			if n["type"] == "battle": b = n; break
		if b == null:
			for n in c4:
				if n["type"] == "event": b = n; break
		if b == null:   # R1 (W3-1, Codex PR #1): an all-rest column still gets its elite
			for n in c4:
				if n["type"] == "shipyard" or n["type"] == "drydock": b = n; break
		if b != null: b["type"] = "elite"
	if not cols[3].any(func(n): return n["type"] == "shipyard"):
		var py = pick(cols[3]); py["type"] = "shipyard"
	if not cols[COLS - 2].any(func(n): return n["type"] == "drydock" or n["type"] == "shipyard"): cols[COLS - 2][0]["type"] = "drydock"
	for c2 in range(1, COLS - 2):
		var col = cols[c2]
		for n in col:
			if n["type"] == "drydock": n["type"] = "battle" if rnd() < 0.5 else "event"
		var rests = col.filter(func(n): return n["type"] == "shipyard" or n["type"] == "drydock")
		while rests.size() > 1:
			var rp = rests.pop_back(); rp["type"] = "battle"; rests = col.filter(func(n): return n["type"] == "shipyard" or n["type"] == "drydock")
		if not col.any(func(n): return n["type"] == "battle" or n["type"] == "elite"):
			var cand = col.filter(func(n): return n["type"] != "shipyard" and n["type"] != "drydock")
			var nb = pick(cand) if cand.size() > 0 else col[col.size() - 1]
			nb["type"] = "battle"
	if true:
		var c3 = int(ri(2, COLS - 3)); var col = cols[c3]
		var fights = col.filter(func(n): return n["type"] == "battle" or n["type"] == "elite")
		var cand = col.filter(func(n): return n["type"] == "event" or (n["type"] == "battle" and fights.size() > 1))
		if cand.size() > 0:
			var nf = pick(cand); nf["type"] = "drydock"   # the mid-sector repair stop (issue 4049 Package 2A: was Field repairs)
	_rebalance_sector_types(cols)
	if s == 3:
		# The 3-to-2 gap needs a yard on each outside lane. Keep a dock in
		# between without rolling another stop on the campaign random stream.
		var last: Array = cols[COLS - 2]
		if last.size() == 2: last.append(last[0].duplicate())
		for i in last.size():
			last[i]["n"] = last.size()
			last[i]["type"] = "shipyard" if i % 2 == 0 else "drydock"
	var style_roll := route_rng.rnd()
	var route_style := "split" if style_roll < 0.38 else ("branch" if style_roll < 0.72 else "merge")
	var prev_cut := -1
	var edges = []
	for c in range(COLS - 1):
		var from_col: Array = cols[c]
		var to_col: Array = cols[c + 1]
		if to_col.size() == 1 or from_col.size() == 1:
			for a in from_col:
				for b in to_col: edges.append([a["id"], b["id"]])
			prev_cut = -1
			continue
		to_col = _interleave_col(to_col)
		var to_n := to_col.size()
		for i in range(to_n):
			to_col[i]["row"] = i
			to_col[i]["y"] = (float(i) + 0.5) / float(to_n)
			to_col[i]["id"] = str(c + 1) + "-" + str(i)
		cols[c + 1] = to_col
		var plan := _planar_gap_routes(from_col, to_col, route_rng, route_style, prev_cut, s == 3 and c == COLS - 3)
		assert(not plan.is_empty(), "Planar gap routes solver failed to find a valid route plan between column %d and %d" % [c, c + 1])
		prev_cut = _planar_gap_next_cut(plan, to_n, prev_cut, route_rng) if c >= 1 else -1
		for i in range(from_col.size()):
			var a: Dictionary = from_col[i]
			var stops: Array = []
			for j in plan[i]: stops.append(to_col[j])
			stops = ssort(stops, func(x, y):
				var distance := absf(x["y"] - a["y"]) - absf(y["y"] - a["y"])
				return distance if distance != 0.0 else x["row"] - y["row"])
			for b in stops: edges.append([a["id"], b["id"]])
	for col in cols:
		for n in col:
			if n["type"] == "battle" or n["type"] == "elite": n.merge(rollEncounter(n["type"], n["col"]), true)
	if RUN != null:
		for col in cols:
			for n in col:
				if _is(n, ["battle", "elite", "boss"]): n["rw"] = rollNodeReward(n["type"])
	for c2 in range(1, COLS - 1):
		var f = cols[c2].filter(func(n): return n["type"] == "battle" or n["type"] == "elite")
		if f.size() > 0 and not f.any(func(n): return ENC_SPECIAL.has(n["enc"])):
			var n = pick(f); var e = pick(ENC_SPECIAL); n["enc"] = e; n["shape"] = pick(ENCOUNTERS[e]["shapes"])
		for i in range(1, f.size()):
			if f[i]["enc"] == f[i - 1]["enc"]:
				var cur = f[i]["enc"]
				var e2 = pick(ENC_POOL.filter(func(x): return x != cur)); f[i]["enc"] = e2; f[i]["shape"] = pick(ENCOUNTERS[e2]["shapes"])
	for col in cols:
		for n in col:
			if n["type"] == "battle" or n["type"] == "elite":
				var x = rnd(); n["arch"] = "swarm" if x < 0.25 else ("heavy" if x < 0.47 else ("carrier" if x < 0.62 else null))
				var y = rnd(); n["mod"] = "bounty" if (float(n["col"]) >= 2 and y < 0.14) else ("veteran" if (float(n["col"]) >= 2 and n["type"] == "battle" and y < 0.26) else null)
	var used = RUN["condsUsed"] if RUN != null and RUN.get("condsUsed") != null else []
	var pool = SECTOR_CONDS.keys().filter(func(k): return not used.has(k))
	var cond = pick(pool if pool.size() > 0 else SECTOR_CONDS.keys())
	if RUN != null: RUN["condsUsed"] = used + [cond]
	var region = pickRegion(fac)
	for col in cols:
		for n in col:
			n["map"] = regionMap(region, n["col"], COLS); fitEncounter(n, s)
	var biome = rollBiome(region)
	# issue 1175: the flagship fight's objective and board shape are rolled with the map (after the regions, so its board is
	# the one the fight always used) and shown on the boss stop; the fight reads them (an old save without them rolls there)
	for n in cols[COLS - 1]:
		if n["type"] == "boss": n.merge(bossEncounter(), true)
	if RUN != null and RUN.get("teachingGate") == true and s == 1:
		cols[0][0]["teachingShape"] = cols[0][0]["shape"]; cols[0][0]["shape"] = "open"
	var sec_map := {"fac": fac, "cols": cols, "edges": edges, "cond": cond, "region": region, "biome": biome}
	sec_map["pkg3aSeed"] = _pkg3a_preview_relics(cols, s)
	return sec_map
func sectorCond() -> Variant:
	if RUN == null or RUN.get("map") == null: return null
	var k = RUN["map"].get("cond")
	return SECTOR_CONDS[k] if jt(k) and SECTOR_CONDS.has(k) else null

# ---------------- progression helpers ----------------
# Issue 4049 Package 2A: one mastery bar per admiral. LINEAGE_XP holds every level: 1 to 4 the mastery perks, 5 to 7 the tree
# picks, 8 the capstone, and 9 to 11 capstone mastery I to III (no separate capstone XP table). The curve is front-loaded so the
# first tree pick (level 5) lands in a second run. The bar stops at level 8 until a capstone is chosen, so it never banks
# mastery it cannot show.
const CAPSTONE_LEVEL := 8
func masteryXP(id, profile: Dictionary = META) -> float: return float(z0(profile["mastery"].get(id))) if profile.get("mastery") != null else 0.0
func masteryThresholds(_id = null) -> Array: return LINEAGE_XP
func _bar_level(x: float) -> int:
	var l = 0
	for i in range(1, LINEAGE_XP.size()):
		if x >= float(LINEAGE_XP[i]): l = i
	return l
func masteryLevel(id) -> int:
	var l := _bar_level(masteryXP(id))
	if l > CAPSTONE_LEVEL and not _has_capstone(id): l = CAPSTONE_LEVEL
	return l
func _has_capstone(id, profile: Dictionary = META) -> bool: return LINEAGE_TREES.has(id) and lineageBuild(id, profile)["capstone"] != null
func masteryPerk(level) -> Dictionary:
	if level < MASTERY_PERKS.size(): return MASTERY_PERKS[level]
	if level > CAPSTONE_LEVEL:
		var cp = capstoneMasteryPerk(level - CAPSTONE_LEVEL)
		if cp is Dictionary: return cp
	return {"n": "Command evolution", "d": "Choose a capstone in Admiral mastery."} if level == CAPSTONE_LEVEL else {"n": "Lineage choice", "d": "Choose a branch skill in Admiral mastery."}
func masteryXPCap(id, profile: Dictionary = META) -> float:
	return float(LINEAGE_XP[-1]) if _has_capstone(id, profile) else float(LINEAGE_XP[CAPSTONE_LEVEL])
# Capstone mastery is the bar's top three levels, counted once a capstone is chosen (0 to 3, what RUN.lineage.mastery holds).
func capstoneMasteryLevel(id) -> int:
	if not _has_capstone(id): return 0
	return maxi(0, _bar_level(masteryXP(id)) - CAPSTONE_LEVEL)
func capstoneMasteryPerk(level) -> Variant:
	return CAPSTONE_MASTERY_PERKS[level - 1] if level >= 1 and level <= CAPSTONE_MASTERY_PERKS.size() else null
func capstoneMasteryXP(step: int) -> float: return float(LINEAGE_XP[CAPSTONE_LEVEL + step])   # step 1 to 3
func capstoneMasterySteps() -> int: return LINEAGE_XP.size() - 1 - CAPSTONE_LEVEL
# issue 1650: the Mastery III signature (name and line) of the admiral's chosen capstone, or null before one is chosen
func capstoneSignature(id) -> Variant:
	if not LINEAGE_TREES.has(id): return null
	var c = lineageBuild(id)["capstone"]
	return null if c == null else CAPSTONE_MASTERY_FX.get("%s:cap:%d" % [id, int(c)])
func capstoneMasteryNext(id) -> Variant:
	var l = capstoneMasteryLevel(id)
	return null if l >= capstoneMasterySteps() else LINEAGE_XP[CAPSTONE_LEVEL + l + 1]
func lineageBuild(id, profile: Dictionary = META) -> Dictionary:
	var tree = LINEAGE_TREES.get(id); var raw = or_(or_(profile.get("lineage"), {}).get(id), {}); var picks = []; var ranks = {"A": 0, "B": 0, "C": 0}
	# R69 playtest switch (issue #305): every tree node is open while it is on. The raw bar level (capped at the capstone level)
	# is read here, not masteryLevel, which asks lineageBuild whether a capstone is chosen.
	var lvl = CAPSTONE_LEVEL if playtestAll(profile) else mini(_bar_level(masteryXP(id, profile)), CAPSTONE_LEVEL)
	if tree != null and raw is Dictionary and raw.get("picks") is Array:
		for key in raw["picks"].slice(0, maxi(0, mini(3, lvl - 4))):
			var node = str(key).split(":")
			if node.size() != 3: break
			var b = node[0]; var t = node[1]; var c = node[2]
			if not tree["branches"].has(b) or str(ranks[b]) != t or not c in ["0", "1"] or int(t) >= tree["branches"][b]["tiers"].size(): break
			picks.append(key); ranks[b] += 1
	var capstone = raw.get("capstone") if raw is Dictionary else null
	if tree == null or picks.size() != 3 or lvl < 8 or not (capstone is float or capstone is int) or (capstone != 0 and capstone != 1): capstone = null
	var respecs = raw.get("respecs", 0) if raw is Dictionary else 0
	if not (respecs is float or respecs is int) or not is_finite(float(respecs)) or float(respecs) != floor(float(respecs)) or float(respecs) <= 0 or float(respecs) > 9007199254740991: respecs = 0
	return {"picks": picks, "capstone": capstone, "respecs": respecs}
func lineageBetweenRuns() -> bool: return SAVED_RUN == null and (RUN == null or jt(RUN.get("over")))
func lineageNodes(id) -> Array:
	var tree = LINEAGE_TREES.get(id)
	if tree == null: return []
	var build = lineageBuild(id); var ranks = {"A": 0, "B": 0, "C": 0}; var nodes = []; var level = 8 if playtestAll() else masteryLevel(id)
	for key in build["picks"]: ranks[str(key).substr(0, 1)] += 1
	for b in tree["branches"].keys():
		var tiers = tree["branches"][b]["tiers"]
		for t in range(tiers.size()):
			for c in range(tiers[t].size()):
				var key = "%s:%d:%d" % [b, t, c]; var chosen = build["picks"].has(key); var locked = t < ranks[b]
				var state = "chosen" if chosen else ("locked" if locked else ("available" if t == ranks[b] and build["picks"].size() < mini(3, level - 4) else "future"))
				# Issue 361: a row the battle has no TREE_FX entry for does nothing yet. The tree screens mark it from this
				# flag (UI rollout, group 4); the flag reads the same table the battle's treeBuild reads.
				var node = tiers[t][c].duplicate(); node.merge({"key": str(id) + ":" + key, "branch": b, "tier": t + 1, "state": state, "waiting": not TREE_FX.has(str(id) + ":" + key)}); nodes.append(node)
	for c in range(tree["capstones"].size()):
		var state = "chosen" if build["capstone"] != null and build["capstone"] == c else ("locked" if build["capstone"] != null else ("available" if level >= 8 and build["picks"].size() == 3 else "future"))
		var node = tree["capstones"][c].duplicate(); node.merge({"key": "%s:cap:%d" % [id, c], "branch": "cap", "tier": 1, "state": state, "waiting": not TREE_FX.has("%s:cap:%d" % [id, c])}); nodes.append(node)
	return nodes
func lineageCanPick(key) -> bool:
	var id = str(key).split(":")[0]
	return lineageBetweenRuns() and lineageNodes(id).any(func(n): return n["key"] == key and n["state"] == "available")
func lineagePick(key) -> bool:
	if not lineageCanPick(key): return false
	var parts = str(key).split(":"); var id = parts[0]; var build = lineageBuild(id)
	if parts[1] == "cap": build["capstone"] = int(parts[2])
	else: build["picks"].append(str(key).substr(id.length() + 1))
	META["lineage"] = or_(META.get("lineage"), {}); META["lineage"][id] = build; return true
func lineageRespecCost(id) -> float: return 25.0 + 10.0 * float(lineageBuild(id)["respecs"])
func lineageCanRespec(id) -> bool:
	var b = lineageBuild(id)
	return LINEAGE_TREES.has(id) and lineageBetweenRuns() and (b["picks"].size() > 0 or b["capstone"] != null) and float(z0(META.get("renown"))) >= lineageRespecCost(id)
func lineageRespec(id) -> bool:
	if not lineageCanRespec(id): return false
	var respecs = float(lineageBuild(id)["respecs"]) + 1; META["renown"] = float(META["renown"]) - lineageRespecCost(id)
	META["lineage"] = or_(META.get("lineage"), {}); META["lineage"][id] = {"picks": [], "capstone": null, "respecs": respecs}; return true
func favourOf(p) -> float: return float(z0(META["favour"].get(p))) if META.get("favour") != null else 0.0
func favourTier(p) -> int:
	var f = favourOf(p); var t = 0
	for i in range(FAVOUR_TIERS.size()):
		if f >= float(FAVOUR_TIERS[i]["at"]): t = i
	return t
func syncedTier() -> int:
	for i in range(FAVOUR_TIERS.size()):
		if float(FAVOUR_TIERS[i]["at"]) > 0.0: return i
	return 1
func coreEatEligible() -> Array:
	if RUN == null or RUN["fac"] != "chorus": return []
	var synced := syncedTier()
	var gift := {"id": RUN.get("giftBoon")}
	var key := {"id": RUN.get("keystone")}
	var unsynced: Array = PATRONS.keys().filter(func(p): return favourTier(p) < synced and not eatsCoreBoon(key, p))
	if not unsynced.is_empty(): return unsynced.filter(func(p): return not eatsCoreBoon(gift, p))
	# With every Core synced, the price is a held protocol (including linked protocols) for this run.
	var held: Array = or_(RUN.get("boons"), [])
	return or_(RUN.get("patrons"), []).filter(func(p):
		return p != RUN.get("eatenCore") and not eatsCoreBoon(gift, p) and not eatsCoreBoon(key, p) and held.any(func(b): return eatsCoreBoon(b, p)))
func coreEatPrompt(cores: Array) -> String:
	var synced := syncedTier()
	if cores.any(func(p): return favourTier(p) < synced):
		return "We can eat one unsynced Core. Every bio-ship changes, and we lose its protocols for this run."
	return "We can eat one held Core for this run. Every bio-ship changes, its protocols are lost, and earned sync stays."
# Issue 4049 Package 4A: each core eaten grows its own mutation (CORE_EAT_FX, the same table rules.gd derives from), in place of
# the one +10% carapace every core gave. A core with no row keeps that old growth (CORE_EAT_HULL). Twin: rules.gd coreEatFx.
func coreEatFx(ship: Dictionary) -> Array:
	return Derive.core_eat_fx(RUN, ship, HULLS, FACTIONS, TB)
# the mutation in words for the Eat a core choice and the run notes: "Bone plating: Every bio-ship +10% carapace and +5% armor."
func coreEatText(p) -> String:
	var row = TB.CORE_EAT_FX.get(p)
	if row is Dictionary: return str(row["n"]) + ": " + str(row["d"])
	return "Every bio-ship +" + numstr(jsround(float(TB.CORE_EAT_HULL) * 100.0)) + "% carapace."
func coreEatDue() -> bool:
	return RUN != null and RUN["fac"] == "chorus" and float(RUN["sector"]) >= 2.0 and not jt(RUN.get("eatCoreSeen")) and not coreEatEligible().is_empty()
func eatsCoreBoon(b, p) -> bool:
	if not (b is Dictionary) or not BOONS.has(b.get("id")): return false
	var B = BOONS[b["id"]]
	return B.get("p") == p or (jt(B.get("duo")) and B["duo"].has(p))
func _eat_core(p) -> void:
	RUN["eatenCore"] = p; RUN["eatCoreSeen"] = true
	RUN["boons"] = or_(RUN.get("boons"), []).filter(func(b): return not eatsCoreBoon(b, p))
	if RUN.get("reward") is Dictionary and RUN["reward"].get("boonOffer") is Array:
		RUN["reward"]["boonOffer"] = RUN["reward"]["boonOffer"].filter(func(o): return not eatsCoreBoon(o, p))
	var alt = null
	for q in or_(RUN.get("patrons"), []):
		if q != p: alt = q; break
	if alt != null:
		_remap_signals(p, alt)
		if RUN.get("reward") is Dictionary and RUN["reward"].get("rw") is Dictionary and RUN["reward"]["rw"].get("k") == "boon" and RUN["reward"]["rw"].get("p") == p: RUN["reward"]["rw"]["p"] = alt
func applyEatCore(p) -> bool:
	if RUN == null or jt(RUN.get("eatCoreSeen")) or not coreEatEligible().has(p): return false
	changeFleet(_eat_core.bind(p))
	return true
func refuseCoreEat() -> bool:
	if RUN == null or jt(RUN.get("eatCoreSeen")): return false
	RUN["eatenCore"] = null; RUN["eatCoreSeen"] = true; return true
func heatLevel(list) -> float:
	var t = 0.0
	for k in or_(list, []): t += float(z0(HEAT[k].get("w"))) if HEAT.has(k) else 0.0
	return t
# A victory or defeat opens Threat.
func heatUnlocked() -> bool:
	var s = META.get("stats") if META.get("stats") is Dictionary else {}
	return float(z0(s.get("losses"))) > 0 or float(z0(s.get("wins"))) > 0
func _cp(t) -> float: return float(or_(HULLS[t].get("cp"), 1))
func _car(t) -> bool: return HULLS[t].get("ab") == "launch"
func _sum(l: Array) -> float:
	var s = 0.0
	for t in l: s += _cp(t)
	return s
func _key(l: Array) -> String:
	var c = l.duplicate(); c.sort(); return ",".join(PackedStringArray(c))
func _by(ros: Array, c: float) -> Variant:
	for h in ros:
		if not _car(h) and _cp(h) == c: return h
	return null
func altFleetPlan(admiralId, fac) -> Dictionary:
	var adm: Dictionary = ADMIRALS[admiralId]
	var alt = adm.get("alt")
	if alt is Array and fac == or_(adm.get("fac"), "sunward") and not alt.is_empty() and alt.all(func(t): return HULLS.has(t)):
		return {"fleet": alt.duplicate(), "mod": null}
	var base = []
	for t in adm["start"]: base.append(equivHull(t, fac))
	var ros = FACTIONS[fac]["roster"].filter(func(h): return HULLS.has(h) and not jt(HULLS[h].get("boss")) and not jt(HULLS[h].get("unique")))
	var need = base.filter(func(t): return _car(t)).size(); var total = _sum(base)
	var nc = ssort(base.filter(func(t): return not _car(t)), func(x, y): return _cp(y) - _cp(x))
	var splits = []; var merges = []
	for L in nc:
		var c = _cp(L)
		var x = ceil(c / 2.0)
		while x < c:
			var Ah = _by(ros, x); var Bh = _by(ros, c - x)
			if Ah != null and Bh != null:
				var out = base.duplicate(); var ix = out.find(L); out.remove_at(ix); out.insert(ix, Bh); out.insert(ix, Ah); splits.append(out)
			x += 1.0
	var sm = nc.duplicate(); sm.reverse()
	for i in range(sm.size() - 1):
		var H = _by(ros, _cp(sm[i]) + _cp(sm[i + 1]))
		if H != null:
			var out2 = base.duplicate(); out2.remove_at(out2.find(sm[i])); var j = out2.find(sm[i + 1]); out2.remove_at(j); out2.insert(j, H); merges.append(out2)
	var big = nc.size() > 0 and _cp(nc[0]) >= 4
	var cands = (splits + merges) if big else (merges + splits)
	for o in cands:
		if _sum(o) == total and o.filter(func(t): return _car(t)).size() >= need and _key(o) != _key(base): return {"fleet": o, "mod": null}
	return {"fleet": base, "mod": "hangar" if (need > 0 and MODULES.has("hangar")) else null}
func altCommand(admiralId) -> Variant:
	var a = ADMIRALS[admiralId]; var fac = or_(a.get("fac"), "sunward")
	var ids = ADMIRALS.keys().filter(func(k): return or_(ADMIRALS[k].get("fac"), "sunward") == fac)
	var i = ids.find(admiralId)
	# Issue 4564: Scramble all wings does nothing for a fleet that starts without a launch ship. Neither starting fleet of an
	# admiral has one unless the listed fleet does (altFleetPlan).
	var launches: bool = a["start"].any(func(t): return _car(equivHull(t, fac)))
	for k in range(1, ids.size()):
		var c = ADMIRALS[ids[(i + k) % ids.size()]].get("cmd")
		if jt(c) and jt(a.get("cmd")) and c["id"] != a["cmd"]["id"] and (launches or c["id"] != "scramble"): return c
	return null
func newRun(admiralId, fac, opt = {}, checkpoint := true) -> void:
	flush_async_saves()
	if not ADMIRALS.has(admiralId): return
	# R1 (PROG-6): an admiral you do not own cannot launch. The screen checks this too; the rules function is the gate now.
	# Harnesses that start a run with an admiral they have not bought grant that ownership in their own setup first.
	if not admiralOwned(admiralId): RUN = null; return
	var adm = ADMIRALS[admiralId]
	_aspect_setup.clear()
	fac = fac if RUN_FACTIONS.has(fac) else "sunward"
	# Keep the launch seed before the first draw, including a Launch after Back.
	var launch_seed := rng.rng_u32()
	var foes = shuffle(RUN_FACTIONS.filter(func(f): return f != fac))
	RUN = {"fac": fac, "foes": foes, "admiral": admiralId, "credits": 120, "cpCap": 10, "sector": 1, "relics": [], "inventory": [], "fleet": [], "pos": null,
		"stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0, "lost": 0}, "t0": now_ms(), "fallen": [], "timeline": [], "ambush": false, "over": false, "boons": [], "eventQueue": [], "eatenCore": null, "eatCoreSeen": false}
	RUN["seed"] = launch_seed
	run_active_ms = 0.0
	_run_active_tag = _active_run_tag(RUN)
	_run_active_state = "" if fixed_clock else "known"
	RUN["encounterCurve"] = BattleAPI.RulesScript.ENCOUNTER_CURVE_V1
	# Missing means off, so old saves and default runs keep their existing save format.
	if opt.get("mapTrial") == true: RUN["mapTrial"] = true
	RUN["aspect"] = null; RUN["flagUid"] = null; RUN["hunter"] = null
	if teaching_tips and float(z0(META["stats"].get("finishedRuns", META["stats"].get("runs")))) < 2: RUN["teachingGate"] = true
	if jt(META["unlocked"].get("chest1")): RUN["credits"] += WAR_CHEST   # issue 4049 Package 2A: one War chest (I to III folded in)
	if fac == "chorus":   # issue 1178: the Chorus start with their purse as biomass
		RUN["bio"] = RUN["credits"]; RUN["credits"] = 0.0
	RUN["heat"] = or_(opt.get("heat"), []).filter(func(k): return HEAT.has(k)); RUN["mastery"] = masteryLevel(admiralId)
	var plan = altFleetPlan(admiralId, fac) if (jt(opt.get("alt")) and RUN["mastery"] >= 1) else null
	var start = []
	if plan != null: start = plan["fleet"]
	else:
		for t in adm["start"]: start.append(equivHull(t, fac))
	RUN["altFleet"] = plan != null
	RUN["patrons"] = _draw_patrons(fleetKit(start.map(_bare_hull)))
	# Founders' cache sees the chosen roster but still draws before the first ship name.
	if jt(META["unlocked"].get("founder")):
		var r = randomRelic(start.map(_bare_hull))
		if r != null: addRelic(r)
	for t in start: RUN["fleet"].append(newShip(t, jt(META["unlocked"].get("vets"))))
	if plan != null and plan["mod"] != null:
		var c = null
		for s in RUN["fleet"]:
			if HULLS[s["tpl"]].get("ab") == "launch": c = s; break
		if c != null: c["mods"].append(plan["mod"]); c["hp"] = derive(c)["maxHp"]
	if jt(opt.get("cmdAlt")) and RUN["mastery"] >= 3:
		var c2 = altCommand(admiralId)
		if c2 != null: RUN["cmdOverride"] = c2
	RUN["cpCap"] = max(float(RUN["cpCap"]), fleetCP() + 3); ensureFlagship()
	if jt(META["unlocked"].get("cmd1")): RUN["cpCap"] += 2
	if jt(META["unlocked"].get("cmd2")): RUN["cpCap"] += 2
	if RUN["mastery"] >= 4:
		# Flag captain grants two ranks. Leave the last earned perk for the player.
		var f = flagshipOf()
		if f != null:
			f["mk"] = max(float(or_(f.get("mk"), 1)), 2)
			var target := mini(RANKS.size() - 1, int(f["cap"]["rank"]) + 2)
			f["cap"]["rank"] = max(float(f["cap"]["rank"]), target); f["cap"]["xp"] = max(float(f["cap"]["xp"]), float(RANK_XP[target]))
			var due := perksDueAt(f["cap"]["rank"])
			while f["cap"]["perks"].size() < due - 1:
				var had: int = f["cap"]["perks"].size()
				_roll_captain_perk(f)
				if f["cap"]["perks"].size() == had: break
			if f["cap"]["perks"].size() < due and not _captain_perk_pool(f).is_empty():
				f["cap"]["pending"] = float(z0(f["cap"].get("pending"))) + 1.0
			f["hp"] = derive(f)["maxHp"]
			CaptainData.update_trait(f["cap"], PERKS)
	var lb = lineageBuild(admiralId)   # issue #305: a run snapshots the flown admiral's tree, because picks can only change between runs
	RUN["lineage"] = {"id": admiralId, "picks": lb["picks"].duplicate(), "capstone": lb["capstone"]}
	var cmL = capstoneMasteryLevel(admiralId) if lb["capstone"] != null else 0
	if cmL > 0: RUN["lineage"]["mastery"] = cmL   # issue 1650: capstone mastery steps earned when the run starts (set only when earned, so older saves keep their shape)
	var dev = null
	for p in RUN["patrons"]:
		if favourTier(p) >= 2: dev = p; break
	if dev != null:
		var pool = BOONS.keys().filter(func(id): return BOONS[id].get("p") == dev and not jt(BOONS[id].get("leg")) and boonUseful(id, fleetKit()))
		if pool.size() > 0:
			var id = pick(pool); RUN["boons"].append({"id": id, "r": 1 if favourTier(dev) >= 3 else 0}); RUN["giftBoon"] = id
	# Issue 4285: refill starting fleet hulls after capstone mastery and gift protocol can raise maxHp.
	for f in RUN["fleet"]: f["hp"] = derive(f)["maxHp"]
	RUN["map"] = genSector(1)
	RUN["flags"] = {}; RUN["hunters"] = {}; RUN["hunterAssign"] = drawHunterAssign(); RUN["hunterClock"] = 0; RUN["hunterStrike"] = false; RUN["hunterEscapes"] = 0; RUN["hunter"] = newHunter(RUN["hunterAssign"][0])   # B4: the first hunter is ready, the rest are created lazily
	META["stats"]["runs"] = float(META["stats"]["runs"]) + 1
	if checkpoint: saveRun()
func saveRun() -> void:
	flush_async_saves()
	SAVED_RUN = clone(RUN) if (RUN != null and not jt(RUN.get("over"))) else null
	if B == null: saved_battle = null   # a new checkpoint outside a battle replaces any battle save
	saved_in_yard = page.get("kind") == "shipyard" or (page.get("kind") == "fleet" and page.get("data") is Dictionary and page["data"].get("back") == "shipyard")
	persist_save()
func availableNodes() -> Array:
	var m = RUN["map"]
	if not jt(RUN.get("pos")):
		var o = []
		for n in m["cols"][0]: o.append(n["id"])
		return o
	var out = []
	for e in m["edges"]:
		if e[0] == RUN["pos"]: out.append(e[1])
	return out
func findNode(id) -> Variant:
	for c in RUN["map"]["cols"]:
		for n in c:
			if n["id"] == id: return n
	return null

# ======================= the click dispatcher (the JS ACT table) =======================
func save_failure_open() -> bool:
	return _failed_save_snapshot != ""

func _show_save_failure() -> void:
	flush_async_saves()
	var acts = []
	A(acts, "retrySave")
	if page.get("kind") != "end": A(acts, "closeModal")
	A(acts, "quitWithoutSaving")
	# Freeze the failed checkpoint, including its timestamps. Never settle the run again on retry.
	if not save_failure_open(): _failed_save_snapshot = save_text()
	show_modal("saveFailed", {}, acts)

func _resolve_save_failure(action: String) -> void:
	flush_async_saves()
	# A defeat report can cover recovery. Only dismiss the report until recovery is visible.
	if modal_d == null or modal_d.get("kind") != "saveFailed":
		if action == "closeModal": close_modal()
		return
	var ending: bool = page.get("kind") == "end"
	match action:
		"retrySave":
			_write_save(_failed_save_snapshot, ending and page.data.run.carry.has("victoryReward"))
			if not last_save_ok: return
			_failed_save_snapshot = ""
			if ending: close_modal()
			else: titleScreen()
		"closeModal":
			if not ending:
				_failed_save_snapshot = ""
				if _is_finale(RUN): _victory_reward()
				else: close_modal()
		"quitWithoutSaving":
			# saveRun also staged the failed write in memory. Only offer Continue from disk.
			_failed_save_snapshot = ""
			META = defaultMeta()
			persist_load()
			titleScreen()

# Every button on every campaign screen is [act, arg, enabled]; act(name, arg) is the click. arg is a string ("" when the button has none).
func act(name: String, arg = "") -> void:
	if name != "lateBuy" or arg != "cp": page.erase("confirmLateCp")
	if save_failure_open():
		_resolve_save_failure(name)
		return
	var a = "" if arg == null else str(arg)
	match name:
		"title": titleScreen()
		"closeModal":
			if not _arc_after(modal_d):
				var resume_stop: bool = modal_d is Dictionary and modal_d.get("kind") == "event_result" and jt(modal_d.get("data", {}).get("resumeStop"))
				var was_result: bool = modal_d is Dictionary and modal_d.get("kind") == "event_result"
				close_modal()
				if resume_stop:
					if not offerPendingPromotions(_resume_pending_stop): _resume_pending_stop()
				elif was_result and RUN != null and page.get("kind") == "map":
					offerPendingPromotions(mapScreen)   # issue 4049 Package 2A: captains who ranked up resolve together
		"beat3":
			if not showCoreEatOffer() and not showBeat3(): close_modal()
		"eatCore":
			ACT_eatCore(a)
		"refuseCoreEat":
			ACT_refuseCoreEat()
		"storyCore":
			close_modal(); resumeReward()
		"continueRun": ACT_continueRun()
		"newRunScreen": ACT_newRunScreen()
		"abandonRun":
			if modal_d == null or modal_d.get("kind") != "abandon": return
			if _needs_run_recovery(): _show_run_recovery()
			elif _is_finale(SAVED_RUN): ACT_continueRun()   # issue 4477: a won run is claimed, never abandoned
			elif SAVED_RUN != null:
				RUN = clone(SAVED_RUN); endRun(false, true)
		"discardBrokenRun": ACT_discardBrokenRun()
		"legacy": legacyScreen()
		"help": helpScreen()
		"progTab":
			prog_tab = a; legacyScreen()
		"lineage": lineageScreen(a)
		"offerLineage":
			if not lineageCanPick(a): return
			var node = lineageNodes(a.split(":")[0]).filter(func(n): return n["key"] == a)[0]
			var acts = []; A(acts, "confirmLineage", a); A(acts, "closeModal"); show_modal("lineagePick", node, acts)
		"confirmLineage":
			if not lineagePick(a): return
			persist_save(true); lineageScreen(a.split(":")[0])
		"offerRespec":
			if not lineageCanRespec(a): return
			var acts = []; A(acts, "confirmRespec", a); A(acts, "closeModal"); show_modal("lineageRespec", {"id": a, "cost": lineageRespecCost(a)}, acts)
		"confirmRespec":
			if not lineageRespec(a): return
			persist_save(true); lineageScreen(a)
		"buyVariant": ACT_buyVariant(a)
		"buyLegacy": ACT_buyLegacy(a)
		"buyAdmiral": ACT_buyAdmiral(a)
		"pickAdmiral":
			if not admiralOwned(a): return
			if picked_admiral != a:
				run_opt["alt"] = false; run_opt["cmdAlt"] = false
			picked_admiral = a; admiralScreen()
		"pickFaction":
			picked_faction = a; META["opts"]["lastFac"] = a; admiralScreen()
		"optAlt":
			run_opt["alt"] = a == "1"; admiralScreen()
		"optCmd":
			run_opt["cmdAlt"] = a == "1"; admiralScreen()
		"optMapTrial":
			if page.get("kind") == "admiral": map_trial_choice = a == "1"
		"optHeat":
			var i = run_opt["heat"].find(a)
			if i >= 0: run_opt["heat"].remove_at(i)
			else: run_opt["heat"].append(a)
			admiralScreen()
		"startRun": ACT_startRun()
		"pickAspect": ACT_pickAspect(a)
		"backToSetup": ACT_backToSetup()
		"nextFac":
			picked_faction = a; META["opts"]["lastFac"] = a; admiralScreen()
		"saveQuit":
			if page.get("kind") != "battle" or _is_finale(RUN):
				saveRun()
				if not last_save_ok:
					_show_save_failure()
					return
			titleScreen()
		"enterNode": ACT_enterNode(a)
		"fleetScreen": fleetScreen("map")
		"backMap":
			saveRun(); mapScreen()
		"equip": ACT_equip(a)
		"unequip": ACT_unequip(a)
		"promote":
			match page.get("kind"):
				"shipyard": promoteModal(a, shipyardScreen.bind(yard_node))
				"fleet": promoteModal(a, fleetScreen.bind(page.data.back))
				"map": promoteModal(a, mapScreen)
		"takePerk": ACT_takePerk(a)
		"yardFleet": fleetScreen("shipyard")
		"backShipyard": shipyardScreen(yard_node)
		"leaveYard":
			completeNode(); mapScreen()
		"buyHull": ACT_buyHull(a)
		"buyMod": ACT_buyMod(a)
		"buyFitMod": ACT_buyFitMod(a)
		"fitBoughtRefit": ACT_finishBoughtRefit(a)
		"keepBoughtRefit": ACT_finishBoughtRefit()
		"repair": ACT_repair(a)
		"repairAll": ACT_repairAll()
		"repairStop": ACT_repairStop(a)
		"upgradeMk": ACT_upgradeMk(a)
		"lateBuy": ACT_lateBuy(a)
		"restoreCore": ACT_restoreCore(a)
		"sellShip": ACT_sellShip(a)
		"sellConfirm": ACT_sellConfirm(a)
		"setFlagship": ACT_setFlagship(a)
		"eventChoice": ACT_eventChoice(a)
		"eventBack": ACT_eventBack()
		"battle": ACT_battle(a)
		"c3continue": ACT_c3continue()
		"c3retreat": ACT_c3retreat()
		"c3retreatYes":
			close_modal()
			if B != null and jt(B.get("campaign")) and not jt(B.get("over")) and not jt(B.get("busy")) and not jt(B.get("finished")) and not jt(B.get("ending")): finishBattle("retreat")
		"c3retreatNo": close_modal()
		"takeSalvage": ACT_takeSalvage(a)
		"fitWreckRefit": ACT_takeSalvage(a, true)
		"rewardNext": ACT_rewardNext(a)
		"takeMod": ACT_takeMod(a)
		"fitRewardRefit":
			var pair = a.split(":", true, 1)
			if pair.size() == 2 and pair[1] != "": ACT_takeMod(pair[0], pair[1])
		"takeBoon": ACT_takeBoon(a)
		"takeRelic": ACT_takeRelic(a)
		"factionVerb": ACT_factionVerb()
		"boonReroll": ACT_boonReroll(a)
		_: push_warning("campaign: unknown action " + name)

# ======================= campaign_meta.js: title, admiral, aspect, progression, help, run end =======================
func titleScreen() -> void:
	flush_async_saves()
	RUN = null; B = null
	map_trial_choice = false
	var acts = []
	var saved = SAVED_RUN != null or _broken_run
	if saved: A(acts, "continueRun")
	A(acts, "newRunScreen"); A(acts, "legacy"); A(acts, "help")
	show_page("title", {"saved": saved, "renown_dot": float(z0(META.get("renown"))) >= 15, "best": META["stats"].get("best"), "wins": META["stats"].get("wins")}, acts)
func _unplayable_run(run) -> bool:
	return run != null and (not saneRun(run) or run["fleet"].is_empty()
		or not FACTIONS.has(run["map"].get("fac")) or _sector_no(run) == 0
		or not run["fleet"].all(func(s): return s is Dictionary and s.has("uid")))
func _needs_run_recovery() -> bool:
	return _broken_run or _unplayable_run(SAVED_RUN)
func _show_run_recovery() -> void:
	var acts = []; A(acts, "discardBrokenRun"); A(acts, "closeModal")
	show_modal("brokenRun", {}, acts)
func ACT_discardBrokenRun() -> void:
	flush_async_saves()
	if not _needs_run_recovery(): return
	var old = [SAVED_RUN, saved_battle, saved_in_yard, _broken_run, META.duplicate(true)]
	SAVED_RUN = null; saved_battle = null; saved_in_yard = false; _broken_run = false
	_persist_save(false, true)
	if not last_save_ok:
		SAVED_RUN = old[0]; saved_battle = old[1]; saved_in_yard = old[2]; _broken_run = old[3]; META = old[4]
		changed.emit()
		return
	RUN = null; B = null
	run_active_ms = 0.0
	_run_active_tag = ""
	_run_active_state = ""
	admiralScreen()
func _aspect_pending(run) -> bool:
	if not (run is Dictionary) or jt(run.get("aspect")) or _sector_no(run) != 1 or run.get("pos") != null \
			or run.get("curNode") != null or run.get("reward") != null or not (run.get("stats") is Dictionary) \
			or z0(run["stats"].get("battles")) != 0 or not saneRun(run):
		return false
	# Old pre-pick checkpoints have no setup record. Opening the map seeds its stops, even before the first jump.
	for col in run["map"]["cols"]:
		if col.any(func(n): return n.get("seed") != null): return false
	return true
func ACT_continueRun() -> void:
	flush_async_saves()
	if _needs_run_recovery(): _show_run_recovery(); return
	if SAVED_RUN == null: return
	if saved_battle != null and _resume_saved_battle(): return
	if _aspect_pending(SAVED_RUN):
		RUN = clone(SAVED_RUN)
		picked_admiral = RUN["admiral"]; picked_faction = RUN["fac"]
		run_opt = {"alt": jt(RUN.get("altFleet")), "cmdAlt": jt(RUN.get("cmdOverride")), "heat": RUN.get("heat", []).duplicate()}
		aspectScreen()
		return
	RUN = clone(SAVED_RUN)
	changeFleet(func(): ensureFlagship(true))
	if RUN.get("reward") != null:
		mapScreen(); resumeReward()
	elif not _resume_node():
		mapScreen()
		_show_pending_arc()
	if SAVED_RUN != null: SAVED_RUN.erase("storyLegacy")   # issue 1338: the old-save repair gets this one Continue only
	if RUN == null: return
	RUN.erase("storyLegacy")
	var rep = (RUN["_repairs"] as Array).size() if RUN.get("_repairs") is Array else 0
	var lost = int(z0(RUN.get("_shipsDropped")))
	if rep > 0:
		toast("Your save came from an older version: " + ((str(lost) + " ship" + ("s" if lost > 1 else "") + " and ") if lost > 0 else "") + ((str(rep - lost) + " item" + ("s" if rep - lost > 1 else "") + " ") if rep - lost > 0 else "") + "no longer in the game " + ("were" if (lost > 0 or rep > 1) else "was") + " removed.")
		RUN.erase("_repairs"); RUN.erase("_shipsDropped")
		if page.get("kind") != "battle": saveRun()
	if jt(RUN.get("_trackRefund")):   # issue 4049 Package 2A
		toast("Class refits are part of Marks now: your class refit levels were refunded (+" + numstr(RUN["_trackRefund"]) + " " + hullWord() + ").")
		RUN.erase("_trackRefund")
		if page.get("kind") != "battle": saveRun()
func ACT_newRunScreen() -> void:
	if _needs_run_recovery(): _show_run_recovery(); return
	if _is_finale(SAVED_RUN): ACT_continueRun(); return   # issue 4477: open the waiting victory payoff first
	if SAVED_RUN != null:
		var acts = []; A(acts, "abandonRun"); A(acts, "closeModal")
		show_modal("abandon", {}, acts); return
	admiralScreen()
func _mine() -> Array:
	var out = []
	for id in ADMIRALS.keys():
		if or_(ADMIRALS[id].get("fac"), "sunward") == picked_faction: out.append(id)
	return out
# R1 (PROG-6): an admiral is yours when bought or when it costs nothing (each faction's first admiral); only yours can be picked or launched
func admiralOwned(id) -> bool:
	var a = ADMIRALS.get(id)
	return a != null and (playtestAll() or jt(META["admirals"].get(id)) or not (float(z0(a.get("cost"))) > 0))
# R1 (Ryan, Nov 1 11:54: "A for now for play tests"): the playtest switch. On, every admiral, the Legacy hull unlocks (carriers,
# battleships, the dreadnought) and every hull variant count as owned; renown, the unlock buttons and META underneath are untouched,
# so switching it off restores the R62 progression. Godot only: the browser oracle has no switch, so playtest_default stays false
# for the parity harnesses; campaign_ui.gd (the real game) turns the default on. The player's choice lives in META.opts.playtestAll.
var playtest_default := false
const PLAYTEST_HULLS = ["u_carrier", "u_battleship", "u_dread"]
func playtestAll(profile: Dictionary = META) -> bool:
	var o = profile.get("opts") if profile.get("opts") is Dictionary else {}
	return jt(o.get("playtestAll")) if o.has("playtestAll") else playtest_default
func set_playtest_all(on: bool) -> void:
	if not (META.get("opts") is Dictionary): META["opts"] = {}
	META["opts"]["playtestAll"] = on; persist_save(true)
func legacyHullOn(id) -> bool: return jt(META["unlocked"].get(id)) or (playtestAll() and PLAYTEST_HULLS.has(id))
func variantOwned(vid) -> bool: return playtestAll() or (META.get("variants") != null and jt(META["variants"].get(vid)))
func admiralScreen() -> void:
	var mine = _mine()
	if not mine.has(picked_admiral) or not admiralOwned(picked_admiral):
		var pa = null
		for id in mine:
			if admiralOwned(id):
				pa = id; break
		picked_admiral = pa if pa != null else mine[0]
	var acts = []
	for f in RUN_FACTIONS: A(acts, "pickFaction", f)
	for id in mine:
		if LINEAGE_TREES.has(id): A(acts, "lineage", id)
		if admiralOwned(id): A(acts, "pickAdmiral", id)
		else: A(acts, "buyAdmiral", id, float(z0(META.get("renown"))) >= float(ADMIRALS[id]["cost"]))   # R1 (PROG-2): locked admirals can be bought here
	var id0 = picked_admiral; var a = ADMIRALS[id0]; var ml = masteryLevel(id0)
	var opts = {"ml": ml, "alt": null, "cmd2": null, "heat": heatUnlocked()}
	if ml >= 1:
		opts["alt"] = altFleetPlan(id0, picked_faction); A(acts, "optAlt", "0"); A(acts, "optAlt", "1")
	if ml >= 3 and jt(a.get("cmd")):
		var c2 = altCommand(id0)
		if c2 != null:
			opts["cmd2"] = c2; A(acts, "optCmd", "0"); A(acts, "optCmd", "1")
	if opts["heat"]:
		for k in HEAT.keys(): A(acts, "optHeat", k)
	A(acts, "startRun", "", admiralOwned(picked_admiral)); A(acts, "title")
	show_page("admiral", {"mine": mine, "opts": opts}, acts)
func ACT_startRun() -> void:
	if not admiralOwned(picked_admiral): return
	var ml = masteryLevel(picked_admiral)
	# Issue 1217 phase 4: a Launch after Back reuses the random state the dropped run started from, so Back then Launch
	# cannot reroll patrons, founder relic, map or the aspect offer. Twin: ACT.startRun in campaign_meta.js.
	if META.has("parkedRng"):
		rng.rnd_seed(int(META["parkedRng"])); META.erase("parkedRng")
	_launch_rng = JSM.to_u32(rng.rng_s)
	var options := {"alt": run_opt["alt"] and ml >= 1, "cmdAlt": run_opt["cmdAlt"] and ml >= 3,
		"heat": run_opt["heat"].duplicate() if heatUnlocked() else [], "mapTrial": map_trial_choice}
	newRun(picked_admiral, picked_faction, options, false)
	map_trial_choice = false
	tel("run_start", {"fac": RUN["fac"], "admiral": picked_admiral})
	_aspect_setup = {"offer": _roll_aspect_offer(), "launchRng": _launch_rng}
	saveRun()
	aspectScreen()
func _aspect_allowed(k, flagship) -> bool:
	return ASPECTS.has(k) and (k != "storm" or (flagship != null and float(derive(flagship)["shMax"]) > 0.0))
func _roll_aspect_offer() -> Array:
	# Shuffle first so excluding Storm Array costs no extra draws and leaves the fourth choice intact.
	var flagship = ensureFlagship()
	var pool = shuffle(ASPECTS.keys()).filter(func(k): return _aspect_allowed(k, flagship))
	return pool.slice(0, 4 if float(z0(RUN.get("mastery"))) >= 2 else 3)
func aspectScreen() -> void:
	var f = ensureFlagship()
	var opts = _aspect_setup.get("offer")
	if not (opts is Array) or opts.is_empty() or not opts.all(func(k): return _aspect_allowed(k, f)):
		opts = _roll_aspect_offer()
		_aspect_setup = {"offer": opts, "launchRng": _launch_rng}
	W["aspOffer"] = opts
	var acts = []
	for k in opts: A(acts, "pickAspect", k)
	A(acts, "backToSetup")
	show_page("aspect", {"flag": f, "opts": opts}, acts)
const ASPECT_CORE := {"ram": "rook", "lancer": "star", "hive": "hunger", "storm": "storm", "bulwark": "iron", "admiral": "ember"}

func _remap_signals(old_core, new_core) -> void:
	if not (RUN.get("map") is Dictionary): return
	for col in RUN["map"]["cols"]:
		for node in col:
			var rw = node.get("rw")
			if rw is Dictionary and rw.get("k") == "boon" and rw.get("p") == old_core: rw["p"] = new_core

# The opening map already exists. Preserve the gift, every held protocol (including Duos)
# and the random stream when bringing the Aspect's Core into Sector 1.
func pairAspectCore(k: String) -> Variant:
	var core = ASPECT_CORE.get(k)
	if RUN == null or RUN.get("sector") != 1 or core == null: return null
	var patrons: Array = RUN["patrons"]
	if patrons.has(core): return null
	for i in range(patrons.size() - 1, -1, -1):
		var old = patrons[i]
		if eatsCoreBoon({"id": RUN.get("giftBoon")}, old): continue
		if RUN.get("boons", []).any(func(b): return eatsCoreBoon(b, old)): continue
		patrons[i] = core
		_remap_signals(old, core)
		return old
	# A restored setup can have every existing Core protected.
	patrons.append(core)
	return null

func _set_aspect(k) -> void:
	RUN["aspect"] = k; ensureFlagship()
# Issue 1217 phase 4: Back from the flagship page. The run newRun just made has no aspect yet and was never played: drop it,
# its save and its count (its starting random state is parked in META for the next Launch), and return to the faction and admiral desk with every pick kept. Twin: ACT.backToSetup in
# campaign_meta.js.
var _launch_rng = -1   # the random state the newest Launch started from (Back parks it in META)
func ACT_backToSetup() -> void:
	flush_async_saves()
	if RUN == null or jt(RUN.get("aspect")): return
	if _launch_rng >= 0: META["parkedRng"] = _launch_rng
	map_trial_choice = RUN.get("mapTrial") == true   # Test maps stays on for the next Launch (Godot only; the browser has none)
	META["stats"]["runs"] = max(0.0, float(z0(META["stats"].get("runs"))) - 1.0)
	RUN = null; SAVED_RUN = null; persist_save()
	admiralScreen()
func ACT_pickAspect(k: String) -> void:
	if RUN == null or not _aspect_allowed(k, ensureFlagship()): return
	changeFleet(_set_aspect.bind(k))
	pairAspectCore(k)
	tel("aspect_pick", {"id": k})
	introModal()
func introModal() -> void:
	_prepare_arc()
	saveRun()
	mapScreen()
	var acts = []; A(acts, "closeModal")
	show_modal("intro", {"fac": RUN["map"]["fac"], "cond": sectorCond()}, acts)
func favFirst() -> Array:
	var lf = or_(META["opts"].get("lastFac"), "sunward"); var out = [lf]
	for f in RUN_FACTIONS:
		if f != lf: out.append(f)
	return out
func legacyScreen() -> void:
	var acts = []
	for t in ["variants", "legacy", "mastery", "favour", "heat", "fallen"]: A(acts, "progTab", t)
	if prog_tab == "legacy":   # R1 (PROG-2): the Legacy unlocks get a screen again
		for id in LEGACY.keys():
			var u = LEGACY[id]
			if jt(META["unlocked"].get(id)) or (jt(u.get("req")) and not jt(META["unlocked"].get(u["req"]))): continue
			A(acts, "buyLegacy", id, float(z0(META.get("renown"))) >= float(u["cost"]))
	if prog_tab == "variants":
		for f in favFirst():
			for vid in HULL_VARIANTS.keys():
				var v = HULL_VARIANTS[vid]
				if HULLS[v["base"]].get("fac") != f: continue
				if not variantOwned(vid) and not jt(v.get("arc")): A(acts, "buyVariant", vid, float(z0(META.get("renown"))) >= float(v["cost"]))   # R41: arc variants are earned, never bought
	if prog_tab == "mastery":
		for f in favFirst():
			for id in ADMIRALS.keys():
				if or_(ADMIRALS[id].get("fac"), "sunward") == f and LINEAGE_TREES.has(id): A(acts, "lineage", id)
	A(acts, "title")
	show_page("legacy", {"tab": prog_tab}, acts)
func lineageScreen(id) -> void:
	if not LINEAGE_TREES.has(id): return
	var acts = []
	for n in lineageNodes(id): A(acts, "offerLineage", n["key"], lineageCanPick(n["key"]))
	A(acts, "offerRespec", id, lineageCanRespec(id)); A(acts, "progTab", "mastery")
	show_page("lineage", {"id": id}, acts)
func ACT_buyLegacy(id: String) -> void:   # R1 (PROG-2)
	var u = LEGACY.get(id)
	if u == null or jt(META["unlocked"].get(id)) or (jt(u.get("req")) and not jt(META["unlocked"].get(u["req"]))) or float(z0(META.get("renown"))) < float(u["cost"]): return
	META["renown"] = float(META["renown"]) - float(u["cost"]); META["unlocked"][id] = true
	persist_save(true); legacyScreen()
func ACT_buyAdmiral(id: String) -> void:   # R1 (PROG-2): bought on the admiral screen, where locked admirals show
	var a = ADMIRALS.get(id)
	if a == null or admiralOwned(id) or float(z0(META.get("renown"))) < float(a["cost"]): return
	META["renown"] = float(META["renown"]) - float(a["cost"]); META["admirals"][id] = true
	tel("admiral_buy", {"id": id, "cost": a["cost"]}); persist_save(true); act("pickAdmiral", id)
func ACT_buyVariant(id: String) -> void:
	var v = HULL_VARIANTS.get(id); META["variants"] = or_(META.get("variants"), {})
	if v == null or jt(v.get("arc")) or variantOwned(id) or float(z0(META.get("renown"))) < float(v["cost"]): return   # R41: arc variants are earned, never bought
	META["renown"] = float(META["renown"]) - float(v["cost"]); META["variants"][id] = true
	tel("variant_buy", {"id": id}); persist_save(true); legacyScreen()
func helpScreen() -> void:
	var acts = []; A(acts, "title"); show_page("help", {}, acts)
func runRenown() -> float:
	return runRenownOf(RUN)
func runRenownOf(run) -> float:   # issue 3786: the debrief reads a finished run's base the same way
	if run == null: return 0.0
	var s = run["stats"]
	return float(s["battles"]) * 2 + float(s["elites"]) * 4 + float(s["bosses"]) * 15 + floor(float(s["kills"]) / 4.0) + (float(run["sector"]) - 1) * 5
func facProgress(fac: String) -> float:
	var total = 0.0
	for id in ADMIRALS.keys():
		if or_(ADMIRALS[id].get("fac"), "sunward") == fac: total += masteryXP(id)
	return total
func nextFacPick() -> Variant:
	var won = or_(META["stats"].get("wonFacs"), [])
	var pool = RUN_FACTIONS.filter(func(f): return f != RUN["fac"] and not won.has(f))
	if pool.is_empty(): pool = RUN_FACTIONS.filter(func(f): return f != RUN["fac"])
	if pool.is_empty(): return null
	var best = pool[0]; var bestv = facProgress(best)
	for f in pool:
		var v = facProgress(f)
		if v > bestv: best = f; bestv = v
	return best
# The faction's other admirals, who take the flat bench share of a run's mastery XP (issue 4049 Package 2A).
func benchAdmirals(fac, flown) -> Array:
	return ADMIRALS.keys().filter(func(id): return or_(ADMIRALS[id].get("fac"), "sunward") == fac and id != flown)
func masteryCredit(id, xp) -> Dictionary:
	var cap = masteryXPCap(id); var old = masteryXP(id); var total = old + xp
	META["mastery"][id] = max(old, min(cap, total))   # a reset evolution keeps its earned XP even when the cap drops back
	return {"xp": max(0.0, META["mastery"][id] - old), "overflow": max(0.0, total - max(cap, old))}
# Issue 4049 Package 2A: the flown admiral takes the whole earning; every benched admiral of the faction takes BENCH_SHARE of
# it. XP past a full bar is not banked anywhere (no heir pick, no shadow pool). The bench row keeps the "shadow" key the
# debrief and saved reports read.
func awardLineageXP(flown, fac, xp, flown_bonus := 0) -> Dictionary:
	var total := float(xp) + float(flown_bonus)
	var active = masteryCredit(flown, total); var bench = []
	for id in benchAdmirals(fac, flown):
		var gain = masteryCredit(id, total * BENCH_SHARE)
		bench.append({"id": id, "xp": gain["xp"], "rate": BENCH_SHARE})
	return {"mxGain": active["xp"], "mxOverflow": active["overflow"], "shadow": bench}
func inheritanceLine(id) -> Dictionary:
	var level = masteryLevel(id); var xp = masteryXP(id); var has_cap = _has_capstone(id)
	var cap_level = capstoneMasteryLevel(id); var cap_next = capstoneMasteryNext(id) if has_cap else null
	# One bar: the next level is the next threshold, except that the bar waits at the capstone level until one is chosen.
	var next = LINEAGE_XP[level + 1] if level + 1 < LINEAGE_XP.size() and (level < CAPSTONE_LEVEL or has_cap) else null
	return {"id": id, "xp": xp, "level": level, "next": next, "remaining": 0 if next == null else max(0.0, float(next) - xp), "hasCap": has_cap, "capLevel": cap_level, "capNext": cap_next}
func inheritanceNextIsCap(line: Dictionary) -> bool:
	return jt(line.get("hasCap")) and line.get("next") != null and line.get("capNext") != null and is_equal_approx(float(line["next"]), float(line["capNext"]))
func inheritanceSummary(run) -> Dictionary:
	var cy = run["carry"]; var balance = float(z0(META.get("renown"))); var affordable = []
	for id in LEGACY:
		var u = LEGACY[id]
		if not jt(META["unlocked"].get(id)) and (not jt(u.get("req")) or jt(META["unlocked"].get(u["req"]))) and float(u["cost"]) <= balance:
			affordable.append({"id": id, "n": u["n"], "cost": u["cost"], "kind": "Doctrine", "fresh": float(u["cost"]) > balance - float(cy["ren"])})
	for id in HULL_VARIANTS:
		var u = HULL_VARIANTS[id]
		if not jt(u.get("arc")) and not jt(META["variants"].get(id)) and float(u["cost"]) <= balance:
			affordable.append({"id": id, "n": u["n"], "cost": u["cost"], "kind": FACTIONS[HULLS[u["base"]]["fac"]]["n"] + " hull", "fresh": float(u["cost"]) > balance - float(cy["ren"])})
	var flown = inheritanceLine(run["admiral"]); var tree = LINEAGE_TREES.has(run["admiral"]); var build = lineageBuild(run["admiral"])
	var nodes = lineageNodes(run["admiral"]) if tree else []; var chosen = []; var ready = false
	for node in nodes:
		if node["state"] == "chosen": chosen.append(node["n"])
		if node["branch"] == "cap" and node["state"] == "available": ready = true
	var earned = []
	for level in range(int(cy["mx0"]) + 1, int(cy["mx1"]) + 1):   # one bar: mastery perks (1 to 4) and capstone mastery (9 to 11)
		if level < MASTERY_PERKS.size() or level > CAPSTONE_LEVEL: earned.append(masteryPerk(level).duplicate(true))
	flown.merge({"tree": tree, "pending": maxi(0, mini(3, int(flown["level"]) - 4) - build["picks"].size()) if tree else 0, "capstoneReady": ready, "chosen": chosen, "earned": earned})
	var shadow = []
	for row in cy["shadow"]:
		var entry = inheritanceLine(row["id"]); entry.merge(row, true); entry["total"] = masteryXP(row["id"]); shadow.append(entry)
	var cores = []
	for id in run.get("coreSync", {}):
		var before = run["coreSync"][id]
		if not PATRONS.has(id) or favourOf(id) <= float(before): continue
		var total = favourOf(id); var tier = favourTier(id); var next = FAVOUR_TIERS[tier + 1] if tier + 1 < FAVOUR_TIERS.size() else null
		cores.append({"id": id, "before": before, "gain": total - float(before), "total": total, "tier": tier, "next": next["at"] if next != null else null,
			"remaining": float(next["at"]) - total if next != null else 0, "tierUp": total >= float(FAVOUR_TIERS[tier]["at"]) and float(before) < float(FAVOUR_TIERS[tier]["at"])})
	return {"balance": balance, "affordable": affordable, "flown": flown, "shadow": shadow, "cores": cores, "hunter": hunterDebrief(run)}
# nf is the faction the end screen's main button starts (endRun). Only a new faction joins the action list: that list is part
# of the saved campaign records (parity_campaign.gd acts_str), and every saved defeat was written without a nextFac. The
# debrief's own button starts the replay, and act() takes nextFac listed or not (issue 4546).
func endActions(run, nf) -> Array:
	var acts = []
	A(acts, "progTab", "legacy"); A(acts, "progTab", "variants")
	if LINEAGE_TREES.has(run["admiral"]): A(acts, "lineage", run["admiral"])
	else: A(acts, "progTab", "mastery")
	if nf != null and nf != run["fac"]:
		A(acts, "nextFac", nf); A(acts, "newRunScreen")
	else: A(acts, "newRunScreen")
	A(acts, "title")
	return acts
# Issue 4905: the least a settled battle pays, as [Renown, mastery XP]. A fresh profile's first finished run reaches mastery level 1.
const LOSS_FLOOR := [8, 2]
const FIRST_RUN_FLOOR := [15, 6]
func endRun(victory: bool, abandoned: bool = false, prize: String = "") -> void:
	flush_async_saves()
	if RUN == null or jt(RUN.get("over")): return
	if victory and _is_finale(RUN) and prize.is_empty(): return
	if prize != "" and (not victory or abandoned or not VICTORY_REWARDS.has(prize) or not _is_finale(RUN)
			or _finale_paid(RUN, META)): return
	# Clear the old checkpoint before staging its earnings. Commit both changes together or leave the run as it was.
	var old = []
	if abandoned:
		old = [SAVED_RUN, saved_battle, saved_in_yard, META.duplicate(true), tel_log.duplicate()]
		SAVED_RUN = null; saved_battle = null; saved_in_yard = false
	var s = RUN["stats"]
	# Read before this run is counted. An old profile can lack finishedRuns, so its wins and losses count too.
	var first_run: bool = not abandoned and ["finishedRuns", "wins", "losses"].all(func(k): return int(z0(META["stats"].get(k))) == 0)
	if not abandoned and META["stats"].has("finishedRuns"): META["stats"]["finishedRuns"] += 1
	var prevBest = float(z0(META["stats"].get("best"))); META["stats"]["best"] = max(prevBest, float(RUN["sector"]))
	if victory:
		META["stats"]["wins"] = float(META["stats"]["wins"]) + 1; META["stats"]["wonFacs"] = or_(META["stats"].get("wonFacs"), [])
		if not META["stats"]["wonFacs"].has(RUN["fac"]): META["stats"]["wonFacs"].append(RUN["fac"])
	elif not abandoned:
		META["stats"]["losses"] = float(z0(META["stats"].get("losses"))) + 1
	for f in RUN["fallen"]: META["fallen"].append(f)
	if META["fallen"].size() > 80: META["fallen"] = META["fallen"].slice(META["fallen"].size() - 80)
	tel("run_end", {"victory": victory, "abandoned": abandoned, "fac": RUN["fac"], "stats": s, "hunter": hunterTelSummary()})   # #122: the run's Hunter record
	var hl = heatLevel(RUN.get("heat")); var ren = jsround(runRenown() * (1.0 + 0.1 * hl))
	var mx0 = masteryLevel(RUN["admiral"]); var mxEarned = (float(s["battles"]) - float(s["elites"]) - float(s["bosses"])) + float(s["elites"]) * 2 + float(s["bosses"]) * 5 + (10.0 if victory else 0.0)
	# The battle counter only counts wins. A settled combat loss leaves a report even on Battle 1.
	var report = RUN.get("last_battle_report")
	var participation := 0
	var lost_battle: bool = not victory and not abandoned and report is Dictionary and report.get("result") == "loss"
	if lost_battle or (victory and first_run):
		var least: Array = FIRST_RUN_FLOOR if first_run else LOSS_FLOOR
		participation = maxi(0, least[0] - int(ren))
		ren = maxi(least[0], int(ren))
		mxEarned = maxi(least[1], int(mxEarned))
	var bonus: Dictionary = VICTORY_REWARDS.get(prize, {})
	if not bonus.is_empty():
		META["lastVictoryReward"] = _run_identity(RUN)
		RUN["reward"] = null
		ren += int(bonus.get("ren", 0))
		tel("victory_reward", {"id": prize})
	META["renown"] = float(z0(META.get("renown"))) + ren
	var earnings = awardLineageXP(RUN["admiral"], RUN["fac"], mxEarned, int(bonus.get("flown", 0)))
	if hl > 0 and not abandoned:
		# R63: +2 XP per Heat point to the flown line (issue 4049 Package 2A: the faction shadow pool share is gone with the pool)
		var hx = masteryCredit(RUN["admiral"], hl * 2.0)
		earnings["mxGain"] = float(earnings["mxGain"]) + float(hx["xp"]); earnings["mxOverflow"] = float(earnings["mxOverflow"]) + float(hx["overflow"])
	var mx1 = masteryLevel(RUN["admiral"])
	runXPTel(RUN, earnings, victory)   # Job 7 step 11: per run XP by line for the F1 play log report
	if victory and hl > 0:
		META["heatBest"] = or_(META.get("heatBest"), {}); META["heatBest"][RUN["fac"]] = max(float(z0(META["heatBest"].get(RUN["fac"]))), hl)
	RUN["carry"] = {"ren": ren, "mx0": mx0, "mx1": mx1, "hl": hl}
	RUN["carry"].merge(earnings)
	if participation > 0: RUN["carry"]["participation"] = participation
	if not bonus.is_empty(): RUN["carry"]["victoryReward"] = prize
	if arcs_on and not abandoned and arc_end_cb is Callable and (arc_end_cb as Callable).is_valid() and _arc_played(3): arc_end_cb.call(victory)
	RUN["carry"]["inheritance"] = inheritanceSummary(RUN)
	RUN["over"] = true; SAVED_RUN = null; saved_battle = null
	if abandoned or not bonus.is_empty(): _persist_save(false, true)
	else: persist_save()
	if abandoned and not last_save_ok:
		SAVED_RUN = old[0]; saved_battle = old[1]; saved_in_yard = old[2]; META = old[3]; tel_log = old[4]
		RUN = null
		changed.emit()
		return
	var nf = nextFacPick() if victory else RUN["fac"]   # issue 4546: a defeat or an abandoned run offers its own faction again
	var acts = endActions(RUN, nf)
	var mins = null
	var tag_ok := _run_active_tag == _active_run_tag(RUN)
	if tag_ok and _run_active_state == "known":
		mins = 0.0 if run_active_ms <= 0.0 else max(1.0, jsround(run_active_ms / 60000.0))
	elif tag_ok and _run_active_state == "unknown":
		mins = null
	elif jt(RUN.get("t0")):
		var wall_ms := now_ms() - float(RUN["t0"])
		if wall_ms > 0.0 and wall_ms <= LEGACY_PLAYTIME_CAP_MS:
			mins = max(1.0, jsround(wall_ms / 60000.0))
	run_active_ms = 0.0
	_run_active_tag = ""
	_run_active_state = ""
	show_page("end", {"victory": victory, "abandoned": abandoned, "run": RUN, "next": nf, "prevBest": prevBest, "mins": mins}, acts)
	RUN = null
	if not last_save_ok: _show_save_failure()
	ended = true

# ======================= campaign_run.js: map, fleet, shipyard, drydock, events, rewards =======================
func completeNode(checkpoint := true) -> void:
	var n = findNode(RUN.get("curNode")) if RUN.get("curNode") != null else null
	if n != null: n["done"] = true
	RUN["curNode"] = null; RUN.erase("inYard")
	if checkpoint: saveRun()
# issue 1480 (R381, RULEBOOK 11.8): a retreat puts the fleet back on the stop it came from (the visited stop one column back, or
# the sector's start before the first column); the stop it fled stays on the map unbeaten, with the same seed and enemy
func retreatBack() -> void:
	var n = findNode(RUN.get("curNode")) if RUN.get("curNode") != null else null; var from = null
	if n != null:
		for e in RUN["map"]["edges"]:
			var p = findNode(e[0])
			if e[1] == n["id"] and p != null and jt(p.get("done")):
				from = p["id"]; break
		_requeue_abandoned_followup(n, from)
	RUN["pos"] = from; RUN["curNode"] = null; RUN.erase("inYard")
	saveRun()

# Issue 1652: retreating from a queued follow-up fight must not leave the unresolved follow-up stranded on the abandoned node
# if the player chooses a sibling outgoing stop. Re-queue it at the front of RUN.eventQueue with afterStops=0.
func _requeue_abandoned_followup(n: Dictionary, from) -> void:
	var qid := ""
	var qstate: Dictionary = {}
	var qfight = null
	var qseed = null
	if n.get("queuedEv") is Dictionary and jt(n["queuedEv"].get("evId")):
		var q: Dictionary = n["queuedEv"]
		qid = str(q["evId"])
		if q.get("state") is Dictionary: qstate = (q["state"] as Dictionary).duplicate(true)
		qfight = q.get("evFight")
		qseed = q.get("seed")
		if qseed == null and n.get("seed") != null:
			qseed = float((int(n["seed"]) ^ 0x27d4eb2f) & 0xFFFFFFFF)
		n.erase("queuedEv")
	elif n.get("evFight") != null and jt(n.get("evId")):
		var ev = _event_by_id(str(n["evId"]))
		if ev is Dictionary and jt(ev.get("queuedOnly")):
			qid = str(n["evId"])
			if n.get("evState") is Dictionary: qstate = (n["evState"] as Dictionary).duplicate(true)
			qfight = n.get("evFight")
			if n.get("evSeed") != null:
				qseed = float(n["evSeed"])
			elif n.get("seed") != null:
				qseed = float((int(n["seed"]) ^ 0x27d4eb2f) & 0xFFFFFFFF)
			n.erase("evId"); n.erase("evState"); n.erase("evFight"); n.erase("evSeed")
	if qid == "": return
	RUN["eventQueue"] = or_(RUN.get("eventQueue"), [])
	if RUN.get("seenEvents") is Array: RUN["seenEvents"].erase(qid)
	for i in range(RUN["eventQueue"].size() - 1, -1, -1):
		if RUN["eventQueue"][i] is Dictionary and str(RUN["eventQueue"][i].get("evId", "")) == qid:
			RUN["eventQueue"].remove_at(i)
	var requeue := {"evId": qid, "afterStops": 0, "retry": true}
	if not qstate.is_empty(): requeue["state"] = qstate
	if qfight != null: requeue["evFight"] = qfight
	if qseed != null: requeue["seed"] = float(qseed)
	if from != null: requeue["lastNode"] = "%d:%s" % [int(or_(RUN.get("sector"), 1)), str(from)]
	RUN["eventQueue"].push_front(requeue)
func _nodes() -> Array:
	var out = []
	for c in RUN["map"]["cols"]:
		for n in c: out.append(n)
	return out
func mapScreen() -> void:
	B = null
	var m = RUN["map"]; var avail = availableNodes(); var all = _nodes()
	for n in all:
		if not jt(n.get("done")) and not jt(n.get("enc")) and (n["type"] == "battle" or n["type"] == "elite"): n.merge(rollEncounter(n["type"], n["col"]), true)
	if not jt(m.get("region")):
		m["region"] = pickRegion(m["fac"]); m["biome"] = rollBiome(m["region"])
		for n in all:
			if not jt(n.get("done")):
				n["map"] = regionMap(m["region"], n["col"], m["cols"].size()); fitEncounter(n)
		saveRun()
	ensureHunter(); ensurePatrons()
	for n in all:
		if not jt(n.get("done")) and not jt(n.get("rw")) and _is(n, ["battle", "elite", "boss"]): n["rw"] = rollNodeReward(n["type"])
	if nodeSeeds(all) > 0: saveRun()
	var acts = []
	A(acts, "saveQuit")
	for n in all:
		if not RUN.has("pendingArc") and avail.has(n["id"]): A(acts, "enterNode", n["id"])
	if verbFor() != null: A(acts, "factionVerb", "", verbCanUse())
	A(acts, "fleetScreen")
	show_page("map", {"avail": avail}, acts)
func ACT_enterNode(id: String) -> void:
	if RUN.has("pendingArc"):
		if modal_d == null: _show_pending_arc()
		if RUN.has("pendingArc"): return
	if not availableNodes().has(id): return
	if showCoreEatOffer(): return
	if showBeat3(): return
	var n = findNode(id); RUN["pos"] = id; RUN["curNode"] = id
	_tick_event_queue("%d:%s" % [int(or_(RUN.get("sector"), 1)), str(id)])
	tel("node", {"type": n["type"], "col": n["col"]})
	if _try_open_due_queued_event(n): return
	_enter_node_stop(n)

func _enter_node_stop(n: Dictionary) -> void:
	n.erase("queuedPendingStop")
	if _is(n, ["battle", "elite", "boss"]) or hunterNodeIs(n):   # issue 1175: an unmet Hunter meets you at any column 4 stop
		_enter_battle_node(n)
	else: _open_stop(n)

func _try_open_due_queued_event(n: Dictionary) -> bool:
	if n.get("queuedEv") is Dictionary and jt(n["queuedEv"].get("evId")):
		return _resume_queued_event(n)
	# Unvisited pure event nodes surface due follow-ups through eventScreen -> nextEvent() so the follow-up replaces the random card.
	# A visited pure event node that already caches a base event (e.g. after retreating from a base event fight) routes due follow-ups
	# through queuedEv + queuedPendingStop so the follow-up fires first and the cached base event stays intact to resume afterward.
	var cached_ev: bool = jt(n.get("evId")) or jt(n.get("hunterEvent"))
	if n["type"] == "event" and not hunterNodeIs(n) and not cached_ev: return false
	var due := _pop_due_queued_event()
	if due.is_empty(): return false
	var qev: Dictionary = due["ev"]
	RUN["seenEvents"] = or_(RUN.get("seenEvents"), [])
	if not RUN["seenEvents"].has(qev["id"]): RUN["seenEvents"].append(qev["id"])
	var qrec := {"evId": qev["id"], "state": (due.get("state") as Dictionary).duplicate(true) if due.get("state") is Dictionary else {}}
	if due.has("evFight"): qrec["evFight"] = due["evFight"]
	if due.has("seed"): qrec["seed"] = float(due["seed"])
	elif n.get("seed") == null: qrec["seed"] = floor(rnd() * 4294967296.0)
	n["queuedEv"] = qrec
	saveRun()
	return _resume_queued_event(n)

func _resume_queued_event(n: Dictionary) -> bool:
	var q = n.get("queuedEv")
	if not (q is Dictionary) or not jt(q.get("evId")): return false
	var ev = _event_by_id(str(q["evId"]))
	if ev == null:
		n.erase("queuedEv"); return false
	var evf := _event_for_faction(ev)
	if q.get("evFight") != null:
		var want_k = q["evFight"]
		for i in range(evf["o"].size()):
			var o = evf["o"][i]; var r = o.get("r")
			if want_k == or_(o.get("k"), str(i)) and r is Dictionary and jt(r.get("fight")):
				_restore_legacy_story_modifier()
				var qcfg := _event_battle_cfg(n, r)
				qcfg["queuedFollowup"] = true
				if q.get("seed") != null: qcfg["seed"] = float(q["seed"])
				battleScreen(qcfg); return true
	show_event(evf)
	return true

func _resume_pending_stop() -> void:
	var n = findNode(RUN.get("curNode")) if RUN != null and RUN.get("curNode") != null else null
	if n == null or jt(n.get("done")):
		mapScreen(); return
	n.erase("queuedPendingStop")
	if _try_open_due_queued_event(n): return
	_enter_node_stop(n)

func _open_stop(n: Dictionary) -> void:
	if n["type"] == "event": eventScreen(n)
	elif n["type"] == "shipyard": shipyardScreen(n)
	elif n["type"] in ["drydock", "field"]: repairStopScreen(n)   # an older map's "field" stop opens as the one repair stop

func battle_node_kind(n: Dictionary, hunter: bool) -> String:
	var kind: String = n["type"]
	if kind == "boss": return kind
	if hunter or (kind == "battle" and jt(RUN.get("ambush"))): return "elite"
	return kind

func _enter_battle_node(n: Dictionary) -> void:
	var hunter = hunterNodeIs(n)
	# Issue 4049 Package 3A: lock the salvage pair the map shows (an elite's, or the one his fight on another stop pays)
	# before losses in the fight can change what the fleet could use
	if n["type"] == "elite" or n.get("relicOffer") is Array or (hunter and n["type"] != "boss"):
		var lock := eliteRelicOffer(n)
		if n.get("relicOffer") is Array or not lock.is_empty(): n["relicOffer"] = lock
	var kind = battle_node_kind(n, hunter); var fac = nodeFaction(n)
	if kind == "boss" and hunter:   # issue 1480 (R384): he joins the boss fight
		battleScreen({"kind": "boss", "fac": fac, "col": n["col"], "node": n["id"], "hunter": hunterBattleCfg()}); return
	if hunter:   # B4: the Hunter fight (marked on the map beforehand)
		var hunter0 = hunterActive(); var fa = hunterBeh().get("fleet")
		var nc = {"kind": kind, "fac": hunter0["fac"], "col": n["col"], "node": n["id"], "hunter": hunterBattleCfg()}
		if fa != null and ARCHETYPES.has(fa): nc["arch"] = fa
		battleScreen(nc); return
	if n["type"] == "battle" and kind == "elite":
		fac = RUN["map"]["fac"] if RUN["fac"] == "meridian" else "meridian"; RUN["ambush"] = false   # a retreat puts it back (finishBattle)
		var ambush_who: String = str({"sunward": "A Sunward Crusade ambush", "meridian": "A Meridian Directorate ambush", "hullbreakers": "An Ashfall Hullbreaker ambush", "chorus": "A Chorus ambush bio-fleet", "glasswrights": "A Glasswright ambush wing", "eclipse": "An Eclipse ambush wing"}.get(fac, "An enemy ambush"))
		toast(ambush_who + " has tracked your fleet down.")
	battleScreen({"kind": kind, "fac": fac, "col": n["col"], "node": n["id"]})

# Issue 1451: Continue into the round the battle was saved at. False (and the save is dropped) when it cannot be restored: Continue
# then loads the last checkpoint (usually the map before the stop), as it did before round saves.
func _resume_saved_battle() -> bool:
	var sb = saved_battle
	var why = ""
	var decided: bool = sb.get("outcome") is String   # issue 4590: a finished fight only has to be settled, so it needs no battle scene
	if not decided and (battle_mode != "external" or not battle_restore.is_valid()): why = "no battle scene"
	# The snapshot carries its own run (taken at the round start), so it does not need the checkpoint to point at the fight: the
	# checkpoint is usually the map before the stop was entered (Artoo on PR 1486). It must belong to the same run, and any newer
	# checkpoint outside a battle has already dropped it (saveRun).
	elif _id_text(SAVED_RUN.get("t0")) != _id_text(sb.get("t0")): why = "the save belongs to another run"
	elif SAVED_RUN.get("reward") != null: why = "the run has already reached its reward"
	var res = {}
	if why == "":
		res = _unpack_outcome(sb) if decided else battle_restore.call(sb)
		if res is Dictionary and res.has("launch_error"): return true   # the host is returning to title, keep the checkpoint untouched
		if not (res is Dictionary) or res.has("error") or not (res.get("B") is Dictionary) or not (res.get("run") is Dictionary): why = str(res.get("error", "restore failed")) if res is Dictionary else "restore failed"
		elif _unplayable_run(res["run"]) or not _finite_cap(res["run"]): why = "the snapshot has the wrong shape"
	if why != "":
		saved_battle = null
		push_warning("campaign: the round save was not used (%s); back to the last checkpoint" % why)
		toast(_round_restore_message(why))
		return false
	RUN = res["run"]; B = res["B"]
	_migrate_ledger(RUN)
	if sb.get("campaignRng") is int or sb.get("campaignRng") is float:
		rng.rng_s = int(sb["campaignRng"])
	var c = B["cfg"]
	tel("battle_resume", {"round": B["round"], "kind": c.get("kind"), "fac": c.get("fac")})
	if decided:   # straight on to the prizes, the debrief or the map, as when the result card closes
		show_page("battle", {"cfg": c}, [])
		finish_battle(sb["outcome"])
		return true
	_pin_hunter_reinforcements()
	var acts = []
	A(acts, "battle", "win"); A(acts, "battle", "partial"); A(acts, "battle", "loss")
	if c.get("kind") != "boss": A(acts, "c3retreat")
	show_page("battle", {"cfg": c}, acts)
	pending_battle = c; battle_requested.emit()
	return true

# Issue 4590: the finished battle and its run out of a decided save. Nothing is replayed, so a game update since then does not
# void the result as it does a round: the run only goes through the same repairs as a loaded checkpoint.
func _unpack_outcome(sb: Dictionary) -> Dictionary:
	if not (sb["outcome"] in ["win", "loss", "retreat"]): return {"error": "the snapshot has the wrong shape"}
	var u := Snap.unpack(Marshalls.base64_to_raw(sb["data"]), int(z0(sb.get("size"))))
	if u.has("error"): return u
	var root = u["root"]
	if not (root is Dictionary and root.get("B") is Dictionary and root.get("run") is Dictionary and root["B"].get("cfg") is Dictionary
			and root["B"].get("units") is Array and saneRun(root["run"])): return {"error": "the snapshot has the wrong shape"}
	var b: Dictionary = root["B"]
	var cfg: Dictionary = b["cfg"]
	var rnd_no = b.get("round")
	if not (cfg.get("kind") is String and str(cfg["kind"]) != "" and (rnd_no is int or rnd_no is float) and is_finite(float(rnd_no))):
		return {"error": "the snapshot has the wrong shape"}
	for unit in b["units"]:
		if not (unit is Dictionary and unit.get("side") is String and (unit.get("ship") == null or unit.get("ship") is Dictionary)):
			return {"error": "the snapshot has the wrong shape"}
	if sb["fp"] != BattleAPI.snapshot_fingerprint():
		root["run"] = migrateRun(root["run"], last_load_renamed)
		SaveRename.faction_tree(cfg, last_load_renamed, "battle cfg")
		SaveRename.hunter_cfg(cfg, last_load_renamed)
		SaveRename.faction_tree(b["units"], last_load_renamed, "battle units")
	if _unplayable_run(root["run"]) or not _finite_cap(root["run"]): return {"error": "the snapshot has the wrong shape"}
	b["busy"] = false   # decided with enemy orders still queued, it was saved in the middle of their turn
	return root

static func _round_restore_message(why: String) -> String:
	match why:
		"the snapshot is from other rules":
			return "The game was updated since this save, so the run goes back to its last checkpoint before this fight."
		"no battle scene":
			return "The battle scene is unavailable. Loaded the last checkpoint."
		"the save belongs to another run":
			return "The round save is from another run. Loaded the last checkpoint."
		"the run has already reached its reward":
			return "This run already reached its reward. Loaded the last checkpoint."
		"empty snapshot":
			return "The round save is empty. Loaded the last checkpoint."
		"snapshot does not unpack":
			return "The round save could not be read. Loaded the last checkpoint."
		"snapshot has the wrong shape", "the snapshot has the wrong shape":
			return "The round save has the wrong format. Loaded the last checkpoint."
	if why == "rules not loaded" or why.begins_with("rules: ") or why.begins_with("rules tables are broken: "):
		return "The battle rules could not be loaded. Loaded the last checkpoint."
	if why.begins_with("snapshot container "):
		return "The round save is damaged. Loaded the last checkpoint."
	return "Could not restore the saved round. Loaded the last checkpoint."
# Issue 1451: the battle scene's round start has settled; write the round's snapshot beside the last checkpoint.
# Issue 4590: once the fight is decided, what is saved is the finished battle and its result, not the round it ended in. It counts
# as one round past the last round start, so it never passes for that round's own save.
# True means accepted. Only a successful completion advances saved_battle.
func save_battle_round(snap: Dictionary) -> bool:
	_collect_rounds()
	if save_failure_open() or RUN == null or B == null or SAVED_RUN == null or jt(B.get("finished")) or not jt(RUN.get("curNode")): return false
	var outcome := BattleAPI.settled_result(str(B["over"]), B) if jt(B.get("over")) else ""
	if outcome != "":
		var packed := Snap.pack({"B": B, "run": RUN})
		if packed.has("error"):
			push_error("campaign: the battle's result could not be saved (%s)" % packed["error"])
			return false
		snap = {"round": int(snap.get("round", 0)) + 1, "fp": BattleAPI.snapshot_fingerprint(), "size": packed["size"], "bytes": packed["bytes"]}
	else:
		_pin_hunter_reinforcements()
		snap = _pin_packed_round(snap)
	if snap.is_empty(): return false
	var round_data := {"campaignRng": rng.rng_s, "node": RUN["curNode"], "t0": _id_text(RUN.get("t0")), "round": snap["round"], "fp": snap["fp"], "size": snap["size"], "data": Marshalls.raw_to_base64(snap["bytes"])}
	if outcome != "": round_data["outcome"] = outcome
	_stamp_save(false)
	if not persist_on:
		flush_async_saves()
		saved_battle = round_data
		last_save_ok = true
		return true
	# R589: the round writer rotates the same file, so it waits on a pending pre-Wave-3 backup like _write_save does.
	if not SaveRename.pending_backup_ready(_pre_wave3_backups, save_path):
		_report_write(false)
		return false
	if _writer == null:
		_writer = RoundWriter.new()
		if _writer.thread.start(_write_rounds.bind(_writer)) != OK:
			_writer = null
			_report_write(false)
			return false
	_round_rev += 1
	_pending_rounds[_round_rev] = round_data
	_writer.enqueue(save_path, save_text(round_data), _round_rev)
	return true
# Issue 1451: Save and quit to title from the battle menu. The newest round save stays on disk (if none was written, the last
# checkpoint is still there, so nothing is lost and nothing is settled); the run is left, not ended.
func leave_battle_saved() -> void:
	flush_async_saves()
	pending_battle = null
	persist_save()
	B = null
	titleScreen()
func _resume_node() -> bool:
	var n = findNode(RUN.get("pos"))
	if n == null: return false
	if jt(n.get("done")):
		# Old saves could land here after the boss prize was paid but before sector exit.
		if n["type"] != "boss": return false
		_advance_sector()
		return true
	if RUN.get("curNode") != n["id"]: return false
	if n.get("queuedEv") is Dictionary and jt(n["queuedEv"].get("evId")):
		if _resume_queued_event(n): return true
	if jt(n.get("queuedPendingStop")):
		_resume_pending_stop()
		return true
	if jt(n.get("hunterCleared")):
		if n["type"] != "event" or not jt(n.get("hunterEvent")):
			_open_stop(n)
			return true
	if n["type"] == "shipyard" and (saved_in_yard or RUN.get("inYard") == n["id"]):   # issue 1556: inYard is the twins' own mark   # issue 1175: a save taken on the map after leaving through the fleet screen opens the map, as the browser game does
		shipyardScreen(n)
		return true
	if _is(n, ["battle", "elite", "boss"]) or hunterNodeIs(n):   # issue 1175: a Hunter meeting at a rest stop resumes as the fight
		_restore_legacy_story_modifier()
		_enter_battle_node(n)
		return true
	if n["type"] in ["drydock", "field"]:
		repairStopScreen(n)
		return true
	if n["type"] == "event" and not RUN["seenEvents"].is_empty():
		var id = n.get("evId", n.get("hunterEvent", RUN["seenEvents"].back()))   # issue 1556: the event drawn on entry
		for e in EVENTS:
			if e["id"] != id: continue
			var ev = _event_for_faction(e)
			if _resume_event_fight(n, ev, true): return true
			show_event(ev)
			return true
		if jt(n.get("hunterCleared")):
			eventScreen(n)
			return true
	return false
func _ship(uid) -> Variant:
	for s in RUN["fleet"]:
		if s["uid"] == uid: return s
	return null
func shipCardActs(acts: Array, s: Dictionary, refit: bool) -> void:
	if jt(s["cap"].get("pending")): A(acts, "promote", s["uid"])
	if s["uid"] != RUN.get("flagUid") or jt(RUN.get("flagFallback")): A(acts, "setFlagship", s["uid"])
	if refit:
		for i in range(int(HULLS[s["tpl"]]["slots"])):
			if i < s["mods"].size() and jt(s["mods"][i]): A(acts, "unequip", s["uid"] + ":" + str(i))
func ACT_setFlagship(uid: String) -> void:
	if RUN == null or not (RUN.get("fleet") is Array): return
	var s = _ship(uid)
	if s == null: return
	if s["uid"] == RUN.get("flagUid"):
		if jt(RUN.get("flagFallback")):
			RUN.erase("flagFallback")
			toast(ship_with_article(s["name"], true) + " remains the flagship.")
			saveRun()
			if page.get("kind") == "shipyard": shipyardScreen(yard_node)
			elif page.get("kind") == "fleet": _fleet_back()
		return
	var b := []
	for sh in RUN["fleet"]: b.append(derive(sh)["maxHp"])
	RUN["flagUid"] = s["uid"]
	RUN.erase("flagFallback")
	for i in range(RUN["fleet"].size()):
		var sh: Dictionary = RUN["fleet"][i]
		adjustHull(sh, b[i], derive(sh)["maxHp"])
	toast(ship_with_article(s["name"], true) + " is now the flagship.")
	saveRun()
	if page.get("kind") == "shipyard": shipyardScreen(yard_node)
	elif page.get("kind") == "fleet": _fleet_back()
func fleetScreen(back) -> void:
	var acts = []
	A(acts, "backShipyard" if back == "shipyard" else "backMap")
	for i in range(RUN["inventory"].size()):
		var m = RUN["inventory"][i]
		for s in RUN["fleet"]:
			if canFitModule(s, m): A(acts, "equip", str(i) + ":" + s["uid"])   # R1 (MOD-3)
	for s in RUN["fleet"]: shipCardActs(acts, s, true)
	show_page("fleet", {"back": back}, acts)
	RUN["_fleetBack"] = back
	saveRun()   # issue 1556: a refit fitted or taken off survives a window close (twin: campaign_run.js fleetScreen)
func _fleet_back() -> void: fleetScreen(RUN.get("_fleetBack"))   # undefined in the JS when the fleet screen was never opened this session
func _push_mod(sh, m) -> void: sh["mods"].append(m)
func _fit_module(ship, module_id) -> bool:
	if not canFitModule(ship, module_id): return false
	changeShip(ship, _push_mod.bind(module_id))
	return true

func _fit_from_hold(index: int, ship) -> bool:
	if ship == null: return false
	return not _apply_preview_op("refit", ship["uid"], index).is_empty()

func ACT_equip(arg: String) -> void:   # R1 (MOD-3, Codex PR #1): only a well-formed index and a fit that can do something
	if RUN == null: return
	var p = arg.split(":")
	if p.size() != 2 or p[0].length() > 15 or not p[0].is_valid_int() or p[0].begins_with("-") or p[0].begins_with("+") or (p[0].length() > 1 and p[0].begins_with("0")): return
	if _fit_from_hold(int(p[0]), _ship(p[1])):
		if page.get("kind") == "shipyard": shipyardScreen(yard_node)
		else: _fleet_back()
func _pop_mod(sh, i, got: Array) -> void:
	if i < sh["mods"].size(): got.append(sh["mods"].pop_at(i))
func ACT_unequip(arg: String) -> void:
	var p = arg.split(":")
	if p.size() != 2 or not p[1].is_valid_int(): return   # issue 1556: only a well-formed uid:index
	var s = _ship(p[0])
	if s == null: return
	var got = []
	changeShip(s, _pop_mod.bind(int(p[1]), got))
	if got.size() > 0 and jt(got[0]): RUN["inventory"].append(got[0])
	_fleet_back()
# Issue 4049 Package 2A: every pending promotion resolves on one batched screen, after a battle (promotionsStep) and anywhere
# else (a captain's Promote button on the shipyard, fleet or map, or captains who ranked up in an event or a crew drill).
func _promotion_ships() -> Array:
	var ships := []
	if RUN == null: return ships
	var dealt := false
	for s in RUN["fleet"]:
		if float(z0(s["cap"].get("pending"))) <= 0: continue
		if _offer_perks(s): dealt = true
		if or_(s["cap"].get("offer"), []).is_empty(): continue
		ships.append(s)
	# Issue 4590: a dealt pair is a roll, so it is saved before it is read. A prize flow saves with its own next step.
	if dealt and RUN.get("reward") == null: saveRun()
	return ships
func _show_promotions(ships: Array) -> void:
	var acts := []
	for s in ships:
		for p in s["cap"]["offer"]: A(acts, "takePerk", s["uid"] + ":" + p)
	show_modal("promotions", {"ships": ships}, acts)
func promoteModal(uid: String, after: Callable) -> void:
	var ships := _promotion_ships()
	if ships.is_empty():
		after.call(); return
	for i in range(ships.size()):   # the captain whose Promote button was pressed comes first
		if ships[i]["uid"] == uid:
			ships.push_front(ships.pop_at(i)); break
	promote_after = after
	_show_promotions(ships)
# After an event result or a repair stop: open the batched promotions when any captain earned a perk, else carry on.
func offerPendingPromotions(after: Callable) -> bool:
	var ships := _promotion_ships()
	if ships.is_empty(): return false
	promote_after = after
	_show_promotions(ships)
	return true
func _captain_perk_pool(ship: Dictionary) -> Array:
	var hull: Dictionary = HULLS[ship["tpl"]]
	var d: Dictionary = derive(ship)
	var ab = hull.get("ab")
	var cooldown: float = TB.ABILITIES.get(ab, {}).get("cd", 0) - z0(d["fx"].get("cdMod"))
	if ab != "launch" and z0(runFx().get("coolant")) > 0: cooldown -= 1
	var pool := CaptainData.perk_pool(CaptainData.offer_ids(PERKS), ship.cap.perks, d, _hull_can_brace(hull), cooldown, ab == "launch" and d.hangar > 0)
	if hasBoon("L_iron"): pool.erase("laststand")
	return pool

func _roll_captain_perk(ship: Dictionary) -> void:
	var pool := _captain_perk_pool(ship)
	if not pool.is_empty(): ship["cap"]["perks"].append(pick(pool))

# issue 3786: an empty pool would leave the promotion modal with no action and no Esc. Like _roll_captain_perk, skip it:
# the captain keeps the rank, the promotion step is dropped and the offer stays empty, so callers move on.
# Returns true when it dealt a new pair.
func _offer_perks(s: Dictionary) -> bool:
	var pool := _captain_perk_pool(s)
	if pool.is_empty():
		s["cap"]["offer"] = []; s["cap"]["pending"] = 0.0
		return false
	var offer: Array = or_(s["cap"].get("offer"), [])
	if not offer.is_empty() and offer.all(func(perk): return pool.has(perk)): return false
	s["cap"]["offer"] = shuffle(pool).slice(0, 2)
	return true
func _take_perk(sh, perk) -> void:
	sh["cap"]["perks"].append(perk); sh["cap"]["pending"] = float(sh["cap"]["pending"]) - 1; sh["cap"]["offer"] = null
	CaptainData.update_trait(sh["cap"], PERKS)
func ACT_takePerk(arg: String) -> void:
	var p = arg.split(":"); var s = _ship(p[0])
	if s == null or p.size() != 2 or not jt(s["cap"].get("pending")) or not or_(s["cap"].get("offer"), []).has(p[1]): return
	changeShip(s, _take_perk.bind(p[1]))
	if RUN.get("reward") != null and RUN["reward"]["stage"] == "promo":
		promotionsStep()
		return
	saveRun()   # issue 4590: the pick is final. Outside the prize flow nothing else saved it before the next stop.
	var left := _promotion_ships()
	if not left.is_empty():
		_show_promotions(left); return
	close_modal()
	if promote_after.is_valid(): promote_after.call()
	else: mapScreen()
func _has_num(arr: Array, x) -> bool:
	for v in arr:
		if (v is int or v is float) and float(v) == float(x): return true
	return false
func shipyardStock(n: Dictionary) -> Dictionary:
	if jt(n.get("stock")):
		# An older save may still have an offer rolled before the hull was gated.
		var stock: Dictionary = n["stock"]
		for key in ["hulls", "cap"]:
			if stock.get(key) is Array:
				stock[key] = HullAvailability.released_roster(stock[key], HULLS)
		return stock
	var hulls = ["warden", "harrow", "penitent"]
	if legacyHullOn("u_carrier"): hulls.append("reliquary")
	if legacyHullOn("u_battleship"): hulls.append("cathedral")
	if legacyHullOn("u_dread"): hulls.append("ascendant")
	var own = []
	for h in hulls:
		var e = equivHull(h, RUN["fac"])
		if not own.has(e): own.append(e)
	# The standard hulls skip the four-point Prism when mapped by command cost.
	if RUN["fac"] == "glasswrights" and not own.has("i_song"): own.append("i_song")
	hulls = own
	# Issue 4564: deal until every core hull is out. A fixed three let each unlock push a core hull out of some yards. An opened
	# hull still misses one yard in four, and no other unlock lowers its odds.
	var core := ["warden", "harrow", "penitent"].map(func(h): return equivHull(h, RUN["fac"])) + (["i_song"] if RUN["fac"] == "glasswrights" else [])
	var dealt := shuffle(hulls.duplicate())
	var last_core := dealt.rfind_custom(func(h): return core.has(h))
	var pickH = ssort(dealt.slice(0, last_core + 1), func(a, b): return float(or_(HULLS[a].get("cp"), 1)) - float(or_(HULLS[b].get("cp"), 1)))
	# Stock the second pod after the normal draw. The purchase still needs free command points.
	if RUN["fac"] == "chorus" and commandCap() >= 10 and not pickH.has("b_brood") \
			and (legacyHullOn("u_carrier") or RUN["fleet"].any(func(ship): return ship["tpl"] == "b_brood")):
		pickH.append("b_brood")
	for h in pickH.duplicate():
		for vid in HULL_VARIANTS.keys():
			if HULL_VARIANTS[vid]["base"] == h and variantOwned(vid): pickH.insert(pickH.find(h) + 1, vid)
	var cap = shuffle(cinderPool()).slice(0, 2) if cinderOpen() else []   # R78 Q9: captured Hegemony and Eclipse hulls from run 3, class unlocks apply
	n["stock"] = {"hulls": pickH, "mods": shuffle(modulePool()).slice(0, refitOffers()), "sold": [], "cap": cap}
	if float(RUN["sector"]) >= 3: n["stock"]["late"] = lateStock(n)
	return n["stock"]
# Issue 4564: Hullbreaker, Chorus and Glasswright yards sell their one carrier for both the Carrier and the Battleship unlock,
# so owning both adds a fourth refit offer. Whichever is bought second, it now brings something.
const YARD_REFITS := 3
func refitOffers() -> int:
	var both: bool = legacyHullOn("u_carrier") and legacyHullOn("u_battleship")
	var same_hull: bool = equivHull("reliquary", RUN["fac"]) == equivHull("cathedral", RUN["fac"])
	return YARD_REFITS + (1 if both and same_hull else 0)
# issue 1178: the Sector 3 market (twin of campaign_run.js lateStock / lateShopOffers / ACT.lateBuy). Picked without the random stream.
func lateStock(n: Dictionary) -> Dictionary:
	var pool := relicPool().filter(func(r): return not TB["LATE_SHOP"]["skip"].has(r))
	pool.sort()
	var k = (int(z0(n.get("col"))) * 7 + int(RUN["stats"]["battles"]) * 3) % pool.size() if pool.size() > 0 else 0
	return {"relics": [pool[k], pool[(k + 1) % pool.size()]] if pool.size() > 1 else pool.duplicate(), "bought": [], "cp": false}
# A later yard may stock a different hull or come after another payday.
func _later_yard() -> bool:
	if not RUN.get("map") is Dictionary: return false
	var frontier := [yard_node.get("id")]
	var seen := {}
	while not frontier.is_empty():
		var id = frontier.pop_back()
		if seen.has(id): continue
		seen[id] = true
		for edge in RUN["map"].get("edges", []):
			if edge[0] != id: continue
			var stop = findNode(edge[1])
			if stop == null or jt(stop.get("done")): continue
			if stop["type"] == "shipyard": return true
			if stop["type"] != "boss": frontier.append(stop["id"])
	return false

func _late_cp_warning(cost: float) -> String:
	if _later_yard(): return ""
	# Can the player fill the expanded cap with this stock and the money
	# left after paying? Ordinary hulls can be bought more than once.
	var room := int(commandCap() - fleetCP()) + 1
	var funds := hullFunds() - cost
	var stock: Dictionary = yard_node["stock"]
	var choices := []
	for id in stock.get("hulls", []) + or_(stock.get("cap"), []):
		var offer := PreviewOp.plan(self, "buyHull", id, -1)
		if offer.reason not in ["", "Not enough command points."]: continue
		choices.append([HULLS[id].cp, offer.price, jt(HULLS[id].get("unique")) and not offer.captured, offer.full_price])
	for id in or_(RUN.get("cores"), []):
		if HULLS.has(id): choices.append([HULLS[id].cp, coreCost(id), true, coreCost(id)])
	var cheapest := {0: 0.0}
	var full := {0: 0.0}   # The next hull alone gets the discount. It can be any one of the hulls in the plan.
	for choice in choices:
		var cp := int(choice[0])
		var slots := range(cp, room + 1)
		if choice[2]: slots.reverse()   # each unique hull or core only once
		for i in slots:
			var use_now: float = full.get(i - cp, INF) + choice[1]
			cheapest[i] = minf(cheapest.get(i, INF), minf(use_now, cheapest.get(i - cp, INF) + choice[3]))
			full[i] = minf(full.get(i, INF), full.get(i - cp, INF) + choice[3])
	if room > 0 and cheapest.get(room, INF) <= funds: return ""
	return "Last Shipyard. You can't use +1 CP with this fleet and budget. Press again to buy anyway."

func lateShopOffers() -> Array:
	if yard_node == null or not yard_node.get("stock") is Dictionary or not yard_node["stock"].get("late") is Dictionary: return []
	var st = yard_node["stock"]["late"]; var pm = priceMult(); var L = TB["LATE_SHOP"]
	var rc = jsround(float(L["relic"]) * pm); var cc = jsround(float(L["cp"]) * pm); var out = []
	for r in st["relics"]:
		if L["skip"].has(r) and not st["bought"].has(r): continue   # issue 1290: an older save's yard stock never sells a skipped relic
		out.append({"id": "relic:" + str(r), "kind": "relic", "r": r, "cost": rc, "value": 2, "ok": not st["bought"].has(r) and not RUN["relics"].has(r) and shopCan(rc), "done": st["bought"].has(r)})
	var lc = float(z0(RUN.get("lateCp")))
	var ok: bool = not jt(st["cp"]) and lc < float(L["cpMax"]) and shopCan(cc)
	out.append({"id": "cp", "kind": "cp", "cost": cc, "value": 1, "ok": ok, "done": jt(st["cp"]),
		"full": lc >= float(L["cpMax"]), "warning": _late_cp_warning(cc) if ok else ""})
	return out
func ACT_lateBuy(id: String) -> void:
	var o = null
	for x in lateShopOffers():
		if x["id"] == id: o = x
	if o == null or not o["ok"]: return
	if id == "cp" and not o["warning"].is_empty() and not page.erase("confirmLateCp"):
		page["confirmLateCp"] = true
		toast(o["warning"])
		changed.emit()   # The yard consumes the old buttons on every press, even before payment.
		return
	var st = yard_node["stock"]["late"]; shopPay(o["cost"])
	if o["kind"] == "relic":
		st["bought"].append(o["r"]); changeFleet(func(): addRelic(o["r"]))
		toast(relicName(o["r"]) + " is yours. " + relicDesc(o["r"]))
	else:
		st["cp"] = true; RUN["lateCp"] = float(z0(RUN.get("lateCp"))) + 1; RUN["cpCap"] = (float(RUN["cpCap"]) if _finite_cap(RUN) else float(runDefaults()["cpCap"])) + 1.0
		toast("Command grows: " + numstr(commandCap()) + " command points.")
	tel("shop", {"k": "late", "id": id, "cost": o["cost"]}); shipyardScreen(yard_node)
# issue 1178: Eclipse core recovery (twin of campaign_run.js coreCost / ACT.restoreCore)
func coreCost(tpl) -> float: return jsround(shipValue(tpl) * float(TB["LATE_SHOP"]["core"]) * priceMult())
# issue 1384: after a battle a regrown ship loses its sell-for-0 mark but keeps the cap; a ship regrown in a save from before
# issue 1384 has no corePaid, so it takes today's regrow price as its cap before the mark is cleared (campaign_run.js settleRegrown)
func settleRegrown() -> void:
	for sh in RUN["fleet"]:
		if sh.get("regrown") and sh.get("corePaid") == null: sh["corePaid"] = coreCost(sh["tpl"])
		sh.erase("regrown")
func ACT_restoreCore(a: String) -> void:
	var cs = or_(RUN.get("cores"), []); var i = int(a)
	if i < 0 or i >= cs.size() or not HULLS.has(cs[i]): return
	var tpl = cs[i]; var c = coreCost(tpl)
	if float(RUN["credits"]) < c or fleetCP() + float(or_(HULLS[tpl].get("cp"), 1)) > commandCap(): return
	RUN["credits"] = float(RUN["credits"]) - c; cs.remove_at(i); var s = newShip(tpl); s["regrown"] = true; s["corePaid"] = c; RUN["fleet"].append(s)
	tel("shop", {"k": "core", "id": tpl, "cost": c}); toast(ship_with_article(s["name"], true) + " wakes from its mind-stamp."); shipyardScreen(yard_node)
func shipyardScreen(n) -> void:
	yard_node = n
	var st = shipyardStock(n); var pm = priceMult(); var cp = fleetCP()
	var acts = []
	A(acts, "yardFleet"); A(acts, "leaveYard")
	A(acts, "repairAll", "", preview_op("repairAll")[0]["disabled_reason"].is_empty())
	var cores = or_(RUN.get("cores"), [])
	for i in range(cores.size()):
		A(acts, "restoreCore", i, float(RUN["credits"]) >= coreCost(cores[i]) and cp + float(or_(HULLS[cores[i]].get("cp"), 1)) <= commandCap())
	for o in lateShopOffers():
		if not jt(o["done"]) and not jt(o.get("full")): A(acts, "lateBuy", o["id"], o["ok"])
	for s in RUN["fleet"]:
		shipCardActs(acts, s, false)
		A(acts, "repair", s["uid"], preview_op("repair", s["uid"])[0]["disabled_reason"].is_empty())
		A(acts, "upgradeMk", s["uid"], preview_op("upgradeMk", s["uid"])[0]["disabled_reason"].is_empty())
		A(acts, "sellShip", s["uid"], RUN["fleet"].size() > 1)
	for h in st["hulls"]:
		A(acts, "buyHull", h, preview_op("buyHull", h)[0]["disabled_reason"].is_empty())
	for h in (st["cap"] if st.get("cap") is Array else []):
		A(acts, "buyHull", h, preview_op("buyHull", h)[0]["disabled_reason"].is_empty())
	for i in range(st["mods"].size()):
		if not _has_num(st["sold"], i):
			var mod_ok: bool = preview_op("buyMod", "", i)[0]["disabled_reason"].is_empty()
			A(acts, "buyMod", i, mod_ok)
			var mod_id: String = str(st["mods"][i])
			for s in RUN["fleet"]:
				if canFitModule(s, mod_id):
					A(acts, "buyFitMod", "%d:%s" % [i, str(s["uid"])], mod_ok)
	show_page("shipyard", {"node": n, "pm": pm}, acts)
	if n.get("id") != null: RUN["inYard"] = n["id"]
	else: RUN.erase("inYard")
	saveRun()   # issue 1556: every stock roll, buy, sale, repair and refit is on disk at once (twin: campaign_run.js)
	if RUN.has("boughtRefit"): _bought_refit_card()
# a class as players see it (data.js clsName, lore round 8 row 4.0): cls stays the lookup key
func clsName(c) -> String: return str(TB.get("CLS_NAME", {}).get(str(c), str(c)))
func ACT_buyHull(h: String) -> void:
	var p := _apply_preview_op("buyHull", h)
	if p.is_empty(): return
	var promoted_flag := false
	var cur_flag = flagshipOf()
	if cur_flag == null:
		changeFleet(func(): ensureFlagship())
		promoted_flag = RUN.get("flagUid") == p["ship"]["uid"]
	elif _outranks_fallback_flag(h, cur_flag):
		changeFleet(func():
			RUN["flagUid"] = p["ship"]["uid"]
			RUN.erase("flagFallback")
		)
		promoted_flag = true
	tel("shop", {"k": "hull", "id": h, "cost": p["price"]})
	toast(ship_with_article(p["ship"]["name"], true) + (" joins the fleet and takes the flag." if promoted_flag else " joins the fleet."))
	shipyardScreen(yard_node)
func ACT_buyMod(a: String, show_fit := false) -> void:
	if yard_node == null or not str(a).is_valid_int(): return
	if show_fit and (page.get("kind") != "shipyard" or modal_d != null): return
	var p := _apply_preview_op("buyMod", "", int(a))
	if p.is_empty(): return
	var m: String = p["key"]
	tel("shop", {"k": "mod", "id": m, "cost": p["price"]})
	if show_fit:
		RUN["boughtRefit"] = {"yard": yard_node.get("id"), "module": m, "index": RUN["inventory"].size() - 1}
		saveRun()
		_bought_refit_card()
	else:
		toast(modName(m) + " is in the hold. Fit it from Refits.")
		shipyardScreen(yard_node)
func ACT_buyFitMod(a: String) -> void:
	if yard_node == null or page.get("kind") != "shipyard" or modal_d != null: return
	var parts := a.split(":", true, 1)
	if parts.size() != 2 or not parts[0].is_valid_int() or parts[1] == "": return
	var idx := int(parts[0])
	var ship = _ship(parts[1])
	var st = yard_node.get("stock")
	if ship == null or not (st is Dictionary) or idx < 0 or idx >= st.get("mods", []).size(): return
	var mod_id := str(st["mods"][idx])
	if not canFitModule(ship, mod_id): return
	var p := _apply_preview_op("buyMod", "", idx)
	if p.is_empty(): return
	var m: String = p["key"]
	tel("shop", {"k": "mod", "id": m, "cost": p["price"]})
	var hold_i: int = RUN["inventory"].size() - 1
	if hold_i >= 0 and RUN["inventory"][hold_i] == m and _fit_from_hold(hold_i, ship):
		_refit_fitted_notice(m, ship)
	else:
		toast(modName(m) + " is in the hold. Fit it from Refits.")
	shipyardScreen(yard_node)

func _bought_refit_card() -> void:
	var receipt = RUN.get("boughtRefit")
	if not (receipt is Dictionary) or receipt.get("yard") != yard_node.get("id"): return
	var index = receipt.get("index")
	if not (index is float or index is int) or index < 0 or index >= RUN["inventory"].size(): return
	var module_id = RUN["inventory"][int(index)]
	if module_id != receipt.get("module") or not MODULES.has(module_id): return
	var acts = []
	A(acts, "keepBoughtRefit")
	show_modal("bought_refit", {"module": module_id, "index": int(index)}, acts)

func ACT_finishBoughtRefit(uid := "") -> void:
	if modal_d == null or modal_d["kind"] != "bought_refit" or not RUN.has("boughtRefit"): return
	var offer = modal_d["data"]
	if uid != "":
		var ship = _ship(uid)
		var index: int = offer["index"]
		if index >= RUN["inventory"].size() or RUN["inventory"][index] != offer["module"]: return
		if not _fit_from_hold(index, ship): return
		_refit_fitted_notice(offer["module"], ship)
	else:
		toast(modName(offer["module"]) + " stowed in the hold.")
	RUN.erase("boughtRefit")
	shipyardScreen(yard_node)
# Issue 2029 item 7: a yard repair buys as many hull points as the purse allows, at the price of a full repair per point
# (priceMult / 2 each, the whole bill rounded up as ever). repairPoints is how many of the `miss` missing points `funds` pays
# for; repairBill is what those points cost. A purse that covers everything pays exactly the old bill; one that cannot buy a
# single point gets 0 (the button stays off). repairAll stays all or nothing.
func repairBill(points: float, pm: float) -> float: return ceil(points / 2.0 * pm)
func repairPoints(miss: float, pm: float, funds: float) -> float:
	if miss <= 0.0: return 0.0
	if repairBill(miss, pm) <= funds: return miss
	var pts = floor(funds * 2.0 / maxf(pm, 0.0001) + 0.000001)
	while pts > 0.0 and repairBill(pts, pm) > funds: pts -= 1.0
	return clampf(pts, 0.0, miss)
func preview_op(action: String, key := "", slot := -1) -> Array:
	return PreviewOp.plan(self, action, key, slot)["rows"]

# An incoming hull starts at full derived hull. A recovered captain's perks apply before that derivation.
func incoming_ship(tpl: String, captured := false, nth := 0) -> Dictionary:
	var cap := CaptainData.make("", factionOfTpl(tpl), "")
	var reserve_present: bool = B == null and RUN != null and RUN.get("reserve") is Array and nth >= 0 and nth < RUN["reserve"].size()
	if reserve_present: cap = RUN["reserve"][nth]["cap"].duplicate(true)
	var ship := {"uid": "", "tpl": tpl, "mk": 1, "mods": [], "cap": cap, "hp": 0}
	if captured: ship["ripped"] = true
	ship["hp"] = derive(ship)["maxHp"]
	return ship

func _apply_preview_op(action: String, key := "", slot := -1) -> Dictionary:
	var p := PreviewOp.plan(self, action, key, slot)
	if not p["reason"].is_empty(): return {}
	var purse: String = p["purse"]
	if purse in ["bio", "credits"]: RUN[purse] = float(z0(RUN.get(purse))) - p["price"]
	if action == "buyHull":
		var ship: Dictionary = p["ship"]
		ship["purchasePaid"] = p["price"]
		var fac := factionOfTpl(key)
		ship["uid"] = new_id()
		ship["name"] = shipName(fac)
		var fresh := newCaptain(false, fac, ship["uid"]) # Keep the same seeded name draw even if the reserve takes command.
		if ship["cap"]["full_name"].is_empty():
			ship["cap"] = fresh
		else:
			var recovered: Dictionary = RUN["reserve"].pop_front()
			toast(str(recovered["cap"]["full_name"]) + " recovers and takes command of " + ship_with_article(ship["name"]) + ".")
		RUN["fleet"].append(ship)
		if hullDiscount() > 0.0: RUN.erase("sunwardNames")
	elif action == "buyMod":
		yard_node["stock"]["sold"].append(slot)
		RUN["inventory"].append(p["key"])
	else:
		for entry in p["entries"]:
			var live: Dictionary = entry["before"]; var after: Dictionary = entry["after"]
			live["hp"] = after["hp"]
			if live.has("yard_sections") and not after.has("yard_sections"): live.erase("yard_sections")
			if action == "refit" or action == "upgradeMk":
				live["mk"] = after["mk"]; live["mods"] = after["mods"]
				if after.has("hpOwed"): live["hpOwed"] = after["hpOwed"]
				else: live.erase("hpOwed")
				live.erase("flagOwed")   # the plan folds an older record into hpOwed
		if action == "refit": RUN["inventory"].remove_at(slot)
	return p

func ACT_repair(uid: String) -> void:
	if not _apply_preview_op("repair", uid).is_empty(): shipyardScreen(yard_node)
func ACT_repairAll() -> void:
	if not _apply_preview_op("repairAll").is_empty(): shipyardScreen(yard_node)
func _mk_up3(sh) -> void:
	if float(sh["mk"]) < 3: sh["mk"] = float(sh["mk"]) + 1
func mk_traits(ship: Dictionary) -> Array: return Derive.mk_traits(ship, HULLS, FACTIONS, TB)
func ACT_upgradeMk(uid: String) -> void:
	var p := _apply_preview_op("upgradeMk", uid)
	if p.is_empty(): return
	var s: Dictionary = p["ship"]
	tel("shop", {"k": "mk", "id": s["tpl"], "cost": p["price"]})
	var won := mk_traits(s)
	toast(str(s["name"]) + " refitted to Mk " + roman(s["mk"]) + ("." if won.is_empty() else ": " + str(won.back()["n"]) + ".")); shipyardScreen(yard_node)
func ACT_sellShip(uid: String) -> void:
	if RUN["fleet"].size() <= 1: return
	var s = _ship(uid)
	var acts = []; A(acts, "sellConfirm", uid); A(acts, "closeModal")
	show_modal("sell", {"ship": s, "value": sellValue(s), "word": hullWord()}, acts)
func ACT_sellConfirm(uid: String) -> void:
	var i = -1
	for k in range(RUN["fleet"].size()):
		if RUN["fleet"][k]["uid"] == uid:
			i = k; break
	if i < 0: return
	var s = RUN["fleet"][i]
	RUN["inventory"].append_array(s["mods"]); hullPay(-sellValue(s)); RUN["fleet"].remove_at(i)
	changeFleet(func(): ensureFlagship(true))   # issue 1384: selling the flagship hands the Aspect on at once (campaign_run.js sellConfirm)
	close_modal(); shipyardScreen(yard_node)
# At full hull, plating replaces service and the stipend pays without a repair.
const REPAIR_STOP_RATE := 0.6
const REPAIR_STOP_STIPEND := 35
const REPAIR_DRILL_XP := 20
const REPAIR_OVERFEED := 0.15
const OVERFEED_CAP := 0.35
func _repair_stop_options(_kind := "drydock") -> Array:
	var rate := REPAIR_STOP_RATE * repairMult()
	var options := []
	for cut in [false, true]:
		var r: float = rate / 2 if cut else rate
		var hp := 0.0
		var gains := []
		for s in RUN["fleet"]:
			var mx := float(derive(s)["maxHp"])
			var miss := maxf(0, mx - float(s["hp"]))
			var gain := minf(miss, ceilf(miss * r))
			gains.append(gain)
			hp += gain
		options.append({"order": "stipend" if cut else "service", "rate": numstr(jsround(r * 10000) / 100.0) + "%", "hp": hp, "gains": gains, "credits": REPAIR_STOP_STIPEND if cut else 0})
	if options[0]["hp"] <= 0.0:
		var pending: Dictionary = or_(RUN.get("storyNext"), {})
		var before := float(pending.get("overfeed", 0))
		var total := minf(OVERFEED_CAP, before + REPAIR_OVERFEED)
		options[0] = {"order": "overfeed", "overfeed": total - before, "total": total, "hp": 0.0, "credits": 0}
	options.append({"order": "drill", "hp": 0.0, "credits": 0, "xp": REPAIR_DRILL_XP})
	return options

func repairStopScreen(_n: Dictionary) -> void:
	mapScreen()
	saveRun()
	var opts := _repair_stop_options()
	var acts := []
	for opt in opts: A(acts, "repairStop", opt["order"], opt.get("overfeed", 1.0) > 0.0)
	show_modal("repair_stop", {"kind": "drydock", "options": opts, "full": opts[0]["order"] == "overfeed"}, acts)

func ACT_repairStop(choice: String) -> void:
	if modal_d == null or modal_d["kind"] != "repair_stop": return
	var n = findNode(RUN.get("curNode"))
	if n == null or jt(n.get("done")) or not (n["type"] in ["drydock", "field"]): return
	var opts := _repair_stop_options()
	var index := opts.find_custom(func(o): return o["order"] == choice)
	if index < 0: return
	var opt: Dictionary = opts[index]
	var result := ""
	if choice == "drill":
		for s in RUN["fleet"]: addXp(s, opt["xp"])
		result = ("Synapse drill: every bio-mind" if _is_chorus() else "Crew drill: every captain") + " gains " + numstr(opt["xp"]) + " experience"
		tel("crew_drill", {})
	elif choice == "overfeed":
		if opt["overfeed"] <= 0.0: return
		var pending: Dictionary = or_(RUN.get("storyNext"), {})
		pending["overfeed"] = opt["total"]
		RUN["storyNext"] = pending
		result = "+" + numstr(jsround(opt["total"] * 100)) + ("% temporary carapace" if _is_chorus() else "% temporary hull") + " for the next battle"
	else:
		for i in range(RUN["fleet"].size()):
			var s = RUN["fleet"][i]
			s["hp"] = float(s["hp"]) + opt["gains"][i]
		_add_currency(float(opt["credits"]))
		if opt["hp"] > 0.0:
			result = "+" + numstr(opt["hp"]) + (" carapace across the bio-fleet" if _is_chorus() else " hull across the fleet")
		if opt["credits"] > 0: result += (" and " if not result.is_empty() else "") + "+" + numstr(opt["credits"]) + " " + hullWord()
	completeNode(); mapScreen()
	toast(result + ".")
	offerPendingPromotions(mapScreen)   # a drill that ranks captains up opens their promotions on one screen
func _ev_fits(e) -> bool: return not jt(e.get("queuedOnly")) and not (jt(e.get("not")) and e["not"].has(RUN["fac"])) and e["id"] != EVENT_FALLBACK
func _event_by_id(ev_id: String) -> Variant:
	for e in EVENTS:
		if e is Dictionary and e.get("id") == ev_id: return e
	return null
# Issue 1652: RUN.eventQueue scheduler for multi-step event chains ({evId, afterStops, state?}).
func _queue_event(spec: Dictionary) -> void:
	if RUN == null or not (spec is Dictionary): return
	var ev_id := str(spec.get("evId", ""))
	if ev_id == "" or _event_by_id(ev_id) == null: return
	RUN["eventQueue"] = or_(RUN.get("eventQueue"), [])
	RUN["seenEvents"] = or_(RUN.get("seenEvents"), [])
	if RUN["seenEvents"].has(ev_id): return
	for existing in RUN["eventQueue"]:
		if existing is Dictionary and existing.get("evId") == ev_id: return
	var entry := {"evId": ev_id, "afterStops": maxi(1, int(or_(spec.get("afterStops"), 1)))}
	if RUN.get("curNode") != null:
		entry["lastNode"] = "%d:%s" % [int(or_(RUN.get("sector"), 1)), str(RUN["curNode"])]
	if spec.get("state") is Dictionary and not (spec["state"] as Dictionary).is_empty():
		entry["state"] = (spec["state"] as Dictionary).duplicate(true)
	RUN["eventQueue"].append(entry)
func _tick_event_queue(node_key: String) -> void:
	if RUN == null: return
	var q = RUN.get("eventQueue")
	if not (q is Array) or q.is_empty(): return
	for entry in q:
		if not (entry is Dictionary): continue
		if str(entry.get("lastNode", "")) == node_key: continue
		entry["afterStops"] = maxi(0, int(z0(entry.get("afterStops"))) - 1)
		entry["lastNode"] = node_key
func _pop_due_queued_event() -> Dictionary:
	if RUN == null: return {}
	var q = RUN.get("eventQueue")
	if not (q is Array) or q.is_empty(): return {}
	RUN["seenEvents"] = or_(RUN.get("seenEvents"), [])
	for i in range(q.size()):
		var entry = q[i]
		if not (entry is Dictionary): continue
		if int(z0(entry.get("afterStops"))) > 0: continue
		var ev_id := str(entry.get("evId", ""))
		var ev = _event_by_id(ev_id)
		if ev == null or (not jt(entry.get("retry")) and RUN["seenEvents"].has(ev_id)):
			q.remove_at(i); return _pop_due_queued_event()
		if jt(ev.get("not")) and ev["not"].has(RUN["fac"]):
			q.remove_at(i); return _pop_due_queued_event()
		q.remove_at(i)
		var out := {"ev": ev, "state": (entry.get("state") as Dictionary).duplicate(true) if entry.get("state") is Dictionary else {}}
		if entry.get("evFight") != null: out["evFight"] = entry["evFight"]
		if entry.get("seed") is int or entry.get("seed") is float: out["seed"] = float(entry["seed"])
		return out
	return {}
func _cur_event_state() -> Dictionary:
	if RUN == null or RUN.get("curNode") == null: return {}
	var n = findNode(RUN["curNode"])
	if n is Dictionary:
		if n.get("queuedEv") is Dictionary and n["queuedEv"].get("state") is Dictionary:
			return n["queuedEv"]["state"]
		if n.get("evState") is Dictionary:
			return n["evState"]
	return {}
func _outcome_cost(r, preview_state = null) -> float:
	if not (r is Dictionary): return 0.0
	var base := float(z0(r.get("cost")))
	var ci = r.get("costIf")
	if ci is Dictionary and ci.has("cost"):
		var matched := false
		if preview_state == null and jt(ci.get("flag")):
			var ks = [ci["k"]] if jt(ci.get("k")) else null
			matched = flagIs(ci["flag"], ks)
		if not matched:
			var st: Dictionary = preview_state if preview_state is Dictionary else _cur_event_state()
			if jt(ci.get("k")) and st.get("tier") == ci["k"]: matched = true
		if matched: return float(ci["cost"])
	return base
func factorRepayment(state: Dictionary) -> float:
	var ev := _event_for_faction(_event_by_id("chain_factor_2"))
	for o in ev["o"]:
		if o["k"] == "pay": return _outcome_cost(o["r"], state)
	return 0.0
func eventOptCost(o) -> float:
	if not (o is Dictionary): return 0.0
	return _outcome_cost(o.get("r"))
func eventFightWeakened(r) -> bool:
	if not (r is Dictionary): return false
	var st := _cur_event_state()
	if st.has("silenced"): return bool(st["silenced"])
	var wi = r.get("weakenIf")
	if wi is Dictionary and jt(wi.get("flag")):
		var ks = [wi["k"]] if jt(wi.get("k")) else null
		return flagIs(wi["flag"], ks)
	return false
# B4: blue options. needMet says whether the fleet meets a requirement; needText says it in plain words (shown on the option either way)
func needMet(nd) -> bool:
	if not jt(nd): return true
	var kit = fleetKit()
	if jt(nd.get("fac")):
		if nd["fac"] is Array:
			if not nd["fac"].has(RUN["fac"]): return false
		elif nd["fac"] != RUN["fac"]: return false
	if jt(nd.get("kind")) and not jt(kit.get(nd["kind"])): return false
	if jt(nd.get("carrier")) and not jt(kit.get("carrier")): return false
	if jt(nd.get("shields")) and not jt(kit.get("shields")): return false
	if jt(nd.get("relic")):
		if (nd["relic"] is float or nd["relic"] is int) and float(nd["relic"]) == 1.0:
			if RUN["relics"].size() == 0: return false
		elif not RUN["relics"].has(nd["relic"]): return false
	if jt(nd.get("mod")) and RUN["inventory"].size() == 0: return false
	if jt(nd.get("cred")) and hullFunds() < float(nd["cred"]): return false
	if jt(nd.get("vet")) and not RUN["fleet"].any(func(s): return float(z0(s["cap"].get("rank"))) >= float(nd["vet"])): return false
	if jt(nd.get("flag")) and not flagIs(nd["flag"], nd.get("flagK")): return false
	if jt(nd.get("lock")): return false   # issue 1990: a beat 3 choice an earlier story choice closed
	if jt(nd.get("intel")):
		var hunter0 = hunterActive(); var rv = hunter0["revealed"] if (hunter0 is Dictionary and hunter0.get("revealed") is Array) else []
		if rv.size() < float(nd["intel"]): return false
	return true
func needText(nd) -> String:
	if not jt(nd): return ""
	if nd.get("say") is String and nd["say"] != "": return "Needs " + nd["say"]   # issue 1990: a beat 3 choice names the earlier choice it needs
	var p = []
	if jt(nd.get("fac")):
		var fs = nd["fac"] if nd["fac"] is Array else [nd["fac"]]; var nm = []
		for f in fs: nm.append(FACTIONS[f]["n"] if FACTIONS.has(f) else str(f))
		p.append(" or ".join(PackedStringArray(nm)))
	if jt(nd.get("kind")): p.append(str(or_(KIND_WORD.get(nd["kind"]), nd["kind"])) + " in the fleet")
	if jt(nd.get("carrier")): p.append("a carrier")
	if jt(nd.get("shields")): p.append("a shielded ship")
	if jt(nd.get("relic")): p.append("a piece of salvage" if ((nd["relic"] is float or nd["relic"] is int) and float(nd["relic"]) == 1.0) else relicName(nd["relic"]))
	if jt(nd.get("mod")): p.append("a refit in the hold")
	if jt(nd.get("cred")): p.append(numstr(nd["cred"]) + " " + hullWord())
	if jt(nd.get("vet")):
		p.append("a " + rankName({"fac": RUN["fac"], "rank": nd["vet"]}) + " or better")
	if jt(nd.get("flag")): p.append("an earlier choice")
	if jt(nd.get("intel")): p.append(numstr(nd["intel"]) + " Hunter weakness" + ("es" if float(nd["intel"]) > 1 else "") + " known")
	return "Needs " + ", ".join(PackedStringArray(p))
var _last_queued_state: Dictionary = {}
var _last_queued_fight = null
var _last_queued_seed = null
# the next event at an event node: due queued follow-ups first (issue 1652), else a base event never seen this run (B4) and not barred for your faction; a quiet stretch once all are seen
func nextEvent() -> Dictionary:
	RUN["seenEvents"] = or_(RUN.get("seenEvents"), [])
	_last_queued_state = {}
	_last_queued_fight = null
	_last_queued_seed = null
	var due := _pop_due_queued_event()
	if not due.is_empty():
		var qev: Dictionary = due["ev"]
		_last_queued_state = due.get("state", {})
		_last_queued_fight = due.get("evFight")
		_last_queued_seed = due.get("seed")
		if not RUN["seenEvents"].has(qev["id"]): RUN["seenEvents"].append(qev["id"])
		return qev
	var pool = EVENTS.filter(func(e): return _ev_fits(e) and not RUN["seenEvents"].has(e["id"]))
	var ev = null
	if not pool.is_empty(): ev = pick(pool)
	# Keep the original draw for every other card. Collection needs two stops,
	# then winning the blockade needs one more, including the boss stop.
	if ev != null and ev["id"] == "chain_factor_1" and RUN["sector"] == 3 and RUN.get("curNode") != null:
		var node = findNode(RUN["curNode"])
		if node != null and RUN["map"]["cols"].size() - 1 - int(node["col"]) < 3:
			pool.erase(ev)
			ev = pick(pool) if not pool.is_empty() else null
	if ev == null:
		for e in EVENTS:
			if e["id"] == EVENT_FALLBACK:
				ev = e; break
	RUN["seenEvents"].append(ev["id"]); return ev
func eventOptOk(o) -> bool:
	if o.get("r") is Dictionary and jt(o["r"].get("wingPerk")) and wingPerkTarget() == null: return false
	var cost := eventOptCost(o)
	return (cost <= 0.0 or hullFunds() >= cost) and not intelPurchaseBlocked(o.get("r")) and needMet(o.get("need"))
const INTEL_EXHAUSTED := "You already know all of this commander's weaknesses."
func intelPurchaseBlocked(r) -> bool:
	# Only the broker's cost + intel trade has no other reward.
	return r is Dictionary and jt(r.get("hunterIntel")) and r.has("cost") and r.size() == 2 and hunterUnrevealed() == null
func _event_for_faction(ev: Dictionary) -> Dictionary:
	var out = ev.duplicate(false)
	if jt(ev.get("v")) and jt(ev["v"].get(RUN["fac"])): out.merge(ev["v"][RUN["fac"]], true)
	if _is_chorus() and flagIs("ch_hunger", null) and out.has("hunger_b"): out["b"] = out["hunger_b"]
	return out
# Keep original indices for action dispatch, including choices after a hidden option.
func eventChoiceIndices(ev: Dictionary) -> Array:
	var indices := []
	var rewritten: bool = _is_chorus() and ev.get("v", {}).get("chorus", {}).has("o")
	for i in range(ev["o"].size()):
		var fac = ev["o"][i].get("need", {}).get("fac")
		if rewritten and jt(fac) and not needMet({"fac": fac}): continue
		indices.append(i)
	return indices

func eventScreen(n) -> void:
	# issue 1556: the event drawn on entry stays on the node and on disk, so a reload shows the same event (twin: campaign_run.js)
	var event = null
	var want = (n.get("evId") if jt(n.get("evId")) else n.get("hunterEvent")) if n != null else null
	if jt(want):
		for e in EVENTS:
			if e["id"] == want: event = e; break
	if event == null:
		event = nextEvent()
		if n != null:
			n["evId"] = event["id"]
			if not _last_queued_state.is_empty(): n["evState"] = _last_queued_state.duplicate(true)
			if _last_queued_fight != null: n["evFight"] = _last_queued_fight
			if _last_queued_seed != null: n["evSeed"] = float(_last_queued_seed)
	if n != null and jt(n.get("hunterCleared")): n["hunterEvent"] = event["id"]
	if n != null: saveRun()
	var ev := _event_for_faction(event)
	if n != null and (jt(n.get("hunterCleared")) or n.get("evFight") != null):
		if _resume_event_fight(n, ev, false): return
	show_event(ev)
# A retry can move to a sibling stop. Both entry and Continue use the original fight and seed.
func _resume_event_fight(n: Dictionary, ev: Dictionary, continuing: bool) -> bool:
	var choice = n["evFight"] if n.get("evFight") != null else RUN["flags"].get(ev["id"])
	for i in range(ev["o"].size()):
		var o = ev["o"][i]; var r = o.get("r")
		if choice == or_(o.get("k"), str(i)) and r is Dictionary and jt(r.get("fight")):
			if continuing: _restore_legacy_story_modifier()
			var cfg := _event_battle_cfg(n, r)
			if n.get("evSeed") != null: cfg["seed"] = float(n["evSeed"])
			battleScreen(cfg)
			return true
	return false
func show_event(ev: Dictionary) -> void:
	cur_event = ev
	mapScreen()
	var acts = []
	for i in range(cur_event["o"].size()):
		A(acts, "eventChoice", i, eventOptOk(cur_event["o"][i]))
	show_modal("event", {"ev": cur_event}, acts)
# issue 1449: a relic trade never takes salvage silently. With one piece the choice names it; with two or more the player picks first.
func relicTradeNote(o) -> String:
	var r = o.get("r") if o is Dictionary else null
	if not (r is Dictionary) or not jt(r.get("payRelic")) or RUN["relics"].is_empty(): return ""
	return (" You give up " + relicName(RUN["relics"][0]) + ".") if RUN["relics"].size() == 1 else " You choose which piece."
func relic_pick_modal(i: int) -> void:
	var acts = []
	for j in range(RUN["relics"].size()): A(acts, "eventChoice", str(i) + ":" + str(j))
	A(acts, "eventBack")
	show_modal("relic_pick", {"ev": cur_event, "i": i, "relics": RUN["relics"].duplicate()}, acts)
func ACT_eventBack() -> void:
	if cur_event is Dictionary and not cur_event.is_empty(): show_event(cur_event)
# B4: every event choice writes a flag later systems read (faction verbs, the Hunter): RUN.flags[event id] = the option's key, plus any counters
# R1 (EVT-1): a flag gate can name the choices that open it (flagK), not only that the event happened
func flagIs(id, ks) -> bool:
	var v = RUN["flags"].get(id) if RUN != null and RUN.get("flags") is Dictionary else null
	return v != null and (not jt(ks) or ks.has(v))
func eventFlags(ev, o, i: int) -> void:
	if not (RUN.get("flags") is Dictionary): RUN["flags"] = {}
	RUN["flags"][ev["id"]] = o["k"] if jt(o.get("k")) else str(i)
	var fl = o.get("fl") if o.get("fl") is Dictionary else {}
	for k in fl.keys(): RUN["flags"][k] = float(z0(RUN["flags"].get(k))) + float(fl[k])
# ---------- B4 the Hunter (campaign rules; the battle rules apply his weaknesses and adaptations in the fight) ----------
# R42 (Oct 26): a fresh identity every run from the faction's own pools (never a CAPTAINS or ADMIRALS name), a personality, two strength
# traits, a portrait id (hunter_<faction>_1..6) with scar overlays, and faction behaviour (HUNTER_FAC[fac].beh) on the map and in battle.
# #120: the section 1 draw: H1 uniform over the five non-player factions; H2 uniform over the four that are not H1;
# H3 uniform over the four that are not H2 (so H3 may be H1 again). Drawn once at run start from the run RNG.
func drawHunterAssign() -> Array:
	var pool = RUN["foes"].duplicate() if (RUN.get("foes") is Array and RUN["foes"].size() >= 3) else RUN_FACTIONS.filter(func(f): return f != RUN["fac"])
	var a = [pick(pool)]
	a.append(pick(pool.filter(func(f): return f != a[0])))
	a.append(pick(pool.filter(func(f): return f != a[1])))
	return a
func hunterName(fac) -> String:
	var F = HUNTER_FAC[fac]
	for k in range(12):
		var a = str(pick(F["pre"])); var b = str(pick(F["post"]))
		var n = (a + b) if (b.length() > 0 and b.unicode_at(0) >= 97 and b.unicode_at(0) <= 122) else (a + " " + b)
		var clash = false
		for x in ADMIRALS.values():
			if str(x["n"]).contains(n):
				clash = true; break
		if not clash: return n
	var p1 = str(pick(F["pre"])); return p1 + " " + str(pick(F["post"]))
# Capabilities come from the actual refitted fleet and the rival's hull roster.
func _hunter_kit_fit(key: String, fac: String, kit: Dictionary) -> bool:
	# Legacy summaries can describe an opponent without a player fleet to inspect.
	if not RUN.has("fleet"): return true
	match key:
		"ion", "shields":
			return (kit.has("lance") or kit.has("ion")) and HULLS.values().any(func(h): return h.get("fac") == fac and z0(h.get("sh")) > 0)
		"torp": return kit.has("torp")
		"pd": return (kit.has("torp") or kit.has("sq")) and HULLS.values().any(func(h):
			return h.get("fac") == fac and not h.get("w", []).any(func(w): return W_[w[0]]["k"] == "flak"))
		"armor": return not RUN.get("fleet", []).is_empty()
		"evasion", "aim", "flank", "brawl", "slow": return not RUN.get("fleet", []).is_empty()
	return true

func newHunter(fac0 = null) -> Dictionary:
	var fac = fac0 if jt(fac0) else RUN["foes"][3] if (RUN.get("foes") is Array and RUN["foes"].size() > 3 and jt(RUN["foes"][3])) else pick(RUN_FACTIONS.filter(func(f): return f != RUN["fac"]))
	var F = HUNTER_FAC[fac]; var beh = F["beh"]
	var name = hunterName(fac)
	var title = pick(F["titles"]); var persona = pick(F["personas"]); var traits = shuffle(F["traits"].duplicate()).slice(0, 2)
	var portrait = "nem_" + FactionIds.stem(fac) + "_" + numstr(1 + floor(rnd() * 6))   # R590: portrait ids keep the stem
	var clash = {"slow": "swift", "ion": "shielded"}   # no strength and weakness that cancel out
	var kit := fleetKit()
	var weakPool = HUNTER_WEAK.keys().filter(func(k): return not (k == "anchor" and (jt(beh.get("noFlee")) or jt(beh.get("revive")))) and not (clash.has(k) and traits.has(clash[k])))   # zealots and the Deathless never break
	var g = hunterGender(fac, name)
	var weak = shuffle(weakPool).filter(func(k): return _hunter_kit_fit(k, fac, kit)).slice(0, 2)
	return {"fac": fac, "name": name, "g": g, "title": title, "persona": persona, "traits": traits, "portrait": portrait, "weak": weak, "revealed": [], "adapt": [], "adaptSector": 0, "met": 0,
		"beaten": 0, "scars": 0, "scarKinds": [], "epithets": [], "epithet": null, "last_beat": null, "fed": 0, "riches": 0, "loot": 0, "held": null, "gloat": null, "honed": 0,
		"revived": false, "dead": false, "seen": {}, "signatures": [], "lessons": []}   # #121: no clock or strike here (they are the run's)
# R1 (HUNTER-7): what a pre-persona save keeps when it gets its new identity: everything the rival has built up
const HUNTER_CARRY = ["weak", "revealed", "adapt", "clock", "met", "beaten", "scars", "dead", "strike", "seen", "loot", "riches", "fed", "honed", "held", "revived", "gloat", "last_beat"]
# a pre-persona rival keeps his faction: the stored one, else the one whose own adaptation he already carries
func hunterOldFac(old) -> Variant:
	if jt(old.get("fac")) and HUNTER_FAC.has(old["fac"]): return old["fac"]
	var a = or_(old.get("adapt"), [])
	for f in HUNTER_ADAPT_FAC.keys():
		var sp = HUNTER_ADAPT_FAC[f].get("special")
		if HUNTER_FAC.has(f) and jt(sp) and a.has(sp["id"]): return f
	return null
# #120 save migration: a pre-registry run has one RUN.hunter and no assignment or registry. It becomes the current story
# point's entry (the owner ruled the other story points need no rule; no pre-Hunter saves exist). New-format runs keep theirs.
func hunterMigrate() -> void:
	if RUN == null or RUN.get("fleet") == null: return
	if not (RUN.get("hunters") is Dictionary): RUN["hunters"] = {}
	if not (RUN.get("hunterAssign") is Array): RUN["hunterAssign"] = [null, null, null]
	var reg = RUN["hunters"]
	if jt(RUN.get("hunter")) and reg.size() == 0:
		var old = RUN["hunter"]; var n = old
		if not jt(old.get("persona")) and RUN.get("fleet") != null:
			n = newHunter(hunterOldFac(old))
			for k in HUNTER_CARRY:
				if old.get(k) != null: n[k] = old[k]
			if jt(old.get("beat")) and not jt(old.get("last_beat")): n["last_beat"] = old["beat"]
			var sp = HUNTER_ADAPT_FAC[n["fac"]].get("special") if HUNTER_ADAPT_FAC.has(n["fac"]) else null
			n["adapt"] = n["adapt"].filter(func(x): return HUNTER_ADAPT.has(x) or (jt(sp) and sp["id"] == x))
		var i = max(0, min(int(RUN["hunterAssign"].size()) - 1, int(RUN.get("sector", 1)) - 1))
		RUN["hunterAssign"][i] = n["fac"]; reg[n["fac"]] = n; RUN["hunter"] = null
	for k in reg.keys():
		var N = reg[k]
		if not (N is Dictionary) or not jt(N.get("persona")): continue
		if jt(N.get("beat")) and not jt(N.get("last_beat")): N["last_beat"] = "battery" if N["beat"] == "ion" else N["beat"]
		N.erase("beat")
		if not jt(N.get("g")): N["g"] = hunterGender(N["fac"], str(N["name"]) if jt(N.get("name")) else "")
		N.erase("pronoun")
		if N.get("scarList") is Array and not jt(N.get("scarKinds")):
			N["scarKinds"] = N["scarList"].filter(func(x): return not str(x).begins_with("ep:"))
			N["epithets"] = N["scarList"].filter(func(x): return str(x).begins_with("ep:")).map(func(x): return str(x).substr(3))
		N.erase("scarList")
		N["scarKinds"] = or_(N.get("scarKinds"), []); N["epithets"] = or_(N.get("epithets"), ([N["epithet"]] if jt(N.get("epithet")) else [])); N["signatures"] = or_(N.get("signatures"), [])
		N["lessons"] = N["lessons"] if N.get("lessons") is Array else []
	# #121: a save from before the run clock keeps the clock and strike of the commander it was on (the active one), then no commander holds one
	if not (RUN.get("hunterClock") is float or RUN.get("hunterClock") is int):
		var slot = hunterAssignSlot(); var src = reg[slot] if (slot != null and reg.has(slot)) else (reg.values()[0] if reg.size() > 0 else null)
		RUN["hunterClock"] = src["clock"] if (src is Dictionary and (src.get("clock") is float or src.get("clock") is int)) else 0
		RUN["hunterStrike"] = src is Dictionary and jt(src.get("strike"))
	if not (RUN.get("hunterStrike") is bool): RUN["hunterStrike"] = jt(RUN.get("hunterStrike"))
	# #122: a save from before the escape counter rebuilds it from the scars his commanders carry (each escape left one; a revive's scar is
	# not an escape), at most two a run. A sector 3 flight also scars, so a save made after one can count one escape too many.
	if not (RUN.get("hunterEscapes") is float or RUN.get("hunterEscapes") is int):
		var e = 0.0
		for k in reg.keys():
			if reg[k] is Dictionary: e += max(0.0, float(z0(reg[k].get("scars"))) - (1.0 if jt(reg[k].get("revived")) else 0.0))
		RUN["hunterEscapes"] = min(2.0, e)
	for k in reg.keys():
		if reg[k] is Dictionary:
			reg[k].erase("clock"); reg[k].erase("strike")
func hunterAssignSlot() -> Variant:
	var a = RUN.get("hunterAssign") if RUN != null else null
	if not (a is Array): return null
	var i = int(RUN["sector"]) - 1
	if i >= 0 and i < a.size() and jt(a[i]): return a[i]
	var j = min(i, a.size() - 1)
	while j >= 0:
		if jt(a[j]): return a[j]
		j -= 1
	return null
# The current commander pursues until death or the last meeting. Old saves
# may also name a living commander in a later succession slot.
func hunterCanReturn(fac: String) -> bool:
	if RUN == null or jt(RUN.get("over")) or not (RUN.get("hunterAssign") is Array): return false
	var N = RUN.get("hunters", {}).get(fac)
	if not (N is Dictionary) or jt(N.get("dead")) or z0(N.get("met")) >= 3: return false
	return hunterAssignSlot() == fac or RUN["hunterAssign"].find(fac, int(RUN["sector"])) >= 0

# Keep the draw as the succession order. A repeated or missing draw can occur
# in Sector III or on legacy saves. Use the seeded foe order without a reroll.
func _assign_next_hunter(prev: Dictionary) -> void:
	var slots: Array = RUN["hunterAssign"]
	var i := int(RUN["sector"]) - 1
	if slots.size() <= i: slots.resize(i + 1)
	if not jt(prev.get("dead")):
		slots[i] = prev["fac"]
		return
	var foes: Array = RUN["foes"] if RUN.get("foes") is Array else []
	for fac in slots.slice(i) + foes + RUN_FACTIONS:
		if fac == RUN["fac"] or fac == prev["fac"] or not HUNTER_FAC.has(fac): continue
		if jt(RUN["hunters"].get(fac, {}).get("dead")): continue
		slots[i] = fac
		return

func hunterActive() -> Variant:
	if RUN == null: return null
	if RUN.get("fleet") == null: return RUN.get("hunter")
	hunterMigrate()
	var fac = hunterAssignSlot()
	if jt(fac):
		var reg = RUN["hunters"]
		if not reg.has(fac): reg[fac] = newHunter(fac)
		RUN["hunter"] = reg[fac]
	return RUN.get("hunter")
# Issue 364: the Hunter the run is fighting now, read with no side effect. A screen asks this instead of RUN.hunter (the cache
# hunterActive keeps fresh) or a run dictionary's own "hunter" field, so a reader can never show the commander of a sector already
# passed. It resolves the run's current assignment against the commander registry and never migrates a save, creates or draws
# a commander, or writes the cache. Pass run0 (a page's finished run) or leave it null for the current run. Null when the run
# has no commander yet, or the assigned one has not been built. A save from before the registry (no hunterAssign) answers its
# one commander exactly as before.
func hunterRead(run0 = null) -> Variant:
	var run = run0 if run0 is Dictionary else RUN
	if not (run is Dictionary):
		return null
	if run.get("fleet") == null:
		return run.get("hunter")
	var cur = run.get("hunter")
	var a = run.get("hunterAssign")
	if not (a is Array) or a.is_empty():
		return cur
	var i = int(or_(run.get("sector"), 1)) - 1
	var fac = null
	var j = min(i, a.size() - 1)
	while j >= 0:
		if jt(a[j]): fac = a[j]; break
		j -= 1
	if not jt(fac):
		return cur
	var reg = run.get("hunters") if run.get("hunters") is Dictionary else {}
	if reg.has(fac) and reg[fac] is Dictionary:
		return reg[fac]
	return cur if (jt(cur) and str(cur.get("fac", "")) == str(fac)) else null
func ensureHunter() -> Variant: return hunterActive()   # B4 saves get an R42 identity; the active commander resolves from the assignment
# R42 gender for the story layer's pronouns: 'n' (it) for the Chorus, 'f' when his first name part is a feminine one, else 'm'. No random draw.
func hunterGender(fac, name: String) -> String:
	var F = HUNTER_FAC.get(fac, {}) if fac != null else {}
	if jt(F.get("g")): return str(F["g"])
	# Saves from before the name pool changed may still need a pronoun for Maren.
	if fac == "meridian" and name.get_slice(" ", 0) == "Maren": return "f"
	for p in or_(F.get("fem"), []):
		if name.begins_with(str(p)): return "f"
	return "m"
func hunterPr(N) -> Dictionary:
	var g = N.get("g") if jt(N) else null
	if g == "n": return {"he": "it", "He": "It", "his": "its", "His": "Its", "him": "it"}
	if g == "f": return {"he": "she", "He": "She", "his": "her", "His": "Her", "him": "her"}
	return {"he": "he", "He": "He", "his": "his", "His": "His", "him": "him"}
# his faction's lines are written with he and his; this swaps in her or it for a rival who is not a he
func hunterSay(t, N) -> String:
	var g = N.get("g") if jt(N) else null
	if not jt(t) or g == "m" or not jt(g): return str(t) if t != null else ""
	var P = hunterPr(N); var re = RegEx.create_from_string("\\b(he|his|him|He|His)\\b"); var out = ""; var at = 0
	for m in re.search_all(str(t)):
		out += str(t).substr(at, m.get_start() - at) + str(P[m.get_string()]); at = m.get_end()
	return out + str(t).substr(at)
# what the next win does when it fills his clock (the card's warning line, R7); "" when it does not
# Issue 344: his behaviour is read from the commander given (hunterBeh(N)), so a screen that read him with hunterRead gets the line
# without resolving anyone. Every caller passes the active commander, so the words are what they were.
func hunterWarnLine(N) -> String:
	var st = hunterBeh(N).get("strike")
	if not hunterClockProjection(1, N)["strike"]: return ""
	if st == "raid":
		var canTow = RUN["fleet"].size() >= 3   # HUNTER-5: the warning names the tow when the fleet is big enough, since the fight can cripple a ship before the strike lands
		return hunterSay("Your next win fills his clock: he will raid", N) + " " + (numstr(jsround(hullFunds() * 0.25)) + " " + hullWord() if hullFunds() >= 30 else ("your most damaged ship (repair it above 25% hull, or keep 30 " + hullWord() + ", to stop it)" if canTow else "and find nothing to take")) + "."
	if st == "tithe": return "Your next win fills the clock: every ship will lose 6% of its hull (never below 1)."
	return hunterSay("Your next win fills the clock: your next fight will be his.", N)
func hunterFull(N0 = null) -> String:
	var N = N0 if jt(N0) else hunterActive()
	return (str(N["title"]) + " " + str(N["name"]) + ((" " + str(N["epithet"])) if jt(N.get("epithet")) else "")) if jt(N) else ""
func hunterUnrevealed() -> Variant:
	var N = hunterRead()
	if not jt(N): return null
	for x in N["weak"]:
		if not N["revealed"].has(x): return x
	return null
func hunterReveal() -> Variant:
	var N = ensureHunter()
	if not jt(N): return null
	var w = hunterUnrevealed()
	if w != null: N["revealed"].append(w)
	return w
# R42: his faction behaviour firing (raid, tithe, flee, revive, feed, fast_adapt, reinforce, duel, challenge) is logged as a 'hunter_signature' event
# #122: the event and his capped list (40, oldest dropped) belong to the commander who acted (the active one unless given), tagged with his faction
func hunterSignature(kind: String, N0 = null) -> void:
	var N = N0 if jt(N0) else hunterActive()
	if not jt(N): return
	if not (N.get("signatures") is Array): N["signatures"] = []
	N["signatures"].append(kind)
	if N["signatures"].size() > 40: N["signatures"].pop_front()
	tel("hunter_signature", {"fac": N["fac"], "kind": kind, "sector": RUN["sector"]})
# Issue 344 (the campaign map only reads): hunterBeh, hunterNodeIs and hunterPanelData take the commander a screen already read with
# hunterRead (N0). Given one, they resolve nothing: no migration, no new commander, no cache write. With none (every rules
# caller, and the browser game's twin) they resolve the active commander first, exactly as before.
func hunterBeh(N0 = null) -> Dictionary:
	var N = N0 if jt(N0) else hunterActive()
	if jt(N) and HUNTER_FAC.has(N["fac"]) and jt(HUNTER_FAC[N["fac"]].get("beh")): return HUNTER_FAC[N["fac"]]["beh"]
	return {}
# the clock: returns a line to show when it fills (the next fight becomes his); his faction sets the pace (Deathless patient, Voidsworn zealous)
# #121: the clock is the run's (RUN.hunterClock), one for the whole run; the active commander's faction sets its pace
# #282 (Muse, #274 design call 4): it is the full clock that crosses a sector advance, not a pending strike. hunterClockAdd arms
# the strike only when the active commander is unmet this sector, so a clock filled after this sector's meeting arms nothing
# until the next sector's first add, when the commander's met is below the new sector.
func hunterClockGet() -> float: return float(RUN["hunterClock"]) if (RUN != null and (RUN.get("hunterClock") is float or RUN.get("hunterClock") is int)) else 0.0
func hunterClockProjection(n, N = null) -> Dictionary:
	if N == null: N = hunterRead()
	var before := hunterClockGet()
	if not jt(N) or jt(N.get("dead")): return {"value": before, "delta": 0.0, "strike": false}
	var step = float(n) * float(or_(hunterBeh(N).get("clock"), 1)) if float(n) > 0 else float(n)
	var value := float(clampv(jsround((before + step) * 2) / 2.0, 0, HUNTER_CLOCK))
	var strike := value >= float(HUNTER_CLOCK) and float(N["met"]) < float(RUN["sector"]) and not jt(RUN.get("hunterStrike")) and not hunterBossOnly(N)
	return {"value": value, "delta": value - before, "strike": strike}

func hunterClockAdd(n) -> String:
	var N = ensureHunter()
	if not jt(N) or jt(N.get("dead")): return ""
	var projected := hunterClockProjection(n, N)
	RUN["hunterClock"] = projected["value"]
	if projected["strike"]:
		RUN["hunterStrike"] = true; var extra = hunterStrike()
		return hunterSay(hunterFull() + " has found your trail. Your next fight will be against his fleet." + ((" " + extra) if extra != "" else ""), N)   # #122: through hunterSay (a she or an it read "his")
	return ""
# #282: the map card's strike line is text like the rest of the card: through hunterSay so a she or an it reads right
func hunterStrikeLine(N) -> String:
	return hunterSay("His fleet is coming: your next fight is his.", N)
# what a full clock does on the map, by faction (always written on his card beforehand)
func hunterStrike() -> String:
	var N = hunterActive(); var st = hunterBeh().get("strike")
	if st == "raid" or st == "tithe": hunterSignature(str(st), N)
	if st == "raid":
		if hullFunds() >= 30:
			var cr = jsround(hullFunds() * 0.25); hullPay(cr); N["loot"] = float(z0(N.get("loot"))) + cr
			return "His raiders hit your supply line: -" + numstr(cr) + " " + hullWord() + ". He holds them. Kill him to take them back."
		var cand = null
		if RUN["fleet"].size() >= 3:
			var cs = ssort(RUN["fleet"].filter(func(x): return x["uid"] != RUN["flagUid"] and float(x["hp"]) < float(derive(x)["maxHp"]) * 0.25), func(a, b): return float(a["hp"]) - float(b["hp"]))
			if cs.size() > 0: cand = cs[0]
		if cand != null and not jt(N.get("held")):
			RUN["fleet"] = RUN["fleet"].filter(func(x): return not is_same(x, cand)); N["held"] = cand; N["riches"] = float(z0(N.get("riches"))) + 1
			return "With your " + hullWord() + " empty, his raiders clamp onto the crippled " + str(cand["name"]) + " and tow it away. Kill him and you take it back."
		return "His raiders find nothing worth taking."
	if st == "tithe":
		var damage := _damage_fleet(0.06)
		if damage.lost > 0 and damage.lost == damage.nominal:
			return "The hunt wears on your fleet: every ship loses 6% of its hull."
		return "The hunt takes its toll. " + _fleet_loss_line(damage.lost)
	# HUNTER-4: the four battle strikes are ruled effects that land in the meeting (rules.gd applyHunter / campaign.gd's round 3 reinforcement); the clock line names the one coming
	if st == "duel": return "He will meet you with a small elite fleet, keep his range and cut out your damaged ships."
	if st == "swarm": return "He will come at you in numbers, and his bio-fleet grows tougher with every ship you lose."
	if st == "reinforce": return "His line will bring reinforcements in round 3. End the fight before the line doubles."
	if st == "challenge": return "His flagship will challenge yours to single combat. Screen your flagship."
	return ""
# is this stop his? (strike pending: the next fight; unmet this sector: every stop of the column before the rest stop, whatever
# its type, so no route reaches the flagship without the meeting hunterMeetingLine promises; issue 1175)
func hunterNodeIs(n, N0 = null) -> bool:
	var N = N0 if jt(N0) else hunterActive()
	if not jt(N) or jt(N.get("dead")) or float(N["met"]) >= float(RUN["sector"]) or n == null: return false
	if hunterBossOnly(N): return n["type"] == "boss"   # issue 1480 (R384): the revived Eclipse rival's last fight is the Sector 3 boss battle, and no stop before it
	if n["type"] == "boss": return false
	var c4 = float(RUN["map"]["cols"].size() - 3)
	if n["type"] != "battle" and n["type"] != "elite": return float(n["col"]) == c4
	return jt(RUN.get("hunterStrike")) or float(n["col"]) >= c4
# issue 1480 (R384): the revived rival waits for the boss battle
func hunterBossOnly(N) -> bool: return jt(N) and jt(N.get("revived")) and float(RUN["sector"]) >= 3
# Job 7 step 7 (R85 Q5): the map tag and the one sentence that name the meeting as a certainty, not a chance.
func hunterNodeTag(n, N0 = null) -> String: return "Hunter meeting" if hunterNodeIs(n, N0) else ""
func hunterMeetingLine(N0 = null) -> String:
	var N = N0 if jt(N0) else hunterActive()
	if not jt(N): return ""
	if jt(N.get("dead")): return hunterFull(N) + " is dead. No hunter will meet you this sector."
	if hunterBossOnly(N) and float(N["met"]) < float(RUN["sector"]): return hunterSay(hunterFull(N) + " came back. He waits for you in the Sector 3 boss battle.", N)
	if float(N["met"]) >= float(RUN["sector"]):
		var chase := " He will follow you into the next sector." if RUN["sector"] < 3 else ""
		return hunterSay("You have met " + hunterFull(N) + " this sector." + chase, N)
	return hunterSay("You will meet " + hunterFull(N) + " this sector. One meeting every sector is certain, and it comes at the latest before the rest stop. The clock is only an accelerant: every fight you win moves it at his pace, and a full clock brings the meeting sooner, never later.", N)
func hunterBattleCfg() -> Dictionary:
	var N = ensureHunter(); var full = hunterFull(); var tp = str(N["title"]) + " "; var i = full.find(tp)
	var nm = (full.substr(0, i) + full.substr(i + tp.length())) if i >= 0 else full
	var cfg := {"gloat": N.get("gloat") if jt(N.get("gloat")) else null, "honed": z0(N.get("honed")), "beaten": z0(N.get("beaten")), "name": nm, "title": N["title"], "fac": N["fac"], "persona": N["persona"], "traits": N["traits"].duplicate(), "weak": N["weak"].duplicate(), "revealed": N["revealed"].duplicate(),
		"adapt": N["adapt"].duplicate(), "scars": N["scars"], "fed": N.get("fed"), "riches": N.get("riches"), "last_beat": N.get("last_beat"), "g": N.get("g"), "met": float(N["beaten"]) + float(N["scars"]) > 0, "line": hunterOpenLine(N)}
	# Only the scene handoff needs cosmetic history. Stub battles keep their saved configuration.
	if battle_mode == "external" and OS.get_environment("VS_WORKING_FLEET").to_lower() not in ["0", "false"]:
		cfg["scarKinds"] = or_(N.get("scarKinds"), []).duplicate()
	return cfg
# adaptation: once per sector (Chorus also after every meeting), read from how you fought (RUN.hunter.seen); his faction names it, and when nothing
# stood out he takes his faction's own special adaptation
# #121: hunterAdapt(force, N) adapts the commander given (the sector advance passes the one who fought the sector just ended), else the active one
func hunterAdapt(force: bool = false, N0 = null) -> Variant:
	var N = N0 if jt(N0) else hunterActive()
	if not jt(N) or jt(N.get("dead")): return null
	var fast = jt(HUNTER_FAC.get(N.get("fac"), {}).get("beh", {}).get("adaptFast")); var cap = max(0.0, float(RUN["sector"]) - 1.0) + ((float(N["beaten"]) + float(N["scars"])) if fast else 0.0)
	if not force and float(z0(N.get("adaptSector"))) == float(RUN["sector"]): return null   # HUNTER-3: one adaptation a sector, not a cumulative budget spent twice in one visit
	if N["adapt"].size() >= min(cap, 6.0) and not force: return null
	var s = N["seen"] if N.get("seen") is Dictionary else {}
	var sp = HUNTER_ADAPT_FAC[N["fac"]].get("special") if HUNTER_ADAPT_FAC.has(N["fac"]) else null
	var score = {"shields": float(z0(s.get("lance"))) * 2 + float(z0(s.get("ion"))) * 2, "pd": float(z0(s.get("torp"))) * 2 + float(z0(s.get("sq"))), "armor": float(z0(s.get("ram"))) * 4,
		"evasion": float(z0(s.get("battery"))) + float(z0(s.get("broad"))), "aim": float(z0(s.get("evaded"))) * 3}
	var blocked = []   # R1 (HUNTER-2, R63 clash check, Codex PR #1): never a direct counter to a known weakness
	if or_(N.get("revealed"), []).has("ion"): blocked.append("shields")
	if or_(N.get("revealed"), []).has("torp"): blocked.append("pd")
	var kit := fleetKit()
	var eligible := score.keys().filter(func(k): return not blocked.has(k) and not N["adapt"].has(k) and _hunter_kit_fit(k, N["fac"], kit))
	var ks = ssort(eligible.filter(func(k): return score[k] > 0), func(a, b): return score[b] - score[a])
	var pickA = ks[0] if ks.size() > 0 else null
	if pickA == null and jt(sp) and not N["adapt"].has(sp["id"]): pickA = sp["id"]
	if pickA == null:
		var rest = eligible
		if rest.size() > 0: pickA = rest[0]
	if pickA == null: return null
	N["adapt"].append(pickA); N["adaptSector"] = RUN["sector"]; N["seen"] = {}; return pickA
func hunterAdaptName(a, fac) -> String:
	var T = HUNTER_ADAPT_FAC.get(fac, {}) if fac != null else {}
	if jt(T.get("special")) and T["special"]["id"] == a: return str(T["special"]["n"])
	if jt(T.get(a)): return str(T[a])
	return str(HUNTER_ADAPT[a]["n"]) if HUNTER_ADAPT.has(a) else str(a)
func hunterAdaptDesc(a, fac) -> String:
	var T = HUNTER_ADAPT_FAC.get(fac, {}) if fac != null else {}
	if jt(T.get("special")) and T["special"]["id"] == a: return str(T["special"]["d"])
	return str(HUNTER_ADAPT[a]["d"]) if HUNTER_ADAPT.has(a) else ""
func hunterAdaptWhy(a, fac) -> String:
	var T = HUNTER_ADAPT_FAC.get(fac, {}) if fac != null else {}
	if jt(T.get("special")) and T["special"]["id"] == a: return "his own way of war"
	return str(HUNTER_ADAPT[a]["why"]) if HUNTER_ADAPT.has(a) else ""
# #282: the sector modal's adaptation reason, through hunterSay with the commander who adapted (the outgoing one)
func hunterAdaptWhyLine(a, N) -> String:
	var records = N.get("adaptSeen") if N is Dictionary else null
	var seen = records.get(a) if records is Dictionary else null
	# The counter groups several tactics. Name only the ones the Hunter saw.
	var counters := {"shields": ["lance", "ion"], "pd": ["torp", "sq"], "armor": ["ram"],
		"evasion": ["battery", "broad"], "aim": ["evaded"]}
	if counters.has(a) and seen is Array:
		var tactics := {"lance": "lances", "ion": "ion fire", "torp": "torpedoes", "sq": "carrier wings",
			"ram": "ramming", "battery": "batteries", "broad": "flank guns", "evaded": "evasive maneuvers"}
		var used := PackedStringArray()
		for key in counters[a]:
			if seen.has(key): used.append(tactics[key])
		if not used.is_empty(): return "your " + " and ".join(used)
		# A fallback counter came from the commander, without a matching observation.
		return hunterSay("his own way of war", N)

	return hunterSay(hunterAdaptWhy(a, N.get("fac") if jt(N) else null), N)
# #121 (R101): his own lines from HUNTER_VOICE, through hunterSay. A pool's line is chosen without the rules PRNG: the pick turns with how many
# times you have met and hurt him and with the sector. Every faction has a table (#395 added the Sunward Crusade); a faction without one would say nothing new and keep HUNTER_LINES.
func hunterPersonaVoice(N) -> Variant:
	if not jt(N) or not HUNTER_VOICE.has(N.get("fac")): return null
	var V = HUNTER_VOICE[N["fac"]]
	return V[N["persona"]] if (N.get("persona") != null and V.get(N["persona"]) is Dictionary) else null
func hunterPickLine(arr, N) -> String:
	if not (arr is Array) or arr.is_empty(): return ""
	var i = int(float(z0(N.get("beaten"))) + float(z0(N.get("scars"))) + float(or_(RUN.get("sector") if RUN != null else null, 1))) % arr.size()
	return str(arr[i])
func hunterSpeak(N, slot: String) -> String:
	var P = hunterPersonaVoice(N)
	var t = hunterSay(hunterPickLine(P.get(slot), N), N) if P != null else ""
	return (hunterFull(N) + ": \"" + t + "\"") if t != "" else ""
func _beat_fill(tpl, bw) -> String:   # JS replace: the first occurrence only
	var ts = str(tpl); var bi = ts.find("{beat}")
	return (ts.substr(0, bi) + str(bw) + ts.substr(bi + 6)) if bi >= 0 else ts
# the line that opens his battle (rules.gd logs cfg.hunter.line; null keeps the old HUNTER_LINES path): a gloat, else again or remember, else meet
func hunterOpenLine(N) -> Variant:
	var P = hunterPersonaVoice(N)
	if P == null: return null
	if jt(N.get("gloat")):
		var gloat_key = N["gloat"]
		var gloat_copy = HUNTER_VOICE[N["fac"]].get("gloat", {}).get(gloat_key, HUNTER_LINES["gloat"].get(gloat_key))
		if jt(gloat_copy): return gloat_copy
	var bw = (HUNTER_BEAT_WORD[N["last_beat"]] if jt(HUNTER_BEAT_WORD.get(N["last_beat"])) else N["last_beat"]) if jt(N.get("last_beat")) else null
	if float(z0(N.get("beaten"))) + float(z0(N.get("scars"))) > 0 and jt(bw):
		var cnt = HUNTER_BEAT_COUNTER.get(N["last_beat"])
		var tpl = P["again"] if or_(N.get("adapt"), []).has(cnt) else (P["remember"] if jt(P.get("remember")) else P["again"])
		return hunterSay(_beat_fill(tpl, bw), N)
	var m = hunterSay(hunterPickLine(P.get("meet"), N), N)
	return m if m != "" else null
# what he says when he adapts (the six HUNTER_ADAPT_FAC slots; his faction's own adaptation is 'special')
func hunterAdaptLine(N, a) -> String:
	if not jt(N) or not HUNTER_VOICE.has(N.get("fac")): return ""
	var V = HUNTER_VOICE[N["fac"]]; var sp = HUNTER_ADAPT_FAC[N["fac"]].get("special") if HUNTER_ADAPT_FAC.has(N["fac"]) else null
	var key = "special" if (jt(sp) and sp["id"] == a) else a
	var t = V["adapt"].get(key) if V.get("adapt") is Dictionary else null
	return (hunterFull(N) + ": \"" + hunterSay(t, N) + "\"") if jt(t) else ""
# R85 Q3, G2: a lost meeting records the lesson it taught on the commander met (N.lessons: {w, t, sector}), with the HUNTER_VOICE lesson
# text for the weakness taught; when the file is already complete it teaches his faction's strike instead, once. No table: the weakness's own words.
func hunterLessonText(N, w) -> String:
	if N is Dictionary and N.get("fac") == "hullbreakers" and w == "strike" and _is_chorus():
		return "At full clock, raiders take 25% of our biomass or tow a crippled bio-ship if reserves run low. Kill their commander to reclaim the loss."
	var V = HUNTER_VOICE.get(N.get("fac")) if jt(N) else null
	if V is Dictionary and V.get("lessons") is Dictionary and jt(V["lessons"].get(w)): return hunterSay(V["lessons"][w], N)
	var entry = BattleAPI.hunter_entry(HUNTER_WEAK, w, N.get("fac") if N != null else null)
	return (str(entry["n"]) + ": " + str(entry["d"])) if entry != null else ""
func hunterLessonAdd(N, w, taught: bool = false) -> String:
	if not (N.get("lessons") is Array): N["lessons"] = []
	for l in N["lessons"]:
		if l is Dictionary and l.get("w") == w: return ""
	var t = hunterLessonText(N, w)
	if t == "": return ""
	N["lessons"].append({"w": w, "t": t, "sector": RUN["sector"], "taught": taught}); return t
# each survival adds a scar (a portrait overlay keyed by how he was hurt) and a new epithet
func hunterScar(cause) -> void:
	var N = hunterActive(); var F = HUNTER_FAC[N["fac"]]
	N["scars"] = float(N["scars"]) + 1; N["scarKinds"] = or_(N.get("scarKinds"), []); N["epithets"] = or_(N.get("epithets"), [])
	N["scarKinds"].append(cause if jt(cause) else "blast")
	var tag = "fled" if cause == "fled" else ("burn" if cause in ["melt", "flay", "tidal"] else "wound")
	var sb = F.get("scarBy") if F.get("scarBy") is Dictionary else {}
	var byC = (sb.get(tag) if sb.get(tag) is Array else []).filter(func(x): return not N["epithets"].has(x))
	var left = byC if byC.size() > 0 else F["scars"].filter(func(x): return not N["epithets"].has(x))
	if left.size() > 0:
		N["epithet"] = pick(left); N["epithets"].append(N["epithet"])
# after his battle: returns plain lines for the reward summary. fled = he withdrew (Corsair, Ithar); flagDead = his flagship was destroyed
func hunterAfterBattle(result: String, flagDead: bool, o: Dictionary = {}) -> Array:
	var out := []
	if _settle_hunter_battle(result, flagDead, o, out): _warn_over_command_limit(out)
	return out

# Keep Hunter rolls and recovery in battle order. Report whether a ship came back so
# finishBattle can check the cap after removing losses. Direct callers have no pending losses.
func _settle_hunter_battle(result: String, flagDead: bool, o: Dictionary, out: Array) -> bool:
	var N = hunterActive()
	if not jt(N): return false
	var recovered_ship := false
	var beh = hunterBeh(); var P = hunterPr(N)
	if result == "retreat":   # issue 1480 (R381): a retreat is not the meeting
		N["gloat"] = "retreat"; out.append(hunterSay("You pull back. " + hunterFull() + " holds the field, and the meeting still waits.", N)); return false
	N["met"] = RUN["sector"]; RUN["hunterStrike"] = false; RUN["hunterClock"] = 0; var back = false   # #121: any meeting resets the run's clock and strike
	if result == "win":
		N["beaten"] = float(N["beaten"]) + 1; N["gloat"] = null
		if jt(o.get("beat")):
			N["last_beat"] = o["beat"]; hunterBeatTeach(o["beat"])
		var w = hunterReveal()
		if w != null: out.append(hunterSay("His captured logs reveal a weakness: " + BattleAPI.hunter_entry_name(HUNTER_WEAK, w, N["fac"]) + ".", N))
		if jt(o.get("fled")):
			if beh.get("strike") == "raid": N["riches"] = float(z0(N.get("riches"))) + 1
			if beh.get("strike") == "duel": N["honed"] = float(z0(N.get("honed"))) + 1
			hunterScar("fled"); hunterSignature("flee", N); hunterEscape(N, "fled")
			out.append(hunterSay(hunterFull() + " breaks off and runs before you can finish him." + (" He will come back richer." if beh.get("strike") == "raid" else (" He will be back with the same few ships, honed sharper." if beh.get("strike") == "duel" else " He will be back.")), N))
			_speak(out, N, "flee")
		elif flagDead and jt(beh.get("revive")) and not jt(N.get("revived")):
			N["revived"] = true
			hunterScar(or_(o.get("cause"), "big"))
			hunterSignature("revive", N)
			back = float(RUN["sector"]) >= 3
			if back: N["met"] = 2
			var purpose := "for one last fight" if back else "to follow you into the next sector"
			out.append(hunterSay(hunterFull() + "'s flagship is destroyed, and then the wreck begins to move. He is reassembling " + purpose + ".", N))
			_speak(out, N, "fall_final" if back else "fall")
		elif flagDead:
			N["dead"] = true; out.append(hunterSay(hunterFull() + " is dead. The feud is over.", N))
			if not jt(beh.get("revive")): _speak(out, N, "fall")   # A1: the Eclipse commander's second, permanent death says nothing
		elif float(RUN["sector"]) >= 3 and hunterBossOnly(N):
			out.append(hunterSay(hunterFull() + " breaks off as the flagship falls. The feud ends here.", N))
		else: out.append(hunterSay(hunterFull() + " withdraws to fight another day.", N))
		# Settle the raid on death or the last meeting of the run.
		var recover_raid: bool = beh.get("strike") == "raid" and not hunterCanReturn(N["fac"])
		if recover_raid and jt(N.get("loot")):
			_add_currency(float(N["loot"])); out.append(hunterSay("You take back " + numstr(N["loot"]) + " " + hullWord() + " from his hold.", N)); N["loot"] = 0
		if recover_raid and jt(N.get("held")):
			var held: Dictionary = N["held"]
			held["cap"] = CaptainData.migrate(held.get("cap"), "captain:" + str(held["uid"]), RUN["fac"], PERKS)
			CaptainData.assign_portrait(held["cap"], CaptainData.used_portraits(RUN))
			RUN["fleet"].append(held); out.append("You take back " + str(held["name"]) + "."); N["held"] = null
			recovered_ship = true
		if float(RUN["sector"]) >= 3 and not back:   # R41: the last meeting won (dead, fled or withdrawn) ends the arc
			var u = arcComplete(RUN["fac"])
			if u != "": out.append(u)
	else:
		RUN["hunterClock"] = 1; N["gloat"] = "flagship" if jt(o.get("myFlagDead")) else ("retreat" if result == "retreat" else "loss")
		out.append(hunterSay(hunterFull() + " drove you off. He will remember this.", N)); _speak(out, N, "win")
		# R1 (FR-2, Ryan's Q5 ruling, Codex PR #1): a lost meeting still teaches: what the fight uncovered, else one new weakness, never more
		var found = o["found"].filter(func(k): return N["weak"].has(k)) if o.get("found") is Array else []
		hunterFoundMerge(found)
		var learned = []
		for k in found:
			if not learned.has(k): learned.append(k)
		var w = learned[0] if not learned.is_empty() else hunterReveal()
		if w != null:
			var ws = learned if not learned.is_empty() else [w]
			var names = ws.map(func(k): return BattleAPI.hunter_entry_name(HUNTER_WEAK, k, N["fac"]))
			out.append("After-action telemetry breaks down the engagement. " + ("Weaknesses" if ws.size() > 1 else "Weakness") + " found: " + ", ".join(PackedStringArray(names)) + ".")
			for k in ws:
				var lt = hunterLessonAdd(N, k, true)
				if lt != "": out.append("Lesson: " + lt)
		else:
			out.append("Combat telemetry confirms what you already knew about " + str(N["name"]) + ".")
			var ls = hunterLessonAdd(N, "strike", true)
			if ls != "": out.append("Lesson: " + ls)
	if result == "win":
		var fw = hunterFoundMerge(o.get("found"))
		if not fw.is_empty(): out.append("Weakness confirmed: " + ", ".join(PackedStringArray(fw.map(func(k): return BattleAPI.hunter_entry_name(HUNTER_WEAK, k, N["fac"])))) + ".")
	if jt(beh.get("adaptFast")):
		N["adaptSector"] = 0
		var a = hunterAdapt(false, N)
		if a != null:
			hunterSignature("fast_adapt", N); out.append(P["He"] + " learns from it at once: " + hunterAdaptName(a, N["fac"]) + " (" + hunterSay(hunterAdaptWhy(a, N["fac"]), N) + ").")
			var al = hunterAdaptLine(N, a)
			if al != "": out.append(al)
	return recovered_ship
func _speak(out: Array, N, slot: String) -> void:
	var l = hunterSpeak(N, slot)
	if l != "": out.append(l)
# R42: when you beat him with something, his next adaptation counters it (so "it will not work twice" is true when he says it)
const HUNTER_BEAT_SEEN = {"lance": "lance", "torp": "torp", "sq": "sq", "ram": "ram", "battery": "battery", "evasive": "evaded"}
func hunterBeatTeach(beat) -> void:
	var N = hunterActive(); var k = HUNTER_BEAT_SEEN.get(beat) if beat != null else null
	if not jt(N) or k == null: return
	if not (N.get("seen") is Dictionary): N["seen"] = {}
	N["seen"][k] = float(z0(N["seen"].get(k))) + 8
# weaknesses you found in battle by triggering them (B.hunterFound) are known from then on
func hunterFoundMerge(list) -> Array:
	var N = hunterActive()
	if not jt(N) or not (list is Array) or list.is_empty(): return []
	var out = []
	for k in list:
		if N["weak"].has(k) and not N["revealed"].has(k):
			N["revealed"].append(k); out.append(k)
	return out
# the Chorus Hunter grows from every ship you lose while he is the one hunting you (his own counter, capped at 8)
func hunterFeedLosses(n) -> String:
	var N = hunterActive()
	if not jt(N) or jt(N.get("dead")) or not jt(n) or not jt(hunterBeh().get("feeds")): return ""
	var f0 = float(z0(N.get("fed"))); N["fed"] = min(8.0, f0 + float(n))
	if float(N["fed"]) == f0: return ""
	hunterSignature("feed", N); hunterCompoundTel(N)
	return hunterFull() + " feeds on your losses: " + hunterPr(N)["his"] + " fleet is now " + numstr(jsround(min(0.32, 0.04 * float(N["fed"])) * 100)) + "% tougher (fed " + numstr(N["fed"]) + " of 8)."
# #122 telemetry (synthesis section 4, G3): two counters, never merged. The escape counter is the run's (RUN.hunterEscapes): a commander
# who flees a meeting before the last sector, so at most two a run (SP1 and SP2);
# a sector 3 flight, revive or death never counts. The compounding counter is the commander's own where his behaviour compounds: the
# Chorus fed counter (N.fed, capped at 8). Other factions carry none (riches and honed stay as they are and are not re-counted).
func hunterEscape(N, how: String) -> void:
	if RUN == null or float(or_(RUN.get("sector"), 1)) >= 3: return
	RUN["hunterEscapes"] = float(z0(RUN.get("hunterEscapes"))) + 1
	tel("hunter_escape", {"fac": N["fac"], "how": how, "sector": RUN["sector"], "n": RUN["hunterEscapes"]})
func hunterCompound(N) -> Variant:
	if not (N is Dictionary) or not HUNTER_FAC.has(N.get("fac")): return null
	var beh = HUNTER_FAC[N["fac"]].get("beh")
	if beh is Dictionary and jt(beh.get("feeds")): return {"kind": "fed", "n": float(z0(N.get("fed"))), "cap": 8}
	return null
func hunterCompoundTel(N) -> void:
	var c = hunterCompound(N)
	if c == null: return
	tel("hunter_compound", {"fac": N["fac"], "kind": c["kind"], "n": c["n"], "cap": c["cap"], "sector": RUN["sector"]})
# the run's Hunter record for the run_end event: who hunted each story point, the escapes, and each compounding commander's counter
func hunterTelSummary() -> Variant:
	if RUN == null: return null
	var reg = RUN.get("hunters") if RUN.get("hunters") is Dictionary else {}; var comp = {}
	for f in reg.keys():
		var c = hunterCompound(reg[f])
		if c != null: comp[f] = c["n"]
	return {"assign": (RUN["hunterAssign"].duplicate() if RUN.get("hunterAssign") is Array else []), "escapes": float(z0(RUN.get("hunterEscapes"))), "compound": comp}
# Job 7 step 11: per run XP earnings by line, one event per finished run, saved with the profile in the play log.
# A line is an admiral's lineage: the flown line earns its full payout and each benched line of the same faction earns
# its shadow share (the row the debrief already shows). The F1 play log report reads these events for median XP per run
# per line. No Hunter counter is kept here: escapes and compounding are read from the #122 run_end record.
func runXPTel(run, earnings, victory) -> Dictionary:
	if run == null or earnings == null: return {}
	var lines = [{"id": run["admiral"], "xp": earnings["mxGain"]}]
	for row in earnings.get("shadow", []): lines.append({"id": row["id"], "xp": row["xp"]})
	var rec = {"fac": run["fac"], "admiral": run["admiral"], "victory": victory, "sector": run.get("sector", 1), "lines": lines}
	tel("run_xp", rec)
	return rec
# #122: what the Hunter panel shows, as data; campaign_ui.gd _hunter_panel and the browser's hunterPanel only draw it.
# cur: the current sector's assigned hunter (RUN.hunterAssign[RUN.sector - 1]); back: the earlier sectors he hunted you in (a return);
# earlier: every other commander of a story point already passed, in order, still readable after the rotation.
func hunterStatus(N) -> String:
	if jt(N.get("dead")): return "dead"
	if not jt(N.get("met")): return "never met"
	if jt(N.get("scars")): return "escaped, scarred " + numstr(N["scars"]) + "x"
	if jt(N.get("beaten")): return "beaten, withdrew"
	return "drove you off"
func _hunter_sps(a: Array, f, cur: int) -> Array:
	var o = []
	for i in range(a.size()):
		if a[i] == f and i < cur: o.append(i + 1)
	return o
func _hunter_secs(l: Array) -> String:
	var o = []
	for i in l: o.append(roman(i))
	return " and ".join(PackedStringArray(o))
func hunterPanelData(N0 = null) -> Variant:
	var N = N0 if jt(N0) else hunterActive()
	if not jt(N) or not jt(N.get("persona")): return null
	var a = RUN["hunterAssign"] if RUN.get("hunterAssign") is Array else []; var cur = int(or_(RUN.get("sector"), 1)); var reg = RUN["hunters"] if RUN.get("hunters") is Dictionary else {}
	var back = _hunter_sps(a, N["fac"], cur).filter(func(i): return i < cur)
	var earlier = []; var seen = {N["fac"]: 1}
	for i in range(min(cur - 1, a.size())):
		var f = a[i]
		if not jt(f) or not reg.has(f) or seen.has(f): continue
		var E = reg[f]
		if not (E is Dictionary) or not jt(E.get("persona")): continue
		seen[f] = 1; var F = FACTIONS.get(f)
		var sp = _hunter_sps(a, f, cur)
		earlier.append({"fac": f, "name": hunterFull(E), "faction": (F["n"] if F != null else ""), "sectors": sp, "line": "Sector " + _hunter_secs(sp) + ": " + hunterStatus(E) + ".",
			"lessons": (E["lessons"] if E.get("lessons") is Array else []).map(func(l): return l["t"])})
	return {"fac": N["fac"], "name": hunterFull(N), "scars": float(z0(N.get("scars"))), "back": (hunterSay("He is back: you met him in sector " + _hunter_secs(back) + ".", N) if back.size() > 0 else ""),
		"lessons": (N["lessons"] if N.get("lessons") is Array else []).map(func(l): return l["t"]), "compound": hunterCompound(N), "escapes": float(z0(RUN.get("hunterEscapes"))), "earlier": earlier}
# Job 7 step 7 (R85 Q3): the run debrief's Hunter lesson row, keyed per commander. It reads the lesson log the lost meeting
# wrote on the commander who fought it; a missing taught flag is an old save from before this step and reads as taught,
# because every lesson the game records comes from a meeting that went against the player.
func hunterDebrief(run0 = null) -> Dictionary:
	var run = run0 if jt(run0) else RUN
	var reg = run.get("hunters") if run is Dictionary and run.get("hunters") is Dictionary else {}
	var rows = []; var lessons = []; var met = 0
	for fac in reg.keys():
		var N = reg[fac]
		if not (N is Dictionary) or not jt(N.get("persona")): continue
		if float(z0(N.get("met"))) > 0.0 or float(z0(N.get("beaten"))) > 0.0 or float(z0(N.get("scars"))) > 0.0 or jt(N.get("dead")): met += 1
		var ls = N["lessons"] if N.get("lessons") is Array else []
		if ls.is_empty(): continue
		var nm = hunterFull(N); var ti = N.get("title"); var row = {"fac": fac, "name": nm, "title": ti, "lessons": []}
		for l in ls:
			var taught = not (l is Dictionary) or not l.has("taught") or jt(l.get("taught"))
			var txt = str(l.get("t")) if l is Dictionary and l.get("t") != null else ""
			var e = {"w": l.get("w") if l is Dictionary else null, "text": txt, "sector": l.get("sector") if l is Dictionary else null, "taught": taught}
			row["lessons"].append(e)
			lessons.append({"fac": fac, "name": nm, "title": ti, "w": e["w"], "text": txt, "sector": e["sector"], "taught": taught})
		rows.append(row)
	return {"met": met, "lessons": lessons, "rows": rows}
# R41: finishing a faction's story arc (its Hunter's last fight, beat 3) unlocks that faction's arc hull variant for every later run.
# Issue 4590: no save of its own. It comes in the middle of settling a win, and a write there drops the saved result before the
# prizes are saved. The prize save that ends the settlement carries the unlock.
func arcComplete(fac) -> String:
	var id = ARC_VARIANT.get(fac) if fac != null else null
	if not jt(id): return ""
	META["variants"] = or_(META.get("variants"), {})
	if jt(META["variants"].get(id)): return ""
	META["variants"][id] = true; tel("arc_unlock", {"fac": fac, "id": id})
	return "Story complete: the " + str(HULL_VARIANTS[id]["n"]) + " is now sold in your shipyards."
# the way you beat him last time, from that battle's usage (what he remembers and says)
func hunterBeatOf(usage, evasive: bool) -> Variant:
	if not jt(usage): return null
	var k = usage["kind"] if usage.get("kind") is Dictionary else {}
	var c = {"lance": float(z0(k.get("lance"))), "torp": float(z0(k.get("torp"))) * 2, "sq": float(z0(k.get("sq"))), "battery": float(z0(k.get("battery"))),
		"ram": float(z0(usage.get("ram"))) * 3, "evasive": 8.0 if evasive else 0.0}
	var top = ssort(c.keys(), func(a, b): return c[b] - c[a])[0]
	return top if c[top] > 0 else null
# what a finished battle teaches him (counted into RUN.hunter.seen; read at the next sector)
func hunterLearn(usage, evadedShare) -> void:
	var N = hunterActive()
	if not jt(N) or not jt(usage): return
	if not (N.get("seen") is Dictionary): N["seen"] = {}
	var s = N["seen"]; var k = usage["kind"] if usage.get("kind") is Dictionary else {}
	for x in ["lance", "torp", "battery"]: s[x] = float(z0(s.get(x))) + float(z0(k.get(x)))
	s["ion"] = float(z0(s.get("ion"))) + float(z0(usage.get("ion"))); s["sq"] = float(z0(s.get("sq"))) + float(z0(k.get("sq")))
	s["ram"] = float(z0(s.get("ram"))) + float(z0(usage.get("ram")))
	var fire = usage.get("fire") if usage.get("fire") is Dictionary else null
	var br = (float(z0(fire.get("Port flank"))) + float(z0(fire.get("Starboard flank"))) + float(z0(fire.get("Port broadside"))) + float(z0(fire.get("Starboard broadside")))) if jt(fire) else 0.0
	s["broad"] = float(z0(s.get("broad"))) + br; s["evaded"] = float(z0(s.get("evaded"))) + float(z0(evadedShare))
# ---------- B4 faction campaign verbs ----------
func verbFor() -> Variant:
	if RUN == null: return null
	return FAC_VERBS[RUN["fac"]] if FAC_VERBS.has(RUN["fac"]) else null
func verbFree(V) -> bool: return jt(V) and jt(V.get("free")) and flagIs(V["free"], V.get("freeK"))   # R1 (EVT-1): only the choices freeK names
# Keep the first graft on ties. Unknown ids cannot be named or spent.
func gorgeGraftIndex(hold: Array) -> int:
	var best := -1
	var lowest := INF
	for i in hold.size():
		var cost := float(MODULES.get(hold[i], {}).get("cost", INF))
		if cost < lowest:
			best = i
			lowest = cost
	return best
func verbCanUse() -> bool:
	var V = verbFor()
	if not jt(V) or float(z0(RUN.get("verbUsed"))) >= float(RUN["sector"]): return false
	if verbFree(V): return true
	var c = V["cost"] if V.get("cost") is Dictionary else {}
	if jt(c.get("cred")) and float(RUN["credits"]) < float(c["cred"]): return false
	if jt(c.get("mod")) and gorgeGraftIndex(RUN["inventory"]) < 0: return false
	if jt(c.get("xp")):
		var f = flagshipOf()
		if f == null and RUN["fleet"].size() > 0: f = RUN["fleet"][0]
		if f == null or float(f["cap"]["xp"]) < float(c["xp"]): return false
	return true
func verbCostText(V) -> String:
	if verbFree(V): return "Free (" + str(V["freeD"]) + ")"
	var c = V["cost"] if V.get("cost") is Dictionary else {}; var p = []
	if jt(c.get("cred")): p.append(numstr(c["cred"]) + " " + hullWord())
	if jt(c.get("mod")):
		var hold: Array = RUN["inventory"] if RUN != null else []
		var idx := gorgeGraftIndex(hold)
		p.append((modName(hold[idx]) if idx >= 0 else "a graft") + " from the hold")
	if jt(c.get("xp")): p.append(numstr(c["xp"]) + " experience from your flagship captain")
	return ("Costs " + ", ".join(PackedStringArray(p))) if p.size() > 0 else "No cost"
# apply the verb now; next-battle verbs wait in RUN.verbNext until battleScreen hands them to the fight
func useVerb() -> Variant:
	var V = verbFor()
	if not verbCanUse(): return null
	var free = verbFree(V); var c = V["cost"] if V.get("cost") is Dictionary else {}; var out = []
	if not free:
		if jt(c.get("cred")): RUN["credits"] = float(RUN["credits"]) - float(c["cred"])
		if jt(c.get("mod")):
			var hold: Array = RUN["inventory"]
			out.append("The " + modName(hold.pop_at(gorgeGraftIndex(hold))) + " is consumed.")
		if jt(c.get("xp")):
			var f = flagshipOf()
			if f == null: f = RUN["fleet"][0]
			f["cap"]["xp"] = max(float(z0(RANK_XP[int(f["cap"]["rank"])])), float(f["cap"]["xp"]) - float(c["xp"]))
	RUN["verbUsed"] = RUN["sector"]
	if not (RUN.get("flags") is Dictionary): RUN["flags"] = {}
	RUN["flags"]["verb_" + str(V["id"])] = float(z0(RUN["flags"].get("verb_" + str(V["id"])))) + 1
	if jt(V.get("next")):
		RUN["verbNext"] = V["id"]; out.append(str(V["n"]) + ": " + str(V["d"]))
	if V["id"] == "shake":
		var g = 30.0 + 10.0 * float(z0(RUN["flags"].get("greed"))); RUN["credits"] = float(RUN["credits"]) + g; out.append("+" + numstr(g) + " credits.")
		var m = hunterClockAdd(1)
		if m != "": out.append(m)
		RUN["flags"]["greed"] = float(z0(RUN["flags"].get("greed"))) + 1
	if V["id"] == "gorge":
		var fr = 0.3 if RUN["flags"].get("spawn") == "feed" else 0.2
		for s in RUN["fleet"]:
			var d = derive(s); s["hp"] = min(float(d["maxHp"]), float(s["hp"]) + jsround(float(d["maxHp"]) * fr))
		out.append("Every ship regrows " + pct(fr) + " of its hull.")
	return out
func ACT_factionVerb() -> void:
	var lines = useVerb()
	if lines == null: return
	saveRun()
	if page.get("kind") == "fleet" and page["data"].get("back") == "shipyard":
		fleetScreen("shipyard")
	else:
		mapScreen()
	toast(" ".join(PackedStringArray(lines)))
# ---------- B4 wing veterancy (kept on the carrier ship between battles) ----------
func wingPerkTarget() -> Variant:
	var best = null
	for ship in RUN["fleet"]:
		var hull = HULLS[ship["tpl"]]
		if not jt(hull.get("hangar")): continue
		var vet = ship.get("wingVet")
		if vet is Dictionary and vet.get("perks", []).size() >= 3: continue
		if best == null or float(hull["cp"]) > float(HULLS[best["tpl"]]["cp"]): best = ship
	return best

func wingPerkGrant(ship, id = null) -> Variant:
	if not (ship.get("wingVet") is Dictionary): ship["wingVet"] = {"kills": 0, "perks": []}
	var v = ship["wingVet"]
	if v["perks"].size() >= 3: return null
	var pool = WING_PERKS.keys().filter(func(k): return not v["perks"].has(k))
	if not jt(id) and hasBoon("L_hunger") and pool.size() > 1: pool.erase("reserve")
	var got = id if (jt(id) and pool.has(id)) else pick(pool)
	v["perks"].append(got); return got
func wingHonors(ship) -> String:
	if not jt(HULLS[ship["tpl"]].get("hangar")) and not (RUN != null and RUN.get("aspect") == "hive" and ship["uid"] == RUN.get("flagUid")): return ""
	var vet = or_(ship.get("wingVet"), {})
	var perks = vet.get("perks", [])
	var line = "Wing honors: " + numstr(vet.get("kills", 0)) + " kills"
	if perks.size() < WING_XP.size(): line += ", next at " + numstr(WING_XP[perks.size()])
	for id in perks:
		if WING_PERKS.has(id): line += "\n" + str(WING_PERKS[id]["n"]) + ": " + str(WING_PERKS[id]["d"])
	return line

# wing kills earn perks at WING_XP thresholds; returns the perks gained
func wingVetAfter(ship, kills) -> Array:
	if not (ship.get("wingVet") is Dictionary): ship["wingVet"] = {"kills": 0, "perks": []}
	var v = ship["wingVet"]; v["kills"] = float(v["kills"]) + float(kills); var out = []
	while v["perks"].size() < 3 and float(v["kills"]) >= float(WING_XP[v["perks"].size()]):
		var g = wingPerkGrant(ship)
		if g == null: break
		out.append(g)
	return out
func randShip() -> Variant: return pick(RUN["fleet"])
func _noop() -> void: pass
func _pop_rand_mod(sh, got: Array) -> void: got.append(sh["mods"].pop_at(int(floor(rnd() * sh["mods"].size()))))
func _fitted_ships() -> Array:
	return RUN["fleet"].filter(func(s): return s["mods"].size() > 0)

func refitTradePreview(cost := 0.0, option: Dictionary = {}) -> Dictionary:
	var price := numstr(cost) + " " + hullWord()
	if not _fitted_ships().is_empty():
		var chip := "-1 fitted graft" if _is_chorus() else "-1 fitted refit"
		if cost > 0.0:
			# The card describes the fitted trade. Only a spare or an empty hold changes its terms.
			return {"label": option.get("display", "Trade biomass and a graft" if _is_chorus() else "Trade credits and a refit"),
				"detail": option.get("s", "Shed " + price + " and one random fitted graft." if _is_chorus() else "Pay " + price + " and give up one random fitted refit."), "chip": chip}
		return {"label": "Drop a graft to snag the decoy" if _is_chorus() else "Trade a fitted refit for salvage",
			"detail": "One random fitted graft tears free." if _is_chorus() else "Give up one random fitted refit.", "chip": chip}
	if not RUN["inventory"].is_empty():
		var item := modName(RUN["inventory"][0])
		if cost > 0.0:
			return {"label": "Shed biomass and a spare graft" if _is_chorus() else "Trade credits and a spare refit",
				"detail": (("Shed " + price + " and ") if _is_chorus() else ("Pay " + price + " and give up ")) + item + " from the hold.", "chip": "-1 from hold"}
		return {"label": "Drop a spare graft to snag the decoy" if _is_chorus() else "Trade a spare refit for salvage",
			"detail": ("Shed " if _is_chorus() else "Give up ") + item + " from the hold.", "chip": "-1 from hold"}
	if cost > 0.0:
		return {"label": "Spend biomass to catch the pod" if _is_chorus() else "Buy the keeper's salvage",
			"detail": "Spend " + price + " to reel in the pod." if _is_chorus() else "The keeper will take " + price + " for the salvage.", "chip": ""}
	return {"label": "Recover the decoy" if _is_chorus() else "Accept the keeper's gift",
		"detail": "Catch the pod without shedding a graft." if _is_chorus() else "The keeper offers the salvage for free.", "chip": "No cost"}

func _nominal_hit(ship, fraction) -> float:
	return jsround(float(derive(ship)["maxHp"]) * float(fraction))

func _damage_ship(ship, fraction) -> float:
	return _apply_hit(ship, _nominal_hit(ship, fraction))

func _apply_hit(ship, hit: float) -> float:
	var before := float(ship["hp"])
	ship["hp"] = max(1.0, before - hit)
	return before - float(ship["hp"])

func _damage_fleet(fraction) -> Dictionary:
	var lost := 0.0
	var nominal := 0.0
	for ship in RUN["fleet"]:
		var hit := _nominal_hit(ship, fraction)
		nominal += hit
		lost += _apply_hit(ship, hit)
	return {"lost": lost, "nominal": nominal}

func _fleet_loss_line(lost: float) -> String:
	return ("Bio-fleet loses " if _is_chorus() else "Fleet loses ") + numstr(lost) + (" carapace in total." if _is_chorus() else " hull in total.")

func _restore_fleet(rate: float) -> String:
	return _restored_line(_heal_fleet(rate))
func _heal_fleet(rate: float) -> float:   # the hull points really restored, after each ship's cap
	var restored := 0.0
	for ship in RUN["fleet"]:
		var before := float(ship["hp"])
		var cap := float(derive(ship)["maxHp"])
		ship["hp"] = min(cap, before + jsround(cap * rate))
		if rate >= 1.0: _set_hull_debt(ship, 0.0)
		restored += float(ship["hp"]) - before
	return restored
func _restored_line(restored: float) -> String:
	return ("Regrowth: +" + numstr(restored) + " carapace across the bio-fleet.") if _is_chorus() else ("Field repairs: +" + numstr(restored) + " hull across the fleet.")

func applyOutcome(r) -> Array:
	var out = []
	if r is String and r == "derelictProbe":
		if rnd() < 0.6:
			var m = randomModule(); RUN["inventory"].append(m); _add_currency(40.0)
			out.append(("Spore-borers return with a " + modName(m) + " and 40 biomass.") if _is_chorus() else ("Your salvage drones return with a " + modName(m) + " and 40 credits in spoils."))
		else:
			var s = randShip(); var dm := _damage_ship(s, 0.25); _add_currency(20.0)
			out.append(("Something woke inside. " + str(s["name"]) + " takes " + numstr(dm) + " carapace damage pulling back. You pull 20 biomass.") if _is_chorus() else ("Something was awake. " + str(s["name"]) + " takes " + numstr(dm) + " hull damage covering the retreat. You pull 20 credits in spoils."))
		return out
	if not (r is Dictionary): r = {}
	if intelPurchaseBlocked(r): return [INTEL_EXHAUSTED]
	# Resolve the price against the original inventory. Keep it out of the replacement draw.
	var payment := -1
	if jt(r.get("payRelic")) and not RUN["relics"].is_empty():
		if r.get("payRelicAt") != null: payment = int(r["payRelicAt"])
		if payment < 0 or payment >= RUN["relics"].size(): payment = RUN["relics"].size() - 1
	var eff_cost := _outcome_cost(r)
	if eff_cost > 0.0: hullPay(eff_cost)
	if jt(r.get("cred")):
		_add_currency(float(r["cred"])); out.append("+" + numstr(r["cred"]) + " " + hullWord() + ".")
	if jt(r.get("xp")):
		for s in RUN["fleet"]: addXp(s, r["xp"])
		if RUN["fac"] in ["chorus", "eclipse"]:
			out.append("+" + numstr(r["xp"]) + (" experience per bio-ship." if _is_chorus() else " experience per ship."))
		else:
			out.append("Every captain gains " + numstr(r["xp"]) + " experience.")
	if jt(r.get("xpLow")):
		var s = ssort(RUN["fleet"].duplicate(), func(a, b): return float(a["cap"]["xp"]) - float(b["cap"]["xp"]))[0]
		addXp(s, r["xpLow"]); out.append(str(s["cap"]["full_name"]) + " of the " + str(s["name"]) + " gains " + numstr(r["xpLow"]) + " experience.")
	if jt(r.get("loseMod")):
		var withMod = _fitted_ships()
		if withMod.size() > 0:
			var s = pick(withMod); var got = []
			changeShip(s, _pop_rand_mod.bind(got))
			out.append(ship_with_article(s["name"], true) + " gives up its " + modName(got[0]) + ".")
		elif RUN["inventory"].size() > 0:
			var m = RUN["inventory"].pop_at(0); out.append("You hand over the " + modName(m) + " from the hold.")
		elif eff_cost > 0.0:
			out.append("We spend " + numstr(eff_cost) + " biomass to catch the pod." if _is_chorus() else "You pay " + numstr(eff_cost) + " credits for the keeper's salvage.")
		elif _is_chorus(): out.append("We pull the decoy pod into our sacs without losing a graft.")
		else: out.append("You have no refits to give. The Glasswright keeper pulses warm amber and gifts the hardware anyway.")
	if jt(r.get("relic")):
		var rl = randomRelic()
		if rl != null:
			addRelic(rl); changeFleet(_noop); out.append("Salvage gained: " + relicName(rl) + ". " + relicDesc(rl))
		else:
			_add_currency(80.0); out.append("No salvage left to find. +80 " + hullWord() + " instead.")
	if jt(r.get("dmgOne")):
		var s = randShip(); var dm := _damage_ship(s, r["dmgOne"])
		out.append(ship_with_article(s["name"], true) + " takes " + numstr(dm) + (" carapace damage." if _is_chorus() else " hull damage."))
	if jt(r.get("dmgAll")): out.append(_fleet_loss_line(_damage_fleet(r["dmgAll"]).lost))
	if jt(r.get("ship")):
		var tp = equivHull(r["ship"], RUN["fac"])
		if fleetCP() + float(HULLS[tp]["cp"]) <= commandCap():
			var s = newShip(tp, r.get("vet")); RUN["fleet"].append(s)
			out.append(ship_with_article(s["name"], true) + (" joins the bio-fleet under " if _is_chorus() else " joins the fleet under ") + rankName(s["cap"]) + " " + str(s["cap"]["full_name"]) + ".")
		else:
			_add_currency(eff_cost); out.append(("No command points for this bio-ship." if _is_chorus() else "You don’t have the command points to add this ship.") + ((" Your biomass is returned." if _is_chorus() else " Your credits are returned.") if eff_cost > 0.0 else ""))
	var upgraded_uid = null   # R1 (TXT-2, Codex PR #1): the shipwright's repair goes to the next most damaged ship, not back to the one he upgraded
	if jt(r.get("upgradeOne")):
		var s = ssort(RUN["fleet"].duplicate(), func(a, b): return float(a["hp"]) / float(derive(a)["maxHp"]) - float(b["hp"]) / float(derive(b)["maxHp"]))[0]
		upgraded_uid = s["uid"]
		changeShip(s, _mk_up3)
		s["hp"] = derive(s)["maxHp"]; _set_hull_debt(s, 0.0)
		out.append(ship_with_article(s["name"], true) + (" regrows its carapace and hardens to Mk " if _is_chorus() else " leaves the forge fully repaired at Mk ") + roman(s["mk"]) + ".")
	if jt(r.get("healAll")):
		out.append(_restore_fleet(float(r["healAll"])))
	if jt(r.get("gamble")):
		if rnd() < 0.5:
			out.append("Luck holds. " + _restore_fleet(0.3))
		else: out.append("Nothing answers except static across the empty berth.")
	if jt(r.get("mod")):
		var m = randomModule(); RUN["inventory"].append(m); out.append("Found: " + modName(m) + ". It’s in the hold.")
	if jt(r.get("ambush")): RUN["ambush"] = true
	# B4 outcome kinds: more currencies and the Hunter
	if jt(r.get("payMod")):
		if RUN["inventory"].size() > 0:
			var m = RUN["inventory"].pop_at(0); out.append("The " + modName(m) + " from the hold is used up.")
	if jt(r.get("payXp")):
		var f = flagshipOf()
		if f == null and RUN["fleet"].size() > 0: f = RUN["fleet"][0]
		if f != null:
			var before := float(f["cap"]["xp"])
			f["cap"]["xp"] = max(float(z0(RANK_XP[int(f["cap"]["rank"])])), before - float(r["payXp"]))
			out.append(str(f["cap"]["full_name"]) + " loses " + numstr(before - float(f["cap"]["xp"])) + " experience.")
	if payment >= 0:
		var rl = RUN["relics"].pop_at(payment); changeFleet(_noop); out.append("You give up " + relicName(rl) + ".")
		if rl in ["ledger2", "b_mandate"]: _warn_over_command_limit(out)
	if jt(r.get("repairOne")):
		var cands = RUN["fleet"]
		if jt(upgraded_uid) and cands.size() > 1: cands = cands.filter(func(sh): return sh.get("uid") != upgraded_uid)
		var srt = ssort(cands.duplicate(), func(a, b): return float(a["hp"]) / float(derive(a)["maxHp"]) - float(b["hp"]) / float(derive(b)["maxHp"]))
		var s = srt[0] if srt.size() > 0 else null
		if s != null:
			s["hp"] = derive(s)["maxHp"]; _set_hull_debt(s, 0.0)
			out.append(ship_with_article(s["name"], true) + (" regrows its full carapace." if _is_chorus() else " is fully repaired."))
	if jt(r.get("dmgBig")):
		var srt = ssort(RUN["fleet"].duplicate(), func(a, b): return float(or_(HULLS[b["tpl"]].get("cp"), 1)) - float(or_(HULLS[a["tpl"]].get("cp"), 1)))
		if srt.size() > 0:
			var s = srt[0]; var dm := _damage_ship(s, r["dmgBig"])
			out.append(ship_with_article(s["name"], true) + " takes " + numstr(dm) + (" carapace damage." if _is_chorus() else " hull damage."))
	if jt(r.get("xpTop")):
		var srt = ssort(RUN["fleet"].duplicate(), func(a, b): return float(b["cap"]["xp"]) - float(a["cap"]["xp"]))
		if srt.size() > 0:
			var s = srt[0]; addXp(s, r["xpTop"]); out.append(str(s["cap"]["full_name"]) + " of the " + str(s["name"]) + " gains " + numstr(r["xpTop"]) + " experience.")
	if jt(r.get("modId")) and MODULES.has(r["modId"]):
		RUN["inventory"].append(r["modId"]); out.append("Found: " + modName(r["modId"]) + ". It’s in the hold.")
	if jt(r.get("shipRaw")) and HULLS.has(r["shipRaw"]):
		if fleetCP() + float(or_(HULLS[r["shipRaw"]].get("cp"), 1)) <= commandCap():
			var s = newShip(r["shipRaw"], r.get("vet")); RUN["fleet"].append(s)
			out.append(ship_with_article(s["name"], true) + " joins the fleet under " + rankName(s["cap"]) + " " + str(s["cap"]["full_name"]) + ".")
		else:
			_add_currency(40.0); out.append("No command points to add this ship. " + ("You digest the hull for +40 biomass." if _is_chorus() else "You sell the berth for 40 credits."))
	if jt(r.get("wingPerk")):
		var carrier = wingPerkTarget()
		if carrier != null:
			var got = wingPerkGrant(carrier)
			out.append(ship_with_article(carrier["name"], true) + "’s wings gain a veteran perk: " + str(WING_PERKS[got]["n"]) + ".")
	if jt(r.get("hunterIntel")):
		var w = hunterReveal()
		var entry = BattleAPI.hunter_entry(HUNTER_WEAK, w, hunterRead()["fac"]) if w != null else null
		out.append(("Hunter weakness revealed: " + str(entry["n"]) + ". " + str(entry["d"])) if entry is Dictionary else (("Hunter weakness revealed: " + str(w) + ".") if w != null else "You learn nothing new about the enemy commander."))
	if jt(r.get("hunterClock")):
		var before_clk := hunterClockGet()
		var m2 = hunterClockAdd(r["hunterClock"])
		if m2 != "": out.append(m2)
		elif float(r["hunterClock"]) < 0:
			var delta := before_clk - hunterClockGet()
			if delta > 0.0:
				out.append("Hunter clock cooled by -" + numstr(delta) + ".")
			else:
				out.append("Hunter clock stays at 0.")
	if jt(r.get("power")) or jt(r.get("syncDown")) or jt(r.get("dmgPctUp")) or jt(r.get("dmgPctDown")):
		RUN["storyNext"] = _story_modifiers(r, or_(RUN.get("storyNext"), {}))
		if jt(r.get("power")):
			out.append("Flagship weapon damage +25% for the next battle only.")
		if jt(r.get("syncDown")):
			out.append("Next battle: Synchronized fire is off in round 1 and returns in round 2.")
		if jt(r.get("dmgPctUp")) or jt(r.get("dmgPctDown")):
			out.append("Fleet damage " + ("+10%" if jt(r.get("dmgPctUp")) else "-10%") + " for the next battle only.")
	if jt(r.get("core")):
		var p = TB.BEAT3_REWARDS.core.get(RUN["fac"])
		if p != null and RUN.get("eatenCore") != null and RUN["eatenCore"] == p:   # issue 1384: an eaten core offers nothing, so another patron speaks (campaign_run.js Beat 3)
			var alt = null
			for q in or_(RUN.get("patrons"), []):
				if q != p:
					alt = q; break
			if alt != null: p = alt
		if p != null:
			RUN["reward"] = {"kind": "story", "rw": {"k": "boon", "p": p}, "stage": "pick", "relics": [], "wrecks": [], "boonOffer": null, "modOffer": null}
			out.append("1 free protocol offer from " + str(PATRONS[p]["short"]) + ". Choose 1 protocol.")
	if r.get("queue") is Dictionary:
		_queue_event(r["queue"])
		var qstops := maxi(1, int(or_(r["queue"].get("afterStops"), 1)))
		var stop_w := "stop" if qstops == 1 else "stops"
		out.append(("The trail wakes in " + str(qstops) + " " + stop_w + ".") if _is_chorus() else ("Follow-up arrives in " + str(qstops) + " " + stop_w + "."))
	if out.size() == 0 and not jt(r.get("fight")): out.append("You move on.")
	return out

func _story_modifiers(outcome: Dictionary, mods: Dictionary) -> Dictionary:
	for k in ["power", "syncDown"]:
		if jt(outcome.get(k)): mods[k] = true
	if jt(outcome.get("dmgPctUp")) or jt(outcome.get("dmgPctDown")):
		mods["dmgPct"] = float(z0(mods.get("dmgPct"))) + float(TB.BEAT3_REWARDS.dmgPct) * ((1 if jt(outcome.get("dmgPctUp")) else 0) - (1 if jt(outcome.get("dmgPctDown")) else 0))
	return mods

func _restore_legacy_story_modifier() -> void:
	# Issue 1338: a spent buff cannot be told from an erased one, so only a save from before storyGuard is repaired, and only once
	var legacy = RUN.get("storyLegacy") == true
	RUN.erase("storyLegacy")
	if not legacy or jt(RUN.get("storyNext")) or int(RUN["sector"]) != 3: return
	# The old mid-battle checkpoint erased the modifier but retained the story choice.
	var beat = TB.STORY_BEAT3[RUN["fac"]]
	var choice = _id_text(RUN["flags"].get(beat["id"], ""))
	var old_o = beat.get("legacy_o", beat["o"])   # issue 1990: a numbered choice names one of the options that played before
	if not choice.is_valid_int() or int(choice) < 0 or int(choice) >= old_o.size(): return
	var mods = _story_modifiers(old_o[int(choice)]["r"], {})
	if not mods.is_empty(): RUN["storyNext"] = mods
# Only a story host queues an early card. Save its identity, never executable outcomes.
func has_arc_source() -> bool:
	return arc_source is Callable and arc_source.is_valid()

func bind_story_arcs(story) -> void:
	arc_source = story.arc_beat
	arc_chose_cb = story.arc_chose
	arc_end_cb = story.arc_end
	if page.get("kind") == "map" and modal_d == null:
		_show_pending_arc()

func _early_arc() -> Dictionary:
	if not arcs_on or not has_arc_source() or RUN == null: return {}
	var beat := int(RUN["sector"])
	if beat not in [1, 2] or _arc_played(beat): return {}
	var card = arc_source.call(beat)
	if not (card is Dictionary) or not (card.get("o") is Array) or card["o"].is_empty(): return {}
	return card

func _prepare_arc() -> void:
	var card := _early_arc()
	if not card.is_empty():
		cur_event = card
		RUN["pendingArc"] = {"beat": RUN["sector"], "variant": card.get("variant", "")}

func _arc_after(md) -> bool:
	if md == null or not (md.get("kind") in ["intro", "sector"]): return false
	return _show_pending_arc(cur_event)

func _show_pending_arc(prepared = null) -> bool:
	if RUN == null or not RUN.has("pendingArc"): return false
	if not has_arc_source(): return false
	var card = prepared if prepared is Dictionary else _early_arc()
	if card.is_empty():
		RUN.erase("pendingArc")
		mapScreen()
		return false
	cur_event = card.duplicate(false); cur_event["arc"] = true
	var acts = []
	for i in range(cur_event["o"].size()):
		A(acts, "eventChoice", i, eventOptOk(cur_event["o"][i]))
	show_modal("event", {"ev": cur_event}, acts)
	return true
func _arc_choice(o, i: int) -> void:   # an arc card's choice: its outcome and flags, no map node is completed
	var r = o["r"] if o.get("r") is Dictionary else {}
	RUN.erase("pendingArc")
	var lines = applyBeat3Outcome(r) if cur_event.get("beat") == 3 else applyOutcome(r)
	var k = str(o["k"]) if jt(o.get("k")) else str(i)
	var out = cur_event.get("outs", {}).get(k, "") if cur_event.get("outs") is Dictionary else ""
	if str(out) != "": lines.insert(0, str(out))
	if lines.has("You move on."): lines.erase("You move on.")
	if arc_chose_cb is Callable and (arc_chose_cb as Callable).is_valid(): arc_chose_cb.call(cur_event, k)
	saveRun(); mapScreen()
	var acts = []; A(acts, "storyCore" if RUN.get("reward") != null and RUN["reward"].get("kind") == "story" else "closeModal")
	show_modal("event_result", {"ev": cur_event, "lines": lines}, acts)
func _arc_played(beat: int) -> bool:
	if RUN == null or not (RUN.get("flags") is Dictionary): return false
	if beat == 3 and RUN["flags"].has(TB.STORY_BEAT3[RUN["fac"]]["id"]): return true
	var pre = "arc_" + FactionIds.stem(RUN["fac"]) + "_" + str(beat)   # R590: saved arc flags keep the stem (story/arc.gd)
	for k in RUN["flags"].keys():
		if str(k).begins_with(pre): return true
	return false
func ACT_eventChoice(a: String) -> void:
	if modal_d == null or cur_event == null or modal_d["kind"] not in ["event", "relic_pick"]: return
	if not modal_d["acts"].any(func(action): return action == ["eventChoice", a, 1]): return
	var parts := a.split(":")
	var i = int(parts[0])
	var j := int(parts[1]) if parts.size() > 1 else -1
	var o = cur_event["o"][i] if (i >= 0 and i < cur_event["o"].size()) else null
	if o == null or not eventOptOk(o): return
	var paying: bool = o.get("r") is Dictionary and jt(o["r"].get("payRelic"))
	if paying and RUN["relics"].size() > 1 and not (j >= 0 and j < RUN["relics"].size()):
		relic_pick_modal(i); return   # issue 1449: pick the salvage first
	eventFlags(cur_event, o, i)
	if paying and j >= 0:   # the salvage the player picked is the piece spent (arc cards too: Artoo audit, PR 2020)
		o = o.duplicate(); o["r"] = o["r"].duplicate(); o["r"]["payRelicAt"] = j
	if jt(cur_event.get("arc")):
		_arc_choice(o, i); cur_event = null; return
	var event = cur_event
	cur_event = null
	var r = o["r"]
	var n = findNode(RUN["curNode"]) if RUN.get("curNode") != null else null
	var is_queued := n != null and n.get("queuedEv") is Dictionary and str(n["queuedEv"].get("evId", "")) == str(event.get("id", ""))
	if r is Dictionary and jt(r.get("fight")):
		if is_queued:
			n["queuedEv"]["evFight"] = or_(o.get("k"), str(i))
			saveRun()
			var qcfg := _event_battle_cfg(n, r)
			qcfg["queuedFollowup"] = true
			if n["queuedEv"].get("seed") != null: qcfg["seed"] = float(n["queuedEv"]["seed"])
			close_modal(); battleScreen(qcfg); return
		if n != null: n["evFight"] = or_(o.get("k"), str(i))   # issue 1628
		if n != null and jt(n.get("hunterCleared")): saveRun()
		close_modal(); battleScreen(_event_battle_cfg(n, r)); return
	var lines = applyOutcome(r)
	if is_queued:
		n.erase("queuedEv")
		n["queuedPendingStop"] = true
		saveRun()
		mapScreen()
		var acts = []; A(acts, "closeModal")
		show_modal("event_result", {"ev": event, "lines": lines, "resumeStop": true}, acts)
		return
	completeNode(); mapScreen()
	var acts = []; A(acts, "closeModal")
	show_modal("event_result", {"ev": event, "lines": lines}, acts)

func _event_battle_cfg(n: Dictionary, outcome: Dictionary) -> Dictionary:
	var cfg := {"kind": "elite", "fac": outcome["fight"], "col": float(n["col"]) + 1, "node": n["id"], "eventRelic": true}
	if str(outcome.get("fightGrade", "")) == "boss":
		var weakened := eventFightWeakened(outcome)
		cfg["fightGrade"] = "boss"
		cfg["budgetMult"] = 0.85 if weakened else 1.35
		cfg["col"] = float(n["col"]) if weakened else float(n["col"]) + 2.0
		if weakened: cfg["vaultSilenced"] = true
	if jt(outcome.get("winCred")): cfg["winCred"] = float(outcome["winCred"])
	if jt(outcome.get("winMod")): cfg["winMod"] = int(outcome["winMod"])
	if outcome.get("winQueue") is Dictionary: cfg["winQueue"] = (outcome["winQueue"] as Dictionary).duplicate(true)
	return cfg

# Approved beat 3 content shares the browser table and existing event screens.
func beat3Text(t: String) -> String:
	return t.replace("{rival}", hunterFull() if hunterFull() != "" else "the enemy commander")
# Issue 1990: the outlines.md beat 3 choices read the beat 1 and 2 story flags (RUN.flags, written by the arc cards).
# A condition uses the arc.gd syntax: terms joined by "&" must all hold, a term lists alternatives with "|", "!" negates;
# the only atom is flag:<name> (a story flag, or the key of the beat 3 choice taken). An option whose "if" fails is not offered; a callback line whose "if" fails is not shown.
# With no story flag set (arcs_on false, or a host without arc cards), each card offers only its plain choices (the fallback).
func beat3Cond(c, run = null) -> bool:
	var src = run if run != null else RUN
	var flags = src.get("flags") if src is Dictionary else null
	if not (flags is Dictionary): flags = {}
	if not (c is String) or c == "": return true
	for term: String in c.split("&"):
		var any := false
		for alt: String in term.split("|"):
			var a: String = alt.strip_edges(); var neg: bool = a.begins_with("!")
			if neg: a = a.substr(1).strip_edges()
			# flag:<name> holds when that story flag is set, or when a beat 3 choice keyed <name> was taken (the card writes
			# RUN.flags[<card id>] = <choice key>; Artoo on PR 2355: a RUN_ENDING path must see vs_bought, old saves too)
			var name: String = a.substr(5)
			var v: bool = a.begins_with("flag:") and (flags.get(name) != null or flags.values().has(name))
			if v != neg:
				any = true; break
		if not any: return false
	return true
const BEAT3_CALLBACKS := 2   # at most two earlier choices are read back on one card (outlines.md, How an arc works)
func beat3Card() -> Dictionary:
	if RUN == null or float(RUN["sector"]) != 3: return {}
	var row: Dictionary = TB.STORY_BEAT3[RUN["fac"]]
	if RUN.get("flags", {}).has(row["id"]): return {}
	var ev = row.duplicate(true)
	ev.erase("legacy_o"); ev.erase("callbacks"); ev.erase("lines_if")
	ev["arc"] = true; ev["beat"] = 3
	var text = []
	for cb in row.get("callbacks", []):
		if text.size() < BEAT3_CALLBACKS and beat3Cond(cb.get("if")): text.append(cb["t"])
	# Neon story pass, Nov 29 2026: a row may hold lines_if {if, lines}; when its condition holds, those spoken lines replace
	# the row's lines (the Chorus card when Hunger silenced Memory has no Memory voice and no two-throat choice).
	var spoken = row["lines"]
	if row.get("lines_if") is Dictionary and beat3Cond(row["lines_if"].get("if")): spoken = row["lines_if"]["lines"]
	text.append_array(spoken)
	text.append(row["spotlights"].get(RUN["admiral"], ""))
	ev["b"] = "\n\n".join(PackedStringArray(text.filter(func(t): return str(t) != "").map(func(t): return beat3Text(t))))
	ev["o"] = []; ev["outs"] = {}; ev["labels"] = {}
	for i in range(row["o"].size()):
		var o: Dictionary = row["o"][i].duplicate(true)
		if not beat3Cond(o.get("if")): continue
		if o.get("alt") is Dictionary and beat3Cond(o["alt"].get("if")):
			for key in ["t", "s", "tx"]:
				if o["alt"].has(key): o[key] = o["alt"][key]
		o.erase("alt")
		if o.get("lock") is Dictionary and beat3Cond(o["lock"].get("if")):   # shown blue and closed, with the earlier choice that closed it
			o["need"] = {"lock": true, "say": str(o["lock"].get("need", "an earlier choice"))}
		o.erase("lock")
		var k := str(o["k"]) if jt(o.get("k")) else str(i)
		o["k"] = k; o["l"] = beat3Text(str(o["t"])); o["s"] = beat3Text(str(or_(o.get("s"), "")))
		ev["o"].append(o)
		ev["outs"][k] = beat3Text(o["tx"]); ev["labels"][k] = o["l"]
	return ev
func showBeat3() -> bool:
	var ev = beat3Card()
	if ev.is_empty(): return false
	cur_event = ev
	var acts = []
	for i in range(ev["o"].size()): A(acts, "eventChoice", i, eventOptOk(ev["o"][i]))
	show_modal("event", {"ev": ev}, acts)
	return true
# Issue 1990: the short ending for the run's faction goal, shown on the end-of-run page beside WIN_TITLE ("" when abandoned).
# A row may hold "paths": [{if, win?, loss?}]; the first whose "if" holds for the run's story flags (beat3Cond) replaces that
# ending, so an arc choice can change how the run ends (PR 2020 review: the Chorus win when Hunger silenced Memory).
func runEnding(run, won: bool, abandoned := false) -> String:
	if abandoned or not (run is Dictionary): return ""
	if not won and int(run.get("sector", 3)) < 3:
		return "The last cluster falls silent. Far ahead, the Hollow Sun still feeds." if run.get("fac") == "chorus" else "The expedition ends here. Far ahead, the Hollow Sun still feeds."
	var row = TB.get("RUN_ENDING", {}).get(run.get("fac"), {})
	if not (row is Dictionary): return ""
	var key := "win" if won else "loss"
	for p in row.get("paths", []):
		if p is Dictionary and p.has(key) and beat3Cond(p.get("if"), run): return str(p[key])
	return str(row.get(key, ""))
# Offer the choice before entering a node until the Chorus eats a core or refuses.
func showCoreEatOffer() -> bool:
	if not coreEatDue(): return false
	var cores = coreEatEligible()
	var acts = []
	for p in cores: A(acts, "eatCore", p)
	A(acts, "refuseCoreEat")
	show_modal("eatCore", {"cores": cores}, acts)
	return true
func ACT_eatCore(p: String) -> void:
	if not applyEatCore(p): return
	tel("core_eat", {"p": p, "sector": RUN["sector"]})
	saveRun(); close_modal(); act("beat3")
func ACT_refuseCoreEat() -> void:
	if not refuseCoreEat(): return
	tel("core_eat_refuse", {"sector": RUN["sector"]})
	saveRun(); close_modal(); act("beat3")
func _beat3_line(run: Dictionary, key: String) -> String:
	if int(run["sector"]) != 3 or not (run.get("flags") is Dictionary): return ""
	var row: Dictionary = TB.STORY_BEAT3[run["fac"]]
	return str(row[key]) if run["flags"].get(row["id"]) != null else ""
func beat3Payoff(run: Dictionary) -> String:
	return _beat3_line(run, "learning")
func beat3Debrief() -> String:
	return _beat3_line(RUN, "debrief") if RUN != null and not jt(RUN.get("beat3DebriefSeen")) else ""
func applyBeat3Outcome(r: Dictionary) -> Array:
	var adapted = r.duplicate()
	for pair in [["credits", "cred"], ["repair", "healAll"], ["weak", "hunterIntel"], ["clock", "hunterClock"]]:
		if r.has(pair[0]): adapted[pair[1]] = r[pair[0]]
	var out = applyOutcome(adapted).filter(func(l): return l != "You move on.")
	if jt(r.get("dmgFlag")):
		var f = flagshipOf()
		if f != null:
			var dmg := _damage_ship(f, r["dmgFlag"])
			out.append(ship_with_article(f["name"], true) + " takes " + numstr(dmg) + (" carapace damage." if _is_chorus() else " hull damage."))
	return out

# ---------------- rewards ----------------
# Faction rewards for a win, including the next hull discount for Sunward losses.
func factionWinEcon(credits: float, summary: Dictionary) -> Dictionary:
	var lost = or_(summary.get("lost"), []).filter(func(l): return l is Dictionary and HULLS.has(l.get("tpl")))
	var out = {}
	if RUN["fac"] == "chorus":
		var killBio = min(float(TB["BIO_KILL"]["cap"]), float(TB["BIO_KILL"]["per"]) * float(z0(summary.get("kills"))))
		if RUN["relics"].has("ledger2"): killBio = jsround(killBio * (1.0 + float(z0(RELICS["ledger2"]["run"].get("credPct")))))   # issue 1653: the Ledger's 10% also cuts kill biomass
		out["bio"] = credits + killBio; RUN["bio"] = float(z0(RUN.get("bio"))) + out["bio"]
	else: RUN["credits"] = float(RUN["credits"]) + credits
	if RUN["fac"] == "sunward" and not lost.is_empty():
		RUN["sunwardNames"] = clampi(int(z0(RUN.get("sunwardNames"))) + lost.size(), 0, 3)
		out["hullDiscount"] = hullDiscount()
	if RUN["fac"] == "glasswrights" and lost.size() > 0:
		var CU = TB["CULLET"]; var sum = 0.0
		for l in lost: sum += float(or_(CU.get(HULLS[l["tpl"]].get("cls")), 20))
		out["cullet"] = min(float(CU["cap"]), sum); RUN["credits"] = float(RUN["credits"]) + out["cullet"]
	if RUN["fac"] == "eclipse" and lost.size() > 0:
		var best = null
		for l in lost:
			if jt(HULLS[l["tpl"]].get("boss")): continue
			if best == null or shipValue(l["tpl"]) > shipValue(best["tpl"]): best = l
		if best != null:
			RUN["cores"] = or_(RUN.get("cores"), []); RUN["cores"].append(best["tpl"]); out["core"] = best["tpl"]
	return out
# Older victory saves use this sentence as the repair marker. Present the actual
# gain live, or the effective rate if Continue only has the saved marker.
const REPAIR_REWARD := "Field repairs: every ship repairs 25% of its hull."

# Issue 4049 Package 2A: the finale pays one combined victory payoff (no renown, mastery or shadow pick). The mastery part is
# ordinary earnings, so benched admirals take their usual share of it. Kept as a one-entry table for the rewardNext contract.
const VICTORY_REWARD_ID := "victory"
const RETIRED_VICTORY_PICKS := ["renown", "mastery", "shadow"]   # the old three-way pick, kept so an older bot's claim still lands
const VICTORY_REWARDS := {
	"victory": {"n": "Victory payoff: +40 Renown and +12 Admiral Mastery XP", "d": "Renown for doctrine, hull variants and admirals; mastery for your admiral, with the usual share to the faction's benched admirals.", "ren": 40, "flown": 12},
}

static func _is_finale(run) -> bool:
	return run is Dictionary and _sector_no(run) == 3 and run.get("reward") is Dictionary \
		and str(run.reward.get("kind")) == "boss" and str(run.reward.get("stage")) == "finale"

# Issue 4690: 1, 2 or 3, or 0 when the save holds no such sector. The title asks this of a save nothing has repaired yet.
static func _sector_no(run: Dictionary) -> int:
	var sector = run.get("sector")
	if not (sector is int or sector is float): return 0
	return int(sector) if float(sector) in [1.0, 2.0, 3.0] else 0

# The loader drops a finale its profile was already paid for, so the title must not offer to continue it (issue 4477).
static func _finale_paid(run, meta) -> bool:
	var id := _norm_identity(_run_identity(run))
	return _is_finale(run) and meta is Dictionary and id != "" and _norm_identity(meta.get("lastVictoryReward")) == id

func _victory_reward() -> void:
	# Keep the victory and rewardNext contract for simulators that take the first choice.
	var acts := []
	for id in VICTORY_REWARDS: A(acts, "rewardNext", id)
	show_modal("victory", {"kind": "boss", "finale": true, "wrecks": [], "summary": RUN.reward.get("summary", {})}, acts)

# Highest sync among the run's live Cores, with the flagship's Core breaking
# ties (including fresh profiles with no sync). Lock it before any reward picks.
func strongestSyncedCore() -> String:
	var best := ""
	var paired = ASPECT_CORE.get(RUN.get("aspect"))
	for core in RUN["patrons"]:
		if core == RUN.get("eatenCore") or not PATRONS.has(core): continue
		if best == "" or favourOf(core) > favourOf(best) or (favourOf(core) == favourOf(best) and core == paired):
			best = core
	return best

# Reuse the saved pick stage. Consume the pending bonus before the first save
# so Continue cannot replay the ordinary pick or double-pay the bonus.
func _start_hunter_offer(reward: Dictionary) -> void:
	var core: String = reward["bonusBoon"]
	reward.erase("bonusBoon")
	reward.erase("rerolled")
	reward.erase("shortPaid")
	reward["stage"] = "pick"
	reward["rw"] = {"k": "boon", "p": core, "min": 1, "hunter": true}
	reward["boonOffer"] = null
	reward["modOffer"] = null
	W["rw"] = reward["rw"]
	boonStep(core, 1)

func rewardFlow(summary: Dictionary) -> void:
	var cfg = summary["cfg"]; var s = float(RUN["sector"]); var rf = runFx()
	RUN["stats"]["battles"] = float(RUN["stats"]["battles"]) + 1
	settleRegrown()   # issue 1290: a regrown ship that has fought decommissions like any other (capped since issue 1384)
	if cfg["kind"] == "elite": RUN["stats"]["elites"] = float(RUN["stats"]["elites"]) + 1
	if cfg["kind"] == "boss": RUN["stats"]["bosses"] = float(RUN["stats"]["bosses"]) + 1
	if cfg["kind"] == "boss" and s == 3:
		changeFleet(func(): ensureFlagship(true))
		var report := {}
		for key in ["kills", "rounds", "lost", "ship_rollups", "lost_ship_records"]:
			if summary.has(key): report[key] = summary[key]
		# A boss reward remains a valid saneRun checkpoint after completeNode clears curNode.
		RUN["reward"] = {"kind": "boss", "node": cfg.get("node"), "stage": "finale", "summary": report}
		completeNode()
		_victory_reward()
		return
	# Pick the speaker before the normal reward can raise sync. The finale above has no further picks.
	var bonus := strongestSyncedCore() if jt(cfg.get("hunter")) and jt(summary.get("hunterExploited")) else ""
	var kindMult = 3.0 if cfg["kind"] == "boss" else (1.6 if cfg["kind"] == "elite" else 1.0)
	var scnd = sectorCond()
	var credits = jsround((25.0 + 12.0 * s + 3.0 * float(z0(cfg.get("col")))) * kindMult * (1.0 + float(z0(rf.get("credPct"))) + float(z0(scnd.get("cred") if scnd != null else null))))
	if cfg.get("mod") == "bounty": credits = jsround(credits * 1.5)
	if jt(summary.get("partial")): credits = jsround(credits / 2.0)
	var extract_bonus := 0.0
	if jt(summary.get("extracted")):   # issue 4049 Package 3A: a Breakthrough won by getting ships out
		extract_bonus = maxf(PKG3A_EXTRACT_MIN, float(jsround(credits * PKG3A_EXTRACT_BONUS))); credits += extract_bonus
	if jt(rf.get("salvage")):
		credits += 15
		for sh in RUN["fleet"]:
			var d = derive(sh); sh["hp"] = min(float(d["maxHp"]), float(sh["hp"]) + jsround(float(d["maxHp"]) * 0.08))
	var econ = factionWinEcon(credits, summary)
	var node = findNode(cfg["node"]) if jt(cfg.get("node")) else null
	ensurePatrons()
	var rw
	if node != null and not jt(cfg.get("queuedFollowup")) and jt(node.get("rw")): rw = node["rw"]
	elif cfg["kind"] == "battle": rw = {"k": "boon", "p": pick(RUN["patrons"])}
	else: rw = {"k": "boon", "p": pick(RUN["patrons"]), "min": 1}
	var fl0 = RUN.get("flagUid"); changeFleet(func(): ensureFlagship(true))
	var flagMoved = flagshipOf() if (jt(fl0) and RUN.get("flagUid") != fl0) else null
	var extra = ""
	if cfg["kind"] == "boss" and s <= 2:
		if flagshipOffersKeystone():
			rw = {"k": "keystone"}
		elif s == 2:
			RUN["keystoneII"] = true
			extra = keystoneTitle() + ". " + KEYSTONE_II[RUN.keystone][1] + "."
	if rw["k"] == "cred":
		var v = 35.0 + 10.0 * s; _add_currency(v); extra = "Spoils: +" + numstr(v) + " " + hullWord() + "."
	# Issue 4546: the free field patch's real figure, for the victory card only. It stays in W, never on RUN, so no save or saved
	# campaign record holds it; a victory resumed from a save shows no figure.
	W["fieldPatch"] = float(z0(summary.get("patchHull")))
	if rw["k"] == "repair":
		var repaired := _heal_fleet(0.25 * repairMult())
		W["repairReceipt"] = _restored_line(repaired)
		if W["fieldPatch"] > 0.0: W["fieldPatch"] += repaired   # one figure for both (victoryCard drops the repair line)
		extra = REPAIR_REWARD
	if jt(cfg.get("winCred")):
		var wc := float(cfg["winCred"])
		_add_currency(wc)
		var wc_line := "Vault spoils: +" + numstr(wc) + " " + hullWord() + "."
		extra = wc_line if extra == "" else (extra + " " + wc_line)
	if jt(cfg.get("winMod")):
		var wm = randomModule()
		RUN["inventory"].append(wm)
		var wm_line := "Vault refit: " + modName(wm) + " stowed in the hold."
		extra = wm_line if extra == "" else (extra + " " + wm_line)
	if cfg.get("winQueue") is Dictionary:
		_queue_event(cfg["winQueue"])
	if extract_bonus > 0.0:
		var ex_line := "Clean extraction: +" + numstr(extract_bonus) + " " + hullWord() + " in the pay."
		extra = ex_line if extra == "" else (extra + " " + ex_line)
	if RUN["fac"] == "hullbreakers" and not jt(cfg.get("sim")) and cfg.get("kind") != "sim" and not or_(summary.get("wrecks"), []).is_empty():
		_add_currency(20)
		extra = (extra + " Wreck scrap: +20 credits.").strip_edges()
	if econ.has("hullDiscount"):
		extra = (extra + " Your next hull costs " + numstr(econ["hullDiscount"]) + " credits less.").strip_edges()
	W["rewardCfg"] = cfg; W["rw"] = rw; W["boonOffer"] = null; W["modOffer"] = null
	if cfg["kind"] == "elite" and node != null and node.get("relicOffer") is Array and not jt(cfg.get("queuedFollowup")):
		W["relicChoice"] = eliteRelicOffer(node)   # issue 4049 Package 3A: the pair the map showed
	elif cfg["kind"] == "elite" or cfg["kind"] == "boss":
		var pool := shuffle(relicPool())
		W["relicChoice"] = _vault_offer(bossRelicPool(pool), str(cfg.get("fac", ""))) if cfg["kind"] == "boss" else pool.slice(0, 2)
	else: W["relicChoice"] = []
	var wr = []
	var seen := []
	# Roll the wrecks together without shifting the next reward's dice.
	var reward_dice := rng.rng_s
	rng.rnd_seed(reward_dice ^ "salvage".hash())
	for w in or_(summary.get("wrecks"), []):
		w["yield"] = salvageYield(w, seen)
		if w["yield"]["mod"] != null: seen.append(w["yield"]["mod"])
		wr.append(w)
	rng.rng_s = reward_dice
	W["wrecks"] = wr
	RUN["reward"] = {"kind": cfg["kind"], "node": cfg.get("node"), "rw": rw, "relics": W["relicChoice"], "wrecks": W["wrecks"],
		"stage": ("salvage" if W["wrecks"].size() > 0 and not salvageIsCashOnly(W["wrecks"]) else "victory"), "boonOffer": null, "modOffer": null}
	if jt(cfg.get("queuedFollowup")): RUN["reward"]["queuedFollowup"] = true
	var debrief := beat3Debrief()
	if debrief != "": RUN["beat3DebriefSeen"] = true
	RUN["reward"]["victory"] = {"summary": {"kills": summary["kills"], "rounds": summary["rounds"], "lost": summary["lost"], "xp": summary["xp"],
		"boonStats": summary.get("boonStats", {}), "treeStats": summary.get("treeStats", {})}, "credits": credits, "econ": econ, "extra": extra,
		"flagName": flagMoved["name"] if flagMoved != null else "", "beat3Debrief": debrief}
	for key in ["ship_rollups", "lost_ship_records"]:
		if summary.has(key): RUN["reward"]["victory"]["summary"][key] = summary[key]
	if bonus != "":
		RUN["reward"]["bonusBoon"] = bonus
	var confirmed: Array = summary.get("hunter", []).filter(func(line): return line.begins_with("Weakness confirmed: "))
	if summary.has("hunterFound"): confirmed.append(summary["hunterFound"])
	if bonus != "":
		var weakness := BattleAPI.hunter_entry_name(HUNTER_WEAK, summary["hunterExploited"], cfg["hunter"]["fac"])
		confirmed.append("%s exploited. Bonus protocol from %s (rare or better)." % [weakness, PATRONS[bonus]["short"]])
	if not confirmed.is_empty(): RUN["reward"]["victory"]["weaknessConfirmed"] = confirmed
	_auto_salvage(RUN["reward"])
	# Bank the win before opening rewards, keeping a Hunter-held service or queued follow-up's underlying stop open.
	if node != null and jt(cfg.get("hunter")) and _is(node, ["shipyard", "drydock", "event"]):
		node["hunterCleared"] = true
		saveRun()
	elif node != null and jt(cfg.get("queuedFollowup")):
		node.erase("queuedEv")
		node["queuedPendingStop"] = true
		saveRun()
	else: completeNode()
	victoryCard()
# Issue 4049 Package 2A: when no wreck offers a refit or a Hullbreaker tow, the salvage choice is only which number is biggest,
# so the best scrap (biomass for the Chorus) is collected straight into the victory receipt and the salvage stage is skipped.
# Any wreck with a refit or a tow keeps the full salvage choice. Returns true when it collected.
func salvageIsCashOnly(wrecks: Array) -> bool:
	if wrecks.is_empty(): return false
	for w in wrecks:
		var y = w.get("yield") if w is Dictionary else null
		if not (y is Dictionary) or jt(y.get("mod")) or jt(y.get("tow")): return false
	return true
func _auto_salvage(R: Dictionary) -> bool:
	var wrecks: Array = or_(W.get("wrecks"), [])
	if not salvageIsCashOnly(wrecks): return false
	var best = wrecks[0]
	for w in wrecks:
		if float(w["yield"]["cred"]) > float(best["yield"]["cred"]): best = w
	var cred := float(best["yield"]["cred"])
	_add_currency(cred)
	var line := ("Salvage: the " + str(best["name"]) + " is digested for +" + numstr(cred) + " biomass" + ".") if _is_chorus() \
		else ("Salvage: the " + str(best["name"]) + " is broken up for +" + numstr(cred) + " credits" + ".")
	tel("salvage_pick", {"k": "cred", "cause": best.get("cause"), "auto": true})
	W["wrecks"] = []
	R["wrecks"] = []
	if R.get("stage") == "salvage": R["stage"] = "victory"
	var v = R.get("victory")
	if v is Dictionary: v["salvage"] = line
	return true
# Rams and torpedoes share the rules' "big" death class. Only refine the
# card's wording when the battle log identifies the attack on this hull.
func _heavy_wreck_cause(unit: Dictionary, log: Array) -> String:
	var target: String = unit["name"]
	var ram_hit := " rams " + target + " at full speed:"
	var ram_recoil := target + " rams " + str(unit.get("killedBy", "")) + " at full speed:"
	var torp_hit := " reach " + target
	var direct_hit := " at " + target + ":"
	# Spread Pattern marks the hull it actually kills at the moment of death (rules.gd torpImpact).
	# The burst summary names only the ship that was aimed at, so it cannot identify the victims;
	# the mark does, and a hull killed by the same attacker elsewhere in the fight has no mark.
	if jt(unit.get("splashKill")): return "Torpedo strike"
	for i in range(log.size() - 1, -1, -1):
		var line: String = log[i].get("m", "")
		if line.contains(ram_hit) or line.begins_with(ram_recoil): return "Rammed"
		if line.begins_with("Torpedoes from ") and (line.contains(torp_hit + ":") or line.contains(torp_hit + " (a stray hit in the lane):")):
			return "Torpedo strike"
		var gun := line.find(" fires ")
		var hit := line.find(direct_hit)
		if gun >= 0 and hit > gun:
			var weapon := line.substr(gun + 7, hit - gun - 7).to_lower()
			return "Torpedo strike" if weapon.contains("torpedo") else ""
	return ""

# Issue 4590: Impact Bracing stands in when a wreck has no refit of its own. A fleet with no ship left to put it on, or no recoil
# left to cut, is offered the scrap alone. A full slot does not count against it: the yard can clear one.
func _bracing_helps() -> bool:
	if RUN == null: return true
	return RUN["fleet"].any(func(s): return not s["mods"].has("impact_bracing") and _refit_adds(s, "impact_bracing"))
func salvageYield(w: Dictionary, seen: Array = []) -> Dictionary:
	var pool = modulePool(); var wk = or_(w.get("wk"), [])
	var cand = []
	if wk.has("lance"): cand.append("crystal")
	if wk.has("torp") or wk.has("htorp") or wk.has("startorp"): cand.append("magazine")
	if wk.has("battery") or wk.has("hbattery"): cand.append("loaders")
	if wk.has("flak"): cand.append("flakplus")
	if w.get("ab") == "launch": cand.append("hangar")
	if wk.has("gauss") or wk.has("needle") or wk.has("shard"): cand.append("cogitator")
	if jt(w.get("regen")): cand.append("damcon")
	if float(z0(w.get("sh"))) >= 20: cand.append("capacitor")
	if wk.has("turret") or wk.has("autocannon"): cand.append("auspex")
	var pickM: Array = cand.filter(func(m): return pool.has(m) and MODULES.has(m))
	var m
	if pickM.is_empty():
		m = "impact_bracing" if _bracing_helps() else null
	else:
		var unseen := pickM.filter(func(id): return not seen.has(id))
		if not unseen.is_empty(): pickM = unseen
		if RUN != null and pickM.size() > 1:
			var held: Array = RUN.get("inventory", []).duplicate()
			for ship in RUN["fleet"]: held.append_array(ship["mods"])
			var unowned := pickM.filter(func(id): return not held.has(id))
			if not unowned.is_empty(): pickM = unowned
		m = pick(pickM) if RUN != null else pickM.front()
	var cred = jsround(10.0 + 9.0 * float(w["cp"]))
	var tow = RUN != null and RUN["fac"] == "hullbreakers" and float(w["cp"]) <= 2 and HULLS.has(w.get("tpl")) and factionGate(RUN["fac"], w["tpl"]) == null and fleetCP() + float(or_(HULLS[w["tpl"]].get("cp"), 1)) <= commandCap()
	return {"mod": m, "cred": cred, "tow": tow}
func victoryCard() -> void:
	var ws = or_(W.get("wrecks"), [])
	var acts = []
	for i in range(ws.size()):
		var y = ws[i]["yield"]
		if jt(y.get("mod")): A(acts, "takeSalvage", str(i) + ":mod")
		A(acts, "takeSalvage", str(i) + ":cred")
		if jt(y.get("tow")): A(acts, "takeSalvage", str(i) + ":tow")
	if ws.is_empty(): A(acts, "rewardNext")
	var stored = RUN["reward"].get("victory")
	var data: Dictionary = stored.duplicate() if stored is Dictionary else {}
	data.merge({"wrecks": ws, "rw": W["rw"], "kind": RUN["reward"]["kind"]}, true)
	data["fieldPatch"] = float(z0(W.get("fieldPatch")))
	if data["fieldPatch"] > 0.0:
		data["extra"] = str(data.get("extra", "")).trim_prefix(REPAIR_REWARD).strip_edges()
	elif str(data.get("extra", "")).begins_with(REPAIR_REWARD):
		var rate := numstr(25.0 * repairMult()) + "%"
		var fallback := ("Regrowth: up to " + rate + " of each bio-ship's carapace.") if _is_chorus() else ("Field repairs: up to " + rate + " of each ship's hull.")
		data["extra"] = str(W.get("repairReceipt", fallback)) + str(data["extra"]).trim_prefix(REPAIR_REWARD)
	show_modal("victory", data, acts)

func loss_captain_escaped(loss: Dictionary) -> bool:
	if loss.has("escaped"): return jt(loss["escaped"])
	# Legacy reward saves have the names and the roster, but a prize may already have used the reserve captain.
	for entry in or_(RUN.get("reserve"), []):
		if entry.get("from") == loss.get("ship") and entry["cap"]["full_name"] == loss["cap"]["full_name"]:
			return true
	for entry in or_(RUN.get("fallen"), []):
		if entry.get("ship") == loss.get("ship") and entry["cap"]["full_name"] == loss["cap"]["full_name"]:
			return false
	return true

func wreck_tow_over_cap(w: Dictionary) -> bool:
	var hull = HULLS.get(w.get("tpl"))
	return hull != null and fleetCP() + float(or_(hull.get("cp"), 1)) > commandCap()

func ACT_takeSalvage(a: String, fit := false) -> void:
	if RUN == null: return
	var R = RUN.get("reward")
	if R == null or R["stage"] != "salvage": return
	var p = a.split(":", true, 1); var i = int(p[0]); var k = "mod" if fit else (p[1] if p.size() == 2 else "")
	var ws = or_(W.get("wrecks"), []); var w = ws[i] if i >= 0 and i < ws.size() else null
	if w == null or not p[0].is_valid_int() or not (k in ["mod", "cred", "tow"]): return
	var y = w["yield"]
	if fit:
		if p.size() != 2 or p[1] == "": return
		var ship = _ship(p[1])
		if not _fit_module(ship, y.get("mod")): return
		_refit_fitted_notice(y["mod"], ship)
	elif k == "mod" and jt(y.get("mod")):
		RUN["inventory"].append(y["mod"]); toast(modName(y["mod"]) + " stripped from the " + str(w["name"]) + " and stowed in the hold.")
	elif k == "tow" and jt(y.get("tow")) and wreck_tow_over_cap(w):
		_add_currency(float(y["cred"])); toast("No command points to crew " + ship_with_article(w["name"]) + ". She is broken up for scrap: +" + numstr(y["cred"]) + " " + hullWord() + ".")
	elif k == "tow" and jt(y.get("tow")):
		var sh = newShip(w["tpl"]); sh["name"] = w["name"]; sh["hp"] = max(1.0, jsround(float(derive(sh)["maxHp"]) * 0.35)); RUN["fleet"].append(sh)
		toast(ship_with_article(w["name"], true) + " is under tow. Patch her up at a shipyard.")
	else:
		_add_currency(float(y["cred"])); toast(ship_with_article(w["name"], true) + ((" is digested for biomass: +" + numstr(y["cred"]) + " biomass.") if _is_chorus() else (" is broken up for scrap: +" + numstr(y["cred"]) + " credits.")))
	tel("salvage_pick", {"k": k, "cause": w.get("cause")})
	W["wrecks"] = []
	R["wrecks"] = []; R["stage"] = "pick"
	saveRun(); close_modal(); ACT_rewardNext()
func ACT_rewardNext(choice: String = "") -> void:
	if RUN == null or jt(RUN.get("over")): return
	if _is_finale(RUN):
		# Issue 4049 Package 2A: one payoff. The first-choice default ("") and an older split pick id claim it; anything else pays nothing.
		var known: bool = choice == "" or VICTORY_REWARDS.has(choice) or choice in RETIRED_VICTORY_PICKS
		if known and modal_d != null and modal_d["kind"] == "victory" and modal_d["data"].get("finale", false):
			endRun(true, false, VICTORY_REWARD_ID)
		return
	if choice != "": return
	if RUN.get("reward") != null and RUN["reward"]["stage"] == "victory":
		RUN["reward"]["stage"] = "pick"
		saveRun()
	var rw = or_(W.get("rw"), {}); close_modal()
	if rw.get("k") == "keystone":
		_keystoneStep(); return
	if rw.get("k") == "boon":
		boonStep(rw.get("p"), z0(rw.get("min"))); return
	if rw.get("k") == "mod":
		var reward = RUN.get("reward")
		var opts = reward.get("modOffer") if reward != null else null
		if not (opts is Array) or opts.is_empty():
			opts = shuffle(modulePool()).slice(0, 3)
			if opts.is_empty():
				W["modOffer"] = null
				relicStep()
				return
			if reward != null:
				reward["modOffer"] = opts
				saveRun()
		W["modOffer"] = opts
		var acts = []
		for m in opts: A(acts, "takeMod", m)
		show_modal("mod", {"opts": opts}, acts); return
	relicStep()
func _refit_fitted_notice(module_id, ship: Dictionary) -> void:
	toast(modName(module_id) + " fitted onto " + ship_with_article(str(ship["name"])) + ".")

func ACT_takeMod(m: String, uid := "") -> void:
	if modal_d == null or modal_d["kind"] != "mod" or not or_(W.get("modOffer"), []).has(m): return
	var ship = _ship(uid) if uid != "" else null
	if uid != "" and not canFitModule(ship, m): return
	W["modOffer"] = null
	if ship == null:
		RUN["inventory"].append(m)
		toast(modName(m) + " stowed in the hold.")
	else:
		changeShip(ship, _push_mod.bind(m))
		_refit_fitted_notice(m, ship)
	tel("reward_pick", {"k": "mod", "id": m})
	close_modal(); relicStep()
func _keystoneStep() -> void:
	if RUN.get("reward") == null or RUN.reward.stage != "pick" or hasBoon(RUN.get("keystone")): return
	var reward: Dictionary = RUN.reward
	if reward.get("boonOffer") == null:
		reward.boonOffer = keystoneOffer()
		saveRun()
	W.boonOffer = reward.boonOffer
	var acts := []
	for i in reward.boonOffer.size(): A(acts, "takeBoon", i)
	if acts.is_empty():
		# An exhausted legacy collection already owns every usable power.
		for b in RUN.boons:
			if KEYSTONE_II.has(b.id):
				RUN["keystone"] = b.id
				break
		relicStep(); return
	show_modal("boon", {"keystone": true, "offer": reward.boonOffer}, acts)

func boonStep(p, minR) -> void:
	if RUN != null and RUN.get("eatenCore") != null and RUN["eatenCore"] == p:   # issue 1384: campaign_run.js boonStep remaps an eaten core
		for q in or_(RUN.get("patrons"), []):
			if q != p:
				p = q; break
	if not PATRONS.has(p):
		relicStep(); return
	var offer = RUN["reward"]["boonOffer"] if (RUN.get("reward") != null and RUN["reward"].get("boonOffer") != null) else rollBoonOffer(p, minR)
	W["boonOffer"] = offer
	if RUN.get("reward") != null and RUN["reward"].get("boonOffer") == null:
		RUN["reward"]["boonOffer"] = offer; saveRun()
	if offer.size() < 3 and not (RUN.get("reward") != null and jt(RUN["reward"].get("shortPaid"))):   # R1 (R64): a short offer pays 60 credits (biomass for Chorus), once per reward
		_add_currency(60.0)
		if RUN.get("reward") != null:
			RUN["reward"]["shortPaid"] = 1; saveRun()
		if offer.size() > 0: toast("Only " + str(offer.size()) + " on offer: +60 " + hullWord() + ".")
	if offer.size() == 0:
		toast("Nothing left to offer. +60 " + hullWord() + "."); relicStep(); return
	var acts = []
	for i in range(offer.size()): A(acts, "takeBoon", i)
	A(acts, "boonReroll", str(p) + ":" + numstr(z0(minR)), boonRerollOk(p, minR))
	var data := {"patron": p, "offer": offer, "rerollCost": boonRerollCost()}
	if W.get("rw") is Dictionary and W["rw"].get("hunter") == true: data["hunter"] = true
	show_modal("boon", data, acts)
# B4 step 3 (v54): reroll a boon offer once per reward for a price that grows each time you reroll in a run. Issue 4049 Package 2A
# cut the decline-for-credits order (0% of picks): a protocol offer is always taken, and a short offer still pays its 60.
func boonRerollCost() -> float: return 25.0 + 15.0 * float(z0(RUN.get("boonRerolls") if RUN != null else null))
# R1 (RWD-6): no reroll (and no charge) when the core has nothing beyond what is already on offer. Issue 4755: nor with no offer open
func boonRerollOk(p = null, minR = null) -> bool:
	if W.get("rw") is Dictionary and W.rw.get("k") == "keystone": return false
	if not (RUN != null and RUN.get("reward") != null and RUN["reward"].get("boonOffer") != null and not jt(RUN["reward"].get("rerolled")) and shopCan(boonRerollCost())): return false
	if p == null: return true
	var cur = _offer_ids(or_(RUN["reward"].get("boonOffer"), []))
	return boonOfferCan(p, minR).any(func(id): return not cur.has(id))
func _offer_ids(off: Array) -> Array:
	var o = []
	for x in off: o.append(x["id"])
	return o
func _all_old(off: Array, old: Array) -> bool:
	for x in off:
		if not old.has(x["id"]): return false
	return true
func boonReroll(p, minR) -> Variant:
	if not boonRerollOk(p, minR): return null
	shopPay(boonRerollCost()); RUN["boonRerolls"] = float(z0(RUN.get("boonRerolls"))) + 1; RUN["reward"]["rerolled"] = true
	var old = _offer_ids(or_(RUN["reward"].get("boonOffer"), []))
	var off = rollBoonOffer(p, minR)
	var k = 0
	while k < 4 and off.size() > 0 and _all_old(off, old):
		off = rollBoonOffer(p, minR); k += 1
	RUN["reward"]["boonOffer"] = off; return off
func ACT_boonReroll(a: String) -> void:
	if modal_d == null or modal_d["kind"] != "boon": return
	var parts = a.split(":"); var p = parts[0]; var m = (float(parts[1]) if parts.size() > 1 and parts[1].is_valid_float() else 0.0)
	if boonReroll(p, m) == null: return
	saveRun(); close_modal(); boonStep(p, m)
func _add_boon(o) -> void:
	RUN["boons"] = or_(RUN.get("boons"), []); RUN["boons"].append({"id": o["id"], "r": z0(o.get("r"))})
func ACT_takeBoon(a: String) -> void:
	if modal_d == null or modal_d["kind"] != "boon": return
	var offer = or_(W.get("boonOffer"), []); var i = int(a)
	var o = offer[i] if i >= 0 and i < offer.size() else null
	if o == null: return
	if modal_d.data.get("keystone") == true:
		if hasBoon(o.id): return
		RUN["keystone"] = o.id
	W["boonOffer"] = null
	changeFleet(_add_boon.bind(o))
	var ps = [BOONS[o["id"]]["p"]] if jt(BOONS[o["id"]].get("p")) else or_(BOONS[o["id"]].get("duo"), [])
	META["favour"] = or_(META.get("favour"), {})
	RUN["coreSync"] = or_(RUN.get("coreSync"), {})
	var sync_notices = []
	for p in ps:
		var before = favourOf(p); var t0 = favourTier(p)
		if RUN["coreSync"].get(p) == null: RUN["coreSync"][p] = before
		META["favour"][p] = before + 1 + float(z0(o.get("r"))); var t1 = favourTier(p)
		if t1 > t0: sync_notices.append("Core sync: " + str(PATRONS[p]["n"]) + " reached " + str(FAVOUR_TIERS[t1]["n"]) + " (" + numstr(favourOf(p)) + " sync). " + str(FAVOUR_TIERS[t1].get("d", "")))
	if not sync_notices.is_empty(): toast(" ".join(PackedStringArray(sync_notices)))
	tel("boon_pick", {"id": o["id"], "r": z0(o.get("r"))})
	toast(str(BOONS[o["id"]]["n"]) + " gained."); close_modal(); relicStep()
func relicStep() -> void:
	var reward = RUN.get("reward")
	if reward is Dictionary and jt(reward.get("bonusBoon")):
		_start_hunter_offer(reward)
		return
	if RUN.get("reward") != null and RUN["reward"].get("kind") == "story":
		RUN["reward"] = null; W["boonOffer"] = null; saveRun(); mapScreen(); return
	if RUN.get("reward") != null and RUN["reward"]["stage"] != "relic" and RUN["reward"]["stage"] != "promo":
		RUN["reward"]["stage"] = "relic"; RUN["reward"]["boonOffer"] = null; RUN["reward"]["modOffer"] = null; saveRun()
	var rc = W.get("relicChoice")
	if rc != null and rc.size() > 0:
		var acts = []
		for r in rc: A(acts, "takeRelic", r)
		show_modal("relic", {"boss": or_(W.get("rewardCfg"), {}).get("kind") == "boss", "opts": rc}, acts); return
	promotionsStep()
func _add_relic(r) -> void: addRelic(r)
func addRelic(r) -> void:
	RUN["relics"].append(r)
	if r == "ledger2": RUN["ledgerBaseCap"] = true
func ACT_takeRelic(r: String) -> void:
	if W.get("rw") is Dictionary and W.rw.get("k") == "keystone" and not hasBoon(RUN.get("keystone")): return
	if not or_(W.get("relicChoice"), []).has(r): return
	changeFleet(_add_relic.bind(r))
	W["relicChoice"] = null
	if RUN.get("reward") != null: RUN["reward"]["relics"] = []
	close_modal(); promotionsStep()
func promotionsStep() -> void:
	var ships := _promotion_ships()
	if ships.is_empty():
		afterBattle()
		return
	if RUN.get("reward") != null:
		RUN["reward"]["stage"] = "promo"; RUN["reward"]["relics"] = []; saveRun()
	_show_promotions(ships)
func resumeReward() -> bool:
	W.erase("repairReceipt"); W.erase("fieldPatch")
	var R = RUN.get("reward") if RUN != null else null
	if R == null: return false
	if _is_finale(RUN):
		_victory_reward()
		return true
	var rc = {"kind": R.get("kind", "")}
	var stage = R.get("stage", "")
	if R.get("node") != null: rc["node"] = R["node"]
	if jt(R.get("queuedFollowup")): rc["queuedFollowup"] = true
	# Continue an older victory that has not yet paid the flagship protocol.
	if rc.kind == "boss" and flagshipOffersKeystone() and stage in ["victory", "salvage", "pick"] \
			and R.get("rw") is Dictionary and R.rw.get("k") == "boon" and not jt(R.rw.get("hunter")):
		R.rw = {"k": "keystone"}
		R.boonOffer = null
	W["rewardCfg"] = rc; W["rw"] = or_(R.get("rw"), {}); W["relicChoice"] = or_(R.get("relics"), []); W["wrecks"] = or_(R.get("wrecks"), [])
	W["boonOffer"] = R.get("boonOffer"); W["modOffer"] = R.get("modOffer")
	toast("Picking up your rewards where you left off.")
	if stage in ["victory", "salvage"]:
		if _auto_salvage(R): saveRun()   # an older save parked on a cash-only salvage wall collects it too
		R["stage"] = "victory" if W["wrecks"].is_empty() else "salvage"
		victoryCard(); return true
	if stage == "pick":
		# Hunter bonuses resume the same saved offer and reroll state as ordinary picks.
		if R.get("kind") == "mod" and W["rw"].get("k") == null: W["rw"] = {"k": "mod"}
		ACT_rewardNext(); return true
	if stage == "relic":
		relicStep(); return true
	promotionsStep(); return true
func afterBattle() -> void:
	var cfg = W.get("rewardCfg") if W.get("rewardCfg") != null else {"kind": RUN["reward"].get("kind") if RUN.get("reward") != null else null}
	RUN["reward"] = null
	var stop = findNode(RUN.get("curNode")) if RUN.get("curNode") != null else null
	if stop != null and jt(cfg.get("queuedFollowup")) and not jt(stop.get("done")):
		saveRun()
		_resume_pending_stop()
		return
	if stop != null and jt(stop.get("hunterCleared")) and not jt(stop.get("done")) and not jt(stop.get("hunterEvent")):
		_open_stop(stop)
		if stop["type"] == "shipyard": saveRun()
		return
	if cfg.get("kind") == "boss":
		completeNode(false)
		_advance_sector()
		return
	completeNode()
	mapScreen()

func _advance_sector() -> void:
	if float(RUN["sector"]) >= 3:
		endRun(true); return
	var prev = hunterActive()
	RUN["sector"] = float(RUN["sector"]) + 1; RUN["cpCap"] = (float(RUN["cpCap"]) if _finite_cap(RUN) else float(runDefaults()["cpCap"])) + 3.0; RUN["map"] = genSector(int(RUN["sector"])); RUN["pos"] = null
	if jt(prev): _assign_next_hunter(prev)
	var observed = prev.get("seen") if jt(prev) else null
	var na = hunterAdapt(false, prev) if jt(prev) else null   # B4, #121 (A4): the outgoing commander adapts once, from his own seen
	hunterActive()   # then the incoming one resolves
	# hunterAdapt cleared the observations. Keep this commander's evidence so the
	# Dossier can still name the same tactic when the Hunter returns.
	if na != null and observed is Dictionary and hunterCanReturn(prev["fac"]):
		if not (prev.get("adaptSeen") is Dictionary): prev["adaptSeen"] = {}
		prev["adaptSeen"][na] = observed.keys().filter(func(key): return z0(observed[key]) > 0)
	for s in RUN["fleet"]:
		var d = derive(s); s["hp"] = min(float(d["maxHp"]), float(s["hp"]) + jsround(float(d["maxHp"]) * 0.4 * repairMult()))
	_prepare_arc()
	saveRun(); mapScreen()
	var acts = []; A(acts, "beat3" if float(RUN["sector"]) == 3 else "closeModal")
	show_modal("sector", {"fac": RUN["map"]["fac"], "cond": sectorCond(), "region": RUN["map"].get("region"), "adapt": na if jt(prev) else null,
		"adaptFac": prev.get("fac") if jt(prev) else null, "adaptWho": hunterFull(prev) if jt(prev) else "", "adaptLine": hunterAdaptLine(prev, na) if (jt(prev) and na != null) else "", "adaptWhy": hunterAdaptWhyLine(na, prev) if (jt(prev) and na != null) else ""}, acts)

# ======================= campaign3d.js: battles =======================
func nodeSeeds(nodes: Array) -> int:
	var n = 0
	for nd in nodes:
		# issue 1175: every column 4 stop can hold the Hunter fight, so each carries a battle seed like a fight stop
		var c4 = RUN != null and RUN.get("map") is Dictionary and nd != null and float(nd.get("col", -1)) == float(RUN["map"]["cols"].size() - 3)
		if nd != null and not jt(nd.get("done")) and nd.get("seed") == null and (_is(nd, ["battle", "elite", "boss", "event"]) or c4):
			nd["seed"] = floor(rnd() * 4294967296.0); n += 1
	return n
func initFinishedRuns() -> void:
	# Only the real host opts in to tracking. Old profiles counted launches, including one saved active run.
	if not META["stats"].has("finishedRuns"):
		var active = (RUN != null and not jt(RUN.get("over"))) or (SAVED_RUN != null and not jt(SAVED_RUN.get("over"))) or _broken_run
		META["stats"]["finishedRuns"] = max(0, float(z0(META["stats"].get("runs"))) - (1 if active else 0))
func set_teaching_tips(on: bool) -> void:
	teaching_tips = on
	if on: initFinishedRuns()
	if RUN == null: return
	var enabled = on and float(z0(META["stats"].get("finishedRuns"))) < 2
	if enabled or RUN.has("teachingGate"): RUN["teachingGate"] = enabled
	var first = RUN.get("map", {}).get("cols", [[]])[0][0] if RUN.get("sector") == 1 and RUN.get("map", {}).has("cols") else null
	if first != null:
		if enabled and not jt(first.get("done")):
			if not first.has("teachingShape"): first["teachingShape"] = first.get("shape")
			first["shape"] = "open"
		elif first.has("teachingShape"):
			first["shape"] = first["teachingShape"]; first.erase("teachingShape")
func _teaching_battle_base() -> int:
	var won = RUN.get("stats", {}).get("battles", 0)
	return max(0, int(won)) if (won is int or won is float) and is_finite(float(won)) else 0
func _teaching_battle_number(key: String) -> int:
	var seen: Array = RUN["teachingBattles"] if RUN.get("teachingBattles") is Array else []
	var base = RUN.get("teachingBattleBase")
	var index := seen.find(key)
	return (int(base) if base != null else _teaching_battle_base()) + (seen.size() if index < 0 else index) + 1
func node_teaching_battle(node: Dictionary, kind: String) -> int:
	if RUN.get("teachingGate") != true or int(RUN["sector"]) != 1 or kind == "boss": return 0
	return _teaching_battle_number(numstr(RUN["sector"]) + ":" + str(node["id"]))
# Issue 4564: an event, the Hunter or an ambush has already named its enemy, so a lesson fight keeps that one.
func _enemy_promised(cfg: Dictionary) -> bool:
	return _event_or_hunter_fight(cfg) or _is_ambush(cfg)
# These can be elite on a plain fight's stop too, and they leave a waiting ambush alone.
func _event_or_hunter_fight(cfg: Dictionary) -> bool:
	return jt(cfg.get("eventRelic")) or jt(cfg.get("queuedFollowup")) or jt(cfg.get("hunter"))
func _is_ambush(cfg: Dictionary) -> bool:
	if cfg.get("kind") != "elite" or not jt(cfg.get("node")) or _event_or_hunter_fight(cfg): return false
	var stop = findNode(cfg["node"])
	return stop != null and stop["type"] == "battle"   # an ambush makes a plain fight elite
func teachingBattle(cfg: Dictionary) -> Dictionary:
	if RUN == null or RUN.get("teachingGate") != true: return cfg
	var key = numstr(RUN["sector"]) + ":" + str(or_(cfg.get("node"), "event")) + (":event" if jt(cfg.get("eventRelic")) else "")
	if not (RUN.get("teachingBattles") is Array): RUN["teachingBattles"] = []
	if RUN.get("teachingBattleBase") == null: RUN["teachingBattleBase"] = _teaching_battle_base()
	var seen = RUN["teachingBattles"]
	var n := _teaching_battle_number(key)
	if not seen.has(key): seen.append(key)
	cfg = cfg.duplicate(); cfg["runBattle"] = n; cfg["teachingGate"] = true
	if float(RUN["sector"]) != 1.0 or n > 2 or cfg.get("kind") == "boss" or str(cfg.get("fightGrade", "")) == "boss": return cfg
	cfg["teachingBattle"] = n
	if not _enemy_promised(cfg): cfg["fac"] = _lesson_foe(n)
	if n == 1 or n == 2: cfg.merge({"shape": "open", "arena": "strip", "dep": "line", "edgeFeature": true}, true)   # R366 (issue 1393): Battle 2 gets Battle 1's open strip; Corsairs and reinforcements stay
	if n == 1: cfg["dep"] = "close_line"   # R436 (issue 1403): put shooting within reach in Battle 1
	return cfg
func saveTeachingHistory() -> void:
	if RUN == null or RUN.get("teachingGate") != true: return
	if SAVED_RUN != null:
		SAVED_RUN["teachingBattles"] = RUN["teachingBattles"].duplicate()
		SAVED_RUN["teachingBattleBase"] = RUN["teachingBattleBase"]
	persist_save() # Preserve the existing pre-battle checkpoint, including its position.
# Issue 5103 (P3-03A): real Sector 3 campaign final boss stops always fight at the Hollow Sun.
func is_sector3_finale_stop(n: Variant) -> bool:
	if RUN == null or not (n is Dictionary): return false
	if int(float(z0(RUN.get("sector")))) != 3 or str(n.get("type", "")) != "boss": return false
	var rmap: Variant = RUN.get("map")
	if not (rmap is Dictionary): return false
	var cols: Variant = rmap.get("cols")
	if not (cols is Array) or cols.is_empty(): return false
	var last_col: Variant = cols.back()
	if not (last_col is Array): return false
	var nid: String = str(n.get("id", ""))
	for stop_val: Variant in last_col:
		if stop_val is Dictionary and str((stop_val as Dictionary).get("id", "")) == nid: return true
	return false
func finale_map_place(n: Variant, mp: Variant = null) -> String:
	var place: Variant = mp if jt(mp) else (n.get("map") if n is Dictionary else null)
	var rmap: Variant = RUN.get("map") if RUN is Dictionary else null
	if not jt(place) and rmap is Dictionary and jt(rmap.get("region")):
		place = regionMap(rmap["region"], 6, 7)
	return "storm" if str(place) == "storm" else "graveyard"
func _is_sector3_finale_battle(nd: Variant, c: Dictionary) -> bool:
	if not is_sector3_finale_stop(nd) or str(c.get("kind", "")) != "boss": return false
	if jt(c.get("queuedFollowup")) or jt(c.get("eventRelic")) or jt(c.get("enemies")): return false
	if jt(c.get("edgeFeature")) or jt(c.get("teachingBattle")) or jt(c.get("noStar")): return false
	return true
func battleScreen(cfg: Dictionary) -> void:
	flush_async_saves()
	close_modal()
	var sn = findNode(cfg["node"]) if jt(cfg.get("node")) else null
	if sn != null:
		nodeSeeds([sn])
		if sn.get("seed") != null and cfg.get("seed") == null:
			var sd = float((int(sn["seed"]) ^ 0x27d4eb2f) & 0xFFFFFFFF) if jt(cfg.get("eventRelic")) else float(sn["seed"])
			cfg = cfg.duplicate(); cfg["seed"] = sd
			rng.rnd_seed((int(sd) ^ 0x5bd1e995) & 0xFFFFFFFF)
		elif cfg.get("seed") != null and (jt(cfg.get("queuedFollowup")) or jt(cfg.get("eventRelic"))):
			rng.rnd_seed((int(cfg["seed"]) ^ 0x5bd1e995) & 0xFFFFFFFF)
	if RUN["fleet"].size() <= 1 and float(z0(RUN.get("reinf"))) < float(RUN["sector"]):
		# Issue 4755: the relief ship comes once, so the stop's dice go back to where they were before her name and captain. Without
		# that, the same fight has another objective and board when the fleet comes back after a retreat.
		var stop_dice: int = rng.rng_s
		RUN["reinf"] = RUN["sector"]; var sh = newShip(cheapHull(RUN["fac"])); RUN["fleet"].append(sh)
		var r_line: String = str({"chorus": "The spores stayed warm. They grew a fresh " + ship_bare(str(sh["name"])) + ".", "eclipse": "An automated reserve berth dispatches " + ship_with_article(str(sh["name"])) + " to reinforce you.", "hullbreakers": "A straggling raider from the outer belt joins your pack: " + ship_with_article(str(sh["name"])) + ".", "glasswrights": "A distant picket answers your distress pulse: " + ship_with_article(str(sh["name"])) + "."}.get(str(RUN["fac"]), "An allied sector patrol sends " + ship_with_article(str(sh["name"])) + " to reinforce you."))
		toast(r_line); tel("reinforced", {})
		rng.rng_s = stop_dice
	var nd = findNode(cfg["node"]) if jt(cfg.get("node")) else null
	var is_qf := jt(cfg.get("queuedFollowup"))
	var is_boss_grade: bool = cfg["kind"] == "boss" or str(cfg.get("fightGrade", "")) == "boss"
	if nd != null and not is_qf and not jt(nd.get("enc")) and not is_boss_grade:
		nd.merge(rollEncounter(nd["type"], nd["col"]), true)
		if not jt(nd.get("map")) and RUN.get("map") != null and jt(RUN["map"].get("region")): nd["map"] = regionMap(RUN["map"]["region"], nd["col"], 7)
		fitEncounter(nd)
	var ro
	if is_boss_grade: ro = {"enc": nd["enc"], "shape": nd.get("shape")} if (nd != null and not is_qf and cfg["kind"] == "boss" and jt(nd.get("enc"))) else bossEncounter()
	elif nd != null and not is_qf and jt(nd.get("enc")): ro = {"enc": nd["enc"], "shape": nd.get("shape")}
	else: ro = rollEncounter(cfg["kind"], or_(cfg.get("col"), 1))
	var mp = nd.get("map") if nd != null else null
	if not jt(mp) and RUN.get("map") != null and jt(RUN["map"].get("region")): mp = regionMap(RUN["map"]["region"], 6 if cfg["kind"] == "boss" else (nd["col"] if nd != null else 3), 7)
	if not jt(mp): mp = FAC_MAP[cfg["fac"]][0] if (is_boss_grade and FAC_MAP.has(cfg["fac"])) else "random"
	var c = {"map": mp, "dep": "line" if is_boss_grade else pick(["line", "line", "flank"]), "obj": ro["enc"], "shape": ro.get("shape"),
		"arch": nd.get("arch") if (not is_boss_grade and not is_qf and nd != null) else null, "mod": nd.get("mod") if (not is_boss_grade and not is_qf and nd != null) else null,
		"noStar": float(RUN["sector"]) == 1.0}   # R1: no dead star in sector 1
	c.merge(cfg, true)
	if _is_sector3_finale_battle(nd, c):
		c["map"] = finale_map_place(nd, c.get("map"))
		c["shape"] = "deadstar"
		c["arena"] = "round"
		c["finaleWell"] = true
	c = teachingBattle(c)
	saveTeachingHistory()
	if jt(RUN.get("verbNext")) and not jt(c.get("verb")): c["verb"] = RUN["verbNext"]   # B4: a next-battle faction verb
	if jt(RUN.get("storyNext")): c["storyMods"] = RUN["storyNext"].duplicate()
	var ext = battle_mode == "external" and battle_setup.is_valid()
	# Spend the modifier for this attempt, but leave the playable pre-fight save alone until the result is paid. Spent before
	# the battle is set up (the rules never read it), so the round 1 save (issue 1451) already has it spent.
	if jt(RUN.get("storyNext")): RUN["storyNext"] = null
	start_battle(c)
	if ext and (not B is Dictionary or B.is_empty()):
		B = null   # the host reports setup failure. Never publish a battle page or settle a result.
		return
	B["campaign"] = true
	if not ext:   # external battles: the rules roll the mid-battle event themselves (rules/API.md, cfg.campaign), in the game's order
		var sc = sectorCond()
		var force = null
		if _hunter_reinforce(c):   # R42: a Hegemony Hunter always brings reinforcements in round 3
			B["event"] = rollBattleEvent(c, "reinf_enemy"); _pin_hunter_reinforcements()
		else:
			if sc != null and jt(sc.get("war")) and not BattleAPI.RulesScript.is_boss_battle(c): force = "reinf_enemy" if rnd() < 0.6 else "reinf_ally"
			B["event"] = rollBattleEvent(c, force)
	tel("battle_start", {"seed": B.get("seed"), "obj": c["obj"], "kind": c["kind"], "fac": c["fac"]})
	var acts = []
	A(acts, "battle", "win"); A(acts, "battle", "partial"); A(acts, "battle", "loss")
	if c["kind"] != "boss": A(acts, "c3retreat")
	show_page("battle", {"cfg": c}, acts)
	if ext:
		pending_battle = c; battle_requested.emit()
func _hunter_reinforce(c) -> bool:
	var nm = c.get("hunter")
	return jt(nm) and HUNTER_FAC.has(nm.get("fac")) and HUNTER_FAC[nm["fac"]]["beh"].get("strike") == "reinforce"
# Issue 4590: the rules roll round 3 or 4 for any mid-battle event, and his always comes in round 3 (as sim_battle.gd). With a
# deployment skill to aim they roll it only after the pick, so this also runs on a restore and at each round save.
func _pin_hunter_reinforcements(battle = B) -> void:
	if not (battle is Dictionary) or not (battle.get("event") is Dictionary) or not (battle.get("cfg") is Dictionary): return
	var ev: Dictionary = battle["event"]
	if ev.get("k") == "reinf_enemy" and not jt(ev.get("done")) and float(battle["round"]) < 3.0 and _hunter_reinforce(battle["cfg"]): ev["r"] = 3
# The rules pack a round as it starts, before the campaign can reach the event they rolled with it. Round 1 goes to disk with
# his reinforcements in the round they really come.
func _pin_packed_round(snap: Dictionary) -> Dictionary:
	if snap.is_empty() or int(snap["round"]) >= 3 or not (B.get("cfg") is Dictionary) or not _hunter_reinforce(B["cfg"]): return snap
	var root = Snap.unpack(snap["bytes"], int(snap["size"])).get("root")
	if not (root is Dictionary): return snap
	_pin_hunter_reinforcements(root.get("B"))
	var packed := Snap.pack(root)
	return snap if packed.has("error") else snap.merged({"bytes": packed["bytes"], "size": packed["size"]}, true)
# The one place a battle starts. External mode: battle_setup(run, cfg) builds the real battle (the rules' startBattle, which reseeds
# its PRNG from cfg.seed) and returns its B; the battle scene then plays it and calls finish_battle(result).
var battle_setup: Callable = Callable()
func start_battle(c: Dictionary) -> void:
	if battle_mode == "external" and battle_setup.is_valid():
		var c2 = c.duplicate(); c2["campaign"] = true   # the rules roll the mid-battle event right after setup, as campaign3d.js does
		var sc = sectorCond()
		if _hunter_reinforce(c): c2["event_force"] = "reinf_enemy"   # his own come instead of the war's draw, as in the stand-in fight
		elif sc != null and jt(sc.get("war")) and not BattleAPI.RulesScript.is_boss_battle(c): c2["event_war"] = true   # sectors at war force reinforcements (G1: draw it after setup)
		if c2.get("seed") == null: c2["seed"] = int(floor(rnd() * 4294967296.0))
		B = battle_setup.call(RUN, c2)
		_pin_hunter_reinforcements()
	else: stub_start(c)
# External mode: the battle scene reports the end. result is "win", "loss" or "retreat"; battle is the rules' B (units with the JS field names).
func finish_battle(result: String, battle = null) -> void:
	flush_async_saves()
	if battle != null: B = battle
	pending_battle = null
	if B == null: return
	if result == "retreat":
		# Bosses only use rout and ambush, so they cannot end in a forced breakthrough withdrawal.
		if jt(B.get("campaign")) and not jt(B.get("finished")) and B["cfg"].get("kind") != "boss":
			finishBattle("retreat")
		return
	B["over"] = result; ACT_c3continue()
func can_retreat() -> bool: return B != null and jt(B.get("campaign")) and not jt(B.get("over")) and B["cfg"].get("kind") != "boss"
func ACT_battle(o: String) -> void:
	if B == null or jt(B.get("over")): return
	stub_resolve(o); ACT_c3continue()
func ACT_c3continue() -> void:
	if B == null or jt(B.get("busy")) or not jt(B.get("over")) or not jt(B.get("campaign")) or jt(B.get("finished")): return
	finishBattle(B["over"])
func ACT_c3retreat() -> void:
	if B == null or jt(B.get("busy")) or jt(B.get("over")) or not jt(B.get("campaign")) or B["cfg"].get("kind") == "boss": return
	var acts = []; A(acts, "c3retreatYes"); A(acts, "c3retreatNo")
	show_modal("retreat", {}, acts)
func _kinds(ws: Array) -> Array:
	var out = []
	for w in ws:
		if not out.has(w.get("k")): out.append(w.get("k"))
	return out
# Issue 4397: a captain's record and experience count the hull really taken off the enemy, not the overkill the damage numbers
# show. The rules mark each hit that pays less than its hull as it lands ("hull_credited"), so fires, acid and blasts pay nothing,
# whatever else their ship did. The hit record already books a wing's hits to its launch ship. A battle without the record (the
# campaign's stand-in fights, older saves) keeps the raw total, which also caps a record saved before hits were marked.
func _enemy_hull_taken(u: Dictionary) -> float:
	var raw := float(z0(u.get("dealt")))
	if not (B.get("combat_events") is Array): return raw
	var total := 0.0
	for event in B["combat_events"]:
		if event["attacker_ship_id"] != u["id"] or event["target_side"] == u["side"]: continue
		total += float(event["hull_credited"] if event.has("hull_credited") else event["hull_applied"])
	return minf(raw, total)
func finishBattle(result: String) -> void:
	flush_async_saves()
	if B == null or jt(B.get("finished")): return
	B["finished"] = true
	saved_battle = null   # issue 1451: the fight is being settled; its round save goes with the next checkpoint
	result = BattleAPI.settled_result(result, B)
	# Issue 4049 Package 3A: the retreat window reads the Hunter with hunterRead; read him the same way before hunterLearn below can
	# make a commander a save lacks, so the clock step the window showed and the step the retreat takes agree. Read after the
	# result is settled, so a forced withdrawal (a lost objective with ships still out) steps the clock like a chosen retreat.
	var advance_hunter: bool = result == "retreat" and hunterRead() is Dictionary
	B["campaignResult"] = result
	if RUN.get("teachingGate") == true and B["units"].any(func(u): return jt(u.get("reinf"))): RUN["teachingReinforced"] = true
	var cfg = B["cfg"]
	var summary = {"cfg": cfg, "xp": [], "lost": [], "kills": 0, "rounds": B["round"], "partial": jt(B.get("partial")), "boonStats": or_(B.get("boonStats"), {}).duplicate(), "treeStats": or_(B.get("treeStats"), {}).duplicate()}
	var wingK = {}
	for u in B["units"]:
		if jt(u.get("parent")):
			for p in B["units"]:
				if p["id"] == u["parent"]:
					p["dealt"] = float(z0(p.get("dealt"))) + float(z0(u.get("dealt"))); p["kills"] = float(z0(p.get("kills"))) + float(z0(u.get("kills")))
					if p.get("ship") != null: wingK[p["ship"]["uid"]] = float(z0(wingK.get(p["ship"]["uid"]))) + float(z0(u.get("kills")))
					break
	# R42: his behaviour that fired in the battle (the browser's hunterSig calls the campaign's hunterSignature as it happens; the Godot rules
	# keep them in B.hunterSigs, so they are recorded here, before anything the campaign adds after the fight)
	if B.get("hunterSigs") is Array:
		for sg in B["hunterSigs"]: hunterSignature(str(sg.get("kind")) if sg is Dictionary else str(sg))
	# B4: the Hunter learns from how you fought; a used faction verb is spent; his own fight settles here
	var pl = B["units"].filter(func(u): return u["side"] == "player" and not jt(u.get("isSq")))
	var evs = 0.0
	for u in pl: evs += float(z0(u.get("ev")))
	hunterLearn(B.get("usage"), 1 if evs / max(1.0, float(pl.size())) >= 20 else 0)
	if B.get("cfg") is Dictionary and jt(B["cfg"].get("verb")): RUN["verbNext"] = null
	var recovered_ship := false
	if jt(cfg.get("hunter")):
		var fl = null
		for u in B["units"]:
			if jt(u.get("hunterFlag")):
				fl = u; break
		var evasive = evs / max(1.0, float(pl.size())) >= 20
		# Check before the captured logs reveal anything.
		var exploited = B.get("hunterExploited")
		var hunter = hunterActive()
		if result == "win" and exploited != null and exploited != "slow" and hunter is Dictionary and hunter["revealed"].has(exploited) and hunter["weak"].has(exploited):
			summary["hunterExploited"] = exploited
		var flag_dead := fl != null and jt(fl.get("dead")) and not jt(fl.get("fled"))
		var details := {"found": or_(B.get("hunterFound"), []), "fled": jt(B.get("hunterFled")),
			"beat": hunterBeatOf(B.get("usage"), evasive), "cause": fl.get("killCause") if fl != null else null,
			"myFlagDead": B["units"].any(func(u): return jt(u.get("pflag")) and jt(u.get("dead")))}
		summary["hunter"] = []
		recovered_ship = _settle_hunter_battle(result, flag_dead, details, summary["hunter"])
	var lostN = 0   # R42: a Chorus Hunter grows from your losses
	for u in B["units"]:
		if u["side"] == "player" and u.get("ship") != null and jt(u.get("dead")) and not jt(u.get("exited")): lostN += 1
	if lostN > 0:
		var fm = hunterFeedLosses(lostN)
		if fm != "": summary["hunterFeed"] = fm
	var fw = hunterFoundMerge(B.get("hunterFound"))   # R42: weaknesses you triggered in battle stay known
	if fw.size() > 0:
		var fac = hunterRead()["fac"]
		summary["hunterFound"] = "Weakness confirmed: " + ", ".join(PackedStringArray(fw.map(func(k): return BattleAPI.hunter_entry_name(HUNTER_WEAK, k, fac)))) + "."
	for sh in RUN["fleet"]:
		var wk = wingK.get(sh["uid"])
		if jt(wk):
			var g = wingVetAfter(sh, wk)
			if g.size() > 0:
				summary["wingPerks"] = or_(summary.get("wingPerks"), []); summary["wingPerks"].append({"ship": sh["name"], "perks": g})
	var kills = 0
	for u in B["units"]:
		if u["side"] == "enemy" and jt(u.get("dead")) and not jt(u.get("fled")) and not jt(u.get("isSq")) and u.get("ship") == null: kills += 1
	summary["kills"] = kills
	RUN["stats"]["kills"] = float(RUN["stats"]["kills"]) + kills
	var killmail_by_unit := {}
	for record in B.get("lost_ship_records", []):
		killmail_by_unit[record["battle_unit_id"]] = record
	# Final Sector 3 flagship victory skips dead in-run captain XP/promotions, and wrecks.
	var loot: bool = result == "win" and not (cfg["kind"] == "boss" and RUN["sector"] == 3)
	for u in B["units"]:
		if u.get("ship") == null: continue
		var ship = u["ship"]
		var hull_taken := _enemy_hull_taken(u)
		if u["side"] == "player":
			if ship.get("car") == null: ship["car"] = {"dealt": 0, "kills": 0, "battles": 0}
			var c = ship["car"]; c["dealt"] = float(c["dealt"]) + jsround(hull_taken); c["kills"] = float(c["kills"]) + float(z0(u.get("kills"))); c["battles"] = float(c["battles"]) + 1
		if jt(u.get("dead")) and not jt(u.get("exited")):
			var loss := {"ship": ship["name"], "cap": ship["cap"].duplicate(true), "tpl": ship["tpl"], "escaped": false}
			summary["lost"].append(loss); RUN["stats"]["lost"] = float(z0(RUN["stats"].get("lost"))) + 1
			RUN["fleet"] = RUN["fleet"].filter(func(x): return not is_same(x, ship))
			if rnd() < 0.6:
				loss["escaped"] = true
				RUN["reserve"] = or_(RUN.get("reserve"), []); RUN["reserve"].append({"cap": ship["cap"], "from": ship["name"]})
				summary["escaped"] = or_(summary.get("escaped"), []); summary["escaped"].append(ship["cap"]["full_name"])
			else:
				var fallen := {"cap": ship["cap"].duplicate(true), "ship": ship["name"], "sector": RUN["sector"]}
				if killmail_by_unit.has(u["id"]):
					fallen["loss"] = killmail_by_unit[u["id"]].duplicate(true)
				RUN["fallen"].append(fallen)
			continue
		var owed := _hull_debt(ship)   # read before the hull moves: an older record counts only while its hull still matches
		ship["hp"] = clampv(jsround(float(u["hp"])), 1, derive(ship)["maxHp"])
		_set_hull_debt(ship, owed)
		# Cosmetic last-battle damage for the yard, never an input to battle setup or derived stats.
		ship.erase("yard_sections")
		if u.get("sec") is Dictionary and u["sec"].values().any(func(sec): return jt(sec.get("broken"))):
			ship["yard_sections"] = u["sec"].duplicate(true)
		if result == "retreat":
			ship["hp"] = max(1.0, float(ship["hp"]) - jsround(float(u["maxHp"]) * 0.1)); continue
		if loot:
			var xp = min(60.0, jsround(8.0 + hull_taken / 4.0 + float(z0(u.get("kills"))) * 12.0)); var rk = ship["cap"]["rank"]
			var xp_before: float = ship["cap"]["xp"]
			addXp(ship, xp)
			CombatRecords.ship_rollup(B, u["id"])["captain_xp"] = float(ship["cap"]["xp"]) - xp_before
			summary["xp"].append({"ship": ship["name"], "cap": ship["cap"].duplicate(true), "xp": xp, "up": float(ship["cap"]["rank"]) > float(rk)})
	if recovered_ship: _warn_over_command_limit(summary["hunter"])
	if result == "win":
		summary["patchHull"] = _heal_fleet(PKG3A_PATCH)
		summary["patched"] = true
		if jt(B.get("extracted")): summary["extracted"] = true
		# Issue 4285: tick the Hunter clock after battle hull write-back and post-win patch, so Eclipse tithe sticks
		# and Hullbreaker raiders only see genuinely post-battle surviving crippled ships.
		if not jt(cfg.get("hunter")) and jt(hunterActive()):
			var m = hunterClockAdd(1)
			if m != "": summary["hunterWarn"] = m
	elif advance_hunter and jt(hunterActive()):
		# Issue 4049 Package 3A: a retreat gives the Hunter time. After the hull strain above, so a strike's damage is not copied over.
		var N = hunterActive()
		var step := float(hunterClockProjection(1, N)["delta"])
		var mr := hunterClockAdd(1)
		if mr != "": summary["hunterWarn"] = mr
		elif step > 0.0: summary["hunterWarn"] = hunterSay("The retreat gives " + hunterFull(N) + " time: his clock moves +" + numstr(step) + ".", N)
	if loot:
		var dead = B["units"].filter(func(u): return u["side"] == "enemy" and jt(u.get("dead")) and not jt(u.get("fled")) and not jt(u.get("isSq")) and u.get("ship") == null)
		dead = ssort(dead, func(a, b): return float(z0(b["t"].get("cp"))) - float(z0(a["t"].get("cp"))))
		var wr = []
		for u in dead.slice(0, 3):
			var w = {"name": u["name"], "tpl": u["tpl"], "cls": u["t"].get("cls"), "fac": u.get("fac"), "cp": or_(u["t"].get("cp"), 1), "wk": _kinds(u["weapons"]), "ab": u.get("ab") if jt(u.get("ab")) else null,
				"regen": jt(u.get("hullRegen")) or (jt(u.get("regen")) and not jt(u.get("shMax"))), "sh": z0(u.get("shMax")), "cause": or_(u.get("killCause"), "blast"), "by": u.get("killedBy") if jt(u.get("killedBy")) else null}
			if w["cause"] == "big":
				var impact := _heavy_wreck_cause(u, or_(B.get("log"), []))
				if impact != "": w["impact"] = impact
			wr.append(w)
		summary["wrecks"] = wr
	if summary.get("escaped") != null:
		var esc_tail: String = {"chorus": " survived in a warm, detached spore-node. It bonds to your next bio-ship.", "eclipse": " streamed its backup clear before hull loss and awaits a fresh frame."}.get(str(RUN["fac"]), " escaped in a life pod and will take command of your next hull.")
		toast(" and ".join(PackedStringArray(summary["escaped"])) + esc_tail)
	if B.has("combat_events") or battle_mode == "external":
		summary["ship_rollups"] = CombatRecords.rollups(B)
		summary["lost_ship_records"] = B.get("lost_ship_records", []).duplicate(true)
		# The defeat and retreat paths do not open the victory reward, so keep their data on the run too.
		RUN["last_battle_report"] = {"result": result, "rounds": B["round"], "ship_rollups": summary["ship_rollups"],
			"lost_ship_records": summary["lost_ship_records"]}
	var msg = []
	for x in or_(summary.get("hunter"), []): msg.append(x)
	if jt(summary.get("hunterWarn")): msg.append(summary["hunterWarn"])
	if jt(summary.get("hunterFeed")): msg.append(summary["hunterFeed"])
	if jt(summary.get("hunterFound")): msg.append(summary["hunterFound"])
	for w in or_(summary.get("wingPerks"), []):
		var pn = []
		for p in w["perks"]: pn.append(str(WING_PERKS[p]["n"]))
		msg.append(ship_with_article(str(w["ship"]), true) + "'s wings earn " + " and ".join(PackedStringArray(pn)) + ".")
	if msg.size() > 0: toast(" ".join(PackedStringArray(msg)))
	tel("battle_end", {"result": result, "kind": cfg.get("kind"), "fac": cfg.get("fac"), "rounds": B["round"], "kills": kills, "lost": summary["lost"].size()})
	B = null
	fleet_results.emit(not summary["lost"].is_empty(), summary["xp"].any(func(entry): return entry["up"]))
	if result == "win" and RUN["fleet"].size() == 0:
		var sh2 = newShip(cheapHull(RUN["fac"])); RUN["fleet"].append(sh2); changeFleet(func(): ensureFlagship(true))
		var p_line: String = str({"chorus": "Warm spores grew a fresh " + ship_bare(str(sh2["name"])) + ". It leads the bio-fleet.", "eclipse": "An automated reserve berth dispatches " + ship_with_article(str(sh2["name"])) + " to hold the uplink.", "hullbreakers": "A straggling raider from the outer belt joins your pack to carry the flag: " + ship_with_article(str(sh2["name"])) + ".", "glasswrights": "A distant picket answers your distress pulse to carry the standard: " + ship_with_article(str(sh2["name"])) + "."}.get(str(RUN["fac"]), "An allied sector patrol sends " + ship_with_article(str(sh2["name"])) + " to carry the flag."))
		toast("The last ships traded themselves for the win. " + p_line); tel("reinforced", {"why": "pyrrhic"})
	if result == "loss" or RUN["fleet"].size() == 0:
		endRun(false)
		if result == "loss" and summary.has("ship_rollups"):
			var acts := []
			A(acts, "closeModal")
			show_modal("defeat_report", {"summary": summary, "weaknessConfirmed": msg.filter(func(line): return line.begins_with("Weakness confirmed: "))}, acts)
		return
	if result == "retreat":
		changeFleet(func(): ensureFlagship(true))
		# Issue 4590 (RULEBOOK 11.8): the event's pay was the price of this ambush, so it still waits on the next ordinary patrol.
		if _is_ambush(cfg): RUN["ambush"] = true
		retreatBack(); mapScreen(); toast("The fleet jumps clear, back to the last stop. The fight is still on the map."); return   # issue 1480 (R381)
	rewardFlow(summary)

# ---------------- the stub battle (test/node/golden_campaign.js has the same, line for line) ----------------
func stub_start(cfg: Dictionary) -> void:
	var seed = float(int(cfg["seed"]) & 0xFFFFFFFF) if cfg.get("seed") != null else floor(rnd() * 4294967296.0)
	rng.rnd_seed(int(seed))
	var enc = cfg["obj"] if ENCOUNTERS.has(cfg.get("obj")) else "rout"
	B = {"seed": seed, "cfg": cfg, "units": [], "round": 1, "obj": {"type": enc}, "shape": or_(cfg.get("shape"), "open"), "map": {"map": or_(cfg.get("map"), "random")}, "deployMode": or_(cfg.get("dep"), "line"),
		"alt": true, "boonStats": {}, "usage": {}, "partial": false, "over": false, "busy": false, "sector": RUN["sector"], "log": []}
	var n = 0
	for ship in RUN["fleet"]:
		if float(ship["hp"]) <= 0: continue
		var d = derive(ship); n += 1
		var ws = []
		for w in d["weapons"]: ws.append({"k": w["k"]})
		B["units"].append({"id": "s" + str(n), "side": "player", "ship": ship, "tpl": ship["tpl"], "t": HULLS[ship["tpl"]], "name": ship["name"], "fac": RUN["fac"], "hp": ship["hp"], "maxHp": d["maxHp"], "dealt": 0, "kills": 0, "dead": false, "weapons": ws})
	var F = FACTIONS[cfg["fac"]] if FACTIONS.has(cfg.get("fac")) else FACTIONS["meridian"]
	var ros = F["roster"].filter(func(h): return HULLS.has(h) and not jt(HULLS[h].get("boss")))
	var list = []
	var boss_grade: bool = cfg["kind"] == "boss" or str(cfg.get("fightGrade", "")) == "boss"
	if boss_grade and jt(F.get("boss")) and HULLS.has(F["boss"]): list.append(F["boss"])
	var ne = 2 + int(RUN["sector"]) + (1 if cfg["kind"] == "elite" else 0)
	var bmult := float(cfg.get("budgetMult", 1.0))
	if bmult > 1.1: ne += 1
	elif bmult < 0.9: ne = maxi(1, ne - 1)
	for i in range(ne): list.append(pick(ros))
	for tpl in list:
		var H = HULLS[tpl]; n += 1
		var ws2 = []
		for e in H["w"]: ws2.append({"k": W_[e[0]]["k"]})
		B["units"].append({"id": "s" + str(n), "side": "enemy", "tpl": tpl, "t": H, "name": H["n"], "fac": cfg["fac"], "hp": H["hp"], "maxHp": H["hp"], "dealt": 0, "kills": 0, "dead": false,
			"boss": jt(H.get("boss")), "weapons": ws2, "ab": H.get("ab") if jt(H.get("ab")) else null, "shMax": z0(H.get("sh")), "regen": z0(H.get("regen"))})
	if jt(cfg.get("hunter")):
		for u in B["units"]:
			if u["side"] == "enemy" and not (cfg["kind"] == "boss" and jt(u.get("boss"))):   # issue 1480: in a boss fight, beside the boss
				u["hunterFlag"] = true; break
func stub_resolve(o: String) -> void:
	var P = B["units"].filter(func(u): return u["side"] == "player"); var E = B["units"].filter(func(u): return u["side"] == "enemy"); var loss = o == "loss"
	B["round"] = ri(3, 7)
	for u in P:
		var dmg = floor(rnd() * float(u["maxHp"]) * (1.2 if loss else 0.6)); u["hp"] = float(u["hp"]) - dmg; u["dealt"] = ri(10, 140)
		if loss or float(u["hp"]) <= 0 or rnd() < 0.06:
			u["hp"] = 0; u["dead"] = true
	var live = P.filter(func(u): return not u["dead"]); var causes = KILL_CAUSES.keys()
	for e in E:
		if loss:
			if rnd() < 0.3:
				e["dead"] = true; e["killCause"] = pick(causes)
			continue
		if o == "partial" and not e["boss"] and rnd() < 0.3:
			e["dead"] = true; e["fled"] = true; continue
		e["dead"] = true; e["killCause"] = pick(causes)
		if live.size() > 0:
			var k = pick(live); k["kills"] = float(k["kills"]) + 1; e["killedBy"] = k["name"]
	if o == "partial": B["partial"] = true
	B["usage"] = {"kind": {}, "ion": 0, "ram": 0, "fire": {}}
	for u in P:
		for w in u["weapons"]: B["usage"]["kind"][w["k"]] = float(z0(B["usage"]["kind"].get(w["k"]))) + 1
	B["over"] = "loss" if loss else "win"

# The browser's "Copy report for Claude" (campaign3d.js copyReport): settings, the run in short and the last 200 run-log events,
# as one JSON text for the game shell to put on the clipboard. battle: the battle shell's own summary, or null.
func report_text(build_id: String = "godot", battle = null) -> String:
	var run = null
	if RUN != null:
		var fl = []
		for s in RUN["fleet"]: fl.append(str(s["tpl"]) + ":" + numstr(s["hp"]))
		run = {"fac": RUN["fac"], "admiral": RUN["admiral"], "sector": RUN["sector"], "fleet": fl}
	return JSON.stringify({"build": build_id, "at": Time.get_datetime_string_from_system(true), "os": OS.get_name(), "opts": META.get("opts"), "run": run, "battle": battle,
		"events": tel_log.slice(max(0, tel_log.size() - 200))})
