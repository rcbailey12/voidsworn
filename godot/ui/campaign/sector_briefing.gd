extends RefCounted
## Sector Briefing: the "intro" and "sector" dialog body and its Sector conditions strip (issue 3649).
## Moved out of campaign_ui.gd unchanged (issue 4259). Every node goes straight onto the host's dialog column, so
## the host's _well_text pass, focus and layout see the same tree. The sector detail vars stay on the host.

const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const View = preload("res://campaign/campaign_view.gd")
const BONE := GS.TEXT
const BONE2 := GS.TEXT2
const BONE3 := GS.TEXT3
const VERD := GS.VERD
const BLOOD := GS.BLOOD
const EMBER := GS.EMBER
const ALERT := GS.HUNTER


# The dialog body down to its footer row. Returns the footer row (the Enemy dossier toggle and a spacer) unattached:
# the host adds the finishing action (Plot a course) and then the row, in the same order as before.
static func build(ui, v: VBoxContainer, md: Dictionary, screen: String) -> HBoxContainer:
	var C = ui.C
	var d = md["data"]
	var R = C.RUN
	var F = C.FACTIONS[d["fac"]]
	var intro: bool = md["kind"] == "intro"
	var is_ch_run: bool = str(R.get("fac", "")) == "chorus"
	var map_region = R["map"].get("region", "")   # the fallback, read first as before (GDScript evaluates it eagerly)
	var region := str(d.get("region", map_region))
	var region_name := str(C.REGIONS.get(region, {}).get("n", ""))
	var sec_hdr: VBoxContainer = ui.vbox(4); sec_hdr.set_meta("keep", true); sec_hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sec_kicker: String = ("SECTOR " + str(C.roman(R["sector"])) + (" · SECTOR BRIEFING" if intro else " · JUMP COMPLETE")) if region_name != "" else ("SECTOR BRIEFING" if intro else "JUMP COMPLETE")
	var k_lbl: Label = ui._plain(sec_kicker.to_upper(), screen, "kicker", UiF2.EMBER_CORE, GS.medium(), "hint")
	k_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_hdr.add_child(k_lbl)
	var sec_title: String = region_name.to_upper() if region_name != "" else ("SECTOR " + str(C.roman(R["sector"]))).to_upper()
	var t_lbl: Label = ui._plain(sec_title, screen, "title", UiF2.TEXT_BRIGHT, ui.font_goth, "display")
	t_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_hdr.add_child(t_lbl)
	v.add_child(sec_hdr)
	var story_w = ui.blk(Color.TRANSPARENT, 14, 20, 16)
	story_w[0].set_meta("keep", true); story_w[0].set_meta("story_block", true)
	story_w[0].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var story_v: VBoxContainer = story_w[1]; story_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if intro:
		var stakes: String = str({
			"sunward": "Three contested sectors lie between the freezing worlds of the Vesper Reach and the Hollow Sun. Every week the Eclipse drains our stars, another outer colony goes dark.",
			"meridian": "Three contested sectors stand between Meridian space and the Hollow Sun. Order 41 is active, and the Directorate expects every remaining Lattice core secured.",
			"hullbreakers": "Three salvage-choked sectors separate the Ashfall belt from the Hollow Sun. R-5 Rook waits at the rim, and every clan wants first claim on the wrecks.",
			"chorus": "Three cold sectors lie between us and Ardent. Five warm cores pulse at the rim. Our bio-fleet moves inward.",
			"glasswrights": "Three contested sectors lie between your kiln-flock and Ardent's rim. The last primary lens still hangs above the dead star, waiting to be shut down.",
			"eclipse": "Three contested sectors separate the outer relays from Ardent's dark rim. The stellar frame stands ready to receive the remaining cores.",
		}.get(str(R.get("fac", "")), "Three contested sectors lie between your fleet and the Hollow Sun."))
		for block in Kit.text_blocks(stakes, Kit.text_cap(screen, "briefing")[0]):
			var sl: Label = ui._plain(block, screen, "briefing", BONE, null, "body")
			sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sl.add_theme_constant_override("line_spacing", ui.px(5))
			story_v.add_child(sl)
		for block in Kit.text_blocks(ui.ROUTE_TEACHING, Kit.text_cap(screen, "briefing")[0]):
			var rl: Label = ui._plain(block, screen, "briefing", BONE2, null, "body")
			rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			rl.add_theme_constant_override("line_spacing", ui.px(5))
			story_v.add_child(rl)
	else:
		var jump_txt := "The jump gate opens onto fresh dark. Our bio-fleet knits torn carapace in transit." if is_ch_run else "The enemy flagship is gone and the jump gate is yours. Damage-control crews work across the fleet before the next contact."
		for block in Kit.text_blocks(jump_txt, Kit.text_cap(screen, "briefing")[0]):
			var jl: Label = ui._plain(block, screen, "briefing", BONE, null, "body")
			jl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			jl.add_theme_constant_override("line_spacing", ui.px(5))
			story_v.add_child(jl)
	v.add_child(story_w[0])
	# Dedicated Tactical Conditions / Modifiers Strip (issue 3649)
	var cond_strip := conditions_strip(ui, str(d["fac"]), F, d.get("cond"), intro, is_ch_run)
	v.add_child(cond_strip)
	ui._sector_detail_run = R
	ui._sector_detail_number = int(R["sector"])
	ui._sector_extra = ui._story_text().split("\n", false)
	var adapt_quote := ""
	var lesson := View.hunter_lesson(C, d) if md["kind"] == "sector" else []
	if not lesson.is_empty():
		var aw = ui.blk(ALERT, 6, 16, 12); aw[0].set_meta("keep", true)
		aw[0].size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ah = ui.hbox(8); ah.add_child(ui.tagl("Hunter", ALERT, true))
		ah.add_child(ui.lbl("ADAPTED TO YOU", 17, BONE, GS.medium(), false))
		aw[1].add_child(ah)
		Kit.append_text(aw[1], lesson[0], screen, "detail", ui.k, BONE)
		Kit.append_text(aw[1], lesson[1], screen, "detail", ui.k, BONE2)
		adapt_quote = str(d.get("adaptLine", "")).strip_edges()
		v.add_child(aw[0])
	for line in ui._sector_extra:
		var cleaned := str(line).strip_edges()
		if cleaned.is_empty(): continue
		if ui._is_comms_quote(cleaned):
			var parsed: Array = ui._parse_comms_quote(cleaned)
			v.add_child(ui._comms_quote_box(parsed[0], parsed[1], screen, "voice", ui._comms_accent(parsed[0], str(R.get("fac", "")))))
		else:
			v.add_child(ui._event_callout(cleaned, screen, "voice", BONE2, UiF2.STEEL_BORDER, "body", 5))
	if adapt_quote != "":
		if ui._is_comms_quote(adapt_quote):
			var parsed_a: Array = ui._parse_comms_quote(adapt_quote)
			v.add_child(ui._comms_quote_box(parsed_a[0], parsed_a[1], screen, "voice", ALERT))
		else:
			v.add_child(ui._event_callout(adapt_quote, screen, "voice", BONE, ALERT, "body", 5))
	# Collapsible Enemy Dossier Drawer toggled by the styled footer action button (issue 3649)
	var dossier_box := PanelContainer.new()
	dossier_box.set_meta("keep", true); dossier_box.set_meta("enemy_dossier_drawer", true)
	dossier_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiF2.recess(dossier_box, ui.k, 16, 12, ui._fac_bar_col(str(d["fac"])))
	var dv: VBoxContainer = ui.vbox(8); dv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dv.add_child(ui.sec_head("Enemy dossier", str(F["n"]).to_upper(), BONE2))
	for block in Kit.text_blocks(str(F.get("blurb", "")), Kit.text_cap(screen, "briefing")[0]):
		var bl: Label = ui._plain(block, screen, "briefing", BONE, null, "body")
		bl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bl.add_theme_constant_override("line_spacing", ui.px(4))
		dv.add_child(bl)
	if d["cond"] != null:
		for block in Kit.text_blocks(str(d["cond"]["n"]) + ": " + View.condition_detail(C, d["cond"]), Kit.text_cap(screen, "detail")[0]):
			var cl2: Label = ui._plain(block, screen, "detail", BONE2, null, "body")
			cl2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cl2.add_theme_constant_override("line_spacing", ui.px(4))
			dv.add_child(cl2)
	dossier_box.add_child(dv)
	dossier_box.visible = false
	v.add_child(dossier_box)
	var dossier_btn := Kit.button("Enemy dossier", ui.k, "quiet", Callable(), 18.0)
	dossier_btn.toggle_mode = true
	dossier_btn.focus_mode = Control.FOCUS_ALL
	dossier_btn.set_meta("disclosure", "Enemy dossier")
	dossier_btn.set_meta("dossier_footer_btn", true)
	dossier_btn.pressed.connect(func():
		dossier_box.visible = not dossier_box.visible
		dossier_btn.button_pressed = dossier_box.visible
		dossier_btn.text = "Hide dossier" if dossier_box.visible else "Enemy dossier")
	var sec_foot: HBoxContainer = ui.hbox(10)
	sec_foot.set_meta("modal_actions", true)
	dossier_btn.size_flags_vertical = Control.SIZE_SHRINK_END
	sec_foot.add_child(dossier_btn)
	sec_foot.add_child(ui.spacer())
	return sec_foot


static func cond_chips(_ui, cond, is_ch: bool) -> Array:
	if cond == null or not (cond is Dictionary): return []
	var cn := str(cond.get("n", ""))
	match cn:
		"Scarcity":
			return [
				["Cradle costs +20%" if is_ch else "Shops +20%", EMBER, EMBER],
				["Regrowth -25%" if is_ch else "Repairs -25%", BLOOD, BLOOD],
				["Pay +25%", VERD, VERD],
			]
		"Ion season":
			return [["Shield recharge -25%", EMBER, EMBER]]
		"Dark sector":
			return [["Extra nebula", UiF2.STEEL_LIGHT, BONE], ["Nebula aim -15", EMBER, EMBER]]
		"Wreck belt":
			return [["Extra debris", UiF2.STEEL_LIGHT, BONE], ["Debris aim -10", EMBER, EMBER], ["Pay +15%", VERD, VERD]]
		"War zone":
			return [["Reinforcements active", EMBER, EMBER], ["Pay +20%", VERD, VERD]]
	return [[cn, EMBER, EMBER]]


static func transit_repair_rate(C, cond) -> float:
	var heat_mult: float = 0.5 if (C != null and C.heatOn("h_repair")) else 1.0
	var raw_rep = cond.get("repair") if cond is Dictionary else null
	var cond_mult: float = float(C.or_(raw_rep, 1)) if C != null else (float(raw_rep) if raw_rep != null else 1.0)
	return 0.4 * (heat_mult * cond_mult)


static func conditions_strip(ui, enemy_fac: String, F: Dictionary, cond, intro: bool, is_ch: bool) -> PanelContainer:
	var C = ui.C
	var p := PanelContainer.new()
	p.set_meta("keep", true); p.set_meta("conditions_strip", true)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiF2.recess(p, ui.k, 16, 12)
	var inner: VBoxContainer = ui.vbox(8); inner.mouse_filter = Control.MOUSE_FILTER_IGNORE; inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cond_tag := str(cond["n"]).to_upper() if (cond is Dictionary and str(cond.get("n", "")) != "") else "CLEAR LANES"
	inner.add_child(ui.sec_head("Sector conditions", cond_tag, EMBER if cond is Dictionary else BONE3))
	var chips: HFlowContainer = ui.flow(8); chips.add_theme_constant_override("v_separation", ui.px(8))
	chips.mouse_filter = Control.MOUSE_FILTER_IGNORE; chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chips.add_child(ui._tactical_chip("Held by " + str(F.get("n", "")), ui._fac_bar_col(enemy_fac), UiF2.TEXT_BRIGHT, "Defeat this faction's flagship to clear the jump gate."))
	if not intro:
		chips.add_child(ui._tactical_chip("Command points +3", VERD, VERD, "Your fleet can field more ships. Each ship uses command points."))
		var transit_rate := transit_repair_rate(C, cond)
		var transit_pct: String = C.pct(transit_rate) if C != null else (str(int(round(transit_rate * 100.0))) + "%")
		chips.add_child(ui._tactical_chip(("Regrowth +" if is_ch else "Transit repairs +") + transit_pct, VERD, VERD, "Surviving ships recover damage on the jump between sectors."))
	inner.add_child(chips)
	var effects := PackedStringArray()
	for ch in cond_chips(ui, cond, is_ch):
		effects.append(ch[0])
	if not effects.is_empty():
		inner.add_child(ui._condition_chip(ui.lbl(" · ".join(effects), 18, BONE), View.condition_detail(C, cond)))
	p.add_child(inner)
	return p
