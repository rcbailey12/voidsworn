extends SceneTree
## Issue 4596 (UI-BIBLE-LOCK-1 Wave 2A, Refs 4366): the target card's E3 pills and the ultrawide safe band (Ryan's pick 10A).
##   1. Every deciding figure on the card is a pill from the kit: its shield, its hull, the volley's damage, what that should
##      do ("Likely destroys") and the return fire, each in its own tone behind its own icon. A gun's row leads with its
##      weapon icon, and a click on any part of the row toggles that gun once.
##   2. Nothing is clipped or touches at seven window sizes, and a row holds at most three pills.
##   3. Every hover is one or two plain ASCII sentences in the game's own terms, on made-up cards and on real battles.
##   4. The corner panels stand on one centred band on an ultrawide window, in ledger.gd and hud.gd alike. At 16:9 every panel
##      is where it was before the band (the positions below were read off the build before it).
##   5. P2-8 the deploy grid's lines scale, P2-10 a hover card clears the Log where the Log really is, P2-11 the terrain key
##      stops at 60% of the window and no part leaves the screen, P2-12 1024x768 takes the compact deck.
##   6. Refreshing, re-pinning and closing the card leaves no node behind.
## Run: godot --headless --path godot --script res://ui/battle/test/target_card_ui_bible_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const HUD := preload("res://ui/battle/hud.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const DeployGrid := preload("res://ui/battle/deploy_grid.gd")
const ShipSections := preload("res://ui/battle/ship_section_state.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const WINDOWS := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160),
	Vector2i(3440, 1440), Vector2i(5120, 1440)]
const SCALES := [0.8, 1.0, 1.4]
const PANELS := ["ship_r", "orders_r", "turn_r", "foe_r", "log_r", "rail_r", "dock_slot"]
# Read at 1.0x from main d2f24d4e42, before the safe band: the panels above, in order.
const BEFORE := {
	Vector2i(1280, 720): [[12, 595, 285, 116], [943, 454, 325, 257], [12, 12, 204.8, 120], [1115, 50, 153, 54], [948, 283, 320, 79], [12, 137, 204.8, 267], [305, 595, 630, 116]],
	Vector2i(1920, 1080): [[18, 892, 428, 174], [1414, 678, 488, 388], [18, 18, 307.2, 180], [1672, 74, 230, 80], [1422, 419, 480, 119], [18, 206, 307.2, 403], [458, 892, 944, 174]],
	Vector2i(2560, 1440): [[24, 1189, 571, 232], [1885, 902, 651, 519], [24, 24, 409.6, 240], [2229, 98, 307, 106], [1896, 521, 640, 193], [24, 275, 409.6, 539], [611, 1189, 1258, 232]],
	Vector2i(3840, 2160): [[36, 1784, 856, 348], [2828, 1356, 976, 776], [36, 36, 614.4, 354], [3345, 148, 459, 158], [2844, 838, 960, 238], [36, 406, 614.4, 806], [916, 1784, 1888, 348]],
}
# What the voice of RULEBOOK 9.21 keeps out of a hover, over and above plain ASCII.
const BANNED := ["armour", "squadron", "accuracy", "bearing", "bears", ";", "!", "|", "--", " she ", " her ", "vs shield", "vs armor", "EXPECTED", "DMG", "Arc:", "about 0 "]

var fails := 0
var passed := 0


func _init() -> void:
	Guard.arm(self, "target_card_ui_bible_check", 120.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 2) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	await _frames()
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	for window: Vector2i in WINDOWS:
		for player: float in SCALES:
			var h := await _hud(window, player)
			var tag := "%dx%d at %.1f" % [window.x, window.y, player]
			_check_band(h, tag, player)
			await _check_card(h, tag)
			await _free(h)
	var h := await _hud(Vector2i(1920, 1080), 1.0)
	await _check_outcomes(h)
	await _check_clicks(h)
	await _check_hovers(h)
	await _check_real_battles(h)
	_check_nodes(h)
	await _free(h)
	_check_deploy_grid()
	await _check_hover_place()
	await _check_key()
	await _check_compact()
	UiScale.set_player(1.0)
	await _frames(3)
	check(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) <= orphans, "no orphan node is left (%d before, %d after)" % [
		orphans, int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))])
	print("target_card_ui_bible_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- the fixtures

func _hud(window: Vector2i, player: float) -> HUD:
	root.size = window
	UiScale.set_player(player)
	var h := HUD.new()
	root.add_child(h)
	await _frames()
	_feed(h)
	return h


func _free(h: HUD) -> void:
	h.queue_free()
	await _frames()


func _secs() -> Array:
	return [{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 17, "max": 17}, {"label": "MID", "fraction": 0.62, "lost": false, "hp": 25, "max": 40},
		{"label": "ENG", "fraction": 1.0, "lost": false, "hp": 14, "max": 14}]


func _feed(h: HUD) -> void:
	h.set_info({"foe_name": "the Glasswrights", "foe_ships": 4, "heat": 3})
	h.set_command("Fire for effect", true)
	h.set_top(1, "Your turn (3 ready)", "Objective: hold the relay unopposed 1/3 (them 0/3), or break their fleet", "End ship (Space)", true, false, false, "Win: x")
	var fleet := []
	for i in 6:
		fleet.append({"id": "p%d" % i, "name": "Noon Kept %d" % i, "cls": "Picket", "code": "C14s_23", "hp": 56, "maxHp": 56, "shMax": 55, "shp": 43, "status": "Up",
			"sel": i == 0, "done": false, "flag": i == 0, "new": false, "danger": 1})
	h.set_roster(fleet)
	var guns := []
	for g in [["Null cannon", "F", 29], ["Heavy sear flank battery", "F", 57], ["Corona arc", "P", 68]]:
		guns.append({"i": guns.size(), "name": g[0], "arc": g[1], "hit": g[2], "kind": "battery", "range": 5, "distance": 4, "why": "", "ready": true,
			"dmg": 5, "cost": "free", "desc": "x"})
	h.set_panel({"name": "Noon Kept", "cls": "Eclipse cruiser", "side": "player", "flag": true, "hp": 56, "maxHp": 56, "sh": [12, 15, 20, 11], "shMax": 80, "shp": 73,
		"code": "C14s_23", "sections": _secs(), "stats": "", "captain": "Captain Ilsa Marr", "move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 1,
		"flags": "Braced.", "section_losses": PackedStringArray(["Mid lost: Sear battery, shield generator disabled."]),
		"captain_data": {"full_name": "Ilsa Marr", "callsign": "Cinder", "trait_line": "Concentrated fire improves weapon damage this turn."},
		"weapons": guns, "orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "x"}, {"text": "Fade", "act": "ability", "ability": "surge", "on": true, "tip": "x"},
			{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]})
	h.set_target({})
	h.set_card({"name": "Noon Kept", "cls": "x", "flag": true, "tag": "ACTING", "more": "", "steps": [], "hint": "x", "say": "x", "planned": true,
		"cue": "", "aim": false, "teach": true, "buttons": [{"text": "Fire 2 guns (Enter)", "act": "confirm", "on": true, "primary": true},
		{"text": "Clear plan (Esc)", "act": "cancel", "on": true}, {"text": "Next ship (Tab)", "act": "next", "on": true, "big": true},
		{"text": "End ship (Space)", "act": "end", "on": true, "big": true}, {"text": "Step back (Backspace)", "act": "undo", "on": true, "tip": "x"}]})
	h.set_phase("player", "", -1.0, {})
	for i in 4:
		h.add_log("Contact: Meridian Directorate, 2 ships on the scanners. Line %d." % i, "e")
	h.ledger.ensure_layout()


# An aimed enemy: 37 of 71 hull behind 13 of 20 shield, two guns on it, and its own guns able to answer.
func _foe(more := {}) -> Dictionary:
	var d := {"id": "e0", "name": "Glasswright Prism", "side": "enemy", "cls": "Cruiser", "code": "I8_37", "hunter": false, "hp": 37.0, "maxHp": 71.0,
		"sh": [9, 4, 2, 4], "shp": 13.0, "shMax": 20.0, "arm": 20, "ev": 10, "sections": _secs(), "quad": 0, "trait": "Hit each turn to prevent refill",
		"regen_tag": "+3/rd · RISES", "regen_tip": "Repairs 3 hull each round.", "hull_regen": 3, "section_names": HudModel.section_names({"weapons": [{"arc": "F"}, {"arc": "P"}], "shMax": 20}),
		"called": {"sec": "", "crit": 15, "aim": 10, "secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": true}]}, "can_call": true,
		"weapon_odds": [
			{"i": 0, "name": "Oath lance", "kind": "lance", "arc": "F", "ready_fire": true, "hit": 82, "dmg": 18, "shots": 1, "dmg_mult": 22, "why": "range 88, evasion -6 = 82%",
				"equation": "DMG 22 = 16 +4 rear +2 skill", "best": true, "sh_take": 5.0, "hl_take": 13.0, "sh_mark": &"full", "arm_mark": &"full",
				"sh_tip": "60% of its damage passes the shield", "arm_tip": "armor cuts 5% of each hull hit"},
			{"i": 1, "name": "Heavy sear flank battery", "kind": "battery", "arc": "P", "ready_fire": true, "hit": 68, "dmg": 16, "shots": 3, "dmg_mult": 8, "why": "range 74, evasion -6 = 68%",
				"equation": "", "best": false, "sh_take": 1.0, "hl_take": 15.0, "sh_mark": &"part", "arm_mark": &"stop",
				"sh_tip": "30% of its damage passes the shield", "arm_tip": "armor cuts 28% of each hull hit"},
			{"i": 2, "name": "Spark flak", "kind": "flak", "arc": "T", "ready_fire": false, "hit": -1, "dmg": 0, "why": "", "reason": "Point defense", "best": false}],
		"bearing": 2, "hit": 82, "exp_shields": 6, "exp_hull": 28, "los_blocked": false, "los_text": "", "line": "", "defenses": "Armor 20%, evasion 10",
		"returns": {"wi": 0, "gun": "Prism lance", "hit": 62, "dmg": 18, "guns": 2}, "fire": {"verb": "Fire 2 guns"}}
	d.merge(more, true)
	return d


func _pin(h: HUD, d: Dictionary) -> void:
	var mid := Vector2(root.size) * Vector2(0.5, 0.35)
	h.pin_target(d, mid, Rect2(mid, Vector2(80, 60)))
	await _frames(1)
	h.ledger.ensure_layout()


func _pill(h: HUD, kind: String) -> Dictionary:
	var found: Array = h.target_card.pills.filter(func(p): return p.kind == kind)
	return found[0] if found.size() == 1 else {}


# What the kit's own labels print, so the check reads the screen and not the card's notes about it.
func _said(pill: Dictionary) -> String:
	if pill.is_empty():
		return ""
	return " ".join(pill.node.get_child(0).get_children().filter(func(c): return c is Label).map(func(c): return c.text))


func _rect(it: Dictionary) -> Rect2:
	return Rect2(it.x, it.y, it.w, it.h)


# ---------------------------------------------------------------- 1 and 2. the pills

func _check_card(h: HUD, tag: String) -> void:
	await _pin(h, _foe())
	var tc = h.target_card
	var k: float = h.k
	check(_said(_pill(h, "sh")) in ["13 / 20 shield", "13 shield"] and _said(_pill(h, "hull")) in ["37 / 71 hull", "37 hull"] and _said(_pill(h, "volley")) == "34 damage"
		and _said(_pill(h, "outcome")) == "May destroy" and _said(_pill(h, "returns")) == "18 return fire",
		"%s: the pills say what they should (%s)" % [tag, tc.pills.map(_said)])
	var inside := Rect2(Vector2.ZERO, tc.pinned_card.size)
	var words: Array = tc.items.filter(func(it): return not it.get("pill", false)).map(_rect)
	var solid: Array = words + tc.section_chips.values() + tc.meters.map(func(m): return m.bar) + tc.gun_icons.map(func(g): return g.r) + [tc.close_rect, tc._well_rect]
	var bad := []
	var rows := {}
	for p: Dictionary in tc.pills:
		var node: PanelContainer = p.node
		var row: Control = node.get_child(0)
		var r: Rect2 = p.r
		rows[r.position.y] = int(rows.get(r.position.y, 0)) + 1
		var kit: bool = node.has_meta("t3_e3_pill") and node.get_meta("t3_pill_tone", null) == p.tone and node.visible and Rect2(node.position, node.size) == r
		var whole: bool = r.size.y >= Kit.PILL_HEIGHT * k - 1.0 and node.size.x >= node.get_combined_minimum_size().x and row.get_children().all(func(c: Control) -> bool:
			return c.size.x >= c.get_combined_minimum_size().x - 0.5 and Rect2(Vector2.ZERO, node.size).encloses(Rect2(row.position + c.position, c.size)))
		var apart: bool = solid.all(func(o): return not r.grow(-0.5).intersects(o)) and tc.pills.all(func(o): return is_same(o, p) or not r.grow(Kit.PILL_INTERNAL_GAP * k * 0.5).intersects(o.r))
		if not kit or not whole or not apart or not inside.encloses(r):
			bad.append([p.kind, r, kit, whole, apart])
	check(bad.is_empty(), "%s: every pill is the kit's own, whole, inside the card and clear of its neighbours (%s)" % [tag, bad])
	check(rows.values().max() <= 3, "%s: at most three pills in a row (%s)" % [tag, rows])
	check(tc.items.all(func(it): return inside.encloses(_rect(it)) and float(it.size) >= 17.0 and not str(it.t).ends_with("...")), "%s: every word is whole and 17 px or more" % tag)
	var card: Rect2 = tc.pinned_rect()
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(card) and not h.ledger.blockers.any(func(b): return b.grow(-0.5).intersects(card.grow(-0.5))),
		"%s: the card %s is on screen and covers no panel" % [tag, card])
	if tc.wide:
		check(tc.gun_icons.map(func(g): return g.id) == ["lance", "battery"] and tc.gun_icons.all(func(g): return words.all(func(w): return not g.r.intersects(w))),
			"%s: each gun's row leads with its weapon icon (%s)" % [tag, tc.gun_icons])
	else:
		check(_said(_pill(h, "best")) == "82% to hit" or (tc.squeeze > 0 and h.ledger.hits.filter(func(x): return x.act == "arm").size() == 3),
			"%s: the stacked card keeps the best hit chance, or leaves it to the gun list beside it when the room runs out" % tag)
	check(not h.ledger.dock_raised or card.size.y <= h.ledger.dock_room() or tc.squeeze == 2, "%s: a card over the Ship Card uses every step it has to fit its room (%.0f in %.0f)" % [tag, card.size.y, h.ledger.dock_room()])
	h.unpin_target()


func _check_outcomes(h: HUD) -> void:
	var sure := func(sh: float, hl: float) -> Array:
		return [{"i": 0, "name": "Oath lance", "kind": "lance", "arc": "F", "ready_fire": true, "hit": 100, "dmg": 20, "shots": 1, "dmg_mult": int(sh + hl), "why": "", "best": true, "sh_take": sh, "hl_take": hl}]
	var likely := func(sh: float, hl: float, full: int) -> Array:
		return [{"i": 0, "name": "Oath lance", "kind": "lance", "arc": "F", "ready_fire": true, "hit": 62, "dmg": int(sh + hl), "shots": 2, "dmg_mult": full, "why": "", "best": true, "sh_take": sh, "hl_take": hl}]
	for case: Array in [
			[sure.call(13.0, 40.0), "Destroys", &"good", "breach"], [likely.call(13.0, 40.0, 40), "Likely destroys", &"good", "breach"], [likely.call(13.0, 24.0, 40), "May destroy", &"good", "breach"],
			[sure.call(13.0, 2.0), "Breaks shields", &"shield", "shield_break"], [likely.call(13.0, 2.0, 12), "Likely breaks shields", &"shield", "shield_break"],
			[likely.call(9.0, 0.0, 8), "May break shields", &"shield", "shield_break"], [likely.call(3.0, 0.0, 2), "", &"", ""]]:
		await _pin(h, _foe({"weapon_odds": case[0], "bearing": 1}))
		var p := _pill(h, "outcome")
		check(_said(p) == case[1] and (p.is_empty() or (p.tone == case[2] and p.icon == case[3])), "outcome: %s (got %s, %s)" % [case[1], _said(p), h.target_card.forecast])
	await _pin(h, _foe())
	var volley := _pill(h, "volley")
	var cost := _pill(h, "returns")
	check(volley.tone == &"neutral" and volley.icon == "blast" and cost.tone == &"bad" and cost.icon == "warn" and volley.r.position.y <= cost.r.position.y,
		"the damage reads first in a plain tone and the return fire warns after it")
	var kinds: Array = h.target_card.pills.map(func(p): return p.kind)
	check(_said(_pill(h, "arc")) in ["2 in arc", ""] and kinds.slice(0, 2) == ["sh", "hull"], "the arc count says In arc, after the ship's own pills (%s)" % [kinds])
	await _pin(h, _foe({"returns": {"wi": 0, "gun": "Ion lance", "hit": 52, "dmg": 0, "guns": 1}}))
	check(_said(_pill(h, "returns")) == "52% return fire", "a gun that does no damage shows its odds")
	await _pin(h, _foe({"returns": {}}))
	check(_pill(h, "returns").is_empty(), "no return fire, no pill")
	var idle := [{"i": 0, "name": "Sear battery", "kind": "battery", "arc": "P", "ready_fire": false, "hit": -1, "dmg": 0, "reason": "Out of range (16 hexes, range 5)"},
		{"i": 1, "name": "Oath lance", "kind": "lance", "arc": "F", "ready_fire": false, "hit": -1, "dmg": 0, "reason": "No line of sight"}]
	for blocked: bool in [true, false]:
		await _pin(h, _foe({"weapon_odds": idle, "bearing": 0, "los_blocked": blocked, "los_text": "Blocked by the wreck." if blocked else "", "exp_shields": 0, "exp_hull": 0}))
		var los := _pill(h, "los")
		check(_said(los) == ("Line blocked" if blocked else "No shot") and los.tone == &"warn" and _pill(h, "volley").is_empty()
			and str(los.tip).contains("Sear battery is out of range (16 hexes, range 5) and Oath lance has no line of sight."), "%s: one warning pill, each gun's reason on hover (%s)" % [_said(los), los.get("tip")])


# A click on the icon, a trait, the name or the hit chance is a click on the gun, once.
func _check_clicks(h: HUD) -> void:
	await _pin(h, _foe())
	var tc = h.target_card
	var said: Array[int] = []
	tc.weapon_toggled.connect(func(i: int) -> void: said.append(i))
	check(tc.wide and tc.hits.filter(func(x): return x.act == "toggle_weapon").size() == 2, "one toggle a gun row")
	check([0, 1].all(func(i): return tc.hits.filter(func(x): return int(x.get("wrow", -1)) == i).size() == 1), "one row a gun, whatever its parts say (issue 4302)")
	var row: Rect2 = tc.hits.filter(func(x): return x.act == "toggle_weapon")[0].r
	var spots: Array = [tc.gun_icons[0].r.get_center(), row.get_center(), Vector2(row.end.x - 4.0, row.get_center().y)] + tc.trait_icons.map(func(t): return t.r.get_center())
	for at: Vector2 in spots:
		for down in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_LEFT
			ev.position = at
			ev.pressed = down
			tc._on_pinned_gui_input(ev)
	check(spots.size() == 5 and said == [0, 0, 0, 0, 0], "each part of the row toggles its gun once (%s)" % [said])
	var tips := {}
	for at: Vector2 in spots:
		tips[tc.hits[tc._hit_at(at)].tip] = true
		tc._on_pinned_gui_input(_move(at))
		check(tc._weapon_hover == 0, "a pointer on any part of the row lights that gun's arc")
	check(tips.size() == 5, "and each part has its own words (%s)" % [tips.keys()])


func _move(at: Vector2) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.position = at
	return ev


# ---------------------------------------------------------------- 3. the hovers

func _faults(tip: String) -> Array:
	var bad := []
	for c in tip:
		if c.unicode_at(0) < 32 or c.unicode_at(0) > 126:
			bad.append("U+%04X" % c.unicode_at(0))
	for word: String in BANNED:
		if tip.contains(word):
			bad.append(word)
	if not tip.ends_with(".") or tip.contains("..") or tip.contains("  ") or tip.contains(" .") or tip.contains(" ,") or tip[0] != tip[0].to_upper():
		bad.append("not a whole sentence")
	if tip.trim_suffix(".").split(". ").size() > 2:
		bad.append("more than two sentences")
	return bad


func _read_hovers(h: HUD, what: String, seen: Dictionary) -> void:
	for x: Dictionary in h.target_card.hits:
		var tip := str(x.tip)
		if seen.has(tip):
			continue
		seen[tip] = true
		var bad := _faults(tip) if tip != "" else ["empty"]
		check(bad.is_empty(), "%s: %s in \"%s\"" % [what, bad, tip])


func _check_hovers(h: HUD) -> void:
	var guns: Array = _foe().weapon_odds
	var off: Array = guns.duplicate(true)
	off[1].merge({"ready_fire": false, "excluded": true, "hit": -1, "reason": "Not in volley"}, true)
	var folded: Array = guns.duplicate(true)
	folded[0].merge({"folded": true, "hit": 0, "why": "folds away, can still splash"}, true)
	var called: Dictionary = _foe().called.duplicate(true)
	called.sec = "mid"
	var lost: Array = _secs()
	lost[2].merge({"lost": true, "hp": 0, "fraction": 0.0, "loss": "Engines lost: no turns, 1 hex of movement."}, true)
	var seen := {}
	for form: float in [1.0, 1.4]:
		h.target_card.set_scale_k(form)
		for more: Dictionary in [{}, {"weapon_odds": off, "bearing": 1}, {"weapon_odds": folded}, {"called": called}, {"sections": lost}, {"planned": true}, {"exp_shields": 0},
				{"exp_shields": 0, "exp_hull": 0}, {"shield_status": "GEN LOST"}, {"shield_status": "GEN OFF"}, {"shield_status": "NO RECHARGE"}, {"shp": 0.0}, {"shMax": 0.0, "shp": 0.0},
				{"defenses": "", "trait": "", "cls": ""}, {"returns": {"wi": 0, "gun": "Ion lance", "hit": 52, "dmg": 0, "guns": 1}}, {"side": "player"}]:
			await _pin(h, _foe(more))
			_read_hovers(h, "hover %s" % [more.keys()], seen)
	h.target_card.set_scale_k(h.k)
	await _pin(h, _foe())
	var tips := " ".join(h.target_card.hits.map(func(x): return x.tip))
	for words: String in ["About 34 damage on average: 6 to shields, 28 to hull.", "Its Prism lance reaches you next turn at 62% to hit, for about 18 damage. 1 more gun is in arc too.",
			"Oath lance fires 1 shot of 22 at 82% to hit, for about 18 damage. Click to remove it from this volley.", "13 of 20 shield left, and your shot meets the prow side.",
			"37 of 71 hull left, with armor 20% and evasion 10.", "Hit chance: range 88, evasion -6 = 82%. Damage a shot: 22 = 16 +4 rear +2 skill."]:
		check(tips.contains(words), "hover says \"%s\" (%s)" % [words, tips])
	check(seen.size() > 40, "the hover pass read the whole card (%d texts)" % seen.size())


# The same card from the rules' own words: every enemy of three scenarios, read from every player ship.
func _check_real_battles(h: HUD) -> void:
	var api := API.new()
	check(api.load_rules() == "", "rules load")
	var seen := {}
	var firing := 0
	for scenario: String in ["s1", "s5", "s12"]:
		api.new_battle_scenario(scenario, 4596)
		var R = api.R
		var units := {}
		for u in api.view()["units"]:
			units[str(u["id"])] = u
		for me in R.alive("player").slice(0, 3):
			for foe in R.alive("enemy").slice(0, 4):
				var guns := range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe))
				# Too far apart at the start of a fight, so the ship reads the shot from beside its target.
				var stand = null
				for step: Vector2i in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2)]:
					if not guns.is_empty():
						break
					for face in 6:
						stand = {"q": foe["q"] + step.x, "r": foe["r"] + step.y, "f": face, "cost": 0, "path": []}
						var there = R.stateView(me, stand)
						guns = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(there, me["weapons"][i], foe))
						if not guns.is_empty():
							break
				var from = R.stateView(me, stand) if stand != null else me
				var tu: Dictionary = units[str(foe["id"])]
				var d := HudModel.target_info(R, R.TB, {"id": str(foe["id"]), "su": units[str(me["id"])], "u": tu, "ru": me, "foe": foe, "d": {"hp": tu["hp"], "sh": tu["sh"]},
					"code": "C14s_23", "guns": guns, "shot": stand, "volley": R.previewVolley(from, guns, foe, null, []) if not guns.is_empty() else {}, "armed": -1, "aimed": [],
					"planned": stand != null, "burn_line": "", "blocked": {"any": false, "reason": "Out of range", "text": ""}, "parts": ShipSections.read(tu),
					"fire": {"verb": "Fire"} if not guns.is_empty() else {}, "burning": false, "called": HudModel.called_info(R, foe, "")})
				await _pin(h, d)
				firing += 1 if not guns.is_empty() else 0
				_read_hovers(h, "%s, %s" % [scenario, d.name], seen)
				check(d.weapon_odds.all(func(wo): return str(wo.get("kind", "")) != "") and (guns.is_empty() or _said(_pill(h, "volley")) == "%d damage" % (d.exp_shields + d.exp_hull)),
					"%s, %s: the volley pill is the rules' own forecast" % [scenario, d.name])
	check(firing >= 9 and seen.size() > 60, "real battles: %d cards with a volley, %d hover texts" % [firing, seen.size()])


# ---------------------------------------------------------------- 6. nothing left behind

func _check_nodes(h: HUD) -> void:
	var tc = h.target_card
	for i in 40:
		tc.set_pinned_ship(_foe({"exp_hull": i, "hp": 20.0 + i}), Vector2(960, 400), Rect2(920, 380, 80, 60))
	var kit: Array = tc.pinned_card.get_children().filter(func(c): return c.has_meta("t3_e3_pill"))
	check(kit.size() <= tc.pills.size() + 1, "forty refreshes leave only the pills on show (%d nodes, %d pills)" % [kit.size(), tc.pills.size()])
	var before: Array = kit.map(func(c): return c.get_instance_id())
	tc.set_pinned_ship(_foe({"exp_hull": 39, "hp": 59.0}), Vector2(960, 400), Rect2(920, 380, 80, 60))
	check(tc.pinned_card.get_children().filter(func(c): return c.has_meta("t3_e3_pill")).map(func(c): return c.get_instance_id()) == before, "a refresh that changes nothing builds nothing")


# ---------------------------------------------------------------- 4. the band

func _check_band(h: HUD, tag: String, player: float) -> void:
	var L = h.ledger
	var vs := Vector2(root.size)
	var safe: Vector2 = Ledger.safe_band(vs, h.k)
	var safe_w := minf(vs.x, maxf(roundf(Ledger.SAFE_W * h.k), ceilf(vs.y * 16.0 / 9.0)))
	var left: float = L.ship_r.position.x
	var right: float = L.orders_r.end.x
	check(right - left <= safe_w and absf(left - (vs.x - right)) <= 1.0, "%s: the deck spans %.0f of the %.0f px band, centred" % [tag, right - left, safe_w])
	check([L.turn_r, L.rail_r].all(func(r): return r.position.x == left) and [L.foe_r, L.log_r].all(func(r): return r.end.x == right)
		and L.hits.all(func(x): return Rect2(x.r).position.x >= safe.x and Rect2(x.r).end.x <= safe.y), "%s: every corner panel and button stands on the band's edges" % tag)
	check(L.dock_raised or (L.ship_r.end.x <= L.dock_slot.position.x and L.dock_slot.end.x <= L.orders_r.position.x), "%s: Ship Card, enemy card and Orders deck stand in a row" % tag)
	check(not L.dock_raised or root.size == WINDOWS[0], "%s: only a small 4:3 window lifts the enemy card over the Ship Card" % tag)
	var edge: float = safe.y - h.s(Ledger.MARGIN)   # what hud.gd hangs its own panels on: the ledger's band
	h.toggle_log()
	h._layout()
	check(h.log_open and absf(h.log_panel.get_global_rect().end.x - edge) <= 1.0, "%s: the full Log ends on the band's edge (%s, %.0f)" % [tag, h.log_panel.get_global_rect(), edge])
	h.toggle_log()
	h._layout()
	h.set_legend("Relay", "", [["Relay (gold hex)", "#ffc759", ""], ["Debris", "#dbc48f", ""]])
	h._layout()
	check(h.legend.visible and h.legend.get_rect().end.x <= edge + 1.0, "%s: the terrain key keeps to the band's edge" % tag)
	h.set_legend("", "", [])
	h._layout()
	if absf(vs.x / vs.y - 16.0 / 9.0) < 0.01:
		var pad: float = L.px(Ledger.COMPACT_MARGIN if vs.x < L.px(Ledger.COMPACT_W) + 1.0 else Ledger.MARGIN)
		check(safe == Vector2(0.0, vs.x) and left == pad and right == vs.x - pad, "%s: 16:9 keeps the window's own edges" % tag)
		if player == 1.0:
			L.ensure_layout()
			var now: Array = PANELS.map(func(p): return L.get(p))
			var moved := []
			for i in PANELS.size():
				var was: Array = BEFORE[root.size][i]
				if not Rect2(was[0], was[1], was[2], was[3]).is_equal_approx(now[i]):
					moved.append([PANELS[i], was, now[i]])
			check(moved.is_empty(), "%s: every panel is where it was before the band (%s)" % [tag, moved])
	elif vs.x / vs.y > 2.0:
		# At 1.4x UI scale every panel is 1.4 times as wide, and a 21:9 window has no spare width left to give back.
		check((safe.x > 0.0 and safe_w < vs.x) or (player > 1.0 and root.size.x == 3440), "%s: an ultrawide window pulls the corners in by %.0f px a side" % [tag, safe.x])


# ---------------------------------------------------------------- 5. the polish items

func _check_deploy_grid() -> void:
	UiScale.set_player(1.0)
	for size: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080), Vector2(3840, 2160)]:
		var grid := DeployGrid.new()
		grid.size = size
		grid._radius = 30.0
		var want := maxf(1.0, UiScale.k_for(size))
		check(is_equal_approx(grid.line_scale(), want) and is_equal_approx(30.0 - grid._outline(Vector2.ZERO)[0].length(), want), "P2-8: at %s the grid's gap and lines are %.2f px" % [size, want])
		grid.free()


# The hover card under a pointer on the deck's left half: it drops to the deck unless it would really reach the Log.
func _check_hover_place() -> void:
	for window: Vector2i in [Vector2i(1920, 1080), Vector2i(3440, 1440)]:
		var h := await _hud(window, 1.0)
		var L = h.ledger
		h.dtip.size = Vector2(300, 80) * h.k
		var gap := float(h.s(10))
		for reach: Array in [[-20.0, false], [40.0, true]]:
			var x: float = L.log_r.position.x + reach[0] - h.dtip.size.x
			if x >= window.x * 0.5:
				continue
			h._dtip_at = Vector2(x, L.sheet_r.position.y + 10.0)
			h._place_dtip()
			check(not h.dtip.get_rect().intersects(L.log_r) and (h.dtip.position.y + h.dtip.size.y <= L.log_r.position.y) == bool(reach[1]),
				"P2-10: at %s a hover card %.0f px %s the Log's edge sits %s (%s, Log %s, gap %.0f)" % [window, absf(reach[0]), "past" if reach[1] else "short of",
					"over it" if reach[1] else "by the deck", h.dtip.get_rect(), L.log_r, gap])
		await _free(h)


func _check_key() -> void:
	var rows := []
	for i in 16:
		rows.append(["Ion storm %d" % i, "#2e8ff5", "Shields refill at half rate here, and a ship that ends its move inside loses 4 shield."])
	for window: Array in [[Vector2i(1280, 720), 1.4], [Vector2i(1024, 768), 1.4], [Vector2i(1920, 1080), 1.0], [Vector2i(3840, 2160), 1.0], [Vector2i(3440, 1440), 1.4]]:
		var h := await _hud(window[0], window[1])
		for open: bool in [false, true]:
			h.legend_open = open
			h.set_legend("Relay", "Hold it to win.", rows)
			await _frames(3)
			var r: Rect2 = h.legend.get_rect()
			var L = h.ledger
			check(r.size.y <= window[0].y * HUD.LEGEND_MAX_SHARE + 1.0 and Rect2(Vector2.ZERO, Vector2(window[0])).encloses(r) and not r.intersects(L.orders_r),
				"P2-11: at %s %.1f the %s key %s stays under 60%%, on screen and off the Orders deck %s" % [window[0], window[1], "open" if open else "short", r, L.orders_r])
			var scroll: ScrollContainer = h.legend.get_child(h.legend.get_child_count() - 1)
			var tall: bool = scroll.get_child(0).size.y > scroll.size.y + 1.0
			check((scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_AUTO) == tall, "P2-11: the key scrolls only when its rows need it")
		var at: Vector2 = h._clear_of_deck(Vector2(window[0].x - 200.0, window[0].y - 40.0), Vector2(window[0].x * 0.9, window[0].y * 0.9), Rect2())
		check(at.x >= 0.0 and at.y >= 0.0 and at.y + window[0].y * 0.9 <= window[0].y + 1.0 and at.x + window[0].x * 0.9 <= window[0].x + 1.0,
			"P2-11: a part with no clear spot left stays whole on screen (%s)" % at)
		h.legend_open = false
		await _free(h)


func _check_compact() -> void:
	for case: Array in [[Vector2i(1024, 768), true], [Vector2i(1280, 768), false], [Vector2i(1920, 1080), false]]:
		var h := await _hud(case[0], 1.0)
		var want: float = h.ledger.px(Ledger.COMPACT_MARGIN if case[1] else Ledger.MARGIN)
		check(h.ledger.ship_r.position.x == want and h.ledger.turn_r.position.y == h.ledger.px(14 if case[1] else 18),
			"P2-12: %s takes the %s deck" % [case[0], "compact" if case[1] else "full"])
		await _free(h)
