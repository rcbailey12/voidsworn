extends SceneTree
# Issue 4015 (Tier 3 UI Wave 2D): the debrief DB1 and the wreck ledger read their consequences in the locked Wave 2 grammar.
#   DB1: the named loss spotlight (no losses: the O mark and "No ships lost"; losses: the latest as a chip with the
#   captain's face, the ship's name, its hull silhouette and battle and round, earlier ones as faces, then "+N"), and the
#   upfront Renown and bench thresholds (before this run > now / next), checked against the paid receipt (the heir cards
#   became read-only bench cards in issue 4049 Package 2A).
#   Wreck ledger: before Confirm, a tow's command point projection and gauge (and the warning shape with the exact figures
#   when the cap blocks it), a refit's hold delta and how many ships can mount it now (the warning shape when none can),
#   and a strip's purse projection in credits or, for the Chorus, biomass.
#   R177: every trimmed explanation is gone from the always-visible words and present on a hover (MOUSE_FILTER_PASS).
#   RULEBOOK 9.9: the save text, the RNG state and the UID counter do not move while every wreck, choice, face, readout and
#   DB1 link is picked, hovered or opened. Hover never changes a height and plays no sound; words hold the 17 px floor
#   with no overlaps at 90 to 130 percent at 1080p and at 1280x1024.
# Run: godot --headless --path godot --script res://ui/campaign/test/debrief_wreck_wave2_check.gd
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const Report = preload("res://ui/campaign/after_action_report.gd")
const Ledger = preload("res://ui/campaign/debrief_ledger.gd")

class Ear extends Node:
	var heard := []
	func play(cue: String) -> void:
		heard.append(cue)

class QuietUI extends UI:
	func _map() -> Control: return Control.new()

var C
var ui
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if ok: print("ok    " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)

func frames(n := 4) -> void:
	for i in n: await process_frame

func fresh() -> void:
	if is_instance_valid(ui):
		root.remove_child(ui); ui.queue_free()
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "": printerr(err)
	C.persist_on = false; C.fixed_clock = true; C.teaching_tips = false
	ui = QuietUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)

# The run, the profile, the log, the RNG and the UID counter: nothing a preview may move (RULEBOOK 9.9).
func state() -> Array:
	return [C.save_text(), JSON.stringify(C.RUN) if C.RUN != null else "", C.rng.rng_u32(), C.UID, JSON.stringify(C.META)]

func visible_words(host: Node) -> String:
	var out := PackedStringArray()
	for l in host.find_children("*", "Label", true, false):
		if (l as Label).is_visible_in_tree(): out.append((l as Label).text)
	for b in host.find_children("*", "Button", true, false):
		if (b as Button).is_visible_in_tree(): out.append((b as Button).text)
	return "\n".join(out)

func hover_over(n: Control) -> void:
	var m := InputEventMouseMotion.new()
	m.position = n.get_global_rect().get_center(); m.global_position = m.position
	root.push_input(m)
	await frames(2)

# Hover a node, then rest on it for several frames: entering may give the one cue of a button under it (a bench card,
# a choice), resting gives none (no per-tick audio), and a read-out that is not a button gives none at all.
func hover_quiet(n: Control, ear: Ear, tag: String, may_cue: bool) -> void:
	var start := ear.heard.size()
	await hover_over(n)
	var entered := ear.heard.size()
	for i in 6:
		var m := InputEventMouseMotion.new()
		m.position = n.get_global_rect().get_center() + Vector2(0.5 * (i % 2), 0); m.global_position = m.position
		root.push_input(m)
		await frames(1)
	check(ear.heard.size() == entered, tag + ": resting on " + n.name + " plays nothing more")
	check(entered - start <= (1 if may_cue else 0), tag + ": entering " + n.name + " plays %s cue (%d)" % ["at most one" if may_cue else "no", entered - start])

# Words at the 17 px floor; the row's children side by side with no overlap; all inside the screen.
func row_audit(row: Control, tag: String, k: float) -> void:
	if row == null or not row.is_visible_in_tree():
		check(false, tag + ": row is shown"); return
	var screen := root.get_visible_rect().grow(1.0)
	for l in row.find_children("*", "Label", true, false):
		var lab := l as Label
		if not lab.is_visible_in_tree() or lab.text.strip_edges() == "": continue
		check(lab.get_theme_font_size("font_size") / k >= 16.5, tag + ": 17 px floor: " + lab.text)
		var r := lab.get_global_rect()
		check(r.position.x >= screen.position.x and r.end.x <= screen.end.x, tag + ": inside the screen's width: " + lab.text)
		var f := lab.get_theme_font("font")
		if lab.autowrap_mode == TextServer.AUTOWRAP_OFF and f != null:
			var w := f.get_string_size(lab.text, HORIZONTAL_ALIGNMENT_LEFT, -1, lab.get_theme_font_size("font_size")).x
			check(w <= lab.size.x + 2.0, tag + ": words fit their box: " + lab.text)
	for box in [row] + row.find_children("*", "BoxContainer", true, false):
		var kids := (box as Node).get_children().filter(func(c): return c is Control and (c as Control).is_visible_in_tree() and (c as Control).size.x > 1.0)
		for i in kids.size():
			for j in range(i + 1, kids.size()):
				check(not kids[i].get_global_rect().grow(-1.0).intersects(kids[j].get_global_rect().grow(-1.0)), tag + ": no overlap " + kids[i].name + " / " + kids[j].name)

func static_lints() -> void:
	# Zero GS.BLOOD (losses take the kit's danger meaning) and zero em dashes in the files this wave touched.
	for path in ["res://ui/campaign/debrief_ledger.gd", "res://ui/campaign/wreck_ledger.gd", "res://ui/campaign/after_action_report.gd", "res://ui/campaign/killmail.gd"]:
		var text := FileAccess.get_file_as_string(path)
		check(not text.contains("BLOOD"), path.get_file() + ": no GS.BLOOD")
		check(not text.contains(String.chr(0x2014)), path.get_file() + ": no em dash")

# ---------------------------------------------------------------- DB1
func loss_record(i: int, ship: Dictionary) -> Dictionary:
	var cap: Dictionary = ship["cap"].duplicate(true)
	if not cap.has("callsign"): cap["callsign"] = ""
	return {"kind": "lost_ship", "ship_id": ship["uid"], "battle_unit_id": "p%d" % i, "ship_name": "Pyre Witness %d" % (i + 1),
		"ship_class": str(C.HULLS[ship["tpl"]]["cls"]), "ship_template": ship["tpl"], "captain": cap,
		"killer_ship_id": "e1", "killer_ship_name": "Cordon", "killer_ship_class": "Destroyer", "weapon_id": "lance",
		"weapon_name": "Lance", "hazard_name": "", "round": 3 + i, "battle": 3, "sector": 1, "final_damage": 40.0 + i, "assists": []}

func debrief(losses: int, empty_fleet := false, fac := "sunward", admiral := "vex", mastery := 10.0) -> Array:
	C.rng.rnd_seed(4015)
	C.META = C.migrateMeta(C.defaultMeta()); C.META["opts"]["playtestAll"] = false
	C.META["renown"] = 34; C.META["stats"]["losses"] = 2; C.META["stats"]["wins"] = 1
	C.META["mastery"][admiral] = mastery
	var bench: Array = C.benchAdmirals(fac, admiral)
	for id in bench: C.META["mastery"][id] = 2 + bench.find(id) * 1.25
	C.tel_log.clear(); C.RUN = null; C.SAVED_RUN = null
	C.META["admirals"][admiral] = true
	C.newRun(admiral, fac)
	var R: Dictionary = C.RUN
	R["stats"] = {"battles": 6, "elites": 1, "bosses": 1, "kills": 24, "lost": losses}
	R["t0"] = C.now_ms() - 47 * 60000
	R["fallen"] = []
	if not (R.get("timeline") is Array): R["timeline"] = []
	var records := []
	for i in losses:
		var rec := loss_record(i, R["fleet"][i % R["fleet"].size()])
		R["timeline"].append(rec); records.append(rec)
	for i in 6:
		R["sector"] = 1 + i / 3
		C.tel("battle_end", {"kind": "boss" if i == 3 else "battle", "result": "win", "lost": losses if i == 2 else 0})
	R["sector"] = 2
	if empty_fleet:
		R["fleet"] = []; ui._end_last_flagship = {}
	C.endRun(false)
	return records

# Issue 4030: an unlock is one line ("Name · Alternate fleet unlocked") with what it grants on hover, and the page opens
# without the kit's ember scan crossing its text.
func badge_checks() -> void:
	var first: float = float(C.masteryThresholds("vex")[1])
	debrief(0, false, "sunward", "vex", first - 1.0)
	await frames()
	var L = ui.debrief
	var page: Control = L.sheet_content.get_child(0)
	check(not page.has_meta("t3_state") and not page.has_meta("t3_scan"), "badges: the debrief page opens with no ember scan over its text")
	var labels: Array = L.find_children("*", "Label", true, false)
	var head: Array = labels.filter(func(l): return l.text == "NEW THIS RUN")
	check(head.size() == 1, "badges: a run that crosses a perk shows NEW THIS RUN")
	if head.is_empty(): return
	var lines: Array = head[0].get_parent().get_children().filter(func(c): return c is Label and c != head[0])
	var want := "%s · %s unlocked" % [C.ADMIRALS["vex"].n, C.masteryPerk(1).n]
	var badge: Array = lines.filter(func(l): return l.text == want)
	check(badge.size() == 1 and str(badge[0].tooltip_text).contains(str(C.HULLS[C.altFleetPlan("vex", "sunward").fleet[0]].n)),
		"badges: \"%s\" is one line and its hover carries the fleet's hulls" % want)
	check(lines.all(func(l):
		var font: Font = l.get_theme_font("font")
		var width := font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
		return not str(l.text).contains(". ") and not l.clip_text and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING \
			and (l.get_line_count() == 1 if width <= l.size.x else l.get_line_count() > 1)),
		"badges: each award stays a title, wrapping only when needed without truncation: " + str(lines.map(func(l): return l.text)))


func db1_states() -> void:
	for sz in [Vector2i(1920, 1080), Vector2i(1280, 1024)]:
		for scale in ([0.9, 1.0, 1.15, 1.3] if sz.x == 1920 else [1.0, 1.15, 1.3]):
			root.size = sz
			UiScale.set_player(scale)
			ui._rescale()
			for losses in [0, 1, 3, 6]:
				var records := debrief(losses)
				await frames()
				var tag := "DB1 %dx%d @ %.2f, %d lost" % [sz.x, sz.y, scale, losses]
				await db1_case(tag, records)
	UiScale.set_player(1.0); root.size = Vector2i(1920, 1080); ui._rescale()

func db1_case(tag: String, records: Array) -> void:
	var L = ui.debrief
	check(L != null and not L._compact, tag + ": the full DB1 sheet")
	if L == null: return
	var sheet: Control = L.find_child("DebriefSheet", true, false)
	check(sheet is PanelContainer and sheet.get_meta("t3_style", &"") == T3.IDENTITY, tag + ": Tier 3 IDENTITY sheet wraps debrief")
	if root.size == Vector2i(1920, 1080) and is_equal_approx(UiScale.player, 1.0):
		var sc_max: float = L.sheet_scroll.get_v_scroll_bar().max_value if L.sheet_scroll != null else 0.0
		var sc_vis: float = L.sheet_scroll.size.y if L.sheet_scroll != null else 0.0
		check(L.sheet_content != null and L.sheet_content.size.y <= 1080.0 + 1.0 and sc_max <= sc_vis + 1.0,
			tag + ": 1.0x debrief fits <= 1080 px without scrolling (%.0f / %.0f)" % [sc_max, sc_vis])
	var k: float = L.k
	var spot: Control = L.find_child("LossSpotlight", true, false)
	check(spot != null, tag + ": the named loss spotlight is on the page")
	if spot == null: return
	check(absf(spot.size.y - float(UiScale.px(Ledger.SPOT_H, k))) <= 1.5, tag + ": the spotlight keeps its one row height (%.1f)" % spot.size.y)
	if records.is_empty():
		var mark: Control = spot.find_child("Glyph", true, false)
		check(mark != null and mark.get_meta("glyph") == &"full" and visible_words(spot) == "No ships lost", tag + ": no losses: the O mark and No ships lost, nothing else")
		check(spot.find_child("LossSpot", true, false) == null, tag + ": no losses: no chip")
	else:
		var latest: Dictionary = records.back()
		var chip: Control = spot.find_child("LossSpot", true, false)
		check(chip != null, tag + ": the latest loss is named")
		if chip != null:
			var ship_l: Label = chip.find_child("SpotShip", true, false)
			var when_l: Label = chip.find_child("SpotWhen", true, false)
			var hull: TextureRect = chip.find_child("SpotHull", true, false)
			var face: TextureRect = chip.find_child("SpotFace", true, false)
			check(ship_l != null and ship_l.text == latest["ship_name"], tag + ": the chip names the ship")
			check(when_l != null and when_l.text == "Battle %d, round %d" % [latest["battle"], latest["round"]], tag + ": the chip says the battle and round")
			check(hull != null and hull.texture != null and hull.size.x > 10.0, tag + ": the chip shows the hull silhouette")
			check(face != null and face.get_meta("portrait_id") == str(latest["captain"]["portrait_id"]) and face.size.x > 20.0, tag + ": the chip shows the captain's face")
			check(chip.tooltip_text.contains(str(latest["captain"]["full_name"])) and chip.tooltip_text.contains("Killed by Cordon"), tag + ": the chip's hover names the captain and the cause")
		var faces: int = spot.get_meta("faces")
		check(faces >= 1 and faces <= records.size(), tag + ": the row shows %d of %d faces" % [faces, records.size()])
		for i in range(1, faces):
			var thumb: TextureRect = spot.find_child("LossFace%d" % i, true, false)
			var rec: Dictionary = records[records.size() - 1 - i]
			check(thumb != null and thumb.get_meta("portrait_id") == str(rec["captain"]["portrait_id"]) and thumb.tooltip_text.contains(str(rec["ship_name"])), tag + ": face %d is the next loss back" % i)
		var more: Label = spot.find_child("SpotMore", true, false)
		if faces < records.size():
			check(more != null and more.text == "+%d" % (records.size() - faces), tag + ": the rest are counted (+%d)" % (records.size() - faces))
		else:
			check(more == null, tag + ": no count when every loss has a face")
	# R177: the captains-lost line is the spotlight's hover.
	check(spot.mouse_filter == Control.MOUSE_FILTER_PASS and spot.tooltip_text.begins_with("Captains lost:"), tag + ": captains lost is the spotlight's hover")
	check(not visible_words(L).contains("Captains lost:"), tag + ": captains lost is no longer a visible line")
	# The upfront Renown threshold, against the paid receipt.
	var run: Dictionary = C.page["data"]["run"]
	var paid: Dictionary = run["carry"]["inheritance"]
	var aff: Array = ui._end_afford(run)
	var renown: Control = L.find_child("RenownThreshold", true, false)
	if not aff[3].is_empty():
		var was := maxf(0.0, float(paid["balance"]) - float(run["carry"]["ren"]))
		check(renown != null and is_equal_approx(renown.get_meta("was"), was) and is_equal_approx(renown.get_meta("now"), float(C.META["renown"]))
			and is_equal_approx(renown.get_meta("next"), float(aff[3]["cost"])), tag + ": Renown reads before this run > now / next unlock from the receipt")
		var nn: Label = renown.find_child("NowNext", true, false) if renown != null else null
		check(nn != null and nn.text == C.numstr(C.META["renown"]) + " / " + C.numstr(aff[3]["cost"]), tag + ": the Renown figures are exact")
		var delta: Control = renown.find_child("Glyph", true, false) if renown != null else null
		check(delta != null and delta.get_meta("glyph") == (&"up_better" if float(run["carry"]["ren"]) > 0 else &""), tag + ": the Renown gain wears the kit's delta shape")
		check(renown != null and renown.mouse_filter == Control.MOUSE_FILTER_PASS and renown.tooltip_text.contains("Next unlock: " + str(aff[3]["n"])), tag + ": the Renown detail is a hover")
		row_audit(L.find_child("RenownThresholdRow", true, false), tag + " renown row", k)
	# The upfront bench thresholds.
	for card in L.cards:
		var id: String = str(card.get_meta("id"))
		var line: Dictionary = C.inheritanceLine(id)
		var row: Control = card.find_child("BenchThreshold", true, false)
		if line["next"] == null: continue
		var gain := 0.0
		for r in paid["shadow"]:
			if str(r["id"]) == id: gain = float(r["xp"])
		check(row != null and row.has_meta("now") and row.has_meta("next") and row.has_meta("was") and is_equal_approx(row.get_meta("now"), float(line["xp"])) and is_equal_approx(row.get_meta("next"), float(line["next"]))
			and is_equal_approx(row.get_meta("was"), maxf(0.0, float(line["xp"]) - gain)), tag + ": bench %s reads before this run > now / next level" % id)
		check(row != null and row.mouse_filter == Control.MOUSE_FILTER_IGNORE, tag + ": the bench readout leaves the card's hover alone")
		if row != null:
			row_audit(row, tag + " bench " + id, k)
			check(card.get_global_rect().grow(1.0).encloses(row.get_global_rect()), tag + ": bench %s readout stays inside its card" % id)
	# R177: the bench rule is the heading's hover.
	check(not visible_words(L).contains(Ledger.BENCH_RULE), tag + ": the bench rule is no longer a visible line")
	var heading: Label = null
	for item in L.ink:
		if item["text"] == "BENCHED ADMIRALS": heading = item["node"]
	check(heading != null and heading.mouse_filter == Control.MOUSE_FILTER_PASS and heading.tooltip_text.contains(Ledger.BENCH_RULE), tag + ": the bench rule is the heading's hover")
	row_audit(spot, tag + " spotlight", k)
	# Hover and open everything: no height moves, no sound, nothing written (RULEBOOK 9.9).
	var ear := Ear.new()
	var old_sound = Kit.sound
	Kit.sound = ear
	var before := state()
	var page_h: float = L.sheet_content.size.y
	var body_h: float = L.sheet_body.size.y if L.sheet_body != null else page_h
	var spot_h: float = spot.size.y
	var sc_clip: Rect2 = L.sheet_scroll.get_global_rect() if L.sheet_scroll != null else root.get_visible_rect()
	var targets: Array = [spot]
	for n in spot.find_children("*", "Control", true, false):
		if n.name == "LossSpot" or str(n.name).begins_with("LossFace") or n.name == "SpotMore": targets.append(n)
	for n in L.find_children("*", "Control", true, false):
		if n.name in ["RenownThreshold", "BenchThreshold", "NextUnlock"]: targets.append(n)
	if heading != null: targets.append(heading)
	for n in targets:
		var n_center: Vector2 = (n as Control).get_global_rect().get_center()
		var clip_rect: Rect2 = sc_clip if (L.sheet_scroll != null and L.sheet_scroll.is_ancestor_of(n)) else root.get_visible_rect()
		if not (n as Control).is_visible_in_tree() or not clip_rect.has_point(n_center): continue
		await hover_quiet(n, ear, tag, n.name == "BenchThreshold")   # a bench readout sits on its card, which may cue once
		n.get_tooltip(n.get_local_mouse_position())
		var cur_body_h: float = L.sheet_body.size.y if L.sheet_body != null else L.sheet_content.size.y
		check(is_equal_approx(L.sheet_content.size.y, page_h) and is_equal_approx(cur_body_h, body_h) and is_equal_approx(spot.size.y, spot_h), tag + ": hovering " + n.name + " moves no height")
	Kit.sound = old_sound
	ear.free()
	var chip2: Control = spot.find_child("LossSpot", true, false)
	if chip2 != null:
		var click := InputEventMouseButton.new(); click.button_index = MOUSE_BUTTON_LEFT; click.pressed = true
		chip2.gui_input.emit(click)
		await frames()
		var mail: Node = L.get_node_or_null("Killmail")
		check(mail != null, tag + ": the chip opens the loss record")
		if mail != null: mail.free()
	for which in ["cores", "hunter", "record", "renown", "lineage", "fleet", "losses"]:
		L.open_detail(which); await frames(2); L.close_detail()
	await frames()
	check(state() == before, tag + ": hovering, opening the record and every DB1 link writes nothing (save, RNG, UID)")

func db1_trims() -> void:
	debrief(0, true)
	await frames()
	var L = ui.debrief
	var tag := "DB1 empty fleet"
	check(not visible_words(L).contains("The fleet and its losses are recorded."), tag + ": the record note is no longer a visible line")
	var none: Label = null
	for item in L.ink:
		if item["text"] == "No ships still flying.": none = item["node"]
	check(none != null and none.mouse_filter == Control.MOUSE_FILTER_PASS and none.tooltip_text.contains("The fleet and its losses are recorded."), tag + ": the record note is the line's hover")
	# The compact sheet (a small window) keeps the spotlight and puts the bench rule on its heading too.
	# Issue 4597 (P2-9): the page is chosen by design px, so the small window is one narrow for its height (864 design px).
	root.size = Vector2i(800, 1000); ui._rescale()
	debrief(2)
	await frames()
	L = ui.debrief
	check(L._compact and L.find_child("LossSpotlight", true, false) != null, "DB1 compact: the spotlight is on the small-window sheet")
	check(not visible_words(L).contains(Ledger.BENCH_RULE), "DB1 compact: the bench rule is a hover")
	root.size = Vector2i(1920, 1080); ui._rescale()

# ---------------------------------------------------------------- the wreck ledger
func salvage_run(fac := "sunward") -> void:
	C.rng.rnd_seed(1402)
	C.newRun("vex", "sunward")
	var ship = C.newShip("penitent")
	ship["name"] = "Bright Censure"
	var spare = C.newShip("penitent")
	spare["name"] = "Quiet Resolve"
	C.RUN["fleet"] = [ship, spare]
	C.RUN["inventory"] = []
	C.RUN["credits"] = 500
	C.RUN["fac"] = fac
	if fac == "chorus": C.RUN["bio"] = 77
	C.ensureFlagship()
	C.mapScreen()

func directorate(cls: String) -> String:
	for id in C.HULLS:
		if C.HULLS[id].get("fac") == "meridian" and str(C.HULLS[id].get("cls")) == cls and C.factionGate("meridian", id) == null:
			return id
	return ""

func victory(wrecks: Array) -> void:
	var node = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]; C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": wrecks.size(), "rounds": 4, "lost": [], "xp": [], "wrecks": wrecks})

func ledger() -> Control:
	return ui.modal_box.find_child("WreckLedger", true, false)

func wreck_checks() -> void:
	for scale in [0.9, 1.0, 1.15, 1.3]:
		root.size = Vector2i(1920, 1080)
		UiScale.set_player(scale)
		ui._rescale()
		var tag := "Wreck ledger @ %.2f" % scale
		salvage_run()
		var tpl := directorate("Destroyer")
		victory([{"name": "Cordon destroyer", "tpl": tpl, "fac": "meridian", "cp": C.HULLS[tpl]["cp"], "cause": "blast", "wk": ["lance"], "by": "Bright Censure"},
			{"name": "Meridian picket", "tpl": directorate("Frigate"), "fac": "meridian", "cp": 1, "cause": "melt", "by": "Bright Censure"}])
		await frames()
		var l := ledger()
		check(l != null, tag + ": the ledger is on the card")
		if l == null: continue
		var k: float = ui.k
		var y: Dictionary = C.W["wrecks"][0]["yield"]
		var heights := {}   # pick -> the ledger's height with the cards open (issue 4864: the cards stand side by side)
		# Refit: the hold delta and the ships that can mount it now.
		check(l.choose("mod"), tag + ": the refit can be picked")
		await frames()
		var top: Control = l.consequence.find_child("ConsequenceTop", true, false)
		var low: Control = l.consequence.find_child("ConsequenceLow", true, false)
		var hold: int = C.RUN["inventory"].size()
		var expect: int = C.RUN["fleet"].filter(func(s): return C.fitBlock(s, y["mod"]) == "").size()
		var pick_mod: Control = l.find_child("Pick_mod", true, false)
		check(top.get_meta("hold") == hold and low.get_meta("fits") == expect
			and pick_mod.tooltip_text.contains("Hold %d \u2192 %d. Fits %d of %d ship" % [hold, hold + 1, expect, C.RUN["fleet"].size()]),
			tag + ": refit: the hold %d to %d (issue 4054 B1 arrow) and %d of %d ships that fit are the choice's hover" % [hold, hold + 1, expect, C.RUN["fleet"].size()])
		if expect > 0:
			# Issue 4030 R3: the Fit on buttons already make the choice clear, so no Hold or Fits clutter shows.
			check(top.find_child("Was", true, false) == null and low.find_child("FitWords", true, false) == null
				and l.dest_cards.size() == expect + 1 and l.dest_cards.values().all(func(b): return b.is_visible_in_tree()),
				tag + ": refit: with the ships shown, no hold or fit count clutter (R3)")
			# Issue 4299: every ship's card says how many of its slots are open, so a slot is never filled blind.
			for uid in l.dest_cards:
				if uid != "":
					var slot_words := visible_words(l.dest_cards[uid])
					var hull_slots := int(C.HULLS[C._ship(uid)["tpl"]]["slots"])
					check(slot_words.contains("%d/%d" % [C._ship(uid)["mods"].size(), hull_slots]), tag + ": %s shows its slots (%s)" % [C._ship(uid)["name"], slot_words])
			# Issue 4269: the whole effect shows (it was cut to a 48 letter clause), and the ships follow it with no empty band
			var effect: RichTextLabel = l.consequence.find_child("RefitEffect", true, false)
			var fit_btn: Control = null
			fit_btn = l.detail.find_child("WreckDestinations", true, false)
			var gap := 0.0   # issue 4864: the figure pills stand between them
			var stack: Array = l.consequence.get_children().filter(func(c): return c.is_visible_in_tree())
			for i in range(1, stack.size()): gap = maxf(gap, stack[i].global_position.y - stack[i - 1].get_global_rect().end.y)
			check(effect != null and effect.get_content_height() <= effect.size.y + 1.0 and not low.visible and stack[-1] == fit_btn
				and stack.find(effect) == stack.size() - 3 and gap < float(UiScale.px(30, k)),
				tag + ": refit: the whole effect, its figures and the ships follow with no empty band (issue 4269, %.0f)" % gap)
		else:
			check((top.find_child("Was", true, false) as Label).text == str(hold) and (top.find_child("Now", true, false) as Label).text == str(hold + 1), tag + ": refit: hold %d > %d" % [hold, hold + 1])
			check(top.find_child("Glyph", true, false).get_meta("glyph") == &"up_better", tag + ": refit: the hold gain wears the delta shape")
		check(low.mouse_filter == Control.MOUSE_FILTER_PASS and low.tooltip_text.contains("Bright Censure") and low.tooltip_text.contains("Quiet Resolve"), tag + ": refit: the ship list is the hover")
		var mod_d := str(C.MODULES[y["mod"]]["d"])
		var shown: RichTextLabel = l.consequence.find_child("RefitEffect", true, false)
		check(shown != null and shown.is_visible_in_tree() and shown.get_parsed_text() == mod_d and not pick_mod.tooltip_text.contains(mod_d),
			tag + ": the refit's whole effect is on the dialog, once (issue 4269)")
		heights["mod"] = l.size.y
		heights["fits"] = expect
		if expect == 0:   # issue 4054 B6: with Fit onto buttons the hold and fit row folds away
			row_audit(top, tag + " refit top", k)
			row_audit(low, tag + " refit low", k)
		# Strip for credits: the purse projection.
		check(l.choose("cred"), tag + ": credits can be picked")
		await frames()
		top = l.consequence.find_child("ConsequenceTop", true, false)
		var funds: float = C.hullFunds()
		check(top.get_meta("purse") == "credits" and funds == float(C.RUN["credits"]) and top.get_meta("funds") == funds and top.get_meta("after") == funds + float(y["cred"])
			and (top.find_child("Was", true, false) as Label).text == C.numstr(funds) and (top.find_child("Now", true, false) as Label).text == C.numstr(funds + float(y["cred"])),
			tag + ": credits: %s > %s" % [C.numstr(funds), C.numstr(funds + float(y["cred"]))])
		heights["cred"] = l.size.y
		row_audit(top, tag + " credits", k)
		# Every prize shows at once, so a pick moves nothing.
		check(absf(heights["mod"] - heights["cred"]) < 0.5, tag + ": the open cards keep one height across picks (%s)" % str(heights))
		# No ship can mount it: the warning shape, and the reasons on hover (not a line per ship).
		var mods: Array = C.MODULES.keys().filter(func(m): return m != y["mod"])
		for s in C.RUN["fleet"]: s["mods"] = [mods[0], mods[1]]
		C.victoryCard()
		await frames()
		l = ledger()
		l.choose("mod")
		await frames()
		low = l.consequence.find_child("ConsequenceLow", true, false)
		check(low.get_meta("fits") == 0 and low.find_child("FitMark", true, false).get_meta("glyph") == &"warn" and (low.find_child("FitWords", true, false) as Label).text == "No free refit slot in the fleet now", tag + ": full slots: the warning shape and the reason")
		check(low.tooltip_text.contains("Slots taken by") and not visible_words(l).contains("Slots taken by"), tag + ": R177: each ship's block is the hover, not a visible line")
		var warned: float = l.size.y
		l.choose("cred")
		await frames()
		check(absf(l.size.y - warned) < 0.5, tag + ": the warning keeps the cards' height across picks")
		l.choose("mod")
		await frames()
		var blocked: RichTextLabel = l.consequence.find_child("RefitEffect", true, false)
		check(blocked != null and blocked.is_visible_in_tree() and blocked.get_parsed_text() == mod_d, tag + ": the effect shows even when no ship can mount it (issue 4269)")
		# RULEBOOK 9.9: pick and hover everything.
		var before := state()
		var ear := Ear.new(); var old_sound = Kit.sound; Kit.sound = ear
		for i in l.wrecks.size():
			l.select(i)
			for kind in l.options(i):
				l.choose(kind)
				await frames(2)
				for n in [l.consequence, l.consequence.find_child("ConsequenceTop", true, false), l.consequence.find_child("ConsequenceLow", true, false), l.find_child("Pick_" + kind, true, false)]:
					var h: float = l.consequence.size.y
					await hover_quiet(n, ear, tag, true)   # issue 4864: every one stands on its card, which may cue once
					n.get_tooltip(n.get_local_mouse_position())
					check(is_equal_approx(l.consequence.size.y, h), tag + ": hovering %s on wreck %d moves no height" % [n.name, i + 1])
		Kit.sound = old_sound
		ear.free()
		check(state() == before and C.modal_d != null and C.modal_d["kind"] == "victory", tag + ": picking and hovering every wreck and choice writes nothing (save, RNG, UID)")
	UiScale.set_player(1.0); ui._rescale()

func tow_checks() -> void:
	salvage_run()
	C.RUN["fac"] = "hullbreakers"
	var towable: Array = C.HULLS.keys().filter(func(id):
		return C.HULLS[id].get("fac") == "hullbreakers" and float(C.HULLS[id]["cp"]) <= 2 and C.factionGate("hullbreakers", id) == null)
	check(not towable.is_empty(), "tow: the fixture has a towable Hullbreaker hull")
	if towable.is_empty(): return
	var hull: String = towable[0]
	var cp := float(C.HULLS[hull]["cp"])
	C.RUN["cpCap"] = C.fleetCP() + cp + 2
	victory([{"name": "Broken Crown", "tpl": hull, "cp": cp, "cause": "blast"}])
	await frames()
	var l := ledger()
	check(l.choose("tow"), "tow: the tow can be picked with room")
	await frames()
	var top: Control = l.consequence.find_child("ConsequenceTop", true, false)
	var used: float = C.fleetCP(); var cap: float = C.commandCap()
	check(top.get_meta("used") == used and top.get_meta("after") == used + cp and top.get_meta("cap") == cap, "tow: command points %s > %s / %s" % [C.numstr(used), C.numstr(used + cp), C.numstr(cap)])
	check((top.find_child("Now", true, false) as Label).text == C.numstr(used + cp) + " / " + C.numstr(cap) and top.find_child("Glyph", true, false).get_meta("glyph") == &"up_better", "tow: the projection reads in the kit's delta and chevron")
	var gauge: Control = l.consequence.find_child("CpGauge", true, false)
	check(gauge != null and gauge.get_meta("t3_style") == &"gauge" and is_equal_approx(gauge.get_meta("t3_fill"), (used + cp) / cap), "tow: the kit's level gauge shows the fleet after the tow")
	var stats: Label = l.consequence.find_child("TowStats", true, false)
	var th: Vector2 = l.tow_hull(hull)
	check(stats != null and stats.text.begins_with(C.clsName(C.HULLS[hull]["cls"])) and stats.text.contains("%s / %s hull (35%%)" % [C.numstr(th.x), C.numstr(th.y)]),
		"tow: the hull's class and the hull she arrives with at a glance (issue 4054 B6)")
	check(not visible_words(l.find_child("Pick_tow", true, false)).contains("Joins your fleet") and l.find_child("Pick_tow", true, false).tooltip_text.contains("Joins your fleet at 35% hull"), "tow: R177: the tow's terms are the choice's hover")
	row_audit(top, "tow top", ui.k); row_audit(stats.get_parent(), "tow low", ui.k)
	# Over the cap: the warning shape and the exact figures; tow is not offered.
	C.RUN["cpCap"] = C.fleetCP()
	C.victoryCard()
	await frames()
	l = ledger()
	l.change.pressed.emit()   # issue 4864: the reason stands with the prize cards
	await frames()
	var blocked: Control = l.find_child("TowBlocked", true, false)
	check(not "tow" in l.options(0) and blocked != null and blocked.find_child("Glyph", true, false).get_meta("glyph") == &"warn", "tow over the cap: the warning shape, and tow is not offered")
	var need: Label = blocked.find_child("TowNeed", true, false) if blocked != null else null
	check(need != null and need.text == "%s / %s CP, needs %s" % [C.numstr(C.fleetCP()), C.numstr(C.commandCap()), C.numstr(cp)] and visible_words(l).contains("No command points left to tow this wreck."), "tow over the cap: the exact reason")
	if blocked != null: row_audit(blocked, "tow over the cap", ui.k)

func chorus_checks() -> void:
	# Issue 4049 Package 2A: a scrap-only win is collected straight into the receipt, so the ledger needs a wreck with a refit
	salvage_run("chorus")
	var refit_tpl := directorate("Destroyer")
	victory([{"name": "Cordon destroyer", "tpl": refit_tpl, "fac": "meridian", "cp": C.HULLS[refit_tpl]["cp"], "cause": "blast", "wk": ["lance"], "by": "Bright Censure"},
		{"name": "Meridian picket", "tpl": directorate("Frigate"), "fac": "meridian", "cp": 1, "cause": "melt", "by": "Bright Censure"}])
	await frames()
	var l := ledger()
	check(l != null, "Chorus: a wreck with a refit keeps the salvage ledger")
	if l == null: return
	check(l.choose("cred"), "Chorus: digest can be picked")
	l.change.pressed.emit()
	await frames()
	var top: Control = l.consequence.find_child("ConsequenceTop", true, false)
	var gain := float(C.W["wrecks"][0]["yield"]["cred"])
	var bio := float(C.RUN["bio"])
	check(bio >= 77.0 and top.get_meta("purse") == "bio" and top.get_meta("funds") == bio and top.get_meta("after") == bio + gain
		and visible_words(top).contains("Biomass") and not visible_words(top).contains("Credits"), "Chorus: biomass %s > %s, not credits" % [C.numstr(bio), C.numstr(bio + gain)])
	# Issue 4030 R3: Vault spoils folds into the VictoryPay pill alongside Spoils in both credits and biomass purses, while
	# non-purse extras (Vault refit) remain visible on the card.
	for fac in ["sunward", "chorus"]:
		salvage_run(fac)
		var unit := "biomass" if fac == "chorus" else "credits"
		var node = C.RUN["map"]["cols"][0][0]
		node["rw"] = {"k": "cred"}
		C.RUN["pos"] = node["id"]; C.RUN["curNode"] = node["id"]
		C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"], "winCred": 80, "winMod": true},
			"kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": []})
		await frames()
		var tally: Control = ui.modal_box.find_child("VictoryPay", true, false)
		var card_words := visible_words(ui.modal_box)
		var vdata: Dictionary = C.RUN["reward"]["victory"]
		var pay := float(vdata["econ"]["bio"] if fac == "chorus" else vdata["credits"])
		var want_total: String = "+" + str(C.numstr(pay + 45.0 + 80.0)) + "\n" + ("biomass" if fac == "chorus" else "cr")
		check(tally != null and visible_words(tally) == want_total and tally.tooltip_text.ends_with(" " + unit + ".")
			and not card_words.contains("Spoils: +") and not card_words.contains("Vault spoils: +")
			and card_words.contains("Vault refit:")
			and tally.tooltip_text.contains("Battle pay +" + C.numstr(pay))
			and tally.tooltip_text.contains("Spoils +45")
			and tally.tooltip_text.contains("Vault spoils +80"),
			"victory %s: Spoils and Vault spoils fold into one %s total with breakdown on hover (%s)" % [
				fac, want_total.replace("\n", " "), tally.tooltip_text if tally != null else "none"])

# ---------------------------------------------------------------- the battle report (after_action_report.gd)
func report_checks() -> void:
	salvage_run()
	var ships: Array = C.RUN["fleet"]
	var rollups := {}
	for i in ships.size():
		rollups["p%d" % i] = {"side": "player", "ship_uid": ships[i]["uid"], "ship_name": ships[i]["name"], "captain": ships[i]["cap"],
			"kills": 2 - i, "damage_dealt": 120.0 - i * 50, "damage_taken": 30.0, "lost": i == 1, "hull_remaining": 0.0 if i == 1 else 50.0, "captain_xp": 3}
	var host := VBoxContainer.new()
	root.add_child(host)
	check(Report.append(ui, host, {"ship_rollups": rollups, "xp": [], "lost_ship_records": []}, 900.0, Callable()), "report: the table builds")
	await frames()
	var reason: Label = host.find_child("MvpReason", true, false)
	check(reason != null and reason.mouse_filter == Control.MOUSE_FILTER_PASS and reason.tooltip_text.contains("MVP score") and reason.tooltip_text.contains("Ties go"), "report: R177: the MVP formula is the reason's hover")
	check(not visible_words(host).contains("MVP score") and not visible_words(host).contains("Ties go"), "report: R177: the formula lines are gone from the table")
	var lost_name: Label = null
	for lab in host.find_children("*", "Label", true, false):
		if (lab as Label).text.ends_with("(Lost)"): lost_name = lab
	check(lost_name != null and lost_name.get_theme_color("font_color") == T3.colour(&"danger") and lost_name.get_theme_color("font_color") != GS.BLOOD, "report: a lost row takes the kit's danger meaning, not GS.BLOOD")
	host.free()

func run() -> void:
	root.size = Vector2i(1920, 1080); root.content_scale_size = Vector2i.ZERO
	fresh()
	await frames()
	static_lints()
	await db1_states()
	await db1_trims()
	await badge_checks()
	fresh()
	await frames()
	await wreck_checks()
	await tow_checks()
	await chorus_checks()
	await report_checks()
	print("Debrief and wreck Wave 2D: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	ui.queue_free(); await frames(); preload("res://render/ship_view.gd").clear_static()
	quit(0 if failures == 0 else 1)
