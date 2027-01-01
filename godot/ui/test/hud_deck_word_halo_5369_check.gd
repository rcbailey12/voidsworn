extends SceneTree
# Issue 5369 (Cold QA #6 / Tech #7): verify Battle HUD's dark halo layer behind ledger's
# unbacked board-floating right-deck labels ("ROUND N", "N / M to act", "Turn", "Fire",
# "Brace", "Command") lifts bright-cloud contrast from CR 1.86-2.80:1 to > 4.5:1 without
# disturbing ledger z-order, click pass-through, or cinematic/letterbox hiding.

const GUARD := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")

const ASHFALL_CLOUD_Y195 := Color("#c3c3c3")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "hud_deck_word_halo_5369_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)


static func _lum(c: Color) -> float:
	var rf := c.r / 12.92 if c.r <= 0.04045 else pow((c.r + 0.055) / 1.055, 2.4)
	var gf := c.g / 12.92 if c.g <= 0.04045 else pow((c.g + 0.055) / 1.055, 2.4)
	var bf := c.b / 12.92 if c.b <= 0.04045 else pow((c.b + 0.055) / 1.055, 2.4)
	return 0.2126 * rf + 0.7152 * gf + 0.0722 * bf


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _composite(fg: Color, alpha: float, bg: Color) -> Color:
	return Color(
		fg.r * alpha + bg.r * (1.0 - alpha),
		fg.g * alpha + bg.g * (1.0 - alpha),
		fg.b * alpha + bg.b * (1.0 - alpha),
		1.0
	)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var h := HUD.new()
	root.add_child(h)
	await process_frame
	await process_frame

	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 4, "heat": 2, "heat_tip": "Heat 2 of 9."})
	h.set_command("Fire for effect", true, true, false, "All ships +15% aim this round.")
	h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_roster([
		{"id": "p0", "name": "Unyielding Oath", "cls": "Cruiser", "code": "V15_37", "hp": 120, "maxHp": 120, "shMax": 60, "shp": 60, "status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0},
		{"id": "p1", "name": "Unpaid Debt", "cls": "Picket", "code": "V14_23", "hp": 80, "maxHp": 80, "shMax": 40, "shp": 40, "status": "Ready", "sel": false, "done": false, "flag": false, "new": false, "danger": 0},
		{"id": "p2", "name": "Iron Dusk", "cls": "Picket", "code": "V14_23", "hp": 80, "maxHp": 80, "shMax": 40, "shp": 40, "status": "Ready", "sel": false, "done": false, "flag": false, "new": false, "danger": 0},
	])
	h.set_panel({
		"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "side": "player", "flag": true,
		"hp": 120, "maxHp": 120, "sh": [15, 15, 15, 15], "shMax": 60, "shp": 60, "code": "V15_37",
		"stats": "Hull 120/120   Armor 20%   Evasion 10", "captain": "Captain Ilsa Marr",
		"move": [0, 4], "arm": 20, "turns": 1, "tag": "UP", "danger": 0, "flags": "",
		"weapons": Deck.with_specs([
			{"i": 0, "name": "Sear battery", "arc": "P", "kind": "battery", "range": 5, "distance": 4, "hit": 82, "ready": true, "dmg": 14, "cost": "free", "desc": "Port flank"},
		]),
		"orders": [
			{"text": "Brace (B)", "act": "brace", "on": true, "tip": "Brace."},
			{"text": "Concentrated fire", "act": "ability", "ability": "focus", "on": true, "tip": "Ability."},
			{"text": "Turn left (Q)", "act": "rotl", "on": true},
			{"text": "Turn right (E)", "act": "rotr", "on": true},
		],
	})
	h.set_card({
		"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "flag": true, "tag": "UP", "more": "2 more ready",
		"steps": [], "hint": "Pick a move hex or target.", "say": "",
		"buttons": [
			{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true},
			{"text": "End ship (Space)", "act": "end", "on": true, "big": true},
		],
		"aim": false,
	})
	h.set_phase("player", "", -1.0, {})
	await process_frame
	await process_frame

	# 1. DeckWordHalo node exists directly beneath ledger and ignores pointer input.
	var halo_node: Control = h._deck_word_halo
	_check(halo_node != null and is_instance_valid(halo_node), "DeckWordHalo node is mounted in HUD root")
	if halo_node != null:
		_check(halo_node.get_parent() == h.root and halo_node.get_index() < h.ledger.get_index(),
			"DeckWordHalo draws directly behind ledger (%d < %d)" % [halo_node.get_index(), h.ledger.get_index()])
		_check(halo_node.mouse_filter == Control.MOUSE_FILTER_IGNORE and halo_node.focus_mode == Control.FOCUS_NONE,
			"DeckWordHalo passes clicks and focus through cleanly")

	# 2. Every unbacked right-deck label (ROUND, to act, Turn, Fire, Brace, Command) is enclosed by a halo rect.
	var rects: Array[Rect2] = h.deck_word_halo_rects()
	_check(h._deck_word_halo_rects == rects,
		"DeckWordHalo cached rects stay synced via _sync_deck_word_halo without draw-time recompute")
	var seen_labels := {}
	var uncovered := PackedStringArray()
	for it_v in h.ledger.items:
		var it: Dictionary = it_v
		var role := str(it.get("role", ""))
		if not bool(it.get("edge", false)) or not HUD.DECK_WORD_HALO_ROLES.has(role):
			continue
		var txt := str(it.get("t", ""))
		seen_labels[txt] = role
		var ir: Rect2 = h.ledger.item_rect(it)
		var covered := false
		for hr: Rect2 in rects:
			if hr.encloses(ir):
				covered = true
				break
		if not covered:
			uncovered.append("%s (%s)" % [txt, role])
	_check(rects.size() >= 5 and uncovered.is_empty(),
		"all %d unbacked right-deck labels are backed by DeckWordHalo rects (uncovered=%s)" % [seen_labels.size(), str(uncovered)])
	for expected_prefix in ["ROUND ", "to act", "Turn", "Fire", "Brace", "Command"]:
		var matched := false
		for lbl in seen_labels.keys():
			if str(lbl).contains(expected_prefix):
				matched = true
				break
		_check(matched, "backed right-deck labels include '%s' (seen=%s)" % [expected_prefix, str(seen_labels.keys())])

	# 3. WCAG contrast over bright Ashfall cloud (Y=195, #c3c3c3) exceeds 4.5:1 for both GS.TEXT and GS.TEXT2.
	var backed_cloud := _composite(GS.HALO, HUD.DECK_WORD_HALO_A, ASHFALL_CLOUD_Y195)
	var cr_text := _contrast(GS.TEXT, backed_cloud)
	var cr_text2 := _contrast(GS.TEXT2, backed_cloud)
	_check(cr_text >= 4.5 and cr_text2 >= 4.5,
		"backed halo over AshfallCloud_Y195 achieves > 4.5:1 contrast (TEXT=%.2f:1, TEXT2=%.2f:1)" % [cr_text, cr_text2])

	# 4. Cinematic mode and letterbox hide the halo cleanly alongside ledger.
	h.set_cinematic_mode(true)
	await process_frame
	_check(h.deck_word_halo_rects().is_empty() and is_equal_approx(halo_node.modulate.a, 0.0),
		"DeckWordHalo hides cleanly in cinematic mode")
	h.set_cinematic_mode(false)
	await process_frame
	_check(not h.deck_word_halo_rects().is_empty() and is_equal_approx(halo_node.modulate.a, 1.0),
		"DeckWordHalo restores cleanly after leaving cinematic mode")

	h.letterbox(true)
	await process_frame
	_check(h.deck_word_halo_rects().is_empty() and is_equal_approx(halo_node.modulate.a, 0.0),
		"DeckWordHalo hides cleanly during cut-in letterbox")
	h.letterbox(false)
	await process_frame
	_check(not h.deck_word_halo_rects().is_empty(),
		"DeckWordHalo restores cleanly after cut-in letterbox")

	h.queue_free()
	await process_frame
	print("hud_deck_word_halo_5369_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
