extends SceneTree
## Issue 3999 (Tier 3 UI Wave 2A, Battle HUD Option B): headless check for the battle HUD's consequence grammar.
##   1. The Tier 3 kit's Wave 2 primitives (t3_kit.gd): marks, warning shape, hatch, pin, forecast, brackets and threat
##      arcs draw at k 1 and 2, keep the shape and colour rules, and add no static (GPU-holding) state.
##   2. The spot's exposure: ghost_exposure counts each enemy once over a one- or two-hex footprint, matches the danger
##      counts, and is empty (never a made-up 0) when the threat map is not in.
##   3. The pinned H6-B card (docked bottom centre since issue 4269: wide with gun rows, or stacked): the outcome pill (Breaks shields / Destroys only when every gun is sure, else Likely or May), the shield
##      and hull meters with their pins, the per-gun traits, the return fire pill only when given (E3 pills, issue 4596),
##      the state-true hover verb; 17 px floor, 4.5:1 contrast and zero overlaps at 90%, 100% and 130%.
##   4. The H8 deck: the plan summary survives the H8-1 to H8-5 collapse, no cue row stands beside Confirm and its hover
##      says what firing costs (issue 4407); hovering a weapon row emits weapon_hover, never an action.
##   5. The world marks layer: threat arcs, the exposure tag and the acting enemy's brackets, under the ship plates.
##   6. The live battle (battle.tscn, scenario s1): the exposure matches _foot_danger and _danger_at, a hovered weapon row
##      shows its fan alone, RETURNS FIRE matches the rules read directly, the verb and the cue are true, the enemy-turn
##      bracket and cut-in guard hold, and none of it changes the rules state, the version or the RNG (RULEBOOK 9.9).
##   7. Hybrid (Arm B port 1): at 90%, 100%, 110%, 120% and 130% UI scale at 1080p, with the deck expanded (H8-1) and
##      collapsed (H8-5), the pinned card keeps its one seat on the deck's baseline (issue 4269) and camera framing counts it
##      as a cover, the hover readout keeps off the planned spot, and the exposure tag finds a spot clear of the deck, the
##      card, the readout and the acting enemy's brackets (or shows none).
##   8. Hybrid (Arm B port 2): the hovered gun's exact sector. Its bearings are the rules' arcs (and the wide ones under
##      Swivel Arc Mounts) every 0.25 degree, and its hex-edge outline holds every cell centre within 9 hexes exactly as the
##      rules' range and arc tests do, for one- and two-hex ships, fixed, wide and all-round arcs.
##   9. Issue 4407 in the live battle: the reinforcement and pursuit edges in the Terrain key and on hover, the saved overlay
##      switches, Cinematic view (U), the three Floating Combat Text modes, and nothing over the board once the fight is over.
## Run: godot --headless --path godot --script res://ui/battle/test/wave2a_hud_check.gd

const HUD := preload("res://ui/battle/hud.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const Battle := preload("res://scenes/battle/battle.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const Teaching := preload("res://ui/campaign/campaign_tips.gd")
const BL := preload("res://world/board_look.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const FORMS := ["BDB-2", "H8-1", "H8-5"]   # the deck the game uses, then both forms of the old one, which stays in the code until D6
const FIRE_COST := "Firing ends this ship's movement and can't be undone."

var fails := 0


class PreviewHUD extends HUD:
	var walls := []
	var icons := []
	var dashed_arcs := []

	func wave_tag_avoid() -> Array:
		return super() + walls

	func _draw_dashed_arc(ci: CanvasItem, from: Vector2, to: Vector2, col: Color) -> Vector2:
		var mid: Vector2 = super(ci, from, to, col)
		dashed_arcs.append([col, mid])
		return mid

	func _draw_blast_icon(ci: CanvasItem, center: Vector2, zone: String, col: Color) -> void:
		super(ci, center, zone, col)
		icons.append([zone, col, Rect2(center, Vector2.ZERO).grow(s(BLAST_ICON) * 0.5)])


func _init() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _frames(n := 3) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await process_frame
	_check_kit_rules()
	await _check_kit_draws()
	_check_forecast_math()
	_check_exposure_math()
	var h := PreviewHUD.new()
	root.add_child(h)
	await _frames(2)
	await _check_card(h)
	await _check_deck(h)
	await _check_tipcard_got_it(h)
	await _check_world_layer(h)
	await _check_exposure_figure_badge(h)
	await _check_overlap_scales(h)
	UiScale.set_player(1.0)
	h.queue_free()
	await _frames(2)
	await _check_live_battle()
	StaticCaches.clear_all()
	print("%s: Wave 2A battle HUD check: %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- 1. the kit

func _check_kit_rules() -> void:
	check(Kit.mark_colour(Kit.MARK_FULL) == Kit.colour(&"text") and Kit.mark_colour(Kit.MARK_PART) == Kit.colour(&"text_quiet")
		and Kit.mark_colour(Kit.MARK_STOP) == Kit.colour(&"danger"), "kit: a mark's colour repeats its shape (full text, reduced quiet, stopped danger)")
	for lv in [Kit.MARK_FULL, Kit.MARK_PART, Kit.MARK_STOP]:
		check(_contrast(Kit.mark_colour(lv), H5.DECK_BASE) >= 3.0, "kit: %s mark holds 3:1 on the deck (%.2f)" % [lv, _contrast(Kit.mark_colour(lv), H5.DECK_BASE)])
	check(Kit.MARK_SIZE >= 17.0 and Kit.WAVE_STROKE >= 2.0, "kit: marks fill the 17 px glyph box with the 2 px identity stroke")
	check(_contrast(Kit.colour(&"edge_lit"), Color("#0a0c10")) >= 3.0, "kit: the steel threat arc holds 3:1 on a dark board")
	var a := Vector2(200, 600)
	var b := Vector2(900, 600)
	var pts := Kit.threat_arc_points(a, b, 1.0)
	check(pts.size() >= 2 and pts[0].distance_to(a) >= Kit.ARC_INSET - 0.01 and pts[pts.size() - 1].distance_to(b) >= Kit.ARC_INSET - 0.01,
		"kit: a threat arc stops ARC_INSET short of both ends")
	check(pts[pts.size() >> 1].y < 600.0 and Kit.threat_arc_points(b, a, 1.0)[pts.size() >> 1].y < 600.0,
		"kit: a threat arc bows toward the top of the screen either way round")
	var pts2 := Kit.threat_arc_points(a, b, 2.0)
	check(pts2.size() >= 2 and pts2[0].distance_to(a) >= Kit.ARC_INSET * 2.0 - 0.01, "kit: the arc inset scales with k")
	check(Kit.threat_arc_points(a, a + Vector2(20, 0), 1.0).is_empty(), "kit: no arc between ends too close to draw")
	var src := FileAccess.get_file_as_string("res://ui/theme/t3_kit.gd")
	var wave := src.substr(src.find("Wave 2 consequence grammar"))
	check(wave.length() > 100 and not wave.contains("static var") and not wave.contains("draw_arc(") and not wave.contains("draw_circle("),
		"kit: the Wave 2 section keeps no static state and draws no circle or ring primitive (R570)")


var _drew := {}


func _check_kit_draws() -> void:
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(c)
	var hatch := H5.theme_tex("breach_hatch", 0.5, false)
	c.draw.connect(func() -> void:
		for kk in [1.0, 2.0]:
			var o: Vector2 = Vector2(40, 40) * kk
			for i in 3:
				Kit.draw_mark(c, o + Vector2(30 * i, 0) * kk, [Kit.MARK_FULL, Kit.MARK_PART, Kit.MARK_STOP][i], kk)
			Kit.draw_warn(c, o + Vector2(120, 0) * kk, kk)
			var bar := Rect2(o + Vector2(0, 40) * kk, Vector2(300, 10) * kk)
			Kit.draw_fill(c, Rect2(bar.position, Vector2(bar.size.x * 0.8, bar.size.y)), Kit.colour(&"hull"), kk)
			_drew["pin_x_%d" % int(kk)] = Kit.draw_forecast(c, bar, 0.8, 0.3, &"danger", kk, hatch)
			Kit.draw_forecast(c, Rect2(bar.position + Vector2(0, 30) * kk, bar.size), 1.0, 0.0, &"shield", kk)
			Kit.draw_brackets(c, Rect2(o + Vector2(0, 100) * kk, Vector2(120, 80) * kk), GS.TEXT, kk)
			_drew["mid_%d" % int(kk)] = Kit.draw_threat_arc(c, o + Vector2(0, 260) * kk, o + Vector2(500, 260) * kk, Kit.colour(&"edge_lit"), kk)
		_drew["done"] = true)
	c.queue_redraw()
	await _frames(3)
	check(bool(_drew.get("done", false)), "kit: every Wave 2 primitive draws at k 1 and k 2")
	check(is_equal_approx(float(_drew.get("pin_x_1", -1.0)), roundf(40.0 + 300.0 * 0.3)), "kit: draw_forecast puts the pin at the post-volley share")
	var mid: Vector2 = _drew.get("mid_1", Vector2.INF)
	check(mid.is_finite() and mid.y < 300.0, "kit: draw_threat_arc returns its bowed middle for the warning shape")
	c.queue_free()


# ---------------------------------------------------------------- 2. forecast and exposure math

func _row(hit: int, sh: float, hl: float) -> Dictionary:
	return {"ready_fire": true, "hit": hit, "sh_take": sh, "hl_take": hl}


func _check_forecast_math() -> void:
	var pd := {"bearing": 2, "hp": 26.0, "maxHp": 26.0, "shp": 9.0, "shMax": 9.0, "sh": [9, 6, 5, 6], "quad": 0, "shield_meets": TargetCard.EVERY_HIT,
		"weapon_odds": [_row(82, 6.0, 8.0), _row(68, 3.0, 6.0), {"ready_fire": false, "hit": -1}]}
	var f := TargetCard.forecast_for(pd)
	check(f.sh.after == 0.0 and f.sh.word == "EXPECTED" and not bool(f.sure), "forecast: a pool expected to empty says EXPECTED when a gun can miss, never BREAKS")
	check(f.hull.after == 12.0 and f.hull.word == "", "forecast: hull 26 after 14 expected ends at 12 with no word (every hit lands: about 19)")
	var sure := pd.duplicate(true)
	sure.weapon_odds = [_row(100, 8.0, 24.0), _row(100, 5.0, 20.0)]
	var fs := TargetCard.forecast_for(sure)
	check(bool(fs.sure) and fs.sh.word == "BREAKS" and fs.hull.word == "DESTROYED" and fs.hull.after == 0.0,
		"forecast: BREAKS and DESTROYED only when every bearing gun is sure to hit")
	sure.weapon_odds = [_row(100, 6.0, 18.0), _row(100, 3.0, 9.0)]
	fs = TargetCard.forecast_for(sure)
	check(bool(fs.sure) and fs.sh.after == 0.0 and fs.sh.word != "BREAKS" and fs.hull.after == 0.0 and fs.hull.word != "DESTROYED",
		"forecast: sure hits that a low damage roll leaves short promise neither (%s, %s)" % [fs.sh.word, fs.hull.word])
	sure.erase("sh")
	check(TargetCard.forecast_for(sure).sh.word == "POSSIBLE", "forecast: with no word on what each side catches, a break is only possible")
	var maybe := pd.duplicate(true)
	maybe.shp = 20.0
	maybe.shMax = 20.0
	maybe.weapon_odds = [_row(50, 12.0, 2.0)]
	var fm := TargetCard.forecast_for(maybe)
	check(fm.sh.after == 8.0 and fm.sh.word == "POSSIBLE", "forecast: POSSIBLE when the pool falls only if every shot lands (12 at 50%: 24 of 20)")
	var bare := {"bearing": 1, "hp": 40.0, "maxHp": 40.0, "shp": 0.0, "shMax": 0.0, "exp_shields": 0, "exp_hull": 16,
		"weapon_odds": [{"ready_fire": true, "hit": 92}]}
	var fb := TargetCard.forecast_for(bare)
	check(not fb.has("sh") and fb.hull.after == 24.0 and fb.hull.word == "", "forecast: without per-gun takes the card's expected total stands in; no shield meter without shields")
	check(TargetCard.forecast_for({"bearing": 0, "hp": 10.0}).is_empty(), "forecast: none when no gun bears")


func _check_exposure_math() -> void:
	var att := {"1,1": ["e1", "e1", "e2"], "2,1": ["e1", "e3"], "0,0": ["e1"]}
	var dmg := {"1,1": 30.0, "2,1": 12.0}
	var one := Battle.ghost_exposure(["1,1"], ["0,0"], att, dmg)
	check(one.now == 2 and one.was == 1 and (one.ids as Array).count("e1") == 1 and is_equal_approx(float(one.raw), 30.0), "exposure: one hex dedupes enemies (2), counts where it stands (1) and its damage")
	var two := Battle.ghost_exposure(["1,1", "2,1"], ["0,0"], att, dmg)
	check(two.now == 3 and (two.ids as Array).count("e1") == 1 and is_equal_approx(float(two.raw), 42.0),
		"exposure: a two-hex footprint counts each enemy once (3, not 4)")
	check(Battle.ghost_exposure(["9,9"], ["8,8"], att, dmg).now == 0, "exposure: an unthreatened spot counts 0 from real data")
	check(Battle.exposure_text(1, 1) == "1 enemy can fire" and Battle.exposure_text(4, 4) == "4 enemies can fire"
		and Battle.exposure_text(2, 1) == "1 → 2 enemies can fire" and Battle.exposure_text(1, 0) == "0 → 1 enemies can fire"
		and Battle.exposure_text(1, 3) == "3 → 1 enemies can fire" and Battle.exposure_text(0, 2) == "Safe", "exposure: the tag says it in plain words")
	check(Battle.plan_cue(false) == "" and Battle.plan_cue(true) == "", "cue: no words beside Confirm (issue 4407)")


# ---------------------------------------------------------------- 3. the pinned card

func _secs() -> Array:
	return [{"label": "PROW", "fraction": 1.0, "lost": false}, {"label": "MID", "fraction": 0.7, "lost": false},
		{"label": "ENG", "fraction": 1.0, "lost": false}]


func _card(returns := true, sure := false) -> Dictionary:
	var hit_a := 100 if sure else 82
	var hit_b := 100 if sure else 68
	var d := {"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "cls": "Raider", "code": "C13s_23", "hunter": false,
		"hp": 26.0, "maxHp": 26.0, "sh": [9, 4, 2, 4], "shp": 9.0, "shMax": 9.0, "arm": 20, "ev": 10, "sections": _secs(),
		"damage_summary": "", "called": {}, "quad": 0,
		"weapon_odds": [
			{"i": 0, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": hit_a, "dmg": 14, "shots": 1, "dmg_mult": 14,
				"why": "", "armed": false, "best": true, "sh_take": 6.0 if not sure else 8.0, "hl_take": 8.0 if not sure else 26.0,
				"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "60% of its damage passes the shield", "arm_tip": "armor cuts 5% of each hull hit"},
			{"i": 1, "name": "Heavy sear battery", "arc": "P", "ready_fire": true, "hit": hit_b, "dmg": 9, "shots": 3, "dmg_mult": 3,
				"why": "", "armed": false, "best": false, "sh_take": 3.0 if not sure else 5.0, "hl_take": 6.0 if not sure else 22.0,
				"sh_mark": &"part", "arm_mark": &"stop", "sh_tip": "30% of its damage passes the shield", "arm_tip": "armor cuts 28% of each hull hit"},
			{"i": 2, "name": "Spark flak", "arc": "T", "ready_fire": false, "hit": -1, "dmg": 0, "why": "", "reason": "Point defense",
				"armed": false, "best": false}],
		"bearing": 2, "hit": hit_a, "exp_shields": 9, "exp_hull": 14, "can_call": false, "los_blocked": false, "los_text": "",
		"line": "Both guns in arc: about 23 damage: 9 to shields, 14 to hull.", "defenses": "Armor 20%"}
	if returns:
		d["returns"] = {"wi": 0, "gun": "Flank battery", "hit": 52, "dmg": 18, "guns": 2}
	return d


func _aimed_card() -> Dictionary:
	var d := _card()
	d["fire"] = {"verb": "Fire 2 guns"}
	d["can_call"] = true
	d["called"] = {"sec": "", "crit": 15, "aim": 10, "secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": true}]}
	return d


# What one of the card's pills says, as the kit's own labels print it ("" when the card has no such pill).
func _said(tc, kind: String) -> String:
	for p in tc.pills:
		if str(p.kind) == kind:
			return " ".join(p.node.get_child(0).get_children().filter(func(c): return c is Label).map(func(c): return c.text))
	return ""


func _text_rects(items: Array) -> Array:
	return items.map(func(it): return Rect2(float(it.x), float(it.y), float(it.w), float(it.h)))


func _overlaps(rects: Array) -> int:
	var n := 0
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if (rects[i] as Rect2).grow(-1.0).intersects((rects[j] as Rect2).grow(-1.0)):
				n += 1
	return n


func _check_card(h) -> void:
	var tc = h.target_card
	h.set_hover_ship({"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "hp": 26.0, "maxHp": 26.0, "shp": 9.0, "shMax": 9.0,
		"best_hit": 82, "no_shot": "", "verb": "Aim"}, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	var segs: Array = tc._hover_segments().map(func(s): return str(s.t))
	check("Click to aim" in segs and not segs.any(func(s): return s.contains("Click to pin")), "card: the hover readout says Click to aim")
	h.set_hover_ship({"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "hp": 26.0, "maxHp": 26.0, "shp": 9.0, "shMax": 9.0,
		"best_hit": 82, "no_shot": ""}, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	check(not tc._hover_segments().any(func(s): return str(s.t).begins_with("Click")), "card: no verb when a click does nothing")
	h.clear_hover_ship()

	_feed(h, "")
	h.add_log("The Raider closes.", "e")
	h.ledger.ensure_layout()
	check(h.ledger.weapons_r.has_area() and h.ledger.log_r.size.y > 31.0 * h.k + 1.0,
		"card: before a pin the deck shows its weapon strip and the full Log")
	var ruler: Rect2 = h.ledger.weapons_r
	h.pin_target(_card(), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(2)
	h.ledger.ensure_layout()
	var words: Array = tc.items.map(func(it): return str(it.t))
	var joined := " | ".join(words)
	check(not tc.fire_rect.has_area() and not tc.hits.any(func(hit): return hit.act == "fire"),
		"card: inspecting a ship with guns in range offers no Fire action until aimed")
	check(tc.meters.size() == 2 and tc.meters.all(func(m): return float(m.after) >= 0.0), "card: the shield bow and the hull both carry the volley's forecast")
	check(words.count("-9") == 1 and words.count("12") == 1 and words.count("/26") == 1 and words.count("9") == 0 and words.count("26") == 0
		and tc.impact.marks.map(func(m): return m.id) == ["shield_break", "hull"], "card: what the shield loses and the hull left print once, each by its icon (issue 4630, 4742)")
	# Issue 4742 (Ryan's pick TC-A): one well holds everything about the volley, left to right: the guns, the shield's bow under its
	# figure, the silhouette striped where it is lost, and the hull left. No column of stats stands beside it.
	var sh_m: Array = tc.meters.filter(func(m): return str(m.key) == "sh")
	var hl_m: Array = tc.meters.filter(func(m): return str(m.key) == "hull")
	var curve: PackedVector2Array = sh_m[0].get("curve", PackedVector2Array()) if sh_m.size() == 1 else PackedVector2Array()
	check(sh_m.size() == 1 and hl_m.size() == 1 and tc.meters.all(func(m): return tc._well_rect.encloses(m.pill)) and tc._well_rect.encloses(tc._doll_rect)
		and Rect2(sh_m[0].pill).end.y <= tc._doll_rect.position.y and Rect2(hl_m[0].pill).position.x >= tc._doll_rect.end.x
		and curve.size() > 2 and Array(curve).all(func(p): return tc._well_rect.has_point(p) and not tc.paper_doll_hull_rect.has_point(p) and not Rect2(sh_m[0].pill).has_point(p))
		and curve[curve.size() / 2].x < tc._doll_rect.position.x and tc.gun_icons.all(func(g): return g.r.end.x < curve[curve.size() / 2].x)
		and not Rect2(sh_m[0].bar).has_area() and not Rect2(hl_m[0].bar).has_area() and tc.impact.take == 14,
		"card: the shield's bow stands between the guns and the silhouette, under its figure, and the hull left stands behind it")
	check(sh_m[0].word == "EXPECTED" and sh_m[0].shown == 0.0 and "12" in words, "card: the hull after the volley (12) and a bow broken end to end for a shield that likely falls (%s)" % sh_m[0].word)
	check(not ("KILLS" in words) and not ("MAY KILL" in words) and not ("100%" in words), "card: no word of a kill the volley cannot make, and nothing certain while any gun can miss")
	check(tc.items.any(func(it): return str(it.t) == "12" and str(it.face) == "AzeretMono"), "card: the hull after the volley is set in Azeret Mono")
	# Issue 4030: a plain trait word only where the gun beats a defence (the lance passes the shield and the armour; the
	# battery has no trait); no head row, no marks; the gun that cannot fire folds into one quiet line.
	# Issue 4030 R3: a trait is an icon by the gun's name; its words are the icon's tip, never inline text.
	var traits: Array = tc.trait_icons.map(func(t): return str(t.kind))
	check(traits == ["shield_pierce", "armor_pierce"] and not joined.contains("pierces shields") and not joined.contains("ignores armor"),
		"card: trait icons only on the gun that has them, no trait words inline (%s)" % str(traits))
	check(not ("WEAPON" in words) and not ("ARM" in words) and not ("EVD" in words) and not ("SH" in words) and not ("HIT" in words),
		"card: no mark head row and no armour or evasion chips on the surface")
	check(tc.items.filter(func(it): return str(it.role) == "weapon").size() == 2 and not tc.items.any(func(it): return str(it.role) == "weapon_idle")
		and not joined.contains("Spark flak") and not joined.contains("+1"), "card: only the two guns that can fire get rows; no \"+N\" idle line (R3)")
	# Issue 4830: the wide card stands over the ruler, and the ruler never leaves. It is where the guns are switched and armed.
	check(h.ledger.target_pinned and tc.wide and h.ledger.target_wide and h.ledger.weapons_r == ruler and h.ledger.log_r.size.y <= 31.0 * h.k + 1.0,
		"card: while the wide card is pinned the ruler holds its place and the Log folds to one line")
	check(tc.pinned_rect().end.y <= h.ledger.sheet_r.position.y, "card: the pinned card covers no part of the deck (%s over %s)" % [tc.pinned_rect(), h.ledger.sheet_r])
	check(tc.hits.filter(func(x): return int(x.get("wrow", -1)) >= 0).size() >= 2, "card: every gun that can fire still has its row, on the card")
	var log_hit: Array = h.ledger.hits.filter(func(x): return str(x.act) == "log_collapse")
	if not log_hit.is_empty():
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.position = Rect2(log_hit[0].r).get_center()
		h.ledger._gui_input(click)
		h.ledger.ensure_layout()
	check(not log_hit.is_empty() and h.ledger.pin_log_open and not h.log_collapsed and h.ledger.log_r.size.y > 31.0 * h.k + 1.0,
		"card: a click opens the folded Log for this pin without touching the Log setting")
	var cost: Array = tc.pills.filter(func(p): return str(p.kind) == "returns")
	check(_said(tc, "returns") == "18 return fire" and cost.size() == 1 and cost[0].tone == &"bad" and cost[0].icon == "warn" and not joined.contains("Flank battery")
		and not joined.contains("52%") and tc.hits.any(func(x): return str(x.tip) == "Its Flank battery reaches you next turn at 52% to hit, for about 18 damage. 1 more gun is in arc too."),
		"card: the return fire pill warns with its shape and its damage; its tip names the gun and its odds (issue 4457, 4596)")
	check(tc.pills.map(func(p): return p.kind) == ["returns"] and not joined.contains("damage") and not joined.contains("to hull") and not joined.contains("(F)")
		and tc.hits.any(func(x): return str(x.tip).begins_with("About 23 damage on average")),
		"card: the picture says the volley, so the return fire is the one pill; the total, its split and the arc live in the tips")
	# Issue 4030 R2: every hit chance ends in one right-hand column, and no odds segments repeat a hit chance beside its figure.
	# Issue 4596: each row leads with its weapon's icon, in one left-hand column. Issue 4742: with no pills under the guns there is
	# no rule between them.
	var col_right: Array = tc.items.filter(func(it): return str(it.role) == "weapon_pct").map(func(it): return roundf(float(it.x) + float(it.w)))
	check(col_right.size() == 2 and absf(col_right[0] - col_right[1]) <= 1.0 and tc.rules.is_empty() and tc.gun_icons.size() == 2
		and tc.gun_icons[0].r.position.x == tc.gun_icons[1].r.position.x
		and not FileAccess.get_file_as_string("res://ui/battle/target_card.gd").contains("odds_seg"),
		"card: the hit chances share one right edge (%s), the weapon icons one left edge, no odds segments" % str(col_right))
	check(not joined.contains("Hull intact") and not joined.contains("Shield pool") and not joined.contains("Click to pin"),
		"card: the trimmed words are gone from the surface (R177)")
	var tips := " ".join(tc.hits.map(func(x): return str(x.get("tip", ""))))
	check(tips.contains("9 to shields, 14 to hull.") and tips.contains("Oath lance fires forward.") and tips.contains("Oath lance ignores armor: armor cuts 5% of each hull hit.")
		and tips.contains("your shot meets the prow side. Its sides catch prow 9, ") and tips.contains("Most volleys break the shield. Misses or low damage can save it.")
		and tips.contains("Oath lance pierces shields: 60% of its damage passes the shield.") and tips.contains("Spark flak is point defense."),
		"card: every moved explanation is in a hover tip (%s)" % tips)
	for kk in [0.9, 1.0, 1.2, 1.3, 1.8]:   # issue 4742: the card keeps its guns in this 704 px slot while it holds 576 design px
		tc.set_scale_k(kk)
		tc.set_pinned_ship(_aimed_card(), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
		await _frames(1)
		var rects := _text_rects(tc.items)
		var min_fs := 999.0
		var min_c := 99.0
		for it in tc.items:
			min_fs = minf(min_fs, float(it.size))
			min_c = minf(min_c, _contrast(it.col, it.get("bg", H5.DECK_BASE)))
		check(min_fs >= 17.0 and min_c >= 4.5, "card k=%.1f: 17 px floor and 4.5:1 (smallest %.0f, lowest %.2f)" % [kk, min_fs, min_c])
		var all: Array = rects + tc.gun_icons.map(func(g): return g.r)
		var card_r := Rect2(Vector2.ZERO, tc.pinned_card.size)
		check(_overlaps(all) == 0 and all.all(func(r): return card_r.encloses(r)),
			"card k=%.1f: zero overlaps between words and the weapon icons, all inside the card (%d)" % [kk, _overlaps(all)])
		# Issue 4128 (#007): target card never duplicates the Orders deck Fire button; the well's hover says a called shot is
		# optional, and each section is clickable on its hull slice and on its loss plate (issue 4742). The wide seat adds the
		# weapon toggle rows; the narrow one leaves the toggles to the deck's own weapon rows.
		var sec_hits := {}
		for hit in tc.hits.filter(func(x): return x.act == "called"):
			sec_hits[hit.arg] = int(sec_hits.get(hit.arg, 0)) + 1
		var toggles: int = tc.hits.filter(func(hit): return hit.act == "toggle_weapon").size()
		check(tc.wide == (kk < 1.25) and not tc.fire_rect.has_area() and not tc.hits.any(func(hit): return hit.act == "fire") and tc.has_fire_plan()
			and tc.call_cue_rect == tc._well_rect and tc.hits.any(func(hit): return hit.r == tc.call_cue_rect and "Called shots are optional" in hit.tip)
			and sec_hits.keys() == ["prow", "mid", "eng"] and sec_hits.values().reduce(func(a, b): return a + b) == 3 + tc.impact.tags.filter(func(t): return t.k != "").size() and tc.impact.tags.size() == 1 and toggles == (2 if tc.wide else 0),
			"card k=%.1f: no duplicate Fire button; optional called shots, 3 sections and %d weapon toggles fit cleanly (%s)" % [kk, 2 if tc.wide else 0, str(sec_hits)])
		if not tc.wide:
			var strip: Array = tc.pills.map(func(p): return _said(tc, str(p.kind)))
			check(strip == ["82% to hit", "18 return fire"] and tc.hits.any(func(x): return str(x.tip).contains("About 23 damage on average")),
				"card k=%.1f: the stacked card keeps the best hit and the return fire as pills, and the volley's total on hover (%s)" % [kk, str(strip)])
			h.ledger.ensure_layout()
			check(h.ledger.hits.filter(func(x): return str(x.act) == "arm").size() == 2, "card k=%.1f: the deck's weapon rows still arm each gun beside the stacked card" % kk)
		var toggled := []
		if tc.wide:
			tc.weapon_toggled.connect(func(wi): toggled.append(wi), CONNECT_ONE_SHOT)
		var whits: Array = tc.hits.filter(func(hit): return hit.act == "toggle_weapon")
		if not whits.is_empty():
			var press := InputEventMouseButton.new()
			press.button_index = MOUSE_BUTTON_LEFT
			press.position = Rect2(whits[0].r).get_center()
			press.pressed = true
			tc._on_pinned_gui_input(press)
			press.pressed = false
			tc._on_pinned_gui_input(press)
		if tc.wide:
			check(toggled == [0], "card k=%.1f: clicking a weapon row emits weapon_toggled(0)" % kk)
		var pills: Array = tc.meters.map(func(m): return Rect2(m.pill))
		var pills_ok: bool = pills.all(func(p): return tc._well_rect.encloses(p) and tc.section_chips.values().all(func(c): return not c.intersects(p))) and _overlaps(pills) == 0
		var icons: Array = tc.trait_icons.map(func(t): return Rect2(t.r))
		check(pills_ok and _overlaps(icons + rects) == 0 and icons.all(func(r): return card_r.encloses(r)),
			"card k=%.1f: the figures sit in the ship frame clear of its sections, the trait icons clear of every word" % kk)
	tc.set_scale_k(1.0)
	tc.set_pinned_ship(_card(false, true), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	words = tc.items.map(func(it): return str(it.t))
	check("KILLS" in words and "100%" in words and tc.meters.map(func(m): return m.word) == ["BREAKS", "DESTROYED"] and tc.impact.marks.any(func(m): return m.id == "skull")
		and tc.meters[0].shown == 0.0, "card: sure hits that empty the hull say KILLS by the skull, over a broken bow")
	check(_said(tc, "returns") == "" and not ("return fire" in words), "card: no return fire pill when the target's guns do not reach your spot")
	check(not tc.meters.any(func(m): return m.has("arrow")) and not tc.items.any(func(it): return str(it.role) == "post"), "card: no arrow with a volley shown (issue 4742)")
	var plain := _card(false)
	for wo in plain.weapon_odds:
		wo.erase("sh_mark")
		wo.erase("arm_mark")
	plain.bearing = 0
	tc.set_pinned_ship(plain, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	check(tc.meters.size() == 2 and tc.meters.all(func(m): return float(m.after) < 0.0)
		and tc.trait_icons.is_empty() and not tc.meters.any(func(m): return m.has("arrow")),
		"card: with no volley shown the pills show now only and no trait icons")
	var friend := _card(false)
	friend["side"] = "player"
	friend["fire"] = {"verb": "Fire 2 guns"}
	tc.set_pinned_ship(friend, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	var fsecs: Array = tc.items.filter(func(it): return str(it.role) == "section")
	check(not tc.fire_rect.has_area(), "card: a friendly pin never offers Fire")
	fsecs.sort_custom(func(a, b): return float(a.x) < float(b.x))
	check(fsecs.map(func(it): return str(it.t)) == ["PROW", "MID", "ENG"],
		"card: friendly pinned card also orients bow-left PROW | MID | ENG (%s)" % str(fsecs.map(func(it): return str(it.t))))
	# Issue 4030 R3: each section's HP is on its own slice's hover, and what the volley takes there on its plate (issue 4742). The
	# crit bonus is the called section's own line under that plate and its brackets, and no shield means no bow and no figure.
	var aimed := _card(false)
	aimed["sections"] = [{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 35, "max": 35},
		{"label": "MID", "fraction": 0.55, "lost": false, "hp": 30, "max": 54},
		{"label": "ENG", "fraction": 0.0, "lost": true, "hp": 0, "max": 30, "loss": "Engines lost."}]
	aimed["hp"] = 65.0   # issue 4302: the hull the three sections add up to
	aimed["maxHp"] = 119.0
	aimed["called"] = {"sec": "mid", "crit": 15, "aim": 10, "secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": false}]}
	aimed["can_call"] = true
	aimed["fire"] = {"verb": "Fire 2 guns"}
	tc.set_pinned_ship(aimed, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	check(tc.has_fire_plan() and not tc.fire_rect.has_area() and not tc.call_cue_rect.has_area()
		and tc.hits.any(func(hit): return hit.act == "called" and "Click MID again" in hit.tip),
		"card: calling MID keeps the plan active with no duplicate card Fire button and explains how to return to the hull")
	var hp_tips: Array = ["prow", "mid", "eng"].map(func(z): return str(tc.hits.filter(func(x): return str(x.arg) == z)[0].tip))
	var plates: Array = tc.items.filter(func(it): return str(it.role) == "loss").map(func(it): return str(it.t))
	check(hp_tips[0].begins_with("Prow: 35 of 35 hull") and hp_tips[1].begins_with("Midship: 30 of 54 hull") and hp_tips[2].begins_with("Engines: already destroyed.") and plates == ["-14"]
		and tc.impact.parts.map(func(part): return part.loss) == [0, 14, 0], "card R3: each section says its own HP on hover, and the called one what it loses (%s, %s)" % [hp_tips, plates])
	var badge: Rect2 = tc.crit_badge
	var label: Rect2 = tc.impact.tags[0].r
	var tied: bool = is_equal_approx(badge.position.y, label.end.y) and _bracketed(tc, "mid") and tc._well_rect.encloses(tc.call_bracket)
	var badge_words: Array = tc.items.filter(func(it): return str(it.role) == "called_mod")
	check(badge.has_area() and tied and " ".join(badge_words.map(func(it): return str(it.t))) == "+15% crit"
		and _text_rects(badge_words).all(func(r): return badge.encloses(r)),
		"card R3: the crit bonus stands under the called section's own plate, and the brackets hold its slice and that line together (%s, %s, %s)" % [str(badge), str(label), str(tc.call_bracket)])
	check(_overlaps(_text_rects(tc.items)) == 0 and tc.hits.any(func(x): return str(x.get("tip", "")).contains("Hull hits aim at MID (30 of 54 hull) for +15% crit.")),
		"card R3: zero word overlaps in the frame and the full aim and crit detail on the badge's tip")
	var bare_sh := _card(false)
	bare_sh["shp"] = 0.0
	bare_sh["shMax"] = 0.0
	tc.set_pinned_ship(bare_sh, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	check(tc.meters.size() == 1 and str(tc.meters[0].get("key")) == "hull" and _said(tc, "sh") == "",
		"card R3: no shield curve or shield pill when the enemy has no shield")
	# Issue 4030 R3 (slim hull regression): Eclipse destroyer D20_23 has a MID slice far narrower than the crit line. The slices stay
	# apart and bow first, and the called one keeps its crit line, its brackets and its link to its slice.
	var slim_bad := PackedStringArray()
	var overhangs := 0
	for kk in [0.9, 1.0, 1.3]:
		tc.set_scale_k(kk)
		for sh_on in [true, false]:
			for sec_id in ["prow", "mid", "eng"]:
				var slim := _card(false)
				slim["code"] = "D20_23"
				slim["name"] = "Eclipse Destroyer"
				if not sh_on:
					slim["shp"] = 0.0
					slim["shMax"] = 0.0
				slim["sections"] = [
					{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 22, "max": 22},
					{"label": "MID", "fraction": 0.6, "lost": false, "hp": 18, "max": 30},
					{"label": "ENG", "fraction": 0.9, "lost": false, "hp": 16, "max": 18}]
				slim["called"] = {"sec": sec_id, "crit": 15, "aim": 10,
					"secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": true}]}
				slim["can_call"] = true
				tc.set_pinned_ship(slim, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
				await _frames(1)
				var s_badge: Rect2 = tc.crit_badge
				var non_badge_items: Array = tc.items.filter(func(it): return str(it.role) != "called_mod")
				var hits_text: bool = non_badge_items.any(func(it):
					return Rect2(float(it.x), float(it.y), float(it.w), float(it.h)).intersects(s_badge))
				var hits_pill: bool = tc.meters.any(func(m): return Rect2(m.pill).intersects(s_badge))
				var cells: Array = ["prow", "mid", "eng"].map(func(z): return tc.section_chips[z])
				var spread: bool = cells.all(func(c): return tc._well_rect.encloses(c)) and range(1, cells.size()).all(func(i): return cells[i - 1].end.x < cells[i].position.x)
				var bound: bool = _bracketed(tc, sec_id)
				overhangs += 1 if s_badge.size.x > cells[["prow", "mid", "eng"].find(sec_id)].size.x else 0
				if not s_badge.has_area() or hits_text or hits_pill \
						or _overlaps(_text_rects(tc.items)) > 0 or not spread or not bound:
					slim_bad.append("k=%.1f sh=%s %s badge=%s cells=%s bracket=%s" % [kk, str(sh_on), sec_id, str(s_badge), str(cells), str(tc.call_bracket)])
	tc.set_scale_k(1.0)
	check(slim_bad.is_empty() and overhangs >= 9, "card R3 slim D20_23: three slices in order, and the called one's crit line clear of every word and pill at every section and scale (%s)" % [
		", ".join(slim_bad) if not slim_bad.is_empty() else "18 of 18 clean"])
	h.unpin_target()
	h.ledger.ensure_layout()
	check(not h.ledger.target_pinned and h.ledger.weapons_r == ruler and h.ledger.log_r.size.y > 31.0 * h.k + 1.0,
		"card: unpinning restores the full Log, and the ruler never moved")


# The called section's brackets hold its slice and its crit line together and nothing wider, the line stands over or under that
# slice, and the middle of every other slice stays open to a click.
func _bracketed(tc, sec: String) -> bool:
	var slice: Rect2 = tc.section_rects[sec]
	var box: Rect2 = tc.call_bracket.grow(1.0)
	var badge: Rect2 = tc.crit_badge
	return box.encloses(slice.intersection(tc._well_rect)) and box.encloses(badge) and box.size.x <= slice.merge(badge).size.x + 8.0 * tc.k + 2.0 and badge.position.x < slice.end.x and badge.end.x > slice.position.x \
		and tc.section_rects.keys().all(func(z): return z == sec or str(tc.hits[tc._hit_at(tc.section_rects[z].get_center())].arg) == z)


# ---------------------------------------------------------------- 4. the H8 deck

func _weapons() -> Array:
	return Deck.with_specs([
		{"i": 0, "name": "Lance battery", "arc": "F", "kind": "lance", "range": 6, "distance": 4, "hit": 82, "why": "", "ready": true, "dmg": 14, "cost": "free", "desc": "Forward lance."},
		{"i": 1, "name": "Sear battery", "arc": "P", "kind": "battery", "range": 5, "distance": 4, "hit": 68, "why": "", "ready": true, "dmg": 9, "cost": "free", "desc": "Port flank."},
		{"i": 2, "name": "Spark flak", "arc": "T", "kind": "flak", "range": 2, "distance": -1, "hit": -1, "why": "", "ready": true, "cost": "free", "desc": "Point defense."}])


func _ship() -> Dictionary:
	return {"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "side": "player", "flag": true, "hp": 135, "maxHp": 135,
		"sh": [12, 15, 20, 11], "shMax": 80, "shp": 73, "code": "V15_37", "sections": _secs(), "stats": "Hull 135/135", "captain": "Captain Ilsa Marr",
		"move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 1, "flags": "", "weapons": _weapons(),
		"orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "Hull damage -40%."},
			{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]}


func _plan_card(cost: String) -> Dictionary:
	return {"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "flag": true, "tag": "ACTING", "more": "2 more ready",
		"steps": [{"n": 1, "label": "Move", "detail": "1 of 4 left", "st": "now"}, {"n": 2, "label": "Fire", "detail": "2 of 2 guns ready", "st": "todo"},
			{"n": 3, "label": "End ship", "detail": "Space", "st": "todo"}],
		"hint": "Move 3 hexes, then fire 2 guns.", "say": "Move 3 hexes, then fire 2 guns at the Raider.",
		"planned": true, "consequence": cost, "aim": false, "teach": false,
		"buttons": [{"text": "Move and fire (Enter)", "act": "confirm", "on": true, "primary": true}, {"text": "Clear plan (Esc)", "act": "cancel", "on": true},
			{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}, {"text": "End ship (Space)", "act": "end", "on": true, "big": true},
			{"text": "Step back (Backspace)", "act": "undo", "on": true, "tip": "Take back the last step of the plan."}]}


func _feed(h, cost: String) -> void:
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 2, "heat": 3, "heat_tip": "Heat 3 of 9."})
	h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_roster([{"id": "p0", "name": "Unyielding Oath", "cls": "Picket", "code": "V15_37", "hp": 135, "maxHp": 135, "shMax": 55, "shp": 43,
		"status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 1}])
	h.set_panel(_ship())
	h.set_target({})
	h.set_card(_plan_card(cost))
	h.set_phase("player", "", -1.0, {})


func _deck_items(h) -> Array:
	h.ledger.ensure_layout()
	return h.ledger.items


func _confirm_tip(h) -> String:
	for hit in h.ledger.hits:
		if hit.act == "confirm":
			return str(hit.tip)
	return ""


func _check_deck(h) -> void:
	var full := FIRE_COST
	var glass := "Firing can't be undone."
	for sc in [0.9, 1.0, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		for form: String in FORMS:
			var live := form == "BDB-2"
			var collapsed := form == "H8-5"
			var tag := "%s %d%%" % [form, roundi(sc * 100)]
			h.ledger.range_deck = live
			h.set_deck_collapsed(collapsed)
			_feed(h, full)
			await _frames(1)
			var items: Array = _deck_items(h)
			var words: Array = items.map(func(it): return str(it.t))
			check(not items.any(func(it): return str(it.role) == "cue" or str(it.t).contains("ndo fire")) and not h.ledger.marks.any(func(m): return m.k == "warn")
				and _confirm_tip(h).ends_with(full), "%s: the deck prints no cue; Confirm's hover says what firing costs (%s)" % [tag, _confirm_tip(h)])
			# Issue 4128 (#007): redundant floating _status_strip plan summary is removed when Orders already shows the plan.
			check(not words.any(func(t): return str(t).begins_with("Move 3 hexes")),
				"%s: no redundant floating plan-summary strip above the ship card" % tag)
			var said: bool = "Move and Fire" in words
			if live:
				var big := Deck.big_hex(h.ledger)
				said = big.words == ["Fire"] and big.mark.look == &"act" and str(big.hit.tip).begins_with("Move and fire (Enter or Space)")
			check(h.ledger.hits.any(func(x): return x.act == "confirm") and said and not "Enter" in words,
				"%s: Move and fire wears no key" % tag)
			if live:
				_check_groups(h, tag)
			elif not collapsed:
				_check_grid(h, tag)
			else:
				var h5_secs: Array = items.filter(func(it): return str(it.role) == "section")
				h5_secs.sort_custom(func(a, b): return float(a.x) < float(b.x))
				check(h5_secs.map(func(it): return str(it.t)) == ["PROW", "MID", "ENG"]
					and not h.ledger.marks.any(func(m): return str(m.get("k", "")) == "section_tile"),
					"%s: compact deck merges PROW | MID | ENG onto the silhouette with zero duplicate tiles" % tag)
			check(h.ledger.hits.any(func(x): return x.act == "undo") and not "Bksp" in words and (form == "H8-1" or "Undo" in words),
				"%s: Undo wears no key (H8-5: on its own row above Confirm)" % tag)
			var min_fs := items.reduce(func(m, it): return minf(m, float(it.size)), 999.0)
			check(float(min_fs) >= 17.0, "%s: deck text meets the 17 px floor (%.0f)" % [tag, float(min_fs)])
			var undo_r: Array = _text_rects(items.filter(func(it): return str(it.role) in ["key_word", "key"]))
			check(_overlaps(_text_rects(items)) == 0, "%s: zero overlaps among the deck's words (%d)" % [tag, _overlaps(_text_rects(items))])
			check(undo_r.size() == int(collapsed) and undo_r.all(func(r): return h.ledger.deck_rects().any(func(d): return Rect2(d).grow(1.0).encloses(r))),
				"%s: %s" % [tag, "Undo's row sits inside the deck" if collapsed else "no row stands between the orders and Confirm"])
			_feed(h, glass)
			await _frames(1)
			_deck_items(h)
			check(_confirm_tip(h).ends_with(glass) and not _confirm_tip(h).contains("movement and"),
				"%s: a Glasswright plan's hover says only that firing can't be undone (R396)" % tag)
			_feed(h, "")
			await _frames(1)
			items = _deck_items(h)
			check(not _confirm_tip(h).contains("Firing") and (not collapsed or items.any(func(it): return str(it.t) == "Undo")),
				"%s: a move-only plan's hover says nothing about firing%s" % [tag, ", and Undo stays" if collapsed else ""])
			var c := _plan_card("")
			# Issue 4269: Title Case. A weapon keeps its own name; joining words stay small.
			var titled := {"Move here": "Move Here", "Turn here": "Turn Here", "Fire 2 guns": "Fire 2 Guns",
				"Fire the Heavy sear flank battery": "Fire the Heavy Sear Flank Battery", "Turn and fire": "Turn and Fire",
				"Burn and fire": "Burn and Fire", "Ram": "Ram"}
			for label: String in titled:
				c.buttons[0].text = label + " (Enter)"
				h.set_card(c.duplicate(true))
				items = _deck_items(h)
				var shown: bool = items.any(func(it): return it.role == "action" and it.t == titled[label])
				if live:   # one short verb on the big hex, and the whole order on its hover
					var big := Deck.big_hex(h.ledger)
					shown = big.words == ["Fire" if label.containsn("fire") else label.get_slice(" ", 0)] and str(big.hit.tip).begins_with(label + " (Enter or Space)")
				check(shown and not items.any(func(it): return it.role == "key") and _overlaps(_text_rects(items)) == 0,
					"%s: %s stands alone without overlap" % [tag, label])
			c.buttons[0].text = "Move here (Enter)"
			c["armed"] = {"i": 5, "name": "Heavy sear flank battery"}
			h.set_card(c)
			items = _deck_items(h)
			var prompt: Array = items.filter(func(it): return it.role in ["armed", "armed_hint"])
			var seat: Rect2 = h.ledger.orders_r
			if live:   # over the ruler, as wide as it is
				var ruler: Rect2 = h.ledger.weapons_r
				seat = Rect2(ruler.position.x, h.ledger.sheet_r.position.y, ruler.size.x, ruler.position.y - h.ledger.sheet_r.position.y)
			check(prompt.map(func(it): return it.t) == ["Heavy sear flank battery armed", "Click enemy in arc to aim"]
				and items.filter(func(it): return it.role == "key").map(func(it): return it.t) == ["6"] and _overlaps(_text_rects(items)) == 0
				and _text_rects(prompt).all(func(r): return seat.encloses(r) and not h.ledger.weapons_r.intersects(r)),
				"%s: the armed gun and aim prompt fit in their own place and clear of every weapon" % tag)
			c.buttons[0].text = "Move and fire (Enter)"
			c.consequence = full
			h.set_card(c)
			var shot := _aimed_card()
			shot.fire.verb = "Move and fire"
			h.pin_target(shot, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
			var pinned: Rect2 = h.target_card.pinned_rect()
			var hints := _text_rects(_deck_items(h).filter(func(it): return it.role in ["armed", "armed_hint"]))
			check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(pinned) and hints.size() == 2 and not _hits_any(pinned, hints)
				and not pinned.intersects(h.ledger.orders_r), "%s: the aimed card and armed prompt clear one another on screen" % tag)
			h.unpin_target()
	UiScale.set_player(1.0)
	h._rebuild()
	h.set_deck_collapsed(false)
	_feed(h, full)
	await _frames(1)
	var seen: Array = []
	var acts: Array = []
	h.weapon_hover.connect(func(wi: int) -> void: seen.append(wi))
	h.action.connect(func(n: String, _a: Variant) -> void: acts.append(n))
	h.ledger.ensure_layout()
	var row: Dictionary = {}
	for x in h.ledger.hits:
		if int(x.get("wrow", -1)) == 1:
			row = x
	check(not row.is_empty(), "deck: the weapon rows carry their gun index for hover")
	var flak_tagged: bool = h.ledger.hits.any(func(x): return int(x.get("wrow", -1)) == 2)
	check(not flak_tagged, "deck: point defense never claims a fan on hover")
	if not row.is_empty():
		var mm := InputEventMouseMotion.new()
		mm.position = Rect2(row.r).get_center()
		h.ledger._gui_input(mm)
		var mm2 := InputEventMouseMotion.new()
		mm2.position = Vector2(2, 2)
		h.ledger._gui_input(mm2)
		h.ledger.mouse_exited.emit()
		check(seen == [1, -1] and acts.is_empty(), "deck: hovering a weapon row emits weapon_hover (1 then -1) and never an action (%s %s)" % [str(seen), str(acts)])
		check(str(row.tip).contains("aim this gun alone") and not str(row.tip).contains("fire this gun alone"),
			"deck: the weapon row's tip names the true verb (aim, never fire)")
	# Issue 4030: a teaching tip card closes an open deck hover tip, so the two never overlap.
	h._ledger_tip("Next ship (Tab)\nJump to the next ready ship.", h.ledger.orders_r.position)
	var tip_was: bool = h.dtip.visible
	h.show_tipcard("ship_up", "Your ship is up", "Plan its move, then confirm.")
	check(tip_was and not h.dtip.visible, "deck: opening a teaching tip card hides the open deck hover tip")
	h.hide_tipcard()


# Issue 5236 (FH-01A): tipcard Got it uses the quiet secondary skin while keeping row height and tip_ok callback.
func _check_tipcard_got_it(h: PreviewHUD) -> void:
	h.show_tipcard("ship_up", "Your ship is up", "Plan its move, then confirm.")
	await _frames(1)
	var got_it: Button = null; var off_btn: Button = null
	if h.tipcard != null:
		for node: Node in h.tipcard.find_children("*", "Button", true, false):
			var btn: Button = node as Button
			if btn != null and btn.text == "Got it": got_it = btn
			elif btn != null and btn.text == "Disable Tips": off_btn = btn
	check(got_it != null and off_btn != null, "tipcard: Got it and Disable Tips buttons exist")
	if got_it != null and off_btn != null:
		var pri_btn: Button = h._button("Primary", "tip_probe", null, true)
		h.root.add_child(pri_btn)
		var quiet_boxes: bool = true
		for st: String in ["normal", "hover", "pressed", "disabled"]:
			if got_it.has_theme_stylebox_override(st): quiet_boxes = false
		var got_box: StyleBox = got_it.get_theme_stylebox("normal")
		var pri_box: StyleBox = pri_btn.get_theme_stylebox("normal")
		var tip_row: Control = got_it.get_parent() as Control
		check(quiet_boxes and not got_it.has_theme_color_override("font_color") and not got_it.has_theme_font_override("font")
			and got_box == off_btn.get_theme_stylebox("normal") and got_box is StyleBoxFlat
			and pri_btn.has_theme_stylebox_override("normal") and pri_box is StyleBoxTexture and got_box != pri_box
			and got_it.get_theme_color("font_color") == HUD.S_TEXT and got_it.get_theme_color("font_color") != pri_btn.get_theme_color("font_color"),
			"tipcard: Got it uses quiet secondary style distinct from primary Ember CTA (%s vs %s)" % [got_box.get_class(), pri_box.get_class()])
		check(tip_row != null and is_equal_approx(tip_row.get_combined_minimum_size().y, pri_btn.get_combined_minimum_size().y),
			"tipcard: button row preserves primary CTA height (%.1f vs %.1f)" % [tip_row.get_combined_minimum_size().y if tip_row != null else -1.0, pri_btn.get_combined_minimum_size().y])
		h.root.remove_child(pri_btn); pri_btn.free()
		var tip_acts: Array = []
		var on_tip_act: Callable = func(act: String, arg: Variant) -> void: tip_acts.append([act, arg])
		h.action.connect(on_tip_act); got_it.pressed.emit(); h.action.disconnect(on_tip_act)
		check(tip_acts == [["tip_ok", "ship_up"]], "tipcard: pressing Got it emits tip_ok with tip id (%s)" % str(tip_acts))
	h.hide_tipcard()
	await _frames(1)


# Issue 4830: the plan's chips share a row, the turn pair shares the next one, and the big hex stands under both on the same foot as
# the small hexes. Next and End ship are on the right rail, so no order is between them and the corner.
func _check_groups(h, tag: String) -> void:
	var at := {}
	for x in h.ledger.hits:
		if str(x.act) in ["brace", "rotl", "rotr", "undo", "cancel", "end", "next", "confirm"]:
			at[str(x.act)] = Rect2(x.r)
	var orders: Rect2 = h.ledger.orders_r.grow(1.0)
	var rail: Rect2 = h.ledger.end_r.grow(1.0)
	check(at.size() == 8 and ["undo", "cancel", "rotl", "rotr", "confirm", "brace"].all(func(a): return orders.encloses(at[a])) and rail.encloses(at.end) and rail.encloses(at.next),
		"%s: the plan and the orders stand in the orders group, Next and End ship on the right rail (%s)" % [tag, at])
	check(is_equal_approx(at.undo.position.y, at.cancel.position.y) and is_equal_approx(at.rotl.position.y, at.rotr.position.y)
		and at.undo.end.y <= at.rotl.position.y and at.rotl.end.y <= at.confirm.position.y and is_equal_approx(at.confirm.end.y, at.brace.end.y),
		"%s: Undo | Clear plan and Turn Left | Turn Right each share a row over the big hex" % tag)
	check(_overlaps(at.values()) == 0 and at.next.end.y <= at.end.position.y and is_equal_approx(at.end.end.x, h.ledger.end_r.end.x),
		"%s: no two orders overlap, and End ship holds the corner" % tag)


# Issue 4030: Confirm is the old deck's last row; above it a two-column grid whose fixed pairs share a row and whose every row
# spans the full width (no orphan cell).
func _check_grid(h, tag: String) -> void:
	var by_act := {}
	for x in h.ledger.hits:
		if str(x.act) in ["brace", "rotl", "rotr", "undo", "cancel", "end", "next", "confirm"]:
			by_act[str(x.act)] = Rect2(x.r)
	var conf: Rect2 = by_act.get("confirm", Rect2())
	var grid: Array = by_act.keys().filter(func(a): return a != "confirm").map(func(a): return by_act[a])
	check(conf.has_area() and grid.size() == 7 and grid.all(func(r): return Rect2(r).end.y <= conf.position.y),
		"%s: Move and fire is the deck's bottom row, under every order" % tag)
	check(by_act.has("undo") and by_act.has("cancel") and is_equal_approx(by_act.undo.position.y, by_act.cancel.position.y)
		and is_equal_approx(by_act.end.position.y, by_act.next.position.y) and is_equal_approx(by_act.rotl.position.y, by_act.rotr.position.y),
		"%s: Undo | Clear plan, End ship | Next ship and Turn Left | Turn Right each share a row" % tag)
	var rows := {}
	for r in grid:
		var ky := int(roundf(Rect2(r).position.y))
		if not rows.has(ky):
			rows[ky] = []
		(rows[ky] as Array).append(r)
	var left: float = grid.map(func(r): return Rect2(r).position.x).min()
	var right: float = grid.map(func(r): return Rect2(r).end.x).max()
	var spans := true
	for rw: Array in rows.values():
		spans = spans and is_equal_approx(rw.map(func(r): return Rect2(r).position.x).min(), left) \
			and is_equal_approx(rw.map(func(r): return Rect2(r).end.x).max(), right)
	check(rows.size() == 4 and spans, "%s: four grid rows, each spanning the full width (no orphan cell)" % tag)


# ---------------------------------------------------------------- 5. the world marks layer

func _check_world_layer(h) -> void:
	h.set_phase("player", "")
	check(h._wave_layer != null and h._wave_layer.get_index() < h.plates_root.get_index() and h._wave_layer.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"world: the marks layer sits under the ship plates and never takes the pointer")
	h.set_wave_marks({"ghost": Vector2(900, 620), "tag": Battle.exposure_text(2, 1), "lethal": true,
		"arcs": [{"from": Vector2(400, 300), "lethal": false}, {"from": Vector2(1400, 260), "lethal": true}],
		"bracket": Rect2(1300, 200, 120, 90)})
	await _frames(2)
	var r: Rect2 = h.wave_tag_rect
	check(r.has_area() and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(r) and r.end.y < 620.0,
		"world: the exposure tag draws above its spot, inside the screen (%s)" % str(r))
	check(h.s(17) >= 17 and _contrast(GS.TEXT, GS.INK) >= 4.5, "world: the tag's words are 17 px and 4.5:1 on their ink")
	var g := Vector2(900, 620)
	var marks := {}
	for zone in ["DIRECT", "SPLASH"]:
		for lethal in [false, true]:
			marks = {"ghost": g, "tag": zone, "blast": zone, "lethal": lethal}
			h.icons.clear()
			h.set_wave_marks(marks)
			await _frames(2)
			var ink := Kit.colour(&"danger" if lethal else &"warn")
			var box: Rect2 = h.wave_tag_rect
			check(not h.icons.is_empty() and h.icons[-1][0] == zone and h.icons[-1][1] == ink and box.encloses(h.icons[-1][2])
				and h.icons[-1][2].size.x >= h.s(17) and _contrast(ink, GS.INK) >= 4.5, "world: scaled, contrasting glyph for %s lethal %s" % [zone, lethal])
			check(box.size == h._wave_tag_size(zone, lethal, true) and not box.intersects(h.wave_ghost_box()), "world: both glyphs fit clear of the hull")
	var half: float = h._wave_tag_size("", true, true).x * 0.5 + h.s(5)
	h.walls = [Rect2(0, 0, g.x - half, root.size.y), Rect2(g.x + half, 0, root.size.x, root.size.y)]
	h.place_wave_tag()
	check(h._visible_tag.is_empty() and h.wave_tag_rect.has_area() and not _hits_any(h.wave_tag_rect, h.walls), "world: only the lethal pair fits")
	h.walls = [Rect2(Vector2.ZERO, Vector2(root.size))]
	h.place_wave_tag()
	check(not h.wave_tag_rect.has_area() and h._visible_tag.is_empty() and h.wave_marks().blast == "SPLASH", "world: no seat omits the tag without a clearance message")
	h.walls = []
	h.hide()
	check(h.wave_marks().is_empty(), "world: hiding the HUD drops the preview immediately")
	h.show()
	h.set_wave_marks(marks)
	h.set_phase("enemy", "Enemy turn")
	check(not h.wave_tag_rect.has_area() and h.wave_marks().is_empty(), "world: changing phase clears the blast")
	h.set_phase("player", "")
	h.set_wave_marks(marks)
	h.reset_encounter()
	check(h.wave_marks().is_empty() and not h.wave_tag_rect.has_area(), "world: no warning survives encounter reset")
	h.set_wave_marks({})
	await _frames(2)
	check(not h.wave_tag_rect.has_area(), "world: clearing the marks clears the tag")


func _check_exposure_figure_badge(h) -> void:
	h.set_phase("player", "")
	var g := Vector2(900, 620); var screen := Rect2(Vector2.ZERO, Vector2(root.size)); var sep := " " + String.chr(183) + " "
	h.dashed_arcs.clear()
	h.set_wave_marks({"ghost": g, "tag": "", "lethal": true, "exp": {"now": 3, "was": 3, "move": false, "pending": false},
		"arcs": [{"from": Vector2(400, 300), "lethal": false}, {"from": Vector2(1400, 260), "lethal": true}]})
	await _frames(2)
	var r: Rect2 = h.wave_tag_rect
	check(r.has_area() and h._visible_exp == "3" and not h._visible_exp_neutral and h._visible_tag == "" and r.size == h._wave_tag_size("", true, false, "3")
		and h.wave_tag_accessible() == "3 enemies can fire, lethal" and screen.encloses(r) and not r.intersects(h.wave_ghost_box()) and not _hits_any(r, h.hud_blockers()),
		"exp: gun-only lethal at rest seats clear with empty tag (%s)" % str(r))
	check(_contrast(GS.TEXT, GS.INK) >= 7.6 and _contrast(Kit.colour(&"danger"), GS.INK) >= 7.6 and h.dashed_arcs.size() >= 2
		and h.dashed_arcs[0][0] == Kit.colour(&"edge_lit") and h.dashed_arcs[1][0] == Kit.colour(&"danger")
		and (h.dashed_arcs[0][1] as Vector2).is_finite() and (h.dashed_arcs[1][1] as Vector2).is_finite(), "exp: >= 7.6:1 contrast and broken dashed arcs draw")
	h.set_wave_marks({"ghost": g, "tag": "", "lethal": false, "exp": {"now": 1, "was": 3, "move": true, "pending": false}})
	check(h.wave_tag_rect.has_area() and h._visible_exp == "3 → 1" and not h._visible_exp_neutral and not h._visible_exp.contains("enemies can fire")
		and not h._visible_tag.contains("enemies can fire") and h.wave_tag_accessible() == "3 to 1 enemies can fire", "exp: move reduction shows compact arrow figure")
	var z_exp := {"now": 0, "was": 2, "move": true, "pending": false}
	h.set_wave_marks({"ghost": g, "tag": "", "lethal": false, "exp": z_exp}); var z_on: bool = h.wave_tag_rect.has_area() and h._visible_exp == "0" and h._visible_exp_neutral and h.wave_tag_accessible() == "0 enemies can fire"
	h.set_wave_marks({"ghost": g, "tag": "DIRECT", "blast": "DIRECT", "lethal": false, "exp": z_exp}); var z_no_blast: bool = h.wave_tag_rect.has_area() and h._visible_exp == "" and not h._visible_exp_neutral
	h.set_wave_marks({"ghost": g, "chips": PackedStringArray(["DEAD STAR -7"]), "lethal": false, "exp": z_exp}); var z_no_rim: bool = h.wave_tag_rect.has_area() and h._visible_exp == "" and h._visible_tag == "DEAD STAR -7"
	h.set_wave_marks({"ghost": g, "tag": "", "lethal": true, "exp": z_exp}); var z_no_lethal: bool = not h.wave_tag_rect.has_area() and h._visible_exp == ""
	h.set_wave_marks({"ghost": g, "tag": "", "lethal": false, "exp": {"now": 0, "was": 2, "move": false, "pending": false}})
	check(z_on and z_no_blast and z_no_rim and z_no_lethal and not h.wave_tag_rect.has_area() and h._visible_exp == "" and h.wave_tag_accessible() == "",
		"exp: neutral 0 shows on safe drop and suppresses on blast, DEAD STAR, lethal, or rest")
	var p_exp := {"now": 2, "was": 2, "move": false, "pending": true}
	h.set_wave_marks({"ghost": g, "tag": "", "lethal": false, "exp": p_exp}); var p_blank: bool = not h.wave_tag_rect.has_area() and h._visible_exp == ""
	h.icons.clear(); h.set_wave_marks({"ghost": g, "tag": "", "blast": "SPLASH", "lethal": false, "exp": p_exp}); await _frames(2)
	check(p_blank and h.wave_tag_rect.has_area() and h._visible_exp == "" and not h.icons.is_empty() and str(h.icons[-1][0]) == "SPLASH"
		and h.wave_tag_rect.encloses(h.icons[-1][2]) and h.wave_tag_accessible() == "SPLASH", "exp: pending stays blank while known SPLASH still draws")
	var chips := PackedStringArray(["DIRECT", "FLANK +45%", "COVER -15%"])
	h.set_wave_marks({"ghost": g, "blast": "DIRECT", "lethal": true, "exp": {"now": 1, "was": 3, "move": true, "pending": false}, "chips": chips})
	var s0: bool = h._visible_exp == "3 → 1" and h._visible_tag == sep.join(chips)
	var squeeze := func(w: float) -> void:
		var half: float = w * 0.5 + h.s(5)
		h.walls = [Rect2(0, 0, g.x - half, root.size.y), Rect2(g.x + half, 0, root.size.x, root.size.y)]; h.place_wave_tag()
	squeeze.call(h._wave_tag_size("DIRECT" + sep + "FLANK +45%", true, true, "3 → 1").x); var s1: bool = h._visible_exp == "3 → 1" and h._visible_tag == "DIRECT" + sep + "FLANK +45%"
	squeeze.call(h._wave_tag_size("DIRECT", true, true, "3 → 1").x); var s2: bool = h._visible_exp == "3 → 1" and h._visible_tag == "DIRECT"
	squeeze.call(h._wave_tag_size("DIRECT", true, true, "1").x); var s3: bool = h._visible_exp == "1" and h._visible_tag == "DIRECT" and h.wave_tag_rect.has_area()
	squeeze.call(h._wave_tag_size("", true, true).x); var s4: bool = h._visible_exp == "" and h._visible_tag == "" and h.wave_tag_rect.has_area()
	h.set_wave_marks({"ghost": g, "lethal": false, "exp": {"now": 1, "was": 3, "move": true, "pending": false}, "chips": PackedStringArray(["DEAD STAR -7", "FLANK +45%"])})
	squeeze.call(h._wave_tag_size("DEAD STAR -7", false, false).x); var s5: bool = h.wave_tag_rect.has_area() and h._visible_tag == "DEAD STAR -7" and h._visible_exp == ""
	squeeze.call(h._wave_tag_size("", false, false, "1").x); var s6: bool = h.wave_tag_rect.has_area() and h._visible_tag == "" and h._visible_exp == "1"
	h.walls = []
	check(s0 and s1 and s2 and s3 and s4 and s5 and s6, "exp: pressure sheds move benefits, compacts 3 -> 1, keeps DEAD STAR ahead of non-lethal count, falls back to 1, and keeps lethal + blast glyph")
	var bad := PackedStringArray()
	for res: Vector2i in [Vector2i(1024, 768), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160), Vector2i(3440, 1440)]:
		root.size = res; await _frames(1); var sc_rect := Rect2(Vector2.ZERO, Vector2(res)); var cg := Vector2(res) * 0.5
		for sc: float in [1.0, 1.15, 1.3]:
			UiScale.set_player(sc); h._rebuild(); await _frames(1)
			h.set_wave_marks({}); h.set_wave_marks({"ghost": cg, "tag": "", "lethal": true, "exp": {"now": 2, "was": 3, "move": true, "pending": false}})
			var mr: Rect2 = h.wave_tag_rect
			if not mr.has_area() or h._visible_exp != "3 → 2" or mr.size != h._wave_tag_size("", true, false, "3 → 2") or not sc_rect.encloses(mr) or mr.intersects(h.wave_ghost_box()) or _hits_any(mr, h.hud_blockers()):
				bad.append("%dx%d@%.2f" % [res.x, res.y, sc])
	check(bad.is_empty(), "exp matrix: 5 resolutions x 3 scales seat clear (%s)" % (", ".join(bad) if not bad.is_empty() else "15 of 15"))
	root.size = Vector2i(1920, 1080); UiScale.set_player(1.0); await _frames(1); h._rebuild(); await _frames(1)
	var live := {"ghost": g, "tag": "", "lethal": true, "exp": {"now": 3, "was": 3, "move": false, "pending": false}}
	h.set_wave_marks(live); h.set_wave_marks({}); var clr_empty: bool = not h.wave_tag_rect.has_area() and h._visible_exp == "" and h.wave_tag_accessible() == ""
	h.set_wave_marks(live); h.hide(); var clr_hide: bool = not h.wave_tag_rect.has_area() and h._visible_exp == ""
	h.show(); h.set_wave_marks(live); h.set_phase("enemy", "Enemy turn"); var clr_phase: bool = not h.wave_tag_rect.has_area() and h._visible_exp == ""
	h.set_phase("player", ""); h.set_wave_marks(live); h.reset_encounter()
	check(clr_empty and clr_hide and clr_phase and not h.wave_tag_rect.has_area() and h._visible_exp == "" and h.wave_tag_accessible() == "",
		"exp: clears on empty marks, hide, enemy phase, and encounter reset")


# ---------------------------------------------------------------- 7. the spot, the card and the tag at every UI scale (hybrid)

const SPOT_HALF := Vector2(46, 34)   # design px: a planned spot's screen box (a hex and its ghost at the battle camera)


func _hits_any(r: Rect2, rects: Array) -> bool:
	return rects.any(func(b: Rect2) -> bool: return b.grow(-1.0).intersects(r.grow(-1.0)))


func _check_overlap_scales(h) -> void:
	var screen := Rect2(Vector2.ZERO, Vector2(root.size))
	var ship_at := Vector2(1100, 400)
	var ship_box := Rect2(1050, 360, 100, 80)
	var hov_at := Vector2(1560, 250)
	var hov_box := Rect2(1520, 220, 80, 60)
	var hov := {"id": "e1", "name": "Ashfall Gunship", "side": "enemy", "hp": 40.0, "maxHp": 40.0, "shp": 0.0, "shMax": 0.0,
		"best_hit": 61, "no_shot": "", "verb": "Pin"}
	var text := Battle.exposure_text(2, 1)
	var moved := 0
	var bracketed := 0
	for sc in [0.9, 1.0, 1.1, 1.2, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		for form: String in FORMS:
			var tag := "%s %d%%" % [form, roundi(sc * 100)]
			h.ledger.range_deck = form == "BDB-2"
			h.set_deck_collapsed(form == "H8-5")
			_feed(h, FIRE_COST)
			h.set_wave_marks({})
			h.pin_target(_aimed_card(), ship_at, ship_box)
			h.set_hover_ship(hov, hov_at, hov_box)
			await _frames(1)
			h.update_target_card_anchors(ship_at, hov_at, ship_box, hov_box)
			var natural: Rect2 = h.target_card.pinned_rect()
			# Force a neighboring hull over the normal pill position. The final HUD
			# pass must retain the new seat even without another camera update.
			var pill: Rect2 = h.target_card.hover_rect()
			var obstacle := Rect2(pill.get_center() - Vector2(12, 10), Vector2(24, 20))
			h.plates_root.set_ship("obstacle", obstacle.get_center(), {"odds": -1, "spent": false, "disabled": false, "crippled": false}, false, 100, h.k, 0, obstacle)
			h.update_target_card_anchors(ship_at, hov_at, ship_box, hov_box)
			h._layout()
			var moved_pill: Rect2 = h.target_card.hover_rect()
			check(pill.has_area() and moved_pill.has_area() and not moved_pill.grow(h.s(4)).intersects(obstacle),
				tag + ": final layout keeps the hover pill clear of neighboring hulls")
			h.plates_root.set_ship("obstacle", Vector2.ZERO, {}, false, 100, h.k, 0)
			h.update_target_card_anchors(ship_at, hov_at, ship_box, hov_box)
			# Issue 4269 (Ryan's pick 2A): the card has one seat, centred between the two corners on the deck's baseline.
			var slot: Rect2 = h.ledger.dock_slot
			if form == "BDB-2":   # issue 4830: it stands on the band, from the deck's left margin, and always wide enough for its guns
				check(h.target_card.wide and absf(natural.position.x - h.ledger.rail_r.position.x) <= 1.0 and absf(natural.end.y - slot.end.y) <= 1.0
					and natural.end.y <= h.ledger.sheet_r.position.y and h.ledger.weapons_r.has_area(),
					"%s: the pinned card stands wide over the deck, from its left margin (%s in %s)" % [tag, str(natural), str(slot)])
			else: check(is_equal_approx(natural.end.y, h.ledger.orders_r.end.y) and is_equal_approx(natural.end.y, h.ledger.ship_r.end.y)
				and absf(natural.get_center().x - slot.get_center().x) <= 1.0 and slot.position.x <= natural.position.x and natural.end.x <= slot.end.x,
				"%s: the pinned card sits between the Ship Card and the Orders deck on their baseline (%s in %s)" % [tag, str(natural), str(slot)])
			check(h.battle_frame(false, false).covers.has(natural), "%s: camera framing counts the docked card as a cover" % tag)
			# The first spot lies under the card: the seat holds, and the readout and the tag still keep off the spot.
			var spots: Array = [natural.get_center(), Vector2(810, 490), Vector2(1450, 330), Vector2(420, 300)]
			var card_bad := PackedStringArray()
			var tag_bad := PackedStringArray()
			for i in spots.size() * 2:
				var g: Vector2 = spots[i >> 1]
				var with_bracket := (i & 1) == 1
				# the acting enemy's brackets right over the tag's first choice, so the tag must take another spot
				var bracket := Rect2(g + Vector2(-60, -150) * sc, Vector2(140, 100) * sc) if with_bracket else Rect2()
				var half: Vector2 = SPOT_HALF * sc
				h.set_wave_marks({"ghost": g, "ghost_box": Rect2(g - half, half * 2.0), "tag": text, "lethal": true,
					"arcs": [{"from": Vector2(200, 160), "lethal": true}], "bracket": bracket})
				h.update_target_card_anchors(ship_at, hov_at, ship_box, hov_box)
				h.place_wave_tag()
				var keep: Rect2 = h.wave_ghost_box()
				var card_r: Rect2 = h.target_card.pinned_rect()
				var pill_r: Rect2 = h.target_card.hover_rect()
				var deck: Array = h.ledger.blockers
				var t: Rect2 = h.wave_tag_rect
				var where := "%s%s" % [str(g.round()), " +brackets" if with_bracket else ""]
				if card_r != natural or card_r.intersects(ship_box) or _hits_any(card_r, deck) or not pill_r.has_area() \
						or pill_r.intersects(keep) or pill_r.intersects(card_r) or pill_r.intersects(ship_box) or _hits_any(pill_r, deck):
					card_bad.append("%s card %s pill %s spot %s" % [where, str(card_r), str(pill_r), str(keep)])
				if not t.has_area() or not screen.encloses(t) or t.intersects(keep) or t.intersects(card_r) or t.intersects(pill_r) \
						or _hits_any(t, deck) or (with_bracket and t.intersects(bracket)):
					tag_bad.append("%s tag %s" % [where, str(t)])
				var first_choice: Rect2 = h.wave_tag_box(g, text, true, [], [], keep)
				bracketed += int(with_bracket)
				if with_bracket and t.has_area() and first_choice.intersects(bracket) and t != first_choice:
					moved += 1
			check(card_bad.is_empty(), "%s: the pinned card holds its seat clear of the deck and the target, and the hover readout keeps off the spot, the card and the deck (%s)" % [
				tag, ", ".join(card_bad) if not card_bad.is_empty() else "8 of 8"])
			check(tag_bad.is_empty(), "%s: the exposure tag sits clear of the spot, the deck, the card, the readout and the brackets (%s)" % [tag,
				", ".join(tag_bad) if not tag_bad.is_empty() else "8 of 8"])
			h.clear_hover_ship()
			h.unpin_target()
			h.set_wave_marks({})
	check(moved == bracketed and moved == 60, "tag: with the brackets over its first choice the tag takes another spot round the planned spot (%d of %d)" % [moved, bracketed])
	# Issue 4030 R3 (130% squeezed placement regression, the hover readout's placement since issue 4269): even when a
	# 676x590 plate cannot clear every HUD panel, both hard keepouts (ship_box and keep_spot) stay strictly clear and _place_rect returns exact integer pixels (no post-test
	# rounding drift back onto a blocker).
	var tc_sq = h.target_card
	tc_sq.set_scale_k(1.3)
	var sq_area := Rect2(13.0, 13.0, 1894.0, 1054.0)
	var sq_sz := Vector2(676.0, 590.0)
	var sq_ship := Rect2(1050.0, 360.0, 100.0, 80.0)
	var sq_spot := Rect2(560.0, 440.0, 119.6, 88.4)
	var sq_hud := [Rect2(0.0, 0.0, 1920.0, 96.0), Rect2(0.0, 720.0, 1920.0, 360.0), Rect2(1500.0, 96.0, 420.0, 624.0)]
	tc_sq.keep_spot = sq_spot
	var sq_r: Rect2 = tc_sq._place_rect(sq_sz, sq_ship.get_center(), sq_ship, sq_area, sq_hud, tc_sq.px(14))
	tc_sq.keep_spot = Rect2()
	tc_sq.set_scale_k(1.0)
	check(sq_r.position == sq_r.position.round() and not sq_r.intersects(sq_ship) and not sq_r.intersects(sq_spot)
		and Rect2(Vector2.ZERO, Vector2(1920, 1080)).encloses(sq_r),
		"card R3 130%% squeeze: exact integer position (%s), strictly clear of ship_box and keep_spot even when a HUD panel yields" % str(sq_r))
	UiScale.set_player(1.0)
	h._rebuild()
	h.set_deck_collapsed(false)
	_feed(h, FIRE_COST)
	await _frames(1)
	# Try alternate positions around plates. A covered board has no safe position. No
	# clear spot at all means no tag.
	var at := Vector2(900, 420)
	var first: Rect2 = h.wave_tag_box(at, text, true)
	var off_plate: Rect2 = h.wave_tag_box(at, text, true, [], [first])
	check(first.has_area() and off_plate.has_area() and not off_plate.intersects(first), "tag: a ship plate over its first spot moves it (%s to %s)" % [str(first), str(off_plate)])
	check(not h.wave_tag_box(at, text, true, [], [screen]).has_area(), "tag: plates everywhere suppress the hint")
	check(not h.wave_tag_box(at, text, true, [screen]).has_area(), "tag: no clear spot shows no tag (never over the deck or the card)")


# ---------------------------------------------------------------- 6. the live battle

func _battle_idle(b) -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" \
		and not b._threat_busy


func _wait_battle_idle(b, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not _battle_idle(b) and Time.get_ticks_msec() - t0 < ms:
		await process_frame
	await _frames(6)


func _wait_threat(b, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not b._threat_current() and Time.get_ticks_msec() - t0 < ms:
		b._overlay()
		await process_frame
	await _wait_battle_idle(b, ms)


# What a failed exposure read depended on, so a timing failure names its cause.
static func _threat_state(b, want_keys: Array) -> String:
	return "map ver %d, rules ver %d, current %s, worker busy %s, busy %s, thinking %s, batches %d, phase %s, tag keys %s, plan keys %s" % [
		int(b._threat_version), int(b.api.version), str(b._threat_current()), str(b._threat_busy), str(b.busy), str(b.thinking),
		(b.batches as Array).size(), str(b.api.phase), str(b._ghost_threat.get("keys", [])), str(want_keys)]


static func _row_marked(wo: Dictionary) -> bool:
	var lv := ["full", "part", "stop"]
	return str(wo.get("sh_mark", "")) in lv and str(wo.get("arm_mark", "")) in lv and wo.has("sh_take") and wo.has("hl_take")


func _check_live_battle() -> void:
	var b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_battle_idle(b, 120000)
	check(_battle_idle(b), "live: reached the player turn")
	if not _battle_idle(b):
		b.free()
		return
	# The opening beat holds for OPEN_HOLD seconds of wall clock (a key or a click ends it: _end_opening), and the first UI
	# pass after it opens the battle-start role prompt once (_sync_ask, api.roles_open), which moves the rules version on
	# even when no prompt opens. Both belong to the battle start, not to hovering or planning: let them happen before the
	# set-up and the 9.9 snapshot, so the snapshot never races the banner (1 run in 3 failed before this).
	b._end_opening()
	b._sync_ask()
	await _frames(2)
	await _wait_battle_idle(b, 10000)
	check(not b.opening and b.roles_opened, "live: the opening beat and the battle-start role prompt are over before the read-only snapshot")
	check(b.sel != "" and b._reach_sel == b.sel and b._reach_ver == int(b.api.version), "live: battle-start role prompt keeps first ship reach fresh (%s %d/%d)" % [b._reach_sel, b._reach_ver, int(b.api.version)])
	b.cine = "off"
	b.follow = false
	var cell := {b.board.key(2, 6): true}
	b.board.set_arrival(cell)
	b.board.set_pursuit(cell)
	for alpha in [0.0, 0.5, 1.0]:
		b.board.set_cut_overlay_alpha(alpha)
		for edge in [b.board.arrival_edge, b.board.pursuit_edge]:
			check(edge.material_override.get_shader_parameter("cut_overlay_alpha") == alpha,
				"live: %s tracks kill cut opacity %.1f" % [edge.name, alpha])
	b.board.set_arrival({})
	b.board.set_pursuit({})
	# Test set-up (before the read-only snapshot): an enemy three hexes ahead of the first player ship, no terrain.
	var rules = b.api.R
	# the player ship with the most distinct fans (arc and range), so a hovered row has others to dim
	var shooter: Dictionary = rules.caps("player")[0]
	var fan_n := 0
	for c in rules.caps("player"):
		var kinds := {}
		for w in c["weapons"]:
			if str(w.get("k", "")) != "flak" and Battle.ARC_SPAN.has(str(w["arc"])):   # a turret draws no fan
				kinds["%s%d" % [str(w["arc"]), int(w["r"])]] = true
		if kinds.size() > fan_n:
			fan_n = kinds.size()
			shooter = c
	if fan_n < 2:
		for w in shooter["weapons"]:
			if str(w.get("k", "")) != "flak" and not Battle.ARC_SPAN.has(str(w["arc"])):
				w["arc"] = "P"   # test set-up only: a second fan for the hover to dim
				fan_n = 2
				break
	var foe: Dictionary = rules.caps("enemy")[0]
	rules.B["terrain"].clear()
	var dir: Array = rules.DIRS[int(shooter["facing"])]
	foe["q"] = int(shooter["q"]) + 3 * int(dir[0])
	foe["r"] = int(shooter["r"]) + 3 * int(dir[1])
	b.api.version += 1   # the moved foe is a new position: the rules API's threat map is cached per version
	b.V = b.api.view()
	b._index_view()
	b._sync(b.V)
	var sid := str(shooter["id"])
	var foe_id := str(foe["id"])
	b.select(sid, "roster")
	await _wait_battle_idle(b, 10000)
	b.cam.t = b._pos(foe_id).lerp(b._pos(sid), 0.5)
	b.cam.r = 120.0
	b.cam.snap()
	await _wait_threat(b, 30000)
	check(b._threat_current(), "live: the threat map is in for this rules version")
	var vs := Vector2(root.size)
	var view_before := JSON.stringify(b.api.view())
	var rng_before: int = b.api.R.rng.rng_s
	var ver_before := int(b.api.version)
	var u: Dictionary = b.VU[sid]

	# 2. the spot's exposure against the danger counts
	var pick := ""
	for k in b.reach_map:
		var st0 = b._hover_state(k)
		var hq := int(st0.q)
		var hr := int(st0.r)
		if b._unit_at(hq, hr).is_empty() and b._foot_danger(b._pose_foot(u, st0)) > 0:
			pick = k
			break
	check(pick != "", "live: the foe three hexes ahead threatens some move hex (the tag and arcs get real attackers)")
	if pick == "":
		for k in b.reach_map:
			var st1 = b._hover_state(k)
			if b._unit_at(int(st1.q), int(st1.r)).is_empty():
				pick = k
				break
	check(pick != "", "live: a free move hex to hover")
	var st = b._hover_state(pick)
	b.hover = Vector2i(int(st.q), int(st.r))
	b._overlay()
	var gt: Dictionary = b._ghost_threat
	var want_now: int = b._foot_danger(b._pose_foot(u, st))
	check(not gt.is_empty() and int(gt.now) == want_now and int(gt.was) == b._danger_at(u),
		"live: the hovered spot's exposure matches the danger counts (%s now %d, was %d)" % [pick, want_now, b._danger_at(u)])
	b._wave_marks(vs)
	var wm: Dictionary = b.hud.wave_marks()
	var expected := Battle.movement_chips(rules, shooter, st, gt)
	var exp_m: Dictionary = wm.get("exp", {})
	var tag_ok: bool = str(wm.get("tag", "")) == " · ".join(expected) and expected.size() <= (3 if gt.lethal else 2) and int(exp_m.get("now", -1)) == want_now and int(exp_m.get("was", -1)) == b._danger_at(u) and bool(exp_m.get("move", false)) and not bool(exp_m.get("pending", true))
	var seen_ids: Array = (gt.ids as Array).filter(func(id): return is_instance_valid(b.views.get(id)) and not b.views[id].dead and b.views[id].visible)
	check(wm.has("ghost") and tag_ok and (wm.get("arcs", []) as Array).size() == seen_ids.size() and (want_now == 0 or not seen_ids.is_empty()),
		"live: the world tag, exp figure and one arc per reaching enemy (%s, %d arcs)" % [str(wm.get("tag", "")), (wm.get("arcs", []) as Array).size()])
	var lethal_arcs := (wm.get("arcs", []) as Array).filter(func(a): return bool(a.lethal))
	check(lethal_arcs.all(func(a): return str(a.id) in gt.lethal_ids) and (not bool(wm.get("lethal", false)) or bool(gt.lethal)),
		"live: only a potentially lethal arc takes the warning")
	var foot2: Array = b.api.R.footAt(int(st.q), int(st.r), int(st.f))
	var keys2: Array = foot2.map(func(x): return b.board.key(x.q, x.r))
	check(foot2.size() == 2 and Battle.ghost_exposure(keys2, [], b._danger_attackers, b._threat_cache).now == b._foot_danger(foot2),
		"live: a two-hex footprint's exposure matches _foot_danger (%d)" % b._foot_danger(foot2))
	var tv: int = b._threat_version
	b._threat_version = -1
	b._overlay()
	b._wave_marks(vs)
	var pm: Dictionary = b.hud.wave_marks()
	check(not b._ghost_threat.is_empty() and bool(pm.get("exp", {}).get("pending", false)) and b.hud._visible_exp == "" and not str(pm.get("tag", "")).contains("can fire"), "live: movement survives unavailable threat data without inventing exposure")
	# Inject the public view only. No rules lock exists, and the gun map is still stale.
	b.V.locked_blast = {"shooter": foe_id, "center": {"q": st.q, "r": st.r}, "due_round": 2}
	b._index_view()
	b._overlay()
	b._wave_marks(vs)
	var announced: Dictionary = b.hud.wave_marks()
	check(announced.get("blast") == "DIRECT" and announced.arcs.is_empty() and bool(announced.get("exp", {}).get("pending", false)) and b.hud._visible_exp == "" and not announced.tag.contains("Safe"), "live: only the public lock drives the warning")
	var mesh := b._blast_rim.mesh as ArrayMesh
	var outside := 0
	for rim_hex: Vector2i in b._rim_hexes:
		if rim_hex != b._rim_hexes[0]:
			for d: Vector2i in Battle._HEX_DIRS:
				if rim_hex + d not in b._rim_hexes: outside += 1
	check(mesh.surface_get_array_len(0) == 6 * (6 + 4 + outside * 2), "live: inner hex, four ticks and paired dashes on exposed edges only")
	var motion: bool = b.reduce_motion
	var flashing: bool = b.reduce_flashing
	for calm in [[true, false], [false, true], [true, true]]:
		b.reduce_motion = calm[0]
		b.reduce_flashing = calm[1]
		b._overlay()
		b._wave_marks(vs)
		check(b._blast_rim.mesh == mesh and b.hud.wave_marks() == announced, "live: static blast under comfort switches %s" % [calm])
	b.reduce_motion = motion
	b.reduce_flashing = flashing
	b._ghost_threat.ver -= 1
	b._wave_marks(vs)
	check(not b.hud.wave_marks().has("tag") and not b.hud.wave_marks().has("exp"), "live: a stale version clears the tag and exp")
	b._overlay()
	b.VU[foe_id].dead = true
	b._wave_marks(vs)
	check(not b.hud.wave_marks().has("blast"), "live: shooter death drops the warning immediately")
	b.VU[foe_id].dead = false
	b.V.locked_blast = {}
	b._index_view()
	b._threat_version = tv
	b._overlay()
	check(not b._blast_rim.visible, "live: no stale outline after the lock is gone")

	# 3. plan the move, then the single-weapon hover
	b._on_click()
	await _frames(1)
	check(b.plan != null and b.plan_k == pick, "live: a click on the hex plans the move")
	b._overlay()
	var plan_keys: Array = b._pose_foot(u, b.plan).map(func(x): return b.board.key(x.q, x.r))
	check(not b._ghost_threat.is_empty() and b._ghost_threat.keys == plan_keys,
		"live: the plan's ghost carries the exposure (%s)" % _threat_state(b, plan_keys))
	var gun := -1
	for w in u["weapons"]:
		if w["ready"] and str(w["kind"]) != "flak":
			gun = int(w["i"])
			break
	var plan_before = b.plan.duplicate(true)
	var armed_before: int = b.armed
	b.hud.weapon_hover.emit(gun)
	check(b.fan_focus == gun and b.fan_shown.any(func(f): return int(f.i) == gun and not bool(f.dim))
		and b.fan_shown.filter(func(f): return not bool(f.dim)).size() == 1,
		"live: hovering weapon row %d draws its fan alone at full strength (%s)" % [gun, str(b.fan_shown)])
	var gw: Dictionary = (u["weapons"] as Array).filter(func(w): return int(w["i"]) == gun)[0]
	var want_span: Array = Battle.focus_span(str(gw["arc"]), str(gw["kind"]), b._chaser(sid))
	var exact: Array = b.fan_shown.filter(func(f): return bool(f.get("exact", false)))
	check(exact.size() == 1 and int(exact[0].i) == gun and exact[0].span == want_span and int(exact[0].range) == int(gw["range"])
		and is_instance_valid(b.fan_root) and b.ghost.visible and b.fan_root.get_parent() == b.ghost,
		"live: the hovered gun draws its exact legal sector (%s arc %s, range %d) from the planned ghost" % [str(gw["arc"]), str(want_span), int(gw["range"])])
	b.hud.weapon_hover.emit(-1)
	check(b.fan_focus == -1 and b.fan_shown.all(func(f): return not bool(f.dim) and not bool(f.get("exact", false))),
		"live: leaving the row brings every fan back in its overview shape")
	var arcs_was: bool = b.arcs_on
	b.arcs_on = true
	b._overlay()
	var all_fans: int = b.fan_shown.size()
	b.hud.weapon_hover.emit(gun)
	check(all_fans >= mini(2, fan_n) and b.fan_shown.size() == all_fans and b.fan_shown.filter(func(f): return not bool(f.dim)).size() == 1
		and b.fan_shown.any(func(f): return int(f.i) == gun and not bool(f.dim) and bool(f.get("exact", false)))
		and b.fan_shown.filter(func(f): return bool(f.get("exact", false))).size() == 1,
		"live: with firing arcs on, the hovered gun's exact sector stays bright and the other %d overview fans dim, never vanish" % (all_fans - 1))
	b.hud.weapon_hover.emit(-1)
	b.arcs_on = arcs_was
	b._overlay()
	check(b.plan == plan_before and b.armed == armed_before and b.aims.is_empty(), "live: a weapon-row hover changes no plan, aim or armed gun")
	b.hud.action.emit("arm", gun)
	var prompt: Array = _deck_items(b.hud).filter(func(it): return it.role in ["armed", "armed_hint"]).map(func(it): return it.t)
	check(b.armed == gun and b.plan == plan_before and prompt == [str(gw.name) + " armed", "Click enemy in arc to aim"]
		and _deck_items(b.hud).filter(func(it): return it.role == "key").map(func(it): return it.t) == [str(gun + 1)],
		"live: arming a row over a move shows the gun, its number and the aim instruction, even with tips off")
	b._on_key(KEY_1 + gun)
	check(b.armed == -1 and not _deck_items(b.hud).any(func(it): return it.role in ["armed", "armed_hint"]),
		"live: the same gun's number restores all guns and clears the prompt")

	# verbs, returns, marks and the cue
	var hov: Dictionary = b._hover_ship_info(foe_id)
	var bears: bool = not b._firing_set(foe_id).is_empty()
	check(str(hov.get("verb", "")) == ("Aim" if bears else str(hov.get("verb", ""))) and str(hov.get("verb", "")) != "",
		"live: the hover verb says what a click does (%s)" % str(hov.get("verb", "")))
	b.hover = Vector2i(int(foe["q"]), int(foe["r"]))
	b._on_click()
	await _frames(1)
	var info: Dictionary = b._target_info(foe_id)
	var aimed_now: bool = b._aimed(foe_id) or (b.atk != null and b.target == foe_id)
	check(b._click_verb(foe_id) == ("Fire" if aimed_now else "Unpin") and b.hud.target_card.has_fire_plan() == aimed_now
		and not b.hud.target_card.fire_rect.has_area(),
		"live: the second click and consolidated Fire plan agree, with no duplicate floating card Fire button")
	var ret: Dictionary = info.get("returns", {})
	var sst = b._shot_state(foe_id)
	var me = b.api.R.stateView(b.api.unit(sid), sst) if sst != null else b.api.unit(sid)
	var fr = b.api.unit(foe_id)
	var best := -1.0
	var reach_n := 0
	for w in fr["weapons"]:
		if str(w.get("k", "")) != "flak" and rules.le(w.get("off"), 1) and rules.le(w.get("cdLeft"), 1) and rules.inReach(fr, w, me):
			reach_n += 1
			best = maxf(best, float(rules.hitChance(fr, w, me)))
	check((reach_n == 0 and ret.is_empty()) or (not ret.is_empty() and int(ret.guns) == reach_n
		and is_equal_approx(float(rules.hitChance(fr, fr["weapons"][int(ret.wi)], me)), best)),
		"live: RETURNS FIRE matches the rules read directly (%d guns reach, best %.0f%%, card %s)" % [reach_n, best, str(ret)])
	var ready_rows: Array = (info.get("weapon_odds", []) as Array).filter(func(wo): return bool(wo.get("ready_fire", false)))
	check(ready_rows.all(_row_marked), "live: every bearing gun carries its SH and ARM marks and its takes")
	var fc := TargetCard.forecast_for(info)
	if not ready_rows.is_empty():
		var hl := 0.0
		for wo in ready_rows:
			hl += float(wo.hl_take)
		var want_after := maxf(0.0, roundf(float(info.hp) - hl)) if float(info.hp) - hl >= 1.0 else 0.0
		check(is_equal_approx(float(fc.hull.after), want_after), "live: the hull forecast is the hull less the guns' expected hull damage (%.0f)" % want_after)
	if not b.aims.is_empty() or b.atk != null:
		var card: Dictionary = b._card_info()
		var keeps: bool = rules.canFade(b.api.unit(sid))
		var cost := str(card.get("consequence", ""))
		check(str(card.get("cue", "")) == "" and (cost == FIRE_COST or (keeps and cost == "Firing can't be undone.")),
			"live: the card hands Confirm's hover what firing costs this ship, and no cue (%s)" % cost)

	# 4. the acting enemy's brackets and the cut-in guard
	b.hud.set_phase("enemy", "Enemy turn", 0.5, b._enemy_actor_info(foe_id))
	b._wave_marks(vs)
	var bm: Dictionary = b.hud.wave_marks()
	check(Rect2(bm.get("bracket", Rect2())).has_area() and str(bm.get("actor", "")) == foe_id, "live: the acting enemy gets the ivory corner brackets")
	b.cine_saved = {"cut": true}
	b._wave_marks(vs)
	check(b.hud.wave_marks().is_empty(), "live: no world marks during a cut-in")
	b.cine_saved = {}
	b.hud.set_phase("player", "", -1.0, {})

	b.hover = Vector2i(int(st.q), int(st.r))
	b.V.locked_blast = {"shooter": foe_id, "center": {"q": st.q, "r": st.r}, "due_round": 2}
	b._index_view()
	b._overlay()
	b._wave_marks(vs)
	check(b.hud.wave_marks().get("blast") == "DIRECT", "live: the planned move carries its warning")
	b._cancel("esc")
	check(not b.hud.wave_marks().has("tag"), "live: cancel clears the cannon cue before another frame")
	b._wave_marks(vs)
	check(b._ghost_threat.is_empty() and str(b.hud.wave_marks().get("tag", "")) == ("" if rules.hdist(shooter, st) > 1 else "SPLASH"), "live: cancelling clears movement chips immediately")
	b.V.locked_blast = {}
	b._index_view()
	b._overlay(); b._wave_marks(vs); check(not b.hud.wave_marks().has("tag"), "live: clearing the lock leaves safe ground with no tag")

	# 9.9: hovering, pinning, planning and the forecasts never touch the rules
	var view_same: bool = JSON.stringify(b.api.view()) == view_before
	check(view_same and int(b.api.R.rng.rng_s) == rng_before and int(b.api.version) == ver_before,
		"live: none of it changed the rules state, the RNG or the version (RULEBOOK 9.9) (view %s, rng %d was %d, version %d was %d, phase %s, halted '%s')"
			% ["same" if view_same else "changed", int(b.api.R.rng.rng_s), rng_before, int(b.api.version), ver_before, str(b.api.phase), str(b.api.halted)])
	await _check_at_rest_exposure(b, sid, foe_id, pick, vs)
	await _check_marked_ship(b, sid, foe_id)
	_check_focused_edges(b)
	await _check_entry_edges(b, pick)
	await _check_hover_mini_card(b, sid, foe_id, pick)
	await _check_switches(b, foe_id)
	await _check_cinematic(b, pick)
	_check_float_modes(b, foe_id)
	await _check_after_the_fight(b, foe_id)
	b.queue_free()
	await _frames(3)


func _check_at_rest_exposure(b, sid: String, foe_id: String, pick: String, vs: Vector2) -> void:
	var rules = b.api.R; var sh: Dictionary = b.api.unit(sid); var foe: Dictionary = b.api.unit(foe_id); var saved := [rules.B.get("alt", true), sh["hp"], sh["cls"], sh["facing"], sh.get("turnsLeft", 1), b._danger_attackers.duplicate(true), b._threat_cache.duplicate(true), b._threat_version]
	b.inspect = ""; b._cancel("esc"); b.hover = Vector2i(99999, 99999); var sync_rest := func() -> Dictionary: b.V = b.api.view(); b._index_view(); b._overlay(); b._wave_marks(vs); return b.hud.wave_marks()
	var u_key: String = b.board.key(int(sh["q"]), int(sh["r"])); var cut: float = 1.0 - clampf(float(rules.effectiveDefenses(sh).armor), 0.0, 1.0); var ceil_f: float = b._raw_gun_ceiling(foe_id); var shell_dmg: float = rules.novaDamage(foe, sh, {"q": int(sh["q"]), "r": int(sh["r"])})
	b._danger_attackers = {}; b._threat_cache = {}; b._threat_version = int(b.api.version); var wm: Dictionary = sync_rest.call(); var hbox: Rect2 = b._ship_hull_box(b.views[sid], vs)
	check(b._ghost_threat.is_empty() and not b._rest_threat.is_empty() and wm.get("exp", {}) == {"now": 0, "was": 0, "move": false, "pending": false} and not wm.has("tag") and not bool(wm.get("lethal", false)) and (wm.get("arcs", []) as Array).is_empty() and not b.hud.wave_tag_rect.has_area() and b.hud._visible_exp == "" and (not hbox.has_area() or Rect2(wm.get("ghost_box", Rect2())).encloses(hbox)), "rest: silence at zero while standing and hull box merged")
	sh["hp"] = ceil_f * cut; b._danger_attackers = {u_key: [foe_id, foe_id]}; b._threat_cache = {u_key: ceil_f}; wm = sync_rest.call()
	var eq_ok: bool = int(wm.get("exp", {}).get("now", -1)) == 1 and not bool(wm.get("exp", {}).get("move", true)) and bool(wm.get("lethal", false)) and not wm.has("tag") and (wm.get("arcs", []) as Array).size() == 1 and b.hud._visible_exp == "1" and b.hud._visible_tag == "" and b.hud.wave_tag_rect.has_area()
	sh["hp"] = ceil_f * cut + 1.0; wm = sync_rest.call(); check(eq_ok and not bool(wm.get("lethal", false)), "rest: gun-only lethal with empty tag, hull equality, and duplicate dedup")
	b._danger_attackers = {}; b._threat_cache = {}; sh["hp"] = shell_dmg * cut; var lock_at := {"shooter": foe_id, "center": {"q": int(sh["q"]), "r": int(sh["r"])}, "due_round": 2}; var sync_lock := func() -> Dictionary: b.V = b.api.view(); b.V["locked_blast"] = lock_at; b._index_view(); b._overlay(); b._wave_marks(vs); return b.hud.wave_marks()
	wm = sync_lock.call(); var shell_ok: bool = wm.get("blast") == "DIRECT" and bool(wm.get("lethal", false)) and b.hud._visible_exp == "" and b.hud._visible_tag == "DIRECT"
	sh["hp"] = (shell_dmg + ceil_f) * cut; b._danger_attackers = {u_key: [foe_id]}; b._threat_cache = {u_key: ceil_f}; wm = sync_lock.call()
	var comb_ok: bool = not bool(b._rest_threat.get("lethal", true)) and bool(b._rest_threat.get("blast", {}).get("lethal", false)) and bool(wm.get("lethal", false)) and int(wm.get("exp", {}).get("now", -1)) == 1 and wm.get("blast") == "DIRECT"
	b._threat_version = -1; b._overlay(); b._wave_marks(vs); wm = b.hud.wave_marks(); var pend_ok: bool = bool(wm.get("exp", {}).get("pending", false)) and (wm.get("arcs", []) as Array).is_empty() and b.hud._visible_exp == "" and wm.get("blast") == "DIRECT"
	b._rest_threat["ver"] = int(b._rest_threat["ver"]) - 1; b._wave_marks(vs); var stale_ok: bool = b._rest_threat.is_empty() and not b.hud.wave_marks().has("exp"); b._threat_version = int(b.api.version); b.V["locked_blast"] = {}
	check(shell_ok and comb_ok and pend_ok and stale_ok, "rest: shell alone, combined lethal, pending blank with live blast, and stale clear")
	sh["cls"] = str(rules.TWO_HEX_CLS.keys()[0]); sh["turnsLeft"] = 2; sh["hp"] = float(saved[1]); var f0 := int(sh["facing"])
	for fi in 6:
		if rules.footFits(sh, sh["q"], sh["r"], fi) and rules.footFits(sh, sh["q"], sh["r"], (fi + 1) % 6): f0 = fi; break
	var f1 := (f0 + 1) % 6; sh["facing"] = f0; var bow0: Dictionary = rules.footAt(int(sh["q"]), int(sh["r"]), f0)[1]; var bow1: Dictionary = rules.footAt(int(sh["q"]), int(sh["r"]), f1)[1]; var bk0: String = b.board.key(int(bow0["q"]), int(bow0["r"])); var bk1: String = b.board.key(int(bow1["q"]), int(bow1["r"]))
	b._danger_attackers = {bk1: [foe_id]}; b._threat_cache = {bk1: ceil_f}; sync_rest.call(); var piv_before: bool = int(b._rest_threat.get("now", -1)) == 0; b._rotate(1); b._wave_marks(vs); wm = b.hud.wave_marks()
	var piv_in: bool = b.plan != null and not b._ghost_threat.is_empty() and b._rest_threat.is_empty() and int(wm.get("exp", {}).get("was", -1)) == 0 and int(wm.get("exp", {}).get("now", -1)) == 1 and bool(wm.get("exp", {}).get("move", false)) and b.hud._visible_exp == "0 → 1"
	b._danger_attackers = {bk0: [foe_id]}; b._threat_cache = {bk0: ceil_f}; b._overlay(); b._wave_marks(vs); wm = b.hud.wave_marks(); var piv_out: bool = int(wm.get("exp", {}).get("was", -1)) == 1 and int(wm.get("exp", {}).get("now", -1)) == 0 and b.hud._visible_exp == "0" and b.hud._visible_exp_neutral; b._cancel("esc")
	check(piv_before and piv_in and piv_out and b._ghost_threat.is_empty() and int(b._rest_threat.get("now", -1)) == 1, "rest: 2-hex pivot in place updates exposure and cancel restores rest")
	sh["cls"] = saved[2]; sh["facing"] = saved[3]; sh["turnsLeft"] = saved[4]; b._danger_attackers = {u_key: [foe_id]}; b._threat_cache = {u_key: ceil_f}; sync_rest.call(); b._update_reach()
	b.inspect = foe_id; b._overlay(); var y_ins: bool = b._rest_threat.is_empty(); b.inspect = ""; b.armed = 0; b._overlay(); var y_arm: bool = b._rest_threat.is_empty(); b.armed = -1; b.mode = "ram"; b._overlay(); var y_mod: bool = b._rest_threat.is_empty(); b.mode = ""; b.target = foe_id; b._overlay(); var y_aim: bool = b._rest_threat.is_empty(); b.target = ""
	b._hud_pin_target(b._ship_card_info(foe_id), b._ship_screen_pos(foe_id)); b._overlay(); var y_pin: bool = b._rest_threat.is_empty(); b._hud_unpin_target(); check(y_ins and y_arm and y_mod and y_pin and y_aim, "rest: yields on inspect, armed, mode, pin, and aim")
	var enemies: Array = rules.caps("enemy"); var burn_foe: Dictionary = enemies[1]; var burn_id := str(burn_foe["id"]); var ind_foe: Dictionary = enemies[-1]; var ind_id := str(ind_foe["id"]); var b_pos := [int(burn_foe["q"]), int(burn_foe["r"])]; var c_pos := [int(ind_foe["q"]), int(ind_foe["r"])]
	var place_foe := func(fu: Dictionary, fid: String, want_burn: bool) -> void:
		if b._firing_set(fid).is_empty() and (b._attack_move(fid) != null) == want_burn: return
		var hxs: Array = b.V["hexes"].duplicate(); hxs.reverse()
		for hx in hxs:
			var hq := int(hx["q"]); var hr := int(hx["r"])
			if not b.reach_map.has(b.board.key(hq, hr)) and b._unit_at(hq, hr).is_empty() and rules.footFits(fu, hq, hr, int(fu["facing"])):
				fu["q"] = hq; fu["r"] = hr
				if b._firing_set(fid).is_empty() and (b._attack_move(fid) != null) == want_burn: break
		b.V = b.api.view(); b._index_view(); b._update_reach()
	place_foe.call(burn_foe, burn_id, true); place_foe.call(ind_foe, ind_id, false)
	var stat_guns: Array = b._firing_set(foe_id); var aim_k := pick
	for rk: String in b.reach_map:
		var rst: Dictionary = b._hover_state(rk)
		if b._unit_at(int(rst["q"]), int(rst["r"])).is_empty() and stat_guns.any(func(wi: int) -> bool: return b.api.in_reach(sid, wi, foe_id, rst)): aim_k = rk; break
	var st_p: Dictionary = b._hover_state(aim_k); var aim_ok := not stat_guns.is_empty()
	var click_at := func(d: Dictionary) -> void: b.hover = Vector2i(int(d["q"]), int(d["r"])); b._on_click()
	var rest_pub := func() -> bool: b._wave_marks(vs); var m: Dictionary = b.hud.wave_marks(); return b.plan == null and b.aims.is_empty() and b._pinned_uid == "" and b.inspect == "" and b._ghost_threat.is_empty() and not b._rest_threat.is_empty() and int(m.get("exp", {}).get("now", -1)) == 1 and (m.get("arcs", []) as Array).size() == 1 and b.hud._visible_exp == "1"
	var aim_plan := func(reopen: bool) -> bool:
		click_at.call(st_p); click_at.call(foe); var ok_r := true
		if reopen: b.hover = Vector2i(99999, 99999); b._on_click(); ok_r = b._pinned_uid == "" and b.inspect == "" and b._aimed(foe_id); click_at.call(foe)
		b._clear_board_hover(); return ok_r and b.plan != null and b._aimed(foe_id) and b._pinned_uid == foe_id and b.inspect == foe_id and not b._ghost_threat.is_empty() and b._rest_threat.is_empty()
	for reopen: bool in [false, true]:
		aim_ok = aim_ok and aim_plan.call(reopen); b._on_key(KEY_BACKSPACE); aim_ok = aim_ok and b.plan != null and b.aims.is_empty() and b._pinned_uid == "" and b.inspect == "" and not b._ghost_threat.is_empty() and b._rest_threat.is_empty()
		b._on_key(KEY_BACKSPACE); aim_ok = aim_ok and rest_pub.call() and aim_plan.call(reopen); b._on_key(KEY_ESCAPE); aim_ok = aim_ok and rest_pub.call()
	var burn_retarget := func() -> bool: click_at.call(burn_foe); var s1: bool = b.atk != null and b.target == burn_id and b._pinned_uid == burn_id and b.inspect == burn_id; click_at.call(st_p); var s2: bool = b.atk == null and b.plan != null and b._pinned_uid == "" and b.inspect == ""; click_at.call(foe); b._clear_board_hover(); return s1 and s2 and b._aimed(foe_id) and b._pinned_uid == foe_id and b.inspect == foe_id
	aim_ok = aim_ok and burn_retarget.call(); b._on_key(KEY_ESCAPE); aim_ok = aim_ok and rest_pub.call() and burn_retarget.call()
	b._on_key(KEY_BACKSPACE); aim_ok = aim_ok and b.plan != null and b.aims.is_empty() and b._pinned_uid == "" and b.inspect == ""; b._on_key(KEY_BACKSPACE); aim_ok = aim_ok and b.atk != null and b.target == burn_id and b._pinned_uid == burn_id and b.inspect == burn_id; b._on_key(KEY_BACKSPACE); aim_ok = aim_ok and rest_pub.call()
	click_at.call(ind_foe); var r4: bool = b.plan == null and b.aims.is_empty() and b.atk == null and b._pinned_uid == ind_id and b.inspect == ind_id and b._rest_threat.is_empty(); click_at.call(foe); r4 = r4 and b._aimed(foe_id) and b._pinned_uid == foe_id and b.inspect == foe_id
	click_at.call(burn_foe); r4 = r4 and b._aimed(foe_id) and b.aims.size() == 1 and b._pinned_uid == burn_id and b.inspect == burn_id; click_at.call(st_p); r4 = r4 and b.plan != null and b._aimed(foe_id) and b._pinned_uid == foe_id and b.inspect == foe_id
	click_at.call(ind_foe); b._clear_board_hover(); r4 = r4 and b.plan != null and b._aimed(foe_id) and b._pinned_uid == ind_id and b.inspect == ind_id; b._on_key(KEY_BACKSPACE); r4 = r4 and b.plan == null and b._aimed(foe_id) and b._pinned_uid == burn_id and b.inspect == burn_id
	b._on_key(KEY_BACKSPACE); b._wave_marks(vs); r4 = r4 and b.plan == null and b.aims.is_empty() and b._pinned_uid == ind_id and b.inspect == ind_id and b._rest_threat.is_empty() and not b.hud.wave_marks().has("exp") and b.hud._visible_exp == ""; b._on_action("close_target", ind_id); aim_ok = aim_ok and r4 and rest_pub.call()
	burn_foe["q"] = b_pos[0]; burn_foe["r"] = b_pos[1]; ind_foe["q"] = c_pos[0]; ind_foe["r"] = c_pos[1]; b.V = b.api.view(); b._index_view(); b._update_reach(); b._overlay()
	check(aim_ok, "rest: real click, pin-only Reopen, Burn-replace retarget, and multi-inspect undo/close keep pinned inspect synced"); var modes_ok := true
	for alt_mode: bool in [false, true]:
		rules.B["alt"] = alt_mode; wm = sync_rest.call(); modes_ok = modes_ok and not b._rest_threat.is_empty() and int(wm.get("exp", {}).get("now", -1)) == 1; b.VU[sid]["activated"] = true; b._overlay(); modes_ok = modes_ok and b._rest_threat.is_empty()
	check(modes_ok, "rest: works in Classic and Alternating modes and yields when spent")
	rules.B["alt"] = saved[0]; sh["hp"] = saved[1]; b._danger_attackers = saved[5]; b._threat_cache = saved[6]; b._threat_version = saved[7]
	b.V = b.api.view(); b._index_view(); b._update_reach(); b._overlay(); await _wait_threat(b, 30000)


# Issue 4630, review round 3: a Command can mark one ship so that its shield stops only the first hit of the round. The card's data
# does not carry the mark, so the card in the battle asks the battle for it at every refresh, and changes nothing there.
func _check_marked_ship(b, sid: String, foe_id: String) -> void:
	var tr: Dictionary = b.api.R.B["tr"] if b.api.R.B.get("tr") is Dictionary else {}
	var had := tr.duplicate(true)
	b.api.R.B["tr"] = tr
	var foe: Dictionary = b.api.R.caps("enemy").filter(func(u): return str(u["id"]) == foe_id)[0]
	var stood := {"shp": foe["shp"], "sh": foe["sh"].duplicate()}
	foe["shp"] = 2.0
	b.api.R.syncShields(foe)
	var read := func() -> Array:
		b.api.version += 1
		b.V = b.api.view()
		b._index_view()
		b._sync(b.V)
		await _wait_threat(b, 30000)
		b._pinned_uid = foe_id
		b._refresh_ui()
		var f: Dictionary = b.hud.target_card.forecast.get("sh", {})
		return [int(b.hud.target_card.pinned_data.get("shield_meets", -9)), float(f.get("take", -1.0)) > 0.0, str(f.get("word", "no forecast"))]
	b.select(sid, "roster")
	await _wait_battle_idle(b, 10000)
	var plain: Array = await read.call()
	tr.merge({"grandTarget": "somebody else", "grandFirstDone": 1}, true)
	var other: Array = await read.call()
	tr.merge({"grandTarget": foe_id, "grandFirstDone": 0}, true)
	var fresh: Array = await read.call()
	tr["grandFirstDone"] = 1
	var kept := JSON.stringify(tr)
	var spent: Array = await read.call()
	check(plain[0] == TargetCard.EVERY_HIT and plain[1] and plain[2] != "" and other == plain, "live: with no mark on this ship every hit meets its shield (%s, %s)" % [plain, other])
	check(fresh[0] == 1 and fresh[1] and spent == [0, false, ""] and JSON.stringify(tr) == kept,
		"live: on a marked ship the shield counts for one hit, then for none, and the card only reads the mark (%s, %s)" % [fresh, spent])
	tr.clear()
	tr.merge(had)
	foe["shp"] = stood.shp
	foe["sh"] = stood.sh
	await read.call()
	b._cancel("esc")


# ---------------------------------------------------------------- 9. issue 4407 in the live battle

static func _legend_row(b, title: String) -> Array:
	for row: Array in b.hud._legend.get("rows", []):
		if row[0] == title:
			return row
	return []


# The reinforcement and pursuit edges: a row in the Terrain key in the edge's own colour, and the words on hover both off
# and on the move range. The key follows the edge without waiting for a new battle.
func _check_entry_edges(b, pick: String) -> void:
	var rules = b.api.R
	var now := int(rules.B["round"])
	var was_event = rules.B.get("event")
	check(_legend_row(b, "Enemy reinforcements").is_empty(), "entry: no reinforcement row before a warning")
	for side in ["enemy", "ally"]:
		var title := "Enemy reinforcements" if side == "enemy" else "Allied reinforcements"
		rules.B["event"] = {"k": "reinf_" + side, "warnR": now, "r": now + 2, "done": false}
		b.api.version += 1
		b._sync_arrival()
		var row := _legend_row(b, title)
		check(row.size() == 3 and Color(row[1]).is_equal_approx(Color(Color(b.board.LS.ROLE["edge_arrive_" + side], 1.0).to_html(false)))
			and str(row[2]).contains("round %d" % (now + 2)), "entry: the Terrain key names %s in the edge's colour, with the round (%s)" % [title, str(row)])
		check(not b._arrival_keys.is_empty(), "entry: the hexes are kept for the hover")
		for hk: String in b._arrival_keys:
			var tip: String = b._hex_tip(hk, {})
			if not (tip.contains(title) and tip.contains("round %d" % (now + 2))):
				check(false, "entry: hex %s says who enters there (%s)" % [hk, tip])
				break
	rules.B["event"]["r"] = now + 3
	b.api.version += 1
	b._sync_arrival()
	check(str(_legend_row(b, "Allied reinforcements")[2]).contains("round %d" % (now + 3)), "entry: a changed round reaches the Terrain key at once")
	# a hex the picked ship can move to: the move's own tip says it too
	var cell := pick.split(",")
	b.hover = Vector2i(int(cell[0]), int(cell[1]))
	if b.reach_map.has(pick):
		check(not b._tip().contains("reinforcements"), "entry: a plain move hex says nothing about reinforcements")
		b._arrival_keys[pick] = true
		b._pursuit_keys[pick] = true
		b._pursuit_round = now + 4
		var tip: String = b._tip()
		check(tip.contains("movement") and tip.contains("Allied reinforcements") and tip.contains("Pursuit entry") and tip.contains("round %d" % (now + 4)),
			"entry: a reachable entry hex keeps its move words and adds who enters there (%s)" % tip)
		b._legend()
		check(_legend_row(b, "Pursuit entry").size() == 3, "entry: the Terrain key names the pursuit entry")
	else:
		check(false, "entry: %s is still a move hex" % pick)
	b.hover = Vector2i(99999, 99999)
	rules.B["event"] = was_event
	b.api.version += 1
	b._sync_arrival()
	check(_legend_row(b, "Allied reinforcements").is_empty() and _legend_row(b, "Pursuit entry").is_empty() and b._arrival_keys.is_empty(),
		"entry: the rows go when the ships have come")
	await _wait_threat(b, 30000)
func _check_hover_mini_card(b, sid: String, foe_id: String, pick: String) -> void:
	var rules: Variant = b.api.R; var sh: Dictionary = b.api.unit(sid); var fd: Dictionary = b.VU[foe_id]; var misread: int = int(b.r_audit["violations"]); var wt := ""; var mk := pick; var was_up := false; var s1 := false; var s2 := false; var arm_ok := false; var v0 := 0; var mt := ""; var raw := ""; var h0 := 0.0; var big := "Long\n".repeat(80); var was_obj: Variant = rules.B.get("obj")
	var kept := [rules.B["terrain"].duplicate(true), rules.B["map"].duplicate(true), str(rules.RUN.get("fac", "sunward")), str(sh["fac"]), str(sh.get("cls", "")), int(sh["facing"]), float(sh["mp"]), int(sh.get("turnsLeft", 0)), sh.get("postFire", false), sh.get("activated", false)]
	var txt := func() -> String: return " ".join(PackedStringArray(b.hud.tip_card.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)))
	var pills := func() -> int: return b.hud.tip_card.find_children("*", "PanelContainer", true, false).filter(func(p: Node) -> bool: return bool(p.get_meta("t3_e3_pill", false))).size()
	for k: Variant in b.reach_map:
		if (b.reach_alt.get(k, []) as Array).size() > 1 and b._unit_at(int(b.reach_map[k]["q"]), int(b.reach_map[k]["r"])).is_empty(): mk = str(k); break
	var mst: Dictionary = b.reach_map[mk]; var wh := InputEventMouseButton.new(); wh.button_index = MOUSE_BUTTON_WHEEL_DOWN; wh.pressed = true; wh.position = Vector2(600, 400); b._hover_uid = ""; b.hover_pick.clear()
	mst["guns"] = 0; mst["gunsOf"] = 4; b.hover = Vector2i(int(mst["q"]), int(mst["r"])); b._ptr_pos = Vector2(600, 400); b.hud.show_tip(big, Vector2(600, 400)); s1 = b.hud.tip_text.scroll_active; b.hud.hide_tip(); b.hud.show_tip(big, Vector2(600, 400)); s2 = b.hud.tip_text.scroll_active; b.hud.tip_text.get_v_scroll_bar().value = 40.0; b._sync_ship_hover("", Vector2(600, 400)); b.hud._input(wh); mt = txt.call(); raw = b._tip(); h0 = b.hud.tip.size.y
	check(s1 and s2 and b.hud.tip.visible and b.hud.tip_card.visible and not b.hud.tip_text.visible and not b.hud.tip_text.scroll_active and b.hud.tip_text.get_v_scroll_bar().value == 0.0 and b.hud.tip_card.mouse_filter == Control.MOUSE_FILTER_IGNORE and b.hud.tip_card.focus_mode == Control.FOCUS_NONE and mt.contains("Move here") and mt.count("0/4 Can hit") == 1 and mt.contains("Plan") and raw.contains("movement") and raw.contains("0 of 4"), "hover card: move 0/4 Can hit once, reopen scroll, passive, no wheel, String fallback (%s)" % mt)
	rules.B["obj"] = {"type": "hold", "hex": {"q": int(mst["q"]) + 1, "r": int(mst["r"])}, "score": 1, "escore": 2}; b.V = b.api.view(); b._sync_ship_hover("", Vector2(600, 400)); wt = txt.call(); check(b.hud.tip_card.visible and wt.contains("Next to the relay") and wt.contains("you 1/3, them 2/3") and wt.contains(Battle.RELAY_RULE) and b.hud.tip.size.y > h0 and b.hud.tip.size.y >= b.hud.tip.get_combined_minimum_size().y - 1.0, "hover card: relay rule preserved and wrapped height grown (%s)" % wt); rules.B["obj"] = was_obj; b.V = b.api.view(); b._sync_ship_hover("", Vector2(600, 400))
	b._rotate(1); check(b.hud.tip_card.visible and not txt.call().contains("Can hit") and not txt.call().contains("0/4"), "hover card: Q/E alt hides stale 0/4"); b._rotate(-1); check(txt.call().count("0/4 Can hit") == 1, "hover card: rotating back restores 0/4 Can hit")
	b._enter_targeting_mode("ram"); check(not b.hud.tip.visible, "hover card: mode clears card"); b._sync_ship_hover("", Vector2(600, 400)); check(b.hud.tip_card.visible and not txt.call().contains("Plan") and not txt.call().contains("Face"), "hover card: targeting hides Plan/Face")
	b._exit_targeting_mode(); b.plan = mst; b.plan_k = mk; Battle.KeyBindings.set_binding(&"vs_turn_left", KEY_J); Battle.KeyBindings.set_binding(&"vs_turn_right", KEY_K); Battle.KeyBindings.set_binding(&"vs_confirm", KEY_P); b._sync_ship_hover("", Vector2(600, 400)); wt = txt.call(); Battle.KeyBindings.reset_all(); b.plan = null; b.plan_k = ""; check(wt.contains("Planned move") and wt.contains("P or Space") and wt.contains("Confirm") and wt.contains("J/K") and wt.contains("Clear"), "hover card: planned rebound keys (%s)" % wt)
	var d0 := Vector2i(int(rules.DIRS[int(sh["facing"])][0]), int(rules.DIRS[int(sh["facing"])][1]))
	for fi: int in 6:
		var dv := Vector2i(int(rules.DIRS[fi][0]), int(rules.DIRS[fi][1])); var p1 := Vector2i(int(sh["q"]), int(sh["r"])) + dv; var p2 := p1 + dv
		if rules.onBoard(p1.x, p1.y) and rules.onBoard(p2.x, p2.y) and b._unit_at(p1.x, p1.y).is_empty() and b._unit_at(p2.x, p2.y).is_empty(): sh["facing"] = fi; d0 = dv; break
	var w1 := Vector2i(int(sh["q"]), int(sh["r"])) + d0; var w2 := w1 + d0; var wk: String = b.board.key(w1.x, w1.y); var sync_w := func() -> String: b.api.version += 1; b.V = b.api.view(); b._index_view(); b._update_reach(); b._sync_ship_hover("", Vector2(600, 400)); return txt.call()
	b.hover = w1; rules.B["terrain"] = {wk: "hulk"}; sh["mp"] = 6.0; sh["fac"] = "sunward"; rules.RUN["fac"] = "eclipse"; wt = sync_w.call(); check(pills.call() == 1 and wt.contains("+1") and wt.contains("to cross") and wt.contains("End move") and wt.contains("Line of fire") and not wt.to_lower().contains("free to cross"), "hover card: ordinary loose Wreck +1 (%s)" % wt)
	for m: int in 8:
		var wo: bool = (m & 1) != 0; var stale: bool = (m & 2) != 0; var ok_s := true; b._exit_targeting_mode(); b._reach_ver = -1 if stale else int(b.api.version)
		if wo: b._enter_targeting_mode("", "w_test")
		if (m & 4) != 0: b.hud.show_tip(big, Vector2(600, 400)); b.hud.hide_tip(); b.hud.show_tip(big, Vector2(600, 400)); ok_s = b.hud.tip_text.scroll_active; b.hud.hide_tip()
		b._sync_ship_hover("", Vector2(600, 400)); wt = txt.call(); check(ok_s and (pills.call() == 1) == (not wo and not stale) and wt.contains("+1") == (not wo and not stale) and not wt.to_lower().contains("free to cross") and (not wo or wt.contains("Wings cannot cross")), "hover card: matrix m=%d (%s)" % [m, wt])
	var whx: Array = (b.V["hexes"] as Array).filter(func(h: Variant) -> bool: return h is Dictionary and Vector2i(int(h["q"]), int(h["r"])) != w1 and Vector2i(int(h["q"]), int(h["r"])) != w2 and b._unit_at(int(h["q"]), int(h["r"])).is_empty()); var wg: Dictionary = sh.duplicate(true); wg["id"] = "sq_test"; wg["name"] = "Test Wing"; wg["isSq"] = true; wg["q"] = int(whx[0]["q"]); wg["r"] = int(whx[0]["r"]); rules.B["units"].append(wg); b._exit_targeting_mode(); sync_w.call()
	v0 = int(b.api.version); b.hover = Vector2i(int(wg["q"]), int(wg["r"])); b._on_click(); b.hover = w1; b._sync_ship_hover("", Vector2(600, 400)); arm_ok = b.wing_sel == "sq_test" and pills.call() == 0 and txt.call().contains("Wings cannot cross"); b.hover = Vector2i(int(fd["q"]), int(fd["r"])); b._on_click(); b.hover = w1; b._sync_ship_hover("", Vector2(600, 400)); wt = txt.call(); was_up = arm_ok and b.wing_sel == "" and int(b.api.version) > v0 and b._reach_ver == int(b.api.version) and pills.call() == 1 and wt.contains("+1") and wt.contains("to cross"); rules.B["units"].erase(wg); v0 = int(b.api.version); b._cmd(func(): return b.api.roles_open()); b._sync_ship_hover("", Vector2(600, 400)); wt = txt.call(); check(was_up and int(b.api.version) > v0 and b._reach_ver == int(b.api.version) and pills.call() == 1 and wt.contains("+1") and wt.contains("to cross"), "hover card: real wing order and refused _cmd keep +1 to cross (%s)" % wt)
	b._exit_targeting_mode(); b._reach_ver = int(b.api.version); sh["fac"] = "eclipse"; rules.RUN["fac"] = "sunward"; wt = sync_w.call(); check(pills.call() == 0 and not wt.contains("+1") and not wt.to_lower().contains("free to cross") and wt.contains("End move") and wt.contains("Line of fire"), "hover card: Eclipse Fold zero Free to cross (%s)" % wt)
	sh["fac"] = "sunward"; sh["postFire"] = true; wt = sync_w.call(); check(pills.call() == 0 and not wt.contains("+1") and (wt.contains("firing") or wt.contains("movement")), "hover card: post-fire refusal"); sh["postFire"] = false; sh["activated"] = true; wt = sync_w.call(); check(pills.call() == 0 and wt.contains("already acted"), "hover card: spent refusal")
	sh["activated"] = false; sh["cls"] = str(rules.TWO_HEX_CLS.keys()[0]); sh["turnsLeft"] = 0; sh["mp"] = 4.0; rules.B["terrain"] = {b.board.key(w2.x, w2.y): "hulk"}; b.hover = w2; wt = sync_w.call(); check(pills.call() == 0 and not wt.contains("+1") and wt.contains("Blocked"), "hover card: 2-hex blocked bow (%s)" % wt)
	sh["cls"] = kept[4]; b.hover = w1; rules.B["terrain"] = {wk: "station"}; rules.B["map"]["holes"] = [{"kind": "hulk", "cells": [[w1.x, w1.y]]}]; wt = sync_w.call(); check(pills.call() == 0 and wt.contains("Derelict capital") and wt.contains("Move") and not wt.contains("End move") and wt.contains("Line of fire") and b.hud.tip_card.find_children("*", "Control", true, false).any(func(c: Node) -> bool: return str(c.get_meta("swatch_style", "")) == "solid"), "hover card: solid Derelict capital (%s)" % wt)
	b._pinned_uid = foe_id; b._refresh_ui(); b._sync_ship_hover("", b.hud.target_card.pinned_rect().get_center()); check(b.hud.target_card.pinned_rect().has_area() and (not b.hud.tip.visible or not b.hud.tip.get_global_rect().grow(-1.0).intersects(b.hud.target_card.pinned_rect().grow(-1.0))), "hover card: pinned target clear")
	b._pinned_uid = ""; b._hud_unpin_target(); b._sync_ship_hover("", Vector2(600, 400)); was_up = b.hud.tip.visible; b.thinking = true; b._sync_ship_hover("", Vector2(600, 400)); check(was_up and not b.hud.tip.visible and b._ptr_stale, "hover card: worker handoff clears"); b.thinking = false; b._ptr_stale = false; b._sync_ship_hover("", Vector2(600, 400)); was_up = b.hud.tip_card.visible; UiScale.set_player(1.15); b.hud._rebuild(); check(was_up and not b.hud.tip.visible and not b.hud.tip_card.visible, "hover card: resize clears"); UiScale.set_player(1.0); b.hud._rebuild()
	b.hover = Vector2i(int(fd["q"]), int(fd["r"])); b._sync_ship_hover(foe_id, Vector2(600, 400)); check(not b.hud.tip.visible and str(b.hud.target_card.hover_data.get("id", "")) == foe_id, "hover card: occupied foe keeps H6-B")
	rules.B["terrain"] = kept[0]; rules.B["map"] = kept[1]; rules.RUN["fac"] = kept[2]; sh["fac"] = kept[3]; sh["cls"] = kept[4]; sh["facing"] = kept[5]; sh["mp"] = kept[6]; sh["turnsLeft"] = kept[7]; sh["postFire"] = kept[8]; sh["activated"] = kept[9]; b.hover = Vector2i(99999, 99999); b._hover_uid = ""; b._hud_clear_hover_ship(); b.hover_pick.clear(); b.hud.hide_tip(); b.api.version += 1; b.V = b.api.view(); b._index_view(); b._sync(b.V); b._update_reach(); check(int(b.r_audit["violations"]) == misread, "hover card: zero worker rules reads"); await _wait_threat(b, 30000)


static func _marks_drawn(b) -> int:
	b._board_marks(true)
	return b.views.values().filter(func(sv) -> bool: return is_instance_valid(sv) and (sv.marker.visible or sv.ring.visible)).size()


func _plates_drawn(b) -> int:
	b._ship_plates(Vector2(root.size), Vector2(-100, -100), true)
	return b.hud.plates.values().filter(func(p) -> bool: return p.is_visible_in_tree()).size()


# Each saved switch hides its own layer and nothing else, and is on disk at once.
func _check_switches(b, foe_id: String) -> void:
	var hex := {b.board.key(4, 4): true}
	b.board.set_arrival(hex)
	b._refresh_ui()
	check(_marks_drawn(b) > 0 and _plates_drawn(b) > 0, "switches: ship rings and plates draw by default")
	b._set_overlay(false, "ov_ship_rings")
	check(_marks_drawn(b) == 0 and _plates_drawn(b) > 0, "switches: Ship Rings off hides every ring and no plate")
	b._set_overlay(true, "ov_ship_rings")
	check(_marks_drawn(b) > 0, "switches: Ship Rings on brings them back")
	b.target = foe_id
	b._set_overlay(false, "ov_plates")
	check(_plates_drawn(b) == 0 and b.hud.plates_root._target.has_area(), "switches: Ship Plates off hides the plates and keeps the target's brackets")
	b._set_overlay(true, "ov_plates")
	b.target = ""
	check(_plates_drawn(b) > 0, "switches: Ship Plates on brings them back")
	b._set_overlay(false, "ov_zones")
	var ground: Array = ["gas_edges", "hazard_edges", "solid_edges", "cover_edges", "solid_hatch"].map(func(n): return b.board.get(n)).filter(func(mi): return is_instance_valid(mi))
	check(not b.board.show_zones and b.board.show_terrain and b.board.show_grid and not (is_instance_valid(b.board.edges) and b.board.edges.visible), "switches: Zone Outlines is its own layer")
	b._set_overlay(true, "ov_zones")
	b._set_overlay(false, "ov_terrain")
	check(b.board.show_zones and not b.board.show_terrain and not ground.any(func(mi): return mi.visible), "switches: Terrain Borders is its own layer (%d meshes)" % ground.size())
	b._set_overlay(true, "ov_terrain")
	# Z and the Tactical Grid switch stay in step: the key brings a hidden grid back and turns the switch on.
	BL.tactical = false
	b._set_overlay(false, "ov_grid")
	b._clear_overlay()
	check((b.board.ring_state(b.board.key(4, 5))["color"] as Color).a == 0.0 and Teaching.load_overlays()["ov_grid"] == false, "switches: Tactical Grid off draws no plain hex, and is saved")
	b._on_key(KEY_Z)
	check(BL.tactical and b.board.show_grid and b._ov["ov_grid"] and Teaching.load_overlays()["ov_grid"], "switches: Z brings the full grid back with its switch on")
	b._on_key(KEY_Z)
	check(not BL.tactical and b._ov["ov_grid"], "switches: Z again leaves the plain grid")
	check(b.board.arrival_edge.visible, "switches: no switch hides the reinforcement edge")
	b.board.set_arrival({})
	await _frames(1)


func _check_cinematic(b, pick: String) -> void:
	b._set_overlay(false, "ov_zones")   # one switch off, so coming back shows the saved mix and not simply everything
	b.board.set_arrival({b.board.key(4, 4): true})
	b.hud.set_legend("Rout", "Break their fleet.", [["Debris", "#c0a070", "Cover."]])
	var cell := pick.split(",")
	b.hover = Vector2i(int(cell[0]), int(cell[1]))
	b._on_click()
	await _wait_battle_idle(b, 10000)
	check(b.plan != null, "cinematic: a move is planned first")
	var file := FileAccess.get_file_as_string("user://battle_opts.json")
	var ver := int(b.api.version)
	b._on_key(KEY_U)
	await _frames(2)
	var h = b.hud
	check(b._cinematic_mode and h.cinematic, "cinematic: U turns it on")
	check(h.ledger.modulate.a == 0.0 and h.ledger.mouse_filter == Control.MOUSE_FILTER_IGNORE and not h.target_card.visible and not h.legend.visible
		and not h.log_panel.visible and not h.tip.visible and not h.dtip.visible, "cinematic: the deck, the target card, the Terrain key and every tip are away")
	check(not h.plates_root.visible and not h._wave_layer.visible and not h._edge_layer.visible and not h.floats_root.visible,
		"cinematic: the ship plates, the world marks, the edge guides and the callouts are away")
	check(not b.board.show_zones and not b.board.show_terrain and not b.board.show_grid and not b.board.arrival_edge.visible,
		"cinematic: every board layer is away, the reinforcement edge too")
	check(_marks_drawn(b) == 0 and not b.ghost.visible and not b.path_line.visible and b.board.overlay.is_empty() and b.board.ring_over.is_empty(),
		"cinematic: no ring, ghost, path or move hex is drawn")
	check(not b.views.values().any(func(sv) -> bool: return is_instance_valid(sv) and (sv.has_silhouette() or sv._drop_sel or sv._drop_hover)),
		"cinematic: no ship wears a selection or target outline")
	check(h.toast_lbl.visible and h.toast_lbl.text == "Cinematic view on (U to restore)" and h._toast_t > 0.0, "cinematic: one short line names the key back, then fades")
	check(not h.over_ui(h.ledger.ship_r.get_center()), "cinematic: the hidden deck takes no click")
	check(FileAccess.get_file_as_string("user://battle_opts.json") == file and b._ov["ov_ship_rings"] and not b._ov["ov_zones"], "cinematic: the saved switches are untouched")
	# no order goes through unseen, and nothing the battle refreshes brings a mark back
	b.hover = Vector2i(99999, 99999)
	b._on_click()
	for key in [KEY_B, KEY_ENTER, KEY_SPACE, KEY_BACKSPACE, KEY_Z, KEY_G]:
		b._on_key(key)
	b._refresh_ui()
	h.hide_menu()
	await _frames(2)
	check(int(b.api.version) == ver and b.plan != null and not BL.tactical and not b.board.show_grid, "cinematic: a click or an order key changes nothing while the board is bare")
	check(_marks_drawn(b) == 0 and not h.plates_root.visible and h.ledger.modulate.a == 0.0 and not h.legend.visible and b.board.overlay.is_empty(),
		"cinematic: a refresh behind it keeps the view clean")
	h._rebuild()
	UiScale.set_player(1.15)
	h._rebuild()
	await _frames(1)
	check(h.ledger.modulate.a == 0.0 and not h._wave_layer.visible and not h.legend.visible, "cinematic: a UI scale change keeps it")
	UiScale.set_player(1.0)
	h._rebuild()
	b._on_key(KEY_U)
	await _frames(2)
	check(not b._cinematic_mode and h.ledger.modulate.a == 1.0 and h.ledger.mouse_filter == Control.MOUSE_FILTER_STOP and h.target_card.visible and h.legend.visible
		and h.plates_root.visible and h._wave_layer.visible and h._edge_layer.visible and h.floats_root.visible, "cinematic: U again brings the whole HUD back")
	check(not b.board.show_zones and b.board.show_terrain and b.board.show_grid and b.board.arrival_edge.visible, "cinematic: the board comes back to the saved switches")
	check(_marks_drawn(b) > 0 and b.plan != null and b.ghost.visible and not b.board.overlay.is_empty(), "cinematic: the plan is where it was, ghost and move hexes drawn")
	# an automatic cut-in inside it, and one it ends in: each side gives back only what it took
	b._on_key(KEY_U)
	h.letterbox(true)
	b._step_cut_overlays(1.0)
	h.letterbox(false)
	b._step_cut_overlays(1.0)
	check(h.ledger.modulate.a == 0.0 and not h.plates_root.visible and not h._edge_layer.visible and not b.board.show_terrain and not (is_instance_valid(b.board.arrival_edge) and b.board.arrival_edge.visible),
		"cinematic: a cut-in that ends inside it brings nothing back")
	h.letterbox(true)
	b._on_key(KEY_U)
	check(not b._cinematic_mode and h.ledger.modulate.a == 0.0 and h.ledger.mouse_filter == Control.MOUSE_FILTER_IGNORE, "cinematic: left during a cut-in, the HUD still waits for the cut")
	h.letterbox(false)
	check(h.ledger.modulate.a == 1.0 and h.ledger.mouse_filter == Control.MOUSE_FILTER_STOP and h.plates_root.visible and h._edge_layer.visible and h.target_card.visible,
		"cinematic: and is whole when the cut ends")
	# Esc leaves it first, and only then steps the plan back
	b._on_key(KEY_U)
	b._on_key(KEY_ESCAPE)
	check(not b._cinematic_mode and b.plan != null and not is_instance_valid(h.menu), "cinematic: Esc restores the HUD, and neither opens the menu nor drops the plan")
	h.show_menu("Menu", [["Resume", "menu_close"]])
	b._on_key(KEY_U)
	check(not b._cinematic_mode, "cinematic: U does nothing behind a menu")
	h.hide_menu()
	b._cancel("esc")
	b.board.set_arrival({})
	b._set_overlay(true, "ov_zones")
	b._legend()
	await _frames(1)


func _check_float_modes(b, foe_id: String) -> void:
	for row in [["compact", "−31 hull", "−31 hull"], ["compact", "Critical −31 hull", "Critical −31 hull"], ["compact", "Engines destroyed", "Engines destroyed"],
			["numbers", "−31 hull", "−31 hull"], ["numbers", "Critical −31 hull", "−31 hull"], ["numbers", "Shields down\n−12 shield", "−12 shield"],
			["numbers", "Repair +40", "+40"], ["numbers", "Critical", ""], ["numbers", "Engines destroyed", ""], ["numbers", "Bloodied +15%", ""],
			["off", "−31 hull", ""], ["off", "Critical", ""]]:
		check(Battle.float_words(row[0], row[1]) == row[2], "callouts: %s turns \"%s\" into \"%s\"" % row)
	for choice in ["compact", "numbers", "off"]:
		b._set_overlay(choice, "float_text_mode")
		for f in b.floats:
			f.lbl.queue_free()
		b.floats.clear()
		b._batch_callout_seen.clear()
		b._rules_float(foe_id, "Miss", "#9a9384", 0.0)
		b._rules_float(foe_id, "Braced", "#9fd4ff", -24.0)
		check(b.floats.is_empty(), "callouts: %s draws neither Miss nor Braced" % choice)
		b._float_hit(foe_id, 12.0, 31.0, true)
		b._rules_float(foe_id, "Engines destroyed", "#f0b35a", -36.0)
		var tally = b._float_tally(null, foe_id, "Critical", Color("#ffd27a"), 0.0)
		if tally is Dictionary:
			tally = b._float_tally(tally, foe_id, "Critical −9 hull", Color("#ffd27a"), 0.0)
		var words: Array = b.floats.map(func(f) -> String: return f.lbl.text)
		var want: Array = {"compact": ["−12 shield", "Critical −31 hull", "Engines destroyed", "Critical −9 hull"], "numbers": ["−12 shield", "−31 hull"], "off": []}[choice]
		check(words == want, "callouts: %s draws %s (%s)" % [choice, str(want), str(words)])
		if choice == "compact":
			check(bool(b.floats[2].get("under", false)) and not bool(b.floats[1].get("under", false)), "callouts: only the section loss is pinned under its ship")
	b._set_overlay("compact", "float_text_mode")


# Once the fight is over nothing answers the pointer and no plate floats over the board, before the result card or behind it.
func _check_after_the_fight(b, foe_id: String) -> void:
	b._hud_pin_target(b._ship_card_info(foe_id), b._ship_screen_pos(foe_id), b._ship_keepout_box(foe_id))
	b._refresh_ui()
	check(_plates_drawn(b) > 0, "result: plates draw while the fight is on")
	var at: Vector2 = b._ship_screen_pos(foe_id)
	b.ended = true
	b._on_hover(at)
	b._sync_ship_hover(foe_id, at)
	check(b._hover_uid == "" and b.hover.x == 99999 and b.hud.target_card.hover_data.is_empty() and not b.hud.tip.visible, "result: the pointer lights nothing on the board")
	check(_plates_drawn(b) == 0 and not b.hud.plates_root.visible, "result: no ship plate floats over it")
	b.hud.toggle_log()
	check(b.hud.log_panel.visible, "result: the full log is open as the fight ends")
	b.hud.end_brief = true
	b.hud.show_end("Victory", "3 enemy ships destroyed, 0 of yours lost, in 6 rounds.", true, true, "Continue to battle rewards")
	b.hud.show_menu("Menu", [["Resume", "menu_close"]])
	b.hud.hide_menu()
	await _frames(2)
	check(not b.hud.plates_root.visible and not b.hud._wave_layer.visible and not b.hud.is_target_pinned() and not b.hud.tip.visible and not b.hud.dtip.visible,
		"result: closing the menu over the card brings no plate, mark or tip back")
	check(not b.hud.log_panel.visible and b.hud.log_open, "result: an open log does not stand behind the card")
	b.hud.hide_end()
	b.hud.end_brief = false
	check(b.hud.log_panel.visible, "result: and is open again without it")
	b.hud.toggle_log()
	await _check_result_lights(b)
	# The last kill lands in Cinematic view: the battle's own ending brings its card, and a real click on it moves on.
	b.ended = false
	b._refresh_ui()
	b._on_key(KEY_U)
	check(b._cinematic_mode and b.hud.ledger.modulate.a == 0.0, "result: Cinematic view is on as the fight ends")
	var acts: Array = []
	b.hud.action.connect(func(act: String, _arg: Variant) -> void: acts.append(act))
	b.in_campaign = true
	b.api.R.B["over"] = "win"
	b.api.version += 1
	b.V = b.api.view()
	await b._end_flow()
	await _frames(2)
	var next: Button = b.hud._end_first
	check(not b._cinematic_mode and not b.hud.cinematic and b.hud.end_brief and is_instance_valid(next) and next.is_visible_in_tree() and b.hud.ledger.modulate.a == 1.0,
		"result: the ending leaves Cinematic view by itself, with the Victory card up")
	if not is_instance_valid(next):
		return
	b._on_key(KEY_U)
	check(not b._cinematic_mode and next.is_visible_in_tree(), "result: U cannot hide the card")
	var on := next.get_global_rect().get_center()
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.position = on
		click.global_position = on
		root.push_input(click)
	await _frames(1)
	check("continue" in acts, "result: a click on Continue to Battle Rewards moves on (%s)" % str(acts))
	# a script that begins the next battle straight over this one, still in Cinematic view, gets the HUD back
	b.ended = false
	b._set_cinematic(true)
	b._begin(b.api)   # only its first steps: the battle is dropped before the rest
	check(not b._cinematic_mode and not b.hud.cinematic and b.hud.ledger.modulate.a == 1.0 and b.board.show_terrain, "result: the next battle never begins in Cinematic view")


# The fight ends in the normal view: the last volley's rings go out, the enemy's on a loss and yours on a win, and so do the
# hex and the ship under a pointer that rests there with no mouse move to clear them (Astra and Neon on PR 4412).
func _check_result_lights(b) -> void:
	var foe: String = b.api.R.caps("enemy")[0]["id"]
	for fight: Array in [["loss", "aim", foe, b.sel, true], ["loss", "aim", foe, b.sel, false], ["win", "_fire_aim", b.sel, foe, true], ["win", "_fire_aim", b.sel, foe, false]]:
		var over: String = fight[0]
		var resting: bool = fight[4]
		var tag := "%s, %s" % [over, "the pointer on a ship" if resting else "no pointer on the board"]
		b.ended = false
		b.in_campaign = true
		b._refresh_ui()
		b._clear_board_hover()
		var uid := ""
		if resting:
			for id in b.views:
				b._on_hover(b._ship_screen_pos(id))
				if b._hover_uid == str(id) and b.board.hover_key != "" and (b.board.ring_state(b.board.hover_key)["color"] as Color).is_equal_approx(b.board.HOVER_RING):
					uid = str(id)
					break
			check(uid != "" and not b._cinematic_mode and b.views[uid]._drop_hover, tag + ": it lights its ship in the normal view")
			if uid == "":
				return
		var under: String = b.board.hover_key
		b.api.R.B["over"] = over
		b.api.version += 1
		b._sync(b.api.view())
		b._refresh_ui()
		# the last volley as it plays, up to the moment the runner lets go and calls the result
		b.busy = true
		b.set(fight[1], {"a": fight[2], "t": fight[3], "land": {}})
		b._overlay()
		var u: Dictionary = b.VU[fight[2]]
		check(b.board.ring_over.has(b.board.key(int(u["q"]), int(u["r"]))) and b.board.hover_key == under, tag + ": the shooter's hex is lit when the result comes")
		b.busy = false
		b._end_flow()   # what it does at once, before its first wait
		var dark := func() -> bool: return b.hover.x == 99999 and b._hover_uid == "" and b.board.hover_key == "" and b.board.ring_over.is_empty() \
			and b.aim.is_empty() and b._fire_aim.is_empty() and not b.hud.tip.visible and not b.views.values().any(func(sv) -> bool: return sv._drop_hover or sv.is_targeted())
		check(dark.call(), "%s: the result puts out every ring, hex and ship (%s)" % [tag, str(b.board.ring_over.keys())])
		var card_by := Time.get_ticks_msec() + 15000
		while not is_instance_valid(b.hud.endcard) and Time.get_ticks_msec() < card_by:
			await process_frame
		b._refresh_ui()   # as the runner does once the card is up
		check(is_instance_valid(b.hud.endcard) and dark.call(), tag + ": and they stay out behind the card")
		b.hud.hide_end()
		b.hud.end_brief = false
	b.in_campaign = false


# ---------------------------------------------------------------- 8. the hovered gun's exact sector against the rules (hybrid)

func _check_focused_edges(b) -> void:
	var rules = b.api.R
	# the bearings, every 0.25 degree (the arcs' 0.5 degree edges included), against the rules' own arc tests
	var off := 0
	for arc in ["F", "S", "P"]:
		var plain_span: Array = Battle.focus_span(arc, "lance", false)
		var wide_span: Array = Battle.focus_span(arc, "lance", true)
		for i in 1441:
			var a := -180.0 + 0.25 * i
			var in_arc: bool = rules._in_arc_angle(a, arc)
			if (a >= float(plain_span[0]) and a <= float(plain_span[1])) != in_arc:
				off += 1
			if (a >= float(wide_span[0]) and a <= float(wide_span[1])) != (in_arc or bool(rules._wide_fixed_arc(a, arc))):
				off += 1
	check(off == 0, "focus: the hovered gun's bearings are the rules' arcs, and under Swivel Arc Mounts the wide ones, every 0.25 degree (%d off)" % off)
	check(Battle.focus_span("F", "turret", true) == Battle.ARC_SPAN["F"] and Battle.focus_span("T", "turret", false) == [-180.0, 180.0]
		and Battle.focus_span("Q", "lance", false).is_empty(), "focus: a turret mount never widens, an all-round arc covers every bearing")
	# the outline against every cell centre within 9 hexes: inside exactly when the rules' range and arc tests pass
	const RNG := 7
	var two_cls: String = str(rules.TWO_HEX_CLS.keys()[0])
	var o1: Vector3 = b.board.hex_world(0, 0)
	var o2: Vector3 = (b.board.hex_world(0, 0) + b.board.hex_world(1, 0)) * 0.5
	var cases: Array = []
	for arc in ["F", "S", "P"]:
		cases.append([arc, false, false])
		cases.append([arc, false, true])
		cases.append([arc, true, false])
	cases.append(["F", true, true])
	cases.append(["T", false, false])
	cases.append(["T", true, false])
	var cells_seen := 0
	for c in cases:
		var arc: String = c[0]
		var two: bool = c[1]
		var wide: bool = c[2]
		var span := Battle.focus_span(arc, "lance", wide)
		var edge: MeshInstance3D = b._focused_edge(RNG, two, span)
		var key := Vector4(RNG, 1 if two else 0, float(span[0]), float(span[1]))
		var edges: PackedVector2Array = b._reach_edges[key]
		var links: PackedInt32Array = b._cell_links(key, edges)
		var n := edges.size() / 3
		var poly := PackedVector2Array()
		var at := 0
		var steps := 0
		while steps < n:
			poly.append(edges[at * 3])
			at = links[at * 2 + 1]
			steps += 1
			if at == 0:
				break
		var src := {"q": 0, "r": 0, "facing": 0, "cls": two_cls if two else "Cruiser", "fx": {"chaser": 0.2} if wide else {}}
		var gun := {"k": "lance", "arc": arc}
		var wrong := PackedStringArray()
		var legal_n := 0
		for q in range(-9, 10):
			for r in range(-9, 10):
				if (q == 0 and r == 0) or (two and q == 1 and r == 0):
					continue
				var cell := {"q": q, "r": r}
				var legal: bool = rules.hdist(src, cell) <= RNG and (rules.inArc(src, cell, arc) or rules.chaserArc(src, gun, cell))
				var p: Vector3 = b.board.hex_world(q, r) - (o2 if two else o1)
				if Geometry2D.is_point_in_polygon(Vector2(p.x, p.z), poly) != legal:
					wrong.append("%d,%d" % [q, r])
				legal_n += 1 if legal else 0
				cells_seen += 1
		var drawn: bool = edge.mesh != null and edge.mesh.get_surface_count() == 1
		check(at == 0 and steps == n and wrong.is_empty() and legal_n > 0 and drawn,
			"focus %s%s%s range %d: one closed hex-edge outline holds exactly the %d legal cell centres (%s)" % [arc,
				" two-hex" if two else "", " wide" if wide else "", RNG, legal_n, "off: " + ", ".join(wrong) if not wrong.is_empty() else "0 off"])
		edge.free()
	# seven one-hex sectors (360 cells each, the ship's hex left out) and five two-hex ones (359: both its hexes left out)
	check(cells_seen == 7 * 360 + 5 * 359, "focus: %d cell centres checked against the rules" % cells_seen)
