extends SceneTree
## Issue 4805 (Pack 2 F1b, picks FR-A and FR-B): the Shipyard's plan bay on Dry Dock, with a card pinned to each gun's mounts.
##   CARDS    the 26 guns of tables.json and every gun of every hull, both forms, five scales: the shield-pierce picture stands on a gun
##            that pierces and on no other, the words are the name, NxN and the hexes, nothing overlaps or is cut, 17 px, 4.5 to 1
##   MOUNT    Dry Dock, Broker and Market ten times over: one diagram, no node left behind, and the gantry asleep under the plan
##   TOGGLE   3D view by a real click and a real key: the gantry, the bench and the gun rows come back, a redraw keeps it, a new run does
##            not, and the run, the profile and the save never hear of it. A narrow window has no plan and no button.
##   PREVIEW  the Mark and a refit put the rules' new NxN on the cards of the guns they change, in the good tone, and leave no trace
##   HOVER    the pointer and Tab expand one pin in place without moving its hit area
##   CAPTURE  the PC capture's own reader (shipyard_r6_shots.gd) finds every gun that is on the screen, on the plan, in 3D view and on
##            Broker, and pointing at it opens that gun's hover, with Swivel Arc Mounts too
##   SHIPS    all 52 hulls: a picked ship has its own guns and mounts in the same frame, where they stay, also while a picture is drawn
##   LAYOUT   every hull a player can own, at ten windows with its model's mounts and at two with none: no card, leader, button, damage pill or fleet strip meets another
##   BENCH    the compare overlay on Broker, a docked tip, the damage pill and Full specs beside the plan
##   LOG      no engine or script errors, and nothing above touched the run, the profile, the save, the RNG or the ids
## Picture (a screen is needed): add -- --proof FILE.png for Dry Dock with Ashen Vigil at 1920 x 1080.

const CheckGuard := preload("res://tools/ci/check_guard.gd")
const Feed := preload("res://scenes/battle/test/deck_feed_check.gd")
const Pins := preload("res://ui/campaign/test/yard_pins_check.gd")   # MODELS: every installed model's gun points, read off the models
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Portrait := preload("res://ui/campaign/shipyard_portrait.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const Diagram := preload("res://ui/theme/shipyard_diagram.gd")
const Card := preload("res://ui/theme/t3/t3_weapon_card.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Derive := preload("res://rules/derive.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const Shots := preload("res://ui/campaign/shipyard_r6_shots.gd")

const FULL_HD := [Vector2i(1920, 1080), 1.0]
const VIEWS := [FULL_HD, [Vector2i(1920, 1080), 1.15], [Vector2i(1920, 1080), 1.3], [Vector2i(1920, 1017), 1.3], [Vector2i(1920, 1200), 1.3],
	[Vector2i(1280, 720), 1.0], [Vector2i(1280, 720), 1.3], [Vector2i(1280, 1024), 1.0], [Vector2i(2560, 1440), 1.0], [Vector2i(3840, 2160), 1.3]]
const NARROW := [[Vector2i(1024, 768), 1.3], [Vector2i(1280, 1024), 1.3]]
const PIXELS := Vector2i(1024, 512)
const OFF := Vector2(2, 2)

var C := Campaign.new()
var ui: CampaignUI
var sy := SYTheme.new()
var sink := Feed.ErrorSink.new()
var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json")).tables
var fails := 0
var faults: Array[String] = []
var checked := 0
var done := []   # sections that ran to their end
var item_ms := Time.get_ticks_msec()
var kept := ""   # the run, the profile and the save as the last _start() left them


func _init() -> void:
	CheckGuard.arm(self, "yard_plan_bay_check")
	OS.add_logger(sink)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checked += 1
	if not ok: faults.append(what)


func item(id: String) -> void:
	check(_snapshot() == kept, "it changed the run, the profile, the save, the RNG or the ids")
	done.append(id)
	fails += int(not faults.is_empty())
	print("%s %s (%d checks, %.1f s)%s" % ["PASS" if faults.is_empty() else "FAIL", id, checked, (Time.get_ticks_msec() - item_ms) / 1000.0,
		"" if faults.is_empty() else ": %d faults, first: %s" % [faults.size(), "; ".join(faults.slice(0, 4))]])
	faults.clear()
	checked = 0
	item_ms = Time.get_ticks_msec()


func _run() -> void:
	root.notification(Node.NOTIFICATION_VP_MOUSE_ENTER)
	check(C.load_tables() == "", "the campaign's tables load")
	C.fixed_clock = true
	_start(["warden", "ascendant", "cathedral"])
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	var args := OS.get_cmdline_user_args()
	if "--proof" in args:
		await _proof(args[args.find("--proof") + 1])
		quit(0)
		return
	_cards()
	await _mount()
	await _toggle()
	await _preview()
	await _hover()
	await _bench()
	await _capture()
	await _ships_and_layout()
	check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	item("LOG")
	if done != ["CARDS", "MOUNT", "TOGGLE", "PREVIEW", "HOVER", "BENCH", "CAPTURE", "SHIPS", "LAYOUT", "LOG"]:
		fails += 1
		print("FAIL: not every section ran to its end: %s" % [done])
	UiScale.set_player(1.0)
	ui.queue_free()
	await frames(2)
	preload("res://render/static_caches.gd").clear_all()
	print("Yard plan bay 4805: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- the yard, and how it is read

## A damaged Vigil flagship and these ships, with refits in the hold to try on.
func _start(hulls: Array) -> void:
	C.seed_rng(4805)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 900
	C.RUN["cpCap"] = 60
	C.RUN["inventory"] = ["crystal", "prow"]
	var flag: Dictionary = C.flagshipOf()
	flag["name"] = "Ashen Vigil"
	flag["hp"] = 94.0
	flag["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
	for tpl: String in hulls: C.RUN["fleet"].append(C.newShip(tpl))
	C.modal_d = null
	C.shipyardScreen({"id": "SY-4805", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}})
	kept = _snapshot()


func _snapshot() -> String:
	return JSON.stringify(C.RUN) + JSON.stringify(C.META) + C.save_text() + "|%s|%s" % [C.rng.rng_s, C.UID]


func frames(n: int) -> void:
	for i in n: await process_frame


func _yard() -> Yard:
	return ui.page_box.get_children().filter(func(n: Node) -> bool: return n is Yard and not n.is_queued_for_deletion())[0]


func _view(view: Array) -> Yard:
	root.size = view[0]
	UiScale.set_player(view[1])
	ui._rescale()
	ui.render()
	await frames(5)
	return _yard()


## Everything of this kind that is really on the page, wherever it hangs.
func _live(under: Node, kind: Callable) -> Array:
	return under.find_children("*", "", true, false).filter(func(n: Node) -> bool: return kind.call(n) and not n.is_queued_for_deletion())


func _diagrams() -> Array: return _live(ui, func(n: Node) -> bool: return n is Diagram)
func _cards_of(yard: Yard) -> Array: return _live(yard._plan_bay, func(n: Node) -> bool: return n is Card)


func _button(act: String, arg: String) -> Button:
	return _live(_yard(), func(n: Node) -> bool: return n is Button and n.get_meta("press_act", "") == act and n.get_meta("press_arg", "") == arg)[0]


func _pick(uid: String) -> void:
	_live(_yard(), func(n: Node) -> bool: return n is Button and n.get_meta("yard_ship", "") == uid)[0].pressed.emit()


func _point(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)
	Input.flush_buffered_events()


func _click(control: Control) -> void:
	_point(control.get_global_rect().get_center())
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = control.get_global_rect().get_center()
		event.global_position = event.position
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = down
		Input.parse_input_event(event)
	Input.flush_buffered_events()


## Where the ship, the leaders and the cards are on the screen.
func _stands() -> Array:
	return [_ship_box(_yard()), _yard()._plan_field.global_position, _yard()._plan_lay] + _cards_of(_yard()).map(func(card: Control) -> Rect2: return card.get_global_rect())


## The words a player can read on a card, joined.
func _words(items: Array, role := "") -> String:
	return " ".join(items.filter(func(it: Dictionary) -> bool: return it.kind == "word" and role in ["", it.role]).map(func(it: Dictionary) -> String: return it.t))


## The plan is up and the gantry sleeps under it, or the other way round. One diagram either way.
func _form(plan: bool, what: String) -> void:
	var yard := _yard()
	var vp: SubViewport = yard._podium._vp
	check(_diagrams().size() == 1 and _diagrams()[0] == yard.diagram, "%s: %d diagrams" % [what, _diagrams().size()])
	check(yard._plan_bay.is_visible_in_tree() == plan and yard.diagram.bay == plan, what + ": the plan bay is %s" % ("not up" if plan else "still up"))
	check(yard._plan_bay.is_ancestor_of(yard.diagram) == plan and yard._bench_well.is_ancestor_of(yard.diagram) != plan and yard.diagram.is_visible_in_tree(), what + ": the diagram stands in the wrong place")
	var awake := yard._active_tab == "drydock" and not plan
	check(vp.render_target_update_mode == (SubViewport.UPDATE_WHEN_VISIBLE if awake else SubViewport.UPDATE_DISABLED) and yard._podium.is_visible_in_tree() == awake
		and (awake or not yard._podium.is_processing()), "%s: the gantry is %s" % [what, "asleep" if awake else "awake (update mode %d, %s)" % [vp.render_target_update_mode, "shown" if yard._podium.is_visible_in_tree() else "hidden"]])
	var guns: int = C.derive(yard.selected)["weapons"].size()
	var rows := _live(yard._live_stats, func(n: Node) -> bool: return n.has_meta("yard_weapon_row") and n.is_visible_in_tree())
	check(_cards_of(yard).filter(func(card: Control) -> bool: return card.is_visible_in_tree()).size() == (guns if plan else 0) and rows.size() == (0 if plan else guns), "%s: %d cards and %d rows for %d guns" % [what, _cards_of(yard).size(), rows.size(), guns])
	check(yard._row_by_weapon.size() == guns and range(guns).all(func(i: int) -> bool: return (yard._row_by_weapon[i] is Card) == plan and yard._row_by_weapon[i].get_meta("yard_weapon_row", -1) == i and yard._row_by_weapon[i].is_visible_in_tree()), what + ": a gun's control is not on this screen")


# ---------------------------------------------------------------- CARDS

func _cards() -> void:
	var guns := {}
	var d: Dictionary = C.derive(C.newShip("cathedral"))
	for id: String in raw.W:
		guns["table " + id] = [id, SYTheme.weapon_summary(C, d, Derive.mk_weapon(id, "F", {}, sy.rules().WPN), sy.rules())]
	check(guns.size() == 26, "%d guns in tables.json" % guns.size())
	for tpl: String in C.HULLS:
		var ship: Dictionary = C.derive(C.newShip(tpl))
		for w: Dictionary in ship["weapons"]:
			var gun := SYTheme.weapon_summary(C, ship, w, sy.rules())
			guns["%s %s %s %s" % [w["id"], gun.name, gun.dmg, gun.range]] = [w["id"], gun, w.get("pierce")]   # a faction or a refit can add some
	var piercing := 0
	for key: String in guns:
		var share = guns[key][2] if guns[key].size() > 2 else raw.W[guns[key][0]].get("pierce")   # nothing, 0, or the bits of a share such as 0.6
		var pierces: bool = share != null and str(share) not in ["0", "0.0"]
		piercing += int(pierces and key.begins_with("table"))
		for form: String in ["full", "short"]:
			for k: float in [0.6, 0.9, 1.0, 1.3, 2.2]:
				_card(guns[key][1].merged({"pin": form}), pierces, form, k, "%s, %s at %.1f" % [key, form, k])
	check(piercing >= 5 and piercing <= 20, "%d of the 26 guns pierce shields" % piercing)
	# FR-B's own pair. Both are lances to the rules and wear the same icon; the ion one says Ion cannon in the game.
	for pair: Array in [["lance", "Oath lance", 1], ["ion", "Ion cannon", 0]]:
		var gun: Array = guns.values().filter(func(row: Array) -> bool: return row[0] == pair[0] and row[1].name == pair[1])
		check(raw.W[pair[0]].k == "lance" and gun.size() >= 1 and gun.all(func(row: Array) -> bool: return Card.layout(row[1].merged({"pin": "full"}), 1.0, false, 0.0).items.filter(func(it: Dictionary) -> bool: return it.kind == "art").size() == pair[2]),
			"%s has %s shield-pierce picture" % [pair[1], "no" if pair[2] else "a"])
	# The forms the battle and the yard's hover draw have no such picture: Q6 and Q7B stand as they were.
	for row: Array in guns.values():
		for wide in [false, true]:
			check(not Card.layout(row[1], 1.0, wide, 392.0).items.any(func(it: Dictionary) -> bool: return it.kind == "art"), row[1].name + " wears the picture on its hover")
	kept = _snapshot()   # making those ships took ids
	check(sy.badge_icon("shield_pierce") != null and sy.badge_icon("shield_pierce").get_width() > 0, "the shield-pierce picture loads")
	item("CARDS")


func _card(gun: Dictionary, pierces: bool, form: String, k: float, what: String) -> void:
	var art := Card.layout(gun, k, false, 0.0)
	var items: Array = art.items
	check(art.size == Vector2(roundi(296 * k), roundi((112 if form == "full" else 52) * k)), "%s: %s" % [what, art.size])
	var pics := items.filter(func(it: Dictionary) -> bool: return it.kind == "art")
	check(pics.size() == int(pierces), "%s: %d shield-pierce pictures" % [what, pics.size()])
	var hexes := items.filter(func(it: Dictionary) -> bool: return it.kind == "hex")
	check(hexes.size() == (maxi(7, gun.range) if form == "full" else 0), "%s: %d hexes" % [what, hexes.size()])
	if pierces and not pics.is_empty():
		var pic: Rect2 = pics[0].r
		check(absf(pic.size.x - 30.0 * k) < 0.1 and pic.size.x == pic.size.y, "%s: the picture is %s" % [what, pic.size])
		if form == "full":
			var last: Rect2 = hexes[-1].r
			check(pic.position.x >= last.end.x and pic.position.x - last.end.x < 12.0 * k and absf(pic.get_center().y - last.get_center().y) < 1.0, what + ": the picture is not right after the last hex")
	# Its words: the name, NxN and the hexes' numbers.
	check(_words(items, "name") == gun.name.to_upper() and _words(items, "shots") == "%dx%s" % [gun.shots, gun.dmg]
		and _words(items, "hex") == (" ".join(range(1, hexes.size() + 1).map(str))) and _words(items).length() == " ".join([_words(items, "name"), _words(items, "shots"), _words(items, "hex")]).strip_edges().length(),
		"%s: it says '%s'" % [what, _words(items)])
	var box := Rect2(Vector2.ZERO, art.size)
	var solid := []
	for it: Dictionary in items:
		check(it.r.has_area() and box.encloses(it.r), "%s: its %s leaves the card" % [what, it.kind])
		if it.kind == "word":
			check(it.fs >= 17.0 and it.font.get_string_size(it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, T3.px(it.fs, k)).x <= it.r.size.x + 0.1, "%s: '%s' is small or cut" % [what, it.t])
			for tone: StringName in [&"warn", &"good", &"bad"] if it.role == "shots" else [&"warn"]:
				var on: Color = T3.colour(tone) if it.role == "shots" else it.on
				check(T3.contrast(it.col, on) >= 4.5, "%s: '%s' reads %.1f to 1" % [what, it.t, T3.contrast(it.col, on)])
			if it.role != "name" and it.role != "shots": continue   # a hex's figure stands in its hex
			if it.role == "shots": continue                          # and the volley in its plate
		for other: Dictionary in solid:
			check(not it.r.grow(-0.5).intersects(other.r.grow(-0.5)), "%s: its %s is over its %s" % [what, it.kind, other.kind])
		solid.append(it)


# ---------------------------------------------------------------- MOUNT, TOGGLE, PREVIEW, HOVER and BENCH

func _mount() -> void:
	# The first frame of a new page already stands where the page settles, with a short strip and with one that needs its pager.
	var pager := {}
	var extras := ["warden", "ascendant", "cathedral"]
	# Two compact cards fit under the order rail at Larger text. Three or more need the pager.
	_start([])
	C.RUN.fleet.resize(2)
	C.shipyardScreen(C.yard_node)
	await _view([Vector2i(1920, 1080), 1.3])
	pager[_yard()._pager_plate.is_visible_in_tree()] = true
	for more: Array in [[], extras + ["harrow", "penitent", "reliquary", "warden", "warden"], extras]:
		_start(more)
		for view: Array in [FULL_HD, [Vector2i(1920, 1080), 1.3], [Vector2i(1280, 720), 1.0]]:
			await _view(view)
			ui.render()
			await process_frame
			var first := _stands()
			await frames(8)
			if _yard()._fleet_scroll is Yard.FleetCardStrip:
				pager[_yard()._pager_plate.is_visible_in_tree()] = true
			else:
				check(_yard()._pager_plate == null and _yard()._fleet_scroll.get_global_rect().end.x <= _yard()._plan_bay.global_position.x,
					"%s: the column clears the plan without a pager" % [view])
			check(first == _stands(), "%s, %d ships: the plan opens at %s and settles at %s" % [view, C.RUN["fleet"].size(), first, _stands()])
			for ship: Dictionary in [C.RUN["fleet"][1], C.RUN["fleet"][0]]:   # another ship, and back
				_yard()._select(ship, false)
				await frames(3)
			check(first == _stands(), "%s, %d ships: the plan opens at %s and stands at %s after another ship was looked at" % [view, C.RUN["fleet"].size(), first, _stands()])
	check(pager.size() == 2, "the strip was never seen both with its pager and without")
	var yard: Yard = await _view(FULL_HD)
	_form(true, "Dry Dock opens")
	var diagram := yard.diagram
	yard._set_tab("broker")
	yard._set_tab("drydock")
	await frames(2)
	var nodes := _live(ui, func(_n: Node) -> bool: return true).size()
	var at := _stands()
	for i in 10:
		for tab in ["broker", "drydock"]:
			yard._set_tab(tab)
			_form(tab == "drydock", "round %d, %s" % [i, tab])
			check(yard.diagram == diagram, "round %d, %s: another diagram took its place" % [i, tab])
			await process_frame
	await frames(2)
	check(_live(ui, func(_n: Node) -> bool: return true).size() == nodes, "ten rounds left %d nodes where there were %d" % [_live(ui, func(_n: Node) -> bool: return true).size(), nodes])
	check(_stands() == at, "ten rounds moved the plan from %s to %s" % [at, _stands()])
	var frame := yard._plan_bay.get_theme_stylebox("panel")
	check(frame is StyleBoxTexture and yard._plan_bay.get_meta("t3_style", "") == yard.sy_theme.bench_box(yard.k, 1.0, 1.0).get_meta("t3_style", "") and yard._bench_well.get_meta("t3_style", "") != yard._plan_bay.get_meta("t3_style", ""), "the plan bay does not wear the yard's one Identity frame")
	item("MOUNT")


func _toggle() -> void:
	var yard: Yard = await _view(FULL_HD)
	check(yard._bay3d.is_visible_in_tree() and yard._bay3d.text == "3D view" and yard._bay3d.get_theme_font_size("font_size") >= 17, "the 3D view button reads '%s'" % yard._bay3d.text)
	_click(yard._bay3d)
	await frames(3)
	_form(false, "3D view on")
	yard = await _view(FULL_HD)
	_form(false, "3D view on, after a redraw")
	yard._bay3d.grab_focus()
	_key(KEY_ENTER)
	await frames(3)
	_form(true, "3D view off again, by key")
	check(_snapshot() == kept and not kept.contains("bay3d"), "the run, the profile or the save heard of the 3D view")
	yard._bay3d.pressed.emit()
	yard._set_tab("broker")
	yard._set_tab("market")
	await frames(3)
	check(yard._active_tab == "drydock" and yard._stage.visible, "legacy market target opens Dry Dock")
	_form(false, "3D view stays on through legacy redirect")
	_start(["warden", "ascendant", "cathedral"])   # the same seed, so the same run again
	yard = await _view(FULL_HD)
	_form(true, "a new run starts on the plan")
	for view: Array in NARROW:
		yard = await _view(view)
		_form(false, "a narrow window %s" % [view])
		check(not yard._bay3d.is_visible_in_tree(), "%s: a 3D view button with nothing behind it" % [view])
		yard._set_tab("broker")
		yard._set_tab("drydock")
		_form(false, "a narrow window %s after Broker" % [view])
	yard = await _view(FULL_HD)
	_form(true, "wide again")
	item("TOGGLE")


## What a card shows: its NxN and the tone of the plate under it.
func _shows(card: Control) -> Array:
	var plate: Array = card.art.items.filter(func(it: Dictionary) -> bool: return it.kind == "plate")
	return [_words(card.art.items, "shots"), plate[0].col]


func _preview() -> void:
	var yard: Yard = await _view(FULL_HD)
	var uid: String = yard.selected["uid"]
	var moved := {}
	for order: Array in [["upgradeMk", uid], ["equip", "0:" + uid]]:
		var button := yard._offers.hexes[yard.stock.mods.size()] if order[0] == "equip" else _button(order[0], order[1])
		var plan := PreviewOp.plan(C, "upgradeMk", uid, -1) if order[0] == "upgradeMk" else PreviewOp.plan(C, "refit", uid, 0)
		var was: Dictionary = C.derive(yard.selected)
		var now: Dictionary = C.derive(plan["ship"])
		var rest: Array = _cards_of(yard).map(_shows)
		var places: Array = _cards_of(yard).map(func(card: Control) -> Rect2: return card.get_global_rect())
		for round_ in 2:
			button.get_parent().mouse_entered.emit()
			await process_frame
			for i in was["weapons"].size():
				var card: Control = yard._row_by_weapon[i]
				var w: Dictionary = now["weapons"][i]
				var hit := C.numstr(snappedf(float(w["dmg"]) * SYTheme.weapon_dmg_mult(now, w), 0.1))
				var old: String = C.numstr(snappedf(float(was["weapons"][i]["dmg"]) * SYTheme.weapon_dmg_mult(was, was["weapons"][i]), 0.1))
				var changes := hit != old
				moved[order[0]] = moved.get(order[0], 0) + int(changes)
				check(_shows(card) == ["%dx%s" % [w["shots"], hit], T3.colour(&"good" if changes else &"warn")], "%s: gun %d says %s, the rules %dx%s" % [order[0], i, _shows(card), w["shots"], hit])
				check(card.has_meta("row_line_preview") == changes, "%s: gun %d is %smarked as a preview" % [order[0], i, "not " if changes else ""])
			check(_cards_of(yard).map(func(card: Control) -> Rect2: return card.get_global_rect()) == places, order[0] + ": a preview moved a card")
			if round_ == 0: button.get_parent().mouse_exited.emit()
			else: yard._set_tab("broker"); yard._set_tab("drydock")
			await process_frame
			check(_cards_of(yard).map(_shows) == rest and not yard._row_by_weapon.values().any(func(card: Control) -> bool: return card.has_meta("row_line_preview")), order[0] + ": the preview left its mark")
	check(moved.get("upgradeMk", 0) == 6 and moved.get("equip", 0) == 2, "Mk II should move all three guns and the focusing refit the lance alone, twice each: %s" % moved)
	item("PREVIEW")


func _hover() -> void:
	for view: Array in [FULL_HD, [Vector2i(1920, 1080), 1.3], [Vector2i(1280, 720), 1.0]]:
		var yard: Yard = await _view(view)
		yard._tips.manual = true
		for tab in [false, true]:
			for i: int in yard._row_by_weapon:
				var card: Control = yard._row_by_weapon[i]
				var what := "%s, gun %d by %s" % [view, i, "Tab" if tab else "pointer"]
				_point(OFF)
				yard._tips.advance(1.0)
				if tab:
					card.find_prev_valid_focus().grab_focus()
					_key(KEY_TAB)
				else:
					_point(card.get_global_rect().get_center())
				yard._tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
				var hover: Rect2 = yard._hover_card.get_global_rect()
				var gun: Dictionary = card.get_meta("weapon_summary", {})
				check(card.has_focus() == tab and yard._hover_card.visible and yard._hover_gun.visible and yard._hover_weapon_idx == i, what + ": no hover")
				check(yard._hover_gun.art == Card.layout(gun, yard.k, true, yard._hover_width_limit) and yard._hover_gun.art.items.any(func(it: Dictionary) -> bool: return it.kind == "bar"), what + ": not the wide card of this gun")
				check(Rect2(Vector2.ZERO, root.size).encloses(hover) and hover.encloses(card.get_global_rect()), "%s: the hover %s must replace its pin %s" % [what, hover, card.get_global_rect()])
				check(card.self_modulate.a == 0 and _cards_of(yard).all(func(c): return c == card or c.self_modulate.a == 1), what + ": only this pin yields")
				check(not hover.intersects(yard._inspector_panel.get_global_rect()), what + ": the hover covers the inspector")
				await frames(2)
				check(yard._hover_card.get_global_rect() == hover, what + ": the hover moved after it opened")
				if tab: card.release_focus()
		_point(OFF)
		yard._tips.advance(1.0)
		check(not yard._hover_card.visible, "%s: the hover stays when the pointer goes" % [view])
		check(_cards_of(yard).all(func(c): return c.self_modulate.a == 1), "all pins return")
	item("HOVER")


func _bench() -> void:
	var yard: Yard = await _view(FULL_HD)
	# The compare overlay is drawn on the same diagram, on Broker's bench, and is gone when the plan comes back.
	yard._set_tab("broker")
	await frames(2)
	var buy := _button("buyHull", "warden")
	buy.get_meta("offer_card", buy).mouse_entered.emit()
	check(yard.diagram.has_proposal() and yard.diagram.get_delta_geometry().get("compare", false) and yard._bench_well.is_ancestor_of(yard.diagram), "Broker's compare is not on the bench's diagram")
	yard._set_tab("drydock")
	await frames(2)
	check(not yard.diagram.has_proposal(), "Broker's compare came along to the plan")
	_form(true, "after a compare")
	# The damage pill keeps to the corner the cards leave clear.
	var pill: Control = yard._damage_pill
	check(_live(yard, func(n: Node) -> bool: return n.name == "DamagePill").size() == 1 and yard._plan_bay.is_ancestor_of(pill) and pill.tooltip_text.contains("Ashen Vigil") and _fault(yard) == "", "the damage pill: " + _fault(yard))
	# A docked tip opens at the top of the bay. The cards make room, and take it back.
	var rest: Array = _cards_of(yard).map(func(card: Control) -> Rect2: return card.get_global_rect())
	var tip := ColorRect.new()
	tip.custom_minimum_size = Vector2(520, 96)
	yard.tip_dock.add_child(tip)
	yard.tip_dock.show()
	await frames(3)
	check(not _cards_of(yard).any(func(card: Control) -> bool: return card.get_global_rect().intersects(tip.get_global_rect())) and _fault(yard) == "", "a docked tip covers a card (%s)" % _fault(yard))
	check(not tip.get_global_rect().intersects(yard._bay3d.get_global_rect()), "a docked tip covers the 3D view button")
	_point(yard.tip_dock.get_global_rect().position + Vector2(12, 12))
	var beside := root.gui_get_hovered_control()
	_point(tip.get_global_rect().get_center())
	check(beside != yard.tip_dock and root.gui_get_hovered_control() == tip, "the empty room beside a docked tip takes the pointer (%s), or the tip does not" % beside)
	_point(OFF)
	yard.tip_dock.hide()
	tip.free()
	await frames(3)
	check(_cards_of(yard).map(func(card: Control) -> Rect2: return card.get_global_rect()) == rest, "the cards do not come back after a tip")
	# Full specs opens under the header and moves no order.
	var orders: Array = [_button("repair", yard.selected["uid"]), _button("upgradeMk", yard.selected["uid"]), yard._full_specs_btn]
	var at: Array = orders.map(func(b: Control) -> Rect2: return b.get_global_rect())
	check(not yard._arm_well.is_visible_in_tree(), "the gun list is up beside the cards")
	yard._full_specs_btn.pressed.emit()
	await frames(30)
	check(yard._full_specs_box.is_visible_in_tree() and yard._full_specs_box.get_global_rect().position.y >= yard._full_specs_btn.get_global_rect().end.y and orders.map(func(b: Control) -> Rect2: return b.get_global_rect()) == at, "Full specs did not open under the header, or moved the orders")
	yard._full_specs_btn.pressed.emit()
	await frames(30)
	check(not yard._arm_well.is_visible_in_tree() and orders.map(func(b: Control) -> Rect2: return b.get_global_rect()) == at, "Full specs did not close")
	item("BENCH")


## The packed capture hovers the first gun of a Bastion, then its Fore gun with Swivel Arc Mounts fitted.
func _capture() -> void:
	_start(["cathedral"])
	var ship: Dictionary = C.RUN["fleet"][-1]
	for refit: String in ["", "chaser"]:
		ship["mods"] = [] if refit == "" else [refit]
		kept = _snapshot()
		var yard: Yard = await _view(FULL_HD)
		yard._select(ship, false)
		await frames(3)
		yard._tips.manual = true
		var guns: Array = C.derive(ship)["weapons"]
		var swivels := 0
		for form: String in ["the plan", "3D view", "Broker"]:
			if form == "3D view": yard._bay3d.pressed.emit()
			if form == "Broker": yard._set_tab("broker")
			await frames(3)
			check(yard._plan_on == (form == "the plan"), form + ": the wrong form is up")
			var rows := Shots._find_weapon_rows(yard)
			check(rows.size() == guns.size() and rows.size() == yard._row_by_weapon.size(), "%s: the capture finds %d of %d guns" % [form, rows.size(), guns.size()])
			for i in rows.size():
				var what := "%s%s, gun %d" % [form, "" if refit == "" else " with " + refit, i]
				var info: Dictionary = rows[i].get_meta("weapon_summary", {})
				check(rows[i] == yard._row_by_weapon[i] and rows[i].is_visible_in_tree() and rows[i].get_global_rect().has_area() and info["name"] == guns[i]["n"], what + ": it is not the gun on the screen")
				if form == "Broker": continue   # no capture points at the bench there
				_point(OFF)
				yard._tips.advance(1.0)
				_point(rows[i].get_global_rect().get_center())
				yard._tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
				var words := " ".join(_live(yard._hover_card, func(n: Node) -> bool: return n is Label).map(func(n: Label) -> String: return n.text))
				check(yard._hover_card.is_visible_in_tree() and yard._hover_weapon_idx == i and words.contains(str(guns[i]["n"])), "%s: pointing at it opens gun %d (%s)" % [what, yard._hover_weapon_idx, words.left(60)])
				if guns[i]["arc"] == "F" and info["swivel"]:
					swivels += 1
					check(words.contains("damage outside the normal"), what + ": its hover has no swivel line")
			_point(OFF)
			yard._tips.advance(1.0)
		check(swivels == (0 if refit == "" else 2), "%d swivelled Fore guns with '%s'" % [swivels, refit])
		yard._set_tab("drydock")
		yard._bay3d.pressed.emit()
	item("CAPTURE")


# ---------------------------------------------------------------- SHIPS and LAYOUT

## Where the ship's picture is really drawn on the screen.
func _ship_box(yard: Yard) -> Rect2:
	var geo := yard.diagram.get_diagram_geometry()
	return Rect2(yard.diagram.global_position + geo["center"] - geo["ship_draw_size"] * 0.5, geo["ship_draw_size"])


## The thin boxes a leader is made of, on the screen.
func _parts(line: PackedVector2Array, from: Vector2) -> Array:
	return range(line.size() - 1).map(func(i: int) -> Rect2: return Rect2(from + line[i], line[i + 1] - line[i]).abs().grow(0.4))


## The first thing wrong with the plan as it stands on the screen, or "".
func _fault(yard: Yard) -> String:
	var ship := _ship_box(yard)
	var from := yard._plan_field.global_position
	var bay := yard._plan_field.get_global_rect()
	var things := {"the 3D view button": yard._bay3d.get_global_rect(), "the fleet": yard._fleet_scroll.get_global_rect()}
	if is_instance_valid(yard._damage_pill): things["the damage pill"] = yard._damage_pill.get_global_rect()
	if yard._pager_plate and yard._pager_plate.is_visible_in_tree(): things["the pager"] = yard._pager_plate.get_global_rect()
	if not yard._stage.get_global_rect().grow(1.0).encloses(bay): return "the plan leaves the bay"
	if not yard._plan_bay.get_global_rect().grow(-4.0 * yard.k).encloses(yard._bay3d.get_global_rect()): return "the 3D view button leaves the bay's frame"
	var cards := {}
	for i: int in yard._row_by_weapon: cards["card %d" % i] = yard._row_by_weapon[i].get_global_rect()
	things.merge(cards)
	for a: String in cards:
		if not bay.encloses(cards[a]): return a + " leaves the plan"
		if cards[a].intersects(ship): return a + " meets the ship"
		for b: String in things:
			if a != b and cards[a].intersects(things[b]): return "%s meets %s" % [a, b]
	if yard._plan_lay.size() != cards.size(): return "%d leaders for %d cards" % [yard._plan_lay.size(), cards.size()]
	for row: Dictionary in yard._plan_lay:
		var own := "card %d" % row["slot"]
		if not cards[own].grow(1.0).has_point(from + row["leader"][0]): return "a leader does not start on " + own
		for part: Rect2 in _parts(row["leader"], from):
			for b: String in things:
				if b != own and part.intersects(things[b]): return "the leader of %s meets %s" % [own, b]
	return ""


## Every hull as a ship of the fleet, picked one after another. Its cards and mounts are its own in the very frame of the pick.
func _ships_and_layout() -> void:
	var hulls: Array = C.HULLS.keys()
	_start(hulls)
	Portrait.clear_static()
	var mounts := {}
	var fleet: Array = C.RUN["fleet"].slice(-hulls.size())
	var guns := {}
	for ship: Dictionary in fleet:
		ship["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
		ship["hp"] = 10.0
		guns[ship["uid"]] = C.derive(ship)["weapons"]
		var code: String = Portrait._resolve_code(C, ship)["code"]
		var points: Dictionary = Pins.MODELS.get(ship["tpl"], Pins.MODELS.get(code, {}))
		var pins := {}
		for label: String in points:
			var i := label.to_int()
			if i < guns[ship["uid"]].size() and label.begins_with("%d_%s_" % [i, guns[ship["uid"]][i]["id"]]):
				pins[i] = points[label].map(func(p: Array) -> Vector2: return Vector2(p[0], p[1]))
		if not pins.is_empty(): mounts[Portrait.cache_key("topdown", ship["tpl"], code, PIXELS)] = [ship["uid"], pins]
	var all: Array = C.RUN["fleet"]
	var by_uid := {}
	for key: String in mounts: by_uid[mounts[key][0]] = mounts[key][1]
	check(fleet.size() == 52 and by_uid.size() >= 40, "%d hulls, %d of them with the mounts of a model" % [fleet.size(), by_uid.size()])
	kept = _snapshot()
	var bad := {}
	var n := 0
	var bosses := 0
	for view: Array in VIEWS + [FULL_HD, [Vector2i(1920, 1080), 1.3]]:
		var outline := n >= VIEWS.size() * 40   # the last two are for a hull with no model, whose pins stand on its outline
		_give(mounts if not outline else {})
		var yard: Yard = await _view(view)
		for i in fleet.size():
			var ship: Dictionary = fleet[i]
			if view != FULL_HD:   # the same plan, without a new strip and new offers for every ship
				yard.selected = ship
				yard._build_inspector()
			else:
				if i % 6 == 0:   # six in the strip at a time, and four at the end
					C.RUN["fleet"] = fleet.slice(i, i + 6)
					yard._select(fleet[i + 1], false)
					await frames(2)
				yard._select(ship, false)
			var what: String = "%s %s%s" % [ship["tpl"], view, " outline" if outline else ""]
			_own(yard, guns[ship["uid"]], {} if outline else by_uid.get(ship["uid"], {}), what)
			if view == FULL_HD:
				await process_frame   # the pick is drawn
				var first := _stands()
				await frames(2)
				check(first == _stands(), what + ": the ship or a card jumped after the first frame")
			if C.jt(C.HULLS[ship["tpl"]].get("boss")) and ship["tpl"] != "ascendant": bosses += 1; continue   # no player owns one of these
			n += 1
			var fault := _fault(yard)
			if fault != "": bad[what] = fault
		C.RUN["fleet"] = all
	_give(mounts)
	await _while_drawing(fleet, guns, by_uid)
	item("SHIPS")
	check(bosses > 0 and n == 52 * (VIEWS.size() + 2) - bosses and bad.is_empty(), "%d of %d layouts are not clear: %s" % [bad.size(), n, str(bad).left(700)])
	item("LAYOUT")


## What the pictures of the real models give: every mount of these hulls, and no picture drawn yet.
func _give(mounts: Dictionary) -> void:
	Portrait.clear_static()
	for key: String in mounts: Portrait._pins[key] = mounts[key][1].duplicate(true)


## The cards on the screen are this ship's guns and no other's, with a leader to each of its mounts on the picture.
func _own(yard: Yard, own: Array, pins: Dictionary, what: String) -> void:
	var cards := _cards_of(yard)
	check(cards.size() == own.size() and _diagrams().size() == 1 and yard.diagram.get_diagram_geometry()["weapons"].size() == own.size(), "%s: %d cards and %d diagrams for %d guns" % [what, cards.size(), _diagrams().size(), own.size()])
	var ship := _ship_box(yard)
	for i in mini(own.size(), yard._plan_lay.size()):
		check(_words(yard._row_by_weapon[i].art.items, "name") == str(own[i]["n"]).to_upper(), "%s: card %d is of another gun" % [what, i])
		var at: Array = Array(yard._plan_lay[i]["pins"]).map(func(p: Vector2) -> Vector2: return (yard._plan_field.global_position + p - ship.position) / ship.size)
		if pins.has(i):
			check(at.size() == pins[i].size() and at.all(func(p: Vector2) -> bool: return pins[i].any(func(q: Vector2) -> bool: return p.distance_to(q) < 0.004)), "%s: gun %d is pinned at %s, its mounts are %s" % [what, i, at, pins[i]])
		else:
			check(at.size() == 1 and Rect2(0, 0, 1, 1).has_point(at[0]), "%s: gun %d has no mount and %d pins" % [what, i, at.size()])


## A picture that is still being drawn when the next ship is picked: the next ship keeps its own cards, and the late picture is not put on it.
func _while_drawing(fleet: Array, guns: Dictionary, mounts: Dictionary) -> void:
	var yard: Yard = await _view(FULL_HD)
	var slow: Dictionary = fleet.filter(func(s: Dictionary) -> bool: return s["tpl"] == "penitent")[0]
	var next: Dictionary = fleet.filter(func(s: Dictionary) -> bool: return s["tpl"] == "cathedral")[0]
	_pick(next["uid"])
	var code: String = Portrait._resolve_code(C, slow)["code"]
	var vp := SubViewport.new()
	root.add_child(vp)
	yard._topdown_portraits.clear()
	Portrait._schedule_snapshot(Portrait.cache_key("topdown", slow["tpl"], code, PIXELS), vp, {"code": code, "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false, "pins": {}})
	var targets: Array = Portrait._pending_snapshots[-1]["targets"]
	_pick(slow["uid"])
	_own(yard, guns[slow["uid"]], mounts[slow["uid"]], "a ship whose picture is still being drawn")
	check(yard.diagram._ship_tex == vp.get_texture() and targets.size() == 1, "the plan does not wait for the picture")
	_pick(next["uid"])
	_own(yard, guns[next["uid"]], mounts[next["uid"]], "the next ship")
	var late := ImageTexture.create_from_image(Image.create_empty(8, 4, false, Image.FORMAT_RGBA8))
	Portrait._apply_snapshot_targets(targets, vp.get_texture(), late)
	check(yard.diagram._ship_tex != late and yard.diagram._ship_tex != vp.get_texture(), "the last ship's picture landed on this one")
	Portrait._pending_snapshots.clear()
	vp.free()


func _proof(path: String) -> void:
	await _view(FULL_HD)
	_point(OFF)
	await create_timer(3.0).timeout
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	print("proof %s: %s" % [path, "saved" if Picture.save_png(root.get_texture().get_image(), path, Picture.capture_stage()) == OK else "FAIL not saved"])
