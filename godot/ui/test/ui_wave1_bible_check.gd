extends SceneTree
## Issue 4595 (Refs 4366), UI-BIBLE-LOCK-1 Wave 1: the 102 reward cards (Ryan's pick 1A) and the Sector Briefing (pick 2A).
##   1. Words: every card's pills and line are plain ASCII with one or two pills in the kit's tones, a line of six words or
##      fewer, and none of the words the bible retired.
##   2. Truth: real battle maps are generated and played. A wreck or a rock mass that a map starts with blocks fire and
##      movement. The only wreck a ship can cross is one left by a ship destroyed in battle (a small ship leaves none). It
##      and a loose asteroid cost the price the briefing prints (nothing for a ship with a fold drive, in any fleet), and no
##      ship ends its move on either. The gate fleet's hover says every clause of FAC_RULES that an enemy has, and how many
##      Eclipse ships return.
##   3. Cards: all 102 faces, a protocol at all four rarities, at three windows by three UI scales. The digit stands in the
##      left gutter before the mark, the words follow, the pills end the card, and no two pieces of a card touch. The cards
##      of a real offer stand as tall as its tallest.
##   4. Briefing: the six gate fleets with every condition, none at all, and every region, at the same nine sizes. Its rows
##      are pills with the rule on a hover the keys can reach, no piece touches another or leaves the frame, and the Enemy
##      Dossier moves neither the frame nor its own button.
##   5. Nothing is left behind: no orphan node, and no error in the log.
## Planted faults prove that each part can fail.
## Run: godot --headless --path godot --script res://ui/test/ui_wave1_bible_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")
const RewardFace := preload("res://ui/campaign/reward_face.gd")
const Briefing := preload("res://ui/campaign/sector_briefing.gd")
const ExplainChip := preload("res://ui/campaign/explain_chip.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const WINDOWS := [Vector2i(1024, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.15, 1.3]
const FACES := 47 * 4 + 14 + 17 + 24
const MAX_WORDS := 6
const RETIRED := ["squadron", "accuracy", "armour", "of pool", "the rest repair", "hex reach", "transit repairs", "jump complete", "clear lanes"]
const WRECKS := "Map wrecks block fire and movement. Only ships destroyed in battle leave wrecks you can cross."
const MAP_SEEDS := 24
# What FAC_RULES says of each faction, clause by clause, and the gate hover's words for it. "" is a bonus only a player earns.
const GATE_FACTS := {
	"sunward": [["After moving 2 or more hexes, flank guns deal 45% more damage.", "Flank guns deal 45% more damage after moving 2 or more hexes."],
		["Brace covers one adjacent ally facing the same way.", "A ship that Braces covers 1 adjacent ally facing the same way."]],
	"hullbreakers": [["Heavy rams hit harder with less recoil.", "Rams hit harder and take less recoil."], ["Rocket salvos replace torpedoes.", "Rocket salvos replace torpedoes"],
		["No lances.", "They have no lances."], ["Win with wrecks for +20 cr.", ""], ["Tow hulls up to 2 CP.", ""]],
	"glasswrights": [["Shields refill at turn start if the ship was not struck since its last turn.", "Shields refill at the start of a turn if the ship was not hit since its last one."],
		["If struck, only normal regen.", "A ship that was hit gets only its normal recharge."],
		["Ships can slip after firing (1 hex after a bonus for not moving)", "Ships can still move after firing (1 hex if holding still earned a bonus)"], [", but cannot Brace.", ", but cannot Brace."]],
	"eclipse": [["An eligible fallen ship reassembles next round with 35% hull", "1 fallen ship returns the next round at 35% hull, or 2 when the flagship has 6 or more escorts."],
		[", but never the flagship.", "The flagship never returns."], ["Eclipse hulls have no shields.", "They have no shields."],
		["Fold drives pass through ships, rocks and wrecks at no extra cost.", "Fold drives cross ships, loose asteroids and battle wrecks at no extra cost."]],
	"chorus": [["Living bio-ships regrow carapace each round", "Ships regrow hull each round."], [", and ship kills let the killer and nearby allies regrow more.", "A ship kill lets the killer and its nearby allies regrow more."],
		["Their bio-hulls have no shields.", "They have no shields."]],
	"meridian": [["Ships within 3 hexes of their command ship gain aim and damage against targets another synced ship fired on this round.",
			"Ships within 3 hexes of the command ship gain aim and damage against a target another of them fired on this round."],
		["They can also back away for 1 movement instead of 2.", "Backing away costs them 1 movement instead of 2."],
		["Lose the command ship and sync is gone for the battle.", "Destroy the command ship and the sync is gone for the battle."]],
}


# Every error the engine or a script prints while the check runs. The placeholder hulls stand in for art a headless checkout
# does not hold.
class Errors extends Logger:
	var _lock := Mutex.new()
	var seen := PackedStringArray()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		var said := rationale if rationale != "" else code
		if error_type == ERROR_TYPE_WARNING or said.contains("placeholder hull"): return
		_lock.lock()
		seen.append("%s (%s:%d)" % [said, file, line])
		_lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


var errors := Errors.new()
var C: Campaign
var ui: CampaignUI
var story: Story
var checks := 0
var fails := 0


func _init() -> void:
	Guard.arm(self, "ui_wave1_bible_check", 240.0)
	OS.add_logger(errors)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n: await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "":
		printerr("FAIL: " + err)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.arcs_on = true
	_check_words()
	_check_maps()
	_check_gate_rules()
	var orphans := _orphans()
	ui = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	story = Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(C)
	await _resize(WINDOWS[1], 1.0)
	await _check_planted_cards()
	await _check_planted_offer()
	await _check_planted_briefings()
	for i in WINDOWS.size() * SCALES.size():
		var window: Vector2i = WINDOWS[i / SCALES.size()]
		var scale: float = SCALES[i % SCALES.size()]
		await _resize(window, scale)
		var tag := "at %dx%d, %.2f" % [window.x, window.y, scale]
		await _check_cards(tag)
		await _check_offer(tag)
		await _check_briefings(tag, i)
	C.modal_d = null
	ui.queue_free()
	story.queue_free()
	await _frames()
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	check(_orphans() <= orphans, "no orphan node is left behind (%d, was %d)" % [_orphans(), orphans])
	OS.remove_logger(errors)
	check(errors.seen.is_empty(), "nothing went wrong in the log (%s)" % [errors.seen])
	print("%s: UI bible, Wave 1: %d of %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails, checks])
	quit(1 if fails > 0 else 0)


func _orphans() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _resize(window: Vector2i, scale: float) -> void:
	root.size = window
	UiScale.set_player(scale)
	ui._rescale()
	await _frames()


func _new_run(fac: String) -> void:
	var admiral: String = C.ADMIRALS.keys().filter(func(a): return str(C.ADMIRALS[a].get("fac", "")) == fac)[0]
	C.META = C.defaultMeta()
	C.META["admirals"][admiral] = true
	C.META["opts"]["playtestAll"] = false
	C.modal_d = null
	C.seed_rng(4595)
	C.newRun(admiral, fac)
	C.modal_d = null


func _shown(top: Node, called := "*", kind := "Control") -> Array:
	return top.find_children(called, kind, true, false).filter(func(n): return n.is_visible_in_tree() and not n.is_queued_for_deletion())


func _pills(top: Node) -> Array:
	return _shown(top, "*", "PanelContainer").filter(func(p): return p.has_meta("t3_e3_pill"))


func _says(node: Node) -> String:
	return " ".join(_shown(node, "*", "Label").map(func(l): return l.text))


func _called(c: Control) -> String:
	return "\"%s\"" % (c.text if c is Label else _says(c)) if c is Label or c.has_meta("t3_e3_pill") else str(c.name)


# ---------------------------------------------------------------- 1: words

# Every reward: [its name here, its face], a protocol at all four rarities.
func _faces() -> Array:
	var out := []
	for id: String in C.BOONS:
		for r in C.RARITY.size(): out.append(["%s %s" % [C.RARITY[r]["n"], id], RewardFace.of(C, "boon", id, r)])
	for id: String in C.PERKS: out.append([id, RewardFace.of(C, "perk", id)])
	for id: String in C.MODULES: out.append([id, RewardFace.of(C, "refit", id)])
	for id: String in C.RELICS: out.append([id, RewardCard.relic(C, id)])
	return out


# What is wrong with a face's words.
func _word_faults(face: Dictionary) -> Array:
	var out := []
	var pills: Array = face["pills"]
	if not pills.size() in [1, 2]: out.append("%d pills" % pills.size())
	for text: String in pills.map(func(p): return p["text"]) + [face["short"]]:
		for i in text.length():
			if text.unicode_at(i) < 32 or text.unicode_at(i) > 126: out.append("\"%s\" is not plain ASCII" % text)
		if RETIRED.any(func(w): return text.containsn(w)): out.append("\"%s\" has a retired word" % text)
		if text.split(" ", false).size() > MAX_WORDS: out.append("\"%s\" is over %d words" % [text, MAX_WORDS])
	for p: Dictionary in pills:
		if not T3.PILL_TONES.has(p["tone"]): out.append("\"%s\" has the tone %s" % [p["text"], p["tone"]])
		if p["text"].ends_with("."): out.append("\"%s\" is a label with a full stop" % p["text"])
		if (p["tone"] == &"money") != ["credits", "battle pay", "biomass"].any(func(w): return p["text"].begins_with("+") and p["text"].ends_with(w)): out.append("\"%s\" is not in money's colour, or should not be" % p["text"])
	return out


func _check_words() -> void:
	var faces := _faces()
	check(faces.size() == FACES and C.RELICS.size() == 24 and C.BOONS.size() == 47 and C.PERKS.size() == 14 and C.MODULES.size() == 17, "102 rewards, %d faces" % faces.size())
	for row: Array in faces: check(_word_faults(row[1]).is_empty(), "%s: %s" % [row[0], _word_faults(row[1])])
	check(str(C.REWARD_DEF["relic"]) == "Lasts this run", "the Vault says how long salvage lasts (\"%s\")" % str(C.REWARD_DEF["relic"]))
	var good: Dictionary = faces[0][1]
	for plant: Array in [[{"short": "When a ship dies, the rest repair."}, "retired"], [{"short": "Ships fight on \u2014 always."}, "ASCII"], [{"short": "a b c d e f g"}, "over"], [{"pills": []}, "0 pills"],
			[{"pills": [{"text": "+15 credits", "tone": &"good"}]}, "money's colour"], [{"pills": [{"text": "+5 aim", "tone": &"ember"}]}, "the tone ember"]]:
		check(_word_faults(good.merged(plant[0], true)).any(func(f): return f.contains(plant[1])), "planted: %s is caught (%s)" % [plant[0], _word_faults(good.merged(plant[0], true))])


# ---------------------------------------------------------------- 2: truth

func _battle(api: API, map: String, seed_n: int, fac := "sunward", ship := "penitent") -> void:
	api.new_battle_scenario({"seed": seed_n, "admiral": C.ADMIRALS.keys().filter(func(a): return str(C.ADMIRALS[a].get("fac", "")) == fac)[0], "fac_player": fac, "fleet": [ship],
		"fac": "meridian", "enemies": ["h_picket", "h_picket"], "obj": "rout", "shape": "open", "map": map, "dep": "line", "kind": "battle", "sector": 2})


# The hexes a map starts with a solid mass on, as [kind, q, r].
func _masses(R) -> Array:
	var out := []
	for hole: Dictionary in R.B["map"]["holes"]:
		for cell: Array in hole["cells"]: out.append([hole["kind"], cell[0], cell[1]])
	return out


# Every mass that a shot or a ship could pass.
func _open_masses(R) -> Array:
	return _masses(R).filter(func(m): return R.onBoard(m[1], m[2]) or not R.sightBlocked(m[1], m[2]))


# What it costs a ship to stand two hexes ahead with this on the hex between, and whether it can end its move there.
func _crossing(api: API, fac: String, ship: String, kind) -> Array:
	_battle(api, "open", 7, fac, ship)
	var R = api.R
	var u: Dictionary = R.B["units"].filter(func(x): return x["side"] == "player")[0]
	for x in R.B["units"]: x.merge({"q": 14, "r": 2} if x["side"] == "enemy" else {"q": 6, "r": 8, "facing": 0}, true)
	R.B["terrain"] = {}
	var step: Array = R.DIRS[0]
	var mid := Vector2i(6 + int(step[0]), 8 + int(step[1]))
	if kind != null: R.B["terrain"][R.hkey(mid.x, mid.y)] = kind
	R._ter_was = null
	R.B["activeUnit"] = null
	var states: Array = R.computeReach(u).states
	var over: Array = states.filter(func(s): return int(s.q) == mid.x + int(step[0]) and int(s.r) == mid.y + int(step[1]) and int(s.f) == 0).map(func(s): return float(s.cost))
	return [over.min() if not over.is_empty() else INF, states.any(func(s): return int(s.q) == mid.x and int(s.r) == mid.y), R.sightBlocked(mid.x, mid.y)]


func _check_maps() -> void:
	var api := API.new()
	var err: String = api.load_rules()
	check(err == "", "the rules load " + err)
	if err != "": return
	var R = api.R
	var kinds := {}
	for map: String in ["graveyard", "belt", "station", "planet"]:
		for seed_n in range(1, MAP_SEEDS + 1):
			_battle(api, map, seed_n)
			var open := _open_masses(R)
			for mass: Array in _masses(R): kinds["%s: %s" % [map, mass[0]]] = true
			if not open.is_empty(): check(false, "%s %d: a solid mass can be passed (%s)" % [map, seed_n, open[0]])
			var crossable: Array = R.B["terrain"].values()
			if map == "graveyard" and crossable.has("hulk"): check(false, "graveyard %d starts with a wreck that can be crossed" % seed_n)
	check(kinds.has("graveyard: hulk"), "a wreck field's masses are wrecks, and %d maps of each kind let nothing through them (%s)" % [MAP_SEEDS, kinds.keys()])
	check(kinds.has("belt: asteroid"), "and a belt can hold a solid mass of asteroids")
	# Planted: the same maps with their masses opened up.
	_battle(api, "graveyard", 1)
	var mass: Array = _masses(R)[0]
	R.SOLID.erase(R.hkey(mass[1], mass[2]))
	R._ter_was = null
	check(not _open_masses(R).is_empty(), "planted: a wreck a shot can pass is caught")
	# A ship destroyed in battle leaves the wreck that can be crossed.
	for size: float in [1.0, 0.5]:
		_battle(api, "open", 7)
		R.B["terrain"] = {}
		var foe: Dictionary = R.B["units"].filter(func(x): return x["side"] == "enemy")[0]
		foe["size"] = size
		R.killUnit(foe, R.B["units"].filter(func(x): return x["side"] == "player")[0])
		check(R.B["terrain"].values() == (["hulk"] if size == 1.0 else []) and (size < 1.0 or R.terr(foe["q"], foe["r"]) == "hulk"), "a ship of size %.1f destroyed in battle leaves %s (%s)" % [size, "a wreck" if size == 1.0 else "nothing", R.B["terrain"]])
	for fac: String in C.RUN_FACTIONS:
		var ship: String = C.FACTIONS[fac]["roster"][0]
		var clear := _crossing(api, fac, ship, null)
		var price := 0.0 if float(C.TB["MOVE_RULES"][fac].get("over", 1)) == 0.0 else 1.0
		for kind: String in ["rock", "hulk"]:
			var got := _crossing(api, fac, ship, kind)
			check(got == [clear[0] + price, false, true], "%s crosses a %s for %d extra, cannot stop on it, and cannot shoot through it (%s, clear %s)" % [fac, kind, price, got, clear])
	# The drive is the ship's own: a captured ship crosses at its own maker's price in any fleet, and each hover says so.
	for ship: Array in [["sunward", "d_scythe", 0.0, Briefing.HAZARDS["belt"], "costs 1 extra movement, or none with an Eclipse fold drive."],
			["eclipse", "penitent", 1.0, Briefing.FOLD_BELT, "A captured ship without one pays 1 extra movement."]]:
		var open := _crossing(api, ship[0], ship[1], null)
		var rock := _crossing(api, ship[0], ship[1], "rock")
		check(rock[0] == open[0] + ship[2] and ship[3]["rule"].contains(ship[4]), "a captured %s in a %s fleet crosses a rock for %d extra, and the hover says so (%s, clear %s)" % [ship[1], ship[0], ship[2], rock, open])
	check(str(Briefing.HAZARDS["belt"]["pills"][1][1]) == "+1 movement to cross" and str(Briefing.FOLD_BELT["pills"][1][1]) == "Free to cross", "the briefing prints those prices")
	check(Briefing.HAZARDS["graveyard"]["pills"].map(func(p): return p[1]) == ["Blocks fire", "Blocks movement"] and Briefing.HAZARDS["graveyard"]["rule"] == WRECKS, "and says that map wrecks are solid")


# The clauses of a faction's rule that GATE_FACTS does not hold.
func _unsaid(rule: String, facts: Array) -> String:
	for fact: Array in facts:
		if not rule.contains(fact[0]): return "\"%s\" is not its rule" % fact[0]
		rule = rule.replace(fact[0], "")
	return rule.strip_edges()


# How many Eclipse ships come back when a gate fleet with this many escorts is destroyed ship by ship.
func _returns(api: API, escorts: int) -> Array:
	var foes: Array = range(escorts).map(func(_i): return "d_scythe") + ["d_boss"]
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "sunward", "fleet": ["penitent"], "fac": "eclipse", "enemies": foes,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 2})
	var R = api.R
	var own: Dictionary = R.B["units"].filter(func(x): return x["side"] == "player")[0]
	var fleet: Array = R.B["units"].filter(func(x): return x["side"] == "enemy" and not R.jt(x.get("isSq")))
	for x: Dictionary in fleet: R.killUnit(x, own)
	return [fleet.size() - 1, fleet.filter(func(x): return x.get("riseAt") != null).map(func(x): return x["t"]["n"])]


func _check_gate_rules() -> void:
	for fac: String in C.TB["FAC_RULES"]:
		var left := _unsaid(C.TB["FAC_RULES"][fac]["d"], GATE_FACTS.get(fac, []))
		check(left == "", "every clause of %s's rule has its words on the gate hover (%s)" % [fac, left])
	check(_unsaid(C.TB["FAC_RULES"]["sunward"]["d"] + " Ships ram twice.", GATE_FACTS["sunward"]) != "", "planted: a new clause in a faction's rule is caught")
	var api := API.new()
	api.load_rules()
	for escorts: int in [1, 3, 5, 6, 8]:
		var got := _returns(api, escorts)
		check(got[0] == escorts and got[1].size() == (2 if escorts >= 6 else 1) and not got[1].has(C.HULLS["d_boss"]["n"]), "%d of %d Eclipse escorts return, and the flagship never does (%s)" % [2 if escorts >= 6 else 1, escorts, got])
	# A Sunward ship that Braces covers one of the two beside it, and only Glasswrights keep movement after firing.
	_battle(api, "open", 7)
	var R = api.R
	R.B["terrain"] = {}
	var row: Array = [R.B["units"].filter(func(x): return x["side"] == "player")[0]]
	for i in 2:
		row.append(row[0].duplicate(true))
		row[-1]["id"] = "beside%d" % i
		R.B["units"].append(row[-1])
	for i in 3: row[i].merge({"q": 6 + int(R.DIRS[1][0]) * (i - 1), "r": 8 + int(R.DIRS[1][1]) * (i - 1), "facing": 0}, true)
	check(R.braceCover(row[1]).size() == 1, "a braced Sunward ship covers 1 adjacent ally of 2")
	row[0]["facing"] = 3
	row[2]["facing"] = 3
	check(R.braceCover(row[1]).is_empty(), "and none that faces another way")
	check(C.TB["FAC_RULES"].keys().filter(func(fac): return R.canFade({"fac": fac})) == ["glasswrights"], "only a Glasswright ship moves after firing")


# ---------------------------------------------------------------- 3: cards

# The pieces of a screen that may not touch: whole pills and key caps, marks, pictures, buttons, and every word outside them.
func _pieces(top: Control) -> Array:
	var whole: Array = _pills(top) + _shown(top, "keycap") + _shown(top, "RewardMark") + _shown(top, "RowMark") + _shown(top, "RowEdge") \
		+ _shown(top, "GateCrest") + _shown(top, "GateFlagship") + _shown(top, "AdmiralFace") + _shown(top, "*", "BaseButton")
	return whole + _shown(top, "*", "Label").filter(func(l): return not whole.any(func(w): return w.is_ancestor_of(l)))


# Pieces that touch, words that are cut or small, and anything outside its frame.
func _layout_faults(top: Control, frame: Rect2) -> Array:
	var out := []
	var pieces := _pieces(top)
	for i in pieces.size():
		var at: Rect2 = pieces[i].get_global_rect()
		if not frame.grow(1.0).encloses(at): out.append("outside: %s %s in %s" % [_called(pieces[i]), at, frame])
		for j in range(i + 1, pieces.size()):
			if at.grow(-0.5).intersects(pieces[j].get_global_rect().grow(-0.5)): out.append("touching: %s and %s" % [_called(pieces[i]), _called(pieces[j])])
	for l: Label in _shown(top, "*", "Label"):
		var size: int = l.get_theme_font_size("font_size")
		if size < UiScale.px(UiScale.MIN_TEXT, ui.k): out.append("small: \"%s\"" % l.text)
		if l.autowrap_mode == TextServer.AUTOWRAP_OFF and l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > l.size.x + 1.0 \
				or l.get_visible_line_count() < l.get_line_count(): out.append("cut: \"%s\"" % l.text)
	for p: Control in _pills(top):
		if not _pills(p).is_empty(): out.append("nested: the pill \"%s\" holds a pill" % _says(p))
	return out


func _card_faults(card: Control, face: Dictionary, digit: String) -> Array:
	var out := _layout_faults(card, card.get_global_rect())
	var want: Array = face["pills"].map(func(p): return [p["text"], p["tone"]])
	var got: Array = _pills(card).map(func(p): return [_says(p), p.get_meta("t3_pill_tone", &"")])
	if got != want: out.append("pills: %s, not %s" % [got, want])
	var lanes: Array = ["RewardGutter", "RewardMark", "RewardName", "RewardRail"].map(func(n): return _shown(card, n)[0].get_global_rect())
	for i in 3:
		if lanes[i].end.x > lanes[i + 1].position.x + 0.5: out.append("order: lane %d runs into the next" % (i + 1))
	var cap: Array = _shown(card, "keycap")
	if cap.size() != 1 or _says(cap[0]) != digit or not lanes[0].grow(1.0).encloses(cap[0].get_global_rect()): out.append("digit: %s is not alone in the gutter" % digit)
	if _pills(card).any(func(p): return absf(p.get_global_rect().end.x - lanes[3].end.x) > 1.0): out.append("rail: a pill does not end the card")
	if _shown(card, "RewardEffect").size() != int(face["short"] != ""): out.append("line: %d lines for \"%s\"" % [_shown(card, "RewardEffect").size(), face["short"]])
	return out


# The width the Vault's own dialog gives a card.
func _card_width() -> float:
	_new_run("sunward")
	C.mapScreen()
	var ids: Array = C.RELICS.keys().slice(0, 4)
	C.show_modal("relic", {"opts": ids, "boss": true}, ids.map(func(r): return ["takeRelic", r, 1]))
	await _frames()
	var cards := _shown(ui.modal_box, "*", "PanelContainer").filter(func(c): return c.has_meta("reward_card"))
	check(cards.size() == 4 and _says(ui.modal_box).contains("Lasts this run"), "the Vault offers four pieces for this run (%d)" % cards.size())
	return cards[0].size.x if not cards.is_empty() else 0.0


func _shelf(wide: float) -> VBoxContainer:
	var shelf := VBoxContainer.new()
	shelf.custom_minimum_size.x = wide
	shelf.size.x = wide
	shelf.theme = UiF2.build_theme(ui.k)
	root.add_child(shelf)
	return shelf


func _stand(shelf: Control, face: Dictionary, digit: String) -> Control:
	var card := RewardCard.make(ui.k, RewardCard.dress(face, ui.k, Color.WHITE).merged({"name": "Interferometer Lens Array", "tag": "Legendary", "key": digit}))
	shelf.add_child(card)
	return card


func _check_cards(tag: String) -> void:
	var wide := await _card_width()
	C.modal_d = null
	var shelf := _shelf(wide)
	var faces := _faces()
	var cards: Array = range(faces.size()).map(func(i): return _stand(shelf, faces[i][1], str(1 + i % 9)))
	await _frames()
	for i in faces.size():
		var bad := _card_faults(cards[i], faces[i][1], str(1 + i % 9))
		check(bad.is_empty(), "%s %s: %s" % [faces[i][0], tag, bad])
	check(shelf.size.x <= wide + 1.0, "no card is wider than the Vault gives it %s (%d in %d)" % [tag, shelf.size.x, wide])
	var tall := {}   # the height a card needs -> on how many
	for card: Control in cards: tall[RewardCard.own_height(card)] = tall.get(RewardCard.own_height(card), 0) + 1
	check(tall.size() == 1, "one pill or two, a line or none, the cards need one height %s (%s)" % [tag, tall])
	shelf.free()


# The Rare offer from Kovar that PR 4605's first review measured: the ships it helps are named on some cards and not others.
func _open_offer() -> Array:
	_new_run("sunward")
	C.RUN["fleet"] = ["penitent", "harrow", "warden"].map(func(tpl): return C.newShip(tpl))
	C.rng.rnd_seed(15)
	C.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": "iron"}, "boonOffer": C.rollBoonOffer("iron", 1)}
	C.show_page("battle", {}, [])
	C.resumeReward()
	await _frames(6)
	return _shown(ui.modal_box, "*", "PanelContainer").filter(func(c): return c.has_meta("reward_card"))


func _offer_faults(cards: Array) -> Array:
	var out := []
	var tall: Array = cards.map(func(c): return c.size.y)
	if cards.size() != 3 or tall.max() - tall.min() > 0.5: out.append("uneven: %s" % [tall])
	if tall.max() > cards.map(RewardCard.own_height).max() + 0.5: out.append("loose: %s on %s" % [tall, cards.map(RewardCard.own_height)])
	return out


func _check_offer(tag: String) -> void:
	var cards := await _open_offer()
	check(_offer_faults(cards).is_empty(), "one offer's cards stand as tall as its tallest %s (%s)" % [tag, _offer_faults(cards)])
	var bar: ScrollBar = ui._modal_scroll.get_v_scroll_bar()
	check(bar.max_value <= bar.page + 1.0 and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(_box().get_global_rect()), "and the offer fits its window with no scroll %s (%d in %d)" % [tag, bar.max_value, bar.page])
	C.modal_d = null


func _check_planted_offer() -> void:
	var cards := await _open_offer()
	var needs: Array = cards.map(RewardCard.own_height)
	check(needs.max() - needs.min() > 8.0, "the offer's cards need different heights by themselves (%s)" % [needs])
	for c: Control in cards: c.custom_minimum_size.y = 0.0
	await _frames()
	check(_offer_faults(cards).any(func(f): return f.begins_with("uneven")), "planted: cards left at their own heights are caught (%s)" % [_offer_faults(cards)])
	cards[0].custom_minimum_size.y = needs.max() + 40.0
	await _frames()
	check(_offer_faults(cards).any(func(f): return f.begins_with("loose")), "planted: a card taller than any needs is caught (%s)" % [_offer_faults(cards)])
	C.modal_d = null


func _check_planted_cards() -> void:
	var wide := await _card_width()
	C.modal_d = null
	var face := RewardCard.relic(C, "ledger2")
	var plants := {
		"": func(_c): pass,
		"digit": func(c): _shown(c, "keycap")[0].reparent(_shown(c, "RewardRail")[0]),
		"touching": func(c): _over(_shown(c, "keycap")[0], _pills(c)[0]),
		"order": func(c): _shown(c, "RewardGutter")[0].get_parent().move_child(_shown(c, "RewardGutter")[0], -1),
		"pills": func(c): _pills(c)[1].set_meta("t3_pill_tone", &"good"),
		"cut": func(c): _shown(c, "PillCaption")[0].clip_text = true; _shown(c, "PillCaption")[0].text = "fleet command points",
		"nested": func(c): _pills(c)[0].get_child(0).add_child(RewardCard.pill("+1 more", &"good", ui.k)),
		"outside": func(c): _shown(c, "PillCaption")[1].text = "battle pay from every fight that this fleet ever wins in its whole long run across all three sectors of the war",
		"small": func(c): _shown(c, "RewardName")[0].add_theme_font_size_override("font_size", 12),
		"line": func(c): _shown(c, "RewardName")[0].name = "RewardEffect"; _name_again(c),
	}
	for fault: String in plants:
		var shelf := _shelf(wide)
		var card := _stand(shelf, face, "1")
		if fault == "outside": shelf.clip_contents = true
		await _frames()
		plants[fault].call(card)
		await _frames()
		var frame_wide := card.size.x > wide + 1.0
		var bad := _card_faults(card, face, "1")
		if fault == "": check(bad.is_empty() and not frame_wide, "the card the faults are planted in is sound (%s)" % [bad])
		elif fault == "outside": check(frame_wide, "planted: a pill too long for the Vault widens its card, and is caught")
		else: check(bad.any(func(f): return f.begins_with(fault)), "planted: %s is caught (%s)" % [fault, bad])
		shelf.free()


func _over(c: Control, on: Control) -> void:
	c.top_level = true
	c.global_position = on.global_position


# A second label by the name of the one just renamed, so that the card has both.
func _name_again(card: Control) -> void:
	var l := Label.new()
	l.name = "RewardName"
	l.text = "x"
	l.add_theme_font_size_override("font_size", 20)
	_shown(card, "RewardEffect")[0].get_parent().add_child(l)


# ---------------------------------------------------------------- 4: the briefing

func _open(fac: String, gate: String, cond, region: String) -> void:
	_new_run(fac)
	C.RUN["sector"] = 2
	C.RUN["map"].merge({"fac": gate, "cond": cond, "region": region}, true)
	C.mapScreen()
	C.show_modal("sector", {"fac": gate, "cond": C.sectorCond(), "region": region, "adapt": null, "adaptFac": null, "adaptWho": "", "adaptLine": "", "adaptWhy": ""}, [["closeModal", "", 1]])
	await _frames()


func _box() -> Control:
	return ui.modal_box.find_child("CampaignDialog", true, false)


func _row(key: String) -> Control:
	var rows := _shown(_box()).filter(func(n): return n.has_meta(key))
	return rows[0] if rows.size() == 1 else null


func _hover(row: Control) -> String:
	var chips := _shown(row, "*", "PanelContainer").filter(func(p): return p is ExplainChip)
	return chips[0].accessibility_description if chips.size() == 1 and chips[0].focus_mode == Control.FOCUS_ALL else ""


func _briefing_faults(gate: String, cond, region: String) -> Array:
	var box := _box()
	var frame := box.get_global_rect()
	var out := _layout_faults(box, frame)
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(frame): out.append("window: the dialog leaves it (%s)" % frame)
	var bar: ScrollBar = ui._modal_scroll.get_v_scroll_bar()
	if bar.max_value > bar.page + 1.0: out.append("scroll: %d in %d" % [bar.max_value, bar.page])
	var all := _says(box)
	if not all.contains("SECTOR II OF III") or all.contains("\u00b7") or RETIRED.any(func(w): return all.containsn(w)): out.append("words: %s" % all)
	if (_row("sector_condition") != null) != (cond != null): out.append("condition: a row for %s" % [cond])
	# Each row: its pills as the data has them, one line of them, and the rule a hover the keys can reach.
	var hazard := Briefing.route_hazard(C, region)
	var want := {"gate_fleet": Briefing.GATE_SAYS[gate]["pills"], "route_hazard": hazard["pills"]}
	if cond != null: want["sector_condition"] = Briefing.condition_pills(C, C.sectorCond(), C.RUN["fac"] == "chorus")
	for key: String in want:
		var row := _row(key)
		if row == null:
			out.append("row: no %s" % key)
			continue
		var pills := _pills(row)
		if pills.map(_says) != want[key].map(func(p): return p[1]): out.append("row: %s says %s" % [key, pills.map(_says)])
		if pills.any(func(p): return absf(p.global_position.y - pills[0].global_position.y) > 1.0): out.append("row: %s takes two lines" % key)
		if pills.any(func(p): return _shown(p, "PillIcon").size() != 1): out.append("row: a pill of %s has no mark" % key)
	for row: Control in _shown(box).filter(func(n): return n.has_meta("briefing_tier") and not n.has_meta("briefing_objective")):
		if not _hover(row).ends_with(".") or _hover(row).contains("\u00b7"): out.append("hover: %s says \"%s\"" % [_says(row), _hover(row)])
	for p: Control in _pills(box):
		var figure := _shown(p, "PillFigure")
		if (p.get_meta("t3_pill_tone", &"") == &"money") != (not figure.is_empty() and figure[0].get_theme_color("font_color").is_equal_approx(UiF2.MONEY)): out.append("money: %s" % _says(p))
	var said := _hover(_row("gate_fleet"))
	if not said.begins_with(str(C.TB["FAC_RULES"][gate]["n"]) + ". "): out.append("gate: the hover starts \"%s\"" % said.left(40))
	for fact: Array in GATE_FACTS[gate]:
		if fact[1] != "" and not said.contains(fact[1]): out.append("gate: the hover leaves out \"%s\"" % fact[1])
	if hazard["leg"] == "graveyard":
		var wrecks := _row("route_hazard")
		if wrecks == null or _pills(wrecks).map(_says) != ["Blocks fire", "Blocks movement"] or not _hover(wrecks).ends_with(" jumps. " + WRECKS): out.append("wrecks: %s" % ("no row" if wrecks == null else _says(wrecks) + " / " + _hover(wrecks)))
	return out


func _check_briefings(tag: String, turn: int) -> void:
	var conds: Array = C.SECTOR_CONDS.keys() + [null]
	var regions: Array = C.REGIONS.keys()
	for i in C.RUN_FACTIONS.size():
		var gate: String = C.RUN_FACTIONS[i]
		var cond = conds[(i + turn) % conds.size()]
		var region: String = regions[(i + turn) % regions.size()]
		await _open(C.RUN_FACTIONS[(i + 1) % 6], gate, cond, region)
		var bad := _briefing_faults(gate, cond, region)
		check(bad.is_empty(), "%s with %s in %s %s: %s" % [gate, cond, region, tag, bad])
	# The keys reach every row's rule, which opens inside the window.
	for row: Control in _shown(_box()).filter(func(n): return n.has_meta("briefing_tier") and not n.has_meta("briefing_objective")):
		var chip: Control = _shown(row, "*", "PanelContainer").filter(func(p): return p is ExplainChip)[0]
		chip.grab_focus()
		await _frames(3)
		var tips := _shown(chip, "Explanation")
		check(tips.size() == 1 and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(tips[0].get_global_rect()) and not tips[0].get_global_rect().intersects(chip.get_global_rect()),
			"the keys open \"%s\" beside its row %s (%s)" % [_says(row).left(24), tag, tips.map(func(t): return t.get_global_rect())])
	var toggle := _row("dossier_footer_btn")
	var before := [_box().get_global_rect(), toggle.global_position]
	toggle.pressed.emit()
	await _frames()
	check(_row("enemy_dossier_drawer") != null and [_box().get_global_rect(), toggle.global_position] == before, "the Enemy Dossier opens in place " + tag)
	toggle.pressed.emit()
	await _frames()
	check(_row("enemy_dossier_drawer") == null and [_box().get_global_rect(), toggle.global_position] == before, "and closes in place " + tag)


func _check_planted_briefings() -> void:
	var region: String = C.REGIONS.keys().filter(func(r): return Briefing.route_hazard(C, r).get("leg", "") == "graveyard")[0] if _has_run() else ""
	var plants := {
		"": func(): pass,
		"wrecks": func(): _shown(_pills(_row("route_hazard"))[1], "PillCaption")[0].text = "+1 movement to cross",
		"hover": func(): _shown(_row("route_hazard"), "*", "PanelContainer").filter(func(p): return p is ExplainChip)[0].focus_mode = Control.FOCUS_NONE,
		"words": func(): _shown(_box(), "*", "Label")[0].text = "SECTOR II OF III \u00b7 JUMP COMPLETE",
		"touching": func(): _over(_shown(_box(), "RowMark")[0], _pills(_box())[0]),
		"condition": func(): _row("sector_condition").remove_meta("sector_condition"),
		"money": func(): _shown(_pills(_row("sector_condition"))[-1], "PillFigure")[0].add_theme_color_override("font_color", Color.WHITE),
		"row": func(): _pills(_row("gate_fleet"))[0].hide(),
		"outside": func(): _shown(_box(), "RowMark")[0].top_level = true,
		"gate": func():
			var chip: Control = _shown(_row("gate_fleet"), "*", "PanelContainer").filter(func(p): return p is ExplainChip)[0]
			chip.accessibility_description = chip.accessibility_description.replace(", or 2 when the flagship has 6 or more escorts", ""),
	}
	for fault: String in plants:
		await _open("sunward", "eclipse", "scarce", region)
		plants[fault].call()
		await _frames()
		var bad := _briefing_faults("eclipse", "scarce", region)
		if fault == "": check(bad.is_empty(), "the briefing the faults are planted in is sound (%s)" % [bad])
		else: check(bad.any(func(f): return f.begins_with(fault)), "planted: %s is caught (%s)" % [fault, bad])
	C.close_modal()


# route_hazard() reads the run's faction, so a run has to be there first.
func _has_run() -> bool:
	_new_run("sunward")
	return true
