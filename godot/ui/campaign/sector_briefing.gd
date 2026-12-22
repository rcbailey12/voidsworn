extends RefCounted
## Sector Briefing: the "intro" and "sector" dialog body (issue 3649, moved out of campaign_ui.gd by issue 4259).
## Issue 4269 (Ryan's pick U3A, Playtest 7 note 001 "2 lore paragraphs bury mission intel"): orders first, inside the
## dialog's one Tier 3 frame. The objective leads, then the aligned intel rows (what the jump gave you, who holds the gate,
## the sector's conditions, the route's main hazard), then your admiral on this enemy. The lore and the route teaching wait
## in the Enemy dossier drawer. The sector detail vars stay on the host, which adds the finishing action.

const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const View = preload("res://campaign/campaign_view.gd")

const WIDTH := 680.0   # design px: the dialog's reading column
const SECTORS := 3
# A route leg's battlefield (campaign.gd regionMap): its plain name and the terrain whose rule it brings (TERRAIN_INFO).
const HAZARDS := {
	"storm": ["Ion storms", "storm"], "belt": ["Asteroid belts", "rock"], "graveyard": ["Wreck fields", "hulk"],
	"station": ["Stations", "station"], "planet": ["Planets", "planet"],
}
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
	v.add_child(head)
	var goal: Array = Dialog.row("Objective", T3.colour(&"act"), screen, ui.k)
	goal[0].set_meta("keep", true)
	goal[0].set_meta("briefing_objective", true)
	Dialog.words(goal[1], objective(C, fac, sector), screen, "briefing", ui.k, UiF2.TEXT_BRIGHT, GS.sheet_medium())
	v.add_child(goal[0])
	v.add_child(T3.tick_divider(ui.k))
	v.add_child(conditions_strip(ui, fac, F, d.get("cond"), intro, is_ch_run, region))
	v.add_child(T3.tick_divider(ui.k))

	ui._sector_detail_run = R
	ui._sector_detail_number = sector
	ui._sector_extra = ui._story_text().split("\n", false)
	var lesson := View.hunter_lesson(C, d) if md["kind"] == "sector" else []
	if not lesson.is_empty():
		_hunter_strip(ui, v, lesson, str(d.get("adaptLine", "")).strip_edges(), screen)
	for line in ui._sector_extra:
		var cleaned := str(line).strip_edges()
		if cleaned.is_empty(): continue
		_voice(ui, v, cleaned, screen, "")

	var drawer := _dossier(ui, F, d.get("cond"), intro, is_ch_run, str(R.get("fac", "")), fac, screen)
	v.add_child(drawer)
	var foot: HBoxContainer = ui.hbox(10)
	foot.set_meta("modal_actions", true)
	foot.add_child(_dossier_toggle(ui, drawer))
	foot.add_child(ui.spacer())
	return foot


# What clears this sector, in one sentence. The last gate opens on the Hollow Sun itself.
static func objective(C, fac: String, sector: int) -> String:
	var flagship := str(C.HULLS.get(C.FACTIONS[fac].get("boss", ""), {}).get("n", ""))
	if flagship == "":
		flagship = "enemy flagship"
	flagship = "the " + flagship.trim_prefix("The ")
	if sector >= SECTORS:
		return "Destroy %s to break through to the Hollow Sun." % flagship
	return "Destroy %s to open the jump gate." % flagship


# The enemy's rule in at most two short sentences: the rule's own first sentence, and the shields it lacks. The rest of a
# faction's rule is about flying it, not meeting it.
static func gate_rule(C, fac: String) -> String:
	var rule: Dictionary = C.TB.get("FAC_RULES", {}).get(fac, {})
	var text := str(rule.get("d", ""))
	if text == "":
		return ""
	var cut := text.find(". ")
	var lead := text if cut < 0 else text.left(cut + 1)
	if not lead.contains("no shields") and text.contains("no shields"):
		lead += " No shields."
	return "%s: %s" % [str(rule.get("n", "")), lead]


# The battlefield most of this region's route is fought in: [what, how it plays], or [] with no route.
static func route_hazard(C, region: String) -> Array:
	var route: Array = C.REGIONS.get(region, {}).get("route", [])
	var best := ""
	for leg in route:
		if HAZARDS.has(leg) and (best == "" or route.count(leg) > route.count(best)):
			best = str(leg)
	if best == "":
		return []
	var terrain: Dictionary = C.TB.get("TERRAIN_INFO", {}).get(HAZARDS[best][1], {})
	return ["%s on %d of %d route legs" % [HAZARDS[best][0], route.count(best), route.size()], str(terrain.get("fx", ""))]


static func cond_effects(cond, is_ch: bool) -> PackedStringArray:
	if not (cond is Dictionary): return []
	match str(cond.get("n", "")):
		"Scarcity": return ["Cradle costs +20%" if is_ch else "Shops +20%", "Regrowth -25%" if is_ch else "Repairs -25%", "Pay +25%"]
		"Ion season": return ["Shield recharge -25%"]
		"Dark sector": return ["Extra nebula", "Nebula aim -15"]
		"Wreck belt": return ["Extra debris", "Debris aim -10", "Pay +15%"]
		"War zone": return ["Reinforcements active", "Pay +20%"]
	return [str(cond.get("n", ""))]


static func transit_repair_rate(C, cond) -> float:
	var heat_mult: float = 0.5 if (C != null and C.heatOn("h_repair")) else 1.0
	var raw_rep = cond.get("repair") if cond is Dictionary else null
	var cond_mult: float = float(C.or_(raw_rep, 1)) if C != null else (float(raw_rep) if raw_rep != null else 1.0)
	return 0.4 * (heat_mult * cond_mult)


# The intel rows: the jump's gains (Sector II on), the gate fleet, the conditions and the route's hazard, on one label column.
# The gate row names who HOLDS the gate. It never says every stop fights them: about one fight in five is a rival's.
static func conditions_strip(ui, enemy_fac: String, F: Dictionary, cond, intro: bool, is_ch: bool, region := "") -> PanelContainer:
	var C = ui.C
	var screen := "Sector intro"
	var p := PanelContainer.new()
	p.set_meta("keep", true)
	p.set_meta("conditions_strip", true)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var rows := Dialog.column(12, ui.k)
	p.add_child(rows)
	if not intro:
		var gains: Array = Dialog.row("Jump gains", T3.colour(&"progress"), screen, ui.k)
		var words := "Command points +3 · %s +%s" % ["Regrowth" if is_ch else "Transit repairs", C.pct(transit_repair_rate(C, cond))]
		gains[1].add_child(_explained(ui, words, screen, T3.colour(&"progress"),
			"Your fleet can field more ships, and surviving ships recover damage on the jump between sectors."))
		rows.add_child(gains[0])
	var gate: Array = Dialog.row("Gate fleet", T3.colour(&"text_dim"), screen, ui.k)
	var verb := "hold" if enemy_fac in ["glasswrights", "hullbreakers"] else "holds"
	gate[1].add_child(_explained(ui, "%s %s the gate" % [F.get("n", ""), verb], screen, UiF2.TEXT_BRIGHT,
		"The gate fight is against this fleet. Stops on the way can hold other fleets."))
	var rule := gate_rule(C, enemy_fac)
	if rule != "":
		Dialog.words(gate[1], rule, screen, "detail", ui.k, T3.colour(&"text_quiet"), null, "hint")
	rows.add_child(gate[0])
	var effects := cond_effects(cond, is_ch)
	var state: Array = Dialog.row(str(cond["n"]) if cond is Dictionary else "Conditions", T3.colour(&"text_dim"), screen, ui.k)
	if effects.is_empty():
		Dialog.words(state[1], "Clear lanes", screen, "briefing", ui.k, UiF2.TEXT_BRIGHT)
	else:
		state[1].add_child(_explained(ui, " · ".join(effects), screen, UiF2.TEXT_BRIGHT, View.condition_detail(C, cond)))
	rows.add_child(state[0])
	var hazard := route_hazard(C, region)
	if not hazard.is_empty():
		var route: Array = Dialog.row("Route hazard", T3.colour(&"text_dim"), screen, ui.k)
		Dialog.words(route[1], hazard[0], screen, "briefing", ui.k, UiF2.TEXT_BRIGHT)
		if hazard[1] != "":
			Dialog.words(route[1], hazard[1], screen, "detail", ui.k, T3.colour(&"text_quiet"), null, "hint")
		rows.add_child(route[0])
	return p


# Words with their full rule on hover or focus.
static func _explained(ui, text: String, screen: String, col: Color, detail: String) -> Control:
	var l := Kit.role_label(text, screen, "briefing", ui.k, col, GS.sheet_medium(), "body")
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
	quote[1].add_child(Kit.role_label(str(parsed[0]).to_upper(), screen, "speaker", ui.k, col.lerp(UiF2.TEXT_BRIGHT, 0.5), GS.sheet_medium(), "hint"))
	Dialog.words(quote[1], str(parsed[1]), screen, "voice", ui.k, UiF2.TEXT_BRIGHT)
	v.add_child(quote[0])


static func _hunter_strip(ui, v: VBoxContainer, lesson: Array, quote: String, screen: String) -> void:
	var col := T3.colour(&"hunter")
	var strip: Array = Dialog.accent(col, ui.k)
	strip[0].set_meta("hunter_strip", true)
	strip[1].add_child(Kit.role_label("HUNTER · ADAPTED TO YOU", screen, "speaker", ui.k, col, GS.sheet_medium(), "hint"))
	Dialog.words(strip[1], str(lesson[0]), screen, "detail", ui.k, UiF2.TEXT_BRIGHT)
	Dialog.words(strip[1], str(lesson[1]), screen, "detail", ui.k, T3.colour(&"text_quiet"))
	v.add_child(strip[0])
	if quote != "":
		_voice(ui, v, quote, screen, "hunter")


# The folded drawer: who the gate fleet is, what the condition does in full, why you are here and how a route works.
static func _dossier(ui, F: Dictionary, cond, intro: bool, is_ch_run: bool, run_fac: String, enemy_fac: String, screen: String) -> Control:
	var box := Dialog.column(8, ui.k)
	box.set_meta("keep", true)
	box.set_meta("enemy_dossier_drawer", true)
	box.add_child(T3.tick_divider(ui.k))
	box.add_child(ui.sec_head("Enemy dossier", str(F["n"]).to_upper(), ui._fac_bar_col(enemy_fac)))
	Dialog.words(box, str(F.get("blurb", "")), screen, "briefing", ui.k, T3.colour(&"text"))
	if cond is Dictionary:
		Dialog.words(box, "%s: %s" % [cond["n"], View.condition_detail(ui.C, cond)], screen, "detail", ui.k, T3.colour(&"text_quiet"))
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


static func _dossier_toggle(ui, drawer: Control) -> Button:
	var b := Button.new()
	b.text = "Enemy dossier"
	T3.button(b, ui.k)
	Kit.wire_sound(b, "quiet")
	b.toggle_mode = true
	b.set_meta("disclosure", "Enemy dossier")
	b.set_meta("dossier_footer_btn", true)
	b.size_flags_vertical = Control.SIZE_SHRINK_END
	b.custom_minimum_size.y = T3.px(46, ui.k)
	b.pressed.connect(func():
		drawer.visible = not drawer.visible
		b.button_pressed = drawer.visible
		b.text = "Hide dossier" if drawer.visible else "Enemy dossier")
	return b
