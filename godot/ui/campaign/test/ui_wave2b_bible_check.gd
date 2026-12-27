extends SceneTree
## Issue 4597 (UI-BIBLE-LOCK-1, Wave 2B): the shipyard, debrief, desk, fleet, career and loadout pages, headless.
##   1. Fix 8, the false words: a lost first run says lost, a Chorus Mark claims no shields (and no bio-ship has any), the
##      Meridian move is close formation fire with the rules' own figures and no shield drawn, and the nebula line says who
##      is harder to hit. The boss vault's title is plain ASCII.
##   2. Bible 4.4: a defeat reads one lead line and framed E3 pills with the run's own figures. A shipyard offer frames its
##      command points and its price, and the figures match the hull table and the order's button.
##   3. Batch 10A: every page keeps its 16:9 layout, stops growing on 21:9 and 32:9, and keeps its words apart on 5:4 and 4:3.
## Run: godot --headless --path godot --script res://ui/campaign/test/ui_wave2b_bible_check.gd

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Debrief := preload("res://ui/campaign/debrief_ledger.gd")
const Diagram := preload("res://ui/campaign/desk_diagram.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const StoryScript := preload("res://story/story.gd")
const Career := preload("res://story/career.gd")

const FULL_HD := Vector2i(1920, 1080)
# 1920x1017 is a maximized window on a 1080p screen: wider than 16:9, and still not an ultrawide.
const SIZES := [Vector2i(1024, 768), Vector2i(1280, 1024), Vector2i(1920, 1080), Vector2i(1920, 1017), Vector2i(2560, 1440), Vector2i(3840, 2160),
	Vector2i(3440, 1440), Vector2i(5120, 1440)]
const SCALES := [0.9, 1.0, 1.15, 1.3]   # Small, Normal, Large and Larger, as Settings offers them
# Inspector widths in window pixels at 1080p. Small text leaves room for the column, Large keeps the strip.
const SMALL_1080 := {"drydock": 613.0, "broker": 707.0}
const LARGE_1080 := {"drydock": 729.0, "broker": 841.0}
const COMFORT := ["lessons stay", "carries forward", "carries straight", "effort stays", "goes dark", "bio-ship falls silent", "run complete"]
const CARRIED := ["next fleet", "you keep", "keeps"]

var C := Campaign.new()
var ui: CampaignUI
var fails := 0
var sections := 0


func _initialize() -> void: _run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok: print("ok   " + what)
	else: fails += 1; printerr("FAIL " + what)


func frames(n := 3) -> void:
	for i in n: await process_frame


func _run() -> void:
	var err := C.load_tables()
	if err != "": printerr(err); quit(1); return
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	var orphans := _orphans()
	ui = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	await _window(FULL_HD, 1.0)
	_desk_copy()
	await _vault_title()
	await _debrief_copy()
	await _debrief_pills()
	await _bought_intel()
	await _yard_pills()
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			await _window(size, scale)
			var at := "%dx%d at %.2f" % [size.x, size.y, scale]
			await _debrief_layout(at)
			await _yard_layout(at)
			await _fleet_layout(at)
			await _podium_layout(at)
			await _map_layout(at)
	ui.queue_free()
	await frames(4)
	await _career_layout()
	UiScale.set_player(1.0)
	root.size = FULL_HD
	await frames(4)
	if _orphans() > orphans: Node.print_orphan_nodes()
	check(_orphans() <= orphans, "no orphan nodes are left behind (%d, was %d)" % [_orphans(), orphans])
	# A script error ends its section early without failing the run, so every section counts itself once it reaches its end.
	var due := 6 + SIZES.size() * SCALES.size() * 6
	check(sections == due, "every section ran to its end (%d of %d)" % [sections, due])
	print("ui_wave2b_bible_check: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


func _orphans() -> int: return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _window(size: Vector2i, scale: float) -> void:
	UiScale.set_player(scale)
	root.size = size
	await frames(1)
	ui._rescale()
	ui._dirty = true
	await frames(2)


# ---------------------------------------------------------------- reading a page

func _design() -> Vector2: return Vector2(root.size) / ui.k
func _wide() -> bool: return float(root.size.x) / root.size.y > 2.0   # 21:9 and up


func _labels(n: Node) -> Array:
	return n.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree())


func _words(n: Node) -> String:
	var out := PackedStringArray()
	for l in n.find_children("*", "Label", true, false) + n.find_children("*", "RichTextLabel", true, false): out.append(l.text)
	return "\n".join(out)


func _figure(pill: Node) -> String:
	var l: Label = pill.find_child("PillFigure", true, false) if pill != null else null
	return l.text if l != null else ""


func _caption(pill: Node) -> String:
	var l: Label = pill.find_child("PillCaption", true, false) if pill != null else null
	return l.text if l != null else ""


func _is_pill(p: Node, tone: String, tag: String) -> void:
	check(p != null and p.has_meta("t3_e3_pill") and str(p.get_meta("t3_pill_tone", "")) == tone, "%s is a framed E3 pill in the %s tone" % [tag, tone])
	if p == null: return
	check(p.find_child("PillIcon", true, false) != null, tag + " leads with its icon")
	var figure: Label = p.find_child("PillFigure", true, false)
	check(figure != null and figure.get_theme_font("font") == GS.num(), tag + " sets its figure in the kit's number face")
	check(p.tooltip_text.ends_with(".") and p.mouse_filter == Control.MOUSE_FILTER_PASS, tag + " explains itself in a whole sentence on hover")


func _yard() -> Yard:
	for n in ui.page_box.get_children():
		if n is Yard and not n.is_queued_for_deletion(): return n
	return null


func _new_run(fac: String) -> void:
	C.rng.rnd_seed(4597)
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["opts"]["playtestAll"] = false
	C.RUN = null; C.SAVED_RUN = null; C.modal_d = null
	var admiral: String = C.ADMIRALS.keys().filter(func(id): return C.ADMIRALS[id].get("fac", "sunward") == fac)[0]
	C.META["admirals"][admiral] = true
	C.newRun(admiral, fac)
	C.modal_d = null


# ---------------------------------------------------------------- 1. the false words

func _desk_copy() -> void:
	var said := (str(Diagram.MOVES["meridian"]) + " " + str(Diagram.TIPS["meridian"])).to_lower()
	check(Diagram.MOVES["meridian"] == "Fire as one", "the Meridian move is close formation fire (%s)" % Diagram.MOVES["meridian"])
	check(not said.contains("shield"), "the Meridian desk claims no shields")
	check(not Diagram._scene("meridian").any(func(s): return s.kind == "shield"), "its diagram draws no shield arc")
	var api := preload("res://rules/battle_api.gd").new()
	check(api.load_rules() == "", "the battle rules load")
	var t: Dictionary = api.R.TB
	for figure in ["within %d hexes" % int(t["SYNC_R"]), "+%d aim" % int(t["SYNC_AIM"]), "+%d%% damage" % roundi(float(t["SYNC_DMG"]) * 100.0)]:
		check(said.contains(figure), "its hover states the rule's own figure: " + figure)
	_new_run("sunward")
	C.RUN.map.cond = "dark"
	var line: String = CampaignUI.MapStatusBar.facts(C, false, false).rule
	check(line.contains("Ships inside a nebula are 15 harder to hit"), "the Dark sector line says who is harder to hit (%s)" % line)
	sections += 1


func _vault_title() -> void:
	_new_run("sunward")
	var acts := []
	C.A(acts, "takeRelic", C.RELICS.keys()[0])
	C.show_modal("relic", {"boss": true, "opts": C.RELICS.keys().slice(0, 1)}, acts)
	ui._dirty = true
	await frames(3)
	var title: Array = ui.find_children("*", "Label", true, false).filter(func(l): return l.text.to_lower().contains("s vault"))
	check(title.size() == 1 and title[0].text.contains("'") and not title[0].text.contains("\u2019"), "the boss vault's title uses the plain apostrophe")
	C.modal_d = null
	sections += 1


func _lose(fac: String, lost := 3, lessons := true) -> Control:
	_new_run(fac)
	var R: Dictionary = C.RUN
	R["sector"] = 2
	R["stats"] = {"battles": 5, "elites": 1, "bosses": 1, "kills": 14, "lost": lost}
	if lessons:
		var weak: Array = C.HUNTER_WEAK.keys()
		R["hunters"] = {"hullbreakers": {"fac": "hullbreakers", "persona": "x", "name": "Cinder Voss", "title": "", "met": 2.0, "beaten": 1.0, "weak": weak.slice(0, 2),
			"revealed": weak.slice(0, 2), "lessons": [{"w": weak[0], "t": "", "sector": 1, "taught": true}]}}
	R["fleet"] = []
	C.endRun(false)
	ui._dirty = true
	await frames(3)
	return ui.debrief


func _debrief_copy() -> void:
	for fac: String in C.RUN_FACTIONS:
		var L := await _lose(fac)
		var notice: Label = L.find_child("FirstLossNotice", true, false)
		check(notice != null and notice.text.contains("LOST") and notice.text.contains("YOU KEEP ITS RENOWN"), fac + ": a lost first run says it was lost and what stays")
		if fac != "sunward": check(notice != null and notice.text == "FIRST RUN LOST. YOU KEEP ITS RENOWN.", fac + ": the exact notice")
		check(L._outcome() == "Fleet lost in Sector II." and _words(L).contains(L._outcome()), fac + ": one lead line says where the fleet was lost")
		L.open_detail("record")
		await frames(2)
		var all := _words(L).to_lower()
		check(COMFORT.all(func(w): return not all.contains(w)), fac + ": no comfort line on the page or in The record")
		var kept: Node = L.overlay.find_child("RunKeeps", true, false)
		check(kept != null, fac + ": The record shows the first loss in pills")
		var over: Label = kept.get_parent().get_child(kept.get_index() - 1) if kept != null else null
		check(over != null and over.text == "This fleet's run", fac + ": the pills are headed as this run's own (%s)" % (over.text if over != null else "none"))
		# The record's own carry-over line (Renown, core progress and the admiral's lessons) is true, so it stays. No Hunter in it.
		var told := _words(L.overlay).to_lower()
		check(CARRIED.all(func(w): return not told.contains(w)) and Array(told.split("\n")).all(func(line): return not line.contains("carry") or not (line.contains("hunter") or line.contains("weakness"))), fac + ": The record never says a Hunter weakness outlasts the run")
		var story := str(C.runEnding(L.R, false))
		check(not story.is_empty() and _words(L.overlay).contains(story), fac + ": The record tells the whole story ending")
		if kept != null: _is_pill(kept.get_child(0), "money", fac + ": The record's Renown figure")
	var quiet := await _lose("eclipse", 0)
	check(not _words(quiet).contains("Fleet lost"), "a defeat with no ship lost never claims a lost fleet")
	sections += 1


# ---------------------------------------------------------------- 2. the pills

func _debrief_pills() -> void:
	var L := await _lose("meridian")
	var carry: Dictionary = L.R["carry"]
	var row: Control = L.find_child("RunKeeps", true, false)
	check(row != null and row.get_child_count() == 3, "a defeat shows three pills")
	if row == null: return
	var renown := row.find_child("KeepRenown", false, false)
	var xp := row.find_child("KeepXp", false, false)
	var weak := row.find_child("KeepWeakness", false, false)
	_is_pill(renown, "money", "the Renown figure")
	_is_pill(xp, "good", "the admiral XP figure")
	_is_pill(weak, "neutral", "the Hunter weakness count")
	check(_figure(renown) == "+" + C.numstr(carry["ren"]), "Renown is the run's own figure (%s)" % _figure(renown))
	check(_figure(xp) == "+" + C.numstr(snappedf(float(carry["mxGain"]), 0.1)), "admiral XP is the run's own figure (%s)" % _figure(xp))
	check(_figure(weak) == "2", "a weakness both taught and revealed counts once (%s)" % _figure(weak))
	check(not _words(L.sheet_scroll).contains(C.runEnding(L.R, false)), "the story ending waits in The record")
	var broke: Dictionary = L.R.duplicate(true)
	broke["carry"]["ren"] = 0.0
	var none: Control = Debrief.keeps(C, broke, ui.k)
	var bare: Control = none.find_child("KeepRenown", false, false)
	check(_figure(bare) == "+0" and not bare.tooltip_text.contains("spend"), "no Renown reads +0 and offers nothing to spend (%s)" % bare.tooltip_text)
	none.free()
	# A replay starts with no Hunter known, so nothing on the page may say a weakness outlasts the run.
	C.newRun(str(L.R["admiral"]), "meridian")
	check(C.RUN["hunters"].values().all(func(n): return n["revealed"].is_empty()), "the next run starts with no Hunter weakness known")
	L = await _lose("meridian", 3, false)
	check(L.find_child("KeepWeakness", true, false) == null, "no weakness found shows no pill")
	_new_run("sunward")
	C.RUN["sector"] = 3
	C.endRun(true)
	ui._dirty = true
	await frames(3)
	check(ui.debrief.find_child("RunKeeps", true, false) == null, "a victory keeps its own page")
	sections += 1


# The Data broker sells a weakness of a Hunter the run has not met. Bought through the event itself, then lost before the meeting.
func _bought_intel() -> void:
	_new_run("sunward")
	C.RUN["credits"] = 100
	C.show_event(C.EVENTS.filter(func(e): return e.get("id") == "broker")[0])
	C.act("eventChoice", "0")
	C.modal_d = null
	var hunter: Dictionary = C.hunterRead()
	check(int(C.RUN["credits"]) == 40 and hunter["revealed"].size() == 1 and float(C.z0(hunter["met"])) == 0.0, "the dossier costs 60 credits and names 1 weakness before any meeting")
	var named := str(C.BattleAPI.hunter_entry(C.HUNTER_WEAK, hunter["revealed"][0], hunter["fac"])["n"])
	C.RUN["fleet"] = []
	C.endRun(false)
	ui._dirty = true
	await frames(3)
	var pill: Control = ui.debrief.find_child("KeepWeakness", true, false)
	_is_pill(pill, "neutral", "bought Hunter intel")
	check(_figure(pill) == "1" and _caption(pill) == "Hunter weakness" and pill.tooltip_text.contains(named), "bought intel counts on the Defeat screen and its hover names it (%s)" % named)
	ui.debrief.open_detail("hunter")
	await frames(2)
	var lesson := _words(ui.debrief.overlay)
	check(lesson.contains(named) and lesson.contains("you never met") and not lesson.contains("No Hunter meeting"), "the Hunter lesson names the bought weakness too")
	# A lesson and a reveal of one weakness are one entry. The same weakness of a second Hunter is its own.
	var run: Dictionary = ui.debrief.R.duplicate(true)
	run["carry"]["inheritance"]["hunter"]["lessons"] = [{"fac": hunter["fac"], "w": hunter["revealed"][0]}]
	check(Debrief.weaknesses(C, run).size() == 1, "a weakness taught and bought counts once")
	run["hunters"]["other"] = {"fac": "eclipse" if hunter["fac"] != "eclipse" else "chorus", "met": 0.0, "revealed": hunter["revealed"].duplicate()}
	check(Debrief.weaknesses(C, run).size() == 2, "each Hunter's weakness counts on its own")
	sections += 1


func _open_yard(fac: String, tab := "broker") -> Yard:
	_new_run(fac)
	C.RUN["credits"] = 650
	C.RUN["bio"] = 650
	var hulls: Array = ["warden", "penitent"].map(func(h): return C.equivHull(h, fac))
	C.shipyardScreen({"id": "W2B", "type": "shipyard", "stock": {"hulls": hulls, "cap": [], "mods": [C.MODULES.keys()[0]], "sold": []}})
	ui._dirty = true
	await frames(3)
	var yard := _yard()
	yard._set_tab(tab)
	await frames(2)
	return yard


func _yard_pills() -> void:
	for fac: String in ["sunward", "chorus"]:
		var bio := fac == "chorus"
		var yard := await _open_yard(fac)
		check(yard._hull_cards.size() == 2, fac + ": two hulls on offer")
		for card in yard._hull_cards:
			var points := float(C.HULLS[card.offer["tpl"]]["cp"])
			var cp: Node = card.find_child("CpPill", true, false)
			var price: Node = card.find_child("PricePill", true, false)
			var over: bool = C.fleetCP() + points > C.commandCap()
			_is_pill(cp, "bad" if over else "neutral", "%s %s command points" % [fac, card.title.text])
			_is_pill(price, "money", "%s %s price" % [fac, card.title.text])
			var order: Button = card.foot.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "buyHull")[0]
			check(_figure(cp) == C.numstr(points) and _caption(cp) == "CP", "%s: the pill states the hull's command points (%s)" % [fac, _figure(cp)])
			check(order.text.contains(" %s " % _figure(price)), "%s: the pill and the order name one price (%s, %s)" % [fac, _figure(price), order.text])
			check(_caption(price) == ("biomass" if bio else "cr"), "%s: the price is in the fleet's own purse" % fac)
			check(not _words(card).contains("Takes ") and not card.line.text.contains("CP"), "%s: the line under the name repeats no figure (%s)" % [fac, card.line.text])
		yard._set_tab("drydock")
		var hex := yard._offers.hexes[0]
		hex.pressed.emit()
		await frames(2)
		var pill := hex.get_parent().get_child(1)
		_is_pill(pill, "money", fac + " refit price")
		check(_figure(pill) == C.numstr(C.preview_op("buyMod", "", 0)[0].cost), fac + " picked price matches campaign")
		var mark: Array = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "upgradeMk")
		var says := str(mark[0].tooltip_text).to_lower() + _words(yard._details_box).to_lower()
		check(says.contains("20%") and says.contains("shields") == not bio, "%s: a Mark claims shields only for a fleet that has them" % fac)
	C.RUN["cpCap"] = C.fleetCP()
	ui._dirty = true
	await frames(3)
	var full := _yard()
	check(not full._hull_cards.is_empty() and full._hull_cards.all(func(card): return card.find_child("CpPill", true, false).get_meta("t3_pill_tone", &"") == &"bad"), "a hull past the limit turns its command point pill red")
	for id: String in C.HULLS:
		if C.HULLS[id].get("fac") == "chorus" and not C.HULLS[id].has("variant"):
			if float(C.z0(C.HULLS[id].get("sh"))) > 0.0: check(false, "no bio-ship has shields: " + id)
	sections += 1


# ---------------------------------------------------------------- 3. every window

func _debrief_layout(at: String) -> void:
	var L := await _lose("sunward")
	var d := _design()
	check(L._compact == (d.x < 1000.0 or d.y < 700.0), "%s: the debrief picks its page by design px (%s, compact %s)" % [at, d, L._compact])
	var row: Control = L.find_child("RunKeeps", true, false)
	var window := Rect2(Vector2.ZERO, Vector2(root.size))
	check(row != null and row.get_children().all(func(p): return window.encloses(p.get_global_rect())), at + ": every pill is whole on the first screen")
	check(window.grow(1.5).encloses(L.primary.get_global_rect()), at + ": the next run's button stays in sight")
	sections += 1


func _yard_layout(at: String) -> void:
	for tab: String in ["drydock", "broker"]:
		var yard := await _open_yard("sunward", tab)
		var page: Control = yard.find_child("YardContentMargin", true, false).get_child(0)
		var r := page.get_global_rect()
		var said := "%s, %s" % [at, tab]
		check(absf(r.get_center().x - root.size.x * 0.5) <= 1.5 and (not _wide() or r.size.x <= ui.px(2240) + 1.0), "%s: the yard is centred, and no wider than 2240 on ultrawide (%.0f)" % [said, r.size.x / ui.k])
		if yard._compact: continue
		var panel: Control = yard._inspector_panel
		var most := 760.0 if tab == "drydock" else 860.0
		if _wide():
			check(panel.size.x <= most * ui.k + 2.0, "%s: the inspector is no wider than %d (%.0f)" % [said, most, panel.size.x / ui.k])
		else:
			if root.size == FULL_HD and is_equal_approx(UiScale.player, 0.9):
				check(yard._fleet_scroll is Yard.YardFleetColumn and absf(panel.size.x - SMALL_1080[tab]) <= 1.5,
					"%s: inspector beside the fleet column is %.0f px (expected %.0f)" % [said, panel.size.x, SMALL_1080[tab]])
			if root.size == FULL_HD and is_equal_approx(UiScale.player, 1.15):
				check(yard._fleet_scroll is Yard.FleetCardStrip and absf(panel.size.x - LARGE_1080[tab]) <= 1.5,
					"%s: inspector above the fleet strip is %.0f px (expected %.0f)" % [said, panel.size.x, LARGE_1080[tab]])
			check(is_equal_approx(r.position.x, float(yard._pad)), said + ": the page keeps its old edges")
			check(is_equal_approx(panel.size_flags_stretch_ratio / yard._mid_area.size_flags_stretch_ratio, 39.0 / 61.0 if tab == "drydock" else 45.0 / 55.0), said + ": the inspector keeps its old share")
		var broken := []
		if tab == "broker":
			for card in yard._hull_cards:
				for p: Control in card.find_children("*Pill", "PanelContainer", true, false):
					if p.get_global_rect().end.x > card.get_global_rect().end.x + 1.0: broken.append(p.name)
			check(broken.is_empty(), "%s: every pill stays inside its offer %s" % [said, broken])
	sections += 1


func _fleet_layout(at: String) -> void:
	_new_run("sunward")
	while C.RUN["fleet"].size() < 12: C.RUN["fleet"].append(C.newShip("penitent"))
	C.fleetScreen("")
	ui._dirty = true
	await frames(4)
	var page: Control = ui.fleet_manifest
	var art: Control = page.workspace.find_child("ShipArt", true, false)
	check(art.size.y <= (page.height - 330.0) * 0.58 * ui.k + 1.5, "%s: the ship art leaves the refits their room (%.0f)" % [at, art.size.y / ui.k])
	if root.size.x * 9 <= root.size.y * 16: check(absf(art.size.y - page.middle_w * 0.54 * ui.k) <= 1.5, at + ": the art keeps its old height")
	var slots: Array = page.workspace.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("slot"))
	check(not slots.is_empty() and slots[0].get_global_rect().end.y <= page.workspace.get_global_rect().end.y + 1.0, at + ": the first refit slot shows without scrolling")
	for l: Label in _labels(page.manifest_scroll).filter(func(l): return l.text == "Command points"):
		var beside: Label = l.get_parent().get_child(0)
		var end := beside.global_position.x + beside.get_theme_font("font").get_string_size(beside.text, HORIZONTAL_ALIGNMENT_LEFT, -1, beside.get_theme_font_size("font_size")).x
		check(end <= l.global_position.x or l.global_position.y >= beside.global_position.y + 30.0 * ui.k, at + ": \"Command points\" clears its group's heading")
	# The drawn lines of each row's class name, against the row's own bottom edge: a wrapped one must not run into the next ship.
	var spilled := []
	for r in page.rows:
		var row: Button = r["button"]
		for l: Label in _labels(row).filter(func(l): return l.text == str(C.HULLS[r["ship"]["tpl"]]["n"])):
			var bottom := l.global_position.y + l.get_line_count() * l.get_line_height()
			if bottom > row.get_global_rect().end.y + 1.0: spilled.append(str(r["ship"]["name"]))
	check(spilled.is_empty() and page.rows.size() >= 12, "%s: every fleet row holds its ship's whole class name %s" % [at, spilled])
	var sheet: ScrollContainer = page.detail.find_children("*", "ScrollContainer", true, false)[0]
	# Against the page's own column: the scroll box grows with its content, so its size would always pass.
	var table_w: float = sheet.get_child(0).get_combined_minimum_size().x / ui.k
	check(table_w <= page.sheet_w + 1.0, "%s: the weapon table fits its column (%.0f in %.0f)" % [at, table_w, page.sheet_w])
	sections += 1


func _podium_layout(at: String) -> void:
	_new_run("sunward")
	C.aspectScreen()
	ui._dirty = true
	await frames(4)
	var stage: Control = ui.podium
	var plate: Control = stage.get_parent().get_child(1)
	var column := Rect2(plate.global_position.x, 0, stage.get_global_rect().end.x - plate.global_position.x, 1)
	# The live camera's own projection of the hull's middle, never the formula the page uses.
	var hull: float = stage.global_position.x + stage._camera.unproject_position(Vector3.ZERO).x * stage.size.x / float(stage._vp.size.x)
	if _wide():
		check(hull > column.position.x and absf(hull - column.get_center().x) <= 72.0 * ui.k + 1.0, "%s: the flagship stands over its own name plate (%.0f, plate %.0f to %.0f)" % [at, hull, column.position.x, column.end.x])
	else:
		check(absf(hull - stage.get_global_rect().get_center().x) <= 1.5, at + ": the flagship keeps the middle of its stage")
	sections += 1


func _map_layout(at: String) -> void:
	_new_run("sunward")
	C.RUN["boons"] = C.BOONS.keys().slice(0, 4).map(func(id): return {"id": id, "r": 0})
	C.RUN["relics"] = C.RELICS.keys().slice(0, 4)
	C.mapScreen()
	ui._dirty = true
	await frames(4)
	var strip: Control = ui.page_box.find_child("BuildStrip", true, false)
	var bar: Control = ui.page_box.find_child("MapStatusBar", true, false)
	check(strip != null and bar != null and bar.find_child("MapCurrency", true, false) != null, at + ": the map shows the build strip and purse in the bar")
	if strip == null or bar == null: return
	check(not strip.get_global_rect().intersects(bar.get_global_rect()), "%s: the strip clears the bar (%s, %s)" % [at, strip.get_global_rect(), bar.get_global_rect()])
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(strip.get_global_rect()), at + ": the strip is inside the window")
	check(absf(strip.get_global_rect().end.x - root.size.x + ui.px(CampaignUI.MAP_EDGE)) <= 1.5, at + ": the strip takes the free right edge")
	sections += 1


func _career_layout() -> void:
	var story := StoryScript.new()
	root.add_child(story)
	story.career.P = Career.default_profile()
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			UiScale.set_player(scale)
			root.size = size
			await frames(2)
			var screen: Control = story.open_career()
			await frames(3)
			var page: Control = screen.find_child("CareerMargin", true, false).get_child(0)
			var r := page.get_global_rect()
			var room := minf(float(screen.px(1730)), size.x - 2.0 * screen.px(72))
			check(absf(r.size.x - room) <= 2.0 and absf(r.get_center().x - size.x * 0.5) <= 1.5, "%dx%d at %.2f: the Career page is centred and at most 1730 wide (%.0f)" % [size.x, size.y, scale, r.size.x / screen.k])
			sections += 1
			screen._close()
			await frames(2)
	story.free()
