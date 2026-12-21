extends RefCounted
const A4P := preload("res://assets/ships/a4_props.gd")   # the large station size (issue 2471: one place for sizes)
const FactionIds := preload("res://rules/faction_ids.gd")   # R590
# What the renderer needs to know about the game's hulls, taken from ships3d.js: which mesh each faction and class uses
# (AI_HULLS), how long each class is on the board (CLS_LEN), and the hull finish the A2 test
# used (base colour, metal, roughness per faction). The hex is HEX_S = 10 (corner radius), as in the game.

const HEX_S := 10.0

const AI_HULLS := {
	"meridian|Frigate": "H7_23", "meridian|Destroyer": "H8_23", "meridian|Cruiser": "H9_23", "meridian|Battleship": "H10_23", "meridian|Super-dreadnought": "H4_11",
	"sunward|Frigate": "V14_23", "sunward|Destroyer": "V15_37", "sunward|Cruiser": "V16_37", "sunward|Battleship": "V17_37", "sunward|Dreadnought": "V1b_r_23", "sunward|Carrier": "V18_51",
	"hullbreakers|Frigate": "C13s_23", "hullbreakers|Destroyer": "C14s_23", "hullbreakers|Cruiser": "C15s_23", "hullbreakers|Carrier": "C16s_23", "hullbreakers|Battle-barge": "C19_51",
	"chorus|Frigate": "B19_11", "chorus|Destroyer": "B20_11", "chorus|Cruiser": "B21_11", "chorus|Carrier": "B22_11", "chorus|Bio-titan": "B16_23",
	"glasswrights|Frigate": "I14_23", "glasswrights|Destroyer": "I11_37", "glasswrights|Cruiser": "I15_11", "glasswrights|Carrier": "I16_11", "glasswrights|Ark": "I8_37",
	"eclipse|Frigate": "D9_23", "eclipse|Destroyer": "D20_23", "eclipse|Cruiser": "D21_23", "eclipse|Tomb-ark": "D22_23",
	"craft|fighter": "S1_51", "craft|bomber": "S2_23", "craft|spore": "B23_51",
	"obj|station": "O1_37", "obj|transport": "O2_37", "obj|beacon": "O3_11",
}
# meshed side-on in the source (spike prow along z): +1 turns -z to the bow, -1 turns +z
const AI_HULL_YAW := {"I14_23": 1, "I15_11": -1}
# Height above the board after fitting, in drawn game units. R266: E14's upright ring must clear the board,
# including the 0.25-unit idle bob. A model-space offset would be undone by ShipView's centring.
const HULL_LIFT := {"D20_23": 5.15}
# the six flagships have max-detail 8K versions (enginetest assets/hi); the barge is a shell plus a kit
const HI_FILES := {"V1b_r_23": ["V1b_r_23.glb"], "H4_11": ["H4_11.glb"], "C19_51": ["C19_51_shell.glb", "C19_51_kit.glb"],
	"B16_23": ["B16_23.glb"], "I8_37": ["I8_37.glb"], "D22_23": ["D22_23.glb"]}

# The one size law (RULEBOOK 7.10a, R491, issue 2471): how long a hull draws on the board, from its class length.
# Small hulls draw SHIP_K times their class length (owner read of the first Godot shots, Oct 26: a frigate should fill
# most of its hex). Past the knee the drawn length grows more slowly: a cruiser fits its own hex and a battleship reaches
# about 1.15 hexes (Ryan, Nov 30: "your pick makes sense for big ships"). Then the top tier jumps: every class step is at
# least 15 percent bigger and the top tier at least 1.45 battleships, 1.65 to 1.85 hexes (Ryan, Nov 30: "they should feel
# powerful and distinct"; size_law_check holds the ladder). Before it,
# every hull drew at SHIP_K times its class length, so a dreadnought spanned about 2.5 hexes and neighbours overlapped.
# Everything that sizes a ship reads drawn() or drawn_length(): ShipView, the battle lineup, effects (through ShipView.L),
# the campaign podium, the bench and the checks. No other copy of the law may exist (R490).
const SHIP_K := 1.6
# Issue 2499 (Ryan, Nov 30 playtest: "the squadrons look a bit too large now, especially if we're shrinking other ships"):
# one craft draws under a quarter of a frigate's length (2.27, was 3.79), so a three-craft wing's formation spans under
# 0.9 of a frigate (size_law_check), and a battle wing's craft patrol within WING_REACH_K of
# a frigate's drawn length from their hex centre (was half a hex, 8.66), so the wing's three craft fly in about a
# frigate's length instead of filling the hex. 0.6 is the tightest that keeps the patrol pockets apart (formation_check).
const SQUADRON_K := 0.9
const WING_REACH_K := 0.6
const WING_SPAN_K := 0.9   # a wing's travel formation (its craft slots plus one craft) spans under this many frigates
const HEX_ACROSS := 17.3205   # HEX_S * sqrt(3): one hex, flat side to flat side, the distance between neighbours
# [class length, drawn length]: straight lines between the points; SHIP_K up to the knee, the last slope past the end
const SIZE_CURVE := [[0.0, 0.0], [9.5, 15.0], [14.5, 17.3], [21.0, 20.0], [26.0, 29.0], [31.0, 32.0]]
const CLS_LEN := {"Squadron": 1.6, "Transport": 11.0, "Frigate": 6.5, "Destroyer": 9.5, "Cruiser": 14.5, "Carrier": 16.5, "Battleship": 21.0,
	"Dreadnought": 27.0, "Super-dreadnought": 31.0, "Battle-barge": 26.0, "Bio-titan": 28.0, "Ark": 26.0, "Tomb-ark": 28.0}
# R229: A17's approved claw-tip-to-stern length is 14.6 (its sheet and installed manifest).
# scale_check checks these hull lengths against the exports; other hulls keep their class length.
const HULL_LEN := {"C15s_23": 14.6}

# Hit sizes and death atlases use the hull's class, not its fitted or measured length.
const FX_CAPITAL_CLASSES := ["Carrier", "Battleship", "Dreadnought", "Super-dreadnought", "Battle-barge", "Bio-titan", "Ark", "Tomb-ark"]


static func fx_band(cls: String, length := 0.0) -> String:
	match cls:
		"Squadron", "Transport", "Frigate", "Destroyer":
			return "small"
		"Cruiser":
			return "cruiser"
	if cls in FX_CAPITAL_CLASSES:
		return "capital"
	# Classless hulls and standalone effect pictures keep the old length bands.
	return "small" if length < 18.0 else ("cruiser" if length < 30.0 else "capital")


static func length_for(code: String, cls: String) -> float:
	return float(HULL_LEN.get(code, CLS_LEN.get(cls, 10.0)))


# The size law: a class (or hull) length in game units to the length it draws on the board, in world units.
static func drawn(length: float) -> float:
	for i in range(1, SIZE_CURVE.size()):
		var a: Array = SIZE_CURVE[i - 1]
		var b: Array = SIZE_CURVE[i]
		if length <= float(b[0]) or i == SIZE_CURVE.size() - 1:
			return lerpf(float(a[1]), float(b[1]), (length - float(a[0])) / (float(b[0]) - float(a[0])))
	return length * SHIP_K


# R497 (Ryan, Nov 30 2026, issue 2501): the top tier covers two hexes in the rules (rules.gd TWO_HEX_CLS, the one list)
# and draws exactly that long, bow hex to stern hex, so the super ships read distinct and match what they block.
const RULES := preload("res://rules/rules.gd")
const TWO_HEX_LEN := HEX_ACROSS * 2.0


static func two_hex(cls: String) -> bool:
	return RULES.TWO_HEX_CLS.has(cls)


# The drawn length of a hull on the board (its own HULL_LEN, else its class length, through the size law; a two-hex
# class draws two hexes long).
static func drawn_length(code: String, cls: String) -> float:
	if two_hex(cls):
		return TWO_HEX_LEN
	return drawn(length_for(code, cls))


# One strike craft's drawn length.
static func craft_length() -> float:
	return drawn(float(CLS_LEN["Squadron"])) * SQUADRON_K


# Issue 2499: how far a battle wing's craft may reach from their hex centre while they patrol (render/squadron_wing.gd
# patrol_limit): 6.16 units, against a frigate's 10.26 and a hex's 8.66.
static func wing_reach() -> float:
	return drawn(float(CLS_LEN["Frigate"])) * WING_REACH_K


# Issue 2499 (Codex sol review on PR 2502: the six-spore Chorus swarm spread 15.68 against a 10.26 frigate): the widest a
# wing's travel formation may span, craft slots plus one craft length. A wing that would spread wider draws its craft
# smaller until it fits (render/squadron_wing.gd max_span), so every faction's wing sits below a frigate.
static func wing_span() -> float:
	return drawn(float(CLS_LEN["Frigate"])) * WING_SPAN_K


# Issue 2471 (R490: no second copy of the law): the board's other objects through the same helpers. A board wreck and the
# hold beacon go through drawn(); a station is fitted to its own hexes, so its length is its footprint size, kept here.
const BEACON_SRC_LEN := 7.5        # O3_11's length_world
const HULK_FIT_SPAN := 14.0        # a one-hex board wreck, fitted: its widest plane extent (most of a destroyer)
const HULK_FIT_INSET := 0.96       # a fitted wreck keeps inside this share of its hex's inner circle
const STATION_BASE_LEN := 22.0     # a small station cluster: 22, then 4 more per hex (the O1_37 fallback; T2 is fitted to its hexes)
const STATION_PER_HEX := 4.0
const STATION_BIG_HEXES := 5
const STATION_BIG_LEN := A4P.LARGE_STATION_SIZE   # a cluster of 5 or more station hexes
const CRAFT_CODES := ["S1_51", "S2_23", "B23_51"]


static func beacon_length() -> float:
	return drawn(BEACON_SRC_LEN)


# A one-hex board wreck's final length: blocker_visuals.gd fit_hulk scales the drawn derelict to it.
static func hulk_length() -> float:
	return HULK_FIT_SPAN


# The radius a one-hex board wreck stays inside, round its hex centre on the plane.
static func hulk_fit_radius() -> float:
	return 0.5 * HEX_ACROSS * HULK_FIT_INSET


# The longest a wreck in a multi-hex hulk hole may draw: the largest class's drawn length, never past a capital.
static func hulk_hole_max_len() -> float:
	var longest := 0.0
	for c in CLS_LEN:
		longest = maxf(longest, float(CLS_LEN[c]))
	return drawn(longest)


static func station_length(hexes: int) -> float:
	return STATION_BIG_LEN if hexes >= STATION_BIG_HEXES else STATION_BASE_LEN + STATION_PER_HEX * hexes


# The drawn length of a non-ship object by its code (craft, station, transport, beacon), or -1 when the code is none of
# them (a hull: use drawn_length).
static func object_length(code: String) -> float:
	if code in CRAFT_CODES:
		return craft_length()
	match code:
		"O1_37":
			return station_length(STATION_BIG_HEXES)
		"O2_37":
			return drawn(float(CLS_LEN["Transport"]))
		"O3_11":
			return beacon_length()
	return -1.0

const FLOOK := preload("res://fx/faction_look.gd")

# Keep the fallback builder's finish tuple and cache key format.
static func finish(fac: String) -> Array:
	# World objects and generic craft use the same neutral finish as before.
	var entry := FLOOK.hull_finish(fac if FLOOK.has(fac) else "meridian")
	return [entry["base"], entry["metallic"], entry["roughness"]]

# What a cached plain fallback hull was baked with, so a changed finish refreshes only the affected fallback hulls
# (Artoo, PR 2689: render/build_assets.gd used to key the hull cache on the generator version alone).
static func finish_key(fin: Array) -> String:
	return "%s|%s|%s" % [fin[0], fin[1], fin[2]]

# Faction effect colours (engines, weapons, shields) live in fx/faction_looks.json, read through fx/faction_look.gd
# (issue 1205, R333). The old FAC3D table here overrode it (Eclipse all green) and is gone; a check fails if it returns.

# rock libraries (scene3d.js ROCK_SET, ROCK_TINT): biome rock kind -> mesh set, dark albedo per set
const ROCK_SET := {"stone": "RST", "carbon": "RCA", "iron": "RCA", "crystal": "RCR", "ice": "RIC"}
const ROCK_TINT := {"RST": Color(.34, .31, .28), "RCA": Color(.27, .255, .245), "RCR": Color(.25, .27, .28), "RIC": Color(.34, .4, .47)}


# R590: AI_HULLS is keyed by game id; a bench row or asset manifest may still name the faction by its old stem.
static func code_for(fac: String, cls: String) -> String:
	var faction := FactionIds.canon(fac)
	# Totality was installed under its art code after the original class table.
	if faction == "eclipse" and cls == "Battleship":
		return "E15"
	return AI_HULLS.get(faction + "|" + cls, "")


# The generator and ledger use reviewed assets. ShipView passes its installed subset,
# so a missing variant still uses the class hull on a partial install.
static var _reviewed: Dictionary = {}


static func reviewed_ships() -> Dictionary:
	if _reviewed.is_empty():
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://assets/ships/manifest.json"))
		if parsed is Dictionary and parsed.get("ships") is Dictionary:
			_reviewed = parsed["ships"]
	return _reviewed


static func template_code(fac: String, cls: String, tpl: String, ships: Dictionary) -> String:
	if not tpl.is_empty() and ships.has(tpl):
		return tpl
	if cls == "Squadron":
		var kind := "spore" if FactionIds.canon(fac) == "chorus" else tpl
		for id in ships:
			var row: Dictionary = ships[id]
			if row.get("wing_role") == kind and row.get("faction") == FactionIds.stem(fac):
				return str(id)
		return code_for("craft", kind)
	return code_for(fac, cls)


static func srgb(hex: String) -> Color:
	return Color(hex).srgb_to_linear()
