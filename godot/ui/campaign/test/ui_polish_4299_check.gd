extends SceneTree
## Issue 4299 (Refs 4255; Ryan's locked pick 2A and Decision 11 items A2 to B9): the campaign, shipyard, dialog, Lineage and
## map polish, headless, each surface at 1920x1080 at Larger (1.3) and at 2560x1440 at Normal (1.0), the tightest and the
## roomiest (issue 4521). The choices, the crowded sectors and the named camera poses keep their own sizes.
##   1. Dialogs: the words stand centred in the frame and the frame in the window, scrolled or not.
##   2. Sector briefing: opening the Enemy dossier moves neither the frame nor its toggle, and scarcity is said once.
##   3. Colours: every checked text colour reads at 4.5:1 or better on gunmetal, 7:1 on the scrim over a white scene.
##   4. Fleet strip: names, classes, pictures and refit slots line up across the cards, and a ship off the edge is counted.
##   5. Shipyard: the command point bar is true past 12 points, bow points right on the radar, and the Faction Catalog waits
##      folded with its count, draws nothing from the random stream and never names an unreleased hull.
##   6. Lineage: the head never scrolls, no box holds the last tier, one Record button; playtest mode owns every variant.
##   7. Choices (A5): real keys. A digit or a first Enter or Space only selects; the next takes it; on Reroll it only rerolls.
##      A digit pressed from Reroll, Keep or Back brings the keyboard to its option, so Enter takes that and nothing else.
##   8. Map, in 3D: names keep off every visible route and every stop's icon with its Hunter diamond (five crowded sectors
##      too), long ship names are whole, and the build strip, the legend and the framed links are there.
##      The name of your stop stands clear of every bracket, stop icon, the sun, the page's controls and the window's edge,
##      also zoomed in and with the stop panned to, and half over, every side of the window. It shows exactly while the
##      ivory brackets or a hull of the fleet can be seen on the map, is one line, and is absent before the first jump (4320).
##   9. A focused Buy, Rebuild, Grow or Buy & fit wears no key (issue 4320): its words stay whole and centred, and picking it
##      moves nothing. It keeps the keyboard wherever the pointer goes, and Enter or Space buys it, whatever offer is lit.
##      Its hover alone names those keys, with the price and any detail as before; so do a captured hull's and the paid repairs'.
##  10. The whole-fleet repair names its price (cr, or biomass for the Chorus), shows whole, and keeps one width for a small bill, a big one or none.
##  11. The Jump button's words stay on one centred line in the button for every stop, and queued under the cover.
## Run: godot --headless --path godot --script res://ui/campaign/test/ui_polish_4299_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const View := preload("res://campaign/campaign_view.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Diagram := preload("res://ui/theme/shipyard_diagram.gd")
const FactionCatalog := preload("res://ui/campaign/faction_catalog.gd")
const HullAvailability := preload("res://rules/hull_availability.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const GRID := [[Vector2i(1920, 1080), 1.3], [Vector2i(2560, 1440), 1.0]]   # window, scale
const LONG := "Sunward Martyr of the Ninth Pyre"
const UNRELEASED := "test_unreleased"   # a test-only hull (_hold_back_a_hull)
const EMBER := Color("#ff8a3a")
const SOLD := ["buyHull", "restoreCore", "buyFitMod", "buyMod", "lateBuy"]   # everything the yard sells
const SCRATCH_PREFS := "user://campaign_map_4299_check.json"   # never the player's own map choices (a folded fleet, the detail)
const JUMP_WORDS := ["HOLD THE STATION", "GROWTH CRADLE", "COMMAND SIGNAL", "DECAPITATION", "REPAIR BAY"]   # issue 4317's named stops
const EDGE_POSES := [   # sector seed, column, zoom, pan: where the words at the fleet once ran off the window or over a mark (1080p at 1.3)
	[104, 4, 0.38, Vector3(35.70832, 0, 12.99677)], [19, 1, 0.681472, Vector3(-28.5, 0, -52)], [19, 1, 1.0, Vector3(35.35332, 0, 42.13245)],
	[19, 1, 1.0, Vector3(12.8, 0, 52.92114)], [19, 1, 0.38, Vector3(-59.04529, 0, 33.4118)]]   # and two more edge poses from review
const SIGHT_POSES := [   # window, scale, sector seed, column (-1: before the first jump), zoom, pan, whether the words at the fleet show
	[Vector2i(1920, 1080), 1.3, 19, -1, 0.38, Vector3(0, 0, 80), false],   # the whole fleet is over the top edge
	[Vector2i(2560, 1440), 1.0, 104, 4, 0.681472, Vector3(60.52274, 0, -75.79432), false],   # it is under the foot, with no brackets drawn
	[Vector2i(1920, 1080), 1.15, 27, 1, 0.38, Vector3(11.925255, 0, -2.11417), true]]   # the flagship reaches out past the briefing column
const CROWDED := [   # window, scale, sector seed, column: where a name once stood on a Hunter's diamond
	[Vector2i(1920, 1080), 1.3, 19, 1], [Vector2i(1920, 1080), 1.3, 27, 1],
	[Vector2i(1920, 1080), 1.0, 2, 2], [Vector2i(1920, 1080), 1.0, 4, 3], [Vector2i(1920, 1080), 1.0, 10, 2]]

var C: Campaign
var ui: CampaignUI
var story: Node
var checks := 0
var fails := 0


func _init() -> void:
	CampaignUI.prefs_path = SCRATCH_PREFS
	_drop_prefs()
	Guard.arm(self, "ui_polish_4299_check", 900.0)
	_run.call_deferred()


func _drop_prefs() -> void:
	if FileAccess.file_exists(SCRATCH_PREFS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH_PREFS))


# However the run ends, its map choices go with it.
func _finalize() -> void:
	_drop_prefs()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "":
		printerr("FAIL: " + err)
		quit(1)
		return
	_hold_back_a_hull()
	C.persist_on = false
	C.fixed_clock = true
	C.arcs_on = true
	await _open_ui(false)
	_check_colours()
	for setup: Array in GRID:
		var tag := "%dx%d at %.2f" % [setup[0].x, setup[0].y, setup[1]]
		await _resize(setup[0], setup[1])
		await _check_dialogs(tag)
		await _check_briefing(tag)
		await _check_yard(tag)
		await _check_lineage(tag)
		await _check_variants(tag)
	for setup: Array in [[SIZES[0], 1.0], [SIZES[0], 1.3], [SIZES[1], 1.15]]:
		await _resize(setup[0], setup[1])
		await _check_choices("%dx%d at %.2f" % [setup[0].x, setup[0].y, setup[1]])
	await _close_ui()
	await _open_ui(true)
	for setup: Array in GRID:
		var tag := "%dx%d at %.2f" % [setup[0].x, setup[0].y, setup[1]]
		await _resize(setup[0], setup[1])
		await _check_map(tag + ", map")
		await _check_edges(tag + ", map")
		await _check_jump_words(tag + ", jump")
	await _check_crowded()
	await _check_sight()
	await _close_ui()
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	print("%s: UI polish 4299: %d of %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails, checks])
	quit(1 if fails > 0 else 0)


# Every real hull is out, so the release gate is tested on a hull of our own: marked unreleased, in every faction's roster,
# loaded the way campaign.gd load_tables does it.
func _hold_back_a_hull() -> void:
	var held: Dictionary = C.HULLS["warden"].duplicate(true)
	held.merge({"n": "Held-back hull", "unreleased": true}, true)
	C.HULLS[UNRELEASED] = held
	for fac: String in C.RUN_FACTIONS:
		C.TB.FACTIONS[fac]["roster"].append(UNRELEASED)
	C.FACTIONS = HullAvailability.live_factions(C.TB.FACTIONS, C.HULLS)


func _open_ui(solid: bool) -> void:
	ui = CampaignUI.new()
	ui.use_3d_map = solid
	root.add_child(ui)
	story = Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui.bind(C)
	ui.teaching.disabled = true
	if not solid:
		ui.map3d.intel = MapIntel.new(C)
	await _frames()


func _close_ui() -> void:
	C.modal_d = null
	ui.queue_free()
	story.queue_free()
	await _frames()


func _resize(size: Vector2i, scale: float) -> void:
	root.size = size
	UiScale.set_player(scale)
	ui._rescale()
	await _frames()


func _new_run(run_seed := 4299) -> void:
	C.META = C.defaultMeta()
	C.META["admirals"]["vex"] = true
	C.META["opts"]["playtestAll"] = false
	C.seed_rng(run_seed)
	C.newRun("vex", "sunward")
	C.modal_d = null


# Everything a careless key could change: the run, the profile, the random stream and the ids.
func _state() -> String:
	return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID) + "|" + str(C.RUN) + "|" + str(C.META)


func _dialog() -> Control:
	for n in ui.modal_box.find_children("CampaignDialog*", "", true, false):
		if not n.is_queued_for_deletion() and n.is_visible_in_tree():
			return n
	return null


func _shown(top: Node, kind := "Label") -> Array:
	return top.find_children("*", kind, true, false).filter(func(n): return n.is_visible_in_tree() and not n.is_queued_for_deletion())


func _with_meta(node: Node, key: String) -> Array:
	return node.find_children("*", "", true, false).filter(func(n): return n.has_meta(key) and not n.is_queued_for_deletion())


func _named(top: Node, called: String) -> Control:
	return top.find_child(called, true, false) as Control


func _same(values: Array, slack := 1.0) -> bool:
	return values.all(func(v): return absf(float(v) - float(values[0])) <= slack)


# ---------------------------------------------------------------- colours

func _check_colours() -> void:
	check(GS.EMBER == EMBER and T3.colour(&"act") == EMBER, "one ember, #ff8a3a, in the shell and the kit (%s, %s)" % [GS.EMBER.to_html(), T3.colour(&"act").to_html()])
	for meaning: StringName in [&"act", &"danger", &"hunter", &"text", &"text_quiet", &"text_dim", &"progress", &"hull", &"shield"]:
		var ratio := T3.contrast(T3.colour(meaning), T3.GUNMETAL)
		check(ratio >= (5.0 if meaning in [&"danger", &"text_dim"] else 4.5), "%s reads on gunmetal (%.2f to 1)" % [meaning, ratio])
	for pair: Array in [["TEXT", GS.TEXT], ["TEXT2", GS.TEXT2], ["TEXT_DIM", GS.TEXT_DIM], ["BLOOD", GS.BLOOD], ["VERD", GS.VERD], ["BLUE", GS.BLUE]]:
		var ratio := T3.contrast(pair[1], T3.GUNMETAL)
		check(ratio >= 4.5, "the shell's %s reads on gunmetal (%.2f to 1)" % [pair[0], ratio])
	for fac: String in C.FACTIONS:
		var ratio := T3.contrast(T3.text_safe(ui._fac_bar_col(fac)), T3.GUNMETAL)
		check(ratio >= 5.0, "the name of %s reads on gunmetal (%.2f to 1)" % [fac, ratio])
	var scrim: Color = T3.scrim_box(1.0).bg_color
	var worst := Color.WHITE.lerp(Color(scrim, 1.0), scrim.a)
	for col: Color in [SYTheme.TEXT, SYTheme.TEXT2, SYTheme.EMBER]:
		check(T3.contrast(col, worst) >= 7.0, "%s reads on the scrim over a white scene (%.2f to 1)" % [col.to_html(false), T3.contrast(col, worst)])
	check(Diagram.BOW_SCREEN_RAD == 0.0, "bow points right on the firing-arc radar, as in the bay and on the cards")


# ---------------------------------------------------------------- 1: centred dialogs

func _check_dialogs(tag: String) -> void:
	_new_run()
	C.mapScreen()
	var opts := ["prow", "chaser", "relay"]
	C.W["modOffer"] = opts
	var refits := func(): C.show_modal("mod", {"opts": opts}, opts.map(func(m): return ["takeMod", m, 1]))
	var seen := {}
	for open: Array in [["briefing", C.introModal], ["refits", refits], ["event", _open_event], ["protocols", _open_protocols], ["ten ships", refits]]:
		if open[0] == "ten ships":
			while C.RUN["fleet"].size() < 10:
				C.RUN["fleet"].append(C.newShip("harrow"))
		C.modal_d = null
		open[1].call()
		await _frames(6)
		var at := "%s, %s" % [tag, open[0]]
		var box := _dialog()
		var frame := box.get_global_rect()
		var sc: ScrollContainer = ui._modal_scroll
		var words: Rect2 = (sc.get_child(0) as Control).get_global_rect()
		check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(frame), "%s: the dialog fits the window (%s)" % [at, frame])
		check(absf(frame.get_center().x - root.size.x * 0.5) <= 1.0, "%s: the frame stands in the middle (%s)" % [at, frame])
		check(absf((words.position.x - frame.position.x) - (frame.end.x - words.end.x)) <= 1.5,
			"%s: the margins beside the words match (%.1f and %.1f)" % [at, words.position.x - frame.position.x, frame.end.x - words.end.x])
		var bar := sc.get_v_scroll_bar()
		var scrolls := bar.max_value > bar.page + 1.0
		seen[scrolls] = true
		check(not scrolls or bar.get_global_rect().position.x >= words.end.x - 1.0, at + ": a scroll bar covers no words")
		var wide := words.size.x
		await _frames(8)
		check(is_equal_approx((sc.get_child(0) as Control).size.x, wide), at + ": the words keep one width from frame to frame")
	check(seen.has(false), tag + ": some dialog reads without scrolling")
	C.close_modal()


# ---------------------------------------------------------------- 2: the briefing's dossier

func _check_briefing(tag: String) -> void:
	_new_run()
	C.RUN["map"]["cond"] = "scarce"
	for kind: String in ["intro", "sector"]:
		var at := "%s, %s briefing" % [tag, kind]
		C.modal_d = null
		if kind == "intro":
			C.introModal()
		else:
			C.RUN["sector"] = 2
			C.mapScreen()
			C.show_modal("sector", {"fac": C.RUN["map"]["fac"], "cond": C.sectorCond(), "region": C.RUN["map"].get("region"), "adapt": null,
				"adaptFac": null, "adaptWho": "", "adaptLine": "", "adaptWhy": ""}, [["closeModal", "", 1]])
		await _frames(6)
		var toggle := _with_meta(_dialog(), "dossier_footer_btn")
		check(toggle.size() == 1, at + ": one Enemy Dossier toggle")
		if toggle.size() != 1:
			continue
		var frame := _dialog().get_global_rect()
		var spot: Vector2 = toggle[0].global_position
		_one_scarcity(at)
		for open: bool in [true, false]:
			toggle[0].pressed.emit()
			await _frames()
			var now := _dialog().get_global_rect()
			var state := "dossier %s" % ("open" if open else "shut again")
			check(toggle[0].get_draw_mode() != BaseButton.DRAW_PRESSED, "%s, %s: only Plot a Course wears ember" % [at, state])
			check(_with_meta(_dialog(), "enemy_dossier_drawer").all(func(d): return d.is_visible_in_tree() == open), "%s: %s" % [at, state])
			check(absf(now.position.y - frame.position.y) <= 1.0 and absf(now.end.y - frame.end.y) <= 1.0, "%s, %s: the frame keeps its place (%s, was %s)" % [at, state, now, frame])
			check(spot.distance_to(toggle[0].global_position) <= 1.0, "%s, %s: the toggle stays under the pointer (%s, was %s)" % [at, state, toggle[0].global_position, spot])
			_one_scarcity(at + ", " + state)
		check(_shown(_dialog(), "TextureRect").size() >= 1 and _named(_dialog(), "GateFlagship") != null, at + ": the gate flagship and the speaker are pictured")
	C.close_modal()


func _one_scarcity(at: String) -> void:
	var said := _shown(_dialog()).map(func(l): return l.text) + _shown(_dialog(), "RichTextLabel").map(func(l): return l.get_parsed_text())
	check(said.filter(func(t): return str(t).containsn("scarcity")).size() <= 1, "%s: scarcity is said once at most (%s)" % [at, str(said.filter(func(t): return str(t).containsn("scarcity")))])
	check(not said.any(func(t): return str(t).contains("::")), at + ": no doubled colon")


# ---------------------------------------------------------------- 4 and 5: the shipyard

func _yard(stop: Dictionary) -> Yard:
	C.shipyardScreen(stop)
	ui.render()
	await _frames(8)
	return _yard_now()


func _yard_now() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion():
			return child
	return null


func _check_yard(tag: String) -> void:
	_new_run()
	C.RUN["fleet"].resize(1)
	for tpl: String in ["harrow", "penitent", "harrow", "penitent"]:
		C.RUN["fleet"].append(C.newShip(tpl))
	for i in 5:
		C.RUN["fleet"][i]["name"] = [LONG, "Ash", "Noon Kept", LONG, "Vigil"][i]
	C.RUN["fleet"][1]["mods"] = ["prow"]
	C.RUN["credits"] = 340
	C.RUN["cores"] = ["harrow"]
	C.RUN["boons"] = [{"id": C.BOONS.keys()[0], "r": 0}, {"id": C.BOONS.keys()[5], "r": 1}]
	C.RUN["relics"] = C.RELICS.keys().slice(0, 2)
	var hulls := ["harrow", "penitent"]
	for cap: int in [24, 12]:
		C.RUN["cpCap"] = cap
		var at := "%s, yard at %d points" % [tag, cap]
		var yard: Yard = await _yard({"id": "SY-%d" % cap, "type": "shipyard", "stock": {"hulls": hulls, "cap": [], "mods": ["prow"], "sold": []}})
		check(yard != null, at + ": the yard opens")
		if yard == null:
			continue
		if cap == 24:
			if yard._fleet_scroll is Yard.FleetCardStrip:
				_check_strip(yard, at)
				_check_scrims(yard, at)
				if yard._fleet_scroll._dock_compact:
					yard._bay3d.pressed.emit()
					await _frames(4)
					check(not yard._fleet_scroll._dock_compact, at + ": 3D restores tall cards")
					_check_strip(yard, at + ", 3D")
					yard._bay3d.pressed.emit()
					await _frames(4)
			else:
				_check_column(yard, at)
			_check_build_strip(yard, at)
			await _check_catalog(yard, hulls, at)
			await _check_orders(yard, ["buyHull", "buyHull", "restoreCore", "buyFitMod", "buyMod"], at)
		_check_points(yard, at)
		await _check_sale_strip(yard, at)
	_new_chorus_run()
	var grown: Array = C.HULLS.keys().filter(func(h): return C.factionOfTpl(h) == "chorus" and C.jt(C.HULLS[h].get("cost"))).slice(0, 3)
	var cradle: Yard = await _yard({"id": "SY-CH", "type": "shipyard", "stock": {"hulls": grown, "cap": [], "mods": ["prow"], "sold": [], "late": C.lateStock({"col": 3})}})
	await _check_orders(cradle, ["buyHull", "buyHull", "buyHull", "buyFitMod", "buyMod", "lateBuy", "lateBuy", "lateBuy"], tag + ", growth cradle")
	await _check_sale_strip(cradle, tag + ", growth cradle")
	await _check_paid_hovers(tag)
	await _check_repair_price(tag)
	await _check_enter_target(tag)
	await _check_ask_twice(tag)
	await _check_no_money(tag)
	await _check_strip_shieldless(tag)


# Issue 4311: the whole-fleet repair button at no bill, a small one and one of four digits.
func _check_repair_price(tag: String) -> void:
	for bio: bool in [false, true]:
		if bio:
			_new_chorus_run()
		else:
			_new_run()
		var ship: Dictionary = C.RUN["fleet"][0]
		var full := float(C.derive(ship)["maxHp"])
		var widths := []
		for hurt: float in [0.0, 4.0, 3000.0]:
			ship["hp"] = full - hurt
			var yard: Yard = await _yard({"id": "SY-R%d" % int(hurt), "type": "shipyard", "stock": {"hulls": [], "cap": [], "mods": [], "sold": []}})
			await _frames(4)
			var b: Button = yard.repair_all
			var bill := str(C.numstr(C.preview_op("repairAll")[0]["cost"]))
			var said := "%s, \"%s\"" % [tag, b.text]
			var want := ("Regrow entire bio-fleet for %s biomass" if bio else "Repair entire fleet for %s cr") % bill
			if hurt == 0.0:
				want = "Bio-fleet fully regrown" if bio else "Fleet fully repaired"
			check(b.text == want, "%s: it reads \"%s\"" % [said, want])
			check(hurt < 3000.0 or bill.length() == 4, "%s: the big bill has four digits" % said)
			var widest := "Regrow entire bio-fleet for 4444 biomass" if bio else "Repair entire fleet for 4444 cr"   # 4 is the widest digit
			var face := b.get_theme_font("font")
			var words := [b.text, widest].map(func(t): return face.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x).max() as float
			var box := b.get_theme_stylebox("normal")
			var room := b.size.x - box.get_margin(SIDE_LEFT) - box.get_margin(SIDE_RIGHT)
			if yard._fleet_column:
				check(yard._fleet_column.is_ancestor_of(b) and b.get_global_rect().grow(1).encloses(_words_rect(b)),
					said + ": fleet repair fits the foot, including a wrapped bill")
			else:
				check(words <= room + 0.5, "%s: the words are whole inside the button (%.1f in %.1f)" % [said, words, room])
			check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(b.get_global_rect()), said + ": the button is in the window")
			widths.append(b.size.x)
		check(_same(widths, 0.5), "%s: the repair button keeps one width (%s)" % [tag, str(widths)])


# Biomass orders have the longest words ("Grow 265 biomass").
func _new_chorus_run() -> void:
	_new_run()
	C.newRun(C.ADMIRALS.keys().filter(func(a): return C.ADMIRALS[a].get("fac", "") == "chorus")[0], "chorus")
	C.modal_d = null
	C.RUN["fleet"][0]["name"] = LONG
	C.RUN["bio"] = 999
	C.RUN["credits"] = 999
	C.RUN["cpCap"] = 40


# A picked order wears no key: its words stay whole and centred, and nothing moves.
func _check_orders(yard: Yard, wanted: Array, at: String) -> void:
	var seen := []
	yard._set_tab("broker")
	await _check_list(yard, yard._broker_box, seen, at + ", broker")
	yard._set_tab("drydock")
	for hex: Button in yard._offers.hexes:
		hex.pressed.emit()
		await _check_list(yard, yard._offers.detail, seen, at + ", " + hex.name)
	check(seen == wanted, "%s: every order on sale was read (%s)" % [at, str(seen)])

func _check_list(yard: Yard, list: Control, seen: Array, at: String) -> void:
	await _frames(6)
	var orders := _orders(yard)
	for b: Button in orders:
		seen.append(b.get_meta("press_act", ""))
		var said := "%s, '%s'" % [at, b.text]
		root.gui_release_focus()
		await _frames(3)
		var spots := orders.map(func(o): return o.global_position.y - list.global_position.y)
		var sizes := orders.map(func(o): return o.size)
		var tips := orders.map(func(o): return o.tooltip_text)
		b.grab_focus()
		await _frames(3)
		_check_hovers(orders, tips, b, said)
		check(orders.map(func(o): return o.global_position.y - list.global_position.y) == spots and orders.map(func(o): return o.size) == sizes,
			said + ": picking it moves no order")
		_check_face(b, said)
	var bought := _shown(list, "Button").filter(func(b): return b.has_meta("press_act"))
	check(not bought.is_empty() and bought.all(func(b): return b.get_meta("press_act", "") in SOLD), at + ": every order on sale is checked")
	check(bought.all(func(b): return b.alignment == HORIZONTAL_ALIGNMENT_CENTER), at + ": every purchase is centred")



# The yard's orders in sight that Enter or Space can buy.
func _orders(yard: Yard) -> Array:
	return _shown(yard, "Button").filter(func(b): return b.get_meta("press_act", "") in SOLD and not b.disabled)


# Only the order the keyboard holds says Enter or Space on its hover, once, on the first line. Every other word stays.
func _check_hovers(orders: Array, before: Array, held: Button, said: String) -> void:
	for i in orders.size():
		var tip: String = orders[i].tooltip_text
		var wants := 1 if orders[i] == held else 0
		check(not str(before[i]).is_empty() and not str(before[i]).contains("Enter"), "%s: unpicked, \"%s\" names no key (%s)" % [said, orders[i].text, before[i]])
		check(tip.count(Yard.KEYS_SAID) == wants and tip.get_slice("\n", 0).count(Yard.KEYS_SAID) == wants, "%s: the hover of \"%s\" names the keys %d times (%s)" % [said, orders[i].text, wants, tip])
		check(tip.replace(Yard.KEYS_SAID, "") == before[i], "%s: the hover of \"%s\" keeps its words (%s)" % [said, orders[i].text, tip])


# A captured hull beside a stock one, a mind-stamp, a short purse and the paid work on a hurt ship.
# Issue 4383: Dry Dock ship orders (repair, upgradeMk) live on drydock and hide on broker; both tabs are verified here.
func _check_paid_hovers(tag: String) -> void:
	for purse: int in [999, 0]:
		_new_run()
		C.RUN["credits"] = purse
		C.RUN["cpCap"] = 40
		C.RUN["cores"] = ["harrow"]
		C.RUN["fleet"][0]["hp"] = float(C.derive(C.RUN["fleet"][0])["maxHp"]) - 4.0
		var yard: Yard = await _yard({"id": "SY-H%d" % purse, "type": "shipyard", "stock": {"hulls": ["harrow"], "cap": ["penitent"], "mods": [], "sold": []}})
		for tab_spec: Array in [
			["drydock", ["repair", "repairAll", "upgradeMk"]],
			["broker", ["buyHull", "buyHull", "repairAll", "restoreCore"]],
		]:
			var tab_id: String = tab_spec[0]
			var expected_acts: Array = tab_spec[1]
			if yard._fleet_column:
				expected_acts.append("repair")
				expected_acts.sort()
			yard._set_tab(tab_id)
			await _frames(6)
			var paid := _shown(yard, "Button").filter(func(b): return b.get_meta("press_act", "") in Yard.PAID_ORDERS)
			var acts := paid.map(func(b): return b.get_meta("press_act", ""))
			acts.sort()
			check(acts == expected_acts, "%s, purse %d, %s: expected paid orders in sight (%s)" % [tag, purse, tab_id, str(acts)])
			root.gui_release_focus()
			await _frames(3)
			var tips := paid.map(func(b): return b.tooltip_text)
			for b: Button in paid:
				var said := "%s, purse %d, %s, \"%s\"" % [tag, purse, tab_id, b.text.replace("\n", " ")]
				check(b.disabled == (purse == 0), said + ": it can be bought only with money")
				var other: Button = paid[(paid.find(b) + 1) % paid.size()]
				b.grab_focus()
				await _point(other.get_global_rect().get_center())   # the pointer on its neighbour changes nothing
				_check_hovers(paid, tips, null if b.disabled else b, said)
			if tab_id == "broker":
				var captured: Array = paid.filter(func(b): return b.tooltip_text.contains(Yard.CAPTURED_WORDS))
				check(captured.size() == 1 and captured[0].get_meta("press_arg", "") == "penitent", "%s, purse %d: the captured hull's hover keeps its line" % [tag, purse])
			root.gui_release_focus()
			await _frames(3)
			check(paid.map(func(b): return b.tooltip_text) == tips, "%s, purse %d, %s: with nothing picked no hover names a key" % [tag, purse, tab_id])
	await _point(Vector2(2, 2))


func _check_face(b: Button, said: String) -> void:
	check(_shown(b).is_empty(), "%s: no key is drawn on it (%s)" % [said, str(_shown(b).map(func(l): return l.text))])
	var face := b.get_global_rect().grow(-ui.px(3))
	var words := _words_rect(b)
	check(face.encloses(words), "%s: the words are whole inside the button (%s in %s)" % [said, words, face])
	check(absf(words.get_center().x - face.get_center().x) <= 3.0, "%s: the words are centred (%.1f and %.1f)" % [said, words.get_center().x, face.get_center().x])


func _point(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	root.push_input(e, true)
	await _frames(3)


# The bench follows the pointer, but Enter and Space buy what the keyboard holds. One order of each kind is held while the
# pointer visits every other order in the list, and then one of the two is pressed: over GRID's two scales each kind meets both.
func _check_enter_target(tag: String) -> void:
	var kinds := ["buyHull", "buyFitMod", "buyMod", "lateBuy"]
	for act: String in kinds:
		var key: Key = [KEY_ENTER, KEY_SPACE][(kinds.find(act) + int(UiScale.player > 1.2)) % 2]
		_new_run()
		C.RUN["credits"] = 999
		C.RUN["cpCap"] = 40
		var stock := {"hulls": ["harrow", "penitent"], "cap": [], "mods": ["prow", "cogitator"], "sold": []}
		if act == "lateBuy":
			stock["mods"] = []
			stock["late"] = C.lateStock({"col": 3})
		var yard: Yard = await _yard({"id": "SY-" + act, "type": "shipyard", "stock": stock})
		yard._set_tab("broker" if act == "buyHull" else "drydock")
		if act != "buyHull": yard._offers.hexes[0].pressed.emit()
		await _frames(6)
		var orders := _orders(yard)
		var held: Button = orders.filter(func(b): return b.get_meta("press_act", "") == act)[0]
		var others := orders.filter(func(b): return b != held)
		var said := "%s, \"%s\" held" % [tag, held.text]
		if act != "buyHull":
			for hex in yard._offers.hexes:
				if hex != yard._offers.picked: others.append(hex)
		check(others.size() == (1 if act == "buyHull" else 2), said + ": the neighbouring actions and offers are present")
		root.gui_release_focus()
		await _point(held.get_global_rect().get_center())
		var tips := orders.map(func(b): return b.tooltip_text)
		held.grab_focus()
		await _frames(3)
		var stops := others + [null, held, null]
		if act == "buyHull":
			stops.append(others[0])   # a hull is bought with the pointer on its neighbour, the rest with it off every order
		for at: Button in stops:
			var where := "%s, the pointer %s" % [said, "off every order" if at == null else "on \"%s\"" % at.text]
			if at != null and yard.market_scroll.is_ancestor_of(at):
				yard.market_scroll.ensure_control_visible(at)
				await _frames(2)
			await _point(at.get_global_rect().get_center() if at != null else Vector2(2, 2))
			check(at == null or at.is_hovered(), where + ": it is there")
			var lit: Button = at if at != null and at.has_meta("yard_preview_args") else null
			if act == "buyHull" and at == null: lit = held
			if act in ["buyFitMod", "buyMod"] and lit == null: lit = yard._offers.picked
			check(yard._inspected == lit, where + ": the bench reads the offer pointed at")
			check(held.has_focus(), "%s: the held order keeps the keyboard" % where)
			_check_hovers(orders, tips, held, where)
			_check_face(held, where)
		var what := str(held.get_meta("press_arg", ""))
		var price := int(held.text) if act == "buyHull" else int(yard._offers.picked.get_parent().find_child("PillFigure", true, false).text)
		var ships: int = C.RUN["fleet"].size()
		said += ", " + OS.get_keycode_string(key)
		await _tap(key)
		match act:
			"buyHull":
				check(C.RUN["fleet"].size() == ships + 1 and C.RUN["fleet"][-1]["tpl"] == what and what == "harrow", "%s: it buys that hull (%s)" % [said, C.RUN["fleet"][-1]["tpl"]])
			"buyFitMod":
				check(C._ship(what.get_slice(":", 1))["mods"] == ["prow"], "%s: it fits that refit (%s)" % [said, str(C._ship(what.get_slice(":", 1))["mods"])])
			"buyMod":
				check(C.RUN["inventory"] == ["prow"] and C.RUN["fleet"].all(func(s): return not s["mods"].has("prow")), "%s: it puts that refit in the hold (%s)" % [said, str(C.RUN["inventory"])])
			"lateBuy":
				check(what.begins_with("relic:") and C.RUN["relics"].has(what.trim_prefix("relic:")), "%s: it buys that relic (%s)" % [said, str(C.RUN["relics"])])
		check(price > 0 and int(C.RUN["credits"]) == 999 - price, "%s: for the price on the button (%d, %s left)" % [said, price, C.RUN["credits"]])
		C.modal_d = null
	await _point(Vector2(2, 2))


# A late command point that this fleet cannot use asks twice. The order keeps the keyboard for both presses, and only
# the second one pays.
func _check_ask_twice(tag: String) -> void:
	_new_run()
	C.RUN["credits"] = 999
	C.RUN["cpCap"] = 40
	var yard: Yard = await _yard({"id": "SY-TWICE", "type": "shipyard", "stock": {"hulls": [], "cap": [], "mods": [], "sold": [], "late": {"relics": [], "bought": [], "cp": false}}})
	yard._set_tab("drydock")
	yard._offers.hexes[0].pressed.emit()
	await _frames(6)
	_orders(yard)[0].grab_focus()
	await _frames(3)
	for asks: String in ["Buy for", "Buy Anyway for"]:
		yard = _yard_now()
		var orders := _orders(yard)
		var said := "%s, late command point, \"%s\"" % [tag, orders[0].text]
		check(orders.size() == 1 and orders[0].text.to_lower().begins_with(asks.to_lower()), said + ": the one order on sale")
		check(int(C.RUN["credits"]) == 999 and int(C.RUN["cpCap"]) == 40, said + ": nothing is paid yet")
		check(orders[0].has_focus(), said + ": it has the keyboard")
		_check_face(orders[0], said)
		var price := int(orders[0].text)
		await _tap(KEY_SPACE)
		await _frames(8)
		if asks != "Buy for":
			check(price > 0 and int(C.RUN["credits"]) == 999 - price and int(C.RUN["cpCap"]) == 41, "%s: the second Space buys it for that price (%s left, %s points)" % [said, C.RUN["credits"], C.RUN["cpCap"]])
	C.modal_d = null


# With nothing to spend, no order can be bought, by Enter or by Space.
func _check_no_money(tag: String) -> void:
	_new_run()
	C.RUN["credits"] = 0
	C.RUN["cpCap"] = 40
	C.RUN["cores"] = ["harrow"]
	var yard: Yard = await _yard({"id": "SY-NONE", "type": "shipyard", "stock": {"hulls": ["harrow"], "cap": [], "mods": ["prow"], "sold": [], "late": C.lateStock({"col": 3})}})
	var read := []
	yard._set_tab("broker")
	await _check_disabled(yard, read, tag)
	yard._set_tab("drydock")
	for hex in yard._offers.hexes:
		hex.pressed.emit()
		await _check_disabled(yard, read, tag)
	check(read == SOLD, "%s, no money: every kind of order was read (%s)" % [tag, str(read)])


func _check_disabled(yard: Yard, read: Array, tag: String) -> void:
	await _frames(6)
	for b: Button in _shown(yard, "Button").filter(func(b): return b.get_meta("press_act", "") in SOLD):
		var act: String = b.get_meta("press_act", "")
		if not act in read:
			read.append(act)
		b.grab_focus()
		await _frames(3)
		check(b.disabled and _shown(b).is_empty(), "%s, no money, '%s': it is off and wears no key" % [tag, b.text])


# Where a button draws its words: set in what its own margins leave.
func _words_rect(b: Button) -> Rect2:
	var box := b.get_theme_stylebox("normal")
	var room := Rect2(b.global_position + Vector2(box.get_margin(SIDE_LEFT), box.get_margin(SIDE_TOP)),
		b.size - Vector2(box.get_margin(SIDE_LEFT) + box.get_margin(SIDE_RIGHT), box.get_margin(SIDE_TOP) + box.get_margin(SIDE_BOTTOM)))
	var said := b.get_theme_font("font").get_multiline_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, room.size.x, b.get_theme_font_size("font_size"))
	var spare := (room.size - said) * 0.5
	return Rect2(room.position + Vector2(spare.x if b.alignment == HORIZONTAL_ALIGNMENT_CENTER else 0.0, spare.y), said)


func _check_column(yard: Yard, at: String) -> void:
	var column := yard._fleet_scroll
	check(column is Yard.YardFleetColumn and column.get_global_rect().end.x <= yard._stage.global_position.x, at + ": left fleet column")
	var last_y := column.global_position.y
	for ship: Dictionary in C.RUN.fleet:
		var card: Button = column.card_for(ship.uid)
		var title := card.get_node("ShipName") as Label
		var slots := card.get_node("RefitSlots") as Control
		check(card.global_position.y >= last_y and column.get_global_rect().encloses(card.get_global_rect()), at + ": five whole cards in order")
		check(title.text == ship.name.to_upper() and title.get_visible_line_count() == title.get_line_count()
			and title.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING, at + ": the name shows whole")
		check(slots.get_meta("slots_used", -1) == ship.mods.size() and slots.get_meta("slots_total", -1) == C.HULLS[ship.tpl].slots,
			at + ": hexes show fitted and open slots")
		last_y = card.get_global_rect().end.y
	check(yard._pager_plate == null and yard._summary_plate == null, at + ": no idle strip chrome")


func _check_strip(yard: Yard, at: String) -> void:
	var strip = yard._fleet_scroll
	var cards: Array = C.RUN["fleet"].map(func(s): return strip.card_for(str(s["uid"])))
	check(cards.size() == 5 and cards.all(func(c): return c != null), at + ": a card for each of the five ships")
	var names: Array = cards.map(func(c): return _named(c, "ShipName"))
	check(names[0].text == LONG.to_upper(), at + ": the long name is written in full")
	for l: Label in names:
		check(l.get_visible_line_count() == l.get_line_count() and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING, "%s: \"%s\" shows whole" % [at, l.text])
	var face: Font = names[1].get_theme_font("font")
	var lines := 1 if strip._dock_compact else 2
	check(names.all(func(l): return l.size.y >= face.get_height(names[1].get_theme_font_size("font_size")) * lines - 1.0), "%s: every header has room for %d lines" % [at, lines])
	for part: String in ["ShipName", "ShipClass", "SlotRow"]:
		var tops: Array = cards.map(func(c): return _named(c, part).global_position.y)
		check(_same(tops), "%s: %s starts on one line across the cards (%s)" % [at, part, str(tops)])
	check(_same(names.map(func(l): return l.size.y)), at + ": one header height across the cards")
	var figures: Array = cards.map(func(c): return _named(c, "SlotFigure").text)
	for i in 5:
		var ship: Dictionary = C.RUN["fleet"][i]
		check(figures[i] == "%d/%d" % [ship["mods"].size(), int(C.HULLS[ship["tpl"]]["slots"])], "%s: %s shows its refit slots (%s)" % [at, ship["name"], figures[i]])
	var view: Rect2 = strip.get_global_rect().grow(1.0)
	var whole := cards.filter(func(c): return view.encloses(c.get_global_rect())).size()
	check(strip.pager.is_visible_in_tree() == (whole < 5), "%s: the pager shows exactly while a ship is off the edge (%d whole)" % [at, whole])
	if whole < 5:
		check(_named(strip.pager, "FleetCount").text == "%d of 5" % whole, "%s: it counts them (%s, %d whole)" % [at, _named(strip.pager, "FleetCount").text, whole])
		var steps: Array = strip.pager.find_children("*", "Button", true, false)
		check(steps.size() == 2 and not (steps[0].disabled and steps[1].disabled), at + ": a chevron steps to the rest")
		check(cards.any(func(c): return not view.encloses(c.get_global_rect()) and view.intersects(c.get_global_rect())), at + ": the next card shows its edge")


# Words over the live gantry stand on the kit's scrim.
func _check_scrims(yard: Yard, at: String) -> void:
	for called: String in ["BayStatus", "FleetPagerPlate", "FleetSummaryPlate"]:
		var c := _named(yard, called)
		check(c != null, "%s: %s is there" % [at, called])
		if c == null:
			continue
		var on: Node = c
		var dark := false
		while on != null and on != yard:
			for box: String in ["panel", "normal"]:
				if on is Control and on.has_theme_stylebox_override(box) and on.get_theme_stylebox(box) is StyleBoxFlat:
					dark = dark or (on.get_theme_stylebox(box) as StyleBoxFlat).bg_color.is_equal_approx(T3.SCRIM)
			on = on.get_parent()
		check(dark, "%s: %s stands on the scrim" % [at, called])
	check(not _named(yard, "FleetSummaryPlate").is_visible_in_tree(), at + ": no second read-out of the ship on the bench")


func _check_build_strip(page: Node, at: String) -> void:
	var strip := _named(page, "BuildStrip")
	check(strip != null and strip.is_visible_in_tree(), at + ": the build strip is in sight")
	if strip == null:
		return
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(strip.get_global_rect()), "%s: it is inside the window (%s)" % [at, strip.get_global_rect()])
	var badges := strip.find_children("BuildBadge*", "", true, false) + strip.find_children("BuildMore*", "", true, false)
	for group: Array in [["BuildProtocols", C.RUN["boons"].size()], ["BuildSalvage", C.RUN["relics"].size()]]:
		var part := _named(strip, group[0])
		var items: Array = part.get_children().filter(func(c): return c.tooltip_text != "") if part != null else []
		check(items.size() == group[1], "%s: %s has a badge for each piece (%d of %d)" % [at, group[0], items.size(), group[1]])
		for item: Control in items:
			check(item.tooltip_text.contains("\n") and item.mouse_filter != Control.MOUSE_FILTER_IGNORE, "%s: a badge names itself and says what it does on hover" % at)
			check(item.get_global_rect().size.x >= ui.px(30), at + ": a badge is big enough to point at")


func _check_points(yard: Yard, at: String) -> void:
	var cap := int(C.commandCap())
	var view: Control = yard._cp_view
	var gauge := _named(view, "T3LevelGauge")
	var used := float(view.get_meta("used", -1.0))
	var most := float(view.get_meta("cap", -1.0))
	check(most == float(cap) and used == float(C.fleetCP()), "%s: the bar measures the fleet's own points (%s of %s)" % [at, used, most])
	check(gauge.get_child_count() == (1 if cap > 12 else cap), "%s: %d cells" % [at, gauge.get_child_count()])
	check(is_equal_approx(float(view.get_meta("per", 0.0)) * gauge.get_child_count(), float(cap)), at + ": the cells add up to the cap")
	var group := _named(yard, "Strip_CP")
	var words := " ".join(_shown(group).map(func(l): return l.text))
	check(words.contains(C.numstr(used)) and words.contains(C.numstr(cap)), "%s: the figures stand beside the bar (%s)" % [at, words])
	check(cap <= 12 or gauge.size.x >= yard.px(100), "%s: the one bar is long enough to read (%.0f px)" % [at, gauge.size.x])
	var spots: Array = [gauge.get_global_rect()] + (_shown(group) + _shown(_named(yard, "Strip_REFITS"))).filter(func(l): return l.text != "").map(func(l): return l.get_global_rect())
	for i in spots.size():
		for j in range(i + 1, spots.size()):
			check(not spots[i].grow(-1.0).intersects(spots[j]), "%s: the bar, its figures and the refit slots stand apart (%s, %s)" % [at, spots[i], spots[j]])


func _check_sale_strip(yard: Yard, at: String) -> void:
	var sell_btns: Array = _shown(yard, "Button").filter(func(b): return b.get_meta("press_act", "") == "sellShip")
	check(not sell_btns.is_empty(), "%s: sellShip button is in sight" % at)
	if sell_btns.is_empty(): return
	var sell: Button = sell_btns[0] as Button; var before: String = _state()
	var row: Control = _named(yard, "StripRow"); var row_h: float = row.size.y; var sell_r: Rect2 = sell.get_global_rect()
	var cap: float = C.commandCap(); var want_after: float = maxf(0.0, C.fleetCP() - float(C.HULLS[yard.selected["tpl"]]["cp"]))
	var succ: Dictionary = yard._sale_successor(yard.selected)
	sell.focus_entered.emit(); await _frames(2)
	var sa: Label = _named(yard, "SaleCpAfter") as Label; var sc: Label = _named(yard, "SaleCpCap") as Label
	var sf: Control = _named(yard, "SaleFlagship")
	var cp_txt: String = " ".join(_shown(_named(yard, "Strip_CP")).map(func(l): return l.text))
	check(is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), want_after) and sa.is_visible_in_tree() and sa.text == C.numstr(want_after) and sa.get_theme_color("font_color").is_equal_approx(GS.VERD) and sc.text == "/%s" % C.numstr(cap), "%s: sale preview shows green %s/%s" % [at, C.numstr(want_after), C.numstr(cap)])
	check(not cp_txt.contains("->") and not cp_txt.contains("free") and not cp_txt.contains("-"), "%s: sale readout has no arrow or extra tags (%s)" % [at, cp_txt])
	check(absf(row.size.y - row_h) <= 1.0 and sell.get_global_rect().position.distance_to(sell_r.position) <= 1.0 and sell.get_global_rect().size.distance_to(sell_r.size) <= 1.0, "%s: sale preview moves neither StripRow nor hold button" % at)
	check(succ.is_empty() or (sell.tooltip_text.contains(str(succ["name"])) and (not sf.is_visible_in_tree() or (_named(sf, "SaleFlagName") as Label).text == str(succ["name"]))), "%s: sale preview names exact next flagship" % at)
	sell.focus_exited.emit(); await _frames(2)
	check(not yard._cp_view.has_meta("after") and not sa.is_visible_in_tree() and not sf.is_visible_in_tree() and _state() == before, "%s: sale preview clears cleanly without mutating state" % at)


func _check_strip_shieldless(tag: String) -> void:
	for spec: Array in [["chorus", "matriarch", "b_brood", 78.0, false], ["eclipse", "sekhmar", "d_harvester", 54.0, false], ["sunward", "vex", "penitent", 54.0, true]]:
		var fac: String = spec[0]; var adm: String = spec[1]; var tpl: String = spec[2]; var want_w: float = spec[3]; var want_sh: bool = spec[4]
		_new_run(); C.META["admirals"][adm] = true; C.newRun(adm, fac); C.modal_d = null
		var ship: Dictionary = C.newShip(tpl); var uid := str(ship["uid"]); C.RUN["fleet"] = [ship]; C.RUN["flagUid"] = uid
		var strip := Yard.FleetCardStrip.new()
		root.add_child(strip); strip.setup(C, ui.k); strip.size = Vector2(ui.px(900), ui.px(240)); strip.show_fleet(C.RUN["fleet"], uid, uid); await _frames(3)
		var card: Button = strip.card_for(uid); var at := "%s, strip %s" % [tag, fac]
		var shield_bar: Control = card.find_child("ShieldBar", true, false) as Control
		var hull_bar: Control = card.find_child("HullBar", true, false) as Control; var slots_row: Control = card.find_child("SlotRow", true, false) as Control
		var track_x: float = (hull_bar.get_child(1) as Control).global_position.x; var pips_x: float = (slots_row.get_child(1) as Control).global_position.x
		check(shield_bar != null and shield_bar.visible == want_sh, at + ": ShieldBar visibility matches shMax")
		check(is_equal_approx((hull_bar.get_child(0) as Label).custom_minimum_size.x, float(Yard.Kit.px(want_w, ui.k)))
			and absf(track_x - pips_x) <= 1.0 and card.get_global_rect().grow(1.0).encloses(slots_row.get_global_rect()),
			"%s: HullBar track (%.1f) aligns with SlotRow pips (%.1f) inside card" % [at, track_x, pips_x])
		strip.set_dock_compact(true); await _frames(2)
		check(shield_bar != null and shield_bar.visible == want_sh and is_equal_approx((slots_row.get_child(0) as Control).custom_minimum_size.x, float(Yard.Kit.px(50.0, ui.k)))
			and card.get_global_rect().grow(1.0).encloses(slots_row.get_global_rect()), at + ": compact keeps ShieldBar state and compact SlotRow")
		strip.set_dock_compact(false); await _frames(2)
		var lines: Array = strip._facts[uid]
		check(absf((hull_bar.get_child(1) as Control).global_position.x - (slots_row.get_child(1) as Control).global_position.x) <= 1.0
			and str(lines[0]).contains("Shield ") == want_sh and str(lines[1]).contains("Shield ") == want_sh and not str(lines[0]).contains("Shield 0") and not str(lines[1]).contains("Shield 0"),
			at + ": restored vertical aligns and summary matches shield presence")
		strip.queue_free(); await _frames(2)


func _check_catalog(yard: Yard, hulls: Array, at: String) -> void:
	var node := {"id": "SY-ROLL", "type": "shipyard", "col": 1}
	C.seed_rng(77)
	var alone := str(C.shipyardStock(node.duplicate(true))) + str(C.rng.rng_s)
	C.seed_rng(77)
	var before := _state()
	yard._set_tab("broker")
	await _frames(6)
	var toggle := _named(yard, "CatalogToggle") as Button
	var rows := _named(yard, "CatalogRows")
	check(toggle != null and rows != null and not rows.is_visible_in_tree(), at + ": the Faction Catalog starts folded")
	if toggle == null or rows == null:
		return
	check(toggle.tooltip_text.contains("elsewhere") and toggle.tooltip_text.contains("unlock"), at + ": the catalog explains both routes to missing hulls")
	var listed := _with_meta(rows, "catalog")
	var said := " ".join([toggle.text] + _shown(toggle).map(func(l): return l.text))
	check(said.contains("Faction Catalog (%d)" % listed.size()) and listed.size() > 0, "%s: its one line counts the %d hulls (%s)" % [at, listed.size(), said])
	toggle.pressed.emit()
	await _frames(6)
	check(rows.is_visible_in_tree() and listed.all(func(r): return r.is_visible_in_tree()), at + ": one press opens every row")
	check(rows.find_children("*", "BaseButton", true, false).is_empty() and listed.all(func(r): return r.focus_mode == Control.FOCUS_NONE), at + ": the rows only read")
	var ids: Array = listed.map(func(r): return r.get_meta("catalog", {})["id"])
	check(C.HULLS.has(UNRELEASED) and not HullAvailability.is_released(C.HULLS[UNRELEASED]) and C.TB.FACTIONS[C.RUN["fac"]]["roster"].has(UNRELEASED),
		at + ": the fixture holds a hull back from this faction")
	check(not UNRELEASED in ids and not FactionCatalog.entries(C, []).any(func(e): return e["id"] == UNRELEASED), at + ": the unreleased hull is nowhere")
	check(ids.all(func(id): return not id in hulls), at + ": a hull on the shelf is not listed twice")
	toggle.pressed.emit()
	await _frames(6)
	check(not rows.is_visible_in_tree(), at + ": a second press folds it")
	check(_state() == before, at + ": the catalog changes no run, save or random draw")
	check(str(C.shipyardStock(node.duplicate(true))) + str(C.rng.rng_s) == alone, at + ": a yard rolls the same stock after the catalog was read")


# ---------------------------------------------------------------- 6: Lineage and Progression

func _check_lineage(tag: String) -> void:
	var at := tag + ", Lineage"
	_new_run()
	C.RUN = null
	C.SAVED_RUN = null
	C.META["mastery"]["vex"] = int(C.LINEAGE_XP[6])
	ui._page_kept = ""   # the page keeps a pick over a resize; each size here starts afresh
	C.act("lineage", "vex")
	await _frames(6)
	var console := _named(ui.page_box, "PageConsole")
	var head := _named(ui.page_box, "LineageHead")
	check(console != null and head != null and _named(ui.page_box, "T3Backdrop") != null, at + ": a console on a quiet backdrop, with a head")
	if console == null or head == null:
		return
	var sc: ScrollContainer = ui._page_scroll
	check(not sc.is_ancestor_of(head) and console.is_ancestor_of(sc) and console.is_ancestor_of(head), at + ": the head stands over the scroll, in the same frame")
	check(head.get_global_rect().end.y <= sc.get_global_rect().position.y, at + ": nothing scrolls behind the head")
	for part: String in ["LineageAdmiral", "LineageLevel", "LineageReady", "LineageXP"]:
		check(_named(head, part) != null and _named(head, part).is_visible_in_tree(), "%s: the head has %s" % [at, part])
	check(_named(head, "LineageReady").text == "2 Picks Ready", "%s: it counts the picks (%s)" % [at, _named(head, "LineageReady").text])
	var progress := _shown(head).filter(func(l): return l.text.contains("/"))
	var parts: PackedStringArray = progress[0].text.get_slice(":", 0).split("/") if progress.size() == 1 else PackedStringArray(["0", "1"])
	check(is_equal_approx(float(_named(head, "LineageXP").get_meta("t3_fill", -1.0)), float(parts[0]) / float(parts[1])), "%s: the XP bar is as full as its words say (%s)" % [at, str(parts)])
	var spot := head.get_global_rect()
	sc.scroll_vertical = 100000
	await _frames()
	check(sc.scroll_vertical > 0 and head.get_global_rect() == spot, at + ": it keeps its place at the foot of the page")
	var bar := sc.get_v_scroll_bar().get_global_rect()
	var words := (sc.get_child(0) as Control).get_global_rect()
	check(bar.position.x >= words.end.x - 1.0 and bar.end.x - words.end.x <= ui.px(24), "%s: the scroll bar stands right beside the words (%.0f px off)" % [at, bar.position.x - words.end.x])
	var evolution := _named(sc, "LineageEvolution") as Label
	check(evolution != null and evolution.text == "LEVEL 8: COMMAND EVOLUTION", at + ": the last tier has a heading in capitals")
	var boxed: Node = evolution.get_parent()
	while boxed != null and boxed != sc and not boxed is PanelContainer:
		boxed = boxed.get_parent()
	check(boxed == sc, at + ": and no box round it")
	var lit := _shown(ui.page_box, "Button").filter(func(b): return b.get_meta("commit", false))
	check(lit.size() == 1, "%s: one Record button (%d)" % [at, lit.size()])
	var pick = ui._page_pick
	check(pick != null and pick.at == -1 and pick.options.size() >= 2, at + ": the open skills are cards, none picked")
	var before := _state()
	await _tap(KEY_2)
	check(pick.at == 1 and C.modal_d == null and _state() == before, at + ": a digit only selects a skill")
	await _tap(KEY_1)
	check(pick.at == 0 and C.modal_d == null and _state() == before, at + ": another digit moves the pick")
	var others := _shown(ui.page_box, "Button").filter(func(b): return not b.disabled and b != pick.commit and b.focus_mode == Control.FOCUS_ALL)
	check(not others.is_empty(), at + ": the page has other buttons")
	others[0].grab_focus()
	await _tap(KEY_2)
	check(pick.at == 1 and pick.options[1].has_focus(), "%s: a digit pressed from \"%s\" brings the keyboard to its skill" % [at, others[0].text])
	await _tap(KEY_ENTER)
	check(C.modal_d != null and C.modal_d["kind"] == "lineagePick" and _state() == before, at + ": then Enter asks about that skill, once, before it is written")
	C.modal_d = null


func _check_variants(tag: String) -> void:
	var lit: Texture2D = UiF2.make_stylebox("tab_active_normal.png", ui.k, 14.0, 12.0).texture
	for playtest: bool in [false, true]:
		var at := "%s, variants%s" % [tag, " in playtest mode" if playtest else ""]
		_new_run()
		C.RUN = null
		C.META["opts"]["playtestAll"] = playtest
		C.META["renown"] = 9999
		C.act("progTab", "variants")
		await _frames(6)
		var asks := _shown(ui.page_box, "Button").filter(func(b): return b.get_meta("press_act", "") == "buyVariant")
		var owned := _shown(ui.page_box).filter(func(l): return l.text == "In your shipyards")
		check(asks.is_empty() == playtest, "%s: %d ask for renown" % [at, asks.size()])
		var ringed := _shown(ui.page_box, "PanelContainer").filter(func(p): return p.get_theme_stylebox("panel") is StyleBoxTexture and p.get_theme_stylebox("panel").texture == lit)
		check(ringed.is_empty(), "%s: no card wears the picked ring (%d)" % [at, ringed.size()])
		check(owned.size() == (C.HULL_VARIANTS.size() if playtest else 0), "%s: %d of %d read as owned" % [at, owned.size(), C.HULL_VARIANTS.size()])


# ---------------------------------------------------------------- 7: select, then Enter

func _tap(code: Key) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e, true)
		await process_frame
	await _frames(5)


func _open_event() -> void:
	for ev: Dictionary in C.EVENTS:
		if ev["o"].size() >= 2 and ev["o"].slice(0, 2).all(func(o): return C.eventOptOk(o) and o.get("r") is Dictionary and not C.jt(o["r"].get("fight"))):
			C.show_event(ev)
			return


func _open_protocols() -> void:
	C.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": "star", "min": 1}}
	C.resumeReward()


func _open_refits() -> void:
	C.W["modOffer"] = ["prow", "cogitator"]
	C.show_modal("mod", {"opts": ["prow", "cogitator"]}, [["takeMod", "prow", 1], ["takeMod", "cogitator", 1]])


func _open_perks() -> void:
	var cap: Dictionary = C.RUN["fleet"][0]["cap"]
	cap["pending"] = 1
	cap["offer"] = C.PERKS.keys().filter(func(p): return not p in cap.get("perks", [])).slice(0, 3)
	var uid := str(C.RUN["fleet"][0]["uid"])
	C.show_modal("promotions", {"ships": [C.RUN["fleet"][0]]}, cap["offer"].map(func(p): return ["takePerk", uid + ":" + p, 1]))


func _open_salvage() -> void:
	var node: Dictionary = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]
	C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": 2, "rounds": 4, "lost": [], "xp": [],
		"wrecks": [{"name": "Cinder Tooth", "tpl": "c_reaver", "fac": "hullbreakers", "cp": 2, "cause": "blast", "wk": ["battery"]},
			{"name": "Rust Prayer", "tpl": "c_raider", "fac": "hullbreakers", "cp": 1, "cause": "blast", "wk": ["battery"]}]})


# Which option is lit: a card in a pick, a refit card, or a wreck.
func _lit() -> int:
	if is_instance_valid(ui._pick):
		return ui._pick.at
	var refits = _dialog().find_child("RefitPick", true, false)
	if refits != null:
		return refits.opts.find(refits.module)
	return _dialog().find_child("WreckLedger", true, false).selected


func _fresh(open: Callable) -> Dictionary:
	_new_run(5)
	C.RUN["credits"] = 999
	C.mapScreen()
	await _frames()
	open.call()
	await _frames(6)
	return C.modal_d


func _check_choices(tag: String) -> void:
	var key: Key = KEY_SPACE if UiScale.player > 1.2 else KEY_ENTER   # issue 4320: the two do the same
	var said_key := OS.get_keycode_string(key)
	for choice: Array in [["event", _open_event], ["protocols", _open_protocols], ["refits", _open_refits], ["promotions", _open_perks], ["salvage", _open_salvage]]:
		var at := "%s, %s" % [tag, choice[0]]
		var opened: Dictionary = await _fresh(choice[1])
		check(opened != null and _dialog() != null, at + ": the dialog opens")
		if opened == null or _dialog() == null:
			continue
		var before := _state()
		for step: Array in [[KEY_2, 1], [KEY_1, 0], [KEY_2, 1]]:
			await _tap(step[0])
			check(is_same(C.modal_d, opened) and _state() == before, "%s: digit %d takes nothing" % [at, step[1] + 1])
			check(_lit() == step[1], "%s: digit %d lights its option (%d)" % [at, step[1] + 1, _lit()])
		await _tap(key)
		check(not is_same(C.modal_d, opened) and _state() != before, "%s: %s takes the one that is lit" % [at, said_key])
		if choice[0] == "salvage":   # its first wreck is lit from the start, so there Enter is already the second step
			continue
		# A held-over Enter from the last dialog: one whole tap lights the first option and takes nothing.
		opened = await _fresh(choice[1])
		before = _state()
		check(_lit() == -1, at + ": it opens with nothing picked")
		await _tap(key)
		check(is_same(C.modal_d, opened) and _state() == before and _lit() == 0, "%s: a first %s only lights the first option (%d)" % [at, said_key, _lit() if is_same(C.modal_d, opened) else -9])
		await _tap(key)
		check(not is_same(C.modal_d, opened) and _state() != before, "%s: the next %s takes it" % [at, said_key])
	# Enter on another button belongs to that button.
	await _fresh(_open_protocols)
	await _tap(KEY_1)
	var had: int = C.RUN["boons"].size()
	var offer := str(C.modal_d["data"].get("offer"))
	var reroll := _shown(ui.modal_box, "Button").filter(func(b): return b.get_meta("press_act", "") == "boonReroll" and not b.disabled)
	check(reroll.size() == 1, tag + ": the protocols can be rerolled")
	if reroll.size() == 1:
		reroll[0].grab_focus()
		await _tap(key)
		check(C.modal_d != null and C.modal_d["kind"] == "boon" and C.RUN["boons"].size() == had, "%s: %s on Reroll takes no protocol" % [tag, said_key])
		check(C.modal_d != null and str(C.modal_d["data"].get("offer")) != offer and _lit() == -1, tag + ": it rerolls, and the new offer opens with nothing picked")
	await _check_from_other_buttons(tag)
	C.modal_d = null


# A digit pressed while another button has the keyboard: the next Enter takes the option it lit, and nothing else.
func _check_from_other_buttons(tag: String) -> void:
	for confirm: Key in [KEY_ENTER, KEY_SPACE]:
		var at := "%s, Reroll then 2 then %s" % [tag, OS.get_keycode_string(confirm)]
		await _fresh(_open_protocols)
		var had: int = C.RUN["boons"].size()
		var second := str(C.modal_d["data"]["offer"][1]["id"])
		var card: Control = ui._pick.options[1]
		for i in 12:
			var on := root.gui_get_focus_owner()
			if on != null and on.get_meta("press_act", "") == "boonReroll":
				break
			await _tap(KEY_TAB)
		var from := root.gui_get_focus_owner()
		check(from != null and from.get_meta("press_act", "") == "boonReroll", at + ": Tab reaches Reroll")
		await _tap(KEY_2)
		check(_lit() == 1 and card.has_focus(), at + ": the digit lights its protocol and brings the keyboard to it")
		check(C.RUN["credits"] == 999 and C.RUN["boons"].size() == had, at + ": it takes nothing yet")
		var cues := []
		card.pressed.connect(func(): cues.append(card.get_meta("kit_sound", "")))
		await _tap(confirm)
		check(C.RUN["boons"].size() == had + 1 and str(C.RUN["boons"][-1]["id"]) == second, "%s: that protocol is granted (%s, wanted %s)" % [at, str(C.RUN["boons"].slice(had)), second])
		check(C.RUN["credits"] == 999, "%s: no credits go on a reroll (%s left)" % [at, C.RUN["credits"]])
		check(cues == ["primary"], "%s: it is taken once, with the confirm latch (%s)" % [at, str(cues)])
	for from: String in ["KeepRefit", "FitRefit"]:
		var at := "%s, %s then 2 then Enter" % [tag, from]
		await _fresh(_open_refits)
		var pick = _dialog().find_child("RefitPick", true, false)
		check(pick.keep.get_meta("go_text", "") == "Send to Hold" and pick.keep.get_meta("go_key", "") == "H", at + ": blank hold reads Send to Hold (H)")
		await _tap(KEY_1)   # Keep takes the keyboard only once a refit is picked
		check(pick.keep.get_meta("go_text", "") == "Send to Hold" and pick.keep.get_meta("go_key", "") == "H", at + ": fit-ready hold reads Send to Hold (H)")
		var uid := str(pick.target["uid"])
		check(C.canFitModule(pick.target, "cogitator"), at + ": the picked ship can take the second refit")
		_named(_dialog(), from).grab_focus()
		await _tap(KEY_2)
		check(pick.module == "cogitator" and pick.cards["cogitator"].has_focus(), at + ": the digit lights its refit and brings the keyboard to it")
		await _tap(KEY_ENTER)
		check("cogitator" in C._ship(uid)["mods"] and not "cogitator" in C.RUN["inventory"] and not "prow" in C._ship(uid)["mods"],
			"%s: it is fitted, not stowed (ship %s, hold %s)" % [at, str(C._ship(uid)["mods"]), str(C.RUN["inventory"])])
		check(C.RUN["credits"] == 999, at + ": the credits stay as they were")
	await _fresh(func() -> void:
		C.W["modOffer"] = ["prow", "hangar"]
		C.show_modal("mod", {"opts": ["prow", "hangar"]}, [["takeMod", "prow", 1], ["takeMod", "hangar", 1]]))
	await _tap(KEY_2)
	var blocked_pick = _dialog().find_child("RefitPick", true, false)
	check(blocked_pick.fit.disabled and blocked_pick.keep.get_meta("go_text", "") == "Send to Hold" and blocked_pick.keep.get_meta("go_key", "") == "Enter",
		tag + ": blocked refit primary reads Send to Hold (Enter)")


# ---------------------------------------------------------------- 8: the 3D map

func _check_map(tag: String) -> void:
	for run_seed: int in [101, 104]:
		_new_run(run_seed)
		C.RUN["boons"] = [{"id": C.BOONS.keys()[0], "r": 0}, {"id": C.BOONS.keys()[5], "r": 1}, {"id": C.BOONS.keys()[9], "r": 2}]
		C.RUN["relics"] = C.RELICS.keys().slice(0, 3)
		C.RUN["fleet"][0]["name"] = LONG
		for col: int in [0, 2, 4]:
			var at := "%s %d after column %d" % [tag, run_seed, col]
			await _stand_at(col, at)
			_check_captions(at)
			if col == 0:
				_check_map_page(at)


# The fleet stands at a column's first stop, with that stop done, or waits before its first jump (-1).
func _stand_at(col: int, at: String) -> void:
	if col >= 0:
		var stop: Dictionary = C.RUN["map"]["cols"][col][0]
		C.RUN["pos"] = stop["id"]
		stop["done"] = 1
	C.mapScreen()
	ui.render()
	await _frames()
	var t0 := Time.get_ticks_msec()
	while ui.map3d.loading and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	ui.map3d._settle_arrival()
	await _frames(8)
	check(not ui.map3d.loading, at + ": the map loads")


# Issue 4311: the camera anywhere the player can put it. Astra's three poses, then each stop aimed at a grid of spots from
# one side of the map's room to the other, so its brackets are whole, cut by the window's edge or gone.
func _check_edges(tag: String) -> void:
	var map = ui.map3d
	map.reduce_motion = true   # the camera goes straight to each pose
	# Issue 4849: the lower stroke still enters the window when its centre
	# is 0.84 px above the top at these scales. Moving it up 1 px clears it.
	var clipped := Rect2(_rail() + 20.0, -100.84, 120.0, 100.0)
	var room := Rect2(_rail(), 0.0, root.size.x - _rail(), root.size.y)
	var saved: Dictionary = map.place_marks
	map.place_marks = {"here": clipped}
	check(_arms_seen(clipped) and map._here_marks_seen(room, ui.k), tag + ": a partly visible ivory stroke counts")
	clipped.position.y -= 1.0
	map.place_marks["here"] = clipped
	check(not _arms_seen(clipped) and not map._here_marks_seen(room, ui.k), tag + ": a fully clipped stroke does not count")
	map.place_marks = saved
	for pose: Array in EDGE_POSES:
		_new_run(pose[0])
		await _stand_at(pose[1], tag)
		await _pose(pose[2], pose[3])
		_check_here("%s %d after column %d, zoom %.2f, pan %s" % [tag, pose[0], pose[1], pose[2], pose[3]])
	var window := Rect2(Vector2.ZERO, Vector2(root.size))
	var cut := 0
	var whole := 0
	var hidden := 0
	for stand: Array in [[104, 4], [19, 1], [19, -1]]:
		_new_run(stand[0])
		await _stand_at(stand[1], tag)
		for zoom: float in [0.38, 0.681472, 1.0]:
			await _pose(zoom, Vector3.ZERO)
			var from: Vector3 = map._ground(map.place_marks["here"].get_center() if stand[1] >= 0 else map._screen(map.token.position))
			var aims := {}   # spot in the window -> the pan that brings the stop there
			for across in 5:
				for down in 5:
					var aim := Vector2(lerpf(ui.px(Map3D.COL_W) - 60.0, window.end.x + 60.0, across / 4.0), lerpf(-60.0, window.end.y + 60.0, down / 4.0))
					aims[aim] = from - map._ground(aim)
			for aim: Vector2 in aims:
				await _pose(zoom, aims[aim])
				var held: Rect2 = map.place_marks.get("here", Rect2())
				if held.has_area() and held.position.x >= _rail():
					whole += int(window.encloses(held))
					cut += int(window.intersects(held) and not window.encloses(held))
				hidden += int(not map.here_caption_rect.has_area())
				_check_here("%s %d after column %d, zoom %.2f, aimed at %s" % [tag, stand[0], stand[1], zoom, aim])
	check(cut >= 15 and whole >= 15 and hidden >= 15, "%s: the sweep saw stops cut by the window's edge, whole ones and ones out of sight (%d, %d, %d)" % [tag, cut, whole, hidden])
	map.reset_view()
	map.reduce_motion = false


func _check_sight() -> void:
	ui.map3d.reduce_motion = true
	for pose: Array in SIGHT_POSES:
		await _resize(pose[0], pose[1])
		_new_run(pose[2])
		var at := "%dx%d at %.2f, map %d after column %d, zoom %.2f, pan %s" % [pose[0].x, pose[0].y, pose[1], pose[2], pose[3], pose[4], pose[5]]
		await _stand_at(pose[3], at)
		await _pose(pose[4], pose[5])
		var words: Rect2 = ui.map3d.here_caption_rect
		check(words.has_area() == pose[6] and (pose[6] or words.size == Vector2.ZERO), "%s: the words at your fleet %s (%s)" % [at, "show" if pose[6] else "are gone", words])
		_check_here(at)
	ui.map3d.reset_view()
	ui.map3d.reduce_motion = false


# Where the map's own room starts, right of the briefing column.
func _rail() -> float:
	return ui.px(Map3D.COL_W) + 8.0 * ui.k


# Whether any arm of the ivory brackets is painted in the map's room. None is for a stop that starts under the column.
func _arms_seen(held: Rect2) -> bool:
	if not held.has_area() or held.position.x < _rail():
		return false
	var room := Rect2(_rail(), 0.0, root.size.x - _rail(), root.size.y)
	var arm := minf(T3.BRACKET_ARM * ui.k, minf(held.size.x, held.size.y) * 0.4)
	var half_stroke := T3.wave_stroke(ui.k) * 0.5
	for x: float in [held.position.x, held.end.x]:
		for y: float in [held.position.y, held.end.y]:
			var corner := Vector2(x, y)
			var inward := Vector2(arm if x == held.position.x else -arm, arm if y == held.position.y else -arm)
			for tip: Vector2 in [corner + Vector2(inward.x, 0.0), corner + Vector2(0.0, inward.y)]:
				if Rect2(corner, Vector2.ZERO).expand(tip).grow(half_stroke).intersects(room):
					return true
	return false


# How far the fleet's hulls reach into the map's room, in pixels: below 0 when they are all outside it.
func _hulls_seen() -> float:
	var map = ui.map3d
	var best := -INF
	for hull: MeshInstance3D in map.token.find_children("*", "MeshInstance3D", true, false):
		if not hull.is_visible_in_tree() or hull.mesh == null:
			continue
		var r := Rect2()
		for i in 8:
			var corner: Vector3 = hull.global_transform * hull.get_aabb().get_endpoint(i)
			if not map.cam.is_position_behind(corner):
				var spot: Vector2 = map._screen(corner)
				r = r.expand(spot) if r != Rect2() else Rect2(spot, Vector2.ZERO)
		best = maxf(best, minf(minf(r.end.x - _rail(), root.size.x - r.position.x), minf(r.end.y, root.size.y - r.position.y)))
	return best


func _pose(zoom: float, pan: Vector3) -> void:
	ui.map3d.reset_view()
	ui.map3d.zoom_by(zoom)
	ui.map3d.pan_by(pan)
	await _frames(2)


# A stop's hover box takes in the Hunter's diamond over its icon, so names keep off that too.
func _check_crowded() -> void:
	for spot: Array in CROWDED:
		var at := "%dx%d at %.2f, map %d after column %d" % [spot[0].x, spot[0].y, spot[1], spot[2], spot[3]]
		if root.size != spot[0] or UiScale.player != spot[1]:
			await _resize(spot[0], spot[1])
		_new_run(spot[2])
		await _stand_at(spot[3], at)
		var marks: Dictionary = ui.map3d._hunter_marks
		check(not marks.is_empty() and marks.keys().all(func(id): return ui.map3d._icon_hits[id].has_point(marks[id])), at + ": the Hunter's stops show, each hover box with his diamond in it")
		_check_captions(at)


# Issue 4311: the stop's name never touches a bracket, its own stop's above all. Issue 4320: it is the name alone, one line.
func _check_here(at: String) -> void:
	var map = ui.map3d
	var words: Rect2 = map.here_caption_rect
	var held: Rect2 = map.place_marks.get("here", Rect2())
	var window := Rect2(Vector2.ZERO, Vector2(root.size))
	var arms := _arms_seen(held)
	var reach := _hulls_seen()
	if not C.RUN.get("pos") is String:
		check(words == Rect2(), "%s: before the first jump there is no stop to name (%s)" % [at, words])
		return
	if words.has_area():
		var line := GS.sheet_medium().get_string_size(View.here_name(C), HORIZONTAL_ALIGNMENT_LEFT, -1, int(21 * ui.k))
		check(absf(words.size.x - line.x) <= 2.0 and words.size.y <= line.y + 1.0, "%s: the caption is the stop's name alone, on one line (%s for %s)" % [at, words, line])
		check(arms or reach > -1.0, "%s: the words show only while the brackets or a hull can be seen (%s, %.0f px)" % [at, held, reach])
	else:
		check(not arms and reach < 1.0, "%s: the words show while the brackets or a hull can be seen (%s, %.0f px)" % [at, held, reach])
		return
	check(held.has_area(), "%s: the stop has its brackets (%s)" % [at, held])
	check(not words.intersects(held), "%s: the words at your fleet stand outside their brackets (%s, %s)" % [at, words, held])
	check(not map.mark_corners(ui.k).any(func(q): return q.intersects(words)), "%s: they keep off the corners of every bracket (%s)" % [at, words])
	check(window.encloses(words) and words.position.x >= ui.px(Map3D.COL_W), "%s: they are whole in the map's part of the window (%s)" % [at, words])
	var iconed: Array = map._icon_hits.keys().filter(func(id): return map._icon_hits[id].intersects(words))
	check(iconed.is_empty(), "%s: they cover no stop's icon (%s under %s)" % [at, str(iconed), words])
	check(not words.intersects(map._sun_rect()), "%s: they keep off the sun (%s)" % [at, words])
	check(not map.chrome.any(func(c): return c.is_visible_in_tree() and c.get_global_rect().intersects(words)), "%s: they keep off the page's controls (%s)" % [at, words])


func _check_captions(at: String) -> void:
	var map = ui.map3d
	_check_here(at)
	var lines: Array = map.lane_lines()
	var ways := _with_meta(ui.page_box, "route_id").size()
	check(lines.size() >= 5 and not map._caption_hits.is_empty(), "%s: routes and names are on show (%d, %d, %d rows)" % [at, lines.size(), map._caption_hits.size(), ways])
	for id: String in map._caption_hits:
		var r: Rect2 = map._caption_hits[id]
		check(not map.mark_corners(ui.k).any(func(q): return q.grow(-2.0).intersects(r)), "%s: the name of %s keeps off the brackets round a stop (%s)" % [at, id, r])
		var over := lines.filter(func(line): return Map3D.crosses(line, r)).size()
		check(over == 0, "%s: the name of %s keeps off every visible route (%d cross %s)" % [at, id, over, r])
		for other: String in map._icon_hits:
			check(other == id or not map._icon_hits[other].intersects(r), "%s: the name of %s keeps off the icon of %s" % [at, id, other])
		for other: String in map._caption_hits:
			check(other == id or not map._caption_hits[other].intersects(r), "%s: the names of %s and %s stand apart" % [at, id, other])


# Issue 4317: the Jump button's words stay on one line inside the button, clear of its Enter key, for every stop a run can
# meet (each fight, each quiet stop, the flagship, and the Chorus's own names) and for a Jump queued under the loading cover.
func _check_jump_words(tag: String) -> void:
	var stops: Array = C.ENCOUNTERS.keys().map(func(e): return ["battle", e])
	stops.append_array(["boss", "event", "shipyard", "drydock"].map(func(t): return [t, null]))
	for chorus: bool in [false, true]:
		if chorus: _new_chorus_run()
		else: _new_run()
		await _stand_at(0, tag)
		var node: Dictionary = C.findNode(ui.picked)
		for stop: Array in stops:
			node["type"] = stop[0]
			node["enc"] = stop[1]
			ui._routes = View.routes(C)
			ui._rebuild_rail()
			await _frames(3)
			var said := "JUMP TO " + View.stop_name(C, node).to_upper()
			check(ui._jump_lbl.text == said, "%s: the button names the stop (%s, not %s)" % [tag, said, ui._jump_lbl.text])
			_check_jump_line(tag)
	# the named words themselves, then short and long in turn on one button: the size follows the words, down and back up
	for words: String in JUMP_WORDS:
		ui._jump_lbl.text = "JUMP TO " + words
		await _frames(3)
		_check_jump_line(tag)
	ui._jump_lbl.text = "JUMP TO HUNT"
	await _frames(3)
	_check_jump_line(tag)
	var full: int = ui._jump_lbl.get_theme_font_size("font_size")
	# the live path: a Jump pressed under the loading cover changes the words on the standing button
	ui.map3d.loading = true
	ui.map3d.fly_to(ui.picked)
	await _frames(3)
	check(ui._jump_lbl.text == "JUMPING WHEN READY", tag + ": a Jump under the cover says it will jump when ready")
	_check_jump_line(tag)
	ui._rebuild_rail()   # and a rail rebuilt meanwhile says the same
	await _frames(3)
	check(ui._jump_lbl.text == "JUMPING WHEN READY", tag + ": a rebuilt rail still says it")
	_check_jump_line(tag)
	ui.map3d.cancel_queued_jump()
	ui.map3d.loading = false
	ui._jump_lbl.text = "JUMP TO HUNT"
	await _frames(3)
	check(ui._jump_lbl.get_theme_font_size("font_size") == full and full == ui.px(34), "%s: short words keep the full size (%d, %d)" % [tag, full, ui._jump_lbl.get_theme_font_size("font_size")])


func _check_jump_line(tag: String) -> void:
	var jump := _named(ui._rail_host, "JumpAction")
	var l: Label = ui._jump_lbl
	var at := "%s, \"%s\"" % [tag, l.text]
	var fs := l.get_theme_font_size("font_size")
	var button := jump.get_global_rect()
	var words := l.get_global_rect()
	var wide := l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	check(l.get_line_count() == 1 and l.autowrap_mode == TextServer.AUTOWRAP_OFF, "%s: one line (%d)" % [at, l.get_line_count()])
	check(l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and not l.clip_text, at + ": no letter is cut")
	check(button.encloses(words), "%s: the words are inside the button (%s in %s)" % [at, words, button])
	check(_shown(jump) == [l], "%s: the button holds its words and no key (%s)" % [at, str(_shown(jump).map(func(n): return n.text))])
	check(l.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER and absf(words.get_center().x - button.get_center().x) <= 1.0, at + ": the words are centred")
	check(wide <= l.size.x, "%s: the words fit their room (%.1f of %.1f px at size %d)" % [at, wide, l.size.x, fs])
	check(absf(words.get_center().y - button.get_center().y) <= 1.0, at + ": the line is centred in the button's height")
	check(fs >= ui.px(UiScale.MIN_TEXT), "%s: %d px is no smaller than 17 design px" % [at, fs])
	check(_named(ui._rail_host, "OrdersSheet").size.x <= ui.px(CampaignUI.COL_W) + 1.0, at + ": the words do not push the column wider")


func _check_map_page(at: String) -> void:
	var page: Control = ui.page_box
	var window := Rect2(Vector2.ZERO, Vector2(root.size))
	var names := _shown(page).filter(func(l): return str(l.name).begins_with("FleetName"))
	var long := names.filter(func(l): return l.text == LONG.to_upper())
	check(long.size() == 1, "%s: the fleet block names the long ship in full" % at)
	for l: Label in names:
		check(l.get_visible_line_count() == l.get_line_count() and l.get_line_count() <= 2 and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING,
			"%s: \"%s\" shows whole on two lines at most" % [at, l.text])
		check(l.get_theme_font_size("font_size") >= ui.px(17), "%s: \"%s\" is 17 design px or more" % [at, l.text])
	_check_build_strip(page, at)
	var legend := _named(page, "StopLegend")
	var key := _named(page, "MapKey")
	check(key is Button and key.is_visible_in_tree() and key.is_ancestor_of(legend), at + ": Map Key owns the stop marks")
	if legend.is_visible_in_tree():
		check(key.get_global_rect().encloses(legend.get_global_rect()), at + ": the marks fit inside the button")
		var words := _shown(legend).map(func(l): return l.text)
		check(words.size() == GS.STOP_WORDS.size() + 2 and GS.STOP_WORDS.values().all(func(w): return w in words) and "Hunter" in words and "Maybe" in words, "%s: it names every kind of stop and both Hunter marks (%s)" % [at, str(words)])
	var links := _named(page, "MapLinks")
	var buttons := _shown(links, "Button") if links != null else []
	check(buttons.size() >= 2 and buttons.all(func(b): return window.encloses(b.get_global_rect()) and b.has_theme_stylebox_override("normal") and not b.get_theme_stylebox("normal") is StyleBoxEmpty),
		"%s: the %d map links are framed buttons in the window" % [at, buttons.size()])
	var jump := _named(page, "JumpAction")
	check(jump != null and _shown(jump) == [ui._jump_lbl], at + ": the Jump button wears its words and no key")
	var bar := _named(page, "MapStatusBar")
	check(bar != null and bar.is_visible_in_tree() and window.encloses(bar.get_global_rect()), at + ": the status bar fits")
	var blocks: Array = [bar, links, _named(page, "BuildStrip")].filter(func(b): return b != null).map(func(b): return b.get_global_rect())
	for i in blocks.size():
		for j in range(i + 1, blocks.size()):
			check(not blocks[i].intersects(blocks[j]), "%s: the status bar, legend, links and build strip stand apart (%s, %s)" % [at, blocks[i], blocks[j]])
