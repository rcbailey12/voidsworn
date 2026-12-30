extends SceneTree
# KEEL's readability checks at 1080, 1440, and in a narrow window.
#   - nothing the player reads is smaller than 17 px at 1080; Big Shoulders for names and headings, never under 28 px (the right
#     rail's round is 26, as Ryan locked it, UI-MOCKUPS-PACK2-V2-LOCK);
#   - three text strengths (TEXT, TEXT2, TEXT3), TEXT3 for joining words and paused orders; ember the accent, HUNTER the Hunter only,
#     Glacier for shield readouts only (R210), nothing lime;
#   - every word at 4.5 to 1 or better over the brightest and the darkest board: the brightest board is taken as pure
#     white and the darkest as black, under the sheet's own veils at their weakest point beneath each word (ledger.gd
#     dark_at), so a pass here holds over any backdrop;
#   - nothing overlaps anything, and nothing leaves the screen, in each moment and in the long cases (the longest names,
#     a six-gun ship with every order, a 20-ship fleet).
# The words measured are the ones the real HUD lays out: the data goes in through hud.gd's own setters, as battle.gd
# hands it over, and ledger.gd layout() places exactly what _draw() paints. Every function the sheet must still reach has
# its hit area checked (fire, guns, orders, Command, End ship, fleet lines, menu, log, the prompt's choices).
# Run: godot --headless --path godot --script res://ui/battle/test/ledger_readability_test.gd

const HUD := preload("res://ui/battle/hud.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const ShipPlate := preload("res://ui/battle/ship_plate.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Rig := preload("res://render/camera_rig.gd")
const Main := preload("res://main/main.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const DeckParts := preload("res://ui/battle/deck_parts.gd")

var fails := 0
var report: Array = []


func check(ok: bool, what: String) -> void:
	if ok:
		print("PASS: " + what)
	else:
		fails += 1
		print("FAIL: " + what)


static func lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func contrast(a: Color, b: Color) -> float:
	var la := lum(a)
	var lb := lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _init() -> void:
	_run.call_deferred()


# ---------------------------------------------------------------- the moments (the step 1 moment: seed 7, the Hunter demo)

func weapons(odds := true) -> Array:
	return Deck.with_specs([
		{"i": 0, "name": "Sear battery", "arc": "P", "kind": "battery", "range": 5, "distance": 6, "hit": -1, "why": "out of range", "ready": true, "cost": "free", "desc": "Port flank, 3x6 damage, range 5"},
		{"i": 1, "name": "Sear battery", "arc": "S", "kind": "battery", "range": 5, "distance": 6, "hit": -1, "why": "out of range", "ready": true, "cost": "free", "desc": "Starboard flank, 3x6 damage, range 5"},
		{"i": 2, "name": "Oath lance", "arc": "F", "kind": "lance", "range": 7, "distance": 6, "hit": 92 if odds else -1, "ready": true, "dmg": 16, "cost": "CD 2", "desc": "Forward, 1x18 damage, range 7, reload 2"}])


func orders(all := false) -> Array:
	var o: Array = [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "Hull damage -40% until its next turn."},
		{"text": "Concentrated fire", "act": "ability", "ability": "focus", "on": true, "tip": "+15 aim this round."},
		{"text": "Ram (X)", "act": "ram", "on": all, "tip": "Charge the first enemy dead ahead."}]
	if all:
		for stn in ["strike", "screen", "hunt"]:
			o.append({"text": "Wings: %s" % stn, "act": "stance", "arg": stn, "active": stn == "strike", "spares": 0, "on": stn != "strike", "tip": "Wings."})
		o.append({"text": "Role: Strike", "act": "role", "on": true, "tip": "This ship's role."})
	o.append({"text": "Turn left (Q)", "act": "rotl", "on": true})
	o.append({"text": "Turn right (E)", "act": "rotr", "on": true})
	return o


func ship(name := "Unyielding Oath", cls := "Vigil-class cruiser", ws: Array = [], ords: Array = [], flags := "[color=#ff8a72]The enemy fleet is focusing its fire on this ship.[/color]") -> Dictionary:
	return {"name": name, "cls": cls, "side": "player", "flag": true, "hp": 135, "maxHp": 135, "sh": [12, 15, 20, 11], "shMax": 80, "shp": 73, "code": "V15_37",
		"stats": "Hull 135/135   Armor 20%   Evasion 10\nMovement 0 of 4   Turns 1", "captain": "Captain Ilsa Marr", "move": [0, 4], "arm": 20, "turns": 1,
		"captain_data": {"full_name": "Ilsa Marr", "callsign": "Cinder", "trait_line": "Concentrated fire improves weapon damage this turn."},
		"tag": "UP", "danger": 2, "flags": flags, "weapons": ws if not ws.is_empty() else weapons(), "orders": ords if not ords.is_empty() else orders()}


func rows(n := 3, long := false) -> Array:
	var names := ["Unyielding Oath", "Unpaid Debt", "Iron Dusk"]
	var out: Array = []
	for i in n:
		var nm: String = names[i] if i < names.size() and not long else ("Sunward Martyr of the Ninth Pyre" if long and i == 0 else "Ember Picket %d" % (i + 1))
		var st := "Up" if i == 0 else ("Ready" if i < n / 2 else "Done")
		out.append({"id": "p%d" % i, "name": nm, "cls": "Picket", "code": ["V15_37", "V14_23", "V17_37"][i % 3], "hp": 135 - i * 3 if i != 1 else 85, "maxHp": 135, "shMax": 55, "shp": 43,
			"status": st, "sel": i == 0, "done": st == "Done", "flag": i == 0, "new": false, "danger": 1 if i == 1 else 0})
	return out


func target(name := "Fleet Marshal Petra Valk") -> Dictionary:
	return {"name": name, "flag": true, "hunter": true, "hp": 120, "maxHp": 120, "sh": [20, 20, 20, 20], "shMax": 80, "shp": 46,
		"exp_hull": 9, "exp_shields": 7, "bearing": 1, "gun": "Oath lance", "kind": "lance", "hit": 92, "gun_index": 2,
		"line": "The bearing gun: about 16 damage: 7 to shields, 9 to hull."}


func card_fire() -> Dictionary:
	return {"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "flag": true, "tag": "UP", "more": "2 more ready",
		"steps": [{"n": 1, "label": "Move", "detail": "0 of 4 left", "st": "done"}, {"n": 2, "label": "Fire", "detail": "3 of 3 guns ready", "st": "now"}, {"n": 3, "label": "End ship", "detail": "Space", "st": "todo"}],
		"hint": "[color=#ff8a6a]Target: Fleet Marshal Petra Valk.[/color] 1 gun bears from here. [b]Click it again or press Enter to fire.[/b] Esc cancels.", "say": "",
		"buttons": [{"text": "Fire the Oath lance (Enter)", "act": "confirm", "on": true, "primary": true}, {"text": "Cancel (Esc)", "act": "cancel", "on": true},
			{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}, {"text": "End ship (Space)", "act": "end", "on": true, "big": true}], "aim": true}


func hunter() -> Dictionary:
	return {"name": "Fleet Marshal Petra Valk", "ship": "Dominion", "flee": "flees below 25% hull", "adapted": [["Layered screens", "Shields +10%.", "you leaned on lances"]], "weak": [], "state": ""}


func feed(h, m: Dictionary) -> void:
	h.set_info({"foe_name": "Meridian Directorate", "foe_ships": 2, "heat": 3, "heat_tip": "Heat 3 of 9."})
	h.set_command("Fire for effect", bool(m.get("cmd", true)))
	h.set_top(1, m.get("turn", "Your turn (3 ready)"), "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_hunter(hunter())
	h.set_roster(m.get("rows", rows()))
	h.set_panel(m.get("ship", ship()))
	h.set_target(m.get("target", target()))
	h.set_card(m.get("card", card_fire()))
	h.set_phase(m.get("phase_kind", "player"), m.get("phase_text", ""), m.get("phase_p", -1.0), m.get("actor", {}))
	if m.has("ask"):
		h.show_ask(m["ask"])
	else:
		h.hide_ask()


# ---------------------------------------------------------------- the measure

func measure(h, label: String, need_strengths := false) -> Dictionary:
	var L = h.ledger
	L.layout()
	var vs: Vector2 = L.size
	var items: Array = L.items
	var smallest := 999.0
	var bs_min := 999.0
	var worst := 99.0
	var worst_t := ""
	var under := 0
	var overl := 0
	var out := 0
	var used := {}
	var allowed := {GS.TEXT.to_html(false): "TEXT", GS.TEXT2.to_html(false): "TEXT2", GS.TEXT3.to_html(false): "TEXT3", GS.MAP_EMBER.to_html(false): "EMBER",
		GS.ON_EMBER.to_html(false): "ON_EMBER", GS.HUNTER.to_html(false): "HUNTER", GS.GLACIER.to_html(false): "GLACIER", GS.HULL_LOW.to_html(false): "DMG"}
	var screen := Rect2(Vector2.ZERO, vs)
	# Issue 4830: the odds of a gun in the volley are ember on its lit row, and the damage it can do now is dark ink on gold.
	var ember_odds: Color = DeckParts.LOOKS[&"act"][0]
	var lit_row := Deck.lightest("t3_cmd_active")
	var coin: Array = DeckParts.COINS[&"on"]
	for i in items.size():
		var it: Dictionary = items[i]
		var col: Color = it["col"]
		var hx := col.to_html(false)
		var nm: String = allowed.get(hx, "")
		var face := Color.TRANSPARENT   # the lightest or darkest the deck draws under this word, where it has a face of its own
		if it.role == "gun_state" and col == ember_odds:
			nm = "EMBER"
			face = lit_row
		elif it.role == "gun_shots" and col == coin[3]:
			nm = "ON_GOLD"
			face = coin[1]
		elif it.role == "fleet_flame":
			nm = "WARN"
		if nm == "":
			check(false, "%s: '%s' is in the sheet's palette (got #%s)" % [label, it["t"], hx])
		used[nm] = true
		smallest = minf(smallest, float(it["size"]))
		if str(it["face"]) == "BigShoulders":
			if it.role == "deck_round":
				check(is_equal_approx(it.size, 26.0), "%s: the right rail's round is 26 px" % label)
			else:
				bs_min = minf(bs_min, float(it["size"]))
			if str(it["role"]) not in ["name", "deck_round", "enemy_actor_heading"]:
				check(false, "%s: Big Shoulders only for names, the round and the enemy card title ('%s')" % [label, it["t"]])
		if nm == "TEXT3" and str(it["role"]) != "join":
			check(false, "%s: TEXT3 only for joining words and paused orders ('%s', role %s)" % [label, it["t"], it["role"]])
		if nm == "GLACIER" and str(it["role"]) != "shield":
			check(false, "%s: Glacier only for shield readouts ('%s')" % [label, it["t"]])
		if nm == "HUNTER" and not ("Hunter" == str(it["t"]) or str(h.ledger.target.get("name", "")).to_upper().begins_with(str(it["t"]).trim_suffix("..."))):
			check(false, "%s: HUNTER only for the Hunter ('%s')" % [label, it["t"]])
		var r: Rect2 = L.item_rect(it)
		if not screen.encloses(r):
			out += 1
			print("  off screen: '%s' %s" % [it["t"], str(r)])
		for j in range(i + 1, items.size()):
			if r.grow(-1.0).intersects(L.item_rect(items[j]).grow(-1.0)):
				overl += 1
				print("  overlap: '%s' and '%s'" % [it["t"], items[j]["t"]])
		# the weakest darkening under the word: its four corners and its middle
		var d := 1.0
		for p in [r.position, r.position + Vector2(r.size.x, 0), r.end, r.position + Vector2(0, r.size.y), r.get_center()]:
			d = minf(d, L.dark_at(p))
		var bright := Brand.KEEL_TEXT_EDGE if bool(it.edge) else Color(1, 1, 1).lerp(Color(0, 0, 0), d)
		var c := minf(contrast(col, bright), contrast(col, Color(0, 0, 0)))
		if face.a > 0.0:
			c = contrast(col, face)
		if c < worst:
			worst = c
			worst_t = "%s (%s)" % [it["t"], nm]
		if c < 4.5:
			under += 1
			print("  under 4.5: '%s' %.2f (darkening %.2f)" % [it["t"], c, d])
	var res := {"label": label, "words": items.size(), "smallest": smallest, "bs_min": bs_min, "worst": worst, "worst_t": worst_t, "under": under,
		"overlaps": overl, "off": out, "strengths": ["TEXT", "TEXT2", "TEXT3"].filter(func(n): return used.has(n)), "fleet": L.fleet_fit}
	var k: float = L.k
	check(smallest >= 17.0, "%s: smallest text %.0f px at 1080 (17 or more)" % [label, smallest])
	check(bs_min >= 28.0 or bs_min == 999.0, "%s: Big Shoulders from %.0f px (28 or more)" % [label, bs_min])
	check(under == 0, "%s: every word at 4.5 to 1 or better over white and black boards (lowest %.2f, %s)" % [label, worst, worst_t])
	check(overl == 0, "%s: no words overlap (%d)" % [label, overl])
	check(out == 0, "%s: no word leaves the screen (%d)" % [label, out])
	var art: Array = L.marks.filter(func(m): return m.k in ["ship", "glyph", "portrait"])
	var art_errors := []
	for a in art:
		var ar: Rect2 = a.r
		if not screen.encloses(ar) or (a.k == "glyph" and ar.size.x < L.px(20)):
			art_errors.append(a.id)
		for it in items:
			if ar.grow(-1).intersects(L.item_rect(it).grow(-1)):
				art_errors.append("%s overlaps %s" % [a.id, it.t])
	check(art_errors.is_empty(), "%s: silhouettes, glyphs and portraits fit; glyphs are at least 20 design px (%s)" % [label, ", ".join(art_errors)])
	if need_strengths:
		check(used.has("TEXT") and used.has("TEXT2"), "%s: two text strengths at rest, the third only for what is off" % label)
	report.append(res)
	print("  %s: %d words, smallest %.0f, Big Shoulders from %.0f, lowest contrast %.2f (%s), fleet %s, k %.3f" % [label, items.size(), smallest, bs_min, worst, worst_t, str(L.fleet_fit), k])
	return res


func acts(h) -> Dictionary:
	var a := {}
	for x in h.ledger.hits:
		a[str(x["act"])] = int(a.get(str(x["act"]), 0)) + 1
	return a


# no lime anywhere the player can see: walk the HUD's visible controls
func no_lime(h, label: String) -> void:
	var lime := [GS.GILT, GS.GILT2, GS.GILT_HOVER, Color(0.78, 0.96, 0.23), GS.SHIELD]
	var bad := PackedStringArray()
	var stack: Array = [h.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CanvasItem and not (n as CanvasItem).visible:
			continue
		for c in n.get_children():
			stack.append(c)
		if n is Control:
			var ctl := n as Control
			for cn in ["font_color", "font_hover_color", "font_focus_color", "font_outline_color", "default_color"]:
				if ctl.has_theme_color_override(cn):
					var cc := ctl.get_theme_color(cn)
					for l in lime:
						if cc.is_equal_approx(l):
							bad.append("%s %s" % [ctl.name, cn])
			for sn in ["normal", "hover", "panel", "focus"]:
				if ctl.has_theme_stylebox_override(sn):
					var sb := ctl.get_theme_stylebox(sn)
					if sb is StyleBoxFlat:
						for l in lime:
							if (sb as StyleBoxFlat).bg_color.is_equal_approx(l) or (sb as StyleBoxFlat).border_color.is_equal_approx(l):
								bad.append("%s %s" % [ctl.name, sn])
	for x in h.ledger.items:
		for l in lime:
			if (x["col"] as Color).is_equal_approx(l):
				bad.append("sheet word " + str(x["t"]))
	check(bad.is_empty(), "%s: nothing lime (or the old shield cyan) on the screen %s" % [label, ", ".join(bad)])


# Issue 678: plate text must hold 4.5 to 1 over any hull, ring or glow behind it.
func plate_contrast(tag: String) -> void:
	var dark := Color.BLACK.blend(ShipPlate.PANEL)
	var bright := Color.WHITE.blend(ShipPlate.PANEL)
	for entry in [
		["active ship name (ember)", GS.MAP_EMBER],
		["ship name (TEXT)", GS.TEXT],
		["Hunter name (HUNTER)", GS.HUNTER],
		["intact section (TEXT2)", GS.TEXT2],
		["damaged section (LOW)", ShipPlate.LOW],
		["lost section (LOST)", ShipPlate.LOST],
		["shield count (GLACIER)", GS.GLACIER],
	]:
		var c := minf(contrast(entry[1], dark), contrast(entry[1], bright))
		check(c >= 4.5, "%s: plate %s over its panel is at least %.2f to 1 (4.5 or more)" % [tag, entry[0], c])


func _run() -> void:
	_ship_art()
	await _check_no_name_truncation_4128()
	await _battle_scales()
	for sz in [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(1152, 1024)]:
		root.size = sz
		root.content_scale_size = Vector2i.ZERO
		await process_frame
		var h = HUD.new()
		root.add_child(h)
		await process_frame
		await process_frame
		var tag := "%dx%d" % [sz.x, sz.y]
		check(absf(h.ledger.size.x - sz.x) < 1.0, "%s: the sheet covers the window (%s)" % [tag, str(h.ledger.size)])
		plate_contrast(tag)
		for i in 3:
			h.add_log(["Fleet Marshal Petra Valk: \"Every move you can make has been planned for.\"", "Fleet Marshal Petra Valk: \"All reserve squadrons, jump in now. Encircle them.\"", "Contact: Meridian Directorate, 2 ships on the scanners."][i], "e")
		# 1. your turn with a target
		feed(h, {})
		await process_frame
		measure(h, tag + " your turn, target", sz.y == 1080)
		if sz.y == 1080:
			check(is_equal_approx(h.ledger.sheet_r.size.y, 188.0), "1080p: the deck's band is 188 px tall with three guns (%s)" % h.ledger.sheet_r)
		var a := acts(h)
		var needs := ["confirm", "arm", "brace", "ability", "rotl", "rotr", "next", "command", "end", "pick", "menu", "log_collapse"]
		for need in needs:
			check(a.has(need), "%s: '%s' is reachable on the deck" % [tag, need])
		# The old deck stays in the code until Ryan has played the new one (D6), so both its forms keep every floor.
		h.ledger.range_deck = false
		for collapsed in [false, true]:
			var form := "H8-5 collapsed" if collapsed else "H8-1"
			h.set_deck_collapsed(collapsed)
			await process_frame
			measure(h, "%s old deck, your turn, target (%s)" % [tag, form])
			if sz.y == 1080:
				check(is_equal_approx(h.ledger.sheet_r.size.y, 148.0 if collapsed else 174.0), "1080p: the old deck's %s ship card keeps its height" % form)
			var old := acts(h)
			for need in needs + ["deck_collapse"]:
				check(old.has(need), "%s: '%s' is reachable on the old deck (%s)" % [tag, need, form])
		h.ledger.range_deck = true
		h.set_deck_collapsed(false)
		await process_frame
		_fixed_orders(h, tag)
		check(int(a.get("arm", 0)) == 3 and int(a.get("pick", 0)) == 3, "%s: every gun and every fleet line can be clicked" % tag)
		var words := PackedStringArray()
		for x in h.ledger.items:
			words.append(str(x["t"]))
		# issue 4302: both figures keep their spaced "a / b" form, so on a narrow window the name takes its plain form instead
		var big := Deck.big_hex(h.ledger)
		var mine := _tile(h.ledger, "p0")
		check(big.words == ["Fire"] and big.hit.act == "confirm" and "Oath lance" in str(big.hit.tip) and words.has("92%") and _names(mine.tip, "Unyielding Oath")
			and (int(words.has("MERIDIAN DIRECTORATE")) + int(words.has("Meridian Directorate, 2 ships")) == 1) and (words.has("2 ships") or words.has("Meridian Directorate, 2 ships")),
			"%s: the deck shows the odds, the enemy faction (named in full once, issue 4054 B4) and Fire; the big hex's hover names the gun and the tile's the ship (%s)" % [tag, big])
		var pt := target()
		pt["id"] = "e0"
		pt["side"] = "enemy"
		# In play a gun in arc always has its row (hud_model.gd target_info), and the picture draws the volley from the rows.
		pt["weapon_odds"] = [{"i": 2, "name": "Oath lance", "kind": "lance", "arc": "F", "ready_fire": true, "hit": 92, "dmg": 16, "shots": 1, "dmg_mult": 17, "best": true, "sh_take": 7.0, "hl_take": 9.0}]
		h.pin_target(pt, Vector2(sz.x * 0.65, sz.y * 0.42))
		# Issue 4742 (Ryan's pick TC-A): the picture says what the shield loses (7) and the hull left (120 less 9), and the total with
		# its split is on its hovers.
		var card_tips := " ".join(h.target_card.hits.map(func(x): return str(x.get("tip", ""))))
		var card_list: Array = h.target_card.items.map(func(it): return str(it.t))
		check("About 16 damage on average: 7 to shields, 9 to hull." in card_tips and "-7" in card_list and "-9" in card_list and "111" in card_list
			and "Shield pool 43 / 55." in str(_tile(h.ledger, "p0").tip), "%s: H6-B card shows what the volley takes and leaves, its total and split in the tip, and the picked ship's tile says its actual shield pool on hover (%s, %s)" % [tag, card_list, card_tips])
		var command: Array = h.ledger.hits.filter(func(hit): return hit.act == "command")
		check(words.has("Command") and command.size() == 1 and "fire for effect" in str(command[0].tip).to_lower(), "%s: the Command coin's hover gives the standing command's full name (%s)" % [tag, command])
		h.unpin_target()
		_badges(h.ledger, tag)
		_log_states(h, tag)
		if sz.y == 1080:
			_log_settings(h)
			_interaction_states(h)
		_called_states(h, tag)
		var bare := target()
		bare["id"] = "e0"
		bare["side"] = "enemy"
		bare.exp_shields = 0
		bare.exp_hull = 16
		bare["weapon_odds"] = [{"i": 2, "name": "Oath lance", "kind": "lance", "arc": "F", "ready_fire": true, "hit": 92, "dmg": 16, "shots": 1, "dmg_mult": 17, "best": true, "sh_take": 0.0, "hl_take": 16.0}]
		h.set_target(bare)
		h.pin_target(bare, Vector2(sz.x * 0.65, sz.y * 0.42))
		var hull_tips := " ".join(h.target_card.hits.map(func(x): return str(x.get("tip", ""))))
		var hull_list: Array = h.target_card.items.map(func(it): return str(it.t))
		check("-16" in hull_list and "104" in hull_list and "About 16 damage on average, all to hull." in hull_tips, "%s: unshielded preview says all to hull (%s, %s)" % [tag, hull_list, hull_tips])
		h.unpin_target()
		h.set_target(target())
		h.ledger.ensure_layout()
		var tips_ok := true
		for x in h.ledger.hits:
			if str(x["act"]) == "" and str(x["tip"]) == "":
				tips_ok = false
		check(tips_ok, "%s: every hover area has something to show" % tag)
		check(h.ledger.detail_bb.contains("Armor") and h.ledger.detail_bb.contains("Captain") and h.ledger.detail_bb.contains("Tab"), "%s: the picked ship's hover carries the captain, armour and the keys" % tag)
		no_lime(h, tag)
		# hover over the picked ship's tile shows the detail layer
		h.ledger._gui_input(_motion(Rect2(_tile(h.ledger, "p0").r).get_center()))
		check(h.dtip.visible and h.dtip_text.text.contains("Captain"), "%s: hovering the picked ship's tile shows what moved off the sheet" % tag)
		h.ledger._gui_input(_motion(Vector2(sz.x * 0.5, sz.y * 0.45)))
		# a click on the action box fires (emits confirm)
		var got: Array = []
		var cb := func(n: String, arg) -> void: got.append(n)
		h.action.connect(cb)
		for x in h.ledger.hits:
			if str(x["act"]) == "confirm":
				h.ledger._gui_input(_click(Rect2(x["r"]).get_center()))
		check(got.has("confirm"), "%s: a click on Fire sends the battle's confirm" % tag)
		h.action.disconnect(cb)
		var led = h.ledger
		var gap := Vector2((led.orders_r.end.x + led.end_r.position.x) * 0.5, led.end_r.get_center().y)
		check([led.rail_r, led.weapons_r, led.orders_r, led.end_r].all(func(r): return h.over_ui(r.get_center())) and not h.over_ui(gap),
			"%s: each group of the deck catches clicks, and the board between them takes clicks" % tag)
		await _camera_clear(h, tag)
		# 2. the enemy's turn
		feed(h, {"turn": "Enemy turn", "card": {}, "target": {}, "cmd": false, "phase_kind": "enemy",
			"actor": {"id": "e1", "name": "Iron Warden", "cls": "Cruiser", "weapons": PackedStringArray(["Plasma Battery", "Heavy Lance"]), "firing": "Heavy Lance"},
			"phase_text": "[b][color=#c4a4ff]ENEMY TURN[/color][/b]  ·  Meridian Directorate: Iron Warden  ·  [color=#8d86a0]Enter or Space hurries[/color]", "phase_p": 0.4})
		await process_frame
		measure(h, tag + " enemy turn")
		var j2 := ""
		for x in h.ledger.items:
			j2 += str(x["t"]) + " | "
		check("Enemy turn" in j2 and "Meridian Directorate:" in j2 and not h.ledger.items.any(func(x): return x.role == "action") and not "Fire " in j2, "%s: the enemy's turn says whose turn and who is moving, no action" % tag)
		check("Enemy turn: Iron Warden is acting" in j2 and "Last fired: Heavy Lance" in j2 and not acts(h).has("arm"),
			"%s: the enemy card names the actor and its fire and locks player guns" % tag)
		# 3. a "you may" prompt (issue 529, PR 533's words) in the shot's place
		feed(h, {"ask": {"kind": "may", "key": "debtDue", "n": "Debt Comes Due", "q": "Delay the whole volley to the start of next round? It fires then with +20% damage.",
			"opts": [{"id": "yes", "n": "Delay the volley"}, {"id": "no", "n": "Fire it now"}]}})
		await process_frame
		measure(h, tag + " you may prompt")
		check(h.ask_panel != null and int(acts(h).get("ask", 0)) == 2 and not acts(h).has("confirm"), "%s: the prompt takes the shot's place with its two choices; Fire waits" % tag)
		if sz.y == 1080:
			_check_hit_feedback(h.ledger, "ask")
		h.hide_ask()
		check(h.ask_panel == null, "%s: answering the prompt clears it" % tag)
		# 4. the long cases: the longest names, six guns, every order, 20 ships
		var ws: Array = weapons()
		for i in 3:
			ws.append({"i": 3 + i, "name": "Hellfire torpedo rack", "arc": "T", "kind": "torp", "range": 9, "distance": 6, "hit": 41 + i, "ready": true, "armed": i == 1, "dmg": 30, "cost": "CD 3", "desc": "Turret, 1x30 damage."})
		ws = Deck.with_specs(ws)
		var long_ship := ship("Sunward Martyr of the Ninth Pyre", "The First Claim, elite captain", ws, orders(true),
			"[color=#9fd4ff]Braced: hull damage -40% until its next turn.[/color] [color=#ff8a72]The enemy fleet is focusing its fire on this ship.[/color]")
		var fleet := rows(20, true)
		feed(h, {"rows": fleet})
		await process_frame
		var r4 := measure(h, tag + " 20 ships")
		check(int(r4.fleet.shown) >= 2 and int(acts(h).get("pick", 0)) == int(r4.fleet.shown), "%s: each visible fleet slot can be picked" % tag)
		var ids := {}
		for page in int(r4.fleet.pages):
			h.ledger.fleet_page = page
			h.ledger.layout()
			for hit in h.ledger.hits:
				if hit.act == "pick":
					ids[hit.arg] = true
		check(ids.size() == 20, "%s: every one of 20 ships is reachable in the fleet strip" % tag)
		h.ledger.fleet_page = 0
		feed(h, {"ship": long_ship, "target": target("Grand Admiral Seraphine Voss-Haldane"), "rows": rows(3, true)})
		await process_frame
		measure(h, tag + " six guns, every order, the longest names")
		feed(h, {"ship": long_ship, "target": target("Grand Admiral Seraphine Voss-Haldane"), "rows": fleet})
		await process_frame
		measure(h, tag + " all of it at once (6 guns, every order, 20 ships)")
		check(int(acts(h).get("arm", 0)) == 6, "%s: six guns stay individually clickable beside the fleet" % tag)
		# 5. no ship up yet: pick a ship
		feed(h, {"ship": {}, "target": {}, "card": {"name": "Pick a ship", "tag": "YOUR TURN", "steps": [], "say": "Pick a ship: click one of yours or press Tab.",
			"buttons": [{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}]}})
		await process_frame
		measure(h, tag + " pick a ship")
		check(acts(h).has("next"), "%s: with no ship up, the action is Next ship (Tab)" % tag)
		h.queue_free()
		await process_frame
	print("%s: KEEL readability: %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails])
	var f := FileAccess.open("user://ledger_readability.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
	quit(1 if fails > 0 else 0)


# The hover area of one ship's tile on the fleet strip.
func _tile(ledger, id: String) -> Dictionary:
	ledger.ensure_layout()
	var found: Array = ledger.hits.filter(func(hit): return str(hit.arg) == id)
	return found[0] if found.size() == 1 else {"tip": "", "r": Rect2()}


# The name has a line of its own on that hover, under "Flagship" for the flagship, so it can never end in "...".
func _names(tip: String, name: String) -> bool:
	return name in Array(tip.split("\n")).slice(0, 2)


func _badges(ledger, tag: String) -> void:
	# Issue 4320 (R593): no order wears its key. Each names it on its own hover, first line, and shows once.
	# The count on the right rail is the way to the next ship, and its hover says the key in a sentence.
	var want := {"end": "(Space or G)", "next": "Tab jumps to the next.", "rotl": "(Q)", "rotr": "(E)", "brace": "(B)", "command": "(C)", "confirm": "(Enter or Space)",
		"cancel": "(Esc)", "undo": "(Backspace)", "ram": "(X)", "ability": "(H)"}   # issue 4054 B4: the ship ability's key is H
	var keys: Array = ledger.items.filter(func(it): return it.role in ["key", "menu_key", "keys"])
	var caps: Array = ledger.marks.filter(func(m): return m.k == "panel" and str(m.style).contains("cap"))
	check(keys.is_empty() and caps.is_empty(), tag + " no button on the console wears a key (%s, %d caps)" % [str(keys.map(func(it): return it.t)), caps.size()])
	var bad := []
	var seen := 0
	for act: String in want:
		var hits: Array = ledger.hits.filter(func(hit): return hit.act == act)
		if hits.is_empty():
			continue
		seen += 1
		var head: String = str(hits[0].tip).get_slice("\n", 0)
		var short := str(want[act]).replace("Backspace", "Bksp")
		if hits.size() != 1 or not (str(hits[0].tip).contains(want[act]) or head.contains(short)):
			bad.append("%s x%d: %s" % [act, hits.size(), hits[0].tip])
	check(bad.is_empty() and seen >= 4, tag + " every order names its key on its hover (%d of them; %s)" % [seen, str(bad)])


func _tactical_reads(b: Battle, source: Dictionary) -> void:
	var rules = b.api.R
	var probe := source.duplicate(true)
	probe.merge({"fac": "sunward", "cls": "Dreadnought", "hexMoved": 0, "braced": false}, true)
	probe.weapons = [{"arc": "P", "k": "battery", "cdLeft": 0, "off": 0}]
	var pose := {"q": 4, "r": 6, "f": 0, "move_hexes": 2}
	var ex := {"now": 1, "was": 3, "lethal": false}
	var bow: Dictionary = rules.footAt(4, 6, 0)[1]
	var board: Dictionary = rules.B
	var saved := board.duplicate(true)
	var seed_before: int = rules.rng.rng_s
	board.terrain[rules.hkey(bow.q, bow.r)] = "neb"
	board.well = null
	check(Battle.movement_chips(rules, probe, pose, ex) == PackedStringArray(["FLANK +45%", "COVER -15%"]), "two hex Sunward bow cover and flank")
	board.well = bow
	ex.lethal = true
	check(Battle.movement_chips(rules, probe, pose, ex) == PackedStringArray(["DEAD STAR -7", "FLANK +45%", "COVER -15%"]), "only lethal exposure gets a third chip without prose")
	ex.lethal = false
	var rim: PackedStringArray = Battle.movement_chips(rules, probe, pose, {"now": 0, "was": 0, "lethal": false})
	check(rim == PackedStringArray(["DEAD STAR -7", "FLANK +45%"]) and not rim.has("Safe") and not rim.has("No enemy can fire"), "a spot on the dead star's rim never emits prose Safe")
	var shot := {"shooter": "boss", "due_round": 3, "center": bow}
	var quiet := {"now": 0, "was": 2, "lethal": false}
	check(Battle.movement_chips(rules, probe, pose, quiet, shot) == PackedStringArray(["DEAD STAR -7", "DIRECT"]),
		"the bow on center beats splash and move benefits")
	ex.lethal = true
	check(Battle.movement_chips(rules, probe, pose, ex, shot) == PackedStringArray(["DEAD STAR -7", "DIRECT", "FLANK +45%"]),
		"dead star and cannon fit ahead of benefits without prose exposure")
	ex.lethal = false
	board.terrain.clear()
	board.well = null
	shot.center = {"q": 6, "r": 6}
	check(Battle.movement_chips(rules, probe, pose, quiet, shot) == PackedStringArray(["SPLASH", "FLANK +45%"]), "splash before benefits")
	var bare := probe.duplicate()
	bare.weapons = []
	pose.move_hexes = 1
	for zone in ["DIRECT", "SPLASH"]:
		quiet.blast = {"zone": zone, "lethal": true}
		check(Battle.movement_chips(rules, bare, pose, quiet) == PackedStringArray([zone]), "a lethal shell with zero guns never says Safe")
	quiet.erase("blast")
	check(Battle.movement_chips(rules, bare, pose, quiet).is_empty(), "no lock and no benefits emit no prose Safe chip")
	pose.move_hexes = 2
	probe.fac = "glasswrights"
	check(Battle.movement_chips(rules, probe, pose, ex).has("EVASIVE -18%"), "Glasswright second hex")
	probe.fac = "meridian"
	pose.move_hexes = 3
	check(Battle.movement_chips(rules, probe, pose, ex) == PackedStringArray(["FLANK +10%", "EVASIVE -5%"]), "standard third hex")
	pose.move_hexes = 0
	check(Battle.movement_chips(rules, probe, pose, ex).is_empty(), "stationary aim earns no movement chips")
	check(Battle.coolant_hint({"hp": 1, "maxHp": 120}, 0.03) == "Coolant 0 hull" and Battle.coolant_hint({"hp": 2, "maxHp": 120}, 0.03) == "Coolant -1 hull", "coolant respects the one HP floor")
	check(b._still_hint(probe).contains("Enemy hit +10%"), "still helps enemy aim")
	probe.braced = true
	check(b._still_hint(probe).is_empty(), "brace suppresses exposure")
	probe.braced = false
	probe.hexMoved = 1
	check(b._still_hint(probe).is_empty(), "moved suppresses exposure")
	board.obj = {"type": "break"}
	board.event = {"k": "reinf_enemy", "warnR": 1, "r": 5}
	for n in [2, 4]:
		board.round = n
		var before := var_to_str(board)
		var strip: Dictionary = b.api.arrival_strip()
		check(strip.has("hexes") and strip.has("pursuit") and strip.pursuit.round == n + 1 and strip.pursuit.hexes.size() == n / 2, "pursuit coexists with ordinary arrival round %d" % n)
		check(var_to_str(board) == before and rules.rng.rng_s == seed_before, "pursuit projection is pure")
	var bounds = rules.boardBounds()
	for cell in rules.boardHexes():
		if cell.q + floorf(cell.r * 0.5) <= bounds.c0 + 2: board.terrain[rules.hkey(cell.q, cell.r)] = "rock"
	check(not b.api.arrival_strip().has("pursuit"), "blocked rear has no arrival")
	for key in ["round", "obj", "event", "well", "terrain"]:
		if saved.has(key): board[key] = saved[key]
		else: board.erase(key)
	var plate := Battle.Plate.new()
	var parts: Array[Dictionary] = []
	var base := {"name": "Vigil", "friend": true, "sections": parts, "hunter": false, "shield_max": 0, "generator_lost": false}
	plate.present_live(base, false, false, false, false, 0, 1, -1, true, 100, 1)
	check(plate.urgent_tags().is_empty(), "idle plate is quiet")
	base.urgent = Battle.Plate.FOLDED | Battle.Plate.ACID | Battle.Plate.MARKED
	plate.present_live(base, false, false, false, false, 0, 1, -1, true, 100, 1)
	check(plate.urgent_tags() == PackedStringArray(["FOLDED", "ACID"]), "two urgent statuses in order")
	var draws := plate.redraw_count
	plate.present_live(base, false, false, false, false, 0, 1, -1, true, 100, 1)
	check(plate.redraw_count == draws, "unchanged statuses skip layout")
	base.urgent = 0
	base.pd = 2
	base.sync = 12
	plate.present_live(base, false, false, false, false, 0, 1, -1, true, 100, 1)
	check(plate.urgent_tags() == PackedStringArray(["PD 2", "SYNC +12%"]), "live intercepts and sync")
	plate.free()


func _battle_scales() -> void:
	var b: Battle = Battle.new()
	b.api = API.new()
	check(b.api.load_rules() == "", "forecast fixture loads the rules")
	b.api.new_battle_scenario("s1", 1001)
	b.TBL = b._api_tables()
	b.sfx = Battle.Sfx.new()
	b.add_child(b.sfx)
	b.can_retreat = true
	var shooter: Dictionary = b.api.R.alive("player")[1]
	var foe: Dictionary = b.api.R.alive("enemy")[0]
	shooter.merge({"q": 2, "r": 6, "facing": 0}, true)
	foe.merge({"q": 3 + int(shooter.weapons[0].r), "r": 6}, true)
	b.api.R.B["terrain"] = {}
	_tactical_reads(b, shooter)
	# Stress the full tooltip with six simultaneous calculations from a real combat preview.
	var gun: Dictionary = shooter.weapons[0]
	shooter.weapons = []
	for i in 6:
		shooter.weapons.append(gun.duplicate(true))
	b.sel = shooter.id
	b.target = foe.id
	b.V = b.api.view()
	b._index_view()
	for sz: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.content_scale_size = Vector2i.ZERO
		root.size = sz
		await process_frame
		var h: HUD = HUD.new()
		root.add_child(h)
		b.hud = h
		for scale in Battle.UI_SCALES:
			var tag: String = "%dx%d %d%%" % [sz.x, sz.y, roundi(scale[0] * 100)]
			UiScale.set_player(scale[0])
			h._rebuild()
			await process_frame
			var center := Vector2(sz) * 0.5
			var hull := Rect2(center - Vector2(80, 45) * h.k, Vector2(160, 90) * h.k)
			var chips := "DEAD STAR -7 · 12 enemies can fire · FLANK +45%"   # the longest a spot can say
			var tag_box := h.wave_tag_box(center, chips, true, [], [], hull)
			var gap := float(h.s(4))
			check(tag_box.has_area() and tag_box.size.x <= minf(h.s(480), sz.x * 0.45) and not hull.intersects(tag_box.grow(gap)), tag + " ghost group clears hull")
			var alt := h.wave_tag_box(center, chips, true, [], [tag_box], hull)
			check(alt.has_area() and not alt.grow(gap).intersects(tag_box), tag + " plate is a hard exclusion")
			var all := Rect2(Vector2.ZERO, Vector2(sz))
			check(not h.wave_tag_box(center, chips, true, [all]).has_area(), tag + " suppress blocked hint")
			var p := HUD.clear_tip_position(center, Vector2(200, 120) * h.k, all, [hull], gap)
			check(p.is_finite() and not Rect2(p, Vector2(200, 120) * h.k).grow(gap).intersects(hull), tag + " hover clears hull")
			var card: Dictionary = card_fire()
			card.buttons = card.buttons.filter(func(button): return button.act in ["end", "next"])
			feed(h, {"card": card, "ship": ship("Unyielding Oath", "Vigil", weapons(), orders(true))})
			var objective := b._objective()
			h.set_top(1, "Your turn", objective, "End ship (Space)", true, false, false)
			measure(h, tag + " unplanned")
			# Issue 4269 (the Layer 1 audit's P0): the goal on its own row, its counters under it, nothing trimmed.
			var goal_rows: Array = h.ledger.items.filter(func(it): return it.role == "objective")
			var goal_text := " ".join(goal_rows.map(func(it): return it.t))
			var figures := RegEx.create_from_string("[0-9]+").search_all(objective).map(func(m): return m.get_string())
			check(goal_text == " ".join(h.ledger.objective_rows(objective)) and goal_rows.size() >= 2 and not goal_text.contains("...")
				and figures.size() == 2 and figures.all(func(n): return goal_text.contains(n))
				and goal_rows.all(func(it): return h.ledger.item_rect(it).end.x <= h.ledger.turn_r.end.x),
				tag + " complete strength objective, goal then counters (%s)" % goal_text)
			check(h.ledger.hits.any(func(hit): return str(hit.get("tip", "")).contains("Spare wings · 0")), tag + " active wing count includes zero")
			_badges(h.ledger, tag)
			var resting := Deck.big_hex(h.ledger)
			var rest_cells := _order_cells(h.ledger)
			var rest_big := Rect2(resting.hit.r)
			check(not acts(h).has("confirm") and resting.mark.look == &"off" and resting.hit.act == "", tag + " no plan to confirm")
			card = card_fire()
			card["planned"] = true
			h.set_card(card)
			measure(h, tag + " planned")
			_badges(h.ledger, tag)
			var big := Deck.big_hex(h.ledger)
			var disc: Array = h.ledger.marks.filter(func(m): return m.k == "order" and m.shape == &"disc")
			check(big.mark.look == &"act" and big.words == ["Fire"] and big.hit.act == "confirm" and big.hit.primary and "Oath lance" in str(big.hit.tip)
				and disc.size() == 1 and disc[0].look == &"rest" and str(disc[0].words).to_lower() == "end ship"
				and h.ledger.marks.filter(func(m): return m.k == "order" and m.look == &"act").size() == 1
				and _order_cells(h.ledger) == rest_cells and Rect2(big.hit.r) == rest_big,
				tag + " the big hex alone is ember and its hover names the gun; End ship stays quiet, and no order moves (%s)" % big)
			var words: String = " ".join(h.ledger.items.map(func(it): return it.t))
			# Issue 4320: a plan open or not, the console's words hold no key.
			check(words.count("Enter") == 0 and words.count("Esc") == 0 and words.count("Space") == 0, tag + " the open plan prints no key")
			var emitted: Array[String] = []
			var record: Callable = func(id: String, _arg: Variant) -> void: emitted.append(id)
			h.action.connect(record)
			for hit in h.ledger.hits:
				if hit.act in ["confirm", "rotl", "rotr", "end", "next"]:
					h.ledger._gui_input(_click(hit.r.get_center()))
			h.action.disconnect(record)
			emitted.sort()
			check(emitted == ["confirm", "end", "next", "rotl", "rotr"], tag + " command clicks send the original actions (%s)" % str(emitted))
			await _forecast(b, tag, scale[0] > 1.15)
			await _dialogs(b, tag)
		h.queue_free()
		await process_frame
	await _production_modes_and_overflow(b)
	UiScale.set_player(1.0)
	b.free()


func _production_modes_and_overflow(b: Battle) -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1280, 720)
	UiScale.set_player(1.3)
	await process_frame
	var h: HUD = HUD.new()
	root.add_child(h)
	b.hud = h
	await process_frame
	# Blocker 1: changing armed weapon after aiming multiple guns must keep hover and target forecasts aligned.
	b.plan = b.api.attack_plan(b.sel, b.target, null).state
	b.aims = [{"tid": b.target, "guns": [0, 1, 2]}]
	b.armed = 5
	var committed_info: Dictionary = b._target_info()
	var committed_bb: String = b._attack_tip(b.target)
	var committed_total: int = int(committed_info["exp_shields"]) + int(committed_info["exp_hull"])
	check(committed_total > 0 and h.ledger.plain(committed_bb).begins_with("About %d damage" % committed_total)
		and committed_bb.count("[font_size=%d]" % h.s(17)) == 3
		and committed_bb.contains("not in volley") and not committed_bb.contains("no shot from the ghost"),
		"committed hover volley matches target card and labels unaimed ready guns clearly")
	# Production _card_info() planned vs unplanned states (not a hand-edited card).
	var prod_planned: Dictionary = b._card_info()
	h.set_top(1, "Your turn (2 ready)", "", "End ship (Space)", true, false, false)
	h.set_card(prod_planned)
	h.ledger.ensure_layout()
	var go := Deck.big_hex(h.ledger)
	check(bool(prod_planned.get("planned", false))
		and b._plan_text(b.sel).go == "Move and fire (Enter or Space)"
		and go.mark.look == &"act" and go.words == ["Fire"] and str(go.hit.tip).begins_with("Move and fire")
		and h.ledger.items.filter(func(it): return it.role == "key").map(func(it): return it.t) == ["6"],   # only the armed gun's number
		"production planned _card_info highlights Move and fire")
	b.plan = null
	b.aims = []
	b.armed = -1
	var prod_unplanned: Dictionary = b._card_info()
	h.set_card(prod_unplanned)
	h.ledger.ensure_layout()
	check(not prod_unplanned.is_empty() and not bool(prod_unplanned.get("planned", true))
		and not acts(h).has("confirm") and acts(h).has("end"),
		"production unplanned _card_info keeps End ship ready with no plan action")
	# Blocker 2: mode-aware Space shortcut wording in Alternating vs Classic Controls and ship details.
	b._open_controls()
	await process_frame
	var alt_ctrl: RichTextLabel = h.menu.find_children("*", "RichTextLabel", true, false)[0]
	var alt_panel: Dictionary = b._panel_info()
	check(alt_ctrl.get_parsed_text().contains("Space or G end ship") and not alt_ctrl.get_parsed_text().contains("end turn")
		and h._detail_bb(alt_panel).contains("end ship"),
		"Alternating Controls and ship details label Space as end ship")
	h.hide_menu()
	var prev_alt: bool = bool(b.api.get("_alt"))
	b.api._alt = false
	h.set_top(1, "Your turn", "", "End turn", true, false, false)
	h.set_card(b._card_info())
	h.ledger.ensure_layout()
	check(b._card_info().is_empty() and h.ledger.marks.any(func(m): return m.k == "order" and m.shape == &"disc" and str(m.words).to_lower() == "end turn"),
		"Classic production card routes to End turn")
	b._open_controls()
	await process_frame
	var cls_ctrl: RichTextLabel = h.menu.find_children("*", "RichTextLabel", true, false)[0]
	var cls_panel: Dictionary = b._panel_info()
	check(cls_ctrl.get_parsed_text().contains("Space or G end turn") and not cls_ctrl.get_parsed_text().contains("end ship")
		and h._detail_bb(cls_panel).contains("end turn"),
		"Classic Controls and ship details label Space as end turn")
	h.hide_menu()
	b.api._alt = prev_alt
	# Blocker 3: late-campaign ship with many Fleet protocols + Admiral lineage stays bounded above shelf at 720p/130%.
	var long_panel: Dictionary = b._panel_info()
	var proto_lines := PackedStringArray()
	for i in 12:
		proto_lines.append("[b]Protocol %d[/b] Extended late-campaign fleet modifier with combat stats and trigger text." % (i + 1))
	var lin_lines := PackedStringArray()
	for i in 6:
		lin_lines.append("[b]Lineage Skill %d[/b] x3 this battle" % (i + 1))
	long_panel["extra"] = [["Fleet protocols", "\n".join(proto_lines)], ["Admiral lineage", "\n".join(lin_lines)]]
	h.set_panel(long_panel)
	h._show_dtip()
	await process_frame
	await process_frame
	var long_rect: Rect2 = h.dtip.get_global_rect()
	check(root.get_visible_rect().encloses(long_rect) and not long_rect.intersects(h.ledger.sheet_r) and h.dtip_text.scroll_active,
		"late-campaign hover details stay bounded above the shelf with scroll fallback at 720p/130% " + str(long_rect))
	# Wheel scrolling while hovering must reach the final line of a long detail tip.
	var vbar: VScrollBar = h.dtip_text.get_v_scroll_bar()
	var start_scroll: float = vbar.value
	var max_scroll: float = maxf(0.0, vbar.max_value - vbar.page)
	var wheel_pos: Vector2 = h.ledger.rail_r.position + Vector2(h.s(40), h.s(24))   # on the picked ship's tile, which opens this card
	var wheel_down := InputEventMouseButton.new()
	wheel_down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down.pressed = true
	wheel_down.position = wheel_pos
	root.push_input(wheel_down)
	await process_frame
	var after_one: float = vbar.value
	for _step in 40:
		if vbar.value >= max_scroll - 1.0:
			break
		root.push_input(wheel_down)
		await process_frame
	var at_bottom: float = vbar.value
	var wheel_up := InputEventMouseButton.new()
	wheel_up.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_up.pressed = true
	wheel_up.position = wheel_pos
	root.push_input(wheel_up)
	await process_frame
	check(max_scroll > 20.0 and start_scroll <= 1.0 and after_one > start_scroll
		and at_bottom >= max_scroll - 1.0 and vbar.value < at_bottom,
		"mouse wheel scrolls bounded hover details to the final line and back (max=%s end=%s)" % [str(max_scroll), str(at_bottom)])
	# Width-only resize at unchanged scale must refit cached hover tooltips inside the narrower viewport.
	var prev_k: float = h.k
	root.size = Vector2i(860, 720)
	await process_frame
	await process_frame
	var narrow_rect: Rect2 = h.dtip.get_global_rect()
	h._show_dtip()
	await process_frame
	var narrow_reopen: Rect2 = h.dtip.get_global_rect()
	check(absf(h.scale_for(Vector2(860, 720)) - prev_k) < 0.004
		and root.get_visible_rect().encloses(narrow_rect) and not narrow_rect.intersects(h.ledger.sheet_r)
		and root.get_visible_rect().encloses(narrow_reopen) and not narrow_reopen.intersects(h.ledger.sheet_r),
		"width-only resize at same scale refits cached hover details inside the viewport " + str(narrow_rect))
	root.size = Vector2i(1280, 720)
	await process_frame
	h._ledger_tip("", Vector2.ZERO)
	# Wheel input over a multi-page fleet strip must keep paging even if a scrollable board tip is visible.
	h.set_roster(rows(20))
	h.ledger.fleet_page = 0
	h.ledger.ensure_layout()
	var fleet_wheel := InputEventMouseButton.new()
	fleet_wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	fleet_wheel.pressed = true
	fleet_wheel.position = h.ledger.rail_r.get_center()
	root.push_input(fleet_wheel)   # a board tip goes when the pointer comes onto the deck, so the pointer is on the strip first
	await process_frame
	h.show_tip(h._detail_bb(long_panel), Vector2(h.s(120), h.s(120)))
	await process_frame
	await process_frame
	var tip_bar: VScrollBar = h.tip_text.get_v_scroll_bar()
	root.push_input(fleet_wheel)
	await process_frame
	check(int(h.ledger.fleet_fit.get("pages", 1)) > 1 and h.tip.visible and h.tip_text.scroll_active
		and h.ledger.fleet_page == 2 and tip_bar.value <= 1.0,
		"wheel over multi-page fleet strip pages the fleet instead of scrolling a visible board tip (%s, tip %s, page %d, bar %.0f)" % [h.ledger.fleet_fit, h.tip.visible, h.ledger.fleet_page, tip_bar.value])
	h.show_tip("", Vector2.ZERO)
	h.set_roster(rows())
	# Normal short detail restores non-scrolling fit_content.
	h.set_panel(ship())
	h._show_dtip()
	await process_frame
	await process_frame
	check(h.dtip.visible and not h.dtip_text.scroll_active and h.dtip_text.fit_content and h.dtip_text.get_content_height() <= h.dtip_text.size.y,
		"normal ship detail restores non-scrolling fit_content after bounded overflow (%.0f of %.0f px)" % [h.dtip_text.size.y, h.dtip_text.get_content_height()])
	h._ledger_tip("", Vector2.ZERO)
	h.queue_free()
	await process_frame


# tight: at Larger the band of a six-gun ship leaves less room, so the ship's own card may scroll its last lines there.
func _forecast(b: Battle, tag: String, tight: bool) -> void:
	var h: HUD = b.hud
	var blocked: String = h.ledger.plain(b._attack_tip(b.target))
	check(blocked.begins_with("0 damage  No ready gun can reach it.") and not blocked.contains(" = "),
		tag + " an unreachable ship leads with zero damage and the range blocker")
	b.plan = b.api.attack_plan(b.sel, b.target, null).state
	var info: Dictionary = b._target_info()
	var bb: String = b._attack_tip(b.target)
	var total: int = info.exp_shields + info.exp_hull
	check(total > 0 and h.ledger.plain(bb).begins_with("About %d damage" % total) and bb.contains("marked hex")
		and bb.count("[font_size=%d]" % h.s(17)) == 6 and bb.count(" = ") == 6,
		tag + " damage leads six complete 17 px hit explanations")
	h.show_tip(bb, h.ledger.size * 0.5)
	await process_frame
	await process_frame
	var bounds: Rect2 = h.tip.get_global_rect()
	check(root.get_visible_rect().encloses(bounds) and not bounds.intersects(h.ledger.sheet_r)
		and h.tip_text.get_content_height() <= h.tip_text.size.y, tag + " forecast fits above the shelf " + str(bounds))
	h.show_tip("", Vector2.ZERO)
	b.plan = null
	h.set_panel(b._panel_info())
	h._show_dtip()
	await process_frame
	await process_frame
	var detail: Rect2 = h.dtip.get_global_rect()
	var whole: float = h.dtip_text.get_content_height()
	check(root.get_visible_rect().encloses(detail) and not detail.intersects(h.ledger.sheet_r)
		and (whole <= h.dtip_text.size.y or (tight and h.dtip_text.scroll_active and h.dtip_text.size.y >= whole * 0.85)),
		tag + " ship details and shortcuts fit above the shelf %s (%.0f of %.0f px)" % [detail, h.dtip_text.size.y, whole])
	h._ledger_tip("", Vector2.ZERO)


func _framed(p: PanelContainer) -> bool:
	var style: StyleBoxTexture = p.get_theme_stylebox("panel") as StyleBoxTexture
	return p.theme_type_variation == UiF2.VAR_MODAL and style != null and style.texture != null \
		and style.texture.resource_path.ends_with("/modal_frame.png") and root.get_visible_rect().grow(1).encloses(p.get_global_rect())


func _dialogs(b: Battle, tag: String) -> void:
	var h: HUD = b.hud
	b._open_menu()
	await process_frame
	await process_frame
	check(_framed(h.menu) and h.menu_row() == 0, tag + " framed pause menu fits and focuses Resume")
	b._open_controls()
	await process_frame
	await process_frame
	var body: RichTextLabel = h.menu.find_children("*", "RichTextLabel", true, false)[0]
	var groups: PackedStringArray = body.get_parsed_text().split("\n\n")
	check(groups.size() == 3 and groups[0].begins_with("Planning\n") and groups[0].contains("Backspace")
		and groups[1].begins_with("Camera\n") and groups[1].contains("WASD")
		and groups[2].begins_with("Utility\n") and groups[2].contains("tactical grid")
		and _framed(h.menu) and h.menu.get_global_rect().encloses(body.get_global_rect())
		and body.get_content_height() <= body.size.y, tag + " grouped Controls fit the authored menu")
	h.hide_menu()
	b._on_action("retreat", null)
	await process_frame
	await process_frame
	check(_framed(h.menu) and h.menu_row() == 0 and h.menu_tag == "retreat_prompt", tag + " framed Retreat opens on Stay")
	var original: Vector2i = root.size
	root.size = Vector2i(1920, 1080) if original.y == 720 else Vector2i(1280, 720)
	h._rebuild()
	await process_frame
	await process_frame
	check(_framed(h.menu) and h.menu_row() == 0 and h.menu_tag == "retreat_prompt", tag + " resize preserves Retreat and focus")
	h.hide_menu()
	root.size = original
	h._rebuild()
	h.show_end("Victory", "The line holds.", true, true, "Continue to battle rewards")
	await process_frame
	await process_frame
	check(_framed(h.endcard) and h.endcard.get_global_rect().encloses(h._end_first.get_global_rect()), tag + " framed end card fits")
	h.end_brief = true   # issue 4407: a won campaign battle's compact card, at its longest
	h.show_end("Victory", "Their fleet broke and fled.\n12 enemy ships destroyed, 0 of yours lost, in 12 rounds.\n\nGood shooting, everyone. Stand down to watch condition, get welders moving, and check casualties.", true, true, "Continue to battle rewards")
	await process_frame
	await process_frame
	var brief: Rect2 = h.endcard.get_global_rect()
	check(_framed(h.endcard) and brief.encloses(h._end_first.get_global_rect()) and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(brief),
		tag + " framed compact Victory card fits (%s)" % brief)
	for r: Rect2 in [h.ledger.turn_r, h.ledger.rail_r, h.ledger.foe_r, h.ledger.menu_r]:
		check(not brief.intersects(r), tag + " compact Victory card keeps off the panel at %s (%s)" % [r, brief])
	h.end_brief = false
	h.hide_end()


func _ship_art() -> void:
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/ships/manifest.json")).ships
	var hashes := {}
	var hull_count := 0
	for code: String in manifest:
		# The ledger gets ShipView's faction-and-role key for a wing. The manifest code only selects its 3D craft.
		if manifest[code].get("cls") == "Squadron":
			continue
		hull_count += 1
		var tex := Icons.silhouette(code)
		if tex != null:
			hashes[FileAccess.get_sha256(Icons.DIR + "ships/" + code + ".png")] = true
	check(hashes.size() == hull_count and not hashes.has(""), "every installed hull has a distinct silhouette (%d of %d)" % [hashes.size(), hull_count])


func _log_states(h, tag: String) -> void:
	var L = h.ledger
	L.ensure_layout()
	check(L.log_r.end.y < L.sheet_r.position.y and L.items.filter(func(it): return it.role == "log").size() == 4,
		"%s: floating log defaults to three lines above the shelf" % tag)
	check(is_equal_approx(L.dark_at(L.log_r.get_center()), Brand.KEEL_LOG_VEIL) and L.dark_at(L.sheet_r.get_center()) > 1.2 * Brand.KEEL_LOG_VEIL,
		"%s: log veil is roughly half the shelf's opacity" % tag)
	h.set_log_preferences(true, true)
	L.ensure_layout()
	var ticker: Array = L.items.filter(func(it): return it.role == "log")
	check(ticker.size() == 2 and str(ticker[1].t).begins_with("Contact:"), "%s: collapsed ticker shows only the newest line" % tag)
	var header: Array = L.hits.filter(func(hit): return hit.act == "log_collapse")
	check(header.size() == 1 and str(header[0].tip).begins_with("Contact:"), "%s: the collapsed log still exposes the whole line on hover" % tag)
	var log_r: Rect2 = L.log_r
	h.set_log_preferences(false, true)
	L.ensure_layout()
	check(not L.log_r.has_area() and not h.over_ui(log_r.get_center()) and not acts(h).has("log_collapse"), "%s: Off removes the log veil, words and hit region" % tag)
	h.toggle_log()
	check(h.log_panel.visible and h.log_text.get_parsed_text().contains("Contact:"), "%s: the manual history remains available with the ticker off" % tag)
	h.toggle_log()
	h.set_log_preferences(true, false)
	var damage := "Fleet Marshal Petra Valk's Forward Heavy Lance hits the Unyielding Oath after burning from the other side: 18 to prow shields, 14 to hull."
	h.add_log(damage, "")
	L.ensure_layout()
	var expanded: Array = L.items.filter(func(it): return it.role == "log")
	var fits: bool = expanded.size() == 5 and str(expanded[-1].t).ends_with("18 to prow shields, 14 to hull.") \
		and expanded[-1].y + expanded[-1].h <= L.log_r.end.y
	check(fits, "%s: Council 8: newest log entry wraps without losing damage" % tag)


func _fixed_orders(h, tag: String) -> void:
	var L = h.ledger
	var card := card_fire()
	card["planned"] = true
	var reload := {"text": "Reload torpedoes", "act": "ability", "ability": "reload", "on": true,
		"tip": "Use after launching torpedoes."}
	var ws := weapons()
	ws[1].merge({"kind": "flak", "name": "Flak", "distance": 9, "range": 2, "hit": -1, "why": "out of range"}, true)
	ws = Deck.with_specs(ws)
	var burn := target()
	burn["id"] = "e0"
	burn["side"] = "enemy"
	burn.merge({"burn_line": "3-hex burn: 1 of 1 guns", "line": "In reach after a 3-hex burn: 1 of 1 guns."}, true)
	feed(h, {"card": card, "target": burn, "ship": ship("Unyielding Oath", "Vigil", ws, orders(true).filter(func(o): return o.act != "ability") + [reload])})
	h.pin_target(burn, Vector2(960, 420))
	var dense := _order_cells(L)
	var held: bool = dense.has("end") and L.end_r.encloses(dense.end)
	# issue 4320 (R593): the plan's keys are on its hovers and never on the sheet
	check(not L.items.any(func(it): return it.role in ["key", "keys"]) and L.hits.any(func(hit): return hit.act == "confirm" and str(hit.tip).contains("(Enter or Space)")),
		"%s: the open plan prints no key and its confirm names both on hover" % tag)
	var reload_hit: Array = L.hits.filter(func(hit): return hit.act == "ability")
	check(dense.size() == 2 and held and L.end_r.encloses(dense.next),
		"%s: Council 13: End ship and Next ship keep the right rail with more orders and an open plan" % tag)
	check(L.items.any(func(it): return it.t == "Reload") and reload_hit.size() == 1 and str(reload_hit[0].tip).contains("Use after launching"),
		"%s: Council 13: Reload fits and explains when to use it" % tag)
	check(h.target_card.items.any(func(it): return str(it.t).contains("3-hex burn: 1 of 1 guns")),
		"%s: Council 1: H6-B target card shows the burn and gun count without hover" % tag)
	h.unpin_target()
	L.ensure_layout()
	check(L.items.any(func(it): return it.role == "gun_tag" and it.t == "FLAK") and L.items.any(func(it): return it.t == "Defense")
		and L.hits.any(func(hit): return hit.act == "" and hit.has("gun") and str(hit.gun.name).begins_with("Flak"))
		and not L.hits.any(func(hit): return hit.act in ["arm", "toggle_weapon"] and hit.arg == 1),
		"%s: Council 7: flak shows Defense, even out of range, without an arm action" % tag)
	card["buttons"] = card["buttons"].filter(func(button): return button.act != "next")
	h.set_card(card)
	var sparse := _order_cells(L)
	check(sparse.get("end") == dense.end and not sparse.has("next") and L.items.any(func(it): return it.role == "deck_count"),
		"%s: Council 13: with Next ship unavailable, End ship keeps its seat and the count still reads" % tag)
	card["buttons"] = card["buttons"].filter(func(button): return button.act != "confirm")
	h.set_card(card)
	L.ensure_layout()
	var resting := _order_cells(L)
	var disc: Array = L.marks.filter(func(m): return m.k == "order" and m.shape == &"disc")
	check(resting.get("end") == dense.end and Deck.big_hex(L).mark.look == &"off" and disc.size() == 1 and disc[0].look == &"act" and str(disc[0].words).to_lower() == "end ship"
		and not L.items.any(func(it): return str(it.role) == "key"),
		"%s: resting deck: End Ship keeps its seat in the corner and is the next action, with no key" % tag)
	feed(h, {})
	L.ensure_layout()


func _order_cells(ledger) -> Dictionary:
	ledger.ensure_layout()
	var cells := {}
	for hit in ledger.hits:
		if hit.act in ["end", "next"]:
			cells[hit.act] = hit.r
	return cells


func _log_settings(h) -> void:
	var main := Main.new()
	var battle := Battle.new()
	battle.hud = h
	h.set_log_preferences(false, true)
	main._settings_to_battle(battle)
	check(h.log_enabled and not h.log_collapsed, "old settings with no log fields open the three-line log")
	main.settings.merge({"battle_log_enabled": false, "battle_log_collapsed": true}, true)
	main._settings_to_battle(battle)
	check(not h.log_enabled and h.log_collapsed, "saved log visibility and collapse preferences apply independently")
	h.set_log_preferences(true, false)
	battle.free()
	main.free()


func _interaction_states(h) -> void:
	var roster := rows()
	roster[1].status = "Lost"
	roster[1].hp = 0
	h.set_roster(roster)
	h.set_retreat(true, false)
	h.ledger.ensure_layout()
	for act in ["confirm", "arm", "brace", "pick", "menu", "retreat", "log_collapse", "command", "end"]:
		_check_hit_feedback(h.ledger, act)
	var lost: Array = h.ledger.hits.filter(func(hit): return str(hit.arg) == "p1")
	var picks := []
	var on_action := func(act: String, arg: Variant) -> void:
		if act == "pick":
			picks.append(arg)
	h.action.connect(on_action)
	if lost.size() == 1:
		h.ledger._gui_input(_click(Rect2(lost[0].r).get_center()))
	check(lost.size() == 1 and lost[0].act == "" and "Lost" in lost[0].tip and "Click to pick" not in lost[0].tip and picks.is_empty(),
		"D4: a Lost ship keeps its tooltip but cannot be picked")
	h.action.disconnect(on_action)
	check(not h.ledger.items.any(func(it): return it.t == "Hover for details") and h.ledger.hits.any(func(hit): return hit.tip == h.ledger._hunter_tip()), "4320: the Hunter's name carries his details on its hover, with no line saying so")
	var button: Button = h._button("Close", "log")
	check(button.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND, "D4: HUD buttons show the pointing hand")
	button.free()
	h.set_roster(rows())
	h.set_retreat(false, false)


func _called_states(h, tag: String) -> void:
	var t := target()
	t["id"] = "e0"
	t["side"] = "enemy"
	t["code"] = "C13s_23"
	t["hp"] = 34.0   # issue 4302: the hull the three sections add up to
	t["maxHp"] = 66.0
	t["sections"] = [
		{"fraction": 1.0, "lost": false, "cell": "PROW", "hp": 22, "max": 22, "loss": ""},
		{"fraction": 0.0, "lost": true, "cell": "MID LOST", "hp": 0, "max": 22, "loss": "Mid lost."},
		{"fraction": 12.0 / 22.0, "lost": false, "cell": "ENG", "hp": 12, "max": 22, "loss": ""},
	]
	t["weapon_odds"] = [{"i": 2, "name": "Oath lance", "arc": "F", "hit": 82, "dmg": 239, "armed": false, "best": true}]
	t["can_call"] = true
	var called := {"sec": "eng", "aim": 10, "crit": 15, "secs": [
		{"id": "prow", "name": "Weapons", "ok": true},
		{"id": "mid", "name": "Midship", "ok": false},
		{"id": "eng", "name": "Engines", "ok": true}]}
	t["called"] = called
	t["hit"] = 82
	t["exp_shields"] = 135
	t["exp_hull"] = 10
	h.set_target(t)
	h.pin_target(t, Vector2(960, 420))
	measure(h, tag + " called shot")
	var tc = h.target_card
	var words := " ".join(tc.items.map(func(it): return str(it.t)))
	# Issue 4030 R2: once a section is picked (here ENG) one line on it shows its crit ("+15% crit"); the aim cost is already in every
	# hit chance, so it is that line's tip (no "CALLED" or "BROKEN"). Its hull is on its own hover (issue 4742).
	var c_tips := " ".join(tc.hits.map(func(x): return str(x.get("tip", ""))))
	check("82%" in words and "12 of 22 hull" in c_tips and "+15% crit" in words and c_tips.contains("-10% aim is already in every hit chance")
		and not words.contains("CALLED") and not words.contains("called:")
		and not tc.items.any(func(it): return str(it.t).contains("BROKEN")),
		"%s: the picked section's crit reads without a hover; its HP and the aim cost are tips; no CALLED or BROKEN repeat (%s, %s)" % [tag, words, c_tips])
	var picks: Array = []
	var on_action := func(act: String, arg: Variant) -> void:
		if act == "called":
			picks.append(arg)
	h.action.connect(on_action)
	for sec in ["prow", "mid", "eng"]:
		var sr: Rect2 = tc.section_rects.get(sec, Rect2())
		if sr.has_area():
			tc._on_pinned_gui_input(_click(sr.get_center()))
	h.action.disconnect(on_action)
	check(picks == ["prow", "eng"], "%s: PROW and ENG can be clicked on the H6-B silhouette, but destroyed MID cannot (%s)" % [tag, str(picks)])
	check(tc.call_bracket.grow(1.0).encloses(tc.section_rects.eng) and tc.crit_badge.has_area() and tc.items.any(func(it): return it.role == "called_mod" and it.col == GS.MAP_EMBER)
		and not tc.call_bracket.has_point(tc.section_rects.prow.get_center()), "%s: ENG is marked as selected, by its brackets and the crit under it" % tag)
	if tag == "1152x1024":
		var scale: float = tc.k
		tc.set_scale_k(1.3)
		var scaled_words := " ".join(tc.items.map(func(it): return str(it.t)))
		check(tc.hits.any(func(x): return str(x.arg) == "eng" and str(x.tip).contains("12 of 22 hull")) and "+15% crit" in scaled_words,
			"%s: Larger keeps the called section HP and crit whole" % tag)
		tc.set_scale_k(scale)
	h.unpin_target()
	h.set_target(target())
	h.ledger.ensure_layout()
	check(not h.is_target_pinned(), "%s: unpinned target clears the H6-B card" % tag)


func _check_hit_feedback(ledger, act: String) -> void:
	var hits: Array = ledger.hits.filter(func(hit): return hit.act == act)
	if hits.is_empty() or not ledger.has_method("_hit_fill"):
		check(false, "D4: %s has a hover fill and a brighter pressed fill" % act)
		return
	var hit: Dictionary = hits[0]
	var point := Rect2(hit.r).get_center()
	ledger._gui_input(_motion(point))
	var hover: Color = ledger._hit_fill(hit)
	var press := _click(point)
	ledger._gui_input(press)
	var pressed: Color = ledger._hit_fill(hit)
	press.pressed = false
	ledger._gui_input(press)
	check(hover.a > 0.0 and pressed.get_luminance() * pressed.a > hover.get_luminance() * hover.a
		and ledger._hit_fill(hit) == hover and ledger.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND,
		"D4: %s has a hover fill and a brighter pressed fill" % act)


func _camera_clear(h, tag: String) -> void:
	var cam := Rig.new()
	root.add_child(cam)
	cam.current = true
	cam.focus(Vector3.ZERO, 170.0)
	await process_frame
	await process_frame
	var shelf: Rect2 = h.ledger.sheet_r
	# Bound a 28-world-unit hull around the focus at the played camera.
	var clear := not shelf.has_point(cam.unproject_position(Vector3.ZERO))
	for x in [-14, 14]:
		for y in [-14, 14]:
			for z in [-14, 14]:
				clear = clear and cam.unproject_position(Vector3(x, y, z)).y < shelf.position.y
	check(clear, "%s: the shelf clears a selected hull at the default camera" % tag)
	cam.queue_free()


func _motion(p: Vector2) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.position = p
	return e


func _click(p: Vector2) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.position = p
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	return e


# Issue 4128 (#007 & #003): verify real ship & boss names ("Obsidian Brand", "The First Claim") never truncate
# into "..." at Normal (1.0) or Larger (1.3) across the fleet strip's hovers, the old ship card (H8-1 & H8-5) and fleet rail, docked target card,
# enemy actor card, and full floating ShipPlate, and zero duplicate section_tile blocks exist.
func _check_no_name_truncation_4128() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await process_frame
	var h := HUD.new()
	root.add_child(h)
	await process_frame
	for sc in [1.0, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await process_frame
		for nm in ["Obsidian Brand", "The First Claim"]:
			var tag := "4128 names k=%.1f '%s'" % [sc, nm]
			var s := ship(nm, "Vigil-class cruiser", weapons(), orders(), "")
			s["sections"] = [
				{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 30, "max": 30},
				{"label": "MID", "fraction": 0.65, "lost": false, "hp": 26, "max": 40},
				{"label": "ENG", "fraction": 0.0, "lost": true, "hp": 0, "max": 25},
			]
			var rlist := [
				{"id": "p0", "name": "Obsidian Brand", "cls": "Cruiser", "code": "V15_37", "hp": 135, "maxHp": 135, "shMax": 80, "shp": 73,
					"status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0},
				{"id": "p1", "name": "The First Claim", "cls": "Battleship", "code": "V17_37", "hp": 180, "maxHp": 180, "shMax": 90, "shp": 90,
					"status": "Ready", "sel": false, "done": false, "flag": false, "new": false, "danger": 1},
			]
			feed(h, {"ship": s, "rows": rlist})
			for row: Dictionary in rlist:
				var tip := str(_tile(h.ledger, row.id).tip)
				check(_names(tip, row.name), "%s: the tile's hover gives %s whole (%s)" % [tag, row.name, tip.left(60)])
			h.ledger.range_deck = false   # the old deck, until D6
			for collapsed in [false, true]:
				h.set_deck_collapsed(collapsed)
				feed(h, {"ship": s, "rows": rlist})
				h.ledger.ensure_layout()
				var ship_names: Array = h.ledger.items.filter(func(it): return str(it.role) == "name" and h.ledger.ship_r.grow(1.0).encloses(h.ledger.item_rect(it)))
				check(ship_names.size() == 1 and str(ship_names[0].t).to_lower() == nm.to_lower() and not str(ship_names[0].t).ends_with("..."),
					"%s (%s): ship card displays full name without truncation (%s)" % [tag, "H8-5" if collapsed else "H8-1", str(ship_names[0].t) if not ship_names.is_empty() else "none"])
				check(not h.ledger.marks.any(func(m): return str(m.get("k", "")) == "section_tile"),
					"%s (%s): merged silhouette has zero duplicate section_tile marks" % [tag, "H8-5" if collapsed else "H8-1"])
			h.set_deck_collapsed(false)
			var rail_words := PackedStringArray()
			for it in h.ledger.items:
				if h.ledger.rail_r.grow(1.0).encloses(h.ledger.item_rect(it)):
					rail_words.append(str(it.t))
			check(rail_words.has("Obsidian Brand") and rail_words.has("The First Claim"),
				"%s: the old fleet rail displays Obsidian Brand and The First Claim whole (%s)" % [tag, ", ".join(rail_words)])
			h.ledger.range_deck = true
			var pt := target(nm)
			pt["id"] = "e0"
			pt["side"] = "enemy"
			pt["hunter"] = false
			h.pin_target(pt, Vector2(960, 420))
			var tc_names: Array = h.target_card.items.filter(func(it): return str(it.role) == "name")
			check(tc_names.size() == 1 and str(tc_names[0].t).to_lower() == nm.to_lower() and not str(tc_names[0].t).ends_with("..."),
				"%s: docked target card displays full name (%s)" % [tag, str(tc_names[0].t) if not tc_names.is_empty() else "none"])
			h.unpin_target()
			feed(h, {"turn": "Enemy turn", "card": {}, "target": {}, "cmd": false, "phase_kind": "enemy",
				"actor": {"id": "e1", "name": nm, "cls": "Flagship", "weapons": PackedStringArray(["Heavy Lance"]), "firing": ""},
				"phase_text": "ENEMY TURN", "phase_p": 0.4})
			h.ledger.ensure_layout()
			var enemy_heads: Array = h.ledger.items.filter(func(it): return str(it.role) == "enemy_actor_heading")
			check(enemy_heads.size() == 1 and str(enemy_heads[0].t).contains(nm) and not str(enemy_heads[0].t).ends_with("..."),
				"%s: enemy actor heading displays full name (%s)" % [tag, str(enemy_heads[0].t) if not enemy_heads.is_empty() else "none"])
			var plate := ShipPlate.new()
			root.add_child(plate)
			var no_secs: Array[Dictionary] = []
			plate.present({"name": nm, "friend": false, "disabled": false, "crippled": false, "spent": false,
				"shield": 80.0, "shield_max": 80.0, "generator_lost": false, "hunter": false, "hull_fraction": 1.0,
				"up": false, "sections": no_secs, "odds": -1}, true, 170.0, sc)
			var count_w := plate._num.get_string_size("80 / 80", HORIZONTAL_ALIGNMENT_LEFT, -1, plate._fs(17)).x
			var avail_w := plate.size.x - plate._px(12) - count_w - plate._px(8)
			var need_w := plate._medium.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, plate._fs(19)).x
			check(need_w <= avail_w + 1.0, "%s: full ShipPlate fits name beside shield count (%.0f <= %.0f)" % [tag, need_w, avail_w])
			plate.queue_free()
	UiScale.set_player(1.0)
	h.queue_free()
	await process_frame
