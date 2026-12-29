extends RefCounted
## Sector Briefing: the "intro" and "sector" dialog body (issue 3649, moved out of campaign_ui.gd by issue 4259).
## Issue 4269 (Ryan's pick U3A, Playtest 7 note 001 "2 lore paragraphs bury mission intel"): orders first, inside the
## dialog's one Tier 3 frame. Issues 4439 (Playtest 9 note 011) and 4526 read them in two tiers, each row led by its mark:
## the objective, the gate fleet and this sector's own Hunter large, then under a rule what the jump gave you, the sector's
## condition, the route's main hazard and the Hunter who comes back later. Issue 4595 (Ryan's pick 2A): a row says its facts
## in the kit's framed pills, one to three of them, and a row with no fact to say is not drawn. The solid diamond and the red
## are the Hunter's alone. Then your admiral on this enemy. A row's full rule is on its hover (or focus). The lore and the
## route teaching wait in the Enemy dossier, which takes the orders' place inside the same frame (issue 4299): the dialog
## keeps its size, so its top edge and the button under the cursor never move. The sector detail vars stay on the host,
## which adds the finishing action.

const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const View = preload("res://campaign/campaign_view.gd")
const Portraits = preload("res://portraits/portraits.gd")
const Crest = preload("res://ui/campaign/crest.gd")
const FleetCardStrip = preload("res://ui/campaign/fleet_card_strip.gd")
const YardPortrait = preload("res://ui/campaign/shipyard_portrait.gd")
const SYTheme = preload("res://ui/theme/shipyard_theme.gd")
const RewardCard = preload("res://ui/campaign/reward_card.gd")

const WIDTH := 744.0   # design px: the dialog's reading column, wide enough for three pills beside a label
const SECTORS := 3
const JUMPS := 7   # columns on a sector map (campaign.gd genSector), the "of 7" its header counts
# Every pill below is [mark, words, tone]. A tone is one of the kit's PILL_TONES, or "threat" for the Hunter's own red.
# A route leg's battlefield (campaign.gd regionMap): its row label, the hover's words for it, the terrain it brings
# (TERRAIN_INFO), its pills, its rule and the region emblem that draws it ("" for the warning sign).
# The two kinds of wreck are told apart here. One the map starts with is solid (map_gen.gd _hole, TERRAIN_INFO hole_fx), and
# so is a mass of asteroids. One left by a cruiser or bigger that died in battle can be crossed (TERRAIN_INFO fx), and so can
# a loose asteroid. ui/test/ui_wave1_bible_check.gd plays all four.
const HAZARDS := {
	"storm": {"label": "Ion storms", "on": "Ion storms", "terrain": "storm", "emblem": "nebula",
		"pills": [["storm_eye", "-10 shield a turn", &"bad"], ["focus", "-10 aim inside", &"bad"]],
		"rule": "A ship inside loses 10 shield each turn and aims 10 points worse."},
	"belt": {"label": "Asteroids", "on": "Asteroid belts", "terrain": "rock", "emblem": "frontier",
		"pills": [["no_fire", "Blocks fire", &"neutral"], ["move", "+1 movement to cross", &"bad"]],
		"rule": "Loose asteroids block fire, and no ship can stop on one. Crossing one costs 1 extra movement, or none with an Eclipse fold drive. Solid asteroid masses block movement too."},
	"graveyard": {"label": "Wreck fields", "on": "Wreck fields", "terrain": "hulk", "emblem": "boneyard",
		"pills": [["no_fire", "Blocks fire", &"neutral"], ["no_move", "Blocks movement", &"neutral"]],
		"rule": "Map wrecks block fire and movement. Only ships destroyed in battle leave wrecks you can cross."},
	"station": {"label": "Stations", "on": "Stations", "terrain": "station", "emblem": "",
		"pills": [["no_fire", "Blocks fire", &"neutral"], ["no_move", "Blocks movement", &"neutral"]],
		"rule": "A station blocks fire and movement."},
	"planet": {"label": "Planets", "on": "Planets", "terrain": "planet", "emblem": "world",
		"pills": [["no_fire", "Blocks fire", &"neutral"], ["no_move", "Blocks movement", &"neutral"]],
		"rule": "A planet blocks fire and movement."},
}
# A fold drive crosses rocks for nothing (MOVE_RULES over 0), so an Eclipse fleet reads its own belt. The drive is the ship's,
# not the fleet's: a captured ship keeps to its own maker's rule, and both hovers say so.
const FOLD_BELT := {"pills": [["no_fire", "Blocks fire", &"neutral"], ["move", "Free to cross", &"good"]],
	"rule": "Loose asteroids block fire, and no ship can stop on one. Your fold drives cross them at no extra cost. A captured ship without one pays 1 extra movement. Solid asteroid masses block movement too."}
# The gate fleet: how it fights in two or three pills, that rule in full, and its flagship's one Command. The rule says all
# that FAC_RULES says of an enemy, plus how many Eclipse ships return (rules.gd setupFactionRules), and leaves out only what a
# player's own Hullbreakers earn. A flagship always fires the second step of CMD_POW, so CMD_TEXT (the first step) would
# understate it. campaign_ui_pt9_check.gd holds every figure to the rules, and ui_wave1_bible_check.gd every clause.
const GATE_SAYS := {
	"sunward": {"pills": [["flank", "+45% flank damage", &"bad"], ["move", "After 2 hexes", &"neutral"]],
		"rule": "Line of battle. Flank guns deal 45% more damage after moving 2 or more hexes. A ship that Braces covers 1 adjacent ally facing the same way.",
		"command": "Once: its whole fleet hits 45% harder for a round."},
	"hullbreakers": {"pills": [["ram", "Heavy rams", &"bad"], ["torpedo", "Rocket salvos", &"bad"], ["lance", "No lances", &"good"]],
		"rule": "Close in. Rams hit harder and take less recoil. Rocket salvos replace torpedoes, and point defense can shoot them down. They have no lances.",
		"command": "Once: +3 movement, +1 turn, and your aim drops 20."},
	"glasswrights": {"pills": [["shield", "Shields refill if unhit", &"bad"], ["brace", "Cannot Brace", &"good"]],
		"rule": "Prism charge. Shields refill at the start of a turn if the ship was not hit since its last one. A ship that was hit gets only its normal recharge. Ships can still move after firing (1 hex if holding still earned a bonus), but cannot Brace.",
		"command": "Once: shields refill, hull damage halves for a round."},
	"eclipse": {"pills": [["restart", "1 lost ship returns", &"bad"], ["shield_break", "No shields", &"good"]],
		"rule": "Archive restore. In a battle, 1 fallen ship returns the next round at 35% hull, or 2 when the flagship has 6 or more escorts. The flagship never returns. Fold drives cross ships, loose asteroids and battle wrecks at no extra cost. They have no shields.",
		"command": "Once: every ship repairs 35% of its hull."},
	"chorus": {"pills": [["repair", "Hull regrows each round", &"bad"], ["shield_break", "No shields", &"good"]],
		"rule": "Thermal harvest. Ships regrow hull each round. A ship kill lets the killer and its nearby allies regrow more. They have no shields.",
		"command": "Once: every ship repairs 35% of its hull."},
	"meridian": {"pills": [["formation", "Focus fire in formation", &"bad"], ["mark", "Kill the command ship", &"good"]],
		"rule": "Synchronized fire. Ships within 3 hexes of the command ship gain aim and damage against a target another of them fired on this round. Backing away costs them 1 movement instead of 2. Destroy the command ship and the sync is gone for the battle.",
		"command": "Once: the whole fleet fires a free volley, 25% stronger."},
}
# What a returning Hunter learned (HUNTER_ADAPT and each faction's own), as a pill. Its name and reason are on the hover.
const LESSONS := {
	"shields": ["shield_mark", "+20% shields"], "pd": ["flak", "More point defense"], "armor": ["stat_armor", "+10% armor"],
	"evasion": ["stat_evasion", "+8 evasion"], "aim": ["focus", "+8 aim"], "riches": ["fleet_slot", "+1 ship"],
	"legion": ["restart", "+1 reassembly"], "veil": ["stat_evasion", "+6 evasion"], "hunger": ["repair", "+3 hull a turn"],
	"formation": ["formation", "+1 sync range"], "zeal": ["battery", "+8% damage"],
}
const CONDITION_MARKS := {"Scarcity": "coins", "Ion season": "surge", "Dark sector": "cloak", "Wreck belt": "hull", "War zone": "battery"}
# The hovers that say what SECTOR_CONDS leaves out: cover shields the ship inside it, and the gate draws no reinforcements.
const CONDITION_RULES := {
	"Dark sector": "Thick nebulae choke every battlefield. A ship inside one is 15 points harder to hit, yours or theirs, and shoots out as normal.",
	"Wreck belt": "Old wreckage litters every battlefield. A ship inside debris is 10 points harder to hit, yours or theirs. Every battle pays 15% more.",
	"War zone": "Every fight on the route draws reinforcements for one side or the other. The gate fight does not. Every battle pays 20% more.",
}
const MARK := 26.0   # design px: the mark column that leads every row
const NAME_LINE := 28.0   # design px: the height of a large row's first line, which its mark and label sit level with
const STAKES := {
	"sunward": "Three contested sectors lie between the freezing worlds of the Vesper Reach and the Hollow Sun. Every week the Eclipse drains our stars, another outer colony goes dark.",
	"meridian": "Three contested sectors stand between Meridian space and the Hollow Sun. Order 41 is active, and the Directorate expects every remaining Lattice core secured.",
	"hullbreakers": "Three salvage-choked sectors separate the Ashfall belt from the Hollow Sun. R-5 Rook waits at the rim, and every clan wants first claim on the wrecks.",
	"chorus": "Three cold sectors lie between us and Ardent. Five warm cores pulse at the rim. Our bio-fleet moves inward.",
	"glasswrights": "Three contested sectors lie between your kiln-flock and Ardent's rim. The last primary lens still hangs above the dead star, waiting to be shut down.",
	"eclipse": "Three contested sectors separate the outer relays from Ardent's dark rim. The stellar frame stands ready to receive the remaining cores.",
}


# The dialog body down to its footer row. Returns the footer row (the Enemy dossier toggle and a spacer) unattached:
# the host adds the finishing action (Plot a course) and then the row.
static func build(ui, v: VBoxContainer, md: Dictionary, screen: String) -> HBoxContainer:
	var C = ui.C
	var d = md["data"]
	var R = C.RUN
	var fac := str(d["fac"])
	var F = C.FACTIONS[d["fac"]]
	var intro: bool = md["kind"] == "intro"
	var is_ch_run: bool = str(R.get("fac", "")) == "chorus"
	var map_region = R["map"].get("region", "")
	var region := str(C.or_(d.get("region"), map_region))
	var region_name := str(C.REGIONS.get(region, {}).get("n", ""))
	var sector := int(R["sector"])

	var head: VBoxContainer = ui.vbox(4)
	head.set_meta("keep", true)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var kicker := "SECTOR %s OF %s" % [C.roman(sector), C.roman(SECTORS)]
	head.add_child(Kit.role_label(kicker, screen, "kicker", ui.k, T3.colour(&"act"), GS.sheet_medium(), "hint"))
	var title := region_name if region_name != "" else "Sector " + str(C.roman(sector))
	head.add_child(Kit.role_label(title.to_upper(), screen, "title", ui.k, UiF2.TEXT_BRIGHT, ui.font_goth, "display"))
	var top: HBoxContainer = ui.hbox(14)
	top.name = "BriefingHeader"
	top.add_child(head)
	v.add_child(top)
	_gate_flagship(ui, top, fac)
	var goal := _row("Objective", T3.colour(&"act"), screen, ui.k, RewardCard.mark("focus", ui.k, T3.colour(&"act")), 1)
	goal[0].set_meta("keep", true)
	goal[0].set_meta("briefing_objective", true)
	Dialog.words(goal[1], objective(C, fac, sector), screen, "briefing", ui.k, UiF2.TEXT_BRIGHT, GS.sheet_medium(), "field")
	v.add_child(goal[0])
	var orders := Dialog.column(10, ui.k)
	orders.name = "BriefingOrders"
	orders.set_meta("keep", true)
	v.add_child(orders)
	var returning := next_hunter(C, d) if md["kind"] == "sector" else {}
	var adapt_quote := str(d.get("adaptLine", "")).strip_edges() if not returning.is_empty() else ""
	# Zone 1: the gate fleet and this sector's Hunter under the objective, then the one-line rows.
	orders.add_child(conditions_strip(ui, fac, F, d.get("cond"), intro, is_ch_run, region, returning, route_hunter(C)))
	orders.add_child(T3.tick_divider(ui.k))

	# Zone 2: Single concise Commander Beat (no nested box, clean left accent bar).
	ui._sector_detail_run = R
	ui._sector_detail_number = sector
	ui._sector_extra = ui._story_text().split("\n", false)
	for line in ui._sector_extra:
		var cleaned := str(line).strip_edges()
		if cleaned.is_empty(): continue
		_voice(ui, orders, cleaned, screen, "")

	var drawer := _dossier(ui, F, intro, is_ch_run, str(R.get("fac", "")), fac, screen, adapt_quote)
	v.add_child(drawer)
	var foot: HBoxContainer = ui.hbox(10)
	foot.set_meta("modal_actions", true)
	foot.add_child(_dossier_toggle(ui, drawer, orders))
	foot.add_child(ui.spacer())
	return foot


# Who waits at the gate, at a glance: their crest and their flagship in the yard's own picture, beside the sector's name.
# The objective under it already names the flagship, so the names here are the hover, with the Command that flagship fires.
static func _gate_flagship(ui, top: HBoxContainer, fac: String) -> void:
	var C = ui.C
	var crest := TextureRect.new()
	crest.name = "GateCrest"
	crest.texture = Crest.faction_texture(fac)
	crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	crest.custom_minimum_size = Vector2(ui.px(44), ui.px(44))
	crest.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	crest.tooltip_text = str(C.FACTIONS[fac].get("n", ""))
	top.add_child(crest)
	var tpl := str(C.FACTIONS[fac].get("boss", ""))
	if not C.HULLS.has(tpl): return
	var ship := {"tpl": tpl, "uid": "gate-" + tpl}
	var art := YardPortrait.make_card_portrait(top, C, ship, Vector2i(ui.px(280), ui.px(80)))
	var well := FleetCardStrip.art_well(C, ship, art, SYTheme.new(), ui.k)
	well.name = "GateFlagship"
	well.set_meta("picture", true)
	well.custom_minimum_size = Vector2(ui.px(196), ui.px(58))
	well.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	well.mouse_filter = Control.MOUSE_FILTER_PASS
	well.tooltip_text = "%s\n%s" % [C.HULLS[tpl].get("n", ""), gate_command(fac)]
	top.add_child(well)


# What clears this sector, in one sentence. The last gate opens on the Hollow Sun itself.
static func objective(C, fac: String, sector: int) -> String:
	var flagship := str(C.HULLS.get(C.FACTIONS[fac].get("boss", ""), {}).get("n", ""))
	if flagship == "":
		flagship = "enemy flagship"
	flagship = "the " + flagship.trim_prefix("The ")
	if sector >= SECTORS:
		return "Destroy %s to break through to the Hollow Sun." % flagship
	return "Destroy %s to open the jump gate." % flagship


# What the gate flagship fires once a battle, for the hovers on its picture and its faction.
static func gate_command(fac: String) -> String:
	return "Flagship Command. " + str(GATE_SAYS[fac]["command"]) if GATE_SAYS.has(fac) else ""


# Where the gate is fought: the last column of the region's route, in the map's own words. "" with no region.
static func gate_field(C, region: String) -> String:
	var leg = C.regionMap(region, JUMPS - 1, JUMPS)
	if not C.MAP_NAME.has(leg): return ""
	if C.RUN is Dictionary and int(float(C.z0(C.RUN.get("sector")))) >= SECTORS:
		return "Gate battlefield: %s. " % View.finale_place_label(C, C.finale_map_place(null, leg))
	return "Gate battlefield: %s. " % C.MAP_NAME[leg]


# The battlefield most of this region's jumps are fought in: {leg, label, emblem, pills, detail}, or {} with no route. It
# counts the map's own columns ("Jump 3 of 7"), because the four legs of a route do not cover the same number of them.
static func route_hazard(C, region: String) -> Dictionary:
	var legs := range(JUMPS).map(func(col): return C.regionMap(region, col, JUMPS)).filter(func(leg): return HAZARDS.has(leg))
	if legs.is_empty():
		return {}
	var best = legs[0]
	for leg in legs:
		if legs.count(leg) > legs.count(best): best = leg
	var row: Dictionary = HAZARDS[best]
	var folds: bool = float(C.TB["MOVE_RULES"].get(str(C.RUN.get("fac", "")), {}).get("over", 1)) == 0.0 if C.RUN != null else false
	if best == "belt" and folds: row = row.merged(FOLD_BELT, true)
	return {"leg": str(best), "label": row["label"], "emblem": row["emblem"], "pills": row["pills"],
		"detail": "%s on %d of %d jumps. %s" % [row["on"], legs.count(best), JUMPS, row["rule"]]}


# Issue 4907 (note_008): read-only 6A persistent-pursuit cue for the active living Hunter.
static func hunter_pursuit(C) -> String:
	var N = View.hunter_read(C)
	if not (N is Dictionary) or C.jt(N.get("dead")) or float(C.z0(N.get("met"))) >= 3.0: return ""
	if C.jt(View.hunter_beh(C, N).get("revive")):
		return "Final hunt" if C.jt(N.get("revived")) else "Rebuilds once when destroyed"
	return "Pursues until destroyed"


# This sector's own Hunter: {name, pills, detail, pursuit}, or {} with none. C.hunterRead only reads: a screen never builds a
# commander (RULEBOOK 9.9). The clock is taught after the first battle, so until then the hover leaves it out.
static func route_hunter(C) -> Dictionary:
	var N = C.hunterRead()
	if not (N is Dictionary) or not C.FACTIONS.has(N.get("fac")): return {}
	var fleet := str(C.FACTIONS[N["fac"]]["n"])
	if C.jt(N.get("dead")): return {"name": fleet, "pills": [["", "No Hunter this sector", &"good"]], "detail": "", "pursuit": ""}
	var gate: bool = C.hunterBossOnly(N)
	var detail := "%s came back and waits beside the flagship." if gate else "%s. You fight one Hunter this sector before the flagship battle."
	if not gate and int(C.RUN.get("stats", {}).get("battles", 0)) >= 1:
		detail += " Winning fills the Hunter clock and can bring it sooner."
	return {"name": fleet, "detail": detail % C.hunterFull(N), "pursuit": hunter_pursuit(C),
		"pills": [["hunter_clock", "1 fight this sector", &"threat"], ["gate_skull", "At the gate", &"neutral"] if gate else ["move", "On the route", &"neutral"]]}


# The Hunter you just left, when a later sector is theirs again: {label, pills, detail, now}, or {}. In an old save the
# same Hunter can already hold this sector (now), and then the row says what changed.
static func next_hunter(C, d: Dictionary) -> Dictionary:
	var lesson := View.hunter_lesson(C, d)
	if lesson.is_empty(): return {}
	var learned: Array = LESSONS[d["adapt"]] if LESSONS.has(d["adapt"]) else ["", str(C.hunterAdaptName(d["adapt"], d["adaptFac"]))]
	learned = learned + [&"bad"]
	var detail := "%s. %s" % lesson
	if C.hunterAssignSlot() == d["adaptFac"]:
		return {"label": "Hunter", "pills": [["next", "Adapted this sector", &"threat"], learned], "detail": detail, "now": true}
	var back: int = C.RUN["hunterAssign"].find(d["adaptFac"], int(C.RUN["sector"])) + 1
	return {"label": "Next Hunter", "pills": [["next", "Back in Sector %s" % C.roman(back), &"threat"], learned], "detail": detail, "now": false}


# The sector's condition as pills, every figure read from its SECTOR_CONDS row. None with no condition.
static func condition_pills(C, cond, is_ch: bool) -> Array:
	var out := []
	if not (cond is Dictionary): return out
	if cond.has("war"): out.append(["fleet_slot", "Reinforcements on the route", &"neutral"])
	match str(cond.get("terr", "")):
		"storm": out.append(["storm_eye", "More ion storms", &"bad"])
		"neb": out.append_array([["cloak", "More nebulae", &"neutral"], ["focus", "-15 aim into them", &"neutral"]])
		"debris": out.append_array([["breach", "More debris", &"neutral"], ["focus", "-10 aim into it", &"neutral"]])
	if cond.has("regen"): out.append(["shield_mark", "-%s shield recharge" % C.pct(1.0 - float(cond["regen"])), &"neutral"])
	if cond.has("price"): out.append(["shop_price", "+%s %s prices" % [C.pct(float(cond["price"]) - 1.0), "cradle" if is_ch else "shop"], &"bad"])
	if cond.has("repair"): out.append(["repair", "-%s hull %s" % [C.pct(1.0 - float(cond["repair"])), "regrown" if is_ch else "repaired"], &"bad"])
	if cond.has("cred"): out.append(["salvage_pay", "+%s pay" % C.pct(cond["cred"]), &"money"])
	return out


static func transit_repair_rate(C, cond) -> float:
	var heat_mult: float = 0.5 if (C != null and C.heatOn("h_repair")) else 1.0
	var raw_rep = cond.get("repair") if cond is Dictionary else null
	var cond_mult: float = float(C.or_(raw_rep, 1)) if C != null else (float(raw_rep) if raw_rep != null else 1.0)
	return 0.4 * (heat_mult * cond_mult)


# One row on the dialog's grid behind its mark. tier 1 is what you fight for and against, tier 2 what the sector adds. edge
# is the 3 px bar down the row's left side, on the same line as the bar beside your admiral's words. Only the gate fleet
# (its faction's colour) and the Hunter (red) wear one, and every row keeps its room, so the marks line up.
static func _row(label: String, col: Color, screen: String, k: float, mark: Control, tier := 2, edge := Color.TRANSPARENT) -> Array:
	var row: Array = Dialog.row(label, col, screen, k)
	var tall := T3.px(NAME_LINE if tier == 1 else T3.PILL_HEIGHT, k)
	var said: Label = row[0].get_child(0)
	said.custom_minimum_size.y = tall
	said.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mark.name = "RowMark"
	mark.custom_minimum_size = Vector2(T3.px(MARK, k), tall)
	mark.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var bar := ColorRect.new()
	bar.name = "RowEdge"
	bar.color = edge
	bar.custom_minimum_size.x = maxi(2, T3.px(3, k))
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for lead: Control in [mark, bar]:
		row[0].add_child(lead)
		row[0].move_child(lead, 0)
	row[0].add_theme_constant_override("separation", T3.px(12, k))
	row[0].set_meta("briefing_tier", tier)
	return row


# One to three facts, side by side. They wrap to a second line only in a window too narrow for the dialog's own width.
static func _pills(cells: Array, k: float) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.name = "RowPills"
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.add_theme_constant_override("h_separation", T3.px(8, k))
	flow.add_theme_constant_override("v_separation", T3.px(6, k))
	for cell: Array in cells:
		flow.add_child(_threat(cell, k) if cell[2] == &"threat" else RewardCard.pill(cell[1], cell[2], k, cell[0]))
	return flow


# The kit's pill in the Hunter's red. The kit keeps that red out of its own tones, since nothing but the Hunter may wear it.
static func _threat(cell: Array, k: float) -> PanelContainer:
	var red := T3.colour(&"hunter")
	var pill := RewardCard.pill(cell[1], &"bad", k, cell[0])
	pill.self_modulate = Color(0.65 + red.r * 0.35, 0.65 + red.g * 0.35, 0.65 + red.b * 0.35)
	pill.set_meta("t3_pill_tone", &"threat")
	var icon := pill.find_child("PillIcon", true, false) as TextureRect
	if icon != null: icon.self_modulate = red
	var figure := pill.find_child("PillFigure", true, false) as Label
	if figure != null: figure.add_theme_color_override("font_color", red)
	return pill


# The Hunter's own sign, as the map draws a sure meeting: a solid diamond in Hunter red.
static func _hunter_mark(k: float) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func(): T3.draw_diamond(c, c.size * 0.5, T3.px(9, k), T3.colour(&"hunter"), k))
	return c


# The gate fleet and this sector's Hunter (tier 1), then a rule, then one line of pills each (tier 2): the jump's gains
# (Sector II on), the condition when there is one, the route's hazard and the Hunter who comes back later, all on one label
# column.
static func conditions_strip(ui, enemy_fac: String, F: Dictionary, cond, intro: bool, is_ch: bool, region := "", returning := {}, hunter := {}) -> PanelContainer:
	var C = ui.C
	var k: float = ui.k
	var screen := "Sector intro"
	var dim := T3.colour(&"text_dim")
	var red := T3.colour(&"hunter")
	var p := PanelContainer.new()
	p.set_meta("keep", true)
	p.set_meta("conditions_strip", true)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var rows := Dialog.column(8, k)
	p.add_child(rows)
	var says: Dictionary = GATE_SAYS.get(enemy_fac, {"pills": [], "rule": ""})
	var gate := _row("Gate fleet", T3.colour(&"text"), screen, k, RewardCard.mark("gate_skull", k, T3.colour(&"text")), 1, ui._fac_bar_col(enemy_fac))
	gate[0].set_meta("gate_fleet", true)
	gate[1].add_child(_named(ui, str(F.get("n", "")), says["pills"], screen,
		"%s\n%s\n%sStops on the way can hold other fleets." % [says["rule"], gate_command(enemy_fac), gate_field(C, region)]))
	rows.add_child(gate[0])
	if not hunter.is_empty():
		var met := _row("Hunter", red, screen, k, _hunter_mark(k), 1, red)
		met[0].set_meta("route_hunter", true)
		var met_detail := str(hunter["detail"])
		var pursuit := str(hunter.get("pursuit", ""))
		if pursuit != "" and met_detail != "" and not met_detail.contains(pursuit):
			met_detail += " " + pursuit + "."
		met[1].add_child(_named(ui, hunter["name"], hunter["pills"], screen, met_detail))
		rows.add_child(met[0])
	rows.add_child(T3.tick_divider(k, T3.UTILITY, true))
	if not intro:
		var mended: String = C.pct(transit_repair_rate(C, cond))
		var gains := _row("Jump gains", dim, screen, k, RewardCard.mark("next", k, T3.colour(&"progress")))
		gains[0].set_meta("jump_gains", true)
		gains[1].add_child(_explained(ui, _pills([["cp_slot", "+3 command points", &"good"],
			["transit_repair", "+%s %s" % [mended, "carapace" if is_ch else "hull"], &"good"]], k),
			"Your fleet limit rises by 3 command points. Surviving ships %s of their %s on the jump." % [("regrow " if is_ch else "repair ") + mended, "carapace" if is_ch else "hull"]))
		rows.add_child(gains[0])
	var effects := condition_pills(C, cond, is_ch)
	if not effects.is_empty():
		var called := str(cond["n"])
		var state := _row(called, T3.colour(&"text"), screen, k, RewardCard.mark(CONDITION_MARKS.get(called, "next"), k, T3.colour(&"warn")))
		state[0].set_meta("sector_condition", called)
		state[1].add_child(_explained(ui, _pills(effects, k), CONDITION_RULES.get(called, View.condition_detail(C, cond))))
		rows.add_child(state[0])
	var hazard := route_hazard(C, region)
	if not hazard.is_empty():
		var art := GS.region_emblem(hazard["emblem"], k * 0.7) if hazard["emblem"] != "" else T3.glyph(k, &"warn")   # a 40 px emblem in the 26 px column
		var route := _row(hazard["label"], dim, screen, k, art)
		route[0].set_meta("route_hazard", hazard["leg"])
		route[1].add_child(_explained(ui, _pills(hazard["pills"], k), hazard["detail"]))
		rows.add_child(route[0])
	if not returning.is_empty():
		# On the map a hollow diamond is only a possible meeting, so a Hunter of a later sector takes the arrow instead.
		var mark := _hunter_mark(k) if returning["now"] else RewardCard.mark("next", k, red)
		var back := _row(returning["label"], red, screen, k, mark)
		back[0].set_meta("hunter_strip", true)
		back[1].add_child(_explained(ui, _pills(returning["pills"], k), returning["detail"]))
		rows.add_child(back[0])
	return p


# A fleet's name over its pills.
static func _named(ui, fleet: String, cells: Array, screen: String, detail: String) -> Control:
	var body := Dialog.column(4, ui.k)
	var name := Kit.role_label(fleet, screen, "briefing", ui.k, UiF2.TEXT_BRIGHT, GS.sheet_medium(), "field")
	name.custom_minimum_size.y = T3.px(NAME_LINE, ui.k)
	name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	body.add_child(name)
	body.add_child(_pills(cells, ui.k))
	return _explained(ui, body, detail)


# A row's words and pills with their full rule on hover or focus. explain_chip.gd is built round a label, so it gets an
# empty one, hidden, and the row's own body beside it.
static func _explained(ui, body: Control, detail: String) -> Control:
	if detail == "": return body
	var blank := Label.new()
	var chip: Control = ui._condition_chip(blank, detail)
	blank.hide()
	chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chip.add_child(body)
	return chip


# One spoken line, or a plain story note when nobody is named.
static func _voice(ui, v: VBoxContainer, line: String, screen: String, forced: String) -> void:
	if not ui._is_comms_quote(line):
		var note: Array = Dialog.accent(T3.colour(&"edge"), ui.k)
		Dialog.words(note[1], line, screen, "voice", ui.k, T3.colour(&"text_quiet"))
		v.add_child(note[0])
		return
	var parsed: Array = ui._parse_comms_quote(line)
	var col: Color = T3.colour(&"hunter") if forced == "hunter" else ui._comms_accent(parsed[0], str(ui.C.RUN.get("fac", "")))
	var quote: Array = Dialog.accent(col, ui.k)
	quote[0].set_meta("comms_box", true)
	var face := _face(ui, str(parsed[0]))
	if face != null:
		quote[0].add_child(face)
		quote[0].move_child(face, 1)
	quote[1].add_child(Kit.role_label(str(parsed[0]).to_upper(), screen, "speaker", ui.k, col.lerp(UiF2.TEXT_BRIGHT, 0.5), GS.sheet_medium(), "hint"))
	Dialog.words(quote[1], str(parsed[1]), screen, "voice", ui.k, UiF2.TEXT_BRIGHT)
	v.add_child(quote[0])


# The speaker's painting, when the speaker is the run's own admiral. Anyone else speaks by name alone.
static func _face(ui, speaker: String) -> TextureRect:
	var id := str(ui.C.RUN.get("admiral", ""))
	if not ui.C.ADMIRALS.has(id) or str(ui.C.ADMIRALS[id].get("n", "")) != speaker: return null
	var face := TextureRect.new()
	face.name = "AdmiralFace"
	face.texture = Portraits.face(id)
	face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	face.clip_contents = true
	face.custom_minimum_size = Vector2(ui.px(44), ui.px(44))   # small, so the whole quote always shows
	face.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return face if face.texture != null else null


# The folded drawer: who the gate fleet is, why you are here, any Hunter flavor transmission, and how a route works.
# What the sector's condition does is on its own row in the orders, with its full rule on hover (issue 4299).
static func _dossier(ui, F: Dictionary, intro: bool, is_ch_run: bool, run_fac: String, enemy_fac: String, screen: String, adapt_quote := "") -> Control:
	var box := Dialog.column(8, ui.k)
	box.set_meta("keep", true)
	box.set_meta("enemy_dossier_drawer", true)
	box.add_child(ui.sec_head("Enemy dossier", str(F["n"]).to_upper(), T3.text_safe(ui._fac_bar_col(enemy_fac))))
	Dialog.words(box, str(F.get("blurb", "")), screen, "briefing", ui.k, T3.colour(&"text"))
	if adapt_quote != "":
		var quote_row: Array = Dialog.accent(T3.colour(&"hunter"), ui.k)
		if ui._is_comms_quote(adapt_quote):
			var parsed: Array = ui._parse_comms_quote(adapt_quote)
			quote_row[1].add_child(Kit.role_label(str(parsed[0]).to_upper(), screen, "speaker", ui.k, T3.colour(&"hunter").lerp(UiF2.TEXT_BRIGHT, 0.5), GS.sheet_medium(), "hint"))
			Dialog.words(quote_row[1], str(parsed[1]), screen, "voice", ui.k, UiF2.TEXT_BRIGHT)
		else:
			Dialog.words(quote_row[1], adapt_quote, screen, "voice", ui.k, T3.colour(&"text_quiet"))
		box.add_child(quote_row[0])
	var lore := Dialog.column(8, ui.k)
	lore.set_meta("story_block", true)
	lore.add_child(ui.sec_head("Your route"))
	if intro:
		Dialog.words(lore, STAKES.get(run_fac, "Three contested sectors lie between your fleet and the Hollow Sun."), screen, "briefing", ui.k, T3.colour(&"text"))
		Dialog.words(lore, ui.ROUTE_TEACHING, screen, "briefing", ui.k, T3.colour(&"text_quiet"))
	else:
		Dialog.words(lore, "The jump gate opens onto fresh dark. Our bio-fleet knits torn carapace in transit." if is_ch_run
			else "The enemy flagship is gone and the jump gate is yours. Damage-control crews work across the fleet before the next contact.",
			screen, "briefing", ui.k, T3.colour(&"text"))
	box.add_child(lore)
	box.visible = false
	return box


static func _dossier_toggle(ui, drawer: Control, orders: Control) -> Button:
	var b := Button.new()
	b.text = "Enemy Dossier"
	T3.button(b, ui.k)
	Kit.wire_sound(b, "quiet")
	b.set_meta("disclosure", "Enemy dossier")
	b.set_meta("dossier_footer_btn", true)
	b.size_flags_vertical = Control.SIZE_SHRINK_END
	b.custom_minimum_size.y = T3.px(46, ui.k)
	b.pressed.connect(func():
		var open := not drawer.visible
		var sc: ScrollContainer = ui._modal_scroll
		# The dialog holds the height it opened with while the dossier is up (campaign_ui.gd _modal): nothing jumps.
		if open: sc.set_meta("held_height", sc.custom_minimum_size.y)
		else: sc.remove_meta("held_height")
		sc.scroll_vertical = 0
		drawer.visible = open
		orders.visible = not open
		b.text = "Hide Dossier" if open else "Enemy Dossier")
	return b
