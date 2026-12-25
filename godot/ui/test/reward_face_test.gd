extends SceneTree
## Issue 4525 (Refs 4366): the 78 rows of REWARD_FACE (47 protocols, 14 captain perks, 17 refits), read through
## reward_face.gd, the one reader. For each row at each rarity:
##   1. The rows are the live protocols, perks and refits, none missing and none extra.
##   2. Every mark and corner mark is a real KEEL mark, and no two rewards of a family wear the same pair.
##   3. Every figure is the live effect number, and that number stands in the full text on the hover.
##   4. Every short line is one sentence of at most 8 words and 48 characters. It shows a drawback if the full text has one.
##   5. The five figures that are typed, not computed, match what the rules do when played.
## Then 500 random effect numbers against a second formatter written here, and eleven planted faults that must each be caught.
## Run: godot --headless --path godot --script res://ui/test/reward_face_test.gd
@warning_ignore_start("untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Derive := preload("res://rules/derive.gd")
const RewardFace := preload("res://ui/campaign/reward_face.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")

const ROWS := {"boon": 47, "perk": 14, "refit": 17}
const GENERIC := ["salvage", "perk", "refit"]   # the kit's crate, chevrons and plate say what kind of card it is, not what it does
const FORMATS := ["pct+", "pct-", "pct", "pts+", "add", "sub", "flat"]
const DASHES := [0x2014, 0x2013, 0x2212]   # em dash, en dash, true minus
const MAX_WORDS := 8
const MAX_CHARS := 48
const MAX_UNIT := 10
const CASES := 500
# Fractions where float rounding goes wrong: [value, the percent a player reads]
const AWKWARD := [[0.375, "37.5%"], [0.525, "52.5%"], [0.35 * 1.5, "52.5%"], [0.075, "7.5%"], [0.05 * 1.5, "7.5%"], [0.125, "12.5%"],
	[1.0 / 3.0, "33%"], [2.0 / 3.0, "67%"], [1.0 / 6.0, "17%"], [0.22 * 1.5, "33%"], [0.29, "29%"], [0.57, "57%"], [1.0, "100%"]]

var fails := 0
var api: API
var R
var C: Campaign
var typed := {}   # "boon:L_iron" -> the figure the rules give when played, for the five rows with no effect number


func _initialize() -> void:
	GUARD.arm(self, "reward_face_test", 120.0)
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
		R = api.R
		_play_typed()
		var bad := _faults(C.REWARD_FACE)
		check(C.REWARD_FACE.size() == 78 and bad.is_empty(), "all 78 rows are whole, true and short enough (%d rows; faults: %s)" % [C.REWARD_FACE.size(), bad])
		_reader()
		_property()
		_planted()
	print("%s: reward face test (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- the rows
func _source(family: String) -> Dictionary:
	return {"boon": C.BOONS, "perk": C.PERKS, "refit": C.MODULES}[family]


# A protocol rolls Common, Rare or Epic. A legendary one is held at the fourth step. Perks and refits have one.
func _rarities(family: String) -> int:
	return 4 if family == "boon" else 1


# The numbers a battle uses for this reward: derive.gd for a protocol, not the table copy beside its text.
func _live_fx(family: String, id: String, r: int) -> Dictionary:
	return Derive.boon_fx(id, float(C.RARITY[r]["m"])) if family == "boon" else _source(family)[id]["fx"]


func _full(family: String, id: String, r: int) -> String:
	return C.BOON_D[id][r] if family == "boon" else _source(family)[id]["d"]


# The figure recipe this rarity uses: its own, or the row's.
func _fig(row: Dictionary, r: int) -> Dictionary:
	return row.merged(row.get("tier", {}).get(str(r), {}), true)["fig"]


# Everything wrong with a table, one line each: "<what> <row>[<rarity>]: <detail>".
func _faults(face: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var live: Dictionary = C.REWARD_FACE
	C.REWARD_FACE = face
	var known := {}
	for family: String in ROWS:
		var ids := _source(family)
		if ids.size() != ROWS[family]: out.append("count %s: %d" % [family, ids.size()])
		var pairs := {}
		var large := {}
		for id: String in ids:
			var key := family + ":" + id
			known[key] = true
			if not face.has(key):
				out.append("missing " + key)
				continue
			var row: Dictionary = face[key]
			if not row.has_all(["icon", "fig", "short"]):
				out.append("field %s: needs a mark, a figure and a line" % key)
				continue
			out.append_array(_row_faults(key, row))
			var pair := "%s+%s" % [row["icon"], row.get("on", "")]
			if pairs.has(pair): out.append("repeated pair %s: %s, as %s" % [key, pair, pairs[pair]])
			pairs[pair] = key
			# A core offers its own protocols side by side, so their large marks differ too. A linked protocol has two cores.
			var group := str(ids[id].get("p", "")) if family == "boon" else family
			var mark := group + " " + str(row["icon"])
			if group != "" and large.has(mark): out.append("repeated mark %s: %s, as %s" % [key, mark, large[mark]])
			large[mark] = key
			var seen := {}   # full text -> what the card shows
			for r in _rarities(family):
				var at := "%s[%d]" % [key, r]
				var why := _fig_fault(key, _fig(row, r), _live_fx(family, id, r))
				if why != "":
					out.append("effect %s: %s" % [at, why])
					continue
				var said := RewardFace.of(C, family, id, r)
				var full := _full(family, id, r)
				out.append_array(_said_faults(at, said, full))
				var shown: String = said["figure"] + "|" + said["short"]
				if not seen.has(full) and seen.values().has(shown): out.append("same face %s: %s" % [at, shown])
				seen[full] = shown
	for key: String in face:
		if not known.has(key): out.append("extra " + key)
	C.REWARD_FACE = live
	return out


# The row itself: only the fields the reader reads, and marks that exist.
func _row_faults(key: String, row: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for field: String in row:
		if not field in ["icon", "on", "fig", "short", "tier"]: out.append("field %s: %s" % [key, field])
	for step: String in row.get("tier", {}):
		if not step in ["1", "2"] or not key.begins_with("boon:"): out.append("field %s: tier %s" % [key, step])
		for field: String in row["tier"][step]:
			if not field in ["fig", "short"]: out.append("field %s: tier %s %s" % [key, step, field])
	for field in ["icon", "on"]:
		if row.has(field) and (GENERIC.has(row[field]) or not Icons.has_glyph(row[field])): out.append("mark %s: %s '%s'" % [key, field, row[field]])
	if row["icon"] == row.get("on", ""): out.append("mark %s: the corner repeats it" % key)
	return out


# "" when the figure can be worked out from the live effect, else what is wrong.
func _fig_fault(key: String, fig: Dictionary, fx: Dictionary) -> String:
	if fig.has("fix"):
		return "" if fig.size() == 1 and typed.get(key) == fig["fix"] else "typed '%s', the rules give '%s'" % [fig["fix"], typed.get(key, "")]
	if not fx.has(fig["k"]) or float(fx[fig["k"]]) == 0.0: return "no live number for '%s'" % fig["k"]
	if not FORMATS.has(fig["as"]): return "format '%s'" % fig["as"]
	for unit: String in str(fig["u"]).split("|"):
		if unit == "" or unit.length() > MAX_UNIT: return "unit '%s'" % unit
	var want := _plain(fig, _whole(fig, float(fx[fig["k"]])))
	var got := RewardFace.figure(fig, fx)
	return "" if got == want else "'%s', not '%s'" % [got, want]


# One rarity's card against its full text.
func _said_faults(at: String, said: Dictionary, full: String) -> Array[String]:
	var out: Array[String] = []
	var short: String = said["short"]
	if said["hover"] != full or full == "": out.append("hover " + at)
	# The same number, and still a percent. Steady hand waits for its new words (issue 4480), but its old ones hold the number too.
	var number: String = said["figure"].get_slice(" ", 0).lstrip("+-")
	if not _stands(number, full): out.append("figure %s: %s is not in '%s'" % [at, said["figure"], full])
	for m in RegEx.create_from_string("[0-9]+(\\.[0-9]+)?%?").search_all(short):
		if not _stands(m.get_string(), full): out.append("number %s: %s is not in '%s'" % [at, m.get_string(), full])
	var words := short.split(" ").size()
	if short.strip_edges() == "" or words > MAX_WORDS or short.length() > MAX_CHARS or not short.ends_with("."):
		out.append("length %s: %d words, %d characters '%s'" % [at, words, short.length(), short])
	for text: String in [short, said["figure"], full]:
		for code: int in DASHES:
			if text.contains(String.chr(code)): out.append("dash %s: '%s'" % [at, text])
	if Dialog.has_drawback(full) and not Dialog.has_drawback(short): out.append("drawback %s: '%s'" % [at, full])
	return out


# The number stands in the text as a number of its own: 5% is not in 52.5% or 25%.
func _stands(number: String, text: String) -> bool:
	var tail := "(%| percentage points)" if number.ends_with("%") else "(?!\\.?[0-9])"
	return RegEx.create_from_string("(?<![0-9.])" + number.trim_suffix("%").replace(".", "\\.") + tail).search(text) != null


# ---------------------------------------------------------------- the reader
func _reader() -> void:
	# An old save reads its rarity back as a float.
	var saved: Dictionary = JSON.parse_string('{"id": "e_reload", "r": 1}')
	var rare := RewardFace.of(C, "boon", saved["id"], saved["r"])
	check(rare == {"icon": "reload", "on": "torpedo", "figure": "+10% damage", "short": "Torpedoes hit harder and reload a turn sooner.",
		"hover": "Torpedo reload time -1 turn, to a minimum of 1. Torpedoes deal +10% damage."}, "Hot Tubes at Rare reads its own figure and line (%s)" % rare)
	check(RewardFace.of(C, "boon", "e_reload")["figure"] == "-1 turn" and RewardFace.of(C, "boon", "L_hunger", 3)["figure"] == "+2 wings"
		and RewardFace.of(C, "boon", "h_hatch", 2)["figure"] == "+1 wing", "Common is the default, and one wing is not two wings")
	# A gap must never cost the player the card. It is an error in the log and a red row above.
	var live: Dictionary = C.REWARD_FACE
	C.REWARD_FACE = {}
	Engine.print_error_messages = false
	var bare := RewardFace.of(C, "perk", "steady")
	var lost := RewardFace.figure({"k": "nope", "as": "add", "u": "aim"}, {"aim": 5})
	Engine.print_error_messages = true
	C.REWARD_FACE = live
	check(bare["short"] == C.PERKS["steady"]["d"] and bare["hover"] == bare["short"] and bare["figure"] == "" and lost == "", "a missing row shows the full text and no figure")


# ---------------------------------------------------------------- the five typed figures, played
func _battle(fleet: Array, boons: Array, relics: Array = []) -> Array:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "sunward", "fleet": fleet, "fac": "meridian", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "boons": boons, "relics": relics})
	R.B["terrain"] = {}
	return R.B["units"].filter(func(u): return u["side"] == "player" and not R.jt(u.get("isSq")))


func _play_typed() -> void:
	# Shield Wall: how far a Brace still covers an ally that faces another way.
	var reach := 0
	for gap in range(1, 6):
		var pair := _battle(["penitent", "warden"], [{"id": "i_wall", "r": 0}])
		pair[0]["q"] = 6; pair[0]["r"] = 8; pair[0]["facing"] = 0
		pair[1]["q"] = 6 + gap; pair[1]["r"] = 8; pair[1]["facing"] = 2
		pair[0]["braced"] = true
		R.braceCover(pair[0])
		if R.braceMul(pair[1]) < 1.0: reach = gap
	typed["boon:i_wall"] = "%d hex reach" % reach
	# Unbreakable and Last stand: the hull a ship keeps after its first killing hit, and nothing after its second.
	for key: String in ["boon:L_iron", "perk:laststand"]:
		var ship: Dictionary = _battle(["penitent"], [{"id": "L_iron", "r": 3}] if key == "boon:L_iron" else [])[0]
		if key == "perk:laststand":
			ship["ship"]["cap"]["perks"] = ["laststand"]
			ship["fx"] = R.derive(ship["ship"])["fx"]
		R.killUnit(ship, null)
		typed[key] = "%d hull left" % roundi(ship["hp"]) if not R.jt(ship.get("dead")) else "dead"
		R.killUnit(ship, null)
		if not R.jt(ship.get("dead")): typed[key] = "never dies"
	# One Clean Line: the chance a lance shows.
	var shooter: Dictionary = _battle(["penitent"], [{"id": "L_star", "r": 3}])[0]
	var lance: Array = shooter["weapons"].filter(func(w): return w["k"] == "lance")
	var foe: Dictionary = R.B["units"].filter(func(u): return u["side"] == "enemy" and not R.jt(u.get("isSq")))[0]
	typed["boon:L_star"] = "%d%% to hit" % roundi(R._hitChance_raw(shooter, lance[0], foe)) if lance.size() > 0 else "no lance"
	# Swivel Arc Mounts: how much further off the bow a fixed fore gun bears.
	var wider := 0
	for deg in 181:
		if R._wide_fixed_arc(float(deg), "F") and not R._in_arc_angle(float(deg), "F"): wider += 1
	typed["refit:chaser"] = "+%d degrees" % wider
	var used := {}
	for key: String in C.REWARD_FACE:
		if C.REWARD_FACE[key]["fig"].has("fix"): used[key] = C.REWARD_FACE[key]["fig"]["fix"]
	check(used == typed and typed.size() == 5, "only five figures are typed, and each is what the rules do (%s)" % typed)


# ---------------------------------------------------------------- 500 random numbers
# A second formatter that never rounds a float: it is given the number whole, in hundredths of a percent for a
# fraction (3750 is 37.5%) and in ones for the rest.
func _plain(fig: Dictionary, whole: int) -> String:
	var how: String = fig["as"]
	var sign_of: String = {"pct+": "+", "pct-": "-", "pct": "", "pts+": "+", "add": "+", "sub": "-", "flat": ""}[how]
	var n := str(whole)
	if how.begins_with("pct"):
		@warning_ignore("integer_division")
		n = "%d.5%%" % (whole / 100) if whole % 100 == 50 else "%d%%" % ((whole + 50) / 100)
	elif how == "pts+":
		n += "%"
	var unit: String = fig["u"]
	if unit.contains("|"): unit = unit.get_slice("|", 0 if whole == 1 else 1)
	return sign_of + n + " " + unit


func _whole(fig: Dictionary, v: float) -> int:
	return int(round(v * float(fig.get("x", 1)) * (10000.0 if str(fig["as"]).begins_with("pct") else 1.0)))


func _property() -> void:
	var bad: Array[String] = []
	for row: Array in AWKWARD:
		for how in ["pct+", "pct-", "pct"]:
			var got := RewardFace.figure({"k": "v", "as": how, "u": "damage"}, {"v": row[0]})
			if got != {"pct+": "+", "pct-": "-", "pct": ""}[how] + row[1] + " damage": bad.append("%s %s -> %s" % [how, row[0], got])
	check(bad.is_empty(), "the fractions that floats get wrong read right (%d; bad: %s)" % [AWKWARD.size() * 3, bad])
	bad.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4525
	var keys: Array = C.REWARD_FACE.keys()
	var ran := 0
	var formats := {}
	var steps := {}
	var effects := {}
	while ran < CASES:
		# A real row at a real rarity, with its live number swapped for a random one.
		var key: String = keys[rng.randi_range(0, keys.size() - 1)]
		var family := key.get_slice(":", 0)
		var r := rng.randi_range(0, _rarities(family) - 1)
		var row: Dictionary = C.REWARD_FACE[key]
		var fig := _fig(row, r)
		if fig.has("fix"): continue
		var whole := rng.randi_range(1, 120)
		var v := float(whole) / float(fig.get("x", 1))
		if str(fig["as"]).begins_with("pct"):
			whole = 50 * rng.randi_range(1, 300)                       # whole and half percents, as the rules use
			if rng.randf() < 0.4: whole += rng.randi_range(3, 47)      # and the odd fraction between them
			# The same number by three roads, so it arrives with different float noise.
			v = [float(whole) / 10000.0, float(whole) * 0.0001, float(whole - 20) / 10000.0 + 0.002][rng.randi_range(0, 2)]
		var fx := _live_fx(family, key.get_slice(":", 1), r).duplicate()
		fx[fig["k"]] = v
		var got := RewardFace.figure(fig, fx)
		if got != _plain(fig, whole): bad.append("%s[%d] %s -> '%s', not '%s'" % [key, r, v, got, _plain(fig, whole)])
		ran += 1
		formats[fig["as"]] = true
		steps[r] = true
		effects[fig["k"]] = true
	check(ran == CASES and bad.is_empty() and formats.size() == FORMATS.size() and steps.size() == 4 and effects.size() >= 40,
		"%d random numbers print as the second formatter prints them (%d formats, %d rarities, %d effects; bad: %s)" % [ran, formats.size(), steps.size(), effects.size(), bad])


# ---------------------------------------------------------------- the test can fail
func _planted() -> void:
	# [what goes wrong, the fault it must raise, how to break a copy of the table]
	for plant: Array in [
		["a dropped row", "missing refit:drive", func(t): t.erase("refit:drive")],
		["a row for nothing", "extra perk:nope", func(t): t["perk:nope"] = t["perk:helm"]],
		["a row with no line", "field perk:broad", func(t): t["perk:broad"].erase("short")],
		["an unknown mark", "mark perk:wing", func(t): t["perk:wing"]["on"] = "wingz"],
		["a repeated mark", "repeated pair refit:drive", func(t): t["refit:drive"]["icon"] = "focus"],
		["a 9-word line", "length boon:s_ev[2]", func(t): t["boon:s_ev"]["short"] = "Every ship is a bit harder to hit now."],
		["a wrong effect", "effect perk:helm[0]", func(t): t["perk:helm"]["fig"]["k"] = "aim"],
		["a figure the text denies", "figure refit:flakplus[0]", func(t): t["refit:flakplus"]["fig"]["x"] = 3],
		["a typed figure the rules deny", "effect boon:L_iron[3]", func(t): t["boon:L_iron"]["fig"]["fix"] = "2 hull left"],
		["a hidden drawback", "drawback refit:chaser[0]", func(t): t["refit:chaser"]["short"] = "Fixed guns swing wider."],
		["a long dash", "dash perk:broad[0]", func(t): t["perk:broad"]["short"] = "Flank guns %s harder." % String.chr(0x2014)],
	]:
		var copy: Dictionary = C.REWARD_FACE.duplicate(true)
		plant[2].call(copy)
		var got := _faults(copy)
		check(got.any(func(line: String) -> bool: return line.begins_with(plant[1])), "%s is caught (%s)" % [plant[0], got])
