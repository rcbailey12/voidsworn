extends SceneTree
## Issue 4832. The Dominion concentrates its fire ahead. Totality can mend two hulls.
const API := preload("res://rules/battle_api.gd")
const Guard := preload("res://tools/ci/check_guard.gd")
const Hull := preload("res://fx/fx_hull.gd")
const DOMINION := [["hturbo", "F"], ["hturbo", "F"], ["ion", "F"], ["flak", "T"]]
const LINK := "Restore 20% hull to your most damaged ship within 3 hexes, including yourself. Ships with 6+ CP repair the two most damaged instead."

var api := API.new()
var checks := 0
var failures := 0


func _init() -> void:
	Guard.arm(self, "burn7_q5a_identity_test")
	_run.call_deferred()


func _run() -> void:
	if api.load_rules() != "":
		printerr("FAIL loading rules")
		quit(1)
		return
	_dominion()
	_mounts()
	_eclipse()
	_replay()
	print("Burn-7 Q5a: %d checks, %d failed" % [checks, failures])
	quit(int(failures > 0))


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func _battle(fleet: Array, enemies: Array, seed_n := 7, picks := []) -> void:
	var fac: String = api.R.HULLS[fleet[0]].fac
	var admiral := "maren" if fac == "meridian" else "khepra"
	api.new_battle_scenario({"seed": seed_n, "admiral": admiral, "fac_player": fac, "fleet": fleet,
		"fac": api.R.HULLS[enemies[0]].fac, "enemies": enemies, "obj": "rout", "shape": "open",
		"map": "open", "dep": "line", "kind": "battle", "sector": 1,
		"lineage": {"id": admiral, "picks": picks, "capstone": null, "mastery": 0}})


func _dominion() -> void:
	var r = api.R
	check(r.HULLS.h_dominion.hp == 240, "Dominion has 240 hull")
	check(r.HULLS.h_dominion.w == DOMINION, "Dominion has three forward guns and flak")
	_battle(["h_dominion"], ["d_totality"])
	r.B.terrain.clear()
	r._tc.clear()
	var u: Dictionary = r.caps("player")[0]
	var target: Dictionary = r.caps("enemy")[0]
	u.merge({"q": 8, "r": 8, "facing": 0}, true)
	check(u.maxHp == 240 and u.weapons.map(func(w): return [w.id, w.arc]) == DOMINION, "live Dominion loadout")
	# All three targets are in range. The two beams are at 90 degrees to the bow.
	for spot in [[5, 8], [10, 4], [6, 12]]:
		target.merge({"q": spot[0], "r": spot[1]}, true)
		check(not u.weapons.any(func(w): return r.canFire(u, w, target)), "no ship gun bears at %s" % [spot])
	target.merge({"q": 11, "r": 8}, true)
	for slot in 3:
		check(api.fire(u.id, slot, target.id) and u.weapons[slot].fired, "forward volley from slot %d" % slot)
	check(not r.canFire(u, u.weapons[3], target), "flak cannot fire on a ship")


# The installed H10 still carries broadside limits. Use its socket names and resting bearings
# without requiring the local ship library on CI. A different hull must keep its own limits.
func _mounts() -> void:
	var model := Node3D.new()
	root.add_child(model)
	for slot in 2:
		var pivot := Node3D.new()
		pivot.name = "turret_%d" % slot
		pivot.rotation_degrees.y = -90.0 + (55.0 if slot == 0 else -55.0)
		pivot.set_meta("extras", {"socket": ["HP", "HS"][slot], "slot": slot, "weapon": "hturbo",
			"arc_lo": [30, -150][slot], "arc_hi": [150, -30][slot]})
		model.add_child(pivot)
		for barrel in 2:
			var muzzle := Node3D.new()
			muzzle.name = "hp_w%d_hturbo_%s_%d" % [slot, ["P", "S"][slot], barrel]
			muzzle.position = Vector3(0.2 * barrel - 0.1, 0, -1)
			pivot.add_child(muzzle)
	var hull := Hull.new()
	hull.code = "H10_23"
	hull._read_turrets(model)
	hull._read_points(model)
	hull._turret_clearance(null, null)
	for slot in 2:
		var t: Dictionary = hull.turrets[slot]
		check(t.lo == -60 and t.hi == 60 and hull.turrets_for_slot(slot) == [slot], "H10 shoulder %d limits and slot" % slot)
		for angle in [-60, 0, 60]:
			var aim := (Vector3.RIGHT * 90).rotated(Vector3.UP, deg_to_rad(angle))
			var shots := hull.guns(slot, "hturbo", aim, 3)
			check(shots.size() == 3 and shots.all(func(m): return m.get("tur") == slot and not m.clamped),
				"H10 slot %d uses its own barrels at %d degrees" % [slot, angle])
	# The installed core sits forward of ship centre. A legal bow edge looks wider from there.
	hull.core = Vector3(1.61, 0, 0)
	# The inner lip on the installed model limits each shoulder to about 40 degrees across the bow.
	hull.turrets[0].ymin = -95.0
	hull.turrets[1].ymax = 95.0
	for slot in 2:
		var edge := (Vector3.RIGHT * 90).rotated(Vector3.UP, deg_to_rad(-60 if slot == 0 else 60))
		check(absf(hull.bearing_of(edge - hull.core)) > 60.5, "edge is outside the core-centred cone")
		check(hull.gun_turrets(slot, "hturbo", edge, 3) == [slot], "pre-aim picks shoulder %d at the bow edge" % slot)
		var lead := hull.turret_need(slot, edge, hull.turret_clock)
		var shots := hull.guns(slot, "hturbo", edge, 3)
		check(shots.size() == 3 and shots.all(func(m): return m.get("tur") == slot and m.clamped and absf(m.yaw) == 95),
			"H10 shoulder %d stops at the lip without borrowing the other gun" % slot)
		check(shots.all(func(m): return is_equal_approx(m.get("arrive", -1.0), hull.turret_clock + lead)),
			"H10 shoulder %d lead ends at its clearance stop" % slot)
	hull.jam_turret(0, 0.0, 0.0, 0.0)
	var across := (Vector3.RIGHT * 90).rotated(Vector3.UP, deg_to_rad(-60))
	check(hull.gun_turrets(0, "hturbo", across, 3).is_empty(), "jammed HP does not aim HS")
	check(hull.guns(0, "hturbo", across, 3).all(func(m): return not m.has("tur")), "jammed HP does not fire HS")
	check(hull.guns(1, "hturbo", across, 3).all(func(m): return m.get("tur") == 1), "HS still fires its own volley")
	hull.code = "H9_23"
	hull._read_turrets(model)
	check(hull.turrets[0].lo == 30 and hull.turrets[1].hi == -30, "other hulls keep their limits")
	model.free()


func _eclipse() -> void:
	check(api.R.ABILITIES.reclaim.d == LINK, "Spare frame link explains range, repair and CP threshold")
	for tpl in ["d_harvester", "d_harvester_t"]:
		_battle([tpl], ["h_dominion"])
		var zenith: Dictionary = api.R.caps("player")[0]
		check(zenith.hullRegen == 3, "%s regrows 3 hull" % tpl)
		_link(tpl, "many", [2])
	_link("d_totality", "many", [2, 3])
	for mode in ["only", "burning", "far", "squadron"]:
		_link("d_totality", mode, [1])
	_link("d_totality", "self", [0, 1])
	_link("d_totality", "full", [])


func _link(tpl: String, mode: String, expected: Array) -> void:
	_battle([tpl, "d_jackal", "d_scythe", "d_harvester"], ["h_dominion"], 7, ["A:0:1"])
	var r = api.R
	var p: Array = r.caps("player")
	var caster: Dictionary = p[0]
	var label := "%s %s" % [tpl, mode]
	for i in p.size():
		p[i].merge({"q": 8 + i, "r": 8}, true)
	var enemy: Dictionary = r.caps("enemy")[0]
	enemy.merge({"q": 8, "r": 9, "hp": 1}, true)
	# The last ship has more hull left than either escort, but a smaller fraction than the Flare.
	if mode != "full":
		p[1].hp = 30
	if mode in ["many", "burning", "far", "squadron"]:
		p[2].hp = 10
	match mode:
		"many": p[3].hp = 50
		"burning": p[2].burning = true
		"far": p[2].q = 12
		"squadron": p[2].isSq = true
		"self": caster.hp = 20
		"only":
			p[1].q = 11
			p[1].hp = p[1].maxHp - 1
			p[3].q = 9
	var before := p.map(func(x): return x.hp)
	api.take_events()
	api.take_structured_events()
	check(api.ability(caster.id) == (not expected.is_empty()), label + " activation")
	var heals := api.take_structured_events().filter(func(e): return e.t == "heal" and e.source == "reclaim")
	var events := api.take_events()
	var ids := expected.map(func(i): return p[i].id)
	check(heals.map(func(e): return e.unit) == ids, label + " repairs in damage order")
	check(events.filter(func(e): return e.t == "float" and e.text.ends_with(" hull")).map(func(e): return e.unit) == ids,
		label + " repair callouts")
	var logs := events.filter(func(e): return e.t == "log" and "Spare frame link:" in e.text)
	check(logs.size() == expected.size() and enemy.hp == 1, label + " one log per ally")
	for i in p.size():
		var amount := mini(roundi(p[i].maxHp / 5.0), p[i].maxHp - before[i]) if i in expected else 0
		check(p[i].hp == before[i] + amount, "%s ship %d hull" % [label, i])
		check((p[i].get("treeRepaired") == 1 and p[i].get("treeRepairedRound") == r.B.round) == (i in expected),
			"%s ship %d repair mark" % [label, i])
		if i in expected:
			var who: String = "its own hull" if i == 0 else p[i].name
			var line := "%s restores %s (Spare frame link: +%d hull)." % [caster.name, who, amount]
			check(logs.any(func(e): return e.text == line), label + " " + line)


func _step(game: API) -> Array:
	if game.phase == "enemy":
		return game.step()
	var waiting := game._pendingP()
	if waiting.is_empty():
		game.end_activation()
	else:
		game.ai_activate(waiting[0].id)
	return game.take_events()


# Resume on a fresh API. Compare the next activations, including damage rolls and presentation events.
func _replay() -> void:
	var fleets := [["h_dominion", "h_picket"], ["d_totality", "d_harvester", "d_scythe"]]
	for side in 2:
		for seed_n in [7, 4832, 7319]:
			api.round_saves = true
			_battle(fleets[side], fleets[1 - side], seed_n)
			for i in 30:
				if api.round_snap_round >= 2 or api.phase not in ["player", "enemy"]:
					break
				_step(api)
			var snap := api.take_round_snapshot()
			var back := API.new()
			var label := "%s seed %d" % [fleets[side][0], seed_n]
			if snap.get("round") != 2 or back.load_rules() != "" or back.restore_round(snap.bytes, snap.size, snap.fp) != "":
				check(false, label + " restore round two")
				continue
			api.take_events()
			back.take_events()
			for i in 8:
				if api.phase not in ["player", "enemy"]:
					break
				var same: bool = _step(api) == _step(back) and api.view() == back.view() and api.R.rng.rng_s == back.R.rng.rng_s
				check(same and api.halted == "" and back.halted == "", "%s activation %d" % [label, i])
				if not same:
					break
