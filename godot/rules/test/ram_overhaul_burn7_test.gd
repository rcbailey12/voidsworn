# Issue 4775. Compare the public ram forecast with the resolved order on seeded boards.
extends SceneTree

const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const Campaign = preload("res://campaign/campaign.gd")
const Guard = preload("res://tools/ci/check_guard.gd")
var api := API.new()
var r: Rules
var u: Dictionary
var t: Dictionary
var a: Dictionary
var b: Dictionary
var checks := 0
var failed := 0


func _init() -> void:
	Guard.arm(self, "ram_overhaul_burn7_test")
	var err := api.load_rules()
	if err != "":
		printerr(err)
		quit(2)
		return
	r = api.R
	_factions()
	_offers()
	_forecasts()
	_wings()
	_rounding()
	_shockwave()
	_exclusions()
	_victory()
	print("Burn-7 ram: %d checks, %d failed" % [checks, failed])
	quit(1 if failed else 0)


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL ", label)


func _board(seed_value := 7, enemy := false) -> void:
	var attackers := ["c_reaver", "c_raider"]
	var defenders := ["h_picket", "h_interdictor", "h_picket_i"]
	api.new_battle_scenario({"seed": seed_value, "admiral": "maren" if enemy else "grax",
		"fac_player": "meridian" if enemy else "hullbreakers", "fleet": defenders if enemy else attackers,
		"fac": "hullbreakers" if enemy else "meridian", "enemies": attackers if enemy else defenders,
		"sector": 1, "kind": "battle", "obj": "rout", "shape": "open", "map": "open", "dep": "line", "alt": false})
	r.B.terrain = {}
	r.B.cp0 = null
	r._tc = {}
	var charging := r.caps("enemy" if enemy else "player")
	var marks := r.caps("player" if enemy else "enemy")
	u = charging[0]
	t = marks[0]
	a = marks[1]
	b = marks[2]
	for ship: Dictionary in r.B.units:
		ship.merge({"fx": {}, "size": 1.0, "shp": 0, "armor": 0.0, "hp": 100.0, "maxHp": 100.0}, true)
		r.syncShields(ship)
	u.merge({"q": 5, "r": 5, "facing": 0, "mp": 4}, true)
	t.merge({"q": 8, "r": 5, "facing": 3}, true)
	a.merge({"q": 9, "r": 5, "hp": 80}, true)
	b.merge({"q": 8, "r": 6, "hp": 45, "maxHp": 50}, true)
	charging[1].merge({"q": 8, "r": 4, "hp": 1}, true)
	r.events.clear()


func _factions() -> void:
	for fac in ["sunward", "hullbreakers"]:
		_board()
		t.maxHp = 200
		t.hp = 160
		u.fac = fac
		var e := r.ramRunEstimate(u, r.ramInfo(u))
		var heavy: bool = fac == "hullbreakers"
		check(e.dmg == (72 if heavy else 60) and e.recoil == (25 if heavy else 30), fac + " damage and recoil")
		check(r._ai_ram_worthwhile(u, t, e) == heavy, fac + " AI threshold")
		check(e.over == 0 and not api.ui_info(u.id).ram.has("splash"), fac + " no excess")


func _offers() -> void:
	var c := Campaign.new()
	check(c.load_tables() == "", "campaign tables load")
	c.persist_on = false
	c.fixed_clock = true
	c.rng.rnd_seed(4775)
	c.META = c.migrateMeta(c.defaultMeta())
	c.META.admirals.vex = true
	c.newRun("vex", "sunward", {})
	c.RUN.fleet = [c.newShip("warden")]
	c.RUN.flagUid = c.RUN.fleet[0].uid
	check(not c.relicUseful("ram", []) and not c.relicPool().has("ram"), "no bare Sunward Iron Ram Charter")
	check(not c.boonOfferPool("rook").has("r_shock"), "no bare Sunward Shockwave")
	c.RUN.boons.append({"id": "r_prow", "r": 0})
	check(c.relicPool().has("ram") and c.boonOfferPool("rook").has("r_shock"), "a ram part restores both offers")


func _forecasts() -> void:
	for n in range(1, 25):
		_board(n)
		var dice := RandomNumberGenerator.new()
		dice.seed = n
		t.shp = dice.randi_range(0, 10)
		u.q = 6 if n % 3 == 0 and n % 5 != 0 else 5
		u.fx.ramCap = 0.1 if n % 5 == 0 else 0.0
		r.syncShields(t)
		var weak := a if n % 2 == 0 else b
		var other := b if is_same(weak, a) else a
		weak.maxHp = dice.randi_range(40, 100)
		weak.hp = 38
		weak.overfeedHp = n % 4
		weak.tempHp = n % 3
		var cap := 50 if n % 5 == 0 else 40
		var over: float = (72 if u.q == 5 else 54) - t.sh[0] - cap
		var damage := roundi(minf(over, weak.maxHp * 0.4)) - n % 4 - n % 3
		var label := "seed %d " % n
		check(r.ramRunEstimate(u, r.ramInfo(u)).over == over, label + "excess after shields")
		var preview: Dictionary = api.ui_info(u.id).ram.get("splash", {})
		check(preview.get("target") == weak.id and preview.get("name") == weak.name and preview.get("dmg") == damage,
			label + "forecast target and damage: " + str(preview))
		check(weak.hp == 38 and weak.overfeedHp == n % 4 and weak.tempHp == n % 3, label + "preview spends nothing")
		var before = other.hp
		check(api.ram(u.id) and api.halted.is_empty(), label + "ram accepted")
		check(weak.hp == 38 - damage and other.hp == before and t.hp == 100 - cap, label + "one capped neighbor")
		var hits: Array = r.events.filter(func(ev): return ev.t == "hit" and ev.get("fx_look") == "ram_splash")
		check(hits.size() == 1 and hits[0].target == preview.get("target") and hits[0].hull == preview.get("dmg"), label + "hit matches forecast")
		check(not r.B.get("boonStats", {}).has("r_shock"), label + "no free Shockwave")


func _wings() -> void:
	_board()
	b.isSq = true
	var splash: Dictionary = api.ui_info(u.id).ram.get("splash", {})
	check(splash.get("target") == a.id and splash.get("dmg") == 32, "forecast skips the weaker wing")
	check(api.ram(u.id) and a.hp == 48 and b.hp == 45, "overflow hits the adjacent ship, leaving the wing intact")
	_board()
	b.isSq = true
	a.q = 10
	check(not api.ui_info(u.id).ram.has("splash") and api.ram(u.id) and b.hp == 45, "a wing alone cannot take overflow")


func _rounding() -> void:
	_board()
	t.maxHp = 179   # 72 raw minus the 71.6 cap leaves 0.4 before rounding.
	var e := r.ramRunEstimate(u, r.ramInfo(u))
	check(e.over > 0.0 and e.over < 0.5, "fractional excess before rounding")
	check(not api.ui_info(u.id).ram.has("splash"), "no zero-impact forecast")
	check(api.ram(u.id) and b.hp == 45, "fractional excess does not hit")
	check(not r.B.combat_events.any(func(h): return h.weapon_id == "ram_overflow"), "no zero-impact combat record")
	check(not r.events.any(func(ev): return ev.t == "aoe_blast" or ev.get("fx_look") == "ram_splash"), "no zero-impact blast or hit")
	check(not r.events.any(func(ev): return ev.t == "float" and ev.unit == b.id), "no zero-impact float")
	_board()
	b.overfeedHp = 12
	b.tempHp = 10
	var splash: Dictionary = api.ui_info(u.id).ram.get("splash", {})
	check(splash.get("target") == b.id and splash.get("dmg") == 0, "real impact can be fully absorbed")
	check(api.ram(u.id) and b.hp == 45 and b.overfeedHp == 0 and b.tempHp == 2, "absorbed impact spends both layers")


func _shockwave() -> void:
	_board()
	u.fx.ramSplash = 0.25
	t.tempHp = 5
	check(api.ram(u.id), "Shockwave ram")
	# 40 primary impact (35 hull), 32 excess capped to 20. Only the 40 powers Shockwave.
	check(t.hp == 65 and b.hp == 15 and a.hp == 70, "Shockwave uses only primary impact")
	check(r.B.boonStats.r_shock == 2, "one Shockwave per neighbor")
	var waves: Array = r.B.combat_events.filter(func(h): return h.weapon_id == "ram_splash")
	check(waves.size() == 2 and waves.all(func(h): return h.hull_applied == 10), "no Shockwave from splash")


func _exclusions() -> void:
	for fac in ["sunward", "chorus", "meridian"]:
		_board()
		u.fac = fac
		check(not api.ui_info(u.id).ram.has("splash") and api.ram(u.id) and b.hp == 45 and a.hp == 80, fac + " cannot splash")
	_board(7, true)
	check(not api.ui_info(u.id).ram.has("splash") and r.ramUnit(u) and b.hp == 45 and a.hp == 80, "enemy Hullbreaker cannot splash")
	_board()
	a.hp = b.hp
	var first := a if a.id < b.id else b
	r.B.units.reverse()
	check(api.ui_info(u.id).ram.splash.target == first.id and api.ram(u.id) and first.hp < 45, "ties use ship id")
	_board()
	b.dead = true
	b.hp = 0
	a.q = 10
	check(not api.ui_info(u.id).ram.has("splash") and api.ram(u.id) and a.hp == 80, "no living adjacent enemy")
	_board()
	b.treeOff = true
	a.merge({"q": 10, "facing": 3, "cls": "Dreadnought"}, true)
	check(api.ui_info(u.id).ram.splash.target == a.id and api.ram(u.id) and a.hp == 48 and b.hp == 45,
		"a two-hex bow is adjacent and an off-board reserve is not")


func _victory() -> void:
	_board()
	r.B.obj = {"type": "hunt"}
	b.flagship = true
	b.hp = 1
	check(api.ram(u.id) and b.dead and not t.dead and r.end_cause == "flagship", "splash alone wins a Hunt")
	check(api.phase == "over" and r.B.over == "win" and not r.B.busy, "Hunt victory completes the order")
	_board()
	a.dead = true
	a.hp = 0
	t.hp = 1
	b.hp = 1
	check(api.ram(u.id) and t.dead and b.dead and b.killedBy == u.name, "both kills belong to the rammer")
	check(api.phase == "over" and r.B.over == "win" and not r.B.busy and api.halted.is_empty(), "victory releases the order")
	var blasts: Array = r.events.filter(func(ev): return ev.t == "aoe_blast" and ev.kind == "ram_splash")
	check(blasts.size() == 1 and blasts[0].targets.size() == 1 and blasts[0].targets[0].unit == b.id, "splash kill sends its blast")
	check(r.events.filter(func(ev): return ev.t == "end" and ev.result == "win").size() == 1, "one victory event")
