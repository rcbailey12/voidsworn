extends SceneTree
## Refs #4876. Progression as three pillars: the tabs and the six old routes, the orders each page still takes, and every
## career fact on Triumphs. The career is written by career.gd itself, so a changed record shape fails here too.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1280, 1024)]
const ROUTES := {"variants": "Armory", "legacy": "Armory", "mastery": "Doctrine", "favour": "Doctrine", "heat": "Doctrine", "fallen": "Triumphs"}
const TABS := {"Armory": "variants", "Doctrine": "mastery", "Triumphs": "fallen"}
const COLUMNS := {"Armory": ["LEGACY UPGRADES", "HULL VARIANTS"], "Doctrine": ["ADMIRAL MASTERY", "CORE SYNC"], "Triumphs": ["6-FACTION MASTERY", "TRIUMPH CHECKLIST"]}
const FACTIONS := ["Sunward Crusade", "Meridian Directorate", "Ashfall Hullbreakers", "The Chorus", "The Glasswrights", "Eclipse"]

var C := Campaign.new()
var ui := UI.new()
var story := Story.new()
var checks := 0
var failures := 0


func _init() -> void:
	Guard.arm(self, "pt10_progression_m2a_check", 160.0)
	_run.call_deferred()


func check(ok: bool, why: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	if failures <= 24: printerr("FAIL: " + why)


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = SIZES[1]
	check(C.load_tables() == "", "campaign tables")
	C.fixed_clock = true
	C.teaching_tips = false
	C.persist_on = false
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	await _routes()
	await _fresh()
	await _veteran()
	await _older_wins()
	await _off_record()
	await _goals()
	await _renown()
	await _orders()
	await _hovers()
	await _orphans()
	await _focus()
	await _mastery()
	await _receipt()
	await _exits()
	Scale.set_player(1.0)
	ui.queue_free()
	story.queue_free()
	for i in 4: await process_frame
	Caches.clear_all()
	print("pt10_progression_m2a_check: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)


# ---------------------------------------------------------------- profiles
func _reset(playtest := false) -> void:
	C.RUN = null
	C.SAVED_RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META.opts.playtestAll = playtest
	ui._end_return = false
	story.career.P = story.career.default_profile()


func _ship(uid: String, tpl: String, title: String, mk := 1) -> Dictionary:
	return {"uid": uid, "tpl": tpl, "name": title, "mk": mk, "hp": 30, "mods": [], "cap": {"full_name": "Captain " + uid, "rank": 0, "perks": []}}


# One finished run through the career's own recorders: a won battle, then the run's end.
func _fly(t0: int, admiral: String, heat: Array, fleet: Array, level := "standard", won := true, kills := 0, boons := {}) -> void:
	var run := {"t0": t0, "admiral": admiral, "fac": C.ADMIRALS[admiral].fac, "sector": 3, "heat": heat, "fleet": fleet, "flagUid": fleet[0].uid,
		"boons": boons.keys().map(func(id): return {"id": id, "r": 0})}
	story.career.note_level(run, level)
	var units := [{"id": "p", "side": "player", "name": "P", "dead": false}]
	for i in kills: units.append({"id": "e%d" % i, "side": "enemy", "name": "E", "dead": true})
	story.career.record_battle(run, {"cfg": {"kind": "battle"}, "units": units, "usage": {}, "round": 9, "boonStats": boons, "over": "win", "finished": true}, "win")
	story.career.record_run_end(run, won, C.ADMIRALS[admiral].n)
	C.META.stats.runs += 1
	C.META.stats["wins" if won else "losses"] = C.z0(C.META.stats.get("wins" if won else "losses")) + 1


func _veteran_profile(playtest: bool) -> void:
	_reset(playtest)
	_fly(1, "kassar", C.HEAT.keys(), [_ship("a", "h_vanguard", "Bright Censure")])
	_fly(2, "vex", [], [_ship("a", "penitent", "Remembered Noon")], "standard", true, 4)
	_fly(3, "matriarch", ["h_flag"], [_ship("a", "b_razor", "Ninth Hunger")], "standard", false)
	_fly(4, "nekhet", ["h_flag", "h_hunted"], [_ship("a", "d_harvester", "Cold Archive", 3), _ship("b", "d_scythe", "Lull"), _ship("c", "d_scythe", "Hush"), _ship("d", "d_jackal", "Nocturne", 2)],
		"veteran", true, 9, {"s_arc": 14, "i_brace": 2})
	story.career.award("feat_eclipse_fold")
	C.META.opts.lastFac = "eclipse"
	C.META.renown = 46.0
	C.META.favour = {"rook": 19.0, "iron": 4.0}
	C.META.mastery = {"vex": 17.0, "matriarch": 340.0}
	C.META.fallen = C._migrate_fallen([
		{"name": "Commander Alexandros Vance-Keller", "ship": "Sunward Martyr of the Ninth Pyre", "fac": "sunward", "rank": 3, "sector": 3,
			"loss": {"battle": 9, "round": 6, "killer_ship_name": "Meridian Directorate Dreadnought", "weapon_name": "Heavy sear flank battery"}},
		{"name": "Talia Orlova", "ship": "Vigil of Ash", "fac": "hullbreakers", "rank": 2, "sector": 2}], "sunward", "test")


# ---------------------------------------------------------------- reading the page
func _open(tab: String) -> void:
	C.act("progTab", tab)
	for i in 5: await process_frame


func _shown(type: String, from: Node = null) -> Array:
	return (from if from != null else ui.page_box).find_children("*", type, true, false).filter(func(n): return n.is_visible_in_tree() and not n.is_queued_for_deletion())


func _words(from: Node = null) -> Array:
	return _shown("Label", from).map(func(l): return l.text).filter(func(t): return t != "")


func _tabs() -> Array:
	var strip: Node = ui.page_box.find_child("ProgressionTabs", true, false)
	return _shown("Button", strip) if strip != null else []


func _asks(act: String) -> Array:
	return _shown("Button").filter(func(b): return b.get_meta("press_act", "") == act)


func _row(title: String) -> Control:
	for frame in _shown("PanelContainer"):
		if frame.has_meta("row") and frame.get_meta("row", null).get_meta("row_label", "") == title: return frame
	return null


# [the four seals, the three feat pips] of a faction row, as lit or not.
func _marks(faction: String) -> Array:
	var row := _row(faction)
	if row == null: return [[], []]
	var seals := _shown("TextureRect", row).filter(func(t): return t.has_meta("seal")).map(func(t): return t.get_meta("seal", []))
	check(seals.map(func(s): return s[0]) == [0, 3, 6, 9], "%s has the seals 0, 3, 6 and 9 (%s)" % [faction, seals])
	var pips := _shown("ColorRect", row).filter(func(p): return p.tooltip_text != "")
	return [seals.map(func(s): return s[1]), pips.map(func(p): return p.color == UI.VERD)]


func _track() -> Control:
	return ui.page_box.find_child("UnlockTrack", true, false)


# ---------------------------------------------------------------- 1: every route at every size
func _routes() -> void:
	for veteran in [false, true]:
		for window in SIZES:
			for scale_k in [1.0, 1.3]:
				root.size = window
				Scale.set_player(scale_k)
				if veteran: _veteran_profile(true)
				else: _reset()
				for tab in ROUTES:
					await _open(tab)
					var tag := "%s %s at %s x%s" % ["veteran" if veteran else "fresh", tab, window, scale_k]
					check(_tabs().map(func(b): return [b.text, b.get_meta("press_arg", "")]) == TABS.keys().map(func(n): return [n, TABS[n]]), "%s: three tabs (%s)" % [tag, _tabs().map(func(b): return b.text)])
					check(C.prog_tab == tab and _lit() == ROUTES[tab], "%s: opens %s, shows %s" % [tag, ROUTES[tab], _lit()])
					check(_focused() == ROUTES[tab], "%s: the open tab has the focus (%s)" % [tag, _focused()])
					var heads := _shown("Label").filter(func(l): return l.text in COLUMNS[ROUTES[tab]])
					check(heads.size() == 2 and absf(heads[0].global_position.y - heads[1].global_position.y) <= 1 and heads[0].global_position.x + 200 < heads[1].global_position.x, "%s: two columns stand side by side" % tag)
					_fits(tag)
	root.size = SIZES[1]
	Scale.set_player(1.0)


# The tab with the ember bar under it.
func _lit() -> String:
	for b in _tabs():
		var bar: Node = b.get_parent().get_child(-1, true)
		if bar.get("bar") is Rect2 and bar.bar.has_area() and Rect2(b.position, b.size).encloses(bar.bar): return b.text
	return ""


# Nothing runs out of the page, no word is cut, no two texts share a place and no box sits in a box in a box.
func _fits(tag: String) -> void:
	var scroll: ScrollContainer = ui._page_scroll
	var room := scroll.get_global_rect().grow(1)
	# The scroll box and its frame both stretch with a page that is too wide, so measure against the column _kit_page asked for and the window.
	var page: Control = scroll.get_child(0)
	check(page.size.x <= page.custom_minimum_size.x + 1, "%s: the page keeps its column width (%.0f of %.0f)" % [tag, page.size.x, page.custom_minimum_size.x])
	var console: Control = ui.page_box.find_child("PageConsole", true, false)
	check(console != null and console.global_position.x >= 8 and console.get_global_rect().end.x <= root.size.x - 8, "%s: the frame stands inside the window (%s)" % [tag, console.get_global_rect() if console != null else "no frame"])
	var boxes := []
	for n in _shown("Label", scroll) + _shown("Button", scroll):
		if n.text == "": continue
		var r: Rect2 = n.get_global_rect()
		check(r.position.x >= room.position.x and r.end.x <= room.end.x and n.get_combined_minimum_size().x <= r.size.x + 1, "%s: '%s' fits across" % [tag, n.text.left(40)])
		check(n.get_combined_minimum_size().y <= r.size.y + 1, "%s: '%s' is not cut" % [tag, n.text.left(40)])
		if n is Label:
			var face: Font = n.get_theme_font("font")
			for word in n.text.split(" "):
				check(face.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, n.get_theme_font_size("font_size")).x <= r.size.x + 1, "%s: '%s' keeps '%s' whole" % [tag, n.text.left(40), word])
		for other in boxes:
			check(not r.grow(-1).intersects(other[0]), "%s: '%s' is clear of '%s'" % [tag, n.text.left(30), other[1].left(30)])
		boxes.append([r, n.text])
	for frame in _shown("PanelContainer", scroll):
		if frame.has_meta("row"): check(not frame.get_parent().get_parent() is PanelContainer, "%s: a row sits on the page, not in a card" % tag)


# ---------------------------------------------------------------- 2: Triumphs
func _fresh() -> void:
	_reset()
	await _open("fallen")
	var words := _words()
	for text in ["NEXT TRIUMPH", "Win a run", "Bronze Seal", "LAST WINNING FLEET", "No winning fleet yet. Win a run and its fleet is kept here.", "No captain has died yet.", "0/6", "None"]:
		check(words.has(text), "fresh: Triumphs says '%s'" % text)
	for f in FACTIONS: check(_marks(f) == [[false, false, false, false], [false, false, false]], "fresh: %s holds nothing (%s)" % [f, _marks(f)])
	check(not words.has("Fallen") and not words.any(func(t): return t.begins_with("Victor.")), "fresh: the hall is empty")


func _veteran() -> void:
	for playtest in [false, true]:
		_veteran_profile(playtest)
		await _open("fallen")
		var words := _words()
		var tag := "veteran%s: " % (" in playtest" if playtest else "")
		# Eclipse won last, on Veteran at Threat 3. Meridian won with all seven modifiers. The Chorus run was lost.
		var want := {"Eclipse": [[true, true, false, false], 2], "Meridian Directorate": [[true, true, true, true], 0], "Sunward Crusade": [[true, false, false, false], 0]}
		for f in FACTIONS:
			var marks := _marks(f)
			check(marks.size() == 2 and marks[0] == want.get(f, [[false, false, false, false]])[0], tag + "%s seals %s" % [f, marks])
			check(marks.size() == 2 and marks[1].size() == 3 and marks[1].count(true) == want.get(f, [0, 0])[1], tag + "%s feats %s" % [f, marks])
		check(words.has("Veteran Threat 3") and words.has("Standard Threat 9") and words.has("Standard Threat 0"), tag + "each faction names its best Threat and setting")
		for text in ["Beat Threat 6", "Gold Seal", "Threat 3 clear", "Cold Archive Mk III + 2x Eclipse Mote + Eclipse Flare", C.BOONS.s_arc.n, "Beat Threat 6 with the Eclipse", "Threat 3, 9 kills", "Threat 0, 4 kills", "T9", "19/25", "3/6"]:
			check(words.has(text), tag + "Triumphs says '%s'" % text)
		check(_words(_row("Beat Threat 6 with the Eclipse")).has("Next") if _row("Beat Threat 6 with the Eclipse") != null else false, tag + "the checklist marks the next triumph")
		for title in ["Cold Archive", "Remembered Noon", "Bright Censure", "Commander Alexandros Vance-Keller", "Talia Orlova"]:
			check(_row(title) != null, tag + "%s is in the hall" % title)
		check(_row("Ninth Hunger") == null, tag + "a lost run is no victor")
		check(words.any(func(t): return t.ends_with("Battle 9, round 6. Lost to Meridian Directorate Dreadnought with Heavy sear flank battery")), tag + "a loss reads as a sentence")
		check(not words.any(func(t): return " | " in t or " \u00b7 " in t or "\u2014" in t or "\u2013" in t), tag + "plain sentences, with no pipes")


# Runs won before builds and seals were kept, and rows from old saves that lack the later fields.
func _older_wins() -> void:
	_reset()
	C.META.stats.wonFacs = ["hullbreakers", "chorus"]
	C.META.heatBest = {"hullbreakers": 6.0}
	story.career.P.history = [{"fac": "glasswrights"}, {"fac": "nobody", "victory": true}, {"fac": "chorus", "victory": true}, {"fac": "chorus", "victory": true, "abandoned": true, "flagship": "Quitter"}]
	await _open("fallen")
	var words := _words()
	check(_marks("Ashfall Hullbreakers")[0] == [true, true, true, false] and _marks("The Chorus")[0] == [true, false, false, false], "older wins keep the campaign's own best Threat")
	check(words.has("Threat 6 won") and words.has("Won before fleets were recorded.") and words.has("Beat Threat 3"), "older wins say what is known (%s)" % [words])
	check(not words.any(func(t): return t.ends_with(" kills") or (t.begins_with("Threat ") and t.ends_with(" clear"))) and _row("Quitter") == null, "and guess nothing")
	check(_words(_row("Winning fleet")) == ["Winning fleet", "Victor. The Chorus"], "an older winner's hall row names only its faction (%s)" % [_words(_row("Winning fleet"))])
	_fly(5, "nekhet", ["h_flag", "h_hunted"], [_ship("a", "d_harvester", "Cold Archive")], "veteran")
	await _open("fallen")
	words = _words()
	check(words.has("Threat 3 clear") and words.has("Veteran Threat 3") and not words.has("Won before fleets were recorded."), "a recorded win after the older ones is the last fleet (%s)" % [words])
	check(_row("Cold Archive") != null and _row("Winning fleet") != null and _marks("The Chorus")[0] == [true, false, false, false], "and the older winner keeps its own row and seal")


# Forty later losses push a win out of the run history. Its seal stays, and the page does not claim there never was one.
func _off_record() -> void:
	_reset()
	_fly(1, "nekhet", ["h_flag", "h_hunted"], [_ship("a", "d_harvester", "Cold Archive")])
	for i in 40: _fly(2 + i, "vex", [], [_ship("a", "penitent", "Lead")], "standard", false)
	check(not story.career.P.history.any(func(run): return run.victory), "the win has left the history")
	await _open("fallen")
	var words := _words()
	check(words.has("No winning fleet on record.") and not words.any(func(t): return t.begins_with("No winning fleet yet")), "a win that left the history is off the record, not denied")
	check(_marks("Eclipse")[0] == [true, true, false, false], "and it keeps its seals")


func _goals() -> void:
	for step in [["feat", "Restored From Archive"], ["faction", "Win a run"], ["done", "All Seals Claimed"]]:
		_reset()
		_fly(1, "nekhet", C.HEAT.keys(), [_ship("a", "d_harvester", "Cold Archive")])
		if step[0] != "feat":
			for id in ["return", "fold", "siphon"]: story.career.award("feat_eclipse_" + id)
		if step[0] == "done":
			for a in ["vex", "kassar", "grax", "matriarch", "aelith"]: _fly(2, a, C.HEAT.keys(), [_ship("a", "penitent", "Lead")])
			for m in story.career.medals_data.medals: story.career.award(m.id)
		await _open("fallen")
		check(_words().has(step[1]), "next triumph after %s is '%s'" % [step[0], step[1]])
	for f in FACTIONS: check(_marks(f) == [[true, true, true, true], [true, true, true]], "a full career lights every mark of %s" % f)


# ---------------------------------------------------------------- 3: Renown is shown while it can buy something
func _renown() -> void:
	for case in [["fresh", false, false], ["playtest", true, false], ["all owned", false, true], ["playtest, all owned", true, true]]:
		for tab in ROUTES:
			_reset(case[1])
			C.META.renown = 46.0
			if case[2]:
				for id in C.LEGACY: C.META.unlocked[id] = true
				for id in C.HULL_VARIANTS: C.META.variants[id] = true
				for id in C.ADMIRALS: C.META.admirals[id] = true
			await _open(tab)
			var tag := "%s, %s: " % [case[0], tab]
			var armory: bool = ROUTES[tab] == "Armory"
			check((_track() != null) == (armory and (not case[2] or (tab == "legacy" and not case[1]))), tag + "unlock track shown %s" % (_track() != null))
			check(_words().has("Renown") == (not case[1] and not case[2] and tab != "fallen"), tag + "header Renown shown %s" % _words().has("Renown"))
			check(_words().has("Best Threat") != _words().has("Renown"), tag + "the header shows Renown or Best Threat")
			check(_words().has("46 Renown to spend") == (armory and case[1] and not case[2]), tag + "playtest keeps the balance beside what it still buys")


# ---------------------------------------------------------------- 4: every order still works, from either old route
func _orders() -> void:
	for tab in ["variants", "legacy"]:
		_reset()
		C.META.renown = 500.0
		await _open(tab)
		check(_asks("buyLegacy").size() == 7 and _asks("buyVariant").size() == 12, "%s: 7 upgrades and 12 variants are for sale (%d, %d)" % [tab, _asks("buyLegacy").size(), _asks("buyVariant").size()])
		for order in [["buyLegacy", "cmd1", "unlocked"], ["buyVariant", "d_harvester_t", "variants"]]:
			var ask: Array = _asks(order[0]).filter(func(b): return b.get_meta("press_arg", "") == order[1])
			if ask.is_empty(): check(false, "%s: %s is for sale" % [tab, order[1]]); continue
			ui._page_scroll.ensure_control_visible(ask[0])
			for i in 2: await process_frame
			var at: int = ui._page_scroll.scroll_vertical
			var paid := [C.META.renown]
			ask[0].pressed.emit()
			for i in 6: await process_frame
			paid.append(C.META.renown)
			check(C.META[order[2]].get(order[1], false) and paid[1] == paid[0] - float((C.LEGACY if order[0] == "buyLegacy" else C.HULL_VARIANTS)[order[1]].cost), "%s: %s is bought once for its price %s" % [tab, order[1], paid])
			check(C.prog_tab == tab and absi(ui._page_scroll.scroll_vertical - at) <= 1, "%s: buying %s keeps the page where it was" % [tab, order[1]])
		check(_asks("buyLegacy").any(func(b): return b.get_meta("press_arg", "") == "cmd2"), "%s: Command authority I opens II" % tab)
	for owned in [false, true]:
		_reset()
		C.META.renown = 500.0
		if owned: C.META.variants["d_jackal_h"] = true   # what finishing the Eclipse story records
		await _open("variants")
		var told := _words(_row(C.HULL_VARIANTS.d_jackal_h.n))
		check(told.has("In your shipyards") == owned and told.any(func(t): return t.ends_with("Finish the Eclipse story to unlock it.")) != owned, "a story variant %s (%s)" % ["is owned once its story ends" if owned else "names its story", told])
		check(not _asks("buyVariant").any(func(b): return b.get_meta("press_arg", "") == "d_jackal_h"), "and it is never for sale")
	_reset()
	C.META.renown = 15.0
	await _open("variants")
	var open := _asks("buyVariant").filter(func(b): return not b.disabled).map(func(b): return b.get_meta("press_arg", ""))
	open.sort()
	check(_asks("buyLegacy").all(func(b): return b.disabled) and open == ["b_spitter_s", "c_reaver_t", "d_scythe_s", "h_picket_i", "i_wisp_l"], "15 Renown opens only the five variants that cost 15 (%s)" % [open])
	await _open("mastery")
	check(_asks("lineage").size() == 24, "all 24 admirals offer their lineage tree (%d)" % _asks("lineage").size())
	for part in ["CORE SYNC", "THREAT MODIFIERS"] + C.PATRONS.values().map(func(p): return p.n) + C.HEAT.values().map(func(h): return h.n) + C.HEAT.values().map(func(h): return h.d):
		check(_words().has(part), "Doctrine shows '%s'" % part)


# What the engine shows when the mouse rests on the middle of a row.
func _hover(title: String) -> String:
	var row := _row(title)
	if row == null: return "no row"
	ui._page_scroll.ensure_control_visible(row)
	for i in 2: await process_frame
	var move := InputEventMouseMotion.new()
	move.position = row.get_global_rect().get_center()
	move.global_position = move.position
	root.push_input(move, true)
	var at: Control = root.gui_get_hovered_control()
	while at != null and at.tooltip_text == "" and at.mouse_filter != Control.MOUSE_FILTER_STOP: at = at.get_parent() as Control
	return at.tooltip_text if at != null else ""


# What the old cards showed and a row has no room for is one hover away (rule 9.3).
func _hovers() -> void:
	_veteran_profile(false)
	C.META.unlocked["chest1"] = true
	C.META.fallen[0].cap.merge({"callsign": "Cinder", "trait_line": "Guns fire twice."}, true)
	C.META.fallen[1].cap.merge({"callsign": "", "trait_line": ""}, true)
	await _open("variants")
	check(await _hover(C.LEGACY.chest1.n) == "Supply: +150 starting credits.", "an owned upgrade still explains itself (%s)" % await _hover(C.LEGACY.chest1.n))
	for id in C.HULL_VARIANTS:
		var tip := await _hover(C.HULL_VARIANTS[id].n)
		for hull in [C.HULLS[id], C.HULLS[C.HULL_VARIANTS[id].base]]:
			check(tip.contains(hull.n + ": ") and hull.w.all(func(w): return tip.contains("%s (%s)" % [C.W_[w[0]].n, C.ARC_NAME[w[1]]])), "%s: the hover lists the guns and arcs of %s (%s)" % [id, hull.n, tip])
	await _open("fallen")
	check(await _hover("Commander Alexandros Vance-Keller") == "Callsign Cinder. Guns fire twice.", "a fallen captain keeps callsign and trait")
	check(await _hover("Talia Orlova") == "", "and a captain without them says nothing")


# A page thrown away takes every part with it. A part built and never placed would pile up on each redraw.
func _orphans() -> void:
	for veteran in [false, true]:
		for tab in ROUTES:
			if veteran: _veteran_profile(false)
			else: _reset()
			C.META.renown = 100.0
			await _open(tab)
			await _open(tab)
			var before := _loose()
			for i in 4: await _open(tab)
			check(_loose() == before, "%s %s: four redraws leave no loose parts (%d to %d)" % ["veteran" if veteran else "fresh", tab, before, _loose()])
	_reset()
	C.META.renown = 500.0
	await _open("variants")
	await _open("variants")
	var start := _loose()
	for order in ["cmd1", "vets", "chest1"]:
		for ask in _asks("buyLegacy").filter(func(b): return b.get_meta("press_arg", "") == order): ask.pressed.emit()
		for i in 6: await process_frame
	check(C.META.unlocked.get("chest1", false) and _loose() == start, "three purchases leave no loose parts (%d to %d)" % [start, _loose()])


func _loose() -> int: return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


# ---------------------------------------------------------------- 5: the open tab is the one with the focus
func _focused() -> String:
	var at := root.gui_get_focus_owner()
	return at.text if at is Button else ""


func _tab(title: String) -> Button:
	for b in _tabs(): if b.text == title: return b
	return null


# Real clicks and real Enter presses. A tab switch that sent the focus back to the first tab made two tabs look picked.
func _focus() -> void:
	_veteran_profile(false)
	await _open("variants")
	if _tabs().size() != 3: check(false, "there are three tabs to press"); return
	for title in ["Doctrine", "Triumphs", "Armory", "Triumphs", "Doctrine", "Armory"]:
		var at := _tab(title).get_global_rect().get_center()
		for down in [true, false]:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.pressed = down
			click.position = at
			click.global_position = at
			root.push_input(click, true)
			await process_frame
		for i in 5: await process_frame
		check(_lit() == title and _focused() == title, "a click on %s lights it and gives it the focus (%s, %s)" % [title, _lit(), _focused()])
		check(not _tab(title).has_focus(true), "a click on %s shows no keyboard ring" % title)
	for title in ["Doctrine", "Triumphs", "Armory"]:
		_tab(title).grab_focus()
		for press in 2:
			for down in [true, false]:
				var enter := InputEventKey.new()
				enter.keycode = KEY_ENTER
				enter.physical_keycode = KEY_ENTER
				enter.pressed = down
				root.push_input(enter, true)
				await process_frame
			for i in 5: await process_frame
			check(_lit() == title and _focused() == title and _tab(title).has_focus(true), "Enter %d on %s keeps the ring on it (%s, %s)" % [press + 1, title, _lit(), _focused()])


# ---------------------------------------------------------------- 6: a mastery gauge says what its label says
# [the level the label names, how full the gauge is] of one admiral's row.
func _climb(id: String) -> Array:
	var row := _row(C.ADMIRALS[id].n)
	var said := _words(row).filter(func(t): return t.ends_with("/11"))
	var gauges := _shown("Panel", row).filter(func(p): return p.has_meta("t3_fill"))
	if said.size() != 1 or gauges.size() != 1:
		check(false, "%s has one label and one gauge (%s, %d)" % [id, said, gauges.size()])
		return [-1, -1.0]
	return [int(said[0].get_slice("/", 0)), float(gauges[0].get_meta("t3_fill", -1.0))]


func _choose(id: String, evolution: bool) -> void:
	for i in 3: C.lineagePick(C.lineageNodes(id).filter(func(n): return n.state == "available")[0]["key"])
	if evolution: check(C.lineagePick(id + ":cap:0"), "%s takes a Command evolution" % id)


func _mastery() -> void:
	var ids: Array = C.ADMIRALS.keys()
	var top: float = C.LINEAGE_XP[-1]
	for evolution in [false, true]:
		# Both sides of every level and the middle of each, in rising order, one admiral each. With an evolution, from level 8 up.
		var values := []
		for level in C.LINEAGE_XP.size():
			var at: float = C.LINEAGE_XP[level]
			var next: float = C.LINEAGE_XP[level + 1] if level + 1 < C.LINEAGE_XP.size() else at + 40.0
			for xp in [at, at + 1, floorf((at + next) / 2), next - 1]:
				if not values.has(xp) and (level >= 8 or not evolution): values.append(xp)
		check(values.size() >= (14 if evolution else 40), "the sweep reaches every level (%s)" % [values])
		var last := 0.0
		for from in range(0, values.size(), ids.size()):
			_reset()
			var group := values.slice(from, from + ids.size())
			for i in group.size():
				C.META.mastery[ids[i]] = group[i]
				if evolution: _choose(ids[i], true)
			await _open("mastery")
			for i in group.size():
				var xp: float = group[i]
				var now := _climb(ids[i])
				var tag := "%s at %d XP%s: %s" % [ids[i], xp, " with an evolution" if evolution else "", now]
				check(now[0] == C.masteryLevel(ids[i]) and now[1] >= now[0] / 11.0 - 0.0001 and now[1] < (now[0] + 1) / 11.0 - 0.0001, tag + ", the gauge stands in the level its label names")
				check(now[1] >= last - 0.0001, tag + ", the gauge never falls as XP rises")
				check((now[1] > 0.9999) == (evolution and xp >= top), tag + ", full only at the last level")
				if not evolution and xp >= C.LINEAGE_XP[8]: check(now[0] == 8 and is_equal_approx(now[1], 8 / 11.0), tag + ", waits at 8 for the choice")
				last = now[1]
	for xp in [C.LINEAGE_XP[8], C.LINEAGE_XP[8] + 40]:
		_reset()
		C.META.mastery.vex = float(xp)
		_choose("vex", false)
		await _open("mastery")
		var before := _climb("vex")
		check(before[0] == 8 and is_equal_approx(before[1], 8 / 11.0), "level 8 before the evolution fills 8 of 11 (%s)" % [before])
		check(C.lineagePick("vex:cap:0"), "the evolution can be taken")
		await _open("mastery")
		var after := _climb("vex")
		check(after[1] >= before[1] and (xp != C.LINEAGE_XP[8] or after == before), "and taking it never drains the gauge (%s to %s)" % [before, after])


# ---------------------------------------------------------------- 7: the debrief's own buttons say where they lead
func _receipt() -> void:
	for playtest in [false, true]:
		for case in [["legacy", "View Legacy Upgrades", "LEGACY UPGRADES"], ["variants", "View Hull Rewards", "HULL VARIANTS"]]:
			_reset(playtest)
			C.newRun("vex", "sunward")
			C.endRun(false)
			for i in 6: await process_frame
			var tag := "%s receipt, %s: " % ["playtest" if playtest else "shipped", case[0]]
			check(C.page.kind == "end", tag + "the debrief is open (%s)" % C.page.kind)
			ui.debrief.open_detail("renown")
			for i in 4: await process_frame
			var orders := _shown("Button", ui.debrief.overlay)
			check(not orders.any(func(b): return b.text.to_lower().contains("doctrine")), tag + "no button promises Doctrine and opens Armory (%s)" % [orders.map(func(b): return b.text)])
			var found := orders.filter(func(b): return b.get_meta("press_act", "") == "progTab" and b.get_meta("press_arg", "") == case[0])
			if found.size() != 1: check(false, tag + "one button leads there (%d)" % found.size()); continue
			check(found[0].text == case[1] or (not playtest and found[0].text == "Spend Renown"), tag + "it says '%s'" % found[0].text)
			found[0].pressed.emit()
			for i in 6: await process_frame
			check(C.page.kind == "legacy" and C.prog_tab == case[0] and _lit() == "Armory" and _focused() == "Armory", tag + "it opens Armory (%s, %s, %s)" % [C.prog_tab, _lit(), _focused()])
			check(_words().has(case[2]), tag + "%s is on the page" % case[2])


func _exits() -> void:
	_veteran_profile(true)
	for tab in ["mastery", "favour", "heat"]:
		await _open(tab)
		for ask in _asks("lineage").filter(func(b): return b.get_meta("press_arg", "") == "vex"): ask.pressed.emit()
		for i in 4: await process_frame
		check(C.page.kind == "lineage" and C.page.data.id == "vex", "%s: View lineage tree opens Vex's tree" % tab)
		ui.esc_back()
		for i in 4: await process_frame
		check(C.page.kind == "legacy" and _lit() == "Doctrine" and _focused() == "Doctrine", "%s: and Back returns to Doctrine, focus and all (%s)" % [tab, _focused()])
	for ask in _tabs().filter(func(b): return b.text == "Triumphs"): ask.pressed.emit()
	for i in 4: await process_frame
	check(C.prog_tab == "fallen", "a tab press opens its pillar")
	for ask in _shown("Button").filter(func(b): return b.text == "Full Career Archive"): ask.pressed.emit()
	for i in 4: await process_frame
	var archive: Node = story._career.get_ref() if story._career != null else null
	check(archive != null, "Full Career Archive opens the Career screen")
	if archive != null: archive.queue_free()
	var next := func(): return _shown("Button").filter(func(b): return b.text == "Prepare Next Run")
	ui._end_return = true
	await _open("variants")
	check(next.call().is_empty(), "no next run is offered on the way back to the debrief")
	ui._end_return = false
	await _open("fallen")
	check(next.call().size() == 1, "Prepare Next Run is offered once")
	for ask in next.call(): ask.pressed.emit()
	for i in 4: await process_frame
	check(C.page.kind == "admiral", "and it opens the new run desk (%s)" % C.page.kind)
