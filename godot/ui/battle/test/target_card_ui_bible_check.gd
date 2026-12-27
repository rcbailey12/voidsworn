extends SceneTree
## Issue 4596 (UI-BIBLE-LOCK-1 Wave 2A, Refs 4366): the target card's E3 pills and the ultrawide safe band (Ryan's pick 10A).
##   1. Issue 4742 (Ryan's pick TC-A): under a planned volley the card is one picture. The shield's loss stands over its bow, the
##      hull is striped where it is lost under one plate a section, and the result is the hull left or a skull in a ring with
##      the least odds of a kill. The return fire is a pill. A gun's row leads with its weapon icon, and a click on any part of
##      the row toggles that gun once. `_pill` reads what the old "outcome" and "volley" pills said off the picture, so every
##      row on the odds below still asks the same question.
##   -  Issue 4630: the shield, the hull and the three sections are read on the ship itself, once each, and the card is as wide as
##      its words need, with no gulf in a gun's row or beside the ship. "Likely" needs better than even odds (Astra Slice 3, P1), a
##      gun that stays out always says why (P2 3), a wing has no sections (P2 4), and a tip under a still pointer follows
##      what the card now says there (P2 6).
##   -  Review round 1 of issue 4630: "Likely" is held against the rules' own shots, shield and all; the middle of every slice
##      answers for its own section on every hull; no word touches another in the header or on a called section, up to 4K.
##   -  Review round 2 of issue 4630: the same promises hold when the volley is fired for real, on a shield that is partly down
##      and on hits that round to a point, and no section label touches another on any hull at any window, scale or frame height.
##   -  Review round 3 of issue 4630: a Command that lets hits past a shield takes them out of the shield's forecast. A click on
##      any word of a section's label, or on the middle of its slice, aims at that section. The fold note is never cut.
##   -  Review round 4 of issue 4630: a bonus that one gun or one hit spends counts for that one alone, and a hit that takes
##      nothing still spends a mark. All three sections keep their HP on every card, called or not.
##   -  Review round 5 of issue 4630: what every shot landing does, the best a volley can do and what it leaves on average are
##      three answers, each held against the rules' own shots. A destroyed MID section takes the shield with it, and an average
##      that leaves out point defense says so.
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
const TargetCard := preload("res://ui/battle/target_card.gd")
const HullTable := preload("res://render/hull_table.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const HULLS := "res://ui/battle/icons/ships/"
const ROLLS := [0.88, 0.94, 1.0, 1.06, 1.12]   # five even steps of the rules' damage roll, 0.85 to 1.15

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
	Guard.arm(self, "target_card_ui_bible_check")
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
			_check_live_band(h, tag)
			h.ledger.range_deck = false   # the old deck stays in the code until D6, so its corners keep their places
			h.ledger.mark()
			h.ledger.ensure_layout()
			_check_band(h, tag + ", old deck", player)
			h.ledger.range_deck = true
			h.ledger.mark()
			await _check_card(h, tag)
			await _free(h)
	var h := await _hud(Vector2i(1920, 1080), 1.0)
	await _check_outcomes(h)
	_check_odds()
	await _check_true_odds(h)
	await _check_live_odds(h)
	await _check_marked_shield(h)
	await _check_spent_bonuses(h)
	await _check_shield_ends(h)
	await _check_shot_down(h)
	_check_called_sections()
	await _check_slices(h)
	await _check_clicks(h)
	await _check_still_pointer(h)
	await _check_idle_guns(h)
	await _check_wing(h)
	await _check_hovers(h)
	await _check_real_battles(h)
	_check_nodes(h)
	await _free(h)
	await _check_words()
	await _check_labels()
	await _check_fold_note()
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
	guns = Deck.with_specs(guns)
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
	if found.is_empty() and not h.target_card.impact.is_empty() and kind in ["outcome", "volley"]:
		return _outcome(h.target_card) if kind == "outcome" else _total(h.target_card)
	return found[0] if found.size() == 1 else {}


# What the kit's own labels print, so the check reads the screen and not the card's notes about it.
func _said(pill: Dictionary) -> String:
	if pill.is_empty():
		return ""
	if pill.has("said"):
		return pill.said
	return " ".join(pill.node.get_child(0).get_children().filter(func(c): return c is Label).map(func(c): return c.text))


func _words(tc, role: String) -> Array:
	return tc.items.filter(func(it): return it.role == role).map(func(it): return str(it.t))


func _tip_at(tc, at: Vector2) -> String:
	var i: int = tc._hit_at(at)
	return str(tc.hits[i].tip) if i >= 0 else ""


# What the picture says the volley should do (issue 4742), in words: KILLS is certain, a skull over 50% or more is likely, and one
# with less or with an empty ring is possible. With no kill to speak of it is the shield's bow: broken end to end when the
# shield should fall, whole when it may. {} when neither is in play. Its tip is the hover on that word or figure.
func _outcome(tc) -> Dictionary:
	var kill: Array = tc.items.filter(func(it): return it.role == "kill_word")
	var marks: Array = tc.impact.marks.map(func(m): return m.id)
	if not kill.is_empty():
		var said := "Destroys" if kill[0].t == "KILLS" else ("Likely destroys" if int(" ".join(_words(tc, "kill_odds"))) > 50 else "May destroy")
		return {"said": said, "tone": &"danger" if kill[0].col == Kit.colour(&"danger") else &"", "icon": "skull" if marks.has("skull") else "", "tip": _tip_at(tc, _rect(kill[0]).get_center())}
	var bow: Array = tc.meters.filter(func(m): return m.key == "sh" and m.word != "")
	if bow.is_empty():
		return {}
	var figure: Dictionary = tc.items.filter(func(it): return it.role == "sh_loss")[0]
	var tip := _tip_at(tc, _rect(figure).get_center())
	return {"said": "May break shields" if bow[0].shown == bow[0].now else ("" if bow[0].shown > 0.0 else ("Breaks shields" if tip.contains("Every gun is sure to hit.") else "Likely breaks shields")),
		"tone": &"shield" if figure.col == TargetCard.GLACIER else &"", "icon": "shield_break" if marks.has("shield_break") or bow[0].shown == bow[0].now else "", "tip": tip}


# The volley's total and its split: on hover, over the guns or on a narrow card over the result.
func _total(tc) -> Dictionary:
	for x: Dictionary in tc.hits:
		for start: String in ["About ", "This volley does no direct damage"]:
			var at := str(x.tip).find(start)
			if at >= 0 and (start != "About " or str(x.tip).contains(" damage on average")):
				return {"said": "%d damage" % (int(str(x.tip).substr(at + 6).get_slice(" ", 0)) if start == "About " else 0), "tip": str(x.tip).substr(at).strip_edges()}
	return {}


# The loss plates as a player reads them: section -> the figure on it.
func _plates(tc) -> Dictionary:
	var out := {}
	for tag: Dictionary in tc.impact.tags:
		var on: Array = tc.items.filter(func(it): return it.role == "loss" and tag.r.encloses(_rect(it)))
		out[tag.k] = -int(on[0].t) if on.size() == 1 else -999
	return out


func _rect(it: Dictionary) -> Rect2:
	return Rect2(it.x, it.y, it.w, it.h)


# ---------------------------------------------------------------- 1 and 2. the pills

func _check_card(h: HUD, tag: String) -> void:
	await _pin(h, _foe())
	var tc = h.target_card
	var k: float = h.k
	check(_words(tc, "sh_loss") == ["-6"] and _plates(tc).values().reduce(func(a, b): return a + b, 0) == 28 and _said(_pill(h, "volley")) == "34 damage"
		and _said(_pill(h, "outcome")) == "May destroy" and _said(_pill(h, "returns")) == "18 return fire",
		"%s: the picture and its pill say what they should (%s, %s)" % [tag, tc.items.map(func(it): return it.t), _pill(h, "outcome")])
	var inside := Rect2(Vector2.ZERO, tc.pinned_card.size)
	var words: Array = tc.items.filter(func(it): return not it.get("pill", false)).map(_rect)
	var solid: Array = words + tc.section_rects.values() + tc.section_plates + tc.impact.marks.map(func(m): return m.r) + tc.gun_icons.map(func(g): return g.r) + [tc.close_rect]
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
		var home: bool = tc._well_rect.encloses(r)
		if not kit or not whole or not apart or not home or not inside.encloses(r):
			bad.append([p.kind, r, kit, whole, apart])
	check(bad.is_empty(), "%s: every pill is the kit's own, whole, inside the card and clear of its neighbours (%s)" % [tag, bad])
	check(rows.values().max() <= 3, "%s: at most three pills in a row (%s)" % [tag, rows])
	_check_ship(h, tag)
	_check_hug(h, tag)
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
	check(not h.ledger.dock_raised or card.size.y <= h.ledger.dock_room() or tc.squeeze == 1, "%s: a card over the Ship Card uses every step it has to fit its room (%.0f in %.0f)" % [tag, card.size.y, h.ledger.dock_room()])
	h.unpin_target()


# Issue 4630, 4742: the ship is the readout. The shield's figure stands over its bow, the bow before the hull on the guns' side, the
# volley's part of each section striped on its own slice, bow first, and the result behind it. A section's hull is on its hover.
func _check_ship(h: HUD, tag: String) -> void:
	var tc = h.target_card
	var well: Rect2 = tc._well_rect
	var ship: Rect2 = tc.paper_doll_hull_rect
	var sh: Rect2 = tc.meters[0].pill
	var result: Rect2 = tc.meters[1].pill
	var arc: Array = Array(tc.meters[0].get("curve", PackedVector2Array()))
	check(well.encloses(ship) and well.encloses(sh) and sh.end.y < ship.position.y and arc.size() > 2 and arc.all(func(p: Vector2): return well.has_point(p) and not sh.has_point(p) and not ship.has_point(p))
		and arc[arc.size() / 2].x < ship.position.x and absf(arc[arc.size() / 2].y - ship.get_center().y) <= 1.0, "%s: the shield's figure stands over the hull and its bow before it (%s, %s)" % [tag, sh, ship])
	check(well.encloses(result) and result.position.x >= ship.end.x and tc.items.filter(func(it): return it.role in ["kill_word", "kill_odds", "hull_left", "hull_max"]).all(func(it): return result.grow(1.0).encloses(_rect(it))),
		"%s: the result stands behind the hull (%s)" % [tag, result])
	check(tc.impact.parts.size() == 3 and tc.impact.parts.all(func(part): return part.loss > 0 and part.dense.merge(part.sparse).has_area() and part.zone.grow(0.01).encloses(part.dense.merge(part.sparse))),
		"%s: each section is striped for the volley's part of it" % tag)
	var chips: Array = ["prow", "mid", "eng"].map(func(zk): return tc.section_chips.get(zk, Rect2()))
	check(chips.all(func(r: Rect2): return r.has_area() and well.encloses(r)) and chips[0].end.x <= chips[1].position.x and chips[1].end.x <= chips[2].position.x,
		"%s: PROW, MID and ENG stand apart inside the ship's frame, bow first (%s)" % [tag, chips])
	var said: Array = ["prow", "mid", "eng"].map(func(zk): return str(tc.hits.filter(func(x): return str(x.arg) == zk)[0].tip).get_slice(" hull", 0))
	check(said == ["Prow (fore guns): 11 of 17", "Midship (flanks and shields): 17 of 40", "Engines (speed, turns, evasion): 9 of 14"] and _plates(tc) == {"prow": 11, "mid": 11, "eng": 6},
		"%s: each section says its share of the 37 hull on hover and what it loses on its plate (%s, %s)" % [tag, said, _plates(tc)])


# Issue 4630 (Ryan: a one-gun shot left "Oath lance" stranded far from "87%"): the card hugs its picture, and nothing in it stands far
# from what it belongs to.
func _check_hug(h: HUD, tag: String) -> void:
	var tc = h.target_card
	var k: float = h.k
	var card: Rect2 = tc.pinned_rect()
	var well: Rect2 = tc._well_rect
	var result: Rect2 = tc.meters[1].pill
	check(well.end.x >= card.size.x - 14.0 * k - 1.0 and result.end.x >= well.end.x - 14.0 * k and card.size.x <= 760.0 * k, "%s: the card ends where its picture does (%.0f design px)" % [tag, card.size.x / k])
	var gulf: float = maxf(result.position.x - tc.paper_doll_hull_rect.end.x, tc.meters[0].curve[tc.meters[0].curve.size() / 2].x - (tc.items.filter(func(it): return it.role == "weapon_pct").map(func(it): return it.x + it.w).max() if tc.wide else well.position.x))
	check(gulf <= 52.0 * k or tc.squeeze == 1, "%s: no empty band beside the ship (%.0f design px at most)" % [tag, gulf / k])
	var gaps := []
	for pct: Dictionary in tc.items.filter(func(it): return it.role == "weapon_pct"):
		var before: Array = tc.items.filter(func(it): return it.role in ["weapon", "gun_side"] and absf(it.y - pct.y) < 12.0 * k).map(_rect) + tc.trait_icons.map(func(t): return t.r).filter(func(r: Rect2): return absf(r.position.y - pct.y) < 12.0 * k) \
			+ tc.impact.tracers.filter(func(line): return absf(line[0].y - pct.y - pct.h * 0.5) < 12.0 * k).map(func(line): return Rect2(line[0], line[1] - line[0]))   # the shots fly toward it
		gaps.append((float(pct.x) - before.map(func(r: Rect2): return r.end.x).max()) / k)
	check(gaps.is_empty() or gaps.max() <= 58.0, "%s: a gun's hit chance stands close by its shots (%s design px)" % [tag, gaps])


# One volley as the card reads it: [hit chance, shots, average shield drain, average hull damage, its kind if no lance, the damage
# of one hit if the shield stops all of it] a gun.
func _volley(guns: Array) -> Array:
	var out := []
	for g: Array in guns:
		out.append({"i": out.size(), "name": "Oath lance", "kind": g[4] if g.size() > 4 else "lance", "arc": "F", "ready_fire": true, "hit": g[0], "dmg": int(g[2] + g[3]), "shots": g[1], "dmg_mult": int(g[2] + g[3]),
			"why": "", "best": out.is_empty(), "sh_take": float(g[2]), "hl_take": float(g[3])})
		if g.size() > 5:
			out[-1].merge({"dmg_mult": g[5], "sh_mark": &"stop"}, true)
	return out


func _check_outcomes(h: HUD) -> void:
	# The foe has 37 hull, and 13 shield or none. A volley's word is certain at 100%, likely at better than even odds, and possible
	# below.
	for case: Array in [
			[0, [[100, 1, 0, 44]], "Destroys", &"danger", "skull"], [0, [[80, 1, 0, 40]], "Likely destroys", &"danger", "skull"], [0, [[62, 2, 0, 24]], "May destroy", &"danger", "skull"],
			[13, [[100, 6, 13, 0, "battery", 8]], "Breaks shields", &"shield", "shield_break"], [13, [[80, 6, 12.6, 0, "battery", 8]], "Likely breaks shields", &"shield", "shield_break"],
			[13, [[62, 2, 9, 0]], "May break shields", &"shield", "shield_break"], [13, [[62, 2, 3, 0]], "", &"", ""],
			# Review round 2: a sure hit is no sure kill. Its damage still rolls, 36.4 leaves a ship on 37 alive more often than
			# not, a torpedo can be stopped, and one hit never takes more than its side catches, 9 of these 13.
			[0, [[100, 1, 0, 40]], "Likely destroys", &"danger", "skull"], [0, [[100, 1, 0, 36.4]], "May destroy", &"danger", "skull"],
			[0, [[100, 1, 0, 60, "torp"]], "May destroy", &"danger", "skull"], [13, [[100, 1, 13, 0, "battery", 40]], "May break shields", &"shield", "shield_break"],
			# Astra Slice 3, P1: an average that empties the meter is no promise. Two shots at 62% must both land: 38%.
			[0, [[62, 2, 0, 40]], "May destroy", &"danger", "skull"], [13, [[62, 2, 13, 2]], "May break shields", &"shield", "shield_break"],
			[0, [[50, 1, 0, 40]], "May destroy", &"danger", "skull"], [0, [[51, 1, 0, 40]], "Likely destroys", &"danger", "skull"],
			# Three shots that must all land: 51% at 80% a shot, 42% at 75%.
			[0, [[80, 3, 0, 37]], "Likely destroys", &"danger", "skull"], [0, [[75, 3, 0, 37]], "May destroy", &"danger", "skull"],
			# Two guns, each enough alone: 40% and 40% is 64% together, 25% and 25% is 44%.
			[0, [[40, 1, 0, 20], [40, 1, 0, 20]], "Likely destroys", &"danger", "skull"], [0, [[25, 1, 0, 20], [25, 1, 0, 20]], "May destroy", &"danger", "skull"],
			# A shield that is still up may take 13 of what a hit averages, so a kill is likely only where 50 gets through. A hit of
			# exactly 50 is not enough: damage rolls 15% either way, and half of those rolls fall short.
			[13, [[80, 1, 13, 38]], "May destroy", &"danger", "skull"], [13, [[80, 1, 13, 40]], "May destroy", &"danger", "skull"],
			[13, [[80, 1, 13, 48]], "Likely destroys", &"danger", "skull"],
			# Under 1 point left on average is still a shield that holds in more volleys than not.
			[13, [[80, 3, 12.2, 2]], "May break shields", &"shield", "shield_break"],
			# Point defense and wings can stop a torpedo, and its hit chance does not say so.
			[0, [[90, 1, 0, 40, "torp"]], "May destroy", &"danger", "skull"]]:
		await _pin(h, _foe({"weapon_odds": _volley(case[1]), "bearing": case[1].size(), "shp": float(case[0])}))
		var p := _pill(h, "outcome")
		check(_said(p) == case[2] and (p.is_empty() or (p.tone == case[3] and p.icon == case[4])), "outcome of %s on %d shield: %s (got %s, %s)" % [case[1], case[0], case[2], _said(p), h.target_card.forecast])
	# The finding's own shot: one gun at 40% for 20 damage averages 8 against 5 hull, and leaves the ship alive six times in ten.
	var shot := _volley([[40, 1, 0, 8]])
	shot[0].merge({"dmg_mult": 20}, true)
	var weak := {"weapon_odds": shot, "bearing": 1, "hp": 5.0, "shp": 0.0, "exp_shields": 0, "exp_hull": 8}
	await _pin(h, _foe(weak))
	check(h.target_card.forecast.hull.after == 0.0 and h.target_card.forecast.hull.word == "POSSIBLE" and _said(_pill(h, "outcome")) == "May destroy"
		and _pill(h, "outcome").tip == "This volley can destroy the ship, but misses or low damage can save it.",
		"a 40%% shot of 20 against 5 hull reads May destroy, never Likely (%s, %s)" % [_said(_pill(h, "outcome")), _pill(h, "outcome").get("tip")])
	shot[0].erase("hl_take")
	check(h.target_card.forecast_for(_foe(weak)).hull.word == "POSSIBLE", "with no split a gun, an average that empties the hull is still only possible")
	await _pin(h, _foe())
	var cost := _pill(h, "returns")
	check(cost.tone == &"bad" and cost.icon == "warn" and h.target_card.impact.tags.size() == 3 and h.target_card.impact.tags.all(func(t): return t.r.end.y <= cost.r.position.y),
		"the damage reads first, on the ship, and the return fire warns under it")
	var marks: Array = h.target_card.impact.marks.map(func(m): return m.id)
	check(marks == ["shield_break", "skull"] and h.target_card.pills.map(func(p): return p.kind) == ["returns"], "the shield's mark comes first, then the hull's, and the return fire is the one pill (%s)" % [marks])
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


# The card's odds against every way a volley can go, up to 9 shots from 1 to 3 guns. The rules round each hit's hull damage to
# whole points (rules.gd applyHit), so the count here does too: the share of the damage roll that ends on each. The card may
# say less than the count, a little, and never more.
func _check_odds() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4630
	var split := 0
	var over := []
	var gap := 0.0
	for _round in 200:
		var guns: Array[Dictionary] = []
		var ways := {0: 1.0}   # hull damage so far -> its chance
		for _g in rng.randi_range(1, 3):
			var hit := rng.randi_range(5, 95)
			var n := rng.randi_range(1, 3)
			var each := rng.randf_range(0.4, 12.0)
			guns.append({"hit": hit, "shots": n, "hl_take": each * n * hit / 100.0})
			for _s in n:
				var next := {}
				for done: int in ways:
					next[done] = float(next.get(done, 0.0)) + ways[done] * (1.0 - hit / 100.0)
					for d in range(int(each * 0.85), int(each * 1.15) + 2):
						var share := maxf(0.0, minf(each * 1.15, d + 0.5) - maxf(each * 0.85, d - 0.5)) / (each * 0.3)
						next[done + d] = float(next.get(done + d, 0.0)) + ways[done] * hit / 100.0 * share
				ways = next
		var hull := rng.randi_range(1, 24)
		var truth: float = ways.keys().filter(func(d): return d >= hull).reduce(func(sum: float, d: int) -> float: return sum + ways[d], 0.0)
		var card: float = TargetCard._kill_odds(guns, hull, 0.0)
		split += 1 if truth > 0.05 and truth < 0.95 else 0
		gap += truth - card
		if card > truth + 0.0001:
			over.append([guns, hull, truth, card])
	check(split >= 80 and over.is_empty() and gap / 200.0 < 0.05, "the odds stay under 200 volleys counted hit by hit, %d of them undecided, %.3f short on average (%s)" % [split, gap / 200.0, over.slice(0, 3)])


# Every way a volley can go in the rules' own model, shot by shot: a hit rolls its damage, the shield left at that moment takes its
# share, and the hull takes the rest in whole points. `guns` are the ship's weapons in firing order and `shots` the rules'
# preview of each. Returns [the chance the shield breaks, the chance the ship is destroyed].
func _true_odds(R, ship: Dictionary, foe: Dictionary, guns: Array, shots: Dictionary) -> Array:
	var guard: float = R.cmdTaken(foe) * R.guardMul(foe)
	var cov: Array = foe["cov"] if R.jt(foe.get("cov")) else R.shieldCov(foe["fac"], foe["cls"])
	var ways := {Vector2(float(foe.shp), 0.0): 1.0}   # [shield left, hull damage] -> its chance
	for i in guns:
		var gun: Dictionary = ship.weapons[i]
		var p := float(shots[i].hit) / 100.0
		var side: float = min(float(R.TB.SHIELD_COV_MAX), float(cov[int(shots[i].quad)]))
		var ion: float = R.ionVs(ship, gun, foe)
		for _n in int(gun.shots):
			var next := {}
			for at: Vector2 in ways:
				next[at] = float(next.get(at, 0.0)) + ways[at] * (1.0 - p)
				for roll: float in ROLLS:
					var raw: float = shots[i].dmgMult * roll
					var took: float = R._expected_absorbed(raw, R._expected_pierce(ship, gun), roundf(at.x * side), ion)
					var hull: float = roundf(R._expected_hull(raw, took, R.hitArmor(ship, gun, foe), shots[i].rear, R.braceMul(foe), guard))
					var left: float = at.x - took * ion
					var to := Vector2(0.0 if left < 1.0 else snappedf(left, 0.5), minf(float(foe.hp), at.y + hull))
					next[to] = float(next.get(to, 0.0)) + ways[at] * p / ROLLS.size()
			ways = next
	var out := [0.0, 0.0]
	for at: Vector2 in ways:
		out[0] += ways[at] if at.x <= 0.0 else 0.0
		out[1] += ways[at] if at.y >= float(foe.hp) else 0.0
	return out


# The card's data for a rules preview of these guns on `foe` (hud_model.gd target_info writes the same fields).
func _shown(R, ship: Dictionary, foe: Dictionary, guns: Array, shots: Dictionary) -> Dictionary:
	var rows := guns.map(func(i): return {"i": i, "name": "Gun %d" % i, "kind": str(ship.weapons[i]["k"]), "arc": "F", "ready_fire": true, "hit": int(shots[i].hit), "dmg": 1, "why": "", "best": false,
		"shots": int(ship.weapons[i]["shots"]), "dmg_mult": roundi(shots[i].dmgMult), "sh_mark": HudModel.gun_marks(R, ship, ship.weapons[i], foe, shots[i].rear).sh, "sh_tip": HudModel.gun_marks(R, ship, ship.weapons[i], foe, shots[i].rear).sh_tip, "sh_take": float(shots[i].shield), "hl_take": float(shots[i].hull)})
	return {"exp_shields": roundi(rows.reduce(func(sum, row): return sum + row.sh_take, 0.0)), "exp_hull": roundi(rows.reduce(func(sum, row): return sum + row.hl_take, 0.0)),
		"shield_meets": TargetCard.meets_left(R.B, str(foe["id"])), "arm": HudModel.target_defenses(foe, R).arm, "bearing": guns.size(), "hp": float(foe["hp"]), "maxHp": float(foe["maxHp"]), "shp": float(R.z0(foe.get("shp"))), "shMax": float(R.z0(foe["shMax"])), "sh": foe["sh"], "quad": int(shots[guns[0]].quad), "weapon_odds": rows}


# The same, with the rules' answers the card in a battle asks for.
func _card(R, ship: Dictionary, foe: Dictionary, guns: Array, called: Variant = null) -> Dictionary:
	return TargetCard.volley_of(_shown(R, ship, foe, guns, R.previewVolley(ship, guns, foe, called, [])), R, ship, foe, called)


# The same volley fired for real, `times` over: how often the shield is gone and how often the ship is. A ship that dies takes
# its shield with it ("only_sh" counts the ones that live). Also what an average volley takes from each, how widely the shield it
# leaves varies, and how many volleys landed every shot ("all") and broke the shield with it ("all_sh"). Everything is put back
# after each one.
func _fired(R, ship: Dictionary, foe: Dictionary, guns: Array, times: int, called: Variant = null) -> Dictionary:
	var before: Array = R.B["units"].map(func(u): return [u, u.duplicate(true)])
	var marks: Variant = R.B["tr"].duplicate(true) if R.B.get("tr") is Dictionary else null
	var whole := Vector2(float(R.z0(foe["shp"])), float(foe["hp"]))
	var back := func() -> void:
		if marks != null:
			R.B["tr"] = marks.duplicate(true)
		for pair in before:
			pair[0].clear()
			pair[0].merge(pair[1].duplicate(true))
	var out := {"sh": 0.0, "hull": 0.0, "sh_took": 0.0, "hull_took": 0.0, "only_sh": 0.0, "spread": 0.0, "all": 0, "all_sh": 0, "pd": 0}
	for _n in times:
		var down := false
		var from: int = R.events.size()
		for i in guns:
			if not R.jt(foe.get("dead")):
				R.fireWeapon(ship, i, foe, {"called": called} if called != null else {})
				down = down or float(R.z0(foe["shp"])) <= 0.0
		var dead: bool = R.jt(foe.get("dead")) or float(foe["hp"]) <= 0.0
		var shots: Array = R.events.slice(from).filter(func(e): return e.get("t") == "fire")
		if shots.size() == guns.size() and shots.all(func(e): return not e.shots.has(false)):
			out.all += 1
			out.all_sh += 1 if down or dead else 0
		out.pd += shots.reduce(func(sum, e): return sum + int(R.z0(e.get("pd"))), 0)
		out.sh += 1.0 / times if down or dead else 0.0
		out.only_sh += 1.0 / times if down and not dead else 0.0
		out.spread += pow(whole.x - float(R.z0(foe["shp"])), 2.0) / times
		out.hull += 1.0 / times if dead else 0.0
		out.sh_took += (whole.x - float(R.z0(foe["shp"]))) / times
		out.hull_took += (whole.y - float(foe["hp"])) / times
		R.B["over"] = null
		back.call()
	out.spread = sqrt(maxf(0.0, out.spread - out.sh_took * out.sh_took) / times)
	return out


# The rounds of review 4 and 5 fire this one: Vaelen marks a Bastion on `shield` from out of range, so the shield meets one more hit
# of yours. Then an observatory fires a pulsar that passes shields whole, and a turret. Returns [rules, shooter, target, guns].
func _vaelen_volley(api, duel: Dictionary, shield: float) -> Array:
	api.new_battle_scenario(duel.merged({"fac_player": "glasswrights", "admiral": "vaelen", "fleet": ["i_carrier"], "fac": "sunward", "enemies": ["cathedral"], "boons": [{"id": "L_star", "r": 3}]}))
	var R = api.R
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	me.merge({"q": 6, "r": 10, "facing": 0}, true)
	foe.merge({"q": 16, "r": 10, "facing": 3, "shp": shield}, true)
	R.syncShields(foe)
	R.B["tree"] = [{"k": "sunLens", "key": "vaelen:cap:0"}]
	check(R.useCommand("player") and R.B.tr.sunTarget == foe["id"] and foe["shp"] == shield, "Sun Through One Lens marks the ship and leaves its shield (%s)" % foe["shp"])
	me["q"] = 13
	return [R, me, foe, range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe))]


# Review round 1, P1: a hit spends the shield and the next one finds it lower, so a volley's average hull damage is dealt by the
# late hits and not shared by all of them. Sharing it called a 36% kill 84%. "Likely" now holds against the rules' own shots.
func _check_true_odds(h: HUD) -> void:
	# The volleys the reviews found, as the rules read them when they were found: [shield, its most, hull, guns, the word].
	for case: Array in [
			[11, 20, 1, [[60, 2, 6.84, 1.44]], "a turret of 2 shots, a 36% kill"], [40, 40, 3, [[60, 2, 20.4, 3.6]], "2 shots of 20 through half a shield, a 36% kill"],
			[19, 25, 4, [[80, 4, 17.29, 4.31, "battery"]], "Thorn of the Reach on a gutship, a 41% kill"],
			[0, 20, 7, [[95, 6, 0, 7.41, "battery"]], "6 shots of 1.3, which round to 6 in all"],
			[9, 18, 8, [[41, 1, 2.87, 13.63, "torp"], [69, 2, 5.04, 5.7, "battery"]], "Oath Flame on a raider, a 23% kill"]]:
		await _pin(h, _foe({"shp": float(case[0]), "shMax": float(case[1]), "hp": float(case[2]), "weapon_odds": _volley(case[3]), "bearing": case[3].size()}))
		var f: Dictionary = h.target_card.forecast.hull
		check(f.after == 0.0 and f.word == "POSSIBLE" and _said(_pill(h, "outcome")) == "May destroy", "%s reads May destroy (%s, %s)" % [case[4], _said(_pill(h, "outcome")), f])
	var api := API.new()
	api.load_rules()
	api.new_battle_scenario("s5", 4630)
	var R = api.R
	# Two of them again, from the rules: what the preview says, what really happens, and the card's word for it.
	var one: Dictionary = R.alive("player")[0].duplicate(true)
	var foe: Dictionary = R.alive("enemy")[0].duplicate(true)
	# Each is [damage, shots, hit chance, shield, the share a side catches, armor, hull, the preview's hull damage, the true odds].
	for case: Array in [[8.0, 2, 60, 11.0, 0.9, 0.2, 1.0, 1.44, 0.36], [20.0, 2, 60, 40.0, 0.5, 0.0, 3.0, 3.6, 0.36], [2.0, 6, 95, 0.0, 0.5, 0.35, 7.0, 7.41, 0.0]]:
		var gun := {"id": "turret", "k": "battery", "arc": "T", "r": 5, "dmg": case[0], "shots": case[1]}
		one["weapons"] = [gun]
		foe.merge({"shp": case[3], "shMax": 40.0, "cov": [case[4], case[4], case[4], case[4]], "armor": case[5], "shredded": 0, "hp": case[6]}, true)
		R.syncShields(foe)
		var shot := {"hit": case[2], "quad": 0, "rear": false, "shield": 0.0, "hull": 0.0, "sureUsed": null}
		R._estimate_gun(one, gun, foe, shot, 1.0, 1.0, 1.0, {case[3]: 1.0})
		var truth: Array = _true_odds(R, one, foe, [0], {0: shot})
		var f := TargetCard.forecast_for(_shown(R, one, foe, [0], {0: shot}))
		check(is_equal_approx(shot.hull, case[7]) and absf(truth[1] - case[8]) < 0.001 and f.hull.after == 0.0 and f.hull.word == "POSSIBLE",
			"the rules' own preview: %.2f hull on average against %d, a %.0f%% kill, and no Likely (%s)" % [shot.hull, int(foe.hp), truth[1] * 100.0, f.hull])
	# Then every ship of three fights against every foe, at some shield and some hull: Likely is always better than even.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4630
	var seen := {"hull": 0, "sh": 0, "shielded": 0}
	var least := {"hull": 1.0, "sh": 1.0}
	for scenario: Array in [["s1", 0, 0], ["s5", 19, 4], ["s12", 9, 8]]:
		api.new_battle_scenario(scenario[0], 4630)
		R = api.R
		for me in R.alive("player"):
			for them in R.alive("enemy"):
				for stand: Vector3i in [Vector3i(-2, 0, 0), Vector3i(-2, 0, 2), Vector3i(0, 2, 4), Vector3i(-1, 0, 1), Vector3i(2, 0, 3)]:
					var from = R.stateView(me, {"q": them["q"] + stand.x, "r": them["r"] + stand.y, "f": stand.z, "cost": 0, "path": []})
					var guns := range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(from, me["weapons"][i], them))
					if guns.is_empty():
						continue
					var t: Dictionary = them.duplicate(true)
					for pass_i in 2:   # the review's own shield and hull, then any
						t["shp"] = minf(float(R.z0(t["shMax"])), float(scenario[1]) if pass_i == 0 else float(rng.randi_range(0, 30)))
						t["hp"] = float(scenario[2]) if pass_i == 0 and scenario[2] > 0 else float(rng.randi_range(1, 24))
						R.syncShields(t)
						var shots: Dictionary = R.previewVolley(from, guns, t, null, [])
						var f := TargetCard.forecast_for(_card(R, from, t, guns))
						for key: String in ["sh", "hull"]:
							if str(f.get(key, {}).get("word", "")) != "EXPECTED":
								continue
							var truth: float = _true_odds(R, from, t, guns, shots)[1 if key == "hull" else 0]
							seen[key] += 1
							seen.shielded += 1 if key == "hull" and t["shp"] > 0.0 else 0
							least[key] = minf(least[key], truth)
							if truth <= 0.5:
								check(false, "%s, %s on %s: Likely for a %.1f%% %s (%s)" % [scenario[0], me["name"], them["name"], truth * 100.0, "kill" if key == "hull" else "break", _shown(R, me, t, guns, shots)])
	check(seen.hull >= 60 and seen.shielded >= 15 and seen.sh >= 30 and least.hull > 0.5 and least.sh > 0.5,
		"Likely is better than even in the rules' own shots: %s cards, the least sure %s" % [seen, least])


# Review round 2, P1: the same promises against volleys really fired (rules.gd fireWeapon), criticals and all. A side catches only
# its share of the pool left, and combat keeps that pool's fraction where the preview rounds it, so the last points of a
# shield take more hits than an average says.
func _check_live_odds(h: HUD) -> void:
	var api := API.new()
	api.load_rules()
	var duel := {"seed": 4630, "sector": 2, "obj": "rout", "map": "open", "shape": "open", "dep": "line", "kind": "battle", "rounds": 12}
	# The review's own volley: a bladeback's two Caustic filaments into the side of a cruiser on 19 of 40 shield.
	api.new_battle_scenario(duel.merged({"fac_player": "chorus", "admiral": "razormaw", "fleet": ["b_razor"], "fac": "sunward", "enemies": ["penitent"]}))
	var R = api.R
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	me.merge({"q": 13, "r": 12, "facing": 0}, true)
	foe.merge({"q": 14, "r": 12, "facing": 2, "shp": 19.0, "shMax": 40.0, "hp": 135.0}, true)
	R.syncShields(foe)
	var guns: Array = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["id"] == "tendril")
	await _pin(h, _foe(_card(R, me, foe, guns)))
	R.rng.rnd_seed(4655)
	var truth: float = _fired(R, me, foe, guns, 1000).sh
	check(guns.size() == 2 and h.target_card.forecast.sh.after <= 2.0 and truth > 0.3 and truth < 0.5 and _said(_pill(h, "outcome")) == "May break shields",
		"two Caustic filaments break 19 of 40 shield in %.0f%% of 1000 volleys, so the pill says %s (%s)" % [truth * 100.0, _said(_pill(h, "outcome")), h.target_card.forecast.sh])
	# Then guns of 2 to 6 shots against shields partly down, from every side, some or all of a ship's guns: no Likely is a lie.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4655
	var seen := {"sh": 0, "hull": 0}
	var least := {"sh": 1.0, "hull": 1.0}
	for fight: Dictionary in [
			{"fac_player": "chorus", "admiral": "razormaw", "fleet": ["b_razor", "b_drone"], "fac": "sunward", "enemies": ["penitent", "warden", "harrow"]},
			{"fac_player": "sunward", "admiral": "vex", "fleet": ["penitent", "cathedral"], "fac": "meridian", "enemies": ["h_vanguard", "h_picket", "h_interdictor"]},
			{"fac_player": "meridian", "admiral": "kassar", "fleet": ["h_vanguard", "h_picket"], "fac": "glasswrights", "enemies": ["i_song", "i_wisp"]}]:
		api.new_battle_scenario(duel.merged(fight))
		R = api.R
		var found := {"sh": 0, "hull": 0}
		for _try in 400:
			if found.sh >= 8 and found.hull >= 5:
				break
			var ours: Array = R.alive("player").filter(func(u): return not R.jt(u.get("isSq")))
			var theirs: Array = R.alive("enemy").filter(func(u): return not R.jt(u.get("isSq")))
			me = ours[rng.randi_range(0, ours.size() - 1)]
			foe = theirs[rng.randi_range(0, theirs.size() - 1)]
			var kept := [me.duplicate(true), foe.duplicate(true)]
			var stand: Vector3i = [Vector3i(-1, 0, 0), Vector3i(-2, 0, 0), Vector3i(1, -1, 3), Vector3i(0, 2, 4), Vector3i(2, 0, 3)][rng.randi_range(0, 4)]
			me.merge({"q": foe["q"] + stand.x, "r": foe["r"] + stand.y, "facing": stand.z}, true)
			foe.merge({"facing": rng.randi_range(0, 5), "shp": minf(float(foe["shMax"]), rng.randi_range(2, 40)), "hp": float(foe["maxHp"]) if found.sh < 8 else float(rng.randi_range(1, 24))}, true)
			R.syncShields(foe)
			guns = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe) and rng.randf() < 0.8)
			if not guns.is_empty():
				var f := TargetCard.forecast_for(_card(R, me, foe, guns))
				for key: String in ["sh", "hull"]:
					if str(f.get(key, {}).get("word", "")) == "EXPECTED" and found[key] < 8:
						var rate: float = _fired(R, me, foe, guns, 120)[key]
						found[key] += 1
						seen[key] += 1
						least[key] = minf(least[key], rate)
						if rate <= 0.5:
							check(false, "%s on %s: Likely for a volley that does it %.0f%% of the time (%s)" % [me["cls"], foe["cls"], rate * 100.0, f])
			for i in 2:
				var u: Dictionary = [me, foe][i]
				u.clear()
				u.merge(kept[i])
	check(seen.sh >= 20 and seen.hull >= 12 and least.sh > 0.5 and least.hull > 0.5, "Likely is better than even when the volley is really fired: %s cards, the least sure %s" % [seen, least])


# Review round 3, P1: The Vesper Roll marks one ship, and from the second hit of the round on every hit of yours passes its shield
# (rules.gd applyHit). The rules' preview does not know that, so the card said "Likely breaks shields" to a volley that cannot.
func _check_marked_shield(h: HUD) -> void:
	var api := API.new()
	api.load_rules()
	var duel := {"seed": 4630, "sector": 2, "obj": "rout", "map": "open", "shape": "open", "dep": "line", "kind": "battle", "rounds": 12}
	# The review's own case: Vex's Bastion gives the Command on a prism, then aims its port battery and lance there again.
	api.new_battle_scenario(duel.merged({"fac_player": "sunward", "admiral": "vex", "fleet": ["cathedral"], "fac": "glasswrights", "enemies": ["i_song"]}))
	var R = api.R
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	me.merge({"q": 10, "r": 10, "facing": 1}, true)
	foe.merge({"q": 13, "r": 10, "facing": 3}, true)
	R.B["tree"] = [{"k": "grandLedger", "key": "vex:cap:0"}]
	check(R.useCommand("player") and R.B.tr.grandTarget == foe["id"] and TargetCard.meets_left(R.B, foe["id"]) == 0 and TargetCard.meets_left(R.B, me["id"]) == TargetCard.EVERY_HIT,
		"The Vesper Roll leaves its mark on the prism alone, its first hit spent")
	foe["fold"] = 0   # the prism's fold would eat the first gun
	foe["shp"] = 22.7; R.syncShields(foe)   # the review's shield; issue 4811 gave the prism 29.7 here
	var guns: Array = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe))
	var shown := _shown(R, me, foe, guns, R.previewVolley(me, guns, foe, null, []))
	check(guns.map(func(i): return me["weapons"][i]["id"]) == ["hbattery", "lance"] and snappedf(foe["shp"], 0.01) == 22.70 and foe["hp"] == 103.0, "the review's volley and target (%s, %.2f shield, %d hull)" % [guns, foe["shp"], foe["hp"]])
	for step: Array in [["every hit passes", 0, 1], ["only the first hit is stopped", 1, 0], ["no mark", TargetCard.EVERY_HIT, 0]]:
		R.B.tr.merge({"grandTarget": null if step[1] == TargetCard.EVERY_HIT else foe["id"], "grandFirstDone": step[2]}, true)
		await _pin(h, _foe(_card(R, me, foe, guns).merged({"name": foe["name"]}, true)))
		R.rng.rnd_seed(4655)
		var real := _fired(R, me, foe, guns, 1000 if step[1] == 0 else 300)
		var f: Dictionary = h.target_card.forecast
		var said := _said(_pill(h, "outcome"))
		var tips: Array = h.target_card.hits.map(func(x): return x.tip)
		check(int(h.target_card.pinned_data.shield_meets) == step[1] and (real.sh > 0.9 and said == "Likely breaks shields" if step[1] == TargetCard.EVERY_HIT else real.sh == 0.0 and said == "" and f.sh.word == "" and f.sh.after > 14.0),
			"%s: %.0f%% of real volleys break the shield, and the pill says \"%s\" (%s)" % [step[0], real.sh * 100.0, said, f.sh])
		check(absf(f.sh.take - real.sh_took) <= 3.0 and absf(f.hull.take - real.hull_took) <= real.hull_took * 0.15 and _said(_pill(h, "volley")) == "%d damage" % (h.target_card.pinned_data.exp_shields + h.target_card.pinned_data.exp_hull) and absf(f.sh.take - h.target_card.pinned_data.exp_shields) <= 1.0,
			"%s: the card takes %.1f shield and %.1f hull where an average real volley takes %.1f and %.1f (%s)" % [step[0], f.sh.take, f.hull.take, real.sh_took, real.hull_took, _said(_pill(h, "volley"))])
		check(tips.any(func(t): return "past this shield until the round ends" in t) == (step[1] == 0) and tips.any(func(t): return "only your first hit this round" in t) == (step[1] == 1) and tips.all(func(t): return _faults(t).is_empty()),
			"%s: the hovers say why" % step[0])
	# Nobody asked the battle, or a worker held the rules: no promise about the shield.
	for unasked: Dictionary in [shown.merged({"shield_meets": TargetCard.NOT_KNOWN}, true), _card(R, me, foe, guns).merged({"shield_meets": TargetCard.NOT_KNOWN}, true)]:
		unasked["hp"] = 2.0
		var f := TargetCard.forecast_for(unasked)
		check(f.sh.word == "POSSIBLE" and f.hull.word == "POSSIBLE", "a forecast that never asked the battle does not say Likely (%s)" % f)
	# Two sure guns of 10 break a shield of 10 on any damage roll. If it meets only the first, a low roll leaves it standing.
	var pair := {"bearing": 2, "hp": 90.0, "maxHp": 90.0, "shp": 10.0, "shMax": 20.0, "sh": [10, 10, 10, 10], "quad": 0}
	var ten := func(takes: float, more := {}) -> Dictionary: return {"ready_fire": true, "hit": 100, "shots": 1, "sh_take": takes, "hl_take": 10.0 - takes, "hits": [{"hit": 1.0, "hull": 10.0, "drain": 10.0, "saves": 1.0}]}.merged(more, true)
	var words := [[TargetCard.EVERY_HIT, 10.0, 1.0], [1, 10.0, 0.0], [0, 0.0, 0.0]].map(func(at): return TargetCard.forecast_for(pair.merged({"shield_meets": at[0], "weapon_odds": [ten.call(at[1]), ten.call(at[2])]})).sh.word)
	check(words == ["BREAKS", "EXPECTED", ""], "a shield that meets one hit needs that hit alone to break it (%s)" % [words])
	# What lands before the gun that could break it: a sure hit that takes nothing, one that takes too little, and a torpedo that
	# may take too little. Each may be the one hit the shield meets, and a sure one always is.
	for first: Array in [["a hit that passes the shield", {"hits": [{"hit": 1.0, "hull": 10.0, "drain": 0.0, "saves": 0.0}]}], ["a weak hit", {"hits": [{"hit": 1.0, "hull": 5.0, "drain": 5.0, "saves": 1.0}]}],
			["a weak torpedo", {"kind": "torp", "hits": [{"hit": 0.6, "hull": 5.0, "drain": 5.0, "saves": 1.0}]}]]:
		var row: Dictionary = ten.call(9.5)
		var before: Dictionary = ten.call(0.0, first[1])
		var f := TargetCard.forecast_for(pair.merged({"shield_meets": 1, "weapon_odds": [before, row]}))
		var plain := TargetCard.forecast_for(pair.merged({"shield_meets": 1, "weapon_odds": [row]}))
		check(f.sh.word == ("POSSIBLE" if "torpedo" in first[0] else "") and f.sh.after > 0.0 and plain.sh.word == "EXPECTED", "%s ahead of the gun that breaks the shield leaves it at best possible (%s, alone %s)" % [first[0], f.sh, plain.sh.word])
	# The marks by the names the rules know them, not the card's own list. Each must really let hits past a shield below.
	var marks := {"grandTarget": "grandFirstDone", "sunTarget": "sunFirstDone", "firstStopTarget": "firstStopDone"}
	var untouched := {}
	# Then each mark the rules have, spent or not, on volleys from every side: no Likely is a lie, and the shield is never said to
	# lose more than it does. (A spent mark leaves only the way through its MID section, which takes the generator along.) `_treePierce`, the
	# one-hit bypass of a Command, is never left over for a later volley.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4655
	var seen := {}
	var likely := 0
	var wrong := []
	for fight: Dictionary in [
			{"fac_player": "chorus", "admiral": "razormaw", "fleet": ["b_razor", "b_drone"], "fac": "sunward", "enemies": ["penitent", "warden", "harrow"]},
			{"fac_player": "meridian", "admiral": "kassar", "fleet": ["h_vanguard", "h_picket"], "fac": "glasswrights", "enemies": ["i_song", "i_wisp"]},
			{"fac_player": "sunward", "admiral": "vex", "fleet": ["cathedral", "penitent"], "fac": "meridian", "enemies": ["h_vanguard", "h_interdictor"]}]:
		api.new_battle_scenario(duel.merged(fight))
		R = api.R
		if not R.B.get("tr") is Dictionary:
			R.B["tr"] = {}
		for try_i in 30:
			var ours: Array = R.alive("player").filter(func(u): return not R.jt(u.get("isSq")))
			var theirs: Array = R.alive("enemy").filter(func(u): return not R.jt(u.get("isSq")))
			me = ours[rng.randi_range(0, ours.size() - 1)]
			foe = theirs[rng.randi_range(0, theirs.size() - 1)]
			var kept := [me.duplicate(true), foe.duplicate(true)]
			var stand: Vector3i = [Vector3i(-1, 0, 0), Vector3i(-2, 0, 0), Vector3i(1, -1, 3), Vector3i(0, 2, 4), Vector3i(2, 0, 3)][rng.randi_range(0, 4)]
			me.merge({"q": foe["q"] + stand.x, "r": foe["r"] + stand.y, "facing": stand.z}, true)
			foe.merge({"facing": rng.randi_range(0, 5), "fold": 0, "shp": minf(float(foe["shMax"]), rng.randi_range(1, 24)), "hp": float(foe["maxHp"]) if try_i % 2 == 0 else float(rng.randi_range(1, 24))}, true)
			R.syncShields(foe)
			var mark: String = marks.keys()[try_i % 3]
			var spent := int(rng.randf() < 0.6)
			R.B.tr.merge({"grandTarget": null, "sunTarget": null, "firstStopTarget": null}, true)
			R.B.tr.merge({mark: foe["id"], marks[mark]: spent}, true)
			guns = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe))
			if not guns.is_empty():
				var pd := _card(R, me, foe, guns)
				var f := TargetCard.forecast_for(pd)
				var real := _fired(R, me, foe, guns, 60)
				seen["%s %d" % [mark, spent]] = int(seen.get("%s %d" % [mark, spent], 0)) + 1
				if spent == 1 and real.sh_took == 0.0 and real.hull_took > 0.0:
					untouched[mark] = int(untouched.get(mark, 0)) + 1
				var what := "%s %d, %s on %s with %.0f shield, %.0f hull: %s, really %s" % [mark, spent, me["cls"], foe["cls"], foe["shp"], foe["hp"], f, real]
				# A ship that dies takes no more hits, so only a volley it always lives through says what the shield loses.
				if pd.shield_meets != 1 - spent or (real.hull == 0.0 and f.sh.take > real.sh_took + 3.0) or (spent == 1 and not f.sh.by_mid and (f.sh.take > 0.0 or f.sh.word != "")):
					wrong.append(what)
				for key: String in ["sh", "hull"]:
					if f[key].word in ["EXPECTED", "BREAKS", "DESTROYED"]:
						likely += 1
						if real[key] <= 0.5:
							wrong.append(what)
				if R.B["units"].any(func(u): return R.jt(u.get("_treePierce"))):
					wrong.append("a one-hit bypass is left on a ship")
			for i in 2:
				var u: Dictionary = [me, foe][i]
				u.clear()
				u.merge(kept[i])
	check(wrong.is_empty() and seen.size() == 6 and seen.values().min() >= 5 and likely >= 10, "a marked shield is never promised to break, nor said to lose more than it does (%s cards, %d Likely, %d wrong: %s)" % [seen, likely, wrong.size(), wrong.slice(0, 3)])
	check(untouched.size() == marks.size() and untouched.values().min() >= 3, "each of the three marks lets real volleys past a shield that is up (%s)" % untouched)


# Review round 4, P1: the rules' preview gives a bonus to every gun, though the first shot spends it, and a hit that takes nothing
# from a shield still spends a mark. The card fires its guns in their order, so "Likely" stays better than even. Every volley
# here read "Likely" on the last card, or counted more than its later guns can do.
func _check_spent_bonuses(h: HUD) -> void:
	var api := API.new()
	api.load_rules()
	var duel := {"seed": 4630, "sector": 2, "obj": "rout", "map": "open", "shape": "open", "dep": "line", "kind": "battle", "rounds": 12}
	# The review's first volley, on 1 shield. The mark lets the shield meet the first hit alone, so the turret needs the pulsar to miss.
	var at := _vaelen_volley(api, duel, 1.0)
	var R = at[0]
	var me: Dictionary = at[1]
	var foe: Dictionary = at[2]
	var guns: Array = at[3]
	var card := _card(R, me, foe, guns)
	await _pin(h, _foe(card))
	R.rng.rnd_seed(4655)
	var real := _fired(R, me, foe, guns, 1000)
	check(guns.map(func(i): return me["weapons"][i]["id"]) == ["pulsar", "turret"] and card.shield_meets == 1 and card.weapon_odds[0].hits[0].drain == 0.0 and card.weapon_odds[1].hits[0].drain >= 1.0,
		"the pulsar takes no shield and the turret could take the last point (%s, %s)" % [guns, card.weapon_odds.map(func(row): return row.hits)])
	check(real.sh < 0.02 and h.target_card.forecast.sh.word == "POSSIBLE" and _said(_pill(h, "outcome")) == "May break shields",
		"a sure pulsar spends the mark: %.1f%% of 1000 volleys break the shield, and the pill says %s" % [real.sh * 100.0, _said(_pill(h, "outcome"))])
	# The review's second: a hit on Kassar's vanguard charges its Bleed-Off Capacitor. The charge is the first gun's alone.
	api.new_battle_scenario(duel.merged({"fac_player": "meridian", "admiral": "kassar", "fleet": ["h_vanguard"], "fac": "sunward", "enemies": ["cathedral"], "mods": [["spill"]]}))
	R = api.R
	me = R.alive("player")[0]
	foe = R.alive("enemy")[0]
	me.merge({"q": 13, "r": 10, "facing": 0, "shp": 5.0}, true)
	foe.merge({"q": 14, "r": 10, "facing": 3, "shp": 0.0, "hp": 62.0}, true)
	R.syncShields(me)
	R.syncShields(foe)
	R.applyHit(foe, foe["weapons"][0], me, 8.0, 0)
	guns = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["id"] in ["turbo", "ion"] and R.canFire(me, me["weapons"][i], foe))
	var raw := _shown(R, me, foe, guns, R.previewVolley(me, guns, foe, null, []))
	card = _card(R, me, foe, guns)
	await _pin(h, _foe(card))
	R.rng.rnd_seed(4655)
	real = _fired(R, me, foe, guns, 1000)
	check(R.jt(me.get("spillReady")) and guns.map(func(i): return me["weapons"][i]["id"]) == ["turbo", "turbo", "ion"] and TargetCard.forecast_for(raw).hull.word == "EXPECTED",
		"the review's charged volley, which the preview calls a kill (%s)" % TargetCard.forecast_for(raw).hull)
	check(real.hull < 0.2 and not h.target_card.forecast.hull.word in ["EXPECTED", "DESTROYED"] and not _said(_pill(h, "outcome")).begins_with("Likely") and absf(h.target_card.forecast.hull.take - real.hull_took) <= 3.0,
		"the charge is spent once: %.1f%% of 1000 volleys destroy it and take %.1f hull, and the card says \"%s\" and %.1f" % [real.hull * 100.0, real.hull_took, _said(_pill(h, "outcome")), h.target_card.forecast.hull.take])
	# Every other bonus that the preview gives to each gun and the first one spends, and a wreck that may rebuild itself:
	# [what, admiral, skill, Command, ship, its stand, the target's facing, its hull, what the ship carries, whether the word was false].
	for case: Array in [
			["Iteration Fire", "anuket", "", "", "d_harvester", Vector3i(0, 1, 0), 0, 37.0, {"treeIterFire": 0.25}, true],
			["Teeth at the Throat", "razormaw", "razormaw:A:0:1", "surge", "b_razor", Vector3i(-1, 0, 0), 0, 73.0, {}, true],
			["Red to the Throat", "razormaw", "razormaw:cap:0", "surge", "b_razor", Vector3i(-1, 0, 0), 3, 54.0, {"treeRedFirst": 1}, true],
			["a target nobody has hit yet", "anuket", "anuket:A:1:1", "hunt", "d_harvester", Vector3i(-1, 0, 0), 3, 92.0, {}, true],
			["Knives in the Dark", "sable", "sable:cap:0", "hunt", "c_hulk", Vector3i(-2, 0, 0), 0, 87.0, {"treeHuntRearNext": {"n": 0.5}}, false],
			["Scent in the Dark", "razormaw", "razormaw:A:1:1", "surge", "b_razor_e", Vector3i(-3, 0, 0), 3, 27.0, {"treeScent": {"from": "nobody"}}, false],
			["The First Cut", "sable", "sable:A:2:0", "hunt", "c_hulk", Vector3i(-2, 0, 0), 0, 87.0, {"treeSmile": 1}, false],
			["Stillness Counted", "khepra", "", "", "d_harvester", Vector3i(-3, 0, 0), 3, 68.0, {"treeAimNext": 20}, false]]:
		var fac := str(R.ADMIRALS[case[1]]["fac"])
		api.new_battle_scenario(duel.merged({"fac_player": fac, "admiral": case[1], "fleet": [case[4]], "fac": "sunward" if fac != "sunward" else "meridian", "enemies": ["cathedral" if fac != "sunward" else "h_vanguard"]}))
		R = api.R
		me = R.alive("player")[0]
		foe = R.alive("enemy")[0]
		R.B["tree"] = [R.TREE_FX[case[2]].merged({"key": case[2]})] if case[2] != "" else []
		if case[3] != "":
			R.B["cmd"] = {"id": case[3], "side": "player", "round": R.B["round"], "tier": 0}
		for key: String in case[8]:
			me[key] = case[8][key].merged({"r": R.B["round"]}) if case[8][key] is Dictionary else case[8][key]
		me.merge({"q": 13 + case[5].x, "r": 10 + case[5].y, "facing": case[5].z, "hexMoved": 1}, true)
		foe.merge({"q": 13, "r": 10, "facing": case[6], "shp": 0.0}, true)
		R.syncShields(foe)
		guns = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe))
		raw = _shown(R, me, foe, guns, R.previewVolley(me, guns, foe, null, []))
		card = _card(R, me, foe, guns)
		foe["hp"] = case[7]
		var word: String = TargetCard.forecast_for(card.merged({"hp": foe["hp"]}, true)).hull.word
		var old: String = TargetCard.forecast_for(raw.merged({"hp": foe["hp"]}, true)).hull.word
		R.rng.rnd_seed(4655)
		real = _fired(R, me, foe, guns, 300)
		foe["hp"] = foe["maxHp"]
		if case[9]:
			check(real.hull <= 0.5 and word != "EXPECTED" and word != "DESTROYED" and old == "EXPECTED", "%s: %.0f%% of real volleys destroy it, which the preview calls %s and the card %s" % [case[0], real.hull * 100.0, old, word])
		# The first gun hits for real, then the rules say what the next one does now.
		var kept := [me.duplicate(true), foe.duplicate(true)]
		for _try in 40:
			R.fireWeapon(me, guns[0], foe)
			if foe["hp"] < foe["maxHp"]:
				break
			me.merge(kept[0].duplicate(true), true)
		var now: Dictionary = R.previewVolley(me, [guns[1]], foe, null, [], true)[guns[1]]
		var row: Dictionary = card.weapon_odds[1]
		var first: Dictionary = card.weapon_odds[0]
		check(foe["hp"] < foe["maxHp"] and row.dmg_mult == roundi(now.dmgMult) and row.hit == int(now.hit) and (row.dmg_mult < first.dmg_mult or row.hit < first.hit),
			"%s: after a hit the next gun does %d at %d%%, and the card says %d at %d%% after %d at %d%%" % [case[0], roundi(now.dmgMult), int(now.hit), row.dmg_mult, row.hit, first.dmg_mult, first.hit])
	# A wreck that may rebuild itself is not a sure kill: three penitent guns on a vanguard at 36 hull.
	api.new_battle_scenario(duel.merged({"fac_player": "sunward", "admiral": "vex", "fleet": ["vs_penitent_g"], "fac": "meridian", "enemies": ["h_vanguard"]}))
	R = api.R
	me = R.alive("player")[0]
	foe = R.alive("enemy")[0]
	me.merge({"q": 13, "r": 12, "facing": 5, "hexMoved": 1}, true)
	foe.merge({"q": 13, "r": 10, "facing": 0, "shp": 0.0, "hp": 36.0}, true)
	R.syncShields(foe)
	guns = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe))
	var said := []
	var rates := []
	for rises: bool in [false, true]:
		foe["reanimate"] = rises
		said.append(TargetCard.forecast_for(_card(R, me, foe, guns)).hull.word)
		R.rng.rnd_seed(4655)
		rates.append(_fired(R, me, foe, guns, 300).hull)
	check(said == ["EXPECTED", "POSSIBLE"] and rates[0] > 0.5 and rates[1] <= 0.5, "a ship that may rebuild itself dies in %.0f%% of volleys and not %.0f%%, so the word drops to May (%s)" % [rates[1] * 100.0, rates[0] * 100.0, said])
	# With nothing to spend and no mark, the card's figures are the rules' own preview to the last digit.
	foe.merge({"reanimate": false, "shp": 20.0, "hp": 90.0}, true)
	R.syncShields(foe)
	raw = _shown(R, me, foe, guns, R.previewVolley(me, guns, foe, null, []))
	card = _card(R, me, foe, guns)
	check(range(guns.size()).all(func(i): return ["hit", "dmg_mult", "sh_take", "hl_take"].all(func(part): return card.weapon_odds[i][part] == raw.weapon_odds[i][part])), "a plain volley reads as the rules preview it (%s)" % [card.weapon_odds.map(func(row): return [row.sh_take, row.hl_take])])


# Review round 5, P1: "if every shot hits" and "may" are two answers, and the average is a third. Each volley here is the review's
# own, fired for real: a marked shield that only a miss can break, a last point no hit can reach, and a shield that falls with MID.
func _check_shield_ends(h: HUD) -> void:
	var api := API.new()
	api.load_rules()
	var duel := {"seed": 4630, "sector": 2, "obj": "rout", "map": "open", "shape": "open", "dep": "line", "kind": "battle", "rounds": 12}
	# (a) Vaelen's volley at 6 shield and at 1. The pulsar always spends the mark when every shot hits, so a perfect volley takes nothing.
	for shield: float in [6.0, 1.0]:
		var at := _vaelen_volley(api, duel, shield)
		var card := _card(at[0], at[1], at[2], at[3])
		await _pin(h, _foe(card))
		at[0].rng.rnd_seed(4655)
		var real := _fired(at[0], at[1], at[2], at[3], 1500)
		var f: Dictionary = h.target_card.forecast.sh
		var arc: Dictionary = h.target_card.meters.filter(func(m): return m.key == "sh")[0]
		var tips: String = " ".join(h.target_card.hits.map(func(x): return x.tip)) + _pill(h, "outcome").tip
		check(real.all > 1000 and real.all_sh == 0 and real.sh > 0.0 and f.word == "POSSIBLE" and not f.must and not tips.contains("breaks if every shot hits") and tips.contains("A lucky volley can still break the shield."),
			"%d shield under a mark: %d of %d perfect volleys break it, and no hover says they do (%s)" % [shield, real.all_sh, real.all, _pill(h, "outcome").tip])
		check(f.after == shield and f.take > 0.0 and absf(f.take - real.sh_took) < 0.05 and absf(arc.after - arc.now) < 0.001 and tips.contains("An average volley leaves %d shield." % shield),
			"%d shield less %.4f on average reads %d, on the figure and the arc alike (really less %.4f)" % [shield, f.take, f.after, real.sh_took])
		# The pulsar never meets the shield, so the mark is no news about it. The turret does.
		check(card.weapon_odds[0].sh_mark == Kit.MARK_FULL and card.weapon_odds[0].sh_tip == "100% of its damage passes the shield" and card.weapon_odds[1].sh_tip == "the shield stops only your first hit this round",
			"only the gun the shield can stop says that it stops the first hit (%s)" % [card.weapon_odds.map(func(row): return row.sh_tip)])
	# (b) A heavy sear battery into a raider's rear, which catches 35% of the pool: on 1 shield that rounds to nothing, for good.
	api.new_battle_scenario(duel.merged({"fac_player": "sunward", "admiral": "vex", "fleet": ["cathedral"], "fac": "hullbreakers", "enemies": ["c_raider"]}))
	var R = api.R
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	foe.merge({"q": 13, "r": 10, "fold": 0, "hp": 200.0, "maxHp": 200.0}, true)
	var gun := -1
	for facing in 6:   # the first stand with the battery on its rear
		for stand: Vector3i in [Vector3i(-2, 0, 0), Vector3i(-3, 0, 0), Vector3i(0, 2, 5), Vector3i(0, 2, 4), Vector3i(-1, 0, 0)]:
			if gun < 0:
				me.merge({"q": 13 + stand.x, "r": 10 + stand.y, "facing": stand.z}, true)
				foe["facing"] = facing
				for i in me["weapons"].size():
					if gun < 0 and me["weapons"][i]["id"] == "hbattery" and R.shieldQuad(foe, me) == 2 and R.canFire(me, me["weapons"][i], foe):
						gun = i
	var aim: float = me["aim"]
	for case: Array in [[2.0, 37, 2000], [2.0, 67, 600], [5.0, 67, 600], [18.0, 67, 600]]:   # the review's own volley hits at 37%
		var shield: float = case[0]
		foe["shp"] = shield
		me["aim"] = aim + case[1] - 67
		R.syncShields(foe)
		await _pin(h, _foe(_card(R, me, foe, [gun])))
		R.rng.rnd_seed(4655)
		var real := _fired(R, me, foe, [gun], case[2])
		var f: Dictionary = h.target_card.forecast.sh
		check(gun >= 0 and is_equal_approx(h.target_card.pinned_data.share, 0.35) and h.target_card.pinned_data.weapon_odds[0].hit == case[1] and real.all >= 8 and real.sh == 0.0 and f.word == "" and not _said(_pill(h, "outcome")).contains("shield") and f.after >= 1.0 and absf(shield - f.take - (shield - real.sh_took)) < 0.3,
			"%d shield on a side that catches 35%%, at %d%% to hit: %d of %d five-hit volleys break it, so the card never says May and leaves %d (%s)" % [shield, case[1], real.all_sh, real.all, f.after, _said(_pill(h, "outcome"))])
	# (c) The pulsar passes 67 shield whole, and MID has 1 hull left. Calling MID takes the generator and the shield with it.
	var said := {}
	for sec: String in ["mid", "prow"]:
		var at := _vaelen_volley(api, duel, 67.0)
		R = at[0]
		me = at[1]
		foe = at[2]
		R.B.tr.erase("sunTarget")
		foe["sec"]["mid"]["hp"] = 1.0
		for guns: Array in [at[3].slice(0, 1), at[3]]:
			var card := _card(R, me, foe, guns, sec)
			await _pin(h, _foe(card))
			R.rng.rnd_seed(4655)
			var real := _fired(R, me, foe, guns, 1000, sec)
			var f: Dictionary = h.target_card.forecast
			var what := "%s called, %d guns: the shield falls in %.0f%% of real volleys" % [sec.to_upper(), guns.size(), real.sh * 100.0]
			check(absf(f.sh.take - real.sh_took) < 1.0 and absf(f.sh.after - (67.0 - real.sh_took)) <= 1.0 and f.sh.after == (h.target_card.meters.filter(func(m): return m.key == "sh")[0].after * 67.0),
				"%s and keeps %.1f on average, and the card says %d" % [what, 67.0 - real.sh_took, f.sh.after])
			check((real.sh > 0.95 and _said(_pill(h, "outcome")) == "Likely breaks shields" and _pill(h, "outcome").tip.contains("destroy the MID section, and the shield goes down with it.")) if sec == "mid" else (real.sh == 0.0 and f.sh.word == "" and _pill(h, "outcome").is_empty()),
				"%s, and the pill says \"%s\" (%s)" % [what, _said(_pill(h, "outcome")), _pill(h, "outcome").get("tip")])
			check(f.hull.take <= real.hull_took and f.hull.take > real.hull_took * 0.85, "%s, and the hull loses %.1f, on the card %.1f" % [what, real.hull_took, f.hull.take])
			said[[sec, guns.size()]] = card.weapon_odds[-1].hl_take
	# With MID gone the call ends, and the turret aims at 95% again.
	check(said[["mid", 2]] > 10.0 and said[["prow", 2]] < 0.5, "the turret behind the pulsar meets no shield once MID is gone, and all of it while MID stands (%s)" % said)
	# The same section with nothing called, from the side it faces.
	for facing in 6:
		foe["facing"] = facing
		if R.shieldQuad(foe, me) in [1, 3]:
			break
	var side := TargetCard.forecast_for(_card(R, me, foe, [0]))
	var really := _fired(R, me, foe, [0], 400)
	check(R.shieldQuad(foe, me) in [1, 3] and really.sh > 0.95 and side.sh.word == "EXPECTED" and absf(side.sh.take - really.sh_took) < 2.0, "a volley into the side strikes MID uncalled: %.0f%% break the shield (%s)" % [really.sh * 100.0, side.sh])
	# What the words mean, on made-up guns: two hits must land for a sure break, and a marked shield meets only one of them.
	var guns := [{"ready_fire": true, "hit": 60, "shots": 2, "sh_take": 12.0, "hl_take": 0.0, "hits": [{"hit": 0.6, "hull": 10.0, "drain": 10.0, "saves": 1.0}, {"hit": 0.6, "hull": 10.0, "drain": 10.0, "saves": 1.0}]}]
	for case: Array in [[17.0, "POSSIBLE", true, TargetCard.EVERY_HIT], [21.0, "POSSIBLE", false, TargetCard.EVERY_HIT], [25.0, "", false, TargetCard.EVERY_HIT], [10.9, "POSSIBLE", false, 1], [11.0, "", false, 1], [17.0, "", false, 1]]:
		await _pin(h, _foe({"weapon_odds": guns, "bearing": 1, "shield_meets": case[3], "share": 0.95, "shp": case[0], "shMax": 30.0, "hp": 71.0, "exp_shields": 12, "exp_hull": 0}))
		var f: Dictionary = h.target_card.forecast.sh
		var tip: String = _pill(h, "outcome").get("tip", "")
		check(f.word == case[1] and f.must == case[2] and tip.contains("The shield breaks if every shot hits.") == case[2] and tip.contains("A lucky volley can still break the shield.") == (case[1] != "" and not case[2]),
			"two hits of 8.5 to 11.5 on %.1f shield, which meets %d of them: %s" % [case[0], mini(case[3], 2), [f, tip]])


# Review round 5: a torpedo can be shot down after its hit roll, which no average counts. The card says so where it can happen.
func _check_shot_down(h: HUD) -> void:
	var api := API.new()
	api.load_rules()
	api.new_battle_scenario({"seed": 4630, "sector": 2, "obj": "rout", "map": "open", "shape": "open", "dep": "line", "kind": "battle", "rounds": 12, "fac_player": "hullbreakers", "admiral": "malek", "fleet": ["c_reaver"], "fac": "sunward", "enemies": ["cathedral", "cathedral"]})
	var R = api.R
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	var pal: Dictionary = R.alive("enemy")[1]
	me.merge({"q": 10, "r": 10, "facing": 0}, true)
	var carrier: Dictionary = {}
	for case: Array in [["two ships with flak in reach", "point defense"], ["the same flak out of reach", ""], ["flak that has fired its last", ""], ["Malek's Command", ""], ["a wing on Screen", "screening wings"]]:
		foe.merge({"q": 13, "r": 10, "facing": 3, "shp": 0.0, "fold": 0, "intercepts": 0}, true)
		pal.merge({"q": 14, "r": 11, "facing": 3, "intercepts": 0}, true)
		R.B["rider"] = null
		if case[0] != "flak that has fired its last":
			pal["intercepts"] = R.PD_INTERCEPTS
			foe["intercepts"] = R.PD_INTERCEPTS if case[1] == "point defense" else 0
		if case[0] == "the same flak out of reach":
			pal["r"] = 14
		if case[0] == "Malek's Command":
			R.B["rider"] = {"k": "malek", "r": R.B["round"]}
		if case[1] == "screening wings":
			pal["intercepts"] = 0
			pal["ab"] = "launch"   # it flies one wing for this
			R.setStance(pal, "screen")
			R.makeWing(pal, {"q": 14, "r": 9}, R.wingKind(pal))
		R.syncShields(foe)
		await _pin(h, _foe(_card(R, me, foe, [0]).merged({"planned": case[1] == "point defense"}, true)))
		R.rng.rnd_seed(4655)
		var real := _fired(R, me, foe, [0], 200)
		var note: String = " before " + case[1] if case[1] != "" else ""
		var tips := [str(_pill(h, "volley").tip), str(h.target_card._gun_tip(h.target_card.pinned_data.weapon_odds[0])), str(h.target_card._forecast_tip("hull", h.target_card.forecast.hull))]
		var dmg: int = h.target_card.pinned_data.exp_hull
		check(me["weapons"][0]["k"] == "torp" and (real.pd > 0) == (note != "") and (real.hull_took < dmg * (0.4 if case[1] == "point defense" else 0.9)) == (note != ""),
			"%s: %d torpedoes shot down in 200 volleys, %.1f hull a volley against %d on the card" % [case[0], real.pd, real.hull_took, dmg])
		check(tips[0] == "About %d damage on average%s%s, all to hull." % [dmg, " from the planned hex" if note.contains("point") else "", note] and tips[1].begins_with("Gun 0 fires 3 shots of 14 at 86%% to hit, for about %d damage%s." % [dmg, note])
			and tips[2].begins_with("Before %s, an average volley leaves" % case[1] if note != "" else "An average volley leaves") and tips.all(func(tip): return _faults(tip).is_empty()), "%s: each average says what it leaves out (%s)" % [case[0], tips])


# Review round 5: the same promises on any volley, with any section called or none and some of them nearly gone. The shield left on
# average, the hull taken, "Likely", "if every shot hits" and no word at all are each held against the rules' own shots.
func _check_called_sections() -> void:
	var api := API.new()
	api.load_rules()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4655
	var seen := {"cards": 0, "likely": 0, "with MID": 0, "must": 0, "may": 0, "no word": 0, "plated": 0}
	var wrong := []
	var off := 0.0
	for fight: Dictionary in [
			{"fac_player": "chorus", "admiral": "razormaw", "fleet": ["b_razor", "b_drone"], "fac": "sunward", "enemies": ["penitent", "warden", "harrow"]},
			{"fac_player": "meridian", "admiral": "kassar", "fleet": ["h_vanguard", "h_picket"], "fac": "glasswrights", "enemies": ["i_song", "i_wisp"]},
			{"fac_player": "sunward", "admiral": "vex", "fleet": ["cathedral", "penitent"], "fac": "meridian", "enemies": ["h_vanguard", "h_interdictor"]}]:
		api.new_battle_scenario(fight.merged({"seed": 4630, "sector": 2, "obj": "rout", "map": "open", "shape": "open", "dep": "line", "kind": "battle", "rounds": 12}))
		var R = api.R
		for try_i in 40:
			var ours: Array = R.alive("player").filter(func(u): return not R.jt(u.get("isSq")))
			var theirs: Array = R.alive("enemy").filter(func(u): return not R.jt(u.get("isSq")))
			var me: Dictionary = ours[rng.randi_range(0, ours.size() - 1)]
			var foe: Dictionary = theirs[rng.randi_range(0, theirs.size() - 1)]
			var kept := [me.duplicate(true), foe.duplicate(true)]
			var stand: Vector3i = [Vector3i(-1, 0, 0), Vector3i(-2, 0, 0), Vector3i(1, -1, 3), Vector3i(0, 2, 4), Vector3i(2, 0, 3)][rng.randi_range(0, 4)]
			me.merge({"q": foe["q"] + stand.x, "r": foe["r"] + stand.y, "facing": stand.z}, true)
			foe.merge({"facing": rng.randi_range(0, 5), "fold": 0, "shp": minf(float(foe["shMax"]), rng.randi_range(1, 40)), "overfeedHp": float(rng.randi_range(1, 20)) if try_i % 5 == 0 else 0.0,
				"hp": float(foe["maxHp"]) if try_i % 4 > 0 else float(rng.randi_range(1, 40))}, true)
			for sec: String in ["prow", "mid", "eng"]:
				foe["sec"][sec]["hp"] = float(rng.randi_range(1, 30)) if rng.randf() < 0.6 else foe["sec"][sec]["max"]
			R.syncShields(foe)
			var called: Variant = [null, "mid", "prow", "eng"][try_i % 4]
			var guns: Array = range(me["weapons"].size()).filter(func(i): return not me["weapons"][i]["k"] in ["flak", "torp"] and R.canFire(me, me["weapons"][i], foe))
			if not guns.is_empty():
				var f := TargetCard.forecast_for(_card(R, me, foe, guns, called))
				var real := _fired(R, me, foe, guns, 60, called)
				if ["sh", "hull"].any(func(key: String) -> bool: return f[key].word in ["EXPECTED", "BREAKS", "DESTROYED"] and real[key] < 0.7):
					real = _fired(R, me, foe, guns, 400, called)   # close to even, so 60 volleys cannot say
				var what := "%s on %s, %s called, sections %s, %.0f shield, %.0f hull, %.0f plating: %s, really %s" % [me["cls"], foe["cls"], called, foe["sec"], foe["shp"], foe["hp"], foe["overfeedHp"], f, real]
				seen.cards += 1
				seen.plated += int(foe["overfeedHp"] > 0.0)
				if real.hull == 0.0:   # a ship that dies stops the volley short
					off = maxf(off, absf(f.sh.take - real.sh_took) - 4.0 * real.spread)
					if off > 1.5 or f.hull.take > real.hull_took + 2.0:
						wrong.append(what)
				for key: String in ["sh", "hull"]:
					if f[key].word in ["EXPECTED", "BREAKS", "DESTROYED"]:
						seen.likely += 1
						seen["with MID"] += int(f[key].by_mid)
						if real[key] <= 0.5:
							wrong.append(what)
				seen.may += int(f.sh.word == "POSSIBLE")
				seen["no word"] += int(f.sh.word == "")
				seen.must += int(f.sh.must)
				if (f.sh.word == "" and real.only_sh > 0.0) or (f.sh.must and real.all_sh < real.all):
					wrong.append(what)
			for i in 2:
				var u: Dictionary = [me, foe][i]
				u.clear()
				u.merge(kept[i])
	check(wrong.is_empty() and seen.cards >= 90 and seen.values().min() >= 4, "the shield, the hull and every word hold with sections called and nearly gone (%s, the shield %.2f off at most, %d wrong: %s)" % [seen, off, wrong.size(), wrong.slice(0, 3)])


# Review round 1, P1: with a section called, its crit line must not take the clicks meant for the sections beside it. Every hull the
# game has, nothing called and each section called: a real click on the middle of a slice aims at that slice.
func _check_slices(h: HUD) -> void:
	var tc = h.target_card
	var said: Array[String] = []
	var ear := func(sec: String) -> void: said.append(sec)
	tc.called_selected.connect(ear)
	var codes := _hull_codes()
	var narrow := 0
	var clicks := 0
	var bad := []
	for form: float in [1.0, 4.0 / 3.0]:   # 1080p and 1440p
		tc.set_scale_k(form)
		for code: String in codes if form == 1.0 else ["D20_23", "S1_51", "corsair_KB1CC", "H4_11", "V15_37"]:
			for sec: String in ["", "prow", "mid", "eng"]:
				var called: Dictionary = _foe().called.duplicate(true)
				called.sec = sec
				await _pin(h, _foe({"code": code, "called": called, "hp": 82.0, "maxHp": 90.0, "regen_tag": "", "sections": [{"label": "PROW", "fraction": 0.9, "lost": false, "hp": 22, "max": 24},
					{"label": "MID", "fraction": 0.73, "lost": false, "hp": 37, "max": 51}, {"label": "ENG", "fraction": 1.0, "lost": false, "hp": 23, "max": 23}]}))
				narrow += 1 if tc.impact.tags.any(func(t): return t.r.size.x > tc.section_rects[t.k].size.x) else 0
				var tag := "%s at k %.2f with %s called" % [code, form, sec if sec != "" else "nothing"]
				for zk: String in ["prow", "mid", "eng"]:
					var middle: Vector2 = tc.section_rects[zk].get_center()
					said.clear()
					for down in [true, false]:
						tc._on_pinned_gui_input(_press(middle, down))
					clicks += 1
					if said != [zk]:
						bad.append("%s: the middle of %s aims at %s" % [tag, zk, said])
				var fault := _label_fault(tc, sec)
				if fault != "":
					bad.append("%s: %s" % [tag, fault])
				if sec != "" and not (tc.call_bracket.grow(1.0).encloses(tc.crit_badge) and tc.call_bracket.has_point(tc.section_rects[sec].get_center()) and tc.call_bracket.position.y <= tc.section_rects[sec].position.y):
					bad.append("%s: the brackets %s or the crit line %s left the called section" % [tag, tc.call_bracket, tc.crit_badge])
	tc.set_scale_k(h.k)
	tc.called_selected.disconnect(ear)
	# The review's own two clicks (round 3), in a window so low that the card gives up its height: inside MID with nothing called, which
	# aimed at PROW, and on the crit bonus of a called PROW, which aimed at ENG. Every word and every slice answers for its own.
	# Issue 4830: over the live deck the card has the board's whole height under the round, so it keeps its picture in any window.
	var squeezed := {}
	for case: Array in [[Vector2i(1024, 768), 1.4, true], [Vector2i(800, 1000), 1.3, false]]:
		var low := await _hud(case[0], case[1])
		low.ledger.range_deck = case[2]
		low.ledger.mark()
		low.ledger.ensure_layout()
		low.target_card.called_selected.connect(ear)
		var at := "%s at %.1f, %s deck" % [case[0], case[1], "live" if case[2] else "old"]
		squeezed[at] = 0
		for code: String in ["V15_37", "V14_23", "D20_23", "S1_51"]:
			for sec: String in ["", "prow", "mid", "eng"]:
				var called: Dictionary = _foe().called.duplicate(true)
				called.sec = sec
				await _pin(low, _foe({"code": code, "called": called}))
				squeezed[at] += 1 if low.target_card.squeeze == 1 else 0
				var fault := _label_fault(low.target_card, sec)
				fault = fault if fault != "" else _click_fault(low.target_card, said, sec)
				if fault != "":
					bad.append("%s, %s with %s called: %s" % [at, code, sec, fault])
		await _free(low)
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	await _frames()
	check(squeezed.values() == [0, 16], "over the live deck a low window keeps the whole picture, and beside the old one it takes the lowest there is (%s of 16)" % squeezed)
	check(bad.is_empty(), "the middle of each slice aims at its own section, whatever is called (%d wrong: %s)" % [bad.size(), bad.slice(0, 6)])
	check(codes.size() >= 40 and codes.has("D20_23") and clicks == (codes.size() + 5) * 12 and narrow >= 30 and narrow < codes.size() * 4,
		"%d hulls and %d clicks, %d of the cards with a slice narrower than its plate" % [codes.size(), clicks, narrow])


# Review round 1, P1: no word touches another one, a tag or the ship's frame, on long names and called sections, up to 4K.
func _check_words() -> void:
	var rows := {"two lines": 0, "tag row": 0, "one line": 0, "crit": 0}
	for window: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]:
		for player: float in [0.9, 1.0, 1.15, 1.3]:
			var h := await _hud(window, player)
			var tc = h.target_card
			for ship_name: String in ["Silent Procession", "Resolve of the Shattered Reliquary", "Thorn"]:
				for regen: String in ["", "+3/rd", "+3/rd · RISES"]:
					for side: String in ["enemy", "player"]:
						await _pin(h, _foe({"name": ship_name, "regen_tag": regen, "side": side}))
						var words: Array = tc.items.filter(func(it): return it.role == "name").map(_rect)
						var under: Array = [tc._well_rect, tc.close_rect] + ([tc.regen_badge] if regen != "" else [])
						rows["two lines" if words.size() == 2 else "one line"] += 1
						rows["tag row"] += 1 if tc.tag_row else 0
						check(words.size() in [1, 2] and words.all(func(r: Rect2): return r.position.y >= 0.0 and under.all(func(o: Rect2): return o.has_area() and not r.intersects(o)))
							and not tc.regen_badge.intersects(tc._well_rect) and not tc.regen_badge.intersects(tc.close_rect) and (words.size() == 1 or words[0].end.y <= words[1].position.y + 0.5),
							"%s at %.2f: \"%s\" (%s) %s clears its tag %s and the frame %s" % [window, player, ship_name, side, words, tc.regen_badge, tc._well_rect])
			for code: String in ["V15_37", "I8_37", "H4_11", "D20_23"]:
				for sec: String in ["prow", "mid", "eng"]:
					var called: Dictionary = _foe().called.duplicate(true)
					called.sec = sec
					await _pin(h, _foe({"code": code, "called": called}))
					var label: Array = tc.items.filter(func(it): return it.role in ["loss", "called_mod"])
					var crit: Array = label.filter(func(it): return it.role == "called_mod")
					var figure: Array = tc.impact.tags.filter(func(t): return t.k == sec)
					var clash := []
					for i in label.size():
						for j in range(i + 1, label.size()):
							if _rect(label[i]).intersects(_rect(label[j])):
								clash.append([label[i].t, label[j].t])
					rows.crit += 1
					check(clash.is_empty() and crit.map(func(it): return it.t) == ["+15%", "crit"] and figure.size() == 1
						and crit.all(func(it): return it.y >= figure[0].r.end.y) and crit.all(func(it): return tc.crit_badge.grow(0.5).encloses(_rect(it))),
						"%s at %.2f, %s on %s: the crit line stands under the called section's loss, clear of it (%s, %s)" % [window, player, sec, code, clash, label.map(func(it): return [it.t, it.y, it.h, it.bg])])
			await _free(h)
	check(rows.values().min() >= 10, "the names and labels above cover every form (%s)" % rows)


# Every hull the game draws a section card for: the fleets' own table and each authored silhouette.
func _hull_codes() -> Array:
	var codes: Array = Array(DirAccess.get_files_at(HULLS)).filter(func(f): return str(f).ends_with(".png")).map(func(f): return str(f).trim_suffix(".png"))
	for code: String in HullTable.AI_HULLS.values():
		if not codes.has(code):
			codes.append(code)
	return codes


# What is wrong with the sections on a card now: "" when all three slices stand in the well in order and say their hull on hover,
# their loss plates stand in the same order clear of each other and of the ship's own figures and add up to what the hull
# loses, and the called one has its crit line under its plate.
func _label_fault(tc, sec: String) -> String:
	var zones := ["prow", "mid", "eng"]
	for zk: String in zones:
		if not tc.section_rects.has(zk) or not tc._well_rect.grow(0.01).encloses(tc.section_rects[zk]):
			return "%s is missing or leaves the frame" % zk
		if not tc.hits.any(func(x): return x.r == tc.section_rects[zk] and str(x.arg) == zk and (str(x.tip).contains(" hull") or str(x.tip).contains("already destroyed"))):
			return "%s lost its HP" % zk
	var plates: Array = tc.impact.tags
	var words: Array = tc.items.filter(func(it): return it.role in ["loss", "called_mod"])
	for i in plates.size():
		if not tc._well_rect.encloses(plates[i].r):
			return "the plate on %s leaves the frame" % plates[i].k
		if tc.meters.any(func(m): return plates[i].r.intersects(m.chip)):
			return "the plate on %s covers the ship's figures" % plates[i].k
		if i > 0 and (plates[i].r.position.x < plates[i - 1].r.end.x or zones.find(plates[i].k) <= zones.find(plates[i - 1].k)):
			return "the plates on %s and %s touch or are out of order" % [plates[i - 1].k, plates[i].k]
	for i in words.size():
		if not (plates.map(func(t): return t.r) + [tc.crit_badge]).any(func(r): return r.grow(1.0).encloses(_rect(words[i]))):
			return "\"%s\" stands outside its plate" % words[i].t
		for j in range(i + 1, words.size()):
			if _rect(words[i]).intersects(_rect(words[j])):
				return "\"%s\" and \"%s\" touch" % [words[i].t, words[j].t]
	if _plates(tc).values().reduce(func(sum, n): return sum + n, 0) != tc.impact.take or not _plates(tc).values().all(func(n): return n > 0):
		return "the plates %s do not add up to %d" % [_plates(tc), tc.impact.take]
	if sec != "" and not (words.any(func(it): return it.role == "called_mod" and str(it.t).begins_with("+15%")) and tc._well_rect.encloses(tc.crit_badge) and not tc.meters.any(func(m): return tc.crit_badge.intersects(m.chip))
			and not plates.any(func(t): return tc.crit_badge.intersects(t.r)) and tc.call_bracket.grow(1.0).encloses(tc.crit_badge)):
		return "the crit bonus left the called section"
	return ""


# Clicks every corner and the middle of every word on the loss plates and the crit line, then the middle of every slice. "" when each
# one aims at the section it stands for. `said` collects what the card emits.
func _click_fault(tc, said: Array[String], sec: String) -> String:
	var words: Array = tc.items.filter(func(x): return x.role in ["loss", "called_mod"])
	for it: Dictionary in words:
		var r := _rect(it)
		var owner: Array = [sec] if it.role == "called_mod" else tc.impact.tags.filter(func(t): return t.r.grow(1.0).encloses(r)).map(func(t): return t.k)
		if owner.size() != 1:
			return "\"%s\" stands on %s" % [it.t, owner]
		for at: Vector2 in [Vector2(0.5, 0.5), Vector2(0.02, 0.1), Vector2(0.98, 0.1), Vector2(0.02, 0.9), Vector2(0.98, 0.9)]:
			said.clear()
			tc._on_pinned_gui_input(_press(r.position + r.size * at, true))
			if said != owner:
				return "\"%s\" of %s aims at %s" % [it.t, owner, said]
	for zk: String in ["prow", "mid", "eng"]:
		var middle: Vector2 = tc.section_rects[zk].get_center()
		said.clear()
		tc._on_pinned_gui_input(_press(middle, true))
		if said != [zk]:
			return "the middle of %s aims at %s" % [zk, said]
	return ""


# Review round 2, P0: no section's plate touches another one, whatever the frame has room for. Every hull at the reviews' two low
# windows, with a regen tag wrapped under a long name and without, then at 720p to 4K from 90% to 140%, then frames of every
# height. Round 3: on all of them a click aims at what it lands on. Round 4: every section keeps its HP on all of them, called or
# not, on its hover (issue 4742).
func _check_labels() -> void:
	var codes := _hull_codes()
	var bad: Array[String] = []
	var said: Array[String] = []
	var ear := func(sec: String) -> void: said.append(sec)
	var seen := {"the lowest frame": 0, "the lowest frame under a wrapped tag": 0, "a plate wider than its slice": 0, "every plate on its slice": 0, "three figures on a plate": 0, "cards": 0}
	var look := func(tc, d: Dictionary, sec: String, tag: String) -> void:
		var mid := Vector2(root.size) * Vector2(0.5, 0.35)
		var called: Dictionary = _foe().called.duplicate(true)
		called.sec = sec
		tc.set_pinned_ship(_foe(d.merged({"called": called})), mid, Rect2(mid, Vector2(80, 60)))
		var low: bool = tc.squeeze == 1
		seen.cards += 1
		seen["a plate wider than its slice" if tc.impact.tags.any(func(t): return t.r.size.x > tc.section_rects[t.k].size.x) else "every plate on its slice"] += 1
		seen["the lowest frame"] += 1 if low else 0
		seen["the lowest frame under a wrapped tag"] += 1 if low and tc.tag_row else 0
		seen["three figures on a plate"] += 1 if _words(tc, "loss").any(func(t): return t.length() >= 4) else 0
		var fault := _label_fault(tc, sec)
		if fault != "":
			bad.append("%s, %s with %s called: %s %s" % [tag, d.code, sec if sec != "" else "nothing", fault, tc.impact.tags])
		fault = _click_fault(tc, said, sec)
		if fault != "":
			bad.append("%s, %s with %s called: %s" % [tag, d.code, sec if sec != "" else "nothing", fault])
	var plain := {"name": "Thorn", "regen_tag": ""}
	var wrapped := {"name": "Daybreak-class dreadnought", "regen_tag": "+3/rd · RISES"}
	# The card shares the ship's hull out over its sections, so each set comes with the hull it adds up to, and a volley that takes
	# half of it or more. No ship has the last. (The two large ones cannot be emptied: their odds would take seconds to count.)
	var guns := func(times: float) -> Array: return _foe().weapon_odds.map(func(wo: Dictionary) -> Dictionary: return wo.merged({"hl_take": float(wo.get("hl_take", 0.0)) * times}, true))
	var small := {"sections": _secs()}
	var big := {"hp": 419.0, "maxHp": 495.0, "weapon_odds": guns.call(7.0), "sections": [{"label": "PROW", "fraction": 0.8, "lost": false, "hp": 122, "max": 151}, {"label": "MID", "fraction": 0.7, "lost": false, "hp": 137, "max": 184}, {"label": "ENG", "fraction": 1.0, "lost": false, "hp": 160, "max": 160}]}
	var huge := {"hp": 4190.0, "maxHp": 4950.0, "weapon_odds": guns.call(70.0), "sections": big.sections.map(func(s: Dictionary) -> Dictionary: return s.merged({"hp": s.hp * 10, "max": s.max * 10}, true))}
	var tight: Array = [[Vector2i(1024, 768), 1.4], [Vector2i(800, 1000), 1.3]]
	var wide: Array = []
	for window: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]:
		for player: float in [0.9, 1.0, 1.15, 1.3, 1.4]:
			wide.append([window, player])
	for at: Array in tight + wide:
		var h := await _hud(at[0], at[1])
		await _pin(h, _foe())   # seats the card in this window's dock
		var tc = h.target_card
		tc.called_selected.connect(ear)
		var tag := "%s at %.2f" % at
		if at in tight:   # the review's own card: PROW 11, MID 17 and ENG 9, whichever is called
			for sec: String in ["", "prow", "mid", "eng"]:
				look.call(tc, plain.merged({"code": "I8_37"}).merged(small), sec, tag)
				var hp: Array = ["prow", "mid", "eng"].map(func(zk): return str(tc.hits.filter(func(x): return str(x.arg) == zk)[0].tip).get_slice(": ", 1).get_slice(" hull", 0))
				var want: Dictionary = {"": {"prow": 11, "mid": 11, "eng": 6}, "prow": {"prow": 11, "mid": 11, "eng": 6}, "mid": {"prow": 6, "mid": 17, "eng": 5}, "eng": {"prow": 7, "mid": 12, "eng": 9}}[sec]
				check(hp == ["11 of 17", "17 of 40", "9 of 14"] and _plates(tc) == want and tc.crit_badge.has_area() == (sec != ""), "%s, Thorn with %s called: every section keeps its HP, and the called one loses its own first (%s, %s)" % [tag, sec if sec != "" else "nothing", hp, _plates(tc)])
		for i in codes.size():
			for sec: String in ["", "prow", "mid", "eng"]:
				for ship: Dictionary in [plain, wrapped] if at in tight else [[plain, wrapped][i % 2]]:
					look.call(tc, ship.merged({"code": codes[i]}).merged(big if i % 3 == 0 else small), sec, tag)
		await _free(h)
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	await _frames()
	# The seat by hand: a raised slot with 90 to 330 px of room, and the docked one, from the widest frame to the narrowest.
	var card := TargetCard.new()
	root.add_child(card)
	card.called_selected.connect(ear)
	await _frames()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4630
	var squeezes := {}
	var narrowest := INF
	var seats := []   # [the room across, the room over the dock (0: docked)]
	for room: float in [345.0, 520.0, 940.0]:   # issue 4742: the narrowest seat a dock has is 345
		for tall: float in [0.0, 90.0, 150.0, 170.0, 190.0, 205.0, 220.0, 250.0, 330.0]:
			seats.append([room, tall])
	for i in 30:   # a frame gives up its width point by point, down to the narrowest
		seats.append([345.0 + i * 5.0, 170.0 if i % 3 == 0 else 0.0])
	for k: float in [0.67, 1.2, 2.0]:
		for seat: Array in seats:
			card.k = k
			card.set_dock(Rect2(0, 100, seat[0] * k, 174.0 * k), Rect2(), seat[1] > 0.0, seat[1] * k)
			for sec: String in ["", "prow", "mid", "eng"]:
				for ship: Dictionary in [plain, wrapped]:
					look.call(card, ship.merged({"code": ["D20_23", "V15_37", "S1_51"][rng.randi_range(0, 2)], "shMax": 0.0 if rng.randf() < 0.2 else 20.0}).merged([small, big, huge][rng.randi_range(0, 2)]), sec, "k %.2f, %d wide, %d high" % [k, seat[0], seat[1]])
					squeezes[card.squeeze] = true
					narrowest = minf(narrowest, card._well_rect.size.x / k)
	# Round 3's nit: a called section with figures of four digits makes a row a little wider than the narrowest frames, and a long
	# hull still held it, so PROW ran out of the left side.
	for code: String in codes.filter(func(c): return str(c).get_slice("_", 0) in ["V14", "B16", "E15"]):
		for k: float in [1.15, 1.8, 2.2]:
			for room in range(345, 381, 3):
				card.k = k
				card.set_dock(Rect2(0, 100, room * k, 174.0 * k), Rect2(), false, 0.0)
				look.call(card, plain.merged({"code": code}).merged(huge), "mid" if room % 2 == 0 else "prow", "k %.2f, %d wide" % [k, room])
	card.queue_free()
	await _frames()
	check(bad.is_empty(), "no section's plate touches another, leaves the frame or loses its slice (%d faults: %s)" % [bad.size(), bad.slice(0, 5)])
	check(codes.size() >= 49 and seen.values().min() >= 100 and squeezes.size() == 2 and narrowest < 324.0, "the cards above take every form at every squeeze (%s, %s, the narrowest frame %.0f)" % [seen, squeezes.keys(), narrowest])


# Review round 3, P1: on a card with no gun rows the fold note lost its last word to dots at 115% UI scale and up. It is one fixed line
# that says why the shot must miss, so the column makes room for all of it. The planned burn can be any length and keeps its limit.
func _check_fold_note() -> void:
	# Issue 4742: with its guns in the picture the card says 0% in that gun's row and why on its hover. The narrow card has the note.
	var forms := {"on a gun's hover": 0, "over the ship": 0}
	for case: Array in [[Vector2i(1280, 720), true], [Vector2i(1920, 1080), true], [Vector2i(2560, 1440), true], [Vector2i(3840, 2160), true], [Vector2i(1024, 768), true], [Vector2i(1024, 768), false]]:
		for player: float in [1.0, 1.15, 1.3, 1.4]:
			var window: Vector2i = case[0]
			var h := await _hud(window, player)
			h.ledger.range_deck = case[1]   # the old deck, until D6: only its seat is too narrow for the gun rows
			h.ledger.mark()
			h.ledger.ensure_layout()
			var tc = h.target_card
			var inside := func() -> Rect2: return Rect2(Vector2.ZERO, tc.pinned_card.size)
			for gun_name: String in ["Null cannon", "Heavy sear flank battery"]:
				for alone: bool in [false, true]:
					var guns: Array = _foe().weapon_odds
					guns[0].merge({"name": gun_name, "folded": true, "hit": 0, "dmg": 0, "sh_take": 0.0, "hl_take": 0.0, "why": HudModel.FOLD_NOTE}, true)
					if alone:
						guns = [guns[0]]
					await _pin(h, _foe({"weapon_odds": guns, "bearing": 1 if alone else 2}))
					var note: Array = tc.items.filter(func(it): return it.t == HudModel.FOLD_NOTE)
					var others: Array = tc.items.filter(func(it): return it.t != HudModel.FOLD_NOTE).map(_rect) + tc.pills.map(func(p): return p.r) + tc.gun_icons.map(func(g): return g.r) + [tc._well_rect]
					var zero: Array = tc.items.filter(func(it): return it.role == "weapon_pct" and it.t == "0%")
					if tc.wide:
						check(note.is_empty() and zero.size() == 1 and tc.hits.any(func(x): return int(x.get("wrow", -1)) == 0 and x.tip.begins_with("%s misses, because the target folds away from it." % gun_name)),
							"%s at %.2f, %s%s: a folded gun reads 0%% and says why on hover (%s)" % [window, player, gun_name, " alone" if alone else "", tc.hits.map(func(x): return x.tip)])
						forms["on a gun's hover"] += 1
						continue
					check(note.size() == 1 and inside.call().encloses(_rect(note[0])) and not others.any(func(r: Rect2): return r.intersects(_rect(note[0]))) and not tc.items.any(func(it): return str(it.t).ends_with("..."))
						and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(tc.pinned_rect()),
						"%s at %.2f, %s%s: the whole fold note is on the card (%s)" % [window, player, gun_name, " alone" if alone else "", tc.items.map(func(it): return it.t)])
					if note.size() == 1 and _rect(note[0]).end.y <= tc._well_rect.position.y:
						forms["over the ship"] += 1
			await _pin(h, _foe({"burn_line": "4 hex burn to port and a turn to bring both broadsides to bear on the Glasswright Prism"}))
			var burn: Array = tc.items.filter(func(it): return str(it.t).begins_with("4 hex burn"))
			check(burn.size() == 1 and str(burn[0].t).ends_with("...") and tc.pinned_card.size.x <= 760.0 * h.k, "%s at %.2f: a planned burn of any length leaves the card its width (%.0f design px)" % [window, player, tc.pinned_card.size.x / h.k])
			await _free(h)
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	await _frames()
	check(forms.values().min() >= 4, "the fold note is read in every place it can stand (%s)" % forms)


func _press(at: Vector2, down: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = at
	ev.pressed = down
	return ev


# A click on the icon, a trait, the shots or the hit chance is a click on the gun, once.
func _check_clicks(h: HUD) -> void:
	await _pin(h, _foe())
	var tc = h.target_card
	var said: Array[int] = []
	tc.weapon_toggled.connect(func(i: int) -> void: said.append(i))
	check(tc.wide and tc.hits.filter(func(x): return x.act == "toggle_weapon").size() == 2, "one toggle a gun row")
	check([0, 1].all(func(i): return tc.hits.filter(func(x): return int(x.get("wrow", -1)) == i).size() == 1), "one row a gun, whatever its parts say (issue 4302)")
	var row: Rect2 = tc.hits.filter(func(x): return x.act == "toggle_weapon")[0].r
	var named: Array = tc.items.filter(func(it): return it.role == "weapon" and it.t == "1x22").map(_rect)
	var spots: Array = [tc.gun_icons[0].r.get_center(), named[0].get_center(), Vector2(row.end.x - 4.0, row.get_center().y)] + tc.trait_icons.map(func(t): return t.r.get_center())
	for at: Vector2 in spots:
		for down in [true, false]:
			tc._on_pinned_gui_input(_press(at, down))
	check(spots.size() == 5 and said == [0, 0, 0, 0, 0], "each part of the row toggles its gun once (%s)" % [said])
	var tips := {}
	for at: Vector2 in spots:
		tips[tc.hits[tc._hit_at(at)].tip] = true
		tc._on_pinned_gui_input(_move(at))
		check(tc._weapon_hover == 0, "a pointer on any part of the row lights that gun's arc")
	check(tips.size() == 5, "and each part has its own words (%s)" % [tips.keys()])


# Astra Slice 3, P2 6: a click takes a gun out while the pointer rests on its row. The row now says how to add it back, so the
# hover must too, where the row now stands, without the pointer moving. Off the card there is nothing to bring up to date.
func _check_still_pointer(h: HUD) -> void:
	await _pin(h, _foe())
	var tc = h.target_card
	var heard := []
	var ear := func(words: String, at: Vector2) -> void: heard.append([words, at])
	tc.hover_tip.connect(ear)
	var row: Rect2 = tc.hits.filter(func(x): return int(x.get("wrow", -1)) == 0)[0].r
	var named: Rect2 = _rect(tc.items.filter(func(it): return it.role == "weapon")[0])
	tc._on_pinned_gui_input(_move(named.get_center()))
	check(heard.size() == 1 and str(heard[0][0]).ends_with("Click to remove it from this volley."), "a pointer on a gun's shots says what a click does (%s)" % [heard])
	var off: Array = _foe().weapon_odds.duplicate(true)
	off[0].merge({"ready_fire": false, "excluded": true, "hit": -1, "reason": "Not in volley"}, true)
	heard.clear()
	await _pin(h, _foe({"weapon_odds": off, "bearing": 1}))
	var over: Vector2 = tc._hover_at - tc.pinned_card.position
	var now: Array = tc.hits.filter(func(x): return int(x.get("wrow", -1)) == 0 and Rect2(x.r).has_point(over))
	check(now.size() == 1 and not heard.is_empty() and heard[-1] == ["Oath lance is out of this volley. Click to add it back.", tc.pinned_card.position + Rect2(now[0].r).position],
		"a gun taken out under a still pointer says so at once, over its own row (%s, was %s)" % [heard, row])
	check(h.dtip.visible and h.dtip_text.text.contains("Click to add it back"), "and the screen shows those words, not the old ones (%s)" % h.dtip_text.text)
	heard.clear()
	await _pin(h, _foe({"weapon_odds": [off[2]], "bearing": 0, "returns": {}, "exp_shields": 0, "exp_hull": 0}))
	check(not heard.is_empty() and not heard.any(func(x): return str(x[0]).contains("Oath lance")) and tc._weapon_hover == -1, "a row that goes takes its words with it (%s)" % [heard])
	tc.pinned_card.mouse_exited.emit()
	heard.clear()
	await _pin(h, _foe())
	check(heard.is_empty(), "with the pointer off the card a refresh brings up no tip (%s)" % [heard])
	tc.hover_tip.disconnect(ear)


# Astra Slice 3, P2 3: the gun that cannot fire still says why, once: with the volley's total over the guns, or on a card too
# narrow for them on the result's own hover (issue 4742).
func _check_idle_guns(h: HUD) -> void:
	var guns: Array = _foe().weapon_odds
	var seats := {}
	for form: float in [1.0, 1.3, 1.8]:
		h.target_card.set_scale_k(form)
		for case: Dictionary in [{}, {"returns": {}}, {"weapon_odds": [guns[0], guns[2]], "bearing": 1}, {"weapon_odds": [guns[0], guns[2]], "bearing": 1, "returns": {}},
				{"exp_shields": 0, "shp": 0.0}, {"exp_shields": 0, "shp": 0.0, "shMax": 0.0, "weapon_odds": [guns[0], guns[2]], "bearing": 1}, {"exp_shields": 0, "planned": true}]:
			await _pin(h, _foe(case))
			var tc = h.target_card
			seats["%s, %s" % ["guns" if tc.wide else "no guns", "no shield" if case.has("exp_shields") else "shield"]] = true
			var tip := str(_pill(h, "volley").tip)
			check(_faults(tip).is_empty() and tip.begins_with("About %d damage on average" % (28 if case.has("exp_shields") else 34)) and tip.contains(", all to hull.") == case.has("exp_shields"),
				"k %.1f, %s: the damage says its split and the idle gun in two sentences at most (%s)" % [form, case.keys(), tip])
			var where: Array = tc.hits.filter(func(x): return str(x.tip).contains("Spark flak is point defense."))
			check(where.size() == 1 and (tip.contains("Spark flak") if tc.wide else tc.meters[-1].pill.encloses(where[0].r)) and _tip_at(tc, where[0].r.get_center() if not tc.wide else where[0].r.position + Vector2(2.0, 2.0)).contains("Spark flak is point defense."),
				"k %.1f, %s: the gun that stays out says why on the %s (%s)" % [form, case.keys(), "volley" if tc.wide else "result", where])
	h.target_card.set_scale_k(h.k)
	check(seats.size() == 4, "the cards above cover both forms, with a shield and without (%s)" % [seats.keys()])


# Astra Slice 3, P2 4: a wing has a hull and no sections, so nothing on its card names one or takes a called shot.
func _check_wing(h: HUD) -> void:
	await _pin(h, _foe({"cls": "Wing", "sections": [], "hp": 12.0, "maxHp": 20.0}))
	var tc = h.target_card
	check(not tc.items.any(func(it): return it.role in ["section", "section_hp", "called_mod"]) and tc.section_rects.is_empty() and tc.section_chips.is_empty()
		and tc.impact.parts.size() == 1 and _plates(tc) == {"": 12} and not tc.hits.any(func(x): return x.act == "called" or x.arg in ["prow", "mid", "eng"]) and not tc.call_cue_rect.has_area(),
		"a ship with no sections shows none and takes no called shot (%s)" % [tc.items.map(func(it): return it.t)])
	check(tc.paper_doll_hull_rect.has_area() and tc.hits.any(func(x): return x.tip.begins_with("12 of 20 hull left")) and tc.hits.any(func(x): return x.tip.begins_with("13 of 20 shield left")), "and still shows its hull and its shield on the ship")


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

# Issue 4830: the locked deck's groups for six ships and three guns, in design px from the band's left edge and the window's foot.
const LIVE := {"rail_r": [18, -110, 618, 96], "weapons_r": [-980, -184, 486, 170], "orders_r": [-476, -188, 234, 174], "end_r": [-224, -188, 206, 174]}


# The groups stand on the band's own margins at every size and never on one another, and the enemy card stands over them.
func _check_live_band(h: HUD, tag: String) -> void:
	var L = h.ledger
	L.ensure_layout()
	var vs := Vector2(root.size)
	var safe: Vector2 = Ledger.safe_band(vs, h.k)
	var pad: float = L.px(Ledger.MARGIN)
	var stacked: bool = L.rail_r.end.y <= L.weapons_r.position.y
	for group: String in LIVE:
		var want: Array = LIVE[group]
		var at := Rect2(want[0], want[1], want[2], want[3])
		at.position.x = (safe.x if want[0] >= 0 else safe.y) + at.position.x * h.k
		at.position.y = vs.y + at.position.y * h.k
		at.size *= h.k
		var now: Rect2 = L.get(group)
		if group == "rail_r" and (stacked or L.fleet_fit.pages > 1):
			check(absf(now.position.x - at.position.x) <= 1.0 and now.end.x <= safe.y and (stacked or now.end.x <= L.weapons_r.position.x),
				"%s: the strip starts on the margin and pages, or stands over the ruler, where all six ships have no room (%s)" % [tag, now])
			continue
		check(now.position.distance_to(at.position) <= 1.5 and now.size.distance_to(at.size) <= 1.5, "%s: %s is where it was locked (%s, want %s)" % [tag, group, now, at])
	check([L.turn_r].all(func(r): return absf(r.position.x - safe.x - pad) <= 1.0) and [L.foe_r, L.menu_r, L.log_r, L.end_r].all(func(r): return absf(r.end.x - safe.y + pad) <= 1.0)
		and L.hits.all(func(x): return Rect2(x.r).position.x >= safe.x and Rect2(x.r).end.x <= safe.y), "%s: every corner panel and button stands on the band's edges (%s)" % [tag, [L.turn_r, L.foe_r, L.menu_r, L.log_r, L.end_r]])
	check(L.dock_raised and absf(L.dock_slot.position.x - safe.x - pad) <= 1.0 and L.dock_slot.end.y <= L.sheet_r.position.y and L.dock_slot.end.x <= safe.y - pad + 1.0,
		"%s: the enemy card's seat is over the deck, from its left margin (%s)" % [tag, L.dock_slot])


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
		var margin: float = h.ledger.px(Ledger.MARGIN)
		check(absf(h.ledger.rail_r.position.x - margin) <= 1.0 and h.ledger.turn_r.position == Vector2(margin, margin), "P2-12: %s keeps one margin all round" % case[0])
		h.ledger.range_deck = false   # the old deck, until D6
		h.ledger.mark()
		h.ledger.ensure_layout()
		var want: float = h.ledger.px(Ledger.COMPACT_MARGIN if case[1] else Ledger.MARGIN)
		check(h.ledger.ship_r.position.x == want and h.ledger.turn_r.position.y == h.ledger.px(14 if case[1] else 18),
			"P2-12: %s takes the %s deck" % [case[0], "compact" if case[1] else "full"])
		await _free(h)
