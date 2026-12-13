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
##      the other frames are UTILITY, and order buttons are the kit's iron order wells.

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const BattleAPI := preload("res://rules/battle_api.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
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
	C.newRun("vex", "voidsworn")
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
			check(tip.contains("(always %d%% to %d%%)" % [int(rules.HIT_FLOOR), int(rules.HIT_CAP)]), "%s hover names the battle's hit limits" % tag)
			check(not tip.contains("99%"), "%s hover never names 99%%" % tag)
			if str(w["k"]) == "flak":
				var pd_head := "Point defence: %d intercepts a round." % int(rules.PD_INTERCEPTS)
				# rockets: range is to the protected ship and a failed roll spends nothing (rules.rocketDefense)
				var pd_rocket := "Rockets and torpedoes fired at a friendly ship within %d hexes of this one: each intercept downs a shot %d%% of the time (normal chance); a miss spends nothing." % [
					int(round(float(w["r"]))), int(round(float(rules.PD_INTERCEPT_CHANCE) * 100.0))]
				# wings: range is to the attacking wing and the volley always spends an intercept
				var pd_wing := "A wing within %d hexes of this ship that attacks a friendly ship: this gun fires at it, spending one intercept." % int(round(float(w["r"])))
				check(tip.contains(pd_head), "%s point defence names PD_INTERCEPTS: %s" % [tag, _one_line(tip)])
				check(tip.contains(pd_rocket), "%s rocket intercept words: protected-ship range, PD_INTERCEPT_CHANCE, misses free: %s" % [tag, _one_line(tip)])
				check(tip.contains(pd_wing), "%s wing intercept words: attacking-wing range, spends one intercept: %s" % [tag, _one_line(tip)])
				pd_checked += 1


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
			var pen_line := "%s: -%d%% damage outside the normal %s" % [str(C.MODULES[mod]["n"]), pen, _probe_words(arc, false)]
			check(tip.contains(pen_line), "swivel %s names the module, its penalty and the normal arc (%s)" % [w["id"], pen_line])
		if arc == "F" and wide:
			seen_fore = true
			check(tip.contains("-90 to +90") and not tip.contains("Arc: Fore (-60 to +60"), "swivel Fore reads -90 to +90, as drawn (Astra's finding): " + _one_line(tip))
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
		if l.text == "%s/%s" % [C.hull_text(yard.selected["hp"]), C.hull_text(C.derive(yard.selected)["maxHp"])]:
			check(l.get_theme_color("font_color") != GS.HULL_LOW, "a 99% hull readout is not drawn in the danger colour")
	# four stat readouts with no frame, hover words from rules
	var tiles := yard.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("yard_stat_tile"))
	check(tiles.size() == 4, "four stat readouts (got %d)" % tiles.size())
	for t in tiles:
		check(not (t is PanelContainer) and not t.has_theme_stylebox_override("panel"), "%s readout has no card frame" % t.get_meta("yard_stat_tile"))
		check(not str(t.tooltip_text).to_lower().contains("free 60"), "%s hover never says turns are free" % t.get_meta("yard_stat_tile"))
	# kit role labels: one IDENTITY frame (the arc bench), the rest UTILITY, all iron
	var identity := 0
	var utility := 0
	for p in yard.find_children("*", "PanelContainer", true, false):
		if not p.has_meta("t3_style"):
			continue
		check(p.get_meta("t3_material", &"") == T3.IRON, "kit frame %s is the yard's iron" % p.name)
		if p.get_meta("t3_style") == T3.IDENTITY:
			identity += 1
			check(p.is_ancestor_of(yard.diagram), "the IDENTITY frame holds the arc bench")
		else:
			utility += 1
	check(identity == 1, "exactly one IDENTITY frame on the yard (got %d)" % identity)
	check(utility >= 3, "consoles and headers wear UTILITY kit frames (got %d)" % utility)
	var wells := 0
	for b in yard.find_children("*", "Button", true, false):
		if b.has_meta("t3_boxes") and b.get_meta("t3_material", &"") == T3.IRON:
			wells += 1
	check(wells >= 4, "tabs and order buttons are the kit's iron order wells (got %d)" % wells)


# ---------------------------------------------------------------- helpers
func _battle_hit(d: Dictionary, w: Dictionary, dist: int) -> int:
	var u := {"q": 0, "r": 0, "facing": 0, "side": "player", "aim": d["aim"], "fx": d["fx"], "isSq": false, "id": "yard_a", "sureUsed": 1}
	var t := {"q": dist, "r": 0, "facing": 3, "side": "enemy", "ev": 0, "isSq": false, "id": "yard_b"}
	return int(rules.hitChance(u, w, t))


func _probe_words(arc: String, wide: bool) -> String:
	if arc == "T":
		return "all round, 360 deg"
	var lo := 999
	var hi := -999
	for deg in range(-180, 180):
		var ok: bool = rules._in_arc_angle(float(deg), arc) or (wide and rules._wide_fixed_arc(float(deg), arc))
		if ok:
			lo = mini(lo, deg)
			hi = maxi(hi, deg)
	var s := func(v: int) -> String: return ("+%d" % v) if v > 0 else str(v)
	if lo < 0 and hi <= 0:
		return "%s to %s deg off bow" % [s.call(hi), s.call(lo)]
	return "%s to %s deg off bow" % [s.call(lo), s.call(hi)]


func _arc_name(arc: String) -> String:
	return {"F": "Fore", "P": "Port", "S": "Starboard", "T": "Turret"}.get(arc, arc)


func _one_line(s: String) -> String:
	return s.replace("\n", " | ")


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + message)
