extends SceneTree
# Issue 4019 (Tier 3 UI Wave 2E, Admiral Desk AD5), headless:
#   godot --headless --path godot --script res://ui/campaign/test/desk_wave2_check.gd
# For all six factions and all four admirals, at 1920x1080 (UI scale 0.9, 1.0, 1.15, 1.3) and 1280x1024 (1.0, 1.15, 1.3):
#   - the one-beat faction diagram (desk_diagram.gd) sits in its recess beside the faction's name at a constant size,
#     draws this faction's scene, explains the move on its hover, and under Reduce Motion is the still pose at once;
#   - the two halves of the New Run desk (issue 4829) share their edges: tabs over both, the left column's parts on one edge, and
#     the fleet, the admiral and Launch on the other; every word on the right half keeps 4.5 to 1 on the kit's faces;
#   - the starting fleet keeps one silhouette per ship, and there is no live flagship on this page;
#   - Mastery's readout and notch match C.masteryXP and the one bar (LINEAGE_XP, capstone steps included since issue 4049
#     Package 2A): the next perk by name, the notch on its cell, and on the hover the benched share, the effect and the XP to go;
#   - R177: the faction blurb shows how the fleet fights and its history is on the hover (MOUSE_FILTER_PASS), nothing lost;
#   - 17 px floor, no overlap in the new rows, and zero scroll at every size.
# Then, at 1080 Normal: RULEBOOK 9.9 (hovering every tile, tab, the diagram, Mastery and the fleet never moves the run,
# the profile, the picks, the RNG or the UID, never changes a height, and plays no cue while resting); the six diagrams
# differ; the beat plays once and stops; and locked tiles name their unlock cost. R2 (Artoo on PR 4021): on a
# desk whose Alternate plan changes the flagship, Standard and Alternate each show the roster, count, hover, flagship and the
# shield and hull of every ship that campaign.newRun really launches (a second campaign runs it), with no height jump or
# orphan on the toggle; and a same-size admiral's hover reads "(same size)", never "N ships instead of N". Static: no GS.BLOOD, no em dash.
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const Diagram = preload("res://ui/campaign/desk_diagram.gd")

var C
var ui
var prefs
var fails := 0
var loud := false   # the matrix prints a line per size; the single checks after it print every line

class DeskUI extends CampaignUI:
	func _map() -> Control: return Control.new()

class Prefs extends Node:
	var settings := {"reduce_motion": true}

class Ear extends Node:
	var heard := []
	func play(cue: String) -> void:
		heard.append(cue)

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		print("FAIL  " + message)
	elif loud:
		print("PASS  " + message)

func pass_line(message: String) -> void:
	print("PASS  " + message)

func frames(n := 4) -> void:
	for i in n: await process_frame

func state() -> Array:
	return [JSON.stringify(C.META), str(C.picked_faction), str(C.picked_admiral), JSON.stringify(C.RUN) if C.RUN != null else "",
		C.rng.rng_u32() if C.rng.has_method("rng_u32") else 0, C.UID]

func lum(c: Color) -> float:
	var ch := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * ch.call(c.r) + 0.7152 * ch.call(c.g) + 0.0722 * ch.call(c.b)

func contrast(a: Color, b: Color) -> float:
	var la := lum(a); var lb := lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)

func scroll_over() -> float:
	var sc: ScrollContainer = ui.page_box.find_children("*", "ScrollContainer", true, false)[0]
	return sc.get_v_scroll_bar().max_value - sc.size.y

func no_overlap(box: Control, tag: String) -> bool:
	var kids := box.get_children().filter(func(c): return c is Control and (c as Control).is_visible_in_tree() and (c as Control).size.x > 1.0)
	for i in kids.size():
		for j in range(i + 1, kids.size()):
			if kids[i].get_global_rect().grow(-1.0).intersects(kids[j].get_global_rect().grow(-1.0)):
				check(false, tag + ": " + kids[i].name + " overlaps " + kids[j].name)
				return false
	return true

# One desk, one faction and admiral, one size: everything this wave added, and the fit.
func desk_state(tag: String, res: Vector2i, scale: float) -> void:
	var page: Control = ui.page_box
	var fac := str(C.picked_faction)
	var id := str(C.picked_admiral)
	var k: float = ui.k
	# the diagram
	var well: PanelContainer = page.find_child("FactionDiagram", true, false)
	var d = well.find_child("DeskDiagram", true, false) if well != null else null
	check(well != null and well.get_meta("t3_style", &"") == &"recess" and d != null and d.fac == fac
		and d.hull != null and d.hull.get_width() > 0
		and well.size.distance_to(Vector2(T3.px(244, k), T3.px(152, k))) <= 1.5 and absf(d.size.y - d.custom_minimum_size.y) <= 1.0
		and d.tooltip_text.contains(str(Diagram.MOVES[fac])) and d.mouse_filter == Control.MOUSE_FILTER_PASS
		and not d._shapes.is_empty(), tag + " the faction diagram: its recess, cruiser silhouette, constant size, this faction, its hover")
	check(d != null and is_equal_approx(float(d.get_meta("draw_k", 1.0)), 1.5), tag + " issue 4030: the diagram's marks draw 1.5x inside the same box")
	check(d != null and d.beat == 1.0 and not d.is_processing(), tag + " Reduce Motion: the diagram is its still pose")
	var name_l: Label = page.find_child("FactionName", true, false)
	var clear := name_l != null and (well.get_global_rect().position.x >= name_l.get_global_rect().end.x - 1.0 or well.get_global_rect().position.y >= name_l.get_global_rect().end.y - 1.0)
	check(well != null and clear and no_overlap(page.find_child("FactionSummary", true, false), tag + " faction words"), tag + " the diagram is clear of the name")
	# Issue 4030 R2 (Ryan: "things aren't aligned"), on the New Run desk's two halves: one left edge down the left column, one
	# edge for the fleet, the admiral and Launch on the right, and both halves start and end together under the tabs.
	var at := func(part: String) -> Rect2: return page.find_child(part, true, false).get_global_rect()
	var left_r: Rect2 = at.call("DeskLeft"); var right_r: Rect2 = at.call("DeskRight"); var tabs_r: Rect2 = at.call("FactionTabs")
	var hero_r: Rect2 = at.call("DeskHero"); var go_r: Rect2 = at.call("LaunchButton"); var opts_r: Rect2 = at.call("RunOptionsButton")
	check(["FactionSummary", "AdmiralTiles"].all(func(part): return absf(at.call(part).position.x - left_r.position.x) <= 1.0)
		and absf(tabs_r.position.x - left_r.position.x) <= 1.0 and absf(tabs_r.end.x - right_r.end.x) <= 1.0 + 6.0 * k and absf(opts_r.end.x - left_r.end.x) <= 1.0
		and absf(hero_r.position.x - right_r.position.x) <= 1.0 and absf(hero_r.end.x - go_r.end.x) <= 1.0 and absf(go_r.end.x - right_r.end.x) <= 1.0
		and absf(hero_r.position.y - left_r.position.y) <= 1.0 and absf(go_r.end.y - opts_r.end.y) <= 1.0 and left_r.end.x < right_r.position.x,
		tag + " the two halves keep one edge each and start and end together (%s / %s)" % [left_r, right_r])
	# R177: the blurb
	var parts: Array = ui._blurb_split(str(C.FACTIONS[fac].get("blurb", "")))
	var bl: Label = page.find_child("FactionBlurb", true, false)
	check(bl != null and bl.text == parts[0] and (parts[1] == "" or (bl.tooltip_text == parts[1] and bl.mouse_filter == Control.MOUSE_FILTER_PASS))
		and (parts[1] + " " + parts[0]).strip_edges() == str(C.FACTIONS[fac]["blurb"]).strip_edges(), tag + " R177: the blurb's history is on its hover, nothing lost")
	# every word on the right half, on each face of the kit it can stand on
	var hero: PanelContainer = page.find_child("DeskHero", true, false)
	var worst := 99.0; var worst_t := ""
	for base: Color in [T3.colour(&"face"), T3.colour(&"groove")]:
		for l in hero.find_children("*", "Label", true, false):
			if (l as Label).text.strip_edges() == "" or not (l as Label).is_visible_in_tree(): continue
			var cr := contrast((l as Label).get_theme_color("font_color"), base)
			if cr < worst: worst = cr; worst_t = (l as Label).text.left(24)
	check(worst >= 4.5, tag + " every word on the right half keeps 4.5 to 1 (worst %.2f, %s)" % [worst, worst_t])
	check(page.find_child("CrestWatermark", true, false) == null and page.find_child("AdmiralDossier", true, false) == null, tag + " the old dossier is gone")
	# the fleet
	var fleet: PanelContainer = hero.find_child("StartingFleet", true, false)
	var ships: Array = fleet.find_children("Ship*", "TextureRect", true, false)
	var std: Array = C.ADMIRALS[id]["start"]
	check(ships.size() == std.size() and ships.all(func(t): return t.texture != null and t.size.x > 8.0) and root.find_children("DeskPodium", "", true, false).is_empty(),
		tag + " every ship has its silhouette, and no live flagship turns on this page")
	# mastery
	var m: Control = page.find_child("Mastery", true, false)
	var to_go: Label = m.find_child("MasteryToGo", true, false)
	var xp: float = C.masteryXP(id)
	var nxt = C.inheritanceLine(id)["next"]   # one bar: it waits at the capstone level until a capstone is chosen
	var gauge: Control = m.find_child("T3LevelGauge", true, false)
	var notches: Array = gauge.find_children("MasteryNotch", "", true, false)
	check(m.tooltip_text.begins_with("Benched admirals earn 25% XP.\n") and m.mouse_filter == Control.MOUSE_FILTER_PASS, tag + " the hover starts with what a benched admiral earns")
	if nxt != null:
		var rem := float(nxt) - xp
		var ui_next: Dictionary = ui._mastery_next(id)
		check(float(to_go.get_meta("xp", -1)) == xp and float(to_go.get_meta("next", -1)) == float(nxt) and is_equal_approx(float(to_go.get_meta("remaining", -1)), rem)
			and m.tooltip_text.contains(C.numstr(rem) + " XP to go"), tag + " Mastery: %s XP to go matches the save and the thresholds" % C.numstr(rem))
		check(notches.size() == 1 and notches[0].get_parent() == gauge.get_child(C.masteryLevel(id)) and str(ui_next.perk) == str(C.masteryPerk(C.masteryLevel(id) + 1)["n"])
			and to_go.text == "Next: " + str(ui_next.perk) and m.tooltip_text.contains(str(ui_next.perk)) and m.tooltip_text.contains(str(ui_next.effect)),
			tag + " the notch marks the next level's cell, and its perk is named (" + str(ui_next.perk) + ")")
	else:
		var done_word := "Evolution available" if ui._evolution_open(id) else "Mastered"   # issue 4054 B7
		check(to_go.text == done_word and notches.is_empty(), tag + " no next level: no notch, and " + done_word)
	# the next step stands beside the level, or under the gauge where the row is too short: whole either way
	var foot: Control = page.find_child("DeskFoot", true, false)
	check(no_overlap(foot, tag + " footer") and no_overlap(m, tag + " mastery") and no_overlap(m.find_child("MasteryHead", true, false), tag + " mastery head")
		and m.get_global_rect().grow(1).encloses(to_go.get_global_rect()) and to_go.size.x >= to_go.get_combined_minimum_size().x - 0.5, tag + " the Mastery words are whole and clear of each other")
	var desk_node: Control = page.find_child("DeskSplit", true, false) as Control
	var outer_sc: ScrollContainer = desk_node.get_parent().get_parent() as ScrollContainer if desk_node != null and desk_node.get_parent() != null else null
	check(outer_sc != null and outer_sc.follow_focus and outer_sc.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
		tag + " DeskSplit scroll enables follow_focus and disables horizontal scroll")
	var foot_r: Rect2 = foot.get_global_rect()
	var flush_ok: bool = opts_r.size.y >= float(Kit.px(76, k)) - 1.0 and opts_r.size.y >= foot_r.size.y - 1.0 \
		and (res.y != 1080 or (absf(opts_r.size.y - foot_r.size.y) <= 1.0 and absf(opts_r.position.y - foot_r.position.y) <= 1.0))
	check(flush_ok, tag + " left footer meets 76 px floor and aligns flush with DeskFoot (opts=%.1f, foot=%.1f)" % [opts_r.size.y, foot_r.size.y])
	# the floor and the fit
	var low := []
	for l in page.find_children("*", "Label", true, false):
		if (l as Label).is_visible_in_tree() and (l as Label).text.strip_edges() != "" and (l as Label).get_theme_font_size("font_size") < T3.px(17, k) - 1:
			low.append((l as Label).text.left(20))
	check(low.is_empty(), tag + " 17 px floor (%s)" % str(low))
	var over := scroll_over()
	check(over <= 1.0, tag + " zero scroll (over by %d)" % int(over))
	var screen := Rect2(Vector2.ZERO, root.get_visible_rect().size).grow(1)
	check(res.x > 0 and scale > 0.0 and screen.encloses(well.get_global_rect()) and screen.encloses(hero_r) and screen.encloses(go_r) and screen.encloses(left_r), tag + " both halves are on screen (%s in %s)" % [hero_r, screen])

func hover(n: Control) -> void:
	var e := InputEventMouseMotion.new()
	e.position = n.get_global_rect().get_center(); e.global_position = e.position
	root.push_input(e)
	await frames(2)

# RULEBOOK 9.9 on one desk: hover every tile, tab, the diagram, Mastery, the fleet and each ship, resting on each.
func hovers(tag: String, ear: Ear) -> void:
	var page: Control = ui.page_box
	var before := state()
	var sel: Control = page.find_child("AdmiralTiles", true, false).get_parent().get_parent()
	var h0: float = sel.size.y
	var hero: Control = page.find_child("DeskHero", true, false)
	var d0 := hero.get_global_rect()
	var targets: Array = []
	targets.append_array(page.find_children("AdmiralPortrait", "Button", true, false))
	targets.append_array(page.find_child("FactionTabs", true, false).get_children())
	for nm in ["DeskDiagram", "Mastery", "StartingFleet", "FactionBlurb", "CommandWell", "RangeLabel", "SelectedAdmiral", "LaunchButton"]:
		var n = page.find_child(nm, true, false)
		if n != null: targets.append(n)
	for each in ["ShipColumn*", "RangeStrip"]: targets.append_array(page.find_children(each, "Control", true, false))
	var heard0 := ear.heard.size()
	var noisy := []
	for t in targets:
		await hover(t)
		var entered := ear.heard.size()
		for i in 5:
			var e := InputEventMouseMotion.new()
			e.position = (t as Control).get_global_rect().get_center() + Vector2(0.5 * (i % 2), 0); e.global_position = e.position
			root.push_input(e)
			await frames(1)
		if ear.heard.size() != entered: noisy.append(str(t.name))
	check(noisy.is_empty(), tag + " resting on a hover plays nothing (%s)" % str(noisy))
	check(ear.heard.size() - heard0 <= targets.size(), tag + " entering plays at most one cue per target")
	check(state() == before, tag + " RULEBOOK 9.9: hovering %d targets moves no save, pick, run, RNG or UID" % targets.size())
	check(absf(sel.size.y - h0) <= 0.5 and hero.get_global_rect().is_equal_approx(d0), tag + " no height jump on hover")
	var e := InputEventMouseMotion.new(); e.position = Vector2(2, 2); e.global_position = e.position; root.push_input(e)
	await frames(2)

# What the run really launches with: a second campaign (the oracle) on the same profile runs campaign.newRun and
# returns [the flagship's hull, every hull in fleet order, every ship's shield and hull]. The desk is checked against this, never
# against itself. The Founders' cache relic is rolled at launch, so no page can show it: the oracle launches without it.
func launched(oracle, id: String, fac: String, alt: bool) -> Array:
	oracle.META = C.META.duplicate(true)
	oracle.META["unlocked"].erase("founder")
	oracle.newRun(id, fac, {"alt": alt}, false)
	if oracle.RUN == null: return ["", [], []]
	var tpls := []; var built := []
	for s in oracle.RUN["fleet"]:
		tpls.append(str(s["tpl"]))
		built.append([int(oracle.derive(s)["shMax"]), int(oracle.derive(s)["maxHp"])])
	var f = oracle.flagshipOf()
	return [str(f["tpl"]) if f != null else "", tpls, built]

# One look at the desk's fleet well against what newRun launches.
func well_matches(tag: String, want: Array, alt: bool) -> void:
	var fleet: Control = ui.page_box.find_child("StartingFleet", true, false)
	var ships: Array = fleet.find_children("Ship*", "TextureRect", true, false) if fleet != null else []
	var names := []
	for t in want[1]: names.append(str(C.HULLS[t]["n"]))
	var tip_ok := fleet != null and fleet.tooltip_text.contains(", ".join(PackedStringArray(names))) and fleet.tooltip_text.contains("Flagship: " + str(C.HULLS[want[0]]["n"]) + ".")
	check(fleet != null and str(fleet.get_meta("flag_hid", "")) == want[0] and fleet.get_meta("roster", []) == want[1], tag + ": the well's roster and flagship are the ones newRun launches (%s, %s)" % [want[0], str(want[1])])
	check(ships.size() == want[1].size() and fleet.tooltip_text.contains((", %d bio-ships: " if str(C.picked_faction) == "chorus" else ", %d ships: ") % want[1].size()), tag + ": one silhouette per ship and the hover says %d" % want[1].size())
	check(fleet.tooltip_text.begins_with("Alternate starting " if alt else "Starting "), tag + ": the hover says which fleet this is")
	check(tip_ok, tag + ": the hover names every ship and the flagship")
	var columns: Array = fleet.find_children("ShipColumn*", "Control", true, false)
	check(str(columns[0].name) == "ShipColumn%d" % want[1].find(want[0]), tag + ": the flagship newRun names stands first, under the flag")
	var shown := []
	for i in want[1].size():
		var column: Control = fleet.find_child("ShipColumn%d" % i, true, false)
		var pair := []
		for each in ["ShieldFigure", "HullFigure"]:
			var figure: Control = column.find_child(each, true, false)
			pair.append(int(figure.find_children("*", "Label", true, false)[0].text) if figure != null else 0)
		shown.append(pair)
	check(shown == want[2], tag + ": every ship's shield and hull are the ones newRun builds (%s, newRun %s)" % [shown, want[2]])

# Artoo on PR 4021: with Alternate picked the well previews the Alternate roster and its flagship. The fixture is an
# owned desk admiral whose Alternate plan changes the flagship, found from the tables so it follows any rebalance.
func alternate_fleet() -> void:
	var oracle = Campaign.new(); oracle.load_tables(); oracle.fixed_clock = true; oracle.teaching_tips = false; oracle.persist_on = false
	oracle.playtest_default = true
	C.act("newRunScreen"); await frames(3)
	var fix := []
	var mod_fix := []
	for f in C.RUN_FACTIONS:
		C.act("pickFaction", str(f)); await frames(2)
		for id in C.page["data"]["mine"]:
			if not C.admiralOwned(id): continue
			C.META["mastery"][id] = 999.0
			var plan: Dictionary = C.altFleetPlan(id, str(f))
			if plan["mod"] != null and mod_fix.is_empty(): mod_fix = [str(f), str(id)]
			if not fix.is_empty(): continue
			var s0 := launched(oracle, str(id), str(f), false); var a0 := launched(oracle, str(id), str(f), true)
			if s0[0] != "" and a0[0] != "" and s0[0] != a0[0]: fix = [str(f), str(id), s0, a0]
	check(not fix.is_empty(), "alternate fixture: an admiral whose Alternate fleet changes the flagship exists")
	if fix.is_empty():
		return
	var std: Array = fix[2]; var alt: Array = fix[3]
	check(std[0] != alt[0] and std[1] != alt[1], "alternate fixture %s/%s: Standard flagship %s, Alternate flagship %s (they differ)" % [fix[0], fix[1], std[0], alt[0]])
	C.act("pickFaction", fix[0]); await frames(2)
	C.act("pickAdmiral", fix[1]); await frames(2)
	C.act("optAlt", "0"); await frames(4)
	check(not C.run_opt["alt"] and C.page["data"]["opts"]["alt"] is Dictionary, "the desk has the Alternate plan on offer, Standard picked")
	var orphans0 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var hero: Control = ui.page_box.find_child("DeskHero", true, false)
	var h0 := hero.size.y
	var fh0: float = ui.page_box.find_child("StartingFleet", true, false).size.y
	well_matches("Standard", std, false)
	C.act("optAlt", "1"); await frames(6)
	check(C.run_opt["alt"], "optAlt 1 picks the Alternate fleet")
	well_matches("Alternate", alt, true)
	hero = ui.page_box.find_child("DeskHero", true, false)
	check(absf(hero.size.y - h0) <= 0.5 and absf(ui.page_box.find_child("StartingFleet", true, false).size.y - fh0) <= 0.5 and scroll_over() <= 1.0,
		"Standard to Alternate: no height jump (%.1f to %.1f), still no scroll" % [h0, hero.size.y])
	C.act("optAlt", "0"); await frames(6)
	well_matches("Back to Standard", std, false)
	hero = ui.page_box.find_child("DeskHero", true, false)
	check(absf(hero.size.y - h0) <= 0.5, "back to Standard: same height")
	check(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) <= orphans0, "toggling the fleet leaves no orphan nodes (%d, was %d)" % [int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), orphans0])
	# a plan that keeps the roster and fits the carrier a module: the hover says so, and the flagship still matches
	if not mod_fix.is_empty():
		C.act("pickFaction", mod_fix[0]); await frames(2)
		C.act("pickAdmiral", mod_fix[1]); await frames(2)
		C.act("optAlt", "1"); await frames(4)
		var m = C.page["data"]["opts"]["alt"]["mod"]
		well_matches("Alternate with a module (%s/%s)" % mod_fix, launched(oracle, mod_fix[1], mod_fix[0], true), true)
		check(ui.page_box.find_child("StartingFleet", true, false).tooltip_text.contains("starts with a " + str(C.MODULES[m]["n"]).to_lower()), "the hover names the carrier's bonus module")
		C.act("optAlt", "0"); await frames(4)
	else:
		pass_line("no desk admiral's Alternate plan fits a module today (the module hover is unexercised)")
	await frames(2)

# Neon R2 on PR 4021: two admirals with the same fleet size read "(same size)", never "3 ships instead of 3."
func admiral_diff_sizes() -> void:
	var same := 0; var other := 0; var bad := []
	for f in C.RUN_FACTIONS:
		C.picked_faction = str(f)
		var mine: Array = C._mine()
		C.picked_admiral = mine[0]
		var np: int = (C.ADMIRALS[mine[0]]["start"] as Array).size()
		for id in mine.slice(1):
			var na: int = (C.ADMIRALS[id]["start"] as Array).size()
			var d: String = ui._admiral_diff(id)
			var noun := ("bio-ship" if str(f) == "chorus" else "ship") + ("s" if na != 1 else "")
			if na == np:
				same += 1
				if not d.contains("Starting fleet: %d %s (same size)." % [na, noun]) or d.contains("instead of %d." % np): bad.append(str(id))
			else:
				other += 1
				if not d.contains("Starting fleet: %d %s instead of %d." % [na, noun, np]): bad.append(str(id))
	check(same > 0 and other > 0 and bad.is_empty(), "admiral diff: %d same-size tiles say (same size), %d others say instead of N (bad: %s)" % [same, other, str(bad)])

func build_campaign(owned_all: bool) -> void:
	if is_instance_valid(ui):
		ui.get_parent().queue_free()
		await frames(2)
	C = Campaign.new(); C.load_tables(); C.fixed_clock = true; C.teaching_tips = false; C.persist_on = false
	C.playtest_default = owned_all
	var host := Node.new(); host.name = "Host"; root.add_child(host)
	var story = load("res://story/story.gd").new(); story.name = "Story"; host.add_child(story)
	story.attach(C, false)
	ui = DeskUI.new(); ui.use_3d_map = false; host.add_child(ui); ui.bind(C)
	await frames()
	C.act("newRunScreen"); await frames()

func run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	prefs = Prefs.new(); prefs.name = "Main"; root.add_child(prefs)
	await build_campaign(true)
	check(str(C.page["kind"]) == "admiral", "the setup desk opens")
	# a spread of mastery: none, partway, at a threshold, mastered
	var mx := [0.0, 10.0, 30.0, 999.0]
	var i := 0
	for id in C.ADMIRALS:
		C.META["mastery"][id] = mx[i % mx.size()]; i += 1
	ui._dirty = true; await frames()
	var ear := Ear.new(); Kit.sound = ear; root.add_child(ear)
	var count := 0
	for res in [Vector2i(1920, 1080), Vector2i(1280, 1024)]:
		root.size = res
		for scale in ([0.9, 1.0, 1.15, 1.3] if res.y == 1080 else [1.0, 1.15, 1.3]):
			CampaignUI.UiScale.set_player(scale); ui._rescale(); ui._dirty = true; await frames()
			var f0 := fails
			for f in C.RUN_FACTIONS:
				C.act("pickFaction", str(f)); await frames(3)
				for id in C.page["data"]["mine"]:
					C.act("pickAdmiral", str(id)); await frames(3)
					var tag := "%dx%d %.2f %s/%s" % [res.x, res.y, scale, f, id]
					await desk_state(tag, res, scale)
					count += 1
					if res.y == 1080 and scale == 1.0: await hovers(tag, ear)
			if fails == f0: pass_line("%dx%d at %.2f: all six factions and their admirals" % [res.x, res.y, scale])
	pass_line("checked %d desks" % count)
	loud = true
	root.size = Vector2i(1920, 1080)
	CampaignUI.UiScale.set_player(1.0); ui._rescale(); ui._dirty = true; await frames()
	# the six diagrams differ
	var sigs := {}
	for f in C.RUN_FACTIONS:
		C.act("pickFaction", str(f)); await frames(3)
		var d = ui.page_box.find_child("DeskDiagram", true, false)
		sigs[str(d.shape_sig()).split(":")[1]] = str(f)
	check(sigs.size() == C.RUN_FACTIONS.size(), "six factions draw six different scenes (%d)" % sigs.size())
	# the unpicked tiles say how they differ
	var tiles: Array = ui.page_box.find_children("AdmiralPortrait", "Button", true, false)
	var diffs := tiles.filter(func(t): return str(t.get_meta("press_arg", "")) != str(C.picked_admiral))
	check(diffs.size() == 3 and diffs.all(func(t): return str(t.get_meta("hover_diff", "")).contains("Doctrine: ") and t.tooltip_text.contains(str(t.get_meta("hover_diff"))))
		and str(tiles.filter(func(t): return str(t.get_meta("press_arg", "")) == str(C.picked_admiral))[0].get_meta("hover_diff", "x")) == "",
		"each unpicked tile's hover names what it changes; the pick's has no diff")
	# the beat: plays once, then holds still
	prefs.settings.reduce_motion = false
	C.act("pickFaction", "eclipse"); await frames(2)
	var d = ui.page_box.find_child("DeskDiagram", true, false)
	var mid: float = d.beat
	check(d.is_processing() and mid < 1.0, "motion on: the beat plays (at %.2f)" % mid)
	await create_timer(Diagram.BEAT_TIME + 0.4).timeout
	await frames(2)
	d = ui.page_box.find_child("DeskDiagram", true, false)
	check(d.beat == 1.0 and not d.is_processing(), "the beat ends on the still pose and stops processing")
	d.play_beat()
	check(d.is_processing() and d.beat == 0.0, "a hover replays the beat")
	prefs.settings.reduce_motion = true
	d.play_beat()
	check(d.beat == 1.0 and not d.is_processing(), "under Reduce Motion a hover keeps the still pose")
	await alternate_fleet()
	admiral_diff_sizes()
	# locked tiles name their unlock cost (a profile that owns only the free admirals)
	await build_campaign(false)
	C.META["renown"] = 12
	ui._dirty = true; await frames()
	# issue 4030 R2: a fresh profile (no run, no mastery XP) shows no Mastery, bench line or Lineage words yet
	var fresh_words: Array = ui.page_box.find_children("*", "Label", true, false).map(func(l): return str(l.text)) \
		+ ui.page_box.find_children("*", "Button", true, false).map(func(b): return str(b.text))
	check(ui._desk_fresh() and ui.page_box.find_child("Mastery", true, false) == null
		and not fresh_words.any(func(t): return t.contains("benched") or t == "Lineage" or t.begins_with("Mastery")),
		"a fresh first run hides Mastery, the benched XP line and Lineage")
	var locked_ok := true
	for f in C.RUN_FACTIONS:
		C.act("pickFaction", str(f)); await frames(3)
		for t in ui.page_box.find_children("AdmiralPortrait", "Button", true, false):
			var id := str(t.get_meta("press_arg", ""))
			if id == "" or C.admiralOwned(id): continue
			locked_ok = locked_ok and str(t.get_meta("hover_diff", "")).contains("Locked. Unlock for " + C.numstr(C.ADMIRALS[id].cost) + " renown (you have 12)")
	check(locked_ok, "a locked tile's hover names its unlock cost and the renown in hand")
	var before := state()
	await hovers("locked profile", ear)
	check(state() == before, "the locked desk's hovers change nothing")
	# static: no GS.BLOOD, no em dash in the files this wave touched (the desk's own functions for campaign_ui.gd)
	var diag := FileAccess.get_file_as_string("res://ui/campaign/desk_diagram.gd")
	var cui := FileAccess.get_file_as_string("res://ui/campaign/campaign_ui.gd")
	var desk_src := cui.substr(cui.find("func _desk_button("), cui.find("func _run_opts_summary()") - cui.find("func _desk_button("))
	check(not diag.contains("BLOOD") and not desk_src.contains("BLOOD") and desk_src.length() > 1000, "no GS.BLOOD on the desk")
	for path in ["res://ui/campaign/desk_diagram.gd", "res://ui/campaign/campaign_ui.gd", "res://ui/theme/t3_kit.gd", "res://ui/campaign/test/desk_wave2_check.gd"]:
		check(not FileAccess.get_file_as_string(path).contains(String.chr(0x2014)), path.get_file() + ": no em dash")
	Kit.sound = null
	ear.queue_free()
	if is_instance_valid(ui): ui.get_parent().queue_free()
	prefs.queue_free()
	await frames(2)
	T3.clear_static()
	print("desk_wave2_check: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
