extends SceneTree
## Issues 4525, 4595 and 4942 (Refs 4366): the 30 rows of RELIC_CARDS as a card shows them (reward_card.gd relic(): the mark, one or
## two pills, the short line and the hover), as the Sunward Crusade and as the Chorus.
##   1 to 5.   The rows are the 30 relics, each with a mark of its own that draws, no two marks draw alike, and only the
##             Scrap rig wears the crate.
##   6 to 9.   A short line is blank, a label of 1 to 4 words with no full stop, or one sentence, and never over 6 words.
##             Every number on a card stands in the rule text and is the number the game uses: most are read from the
##             relic's own effect, the rest are played on the real rules. A cost is on a pill of its own, in the cost tone.
##   10 to 12. The Chorus never reads "credits", the hover is the rule and then one flavour sentence, and no text has a long
##             dash or a semicolon.
## Then eighteen planted faults that must each be caught.
## Run: godot --headless --path godot --script res://campaign/test/relic_cards_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const COUNT := 30
const CRATE := "salvage"
const KIT := ["salvage", "perk"]   # drawn by t3_kit.gd with canvas calls. Nothing draws headless, so these two have no pixels to compare
const MAX_WORDS := 6     # RULEBOOK 9.20
const LABEL_WORDS := 4   # 9.21: a longer line is a sentence and ends in a full stop
const MAX_CHARS := 48
const CARD_PX := 28       # the size a card draws a mark at
const MIN_APART := 0.03   # mean alpha difference, as in reward_marks_check.gd: the closest real pair there is 0.07
const COSTS := {"coolant": "-%s%% hull per use", "ledger2": "-%s%% battle pay"}   # the pill that says what the relic takes, with its live number
const DASHES := [0x2014, 0x2013, 0x2212]   # em dash, en dash, true minus

var fails := 0
var api: API
var R
var C: Campaign
var live := {}      # relic -> every number its card prints, in order, from the relic's effect or from play
var pictures := {}  # mark -> its picture at CARD_PX, or null when it draws nothing
var apart := {}     # "mark mark" -> how far apart the two pictures are


func _initialize() -> void:
	GUARD.arm(self, "relic_cards_check", 120.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok: fails += 1


func _run() -> void:
	api = API.new()
	C = Campaign.new()
	var err: String = api.load_rules() + C.load_tables()
	check(err == "", "both sealed tables load " + err)
	if err == "":
		C.fixed_clock = true
		C.persist_on = false
		R = api.R
		live = _live_numbers()
		check(live.size() == COUNT, "every relic has its live numbers (%s)" % live)
		for run: Array in [["vex", "sunward"], ["matriarch", "chorus"]]:
			_new_run(run[0], run[1])
			var bad := _faults(C.RELIC_CARDS)
			check(bad.is_empty(), "all %d relic cards are whole and true for %s (faults: %s)" % [C.RELIC_CARDS.size(), run[1], bad])
		_chorus_words()
		# The card says "Second at Power 1", whenever the first one was given and however strong it was.
		for given: Array in [[1, 1.0], [2, 2.0], [3, 3.0]]:
			var powers := _commands(given[0])
			check(powers == [given[1], 1.0], "a Command in round %d is Power %d, and the Reserve Signal Key's in the next round is Power 1 %s" % [given[0], given[1], powers])
		_planted()
	StaticCaches.clear_all()
	print("%s: relic cards check (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


func _new_run(admiral: String, fac: String) -> void:
	C.META = C.migrateMeta(C.defaultMeta())
	C.seed_rng(4525)
	C.newRun(admiral, fac)


# ---------------------------------------------------------------- the rows
# The card's hover. The twelve newer relics already have it as relicText.
func _hover(r: String) -> String:
	return C.relicDesc(r) + "\n" + C.relicFlavour(r)


# Everything wrong with a table for the run's faction, one line each: "<what> <relic>: <detail>".
func _faults(cards: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var whole: Dictionary = C.RELIC_CARDS
	C.RELIC_CARDS = cards
	for r: String in cards:
		if not C.RELICS.has(r): out.append("extra " + r)
	if C.RELICS.size() != COUNT: out.append("count: %d relics" % C.RELICS.size())
	var worn := {}
	for r: String in C.RELICS:
		if not cards.has(r):
			out.append("missing " + r)
			continue
		if not cards[r].has_all(["icon", "fig", "short"]):
			out.append("field %s: needs a mark, a figure and a line" % r)
			continue
		for field: String in cards[r]:
			if not field in ["icon", "fig", "tone", "fig2", "tone2", "short", "fl"]: out.append("field %s: %s" % [r, field])
		var icon: String = C.relicIcon(r)
		if worn.has(icon): out.append("repeated mark %s: %s, as %s" % [r, icon, worn[icon]])
		if (icon == CRATE) != (r == "salvage"): out.append("crate %s: %s" % [r, icon])
		if not _draws(icon): out.append("mark %s: '%s' draws nothing" % [r, icon])
		for other: String in worn:
			if other != icon and _alike(icon, other): out.append("same picture %s: %s, as %s" % [r, icon, other])
		worn[icon] = r
		out.append_array(_word_faults(r))
	C.RELIC_CARDS = whole
	return out


func _word_faults(r: String) -> Array[String]:
	var out: Array[String] = []
	var face := RewardCard.relic(C, r)
	var figs: Array = face["pills"].map(func(p): return p["text"])
	var short: String = face["short"]
	var desc: String = C.relicDesc(r)
	var flavour: String = C.relicFlavour(r)
	var words := short.split(" ", false).size()
	if words > MAX_WORDS or short.length() > MAX_CHARS or (words > LABEL_WORDS and not short.ends_with(".")):
		out.append("length %s: %d words, %d characters '%s'" % [r, words, short.length(), short])
	# A pill sets its number and then what the number moves.
	for fig: String in figs:
		if fig.split(" ", false).size() < 2: out.append("figure %s: '%s' names nothing" % [r, fig])
	var said: Array[String] = []
	for m in RegEx.create_from_string("[0-9]+(\\.[0-9]+)?").search_all(" ".join(figs) + " " + short):
		said.append(m.get_string())
		if RegEx.create_from_string("(?<![0-9.])" + m.get_string().replace(".", "\\.") + "(?!\\.?[0-9])").search(desc) == null:
			out.append("number %s: %s is not in '%s'" % [r, m.get_string(), desc])
	var want: Array[String] = []
	for v in live.get(r, []): want.append(_num(v))
	if said != want: out.append("live %s: the card says %s, the game %s" % [r, said, want])
	var takes: Array = face["pills"].filter(func(p): return p["tone"] == &"bad").map(func(p): return p["text"])
	if takes != ([COSTS[r] % want.back()] if COSTS.has(r) else []): out.append("cost %s: %s" % [r, takes])
	var hover := _hover(r)
	if C.jt(C.RELICS[r].get("fl")) and (hover != C.relicText(r) or C.RELIC_CARDS[r].has("fl")): out.append("hover %s: '%s'" % [r, hover])
	if not hover.begins_with(desc + "\n") or flavour.contains("\n") or RegEx.create_from_string("^[A-Z][^.!?]*[.!?]$").search(flavour) == null:
		out.append("flavour %s: '%s'" % [r, flavour])
	if C.RUN["fac"] == "chorus" and (" ".join(figs) + short + hover).to_lower().contains("credit"): out.append("credits %s: %s '%s' '%s'" % [r, figs, short, hover])
	for text: String in figs + [short, flavour]:
		if text.contains(";") or DASHES.any(func(code: int) -> bool: return text.contains(String.chr(code))): out.append("dash %s: '%s'" % [r, text])
	return out


func _num(v: float) -> String:
	return str(snappedf(v, 0.01)).trim_suffix(".0")


func _chorus_words() -> void:
	var rig := func() -> Array: return RewardCard.relic(C, "salvage")["pills"].map(func(p): return p["text"])
	check(rig.call() == ["+15 biomass", "+8% carapace"], "the Chorus are paid in biomass and regrow carapace %s" % [rig.call()])
	C.RUN = null
	check(rig.call() == ["+15 credits", "+8% hull"], "with no run the cards read in credits and hull %s" % [rig.call()])


# ---------------------------------------------------------------- the marks
# The mark as the card draws it. One of the kit's own two, or a KEEL picture with something on it.
func _draws(icon: String) -> bool:
	if not pictures.has(icon):
		var mark := RewardCard.mark(icon, 1.0, Color.WHITE)
		pictures[icon] = null
		if mark is TextureRect and mark.texture != null and mark.texture.get_width() > 1 and mark.texture.get_height() > 1:
			var img: Image = mark.texture.get_image().duplicate()   # headless get_image() returns the cached image itself
			img.clear_mipmaps()
			img.resize(CARD_PX, CARD_PX, Image.INTERPOLATE_LANCZOS)
			if not img.is_invisible(): pictures[icon] = img
		mark.free()
	return KIT.has(icon) or pictures[icon] != null


func _alike(a: String, b: String) -> bool:
	if pictures.get(a) == null or pictures.get(b) == null: return false
	var pair := a + " " + b
	if not apart.has(pair):
		var total := 0.0
		for y in CARD_PX:
			for x in CARD_PX:
				total += absf(pictures[a].get_pixel(x, y).a - pictures[b].get_pixel(x, y).a)
		apart[pair] = total / float(CARD_PX * CARD_PX)
	return apart[pair] < MIN_APART


# ---------------------------------------------------------------- the numbers the game uses
# Your first ship at (8, 8) with the rest behind it, and the enemies far off. No terrain and no wings.
func _battle(relics: Array, fleet: Array = ["warden"], enemies := 1) -> Array:
	var foes: Array = []
	for _i in enemies: foes.append("h_picket")
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "sunward", "fleet": fleet, "fac": "meridian", "enemies": foes,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "relics": relics})
	R.B["terrain"] = {}
	var sides := [[], []]
	for u in R.B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true
		else: sides[0 if u["side"] == "player" else 1].append(u)
	for i in sides[0].size(): sides[0][i]["q"] = 8 - 3 * i; sides[0][i]["r"] = 8
	for i in sides[1].size(): sides[1][i]["q"] = 18; sides[1][i]["r"] = 4 + 3 * i
	return sides


func _live_numbers() -> Dictionary:
	var run := func(r: String, k: String, times := 1.0) -> float: return float(C.RELICS[r]["run"][k]) * times
	var fx := func(r: String, k: String, times := 1.0) -> float: return float(C.RELICS[r]["fx"][k]) * times
	var kills := _kill_bonus()
	var crit := _crits()
	var slip := _slip()
	var pay := _pay()
	var dark := _dark()
	# In the order a card says them: its pills, then its line.
	return {
		"martyr": [run.call("martyr", "avenge", 100.0)],
		"cogitator": [_first_shot()],
		"lattice": [fx.call("lattice", "spill", 100.0)],
		"spore": [fx.call("spore", "hullRegen")],
		"phylactery": [_restart()],
		"ledger": [run.call("ledger", "credPct", 100.0)],
		"compass": [fx.call("compass", "turns"), fx.call("compass", "momCrit"), crit["hexes"]],
		"banner": [kills[0], kills[3]],
		"salvage": pay,
		"coils": [crit["coils"], crit["plain"]],
		"logbook": [run.call("logbook", "xpPct", 100.0)],
		"armourweave": [fx.call("armourweave", "armor", 100.0), fx.call("armourweave", "bracePlus", 100.0)],
		"gunnery": [run.call("gunnery", "gunnery", 100.0)],
		"afterburn": [run.call("afterburn", "afterburn")],
		"flankmark": [run.call("flankmark", "flankmark", 100.0)],
		"spotter": [run.call("spotter", "spotter", 100.0)],
		"lastlight": [run.call("lastlight", "lastlight", 100.0), _standard_burns()],
		"coolant": [_cooldown([]) - _cooldown(["coolant"]), run.call("coolant", "coolant", 100.0)],
		"spare": [run.call("spare", "spare"), _commands(1)[1]],
		"ledger2": [_command_points(), run.call("ledger2", "credPct", -100.0)],
		"ram": [run.call("ram", "ramCharter", 100.0)],
		"mirror": [run.call("mirror", "mirror", 100.0)],
		"beacon": slip,
		"quiet": dark,
		"b_daybreak": [run.call("b_daybreak", "bossVolley", 100.0), run.call("b_daybreak", "bossCmd")],
		"b_mandate": [run.call("b_mandate", "bossCp"), fx.call("b_mandate", "aim")],
		"b_claim": [fx.call("b_claim", "speed"), run.call("b_claim", "claimSurge")],
		"b_maw": [fx.call("b_maw", "hullRegenPct", 100.0), run.call("b_maw", "mawFeed", 100.0)],
		"b_unfinished": [run.call("b_unfinished", "prismPierce", 100.0), fx.call("b_unfinished", "crit")],
		"b_unsetting": [run.call("b_unsetting", "foldOpen"), fx.call("b_unsetting", "cdMod")],
	}


# Founders' rangefinder: the chance the first attack shows.
func _first_shot() -> float:
	var sides := _battle(["cogitator"])
	return R._hitChance_raw(sides[0][0], sides[0][0]["weapons"][0], sides[1][0])


# Backup frame: the hull the first lost ship restarts with, in percent. 0 when a second ship restarts too.
func _restart() -> float:
	var ships: Array = _battle(["phylactery"], ["penitent", "warden"])[0]
	for ship in ships:
		ship["maxHp"] = 1000
		R.killUnit(ship, null)
	return float(ships[0]["hp"]) / 10.0 if R.jt(ships[1].get("dead")) and not R.jt(ships[0].get("dead")) else 0.0


# Captured war banner: the damage added after 1, 2, 3 and 4 kills, in percent.
func _kill_bonus() -> Array:
	var sides := _battle(["banner"], ["warden"], 6)
	var ship = sides[0][0]
	var foe = sides[1][5]
	var before: float = R.dmgMult(ship, ship["weapons"][0], foe, false)
	var out := []
	for i in 4:
		R.killUnit(sides[1][i], ship)
		out.append((R.dmgMult(ship, ship["weapons"][0], foe, false) / before - 1.0) * 100.0)
	return out


# What one hit takes off a bare, very large hull.
func _hit(relics: Array, setup: Callable) -> float:
	var sides := _battle(relics)
	var gun = sides[0][0]
	var foe = sides[1][0]
	foe["maxHp"] = 1000000; foe["hp"] = 1000000; foe["shp"] = 0; foe["shMax"] = 0
	R.syncShields(foe)
	gun["crit"] = -1000   # never a critical hit, unless setup says so
	setup.call(gun)
	R.applyHit(gun, gun["weapons"][0], foe, 10000.0, 0)
	return 1000000.0 - float(foe["hp"])


# Critical damage with and without the coils, and how many hexes the compass asks for.
func _crits() -> Dictionary:
	var sure := func(gun): gun["crit"] = 1000
	var never := func(_gun): pass
	var out := {"plain": _hit([], sure) / _hit([], never), "coils": _hit(["coils"], sure) / _hit(["coils"], never), "hexes": 0}
	for hexes in range(1, 7):
		var moved := func(gun):
			gun["hexMoved"] = hexes
			gun["fx"]["momCrit"] = float(gun["fx"]["momCrit"]) * 1000.0   # the compass's own +10, made certain
		if _hit(["compass"], moved) > _hit(["compass"], never) * 1.4:
			out["hexes"] = hexes
			break
	return out


# Scrap rig: what one win adds against the same win without it, in pay and in percent of hull.
func _pay() -> Array:
	var got := []
	for relics: Array in [[], ["salvage"]]:
		_new_run("vex", "sunward")
		C.RUN["relics"] = relics.duplicate()
		var ship: Dictionary = C.RUN["fleet"][0]
		var full := float(C.derive(ship)["maxHp"])
		ship["hp"] = C.jsround(full * 0.4)
		var node: Dictionary = C.RUN["map"]["cols"][0][0]
		node["type"] = "battle"
		node["rw"] = {"k": "cred"}
		C.RUN["curNode"] = node["id"]
		var purse := float(C.RUN["credits"])
		C.rewardFlow({"cfg": {"kind": "battle", "col": 0, "node": node["id"]}, "kills": 0, "rounds": 1, "lost": [], "xp": [], "wrecks": [], "prizes": []})
		got.append([float(C.RUN["credits"]) - purse, float(ship["hp"]) / full * 100.0])
	return [got[1][0] - got[0][0], roundf(got[1][1] - got[0][1])]


# Burning Standard: the flagship lights it below this percent of hull.
func _standard_burns() -> float:
	for percent in range(100, -1, -1):
		var flag = _battle(["lastlight"], ["penitent", "warden"])[0][0] if percent == 100 else R.B["units"].filter(func(u): return R.jt(u.get("pflag")))[0]
		flag["pflag"] = true; flag["maxHp"] = 100; flag["hp"] = percent
		R.lastLightCheck(flag)
		if R.jt(R.B.get("lastlight")): return percent + 1.0
	return 0.0


func _cooldown(relics: Array) -> float:
	return R.abilityCd(_battle(relics)[0][0])


# Reserve Signal Key: the Power the first Command shows in this round, and the second one a round later.
func _commands(first_round: int) -> Array:
	_battle(["spare"])
	R.B["round"] = first_round
	var first: float = R.cmdTier() + 1.0
	if not R.useCommand("player"): return [first, -1.0]
	R.B["round"] = first_round + 1
	return [first, R.cmdTier() + 1.0 if R.canCommand("player") else -1.0]


# Black Fleet Ledger: the command points it adds.
func _command_points() -> float:
	_new_run("vex", "sunward")
	var before: float = C.commandCap()
	C.addRelic("ledger2")
	return C.commandCap() - before


# Jump-Slip Beacon: extra movement and extra turns in round 1, and the last round that has any.
func _slip() -> Array:
	var got := []
	for relics: Array in [[], ["beacon"]]:
		var ship = _battle(relics)[0][0]
		var rounds := []
		for n in [1, 2, 3]:
			R.B["round"] = n
			R.startSideTurn("player")
			rounds.append([float(ship["mp"]), float(ship["turnsLeft"])])
		got.append(rounds)
	var last := 0
	for n in 3:
		if got[1][n] != got[0][n]: last = n + 1
	return [got[1][0][0] - got[0][0][0], got[1][0][1] - got[0][0][1], last]


# Cold-Hull Dampener: the nearest an enemy can stand and not target you, and the last round that holds.
func _dark() -> Array:
	var sides := _battle(["quiet"])
	var ship = sides[0][0]
	var foe = sides[1][0]
	foe["r"] = ship["r"]
	var nearest := 0
	var last := 0
	for n in [1, 2, 3]:
		R.B["round"] = n
		for gap in range(9, 0, -1):
			foe["q"] = ship["q"] + gap
			if R.hdist(foe, ship) != gap or not R.quietBlocks(foe, ship): continue
			if n == 1: nearest = gap
			last = n
	return [nearest, last]


# ---------------------------------------------------------------- the check can fail
func _planted() -> void:
	# [what goes wrong, the fault it must raise, how to break a copy of the table, the admiral and faction that see it]
	var crusade := ["vex", "sunward"]
	Icons._glyphs["mark"] = Icons.glyph("surge")   # no two names draw one picture today, so make a twin of the Jump-Slip Beacon's
	for plant: Array in [
		["a dropped row", "missing quiet", func(t): t.erase("quiet"), crusade],
		["a row for nothing", "extra nope", func(t): t["nope"] = t["ram"], crusade],
		["a row with no figure", "field spore", func(t): t["spore"].erase("fig"), crusade],
		["two relics with one mark", "repeated mark coils", func(t): t["coils"]["icon"] = "focus", crusade],
		["one picture under two names", "same picture quiet", func(t): t["quiet"]["icon"] = "mark", crusade],
		["a mark that does not exist", "mark mirror", func(t): t["mirror"]["icon"] = "mirrored", crusade],
		["a second crate", "crate martyr", func(t): t["martyr"]["icon"] = "salvage", crusade],
		["a figure off by one", "live gunnery", func(t): t["gunnery"]["fig"] = "+16% damage", crusade],
		["a second Command with no Power", "live spare", func(t): t["spare"]["short"] = "Give a second, weaker Command.", crusade],
		["a second figure off by one", "live armourweave", func(t): t["armourweave"]["fig2"] = "+11% brace block", crusade],
		["a 7-word line", "length ram", func(t): t["ram"]["short"] = "Your rams hit harder with no recoil.", crusade],
		["a 5-word line with no full stop", "length spore", func(t): t["spore"]["short"] = "Your ships repair each turn", crusade],
		["a hidden cost", "cost coolant", func(t): t["coolant"].erase("fig2"), crusade],
		["a cost in the gain tone", "cost ledger2", func(t): t["ledger2"].erase("tone2"), crusade],
		["credits for the Chorus", "credits ledger", func(t): t["ledger"]["short"] = "More credits from battles you win.", ["matriarch", "chorus"]],
		["two flavour sentences", "flavour martyr", func(t): t["martyr"]["fl"] = "They work harder. They remember.", crusade],
		["a semicolon", "dash ram", func(t): t["ram"]["short"] = "Your rams; no recoil.", crusade],
		["a long dash", "dash banner", func(t): t["banner"]["fl"] = "Let them come %s all of them." % String.chr(0x2014), crusade],
	]:
		_new_run(plant[3][0], plant[3][1])
		var copy: Dictionary = C.RELIC_CARDS.duplicate(true)
		plant[2].call(copy)
		Engine.print_error_messages = false   # an unknown mark warns, as it should
		var got := _faults(copy)
		Engine.print_error_messages = true
		check(got.any(func(line: String) -> bool: return line.begins_with(plant[1])), "%s is caught (%s)" % [plant[0], got])
