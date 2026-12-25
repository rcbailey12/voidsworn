extends RefCounted
## Sector Briefing: the "intro" and "sector" dialog body (issue 3649, moved out of campaign_ui.gd by issue 4259).
## Issue 4269 (Ryan's pick U3A, Playtest 7 note 001 "2 lore paragraphs bury mission intel"): orders first, inside the
## dialog's one Tier 3 frame. Issues 4439 (Playtest 9 note 011) and 4526 read them in two tiers, each row led by its mark:
## the objective, the gate fleet and this sector's own Hunter large, then under a rule one short line each for what the jump
## gave you, the sector's condition, the route's main hazard and the Hunter who comes back later. The solid diamond and the
## red are the Hunter's alone. Then your admiral on this enemy. Full rules are on the hover (or focus); the lore and the route teaching wait in the Enemy dossier, which takes the orders' place inside the same frame (issue 4299): the dialog keeps its size, so
## its top edge and the button under the cursor never move. The sector detail vars stay on the host, which adds the
## finishing action.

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

const WIDTH := 680.0   # design px: the dialog's reading column
const SECTORS := 3
const JUMPS := 7   # columns on a sector map (campaign.gd genSector), the "of 7" its header counts
# A route leg's battlefield (campaign.gd regionMap): its plain name, the terrain whose rule it brings (TERRAIN_INFO), that
# rule in one line, and the region emblem that draws it ("" for the warning sign).
const HAZARDS := {
	"storm": ["Ion storms", "storm", "Ion storms: lose 10 shield a turn and 10 aim.", "nebula"],
	"belt": ["Asteroid belts", "rock", "Asteroids block fire. Crossing costs 1 extra move.", "frontier"],
	"graveyard": ["Wreck fields", "hulk", "Wrecks block fire. Crossing costs 1 extra move.", "boneyard"],
	"station": ["Stations", "station", "Stations block movement and fire.", ""],
	"planet": ["Planets", "planet", "Planets block movement and fire.", "world"],
}
# The gate fleet in 10 words or fewer a line: how it fights, that rule's mark, and its flagship's one Command. A flagship
# always fires the second step of CMD_POW, so CMD_TEXT (the first step) would understate it. campaign_ui_pt9_check.gd holds
# every figure to the rules.
const GATE_SAYS := {
	"sunward": ["Flank guns hit 45% harder after moving 2 hexes.", "battery", "Once: its whole fleet hits 45% harder for a round."],
	"hullbreakers": ["Heavy rams and rocket salvos. No lances.", "ram", "Once: +3 movement, +1 turn, and your aim drops 20."],
	"glasswrights": ["Unstruck ships refill shields. They cannot Brace.", "shield", "Once: shields refill, hull damage halves for a round."],
	"eclipse": ["A lost ship reassembles next round. No shields.", "restart", "Once: every ship repairs 35% of its hull."],
	"chorus": ["Ships regrow every round. No shields.", "bio", "Once: every ship repairs 35% of its hull."],
	"meridian": ["Ships near the command ship focus fire. Kill it first.", "command", "Once: the whole fleet fires a free volley, 25% stronger."],
}
const CONDITION_MARKS := {"Scarcity": "salvage", "Ion season": "surge", "Dark sector": "cloak", "Wreck belt": "hull", "War zone": "battery"}
# The hovers that say what SECTOR_CONDS leaves out: cover shields the ship inside it, and the gate draws no reinforcements.
const CONDITION_RULES := {
	"Dark sector": "Thick nebulae choke every battlefield. A ship inside one is 15 points harder to hit, yours or theirs, and shoots out as normal.",
	"Wreck belt": "Old wreckage litters every battlefield. A ship inside debris is 10 points harder to hit, yours or theirs. Every battle pays 15% more.",
	"War zone": "Every fight on the route draws reinforcements for one side or the other. The gate fight does not. Every battle pays 20% more.",
}
const MARK := 26.0   # design px: the mark column that leads every row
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
	var kicker := "SECTOR %s OF %s · %s" % [C.roman(sector), C.roman(SECTORS), "ROUTE BRIEFING" if intro else "JUMP COMPLETE"]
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


# The enemy's whole rule, by name, for the hover.
static func gate_rule(C, fac: String) -> String:
	var rule: Dictionary = C.TB.get("FAC_RULES", {}).get(fac, {})
	return "%s: %s\n" % [rule.get("n", ""), rule["d"]] if rule.has("d") else ""


# What the gate flagship fires once a battle, for the hovers on its picture and its faction.
static func gate_command(fac: String) -> String:
	return "Flagship Command. " + str(GATE_SAYS[fac][2]) if GATE_SAYS.has(fac) else ""


# Where the gate is fought: the last column of the region's route, in the map's own words. "" with no region.
static func gate_field(C, region: String) -> String:
	var leg = C.regionMap(region, JUMPS - 1, JUMPS)
	return "Gate battlefield: %s. " % C.MAP_NAME[leg] if C.MAP_NAME.has(leg) else ""


# The battlefield most of this region's jumps are fought in: [its HAZARDS key, the hover], or [] with no route. It counts
# the map's own columns ("Jump 3 of 7"), because the four legs of a route do not cover the same number of them.
static func route_hazard(C, region: String) -> Array:
	var legs := range(JUMPS).map(func(col): return C.regionMap(region, col, JUMPS)).filter(func(leg): return HAZARDS.has(leg))
	if legs.is_empty():
		return []
	var best = legs[0]
	for leg in legs:
		if legs.count(leg) > legs.count(best): best = leg
	var terrain: Dictionary = C.TB.get("TERRAIN_INFO", {}).get(HAZARDS[best][1], {})
	return [str(best), "%s on %d of %d jumps. %s" % [HAZARDS[best][0], legs.count(best), JUMPS, terrain.get("fx", "")]]


# This sector's own Hunter: {name, line, detail}, or {} with none. C.hunterRead only reads: a screen never builds a
# commander (RULEBOOK 9.9). The clock is taught after the first battle, so until then the hover leaves it out.
static func route_hunter(C) -> Dictionary:
	var N = C.hunterRead()
	if not (N is Dictionary) or not C.FACTIONS.has(N.get("fac")): return {}
	var fleet := str(C.FACTIONS[N["fac"]]["n"])
	if C.jt(N.get("dead")): return {"name": fleet, "line": "Dead. No Hunter this sector.", "detail": ""}
	var fought := int(C.RUN.get("stats", {}).get("battles", 0)) >= 1
	return {"name": fleet, "line": "Waits at the gate beside the flagship." if C.hunterBossOnly(N) else "Meets you on the route, not at the gate.",
		"detail": str(C.hunterMeetingLine(N)) if fought
			else "%s. You meet one Hunter every sector, at the latest before the rest stop." % C.hunterFull(N)}


# The Hunter you just left, when a later sector is theirs again: {label, words, detail, now}, or {}. In an old save the
# same Hunter can already hold this sector (now), and then the row says what changed.
static func next_hunter(C, d: Dictionary) -> Dictionary:
	var lesson := View.hunter_lesson(C, d)
	if lesson.is_empty(): return {}
	var learned := str(C.hunterAdaptName(d["adapt"], d["adaptFac"]))
	var detail := "%s. %s" % lesson
	if C.hunterAssignSlot() == d["adaptFac"]:
		return {"label": "Hunter", "words": "Adapted: %s." % learned, "detail": detail, "now": true}
	var back: int = C.RUN["hunterAssign"].find(d["adaptFac"], int(C.RUN["sector"])) + 1
	return {"label": "Next Hunter", "words": "Returns in Sector %s with %s." % [C.roman(back), learned], "detail": detail, "now": false}


static func cond_effects(cond, is_ch: bool) -> PackedStringArray:
	if not (cond is Dictionary): return []
	match str(cond.get("n", "")):
		"Scarcity": return ["Cradle costs +20%" if is_ch else "Shops +20%", "Regrowth -25%" if is_ch else "Repairs -25%", "Pay +25%"]
		"Ion season": return ["More ion storms", "Shield recharge -25%"]
		"Dark sector": return ["More nebulae", "Ships inside 15 harder to hit"]
		"Wreck belt": return ["More debris", "Ships inside 10 harder to hit", "Pay +15%"]
		"War zone": return ["Reinforcements on route fights", "Pay +20%"]
	return [str(cond.get("n", ""))]


static func transit_repair_rate(C, cond) -> float:
	var heat_mult: float = 0.5 if (C != null and C.heatOn("h_repair")) else 1.0
	var raw_rep = cond.get("repair") if cond is Dictionary else null
	var cond_mult: float = float(C.or_(raw_rep, 1)) if C != null else (float(raw_rep) if raw_rep != null else 1.0)
	return 0.4 * (heat_mult * cond_mult)


# One row on the dialog's grid behind its mark. tier 1 is what you fight for and against, tier 2 what the sector adds.
static func _row(label: String, col: Color, screen: String, k: float, mark: Control, tier := 2) -> Array:
	var row: Array = Dialog.row(label, col, screen, k)
	mark.custom_minimum_size = Vector2.ONE * T3.px(MARK, k)
	mark.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row[0].add_child(mark)
	row[0].move_child(mark, 0)
	row[0].add_theme_constant_override("separation", T3.px(12, k))
	row[0].set_meta("briefing_tier", tier)
	return row


# The Hunter's own sign, as the map draws a sure meeting: a solid diamond in Hunter red.
static func _hunter_mark(k: float) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func(): T3.draw_diamond(c, c.size * 0.5, T3.px(9, k), T3.colour(&"hunter"), k))
	return c


# The gate fleet and this sector's Hunter (tier 1), then a rule, then one line each (tier 2): the jump's gains (Sector II
# on), the condition, the route's hazard and the Hunter who comes back later, all on one label column.
static func conditions_strip(ui, enemy_fac: String, F: Dictionary, cond, intro: bool, is_ch: bool, region := "", returning := {}, hunter := {}) -> PanelContainer:
	var C = ui.C
	var k: float = ui.k
	var screen := "Sector intro"
	var p := PanelContainer.new()
	p.set_meta("keep", true)
	p.set_meta("conditions_strip", true)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var rows := Dialog.column(8, k)
	p.add_child(rows)
	var gate := _row("Gate fleet", T3.colour(&"text"), screen, k, GS.stop_key("boss", k), 1)
	gate[1].add_child(_explained(ui, str(F.get("n", "")), screen, UiF2.TEXT_BRIGHT,
		"%s\n%s%sStops on the way can hold other fleets." % [gate_command(enemy_fac), gate_rule(C, enemy_fac), gate_field(C, region)], "field"))
	if GATE_SAYS.has(enemy_fac):
		var rule := HBoxContainer.new()
		rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rule.add_theme_constant_override("separation", T3.px(8, k))
		var icon := RewardCard.mark(GATE_SAYS[enemy_fac][1], k, T3.colour(&"text"))
		icon.texture = RewardCard.Icons.glyph(GATE_SAYS[enemy_fac][1], true)   # the heavy cut: thin lines fade at this size
		icon.custom_minimum_size = Vector2.ONE * T3.px(20, k)
		rule.add_child(icon)
		Dialog.words(rule, GATE_SAYS[enemy_fac][0], screen, "detail", k, T3.colour(&"text"))
		gate[1].add_child(rule)
	rows.add_child(gate[0])
	if not hunter.is_empty():
		var met := _row("Hunter", T3.colour(&"hunter"), screen, k, _hunter_mark(k), 1)
		met[0].set_meta("route_hunter", true)
		if hunter["detail"] != "": met[1].add_child(_explained(ui, hunter["name"], screen, UiF2.TEXT_BRIGHT, hunter["detail"], "field"))
		else: Dialog.words(met[1], hunter["name"], screen, "briefing", k, UiF2.TEXT_BRIGHT, GS.sheet_medium(), "field")
		Dialog.words(met[1], hunter["line"], screen, "detail", k, T3.colour(&"text"))
		rows.add_child(met[0])
	rows.add_child(T3.tick_divider(k, T3.UTILITY, true))
	if not intro:
		var gains := _row("Jump gains", T3.colour(&"text_dim"), screen, k, RewardCard.mark("move", k, T3.colour(&"progress")))
		var words := "Command points +3 · %s +%s" % ["Regrowth" if is_ch else "Transit repairs", C.pct(transit_repair_rate(C, cond))]
		gains[1].add_child(_explained(ui, words, screen, T3.colour(&"progress"),
			"Your fleet can field more ships, and surviving ships recover damage on the jump between sectors."))
		rows.add_child(gains[0])
	var effects := cond_effects(cond, is_ch)
	var called := str(cond["n"]) if cond is Dictionary else "Conditions"
	var state := _row(called, T3.colour(&"text_dim"), screen, k, RewardCard.mark(CONDITION_MARKS.get(called, "next"), k, T3.colour(&"text_quiet")))
	if effects.is_empty():
		Dialog.words(state[1], "Clear lanes", screen, "briefing", k, T3.colour(&"text"))
	else:
		state[1].add_child(_explained(ui, " · ".join(effects), screen, T3.colour(&"text"), CONDITION_RULES.get(called, View.condition_detail(C, cond))))
	rows.add_child(state[0])
	var hazard := route_hazard(C, region)
	if not hazard.is_empty():
		var emblem: String = HAZARDS[hazard[0]][3]
		var art := GS.region_emblem(emblem, k * 0.7) if emblem != "" else T3.glyph(k, &"warn")   # a 40 px emblem in the 26 px column
		var route := _row("Route hazard", T3.colour(&"text_dim"), screen, k, art)
		route[1].add_child(_explained(ui, HAZARDS[hazard[0]][2], screen, T3.colour(&"text"), hazard[1]))
		rows.add_child(route[0])
	if not returning.is_empty():
		# On the map a hollow diamond is only a possible meeting, so a Hunter of a later sector takes the arrow instead.
		var mark := _hunter_mark(k) if returning["now"] else RewardCard.mark("next", k, T3.colour(&"hunter"))
		var back := _row(returning["label"], T3.colour(&"hunter"), screen, k, mark)
		back[0].set_meta("hunter_strip", true)
		back[1].add_child(_explained(ui, returning["words"], screen, T3.colour(&"text"), returning["detail"]))
		rows.add_child(back[0])
	return p


# Words with their full rule on hover or focus.
static func _explained(ui, text: String, screen: String, col: Color, detail: String, style := "body") -> Control:
	var l := Kit.role_label(text, screen, "briefing", ui.k, col, GS.sheet_medium(), style)
	var chip: Control = ui._condition_chip(l, detail)
	chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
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
