extends SceneTree
## Issue 4077 (pre-Playtest-5 UI craft pass): headless check for the battle HUD polish folded in from PR 4079's review.
##   1. One rounding rule for font sizes (Ledger.font_px): the deck's and the card's commit labels are measured at the size
##      they are drawn, in whole pixels, and always end a gap short of their Enter keycap at UI scales 0.6 to 2.2.
##   2. Hover verbs: a closed card on an aimed ship reads "Click to reopen"; a picked wing reads "Click to strike" on an
##      enemy and "Click to guard" on your own ship.
##   3. Live battle.tscn: closing an aimed ship's card keeps the aim and the hover says Reopen; the click reopens the card
##      with no rules change. An armed ram (X with the pointer still) drops the H6-B readout at once, so no stale click verb
##      stays on screen. A picked wing hides the card's Fire button, and a card Fire press that names a ship which is no
##      longer pinned and aimed commits nothing (Artoo on PR 4079); the right ship's press still fires.
## Run: godot --headless --path godot --script res://ui/battle/test/ui_craft_4077_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const LABELS := ["FIRE", "FIRE 2 GUNS", "FIRE 12 GUNS", "MOVE AND FIRE", "TURN AND FIRE", "BURN AND FIRE", "MOVE HERE",
	"FIRE THE OATH LANCE", "FIRE THE HEAVY PLASMA SIEGE LANCE MARK TWO"]

var fails := 0


func _init() -> void:
	Guard.arm(self, "ui_craft_4077_check")
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _frames(n := 3) -> void:
	for _i in n:
		await process_frame


static func _rect(it: Dictionary) -> Rect2:
	return Rect2(float(it.x), float(it.y), float(it.w), float(it.h))


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await process_frame
	check(TargetCard.click_phrase("Reopen") == "Click to reopen" and TargetCard.click_phrase("Strike") == "Click to strike"
		and TargetCard.click_phrase("Guard") == "Click to guard",
		"hover: reopen, strike and guard read as the click's action")
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	_check_rounding(h)
	await _check_card_keycap(h)
	UiScale.set_player(1.0)
	h.queue_free()
	await _frames(2)
	await _check_live()
	StaticCaches.clear_all()
	print("%s: issue 4077 UI craft check: %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- 1. one rounding rule, whole-pixel fits

func _check_rounding(h) -> void:
	var agree := true
	var fits_ok := true
	var worst := ""
	var font: Font = h.ledger.f_name
	for ki in range(60, 221):
		var kk := ki / 100.0
		for fs in [17.0, 18.0, 19.0, 21.0, 22.0, 24.0, 28.0]:
			if Ledger.font_px(fs, kk) != int(roundf(fs * kk)):
				agree = false
		for label in LABELS:
			for room in [120.0, 180.5, 233.4, 260.0, 311.7, 400.0]:
				var rk := roundf(room * kk)
				var fit: Dictionary = Ledger.fit_action(label, rk, font, kk)
				# a size above the floor is a fit fit_action found; at the floor it may be the fallback the caller trims
				if str(fit.t) == label and float(fit.fs) > Ledger.ACTION_FS_MIN:
					var w := ceilf(font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, Ledger.font_px(float(fit.fs), kk)).x)
					if w > floorf(rk):
						fits_ok = false
						worst = "(%s at k=%.2f room %.0f: %.0f px)" % [label, kk, rk, w]
	check(agree, "rounding: font_px matches the drawn size at every scale from 0.6 to 2.2")
	check(fits_ok, "rounding: every label fit_action accepts measures inside its room in whole pixels %s" % worst)


# The target card's Fire button at Normal (1.0), Larger (1.3) and the scale ends: the verb ends a gap short of the keycap.
func _check_card_keycap(h) -> void:
	var tc = h.target_card
	var worst := 99999.0
	var tag := ""
	for kk in [0.6, 0.9, 1.0, 1.17, 1.3, 1.6, 2.2]:
		tc.set_scale_k(kk)
		for label in ["Fire", "Fire 2 guns", "Move and fire", "Burn and fire", "Fire the Heavy Plasma Siege Lance Mark Two"]:
			tc.set_pinned_ship(_card({"verb": label, "tip": label + " (Enter)"}), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
			await _frames(1)
			var verb: Array = tc.items.filter(func(it): return str(it.role) == "fire")
			if verb.is_empty() or not tc.fire_key_rect.has_area():
				worst = -1.0
				tag = "%s at k=%.2f: no Fire button" % [label, kk]
				continue
			var gap: float = tc.fire_key_rect.position.x - _rect(verb[0]).end.x
			if gap < worst:
				worst = gap
				tag = "%s at k=%.2f" % [label, kk]
	tc.set_scale_k(1.0)
	check(worst >= 1.0, "card: the Fire verb never touches its Enter keycap (closest %.1f px, %s)" % [worst, tag])


func _card(fire: Dictionary) -> Dictionary:
	return {"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "cls": "Raider", "code": "C13s_23", "hunter": false,
		"hp": 26.0, "maxHp": 26.0, "sh": [9, 4, 2, 4], "shp": 9.0, "shMax": 9.0, "arm": 20, "ev": 10,
		"sections": [{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 20, "max": 20},
			{"label": "MID", "fraction": 0.7, "lost": false, "hp": 21, "max": 30},
			{"label": "ENG", "fraction": 1.0, "lost": false, "hp": 18, "max": 18}],
		"damage_summary": "", "quad": 0, "routed": [], "called": {},
		"weapon_odds": [{"i": 0, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": 82, "dmg": 14, "shots": 1, "dmg_mult": 14,
			"why": "", "armed": false, "best": true, "sh_take": 6.0, "hl_take": 8.0,
			"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "60% passes it.", "arm_tip": "cuts 5% of each hull hit."}],
		"bearing": 1, "hit": 82, "exp_shields": 9, "exp_hull": 14, "can_call": false, "los_blocked": false, "los_text": "",
		"line": "", "defenses": "armour 20%", "returns": {}, "fire": fire}


# ---------------------------------------------------------------- 3. the live battle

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
	var foe: Dictionary = rules.caps("enemy")[0]
	rules.B["terrain"].clear()
	var dir: Array = rules.DIRS[int(shooter["facing"])]
	foe["q"] = int(shooter["q"]) + 3 * int(dir[0])
	foe["r"] = int(shooter["r"]) + 3 * int(dir[1])
	foe["hp"] = foe["maxHp"]
	b.V = b.api.view()
	b._index_view()
	b._sync(b.V)
	var sid := str(shooter["id"])
	var foe_id := str(foe["id"])
	b.select(sid, "roster")
	await _wait_idle(b, 10000)
	b.cam.t = b._pos(foe_id).lerp(b._pos(sid), 0.5)
	b.cam.r = 120.0
	b.cam.snap()
	await _wait_idle(b, 5000)
	var fq := int(foe["q"])
	var fr := int(foe["r"])

	# a. The armed ram drops a stale hover readout at once: hover the enemy dead ahead (its readout shows a click verb), press
	# X with the pointer still, and the readout and its verb go. Esc disarms it.
	b.hover = Vector2i(fq, fr)
	b._hover_uid = foe_id
	b._hud_set_hover_ship(b._hover_ship_info(foe_id), b._ship_screen_pos(foe_id), b._ship_keepout_box(foe_id))
	await _frames(1)
	var hover_before: Dictionary = b.hud.target_card.hover_data
	if not (b._ui(sid).get("ram") is Dictionary):
		print("NOTE: live ram: no ram is offered in this set-up; the readout drop is covered by the code path alone")
	else:
		check(not hover_before.is_empty() and str(hover_before.get("verb", "")) != "",
			"live ram: before X the hovered enemy's readout shows a click verb (%s)" % str(hover_before.get("verb", "")))
		b._ram_press()
		await _frames(1)
		check(b.mode == "ram" and b.hud.target_card.hover_data.is_empty() and not b.hud.target_card.hover_pill.visible
			and b._click_verb(foe_id) == "",
			"live ram: arming the ram with the pointer still drops the readout and its click verb")
		b._on_key(KEY_ESCAPE)
		await _wait_idle(b, 5000)
		check(b.mode == "", "live ram: Esc disarms the ram")

	# b. Aim, close the card with Esc (the aim stays), and the hover verb says Reopen; the click reopens with no rules change.
	var rules_before := JSON.stringify(b.api.view())
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	check(b._aimed(foe_id) and b._pinned_uid == foe_id and b.hud.target_card.fire_rect.has_area(),
		"live reopen: the first click aims and pins the card with its Fire button")
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)
	check(b._aimed(foe_id) and b._pinned_uid == "" and not b.hud.is_target_pinned(),
		"live reopen: Esc closes only the card and keeps the aim")
	var verb := str(b._hover_ship_info(foe_id).get("verb", ""))
	check(verb == "Reopen" and TargetCard.click_phrase(verb) == "Click to reopen",
		"live reopen: the closed aimed ship's hover says Click to reopen, never Pin (%s)" % verb)
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	check(b._pinned_uid == foe_id and b.hud.is_target_pinned() and b._aimed(foe_id) and b.hud.target_card.fire_rect.has_area()
		and str(b._hover_ship_info(foe_id).get("verb", "")) == "Fire" and JSON.stringify(b.api.view()) == rules_before,
		"live reopen: the click reopens the card with Fire ready and changes no rules state")

	# c. A picked wing: the hover verbs name the wing's order, the card loses its Fire button, and a stale card press that
	# names the ship commits nothing. (s1 has no player wing to click, so the pick is set the way _on_click sets it.)
	b.wing_sel = "wing_fixture"
	b._refresh_ui()
	await _frames(1)
	check(str(b._hover_ship_info(foe_id).get("verb", "")) == "Strike" and str(b._hover_ship_info(sid).get("verb", "")) == "Guard",
		"live wing: a picked wing's hover verbs say Strike on the enemy and Guard on your ship")
	check(not b.hud.target_card.fire_rect.has_area() and (b._fire_cta(foe_id) as Dictionary).is_empty(),
		"live wing: the pinned card drops its Fire button while the wing waits for an order")
	b._on_action("confirm", foe_id)
	await _wait_idle(b, 5000)
	check(JSON.stringify(b.api.view()) == rules_before and b._aimed(foe_id) and b.batches.is_empty(),
		"live wing: a card Fire press during the wing prompt commits nothing and keeps the aim")
	b.wing_sel = ""
	b._refresh_ui()
	await _frames(1)
	b._on_action("confirm", "not_the_pinned_ship")
	await _wait_idle(b, 5000)
	check(JSON.stringify(b.api.view()) == rules_before and b._aimed(foe_id),
		"live card: a Fire press naming a ship that is not the pinned one commits nothing")
	check(b.hud.target_card.fire_rect.has_area(), "live wing: with the wing order dropped the card's Fire button is back")
	b._on_action("confirm", foe_id)
	var saw_commit: bool = b.busy or not b.batches.is_empty() or JSON.stringify(b.api.view()) != rules_before
	await _wait_idle(b, 30000)
	check(saw_commit and JSON.stringify(b.api.view()) != rules_before and b.aims.is_empty(),
		"live card: the pinned aimed ship's own Fire press still fires the plan")
	b.free()
	await _frames(2)
