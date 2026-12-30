extends SceneTree
## Issue 4073 (Ryan's Playtest 4, Dec 17 2026: he could not find how to fire in planning without calling a shot)
## and Issue 4128 (consolidated single Fire CTA in the Orders deck): headless check for the battle planning fire UX.
##   1. Target Card (pinned): never renders a duplicate floating Fire button (the single Fire CTA lives in the Orders deck);
##      tracks has_fire_plan() while aimed, keeps the quiet called-shot cue while no section is called (none once one is),
##      keeps PROW / MID / ENG and bearing weapon toggle rows clickable, keeps the 17 px floor and 4.5:1 at UI scale 0.9 to
##      1.3, and fits the screen clear of the deck and its ship.
##   2. The deck's big hex wears one short verb (issue 4823: Move, Turn, Fire, Ram), never Confirm plan, at UI scales from 0.9
##      to 1.3. Its hover says the whole verb (Move here, Fire <Gun>, Fire 2 guns, Move and fire) and what firing costs, and
##      neither is a row beside it (issue 4407).
##   3. The armed-gun prompt shows over the ruler with a plan open, with no overlap, its All guns key arms every gun again,
##      and it replaces the Teaching tips how-to.
##   4. Live battle.tscn: an un-aimed pinned enemy unpins on its second click; a Burn and fire target's card says Burn and
##      Fire; the armed prompt shows over a planned move without Teaching tips; a first click aims and pins with no rules
##      change; the second click on the aimed ship fires; the hover verbs and the Firing card tell the truth; plus Track 1C
##      regressions (Space guard including busy threat worker, hover lock, Q/E hover_pick lock, RMB cancel, deck weapon toggle,
##      FSM mode isolation, ShipPlate suppression, float dedup). A hit still says its damage once, and none at all with
##      Floating Combat Text off (issue 4407).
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
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const FIRE_COST := "Firing ends this ship's movement and can't be undone."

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
	check(Battle.TIPS[1][0] == "target" and str(Battle.TIPS[1][2]).contains("click it again or press Enter or Space to fire"),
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
		"section_names": Battle.HudModel.section_names({"weapons": [{"arc": "F"}, {"arc": "P"}], "shMax": 9}),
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
	h.action.connect(func(n: String, a: Variant) -> void: acts.append([n, a]))
	for kk in [0.9, 1.0, 1.15, 1.3]:
		tc.set_scale_k(kk)
		# Issue 4128 (#007): target_card never renders a duplicate floating Fire button (one primary Fire lives in Orders deck).
		for verb in ["Fire", "Fire Oath Lance", "Fire 2 guns", "Fire 6 guns", "Move and fire", "Turn and fire", "Burn and fire"]:
			var tag := "card k=%.2f %s" % [kk, verb]
			tc.set_pinned_ship(_card(_fire(verb)), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
			await _frames(1)
			_card_layout_ok(tc, tag, true)
		var folded := _card(_fire("Fire 2 guns"))
		folded.weapon_odds[0].merge({"folded": true, "why": "0% · Folded: next attack misses", "hit": 0,
			"sh_take": 0.0, "hl_take": 0.0, "dmg": 0}, true)
		tc.set_pinned_ship(folded, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
		await _frames(1)
		_card_layout_ok(tc, "Fold k=%.2f" % kk, true)
		# Issue 4742: a gun's row in the picture reads 0% with the reason on hover. A card with no gun rows prints the whole note.
		check((tc.items.any(func(it): return it.role == "weapon_pct" and it.t == "0%") and tc.hits.any(func(x): return x.act == "toggle_weapon" and x.arg == 0 and str(x.tip).contains("misses, because the target folds away from it")) if tc.wide
			else tc.items.any(func(it): return it.t == "0% · Folded: next attack misses")),
			"Fold explains the first miss and keeps the gun selectable (%s)" % [tc.hits.filter(func(x): return x.act == "toggle_weapon").map(func(x): return x.tip)])
		# the called-shot cue: with no section called the frame's hover says the hull is already the aim (issue 4630: off the face)
		tc.set_pinned_ship(_card(_fire("Fire 2 guns")), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
		await _frames(1)
		var free := Vector2(tc.paper_doll_hull_rect.get_center().x, tc._well_rect.end.y - tc.px(3))   # under the ship, over no figure and no section
		var cue := str(tc.hits[tc._hit_at(free)].tip) if tc._hit_at(free) >= 0 else ""
		check(tc.call_cue_rect == tc._well_rect and cue.begins_with("Called shots are optional, and without one a hull hit can land anywhere."),
			"card k=%.2f: no section called, the ship frame's hover (%s) says the whole hull is the aim and calling is optional" % [kk, cue])
		var called_hits: Array = tc.hits.filter(func(x): return str(x.act) == "called")
		var clickable := func(rects: Dictionary) -> bool: return ["prow", "mid", "eng"].all(func(sec): return rects.has(sec) \
			and called_hits.any(func(x): return x.arg == sec and Rect2(x.r).intersects(Rect2(rects[sec]))))
		check(called_hits.size() == 3 + tc.impact.tags.size() and tc.impact.tags.size() > 0 and clickable.call(tc.section_rects) and tc.impact.tags.all(func(t): return called_hits.any(func(x): return x.arg == t.k and x.r == t.r)),
			"card k=%.2f: PROW, MID and ENG stay clickable on the silhouette and on their loss plates" % kk)
		for label in ["Prow (fore guns)", "Midship (flanks and shields)", "Engines (speed, turns, evasion)"]:
			check(called_hits.any(func(x): return label in str(x.tip)), "Called section names its systems: " + label)
		tc.set_pinned_ship(_card(_fire("Fire 2 guns"), true, "mid"), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
		await _frames(1)
		check(not tc.hits.any(func(x): return str(x.tip).contains("optional")) and not tc.call_cue_rect.has_area()
			and tc.crit_badge.has_area() and tc.has_fire_plan() and not tc.fire_rect.has_area(),
			"card k=%.2f: a called section drops the cue for its crit line; plan stays active with no duplicate card Fire" % kk)
		# hidden: an enemy not aimed, a friendly ship, an out-of-range enemy have has_fire_plan() == false and no fire_rect
		for hid in [[_card({}), "an enemy not aimed"], [_card(_fire("Fire"), false, "", "player"), "a friendly ship"],
				[_card({}, false), "an out-of-range enemy"]]:
			tc.set_pinned_ship(hid[0], Vector2(1100, 400), Rect2(1050, 360, 100, 80))
			await _frames(1)
			check(not tc.has_fire_plan() and not tc.fire_rect.has_area()
				and not tc.items.any(func(it): return str(it.role) in ["fire", "fire_key"])
				and not tc.hits.any(func(x): return str(x.act) == "fire"),
				"card k=%.2f: no Fire plan on %s" % [kk, hid[1]])
	# Clicking a bearing weapon row emits toggle_weapon; clicking PROW emits called shot.
	tc.set_scale_k(1.0)
	tc.set_pinned_ship(_card(_fire("Fire 2 guns")), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	acts.clear()
	var whits: Array = tc.hits.filter(func(x): return str(x.act) == "toggle_weapon")
	check(whits.size() == 2, "card: bearing weapon rows expose toggle_weapon hit regions")
	if not whits.is_empty():
		var wc: Vector2 = Rect2(whits[0].r).get_center()
		tc._on_pinned_gui_input(_click(wc, true))
		tc._on_pinned_gui_input(_click(wc, false))
		var mm := InputEventMouseMotion.new()
		mm.position = wc
		tc._on_pinned_gui_input(mm)
		check(tc.pinned_card.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND,
			"card: clickable weapon toggle row shows pointing hand on hover")
	var sec_r: Rect2 = tc.section_rects.get("prow", Rect2())
	tc._on_pinned_gui_input(_click(sec_r.get_center(), true))
	tc._on_pinned_gui_input(_click(sec_r.get_center(), false))
	check(acts == [["toggle_weapon", 0], ["called", "prow"]],
		"card: weapon click sends toggle_weapon 0 and PROW click sends called prow (%s)" % str(acts))
	check(not str(tc.hits.filter(func(x): return str(x.act) == "close")[0].tip).contains("click ship again"),
		"card: the X's tip no longer promises a second click closes (it fires an aimed ship)")
	tc.unpin()


func _card_layout_ok(tc, tag: String, aimed: bool) -> void:
	check(tc.has_fire_plan() == aimed and not tc.fire_rect.has_area()
		and not tc.items.any(func(it): return str(it.role) in ["fire", "fire_key"])
		and not tc.hits.any(func(x): return str(x.act) == "fire"),
		"%s: target_card stays clean with zero duplicate floating Fire button (has_fire_plan=%s)" % [tag, str(tc.has_fire_plan())])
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
	return Deck.with_specs([
		{"i": 0, "name": "Lance battery", "arc": "F", "kind": "lance", "range": 6, "distance": 4, "hit": 82, "why": "", "ready": true, "dmg": 14, "cost": "free", "desc": "Forward lance."},
		{"i": 1, "name": "Sear battery", "arc": "P", "kind": "battery", "range": 5, "distance": 4, "hit": 68, "why": "", "ready": true, "dmg": 9, "cost": "free", "desc": "Port flank."},
		{"i": 2, "name": "Spark flak", "arc": "T", "kind": "flak", "range": 2, "distance": -1, "hit": -1, "why": "", "ready": true, "cost": "free", "desc": "Point defense."}])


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
		"planned": planned, "consequence": FIRE_COST if planned and go.contains("ire") else "",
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
		["Move here", true, {}, "Move"],
		["Turn here", true, {}, "Turn"],
		["Fire Oath lance", true, one_gun, "Fire"],
		["Fire Heavy Plasma Siege Lance Mark Two", true, long_gun, "Fire"],
		["Fire 2 guns", true, {}, "Fire"],
		["Move and fire", true, {}, "Fire"],
		["Turn and fire", true, {}, "Fire"],
		["Burn and fire", true, {}, "Fire"],
		["Ram", false, {}, "Ram"],
	]
	for sc in [0.9, 1.0, 1.15, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		for cs in cases:
			var tag := "deck %d%% %s" % [roundi(sc * 100), str(cs[0])]
			_feed(h, _verb_card(str(cs[0]) + " (Enter)", bool(cs[1])), cs[2])
			await _frames(1)
			h.ledger.ensure_layout()
			var items: Array = h.ledger.items
			var big := Deck.big_hex(h.ledger)
			check(not big.is_empty() and big.hit.act == "confirm" and big.words == [cs[3]],
				"%s: the big hex says its one short verb, %s (%s)" % [tag, cs[3], str(big.get("words", "no hex"))])
			if big.is_empty():
				continue
			check(not items.any(func(it): return str(it.role) == "key" and h.ledger.orders_r.intersects(_rect(it))), "%s: with no key on it (issue 4320)" % tag)
			var says := str(big.hit.tip)
			check(says.begins_with(str(cs[0]) + " ("), "%s: its hover opens with the whole verb (%s)" % [tag, says.get_slice("\n", 0)])
			check(says.contains(FIRE_COST) == (bool(cs[1]) and str(cs[0]).contains("ire")) and not items.any(func(it): return str(it.t).contains("ndo fire")),
				"%s: its hover, and only its hover, says what firing costs (%s)" % [tag, says])
			check(not items.any(func(it): return str(it.t).to_upper() == "CONFIRM PLAN") and not says.to_upper().contains("CONFIRM PLAN"), "%s: never CONFIRM PLAN" % tag)
			var lit: Array = h.ledger.marks.filter(func(m): return m.k == "order" and m.look == &"act")
			check(lit == [big.mark], "%s: it is the one ember button (%d lit)" % [tag, lit.size()])
			var min_fs: float = items.reduce(func(m, it): return minf(m, float(it.size)), 999.0)
			check(_overlaps(items) == 0 and min_fs >= 17.0,
				"%s: zero overlaps among the deck's words, 17 px floor (%d, %.0f)" % [tag, _overlaps(items), min_fs])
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
		var tag := "armed %d%%" % roundi(sc * 100)
		_feed(h, _verb_card("Move here (Enter)", true, _armed()), {})
		await _frames(1)
		h.ledger.ensure_layout()
		var items: Array = h.ledger.items
		var head: Array = items.filter(func(it): return str(it.role) == "armed")
		var line: Array = items.filter(func(it): return str(it.role) == "armed_hint")
		var ruler: Rect2 = h.ledger.weapons_r
		var row := Rect2(ruler.position.x, h.ledger.sheet_r.position.y, ruler.size.x, ruler.position.y - h.ledger.sheet_r.position.y)   # over the ruler
		check(head.size() == 1 and str(head[0].t) == "Lance battery armed" and head[0].col == GS.MAP_EMBER
			and line.size() == 1 and str(line[0].t) == "Click enemy in arc to aim" and not str(line[0].t).ends_with("..."),
			"%s: over an open move plan the prompt says the gun is armed and to click an enemy in arc (%s / %s)" % [
				tag, str(head[0].t) if not head.is_empty() else "none", str(line[0].t) if not line.is_empty() else "none"])
		check(not head.is_empty() and not line.is_empty() and row.encloses(_rect(head[0])) and row.encloses(_rect(line[0]))
			and items.filter(func(it): return str(it.role) == "key").map(func(it): return str(it.t)) == ["1"] and items.any(func(it): return str(it.t) == "All Guns"),
			"%s: over the ruler, with the gun's number 1 and All guns" % tag)
		var all_hit: Array = h.ledger.hits.filter(func(x): return str(x.act) == "arm" and row.encloses(Rect2(x.r)))   # weapon rows arm too
		check(all_hit.size() == 1 and int(all_hit[0].arg) == 0, "%s: All guns is one hit that re-arms every gun" % tag)
		var big := Deck.big_hex(h.ledger)
		check(not big.is_empty() and big.hit.act == "confirm" and big.words == ["Move"] and h.ledger.orders_r.encloses(Rect2(big.hit.r)),
			"%s: the plan's Move keeps its place in the orders beside the prompt" % tag)
		var min_fs: float = items.reduce(func(m, it): return minf(m, float(it.size)), 999.0)
		check(_overlaps(items) == 0 and min_fs >= 17.0, "%s: zero overlaps, 17 px floor (%d, %.0f)" % [tag, _overlaps(items), min_fs])
		check(h.ledger.deck_rects().all(func(d): return Rect2(Vector2.ZERO, Vector2(root.size)).encloses(Rect2(d))),
			"%s: the deck and its prompt stay on screen" % tag)
		if not all_hit.is_empty():
			acts.clear()
			h.ledger._gui_input(_click(Rect2(all_hit[0].r).get_center(), true))
			h.ledger._gui_input(_click(Rect2(all_hit[0].r).get_center(), false))
			check(acts.size() == 1 and acts[0][0] == "arm" and int(acts[0][1]) == 0, "%s: a click on All guns sends arm 0 (%s)" % [tag, str(acts)])
		# A row past the six hotkeys must still have a clickable way back to all guns.
		_feed(h, _verb_card("Turn here (Enter)", true, {"i": 6, "name": "Aft battery"}), {})
		h.ledger.ensure_layout()
		var reset: Array = h.ledger.hits.filter(func(x): return x.act == "arm" and row.encloses(x.r))
		check(h.ledger.items.any(func(it): return it.t == "Aft battery armed")
			and h.ledger.items.any(func(it): return it.t == "Click enemy in arc to aim")
			and h.ledger.items.any(func(it): return it.t == "All Guns")
			and not h.ledger.items.any(func(it): return it.role == "key" and it.t == "7")
			and reset.size() == 1 and reset[0].arg == 6 and "7" not in reset[0].tip,
			"%s: slot seven has All guns and no invented shortcut" % tag)
		if not reset.is_empty():
			acts.clear()
			h.ledger._gui_input(_click(reset[0].r.get_center()))
			h.ledger._gui_input(_click(reset[0].r.get_center(), false))
			check(acts == [["arm", 6]], "%s: All guns resets the seventh slot" % tag)
	# issue 4320: the armed prompt is the console's only prompt; with nothing armed no how-to row stands in for it
	UiScale.set_player(1.0)
	h._rebuild()
	await _frames(1)
	for armed_now: Dictionary in [_armed(), {}]:
		_feed(h, _verb_card("", false, armed_now), {})
		await _frames(1)
		h.ledger.ensure_layout()
		var prompts: Array = h.ledger.items.filter(func(it): return str(it.role) in ["armed", "action_hint"]).map(func(it): return str(it.role))
		check(prompts == ([] if armed_now.is_empty() else ["armed"]), "armed: only an armed gun opens a prompt (%s)" % str(prompts))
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


# Issue 4830: the ruler keeps every gun's row while the wide target card shows its own row for the same gun. Both send one order.
func _gun_rows(b, wi: int) -> Array:
	var mine := func(x) -> bool: return int(x.get("wrow", -1)) == wi
	return [b.hud.ledger.hits.filter(mine), b.hud.target_card.hits.filter(mine) if b.hud.target_card.is_pinned() else []]


func _click_gun_row(b, wi: int, on_card: bool) -> void:
	var rows: Array = _gun_rows(b, wi)[int(on_card)]
	if rows.size() != 1:
		return
	var at: Vector2 = Rect2(rows[0].r).get_center()
	for pressed in [true, false]:
		if on_card:
			b.hud.target_card._on_pinned_gui_input(_click(at, pressed))
		else:
			b.hud.ledger._gui_input(_click(at, pressed))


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
			and not tc.fire_rect.has_area() and tc.has_fire_plan()
			and str(Deck.big_hex(b.hud.ledger).get("hit", {}).get("tip", "")).begins_with("Fire 2 guns (")
			and b.aims == picks and JSON.stringify(b.api.view()) == before,
			"live split: pinning either target keeps both picks and the one Fire in the orders says Fire 2 guns (%s)" % foe.id)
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
			and not b.hud.target_card.fire_rect.has_area() and b.hud.target_card.has_fire_plan()
			and str(b.hud.ledger._action().get("label", "")) == "Burn and fire" and b._hover_ship_info(burn_id).get("verb", "") == "Fire",
			"live burn: the Burn and fire target docks cleanly with consolidated deck BURN AND FIRE and click verb Fire")
		b._on_key(KEY_ESCAPE)
		await _wait_idle(b, 5000)
		check(b.atk == null and b.target == "" and b.aims.is_empty() and not b.hud.is_target_pinned(), "live burn: single Esc cleanly clears it")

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
			and deck_items.filter(func(it): return it.role == "key").map(func(it): return it.t) == [str(gun_i + 1)]
			and deck_items.any(func(it): return str(it.role) == "armed" and str(it.t).begins_with(gun_n.left(6)))
			and deck_items.any(func(it): return str(it.role) == "armed_hint"),
			"live armed: with a move planned and Teaching tips off, arming %s shows its prompt on the deck" % gun_n)
		check(_overlaps(deck_items) == 0, "live armed: zero overlaps among the deck's words (%d)" % _overlaps(deck_items))
		var reset: Array = b.hud.ledger.hits.filter(func(hit): return hit.act == "arm" and hit.r.end.y <= b.hud.ledger.weapons_r.position.y)
		check(reset.size() == 1 and b.hud.ledger.items.any(func(it): return it.t == gun_n + " armed")
			and b.hud.ledger.items.any(func(it): return it.t == "Click enemy in arc to aim"),
			"live armed: the prompt and All guns stand over the ruler, with the move still planned")
		if not reset.is_empty():
			b.hud.ledger._gui_input(_click(reset[0].r.get_center()))
			b.hud.ledger._gui_input(_click(reset[0].r.get_center(), false))
			b.hud.ledger.ensure_layout()
			check(b.armed == -1 and b.plan != null and not b.hud.ledger.items.any(func(it): return it.role == "armed"),
				"live armed: All guns clears the prompt and keeps the move")
			b._arm(gun_i)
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
	var want := "Fire " + str(b.VU[sid].weapons[b.aims[0].guns[0]].name) if guns == 1 else "Fire %d guns" % guns
	check(b._aimed(foe_id) and b._pinned_uid == foe_id and b.hud.is_target_pinned() and str(cta.get("verb", "")) == want
		and str((b._target_info(foe_id).get("fire", {}) as Dictionary).get("verb", "")) == want,
		"live fire: the first click aims and pins, and the plan verb reads %s (%s)" % [want, str(cta.get("verb", ""))])
	check(not b.hud.target_card.fire_rect.has_area() and b.hud.target_card.has_fire_plan(),
		"live fire: target card never duplicates the Fire button (single primary CTA in Orders deck)")
	b.hud.ledger.ensure_layout()
	var deck_label := str(b.hud.ledger._action().get("label", ""))
	check(deck_label == want and deck_label != "Confirm plan", "live fire: the deck's commit says %s, never Confirm plan" % deck_label)
	check(b._hover_ship_info(foe_id).get("verb", "") == "Fire" and TargetCard.click_phrase("Fire") == "Click again to fire",
		"live fire: once aimed and pinned the click verb is Fire (Click again to fire)")
	check(JSON.stringify(b.api.view()) == rules_before and b.batches.is_empty(), "live fire: aiming changed no rules state (RULEBOOK 9.17a)")
	# Empty off-board click closes pin only (Reopen verb); Esc cleanly clears aim too.
	b._hover_uid = foe_id
	_click_hex(b, 99999, 99999)
	await _wait_idle(b, 5000)
	check(TargetCard.click_phrase(b.hud.target_card.hover_data.get("verb", "")) == "Click to reopen",
		"live fire: empty click closes pin and offers to reopen the aimed card without moving the pointer")
	b._confirm(foe_id)
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	check(b._pinned_uid == foe_id and b._aimed(foe_id) and JSON.stringify(b.api.view()) == rules_before,
		"live fire: a stale card press and reopening do not spend the aim")
	# Inject only UI offers, never issue a ram.
	var offers: Dictionary = b._ui(sid)
	var saved := offers.duplicate()
	var off_id := str(enemies[1]["id"])
	offers.ram = {"target": foe_id}
	for special in ["ram", "blink", "nova"]:
		b.mode = special
		var verb: String = special.capitalize() if special in ["ram"] else ""
		check(b._click_verb(foe_id) == verb and b._click_verb(off_id).is_empty() and b._click_verb(sid).is_empty(),
			special + " never offers an ordinary shot")
	b.mode = ""
	offers.clear()
	offers.merge(saved)
	# Exercise the actual click path with a wing in the published view (issue 4128: entering wing_sel clears underlying aim).
	var wing: Dictionary = b.VU[str(rules.caps("player")[1].id)]
	var was_wing: bool = wing.squadron
	wing.squadron = true
	_click_hex(b, wing.q, wing.r)
	await _frames(2)
	b.hud.ledger.ensure_layout()
	check(b.wing_sel == wing.id and b._click_verb(foe_id) == "Strike" and b._click_verb(sid) == "Guard"
		and b.aims.is_empty() and not b.hud.target_card.fire_rect.has_area() and b.hud.ledger._action().get("label") == "Cancel wing",
		"wing selection clears underlying aim cleanly and labels the wing orders")
	b.hud.target_card.confirm_requested.emit()
	b._on_key(KEY_ENTER)
	wing.squadron = was_wing
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)
	check(b.wing_sel == "" and b.aims.is_empty() and JSON.stringify(b.api.view()) == rules_before,
		"wing orders cannot commit a stale shot and Esc returns cleanly to IDLE")

	# e. Track 1C (Issue 4128) regression suite: Space-guard, hover ghost freeze, RMB cancel, FSM leak guards,
	# weapon toggling while aimed, suppressed selected ShipPlate, and nova/e_spread float dedup.
	await _check_track_1c_regressions(b, shooter, foe, enemies)

	# Re-aim and verify second click on the aimed ship fires the plan.
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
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


func _rmb(p: Vector2, pressed: bool) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_RIGHT
	e.position = p
	e.global_position = p
	e.pressed = pressed
	return e


func _check_track_1c_regressions(b, shooter: Dictionary, foe: Dictionary, enemies: Array) -> void:
	var sid := str(shooter["id"])
	var foe_id := str(foe["id"])
	var fq := int(foe["q"])
	var fr := int(foe["r"])
	var rules_before := JSON.stringify(b.api.view())
	b.handed_t = -9.0

	# 1. Suppressed redundant 352 px full floating ShipPlate over selected ship (#003)
	b._ship_plates(Vector2(root.size), Vector2(-10, -10), true)
	var sel_plate = b.hud.plates.get(sid)
	check(sel_plate != null and not bool(sel_plate.full),
		"4128 #003: redundant full floating ShipPlate is suppressed on selected ship while bottom-left card shows it")

	# 2. Space-guard during MOVE_PLANNED, AIM_CONFIRMED, and MODE_TARGETING (#009)
	var open_hex := Vector2i(99999, 99999)
	var own := Vector2i(int(b.VU[sid]["q"]), int(b.VU[sid]["r"]))
	for c in b.board.cells:
		var cq := int(c.q)
		var cr := int(c.r)
		if Vector2i(cq, cr) != own and b.reach_map.has(b.board.key(cq, cr)) and b._unit_at(cq, cr).is_empty():
			open_hex = Vector2i(cq, cr)
			break
	check(open_hex.x != 99999, "4128 #009: found reachable move hex %s" % str(open_hex))
	if open_hex.x != 99999:
		_click_hex(b, open_hex.x, open_hex.y)
		await _wait_idle(b, 5000)
		b._on_key(KEY_G)
		await _frames(2)
		check(b.sel == sid and b.plan != null and b.batches.is_empty() and JSON.stringify(b.api.view()) == rules_before
			and b.hud.toast_lbl.text == "Confirm (Enter or Space) or cancel (Esc) first.",
			"4128 #009: End ship (G) is blocked during MOVE_PLANNED and displays a clear confirm/cancel hint")

		# 2b. Queued End ship while threat worker is busy + open plan must NOT queue or replay after Esc cancel
		b._threat_inputs.clear()
		b._threat_busy = true
		b._on_key(KEY_G)
		var queued_during_busy: bool = not b._threat_inputs.is_empty()
		b._threat_busy = false
		b._on_key(KEY_ESCAPE)
		b._replay_threat_inputs(b._gen)
		await _frames(2)
		check(not queued_during_busy and b.sel == sid and b.plan == null and b.batches.is_empty()
			and JSON.stringify(b.api.view()) == rules_before,
			"4128 #009: End ship while threat worker busy with open plan does not queue or replay after Esc cancel")

		# 3. Hover move-ghost lock during AIM_CONFIRMED & over HUD UI (#011)
		await _wait_idle(b, 5000)
		var open_sp: Vector2 = b.cam.unproject_position(b.board.hex_world(open_hex.x, open_hex.y, 0.0))
		b._on_hover(open_sp)
		check(b.arrow.visible, "4128 #011: hovering a reachable hex while IDLE shows the move arrow")
		b._on_hover(b.hud.ledger.orders_r.get_center())
		check(not b.arrow.visible and b._ghost_threat.is_empty(),
			"4128 #011: entering HUD UI clears stale board hover arrow and ghost threat immediately")
		_click_hex(b, fq, fr)
		await _wait_idle(b, 5000)
		var card_rect_before: Rect2 = b.hud.target_card.pinned_rect()
		b._on_hover(open_sp)
		await _frames(2)
		var card_rect_after: Rect2 = b.hud.target_card.pinned_rect()
		check(not b.arrow.visible and not b.path_line.visible and b._ghost_threat.is_empty()
			and card_rect_before == card_rect_after,
			"4128 #011: hovering reachable board hexes during AIM_CONFIRMED freezes move-ghost and stops target card dodging")

		# End ship blocked during AIM_CONFIRMED (Space confirms there: keycap_trim_4320_check.gd)
		b._on_key(KEY_G)
		await _frames(2)
		check(b.sel == sid and b._aimed(foe_id) and b.batches.is_empty() and JSON.stringify(b.api.view()) == rules_before,
			"4128 #009: End ship is blocked during AIM_CONFIRMED and never skips ship turn")

		# 3b. Q/E over a blue hex while _move_hover_locked() must NOT mutate hover_pick
		var alt_hex := open_hex
		for k in b.reach_alt:
			var kp: PackedStringArray = str(k).split(",")
			var v := Vector2i(int(kp[0]), int(kp[1]))
			if v != own and (b.reach_alt[k] as Array).size() >= 2:
				alt_hex = v
				break
		b.hover = alt_hex
		var hp_before: Dictionary = b.hover_pick.duplicate(true)
		var plan_steps_before_rot: int = b.plan_steps.size()
		b._on_key(KEY_E)
		await _frames(2)
		check(b.hover_pick == hp_before,
			"4128 #011: Q/E over a blue hex while _move_hover_locked() does not mutate hover_pick")
		if b.plan_steps.size() > plan_steps_before_rot:
			b._on_key(KEY_BACKSPACE)
			await _frames(2)

		# 4. Weapon toggling while target is aimed (deck weapon row click + Backspace syncs toggle & _pinned_uid)
		var init_guns: Array = (b.aims[0]["guns"] as Array).duplicate()
		if init_guns.size() >= 2:
			var drop_wi: int = int(init_guns[0])
			b.hud.ledger.ensure_layout()
			var toggles := func(rows: Array) -> bool: return rows.all(func(side): return side.size() == 1 and str(side[0].act) == "toggle_weapon")
			var gun_hits := _gun_rows(b, drop_wi)
			check(toggles.call(gun_hits), "4128: an aimed gun has one row on the ruler and one on its card, and each takes it out of the volley (%s)" % str(gun_hits))
			_click_gun_row(b, drop_wi, false)
			await _frames(2)
			var after_drop: Array = b.aims[0]["guns"]
			var tc_off: Array = b.hud.target_card.items.filter(func(it): return str(it.role) == "weapon_off" and str(it.t) == "OFF")
			check(after_drop.size() == init_guns.size() - 1 and not (drop_wi in after_drop) and not tc_off.is_empty(),
				"4128: clicking a weapon row removes that gun from the aimed volley and shows OFF row")
			b.hud.ledger.ensure_layout()
			check(toggles.call(_gun_rows(b, drop_wi)), "4128: both rows of an excluded gun add it back")
			_click_gun_row(b, drop_wi, true)
			await _frames(2)
			check((b.aims[0]["guns"] as Array).size() == init_guns.size() and (drop_wi in b.aims[0]["guns"]),
				"4128: clicking the OFF weapon row adds that gun back into the volley")
			b._on_key(KEY_BACKSPACE)
			b._on_key(KEY_BACKSPACE)
			await _frames(2)
			check((b.aims[0]["guns"] as Array) == init_guns, "4128: Backspace steps back weapon toggles cleanly")

		# Backspace from aim syncs _pinned_uid (unpins target card when aim is undone)
		b._on_key(KEY_BACKSPACE)
		await _frames(2)
		check(b.aims.is_empty() and b.target == "" and b._pinned_uid == "" and not b.hud.is_target_pinned(),
			"4128 FSM: Backspace undo of aim syncs _pinned_uid and unpins target card")

		# 5. Quick right-click (<= 6 px) cancels cleanly vs orbit drag (> 6 px) does NOT cancel
		_click_hex(b, fq, fr)
		await _wait_idle(b, 5000)
		var rstart := Vector2(640, 420)
		b._input(_rmb(rstart, true))
		var rdrag := InputEventMouseMotion.new()
		rdrag.position = rstart + Vector2(24, 0)
		rdrag.relative = Vector2(24, 0)
		b._input(rdrag)
		b._input(_rmb(rstart + Vector2(24, 0), false))
		await _frames(2)
		check(b._aimed(foe_id) and b.hud.is_target_pinned(),
			"4128 RMB: orbit right-drag (> 6 px) does not cancel open aim")
		b._input(_rmb(rstart, true))
		b._input(_rmb(rstart + Vector2(2, 1), false))
		await _frames(2)
		check(b.aims.is_empty() and b.target == "" and b._pinned_uid == "" and not b.hud.is_target_pinned(),
			"4128 RMB: quick right-click (<= 6 px) cleanly cancels aim and closes card")

		# 6. FSM mode isolation: Q/E, B, 1-6, Backspace, End ship gated during MODE_TARGETING; ram off-target returns; cmd_armed_t reset
		b.cmd_armed_t = Time.get_ticks_msec() / 1000.0
		_click_hex(b, open_hex.x, open_hex.y)
		await _wait_idle(b, 5000)
		var offers: Dictionary = b._ui(sid)
		var old_ram = offers.get("ram")
		offers.ram = {"target": foe_id, "path": [], "dmg": 5, "soak": 1, "recoil": 3, "section": "prow"}
		b._ram_press()
		await _frames(2)
		check(b.mode == "ram" and b.plan == null and b.aims.is_empty() and b.cmd_armed_t < 0.0,
			"4128 FSM: entering targeting mode clears underlying plan and resets cmd_armed_t")
		b._on_key(KEY_Q)
		b._on_key(KEY_E)
		b._on_key(KEY_B)
		b._on_key(KEY_1)
		b._on_key(KEY_BACKSPACE)
		b._on_key(KEY_G)
		await _frames(2)
		check(b.mode == "ram" and b.plan == null and b.armed == -1 and b.sel == sid and b.batches.is_empty(),
			"4128 FSM: Q/E, B, 1-6, Backspace and End ship are gated during MODE_TARGETING")
		# Off-target click during ram cancels ram AND returns (does NOT fall through to plan a move on open_hex!)
		_click_hex(b, open_hex.x, open_hex.y)
		await _frames(2)
		check(b.mode == "" and b.plan == null and b.aims.is_empty() and b.batches.is_empty(),
			"4128 FSM: off-target click during mode == 'ram' cancels ram and returns without fallthrough")
		offers.ram = old_ram

	# 6b. Issue 5147 (Tier 2 property sequence): vary hover order, relay placement (on/adjacent/away/none),
	# off-target kinds (ready/burn/no_burn) and click-cancel order across 21 deterministic seeded trials.
	check(enemies.size() >= 3, "5147 ram hint: scenario has armed target, ready off-target, and burn off-target")
	if enemies.size() >= 3:
		var ready_foe: Dictionary = enemies[1]
		var burn_foe: Dictionary = enemies[2]
		var b_pos0 := Vector2i(int(burn_foe["q"]), int(burn_foe["r"]))
		var dir: Array = b.api.R.DIRS[int(shooter["facing"])]
		var dir_v := Vector2i(int(dir[0]), int(dir[1]))
		var max_r := 0
		for w in shooter["weapons"]:
			if str(w.get("k", "")) != "flak":
				max_r = maxi(max_r, int(w["r"]))
		burn_foe.merge({"q": int(shooter["q"]) + (max_r + 1) * dir_v.x, "r": int(shooter["r"]) + (max_r + 1) * dir_v.y}, true)
		b._ui_cache.clear()
		b._sync(b.api.view())
		var ram_rules := JSON.stringify(b.api.view())
		var move_was = b.VU[sid].get("moveLeft")
		check(not b._firing_set(str(ready_foe["id"])).is_empty() and b._firing_set(str(burn_foe["id"])).is_empty()
			and b._attack_move(str(burn_foe["id"])) != null and int(move_was) > 0,
			"5147 ram hint: fixtures cover ready-guns, burn-only, and no-burn off-target branches")
		var ready_hex := Vector2i(int(ready_foe["q"]), int(ready_foe["r"]))
		var burn_hex := Vector2i(int(burn_foe["q"]), int(burn_foe["r"]))
		var away_hex := Vector2i(int(shooter["q"]), int(shooter["r"]))
		for c in b.board.cells:
			var cq := int(c.q)
			var cr := int(c.r)
			if (Battle._hex_d(cq, cr, fq, fr) >= 3 and Battle._hex_d(cq, cr, ready_hex.x, ready_hex.y) >= 3
				and Battle._hex_d(cq, cr, burn_hex.x, burn_hex.y) >= 3):
				away_hex = Vector2i(cq, cr)
				break
		var relay_cases: Array = [null, away_hex, Vector2i(fq, fr), ready_hex, ready_hex - dir_v, burn_hex, burn_hex - dir_v]
		var no_other := func(t: String) -> bool:
			return (not t.contains("Click to aim") and not t.contains("Click again to fire")
				and not t.contains("Click to reopen") and not t.contains("Click to plan a burn"))
		var footer_ok := func(t: String, rhex: Variant, u_hex: Vector2i, anchor: String) -> bool:
			var dist := -1 if rhex == null else Battle._hex_d(u_hex.x, u_hex.y, (rhex as Vector2i).x, (rhex as Vector2i).y)
			if dist == 0:
				return (t.contains("[color=%s]Relay[/color]" % Battle.RELAY_COL) and t.contains(Battle.RELAY_RULE)
					and not t.contains("Next to the relay") and (anchor == "" or t.find(anchor) < t.find(Battle.RELAY_RULE)))
			if dist == 1:
				return (t.contains("Next to the relay") and t.contains(Battle.RELAY_RULE)
					and (anchor == "" or t.find(anchor) < t.find(Battle.RELAY_RULE)))
			return not t.contains("Relay") and not t.contains("Next to the relay") and not t.contains(Battle.RELAY_RULE)
		var eval_hover := func(kind: String, ram_on: bool, rhex: Variant) -> String:
			var u: Dictionary = foe if kind == "target" else (ready_foe if kind == "ready" else burn_foe)
			var uid := str(u["id"])
			var u_hex := Vector2i(int(u["q"]), int(u["r"]))
			b.VU[sid]["moveLeft"] = 0 if kind == "no_burn" else move_was
			b.hover = u_hex
			var tip := str(b._tip())
			var verb := str(b._click_verb(uid))
			b.VU[sid]["moveLeft"] = move_was
			var ok := false
			if ram_on:
				if kind == "target":
					ok = (tip.contains("recoil") and tip.contains("Click the target or press")
						and not tip.contains("Click to cancel Ram.") and no_other.call(tip) and verb == "Ram")
				else:
					var lead_ok := tip.begins_with("[b]About ") if kind == "ready" else tip.begins_with("[b]0 damage[/b]")
					ok = (lead_ok and tip.count("Click to cancel Ram.") == 1
						and tip.find(str(u["name"])) >= 0 and tip.find(str(u["name"])) < tip.find("Click to cancel Ram.")
						and no_other.call(tip) and footer_ok.call(tip, rhex, u_hex, "Click to cancel Ram.") and verb.is_empty())
			elif kind in ["target", "ready"]:
				ok = (tip.contains("Click to aim") and not tip.contains("Click to cancel Ram.")
					and footer_ok.call(tip, rhex, u_hex, "Click to aim") and verb == "Aim")
			elif kind == "burn":
				ok = (tip.contains("Click to plan a burn") and not tip.contains("Click to cancel Ram.")
					and footer_ok.call(tip, rhex, u_hex, "Click to plan a burn") and verb == "Burn and aim")
			else:
				ok = (tip.begins_with("[b]0 damage[/b]") and no_other.call(tip)
					and not tip.contains("Click to cancel Ram.") and footer_ok.call(tip, rhex, u_hex, "") and verb == "Pin")
			return "" if ok else "kind=%s ram=%s rhex=%s verb=%s tip=%s" % [kind, str(ram_on), str(rhex), verb, tip]
		var ram_offers: Dictionary = b._ui(sid)
		var prev_ram = ram_offers.get("ram")
		ram_offers["ram"] = {"target": foe_id, "path": [], "dmg": 5, "soak": 1, "recoil": 3, "section": "prow"}
		var old_obj = b.V.get("obj")
		var rng := RandomNumberGenerator.new()
		rng.seed = 5147
		var shuffle := func(arr: Array) -> Array:
			var out := arr.duplicate()
			for i in range(out.size() - 1, 0, -1):
				var j := rng.randi_range(0, i)
				var tmp = out[i]
				out[i] = out[j]
				out[j] = tmp
			return out
		var off_kinds := ["ready", "burn", "no_burn"]
		var click_plan: Array = []
		for _blk in 7:
			click_plan.append_array(shuffle.call(off_kinds))
		var ram_hover_bad := ""
		var click_bad := ""
		var plain_hover_bad := ""
		var ram_checks := 0
		var plain_checks := 0
		var click_checks := 0
		for trial in range(21):
			var rhex: Variant = relay_cases[trial % relay_cases.size()]
			b.V["obj"] = {"type": "rout"} if rhex == null else {"type": "hold", "hex": {"q": (rhex as Vector2i).x, "r": (rhex as Vector2i).y}, "score": 1, "escore": 2}
			b._ram_press()
			await _frames(1)
			if b.mode != "ram" and click_bad == "":
				click_bad = "trial %d failed to arm ram" % trial
			for rk in shuffle.call(["target", "ready", "burn", "no_burn"]):
				ram_checks += 1
				var rerr := str(eval_hover.call(str(rk), true, rhex))
				if rerr != "" and ram_hover_bad == "":
					ram_hover_bad = "trial %d %s" % [trial, rerr]
			var ckind := str(click_plan[trial])
			var cu: Dictionary = ready_foe if ckind == "ready" else burn_foe
			b.VU[sid]["moveLeft"] = 0 if ckind == "no_burn" else move_was
			_click_hex(b, int(cu["q"]), int(cu["r"]))
			await _frames(1)
			b.VU[sid]["moveLeft"] = move_was
			click_checks += 1
			if not (b.mode == "" and b.sel == sid and b.plan == null and b.atk == null and b.aims.is_empty()
				and b.target == "" and b._pinned_uid == "" and not b.hud.is_target_pinned()
				and b.batches.is_empty() and JSON.stringify(b.api.view()) == ram_rules) and click_bad == "":
				click_bad = "trial %d click=%s mode=%s sel=%s pin=%s" % [trial, ckind, b.mode, b.sel, b._pinned_uid]
			for pk in shuffle.call(["target", "ready", "burn", "no_burn"]):
				plain_checks += 1
				var perr := str(eval_hover.call(str(pk), false, rhex))
				if perr != "" and plain_hover_bad == "":
					plain_hover_bad = "trial %d %s" % [trial, perr]
		b.V["obj"] = old_obj
		ram_offers["ram"] = prev_ram
		burn_foe.merge({"q": b_pos0.x, "r": b_pos0.y}, true)
		b._ui_cache.clear()
		b._sync(b.api.view())
		check(ram_checks == 84 and ram_hover_bad == "",
			"5147 property: %d Ram-armed hovers across varied order, off-target kinds and relay positions passed (%s)" % [ram_checks, ram_hover_bad])
		check(click_checks == 21 and click_bad == "",
			"5147 property: %d off-target clicks across ready/burn/no_burn cancelled Ram cleanly without mutating rules (%s)" % [click_checks, click_bad])
		check(plain_checks == 84 and plain_hover_bad == "",
			"5147 property: %d non-Ram hovers kept exact aim, burn, no-burn and relay prompts intact (%s)" % [plain_checks, plain_hover_bad])

	# 7. Nova & e_spread float dedup + zero "-0" float suppression (#003)
	var nova_evs := [
		{"t": "hit", "target": foe_id, "shield": 12.0, "hull": 8.0, "float": true},
		{"t": "float", "unit": foe_id, "text": "−12", "color": "#7fd6c8", "dy": -18.0},
		{"t": "float", "unit": foe_id, "text": "−8", "color": "#ff7a6e", "dy": 0.0},
	]
	check(Battle.hit_echoes(nova_evs, 0) == [1, 2],
		"4128 #003: hit_echoes deduplicates nova shield and hull floats (%s)" % str(Battle.hit_echoes(nova_evs, 0)))
	var spread_zero_evs := [
		{"t": "hit", "target": foe_id, "shield": 10.0, "hull": 0.0, "float": true},
		{"t": "float", "unit": foe_id, "text": "Spread Pattern: −0", "color": "#ff9f3a", "dy": -20.0},
	]
	check(Battle.hit_echoes(spread_zero_evs, 0) == [1]
		and Battle._is_zero_damage_float("−0") and Battle._is_zero_damage_float("-0")
		and Battle._is_zero_damage_float("Spread Pattern: −0") and not Battle._is_zero_damage_float("−12 hull"),
		"4128 #003: e_spread echo dedup and zero-damage float suppression prevent -0 / −0 callouts")
	var floats_before: int = b.floats.size()
	b._rules_float(foe_id, "−0", "#ff7a6e", 0.0)
	b._rules_float(foe_id, "Spread Pattern: −0", "#ff9f3a", -20.0)
	b._float_hit(foe_id, 0.4, 0.2, false)
	check(b.floats.size() == floats_before,
		"4128 #003: _rules_float and _float_hit never emit -0 / −0 floats when shields absorb splash")
	b._batch_callout_seen.clear()
	b._float_hit(foe_id, 12.0, 8.0, false)
	check(b.floats.size() > floats_before, "4407: a real hit still says its damage")
	b._set_overlay("off", "float_text_mode")
	floats_before = b.floats.size()
	b._batch_callout_seen.clear()
	b._float_hit(foe_id, 12.0, 8.0, true)
	b._rules_float(foe_id, "Engines destroyed", "#f0b35a", -36.0)
	check(b.floats.size() == floats_before, "4407: with Floating Combat Text off no hit, critical or section loss draws")
	b._set_overlay("compact", "float_text_mode")
