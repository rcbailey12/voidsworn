extends SceneTree
## Issue 3352 run 4: every rule word and number the Shipyard R6 prints agrees with godot/rules/rules.gd.
## Astra's UI review (contrib/astra/reviews/ui_audit4_review_1213.md) found three errors on main: "Free 60-degree turns",
## a Fore tooltip that stayed -60 to +60 under Swivel Arc Mounts, and a 99% hit ceiling where battle caps at 95%.
## This check fails if any tooltip disagrees with the rules again:
##   1. Arc words: each weapon's "Arc:" line equals an independent probe of rules._in_arc_angle / _wide_fixed_arc,
##      with and without Swivel Arc Mounts, and names the penalty from the module's own fx.
##   2. Hit numbers: the row and hover hit chances equal rules.hitChance on a stub battle at 1 hex and at best range,
##      and a weapon with absurd accuracy prints the cap (HIT_CAP), never above it.
##   3. Turns: the TURNS hover says what rules.spendTurn charges (TURN_MP_COST), never "free"; a Chorus hull adds its
##      own MOVE_RULES words, and rules.spendTurn on a stub really is free only there.
##   4. Point defence words use PD_INTERCEPTS and PD_INTERCEPT_CHANCE.
##   5. Hull warning: 99% hull is never the danger colour; the yard, its fleet cards and the fleet manifest turn at the
##      same line as the battle ship plate (ship_plate.gd _hull_bar_color).
##   6. Remove every card: the four stat readouts have no frame. Kit roles: the arc bench is the one IDENTITY frame,
##      the other frames are UTILITY, all on the one shared gunmetal kit art (Ryan's unified UI, Dec 14 03:19 UTC).
##   7. Tabs and fleet cards are T3.wire_pick, orders are T3.button, Leave is T3.go, and no warm R6 or iron art is left;
##      every order's words hold 4.5:1 on the gunmetal face, Decommission's pale rust included (RULEBOOK 9.4).

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const Manifest := preload("res://ui/campaign/fleet_manifest.gd")
const BattleAPI := preload("res://rules/battle_api.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const ShipPlate := preload("res://ui/battle/ship_plate.gd")

const TEST_HULLS := ["cathedral", "c_marauder", "h_dominion", "i_song", "d_harvester", "b_razor"]

var C := Campaign.new()
var ui: CampaignUI
var rules
var fails := 0
var pd_checked := 0   # how many flak hovers had their point-defence lines checked


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty():
		printerr("FAIL: load_tables: " + err)
		quit(1)
		return
	rules = BattleAPI.RulesScript.new()
	var rerr: String = rules.load_tables(BattleAPI.TABLES_PATH)
	if not rerr.is_empty():
		printerr("FAIL: rules.load_tables: " + rerr)
		quit(1)
		return
	rules.B = {"terrain": {}, "round": 2, "tr": {}, "units": []}   # an empty board: no cover, no storms, no commands

	C.fixed_clock = true
	C.seed_rng(3352)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 212
	C.RUN["cpCap"] = 40
	C.RUN["fleet"].clear()
	for tpl in TEST_HULLS:
		var sh: Dictionary = C.newShip(tpl)
		sh["mods"] = []
		sh["cap"]["perks"] = []
		C.RUN["fleet"].append(sh)
	C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
	C.RUN["aspect"] = null

	_check_weapon_words()
	_check_standing_weapon_damage()
	_check_swivel_words()
	_check_hit_cap()
	_check_stat_words()
	_check_hull_line()
	await _check_screen()
	check(pd_checked > 0, "at least one test hull carries flak, so the point-defence lines were checked")

	if fails == 0:
		print("Issue 3352 shipyard rules text check: PASS")
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- 1, 2, 4: every weapon of every test hull
func _check_weapon_words() -> void:
	var nominal_below_1hex := 0
	for ship in C.RUN["fleet"]:
		var d: Dictionary = C.derive(ship)
		for w in d["weapons"]:
			var info: Dictionary = SYTheme.weapon_summary(C, d, w, rules)
			var tag := "%s %s" % [ship["tpl"], str(w.get("id", ""))]
			var tip: String = info["tooltip"]
			var want_arc := "Arc: %s (%s)" % [_arc_name(str(w["arc"])), _probe_words(str(w["arc"]), false)]
			check(tip.contains(want_arc), "%s arc words equal rules.gd (%s) in: %s" % [tag, want_arc, _one_line(tip)])
			check(not tip.contains("Swivel") and not tip.contains("Arc Mounts"), "%s names no swivel penalty without the module" % tag)
			# hit chance at 1 hex and at best range equals the battle's own hitChance
			var at1 := _battle_hit(d, w, 1)
			var at_best := _battle_hit(d, w, int(info["opt_range"]))
			check(int(info["base_hit"]) == at1, "%s 1-hex hit %d%% equals rules.hitChance %d%%" % [tag, int(info["base_hit"]), at1])
			check(int(info["best_hit"]) == at_best, "%s best-range hit %d%% equals rules.hitChance %d%%" % [tag, int(info["best_hit"]), at_best])
			check(str(info["summary_line"]).contains("%d%% hit at %d" % [at_best, int(info["opt_range"])]), "%s row prints the battle hit at best range: %s" % [tag, info["summary_line"]])
			check(tip.contains("%d%% at 1 hex" % at1), "%s hover prints the battle hit at 1 hex" % tag)
			# Artoo, PR 3873: the nominal range is where steeper falloff starts, not the best chance to hit (R560: 1 hex is easier)
			check(not tip.contains("best") and not str(info["summary_line"]).contains("best"), "%s never calls the nominal range the best: %s" % [tag, _one_line(tip)])
			if int(info["opt_range"]) > 1:
				check(tip.contains("%d%% at nominal range %d" % [at_best, int(info["opt_range"])]), "%s hover names the nominal-range hit: %s" % [tag, _one_line(tip)])
				check(tip.contains("steeper falloff starts past it"), "%s hover explains nominal as where steeper falloff starts" % tag)
				check(at_best <= at1, "%s nominal-range hit %d%% is never above the 1-hex hit %d%% (R560)" % [tag, at_best, at1])
				if at_best < at1:
					nominal_below_1hex += 1
			check(tip.contains("(always %d%% to %d%%)" % [int(rules.HIT_FLOOR), int(rules.HIT_CAP)]), "%s hover names the battle's hit limits" % tag)
			check(not tip.contains("99%"), "%s hover never names 99%%" % tag)
			if str(w["k"]) == "flak":
				var pd_head := "Point defense: %d intercepts a round." % int(rules.PD_INTERCEPTS)
				# rockets: range is to the protected ship and a failed roll spends nothing (rules.rocketDefense)
				var pd_rocket := "Rockets fired at a friendly ship within %d hexes of this one: each intercept downs a shot %d%% of the time (normal chance). A miss spends nothing." % [
					int(round(float(w["r"]))), int(round(float(rules.PD_INTERCEPT_CHANCE) * 100.0))]
				# wings: range is to the attacking wing and the volley always spends an intercept
				var pd_wing := "A wing within %d hexes of this ship that attacks a friendly ship: this gun fires at it, spending one intercept." % int(round(float(w["r"])))
				check(tip.contains(pd_head), "%s point defence names PD_INTERCEPTS: %s" % [tag, _one_line(tip)])
				check(tip.contains(pd_rocket), "%s rocket intercept words: protected-ship range, PD_INTERCEPT_CHANCE, misses free: %s" % [tag, _one_line(tip)])
				check(tip.contains(pd_wing), "%s wing intercept words: attacking-wing range, spends one intercept: %s" % [tag, _one_line(tip)])
				pd_checked += 1
	# the protected case: a farther nominal example with lower odds than 1 hex, so "best" would be wrong
	check(nominal_below_1hex > 0, "at least one weapon hits less at its nominal range than at 1 hex (got %d)" % nominal_below_1hex)


# ---------------------------------------------------------------- standing weapon damage parity with rules.gd (issue 4383)
func _check_standing_weapon_damage() -> void:
	var note := "Includes admiral, refit and protocol bonuses; battle flank, rear and crit bonuses apply in combat."
	# 1. broadPct (Admiral Vex: +15% on Port/Starboard flank weapons only)
	var saved_run: Dictionary = C.RUN.duplicate(true)
	C.newRun("vex", "sunward")
	var cat: Dictionary = C.newShip("cathedral")
	cat["mods"] = []
	cat["cap"]["perks"] = []
	C.RUN["fleet"] = [cat]
	C.RUN["flagUid"] = cat["uid"]
	C.RUN["aspect"] = null
	var d_vex: Dictionary = C.derive(cat)
	var saw_flank := false
	var saw_fore := false
	for w: Dictionary in d_vex["weapons"]:
		var info := SYTheme.weapon_summary(C, d_vex, w, rules)
		var base_dmg := float(w["dmg"])
		if str(w["arc"]) in ["P", "S"]:
			saw_flank = true
			check(is_equal_approx(SYTheme.weapon_dmg_mult(d_vex, w), 1.15), "Vex broadPct gives 1.15x on flank gun %s" % w["id"])
			check(is_equal_approx(float(info["per_shot"]), base_dmg * 1.15), "Vex flank weapon_summary per_shot reflects broadPct")
			check(str(info["tooltip"]).contains(note), "Vex flank tooltip notes standing bonuses")
		else:
			saw_fore = true
			check(is_equal_approx(SYTheme.weapon_dmg_mult(d_vex, w), 1.0), "Vex broadPct leaves non-flank gun %s at 1.0x" % w["id"])
			check(not str(info["tooltip"]).contains(note), "Unboosted non-flank gun omits standing bonus note")
	check(saw_flank and saw_fore, "cathedral has both flank and non-flank guns for broadPct check")

	# 2. lancePct (Admiral Sekhmar/Vessane + Starlight Lances protocol + crystal refit on Eclipse lance ship)
	C.META["admirals"]["sekhmar"] = true
	C.newRun("sekhmar", "eclipse")
	C.RUN["credits"] = 900
	C.RUN["boons"] = [{"id": "a_lance", "r": 0}]
	var zen: Dictionary = C.newShip("d_harvester")
	zen["mods"] = []
	zen["cap"]["perks"] = []
	C.RUN["fleet"] = [zen]
	C.RUN["flagUid"] = zen["uid"]
	C.RUN["aspect"] = null
	var d_lance: Dictionary = C.derive(zen)
	var lance_w: Dictionary = {}
	for w: Dictionary in d_lance["weapons"]:
		if str(w["k"]) == "lance":
			lance_w = w
			break
	check(not lance_w.is_empty(), "Eclipse zenith carries a lance for lancePct check")
	if not lance_w.is_empty():
		# Sekhmar: dmgPct +0.10, lancePct +0.20; Starlight Lances (r0): lancePct +0.35 -> 1.10 + 0.20 + 0.35 = 1.65x
		var expected_m := float(d_lance["dmg"]) + float(C.z0(d_lance["fx"].get("lancePct")))
		check(is_equal_approx(SYTheme.weapon_dmg_mult(d_lance, lance_w), expected_m) and expected_m > 1.60,
			"Sekhmar + Starlight Lances standing lance mult is %.2f (not bare %.2f)" % [expected_m, float(d_lance["dmg"])])
		var linfo := SYTheme.weapon_summary(C, d_lance, lance_w, rules)
		check(is_equal_approx(float(linfo["per_shot"]), float(lance_w["dmg"]) * expected_m),
			"weapon_summary prints full standing lance damage (%.1f vs %.1f)" % [float(linfo["per_shot"]), float(lance_w["dmg"]) * expected_m])
		check(str(linfo["tooltip"]).contains(note), "Sekhmar + Starlight Lances tooltip carries standing bonus note")
		# Fleet Manifest spec_lines matches SYTheme.weapon_summary 1:1
		var manifest_guns: Array = Manifest.spec_lines(C, zen).filter(func(l): return l["k"] == "gun")
		var want_cell := "%s × %s" % [C.numstr(lance_w["shots"]), C.numstr(snappedf(float(linfo["per_shot"]), 0.1))]
		check(manifest_guns.any(func(g): return g["cells"][1] == want_cell),
			"Fleet Manifest spec_lines matches Shipyard standing lance damage (%s in %s)" % [want_cell, str(manifest_guns.map(func(g): return g["cells"][1]))])
		# Hovering Lance focusing crystal (+25% lancePct) shows positive volley delta in PreviewOp
		var yard_stop := {"id": "SY-LANCE", "type": "shipyard", "stock": {"hulls": [], "cap": [], "mods": ["crystal"], "sold": []}}
		C.shipyardScreen(yard_stop)
		var fit_plan := PreviewOp.plan(C, "buyFitMod", zen["uid"], 0)
		var changes := PreviewOp.fit_changes(C, fit_plan)
		var volley_rows := changes.filter(func(r): return r["stat_key"] == "volley")
		check(volley_rows.size() == 1 and float(volley_rows[0]["delta"]) > 0.0 and volley_rows[0]["is_better"],
			"hovering crystal shows positive Volley delta in PreviewOp.fit_changes (%s)" % str(volley_rows))
		check(PreviewOp.volley(C.derive(fit_plan["ship"])) > PreviewOp.volley(d_lance),
			"PreviewOp.volley increases when crystal refit is fitted")

	# 3. torpPct (Torpedo magazine refit + e_war protocol on Harrow torpedo destroyer)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 900
	C.RUN["boons"] = [{"id": "e_war", "r": 0}]
	var har: Dictionary = C.newShip("harrow")
	har["mods"] = []
	har["cap"]["perks"] = []
	C.RUN["fleet"] = [har]
	C.RUN["flagUid"] = har["uid"]
	C.RUN["aspect"] = null
	var d_torp: Dictionary = C.derive(har)
	var torp_w: Dictionary = {}
	for w: Dictionary in d_torp["weapons"]:
		if str(w["k"]) == "torp":
			torp_w = w
			break
	check(not torp_w.is_empty(), "Harrow carries a torpedo for torpPct check")
	if not torp_w.is_empty():
		var expected_tm := float(d_torp["dmg"]) + float(C.z0(d_torp["fx"].get("torpPct")))
		check(is_equal_approx(SYTheme.weapon_dmg_mult(d_torp, torp_w), expected_tm) and expected_tm > 1.20,
			"e_war standing torpedo mult is %.2f" % expected_tm)
		C.shipyardScreen({"id": "SY-TORP", "type": "shipyard", "stock": {"hulls": [], "cap": [], "mods": ["magazine"], "sold": []}})
		var mag_plan := PreviewOp.plan(C, "buyFitMod", har["uid"], 0)
		var mag_volley := PreviewOp.fit_changes(C, mag_plan).filter(func(r): return r["stat_key"] == "volley")
		check(mag_volley.size() == 1 and float(mag_volley[0]["delta"]) > 0.0,
			"hovering Torpedo magazine shows positive Volley delta (%s)" % str(mag_volley))

	# 4. prowPct (Spearhead Refit / lancer flagship Aspect: +50% on Fore guns of flagship only)
	C.newRun("vex", "sunward")
	var flag_cat: Dictionary = C.newShip("cathedral")
	flag_cat["mods"] = []
	flag_cat["cap"]["perks"] = []
	C.RUN["fleet"] = [flag_cat]
	C.RUN["flagUid"] = flag_cat["uid"]
	C.RUN["aspect"] = "lancer"
	var d_prow: Dictionary = C.derive(flag_cat)
	var saw_prow := false
	for w: Dictionary in d_prow["weapons"]:
		if str(w["arc"]) == "F":
			saw_prow = true
			check(is_equal_approx(SYTheme.weapon_dmg_mult(d_prow, w), 1.5),
				"lancer Aspect prowPct applies +50%% to Fore gun %s (got %.2f)" % [w["id"], SYTheme.weapon_dmg_mult(d_prow, w)])
	check(saw_prow, "cathedral has a Fore gun for prowPct check")

	# 5. Bare Mk II and Mk III hulls with empty fx must NOT print the admiral/refit/protocol bonus note (R2 Opus #2)
	var bare_adm := ""
	for aid: String in C.ADMIRALS.keys():
		var afx: Variant = C.ADMIRALS[aid].get("fx")
		if not (afx is Dictionary):
			bare_adm = aid
			break
		if float(C.z0(afx.get("dmgPct"))) == 0.0 and float(C.z0(afx.get("broadPct"))) == 0.0 \
				and float(C.z0(afx.get("lancePct"))) == 0.0 and float(C.z0(afx.get("torpPct"))) == 0.0 \
				and float(C.z0(afx.get("prowPct"))) == 0.0:
			bare_adm = aid
			break
	check(not bare_adm.is_empty(), "found an admiral without standing weapon damage bonuses for bare Mk check")
	if not bare_adm.is_empty():
		C.META["admirals"][bare_adm] = true
		C.newRun(bare_adm, str(C.ADMIRALS[bare_adm].get("fac", "sunward")))
		C.RUN["boons"] = []
		C.RUN["relics"] = []
		C.RUN["aspect"] = null
		for mk_lvl: int in [2, 3]:
			var bare_mk: Dictionary = C.newShip("cathedral")
			bare_mk["mk"] = mk_lvl
			bare_mk["mods"] = []
			bare_mk["cap"]["perks"] = []
			C.RUN["fleet"] = [bare_mk]
			C.RUN["flagUid"] = bare_mk["uid"]
			var d_mk: Dictionary = C.derive(bare_mk)
			var want_mk_mult := 1.0 + 0.2 * float(mk_lvl - 1)
			check(d_mk["fx"] is Dictionary and float(C.z0(d_mk["fx"].get("dmgPct"))) == 0.0,
				"bare Mk %d cathedral has empty dmgPct in fx" % mk_lvl)
			for w: Dictionary in d_mk["weapons"]:
				var mk_info := SYTheme.weapon_summary(C, d_mk, w, rules)
				check(is_equal_approx(SYTheme.weapon_dmg_mult(d_mk, w), want_mk_mult),
					"bare Mk %d cathedral %s multiplier is %.2f (got %.2f)" % [mk_lvl, w["id"], want_mk_mult, SYTheme.weapon_dmg_mult(d_mk, w)])
				check(not str(mk_info["tooltip"]).contains(note),
					"bare Mk %d cathedral %s with empty fx stays silent on admiral/refit/protocol bonus note: %s" % [mk_lvl, w["id"], _one_line(str(mk_info["tooltip"]))])

	C.RUN = saved_run


func _check_swivel_words() -> void:
	var mod := ""
	for id in C.MODULES:
		var fx = C.MODULES[id].get("fx")
		if fx is Dictionary and C.jt(fx.get("chaser")):
			mod = str(id)
	check(not mod.is_empty(), "tables.json has the Swivel Arc Mounts module")
	if mod.is_empty():
		return
	var ship: Dictionary = C.RUN["fleet"][0]
	ship["mods"] = [mod]
	var d: Dictionary = C.derive(ship)
	var pen := int(round(float(d["fx"]["chaser"]) * 100.0))
	var seen_fore := false
	for w in d["weapons"]:
		var info: Dictionary = SYTheme.weapon_summary(C, d, w, rules)
		var tip: String = info["tooltip"]
		var arc := str(w["arc"])
		var wide: bool = str(w["k"]) != "turret" and arc != "T"
		var want := "Arc: %s (%s)" % [_arc_name(arc), _probe_words(arc, wide)]
		check(tip.contains(want), "swivel %s arc words equal rules.gd _wide_fixed_arc (%s): %s" % [w["id"], want, _one_line(tip)])
		if wide:
			var pen_line := "%s: \u2212%d%% damage outside the normal %s" % [str(C.MODULES[mod]["n"]), pen, _probe_words(arc, false)]
			check(tip.contains(pen_line), "swivel %s names the module, its penalty and the normal arc (%s)" % [w["id"], pen_line])
		if arc == "F" and wide:
			seen_fore = true
			check(tip.contains("\u221290 to +90") and not tip.contains("Arc: Fore (\u221260 to +60"), "swivel Fore reads -90 to +90, as drawn (Astra's finding; a true minus, issue 4054 B1): " + _one_line(tip))
	check(seen_fore, "the swivel test hull has a fixed Fore weapon")
	ship["mods"] = []


func _check_hit_cap() -> void:
	var d: Dictionary = C.derive(C.RUN["fleet"][0])
	var w: Dictionary = (d["weapons"][0] as Dictionary).duplicate(true)
	w["acc"] = 400
	var info: Dictionary = SYTheme.weapon_summary(C, d, w, rules)
	check(int(info["best_hit"]) == int(rules.HIT_CAP) and int(info["base_hit"]) == int(rules.HIT_CAP), "a 400-accuracy gun prints the battle cap %d%% (got %d / %d)" % [int(rules.HIT_CAP), int(info["base_hit"]), int(info["best_hit"])])
	check(_battle_hit(d, w, 1) == int(rules.HIT_CAP), "rules.hitChance itself caps at HIT_CAP")
	w["acc"] = -400
	info = SYTheme.weapon_summary(C, d, w, rules)
	check(int(info["best_hit"]) == int(rules.HIT_FLOOR), "a hopeless gun prints the battle floor %d%%" % int(rules.HIT_FLOOR))


# ---------------------------------------------------------------- 3: turns, speed, armor words
func _check_stat_words() -> void:
	for ship in C.RUN["fleet"]:
		var d: Dictionary = C.derive(ship)
		var tips: Dictionary = SYTheme.stat_tips(C, rules, ship, d)
		var fac: String = C.factionOfTpl(ship["tpl"])
		var mr: Dictionary = rules.MOVE_RULES.get(fac, {})
		var turns: String = tips["TURNS"]
		check(not turns.to_lower().contains("free 60"), "%s TURNS never says turns are free: %s" % [ship["tpl"], turns])
		var cost: int = int(rules.TURN_MP_COST)
		check(turns.contains("Each turn costs %d movement point" % cost), "%s TURNS names rules.TURN_MP_COST" % ship["tpl"])
		# what rules.spendTurn really charges a stub ship of this faction, first turn of the round
		var u := {"fac": fac, "mp": 4, "turnsLeft": 2, "isSq": false}
		rules.spendTurn(u)
		var spent: int = 4 - int(u["mp"])
		if C.jt(mr.get("pivot")):
			check(spent == 0 and C.jt(u.get("pivotUsed")), "%s first turn really is free in rules.spendTurn (its pivot)" % ship["tpl"])
			check(turns.contains(str(mr["n"])) and turns.contains(str(mr["d"])), "%s TURNS adds its faction's free pivot words: %s" % [ship["tpl"], turns])
		else:
			check(spent == cost, "%s rules.spendTurn charges %d movement (tooltip says %d)" % [ship["tpl"], spent, cost])
			var moves: bool = ["rev", "slip", "over", "evadeAt"].any(func(key): return mr.has(key))
			check(tips["SPEED"].contains(str(mr.get("d", "-"))) == moves, "%s SPEED names its faction drive from MOVE_RULES only when it is a movement rule" % ship["tpl"])
		check(tips["ARMOR"].contains(C.pct(d["armor"])), "%s ARMOR words carry the derived armor %s" % [ship["tpl"], C.pct(d["armor"])])


# ---------------------------------------------------------------- 5: hull warning line
func _check_hull_line() -> void:
	var plate := ShipPlate.new()
	for i in range(1, 101):
		var f := float(i) / 100.0
		var yard_low: bool = GS.hull_tint(f * 200.0, 200.0, SYTheme.HULL_BONE) == GS.HULL_LOW
		var plate_low: bool = plate._hull_bar_color(f) == GS.HULL_LOW
		check(yard_low == plate_low, "hull %d%%: the yard warns (%s) exactly when the battle plate does (%s)" % [i, str(yard_low), str(plate_low)])
	check(GS.hull_tint(99.0, 100.0, SYTheme.HULL_BONE) == SYTheme.HULL_BONE, "99% hull reads normal, not danger (Astra's finding)")
	plate.free()


# ---------------------------------------------------------------- 6: the live screen
func _check_screen() -> void:
	C.RUN["fleet"][0]["hp"] = float(C.derive(C.RUN["fleet"][0])["maxHp"]) * 0.99
	var stop := {"id": "R6-RULES", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": [], "sold": []}}
	C.shipyardScreen(stop)
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	ui._rescale()
	ui.render()
	for i in 4:
		await process_frame
	var yards := ui.find_children("*", "", true, false).filter(func(n): return n is Yard)
	check(yards.size() == 1, "the R6 shipyard mounts")
	if yards.is_empty():
		return
	var yard: Yard = yards[0]
	# the 99% ship's hull readout is not the danger colour
	var hull_meter: Control = yard._meters.get("hull")
	check(hull_meter != null, "the hull meter is built")
	for l in yard.find_children("*", "Label", true, false):
		if l.text == "%s / %s" % [C.hull_text(yard.selected["hp"]), C.hull_text(C.derive(yard.selected)["maxHp"])]:
			var ink: Color = l.get_theme_color("font_color")
			check(ink != GS.HULL_LOW and ink != SYTheme.HULL_LOW_BENCH, "a 99% hull readout is not drawn in the danger colour (battle or bench ink)")
	# three top stat readouts with no frame (SPEED lives once on the compare bench), hover words from rules
	var tiles := yard.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("yard_stat_tile"))
	check(tiles.size() == 3, "three top stat readouts (got %d)" % tiles.size())
	for t in tiles:
		check(not (t is PanelContainer) and not t.has_theme_stylebox_override("panel"), "%s readout has no card frame" % t.get_meta("yard_stat_tile"))
		check(not str(t.tooltip_text).to_lower().contains("free 60"), "%s hover never says turns are free" % t.get_meta("yard_stat_tile"))
	# kit role labels: one IDENTITY frame (the arc bench), the rest UTILITY, all the one shared gunmetal kit art
	var kk: float = yard.k
	var identity := 0
	var utility := 0
	for p in yard.find_children("*", "PanelContainer", true, false):
		if not p.has_meta("t3_style") or p.get_meta("t3_style") not in [T3.IDENTITY, T3.UTILITY]:
			continue
		var want := "t3_frame_identity" if p.get_meta("t3_style") == T3.IDENTITY else "t3_frame_utility"
		var box = p.get_theme_stylebox("panel")
		check(box is StyleBoxTexture and box.texture == T3.art_texture(want, kk), "kit frame %s wears the shared gunmetal %s" % [p.name, want])
		if p.get_meta("t3_style") == T3.IDENTITY:
			identity += 1
			check(p.is_ancestor_of(yard.diagram), "the IDENTITY frame holds the arc bench")
		else:
			utility += 1
	check(identity == 1, "exactly one IDENTITY frame on the yard (got %d)" % identity)
	check(utility >= 3, "consoles and headers wear UTILITY kit frames (got %d)" % utility)
	# Unified UI (Ryan, Dec 14 03:19 UTC): no warm R6 panel, card, tab or button art and no material fork anywhere
	for c in yard.find_children("*", "Control", true, false):
		for st in ["panel", "normal", "hover", "pressed", "disabled"]:
			if not c.has_theme_stylebox_override(st):
				continue
			var sb = c.get_theme_stylebox(st)
			if sb is StyleBoxTexture and sb.texture != null:
				var path: String = sb.texture.resource_path
				check(not path.contains("shipyard_art/") and not path.contains("_iron"), "%s %s box is the shared kit, not %s" % [c.name, st, path])
	check(not (T3 as Script).get_script_constant_map().has("IRON"), "the Tier 3 kit carries no IRON material fork")
	# tabs: the kit's pick, the picked tab on the ember-rimmed active command art
	var tabs := yard.find_children("*", "Button", true, false).filter(func(n): return n.has_meta("yard_tab"))
	check(tabs.map(func(b): return b.get_meta("yard_tab", "")) == ["drydock", "broker"], "Dry Dock and Hull Broker are the only yard tabs")
	var picked_tabs := 0
	for b in tabs:
		check(b.get_meta("t3_style", &"") == &"command" and b.has_meta("t3_picked"), "tab %s is T3.wire_pick" % b.text)
		var on: bool = b.get_meta("t3_picked", false)
		picked_tabs += 1 if on else 0
		var want_tab := "t3_cmd_active" if on else "t3_cmd_normal"
		check((b.get_theme_stylebox("normal") as StyleBoxTexture).texture == T3.art_texture(want_tab, kk), "tab %s rests on %s" % [b.text, want_tab])
	check(picked_tabs == 1, "exactly one picked tab (got %d)" % picked_tabs)
	# fleet cards: the kit's pick, as the Admiral Desk's admiral tiles
	var cards := yard.find_children("*", "Button", true, false).filter(func(n): return n.has_meta("yard_ship"))
	check(cards.size() >= 1, "fleet cards are built")
	var picked_cards := 0
	for b in cards:
		check(b.get_meta("t3_style", &"") == &"command" and b.has_meta("t3_picked"), "fleet card %s is T3.wire_pick" % b.get_meta("yard_ship"))
		picked_cards += 1 if b.get_meta("t3_picked", false) else 0
	check(picked_cards == 1, "exactly one active fleet card (got %d)" % picked_cards)
	# orders and Leave: the kit's raised command button. Leaving is quiet, so an inspected Buy is the one ember (issue 4299)
	var face_norm := _face_extremes("t3_cmd_normal")
	var face_hover := _face_extremes("t3_cmd_hover")
	var orders := 0
	var leave := 0
	var destructive := 0
	for b in yard.find_children("*", "Button", true, false):
		if b.has_meta("yard_tab") or b.has_meta("yard_ship") or b.get_meta("t3_style", &"") != &"command":
			continue
		var tex: Texture2D = (b.get_theme_stylebox("normal") as StyleBoxTexture).texture
		if b.has_meta("toggle"):   # Compare: the kit's lit pick while it is on (issue 4299)
			check(tex == T3.art_texture("t3_cmd_active" if yard._compare else "t3_cmd_normal", kk), "the Compare toggle wears its own state")
			continue
		if b.has_meta("finish"):
			leave += 1
			check(tex == T3.art_texture("t3_cmd_normal", kk) and str(b.get_meta("go_text", "")).begins_with("Leave "), "%s is a quiet command button" % b.get_meta("go_text", ""))
			continue
		orders += 1
		check(tex == T3.art_texture("t3_cmd_normal", kk), "order %s rests on the kit's command button" % b.text)
		var ink: Color = b.get_theme_color("font_color")
		for face in face_norm:
			check(UiF2.contrast_ratio(ink, face) >= 4.5, "order %s words hold 4.5:1 on the gunmetal face (%.2f)" % [b.text, UiF2.contrast_ratio(ink, face)])
		if b.has_meta("destructive"):
			destructive += 1
			check(ink == SYTheme.DESTRUCTIVE_TEXT, "Decommission keeps its rust warning words")
			var hover_ink: Color = b.get_theme_color("font_hover_color")
			for face in face_hover:
				check(UiF2.contrast_ratio(hover_ink, face) >= 4.5, "Decommission hover words hold 4.5:1 (%.2f)" % UiF2.contrast_ratio(hover_ink, face))
	check(orders >= 4, "the yard's orders are the kit's command buttons (got %d)" % orders)
	check(leave == 1, "one Leave go button (got %d)" % leave)
	check(destructive >= 1, "Decommission is built with its warning (got %d)" % destructive)
	# Issue 5085 (F31A): Mark tooltip names "hull and shields" on shielded hulls, "hull" on shieldless hulls (Eclipse),
	# and "carapace" for Chorus.
	for tc in [
		["vex", "sunward", "cathedral", "warden", "+20% hull and shields, +20% weapon damage", ""],
		["sekhmar", "eclipse", "d_harvester", "d_scythe", "+20% hull, +20% weapon damage", "hull and shields"],
		["matriarch", "chorus", "b_razor", "b_drone", "+20% carapace, +20% weapon damage", "hull and shields"],
	]:
		C.META["admirals"][tc[0]] = true
		C.newRun(tc[0], tc[1])
		var sh: Dictionary = C.newShip(tc[2])
		sh["mk"] = 1
		sh["mods"] = []
		sh["cap"]["perks"] = []
		C.RUN["fleet"] = [sh]
		C.RUN["flagUid"] = sh["uid"]
		C.RUN["aspect"] = null
		C.RUN[C.hullKey()] = 900
		C.modal_d = null
		C.shipyardScreen({"id": "SY-MK-" + tc[1], "type": "shipyard", "stock": {"hulls": [tc[3]], "cap": [], "mods": [], "sold": []}})
		ui.render()
		for _f in 4:
			await process_frame
		var cur_yards := ui.find_children("*", "", true, false).filter(func(node): return node is Yard and not node.is_queued_for_deletion())
		check(cur_yards.size() == 1, "%s shipyard mounts for Mark tooltip check" % tc[1])
		if cur_yards.is_empty():
			continue
		var cur_yard: Yard = cur_yards[0]
		var mk_btns := cur_yard._action_well.find_children("*", "Button", true, false).filter(func(btn): return btn.get_meta("press_act", "") == "upgradeMk")
		check(mk_btns.size() == 1, "%s shipyard has one upgradeMk button" % tc[1])
		if mk_btns.size() == 1:
			var tip_txt: String = mk_btns[0].tooltip_text
			check(tip_txt.contains(tc[4]), "%s Mark tooltip contains '%s' (got '%s')" % [tc[1], tc[4], _one_line(tip_txt)])
			if not tc[5].is_empty():
				check(not tip_txt.contains(tc[5]), "%s Mark tooltip omits '%s' (got '%s')" % [tc[1], tc[5], _one_line(tip_txt)])


# ---------------------------------------------------------------- helpers
# The brightest and darkest opaque pixels of a kit button's face (the middle of the baked art, clear of the bevels).
func _face_extremes(art: String) -> Array[Color]:
	var img: Image = T3._image(art)
	var lo := Color.WHITE
	var hi := Color.BLACK
	for y in range(img.get_height() / 3, img.get_height() * 2 / 3):
		for x in range(img.get_width() / 4, img.get_width() * 3 / 4):
			var c := img.get_pixel(x, y)
			if c.a < 0.8:
				continue
			if UiF2.relative_luminance(c) > UiF2.relative_luminance(hi):
				hi = c
			if UiF2.relative_luminance(c) < UiF2.relative_luminance(lo):
				lo = c
	return [Color(hi, 1.0), Color(lo, 1.0)]


func _battle_hit(d: Dictionary, w: Dictionary, dist: int) -> int:
	var u := {"q": 0, "r": 0, "facing": 0, "side": "player", "aim": d["aim"], "fx": d["fx"], "isSq": false, "id": "yard_a", "sureUsed": 1}
	var t := {"q": dist, "r": 0, "facing": 3, "side": "enemy", "ev": 0, "isSq": false, "id": "yard_b"}
	return int(rules.hitChance(u, w, t))


func _probe_words(arc: String, wide: bool) -> String:
	if arc == "T":
		return "all round, 360°"
	var lo := 999
	var hi := -999
	for deg in range(-180, 180):
		var ok: bool = rules._in_arc_angle(float(deg), arc) or (wide and rules._wide_fixed_arc(float(deg), arc))
		if ok:
			lo = mini(lo, deg)
			hi = maxi(hi, deg)
	var s := func(v: int) -> String: return ("+%d" % v) if v > 0 else (("\u2212%d" % -v) if v < 0 else "0")   # issue 4054 B1
	if lo < 0 and hi <= 0:
		return "%s to %s° off bow" % [s.call(hi), s.call(lo)]
	return "%s to %s° off bow" % [s.call(lo), s.call(hi)]


func _arc_name(arc: String) -> String:
	return {"F": "Fore", "P": "Port", "S": "Starboard", "T": "Turret"}.get(arc, arc)


func _one_line(s: String) -> String:
	return s.replace("\n", " | ")


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + message)
