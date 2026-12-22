extends RefCounted
## Victory Salvage: the "victory" and "defeat_report" card above its footer, the tow cap prune, the spoils fold and
## the wreck ledger hook. Moved out of campaign_ui.gd by issue 4259. Every node goes straight onto the host's dialog
## column, on the one Tier 3 frame, in the kit's colours (issue 4269). Killmail, the captain escape words, the finishing footer, _wreck_ledger and the ledger footer hook
## stay on the host.

const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const AfterAction = preload("res://ui/campaign/after_action_report.gd")
# Issue 1402, layout A (Ryan's pick): the wreck ledger list. Picks are preview only until Confirm salvage.
const WreckLedger = preload("res://ui/campaign/wreck_ledger.gd")
const BONE := UiF2.TEXT_PRIMARY     # the kit's text, text_quiet, text_dim, progress and danger (T3.MEANING)
const BONE2 := UiF2.TEXT_SECONDARY
const BONE3 := UiF2.TEXT_MUTED
const VERD := GS.VERD
const BLOOD := UiF2.HULL_LOW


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
	var title := "Defeat" if not victory else ("Victory / Flagship destroyed" if d["kind"] == "boss" else "Victory")
	v.add_child(Kit.label(title.to_upper(), 40, ui.k, UiF2.TEXT_BRIGHT, GS.sheet_name()))
	if str(d.get("beat3Debrief", "")) != "": p.call(d["beat3Debrief"], VERD)
	var finale: bool = d.get("finale", false)
	if finale:
		# Issue 4049 Package 2A: one combined payoff replaces the old three-way pick
		h2.call("Victory payoff")
		p.call("The campaign win pays once, into the run debrief.")
		var option: Dictionary = C.VICTORY_REWARDS[C.VICTORY_REWARD_ID]
		ui.add(v, ui.choice(option.n, option.d, "rewardNext", C.VICTORY_REWARD_ID, acts))
		v.add_child(ui._modal_rule())
	var extra_line: String = str(d.get("extra", ""))
	if not sm.is_empty():
		var tally: String = "" if victory else C.numstr(sm["kills"]) + " enemy ship" + ("" if int(sm["kills"]) == 1 else "s") + " destroyed in " + C.numstr(sm["rounds"]) + " round" + ("" if float(sm["rounds"]) == 1 else "s") + "."
		var pay_tip := ""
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
			tally = ui.c("+", VERD) + ui.n_(C.numstr(pay + spoils), VERD) + ui.c(unit + ".", VERD)
			var tip_bits := PackedStringArray(["Battle pay +" + C.numstr(pay)])
			for sp in spoil_parts:
				tip_bits.append(str(sp["label"]) + " +" + C.numstr(float(sp["amount"])))
			pay_tip = " · ".join(tip_bits) + unit + "."
		if not tally.is_empty():
			var tally_lbl: RichTextLabel = ui.rich(tally, 17)
			tally_lbl.name = "VictoryTally"
			tally_lbl.tooltip_text = pay_tip
			v.add_child(tally_lbl)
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
	var report_data := AfterAction.source(sm, R)
	var report_host: VBoxContainer = v
	# Every victory, with or without a wreck to pick, reads the same: one MVP and losses line, then the whole report and
	# its quiet facts behind one link, never between the player and the reward (issue 4269).
	var no_protocol: bool = victory and not finale and not sm.is_empty() and not (R.get("boons") as Array).is_empty() \
		and (sm.get("boonStats", {}) as Dictionary).is_empty()
	if victory:
		var rows := AfterAction.fleet_rows(report_data.get("ship_rollups", {}))
		if not rows.is_empty():
			var best := AfterAction.mvp(AfterAction.with_fleet_facts(rows, C))
			var summary: Label = ui.lbl("MVP  %s  ·  %s  |  Losses  %d" % [best.ship_name, best.captain.full_name, lost.size()], 18, BONE, GS.medium())
			summary.name = "SalvageSummary"
			v.add_child(summary)
		if no_protocol or not rows.is_empty():
			report_host = Kit.disclosure(v, "Full battle report", "Modals", ui.k)
			report_host.name = "BattleReportDetails"
	var has_table := AfterAction.append(ui, report_host, report_data, width, ui._report_killmail)
	if no_protocol:
		Kit.append_text(report_host, "No protocol triggered this battle. Check the Fleet protocols section on a ship to see what sets each one off.", screen, "body", ui.k, BONE3)
	if not lost.is_empty(): p.call("Lost: " + ", ".join(lost) + ".", BLOOD)
	for line in fates: p.call(line, BONE2)
	if victory and not d["wrecks"].is_empty(): salvage_choices(ui, v, d["wrecks"], acts)
	var tstats: Dictionary = sm.get("treeStats", {}) if sm.get("treeStats") is Dictionary else {}
	if not tstats.is_empty():
		var tks = tstats.keys(); tks.sort(); var tls = []
		for key in tks: tls.append(ui._tree_name(str(key)) + " x" + C.numstr(tstats[key]))
		p.call("Lineage in action: " + ", ".join(PackedStringArray(tls)) + ".", VERD)
	if d.get("flagName", "") != "": p.call("The admiral transfers the flag to " + C.ship_with_article(str(d["flagName"])) + ". Its refit goes with it.", VERD)
	if not has_table:
		for x in sm.get("xp", []): v.add_child(ui.rich("• " + ui.esc(x["cap"]["full_name"]) + " (" + ui.esc(x["ship"]) + "): +" + C.numstr(x["xp"]) + " experience" + ((" " + ui.c("promoted to " + str(C.RANKS[int(x["cap"]["rank"])]), VERD)) if x["up"] else ""), 18))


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
	v.add_child(ui._wreck_ledger)
	ui._wreck_ledger.build(ui, wrecks, acts)
