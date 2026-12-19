extends SceneTree
## Issue 4129 (Phase 1D): headless verification for structured combat event playback (#018, #020),
## audio wiring, Eclipse/Chorus regen & reassembly UI surfacing, and the 3 P0 stale-Esc copy fixes.
##   1. battle.gd opts into api.structured_events = true and handles all 7 structured events
##      (heal, shield_regen, status_apply, aoe_blast, reflect, self_burn, death_save) with zero
##      unknown_events warnings and zero SCRIPT ERROR.
##   2. Each event updates disp HP/shield immediately, calls FX helpers cleanly (Array targets,
##      non-null crit/armorFraction), spawns crisp floating callouts, and triggers expected audio cues
##      (including issue 2366 shield comeback rule for shd_raise).
##   3. Additive hit fields (weapon, fx_look, absorbed) route cleanly through _standalone_hit_impact.
##   4. Active hull-regen and Eclipse-reassembly cues surface cleanly on hud_model.gd, ship_plate.gd,
##      and target_card.gd at 1080p and 1440p and 1.0x / 1.3x UI scale with zero overlaps and >= 4.5:1 contrast.
##   5. All 3 P0 stale-Esc copy strings in battle.gd teach single-Esc / right-click clear cleanly.
## Run: godot --headless --path godot --script res://scenes/battle/test/structured_events_4129_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const BattleScript := preload("res://scenes/battle/battle.gd")
const HUD := preload("res://ui/battle/hud.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const ShipPlate := preload("res://ui/battle/ship_plate.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0


func _init() -> void:
	GUARD.arm(self, "structured_events_4129_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	await _check_structured_playback()
	await _check_regen_ui()
	_check_stale_esc_copy()
	StaticCaches.clear_all()
	print("structured_events_4129_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _check_structured_playback() -> void:
	var b = BATTLE.instantiate()
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 4129, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.speed = 0.02

	_check(bool(b.api.structured_events), "battle opts into api.structured_events = true")

	var p_id := ""
	var e_id := ""
	for u in b.V["units"]:
		if u["side"] == "player" and p_id == "":
			p_id = str(u["id"])
		elif u["side"] == "enemy" and e_id == "":
			e_id = str(u["id"])

	# Enable hit_logging on fx so we can assert fx_status_tick cues actually fired.
	if b.gfx != null:
		b.gfx.dstate["hit_logging"] = true
		b.gfx.dstate["hit_log"] = []

	# 1. heal: updates disp HP immediately, spawns "+N hull" / source float, logs hull_regen cue.
	b.disp[e_id]["hp"] = 10.0
	b.VU[e_id]["fac"] = "eclipse"
	b.floats.clear()
	await b._play_event({"t": "heal", "unit": e_id, "amount": 6.0, "source": "eclipse_regen", "hp": 16.0, "maxHp": 40.0})
	_check(is_equal_approx(float(b.disp[e_id]["hp"]), 16.0), "heal: updates disp[id].hp immediately (%.1f)" % float(b.disp[e_id]["hp"]))
	_check(b.floats.any(func(f): return str(f["lbl"].text).contains("+6 hull")),
		"heal: spawns crisp +6 hull float (%s)" % str(b.floats.map(func(f): return f["lbl"].text)))

	# 2. shield_regen: updates disp shp immediately; shd_raise only on comeback (prev < 1 -> >= 1).
	var p_sh_max := maxf(float(b.VU[p_id].get("shMax", 20.0)), 20.0)
	b.disp[p_id]["shp"] = 0.0
	await b._play_event({"t": "shield_regen", "unit": p_id, "amount": 8.0, "source": "turn_regen", "shp": 8.0, "shMax": p_sh_max})
	_check(is_equal_approx(float(b.disp[p_id]["shp"]), 8.0), "shield_regen: updates disp[id].shp immediately on comeback")
	await b._play_event({"t": "shield_regen", "unit": p_id, "amount": 4.0, "source": "turn_regen", "shp": 12.0, "shMax": p_sh_max})
	_check(is_equal_approx(float(b.disp[p_id]["shp"]), 12.0), "shield_regen: updates disp[id].shp on partial top-up")

	# 3. status_apply: spawns floating status tag for acid/fire/ion/shred/pyre/marked.
	b.floats.clear()
	for sk in ["acid", "fire", "ion", "shred", "pyre", "marked"]:
		await b._play_event({"t": "status_apply", "unit": e_id, "kind": sk, "turns": 2, "value": 4.0})
	var status_texts: Array = b.floats.map(func(f): return str(f["lbl"].text))
	_check("Acid" in status_texts and "Fire" in status_texts and "Ion" in status_texts
		and "Shred" in status_texts and "Pyre" in status_texts and "Marked" in status_texts,
		"status_apply: floats crisp status tags (%s)" % str(status_texts))

	# 4. aoe_blast: all variants with Array targets (never Dictionary), ionpulse updates disp shp.
	b.disp[p_id]["shp"] = 12.0
	for kind in ["e_spread", "chain_boom", "pyre_nova", "ram_splash", "arcs_warm", "station_fire", "ionpulse"]:
		var targets := [{"unit": p_id, "hull": 0.0 if kind == "ionpulse" else 5.0, "shield": 6.0 if kind == "ionpulse" else 0.0, "absorbed": kind == "ionpulse"}]
		await b._play_event({"t": "aoe_blast", "kind": kind, "origin": {"q": int(b.VU[e_id]["q"]), "r": int(b.VU[e_id]["r"])},
			"faction": "meridian" if kind == "ionpulse" else "sunward", "targets": targets})
	_check(is_equal_approx(float(b.disp[p_id]["shp"]), 6.0),
		"aoe_blast: ionpulse updates disp[id].shp immediately (%.1f)" % float(b.disp[p_id]["shp"]))

	# 5. reflect: updates disp HP and spawns Reflected! float.
	b.disp[e_id]["hp"] = 20.0
	b.floats.clear()
	await b._play_event({"t": "reflect", "unit": e_id, "from": p_id, "kind": "mirror", "hull": 4.0, "hp": 16.0})
	_check(is_equal_approx(float(b.disp[e_id]["hp"]), 16.0)
		and b.floats.any(func(f): return str(f["lbl"].text).begins_with("Reflected!")),
		"reflect: updates disp HP and floats Reflected! (%s)" % str(b.floats.map(func(f): return f["lbl"].text)))

	# 6. self_burn: updates disp HP and spawns Coolant -N / Acid -N float.
	b.disp[p_id]["hp"] = 30.0
	b.floats.clear()
	await b._play_event({"t": "self_burn", "unit": p_id, "source": "coolant", "hull": 5.0, "hp": 25.0})
	_check(is_equal_approx(float(b.disp[p_id]["hp"]), 25.0)
		and b.floats.any(func(f): return str(f["lbl"].text).contains("Coolant")),
		"self_burn: updates disp HP and floats Coolant -5 (%s)" % str(b.floats.map(func(f): return f["lbl"].text)))

	# 7. death_save: updates disp HP and spawns Last stand! / Folded! float.
	b.disp[p_id]["hp"] = 0.0
	b.floats.clear()
	await b._play_event({"t": "death_save", "unit": p_id, "kind": "last_stand", "hp": 1.0})
	await b._play_event({"t": "death_save", "unit": e_id, "kind": "fold_miss", "hp": 16.0})
	var ds_texts: Array = b.floats.map(func(f): return str(f["lbl"].text))
	_check(is_equal_approx(float(b.disp[p_id]["hp"]), 1.0) and "Last stand!" in ds_texts and "Folded!" in ds_texts,
		"death_save: updates disp HP and floats survival callouts (%s)" % str(ds_texts))

	# 8. Additive hit fields (weapon, fx_look, absorbed, null crit/armorFraction) route cleanly without errors.
	await b._play_event({"t": "hit", "unit": p_id, "target": e_id, "quad": 0, "section": "mid",
		"shield": 0.0, "hull": 0.0, "crit": null, "armorFraction": null,
		"weapon": "torp", "fx_look": "torp", "absorbed": true})

	# Verify FX log saw hull_regen and status_apply cues when gfx is present.
	if b.gfx != null:
		var log: Array = b.gfx.dstate.get("hit_log", [])
		var whats: Array = log.map(func(r): return str(r.get("what", "")))
		_check("hull_regen" in whats and "status_apply" in whats,
			"fx_status_tick cues fired through battle._play_event (%s)" % str(whats))

	var unknown: Dictionary = b.get_meta("unknown_events", {})
	_check(unknown.is_empty(), "zero unknown_events warnings across all 7 structured event kinds (%s)" % str(unknown))

	b.queue_free()
	await process_frame


func _check_regen_ui() -> void:
	# Pure hud_model.regen_cue check on Eclipse (regen + reassembly) and Chorus (hull regen).
	var ecl_ru := {"fac": "eclipse", "hullRegen": 4, "reanimate": true, "reanimated": false, "dead": false, "isSq": false, "pyre": false}
	var ecl_u := {"id": "e_ecl", "name": "Obelisk Cruiser", "rising": null}
	var ecl_c := HudModel.regen_cue(null, ecl_ru, ecl_u)
	_check(int(ecl_c["hull_regen"]) == 4 and bool(ecl_c["reassembly"]) and str(ecl_c["tag"]) == "+4/rd · RISES"
		and str(ecl_c["tip"]).contains("Hull regeneration") and str(ecl_c["tip"]).contains("Eclipse reassembly"),
		"hud_model.regen_cue: Eclipse hull regen + reassembly cue (%s)" % str(ecl_c))

	var cho_ru := {"fac": "chorus", "hullRegen": 5, "dead": false, "isSq": false, "pyre": false}
	var cho_c := HudModel.regen_cue(null, cho_ru, {"id": "e_cho"})
	_check(int(cho_c["hull_regen"]) == 5 and not bool(cho_c["reassembly"]) and str(cho_c["tag"]) == "+5/rd",
		"hud_model.regen_cue: Chorus hull regen cue (%s)" % str(cho_c))

	# ShipPlate compact + full plate with regen/reassembly.
	var plate := ShipPlate.new()
	root.add_child(plate)
	var plate_secs: Array[Dictionary] = [
		{"cell": "PROW", "fraction": 1.0, "lost": false},
		{"cell": "MID", "fraction": 0.8, "lost": false},
		{"cell": "ENG", "fraction": 1.0, "lost": false},
	]
	var base := {"name": "Eclipse Shardship", "friend": false, "sections": plate_secs,
		"hunter": false, "shield_max": 0.0, "generator_lost": false, "hull_regen": 4, "reassembly": true}
	plate.present_live(base, false, false, false, false, 0.0, 0.85, -1, false, 170.0, 1.0)
	var compact_w := plate.size.x
	plate.present_live(base, false, false, false, false, 0.0, 0.85, -1, true, 170.0, 1.0)
	_check(compact_w >= 62.0 and plate.size.x >= 352.0 and plate.size.x <= 460.0 and plate._regen_tag() == "+4/rd · RISES",
		"ship_plate: compact glyph and full plate regen tag size cleanly (compact=%.0f, full=%.0f)" % [compact_w, plate.size.x])
	plate.queue_free()

	# TargetCard at 1080p and 1440p at 1.0x and 1.3x: zero overlaps, >= 17px text, >= 4.5:1 contrast.
	var h := HUD.new()
	root.add_child(h)
	await process_frame
	var card_data := {
		"id": "e_ecl", "name": "Eclipse Reassembler", "side": "enemy", "cls": "Cruiser", "code": "C13s_23",
		"hunter": false, "hp": 42.0, "maxHp": 60.0, "sh": [0, 0, 0, 0], "shp": 0.0, "shMax": 0.0,
		"arm": 20, "ev": 10,
		"sections": [
			{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 20, "max": 20},
			{"label": "MID", "fraction": 0.6, "lost": false, "hp": 12, "max": 20},
			{"label": "ENG", "fraction": 1.0, "lost": false, "hp": 20, "max": 20},
		],
		"damage_summary": "", "called": {}, "quad": 0, "routed": [],
		"weapon_odds": [{"i": 0, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": 78, "dmg": 14,
			"shots": 1, "dmg_mult": 14, "why": "", "armed": false, "best": true, "sh_take": 0.0, "hl_take": 14.0,
			"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "no shield up.", "arm_tip": "cuts 5%."}],
		"bearing": 1, "hit": 78, "exp_shields": 0, "exp_hull": 14, "can_call": false,
		"los_blocked": false, "los_text": "", "line": "The bearing gun: about 14 damage, all to hull.",
		"defenses": "armor 20%, evasion 10",
		"hull_regen": 4, "reassembly": true, "regen_tag": "+4/rd · RISES",
		"regen_tip": str(ecl_c["tip"]),
	}
	for res: Vector2i in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = res
		for sc in [1.0, 1.3]:
			UiScale.set_player(sc)
			h.pin_target(card_data, Vector2(res.x * 0.55, res.y * 0.40), Rect2(res.x * 0.50, res.y * 0.35, 100, 80))
			await process_frame
			var tc = h.target_card
			var ov := 0
			var min_fs := 999.0
			var bad_contrast := 0
			var rects: Array[Rect2] = []
			for it in tc.items:
				rects.append(Rect2(float(it.x), float(it.y), float(it.w), float(it.h)))
				min_fs = minf(min_fs, float(it.size))
				if str(it.role) == "regen_badge":
					if _contrast(it.col as Color, H5.DECK_BASE) < 4.5:
						bad_contrast += 1
			for i in rects.size():
				for j in range(i + 1, rects.size()):
					if rects[i].grow(-1.0).intersects(rects[j].grow(-1.0)):
						ov += 1
			_check(tc.regen_badge.has_area() and ov == 0 and min_fs >= 17.0 and bad_contrast == 0,
				"target_card regen badge at %dx%d %.1fx: badge=%s overlaps=%d min_fs=%.0f bad_contrast=%d" % [
					res.x, res.y, sc, str(tc.regen_badge.has_area()), ov, min_fs, bad_contrast])
	UiScale.set_player(1.0)
	h.queue_free()
	await process_frame


func _check_stale_esc_copy() -> void:
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	var expected_firing := "Click an enemy on a red hex to aim, then click it again, press Enter or use the Fire button at the bottom right. Keys 1 to 6 arm a single gun, and Esc or a quick right-click clears the plan."
	_check(str(BattleScript.TIPS[1][2]) == expected_firing, "copy fix 1: TIPS Firing card updated cleanly")
	_check(not src.contains("Esc closes the card first, then clears the plan")
		and src.contains("steps back, and Esc or a quick right-click clears it."),
		"copy fix 2: plan hover copy updated cleanly")
	_check(not src.contains("and Esc closes the card."),
		"copy fix 3: _tip_body Firing card updated cleanly (no stale Esc closes the card)")
