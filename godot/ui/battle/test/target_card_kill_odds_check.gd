extends SceneTree
## Issue 5372 (Carry-Through Order 3): Target Card _kill_odds() Conservative Math Parity.
## Verifies that ordered per-hit pierce bypass, ion drain, quadrant catch, and first-hit shield marks are modeled
## accurately without falsely collapsing high-probability pierce/ion volleys to MAY KILL, while strictly preserving
## the conservative invariant (displayed_kill_tier <= true_kill_prob) across mixed weapons, first-hit marks,
## armor plating, partial shields, overfeedHp, tempHp, reanimate, and round(S * share) cliff boundaries.
## Run: godot --headless --path godot --script res://ui/battle/test/target_card_kill_odds_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")

const DUEL_BASE := {"seed": 5372, "sector": 2, "obj": "rout", "map": "open", "shape": "open", "dep": "line", "kind": "battle", "rounds": 12}

var fails := 0
var passed := 0


func _init() -> void:
	Guard.arm(self, "target_card_kill_odds_check")
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _run() -> void:
	var api := API.new()
	check(api.load_rules() == "", "rules load")
	_check_pierce_no_collapse(api)
	_check_ion_then_hull(api)
	_check_first_hit_marks(api)
	_check_armor_plating_temp_hp(api)
	_check_round_cliff_combinatorics()
	_check_mixed_live_parity(api)
	_check_compat_and_scaling()
	print("target_card_kill_odds_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- helpers

func _duel_setup(api: Object, cfg := {}) -> Array:
	var merged := DUEL_BASE.merged({"fac_player": "sunward", "admiral": "vex", "fleet": ["penitent"], "fac": "meridian", "enemies": ["h_vanguard"]}, true)
	merged.merge(cfg, true)
	api.new_battle_scenario(merged)
	var R: Object = api.R
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	R.B["units"] = [me, foe]
	me.merge({"q": 10, "r": 10, "facing": 0, "hexMoved": 1, "crit": 0.0, "fx": {}}, true)
	foe.merge({"q": 12, "r": 10, "facing": 3, "fold": 0, "ev": 0.0, "reanimate": false, "hullRegen": 0, "overfeedHp": 0.0, "tempHp": 0.0, "shredded": 0.0}, true)
	return [R, me, foe]


func _mk_gun(R: Object, base_id: String, overrides: Dictionary) -> Dictionary:
	var w: Dictionary = R.mkWeapon(base_id, "T", {})
	w.merge({"fired": false, "cdLeft": 0, "off": 0, "r": 6, "crit": 0.0}, true)
	w.merge(overrides, true)
	return w


func _card_for(R: Object, me: Dictionary, foe: Dictionary, guns: Array, called: Variant = null) -> Dictionary:
	var shots: Dictionary = R.previewVolley(me, guns, foe, called, [])
	var rows := []
	for i: int in guns:
		var w: Dictionary = me["weapons"][i]
		var s: Dictionary = shots[i]
		var marks: Dictionary = HudModel.gun_marks(R, me, w, foe, bool(s.rear))
		rows.append({
			"i": i, "name": "Gun %d" % i, "kind": str(w["k"]), "arc": str(w["arc"]), "ready_fire": true,
			"hit": int(s.hit), "dmg": 1, "why": "", "best": i == guns[0], "shots": int(w["shots"]),
			"dmg_mult": roundi(float(s.dmgMult)), "sh_mark": marks.sh, "sh_tip": marks.sh_tip,
			"sh_take": float(s.shield), "hl_take": float(s.hull),
		})
	var sh_sum := 0.0
	var hl_sum := 0.0
	for row: Dictionary in rows:
		sh_sum += float(row.sh_take)
		hl_sum += float(row.hl_take)
	var shown := {
		"id": str(foe["id"]), "exp_shields": roundi(sh_sum), "exp_hull": roundi(hl_sum),
		"shield_meets": TargetCard.meets_left(R.B, str(foe["id"])),
		"arm": HudModel.target_defenses(foe, R).arm, "bearing": guns.size(),
		"hp": float(foe["hp"]), "maxHp": float(foe["maxHp"]),
		"shp": float(R.z0(foe.get("shp"))), "shMax": float(R.z0(foe.get("shMax"))),
		"sh": foe["sh"], "quad": int(shots[guns[0]].quad), "weapon_odds": rows,
	}
	return TargetCard.volley_of(shown, R, me, foe, called)


func _fire_kill_rate(R: Object, me: Dictionary, foe: Dictionary, guns: Array, trials: int, called: Variant = null) -> float:
	var kept_me: Dictionary = me.duplicate(true)
	var kept_foe: Dictionary = foe.duplicate(true)
	var kept_tr: Variant = R.B["tr"].duplicate(true) if R.B.get("tr") is Dictionary else null
	var dead := 0
	for _n in trials:
		me.clear()
		me.merge(kept_me.duplicate(true))
		foe.clear()
		foe.merge(kept_foe.duplicate(true))
		if kept_tr != null:
			R.B["tr"] = (kept_tr as Dictionary).duplicate(true)
		R.B["over"] = null
		R.events.clear()
		for i: int in guns:
			if not R.jt(foe.get("dead")):
				var _fired_ok: bool = R.fireWeapon(me, i, foe, {"called": called} if called != null else {})
		if R.jt(foe.get("dead")) or float(foe["hp"]) <= 0.0:
			dead += 1
	me.clear()
	me.merge(kept_me.duplicate(true))
	foe.clear()
	foe.merge(kept_foe.duplicate(true))
	if kept_tr != null:
		R.B["tr"] = (kept_tr as Dictionary).duplicate(true)
	R.B["over"] = null
	R.events.clear()
	return float(dead) / float(trials)


static func _jsround(x: float) -> float:
	var c := ceilf(x)
	return c if c - 0.5 <= x else c - 1.0


# ---------------------------------------------------------------- 1. 95% pierce shots (no false collapse)

func _check_pierce_no_collapse(api: Object) -> void:
	# (a) 95% hit, 60% shield-pierce weapon against heavy 40 shield and 10 hull (20% armor):
	# min roll through damage = 25 * 0.85 * 0.6 * 0.8 = 10.2 -> rounds to 10 >= 10 hull.
	# Previously collapsed to 0% (MAY KILL) because held = 40 * 0.8 = 32 was added to hull.
	var duel := _duel_setup(api)
	var R: Object = duel[0]
	var me: Dictionary = duel[1]
	var foe: Dictionary = duel[2]
	me["aim"] = 100.0
	me["dmg"] = 1.0
	me["weapons"] = [_mk_gun(R, "lance", {"dmg": 25.0, "shots": 1, "pierce": 0.6, "ion": 1.0, "armorPierce": 0.0})]
	foe.merge({"hp": 10.0, "maxHp": 60.0, "shp": 40.0, "shMax": 40.0, "armor": 0.2, "cov": [0.95, 0.95, 0.95, 0.95]}, true)
	R.syncShields(foe)
	var card := _card_for(R, me, foe, [0])
	var f := TargetCard.forecast_for(card)
	R.rng.rnd_seed(53721)
	var real := _fire_kill_rate(R, me, foe, [0], 1500)
	check(f.hull.word == "EXPECTED" and float(f.hull.odds) >= 0.94 and float(f.hull.odds) <= real + 0.03,
		"95%% pierce shot through 40 shield reports EXPECTED ~95%%, not MAY KILL (card=%.3f %s, real=%.3f)" % [float(f.hull.odds), f.hull.word, real])

	# (b) 100% sure-hit pierce shot with min roll >= hull reports DESTROYED (SURE KILL).
	var sure_gun: Array[Dictionary] = [{"ready_fire": true, "hit": 100, "shots": 1, "sh_take": 10.0, "hl_take": 15.0,
		"hits": [{"hit": 1.0, "hull": 25.0, "drain": 10.0, "saves": 1.0}]}]
	var f_sure := TargetCard.forecast_for({"bearing": 1, "hp": 12.0, "maxHp": 40.0, "shp": 50.0, "shMax": 50.0,
		"share": 0.95, "shield_meets": TargetCard.EVERY_HIT, "weapon_odds": sure_gun})
	check(f_sure.hull.word == "DESTROYED" and float(f_sure.hull.odds) >= TargetCard.CERTAIN,
		"100%% sure pierce shot (min through 12.75 -> 13 >= 12) reports DESTROYED (%s)" % [f_sure.hull])

	# (c) Borderline 95% pierce shot where true kill chance is below 50%: stays POSSIBLE (conservative).
	foe["hp"] = 13.0
	var card_low := _card_for(R, me, foe, [0])
	var f_low := TargetCard.forecast_for(card_low)
	R.rng.rnd_seed(53722)
	var real_low := _fire_kill_rate(R, me, foe, [0], 1500)
	check(f_low.hull.word == "POSSIBLE" and float(f_low.hull.odds) <= real_low + 0.03 and real_low < 0.5,
		"borderline pierce shot below 50%% stays POSSIBLE and conservative (card=%.3f %s, real=%.3f)" % [float(f_low.hull.odds), f_low.hull.word, real_low])

	# (d) Mixed 100%-pierce pulsar + non-pierce turret against 40 shield and 15 hull:
	# Previously turret's saves=0.8 caused held=32 to crush pulsar's 95% kill to 0%.
	me["weapons"] = [
		_mk_gun(R, "lance", {"dmg": 25.0, "shots": 1, "pierce": 1.0, "ion": 1.0, "armorPierce": 0.0}),
		_mk_gun(R, "turret", {"dmg": 5.0, "shots": 1, "pierce": 0.0, "ion": 1.0, "armorPierce": 0.0}),
	]
	foe.merge({"hp": 15.0, "shp": 40.0, "armor": 0.2}, true)
	R.syncShields(foe)
	var card_mix := _card_for(R, me, foe, [0, 1])
	var f_mix := TargetCard.forecast_for(card_mix)
	R.rng.rnd_seed(53723)
	var real_mix := _fire_kill_rate(R, me, foe, [0, 1], 1500)
	check(f_mix.hull.word == "EXPECTED" and float(f_mix.hull.odds) >= 0.94 and float(f_mix.hull.odds) <= real_mix + 0.03,
		"100%% pierce pulsar + non-pierce turret keeps ~95%% EXPECTED (card=%.3f %s, real=%.3f)" % [float(f_mix.hull.odds), f_mix.hull.word, real_mix])


# ---------------------------------------------------------------- 2. Ion drain followed by hull shots

func _check_ion_then_hull(api: Object) -> void:
	var duel := _duel_setup(api)
	var R: Object = duel[0]
	var me: Dictionary = duel[1]
	var foe: Dictionary = duel[2]
	me["aim"] = 100.0
	me["dmg"] = 1.0
	var ion_gun := _mk_gun(R, "ion", {"dmg": 10.0, "shots": 1, "pierce": 0.0, "ion": 2.0, "armorPierce": 0.0})
	var hull_gun := _mk_gun(R, "turret", {"dmg": 15.0, "shots": 1, "pierce": 0.0, "ion": 1.0, "armorPierce": 0.0})
	foe.merge({"hp": 10.0, "maxHp": 60.0, "shp": 16.0, "shMax": 20.0, "armor": 0.0, "cov": [0.95, 0.95, 0.95, 0.95]}, true)
	R.syncShields(foe)

	# Order A: Ion first, then hull cannon -> Ion drains 15 of 16 shield, cannon finishes 10 hull (~90% kill).
	me["weapons"] = [ion_gun.duplicate(true), hull_gun.duplicate(true)]
	var f_ab := TargetCard.forecast_for(_card_for(R, me, foe, [0, 1]))
	R.rng.rnd_seed(53724)
	var real_ab := _fire_kill_rate(R, me, foe, [0, 1], 1500)
	check(f_ab.hull.word == "EXPECTED" and float(f_ab.hull.odds) >= 0.85 and float(f_ab.hull.odds) <= real_ab + 0.03,
		"ion drain then hull cannon reports EXPECTED ~90%% (card=%.3f %s, real=%.3f)" % [float(f_ab.hull.odds), f_ab.hull.word, real_ab])

	# Order B: Hull cannon first, then Ion -> Cannon hits full shield (0..2 hull), Ion only deals 10 dmg -> much lower kill odds.
	me["weapons"] = [hull_gun.duplicate(true), ion_gun.duplicate(true)]
	var f_ba := TargetCard.forecast_for(_card_for(R, me, foe, [0, 1]))
	R.rng.rnd_seed(53725)
	var real_ba := _fire_kill_rate(R, me, foe, [0, 1], 1500)
	check(float(f_ba.hull.odds) < float(f_ab.hull.odds) - 0.2 and float(f_ba.hull.odds) <= real_ba + 0.03,
		"reversed [cannon, ion] order has lower odds and never overstates (ab=%.3f, ba=%.3f, real_ba=%.3f)" % [float(f_ab.hull.odds), float(f_ba.hull.odds), real_ba])

	# Edge case where hl_all * 1.15 < hp because gun 0 hits 75% (ion) and gun 1 hits 95% (20 dmg) against 20sh/18hp:
	# Gun 0 drains all 20 shield and overflows >= 1 hull (25*0.85=21.25 > 20, 10*0.85 - 20*0.4 = 0.5 -> 1 hull),
	# so Gun 1's >= 17 hull kills on 100% of landed pairs: exact true kill prob = 0.75 * 0.95 = 0.7125 (must NOT vanish to "").
	var ion75_hull95: Array[Dictionary] = [
		{"ready_fire": true, "hit": 75, "shots": 1, "sh_take": 15.0, "hl_take": 0.0,
			"hits": [{"hit": 0.75, "hull": 10.0, "drain": 25.0, "saves": 0.4}]},
		{"ready_fire": true, "hit": 95, "shots": 1, "sh_take": 4.75, "hl_take": 14.25,
			"hits": [{"hit": 0.95, "hull": 20.0, "drain": 20.0, "saves": 1.0}]},
	]
	var f_edge := TargetCard.forecast_for({"bearing": 2, "hp": 18.0, "maxHp": 40.0, "shp": 20.0, "shMax": 20.0,
		"share": 1.0, "shield_meets": TargetCard.EVERY_HIT, "weapon_odds": ion75_hull95})
	check(f_edge.hull.word == "EXPECTED" and float(f_edge.hull.odds) > 0.70 and float(f_edge.hull.odds) <= 0.7126,
		"ion(75%%)+hull(95%%) vs 18hp still reports EXPECTED even when smeared hl_all*1.15 < hp (odds=%.4f %s)" % [float(f_edge.hull.odds), f_edge.hull.word])
	# At hp = 20, exact true kill prob is 0.6328; model stays strictly <= 0.6328 and still reports EXPECTED (> 0.5).
	var f_edge20 := TargetCard.forecast_for({"bearing": 2, "hp": 20.0, "maxHp": 40.0, "shp": 20.0, "shMax": 20.0,
		"share": 1.0, "shield_meets": TargetCard.EVERY_HIT, "weapon_odds": ion75_hull95})
	check(f_edge20.hull.word == "EXPECTED" and float(f_edge20.hull.odds) > 0.55 and float(f_edge20.hull.odds) <= 0.6328,
		"ion(75%%)+hull(95%%) vs 20hp reports EXPECTED and stays <= exact 0.6328 (odds=%.4f %s)" % [float(f_edge20.hull.odds), f_edge20.hull.word])


# ---------------------------------------------------------------- 3. First-hit shield marks

func _check_first_hit_marks(api: Object) -> void:
	var duel := _duel_setup(api)
	var R: Object = duel[0]
	var me: Dictionary = duel[1]
	var foe: Dictionary = duel[2]
	me["aim"] = 100.0
	me["dmg"] = 1.0
	var pulsar := _mk_gun(R, "lance", {"dmg": 8.0, "shots": 1, "pierce": 1.0, "ion": 1.0, "armorPierce": 0.0})
	var cannon := _mk_gun(R, "turret", {"dmg": 22.0, "shots": 1, "pierce": 0.0, "ion": 1.0, "armorPierce": 0.0})
	foe.merge({"hp": 20.0, "maxHp": 60.0, "shp": 40.0, "shMax": 40.0, "armor": 0.0, "cov": [0.95, 0.95, 0.95, 0.95]}, true)
	R.syncShields(foe)
	if not (R.B.get("tr") is Dictionary):
		R.B["tr"] = {}

	# (a) meets == 1 (sunTarget unspent): [pulsar, cannon] -> pulsar spends mark, cannon bypasses 40 shield and kills (~90%).
	R.B["tr"].merge({"sunTarget": foe["id"], "sunFirstDone": 0, "grandTarget": null, "firstStopTarget": null}, true)
	me["weapons"] = [pulsar.duplicate(true), cannon.duplicate(true)]
	var f_m1 := TargetCard.forecast_for(_card_for(R, me, foe, [0, 1]))
	R.rng.rnd_seed(53726)
	var real_m1 := _fire_kill_rate(R, me, foe, [0, 1], 1500)
	check(f_m1.hull.word == "EXPECTED" and float(f_m1.hull.odds) >= 0.85 and float(f_m1.hull.odds) <= real_m1 + 0.03,
		"marked(1) [pulsar, cannon] models mark spend accurately (card=%.3f %s, real=%.3f)" % [float(f_m1.hull.odds), f_m1.hull.word, real_m1])

	# (b) meets == 1 reversed: [cannon, pulsar] -> cannon hits 40 shield, weak pulsar deals 8 -> 0% kill.
	me["weapons"] = [cannon.duplicate(true), pulsar.duplicate(true)]
	var f_m1_rev := TargetCard.forecast_for(_card_for(R, me, foe, [0, 1]))
	R.rng.rnd_seed(53727)
	var real_m1_rev := _fire_kill_rate(R, me, foe, [0, 1], 800)
	check(float(f_m1_rev.hull.odds) == 0.0 and real_m1_rev == 0.0,
		"marked(1) [cannon, pulsar] never overstates (card=%.3f, real=%.3f)" % [float(f_m1_rev.hull.odds), real_m1_rev])

	# (c) meets == 1 with stoppable torpedo first: torpedo MUST NOT be trusted to spend the mark!
	var torp_first: Array[Dictionary] = [
		{"ready_fire": true, "kind": "torp", "hit": 95, "shots": 1, "sh_take": 5.0, "hl_take": 0.0,
			"hits": [{"hit": 0.95, "hull": 5.0, "drain": 5.0, "saves": 1.0}]},
		{"ready_fire": true, "kind": "battery", "hit": 95, "shots": 1, "sh_take": 1.0, "hl_take": 20.0,
			"hits": [{"hit": 0.95, "hull": 25.0, "drain": 25.0, "saves": 1.0}]},
	]
	var torp_odds := TargetCard._kill_odds(torp_first, 20.0, 40.0, 0.95, 1)
	check(torp_odds == 0.0, "marked(1) stoppable torpedo ahead of cannon is not trusted to spend mark (got %.4f)" % torp_odds)

	# (d) meets == 0 (grandTarget spent): cannon alone bypasses 40 shield and kills (~95% if min roll >= 20, here 22*0.85=18.7 -> ~68%).
	R.B["tr"].merge({"sunTarget": null, "grandTarget": foe["id"], "grandFirstDone": 1}, true)
	me["weapons"] = [cannon.duplicate(true)]
	var f_m0 := TargetCard.forecast_for(_card_for(R, me, foe, [0]))
	R.rng.rnd_seed(53728)
	var real_m0 := _fire_kill_rate(R, me, foe, [0], 1500)
	check(f_m0.hull.word == "EXPECTED" and float(f_m0.hull.odds) > 0.55 and float(f_m0.hull.odds) <= real_m0 + 0.03,
		"marked(0) spent mark bypasses shield cleanly (card=%.3f %s, real=%.3f)" % [float(f_m0.hull.odds), f_m0.hull.word, real_m0])


# ---------------------------------------------------------------- 4. Armor plating, overfeedHp, tempHp, reanimate

func _check_armor_plating_temp_hp(api: Object) -> void:
	var duel := _duel_setup(api)
	var R: Object = duel[0]
	var me: Dictionary = duel[1]
	var foe: Dictionary = duel[2]
	me["aim"] = 100.0
	me["dmg"] = 1.0
	# Mixed armor-pierce (50% AP) + plain ion against 40% armor, 12 shield, 10 hp + 10 overfeedHp + 8 tempHp (= 28 total).
	me["weapons"] = [
		_mk_gun(R, "ion", {"dmg": 12.0, "shots": 1, "pierce": 0.0, "ion": 2.0, "armorPierce": 0.0}),
		_mk_gun(R, "lance", {"dmg": 28.0, "shots": 1, "pierce": 0.5, "ion": 1.0, "armorPierce": 0.5}),
	]
	foe.merge({"hp": 10.0, "maxHp": 60.0, "shp": 12.0, "shMax": 20.0, "armor": 0.4, "cov": [0.95, 0.95, 0.95, 0.95],
		"overfeedHp": 10.0, "tempHp": 8.0}, true)
	R.syncShields(foe)
	var f_pl := TargetCard.forecast_for(_card_for(R, me, foe, [0, 1]))
	R.rng.rnd_seed(53729)
	var real_pl := _fire_kill_rate(R, me, foe, [0, 1], 1500)
	check(f_pl.hull.word != "EXPECTED" and float(f_pl.hull.odds) <= real_pl + 0.03 and real_pl < 0.5,
		"armor + overfeedHp + tempHp drops below 50%% and stays conservative (card=%.3f %s, real=%.3f)" % [float(f_pl.hull.odds), f_pl.hull.word, real_pl])

	# Lower overfeedHp + tempHp so volley reliably clears hp + plating + tempHp (= 16 total) through shield & armor.
	foe.merge({"overfeedHp": 3.0, "tempHp": 3.0}, true)
	var f_pl2 := TargetCard.forecast_for(_card_for(R, me, foe, [0, 1]))
	R.rng.rnd_seed(53730)
	var real_pl2 := _fire_kill_rate(R, me, foe, [0, 1], 1500)
	check(f_pl2.hull.word == "EXPECTED" and float(f_pl2.hull.odds) > 0.75 and float(f_pl2.hull.odds) <= real_pl2 + 0.03,
		"ion + AP pierce lance clears hp+overfeedHp+tempHp cleanly (card=%.3f %s, real=%.3f)" % [float(f_pl2.hull.odds), f_pl2.hull.word, real_pl2])

	# Reanimate reduces odds by (1 - REBUILDS) and never overstates.
	foe["reanimate"] = true
	var f_re := TargetCard.forecast_for(_card_for(R, me, foe, [0, 1]))
	R.rng.rnd_seed(53731)
	var real_re := _fire_kill_rate(R, me, foe, [0, 1], 1500)
	check(float(f_re.hull.odds) <= float(f_pl2.hull.odds) * (1.0 - TargetCard.REBUILDS) + 0.001 and float(f_re.hull.odds) <= real_re + 0.03,
		"reanimate scales kill odds conservatively (card=%.3f, real=%.3f)" % [float(f_re.hull.odds), real_re])


# ---------------------------------------------------------------- 5. Exact combinatorics on round(S * share) cliff trap

func _check_round_cliff_combinatorics() -> void:
	# Adversarial 3-shot mixed [normal, ion=2.0, normal] volley starting at S0=20.0 where S - round(S*cov)
	# jumps downward when S*cov crosses a half-integer, testing that _shield_after_hit's upper envelope
	# prevents any inversion across every coverage share and HP value.
	var shots: Array[Dictionary] = [
		{"hits": [{"hit": 1.0, "hull": 10.0, "drain": 10.0, "saves": 1.0}]},
		{"hits": [{"hit": 1.0, "hull": 10.0, "drain": 20.0, "saves": 0.5}]},
		{"hits": [{"hit": 1.0, "hull": 10.0, "drain": 10.0, "saves": 1.0}]},
	]
	var viol := []
	var checked := 0
	var steps := 16   # 16^3 = 4,096 midpoint roll triples per coverage share
	for cov: float in [0.35, 0.45, 0.5, 0.65, 0.95, 1.0]:
		var counts := PackedInt32Array()
		var _rc := counts.resize(36)
		counts.fill(0)
		for a in steps:
			var r1 := 0.85 + 0.3 * (float(a) + 0.5) / float(steps)
			var sc1 := _jsround(20.0 * cov)
			var t1 := minf(10.0 * r1, sc1)
			var s1 := 20.0 - t1
			if t1 > 0.0 and s1 < 1.0:
				s1 = 0.0
			var h1 := int(_jsround(10.0 * r1 - t1))
			for b in steps:
				var r2 := 0.85 + 0.3 * (float(b) + 0.5) / float(steps)
				var sc2 := _jsround(s1 * cov)
				var t2 := minf(20.0 * r2, sc2)
				var s2 := s1 - t2
				if t2 > 0.0 and s2 < 1.0:
					s2 = 0.0
				var h2 := int(_jsround(10.0 * r2 - t2 * 0.5))
				for c in steps:
					var r3 := 0.85 + 0.3 * (float(c) + 0.5) / float(steps)
					var sc3 := _jsround(s2 * cov)
					var t3 := minf(10.0 * r3, sc3)
					var h3 := int(_jsround(10.0 * r3 - t3))
					var tot := mini(35, h1 + h2 + h3)
					counts[tot] += 1
		var total := float(steps * steps * steps)
		for hp in range(1, 26):
			var kills := 0
			for d in range(hp, 36):
				kills += counts[d]
			var exact_p := float(kills) / total
			var card_p := TargetCard._kill_odds(shots, float(hp), 20.0, cov, TargetCard.EVERY_HIT)
			checked += 1
			if card_p > exact_p + 0.002:
				viol.append([cov, hp, card_p, exact_p])
	check(checked == 150 and viol.is_empty(),
		"150 round(S*share) cliff combinatorics cases stay strictly <= exact truth (%d checked, %d violations: %s)" % [checked, viol.size(), viol.slice(0, 4)])


# ---------------------------------------------------------------- 6. Broad live rules.gd parity sweep

func _check_mixed_live_parity(api: Object) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5372
	var viol := []
	var shielded_expected := 0
	var tested := 0
	var duels := [
		{"fac_player": "sunward", "admiral": "vex", "fleet": ["cathedral", "penitent"], "fac": "meridian", "enemies": ["h_vanguard", "h_interdictor"]},
		{"fac_player": "glasswrights", "admiral": "vaelen", "fleet": ["i_carrier", "i_song"], "fac": "sunward", "enemies": ["penitent", "cathedral"]},
		{"fac_player": "meridian", "admiral": "kassar", "fleet": ["h_vanguard", "h_picket"], "fac": "chorus", "enemies": ["b_razor", "b_drone"]},
	]
	for fight: Dictionary in duels:
		api.new_battle_scenario(DUEL_BASE.merged(fight, true))
		var R: Object = api.R
		if not (R.B.get("tr") is Dictionary):
			R.B["tr"] = {}
		var ours: Array = R.alive("player").filter(func(u: Dictionary) -> bool: return not R.jt(u.get("isSq")))
		var theirs: Array = R.alive("enemy").filter(func(u: Dictionary) -> bool: return not R.jt(u.get("isSq")))
		for case_i in 20:
			var me: Dictionary = ours[rng.randi_range(0, ours.size() - 1)]
			var foe: Dictionary = theirs[rng.randi_range(0, theirs.size() - 1)]
			var kept_units: Array = R.B["units"]
			var kept_me: Dictionary = me.duplicate(true)
			var kept_foe: Dictionary = foe.duplicate(true)
			var kept_tr: Dictionary = (R.B["tr"] as Dictionary).duplicate(true)
			R.B["units"] = [me, foe]
			var stand: Vector3i = [Vector3i(-1, 0, 0), Vector3i(-2, 0, 0), Vector3i(0, 2, 4), Vector3i(2, 0, 3)][case_i % 4]
			me.merge({"q": int(foe["q"]) + stand.x, "r": int(foe["r"]) + stand.y, "facing": stand.z, "hexMoved": 1}, true)
			if case_i % 5 == 0:
				me["spillReady"] = 1
				me["fx"] = (me["fx"] as Dictionary).merged({"spill": 0.35}, true)
			if case_i % 7 == 0:
				me["treeIterFire"] = 0.25
			var sh_max := float(R.z0(foe.get("shMax")))
			var sh_now := minf(sh_max, float(rng.randi_range(4, 30))) if sh_max > 0.0 and case_i % 6 != 0 else 0.0
			var overfeed := float(rng.randi_range(1, 10)) if case_i % 3 == 0 else 0.0
			var temp_hp := float(rng.randi_range(1, 8)) if case_i % 4 == 0 else 0.0
			foe.merge({"facing": rng.randi_range(0, 5), "fold": 0, "shp": sh_now, "overfeedHp": overfeed, "tempHp": temp_hp,
				"hp": float(rng.randi_range(3, 28)), "reanimate": case_i % 9 == 0}, true)
			R.syncShields(foe)
			R.B["tr"].merge({"sunTarget": null, "grandTarget": null, "firstStopTarget": null, "sunFirstDone": 0, "grandFirstDone": 0, "firstStopDone": 0}, true)
			if case_i % 6 == 1:
				R.B["tr"]["sunTarget"] = foe["id"]
				R.B["tr"]["sunFirstDone"] = case_i % 2
			elif case_i % 6 == 2:
				R.B["tr"]["grandTarget"] = foe["id"]
				R.B["tr"]["grandFirstDone"] = case_i % 2
			var guns := []
			for wi in (me["weapons"] as Array).size():
				var w: Dictionary = me["weapons"][wi]
				if str(w["k"]) != "flak" and R.canFire(me, w, foe):
					guns.append(wi)
			if not guns.is_empty():
				if case_i % 2 == 1 and guns.size() > 1:
					guns.reverse()
				var called: Variant = [null, null, "prow", "mid", "eng"][case_i % 5]
				var card := _card_for(R, me, foe, guns, called)
				var f := TargetCard.forecast_for(card)
				var odds := float(f.hull.odds)
				var word := str(f.hull.word)
				if odds > 0.0 or word != "":
					tested += 1
					if sh_now > 0.0 and word == "EXPECTED":
						shielded_expected += 1
					R.rng.rnd_seed(53720 + tested)
					var trials := 300
					var real := _fire_kill_rate(R, me, foe, guns, trials, called)
					var se := sqrt(maxf(real * (1.0 - real), 1.0 / float(trials)) / float(trials))
					if odds > real + 2.0 * se or (word == "EXPECTED" and real <= 0.54) or (word == "DESTROYED" and real < 1.0):
						trials = 4000
						R.rng.rnd_seed(93720 + tested)
						real = _fire_kill_rate(R, me, foe, guns, trials, called)
						se = sqrt(maxf(real * (1.0 - real), 1.0 / float(trials)) / float(trials))
					if odds > real + 3.5 * se or (word == "EXPECTED" and real + 3.5 * se <= 0.5) or (word == "DESTROYED" and real < 1.0):
						viol.append([me["cls"], foe["cls"], sh_now, foe["hp"], overfeed, temp_hp, word, odds, real])
			R.B["units"] = kept_units
			me.clear()
			me.merge(kept_me)
			foe.clear()
			foe.merge(kept_foe)
			R.B["tr"] = kept_tr
	check(tested >= 25 and shielded_expected >= 4 and viol.is_empty(),
		"live rules.gd mixed parity sweep: %d tested, %d shielded EXPECTED, %d violations (%s)" % [tested, shielded_expected, viol.size(), viol.slice(0, 3)])


# ---------------------------------------------------------------- 7. Backward compat & extreme scaling

func _check_compat_and_scaling() -> void:
	# 3-arg direct call still works identically.
	var plain: Array[Dictionary] = [{"hit": 80, "shots": 1, "hl_take": 20.0}]
	var p3 := TargetCard._kill_odds(plain, 10.0, 0.0)
	check(is_equal_approx(p3, 0.8), "3-arg _kill_odds backward compatibility (got %.4f)" % p3)

	# Extreme HP (1206) and shield (700) coarsening completes fast and conservatively.
	var big_guns: Array[Dictionary] = []
	for _i in 6:
		big_guns.append({"hits": [
			{"hit": 0.9, "hull": 260.0, "drain": 130.0, "saves": 0.8},
			{"hit": 0.9, "hull": 260.0, "drain": 130.0, "saves": 0.8},
		]})
	var t0 := Time.get_ticks_msec()
	var big_odds := TargetCard._kill_odds(big_guns, 1206.0, 700.0, 0.8, TargetCard.EVERY_HIT)
	var elapsed := Time.get_ticks_msec() - t0
	check(big_odds > 0.95 and big_odds <= 1.0 and elapsed < 2000,
		"extreme 12-shot 1206hp/700sh coarsened DP is accurate and fast (odds=%.4f in %d ms)" % [big_odds, elapsed])
