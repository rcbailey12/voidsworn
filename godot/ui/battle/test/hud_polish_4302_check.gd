extends SceneTree
## Issue 4302 (Post-Wave-3B UI Polish A): the battle HUD's invariants, driven through the real HUD and a live battle at
## 1920x1080 and 2560x1440, each at 1.0, 1.15 and 1.3 UI scale (the pause menu has ui/test/pause_menu_4302_check.gd).
##   1. One gunmetal material: the console panels are the kit's own frame, and a warm H5 ink turns to steel on load.
##   2. Issue 4830: the target card stands 6 design px over the deck from its left margin, the groups of the deck share one
##      foot with clear air between them, and pinning a card moves none of them.
##   3. The ruler stays while a target card with gun rows is up; twin guns read Port and Stbd.
##   4. The enemy's regen tag shows whole at every scale, in the warning tint; the section figures add up to the hull.
##   5. Menu has its own plate; no Threat figure; a ship's tile shows its hull, and its hover the hull and shield in full.
##   6. Every order has its own place in the orders group, in Title Case, and nothing there folds away.
##   7. The enemy strength bar replaces the CP sentence and marks where the fleet breaks.
##   8. Off-screen markers keep off every panel, above the dock and apart; enemies are red, the objective gold, and the
##      chevron clears both the ring and the diamond.
##   9. Callouts: five roles by colour, three sizes (17, 19 and 22), figures in the HUD's number face and words in its text
##      face, and what you take never looks like what you deal.
##   -  Issue 4328: the comms banner shows all 24 admirals' names and the longest hails whole, clear of every panel, with a
##      short fleet, a full one and an enemy card up or not.
##  10. The terrain key and a tip card never cover the deck.
##      The open log drops its oldest lines before it touches a carrier's taller deck.
##  11. Live battle: guns that cannot bear on the pinned enemy fade; the objective never joins the enemy count; the relay
##      hex stays in the clear while a target is planned; the RELAY name never runs under a panel; the storm's swatch is
##      blue and debris is not the asteroids' colour; a won campaign battle ends on a compact card, not a second full one.
##  12. Issue 4407: that card is centred 76 design px down, clear of every corner block, with one line of figures, at most
##      two of the admiral's words, one ember button in Title Case, and nothing of the fight left over the board. At
##      1280x1024 and 1.3 UI scale the whole screen still fits, both with an enemy pinned and with the result up.
## Run: godot --headless --path godot --script res://ui/battle/test/hud_polish_4302_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Plate := preload("res://ui/battle/ship_plate.gd")
const Sections := preload("res://ui/battle/ship_section_state.gd")
const Board := preload("res://render/board.gd")
const CamRig := preload("res://render/camera_rig.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const UiScale := preload("res://ui/ui_scale.gd")
const Comms := preload("res://ui/battle/comms_banner.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")

const SIZES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES: Array[float] = [1.0, 1.15, 1.3]
const NARROW := Vector2i(1280, 1024)   # at 1.3: the least room the settings allow
const MINOR_WORDS := ["and", "for", "of", "the", "to", "a"]
const STATS := "3 enemy ships destroyed, 0 of yours lost, in 6 rounds."
# The longest line any admiral closes a win with, and the longest reason a battle gives for one.
const LAST_WORD := "Good shooting, everyone. Stand down to watch condition, get welders moving, and check casualties."
const CAUSE := "Their fleet broke and fled. Breaking their fleet wins even with the relay at 1/3."

var fails := 0
var passed := 0


func _init() -> void:
	Guard.arm(self, "hud_polish_4302_check", 150.0)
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
	_check_material()
	_check_sections()
	_check_float_rules()
	for size in SIZES:
		for scale in SCALES:
			await _check_hud(size, scale)
	await _check_narrow()
	await _check_live()
	UiScale.set_player(1.0)
	print("hud_polish_4302_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- pure rules

func _check_material() -> void:
	for k in [1.0, 1.3]:
		check(H5.console_box(k) == Kit.shared_box("t3_frame_utility", k), "material: a console panel is the kit's utility frame at k %.2f" % k)
	for base: Color in [H5.DECK_BASE, H5.WELL_BASE, H5.SEC_INK]:
		check(base.b >= base.r, "material: %s is a cool gunmetal, not the old brown" % base.to_html(false))
	var before := "<svg><path fill=\"#161311\"/><path fill=\"#ff8a3a\"/><path fill=\"#92b8e8\"/><path fill=\"#f0eade\"/></svg>"
	var after := H5.gunmetal(before)
	check(not after.contains("#161311"), "material: a warm dark ink is recoloured as an H5 part loads")
	for kept in ["#ff8a3a", "#92b8e8", "#f0eade"]:
		check(after.contains(kept), "material: ember, Glacier and ivory are left alone (%s)" % kept)


func _check_sections() -> void:
	# the reported case first: 49 + 40 + 0 beside a hull of 88
	for c in [[[49.0, 40.0, 0.0], 88.0, 120.0], [[21.4, 33.3, 33.3], 88.0, 117.0], [[0.0, 0.0, 12.6], 12.6, 90.0], [[30.0, 30.0, 30.0], 89.5, 90.0]]:
		var list: Array = []
		for v: float in c[0]:
			list.append({"hp": roundi(v), "max": 50, "pool": ceili(v), "lost": v <= 0.0, "fraction": v / 50.0})
		var out := Sections.to_total(list, c[1], c[2])
		var sum := 0
		for s in out:
			sum += int(s.hp)
		check(str(sum) == str(Sections.Words.hull_text(c[1])), "sections: %s add up to the hull figure %s (%d)" % [str(c[0]), Sections.Words.hull_text(c[1]), sum])
		check(range(3).all(func(i: int) -> bool: return not bool(list[i].lost) or int(out[i].hp) == 0), "sections: a lost section stays 0")
	# Astra on PR 4306: a campaign ship at 1/135 with three standing sections read 0 + 0 + 0. Each case: the three
	# sections' own HP, the broken ones, the hull, and the figures expected out.
	for c in [[[0.0, 0.0, 0.0], [], 1.0, [0, 1, 0]], [[0.4, 0.3, 0.3], [], 0.2, [0, 1, 0]], [[0.4, 0.0, 0.3], ["mid"], 1.0, [1, 0, 0]],
			[[0.0, 0.0, 0.4], ["prow", "mid"], 1.0, [0, 0, 1]], [[0.4, 0.4, 0.4], [], 4.0, [1, 2, 1]],
			[[0.4, 0.3, 0.3], [], 0.0, [0, 0, 0]], [[0.0, 0.0, 0.0], ["prow", "mid", "eng"], 0.0, [0, 0, 0]]]:
		var unit := {"hp": c[2], "maxHp": 135.0, "weapons": [], "shieldOff": false, "shMax": 0.0, "sec": {}}
		for i in 3:
			unit["sec"][Sections.KEYS[i]] = {"hp": c[0][i], "max": [40.0, 55.0, 40.0][i], "broken": Sections.KEYS[i] in c[1]}
		var got := Sections.read(unit).map(func(part: Dictionary) -> int: return int(part.hp))
		check(got == c[3], "sections: hull %s/135 over %s with %s broken reads %s, not %s" % [Sections.Words.hull_text(c[2]), str(c[0]), str(c[1]), str(c[3]), str(got)])
		check(str(got[0] + got[1] + got[2]) == Sections.Words.hull_text(c[2]), "sections: %s adds up to a hull of %s" % [str(got), Sections.Words.hull_text(c[2])])


func _check_float_rules() -> void:
	var cases := [
		["−12 shield", "#92b8e8", false, &"shield"], ["Shields down\n−12 shield", "#9fe2ff", true, &"shield"],
		["−9 hull", "#ffad3b", false, &"dealt"], ["−9 hull", "#ffad3b", true, &"taken"],
		["Critical −31 hull", "#ffd27a", false, &"dealt"], ["Critical −31 hull", "#ffd27a", true, &"taken"],
		["Fire −5", "#f08a4b", true, &"taken"], ["Repair +8 hull", "#8ff0a0", true, &"gain"], ["Regen +4 hull", "#ddc4ff", false, &"gain"],
		["Bloodied +15%", "#ff9f3a", false, &"note"], ["Miss", "#9a9384", false, &"note"], ["Braced", "#9fd4ff", true, &"note"],
		["Engines destroyed", "#a06bff", false, &"foe_loss"], ["Engines destroyed", "#f0b35a", true, &"taken"]]
	for c in cases:
		check(HUD.float_role(c[0], Color(c[1]), c[2]) == c[3], "callouts: \"%s\" on %s ship is %s (%s)" % [str(c[0]).replace("\n", " / "), "your" if c[2] else "an enemy",
			c[3], HUD.float_role(c[0], Color(c[1]), c[2])])
	var inks := {}
	for role in [&"shield", &"dealt", &"taken", &"gain", &"note"]:
		inks[HUD.float_colour(role, Color.WHITE).to_html(false)] = true
	check(inks.size() == 5, "callouts: the five roles have five colours")
	check(HUD.float_colour(&"shield", Color.WHITE) == GS.GLACIER and HUD.float_colour(&"dealt", Color.WHITE) != GS.GLACIER,
		"callouts: Glacier is for shields only")
	check(not HUD.float_colour(&"taken", Color.WHITE).is_equal_approx(GS.HUNTER), "callouts: damage taken is not the Hunter's red")
	check(HUD.float_colour(&"gain", Color("#ddc4ff")).is_equal_approx(Color("#ddc4ff")), "callouts: Eclipse mends in its own violet, never green (issue 1641)")
	var tiers := ["−3 hull", "−12 hull", "−31 hull"].map(func(t: String) -> int: return HUD.float_tier(t, &"dealt"))
	check(tiers == [0, 1, 2] and HUD.FLOAT_SIZE == [17, 19, 22], "callouts: 3, 12 and 31 damage take the three sizes, 17, 19 and 22 (%s, %s)" % [str(tiers), str(HUD.FLOAT_SIZE)])
	check(HUD.float_tier("Critical −4 hull", &"dealt") == 2 and HUD.float_tier("Miss", &"note") == 0 and HUD.float_tier("Repair +40 hull", &"gain") == 1,
		"callouts: a critical is the largest, a note the smallest, a repair never outshouts a hit")


# ---------------------------------------------------------------- the HUD at one size and scale

func _secs() -> Array:
	return Sections.to_total([{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 49, "max": 49, "pool": 49},
		{"label": "MID", "fraction": 0.8, "lost": false, "hp": 40, "max": 50, "pool": 40},
		{"label": "ENG", "fraction": 0.0, "lost": true, "hp": 0, "max": 40, "pool": 0}], 88.0, 139.0)


func _foe() -> Dictionary:
	return {"id": "e0", "name": "Sepulchre of the Ninth Vigil", "side": "enemy", "cls": "Cruiser", "code": "C13s_23", "hunter": false,
		"hp": 88.0, "maxHp": 139.0, "sh": [9, 4, 2, 4], "shp": 9.0, "shMax": 40.0, "arm": 20, "ev": 10, "sections": _secs(),
		"hull_regen": 3, "reassembly": true, "regen_tag": "+3/rd · RISES", "damage_summary": "", "quad": 0, "fire": {"verb": "Fire 2 guns"},
		"can_call": true, "called": {"sec": "", "crit": 15, "aim": 10, "secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": false}]},
		"weapon_odds": [
			{"i": 0, "name": "Heavy sear battery", "arc": "P", "ready_fire": true, "hit": 82, "dmg": 14, "shots": 1, "dmg_mult": 14, "why": "",
				"armed": false, "best": true, "sh_take": 6.0, "hl_take": 8.0, "sh_mark": &"full", "arm_mark": &"full", "sh_tip": "", "arm_tip": ""},
			{"i": 1, "name": "Heavy sear battery", "arc": "S", "ready_fire": true, "hit": 68, "dmg": 9, "shots": 3, "dmg_mult": 3, "why": "",
				"armed": false, "best": false, "sh_take": 3.0, "hl_take": 6.0, "sh_mark": &"part", "arm_mark": &"stop", "sh_tip": "", "arm_tip": ""}],
		"bearing": 2, "hit": 82, "exp_shields": 9, "exp_hull": 14, "los_blocked": false, "los_text": "", "line": "", "defenses": "",
		"returns": {"wi": 0, "gun": "Flank battery", "hit": 52, "dmg": 18, "guns": 2}}


func _feed(h) -> void:
	h.set_info({"foe_name": "Eclipse", "foe_ships": 4, "heat": 0, "heat_tip": "Threat 0 of 9.", "strength": {"now": 14, "start": 20, "breaks": 7}})
	h.set_command("Fire for effect", true)
	h.set_top(1, "Your turn (3 ready)", "Break fleet · 14 CP now · 7 CP or less", "End ship (Space)", true, false, false, "Win: cut the enemy fleet to 7 CP or less.")
	h.set_roster([{"id": "p0", "name": "Unyielding Oath", "cls": "Cruiser", "code": "V15_37", "hp": 135, "maxHp": 135, "shMax": 55, "shp": 40,
		"status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0}])
	h.set_panel({"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "side": "player", "flag": true, "hp": 135, "maxHp": 135, "sh": [12, 15, 20, 11],
		"shMax": 40, "shp": 40, "code": "V15_37", "sections": [{"label": "PROW", "fraction": 1.0, "lost": false}, {"label": "MID", "fraction": 1.0, "lost": false},
			{"label": "ENG", "fraction": 1.0, "lost": false}], "stats": "", "captain": "", "move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 0, "flags": "",
		"weapons": Deck.with_specs([{"i": 0, "name": "Heavy sear battery", "arc": "P", "kind": "battery", "range": 5, "distance": 4, "hit": 82, "why": "", "ready": true, "dmg": 14, "cost": "free", "desc": ""},
			{"i": 1, "name": "Heavy sear battery", "arc": "S", "kind": "battery", "range": 5, "distance": 4, "hit": 68, "why": "", "ready": true, "dmg": 9, "cost": "free", "desc": ""},
			{"i": 2, "name": "Oath lance", "arc": "F", "kind": "lance", "range": 7, "distance": 4, "hit": -1, "why": "out of arc", "ready": true, "dmg": 0, "cost": "CD 2", "desc": ""}]),
		"orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": ""}, {"text": "Ram (X)", "act": "ram", "on": true, "tip": ""},
			{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]})
	h.set_target({})
	h.set_card({"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "flag": true, "tag": "ACTING", "more": "", "steps": [], "hint": "", "say": "", "planned": true,
		"consequence": "Firing ends this ship's movement and can't be undone.", "aim": true, "teach": false,
		"buttons": [{"text": "Fire 2 guns (Enter)", "act": "confirm", "on": true, "primary": true}, {"text": "Clear plan (Esc)", "act": "cancel", "on": true},
			{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}, {"text": "End ship (Space)", "act": "end", "on": true, "big": true},
			{"text": "Step back (Backspace)", "act": "undo", "on": true, "tip": ""}]})
	h.set_phase("player", "", -1.0, {})
	h.set_legend("Relay", "", [["Relay (gold hex)", "#ffc759", ""], ["Ion storm", "#2e8ff5", ""], ["Debris", "#dbc48f", ""], ["Asteroids, Wreck", "#f28f3d", ""], ["Moonlet (solid)", "#f28f3d", ""]])


func _words(items: Array) -> Array:
	return items.map(func(it) -> String: return str(it.t))


func _of(items: Array, role: String) -> Array:
	return items.filter(func(it) -> bool: return str(it.role) == role)


func _title_case(text: String) -> bool:
	var parts := text.split(" ", false)
	for i in parts.size():
		var w := parts[i]
		if not (i > 0 and w in MINOR_WORDS) and w.left(1) != w.left(1).to_upper():
			return false
	return true


func _check_hud(size: Vector2i, scale: float) -> void:
	var tag := "%dx%d at %.2f" % [size.x, size.y, scale]
	root.size = size
	UiScale.set_player(scale)
	var h = HUD.new()
	root.add_child(h)
	await _frames(3)
	_feed(h)
	h.ledger.ensure_layout()
	var L = h.ledger
	var k: float = h.k

	# before a pin: the ruler's own rows, twin guns told apart on their hover
	var guns := func() -> Array: return L.hits.filter(func(x) -> bool: return x.has("wrow")).map(func(x) -> String: return x.gun.name)
	var twins := ["Heavy sear battery, Port", "Heavy sear battery, Stbd", "Oath lance"]
	check(L.weapons_r.has_area() and guns.call() == twins, "%s: the ruler lists the guns and names the twins Port and Stbd (%s)" % [tag, str(guns.call())])

	# pinned: the card over the deck
	h.pin_target(_foe(), Vector2(size) * 0.5, Rect2(Vector2(size) * 0.5, Vector2(80, 60)))
	await _frames(3)
	var tc = h.target_card
	await _check_dock(h, tag)
	var card: Rect2 = tc.pinned_rect()
	check(tc.wide and _words(_of(tc.items, "gun_side")) == ["Port", "Stbd"], "%s: the card has its gun rows, twins told apart" % tag)
	check(L.weapons_r.has_area() and guns.call() == twins, "%s: and the ruler keeps its own" % tag)

	await _check_comms(h, tag)

	# the regen tag and the section figures
	var badge := _of(tc.items, "regen_badge")
	check("".join(_words(badge)).replace(" ", "") == "+3/rd·RISES" and Rect2(Vector2.ZERO, card.size).encloses(tc.regen_badge), "%s: the regen tag shows whole on the card" % tag)
	check(badge.all(func(run) -> bool: return run.col == Plate.REGEN_COL) and badge[0].col != Plate.FRIEND_REGEN_COL and (badge[0].col as Color).r > (badge[0].col as Color).g,
		"%s: an enemy's repair reads as a warning, not friendly green" % tag)
	var names := _of(tc.items, "name")
	check(not names.is_empty() and names.all(func(n) -> bool: return not Rect2(n.x, n.y, n.w, n.h).grow(-1.0).intersects(tc.regen_badge)), "%s: the tag keeps off the name" % tag)
	# Issue 4742: a section's hull is on its slice's hover, and what the volley takes from it on its plate.
	var sum := 0
	for sec in ["prow", "mid", "eng"]:
		var tip := str(tc.hits.filter(func(x): return str(x.arg) == sec)[0].tip)
		sum += tip.get_slice(": ", 1).get_slice(" ", 0).to_int()
	var lost := 0
	for it in _of(tc.items, "loss"):
		lost -= str(it.t).to_int()
	check(sum == 88 and lost == tc.impact.take, "%s: the section figures add up to the hull they share (%d of 88), and the plates to what it loses (%d of %d)" % [tag, sum, lost, tc.impact.take])

	# the corner plates
	var words := _words(L.items)
	check(L.menu_r.has_area() and L.foe_r.has_area() and not L.menu_r.intersects(L.foe_r) and L.menu_r.end.y <= L.foe_r.position.y
		and L.hits.any(func(x) -> bool: return x.act == "menu" and L.menu_r.encloses(Rect2(x.r))), "%s: Menu stands on its own plate over the enemy's block" % tag)
	check(not words.any(func(t: String) -> bool: return t.begins_with("Threat")), "%s: no threat figure in the enemy's block" % tag)
	check(_menu_tip(L) == "Menu", "%s: with a plan open Esc belongs to Clear Plan, so Menu's hover does not claim it" % tag)

	# the ship's tile: its hull on the face, and both figures in full on the hover, written one way
	var tile: Dictionary = L.hits.filter(func(x) -> bool: return str(x.arg) == "p0")[0]
	check(_words(_of(L.items, "fleet_hull")) == ["135"] and str(tile.tip).contains("Hull 135 / 135.") and str(tile.tip).contains("Shield pool 40 / 55."), "%s: hull on the tile, hull and shield on its hover (%s)" % [tag, tile.tip])

	# the orders: each has its own place. Undo and Clear Plan over the turn pair, then the big Fire, Brace and Ram on one foot.
	var at := {}
	for x: Dictionary in L.hits:
		if x.act != "" and L.orders_r.encloses(x.r):
			at[x.act] = Rect2(x.r)
	check(at.size() == 7 and at.has_all(["undo", "cancel", "rotl", "rotr", "confirm", "brace", "ram"]), "%s: the orders group has these seven orders (%s)" % [tag, str(at.keys())])
	if at.size() == 7:
		for row: Array in [["undo", "cancel"], ["rotl", "rotr"], ["confirm", "brace", "ram"]]:
			for i in range(1, row.size()):
				check(at[row[i - 1]].end.x < at[row[i]].position.x and absf(at[row[i - 1]].end.y - at[row[i]].end.y) <= 1.0, "%s: %s stands left of %s on one foot" % [tag, row[i - 1], row[i]])
		check(at.undo.end.y <= at.rotl.position.y and at.rotl.end.y <= at.confirm.position.y, "%s: the plan's buttons, the turn pair and the big row stand in that order" % tag)
	check(not L.toggle_r.has_area() and not L.hits.any(func(x) -> bool: return x.act in ["deck_collapse", "fleet_collapse"]), "%s: nothing on the deck folds away" % tag)
	var labels: Array = _words(_of(L.items, "deck_word") + _of(L.items, "deck_chip"))
	check(labels.size() == 7 and ["Undo", "Clear Plan", "Turn", "Fire", "Brace", "Ram", "Command"].all(labels.has), "%s: the orders' words (%s)" % [tag, str(labels)])
	for text: String in labels:
		check(_title_case(text), "%s: \"%s\" is in Title Case" % [tag, text])

	# the strength bar
	var bars: Array = L.marks.filter(func(m) -> bool: return str(m.k) == "strength")
	check(bars.size() == 1 and L.strength_r.has_area() and L.strength_r.size.x > 200.0 * k and is_equal_approx(float(bars[0].breaks) / float(bars[0].start), 0.35)
		and float(bars[0].now) == 14.0, "%s: the enemy strength bar shows 14 of 20 and breaks at 7" % tag)
	check(not words.any(func(t: String) -> bool: return t.contains(" CP")) and words.has("Break their fleet"), "%s: the objective says what to do, with no CP figures" % tag)

	# the log's veil, the floor under every word
	check(L.dark_at(L.log_r.get_center()) >= 0.7, "%s: the log's veil is dark enough to read over a firing arc (%.2f)" % [tag, L.dark_at(L.log_r.get_center())])
	check(L.items.all(func(it) -> bool: return float(it.size) >= 17.0) and tc.items.all(func(it) -> bool: return float(it.size) >= 17.0), "%s: no word is under 17 px" % tag)

	_check_markers(h, tag, card)
	await _check_corner_cards(h, tag)
	await _check_float_sizes(h, tag)

	h.unpin_target()
	h.set_card({"name": "Unyielding Oath", "buttons": [{"text": "End ship (Space)", "act": "end", "on": true, "big": true}]})
	L.ensure_layout()
	check(_menu_tip(L) == "Menu (Esc)" and not _words(L.items).has("Esc"), "%s: with nothing to step back from, Menu's hover names Esc and its face does not" % tag)
	await _check_tall_deck(h, tag)
	await _check_victory(h, tag)
	h.queue_free()
	await _frames(2)


# Issue 4830. The card's seat comes from the deck alone and the deck never moves for the card, so every frame settles on the same
# rectangles, with a card up or not.
func _check_dock(h, tag: String) -> void:
	var L = h.ledger
	var tc = h.target_card
	var k: float = h.k
	await _frames(3)
	L.ensure_layout()
	var card: Rect2 = tc.pinned_rect()
	var groups: Array = [L.rail_r, L.weapons_r, L.orders_r, L.end_r]
	check(card.has_area() and L.dock_raised and absf(L.sheet_r.position.y - card.end.y - 6.0 * k) <= 1.0 and absf(card.position.x - L.rail_r.position.x) <= 1.0,
		"%s: the card stands 6 design px over the deck from its left margin (%s over %s)" % [tag, card, L.sheet_r])
	check(L.dock_slot.grow(0.5).encloses(Rect2(card.position.x, L.dock_slot.end.y - 1.0, card.size.x, 1.0)), "%s: the card keeps to its seat" % tag)
	check(groups.all(func(r: Rect2) -> bool: return r.has_area() and absf(r.end.y - L.rail_r.end.y) <= 1.0 and not r.intersects(card)), "%s: the deck has one foot and the card covers none of it" % tag)
	for i in range(1, groups.size()):
		var at := Vector2((groups[i - 1].end.x + groups[i].position.x) * 0.5, L.orders_r.end.y - 40.0 * k)
		check(groups[i].position.x - groups[i - 1].end.x >= 18.0 * k - 1.0 and not L.marks.any(func(m) -> bool: return str(m.k) == "rect" and Rect2(m.r).has_point(at)) and not h.over_ui(at),
			"%s: 18 design px or more of clear air at x %.0f, and the board takes the click there" % [tag, at.x])
	var seen := groups + [L.dock_slot, card]
	for i in 6:
		h._layout()
		L._dirty = true
		await _frames(1)
		L.ensure_layout()
		var now := [L.rail_r, L.weapons_r, L.orders_r, L.end_r, L.dock_slot, tc.pinned_rect()]
		if now != seen:
			check(false, "%s: the deck still moves on frame %d (%s, was %s)" % [tag, i, str(now), str(seen)])
			break
	h.unpin_target()
	await _frames(2)
	L.ensure_layout()
	check([L.rail_r, L.weapons_r, L.orders_r, L.end_r] == groups, "%s: with nothing pinned the deck stands where it did" % tag)
	h.pin_target(_foe(), Vector2(root.size) * 0.5, Rect2(Vector2(root.size) * 0.5, Vector2(80, 60)))
	await _frames(3)
	L.ensure_layout()


# Issue 4407: the result of a won campaign battle. exact is false only where the corner blocks leave less than its own room.
func _check_victory(h, tag: String, exact := true) -> void:
	var L = h.ledger
	var k: float = h.k
	var vs := Vector2(root.size)
	h.pin_target(_foe(), vs * 0.5, Rect2(vs * 0.5, Vector2(80, 60)))
	h.set_wave_marks({"arcs": [], "tag": "2 enemies can fire", "at": vs * 0.5})
	h.show_tip("Move here\n4 movement.", vs * 0.5)
	h.end_brief = true
	for case: Array in [["the longest last word", STATS + "\n\n" + LAST_WORD, 1, 1], ["the longest reason", CAUSE + "\n" + STATS + "\n\n" + LAST_WORD, 2, 1], ["the count alone", STATS, 1, 0]]:
		var at := "%s: victory, %s" % [tag, case[0]]
		h.show_end("Victory", case[1], true, true, "Continue to battle rewards")
		await _frames(3)
		var card: Rect2 = h.endcard.get_global_rect()
		var want := clampf(float(h.s(540)), float(h.s(440)), vs.x * 0.56)
		check(absf(card.get_center().x - vs.x * 0.5) <= 1.0 and card.size.x <= want + 1.0 and card.size.x >= h.s(440) - 1.0 and (not exact or absf(card.size.x - want) <= 1.0),
			"%s: the card is centred at its width (%s, wanted %.0f)" % [at, str(card), want])
		check((not exact or absf(card.position.y - h.s(76)) <= 1.0) and card.position.y >= h.s(76) - 1.0 and card.end.y < vs.y * 0.5, "%s: it stands near the top and leaves the middle clear (%s)" % [at, str(card)])
		for r: Rect2 in [L.turn_r, L.rail_r, L.foe_r, L.menu_r]:
			check(not card.intersects(r), "%s: it keeps off the panel at %s (card %s)" % [at, str(r), str(card)])
		var parts: Array = (h.endcard.get_meta("brief", null) as Control).get_children().filter(func(c: Node) -> bool: return c is Label)
		var heading: Label = parts[0]
		check(heading.text == "VICTORY" and heading.get_theme_font_size("font_size") == h.s(36), "%s: one VICTORY at 36 px" % at)
		var words: Array = parts.slice(1)
		check(words.size() == int(case[2]) + int(case[3]) and words.map(func(l: Label) -> String: return l.text).has(STATS), "%s: the figures and every other word are there (%d)" % [at, words.size()])
		for l: Label in [heading] + words:
			# one line of figures and two of the admiral's; the narrowest card may take one more for each
			var most := 1 if l == heading else (1 if l.text == STATS else 2) + int(not exact)
			check(l.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER and l.get_visible_line_count() == l.get_line_count() and l.get_line_count() <= most
				and l.get_theme_font_size("font_size") >= h.s(17) and card.encloses(l.get_global_rect()), "%s: \"%s\" is whole, centred and on %d lines or fewer (%d)" % [at, l.text.left(30), most, l.get_line_count()])
		var next: Button = h._end_first
		check(next.size.y <= h.s(54) + 1.0 and card.encloses(next.get_global_rect()) and absf(next.get_global_rect().get_center().x - vs.x * 0.5) <= 1.0,
			"%s: its button is centred and no taller than 54 px (%.0f)" % [at, next.size.y])
		check(next.atr(next.text) == "Continue to Battle Rewards" and next.get_minimum_size().x <= next.size.x + 0.5, "%s: the button reads \"%s\", whole" % [at, next.atr(next.text)])
		check(next.global_position.y - (words[-1] as Label).get_global_rect().end.y >= h.s(14), "%s: the button stands off the words above it" % at)
		var go := Kit.go(Button.new(), k)
		check(next.get_theme_stylebox("normal").get_class() == go.get_theme_stylebox("normal").get_class() and next.get_theme_color("font_color") == go.get_theme_color("font_color")
			and next.get_theme_font_size("font_size") == go.get_theme_font_size("font_size"), "%s: it is the kit's one ember button" % at)
		go.free()
		check(not h.plates_root.visible and not h._wave_layer.visible and not h.tip.visible and not h.dtip.visible and not h.target_card.pinned_rect().has_area() and not h.legend.visible,
			"%s: no plate, board mark, tip, target card or Terrain key stands behind it" % at)
	h.hide_end()
	check(h.plates_root.visible and h._wave_layer.visible and h.legend.visible, "%s: victory: the next fight has its plates, marks and Terrain key again" % tag)
	h.end_brief = false
	h.set_wave_marks({})


# Issue 4407: 1280x1024 at 1.3, the least room the settings allow. The fleet strip stands on its own row there.
func _check_narrow() -> void:
	root.size = NARROW
	UiScale.set_player(1.3)
	var h = HUD.new()
	root.add_child(h)
	await _frames(3)
	_feed(h)
	h.set_roster(_roster(6))
	var L = h.ledger
	var tc = h.target_card
	var screen := Rect2(Vector2.ZERO, Vector2(NARROW))
	var tag := "1280x1024 at 1.30"
	h.pin_target(_foe(), Vector2(NARROW) * 0.5, Rect2(Vector2(NARROW) * 0.5, Vector2(80, 60)))
	await _frames(4)
	L.ensure_layout()
	var names := ["the fleet", "the target card", "the orders", "the guns", "the right rail", "the round", "the enemy", "Menu", "the log"]
	var panels: Array = [L.rail_r, tc.pinned_rect(), L.orders_r, L.weapons_r, L.end_r, L.turn_r, L.foe_r, L.menu_r, L.log_r]
	check(L.dock_raised and panels[1].has_area() and L.rail_r.end.y <= L.weapons_r.position.y, "%s: the fleet and the target card stand over the ruler" % tag)
	for i in panels.size():
		check(screen.encloses(panels[i]), "%s: %s is whole on screen (%s)" % [tag, names[i], str(panels[i])])
		for j in range(i + 1, panels.size()):
			check(not panels[i].grow(-0.5).intersects(panels[j].grow(-0.5)), "%s: %s and %s stand apart (%s, %s)" % [tag, names[i], names[j], str(panels[i]), str(panels[j])])
	check(L.items.all(func(it) -> bool: return screen.encloses(Rect2(it.x, it.y, it.w, it.h)) and float(it.size) >= 17.0), "%s: every word on the decks is on screen at 17 px or more" % tag)
	await _check_victory(h, tag, false)
	h.queue_free()
	await _frames(2)


func _roster(n: int) -> Array:
	return range(n).map(func(i: int) -> Dictionary: return {"id": "p%d" % i, "name": "Unyielding Oath", "cls": "Cruiser", "code": "V15_37", "hp": 135, "maxHp": 135,
		"shMax": 55, "shp": 40, "status": "Up", "sel": i == 0, "done": false, "flag": i == 0, "new": false, "danger": 0})


# Every line an admiral can say as a battle opens (battle_voice.gd opening()), longest first.
func _hails() -> Array:
	var out: Array = []
	var voices: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://story/data/voices.json"))
	var said: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://story/data/situations.json"))
	for id in voices["admirals"]:
		for moment in ["start", "boss", "hunter"]:
			_lines_in(voices["admirals"][id].get(moment), out)
	_lines_in(said["by_enemy"], out)
	_lines_in(said["by_objective"], out)
	for fac in said["events"]:
		_lines_in(said["events"][fac].get("deadstar"), out)
	out.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length())
	return out


func _lines_in(v: Variant, out: Array) -> void:
	if v is Dictionary:
		for key in v:
			_lines_in(v[key], out)
	elif v is Array:
		for part in v:
			_lines_in(part, out)
	elif v is String:
		out.append(v.replace("{flagship}", "Unyielding Oath"))


# Issue 4328. Nothing in the banner is cut, and the banner stands clear of every panel, wherever the fleet list leaves it.
func _check_comms(h, tag: String) -> void:
	var banner: Comms = h.comms
	var L = h.ledger
	var admirals: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]["ADMIRALS"]
	var names: Array = admirals.values().map(func(a) -> String: return str(a["n"]))
	var hails := _hails()
	check(names.size() == 24 and hails.size() > 300 and str(hails[0]).length() > 100, "%s: comms: 24 admirals and their opening lines are read (%d, %d)" % [tag, names.size(), hails.size()])
	banner.set_process(false)
	for case: Array in [[1, false], [1, true], [5, true], [8, false], [12, true]]:
		var at := "%s: comms, %d ships%s" % [tag, case[0], ", enemy card up" if case[1] else ""]
		h.set_roster(_roster(case[0]))
		if not case[1]:
			h.unpin_target()
		elif not h.target_card.pinned_rect().has_area():
			h.pin_target(_foe(), Vector2(root.size) * 0.5, Rect2(Vector2(root.size) * 0.5, Vector2(80, 60)))
		await _frames(3)
		banner.clear()
		banner.enqueue(Comms.Kind.HAIL, {"id": "adm", "name": names[0]}, hails[0])
		h._layout()
		h.comms_still = true
		banner._process(0.0)
		h._layout()
		check(banner.visible and L.comms_slot.size.x >= roundf(400.0 * h.k) - 1.0, "%s: it shows in its full 400 px slot (%s)" % [at, L.comms_slot])
		var cut: Array = []
		for name: String in names:
			banner.current["identity"]["name"] = name
			banner._show_message()
			var label: Label = banner._speaker
			var font_px := label.get_theme_font_size("font_size")
			if label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x > label.size.x or font_px < roundi(26.0 * h.k):
				cut.append(name)
		check(cut.is_empty(), "%s: every admiral's name is whole at 26 px or more (cut: %s)" % [at, str(cut)])
		cut = []
		var tall := 0.0
		for line: String in hails + ["The lane is clear and the guns are warm. Hold formation and stay close now."]:
			banner.current["line"] = line
			banner._show_message()
			var label: Label = banner._line
			if label.get_visible_line_count() < label.get_line_count() or label.get_theme_font_size("font_size") < roundi(17.0 * h.k) or not Rect2(Vector2.ZERO, banner.size).encloses(label.get_rect()):
				cut.append(line)
			tall = maxf(tall, banner.size.y)
		check(cut.is_empty(), "%s: every opening line is whole (%d cut, first: %s)" % [at, cut.size(), cut.slice(0, 1)])
		check(banner._line.get_line_count() == 2 and banner._line.get_visible_line_count() == 2, "%s: a 75 character hail takes two lines (%d)" % [at, banner._line.get_line_count()])
		check(banner._speaker.get_rect().end.y <= banner._line.position.y + 1.0 and banner._tag.get_rect().end.y <= banner._speaker.position.y + 1.0 * h.k,
			"%s: tag, name and line keep to their own rows" % at)
		check(tall <= L.comms_slot.size.y + 0.5, "%s: the tallest message fits the slot (%.0f of %.0f)" % [at, tall, L.comms_slot.size.y])
		var room: Rect2 = L.comms_slot
		check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(room), "%s: the slot is on screen" % at)
		var panels: Array = L.blockers.duplicate()
		panels.append_array([L.turn_r, L.rail_r, L.weapons_r, L.orders_r, L.end_r, L.foe_r, L.menu_r, L.log_r, h.target_card.pinned_rect(), h.legend.get_global_rect()])
		var hit: Array = panels.filter(func(r: Rect2) -> bool: return r.has_area() and r.intersects(room.grow(-0.5)))
		check(hit.is_empty(), "%s: clear of every panel (slot %s, under %s)" % [at, room, str(hit)])
		# a two-line notice at the top of the screen
		h.toast("A long notice: reinforcements jump in at the far edge of the field next round, and a solar flare will knock every shield offline.")
		await _frames(3)
		var notice: Rect2 = h.toast_lbl.get_global_rect()
		check(notice.has_area() and not notice.intersects(room), "%s: and of a long notice (%s, slot %s)" % [at, notice, room])
		h.toast("")
	banner.clear()
	banner.set_process(true)
	h.set_roster(_roster(1))
	if not h.target_card.pinned_rect().has_area():
		h.pin_target(_foe(), Vector2(root.size) * 0.5, Rect2(Vector2(root.size) * 0.5, Vector2(80, 60)))
	await _frames(3)
	L.ensure_layout()


# A carrier with every order and an open three-line log: the log gives up its oldest lines before it touches the deck.
func _check_tall_deck(h, tag: String) -> void:
	h.set_log_preferences(true, false)
	for line in ["Scouts report your carriers.", "The enemy bolted on extra point defense.", "Contact: Eclipse. 4 ships on the scanners, and one of them is a carrier with all her wings out."]:
		h.add_log(line, "x")
	var orders: Array = [{"text": "Brace (B)", "act": "brace", "on": true, "tip": ""}, {"text": "Focus (H)", "act": "ability", "on": true, "tip": ""}]
	for stance in ["strike", "screen", "hunt"]:
		orders.append({"text": "Wings: " + stance, "act": "stance", "arg": stance, "spares": 1, "active": stance == "strike", "on": true, "tip": ""})
	orders.append_array([{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}])
	var guns: Array = []
	for i in 4:
		guns.append({"i": i, "name": "Sear battery", "arc": ["P", "S", "F", "T"][i], "kind": "battery", "range": 5, "distance": 4, "hit": -1, "why": "", "ready": true, "dmg": 0, "cost": "free", "desc": ""})
	Deck.with_specs(guns)
	h.set_panel({"name": "Wrath of Vesper", "cls": "Carrier", "side": "player", "flag": true, "hp": 135, "maxHp": 135, "sh": [10, 10, 10, 10], "shMax": 40, "shp": 40,
		"code": "V15_37", "sections": [], "stats": "", "captain": "", "move": [4, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 0, "flags": "", "weapons": guns, "orders": orders})
	h.set_card({"name": "Wrath of Vesper", "cls": "Carrier", "flag": true, "tag": "ACTING", "more": "", "steps": [], "hint": "", "say": "", "planned": false,
		"aim": false, "teach": true, "buttons": [{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true},
			{"text": "End ship (Space)", "act": "end", "on": true, "big": true, "primary": true}]})
	await _frames(2)
	var L = h.ledger
	L.ensure_layout()
	var log_words := _of(L.items, "log")
	check(L.log_r.has_area() and log_words.size() >= 2 and str(log_words[1].t) != "", "%s: the log still shows its latest line over a carrier's deck" % tag)
	for r: Rect2 in [L.weapons_r, L.orders_r, L.end_r, L.rail_r, L.foe_r, L.menu_r]:
		check(r.has_area() and not L.log_r.intersects(r), "%s: the open log keeps off the panel at %s (log %s)" % [tag, str(r), str(L.log_r)])
	for it in log_words:
		check(L.log_r.grow(1.0).encloses(Rect2(it.x, it.y, it.w, it.h)), "%s: \"%s\" is inside the log" % [tag, it.t])


func _check_markers(h, tag: String, card: Rect2) -> void:
	var view := Rect2(Vector2.ZERO, Vector2(root.size))
	var floor_y: float = h.edge_floor()
	view.end.y = floor_y
	check(floor_y <= minf(card.position.y, h.ledger.sheet_r.position.y), "%s: markers stand above the deck and the target card" % tag)
	var guides: Array[Dictionary] = [{"at": Vector2(card.get_center().x, root.size.y - 30.0), "dir": Vector2.DOWN, "count": 0, "objective": true}]
	for x in [h.ledger.ship_r.get_center().x, card.position.x + 40.0, card.get_center().x + 6.0, h.ledger.orders_r.get_center().x]:
		guides.append({"at": Vector2(x, root.size.y - 20.0), "dir": Vector2(0.2, 1.0).normalized(), "count": 1, "objective": false})
	guides.append({"at": Vector2(root.size.x - 12.0, h.ledger.orders_r.get_center().y), "dir": Vector2.RIGHT, "count": 2, "objective": false})
	var keep: Array[Rect2] = h.edge_keep_outs()
	for r: Rect2 in [h.ledger.rail_r, h.ledger.weapons_r, h.ledger.orders_r, h.ledger.end_r, card]:
		check(keep.any(func(q: Rect2) -> bool: return q.encloses(r.grow(-1.0))), "%s: the markers know the panel at %s" % [tag, str(r.position)])
	var spots: Array[Vector2] = h.edge_guide_layout(guides, keep, view)
	var r_px: float = h.s(HUD.EDGE_R)
	for i in spots.size():
		if not spots[i].is_finite():
			continue
		var disc := Rect2(spots[i] - Vector2.ONE * r_px, Vector2.ONE * r_px * 2.0)
		check(not keep.any(func(q: Rect2) -> bool: return q.intersects(disc)) and disc.end.y <= floor_y + 1.0, "%s: marker %d keeps off every panel" % [tag, i])
		for j in range(i + 1, spots.size()):
			check(not spots[j].is_finite() or spots[i].distance_to(spots[j]) >= h.s(HUD.EDGE_GAP) - 1.0, "%s: markers %d and %d stand apart" % [tag, i, j])
	check(spots[0].is_finite(), "%s: the objective always has its marker" % tag)
	var shown := 0
	var counts: Array = h.edge_guide_counts(guides, spots)
	for i in range(1, counts.size()):
		shown += counts[i]
	check(shown == 6 and counts[0] == 0, "%s: all 6 ships are counted on enemy markers and none on the objective's (%s)" % [tag, str(counts)])
	# colour and glyph
	# by hue, as the red itself is the kit's to set: within 18 degrees of pure red, strong, and well off the gold's 40
	var red: Color = HUD.EDGE_FOE
	check((red.h < 0.05 or red.h > 0.95) and red.s > 0.5 and red.v > 0.85 and absf(red.h - HUD.EDGE_GOAL.h) > 0.06,
		"%s: enemy markers are hostile red, never purple, and clear of the objective's gold" % tag)
	for dir: Vector2 in [Vector2.LEFT, Vector2.DOWN, Vector2(1, 1).normalized()]:
		var goal: Dictionary = h.edge_glyph(Vector2(200, 200), dir, true, false)
		var tip_gap := INF
		for a: Vector2 in goal.chevron:
			for b: Vector2 in goal.icon:
				tip_gap = minf(tip_gap, a.distance_to(b))
			check(a.distance_to(Vector2(200, 200)) <= r_px - 2.0 * h.k, "%s: the chevron stays inside the ring" % tag)
		check(goal.icon.size() == 4 and tip_gap >= 2.0 * h.k, "%s: the objective's diamond and its chevron have air between them (%.1f px)" % [tag, tip_gap])


# The terrain key, closed and open, and a tip card keep off the Log line and every group of the deck.
func _check_corner_cards(h, tag: String) -> void:
	h.show_tipcard("move", "Moving and facing", "Click a blue hex to plan your move, Q or E to turn, and Enter or Space to confirm. Moving 3 or more hexes makes you harder to hit.")
	for open in [false, true]:
		h.legend_open = open
		h._draw_legend()
		h._layout()
		await _frames(2)
		h._layout()
		var key: Rect2 = h.legend.get_global_rect()
		var tip: Rect2 = h.tipcard.get_global_rect()
		var deck: Array = [h.ledger.log_r, h.ledger.rail_r, h.ledger.weapons_r, h.ledger.orders_r, h.ledger.end_r].filter(func(r: Rect2) -> bool: return r.has_area())
		check(not deck.any(func(r: Rect2) -> bool: return r.intersects(key.grow(-1.0))), "%s: the %s terrain key keeps off the deck" % [tag, "open" if open else "closed"])
		check(not deck.any(func(r: Rect2) -> bool: return r.intersects(tip.grow(-1.0))) and not tip.grow(-1.0).intersects(key), "%s: a tip card keeps off the deck and the %s key" % [tag, "open" if open else "closed"])
		check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(key) and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(tip), "%s: both are whole on screen" % tag)
	h.legend_open = false
	h._draw_legend()
	h.hide_tipcard()


func _check_float_sizes(h, tag: String) -> void:
	var made: Array = []
	for t in ["−3 hull", "−12 hull", "−31 hull"]:
		made.append(h.make_float(t, Color("#ffad3b")))
	var px: Array = made.map(func(l: Label) -> int: return l.get_theme_font_size("font_size"))
	check(px[0] >= 17 and px[0] < px[1] and px[1] < px[2] and px[2] == h.s(HUD.FLOAT_SIZE[2]), "%s: three callout sizes (%s px)" % [tag, str(px)])
	var word: Label = h.make_float("Engines destroyed", Color("#a06bff"))
	check(made.all(func(l: Label) -> bool: return l.get_theme_font("font") == h.font_num) and word.get_theme_font("font") == h.font_semi and h.font_num != h.font_semi
		and word.get_theme_font_size("font_size") >= 17, "%s: a callout with a figure is in the number face, a plain word in the text face" % tag)
	made.append(word)
	h.style_float(made[0], "−31 hull", Color("#ffad3b"), true)
	check(made[0].get_theme_font_size("font_size") == px[2] and made[0].get_theme_color("font_color") == HUD.FLOAT_TAKEN and made[2].get_theme_color("font_color") == HUD.FLOAT_DEALT,
		"%s: a running total grows with its volley, and taken is not dealt" % tag)
	for l: Label in made:
		l.queue_free()
	await _frames(1)


# ---------------------------------------------------------------- the live battle

func _check_live() -> void:
	root.size = SIZES[0]
	UiScale.set_player(1.0)
	var b = BattleScene.instantiate()
	b.external = true
	b.tips_off = true
	b.args.merge({"seed": 1404, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	var api = b.API.new()
	var err: String = api.load_rules()
	if err != "":
		check(false, "live: the rules load (%s)" % err)
		return
	api.interactive_deployment = false
	var cfg := {"seed": 1404, "sector": 2, "admiral": "vex", "fleet": ["cathedral", "penitent", "harrow"], "fac": "chorus", "obj": "hold",
		"shape": "open", "map": "storm", "dep": "line", "kind": "battle", "undo": true}
	api.new_battle_scenario(cfg, 1404)
	b.battle_cfg = cfg
	b.begin_with(api)
	while b.warming or b.busy or not b.batches.is_empty():
		await process_frame
	b._end_opening()
	b.cine = "off"
	b.follow = false
	await _frames(3)
	b._api_join()   # a threat map may still be reading the rules on its worker; everything up to the next frame reads them here
	var misread := int(b.r_audit["violations"])

	# a real ship on its last hull point: the rules' makeUnit rounds all three of its standing sections to 0
	for u in api.R.B["units"]:
		if u["side"] != "player" or not u.get("ship") is Dictionary:
			continue
		var ship: Dictionary = u["ship"].duplicate(true)
		ship["hp"] = 1
		var last: Dictionary = api.R.makeUnit("player", ship["tpl"], {"ship": ship, "preview": true})
		var got := Sections.read(last).map(func(part: Dictionary) -> int: return int(part.hp))
		check(int(last["hp"]) == 1 and got == [0, 1, 0], "live: %s at 1/%d shows its last hull point (%s)" % [ship["name"], int(last["maxHp"]), str(got)])

	# the terrain key
	b._legend()
	var rows: Array = b.hud._legend.rows
	var storm: Array = rows.filter(func(r) -> bool: return str(r[0]) == "Ion storm")
	check(storm.size() == 1 and Color(storm[0][1]).b > 0.7 and Color(storm[0][1]).b > Color(storm[0][1]).r * 2.0, "live: the storm's swatch is the blue of its lightning (%s)" % str(storm))
	var kept: Dictionary = b.V["terrain"]
	b.V["terrain"] = {"0,0": "debris", "1,0": "rock"}
	b._legend()
	var tones := {}
	for r in b.hud._legend.rows:
		tones[str(r[0])] = Color(r[1])
	b.V["terrain"] = kept
	b._legend()
	var km: Variant = b.V["map"]; var ku: Array = b.V["units"]; var kfac: String = str(api.R.RUN.get("fac", "sunward"))
	b.V["terrain"] = {"0,0": "storm", "1,0": "debris", "2,0": "rock", "3,0": "hulk", "4,0": "station"}; b.V["map"] = {"holes": [{"kind": "hulk", "cells": [[6, 6]]}]}; b._legend()
	var by_n: Dictionary = {}
	for r: Variant in b.hud._legend.rows: by_n[str((r as Array)[0])] = r
	for pair: Array in [["Ion storm", "storm", false], ["Debris", "debris", false], ["Station", "station", true], ["Derelict capital", "hulk", true]]:
		var exp_s: bool = bool(pair[2]); var rr: Array = by_n.get(pair[0], [])
		var rm: Dictionary = rr[3] as Dictionary if rr.size() == 4 and rr[3] is Dictionary else {}
		check(rr.size() == 4 and rm.get("kinds", []) == [pair[1]] and bool(rm.get("solid", not exp_s)) == exp_s, "live: key meta for %s (%s)" % [pair[0], str(rr)])
	var loose_r: Array = by_n.get("Asteroids, Wreck", [])
	var loose_m: Dictionary = loose_r[3] as Dictionary if loose_r.size() == 4 and loose_r[3] is Dictionary else {}
	check(loose_r.size() == 4 and loose_m.get("kinds", []) == ["rock", "hulk"] and not bool(loose_m.get("solid", true)) and str(loose_m.get("cross_mode", "")) == "all_ordinary", "live: loose rock/hulk stays separate from solid Derelict capital (%s)" % str(loose_r))
	b.V["terrain"] = {"0,0": "debris"}; b.V["map"] = {"holes": []}; b._legend()
	b.V["terrain"] = {"0,0": "debris", "1,0": "hulk"}; b._sync(b.V)
	check(b._legend_dirty, "live: _sync marks terrain key dirty on new hulk without reading rules")
	b._refresh_ui()
	check(not b._legend_dirty and b.hud._legend.rows.any(func(r: Array) -> bool: return str(r[0]) == "Wreck"), "live: _refresh_ui flushes dirty key safely after worker release")
	b.V["terrain"] = {"0,0": "rock"}; b.hud.legend_open = true
	for c: Array in [["all_fold", "sunward", [{"side": "player", "fac": "eclipse", "dead": false, "fled": false, "squadron": false}]],
			["all_ordinary", "eclipse", [{"side": "player", "fac": "sunward", "dead": false, "fled": false, "squadron": false}, {"side": "player", "fac": "eclipse", "dead": true, "fled": false, "squadron": false}]],
			["mixed", "sunward", [{"side": "player", "fac": "sunward", "dead": false, "fled": false, "squadron": false}, {"side": "player", "fac": "eclipse", "dead": false, "fled": false, "squadron": false}]],
			["none", "sunward", [{"side": "player", "fac": "sunward", "dead": false, "fled": false, "squadron": true}, {"side": "player", "fac": "eclipse", "dead": false, "fled": true, "squadron": false}]]]:
		api.R.RUN["fac"] = c[1]; b.V["units"] = c[2]; b._legend()
		var txts: PackedStringArray = PackedStringArray(b.hud.legend.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text))
		var mv: bool = b.hud.legend.find_children("*", "TextureRect", true, false).any(func(t: Node) -> bool: return str(t.get_meta("icon_id", "")) == "move")
		var pills: int = b.hud.legend.find_children("*", "PanelContainer", true, false).filter(func(p: Node) -> bool: return bool(p.get_meta("t3_e3_pill", false))).size()
		check(b._player_cross_mode() == str(c[0]) and not " ".join(txts).to_lower().contains("free to cross") and pills == (1 if c[0] == "all_ordinary" else 0) and ("+1" in txts) == (c[0] == "all_ordinary") and ("to cross" in txts) == (c[0] == "all_ordinary") and mv == (c[0] == "mixed") and ("End move" in txts) and ("Line of fire" in txts), "live: cross_mode %s (%s, mv=%s, pills=%d)" % [c[0], str(txts), str(mv), pills])
	b.hud.legend_open = false; api.R.RUN["fac"] = kfac; b.V["units"] = ku; b.V["map"] = km; b.V["terrain"] = kept; b._legend()
	check(int(b.r_audit["violations"]) == misread, "live: this check never reads the rules while a worker owns them (%s)" % b.r_audit["first"])
	var debris: Color = tones.get("Debris", Color.BLACK)
	var rock: Color = tones.get("Asteroids", Color.BLACK)
	check(debris.is_equal_approx(Color(Color(Board.EDGE_C["debris"], 1.0).to_html(false))) and rock.is_equal_approx(Color(Color(Board.SOLID_EDGE_C, 1.0).to_html(false))),
		"live: debris and asteroids take the colours the board outlines them in")
	check(Vector3(debris.r - rock.r, debris.g - rock.g, debris.b - rock.b).length() > 0.25, "live: debris and asteroids are clearly different tones")
	var strength: Dictionary = b._battle_info().get("strength", {})
	check(int(strength.get("start", 0)) > 0 and int(strength.now) == int(b.V["enemy_cp"]) and int(strength.breaks) == floori(int(strength.start) * 0.35), "live: the strength bar reads the rules' CP and its 35%% break (%s)" % str(strength))

	# an enemy abeam, so some guns bear and some do not
	var me: Dictionary = b.V["units"].filter(func(u) -> bool: return str(u["id"]) == b.sel)[0] if b.sel != "" else {}
	check(not me.is_empty(), "live: a ship of yours is up")
	if me.is_empty():
		return
	var ru: Dictionary = api.unit(b.sel)
	var foe: Dictionary = api.R.caps("enemy")[0]
	var ahead: Array = api.R.DIRS[int(ru["facing"])]
	api.R.B["terrain"].clear()
	foe["q"] = int(ru["q"]) + 3 * int(ahead[0])
	foe["r"] = int(ru["r"]) + 3 * int(ahead[1])
	b.V = api.view()
	b._index_view()
	b._sync(b.V)
	b._refresh_ui()
	b._pinned_uid = ""
	b._overlay()
	check(not b.fan_shown.is_empty() and b.fan_shown.all(func(f) -> bool: return not bool(f.dim)), "live: with no target every ready gun's arc is at full strength")
	b._pinned_uid = str(foe["id"])
	b._overlay()
	var wrong := []
	var dims := 0
	for f in b.fan_shown:
		var w: Dictionary = ru["weapons"][int(f.i)]
		var bears: bool = api.R.inArc(ru, foe, w["arc"]) or api.R.chaserArc(ru, w, foe)
		dims += int(bool(f.dim))
		if bool(f.dim) == bears:
			wrong.append(int(f.i))
	check(wrong.is_empty() and dims > 0 and dims < b.fan_shown.size(), "live: exactly the guns that cannot bear on the pinned enemy fade (%d of %d; wrong %s)" % [dims, b.fan_shown.size(), str(wrong)])
	b._pinned_uid = ""
	b._overlay()
	check(b.fan_shown.all(func(f) -> bool: return not bool(f.dim)), "live: they come back when the pin goes")

	var position := JSON.stringify(api.view())
	var dice := int(api.R.rng.rng_s)
	for size in SIZES:
		for scale in SCALES:
			await _check_live_view(b, "live %dx%d at %.2f" % [size.x, size.y, scale], size, scale, str(foe["id"]))
	await _check_relay_name(b)
	await _check_pointer_on_panels(b)
	check(JSON.stringify(api.view()) == position and int(api.R.rng.rng_s) == dice, "live: pinning, framing and panning changed neither the position nor the dice (RULEBOOK 9.9)")

	# a won campaign battle: a compact card, then the campaign's one prize screen
	root.size = SIZES[0]
	UiScale.set_player(1.0)
	b.hud._rebuild()
	b.hud.end_brief = true
	b.hud.show_end("Victory", CAUSE + "\n" + STATS + "\n\n" + LAST_WORD, true, true, "Continue to battle rewards")
	await _frames(3)
	var strip: Rect2 = b.hud.endcard.get_global_rect()
	check(strip.size.y < root.size.y * 0.35 and not strip.has_point(Vector2(root.size) * 0.5), "live: a won campaign battle ends on a compact card clear of the middle (%s)" % str(strip))
	b.hud.end_brief = false
	b.hud.show_end("Defeat", "The fleet is lost.", false, true, "Continue")
	await _frames(3)
	check(b.hud.endcard.get_global_rect().has_point(Vector2(root.size) * 0.5) and not b.hud.endcard.has_meta("brief"), "live: every other result keeps its full card, in the middle")
	b.queue_free()
	await _frames(3)


# Issue 4407: the RELAY name goes with the Zone Outlines switch and with Cinematic view, and is back as soon as they are,
# with the camera and the panels standing still (Neon on PR 4412).
func _check_relay_name(b) -> void:
	root.size = SIZES[0]
	UiScale.set_player(1.0)
	b.hud._rebuild()
	b.cam.t = b._fixed_objective
	b.cam.snap()
	var still := [-1, -1]
	var by := Time.get_ticks_msec() + 5000
	while still != [b._plate_cam_gen, b._guide_rev] and Time.get_ticks_msec() < by:
		still = [b._plate_cam_gen, b._guide_rev]
		await _frames(4)
	var label: Label3D = b.board.relay_label
	check(label.visible and still == [b._plate_cam_gen, b._guide_rev], "relay: its name shows, with the camera and the panels at rest (%s, camera %s then %s)" % [label.visible, still, [b._plate_cam_gen, b._guide_rev]])
	b._set_overlay(false, "ov_zones")
	await _frames(4)
	check(not label.visible, "relay: Zone Outlines off hides its name")
	b._set_overlay(true, "ov_zones")
	await _frames(4)
	check(label.visible and still == [b._plate_cam_gen, b._guide_rev], "relay: Zone Outlines on again brings it back, and nothing had to move")
	# both presses in one visit to Settings: the battle's framing waits behind the menu
	b.hud.show_menu("Settings", [["Back", "menu_close"]])
	b._set_overlay(false, "ov_zones")
	await _frames(4)
	b._set_overlay(true, "ov_zones")
	await _frames(4)
	b.hud.hide_menu()
	await _frames(4)
	check(label.visible, "relay: off and on in one visit to Settings brings it back")
	b._on_key(KEY_U)
	b._on_key(KEY_U)
	await _frames(4)
	check(label.visible, "relay: Cinematic view on and off in one frame leaves it up")
	b._on_key(KEY_U)
	await _frames(4)
	check(not label.visible, "relay: Cinematic view hides it")
	b._on_key(KEY_U)
	await _frames(4)
	check(label.visible, "relay: and gives it back")


# Issue 4407: U and back with the pointer at rest on a panel. The panel keeps the mouse from the board, so the last blue hex
# it crossed stays out and Q or E leaves that hex alone; at rest on the hex itself, it is lit again (Astra on PR 4412).
func _check_pointer_on_panels(b) -> void:
	b.hud.toggle_log()
	await _idle(b)
	var on_hex := Vector2.ZERO
	var hex := Vector2i(99999, 99999)
	for k: String in b.reach_alt:
		var st: Dictionary = b.reach_alt[k][0]
		var at: Vector2 = b.cam.unproject_position(b.board.hex_world(st["q"], st["r"]))
		if (b.reach_alt[k] as Array).size() > 1 and b._unit_at(st["q"], st["r"]).is_empty() and root.get_visible_rect().has_point(at) and not b.hud.over_ui(at) \
				and b._ray_hex(at) == Vector2i(int(st["q"]), int(st["r"])):
			on_hex = at
			hex = Vector2i(int(st["q"]), int(st["r"]))
			break
	check(hex.x != 99999, "pointer: a blue hex with several facings is in view")
	var ledger: Control = b.hud.ledger
	var spots := {"the fleet strip": ledger.get_global_transform_with_canvas() * ledger.rail_r.get_center(), "the full log": b.hud.log_panel.get_global_rect().get_center(),
		"the Terrain key": b.hud.legend.get_global_rect().get_center()}
	for panel: String in spots:
		_move_pointer(on_hex)
		check(b.hover == hex and b.board.hover_key == b.board.key(hex.x, hex.y), "pointer: the hex under it is lit")
		_move_pointer(spots[panel])
		check(b.hud.over_ui(spots[panel]) and b._ptr_pos == spots[panel], "pointer: the battle knows it is on %s" % panel)
		b._on_key(KEY_U)
		b._on_key(KEY_U)
		check(b.hover.x == 99999 and b.board.hover_key == "" and not b.arrow.visible, "pointer: at rest on %s, U and back lights no hex behind it (%s)" % [panel, b.hover])
		await _idle(b)
		var picks: Dictionary = b.hover_pick.duplicate()
		b._on_key(KEY_E)
		check(b.hover_pick == picks and b.hover.x == 99999, "pointer: at rest on %s, E leaves that hex's preview alone (%s)" % [panel, b.hover_pick])
		b._cancel_step("button")
		await _idle(b)
	_move_pointer(on_hex)
	b._on_key(KEY_U)
	check(b.hover.x == 99999, "pointer: Cinematic view puts the hex out")
	b._on_key(KEY_U)
	check(b.hover == hex, "pointer: at rest on the hex, U and back lights it again")
	_move_pointer(spots["the fleet strip"])
	b.hud.toggle_log()


# Through the window's own input, as a real mouse: a panel under it keeps the motion from the board.
func _move_pointer(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	root.push_input(e, true)


func _idle(b) -> void:
	var by := Time.get_ticks_msec() + 5000
	await _frames(2)
	while not b._can_act() and Time.get_ticks_msec() < by:
		await process_frame


func _check_live_view(b, tag: String, size: Vector2i, scale: float, foe: String) -> void:
	root.size = size
	UiScale.set_player(scale)
	b.hud._rebuild()
	await _frames(3)
	# aim at the enemy: the plan's framing keeps ship, target and the whole relay hex in the clear when they fit
	b.target = foe
	b._pinned_uid = foe
	b._hud_pin_target(b._ship_card_info(foe), Vector2(size) * 0.5, Rect2(Vector2(size) * 0.5, Vector2(80, 60)))
	await _frames(2)
	b._frame_planning()
	b.cam.snap()
	b._step_battle_framing()
	var frame: Dictionary = b.hud.battle_frame(true)
	var regions: Array[Rect2] = CamRig.clear_regions(frame.area, frame.covers)
	var goal: Vector3 = b._fixed_objective
	check(b.cam.sees_clear(b._pos(b.sel), regions), "%s: your ship is in the clear" % tag)
	var goal_clear: bool = b.cam.sees_clear(goal, regions)
	var marked: bool = b.hud._edge_guides.any(func(g) -> bool: return bool(g.get("objective", false)))
	check(goal_clear or marked, "%s: the relay hex is in the clear, or its gold marker points to it" % tag)
	check(goal_clear, "%s: the relay hex is in the clear while a target is planned" % tag)

	# pan the relay under each panel in turn: its name never runs under one, and its marker takes over
	var panels: Array = [b.hud.ledger.rail_r, b.hud.ledger.weapons_r, b.hud.ledger.orders_r, b.hud.ledger.end_r, b.hud.target_card.pinned_rect()]
	for r: Rect2 in panels:
		if not r.has_area():
			continue
		for _i in 8:
			var at: Vector2 = b.cam.unproject_position(goal)
			var there: Vector3 = b.cam.project_position(r.get_center(), 100.0)
			var ray: Vector3 = (there - b.cam.global_position).normalized()
			var hit: Vector3 = b.cam.global_position + ray * ((goal.y - b.cam.global_position.y) / ray.y)
			b.cam.t += goal - hit
			b.cam.snap()
			if at.distance_to(r.get_center()) < 2.0:
				break
		b._step_battle_framing()
		var box: Rect2 = b.board.relay_label_rect(b.cam)
		var covers: Array = b.hud.battle_frame(false, false).covers
		check(not b.board.relay_label.visible or not covers.any(func(c: Rect2) -> bool: return c.intersects(box)), "%s: the RELAY name never runs under the panel at %s" % [tag, str(r.position)])
		if r.has_point(b.cam.unproject_position(goal)):
			check(b.hud._edge_guides.any(func(g) -> bool: return bool(g.get("objective", false))), "%s: with the relay under a panel its gold marker shows" % tag)
		# the count: every enemy that is not in the clear is on an enemy marker, and none on the objective's
		var hidden := 0
		for u in b.V["units"]:
			var id := str(u["id"])
			if u["side"] == "enemy" and not u["dead"] and not u["squadron"] and b.views.has(id) and b.views[id].visible and not b.cam.sees_clear(b._pos(id), b._visible_regions):
				hidden += 1
		var counted := 0
		for g in b.hud._edge_guides:
			if bool(g.get("objective", false)):
				check(int(g.count) == 0, "%s: the objective's marker never counts ships" % tag)
			else:
				counted += int(g.count)
		check(counted == hidden, "%s: off-screen enemies are counted true (%d of %d)" % [tag, counted, hidden])
	b.target = ""
	b._hud_unpin_target()
	b._pinned_uid = ""


func _menu_tip(L) -> String:
	return str(L.hits.filter(func(x) -> bool: return x.act == "menu")[0].tip)
