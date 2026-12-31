# Voidsworn battle rules, ported line for line from data.js, core.js and battle.js (A3 parity spike, Oct 25 2026).
# Objects stay Dictionaries with the JS field names, so the golden records compare field by field. Numbers stay doubles like JS
# (division always with a float operand, Math.round through JSM.jsround, % on doubles through fmod).
# Async rules functions run synchronously: in the headless game every await resolves at once and every call is awaited in turn,
# except deaths queued by turn ticks (fire, acid, the Hollow Sun, station guns), whose tail runs later in JS; those tails are deferred
# here and run by flush_deferred() at the point where the game awaits them.
# Presentation (log text, floating numbers, sounds, camera) is not ported: the harness gives it no-op stubs on both sides.
# Anything the slice does not reach and the port does not carry stops the run with "NOT PORTED", so a gap can never pass silently.
extends RefCounted

const CombatRecords = preload("res://rules/combat_records.gd")
const CaptainData = preload("res://rules/captain_data.gd")
const HullAvailability = preload("res://rules/hull_availability.gd")
const TablesLoader = preload("res://rules/tables_loader.gd")
const Derive = preload("res://rules/derive.gd")
const MapGen = preload("res://rules/map_gen.gd")
const TERRAIN_WORDS = preload("res://rules/terrain_words.gd")   # issue 2464 (RC10): display words only, never a result
# The JS port keeps JS shapes (untyped Dictionaries, JS-style numbers), so the untyped-code warnings are silenced for this file only.
# Of the six classes the project leaves on, three stay ON here and give 0 warnings (Oct 26, checked by turning them into errors):
# integer_division and narrowing_conversion (the JS-port number traps) and unsafe_property_access. The other three are silenced
# because they are the JS shapes themselves (2,676 call arguments, 1,097 method calls, 68 discarded results at Oct 26): unsafe_call_argument
# (Variant into a typed float), unsafe_method_access (calls on untyped values) and return_value_discarded (JS ignores results the same way).
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "shadowed_variable", "shadowed_variable_base_class", "shadowed_global_identifier", "unused_variable", "unused_parameter", "confusable_local_declaration", "confusable_local_usage", "return_value_discarded", "incompatible_ternary")
const JSM = preload("res://rules/jsm.gd")

var TB: Dictionary = {}
# Issue 3352 run 4: rule numbers the shipyard and other screens print, named once here so the words can never drift.
const HIT_FLOOR := 5.0              # no shot is ever below this hit chance...
const HIT_CAP := 95.0               # ...or above this one (a sure shot is the cap too)
const PD_INTERCEPTS := 2            # a ship with flak gets this many point-defence intercepts each round
const PD_INTERCEPT_CHANCE := 0.55   # each intercept downs one rocket or torpedo shot this often
const TURN_MP_COST := 1             # one 60-degree turn in place spends this much movement (unless a free turn covers it)
const ARC_USAGE_KEY := {"F": "Prow", "P": "Port flank", "S": "Starboard flank", "T": "Turret (all arcs)", "R": "Rear"}   # usage.fire keys, fixed per arc; ARC_NAME is display only (issue 1551)
var WPN; var ARC_NAME; var FAC_WNAMES; var FAC_WTRAIT; var HULLS; var MOVE_RULES; var FACTIONS; var ABILITIES; var ORDERS; var MODULES; var PERKS
var RANK_XP; var RELICS; var ADMIRALS; var SHIP_NAMES; var CAPTAINS; var MORE_SHIP_NAMES; var SECTOR_CONDS; var RARITY; var ASPECTS
var DIRS; var PACE; var BLOCKING; var SHAPES; var BEVENTS; var FAC_MAP; var ENCOUNTERS; var RAM_FAC
var BOSS_FAC; var BOSS_SCALE; var BOSS_DMG; var RAMP; var ARENAS; var MOVE_BASE; var SEC_OF_QUAD; var CMD_POW; var BOSS_CMD; var FACTION_AI
var ROCK_KINDS; var REGION_BIOME; var SEC_NAME; var QUAD_NAME; var FNAMES; var LINEAGE_TREES; var TREE_FX
var BW = 30; var BH = 22; var CX = 2; var HEX_S = 10.0; var HEX_W = 0.0; var ENC_ROUNDS = 6
var WELL_RIM = 3; var WELL_PULL = 5; var WELL_ASSIST = 6; var WELL_DMG = 7

var META: Dictionary = {}
var RUN: Variant = null
var B: Variant = null
var end_cause := ""   # for the end card, outside the recorded battle state
var ARENA: Dictionary = {}
var CUT: Variant = null    # Set of "q,r" (Dictionary) or null
var SOLID: Variant = null
var TERRAIN_META: Dictionary = {}
var UID = 1
var AI_LEVEL = "veteran"
var deferred: Array = []   # killUnit tails from queued deaths (JS: continuations that run when the game awaits the turn's deaths)
var SQRT3 = JSM.words(0x3ffbb67a, 0xe8584caa)
# Event stream for rendering (API.md). Emitted where the JS game calls its presentation hooks; never read by the rules.
const STRUCTURED_EVENT_TYPES := ["heal", "shield_regen", "status_apply", "aoe_blast", "reflect", "self_burn", "death_save"]
const MAX_STRUCTURED_EVENTS := 512
var events: Array = []
var structured_events_q: Array = []
var events_on := true
var _volleyExtraQ: Array = []
func emit(e: Dictionary) -> void:
	if events_on: events.append(e)
func _push_structured(e: Dictionary) -> void:
	if structured_events_q.size() >= MAX_STRUCTURED_EVENTS:
		structured_events_q.pop_front()
	structured_events_q.append(e)
func emit_structured(e: Dictionary) -> void:
	if not events_on: return
	if _volleyDepth > 0:
		_volleyExtraQ.append(e)
	else:
		events.append(e)
		_push_structured(e)
func _flush_volley_extra() -> void:
	if _volleyExtraQ.is_empty(): return
	var q := _volleyExtraQ; _volleyExtraQ = []
	if events_on:
		for ev in q:
			events.append(ev)
			_push_structured(ev)
func _emit_heal(u, amt: float, source: String) -> void:
	if amt > 0.0 and u is Dictionary and u.get("id") != null:
		emit_structured({"t": "heal", "unit": u["id"], "amount": amt, "source": source, "hp": u["hp"], "maxHp": u["maxHp"]})
func _emit_shield_regen(u, amt: float, source: String) -> void:
	if amt > 0.0 and u is Dictionary and u.get("id") != null:
		emit_structured({"t": "shield_regen", "unit": u["id"], "amount": amt, "source": source, "shp": u["shp"], "shMax": u["shMax"]})
func _emit_status_apply(u, kind: String, turns: int, value: float) -> void:
	if u is Dictionary and u.get("id") != null:
		emit_structured({"t": "status_apply", "unit": u["id"], "kind": kind, "turns": turns, "value": value})
func _uid(u): return u["id"] if u is Dictionary and u.get("id") != null else null
# Screen-only messages must not alter the recorded battle log or its hashes.
func logShow(m: String, c = null) -> void:
	if B != null: emit({"t": "log", "text": m, "kind": c})

# The battle log (battle.js log(m, c)): B.log gets {m, c} exactly as the game writes it (hashed by the parity test), and a log event.
# hunter tags the log event only (never B.log, so the saved hashes hold): "intro" or "hail" for the Hunter opening lines,
# so the battle screen can show one opening hail when the story voice gives its own (C27, issue 1911).
func logm(m: String, c = null, hunter = null, display_text := "") -> void:
	if B == null or B.get("log") == null: return
	var e = {"m": m}
	if c != null: e["c"] = c
	B["log"].append(e)
	var ev = {"t": "log", "text": m if display_text.is_empty() else display_text, "kind": c}
	if hunter != null: ev["hunter"] = hunter
	emit(ev)


static func dead_star_name(run, in_sentence := false) -> String:
	if run is Dictionary and int(run.get("sector", 0)) == 3:
		return "Hollow Sun"
	return "dead star" if in_sentence else "Dead star"


func log_well(prefix: String, suffix: String, color: String) -> void:
	# Keep the recorded log stable for saved battles and show the sector's name in the event.
	logm(prefix + "Hollow Sun" + suffix, color, null, prefix + dead_star_name(RUN, true) + suffix)


func ns(x) -> String: return JSM.numstr(x)   # a number as JS prints it in a template string
func tv(x) -> String: return "undefined" if x == null else (ns(x) if (x is float or x is int) else String(x))   # any value in a template string
func pe(u) -> String: return "e" if u["side"] == "player" else "p"   # log colour for a loss on u's side
func pp(u) -> String: return "p" if u["side"] == "player" else "e"
# Eclipse has no green anywhere (Ryan, Nov 21; issue 1641): battle.js eclCol. Eclipse violet is the sRGB form of
# fx/faction_looks.json deathless.weapon (linear 0.72, 0.55, 1.0); every other faction keeps the green.
const ECL_VIOLET := "#ddc4ff"
func eclCol(u) -> String: return ECL_VIOLET if u != null and String(u.get("fac", "")) == "eclipse" else "#7dff9b"
# issue 1649 (R404): Fold skip. The next weapon attack on a folded ship misses outright, rolled first so the dice stay in step.
func foldMiss(t, shots: Array) -> bool:
	if t == null or not jt(t.get("fold")) or jt(t.get("dead")): return false
	t["fold"] = false
	for i in range(shots.size()): shots[i] = false
	emit_structured({"t": "death_save", "unit": t["id"], "kind": "fold_miss", "hp": t["hp"]})
	flt(t, "Folded", ECL_VIOLET, -30); logm(String(t["name"]) + " folds out of the way; the attack misses.", pp(t))
	return true
# issue 1649 (R404): Blood frenzy regrowth: 30% of hull damage dealt, inside the shared Chorus feed cap (chorusRegrow), so frenzy
# and ordinary feeding never heal past FEED_CAP together in a round (Board, Nov 22: no separate frenzy cap)
const FRENZY_REGROW := 0.3
func frenzyRegrow(u, hull) -> float:
	if u == null or not jt(u.get("frenzy")) or jt(u.get("dead")) or jt(u.get("pyre")) or jt(u.get("isSq")) or hull <= 0: return 0.0
	return chorusRegrow(u, JSM.jsround(hull * FRENZY_REGROW), "Thermal rush", "frenzy")
# issue 1649: a foe ship with a ready gun that can reach this hex this round (gun range plus its speed)
func foldThreat(u, foes) -> bool:
	for f in foes:
		if jt(f.get("isSq")): continue
		for w in f["weapons"]:
			if weaponReady(w) and w.get("k") != "flak" and hdist(u, f) <= float(z0(w.get("r"))) + float(f["speed"] if jt(f.get("speed")) else 2): return true
	return false
# A floating callout over a ship (battle.js fxText): presentation only, never touches rules state
func flt(u, text: String, color: String, dy = null) -> void:
	if u != null: emit({"t": "float", "unit": u.get("id"), "text": text, "color": color, "dy": dy})
# Per-action hash points for the parity test: called exactly where the JS game calls a presentation hook (animPath, animWeapon,
# animExplode, fxRam, animNova) and after each ability, order and turn-start tick. The game leaves hook_cb null.
var hook_cb = null
func hook(kind: String, u = null) -> void:
	if hook_cb != null: hook_cb.call(kind, u)

# ======================= loading =======================
const TABLES_PATH := "res://rules/data/tables.json"

# Owned by one campaign host. Only the decoded, verified input belongs here,
# never the bound table aliases, derived rosters, RNG or other battle state.
class TableCache:
	var _key: Array = []
	var _tables := {}

	func clear() -> void:
		_key = []
		_tables = {}

func load_tables(path: String, cache: TableCache = null) -> String:
	# A host cannot outlive its installed pack. Only the shipped path in an export
	# can skip opening the file. Development files and custom paths can change.
	var packed := cache != null and path == TABLES_PATH and OS.has_feature("template")
	var key: Array = [path]
	if packed and cache._key == key:
		return _bind_cached_tables(cache)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		if cache != null: cache.clear()
		return "cannot read " + path
	var source := file.get_as_text()
	if cache != null:
		if not packed:
			# Timestamps have second precision. Compare the actual input too so
			# even a same-size rewrite in the same second cannot bypass verification.
			key = [path, file.get_length(), FileAccess.get_modified_time(path), source]
			if cache._key == key:
				return _bind_cached_tables(cache)
		cache.clear()
	return _verify_tables(path, source, cache, key)

func _verify_tables(path: String, source: String, cache: TableCache, key: Array) -> String:
	var res := TablesLoader.parse_and_verify_source(path, source, "rules", true)
	if not bool(res["ok"]): return str(res["error"])
	var tables: Dictionary = res["tables"]
	# Require an explicit success before publishing. A script error during
	# binding would otherwise return the default String, which means success.
	if not _bind_tables(tables.duplicate(true) if cache != null else tables):
		return "cannot bind rules tables in " + path
	if cache != null:
		cache._tables = tables
		cache._key = key
	return ""

func _bind_cached_tables(cache: TableCache) -> String:
	if _bind_tables(cache._tables.duplicate(true)): return ""
	cache.clear()
	return "cannot bind cached rules tables"

func _bind_tables(tables: Dictionary) -> bool:
	TB = tables; _ter_was = null   # BLOCKING may differ, so mirror the board again
	WPN = TB.W; ARC_NAME = TB.ARC_NAME; FAC_WNAMES = TB.FAC_WNAMES; FAC_WTRAIT = TB.FAC_WTRAIT; HULLS = TB.HULLS; MOVE_RULES = TB.MOVE_RULES
	FACTIONS = HullAvailability.live_factions(TB.FACTIONS, HULLS)
	ABILITIES = TB.ABILITIES; ORDERS = TB.ORDERS; MODULES = TB.MODULES; PERKS = TB.PERKS; RANK_XP = TB.RANK_XP; RELICS = TB.RELICS
	ADMIRALS = TB.ADMIRALS; SHIP_NAMES = TB.SHIP_NAMES; CAPTAINS = TB.CAPTAINS; MORE_SHIP_NAMES = TB.MORE_SHIP_NAMES; SECTOR_CONDS = TB.SECTOR_CONDS
	RARITY = TB.RARITY; ASPECTS = TB.ASPECTS; DIRS = TB.DIRS; PACE = TB.PACE; BLOCKING = TB.BLOCKING; SHAPES = TB.SHAPES; BEVENTS = TB.BEVENTS
	FAC_MAP = TB.FAC_MAP; ENCOUNTERS = TB.ENCOUNTERS; RAM_FAC = TB.RAM_FAC
	BOSS_FAC = TB.BOSS_FAC; BOSS_SCALE = TB.BOSS_SCALE; BOSS_DMG = TB.BOSS_DMG; RAMP = TB.RAMP; ARENAS = TB.ARENAS
	MOVE_BASE = TB.MOVE_BASE; SEC_OF_QUAD = TB.SEC_OF_QUAD; CMD_POW = TB.CMD_POW; BOSS_CMD = TB.BOSS_CMD; FACTION_AI = TB.FACTION_AI
	ROCK_KINDS = TB.ROCK_KINDS; REGION_BIOME = TB.REGION_BIOME; SEC_NAME = TB.SEC_NAME; QUAD_NAME = TB.QUAD_NAME; FNAMES = TB.get("FNAMES", {})
	LINEAGE_TREES = TB.get("LINEAGE_TREES", {}); TREE_FX = TB.get("TREE_FX", {})
	BW = int(TB.BW); BH = int(TB.BH); CX = int(TB.CX); HEX_S = float(TB.HEX_S); HEX_W = float(TB.HEX_W); ENC_ROUNDS = int(TB.ENC_ROUNDS)
	WELL_RIM = int(TB.WELL_RIM); WELL_PULL = int(TB.WELL_PULL); WELL_ASSIST = int(TB.WELL_ASSIST); WELL_DMG = int(TB.WELL_DMG)
	META = TB.META.duplicate(true)
	return true
static func _dec(v):
	return TablesLoader.decode(v)

# ======================= JS helpers =======================
# A rules instance owns both its PRNG and its hard-stop state.
var rng := JSM.RandomStream.new()
var not_ported := ""
func np(what: String) -> void:
	if not_ported == "": not_ported = what
	push_error("NOT PORTED: " + what)
static func jt(x) -> bool: # JS truthiness (named jt: Object.tr is taken)
	if x == null: return false
	match typeof(x):
		TYPE_BOOL: return x
		TYPE_INT: return x != 0
		TYPE_FLOAT: return x != 0.0 and not is_nan(x)
		TYPE_STRING, TYPE_STRING_NAME: return x != ""
	return true
# JS strict equality (a === b) for untyped values. GDScript stops the call with a script error when == or != meets two different
# types (Dictionary vs false, "x" vs 1, [] vs "s", true vs 1; only null, int/float and String/StringName mix), where JS just says false.
# Use this, or js_false, wherever a value from outside the rules (a battle config, a save, a scene call) is compared.
static func js_eq(a, b) -> bool:
	if a == null or b == null: return a == null and b == null
	var ta := typeof(a); var tb := typeof(b)
	if (ta == TYPE_INT or ta == TYPE_FLOAT) and (tb == TYPE_INT or tb == TYPE_FLOAT): return a == b
	if (ta == TYPE_STRING or ta == TYPE_STRING_NAME) and (tb == TYPE_STRING or tb == TYPE_STRING_NAME): return String(a) == String(b)
	if ta != tb: return false
	if ta == TYPE_DICTIONARY or ta == TYPE_ARRAY or ta == TYPE_OBJECT: return is_same(a, b)
	return a == b
static func js_false(x) -> bool: return x is bool and x == false # x === false
func z0(x) -> Variant: # x||0
	return x if jt(x) else 0
func g(d, k) -> Variant: # d && d[k]
	if d is Dictionary: return d.get(k)
	return null
func at(a, i) -> Variant: # a[i] (undefined past the end)
	if a is Array:
		var n = int(i)
		if n >= 0 and n < a.size(): return a[n]
	return null
func dup(u: Dictionary) -> Dictionary: # Object.create(u) for reads: a shallow copy, marked as a view (never stored in the battle)
	var v = u.duplicate(false); v["__view"] = true; return v
func fl(x) -> float: return floor(float(x))
func rnd() -> float: return rng.rnd()
func ri(a, b) -> float: return float(a) + floor(rnd() * (float(b) - float(a) + 1.0))
func pick(a: Array) -> Variant:
	return a[int(floor(rnd() * a.size()))] if a.size() > 0 else null
func clamp_(v, a, b) -> Variant: return max(a, min(b, v))
func new_id() -> String:
	var id = "x0" + str(UID); UID += 1; return id
func log_(_m = null, _k = null) -> void: pass   # battle log text: presentation, not compared

# ======================= data.js =======================
func wName(fac, id) -> Variant:
	return Derive.w_name(fac, id, FAC_WNAMES, WPN)
func trait_fx(tk: String, w: Dictionary) -> void:
	Derive.trait_fx(tk, w, np)
func nameWeapons(fac, list: Array) -> Array:
	return Derive.name_weapons(fac, list, FAC_WNAMES, FAC_WTRAIT, WPN, TB.WTRAITS, np)

# ======================= core.js =======================
func hkey(q, r) -> String: return str(int(q)) + "," + str(int(r))
func hdist(a, b) -> float:
	# _fp2, spelled out: this is the most called rule in an enemy turn
	if (TWO_HEX_CLS.has(a.get("cls")) and not jt(a.get("isSq"))) or (TWO_HEX_CLS.has(b.get("cls")) and not jt(b.get("isSq"))): return _foot_dist(a, b)
	var dq = float(a["q"]) - float(b["q"]); var dr = float(a["r"]) - float(b["r"])
	return (absf(dq) + absf(dr) + absf(dq + dr)) / 2.0
# ---------------- R497 (Ryan, Nov 30 2026, issue 2501): top-tier ships take two hexes ----------------
# One footprint rule for every ship, player and enemy, bosses included: a ship whose class is in TWO_HEX_CLS covers its own
# hex (the stern, its pivot: u.q, u.r) and the hex straight ahead of it along its facing (the bow). Nothing is stored: the bow
# is worked out from the pivot and facing wherever it is read, so every rule that moves or turns a ship moves its footprint.
# Distances between things are between their nearest hexes (range, adjacency, ramming, auras); bearings (firing
# arcs, shield sides, rear hits) are taken between ship centres; a sight line is clear if any hex of one sees any hex of the
# other. A plain hex (a dictionary without a top-tier class) is a footprint of one, so every other ship plays as before.
const TWO_HEX_CLS := {"Dreadnought": 1, "Super-dreadnought": 1, "Battle-barge": 1, "Bio-titan": 1, "Ark": 1, "Tomb-ark": 1}
func _fp2(x) -> bool: return x is Dictionary and TWO_HEX_CLS.has(x.get("cls")) and not jt(x.get("isSq"))
func hx2(u) -> bool: return _fp2(u)
func footAt(q, r, f) -> Array:
	var d = DIRS[posmod(int(f), 6)]
	return [{"q": float(q), "r": float(r)}, {"q": float(q) + d[0], "r": float(r) + d[1]}]
func footOf(u) -> Array:
	if not _fp2(u): return [{"q": float(u["q"]), "r": float(u["r"])}]
	return footAt(u["q"], u["r"], z0(u.get("facing")))
func bowOf(u) -> Dictionary: return footOf(u)[footOf(u).size() - 1]
func _hd(aq: float, ar: float, bq: float, br: float) -> float:
	var dq = aq - bq; var dr = ar - br
	return (absf(dq) + absf(dr) + absf(dq + dr)) / 2.0
# The nearest pair of hexes, in footOf's order (stern then bow, a's hexes outside b's), without building the footprints.
func _foot_dist(a, b) -> float:
	var aq := float(a["q"]); var ar := float(a["r"]); var bq := float(b["q"]); var br := float(b["r"])
	var best := minf(1e9, _hd(aq, ar, bq, br))
	var two_b := _fp2(b); var cq := bq; var cr := br
	if two_b:
		var d: Array = DIRS[posmod(int(z0(b.get("facing"))), 6)]
		cq += d[0]; cr += d[1]
		best = minf(best, _hd(aq, ar, cq, cr))
	if _fp2(a):
		var d: Array = DIRS[posmod(int(z0(a.get("facing"))), 6)]
		aq += d[0]; ar += d[1]
		best = minf(best, _hd(aq, ar, bq, br))
		if two_b: best = minf(best, _hd(aq, ar, cq, cr))
	return best
func posView(u, q, r, f = null) -> Dictionary:   # a ship's footprint moved to q, r (and facing f), for distance checks; a plain hex for one-hex ships
	if not _fp2(u): return {"q": q, "r": r}
	return {"q": q, "r": r, "facing": u["facing"] if f == null else f, "cls": u["cls"]}
func footCentre(u) -> Dictionary:   # axial centre of the footprint (half way along a two-hex ship)
	if not _fp2(u): return {"q": float(u["q"]), "r": float(u["r"])}
	var d = DIRS[posmod(int(z0(u.get("facing"))), 6)]
	return {"q": float(u["q"]) + d[0] * 0.5, "r": float(u["r"]) + d[1] * 0.5}
# Is the footprint of u, with its pivot at q, r and facing f, on the board, clear of blocking terrain and of every other ship?
# occ is occMap() (or null to build it). A ship never blocks itself.
func footFits(u, q, r, f, occ = null) -> bool:
	if occ == null: occ = occMap(u)
	for h in (footAt(q, r, f) if _fp2(u) else [{"q": float(q), "r": float(r)}]):
		if not onBoard(h.q, h.r) or blocks(terr(h.q, h.r)): return false
		var o = occ.get(hkey(h.q, h.r))
		if o != null and not is_same(o, u) and not (u.get("id") != null and o.get("id") == u.get("id")): return false
	return true
# The shared placement fix for a two-hex ship whose bow does not fit where it was put (deployment, a restored older save, a
# rule that moved it): keep the pivot and facing if both hexes fit, else the nearest pivot (ring by ring, board order) where it
# fits with the same facing, else the nearest fit with any facing. Draws no dice.
# Returns false only if an active two-hex ship has no legal placement.
func settleFoot(u, occ = null) -> bool:
	if not _fp2(u) or jt(u.get("dead")) or jt(u.get("treeOff")): return true
	if occ == null: occ = occMap(u)
	var f0 := posmod(int(z0(u.get("facing"))), 6)
	if footFits(u, u["q"], u["r"], f0, occ): return true
	var hs = boardHexes()
	for pass_ in range(2):
		var best = null; var bd = 1e9
		for h in hs:
			var d = _hd(h.q, h.r, float(u["q"]), float(u["r"]))
			if d >= bd: continue
			if pass_ == 0:
				if footFits(u, h.q, h.r, f0, occ): best = [h, f0]; bd = d
			else:
				for k in [0, 1, 5, 2, 4, 3]:
					var f = (f0 + k) % 6
					if footFits(u, h.q, h.r, f, occ): best = [h, f]; bd = d; break
		if best != null:
			u["q"] = best[0].q; u["r"] = best[0].r; u["facing"] = best[1]
			return true
	return false
# Return the first ship that could not fit, but still attempt each ship as at deployment.
func settleAllFeet() -> Dictionary:
	var blocked := {}
	if B == null: return blocked
	for u in B["units"]:
		if _fp2(u) and not settleFoot(u) and blocked.is_empty(): blocked = u
	return blocked
func axPx(q, r) -> Dictionary: return {"x": SQRT3 * (float(q) + float(r) / 2.0), "y": 1.5 * float(r)}
# Speed (A3 timing, Oct 25): caches that cannot change a result.
#  - angTo is a pure function of the two hexes, so it is memoised for the whole run.
#  - While the AI (or the bot) only scores positions, nothing on the board changes, so the guard multiplier is memoised
#    inside those scoring loops only (eval_begin / eval_end) and dropped afterwards.
#  - Terrain and set pieces are mirrored under whole-number hex ids (_sync_board). Sight lines read nothing else, so they
#    are kept, each way on its own, until either one changes.
#  - runFx reads relics and unlocks, which do not change during a battle.
var _ang := {}
var _ang2 := {}    # the same for a two-hex ship's centre
var _evc := false
var _los := {}
var _guard := {}
var _tc := {}:     # B.terrain by hexId (_sync_board). Tests that edit terrain put {} here: it is mirrored again, at once inside a window.
	set(value):
		_tc = value; _ter_was = null
		if _evc and B != null: _sync_board()
var _walls := {}   # hexId of every hex that stops sight: blocking terrain, or a set piece in SOLID
var _ter_was = null     # B.terrain and SOLID as last mirrored
var _solid_was = null
var _ob := {}      # onBoard by packed hex, for the whole battle (the board and its cut-outs are fixed at setup)
var _mr := {}      # moveRules by faction (read-only tables)
var _hc := {}      # hitChance inside a scoring window, keyed by both ships' positions and hexes moved (and the shooter's facing under Silent Archive)
var _slot := {}    # unit id -> small number, for the packed cache keys
var _tree_skills := {}
var _hubs := {}    # syncAnchor by side
var _auras := {}   # side -> the ships whose guardAura covers a neighbour
var _runfx = null
func eval_begin() -> void:
	_evc = _memo_on(); _guard.clear(); _hc.clear(); _slot.clear(); _ev.clear()
	_tree_skills.clear(); _hubs.clear(); _auras.clear()
	if B != null:
		if _evc: _sync_board()
		for i in range(B["units"].size()): _slot[B["units"][i]["id"]] = i
		if _evc and B.get("tree") != null:
			for skill in B["tree"]:
				if not _tree_skills.has(skill.get("k")): _tree_skills[skill.get("k")] = skill
func eval_end() -> void:
	_evc = false; _guard.clear(); _hc.clear(); _slot.clear(); _ev.clear()
	_tree_skills.clear(); _hubs.clear(); _auras.clear()
func _memo_on() -> bool: return OS.get_environment("VS_NO_MEMO") != "1"
# Bring the hexId mirrors up to date before a scoring window or a reach search reads them. B.terrain and SOLID keep their
# "q,r" text keys: saves, the screens and the tests read and write those directly, and a restored round or a planned turn
# swaps in a copy of B. So the mirror is checked against the real contents (about 4 microseconds), never assumed fresh.
func _sync_board() -> void:
	var terrain: Dictionary = B["terrain"]
	if _ter_was != null and _ter_was == terrain and typeof(_solid_was) == typeof(SOLID) and _solid_was == SOLID: return
	_ter_was = terrain.duplicate(); _solid_was = SOLID.duplicate() if SOLID != null else null
	_tc.clear(); _walls.clear(); _los.clear()
	for key in terrain:
		var id := _key_id(key)
		if id < 0: continue
		_tc[id] = terrain[key]
		if blocks(terrain[key]): _walls[id] = true
	if SOLID != null:
		for key in SOLID:
			var id := _key_id(key)
			if id >= 0: _walls[id] = true
# hexId of a "q,r" key, or -1 to leave it out: text hkey never writes, so no lookup could find it, or a hex hexId has no room
# for (_packs), which is looked up by its text.
func _key_id(key) -> int:
	var at := String(key).split(",")
	if at.size() != 2 or hkey(at[0], at[1]) != key: return -1
	return hexId(at[0], at[1]) if _packs(at[0], at[1]) else -1
func angTo(a, b) -> float:
	if (TWO_HEX_CLS.has(a.get("cls")) and not jt(a.get("isSq"))) or (TWO_HEX_CLS.has(b.get("cls")) and not jt(b.get("isSq"))):   # _fp2, spelled out as in hdist. R497: bearings between ship centres
		# footCentre, without building it. A centre can sit half way between hexes, so this key counts in half hexes.
		var aq := float(a["q"]); var ar := float(a["r"]); var bq := float(b["q"]); var br := float(b["r"])
		if _fp2(a):
			var d: Array = DIRS[posmod(int(z0(a.get("facing"))), 6)]
			aq += d[0] * 0.5; ar += d[1] * 0.5
		if _fp2(b):
			var d: Array = DIRS[posmod(int(z0(b.get("facing"))), 6)]
			bq += d[0] * 0.5; br += d[1] * 0.5
		var ka := int(aq * 2.0) + 1024; var kb := int(ar * 2.0) + 1024; var kc := int(bq * 2.0) + 1024; var kd := int(br * 2.0) + 1024
		var packed := (ka | kb | kc | kd) & ~2047 == 0   # _packs, in half hexes
		var k2 := ((ka * 2048 + kb) * 2048 + kc) * 2048 + kd
		var seen = _ang2.get(k2) if packed else null
		if seen != null: return seen
		var qa = axPx(aq, ar); var qb = axPx(bq, br)
		var v2: float = JSM.atan2(qb.y - qa.y, qb.x - qa.x) * 180.0 / PI
		if packed: _ang2[k2] = v2
		return v2
	var k = ((int(a["q"]) + 64) * 128 + int(a["r"]) + 64) * 16384 + (int(b["q"]) + 64) * 128 + int(b["r"]) + 64
	var c = _ang.get(k)
	if c != null: return c
	var pa = axPx(a["q"], a["r"]); var pb = axPx(b["q"], b["r"])
	var v = JSM.atan2(pb.y - pa.y, pb.x - pa.x) * 180.0 / PI
	_ang[k] = v
	return v
func relAng(u, t) -> float:
	return _relative_bearing(angTo(u, t), float(u["facing"]))
func _relative_bearing(bearing: float, facing: float) -> float:
	var d := bearing - facing * 60.0
	return fmod(fmod(d, 360.0) + 540.0, 360.0) - 180.0
func inArc(u, t, arc) -> bool:
	if arc == "T": return true
	return _in_arc_angle(relAng(u, t), arc)
func _in_arc_angle(a: float, arc) -> bool:
	if arc == "T": return true
	var A := absf(a)
	if arc == "F": return A <= 60.5
	if arc == "S": return a >= 29.5 and a <= 150.5
	if arc == "P": return a <= -29.5 and a >= -150.5
	return false
# _in_arc_angle for every arc at once: a gun bears when its ARC_BIT is set.
const ARC_BIT := {"T": 1, "F": 2, "S": 4, "P": 8}
func _arc_bits(a: float) -> int:
	var bits := 1
	if absf(a) <= 60.5: bits |= 2
	if a >= 29.5 and a <= 150.5: bits |= 4
	elif a <= -29.5 and a >= -150.5: bits |= 8
	return bits
func shieldQuad(t, att) -> int: return _quad_at(relAng(t, att))
func _quad_at(b: float) -> int:   # the side a bearing off the bow strikes
	var A := absf(b)
	if A < 50: return 0
	if A > 130: return 2
	return 1 if b > 0 else 3
# R246 shield model (issue 371): one pool per ship, mirrored from battle.js shieldCov/syncShields.
# Each side catches its static share of the remaining shared pool.
func shieldCov(fac, cls) -> Array:
	var base: Array = TB.SHIELD_COV[cls] if TB.SHIELD_COV.has(cls) else TB.SHIELD_COV["Dreadnought"]
	var adj: Array = TB.SHIELD_COV_FAC[fac] if TB.SHIELD_COV_FAC.has(fac) else [0, 0, 0, 0]
	var out := []
	for i in range(4):
		out.append(clamp_(float(base[i]) + float(adj[i]), float(TB.SHIELD_COV_MIN), float(TB.SHIELD_COV_MAX)))
	return out
func _poolFac(fac) -> float:   # battle.js (SHIELD_POOL_FAC[t.fac]||1)
	return Derive.pool_fac(fac, TB.SHIELD_POOL_FAC)
func syncShields(t) -> void:
	if t == null or jt(t.get("isSq")) or not (float(z0(t.get("shMax"))) > 0): return
	var cov: Array = t["cov"] if jt(t.get("cov")) else shieldCov(t["fac"], t["cls"])
	var pool := float(z0(t.get("shp")))
	var sh := []
	for i in range(4):
		var c: float = min(float(TB.SHIELD_COV_MAX), float(cov[i]))
		sh.append(JSM.jsround(pool * c))
	t["sh"] = sh
# Issue 4296: every recharge fills the pool to its cap. A pool already above the cap (overshield) is kept, never cut down.
func _refill_shield(u, amount) -> float:
	var before := float(z0(u.get("shp")))
	u["shp"] = max(before, min(u["shMax"], before + amount)); syncShields(u)
	return float(u["shp"]) - before
# Issue 4589: Shield surge and the ward Command refill the whole pool, but never on a burning boss (rule E.1, escortsBreak) and
# never on a ship whose shield generator is burnt out (its mid section is broken, damageSection). A generator knocked out for a turn still refills.
func _takes_refill(u) -> bool: return not jt(u.get("burning")) and z0(g(u.get("st"), "shieldOff")) < 99
func _apply_bastion(u) -> void:
	if not jt(g(u.get("fx"), "bastion")) or z0(u.get("shMax")) <= 0 or not _takes_refill(u): return
	var gained := _refill_shield(u, u["shMax"])
	if gained > 0.0:
		boonFx(u, "d_bastion", "shields full", -44)
		_emit_shield_regen(u, gained, "bastion")
func cubeRound(x: float, z: float) -> Dictionary:
	var y = -x - z; var rx = JSM.jsround(x); var rz = JSM.jsround(z); var ry = JSM.jsround(y)
	var dx = absf(rx - x); var dy = absf(ry - y); var dz = absf(rz - z)
	if dx > dy and dx > dz: rx = -ry - rz
	elif dy <= dz: rz = -rx - ry
	return {"q": rx, "r": rz}
func hexLine(a, b) -> Array:
	# Choose endpoints before counting steps. Measuring from the bows and walking from the pivots skips cells.
	if _fp2(a) or _fp2(b):
		var near := INF
		var end_foot := footOf(b)
		for x in footOf(a):
			for y in end_foot:
				var d := _hd(x.q, x.r, y.q, y.r)
				if d < near: near = d; a = x; b = y
	var N = hdist(a, b); var out = []
	var i = 0
	while i <= N:
		var t = float(i) / N if N != 0.0 else 0.0
		out.append(cubeRound(float(a["q"]) + (float(b["q"]) - float(a["q"])) * t + 1e-6, float(a["r"]) + (float(b["r"]) - float(a["r"])) * t + 1e-6))
		i += 1
	return out
func capName(fac) -> String:
	var C = CAPTAINS.get(fac) if CAPTAINS.has(fac) else CAPTAINS["sunward"]
	var used = {}
	if RUN != null and RUN.get("fleet") != null:
		for s in RUN["fleet"]:
			if jt(s.get("cap")): used[String(s["cap"]["full_name"]).split(" ")[0]] = true
	var n = ""
	for i in range(8):
		if jt(C.get("names")):
			n = String(pick(C["names"])) + ((" " + String(pick(C["epithets"]))) if jt(C.get("epithets")) else "")
		else:
			var f = String(pick(C["first"])); n = f + " " + String(pick(C["last"]))
		if not used.has(n.split(" ")[0]): break
	return n
func factionOfTpl(tpl) -> String:
	return Derive.faction_of_tpl(tpl, HULLS, FACTIONS)
func shipName(fac) -> String:
	var used = {}
	if RUN != null:
		for s in RUN["fleet"]: used[s["name"]] = true
	var base: Array
	if not jt(fac) or fac == "sunward": base = SHIP_NAMES
	else: base = (FNAMES.get(fac) if FNAMES.has(fac) else []) + (MORE_SHIP_NAMES.get(fac) if MORE_SHIP_NAMES.has(fac) else [])   # FNAMES: the browser's ui3d.js table, exported
	var pool = []
	for n in (base if base.size() > 0 else SHIP_NAMES):
		if not used.has(n): pool.append(n)
	return pick(pool if pool.size() > 0 else SHIP_NAMES)
func newCaptain(vet, fac, ship: Dictionary) -> Dictionary:
	var faction := str(fac) if jt(fac) else "sunward"
	var name := capName(fac)
	var c := CaptainData.make("captain:" + str(ship["uid"]), faction, name, RANK_XP[CaptainData.VET_RANK] if jt(vet) else 0, CaptainData.VET_RANK if jt(vet) else 0)
	if jt(vet):
		ship["cap"] = c
		var hull: Dictionary = HULLS[ship["tpl"]]
		var d := derive(ship)
		var ab = hull.get("ab")
		var cooldown: float = ABILITIES.get(ab, {}).get("cd", 0) - z0(d["fx"].get("cdMod"))
		if ab != "launch" and rfx("coolant") > 0: cooldown -= 1
		var pool := CaptainData.perk_pool(CaptainData.offer_ids(PERKS), c.perks, d, not jt(TB.FAC_GATES.get(fac, {}).get("noBrace")),
			cooldown, ab == "launch" and d.hangar > 0)
		if hasBoon("L_iron"): pool.erase("laststand")
		if not pool.is_empty(): c.perks.append(pick(pool))
	CaptainData.update_trait(c, PERKS)
	CaptainData.assign_portrait(c, CaptainData.used_portraits(RUN))
	return c

func newShip(tpl, vet) -> Dictionary:
	var fac = factionOfTpl(tpl)
	var s = {"uid": new_id(), "tpl": tpl}
	s["name"] = shipName(fac); s["mk"] = 1; s["hp"] = 0; s["mods"] = []; s["cap"] = newCaptain(vet, fac, s)
	s["hp"] = derive(s)["maxHp"]
	return s
func sumFx(list: Array) -> Dictionary:
	return Derive.sum_fx(list, TB.FX_CAPS)
# Issue 1650 (R404): capstone mastery steps the run started with (0 to 3): I raises the doctrine row, II strengthens the first
# Command, III adds the chosen capstone's signature (capM3). Only counted when a capstone is chosen.
func capMastery() -> int:
	return Derive.cap_mastery(RUN)
func capM3(k) -> bool: return capMastery() >= 3 and treeHas(k)
# battle-long Mastery III state (B["tr"] is cleared each round)
func m3S() -> Dictionary:
	if B.get("m3") == null: B["m3"] = {}
	return B["m3"]
# the Mastery III callout and log line, once per battle per signature (CAPSTONE_MASTERY_FX holds the names)
func m3Fx(u, k, txt) -> void:
	var s = treeSkill(k); if s == null or B == null: return
	var st = m3S(); var key = "fx:" + str(s["key"]); st[key] = z0(st.get(key)) + 1
	if st[key] > 1: return
	var nm = str(TB.CAPSTONE_MASTERY_FX[s["key"]]["n"]) if TB.CAPSTONE_MASTERY_FX.has(s["key"]) else treeName(s["key"])
	flt(u, nm + ": " + str(txt), "#e8c66a", -60)
	logm("Mastery: " + nm + ". " + str(txt), "p" if (u != null and u.get("side") == "player") else "e")
# armour stripped by Mastery III signatures: m3Strip for the battle, m3StripR for one round; clamped at 0, apart from the shred cap
func m3Strip(t) -> float:
	var r = z0(t.get("m3Strip"))
	if t.get("m3StripR") is Dictionary and B != null and t["m3StripR"].get("r") == B["round"]: r += float(t["m3StripR"]["v"])
	return r
func fleetFxList() -> Array:
	return Derive.fleet_fx_list(RUN, RELICS, ADMIRALS, TB.MASTERY_I_FX, TB.BOONS, RARITY, np)
# data.js BOONS[id].fx(m): canonical implementation in godot/rules/derive.gd (issue 4099)
func boon_fx(id, m: float) -> Dictionary:
	return Derive.boon_fx(id, m, np)
func hasBoon(id) -> bool:
	if RUN == null or RUN.get("boons") == null: return false
	for b in RUN["boons"]:
		if b["id"] == id: return true
	return false
# issue 1653 (build variety Part B+C): the new salvage (relics) and refits. rfx reads one relic value from the run.
func rfx(k) -> float: return float(z0(runFx().get(k))) if RUN != null else 0.0
func _daybreak_r1_bonus(u) -> float:
	if u == null or u.get("side") != "player" or jt(u.get("isSq")) or B == null or B["round"] != 1: return 0.0
	return maxf(0.0, rfx("bossVolley"))
# Cold-Hull Dampener: in round 1 enemies cannot target your ships from 6 or more hexes away (area blasts still hit)
func quietBlocks(u, t) -> bool: return B != null and u != null and t != null and B["round"] == 1 and u["side"] == "enemy" and t["side"] == "player" and rfx("quiet") > 0 and hdist(u, t) >= rfx("quiet")
# Swivel Arc Mounts: fixed fore weapons widen by 30 degrees each side. Flanks widen toward the bow only,
# keeping the normal aft edge so neither fixed flank sweeps dead astern. Extra bearings deal -20% damage.
func chaserArc(u, w, t) -> bool:
	if u == null or not jt(g(u.get("fx"), "chaser")) or w["arc"] == "T": return false
	return _wide_fixed_arc(relAng(u, t), w["arc"])
func _wide_fixed_arc(a: float, arc) -> bool:
	if arc == "F": return absf(a) <= 90.5
	if arc in ["S", "P"]:
		var side: float = a if arc == "S" else -a
		return side >= -0.5 and side <= 150.5
	return false
# Burning Standard: once the flagship drops below 30% hull or falls, every other ship deals +20% damage for the battle
func lastLightCheck(t, fell := false) -> void:
	if B == null or t == null or t.get("side") != "player" or not jt(t.get("pflag")) or rfx("lastlight") <= 0 or jt(B.get("lastlight")): return
	if fell or t["hp"] < t["maxHp"] * 0.3:
		B["lastlight"] = 1; flt(t, "Burning Standard", "#f0b35a", -40); logm("Burning Standard: every other ship deals +" + ns(JSM.jsround(rfx("lastlight") * 100)) + "% damage for the rest of the battle.", "p")
# Brace Shield Relay: a bracing ship covers its most damaged uncovered ally within 2 hexes until that ally's next turn
func relayCover(u) -> void:
	var rc = float(z0(g(u.get("fx"), "relayCover")))
	if rc <= 0 or B == null: return
	var best = null
	for x in B["units"]:
		if jt(x.get("dead")) or jt(x.get("treeOff")) or is_same(x, u) or x["side"] != u["side"] or jt(x.get("isSq")) or hdist(x, u) > 2: continue   # issue 4552: a reserve off the board (treeOff) neither gives nor takes cover, here and in every aura below
		if jt(x.get("braced")) or jt(x.get("coverBy")) or x.get("relayBy") != null: continue
		if best == null or float(x["hp"]) / x["maxHp"] < float(best["hp"]) / best["maxHp"]: best = x
	if best != null: best["relayBy"] = {"id": u["id"], "v": rc}; flt(best, "Relay cover", "#7fd6c8", -24)
func runFx() -> Dictionary:
	if _runfx == null: _runfx = _runFx_raw()
	return _runfx
func _runFx_raw() -> Dictionary:
	return Derive.run_fx(RUN, RELICS)
func mkWeapon(id, arc, fx) -> Dictionary:
	return Derive.mk_weapon(id, arc, fx, WPN)
# issue 1653 Heavy Breach Lockers: -1 speed, never below 2 (a ship already at 2 or less keeps its speed)
# Issue 4049 Package 4A: each eaten core grows its own mutation into every Chorus ship (TB.CORE_EAT_FX), in place of the one +10%
# carapace (TB.CORE_EAT_HULL, kept for a core with no row). Canonical implementation in godot/rules/derive.gd (issue 4099).
func coreEatFx(ship: Dictionary) -> Array:
	return Derive.core_eat_fx(RUN, ship, HULLS, FACTIONS, TB)
# The second flagship raises the chosen protocol once. These riders use the same
# capped combat effects in the campaign preview and in battle.
const KEYSTONE_II := {
	"d_jugg": [{"ramPct": 0.2}, "+20% ram damage"],
	"d_bastion": [{"bracePlus": 0.05}, "Brace blocks 5% more hull damage"],
	"d_ionlance": [{"lancePct": 0.1}, "+10% lance damage"],
	"d_burnswarm": [{"sqIgnite": 0.15}, "+15% wing ignition chance"],
	"d_hunter": [{"momCrit": 10}, "+10% critical chance after moving 3+ hexes"],
	"d_inferno": [{"broadIgnite": 0.15}, "+15% flank ignition chance"],
	"d_ironbrood": [{"hullRegenPct": 0.03}, "+3% hull repaired each turn"],
	"d_deadlock": [{"stillCrit": 15.0}, "+15% critical chance while holding still"],
	"d_arcswarm": [{"arcShort": 8.0}, "+8 hull damage on enemy shield break"],
	"d_arcram": [{"ramArc": 10.0}, "+10 arc hull damage on ram"],
	"d_arcflash": [{"breakBoom": 10.0}, "+10 blast damage on enemy shield break"],
	"d_predator": [{"sqCrit": 15.0}, "+15% wing critical chance"],
	"d_apexrush": [{"ramHeal": 0.06}, "+6% hull repaired on ram"],
	"d_solarlance": [{"huntPct": 0.15}, "+15% damage below half hull"],
	"d_burnrun": [{"momIgnite": 0.25}, "+25% fire chance after moving 3+ hexes"],
	"L_iron": [{"standHull": 0.1}, "Survive the first lethal hit with 10% more hull"],
	"L_storm": [{"ionPlus": 0.25}, "Weapons deal an extra 25% of base damage to shields"],
	"L_hunger": [{"sqPct": 0.15}, "+15% wing damage"],
	"L_star": [{"lancePct": 0.15}, "+15% lance damage"],
	"L_rook": [{"ramPct": 0.25}, "+25% ram damage"],
	"L_ember": [{"chainBoom": 15}, "+15 explosion damage"],
}
static func withKeystone(stats: Dictionary, run, caps: Dictionary) -> Dictionary:
	if run != null and run.get("keystoneII") == true and KEYSTONE_II.has(run.get("keystone")):
		var prev_pct: float = float(Derive.z0(stats["fx"].get("hullRegenPct")))
		stats["fx"] = Derive.sum_fx([stats["fx"], KEYSTONE_II[run["keystone"]][0]], caps)
		var next_pct: float = float(Derive.z0(stats["fx"].get("hullRegenPct")))
		if next_pct != prev_pct:
			var mh: float = float(stats["maxHp"])
			stats["hullRegen"] = float(stats["hullRegen"]) - float(JSM.jsround(prev_pct * mh)) + float(JSM.jsround(next_pct * mh))
	return stats

func derive(ship: Dictionary) -> Dictionary:
	var stats := Derive.derive(ship, RUN, TB, HULLS, FACTIONS, MODULES, PERKS, ASPECTS, RELICS, ADMIRALS, WPN, FAC_WNAMES, FAC_WTRAIT, RARITY, np)
	return withKeystone(stats, RUN, TB.FX_CAPS)
func heatOn(k) -> bool: return RUN != null and RUN.get("heat") != null and RUN["heat"].has(k)
func sectorCond() -> Variant:
	var k = g(g(RUN, "map"), "cond")
	return SECTOR_CONDS[k] if jt(k) and SECTOR_CONDS.has(k) else null

# ======================= battle.js: board =======================
func blocks(t) -> bool: return t != null and BLOCKING.has(t) and jt(BLOCKING[t])
func hexXZ(h) -> Dictionary: return {"x": HEX_W * (float(h["q"]) + float(h["r"]) / 2.0), "z": -1.5 * HEX_S * float(h["r"])}
func planetEdge(R) -> float: return float(R) * 1.5 * HEX_S + HEX_S * 0.5
func offToAx(c, r) -> Dictionary: return {"q": float(c) - floor(float(r) / 2.0), "r": float(r)}
func onBoard(q, r) -> bool:
	var k = (int(q) + 512) * 1024 + int(r) + 512
	var c = _ob.get(k)
	if c == null:
		c = _onBoard_raw(q, r); _ob[k] = c
	return c
func _onBoard_raw(q, r) -> bool:
	if r < 0 or r >= BH: return false
	var c = float(q) + floor(float(r) / 2.0)
	return c >= 0 and c < BW and not (CUT != null and CUT.has(hkey(q, r)))
const BOARD_LIST := "board"   # text, so no hex's number can meet it
func _board_list() -> Array:   # boardHexes for reading only. It sits in _ob, so whatever starts a new board clears both.
	if not _memo_on(): return boardHexes()
	if not _ob.has(BOARD_LIST): _ob[BOARD_LIST] = boardHexes()
	return _ob[BOARD_LIST]
func boardHexes() -> Array:
	var o = []
	for r in range(BH):
		for c in range(BW):
			var h = offToAx(c, r)
			if onBoard(h.q, h.r): o.append(h)
	return o
func boardBounds() -> Dictionary:
	var c0 = 99.0; var c1 = -1.0; var r0 = 99.0; var r1 = -1.0
	for h in boardHexes():
		var c: float = h.q + floor(h.r / 2.0)
		c0 = min(c0, c); c1 = max(c1, c); r0 = min(r0, h.r); r1 = max(r1, h.r)
	return {"c0": c0, "c1": c1, "r0": r0, "r1": r1}
func alive(side = null) -> Array:
	var o = []
	for u in B["units"]:
		if not jt(u.get("dead")) and not jt(u.get("treeOff")) and (side == null or u["side"] == side): o.append(u)  # treeOff: a reserve held off the field (Thale B1b)
	return o
func caps(side) -> Array:
	var o = []
	for u in alive(side):
		if not jt(u.get("isSq")): o.append(u)
	return o
func unitAt(q, r) -> Variant:
	for u in B["units"]:
		if not jt(u.get("dead")) and not jt(u.get("treeOff")) and u["q"] == q and u["r"] == r: return u
	for u in B["units"]:   # R497: the bow hex of a two-hex ship
		if _fp2(u) and not jt(u.get("dead")) and not jt(u.get("treeOff")):
			var b = bowOf(u)
			if b.q == float(q) and b.r == float(r): return u
	return null
func occMap(exclude = null) -> Dictionary:
	var m = {}
	for u in B["units"]:
		if is_same(u, exclude) or (exclude is Dictionary and exclude.get("id") != null and u.get("id") == exclude.get("id")): continue
		if not jt(u.get("dead")) and not jt(u.get("treeOff")):
			m[hkey(u["q"], u["r"])] = u
			if _fp2(u):   # R497: both hexes of a two-hex ship
				var b = bowOf(u)
				if not m.has(hkey(b.q, b.r)): m[hkey(b.q, b.r)] = u
	return m
func _occ_ids() -> Dictionary:   # occMap under _hex_key, with the same ship kept where two share a hex
	var m := {}
	for u in B["units"]:
		if not jt(u.get("dead")) and not jt(u.get("treeOff")):
			m[_hex_key(u["q"], u["r"])] = u
			if _fp2(u):
				var b = bowOf(u); var k = _hex_key(b.q, b.r)
				if not m.has(k): m[k] = u
	return m
# Issue 4161: unitAt's answer for every occupied hex, for scans made while no ship moves. The first living unit in battle
# order keeps its pivot hex, then the first two-hex bow. occMap keeps the last pivot instead, so it can name another unit.
func unitMap() -> Dictionary:
	var m := {}
	for u in B["units"]:
		if not jt(u.get("dead")) and not jt(u.get("treeOff")):
			var k := hexId(u["q"], u["r"])
			if not m.has(k): m[k] = u
	for u in B["units"]:
		if _fp2(u) and not jt(u.get("dead")) and not jt(u.get("treeOff")):
			var b = bowOf(u); var k := hexId(b.q, b.r)
			if not m.has(k): m[k] = u
	return m
func hexId(q, r) -> int: return (int(q) + 512) * 1024 + int(r) + 512
# Whether hexId has room for a hex: -512 to 511 each way. Past that it gives two hexes one number, (0, 1032) and (1, 8) for
# one. No battle comes near the edge, but a lookup there must still read its own hex, so it goes by text or is not kept.
func _packs(q, r) -> bool: return ((int(q) + 512) | (int(r) + 512)) & ~1023 == 0
func _hex_key(q, r) -> Variant:   # hexId, or the text of a hex it has no room for
	var x := int(q) + 512; var y := int(r) + 512
	return x * 1024 + y if (x | y) & ~1023 == 0 else hkey(q, r)
func terr(q, r):
	if _evc:
		var x := int(q) + 512; var y := int(r) + 512
		if (x | y) & ~1023 == 0: return _tc.get(x * 1024 + y)   # _packs, spelled out
	return B["terrain"].get(hkey(q, r))
# R525: use the live or proposed ship pose. A hazard is present once even if both cells contain it.
func _foot_has_terrain(u, kind: String) -> bool:
	if terr(u["q"], u["r"]) == kind: return true
	if not _fp2(u): return false
	var bow = footOf(u)[1]
	return terr(bow.q, bow.r) == kind
func _cover_at(q, r) -> int:
	var kind = terr(q, r)
	return 15 if kind == "neb" else (10 if kind == "debris" else 0)
func _cover_penalty(u) -> int:
	var stern := _cover_at(u["q"], u["r"])
	if stern == 15 or not _fp2(u): return stern
	var bow = footOf(u)[1]
	return maxi(stern, _cover_at(bow.q, bow.r))
func _cover_penalty_vs(u, d: float) -> int:
	var stern := _cover_at(u["q"], u["r"])
	if not _fp2(u): return stern
	var bow_h = footOf(u)[1]
	var bow := _cover_at(bow_h.q, bow_h.r)
	if stern == 15 or bow == 15: return 15
	# Point-blank shots against a two-hex hull ignore debris unless both hexes sit in debris.
	if d <= 1.0:
		return 10 if (stern == 10 and bow == 10) else 0
	return maxi(stern, bow)
func _cpOf(id) -> float: return float(HULLS[id]["cp"]) if jt(HULLS[id].get("cp")) else 1.0
func _cmpCheap(a, b) -> float:
	var d = _cpOf(a) - _cpOf(b)
	return d if d != 0.0 else float(HULLS[a]["hp"]) - float(HULLS[b]["hp"])
func _sorted_keys(d: Dictionary) -> Array:
	var keys := d.keys()
	keys.sort()
	return keys

func rollBattleEvent(cfg, force = null): # campaign3d.js rolls this after startBattle (campaign battles only)
	if cfg == null or (cfg.get("teachingGate") == true and cfg.get("teachingBattle") == 1) or cfg.get("kind") == "boss": return null
	if cfg.get("teachingGate") == true and cfg.get("teachingBattle") == 2: force = "reinf_enemy"
	if not jt(force) and rnd() > 0.45: return null
	return {"k": force if (jt(force) and BEVENTS.has(force)) else pick(_sorted_keys(BEVENTS)), "warnR": 2, "r": ri(3, 4)}
func cheapHull(fac) -> Variant:
	var F = FACTIONS[fac] if FACTIONS.has(fac) else FACTIONS["sunward"]
	var l = []
	for id in F["roster"]:
		if HULLS.has(id) and not jt(HULLS[id].get("boss")) and HULLS[id].get("ab") != "launch": l.append(id)
	JSM.ssort(l, _cmpCheap)
	return l[0] if l.size() > 0 else F["roster"][0]
func edgeHex(side) -> Variant:
	return MapGen.edgeHex(self, side)
func eventTick() -> void:
	var e = B.get("event")
	if not jt(e) or jt(e.get("done")) or jt(B.get("over")): return
	var E = BEVENTS[e["k"]]
	if B["round"] >= e["warnR"] and not jt(e.get("warned")):
		e["warned"] = true; logm(JSM.rep1(String(E["warn"]), "{r}", ns(e["r"])), "x")
	if B["round"] < e["r"]: return
	e["done"] = true
	if e["k"] == "reinf_enemy" or e["k"] == "reinf_ally":
		var side = "enemy" if e["k"] == "reinf_enemy" else "player"; var h = edgeHex(side)
		if h == null:
			logm("The reinforcements could not find a clear lane and turn back.", "x"); return
		if side == "enemy" and jt(B.get("hunter")): hunterSig("reinforce")   # R42: a Hegemony Hunter's reinforcements
		var fac = B["cfg"]["fac"] if side == "enemy" else (RUN["fac"] if RUN != null and jt(RUN.get("fac")) else "sunward")
		var s = B["sector"] if jt(B.get("sector")) else 1
		var u = makeUnit(side, cheapHull(fac), {"scale": (1.0 + 0.12 * (s - 1)) if side == "enemy" else 1, "dmg": (1.0 + 0.08 * (s - 1)) if side == "enemy" else 1, "fac": fac})
		u["q"] = h.q; u["r"] = h.r; u["facing"] = 0 if side == "player" else 3; u["reinf"] = true
		if side == "player": u["name"] = "Garrison " + String(u["name"])
		B["units"].append(u)
		if jt(B.get("cp0")): B["cp0"][side] = B["cp0"][side] + (u["t"]["cp"] if jt(u["t"].get("cp")) else 1)
	logm(String(E["go"]), "p" if e["k"] == "reinf_ally" else "e")
func rollBiome(region) -> Dictionary:
	var R = REGION_BIOME.get(region) if region != null else null
	if R == null: R = {"rock": _sorted_keys(ROCK_KINDS), "planet": [0, 1, 2, 3, 4, 5, 6, 7], "station": ["ring", "rig", "spire"]}
	var o = {}
	o["rock"] = pick(R["rock"]); o["planet"] = pick(R["planet"]); o["station"] = pick(R["station"])
	return o
func terrainConnected(T: Dictionary) -> bool:
	return MapGen.terrainConnected(self, T)

func genTerrain(map, shape, opt) -> Dictionary:
	return MapGen.genTerrain(self, map, shape, opt)

func _cloud_blob(T: Dictionary, type: String, target_n: int, c0: int, c1: int, r0: int, r1: int) -> void:
	MapGen._cloud_blob(self, T, type, target_n, c0, c1, r0, r1)

# Issue 1050: the optional map package from contrib/codex/map_eval_1118/sim.js and trial_rules.js.
const MAP_TRIAL_ENCOUNTERS := MapGen.MAP_TRIAL_ENCOUNTERS
const MAP_TRIAL_HUNT_GAP := MapGen.MAP_TRIAL_HUNT_GAP

func _map_trial_scale(value: float) -> float:
	return JSM.jsround(value * 1.25)

func _map_trial_scale_unit(u: Dictionary) -> void:
	u["speed"] = _map_trial_scale(u["speed"])
	for w in u["weapons"]: w["r"] = _map_trial_scale(w["r"])

func wellTick(u, dq) -> Variant:
	var W = B.get("well") if B != null else null
	if not jt(W) or jt(u.get("isSq")) or jt(u.get("dead")) or jt(u.get("treeOff")): return null
	var d = hdist(u, W); u["gravAssist"] = false
	if d <= WELL_ASSIST and not pinned(u):
		addMp(u, 1); u["gravAssist"] = true
	if d <= WELL_RIM:
		var tidal := _combat_tick(u, "tidal", dead_star_name(RUN), float(WELL_DMG))
		flt(u, "Tidal stress −" + ns(WELL_DMG), "#c79bff")
		if u["hp"] <= 0:
			u["hp"] = 0; log_well(String(u["name"]) + " is torn apart by the ", "'s gravity.", pe(u)); u["killCause"] = "tidal"; queueDeath(u, dq, tidal); return "dead"
	elif d <= WELL_PULL:
		var occ = occMap(); var best: Variant = null
		for dd in DIRS:
			var n = {"q": u.q + dd[0], "r": u.r + dd[1]}
			if _fp2(u):   # R497: the whole footprint slides one hex inward
				var nv = {"q": n.q, "r": n.r, "facing": u["facing"], "cls": u["cls"]}
				if hdist(nv, W) != d - 1 or not footFits(u, n.q, n.r, u["facing"], occ): continue
				best = n; break
			if hdist(n, W) != d - 1 or not onBoard(n.q, n.r) or blocks(terr(n.q, n.r)) or occ.has(hkey(n.q, n.r)): continue
			best = n; break
		if best != null:
			emit({"t": "pulled", "unit": u["id"], "from": {"q": u["q"], "r": u["r"]}, "to": {"q": best.q, "r": best.r}}); flt(u, "Dragged by gravity", "#c79bff")
			u["q"] = best.q; u["r"] = best.r
	return null
func aiWellScore(u, v) -> float:
	var W = B.get("well") if B != null else null
	if not jt(W) or jt(u.get("isSq")): return 0.0
	var d = hdist(v, W)
	return -45.0 if d <= WELL_RIM else (-6.0 if d <= WELL_PULL else 0.0)
func B0small(cfg) -> bool:
	if cfg.get("kind") == "boss" or RUN == null or RUN.get("fleet") == null: return false
	var n = 0
	for x in RUN["fleet"]:
		if x["hp"] > 0: n += 1
	return n <= 2
func clearSpawns() -> void:
	MapGen.clearSpawns(self)

# ======================= battle.js: units and setup =======================
func makeUnit(side, tpl, opts: Dictionary = {}) -> Dictionary:
	var t: Dictionary = HULLS[tpl]; var s: Dictionary
	if jt(opts.get("ship")): s = derive(opts["ship"])
	else:
		var sc = opts["scale"] if jt(opts.get("scale")) else 1
		var fx = opts["fx"] if jt(opts.get("fx")) else {}
		var ws = []
		for e in t["w"]: ws.append(mkWeapon(e[0], e[1], fx))
		s = {"maxHp": JSM.jsround(float(t["hp"]) * sc * (1.1 if jt(opts.get("elite")) else 1.0)), "shMax": JSM.jsround(float(t["sh"]) * sc * float(TB.SHIELD_POOL_MULT) * _poolFac(t.get("fac"))), "regen": JSM.jsround(float(t["rg"]) * sc * float(TB.SHIELD_REGEN_MULT)), "armor": t["ar"], "speed": t["sp"], "turns": t["tn"], "ev": t["ev"],
			"aim": 6 if jt(opts.get("elite")) else 0, "crit": 5 if jt(opts.get("elite")) else 0, "dmg": opts["dmg"] if jt(opts.get("dmg")) else 1, "fx": fx, "hangar": z0(t.get("hangar")),
			"hullRegen": JSM.jsround(float(z0(t.get("regen"))) * sc), "weapons": nameWeapons(t.get("fac"), ws)}
	var ship = opts.get("ship")
	var ufac: String = t["fac"] if jt(t.get("fac")) else (opts["fac"] if jt(opts.get("fac")) else "sunward")
	var u = {"id": "" if jt(opts.get("preview")) else new_id(), "side": side, "tpl": tpl, "t": t, "name": ship["name"] if jt(ship) else (opts["name"] if jt(opts.get("name")) else t["n"]), "cls": t.get("cls"),
		"fac": ufac, "size": t["size"], "q": 0, "r": 0, "facing": 0 if side == "player" else 3,
		"hp": min(ship["hp"], s["maxHp"]) if jt(ship) else s["maxHp"], "maxHp": s["maxHp"], "shMax": s["shMax"], "regen": s["regen"],
		"shp": s["shMax"], "cov": shieldCov(ufac, t["cls"]), "sh": [0, 0, 0, 0],
		"armor": s["armor"], "speed": s["speed"], "turns": s["turns"], "ev": s["ev"], "aim": s["aim"], "crit": s["crit"], "dmg": s["dmg"], "fx": s["fx"], "hangar": s["hangar"], "hullRegen": s["hullRegen"]}
	var wl = []
	for w in s["weapons"]:
		w["fired"] = false; w["cdLeft"] = 0; w["off"] = 0; wl.append(w)
	u["weapons"] = wl
	u["ab"] = t["ab"] if jt(t.get("ab")) else null; u["abCd"] = 0; u["isSq"] = jt(t.get("sq")); u["sqKind"] = t["sq"] if jt(t.get("sq")) else null; u["boss"] = jt(t.get("boss")); u["reanimate"] = jt(t.get("reanimate")); u["reanimated"] = false
	u["ripped"] = jt(ship.get("ripped")) if jt(ship) else false   # R78 Q9: a captured hull kept through the Cinder Line yards, links ripped out
	u["ship"] = ship if jt(ship) else null; u["parent"] = opts["parent"] if jt(opts.get("parent")) else null; u["sqPct"] = z0(opts.get("sqPct"))
	u["mp"] = 0; u["turnsLeft"] = 0; u["order"] = null; u["braced"] = false; u["focus"] = false; u["noTurn"] = false; u["evBuff"] = 0
	for k in ["fold", "frenzy"]: u.erase(k)   # issue 1649: set only when used, so battles without Fold skip or Blood frenzy keep their saved states
	u["pflag"] = jt(ship) and RUN != null and jt(RUN.get("flagUid")) and ship["uid"] == RUN["flagUid"]
	u["intercepts"] = 0; u["dealt"] = 0; u["kills"] = 0; u["dead"] = false; u["st"] = {"fire": 0, "shieldOff": 0, "engine": 0}; u["usedLastStand"] = false; u["elite"] = jt(opts.get("elite"))
	syncShields(u)
	if u["isSq"] and jt(opts.get("sqHp")):
		u["maxHp"] = JSM.jsround(u["maxHp"] * (1.0 + opts["sqHp"])); u["hp"] = u["maxHp"]
	if jt(ship) and u["hp"] <= 0: u["hp"] = 1
	if not u["isSq"]:
		var f: float = clamp_(float(u["hp"]) / u["maxHp"], 0.0, 1.0)
		u["sec"] = {"prow": {"max": JSM.jsround(u["maxHp"] * 0.3)}, "mid": {"max": JSM.jsround(u["maxHp"] * 0.45)}, "eng": {"max": JSM.jsround(u["maxHp"] * 0.25)}}
		for k in u["sec"].keys(): u["sec"][k]["hp"] = JSM.jsround(u["sec"][k]["max"] * f)
	if B != null and B.get("mapTrialReady") == true: _map_trial_scale_unit(u)
	return u
func fleetPower() -> float:
	return fleet_power_for(RUN, HULLS, RARITY, derive, TB.BOONS)

static func fleet_power_for(run, hulls: Dictionary, rarities: Array, derive_ship: Callable, boons_table: Dictionary = {}) -> float:
	if run == null or run.get("fleet") == null: return 99.0
	var p = 0.0
	for sh in run["fleet"]:
		if sh["hp"] <= 0: continue
		var d: Dictionary = derive_ship.call(sh)
		var hp: float = min(1.0, float(sh["hp"]) / (d["maxHp"] if jt(d["maxHp"]) else 1.0))
		var cp = hulls[sh["tpl"]].get("cp")
		var cap = sh.get("cap")
		var rank = cap.get("rank") if cap is Dictionary else null
		var mods: int = sh["mods"].size() if sh.get("mods") != null else 0
		var mk = sh["mk"] if jt(sh.get("mk")) else 1
		var hangar = d.get("hangar")
		var hull_power = (cp if jt(cp) else 1) * (0.4 + 0.6 * hp) * (1.0 + 0.12 * (mk - 1) + 0.03 * mods + 0.04 * (rank if jt(rank) else 0))
		var wing_power = (hangar if jt(hangar) else 0) * 0.45 * (0.5 + 0.5 * hp)
		p += hull_power + wing_power
	var boons = 0.0
	for b in (run["boons"] if run.get("boons") != null else []):
		var bid = b.get("id")
		var is_duo := (boons_table.has(bid) and jt(boons_table[bid].get("duo"))) or str(bid).begins_with("d_")
		if is_duo:
			boons += rarities[0]["m"]
			continue
		var rarity = b.get("r")
		var i := int(rarity) if jt(rarity) else 0
		var rr = rarities[i] if i >= 0 and i < rarities.size() else null
		boons += (rr if rr != null else rarities[0])["m"]
	return p * (1.0 + 0.035 * boons + 0.025 * (run["relics"] if run.get("relics") != null else []).size())

func startBattle(cfg: Dictionary, pick_skills := false) -> void:
	_runfx = null
	_end_hold = false; _loss_waits = false; _loss_due = false
	_volleyExtraQ.clear()
	structured_events_q.clear()
	var word = cfg.get("seed")
	if not (word is int or (word is float and is_finite(word) and word == floor(word))):
		B = null
		not_ported = "Battle setup requires an integer seed"
		return
	var seed := int(word) & 0xFFFFFFFF
	# Recreate the same fleets and skill choices on each new outline. Only
	# layout, formation and dressing streams change with the attempt number.
	var uid = UID
	var event_count := events.size()
	var prior = not_ported
	for attempt in MapGen.FALLBACK + 1:
		not_ported = prior
		events.resize(event_count)
		UID = uid
		_start_on_layout(cfg, pick_skills, seed, attempt)
		if B != null: return


static func _deploy_mode(enc, cfg: Dictionary) -> Variant:
	if enc == "ambush": return "ambush"
	if ["defend", "hunt", "intercept", "break"].has(enc): return "line"
	return cfg["dep"] if jt(cfg.get("dep")) else "line"

# A Decapitation needs a flagship and at least two ships to scatter. A smaller fleet is a Hunt, or a plain fight around a boss.
func resolve_objective(enc, list: Array) -> Variant:
	if enc != "flagship" or list.size() >= 3: return enc
	return "rout" if list.any(func(e): return jt(HULLS[e["tpl"]].get("boss"))) else "hunt"

func _start_on_layout(cfg: Dictionary, pick_skills: bool, seed: int, attempt: int) -> void:
	rng.rnd_seed(seed)
	var enc = cfg["obj"] if ENCOUNTERS.has(cfg.get("obj")) else "rout"
	TERRAIN_META = MapGen.prepare(self, cfg, enc, seed, attempt)
	var biome = cfg["biome"] if jt(cfg.get("biome")) else (RUN["map"]["biome"] if RUN != null and jt(RUN.get("map")) and jt(RUN["map"].get("biome")) else rollBiome(null))
	var depm = _deploy_mode(enc, cfg)
	end_cause = ""
	B = {"seed": seed, "units": [], "terrain": {}, "map": TERRAIN_META, "shape": TERRAIN_META.shape, "enc": enc, "arena": ARENA["kind"], "biome": biome,
		"approach": {"k": TERRAIN_META.axis}, "well": null, "deployMode": depm,
		"round": 1, "side": "player", "sel": null, "armed": null, "mode": null, "hover": null, "reach": null,
		"busy": false, "log": [], "fx": [], "cfg": cfg, "over": false, "reviveUsed": false, "inspect": null, "showArcs": true, "showThreat": false, "called": null, "wingSel": null, "activeUnit": null, "sector": RUN["sector"]}
	var scd = sectorCond(); B["cond"] = RUN["map"]["cond"] if jt(scd) and RUN != null and jt(RUN.get("map")) else null; B["condRegen"] = scd["regen"] if jt(scd) and jt(scd.get("regen")) else 1
	B["tree"] = treeBuild(); B["treeStats"] = {}; B["treeChoices"] = cfg.get("treeChoices"); B["treePending"] = []; B["treeFlaw"] = null; B["treeLens"] = null; B["treeFlakSkip"] = null
	if cfg.get("treeMay") is Dictionary: B["treeMay"] = cfg["treeMay"].duplicate()   # issue 529: prompt answers for a fixture
	B["treeReserve"] = []; B["treePrey"] = null; B["treeNamedPrey"] = null; B["treeIronExtra"] = null; B["treeFiled"] = null; B["treePermFile"] = null
	B["treeOneVoiceUsed"] = 0; B["treeDrillUsed"] = 0; B["treeStrikeRound"] = 0; B["treeDebtRound"] = 0; B["treeForgeRound"] = 0
	B["tr"] = {"r": 1, "enemyShots": {}, "volleyHits": {}, "logged": {}, "falseHulls": 0, "glassUsed": 0, "firstLight": null, "volleyPick": {}, "carrierHit": {}, "wingsDebt": {}, "standardUsed": 0, "ledgerUsed": 0, "escortUsed": {}, "frameZeroUsed": 0, "targeted": {}, "targetedLast": {}, "iterKill": {}, "indexTarget": null, "swarmHitBy": {}, "volleyShips": {}, "burnStays": null, "firstThroatUsed": 0, "smileUsed": 0, "rearShips": {}, "wingStruck": {}, "hitRound": {}, "firstScarUsed": 0, "nothingSaved": 0, "scent": null, "bigId": null,
		"syncFirst": {"player": null, "enemy": null}, "secondVolleyUsed": 0, "secondVolleyAutoDone": 0, "rollingUsed": 0, "strikeSpeed": null, "strikeSpeedId": null, "crossHits": {}, "totalShips": {}, "hitDuringStrike": {}, "bellUsed": 0, "columnUsed": 0, "firstStopTarget": null, "firstStopDone": 0, "wingFiled": null, "escortScreen": 0, "beacon": null,
		"carrierLast": {}, "wingTgt": {}, "wingTargets": {}, "lightTgt": {}, "wingCap": {}, "grandUsed": 0, "grandTarget": null, "grandFirstDone": 0, "sunTarget": null, "sunFirstDone": 0, "oneLens": null, "fleetElsewhere": 0}
	var s = RUN["sector"]
	for ship in RUN["fleet"]:
		if ship["hp"] <= 0: continue
		B["units"].append(makeUnit("player", ship["tpl"], {"ship": ship}))
	var blocked := {"cp": 0.0}
	var boss_grade: bool = cfg.get("kind") == "boss" or str(cfg.get("fightGrade", "")) == "boss"
	var eList = cfg["enemies"] if jt(cfg.get("enemies")) else genEnemyFleet(cfg["fac"], s, cfg["col"], cfg.get("kind"), cfg.get("arch"), cfg.get("mod"), is_teaching_encounter(cfg.get("teachingBattle")), blocked, float(cfg.get("budgetMult", 1.0)), boss_grade)
	# Issue 4397: the fleet can change the objective, so settle it before anyone is placed. A new map draws only from its own
	# stream (MapGen.prepare hands the combat dice back), so the fight's rolls stay put.
	var settled = resolve_objective(enc, eList)
	if settled != enc:
		enc = settled
		TERRAIN_META = MapGen.prepare(self, cfg, enc, seed, attempt)
		B["enc"] = enc; B["map"] = TERRAIN_META; B["shape"] = TERRAIN_META.shape; B["arena"] = ARENA["kind"]
		B["approach"] = {"k": TERRAIN_META.axis}; B["deployMode"] = _deploy_mode(enc, cfg)
	var sc = 1.0 + 0.12 * (s - 1); var dm = 1.0 + 0.08 * (s - 1)
	var eliteIdx: Variant = null
	if cfg.get("kind") == "elite" and not boss_grade:
		var pairs = []
		for i in range(eList.size()): pairs.append([i, HULLS[eList[i]["tpl"]]["cp"] if jt(HULLS[eList[i]["tpl"]].get("cp")) else 1])
		JSM.ssort(pairs, func(x, y): return y[1] - x[1])
		eliteIdx = {}
		for i in range(int(ceil(eList.size() / 2.0))): eliteIdx[pairs[i][0]] = true
	var thin = 1.0 if jt(cfg.get("enemies")) else (float(at(RAMP.thin, s)) if jt(at(RAMP.thin, s)) else 1.0) * (RAMP.escort if boss_grade else 1.0)
	for ei in range(eList.size()):
		var e = eList[ei]; var isb: bool = jt(HULLS[e["tpl"]].get("boss"))
		var scale = sc * (float(at(BOSS_SCALE, s)) * (BOSS_FAC[cfg["fac"]] if jt(BOSS_FAC.get(cfg["fac"])) else 1.0) * (1.2 if heatOn("h_flag") else 1.0) if isb else thin)
		var dmg = dm * (float(at(BOSS_DMG, s)) if isb else thin)
		if isb:   # issue 4049 Package 3A: sturdier, harder-hitting Sector 1 and 2 bosses
			var bm := pkg3a_boss_mult(s); scale *= bm[0]; dmg *= bm[1]
		elif eliteIdx != null: scale *= pkg3a_elite_hull(s)
		var elite: bool = (eliteIdx != null and eliteIdx.has(ei))
		if not elite: elite = boss_grade and not isb and rnd() < 0.3
		if not elite and heatOn("h_elite"): elite = ei == (1 if (jt(HULLS[eList[0]["tpl"]].get("boss")) and eList.size() > 1) else 0)
		if not elite and cfg.get("mod") == "veteran":
			var pr = []
			for i in range(eList.size()): pr.append([i, HULLS[eList[i]["tpl"]]["cp"] if jt(HULLS[eList[i]["tpl"]].get("cp")) else 1])
			JSM.ssort(pr, func(x, y): return y[1] - x[1])
			elite = ei == pr[0][0]
		# Use the existing elite package. Only generated, non-elite escorts can be upgraded.
		if not elite and not isb and blocked.cp > 0:
			var price := maxf(1.0, ceilf(float(HULLS[e["tpl"]]["cp"]) * 0.5))
			if price <= blocked.cp:
				blocked.cp -= price
				elite = true
		B["units"].append(makeUnit("enemy", e["tpl"], {"scale": scale, "dmg": dmg, "elite": elite, "fac": cfg["fac"]}))
	# issue 1480 (R384): a Hunter in a boss fight (the revived Eclipse rival's last fight) comes in on his own flagship, his faction's biggest hull, beside the boss
	if cfg.get("kind") == "boss" and jt(cfg.get("hunter")) and FACTIONS.has(cfg["hunter"].get("fac")):
		var nf = cfg["hunter"]["fac"]; var nros = []
		for id in FACTIONS[nf]["roster"]:
			if HULLS.has(id) and not jt(HULLS[id].get("boss")) and HULLS[id].get("ab") != "launch": nros.append(id)
		JSM.ssort(nros, func(a, b):
			var d = (HULLS[b]["cp"] if jt(HULLS[b].get("cp")) else 1) - (HULLS[a]["cp"] if jt(HULLS[a].get("cp")) else 1)
			return d if d != 0 else HULLS[b]["hp"] - HULLS[a]["hp"])
		if nros.size() > 0:
			var nu = makeUnit("enemy", nros[0], {"scale": sc, "dmg": dm, "elite": true, "fac": nf}); nu["hunterJoin"] = true; B["units"].append(nu)
	if heatOn("h_undying"):
		for u in B["units"]:
			if u["side"] == "enemy" and not jt(u.get("isSq")) and not jt(u["t"].get("boss")): u["reanimate"] = true
	var nCar0 = 0
	for sh in RUN["fleet"]:
		if sh["hp"] > 0 and HULLS.has(sh["tpl"]) and jt(HULLS[sh["tpl"]].get("hangar")): nCar0 += 1
	var hiveFlag: bool = RUN.get("aspect") == "hive" and not RUN["fleet"].any(func(sh): return sh["uid"] == RUN["flagUid"] and float(sh["hp"]) > 0.0 and HULLS.has(sh["tpl"]) and jt(HULLS[sh["tpl"]].get("hangar")))   # PP-2: a hive flagship flies a wing with no hangar, so it is a carrier hull too
	var adm = ADMIRALS.get(RUN["admiral"])
	var carDoc: bool = (adm != null and jt(adm.get("cmd")) and adm["cmd"]["id"] == "scramble") or RUN.get("aspect") == "hive"
	var carriers = nCar0 + (1 if hiveFlag else 0)
	var nCar = carriers + (1 if carDoc and nCar0 >= 1 else 0)
	if nCar >= 2 and not jt(cfg.get("enemies")):
		var pd = "spores" if cfg["fac"] == "chorus" else "flak"; var cand = []
		for u in B["units"]:
			if u["side"] == "enemy" and not jt(u["t"].get("boss")) and not jt(u.get("isSq")) and not _has_flak(u): cand.append(u)
		JSM.ssort(cand, func(x, y): return (y["t"]["cp"] if jt(y["t"].get("cp")) else 1) - (x["t"]["cp"] if jt(x["t"].get("cp")) else 1))
		var n = min(cand.size(), cand.size() if nCar >= 3 else int(ceil(cand.size() / 2.0)))
		for i in range(n):
			var u = cand[i]; var rw = nameWeapons(u["fac"], [mkWeapon(pd, "T", u["fx"] if jt(u.get("fx")) else {})])[0]
			rw["fired"] = false; rw["cdLeft"] = 0; rw["off"] = 0; u["weapons"].append(rw); u["pdRefit"] = true   # B-21: the refit gun gets the per-battle fields, so it fires and intercepts wings
		if n != 0: B["adapt"] = n
		if FACTIONS.has(cfg["fac"]) and jt(FACTIONS[cfg["fac"]].get("sq")): B["adaptWings"] = 2 if nCar >= 3 else 1
	if enc == "intercept":
		var nT = 3 if eList.size() >= 3 else 2; var ros = []
		for id in FACTIONS[cfg["fac"]]["roster"]:
			if HULLS.has(id) and not jt(HULLS[id].get("boss")) and HULLS[id].get("ab") != "launch": ros.append(id)
		JSM.ssort(ros, func(a, b):
			var d = (HULLS[a]["cp"] if jt(HULLS[a].get("cp")) else 1) - (HULLS[b]["cp"] if jt(HULLS[b].get("cp")) else 1)
			return d if d != 0 else HULLS[a]["hp"] - HULLS[b]["hp"])
		for i in range(nT):
			var u = makeUnit("enemy", ros[0] if ros.size() > 0 else FACTIONS[cfg["fac"]]["roster"][0], {"scale": sc * 1.3, "dmg": dm, "fac": cfg["fac"]})
			u["transport"] = true; u["weapons"] = []; u["ab"] = null; u["speed"] = min(u["speed"], 3); u["hp"] = JSM.jsround(u["maxHp"] * 1.5); u["maxHp"] = u["hp"]
			u["name"] = "Transport " + ["Aurum", "Bastion", "Cinder"][i]; B["units"].append(u)
	var combat = rng
	rng = MapGen._stream(seed, 2 + attempt * 3)
	var placed := MapGen.place(self)
	rng = combat
	if not placed:
		not_ported = "No legal deployment for seed %d" % seed
		B = null
		return
	treeBattleStart(pick_skills)
	if B.has("skillTarget"):
		B["skillTarget"]["enemyCount"] = eList.size()
		if not MapGen.finish(self):
			not_ported = "No valid deployment map for seed %d" % seed
			B = null
		elif not _has_live_skill_target():
			B.erase("skillTarget")
			_finishBattleSetup(eList.size())
	else:
		_finishBattleSetup(eList.size())

func _finishBattleSetup(enemy_count: int) -> void:
	var cfg: Dictionary = B["cfg"]
	B.erase("skillDeployZone")
	var blocked := settleAllFeet()
	if not blocked.is_empty():
		not_ported = "No room for %s at deployment" % str(blocked.get("id"))
		B = null
		return
	deployWings()
	if not B.map.has("rims") and not MapGen.finish(self):
		not_ported = "No valid map for seed %d" % int(B.seed)
		B = null
		return
	B["cp0"] = {"player": sideCP("player"), "enemy": sideCP("enemy")}
	B["usage"] = {"fire": {}, "aim": 0, "ab": {}, "ord": {}, "cmd": 0, "moves": 0, "cant": {}}
	setupObjective(B["enc"])
	setupFactionRules()
	if jt(cfg.get("hunter")): applyHunter(cfg["hunter"])
	_pkg3aGuardFlagship()   # issue 4049 Package 3A: after the Hunter's own changes to his fleet
	if jt(cfg.get("verb")): applyVerb(cfg["verb"])
	if jt(B.get("adapt")) or jt(B.get("adaptWings")):
		emit({"t": "adaptation", "source": "carrier_report"})
		var ad = B.get("adapt"); var aw = B.get("adaptWings")
		logm("Scouts report your carriers. The enemy " + (("bolted extra point defense onto " + (ns(ad) + " ships" if ad > 1 else "one ship")) if jt(ad) else "") + (" and " if (jt(ad) and jt(aw)) else "") + (("launched " + ("two fighter wings" if aw > 1 else "a fighter wing") + " to hunt your craft") if jt(aw) else "") + ".", "ember")
	if RUN.get("mapTrial") == true:
		for u in B["units"]: _map_trial_scale_unit(u)
		B["mapTrialReady"] = true
	# Dock plating lasts for this battle. Lineage's grown hull resets each round.
	var mods = cfg.get("storyMods")
	if mods is Dictionary and float(mods.get("overfeed", 0)) > 0.0:
		for u in B["units"]:
			if u["side"] == "player" and not jt(u.get("isSq")):
				u["overfeedHp"] = JSM.jsround(float(u["maxHp"]) * float(mods["overfeed"]))
	startSideTurn("player")
	for u in alive("enemy"): u["intercepts"] = max(0, PD_INTERCEPTS - z0(u.get("treeFlakDown"))) if _has_flak(u) else 0
	var F = FACTIONS[cfg["fac"]]
	logm("Contact: " + String(F["n"]) + ". " + ns(enemy_count) + " ship" + ("s" if enemy_count > 1 else "") + " on the scanners.", "s")
	if jt(B.get("well")): log_well("The ", " warps this field. Ships that start a turn near it get +1 movement from the slingshot, but it drags close ships inward and tears at any hull on its rim.", "ember")
	var boss_grade: bool = cfg.get("kind") == "boss" or str(cfg.get("fightGrade", "")) == "boss"
	if cfg.get("kind") == "elite" and not boss_grade: logm("Elite captains command this fleet.", "e")
	if boss_grade: logm(String(HULLS[F["boss"]]["n"]) + " is here. Everything else is escort.", "e")
	_pkg3aOpening(boss_grade)
	for line in storyModifierLines(): logm(line, "ember")
func storyDamageMult(u) -> float:
	var m = B.get("cfg", {}).get("storyMods") if B != null else null
	if m == null or u["side"] != "player": return 1.0
	return (1.0 + float(z0(m.get("dmgPct")))) * (1.0 + float(TB.BEAT3_REWARDS.power) if jt(m.get("power")) and jt(u.get("pflag")) else 1.0)
func storyModifierLines(u = null) -> Array:
	var m = B.get("cfg", {}).get("storyMods") if B != null else null
	var out = []
	if m == null or (u != null and u["side"] != "player"): return out
	if jt(m.get("power")) and (u == null or jt(u.get("pflag"))): out.append("Flagship weapon damage +25% this battle.")
	if jt(m.get("dmgPct")): out.append("Fleet damage " + ("+" if m["dmgPct"] > 0 else "") + ns(JSM.jsround(float(m["dmgPct"]) * 100.0)) + "% this battle.")
	if jt(m.get("syncDown")): out.append("Synchronized fire off in round 1. Returns in round 2." if B["round"] == 1 else "Synchronized fire restored from round 2.")
	if jt(m.get("overfeed")):
		var chorus: bool = RUN is Dictionary and RUN.get("fac") == "chorus"
		var layer := "temporary carapace" if chorus else "temporary hull"
		if u == null:
			out.append("+" + ns(JSM.jsround(float(m["overfeed"]) * 100.0)) + "% " + layer + " this battle.")
		elif not jt(u.get("isSq")) and jt(u.get("overfeedHp")):
			out.append("+" + ns(u["overfeedHp"]) + " " + layer + " remaining.")
	return out
func _has_flak(u) -> bool:
	for w in u["weapons"]:
		if w["k"] == "flak": return true
	return false
func effArch(arch, fac):
	return enemy_archetype(arch, fac, FACTIONS, HULLS)

static func enemy_archetype(arch, fac, factions: Dictionary, hulls: Dictionary) -> Variant:
	if arch == "swarm" and fac == "glasswrights": return "heavy"
	if arch == "carrier":
		var F = factions.get(fac); var any = false
		if F != null:
			for id in F["roster"]:
				if hulls.has(id) and hulls[id].get("ab") == "launch": any = true
		if not any: return "heavy"
	return arch if jt(arch) else null
const ENCOUNTER_CURVE_V1 := 1
# Issue 4049 Package 2A: one Mark step for hull, shields and damage. Class refit tracks were merged into Mk; campaign.gd reads this.
const MK_STEP: float = Derive.MK_STEP
const TEACHING_ENCOUNTER_FACTOR_V1 := 0.75   # the legacy starter factor in the two teaching fixtures
# R430: mean legacy fleet-power factors for Sectors 1 and 2. Sector 3 rises by column (issue 4049).
const ENCOUNTER_FACTORS_V1 := [
	[],
	[0.996, 0.994, 0.975, 1.000, 1.036, 1.064, 1.086],
	[0.980, 0.980, 1.016, 1.022, 1.001, 1.019, 1.035],
	[1.000, 1.000, 1.010, 1.030, 1.050, 1.065, 1.080],
]
# Power-based cells and older runs already reflect the original curve. Apply only the relative change.
const POWER_BASE_S3 := [0.919, 0.919, 0.908, 0.940, 0.884, 0.910, 0.934]
const PKG3A_ELITE_BUDGET := [1.0, 1.00, 1.05, 1.02]   # elite fleet budget by sector
const PKG3A_ELITE_HULL_STEP := 0.0    # elite fleets' extra hull per sector after the first: 0, so 1.00 in every sector
const PKG3A_BOSS_HULL := [1.0, 1.0, 1.0, 1.0]    # boss hull and shields now balanced directly in BOSS_FAC and BOSS_SCALE
const PKG3A_BOSS_DMG := [1.0, 1.12, 1.18, 1.05]  # boss damage by sector: dangerous across 4 to 6 round fights
const PKG3A_FLAG_HULL := 1.35        # the quarry of a Hunt or Flagship fight: hull and shields
const PKG3A_RING_BONUS := 18.0       # Relay: the contesters' pull onto the scoring ring while you hold or threaten it
const PKG3A_BREAK_PRESS := 0.3       # Breakthrough: the block pull grows this much a round after the first
const PKG3A_BREAK_WAVES := [3, 5]    # Breakthrough: rounds a pursuit wave enters behind the fleet (1 hull, then 2)
const PKG3A_BOSS_TEMP_HULL := 0.0    # share of max hull a boss repair's overflow may bank as temporary hull: 0, so none
# The map and battles use the same sector multipliers.
static func pkg3a_boss_mult(s) -> Array:
	var i := clampi(int(s), 1, 3)
	return [float(PKG3A_BOSS_HULL[i]), float(PKG3A_BOSS_DMG[i])]
static func pkg3a_elite_hull(s) -> float:
	return 1.0 + PKG3A_ELITE_HULL_STEP * float(clampi(int(s), 1, 3) - 1)

static func is_teaching_encounter(number) -> bool:
	return js_eq(number, 1) or js_eq(number, 2)

# Command points for the generated roster, before ship picks, count limits or unit scaling.
static func encounter_budget(ramp: Dictionary, run, s: int, col: float, kind, ai_level: String, power: Callable, mod, teaching: bool = false, why = null) -> float:
	var budget = ([0.0, 4.2, 9.5, 14.0][s] + col * (0.9 if s == 1 else (1.0 if s == 2 else 1.1))) * ramp.grow[s]
	if kind == "elite": budget *= float(PKG3A_ELITE_BUDGET[s])
	if kind == "boss": budget *= ramp.boss[s]
	var column := clampi(int(col), 0, 6)
	var factor: float = 1.0 if s == 3 and kind == "boss" else ENCOUNTER_FACTORS_V1[s][column]
	if run != null and js_eq(run.get("encounterCurve"), ENCOUNTER_CURVE_V1):
		budget *= TEACHING_ENCOUNTER_FACTOR_V1 if teaching else factor
	elif run != null and run.get("fleet") != null:
		budget *= max(ramp.pwMin, min(ramp.pwMax, JSM.pow(max(0.5, power.call()) / ramp.refP[s], ramp.pw)))
		if s == 3 and not teaching: budget *= factor / float(POWER_BASE_S3[column])
	var multipliers := []
	if ai_level == "standard": multipliers.append(["Standard AI", ramp.std])
	if s == 3 and ramp.get("late") is Dictionary:
		var late := float(ramp.late.get("veteran" if ai_level == "veteran" else "standard", 1.0))
		if late != 1.0: multipliers.append(["Sector 3 fleets", late])
	if ai_level == "veteran": multipliers.append(["Veteran AI", ramp.vet])
	if run != null and run.get("heat") != null and run["heat"].has("h_hunted"): multipliers.append(["Threat: Hunted", 1.15])
	if mod == "bounty": multipliers.append(["bounty", 1.1])
	for m in multipliers: budget *= m[1]
	if why != null: why.append_array(multipliers)
	return budget

func enemy_budget(s: int, col: float, kind, mod, teaching: bool = false) -> float:
	return encounter_budget(RAMP, RUN, s, col, kind, AI_LEVEL, fleetPower, mod, teaching)

func genEnemyFleet(fac, s, col, kind, arch, mod, teaching: bool = false, blocked: Dictionary = {}, budget_mult: float = 1.0, include_boss: bool = false) -> Array:
	arch = effArch(arch, fac)
	var F = FACTIONS[fac]; s = int(s)
	var has_boss: bool = kind == "boss" or include_boss
	var budget = enemy_budget(s, col, "boss" if has_boss else kind, mod, teaching)
	if budget_mult != 1.0:
		budget *= budget_mult
	var list = []
	if has_boss: list.append({"tpl": F["boss"]})
	var roster = []
	for id in F["roster"]: roster.append({"id": id, "cp": HULLS[id]["cp"], "car": HULLS[id].get("ab") == "launch"})
	# Issue 4397: the first ship leaves room for a second, the cheapest hull that is not a carrier. The fit below allows 0.3 CP
	# over and the picks stop under 1 CP, so room for a 1 CP hull means 1.3. A boss always has its own escort budget.
	var mate := 0.0
	if not has_boss:
		mate = INF
		for x in roster:
			if not x.car: mate = minf(mate, float(x.cp))
		mate = maxf(1.3, mate)
	if arch == "swarm":
		var cps = []
		for x in roster: cps.append(x.cp)
		var mn = JSM.amin(cps); var light = []
		for x in roster:
			if x.cp <= mn + 1 and not x.car: light.append(x)
		if light.size() > 0: roster = light
	if arch == "heavy":
		var any3 = false
		for y in roster:
			if y.cp >= 3 and not y.car: any3 = true
		var big = []
		for x in roster:
			if x.cp >= 2 and (not x.car or not any3): big.append(x)
		var bcp = []
		for x in big: bcp.append(x.cp)
		if big.size() > 0 and budget >= JSM.amin(bcp):
			var tops = []
			for x in big:
				if x.cp + mate <= budget + 0.3: tops.append(x)
			JSM.ssort(tops, func(a, b): return b.cp - a.cp)
			if tops.size() > 0:
				list.append({"tpl": tops[0].id}); budget -= tops[0].cp
			var nr = big.duplicate()
			for x in roster:
				if x.cp < 2 and not x.car:
					nr.append(x); break
			roster = nr
	if arch == "carrier" and not has_boss:
		var crs = []
		for x in roster:
			if x.car and x.cp + mate <= budget + 0.3: crs.append(x)
		JSM.ssort(crs, func(a, b): return b.cp - a.cp)
		if crs.size() > 0:
			list.append({"tpl": crs[0].id}); budget -= crs[0].cp
			var nr = []
			for x in roster:
				if not x.car: nr.append(x)
			roster = nr
	var g = 0
	var hasFleet: bool = RUN != null and RUN.get("fleet") != null
	var nlive = 0
	if hasFleet:
		for sh in RUN["fleet"]:
			if sh["hp"] > 0: nlive += 1
	var ceil_ = RAMP.ceil[s] - (min(7, nlive) if hasFleet else 4)
	var limit: int = maxi(4, int(ceil_))
	while budget >= 1:
		g += 1
		if g > 80: break
		var opts = []
		for x in roster:
			if x.cp <= budget + 0.3: opts.append(x)
		if opts.size() == 0: break
		if list.is_empty():
			var paired = opts.filter(func(x): return x.cp + mate <= budget + 0.3)
			if not paired.is_empty(): opts = paired
		if list.size() >= limit:
			blocked["cp"] = budget
			break
		var wts = []
		for x in opts:
			if arch == "heavy" or fac == "glasswrights": wts.append(JSM.pow(x.cp, 1.6))
			else: wts.append((1.1 if x.cp == 1 else min(2.0, budget / (x.cp * 2.0)) + 0.35) * (RAMP.light[s] if (x.cp <= 2 and arch != "swarm") else 1.0))
		var tot = 0.0
		for w in wts: tot += w
		var r = rnd() * tot; var ch = opts[0]
		for i in range(opts.size()):
			r -= wts[i]
			if r <= 0:
				ch = opts[i]; break
		list.append({"tpl": ch.id}); budget -= ch.cp
	# Raised CP prices must still leave a contact on a low-budget encounter.
	if list.is_empty() and fac == "glasswrights": list.append({"tpl": "i_wisp"})
	return list

func escortsBreak() -> void:
	if not jt(B.get("cfg")) or B["cfg"].get("kind") != "boss" or jt(B.get("escortsFled")): return
	var boss: Variant = null
	for u in B["units"]:
		if jt(u.get("boss")) and u["side"] == "enemy" and not jt(u.get("dead")): boss = u; break
	if boss == null or boss["hp"] > boss["maxHp"] * 0.5: return
	var esc = []
	for u in alive("enemy"):
		if not is_same(u, boss) and not jt(u.get("isSq")) and not jt(u.get("hunterFlag")): esc.append(u)   # issue 4296: the Hunter stays in his own boss fight
	B["escortsFled"] = true
	for e in esc:
		e["dead"] = true; e["fled"] = true; emit({"t": "fled", "unit": e["id"]})
	fleeRisers(boss)
	boss["regen"] = 0; boss["hullRegen"] = 0; boss["reanimate"] = false
	boss["shp"] = JSM.jsround(float(z0(boss.get("shp"))) * 0.5); syncShields(boss); boss["burning"] = true
	logm(String(boss["name"]) + " is burning. " + ("Its escorts break off and flee. " if esc.size() > 0 else "") + "Its shields falter and it can no longer repair itself.", "s")
# issue 1560: escorts that break and flee take their wrecks with them, so a Deathless escort killed earlier no longer reassembles
func fleeRisers(keep) -> void:
	for u in B["units"]:
		if jt(u.get("hunterFlag")): continue   # issue 4296: a fallen Hunter still rises beside his boss
		if jt(u.get("dead")) and u["side"] == "enemy" and not is_same(u, keep) and not jt(u.get("isSq")) and not jt(u.get("transport")) and u.get("riseAt") != null and not jt(u.get("fled")): u["riseAt"] = null
func startSideTurn(side) -> int:
	var deaths = []; var live: bool = not jt(B.get("over"))
	if side == "player" and B.get("rider") is Dictionary and B["rider"].get("k") == "khepra" and B["rider"].get("r") == B["round"] - 1:   # issue 1651 Khepra rider: at the end of the wall's round
		for uK in caps("player"):
			if not (z0(uK.get("hexMoved")) == 0 or jt(uK.get("braced"))) or jt(uK.get("pyre")) or uK["hp"] >= uK["maxHp"]: continue
			var hK = min(uK["maxHp"] - uK["hp"], JSM.jsround(uK["maxHp"] * riderN("khepra")))
			if hK > 0: uK["hp"] = uK["hp"] + hK; treeMarkRepair(uK); _emit_heal(uK, float(hK), "khepra_rider"); flt(uK, "+" + ns(hK) + " hull", eclCol(uK), -20); riderCount()
	var held_back: Array = B["treeReserve"].duplicate() if side == "player" and B.get("treeReserve") is Array else []   # issue 5051: a reserve gets its opening Fold when it joins the line
	if side == "player": treeRoundStart()
	if side == "player" and B["round"] > 1:
		eventTick(); objectiveTick(deaths)
	if live and jt(B.get("over")): return deaths.size()   # issue 4552: a battle decided in this call ends here. Nothing burns, dissolves or falls into the star after it.
	if not _end_hold:   # held: your ticks already lost the battle (roundStartBoth), so theirs land and nobody orders, flees or launches
		if side == "enemy":
			aiRefreshFocus(); bossCmdTick()
		escortsBreak(); hunterBreak()
		if side == "enemy":   # R42: a Corsair or Ithar Hunter withdraws from a lost fight; a slow one shows it from round 2
			hunterFleeCheck()
			if B["round"] >= 2 and jt(B.get("hunter")): hunterTrip("slow")
		if side == "enemy":
			for u in B["units"]:
				if u["side"] == "enemy" and not jt(u.get("dead")) and not jt(u.get("isSq")): aiStance(u)
	var burned = false
	var risen = legionTurn(side)
	if live and jt(B.get("over")): return deaths.size()
	for u in B["units"]:
		if jt(u.get("dead")) or u["side"] != side: continue
		if jt(u.get("isSq")) or jt(u.get("activated")): u["activated"] = false
		u["braced"] = false; u["coverBy"] = null; u["postFire"] = false; u["postMp"] = 0; u["pivotUsed"] = false; u["moved"] = false
		u.erase("stillMp"); u.erase("claimMp")
		u["focus"] = false; u["noTurn"] = false; u["evBuff"] = 0; u["order"] = null; u["ramBoost"] = 0
		u["mp"] = max(1, u["speed"] - u["st"]["engine"]); u["turnsLeft"] = u["turns"]
		if side == "enemy" and not jt(u.get("isSq")): _pkg3aEnemyMp(u); _pkg3aTempExpire(u)   # issue 4049 Package 3A
		for k in ["relayBy", "afterburnOn"]: u.erase(k)   # issue 1653: set only when used, so battles without them keep their saved states
		for k in ["fold", "frenzy"]: u.erase(k)   # issue 1649: an unspent Fold and Blood frenzy's bonus end when the ship's next turn starts
		if side == "player" and B["round"] == 1 and not jt(u.get("isSq")) and rfx("beacon") > 0:   # issue 1653 Jump-Slip Beacon
			u["mp"] = u["mp"] + int(rfx("beacon")); u["turnsLeft"] = u["turnsLeft"] + 1; flt(u, "Jump slip", "#9fe3ff", -24)
		if side == "player" and B["round"] == 1 and not jt(u.get("isSq")) and rfx("quiet") > 0: flt(u, "Shrouded", "#9fe3ff", -40)   # issue 1653 Cold-Hull Dampener
		if side == "player" and (B["round"] == 1 or held_back.has(u["id"])) and not jt(u.get("treeOff")) and not jt(u.get("isSq")) and rfx("foldOpen") > 0: u["fold"] = true; flt(u, "Fold ready", ECL_VIOLET, -56)   # issue 4942 Unsetting Fold Anchor
		if side == "player" and u.get("claimNextMp") != null:   # issue 5051: Claim surge won when the ship could no longer move
			u["mp"] = u["mp"] + u["claimNextMp"]; u["claimMp"] = u["claimNextMp"]; u.erase("claimNextMp"); flt(u, "Claim surge", "#ff9f3a", -52)
		if pinned(u): u["mp"] = 0   # issue 1650 Pinned in the Swarm
		if u.get("m3EvR") != null and u["m3EvR"] == B["round"]: u["evBuff"] = min(float(TB.FX_CAPS.ev), z0(u.get("evBuff")) + 10.0)   # issue 1650 Archived Evasion
		if side == "player" and u.get("burnCarry") != null:
			u["mp"] = u["mp"] + z0(u["burnCarry"].get("mp")); u["turnsLeft"] = u["turnsLeft"] + z0(u["burnCarry"].get("turns"))   # Grax capstone 1: the last burn carries over
		for w in u["weapons"]:
			w["fired"] = false
			if gt(w.get("cdLeft"), 0): w["cdLeft"] = w["cdLeft"] - 1
			if gt(w.get("off"), 0): w["off"] = w["off"] - 1
		if u["abCd"] > 0: u["abCd"] = u["abCd"] - 1
		autoReloadTorpedoes(u)
		var cut := float(z0(u.get("chainCut"))); var cut_used := cut <= 0   # Chain Lightning (R246 pool): the broken shield's next recharge is cut. Issue 4651: it waits while the shield is locked or its generator is down.
		var shield_was_off: bool = u["st"]["shieldOff"] > 0
		if shield_was_off: u["st"]["shieldOff"] -= 1
		elif u["shMax"] > 0:
			var rg = u["regen"] * (B["condRegen"] if B != null and jt(B.get("condRegen")) else 1)
			if cut > 0: rg = JSM.jsround(rg * (1.0 - cut))
			if not jt(u.get("regenLock")):
				cut_used = true
				if float(z0(u.get("shp"))) > float(u["shMax"]):
					if side == "player" and capM3("flagshipStandard") and treeFlagUnit() != null and jt(treeFlagUnit().get("pflag")): m3Fx(u, "flagshipStandard", "the overshield holds while the flagship lives")   # issue 1650 Unbroken Standard
					else: u["shp"] = u["shMax"]   # any other overshield ends here
				var gained := _refill_shield(u, rg)
				if gained > 0: _emit_shield_regen(u, gained, "turn_regen")
			syncShields(u)
		ithChargeTurn(u, shield_was_off)
		if not shield_was_off and jt(u.get("fx")) and jt(u["fx"].get("stormRegen")) and u["shMax"] > 0 and not jt(u.get("regenLock")):
			var srg = JSM.jsround(u["shMax"] * u["fx"]["stormRegen"])
			if cut > 0: srg = JSM.jsround(srg * (1.0 - cut)); cut_used = true   # both recharges of one turn share the cut
			if srg > 0:
				var gained := _refill_shield(u, srg)
				if gained > 0: _emit_shield_regen(u, gained, "storm_regen")
		var had_regen_lock := jt(u.get("regenLock"))
		if had_regen_lock:
			emit({"t": "regen_unlock", "unit": u["id"]})
		u["regenLock"] = null
		if cut_used: u["chainCut"] = 0
		if jt(u.get("hullRegen")) and u["hp"] < u["maxHp"] and not jt(u.get("pyre")) and not had_regen_lock:
			var hReg = min(u["maxHp"] - u["hp"], treeMend(u, u["hullRegen"]))
			if hReg > 0:
				u["hp"] = u["hp"] + hReg; treeMarkRepair(u)
				var hsrc := "spore_regen" if u.get("fac") == "chorus" else ("eclipse_regen" if u.get("fac") == "eclipse" else ("damcon" if z0(g(u.get("fx"), "hullRegenPct")) > 0 else "hull_regen"))
				_emit_heal(u, float(hReg), hsrc)
				if side == "enemy": logShow(String(u["name"]) + " (Hull regen: +" + ns(hReg) + " hull).", "e")
		if side == "player" and z0(u.get("m3Repay")) > 0:   # issue 1650 Reclaimed Impact
			var hK = min(u["maxHp"] - u["hp"], JSM.jsround(u["m3Repay"])); u.erase("m3Repay")
			if hK > 0 and not jt(u.get("pyre")): u["hp"] = u["hp"] + hK; treeMarkRepair(u); _emit_heal(u, float(hK), "m3_repay"); m3Fx(u, "tenThousand", "the stopped damage returns as repair")
		if side == "player" and jt(u.get("m3Regrow")) and u["hp"] < u["maxHp"] and not jt(u.get("pyre")) and capM3("tornBack"):   # issue 1650 Scar Tissue Knits: 2% a round, once per ship
			var hR = min(u["maxHp"] - u["hp"], JSM.jsround(u["maxHp"] * 0.02))
			if hR > 0: u["hp"] = u["hp"] + hR; treeMarkRepair(u); _emit_heal(u, float(hR), "m3_regrow"); m3Fx(u, "tornBack", "the scar tissue knits")
		if z0(u["st"].get("acid")) > 0 and not jt(u.get("isSq")):
			u["st"]["acid"] = u["st"]["acid"] - 1; var acid := _combat_tick(u, "acid", "Acid", 4.0); flt(u, "Acid −4", "#c8e04a", -12)
			if u["hp"] <= 0:
				u["hp"] = 0; burned = true; logm(String(u["name"]) + " dissolves.", pe(u)); u["killCause"] = "melt"; queueDeath(u, deaths, acid)
		if u["st"]["fire"] > 0 and not jt(u.get("dead")):
			var fd = u["st"]["fireDmg"] if jt(u["st"].get("fireDmg")) else 6
			u["st"]["fire"] = u["st"]["fire"] - 1; var fire := _combat_tick(u, "fire", "Fire", float(fd)); flt(u, "Fire −" + ns(fd), "#f08a4b")
			if u["hp"] <= 0:
				u["hp"] = 0; burned = true; logm(String(u["name"]) + " burns out.", pe(u)); u["killCause"] = "dark"; queueDeath(u, deaths, fire)
			if not jt(u["st"]["fire"]): u["st"]["fireDmg"] = 0
		u["hexMoved"] = 0
		u["intercepts"] = max(0, PD_INTERCEPTS - z0(u.get("treeFlakDown"))) if _has_flak(u) else 0
		u.erase("treeWarlord"); u["rammed"] = false; u["emerg"] = false
		if not jt(u.get("dead")) and not jt(u.get("isSq")) and not jt(u.get("treeOff")) and u["shMax"] > 0 and _foot_has_terrain(u, "storm") and not jt(g(u.get("fx"), "stormWard")):   # issue 4296: dead or off-board ships take no hazard
			var shS = float(z0(u.get("shp"))); u["shp"] = max(0, shS - 10); syncShields(u)
			emit({"t": "tick", "unit": u["id"], "kind": "storm", "hull": 0}); flt(u, "Ion storm", "#9fb8ff", -24)
			shieldDrained(u, shS)   # issue 1481
			if shS > 0: CombatRecords.hit(B, _combat_source(null, {}, "Ion storm"), u, shS - float(u["shp"]), 0.0)
		if jt(B.get("well")) and wellTick(u, deaths) == "dead": burned = true
	var ev = B.get("event")
	if jt(ev) and ev["k"] == "flare" and B["round"] == ev["r"] and jt(ev.get("done")):
		for u in B["units"]:
			if not jt(u.get("dead")) and not jt(u.get("treeOff")) and u["side"] == side and u["shMax"] > 0:
				var shF = float(z0(u.get("shp"))); u["shp"] = 0; syncShields(u); shieldDrained(u, shF)   # issue 1481: the flare plays its break
				if shF > 0: CombatRecords.hit(B, _combat_source(null, {}, "Solar flare"), u, shF, 0.0)
	for u in risen:
		for w in u["weapons"]: w["fired"] = true
	if burned: checkEnd()
	if not jt(B.get("over")) and not _end_hold: replaceWings(side)
	hook("tick " + String(side))
	return deaths.size()
func queueDeath(u, dq, fatal: Dictionary) -> void:
	killUnit(u, null, true, fatal)
	if dq != null: dq.append(true)
func flush_deferred() -> void:
	while deferred.size() > 0:
		var c: Callable = deferred.pop_front(); c.call()

# ======================= movement =======================
func passable(u, q, r, occ) -> bool:
	if not onBoard(q, r): return false
	if blocks(terr(q, r)): return false
	var o = occ.get(hkey(q, r))
	if o != null and o["side"] != u["side"] and not jt(u.get("isSq")): return false
	return true
func moveRules(u) -> Dictionary: # the same values as the game's fresh object; callers only read it
	var k = "sq" if (u != null and jt(u.get("isSq"))) else (String(u["fac"]) if u != null else "")
	var c = _mr.get(k)
	if c == null:
		c = _moveRules_raw(u); _mr[k] = c
	return c
func _moveRules_raw(u) -> Dictionary:
	var o = MOVE_BASE.duplicate()
	if u != null and not jt(u.get("isSq")) and jt(MOVE_RULES.get(u["fac"])):
		for k in MOVE_RULES[u["fac"]].keys(): o[k] = MOVE_RULES[u["fac"]][k]
	return o
func canEnd(u, q, r, occ) -> bool:
	if not onBoard(q, r) or blocks(terr(q, r)): return false
	var o = occ.get(hkey(q, r))
	return o == null or is_same(o, u) or (u.get("id") != null and o.get("id") == u.get("id"))
func _bowOpen(u, q, r, f, occ) -> bool:   # R497: the bow hex may cross a friendly ship mid-move, never terrain, the board edge or an enemy (wings included)
	var d = DIRS[posmod(int(f), 6)]; var bq = float(q) + d[0]; var br = float(r) + d[1]
	if not onBoard(bq, br) or blocks(terr(bq, br)): return false
	var o = occ.get(hkey(bq, br))
	return o == null or is_same(o, u) or o["side"] == u["side"]
func _sk(s) -> String:
	var base = hkey(s.q, s.r) + "," + str(int(s.f)) + "," + str(int(s.t))
	if s.get("passed") != null:
		var a = s["passed"].duplicate(); a.sort(); var pk = ""
		for x in a: pk += ("-" if pk != "" else "") + str(x)
		base += "|" + pk
	if z0(s.get("dv")) > 0: base += "|d"
	return base
func _passAdd(u, s, nq, nr) -> Array:
	var out = (s.get("passed") if s.get("passed") != null else []).duplicate()
	var pose := posView(u, nq, nr, s.f)
	for e in alive("enemy"):
		if jt(e.get("isSq")): continue
		if hdist(pose, e) == 1 and not out.has(e["id"]): out.append(e["id"])
	out.sort()
	return out
func _friendlyNear2(u, q, r, f = null) -> bool:
	var pose := posView(u, q, r, f)
	for x in alive("player"):
		if x["id"] != u["id"] and not jt(x.get("isSq")) and hdist(pose, x) <= 2: return true
	return false
func _reachAllowed(s, u, baseMP, mb, scar, loose, toward_flag) -> bool:
	var lim = baseMP + mb
	if scar: lim += min(2, (s.get("passed") if s.get("passed") != null else []).size())
	if loose and not _friendlyNear2(u, s.q, s.r, s.f): lim += 1.0
	if toward_flag: lim += 1.0
	return s.cost <= lim

# Keep the original reach search and state order. A route node only adds the other
# equal-cost parents, so route preferences cannot add moves or change their price.
class ReachRoutes:
	# An edge is one whole number: the parent's queue index * EDGE, plus EdgeBit flags for how the ship flew it. The step
	# itself is only built for a route that is used (_reach_step).
	const EDGE := 512
	var first := PackedInt64Array([0])
	var ties := {}
	var nodes: Array[Dictionary] = []   # the search's queue: where each edge ends
	var steps := {}
	var flag_limits := {} # queue index -> WITHIN if the bonus is required, OUTSIDE if outside the radius
	var choices := {}
	var courses := {}
	var memo := {}
	var start: Vector2i

	func add(slot: int, edge: int) -> void:
		if slot < 0: first.append(edge)
		elif ties.has(slot): ties[slot].append(edge)
		else: ties[slot] = [first[slot], edge]

# The low bits of an edge: travel heading plus one (0 for a pivot), then these.
enum EdgeBit { HEADING = 7, ALLY = 8, SLIP = 16, REV = 32, ROCK = 64, FOE = 128, DIVED = 256 }

func _reach_route_has_choice(routes: ReachRoutes, i: int) -> bool:
	if i == 0: return false
	if not routes.choices.has(i):
		routes.choices[i] = routes.ties.has(i) or _reach_route_has_choice(routes, routes.first[i] / ReachRoutes.EDGE)
	return routes.choices[i]

# The step an edge stands for, as moveUnit and the screens read it. One dictionary per edge, shared by every route on it.
func _reach_step(routes: ReachRoutes, i: int, edge: int) -> Dictionary:
	var key := edge * 1048576 + i
	var step = routes.steps.get(key)
	if step != null: return step
	var node := routes.nodes[i]
	step = {"q": node.q, "r": node.r, "f": node.f}
	var heading := (edge & EdgeBit.HEADING) - 1
	if heading < 0: step["rot"] = true
	if edge & EdgeBit.SLIP:
		step["slip"] = 1
		step["side"] = 1 if heading == (int(node.f) + 1) % 6 else -1
	if edge & EdgeBit.REV: step["rev"] = 1
	if edge & EdgeBit.ROCK: step["over"] = 1
	if edge & EdgeBit.FOE: step["over"] = -1
	if edge & EdgeBit.DIVED: step["dived"] = 1
	routes.steps[key] = step
	return step

func _reach_cross(a: Vector2i, b: Vector2i) -> int:
	return a.x * b.y - a.y * b.x

func _reach_course(delta: Vector2i) -> Array[int]:
	var course: Array[int] = [0, 1, 2, 3, 4, 5]
	# The two grid headings that straddle an off-axis course are one travel
	# bearing. Alternating them tracks a straight line, not a series of bends.
	for i in range(6):
		var j := (i + 1) % 6
		if _reach_cross(Vector2i(DIRS[i][0], DIRS[i][1]), delta) > 0 and _reach_cross(delta, Vector2i(DIRS[j][0], DIRS[j][1])) > 0:
			course[j] = i
			break
	return course

enum ReachFlag { ANY, WITHIN, OUTSIDE }

func _rank_reach_route(routes: ReachRoutes, i: int, bearing: Vector2i, course: Array[int], next_heading: int, flag: int) -> Array:
	var limit: int = routes.flag_limits.get(i, ReachFlag.ANY)
	if limit == ReachFlag.WITHIN:
		if flag == ReachFlag.OUTSIDE: return []
		flag = ReachFlag.WITHIN
	elif limit == ReachFlag.OUTSIDE:
		if flag == ReachFlag.WITHIN: return []
		flag = ReachFlag.ANY
	if i == 0:
		return [] if flag == ReachFlag.OUTSIDE else [Vector3i.ZERO, 0, []]
	# Pack node, outgoing direction (-1 through 5), and flag mode beside the
	# bearing. Collinear destinations share scores because line error scales uniformly.
	var key := Vector3i(bearing.x, bearing.y, i * 21 + (next_heading + 1) * 3 + flag)
	if routes.memo.has(key): return routes.memo[key]
	var best: Array = []
	var score := Vector3i.ZERO
	var area := _reach_cross(bearing, Vector2i(int(routes.nodes[i].q), int(routes.nodes[i].r)) - routes.start)
	var edges = routes.ties.get(i)
	if edges == null: edges = [routes.first[i]]
	for edge: int in edges:
		var heading := (edge & EdgeBit.HEADING) - 1
		var moves := heading >= 0
		var prefix := _rank_reach_route(routes, edge / ReachRoutes.EDGE, bearing, course, heading if moves else next_heading, flag)
		if prefix.is_empty(): continue
		var candidate: Vector3i = prefix[0]
		if moves:
			var bend := 0
			if next_heading >= 0 and course[heading] != course[next_heading]:
				var angle := absi(heading - next_heading)
				bend = mini(angle, 6 - angle)
			candidate += Vector3i(int(edge & EdgeBit.ALLY != 0), bend * bend, area * area)
		if best.is_empty() or candidate < score:
			score = candidate
			best = [score, edge, prefix]
	routes.memo[key] = best
	return best

func _reach_bearing(delta: Vector2i) -> Vector2i:
	var a := absi(delta.x)
	var b := absi(delta.y)
	while b != 0:
		var rest := a % b
		a = b
		b = rest
	return delta / a if a > 1 else delta

# States-only planners inspect end states, then resolve just the route they use.
func resolveReachRoute(reach: Dictionary, s: Dictionary) -> Dictionary:
	if s.has("path"): return s
	var routes: ReachRoutes = reach.routes
	var i: int = s.route_index
	var path: Array = []
	if _reach_route_has_choice(routes, i):
		var bearing := _reach_bearing(Vector2i(int(s.q), int(s.r)) - routes.start)
		if not routes.courses.has(bearing): routes.courses[bearing] = _reach_course(bearing)
		var flag_mode := ReachFlag.ANY
		if s.has("toward_flag"): flag_mode = ReachFlag.WITHIN if s.toward_flag else ReachFlag.OUTSIDE
		var route := _rank_reach_route(routes, i, bearing, routes.courses[bearing], -1, flag_mode)
		var at := i
		while not route.is_empty() and not route[2].is_empty():
			path.append(_reach_step(routes, at, route[1]))
			at = route[1] / ReachRoutes.EDGE
			route = route[2]
	if path.is_empty():
		while i > 0:
			var edge := routes.first[i]
			path.append(_reach_step(routes, i, edge))
			i = edge / ReachRoutes.EDGE
	path.reverse()
	s.path = path
	s.erase("route_index")
	s.erase("toward_flag")
	# These describe the flown route. move_hexes remains the shortest rules count.
	if s.has("slips"):
		var slips := 0; var revs := 0; var overs := 0; var dived := 0
		for step in path:
			slips += int(step.has("slip"))
			revs += int(step.has("rev"))
			overs += int(step.has("over"))
			dived += int(step.has("dived"))
		s.slips = slips; s.revs = revs; s.overs = overs; s.dived = dived
	return s

# What one ship meets on one hex. A reach search asks about the same hex from every side and facing, so it works each
# hex out once and keeps the answer, under hexId, for that search only. Nothing outlives the call, so nothing can go stale.
enum ReachHex {
	ON = 1,      # on the board; without this no other bit is set
	OVER = 2,    # rock or hulk: may be crossed at a price
	SHUT = 4,    # any other blocking terrain
	FOE = 8,     # held by the other side
	ALLY = 16,   # held by another friendly ship (wings do not count)
	BOW = 32,    # a two-hex ship's bow may pass through (_bowOpen)
	FREE = 64,   # the ship may stop here (canEnd, footFits)
}
func _reach_hex(u, q, r, occ: Dictionary) -> int:
	if not onBoard(q, r): return 0
	var bits: int = ReachHex.ON
	var kind = terr(q, r)
	var shut := blocks(kind)
	if shut: bits |= ReachHex.OVER if kind == "rock" or kind == "hulk" else ReachHex.SHUT
	var o = occ.get(_hex_key(q, r))
	if o == null: return bits if shut else bits | ReachHex.BOW | ReachHex.FREE
	var mine := is_same(o, u)
	if o["side"] != u["side"]: bits |= ReachHex.FOE
	elif not mine and not jt(o.get("isSq")): bits |= ReachHex.ALLY
	if not shut:
		if mine or o["side"] == u["side"]: bits |= ReachHex.BOW
		if mine or (u.get("id") != null and o.get("id") == u.get("id")): bits |= ReachHex.FREE
	return bits

func computeReach(u, states_only: bool = false, defer_routes: bool = false, extra_mp = 0) -> Dictionary:
	var map = {}; var states = []
	var baseMP = postFireMp(u) + extra_mp; var mb = treeMoveBonus(u)   # Razormaw T2a: +1 movement only for a move that ends closer to the named prey
	var scar = treeSkill("allScars") != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge")   # Grax T3a
	var loose = treeSkill("loosePack") != null and u["side"] == "player" and not jt(u.get("isSq"))   # Hullbreakers shared B1b
	var flag = treeFlagUnit() if treeSkill("standardForward") != null and u["side"] == "player" and not jt(u.get("isSq")) else null   # Hegemony shared C1b
	var fwd := flag != null
	var flag_distance = hdist(u, flag) if fwd else 0
	var dive = treeSkill("mirrorAside") != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge") and not jt(u.get("treeDiveUsed"))   # Vell T2a
	var occ = _occ_ids(); var R = moveRules(u); var MP = baseMP + mb + (2.0 if scar else 0.0) + (1.0 if loose else 0.0) + (1.0 if fwd else 0.0); var noOver = jt(u.get("postFire"))
	if noOver: MP = _limitPostMp(u, MP)   # Include conditional movement and ability previews in the same limit.
	var held := ramBraced(u)   # issue 4837: no conditional bonus moves or turns a ship that braced on its ram
	if held: MP = 0.0
	var start = {"q": u["q"], "r": u["r"], "f": u["facing"], "t": 0, "cost": 0, "move_hexes": 0, "passed": ([] if scar else null)}
	if fwd: start.toward_flag = true
	# A state's key: hexId, facing, then turns made plus 64 once the free dive is spent. Only the scar's list of passed
	# ships still needs text (_sk).
	var start_key = _sk(start) if scar else (hexId(start.q, start.r) * 8 + int(start.f)) * 65536
	var seen := {start_key: 0}
	var queue: Array[Dictionary] = [start]
	var keys: Array = [start_key]
	var costs: Array = [start.cost]   # queue[i].cost, for the tie check on every step
	var places: Array[int] = [hexId(start.q, start.r)]   # queue[i]'s hexId
	var hexes := {}   # hexId -> ReachHex bits
	var memo := _memo_on()
	var step_ids: Array[int] = []   # hexId change for one step along each heading
	for d in DIRS: step_ids.append(int(d[0]) * 1024 + int(d[1]))
	var routes := ReachRoutes.new() if not states_only or defer_routes else null
	if routes != null: routes.start = Vector2i(int(start.q), int(start.r)); routes.nodes = queue
	var qi := 0
	var pivotFree: bool = jt(R.get("pivot")) and not jt(u.get("pivotUsed"))
	var sq := jt(u.get("isSq"))
	var can_turn := not sq and not jt(u.get("noTurn"))
	var turns = 0 if held else u.get("turnsLeft")
	var side = u["side"]
	var two := _fp2(u)   # R497: a two-hex ship's bow must find open space on every step and turn
	var limited: bool = scar or loose or fwd
	var move_options: Array[Array] = []
	if not sq:
		for f in range(6):
			move_options.append([[f, 1, 0], [(f + 1) % 6, R["slip"], EdgeBit.SLIP], [(f + 5) % 6, R["slip"], EdgeBit.SLIP], [(f + 3) % 6, R["rev"], EdgeBit.REV]])
	while qi < queue.size():
		var parent := qi
		var s := queue[qi]; var key = keys[qi]; qi += 1
		if seen[key] != parent: continue
		var scost = costs[parent]
		if scost > MP: continue
		if limited:
			var within: bool = fwd and s.toward_flag
			var allowed := _reachAllowed(s, u, baseMP, mb, scar, loose, false)
			if not allowed and (not within or not _reachAllowed(s, u, baseMP, mb, scar, loose, true)): continue
			if fwd and routes != null:
				if not allowed: routes.flag_limits[parent] = ReachFlag.WITHIN
				elif hdist(posView(u, s.q, s.r, s.f), flag) > flag_distance: routes.flag_limits[parent] = ReachFlag.OUTSIDE
		states.append(parent)
		if scost >= MP and not (pivotFree and not noOver and int(s.t) == 0 and can_turn and s.t < turns): continue   # issue 1560: the free pivot is still offered with no movement left (not after firing, R396)
		var hex := places[parent]; var st_t := int(s.t)
		if sq:
			for f in range(6):
				var at: int = hex + step_ids[f]
				var k := (at * 8 + f) * 65536 + st_t
				var cost = scost + 1
				var slot: int = seen.get(k, -1)
				if slot >= 0:
					if cost < costs[slot]: slot = -1
					elif routes == null or cost != costs[slot]: continue
				var d = DIRS[f]; var nq = s.q + d[0]; var nr = s.r + d[1]
				var bits = hexes.get(at)
				if bits == null:
					bits = _reach_hex(u, nq, nr, occ)
					if memo: hexes[at] = bits
				if not (bits & ReachHex.ON) or bits & (ReachHex.OVER | ReachHex.SHUT): continue   # passable, for a wing
				if routes != null: routes.add(slot, parent * ReachRoutes.EDGE + f + 1 + (EdgeBit.ALLY if bits & ReachHex.ALLY else 0))
				if slot >= 0: continue
				seen[k] = queue.size(); keys.append(k); costs.append(cost); places.append(at)
				queue.append({"q": nq, "r": nr, "f": f, "t": s.t, "cost": cost, "move_hexes": s.move_hexes + 1})
		else:
			var sf = int(s.f); var spent_dive: bool = dive and z0(s.get("dived")) > 0
			for o3 in move_options[sf]:
				var kind: int = o3[2]
				var c = o3[1]
				if kind != 0 and scost == 0 and MP > 0: c = min(c, MP)
				var cost = scost + c
				if cost > MP: continue
				var df: int = o3[0]
				var at: int = hex + step_ids[df]
				var bits = hexes.get(at)
				if bits == null:
					bits = _reach_hex(u, s.q + DIRS[df][0], s.r + DIRS[df][1], occ)
					if memo: hexes[at] = bits
				if not (bits & ReachHex.ON) or bits & ReachHex.SHUT: continue
				var over := 1 if bits & ReachHex.OVER else (-1 if bits & ReachHex.FOE else 0)
				if over != 0 and noOver: continue
				if two:
					var bow: int = at + step_ids[sf]
					var ahead = hexes.get(bow)
					if ahead == null:
						ahead = _reach_hex(u, s.q + DIRS[df][0] + DIRS[sf][0], s.r + DIRS[df][1] + DIRS[sf][1], occ)
						if memo: hexes[bow] = ahead
					if not (ahead & ReachHex.BOW): continue
				var dived = false
				if over != 0:
					if over < 0 and dive and not spent_dive: dived = true
					else:
						cost = scost + (c + R["over"])
						if cost > MP: continue
				var dv := 1 if spent_dive or dived else 0   # issue 1560: a state that has used its free dive is not the same as one that still has it
				var passed = null; var k
				if scar:
					passed = _passAdd(u, s, s.q + DIRS[df][0], s.r + DIRS[df][1])
					k = _sk({"q": s.q + DIRS[df][0], "r": s.r + DIRS[df][1], "f": s.f, "t": s.t, "passed": passed, "dv": dv})
				else: k = (at * 8 + sf) * 65536 + st_t + 64 * dv
				var slot: int = seen.get(k, -1)
				if slot >= 0:
					if cost < costs[slot]: slot = -1
					elif routes == null or cost != costs[slot]: continue
				var nq = s.q + DIRS[df][0]; var nr = s.r + DIRS[df][1]
				if routes != null:
					var flown := parent * ReachRoutes.EDGE + df + 1 + kind
					if bits & ReachHex.ALLY: flown += EdgeBit.ALLY
					if over != 0: flown += EdgeBit.ROCK if over > 0 else EdgeBit.FOE
					if dived: flown += EdgeBit.DIVED
					routes.add(slot, flown)
				if slot >= 0: continue
				seen[k] = queue.size(); keys.append(k); costs.append(cost); places.append(at)
				var slips = s.get("slips"); var revs = s.get("revs"); var overs = s.get("overs")   # unset at the start
				var next := {"q": nq, "r": nr, "f": s.f, "t": s.t, "cost": cost, "move_hexes": s.move_hexes + 1,
					"slips": (slips if slips else 0) + int(kind == EdgeBit.SLIP), "revs": (revs if revs else 0) + int(kind == EdgeBit.REV),
					"overs": (overs if overs else 0) + int(over != 0), "dived": dv, "passed": passed}
				if fwd: next.toward_flag = s.toward_flag and hdist(posView(u, nq, nr, s.f), flag) <= flag_distance
				queue.append(next)
		if can_turn and s.t < turns:
			var tc = 0 if (pivotFree and s.t == 0) else 1
			if scost + tc <= MP or tc == 0:
				for dd in [1, -1]:
					var f = (int(s.f) + dd + 6) % 6
					if two and not _reach_fits(u, s, f, occ, hexes, hex, hex + step_ids[f], memo): continue   # R497: a pivot in a planned route needs the same room as a direct turn (turnRoom)
					var t = s.t + 1
					var cost = scost + tc
					var dv := 1 if dive and z0(s.get("dived")) > 0 else 0
					var k = _sk({"q": s.q, "r": s.r, "f": f, "t": t, "passed": s.passed, "dv": dv}) if scar else (hex * 8 + f) * 65536 + int(t) + 64 * dv
					var slot: int = seen.get(k, -1)
					if slot >= 0:
						if cost < costs[slot]: slot = -1
						elif routes == null or cost != costs[slot]: continue
					if routes != null: routes.add(slot, parent * ReachRoutes.EDGE)
					if slot >= 0: continue
					seen[k] = queue.size(); keys.append(k); costs.append(cost); places.append(hex)
					var next := {"q": s.q, "r": s.r, "f": f, "t": t, "cost": cost, "move_hexes": s.move_hexes,
						"slips": s.get("slips"), "revs": s.get("revs"), "overs": s.get("overs"), "dived": dv, "passed": s.get("passed")}
					if fwd: next.toward_flag = s.toward_flag
					queue.append(next)
	var ok = []
	var prey = treePrey() if mb > 0.0 else null
	var reach := {"states": ok}
	if routes != null: reach.routes = routes
	for i in states:
		var s := queue[i]
		if seen[keys[i]] != i: continue
		var hex := places[i]
		if not _reach_fits(u, s, s.f, occ, hexes, hex, hex + step_ids[posmod(int(s.f), 6)] if two else -1, memo) or (prey != null and s.cost > baseMP and hdist(posView(u, s.q, s.r, s.f), prey) >= hdist(u, prey)): continue
		# The FIFO's first path at this cost and turn count has the fewest
		# travel steps. Keep that count even if an equal-cost route flies farther.
		if routes != null: s.route_index = i
		if not states_only: resolveReachRoute(reach, s)
		ok.append(s)
	if states_only: return reach
	var best := {}   # map, under hexId
	for s in ok:
		if s.q == u["q"] and s.r == u["r"]: continue
		var hex := hexId(s.q, s.r); var c = best.get(hex)
		if c == null or s.cost < c.cost or (s.cost == c.cost and s.t < c.t): best[hex] = s; map[hkey(s.q, s.r)] = s
	return {"map": map, "states": ok}
# footFits (canEnd for a one-hex ship, bow -1) for a pose in a reach search, read from the search's own hexes
func _reach_fits(u, s: Dictionary, f, occ: Dictionary, hexes: Dictionary, hex: int, bow: int, memo: bool) -> bool:
	var bits = hexes.get(hex)
	if bits == null:
		bits = _reach_hex(u, s.q, s.r, occ)
		if memo: hexes[hex] = bits
	if not (bits & ReachHex.FREE): return false
	if bow < 0: return true
	bits = hexes.get(bow)
	if bits == null:
		var d = DIRS[posmod(int(f), 6)]
		bits = _reach_hex(u, s.q + d[0], s.r + d[1], occ)
		if memo: hexes[bow] = bits
	return bits & ReachHex.FREE != 0
func _commit(u, state, ctx: Dictionary, patrol := false) -> void:
	if ctx.committed: return
	ctx.committed = true
	var path: Array = state.path
	var fgC = treeFlagUnit() if treeSkill("standardForward") != null else null; var fgD0 = hdist(u, fgC) if fgC != null else 0.0
	for st in path:
		if not jt(st.get("rot")):
			u["q"] = st.q; u["r"] = st.r
	u["facing"] = path[path.size() - 1].f
	u["mp"] = max(0, u["mp"] - state.cost)
	if jt(u.get("postFire")): _spendPostMp(u, state.cost)
	u["turnsLeft"] = u["turnsLeft"] - state.t
	if state.t > 0 and jt(moveRules(u).get("pivot")): u["pivotUsed"] = true
	u["moved"] = true
	u["hexMoved"] = z0(u.get("hexMoved")) + moveHexCount(state)
	if u["side"] == "player" and not jt(u.get("isSq")) and rfx("afterburn") > 0 and u["mp"] <= 0 and z0(u.get("hexMoved")) >= 1 and not jt(u.get("afterburnOn")):   # issue 1653 Overdriven Thruster Pins
		u["afterburnOn"] = 1; u["evBuff"] = min(45, z0(u.get("evBuff")) + rfx("afterburn")); flt(u, "Afterburn", "#9fe3ff", -24)
	if state.get("passed") != null and state["passed"].size() > 0: treeFx(u, "allScars", "the scars carry")   # Grax T3a
	for pD in path:
		if jt(pD.get("dived")): u["treeDiveUsed"] = 1; treeFx(u, "mirrorAside", "the mirror steps aside"); break   # Vell T2a
	if z0(u.get("treeWarlord")) == 1: u["treeWarlord"] = 2; u["mp"] = u["mp"] + state.cost; u["postMp"] = max(z0(u.get("postMp")), state.cost)   # Grax capstone 2: the flagship regains its run once
	if jt(B.get("usage")) and u["side"] == "player" and not jt(u.get("isSq")): B["usage"]["moves"] = B["usage"]["moves"] + 1
	if patrol: treePatrolStrike(u)   # issue 4552: from the hex it entered, before anything answers the move
	if jt(u.get("dead")): return
	treeAfterMove(u)
	if fgC != null: treeMoveTowardFlag(u, path, fgD0)
# opts.onLate (fire on the move) runs inside the burn, after the ship is committed to its hex, exactly as the headless game does
func moveUnit(u, state, opts = null) -> void:   # issue 1450: a player move can be taken back until anything else happens
	var um = undoMark(u); _moveUnit_raw(u, state, opts); undoSeal(u, um)
func _moveUnit_raw(u, state, opts = null) -> void:
	if not inThisBattle(u): return
	var live = liveFrom(null); var ctx = {"committed": false}
	emit({"t": "move", "unit": u["id"], "path": state.path.duplicate(true), "late_fire": opts != null and opts.get("onLate") != null}); hook("move", u)
	if opts != null and opts.get("onLate") != null:
		if live.call():
			_commit(u, state, ctx); opts["onLate"].call()
	if B != null: B["prog"] = z0(B.get("prog")) + 1
	if not live.call(): return
	if ctx.committed: treePatrolStrike(u)
	else: _commit(u, state, ctx, true)
	treeHeldFire(u)
	objAfterMove(u)

func freePivot(u) -> bool: return jt(moveRules(u).get("pivot")) and not jt(u.get("pivotUsed"))
func canRotate(u) -> bool: return not jt(u.get("dead")) and not jt(u.get("isSq")) and not jt(u.get("noTurn")) and (u["turnsLeft"] > 0 or z0(u.get("treeFreeTurn")) > 0 or riderFace(u)) and (u["mp"] > 0 or freePivot(u) or z0(u.get("treeFreeTurn")) > 0 or riderFace(u)) and not jt(u.get("braced")) and (not jt(u.get("postFire")) or z0(u.get("treeFreeTurn")) > 0 or postFireMp(u) > 0)   # R396: firing ends a non-Glasswright ship's movement, turns in place included
# What one turn in place spends, in this order: the Thorne rider's free turn (issue 1651), a skill's free turn, a free pivot,
# else one movement and one turn. The battle screen's turn planner (battle.gd _turns_ok) runs this same function on a copy,
# so the preview can never charge differently from the real turn (Artoo on PR 1876). Returns true for a free turn.
func spendTurn(u) -> bool:
	# The rider lasts all round and does not spend the tree's free turn.
	if riderFace(u): return true
	var freeTurn = z0(u.get("treeFreeTurn")) > 0
	if freeTurn: u["treeFreeTurn"] = 0
	elif freePivot(u): u["pivotUsed"] = true
	else:
		u["mp"] = u["mp"] - TURN_MP_COST
		if jt(u.get("postFire")): _spendPostMp(u, TURN_MP_COST)
	if not freeTurn: u["turnsLeft"] = u["turnsLeft"] - 1
	return freeTurn
# R497: room for a turn in place. One facing step swings a two-hex ship's bow into the neighbouring hex around its pivot;
# that hex must be on the board, clear of blocking terrain and of every other ship. Every other ship always has room.
func faceOk(u, f) -> bool: return not _fp2(u) or footFits(u, u["q"], u["r"], f)   # a skill's free facing change follows the same room rule
func turnRoom(u, dir) -> bool:
	if not _fp2(u): return true
	return footFits(u, u["q"], u["r"], (int(u["facing"]) + int(dir) + 6) % 6)

enum TurnPlan { OK, STOPPED, NO_ROOM }

func _turnPlanStep(u, dir: int) -> TurnPlan:
	if not canRotate(u): return TurnPlan.STOPPED
	return TurnPlan.OK if turnRoom(u, dir) else TurnPlan.NO_ROOM

# A single turn may finish an activation. For a longer plan, each middle heading must keep it open under the same
# rule as the human handoff, including actions a further pivot could unlock. Play the turns on a copy so a tree swap
# or mirror turn changes the next bow check just as it would on commit.
func turnPlan(u, rot: int) -> TurnPlan:
	if rot == 0: return TurnPlan.OK
	var dir := signi(rot)
	var problem := _turnPlanStep(u, dir)
	if problem != TurnPlan.OK or absi(rot) == 1: return problem
	var live_b = B; var live_run = RUN; var live_cause := end_cause; var ev_on := events_on; var hk = hook_cb; var seed := rng.rng_s; var uid = UID
	B = live_b.duplicate(true); events_on = false; hook_cb = null
	if live_run is Dictionary: RUN = live_run.duplicate(false); RUN.erase("timeline")
	var ship = _unitById(u["id"])
	for k in absi(rot) - 1:
		_rotateUnit_raw(ship, dir)
		if not canStillAct(ship):
			problem = TurnPlan.STOPPED
			break
		problem = _turnPlanStep(ship, dir)
		if problem != TurnPlan.OK: break
	B = live_b; RUN = live_run; end_cause = live_cause; events_on = ev_on; hook_cb = hk; rng.rng_s = seed; UID = uid
	return problem

func rotateUnit(u, dir) -> void:
	if not canRotate(u) or not turnRoom(u, dir):
		_rotateUnit_raw(u, dir); return   # refused. It says when there is no room, and another ship's move can still be undone (issue 4743)
	var um = undoMark(u); _rotateUnit_raw(u, dir); undoSeal(u, um)
func _rotateUnit_raw(u, dir) -> void:
	if not canRotate(u) or not inThisBattle(u): return
	if not turnRoom(u, dir):   # R497: a two-hex ship needs open space for its bow to swing into; refused out loud, never silently
		emit({"t": "turn_blocked", "unit": u["id"], "dir": int(dir)}); flt(u, "No room to turn", "#ffcf7a"); return
	var live = liveFrom(u); var f = (int(u["facing"]) + int(dir) + 6) % 6
	spendTurn(u); u["moved"] = true
	emit({"t": "move", "unit": u["id"], "path": [{"q": int(u["q"]), "r": int(u["r"]), "f": f, "rot": true}], "late_fire": false}); hook("rotate", u)
	if not live.call(): return
	u["facing"] = f
	treeAfterMove(u)
	# R525: a turn in place can move a capital's bow into the exit band.
	if _fp2(u) and u["side"] == "player" and g(B.get("obj"), "type") == "break": objAfterMove(u)
# ---------------- issue 1450 (Ryan, Nov 21 2026, R376): undo a move before firing (battle.js undoMark ... undoMove) ----------------
# A player ship's moves and turns can be taken back, one at a time, while nothing else has happened since: no shot, ram,
# ability, order or Command (undoSpend), no dice drawn (the PRNG state is compared), and no other change anywhere in
# the battle (a print of the whole battle state, leaving out only the ship's own move fields and the move counter, must be
# identical). A tree effect after the move, an objective exit, terrain damage or fire on the move therefore block it by
# themselves. UNDO lives outside B (never battle state); a battle replaced by a new B (a new battle, a restored save) drops it.
# UNDO_ON: set by battle_api new_battle (the game) and by parity fixtures with undo; the sims and the bot harness leave it off.
var UNDO_ON := false
var UNDO: Variant = null
const UNDO_KEYS := ["q", "r", "facing", "mp", "postMp", "stillMp", "turnsLeft", "pivotUsed", "moved", "hexMoved", "treeFreeTurn", "treeWarlord", "afterburnOn", "evBuff"]   # the last two: issue 4651, Afterburn on the last step
const UNDO_SKIP_B := {"units": 1, "cfg": 1, "prog": 1, "sel": 1, "reach": 1, "armed": 1, "mode": 1, "inspect": 1, "busy": 1, "usage": 1, "log": 1}
const UNDO_SKIP_U := {"t": 1, "ship": 1}
func _undoPrintAll(u) -> String:
	var us := UNDO_SKIP_U.duplicate()
	for k in UNDO_KEYS: us[k] = 1
	var usage = null
	if B.get("usage") is Dictionary:
		usage = B["usage"].duplicate(); usage.erase("moves")
	var parts := PackedStringArray(); var memo := {}   # issue 4589: the ships repeat the same few hundred names
	for x in B["units"]: parts.append(JSM.canon(x, "u", us if is_same(x, u) else UNDO_SKIP_U, false, memo))
	return JSM.canon(B, "b", UNDO_SKIP_B, false, memo) + "|" + str((B["log"] as Array).size() if B.get("log") is Array else 0) + "|" + JSM.canon(usage) + "|" + str(UID) + "|" + ",".join(parts)
func _undoPick(u) -> Dictionary:
	var o := {}
	for k in UNDO_KEYS: o[k] = u.get(k)
	return o
func _undoSame(a: Dictionary, b: Dictionary) -> bool:
	for k in UNDO_KEYS:
		var x = a.get(k); var y = b.get(k)
		if x == null or y == null:
			if x != y: return false
		elif typeof(x) != typeof(y) and not ((x is int or x is float) and (y is int or y is float)): return false
		elif x != y: return false
	return true
func _undoCtx(u, make: bool) -> Variant:
	if not UNDO_ON or B == null or u == null or u["side"] != "player" or jt(u.get("isSq")): return null
	if UNDO != null and is_same(UNDO.b, B) and UNDO.id == u["id"] and UNDO.round == B["round"] and UNDO.side == B["side"]: return UNDO
	if not make: return null
	UNDO = {"b": B, "id": u["id"], "round": B["round"], "side": B["side"], "stack": [], "spent": false}
	return UNDO
func undoSpend() -> void:
	if UNDO != null:
		UNDO.spent = true; UNDO.stack = []
func _undoStill(u, e: Dictionary) -> bool:
	return not jt(u.get("dead")) and not jt(B.get("over")) and not jt(u.get("activated")) and rng.rng_u32() == e.rng and _undoSame(_undoPick(u), e.after) and _undoPrintAll(u) == e.print
func undoMark(u) -> Variant:
	var c = _undoCtx(u, true)
	if c == null or c.spent or jt(u.get("dead")) or jt(B.get("over")) or jt(u.get("postFire")): return null
	for w in u["weapons"]:
		if jt(w.get("fired")): return null
	var top = c.stack[c.stack.size() - 1] if c.stack.size() > 0 else null
	if top != null and not _undoStill(u, top):
		undoSpend(); return null
	return {"c": c, "e": {"keys": _undoPick(u), "moves": B["usage"].get("moves") if B.get("usage") is Dictionary else null, "rng": rng.rng_u32(),
		"print": top.print if top != null else _undoPrintAll(u),   # issue 4589: _undoStill has just found the state equal to this print
		"free": c.stack.size() == 0 and jt(B.get("alt")) and B.get("activeUnit") != null and is_same(B["activeUnit"], u)}}
func undoSeal(u, m) -> void:
	if m == null or not is_same(UNDO, m.c) or m.c.spent: return
	var e: Dictionary = m.e
	if jt(u.get("dead")) or not is_same(B, m.c.b) or jt(B.get("over")) or rng.rng_u32() != e.rng or _undoPrintAll(u) != e.print:
		undoSpend(); return
	e["after"] = _undoPick(u)
	if _undoSame(e.keys, e.after): return   # nothing moved (a turn the rules refused)
	m.c.stack.append(e)
func canUndo(u) -> bool:
	var c = _undoCtx(u, false)
	return c != null and not c.spent and c.stack.size() > 0 and _undoStill(u, c.stack[c.stack.size() - 1])
func undoDepth(u) -> int: return UNDO.stack.size() if canUndo(u) else 0
func undoMove(u) -> bool:
	if not canUndo(u): return false
	var e: Dictionary = UNDO.stack.pop_back()
	for k in UNDO_KEYS:
		if e.keys[k] == null: u.erase(k)
		else: u[k] = e.keys[k]
	if B.get("usage") is Dictionary and e.moves != null: B["usage"]["moves"] = e.moves
	if e.free and UNDO.stack.size() == 0 and B.get("activeUnit") != null and is_same(B["activeUnit"], u):
		B["activeUnit"] = null   # the first move undone: the ship has done nothing, so another may go first
		if u.get("treePreyRear") != null: u["treePreyRear"] = null   # its Debt Hunts note goes too. Without one, no key is added
	emit({"t": "undo", "unit": u["id"], "q": int(u["q"]), "r": int(u["r"]), "f": int(u["facing"]), "active": B.get("activeUnit") != null})
	hook("undo", u); return true
# ======================= B3 faction identity, travelling torpedoes, B4 Hunter, verbs, wing doctrines, v54 doctrines =======================
func canFade(u) -> bool: return u["fac"] == "glasswrights"
func treeFullFade(u) -> bool: return treeSkill("splitThree") != null and u != null and u["side"] == "player" and not jt(u.get("isSq")) and not jt(u.get("dead")) and cmdActive(u["side"], "surge")   # Vell T2b
func pinned(u) -> bool: return B != null and u.get("m3Pin") != null and u["m3Pin"] == B["round"]   # issue 1650 Pinned in the Swarm
# Issue 4610: a stationary shot leaves one point for the whole activation. Zero means spent, absent means unrestricted.
func _limitPostMp(u, points):
	return min(points, u["stillMp"]) if u.get("stillMp") != null else points
func _spendPostMp(u, cost) -> void:
	u["postMp"] = max(0, z0(u.get("postMp")) - cost)
	if u.get("stillMp") != null: u["stillMp"] = max(0, u["stillMp"] - cost)
func _postFireState(u) -> Array:
	return [u.get("postFire"), u.get("postMp"), u.get("stillMp"), z0(u.get("claimMp"))]
func _restorePostFire(u, state: Array) -> void:   # free shots and interrupted shots leave the original slip intact
	var post_mp = state[1]; var still_mp = state[2]
	if jt(state[0]) and rfx("claimSurge") > 0:   # issue 4942: movement won by a free shot's kill stays
		var won := maxf(0.0, z0(u.get("claimMp")) - (z0(state[3]) if state.size() > 3 else 0.0))
		if won > 0.0:
			post_mp = z0(post_mp) + won
			if still_mp != null: still_mp = z0(still_mp) + won
	u["postFire"] = state[0]; u["postMp"] = post_mp
	if still_mp == null: u.erase("stillMp")
	else: u["stillMp"] = still_mp
func _grantSlip(u, n) -> void:
	u["postMp"] = _limitPostMp(u, z0(u.get("postMp")) + n)
	u["mp"] = z0(u.get("mp")) + n
func addMp(u, n, fired := false) -> void:   # issue 4552: movement handed out mid-battle (fired: also to a ship that has fired). A pinned ship takes none.
	if pinned(u): return
	if fired: _grantSlip(u, n)
	else: u["mp"] = z0(u.get("mp")) + n
func postFireMp(u):
	if ramBraced(u): return 0   # issue 4837: Surge or a skill can still hand it movement, but it holds its hex
	return min(u["mp"], _limitPostMp(u, z0(u.get("postMp")))) if jt(u.get("postFire")) else u["mp"]
func fstat(fac, k, n = null) -> void: # telemetry counters in B.fstat (never read by rules, but part of the battle state)
	if B == null or not jt(fac): return
	if B.get("fstat") == null: B["fstat"] = {}
	if B["fstat"].get(fac) == null: B["fstat"][fac] = {}
	var F = B["fstat"][fac]; F[k] = z0(F.get(k)) + (1 if n == null else n)
func setupFactionRules() -> void:
	B["syncMark"] = {"player": {}, "enemy": {}}; B["syncLost"] = {"player": false, "enemy": false}
	B["legion"] = {"player": {"max": 0, "used": 0}, "enemy": {"max": 0, "used": 0}}
	for side in ["player", "enemy"]:
		var heg = []
		for u in B["units"]:
			if u["side"] == side and not jt(u.get("isSq")) and not jt(u.get("transport")) and u["fac"] == "meridian" and not jt(u.get("ripped")): heg.append(u)   # R78 Q9: a captured hull with its links ripped out answers no Registry net
		if heg.size() > 0:
			var a = null
			for u in heg:
				if jt(u.get("pflag")): a = u; break
			if a == null:
				for u in heg:
					if jt(u.get("boss")): a = u; break
			if a == null:
				for u in heg:
					if jt(u.get("flagship")): a = u; break
			if a == null:
				var hs = heg.duplicate()
				JSM.ssort(hs, func(x, y): return _byCpHp(x, y))
				a = hs[0]
			a["anchor"] = true
		var dl = 0
		for u in B["units"]:
			if u["side"] == side and not jt(u.get("isSq")) and u["fac"] == "eclipse" and not jt(u.get("ripped")) and jt(u.get("t")) and jt(u["t"].get("reanimate")): dl += 1
		B["legion"][side]["max"] = 2 if dl >= 6 else (1 if dl >= 1 else 0)
	if B.get("tree") != null and B["tree"].size() > 0 and (treeSkill("wideNet") != null or treeSkill("livingRelay") != null):
		var sr = B["syncR"].duplicate() if B.get("syncR") is Dictionary else {}
		sr["player"] = treeHegSyncR(); B["syncR"] = sr
		var fgH = null
		for uH in B["units"]:
			if uH["side"] == "player" and jt(uH.get("anchor")) and not jt(uH.get("dead")): fgH = uH; break
		if fgH == null:
			for uH in B["units"]:
				if uH["side"] == "player" and jt(uH.get("pflag")) and not jt(uH.get("dead")): fgH = uH; break
		if treeSkill("wideNet") != null: treeFx(fgH, "wideNet", "the net reaches one hex further")
		if treeSkill("livingRelay") != null: treeFx(fgH, "livingRelay", "the relay doubles the radius")
func syncAnchor(side):
	if not _evc: return _sync_anchor_raw(side)
	if not _hubs.has(side): _hubs[side] = _sync_anchor_raw(side)
	return _hubs[side]
func _sync_anchor_raw(side):
	if B == null or B.get("syncMark") == null or (B.get("syncLost") != null and jt(B["syncLost"].get(side))): return null
	for u in B["units"]:
		if jt(u.get("anchor")) and u["side"] == side and not jt(u.get("dead")) and not jt(u.get("treeOff")): return u
	return null
func syncR(side): return B["syncR"][side] if (B != null and B.get("syncR") != null and jt(B["syncR"].get(side))) else TB.SYNC_R
func syncDmg(side): return B["syncDmg"][side] if (B != null and B.get("syncDmg") != null and jt(B["syncDmg"].get(side))) else TB.SYNC_DMG
func inSync(u) -> bool:
	if u == null or jt(u.get("isSq")) or u.get("fac") != "meridian" or jt(u.get("dead")) or jt(u.get("ripped")): return false
	if u["side"] == "player" and B["round"] == 1 and jt(B.get("cfg", {}).get("storyMods", {}).get("syncDown")): return false
	var a = syncAnchor(u["side"])
	if a != null and hdist(u, a) <= syncR(u["side"]): return true
	if a != null and u["side"] == "player" and capM3("livingRelay"):   # issue 1650 Secondary Sync Node
		var rl = m3Relay(a)
		return rl != null and hdist(u, rl) <= TB.SYNC_R
	return false
# the Secondary Sync Node: the synced player Directorate ship farthest from the anchor (first in unit order on a tie)
func m3Relay(a) -> Variant:
	var best = null; var bd = -1
	for x in B["units"]:
		if x["side"] != "player" or is_same(x, a) or jt(x.get("dead")) or jt(x.get("isSq")) or jt(x.get("treeOff")) or x.get("fac") != "meridian" or jt(x.get("ripped")): continue
		var d = hdist(x, a)
		if d <= syncR("player") and d > bd: bd = d; best = x
	return best
func syncOn(u, t) -> bool:
	if u == null or t == null or u.get("fac") != "meridian" or B == null or B.get("syncMark") == null: return false
	var m = g(B["syncMark"].get(u["side"]), t.get("id"))
	if m == null or m["r"] != B["round"]: return false
	for id in m["ids"]:
		if id != u["id"]: return inSync(u)
	return false
func syncMarkShot(u, t) -> void:
	if not inSync(u) or t == null: return
	var Mk = B["syncMark"][u["side"]]; var m = Mk.get(t["id"])
	if m == null or m["r"] != B["round"]:
		m = {"r": B["round"], "ids": []}; Mk[t["id"]] = m
	if not m["ids"].has(u["id"]): m["ids"].append(u["id"])
	if B.get("tr") != null and B["tr"].get("syncFirst") != null and B["tr"]["syncFirst"].get(u["side"]) == null: B["tr"]["syncFirst"][u["side"]] = {"id": t["id"], "r": B["round"]}   # Kassar T1b
func syncLose(t) -> void:
	if B == null or t == null or not jt(t.get("anchor")) or B.get("syncLost") == null or jt(B["syncLost"].get(t["side"])): return
	var it = treeSkill("ironTempo")
	if it != null and t["side"] == "player" and B.get("tr") != null and not jt(B["tr"].get("ironTempoUsed")):
		var cands = []
		for u in alive("player"):
			if not is_same(u, t) and not jt(u.get("isSq")) and not jt(u.get("dead")) and not jt(u.get("ripped")) and u["fac"] == "meridian": cands.append(u)
		JSM.ssort(cands, func(a, b):
			var d = b["maxHp"] - a["maxHp"]
			if d != 0: return d
			return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
		if cands.size() > 0:
			B["tr"]["ironTempoUsed"] = 1; t["anchor"] = false; cands[0]["anchor"] = true; treeFx(cands[0], "ironTempo", "the line finds a new hub"); return
	B["syncLost"][t["side"]] = true; t["anchor"] = false
	for u in B["units"]:
		if u["side"] == t["side"] and not jt(u.get("dead")) and not jt(u.get("isSq")) and u["fac"] == "meridian":
			logm(String(t["name"]) + " is lost: the " + ("fleet" if t["side"] == "player" else "enemy line") + " loses its synchronized fire.", pe(t)); break
func syncPull(u, v) -> float:
	if u == null or jt(u.get("isSq")) or u.get("fac") != "meridian" or jt(u.get("anchor")): return 0.0
	var a = syncAnchor(u["side"])
	if a == null: return 0.0
	return max(0, hdist(v, a) - syncR(u["side"]))
func ithChargeTurn(u, shield_was_off: bool) -> void:
	if u["fac"] != "glasswrights" or not (u["shMax"] > 0) or jt(u.get("isSq")): return
	var hit = u["shHit"] if u.get("shHit") != null else [0, 0, 0, 0]
	u["shHit"] = [0, 0, 0, 0]
	if shield_was_off or jt(u.get("regenLock")) or jt(u.get("burning")) or hit.any(func(n): return jt(n)): return
	var add: float = u["shMax"] - float(z0(u.get("shp")))
	if add > 0:
		u["shp"] = u["shMax"]
		fstat("glasswrights", "charge", add)
		syncShields(u)
		_emit_shield_regen(u, add, "ith_charge")
func chorusFeed(t, by) -> void:
	if B == null or t == null or jt(t.get("isSq")): return
	var side = by["side"] if by != null else ("enemy" if t["side"] == "player" else "player")
	if side == t["side"]: return
	var killer = null
	if by != null:
		if jt(by.get("isSq")):
			for x in B["units"]:
				if x["id"] == by.get("parent"): killer = x; break
		else: killer = by
	for u in B["units"]:
		if jt(u.get("dead")) or u["hp"] <= 0 or jt(u.get("treeOff")) or u["side"] != side or jt(u.get("isSq")) or u["fac"] != "chorus" or jt(u.get("pyre")) or u["hp"] >= u["maxHp"]: continue
		var share = TB.FEED_KILL if (killer != null and is_same(u, killer)) else (TB.FEED_NEAR if hdist(u, t) <= TB.FEED_R else 0.0)
		if not jt(share): continue
		chorusRegrow(u, JSM.jsround(u["maxHp"] * share), "Feeds")
func chorusRegrow(u, amt, label, stat := "feed") -> float:
	if u == null or jt(u.get("dead")) or u["hp"] <= 0 or jt(u.get("pyre")) or jt(u.get("burning")) or amt <= 0: return 0.0   # issue 4552: a burning boss (escortsBreak) no longer repairs, whatever the source
	amt = treeMend(u, amt)
	if u.get("fedR") != B["round"]:
		u["fedR"] = B["round"]; u["fed"] = 0
	var room = max(0, treeMend(u, JSM.jsround(u["maxHp"] * TB.FEED_CAP)) - u["fed"]); var h = min(room, min(u["maxHp"] - u["hp"], amt))
	if h <= 0: return 0.0
	u["hp"] = u["hp"] + h; u["fed"] = u["fed"] + h; fstat("chorus", stat, h)
	_emit_heal(u, float(h), str(stat))
	var flbl = label if jt(label) else "Feeds"
	flt(u, flbl + " +" + ns(h), "#d6d24a", -26)
	if u["side"] == "enemy": logShow(String(u["name"]) + " (" + flbl + ": +" + ns(h) + " hull).", pp(u))
	return h
func chorusBiteEst(u, t, hull) -> float:
	if u != null and t != null and u["fac"] == "chorus" and not jt(u.get("isSq")) and not jt(u.get("burning")) and hdist(u, t) <= 2: return JSM.jsround(hull * TB.CHORUS_BITE)
	return 0.0
func legionCan(t) -> bool:
	if B == null or B.get("legion") == null or jt(t.get("isSq")) or t.get("fac") != "eclipse" or jt(t.get("ripped")) or not jt(t.get("t")) or not jt(t["t"].get("reanimate")) or jt(t.get("reanimated")) or jt(t.get("pyre")) or jt(t.get("boss")) or jt(t.get("pflag")) or jt(t.get("flagship")) or jt(t.get("transport")): return false
	var L = B["legion"].get(t["side"])
	return L != null and (L["used"] < L["max"] or _cheaper_riser(t) != null)
func _hullCp(u) -> float: return float(u["t"]["cp"]) if jt(u["t"].get("cp")) else 1.0
func _waiting_risers(t) -> Array: return B["units"].filter(func(x): return x["side"] == t["side"] and jt(x.get("dead")) and x.get("riseAt") != null and not jt(x.get("fled")) and not is_same(x, t))
# Issue 4552 (Ryan's lock 4A): the rises go to the highest CP. The cheapest wreck still waiting that this ship would replace, else null.
# A tie keeps the first to fall: riseOrd counts equal wrecks in the order they fell, and only a second equal wreck carries it (saved battles hash every key).
func _cheaper_riser(t) -> Variant:
	var low = null
	for x in _waiting_risers(t):
		var d = _hullCp(x) - _hullCp(low if low != null else t)
		if d < 0 or (d == 0 and low != null and z0(x.get("riseOrd")) > z0(low.get("riseOrd"))): low = x
	return low
func legionRiseHex(u):
	var occ = occMap()
	var ok = func(h): return footFits(u, h.q, h.r, u["facing"], occ) if _fp2(u) else (onBoard(h.q, h.r) and not blocks(terr(h.q, h.r)) and not occ.has(hkey(h.q, h.r)))   # R497: a two-hex wreck needs room for both hexes
	if ok.call({"q": u["q"], "r": u["r"]}): return {"q": u["q"], "r": u["r"]}
	var best = null; var bd = 9
	for h in boardHexes():
		var d = hdist(h, u)
		if d <= 2 and d < bd and ok.call(h):
			bd = d; best = h
	return best
func legionRise(u, quiet = false) -> bool:
	u.erase("riseOrd")
	var h = legionRiseHex(u)
	if h == null:
		u["riseAt"] = null
		if not quiet: logm(String(u["name"]) + " cannot find room to reassemble and stays dark.", "x")
		return false
	u["q"] = h.q; u["r"] = h.r; u["dead"] = false; u["riseAt"] = null; u["hp"] = max(1, JSM.jsround(u["maxHp"] * TB.LEGION_HP)); u["st"] = {"fire": 0, "shieldOff": 0, "engine": 0}; u["shredded"] = 0; u.erase("splashKill")
	CombatRecords.ship_returned(B, RUN, u)
	if jt(u.get("sec")):
		for k in u["sec"].keys():
			_mend_section(u, k, max(1, JSM.jsround(u["sec"][k]["max"] * TB.LEGION_HP)))
	u["risen"] = B["round"]; fstat("eclipse", "revive")
	emit({"t": "risen", "unit": u["id"], "q": int(u["q"]), "r": int(u["r"])})
	emit_structured({"t": "death_save", "unit": u["id"], "kind": "reanimate", "hp": u["hp"]})
	if not quiet:
		logm(String(u["name"]) + " reassembles from its wreck with " + ns(u["hp"]) + " hull. It cannot fire this round.", pp(u)); flt(u, "Reassembled", eclCol(u), -30)
	return true
func legionTurn(side) -> Array:
	if B == null or jt(B.get("over")): return []
	var out = []; var stuck := false
	for u in B["units"].duplicate():
		if jt(u.get("dead")) and u["side"] == side and u.get("riseAt") != null and B["round"] >= u["riseAt"] and not jt(u.get("fled")):
			if legionRise(u): out.append(u)
			else: stuck = true
	if stuck: checkEnd()   # issue 1479: a wreck with no room stays dark, so the fight it kept open can end now
	return out
func torpSalvo(w, u) -> bool: return w != null and w.get("k") == "torp" and not (u != null and jt(u.get("isSq")))   # R364: torpedoes fire now
func torpGhost(u, sure) -> Dictionary:
	var gh = u.duplicate(false); gh["sureUsed"] = sure; gh["ghost"] = true; return gh
static func hunter_entry(table: Dictionary, key, fac) -> Variant:
	var entry = table.get(key)
	return entry.get("v", {}).get(fac, entry) if entry != null else null
# Issue 1182: a save from an older build can hold a trait or weakness key the table no longer has; show the raw key, never crash.
static func hunter_entry_name(table: Dictionary, key, fac) -> String:
	var entry = hunter_entry(table, key, fac)
	return str(entry.get("n", key)) if entry is Dictionary else str(key)

func hunterWeak(k) -> bool: return B != null and B.get("hunter") != null and B["hunter"].get("weak") != null and B["hunter"]["weak"].has(k)
func hunterRaiders(N: Dictionary) -> int:
	var behavior = TB.HUNTER_FAC.get(N.get("fac"), {}).get("beh", {})
	return (int(z0(N.get("riches"))) if behavior.get("strike") == "raid" else 0) + int(jt(N.get("adapt")) and N.adapt.has("riches"))

func applyHunter(N) -> void: # battle.js applyHunter (R42 and R49: traits, faction behaviour, duel fleet, honed, riches, artillery line, memory lines)
	B["hunter"] = N; var es = []
	for u in B["units"]:
		if u["side"] == "enemy" and not jt(u.get("isSq")) and not jt(u.get("transport")): es.append(u)
	if es.size() == 0: return
	var NF = TB.HUNTER_FAC.get(N.get("fac")) if TB.HUNTER_FAC.get(N.get("fac")) != null else {"beh": {}}
	var beh = NF["beh"] if jt(NF.get("beh")) else {}
	var tr = N["traits"] if N.get("traits") != null else []
	var ad = N["adapt"] if N.get("adapt") != null else []
	var srt = es.duplicate(); JSM.ssort(srt, func(a, b): return _byCpHp(a, b)); var fl = srt[0]
	for u in es:   # issue 1480: in a boss fight he flies the flagship he came in on
		if jt(u.get("hunterJoin")): fl = u; break
	var boss_join: bool = B.get("cfg", {}).get("kind") == "boss" and jt(fl.get("hunterJoin"))
	var scope: Array = [fl] if boss_join else es
	fl["hunterFlag"] = true; fl["elite"] = true; fl["name"] = String(N["title"]) + " " + String(N["name"]); fl["dmg"] = fl["dmg"] * (1.0 + 0.1 * z0(N.get("scars")))
	if not boss_join and beh.get("strike") == "duel" and es.size() > 4: # R42 duelist (Ithar): at most four hulls
		var rest = []
		for u in es:
			if not is_same(u, fl): rest.append(u)
		JSM.ssort(rest, func(a, b): return (float(b["t"]["cp"]) if jt(b["t"].get("cp")) else 1.0) - (float(a["t"]["cp"]) if jt(a["t"].get("cp")) else 1.0))
		var keep = [fl] + rest.slice(0, 3)
		var nu = []
		for u in B["units"]:
			var par = null
			if jt(u.get("parent")):
				for x in B["units"]:
					if x["id"] == u["parent"]: par = x; break
			if u["side"] != "enemy" or jt(u.get("isSq")) or jt(u.get("transport")) or JSM.has_same(keep, u) or (par != null and JSM.has_same(keep, par)): nu.append(u)
		B["units"] = nu
		var es2 = []
		for u in es:
			if JSM.has_same(keep, u): es2.append(u)
		es = es2
		scope = es
	if not boss_join and beh.get("strike") == "duel":
		for u in es:
			if not jt(u.get("elite")):
				u["elite"] = true; u["aim"] = u["aim"] + 6; u["crit"] = u["crit"] + 5
	if not boss_join and beh.get("strike") == "duel" and jt(N.get("honed")): # R49: an Ithar who fled comes back honed
		var h = min(3, N["honed"])
		for u in es:
			u["aim"] = u["aim"] + 3 * h
			if u["shMax"] > 0:
				u["shMax"] = JSM.jsround(u["shMax"] * (1.0 + 0.1 * h)); u["shp"] = u["shMax"]; syncShields(u)
	if not boss_join:
		for _i in hunterRaiders(N):
			var hx = edgeHex("enemy")
			if hx == null: break
			var sct = B["sector"] if jt(B.get("sector")) else 1
			var x = makeUnit("enemy", cheapHull(fl["fac"]), {"scale": 1.0 + 0.12 * (sct - 1), "dmg": 1.0 + 0.08 * (sct - 1), "fac": fl["fac"]})
			x["q"] = hx.q; x["r"] = hx.r; x["facing"] = 3; B["units"].append(x); es.append(x)
		if fl["fac"] == "meridian":
			for u in es: u["anchor"] = false
			fl["anchor"] = true
		if jt(beh.get("line")): # R42 Hegemony artillery line
			for u in es:
				if is_same(u, fl): continue
				for w in u["weapons"]:
					if w["k"] != "flak" and w["k"] != "sq": w["opt"] = w["opt"] + 1
	var fed: float = min(0.32, 0.04 * z0(N.get("fed")))
	for u in scope:
		u["hunter"] = true
		if hunterWeak("slow"): u["speed"] = max(1, u["speed"] - 1)
		for a in ad:
			if a == "shields" and u["shMax"] > 0:
				u["shMax"] = JSM.jsround(u["shMax"] * 1.2); u["shp"] = u["shMax"]; syncShields(u)
			if a == "armor": u["armor"] = min(0.6, u["armor"] + 0.1)
			if a == "evasion": u["ev"] = u["ev"] + 8
			if a == "aim": u["aim"] = u["aim"] + 8
			if a == "veil": u["ev"] = u["ev"] + 6
			if a == "hunger": u["hullRegen"] = u["hullRegen"] + 3
			if a == "zeal": u["dmg"] = u["dmg"] + 0.08
		if tr.has("gunnery"): u["aim"] = u["aim"] + 6
		if tr.has("armored"): u["armor"] = min(0.6, u["armor"] + 0.08)
		if tr.has("swift"): u["speed"] = u["speed"] + 1
		if tr.has("deadeye"): u["crit"] = u["crit"] + 10
		if tr.has("veil"): u["ev"] = u["ev"] + 8
		if tr.has("regrowth"): u["hullRegen"] = u["hullRegen"] + 4
		if tr.has("veterans") or fed > 0:
			var k: float = 1.0 + (0.12 if tr.has("veterans") else 0.0) + fed
			u["maxHp"] = JSM.jsround(u["maxHp"] * k); u["hp"] = JSM.jsround(u["hp"] * k)
			if jt(u.get("sec")):
				for sk in u["sec"].keys():
					u["sec"][sk]["max"] = JSM.jsround(u["sec"][sk]["max"] * k); u["sec"][sk]["hp"] = JSM.jsround(u["sec"][sk]["hp"] * k)
		if tr.has("shielded") and u["shMax"] > 0:
			u["shMax"] = JSM.jsround(u["shMax"] * 1.2); u["shp"] = u["shMax"]; syncShields(u)
		if tr.has("artillery"):
			for w in u["weapons"]:
				if w["k"] != "flak" and w["k"] != "sq":
					w["r"] = w["r"] + 1; w["opt"] = w["opt"] + 1
		if tr.has("rockets"):
			for w in u["weapons"]:
				if w["k"] == "torp": w["cd"] = max(1, (w["cd"] if jt(w.get("cd")) else 2) - 1)
		if tr.has("brood") and u.get("ab") == "launch":
			u["hangar"] = z0(u.get("hangar")) + 1; u["spare"] = z0(u.get("spare")) + 1
	if not boss_join and tr.has("undying") and jt(B.get("legion")): B["legion"]["enemy"]["max"] = B["legion"]["enemy"]["max"] + 1
	if not boss_join and ad.has("legion") and jt(B.get("legion")): B["legion"]["enemy"]["max"] = B["legion"]["enemy"]["max"] + 1
	if not boss_join and ad.has("formation"):
		var sr = B["syncR"].duplicate() if B.get("syncR") is Dictionary else {}
		sr["enemy"] = TB.SYNC_R + 1; B["syncR"] = sr
	if ad.has("pd"):
		var pd = "spores" if fl["fac"] == "chorus" else "flak"; var nf = []
		for u in scope:
			if not _has_flak(u): nf.append(u)
		for u in nf.slice(0, 2):
			var w = nameWeapons(u["fac"], [mkWeapon(pd, "T", u["fx"] if jt(u.get("fx")) else {})])[0]; w["fired"] = false; w["cdLeft"] = 0; w["off"] = 0; u["weapons"].append(w)
	if not boss_join:
		B["hunterFlee"] = beh["flee"] if jt(beh.get("flee")) else null; B["hunterAi"] = beh["ai"] if jt(beh.get("ai")) else null; B["hunterLine"] = jt(beh.get("line"))
		B["hunterNoRout"] = jt(beh.get("noFlee")) or jt(beh.get("revive")); B["hunterChallenge"] = beh.get("strike") == "challenge"
		B["hunterPersona"] = TB.HUNTER_PERSONA.get(N.get("persona")) if N.get("persona") != null else null
	if B.get("cp0") != null: B["cp0"]["enemy"] = sideCP("enemy")
	var an = []
	for a in ad: an.append(hunterAdaptName(a, N.get("fac")).to_lower())
	if ad.size() > 0: emit({"t": "adaptation", "source": "hunter"})
	var pron = "It" if N.get("g") == "n" else ("She" if N.get("g") == "f" else "He")
	var join_line: String = " joins the flagship line: your Hunter." if boss_join else " commands this fleet: your Hunter."
	logm(String(fl["name"]) + join_line + ((" " + pron + " has adapted: " + ", ".join(an) + ".") if ad.size() > 0 else ""), "e", "intro")
	var L = TB.HUNTER_LINES
	var bw = null
	if jt(N.get("last_beat")): bw = TB.HUNTER_BEAT_WORD.get(N["last_beat"]) if jt(TB.HUNTER_BEAT_WORD.get(N["last_beat"])) else N["last_beat"]
	var cnt = TB.HUNTER_BEAT_COUNTER.get(N["last_beat"]) if N.get("last_beat") != null else null
	var line = null
	if N.get("line") is String: line = N["line"]   # #121: the campaign's own HUNTER_VOICE line (cfg.hunter.line) when it sends one
	elif jt(N.get("gloat")) and jt(L.get("gloat")): line = L["gloat"].get(N["gloat"])
	elif jt(N.get("met")) and jt(bw):
		var tpl = L["again"] if ad.has(cnt) else (L["remember"] if jt(L.get("remember")) else L["again"])
		var ts = String(tpl); var bi = ts.find("{beat}")   # JS replace: the first occurrence only
		line = (ts.substr(0, bi) + String(bw) + ts.substr(bi + 6)) if bi >= 0 else ts
	else: line = L["meet"].get(N.get("persona")) if (N.get("persona") != null and jt(L["meet"].get(N["persona"]))) else ""
	if jt(line): logm(String(fl["name"]) + ": \"" + String(line) + "\"", "e", "hail")
	if not boss_join:
		if jt(B.get("hunterChallenge")): hunterSig("challenge")
		if beh.get("strike") == "duel": hunterSig("duel")
		if jt(beh.get("line")): hunterSig("line")
		if jt(B.get("hunterChallenge")):
			var d = hunterDuelTarget()
			if d != null: logm(String(fl["name"]) + " challenges " + ("your flagship" if jt(d.get("pflag")) else String(d["name"])) + " to single combat and comes for it: the two ships deal 20% more damage to each other.", "e")
# campaign_run.js hunterAdaptName: the counter's name in the Hunter's own faction words (the browser loads it beside battle.js)
func hunterAdaptName(a, fac) -> String:
	var T = TB.HUNTER_ADAPT_FAC.get(fac) if (fac != null and TB.HUNTER_ADAPT_FAC.get(fac) != null) else {}
	if T.get("special") != null and js_eq(T["special"].get("id"), a): return String(T["special"]["n"])
	if a is String and a != "special" and jt(T.get(a)): return String(T[a])
	if a is String and TB.HUNTER_ADAPT.get(a) != null and jt(TB.HUNTER_ADAPT[a].get("n")): return String(TB.HUNTER_ADAPT[a]["n"])
	return tv(a)
# R49 Voidsworn challenge: his flagship seeks your flagship, or your strongest ship once it is gone
func hunterDuelTarget() -> Variant:
	if B == null or not jt(B.get("hunterChallenge")): return null
	var d = null
	if B.get("hunterDuel") != null:
		for u in B["units"]:
			if u["id"] == B["hunterDuel"] and not jt(u.get("dead")) and u["side"] == "player": d = u; break
	if d == null:
		for u in B["units"]:
			if jt(u.get("pflag")) and not jt(u.get("dead")) and u["side"] == "player": d = u; break
		if d == null:
			var c = []
			for u in B["units"]:
				if u["side"] == "player" and not jt(u.get("dead")) and not jt(u.get("isSq")) and not jt(u.get("reinf")): c.append(u)
			JSM.ssort(c, func(a, b):
				var dd = _byCpHp(a, b)
				return dd if dd != 0.0 else (-1 if String(a["id"]) < String(b["id"]) else 1))
			if c.size() > 0: d = c[0]
		if d != null:
			var first = B.get("hunterDuel") == null; B["hunterDuel"] = d["id"]
			if not first:
				var f = null
				for u in B["units"]:
					if jt(u.get("hunterFlag")) and not jt(u.get("dead")): f = u; break
				if f != null: logm(String(f["name"]) + " turns to " + String(d["name"]) + ": the duel goes on.", "e")
	return d
# R42: a Corsair or Ithar Hunter withdraws from a lost fight (checked at each enemy turn start)
func hunterFleeCheck() -> void:
	if B == null or B.get("hunter") == null or not jt(B.get("hunterFlee")) or jt(B.get("hunterFled")) or jt(B.get("over")): return
	var f = null
	for u in B["units"]:
		if jt(u.get("hunterFlag")) and not jt(u.get("dead")) and u["side"] == "enemy": f = u; break
	if f == null: return
	var Rf = B["hunterFlee"]
	var low = f["hp"] <= f["maxHp"] * z0(Rf.get("hull")) and (not jt(Rf.get("shields")) or not (f["shMax"] > 0) or float(z0(f.get("shp"))) <= 0.5)
	if not low: return
	B["hunterFled"] = true; hunterSig("flee_battle")
	for e in alive("enemy"):
		if jt(e.get("isSq")) or jt(e.get("transport")): continue
		e["dead"] = true; e["fled"] = true; emit({"t": "fled", "unit": e["id"]})
	logm(String(f["name"]) + " breaks off and jumps clear with the surviving hulls. Expect another encounter.", "s"); checkEnd()
# R42 personality and faction weights for his ships in the AI's move scoring
func hunterProf(u, prof) -> Dictionary:
	var P = B.get("hunterPersona") if B != null else null; var F = B.get("hunterAi") if B != null else null
	if u == null or not jt(u.get("hunter")) or ((P == null or not jt(P.get("ai"))) and not jt(F)): return prof
	var a = P["ai"] if (P != null and jt(P.get("ai"))) else {}; var o = prof.duplicate()
	if jt(a.get("tw")): o["tw"] = prof["tw"] * a["tw"]
	if a.get("range") != null: o["range"] = a["range"]
	if jt(a.get("flagFront")) and jt(u.get("hunterFlag")): o["tw"] = prof["tw"] * 0.6
	if jt(a.get("rear")): o["rear"] = a["rear"]
	if jt(F):
		if F.get("range") != null: o["range"] = max(z0(o.get("range")), F["range"])
		if jt(F.get("charge")) and jt(u.get("hunterFlag")): o["tw"] = o["tw"] * 0.7
	return o
func hunterTargetBonus(u, t) -> float:
	var P = B.get("hunterPersona") if B != null else null; var F = B.get("hunterAi") if B != null else null
	if u == null or not jt(u.get("hunter")) or t == null: return 0.0
	var a = P["ai"] if (P != null and jt(P.get("ai"))) else {}; var v = 0.0
	if jt(a.get("focusWeak")) or (jt(F) and jt(F.get("focusWeak"))): v += 20.0 * (1.0 - float(t["hp"]) / t["maxHp"])
	if jt(a.get("focusFlag")) and jt(t.get("pflag")): v += 25.0
	if jt(a.get("rear")) and not jt(t.get("isSq")):
		var qd = shieldQuad(t, u); v += (10.0 if qd == 2 else (4.0 if qd == 1 or qd == 3 else 0.0)) * a["rear"]
	if jt(F) and jt(F.get("hunt")) and jt(u.get("hunterFlag")) and is_same(t, hunterDuelTarget()): v += 30.0
	return v
# R42 signatures: his faction behaviour firing (the campaign records them from the event)
func hunterSig(kind: String) -> void:
	if B == null or B.get("hunter") == null: return
	if B.get("hunterSigs") == null: B["hunterSigs"] = []
	B["hunterSigs"].append({"kind": kind, "r": B["round"]})
	emit({"t": "hunter_signature", "kind": kind})
# R42 weaknesses found by triggering them: logged once, known for the rest of the run (no random draws)
func hunterTrip(k: String) -> void:
	if B == null or B.get("hunter") == null or not hunterWeak(k): return
	if B.get("hunterFound") == null: B["hunterFound"] = []
	var rev = B["hunter"].get("revealed") if B["hunter"].get("revealed") != null else []
	if B["hunterFound"].has(k): return
	# Only a known weakness can pay. Slow triggers automatically as rounds pass.
	if rev.has(k):
		if k != "slow" and not B.has("hunterExploited"): B["hunterExploited"] = k
		return
	B["hunterFound"].append(k)
	if B["hunter"].get("revealed") == null: B["hunter"]["revealed"] = []
	B["hunter"]["revealed"].append(k)
	var entry = hunter_entry(TB.HUNTER_WEAK, k, B["hunter"].get("fac"))
	logm(("Weakness found: " + str(entry["n"]) + ". " + str(entry["d"])) if entry is Dictionary else ("Weakness found: " + str(k) + "."), "s")
func hunterBreak() -> void:
	if B == null or B.get("hunter") == null or jt(B.get("hunterBroken")) or not hunterWeak("anchor"): return
	var f = null
	for u in B["units"]:
		if jt(u.get("hunterFlag")) and not jt(u.get("boss")) and not jt(u.get("dead")) and u["side"] == "enemy": f = u; break
	if f == null or f["hp"] > f["maxHp"] * 0.6: return
	B["hunterBroken"] = true; hunterTrip("anchor"); var esc = []
	for u in alive("enemy"):
		if not is_same(u, f) and not jt(u.get("isSq")) and not jt(u.get("transport")) and not jt(u.get("boss")): esc.append(u)   # issue 4296: a boss never flees with the escorts
	for e in esc:
		e["dead"] = true; e["fled"] = true; emit({"t": "fled", "unit": e["id"]})
	fleeRisers(f)
	logm(String(f["name"]) + "'s flagship is burning. " + ("The escorts lose formation and break off." if esc.size() > 0 else ""), "s")
	if esc.size() > 0: checkEnd()
func ionVs(att, w, t) -> float: return ionOf(att, w) * (1.5 if (t != null and jt(t.get("hunter")) and hunterWeak("ion") and (jt(w.get("ion")) or w.get("k") == "lance")) else 1.0)
func applyVerb(id) -> void:
	var P = []
	for u in B["units"]:
		if u["side"] == "player" and not jt(u.get("isSq")): P.append(u)
	B["verb"] = id
	if id == "vigil":
		for u in P:
			var fx = u["fx"].duplicate(); fx["lineGuard"] = z0(u["fx"].get("lineGuard")) + 0.15; u["fx"] = fx
	if id == "drill":
		var srD = (B["syncR"].duplicate() if B.get("syncR") is Dictionary else {}); srD["player"] = max(syncR("player"), TB.SYNC_R + 1); B["syncR"] = srD   # issue 1560: merged, so a wider tree radius (Kassar) is kept
		var sdD = (B["syncDmg"].duplicate() if B.get("syncDmg") is Dictionary else {}); sdD["player"] = max(syncDmg("player"), 0.2); B["syncDmg"] = sdD
	if id == "attune":
		for u in P:
			if u["shMax"] > 0:
				u["shMax"] = JSM.jsround(u["shMax"] * 1.25); u["shp"] = u["shMax"]; syncShields(u)
	if id == "waken" and B.get("legion") != null: B["legion"]["player"]["max"] = B["legion"]["player"]["max"] + 1
	for V in TB.FAC_VERBS.values():
		if V["id"] == id:
			var d = String(V["d"])
			if d.begins_with("Next battle, "): d = d.substr(13)
			logm(String(V["n"]) + ": " + d, "p"); break
func wingStance(sv) -> String:
	var p = sv
	if sv != null and jt(sv.get("isSq")):
		p = null
		for x in B["units"]:
			if x["id"] == sv.get("parent") and x["side"] == sv["side"]: p = x; break   # issue 1560: a captured carrier no longer leads its old side's wings
	return String(p["stance"]) if (p != null and jt(p.get("stance"))) else "strike"
func canStance(u) -> bool: return B != null and u != null and not jt(u.get("dead")) and not jt(u.get("isSq")) and (u.get("ab") == "launch" or jt(g(u.get("fx"), "hive"))) and u.get("stanceRound") != B["round"]
func setStance(u, st) -> bool:
	if not TB.WING_STANCES.has(st) or not canStance(u) or u.get("stance") == st: return false
	u["stance"] = st; u["stanceRound"] = B["round"]
	emit({"t": "stance", "unit": u["id"], "stance": st})
	logm(String(u["name"]) + "'s wings: " + String(TB.WING_STANCES[st]["n"]) + ".", pp(u)); return true
func aiStance(u) -> void:
	if not canStance(u): return
	var foe = "enemy" if u["side"] == "player" else "player"; var mineSq = 0; var foeSq = 0
	for x in alive(u["side"]):
		if jt(x.get("isSq")): mineSq += 1
	for x in alive(foe):
		if jt(x.get("isSq")): foeSq += 1
	var torps := false
	var ships := caps(u["side"])
	for x in caps(foe):
		for wx in readyList(x):
			if wx["k"] == "torp" and _mind(x, ships) <= wx["r"] + max(1, x["speed"] - z0(g(x.get("st"), "engine"))):
				torps = true
				break
		if torps: break
	var weak = false
	for x in alive(foe):
		if not jt(x.get("isSq")) and x["hp"] < x["maxHp"] * 0.5: weak = true
	var st = "screen" if (torps or foeSq > mineSq + 1) else ("hunt" if weak else "strike")
	if st != (String(u["stance"]) if jt(u.get("stance")) else "strike"): setStance(u, st)
func wingPerks(p) -> Array:
	var pk = g(g(g(p, "ship"), "wingVet"), "perks")
	return pk if pk != null else []
func oathEscorted(t) -> bool:
	if t["side"] != "player" or jt(t.get("isSq")): return false
	for x in caps("player"):
		if (x.get("ab") == "launch" or jt(g(x.get("fx"), "hive"))) and hdist(x, t) <= 2: return true
	return false
func oathStopTorps(t, shots: Array, res) -> void:
	var screen = t.get("oathScreen")
	var stopped = screen["stopped"] if screen != null and screen["round"] == B["round"] else 0
	var allowance = 2 if capM3("oathWings") else 1
	for i in range(shots.size()):
		if stopped >= allowance: break
		if not shots[i]: continue
		shots[i] = false
		res["pd"] = z0(res.get("pd")) + 1
		if events_on: res.get_or_add("pd_by_shot", {})[i] = ""   # a screen, not ship flak
		stopped += 1
		t["oathScreen"] = {"round": B["round"], "stopped": stopped}
		treeFx(t, "oathWings", "the wall takes the salvo")
		if stopped == 2: m3Fx(t, "oathWings", "the wall takes a second torpedo")
func screenTorps(t, shots: Array, res, mult = null) -> void:
	var im = 1.0 if mult == null else float(mult)
	var shot = 0
	for sv in alive(t["side"]):
		if not jt(sv.get("isSq")) or wingStance(sv) != "screen" or hdist(sv, t) > TB.WING_SCREEN_R: continue
		var p = null
		for x in B["units"]:
			if x["id"] == sv.get("parent"): p = x; break
		var ch = (TB.WING_SCREEN_TORP + (0.2 if wingPerks(p).has("pickets") else 0.0)) * im
		for i in range(shots.size()):
			if shots[i]:
				if rnd() < ch:
					shots[i] = false; shot += 1
					if events_on: res.get_or_add("pd_by_shot", {})[i] = ""
				break
	if shot != 0:
		res["pd"] = z0(res.get("pd")) + shot; flt(t, ns(shot) + " torpedo" + ("es" if shot > 1 else "") + " shot down by wings", "#bfe3ff", 30)
func braceCover(u) -> Array:
	var wall = jt(g(u.get("fx"), "wallBrace"))
	if u["fac"] != "sunward" and not wall: return []
	var near = []
	for x in B["units"]:
		if not jt(x.get("dead")) and not jt(x.get("treeOff")) and not is_same(x, u) and x["side"] == u["side"] and not jt(x.get("isSq")) and hdist(x, u) == 1 and (wall or x["facing"] == u["facing"]): near.append(x)
	if not wall:
		JSM.ssort(near, func(a, b): return float(a["hp"]) / a["maxHp"] - float(b["hp"]) / b["maxHp"])
		near = near.slice(0, 1)
	for x in near:
		x["coverBy"] = u["id"]; flt(x, "Covered", "#7fd6c8", -24)
	return near
func braceMul(t) -> float:
	var rb = t.get("relayBy")
	return _braceMul0(t) * ((1.0 - float(rb["v"])) if rb is Dictionary else 1.0)   # issue 1653 Brace Shield Relay
func _braceMul0(t) -> float:
	if jt(t.get("braced")): return max(0.15, 1.0 - 0.4 - z0(g(t.get("fx"), "bracePlus")) - z0(g(t.get("fx"), "wallPlus")))
	if jt(t.get("coverBy")) and B != null:
		for c in B["units"]:
			if c["id"] == t["coverBy"]:
				if not jt(c.get("dead")) and jt(c.get("braced")): return max(0.15, 1.0 - 0.4 - z0(g(c.get("fx"), "bracePlus")) - z0(g(c.get("fx"), "wallPlus")))
				break
	return 1.0
func aiHurtW(u, prof) -> float:
	var f = float(u["hp"]) / max(1, u["maxHp"])
	if f < 0.3: u["aiHurt"] = true
	elif f > 0.45: u["aiHurt"] = false
	var k = 1.0 if jt(u.get("aiHurt")) else clamp_((0.6 - f) / 0.3, 0.0, 1.0); var x = k * k * (3.0 - 2.0 * k)
	return 0.32 + (0.6 * prof["hurt"] - 0.32) * x
func fadeMove(u) -> bool: return fadeTo(u, fadeRoute(u))
func fadeTo(u, route) -> bool:
	if route == null: return false
	moveUnit(u, route); fstat(u["fac"], "fade"); return true
func fadeRoute(u) -> Variant:   # the way to safer ground after firing, or null when it stays
	if u == null or not canFade(u) or jt(u.get("dead")) or jt(u.get("isSq")) or not jt(u.get("postFire")) or postFireMp(u) < 1: return null
	var foes = alive("enemy" if u["side"] == "player" else "player")
	if foes.size() == 0: return null
	var here = evalThreat(u, foes, true)
	if here < 1.0: return null
	var best = null; var bv = here
	eval_begin()
	var reach := computeReach(u, true, true)
	for st in _blast_safe_states(u, reach.states):
		if st.q == u["q"] and st.r == u["r"]: continue
		var v = stateView(u, st); var th = evalThreat(v, foes, true)
		if th < bv:
			bv = th; best = st
	eval_end()
	if best == null or bv > here * 0.95: return null
	return resolveReachRoute(reach, best)
func rocketDefense(w, t, shots: Array, res, mult = null) -> void:
	if not jt(w.get("rockets")) or jt(t.get("isSq")): return
	var im = 1.0 if mult == null else float(mult)
	var shot = 0
	for d in alive(t["side"]):
		if jt(d.get("isSq")) or d["intercepts"] <= 0: continue
		if d.get("m3PdOff") != null and B != null and d["m3PdOff"] == B["round"]: continue   # issue 1650 Suppressed Escort Fire
		var fw: Variant = null
		for x in d["weapons"]:
			if x["k"] == "flak" and not (z0(x.get("off")) > 0): fw = x; break
		if fw == null or hdist(d, t) > fw["r"]: continue
		var i = 0
		while i < shots.size() and d["intercepts"] > 0:
			if shots[i] and rnd() < PD_INTERCEPT_CHANCE * im:
				shots[i] = false; d["intercepts"] = d["intercepts"] - 1; shot += 1
				if events_on: res.get_or_add("pd_by_shot", {})[i] = d["id"]   # presentation only: the actual escort that fired
			i += 1
	if shot != 0:
		res["pd"] = shot; flt(t, ns(shot) + " rocket" + ("s" if shot > 1 else "") + " shot down", "#bfe3ff", 30)
func torpSalvoOf(u, w, t, opts, keep) -> Dictionary:   # R364: the damage multipliers and tree bonuses of one torpedo shot, as it leaves the tube
	var S = {"side": u["side"], "by": u["id"], "fac": u["fac"], "w": w.duplicate(), "tid": t["id"], "called": opts["called"] if (jt(opts.get("called")) and not jt(t.get("isSq"))) else null}
	fstat(u["fac"], "shots")
	if syncOn(u, t): fstat(u["fac"], "syncShots")
	if u["side"] == "player" and not jt(u.get("isSq")) and jt(w.get("rockets")) and treeSkill("fullThrottle") != null and cmdActive("player", "surge") and z0(u.get("hexMoved")) >= 4:
		treeFx(u, "fullThrottle", "rockets at full throttle")
	S["base"] = dmgMult(u, w, t, false) * TB.TORP_WARHEAD; S["rearAdd"] = dmgMult(u, w, t, true) * TB.TORP_WARHEAD - S["base"]
	# Keep the launch-time damage, but only the first rear hit in the salvo gets the one-hit bonus.
	if teethThroatReady(u, true) and treeSkill("teethThroat") != null:
		S["rearAddSpent"] = dmgMult(u, w, t, true, false) * TB.TORP_WARHEAD - S["base"]
	if opts != null and jt(opts.get("half")):
		S["base"] *= 0.5; S["rearAdd"] *= 0.5
		if S.has("rearAddSpent"): S["rearAddSpent"] *= 0.5
	S["ghost"] = torpGhost(u, keep[2])
	var pn = treeSkill("preyName")
	if pn != null and u["side"] == "player" and B.get("treePrey") != null and B["treePrey"]["r"] == B["round"] and B["treePrey"]["id"] == t["id"]:
		var b = treeAddVal(u, "torpPct", pn["n"]); S["base"] = S["base"] * (1.0 + b); S["rearAdd"] = S["rearAdd"] * (1.0 + b); treeFx(u, "preyName", "the named prey pays")   # Malek T1a
		if S.has("rearAddSpent"): S["rearAddSpent"] *= 1.0 + b
	if u["side"] == "player" and cmdActive(u["side"], "hunt") and treeSkill("darkTorps") != null: S["dark"] = 1; treeFx(u, "darkTorps", "the torpedoes come in unseen")   # Sable T1b
	var ts2 = treeSkill("twoSalvos")
	if ts2 != null and u["side"] == "player" and jt(u.get("treeTorpCarry")):
		var carry := 1.0 + float(u["treeTorpCarry"])
		S["base"] *= carry; S["rearAdd"] *= carry
		if S.has("rearAddSpent"): S["rearAddSpent"] *= carry
		u["treeTorpCarry"] = 0; treeFx(u, "twoSalvos", "the first torpedo keeps the salvo bonus")   # Malek T3b
	return S
# R364 torpedo impact, in the same shot: roll, point defence and wings, the flight, then the hits land. A torpedo that reaches the target and misses bursts with Spread Pattern; one shot down does not.
# issue 1560: a torpedo lands as a copy of its ship, so the one-shot tree flags landVolley spends or grants on the copy go back to the real ship
# (Sable capstone 1 and T2a, Razormaw T1b and T3a, Nadir T2a); movement is added as the change, since the real ship may have moved since the launch
const TORP_GHOST_KEYS = ["treeHuntRearNext", "treeFreeTurn", "treeTeethUsed", "treeIterFire", "treeFrenzyMove", "mp", "postMp"]
func torpGhostBack(gh, g0: Array, real) -> void:
	if real == null or jt(real.get("dead")): return
	for i in range(TORP_GHOST_KEYS.size()):
		var k = TORP_GHOST_KEYS[i]; var a = gh.get(k); var b = g0[i]
		if typeof(a) == typeof(b) and a == b: continue
		if k == "mp" or k == "postMp": real[k] = z0(real.get(k)) + (z0(a) - z0(b))
		else: real[k] = a
func torpImpact(S, wi, wGun, live, keep, b0) -> bool:
	var w = S["w"]; var gh = S["ghost"]
	var real = null; var t = null
	for x in B["units"]:
		if x["id"] == S["by"] and real == null: real = x
		if x["id"] == S["tid"] and t == null: t = x
	if t == null or jt(t.get("dead")): return false
	var quad = shieldQuad(t, gh); var shBefore = float(z0(t.get("shp")))   # pool before the volley (R246)
	var res = {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
	var called = S.get("called")
	if called != null and not calledOk(t, called): called = null   # another gun may already have broken the section
	var hc = clamp_(hitChance(gh, w, t) + (10 if jt(S.get("first")) else 0) + (15 if (jt(t.get("hunter")) and hunterWeak("torp")) else 0) - (calledAim() if called != null else 0.0), HIT_FLOOR, HIT_CAP); var shots = []   # issue 2033: a called shot's aim cost
	for i in range(int(w["shots"])): shots.append(rnd() * 100.0 < hc)
	var im = 0.5 if jt(S.get("dark")) else 1.0   # Sable T1b: torpedoes fired in the dark are intercepted at half the usual chance
	if S["side"] == "player" and riderOn("malek"): riderFxOnce(t, "Point defense blind")   # issue 1651 Malek rider: no point defense or screening wings this round
	else: rocketDefense(w, t, shots, res, im); screenTorps(t, shots, res, im)
	if S["side"] == "enemy" and cmdActive("player", "scramble") and treeSkill("oathWings") != null and oathEscorted(t):
		oathStopTorps(t, shots, res)
	if S["side"] == "enemy" and t["side"] == "player" and capM3("falseHulls") and cmdActive("player", "surge") and m3S().get("fhTorp") != B["round"]:
		m3S()["fhTorp"] = B["round"]
		for si in range(shots.size()): shots[si] = false
		m3Fx(t, "falseHulls", "the torpedoes chase a false image")   # issue 1650 Mastery III
	else: foldMiss(t, shots)   # issue 1649: Fold skip. Issue 5051: the false image already took the attack, so the Fold is kept.
	var shooter = real if real != null else gh
	# issue 3111: every torpedo that reached the target missed, so Spread Pattern bursts on it and its neighbours below;
	# the volley reads "Near miss", not "Miss", since the burst still damages the target
	var burst: bool = not shots.has(true) and shots.size() - int(z0(res.get("pd"))) > 0 and jt(g(gh.get("fx"), "spread"))
	emit({"t": "fire", "unit": shooter["id"], "weapon": wi, "weapon_id": w["id"], "kind": w["k"], "arc": w["arc"], "name": w.get("n"), "target": t["id"], "shots": shots.duplicate(), "pd": z0(res.get("pd")), "pd_by_shot": res.get("pd_by_shot", {}), "quad": quad, "burst": burst, "hc": hc, "blocked": blockedFor(gh, w)}); hook("fire", shooter)
	B["prog"] = z0(B.get("prog")) + 1
	if not live.call():
		if is_same(B, b0) and real != null:
			wGun["fired"] = keep[0]; wGun["cdLeft"] = keep[1]; real["sureUsed"] = keep[2]; _restorePostFire(real, keep[3])
		return false
	if jt(t.get("dead")): return false
	syncMarkShot(shooter, t); fstat(S["fac"], "torpLaunch")
	var d0 = z0(gh.get("dealt")); var reached = shots.size() - int(z0(res.get("pd")))   # torpedoes that got past point defence and the wings
	var per = func(rear, first_rear): return S["base"] + ((S["rearAdd"] if first_rear else S.get("rearAddSpent", S["rearAdd"])) if rear else 0.0)
	var g0 = []
	for k in TORP_GHOST_KEYS: g0.append(gh.get(k))
	landVolley(gh, w, t, {"quad": quad, "shBefore": shBefore, "shots": shots, "called": called, "res": res, "torp": true, "per": per, "by": shooter, "burst": burst})
	if shooter != null and shooter.has("spillReady"): shooter.erase("spillReady")   # issue 1653: the surge is spent on this attack
	torpGhostBack(gh, g0, real)
	if not jt(res.get("hits")) and reached > 0 and jt(g(gh.get("fx"), "spread")) and not jt(t.get("dead")):
		var near = []
		for x in alive(t["side"]):
			if not jt(x.get("isSq")) and x["hp"] > 0 and hdist(x, t) <= 1: near.append(x)
		if near.size() > 0:
			logm(tv(w.get("n")) + " from " + String(gh["name"]) + " burst against " + String(t["name"]) + ", catching " + ns(near.size()) + " ship" + ("s" if near.size() > 1 else "") + ".", "p" if S["side"] == "player" else "e")
			var spread_targets := []; var br_kills := []; var held := _end_hold   # issue 5051: one burst, one blow
			for x in near:
				if jt(x.get("dead")) or x["hp"] <= 0: continue
				var qS = shieldQuad(x, gh); var shSp = float(z0(x.get("shp"))); var mS := events.size()
				var r = applyHit(gh, w, x, S["base"] * gh["fx"]["spread"], qS, _combat_source(shooter, w)); shieldDrained(x, shSp, qS, mS); boonFx(x, "e_spread", "−" + ns(r.hull), -20)
				var brk := _on_shield_break(gh, x, shSp, br_kills, _combat_source(shooter, w), qS)
				spread_targets.append({"unit": x["id"], "hull": r.hull, "shield": r.shield, "absorbed": r.hull <= 0 and r.shield > 0})
				if x["hp"] <= 0:
					_end_hold = true; x["killCause"] = "big"; killUnit(x, shooter, false, r.combat_event if brk.fatal.is_empty() else brk.fatal)   # Spread Pattern
					if jt(x.get("dead")): x["splashKill"] = true   # issue 2095: the wreck card credits only a hull this burst actually killed
			_settle_break(br_kills, shooter)
			if _end_hold != held:
				_end_hold = held; checkEnd()
			if not spread_targets.is_empty():
				emit_structured({"t": "aoe_blast", "kind": "e_spread", "origin": {"q": int(t["q"]), "r": int(t["r"])}, "faction": str(S["fac"]), "targets": spread_targets})
	if real != null and not jt(real.get("dead")) and not jt(res.get("hits")): treeSecondKnife(real, wi)   # Sable T2b: a torpedo that misses reloads one turn sooner than normal
	if jt(res.hits): fstat(S["fac"], "torpHit")
	if real != null: real["dealt"] = z0(real.get("dealt")) + z0(gh.get("dealt")) - d0
	if real != null and jt(res.hits): _wall_on_break(t, real, shBefore)
	return true
func turnStart(side) -> void: # one side's turn start: ticks and their deaths, then the player's tree round effects
	startSideTurn(side); flush_deferred()
	if side == "player" and B != null and not jt(B.get("over")): treeRoundFx(); flush_deferred()
func roundStartBoth() -> void: # alternating round start: player ticks, enemy ticks, then the tree round effects
	var b0 = B
	# Issue 4552 (R579): the ticks of both sides are one blow. If yours take your last ship, the loss waits for theirs, so a boss or a last enemy that falls with it is a win.
	_loss_due = false; _loss_waits = true
	startSideTurn("player")
	_loss_waits = false
	if not jt(B.get("over")):
		_end_hold = _loss_due
		startSideTurn("enemy")
		if _end_hold:
			_end_hold = false; checkEnd()
	flush_deferred()
	if not is_same(B, b0) or jt(B.get("over")): return
	treeRoundFx(); flush_deferred()
# ======================= combat math =======================
func sightBlocked(q, r) -> bool: return blocks(terr(q, r)) or (SOLID != null and SOLID.has(hkey(q, r)))
func los(a, b) -> bool:
	var aq := float(a["q"]); var ar := float(a["r"]); var bq := float(b["q"]); var br := float(b["r"])
	if _sight(aq, ar, bq, br): return true
	# R497: clear if any hex of one sees any hex of the other, tried in footOf's order
	var two_b := _fp2(b); var cq := bq; var cr := br
	if two_b:
		var d: Array = DIRS[posmod(int(z0(b.get("facing"))), 6)]
		cq += d[0]; cr += d[1]
		if _sight(aq, ar, cq, cr): return true
	if _fp2(a):
		var d: Array = DIRS[posmod(int(z0(a.get("facing"))), 6)]
		aq += d[0]; ar += d[1]
		if _sight(aq, ar, bq, br): return true
		if two_b and _sight(aq, ar, cq, cr): return true
	return false
func _los_raw(a, b) -> bool: return _sight_walk(float(a["q"]), float(a["r"]), float(b["q"]), float(b["r"]))
# One hex to one hex, kept for each way asked. Nothing here promises that a line rounds the same on the way back.
func _sight(aq: float, ar: float, bq: float, br: float) -> bool:
	if not _evc: return _sight_walk(aq, ar, bq, br)
	var x := int(aq) + 512; var y := int(ar) + 512; var z := int(bq) + 512; var w := int(br) + 512
	if (x | y | z | w) & ~1023 != 0: return _sight_walk(aq, ar, bq, br)   # _packs, for both ends
	var k := ((x * 1024 + y) << 20) | (z * 1024 + w)
	var c = _los.get(k)
	if c == null:
		c = _sight_walk(aq, ar, bq, br); _los[k] = c
	return c
# Every hex strictly between the two, rounded exactly as cubeRound does (JSM.jsround written out).
func _sight_walk(aq: float, ar: float, bq: float, br: float) -> bool:
	var distance := _hd(aq, ar, bq, br)
	var dq := bq - aq; var dr := br - ar
	var packed := _evc and _packs(aq, ar) and _packs(bq, br)   # then every hex between them packs too
	for i in range(1, int(distance)):
		var t := float(i) / distance
		var x := aq + dq * t + 1e-6; var z := ar + dr * t + 1e-6; var y := -x - z
		var rx := ceilf(x); var rz := ceilf(z); var ry := ceilf(y)
		if rx - 0.5 > x: rx -= 1.0
		if rz - 0.5 > z: rz -= 1.0
		if ry - 0.5 > y: ry -= 1.0
		var dx := absf(rx - x); var dy := absf(ry - y); var dz := absf(rz - z)
		if dx > dy and dx > dz: rx = -ry - rz
		elif dy <= dz: rz = -rx - ry
		if packed:
			if _walls.has((int(rx) + 512) * 1024 + int(rz) + 512): return false
		elif sightBlocked(rx, rz): return false
	return true
func barrageAim(u, t) -> float:
	if u["side"] != "player" or jt(u.get("isSq")) or jt(t.get("isSq")): return 0.0
	var skill = treeSkill("closeBarrage")
	return treeAddVal(u, "aim", skill["n"]) if skill != null and hdist(u, t) == 1 and cmdActive("player", "surge") else 0.0

func unitDisarmed(u) -> bool:
	if u == null: return false
	if B != null and u.get("risen") != null and int(u["risen"]) == int(B["round"]): return true
	return false
func weaponReady(w) -> bool: return not jt(w.get("fired")) and w.get("cdLeft") != null and w["cdLeft"] == 0 and w.get("off") != null and w["off"] == 0
# JS compares undefined as false both ways: the point-defence refit (battle.js:328) adds a weapon without fired, cdLeft or off (B-20)
func gt(a, b) -> bool: return a != null and a > b
func ge(a, b) -> bool: return a != null and a >= b
func le(a, b) -> bool: return a != null and a <= b
func eqn(a, b) -> bool: return a != null and a == b
# Issue 4837 (Juggernaut): a ship that braced on its own ram keeps its guns. It still holds its hex and every Brace defence.
# A Brace order spends the guns, so it always blocks fire, on a ship with Juggernaut too.
func ramBraced(u) -> bool: return jt(u.get("braced")) and jt(u.get("rammed")) and u.get("order") != "brace" and jt(g(u.get("fx"), "juggBrace"))
func braceBlocksFire(u) -> bool: return jt(u.get("braced")) and not ramBraced(u)
func readyList(u) -> Array:
	if unitDisarmed(u) or braceBlocksFire(u): return []
	var o = []
	for w in u["weapons"]:
		if weaponReady(w): o.append(w)
	return o
func inReach(u, w, t) -> bool:
	var d = hdist(u, t)
	if d < 1 or d > w["r"]: return false
	if treeDeepBlocks(u, t): return false
	if quietBlocks(u, t): return false   # issue 1653 Cold-Hull Dampener
	if not inArc(u, t, w["arc"]) and not chaserArc(u, w, t): return false   # issue 1653 Swivel Arc Mounts
	return los(u, t)
func canFire(u, w, t, allowBraced := false) -> bool:
	if jt(u.get("dead")) or jt(t.get("dead")) or u["side"] == t["side"] or (not allowBraced and braceBlocksFire(u)) or unitDisarmed(u) or w["k"] == "flak": return false
	# Brace requires unspent guns, then marks them all fired. Only the answer ignores that mark.
	if allowBraced and u.get("order") == "brace": w = w.merged({"fired": false}, true)
	if not weaponReady(w): return false
	return inReach(u, w, t)
func motionHit(t) -> float:
	if t == null or jt(t.get("isSq")) or t.get("hexMoved") == null or jt(t.get("braced")): return 0.0
	var R = moveRules(t)
	if t["side"] == "player" and treeSkill("mirrorTurns") != null and cmdActive("player", "surge"): return -R["evade"]   # Vell T3b (issue 4567): the mirrors hide a ship that has not moved
	if t["hexMoved"] == 0: return R["still"]
	if t["hexMoved"] >= R["evadeAt"]: return -R["evade"]
	return 0.0
func targetSizeHit(t) -> float:
	if t == null or jt(t.get("isSq")): return 0.0
	if t.get("size") == null and not jt(t.get("boss")): return 0.0
	var sz := float(z0(t.get("size")))
	if jt(t.get("boss")) or _fp2(t) or sz >= 1.1: return 12.0
	if sz >= 0.95: return 8.0
	if sz >= 0.8: return 5.0
	if sz >= 0.7: return 3.0
	return 0.0
func _target_size_label(v: float) -> String:
	if v >= 11.5: return "Huge target"
	if v >= 7.5: return "Capital hull target"
	if v >= 4.5: return "Large hull target"
	return "Medium hull target"
func pointBlankHit(u, _w, t, d: float) -> float:
	if u == null or t == null or jt(u.get("isSq")) or jt(t.get("isSq")): return 0.0
	if u.get("hexMoved") == null and t.get("size") == null and not jt(t.get("boss")): return 0.0
	if d <= 1.0: return 10.0
	if d <= 2.0: return 5.0
	return 0.0
func shooterAimHit(u) -> float:
	if u == null or jt(u.get("isSq")) or u.get("hexMoved") == null: return 0.0
	return 6.0 if int(u["hexMoved"]) == 0 else 0.0
func rakeBonus(u, w) -> float:
	if u == null or jt(u.get("isSq")) or w["arc"] not in ["P", "S"]: return 0.0
	var moved = z0(u.get("hexMoved"))
	var held: bool = moved == 0 and jt(u.get("fx")) and jt(u["fx"].get("stillPct"))
	return moveRules(u)["rake"] if held or moved >= 2 else 0.0
func hitChance(u, w, t, intercept := false) -> float:
	var chance := _baseHitChance(u, w, t)
	# Turn of the Knife follows the base clamp and Surge, on direct fire only.
	if u.get("m3AimR") != null and u["m3AimR"] == B["round"] and not intercept and not torpSalvo(w, u):
		return minf(95.0, chance + 10.0)
	return chance

func _baseHitChance(u, w, t) -> float:
	if _evc:
		var su = _slot.get(u.get("id")); var st = _slot.get(t.get("id")); var wi = -1
		var ws = u["weapons"]
		for i in range(ws.size()):
			if is_same(ws[i], w):
				wi = i; break
		var hu = int(z0(u.get("hexMoved"))); var ht = int(z0(t.get("hexMoved")))
		var uf = int(z0(u.get("facing"))) if treeSkill("silentArchive") != null else 0   # Silent Archive's aim penalty reads the shooter's facing (issue 784)
		if su != null and st != null and not _fp2(u) and not _fp2(t) and su < 128 and st < 128 and wi >= 0 and wi < 16 and hu < 64 and ht < 64 and uf >= 0 and uf < 8:
			var k = ((((((((su * 16 + wi) * 128 + st) * 128 + (int(u["q"]) + 64)) * 128 + (int(u["r"]) + 64)) * 128 + (int(t["q"]) + 64)) * 128 + (int(t["r"]) + 64)) * 64 + hu) * 64 + ht) * 8 + uf
			var c = _hc.get(k)
			if c == null:
				c = _hitChance_raw(u, w, t); _hc[k] = c
			return c
	return _hitChance_raw(u, w, t)
# R560 (Ryan, Dec 6 2026, issue 3111 run 2): RANGE_STEP per hex past the first, up to the gun's best range (past it the
# weapon's own falloff takes over), so the nearer of two targets is always a little easier. Squadron guns at 1 hex pay nothing.
# Issue 3111 run 2 telemetry (event only, never battle state): the enemies this gun could reach but cannot see, at fire time
func blockedFor(u, w) -> Array:
	var out := []
	if not events_on or B == null: return out
	for x in B["units"]:
		if jt(x.get("dead")) or x["side"] == u["side"] or jt(x.get("isSq")): continue
		var d = hdist(u, x)
		if d < 1 or d > w["r"] or not (inArc(u, x, w["arc"]) or chaserArc(u, w, x)): continue
		if not los(u, x): out.append(x["id"])
	return out
func nearRangeCost(u, w, d) -> float:
	var best := float(w["opt"]) + float(z0(g(u.get("fx"), "longAim")))
	return maxf(0.0, minf(float(d), best) - 1.0) * float(TB.RANGE_STEP)
func _hitChance_raw(u, w, t) -> float:
	var d = hdist(u, t); var over: float = max(0, d - w["opt"] - z0(u["fx"].get("longAim")))
	var noFall = u["side"] == "player" and B != null and B.get("tr") != null and B["tr"].get("sunTarget") == t["id"] and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player"   # Saro capstone 1: no range falloff
	var evT = min(45, t["ev"] + z0(t.get("evBuff")) + treeScreenEv(t))
	var cutT = riderEvCut(t)
	if cutT > 0: evT = max(0.0, evT - cutT)   # issue 1651 Vorn rider
	var near: float = 0.0 if noFall else nearRangeCost(u, w, d)   # R560 (Ryan, Dec 6 2026): distance costs a little inside the gun's best range too
	var c: float = w["acc"] + u["aim"] - (0.0 if noFall else over * w["fall"]) - near - evT * (w["evMult"] if jt(w.get("evMult")) else 1)
	c += targetSizeHit(t) + pointBlankHit(u, w, t, d) + shooterAimHit(u)
	if u.get("riderAimDown") != null and B != null and B["round"] <= int(u["riderAimDown"]): c -= riderN("sekhmar")   # issue 1651 Sekhmar rider
	if jt(t.get("isSq")) and w["k"] != "flak" and w["k"] != "sq": c -= 15
	var tree := _any_skill()
	var noShadow = tree and u["side"] == "player" and treeSkill("coronaShadow") != null and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]   # Umbra T3a
	if not noShadow:
		c -= _cover_penalty_vs(t, d)
		if _foot_has_terrain(u, "storm") and not jt(g(u.get("fx"), "stormWard")): c -= 10
	c += barrageAim(u, t)
	if jt(t.get("fx")) and jt(t["fx"].get("burnEv")) and z0(t.get("hexMoved")) >= 3: c -= t["fx"]["burnEv"]
	c += motionHit(t)
	if syncOn(u, t): c += TB.SYNC_AIM
	if jt(u.get("hunter")) and hunterWeak("brawl") and d <= 2: c -= 10
	if jt(t.get("isSq")) and wingStance(t) == "hunt": c += 10
	if jt(t.get("fx")) and jt(t["fx"].get("lineEv")) and B != null:
		for x in B["units"]:
			if not jt(x.get("dead")) and not jt(x.get("treeOff")) and x["id"] != t.get("id") and x["side"] == t["side"] and not jt(x.get("isSq")) and hdist(x, t) == 1:   # issue 1560: by id, so a planned position never counts the ship itself
				c -= t["fx"]["lineEv"]; break
	if B != null and B.get("mark") != null and B["mark"].get(u["side"]) != null and B["mark"][u["side"]]["r"] == B["round"] and B["mark"][u["side"]]["id"] == t.get("id"): c += float(B["mark"][u["side"]].get("aim", 10.0))
	if tree:
		var tl = treeSkill("flagshipLens")
		if tl != null and w["k"] == "lance" and u["side"] == "player" and B != null and B.get("treeLens") != null and B["treeLens"]["r"] == B["round"] and B["treeLens"]["id"] == t.get("id"): c += treeAddVal(u, "aim", tl["n"])
		var f1 = treeSkill("firstLight")
		if f1 != null and B != null and B.get("tr") != null and B["tr"].get("firstLight") == u.get("id") and t["side"] == "player": c -= float(f1["n"])
		var ef = treeSkill("everyFrame")
		if ef != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and z0(u.get("hexMoved")) == 0: c += treeAddVal(u, "aim", ef["a"])   # Umbra T3b
		var sa = treeSkill("silentArchive")
		if sa != null and u["side"] == "enemy" and t["side"] == "player" and not jt(t.get("isSq")) and cmdActive("player", "hunt") and not inArc(u, t, "F"): c -= float(sa["n"])   # Ostrel T3b
		var td = treeSkill("throatDeep")
		if td != null and u["side"] == "player" and not jt(u.get("isSq")):
			var fgT = u if jt(u.get("pflag")) else null
			if fgT == null and B != null:
				for x in B["units"]:
					if jt(x.get("pflag")) and not jt(x.get("dead")) and not jt(x.get("treeOff")): fgT = x; break
			if fgT != null and hdist(u, fgT) <= 2: c += treeAddVal(u, "aim", td["n"])   # Chorus shared C1b
		var bb = treeSkill("breathBite")
		if bb != null and u["side"] == "enemy" and cmdActive("player", "surge"):
			var adj = 0
			for x in alive("player"):
				if not jt(x.get("isSq")) and hdist(x, u) == 1: adj += 1
			if adj >= 2: c -= float(bb["n"])   # Razormaw T3b
	if u["side"] == "enemy" and jt(u.get("treeAcidAim")): c -= 20   # Voice T3b
	if tree:
		var rlH = treeSkill("roles")
		if rlH != null and treeRole(u) == "strike": c += treeAddVal(u, "aim", rlH["n"])   # Chorus shared B1a: the strike role
		c += treeScentAim(u, t)   # Razormaw T2b
		var pcP = treeSkill("packCloses")
		if pcP != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge"):
			for x in alive("player"):
				if x["id"] != u.get("id") and not jt(x.get("isSq")) and hdist(x, u) == 1: c += treeAddVal(u, "aim", pcP["n"]); break   # Grax T2a
		var pgP = treeSkill("patchGuns")
		if pgP != null and u["side"] == "player" and not jt(u.get("isSq")) and jt(u.get("treeAimGuns")): c += treeAddVal(u, "aim", u["treeAimGuns"])   # Vesh T1b
		var psP = treeSkill("preyScent")
		if psP != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and B.get("tr") != null and B["tr"].get("scent") == t.get("id"): c += treeAddVal(u, "aim", psP["n"])   # Hullbreakers shared B1a
		var ssH = treeSkill("sharedSolution")
		if ssH != null and u["side"] == "player" and not jt(u.get("isSq")) and inSync(u):
			var bestA = float(u["aim"])
			for xS in alive("player"):
				if not is_same(xS, u) and not jt(xS.get("isSq")) and inSync(xS): bestA = max(bestA, float(xS["aim"]))
			if bestA > float(u["aim"]): c += treeAddVal(u, "aim", bestA - float(u["aim"]))   # Kassar T2a
		var cdH = treeSkill("coldDrill")
		if cdH != null and u["side"] == "player" and not jt(u.get("isSq")) and inSync(u) and z0(u.get("hexMoved")) == 0: c += treeAddVal(u, "aim", cdH["n"])   # Kassar T2b
		var prH = treeSkill("rehearsed")
		if prH != null and jt(u.get("isSq")) and u["side"] == "player" and jt(u.get("extra")) and cmdActive("player", "scramble"): c += treeAddVal(u, "aim", prH["n"])   # Reyes T2b
		var bcH = treeSkill("beacon")
		if bcH != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and B.get("tr") != null and B["tr"].get("beacon") != null and B["tr"]["beacon"]["r"] == B["round"] and B["tr"]["beacon"]["id"] == t.get("id"): c += treeAddVal(u, "aim", bcH["n"])   # Hegemony shared C1a
		var fmH = treeSkill("formation")
		if fmH != null and u["side"] == "player" and not jt(u.get("isSq")) and jt(u.get("treeFormation")): c += treeAddVal(u, "aim", fmH["n"])   # Hegemony shared B1a
		var taH = treeSkill("targetArchived")
		if taH != null and u.get("treeAimTgt") != null and t["id"] == u["treeAimTgt"]: c += treeAddVal(u, "aim", taH["n"])   # Umbra T2b: a target no other ship chose
		var ekP = treeSkill("everyKnife")
		if ekP != null and u["side"] == "enemy" and u.get("treeKnifeRound") == B["round"]: c -= float(ekP["n"])   # Sable T3b
	var surge = cmdActive(t["side"], "surge") or (t["side"] == "player" and t.get("burnCarry") != null)
	if w.get("k") == "lance" and jt(g(u.get("fx"), "lanceSure")): return HIT_CAP - 20.0 if surge else HIT_CAP
	if u["side"] == "player" and not jt(u.get("isSq")) and not (z0(u.get("sureUsed")) > 0) and jt(runFx().get("firstSure")): return HIT_CAP - 20.0 if surge else HIT_CAP
	var h: float = clamp_(JSM.jsround(c), HIT_FLOOR, HIT_CAP)
	return max(HIT_FLOOR, h - 20) if surge else h
# Issue 3111 (Ryan, Dec 6 playtest: "sometimes the longest and furthest ship is easiest and it's not always clear why"):
# the hit chance broken into the parts the player can see, in plain words, for the target hover. It reads the same
# terms as _hitChance_raw above; whatever it does not name (lineage skills, commands, riders, a called shot) is one
# "other effects" line, so the parts always add up to the number shown. shown: the number the hover prints (-1: hitChance).
func hitWhy(u, w, t, shown: float = -1.0) -> Array:
	var final_hc: float = hitChance(u, w, t) if shown < 0.0 else shown
	var parts := []
	var add = func(txt: String, v: float) -> void:
		if absf(v) >= 0.5: parts.append({"txt": txt, "v": v})
	add.call("Weapon accuracy", float(w["acc"]))
	add.call("Crew aim", float(z0(u.get("aim"))))
	var d = hdist(u, t); var best := float(w["opt"]) + float(z0(g(u.get("fx"), "longAim")))
	var noFall = u["side"] == "player" and B != null and B.get("tr") != null and B["tr"].get("sunTarget") == t.get("id") and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player"
	if not noFall: add.call("Distance %d hex%s" % [int(d), "" if int(d) == 1 else "es"], -nearRangeCost(u, w, d))
	if not noFall and d > best: add.call("Past this gun's best range %d" % int(best), -(d - best) * float(w["fall"]))
	var evT = min(45, t["ev"] + z0(t.get("evBuff")) + treeScreenEv(t))
	var cutT = riderEvCut(t)
	if cutT > 0: evT = max(0.0, evT - cutT)
	var em: float = float(w["evMult"]) if jt(w.get("evMult")) else 1.0
	var cls_name := str(TB.CLS_NAME.get(t.get("cls"), t.get("cls", "ship"))).to_lower()
	add.call(("Target evasion (%s, x" + str(em) + " against this weapon)" if em != 1.0 else "Target evasion (%s)") % cls_name, -evT * em)
	var szh := targetSizeHit(t)
	if szh > 0.0: add.call(_target_size_label(szh), szh)
	var pbh := pointBlankHit(u, w, t, d)
	if pbh > 0.0: add.call("Point-blank range" if d <= 1.0 else "Close range", pbh)
	var sah := shooterAimHit(u)
	if sah > 0.0: add.call("Stationary shooter", sah)
	if u.get("riderAimDown") != null and B != null and B["round"] <= int(u["riderAimDown"]): add.call("Dazzled", -float(riderN("sekhmar")))
	if jt(t.get("isSq")) and w["k"] != "flak" and w["k"] != "sq": add.call("Small craft", -15.0)
	var noShadow = u["side"] == "player" and treeSkill("coronaShadow") != null and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]
	if not noShadow:
		var cov := _cover_penalty_vs(t, d)
		if cov > 0: add.call("Target in nebula" if cov == 15 else "Target in debris", -float(cov))
		if _foot_has_terrain(u, "storm") and not jt(g(u.get("fx"), "stormWard")): add.call("Firing from an ion storm", -10.0)
	add.call("Close-Range Barrage", barrageAim(u, t))
	if jt(t.get("fx")) and jt(t["fx"].get("burnEv")) and z0(t.get("hexMoved")) >= 3: add.call("Target burning hard", -float(t["fx"]["burnEv"]))
	var mh := motionHit(t)
	add.call("Target has not moved" if mh > 0 else "Target moving fast", mh)
	if syncOn(u, t): add.call("Synchronized fire", float(TB.SYNC_AIM))
	if jt(u.get("hunter")) and hunterWeak("brawl") and d <= 2: add.call("Hunter weak at close range", -10.0)
	if jt(t.get("isSq")) and wingStance(t) == "hunt": add.call("Wing on the hunt", 10.0)
	if B != null and B.get("mark") != null and B["mark"].get(u["side"]) != null and B["mark"][u["side"]]["r"] == B["round"] and B["mark"][u["side"]]["id"] == t.get("id"): add.call("Marked", float(B["mark"][u["side"]].get("aim", 10.0)))
	# Artoo on PR 3132: every part shows as a whole number, so the parts are rounded here and any gap the rounding leaves
	# is its own line; the sure-hit boon and relic name no number (Surge takes 20 off them too, shown on its own line).
	var raw := 0.0
	for p in parts: raw += float(p["v"])
	for p in parts: p["v"] = float(JSM.jsround(float(p["v"])))
	var known := 0.0
	for p in parts: known += float(p["v"])
	var surge = cmdActive(t["side"], "surge") or (t["side"] == "player" and t.get("burnCarry") != null)
	var goal := final_hc
	var sure := ""
	if w.get("k") == "lance" and jt(g(u.get("fx"), "lanceSure")): sure = "One Clean Line: lances hit at a set chance"
	elif u["side"] == "player" and not jt(u.get("isSq")) and not (z0(u.get("sureUsed")) > 0) and jt(runFx().get("firstSure")): sure = "Founders' rangefinder: first attack hits at a set chance"
	if surge and final_hc > 5.0: goal = final_hc + 20.0   # surge: max(5, chance - 20)
	if sure != "": parts.append({"txt": sure, "v": goal - known})
	elif goal >= 95.0 and known > 95.0: parts.append({"txt": "Capped at 95%", "v": 95.0 - known})
	elif goal <= 5.0 and known < 5.0: parts.append({"txt": "Never below 5%", "v": 5.0 - known})
	elif absf(goal - raw) < 0.5 and goal != known: parts.append({"txt": "Rounding", "v": goal - known})
	elif goal != known: parts.append({"txt": "Other effects (skills, orders, called shot)", "v": goal - known})
	if surge and final_hc > 5.0: parts.append({"txt": "Target's fleet on Surge", "v": -20.0})
	return parts.filter(func(p): return float(p["v"]) != 0.0 or p == parts[0])
# The same parts as one line for a tooltip: "Weapon accuracy 64, target evasion (frigate) -40, ... = 34%". Every part is a
# whole number and they add up to the chance shown.
func hitWhyText(u, w, t, shown: float = -1.0) -> String:
	var final_hc: float = hitChance(u, w, t) if shown < 0.0 else shown
	var bits := []
	for p in hitWhy(u, w, t, final_hc):
		var v := int(float(p["v"]))
		bits.append("%s %s%d" % [p["txt"], "+" if v >= 0 and bits.size() > 0 else "", v] if bits.size() > 0 else "%s %d" % [p["txt"], v])
	return ", ".join(bits) + " = %d%%" % int(final_hc)
func boonFx(u, id, txt = null, dy = null) -> void:
	if B != null:
		if B.get("boonStats") == null: B["boonStats"] = {}
		B["boonStats"][id] = z0(B["boonStats"].get(id)) + 1
	var b = TB.BOONS.get(id); var P = null
	if b != null: P = TB.PATRONS.get(b["p"]) if jt(b.get("p")) else (TB.PATRONS.get(b["duo"][0]) if jt(b.get("duo")) else null)
	flt(u, ((String(b["n"]) + ": ") if b != null else "") + tv(txt), String(P["col"]) if P != null else "#f0b35a", -30 if dy == null else dy)
func ownerFx(u) -> Dictionary:
	if u == null: return {}
	if jt(u.get("isSq")):
		var p: Variant = null
		if B != null:
			for x in B["units"]:
				if x["id"] == u.get("parent"): p = x; break
		return p["fx"] if p != null and jt(p.get("fx")) else {}
	return u["fx"] if jt(u.get("fx")) else {}
func guardMul(t) -> float:
	if _evc:
		var slot = _slot.get(t["id"])
		var x := int(t["q"]) + 512; var y := int(t["r"]) + 512
		if slot == null or (x | y) & ~1023 != 0: return _guard_raw(t)
		var k: int = ((int(slot) * 2 + int(t.has("__view"))) * 8 + (int(t["facing"]) if _fp2(t) else 7)) * 1048576 + x * 1024 + y
		var c = _guard.get(k)
		if c == null:
			c = _guard_raw(t); _guard[k] = c
		return c
	return _guard_raw(t)
# With no line guard of its own, only a neighbour with an aura changes a ship's guard.
func _aura_ships(side) -> Array:
	var ships = _auras.get(side)
	if ships == null:
		ships = B["units"].filter(func(x): return x["side"] == side and float(z0(g(x.get("fx"), "guardAura"))) > 0.0)
		_auras[side] = ships
	return ships
func _guard_raw(t) -> float:
	if B == null or jt(t.get("isSq")): return 1.0
	var line = z0(g(t.get("fx"), "lineGuard")); var aura := 0.0; var near := false
	for x in (_aura_ships(t["side"]) if _evc and not jt(line) else B["units"]):
		if jt(x.get("dead")) or x["id"] == t.get("id") or x["side"] != t["side"] or jt(x.get("isSq")) or jt(x.get("treeOff")): continue   # issue 1560: by id, so a planned position never counts the ship itself
		var theirs := float(z0(g(x.get("fx"), "guardAura")))
		if theirs <= aura and (near or not jt(line)): continue   # next to us or not, this ship changes nothing
		if hdist(x, t) != 1: continue
		near = true; aura = maxf(aura, theirs)
	if not near: return 1.0
	var m = 1.0
	if jt(line): m *= 1.0 - min(0.5, line)
	if aura != 0.0: m *= 1.0 - aura
	return m
func ionOf(att, w) -> float:
	var f = ownerFx(att)
	return float(w["ion"] if jt(w.get("ion")) else 1) + z0(f.get("ionPlus")) + (z0(f.get("ionLance")) if w.get("k") == "lance" else 0) + (z0(f.get("sqIon")) if att != null and jt(att.get("isSq")) else 0)
func teethThroatReady(u, rear) -> bool:
	return rear and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge") and not jt(u.get("treeTeethUsed"))
func darkKnivesReady(u, rear) -> bool:
	return rear and u["side"] == "player" and not jt(u.get("isSq")) and B != null and u.get("treeHuntRearNext") != null and u["treeHuntRearNext"]["r"] == B["round"]
# dmgMult reads range only as "next to it" (zeal, Scent) and "past half the gun's range" (longFocus). The AI keys a gun's damage
# by these; a new range input to dmgMult belongs here too. (Swivel arcs read the bearing: keyed apart.)
func _damage_span(w, d: float) -> int: return int(d == 1.0) + 2 * int(d > float(w["r"]) / 2.0)
func _still_pct(u, w) -> float:   # Stationary Volley
	var pct = u["fx"].get("stillPct")
	return float(pct) if jt(pct) and not jt(u.get("hexMoved")) and (w["arc"] == "P" or w["arc"] == "S" or w["k"] == "battery") else 0.0
func _still_relic(u) -> float: return rfx("gunnery") if u["side"] == "player" and not jt(u.get("isSq")) and z0(u.get("hexMoved")) == 0 else 0.0   # Locked Fire Table
func dmgMult(u, w, t, rear, first_rear := true, trace = null) -> float:
	var m: float = u["dmg"]
	var fx = u["fx"]; var tree := _any_skill(); var player: bool = u["side"] == "player"
	if tree:
		var lf = treeSkill("longFocus")
		if lf != null and player and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and not jt(u.get("isSq")) and hdist(u, t) > float(w["r"]) / 2.0: m += treeAddVal(u, "dmgPct", lf["n"])
		var ff = treeSkill("flawForever")
		if ff != null and player and (w["k"] == "lance" or capM3("flawForever")) and B != null and B.get("treeFlaw") != null and t["id"] == B["treeFlaw"]: m += treeAddVal(u, "dmgPct", ff["n"])
		var ia = treeSkill("inheritedAim")
		if ia != null and player and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and not jt(u.get("isSq")) and z0(u.get("hexMoved")) == 0: m += treeAddVal(u, "dmgPct", ia["n"])   # Vex T2b (issue 4572: a boss can give the same volley, so both need your side)
	if tree and player:
		var np = treeSkill("namedPrey")
		if np != null and B != null and B.get("treeNamedPrey") != null and B["treeNamedPrey"]["r"] == B["round"] and u["side"] == "player" and t["id"] == B["treeNamedPrey"]["id"]: m += treeAddVal(u, "dmgPct", np["n"])   # Malek capstone 2
		elif np != null and B != null and B.get("treeNamedPrey") != null and B["treeNamedPrey"]["r"] == B["round"] - 1 and u["side"] == "player" and t["id"] == B["treeNamedPrey"]["id"] and capM3("namedPrey"): m += treeAddVal(u, "dmgPct", float(np["n"]) * 0.5)   # issue 1650 Debt Carried Forward
		var nc = treeSkill("noonChoice")
		if nc != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("treeNoon")) and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]: m += treeAddVal(u, "dmgPct", nc["n"])   # Umbra T1b
		var ef = treeSkill("everyFrame")
		if ef != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and z0(u.get("hexMoved")) == 0: m += treeAddVal(u, "dmgPct", ef["n"])   # Umbra T3b
		var fi = treeSkill("flagshipIndex")
		if fi != null and u["side"] == "player" and jt(u.get("pflag")) and B != null and B.get("tr") != null and B["tr"].get("indexTarget") != null and t["id"] == B["tr"]["indexTarget"]["id"]: m += treeAddVal(u, "dmgPct", fi["n"])   # Eclipse shared C1a
		var cb = treeSkill("copiedBehind")
		if cb != null and jt(rear) and u["side"] == "player" and cmdActive(u["side"], "hunt"): m += treeAddVal(u, "rearPct", cb["n"])   # Ostrel T1a
		var ua = treeSkill("unseenArchive")
		if ua != null and u["side"] == "player" and cmdActive(u["side"], "hunt") and B != null and B.get("tr") != null and not jt(B["tr"]["targetedLast"].get(u["id"])): m += treeAddVal(u, "dmgPct", ua["n"])   # Ostrel T1b
		var uc = treeSkill("uncopiedTarget")
		if uc != null and u["side"] == "player" and cmdActive(u["side"], "hunt") and not jt(t.get("treeHitBattle")): m += treeAddVal(u, "dmgPct", uc["n"])   # Ostrel T2b
		var laD = treeSkill("ledgerArcs")
		if laD != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and (w["arc"] == "P" or w["arc"] == "S"): m += treeAddVal(u, "broadPct", laD["n"])   # Vex T1a
		var olD = treeSkill("oneLens")
		if olD != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and B.get("tr") != null and B["tr"].get("oneLens") != null and u["id"] == B["tr"]["oneLens"]["ship"] and t["id"] == B["tr"]["oneLens"]["tgt"] and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]: m += treeAddVal(u, "dmgPct", olD["n"])   # Saro T1b
		var ltD = treeSkill("lightTogether")
		if ltD != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]:
			var arrLT = B["tr"]["lightTgt"].get(t["id"]) if (B.get("tr") != null and B["tr"].get("lightTgt") != null) else null
			if arrLT is Array:
				for idLT in arrLT:
					if idLT != u["id"]: m += treeAddVal(u, "dmgPct", ltD["n"]); break
		var ddD = treeSkill("debtDue")
		if ddD != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("treeDebtDue")): m += treeAddVal(u, "dmgPct", ddD["n"])   # Vex T3b
	if u["side"] == "player" and not jt(u.get("isSq")):
		var add = 0.0
		if tree:
			var throttle = treeSkill("fullThrottle")
			if throttle != null and jt(w.get("rockets")) and cmdActive("player", "surge") and z0(u.get("hexMoved")) >= 4:
				add += float(throttle["n"])
			var rd = treeSkill("runDown")
			if rd != null and cmdActive(u["side"], "surge") and float(t["speed"]) < float(u["speed"]): add += float(rd["n"])   # Razormaw T1a
			var trd = treeSkill("throatRed")
			if trd != null and jt(u.get("treeRedFirst")): add += float(trd["n"])   # Razormaw capstone 1
			if u["side"] == "player" and not jt(u.get("isSq")) and treeSkill("preyEveryMouth") != null and B.get("treeRazorPrey") != null and B["treeRazorPrey"]["r"] == B["round"] and B["treeRazorPrey"]["id"] == t["id"] and hdist(u, t) == 1 and capM3("preyEveryMouth"): add += 0.15   # issue 1650 Scent of the Pack
			var rB = treeSkill("runBigger")
			if rB != null and cmdActive(u["side"], "surge") and u.get("treeBigStart") != null and B != null and B.get("tr") != null and B["tr"].get("bigId") != null:
				var bigB = null
				for x in B["units"]:
					if x["id"] == B["tr"]["bigId"] and not jt(x.get("dead")): bigB = x; break
				if bigB != null and z0(u.get("hexMoved")) > 0 and hdist(u, bigB) < float(u["treeBigStart"]): add += float(rB["n"])   # Grax T1a
			var smB = treeSkill("smileCut")
			if smB != null and jt(u.get("treeSmile")): add += float(smB["n"])   # Sable T3a
			var pbB = treeSkill("packBites")
			if pbB != null and u.get("treeDmgCarry") != null and u["treeDmgCarry"]["r"] == B["round"]: add += float(pbB["n"])   # Vesh T3b
		if darkKnivesReady(u, rear): add += float(u["treeHuntRearNext"]["n"])   # Sable capstone 1
		if jt(u.get("treeDmgNext")): add += float(u["treeDmgNext"])   # Mending T3a
		if tree:
			var spD = treeSkill("shadowPos")
			if spD != null and jt(u.get("treeShadowPos")) and cmdActive(u["side"], "hunt"): add += float(spD["n"])   # Ostrel T2a
		if jt(u.get("treeIterFire")): add += float(u["treeIterFire"])   # Nadir T2a
		if tree:
			var sbH = treeSkill("strikeBook")
			if sbH != null and cmdActive(u["side"], "hunt") and B != null and B.get("tr") != null and B["tr"].get("strikeSpeed") != null and float(u["speed"]) >= float(B["tr"]["strikeSpeed"]): add += float(sbH["n"])   # Vorn T1b
			var cfH = treeSkill("crossFire")
			if cfH != null and cmdActive(u["side"], "hunt") and B != null and B.get("tr") != null and z0(B["tr"]["crossHits"].get(t["id"])) >= 1: add += float(cfH["n"])   # Vorn T2a
			var tiH = treeSkill("totalInterdiction")
			if tiH != null and cmdActive(u["side"], "hunt") and B != null and B.get("tr") != null and B["tr"]["totalShips"].get(t["id"]) is Dictionary and B["tr"]["totalShips"][t["id"]].size() >= 3: add += float(tiH["n"])   # Vorn T3a
			var pfH = treeSkill("permanentFile")
			if pfH != null and B != null and B.get("treePermFile") != null and B["treePermFile"]["r"] == B["round"] and jt(B["treePermFile"]["ids"].get(t["id"])): add += float(B["treePermFile"]["m"])   # Vorn capstone 1
		if add != 0.0: m += treeAddVal(u, "dmgPct", add)
	if trace != null: trace["skill"] = m - float(u["dmg"])
	if w["arc"] == "P" or w["arc"] == "S": m += z0(fx.get("broadPct"))
	if (w["arc"] == "P" or w["arc"] == "S") and riderVolley("vex", u): m += riderN("vex")   # issue 1651 Vex rider
	if B != null and u.get("riderDmgR") != null and u["riderDmgR"] == B["round"]: m += riderN("mending")   # issue 1651 Mending rider
	if w["k"] == "lance": m += z0(fx.get("lancePct"))
	if w["k"] == "torp": m += z0(fx.get("torpPct"))
	if jt(u.get("isSq")): m += z0(u.get("sqPct"))
	if jt(u.get("isSq")) and jt(u.get("treeBonus")): m += treeAddVal(u, "sqPct", float(u["treeBonus"]))   # Ashgrove T1b
	if tree:
		var otH = treeSkill("oneTarget")
		if otH != null and jt(u.get("isSq")) and u["side"] == "player" and B != null and B.get("tr") != null and B["tr"].get("wingFiled") != null and B["tr"]["wingFiled"]["r"] == B["round"] and B["tr"]["wingFiled"]["id"] == t.get("id"): m += treeAddVal(u, "sqPct", otH["n"])   # Reyes capstone 1
	if jt(u.get("isSq")) and u["side"] == "player" and B != null and B.get("tr") != null:
		var rtB = treeSkill("reTasked")
		if rtB != null and jt(u.get("extra")) and not jt(B["tr"]["wingStruck"].get(t["id"])): m += treeAddVal(u, "sqPct", rtB["n"])   # Mott T2a
		var scB = treeSkill("screaming")
		if scB != null and jt(u.get("extra")) and jt(B["tr"]["hitRound"].get(t["id"])): m += treeAddVal(u, "sqPct", scB["n"])   # Mott T3b
		var pwB = treeSkill("privateWing")
		if pwB != null and jt(u.get("treePrivate")) and u.get("treePrivateRound") != B["round"]: m += treeAddVal(u, "sqPct", pwB["n"])   # Mott capstone 2
	if jt(u.get("isSq")) and u["side"] == "player" and jt(u.get("extra")) and B != null and B.get("tr") != null:
		var fpW = treeSkill("flightPaths")
		if fpW != null:
			var parW = null
			for xW in B["units"]:
				if xW["id"] == u.get("parent"): parW = xW; break
			if parW != null and B["tr"].get("carrierLast") != null and B["tr"]["carrierLast"].get(parW["id"]) == t["id"]: m += treeAddVal(u, "sqPct", fpW["n"])   # Tamsa T1a
		var rpW = treeSkill("replay")
		if rpW != null and B["tr"].get("strikeAgain") == B["round"] and jt(B["tr"]["hitRound"].get(t["id"])): m += treeAddVal(u, "sqPct", rpW["n"])   # Tamsa T2a
		var aspW = treeSkill("accountSplits")
		if aspW != null:
			var arrAS = B["tr"].get("wingTargets") != null and B["tr"]["wingTargets"].get(u.get("parent")) is Array
			if arrAS:
				for xAS in B["tr"]["wingTargets"][u.get("parent")]:
					if xAS["sq"] != u["id"] and xAS["tid"] != t["id"]: m += treeAddVal(u, "sqPct", aspW["n"]); break
		var ntW = treeSkill("nineThroats")
		if ntW != null and B["tr"].get("swarmHunger") is Dictionary and z0(B["tr"]["swarmHunger"].get("r")) == B["round"] and B["tr"]["swarmHunger"].get("id") == t["id"]: m += treeAddVal(u, "sqPct", ntW["n"])   # Matriarch capstone 1
	if trace != null: trace["before_rear"] = m
	if rear: m += z0(fx.get("rearPct"))
	if tree and player:
		var ttR = treeSkill("teethThroat")
		if ttR != null and first_rear and teethThroatReady(u, rear): m += treeAddVal(u, "rearPct", ttR["n"])   # Razormaw T1b
		var rrB = treeSkill("rearReckoning")
		if rrB != null and rear and u["side"] == "player" and cmdActive(u["side"], "hunt"): m += treeAddVal(u, "rearPct", rrB["n"])   # Malek T2b
		var kbB = treeSkill("knifeBack")
		if kbB != null and rear and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "hunt"): m += treeAddVal(u, "rearPct", kbB["n"])   # Sable T1a
	if rear and jt(t.get("hunter")) and hunterWeak("flank"): m += 0.25
	if trace != null: trace["rear"] = m - trace.before_rear
	if B != null and jt(B.get("hunterChallenge")) and ((jt(u.get("hunterFlag")) and js_eq(t.get("id"), B.get("hunterDuel"))) or (js_eq(u.get("id"), B.get("hunterDuel")) and jt(t.get("hunterFlag")))): m += 0.2   # R42 Voidsworn Hunter: the flagship duel
	if jt(u.get("hunter")) and B != null and B.get("hunter") != null and (B["hunter"]["traits"] if B["hunter"].get("traits") != null else []).has("zeal") and hdist(u, t) == 1: m += 0.12   # R42 trait: zealots up close
	if jt(u.get("isSq")) and not jt(t.get("isSq")):
		if wingStance(u) == "hunt" and t["hp"] < t["maxHp"] / 2.0: m += 0.2
		var par = null
		if B != null:
			for x in B["units"]:
				if x["id"] == u.get("parent"): par = x; break
		if wingPerks(par).has("killers"): m += 0.15
		if par != null and jt(g(par.get("fx"), "endless")):
			var extra_sp: float = float(z0(g(par.get("fx"), "spareWings"))) + (1.0 if wingPerks(par).has("reserve") else 0.0)
			if extra_sp > 0.0: m += 0.10 * extra_sp
	if t["hp"] < t["maxHp"] / 2.0: m += z0(fx.get("huntPct"))
	if trace != null: trace["before_focus"] = m
	if jt(u.get("focus")): m += 0.3
	if trace != null: trace["focus"] = m - trace.before_focus
	if jt(u.get("frenzy")): m += 0.2   # issue 1649: Blood frenzy
	var still = _still_pct(u, w)
	var sy = syncDmg(u["side"]) if syncOn(u, t) else 0.0
	if trace != null:
		trace["sync" if sy > still else "still"] = max(still, sy)
		trace["sync_pct"] = sy if sy > still else 0.0
	m += max(still, sy)
	if jt(fx.get("momPct")): m += min(4, z0(u.get("hexMoved"))) * fx["momPct"]
	if jt(fx.get("prowPct")) and w["arc"] == "F": m += fx["prowPct"]
	if trace != null: trace["before_flank"] = m
	m += rakeBonus(u, w)
	if trace != null: trace["flank"] = m - trace.before_flank
	if u["side"] == "player" and B != null:   # issue 1653 salvage and refits
		if not jt(u.get("isSq")):
			m += _still_relic(u)
			if rfx("lastlight") > 0 and jt(B.get("lastlight")) and not jt(u.get("pflag")): m += rfx("lastlight")
			m += _daybreak_r1_bonus(u)   # issue 4942 Daybreak Ignition Core
			if rfx("spotter") > 0 and t.get("spotMark") == B["round"]: m += rfx("spotter")
			if jt(u.get("spillReady")): m += float(z0(g(u.get("fx"), "spill")))
			if jt(g(u.get("fx"), "chaser")) and not inArc(u, t, w["arc"]) and chaserArc(u, w, t): m -= float(g(u["fx"], "chaser"))
		if rfx("flankmark") > 0 and t.get("flankMark") == B["round"]: m += rfx("flankmark")
	var base: float = w["dmg"] * m
	base *= (w["vsSq"] if jt(w.get("vsSq")) else 1.0) if jt(t.get("isSq")) else (w["vsCap"] if jt(w.get("vsCap")) else 1.0)
	if jt(u.get("bloodied")) and not jt(u.get("isSq")): base *= 1.0 + 0.15 * u["bloodied"]
	if cmdActive(u["side"], "hunt") and not jt(u.get("treeHuntNext")): base *= 1.0 + cmdPow("hunt", null, u["side"])
	if jt(u.get("treeHuntCarry")): base *= 1.0 + float(u["treeHuntCarry"])
	if jt(u.get("isSq")) and cmdActive(u["side"], "scramble"): base *= 1.0 + cmdPow("scramble", null, u["side"])
	if B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]: base *= B["volleyMul"]["m"]
	return base * storyDamageMult(u)
# Inside a scoring window (eval_begin to eval_end) nothing in the battle changes, so expectedVs depends only on the two ships, the gun,
# the shooter's hex and hexes moved (hit chance, sync, rake), the target's hex, facing (shield quadrant) and hexes moved. Not on the
# shooter's facing: arcs are checked by the callers. Callers only read the result. The one exception is Ostrel's Silent Archive
# (hitChance: an enemy shooting a ship outside its front arc loses aim), so while that skill is in force the shooter's facing is in
# the key too (issue 784: the forward-only flare made the AI score one hex at two facings, and the cached aim leaked between them).
var _ev := {}
func expectedVs(u, w, t) -> Dictionary:
	if _evc:
		var su = _slot.get(u.get("id")); var st = _slot.get(t.get("id")); var wi = -1
		var ws = u["weapons"]
		for i in range(ws.size()):
			if is_same(ws[i], w):
				wi = i; break
		var hu = int(z0(u.get("hexMoved"))); var ht = int(z0(t.get("hexMoved")))
		var uq = int(u["q"]) + 64; var ur = int(u["r"]); var tq = int(t["q"]) + 64; var tr = int(t["r"]); var tf = int(t["facing"])
		var uf = int(z0(u.get("facing"))) if (treeSkill("silentArchive") != null or jt(g(u.get("fx"), "chaser")) or _fp2(u)) else 0   # issue 1653: Swivel Arc Mounts' damage reads the shooter's facing
		if su != null and st != null and su < 64 and st < 64 and wi >= 0 and wi < 16 and hu < 16 and ht < 16 and uq >= 0 and uq < 128 and tq >= 0 and tq < 128 and ur >= 0 and ur < 64 and tr >= 0 and tr < 64 and tf >= 0 and tf < 8 and uf >= 0 and uf < 8:
			var k = (((((((((su * 16 + wi) * 64 + st) * 128 + uq) * 64 + ur) * 128 + tq) * 64 + tr) * 16 + hu) * 16 + ht) * 8 + tf) * 8 + uf
			var c = _ev.get(k)
			if c == null:
				c = _expectedVs_raw(u, w, t); _ev[k] = c
			return c
	return _expectedVs_raw(u, w, t)
func _expectedVs_raw(u, w, t) -> Dictionary:
	var quad = shieldQuad(t, u); var rear = treeIsRear(u, t, quad)
	var hit = hitChance(u, w, t) / 100.0; var per = dmgMult(u, w, t, rear)
	var raw: float = per * w["shots"] * hit
	var ion = ionVs(u, w, t)
	var absorbed := _expected_absorbed(raw, _expected_pierce(u, w), t["sh"][quad], ion)
	var hull := _expected_hull(raw, absorbed, hitArmor(u, w, t), rear, braceMul(t), cmdTaken(t) * guardMul(t))
	return {"hit": hit, "dmgMult": per, "raw": raw, "hull": hull, "shield": absorbed * ion, "quad": quad, "rear": rear}
# Display values before weapon piercing, rear hits or acid seams.
func effectiveDefenses(t: Dictionary) -> Dictionary:
	return {
		"armor": maxf(0.0, z0(t.get("armor")) - z0(t.get("shredded")) - m3Strip(t) - riderArmor(t)),
		"ev": maxf(0.0, minf(45.0, z0(t.get("ev")) + z0(t.get("evBuff")) + treeScreenEv(t)) - riderEvCut(t)),
	}

# the armour a hit meets: spines strip it (shredded), gauss ignores half of it, Voice T3a acid finds the seams below half hull
func hitArmor(att, w, t) -> float:
	var seams: bool = treeSkill("acidSeams") != null and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player" and att != null and att["side"] == "player" and t["side"] == "enemy" and t["hp"] < t["maxHp"] / 2.0   # Voice T3a
	return 0.0 if seams else max(0, t["armor"] - z0(t.get("shredded")) - m3Strip(t) - riderArmor(t)) * (1.0 - gunPierce(att, w, t))
# The share of armor a gun ignores. Issue 4942: the player's Unfinished Prism Core adds "prism", up to 85%, against enemies only: a friend
# caught by a Spinal cannon keeps its full armor. A station's batteries are not the fleet's, a ram has no gun and flak only meets unarmored
# wings, so none of them gains any. The battle HUD and the Shipyard name no target (t), so a card shows what a hit on an enemy does.
func gunPierce(att, w, t = null) -> float:
	var cored: bool = att != null and att.get("side") == "player" and w.get("id") != "station" and (t == null or t.get("side") != "player")
	return armorPierceOf(w, rfx("prismPierce") if cored else 0.0)
func armorPierceOf(w, prism: float) -> float:
	var own := float(z0(w.get("armorPierce")))
	return own if w.is_empty() or w.get("k") == "flak" else maxf(own, minf(0.85, own + prism))
# issue 1651: Voice rider strips armour for the round (once per target); Nekhet rider adds armour to repaired ships
func riderArmor(t) -> float:
	if B == null: return 0.0
	var r = 0.0
	if t.get("riderStripR") != null and t["riderStripR"] == B["round"]: r += riderN("voice")
	if t.get("riderArmR") != null and t["riderArmR"] == B["round"]: r -= riderN("nekhet")
	return r
func _expected_pierce(u, w) -> float:
	return 1.0 if (w.get("k") == "lance" and jt(ownerFx(u).get("lanceSure"))) else z0(w.get("pierce"))
func _expected_absorbed(raw: float, pierce: float, shield, ion: float) -> float:
	return min(raw * (1.0 - pierce), float(z0(shield)) / ion)
func _expected_hull(raw: float, absorbed: float, armor: float, rear: bool, brace_factor: float, guard_factor: float) -> float:
	var hull := (raw - absorbed) * (1.0 - (armor * 0.5 if rear else armor))
	hull *= brace_factor
	return hull * guard_factor
# Stillness Counted applies to one direct attack, before the called-section penalty.
func _direct_aim(source: Dictionary, chance: float, live: bool) -> float:
	var bonus := float(z0(source.get("treeAimNext")))
	if bonus <= 0.0: return chance
	if live: treeFx(source, "stillnessCounted", "the stillness counts")
	source["treeAimNext"] = 0
	return minf(95.0, chance + bonus)

# Earlier picks spend shooter bonuses, but their targets have separate shield pools.
func _preview_attack(source: Dictionary, w: Dictionary, chance: float) -> float:
	if source["side"] == "player" and not jt(source.get("isSq")):
		source["sureUsed"] = z0(source.get("sureUsed")) + 1
	return chance if torpSalvo(w, source) else _direct_aim(source, chance, false)

# A Fold spends the whole first weapon, including all its shots. Never spend live state here.
func previewFold(u: Dictionary, t: Dictionary) -> bool:
	return u["side"] != t["side"] and jt(t.get("fold")) and not jt(t.get("dead"))

# HUD only. Carry the expected pool down shot by shot in firing order, using the
# average damage roll and hit chance. This is an estimate, not a simulated attack.
# Shield routing only follows a landed hit, as it does in combat, so every shot
# branches into a hit and a miss and both branches carry their own pool.
func previewVolley(u: Dictionary, guns: Array, t: Dictionary, called = null, prior: Array = [], fold_spent := false) -> Dictionary:
	var out := {}
	if guns.is_empty(): return out
	var callAim: float = calledAim() if (jt(called) and not jt(t.get("isSq"))) else 0.0
	var source := u.duplicate()
	var folded := not fold_spent and previewFold(u, t)
	for i in prior:
		_preview_attack(source, source["weapons"][i], 0.0)
	var target := t.duplicate()
	var quad = shieldQuad(t, u); var rear = treeIsRear(u, t, quad)
	var brace = braceMul(t); var guard = cmdTaken(t) * guardMul(t)
	# R364: torpedoes land in the same shot, in firing order, with their warhead (and Torpedoes Run True's +10 in the salvo round)
	var torp_true: bool = u["side"] == "player" and cmdActive("player", "hunt") and treeSkill("torpFirst") != null
	var pnP = treeSkill("preyName")   # Malek T1a: the named prey takes more from every torpedo
	var prey_bonus: float = treeAddVal(u, "torpPct", pnP["n"]) if (pnP != null and u["side"] == "player" and B.get("treePrey") != null and B["treePrey"]["r"] == B["round"] and B["treePrey"]["id"] == t["id"]) else 0.0
	var torp_carry: float = float(z0(u.get("treeTorpCarry"))) if (treeSkill("twoSalvos") != null and u["side"] == "player") else 0.0   # Malek T3b: the first torpedo keeps the salvo bonus
	var states := {float(z0(target.get("shp"))): 1.0}
	for i in guns:
		var w: Dictionary = u["weapons"][i]
		var sure_used = source.get("sureUsed")
		var hit := _preview_attack(source, w, hitChance(source, w, t))
		var shot := {"hit": hit, "sureUsed": sure_used, "shield": 0.0, "hull": 0.0, "quad": quad, "rear": rear}
		out[i] = shot
		var torp := torpSalvo(w, u)
		var scale := 1.0
		if torp:   # issue 1560: the same torpedo aim and warhead bonuses as torpSalvoOf and torpImpact
			var extra := (10.0 if torp_true else 0.0) + (15.0 if (jt(t.get("hunter")) and hunterWeak("torp")) else 0.0) - callAim
			if extra != 0.0: shot["hit"] = clampf(float(shot["hit"]) + extra, 5.0, 95.0)
			scale = float(TB.TORP_WARHEAD)
			if prey_bonus > 0.0: scale *= 1.0 + prey_bonus
			if torp_carry > 0.0: scale *= 1.0 + torp_carry; torp_carry = 0.0
		elif callAim > 0.0: shot["hit"] = max(5.0, float(shot["hit"]) - callAim)   # as fireWeapon: the aim cost after the other modifiers
		shot["folded"] = folded
		if folded:
			shot["hit"] = 0.0
			shot["spread"] = torp and jt(g(u.get("fx"), "spread"))
			folded = false
		states = _estimate_gun(u, w, target, shot, brace, guard, scale, states)
	return out
# Track the probability of each remaining pool. Misses preserve it, hits spend the catch.
func _estimate_gun(u, w, t, shot: Dictionary, brace: float, guard: float, damage_scale: float, states: Dictionary) -> Dictionary:
	# Preview only. Sample the same multiplier and reconcile rounding and multiplicative
	# effects against the final per-hit value. Never attach the trace to a rules unit.
	var trace := {}
	var per := dmgMult(u, w, t, shot.rear, true, trace) * damage_scale
	shot["sync_pct"] = trace.sync_pct
	var base := roundi(w.dmg)
	var total := roundi(per)
	var amounts := {}
	var remaining := total - base
	var named := 0
	var second := ""
	for key in ["rear", "flank", "sync", "focus", "still", "skill"]:
		var delta := roundi(float(w.dmg) * float(trace.get(key, 0)))
		if delta == 0: continue
		named += 1
		if named == 1:
			amounts[key] = delta
			remaining -= delta
		elif named == 2 and delta == remaining:
			second = key
	if remaining != 0:
		amounts[second if named == 2 and second != "" else "mods"] = remaining
	shot["damage_trace"] = {"base": base, "amounts": amounts}
	shot["dmgMult"] = per
	var odds := float(shot.hit) / 100.0
	var quad := int(shot.quad)
	var pierce := _expected_pierce(u, w); var ion := ionVs(u, w, t)
	var armor: float = hitArmor(u, w, t)
	var cov: Array = t["cov"] if jt(t.get("cov")) else shieldCov(t["fac"], t["cls"])
	var base_c: float = min(float(TB.SHIELD_COV_MAX), float(cov[quad]))
	for i in int(w["shots"]):
		var next := {}
		for key in states:
			var p: float = states[key]
			var pool: float = key
			var absorbed: float = _expected_absorbed(per, pierce, JSM.jsround(float(pool) * base_c), ion)
			if odds > 0.0:
				shot.shield += p * odds * absorbed * ion
				shot.hull += p * odds * _expected_hull(per, absorbed, armor, shot.rear, brace, guard)
				var hit_pool := pool
				if absorbed > 0.0:
					hit_pool = maxf(0.0, float(pool) - absorbed * ion)
					if hit_pool < 1.0: hit_pool = 0.0
				var hk := float(JSM.jsround(hit_pool))
				next[hk] = float(next.get(hk, 0.0)) + p * odds
			if odds < 1.0:
				var mk := pool
				next[mk] = float(next.get(mk, 0.0)) + p * (1.0 - odds)
		states = next
	return states
func _spend_shield(t, _quad: int, damage: float) -> void:
	t["shp"] = max(0, z0(t.get("shp")) - damage)
	if float(t["shp"]) < 1: t["shp"] = 0   # a pool under 1 point is empty
	syncShields(t)
# Issue 1481: every way a pool empties outside a volley (storm, flare, mid-section loss, ram, ion pulse, nova and
# the other splash hits) goes through here: a pool under 1 point is empty, the four sides follow it, and an emptied
# pool sends shield_down so the scene plays the break. The volley keeps its own break at its end (landVolley) and
# skips it when one of these already sent it (_shDownSince). Twin: battle.js shieldClamp (state only).
func shieldDrained(t, before, quad = 0, mark: int = -1) -> void:   # mark: skip when this unit's break was already sent since it (a section loss inside applyHit)
	if t == null or jt(t.get("isSq")) or not (float(z0(t.get("shMax"))) > 0): return
	var p := float(z0(t.get("shp")))
	if p < float(before) and t.get("fac") == "glasswrights":
		_mark_shield_strike(t, int(quad) if quad != null else 0)
	if p > 0 and p < 1: t["shp"] = 0; syncShields(t)   # the site already synced; only a clamp changes the sides
	if float(before) > 0 and float(t["shp"]) <= 0 and not jt(t.get("dead")) and not (mark >= 0 and _shDownSince(t["id"], mark)):
		emit({"t": "shield_down", "unit": t["id"], "quad": int(quad) if quad != null else 0})
func _shDownSince(id, mark: int) -> bool:
	for i in range(mark, events.size()):
		if events[i].get("t") == "shield_down" and events[i].get("unit") == id: return true
	return false
# Issue 1481: hull taken outside a volley's own shots (braced counter-fire, the ram shockwave, a reactor going up)
# sends a hit, so the scene ticks the plates when it happens. "float": false: the boon float already shows the number.
func _quietHit(att, t, hull, combat_hit: Dictionary, fx_look := "") -> void:
	var wid := str(combat_hit.get("weapon_id", "")) if not combat_hit.is_empty() else ""
	var look := fx_look if fx_look != "" else wid
	var hit_event := {"t": "hit", "unit": _uid(att), "target": t["id"], "quad": 0, "section": null, "shield": 0, "hull": hull, "crit": false, "float": false, "weapon": wid, "fx_look": look, "absorbed": hull <= 0}
	if not combat_hit.is_empty():
		hit_event["hit_stamp"] = combat_hit["timestamp"]
	emit(hit_event)
func _combat_source(att, w: Dictionary, hazard := "") -> Dictionary:
	var ship = att
	if att is Dictionary and jt(att.get("isSq")) and jt(att.get("parent")):
		for u in B.get("units", []):
			if u["id"] == att["parent"]: ship = u; break
	var origin := CombatRecords.source(ship, w, hazard)
	origin["source_unit_id"] = str(att.get("id", "")) if att is Dictionary else ""
	return origin

# Issue 4678. Forecast and resolve the same loss. Only guns and rams draw on Iron Wall,
# before overplating and grown hull. Looking ahead never spends a layer or banks a repair.
enum HullSource { OTHER, GUN, RAM, NONLETHAL }

func _hull_loss(t: Dictionary, damage: float, source := HullSource.OTHER) -> Dictionary:
	var wall = treeSkill("tenThousand") if source in [HullSource.GUN, HullSource.RAM] and t["side"] == "player" and cmdActive("player", "iron") else null
	var impact := damage
	if wall != null:
		var cap := float(JSM.jsround(t["maxHp"] * float(wall["n"])))
		impact = minf(damage, maxf(0.0, cap - z0(t.get("treeRoundDmg"))))
	var plating := minf(impact, float(z0(t.get("overfeedHp"))))
	var grown := minf(impact - plating, float(z0(t.get("tempHp"))))
	var hull := impact - plating - grown
	if source == HullSource.NONLETHAL: hull = minf(hull, maxf(0.0, t["hp"] - 1.0))
	return {"source": source, "wall": wall != null, "stopped": damage - impact, "impact": impact,
		"plating": plating, "grown": grown, "hull": hull}

# The report counts every layer struck. Captain credit and Chorus bites count only real hull,
# excluding overkill, and only on attacks that add to the attacker's dealt total.
func _take_hull(t: Dictionary, loss: Dictionary, origin: Dictionary, credited := false, shield := 0.0) -> Dictionary:
	if loss.wall:
		if loss.stopped > 0:
			if capM3("tenThousand"): t["m3Repay"] = z0(t.get("m3Repay")) + loss.stopped * 0.5
			treeFx(t, "tenThousand", "the wall counts ten thousand")
		t["treeRoundDmg"] = z0(t.get("treeRoundDmg")) + loss.impact
	if loss.plating > 0:
		t["overfeedHp"] -= loss.plating
		flt(t, "-" + ns(loss.plating) + (" overfeed" if t.get("fac") == "chorus" else " overplating"), "#8ff0a0", -30)
	if loss.grown > 0:
		t["tempHp"] -= loss.grown
		flt(t, "−" + ns(loss.grown) + " grown hull", "#8ff0a0", -30)
	var before := maxf(0.0, float(t["hp"]))
	t["hp"] -= loss.hull
	if loss.source == HullSource.GUN:
		if t["hp"] <= 0 and jt(t.get("treePrivate")) and t["side"] == "player" and not jt(t.get("m3Held")) and capM3("privateWing"):
			t["hp"] = 1; t["m3Held"] = 1; m3Fx(t, "privateWing", "the private wing holds together"); flt(t, "Held together", "#f0b35a", -24)
	elif loss.source != HullSource.RAM and loss.impact > 0 and before > 0 and t.get("fac") == "glasswrights" and not jt(t.get("isSq")):
		_mark_shield_strike(t, 0)
	loss["applied"] = maxf(0.0, before - maxf(0.0, float(t["hp"])))
	if B == null or jt(t.get("dead")): return {}
	var total: float = loss.applied + loss.plating + loss.grown
	var hit := CombatRecords.hit(B, origin, t, shield, total)
	var paid: float = loss.applied if credited else 0.0
	if total > paid: hit["hull_credited"] = paid
	return hit

func _combat_hull(t: Dictionary, damage: float, origin: Dictionary, credited := false) -> Dictionary:
	return _take_hull(t, _hull_loss(t, damage), origin, credited)

# Costs bypass layers and Iron Wall. Recoil names the other ship in the report but pays no dealt credit.
func _spend_hull(t: Dictionary, cost: float, origin: Dictionary) -> Dictionary:
	var spent := clampf(cost, 0.0, maxf(0.0, float(t["hp"])))
	if spent > 0 and t.get("fac") == "glasswrights" and not jt(t.get("isSq")): _mark_shield_strike(t, 0)
	t["hp"] -= cost
	var hit := CombatRecords.hit(B, origin, t, 0.0, spent)
	if spent > 0: hit["hull_credited"] = 0.0
	return hit

func _combat_status(t: Dictionary, kind: String, origin: Dictionary) -> void:
	if not B.has("combat_status"): B["combat_status"] = {}
	var targets: Dictionary = B["combat_status"]
	if not targets.has(t["id"]): targets[t["id"]] = {}
	targets[t["id"]][kind] = origin

func _combat_tick(t: Dictionary, kind: String, name: String, damage: float) -> Dictionary:
	var origin: Dictionary = B.get("combat_status", {}).get(t["id"], {}).get(kind, {})
	if origin.is_empty(): origin = _combat_source(null, {}, name)
	var loss := _hull_loss(t, damage)
	var hit := _take_hull(t, loss, origin)
	# Burn 6, decision 3A. A fatal fire names both the hazard and the source of its damage.
	if kind == "fire" and t["hp"] <= 0 and not hit.is_empty(): hit["hazard_name"] = name
	emit({"t": "tick", "unit": t["id"], "kind": kind, "hull": loss.hull})
	if not jt(t["st"].get(kind)): B.get("combat_status", {}).get(t["id"], {}).erase(kind)
	return hit

func _mark_shield_strike(t, quad: int) -> void:
	if t.get("shHit") == null: t["shHit"] = [0, 0, 0, 0]
	t["shHit"][quad] = 1

func applyHit(att, w, t, dmg: float, quad: int, combat_origin: Dictionary = {}) -> Dictionary:
	var of = ownerFx(att); var rear = treeIsRear(att, t, quad); var pierce = 1.0 if (w.get("k") == "lance" and jt(of.get("lanceSure"))) else z0(w.get("pierce")); var ion = ionVs(att, w, t)
	if jt(t.get("_treePierce")): pierce = 1.0; t["_treePierce"] = 0
	if B != null and B.get("tr") != null and B["tr"].get("firstStopTarget") == t["id"]:
		if not jt(B["tr"].get("firstStopDone")): B["tr"]["firstStopDone"] = 1
		else: pierce = 1.0   # Kassar capstone 2: shields stop only the first hit
	if B != null and B.get("tr") != null and B["tr"].get("sunTarget") == t["id"] and att != null and att["side"] == "player":
		if not jt(B["tr"].get("sunFirstDone")): B["tr"]["sunFirstDone"] = 1
		else: pierce = 1.0   # Saro capstone 1
	if B != null and B.get("tr") != null and B["tr"].get("grandTarget") == t["id"] and att != null and att["side"] == "player":
		if not jt(B["tr"].get("grandFirstDone")): B["tr"]["grandFirstDone"] = 1
		else: pierce = 1.0   # Vex capstone 1
	var locks_regen := false
	if not jt(t.get("isSq")):
		_mark_shield_strike(t, quad)
		if jt(w.get("ion")) and att != null and att.get("fac") == "meridian" and (t["shMax"] > 0 or jt(t.get("hullRegen"))):
			t["regenLock"] = 1   # Meridian ion stops the next shield recharge and passive hull repair.
			locks_regen = true
	var shieldable: float = dmg * (1.0 - pierce); var through: float = dmg - shieldable
	var s = z0(t["sh"][quad]); var sh0 = s; var sp0: float = float(z0(t.get("shp"))); var absorbed: float = min(shieldable, float(s) / ion)
	if absorbed > 0: _spend_shield(t, quad, absorbed * ion)
	var shield_applied := maxf(0.0, sp0 - float(z0(t.get("shp"))))
	shieldable -= absorbed
	if sp0 > 0 and float(z0(t.get("shp"))) <= 0 and jt(g(t.get("fx"), "spill")) and not jt(t.get("spillReady")): t["spillReady"] = 1; flt(t, "Spill surge", "#ffe0a8", -40)   # issue 1653 Bleed-Off Capacitor
	var gc = treeSkill("glassCorrected")
	if gc != null and t["side"] == "player" and cmdActive("player", "iron") and not jt(B["tr"].get("glassUsed")) and t["shMax"] > 0 and sp0 > 0 and float(z0(t.get("shp"))) <= 0:
		t["shp"] = JSM.jsround(t["shMax"] * float(gc["n"])); syncShields(t); B["tr"]["glassUsed"] = 1; treeFx(t, "glassCorrected", "the emptied shield refills")
	var ceH = treeSkill("columnEndures")
	if ceH != null and t["side"] == "player" and cmdActive("player", "iron") and not jt(B["tr"].get("columnUsed")) and t["shMax"] > 0 and sp0 > 0 and float(z0(t.get("shp"))) <= 0:
		t["shp"] = JSM.jsround(t["shMax"] * float(ceH["n"])); syncShields(t); B["tr"]["columnUsed"] = 1; treeFx(t, "columnEndures", "the emptied shield refills")   # Maren T3a
	var arm: float = hitArmor(att, w, t)
	if t.get("m3SecArmor") is Dictionary: arm = min(0.8, arm + float(z0(t["m3SecArmor"].get(t["_calledSec"] if jt(t.get("_calledSec")) else SEC_OF_QUAD[quad]))))   # issue 1650 Double-Riveted Seam
	var armor_share := arm * 0.5 if rear else arm
	var hull: float = (through + shieldable) * (1.0 - armor_share)
	hull *= braceMul(t)
	hull *= cmdTaken(t) * guardMul(t)
	if t.get("m3GuardR") != null and B != null and t["m3GuardR"] == B["round"]: hull *= 0.75   # issue 1650 Hardened Restoration
	var esH = treeSkill("escorts")
	if esH != null and att != null and jt(att.get("isSq")) and att["side"] == "enemy" and B != null and B.get("tr") != null and B["tr"].get("escortScreen") == B["round"]: hull *= max(0.0, 1.0 - float(esH["n"]))   # Reyes T3b
	var bellH = treeSkill("bell")
	if bellH != null and t["side"] == "player" and cmdActive("player", "iron") and not jt(B["tr"].get("bellUsed")) and hull > 0:
		B["tr"]["bellUsed"] = 1
		hull = 0.0; treeFx(t, "bell", "the bell takes the blow")   # Maren T2a
	var up = treeSkill("unpaid")
	if up != null and t["side"] == "player" and cmdActive("player", "iron") and t["hp"] < t["maxHp"] / 2.0: treeFx(t, "unpaid", "the wall pays more")   # Thale T3a
	var tr = treeSkill("twiceRestored")
	if tr != null and t["side"] == "player" and cmdActive("player", "iron") and jt(t.get("treeRepaired")): treeFx(t, "twiceRestored", "the twice-restored hull holds")   # Seveth T1b
	var nl = treeSkill("noLayer")
	if nl != null and t["side"] == "player" and cmdActive("player", "iron") and not jt(t.get("treeAbsorbed")) and hull > 0:
		hull = 0.0; t["treeAbsorbed"] = 1; treeFx(t, "noLayer", "the layered plates take the hit")   # Seveth T3a
	var crit = false
	var critAdd = 0
	var ftH = treeSkill("filedTriplicate")
	if ftH != null and att != null and att["side"] == "player" and B != null and B.get("treeFiled") != null and t["id"] == B["treeFiled"]["id"]: critAdd += int(ftH["n"])   # Vorn T1a
	var fbH = treeSkill("filedBefore")
	if fbH != null and att != null and att["side"] == "player" and not jt(att.get("isSq")) and cmdActive("player", "hunt") and z0(att.get("hexMoved")) == 0: critAdd += int(fbH["n"]); treeFx(att, "filedBefore", "the file is ahead of the move")   # Vorn T2b
	var m3Crit = att != null and jt(att.get("m3CritNext"))
	if m3Crit: att.erase("m3CritNext")
	var still_c: float = float(z0(of.get("stillCrit"))) if (att != null and not jt(att.get("isSq")) and z0(att.get("hexMoved")) == 0) else 0.0
	var sq_c: float = float(z0(of.get("sqCrit"))) if (att != null and jt(att.get("isSq"))) else 0.0
	if m3Crit and hull > 0.5: hull *= 1.5 + z0(of.get("critMul")); crit = true; m3Fx(att, "darkKnives", "the knife in the wake always cuts deep")
	elif hull > 0.5 and rnd() * 100.0 < (10.0 if (att != null and att["side"] == "player" and not jt(att.get("isSq")) and (cmdActive("player", "hunt") or jt(att.get("treeHuntCarry"))) and capM3("outShadow")) else 0.0) + z0(w.get("crit")) + (att["crit"] if att != null else 0.0) + (15 if rear else 0) + (z0(of.get("momCrit")) if (att != null and z0(att.get("hexMoved")) >= 3) else 0) + still_c + sq_c + critAdd + riderCrit(att):
		hull *= 1.5 + z0(of.get("critMul")); crit = true
		if still_c > 0.0: boonFx(att, "d_deadlock", "locked crit")
	if crit and critAdd > 0 and att != null and att["side"] == "player":
		if treeSkill("filedBefore") != null: treeFx(att, "filedBefore", "the file is ahead of the move")
		elif treeSkill("filedTriplicate") != null: treeFx(att, "filedTriplicate", "the triplicate tells")
	hull = JSM.jsround(hull)
	var faH = treeSkill("filedArmor")
	if faH != null and hull > 0 and _filed_armor(t): treeFx(t, "filedArmor", "the armor was filed")   # Maren T3b: the cut itself is in cmdTaken
	var scHit = treeSkill("standardCovers")
	if scHit != null and t["side"] == "player" and cmdActive("player", "iron") and hull > 0: treeFx(t, "standardCovers", "the standard covers all")   # Maren capstone 1
	elif scHit != null and t["side"] == "player" and hull > 0 and B.get("cmd") != null and B["cmd"].get("id") == "iron" and B["cmd"].get("round") == B["round"] - 1 and capM3("standardCovers"): m3Fx(t, "standardCovers", "half the line order holds")
	var sbrH = treeSkill("sevenBreach")
	if sbrH != null and crit and att != null and att["side"] == "player" and cmdActive("player", "hunt"):
		var secB = t["_calledSec"] if jt(t.get("_calledSec")) else SEC_OF_QUAD[quad]
		for w2 in t["weapons"]:
			if (secB == "prow" and w2["arc"] == "F") or (secB == "mid" and (w2["arc"] == "P" or w2["arc"] == "S")): w2["off"] = max(z0(w2.get("off")), 2)
		treeFx(t, "sevenBreach", "the breach silences the section")   # Vorn T3b
	var loss := _hull_loss(t, hull, HullSource.GUN)
	hull = loss.hull
	var origin := _combat_source(att, w) if combat_origin.is_empty() else combat_origin
	if hull > 0 and not jt(t.get("isSq")) and not jt(t.get("dead")):
		var li: float = float(z0(of.get("lanceIgnite"))) if w.get("k") == "lance" else 0.0
		var mi: float = float(z0(of.get("momIgnite"))) if (att != null and not jt(att.get("isSq")) and z0(att.get("hexMoved")) >= 3) else 0.0
		var ch = z0(of.get("igniteCh")) + (z0(of.get("broadIgnite")) if (w.get("arc") == "P" or w.get("arc") == "S") else 0) + (z0(of.get("sqIgnite")) if (att != null and jt(att.get("isSq"))) else 0) + li + mi
		if ch > 0 and rnd() < ch:
			var fd = 6 + z0(of.get("fireDmg"))
			var fturns = 2 + z0(of.get("fireLong"))
			if not jt(t["st"].get("fire")) or fd >= z0(t["st"].get("fireDmg")): _combat_status(t, "fire", origin)
			if not (z0(t["st"].get("fire")) > 0):
				var ig_id := "d_burnswarm" if (att != null and jt(att.get("isSq")) and jt(of.get("sqIgnite"))) else ("d_solarlance" if li > 0.0 else ("d_burnrun" if mi > 0.0 else ("d_inferno" if ((w.get("arc") == "P" or w.get("arc") == "S") and jt(of.get("broadIgnite")) and not jt(of.get("igniteCh"))) else "e_kindle")))
				boonFx(t, ig_id, "ignited", -28)
			t["st"]["fire"] = max(z0(t["st"].get("fire")), fturns); t["st"]["fireDmg"] = max(t["st"]["fireDmg"] if jt(t["st"].get("fireDmg")) else 6, fd)
			emit({"t": "burning", "unit": t["id"]})
			_emit_status_apply(t, "fire", int(t["st"]["fire"]), float(t["st"]["fireDmg"]))
	if hull > 0 and not jt(t.get("isSq")) and not jt(t.get("dead")):
		if jt(w.get("ignite")):
			var wfd = 6 + z0(of.get("fireDmg"))
			var wfturns = 2 + z0(of.get("fireLong"))
			if not jt(t["st"].get("fire")) or wfd >= z0(t["st"].get("fireDmg")): _combat_status(t, "fire", origin)
			t["st"]["fire"] = max(z0(t["st"].get("fire")), wfturns); t["st"]["fireDmg"] = max(t["st"]["fireDmg"] if jt(t["st"].get("fireDmg")) else 6, wfd)
			emit({"t": "burning", "unit": t["id"]})
			_emit_status_apply(t, "fire", int(t["st"]["fire"]), float(t["st"]["fireDmg"]))
		if jt(w.get("shred")):
			t["shredded"] = min(0.15, z0(t.get("shredded")) + w["shred"])
			_emit_status_apply(t, "shred", 0, float(t["shredded"]))
		if jt(w.get("acid")):
			t["st"]["acid"] = 2; _combat_status(t, "acid", origin)
			_emit_status_apply(t, "acid", 2, 4.0)
	var was_below_half: bool = t["hp"] < t["maxHp"] / 2.0
	var combat_hit := _take_hull(t, loss, origin, true, shield_applied)
	if jt(of.get("pyre")) and not jt(t.get("isSq")) and (was_below_half or (t["hp"] > 0 and t["hp"] < t["maxHp"] / 2.0)):
		var had_pyre: bool = jt(t.get("pyre"))
		t["pyre"] = true
		if not had_pyre and t["hp"] > 0: _emit_status_apply(t, "pyre", 0, 1.0)
	if att != null: att["dealt"] += hull
	var applied: float = loss.applied
	if (hull > 0 or absorbed > 0) and att != null and att.get("side") == "player" and t["side"] == "enemy" and not jt(t.get("isSq")) and B != null:   # issue 1653 marks: any landed hit, shields or hull
		if rfx("flankmark") > 0 and rear and t.get("flankMark") != B["round"]: t["flankMark"] = B["round"]; flt(t, "Marked", "#f0b35a", -24)
		if rfx("spotter") > 0 and jt(att.get("isSq")) and t.get("spotMark") != B["round"]: t["spotMark"] = B["round"]; flt(t, "Marked", "#f0b35a", -24)
	lastLightCheck(t)
	if hull > 0 and t["side"] == "player" and not jt(t.get("isSq")) and rfx("mirror") > 0 and att != null and not jt(att.get("isSq")) and att["side"] != t["side"] and not jt(att.get("dead")):
		if not jt(t.get("mirrorUsed")):
			t["mirrorUsed"] = 1   # issue 1653 Feedback Lattice Core: the first hull-damaging volley sends half back after the volley
			if not (B.get("mirrorQ") is Array): B["mirrorQ"] = []
			var me := {"t": t, "att": att, "hull": hull}
			B["mirrorQ"].append(me)
			if _volleyDepth > 0: t["_mirrorEntry"] = me
			else: settleMirror()
		elif _volleyDepth > 0 and t.get("_mirrorEntry") is Dictionary and is_same(t["_mirrorEntry"]["att"], att):
			t["_mirrorEntry"]["hull"] = float(t["_mirrorEntry"]["hull"]) + float(hull)
	var hit_weapon := str(w.get("id", "")) if jt(w.get("id")) else str(origin.get("weapon_id", ""))
	var hit_look := str(w.get("trait", "")) if jt(w.get("trait")) else (str(w.get("k", "")) if jt(w.get("k")) else hit_weapon)
	var fully_absorbed: bool = hull <= 0 and (absorbed > 0 or loss.plating > 0 or loss.grown > 0)
	var hit_event := {"t": "hit", "unit": _uid(att), "target": t["id"], "quad": quad, "section": t["_calledSec"] if jt(t.get("_calledSec")) else SEC_OF_QUAD[quad], "shield": JSM.jsround(absorbed * ion), "hull": hull, "crit": crit, "weapon": hit_weapon, "fx_look": hit_look, "absorbed": fully_absorbed}
	# Presentation only: the share stopped by plate, after shields but before brace and other reductions.
	hit_event["armorFraction"] = armor_share if through + shieldable > 0.0 else 0.0
	if not combat_hit.is_empty():
		hit_event["hit_stamp"] = combat_hit["timestamp"]   # presentation joins the fatal record to this exact shot
	if absorbed > 0 and t["shMax"] > 0:
		# Presentation reads this shot's remaining pool, including routing losses and any immediate refill.
		hit_event["shieldFraction"] = float(t["shp"]) / float(t["shMax"])
	if locks_regen:
		hit_event["regenLock"] = true
	emit(hit_event)
	var hard = false
	var hl = treeSkill("hardLight")
	if hl != null and t["side"] == "player" and cmdActive("player", "iron") and not jt(t.get("treeHardUsed")) and t["shMax"] > 0 and sp0 > 0:
		hard = true; t["treeHardUsed"] = 1; treeFx(t, "hardLight", "the shield holds the section")
	var section: String = hit_event["section"]
	if not hard: damageSection(t, section, hull, att)
	# Presentation only. Capture the result of this impact, including any section protection or repair.
	var part = g(t.get("sec"), section)
	if part is Dictionary:
		hit_event["sectionFraction"] = clampf(float(part["hp"]) / maxf(1.0, float(part["max"])), 0.0, 1.0)
	return {"shield": JSM.jsround(absorbed * ion), "hull": hull, "applied": applied, "crit": crit, "combat_event": combat_hit}
# issue 1651: Anuket rider (a ship that landed a rear-arc hit this round) and Mott rider (the Command's extra wings) add crit chance
func riderCrit(att) -> float:
	if att == null or B == null or att.get("side") != "player": return 0.0
	var a = 0.0
	if att.get("riderCritR") != null and att["riderCritR"] == B["round"]: a += riderN("anuket")
	if jt(att.get("isSq")) and jt(att.get("extra")) and riderOn("mott"): a += riderN("mott")
	return a
# An uncalled critical can slow an intact engine. Fleet repairs may spend their whole budget elsewhere.
func _clear_full_engine_crit(u) -> void:
	var eng = u["sec"].get("eng")
	if eng != null and not jt(eng.get("broken")) and eng["hp"] >= eng["max"]:
		u["st"]["engine"] = 0

func repairSection(t, sec, frac) -> bool:
	var s = g(t.get("sec"), sec)
	if s == null: return false
	var amount := JSM.jsround(s["max"] * frac)
	if jt(s.get("broken")): return _mend_section(t, sec, max(1, amount))
	if s["hp"] > 0: return _mend_section(t, sec, s["hp"] + amount)
	return false

# Every repair writes its target HP here. Only a rebuild restores the section's lost systems.
func _mend_section(t, sec, target_hp: float) -> bool:
	if jt(t.get("burning")): return false
	var s: Dictionary = t["sec"][sec]
	s["hp"] = min(s["max"], target_hp)
	if not jt(s.get("broken")):
		if sec == "eng": _clear_full_engine_crit(t)
		return false
	s["broken"] = false
	if sec == "prow":
		for w in t["weapons"]:
			if w["arc"] == "F" and ge(w.get("off"), 99): w["off"] = 0
	if sec == "mid":
		for w in t["weapons"]:
			if (w["arc"] == "P" or w["arc"] == "S") and ge(w.get("off"), 99): w["off"] = 0
		if t["shMax"] > 0 and t["st"]["shieldOff"] >= 99: t["st"]["shieldOff"] = 0
	if sec == "eng":
		t["st"]["engine"] = 0
		if jt(t.get("secSave")):
			t["turns"] = t["secSave"]["turns"]; t["ev"] = t["secSave"]["ev"]; t["secSave"] = null
	return true
func _rider_patch(u) -> Variant:   # issue 1651 Vesh rider: the worst section, broken or not, is patched in full. Returns its name, or null
	if not jt(u.get("sec")): return null
	var worst = null; var low = 1.0
	for k in _sorted_keys(u["sec"]):
		var s = u["sec"][k]; var share = 0.0 if jt(s.get("broken")) else float(s["hp"]) / max(1.0, float(s["max"]))
		if share < low: low = share; worst = k
	if worst != null: repairSection(u, worst, 1.0); riderFx(u, "Section patched")
	return worst
# Issue 4567: one ship's whole section repair (the same share of all its sections) goes to the most damaged one first, broken
# or not, and what is left over goes to the next, so the ship never mends less than an even spread would. A middle section
# that carries no flank gun and no shield waits until last. Returns the sections it mended.
func _mend_worst_first(u, share: float) -> Array:
	if jt(u.get("burning")) or share <= 0.0: return []
	var out := []; var pool := 0.0; var order := _sorted_keys(u["sec"])
	for k in order: pool += float(u["sec"][k]["max"]) * share
	var rank := func(k) -> float:
		var s = u["sec"][k]
		var idle: bool = k == "mid" and u["shMax"] <= 0 and not u["weapons"].any(func(w): return w["arc"] == "P" or w["arc"] == "S")
		return (2.0 if idle else 0.0) + (0.0 if jt(s.get("broken")) else float(s["hp"]) / float(s["max"]))
	JSM.ssort(order, func(a, b): return rank.call(a) - rank.call(b))
	for k in order:
		var s = u["sec"][k]; var had := 0.0 if jt(s.get("broken")) else float(s["hp"]); var give := minf(float(s["max"]) - had, pool)
		if give <= 0.0: continue
		pool -= give; repairSection(u, k, give / float(s["max"]))
		if float(s["hp"]) > had: out.append(k)   # a leftover under half a point mends nothing
	_clear_full_engine_crit(u)
	return out
func _regrow_sections(u, healed) -> void:
	if jt(u.get("burning")) or healed <= 0 or not (u.get("sec") is Dictionary): return
	# Overflow damages the hull independently. Spend only this heal, restoring disabled systems first.
	for broken in [true, false]:
		for k in u["sec"]:
			if healed <= 0: break
			var s = u["sec"][k]
			if jt(s.get("broken")) != broken: continue
			var add = min(healed, s["max"] - s["hp"])
			if add <= 0: continue
			if broken: repairSection(u, k, float(add) / s["max"])
			else: _mend_section(u, k, s["hp"] + add)
			healed -= add
	_clear_full_engine_crit(u)

func damageSection(t, sec, dmg, by) -> void:
	if not jt(t.get("sec")) or not jt(t["sec"].get(sec)) or dmg <= 0: return
	var s = t["sec"][sec]
	if jt(s.get("treeLock")): s["hp"] = max(1, s["hp"] - dmg); return   # Mending capstone 2: a restored section cannot be destroyed again
	if s["hp"] <= 0: return
	s["hp"] = max(0, s["hp"] - dmg)
	if s["hp"] > 0 or jt(s.get("broken")): return
	var nb = treeSkill("nothingBroken")
	if nb != null and t["side"] == "player" and not jt(t.get("burning")) and z0(B["tr"].get("nothingSaved")) < (2 if capM3("nothingBroken") else 1):   # issue 1650 Scrap Never Quits: twice
		B["tr"]["nothingSaved"] = z0(B["tr"].get("nothingSaved")) + 1
		_mend_section(t, sec, s["max"])
		treeFx(t, "nothingBroken", "the weld holds")   # Vesh capstone 2
		if B["tr"]["nothingSaved"] == 2: m3Fx(t, "nothingBroken", "the weld holds a second time")
		return
	s["broken"] = true
	emit({"t": "section_down", "unit": t["id"], "section": sec})
	if sec == "prow":
		for w in t["weapons"]:
			if w["arc"] == "F": w["off"] = 999
	if sec == "mid":
		for w in t["weapons"]:
			if w["arc"] == "P" or w["arc"] == "S": w["off"] = 999
		if t["shMax"] > 0:
			var shM = float(z0(t.get("shp"))); t["st"]["shieldOff"] = 999; t["shp"] = 0; syncShields(t); shieldDrained(t, shM)   # issue 1481
	if sec == "eng":
		t["secSave"] = {"turns": t["turns"], "ev": t["ev"]}; t["st"]["engine"] = max(0, t["speed"] - 1); t["turns"] = min(t["turns"], 1); t["ev"] = 0
	flt(t, String(SEC_NAME[sec]).substr(0, 1).to_upper() + String(SEC_NAME[sec]).substr(1) + " destroyed", "#f0b35a", -36)
	logm(String(t["name"]) + ": " + String(SEC_NAME[sec]) + " destroyed. " + ("Forward weapons silenced." if sec == "prow" else ("Flank guns and shield generator gone." if sec == "mid" else "Engines crippled.")), pe(t))

# A critical starts a plain six-damage fire. A stronger fire keeps its source.
func _critical_fire(t, origin: Dictionary) -> String:
	if not origin.is_empty() and (not jt(t["st"].get("fire")) or 6 >= z0(t["st"].get("fireDmg"))):
		_combat_status(t, "fire", origin)
	t["st"]["fire"] = max(z0(t["st"].get("fire")), 2)
	_emit_status_apply(t, "fire", int(t["st"]["fire"]), float(t["st"]["fireDmg"] if jt(t["st"].get("fireDmg")) else 6))
	return "Fire on deck"

func systemDamage(t, forced = null, origin: Dictionary = {}) -> Variant:
	if jt(t.get("isSq")) or jt(t.get("dead")): return null
	var mp = {"engines": "engine", "shields": "shields", "weapons": "weapon", "eng": "engine", "mid": "shields", "prow": "weapon"}
	var r = mp[forced] if jt(forced) and mp.has(forced) else pick(["engine", "shields", "weapon", "fire"])
	if r == "shields" and not (t["shMax"] > 0): r = "fire"
	if r == "weapon" and t["weapons"].size() == 0: r = "fire"
	if r == "weapon" and jt(forced):
		var live = []
		for w in t["weapons"]:
			if eqn(w.get("off"), 0): live.append(w)
		JSM.ssort(live, func(a, b): return b["dmg"] * b["shots"] - a["dmg"] * a["shots"])
		if live.size() > 0:
			live[0]["off"] = 2; return tv(live[0].get("n")) + " knocked out"
	if r == "engine":
		t["st"]["engine"] = min(t["speed"] - 1, t["st"]["engine"] + 1); return "Engines hit"
	if r == "shields" and t["shMax"] > 0 and z0(t["st"].get("shieldOff")) < 99:
		t["st"]["shieldOff"] = max(z0(t["st"].get("shieldOff")), 2); return "Shield generator down"
	if r == "weapon":
		var ws = []
		for w in t["weapons"]:
			if z0(w.get("off")) < 99: ws.append(w)
		if ws.size() > 0:
			var w = pick(ws); w["off"] = max(z0(w.get("off")), 2); return tv(w.get("n")) + " knocked out"   # B-20: a refit has no name ("undefined knocked out")
	return _critical_fire(t, origin)

func shotOk(u, w, t) -> bool: return canFire(u, w, t) or treeSecondVolleyOK(u, w, t)   # would fireWeapon take this shot as an order
func fireWeapon(u, wi: int, t, opts: Dictionary = {}) -> bool:
	if not inThisBattle(u): return false
	undoSpend()
	var live = liveFrom(null)
	var w = u["weapons"][wi]; var svArc = false
	if not jt(opts.get("intercept")) and not canFire(u, w, t, jt(opts.get("allowBraced"))):
		if jt(opts.get("forceArc")) and treeArcLegal(u, w, t): svArc = true
		elif jt(opts.get("forceRange")) and treeRangeLegal(u, w, t): svArc = true
		elif treeSecondVolleyOK(u, w, t):
			svArc = true; B["tr"]["secondVolleyUsed"] = 1; treeFx(u, "secondVolley", "one more synced ship fires out of arc")
		else: return false
	var keep = [w.get("fired"), w.get("cdLeft"), u.get("sureUsed"), _postFireState(u)]; var b0 = B   # get(): B-20 refits lack fired and cdLeft
	if not jt(opts.get("intercept")):
		w["fired"] = true
		if jt(w.get("cd")): w["cdLeft"] = w["cd"]
		if u["side"] == "player" and not jt(u.get("isSq")):
			u["sureUsed"] = z0(u.get("sureUsed")) + 1; u["treeHasFired"] = 1; u["treeRoundFired"] = 1
	if jt(B.get("usage")) and u["side"] == "player" and not jt(opts.get("intercept")) and not jt(u.get("isSq")):
		var k = ARC_USAGE_KEY[w["arc"]] if ARC_USAGE_KEY.has(w["arc"]) else str(w["arc"])
		B["usage"]["fire"][k] = z0(B["usage"]["fire"].get(k)) + 1
		if jt(opts.get("called")): B["usage"]["aim"] = B["usage"]["aim"] + 1
	if jt(B.get("usage")) and u["side"] == "player" and not jt(opts.get("intercept")):
		if B["usage"].get("kind") == null: B["usage"]["kind"] = {}
		var kk = "sq" if jt(u.get("isSq")) else w["k"]; B["usage"]["kind"][kk] = z0(B["usage"]["kind"].get(kk)) + 1
		if jt(w.get("ion")): B["usage"]["ion"] = z0(B["usage"].get("ion")) + 1
	if not jt(opts.get("intercept")) and not jt(u.get("isSq")) and w["k"] != "flak":
		# Issue 4572: damage paid for holding still costs the slip. One hex is left, short of the two that hide a Glasswright.
		var held: bool = canFade(u) and (_still_pct(u, w) > 0.0 or _still_relic(u) > 0.0)
		if not jt(u.get("postFire")):
			u["postFire"] = true
			u["postMp"] = (u["mp"] if treeFullFade(u) else floor(u["mp"] * 0.5)) if canFade(u) else 0
			if treeFullFade(u) and not held: treeFx(u, "splitThree", "the light splits three ways")
		if held:
			if u.get("stillMp") == null: u["stillMp"] = 1.0 + z0(u.get("claimMp"))   # issue 5051: Claim surge won before this shot is not part of the slip it costs
			u["postMp"] = _limitPostMp(u, z0(u.get("postMp")))
	if not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")) and (u.get("ab") == "launch" or z0(u.get("hangar")) > 0): B["tr"]["carrierLast"][u["id"]] = t["id"]   # Tamsa T1a
	if not jt(opts.get("intercept")) and torpSalvo(w, u):   # R364: torpedoes fire now
		var ST = torpSalvoOf(u, w, t, opts, keep)
		if u["side"] == "player" and not jt(u.get("isSq")) and cmdActive("player", "hunt") and treeSkill("torpFirst") != null: ST["first"] = 1; treeFx(u, "torpFirst", "the torpedoes run true")   # Malek T2a: +10 to hit in the salvo round
		var rT = torpImpact(ST, wi, w, live, keep, b0)
		if rT and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive("player", "hunt"):
			if not jt(opts.get("half")) and treeSkill("salvoEnd") != null and not jt(u.get("treeSalvoUsed")):
				u["treeSalvoUsed"] = 1; var t2 = null; var bv = 0.0
				for e in alive("enemy"):
					if is_same(e, t) or jt(e.get("isSq")) or jt(e.get("dead")): continue
					var vv = 0.0
					for w2 in u["weapons"]:
						if w2["k"] != "torp" or jt(w2.get("off")): continue
						if hdist(u, e) <= w2["r"] and los(u, e) and inArc(u, e, w2["arc"]): vv += w2["dmg"] * w2["shots"]
					if vv > 0 and capM3("salvoEnd") and shieldQuad(e, u) == 2: vv *= 2.0   # issue 1650 Through the Stern Plates: a stern shot is worth twice
					if vv > bv: bv = vv; t2 = e
				if t2 == null:
					for e0 in alive("enemy"):
						if not jt(e0.get("isSq")) and not jt(e0.get("dead")) and is_same(e0, t): t2 = e0; break
				if t2 == null:
					for e2 in alive("enemy"):
						if not jt(e2.get("isSq")) and not jt(e2.get("dead")): t2 = e2; break
				if t2 != null:
					var wiT = -1
					for iT in range(u["weapons"].size()):
						if u["weapons"][iT]["k"] == "torp" and not jt(u["weapons"][iT].get("off")): wiT = iT; break
					var rearT = capM3("salvoEnd") and shieldQuad(t2, u) == 2   # issue 1650 Through the Stern Plates
					if wiT >= 0 and treeExtraShot(u, wiT, t2, {"half": not rearT}):
						if rearT: m3Fx(u, "salvoEnd", "the second torpedo strikes the stern at full damage")
						treeFx(u, "salvoEnd", "the salvo has no end")   # Malek capstone 1
		if rT and live.call() and not jt(opts.get("bonus")):
			autoReloadTorpedoes(u)
		return rT
	if not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")):
		var smF = treeSkill("smileCut")
		if smF != null and cmdActive("player", "hunt") and not jt(B["tr"].get("smileUsed")): B["tr"]["smileUsed"] = 1; u["treeSmile"] = 1   # Sable T3a
	var noFlak = jt(u.get("isSq")) and u["side"] == "player" and riderOn("aelith")   # issue 1651 Aelith rider: wings ignore flak this round
	if noFlak and not jt(opts.get("intercept")) and not jt(t.get("isSq")) and alive(t["side"]).any(func(d): return not jt(d.get("isSq")) and d["intercepts"] > 0): riderFxOnce(u, "Flak evaded")
	if jt(u.get("isSq")) and not jt(t.get("isSq")) and not jt(opts.get("intercept")) and not noFlak:
		for d in alive(t["side"]):
			if jt(d.get("isSq")) or d["intercepts"] <= 0: continue
			if d.get("m3PdOff") != null and d["m3PdOff"] == B["round"]: continue   # issue 1650 Suppressed Escort Fire
			if u["side"] == "player" and treeFlakBlind(d):
				treeFx(d, "flakSkip", "point defense tracks wide"); continue
			var fcF = treeSkill("flightCast")
			if fcF != null and u["side"] == "player" and cmdActive("player", "scramble") and jt(u.get("isSq")) and jt(u.get("extra")) and is_same(d, t): treeFx(d, "flightCast", "the flak cannot see the strike"); continue   # Tamsa capstone 1
			var fi = -1
			for k in range(d["weapons"].size()):
				if d["weapons"][k]["k"] == "flak" and eqn(d["weapons"][k].get("off"), 0):
					fi = k; break
			if fi < 0: continue
			if hdist(d, u) > d["weapons"][fi]["r"]: continue
			d["intercepts"] = d["intercepts"] - 1
			fireWeapon(d, fi, u, {"intercept": true})
			if jt(u.get("dead")): return true
	if not jt(opts.get("intercept")) and u["side"] == "enemy" and t["side"] == "player" and not jt(t.get("isSq")):
		var fsF = treeSkill("firstScar")
		if fsF != null and B.get("tr") != null and not jt(B["tr"].get("firstScarUsed")):
			var fgF = null
			for x in B["units"]:
				if jt(x.get("pflag")) and not jt(x.get("dead")) and not jt(x.get("treeOff")): fgF = x; break
			if fgF != null and not is_same(fgF, t) and hdist(fgF, t) == 1: t = fgF; B["tr"]["firstScarUsed"] = 1; treeFx(fgF, "firstScar", "the flagship takes the first scar")   # Hullbreakers shared C1a
	var quad = shieldQuad(t, u); var shBefore = float(z0(t.get("shp")))   # pool before the volley: a break means the pool emptied, on every side at once (R246)
	var res = {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
	var called = opts["called"] if jt(opts.get("called")) and not jt(t.get("isSq")) and not jt(opts.get("intercept")) else null
	var su = u.get("sureUsed")
	if not jt(opts.get("intercept")): u["sureUsed"] = keep[2]
	var treePen = 0.0
	if not jt(opts.get("intercept")) and u["side"] == "enemy" and t["side"] == "player":
		var feF = treeSkill("fleetElsewhere")
		var feAgain = feF != null and jt(B["tr"].get("fleetElsewhere")) and B["round"] >= 3 and capM3("fleetElsewhere") and not jt(m3S().get("fe2"))
		if feF != null and (not jt(B["tr"].get("fleetElsewhere")) or feAgain):
			B["tr"]["fleetElsewhere"] = 1
			if feAgain: m3S()["fe2"] = 1; m3Fx(t, "fleetElsewhere", "the fleet is elsewhere again")   # issue 1650 Mastery III
			for xFE in alive("player"):
				if jt(xFE.get("isSq")): continue
				_grantSlip(xFE, treeAddVal(xFE, "speed", feF["n"])); xFE["treeFreeTurn"] = 1
			treeFx(treeFlagUnit() if treeFlagUnit() != null else t, "fleetElsewhere", "the fleet is elsewhere")   # Vell capstone 1
		var saF = treeSkill("silentArchive")
		if saF != null and not jt(t.get("isSq")) and cmdActive("player", "hunt") and not inArc(u, t, "F"): treeFx(t, "silentArchive", "the archive hides the ship")   # Ostrel T3b
		B["tr"]["targeted"][t["id"]] = 1
		if B["tr"].get("firstLight") == null:
			var f1 = treeSkill("firstLight")
			if f1 != null:
				B["tr"]["firstLight"] = u["id"]; var fg = null
				for x in B["units"]:
					if jt(x.get("pflag")) and not jt(x.get("dead")): fg = x; break
				treeFx(fg if fg != null else t, "firstLight", str(u["name"]) + " is recorded")
		var wi2 = treeSkill("twoImages")
		if wi2 != null and cmdActive("player", "surge") and not jt(B["tr"]["enemyShots"].get(t["id"])):
			B["tr"]["enemyShots"][t["id"]] = 1; treePen += float(wi2["n"]); treeFx(t, "twoImages", "the image takes the shot")
		if u.get("m3WardR") != null and u["m3WardR"] != B["round"]: u["treeAimDebuff"] = 0; u.erase("m3WardR")
		if z0(u.get("treeAimDebuff")) > 0:
			treePen += z0(u["treeAimDebuff"]); treeFx(t, "wardGlass", "the ward reflects the aim")
			if capM3("wardGlass"): u["m3WardR"] = B["round"]; m3Fx(t, "wardGlass", "the glare lasts all round")   # issue 1650 Mastery III
			else: u["treeAimDebuff"] = 0
	var starAim = 0.0
	var stS = treeSkill("starlings")
	if stS != null and not jt(opts.get("intercept")) and u["side"] == "player" and jt(u.get("isSq")) and jt(u.get("extra")):
		if B["tr"].get("wingTgt") == null: B["tr"]["wingTgt"] = {}
		var arrST = B["tr"]["wingTgt"].get(t["id"]) if B["tr"]["wingTgt"].get(t["id"]) is Array else []
		for idST in arrST:
			if idST != u["id"]: starAim = treeAddVal(u, "aim", stS["n"]); break
		if not arrST.has(u["id"]): arrST.append(u["id"])
		B["tr"]["wingTgt"][t["id"]] = arrST   # Tamsa T2b
	var hc = hitChance(u, w, t, jt(opts.get("intercept")))
	if u["side"] == "player" and not jt(u.get("isSq")) and B.get("treeRazorPrey") != null and B["treeRazorPrey"]["r"] == B["round"] and B["treeRazorPrey"]["id"] == t["id"] and hdist(u, t) == 1 and capM3("preyEveryMouth"): m3Fx(u, "preyEveryMouth", "the pack bites the prey for +15%")
	if treePen > 0: hc = max(5.0, hc - treePen)
	if starAim > 0: hc = min(95.0, hc + starAim); treeFx(u, "starlings", "the starlings form up")
	hc = _direct_aim(u, hc, true)
	if not jt(opts.get("intercept")) and u.get("treeScent") != null and u["side"] == "player" and not jt(u.get("isSq")):
		if treeScentAim(u, t) > 0: treeFx(u, "scentDark", "thermal track locks onto a fresh target")
		u["treeScent"] = null   # Razormaw T2b: spent on the next shot
	var rlF = treeSkill("roles")
	if rlF != null and not jt(opts.get("intercept")):
		if treeRole(u) == "strike": treeFx(u, "roles", "strike: +10 aim")
		elif u["side"] == "enemy" and treeRole(t) == "screen": treeFx(t, "roles", "screen: +10 evasion")   # Chorus shared B1a
	var eg = treeSkill("everyGun")
	if eg != null and jt(u.get("treeAimPlus")):
		hc = min(95.0, hc + float(u["treeAimPlus"])); treeFx(u, "everyGun", "a shared solution"); u["treeAimPlus"] = 0   # Vex T3a
	var bb2 = treeSkill("breathBite")
	if bb2 != null and not jt(opts.get("intercept")) and u["side"] == "enemy" and cmdActive("player", "surge"):
		var adj2 = 0
		for x in alive("player"):
			if not jt(x.get("isSq")) and hdist(x, u) == 1: adj2 += 1
		if adj2 >= 2: treeFx(t, "breathBite", "the throat has no room")   # Razormaw T3b
	var td2 = treeSkill("throatDeep")
	if td2 != null and not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")):
		var fg2 = null
		for x in B["units"]:
			if jt(x.get("pflag")) and not jt(x.get("dead")) and not jt(x.get("treeOff")): fg2 = x; break
		if fg2 != null and hdist(u, fg2) <= 2: treeFx(u, "throatDeep", "core heat guides the volley")   # Chorus shared C1b
	var wg = treeSkill("wardGlass")
	if not jt(opts.get("intercept")) and u["side"] == "enemy" and t["side"] == "player" and cmdActive("player", "iron") and wg != null and not jt(u.get("treeWardOnce")):
		u["treeWardOnce"] = 1; u["treeAimDebuff"] = float(wg["n"])
	if not jt(opts.get("intercept")) and u["side"] == "enemy" and t["side"] == "player" and not jt(t.get("isSq")):
		var ew = treeEscortWing(t)
		if ew != null: t = ew; treeFx(ew, "escortName", "the escort takes the hit")   # H16 Ashgrove T1a
	u["sureUsed"] = su   # the rangefinder relic reads the count from before this shot
	if not jt(opts.get("intercept")) and not jt(u.get("isSq")):
		fstat(u["fac"], "shots")
		if syncOn(u, t): fstat(u["fac"], "syncShots")
	if called != null and not calledOk(t, called): called = null   # another gun may have broken it, or an escort may have taken the hit
	if called != null: hc = max(5.0, hc - calledAim())   # issue 2033: a called shot trades aim for the chosen section
	var shots = []
	for i in range(int(w["shots"])): shots.append(rnd() * 100.0 < hc)
	if capM3("flightCast") and not jt(opts.get("intercept")) and u["side"] == "player" and jt(u.get("isSq")) and t["side"] == "enemy" and not jt(m3S().get("flight")):
		m3S()["flight"] = 1; u["m3Pierce"] = 1
		for i in range(shots.size()): shots[i] = true
		m3Fx(u, "flightCast", "the first strike cannot miss")   # issue 1650 Mastery III
	if not jt(opts.get("intercept")) and w["k"] == "battery" and t["side"] != u["side"] and riderVolley("kassar", u) and shots.size() > 0:
		for i in range(shots.size()): shots[i] = true
		riderFxOnce(u, "Sure shot")   # issue 1651 Kassar rider: battery shots in the free volley cannot miss
	var fh = treeSkill("falseHulls"); var decoy := false
	if not jt(opts.get("intercept")) and u["side"] == "enemy" and fh != null and cmdActive("player", "surge") and z0(B["tr"].get("falseHulls")) < float(fh["n"]):
		B["tr"]["falseHulls"] = z0(B["tr"].get("falseHulls")) + 1
		for i in range(shots.size()): shots[i] = false
		decoy = true; treeFx(u, "falseHulls", "the attack is wasted on a false image")
	rocketDefense(w, t, shots, res)
	var sr = treeSkill("standardReroll")
	if sr != null and not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")) and not jt(B["tr"].get("standardUsed")):
		var sf = null
		for x in B["units"]:
			if jt(x.get("pflag")) and not jt(x.get("dead")) and not jt(x.get("treeOff")): sf = x; break
		if sf != null and hdist(u, sf) <= 2:
			var mi = -1
			for i in range(shots.size()):
				if not jt(shots[i]): mi = i; break
			if mi >= 0:
				shots[mi] = rnd() * 100.0 < hc; B["tr"]["standardUsed"] = 1; treeFx(u, "standardReroll", "the standard rerolls a miss")   # Vex shared C1b
	var halfShot = -1
	if treeSkill("frameZero") != null and not jt(opts.get("intercept")) and u["side"] == "player" and jt(u.get("pflag")) and not jt(B["tr"].get("frameZeroUsed")):
		var mi2 = -1
		for i in range(shots.size()):
			if not jt(shots[i]): mi2 = i; break
		if mi2 >= 0:
			B["tr"]["frameZeroUsed"] = 1; shots[mi2] = rnd() * 100.0 < hc
			if jt(shots[mi2]): halfShot = mi2
			treeFx(u, "frameZero", "the frame zero shot is recorded")   # Eclipse shared C1b
	if not decoy and not jt(opts.get("intercept")) and t["side"] != u["side"] and foldMiss(t, shots): halfShot = -1   # issue 1649: Fold skip
	emit({"t": "fire", "unit": u["id"], "weapon": wi, "weapon_id": w["id"], "kind": w["k"], "arc": w["arc"], "name": w.get("n"), "target": t["id"], "shots": shots.duplicate(), "pd": z0(res.get("pd")), "pd_by_shot": res.get("pd_by_shot", {}), "quad": quad, "hc": hc, "blocked": blockedFor(u, w)}); hook("fire", u)
	if B != null: B["prog"] = z0(B.get("prog")) + 1
	if not live.call():
		if not jt(opts.get("intercept")) and is_same(B, b0):
			w["fired"] = keep[0]; w["cdLeft"] = keep[1]; u["sureUsed"] = keep[2]; _restorePostFire(u, keep[3])
		return false
	if not jt(opts.get("intercept")): syncMarkShot(u, t)
	if u.has("m3Deep") and not jt(opts.get("intercept")): u.erase("m3Deep")   # issue 1650 Unseen Copy ends when it fires
	if not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")) and capM3("oneOrder"): u["m3LastTgt"] = t["id"]   # issue 1650
	if not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("pflag")) and not jt(u.get("isSq")): B["tr"]["indexTarget"] = {"id": t["id"], "r": B["round"]}   # Eclipse shared C1a
	var preSSid = B["tr"].get("strikeSpeedId")
	var landed = landVolley(u, w, t, {"quad": quad, "shBefore": shBefore, "shots": shots, "called": called, "res": res, "intercept": jt(opts.get("intercept")), "half": jt(opts.get("half")), "halfShot": halfShot})
	if u.has("spillReady") and not jt(opts.get("intercept")): u.erase("spillReady")   # issue 1653: the surge is spent on this attack
	if u.has("m3Pierce"): u.erase("m3Pierce")
	if landed and not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")) and B["tr"].get("strikeSpeedId") == preSSid:
		B["tr"]["strikeSpeed"] = u["speed"]; B["tr"]["strikeSpeedId"] = u["id"]   # Vorn T1b: the last ship that fired this round (a nested extra shot stays the last)
	if landed and not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")) and inSync(u): treeSecondVolleyAuto(u, t)   # Kassar T1b
	if landed and not jt(opts.get("intercept")): _wall_on_break(t, u, shBefore)
	if landed and not jt(opts.get("intercept")) and u["side"] == "player" and jt(u.get("pflag")) and not jt(B["tr"].get("ledgerUsed")):
		var fl = treeSkill("flagshipLedger")
		if fl != null:
			for other in caps("player"):
				if is_same(other, u) or not jt(other.get("treeHasFired")): continue
				var lwi = -1; var lightest = INF; var best = null
				for i in range(other["weapons"].size()):
					var lw = other["weapons"][i]; var weight = lw["dmg"] * lw["shots"]
					if weight >= lightest: continue
					var target = null; var score = -INF
					for foe in alive("enemy"):
						if not _can_bonus_shot(other, lw, foe): continue
						var estimate = expectedVs(other, lw, foe); var value = estimate["hull"] + estimate["shield"] * 0.3
						if value > score: score = value; target = foe
					if target != null: lwi = i; lightest = weight; best = target
				if lwi < 0: continue
				B["tr"]["ledgerUsed"] = 1
				if treeExtraShot(other, lwi, best, {"half": true}):
					treeFx(u, "flagshipLedger", "the flagship calls the follow-up")
					break
				B["tr"]["ledgerUsed"] = 0
	if not jt(opts.get("intercept")) and u["side"] == "player" and not jt(u.get("isSq")) and not capM3("throatRed"): u["treeRedFirst"] = 0   # Razormaw capstone 1: the first shot spends it (issue 1650 Red Tide Lingers: every shot that round)
	if landed and not jt(opts.get("intercept")) and u["side"] == "player":
		if barrageAim(u, t) > 0: treeFx(u, "closeBarrage", "close-range barrage")
	return landed
# issue 1653: a Feedback Lattice reflect waits for the whole volley, then lands once, never a kill, bosses at most 10%
var _volleyDepth := 0
func settleMirror() -> void:
	if B == null or not (B.get("mirrorQ") is Array): return
	var q: Array = B["mirrorQ"]; B.erase("mirrorQ")
	for e in q:
		var t = e["t"]; var att = e["att"]
		t.erase("_mirrorEntry")
		if jt(att.get("ghost")):   # a torpedo hits through a copy of its launcher: reflect onto the live ship (Artoo on PR 1744)
			for x in B["units"]:
				if x["id"] == att["id"]: att = x; break
		if jt(att.get("dead")) or att["hp"] <= 0: continue
		var back = JSM.jsround(e["hull"] * rfx("mirror"))
		if jt(att.get("boss")): back = min(back, JSM.jsround(att["maxHp"] * 0.1))
		var loss := _hull_loss(att, back, HullSource.NONLETHAL)
		back = loss.hull + loss.plating + loss.grown
		if back > 0:
			_take_hull(att, loss, _combat_source(t, {"id": "mirror", "n": str(RELICS["mirror"]["n"])})); flt(att, "Reflected", "#ffe0a8", -24)
			emit_structured({"t": "reflect", "unit": att["id"], "from": t["id"], "kind": "mirror", "hull": loss.hull, "hp": att["hp"]})
			logm(String(t["name"]) + " reflects " + ns(back) + " hull back to " + String(att["name"]) + ".", "p")
func landVolley(u, w, t, o) -> bool:
	_volleyDepth += 1
	var r := _landVolley_raw(u, w, t, o)
	_volleyDepth -= 1
	if _volleyDepth == 0:
		settleMirror()
		_flush_volley_extra()
	return r
func _landVolley_raw(u, w, t, o) -> bool: # the shots of one weapon land (direct fire and torpedo impact)
	var quad = o["quad"]; var shots = o["shots"]; var called = o["called"]; var res = o["res"]; var shBefore = o["shBefore"]
	var evMark := events.size()   # issue 1481: a mid-section loss inside this volley already sends its own break
	if called != null:
		u["crit"] = u["crit"] + calledCrit(); t["_calledSec"] = called   # issue 2033: the called-shot crit bonus lives in TB.CALLED_SHOT
	var hiL = 0
	var fatal := {}
	var applied := 0.0   # issue 4397: the hull this volley really took, overkill left out
	var origin := _combat_source(o["by"] if o.get("by") != null else u, w)
	var bf_kill := []   # ships an Arc Flash in this volley left with no hull
	var held := _end_hold
	var knives_hit := false; var private_hit := false   # issue 4567: these two capstones cover the whole volley, so both are spent after its last shot
	for h in shots:
		var shotIdx = hiL; hiL += 1
		if jt(t.get("dead")): break
		if not h:
			res.misses += 1; continue
		res.hits += 1
		var lfx = treeSkill("longFocus")
		if lfx != null and u["side"] == "player" and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and not jt(u.get("isSq")) and hdist(u, t) > float(w["r"]) / 2.0: treeFx(t, "longFocus", "the long focus bites")
		var iafx = treeSkill("inheritedAim")
		if iafx != null and u["side"] == "player" and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and not jt(u.get("isSq")) and z0(u.get("hexMoved")) == 0: treeFx(t, "inheritedAim", "the inherited aim holds")
		var npfx = treeSkill("namedPrey")
		if npfx != null and B != null and B.get("treeNamedPrey") != null and B["treeNamedPrey"]["r"] == B["round"] and u["side"] == "player" and t["id"] == B["treeNamedPrey"]["id"]: treeFx(t, "namedPrey", "the named prey falls")
		if npfx != null and B != null and B.get("treeNamedPrey") != null and B["treeNamedPrey"]["r"] == B["round"] - 1 and u["side"] == "player" and t["id"] == B["treeNamedPrey"]["id"] and capM3("namedPrey"): m3Fx(t, "namedPrey", "the debt carries forward")
		var bf = treeSkill("burnFlaw")
		if u["side"] == "player" and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and (bf != null or treeHas("flawForever")):
			var n3 = z0(B["tr"]["volleyHits"].get(t["id"])) + 1; B["tr"]["volleyHits"][t["id"]] = n3
			if bf != null:
				if n3 >= 3: t["_treePierce"] = 1
				treeFx(t, "burnFlaw", "the third hit passes the shields" if n3 >= 3 else "hits stack")
		var ncF = treeSkill("noonChoice")
		if ncF != null and u["side"] == "player" and not jt(u.get("isSq")) and jt(B.get("treeNoon")) and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]: treeFx(u, "noonChoice", "the noon is chosen")   # Umbra T1b
		var efF = treeSkill("everyFrame")
		if efF != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and z0(u.get("hexMoved")) == 0: treeFx(u, "everyFrame", "every frame fires at noon")   # Umbra T3b
		var csF = treeSkill("coronaShadow")
		if csF != null and u["side"] == "player" and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]: treeFx(u, "coronaShadow", "the noon throws no shadow")   # Umbra T3a
		var fiF = treeSkill("flagshipIndex")
		if fiF != null and u["side"] == "player" and jt(u.get("pflag")) and B["tr"].get("indexTarget") != null and t["id"] == B["tr"]["indexTarget"]["id"]: treeFx(u, "flagshipIndex", "the index is copied")   # Eclipse shared C1a
		var ucF = treeSkill("uncopiedTarget")
		if ucF != null and u["side"] == "player" and cmdActive(u["side"], "hunt") and not jt(t.get("treeHitBattle")): treeFx(u, "uncopiedTarget", "the uncopied target is found")   # Ostrel T2b
		var rd2 = treeSkill("runDown")
		if rd2 != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge") and float(t["speed"]) < float(u["speed"]): treeFx(t, "runDown", "the slowest are run down")   # Razormaw T1a
		var as2 = treeSkill("acidSeams")
		if as2 != null and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player" and u["side"] == "player" and t["side"] == "enemy" and t["hp"] < t["maxHp"] / 2.0: treeFx(t, "acidSeams", "the acid finds the seams")   # Voice T3a
		var pcL = treeSkill("packCloses")
		if pcL != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge"):
			for x in alive("player"):
				if x != u and not jt(x.get("isSq")) and hdist(x, u) == 1: treeFx(u, "packCloses", "the pack closes"); break   # Grax T2a
		var pgL = treeSkill("patchGuns")
		if pgL != null and u["side"] == "player" and not jt(u.get("isSq")) and jt(u.get("treeAimGuns")): treeFx(u, "patchGuns", "the patched guns find the mark")   # Vesh T1b
		var psL = treeSkill("preyScent")
		if psL != null and u["side"] == "player" and not jt(u.get("isSq")) and B.get("tr") != null and B["tr"].get("scent") == t.get("id"): treeFx(u, "preyScent", "priority target thermal-locked")   # Hullbreakers shared B1a
		var rBL = treeSkill("runBigger")
		if rBL != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge") and u.get("treeBigStart") != null and B.get("tr") != null and B["tr"].get("bigId") != null:
			var bigL = null
			for x in B["units"]:
				if x["id"] == B["tr"]["bigId"] and not jt(x.get("dead")): bigL = x; break
			if bigL != null and z0(u.get("hexMoved")) > 0 and hdist(u, bigL) < float(u["treeBigStart"]): treeFx(u, "runBigger", "closing on the heaviest enemy hull")   # Grax T1a
		var smL = treeSkill("smileCut")
		if smL != null and u["side"] == "player" and not jt(u.get("isSq")) and jt(u.get("treeSmile")): treeFx(u, "smileCut", "the first cut smiles")   # Sable T3a
		var pbL = treeSkill("packBites")
		if pbL != null and u["side"] == "player" and not jt(u.get("isSq")) and u.get("treeDmgCarry") != null and u["treeDmgCarry"]["r"] == B["round"]: treeFx(u, "packBites", "the pack bites on")   # Vesh T3b
		var rq = treeIsRear(u, t, quad)
		var teeth = teethThroatReady(u, rq)
		if teeth: treeFx(u, "teethThroat", "the teeth find the throat")   # Razormaw T1b
		if rq and quad != 2: treeFx(u, "debtHunts", "side hits count as rear")
		var kbL = treeSkill("knifeBack")
		if kbL != null and rq and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "hunt"): treeFx(u, "knifeBack", "the knife finds the back")   # Sable T1a
		var ctL = treeSkill("cutTurn")
		if ctL != null and rq and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive("player", "hunt"): u["treeFreeTurn"] = 1; treeFx(u, "cutTurn", "cut and turn")   # Sable T2a
		var ekL = treeSkill("everyKnife")
		if ekL != null and rq and u["side"] == "player" and not jt(u.get("isSq")):
			if B["tr"].get("rearShips") == null: B["tr"]["rearShips"] = {}
			var arrR = B["tr"]["rearShips"].get(t["id"]) if B["tr"]["rearShips"].get(t["id"]) != null else []
			if not arrR.has(u["id"]): arrR.append(u["id"])
			B["tr"]["rearShips"][t["id"]] = arrR
			if arrR.size() >= 3 and t.get("treeKnifeRound") == null: t["treeKnifeRound"] = B["round"] + 1; treeFx(t, "everyKnife", "three knives find one back")   # Sable T3b counter
		var knives = darkKnivesReady(u, rq)
		if knives:
			treeFx(u, "darkKnives", "the dark keeps its knives")
			if capM3("darkKnives"): u["m3CritNext"] = 1   # issue 1650 Blade in the Wake: that shot is a critical hit (applyHit)
		var cbF = treeSkill("copiedBehind")
		if cbF != null and rq and u["side"] == "player" and cmdActive(u["side"], "hunt"): treeFx(u, "copiedBehind", "the copy strikes the rear")   # Ostrel T1a
		var uaF = treeSkill("unseenArchive")
		if uaF != null and u["side"] == "player" and cmdActive(u["side"], "hunt") and B.get("tr") != null and not jt(B["tr"]["targetedLast"].get(u["id"])): treeFx(u, "unseenArchive", "the unseen ship strikes")   # Ostrel T1b
		var stMul = 1.0
		var st2 = treeSkill("secondThroat")
		if st2 != null and jt(u.get("isSq")) and u["side"] == "player" and t["side"] == "enemy":
			var first = B["tr"]["swarmHitBy"].get(t["id"])
			if first != null and first != u["id"]:
				stMul = 1.0 + treeAddVal(u, "sqPct", st2["n"]); treeFx(u, "secondThroat", "the second throat bites")
			elif first == null:
				B["tr"]["swarmHitBy"][t["id"]] = u["id"]
		var tiL = treeSkill("totalInterdiction")
		if tiL != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "hunt"):
			if B["tr"]["totalShips"].get(t["id"]) == null: B["tr"]["totalShips"][t["id"]] = {}
			B["tr"]["totalShips"][t["id"]][u["id"]] = 1
			if B["tr"]["totalShips"][t["id"]].size() >= 3: treeFx(t, "totalInterdiction", "three ships have it")   # Vorn T3a
		var sbL = treeSkill("strikeBook")
		if sbL != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "hunt") and B["tr"].get("strikeSpeed") != null and float(u["speed"]) >= float(B["tr"]["strikeSpeed"]): treeFx(u, "strikeBook", "the book is followed")   # Vorn T1b
		var cfL = treeSkill("crossFire")
		if cfL != null and u["side"] == "player" and cmdActive(u["side"], "hunt") and z0(B["tr"]["crossHits"].get(t["id"])) >= 1: treeFx(t, "crossFire", "the file is cross-referenced")   # Vorn T2a
		var pfL = treeSkill("permanentFile")
		if pfL != null and u["side"] == "player" and B.get("treePermFile") != null and B["treePermFile"]["r"] == B["round"] and jt(B["treePermFile"]["ids"].get(t["id"])): treeFx(t, "permanentFile", "the permanent file pays")   # Vorn capstone 1
		var prL = treeSkill("rehearsed")
		if prL != null and jt(u.get("isSq")) and u["side"] == "player" and jt(u.get("extra")) and cmdActive("player", "scramble"): treeFx(u, "rehearsed", "the procedure is rehearsed")   # Reyes T2b
		var d = (o["per"].call(rq, teeth or knives) if o.get("per") != null else dmgMult(u, w, t, rq)) * (0.85 + rnd() * 0.3) * stMul
		if teeth: u["treeTeethUsed"] = 1
		knives_hit = knives_hit or knives
		if jt(o.get("half")): d = d * 0.5
		var itkF = treeSkill("iterationKill")
		if itkF != null and u["side"] == "player" and cmdActive(u["side"], "hunt") and jt(B["tr"]["iterKill"].get(t["id"])):
			d = d * (1.0 + treeAddVal(u, "dmgPct", itkF["n"])); B["tr"]["iterKill"][t["id"]] = 0; treeFx(u, "iterationKill", "the next hit bites deeper")   # Ostrel T3a
		if o.get("halfShot") != null and int(o["halfShot"]) == shotIdx: d = d * 0.5   # Eclipse shared C1b
		var flightSec = null
		var fcL = treeSkill("flightCast")
		if fcL != null and jt(u.get("isSq")) and u["side"] == "player" and jt(u.get("extra")) and cmdActive("player", "scramble") and t["side"] == "enemy":
			var nFC = z0(B["tr"]["wingCap"].get(t["id"])) + 1; B["tr"]["wingCap"][t["id"]] = nFC
			if nFC > 1:
				t["_treePierce"] = 1; d = d * (1.0 + treeAddVal(u, "dmgPct", fcL["n"]))
				var bestFC = null; var brFC = 2.0
				if jt(t.get("sec")):
					for kFC in _sorted_keys(t["sec"]):
						var sFC = t["sec"][kFC]
						if jt(sFC.get("broken")): continue
						var rrFC = float(sFC["hp"]) / max(1.0, float(sFC["max"]))
						if rrFC < brFC: brFC = rrFC; bestFC = kFC
				if bestFC != null: flightSec = bestFC; t["_calledSec"] = bestFC
				treeFx(u, "flightCast", "the strike passes the shields")   # Tamsa capstone 1
		var ff2 = treeSkill("frenzyFeeds")
		if ff2 != null and u["side"] == "player" and not jt(u.get("isSq")) and cmdActive(u["side"], "surge") and rq and not jt(u.get("treeFrenzyMove")):
			u["treeFrenzyMove"] = 1; u["mp"] = z0(u.get("mp")) + float(ff2["n"]); u["postMp"] = max(z0(u.get("postMp")), float(ff2["n"])); treeFx(u, "frenzyFeeds", "the frenzy feeds the throat")   # Razormaw T3a
		var wd = treeSkill("wingsDebt")
		if wd != null and jt(u.get("isSq")) and u["side"] == "player" and not jt(B["tr"]["wingsDebt"].get(u.get("parent"))) and B["tr"]["carrierHit"].get(u.get("parent")) == t["id"]:
			d = d * (1.0 + treeAddVal(u, "sqPct", wd["n"])); B["tr"]["wingsDebt"][u.get("parent")] = 1; treeFx(u, "wingsDebt", "the wings settle the debt")
		if jt(u.get("m3Pierce")): t["_treePierce"] = 1   # issue 1650: Unbroken Aperture, every hit of the strike passes the shields
		var vaelSec = null
		if w["k"] == "lance" and called == null and flightSec == null and t["side"] != u["side"] and jt(t.get("sec")) and riderVolley("vaelen", u):
			var brV = 2.0
			for kV in _sorted_keys(t["sec"]):
				var sV = t["sec"][kV]
				if jt(sV.get("broken")): continue
				var rrV = float(sV["hp"]) / max(1.0, float(sV["max"]))
				if rrV < brV: brV = rrV; vaelSec = kV
			if vaelSec != null: t["_calledSec"] = vaelSec; riderFxOnce(t, "Weak point")   # issue 1651 Vaelen rider: the lance finds the weakest section
		var r = applyHit(u, w, t, d, quad, origin)
		# Rules settle death after the volley. Keep the hit that first exhausted the hull,
		# even if the later shots still play and have no hull left to take.
		if t["hp"] <= 0 and fatal.is_empty(): fatal = r.combat_event
		if vaelSec != null and t.get("_calledSec") == vaelSec: t["_calledSec"] = null
		if u["side"] == "player" and t["side"] == "enemy" and not jt(o.get("intercept")) and B.get("rider") is Dictionary:   # issue 1651 riders that read a landed hit
			var rShip = o["by"] if (jt(o.get("torp")) and o.get("by") != null) else u
			if (w["arc"] == "P" or w["arc"] == "S") and riderVolley("vex", u): riderFxOnce(u, "+10% flank")   # Vex
			if u.get("riderDmgR") != null and u["riderDmgR"] == B["round"]: riderFxOnce(u, "+10% damage")   # Mending
			if jt(u.get("isSq")) and jt(u.get("extra")) and riderOn("mott"): riderFxOnce(u, "+10% critical")   # Mott
			if riderVolley("voice", u) and not jt(t.get("isSq")) and t.get("riderStripR") != B["round"]: t["riderStripR"] = B["round"]; riderFxOnce(t, "Armor stripped")   # Voice
			if riderOn("vorn") and not jt(t.get("isSq")):
				var capV = float(TB.CMD_RIDERS["vorn"]["cap"]); var curV = riderEvCut(t)
				if curV < capV: t["riderEvDown"] = {"r": B["round"], "n": min(capV, curV + riderN("vorn"))}; riderFxOnce(t, "Evasion cut")   # Vorn
			if rq and not jt(rShip.get("isSq")) and riderOn("sable") and rShip.get("riderSableR") != B["round"]:
				rShip["riderSableR"] = B["round"]; rShip["evBuff"] = min(45, z0(rShip.get("evBuff")) + riderN("sable")); riderFx(rShip, "+10 evasion")   # Sable
			if rq and not jt(rShip.get("isSq")) and riderOn("anuket") and rShip.get("riderCritR") != B["round"]:
				rShip["riderCritR"] = B["round"]; riderFx(rShip, "+10% critical")   # Anuket
		if jt(u.get("treeIterFire")): u["treeIterFire"] = 0   # Nadir T2a: the bonus belongs to the next shot only
		if flightSec != null and t.get("_calledSec") == flightSec: t["_calledSec"] = null
		if u["side"] == "player":
			B["tr"]["crossHits"][t["id"]] = z0(B["tr"]["crossHits"].get(t["id"])) + 1
			if cmdActive(u["side"], "hunt"): B["tr"]["hitDuringStrike"][t["id"]] = 1   # Vorn T2a, capstone 1
		var fpL = treeSkill("flightPaths")
		if fpL != null and jt(u.get("isSq")) and jt(u.get("extra")) and u["side"] == "player":
			var parL = null
			for xL in B["units"]:
				if xL["id"] == u.get("parent"): parL = xL; break
			if parL != null and B["tr"].get("carrierLast") != null and B["tr"]["carrierLast"].get(parL["id"]) == t["id"]: treeFx(u, "flightPaths", "the wing follows the glass")   # Tamsa T1a
		var rpL = treeSkill("replay")
		if rpL != null and jt(u.get("isSq")) and jt(u.get("extra")) and u["side"] == "player" and B["tr"].get("strikeAgain") == B["round"] and jt(B["tr"]["hitRound"].get(t["id"])): treeFx(u, "replay", "the replay corrects")   # Tamsa T2a
		var aspL = treeSkill("accountSplits")
		if aspL != null and jt(u.get("isSq")) and jt(u.get("extra")) and u["side"] == "player":
			var arrAC = B["tr"]["wingTargets"].get(u.get("parent")) if B["tr"].get("wingTargets") != null and B["tr"]["wingTargets"].get(u.get("parent")) is Array else []
			for xAC in arrAC:
				if xAC["sq"] != u["id"] and xAC["tid"] != t["id"]: treeFx(u, "accountSplits", "the account splits"); break   # Ashgrove T2a
		var laL = treeSkill("ledgerArcs")
		if laL != null and u["side"] == "player" and not jt(u.get("isSq")) and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and (w["arc"] == "P" or w["arc"] == "S"): treeFx(u, "ledgerArcs", "flank volley charged")   # Vex T1a
		var olL = treeSkill("oneLens")
		if olL != null and u["side"] == "player" and not jt(u.get("isSq")) and B["tr"].get("oneLens") != null and u["id"] == B["tr"]["oneLens"]["ship"] and t["id"] == B["tr"]["oneLens"]["tgt"] and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]: treeFx(u, "oneLens", "one lens, one target")   # Saro T1b
		var ltL = treeSkill("lightTogether")
		if ltL != null and u["side"] == "player" and not jt(u.get("isSq")) and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"]:
			var arrLT2 = B["tr"]["lightTgt"].get(t["id"]) if B["tr"].get("lightTgt") != null else null
			if arrLT2 is Array:
				for idLT2 in arrLT2:
					if idLT2 != u["id"]: treeFx(u, "lightTogether", "the light arrives together"); break   # Saro T2a
		var rrL = treeSkill("rearReckoning")
		if rrL != null and rq and u["side"] == "player" and cmdActive(u["side"], "hunt"): treeFx(u, "rearReckoning", "the rear arc reckons")   # Malek T2b
		if treeSkill("lightTogether") != null and u["side"] == "player" and not jt(u.get("isSq")) and not jt(o.get("intercept")):
			var arrLT3 = B["tr"]["lightTgt"].get(t["id"]) if B["tr"]["lightTgt"].get(t["id"]) is Array else []
			if not arrLT3.has(u["id"]): arrLT3.append(u["id"])
			B["tr"]["lightTgt"][t["id"]] = arrLT3   # Saro T2a counter
		if jt(u.get("isSq")) and u["side"] == "player":
			var arrWT = B["tr"]["wingTargets"].get(u.get("parent")) if B["tr"]["wingTargets"].get(u.get("parent")) is Array else []
			var hasWT = false
			for xWT in arrWT:
				if xWT["sq"] == u["id"] and xWT["tid"] == t["id"]: hasWT = true; break
			if not hasWT: arrWT.append({"sq": u["id"], "tid": t["id"]})
			B["tr"]["wingTargets"][u.get("parent")] = arrWT
			if jt(u.get("extra")): u["treeLastTgt"] = t["id"]   # Ashgrove T2a tracking, Tamsa capstone 2 target
		if jt(u.get("isSq")) and u["side"] == "player" and jt(u.get("extra")):
			var rtC = treeSkill("reTasked")
			if rtC != null and not jt(B["tr"]["wingStruck"].get(t["id"])): treeFx(u, "reTasked", "the wing takes a fresh target")   # Mott T2a
			var scC = treeSkill("screaming")
			if scC != null and jt(B["tr"]["hitRound"].get(t["id"])): treeFx(u, "screaming", "the wing whips back on full burn")   # Mott T3b
			var pwC = treeSkill("privateWing")
			if pwC != null and jt(u.get("treePrivate")) and u.get("treePrivateRound") != B["round"]: private_hit = true; treeFx(u, "privateWing", "the private wing strikes first")   # Mott capstone 2
		if jt(u.get("isSq")) and u["side"] == "player":
			B["tr"]["wingStruck"][t["id"]] = 1; B["tr"]["hitRound"][t["id"]] = 1
		elif u["side"] == "player":
			B["tr"]["hitRound"][t["id"]] = 1
		if jt(u.get("treeSmile")): u["treeSmile"] = 0   # Sable T3a: the bonus belongs to the first shot only
		var awF = treeSkill("arcsWarm")
		if awF != null and u["side"] == "player" and w.get("id") == "doom" and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == u["side"] and not jt(o.get("intercept")):
			var adjs = alive("enemy").filter(func(x): return not is_same(x, t) and not jt(x.get("isSq")) and x["hp"] > 0 and hdist(x, t) == 1)   # issue 1560: one enemy ship adjacent to the target, as the skill says
			JSM.ssort(adjs, func(a, b):
				return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
			if adjs.size() > 0:
				var adj = adjs[0]; var qA = shieldQuad(adj, u); var shA = float(z0(adj.get("shp"))); var mA := events.size()
				var rr = applyHit(u, w, adj, d * float(awF["n"]), qA); shieldDrained(adj, shA, qA, mA)   # issue 1481
				emit_structured({"t": "aoe_blast", "kind": "arcs_warm", "origin": {"q": int(t["q"]), "r": int(t["r"])}, "faction": str(u["fac"]), "targets": [{"unit": adj["id"], "hull": rr.hull, "shield": rr.shield, "absorbed": rr.hull <= 0 and rr.shield > 0}]})
				if rr.hull > 0: flt(adj, "−" + ns(rr.hull) + " hull", "#ffae42", 0) # Artoo on PR 1564: the splash shows over the ship it hit
				var warm := _on_shield_break(u, adj, shA, bf_kill, origin, qA)
				for pair in bf_kill:
					if is_same(pair[0], t) and fatal.is_empty(): fatal = pair[1]
				if adj["hp"] <= 0: _end_hold = true; adj["killCause"] = "big"; killUnit(adj, u, false, rr.combat_event if warm.fatal.is_empty() else warm.fatal)
				treeFx(u, "arcsWarm", "the corona splashes")
		var bs3 = treeSkill("burnStays")
		if bs3 != null and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player" and u["side"] == "player" and not jt(u.get("isSq")) and t["side"] == "enemy":
			if B["tr"].get("burnStays") == null: B["tr"]["burnStays"] = {}
			B["tr"]["burnStays"][t["id"]] = z0(B["tr"]["burnStays"].get(t["id"])) + z0(r["hull"])   # Voice T2a
		if rq and u["side"] == "player" and cmdActive(u["side"], "hunt"): B["tr"]["iterKill"][t["id"]] = 1
		if u["side"] == "player" and not jt(t.get("isSq")): t["treeHitBattle"] = 1
		res.shield += r.shield; res.hull += r.hull; applied += float(r.applied)
		if r.crit:
			res.crits += 1; var cs = ownerFx(u).get("critSys")
			if not jt(res.sys) and (jt(called) or jt(cs) or rnd() < 0.4):
				res.sys = systemDamage(t, called, origin)
				if res.sys != null: emit({"t": "system", "unit": t["id"], "text": res.sys})
				if jt(cs) and jt(res.sys): boonFx(t, "a_crit", res.sys, -48)
	if knives_hit: u["treeHuntRearNext"] = null   # Sable capstone 1: spent on the first volley from the rear
	if private_hit: u["treePrivateRound"] = B["round"]   # Mott capstone 2: spent on the first strike each round
	if res.hits > 0 and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player" and u["side"] == "player" and not jt(u.get("isSq")): u["treeVolleyHit"] = 1   # Voice capstone 1
	if res.hits > 0 and B != null and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player" and u["side"] == "player" and not jt(u.get("isSq")) and treeSkill("manyMouths") != null:
		var arr = B["tr"]["volleyShips"].get(t["id"])
		if arr == null: arr = []
		if not arr.has(u["id"]): arr.append(u["id"])
		B["tr"]["volleyShips"][t["id"]] = arr   # Voice T3b counter
	if called != null:
		u["crit"] = u["crit"] - calledCrit(); t["_calledSec"] = null
	if res.hits > 0 and t["side"] != u["side"] and not jt(o.get("intercept")) and B.get("rider") is Dictionary:   # issue 1651
		if riderVolley("sekhmar", u) and not jt(t.get("dead")) and not jt(t.get("isSq")): t["riderAimDown"] = B["round"] + 1; riderFxOnce(t, "Dazzled")   # Sekhmar: -10 aim for 2 rounds
		if jt(u.get("isSq")) and u["side"] == "player" and riderOn("matriarch"):   # Matriarch: the swarm feeds its brood (the shared Chorus feed cap holds)
			for xMa in B["units"]:
				if xMa["id"] == u.get("parent") and not jt(xMa.get("dead")):
					if chorusRegrow(xMa, JSM.jsround(xMa["maxHp"] * riderN("matriarch")), "Bio-ship feeds") > 0: riderCount()
					break
	if res.hits > 0 and u["side"] == "player" and not jt(u.get("isSq")) and not jt(o.get("torp")) and not jt(o.get("intercept")) and (u.get("ab") == "launch" or z0(u.get("hangar")) > 0): B["tr"]["carrierHit"][u["id"]] = t["id"]   # Ashgrove T3b
	var rw = treeSkill("rollWings")
	if rw != null and jt(u.get("isSq")) and u["side"] == "player" and cmdActive("player", "scramble") and res.hits > 0 and not jt(o.get("intercept")) and not jt(t.get("dead")):
		var rwof = ownerFx(u); var rwfd = 6 + z0(rwof.get("fireDmg")); var rwft = 2 + z0(rwof.get("fireLong"))
		if not jt(t["st"].get("fire")) or rwfd >= z0(t["st"].get("fireDmg")): _combat_status(t, "fire", origin)
		t["st"]["fire"] = max(z0(t["st"].get("fire")), rwft); t["st"]["fireDmg"] = max(t["st"]["fireDmg"] if jt(t["st"].get("fireDmg")) else 6, rwfd)
		_emit_status_apply(t, "fire", int(t["st"]["fire"]), float(t["st"]["fireDmg"]))
		t["treeFlakDown"] = z0(t.get("treeFlakDown")) + 1; treeFx(u, "rollWings", "the wing sets it burning")   # Ashgrove capstone 1
		if capM3("rollWings") and jt(t.get("sec")):   # issue 1650 Running Deck Fires: the fire spreads to the next section
			var secRW = SEC_OF_QUAD[int(o["quad"])]; var nxRW = "mid" if secRW != "mid" else "eng"
			if t["sec"].get(nxRW) != null and not jt(t["sec"][nxRW].get("broken")): damageSection(t, nxRW, t["st"]["fireDmg"], u); m3Fx(u, "rollWings", "the fire spreads to the next section")
	if res.hits > 0 and jt(B.get("hunter")):   # R42: weaknesses found by triggering them
		if jt(t.get("hunter")) and u["side"] == "player":
			if quad == 2: hunterTrip("flank")
			if (jt(w.get("ion")) or w.get("k") == "lance") and res.shield > 0: hunterTrip("ion")
			if jt(o.get("torp")): hunterTrip("torp")
		if jt(u.get("hunter")) and t["side"] == "player" and not jt(u.get("isSq")) and hdist(u, t) <= 2: hunterTrip("brawl")
	if res.shield > 0:
		flt(t, "−" + ns(res.shield) + " shield", "#62ccff", -18)
	if shBefore > 0.5 and float(z0(t.get("shMax"))) > 0.0 and float(z0(t.get("shp"))) <= 0.5:   # issue 5051: also when a piercing shot absorbs nothing and destroys the generator
		if not _shDownSince(t["id"], evMark): emit({"t": "shield_down", "unit": t["id"], "quad": quad})
		flt(t, "Shields down", "#9fe2ff", -40)
		var brk := _on_shield_break(u, t, shBefore, bf_kill, origin, quad)
		if fatal.is_empty(): fatal = brk.fatal
		res.hull += brk.hull; applied += brk.applied
	if res.hull > 0: flt(t, "−" + ns(res.hull) + " hull", "#ffd27a" if res.crits else "#ffae42", 0)
	if res.hits == 0: flt(t, "Near miss" if jt(o.get("burst")) else "Miss", "#9a9384", 0)   # issue 3111: a torpedo burst still lands
	if jt(res.crits): flt(t, "Critical", "#f0b35a", 18)
	var parts = []
	if jt(res.get("pd")): parts.append(ns(res.pd) + " shot down by point defense")
	if res.hits == 0: parts.append("all shots miss")
	else:
		if jt(res.shield): parts.append(ns(res.shield) + " to shields")
		if jt(res.hull): parts.append(ns(res.hull) + " hull")
		if not jt(res.shield) and not jt(res.hull): parts.append("no damage")
	if jt(res.crits): parts.append((ns(res.crits) + " criticals") if res.crits > 1 else "critical")
	# Issue 4397: a bio-ship regrows only from hull the target had left, never from overkill.
	if not jt(o.get("torp")) and not jt(o.get("intercept")) and applied > 0 and t["side"] != u["side"]:
		var bite = chorusBiteEst(u, t, applied)
		if jt(bite): chorusRegrow(u, bite, "Bites")
	if not jt(o.get("intercept")) and applied > 0 and t["side"] != u["side"]: frenzyRegrow(u, applied)   # issue 1649: Blood frenzy
	if res.hits > 0 and w.get("k") == "lance" and not jt(o.get("intercept")) and jt(ownerFx(u).get("markLance")) and B != null and not jt(t.get("dead")):
		if B.get("mark") == null: B["mark"] = {}
		if B["mark"].get(u["side"]) == null or B["mark"][u["side"]]["r"] != B["round"]:
			B["mark"][u["side"]] = {"id": t["id"], "r": B["round"], "aim": 10.0 * float(ownerFx(u)["markLance"])}; boonFx(t, "a_mark", "marked", -62)
	var tail = ": " + ", ".join(parts) + "." + ((" " + String(res.sys) + "!") if jt(res.sys) else "")
	if jt(o.get("torp")): logm("Torpedoes from " + String(u["name"]) + " reach " + String(t["name"]) + (" (a stray hit in the lane)" if jt(o.get("stray")) else "") + tail, pp(u))
	else: logm(String(u["name"]) + " " + ("intercepts with" if jt(o.get("intercept")) else "fires") + " " + tv(w.get("n")) + " at " + String(t["name"]) + tail, pp(u))
	if not jt(o.get("torp")) and res.hits > 0 and jt(t.get("braced")) and not jt(t.get("dead")) and not jt(u.get("dead")) and not jt(o.get("intercept")) and t["side"] != u["side"]:
		var rp = ownerFx(t).get("riposte")
		if jt(rp):
			var counter := _hull_loss(u, rp)
			var reply := _take_hull(u, counter, _combat_source(t, {"id": "riposte", "n": "Brace counter-fire"}), true)
			rp = counter.hull
			t["dealt"] = z0(t.get("dealt")) + rp; _quietHit(t, u, rp, reply, "riposte")
			if hasBoon("i_brace"): boonFx(u, "i_brace", "−" + ns(rp), -40)
			else: flt(u, "Counter-fire: -" + ns(rp), "#f0b35a", -40)   # issue 4940: a Mk III hull or Seveth, never the protocol's count
			emit_structured({"t": "reflect", "unit": u["id"], "from": t["id"], "kind": "riposte", "hull": rp, "hp": u["hp"]})
			if u["hp"] <= 0:
				_end_hold = _end_hold or t["hp"] <= 0 or not bf_kill.is_empty()   # issue 4552: the shot and the reply kill each other in one blow
				killUnit(u, t, false, reply)
	var killer = o["by"] if o.get("by") != null else u
	var defer_bf := not bf_kill.is_empty()
	var def0 := deferred.size()
	if defer_bf: _end_hold = true
	if t["hp"] <= 0:
		t["killCause"] = killCauseOf(w, t); killUnit(t, killer, defer_bf, fatal, w["k"] == "flak" and jt(t.get("isSq")) and not jt(u.get("isSq")))
	for pair in bf_kill:
		if not jt(pair[0].get("dead")) and pair[0]["hp"] <= 0: killUnit(pair[0], killer, true, pair[1])
	while deferred.size() > def0:
		var c_tail: Callable = deferred.pop_at(def0); c_tail.call()
	if _end_hold != held:
		_end_hold = held; checkEnd()
	return true
# Issue 5051 (SHIELD-WIDEN): what an emptied enemy shield sets off, however it emptied: Chain Lightning, the short through the hull, then Arc Flash.
# A neighbor the blast leaves with no hull joins `kills` for the caller to settle. Returns the short's hull damage and the hit that took the last of t's hull.
func _on_shield_break(att, t, before: float, kills: Array, origin: Dictionary, quad := 0) -> Dictionary:
	var out := {"hull": 0.0, "applied": 0.0, "fatal": {}}
	if att == null or att["side"] == t["side"] or jt(t.get("dead")) or float(z0(t.get("shMax"))) <= 0.0 or before <= 0.5 or float(z0(t.get("shp"))) > 0.5: return out
	var of_b := ownerFx(att); var whole: bool = t["hp"] > 0
	if jt(of_b.get("chainSh")):
		t["chainCut"] = max(float(z0(t.get("chainCut"))), float(z0(of_b.get("chainSh"))))   # R246 pool: the broken shield's next recharge is cut
		boonFx(t, "s_chain", "chain lightning", -62)
	var ar = of_b.get("arcShort")
	if jt(ar):
		var short_loss := _hull_loss(t, ar)
		var arc_hit := _take_hull(t, short_loss, origin, true)
		if whole and t["hp"] <= 0: out.fatal = arc_hit
		# The electrical short is a hull contact after the blow, not one of its shots.
		if float(arc_hit["hull_applied"]) > 0.0:
			emit({"t": "hit", "unit": _uid(att), "target": t["id"], "quad": quad, "shield": 0,
				"hull": short_loss.applied, "crit": false, "hit_stamp": arc_hit["timestamp"],
				"shield_short": true, "float": false, "weapon": "arc_short", "fx_look": "arc_short", "absorbed": short_loss.hull <= 0})
		out.hull = short_loss.hull; out.applied = short_loss.applied; att["dealt"] = z0(att.get("dealt")) + short_loss.hull
		boonFx(t, "d_arcswarm" if (att["side"] == "player" and hasBoon("d_arcswarm")) else "s_arc", "\u2212" + ns(short_loss.hull), -56)
	var bb := float(z0(of_b.get("breakBoom")))
	if bb > 0.0:
		var af_o := _combat_source(att, {"id": "arc_flash", "n": "Arc Flash"})
		if not jt(t.get("isSq")) and t["hp"] > 0:
			var bfd = 6 + z0(of_b.get("fireDmg")); var bft = 2 + z0(of_b.get("fireLong"))
			if not jt(t["st"].get("fire")) or bfd >= z0(t["st"].get("fireDmg")): _combat_status(t, "fire", af_o)
			t["st"]["fire"] = max(z0(t["st"].get("fire")), bft); t["st"]["fireDmg"] = max(t["st"]["fireDmg"] if jt(t["st"].get("fireDmg")) else 6, bfd)
			emit({"t": "burning", "unit": t["id"]}); _emit_status_apply(t, "fire", int(t["st"]["fire"]), float(t["st"]["fireDmg"]))
		var bf_near := []; var bf_tgts := []
		for x in B["units"]:
			if not jt(x.get("dead")) and not jt(x.get("treeOff")) and x["side"] == t["side"] and hdist(x, t) <= 1 and float(x["hp"]) > 0.0: bf_near.append(x)
		for x in bf_near:
			var bl := _hull_loss(x, bb); var bh := _take_hull(x, bl, af_o)
			_quietHit(att, x, bl["hull"], bh, "arc_flash")
			bf_tgts.append({"unit": x["id"], "hull": bl["hull"], "shield": 0, "absorbed": bl["hull"] <= 0})
			if x["hp"] > 0: continue
			if is_same(x, t): out.fatal = bh
			else: kills.append([x, bh])
		if not bf_tgts.is_empty(): emit_structured({"t": "aoe_blast", "kind": "arc_flash", "origin": {"q": int(t["q"]), "r": int(t["r"])}, "faction": str(att["fac"]), "targets": bf_tgts})
		boonFx(t, "d_arcflash", "-" + ns(bb), -68)
	return out
# Settle the ships a shield break outside a volley left with no hull as one blow, their reactor blasts last.
func _settle_break(kills: Array, by) -> void:
	if kills.is_empty(): return
	var held := _end_hold; _end_hold = true
	var def0 := deferred.size()
	for pair in kills:
		if not jt(pair[0].get("dead")) and pair[0]["hp"] <= 0: killUnit(pair[0], by, true, pair[1])
	while deferred.size() > def0:
		var c_tail: Callable = deferred.pop_at(def0); c_tail.call()
	_end_hold = held; checkEnd()
func _ram_budget(u):
	if u == null or jt(u.get("isSq")) or jt(u.get("braced")) or jt(u.get("dead")) or jt(u.get("rammed")): return 0
	if pinned(u): return 0
	return min(postFireMp(u), max(1, u["speed"] - u["st"]["engine"]))

func ramInfo(u) -> Variant:
	var left = _ram_budget(u)
	if left < 1: return null
	var d = DIRS[int(u["facing"])]; var q = u["q"]; var r = u["r"]; var path = []
	var lead := 0.0 if not _fp2(u) else 1.0   # R497: a two-hex ship rams with its bow, one hex ahead of its pivot
	var i = 0
	while i <= left:
		var nq = q + d[0] * (1.0 + lead); var nr = r + d[1] * (1.0 + lead)
		if not onBoard(nq, nr) or blocks(terr(nq, nr)): return null
		var o = unitAt(nq, nr)
		if o != null and o["id"] != u["id"]:
			return {"t": o, "path": path} if (o["side"] != u["side"] and not jt(o.get("isSq")) and path.size() >= 1) else null
		q = q + d[0]; r = r + d[1]; path.append({"q": q, "r": r, "f": u["facing"]})
		i += 1
	return null
func ramEstimate(u, t, run = null) -> Dictionary:
	var f = u["fx"] if jt(u.get("fx")) else {}
	var runk = 1.0 if run == null else (0.75 if run <= 1 else (1.0 if run == 2 else 1.15))
	var base = (14.0 + 46.0 * u["size"]) * (1.2 if jt(RAM_FAC.get(u["fac"])) else 1.0) * runk; var quad = shieldQuad(t, u)
	var maw = treeSkill("mawOpens")
	var mawAdd = treeAddVal(u, "ramPct", maw["n"]) if (maw != null and u["side"] == "player" and cmdActive(u["side"], "surge") and not jt(u.get("treeMawUsed"))) else 0.0   # Grax T3b
	var rch = rfx("ramCharter") if u["side"] == "player" else 0.0   # issue 1653 Iron Ram Charter: +50% damage, cap 50% of the target, no recoil
	var raw = base * (1.0 + z0(f.get("ramPct")) + mawAdd + rch + _daybreak_r1_bonus(u)) * (u["ramBoost"] if jt(u.get("ramBoost")) else 1.0) * (1.0 if quad == 0 else 1.2) * (1.0 - hitArmor(u, {}, t) * 0.5)
	if u["side"] == "player" and u.get("burnCarry") != null and capM3("burnCarry"): raw *= 1.25   # issue 1650 Steel on the Second Burn
	var soak: float = min(raw * 0.5, float(z0(t["sh"][quad])) if t.get("sh") != null else 0.0)
	var base_soak: float = float(JSM.jsround(soak))
	var limit: float = t["maxHp"] * (0.4 + (0.1 if rch > 0 else 0.0) + min(0.3, z0(f.get("ramCap"))))
	var loss := _hull_loss(t, JSM.jsround(minf(raw - soak, limit) * braceMul(t)), HullSource.RAM)
	var ra: float = float(z0(f.get("ramArc")))
	var arc_dmg := 0.0; var sh_strip := 0.0
	if ra > 0.0:
		var sh0: float = float(z0(t.get("shp"))) if float(z0(t.get("shMax"))) > 0.0 else 0.0
		sh_strip = maxf(0.0, sh0 - base_soak) if sh0 - base_soak >= 1.0 else 0.0
		if float(t["hp"]) - float(loss["hull"]) > 0.0:
			var rem_pl := maxf(0.0, float(z0(t.get("overfeedHp"))) - float(loss["plating"]))
			var rem_gr := maxf(0.0, float(z0(t.get("tempHp"))) - float(loss["grown"]))
			var apl := minf(ra, rem_pl); var agr := minf(ra - apl, rem_gr)
			arc_dmg = ra - apl - agr
	var recoil: float = 0.0 if rch > 0 else float(JSM.jsround(base * (0.35 if jt(RAM_FAC.get(u["fac"])) else 0.5) * clamp_(float(t["size"]) / u["size"], 0.5, 1.6) * (1.0 - u["armor"] * 0.5) * (1.0 - min(1, z0(f.get("ramGuard")))) * (riderN("grax") if (u["side"] == "player" and riderOn("grax")) else 1.0)))   # issue 1651 Grax rider: half recoil
	var rh: float = float(z0(f.get("ramHeal")))
	var ram_heal := 0.0; var hp_post: float = float(u["hp"]) - recoil
	if hp_post <= 0.0: hp_post = _death_save_hp(u)
	if rh > 0.0 and hp_post > 0.0 and not jt(u.get("pyre")):
		if u["side"] == "player" and jt(u.get("pflag")) and capM3("warlordRun"):
			hp_post += minf(float(u["maxHp"]) - hp_post, float(JSM.jsround(float(u["maxHp"]) * 0.1)))
		ram_heal = maxf(0.0, minf(float(u["maxHp"]) - hp_post, float(JSM.jsround(float(u["maxHp"]) * rh))))
	return {"dmg": float(loss["hull"]) + arc_dmg, "baseDmg": float(loss["hull"]), "arcDmg": arc_dmg, "loss": loss,
		"soak": base_soak, "shStrip": sh_strip, "over": maxf(0.0, raw - soak - limit),
		"recoil": recoil, "ramHeal": ram_heal, "sec": SEC_OF_QUAD[quad]}
func ramContactEstimate(u, t, q, r, f, run = null) -> Dictionary:
	var at: Dictionary = u.duplicate()
	at["q"] = q; at["r"] = r; at["facing"] = f
	return ramEstimate(at, t, run)
func ramRunEstimate(u, info) -> Dictionary:
	var end: Dictionary = info.path[-1]
	return ramContactEstimate(u, info.t, end.q, end.r, end.f, info.path.size())
# Issue 4775: only the force clipped by the first hull's cap carries through. Break ties by ship id.
func ramOverflow(u, t, over: float) -> Dictionary:
	if over <= 0 or u["side"] != "player" or u["fac"] != "hullbreakers": return {}
	var weakest: Dictionary = {}
	for x in alive(t["side"]):
		if is_same(x, t) or jt(x.get("isSq")) or x["hp"] <= 0 or hdist(x, t) != 1: continue
		if weakest.is_empty() or x["hp"] < weakest["hp"] or (x["hp"] == weakest["hp"] and x["id"] < weakest["id"]):
			weakest = x
	if weakest.is_empty(): return {}
	var impact := JSM.jsround(minf(over, weakest["maxHp"] * 0.4))
	if impact <= 0: return {}
	return {"unit": weakest, "loss": _hull_loss(weakest, impact)}

func _ram_blast_hit(u, x, loss: Dictionary, shockwave: bool) -> Dictionary:
	var source := {"id": "ram_splash", "n": "Ram shockwave"} if shockwave else {"id": "ram_overflow", "n": "Ram overflow"}
	var hit := _take_hull(x, loss, _combat_source(u, source))
	_quietHit(u, x, loss.hull, hit, "ram_splash")
	var amount := "−" + ns(loss.hull)
	if shockwave: boonFx(x, "r_shock", amount, -10)
	else: flt(x, amount, "#f0b35a", -10)
	if x["hp"] <= 0: killUnit(x, u, false, hit)
	return {"unit": x["id"], "hull": loss.hull, "shield": 0, "absorbed": loss.hull <= 0}

# Issue 4572: the recoil bruises the rammer's own prow but never breaks it, so a ram cannot switch off the ship's bow guns. The hull pays in full.
func _prow_recoil(u, recoil) -> float:
	var prow = u["sec"].get("prow") if jt(u.get("sec")) else null
	return minf(recoil, maxf(0.0, float(prow["hp"]) - 1.0)) if jt(prow) else 0.0
func ramUnit(u) -> bool:
	var mawPre = treeSkill("mawOpens") != null and u["side"] == "player" and cmdActive(u["side"], "surge") and not jt(u.get("treeMawUsed"))   # Grax T3b
	var info = ramInfo(u)
	if info == null: return false
	undoSpend()
	var t = info.t; var live = liveFrom(u)
	hook("move", u)
	if not live.call(): return false
	for p in info.path:
		u["q"] = p.q; u["r"] = p.r
	u["facing"] = info.path[info.path.size() - 1].f
	u["hexMoved"] = z0(u.get("hexMoved")) + info.path.size()   # issue 4296: the run in is movement, so later guns lose the still-ship aim
	u["mp"] = 0; u["turnsLeft"] = 0; u["rammed"] = true
	if u.get("stillMp") != null: _spendPostMp(u, info.path.size())
	var e = ramEstimate(u, t, info.path.size())   # price the first ram before spending The Maw Opens
	if mawPre: u["treeMawUsed"] = 1; treeFx(u, "mawOpens", "the maw opens")   # Grax T3b: the first ram of the burn
	if u["side"] == "player" and u.get("burnCarry") != null and capM3("burnCarry"): m3Fx(u, "burnCarry", "the carried burn rams 25% harder")
	if jt(B.get("usage")) and u["side"] == "player":
		B["usage"]["ram"] = z0(B["usage"].get("ram")) + 1
		for id in ["d_jugg", "r_prow"]:
			if hasBoon(id):
				if B.get("boonStats") == null: B["boonStats"] = {}
				B["boonStats"][id] = z0(B["boonStats"].get(id)) + 1
	if u["side"] == "player" and riderOn("grax"): riderFx(u, "Half recoil")   # issue 1651
	var ramEv = {"t": "ram", "unit": u["id"], "target": t["id"], "path": info.path.duplicate(true), "dmg": e.baseDmg, "recoil": e.recoil, "soak": e.soak, "section": e.sec}
	emit(ramEv); hook("ram", u)
	if not live.call() or jt(t.get("dead")): return false
	var qd = shieldQuad(t, u); var pool := float(z0(t.get("shp"))); var br_kills := []
	var shield_applied := 0.0
	if jt(e.soak) and t["shMax"] > 0:
		var shR = float(z0(t.get("shp")))
		_spend_shield(t, qd, e.soak)
		shield_applied = maxf(0.0, shR - float(t["shp"]))
		ramEv["sh"] = t["sh"].duplicate()   # the scene's shield readout after the ram (played after this step returns)
		shieldDrained(t, shR, qd)
	var ra := float(z0(g(u.get("fx"), "ramArc")))
	var ra_sh := 0.0
	if ra > 0.0 and t["shMax"] > 0 and float(z0(t.get("shp"))) > 0.0:
		var shA := float(z0(t.get("shp")))
		_spend_shield(t, qd, shA)
		ra_sh = maxf(0.0, shA - float(t["shp"]))
		shield_applied += ra_sh; ramEv["sh"] = t["sh"].duplicate(); shieldDrained(t, shA, qd)
	if t["fac"] == "glasswrights" and e.loss.impact > 0: _mark_shield_strike(t, qd)
	var ram := {"id": "ram", "n": "Ram"}
	var ram_origin := _combat_source(u, ram)
	var ram_hit := _take_hull(t, e.loss, ram_origin, true, shield_applied)
	u["dealt"] += e.baseDmg; damageSection(t, e.sec, e.baseDmg, u)
	if ra > 0.0:
		if t["hp"] > 0:
			var arc_loss := _hull_loss(t, ra)
			var arc_hit := _take_hull(t, arc_loss, _combat_source(u, {"id": "arc_ram", "n": "Volt Charge"}), true)
			if t["hp"] <= 0: ram_hit = arc_hit
			u["dealt"] += arc_loss["hull"]; _quietHit(u, t, arc_loss["hull"], arc_hit, "arc_short"); boonFx(t, "d_arcram", "-" + ns(arc_loss["hull"]), -32)
		elif ra_sh > 0.0: boonFx(t, "d_arcram", "shields stripped", -32)
	var brk := _on_shield_break(u, t, pool, br_kills, ram_origin, qd)
	var recoil := _spend_hull(u, e.recoil, _combat_source(t, {"id": "ram_recoil", "n": "Ram recoil"})) if e.recoil > 0 else {}
	# Presentation only: link each hull's contact to its own combat record.
	if not ram_hit.is_empty(): ramEv["hit_stamp"] = ram_hit["timestamp"]
	if not recoil.is_empty(): ramEv["recoil_stamp"] = recoil["timestamp"]
	damageSection(u, "prow", _prow_recoil(u, e.recoil), t)
	flt(t, "−" + ns(e.baseDmg), "#f0b35a", 0); flt(u, "−" + ns(e.recoil), "#ff7a6e", 0)
	logm(String(u["name"]) + " rams " + String(t["name"]) + " at full speed: " + ns(e.baseDmg) + " to its " + String(SEC_NAME[e.sec]) + ", " + ns(e.recoil) + " back to the ram.", pp(u))
	if rnd() < 0.35 and e.baseDmg > 0:
		var sy = systemDamage(t, e.sec, ram_origin)
		if jt(sy): logm(String(t["name"]) + ": " + String(sy) + ".", pp(u))
	# Issues 3796 (R579) and 4552: a ram that also wrecks the rammer is one blow. The end check waits for the shock, both ships and their blasts.
	var held := _end_hold
	var overflow := ramOverflow(u, t, e.over)
	_end_hold = held or u["hp"] <= 0 or t["hp"] <= 0 or not overflow.is_empty() or not br_kills.is_empty() or jt(g(u.get("fx"), "ramSplash"))
	var splash_targets := []
	if not overflow.is_empty():
		splash_targets.append(_ram_blast_hit(u, overflow.unit, overflow.loss, false))
	# Shockwave is a separate hit on surviving neighbors, always based on the primary impact.
	if jt(u.get("fx")) and jt(u["fx"].get("ramSplash")):
		var sd = JSM.jsround(e.loss.impact * u["fx"]["ramSplash"])
		var hitl = []
		for x in B["units"]:
			if not jt(x.get("dead")) and x["hp"] > 0 and not is_same(x, t) and x["side"] == t["side"] and hdist(x, t) == 1: hitl.append(x)
		for x in hitl:
			if not jt(x.get("dead")) and x["hp"] > 0:
				splash_targets.append(_ram_blast_hit(u, x, _hull_loss(x, sd), true))
	if not splash_targets.is_empty():
		emit_structured({"t": "aoe_blast", "kind": "ram_splash", "origin": {"q": int(t["q"]), "r": int(t["r"])}, "faction": str(u["fac"]), "targets": splash_targets})
	if t["hp"] <= 0:
		t["killCause"] = "big"; killUnit(t, u, false, ram_hit if brk.fatal.is_empty() else brk.fatal)
	_settle_break(br_kills, u)
	if u["hp"] <= 0:
		u["killCause"] = "big"; killUnit(u, t, false, recoil)
	_end_hold = held; checkEnd()
	if not jt(u.get("dead")):
		if u["side"] == "player" and jt(u.get("pflag")) and capM3("warlordRun") and u["hp"] > 0:
			var restored = min(u["maxHp"] - u["hp"], JSM.jsround(u["maxHp"] * 0.1))
			if restored > 0:
				u["hp"] += restored
				treeMarkRepair(u)
				_emit_heal(u, float(restored), "warlord_run")
				m3Fx(u, "warlordRun", "the prow seals itself")
		var rh := float(z0(g(u.get("fx"), "ramHeal")))
		if rh > 0.0 and u["hp"] > 0 and not jt(u.get("pyre")):
			var h_ram: float = minf(float(u["maxHp"]) - float(u["hp"]), float(JSM.jsround(float(u["maxHp"]) * rh)))
			if h_ram > 0.0:
				u["hp"] += h_ram; treeMarkRepair(u)
				_emit_heal(u, h_ram, "ram_heal"); boonFx(u, "d_apexrush", "+" + ns(h_ram) + " hull", -40)
		if jt(g(u.get("fx"), "juggBrace")) and not jt(u.get("braced")) and not jt(TB.FAC_GATES.get(u["fac"], {}).get("noBrace")):
			u["braced"] = true; braceCover(u); relayCover(u); _apply_bastion(u)
			boonFx(u, "d_jugg", "braced", -40)
		objAfterMove(u)
	checkEnd(); return true
# Issue 4296: the two saves killUnit always grants. The Legion rise is a real loss and the reassemble roll can fail.
func _death_save_hp(t) -> float:
	var tfx: Dictionary = t["fx"] if t.get("fx") is Dictionary else {}
	if jt(tfx.get("lastStand")) and not jt(t.get("usedLastStand")):
		var is_unb := jt(tfx.get("unbreakable"))
		var has_perk: bool = t.get("ship") is Dictionary and t["ship"].get("cap") is Dictionary and (t["ship"]["cap"].get("perks") is Array) and t["ship"]["cap"]["perks"].has("laststand")
		var hp: float = float(max(1, JSM.jsround(float(t["maxHp"]) * 0.2))) if (is_unb and has_perk) else 1.0
		if is_unb and jt(tfx.get("standHull")): hp += float(JSM.jsround(float(t["maxHp"]) * float(tfx["standHull"])))
		return hp
	if t["side"] == "player" and not jt(t.get("isSq")) and jt(runFx().get("revive")) and B != null and not jt(B.get("reviveUsed")):
		return float(JSM.jsround(float(t["maxHp"]) * 0.25))
	return 0.0
func _death_save_ready(t) -> bool:
	return _death_save_hp(t) > 0.0
func _ai_ram_worthwhile(u, target, hit: Dictionary) -> bool:
	# Issue 4189: price the same contact for setup, Overburn and the final decision.
	if hit.recoil >= u.hp:
		if jt(u.get("boss")) or jt(u.t.get("boss")) or jt(u.get("flagship")): return false
		return hit.dmg >= target.hp and not _death_save_ready(target) and _cpOf(target.tpl) > _cpOf(u.tpl)
	return hit.dmg >= target["hp"] * (0.3 if jt(RAM_FAC.get(u["fac"])) else 0.45)

func _ai_would_ram(u, info) -> bool:
	if info != null and not info.path.is_empty() and _ally_blast(u, info.path.back()): return false
	return info != null and info.path.size() >= 2 and _ai_ram_worthwhile(u, info.t, ramRunEstimate(u, info))
func tacticRam(u) -> bool:
	if _ai_would_ram(u, ramInfo(u)):
		ramUnit(u); return true
	return false
func killCauseOf(w, _t) -> String:
	if w == null: return "blast"
	var k = w.get("k"); var trt = w.get("trait")
	if trt == "gauss" or k == "gauss": return "flay"
	if trt == "acid" or trt == "spines": return "melt"
	if k == "lance" or (trt == "plasma" and (w.get("id") == "turbo" or w.get("id") == "hturbo")): return "cut"   # Hegemony plasma batteries keep the cut death by weapon id, not name (issue 1213)
	if k == "torp" or w.get("id") == "bombs": return "big"
	return "blast"
# Issue 4942: First Claim Trophy Prow and Ninefold Maw Brood-Heart pay the ship that made the kill, or the ship that launched the wing.
func _trophyKill(k) -> void:
	if k["hp"] <= 0: return   # a ram that wrecks both ships never repairs the rammer (RULEBOOK E.1)
	var surge := int(rfx("claimSurge"))
	if surge > 0:
		# Issue 5051: a ship that can no longer spend the movement (enemy turn, turn over, braced or about to brace on this ram) banks it for its next turn.
		var jugg: bool = jt(k.get("rammed")) and jt(g(k.get("fx"), "juggBrace")) and not jt(TB.FAC_GATES.get(k["fac"], {}).get("noBrace"))
		if B["side"] != k["side"] or jt(k.get("activated")) or jt(k.get("braced")) or jugg: k["claimNextMp"] = z0(k.get("claimNextMp")) + surge
		else:
			k["claimMp"] = z0(k.get("claimMp")) + surge   # for a still shot that comes later this turn
			if k.get("stillMp") != null: k["stillMp"] = k["stillMp"] + surge   # the still shot's one-hex limit is not this movement's
			addMp(k, surge, jt(k.get("postFire")))
		if k["abCd"] > 0: k["abCd"] = k["abCd"] - 1
		flt(k, "Claim surge", "#ff9f3a", -52)
	if rfx("mawFeed") > 0 and k["hp"] < k["maxHp"] and not jt(k.get("pyre")):
		var h = min(k["maxHp"] - k["hp"], treeMend(k, JSM.jsround(k["maxHp"] * rfx("mawFeed"))))
		k["hp"] = k["hp"] + h; treeMarkRepair(k); _emit_heal(k, float(h), "maw_feed"); flt(k, "+" + ns(h) + " hull", eclCol(k), -20)
func killUnit(t, by, defer_tail: bool = false, fatal: Dictionary = {}, pd_craft := false) -> void:
	lastLightCheck(t, true)   # issue 1653: a flagship that falls outright also lights Sinking Standard
	if jt(t.get("dead")): return
	if jt(t["fx"].get("lastStand")) and not jt(t.get("usedLastStand")):
		t["usedLastStand"] = true
		var is_unb := jt(t["fx"].get("unbreakable"))
		var has_perk: bool = t.get("ship") is Dictionary and t["ship"].get("cap") is Dictionary and (t["ship"]["cap"].get("perks") is Array) and t["ship"]["cap"]["perks"].has("laststand")
		t["hp"] = max(1, JSM.jsround(t["maxHp"] * 0.2)) if (is_unb and has_perk) else 1
		if is_unb and jt(t.fx.get("standHull")): t.hp += JSM.jsround(t.maxHp * t.fx.standHull)
		if is_unb:
			if not jt(TB.FAC_GATES.get(t["fac"], {}).get("noBrace")) and not jt(t.get("isSq")):
				if not jt(t.get("braced")):
					t["braced"] = true; braceCover(t); relayCover(t); _apply_bastion(t)
			elif z0(t.get("shMax")) > 0 and _takes_refill(t):
				var addU := _refill_shield(t, JSM.jsround(t["shMax"] * 0.25))
				if addU > 0.0: _emit_shield_regen(t, addU, "unbreakable")
		emit_structured({"t": "death_save", "unit": t["id"], "kind": "last_stand", "hp": t["hp"]})
		flt(t, "Unbreakable" if is_unb else "Last stand", "#f0b35a", -30)
		logm(String(t["name"]) + " refuses to die! (" + ("Unbreakable" if is_unb else "Last stand") + ")", "s")
		return
	if t["side"] == "player" and not jt(t.get("isSq")) and jt(runFx().get("revive")) and not jt(B.get("reviveUsed")):
		B["reviveUsed"] = true; t["hp"] = JSM.jsround(t["maxHp"] * 0.25)
		emit_structured({"t": "death_save", "unit": t["id"], "kind": "phylactery", "hp": t["hp"]})
		flt(t, "Restarts", "#7dff9b", -30); logm("Second ignition. " + String(t["name"]) + " restarts at 25% hull.", "s"); return
	var legion = legionCan(t)
	if not legion and jt(t.get("reanimate")) and not jt(t.get("reanimated")) and not jt(t.get("pyre")) and not (t.get("fac") == "eclipse" and jt(t.get("t")) and jt(t["t"].get("reanimate"))) and rnd() < 0.35:
		t["reanimated"] = true; t["hp"] = JSM.jsround(t["maxHp"] * 0.3)
		emit_structured({"t": "death_save", "unit": t["id"], "kind": "reanimate", "hp": t["hp"]})
		flt(t, "Rebuilding", eclCol(t), -30); logm(String(t["name"]) + " reassembles itself from the wreckage.", "e"); return
	if t != null and by != null and not jt(t.get("killedBy")):
		if jt(by.get("isSq")):
			var pu = null
			for x in B["units"]:
				if x["id"] == by.get("parent"): pu = x; break
			t["killedBy"] = (pu if pu != null else by)["name"]
		else: t["killedBy"] = by["name"]
	t["dead"] = true; t["hp"] = 0
	if B.has("locked_blast") and B.locked_blast.shooter == t.id: _cancel_blast("death")
	CombatRecords.kill(B, RUN, t, fatal)
	if by != null and by["side"] == "player" and t["side"] == "enemy":   # Razormaw T2b, Matriarch capstone 2: the kill is recorded
		if not jt(by.get("isSq")) and treeSkill("scentDark") != null and cmdActive("player", "surge"): by["treeScent"] = {"r": B["round"], "from": t["id"]}
		if jt(by.get("isSq")) and jt(by.get("extra")) and treeSkill("broodNoStop") != null: by["treeNoStopKill"] = {"r": B["round"], "id": t["id"]}
	if treeSkill("trophyStandard") != null and by != null and by["side"] == "player" and jt(by.get("pflag")) and t["side"] == "enemy":
		for x in alive("player"):
			if not jt(x.get("isSq")) and not jt(x.get("dead")): x["treeFreeTurn"] = 1
		treeFx(by, "trophyStandard", "the trophy standard turns the fleet")   # Hullbreakers shared C1b
	if legion:
		var L = B["legion"][t["side"]]
		if L["used"] < L["max"]: L["used"] = L["used"] + 1
		else:
			var low = _cheaper_riser(t); low["riseAt"] = null; low.erase("riseOrd")
			logm(String(low["name"]) + " gives up its frames and stays dark.", "x")
		t["reanimated"] = true; t["riseAt"] = B["round"] + 1
		for x in _waiting_risers(t):
			if _hullCp(x) == _hullCp(t): t["riseOrd"] = max(z0(t.get("riseOrd")), z0(x.get("riseOrd")) + 1)
		logm(String(t["name"]) + " falls, but its wreck is already reassembling. It rises next round.", pp(t)); flt(t, "Reassembling: rises next round", eclCol(t), -30)
	syncLose(t); chorusFeed(t, by)
	if not jt(t.get("isSq")) and t["size"] >= 0.7 and not legion:
		_layDeathWreck(t)
	var rfK = treeSkill("rollingFire")
	if rfK != null and t["side"] == "enemy" and by != null and by["side"] == "player" and not jt(by.get("isSq")) and inSync(by) and B.get("tr") != null and not jt(B["tr"].get("rollingUsed")):
		B["tr"]["rollingUsed"] = 1
		var cand = []
		for xK in alive("player"):
			if is_same(xK, by) or jt(xK.get("isSq")) or jt(xK.get("dead")) or xK["hp"] <= 0 or not inSync(xK): continue
			var anyF = false
			for wK in xK["weapons"]:
				if jt(wK.get("fired")): anyF = true; break
			if not anyF: cand.append(xK)
		var bu = null; var bt = null; var bi = -1; var bs = -1e18
		for xK in cand:
			for iK in range(xK["weapons"].size()):
				var wK = xK["weapons"][iK]
				if wK["k"] == "flak" or jt(wK.get("off")) or z0(wK.get("cdLeft")) > 0: continue
				for eK in alive("enemy"):
					if jt(eK.get("isSq")) or is_same(eK, t) or jt(eK.get("dead")) or eK["hp"] <= 0: continue
					if not canFire(xK, wK, eK): continue
					var e = expectedVs(xK, wK, eK); var sc = e["hull"] + e["shield"] * 0.3
					if sc > bs: bs = sc; bu = xK; bt = eK; bi = iK
		if bu != null and bt != null and treeExtraShot(bu, bi, bt, {}): treeFx(bu, "rollingFire", "another synced ship fires at once")   # Kassar T3a
	if by != null and not jt(t.get("isSq")) and by["side"] != t["side"] and jt(ownerFx(by).get("broodTithe")):
		var cs = []
		for x in alive(by["side"]):
			if not jt(x.get("isSq")) and x["hp"] > 0 and (x.get("ab") == "launch" or jt(g(x.get("fx"), "hive"))) and launchHexes(x).size() > 0: cs.append(x)   # issue 5051: a ship with no hull left waits for its own kill, and no heal may raise it
		JSM.ssort(cs, func(a, b): return hdist(a, t) - hdist(b, t))
		if cs.size() > 0:
			var c = cs[0]; var h = launchHexes(c)[0]; var sq = makeWing(c, h, wingKind(c)); sq["mp"] = 0
			for w in sq["weapons"]: w["fired"] = true
			var rep = z0(ownerFx(by).get("broodRepair"))
			if rep > 0.0 and not jt(c.get("pyre")):
				var heal = min(c["maxHp"] - c["hp"], JSM.jsround(c["maxHp"] * rep))
				if heal > 0.0: c["hp"] = c["hp"] + heal; _emit_heal(c, float(heal), "brood_repair"); flt(c, "+" + ns(heal) + " hull", "#8ff0a0", -20)
			boonFx(c, "h_brood", "free wing", -30)
	if t["side"] == "player" and not jt(t.get("isSq")) and not jt(t.get("transport")):
		var av = runFx().get("avenge")
		if jt(av):
			for x in alive("player"):
				if not jt(x.get("isSq")) and x["hp"] > 0 and x["hp"] < x["maxHp"] and not jt(x.get("pyre")):
					var h = min(x["maxHp"] - x["hp"], JSM.jsround(x["maxHp"] * av)); x["hp"] = x["hp"] + h; _emit_heal(x, float(h), "martyr"); flt(x, "+" + ns(h) + " hull", "#8ff0a0", -20)
			logm("The fleet rallies around the loss of " + String(t["name"]) + ".", "s")
	var trophy: bool = t["side"] == "enemy" and (rfx("claimSurge") > 0 or rfx("mawFeed") > 0)
	if by != null and by["side"] == "player" and not jt(t.get("isSq")) and (trophy or jt(runFx().get("bloodied"))):
		var k = by
		if jt(by.get("isSq")):
			k = null
			for x in B["units"]:
				if x["id"] == by.get("parent"): k = x; break
		if trophy and k != null and not jt(k.get("dead")): _trophyKill(k)
		if k != null and not jt(k.get("dead")) and jt(runFx().get("bloodied")):
			k["bloodied"] = min(3, z0(k.get("bloodied")) + 1); flt(k, "Bloodied +" + ns(JSM.jsround(15 * k["bloodied"])) + "%", "#ff9f3a", -36)
	if by != null:
		by["kills"] = by["kills"] + 1
		# Most credits already have a fatal hit. Only unrecorded kills need a fallback id.
		if legion and fatal.get("source_unit_id", fatal.get("attacker_ship_id")) != by.get("id"):
			t["provisionalKiller"] = by.get("id", "")
	if by != null and jt(by.get("isSq")):
		var p = null
		for x in B["units"]:
			if x["id"] == by.get("parent") and not jt(x.get("dead")) and x["hp"] > 0: p = x; break
		if p != null and jt(p.get("fx")) and jt(p["fx"].get("feast")):
			p["spare"] = z0(p.get("spare")) + 1; var hp_f0 = float(p["hp"])
			var h = 0 if jt(p.get("pyre")) else treeMend(p, JSM.jsround(p["maxHp"] * p["fx"]["feast"]))
			p["hp"] = min(p["maxHp"], p["hp"] + h)
			var fed: float = float(p["hp"]) - hp_f0   # issue 4651: a nearly whole carrier shows the hull it really gained
			if fed > 0: _emit_heal(p, fed, "feast")
			boonFx(p, "d_predator" if (p["side"] == "player" and hasBoon("d_predator")) else "h_feast", "+" + ns(fed) + " hull, +1 wing", -30)
	var death_event := {"t": "death", "unit": t["id"], "cause": t.get("killCause") if t.get("killCause") != null else "blast", "by": _uid(by)}
	# Presentation only. Ticks and things like rams have no killing weapon from the weapon table.
	var weapon: String = fatal.get("weapon_id", "")
	death_event["weapon"] = weapon if by != null and WPN.has(weapon) else ""
	if not fatal.is_empty():
		death_event["hit_stamp"] = fatal["timestamp"]
	if pd_craft: death_event["pd_craft"] = true   # visual cue only, after Last Stand and other death guards
	emit(death_event); hook("death", t)
	var tail = func():
		var of_by = ownerFx(by) if (by != null and not jt(t.get("isSq")) and by["side"] != t["side"]) else {}
		var cb = of_by.get("chainBoom") if not of_by.is_empty() else 0
		if jt(cb):
			var is_pyre = jt(of_by.get("pyreNova"))
			var rad = 3 if is_pyre else 2
			var boon_id = "L_ember" if is_pyre else "e_chain"
			var near = []
			for x in B["units"]:
				if not jt(x.get("dead")) and x["hp"] > 0 and x["side"] == t["side"] and not is_same(x, t) and hdist(x, t) <= rad: near.append(x)
			if near.size() > 0: logm(String(t["name"]) + "'s reactor goes up, scorching " + ns(near.size()) + " nearby ship" + ("s" if near.size() > 1 else "") + ".", pp(by))
			var cf = of_by.get("chainFire")
			var blast_targets := []
			var blast_kind := "pyre_nova" if is_pyre else "chain_boom"
			for x in near:
				if jt(x.get("dead")) or x["hp"] <= 0: continue
				var origin := _combat_source(by, {"id": blast_kind, "n": "Pyre of Stars" if is_pyre else "Reactor blast"})
				var loss := _hull_loss(x, cb)
				var blast := _take_hull(x, loss, origin)
				_quietHit(by, x, loss.hull, blast, blast_kind)
				blast_targets.append({"unit": x["id"], "hull": loss.hull, "shield": 0, "absorbed": loss.hull <= 0})
				if jt(cf) and not jt(x.get("isSq")):
					var cfd = max(10, 6 + z0(of_by.get("fireDmg"))) if is_pyre else (6 + z0(of_by.get("fireDmg")))
					var cft = max(3, 2 + z0(of_by.get("fireLong"))) if is_pyre else (2 + z0(of_by.get("fireLong")))
					if not jt(x["st"].get("fire")) or cfd >= z0(x["st"].get("fireDmg")): _combat_status(x, "fire", origin)
					x["st"]["fire"] = max(z0(x["st"].get("fire")), cft); x["st"]["fireDmg"] = max(x["st"]["fireDmg"] if jt(x["st"].get("fireDmg")) else 6, cfd)
					emit({"t": "burning", "unit": x["id"]})
					_emit_status_apply(x, "fire", int(x["st"]["fire"]), float(x["st"]["fireDmg"]))
				if is_pyre and not jt(x.get("isSq")):
					var had_xp := jt(x.get("pyre"))
					x["pyre"] = true
					if not had_xp: _emit_status_apply(x, "pyre", 0, 1.0)
				boonFx(x, boon_id, "−" + ns(loss.hull), -12)
				if x["hp"] <= 0: killUnit(x, by, false, blast)
			if not blast_targets.is_empty():
				emit_structured({"t": "aoe_blast", "kind": blast_kind, "origin": {"q": int(t["q"]), "r": int(t["r"])}, "faction": str(by["fac"]) if by != null else str(t["fac"]), "targets": blast_targets})
		logm(String(t["name"]) + " " + ("is shot down" if jt(t.get("isSq")) else "is destroyed") + ".", pe(t))
		checkEnd()
	if defer_tail: deferred.append(tail)
	else: tail.call()
func _layDeathWreck(t) -> void:
	var cells := []
	for h in footOf(t):
		var k = hkey(h.q, h.r)
		if not onBoard(h.q, h.r) or blocks(B["terrain"].get(k)): continue
		B["terrain"][k] = "hulk"
		_ter_was = null   # the hexId mirrors rebuild before they are read again
		cells.append(h)
	if cells.is_empty(): return
	t["hulk"] = true
	var e := {"t": "wreck", "unit": t["id"], "q": cells[0].q, "r": cells[0].r}
	if cells.size() > 1: e["bow"] = cells[1]
	emit(e)
	logm("The wreck of " + String(t["name"]) + " breaks into tumbling wreckage, blocking movement and line of fire.", "x", null, TERRAIN_WORDS.wreck_line(TB, String(t["name"])))
func sideCP(side) -> float:
	var s = 0.0
	for u in B["units"]:
		if u["side"] == side and not jt(u.get("isSq")) and not jt(u.get("dead")): s += float(u["t"]["cp"]) if jt(u["t"].get("cp")) else 1.0
	return s
func _byCpHp(a, c) -> float:
	var d = (float(c["t"]["cp"]) if jt(c["t"].get("cp")) else 1.0) - (float(a["t"]["cp"]) if jt(a["t"].get("cp")) else 1.0)
	return d if d != 0.0 else float(c["maxHp"] - a["maxHp"])
func setupObjective(type) -> void:
	var o = {"type": type if jt(type) else "rout", "score": 0, "escore": 0}
	if o.type == "defend" and not jt(B["map"].get("station")): o.type = "hold"
	if o.type == "hunt":
		var l = []
		for u in alive("enemy"):
			if not jt(u.get("isSq")): l.append(u)
		JSM.ssort(l, func(a, c): return _byCpHp(a, c))
		if l.size() > 0:
			l[0]["flagship"] = true; o["rounds"] = ENC_ROUNDS
		else: o.type = "rout"
	if o.type == "defend":
		o["hex"] = {"q": B["map"]["station"]["q"], "r": B["map"]["station"]["r"]}; o["hp"] = 5; o["hpMax"] = 5; o["rounds"] = ENC_ROUNDS
	if o.type == "intercept":
		var tr = []
		for u in B["units"]:
			if jt(u.get("transport")): tr.append(u)
		o["total"] = tr.size(); o["need"] = max(1, tr.size() - 1); o["exitR"] = boardBounds().r1; o["kill"] = 0; o["esc"] = 0
		if tr.size() == 0: o.type = "rout"
	if o.type == "break":
		var n = caps("player").size(); o["need"] = max(1, int(ceil(n / 2.0))); o["exitC"] = boardBounds().c1 - 1; o["out"] = 0
	if o.type == "flagship":
		var l = []
		for u in alive("enemy"):
			if not jt(u.get("isSq")): l.append(u)
		JSM.ssort(l, func(a, c): return _byCpHp(a, c))
		if l.size() > 0: l[0]["flagship"] = true
		else: o.type = "rout"
	if o.type == "hold":
		o["hex"] = B["map"].get("relay", offToAx(floori(BW / 2.0), floori(BH / 2.0)))
	B["obj"] = o
# ---------------- issue 4049 Package 3A: objectives and boss openings ----------------
func _pkg3aGuardFlagship() -> void:
	var o = B.get("obj"); var cfg: Dictionary = B["cfg"]
	if o == null or not (o.type == "hunt" or o.type == "flagship") or cfg.get("kind") == "boss" or str(cfg.get("fightGrade", "")) == "boss": return
	var quarry = null
	for u in caps("enemy"):
		if jt(u.get("transport")): continue
		if jt(u.get("flagship")): quarry = u
	if quarry == null or jt(quarry.get("boss")): return
	_pkg3aToughen(quarry, PKG3A_FLAG_HULL)
# Scale a fresh unit's hull (rebuilding its sections) and shields by k, keeping how full each is.
func _pkg3aToughen(u, k: float) -> void:
	var f: float = clamp_(float(u["hp"]) / maxf(1.0, float(u["maxHp"])), 0.0, 1.0)
	u["maxHp"] = JSM.jsround(float(u["maxHp"]) * k); u["hp"] = JSM.jsround(float(u["maxHp"]) * f)
	if u.get("sec") is Dictionary:
		u["sec"] = {"prow": {"max": JSM.jsround(u["maxHp"] * 0.3)}, "mid": {"max": JSM.jsround(u["maxHp"] * 0.45)}, "eng": {"max": JSM.jsround(u["maxHp"] * 0.25)}}
		for key in u["sec"].keys(): u["sec"][key]["hp"] = JSM.jsround(u["sec"][key]["max"] * f)
	if float(z0(u.get("shMax"))) > 0.0:
		u["shMax"] = JSM.jsround(float(u["shMax"]) * k); u["shp"] = JSM.jsround(float(z0(u.get("shp"))) * k); syncShields(u)
# Objective and boss warnings, after the contact lines.
func _pkg3aOpening(boss_grade: bool) -> void:
	var o = B.get("obj")
	if o != null and o.type == "break" and not boss_grade:
		logm("Getting ships out pays a clean extraction bonus. Pursuers enter from the rear in rounds 3 and 5.", "s")
	if boss_grade: bossCmdTick()   # check for an opening warning before the first move
# Boss approach on round one.
func _pkg3aEnemyMp(u) -> void:
	if jt(u.get("boss")) and int(B["round"]) == 1: u["mp"] = u["mp"] + 1
# Breakthrough pursuit: a warning in round 2, then a wave behind the fleet in rounds 3 (one hull) and 5 (two hulls), so
# extracting beats grinding the board clear.
func _pkg3aPursuit(o) -> void:
	var r := int(B["round"])
	if r == 2: logm("Pursuers close from the rear in round " + ns(PKG3A_BREAK_WAVES[0]) + ". Break through before the net tightens.", "x")
	var wave: int = PKG3A_BREAK_WAVES.find(r)
	if wave < 0 or int(z0(o.get("waves"))) > wave: return
	o["waves"] = wave + 1
	var fac = B["cfg"]["fac"]; var s = B["sector"] if jt(B.get("sector")) else 1
	var names := []
	for _i in range(wave + 1):
		var h = _pkg3aRearHex()
		if h == null: break
		var u = makeUnit("enemy", cheapHull(fac), {"scale": 1.0 + 0.12 * (s - 1), "dmg": 1.0 + 0.08 * (s - 1), "fac": fac})
		u["q"] = h.q; u["r"] = h.r; u["facing"] = 0; u["reinf"] = true; u["pursuit"] = true
		B["units"].append(u); names.append(String(u["name"]))
		if jt(B.get("cp0")): B["cp0"]["enemy"] = B["cp0"]["enemy"] + (u["t"]["cp"] if jt(u["t"].get("cp")) else 1)
	if names.is_empty(): return
	logm("Pursuit wave: " + " and ".join(PackedStringArray(names)) + (" close" if names.size() > 1 else " closes") + " from the rear.", "e")
# A free hex on the fleet's own (west) edge, nearest the middle row, for a pursuer.
func _pkg3aRearHex() -> Variant:
	var bb = boardBounds(); var occ = occMap(); var mr = floor((bb.r0 + bb.r1) / 2.0)
	var best: Variant = null; var bd = 1e9
	for h in boardHexes():
		var hc: float = h.q + floor(h.r / 2.0)
		if hc > bb.c0 + 2 or blocks(terr(h.q, h.r)) or occ.has(hkey(h.q, h.r)): continue
		var d: float = absf(h.r - mr) + (hc - bb.c0) * 0.5
		if d < bd: bd = d; best = h
	return best
# A boss repair that lands on full hull may bank its overflow as temporary hull, up to PKG3A_BOSS_TEMP_HULL of its max hull.
# That share is 0 since the Dec 17 2026 tune (boss timeouts rose from 1 to 8 in the A/B), so nothing banks, floats or logs.
# A banked hull lasts until the boss side's next turn starts (_pkg3aTempExpire), marked with the round it was banked in.
func _pkg3aBossOverhull(u, c, overflow: float) -> void:
	if overflow <= 0.0 or PKG3A_BOSS_TEMP_HULL <= 0.0: return
	var add := minf(overflow, float(JSM.jsround(float(u["maxHp"]) * PKG3A_BOSS_TEMP_HULL)) - float(z0(u.get("tempHp"))))
	if add <= 0.0: return
	u["tempHp"] = float(z0(u.get("tempHp"))) + add; u["pkg3aTempR"] = B["round"]
	flt(u, "+" + ns(add) + " temporary hull", "#ff8a6a", -34)
	logShow(String(u["name"]) + " (" + String(c["n"]) + ": +" + ns(add) + " temporary hull).", "e")
# At an enemy turn start in a later round than the boss banked its temporary hull, what is left fades. In alternating turns
# that is the next round's start (it soaks the rest of the round it was banked in); in classic turns the enemy turn of the
# next round (it soaks your next turn). Either way it is gone before the round after that: banked in round 2, none in round 4.
func _pkg3aTempExpire(u) -> void:
	if not u.has("pkg3aTempR") or float(B["round"]) <= float(u["pkg3aTempR"]): return
	var left := float(z0(u.get("tempHp")))
	u.erase("pkg3aTempR"); u.erase("tempHp")
	if left > 0.0: logShow(String(u["name"]) + "'s temporary hull fades (" + ns(left) + ").", "e")
func survivorsP() -> int:
	return count_player_survivors(B["units"])
static func count_player_survivors(units: Array) -> int:
	var n = 0
	for u in units:
		if player_ship_survives(u): n += 1
	return n
static func player_ship_survives(u: Dictionary) -> bool:
	return u["side"] == "player" and not jt(u.get("isSq")) and not jt(u.get("reinf")) and (not jt(u.get("dead")) or jt(u.get("exited")))   # issue 1560: the Garrison ally never turns a loss into a retreat
# R314: rules that measure from the station (defend, guns, guard, wing support) measure from its edge, not its centre.
# The edge distances match the old 7-hex station: damage and the guard ring 1 hex out (the hexes touching the station body),
# guns 4 hexes out, wing support 2 hexes out. The enemy pull aims one ring outside the damaging perimeter.
func stationRad() -> int:
	if B != null and jt(B.get("map")) and jt(B["map"].get("stationR")): return int(B["map"]["stationR"])
	return 0
func objZone(q, r):
	var o = B.get("obj") if B != null else null
	if o == null or not onBoard(q, r): return null
	if o.type == "break" and q + floor(r / 2.0) >= o.exitC: return "exit"
	if o.type == "intercept" and r >= o.exitR: return "texit"
	if o.type == "defend" and hdist({"q": q, "r": r}, o.hex) == stationRad() + 1: return "guard"
	return null
func _in_breakthrough_exit(u) -> bool:
	for h in footOf(u):
		if objZone(h.q, h.r) == "exit": return true
	return false
func stationFire(dq) -> void:
	var o = B.get("obj")
	if o == null or o.type != "defend": return
	var src = {"q": o.hex.q, "r": o.hex.r, "facing": 0}; var ts = []
	for u in caps("enemy"):
		if hdist(u, o.hex) <= stationRad() + 4: ts.append(u)
	JSM.ssort(ts, func(a, b): return hdist(a, o.hex) - hdist(b, o.hex))
	ts = ts.slice(0, 2)
	var att = {"side": "player", "dealt": 0, "kills": 0, "crit": 0, "fx": {}}
	var st_targets := []
	for t in ts:
		var qSt = shieldQuad(t, src); var shSt = float(z0(t.get("shp"))); var mSt := events.size()
		var r = applyHit(att, {"id": "station", "k": "battery", "crit": 0, "pierce": 0.2}, t, 12, qSt, _combat_source(null, {"id": "station", "n": "Station batteries"}, "Station batteries")); shieldDrained(t, shSt, qSt, mSt)   # issue 1481
		st_targets.append({"unit": t["id"], "hull": r.hull, "shield": r.shield, "absorbed": r.hull <= 0 and r.shield > 0})
		flt(t, "Station −" + ns(r.hull + r.shield), "#7fd6ff", -30)
		logm("Station batteries hit " + String(t["name"]) + ": " + ns(r.shield) + " shield, " + ns(r.hull) + " hull.", "p")
		if t["hp"] <= 0 and not jt(t.get("dead")):
			t["hp"] = 0; queueDeath(t, dq, r.combat_event)
	if not st_targets.is_empty():
		emit_structured({"t": "aoe_blast", "kind": "station_fire", "origin": {"q": int(o.hex.q), "r": int(o.hex.r)}, "faction": str(RUN.get("fac", "sunward")) if RUN != null else "sunward", "targets": st_targets})
func objAfterMove(u) -> void:
	var o = B.get("obj") if B != null else null
	if o == null or u == null or jt(u.get("dead")) or jt(u.get("isSq")): return
	if o.type == "break" and u["side"] == "player" and _in_breakthrough_exit(u):
		u["exited"] = true; u["dead"] = true; u["fled"] = true
		emit({"t": "fled", "unit": u["id"], "why": "exit"}); logm(String(u["name"]) + " breaks through and jumps clear.", "s"); checkEnd()
	elif o.type == "intercept" and jt(u.get("transport")) and objZone(u["q"], u["r"]) == "texit":
		u["dead"] = true; u["fled"] = true
		emit({"t": "fled", "unit": u["id"], "why": "exit"}); logm(String(u["name"]) + " gets through.", "e"); checkEnd()
# Issue 4161: what aiObjScore reads from the live fleets and the objective, not from the candidate hex. No ship moves while
# aiUnit scores its candidates, so it builds this once per activation and each fleet sort runs once.
class AiObjPrep:
	var rule := ""   # which score applies; empty scores nothing
	var o: Variant = null
	var ships: Array = []
	var mark: Variant = null
	var lead: Variant = null
	var lead_row: Variant = null
	var prog: Variant = null
	var press := 1.0
	var urg := 1.0
	var push := 1.0
	var held := false
func _aiObjPrep(u) -> AiObjPrep:
	var pre := AiObjPrep.new()
	var o = B.get("obj")
	pre.o = o
	if o == null or jt(u.get("isSq")): return pre
	if jt(u.get("transport")):
		pre.rule = "transport"; return pre
	var quarry = B.get("mapTrialQuarry")
	if quarry != null:
		if is_same(u, quarry):
			pre.rule = "quarry"; pre.ships = caps("player"); pre.mark = B["mapTrialBearing"]; return pre
		var station = u.get("mapTrialStart")
		if station != null:
			if B["round"] < 3 and not jt(quarry.get("dead")): pre.rule = "station"; pre.mark = station
			return pre
	if o.type == "hunt" and jt(u.get("flagship")):
		pre.rule = "hunt"; pre.ships = caps("player"); return pre
	var vet = aiVet(); pre.urg = aiObjUrgency(o) if vet else 1.0
	if o.type == "defend":
		pre.rule = "defend"; return pre
	if o.type == "break":
		var pl = caps("player")
		if pl.size() == 0: return pre
		pre.ships = pl
		var cols = []
		for p in pl: cols.append(p["q"] + floor(p["r"] / 2.0))
		pre.lead = JSM.amax(cols)
		# Issue 4049 Package 3A: the block hardens each round, so grinding the board costs more than breaking through;
		# a pursuer that came in behind the fleet runs it down
		pre.press = 1.0 + PKG3A_BREAK_PRESS * maxf(0.0, float(B["round"]) - 1.0)
		if jt(u.get("pursuit")):
			pre.rule = "pursuit"; return pre
		if not vet:
			pre.rule = "break"; return pre
		pre.rule = "break_vet"
		for p in pl:
			if p["q"] + floor(p["r"] / 2.0) == pre.lead:
				pre.lead_row = p["r"]; break
		if o.get("c0") == null: o["c0"] = boardBounds().c0
		var c0 = o.c0; pre.prog = clamp_((pre.lead - c0) / max(1, o.exitC - c0), 0, 1)
		return pre
	if o.type == "intercept":   # issue 1160: the two escorts nearest the convoy screen it at both levels; the rest fight
		var tr = []
		for x in B["units"]:
			if jt(x.get("transport")) and not jt(x.get("dead")): tr.append(x)
		if tr.is_empty(): return pre
		var dd = func(x): return _mind(x, tr, 99)
		var esc = []
		for x in caps("enemy"):
			if not jt(x.get("transport")): esc.append(x)
		JSM.ssort(esc, func(a, b):
			var df = dd.call(a) - dd.call(b)
			return df if df != 0 else (-1 if String(a["id"]) < String(b["id"]) else 1))
		var k = JSM.index_same(esc, u)
		if k < 0 or k > 1: return pre
		pre.rule = "screen"; pre.ships = tr; return pre
	if o.type == "hold":   # issue 1160: the role split runs at both levels; urgency stays Veteran
		var mine = []
		for x in caps("enemy"):
			if not jt(x.get("transport")): mine.append(x)
		JSM.ssort(mine, func(a, b):
			var dd = hdist(a, o.hex) - hdist(b, o.hex)
			return dd if dd != 0 else (-1 if String(a["id"]) < String(b["id"]) else 1))
		var k = JSM.index_same(mine, u)
		# The nearest ships close on the ring when the player is within three hexes or has scored.
		var near := false
		for p in caps("player"):
			if hdist(p, o.hex) <= 3: near = true; break
		var ring := 0
		for e in mine:
			if not is_same(e, u) and hdist(e, o.hex) <= 1: ring += 1
		# a third joins once you have scored and fewer than two of them are on the ring
		var contest: bool = (k >= 0 and k <= 1) or (k == 2 and float(o["score"]) >= 1.0 and ring < 2)
		if contest and (near or float(o["score"]) >= 1.0):
			pre.rule = "ring"; pre.push = pre.urg * (1.0 + 0.5 * minf(2.0, float(o["score"]))); return pre
		if k < 0 or k > 1:
			pre.rule = "stand_off"; return pre
		var contested = false
		for p in caps("player"):
			if hdist(p, o.hex) <= 1: contested = true
		pre.rule = "hold"; pre.held = hdist(u, o.hex) <= 1 and not contested
	return pre
# The objective pull on ship u at candidate v. Callers that score one hex can leave pre out.
func aiObjScore(u, v, pre: AiObjPrep = null) -> float:
	if pre == null: pre = _aiObjPrep(u)
	var o = pre.o
	match pre.rule:
		"": return 0.0
		"transport": return -(o.exitR - v.r) * 14.0
		"quarry": return minf(_mind(v, pre.ships, 30), 9) - 10 * hdist(v, pre.mark)
		"station": return -80 * hdist(v, pre.mark)
		"hunt": return min(_mind(v, pre.ships, 30), 9) * 3.0
		"defend": return -max(0, hdist(v, o.hex) - (stationRad() + 2)) * 3.0 * pre.urg
		"pursuit": return -_mind(v, pre.ships, 30) * 1.5 * pre.press
		"break": return -max(0, pre.lead + 1 - (v.q + floor(v.r / 2.0))) * 1.2 * pre.press
		"break_vet":
			var c = v.q + floor(v.r / 2.0)
			return -(max(0, pre.lead + 1 - c) * 1.2 + max(0, absf(v.r - pre.lead_row) - 2) * 0.5) * (1 + 1.5 * pre.prog) * pre.press
		"screen":
			var d = _mind(v, pre.ships, 99)
			return 0.0 if d >= 99 else -max(0, d - 3) * 1.5
		"ring":
			var d = hdist(v, o.hex)
			return -float(d) * 3.0 * pre.push + (PKG3A_RING_BONUS * pre.push if d <= 1 else 0.0)
		"stand_off": return -max(0, hdist(v, o.hex) - 5) * 0.4
		"hold":
			var d = hdist(v, o.hex)
			return -d * 1.6 * pre.urg + (4.0 if (pre.held and d <= 1) else 0.0)
	return 0.0
func aiObjUrgency(o) -> float:
	var done: float = clamp_((float(B["round"] if jt(B.get("round")) else 1) - 1.0) / float(o["rounds"] if jt(o.get("rounds")) else ENC_ROUNDS), 0.0, 1.0)
	if o.type == "defend": return 1.0 + done * 1.2 + (0.6 if o["hp"] <= 2 else 0.0)
	if o.type == "hold": return 1.0 + done * 0.8 + (0.5 if o["score"] >= 1 else 0.0) + (0.8 if o["score"] >= 2 else 0.0) + (0.4 if o["escore"] >= 2 else 0.0)   # issue 4049 Package 3A: +0.5 once you have scored
	return 1.0
func objectiveTick(_dq) -> void:
	var o = B.get("obj")
	if o == null or jt(B.get("over")): return
	if o.type == "defend":
		if B["round"] > o["rounds"]:
			checkEnd() # No extra integrity tick after the final round.
			return
		var near = []
		for u in caps("enemy"):
			if hdist(u, o.hex) <= stationRad() + 1: near.append(u)
		if near.size() > 0:
			o["hp"] = max(0, o["hp"] - near.size()); logm(ns(near.size()) + " enemy ship" + ("s" if near.size() > 1 else "") + " at the station. Integrity " + ns(o["hp"]) + "/" + ns(o["hpMax"]) + ".", "e")
		if o["hp"] > 0 and B["round"] <= o["rounds"]: stationFire(_dq)
		checkEnd(); return
	if o.type == "hunt":
		if B["round"] > o["rounds"]:
			var f = null
			for u in B["units"]:
				if jt(u.get("flagship")) and u["side"] == "enemy" and not jt(u.get("dead")):
					f = u; break
			if f != null:
				f["dead"] = true; f["fled"] = true; o["escaped"] = true
				emit({"t": "fled", "unit": f["id"], "why": "escape"}); logm(String(f["name"]) + " jumps out. Its escorts follow.", "e")
		checkEnd(); return
	if o.type == "break": _pkg3aPursuit(o)
	if o.type != "hold": return
	var p = false; var e = false
	for u in alive("player"):
		if not jt(u.get("isSq")) and hdist(u, o.hex) <= 1: p = true
	for u in alive("enemy"):
		if not jt(u.get("isSq")) and hdist(u, o.hex) <= 1: e = true
	if p and not e:
		o["score"] = o["score"] + 1; logm("You hold the relay (" + ns(o["score"]) + "/3).", "p")
	elif e and not p:
		o["escore"] = o["escore"] + 1; logm("The enemy holds the relay (" + ns(o["escore"]) + "/3).", "e")
	elif p and e: logm("The relay is contested.", "x")
	checkEnd()
# While one blow lands its deaths. Kept here and not in B: they never outlive the blow, and B is saved and hashed.
var _end_hold := false     # checkEnd waits until the blow is over, so every death and rise is settled before a win brings ships back (ramUnit, counter-fire, the spinal cannon, roundStartBoth)
var _loss_waits := false   # your ticks (roundStartBoth): a win still counts at once, a loss is only noted in _loss_due
var _loss_due := false
func _loss_held() -> bool:
	if _loss_waits: _loss_due = true
	return _loss_waits
func checkEnd() -> void:
	if _end_hold: return
	checkEndRules()   # scheduleBattleEnd: the end screen is presentation
	if B != null and jt(B.get("over")) and B["over"] == "win":   # issue 4552: also for a ship that falls just after the winning kill, in the same blow
		for u in B["units"]:
			if jt(u.get("dead")) and u["side"] == "player" and u.get("riseAt") != null and not jt(u.get("fled")): legionRise(u, true)
# Issue 1479: capitals reassembling (Eclipse legion) that rise next round; the end checks count them as present
func risers(side) -> int:
	var n := 0
	for u in B["units"]:
		if jt(u.get("dead")) and u["side"] == side and u.get("riseAt") != null and not jt(u.get("fled")) and not jt(u.get("isSq")): n += 1
	return n
func riserCP(side) -> float:
	var s := 0.0
	for u in B["units"]:
		if jt(u.get("dead")) and u["side"] == side and u.get("riseAt") != null and not jt(u.get("fled")) and not jt(u.get("isSq")): s += float(u["t"]["cp"]) if jt(u["t"].get("cp")) else 1.0
	return s
func _has_reserve(side) -> bool:
	for u in B["units"]:
		if u["side"] == side and not jt(u.get("dead")) and jt(u.get("treeOff")): return true
	return false

func _set_battle_end(outcome: String, cause: String) -> void:
	if B.has("locked_blast"): _cancel_blast("battle_end")
	B["over"] = outcome
	end_cause = cause

func checkEndRules() -> void:
	if jt(B.get("over")): return
	# Issue 1885: the boss must die, even when its escorts put the fleet below the rout line by fleeing.
	var bossBattle: bool = jt(B.get("cfg")) and B["cfg"].get("kind") == "boss"
	var bossDown := false
	if bossBattle:
		for u in B["units"]:
			if u["side"] != "enemy" or not jt(u.get("boss")): continue
			bossDown = jt(u.get("dead"))
			if not bossDown: break
	var o = null if bossBattle else B.get("obj")
	# Escaping objectives also leave the board when there are no escorts.
	if o != null and o.type == "hunt" and jt(o.get("escaped")):
		_set_battle_end("win", "flagship_escaped")
		B["partial"] = true; logm("The flagship got away. Its escorts withdraw.", "e"); return
	if o != null and o.type == "intercept":
		var kill = 0; var esc = 0
		for u in B["units"]:
			if not jt(u.get("transport")): continue
			if jt(u.get("dead")) and not jt(u.get("fled")): kill += 1
			if jt(u.get("fled")): esc += 1
		o["kill"] = kill; o["esc"] = esc
		if esc > o.total - o.need:
			_set_battle_end("win", "convoy_escaped"); B["partial"] = true; logm("Enough transports got through. The escorts break off.", "e"); return
	if (not bossBattle or bossDown) and caps("enemy").size() == 0 and risers("enemy") == 0:   # issue 1479: an Eclipse wreck rising next round is still in the fight
		_set_battle_end("win", "boss" if bossBattle else "enemy_gone"); return
	if o != null and o.type == "break":
		var out = 0
		for u in B["units"]:
			if jt(u.get("exited")): out += 1
		o["out"] = out
		if out >= o.need:
			B["extracted"] = out   # issue 4049 Package 3A: the campaign pays a clean extraction bonus
			_set_battle_end("win", "breakthrough"); logm(ns(out) + " ship" + ("s" if out > 1 else "") + " broke through. The fleet jumps clear.", "s"); return
		if out > 0 and caps("player").size() + risers("player") + out < o.need:
			if _loss_held(): return
			_set_battle_end("loss", "breakthrough_short"); B["withdraw"] = true; logm("Too few ships can still get through. The survivors jump clear.", "e"); return
	# Issue 3796 (R579, Ryan Dec 13 2026): the boss's death wins a boss battle, even in the blow that takes the last capital.
	if bossBattle and bossDown:
		_set_battle_end("win", "boss"); B["routed"] = true; logm("The flagship is gone. Its escorts break and flee.", "s"); return
	# Issue 4552: the battle's target dying in the blow that takes your last ship is a win too. Only then does a dead fleet lose, whatever the rout line says.
	if o != null and o.type == "intercept" and o["kill"] >= o.need:
		_set_battle_end("win", "convoy_broken"); B["routed"] = true; logm("The convoy is broken. The escorts break off.", "s"); return
	if o != null and o.type == "hunt":
		var f = null
		for u in B["units"]:
			if jt(u.get("flagship")) and u["side"] == "enemy":
				f = u; break
		if f != null and jt(f.get("dead")):
			_set_battle_end("win", "flagship")
			B["routed"] = true; logm("The flagship is destroyed. Its escorts scatter.", "s")
			return
	if o != null and o.type == "flagship":
		var any = false
		for u in B["units"]:
			if jt(u.get("flagship")) and u["side"] == "enemy" and not jt(u.get("dead")): any = true
		if not any:
			_set_battle_end("win", "flagship"); B["routed"] = true; logm("The enemy flagship is gone. The rest of their fleet scatters.", "s"); return
	if caps("player").size() == 0 and risers("player") == 0 and not _has_reserve("player"):
		if not _loss_held(): _set_battle_end("loss", "fleet_lost")
		return
	if bossBattle: return
	if o != null and o.type == "defend":
		if o["hp"] <= 0:
			_set_battle_end("loss", "station_lost"); B["withdraw"] = true; logm("The station falls. Your fleet is forced to withdraw.", "e"); return
		if B["round"] > o["rounds"]:
			_set_battle_end("win", "station_held"); logm("The station holds. The enemy withdraws.", "s"); return
	if jt(B.get("obj")) and B["obj"].type == "hold":
		if B["obj"]["score"] >= 3:
			_set_battle_end("win", "relay_held"); logm("The relay is yours. The enemy withdraws.", "s"); return
		if B["obj"]["escore"] >= 3:
			_set_battle_end("loss", "relay_lost"); B["withdraw"] = true; logm("The enemy secures the relay. Your fleet is forced to withdraw.", "e"); return
	if not jt(B.get("cp0")) or (o != null and (o.type == "intercept" or o.type == "hunt")): return
	if sideCP("enemy") + riserCP("enemy") <= B["cp0"]["enemy"] * 0.35 and not jt(B.get("hunterNoRout")):   # issue 1479: a wreck rising next round still counts toward the rout line   # R42: a Voidsworn or Deathless Hunter fights to the last hull
		_set_battle_end("win", "rout"); B["routed"] = true; logm("The enemy fleet breaks and flees.", "s")

# ======================= orders, commands, abilities =======================
func canOrder(u, o) -> bool:
	if not ORDERS.has(o) or jt(u.get("dead")) or jt(u.get("order")) or jt(u.get("braced")): return false
	if o == "brace":
		if jt(u.get("isSq")) or jt(u.get("postFire")) or unitDisarmed(u): return false
		if B != null and u.get("m3NoBrace") != null and u["m3NoBrace"] == B["round"]: return false   # issue 1650 No Shelter on the Roll
		if TB.FAC_GATES.has(u.get("fac")) and jt(TB.FAC_GATES[u["fac"]].get("noBrace")): return false
		for w in u["weapons"]:
			if jt(w.get("fired")) and w["k"] != "flak": return false
		return true
	return false
func giveOrder(u, o) -> void:
	if not canOrder(u, o): return
	_giveOrder_raw(u, o); hook("order", u)
func _giveOrder_raw(u, o) -> void:
	if not canOrder(u, o): return
	undoSpend()
	if jt(B.get("usage")) and u["side"] == "player": B["usage"]["ord"][o] = z0(B["usage"]["ord"].get(o)) + 1
	u["order"] = o
	emit({"t": "order", "unit": u["id"], "order": o})
	if o == "brace":
		fstat(u["fac"], "braces"); u["braced"] = true; u["mp"] = 0; flt(u, "Braced", "#7fd6c8", -24)
		for w in u["weapons"]: w["fired"] = true
		braceCover(u); relayCover(u)   # issue 1653 Brace Shield Relay
		_apply_bastion(u)
	logm(String(u["name"]) + ": " + String(ORDERS[o]["n"]) + ".", pp(u))
func abilityCd(u) -> float: return max(1, ABILITIES[u["ab"]]["cd"] - z0(u["fx"].get("cdMod")) - (1 if (u.get("side") == "player" and u["ab"] != "launch" and rfx("coolant") > 0) else 0))   # issue 1653 Cracked Coolant Manifold
func liveFrom(u) -> Callable:
	var b0 = B; var ep = z0(B.get("epoch")) if B != null else 0
	return func(): return is_same(B, b0) and (z0(B.get("epoch")) if B != null else 0) == ep and (u == null or not jt(u.get("dead")))
func cmdDesc(c, tier, fac) -> String:
	if c == null: return ""
	var v = cmdPow(c["id"], tier); var car = "carrier" if fac == "chorus" else "launch ship"; var sq = "spore wing" if fac == "chorus" else "squadron"
	var pct = func(x): return ns(JSM.jsround(x * 100.0)) + "%"
	match c["id"]:
		"barrage": return "Every ship fires a free extra volley right now at the best target in range" + ((", with +" + pct.call(v) + " damage") if jt(v) else "") + ". Its normal shots this round still happen."
		"hunt":
			var damage := "Every ship deals +%s damage for the rest of this round." % pct.call(v)
			if fac == "eclipse": return damage + " Any ships carrying torpedoes reload them at once."
			if fac == "meridian": return damage
			return "Torpedoes reload at once and every ship deals +%s damage for the rest of this round." % pct.call(v)
		"scramble": return "Every " + car + " launches " + ("two extra wings" if tier >= 2 else "an extra wing") + " right now if there is room nearby, even past its hangar limit. Then every " + sq + " you have makes a bonus attack immediately, with +" + pct.call(v) + " damage."
		"iron": return ("Your ships take " + pct.call(v) + " less hull damage for the rest of this round.") if (fac == "chorus" or fac == "eclipse") else ("All shields refill and your ships take " + pct.call(v) + " less hull damage for the rest of this round.")
		"restore": return "Every ship repairs " + pct.call(v) + " of its hull right now."
		"surge": return "Every ship gains +" + ns(v) + " movement and " + ("+2 turns" if tier >= 2 else "+1 turn") + " this round, and enemy fire loses 20 accuracy against you."
	return String(c.get("d")) if jt(c.get("d")) else ""
func bossCmdText(c, fac) -> String: return cmdDesc(c, 1, fac).replace("your ships", "its ships").replace("against you", "against them").replace("Every ship", "Every enemy ship")
func cmdTier(rounds_ahead: int = 0) -> float:
	if B == null or B["round"] < 1: return 0.0
	if jt(B.get("cmdUsed")) and rfx("spare") > 0 and not jt(B.get("spareUsed")): return 0.0
	var bonus = 0; var lost = 0
	for u in B["units"]:
		if u["side"] == "player" and not jt(u.get("dead")) and jt(u.get("fx")) and jt(u["fx"].get("cmdTier")): bonus = 1
		if u["side"] == "player" and not jt(u.get("isSq")) and not jt(u.get("transport")) and jt(u.get("dead")) and not jt(u.get("exited")): lost = 1   # issue 1560: a ship that broke through is not a loss
	var t = max(0, min(2, B["round"] + rounds_ahead - 1 + bonus + lost - (1 if heatOn("h_cmd") else 0)))
	if capMastery() >= 2 and not jt(B.get("cmdUsed")): t = min(2, t + 1)   # issue 1650 Mastery II: the battle's first Command is one tier stronger
	if rfx("bossCmd") > 0 and not jt(B.get("cmdUsed")): t = min(2, t + int(rfx("bossCmd")))   # issue 4942 Daybreak Ignition Core
	return t
# ---------- admiral tree effects (issue #305 job 1: H0 plumbing, H1 choice, H2 counters, H3 next round) ----------
# Issue 4567: branch A and the capstones are the Command's own skills, so with a Second Command equipped (Mastery III) the
# same slots come from the admiral that Command belongs to. Branches B and C are fleet and flagship doctrine and never move.
func treeCommandId(own: String) -> String:
	var c = RUN.get("cmdOverride")
	if not (c is Dictionary) or not ADMIRALS.has(own): return own
	var fac = ADMIRALS[own].get("fac"); var k := riderOf(c)
	if ADMIRALS.has(k) and LINEAGE_TREES.has(k) and ADMIRALS[k].get("fac") == fac: return k
	if ADMIRALS[own].get("cmd") is Dictionary and ADMIRALS[own]["cmd"].get("id") == c.get("id"): return own
	for a in ADMIRALS:   # an old save can carry a Command under a name it no longer has
		if ADMIRALS[a].get("fac") == fac and LINEAGE_TREES.has(a) and ADMIRALS[a].get("cmd") is Dictionary and ADMIRALS[a]["cmd"].get("id") == c.get("id"): return a
	return own
func treeBuild() -> Array:
	var out = []; if RUN == null or RUN.get("lineage") == null: return out
	var L = RUN["lineage"]; if not (L is Dictionary) or not LINEAGE_TREES.has(L.get("id")): return out
	var own := str(L["id"]); var cmd_id := treeCommandId(own)
	var picks = L.get("picks")
	if picks is Array:
		for pick in picks:
			var slot = str(pick).trim_prefix(own + ":")  # #335: old saves and the campaign store short picks ("A:0:0"); TREE_FX is keyed "admiral:A:0:0"
			var key = (cmd_id if slot.begins_with("A:") else own) + ":" + slot
			if TREE_FX.has(key):
				var s = TREE_FX[key].duplicate(true); s["key"] = key; out.append(s)
	if L.get("capstone") != null:
		var key = cmd_id + ":cap:" + str(int(L["capstone"]))
		if TREE_FX.has(key):
			var s2 = TREE_FX[key].duplicate(true); s2["key"] = key; out.append(s2)
	return out
func treeSkill(k) -> Variant:
	if _evc: return _tree_skills.get(k)
	if B == null or B.get("tree") == null: return null
	for s in B["tree"]:
		if s.get("k") == k: return s
	return null
func treeHas(k) -> bool: return treeSkill(k) != null
# False when every treeSkill call would answer null, so a rule can skip a run of them at once.
func _any_skill() -> bool:
	if _evc: return not _tree_skills.is_empty()
	return B != null and B.get("tree") != null and not B["tree"].is_empty()
func treeName(key) -> String:
	var p = str(key).split(":"); var id = p[0]; var b = p[1]
	var tree = LINEAGE_TREES.get(id)
	if tree == null: return str(key)
	if b == "cap":
		var c0 = int(p[2]); var caps = tree.get("capstones", [])
		return str(caps[c0]["n"]) if c0 < caps.size() else str(key)
	var t = int(p[2]); var c = int(p[3])
	var br = tree["branches"].get(b)
	if br == null: return str(key)
	var tiers = br.get("tiers", [])
	if t >= tiers.size(): return str(key)
	var pair = tiers[t]
	return str(pair[c]["n"]) if c < pair.size() else str(key)
func treeFx(u, kind, txt) -> void:
	var s = treeSkill(kind); if s == null or B == null: return
	if B.get("treeStats") == null: B["treeStats"] = {}
	B["treeStats"][s["key"]] = z0(B["treeStats"].get(s["key"])) + 1
	if B.get("tr") == null: B["tr"] = {}
	if B["tr"].get("logged") == null: B["tr"]["logged"] = {}
	if not jt(B["tr"]["logged"].get(s["key"])):
		B["tr"]["logged"][s["key"]] = 1; var nm = treeName(s["key"])
		flt(u, nm + ": " + str(txt), "#e8c66a", -60)
		logm("Lineage: " + nm + ". " + str(txt), "p" if (u != null and u.get("side") == "player") else "e")
func treeAddVal(u, key, v) -> float:
	if not TB.FX_CAPS.has(key): return float(v)
	var have = z0(u["fx"].get(key)) if (u != null and jt(u.get("fx"))) else 0.0
	return max(0.0, min(float(v), float(TB.FX_CAPS[key]) - have))
# Eclipse (issue #305 job 3): H8 hull cut, H9 repair and H11 movement helpers, one place each.
func treeFlagUnit() -> Variant:
	for x in B["units"]:
		if jt(x.get("pflag")) and not jt(x.get("dead")): return x
	var l = alive("player")
	return l[0] if l.size() > 0 else null
func treeMarkRepair(u) -> void:
	if B != null and B.get("tree") != null and B["tree"].size() > 0 and u != null and u.get("side") == "player" and not jt(u.get("isSq")):
		u["treeRepaired"] = 1; u["treeRepairedRound"] = B["round"]
# Hullbreakers (issue #305 job 5): H2 a missed torpedo reloads one turn sooner than normal
func treeSecondKnife(real, wi: int = -1) -> bool:
	if real == null or jt(real.get("dead")) or real["side"] != "player": return false
	if treeSkill("secondKnife") == null or not cmdActive("player", "hunt"): return false
	if wi >= 0 and wi < real["weapons"].size():
		var rw = real["weapons"][wi]
		if rw["k"] == "torp":
			rw["cdLeft"] = max(0, z0(rw.get("cdLeft")) - 1); treeFx(real, "secondKnife", "the second knife comes free"); return true
	for rw in real["weapons"]:
		if rw["k"] == "torp" and gt(rw.get("cdLeft"), 0):
			rw["cdLeft"] = max(0, z0(rw.get("cdLeft")) - 1); treeFx(real, "secondKnife", "the second knife comes free"); return true
	return false
func treeInEnemyRear(u) -> bool:
	for t in alive("enemy"):
		if not jt(t.get("isSq")) and shieldQuad(t, u) == 2: return true
	return false
func treeInEnemyFront(u) -> bool:
	for t in alive("enemy"):
		if not jt(t.get("isSq")) and inArc(t, u, "F"): return true
	return false
func treeRearApproach(u) -> Variant:
	var best = null; var bd = 1e9
	for t in alive("enemy"):
		if jt(t.get("isSq")): continue
		var d = hdist(u, t)
		if d < bd or (d == bd and best != null and str(t["id"]) < str(best["id"])): bd = d; best = t
	if best == null: return null
	var d2 = DIRS[(int(best["facing"]) + 3) % 6]; return {"q": int(best["q"]) + int(d2[0]), "r": int(best["r"]) + int(d2[1])}
func treeStepToward(u, goal, steps) -> int:
	var moved = 0
	for s in range(int(steps)):
		var best = null; var bd = hdist(u, goal); var occ = occMap()
		for d in DIRS:
			var nq = int(u["q"]) + int(d[0]); var nr = int(u["r"]) + int(d[1])
			if _fp2(u):   # R497
				if not footFits(u, nq, nr, u["facing"], occ): continue
			elif not onBoard(nq, nr) or blocks(terr(nq, nr)) or occ.has(hkey(nq, nr)): continue
			var dd = hdist(posView(u, nq, nr), goal)
			if dd < bd: bd = dd; best = {"q": nq, "r": nr}
		if best == null: break
		u["q"] = best["q"]; u["r"] = best["r"]; moved += 1
	if moved > 0: objAfterMove(u)
	return moved
# H3: the Sunward Glass capstone 1 volley returns at the next round start; the turn flows call this one place after a player start
func treeRoundFx() -> void:
	if B == null or jt(B.get("over")): return
	if capM3("livingRelay"):   # issue 1650 Secondary Sync Node: say so the first time a ship is synced only through the relay
		var aR = syncAnchor("player")
		if aR != null:
			for uR in alive("player"):
				if not jt(uR.get("isSq")) and hdist(uR, aR) > syncR("player") and inSync(uR): m3Fx(uR, "livingRelay", "synced through the relay ship"); break
	for uF in alive("player"):   # issue 1650 Stored in the Facets: the temporary hull stays and adds as much overshield, to 125%
		if z0(uF.get("m3Facet")) <= 0: continue
		var amF = float(uF["m3Facet"]); uF.erase("m3Facet")
		uF["tempHp"] = max(z0(uF.get("tempHp")), amF)
		if not _takes_refill(uF): continue
		var capF = float(JSM.jsround(float(uF["shMax"]) * 1.25)); var v = min(capF, float(z0(uF.get("shp"))) + amF)
		if v > float(z0(uF.get("shp"))): uF["shp"] = v; syncShields(uF); m3Fx(uF, "facetLit", "the facets store the light")
	if B.get("treeStrikeRound") == B["round"]:
		for sq in alive("player"):
			if jt(B.get("over")): break
			if not jt(sq.get("isSq")) or not jt(sq.get("treeStrikeNow")) or jt(sq.get("dead")): continue
			sq["treeStrikeNow"] = 0
			if treeWingStrikeNow(sq): treeFx(sq, "secondWave", "the held wing strikes")
		B["treeStrikeRound"] = 0
	if treeSkill("wingReserve") != null:   # issue 4567: the held wing makes the Command's bonus attack now, at the Command's damage, and still flies this round
		for sqR in alive("player"):
			if jt(B.get("over")): break
			if not sqR.has("treeFirstStrike") or jt(sqR.get("dead")): continue
			var had = sqR.get("treeBonus"); sqR["treeBonus"] = z0(had) + float(sqR["treeFirstStrike"]); sqR.erase("treeFirstStrike")
			var bR = B; emit({"t": "activation", "unit": sqR["id"], "side": "player"}); sqAct(sqR)
			if had == null: sqR.erase("treeBonus")
			else: sqR["treeBonus"] = had
			if not is_same(B, bR): return
			if jt(sqR.get("dead")): continue
			sqR["activated"] = false; sqR["mp"] = sqR["speed"]
			for wR in sqR["weapons"]:
				wR["fired"] = false; wR["cdLeft"] = 0
			treeFx(sqR, "wingReserve", "the held wing strikes")
	if B.get("treeForgeRound") == B["round"] and B.get("treeForgeList") != null:
		var listF = B["treeForgeList"]; B["treeForgeRound"] = 0; B["treeForgeList"] = null; var sF = treeSkill("forgeAhead")
		for eF in listF:
			if jt(B.get("over")): break
			var tgtF = null
			for xF in B["units"]:
				if xF["id"] == eF.get("tid") and not jt(xF.get("dead")): tgtF = xF; break
			if tgtF == null: continue
			var sqF = null
			for xF2 in alive("player"):
				if jt(xF2.get("isSq")) and jt(xF2.get("extra")) and xF2.get("parent") == eF.get("carrier") and not jt(xF2.get("dead")): sqF = xF2; break
			if sqF == null: continue
			var oldB = sqF.get("treeBonus")
			if sF != null: sqF["treeBonus"] = z0(oldB) + treeAddVal(sqF, "sqPct", sF["n"])
			if treeWingStrikeAt(sqF, tgtF): treeFx(sqF, "forgeAhead", "one wing per carrier strikes again")
			sqF["treeBonus"] = oldB
		if capM3("forgeAhead") and not jt(m3S().get("forge")) and not jt(B.get("over")):
			m3S()["forge"] = 1; B["treePending"].append({"k": "forgeAhead", "r": B["round"], "list": listF}); m3Fx(treeFlagUnit(), "forgeAhead", "the forge casts once more next round")   # issue 1650 Mastery III
	if B.get("treeDebtRound") == B["round"]:   # issue 4567: the held volley is the whole Command, so every volley skill and both capstones act on it
		B["treeDebtRound"] = 0
		var bD = B; B["treeDebtDue"] = 1
		runCommand("player", commandFor("player"), int(z0(B.get("treeDebtTier"))))
		bD["treeDebtDue"] = 0
		if is_same(B, bD) and not jt(B.get("over")): treeFx(treeFlagUnit(), "debtDue", "held volley fires")
	if jt(B.get("treeSpatRound")) and B["treeSpatRound"] == B["round"]:
		B["treeSpatRound"] = 0
		var bS = B; B["volleyMul"] = {"side": "player", "m": 1.0}
		for idS in (B.get("treeSpatIds") if B.get("treeSpatIds") != null else []):
			var uS = null
			for x in B["units"]:
				if x["id"] == idS and not jt(x.get("dead")) and not jt(x.get("isSq")): uS = x; break
			if uS == null or jt(B.get("over")): continue
			treeFreeVolleyShip(uS, "enemy", true)
		if is_same(B, bS): B["volleyMul"] = null
		if is_same(B, bS) and not jt(B.get("over")): treeFx(treeFlagUnit(), "spatRounds", "held acid volley fires")   # Voice T2b: the held half volley fires at half damage
	if not jt(B.get("treeNoonRound")) or B["treeNoonRound"] != B["round"]: return
	B["treeNoonRound"] = 0
	var quarter = jt(B.get("m3NoonQ")); B.erase("m3NoonQ")
	var b0 = B; B["volleyMul"] = {"side": "player", "m": 0.5 if quarter else 1.0}   # issue 1650 Third Noon Echo: half of the half volley
	for u in alive("player"):
		if jt(u.get("isSq")): continue
		if jt(B.get("over")): break
		treeFreeVolleyShip(u, "enemy", true)
	if is_same(B, b0): B["volleyMul"] = null
	if is_same(B, b0) and not jt(B.get("over")): treeFx(treeFlagUnit(), "noonRepeat", "the noon volley returns")
	if quarter and is_same(B, b0) and not jt(B.get("over")): m3Fx(treeFlagUnit(), "noonRepeat", "noon echoes a third time at quarter damage")
func treeChoice(kind) -> Variant:
	if B == null: return null
	var tc = B.get("treeChoices"); var c = tc.get(kind) if tc is Dictionary else null
	if c != null:
		for x in B["units"]:
			if x["id"] == c and not jt(x.get("dead")): return x
	var l = []
	if kind == "carrier" or kind == "brood":
		for x in alive("player"):
			if not jt(x.get("isSq")) and x.get("ab") == "launch": l.append(x)
		JSM.ssort(l, func(a, b):
			var d = z0(b.get("hangar")) - z0(a.get("hangar"))
			if d != 0: return d
			return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	elif kind == "enemy":
		for x in alive("enemy"):
			if not jt(x.get("isSq")): l.append(x)
		JSM.ssort(l, func(a, b):
			var d = b["maxHp"] - a["maxHp"]
			if d != 0: return d
			return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	elif kind == "ship" or kind == "friend":
		for x in alive("player"):
			if not jt(x.get("isSq")): l.append(x)
		JSM.ssort(l, func(a, b):
			var d = (a["hp"] / max(1.0, a["maxHp"])) - (b["hp"] / max(1.0, b["maxHp"]))
			if d != 0: return d
			return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	elif kind == "reserve":
		for x in alive("player"):
			if not jt(x.get("isSq")) and not jt(x.get("pflag")): l.append(x)
		JSM.ssort(l, func(a, b):
			var d = (a["hp"] / max(1.0, a["maxHp"])) - (b["hp"] / max(1.0, b["maxHp"]))
			if d != 0: return d
			return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	elif kind == "largest":
		for x in alive("player"):
			if not jt(x.get("isSq")) and x.get("ab") != "launch" and not (z0(x.get("hangar")) > 0): l.append(x)
		JSM.ssort(l, func(a, b):
			var d = b["maxHp"] - a["maxHp"]
			if d != 0: return d
			return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	elif kind == "other":
		for x in alive("player"):
			if not jt(x.get("isSq")) and not jt(x.get("pflag")): l.append(x)
		JSM.ssort(l, func(a, b):
			var d = (a["hp"] / max(1.0, a["maxHp"])) - (b["hp"] / max(1.0, b["maxHp"]))
			if d != 0: return d
			return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	return l[0] if l.size() > 0 else null
# Issue 529: the yes or no prompt for a "you may" skill (TREE_MAY), battle.js treeMay. With no answer the pick does what it did before.
func treeMay(k) -> Variant:
	var s = treeSkill(k)
	if s == null: return null
	var m = B.get("treeMay") if B != null else null
	return null if (m is Dictionary and m.get(s["key"]) == false) else s
func treeAskCommand(side) -> bool:   # opens the next unanswered prompt for the player's Command in B.treeAsk
	if B == null: return false
	if B.get("treeAsk") != null: return true
	if side != "player" or jt(B.get("over")) or B.get("tree") == null or B["tree"].size() == 0: return false
	var c = commandFor(side)
	if c == null: return false
	for s in B["tree"]:
		var m = TB.TREE_MAY.get(s["k"])
		if m == null or m["cmd"] != c["id"]: continue
		if B.get("treeMay") is Dictionary and B["treeMay"].get(s["key"]) != null: continue
		B["treeAsk"] = {"kind": "may", "key": s["key"], "n": treeName(s["key"]), "q": m["q"], "opts": [{"id": "yes", "n": m["yes"]}, {"id": "no", "n": m["no"]}], "then": "command"}
		return true
	return false
# Roles Assigned at Hatching (the four Chorus B:0:0 rows): strike +10 aim, screen +10 evasion, mend 10% stronger repair and regrowth
func treeRole(u) -> Variant:
	return u["treeRole"] if (u != null and not jt(u.get("isSq")) and u.get("side") == "player" and jt(u.get("treeRole")) and treeSkill("roles") != null) else null
func treeRoleMul(u) -> float:
	var s = treeSkill("roles")
	return 1.0 + float(s["m"]) if (s != null and treeRole(u) == "mend") else 1.0
func treeMend(u, hull) -> Variant:   # issue 4567: small hulls regrow a few points, so the mend bonus always adds at least 1
	var m := treeRoleMul(u)
	if m == 1.0 or hull <= 0: return hull
	treeFx(u, "roles", "mend: the repair is 10% stronger")
	return max(float(hull) + 1.0, JSM.jsround(hull * m))
func treeScreenEv(t) -> float:
	var s = treeSkill("roles")
	return treeAddVal(t, "ev", s["n"]) if (s != null and treeRole(t) == "screen") else 0.0
func treeCanChangeRole(u) -> bool:
	return B != null and not jt(B.get("over")) and treeSkill("roles") != null and u != null and not jt(u.get("dead")) and not jt(u.get("isSq")) and u.get("side") == "player" and jt(u.get("treeRole")) and not jt(u.get("treeRoleChanged"))
func _treeRoleOk(role) -> bool:
	for r in TB.TREE_ROLES:
		if r["id"] == role: return true
	return false
func treeSetRole(u, role, change) -> bool:
	var s = treeSkill("roles")
	if s == null or u == null or jt(u.get("dead")) or jt(u.get("isSq")) or u.get("side") != "player" or not _treeRoleOk(role): return false
	if change:
		if not treeCanChangeRole(u) or u.get("treeRole") == role: return false
		u["treeRoleChanged"] = 1
	u["treeRole"] = role
	if u.get("ship") is Dictionary: u["ship"]["treeRole"] = role
	treeFx(u, "roles", ("the role changes to " if change else "the role is ") + str(role)); return true
func treeRoleAsk() -> bool:   # the battle-start role prompt: one ship at a time, each asked once
	if B == null: return false
	if B.get("treeAsk") != null: return true
	var s = treeSkill("roles")
	if s == null or jt(B.get("over")): return false
	for u in alive("player"):
		if jt(u.get("isSq")) or (B.get("treeRoleAsked") is Dictionary and jt(B["treeRoleAsked"].get(u["id"]))): continue
		if not (B.get("treeRoleAsked") is Dictionary): B["treeRoleAsked"] = {}
		B["treeRoleAsked"][u["id"]] = 1
		var opts = []
		for r in TB.TREE_ROLES: opts.append({"id": r["id"], "n": str(r["n"]) + ": " + str(r["d"])})
		B["treeAsk"] = {"kind": "role", "key": s["key"], "id": u["id"], "n": treeName(s["key"]), "q": "Give " + str(u["name"]) + " a role. It carries into later battles.", "opts": opts}
		return true
	return false
func treeRoleChangeAsk(u) -> bool:   # the change-role action: once per battle per ship, the two other roles or keep the one it has
	if B == null or B.get("treeAsk") != null or not treeCanChangeRole(u): return false
	var s = treeSkill("roles"); var opts = []
	for r in TB.TREE_ROLES:
		if r["id"] != u["treeRole"]: opts.append({"id": r["id"], "n": str(r["n"]) + ": " + str(r["d"])})
	opts.append({"id": "keep", "n": "Keep " + str(u["treeRole"])})
	B["treeAsk"] = {"kind": "rolechange", "key": s["key"], "id": u["id"], "n": treeName(s["key"]), "q": str(u["name"]) + " may change its role once this battle.", "opts": opts}
	return true
func treeAnswer(opt) -> bool:   # the player's answer to the open prompt
	var a = B.get("treeAsk") if B != null else null
	if a == null: return false
	var o = null
	for x in a["opts"]:
		if x["id"] == opt: o = x
	if o == null: return false
	B["treeAsk"] = null
	if a["kind"] == "may":
		if not (B.get("treeMay") is Dictionary): B["treeMay"] = {}
		B["treeMay"][a["key"]] = (opt == "yes"); logm("Lineage: " + str(a["n"]) + ". " + str(o["n"]) + ".", "p"); return true
	if opt == "keep": return true
	for u in B["units"]:
		if u["id"] == a["id"]: treeSetRole(u, opt, a["kind"] == "rolechange"); return true   # issue 4696: the prompt is closed even if its ship has fallen since, and then the next ship is asked
	return true
func treeScentAim(u, t) -> float:   # Razormaw T2b: a kill in the frenzy points the ship's next shot at a new target
	var sd = treeSkill("scentDark")
	if sd != null and u != null and t != null and u["side"] == "player" and not jt(u.get("isSq")) and u.get("treeScent") != null and u["treeScent"]["r"] == B["round"] and u["treeScent"]["from"] != t["id"] and cmdActive("player", "surge"): return treeAddVal(u, "aim", sd["n"])
	return 0.0
func treeNoStop(s) -> bool:   # Matriarch capstone 2: an extra swarm that destroyed its target strikes another enemy at half damage, once a round
	var ns = treeSkill("broodNoStop"); var k = s.get("treeNoStopKill") if s != null else null
	if ns == null or k == null: return false
	s["treeNoStopKill"] = null
	var again = s.get("treeNoStopR") == B["round"]
	if jt(s.get("dead")) or jt(B.get("over")) or k["r"] != B["round"] or (again and (not capM3("broodNoStop") or s.get("m3NoStopR") == B["round"])): return false   # issue 1650 Endless Feeding: twice
	var dead = null
	for x in B["units"]:
		if x["id"] == k["id"]: dead = x; break
	if dead == null or not jt(dead.get("dead")): return false
	var keep = []
	for w in s["weapons"]:
		keep.append([w.get("fired"), w.get("cdLeft")]); w["fired"] = false; w["cdLeft"] = 0
	var bt = null; var bv = 0.0
	for t in alive("enemy" if s["side"] == "player" else "player"):
		if t["id"] == k["id"]: continue
		var v = 0.0
		for w in s["weapons"]:
			if canFire(s, w, t):
				var e = expectedVs(s, w, t); v += e["hull"] + e["shield"] * 0.3
		if v > bv: bv = v; bt = t
	for i in range(s["weapons"].size()):
		s["weapons"][i]["fired"] = keep[i][0]; s["weapons"][i]["cdLeft"] = keep[i][1]
	if bt == null: return false
	if again: s["m3NoStopR"] = B["round"]
	s["treeNoStopR"] = B["round"]; var fired = false
	for i in range(s["weapons"].size()):
		if jt(bt.get("dead")) or jt(s.get("dead")) or jt(B.get("over")): break
		if treeExtraShot(s, i, bt, {"half": true}): fired = true
	var chainK = s.get("treeNoStopKill")
	s["treeNoStopKill"] = null
	if fired: treeFx(s, "broodNoStop", "the spore wing strikes again")
	if fired and again: m3Fx(s, "broodNoStop", "the spore wing chains a second time")
	if chainK != null and not again and capM3("broodNoStop"): s["treeNoStopKill"] = chainK; treeNoStop(s)
	return fired
func treePrey() -> Variant:
	var s = treeSkill("razorPrey")
	if s == null or B == null or B.get("treeRazorPrey") == null or B["treeRazorPrey"]["r"] != B["round"]: return null
	for x in B["units"]:
		if x["id"] == B["treeRazorPrey"]["id"] and not jt(x.get("dead")): return x
	return null
func treeMoveBonus(u) -> float:
	if u == null or jt(u.get("isSq")) or u["side"] != "player": return 0.0
	var s = treeSkill("razorPrey")
	return float(s["n"]) if (s != null and treePrey() != null) else 0.0
# Hegemony Navy (issue #305 job 6): one helper per hook, called from one place.
func treeHegSyncR() -> float:
	var wn = treeSkill("wideNet"); var lr = treeSkill("livingRelay")
	var r = TB.SYNC_R + (float(wn["n"]) if wn != null else 0.0)
	if lr != null: r *= 2.0
	return r
func treeShieldOver(u, frac) -> int:
	if u == null or jt(u.get("dead")) or jt(u.get("isSq")) or not (z0(u.get("shMax")) > 0) or float(z0(u.get("shp"))) < float(u["shMax"]): return 0
	# issue 4567: a ship that earns both of Maren's shields above maximum keeps both, so its ceiling is 150%
	var both: bool = treeSkill("columnStraight") != null and treeSkill("flagshipStandard") != null and treeInColumn(u) and treeInFlagLine(u)
	var cap = JSM.jsround(float(u["shMax"]) * (1.5 if both else 1.25))
	var v: float = min(float(cap), float(z0(u.get("shp"))) + JSM.jsround(float(u["shMax"]) * float(frac)))
	if v <= float(z0(u.get("shp"))): return 0
	var any: int = int(v - float(z0(u.get("shp")))); u["shp"] = v; syncShields(u); return any
func _treeLineVal(v, k) -> int:
	if k == 0: return int(v["r"])
	if k == 1: return int(v["q"])
	if k == 2: return int(v["q"]) + int(v["r"])
	return int(v["q"]) + int(floor(float(v["r"]) / 2.0))
func treeInColumn(u) -> bool:
	if u == null or jt(u.get("isSq")) or u["side"] != "player": return false
	var fleet = []
	for x in alive("player"):
		if not jt(x.get("isSq")) and not jt(x.get("dead")): fleet.append(x)
	var fg = treeFlagUnit(); var joins = treeSkill("flagshipStandard") != null and fg != null and not jt(fg.get("treeOff"))
	for k in range(4):
		var base = _treeLineVal(u, k); var n = 1; var fgOn = false
		for v in fleet:
			if is_same(v, u): continue
			if _treeLineVal(v, k) == base:
				n += 1
				if fg != null and is_same(v, fg): fgOn = true
		if joins and not is_same(fg, u) and not fgOn: n += 1
		if n >= 3: return true
	return false
func treeInFlagLine(u) -> bool:
	var fg = treeFlagUnit()
	if u == null or fg == null or jt(fg.get("treeOff")) or jt(u.get("isSq")) or u["side"] != "player": return false
	for v in (caps("player") if is_same(u, fg) else [u]):   # issue 4567: the flagship stands in the line it anchors
		if is_same(v, fg): continue
		for k in range(4):
			if _treeLineVal(v, k) == _treeLineVal(fg, k): return true
	return false
func treeOffenseAt(u, q, r) -> float:
	var v = stateView(u, {"q": q, "r": r, "f": u["facing"]}); var s = 0.0
	for w in u["weapons"]:
		if not weaponReady(w) or w["k"] == "flak": continue
		var b = 0.0
		for t in alive("enemy"):
			if jt(t.get("isSq")): continue
			if not inReach(v, w, t): continue
			var e = expectedVs(v, w, t); var val = e["hull"] + e["shield"] * 0.3
			if val > b: b = val
		s += b
	return s
func treeRotSwap(u) -> void:
	if treeSkill("rotation") == null or u == null or jt(u.get("isSq")) or u["side"] != "player" or jt(u.get("dead")) or not cmdActive(u["side"], "iron") or jt(u.get("treeRotUsed")): return
	var best = null; var bs = 0.0
	for v in alive("player"):
		if is_same(v, u) or jt(v.get("isSq")) or jt(v.get("dead")) or jt(v.get("treeRotUsed")): continue
		if hdist(v, u) != 1: continue
		if (_fp2(v) or _fp2(u)) and not _swapFits(u, v): continue   # R497: both footprints must fit after the swap
		var gain = treeOffenseAt(v, u["q"], u["r"]) - treeOffenseAt(v, v["q"], v["r"])
		if gain > bs: bs = gain; best = v
	if best != null:
		var q = u["q"]; var r = u["r"]; u["q"] = best["q"]; u["r"] = best["r"]; best["q"] = q; best["r"] = r
		u["treeRotUsed"] = 1; best["treeRotUsed"] = 1; treeFx(best, "rotation", "the line rotates")
# Both proposed footprints of a swap, checked together: on the board, off blocking terrain, clear of each other, and clear of
# every hex of every other ship (all hexes, not occMap's one entry per hex, so the order of units never matters).
func _swapFits(a, b) -> bool:
	var fa: Array = footAt(b["q"], b["r"], z0(a.get("facing"))) if _fp2(a) else [{"q": float(b["q"]), "r": float(b["r"])}]
	var fb: Array = footAt(a["q"], a["r"], z0(b.get("facing"))) if _fp2(b) else [{"q": float(a["q"]), "r": float(a["r"])}]
	var want := {}
	for h in fa + fb:
		var k = hkey(h.q, h.r)
		if want.has(k) or not onBoard(h.q, h.r) or blocks(terr(h.q, h.r)): return false
		want[k] = 1
	for o in B["units"]:
		if is_same(o, a) or is_same(o, b) or jt(o.get("dead")) or jt(o.get("treeOff")): continue
		for h in footOf(o):
			if want.has(hkey(h.q, h.r)): return false
	return true
func treeDrillMove() -> void:
	var wl = []
	for x in alive("player"):
		if not jt(x.get("isSq")) and not jt(x.get("dead")): wl.append(x)
	JSM.ssort(wl, func(a, b):
		var d = (a["hp"] / max(1.0, a["maxHp"])) - (b["hp"] / max(1.0, b["maxHp"]))
		if d != 0: return d
		return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	if wl.size() == 0: return
	var who = wl[0]; var occ = occMap(); var best = {"q": who["q"], "r": who["r"]}; var bs = -1e18
	for h in boardHexes():
		# Travel is pivot to pivot. The bow still matters for clearance and distance from enemies.
		if _hd(h.q, h.r, who["q"], who["r"]) > 2 or blocks(terr(h.q, h.r)) or (not footFits(who, h.q, h.r, who["facing"], occ) if _fp2(who) else occ.has(hkey(h.q, h.r))): continue
		var md = 99.0
		for e in alive("enemy"):
			if not jt(e.get("isSq")): md = min(md, hdist(posView(who, h.q, h.r), e))
		if md > bs or (md == bs and (h.q < best["q"] or (h.q == best["q"] and h.r < best["r"]))): bs = md; best = h
	if best["q"] != who["q"] or best["r"] != who["r"]: who["q"] = best["q"]; who["r"] = best["r"]; treeFx(who, "drillRevision", "the drill is revised")
func treePathTowardFlag(u, s) -> bool:
	var fg = treeFlagUnit()
	if fg == null: return false
	var d0 = hdist(u, fg)
	for p in (s["path"] if s.get("path") != null else []):
		if jt(p.get("rot")): continue
		if hdist(posView(u, p.q, p.r, p.f), fg) > d0: return false
	return true
func treeMoveTowardFlag(u, path, d0) -> bool:
	if treeSkill("standardForward") == null or u == null or jt(u.get("isSq")) or u["side"] != "player": return false
	var fg = treeFlagUnit()
	if fg == null: return false
	var steps = 0
	for p in path:
		if jt(p.get("rot")): continue
		if hdist(posView(u, p.q, p.r, p.f), fg) > float(d0): return false
		steps += 1
	if steps > 0: treeFx(u, "standardForward", "the standard carries the line")
	return steps > 0
func treeSecondVolleyOK(u, w, t) -> bool:
	if treeSkill("secondVolley") == null or u == null or t == null or jt(u.get("isSq")) or u["side"] != "player": return false
	if not inSync(u): return false
	var sf = B["tr"]["syncFirst"].get("player") if (B != null and B.get("tr") != null and B["tr"].get("syncFirst") != null) else null
	if sf == null or sf["r"] != B["round"] or sf["id"] != t["id"] or jt(B["tr"].get("secondVolleyUsed")): return false
	return treeArcLegal(u, w, t) and not inArc(u, t, w["arc"])
func _tree_mount_bears(u, w, t) -> bool:
	var a := relAng(u, t)
	if _in_arc_angle(a, w["arc"]): return true
	# R456: tree shots can reach farther forward on their own side, but only the mount's own arc permits aft fire.
	return absf(a) <= 90.5 and _wide_fixed_arc(a, w["arc"])
func treeArcLegal(u, w, t) -> bool:
	if u == null or jt(u.get("dead")) or t == null or jt(t.get("dead")) or u["side"] == t["side"] or braceBlocksFire(u) or unitDisarmed(u) or w["k"] == "flak" or not weaponReady(w): return false
	var d = hdist(u, t)
	return d >= 1 and d <= w["r"] and _tree_mount_bears(u, w, t) and not treeDeepBlocks(u, t) and los(u, t)
func treeRangeLegal(u, w, t) -> bool:
	if u == null or jt(u.get("dead")) or t == null or jt(t.get("dead")) or u["side"] == t["side"] or braceBlocksFire(u) or unitDisarmed(u) or w["k"] == "flak" or not weaponReady(w): return false
	return not treeDeepBlocks(u, t) and los(u, t)
func treeSecondVolleyAuto(src, t) -> void:
	if treeSkill("secondVolley") == null or B == null or B.get("tr") == null or jt(B["tr"].get("secondVolleyAutoDone")): return
	var sf = B["tr"]["syncFirst"].get("player") if B["tr"].get("syncFirst") != null else null
	if sf == null or sf["r"] != B["round"] or sf["id"] != t["id"]: return
	B["tr"]["secondVolleyAutoDone"] = 1
	for x in alive("player"):
		if is_same(x, src) or jt(x.get("isSq")) or jt(x.get("dead")) or not inSync(x): continue
		var anyF = false
		for wF in x["weapons"]:
			if jt(wF.get("fired")): anyF = true; break
		if anyF: continue
		for i in range(x["weapons"].size()):
			var w = x["weapons"][i]
			if w["k"] == "flak" or jt(w.get("off")) or z0(w.get("cdLeft")) > 0: continue
			if canFire(x, w, t) or not treeArcLegal(x, w, t): continue
			if treeExtraShot(x, i, t, {"forceArc": true}): treeFx(x, "secondVolley", "one more synced ship fires out of arc"); return
func treeVolleyAt(u, t) -> void:
	if u == null or t == null or jt(u.get("dead")) or jt(t.get("dead")) or jt(B.get("over")) or unitDisarmed(u) or braceBlocksFire(u): return
	var b0 = B; var keep = []
	for w in u["weapons"]: keep.append([w.get("fired"), w.get("cdLeft")])
	var pf = _postFireState(u)
	for w in u["weapons"]: w["fired"] = false; w["cdLeft"] = 0
	for i in range(u["weapons"].size()):
		if not is_same(B, b0) or jt(B.get("over")) or jt(u.get("dead")) or jt(t.get("dead")): break
		var w = u["weapons"][i]
		if w["k"] == "flak" or jt(w.get("off")): continue
		if canFire(u, w, t): fireWeapon(u, i, t, {"bonus": true})
	for i in range(u["weapons"].size()): u["weapons"][i]["fired"] = keep[i][0]; u["weapons"][i]["cdLeft"] = keep[i][1]
	_restorePostFire(u, pf)
func treeWingStrikeAt(sq, t) -> bool:
	if sq == null or jt(sq.get("dead")) or t == null or jt(t.get("dead")) or jt(B.get("over")): return false
	var fired = false
	for i in range(sq["weapons"].size()):
		if jt(B.get("over")) or jt(sq.get("dead")) or jt(t.get("dead")): break
		if canFire(sq, sq["weapons"][i], t): fireWeapon(sq, i, t); fired = true
	return fired
func treeWingStrikeNow(sq) -> bool:
	if sq == null or jt(sq.get("dead")) or jt(B.get("over")): return false
	var fired = false
	for i in range(sq["weapons"].size()):
		if jt(B.get("over")) or jt(sq.get("dead")): break
		var best = null; var bv = 0.0
		for t in alive("enemy"):
			if not canFire(sq, sq["weapons"][i], t): continue
			var e = expectedVs(sq, sq["weapons"][i], t); var v = e["hull"] + e["shield"] * 0.3 + (20.0 if e["hull"] >= t["hp"] else 0.0)
			if v > bv: bv = v; best = t
		if best != null: fireWeapon(sq, i, best); fired = true
	return fired
func treeFlakBlind(d) -> bool:   # Tamsa T3a (issue 4567): her rider already hides the wings in the Command's own round, so the chosen ship stays blind through the next one
	if treeSkill("flakSkip") == null or B.get("treeFlakSkip") != d["id"]: return false
	var c = cmdRec("player")
	return c != null and c.get("id") == "scramble" and B["round"] - int(c["round"]) <= 1
func treePatrolStrike(enemy) -> void:
	if treeSkill("standingGroup") == null or enemy == null or jt(enemy.get("dead")) or jt(enemy.get("isSq")) or enemy["side"] != "enemy": return
	for sq in alive("player"):
		if not jt(sq.get("isSq")) or not jt(sq.get("treePatrol")) or jt(sq.get("dead")): continue
		if sq.get("treePatrolRound") == B["round"] and (not capM3("standingGroup") or sq.get("m3PatrolR") == B["round"]): continue   # issue 1650 Double Patrol Sortie: twice a round
		var p = null
		for x in B["units"]:
			if x["id"] == sq.get("parent") and not jt(x.get("dead")): p = x; break
		if p == null: continue
		var rr = 0.0
		for w in p["weapons"]:
			if w["k"] == "flak": continue
			rr = max(rr, float(w.get("r", 0)))
		if rr == 0.0: rr = 6.0
		if hdist(p, enemy) > rr: continue
		var fired = false
		for i in range(sq["weapons"].size()):
			if jt(B.get("over")) or jt(sq.get("dead")) or jt(enemy.get("dead")): break
			if canFire(sq, sq["weapons"][i], enemy) or treeRangeLegal(sq, sq["weapons"][i], enemy):
				if treeExtraShot(sq, i, enemy, {"forceArc": true, "forceRange": true}): fired = true
		if fired and sq.get("treePatrolRound") == B["round"]: sq["m3PatrolR"] = B["round"]; m3Fx(sq, "standingGroup", "the patrol strikes a second time")
		if fired: sq["treePatrolRound"] = B["round"]; treeFx(sq, "standingGroup", "the patrol strikes the intruder")
func treeFacingTo(u, t) -> int:
	var a = angTo(u, t)
	return int(posmod(JSM.jsround(a / 60.0), 6))
func treeLaunchHexes(u, r) -> Array:
	var occ = occMap(); var out = []
	for h in boardHexes():
		var d = hdist(u, h)
		if d < 1 or d > r or blocks(terr(h.q, h.r)) or occ.has(hkey(h.q, h.r)): continue
		out.append(h)
	return out
func treeBestFacing(u) -> Variant:
	var foes = []
	for t in alive("enemy" if u["side"] == "player" else "player"):
		if not jt(t.get("dead")): foes.append(t)
	if foes.size() == 0: return null
	var best = null; var bv = 0.0
	for f in range(6):
		if f == int(u["facing"]): continue
		var score := _facingWorth(u, f, foes)
		if score > bv: bv = score; best = f
	return best if bv > 0.0 else null
func _facingWorth(u, f: int, foes: Array) -> float:   # what every ready gun should do from this facing
	var v = stateView(u, {"q": u["q"], "r": u["r"], "f": f}); var score := 0.0
	for w in u["weapons"]:
		if not weaponReady(w): continue
		for t in foes:
			if inReach(v, w, t):
				var e = expectedVs(v, w, t); score += e["hull"] + e["shield"] * 0.3
	return score
func _treeFlag() -> Variant:
	for x in B["units"]:
		if jt(x.get("pflag")) and not jt(x.get("dead")): return x
	var l = alive("player")
	return l[0] if l.size() > 0 else null
func treeRoundStart() -> void:
	if B == null or B.get("tree") == null or B["tree"].size() == 0: return
	if B.get("tr") == null: B["tr"] = {}
	var prevStrike = B["tr"].get("hitDuringStrike").duplicate(true) if B["tr"].get("hitDuringStrike") is Dictionary else {}
	var prevPF = B.get("treePermFile")
	B["treePermFile"] = ({"r": B["round"], "m": cmdPow("hunt", B["cmd"]["tier"]), "ids": prevStrike} if (treeSkill("permanentFile") != null and B.get("cmd") != null and B["cmd"]["id"] == "hunt" and B["cmd"]["round"] == B["round"] - 1) else null)
	if B["treePermFile"] == null and prevPF is Dictionary and prevPF.get("r") == B["round"] - 1 and not jt(prevPF.get("m3")) and capM3("permanentFile"):   # issue 1650 Standing Interdiction
		B["treePermFile"] = prevPF.duplicate(true); B["treePermFile"]["r"] = B["round"]; B["treePermFile"]["m3"] = 1; m3Fx(treeFlagUnit(), "permanentFile", "the file stays open a second round")
	B["tr"]["enemyShots"] = {}; B["tr"]["volleyHits"] = {}; B["tr"]["logged"] = {}; B["tr"]["volleyPick"] = {}; B["tr"]["wingsDebt"] = {}; B["tr"]["standardUsed"] = 0; B["tr"]["escortUsed"] = {}
	B["tr"]["smileUsed"] = 0; B["tr"]["rearShips"] = {}; B["tr"]["wingStruck"] = {}; B["tr"]["hitRound"] = {}
	B["tr"]["targetedLast"] = B["tr"].get("targeted") if B["tr"].get("targeted") != null else {}; B["tr"]["targeted"] = {}; B["tr"]["iterKill"] = {}
	B["tr"]["swarmHitBy"] = {}; B["tr"]["volleyShips"] = {}; B["tr"]["burnStays"] = null
	B["tr"]["syncFirst"] = {"player": null, "enemy": null}; B["tr"]["secondVolleyUsed"] = 0; B["tr"]["secondVolleyAutoDone"] = 0; B["tr"]["rollingUsed"] = 0; B["tr"]["strikeSpeed"] = null; B["tr"]["strikeSpeedId"] = null
	B["tr"]["crossHits"] = {}; B["tr"]["totalShips"] = {}; B["tr"]["hitDuringStrike"] = {}; B["tr"]["bellUsed"] = 0; B["tr"]["columnUsed"] = 0; B["tr"]["firstStopTarget"] = null; B["tr"]["firstStopDone"] = 0
	B["tr"]["wingFiled"] = null; B["tr"]["escortScreen"] = 0; B["tr"]["beacon"] = null
	B["tr"]["wingTgt"] = {}; B["tr"]["wingTargets"] = {}; B["tr"]["lightTgt"] = {}; B["tr"]["wingCap"] = {}
	B["tr"]["swarmHunger"] = null
	B["tr"]["sunTarget"] = null; B["tr"]["sunFirstDone"] = 0; B["tr"]["grandTarget"] = null; B["tr"]["grandFirstDone"] = 0; B["tr"]["oneLens"] = null
	B["treeWeakShip"] = null; B["treeShiftUp"] = null; B["treeShiftDown"] = null; B["treeWallEarly"] = 0
	B["treeIronExtra"] = null
	if capM3("facetLit") and B.get("cmd") != null and B["cmd"].get("id") == "iron" and B["cmd"].get("round") == B["round"] - 1:
		for uF in caps("player"):
			if z0(uF.get("shMax")) > 0 and z0(uF.get("tempHp")) > 0: uF["m3Facet"] = uF["tempHp"]   # issue 1650 Mastery III (after the regen, treeRoundFx)
	for u in alive("player"):
		if not jt(u.get("isSq")):
			u["treeHuntNext"] = 0; u["treeHuntCarry"] = 0; u["treeTorpCarry"] = 0; u["ironCarry"] = 0; u["treeAimNext"] = 0; u["treeRoundDmg"] = 0; u["treeRoundFired"] = 0; u["treeSilentMark"] = 0; u["treeDmgNext"] = 0; u["treeRedFirst"] = 0; u["treeAcidAim"] = 0; u["tempHp"] = 0; u["treeFrenzyMove"] = 0; u["treeVolleyHit"] = 0; u["treeSmile"] = 0; u["treeAimGuns"] = 0; u["treeFreeTurn"] = 0; u["burnCarry"] = null; u["treeFormation"] = 0; u["treeRotUsed"] = 0; u["treeOverflowUsed"] = 0; u["treeDiveUsed"] = 0; u["treeLensRot"] = 0; u["treeWardFacing"] = null; u["treeSalvoUsed"] = 0; u["treeShadowPos"] = 0; u["treeEclForm"] = 0; u["treeTeethUsed"] = 0; u["treeIterFire"] = 0; u["treeAimTgt"] = null; u["treeHpStart"] = u["hp"]
	for u in B["units"]:
		if u["side"] == "enemy": u.erase("treeAcidAim")
	if B.get("treeReserve") != null and B["treeReserve"].size() > 0 and B["round"] >= 2:
		var keepR = []
		var rk = "broodReserve" if treeSkill("broodReserve") != null else "debtsReserve"
		for id in B["treeReserve"]:
			var u = null
			for x in B["units"]:
				if x["id"] == id: u = x; break
			if u == null or jt(u.get("dead")): continue
			var h = edgeHex("player")
			if h == null: h = legionRiseHex(u)
			if h == null: keepR.append(id); continue   # issue 1560: never onto a taken hex; with no room it waits a round
			var oq = u["q"]; var orr = u["r"]; var of = u["facing"]
			var rocc = occMap()   # R497 (sol review round 2): built while the reserve is still off the board, so it never sees itself
			u["treeOff"] = 0; u["q"] = h.q; u["r"] = h.r; settleFoot(u, rocc)
			if _fp2(u) and not footFits(u, u["q"], u["r"], u["facing"], rocc):   # no room for both hexes: it stays in reserve (sol review on PR 2508)
				u["treeOff"] = 1; u["q"] = oq; u["r"] = orr; u["facing"] = of; keepR.append(id); continue
			u["hp"] = u["maxHp"]; u["treeReserve"] = 0; u["activated"] = false
			if jt(u.get("sec")):
				for key in u["sec"]: _mend_section(u, key, u["sec"][key]["max"])
			if u.get("ab") == "launch" or jt(g(u.get("fx"), "hive")):   # issue 4567: it was off the board when the wings deployed, so it launches its full bay now, from the wings it brings in
				u["spare"] = max(0, wingSpare(u) - _launch_bay(u, int(z0(u.get("hangar"))), alive("enemy")))
			treeFx(u, rk, "the reserve joins the line")
		B["treeReserve"] = keepR
	if B.get("treePending") != null and B["treePending"].size() > 0:
		var keep = []
		for p in B["treePending"]:
			if p["r"] >= B["round"]: keep.append(p); continue
			if p["k"] == "rechargeLit":
				var s = treeSkill("rechargeLit"); var any = false
				for u in alive("player"):
					if jt(u.get("isSq")) or not jt(u.get("shMax")): continue
					if z0(u["st"].get("shieldOff")) >= 99: continue
					_refill_shield(u, u["regen"])
					any = true
				if any and s != null: treeFx(_treeFlag(), "rechargeLit", "shields recharge a second time")
			if p["k"] == "holdCounted":
				for u in alive("player"):
					if not jt(u.get("isSq")) and z0(u.get("hexMoved")) == 0: u["ironCarry"] = z0(p.get("pow"))
				treeFx(_treeFlag(), "holdCounted", "the wall holds one more round")
			if p["k"] == "oathStillness":
				for u in alive("player"):
					if not jt(u.get("isSq")) and jt(u.get("shMax")) and z0(u.get("hexMoved")) == 0 and _takes_refill(u):
						_refill_shield(u, JSM.jsround(u["shMax"] * 0.5))
				treeFx(_treeFlag(), "oathStillness", "the stillness recharges the wall")
			if p["k"] == "ironTestament":
				B["treeIronExtra"] = {"r": B["round"], "pow": z0(p.get("pow"))}
				for u in alive("player"):
					if not jt(u.get("isSq")) and jt(u.get("shMax")) and _takes_refill(u):
						_refill_shield(u, JSM.jsround(u["shMax"] * 0.5))
				treeFx(_treeFlag(), "ironTestament", "the wall stands a second round")
				if capM3("ironTestament"): keep.append({"k": "m3IronThird", "r": B["round"], "pow": z0(p.get("pow")) * 0.5})   # issue 1650 Third Watch Standing
			if p["k"] == "m3IronThird":
				B["treeIronExtra"] = {"r": B["round"], "pow": z0(p.get("pow"))}; m3Fx(_treeFlag(), "ironTestament", "the wall holds a third round at half strength")
			if p["k"] == "salvoTwoHands":
				for id in (p.get("ids") if p.get("ids") != null else []):
					var u2 = null
					for x in B["units"]:
						if x["id"] == id: u2 = x; break
					if u2 != null and not jt(u2.get("dead")) and not jt(u2.get("isSq")): u2["treeHuntCarry"] = z0(p.get("pow"))
				treeFx(_treeFlag(), "salvoTwoHands", "the held salvo pays now")
			if p["k"] == "twoSalvos":
				for u in alive("player"):
					if not jt(u.get("isSq")): u["treeTorpCarry"] = z0(p.get("pow"))
				treeFx(_treeFlag(), "twoSalvos", "the next salvo keeps its bonus")
			if p["k"] == "wingReserve":
				var u3 = null
				for x in B["units"]:
					if x["id"] == p.get("carrier"): u3 = x; break
				if u3 != null and not jt(u3.get("dead")) and not jt(u3.get("isSq")):
					var hs = launchHexes(u3)
					if hs.size() > 0:
						var foesR = alive("enemy"); JSM.ssort(hs, func(a, b2): return _mind(a, foesR) - _mind(b2, foesR))
						var sq = makeWing(u3, hs[0], wingKind(u3)); sq["extra"] = 1; sq["treeFirstStrike"] = z0(p.get("pow"))
						treeFx(u3, "wingReserve", "the held wing launches")
			if p["k"] == "swarmScrap":
				var sSc = treeSkill("swarmScrap"); var anySc = false
				for idSc in (p.get("ids") if p.get("ids") != null else []):
					var uSc2 = null
					for x in B["units"]:
						if x["id"] == idSc: uSc2 = x; break
					if uSc2 == null or jt(uSc2.get("dead")) or jt(uSc2.get("isSq")): continue
					var hsSc = launchHexes(uSc2)
					if hsSc.size() == 0: continue
					var fsSc = alive("enemy"); JSM.ssort(hsSc, func(a, b2): return _mind(a, fsSc) - _mind(b2, fsSc))
					var sqSc = makeWing(uSc2, hsSc[0], wingKind(uSc2)); sqSc["extra"] = 1; anySc = true
					if capM3("swarmScrap"): sqSc["treeBonus"] = z0(sqSc.get("treeBonus")) + treeAddVal(sqSc, "sqPct", 0.15); m3Fx(sqSc, "swarmScrap", "the second launch strikes at +15% damage")   # issue 1650 Hot Off the Racks
				if anySc and sSc != null: treeFx(treeFlagUnit(), "swarmScrap", "the swarm launches twice")   # Mott capstone 1: the second launch after the player turn
			if p["k"] == "fleshKnit":
				var fs2 = treeSkill("fleshKnit")
				for id in (p.get("ids") if p.get("ids") != null else []):
					var u4 = null
					for x in B["units"]:
						if x["id"] == id: u4 = x; break
					if u4 != null and not jt(u4.get("dead")) and not jt(u4.get("isSq")):
						u4["treeDmgNext"] = treeAddVal(u4, "dmgPct", fs2["n"]); treeFx(u4, "fleshKnit", "fresh regrowth surges")
			if p["k"] == "tideEnd":
				var rp2 = z0(p.get("pow")) * (1.0 if capM3("tideEnd") else 0.5); var anyT = false   # issue 1650 Full Second Surge
				for u in alive("player"):
					if jt(u.get("isSq")): continue
					var h2 = min(u["maxHp"] - u["hp"], treeMend(u, JSM.jsround(u["maxHp"] * rp2))) if u["hp"] < u["maxHp"] else 0
					if h2 > 0: u["hp"] = u["hp"] + h2; _emit_heal(u, float(h2), "tide_end"); anyT = true
					if jt(u.get("sec")):
						for k in u["sec"].keys(): repairSection(u, k, rp2 * treeRoleMul(u))
				if anyT: treeFx(_treeFlag(), "tideEnd", "the surge comes a second time")
				if anyT and capM3("tideEnd"): m3Fx(_treeFlag(), "tideEnd", "the second surge heals at full strength")
			if p["k"] == "burnStays":
				var bs2 = treeSkill("burnStays"); var anyB = false
				for id in (p.get("map") if p.get("map") != null else {}).keys():
					var tb2 = null
					for x in B["units"]:
						if x["id"] == id: tb2 = x; break
					if tb2 == null or jt(tb2.get("dead")): continue
					var dd = JSM.jsround(float(p["map"][id]) * float(bs2["n"]))
					if dd <= 0: continue
					var loss := _hull_loss(tb2, dd, HullSource.NONLETHAL)
					if loss.hull + loss.plating + loss.grown > 0:
						_take_hull(tb2, loss, _combat_source(null, {}, "The Burn Stays"))
						emit_structured({"t": "self_burn", "unit": tb2["id"], "source": "burn_stays", "hull": loss.hull, "hp": tb2["hp"]})
					anyB = true; flt(tb2, "Acid −" + ns(dd), "#c8e04a", -16)
					logm(String(tb2["name"]) + " takes " + ns(dd) + " acid damage from the last volley.", pe(tb2))
				if anyB: treeFx(_treeFlag(), "burnStays", "the burn stays")
			if p["k"] == "manyMouths":
				for id in (p.get("ids") if p.get("ids") != null else []):
					var u5 = null
					for x in B["units"]:
						if x["id"] == id: u5 = x; break
					if u5 != null and not jt(u5.get("dead")) and not jt(u5.get("isSq")):
						u5["treeAcidAim"] = 1; treeFx(u5, "manyMouths", "acid eats at the scanners")
			if p["k"] == "spatRounds":
				B["treeSpatRound"] = B["round"]; B["treeSpatIds"] = p.get("ids") if p.get("ids") != null else []   # Voice T2b: the held spit fires after this round start (treeRoundFx)
			if p["k"] == "growthWound":
				var sGW = treeSkill("growthWound"); var anyGW = false
				for eGW in (p.get("list") if p.get("list") != null else []):
					var uGW = null
					for x in B["units"]:
						if x["id"] == eGW.get("id"): uGW = x; break
					if uGW == null or jt(uGW.get("dead")) or not jt(uGW.get("sec")): continue
					if eGW.has("pour"):
						if not _mend_worst_first(uGW, float(eGW["pour"])).is_empty(): anyGW = true
						continue
					if uGW["sec"].get(eGW.get("sec")) == null: continue
					var secGW = uGW["sec"][eGW.get("sec")]
					if jt(secGW.get("broken")): continue
					repairSection(uGW, eGW.get("sec"), float(eGW.get("amt"))); anyGW = true
				if anyGW and sGW != null: treeFx(_treeFlag(), "growthWound", "scar tissue seals thicker")   # Mending T2b: the section heals again
			if p["k"] == "noonRepeat":
				B["treeNoonRound"] = B["round"]   # Umbra capstone 1: the volley repeats after this round start (treeRoundFx)
				if jt(p.get("m3")): B["m3NoonQ"] = 1
				elif capM3("noonRepeat"): keep.append({"k": "noonRepeat", "r": B["round"], "m3": 1})   # issue 1650 Third Noon Echo
			if p["k"] == "debtDue":
				B["treeDebtRound"] = B["round"]; B["treeDebtTier"] = z0(p.get("tier"))   # Vex T3b: the delayed volley fires now
			if p["k"] == "forgeAhead":
				B["treeForgeRound"] = B["round"]; B["treeForgeList"] = p.get("list") if p.get("list") != null else []   # Tamsa capstone 2: the forge strikes now
			if p["k"] == "layersShift":
				var fgL = treeFlagUnit()
				if fgL != null:
					for uL in caps("player"):
						if is_same(uL, fgL): continue
						if treeStepToward(uL, fgL, 1) > 0: treeFx(uL, "layersShift", "the layer shifts")
			if p["k"] == "burnCarry":
				for uB in alive("player"):
					if not jt(uB.get("isSq")): uB["burnCarry"] = {"mp": z0(p.get("pow")), "turns": z0(p.get("turns"))}
				treeFx(treeFlagUnit(), "burnCarry", "the burn carries into the new round")
			if p["k"] == "secondWave":
				var anySw = false; var patrol = treeSkill("standingGroup") != null; var marked = {}
				var launchOrd = treeSkill("launchOrder"); var oneTgt = treeSkill("oneTarget"); var fullG2 = treeSkill("fullGroup")
				var filedTSw = treeChoice("enemy") if (oneTgt != null or fullG2 != null) else null
				var firstWSw = false
				for e in (p.get("ships") if p.get("ships") != null else []):
					var ue = null
					for x in B["units"]:
						if x["id"] == e.get("id"): ue = x; break
					if ue == null or jt(ue.get("dead")) or jt(ue.get("isSq")): continue
					for k in range(int(e.get("count") if e.get("count") != null else 0)):
						var hsW = launchHexes(ue)
						if hsW.size() == 0: break
						var fsW = alive("enemy"); JSM.ssort(hsW, func(a, b2): return _mind(a, fsW) - _mind(b2, fsW))
						var sqW = makeWing(ue, hsW[0], wingKind(ue)); sqW["extra"] = 1; sqW["treeStrikeNow"] = 1; anySw = true
						if (oneTgt != null or fullG2 != null) and filedTSw != null:
							sqW["wingOrder"] = {"kind": "strike", "id": filedTSw["id"]}
							if oneTgt != null: B["tr"]["wingFiled"] = {"r": B["round"], "id": filedTSw["id"]}
							if oneTgt != null and capM3("oneTarget") and filedTSw.get("m3PdOff") != B["round"]: filedTSw["m3PdOff"] = B["round"]; m3Fx(filedTSw, "oneTarget", "its point defense is shut down this round")   # issue 1650
						if launchOrd != null and not firstWSw:
							firstWSw = true; sqW["treeBonus"] = z0(sqW.get("treeBonus")) + float(launchOrd["n"]); treeFx(sqW, "launchOrder", "the first held wing strikes first")
						if patrol and not marked.has(ue["id"]): sqW["treePatrol"] = 1; marked[ue["id"]] = 1
				if anySw: B["treeStrikeRound"] = B["round"]; treeFx(treeFlagUnit(), "secondWave", "the held wings strike at the new round")
		B["treePending"] = keep
	var bigE = null
	var foesBig = alive("enemy").filter(func(x): return not jt(x.get("isSq")))
	JSM.ssort(foesBig, func(a, b):
		var d = b["maxHp"] - a["maxHp"]
		if d != 0: return d
		return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
	if foesBig.size() > 0: bigE = foesBig[0]
	if treeSkill("runBigger") != null:
		B["tr"]["bigId"] = bigE["id"] if bigE != null else null
		for uB2 in alive("player"):
			if not jt(uB2.get("isSq")): uB2["treeBigStart"] = hdist(uB2, bigE) if bigE != null else 0   # Grax T1a: the largest enemy at the start of the burn
	var sc2 = treeSkill("stillnessCounted")
	if sc2 != null and B.get("cmd") != null and B["cmd"]["id"] == "iron" and B["cmd"]["round"] == B["round"] - 1:
		for uS in caps("player"):
			if z0(uS.get("hexMoved")) == 0:
				uS["treeAimNext"] = treeAddVal(uS, "aim", sc2["n"]); treeFx(uS, "stillnessCounted", "the stillness counts")   # Seveth T3b
	var os2 = treeSkill("outShadow")
	if os2 != null and B.get("cmd") != null and B["cmd"]["id"] == "hunt" and B["cmd"]["round"] == B["round"] - 1:
		var pow2 = cmdPow("hunt", B["cmd"]["tier"])
		for uO in caps("player"):
			if treeInEnemyRear(uO) or not jt(B["tr"]["targetedLast"].get(uO["id"])):
				uO["treeHuntCarry"] = pow2; treeFx(uO, "outShadow", "the shadow holds a second round")   # Ostrel capstone 1
				if capM3("outShadow"): m3Fx(uO, "outShadow", "+10% critical chance while covered")   # issue 1650 Precision From Shadow
	for u in alive("player"):
		if not jt(u.get("isSq")):
			u["treeStartFacing"] = u["facing"]; u["treeDeep"] = 0; u["treeAngleUsed"] = 0; u["treeMirrorUsed"] = 0; u["treePreyRear"] = null
	var ls = treeSkill("flagshipLens")
	if ls != null:
		var t = treeChoice("enemy"); B["treeLens"] = ({"r": B["round"], "id": t["id"]} if t != null else null)
		if t != null:
			var fg = null
			for x in B["units"]:
				if jt(x.get("pflag")) and not jt(x.get("dead")): fg = x; break
			treeFx(fg if fg != null else t, "flagshipLens", "the lens marks " + str(t["name"]))
	var bc = treeSkill("beacon")
	if bc != null:
		var tb = treeChoice("enemy"); B["tr"]["beacon"] = ({"r": B["round"], "id": tb["id"]} if tb != null else null)
		if tb != null: treeFx(treeFlagUnit() if treeFlagUnit() != null else tb, "beacon", "the flagship stamps " + str(tb["name"]))
	if treeSkill("sharedSolution") != null:
		var synSS = []
		for xSS in alive("player"):
			if not jt(xSS.get("isSq")) and not jt(xSS.get("dead")) and inSync(xSS): synSS.append(xSS)
		if synSS.size() > 1:
			JSM.ssort(synSS, func(a, b):
				var d = float(a["aim"]) - float(b["aim"])
				if d != 0: return d
				return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
			treeFx(synSS[0], "sharedSolution", "the best solution is shared")   # Kassar T2a
	if treeSkill("coldDrill") != null:
		for xCD in alive("player"):
			if not jt(xCD.get("isSq")) and not jt(xCD.get("dead")) and inSync(xCD): treeFx(xCD, "coldDrill", "the drill runs cold"); break   # Kassar T2b
	if treeSkill("throatRed") != null and jt(B.get("cmd")) and B["cmd"]["id"] == "surge" and B["cmd"]["round"] == B["round"] - 1:
		for u in alive("player"):
			if jt(u.get("isSq")): continue
			var near2 = jt(u.get("treeRedNext"))
			if not near2:
				for x in alive("enemy"):
					if not jt(x.get("isSq")) and hdist(u, x) == 1: near2 = true; break
			if near2:
				u["treeRedFirst"] = 1; treeFx(u, "throatRed", "the throat turns red")
				if capM3("throatRed"): m3Fx(u, "throatRed", "the thermal rush covers every shot this round")
	for u in alive("player"):
		if not jt(u.get("isSq")): u["treeRedNext"] = 0
	var rh = treeSkill("refuseHoles")
	if rh != null:
		var hurt = []
		for x in alive("player"):
			if not jt(x.get("isSq")) and x["hp"] < x["maxHp"] / 2.0: hurt.append(x)
		if hurt.size() > 0:
			JSM.ssort(hurt, func(a, b):
				var d = (a["hp"] / a["maxHp"]) - (b["hp"] / b["maxHp"])
				if d != 0: return d
				return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
			var u6 = hurt[0]
			var want = min(JSM.jsround(u6["maxHp"] * float(rh["n"])), max(0, int(ceil(u6["maxHp"] / 2.0)) - int(u6["hp"])))
			if want > 0: u6["hp"] = min(u6["maxHp"], u6["hp"] + want); treeFx(u6, "refuseHoles", "the throat refuses holes")
func _deploy_move_skill() -> String:
	if treeSkill("deployRead") != null: return "deployRead"
	if treeSkill("swornDeploy") != null: return "swornDeploy"
	return ""

func _deploy_well() -> Variant:
	if not (B is Dictionary): return null
	var W: Variant = B.get("well")
	if W is Dictionary and W.has("q") and W.has("r"): return W
	var m: Variant = B.get("map")
	var ds: Variant = m.get("deadstar") if m is Dictionary else null
	return ds if (ds is Dictionary and ds.has("q") and ds.has("r")) else null

func _deploy_pad_clear(q: int, r: int) -> bool:
	for d: Vector2i in MapGen._disk(2):
		var pq: int = q + d.x
		var pr: int = r + d.y
		if SOLID.has(hkey(pq, pr)) or terr(pq, pr) != null: return false
	return true

func _deploy_foot_ok(who: Dictionary, q: int, r: int, f: int, occ: Dictionary) -> bool:
	if not footFits(who, q, r, f, occ): return false
	var W: Variant = _deploy_well()
	if not jt(W): return true
	if not jt(who.get("isSq")) and hdist(posView(who, q, r, f), W) <= WELL_PULL: return false
	var cells: Array = footAt(q, r, f) if _fp2(who) else [{"q": float(q), "r": float(r)}]
	var enemies: Array = caps("enemy")
	for h_val: Variant in cells:
		var h: Dictionary = h_val
		if not _deploy_pad_clear(int(h["q"]), int(h["r"])): return false
		for e_val: Variant in enemies:
			if hdist(h, e_val) < MapGen.MIN_GAP: return false
	return true

func _deploy_caps_ok(moves: Array) -> bool:
	var W: Variant = _deploy_well()
	if not jt(W) or not (B.get("map") is Dictionary and (B["map"] as Dictionary).has("rims")): return true
	var saved: Array = []
	for mv_val: Variant in moves:
		var mv: Array = mv_val; var u: Dictionary = mv[0]
		saved.append([u, u["q"], u["r"], u["facing"]])
		u["q"] = float(mv[1]); u["r"] = float(mv[2])
	var ok: bool = MapGen.separated(self)
	var occ: Dictionary = {}
	for u_val: Variant in caps("player") + caps("enemy"):
		if not ok: break
		var u: Dictionary = u_val
		if hdist(u, W) <= WELL_PULL: ok = false; break
		for h_val: Variant in footOf(u):
			var h: Dictionary = h_val; var k: String = hkey(h["q"], h["r"])
			if not onBoard(h["q"], h["r"]) or blocks(terr(h["q"], h["r"])) or occ.has(k): ok = false; break
			occ[k] = u
	if ok: ok = MapGen.capital_routes(self)
	for sv_val: Variant in saved:
		var sv: Array = sv_val; var u: Dictionary = sv[0]
		u["q"] = sv[1]; u["r"] = sv[2]; u["facing"] = sv[3]
	return ok

func _deploy_swap_safe(first: Dictionary, second: Dictionary) -> bool:
	var occ: Dictionary = occMap()
	for h_val: Variant in footOf(first): occ.erase(hkey((h_val as Dictionary)["q"], (h_val as Dictionary)["r"]))
	for h_val: Variant in footOf(second): occ.erase(hkey((h_val as Dictionary)["q"], (h_val as Dictionary)["r"]))
	var q1: int = int(first["q"]); var r1: int = int(first["r"]); var f1: int = int(first["facing"])
	var q2: int = int(second["q"]); var r2: int = int(second["r"]); var f2: int = int(second["facing"])
	if not _deploy_foot_ok(first, q2, r2, f1, occ): return false
	for h_val: Variant in (footAt(q2, r2, f1) if _fp2(first) else [{"q": float(q2), "r": float(r2)}]):
		var h: Dictionary = h_val
		occ[hkey(h["q"], h["r"])] = first
	return _deploy_foot_ok(second, q1, r1, f2, occ) and _deploy_caps_ok([[first, q2, r2], [second, q1, r1]])

func _has_safe_swap_partner(ship: Dictionary, ships: Array) -> bool:
	for other_val: Variant in ships:
		var other: Dictionary = other_val
		if other["id"] != ship["id"] and _deploy_swap_safe(ship, other): return true
	return false

func _has_live_skill_target() -> bool:
	var pending_val: Variant = B.get("skillTarget") if B is Dictionary else null
	if not (pending_val is Dictionary): return false
	var pending: Dictionary = pending_val
	var ships: Array = caps("player")
	if bool(pending.get("move", false)):
		for ship_val: Variant in ships:
			var ship: Dictionary = ship_val
			for h_val: Variant in _deploy_choices(ship):
				if bool((h_val as Dictionary).get("open", false)): return true
		return false
	if ships.size() < 2: return false
	if not jt(_deploy_well()): return true
	return not _auto_deploy_swap_pair(ships).is_empty()

func _auto_deploy_swap_pair(ships: Array) -> Array:
	if not jt(_deploy_well()): return [ships[0], ships[1]]
	for i: int in range(ships.size()):
		for j: int in range(i + 1, ships.size()):
			if _deploy_swap_safe(ships[i] as Dictionary, ships[j] as Dictionary): return [ships[i], ships[j]]
	return []

func _deploy_choices(who: Dictionary = {}) -> Array:
	var occ: Dictionary = occMap()
	var choices := []
	var W: Variant = _deploy_well()
	for h in B.get("skillDeployZone", []):
		var q := int(h.q); var r := int(h.r)
		var open := not blocks(terr(q, r)) and not occ.has(hkey(q, r))
		if _fp2(who): open = _deploy_foot_ok(who, q, r, int(who["facing"]), occ)
		elif open and jt(W):
			if not who.is_empty(): open = _deploy_foot_ok(who, q, r, int(who["facing"]), occ)
			elif hdist({"q": float(q), "r": float(r)}, W) <= WELL_PULL or not _deploy_pad_clear(q, r): open = false
		if open and jt(W) and not who.is_empty(): open = _deploy_caps_ok([[who, q, r]])
		choices.append({"q": q, "r": r, "open": open})
	return choices

func _deploy_move(who: Dictionary, kind: String, q: int, r: int) -> void:
	who["q"] = q; who["r"] = r; settleFoot(who)   # R497
	treeFx(who, kind, "redeployed from the shards" if kind == "deployRead" else "sworn into place")

func _auto_deploy_move(kind: String) -> void:
	var who = treeChoice("ship")
	if who == null or not JSM.has_same(caps("player"), who): return
	var best: Dictionary = {}; var distance := INF
	var opponent := MapGen.relay_cost(self, "enemy") if B.enc == "hold" else 0
	for h in _deploy_choices(who):
		if not h.open: continue
		if B.enc == "hold":
			# A one-hex lead ship can already trail a two-hex bow by 1 MP.
			var cost := MapGen.relay_cost(self, "player", who, h)
			if cost == 999 or absi(cost - opponent) > 1: continue
		var d := float(hdist(h, who))
		if d < distance:
			best = h; distance = d
	if not best.is_empty(): _deploy_move(who, kind, best.q, best.r)

func treeBattleStart(pick_skills := false) -> void:
	if B == null or B.get("tree") == null or B["tree"].size() == 0: return
	var move_kind := _deploy_move_skill()
	if move_kind != "":
		if pick_skills:
			if not caps("player").is_empty() and _deploy_choices().any(func(h): return h.open):
				B["skillTarget"] = {"first": "", "move": true, "kind": move_kind}
		else:
			_auto_deploy_move(move_kind)
	var swap_kind := "castCorrected" if treeSkill("castCorrected") != null else "iterationSwap"
	if treeSkill(swap_kind) != null and not B.has("skillTarget"):
		var ships := caps("player")
		if ships.size() >= 2:
			if pick_skills:
				if not jt(_deploy_well()) or not _auto_deploy_swap_pair(ships).is_empty():
					B["skillTarget"] = {"first": "", "kind": swap_kind}
			else:
				var pair: Array = _auto_deploy_swap_pair(ships)
				if not pair.is_empty(): _deploy_swap(pair[0], pair[1], swap_kind)
	if treeSkill("debtsReserve") != null and caps("player").size() > 1:
		var who = treeChoice("reserve")
		if who != null:
			who["treeOff"] = 1; who["treeReserve"] = 1
			if B.get("treeReserve") == null: B["treeReserve"] = []
			B["treeReserve"].append(who["id"]); treeFx(who, "debtsReserve", "held in reserve")
	if treeSkill("broodReserve") != null and caps("player").size() > 1:
		var who2 = treeChoice("brood")
		if who2 != null:
			who2["treeOff"] = 1; who2["treeReserve"] = 1
			if B.get("treeReserve") == null: B["treeReserve"] = []
			B["treeReserve"].append(who2["id"]); treeFx(who2, "broodReserve", "the bio-ship is held back")
	if treeSkill("roles") != null:   # Chorus shared B1a: persist chosen roles across battles; prompt only for ships without one
		var preR = B["cfg"].get("treeRoles") if (B.get("cfg") is Dictionary and B["cfg"].get("treeRoles") is Dictionary) else {}
		for uR in alive("player"):
			if jt(uR.get("isSq")): continue
			var savedR = uR["ship"].get("treeRole") if uR.get("ship") is Dictionary else null
			if preR.has(uR["id"]) and _treeRoleOk(preR[uR["id"]]):
				uR["treeRole"] = preR[uR["id"]]
			elif _treeRoleOk(savedR):
				uR["treeRole"] = savedR
				if not (B.get("treeRoleAsked") is Dictionary): B["treeRoleAsked"] = {}
				B["treeRoleAsked"][uR["id"]] = 1
			else:
				uR["treeRole"] = "strike"
		treeFx(treeFlagUnit(), "roles", "roles assigned at hatching")
	if treeSkill("preyScent") != null:
		var ePS = treeChoice("enemy"); B["tr"]["scent"] = ePS["id"] if ePS != null else null
		if ePS != null: treeFx(treeFlagUnit() if treeFlagUnit() != null else ePS, "preyScent", "the pack names its prey")   # Hullbreakers shared B1a

func _deploy_swap(first: Dictionary, second: Dictionary, kind: String) -> void:
	var q = first["q"]
	var r = first["r"]
	first["q"] = second["q"]
	first["r"] = second["r"]
	second["q"] = q
	second["r"] = r
	settleFoot(first); settleFoot(second)   # R497
	treeFx(first, kind, "the cast is corrected" if kind == "castCorrected" else "the copy is swapped")

func skillTargetView() -> Dictionary:
	var pending = B.get("skillTarget")
	if pending == null: return {}
	var first: String = pending["first"]
	var targets: Array = []
	var picked: Dictionary = {}
	var who: Dictionary = {}
	var player_ships: Array = caps("player")
	for ship in player_ships:
		if ship["id"] == first:
			picked = {"id": ship["id"], "q": ship["q"], "r": ship["r"], "name": ship["name"]}
			who = ship
			break
	var has_well: bool = jt(_deploy_well())
	var is_swap: bool = not bool(pending.get("move", false))
	for ship in player_ships:
		if ship["id"] == first: continue
		if is_swap and has_well:
			if who.is_empty():
				if not _has_safe_swap_partner(ship, player_ships): continue
			elif not _deploy_swap_safe(who, ship): continue
		targets.append({"id": ship["id"], "q": ship["q"], "r": ship["r"], "name": ship["name"]})
	var key: String = treeSkill(pending["kind"])["key"]
	if pending.get("move", false):
		var move_prompt := "Pick a fleet ship below. Rings mark enemy ships." if picked.is_empty() else "Place %s on a lit hex." % picked["name"]
		return {"key": key, "n": treeName(key), "q": move_prompt, "targets": targets, "picked": picked, "hexes": _deploy_choices(who)}
	var prompt := "Pick the first ship to swap." if picked.is_empty() else "Pick a second ship to swap with %s." % picked["name"]
	return {"key": key, "n": treeName(key), "q": prompt, "targets": targets, "picked": picked}

func pickSkillTarget(id: String) -> bool:
	var pending_val: Variant = B.get("skillTarget")
	if not (pending_val is Dictionary): return false
	var pending: Dictionary = pending_val
	if id != "":
		var is_move: bool = bool(pending.get("move", false))
		var player_ships: Array = caps("player")
		var first: Dictionary = {}
		var second: Dictionary = {}
		for ship_val: Variant in player_ships:
			var ship: Dictionary = ship_val
			if ship["id"] == pending["first"]: first = ship
			if ship["id"] == id: second = ship
		if second.is_empty(): return false
		if id == pending["first"]:
			if is_move: return false
			pending["first"] = ""
			return true
		if pending["first"] == "" or is_move:
			if not is_move and jt(_deploy_well()) and not _has_safe_swap_partner(second, player_ships):
				return false
			pending["first"] = id
			return true
		if first.is_empty(): return false
		if jt(_deploy_well()) and not _deploy_swap_safe(first, second): return false
		_deploy_swap(first, second, pending["kind"])
	B.erase("skillTarget")
	_finishBattleSetup(int(pending["enemyCount"]))
	return true

func pickSkillHex(q: int, r: int) -> bool:
	var pending = B.get("skillTarget")
	if pending == null or not pending.get("move", false) or pending["first"] == "": return false
	for ship in caps("player"):
		if ship["id"] == pending["first"]:
			if not _deploy_choices(ship).any(func(h): return h.q == q and h.r == r and h.open): return false
			_deploy_move(ship, pending["kind"], q, r)
			B.erase("skillTarget")
			_finishBattleSetup(int(pending["enemyCount"]))
			return true
	return false
# Every tree effect that a move or a turn in place can trigger, in the order they run. treeAfterMove dispatches from this table
# and nothing else, and _turnsPlayTree reads the same table, so an effect a turn can trigger is always played for real in the
# turn search (Codex round 10, issue 2463: one registration, no second list). Add a new after-move effect here as a row.
# Each row: the skill key, then the handler, called with the ship and the skill when the tree holds that skill.
var AFTER_MOVE_FX: Array = [
	["mirrorTurns", _am_mirrorTurns], ["anglesRecorded", _am_anglesRecorded], ["lensRotates", _am_lensRotates],
	["refraction", _am_refraction], ["silentArchive", _am_silentArchive], ["throatRed", _am_throatRed],
	["loosePack", _am_loosePack], ["formation", _am_formation], ["eclFormation", _am_eclFormation],
	["shadowPos", _am_shadowPos], ["columnStraight", _am_columnStraight], ["flagshipStandard", _am_flagshipStandard],
	["overflow", _am_overflow], ["rotation", _am_rotation], ["drillRevision", _am_drillRevision]]
func treeAfterMove(u) -> void:
	if B == null or B.get("tree") == null or B["tree"].size() == 0 or u == null or jt(u.get("isSq")): return
	for fx in AFTER_MOVE_FX:
		var sk = treeSkill(fx[0])
		if sk != null: fx[1].call(u, sk)
func _am_mirrorTurns(u, _s) -> void:
	if u["side"] == "player" and cmdActive("player", "surge") and not jt(u.get("treeMirrorUsed")):   # the Hullbreakers boss gives surge too, and this runs after its ships move
		u["treeMirrorUsed"] = 1
		var f = treeBestFacing(u)
		if f != null and faceOk(u, f):
			var foes := alive("enemy")
			if _facingWorth(u, f, foes) >= _facingWorth(u, int(u["facing"]), foes): u["facing"] = f   # issue 4567: never away from the best facing
		treeFx(u, "mirrorTurns", "the mirror turns")
func _am_anglesRecorded(u, s) -> void:
	if u["side"] == "player" and cmdActive("player", "surge") and not jt(u.get("treeAngleUsed")) and u.get("treeStartFacing") != null and u["facing"] != u["treeStartFacing"]:
		u["treeAngleUsed"] = 1; u["evBuff"] = min(float(TB.FX_CAPS.ev), z0(u.get("evBuff")) + float(s["n"])); treeFx(u, "anglesRecorded", "a false angle holds")
func _am_lensRotates(u, s) -> void:   # Brin T2b
	if u["side"] == "player" and cmdActive(u["side"], "iron") and not jt(u.get("treeLensRot")) and u.get("treeWardFacing") != null and u["facing"] != u["treeWardFacing"]:
		u["treeLensRot"] = 1; u["evBuff"] = min(float(TB.FX_CAPS.ev), z0(u.get("evBuff")) + float(s["n"])); treeFx(u, "lensRotates", "the lens turns")
func _am_refraction(u, s) -> void:
	if u["side"] == "player" and cmdActive("player", "surge") and (u["mp"] <= 0 or z0(u.get("hexMoved")) >= u["speed"]):   # issue 4567: its own speed in hexes is the full distance, the slip after firing included
		u["treeDeep"] = 1; treeFx(u, "refraction", "the reflection cannot be found beyond range " + ns(s["n"]))
func _am_silentArchive(u, _s) -> void:
	if u["side"] == "player" and cmdActive(u["side"], "hunt") and not jt(u.get("treeSilentMark")):
		for tS in alive("enemy"):
			if not jt(tS.get("isSq")) and not inArc(tS, u, "F"): u["treeSilentMark"] = 1; treeFx(u, "silentArchive", "the archive hides the ship"); break
func _am_throatRed(u, _s) -> void:   # Razormaw capstone 1
	if u["side"] == "player" and cmdActive("player", "surge"):
		var adjT = false
		for x in alive("enemy"):
			if not jt(x.get("isSq")) and hdist(u, x) == 1: adjT = true; break
		if adjT: u["treeRedNext"] = 1
func _am_loosePack(u, _s) -> void:   # Hullbreakers shared B1b
	if u["side"] == "player" and z0(u.get("hexMoved")) > 0 and not _friendlyNear2(u, u["q"], u["r"]):
		treeFx(u, "loosePack", "the pack runs wide")
func _in_formation(u) -> bool:
	if u["side"] != "player": return false
	var near := 0
	for ally in caps("player"):
		# A planned pose is a copy. Exclude its starting ship by id.
		if ally["id"] != u["id"] and hdist(ally, u) == 1: near += 1
	return near >= 2
func _am_formation(u, _s) -> void:
	if _in_formation(u): u["treeFormation"] = 1; treeFx(u, "formation", "the formation is filed")
func _am_eclFormation(u, efE) -> void:   # Eclipse shared B1a
	if u["side"] != "player" or jt(u.get("treeEclForm")): return
	var nearE = 0
	for xE in alive("player"):
		if not is_same(xE, u) and not jt(xE.get("isSq")) and hdist(xE, u) == 1: nearE += 1
	if nearE >= 2: u["treeEclForm"] = 1; u["evBuff"] = min(float(TB.FX_CAPS.get("ev", 45)), z0(u.get("evBuff")) + float(efE["n"])); treeFx(u, "eclFormation", "the formation holds")
func _am_shadowPos(u, _s) -> void:   # Ostrel T2a
	if u["side"] == "player" and cmdActive(u["side"], "hunt") and not jt(u.get("treeShadowPos")) and treeInEnemyRear(u): u["treeShadowPos"] = 1; treeFx(u, "shadowPos", "flank vector held")
func _am_columnStraight(u, cs) -> void:
	if u["side"] == "player" and cmdActive(u["side"], "iron") and treeInColumn(u):
		if treeShieldOver(u, cs["n"]) > 0: treeFx(u, "columnStraight", "the column adds shield")
func _am_flagshipStandard(u, fs) -> void:
	if u["side"] == "player" and cmdActive(u["side"], "iron") and treeInFlagLine(u):
		if treeShieldOver(u, fs["n"]) > 0: treeFx(u, "flagshipStandard", "the flagship holds the line")
func _am_overflow(u, ov) -> void:
	if u["side"] == "player" and cmdActive(u["side"], "iron") and z0(u.get("shMax")) > 0 and not jt(u.get("treeOverflowUsed")) and float(z0(u.get("shp"))) >= float(u["shMax"]):
		u["treeOverflowUsed"] = 1; u["evBuff"] = min(45, z0(u.get("evBuff")) + int(ov["n"])); treeFx(u, "overflow", "the surplus becomes evasion")
func _am_rotation(u, _s) -> void:
	if u["side"] == "player" and cmdActive(u["side"], "iron"): treeRotSwap(u)
func _am_drillRevision(u, _s) -> void:
	if u["side"] == "enemy" and not jt(B.get("treeDrillUsed")):
		B["treeDrillUsed"] = 1; treeDrillMove()
func treeDeepBlocks(u, t) -> bool:
	var s = treeSkill("refraction")
	if t != null and B != null and t.get("m3Deep") != null and t["m3Deep"] == B["round"] and not jt(u.get("isSq")) and hdist(u, t) > 3: return true   # issue 1650 Unseen Copy
	return s != null and t != null and t["side"] == "player" and jt(t.get("treeDeep")) and not jt(u.get("isSq")) and hdist(u, t) > float(s["n"])
# Malek T3a, The Debt Hunts (issue 4743): in the salvo round, side hits count as rear hits on every enemy the ship was strictly
# closer to than any friend when its activation started. Note those enemies once the ship's first order is sure to go
# ahead, and before it does. The note holds for the round, in Classic too. Undoing the first move takes the activation back, and the
# note with it (undoMove). Classic has no activations, so there the note stays.
func huntStart(u) -> void:
	if treeSkill("debtHunts") == null or u["side"] != "player" or jt(u.get("isSq")) or _hunt_noted(u): return
	u["treePreyRear"] = {"r": B["round"], "ids": _hunt_from(u)}
func _hunt_from(u) -> Array:
	return caps("enemy").filter(func(t): return _hunts(u, t)).map(func(t): return t["id"])
# Is this ship strictly closer to t than every friend is now? Wings neither hunt nor count.
func _hunts(u, t) -> bool:
	if jt(t.get("isSq")): return false
	var d = hdist(u, t)
	for v in caps("player"):
		if v["id"] != u["id"] and hdist(v, t) <= d: return false
	return true
func _hunt_noted(u) -> bool:
	var note = u.get("treePreyRear")
	return note is Dictionary and note.get("r") == B["round"]
func treeIsRear(u, t, quad) -> bool:
	if quad == 2: return true
	if not (quad == 1 or quad == 3) or u == null or t == null or u["side"] != "player" or jt(u.get("isSq")): return false
	if not cmdActive("player", "hunt") or treeSkill("debtHunts") == null: return false
	if _hunt_noted(u): return t["id"] in u["treePreyRear"]["ids"]
	var ship = _unitById(u.get("id"))   # a planned shot asks with a copy already moved to the planned hex
	return ship != null and _hunts(ship, t)
func _can_bonus_shot(u, w, t) -> bool:
	return not jt(u.get("dead")) and not jt(t.get("dead")) and u["hp"] > 0 and t["hp"] > 0 and u["side"] != t["side"] and not braceBlocksFire(u) and not unitDisarmed(u) and w["k"] != "flak" and not jt(w.get("off")) and inReach(u, w, t)
func treeExtraShot(u, wi, t, opts) -> bool:   # H4: one weapon fired again, then the gun is put back
	if B == null or u == null or t == null or jt(u.get("dead")) or jt(t.get("dead")) or u["hp"] <= 0 or t["hp"] <= 0: return false
	var w = u["weapons"][wi] if wi >= 0 and wi < u["weapons"].size() else null
	if w == null: return false
	var keep = [w.get("fired"), w.get("cdLeft"), _postFireState(u)]; w["fired"] = false; w["cdLeft"] = 0; var ok = false
	if opts == null: opts = {}
	if canFire(u, w, t, jt(opts.get("allowBraced"))) or (jt(opts.get("forceArc")) and treeArcLegal(u, w, t)) or (jt(opts.get("forceRange")) and treeRangeLegal(u, w, t)):
		ok = fireWeapon(u, wi, t, opts.merged({"bonus": true}))
	w["fired"] = keep[0]; w["cdLeft"] = keep[1]; _restorePostFire(u, keep[2])
	return ok
func treeSpit(u) -> bool:   # Voice T1b: a ship that did not fire can spit once from a live mount that can reach the target
	var s = treeSkill("throatSpits")
	if s == null or B == null or u == null or jt(u.get("dead")) or jt(u.get("isSq")) or u["side"] != "player" or unitDisarmed(u) or braceBlocksFire(u): return false
	var foes = []
	for t in alive("enemy"):
		if not jt(t.get("dead")) and t["hp"] > 0 and not jt(t.get("isSq")): foes.append(t)
	if foes.size() == 0: return false
	var tt = null; var td = 1e9
	for f in foes:
		var d = hdist(u, f)
		if d < td: td = d; tt = f
	var wi = -1; var bv = -1.0
	for i in range(u["weapons"].size()):
		var w = u["weapons"][i]
		if w["k"] == "flak" or not eqn(w.get("off"), 0): continue
		if td > w["r"] or not _tree_mount_bears(u, w, tt): continue
		var v = w["dmg"] * w["shots"]
		if v > bv: bv = v; wi = i
	if wi < 0: return false
	var ok = treeExtraShot(u, wi, tt, {"half": true, "forceArc": true})
	if ok: treeFx(u, "throatSpits", "a throat spits without a bearing")
	return ok
func _wall_on_break(t, att, before) -> void:
	if att["side"] != "enemy" or t["side"] != "player" or t["shMax"] <= 0 or before <= 0 or z0(t.get("shp")) > 0: return
	if treeSkill("wallAnswers") != null and cmdActive("player", "iron") and not jt(t.get("treeAnswerUsed")) and treeWallAnswer(t, att):
		t["treeAnswerUsed"] = 1
func treeWallAnswer(t, att) -> bool:
	if t == null or att == null or jt(t.get("isSq")) or jt(B.get("over")): return false
	var wi = -1; var bv = -INF
	for i in range(t["weapons"].size()):
		var w = t["weapons"][i]
		if not canFire(t, w, att, true): continue
		var v = w["dmg"] * w["shots"]
		if v > bv: bv = v; wi = i   # First mount wins ties.
	if wi < 0: return false
	var ok = treeExtraShot(t, wi, att, {"allowBraced": true})
	if ok: treeFx(t, "wallAnswers", "the wall answers")
	return ok
func treeFreeVolleyShip(u, foe, half = false) -> void:   # H4: Vex's held volley, one ship's free barrage
	if unitDisarmed(u) or braceBlocksFire(u): return
	var b0 = B
	var keep = []
	for w in u["weapons"]: keep.append([w.get("fired"), w.get("cdLeft")])
	var pf = _postFireState(u)
	for w in u["weapons"]: w["fired"] = false; w["cdLeft"] = 0
	for i in range(u["weapons"].size()):
		if not is_same(B, b0) or jt(B.get("over")) or jt(u.get("dead")): break
		var w = u["weapons"][i]; var ts = []
		for t in alive(foe):
			if canFire(u, w, t): ts.append(t)
		if ts.size() == 0: continue
		fireWeapon(u, i, _volley_target(u, w, ts), {"bonus": true, "half": half})
	for i in range(u["weapons"].size()):
		u["weapons"][i]["fired"] = keep[i][0]; u["weapons"][i]["cdLeft"] = keep[i][1]
	_restorePostFire(u, pf)
func treeHeldFire(u) -> void:
	if B == null or B.get("tree") == null or B["tree"].size() == 0 or u == null or jt(u.get("isSq")) or not jt(u.get("treeHeld")): return
	u["treeHeld"] = 0
	if jt(B.get("over")) or jt(u.get("dead")) or not cmdActive("player", "barrage"): return
	var b0 = B; var tierArg = B["cmd"]["tier"] if B.get("cmd") != null else null
	B["volleyMul"] = {"side": "player", "m": 1.0 + cmdPow("barrage", tierArg)}
	treeFreeVolleyShip(u, "enemy")
	if is_same(B, b0): B["volleyMul"] = null
	treeFx(u, "heldAccount", "the held volley fires after the move")
func treeEscortWing(t) -> Variant:   # H16: an escort wing takes the first gunfire aimed at its named friend
	var s = treeSkill("escortName")
	if s == null or B == null or B.get("tr") == null or t == null: return null
	if B["tr"].get("escortUsed") == null: B["tr"]["escortUsed"] = {}
	var used = B["tr"]["escortUsed"]
	for sq in alive("player"):
		if not jt(sq.get("isSq")) or sq.get("escort") != t.get("id"): continue
		if jt(used.get(sq["id"])): continue
		used[sq["id"]] = 1; return sq
	return null
func treeRecordedAngle(side) -> void:
	if treeSkill("recordedAngle") == null or side != "player" or not cmdActive(side, "barrage"): return
	for u in alive(side):
		if jt(u.get("isSq")): continue
		if not (u["turnsLeft"] >= u["turns"]): continue
		var f = treeBestFacing(u)
		if f == null or f == int(u["facing"]) or not faceOk(u, f): continue
		u["facing"] = f; treeFx(u, "recordedAngle", "the lens turns before the volley")
func commandFor(side):
	if side != "player": return null
	if RUN != null and jt(RUN.get("cmdOverride")): return RUN["cmdOverride"]
	var id = RUN["admiral"] if RUN != null and jt(RUN.get("admiral")) else "vex"; var a = ADMIRALS.get(id)
	if a != null and jt(a.get("cmd")): return a["cmd"]
	return ADMIRALS["vex"]["cmd"]
func canCommand(side) -> bool: return B != null and not jt(B.get("over")) and side == "player" and commandFor(side) != null and B["round"] >= 1 and (not jt(B.get("cmdUsed")) or spareReady())
# issue 1653 Reserve Signal Key: the Command a second time each battle, at tier 0, never in the round of the first
func spareReady() -> bool: return B != null and rfx("spare") > 0 and jt(B.get("cmdUsed")) and not jt(B.get("spareUsed")) and B.get("cmd") is Dictionary and B["round"] > int(B["cmd"]["round"])
# ---------- issue 1651 (R404): Command riders, one extra effect per admiral's Command from level 1 (CMD_RIDERS) ----------
# The rider follows the Command, not the admiral in the chair: a Command swapped in by Mastery III (RUN.cmdOverride) brings
# its own admiral's rider. Player only. B.rider = {k: owning admiral, r: round the Command was given}.
func riderOf(c) -> String:
	if not (c is Dictionary): return ""
	if c.get("rider") is String and TB.CMD_RIDERS.has(c["rider"]): return c["rider"]
	var own = RUN["admiral"] if (RUN != null and jt(RUN.get("admiral"))) else ""
	var cands = ([own] if ADMIRALS.has(own) else []) + ADMIRALS.keys()
	for k in cands:
		var ac = ADMIRALS[k].get("cmd")
		if ac is Dictionary and ac.get("id") == c.get("id") and ac.get("n") == c.get("n") and TB.CMD_RIDERS.has(k): return k
	return ""
func riderLine(c) -> String:
	var k = riderOf(c)
	return str(TB.CMD_RIDERS[k]["line"]) if k != "" else ""
func riderN(k) -> float: return float(z0(TB.CMD_RIDERS[k].get("n"))) if TB.CMD_RIDERS.has(k) else 0.0
func riderOn(k) -> bool: return B != null and B.get("rider") is Dictionary and B["rider"].get("k") == k and B["rider"].get("r") == B["round"]
# the barrage riders ride every volley the player's Command fires, including a volley a tree skill holds for later
func riderVolley(k, u) -> bool: return B != null and u != null and u.get("side") == "player" and not jt(u.get("isSq")) and B.get("rider") is Dictionary and B["rider"].get("k") == k and jt(B.get("volleyMul")) and B["volleyMul"]["side"] == "player"
# the rider callout: one floating word over a ship, and one log line per Command
func riderFx(u, txt) -> void:
	riderCount()
	if u != null: flt(u, str(txt), "#e8c66a", -52)
func riderCount() -> void:   # B.rider.fired: how often the rider acted this battle (the parity records and the balance sims read it)
	if B != null and B.get("rider") is Dictionary: B["rider"]["fired"] = z0(B["rider"].get("fired")) + 1
func riderFxOnce(u, txt) -> void:   # once per ship per round, so a many-hit volley does not stack callouts
	if u == null or B == null: return
	if u.get("riderFxR") == B["round"]: return
	u["riderFxR"] = B["round"]; riderFx(u, txt)
func riderFace(u) -> bool: return B != null and u != null and u.get("riderFace") != null and u["riderFace"] == B["round"]   # Thorne
func riderEvCut(t) -> float:   # Vorn: evasion cut by this round's hits
	var v = t.get("riderEvDown")
	return float(v["n"]) if (v is Dictionary and B != null and v.get("r") == B["round"]) else 0.0
func useCommand(side) -> bool:
	if not canCommand(side): return false
	undoSpend()
	var second = jt(B.get("cmdUsed"))   # issue 1653 Reserve Signal Key
	var c = commandFor(side); var tier = 0 if second else cmdTier(); B["cmdUsed"] = true; B["cmd"] = {"id": c["id"], "side": side, "round": B["round"], "tier": tier}
	var rk = riderOf(c) if (side == "player" and not second) else ""
	if rk != "": B["rider"] = {"k": rk, "r": B["round"]}   # issue 1651
	if second:
		B["spareUsed"] = true
		for xS in alive(side):
			if jt(xS.get("pflag")): flt(xS, "Second call", "#f0b35a", -40); break
	if jt(B.get("usage")) and side == "player": B["usage"]["cmd"] = B["usage"]["cmd"] + 1
	var prefix := "Admiral's Command" + ((" at power " + ns(tier + 1) + " of 3") if jt(tier) else "") + ": " + String(c["n"]) + ". "
	var fac = RUN["fac"] if (RUN != null and jt(RUN.get("fac"))) else "sunward"
	var shown := cmdDesc(c, tier, fac)
	logm(prefix + shown, "p" if side == "player" else "e")
	if rk != "": logm("Rider: " + riderLine(c), "p")   # issue 1651
	emit({"t": "command", "side": side, "id": c["id"], "tier": tier, "unit": null})
	var ok = runCommand(side, c, tier); hook("command " + side); return ok
func cmdRec(side) -> Variant:
	if B == null: return null
	return B.get("cmdE") if side == "enemy" else B.get("cmd")
func cmdPow(id, tier, side = null) -> float:
	var p = CMD_POW.get(id)
	if p == null: return 0.0
	if tier == null:
		var c = cmdRec(side if side != null else "player"); tier = z0(g(c, "tier"))
	return p[int(tier)]
func cmdActive(side, id) -> bool:
	var c = cmdRec(side)
	return c != null and c.get("id") == id and c.get("round") == B["round"]
func _filed_armor(t) -> bool: return t["side"] == "player" and not jt(t.get("isSq")) and cmdActive("player", "iron") and not jt(t.get("treeRoundFired"))
func cmdTaken(t) -> float:
	var cut = 0.0
	if cmdActive(t["side"], "iron"): cut = cmdPow("iron", null, t["side"])
	elif t["side"] == "player" and B != null and B.get("treeIronExtra") != null and B["treeIronExtra"]["r"] == B["round"]:
		cut = z0(B["treeIronExtra"].get("pow"))
		var hcC = treeSkill("holdCounted")   # issue 4567: the wall already stands this round, so holding still adds to it
		if hcC != null and z0(t.get("ironCarry")) > 0: cut = min(0.95, cut + float(hcC["n"]))
	elif t["side"] == "player": cut = z0(t.get("ironCarry"))
	if t["side"] != "player": return max(0.05, 1.0 - cut) if cut > 0 else 1.0   # every rule below needs one of your ships
	var wc = t.get("treeWallCarry")
	if wc != null and (wc["r"] == B["round"] or wc.get("r2") == B["round"]) and t["side"] == "player": cut = max(cut, float(wc["pow"]))   # Seveth capstone 2 (r2: issue 1650 Enduring Shade Wall)
	var ps = treeSkill("platesShadow")
	if ps != null and t["side"] == "player" and cmdActive("player", "iron") and B.get("treePlate") != null and B["treePlate"]["r"] == B["round"]:
		cut = ps["stacked" if t["id"] == B["treePlate"]["id"] else "spread"][int(B["cmd"]["tier"])]
	var tr = treeSkill("twiceRestored")
	if tr != null and t["side"] == "player" and cmdActive("player", "iron") and jt(t.get("treeRepaired")): cut = min(0.95, cut + float(tr["n"]))   # Seveth T1b
	var up = treeSkill("unpaid")
	if up != null and cut > 0 and t["side"] == "player" and t["hp"] < t["maxHp"] / 2.0: cut = min(0.95, cut + float(up["n"]))   # Thale T3a
	var scC = treeSkill("standardCovers")
	if scC != null and t["side"] == "player" and cmdActive("player", "iron"): cut = min(0.95, cut + float(scC["n"]))   # Maren capstone 1
	elif scC != null and t["side"] == "player" and B.get("cmd") != null and B["cmd"].get("id") == "iron" and B["cmd"].get("round") == B["round"] - 1 and capM3("standardCovers"): cut = min(0.95, cut + float(scC["n"]) * 0.5)   # issue 1650 Residual Line Order
	var faC = treeSkill("filedArmor")
	if faC != null and _filed_armor(t): cut = min(0.95, cut + float(faC["n"]))   # Maren T3b (issue 4572: a share of the hit, no longer 15 points off every shot)
	var wsC = treeSkill("weakSide")
	if wsC != null and t["side"] == "player" and cmdActive("player", "iron") and B != null and B.get("treeWeakShip") != null and B["treeWeakShip"]["r"] == B["round"] and t["id"] == B["treeWeakShip"]["id"]: cut = min(0.95, cut + float(wsC["n"]))   # Brin T1a
	var shC = treeSkill("screensShift")
	if shC != null and t["side"] == "player" and cmdActive("player", "iron") and B != null:
		if B.get("treeShiftUp") != null and B["treeShiftUp"]["r"] == B["round"] and t["id"] == B["treeShiftUp"]["id"]: cut = min(0.95, cut + float(shC["n"]))
		if B.get("treeShiftDown") != null and B["treeShiftDown"]["r"] == B["round"] and t["id"] == B["treeShiftDown"]["id"]: cut = max(0.0, cut - float(shC["n"]))   # Thale T1b
	var weC = treeSkill("wallEarly")
	if weC != null and t["side"] == "player" and cmdActive("player", "iron") and B != null and z0(B.get("treeWallEarly")) == B["round"]: cut = min(0.95, cut + float(weC["n"]))   # Thale T2a
	if cut > 0 and t["side"] == "player" and not jt(t.get("isSq")) and not jt(t.get("pflag")) and riderOn("maren"):
		for xM in B["units"]:
			if jt(xM.get("pflag")) and xM["side"] == "player" and not jt(xM.get("dead")) and not jt(xM.get("treeOff")) and hdist(xM, t) == 1: cut = min(0.95, cut + riderN("maren")); break   # issue 1651 Maren rider
	return max(0.05, 1.0 - cut) if cut > 0 else 1.0   # issue 1560: a hit always takes at least 5%
# Issue 4184: choose when to warn. Once announced, the next round is binding.
func _boss_command_ready(id: String) -> bool:
	var ships := caps("enemy")
	if id == "restore":
		ships = ships.filter(func(ship): return not jt(ship.get("burning")))
		if ships.is_empty(): return false   # issue 4552: no warning for a repair that would mend nothing
	if B["round"] >= 3: return true
	if id in ["restore", "iron"]:
		for ship in ships:
			if ship.hp < ship.maxHp or (id == "iron" and ship.shp < ship.shMax): return true
		return false
	# Barrage, Hunt and Surge need contact by next round. Allow a move into range.
	var targets := caps("player")
	for ship in ships:
		var distance := _mind(ship, targets)
		var stride = max(1, ship.speed - z0(g(ship.get("st"), "engine")))
		if id == "surge" and distance <= stride + 1 + cmdPow("surge", 1): return true
		for w in ship.weapons:
			if w.k != "flak" and not jt(w.get("off")) and distance <= stride + w.r: return true
	return false

func bossCmdTick() -> void:
	if B == null or jt(B.get("over")) or jt(B.get("cmdEUsed")): return
	var boss: Variant = null
	for u in B["units"]:
		if u["side"] == "enemy" and jt(g(u.get("t"), "boss")) and not jt(u.get("dead")): boss = u; break
	if boss == null: return
	var c = BOSS_CMD.get(boss["fac"])
	if c == null: return
	if B.get("cmdENext") != null or not _boss_command_ready(c.id): return
	B["cmdENext"] = B["round"] + 1
	flt(boss, "Preparing: " + String(c["n"]), "#ff8a6a", -56)
	logm(String(boss["name"]) + " is preparing " + String(c["n"]) + ". " + bossCmdText(c, boss["fac"]) + " It strikes next round.", "e")
	emit({"t": "command_warning", "side": "enemy", "id": c["id"], "round": B["cmdENext"], "unit": boss["id"]})
func bossCmdFire() -> void:
	if B == null or jt(B.get("over")) or jt(B.get("cmdEUsed")) or B.get("cmdENext") == null or B["round"] < B["cmdENext"]: return
	var boss: Variant = null
	for u in B["units"]:
		if u["side"] == "enemy" and jt(g(u.get("t"), "boss")) and not jt(u.get("dead")): boss = u; break
	if boss == null:
		B["cmdEUsed"] = true; return
	var c = BOSS_CMD[boss["fac"]]
	B["cmdEUsed"] = true; B["cmdE"] = {"id": c["id"], "side": "enemy", "round": B["round"], "tier": 1}; logm(String(boss["name"]) + ": " + String(c["n"]) + "!", "e")
	emit({"t": "command", "side": "enemy", "id": c["id"], "tier": 1, "unit": boss["id"]})
	runCommand("enemy", c, 1)
# One scorer for the read-only forecast, held shots and the live barrage.
func _volley_target(u, w, targets):
	var value = func(t):
		var e = expectedVs(u, w, t)
		return e.hull + e.shield * 0.3 + (25.0 if e.hull >= t["hp"] else 0.0)
	JSM.ssort(targets, func(a, b): return value.call(b) - value.call(a))
	return targets[0]

# Read-only target preview for barrage Commands (Fire for effect, Synchronized volley, etc.), without mutating state or RNG.
func barragePreview(side = "player") -> Array:
	var out: Array = []
	if B == null or jt(B.get("over")): return out
	var foe = "enemy" if side == "player" else "player"
	var foes: Array = alive(foe)
	var named = treeChoice("enemy") if (side == "player" and treeSkill("namedLedger") != null) else null
	var eg = treeSkill("everyGun") if side == "player" else null
	var acid = treeSkill("acidBeforeAim") if side == "player" else null
	var olS = treeChoice("ship") if (side == "player" and treeSkill("oneLens") != null) else null
	var olT = treeChoice("enemy") if (olS != null and treeSkill("oneLens") != null) else null
	var sunT = treeChoice("enemy") if (side == "player" and treeSkill("sunLens") != null) else null
	var grandS = treeSkill("grandLedger") if (side == "player" and B.get("tr") != null and not jt(B["tr"].get("grandUsed"))) else null
	var grandT = treeChoice("enemy") if grandS != null else null
	for u in caps(side):
		var counts := {}
		var names := {}
		var order: Array = []
		var own = null
		if eg != null:
			var ov = -INF
			for t in foes:
				if jt(t.get("isSq")): continue
				for w in u["weapons"]:
					if _can_bonus_shot(u, w, t):
						var eo = expectedVs(u, w, t); var vo = eo["hull"] + eo["shield"] * 0.3
						if vo > ov: ov = vo; own = t
		for w in u["weapons"]:
			var ts: Array = []
			for t in foes:
				if _can_bonus_shot(u, w, t): ts.append(t)
			if ts.is_empty(): continue
			var pick_t = _volley_target(u, w, ts)
			if olS != null and u["id"] == olS["id"] and olT != null and _can_bonus_shot(u, w, olT): pick_t = olT
			elif sunT != null and _can_bonus_shot(u, w, sunT): pick_t = sunT
			elif grandT != null and _can_bonus_shot(u, w, grandT): pick_t = grandT
			elif named != null and _can_bonus_shot(u, w, named): pick_t = named
			elif acid != null:
				JSM.ssort(ts, func(a, b2):
					var dd = hdist(u, a) - hdist(u, b2)
					if dd != 0: return dd
					return -1.0 if str(a["id"]) < str(b2["id"]) else 1.0)
				pick_t = ts[0]
			elif eg != null and own != null and _can_bonus_shot(u, w, own): pick_t = own
			var tid := str(pick_t["id"])
			if not counts.has(tid):
				counts[tid] = 0
				names[tid] = str(pick_t["name"])
				order.append(tid)
			counts[tid] = int(counts[tid]) + 1
		var t_list: Array = []
		for tid in order:
			t_list.append({"id": tid, "name": names[tid], "guns": int(counts[tid])})
		out.append({"ship_id": str(u["id"]), "ship": str(u["name"]), "targets": t_list})
	return out
func runCommand(side, c, tier) -> bool:
	var foe = "enemy" if side == "player" else "player"; var bStart = B
	for u in caps(side): flt(u, String(c["n"]), "#e8c66a" if side == "player" else "#ff8a6a", -44)
	if c["id"] == "barrage":
		var late: bool = side == "player" and jt(B.get("treeDebtDue"))   # the held volley of Debt Comes Due (treeRoundFx)
		var ddB = treeMay("debtDue") if not late else null
		if ddB != null and side == "player":
			if B.get("treePending") == null: B["treePending"] = []
			# issue 4567: the Command grows one power level a round while it is held, and the delayed volley keeps that growth
			B["treePending"].append({"k": "debtDue", "r": B["round"], "tier": min(2, int(tier) + 1)}); treeFx(treeFlagUnit(), "debtDue", "delayed volley held for next round")
			if is_same(B, bStart): checkEnd()
			return true   # Vex T3b: the volley is delayed
		treeRecordedAngle(side)
		var b0 = B; var live = liveFrom(null); B["volleyMul"] = {"side": side, "m": 1.0 + cmdPow("barrage", tier)}
		B["treeNoon"] = treeSkill("noonChoice") != null and side == "player" and not alive("player").any(func(x): return not jt(x.get("isSq")) and (z0(x.get("hexMoved")) > 0 or jt(x.get("treeRoundFired"))))
		var cf = treeSkill("copyFires"); var osc = treeSkill("oneSunCopied")
		var held = treeChoice("ship") if (side == "player" and not late and treeMay("heldAccount") != null) else null; var heldOnce = false
		var named = treeChoice("enemy") if (side == "player" and treeSkill("namedLedger") != null) else null
		if named != null: treeFx(named, "namedLedger", "the volley is aimed by name")
		var eg = treeSkill("everyGun") if side == "player" else null
		var acid = treeSkill("acidBeforeAim") if side == "player" else null
		var spits = treeSkill("throatSpits") if side == "player" else null
		var grows = treeSkill("volleyGrows") if side == "player" else null
		var mouth = treeSkill("mouthDeep") if side == "player" else null
		var mouthShip = treeChoice("ship") if mouth != null else null
		var olS = treeChoice("ship") if (side == "player" and treeSkill("oneLens") != null) else null
		var olT = treeChoice("enemy") if (olS != null and treeSkill("oneLens") != null) else null
		if olS != null and olT != null: B["tr"]["oneLens"] = {"ship": olS["id"], "tgt": olT["id"]}; treeFx(olS, "oneLens", "one lens, one target")   # Saro T1b
		var sunS = treeSkill("sunLens") if side == "player" else null
		var sunT = treeChoice("enemy") if sunS != null else null
		if sunS != null and sunT != null: B["tr"]["sunTarget"] = sunT["id"]; B["tr"]["sunFirstDone"] = 0; treeFx(sunT, "sunLens", "the sun goes through one lens")   # Saro capstone 1
		if sunT != null and capM3("sunLens"): sunT["m3Strip"] = z0(sunT.get("m3Strip")) + 0.1; m3Fx(sunT, "sunLens", "the target loses 10% armor for the battle")   # issue 1650 Mastery III
		var grandS = treeSkill("grandLedger") if (side == "player" and B.get("tr") != null and not jt(B["tr"].get("grandUsed"))) else null
		var grandT = treeChoice("enemy") if grandS != null else null
		if grandS != null and grandT != null: B["tr"]["grandUsed"] = 1; B["tr"]["grandTarget"] = grandT["id"]; B["tr"]["grandFirstDone"] = 0; treeFx(grandT, "grandLedger", "target marked on the roll")   # Vex capstone 1
		if grandT != null and grandS != null and capM3("grandLedger"): grandT["m3NoBrace"] = B["round"]; m3Fx(grandT, "grandLedger", "the marked ship cannot brace"); flt(grandT, "Exposed", "#ff7a6e", -24)   # issue 1650 Mastery III
		var lastA = treeSkill("lastAccount") if side == "player" else null
		var srS = treeSkill("spatRounds") if side == "player" else null
		var spatSet = {}
		if srS != null:
			var cc = []; var allN = 0
			for xS in alive("player"):
				if jt(xS.get("isSq")) or jt(xS.get("dead")): continue
				allN += 1
				var canS = false   # only ships with nothing to fire at now hold their spit; the default never holds a ship that could fire
				for tS in alive(foe):
					if jt(tS.get("isSq")): continue
					for wS in xS["weapons"]:
						if canFire(xS, wS, tS): canS = true; break
					if canS: break
				if not canS: cc.append(xS)
			JSM.ssort(cc, func(a, b2):
				var da = 0.0
				for wA in a["weapons"]:
					if wA["k"] != "flak": da += float(wA["dmg"]) * float(wA["shots"])
				var db = 0.0
				for wB in b2["weapons"]:
					if wB["k"] != "flak": db += float(wB["dmg"]) * float(wB["shots"])
				var dd = db - da
				if dd != 0: return dd
				return -1.0 if str(a["id"]) < str(b2["id"]) else 1.0)
			var take = int(floor(float(allN) / 2.0))
			for iS in range(min(take, cc.size())): spatSet[cc[iS]["id"]] = 1
		var ta = treeSkill("targetArchived") if side == "player" else null
		var taPick = {}
		var taCount = {}
		if ta != null:
			for uT in alive("player"):
				if jt(uT.get("isSq")) or jt(uT.get("dead")): continue
				var ownT = null; var ovT = -INF
				for tT in alive(foe):
					if jt(tT.get("isSq")): continue
					for wT in uT["weapons"]:
						if canFire(uT, wT, tT):
							var eT = expectedVs(uT, wT, tT); var vT = eT["hull"] + eT["shield"] * 0.3
							if vT > ovT: ovT = vT; ownT = tT
				if ownT != null:
					taPick[uT["id"]] = ownT["id"]; taCount[ownT["id"]] = z0(taCount.get(ownT["id"])) + 1   # Umbra T2b: every ship picks its own target before the volley
		for u in caps(side):
			if jt(B.get("over")) or not live.call(): break
			if unitDisarmed(u) or braceBlocksFire(u): continue
			var firedAny = false
			if spatSet.has(u["id"]): continue
			if held != null and not heldOnce and u["id"] == held["id"] and z0(u.get("hexMoved")) == 0:
				u["treeHeld"] = 1; heldOnce = true; treeFx(u, "heldAccount", "the volley is held for the move"); continue
			var ll = treeSkill("longLight"); var bumped = 0.0
			if ll != null and side == "player" and u["turnsLeft"] >= u["turns"]:
				bumped = treeAddVal(u, "lanceRange", ll["n"])
				if bumped > 0:
					for w in u["weapons"]:
						if w["k"] == "lance": w["r"] = w["r"] + bumped; w["opt"] = w["opt"] + bumped
					treeFx(u, "longLight", "lances reach further")
			var own = null
			if eg != null:
				var ov = -INF
				for t in alive(foe):
					if jt(t.get("isSq")): continue
					for w in u["weapons"]:
						if canFire(u, w, t):
							var eo = expectedVs(u, w, t); var vo = eo["hull"] + eo["shield"] * 0.3
							if vo > ov: ov = vo; own = t
				if own != null:
					var npick = z0(B["tr"]["volleyPick"].get(own["id"]))
					if npick > 0: u["treeAimPlus"] = treeAddVal(u, "aim", eg["n"]); treeFx(u, "everyGun", "a shared solution")
					B["tr"]["volleyPick"][own["id"]] = npick + 1
			if ta != null and taPick.get(u["id"]) != null:
				var tidT = taPick[u["id"]]
				if z0(taCount.get(tidT)) == 1: u["treeAimTgt"] = tidT; treeFx(u, "targetArchived", "the archived target is unshared")   # Umbra T2b
			var keep = []
			for w in u["weapons"]: keep.append([w.get("fired"), w.get("cdLeft")])   # B-20 refits lack both; restored as undefined
			var pf = _postFireState(u)
			for w in u["weapons"]:
				w["fired"] = false; w["cdLeft"] = 0
			var foesBefore = alive(foe).size()
			u["treeVolleyHit"] = 0
			for i in range(u["weapons"].size()):
				if jt(B.get("over")) or not live.call() or jt(u.get("dead")): break
				var w = u["weapons"][i]; var ts = []
				for t in alive(foe):
					if canFire(u, w, t): ts.append(t)
				if ts.size() == 0: continue
				firedAny = true
				var pick = _volley_target(u, w, ts)
				if olS != null and u["id"] == olS["id"] and olT != null and canFire(u, w, olT): pick = olT
				elif sunT != null and canFire(u, w, sunT): pick = sunT
				elif grandT != null and canFire(u, w, grandT): pick = grandT
				elif named != null and canFire(u, w, named): pick = named
				elif acid != null:
					JSM.ssort(ts, func(a, b2):
						var dd = hdist(u, a) - hdist(u, b2)
						if dd != 0: return dd
						return -1.0 if str(a["id"]) < str(b2["id"]) else 1.0)
					pick = ts[0]; treeFx(u, "acidBeforeAim", "the nearest enemy is chosen")   # Voice T1a
				elif eg != null and own != null and canFire(u, w, own): pick = own
				fireWeapon(u, i, pick)
			u["treeAimPlus"] = 0
			if ta != null: u["treeAimTgt"] = null
			for i in range(u["weapons"].size()):
				u["weapons"][i]["fired"] = keep[i][0]; u["weapons"][i]["cdLeft"] = keep[i][1]
			if bumped > 0:
				for w in u["weapons"]:
					if w["k"] == "lance": w["r"] = w["r"] - bumped; w["opt"] = w["opt"] - bumped
			_restorePostFire(u, pf)
			if spits != null and not firedAny and not jt(u.get("dead")) and not jt(B.get("over")): treeSpit(u)   # Voice T1b
			if grows != null and jt(u.get("treeVolleyHit")) and not jt(u.get("dead")) and not jt(B.get("over")):
				var bw = -1; var bt2 = null; var bv = -1.0
				for i in range(u["weapons"].size()):
					var w2 = u["weapons"][i]
					if w2["k"] == "flak" or jt(w2.get("off")): continue
					for t2 in alive(foe):
						if not _can_bonus_shot(u, w2, t2): continue
						var e2 = expectedVs(u, w2, t2); var v2 = e2["hull"] + e2["shield"] * 0.3
						if v2 > bv: bv = v2; bw = i; bt2 = t2
				var fullVG = bt2 != null and capM3("volleyGrows") and bt2["hp"] < bt2["maxHp"] / 2.0   # issue 1650 Deep Bile Follow-Up
				if fullVG: m3Fx(u, "volleyGrows", "the follow-up bursts at full damage")
				if bw >= 0 and bt2 != null and treeExtraShot(u, bw, bt2, {"half": not fullVG}): treeFx(u, "volleyGrows", "follow-up acid burst")   # Voice capstone 1
			if mouth != null and mouthShip != null and u["id"] == mouthShip["id"] and not jt(u.get("dead")) and not jt(B.get("over")):
				var bt3 = null; var bv3 = -1.0
				for t3 in alive(foe):
					var v3 = 0.0
					for w3 in u["weapons"]:
						if w3["k"] == "flak" or jt(w3.get("off")): continue
						if _can_bonus_shot(u, w3, t3):
							var e3 = expectedVs(u, w3, t3); v3 += e3["hull"] + e3["shield"] * 0.3
					if v3 > bv3: bv3 = v3; bt3 = t3
				if bt3 != null and capM3("mouthDeep"): bt3["m3Strip"] = z0(bt3.get("m3Strip")) + 0.1; m3Fx(bt3, "mouthDeep", "the acid strips 10% armor for the battle")   # issue 1650 Corrosive Deluge
				if bt3 != null:
					for rep in range(2):
						for i in range(u["weapons"].size()):
							if jt(bt3.get("dead")) or jt(B.get("over")) or jt(u.get("dead")): break
							if _can_bonus_shot(u, u["weapons"][i], bt3): treeExtraShot(u, i, bt3, {})
					treeFx(u, "mouthDeep", "all acid sacs discharge twice")   # Voice capstone 2
			if side == "player" and cf != null and not jt(u.get("dead")) and not jt(B.get("over")) and alive(foe).size() < foesBefore:
				var bt2 = null; var bv2 = -INF; var bwi = -1
				for t2 in alive(foe):
					if jt(t2.get("isSq")): continue
					for i in range(u["weapons"].size()):
						var w2 = u["weapons"][i]
						if not _can_bonus_shot(u, w2, t2): continue
						var e2 = expectedVs(u, w2, t2); var v2 = e2["hull"] + e2["shield"] * 0.3
						if v2 > bv2: bv2 = v2; bt2 = t2; bwi = i
				if bwi >= 0 and treeExtraShot(u, bwi, bt2, {}): treeFx(u, "copyFires", "the copy fires again")   # Umbra T2a
			if side == "player" and osc != null and not jt(u.get("dead")) and not jt(B.get("over")):
				var low = null; var lows = alive(foe).filter(func(x): return not jt(x.get("isSq")))
				JSM.ssort(lows, func(a, b3):
					var dd = a["hp"] - b3["hp"]
					if dd != 0: return dd
					return -1.0 if str(a["id"]) < str(b3["id"]) else 1.0)
				var lowN = 2 if capM3("oneSunCopied") else 1   # issue 1650 Twin Sun Copies: the two weakest enemies
				for li in range(min(lowN, lows.size())):
					low = lows[li]
					if jt(low.get("dead")): continue
					var any2 = false
					for i in range(u["weapons"].size()):
						if jt(B.get("over")) or jt(u.get("dead")): break
						if _can_bonus_shot(u, u["weapons"][i], low):
							if treeExtraShot(u, i, low, {"half": true}): any2 = true
					if any2 and li == 0: treeFx(u, "oneSunCopied", "the sun is copied")   # Umbra capstone 2
					if any2 and li == 1: m3Fx(u, "oneSunCopied", "the copy strikes the two weakest enemies")
			if side == "player" and lastA != null and not jt(u.get("dead")) and not jt(B.get("over")) and alive(foe).size() < foesBefore:
				var btL = null; var bvL = -INF
				for t2L in alive(foe):
					if jt(t2L.get("isSq")): continue
					for w2L in u["weapons"]:
						if not _can_bonus_shot(u, w2L, t2L): continue
						var e2L = expectedVs(u, w2L, t2L); var v2L = e2L["hull"] + e2L["shield"] * 0.3
						if v2L > bvL: bvL = v2L; btL = t2L
				if btL != null:
					var wiL = -1
					for iL in range(u["weapons"].size()):
						if _can_bonus_shot(u, u["weapons"][iL], btL): wiL = iL; break
					if wiL >= 0 and treeExtraShot(u, wiL, btL, {}): treeFx(u, "lastAccount", "final follow-up volley")   # Vex capstone 2
					if wiL >= 0 and jt(btL.get("dead")) and capM3("lastAccount") and not jt(u.get("m3LastUsed")) and not jt(u.get("dead")) and not jt(B.get("over")):
						u["m3LastUsed"] = 1; var bt3 = null; var bv3 = -INF   # issue 1650 Settled in Full
						for t3 in alive(foe):
							if jt(t3.get("isSq")): continue
							for w3 in u["weapons"]:
								if not _can_bonus_shot(u, w3, t3): continue
								var e3 = expectedVs(u, w3, t3); var v3 = e3["hull"] + e3["shield"] * 0.3
								if v3 > bv3: bv3 = v3; bt3 = t3
						if bt3 != null:
							for i3 in range(u["weapons"].size()):
								if _can_bonus_shot(u, u["weapons"][i3], bt3):
									if treeExtraShot(u, i3, bt3, {}): m3Fx(u, "lastAccount", "one more shot for the second kill")
									break
		if srS != null:
			var idsS = _sorted_keys(spatSet)
			if idsS.size() > 0:
				if B.get("treePending") == null: B["treePending"] = []
				B["treePending"].append({"k": "spatRounds", "r": B["round"], "ids": idsS})
				treeFx(treeFlagUnit(), "spatRounds", "half the acid volley held")   # Voice T2b
		var ovB = treeSkill("oneVoice")
		if ovB != null and side == "player" and not jt(B.get("treeOneVoiceUsed")):
			var eB = treeChoice("enemy")
			if eB != null and capM3("oneVoice"): eB["m3StripR"] = {"r": B["round"], "v": 0.15}; m3Fx(eB, "oneVoice", "the named target loses 15% armor this round")   # issue 1650 Breached Solution
			if eB != null:
				B["treeOneVoiceUsed"] = 1; B["tr"]["firstStopTarget"] = eB["id"]; B["tr"]["firstStopDone"] = 0
				for uB in alive("player"):
					if jt(B.get("over")) or jt(uB.get("dead")) or jt(uB.get("isSq")) or not inSync(uB): continue
					if jt(eB.get("dead")): break
					treeVolleyAt(uB, eB)
				B["tr"]["firstStopTarget"] = null; treeFx(treeFlagUnit(), "oneVoice", "every synced ship fires as one")
		if is_same(B, b0): B["volleyMul"] = null
		if treeSkill("flawForever") != null and side == "player" and B.get("tr") != null and B["tr"].get("volleyHits") != null:
			var best = null; var bn = 0.0
			for k in _sorted_keys(B["tr"]["volleyHits"]):
				var n = z0(B["tr"]["volleyHits"][k]); if n > bn: bn = n; best = k
			if best != null:
				B["treeFlaw"] = best; var bt = null; var bf2 = null
				for x in B["units"]:
					if x["id"] == best: bt = x
					if jt(x.get("pflag")) and not jt(x.get("dead")): bf2 = x
				treeFx(bt if bt != null else bf2, "flawForever", "the flaw is marked for the battle")
				if capM3("flawForever"): m3Fx(bt if bt != null else bf2, "flawForever", "every weapon finds the flaw")   # issue 1650 Mastery III
		var mm = treeSkill("manyMouths")
		if mm != null and side == "player" and B.get("tr") != null and B["tr"].get("volleyShips") != null:
			var ids = []
			for k in B["tr"]["volleyShips"].keys():
				if B["tr"]["volleyShips"][k].size() >= 4:
					ids.append(k); var tm = null
					for x in B["units"]:
						if x["id"] == k: tm = x; break
					if tm != null: treeFx(tm, "manyMouths", "four bio-ships converge on one hull")
			if ids.size() > 0:
				if B.get("treePending") == null: B["treePending"] = []
				B["treePending"].append({"k": "manyMouths", "r": B["round"], "ids": ids})
		var bs = treeSkill("burnStays")
		if bs != null and side == "player" and B.get("tr") != null and B["tr"].get("burnStays") != null:
			var anyB = false
			for k in B["tr"]["burnStays"].keys():
				if z0(B["tr"]["burnStays"][k]) > 0: anyB = true
			if anyB:
				if B.get("treePending") == null: B["treePending"] = []
				B["treePending"].append({"k": "burnStays", "r": B["round"], "map": B["tr"]["burnStays"].duplicate(true)})
				treeFx(_treeFlag(), "burnStays", "the burn will stay")
		if treeSkill("noonRepeat") != null and side == "player":
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "noonRepeat", "r": B["round"]})
	if c["id"] == "hunt":
		if treeSkill("longCopy") != null and side == "player":
			for u in caps("player"):
				var gL = treeRearApproach(u)
				if gL != null and treeStepToward(u, gL, 2) > 0:
					treeFx(u, "longCopy", "the long copy strikes")   # Ostrel capstone 2
					if capM3("longCopy"): u["m3Deep"] = B["round"]; m3Fx(u, "longCopy", "unseen beyond range 3 until it fires"); flt(u, "Shrouded", "#9fe3ff", -24)   # issue 1650 Unseen Copy
		for u in alive(side):
			for w in u["weapons"]:
				if w["k"] == "torp":
					w["cdLeft"] = 0
		if treeSkill("preyName") != null and side == "player":
			var e = treeChoice("enemy"); B["treePrey"] = ({"id": e["id"], "r": B["round"]} if e != null else null)
			if e != null: treeFx(_treeFlag() if _treeFlag() != null else e, "preyName", "the prey is entered by name")
		if treeMay("salvoTwoHands") != null and side == "player":
			var pl = []
			for x in alive("player"):
				if not jt(x.get("isSq")): pl.append(x)
			JSM.ssort(pl, func(a, b2):
				var d = (a["hp"] / max(1.0, a["maxHp"])) - (b2["hp"] / max(1.0, b2["maxHp"]))
				if d != 0: return d
				return -1.0 if str(a["id"]) < str(b2["id"]) else 1.0)
			var half = pl.slice(0, max(1, int(ceil(pl.size() / 2.0))))
			for u in half: u["treeHuntNext"] = 1
			if B.get("treePending") == null: B["treePending"] = []
			var ids = []
			for u in half: ids.append(u["id"])
			B["treePending"].append({"k": "salvoTwoHands", "r": B["round"], "pow": cmdPow("hunt", tier), "ids": ids})
			treeFx(_treeFlag() if _treeFlag() != null else (half[0] if half.size() > 0 else null), "salvoTwoHands", "half the salvo is held for next round")
		if treeSkill("twoSalvos") != null and side == "player":
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "twoSalvos", "r": B["round"], "pow": cmdPow("hunt", tier)})
			treeFx(_treeFlag(), "twoSalvos", "the next salvo keeps its bonus")
		if treeSkill("namedPrey") != null and side == "player":
			var e2 = treeChoice("enemy")
			if e2 != null:
				B["treeNamedPrey"] = {"id": e2["id"], "r": B["round"]}
				treeFx(e2, "namedPrey", "the named prey falls")
		if treeSkill("darkKnives") != null and side == "player":
			var powDK = cmdPow("hunt", tier)
			for uDK in caps("player"): uDK["treeHuntRearNext"] = {"r": B["round"] + 1, "n": powDK}   # Sable capstone 1
		if treeSkill("cutFeeds") != null and side == "player":
			for uCF in caps("player"):
				var gCF = treeRearApproach(uCF)
				if gCF != null and treeStepToward(uCF, gCF, 2) > 0:
					treeFx(uCF, "cutFeeds", "the cut feeds the pack")   # Sable capstone 2
					if capM3("cutFeeds"):   # issue 1650 Turn of the Knife
						var nCF = null
						for eCF in alive("enemy"):
							if not jt(eCF.get("isSq")) and (nCF == null or hdist(uCF, eCF) < hdist(uCF, nCF)): nCF = eCF
						var fCF = treeFacingTo(uCF, nCF) if nCF != null else null
						if fCF != null and faceOk(uCF, fCF): uCF["facing"] = fCF
						uCF["m3AimR"] = B["round"]; m3Fx(uCF, "cutFeeds", "the pack turns on the nearest foe, +10 aim")
		if treeSkill("filedTriplicate") != null and side == "player":
			var eFT = treeChoice("enemy"); B["treeFiled"] = ({"id": eFT["id"]} if eFT != null else null)
			if eFT != null: treeFx(treeFlagUnit() if treeFlagUnit() != null else eFT, "filedTriplicate", "target priority locked across the column")   # Vorn T1a
		if treeSkill("oneOrder") != null and side == "player":
			var anyOO = false
			for uOO in caps("player"):
				var bwOO = -1; var btOO = null; var bvOO = -1.0
				for iOO in range(uOO["weapons"].size()):
					var wOO = uOO["weapons"][iOO]
					if wOO["k"] == "flak" or jt(wOO.get("off")): continue
					for tOO in alive("enemy"):
						if jt(tOO.get("isSq")): continue
						if not _can_bonus_shot(uOO, wOO, tOO): continue
						var eOO = expectedVs(uOO, wOO, tOO); var vOO = eOO["hull"] + eOO["shield"] * 0.3
						if vOO > bvOO: bvOO = vOO; bwOO = iOO; btOO = tOO
				var fullOO = btOO != null and capM3("oneOrder") and uOO.get("m3LastTgt") == btOO["id"]   # issue 1650 Bracketed on File: the same target as this ship's last shot
				if fullOO: m3Fx(uOO, "oneOrder", "the second shot lands at full damage")
				if bwOO >= 0 and btOO != null and treeExtraShot(uOO, bwOO, btOO, {"half": not fullOO}): anyOO = true
			if anyOO: treeFx(treeFlagUnit(), "oneOrder", "every gun answers")   # Vorn capstone 2
	if c["id"] == "iron":
		if treeSkill("rechargeLit") != null and side == "player" and not (B.get("treePending") != null and B["treePending"].any(func(p): return p["k"] == "rechargeLit" and p["r"] == B["round"])):
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "rechargeLit", "r": B["round"]})
		for u in alive(side):
			if jt(u.get("shMax")) and _takes_refill(u):
				var gained := _refill_shield(u, u["shMax"])
				if gained > 0: _emit_shield_regen(u, gained, "cmd_iron")
		if side == "player":
			for uIP in caps("player"):
				var ovIP = treeSkill("overflow")
				if ovIP != null and z0(uIP.get("shMax")) > 0 and not jt(uIP.get("treeOverflowUsed")) and float(z0(uIP.get("shp"))) >= float(uIP["shMax"]):
					uIP["treeOverflowUsed"] = 1; uIP["evBuff"] = min(45, z0(uIP.get("evBuff")) + int(ovIP["n"])); treeFx(uIP, "overflow", "the surplus becomes evasion")
				var csIP = treeSkill("columnStraight")
				if csIP != null and treeInColumn(uIP):
					if treeShieldOver(uIP, csIP["n"]) > 0: treeFx(uIP, "columnStraight", "the column adds shield")
				var fsIP = treeSkill("flagshipStandard")
				if fsIP != null and treeInFlagLine(uIP):
					if treeShieldOver(uIP, fsIP["n"]) > 0: treeFx(uIP, "flagshipStandard", "the flagship holds the line")
				if treeSkill("rotation") != null: treeRotSwap(uIP)
		if treeSkill("holdCounted") != null and side == "player":
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "holdCounted", "r": B["round"], "pow": cmdPow("iron", tier)})
		if treeSkill("oathStillness") != null and side == "player":
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "oathStillness", "r": B["round"]})
		if treeSkill("ironTestament") != null and side == "player":
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "ironTestament", "r": B["round"], "pow": cmdPow("iron", tier)})
		if treeMay("platesShadow") != null and side == "player":
			var whoP = treeChoice("ship"); B["treePlate"] = ({"id": whoP["id"], "r": B["round"]} if whoP != null else null)
			if whoP != null: treeFx(whoP, "platesShadow", "the wall stacks on " + str(whoP["name"]))
		if treeSkill("restoredFleet") != null and side == "player":
			for uR in caps("player"):
				if z0(uR.get("treeRepairedRound")) == B["round"]:
					uR["treeWallCarry"] = {"r": B["round"] + 1, "pow": cmdPow("iron", tier)}; treeFx(uR, "restoredFleet", "the restored hull keeps the wall")
					if capM3("restoredFleet"): uR["treeWallCarry"]["r2"] = B["round"] + 2; m3Fx(uR, "restoredFleet", "the wall holds two rounds after it ends")   # issue 1650 Enduring Shade Wall
		if treeSkill("layersShift") != null and side == "player":
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "layersShift", "r": B["round"]})
		if side == "player":
			for uWF in caps("player"): uWF["treeWardFacing"] = uWF["facing"]
		var wsI = treeSkill("weakSide")
		if wsI != null and side == "player":
			var candI = []
			for xI in alive("player"):
				if not jt(xI.get("isSq")) and not jt(xI.get("dead")): candI.append(xI)
			JSM.ssort(candI, func(a, b2):
				var ddS = z0(a.get("shp")) - z0(b2.get("shp"))
				if ddS != 0: return ddS
				return -1.0 if str(a["id"]) < str(b2["id"]) else 1.0)
			if candI.size() > 0:
				B["treeWeakShip"] = {"id": candI[0]["id"], "r": B["round"]}; treeFx(candI[0], "weakSide", "the weak side takes the light")   # Brin T1a
		var pfI = treeSkill("prismsFace")
		if pfI != null and side == "player":
			for uPF in caps("player"):
				if jt(uPF.get("dead")): continue
				var nearPF = null; var ndPF = 1e9
				for fPF in alive("enemy"):
					if jt(fPF.get("isSq")) or jt(fPF.get("dead")): continue
					var dPF = hdist(uPF, fPF)
					if dPF < ndPF: ndPF = dPF; nearPF = fPF
				if nearPF == null: continue
				var wantPF = treeFacingTo(uPF, nearPF)
				if wantPF != null and int(uPF["facing"]) == int(wantPF) and treeShieldOver(uPF, pfI["n"]) > 0: treeFx(uPF, "prismsFace", "the prisms face the fire")   # Brin T1b
		var flI = treeSkill("facetLit")
		if flI != null and side == "player":
			for uFL in caps("player"):
				if not (z0(uFL.get("shMax")) > 0): continue
				var roomFL = max(0, JSM.jsround(uFL["maxHp"] * float(TB.FX_CAPS.get("treeTempHp"))) - z0(uFL.get("tempHp")))
				var addFL = max(0, min(JSM.jsround(uFL["shMax"] * float(flI["n"])), roomFL))
				if addFL > 0: uFL["tempHp"] = z0(uFL.get("tempHp")) + addFL; treeFx(uFL, "facetLit", "the facets are lit")   # Brin capstone 2
		var shI = treeMay("screensShift")
		if shI != null and side == "player":
			var upI = treeChoice("ship")
			var downI = null; var bdr = -1.0   # the healthiest other ship gives up the 20 points
			for xI2 in alive("player"):
				if jt(xI2.get("isSq")) or jt(xI2.get("dead")) or (upI != null and xI2["id"] == upI["id"]): continue
				var rrI = float(xI2["hp"]) / max(1.0, float(xI2["maxHp"]))
				if downI == null or rrI > bdr or (rrI == bdr and str(xI2["id"]) < str(downI["id"])): bdr = rrI; downI = xI2
			if upI != null: B["treeShiftUp"] = {"id": upI["id"], "r": B["round"]}; treeFx(upI, "screensShift", "the screens shift")
			if downI != null: B["treeShiftDown"] = {"id": downI["id"], "r": B["round"]}   # Thale T1b
		var weI = treeSkill("wallEarly")
		if weI != null and side == "player":
			var earlyI = true
			for xI3 in alive("player"):
				if jt(xI3.get("isSq")): continue
				if z0(xI3.get("hexMoved")) != 0 or jt(xI3.get("treeRoundFired")): earlyI = false; break
			if earlyI: B["treeWallEarly"] = B["round"]; treeFx(treeFlagUnit(), "wallEarly", "the wall is declared early")   # Thale T2a
		var wmI = treeSkill("wallMoves")
		if wmI != null and side == "player":
			for uWM in caps("player"):
				if jt(uWM.get("dead")): continue
				_grantSlip(uWM, treeAddVal(uWM, "speed", wmI["n"]))
				if capM3("wallMoves"): uWM["treeFreeTurn"] = 1; m3Fx(uWM, "wallMoves", "ships under the wall turn free")   # issue 1650 Pivot in the Iron Line
			treeFx(treeFlagUnit(), "wallMoves", "the wall moves")   # Thale capstone 2
		if side == "player" and riderOn("thale"):   # issue 1651 Thale rider: the wall repairs 5% hull on every ship
			for uTh in caps("player"):
				if jt(uTh.get("pyre")) or uTh["hp"] >= uTh["maxHp"]: continue
				var hTh = min(uTh["maxHp"] - uTh["hp"], JSM.jsround(uTh["maxHp"] * riderN("thale")))
				if hTh > 0: uTh["hp"] = uTh["hp"] + hTh; flt(uTh, "+" + ns(hTh) + " hull", "#8ff0a0", -20); riderCount()
		if side == "player" and riderOn("maren"):   # issue 1651 Maren rider: the ships beside the flagship
			for uMa in caps("player"):
				if not jt(uMa.get("pflag")) and treeFlagUnit() != null and jt(treeFlagUnit().get("pflag")) and hdist(uMa, treeFlagUnit()) == 1: riderFx(uMa, "Covered")
		if side == "player" and riderOn("mirelle"):   # issue 1651 Mirelle rider: +15% shields over the top for the round (the regen cap trims it next round)
			for uMi in caps("player"):
				if treeShieldOver(uMi, riderN("mirelle")) > 0: riderFx(uMi, "Ward +15%")
	if c["id"] == "restore":
		var rp = cmdPow("restore", tier); var p = side == "player"
		var triage = treeSkill("copiesTriage") if p else null
		var iterFire = treeSkill("iterationFire") if p else null
		var growth = treeSkill("growthWound") if p else null
		var arch = treeSkill("archiveFirst") if p else null
		var tideE = treeSkill("tideEarly") if p else null
		if p and arch != null:
			var acted = true
			for xA in alive("player"):
				if jt(xA.get("isSq")): continue
				if z0(xA.get("hexMoved")) != 0 or jt(xA.get("treeRoundFired")): acted = false; break
			if acted: rp += float(arch["n"]); treeFx(treeFlagUnit(), "archiveFirst", "the archive answers first")   # Nadir T2b
		if p and tideE != null:
			var unhurt = true
			for xT in alive("player"):
				if jt(xT.get("isSq")): continue
				var hs = float(xT["hp"]) if xT.get("treeHpStart") == null else float(xT["treeHpStart"])
				if float(xT["hp"]) < hs: unhurt = false; break
			if unhurt: rp += float(tideE["n"]); treeFx(treeFlagUnit(), "tideEarly", "the surge comes early")   # Mending T2a
		var ninth = treeSkill("restoreNinth") if p else null
		var beyond = treeSkill("restoredBeyond") if p else null
		var contribute = treeSkill("copiesContribute") if p else null
		var tenth = treeSkill("tenthFrame") if p else null
		var earlier = treeSkill("earlierCopy") if p else null
		var gh = treeChoice("ship") if (p and treeMay("growHurts") != null) else null
		var sk = treeSkill("skinThick") if p else null
		var fk = treeSkill("fleshKnit") if p else null
		var te = treeSkill("tideEnd") if p else null
		var tb = treeSkill("tornBack") if p else null
		var weld = treeChoice("ship") if (p and treeMay("weldMatters") != null) else null
		var pgun = treeSkill("patchGuns") if p else null
		var front = treeChoice("other") if (p and treeMay("scrapFront") != null) else null
		var wfight = treeSkill("weldedFight") if p else null
		var bolted = treeSkill("doubleBolted") if p else null
		var bites = treeSkill("packBites") if p else null
		var whole = treeSkill("weldedWhole") if p else null
		var frontFlag = treeFlagUnit() if front != null else null
		var frontShare = JSM.jsround(frontFlag["maxHp"] * rp * 2.0) if (front != null and frontFlag != null and not is_same(front, frontFlag)) else 0
		var flesh = []
		var gwList = []
		var flag = treeFlagUnit() if contribute != null else null
		var chosen = treeChoice("ship") if (ninth != null or tenth != null or earlier != null or contribute != null) else null
		var helped = chosen if contribute != null else null   # issue 4567: the flagship keeps its own repair and sends half as much again to one other ship
		if helped != null and flag != null and is_same(helped, flag):
			var rest = alive("player").filter(func(x): return not jt(x.get("isSq")) and not is_same(x, flag))
			JSM.ssort(rest, func(a, b):
				var d = (a["hp"] / max(1.0, a["maxHp"])) - (b["hp"] / max(1.0, b["maxHp"]))
				if d != 0: return d
				return -1.0 if str(a["id"]) < str(b["id"]) else 1.0)
			helped = rest[0] if rest.size() > 0 else null
		var flagShare = JSM.jsround(flag["maxHp"] * rp * float(contribute["n"])) if (helped != null and flag != null) else 0.0
		var chosenBroken = null
		if tenth != null and chosen != null and jt(chosen.get("sec")):
			for k in _sorted_keys(chosen["sec"]):
				if jt(chosen["sec"][k].get("broken")): chosenBroken = k; break
		var firedNinth = false; var firedTenth = false; var firedEarlier = false
		var mendBest = 0.0; var mendShip = null   # issue 1651 Mending rider
		var patched = null   # the weld ship, once the Vesh rider has patched it
		for u in caps(side):
			if jt(u.get("burning")) or jt(u.get("pyre")):
				logm(String(u["name"]) + (" is burning and cannot repair itself." if jt(u.get("burning")) else " is marked by Pyre and cannot repair itself."), "e")
				continue
			var amt = rp
			if p and tenth != null and is_same(u, chosen): amt = rp * 3.0
			if p and ninth != null and is_same(u, chosen): amt += rp   # issue 4567: the archived ship gains a second repair and no other ship pays for it
			var heal = JSM.jsround(u["maxHp"] * amt)
			if helped != null and is_same(u, helped): heal += flagShare
			if front != null and frontFlag != null and is_same(u, frontFlag): heal = 0
			if front != null and is_same(u, front) and (frontFlag == null or not is_same(u, frontFlag)): heal += frontShare
			var mmR = treeRoleMul(u) if p else 1.0
			if mmR != 1.0: heal = treeMend(u, heal); amt *= mmR   # Chorus shared B1a: the mend role
			var hp0 = u["hp"]
			var secFullBefore = {}
			if jt(u.get("sec")):
				for kFB in u["sec"].keys():
					var sFB = u["sec"][kFB]
					if not jt(sFB.get("broken")) and float(sFB["hp"]) >= float(sFB["max"]): secFullBefore[kFB] = 1
			var over = u["hp"] + heal - u["maxHp"]
			u["hp"] = min(u["maxHp"], u["hp"] + heal)
			if sk != null and over > 0:   # Mending T1b (issue 4567): the ship heals first, and only what would be wasted grows as extra hull
				var cap = z0(TB.FX_CAPS.get("treeTempHp")) if jt(TB.FX_CAPS.get("treeTempHp")) else 0.2
				var add = max(0, min(over, min(JSM.jsround(u["maxHp"] * float(sk["n"])), JSM.jsround(u["maxHp"] * cap) - z0(u.get("tempHp")))))
				if add > 0: u["tempHp"] = z0(u.get("tempHp")) + add; treeFx(u, "skinThick", "the regrowth is grown thick"); flt(u, "+" + ns(add) + " grown hull", "#8ff0a0", -44)
			var secFixed = []
			if jt(u.get("sec")) and not (front != null and frontFlag != null and is_same(u, frontFlag)):
				var torn = {}
				if tb != null:
					for k in u["sec"].keys():
						var sT = u["sec"][k]
						if jt(sT.get("broken")):
							repairSection(u, k, 1.0); sT["treeLock"] = 1; torn[k] = 1; treeFx(u, "tornBack", "the torn section grows back")
							if capM3("tornBack"): u["m3Regrow"] = 1   # issue 1650 Scar Tissue Knits
				if whole != null:
					for k in u["sec"].keys():
						var sW = u["sec"][k]
						if jt(sW.get("broken")):
							repairSection(u, k, 1.0); torn[k] = 1; treeFx(u, "weldedWhole", "the hull is welded whole")   # Vesh capstone 1
							if capM3("weldedWhole"):
								if not (u.get("m3SecArmor") is Dictionary): u["m3SecArmor"] = {}
								u["m3SecArmor"][k] = 0.2; m3Fx(u, "weldedWhole", "the restored section is riveted twice")   # issue 1650 Double-Riveted Seam
							break
				if weld != null and is_same(u, weld):
					var by_rider = null
					if riderOn("vesh"): by_rider = _rider_patch(u); patched = u   # issue 4567: the rider's patch goes on first, so the weld never spends itself on the section the rider mends anyway
					secFixed = _mend_worst_first(u, amt)
					if by_rider != null: secFixed.append(by_rider)
					treeFx(u, "weldMatters", "the weld goes where it matters")   # Vesh T1a
				elif gh != null and is_same(u, gh):
					secFixed = _mend_worst_first(u, amt); treeFx(u, "growHurts", "the regrowth goes where it hurts")   # Mending T1a
				else:
					var fixed = 0
					for k in u["sec"].keys():
						if torn.has(k): continue
						var sN = u["sec"][k]; var h0 = sN["hp"]; repairSection(u, k, amt)
						if sN["hp"] > h0: fixed += 1; secFixed.append(k)
					if fixed != 0: flt(u, (ns(fixed) + " sections restored") if fixed > 1 else "Section restored", "#8ff0a0", -34)
			if p and earlier != null and is_same(u, chosen):
				if jt(u.get("sec")):
					for k in u["sec"].keys(): repairSection(u, k, rp)
				u["hp"] = min(u["maxHp"], u["hp"] + JSM.jsround(u["maxHp"] * rp))
				if not firedEarlier:
					firedEarlier = true; treeFx(u, "earlierCopy", "the earlier copy returns")
					if capM3("earlierCopy"): u["abCd"] = 0; u["m3GuardR"] = B["round"]; m3Fx(u, "earlierCopy", "ability ready, 25% less hull damage this round")   # issue 1650 Hardened Restoration
			if tenth != null and is_same(u, chosen) and chosenBroken != null and jt(u.get("sec")) and u["sec"].get(chosenBroken) != null:
				repairSection(u, chosenBroken, 1.0)
			if u["hp"] > hp0: _emit_heal(u, float(u["hp"]) - float(hp0), "restore")
			if u["hp"] > hp0 or secFixed.size() > 0: treeMarkRepair(u)
			if p and riderOn("nekhet") and (u["hp"] > hp0 or secFixed.size() > 0): u["riderArmR"] = B["round"]; riderFx(u, "+5% armor")   # issue 1651 Nekhet rider
			if p and riderOn("mending") and float(u["hp"] - hp0) > mendBest: mendBest = float(u["hp"] - hp0); mendShip = u
			if p and triage != null and jt(u.get("sec")):
				var toFull = false
				for kTF in u["sec"].keys():
					var sTF = u["sec"][kTF]
					if not jt(sTF.get("broken")) and float(sTF["hp"]) >= float(sTF["max"]) and not jt(secFullBefore.get(kTF)): toFull = true; break
				if toFull and (z0(u["st"].get("fire")) > 0 or z0(u["st"].get("acid")) > 0):
					u["st"]["fire"] = 0; u["st"]["acid"] = 0; treeFx(u, "copiesTriage", "the copies triage the damage")   # Nadir T1b
			if p and iterFire != null and (u["hp"] > hp0 or secFixed.size() > 0):
				u["treeIterFire"] = treeAddVal(u, "dmgPct", iterFire["n"]); treeFx(u, "iterationFire", "the rebuild does not wait")   # Nadir T2a
			if p and growth != null and secFixed.size() > 0:
				if gh != null and is_same(u, gh): gwList.append({"id": u["id"], "pour": amt})   # issue 4567: the poured regrowth is poured again, so a section it already filled wastes nothing
				else:
					for kGW in secFixed: gwList.append({"id": u["id"], "sec": kGW, "amt": amt})   # Mending T2b
			var shown = heal if p else u["hp"] - hp0   # issue 4651: their ships show the hull they really gained
			if shown > 0: flt(u, "+" + ns(shown) + " hull", "#8ff0a0", -20)
			if not p and u["hp"] > hp0: logShow(String(u["name"]) + " (" + String(c["n"]) + ": +" + ns(u["hp"] - hp0) + " hull).", "e")
			if not p and jt(u.get("boss")): _pkg3aBossOverhull(u, c, float(heal) - float(u["hp"] - hp0))   # issue 4049 Package 3A
			if p and beyond != null and secFixed.size() > 0:
				if u.get("treeRebuilt") == null: u["treeRebuilt"] = {}
				for k in secFixed:
					if jt(u["treeRebuilt"].get(k)): continue
					u["treeRebuilt"][k] = 1; var sE = u["sec"][k]; var addB = JSM.jsround(sE["max"] * float(beyond["n"]))
					sE["max"] += addB; _mend_section(u, k, sE["hp"] + addB); treeFx(u, "restoredBeyond", "the section is rebuilt stronger")
			if p and ninth != null and is_same(u, chosen) and not firedNinth: firedNinth = true; treeFx(u, "restoreNinth", "the ninth frame is restored")
			if p and tenth != null and is_same(u, chosen) and not firedTenth:
				firedTenth = true; treeFx(u, "tenthFrame", "the tenth frame is restored")
				if capM3("tenthFrame"): u["m3EvR"] = B["round"] + 1; m3Fx(u, "tenthFrame", "+10 evasion next round")   # issue 1650 Archived Evasion
			if helped != null and is_same(u, helped): treeFx(u, "copiesContribute", "the flagship shares its repair")
			if p and pgun != null:
				var gunSec = false
				for kG in secFixed:
					if kG == "prow" or kG == "mid": gunSec = true; break
				if gunSec: u["treeAimGuns"] = treeAddVal(u, "aim", pgun["n"]); treeFx(u, "patchGuns", "the patched guns find the mark")   # Vesh T1b
			if p and bolted != null and secFixed.size() > 0:
				if u.get("treeBolted") == null: u["treeBolted"] = {}
				for kB in secFixed:
					if jt(u["treeBolted"].get(kB)): continue
					u["treeBolted"][kB] = 1; var sB = u["sec"][kB]; var addBl = JSM.jsround(sB["max"] * float(bolted["n"]))
					sB["max"] += addBl; _mend_section(u, kB, sB["hp"] + addBl); treeFx(u, "doubleBolted", "the plate is double-bolted")   # Vesh T3a
			if p and bites != null and hp0 < u["maxHp"] * 0.5 and u["hp"] >= u["maxHp"] * 0.5:
				u["treeDmgCarry"] = {"r": B["round"] + 1, "n": bites["n"]}; treeFx(u, "packBites", "the pack bites on")   # Vesh T3b
			if p and front != null and is_same(u, front) and (frontFlag == null or not is_same(u, frontFlag)): treeFx(u, "scrapFront", "the scrap goes to the front")   # Vesh T2a
			if p and wfight != null and (u["hp"] > hp0 or secFixed.size() > 0):
				var bwW = -1; var btW = null; var bvW2 = -1.0
				for iW in range(u["weapons"].size()):
					var wW = u["weapons"][iW]
					if wW["k"] == "flak" or jt(wW.get("off")): continue
					for tW in alive(foe):
						if not _can_bonus_shot(u, wW, tW): continue
						var eW = expectedVs(u, wW, tW); var vW = eW["hull"] + eW["shield"] * 0.3
						if vW > bvW2: bvW2 = vW; bwW = iW; btW = tW
				if bwW >= 0 and btW != null and treeExtraShot(u, bwW, btW, {"half": true}): treeFx(u, "weldedFight", "the weld fires while it is hot")   # Vesh T2b
			if p and fk != null and u["hp"] > u["maxHp"] * 0.75: flesh.append(u["id"])
		if p and mendShip != null and not jt(mendShip.get("dead")): mendShip["riderDmgR"] = B["round"]; riderFx(mendShip, "+10% damage")   # issue 1651 Mending rider
		if p and riderOn("vesh"):   # issue 1651 Vesh rider: each ship's worst section, broken or not, is patched in full
			for uV in caps("player"):
				if not is_same(uV, patched): _rider_patch(uV)
		if p and fk != null and flesh.size() > 0:
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "fleshKnit", "r": B["round"], "ids": flesh})
			treeFx(_treeFlag(), "fleshKnit", "fresh regrowth surges")   # Mending T3a
		if p and te != null:
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "tideEnd", "r": B["round"], "pow": rp})
			treeFx(_treeFlag(), "tideEnd", "the surge will come again")   # Mending capstone 1
		if p and growth != null and gwList.size() > 0:
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "growthWound", "r": B["round"], "list": gwList})
			treeFx(treeFlagUnit(), "growthWound", "regrowth continues next round")   # Mending T2b
	if c["id"] == "surge":
		for u in caps(side):
			addMp(u, cmdPow("surge", tier), side == "player" and jt(B.get("spareUsed")) and jt(u.get("postFire"))); u["turnsLeft"] = z0(u.get("turnsLeft")) + (2 if tier >= 2 else 1)
		if side == "player":
			if riderOn("razormaw"):   # issue 1651 Razormaw rider: +1 movement next to a wounded enemy
				for uRz in caps("player"):
					for eRz in alive("enemy"):
						if not jt(eRz.get("isSq")) and eRz["hp"] < eRz["maxHp"] and hdist(uRz, eRz) == 1:
							uRz["mp"] = z0(uRz.get("mp")) + int(riderN("razormaw")); riderFx(uRz, "+1 move"); break
			if riderOn("thorne"):   # issue 1651 Thorne rider: turns in place cost nothing this round
				for uTn in caps("player"): uTn["riderFace"] = B["round"]
				flt(treeFlagUnit(), "Free turns", "#e8c66a", -52)
			if treeSkill("razorPrey") != null:
				var e = treeChoice("enemy")
				B["treeRazorPrey"] = ({"id": e["id"], "r": B["round"]} if e != null else null)
				if e != null: treeFx(_treeFlag() if _treeFlag() != null else e, "razorPrey", "the prey is named")   # Razormaw T2a
			if treeSkill("preyEveryMouth") != null:
				var e2 = treeChoice("enemy")
				B["treeRazorPrey"] = ({"id": e2["id"], "r": B["round"]} if e2 != null else null)
				for u in alive("player"):
					if not jt(u.get("isSq")): u["turnsLeft"] = z0(u.get("turnsLeft")) + 1
				treeFx(_treeFlag() if _treeFlag() != null else null, "preyEveryMouth", "every mouth turns to the prey")   # Razormaw capstone 2
			if treeSkill("burnCarry") != null:
				if B.get("treePending") == null: B["treePending"] = []
				B["treePending"].append({"k": "burnCarry", "r": B["round"], "pow": cmdPow("surge", tier), "turns": (2 if tier >= 2 else 1)})
				treeFx(treeFlagUnit(), "burnCarry", "the burn will carry")   # Grax capstone 1
			if treeSkill("warlordRun") != null:
				var pgWR = treeFlagUnit()
				if pgWR != null: pgWR["treeWarlord"] = 1; treeFx(pgWR, "warlordRun", "the First Claw runs again")   # Grax capstone 2
	if c["id"] == "scramble":
		if side == "player" and treeSkill("oathWings") != null:
			for t in caps("player"):
				if t["shp"] >= t["shMax"] or z0(t["st"].get("shieldOff")) >= 99 or not oathEscorted(t): continue
				t["shp"] = min(t["shMax"], t["shp"] + JSM.jsround(t["shMax"] * 0.25))
				syncShields(t)
		var ct = treeChoice("carrier") if treeSkill("castTwice") != null else null
		var aloft = treeSkill("lensAloft")
		var nine = treeSkill("nineThroats") if side == "player" else null
		var nineT = treeChoice("enemy") if nine != null else null
		if nine != null and nineT != null: B["tr"]["swarmHunger"] = {"r": B["round"], "id": nineT["id"]}; treeFx(nineT, "nineThroats", "nine throats choose one hunger")   # Matriarch capstone 1
		if nine != null and nineT != null and capM3("nineThroats"):   # issue 1650 Pinned in the Swarm: its next turn has no move and no ram
			nineT["m3Pin"] = B["round"] + 1 if jt(nineT.get("activated")) else B["round"]
			if nineT["m3Pin"] == B["round"]: nineT["mp"] = 0
			m3Fx(nineT, "nineThroats", "no move and no ram on its next turn"); flt(nineT, "Pinned", "#c8e04a", -24)
		var fw = treeChoice("carrier") if (side == "player" and treeSkill("firstWave") != null) else null
		var esc = treeChoice("friend") if (side == "player" and treeSkill("escortName") != null) else null
		var gen = treeSkill("generation") if side == "player" else null
		var resv = treeMay("wingReserve") if side == "player" else null
		var resvDone = false; var escDone = false
		var brood = treeChoice("brood") if (side == "player" and treeSkill("chooseBrood") != null) else null
		var spore = treeSkill("sporeTide") if side == "player" else null
		var every = treeSkill("everyThroat") if side == "player" else null; var spawned = treeSkill("spawnedStrike") if side == "player" else null
		var patched = treeSkill("patchedWing") if side == "player" else null
		var patchedPick = treeChoice("carrier") if patched != null else null
		var hulk = treeSkill("hulkMore") if side == "player" else null
		var hulkPick = treeChoice("largest") if hulk != null else null
		var wreck = treeSkill("wreckLine") if side == "player" else null
		var yard = treeSkill("wholeYard") if side == "player" else null
		var priv = treeSkill("privateWing") if side == "player" else null
		var privPick = treeChoice("carrier") if priv != null else null
		var scrap = treeSkill("swarmScrap") if side == "player" else null
		var cru = treeChoice("largest") if (side == "player" and treeSkill("cruisersCarriers") != null) else null
		var launchOrd = treeSkill("launchOrder") if side == "player" else null
		var secondW = treeMay("secondWave") if side == "player" else null
		var fullG = treeSkill("fullGroup") if side == "player" else null
		var escortScr = treeSkill("escorts") if side == "player" else null
		var oneTgt = treeSkill("oneTarget") if side == "player" else null
		var stand = treeSkill("standingGroup") if side == "player" else null
		var filedT = treeChoice("enemy") if (fullG != null or oneTgt != null) else null
		var ships = []
		for uS in alive(side):
			if uS.get("ab") == "launch": ships.append(uS)
		var allLaunch = false
		if fullG != null and ships.size() > 0:
			allLaunch = true
			for uS in ships:
				if treeLaunchHexes(uS, 2).size() == 0: allLaunch = false; break
		var heldShips = []; var patrolMarked = {}; var launchFirst = false
		if escortScr != null: B["tr"]["escortScreen"] = B["round"]; treeFx(treeFlagUnit(), "escorts", "the wings form a screen")
		if treeSkill("flakSkip") != null and side == "player":
			var en = treeChoice("enemy"); B["treeFlakSkip"] = en["id"] if en != null else null
			if en != null:
				for w in en["weapons"]:
					if w["k"] == "flak": treeFx(en, "flakSkip", "point defense fails to lock onto wings"); break
		var preSq = {}   # issue 1651 Ashgrove rider: the wings this Command launches
		for xP in alive(side):
			if jt(xP.get("isSq")): preSq[xP["id"]] = 1
		var cars = []
		for u in alive(side):
			if u.get("ab") == "launch": cars.append(u)
		for u in cars:
			var count = 2 if tier >= 2 else 1
			if brood != null and u["id"] == brood["id"]: count += 1; treeFx(u, "chooseBrood", "the chosen carrier swells")
			if aloft != null and side == "player" and z0(u.get("hexMoved")) == 0: count += 1; treeFx(u, "lensAloft", "one more wing aloft")
			if gen != null and z0(u.get("hexMoved")) == 0: count += 1; treeFx(u, "generation", "one more generation aloft")
			if yard != null and (squadronsOf(u).size() + count) >= z0(u.get("hangar")): count += 1; treeFx(u, "wholeYard", "the whole yard flies")   # Mott T3a
			if allLaunch: count += 1; treeFx(u, "fullGroup", "the full group assembles")   # Reyes T3a
			if secondW != null: heldShips.append({"id": u["id"], "count": count}); treeFx(u, "secondWave", "the extra wings are held for next round"); continue
			var k = 0
			while k < count:
				var hs = treeLaunchHexes(u, float(spore["n"])) if spore != null else (treeLaunchHexes(u, 2) if allLaunch else launchHexes(u))
				if hs.size() == 0: break
				var fs = alive(foe)
				JSM.ssort(hs, func(a, b2): return _mind(a, fs) - _mind(b2, fs))
				if resv != null and not resvDone and k == count - 1:
					if B.get("treePending") == null: B["treePending"] = []
					B["treePending"].append({"k": "wingReserve", "r": B["round"], "carrier": u["id"], "pow": cmdPow("scramble", tier)})
					resvDone = true; treeFx(u, "wingReserve", "one wing waits in reserve"); k += 1; continue
				var sq = makeWing(u, hs[0], wingKind(u)); sq["extra"] = 1
				if nine != null and nineT != null: sq["wingOrder"] = {"kind": "strike", "id": nineT["id"]}   # Matriarch capstone 1: every extra swarm hunts the one hunger
				if (fullG != null or oneTgt != null) and filedT != null: sq["wingOrder"] = {"kind": "strike", "id": filedT["id"]}; treeFx(sq, "fullGroup" if fullG != null else "oneTarget", "the wings file on " + str(filedT["name"]))
				if oneTgt != null and filedT != null: B["tr"]["wingFiled"] = {"r": B["round"], "id": filedT["id"]}
				if oneTgt != null and filedT != null and capM3("oneTarget") and filedT.get("m3PdOff") != B["round"]: filedT["m3PdOff"] = B["round"]; m3Fx(filedT, "oneTarget", "its point defense is shut down this round")   # issue 1650 Suppressed Escort Fire
				if stand != null and not patrolMarked.has(u["id"]): sq["treePatrol"] = 1; patrolMarked[u["id"]] = 1; treeFx(sq, "standingGroup", "the wing stays on patrol")
				if launchOrd != null and not launchFirst: launchFirst = true; sq["treeBonus"] = z0(sq.get("treeBonus")) + float(launchOrd["n"]); treeFx(sq, "launchOrder", "the first wing strikes first")
				if spore != null: treeFx(u, "sporeTide", "the spores ride the drift")   # Matriarch T1b
				if every != null and z0(u.get("hexMoved")) == 0: sq["treeBonus"] = every["n"]; treeFx(u, "everyThroat", "the throat opens wide")   # Matriarch T3a
				if fw != null and u["id"] == fw["id"]: sq["treeBonus"] = treeSkill("firstWave")["n"]; treeFx(u, "firstWave", "the first wave owes the second")
				if spawned != null and z0(u.get("hexMoved")) > 0: sq["treeBonus"] = z0(sq.get("treeBonus")) + float(spawned["n"]); treeFx(u, "spawnedStrike", "spawned before the strike")   # Matriarch T2b
				if wreck != null and z0(u.get("hexMoved")) == 0: sq["treeBonus"] = z0(sq.get("treeBonus")) + float(wreck["n"]); treeFx(u, "wreckLine", "the wings come off the wreck line")   # Mott T2b
				if patchedPick != null and u["id"] == patchedPick["id"]: sq["treeBonus"] = z0(sq.get("treeBonus")) + treeAddVal(sq, "sqPct", patched["n"]); sq["treeRemove"] = 1; treeFx(u, "patchedWing", "the patched wing flies")   # Mott T1a
				if privPick != null and u["id"] == privPick["id"]: sq["treePrivate"] = 1; treeFx(u, "privateWing", "the private wing flies")   # Mott capstone 2
				if esc != null and not escDone:
					sq["escort"] = esc["id"]; sq["wingOrder"] = {"kind": "guard", "id": esc["id"]}; escDone = true; treeFx(sq, "escortName", "the escort is sworn to " + str(esc["name"]))
				if ct != null and u["id"] == ct["id"]:
					sq["treeTwice"] = 1; var e = treeChoice("enemy")
					if e != null: sq["treeTgt"] = e["id"]
				k += 1
		if hulkPick != null and side == "player":
			var hsH = launchHexes(hulkPick)
			if hsH.size() > 0:
				var fsH = alive(foe); JSM.ssort(hsH, func(a, b2): return _mind(a, fsH) - _mind(b2, fsH))
				var sqH = makeWing(hulkPick, hsH[0], wingKind(hulkPick)); sqH["extra"] = 1; treeFx(hulkPick, "hulkMore", "a wing comes off the spare racks")   # Mott T1b
		if cru != null and side == "player":
			var hsC = launchHexes(cru)
			if hsC.size() > 0:
				var fsC = alive(foe); JSM.ssort(hsC, func(a, b2): return _mind(a, fsC) - _mind(b2, fsC))
				var sqC = makeWing(cru, hsC[0], wingKind(cru)); sqC["extra"] = 1
				if (fullG != null or oneTgt != null) and filedT != null: sqC["wingOrder"] = {"kind": "strike", "id": filedT["id"]}
				if stand != null: sqC["treePatrol"] = 1; patrolMarked[cru["id"]] = 1
				if launchOrd != null and not launchFirst: launchFirst = true; sqC["treeBonus"] = z0(sqC.get("treeBonus")) + float(launchOrd["n"])
				treeFx(cru, "cruisersCarriers", "a hull without a hangar launches a wing")   # Reyes T1a
		if secondW != null and side == "player" and heldShips.size() > 0:
			if B.get("treePending") == null: B["treePending"] = []
			B["treePending"].append({"k": "secondWave", "r": B["round"], "ships": heldShips}); treeFx(treeFlagUnit(), "secondWave", "the extra wings are held for next round")
		for sq in alive(side):
			if not jt(sq.get("isSq")): continue
			sq["activated"] = false; sq["mp"] = sq["speed"]
			for w in sq["weapons"]:
				w["fired"] = false; w["cdLeft"] = 0
			if side == "player" and not preSq.has(sq["id"]) and riderOn("ashgrove"): sq["mp"] = sq["mp"] + int(riderN("ashgrove")); riderFx(sq, "+1 move")   # issue 1651
		if side == "player": B["tr"]["strikeAgain"] = B["round"]
		swarmPhase(side)
		if side == "player": B["tr"]["strikeAgain"] = 0
		if side == "player":
			for sqR in alive("player").filter(func(x): return jt(x.get("isSq")) and jt(x.get("treeRemove"))):
				if jt(sqR.get("treePrivate")):   # issue 4567: Mott's own wing stays, but the patch was good for this one strike
					sqR.erase("treeRemove"); sqR["treeBonus"] = z0(sqR.get("treeBonus")) - (treeAddVal(sqR, "sqPct", patched["n"]) if patched != null else 0.0)
					if absf(sqR["treeBonus"]) < 1e-9: sqR.erase("treeBonus")
					continue
				sqR["dead"] = true; sqR["hp"] = 0; treeFx(sqR, "patchedWing", "the patched wing comes apart")   # Mott T1a: removed after its strike
		if side == "player" and treeSkill("forgeAhead") != null:
			var listFo = []; var seenFo = {}
			for sqF in alive("player"):
				if not (jt(sqF.get("isSq")) and jt(sqF.get("extra")) and sqF.get("treeLastTgt") != null): continue
				if seenFo.has(sqF.get("parent")): continue
				seenFo[sqF.get("parent")] = 1
				var tgtFo = null
				for xFo in B["units"]:
					if xFo["id"] == sqF.get("treeLastTgt") and not jt(xFo.get("dead")): tgtFo = xFo; break
				if tgtFo != null: listFo.append({"carrier": sqF.get("parent"), "tid": sqF.get("treeLastTgt")})
			if listFo.size() > 0:
				if B.get("treePending") == null: B["treePending"] = []
				B["treePending"].append({"k": "forgeAhead", "r": B["round"], "list": listFo}); treeFx(treeFlagUnit(), "forgeAhead", "the forge will cast ahead")   # Tamsa capstone 2
		if scrap != null and side == "player":
			var idsSc = []
			for uSc in alive(side):
				if uSc.get("ab") == "launch" and not jt(uSc.get("isSq")): idsSc.append(uSc["id"])
			if idsSc.size() > 0:
				if B.get("treePending") == null: B["treePending"] = []
				B["treePending"].append({"k": "swarmScrap", "r": B["round"], "ids": idsSc})
				treeFx(treeFlagUnit(), "swarmScrap", "the swarm launches again after the last activation")   # Mott capstone 1: the second launch waits for the end of the player turn
		if ct != null and side == "player":
			for sq in alive(side):
				if not jt(sq.get("isSq")) or not jt(sq.get("treeTwice")): continue
				var tt = null
				for x in B["units"]:
					if x["id"] == sq.get("treeTgt"): tt = x; break
				if tt == null or jt(tt.get("dead")) or z0(tt.get("hexMoved")) != 0: continue
				var fired2 = false
				for w in sq["weapons"]: w["fired"] = false
				for i in range(sq["weapons"].size()):
					if jt(tt.get("dead")) or jt(B.get("over")): break
					if canFire(sq, sq["weapons"][i], tt):
						fireWeapon(sq, i, tt, {"half": true}); fired2 = true
				if fired2: treeFx(sq, "castTwice", "the recorded strike repeats at half damage")
	if is_same(B, bStart): checkEnd()
	return true
func _mind(h, fs: Array, cap = null) -> float: # Math.min(...fs.map(f=>hdist(h,f))), or Math.min(cap, ...)
	var m = INF if cap == null else float(cap)
	for f in fs: m = min(m, hdist(h, f))
	return m
func inThisBattle(u) -> bool: return B != null and u != null and JSM.has_same(B["units"], u)
func wingUnit(u, kind, preview := false) -> Dictionary:
	var fx = sumFx(fleetFxList()) if u["side"] == "player" else {}
	var sq = makeUnit(u["side"], kind, {"preview": preview, "parent": u["id"], "fac": u["fac"], "sqPct": z0(u["fx"].get("sqPct")), "sqHp": z0(fx.get("sqHp")), "scale": (1.0 + 0.1 * (B["sector"] - 1)) if u["side"] == "enemy" else 1})
	var pk = wingPerks(u)
	if pk.has("aces"): sq["aim"] = sq["aim"] + 10
	if pk.has("jinkers"): sq["ev"] = sq["ev"] + 8
	if pk.has("armored"):
		sq["maxHp"] = JSM.jsround(sq["maxHp"] * 1.25); sq["hp"] = sq["maxHp"]
	sq["fac"] = u["fac"]; sq["facing"] = u["facing"]
	return sq
func makeWing(u, h, kind) -> Dictionary:
	var sq = wingUnit(u, kind)
	sq["q"] = h.q; sq["r"] = h.r
	var tn = String(u["t"]["n"]).split(" "); sq["name"] = String(HULLS[kind]["n"]) + " (" + (String(u["name"]) if u["side"] == "player" else tn[tn.size() - 1]) + ")"
	B["units"].append(sq)
	emit({"t": "wing", "unit": sq["id"], "parent": u["id"], "kind": kind, "q": int(h.q), "r": int(h.r)})
	return sq
func wingSpare(u) -> Variant:
	return 99 if jt(g(u.get("fx"), "endless")) else z0(u.get("hangar")) + (1 if wingPerks(u).has("reserve") else 0) + z0(g(u.get("fx"), "spareWings"))
# A carrier's opening bay: at deployment, and when a held back carrier comes in (issue 4567). Returns how many wings found room.
func _launch_bay(u, n: int, foes: Array) -> int:
	for i in range(n):
		var hs = launchHexes(u)
		if hs.is_empty(): return i   # both rings blocked
		JSM.ssort(hs, func(a, b): return _mind(a, foes, 99) - _mind(b, foes, 99))
		makeWing(u, hs[0], wingKind(u, i))
	return n
func deployWings() -> void:
	var carriers = []
	for x in B["units"]:
		if (x.get("ab") == "launch" or jt(g(x.get("fx"), "hive"))) and not jt(x.get("dead")) and not jt(x.get("isSq")) and not jt(x.get("treeOff")): carriers.append(x)
	for u in carriers:
		var foes = alive("enemy" if u["side"] == "player" else "player"); var sec = B["sector"] if jt(B.get("sector")) else 1; var bossWings: bool = u["side"] == "enemy" and jt(u["t"].get("boss"))
		u["spare"] = max(0, sec - 1) if bossWings else wingSpare(u)
		var n = min(z0(u.get("hangar")), sec) if bossWings else z0(u.get("hangar"))
		var up := _launch_bay(u, int(n), foes)
		if up < int(n): u["spare"] += int(n) - up   # unlaunched wings remain available for replacement
	if jt(B.get("adaptWings")):
		var foes = alive("player"); var hosts = []
		for x in alive("enemy"):
			if not jt(x.get("isSq")) and not jt(x.get("transport")): hosts.append(x)
		JSM.ssort(hosts, func(a, b): return (0 if jt(b["t"].get("boss")) else (b["t"]["cp"] if jt(b["t"].get("cp")) else 1)) - (0 if jt(a["t"].get("boss")) else (a["t"]["cp"] if jt(a["t"].get("cp")) else 1)))
		var i = 0
		while i < B["adaptWings"] and hosts.size() > 0:
			var h = hosts[i % hosts.size()]; var hs = launchHexes(h)
			if hs.size() > 0:
				JSM.ssort(hs, func(a, b): return _mind(a, foes, 99) - _mind(b, foes, 99))
				makeWing(h, hs[0], "fighter")
			i += 1
func wingKind(u, i = null):
	var set_ = g(FACTIONS.get(u["fac"]), "sq"); var own = set_ if jt(set_) else "fighter"
	if own != "fighter": return own
	var foe = "enemy" if u["side"] == "player" else "player"; var air = false
	for x in B["units"]:
		if not jt(x.get("dead")) and x["side"] == foe and (jt(x.get("isSq")) or x.get("ab") == "launch"): air = true
	if not air: return "bomber"
	var have = squadronsOf(u); var nb = 0
	for x in have:
		if x["t"].get("sq") != "fighter": nb += 1
	var nf = have.size() - nb
	if int(z0(u.get("hangar"))) == 1 and nf == 0: return "fighter"
	if i != null: return "fighter" if int(i) % 2 != 0 else "bomber"
	return "bomber" if nb <= nf else "fighter"
func sqRole(s) -> String: return "fighter" if s["t"].get("sq") == "fighter" else "bomber"
func sqWants(s, t) -> bool:
	if jt(t.get("dead")) or t["side"] == s["side"]: return false
	if sqRole(s) == "bomber": return not jt(t.get("isSq"))
	for x in alive(t["side"]):
		if jt(x.get("isSq")): return jt(t.get("isSq"))
	return true
func sqValue(t, e, s) -> float:
	var v = e.hull + e.shield * 0.3
	if e.hull >= t["hp"]: v += 25
	if jt(t.get("isSq")) and sqRole(t) == "bomber": v *= 1.5
	if s != null and s["side"] == "enemy" and B.get("aiFocus") != null and is_same(t, B["aiFocus"]) and aiVet(): v *= 1.3
	if s != null and (s["side"] == "player" or aiVet()) and sqObjNear(t): v += 6
	return v + (1.0 - float(t["hp"]) / t["maxHp"]) * 10.0
func sqObjNear(t) -> bool:
	var o = B.get("obj") if B != null else null
	if o == null: return false
	if o.type == "defend" and o.get("hex") != null: return hdist(t, o.hex) <= stationRad() + 2
	if o.type == "intercept":
		for x in B["units"]:
			if jt(x.get("transport")) and not jt(x.get("dead")) and hdist(x, t) <= 3: return true
	return false
func sqOrder(s):
	var o = s.get("wingOrder")
	if not jt(o): return null
	var t = null
	for x in B["units"]:
		if x["id"] == o["id"]:
			t = x; break
	if t == null or jt(t.get("dead")) or (t["side"] == s["side"] if o["kind"] == "strike" else t["side"] != s["side"]):
		s["wingOrder"] = null; return null
	return {"kind": o["kind"], "t": t}
func sqLeash(s, ord) -> Dictionary:
	var carrier = null
	for x in B["units"]:
		if x["id"] == s.get("parent") and not jt(x.get("dead")) and x["side"] == s["side"]:
			carrier = x; break
	var stc = null if ord != null else wingStance(s)
	var guard = ord.t if (ord != null and ord.kind == "guard") else (carrier if (stc == "screen" and carrier != null) else null)
	var lim = int(TB.SQ_LEASH) + (2 if (ord != null and ord.kind == "strike") else 0) + (TB.WING_HUNT_LEASH if stc == "hunt" else 0)
	var gr = (TB.WING_SCREEN_R + 1) if stc == "screen" else 3
	var leashOK = func(v): return hdist(v, guard) <= gr if guard != null else (carrier == null or hdist(v, carrier) <= lim)
	return {"carrier": carrier, "stance": stc, "guard": guard, "limit": lim, "allows": leashOK}
func sqPlan(s):
	var ord = sqOrder(s); var foes = []
	for t in alive("enemy" if s["side"] == "player" else "player"):
		if sqWants(s, t) or (ord != null and ord.kind == "strike" and is_same(ord.t, t)): foes.append(t)
	if foes.size() == 0: return null
	var reach := computeReach(s, true, true)
	var ready = readyList(s); var states := _blast_safe_states(s, reach.states)
	var here = {"q": s["q"], "r": s["r"], "f": s["facing"], "cost": 0, "stay": true}
	var leash := sqLeash(s, ord)
	var carrier = leash.carrier; var stc = leash.stance; var guard = leash.guard
	var lim = leash.limit; var leashOK = leash.allows
	var best = null
	var reyesOn = s["side"] == "player" and riderOn("reyes") and B.get("tr") != null and B["tr"].get("strikeAgain") == B["round"] and (ord == null or ord.kind != "strike")   # issue 1651 Reyes rider: the bonus attack goes to the lowest-hull enemy in reach (a tree strike order wins)
	var bestR = null
	eval_begin()
	var v = dup(s)
	var can_share_facings: bool = _evc and not (s["side"] == "enemy" and treeSkill("silentArchive") != null and cmdActive("player", "hunt"))
	for w in ready:
		if w["arc"] != "T": can_share_facings = false
	var costs_by_hex := {}
	var escaping := _ally_blast(s, here) and not states.is_empty() and not _ally_blast(s, states[0])
	for st in (states if escaping else [here] + states):
		if not leashOK.call(st): continue
		if can_share_facings:
			# Same shots at this hex, and increasing cost can only lower their scores.
			var hex := Vector2i(int(st.q), int(st.r))
			if costs_by_hex.get(hex, INF) <= st.cost: continue
			costs_by_hex[hex] = st.cost
		_update_state_view(v, st, null, true)
		for t in foes:
			for w in ready:
				if not inReach(v, w, t): continue
				var val = sqValue(t, expectedVs(v, w, t), s) - z0(st.get("cost")) * 0.01
				if ord != null and ord.kind == "strike" and is_same(ord.t, t): val = val * 3 + 60
				if guard != null and hdist(t, guard) <= 3: val = val * 2 + 20
				if stc == "screen" and jt(t.get("isSq")): val *= 2
				if stc == "hunt" and not jt(t.get("isSq")) and t["hp"] < t["maxHp"] / 2.0: val *= 1.6
				if best == null or val > best.val: best = {"st": st, "t": t, "val": val, "attack": true}
				if reyesOn and not jt(t.get("isSq")) and (bestR == null or t["hp"] < bestR.t["hp"] or (t["hp"] == bestR.t["hp"] and val > bestR.val)): bestR = {"st": st, "t": t, "val": val, "attack": true}
	eval_end()
	if bestR != null:
		riderFxOnce(bestR.t, "Weakest marked"); best = bestR
	if best != null:
		if not best.st.get("stay", false): resolveReachRoute(reach, best.st)
		return best
	if escaping:
		for st in states:
			if leashOK.call(st): return {"st": resolveReachRoute(reach, st), "t": null, "attack": false}
		return {"st": resolveReachRoute(reach, states[0]), "t": null, "attack": false}
	if guard != null:
		var hm = null; var hd = hdist(s, guard)
		for st in states:
			var d = hdist(st, guard)
			if d < hd or (d == hd and hm == null):
				hd = d; hm = st
		return {"st": resolveReachRoute(reach, hm), "t": null, "attack": false} if (hm != null and hd < hdist(s, guard)) else null
	if ord != null and ord.kind == "strike":
		var T = ord.t; var PFo = pathField([T]); var mv = null; var md = fieldDist(PFo, s, hdist(s, T))
		for st in states:
			if carrier != null and hdist(st, carrier) > lim: continue
			var d = fieldDist(PFo, st, hdist(st, T))
			if d < md:
				md = d; mv = st
		if mv != null: return {"st": resolveReachRoute(reach, mv), "t": T, "attack": false}
	var T = foes[0]
	for t in foes:
		if hdist(s, t) < hdist(s, T): T = t
	var PFs = pathField([T]); var mv = null; var md = fieldDist(PFs, s, hdist(s, T))
	for st in states:
		if not leashOK.call(st): continue
		var d = fieldDist(PFs, st, hdist(st, T))
		if d < md:
			md = d; mv = st
	if mv != null: return {"st": resolveReachRoute(reach, mv), "t": T, "attack": false}
	if carrier != null:
		var hm = null; var hd = hdist(s, carrier)
		for st in states:
			var d = hdist(st, carrier)
			if d < hd:
				hd = d; hm = st
		if hm != null: return {"st": resolveReachRoute(reach, hm), "t": null, "attack": false}
	return null
func sqAct(s) -> void:
	var live = liveFrom(s); var p = sqPlan(s)
	if p == null: return
	if not jt(p.st.get("stay")): moveUnit(s, p.st)
	if not live.call() or not p.attack or jt(s.get("dead")) or jt(p.t.get("dead")): return
	for i in range(s["weapons"].size()):
		if jt(p.t.get("dead")) or jt(s.get("dead")) or not live.call(): break
		if canFire(s, s["weapons"][i], p.t): fireWeapon(s, i, p.t)
	if s.get("treeNoStopKill") != null and live.call(): treeNoStop(s)   # Matriarch capstone 2
func swarmPhase(side) -> void: # each wing runs under stallGuard in the game; headless it never stalls
	var b0 = B
	var l = []
	for x in alive(side):
		if jt(x.get("isSq")) and not jt(x.get("activated")): l.append(x)
	for sq in l:
		if not is_same(B, b0) or jt(B.get("over")): return
		emit({"t": "activation", "unit": sq["id"], "side": side})
		sqAct(sq); sq["activated"] = true
func squadronsOf(u) -> Array:
	var o = []
	for x in alive():
		if x.get("parent") == u["id"] and x["side"] == u["side"]: o.append(x)
	return o
# R88: player replacement launches use the same reserves, cooldown and next-round readiness.
func launchReady(u) -> bool:
	return u.get("ab") == "launch" and not jt(u.get("dead")) and not gt(u.get("abCd"), 0) and not jt(u.get("braced")) and squadronsOf(u).size() < u["hangar"] and (u.get("spare") == null or u["spare"] > 0) and launchHexes(u).size() > 0
func launchWing(u, h, kind) -> void:
	if u.get("spare") != null: u["spare"] = max(0, u["spare"] - 1)
	var sq = makeWing(u, h, kind); sq["mp"] = 0
	for w in sq["weapons"]: w["fired"] = true
	logm(String(u["name"]) + " launches a " + String(HULLS[kind]["n"]).to_lower() + ".", pp(u))
func replaceWings(side) -> void:
	for u in alive(side):
		if jt(u.get("isSq")) or not launchReady(u): continue
		var foes = alive("enemy" if side == "player" else "player"); var hs = launchHexes(u)
		JSM.ssort(hs, func(a, b): return _mind(a, foes, 99) - _mind(b, foes, 99))
		launchWing(u, hs[0], wingKind(u)); u["abCd"] = abilityCd(u)
		if side == "player" and jt(B.get("usage")):
			B["usage"]["ab"]["launch"] = z0(B["usage"]["ab"].get("launch")) + 1
func canAbility(u) -> bool:
	if not jt(u.get("ab")) or jt(u.get("dead")) or u["abCd"] > 0 or jt(u.get("braced")): return false
	if B != null and u.get("risen") != null and int(u["risen"]) == int(B["round"]): return false
	var ab = u["ab"]
	if ab in ["evasive", "overburn", "phase"] and jt(u.get("postFire")) and postFireMp(u) <= 0: return false
	if ab in ["overburn", "blink"] and pinned(u): return false   # issue 4552: nothing but movement. Evasive burn and Fold skip still protect it.
	if ab == "phase" and jt(u.get("fold")): return false   # issue 5051: one Fold at a time, so a second would be wasted
	if ab == "surge" and not _takes_refill(u): return false
	if ab == "launch": return false   # Both sides replace lost wings at turn start.
	if ab == "reload":
		if unitDisarmed(u): return false
		for w in u["weapons"]:
			if w["k"] == "torp" and not jt(w.get("off")) and gt(w.get("cdLeft"), 0): return true
		return false
	if ab == "regrow": return not jt(u.get("burning")) and not jt(u.get("pyre")) and u["hp"] < u["maxHp"]
	if ab == "reclaim":
		for x in alive(u["side"]):
			if not jt(x.get("isSq")) and not jt(x.get("burning")) and not jt(x.get("pyre")) and hdist(x, u) <= 3 and x["hp"] < x["maxHp"]: return true
		return false
	if ab == "blink": return blinkHexes(u).size() > 0
	if ab == "ionpulse":
		for t in alive("enemy" if u["side"] == "player" else "player"):
			if not jt(t.get("isSq")) and hdist(t, u) <= 4: return true
		return false
	return true
# issue 1444: the nova shell's raw damage to one ship in the blast (before shields and armour); the hit and the battle
# screen's forecast both use it (battle.js novaDamage)
func novaDamage(u, x, c) -> float:
	return (40.0 if hdist(x, c) == 0 else 20.0) * (float(u["dmg"]) + _daybreak_r1_bonus(u)) * (1.5 if jt(x.get("isSq")) else 1.0) * storyDamageMult(u)
func novaTargets(u) -> Array: return _nova_targets(u, _board_list())
func _nova_targets(u, hexes: Array) -> Array:
	var o = []
	for h in hexes:
		var d = hdist(u, h)
		if d >= 3 and d <= 9 and inArc(u, h, "F"): o.append(h.duplicate())
	return o
# The novaTargets whose blast takes one of these ships. The rest are worth nothing, so their range and bearing go unasked.
func _nova_hits(u, foes: Array) -> Array:
	if not _memo_on(): return novaTargets(u).filter(func(h): return foes.any(func(t): return hdist(t, h) <= 1))
	var blast := {}
	for t in foes:
		for at in footOf(t):
			if not _packs(at.q, at.r): continue
			var id := hexId(at.q, at.r)
			blast[id] = true
			for d in DIRS: blast[id + int(d[0]) * 1024 + int(d[1])] = true
	return _nova_targets(u, _board_list().filter(func(h): return blast.has(hexId(h.q, h.r))))
func blinkHexes(u) -> Array:
	var occ = occMap(); var out = []
	for h in _board_list():
		var d = hdist(u, h)
		if d < 1 or d > 3 or blocks(terr(h.q, h.r)) or occ.has(hkey(h.q, h.r)): continue
		if _fp2(u) and not footFits(u, h.q, h.r, u["facing"], occ): continue   # R497
		out.append(h.duplicate())
	return out
func autoBlink(u):
	var hs = blinkHexes(u); var foes = []
	for x in alive("enemy" if u["side"] == "player" else "player"):
		if not jt(x.get("isSq")): foes.append(x)
	if hs.size() == 0 or foes.size() == 0: return null
	var hurt: bool = u["hp"] < u["maxHp"] * 0.35; var best = null; var bv = -1e9
	eval_begin()
	for h in hs:
		if _ally_blast(u, h): continue
		var v = -1e9
		for f in range(6):
			var st = stateView(u, {"q": h.q, "r": h.r, "f": f}); var o = evalOffense(st, readyList(u), foes); var th = evalThreat(st, foes, true)
			v = max(v, -th if hurt else o - th * 0.3)
		var near = _mind(h, foes); var val = v + (near * 2 if hurt else -near * 0.5)
		if val > bv:
			bv = val; best = h
	eval_end()
	return best
func _reload_tubes(u) -> void:
	for w in u["weapons"]:
		if w["k"] == "torp":
			w["cdLeft"] = 0
	flt(u, "Tubes loaded", "#f0b35a", -24)

func autoReloadTorpedoes(u) -> bool:
	if B == null or u == null or u.get("ab") != "reload" or jt(B.get("over")) or jt(B.get("volleyMul")): return false
	if jt(u.get("treeOff")) or not canAbility(u): return false
	# Hull-cost reloads and partially loaded racks still give the pilot a choice.
	if u["side"] == "player" and rfx("coolant") > 0: return false
	var empty := false
	for w in u["weapons"]:
		if w["k"] != "torp" or jt(w.get("off")): continue
		if weaponReady(w): return false
		empty = true
	if not empty: return false
	u["abCd"] = abilityCd(u)
	if jt(B.get("usage")) and u["side"] == "player": B["usage"]["ab"]["reload"] = z0(B["usage"]["ab"].get("reload")) + 1
	emit({"t": "ability", "unit": u["id"], "ab": "reload", "hex": null})
	_reload_tubes(u)
	logShow(String(u["name"]) + " reloads torpedoes automatically.", pp(u))
	return true
func launchHexes(u) -> Array:   # R497: a two-hex carrier launches beside either of its hexes (stern's neighbours first); overflows to ring 2 if ring 1 is blocked
	var occ = occMap(); var o = []; var seen := {}
	var centers: Array = [{"q": u["q"], "r": u["r"]}] + ([bowOf(u)] if _fp2(u) else [])
	for c in centers:
		seen[hkey(c.q, c.r)] = 1
	var ring1: Array = []
	for c in centers:
		for d in DIRS:
			var h = {"q": c.q + d[0], "r": c.r + d[1]}
			var k = hkey(h.q, h.r)
			if seen.has(k): continue
			seen[k] = 1
			ring1.append(h)
			if onBoard(h.q, h.r) and not blocks(terr(h.q, h.r)) and not occ.has(k): o.append(h)
	if o.is_empty():
		for r1 in ring1:
			for d in DIRS:
				var h2 = {"q": r1.q + d[0], "r": r1.r + d[1]}
				var k2 = hkey(h2.q, h2.r)
				if seen.has(k2): continue
				seen[k2] = 1
				if onBoard(h2.q, h2.r) and not blocks(terr(h2.q, h2.r)) and not occ.has(k2): o.append(h2)
	if B.has("locked_blast") and u.side == "enemy":
		return o.filter(func(h): return hdist(h, B.locked_blast.center) > 1)
	return o
func _blinkOk(u, h) -> bool:
	if not (h is Dictionary) or h.get("q") == null or h.get("r") == null: return false
	for x in blinkHexes(u):
		if x.q == h.q and x.r == h.r: return true
	return false
func _novaHexOk(u, arg) -> bool:   # issue 1481 review: only a hex the nova can reach (novaTargets: forward arc, range 3 to 9)
	if not (arg is Dictionary) or not (arg.get("hex") is Dictionary): return false
	var c = arg["hex"]; var q = c.get("q"); var r = c.get("r")
	if not ((q is int or q is float) and (r is int or r is float)): return false
	for h in novaTargets(u):
		if float(h["q"]) == float(q) and float(h["r"]) == float(r): return true
	return false
func useAbility(u, arg = null) -> bool:
	var r = _useAbility_raw(u, arg); hook("ability", u); return r
func _blink_to(u, arg) -> Variant: return arg["hex"] if (arg is Dictionary and jt(arg.get("hex"))) else autoBlink(u)
# issue 1481: check the target hex first, so a bad blink or nova hex is refused before it counts, spends the undo
# or plays the ability (twin: battle.js useAbility)
func _useAbility_raw(u, arg = null) -> bool:
	if not inThisBattle(u) or not canAbility(u): return false
	var a = u["ab"]; var blinkTo = _blink_to(u, arg) if a == "blink" else null
	if a == "blink" and not _blinkOk(u, blinkTo): return false
	if a == "nova" and not _novaHexOk(u, arg): return false
	huntStart(u)
	undoSpend()
	if u["side"] == "player" and a != "launch" and rfx("coolant") > 0:   # issue 1653 Cracked Coolant Manifold: 3% hull per active use, never below 1
		var loss := _hull_loss(u, max(1, JSM.jsround(u["maxHp"] * rfx("coolant"))), HullSource.NONLETHAL)
		if loss.hull + loss.plating + loss.grown > 0:
			_take_hull(u, loss, _combat_source(null, {}, "Cracked Coolant Manifold"))
			emit_structured({"t": "self_burn", "unit": u["id"], "source": "coolant", "hull": loss.hull, "hp": u["hp"]})
			flt(u, "Coolant burn", "#ff7a6e", -40)
	if jt(B.get("usage")) and u["side"] == "player": B["usage"]["ab"][u["ab"]] = z0(B["usage"]["ab"].get(u["ab"])) + 1
	emit({"t": "ability", "unit": u["id"], "ab": a, "hex": arg.get("hex") if arg is Dictionary else null}); var br_kills := []
	if a == "evasive":
		u["evBuff"] = min(float(TB.FX_CAPS.ev), z0(u.get("evBuff")) + 25.0)   # issue 4589: on top of evasion it already has, like every other source
		addMp(u, 2, jt(u.get("postFire"))); flt(u, "Evasive", "#9fe3ff", -24)
	if a == "reload": _reload_tubes(u)
	if a == "focus":
		u["focus"] = true; flt(u, "Focus fire", "#f0b35a", -24)
	if a == "phase":
		u["fold"] = true; addMp(u, 1, jt(u.get("postFire"))); flt(u, "Fold skip", eclCol(u), -24)   # issue 1649 (R404): the next weapon attack on it before its next turn misses (foldMiss)
	if a == "frenzy":
		u["frenzy"] = true; flt(u, "Thermal rush", "#ff8fe0", -24)   # issue 1649 (R404): +20% damage, regrows from hull damage dealt (frenzyRegrow)
	if a == "overburn":
		addMp(u, 3, jt(u.get("postFire"))); u["ramBoost"] = 1.5; flt(u, "Overburn", "#ffb35c", -24)
	if a == "regrow":
		var h = min(u["maxHp"] - u["hp"], treeMend(u, JSM.jsround(u["maxHp"] * 0.25)))
		if h > 0:
			u["hp"] = u["hp"] + h; _regrow_sections(u, h); treeMarkRepair(u); _emit_heal(u, float(h), "regrow"); flt(u, "+" + ns(h) + " hull", "#8ff0a0", -24)
			logShow(String(u["name"]) + " (Rapid regrowth: +" + ns(h) + " hull).", pp(u))
	if a == "reclaim":
		var ts = []
		for x in alive(u["side"]):
			if not jt(x.get("isSq")) and not jt(x.get("burning")) and not jt(x.get("pyre")) and hdist(x, u) <= 3 and x["hp"] < x["maxHp"]: ts.append(x)
		JSM.ssort(ts, func(p, q): return float(p["hp"]) / p["maxHp"] - float(q["hp"]) / q["maxHp"])
		var links := 2 if _hullCp(u) >= 6 else 1
		for t in ts.slice(0, links):
			var h = min(t["maxHp"] - t["hp"], JSM.jsround(t["maxHp"] * 0.2))
			t["hp"] += h; treeMarkRepair(t)   # issue 4589: a repair for Seveth's skills, as Regrow is
			_emit_heal(t, float(h), "reclaim")
			flt(t, "+" + ns(h) + " hull", eclCol(t), -24)
			var who = "its own hull" if is_same(t, u) else String(t["name"])
			var detail = String(u["name"]) + " restores " + who + " (Spare frame link: +" + ns(h) + " hull)."
			logm(String(u["name"]) + " rebuilds " + who + " for " + ns(h) + ".", pp(u), null, detail)
	if a == "ionpulse":
		var nf = 0
		var ion_targets := []
		# Dazzled includes the last round. An enemy pulse must reach the next player round.
		var through_round := int(B["round"]) + (0 if u["side"] == "player" else 1)
		for t in alive("enemy" if u["side"] == "player" else "player"):
			if not jt(t.get("isSq")) and t["hp"] > 0 and hdist(t, u) <= 4:
				t["riderAimDown"] = maxi(int(z0(t.get("riderAimDown"))), through_round)
				var shielded: bool = z0(t.get("shMax")) > 0
				if shielded or jt(t.get("hullRegen")): t["regenLock"] = 1
				var drained := 0.0
				if shielded:
					var was = float(z0(t.get("shp")))
					t["shp"] = floor(was * 0.5); syncShields(t); shieldDrained(t, was)   # issue 1481
					drained = was - float(t["shp"])
					if drained > 0:
						nf += 1
						var origin := _combat_source(u, {"id": a, "n": ABILITIES[a]["n"]})
						CombatRecords.hit(B, origin, t, drained, 0.0)
						var brk := _on_shield_break(u, t, was, br_kills, origin)
						if t["hp"] <= 0: br_kills.append([t, brk.fatal])
				ion_targets.append({"unit": t["id"], "hull": 0, "shield": drained, "absorbed": drained > 0})
		if not ion_targets.is_empty():
			emit_structured({"t": "aoe_blast", "kind": "ionpulse", "origin": {"q": int(u["q"]), "r": int(u["r"])}, "faction": str(u["fac"]), "targets": ion_targets})
		flt(u, "Ion pulse", "#9fd4ff", -24)
		var pools := ("%d shield pool%s halved, " % [nf, "" if nf == 1 else "s"]) if nf else ""
		logm("%s fires an ion pulse: %s%d enemy ship%s dazzled." % [u["name"], pools, ion_targets.size(), "" if ion_targets.size() == 1 else "s"], pp(u))
	if a == "blink":
		var h = blinkTo
		var live = liveFrom(u); var from = {"q": int(u["q"]), "r": int(u["r"])}
		u["q"] = h.q; u["r"] = h.r; u["vis"] = null
		emit({"t": "blink", "unit": u["id"], "from": from, "to": {"q": int(h.q), "r": int(h.r)}}); hook("blink", u)
		if not live.call():
			u["abCd"] = abilityCd(u); return false
		flt(u, "Phase jump", "#9fe3ff", -24); objAfterMove(u)
	if a == "surge":
		var gained := _refill_shield(u, u["shMax"])
		if gained > 0: _emit_shield_regen(u, gained, "surge")
		flt(u, "Shields surge", "#7fd6c8", -24)
		if u["st"]["shieldOff"] < 99: u["st"]["shieldOff"] = 0
	if a == "launch":
		var h = arg["hex"] if (arg is Dictionary and jt(arg.get("hex"))) else pick(launchHexes(u))
		var kind = arg["kind"] if (arg is Dictionary and jt(arg.get("kind"))) else wingKind(u)
		launchWing(u, h, kind)
	if a == "nova":
		var c = arg["hex"]
		logm(String(u["name"]) + " fires its spinal cannon.", pp(u))
		var live = liveFrom(u)
		hook("nova", u)
		if not live.call(): return false
		u["abCd"] = abilityCd(u)
		var hitList = []
		for x in alive():
			if hdist(x, c) <= 1 and x["hp"] > 0: hitList.append(x)
		var held := _end_hold; _end_hold = true   # issue 4552: one shell, one blow
		for x in hitList:
			if jt(x.get("dead")) or x["hp"] <= 0: continue   # issue 4552: an earlier kill's reactor blast already took it
			var dmg = novaDamage(u, x, c)
			var quad = shieldQuad(x, u); var shN = float(z0(x.get("shp"))); var mN := events.size()
			var r = applyHit(u, {"pierce": 0.3, "crit": 5, "id": "nova", "n": ABILITIES["nova"]["n"]}, x, dmg, quad); shieldDrained(x, shN, quad, mN)   # issue 1481
			if jt(r.shield): flt(x, "−" + ns(r.shield), "#7fd6c8", -18)
			flt(x, "−" + ns(r.hull), "#ff7a6e", 0)
			logm("Spinal shell hits " + String(x["name"]) + " for " + ns(r.hull) + " hull" + ((" and " + ns(r.shield) + " shields") if jt(r.shield) else "") + ".", pe(x))
			var brk := _on_shield_break(u, x, shN, br_kills, _combat_source(u, {"id": a, "n": ABILITIES[a]["n"]}), quad)
			if x["hp"] <= 0: killUnit(x, u, false, r.combat_event if brk.fatal.is_empty() else brk.fatal)
		_settle_break(br_kills, u)
		_end_hold = held; checkEnd()
		return true
	u["abCd"] = abilityCd(u)
	if a != "launch": logm(String(u["name"]) + ": " + String(ABILITIES[a]["n"]) + ".", pp(u))
	_settle_break(br_kills, u)   # after the cooldown is set, so Claim surge still shortens it
	return true

# ======================= enemy AI =======================
func stateView(u, s) -> Dictionary:
	var v = dup(u)
	_update_state_view(v, s, u.get("hexMoved"), jt(u.get("isSq")))
	# Only project offensive flags. Never dispatch movement effects on the live board.
	if u["side"] == "player" and not jt(u.get("isSq")) and (s.get("move_hexes", 0) > 0 or (s.get("path") is Array and not s["path"].is_empty())):
		if treeSkill("formation") != null and _in_formation(v): v["treeFormation"] = 1
		if treeSkill("shadowPos") != null and cmdActive("player", "hunt") and treeInEnemyRear(v): v["treeShadowPos"] = 1
	return v
func moveHexCount(s: Dictionary) -> int:
	if s.has("move_hexes"): return s.move_hexes
	var n := 0
	for p in s.get("path", []):
		if not jt(p.get("rot")): n += 1
	return n
func _update_state_view(v: Dictionary, s: Dictionary, moved: Variant, squadron: bool) -> void:
	v["q"] = s.q; v["r"] = s.r; v["facing"] = s.f
	if not squadron and (s.has("move_hexes") or s.get("path") != null):
		v["hexMoved"] = z0(moved) + moveHexCount(s)
func evalOffense(a, ready: Array, targets: Array) -> float:
	var tot = 0.0
	for w in ready:
		var best = 0.0
		if w["k"] == "flak": continue   # issue 1560: point defence never fires at ships
		for t in targets:
			if not inReach(a, w, t): continue
			var e = expectedVs(a, w, t); var v: float = e.hull + e.shield * 0.3
			if e.hull >= t["hp"]: v += 15.0 + t["maxHp"] * 0.1
			if jt(t.get("isSq")) and not jt(w.get("vsSq")): v *= 0.5
			if v > best: best = v
		tot += best
	return tot
func aiVet() -> bool: return AI_LEVEL == "veteran"
# Issue 2033 (AAA item 7, R450): called shots. A volley may name one section of a capital ship (prow = its weapons, mid =
# midship, eng = engines): every hit lands on that section, crits gain TB.CALLED_SHOT.crit and always knock out that
# section's system, and the volley pays TB.CALLED_SHOT.aim to hit. Sections only: shields stay one pool.
const CALLED_SECS = ["prow", "mid", "eng"]
func calledAim() -> float: return float(TB.CALLED_SHOT["aim"])
func calledCrit() -> int: return int(TB.CALLED_SHOT["crit"])
func calledOk(t, sec) -> bool:   # a section a volley can call: a live section of a capital ship
	if t == null or jt(t.get("isSq")) or jt(t.get("dead")) or not CALLED_SECS.has(sec) or not (t.get("sec") is Dictionary): return false
	var s = t["sec"].get(sec)
	return s is Dictionary and float(z0(s.get("hp"))) > 0.0 and not jt(s.get("broken"))
func aiRunning(t) -> bool:   # a player ship running for it: the Breakthrough fleet heading for the east edge
	if t["side"] != "player" or jt(t.get("isSq")): return false
	return jt(B.get("obj")) and B["obj"].type == "break"
func aiTopThreat() -> Variant:   # the player capital ship with the most firepower still working (ties: the first in the battle's order)
	var best: Variant = null; var bv = 0.0
	for p in alive("player"):
		if jt(p.get("isSq")): continue
		var v = 0.0
		for w in p["weapons"]:
			if w["k"] == "flak" or gt(w.get("off"), 1): continue
			v += float(w["dmg"]) * float(w["shots"])
		if v > bv: bv = v; best = p
	return best
func aiCalledSec(u, w, t) -> Variant:   # Veteran only: engines on a runner, weapons on the top threat; never on a shot that should kill
	if not aiVet() or t == null or t["side"] != "player" or jt(t.get("isSq")): return null
	var e := expectedVs(u, w, t)
	if e.hull >= t["hp"]: return null
	# Each gun chooses again after the previous volley. With the aim penalty paid, some
	# damage has to reach the hull: by breaking this side's shield or by piercing it.
	if t.sh[e.quad] > 0:
		var raw: float = e.dmgMult * w.shots * maxf(0.05, e.hit - calledAim() / 100.0)
		if raw - _expected_absorbed(raw, _expected_pierce(u, w), t.sh[e.quad], ionVs(u, w, t)) <= 0: return null
	var sec = null
	if aiRunning(t): sec = "eng"
	elif is_same(t, aiTopThreat()): sec = "prow"
	return sec if (sec != null and calledOk(t, sec)) else null
class AiThreatGun:
	var weapon: Dictionary
	var arc: int      # ARC_BIT
	var wide: bool    # Swivel Arc Mounts on a fixed gun (chaserArc)
	var ion: float
	var pierce: float
	var armor: float
	var hits := {}
	var damage := {}

class AiThreatSource:
	var attacker: Dictionary
	var weight: float
	var move_range: float
	var far := 0.0   # past this distance none of its guns counts, moving first or not
	var can_turn: bool
	var guns: Array[AiThreatGun] = []

class AiThreatArc:
	var attacker: Dictionary
	var distance: int
	var bearing: float   # from the target's centre to the attacker
	var cover_penalty: int
	var guns: Array[AiThreatGun] = []
	var weights := PackedFloat64Array()
	var estimates := {}

class AiThreatCell:
	var arcs: Array[AiThreatArc] = []
	var brace_factor: float
	var storm: float
	var guard_factor: float
	var totals := {}

# Position persists into the next round. Brace and Evasive expire before these guns can fire.
const AI_NEXT_ROUND_W := 0.5

func _ai_position_weight(p) -> float:
	return AI_NEXT_ROUND_W if B != null and jt(B.get("alt")) and jt(p.get("activated")) else 1.0

func _ai_threat_gun(p, w, weight: float) -> bool:
	if gt(w.get("cdLeft"), 1) or gt(w.get("off"), 1): return false
	return w["k"] != "flak" if weight < 1.0 else aiGunLive(p, w)

func _ai_threat_guns(foes: Array, target: Dictionary) -> Array[AiThreatSource]:
	var result: Array[AiThreatSource] = []
	for p in foes:
		var source := AiThreatSource.new()
		source.attacker = p
		source.weight = _ai_position_weight(p)
		source.move_range = max(1, (p["speed"] if jt(p.get("speed")) else 2) - 1)
		source.can_turn = z0(p.get("turns")) > 0
		for w in p["weapons"]:
			if _ai_threat_gun(p, w, source.weight):
				var gun := AiThreatGun.new()
				gun.weapon = w
				gun.pierce = _expected_pierce(p, w)
				gun.ion = ionVs(p, w, target)
				gun.armor = hitArmor(p, w, target)
				gun.arc = ARC_BIT.get(w["arc"], 0)
				gun.wide = w["arc"] != "T" and jt(g(p.get("fx"), "chaser"))
				source.far = maxf(source.far, w["r"] + source.move_range)
				source.guns.append(gun)
		if not source.guns.is_empty():
			result.append(source)
	return result

# issue 1160 (Veteran tuning): a gun that can move into range and fire before this ship acts again counts 0.8 of a gun already bearing (was 0.2)
const AI_REACH_W := 0.8
# Whether a foe's gun can reach depends on the candidate footprint, independent of its path.
func _ai_threat_cell(v: Dictionary, foes: Array[AiThreatSource]) -> AiThreatCell:
	var cell := AiThreatCell.new()
	for foe in foes:
		var p := foe.attacker
		var d := hdist(p, v)
		if d > 13 or d > foe.far: continue
		var bearing := angTo(p, v)
		var facing := int(p["facing"])
		var angle := _relative_bearing(bearing, float(facing))
		var bears := _arc_bits(angle)
		var turned := 0
		if foe.can_turn: turned = _arc_bits(_relative_bearing(bearing, float((facing + 1) % 6))) | _arc_bits(_relative_bearing(bearing, float((facing + 5) % 6)))
		var ls: Variant = null
		var arc: AiThreatArc = null
		for gun in foe.guns:
			var w := gun.weapon
			var in_arc := gun.arc & bears != 0 or (gun.wide and _wide_fixed_arc(angle, w["arc"]))   # issue 1653 Swivel Arc Mounts
			var weight: float
			if d <= w["r"] and in_arc:
				weight = 1.0
			elif d <= w["r"] + foe.move_range and (in_arc or gun.arc & turned != 0):
				if ls == null: ls = los(p, v)
				if not ls: continue
				weight = AI_REACH_W
			else:
				continue
			if arc == null:
				arc = AiThreatArc.new()
				arc.attacker = p
				arc.distance = int(d)
				arc.bearing = angTo(v, p)
				arc.cover_penalty = _cover_penalty_vs(v, d)
				cell.arcs.append(arc)
			arc.guns.append(gun)
			arc.weights.append(weight * foe.weight)
	cell.storm = aiStormCost(v)   # issue 1160: the ion storm drain for this footprint
	if not cell.arcs.is_empty():
		cell.brace_factor = braceMul(v)
		cell.guard_factor = cmdTaken(v) * guardMul(v)
	return cell

func evalThreatVet(v: Dictionary, foes: Array[AiThreatSource], cells: Dictionary, move_rules: Dictionary, burn_evade: bool, line_evade: bool) -> float:
	var hex := Vector2i(int(v["q"]), int(v["r"]))
	var ck: Variant = Vector3i(hex.x, hex.y, int(v["facing"])) if _fp2(v) else hex   # R497: a two-hex hull is hit on both hexes, so its facing is part of the cell
	var cell: AiThreatCell = cells.get(ck) if _evc else null
	if cell == null:
		cell = _ai_threat_cell(v, foes)
		if _evc: cells[ck] = cell
	# Target movement only enters expected damage through motionHit and burnEv in hitChance.
	var moved = v["hexMoved"]
	var motion := (1 if moved == 0 else (2 if moved >= move_rules["evadeAt"] else 0))
	if burn_evade and moved >= 3: motion |= 4
	var pose := motion * 6 + int(v["facing"])
	var cached: Variant = cell.totals.get(pose)
	if cached != null: return cached + cell.storm
	var tot := 0.0; var facing := float(v["facing"])
	for arc in cell.arcs:
		# For a fixed attacker and hex, target facing affects the estimate through the shield quadrant (shieldQuad).
		var quad := _quad_at(_relative_bearing(arc.bearing, facing))
		var key := motion * 4 + quad
		var values = arc.estimates.get(key)
		if values == null:
			var rear := treeIsRear(arc.attacker, v, quad)
			# For a fixed shooter and target, range and rear status drive damage changes.
			# Aim also reads movement, terrain and the line-evasion adjacency check.
			var swivel := 0   # issue 1653: Swivel Arc Mounts' damage depends on the bearing, so it keys by hex and, for a two-hex target, facing
			if jt(g(arc.attacker.get("fx"), "chaser")): swivel = (hexId(hex.x, hex.y) * 8 + (1 + int(v["facing"]) if _fp2(v) else 0)) * 8
			var aim_key := Vector4i(hex.x, hex.y, motion, 1) if line_evade else Vector4i(arc.distance, arc.cover_penalty, motion, 0)
			if _fp2(v):   # R497 (sol review on PR 2508): a two-hex target's facing moves its bow, so the shared per-gun keys carry it
				aim_key.w += 2 * (1 + int(v["facing"]))
			var estimates := PackedFloat64Array()
			for i in range(arc.guns.size()):
				var gun := arc.guns[i]
				var hit = gun.hits.get(aim_key)
				if hit == null:
					hit = _hitChance_raw(arc.attacker, gun.weapon, v) / 100.0
					if _evc: gun.hits[aim_key] = hit
				var damage_key := swivel + _damage_span(gun.weapon, arc.distance) * 2 + int(rear)
				var damage = gun.damage.get(damage_key)
				if damage == null:
					damage = dmgMult(arc.attacker, gun.weapon, v, rear)
					if _evc: gun.damage[damage_key] = damage
				var raw: float = damage * gun.weapon["shots"] * hit
				var absorbed := _expected_absorbed(raw, gun.pierce, v["sh"][quad], gun.ion)
				var hull := _expected_hull(raw, absorbed, gun.armor, rear, cell.brace_factor, cell.guard_factor)
				estimates.append((hull + absorbed * gun.ion * 0.2) * arc.weights[i])
			values = estimates
			if _evc: arc.estimates[key] = values
		# Keep the original gun order and addition order, including when estimates were reused.
		for value in values: tot += value
	if _evc: cell.totals[pose] = tot
	return tot + cell.storm
func aiGunLive(p, w) -> bool:
	if w["k"] == "flak": return false
	if B != null and jt(B.get("alt")) and (jt(w.get("fired")) or jt(p.get("braced")) or jt(p.get("activated")) or gt(w.get("cdLeft"), 0)): return false   # issue 1560: one horizon, this round
	return true
# issue 1160: an ion storm drains 10 shield from a shielded hull at the start of its turn, so both threat models (and every side and level
# that reads them) count that cover as lost when a ship would end its move in one
func aiStormCost(v) -> float:
	var sm := float(z0(v.get("shMax")))   # priced like shield damage in the threat models (0.2 a point), and only the shield the ship still has
	return min(10.0, float(z0(v.get("shp")))) * 0.2 if not jt(v.get("isSq")) and sm > 0 and _foot_has_terrain(v, "storm") else 0.0
# issue 1160 (Cunning Hunter, rear flag): a hex behind a ship (or on its flank) that a ready gun reaches from there; the best one counts
func aiRearScore(v, ready: Array, foes: Array) -> float:
	var best := 0.0
	for f in foes:
		if jt(f.get("isSq")): continue
		var qd = shieldQuad(f, v); var k := 8.0 if qd == 2 else (3.0 if qd == 1 or qd == 3 else 0.0)
		if k <= best: continue
		for w in ready:
			if inReach(v, w, f):
				best = k; break
	return best
# Issue 4184: a setup spends movement first, then rams before the guns lock movement.
func aiRamLeft(u, _ready, left):
	return min(left, _ram_budget(u))

func _ai_runner(u) -> bool:
	return jt(u.get("transport")) or (g(B.get("obj"), "type") == "hunt" and jt(u.get("flagship")))

func _ai_on_relay(u) -> bool:
	var obj = B.get("obj")
	return g(obj, "type") == "hold" and hdist(u, obj.hex) <= 1

# occ is unitMap() for a caller that scores many poses with no ship moving in between
func ramSetup(v, u, left = null, occ = null) -> float:
	if left == null: left = u["speed"] if jt(u.get("speed")) else 2
	if left < 1: return 0.0
	var d = DIRS[int(v["facing"])]; var q = v["q"]; var r = v["r"]
	var lead := 1.0 if _fp2(u) else 0.0   # R497: the same bow-led scan as ramInfo (sol review on PR 2508)
	var i = 0
	var step := int(d[0]) * 1024 + int(d[1]); var at := hexId(q, r) + step * int(lead)
	var packed := _evc and occ != null and _packs(q, r)
	while i <= left:
		at += step
		if not packed or _ob.get(at) != true or _tc.has(at):   # else open board: only a ship can be here
			var nq = q + d[0] * (1.0 + lead); var nr = r + d[1] * (1.0 + lead)
			if not onBoard(nq, nr) or blocks(terr(nq, nr)): return 0.0
		var o = unitAt(q + d[0] * (1.0 + lead), r + d[1] * (1.0 + lead)) if occ == null else occ.get(at)
		if o != null and not is_same(o, u):
			if o["side"] != u["side"] and not jt(o.get("isSq")) and i >= 2:
				var hit := ramContactEstimate(u, o, q, r, v["facing"], i)
				if _ai_ram_worthwhile(u, o, hit): return hit.dmg
			return 0.0
		q += d[0]; r += d[1]
		i += 1
	return 0.0
func aiShooters() -> Array:
	var o = []
	for u in caps("enemy"):
		if not jt(u.get("transport")) and u["weapons"].size() > 0: o.append(u)
	return o
func aiFocusVal(t, shooters: Array) -> float:
	if t == null or jt(t.get("dead")) or jt(t.get("isSq")): return 0.0
	var br: float = braceMul(t)
	var take: float = max(0.15, br * guardMul(t) * cmdTaken(t))
	var shs = float(z0(t.get("shp")))   # issue 1560: the real shield pool, not the four per-side catches added up (about 2.35 x the pool since R246)
	var ehp: float = t["hp"] / take + shs * 0.3; var n = 0
	for u in shooters:
		var rr = 0.0
		for w in u["weapons"]:
			if le(w.get("cdLeft"), 1) and le(w.get("off"), 1) and w["k"] != "flak" and w["r"] > rr: rr = w["r"]
		if rr != 0.0 and hdist(u, t) <= rr + (u["speed"] if jt(u.get("speed")) else 2): n += 1
	return ((float(t["t"]["cp"]) if jt(t["t"].get("cp")) else 1.0) * 12.0 + (20.0 if jt(t.get("flagship")) or jt(t.get("pflag")) else 0.0)) / max(20.0, ehp) * (1.0 if n >= 2 else (0.8 if n == 1 else 0.4))
func aiRefreshFocus() -> Variant:
	if B == null: return null
	if not aiVet():
		B["aiFocus"] = null; return null
	var sh = aiShooters(); var af = B.get("aiFocus")
	var cur = af if (af != null and not jt(af.get("dead")) and af["side"] == "player" and inThisBattle(af)) else null
	var cv = aiFocusVal(cur, sh) if cur != null else 0.0
	var best: Variant = null; var bv = 0.0
	for t in alive("player"):
		if jt(t.get("isSq")) or (cur != null and is_same(t, cur)): continue
		var v = aiFocusVal(t, sh)
		if v > bv: bv = v; best = t
	B["aiFocus"] = (best if best != null else cur) if (cur == null or (best != null and bv > cv * 1.25)) else cur
	return B["aiFocus"]
func evalOffenseVet(a, ready: Array, targets: Array, focus) -> float:
	var tot = 0.0
	for w in ready:
		var best = 0.0
		if w["k"] == "flak": continue
		for t in targets:
			if not inReach(a, w, t): continue
			var e = expectedVs(a, w, t); var v: float = e.hull + e.shield * 0.3
			if e.hull >= t["hp"]: v += 15.0 + t["maxHp"] * 0.1
			if jt(t.get("isSq")) and not jt(w.get("vsSq")): v *= 0.5
			if focus != null and is_same(t, focus): v *= 1.3
			if e.rear: v *= 1.1
			if v > best: best = v
		tot += best
	return tot

# One ready gun of the moving enemy ship against one target. Everything the ship's pose cannot change is worked out once per
# activation. Its hit chance and damage are kept by what is left: see _ai_offense.
class AiOffenseGun:
	var index: int   # its place in the ready list
	var weapon: Dictionary
	var arc: int      # ARC_BIT
	var wide: bool    # Swivel Arc Mounts on a fixed gun (chaserArc)
	var ion: float
	var pierce: float
	var armor: float
	var hits := {}
	var damage := {}

class AiOffenseTarget:
	var target: Dictionary
	var brace_factor: float
	var guard_factor: float
	var far := 0.0   # past this distance no gun reaches
	var guns: Array[AiOffenseGun] = []

# What one candidate hex offers against one target (for a two-hex ship, one hex and facing).
class AiOffenseShot:
	var aim: AiOffenseTarget
	var distance: int
	var bearing: float
	var quad: int
	var rear: bool
	var guns: Array[AiOffenseGun] = []
	var scores: Array[Dictionary] = []

class AiOffenseCell:
	var ground: int
	var shots: Array[AiOffenseShot] = []

func _ai_offense_plan(u, ready: Array, foes: Array) -> Array[AiOffenseTarget]:
	var plan: Array[AiOffenseTarget] = []
	for t in foes:
		var aim := AiOffenseTarget.new()
		aim.target = t
		aim.brace_factor = braceMul(t)
		aim.guard_factor = cmdTaken(t) * guardMul(t)
		for i in range(ready.size()):
			if ready[i]["k"] == "flak": continue
			var gun := AiOffenseGun.new()
			gun.index = i
			gun.weapon = ready[i]
			gun.arc = ARC_BIT.get(ready[i]["arc"], 0)
			gun.wide = ready[i]["arc"] != "T" and jt(g(u.get("fx"), "chaser"))
			gun.ion = ionVs(u, ready[i], t)
			gun.pierce = _expected_pierce(u, ready[i])
			gun.armor = hitArmor(u, ready[i], t)
			aim.far = maxf(aim.far, gun.weapon["r"])
			aim.guns.append(gun)
		plan.append(aim)
	return plan

func _ai_offense_cell(v: Dictionary, plan: Array[AiOffenseTarget]) -> AiOffenseCell:
	var cell := AiOffenseCell.new()
	# The ship's own ground, as aim and damage read it: an ion storm, the Registry net, and prey close on both sides (Razormaw T3b).
	cell.ground = int(_foot_has_terrain(v, "storm")) + 2 * int(inSync(v))
	if treeSkill("breathBite") != null:
		var adj := 0
		for x in alive("player"):
			if not jt(x.get("isSq")) and hdist(x, v) == 1: adj += 1
		if adj >= 2: cell.ground += 4
	for aim in plan:
		var t := aim.target
		var distance := hdist(v, t)
		if distance < 1 or distance > aim.far or treeDeepBlocks(v, t) or quietBlocks(v, t): continue   # mirrors inReach (issue 1653 Cold-Hull Dampener)
		var guns: Array[AiOffenseGun] = []
		for gun in aim.guns:
			if not (distance > gun.weapon["r"]): guns.append(gun)
		if not los(v, t): continue
		var shot := AiOffenseShot.new()
		shot.aim = aim
		shot.distance = int(distance)
		shot.bearing = angTo(v, t)
		shot.quad = shieldQuad(t, v)
		shot.rear = treeIsRear(v, t, shot.quad)
		shot.guns = guns
		for gun in guns: shot.scores.append({})
		cell.shots.append(shot)
	return cell

# Keep each weapon's best target and sum those values in weapon order, as in evalOffenseVet.
# While positions are scored, the pose of a moving enemy warship reaches the two rules only through these:
#  - hitChance: the distance, its ground (AiOffenseCell), whether it has moved, and, under Silent Archive, whether the target
#    is off its bow
#  - dmgMult: _damage_span, a rear hit, the Registry net, and the hexes it moved (damage_motion: up to four when its own gear
#    reads them, else whether it moved at all when inheritedAim is held, else nothing)
# Those are the two keys below. A new pose input to either rule belongs here too.
func _ai_offense(v: Dictionary, plan: Array[AiOffenseTarget], cells: Dictionary, key: int, best: PackedFloat64Array, damage_motion: int, off_bow: bool, vet: bool, focus) -> float:
	var cell: AiOffenseCell = cells.get(key)
	if cell == null:
		cell = _ai_offense_cell(v, plan)
		cells[key] = cell
	best.fill(0.0)
	var still := mini(int(v["hexMoved"]), 1)
	var moved := mini(int(v["hexMoved"]), damage_motion)
	var facing := float(v["facing"])
	for shot in cell.shots:
		var angle := _relative_bearing(shot.bearing, facing)
		var t := shot.aim.target
		var bears := _arc_bits(angle)
		var archived := int(off_bow and not (bears & 2))
		var pose := maxi(still, moved) * 2 + archived
		for i in range(shot.guns.size()):
			var gun := shot.guns[i]
			if not (gun.arc & bears) and not (gun.wide and _wide_fixed_arc(angle, gun.weapon["arc"])): continue   # mirrors inReach (issue 1653 Swivel Arc Mounts)
			var score = shot.scores[i].get(pose)
			if score == null:
				var w := gun.weapon
				var aim_key := (shot.distance * 8 + cell.ground) * 4 + still * 2 + archived
				var hit = gun.hits.get(aim_key)
				if hit == null:
					hit = hitChance(v, w, t) / 100.0
					gun.hits[aim_key] = hit
				var damage_key := (_damage_span(w, shot.distance) * 8 + moved) * 4 + (cell.ground & 2) + int(shot.rear)
				var damage = gun.damage.get(damage_key)
				if damage == null:
					damage = dmgMult(v, w, t, shot.rear)
					gun.damage[damage_key] = damage
				# _expectedVs_raw from here
				var raw: float = damage * w["shots"] * hit
				var absorbed := _expected_absorbed(raw, gun.pierce, t["sh"][shot.quad], gun.ion)
				var hull := _expected_hull(raw, absorbed, gun.armor, shot.rear, shot.aim.brace_factor, shot.aim.guard_factor)
				score = hull + absorbed * gun.ion * 0.3
				if hull >= t["hp"]: score += 15.0 + t["maxHp"] * 0.1
				if jt(t.get("isSq")) and not jt(w.get("vsSq")): score *= 0.5
				if vet:
					if focus != null and is_same(t, focus): score *= 1.3
					if shot.rear: score *= 1.1
				shot.scores[i][pose] = score
			if score > best[gun.index]: best[gun.index] = score
	var tot := 0.0
	for value in best: tot += value
	return tot

func aiPickActivation(list: Array) -> Variant:
	if not aiVet() or list.size() < 2: return list[0]
	aiRefreshFocus(); var foes = alive("player"); var best = list[0]; var bv = -1e9
	var foc = B.get("aiFocus")
	eval_begin()
	for u in list:
		if jt(u.get("isSq")): continue
		var ready = readyList(u); var mx = 0.0
		for f in range(6):
			var vv = dup(u); vv["facing"] = f
			var o = evalOffenseVet(vv, ready, foes, foc)
			if o > mx: mx = o
		var reach = 0.0
		for t in foes:
			var d = hdist(u, t)
			for w in ready:
				if w["k"] != "flak" and d <= w["r"] + (u["speed"] if jt(u.get("speed")) else 2): reach = max(reach, w["dmg"] * w["shots"] * (1.3 if (foc != null and is_same(t, foc)) else 1.0))
		var val: float = mx + reach * 0.5 + evalThreat(u, foes) * 0.25 + (10.0 if u["hp"] < u["maxHp"] * 0.3 else 0.0)
		if val > bv: bv = val; best = u
	eval_end()
	return best
func evalThreat(v, foes: Array, positioning := false) -> float:
	var tot = 0.0
	for p in foes:
		if hdist(p, v) > 9: continue
		var weight := _ai_position_weight(p) if positioning else 1.0
		for w in p["weapons"]:
			if not _ai_threat_gun(p, w, weight): continue
			if hdist(p, v) > w["r"]: continue
			if not inArc(p, v, w["arc"]): continue
			var e = expectedVs(p, w, v); tot += (e.hull + e.shield * 0.2) * weight
	return tot + aiStormCost(v)   # issue 1160: ion storm drain
func aiPickPrimary(u, ws: Array, focus) -> Variant: # with target hysteresis: keep last activation's primary while it is worth AI_STICK of the best
	var pv = 0.0; var primary: Variant = null; var lastV = 0.0
	var last = u.get("aiLastT")
	if last != null and (jt(last.get("dead")) or last["side"] == u["side"]): last = null
	for t in alive("player"):
		var sh = 0.0; var hull = 0.0
		for w in ws:
			if not canFire(u, w, t): continue
			var e = expectedVs(u, w, t); sh += e.shield * 0.3; hull += e.hull
		if sh == 0.0 and hull == 0.0: continue
		var val: float = (min(hull, t["hp"]) + sh) * (0.6 if jt(t.get("isSq")) else 1.1) + ((25.0 + t["maxHp"] * 0.15) if hull >= t["hp"] else 0.0) + (10.0 if (focus != null and is_same(t, focus)) else 0.0) + (1.0 - float(t["hp"]) / t["maxHp"]) * 15.0 + hunterTargetBonus(u, t)
		if last != null and is_same(t, last): lastV = val
		if val > pv: pv = val; primary = t
	if last != null and lastV > 0 and lastV >= pv * TB.AI_STICK: primary = last
	if primary != null: u["aiLastT"] = primary
	return primary
func aiGunOrder(u, ws: Array, t) -> Array:
	var keys = []   # Map keyed by weapon identity: parallel array
	for w in ws:
		var v = -1.0
		if t != null and canFire(u, w, t):
			var e = expectedVs(u, w, t); v = JSM.jsround(e.shield / e.raw * 4.0) if e.raw > 0 else 0.0
		keys.append(v)
	var idx = []
	for i in range(ws.size()): idx.append(i)
	var cmp = func(a, b):
		var d: float = keys[b] - keys[a]
		return d if d != 0.0 else float(ws[b]["dmg"] * ws[b]["shots"] - ws[a]["dmg"] * ws[a]["shots"])
	JSM.ssort(idx, cmp)
	var o = []
	for i in idx: o.append(ws[i])
	return o
func aiVolley(u, live: Callable) -> Variant:
	var vet = aiVet(); var focus = B["aiFocus"] if (vet and B.get("aiFocus") != null and not jt(B["aiFocus"].get("dead"))) else null; var tried = []
	var fired = false
	for gi in range(u["weapons"].size()):
		if jt(B.get("over")): return null
		if jt(u.get("dead")): break
		var ws = []
		for w in u["weapons"]:
			if weaponReady(w) and w["k"] != "flak" and not JSM.has_same(tried, w): ws.append(w)
		if ws.size() == 0: break
		var primary = aiPickPrimary(u, ws, focus)
		var w = aiGunOrder(u, ws, primary)[0]; var wi = JSM.index_same(u["weapons"], w); tried.append(w)
		var bt: Variant = null; var bv = 0.0
		var taunt: Variant = null
		for p in alive("player"):
			if not jt(p.get("isSq")) and jt(g(p.get("fx"), "taunt")) and hdist(p, u) <= p["fx"]["taunt"]: taunt = p; break
		var sqblock = false
		if vet and primary != null and canFire(u, w, primary) and z0(w.get("vsSq")) > 1 and not jt(primary.get("isSq")):
			for s in alive("player"):
				if jt(s.get("isSq")) and canFire(u, w, s): sqblock = true
		if taunt != null and canFire(u, w, taunt):
			bt = taunt; bv = 1.0
		elif vet and primary != null and canFire(u, w, primary) and not sqblock:
			bt = primary; bv = 1.0
			if expectedVs(u, w, primary).hull >= primary["hp"] * 2:
				var other = false
				for x in ws:
					if not is_same(x, w) and canFire(u, x, primary) and expectedVs(u, x, primary).hull >= primary["hp"]: other = true; break
				if other:
					var av = 3.0
					for t in alive("player"):
						if is_same(t, primary) or not canFire(u, w, t): continue
						var e = expectedVs(u, w, t); var v: float = min(e.hull, t["hp"]) + e.shield * 0.3 + (20.0 if e.hull >= t["hp"] else 0.0)
						if v > av: av = v; bt = t
		else:
			for t in alive("player"):
				if not canFire(u, w, t): continue
				var e = expectedVs(u, w, t); var v: float = min(e.hull, t["hp"]) + e.shield * 0.3
				if e.hull >= t["hp"]: v += 20.0
				if not jt(t.get("isSq")): v *= 1.1
				if v > bv: bv = v; bt = t
		if bt != null and bv > 0.5:
			fireWeapon(u, wi, bt, {"called": aiCalledSec(u, w, bt)}); fired = true   # issue 2033: Veteran calls a section; Standard never does
			if not live.call(): return null
	return fired
# Steps to the nearest target around blocking terrain, by _hex_key. Read it with fieldDist.
func pathField(targets: Array) -> Dictionary:
	var D := {}
	var queue: Array[int] = []
	var steps: Array[Vector2i] = []
	for d in DIRS: steps.append(Vector2i(int(d[0]), int(d[1])))
	var memo := _memo_on()
	if memo: _sync_board()
	for t in targets:
		var id = _hex_key(t["q"], t["r"])
		if not D.has(id):
			D[id] = 0
			if id is int: queue.append(id)
	var i := 0
	while i < queue.size():
		var id := queue[i]; var next: int = D[id] + 1
		var q := (id >> 10) - 512; var r := (id & 1023) - 512
		for d in steps:
			var at := id + d.x * 1024 + d.y
			if D.has(at) or not onBoard(q + d.x, r + d.y) or blocks(_tc.get(at) if memo else terr(q + d.x, r + d.y)): continue
			D[at] = next; queue.append(at)
		i += 1
	return D
func fieldDist(D: Dictionary, v, fallback) -> float:
	var d = D.get(_hex_key(v["q"], v["r"]))
	return fallback + 6.0 if d == null else float(d)
func isFinalHoldRound() -> bool:
	if B == null or jt(B.get("over")): return false
	var o = B.get("obj")
	return o is Dictionary and o.get("type") == "defend" and int(B["round"]) >= int(o.get("rounds", 0)) and int(o.get("hp", 0)) > 0

# The player test policies share the rules for when a defensive order or ability is worth using.
func botShouldBrace(u) -> bool:
	var foes := alive("enemy" if u["side"] == "player" else "player")
	return canOrder(u, "brace") and evalThreat(u, foes) > maxf(10.0, u["hp"] * 0.5)

func botAbility(u, after_move: bool) -> Variant:
	if not canAbility(u): return null
	var ab: String = u["ab"]
	if (ab in ["ionpulse", "nova", "focus", "frenzy"]) != after_move: return null
	if not abilityUseful(u): return null
	if ab == "nova":   # the bot never hits its own ships (the player may: a mixed blast is legal and stays useful)
		var h = novaHex(u)
		return null if h == null else {"hex": h}
	return {}

# Issue 2463 (R490, RULEBOOK 2.10): the one answer to "would pressing this ship's ability do something now". The battle
# screen's auto end and its End ship step (battle.gd _nothing_left through battle_api ui_info "can_act"), the player test
# policies (botAbility) and the enemy AI's Focus fire and Blood frenzy all read it. canAbility already says when an
# ability is allowed at all and checks its own use for Reload, Regrow, Reclaim, Ion pulse, Blink, Launch and the
# post-fire moves of Evasive, Fold skip and Overburn. On top of that: Focus fire and Blood frenzy only boost guns, so a gun
# must be able to hit an enemy; a nova needs a marked hex with an enemy inside the blast (an ally in it too is the player's
# call: "Hits friends too"; only the bot's pick, novaHex, refuses that); Shield surge needs a shield below full or shields
# knocked offline (not burnt out: canAbility). A query only: it changes no battle state. The enemy AI gates every ability
# on it (aiAbilities, and aiUnit's nova) under its own tactical conditions, which already implied it.
func abilityUseful(u) -> bool:
	if not canAbility(u): return false
	var ab: String = u["ab"]
	if ab == "surge": return z0(u.get("shMax")) > 0 and (z0(u.get("shp")) < z0(u.get("shMax")) or (jt(u.get("st")) and z0(u["st"].get("shieldOff")) > 0))
	if ab in ["focus", "frenzy"]:
		var foes := alive("enemy" if u["side"] == "player" else "player")
		return u["weapons"].any(func(w): return foes.any(func(t): return canFire(u, w, t)))
	if ab == "nova":
		return not _nova_hits(u, alive("enemy" if u["side"] == "player" else "player")).is_empty()
	if ab == "overburn": return _overburnOpens(u)
	return true

# Overburn only adds movement and ram weight. Count a new destination, a shot unlocked by turning, or a new or stronger
# ram. In a rock box with no such gain, adding movement still does nothing. A query: the unit is restored.
func _overburnOpens(u, burn = null) -> bool:
	if burn != null:   # the shared search nearly always settles it: a hex past the normal movement
		var near := {}
		for st in burn.states:
			if st.cost <= u["mp"]: near[hexId(st.q, st.r)] = true
		var here := hexId(u["q"], u["r"])
		for st in burn.states:
			var hex := hexId(st.q, st.r)
			if hex != here and not near.has(hex): return true
	var before := _moveOptions(u)
	var keep := {"mp": u.get("mp"), "postMp": u.get("postMp"), "ramBoost": u.get("ramBoost")}
	if jt(u.get("postFire")): u["postMp"] = z0(u.get("postMp")) + 3
	u["mp"] = u["mp"] + 3; u["ramBoost"] = 1.5
	var grows := _moveOptions(u, before)
	for k in keep:
		if keep[k] == null: u.erase(k)
		else: u[k] = keep[k]
	return grows.has("_new")

# Destinations, ram impact, and shots the ship can reach by turning. Stop at the first gain when comparing to known options.
func _moveOptions(u, known = null) -> Dictionary:
	var o := {}
	for st in computeReach(u, true).states:
		if int(st.q) != int(u["q"]) or int(st.r) != int(u["r"]):
			var hk = hkey(st.q, st.r)
			o[hk] = true
			if known != null and not known.has(hk): o["_new"] = true; return o
	_pivotStates(u, func(x) -> bool:
		var ri = ramInfo(x)
		if ri != null:
			var rk := "ram:" + str(ri.t["id"])
			var e := ramRunEstimate(x, ri)
			var impact := float(e.dmg) + float(e.soak)
			o[rk] = maxf(impact, o.get(rk, 0.0))
			if known != null and (not known.has(rk) or impact > known[rk]): o["_new"] = true; return true
		var foes := alive("enemy" if x["side"] == "player" else "player")
		for i in x["weapons"].size():
			for t in foes:
				if not canFire(x, x["weapons"][i], t): continue
				var fk := "fire:%d:%s" % [i, t["id"]]
				o[fk] = true
				if known != null and not known.has(fk): o["_new"] = true; return true
		return false)
	return o

# the first nova hex whose blast takes an enemy and no ally, or null
func novaHex(u) -> Variant:
	var foes := alive("enemy" if u["side"] == "player" else "player")
	var allies := alive(u["side"])
	for h in _nova_hits(u, foes):
		if not allies.any(func(t): return hdist(t, h) <= 1): return h
	return null

# Issue 2463: true while the acting ship can still do something this activation: a move to another hex (post-fire moves
# and the admiral tree's move bonuses counted: computeReach is the one source), a gun that can hit an enemy, a useful
# ability (abilityUseful), a ram or an order (Brace). A turn in place counts only when it opens an action;
# a ship with only an idle turn left hands over (vetoable, docs/shots/f1 README). A query only
# (_pivotStates). The enemy asks it after its volley (aiAfterFire), so both sides share one answer (R490).
# Not the same as battle_api _done_raw, which is the rules' own end of an alternating activation (the browser twin's
# isDoneRaw, tied to the saved results): that one ends it with no move and no gun, before abilities or Brace are counted.
func canStillAct(u) -> bool:
	if u == null or jt(u.get("dead")): return false
	var origin := Vector2i(int(u.q), int(u.r))
	if _can_act_here(u, origin): return true
	if not canRotate(u): return false
	var found := [false]
	var first := [true]
	_pivotStates(u, func(x) -> bool:
		if first[0]: first[0] = false; return false  # the start was checked above
		found[0] = _can_act_here(x, origin)
		return found[0])
	return found[0]

func _can_act_here(u, origin: Vector2i) -> bool:
	if jt(u.get("exited")): return true
	if jt(u.get("dead")) or jt(u.get("treeOff")): return false
	if _fp2(u) and u["side"] == "player" and g(B.get("obj"), "type") == "break" and _in_breakthrough_exit(u): return true
	# A tree swap can move the ship as part of the turn itself.
	if Vector2i(int(u.q), int(u.r)) != origin: return true
	var foes := alive("enemy" if u["side"] == "player" else "player")
	for w in u["weapons"]:
		for t in foes:
			if canFire(u, w, t): return true
	if ramInfo(u) != null: return true
	for o in ORDERS:
		if canOrder(u, o): return true
	# A reachable other hex, even with zero movement if a tree bonus pays for it.
	for st in computeReach(u, true).states:
		if int(st.q) != int(u["q"]) or int(st.r) != int(u["r"]): return true
	return abilityUseful(u)

# Calls visit(x) once for each state the ship can reach by turning in place, the start included. With no admiral tree in
# play a turn only spends (spendTurn) and faces, so the search runs on the ship's own move fields and puts them back. With a
# tree, a turn can do more (treeAfterMove: a mirror turn, a swap with an ally), so each run of turns is played for real
# (_rotateUnit_raw) on a deep copy of the battle, with events, hooks and dice put back after (Codex round 6); visit(x) then
# sees that copy as the battle. A query only: the live battle is never changed.
const _PIVOT_KEYS := ["facing", "treeFreeTurn", "pivotUsed", "mp", "postMp", "stillMp", "turnsLeft"]
const _PIVOT_DEPTH := 6
# With no after-move effect in play (AFTER_MOVE_FX, the table treeAfterMove dispatches from) a turn in place only spends
# and faces, so the field search below is exact; only a tree that holds one pays for the played search (Codex rounds 9, 10).
func _turnsPlayTree() -> bool:
	if B.get("tree") == null or B["tree"].size() == 0: return false
	for fx in AFTER_MOVE_FX:
		if treeSkill(fx[0]) != null: return true
	return false
# visit(x) may return true to stop the search early (canStillAct stops at the first gun that bears).
func _pivotStates(u, visit: Callable) -> void:
	if _turnsPlayTree():
		_pivotStatesPlayed(u, visit)
		return
	var keep := {}
	for k in _PIVOT_KEYS: keep[k] = u.get(k)
	var seen := {}
	var queue: Array = [keep.duplicate()]
	while not queue.is_empty():
		var snap: Dictionary = queue.pop_back()
		var sk := str(snap)
		if seen.has(sk): continue
		seen[sk] = true
		for k in _PIVOT_KEYS:
			if snap[k] == null: u.erase(k)
			else: u[k] = snap[k]
		if visit.call(u): break
		var f := int(u["facing"])
		if not canRotate(u): continue
		for d in [1, 5]:
			for k in _PIVOT_KEYS:
				if snap[k] == null: u.erase(k)
				else: u[k] = snap[k]
			if not turnRoom(u, d): continue   # R497: each step of the run needs room for a two-hex ship's bow, from that step's facing
			spendTurn(u)
			u["facing"] = (f + int(d)) % 6
			var nxt := {}
			for k in _PIVOT_KEYS: nxt[k] = u.get(k)
			queue.append(nxt)
	for k in _PIVOT_KEYS:
		if keep[k] == null: u.erase(k)
		else: u[k] = keep[k]

const _STATE_KEY_SKIP := ["log", "treeStats", "fstat"]
# The battle as the rules see it: B without the log and the telemetry counters, as a shallow view (no copy of the units).
func _stateView() -> Dictionary:
	var v: Dictionary = B.duplicate(false)
	for k in _STATE_KEY_SKIP: v.erase(k)
	return v

# True when this view was seen before: a structural hash picks the bucket, then a real deep equality check confirms it, so
# a hash collision never merges two different states (Codex round 8: no text of the whole battle per replay).
func _seenState(seen: Dictionary, v: Dictionary) -> bool:
	var h := v.hash()
	var bucket: Array = seen.get(h, [])
	for o in bucket:
		if o == v: return true
	bucket.append(v)
	seen[h] = bucket
	return false

func _pivotStatesPlayed(u, visit: Callable) -> void:
	var live_b = B; var live_run = RUN; var live_cause := end_cause; var ev_on := events_on; var hk = hook_cb; var seed := rng.rng_s; var uid = UID
	events_on = false; hook_cb = null
	if live_run is Dictionary: RUN = live_run.duplicate(false); RUN.erase("timeline")
	var seen := {}
	# Each node holds its own copy of the battle with the dice and id counter it reached, so a turn is played once on a
	# copy of its parent instead of replaying the whole run from the live battle (Codex round 9: cost)
	var queue: Array = [[live_b.duplicate(true), seed, uid, 0]]
	while not queue.is_empty():
		var node: Array = queue.pop_back()
		B = node[0]; rng.rng_s = node[1]; UID = node[2]
		var x = _unitById(u["id"])
		if x == null: continue
		# Two runs are the same state only when the whole battle matches, every field of every unit and the battle's own
		# records alike (a tree effect can spend or set any of them, such as the mirror turn's treeMirrorUsed: Codex round
		# 7); only the log and the telemetry counters, which no rule reads, are left out. The hash picks a bucket, a real
		# equality check decides (round 8).
		if _seenState(seen, _stateView()): continue
		if visit.call(x): break
		if int(node[3]) >= _PIVOT_DEPTH or not canRotate(x): continue
		for d in [1, 5]:
			B = node[0].duplicate(true); rng.rng_s = node[1]; UID = node[2]
			var y = _unitById(u["id"])
			_rotateUnit_raw(y, d)
			queue.append([B, rng.rng_s, UID, int(node[3]) + 1])
		B = node[0]
	B = live_b; RUN = live_run; end_cause = live_cause; events_on = ev_on; hook_cb = hk; rng.rng_s = seed; UID = uid

func _unitById(id) -> Variant:
	for y in B["units"]:
		if y["id"] == id: return y
	return null

# Issues 2463 and 4181: abilityUseful stays the shared legality test. Spend a damage buff
# for at least two extra expected points on a ship, counting its hull only once.
func _ai_buff_volley(u, foes: Array) -> bool:
	var boosted := dup(u)
	boosted[u["ab"]] = true
	for t in foes:
		if jt(t.get("isSq")): continue
		var hull := 0.0
		var boosted_hull := 0.0
		var shield_gain := 0.0
		for w in u["weapons"]:
			if not canFire(u, w, t): continue
			var base := expectedVs(u, w, t)
			# The movement cache keys omit buffs.
			var buff := _expectedVs_raw(boosted, w, t)
			hull += base.hull
			boosted_hull += buff.hull
			shield_gain += buff.shield - base.shield
		if minf(t["hp"], boosted_hull) - minf(t["hp"], hull) + shield_gain >= 2.0: return true
	return false

func _ai_evasive(u, foes: Array) -> bool:
	var shooters := []
	for p in foes:
		if jt(B.get("alt")) and jt(p.get("activated")): continue
		if p["weapons"].any(func(w): return canFire(p, w, u)): shooters.append(p)
	# The ion storm is a position cost that evasion cannot prevent.
	return evalThreat(u, shooters) > aiStormCost(u)

func _ai_ram_burn(u, boosted, normal, ram) -> bool:
	if not _ai_would_ram(boosted, ram): return false
	if normal == null: return true
	var base := ramRunEstimate(u, normal)
	var hit := ramRunEstimate(boosted, ram)
	return base.dmg < normal.t["hp"] and (hit.dmg > base.dmg or hit.soak > base.soak)

# One reach search, with Overburn's movement added, answers all an Overburn ship asks: whether the burn opens a new hex, whether
# it opens a shot, and then where to move. With no admiral tree rule in play, its states that cost no more than the ship's
# own movement are the ship's normal reach, in the same order and with the same routes: a step never costs less than
# nothing, so every state on the way to them is one of them. That fails after firing (a separate budget), and when the ship
# has less movement than a slip or a reverse costs (a first step is cut to what is left), so those cases answer null and each
# question runs its own search.
const BURN_MP := 3
var _burn = null   # [ship, its movement before the burn, _reach_stamp, reach], from aiAbilities to aiUnit's move
func _burn_reach(u) -> Variant:
	var R := moveRules(u)
	_burn = null
	if not _memo_on() or u["side"] == "player" or jt(u.get("isSq")) or jt(u.get("postFire")): return null
	if R["slip"] < 1 or R["rev"] < 1 or u["mp"] < maxf(R["slip"], R["rev"]): return null
	var reach := computeReach(u, true, true, BURN_MP)
	_burn = [u, u["mp"], _reach_stamp(u), reach]
	return reach
# Everything but movement points that a reach search of an enemy ship reads. A ram, a death or a wreck in between changes it.
func _reach_stamp(u) -> Array:
	_sync_board()
	var stamp := [_ter_was, u.get("turnsLeft"), u.get("noTurn"), u.get("pivotUsed"), u.get("postFire")]
	for x in B["units"]: stamp.append_array([x["q"], x["r"], x.get("facing"), x["side"], x.get("dead"), x.get("treeOff")])
	return stamp
# The ship's reach for its move: the Overburn search again if nothing it read has changed, else a new one.
func _ai_move_reach(u) -> Dictionary:
	var kept = _burn
	_burn = null
	if kept == null or not is_same(kept[0], u): return computeReach(u, true, true)
	var burned: bool = u["mp"] == kept[1] + BURN_MP
	var stamp := _reach_stamp(u)
	if not (burned or u["mp"] == kept[1]) or not is_same(stamp[0], kept[2][0]) or stamp != kept[2]: return computeReach(u, true, true)
	var reach: Dictionary = kept[3]
	return reach if burned else {"states": reach.states.filter(func(st): return st.cost <= u["mp"]), "routes": reach.routes}

# What Overburn is worth before any search: true for a ram it makes better, false when a gun already bears, else null.
func _ai_burn_now(u, foes: Array) -> Variant:
	var boosted := dup(u)
	boosted["mp"] += BURN_MP
	boosted["ramBoost"] = 1.5
	if not _ai_runner(u) and not _ai_on_relay(u) and _ai_ram_burn(u, boosted, ramInfo(u), ramInfo(boosted)): return true
	for w in readyList(u):
		if w.k == "flak": continue
		for t in foes:
			if inReach(u, w, t): return false
	return null

# abilityUseful and _ai_overburn for a ship that may use Overburn. Both only ask, so the cheap answer can come first.
func _ai_burns(u, foes: Array) -> bool:
	if not _memo_on(): return abilityUseful(u) and _ai_overburn(u, foes)
	var now = _ai_burn_now(u, foes)
	if now == false: return false
	var burn = _burn_reach(u)
	return _overburnOpens(u, burn) and (now == true or _ai_burn_gains(u, foes, burn))

func _ai_overburn(u, foes: Array) -> bool:
	var now = _ai_burn_now(u, foes)
	return now if now != null else _ai_burn_gains(u, foes)

func _ai_burn_gains(u, foes: Array, burn = null) -> bool:
	var guns := readyList(u)
	# A normal move that already brings guns to bear saves the cooldown.
	# Compare the extra destinations with the normal ones in one reach search.
	var normal_dist := _mind(u, foes)
	var burn_dist := normal_dist
	var opens_shot := false
	var view := dup(u)
	for s in (computeReach(u, true, false, BURN_MP) if burn == null else burn).states:
		_update_state_view(view, s, u.get("hexMoved"), false)
		var extra: bool = s.cost > u["mp"]
		if extra: burn_dist = _mind(view, foes, burn_dist)
		else: normal_dist = _mind(view, foes, normal_dist)
		if extra and opens_shot: continue
		for w in guns:
			if w["k"] == "flak": continue
			for t in foes:
				if not inReach(view, w, t): continue
				if not extra: return false
				opens_shot = true
	return opens_shot or burn_dist < normal_dist

# Two full wings or a solid capital hit justify a charge.
const AI_NOVA_MIN := 24.0

# What a spinal blast on this hex is worth, fired from where u stands. Any ally in the blast rules it out.
func _ai_nova_value(u, h, units: Array) -> float:
	var value := 0.0
	for x in units:
		if hdist(x, h) > 1: continue
		if x["side"] == u["side"]: return 0.0
		var damage := novaDamage(u, x, h)
		var effective := minf(damage, x["hp"] + x["sh"][shieldQuad(x, u)])
		value += minf(12.0, effective) if jt(x.get("isSq")) else effective
	return value

func _ai_nova_hex(u) -> Variant:
	var units := alive()
	var best = null
	var best_value := 0.0
	for h in _nova_hits(u, units.filter(func(x): return x["side"] != u["side"])):
		var value := _ai_nova_value(u, h, units)
		if value > best_value:
			best_value = value
			best = h
	return best if best_value >= AI_NOVA_MIN else null

# Daybreak calls one shot at the end of its turn. A skipped activation never consumes it.
func daybreakBoss(u, cfg = null) -> bool:
	if str(u.get("tpl")) != "ascendant" or u.side != "enemy" or str(u.get("fac")) != "sunward" or not jt(u.get("boss")): return false
	if cfg == null: cfg = B.get("cfg", {})
	return str(cfg.get("kind")) == "boss" or str(cfg.get("fightGrade", "")) == "boss"

func _ally_blast(u, st) -> bool:
	return B.has("locked_blast") and u.side == "enemy" and hdist(posView(u, st.q, st.r, st.get("f")), B.locked_blast.center) <= 1

# Filter destinations only. Routes may cross the mark and trapped ships can still fight.
func _blast_safe_states(u, states: Array) -> Array:
	if not B.has("locked_blast") or u.side != "enemy": return states
	var safe := states.filter(func(st): return not _ally_blast(u, st))
	return states if safe.is_empty() else safe

func _cancel_blast(reason: String) -> void:
	var shot: Dictionary = B.locked_blast
	B.erase("locked_blast")
	shot.merge({"reason": reason, "round": B.round})
	if not B.get("blast_cancellations") is Array: B["blast_cancellations"] = []
	B["blast_cancellations"].append(shot)
	emit({"t": "blast_cancel", "unit": shot.shooter, "reason": reason})

func _fire_locked_blast(u) -> void:
	var shot: Dictionary = B.get("locked_blast", {})
	if shot.get("shooter") != u.id: return
	var arg := {"hex": shot.center}
	if u.get("ab") != "nova" or not canAbility(u) or not _novaHexOk(u, arg):
		_cancel_blast("invalid_aim")
		return
	for ally in alive("enemy"):
		if hdist(ally, shot.center) <= 1:
			_cancel_blast("wing" if jt(ally.get("isSq")) else "escort")
			return
	B.erase("locked_blast")
	useAbility(u, arg)   # Even an empty hex spends the shell.

func aiAbilities(u, live: Callable, mode) -> bool:
	var foes = alive("player")
	if foes.size() == 0 or jt(u.get("dead")): return live.call()
	var pre: bool = mode == "pre"; var aim: bool = mode == "aim"
	var nearF: Variant = null
	for f in foes:
		if jt(f.get("isSq")): continue
		if nearF == null or hdist(u, f) < hdist(u, nearF): nearF = f
	if pre and u.get("ab") == "surge" and abilityUseful(u) and nearF != null and hdist(u, nearF) <= 8 and float(z0(u.get("shp"))) < float(u["shMax"]) * 0.5:
		useAbility(u)
		if not live.call(): return false
	if aim and u.get("ab") in ["focus", "frenzy"] and abilityUseful(u) and _ai_buff_volley(u, foes): useAbility(u)
	if u.get("ab") == "phase" and abilityUseful(u):   # issue 1649: Fold skip once committed, or early when hurt
		var fgo = false
		if pre:
			if u["hp"] < u["maxHp"] * 0.5:
				for f in foes:
					if hdist(u, f) <= 5: fgo = true; break
		elif aim: fgo = foldThreat(u, foes)
		if fgo: useAbility(u)
	if pre and u.get("ab") == "evasive" and abilityUseful(u) and _ai_evasive(u, foes): useAbility(u)
	if u.get("ab") == "reload" and abilityUseful(u):
		var go = false
		if pre:
			for f in foes:
				if not jt(f.get("isSq")) and hdist(u, f) <= 6 + (u["speed"] if jt(u.get("speed")) else 2): go = true; break
		elif aim:
			for w in u["weapons"]:
				if w["k"] == "torp" and eqn(w.get("off"), 0) and not weaponReady(w):
					for f in foes:
						if not jt(f.get("isSq")) and inReach(u, w, f): go = true; break
				if go: break
		if go:
			useAbility(u)
			if not live.call(): return false
	if pre and u.get("ab") == "regrow" and abilityUseful(u) and u["hp"] < u["maxHp"] * 0.6: useAbility(u)
	if (pre or (aim and z0(u.get("hexMoved")) > 0)) and u.get("ab") == "reclaim" and abilityUseful(u):
		var any = false
		for x in alive("enemy"):
			if (aim and jt(x.get("burning"))) or jt(x.get("pyre")): continue
			if not jt(x.get("isSq")) and hdist(x, u) <= 3 and x["hp"] < x["maxHp"] * 0.6: any = true; break
		if any: useAbility(u)
	# Issue 1447: judge the real R246 pools (shp), not the four per-side catches (about 2.35 x the pool), and also check from the
	# committed destination before firing, so a ship that moves into range 4 pulses that turn.
	if (pre or aim) and u.get("ab") == "ionpulse" and abilityUseful(u):
		var tot = 0.0
		for t in foes:
			if not jt(t.get("isSq")) and hdist(t, u) <= 4:
				tot += float(z0(t.get("shp"))) if z0(t.get("shMax")) > 0 else 10.0
		if tot >= 30: useAbility(u)
	if pre and u.get("ab") == "overburn" and nearF != null and canAbility(u) and _ai_burns(u, caps("player")): useAbility(u)
	if u.get("ab") == "blink" and abilityUseful(u) and nearF != null:
		var go = false
		if pre:
			if u["hp"] < u["maxHp"] * 0.35 and evalThreat(u, foes) > u["hp"] * 0.3: go = true
			else:
				var any = false
				for w in u["weapons"]:
					if not weaponReady(w): continue
					for f in foes:
						if hdist(u, f) <= w["r"] + (u["speed"] if jt(u.get("speed")) else 2):
							any = true; break
					if any: break
				go = not any
		else: go = mode == "escape" and u["hp"] < u["maxHp"] * 0.35 and evalThreat(u, foes) > u["hp"] * 0.3
		if go:
			useAbility(u)
			if not live.call(): return false
	return live.call()
# Issue 2463 (R490, Board on PR 2470): after its volley the enemy asks the one shared question, canStillAct, before it looks
# for a ram, a Glasswright fade or an escape ability; what it then does stays its own tactics.
func aiAfterFire(u, live: Callable, runner) -> bool:
	if not jt(u.get("dead")) and not canStillAct(u): return not jt(B.get("over"))
	# Issue 4049 Package 3A: an enemy on the relay ring keeps the point it just contested (no post-volley fade, blink or ram)
	if u["side"] == "enemy" and not jt(u.get("isSq")) and not jt(u.get("dead")) and _ai_on_relay(u):
		return live.call() and not jt(B.get("over"))
	if not jt(u.get("isSq")) and not jt(runner) and not jt(u.get("dead")): tacticRam(u)
	if jt(B.get("over")) or jt(u.get("dead")) or not live.call(): return false
	if not jt(u.get("isSq")) and not jt(runner) and canFade(u):
		fadeMove(u)
		if jt(B.get("over")) or jt(u.get("dead")) or not live.call(): return false
	return aiAbilities(u, live, "escape") and not jt(B.get("over"))
# Check at the committed firing position, or after a volley with no shots.
func aiShouldBrace(u, afterVolley := false) -> bool:
	if not canOrder(u, "brace"): return false
	var foes = alive("player")
	if afterVolley: return u["hp"] < u["maxHp"] * 0.5 and evalThreat(u, foes) > 10
	if not aiVet() or jt(u["t"].get("boss")) or u["hp"] >= u["maxHp"] * 0.7: return false
	var threat = evalThreat(u, foes)
	return threat > u["hp"] * 0.45 and evalOffense(u, readyList(u), foes) < threat * 0.35
class AiApproach:
	var bow_guns := []
	var bow_targets := []
	var nova_centres := []
	var nova_units := []   # every ship but the mover, whose old hex empties before it fires
	var lanes := {}
	var spacing_occ := {}

func _ai_approach(u, ready: Array, pff: Array, runner: bool) -> AiApproach:
	var plan := AiApproach.new()
	for w in ready:
		if w.arc == "F" and (w.k == "lance" or w.id in ["nlance", "htorp", "hbattery", "hturbo"]):
			plan.bow_guns.append(w)
	var nova_ready: bool = u.get("ab") == "nova" and canAbility(u)
	if nova_ready or not plan.bow_guns.is_empty():
		if nova_ready: plan.nova_units = alive().filter(func(x): return not is_same(x, u))
		for t in pff:
			if not jt(t.get("pflag")) and not jt(t.get("boss")) and z0(t.t.get("cp")) < 3: continue
			if not plan.bow_guns.is_empty(): plan.bow_targets.append(t)
			if nova_ready: plan.nova_centres.append_array(footOf(t))
	if not runner:
		for ally in caps(u.side):
			if is_same(ally, u) or not _fp2(ally): continue
			var exits := _ai_bow_exits(ally)
			for i in range(exits.size()):
				var key := hexId(exits[i].q, exits[i].r)
				plan.lanes[key] = maxf(plan.lanes.get(key, 0.0), 4.0 if i == 0 else 2.0)
	if _fp2(u): plan.spacing_occ = occMap()
	return plan

# Issue 4189: a small preference among reachable poses. Never stack the
# bonus per gun or per target. A spinal blast needs a safe centre, too.
func _ai_bow_score(v, plan: AiApproach) -> float:
	var best := 0.0
	for t in plan.bow_targets:
		var angle := absf(relAng(v, t))
		if angle > 60.5: continue
		for w in plan.bow_guns:
			if hdist(v, t) <= w.opt and inReach(v, w, t):
				best = maxf(best, 3.0 - angle / 30.0)
				break
	for h in plan.nova_centres:
		var d := hdist(v, h)
		if d < 3 or d > 9 or not inArc(v, h, "F"): continue
		var aim := 5.0 - absf(relAng(v, h)) / 30.0
		# The struck shield side depends on the firing hex, so each pose values its own shot.
		if aim > best and _ai_nova_value(v, h, plan.nova_units) >= AI_NOVA_MIN: best = aim
	return best

# The three hexes a two-hex ship's bow can enter next, straight or
# pivoting one facing either way. The pivot and current bow already fit.
func _ai_bow_exits(v) -> Array:
	var exits := []
	for turn in [0, -1, 1]:
		var d = DIRS[posmod(int(v.facing) + turn, 6)]
		var steps := 2 if turn == 0 else 1
		exits.append({"q": v.q + d[0] * steps, "r": v.r + d[1] * steps})
	return exits

# _ai_bow_score, reading what the hex already settles. A bow gun's arc is the forward arc, so at an angle inside it the rest of
# inReach does not depend on the facing.
func _ai_bow_cell(v, plan: AiApproach, cell: AiCell) -> void:
	for t in plan.bow_targets:
		var d := hdist(v, t)
		if d < 1 or treeDeepBlocks(v, t) or quietBlocks(v, t): continue
		if plan.bow_guns.any(func(w): return d <= w.opt and d <= w["r"]) and los(v, t): cell.bow_aims.append(angTo(v, t))
	for h in plan.nova_centres:
		var d := hdist(v, h)
		if d < 3 or d > 9: continue
		cell.nova_aims.append(angTo(v, h)); cell.nova_hexes.append(h)
	cell.nova_worth.resize(cell.nova_hexes.size())
func _ai_bow_score_at(v, plan: AiApproach, cell: AiCell) -> float:
	var best := 0.0; var facing := float(v["facing"])
	for bearing in cell.bow_aims:
		var angle := absf(_relative_bearing(bearing, facing))
		if angle <= 60.5: best = maxf(best, 3.0 - angle / 30.0)
	for i in range(cell.nova_aims.size()):
		var angle := absf(_relative_bearing(cell.nova_aims[i], facing))
		var aim := 5.0 - angle / 30.0
		if angle > 60.5 or not (aim > best): continue
		if cell.nova_worth[i] == 0: cell.nova_worth[i] = 1 if _ai_nova_value(v, cell.nova_hexes[i], plan.nova_units) >= AI_NOVA_MIN else 2
		if cell.nova_worth[i] == 1: best = aim
	return best

func _ai_spacing_cost(v, occ: Dictionary, lanes: Dictionary) -> float:
	var cost := 0.0
	if _fp2(v):
		var open := 0
		for h in _ai_bow_exits(v):
			if canEnd(v, h.q, h.r, occ): open += 1
		if open == 0: cost = 6.0
		elif open == 1: cost = 2.0
	if not lanes.is_empty():
		for h in footOf(v):
			cost = maxf(cost, lanes.get(hexId(h.q, h.r), 0.0))
	return cost

# What every pose on one hex shares while a move is chosen (for a two-hex ship, one hex and facing).
class AiCell:
	var near := 0.0         # nearest foe
	var relay := false
	var flat := 0.0         # the sum of spacing, range_cost, escort and last
	var spacing := 0.0
	var range_cost := 0.0   # for standing off the range its doctrine wants
	var walk := -1.0        # for the way to a target, once a pose with no shot asks
	var push := 0.0         # the same for a boss pressing forward
	var escort := PackedFloat64Array()   # score terms for staying by the flagship
	var last := PackedFloat64Array()     # score terms added last: the sync net, the objective, the gravity well
	var bow_aims := PackedFloat64Array()
	var nova_aims := PackedFloat64Array()
	var nova_hexes := []
	var nova_worth := PackedByteArray()  # 0 not asked, 1 worth it, 2 not

func aiUnit(u) -> void:
	if jt(u.get("isSq")):
		if not jt(B.get("over")) and not jt(u.get("dead")) and u["side"] == "enemy": sqAct(u)
		return
	if jt(u.get("dead")): return   # issue 4696: before a wreck can use up The First Throat Opens
	# H17 The First Throat Opens: in Alternating mode the enemy's paired activation after the flagship is skipped once
	if u["side"] == "enemy" and treeSkill("firstThroat") != null and B.get("alt") != false and B.get("tr") != null and not jt(B["tr"].get("firstThroatUsed")):
		var fg = null
		for x in B["units"]:
			if jt(x.get("pflag")) and not jt(x.get("dead")): fg = x; break
		if fg != null and jt(fg.get("activated")):
			if daybreakBoss(u) and not B.has("locked_blast"): u["noNovaTarget"] = true
			B["tr"]["firstThroatUsed"] = 1; treeFx(fg, "firstThroat", "one more throat opens"); return
	if u["side"] == "enemy" and not jt(B.get("cmdEUsed")) and B.get("cmdENext") != null:
		bossCmdFire()
		if jt(B.get("over")) or jt(u.get("dead")): return
	var live = liveFrom(u)
	if jt(B.get("over")) or jt(u.get("dead")) or u["side"] != "enemy": return
	u["_calledUsed"] = false
	B["aiActive"] = u
	_burn = null
	if not live.call(): return
	var daybreak := daybreakBoss(u)
	if daybreak:
		_fire_locked_blast(u)
		if not live.call() or jt(B.get("over")): return
	var foes = alive("player")
	if foes.size() == 0: return
	if not aiAbilities(u, live, "pre"): return
	var runner := _ai_runner(u)
	var may_ram := not runner and not _ai_on_relay(u)
	if may_ram: tacticRam(u)
	if jt(B.get("over")) or jt(u.get("dead")) or not live.call(): return
	var ready = readyList(u)
	eval_begin()   # to eval_end below nothing moves, fires or draws a die
	var reach := _ai_move_reach(u)
	var states := _blast_safe_states(u, reach.states)
	var minR = INF
	for w in ready:
		if w["k"] != "flak": minR = min(minR, w["opt"])
	var unloaded = false
	if minR == INF:
		for w in u["weapons"]:
			if w["k"] != "flak":
				unloaded = true; break
	var best: Variant = null; var bestScore = -1e9
	var pff = []
	for f in foes:
		if not jt(f.get("isSq")) or jt(u.get("isSq")): pff.append(f)
	var PF: Variant = pathField(pff) if unloaded else null   # else built by the first pose with no shot
	var startDist = fieldDist(PF, u, _mind(u, pff, 99)) if unloaded else 0.0
	var vet = aiVet(); var focus = aiRefreshFocus() if vet else null
	var cliff = 25.0 + 3.0 * (clampf(z0(u["t"].get("cp")), 1.0, 7.0) - 3.0)
	var flE: Variant = null; var escO = []; var escIn = 0
	var obj = B.get("obj")
	if vet and jt(obj) and obj.type == "flagship" and not jt(u.get("flagship")):
		for x in B["units"]:
			if jt(x.get("flagship")) and not jt(x.get("dead")) and x["side"] == "enemy": flE = x; break
	if flE != null:
		for x in caps("enemy"):
			if not is_same(x, u) and not is_same(x, flE) and not jt(x.get("transport")): escO.append(x)
		for x in escO:
			if hdist(x, flE) <= 3: escIn += 1
	var prof = hunterProf(u, FACTION_AI[u["fac"]] if jt(FACTION_AI.get(u["fac"])) else FACTION_AI["sunward"])
	var tw: float = 0.0
	# Issue 4049 Package 3A: in rounds 1 and 2 a boss presses forward (less weight on threat, a pull toward your fleet)
	var pkg3a_push: bool = jt(u.get("boss")) and int(B["round"]) <= 2
	if not states.is_empty():
		tw = (0.65 if vet and jt(u.get("flagship")) else aiHurtW(u, prof)) * prof["tw"]   # issue 1160: the hurt curve at both levels
		if pkg3a_push: tw *= 0.75
	var score_range := jt(prof.get("range"))
	var ram_budget = aiRamLeft(u, ready, u.mp) if may_ram else 0
	var score_ram: bool = ram_budget >= 2 and _mind(u, pff) <= u.mp + 1 + int(_fp2(u))
	var ram_weight := float(prof.get("rs", 0.1))
	var best_ram := false
	var rear_w: float = float(z0(prof.get("rear")))
	var formation_weight := 2.0 if vet else 1.2
	var hunter_formation_weight := 2.0 if jt(u.get("hunter")) and jt(B.get("hunterLine")) else 1.0
	var threat_guns: Array[AiThreatSource] = []
	if vet: threat_guns = _ai_threat_guns(foes, u)
	var threat_cells := {}
	var offense_cells := {}
	var offense_best := PackedFloat64Array()
	offense_best.resize(ready.size())
	var move_rules := moveRules(u)
	var burn_evade := jt(g(u.get("fx"), "burnEv"))
	var line_evade := jt(g(u.get("fx"), "lineEv"))
	var damage_motion := 1 if treeSkill("inheritedAim") != null else 0
	if jt(g(u.get("fx"), "stillPct")) or jt(g(u.get("fx"), "momPct")) or jt(move_rules["rake"]): damage_motion = 4
	var offense_off_bow := treeSkill("silentArchive") != null and cmdActive("player", "hunt")
	var two := _fp2(u)   # R497: a two-hex hull reaches from both hexes, so its facing is part of the cell
	var candidate = dup(u)
	var start_moved = u.get("hexMoved")
	# Issue 4161: no ship moves until the best state is picked, so these two hold for every candidate
	var obj_pre: AiObjPrep = null if states.is_empty() else _aiObjPrep(u)
	var ram_occ: Variant = unitMap() if score_ram and not states.is_empty() else null
	var approach := _ai_approach(u, ready, pff, runner)
	var cells := {}   # AiCell by hex
	var hub = syncAnchor(u["side"]) if u.get("fac") == "meridian" and not jt(u.get("anchor")) else null   # syncPull, with the net's centre looked up once
	var hub_reach = syncR(u["side"]) if hub != null else 0
	var offense_plan: Array[AiOffenseTarget] = []
	if _evc: offense_plan = _ai_offense_plan(u, ready, foes)
	# Scored in two passes. Threat is the dearest term and can only lower a score, so the first pass works out everything else
	# and the second finishes the poses best first, dropping one that already trails before its threat is known. The pick is
	# the one a single pass in order makes: the highest score and, on a tie, the earliest pose.
	var offs := PackedFloat64Array()
	var bows := PackedFloat64Array()
	var rams := PackedFloat64Array()
	var rears := PackedFloat64Array()
	var tops := PackedFloat64Array()   # the score with no threat
	var order := PackedInt64Array()
	var homes: Array[AiCell] = []
	var has_bow: bool = not approach.bow_targets.is_empty() or not approach.nova_centres.is_empty()
	var has_spacing: bool = not approach.spacing_occ.is_empty() or not approach.lanes.is_empty()
	var walks := not is_same(u, B.get("mapTrialQuarry"))
	var moved0 = z0(start_moved)
	for s in states:
		candidate["q"] = s.q; candidate["r"] = s.r; candidate["facing"] = s.f; candidate["hexMoved"] = moved0 + s.move_hexes   # _update_state_view
		var cell_key := hexId(s.q, s.r) * 8 + (int(s.f) if two else 0)
		var off := 0.0
		if _evc:
			off = _ai_offense(candidate, offense_plan, offense_cells, cell_key, offense_best, damage_motion, offense_off_bow, vet, focus)
		else:
			off = evalOffenseVet(candidate, ready, foes, focus) if vet else evalOffense(candidate, ready, foes)
		var cell: AiCell = cells.get(cell_key)
		if cell == null:
			cell = AiCell.new()
			if _evc: cells[cell_key] = cell
			if has_spacing: cell.spacing = _ai_spacing_cost(candidate, approach.spacing_occ, approach.lanes)
			cell.near = _mind(candidate, pff, 99)
			if score_range: cell.range_cost = (max(0, prof["range"] - cell.near) if prof["range"] > 0 else max(0, cell.near + prof["range"])) * prof["rw"]
			cell.relay = score_ram and _ai_on_relay(candidate)
			if flE != null:
				var dv = hdist(candidate, flE); cell.escort.append(-(max(0, dv - 3) * (0.6 if escIn >= 2 else 2.0)))
				if dv <= 3:
					for x in escO:
						if hdist(x, candidate) == 1: cell.escort.append(-1.0)
			if hub != null: cell.last.append(-(max(0, hdist(candidate, hub) - hub_reach) * formation_weight * hunter_formation_weight))
			cell.last.append(aiObjScore(u, candidate, obj_pre)); cell.last.append(aiWellScore(u, candidate))
			if has_bow and _evc: _ai_bow_cell(candidate, approach, cell)
			cell.flat = -cell.spacing - cell.range_cost
			for term in cell.escort: cell.flat += term
			for term in cell.last: cell.flat += term
		var top: float = off + cell.flat - s.cost * 0.05
		if has_bow:
			var bow := _ai_bow_score_at(candidate, approach, cell) if _evc else _ai_bow_score(candidate, approach)
			bows.append(bow); top += bow
		if score_ram:
			var ram_damage := 0.0
			if u.mp - s.cost >= 2 and not cell.relay: ram_damage = ramSetup(candidate, u, min(ram_budget, u.mp - s.cost), ram_occ)
			rams.append(ram_damage); top += ram_damage * ram_weight
		if rear_w != 0.0:   # issue 1160: a persona with the rear flag (Cunning) works round to your flanks
			var rear := aiRearScore(candidate, ready, foes) * rear_w
			rears.append(rear); top += rear
		if walks and (off <= 0 or unloaded):
			if cell.walk < 0.0:
				if PF == null: PF = pathField(pff)
				var nd := fieldDist(PF, candidate, cell.near)
				cell.walk = max(0, startDist - nd if unloaded else nd - minR) * 4.0
				if pkg3a_push and not unloaded: cell.push = nd * 1.5
			top -= cell.walk + cell.push
		order.append(int(-top * 1024.0) * 1048576 + offs.size())
		offs.append(off); tops.append(top); homes.append(cell)
	var drop: bool = _evc and tw >= 0.0
	if drop: order.sort()
	var best_i := -1
	for packed in order:
		var i := packed & 1048575
		if drop and tops[i] + 0.000001 < bestScore: continue   # the margin is far above any rounding between the two sums
		var s: Dictionary = states[i]
		_update_state_view(candidate, s, start_moved, false)
		var threat = evalThreatVet(candidate, threat_guns, threat_cells, move_rules, burn_evade, line_evade) if vet else evalThreat(candidate, foes, true)
		# The one order of addition: the last digits decide ties.
		var cell := homes[i]
		var score: float = offs[i] - threat * tw
		if vet and threat >= u["hp"]: score -= cliff
		if has_bow and threat < u.hp: score += bows[i]
		score -= cell.spacing
		score -= cell.range_cost
		if score_ram: score += rams[i] * ram_weight
		if rear_w != 0.0: score += rears[i]
		for term in cell.escort: score += term
		if walks and (offs[i] <= 0 or unloaded):
			score -= cell.walk
			score -= cell.push
		score -= s.cost * 0.05
		for term in cell.last: score += term
		if score > bestScore or (score == bestScore and i < best_i):
			bestScore = score; best_i = i
	if best_i >= 0: best = states[best_i]; best_ram = score_ram and rams[best_i] > 0
	eval_end()
	var vctx = {"started": false, "result": null, "brace": false}
	if best != null and (best.move_hexes > 0 or best.t > 0):
		var midFire: bool = not best_ram and not runner and not (u.get("ab") == "nova" and canAbility(u))
		var mopts: Variant = null
		if midFire:
			var on_late = func():
				if aiShouldBrace(u):
					vctx.brace = true; return
				vctx.started = true
				if not aiAbilities(u, live, "aim") or jt(u.get("dead")):
					vctx.result = null; return
				vctx.result = aiVolley(u, live)
			mopts = {"onLate": on_late}
		moveUnit(u, resolveReachRoute(reach, best), mopts)
		if not live.call() or jt(B.get("over")): return
		# Resolve movement reactions first, then recheck the actual lane before firing.
		if best_ram and not _ai_on_relay(u):
			tacticRam(u)
			if not live.call() or jt(B.get("over")): return
	if vctx.brace:
		if not jt(u.get("dead")): giveOrder(u, "brace")
		B["aiActive"] = null; u["activated"] = true; return
	var fired = vctx.result
	if not vctx.started:
		if not daybreak and u.get("ab") == "nova" and abilityUseful(u):
			var bh = _ai_nova_hex(u)
			if bh != null:
				useAbility(u, {"hex": bh})
				if not live.call(): return
		if not live.call(): return
		if aiShouldBrace(u):
			giveOrder(u, "brace"); B["aiActive"] = null; u["activated"] = true; return
		if not aiAbilities(u, live, "aim"): return
		fired = aiVolley(u, live)
	if fired == null or not live.call() or jt(B.get("over")): return
	if not aiAfterFire(u, live, runner): return
	if not jt(fired) and aiShouldBrace(u, true): giveOrder(u, "brace")
	if daybreak and live.call() and not jt(B.get("over")) and u.get("ab") == "nova" and u.abCd <= 1:
		var center = null if jt(u.get("braced")) else _ai_nova_hex(u)
		u["noNovaTarget"] = center == null
		if center != null:
			B["locked_blast"] = {"center": center, "shooter": u.id, "due_round": int(B.round) + 1}
	B["aiActive"] = null; u["activated"] = true
