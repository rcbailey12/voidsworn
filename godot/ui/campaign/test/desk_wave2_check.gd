extends SceneTree
# Issue 4019 (Tier 3 UI Wave 2E, Admiral Desk AD5), headless:
#   godot --headless --path godot --script res://ui/campaign/test/desk_wave2_check.gd
# For all six factions and all four admirals, at 1920x1080 (UI scale 0.9, 1.0, 1.15, 1.3) and 1280x1024 (1.0, 1.15, 1.3):
#   - the one-beat faction diagram (desk_diagram.gd) sits in its recess beside the faction's name at a constant size,
#     draws this faction's scene, explains the move on its hover, and under Reduce Motion is the still pose at once;
#   - the dossier's crest watermark is the faction's authored crest, faint (alpha at most 0.12), takes no mouse, and every
#     word on the dossier keeps 4.5 to 1 over the watermark's brightest possible pixel;
#   - the starting fleet keeps one silhouette per ship; headless the live flagship falls back to them alone;
#   - Mastery's readout and notch match C.masteryXP and the thresholds (C.MASTERY_XP, or LINEAGE_XP for a lineage
#     admiral): XP to go, the notch on the next level's cell, the perk and its effect on the hover;
#   - R177: the faction blurb shows how the fleet fights and its history is on the hover (MOUSE_FILTER_PASS), nothing lost;
#   - 17 px floor, no overlap in the new rows, zero scroll at 1080p; at 1280x1024 no more scroll than AD-4's worst at
#     Normal and Large, and the new rows never wider than AD-4's (so the dossier never widens) at every scale.
# Then, at 1080 Normal: RULEBOOK 9.9 (hovering every tile, tab, the diagram, Mastery and the fleet never moves the run,
# the profile, the picks, the RNG or the UID, never changes a height, and plays no cue while resting); the six diagrams
# differ; the beat plays once and stops; locked tiles name their unlock cost; and the live podium sets up, is reused by a
# redraw, and is freed with the page, leaving no SubViewport or orphan behind. R2 (Artoo on PR 4021): on a desk whose
# Alternate plan changes the flagship, Standard and Alternate each show the roster, count, hover and live flagship that
# campaign.newRun really launches (a second campaign runs it), with no height jump, SubViewport leak or orphan on the
# toggle; and a same-size admiral's hover reads "(same size)", never "N ships instead of N". Static: no GS.BLOOD, no em dash.
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const Diagram = preload("res://ui/campaign/desk_diagram.gd")
const Podium = preload("res://ui/campaign/flagship_podium.gd")
const Portraits = preload("res://portraits/portraits.gd")

# AD-4's worst vertical overflow at 1280x1024 Normal and Large (measured on opus/issue-4015 a4ceab00 over every desk):
# this wave may only lower it. At Larger (1.3) AD-4 held most dossiers up to 51 px past the window's right edge, cutting
# words off; this wave's rows are no wider than AD-4's, so most now fit the width and the page scrolls instead (the
# words are all reachable). That size is held to width, not to AD-4's scroll.
const AD4_OVER_1280 := {1.0: 115.0, 1.15: 0.0}
# At 1280x1024 Larger, AD-4's own Mastery head and Command heading already hold the dossier a few px past the window's
# edge; this wave's rows are checked to be no wider than AD-4's (so the dossier never widens), not the window.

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
	var want: Vector2 = Diagram.SIZE_COMPACT if ui._desk_compact else Diagram.SIZE
	check(well != null and well.get_meta("t3_style", &"") == &"recess" and d != null and d.fac == fac
		and d.hull != null and d.hull.get_width() > 0
		and d.custom_minimum_size == Vector2(T3.px(want.x, k), T3.px(want.y, k)) and absf(d.size.y - d.custom_minimum_size.y) <= 1.0
		and d.tooltip_text.contains(str(Diagram.MOVES[fac])) and d.mouse_filter == Control.MOUSE_FILTER_PASS
		and not d._shapes.is_empty(), tag + " the faction diagram: its recess, cruiser silhouette, constant size, this faction, its hover")
	check(d != null and is_equal_approx(float(d.get_meta("draw_k", 1.0)), 1.5), tag + " issue 4030: the diagram's marks draw 1.5x inside the same box")
	check(d != null and d.beat == 1.0 and not d.is_processing(), tag + " Reduce Motion: the diagram is its still pose")
	var name_l: Label = page.find_child("FactionName", true, false)
	check(well != null and name_l != null and well.get_global_rect().position.x >= name_l.get_global_rect().end.x - 1.0
		and no_overlap(page.find_child("FactionWho", true, false), tag + " name row"), tag + " the diagram sits beside the name, clear of it")
	# Issue 4030 R2 (Ryan: "things aren't aligned"): the battle rule banner (glyph and words) spans the dossier edge to
	# edge, and the faction's name column starts with the admiral tiles.
	var rule_r: Rect2 = page.find_child("BattleRule", true, false).get_global_rect()
	var dos_r: Rect2 = page.find_child("AdmiralDossier", true, false).get_global_rect()
	var tiles_r: Rect2 = page.find_child("AdmiralTiles", true, false).get_global_rect()
	var who_r: Rect2 = page.find_child("FactionWho", true, false).get_global_rect()
	check(absf(rule_r.position.x - dos_r.position.x) <= 1.0 and absf(rule_r.end.x - dos_r.end.x) <= 1.0
		and absf(who_r.position.x - tiles_r.position.x) <= 1.0 and well.get_parent().name == "BattleRule"
		and absf(well.get_global_rect().position.x - dos_r.position.x) <= 1.0,
		tag + " the battle rule and its glyph line up with the dossier's edges, the name with the tiles (%s / %s)" % [rule_r, dos_r])
	# R177: the blurb
	var parts: Array = ui._blurb_split(str(C.FACTIONS[fac].get("blurb", "")))
	var bl: Label = page.find_child("FactionBlurb", true, false)
	check(bl != null and bl.text == parts[0] and (parts[1] == "" or (bl.tooltip_text == parts[1] and bl.mouse_filter == Control.MOUSE_FILTER_PASS))
		and (parts[1] + " " + parts[0]).strip_edges() == str(C.FACTIONS[fac]["blurb"]).strip_edges(), tag + " R177: the blurb's history is on its hover, nothing lost")
	# the watermark
	var dossier: PanelContainer = page.find_child("AdmiralDossier", true, false)
	var wm: TextureRect = dossier.find_child("CrestWatermark", true, false) if dossier != null else null
	var crest_fac := str(C.ADMIRALS[id].get("fac", fac))
	check(wm != null and wm.texture != null and wm.texture == Portraits.faction_crest(crest_fac) and wm.modulate.a <= 0.12
		and wm.mouse_filter == Control.MOUSE_FILTER_IGNORE and wm.get_parent().mouse_filter == Control.MOUSE_FILTER_IGNORE
		and wm.size.x > 8.0 and dossier.get_global_rect().grow(1).encloses(wm.get_global_rect()), tag + " the crest watermark: authored, faint, no mouse, inside the dossier")
	if wm != null:
		var worst := 99.0; var worst_t := ""
		for base in [T3.colour(&"face"), T3.colour(&"groove")]:
			var lit: Color = base.lerp(Color.WHITE, wm.modulate.a)
			for l in dossier.find_children("*", "Label", true, false):
				if (l as Label).text.strip_edges() == "" or not (l as Label).is_visible_in_tree(): continue
				var col: Color = (l as Label).get_theme_color("font_color")
				var cr := contrast(col, lit)
				if cr < worst: worst = cr; worst_t = (l as Label).text.left(24)
		check(worst >= 4.5, tag + " every dossier word keeps 4.5 to 1 over the watermark (worst %.2f, %s)" % [worst, worst_t])
	# the fleet
	var fleet: PanelContainer = dossier.find_child("StartingFleet", true, false) if dossier != null else null
	var ships: Array = fleet.find_children("Ship*", "TextureRect", true, false) if fleet != null else []
	check(ships.size() == C.ADMIRALS[id]["start"].size() and fleet.find_child("FlagshipPreview", true, false) == null,
		tag + " headless: every silhouette, no live podium (the fallback)")
	# mastery
	var m: Control = dossier.find_child("Mastery", true, false) if dossier != null else null
	var ro: Control = m.find_child("MasteryReadout", true, false) if m != null else null
	var thresholds: Array = C.masteryThresholds(id)
	var xp: float = C.masteryXP(id)
	var lvl: int = C.masteryLevel(id)
	var nxt = thresholds[lvl + 1] if lvl + 1 < thresholds.size() else null
	if C.LINEAGE_TREES.has(id) and C.lineageBuild(id)["capstone"] != null: nxt = C.capstoneMasteryNext(id)
	var gauge: Control = m.find_child("T3LevelGauge", true, false) if m != null else null
	var notches: Array = gauge.find_children("MasteryNotch", "", true, false) if gauge != null else []
	var to_go: Label = ro.find_child("MasteryToGo", true, false) if ro != null else null
	if nxt != null:
		var rem := float(nxt) - xp
		check(ro != null and float(ro.get_meta("xp")) == xp and float(ro.get_meta("next")) == float(nxt) and is_equal_approx(float(ro.get_meta("remaining")), rem)
			and to_go.text.begins_with(C.numstr(rem) + " XP to") and m.tooltip_text.contains(C.numstr(rem) + " XP to go") and m.mouse_filter == Control.MOUSE_FILTER_PASS,
			tag + " Mastery readout: %s XP to go matches the save and the thresholds" % C.numstr(rem))
		var ui_next: Dictionary = ui._mastery_next(id)
		check(notches.size() == 1 and notches[0].get_parent() == gauge.get_child(ui._mastery_state(id).done) and m.tooltip_text.contains(str(ui_next.perk)),
			tag + " the notch marks the next level's cell, the hover names its perk (" + str(ui_next.perk) + ")")
	else:
		check(ro != null and to_go.text == ("Evolution available" if C.LINEAGE_TREES.has(id) and C.lineageBuild(id)["capstone"] == null else "Mastered") and notches.is_empty(), tag + " mastered: the O mark, no notch")
	var pending: bool = ui._mastery_state(id).pending
	var bench: Control = m.find_child("BenchRow", true, false)
	var link: Button
	for child in bench.get_children():
		if child is Button: link = child
	var lead_ok: bool = link != null and link.text == "Lineage" and link.get_meta("press_act", "") == "lineage" if pending else ro.get_child(0).name == "Glyph"
	check(ro != null and lead_ok and no_overlap(m.find_child("BenchRow", true, false), tag + " bench row") and no_overlap(m, tag + " mastery") and no_overlap(m.find_child("MasteryHead", true, false), tag + " mastery head"),
		tag + " the readout and Lineage action stay clear of the bench line")
	# R177 at a narrow window: the next-unlock line moves from the head to the hover, never lost; at 1080 it stays put
	var nl: Label = m.find_child("MasteryNext", true, false) if m != null else null
	var mright := str(ui._mastery_state(id).right)
	if m != null and bool(m.get_meta("readout_inline", true)):
		check(nl != null and nl.text == mright and ro.get_parent().name == "BenchRow", tag + " the readout shares the bench line's row; the next-unlock line stays")
	else:
		check((res.y != 1080 or ui._mastery_state(id).pending) and nl == null and m.tooltip_text.contains(mright) and ro.get_parent().name == "MasteryHead", tag + " narrow: the readout takes the head, the next-unlock line is on the hover")
	# the floor and the fit
	var low := []
	for l in page.find_children("*", "Label", true, false):
		if (l as Label).is_visible_in_tree() and (l as Label).text.strip_edges() != "" and (l as Label).get_theme_font_size("font_size") < T3.px(17, k) - 1:
			low.append((l as Label).text.left(20))
	check(low.is_empty(), tag + " 17 px floor (%s)" % str(low))
	var over := scroll_over()
	if res.y == 1080:
		check(over <= 1.0, tag + " zero scroll at 1080p (over by %d)" % int(over))
	elif AD4_OVER_1280.has(scale):
		check(over <= float(AD4_OVER_1280[scale]) + 1.0, tag + " no more scroll than AD-4's worst at 1280x1024 (%d, AD-4 %d)" % [int(over), int(AD4_OVER_1280[scale])])
	# 1080p shows the whole desk; at 1280x1024 the page already scrolled under AD-4, so only the width is held there
	var vs: Vector2 = root.get_visible_rect().size
	var screen := Rect2(Vector2.ZERO, vs).grow(1) if res.y == 1080 else Rect2(-1, -100000, vs.x + 2, 200000)
	if res.y != 1080 and dossier != null:
		# AD-4's head: the level label, its gap and the wrapped next-unlock label; the narrow head may be no wider
		var head: Control = m.find_child("MasteryHead", true, false)
		var was := Kit.label(mright, 18, k, GS.TEXT2, Kit.medium_font())
		var ad4_head: float = head.get_child(0).get_combined_minimum_size().x + T3.px(16, k) + was.get_combined_minimum_size().x
		was.free()
		check(head.get_combined_minimum_size().x <= ad4_head + 1.0 and m.find_child("BenchRow", true, false).get_combined_minimum_size().x <= ad4_head + 1.0,
			tag + " the Mastery rows are no wider than AD-4's (%d, AD-4 %d)" % [int(head.get_combined_minimum_size().x), int(ad4_head)])
	check(screen.encloses(well.get_global_rect()) and (res.y != 1080 or screen.encloses(dossier.get_global_rect())), tag + " the diagram and the dossier are on screen (%s %s in %s)" % [well.get_global_rect(), dossier.get_global_rect(), vs])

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
	var dossier: Control = page.find_child("AdmiralDossier", true, false)
	var d0 := dossier.get_global_rect()
	var targets: Array = []
	targets.append_array(page.find_children("AdmiralPortrait", "Button", true, false))
	targets.append_array(page.find_child("FactionTabs", true, false).get_children())
	for nm in ["DeskDiagram", "Mastery", "StartingFleet", "FactionBlurb", "CommandWell"]:
		var n = page.find_child(nm, true, false)
		if n != null: targets.append(n)
	targets.append_array(page.find_children("Ship*", "TextureRect", true, false))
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
	check(absf(sel.size.y - h0) <= 0.5 and dossier.get_global_rect().is_equal_approx(d0), tag + " no height jump on hover")
	var e := InputEventMouseMotion.new(); e.position = Vector2(2, 2); e.global_position = e.position; root.push_input(e)
	await frames(2)

# What the run really launches with: a second campaign (the oracle) on the same profile runs campaign.newRun and
# returns [the flagship's hull, every hull in fleet order]. The desk is checked against this, never against itself.
func launched(oracle, id: String, fac: String, alt: bool) -> Array:
	oracle.META = C.META.duplicate(true)
	oracle.newRun(id, fac, {"alt": alt}, false)
	if oracle.RUN == null: return ["", []]
	var tpls := []
	for s in oracle.RUN["fleet"]: tpls.append(str(s["tpl"]))
	var f = oracle.flagshipOf()
	return [str(f["tpl"]) if f != null else "", tpls]

# One look at the desk's fleet well against what newRun launches.
func well_matches(tag: String, want: Array, alt: bool) -> void:
	var fleet: Control = ui.page_box.find_child("StartingFleet", true, false)
	var ships: Array = fleet.find_children("Ship*", "TextureRect", true, false) if fleet != null else []
	var cell: Control = fleet.find_child("FlagshipPreview", true, false) if fleet != null else null
	var pod: Control = cell.find_child("DeskPodium", true, false) if cell != null else null
	var names := []
	for t in want[1]: names.append(str(C.HULLS[t]["n"]))
	var tip_ok := fleet != null and fleet.tooltip_text.contains(", ".join(PackedStringArray(names))) and fleet.tooltip_text.contains("Flagship: " + str(C.HULLS[want[0]]["n"]) + ".")
	check(fleet != null and str(fleet.get_meta("flag_hid", "")) == want[0] and fleet.get_meta("roster", []) == want[1], tag + ": the well's roster and flagship are the ones newRun launches (%s, %s)" % [want[0], str(want[1])])
	check(ships.size() == want[1].size() and str(fleet.find_child("FleetCount", true, false).text).begins_with(str(want[1].size()) + " "), tag + ": one silhouette per ship and the count says %d" % want[1].size())
	check(str(fleet.find_child("FleetTitle", true, false).text).begins_with("ALTERNATE " if alt else "STARTING ") and fleet.tooltip_text.begins_with("Alternate starting " if alt else "Starting "), tag + ": the title and hover say which fleet this is")
	check(tip_ok, tag + ": the hover names every ship and the flagship")
	check(pod != null and str(pod.get_meta("podium_key", "")).begins_with(want[0] + "|"), tag + ": the live podium turns the flagship newRun names (%s)" % (str(pod.get_meta("podium_key", "")) if pod != null else "none"))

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
	var vp0 := root.find_children("*", "SubViewport", true, false).size()
	var orphans0 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var dossier: Control = ui.page_box.find_child("AdmiralDossier", true, false)
	var h0 := dossier.size.y
	var fh0: float = ui.page_box.find_child("StartingFleet", true, false).size.y
	well_matches("Standard", std, false)
	var pod0 = ui._desk_podium
	C.act("optAlt", "1"); await frames(6)
	check(C.run_opt["alt"], "optAlt 1 picks the Alternate fleet")
	well_matches("Alternate", alt, true)
	dossier = ui.page_box.find_child("AdmiralDossier", true, false)
	check(absf(dossier.size.y - h0) <= 0.5 and absf(ui.page_box.find_child("StartingFleet", true, false).size.y - fh0) <= 0.5 and scroll_over() <= 1.0,
		"Standard to Alternate: no height jump (dossier %.1f to %.1f), still no scroll" % [h0, dossier.size.y])
	check(not is_instance_valid(pod0) and root.find_children("*", "SubViewport", true, false).size() == vp0, "Standard to Alternate: the old flagship's podium is freed, one SubViewport stays")
	C.act("optAlt", "0"); await frames(6)
	well_matches("Back to Standard", std, false)
	dossier = ui.page_box.find_child("AdmiralDossier", true, false)
	check(absf(dossier.size.y - h0) <= 0.5 and root.find_children("*", "SubViewport", true, false).size() == vp0, "back to Standard: same height, one SubViewport")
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
	C.act("pickFaction", "deathless"); await frames(2)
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
	# the live podium: setup, reuse on a redraw, freed with the page
	var vp0 := root.find_children("*", "SubViewport", true, false).size()   # the UI's own (not the desk's) stay as they are
	var orphans0 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	ui.desk_podium_live = true
	C.act("pickFaction", "hegemony"); await frames(4)
	var cell: Control = ui.page_box.find_child("FlagshipPreview", true, false)
	var pod: Control = cell.find_child("DeskPodium", true, false) if cell != null else null
	var fleet: Control = ui.page_box.find_child("StartingFleet", true, false)
	check(pod != null and pod.get_script() == Podium and fleet.find_children("Ship*", "TextureRect", true, false).size() == C.ADMIRALS[C.picked_admiral]["start"].size()
		and fleet.get_global_rect().grow(1).encloses(cell.get_global_rect()) and scroll_over() <= 1.0, "live: the podium at the head of the line, every silhouette kept, still no scroll")
	check(pod != null and root.find_children("*", "SubViewport", true, false).size() == vp0 + 1, "one SubViewport for the desk's flagship")
	# issue 4030: the thumbnail's Hollow Sun is calmed (disc and lensed arcs at DESK_SUN_K), its core still black
	var stars: Array = pod.find_children("DeadStar", "", true, false) if pod != null else []
	var loud_sun := []
	for star in stars:
		for n in star.find_children("*", "MeshInstance3D", true, false):
			var m = (n as MeshInstance3D).material_override
			if m is ShaderMaterial and m.get_shader_parameter("gain") is float and float(m.get_shader_parameter("gain")) > 0.62 * ui.DESK_SUN_K + 0.001: loud_sun.append(str(n.name))
			if m is StandardMaterial3D and (m as StandardMaterial3D).albedo_color != Color.BLACK: loud_sun.append("core " + str(n.name))
	check(not stars.is_empty() and stars.all(func(st): return is_equal_approx(float(st.get_meta("desk_calmed", 0.0)), ui.DESK_SUN_K)) and loud_sun.is_empty(),
		"the thumbnail's Hollow Sun is calmed to %.1f, core black (%d stars, loud: %s)" % [ui.DESK_SUN_K, stars.size(), str(loud_sun)])
	ui._dirty = true; await frames(4)
	check(is_instance_valid(pod) and ui.page_box.find_child("DeskPodium", true, false) == pod, "a redraw with the same flagship keeps the same podium")
	C.act("pickFaction", "corsair"); await frames(6)
	check(not is_instance_valid(pod) and root.find_children("*", "SubViewport", true, false).size() == vp0 + 1, "a new flagship frees the old podium")
	pod = ui.page_box.find_child("DeskPodium", true, false)
	var back: Array = C.page["acts"].filter(func(x): return x[0] == "title")
	C.act("title", back[0][1] if not back.is_empty() else ""); await frames(6)
	check(str(C.page["kind"]) != "admiral" and not is_instance_valid(pod) and ui._desk_podium == null
		and root.find_children("*", "SubViewport", true, false).size() == vp0, "leaving the desk frees the podium and its SubViewport")
	check(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) <= orphans0, "no orphan nodes left behind (%d, was %d)" % [int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), orphans0])
	await alternate_fleet()
	ui.desk_podium_live = null
	admiral_diff_sizes()
	# locked tiles name their unlock cost (a profile that owns only the free admirals)
	await build_campaign(false)
	C.META["renown"] = 12
	ui._dirty = true; await frames()
	# issue 4030 R2: a fresh profile (no run, no mastery XP) shows no Mastery, bench line or Lineage words yet
	var fresh_words: Array = ui.page_box.find_children("*", "Label", true, false).map(func(l): return str(l.text)) \
		+ ui.page_box.find_children("*", "Button", true, false).map(func(b): return str(b.text))
	check(ui._desk_fresh() and ui.page_box.find_child("Mastery", true, false) == null
		and not fresh_words.any(func(t): return t.contains("benched") or t == "Lineage" or t.begins_with("MASTERY")),
		"a fresh first run hides Mastery 0/8, the benched XP line and Lineage")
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
	var desk_src := cui.substr(cui.find("func _desk() -> Control:"), cui.find("func _run_opts_summary()") - cui.find("func _desk() -> Control:"))
	check(not diag.contains("BLOOD") and not desk_src.contains("BLOOD") and desk_src.length() > 1000, "no GS.BLOOD on the desk")
	for path in ["res://ui/campaign/desk_diagram.gd", "res://ui/campaign/campaign_ui.gd", "res://ui/theme/t3_kit.gd", "res://ui/campaign/test/desk_wave2_check.gd"]:
		check(not FileAccess.get_file_as_string(path).contains(String.chr(0x2014)), path.get_file() + ": no em dash")
	Kit.sound = null
	ear.queue_free()
	if is_instance_valid(ui): ui.get_parent().queue_free()
	prefs.queue_free()
	await frames(2)
	T3.clear_static()
	Podium.clear_static()
	print("desk_wave2_check: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
