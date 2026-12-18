extends SceneTree
## Issue 4073 (Ryan's Playtest 4, Dec 17 2026: he could not find how to fire in planning without calling a shot): headless
## check for the battle planning fire UX.
##   1. Target Card Fire button: it shows only while the pinned ship is aimed, with the commit's verb (FIRE, FIRE 2 GUNS,
##      MOVE AND FIRE, TURN AND FIRE, BURN AND FIRE) and its Enter keycap on the deck's ember go button, under every other row,
##      inside the card, with no overlap, the 17 px floor and 4.5:1 at UI scale 0.9 to 1.3; a press sends the battle's
##      "confirm"; a friendly or un-aimed card has none. The quiet called-shot cue shows while no section is called (none
##      once one is) and PROW / MID / ENG stay clickable. The pinned card still fits the screen beside the deck.
##   2. The deck's commit names its own verb with its Enter keycap (MOVE HERE, TURN HERE, FIRE THE <GUN>, FIRE 2 GUNS,
##      MOVE AND FIRE, TURN AND FIRE, BURN AND FIRE, RAM), never CONFIRM PLAN, on H8-1 and H8-5 at UI scales from 0.9 to 1.3.
##   3. The armed-gun prompt shows over an open plan on both decks with no overlap, its All guns key arms every gun again,
##      and it replaces the Teaching tips how-to.
##   4. Live battle.tscn: an un-aimed pinned enemy unpins on its second click; a Burn and fire target's card says BURN AND
##      FIRE; the armed prompt shows over a planned move without Teaching tips; a first click aims and pins with a Fire
##      button and no rules change; the second click on the aimed ship fires; the hover verbs and the Firing card tell the
##      truth.
## Run: godot --headless --path godot --script res://ui/battle/test/fire_ux_4073_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const Battle := preload("res://scenes/battle/battle.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0


func _init() -> void:
	Guard.arm(self, "fire_ux_4073_check")
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _frames(n := 3) -> void:
	for _i in n:
		await process_frame


static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _rect(it: Dictionary) -> Rect2:
	return Rect2(float(it.x), float(it.y), float(it.w), float(it.h))


static func _overlaps(items: Array) -> int:
	var n := 0
	for i in items.size():
		for j in range(i + 1, items.size()):
			if _rect(items[i]).grow(-1.0).intersects(_rect(items[j]).grow(-1.0)):
				n += 1
	return n


func _click(p: Vector2, pressed := true) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = p
	e.global_position = p
	e.pressed = pressed
	return e


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await process_frame
	check(Battle.TIPS[1][0] == "target" and str(Battle.TIPS[1][2]).contains("click it again, use Fire or press Enter"),
		"tip: the Firing card says a second click fires (%s)" % str(Battle.TIPS[1][2]))
	check(TargetCard.click_phrase("Aim") == "Click to aim" and TargetCard.click_phrase("Fire") == "Click again to fire"
		and TargetCard.click_phrase("Unpin") == "Click to unpin" and TargetCard.click_phrase("") == "",
		"hover: the readout says the click as an action (Click to aim, Click again to fire)")
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	await _check_card(h)
	await _check_card_on_screen(h)
	await _check_deck_verbs(h)
	await _check_armed_prompt(h)
	UiScale.set_player(1.0)
	h.queue_free()
	await _frames(2)
	await _check_live()
	StaticCaches.clear_all()
	print("%s: issue 4073 fire UX check: %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- 1. the Target Card's Fire button

func _secs() -> Array:
	return [{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 20, "max": 20},
		{"label": "MID", "fraction": 0.7, "lost": false, "hp": 21, "max": 30},
		{"label": "ENG", "fraction": 1.0, "lost": false, "hp": 18, "max": 18}]


func _card(fire := {}, can_call := true, sec := "", side := "enemy") -> Dictionary:
	return {"id": "e0", "name": "Hullbreaker Raider", "side": side, "cls": "Raider", "code": "C13s_23", "hunter": false,
		"hp": 26.0, "maxHp": 26.0, "sh": [9, 4, 2, 4], "shp": 9.0, "shMax": 9.0, "arm": 20, "ev": 10, "sections": _secs(),
		"damage_summary": "", "quad": 0, "routed": [],
		"called": ({"sec": sec, "secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": true}],
			"aim": 15, "crit": 15} if can_call else {}),
		"weapon_odds": [
			{"i": 0, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": 82, "dmg": 14, "shots": 1, "dmg_mult": 14,
				"why": "", "armed": false, "best": true, "sh_take": 6.0, "hl_take": 8.0,
				"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "60% passes it.", "arm_tip": "cuts 5% of each hull hit."},
			{"i": 1, "name": "Heavy sear battery", "arc": "P", "ready_fire": true, "hit": 68, "dmg": 9, "shots": 3, "dmg_mult": 3,
				"why": "", "armed": false, "best": false, "sh_take": 3.0, "hl_take": 6.0,
				"sh_mark": &"part", "arm_mark": &"stop", "sh_tip": "30% passes it.", "arm_tip": "cuts 28% of each hull hit."}],
		"bearing": 2 if side == "enemy" else 0, "hit": 82, "exp_shields": 9, "exp_hull": 14, "can_call": can_call,
		"los_blocked": false, "los_text": "", "line": "Both bearing guns: about 23 damage.", "defenses": "armour 20%",
		"returns": {"wi": 0, "gun": "Flank battery", "hit": 52, "dmg": 18, "guns": 2}, "fire": fire}


func _fire(verb: String) -> Dictionary:
	return {"verb": verb, "tip": "%s: 2 guns at Hullbreaker Raider.\nEnter, or a second click on the ship, does the same." % verb}


func _check_card(h) -> void:
	var tc = h.target_card
	var acts: Array = []
	h.action.connect(func(n: String, _a: Variant) -> void: acts.append(n))
	for kk in [0.9, 1.0, 1.15, 1.3]:
		tc.set_scale_k(kk)
		for verb in ["Fire", "Fire the Oath Lance", "Fire 2 guns", "Fire 6 guns", "Move and fire", "Turn and fire", "Burn and fire"]:
			var tag := "card k=%.2f %s" % [kk, verb]
			tc.set_pinned_ship(_card(_fire(verb)), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
			await _frames(1)
			_card_layout_ok(tc, tag, verb.to_upper())
		var long_verb := "Fire the Heavy Plasma Siege Lance Mark Two Extended Battery"
		tc.set_pinned_ship(_card(_fire(long_verb)), Vector2(1100, 400))
		await _frames(1)
		_card_layout_ok(tc, "card k=%.2f long weapon" % kk, "FIRE 1 GUN")
		check(tc.hits.any(func(hit): return hit.act == "fire" and long_verb in hit.tip),
			"card k=%.2f: the full weapon name remains in the Fire tip" % kk)
		# the called-shot cue: with no section called a quiet line in the frame says the hull is already the aim
		tc.set_pinned_ship(_card(_fire("Fire 2 guns")), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
		await _frames(1)
		var cue: Array = tc.items.filter(func(it): return str(it.role) == "call_cue")
		var hull_pill := Rect2()
		for m in tc.meters:
			if str(m.key) == "hull":
				hull_pill = Rect2(m.pill)
		check(cue.size() == 1 and str(cue[0].t) in TargetCard.CALL_CUES and str(cue[0].t).contains("optional")
			and tc._well_rect.encloses(_rect(cue[0])) and not _rect(cue[0]).intersects(hull_pill)
			and cue[0].col == GS.TEXT2 and tc.call_cue_rect.has_area()
			and tc.hits.any(func(x): return Rect2(x.r) == tc.call_cue_rect and str(x.tip).contains("Called shots are optional")),
			"card k=%.2f: no section called, one quiet cue in the frame (%s) says the whole hull is the aim and calling is optional" % [
				kk, str(cue[0].t) if not cue.is_empty() else "none"])
		var called_hits: Array = tc.hits.filter(func(x): return str(x.act) == "called")
		check(called_hits.size() == 3 and called_hits.all(func(x): return not Rect2(x.r).intersects(tc.fire_rect)),
			"card k=%.2f: PROW, MID and ENG stay clickable on the silhouette, clear of the Fire button" % kk)
		tc.set_pinned_ship(_card(_fire("Fire 2 guns"), true, "mid"), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
		await _frames(1)
		check(not tc.items.any(func(it): return str(it.role) == "call_cue") and not tc.call_cue_rect.has_area()
			and tc.crit_badge.has_area() and tc.fire_rect.has_area(),
			"card k=%.2f: a called section drops the cue for its crit badge; Fire stays" % kk)
		# hidden: an enemy not aimed, a friendly ship, an aimed card with no fire data
		for hid in [[_card({}), "an enemy not aimed"], [_card(_fire("Fire"), false, "", "player"), "a friendly ship"],
				[_card({}, false), "an out-of-range enemy"]]:
			tc.set_pinned_ship(hid[0], Vector2(1100, 400), Rect2(1050, 360, 100, 80))
			await _frames(1)
			check(not tc.fire_rect.has_area() and not tc.fire_key_rect.has_area()
				and not tc.items.any(func(it): return str(it.role) in ["fire", "fire_key"])
				and not tc.hits.any(func(x): return str(x.act) == "fire"),
				"card k=%.2f: no Fire button on %s" % [kk, hid[1]])
	# a press on Fire sends the battle's confirm, once; a section click still sends its called shot
	tc.set_scale_k(1.0)
	tc.set_pinned_ship(_card(_fire("Fire 2 guns")), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	acts.clear()
	var c: Vector2 = tc.fire_rect.get_center()
	tc._on_pinned_gui_input(_click(c, true))
	tc._on_pinned_gui_input(_click(c, false))
	var sec_r: Rect2 = tc.section_rects.get("prow", Rect2())
	tc._on_pinned_gui_input(_click(sec_r.get_center(), true))
	tc._on_pinned_gui_input(_click(sec_r.get_center(), false))
	check(acts == ["confirm", "called"], "card: a Fire press sends the battle's confirm once, a PROW click its called shot (%s)" % str(acts))
	var mm := InputEventMouseMotion.new()
	mm.position = c
	tc._on_pinned_gui_input(mm)
	check(tc.pinned_card.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND,
		"card: the Fire button shows the pointing hand on hover")
	check(not str(tc.hits.filter(func(x): return str(x.act) == "close")[0].tip).contains("click ship again"),
		"card: the X's tip no longer promises a second click closes (it fires an aimed ship)")
	tc.unpin()


func _card_layout_ok(tc, tag: String, want: String) -> void:
	var card_r := Rect2(Vector2.ZERO, tc.pinned_card.size)
	var lab: Array = tc.items.filter(func(it): return str(it.role) == "fire")
	var key: Array = tc.items.filter(func(it): return str(it.role) == "fire_key")
	var others: Array = tc.items.filter(func(it): return not str(it.role) in ["fire", "fire_key"])
	var lowest := 0.0
	for it in others:
		lowest = maxf(lowest, _rect(it).end.y)
	check(tc.fire_rect.has_area() and card_r.encloses(tc.fire_rect) and tc.fire_rect.position.y >= lowest
		and tc.fire_rect.end.y <= card_r.end.y - tc.px(8),
		"%s: the Fire button sits inside the card, under every other row" % tag)
	check(lab.size() == 1 and str(lab[0].t) == want and not str(lab[0].t).ends_with("...") and float(lab[0].size) >= HUD.Ledger.ACTION_FS_MIN
		and str(lab[0].face) == "BigShoulders" and lab[0].col == GS.ON_EMBER and tc.fire_rect.encloses(_rect(lab[0])),
		"%s: the button says %s whole on the ember face (%s at %.0f px)" % [tag, want, str(lab[0].t) if not lab.is_empty() else "none",
			float(lab[0].size) if not lab.is_empty() else 0.0])
	check(key.size() == 1 and str(key[0].t) == "Enter" and tc.fire_key_rect.has_area() and tc.fire_rect.encloses(tc.fire_key_rect)
		and tc.fire_key_rect.grow(1.0).encloses(_rect(key[0])) and (lab.is_empty() or not _rect(lab[0]).intersects(tc.fire_key_rect)),
		"%s: its Enter keycap sits on the button, clear of the verb" % tag)
	var fire_hits: Array = tc.hits.filter(func(x): return str(x.act) == "fire")
	check(fire_hits.size() == 1 and Rect2(fire_hits[0].r) == tc.fire_rect and str(fire_hits[0].tip).contains("Enter"),
		"%s: one Fire hit covers the button, its tip names Enter and the second click" % tag)
	var min_fs := 999.0
	var min_c := 99.0
	for it in tc.items:
		min_fs = minf(min_fs, float(it.size))
		min_c = minf(min_c, _contrast(it.col, it.get("bg", H5.DECK_BASE)))
	check(min_fs >= 17.0 and min_c >= 4.5 and _overlaps(tc.items) == 0,
		"%s: 17 px floor, 4.5:1 and zero text overlaps (smallest %.0f, lowest %.2f, %d overlaps)" % [tag, min_fs, min_c, _overlaps(tc.items)])


# The pinned card with its Fire button still finds a place on screen beside the deck and the planned spot.
func _check_card_on_screen(h) -> void:
	for sc in [0.9, 1.0, 1.15, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		_feed(h, _verb_card("Fire 2 guns (Enter)", true), {})
		await _frames(1)
		var vs := Vector2(root.size)
		for anchor: Vector2 in [Vector2(960, 420), Vector2(1500, 700), Vector2(400, 300)]:
			h.pin_target(_card(_fire("Fire 2 guns")), anchor, Rect2(anchor - Vector2(50, 40), Vector2(100, 80)))
			await _frames(1)
			var r: Rect2 = h.target_card.pinned_rect()
			var deck: Array = h.ledger.deck_rects()
			check(r.has_area() and Rect2(Vector2.ZERO, vs).encloses(r) and not deck.any(func(d): return Rect2(d).grow(-2.0).intersects(r))
				and not r.intersects(Rect2(anchor - Vector2(50, 40), Vector2(100, 80))),
				"card on screen %d%% at %s: the card with its Fire button fits the screen, clear of the deck and its ship (%s)" % [
					roundi(sc * 100), str(anchor), str(r)])
		h.unpin_target()
	UiScale.set_player(1.0)
	h._rebuild()
	await _frames(1)


# ---------------------------------------------------------------- 2. the deck's commit verb

func _weapons() -> Array:
	return [
		{"i": 0, "name": "Lance battery", "arc": "F", "kind": "lance", "range": 6, "distance": 4, "hit": 82, "why": "", "ready": true, "dmg": 14, "cost": "free", "desc": "Forward lance."},
		{"i": 1, "name": "Sear battery", "arc": "P", "kind": "battery", "range": 5, "distance": 4, "hit": 68, "why": "", "ready": true, "dmg": 9, "cost": "free", "desc": "Port flank."},
		{"i": 2, "name": "Spark flak", "arc": "T", "kind": "flak", "range": 2, "distance": -1, "hit": -1, "why": "", "ready": true, "cost": "free", "desc": "Point defense."}]


func _ship() -> Dictionary:
	return {"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "side": "player", "flag": true, "hp": 135, "maxHp": 135,
		"sh": [12, 15, 20, 11], "shMax": 80, "shp": 73, "code": "V15_37", "stats": "Hull 135/135", "captain": "Captain Ilsa Marr",
		"move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 1, "flags": "", "weapons": _weapons(),
		"orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "Hull damage -40%."},
			{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]}


func _verb_card(go: String, planned: bool, armed := {}, teach := false) -> Dictionary:
	var btns: Array = []
	if go != "":
		btns.append({"text": go, "act": "confirm", "on": true, "primary": true})
		btns.append({"text": "Clear plan (Esc)" if planned else "Cancel (Esc)", "act": "cancel", "on": true})
	btns.append({"text": "Next ship (Tab)", "act": "next", "on": true, "big": true})
	btns.append({"text": "End ship (Space)", "act": "end", "on": true, "big": true, "primary": go == ""})
	if planned:
		btns.append({"text": "Step back (Backspace)", "act": "undo", "on": true, "tip": "Take back the last step of the plan."})
	return {"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "flag": true, "tag": "ACTING", "more": "2 more ready",
		"steps": [{"n": 1, "label": "Move", "detail": "1 of 4 left", "st": "now"}, {"n": 2, "label": "Fire", "detail": "2 of 2 guns ready", "st": "todo"},
			{"n": 3, "label": "End ship", "detail": "Space", "st": "todo"}],
		"hint": "Move 3 hexes, then fire 2 guns.", "say": "Move 3 hexes, then fire 2 guns at the Raider.",
		"keys": "Enter plays · Backspace undoes · Esc clears" if planned else "", "cue": Battle.plan_cue(false) if planned and go.contains("ire") else "",
		"aim": false, "teach": teach, "armed": armed, "buttons": btns}


func _feed(h, card: Dictionary, target: Dictionary) -> void:
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 2, "heat": 3, "heat_tip": "Heat 3 of 9."})
	h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_roster([{"id": "p0", "name": "Unyielding Oath", "cls": "Picket", "code": "V15_37", "hp": 135, "maxHp": 135, "shMax": 55, "shp": 43,
		"status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 1}])
	h.set_panel(_ship())
	h.set_target(target)
	h.set_card(card)
	h.set_phase("player", "", -1.0, {})


func _check_deck_verbs(h) -> void:
	var one_gun := {"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "bearing": 1, "gun": "Oath lance", "kind": "lance", "hit": 82}
	var long_gun := one_gun.duplicate()
	long_gun["gun"] = "Heavy Plasma Siege Lance Mark Two"
	var cases := [
		["Move here (Enter)", true, {}, ["MOVE HERE"]],
		["Turn here (Enter)", true, {}, ["TURN HERE"]],
		["Fire the Oath lance (Enter)", true, one_gun, ["FIRE THE OATH LANCE"]],
		["Fire the Heavy Plasma Siege Lance Mark Two (Enter)", true, long_gun, ["FIRE THE HEAVY PLASMA SIEGE LANCE MARK TWO", "FIRE 1 GUN"]],
		["Fire 2 guns (Enter)", true, {}, ["FIRE 2 GUNS"]],
		["Move and fire (Enter)", true, {}, ["MOVE AND FIRE"]],
		["Turn and fire (Enter)", true, {}, ["TURN AND FIRE"]],
		["Burn and fire (Enter)", true, {}, ["BURN AND FIRE"]],
		["Ram (Enter)", false, {}, ["RAM"]],
	]
	for sc in [0.9, 1.0, 1.15, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		for collapsed in [false, true]:
			h.set_deck_collapsed(collapsed)
			for cs in cases:
				var tag := "deck %s %d%% %s" % ["H8-5" if collapsed else "H8-1", roundi(sc * 100), str(cs[0])]
				_feed(h, _verb_card(str(cs[0]), bool(cs[1])), cs[2])
				await _frames(1)
				h.ledger.ensure_layout()
				var items: Array = h.ledger.items
				var conf: Array = h.ledger.hits.filter(func(x): return str(x.act) == "confirm" and bool(x.get("primary", false)))
				var ar: Rect2 = Rect2(conf[0].r) if not conf.is_empty() else Rect2()
				var lab: Array = items.filter(func(it): return str(it.role) == "action")
				var key: Array = items.filter(func(it): return str(it.role) == "key" and str(it.t) == "Enter" and ar.grow(1.0).encloses(_rect(it)))
				var planned: bool = bool(cs[1])
				check(lab.size() == 1 and str(lab[0].t) in cs[3] and not str(lab[0].t).ends_with("...")
					and lab[0].col == (GS.ON_EMBER if planned else GS.MAP_EMBER) and ar.encloses(_rect(lab[0])) and float(lab[0].size) >= 22.0,
					"%s: the commit says its own verb whole (%s, %.0f px)" % [tag, str(lab[0].t) if not lab.is_empty() else "none",
						float(lab[0].size) if not lab.is_empty() else 0.0])
				check(key.size() == 1 and (lab.is_empty() or not _rect(lab[0]).intersects(_rect(key[0]))),
					"%s: with its Enter keycap beside it" % tag)
				check(not items.any(func(it): return str(it.t).to_upper() == "CONFIRM PLAN"), "%s: never CONFIRM PLAN" % tag)
				check(h.ledger.marks.any(func(m): return m.k == "action" and bool(m.planned) == planned),
					"%s: %s" % [tag, "the filled ember go button (a plan)" if planned else "the ember-barred primary (no plan)"])
				var min_fs: float = items.reduce(func(m, it): return minf(m, float(it.size)), 999.0)
				check(_overlaps(items) == 0 and min_fs >= 17.0,
					"%s: zero overlaps among the deck's words, 17 px floor (%d, %.0f)" % [tag, _overlaps(items), min_fs])
	h.set_deck_collapsed(false)
	UiScale.set_player(1.0)
	h._rebuild()
	await _frames(1)


# ---------------------------------------------------------------- 3. the armed-gun prompt

func _armed() -> Dictionary:
	return {"name": "Lance battery", "i": 0}


func _check_armed_prompt(h) -> void:
	var acts: Array = []
	var record := func(n: String, a: Variant) -> void: acts.append([n, a])
	h.action.connect(record)
	for sc in [0.9, 1.0, 1.15, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		for collapsed in [false, true]:
			h.set_deck_collapsed(collapsed)
			var tag := "armed %s %d%%" % ["H8-5" if collapsed else "H8-1", roundi(sc * 100)]
			_feed(h, _verb_card("Move here (Enter)", true, _armed()), {})
			await _frames(1)
			h.ledger.ensure_layout()
			var items: Array = h.ledger.items
			var head: Array = items.filter(func(it): return str(it.role) == "armed")
			var line: Array = items.filter(func(it): return str(it.role) == "armed_hint")
			var orders: Rect2 = h.ledger.orders_r
			check(head.size() == 1 and str(head[0].t) == "Lance battery armed" and head[0].col == GS.MAP_EMBER
				and line.size() == 1 and str(line[0].t) == "Click a red-ringed enemy to aim it" and not str(line[0].t).ends_with("..."),
				"%s: over an open move plan the prompt says the gun is armed and to click a red-ringed enemy (%s / %s)" % [
					tag, str(head[0].t) if not head.is_empty() else "none", str(line[0].t) if not line.is_empty() else "none"])
			check(not head.is_empty() and not line.is_empty() and orders.encloses(_rect(head[0])) and orders.encloses(_rect(line[0]))
				and items.any(func(it): return str(it.role) == "key" and str(it.t) == "1") and items.any(func(it): return str(it.t) == "All guns"),
				"%s: inside the orders panel, with the gun's key 1 and All guns" % tag)
			var all_hit: Array = h.ledger.hits.filter(func(x): return str(x.act) == "arm" and orders.encloses(Rect2(x.r)))   # weapon rows arm too
			check(all_hit.size() == 1 and int(all_hit[0].arg) == 0, "%s: All guns is one hit that re-arms every gun" % tag)
			var lab: Array = items.filter(func(it): return str(it.role) == "action")
			check(lab.size() == 1 and str(lab[0].t) == "MOVE HERE" and not head.is_empty() and _rect(head[0]).end.y < _rect(lab[0]).position.y,
				"%s: the plan's MOVE HERE stays the bottom row under the prompt" % tag)
			var min_fs: float = items.reduce(func(m, it): return minf(m, float(it.size)), 999.0)
			check(_overlaps(items) == 0 and min_fs >= 17.0, "%s: zero overlaps, 17 px floor (%d, %.0f)" % [tag, _overlaps(items), min_fs])
			check(h.ledger.deck_rects().all(func(d): return Rect2(Vector2.ZERO, Vector2(root.size)).encloses(Rect2(d))),
				"%s: the taller deck stays on screen" % tag)
			if not all_hit.is_empty():
				acts.clear()
				h.ledger._gui_input(_click(Rect2(all_hit[0].r).get_center(), true))
				h.ledger._gui_input(_click(Rect2(all_hit[0].r).get_center(), false))
				check(acts.size() == 1 and acts[0][0] == "arm" and int(acts[0][1]) == 0, "%s: a click on All guns sends arm 0 (%s)" % [tag, str(acts)])
			# A row past the six hotkeys must still have a clickable way back to all guns, even on H8-5.
			_feed(h, _verb_card("Turn here (Enter)", true, {"i": 6, "name": "Aft battery"}), {})
			h.ledger.ensure_layout()
			var reset: Array = h.ledger.hits.filter(func(x): return x.act == "arm" and h.ledger.orders_r.encloses(x.r))
			check(h.ledger.items.any(func(it): return it.t == "Aft battery armed")
				and h.ledger.items.any(func(it): return it.t == "Click a red-ringed enemy to aim it")
				and h.ledger.items.any(func(it): return it.t == "All guns")
				and not h.ledger.items.any(func(it): return it.role == "key" and it.t == "7")
				and reset.size() == 1 and reset[0].arg == 6 and "7" not in reset[0].tip,
				"%s: slot seven has All guns and no invented shortcut" % tag)
			if not reset.is_empty():
				acts.clear()
				h.ledger._gui_input(_click(reset[0].r.get_center()))
				h.ledger._gui_input(_click(reset[0].r.get_center(), false))
				check(acts == [["arm", 6]], "%s: All guns resets the seventh slot" % tag)
	# with Teaching tips on and no plan, the armed prompt takes the how-to's place (one prompt row, never two)
	h.set_deck_collapsed(false)
	UiScale.set_player(1.0)
	h._rebuild()
	await _frames(1)
	_feed(h, _verb_card("", false, _armed(), true), {})
	await _frames(1)
	h.ledger.ensure_layout()
	check(h.ledger.items.any(func(it): return str(it.role) == "armed") and not h.ledger.items.any(func(it): return str(it.role) == "action_hint"),
		"armed: with Teaching tips on and no plan the armed prompt replaces the how-to row")
	_feed(h, _verb_card("", false, {}, true), {})
	await _frames(1)
	h.ledger.ensure_layout()
	check(not h.ledger.items.any(func(it): return str(it.role) == "armed") and h.ledger.items.any(func(it): return str(it.role) == "action_hint"),
		"armed: with nothing armed the how-to row comes back")
	h.action.disconnect(record)


# ---------------------------------------------------------------- 4. live battle.tscn

func _battle_idle(b) -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" \
		and not b._threat_busy


func _wait_idle(b, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	var stable := 0
	while stable < 6 and Time.get_ticks_msec() - t0 < ms:
		await process_frame
		stable = stable + 1 if _battle_idle(b) else 0


func _click_hex(b, q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b._on_click()


# Stage two targets within battery range. Neither individual target's one gun describes the whole volley.
func _check_split_verb(b, shooter: Dictionary, first: Dictionary, second: Dictionary) -> void:
	var dir: Array = b.api.R.DIRS[int(shooter.facing)]
	second.q = shooter.q + 2 * dir[0]
	second.r = shooter.r + 2 * dir[1]
	b.V = b.api.view()
	b._index_view()
	b._sync(b.V)
	b.select(shooter.id, "roster")
	await _wait_idle(b, 5000)
	var before := JSON.stringify(b.api.view())
	b._arm(0)
	_click_hex(b, first.q, first.r)
	await _wait_idle(b, 5000)
	b._arm(1)
	_click_hex(b, second.q, second.r)
	await _wait_idle(b, 5000)
	check(b.aims.size() == 2 and b.aims[0].guns == [0] and b.aims[1].guns == [1],
		"live split: two separate one-gun picks")
	var picks: Array = b.aims.duplicate(true)
	for foe in [second, first]:
		if b._pinned_uid != foe.id:
			_click_hex(b, foe.q, foe.r)
			await _wait_idle(b, 5000)
		var tc = b.hud.target_card
		b.hud.ledger.ensure_layout()
		check(tc.pinned_id == foe.id and tc.pinned_data.bearing == 1
			and tc.items.any(func(it): return it.role == "fire" and it.t == "FIRE 2 GUNS")
			and b.hud.ledger.items.any(func(it): return it.role == "action" and it.t == "FIRE 2 GUNS")
			and b.aims == picks and JSON.stringify(b.api.view()) == before,
			"live split: pinning either target keeps both picks and both buttons say FIRE 2 GUNS (%s)" % foe.id)
	b._on_key(KEY_ESCAPE)
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)


func _check_live() -> void:
	var b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(b, 120000)
	check(_battle_idle(b), "live: reached the player turn")
	if not _battle_idle(b):
		b.free()
		return
	b._end_opening()
	b._sync_ask()
	await _frames(2)
	await _wait_idle(b, 10000)
	b.cine = "off"
	b.follow = false
	var rules = b.api.R
	var shooter: Dictionary = rules.caps("player")[0]
	var enemies: Array = rules.caps("enemy")
	var foe: Dictionary = enemies[0]
	rules.B["terrain"].clear()
	var dir: Array = rules.DIRS[int(shooter["facing"])]
	foe["q"] = int(shooter["q"]) + 3 * int(dir[0])
	foe["r"] = int(shooter["r"]) + 3 * int(dir[1])
	foe["hp"] = foe["maxHp"]
	# a second enemy just past the longest gun, straight ahead: out of reach from here, in reach after a burn
	var max_r := 0
	for w in shooter["weapons"]:
		if str(w.get("k", "")) != "flak":
			max_r = maxi(max_r, int(w["r"]))
	if enemies.size() > 1:
		enemies[1]["q"] = int(shooter["q"]) + (max_r + 2) * int(dir[0])
		enemies[1]["r"] = int(shooter["r"]) + (max_r + 2) * int(dir[1])
	b.V = b.api.view()
	b._index_view()
	b._sync(b.V)
	var sid := str(shooter["id"])
	b.select(sid, "roster")
	await _wait_idle(b, 10000)
	var foe_id := str(foe["id"])
	b.cam.t = b._pos(foe_id).lerp(b._pos(sid), 0.5)
	b.cam.r = 120.0
	b.cam.snap()
	await _wait_idle(b, 5000)
	check(not b._firing_set(foe_id).is_empty(), "live: the target stands in weapon range (%s)" % str(b._firing_set(foe_id)))

	# a. An enemy no gun reaches and no burn can reach (movement spent in the view for this step): the first click pins
	# its card with no aim and no Fire button, the second click only unpins it.
	var far_id := ""
	for e in enemies:
		if str(e["id"]) != foe_id and not bool(e.get("dead", false)) and b._firing_set(str(e["id"])).is_empty():
			far_id = str(e["id"])
			break
	check(far_id != "", "live: an enemy out of every gun's reach exists for the un-aimed click")
	if far_id != "":
		var move_was = b.VU[sid].get("moveLeft")
		b.VU[sid]["moveLeft"] = 0
		var before := JSON.stringify(b.api.view())
		var fu: Dictionary = b.VU[far_id]
		check(b._hover_ship_info(far_id).get("verb", "") == "Pin", "live un-aimed: the hover verb says Pin (%s)" % str(b._hover_ship_info(far_id).get("verb", "")))
		_click_hex(b, int(fu["q"]), int(fu["r"]))
		await _wait_idle(b, 5000)
		check(b._pinned_uid == far_id and not b._aimed(far_id) and b.atk == null and b.target == ""
			and not b.hud.target_card.fire_rect.has_area() and (b._target_info(far_id).get("fire", {}) as Dictionary).is_empty(),
			"live un-aimed: the first click pins its card with no aim and no Fire button")
		check(b._hover_ship_info(far_id).get("verb", "") == "Unpin", "live un-aimed: once pinned its verb says Unpin")
		_click_hex(b, int(fu["q"]), int(fu["r"]))
		await _wait_idle(b, 5000)
		check(b._pinned_uid == "" and not b.hud.is_target_pinned() and b.batches.is_empty() and JSON.stringify(b.api.view()) == before,
			"live un-aimed: the second click only unpins (no fire, no rules change)")
		b.VU[sid]["moveLeft"] = move_was

	# b. Burn and fire: an enemy out of reach from here that a burn brings into range. Its card says BURN AND FIRE and the
	# deck BURN AND FIRE; Esc twice clears it (nothing is committed here).
	var burn_id := ""
	for e in enemies:
		var eid := str(e["id"])
		if eid != foe_id and b.VU.has(eid) and not bool(b.VU[eid]["dead"]) and b._firing_set(eid).is_empty() and b._attack_move(eid) != null:
			burn_id = eid
			break
	if burn_id == "":
		print("NOTE: live burn: no enemy in burn-only reach in this set-up; BURN AND FIRE is covered by the card fixture")
	else:
		var bu: Dictionary = b.VU[burn_id]
		_click_hex(b, int(bu["q"]), int(bu["r"]))
		await _wait_idle(b, 5000)
		var bcta: Dictionary = b._fire_cta(burn_id)
		b.hud.ledger.ensure_layout()
		check(b.atk != null and b.target == burn_id and str(bcta.get("verb", "")) == "Burn and fire"
			and b.hud.target_card.items.any(func(it): return str(it.role) == "fire" and str(it.t) == "BURN AND FIRE")
			and str(b.hud.ledger._action().get("label", "")) == "Burn and fire" and b._hover_ship_info(burn_id).get("verb", "") == "Fire",
			"live burn: the Burn and fire target's card says BURN AND FIRE, the deck BURN AND FIRE, and its click verb Fire")
		b._on_key(KEY_ESCAPE)
		b._on_key(KEY_ESCAPE)
		await _wait_idle(b, 5000)
		check(b.atk == null and b.target == "" and b.aims.is_empty() and not b.hud.is_target_pinned(), "live burn: Esc twice clears it")

	# c. The armed-gun prompt over a planned move, without Teaching tips: arm a gun after planning, see the prompt; Esc drops
	# the plan and keeps the gun armed (the prompt stays), the next Esc disarms it (the prompt goes).
	var gun_i := -1
	for w in b.VU[sid]["weapons"]:
		if str(w["kind"]) != "flak" and bool(w["ready"]):
			gun_i = int(w["i"])
			break
	var step := Vector2i(99999, 99999)
	var own := Vector2i(int(b.VU[sid]["q"]), int(b.VU[sid]["r"]))
	for c in b.board.cells:
		var cq := int(c.q)
		var cr := int(c.r)
		if Vector2i(cq, cr) != own and b.reach_map.has(b.board.key(cq, cr)) and b._unit_at(cq, cr).is_empty():
			step = Vector2i(cq, cr)
			break
	check(gun_i >= 0 and step.x != 99999, "live armed: found a ready gun (%d) and a reachable hex %s" % [gun_i, str(step)])
	if gun_i >= 0 and step.x != 99999:
		_click_hex(b, step.x, step.y)
		await _wait_idle(b, 5000)
		b._arm(gun_i)
		await _wait_idle(b, 5000)
		b.hud.ledger.ensure_layout()
		var gun_n := str(b.VU[sid]["weapons"][gun_i]["name"])
		var arm_info: Dictionary = b._card_info().get("armed", {})
		var deck_items: Array = b.hud.ledger.items
		check(b.plan != null and b.armed == gun_i and str(arm_info.get("name", "")) == gun_n and int(arm_info.get("i", -1)) == gun_i
			and deck_items.any(func(it): return it.role == "key" and it.t == str(gun_i + 1))
			and deck_items.any(func(it): return str(it.role) == "armed" and str(it.t).begins_with(gun_n.left(6)))
			and deck_items.any(func(it): return str(it.role) == "armed_hint"),
			"live armed: with a move planned and Teaching tips off, arming %s shows its prompt on the deck" % gun_n)
		check(_overlaps(deck_items) == 0, "live armed: zero overlaps among the deck's words (%d)" % _overlaps(deck_items))
		b.hud.set_deck_collapsed(true)
		b.hud.ledger.ensure_layout()
		var reset: Array = b.hud.ledger.hits.filter(func(hit): return hit.act == "arm" and b.hud.ledger.orders_r.encloses(hit.r))
		check(b.hud.ledger.deck_collapsed and reset.size() == 1
			and b.hud.ledger.items.any(func(it): return it.t == gun_n + " armed")
			and b.hud.ledger.items.any(func(it): return it.t == "Click a red-ringed enemy to aim it"),
			"live armed: collapsing the deck keeps the prompt and All guns above the move")
		if not reset.is_empty():
			b.hud.ledger._gui_input(_click(reset[0].r.get_center()))
			b.hud.ledger._gui_input(_click(reset[0].r.get_center(), false))
			b.hud.ledger.ensure_layout()
			check(b.armed == -1 and b.plan != null and not b.hud.ledger.items.any(func(it): return it.role == "armed"),
				"live armed: compact All guns clears the prompt and keeps the move")
			b._arm(gun_i)
		b.hud.set_deck_collapsed(false)
		b._on_key(KEY_ESCAPE)
		await _wait_idle(b, 5000)
		b.hud.ledger.ensure_layout()
		check(b.plan == null and b.armed == gun_i and b.hud.ledger.items.any(func(it): return str(it.role) == "armed"),
			"live armed: Esc drops the plan and keeps the gun armed, with its prompt")
		b._on_key(KEY_ESCAPE)
		await _wait_idle(b, 5000)
		b.hud.ledger.ensure_layout()
		check(b.armed == -1 and not b.hud.ledger.items.any(func(it): return str(it.role) == "armed") and (b._card_info().get("armed", {}) as Dictionary).is_empty(),
			"live armed: the next Esc disarms it and the prompt goes")

	await _check_split_verb(b, shooter, foe, enemies[1])

	# d. Aim, then fire with a second click on the aimed ship (as a second click on a planned hex moves).
	var rules_before := JSON.stringify(b.api.view())
	check(b._hover_ship_info(foe_id).get("verb", "") == "Aim", "live fire: before the click the hover verb says Aim")
	var fq := int(foe["q"])
	var fr := int(foe["r"])
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	var cta: Dictionary = b._fire_cta(foe_id)
	var guns := 0
	for a in b.aims:
		guns += (a["guns"] as Array).size()
	var want := "Fire the " + str(b.VU[sid].weapons[b.aims[0].guns[0]].name) if guns == 1 else "Fire %d guns" % guns
	check(b._aimed(foe_id) and b._pinned_uid == foe_id and b.hud.is_target_pinned() and str(cta.get("verb", "")) == want
		and str((b._target_info(foe_id).get("fire", {}) as Dictionary).get("verb", "")) == want,
		"live fire: the first click aims and pins, and the card's Fire button reads %s (%s)" % [want, str(cta.get("verb", ""))])
	check(b.hud.target_card.fire_rect.has_area() and b.hud.target_card.items.any(func(it): return str(it.role) == "fire" and str(it.t) == want.to_upper()),
		"live fire: the pinned card draws the Fire button")
	b.hud.ledger.ensure_layout()
	var deck_label := str(b.hud.ledger._action().get("label", ""))
	check(deck_label == want and deck_label != "Confirm plan", "live fire: the deck's commit says %s, never Confirm plan" % deck_label)
	check(b._hover_ship_info(foe_id).get("verb", "") == "Fire" and TargetCard.click_phrase("Fire") == "Click again to fire",
		"live fire: once aimed and pinned the click verb is Fire (Click again to fire)")
	check(JSON.stringify(b.api.view()) == rules_before and b.batches.is_empty(), "live fire: aiming changed no rules state (RULEBOOK 9.17a)")
	b._hover_uid = foe_id
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)
	check(TargetCard.click_phrase(b.hud.target_card.hover_data.get("verb", "")) == "Click to reopen",
		"live fire: Esc offers to reopen the aimed card without moving the pointer")
	b._confirm(foe_id)
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	check(b._pinned_uid == foe_id and b._aimed(foe_id) and JSON.stringify(b.api.view()) == rules_before,
		"live fire: a stale card press and reopening do not spend the aim")
	# Inject only UI offers, never issue a ram or a boarding order.
	var offers: Dictionary = b._ui(sid)
	var saved := offers.duplicate()
	offers.ram = {"target": foe_id}
	offers.board = [{"target": foe_id}]
	for special in ["ram", "board", "blink", "nova"]:
		b.mode = special
		var verb: String = special.capitalize() if special in ["ram", "board"] else ""
		check(b._click_verb(foe_id) == verb and b._click_verb(sid).is_empty(), special + " never offers an ordinary shot")
	b.mode = ""
	offers.clear()
	offers.merge(saved)
	# Exercise the actual click path with a wing in the published view.
	var wing: Dictionary = b.VU[str(rules.caps("player")[1].id)]
	var was_wing: bool = wing.squadron
	wing.squadron = true
	_click_hex(b, wing.q, wing.r)
	await _frames(2)
	b.hud.ledger.ensure_layout()
	check(b.wing_sel == wing.id and b._click_verb(foe_id) == "Strike" and b._click_verb(sid) == "Guard"
		and not b.hud.target_card.fire_rect.has_area() and b.hud.ledger._action().get("label") == "Cancel wing",
		"wing selection retires both Fire controls and labels the wing orders")
	b.hud.target_card.confirm_requested.emit()
	b._on_key(KEY_ENTER)
	wing.squadron = was_wing
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)
	check(b._fire_ready(foe_id) and b.hud.target_card.fire_rect.has_area() and JSON.stringify(b.api.view()) == rules_before,
		"wing orders cannot commit a stale shot and Esc restores the aim")
	b._hover_uid = ""
	var aimed_guns: Array = []
	for a in b.aims:
		aimed_guns.append_array(a["guns"])
	_click_hex(b, fq, fr)
	var saw_commit: bool = b.busy or not b.batches.is_empty() or JSON.stringify(b.api.view()) != rules_before
	await _wait_idle(b, 30000)
	var after_v: Dictionary = b.api.view()
	var spent := 0
	for u in after_v["units"]:
		if str(u["id"]) == sid:
			for gi in aimed_guns:
				if not bool(u["weapons"][int(gi)]["ready"]):
					spent += 1
	# A gun may stay ready (the target can fall to the first gun, and the commit then drops the rest with a message).
	check(saw_commit and JSON.stringify(after_v) != rules_before and spent >= 1,
		"live fire: the second click on the aimed ship fires the plan (%d of %d aimed guns spent)" % [spent, aimed_guns.size()])
	check(b.aims.is_empty() and b.plan == null and not b.hud.is_target_pinned(),
		"live fire: the commit clears the plan and the card")
	b.free()
	await _frames(2)
