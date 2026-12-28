extends RefCounted
## Victory Salvage: the "victory" and "defeat_report" card above its footer, the tow cap prune, the spoils fold and
## the wreck ledger hook. Moved out of campaign_ui.gd by issue 4259. Every node goes straight onto the host's dialog
## column, on the one Tier 3 frame, in the kit's colours (issue 4269). Killmail, the captain escape words, the finishing footer, _wreck_ledger and the ledger footer hook
## stay on the host.

const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const AfterAction = preload("res://ui/campaign/after_action_report.gd")
const VictoryFleet = preload("res://ui/campaign/victory_fleet.gd")
const RewardCard = preload("res://ui/campaign/reward_card.gd")
const WreckLedger = preload("res://ui/campaign/wreck_ledger.gd")
const BONE := UiF2.TEXT_PRIMARY     # the kit's text, text_quiet, text_dim, progress and danger (T3.MEANING)
const BONE2 := UiF2.TEXT_SECONDARY
const BONE3: Color = T3.MEANING[&"text_dim"]
const VERD := GS.VERD
const BLOOD: Color = T3.MEANING[&"danger"]


# A tow the fleet's command cap cannot take is not offered.
static func prune_tow_acts(ui, d, acts: Array) -> void:
	var C = ui.C
	for i in range(d["wrecks"].size()):
		var wreck = d["wrecks"][i]
		if C.jt(wreck["yield"].get("tow")) and C.wreck_tow_over_cap(wreck):
			acts.erase(ui._find(acts, "takeSalvage", str(i) + ":tow"))


# The card down to its finishing footer, which the host adds.
static func build(ui, v: VBoxContainer, md: Dictionary, acts: Array, width: float, screen: String) -> void:
	var C = ui.C
	var d = md["data"]
	var R = C.RUN
	var h2 = func(t: String): v.add_child(ui._plain(t.to_upper(), screen, "title", BONE, ui.font_goth, "display"))
	var p = func(t: String, col: Color = BONE): Kit.append_text(v, t, screen, "story" if md["kind"] == "event" else "body", ui.k, col)
	var sm: Dictionary = d.get("summary", {})
	var victory: bool = md["kind"] == "victory"
	var title := "Victory" if victory else "Defeat"
	var heading := Kit.label(title.to_upper(), 40, ui.k, UiF2.TEXT_BRIGHT, GS.sheet_name(), false)
	var pay_host := v
	var pills: HBoxContainer = ui.hbox(8) if victory else null
	if victory:
		var head: HBoxContainer = ui.hbox(18)
		head.add_child(heading)
		if d["kind"] == "boss": head.add_child(Kit.label("Flagship destroyed", 20, ui.k, UiF2.TEXT_SECONDARY, GS.sheet_medium(), false))
		pay_host = ui.vbox(4)
		pay_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pills.name = "VictoryTally"
		pills.alignment = BoxContainer.ALIGNMENT_END
		pay_host.add_child(pills)
		head.add_child(pay_host)
		v.add_child(head)
		v.add_child(T3.tick_divider(ui.k))
	else:
		v.add_child(heading)
	if str(d.get("beat3Debrief", "")) != "": p.call(d["beat3Debrief"], VERD)
	var finale: bool = d.get("finale", false)
	if finale:
		# Issue 4049 Package 2A: one combined payoff replaces the old three-way pick
		h2.call("Victory payoff")
		var option: Dictionary = C.VICTORY_REWARDS[C.VICTORY_REWARD_ID]
		ui.add(v, ui.choice(option.n, option.d, "rewardNext", C.VICTORY_REWARD_ID, acts))
		v.add_child(ui._modal_rule())
	var extra_line: String = str(d.get("extra", ""))
	if victory and sm.has("kills"):
		pills.add_child(T3.stat_pill(C.numstr(sm["kills"]), "kill" if int(sm["kills"]) == 1 else "kills", &"neutral", "skull", ui.k))
		pills.add_child(T3.stat_pill(C.numstr(sm["rounds"]), "round" if int(sm["rounds"]) == 1 else "rounds", &"neutral", "", ui.k))
		pills.add_child(VictoryFleet.renown(ui, d["kind"], sm["kills"]))
	if not sm.is_empty():
		var tally: String = "" if victory else C.numstr(sm["kills"]) + " enemy ship" + ("" if int(sm["kills"]) == 1 else "s") + " destroyed in " + C.numstr(sm["rounds"]) + " round" + ("" if float(sm["rounds"]) == 1 else "s") + "."
		if victory and not finale:
			# Issue 4030 R3 (Ryan: one clean credit total): battle pay and the node's spoils read as one figure; the split
			# is the line's hover.
			var biomass: bool = d.get("econ") is Dictionary and d["econ"].has("bio")
			var unit: String = " biomass" if biomass else " credits"
			var pay := float(d["econ"]["bio"] if biomass else d["credits"])
			var split := spoils_split(extra_line, unit)
			var spoils: float = split[0]
			extra_line = split[1]
			var spoil_parts: Array = split[2]
			var tip_bits := PackedStringArray(["Battle pay +" + C.numstr(pay)])
			for sp in spoil_parts:
				tip_bits.append(str(sp["label"]) + " +" + C.numstr(float(sp["amount"])))
			var paid := T3.stat_pill("+" + C.numstr(pay + spoils), "biomass" if biomass else "cr", &"money", "bio_cost" if biomass else "credit_cost", ui.k, " · ".join(tip_bits) + unit + ".")
			paid.name = "VictoryPay"
			pills.add_child(paid)
			pills.move_child(paid, mini(2, pills.get_child_count() - 1))
		if not tally.is_empty():
			var tally_lbl: RichTextLabel = ui.rich(tally, 17)
			tally_lbl.name = "VictoryTally"
			pay_host.add_child(tally_lbl)
	# Issue 4546: the free patch every win gives (with the stop's own repair, when it paid one). No figure, no line.
	var patch := float(d.get("fieldPatch", 0.0))
	if victory and patch > 0.0:
		Kit.append_text(pay_host, "Field patch: +%s %s across the fleet." % [C.numstr(patch), "carapace" if R["fac"] == "chorus" else "hull"], screen, "body", ui.k, VERD)
		(pay_host.get_child(-1) as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var report_data := AfterAction.source(sm, R)
	var rows := AfterAction.fleet_rows(report_data.get("ship_rollups", {}))
	var report_host: VBoxContainer = v
	var strip := build_strip(ui, sm, not victory)
	if victory and not rows.is_empty():
		# One line: what the build did, and the whole report behind one link (issue 4269). An open report takes the next line.
		var row: HFlowContainer = ui.flow(8)
		row.name = "SalvageSummary"
		v.add_child(row)
		if strip != null: row.add_child(strip)
		report_host = Dialog.fold(row, "Full battle report", "Modals", ui.k)
		report_host.name = "BattleReportDetails"
		report_host.custom_minimum_size.x = Kit.px(width - 2, ui.k)
		v.add_child(VictoryFleet.build(ui, rows, d))
	elif strip != null: v.add_child(strip)
	var fates := PackedStringArray()
	var lost := PackedStringArray()
	if victory and not sm.get("lost", []).is_empty():
		var escape_line: String = ui._escape_line(str(R["fac"]))
		for loss in sm["lost"]:
			var ship_name: String = C.ship_with_article(str(loss["ship"]))
			if C.loss_captain_escaped(loss):
				lost.append(ship_name)
				fates.append(escape_line % str(loss["cap"]["full_name"]))
			else:
				lost.append(ship_name + " and " + str(loss["cap"]["full_name"]))
	var econ: Dictionary = d["econ"] if d.get("econ") is Dictionary else {}   # issue 1178: faction economies on the victory card
	if econ.has("cullet"): p.call("Cullet from the lost glass: +" + C.numstr(econ["cullet"]) + " credits.", VERD)
	if econ.has("core"): p.call("Mind-stamp recovered: the " + str(C.HULLS[econ["core"]]["n"]) + " can be rebuilt at a shipyard.", VERD)
	if extra_line != "": p.call(extra_line, VERD)
	if str(d.get("salvage", "")) != "": p.call(str(d["salvage"]), VERD)   # issue 4049 Package 2A: cash-only salvage is collected for you
	for line in d.get("weaknessConfirmed", []): p.call(line, VERD)
	var has_table := AfterAction.append(ui, report_host, report_data, width, ui._report_killmail)
	var toll: HFlowContainer = ui.flow(8); v.add_child(toll); toll.visible = not lost.is_empty()   # the fates share the loss's row
	toll.add_child(ui.lbl("Lost: " + ", ".join(lost) + ".", 17, BLOOD))
	for line in fates: toll.add_child(ui.lbl(line, 17, BONE2))
	if victory and not d["wrecks"].is_empty(): salvage_choices(ui, v, d["wrecks"], acts)
	if d.get("flagName", "") != "": p.call("The admiral transfers the flag to " + C.ship_with_article(str(d["flagName"])) + ". Its refit goes with it.", VERD)
	if not has_table:
		for x in sm.get("xp", []):
			var cap: Dictionary = x["cap"]
			var line := "• %s (%s): +%s experience" % [ui.esc(cap["full_name"]), ui.esc(x["ship"]), C.numstr(x["xp"])]
			if x["up"]:
				if not C.jt(cap.get("fac")) and R is Dictionary:
					cap = {"fac": R.get("fac"), "rank": cap.get("rank")}
				line += " " + ui.c("promoted to " + ui.esc(C.rankName(cap)), VERD)
			v.add_child(ui.rich(line, 18))


# YOUR BUILD: the 3 protocols or lineage skills that fired most, each with its count. The hover lists every one. Null when none fired.
# Defeat asks for all_skills: every lineage skill that acted stays on the face.
static func build_strip(ui, sm: Dictionary, all_skills := false) -> Control:
	var C = ui.C
	var fired := []   # [name, count, icon, colour, 1 for a protocol]
	for id in sm["boonStats"] if sm.get("boonStats") is Dictionary else {}:
		var boon: Dictionary = C.BOONS.get(id, {})
		if boon.is_empty() or int(sm["boonStats"][id]) < 1: continue
		var patron: String = boon["p"] if C.jt(boon.get("p")) else boon["duo"][0]
		fired.append([boon["n"], int(sm["boonStats"][id]), RewardCard.RewardFace.of(C, "boon", id)["icon"], Color(str(C.PATRONS[patron]["col"])), 1])
	for key in sm["treeStats"] if sm.get("treeStats") is Dictionary else {}:
		if int(sm["treeStats"][key]) > 0: fired.append([ui._tree_name(str(key)), int(sm["treeStats"][key]), "command", BONE2, 0])
	fired.sort_custom(func(a, b): return [b[4], b[1], a[0]] < [a[4], a[1], b[0]])
	if fired.is_empty(): return null
	var strip := T3.recess(PanelContainer.new(), ui.k)
	strip.name = "BuildStrip"
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.tooltip_text = "\n".join(fired.map(func(f): return "%s: %d" % [f[0], f[1]]))
	var line: HFlowContainer = ui.flow(18)
	strip.add_child(line)
	line.add_child(Kit.label("YOUR BUILD", 17, ui.k, BONE3, GS.sheet_medium(), false))
	for f in fired.slice(0, 3) + fired.slice(3).filter(func(more): return all_skills and more[4] == 0):
		var one: HBoxContainer = ui.hbox(6)
		one.add_child(RewardCard.mark(f[2], ui.k, f[3], true))
		one.add_child(Kit.label(f[0], 18, ui.k, BONE, GS.medium(), false))
		one.add_child(ui.num("x%d" % f[1], 18, UiF2.TEXT_BRIGHT))
		line.add_child(one)
	return strip


# Issue 4030 R3: fold the node's "Spoils: +N <unit>." and any "Vault spoils: +N <unit>." clauses (campaign.gd winBattle)
# into [total_spoils, the rest of the extra line, matched parts], so the victory card shows one total with the split on
# hover. Only spoils in the same purse fold in; unrelated clauses (field repair, vault refit) stay visible.
static var _spoils_re: RegEx = null   # not GPU: compiled text pattern


static func spoils_split(extra: String, unit: String) -> Array:
	if _spoils_re == null:
		_spoils_re = RegEx.create_from_string("(?:^|(?<=\\s))(Vault spoils|Spoils): \\+([0-9][0-9,.]*)( [a-z]+)\\.")
	var total := 0.0
	var parts: Array[Dictionary] = []
	var keep := ""
	var pos := 0
	for m in _spoils_re.search_all(extra):
		if m.get_string(3) != unit:
			continue
		keep += extra.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var amt := float(m.get_string(2).replace(",", ""))
		total += amt
		parts.append({"label": m.get_string(1), "amount": amt})
	if parts.is_empty():
		return [0.0, extra, []]
	keep += extra.substr(pos)
	while keep.contains("  "):
		keep = keep.replace("  ", " ")
	return [total, keep.strip_edges(), parts]


# Sets the host's _wreck_ledger: the host's key input, its footer hook and the audio check read it there.
static func salvage_choices(ui, v: VBoxContainer, wrecks: Array, acts: Array) -> void:
	ui._wreck_ledger = WreckLedger.new()
	ui._wreck_ledger.aside = v.find_child("VictoryFleet", false, false)
	v.add_child(ui._wreck_ledger)
	ui._wreck_ledger.build(ui, wrecks, acts)
