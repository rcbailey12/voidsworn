extends SceneTree
## Issue 3999 (Tier 3 UI Wave 2A, Battle HUD Option B): headless check for the battle HUD's consequence grammar.
##   1. The Tier 3 kit's Wave 2 primitives (t3_kit.gd): marks, warning shape, hatch, pin, forecast, brackets and threat
##      arcs draw at k 1 and 2, keep the shape and colour rules, and add no static (GPU-holding) state.
##   2. The spot's exposure: ghost_exposure counts each enemy once over a one- or two-hex footprint, matches the danger
##      counts, and is empty (never a made-up 0) when the threat map is not in.
##   3. The pinned H6-B card: forecast words (BREAKS / DESTROYED only when every gun is sure, EXPECTED, POSSIBLE), the SH
##      and HULL meters with their pins, the per-gun SH and ARM marks, RETURNS FIRE only when given, the trimmed footer,
##      the state-true hover verb; 17 px floor, 4.5:1 contrast and zero overlaps at 90%, 100% and 130%.
##   4. The H8 deck: the plan summary, the cue beside Confirm (the Glasswright form says only "Can't undo fire") and the
##      Enter and Bksp keys survive the H8-1 to H8-5 collapse; hovering a weapon row emits weapon_hover, never an action.
##   5. The world marks layer: threat arcs, the exposure tag and the acting enemy's brackets, under the ship plates.
##   6. The live battle (battle.tscn, scenario s1): the exposure matches _foot_danger and _danger_at, a hovered weapon row
##      shows its fan alone, RETURNS FIRE matches the rules read directly, the verb and the cue are true, the enemy-turn
##      bracket and cut-in guard hold, and none of it changes the rules state, the version or the RNG (RULEBOOK 9.9).
##   7. Hybrid (Arm B port 1): at 90%, 100%, 110%, 120% and 130% UI scale at 1080p, with the deck expanded (H8-1) and
##      collapsed (H8-5), the pinned card and the hover readout keep off the planned spot, and the exposure tag finds a spot
##      clear of the deck, the card, the readout and the acting enemy's brackets (or shows none).
##   8. Hybrid (Arm B port 2): the hovered gun's exact sector. Its bearings are the rules' arcs (and the wide ones under
##      Swivel Arc Mounts) every 0.25 degree, and its hex-edge outline holds every cell centre within 9 hexes exactly as the
##      rules' range and arc tests do, for one- and two-hex ships, fixed, wide and all-round arcs.
##   9. R2 (Astra 6.3's four blockers, PR 4006): (1) an enemy's arc turns red only on its own reach: a second enemy with
##      a weak gun that bears and a big one out of arc is never marked lethal (pure, and on real per-enemy threat maps,
##      which rebuild threat_both exactly); (2) the shield forecast walks the rules' own routed pool (a routed pool of 20
##      catching 16 at 50% ends near 10 with POSSIBLE, not 12 with no word), its per-gun takes equal the rules' volley
##      preview, and the SH cross never promises a whole hit past the struck side's catch; (3) the planned spot keeps its
##      screen keep-out with the reach hatching off, its map stale or the worker recomputing it, while the count, tag and
##      arcs hide; (4) with the firing arcs off, hovering a reloading gun's row draws no fan at all.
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
const API := preload("res://rules/battle_api.gd")
const JSM := preload("res://rules/jsm.gd")


# R2 fixture: a battle with no scene, its own frame loop off (danger_revision_test's pattern), so the threat worker, the
# per-enemy maps and the spot's exposure run for real on a board set up exactly.
class R2Board extends "res://render/board.gd":
	func refresh() -> void:
		pass


class R2Battle extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)
	func _overlay() -> void:
		pass
	func _refresh_ui() -> void:
		pass


var fails := 0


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
	_check_r2_math()
	await _check_r2_fixture()
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	await _check_card(h)
	await _check_deck(h)
	await _check_world_layer(h)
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
	var pd := {"bearing": 2, "hp": 26.0, "maxHp": 26.0, "shp": 9.0, "shMax": 9.0,
		"weapon_odds": [_row(82, 6.0, 8.0), _row(68, 3.0, 6.0), {"ready_fire": false, "hit": -1}]}
	var f := TargetCard.forecast_for(pd)
	check(f.sh.after == 0.0 and f.sh.word == "EXPECTED" and not bool(f.sure), "forecast: a pool expected to empty says EXPECTED when a gun can miss, never BREAKS")
	check(f.hull.after == 12.0 and f.hull.word == "", "forecast: hull 26 after 14 expected ends at 12 with no word (every hit lands: about 19)")
	var sure := pd.duplicate(true)
	sure.weapon_odds = [_row(100, 6.0, 18.0), _row(100, 3.0, 9.0)]
	var fs := TargetCard.forecast_for(sure)
	check(bool(fs.sure) and fs.sh.word == "BREAKS" and fs.hull.word == "DESTROYED" and fs.hull.after == 0.0,
		"forecast: BREAKS and DESTROYED only when every bearing gun is sure to hit")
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
	var att := {"1,1": ["e1", "e2"], "2,1": ["e1", "e3"], "0,0": ["e1"]}
	var dmg := {"1,1": 30.0, "2,1": 12.0}
	var one := Battle.ghost_exposure(["1,1"], ["0,0"], att, dmg)
	check(one.now == 2 and one.was == 1 and is_equal_approx(float(one.raw), 30.0), "exposure: one hex counts its enemies (2), where it stands (1) and its damage")
	var two := Battle.ghost_exposure(["1,1", "2,1"], ["0,0"], att, dmg)
	check(two.now == 3 and (two.ids as Array).count("e1") == 1 and is_equal_approx(float(two.raw), 42.0),
		"exposure: a two-hex footprint counts each enemy once (3, not 4)")
	check(Battle.ghost_exposure(["9,9"], ["8,8"], att, dmg).now == 0, "exposure: an unthreatened spot counts 0 from real data")
	check(Battle.exposure_text(2, 1) == "2 enemies bear · was 1" and Battle.exposure_text(1, 0) == "1 enemy bears · was 0"
		and Battle.exposure_text(0, 2) == "No enemy bears · was 2", "exposure: the tag's words in one short phrase")
	check(Battle.plan_cue(false) == "Ends movement · Can't undo fire" and Battle.plan_cue(true) == "Can't undo fire",
		"cue: firing ends movement except for a ship that keeps its move (Glasswright, R396)")


# ---------------------------------------------------------------- 9. R2: Astra 6.3's blockers, the pure parts

func _check_r2_math() -> void:
	# Blocker 1: e1 brings 30 that bears on the spot; e2 brings 3 that bears and 30 more that never can (out of arc), so
	# its ready-gun ceiling is 33. The ship has 20 hull and no armour.
	var ids := ["e1", "e2"]
	var by := {"e1": {"5,5": 30.0}, "e2": {"5,5": 3.0, "6,5": 33.0}}
	var caps := {"e1": 30.0, "e2": 33.0}
	var le := Battle.exposure_lethal(ids, ["5,5"], by, caps, 33.0, 20.0, 1.0)
	check(bool(le.lethal) and le.lethal_ids == ["e1"] and is_equal_approx(float(le.own.e2), 3.0),
		"R2 lethal: only the enemy whose own bearing damage can end the ship takes the warning (e2 brings 3 here, not 33) (%s)" % str(le.lethal_ids))
	check(minf(caps.e2, minf(caps.e1 + caps.e2, 33.0)) >= 20.0,
		"R2 lethal: the old ceiling (min(own guns, the spot's total)) would have marked e2 lethal on the same numbers")
	var two := Battle.exposure_lethal(ids, ["5,5", "6,5"], by, caps, 66.0, 20.0, 1.0)
	check(two.lethal_ids == ["e1", "e2"] and is_equal_approx(float(two.own.e2), 33.0),
		"R2 lethal: a two-hex footprint sums each enemy's own reach over both hexes, capped by its ready guns")
	var armoured := Battle.exposure_lethal(ids, ["5,5"], by, caps, 33.0, 20.0, 0.5)
	check(not bool(armoured.lethal) and armoured.lethal_ids.is_empty(), "R2 lethal: the armour's cut applies (30 and 3 at half: neither, nor both, ends 20)")
	var unknown := Battle.exposure_lethal(ids, ["5,5"], {"e1": {"5,5": 30.0}}, caps, 33.0, 20.0, 1.0)
	check(unknown.lethal_ids == ["e1"] and bool(unknown.lethal), "R2 lethal: an enemy with no map of its own never takes the warning alone")
	var merged := Battle.threat_merge(["a", "b"], {"a": {"1,1": 4.0, "2,1": 6.0}, "b": {"1,1": 5.0}})
	check(merged.dmg == {"1,1": 9.0, "2,1": 6.0} and merged.attackers == {"1,1": ["a", "b"], "2,1": ["a"]}
		and merged.n == {"1,1": 2, "2,1": 1} and merged.by.b == {"1,1": 5.0},
		"R2 threat map: the per-enemy maps merge into the fleet map's damage, attackers and counts, and keep each enemy's own")
	# Blocker 2: the review's case. A routed side (coverage 95%) on a pool of 20; one gun, 50% to hit, 16 a hit: a hit is
	# caught whole (19 catch) and drains 16 x 1.3 = 20.8, so the pool empties when it lands.
	var walk := Battle.shield_walk(20.0, 0.3, [{"hit": 50.0, "per": 16.0, "pierce": 0.0, "ion": 1.0, "n": 1,
		"base_c": 0.95, "route_c": 0.95, "routed": true}])
	check(is_equal_approx(float(walk.exp), 10.0) and float(walk.all) == 0.0 and is_equal_approx(float(walk.p0), 0.5)
		and is_equal_approx(float(walk.takes[0]), 8.0),
		"R2 shield: a routed pool of 20 catching 16 at 50%% ends 10 on average and 0 if it lands (%s)" % str(walk))
	var pd := {"bearing": 1, "hp": 60.0, "maxHp": 60.0, "shp": 20.0, "shMax": 20.0, "weapon_odds": [_row(50, 8.0, 0.0)]}
	var old := TargetCard.forecast_for(pd)
	check(old.sh.after == 12.0 and old.sh.word == "", "R2 shield: from the guns' shield damage alone the card read 12 left and no word (the review's bug)")
	pd["sh_path"] = {"exp": walk.exp, "all": walk.all, "loss": 0.3}
	var fr := TargetCard.forecast_for(pd)
	check(fr.sh.after == 10.0 and fr.sh.word == "POSSIBLE" and is_equal_approx(float(fr.sh.take), 10.0) and is_equal_approx(float(fr.sh.drain), 2.0),
		"R2 shield: with the routed walk the card reads 10 left and POSSIBLE (%s)" % str(fr.sh))
	# A side covering half the pool catches 10 of a 14-point hit; that hit routes the side (70%), so the next catches 7
	# and drains 9.1 of the 10 left: under 1, the pool is empty.
	var side := Battle.shield_walk(20.0, 0.3, [{"hit": 100.0, "per": 14.0, "pierce": 0.0, "ion": 1.0, "n": 2,
		"base_c": 0.5, "route_c": 0.7, "routed": false}])
	check(is_equal_approx(float(side.takes[0]), 17.0) and float(side.all) == 0.0 and float(side.exp) == 0.0,
		"R2 shield: the side's catch limits each hit (10, then 7 once routed), never the whole 14 (%s)" % str(side))


# Blocker 1, 2 and 3 on a real board: two enemies placed three hexes either side of a player ship, the threat worker run
# for real (per-enemy rules maps), then the spot's exposure, the shield walk against the rules' volley preview, and the
# SH marks against a side's catch.
func _check_r2_fixture() -> void:
	var api := API.new()
	var err := api.load_rules()
	check(err == "", "R2 fixture: the rules load %s" % err)
	if err != "":
		return
	api.new_battle_scenario({"seed": 1001, "sector": 1, "admiral": "aelith", "fac_player": "ithar",
		"fleet": ["i_blade", "i_wisp", "i_wisp"], "fac": "hegemony", "enemies": ["h_interdictor", "h_picket", "h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle"})
	var R = api.R
	if R.B.has("terrain"):
		R.B["terrain"].clear()
	var me: Dictionary = R.alive("player")[0]
	var foes: Array = R.alive("enemy")
	# the weak enemy needs two guns (one that bears, one out of arc); the strong one any gun
	var e2: Dictionary = foes[0]
	for e in foes:
		if _gun_at(e, 1) >= 0:
			e2 = e
			break
	var a: Dictionary = foes[1] if e2 == foes[0] else foes[0]
	for e in foes:
		e.merge({"mp": 0, "turnsLeft": 0}, true)   # they hold still next turn: their reach is their guns from where they are
		for w in e["weapons"]:
			w["off"] = 99
	# the player ship at the board's middle, the two enemies three hexes away on opposite sides
	var on_board := {}
	var mq := 0.0
	var mr := 0.0
	var hexes: Array = R.boardHexes()
	for h in hexes:
		on_board[R.hkey(h.q, h.r)] = true
		mq += float(h.q)
		mr += float(h.r)
	var centre := {"q": roundi(mq / hexes.size()), "r": roundi(mr / hexes.size())}
	var mid: Dictionary = hexes[0]
	for h in hexes:
		if R.hdist(h, centre) < R.hdist(mid, centre):
			mid = h
	var taken := {}
	for x in R.alive():
		if x != me and x != a and x != e2:
			for f in R.footOf(x):
				taken[R.hkey(f.q, f.r)] = true
	me.merge({"q": int(mid.q), "r": int(mid.r)}, true)
	var placed := false
	for d in 3:
		var da: Array = R.DIRS[d]
		var db: Array = R.DIRS[d + 3]
		var ka: String = R.hkey(int(mid.q) + 3 * int(da[0]), int(mid.r) + 3 * int(da[1]))
		var kb: String = R.hkey(int(mid.q) + 3 * int(db[0]), int(mid.r) + 3 * int(db[1]))
		if on_board.has(ka) and on_board.has(kb) and not taken.has(ka) and not taken.has(kb) and not taken.has(R.hkey(mid.q, mid.r)):
			a.merge({"q": int(mid.q) + 3 * int(da[0]), "r": int(mid.r) + 3 * int(da[1])}, true)
			e2.merge({"q": int(mid.q) + 3 * int(db[0]), "r": int(mid.r) + 3 * int(db[1])}, true)
			placed = true
			break
	var ia := _gun_at(a, 0)
	var is_ := _gun_at(e2, 0)
	var ib := _gun_at(e2, 1)
	check(placed and ia >= 0 and is_ >= 0 and ib >= 0 and R.hdist(me, a) == 3 and R.hdist(me, e2) == 3,
		"R2 fixture: a ship mid-board, two enemies three hexes off on either side, each with the guns the case needs (placed %s at %s, guns %d %d %d, %d board hexes, taken %s)"
			% [str(placed), R.hkey(mid.q, mid.r), ia, is_, ib, hexes.size(), str(taken.keys())])
	if not (placed and ia >= 0 and is_ >= 0 and ib >= 0):
		return
	# e2 faces away, so its fixed fore gun can never bear on the ship (out of arc); its turret can, for 1 a shot
	for f in 6:
		e2["facing"] = f
		if not R.inArc(e2, me, "F"):
			break
	var hp := float(me["hp"])
	var cut := 1.0 - clampf(float(me.get("armor", 0.0)), 0.0, 1.0)
	var big := ceilf(hp / maxf(0.05, cut)) + 20.0
	a["weapons"][ia].merge({"off": 0, "cdLeft": 0, "arc": "T", "r": 5, "shots": 1, "dmg": big}, true)
	e2["weapons"][is_].merge({"off": 0, "cdLeft": 0, "arc": "T", "r": 5, "shots": 1, "dmg": 1}, true)
	e2["weapons"][ib].merge({"off": 0, "cdLeft": 0, "arc": "F", "r": 5, "shots": 1, "dmg": big}, true)
	api.version += 1
	var b := R2Battle.new()
	b.api = api
	b.V = api.view()
	b._index_view()
	b.sel = str(me["id"])
	b.board = R2Board.new()
	b.add_child(b.board)
	b.hud = Battle.HUD.new()
	b.hud.log_text = RichTextLabel.new()
	b.hud.add_child(b.hud.log_text)
	root.add_child(b)
	b._threat_request()
	b._api_join()
	await _frames(2)
	var fresh: Dictionary = api.threat_both()
	check(b._threat_current() and b._threat_cache == fresh.dmg and b._danger_attackers == fresh.attackers and b._danger == fresh.n,
		"R2 fixture: the worker's per-enemy maps rebuild the rules' threat_both exactly (damage, attackers, counts)")
	var aid := str(a["id"])
	var bid := str(e2["id"])
	var k: String = b.board.key(me["q"], me["r"])
	var mul_a := float(a["dmg"]) if R.jt(a.get("dmg")) else 1.0
	var mul_b := float(e2["dmg"]) if R.jt(e2.get("dmg")) else 1.0
	var by_a := float((b._threat_by.get(aid, {}) as Dictionary).get(k, 0.0))
	var by_b := float((b._threat_by.get(bid, {}) as Dictionary).get(k, 0.0))
	var cap_b := float(b._raw_gun_ceiling(bid))
	check(is_equal_approx(by_a, big * mul_a) and is_equal_approx(by_b, 1.0 * mul_b) and cap_b * cut >= hp,
		"R2 fixture: the rules' own maps: the strong enemy brings %.0f, the weak one %.0f (its out-of-arc gun never bears) though its guns total %.0f"
			% [by_a, by_b, cap_b])
	var u: Dictionary = b.VU[str(me["id"])]
	var st := {"q": int(me["q"]), "r": int(me["r"]), "f": int(me["facing"])}
	var gt: Dictionary = b._ghost_threat_for(u, st)
	check(bool(gt.get("exposed", false)) and aid in gt.ids and bid in gt.ids and int(gt.now) == 2,
		"R2 lethal (rules maps): both enemies bear on the spot (%s)" % str(gt.get("ids", [])))
	check(bool(gt.get("lethal", false)) and aid in gt.get("lethal_ids", []) and not (bid in gt.get("lethal_ids", [])),
		"R2 lethal (rules maps): the strong enemy's arc takes the warning, the weak one's never (lethal %s)" % str(gt.get("lethal_ids", [])))
	var old_total := minf(float(b._raw_gun_ceiling(aid)) + cap_b, float(gt.get("raw", 0.0)))
	check(minf(cap_b, old_total) * cut >= hp, "R2 lethal (rules maps): the old ceiling would have marked the weak enemy lethal here")

	# Blocker 3: the spot keeps its keep-out geometry; the count, arcs and words hide unless the exposure is live
	var geo_only := func(g: Dictionary) -> bool:
		return g.get("keys", []) == [k] and (g.get("cells", []) as Array).size() == 1 and g.has("world") \
			and not g.has("now") and not g.has("exposed") and not g.has("lethal_ids") and not g.has("text")
	b.danger_on = false
	check(geo_only.call(b._ghost_threat_for(u, st)), "R2 spot: with the reach hatching off the spot keeps its geometry and shows no count")
	b.danger_on = true
	var tv: int = b._threat_version
	b._threat_version = -1
	check(geo_only.call(b._ghost_threat_for(u, st)), "R2 spot: with the threat map stale the spot keeps its geometry and shows no count")
	b._threat_version = tv
	b._threat_busy = true
	b._threat_all_busy = true
	check(not b._exposure_live() and geo_only.call(b._ghost_threat_for(u, st)),
		"R2 spot: while the worker recomputes the fleet map the cached count hides; the geometry stays")
	b._threat_all_busy = false
	check(b._exposure_live() and int(b._ghost_threat_for(u, st).get("now", -1)) == 2,
		"R2 spot: a worker busy with one inspected enemy's map only leaves the current fleet count up")
	b._threat_busy = false

	# Blocker 2 on the rules: a routed side, the walked pool's per-gun takes against the rules' own volley preview
	var foe: Dictionary = {}
	for e in R.alive("enemy"):
		if float(R.z0(e.get("shMax"))) > 0.0:
			foe = e
			break
	var guns: Array = []
	for i in (me["weapons"] as Array).size():
		if str(me["weapons"][i].get("k", "")) != "flak" and guns.size() < 3:
			guns.append(i)
	check(not foe.is_empty() and not guns.is_empty(), "R2 fixture: a shielded enemy and the player ship's guns for the shield walk")
	if not foe.is_empty() and not guns.is_empty():
		foe["shp"] = float(foe["shMax"])
		var q := int(R.shieldQuad(foe, me))
		if not (foe.get("route") is Array):
			foe["route"] = [0, 0, 0, 0]
		foe["route"][q] = 1
		R.syncShields(foe)
		var volley: Dictionary = R.previewVolley(me, guns, foe)
		var sp: Dictionary = b._shield_path(me, guns, foe, volley)
		var worst := 0.0
		var es := 0.0
		for j in (sp.get("guns", []) as Array).size():
			var gi := int(sp.guns[j])
			worst = maxf(worst, absf(float(sp.takes[j]) - float(volley[gi]["shield"])))
			es += float(volley[gi]["shield"])
		check(not sp.is_empty() and (sp.guns as Array).size() == guns.size() and es > 0.0 and worst < 1e-9,
			"R2 shield (rules): on a routed side each gun's walked take equals the rules' volley preview (%d guns, %.2f shield, worst %s)"
				% [guns.size(), es, str(worst)])
		check(float(sp.exp) < float(foe["shp"]) - es,
			"R2 shield (rules): the routed pool ends lower than its shield damage alone says (%.2f, not %.2f)" % [float(sp.exp), float(foe["shp"]) - es])
		# the SH mark against the routed side's catch (one shot, no pierce, no ion: only the side's limit decides)
		var g1: Dictionary = (me["weapons"][guns[0]] as Dictionary).duplicate(true)
		g1.merge({"shots": 1, "pierce": 0.0, "armorPierce": 0.0}, true)
		g1.erase("ion")
		if str(g1.get("k", "")) == "lance":
			g1["k"] = "beam"
		var catch := int(JSM.jsround(float(foe["shp"]) * float(b._shield_side(foe, q).route_c)))
		var m_small: Dictionary = b._gun_marks(me, g1, foe, false, q, 1.0)
		var m_big: Dictionary = b._gun_marks(me, g1, foe, false, q, float(catch) + 4.0)
		var m_huge: Dictionary = b._gun_marks(me, g1, foe, false, q, float(catch) * 4.0)
		var plain_ok := float(R._expected_pierce(me, g1)) == 0.0 and float(R.ionVs(me, g1, foe)) <= 1.0 and catch > 8
		check(plain_ok and m_small.sh == &"stop" and str(m_small.sh_tip).contains("whole")
			and m_big.sh == &"part" and str(m_big.sh_tip).contains("catches up to %d" % catch)
			and m_huge.sh == &"full" and str(m_huge.sh_tip).contains("catches only %d" % catch),
			"R2 marks: the cross only when the struck side catches every hit whole (%s %s / %s %s / %s %s)"
				% [m_small.sh, m_small.sh_tip, m_big.sh, m_big.sh_tip, m_huge.sh, m_huge.sh_tip])
	await _frames(2)
	b.hud.free()
	b.free()
	await _frames(1)


# the index of a unit's n-th gun that is not flak (-1 when it has fewer)
static func _gun_at(u: Dictionary, n: int) -> int:
	var seen := 0
	for i in (u["weapons"] as Array).size():
		if str(u["weapons"][i].get("k", "")) != "flak":
			if seen == n:
				return i
			seen += 1
	return -1


# ---------------------------------------------------------------- 3. the pinned card

func _secs() -> Array:
	return [{"label": "PROW", "fraction": 1.0, "lost": false}, {"label": "MID", "fraction": 0.7, "lost": false},
		{"label": "ENG", "fraction": 1.0, "lost": false}]


func _card(returns := true, sure := false) -> Dictionary:
	var hit_a := 100 if sure else 82
	var hit_b := 100 if sure else 68
	var d := {"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "cls": "Raider", "code": "C13s_23", "nem": false,
		"hp": 26.0, "maxHp": 26.0, "sh": [9, 4, 2, 4], "shp": 9.0, "shMax": 9.0, "arm": 20, "ev": 10, "sections": _secs(),
		"damage_summary": "", "called": {}, "quad": 0, "routed": [],
		"weapon_odds": [
			{"i": 0, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": hit_a, "dmg": 14, "shots": 1, "dmg_mult": 14,
				"why": "", "armed": false, "best": true, "sh_take": 6.0, "hl_take": 8.0 if not sure else 18.0,
				"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "60% passes it.", "arm_tip": "cuts 5% of each hull hit."},
			{"i": 1, "name": "Heavy sear battery", "arc": "P", "ready_fire": true, "hit": hit_b, "dmg": 9, "shots": 3, "dmg_mult": 3,
				"why": "", "armed": false, "best": false, "sh_take": 3.0, "hl_take": 6.0 if not sure else 9.0,
				"sh_mark": &"part", "arm_mark": &"stop", "sh_tip": "30% passes it.", "arm_tip": "cuts 28% of each hull hit."},
			{"i": 2, "name": "Spark flak", "arc": "T", "ready_fire": false, "hit": -1, "dmg": 0, "why": "", "reason": "Point defense",
				"armed": false, "best": false}],
		"bearing": 2, "hit": hit_a, "exp_shields": 9, "exp_hull": 14, "can_call": false, "los_blocked": false, "los_text": "",
		"line": "Both bearing guns: about 23 damage: 9 to shields, 14 to hull.", "defenses": "armour 20%"}
	if returns:
		d["returns"] = {"wi": 0, "gun": "Flank battery", "hit": 52, "dmg": 18, "guns": 2}
	return d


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
	check("Click: Aim" in segs and not segs.any(func(s): return s.contains("Click to pin")), "card: the hover readout names the click's real effect (Click: Aim)")
	h.set_hover_ship({"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "hp": 26.0, "maxHp": 26.0, "shp": 9.0, "shMax": 9.0,
		"best_hit": 82, "no_shot": ""}, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	check(not tc._hover_segments().any(func(s): return str(s.t).begins_with("Click")), "card: no verb when a click does nothing")
	h.clear_hover_ship()

	h.pin_target(_card(), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(2)
	var words: Array = tc.items.map(func(it): return str(it.t))
	var joined := " | ".join(words)
	check(tc.meters.size() == 2 and tc.meters.all(func(m): return float(m.after) >= 0.0), "card: SH and HULL meters both carry the volley's forecast")
	check("SH" in words and "HULL" in words and "9/9" in words and "26/26" in words, "card: each meter names itself and its figure once")
	check("EXPECTED" in words and "0" in words and "12" in words, "card: post-volley figures (shield 0, hull 12) and the honest word EXPECTED")
	check(not ("BREAKS" in words) and not ("DESTROYED" in words), "card: no certain word while any gun can miss")
	check(tc.items.any(func(it): return str(it.t) == "12" and str(it.face) == "AzeretMono"), "card: the post-volley figure is set in Azeret Mono")
	check(tc.marks.size() == 4 and tc.marks.map(func(m): return str(m.level)) == ["full", "full", "part", "stop"],
		"card: two marks per bearing gun in SH and ARM (O O / triangle X)")
	check("WEAPON" in words and "HIT" in words and "ARM" in words, "card: one head row names the mark columns")
	check("RETURNS FIRE" in words and tc.warns.size() == 1 and joined.contains("Flank battery 52%") and joined.contains("−18"),
		"card: RETURNS FIRE shows the warning shape, its gun, hit chance and damage")
	check(words.any(func(t): return t == "Expected volley: 23 dmg") and not joined.contains("all to hull") and not joined.contains("(F)"),
		"card: the footer says the total only; the arc letter and the split live in the tips")
	check(not joined.contains("Hull intact") and not joined.contains("Shield pool") and not joined.contains("Click to pin"),
		"card: the trimmed words are gone from the surface (R177)")
	var tips := " ".join(tc.hits.map(func(x): return str(x.get("tip", ""))))
	check(tips.contains("9 to shields, 14 to hull.") and tips.contains("Arc: F.") and tips.contains("vs shield: 60% passes it.")
		and tips.contains("Prow shield catches 9.") and tips.contains("Returns fire:") and tips.contains("EXPECTED: on average"),
		"card: every moved explanation is in a hover tip")
	for kk in [0.9, 1.0, 1.3]:
		tc.set_scale_k(kk)
		tc.set_pinned_ship(_card(), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
		await _frames(1)
		var rects := _text_rects(tc.items)
		var min_fs := 999.0
		var min_c := 99.0
		for it in tc.items:
			min_fs = minf(min_fs, float(it.size))
			min_c = minf(min_c, _contrast(it.col, it.get("bg", H5.DECK_BASE)))
		check(min_fs >= 17.0 and min_c >= 4.5, "card k=%.1f: 17 px floor and 4.5:1 (smallest %.0f, lowest %.2f)" % [kk, min_fs, min_c])
		var shapes: Array = []
		for m in tc.marks:
			var ms: float = Kit.MARK_SIZE * kk
			shapes.append(Rect2(Vector2(m.centre) - Vector2(ms, ms) * 0.5, Vector2(ms, ms)))
		for wp in tc.warns:
			var ws: float = Kit.MARK_SIZE * kk
			shapes.append(Rect2(Vector2(wp) - Vector2(ws, ws) * 0.5, Vector2(ws, ws)))
		var all := rects.duplicate()
		all.append_array(shapes)
		var card_r := Rect2(Vector2.ZERO, tc.pinned_card.size)
		check(_overlaps(all) == 0 and shapes.all(func(r): return card_r.encloses(r)),
			"card k=%.1f: zero overlaps between words, marks and the warning shape, all inside the card (%d)" % [kk, _overlaps(all)])
		var bars_ok: bool = tc.meters.all(func(m): return card_r.encloses(Rect2(m.bar).grow(Kit.PIN_OVERHANG * kk)))
		check(bars_ok and _overlaps(tc.meters.map(func(m): return Rect2(m.bar)) + rects) == 0, "card k=%.1f: meter bars and their pins sit clear of the words" % kk)
	tc.set_scale_k(1.0)
	tc.set_pinned_ship(_card(false, true), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	words = tc.items.map(func(it): return str(it.t))
	check("BREAKS" in words and "DESTROYED" in words and tc.items.any(func(it): return str(it.t) == "DESTROYED" and str(it.face) == "BigShoulders"),
		"card: sure hits say BREAKS and an engraved DESTROYED")
	check(not ("RETURNS FIRE" in words) and tc.warns.is_empty(), "card: no RETURNS FIRE row when the target's guns do not reach your spot")
	var plain := _card(false)
	for wo in plain.weapon_odds:
		wo.erase("sh_mark")
		wo.erase("arm_mark")
	plain.bearing = 0
	tc.set_pinned_ship(plain, Vector2(1100, 400), Rect2(1050, 360, 100, 80))
	await _frames(1)
	check(tc.meters.size() == 2 and tc.meters.all(func(m): return float(m.after) < 0.0) and tc.marks.is_empty(),
		"card: with no volley shown the meters show now only and no marks are drawn")
	h.unpin_target()


# ---------------------------------------------------------------- 4. the H8 deck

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


func _plan_card(cue: String) -> Dictionary:
	return {"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "flag": true, "tag": "ACTING", "more": "2 more ready",
		"steps": [{"n": 1, "label": "Move", "detail": "1 of 4 left", "st": "now"}, {"n": 2, "label": "Fire", "detail": "2 of 2 guns ready", "st": "todo"},
			{"n": 3, "label": "End ship", "detail": "Space", "st": "todo"}],
		"hint": "Move 3 hexes, then fire 2 guns.", "say": "Move 3 hexes, then fire 2 guns at the Raider.",
		"keys": "Enter plays · Backspace undoes · Esc clears", "cue": cue, "aim": false, "teach": false,
		"buttons": [{"text": "Move and fire (Enter)", "act": "confirm", "on": true, "primary": true}, {"text": "Clear plan (Esc)", "act": "cancel", "on": true},
			{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}, {"text": "End ship (Space)", "act": "end", "on": true, "big": true},
			{"text": "Step back (Backspace)", "act": "undo", "on": true, "tip": "Take back the last step of the plan."}]}


func _feed(h, cue: String) -> void:
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 2, "heat": 3, "heat_tip": "Heat 3 of 9."})
	h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_roster([{"id": "p0", "name": "Unyielding Oath", "cls": "Picket", "code": "V15_37", "hp": 135, "maxHp": 135, "shMax": 55, "shp": 43,
		"status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 1}])
	h.set_panel(_ship())
	h.set_target({})
	h.set_card(_plan_card(cue))
	h.set_phase("player", "", -1.0, {})


func _deck_items(h) -> Array:
	h.ledger.ensure_layout()
	return h.ledger.items


func _check_deck(h) -> void:
	var full := Battle.plan_cue(false)
	var glass := Battle.plan_cue(true)
	for sc in [0.9, 1.0, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		for collapsed in [false, true]:
			var tag := "%s %d%%" % ["H8-5" if collapsed else "H8-1", roundi(sc * 100)]
			h.set_deck_collapsed(collapsed)
			_feed(h, full)
			await _frames(1)
			var items: Array = _deck_items(h)
			var words: Array = items.map(func(it): return str(it.t))
			check(items.any(func(it): return str(it.role) == "cue" and str(it.t) == full) and h.ledger.marks.any(func(m): return m.k == "warn"),
				"%s: the cue beside Confirm shows the warning shape and \"%s\"" % [tag, full])
			check(words.any(func(t): return str(t).begins_with("Move 3 hexes")), "%s: the one-line plan summary survives" % tag)
			check(h.ledger.hits.any(func(x): return x.act == "confirm") and "Enter" in words, "%s: Confirm keeps its Enter keycap" % tag)
			check(h.ledger.hits.any(func(x): return x.act == "undo") and (not collapsed or ("Bksp" in words and "Undo" in words)),
				"%s: Undo keeps its Bksp keycap (H8-5: beside the cue)" % tag)
			var min_fs := items.reduce(func(m, it): return minf(m, float(it.size)), 999.0)
			check(float(min_fs) >= 17.0, "%s: deck text meets the 17 px floor (%.0f)" % [tag, float(min_fs)])
			var cue_r: Array = _text_rects(items.filter(func(it): return str(it.role) in ["cue", "key_word", "key"]))
			check(_overlaps(_text_rects(items)) == 0, "%s: zero overlaps among the deck's words (%d)" % [tag, _overlaps(_text_rects(items))])
			check(not cue_r.is_empty() and cue_r.all(func(r): return h.ledger.deck_rects().any(func(d): return Rect2(d).grow(1.0).encloses(r))),
				"%s: the cue row sits inside the deck" % tag)
			_feed(h, glass)
			await _frames(1)
			words = _deck_items(h).map(func(it): return str(it.t))
			check(glass in words and not words.any(func(t): return str(t).contains("Ends movement")),
				"%s: a Glasswright plan says only \"Can't undo fire\" (R396)" % tag)
			_feed(h, "")
			await _frames(1)
			items = _deck_items(h)
			check(not items.any(func(it): return str(it.role) == "cue") and (not collapsed or items.any(func(it): return str(it.t) == "Bksp")),
				"%s: a move-only plan shows no fire cue%s" % [tag, " but keeps the Bksp key" if collapsed else ""])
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


# ---------------------------------------------------------------- 5. the world marks layer

func _check_world_layer(h) -> void:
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
	h.set_wave_marks({})
	await _frames(2)
	check(not h.wave_tag_rect.has_area(), "world: clearing the marks clears the tag")


# ---------------------------------------------------------------- 7. the spot, the card and the tag at every UI scale (hybrid)

const SPOT_HALF := Vector2(46, 34)   # design px: a planned spot's screen box (a hex and its ghost at the battle camera)


func _hits_any(r: Rect2, rects: Array) -> bool:
	return rects.any(func(b: Rect2) -> bool: return b.grow(-1.0).intersects(r.grow(-1.0)))


# Brute force (every 8 px): is there any place for a card of size sz inside area that touches none of avoid? When there is,
# the card must find a clear one; when there is not (a 130% card beside a close spot), a HUD panel may give way.
func _clear_layout_exists(sz: Vector2, avoid: Array, area: Rect2) -> bool:
	var y := area.position.y
	while y + sz.y <= area.end.y:
		var x := area.position.x
		while x + sz.x <= area.end.x:
			if not _hits_any(Rect2(x, y, sz.x, sz.y), avoid):
				return true
			x += 8.0
		y += 8.0
	return false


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
	for sc in [0.9, 1.0, 1.1, 1.2, 1.3]:
		UiScale.set_player(sc)
		h._rebuild()
		await _frames(1)
		for collapsed in [false, true]:
			var tag := "%s %d%%" % ["H8-5" if collapsed else "H8-1", roundi(sc * 100)]
			h.set_deck_collapsed(collapsed)
			_feed(h, Battle.plan_cue(false))
			h.set_wave_marks({})
			h.pin_target(_card(), ship_at, ship_box)
			h.set_hover_ship(hov, hov_at, hov_box)
			await _frames(1)
			h.update_target_card_anchors(ship_at, hov_at, ship_box, hov_box)
			var natural: Rect2 = h.target_card.pinned_rect()
			# A spot in the middle of where the card sits with no plan: the card has to move for it.
			var spots: Array = [natural.get_center(), Vector2(810, 490), Vector2(1450, 330), Vector2(420, 300)]
			var card_bad := PackedStringArray()
			var tag_bad := PackedStringArray()
			var squeezed := PackedStringArray()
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
				var on_deck := _hits_any(card_r, deck)
				var room := true
				if on_deck:
					var tc = h.target_card
					var avoid: Array = h._target_card_blockers() + [keep, tc._effective_ship_keepout(ship_at, ship_box, true)]
					room = _clear_layout_exists(card_r.size, avoid, Rect2(screen.position, screen.size).grow(-tc.px(10)))
					if not room:
						var under: Array = deck.filter(func(b: Rect2) -> bool: return b.grow(-1.0).intersects(card_r.grow(-1.0)))
						squeezed.append("%s (card %s over panel %s)" % [where, str(card_r), str(under[0]) if not under.is_empty() else "?"])
				if not card_r.has_area() or card_r.intersects(keep) or pill_r.intersects(keep) or card_r.intersects(ship_box) \
						or (on_deck and room) or _hits_any(pill_r, deck):
					card_bad.append("%s card %s pill %s spot %s" % [where, str(card_r), str(pill_r), str(keep)])
				if not t.has_area() or not screen.encloses(t) or t.intersects(keep) or t.intersects(card_r) or t.intersects(pill_r) \
						or _hits_any(t, deck) or (with_bracket and t.intersects(bracket)):
					tag_bad.append("%s tag %s" % [where, str(t)])
				var first_choice: Rect2 = h.wave_tag_box(g, text, true, [], [], keep)
				if with_bracket and t.has_area() and first_choice.intersects(bracket) and t != first_choice:
					moved += 1
				if i == 0 and sc == 1.0 and not collapsed:
					check(natural.has_point(g) and not card_r.intersects(keep),
						"%s: the pinned card leaves the planned spot it would cover (was %s, now %s)" % [tag, str(natural), str(card_r)])
			check(card_bad.is_empty(), "%s: the pinned card and the hover readout never cover the planned spot or the target, and keep off the deck whenever any clear place exists (%s%s)" % [
				tag, ", ".join(card_bad) if not card_bad.is_empty() else "%d of 8 fully clear" % (8 - squeezed.size()),
				("; no clear place exists for " + "; ".join(squeezed) + ", so a panel gave way") if not squeezed.is_empty() else ""])
			check(tag_bad.is_empty(), "%s: the exposure tag sits clear of the spot, the deck, the card, the readout and the brackets (%s)" % [tag,
				", ".join(tag_bad) if not tag_bad.is_empty() else "8 of 8"])
			h.clear_hover_ship()
			h.unpin_target()
			h.set_wave_marks({})
	check(moved == 40, "tag: with the brackets over its first choice the tag takes another spot round the planned spot (%d of 40)" % moved)
	UiScale.set_player(1.0)
	h._rebuild()
	h.set_deck_collapsed(false)
	_feed(h, Battle.plan_cue(false))
	await _frames(1)
	# The tag's fallbacks: a plate (soft) over the first spot moves it; plates everywhere keep the first clear spot; no
	# clear spot at all means no tag.
	var at := Vector2(900, 420)
	var first: Rect2 = h.wave_tag_box(at, text, true)
	var off_plate: Rect2 = h.wave_tag_box(at, text, true, [], [first])
	check(first.has_area() and off_plate.has_area() and not off_plate.intersects(first), "tag: a ship plate over its first spot moves it (%s to %s)" % [str(first), str(off_plate)])
	check(h.wave_tag_box(at, text, true, [], [screen]) == first, "tag: with plates everywhere it keeps the first spot clear of the deck and the card")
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
	b.cine = "off"
	b.follow = false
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
	var tag_ok: bool = (want_now == 0 and b._danger_at(u) == 0) or str(wm.get("tag", "")) == Battle.exposure_text(want_now, b._danger_at(u))
	var seen_ids: Array = (gt.ids as Array).filter(func(id): return is_instance_valid(b.views.get(id)) and not b.views[id].dead and b.views[id].visible)
	check(wm.has("ghost") and tag_ok and (wm.get("arcs", []) as Array).size() == seen_ids.size() and (want_now == 0 or not seen_ids.is_empty()),
		"live: the world tag and one arc per reaching enemy (%s, %d arcs)" % [str(wm.get("tag", "")), (wm.get("arcs", []) as Array).size()])
	var lethal_arcs := (wm.get("arcs", []) as Array).filter(func(a): return bool(a.lethal))
	check(lethal_arcs.all(func(a): return str(a.id) in gt.lethal_ids) and (not bool(wm.get("lethal", false)) or bool(gt.lethal)),
		"live: only a potentially lethal arc takes the warning")
	var foot2: Array = b.api.R.footAt(int(st.q), int(st.r), int(st.f))
	var keys2: Array = foot2.map(func(x): return b.board.key(x.q, x.r))
	check(foot2.size() == 2 and Battle.ghost_exposure(keys2, [], b._danger_attackers, b._threat_cache).now == b._foot_danger(foot2),
		"live: a two-hex footprint's exposure matches _foot_danger (%d)" % b._foot_danger(foot2))
	# Issue 3999 R2 (blocker 3): with the map stale, the reach hatching off, or the worker recomputing the fleet map, the
	# count, tag and arcs hide, and the spot keeps its screen keep-out (the pinned card's keep_spot) all the same.
	var hover_keys: Array = b._pose_foot(u, st).map(func(x): return b.board.key(x.q, x.r))
	var spot_kept := func(label: String) -> void:
		var marks: Dictionary = b.hud.wave_marks()
		check(b._ghost_threat.get("keys", []) == hover_keys and not b._ghost_threat.has("now") and not marks.has("tag")
			and (marks.get("arcs", []) as Array).is_empty() and Rect2(marks.get("ghost_box", Rect2())).has_area()
			and b.hud.target_card.keep_spot.has_area() and b.hud.target_card.keep_spot.encloses(Rect2(marks.ghost_box)),
			"live R2: %s: no count, tag or arc, and the spot keeps its keep-out (%s)" % [label, str(b.hud.target_card.keep_spot)])
	var tv: int = b._threat_version
	b._threat_version = -1
	b._overlay()
	b._wave_marks(vs)
	spot_kept.call("threat map not in")
	b._threat_version = tv
	b.danger_on = false
	b._overlay()
	b._wave_marks(vs)
	spot_kept.call("reach hatching off")
	b.danger_on = true
	b._overlay()
	b._wave_marks(vs)
	check(str(b.hud.wave_marks().get("tag", "")) != "" or want_now == 0, "live R2: the hatching back on brings the tag back")
	# The worker busy on the fleet map, for real: a running task holds _threat_tid (it ends on its own after 5 s at worst,
	# so a stray join can only stall). The overlay keeps its last drawing while the worker owns the rules (issue 1433), so
	# the cached exposure is still in _ghost_threat: the frame's marks must drop its tag and arcs, and keep the keep-out.
	var release := [false]
	var hold := WorkerThreadPool.add_task(func() -> void:
		var t0 := Time.get_ticks_msec()
		while not release[0] and Time.get_ticks_msec() - t0 < 5000:
			OS.delay_msec(2))
	b._threat_tid = hold
	b._threat_busy = true
	b._threat_all_busy = true
	b._wave_marks(vs)
	var busy_marks: Dictionary = b.hud.wave_marks()
	var busy_ok: bool = not busy_marks.has("tag") and (busy_marks.get("arcs", []) as Array).is_empty() \
		and Rect2(busy_marks.get("ghost_box", Rect2())).has_area() and b.hud.target_card.keep_spot.has_area()
	b._overlay()
	b._wave_marks(vs)
	var held: Dictionary = b._ghost_threat.duplicate()
	busy_marks = b.hud.wave_marks()
	busy_ok = busy_ok and not busy_marks.has("tag") and (busy_marks.get("arcs", []) as Array).is_empty() \
		and Rect2(busy_marks.get("ghost_box", Rect2())).has_area() and b.hud.target_card.keep_spot.has_area()
	var live_while_busy: bool = b._exposure_live()
	release[0] = true
	WorkerThreadPool.wait_for_task_completion(hold)
	b._threat_tid = -1
	b._threat_busy = false
	b._threat_all_busy = false
	check(busy_ok and held.get("keys", []) == hover_keys and not live_while_busy,
		"live R2: worker busy on the fleet map: the cached tag and arcs hide at once and after an overlay pass, the keep-out stays")
	b._overlay()
	b._wave_marks(vs)
	check(str(b.hud.wave_marks().get("tag", "")) != "" or want_now == 0, "live R2: the worker done, the tag is back")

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
	# Issue 3999 R2 (blocker 4): with the firing arcs off, hovering a reloading gun's row (its focus stays -1) draws no
	# fan at all, never the overview fans. Test set-up on the view only (the rules never see it): the hovered gun reloads.
	var gv: Dictionary = (b.VU[sid]["weapons"] as Array).filter(func(w): return int(w["i"]) == gun)[0]
	var was_ready: bool = gv["ready"]
	var was_cd = gv.get("cd", 0)
	gv["ready"] = false
	gv["cd"] = 2
	b.arcs_on = false
	b._overlay()
	check(b.fan_shown.is_empty() and not is_instance_valid(b.fan_root), "live R2: firing arcs off, no row hovered: no fans")
	b.hud.weapon_hover.emit(gun)
	check(b.fan_focus == -1 and b.fan_shown.is_empty() and not is_instance_valid(b.fan_root),
		"live R2: firing arcs off, hovering a reloading gun's row draws no fan at all (%s)" % str(b.fan_shown))
	b.hud.weapon_hover.emit(-1)
	b.arcs_on = true
	b._overlay()
	var overview: Array = b.fan_shown.duplicate()
	b.hud.weapon_hover.emit(gun)
	check(b.fan_focus == -1 and b.fan_shown == overview and b.fan_shown.all(func(f): return not bool(f.dim)),
		"live R2: firing arcs on, a reloading row's hover leaves the %d overview fans as they are" % overview.size())
	b.hud.weapon_hover.emit(-1)
	gv["ready"] = was_ready
	gv["cd"] = was_cd
	b.arcs_on = arcs_was
	b._overlay()
	check(b.plan == plan_before and b.armed == armed_before and b.aims.is_empty(), "live: a weapon-row hover changes no plan, aim or armed gun")

	# verbs, returns, marks and the cue
	var hov: Dictionary = b._hover_ship_info(foe_id)
	var bears: bool = not b._firing_set(foe_id).is_empty()
	check(str(hov.get("verb", "")) == ("Aim" if bears else str(hov.get("verb", ""))) and str(hov.get("verb", "")) != "",
		"live: the hover verb says what a click does (%s)" % str(hov.get("verb", "")))
	b.hover = Vector2i(int(foe["q"]), int(foe["r"]))
	b._on_click()
	await _frames(1)
	var info: Dictionary = b._target_info(foe_id)
	check(b._hover_ship_info(foe_id).get("verb", "") == "Unpin", "live: once pinned, the verb says Unpin")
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
		# Issue 3999 R2 (blocker 2): the shield end point is the walked pool's, and the walk's per-gun takes are the rules'
		var sp: Dictionary = info.get("sh_path", {})
		if float(info.get("shMax", 0)) > 0.0:
			var rows_by := {}
			for wo in ready_rows:
				rows_by[int(wo.i)] = wo
			var worst := 0.0
			for j in (sp.get("guns", []) as Array).size():
				worst = maxf(worst, absf(float(sp.takes[j]) - float((rows_by.get(int(sp.guns[j]), {}) as Dictionary).get("sh_take", INF))))
			var end := clampf(float(sp.get("exp", -1.0)), 0.0, float(info.shp))
			var want_sh := 0.0 if end < 1.0 else roundf(end)
			check(not sp.is_empty() and (sp.guns as Array).size() == ready_rows.size() and worst < 1e-9 and float(fc.sh.after) == want_sh,
				"live R2: the card's shield end point is the walked pool's (%.2f to %.0f) and each gun's take is the rules' (worst %s)"
					% [float(sp.get("exp", -1.0)), want_sh, str(worst)])
		else:
			print("NOTE: live R2: the s1 foe has no shield pool; the shield walk is checked in the fixture")
	if not b.aims.is_empty() or b.atk != null:
		var card: Dictionary = b._card_info()
		var keeps: bool = rules.canFade(b.api.unit(sid))
		check(str(card.get("cue", "")) == Battle.plan_cue(keeps) or (keeps and str(card.get("cue", "")) == Battle.plan_cue(false)),
			"live: the Confirm cue matches the ship (%s)" % str(card.get("cue", "")))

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

	# 9.9: hovering, pinning, planning and the forecasts never touch the rules
	var view_same: bool = JSON.stringify(b.api.view()) == view_before
	check(view_same and int(b.api.R.rng.rng_s) == rng_before and int(b.api.version) == ver_before,
		"live: none of it changed the rules state, the RNG or the version (RULEBOOK 9.9) (view %s, rng %d was %d, version %d was %d, phase %s, halted '%s')"
			% ["same" if view_same else "changed", int(b.api.R.rng.rng_s), rng_before, int(b.api.version), ver_before, str(b.api.phase), str(b.api.halted)])
	_check_focused_edges(b)
	b.queue_free()
	await _frames(3)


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
