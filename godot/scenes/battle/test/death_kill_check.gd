extends SceneTree
## Issue 2345: rules death through live battle playback to the FX ship.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const SV := preload("res://render/ship_view.gd")

var failures := 0


class RecordingFX extends "res://fx/fx.gd":
	var contacts: Array[Vector3] = []
	var standalone_contacts := {}
	var breaking_reaction_pending := false
	var volley_hits: Array = []
	var volley_arrival := -1.0
	var standalone_at := -1.0

	func volley(attacker_id: String, kind: String, target_id: String, opts := {}) -> Dictionary:
		var inverse: Transform3D = ship(target_id).xf().affine_inverse()
		var result := super.volley(attacker_id, kind, target_id, opts)
		volley_hits = opts["hits"]
		for i in opts["shots"].size():
			if opts["shots"][i]:
				contacts.append(inverse * result["points"][i])
				volley_arrival = maxf(volley_arrival, now + float(result["impacts"][i]))
		return result

	func standalone_hit(id: String, hit: Dictionary, from: Vector3, breaking: bool) -> Variant:
		var target = ship(id)
		var prior: Array = target.get_meta("last_hit", [])
		var contact = super.standalone_hit(id, hit, from, breaking)
		standalone_contacts[id] = contact
		standalone_at = now
		if breaking:
			breaking_reaction_pending = not target.has_meta("last_hit") or is_same(prior, target.get_meta("last_hit"))
		return contact


class BattleFixture extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		cine = "off"
		showcase = true
		user_speed = 0.2
		hud = HUD.new()
		add_child(hud)
		sfx = Sfx.new()
		sfx.silent = true
		add_child(sfx)
		death_audio = DeathAudio.new()
		death_audio.sfx = sfx
		add_child(death_audio)

	func _process(_dt: float) -> void:
		if gfx != null:
			gfx.step(0.05)

	func _float(_id, _text: String, _col: Color, _dy := 0.0) -> void:
		pass

	func _tip_completed(_event: Dictionary) -> void:
		pass

	# The fixture starts both views in contact range. This check does not drive ship movement.
	func _play_move(_id, _path: Array, _charge: bool, _ram_target := "") -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "death_kill_check")
	_run.call_deferred()


func _check(ok: bool, detail: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", detail)


func _run() -> void:
	var api := API.new()
	var error := api.load_rules()
	if not error.is_empty():
		printerr("FAIL: ", error)
		quit(1)
		return
	for weapon in ["autocannon", "lance", "torp", ""]:
		await _case(api, weapon)
	await _case(api, "guns", true)
	for kind in ["standalone", "shield break", "ram", "scuttle", "tidal"]:
		await _special_case(api, kind)
	await _shield_short(api, 1)
	await _shield_short(api, 10)
	print("death_kill_check: %d failures" % failures)
	quit(1 if failures else 0)


func _ship(battle: BattleFixture, unit: Dictionary, at: Vector3) -> void:
	var sv := SV.new()
	battle.add_child(sv)
	sv.set_process(false)
	sv.position = at
	sv.rotation.y = 0.47
	sv._ring()
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(8, 2, 3)
	mesh.mesh = box
	mesh.material_override = StandardMaterial3D.new()
	sv.hull.add_child(mesh)
	sv.meshes = [mesh]
	sv._remember_live_hull()
	battle.views[unit["id"]] = sv
	battle._register_fx_ship(unit, sv)


func _case(api: API, weapon: String, wing := false) -> void:
	api.new_battle_scenario("s1")
	var r = api.R
	var burn_out := weapon.is_empty()
	var shooter: Dictionary = r.alive("player")[1]
	if wing:
		shooter = r.makeWing(shooter, {"q": 2, "r": 6}, "fighter")
	var victim: Dictionary = r.alive("enemy")[0]
	shooter.merge({"q": 2, "r": 6, "facing": 0, "crit": -100}, true)
	victim.merge({"q": 5, "r": 6, "facing": 3, "hp": 100 if burn_out else 1, "size": 0.55, "ev": 0, "armor": 0,
		"shMax": 0, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	r.B["terrain"].clear()
	var label := "burn-out" if burn_out else ("squadron" if wing else weapon)
	var gun: Dictionary = r.mkWeapon("autocannon" if burn_out else weapon, "F", {})
	gun.merge({"r": 5, "opt": 3, "acc": 100, "dmg": 8 if burn_out else 24, "shots": 3,
		"fired": false, "cdLeft": 0, "off": 0}, true)
	shooter["weapons"] = [gun]
	var before := api.view()
	var sid: String = shooter["id"]
	var tid: String = victim["id"]
	api.take_events()
	r.rng.rnd_seed(7919)
	_check(r.fireWeapon(shooter, 0, victim), label + ": rules shot fired")
	if burn_out:
		_check(not victim["dead"], "burn-out: earlier volley was not fatal")
		victim["st"]["fire"] = 1
		victim["st"]["fireDmg"] = 200
		r._combat_status(victim, "fire", r._combat_source(shooter, gun))
		r.turnStart(victim["side"])
	var events: Array = []
	var fatal: Dictionary = {}
	for row in r.B["combat_events"]:
		if row["target_ship_id"] == tid and row["is_killing_blow"]:
			fatal = row
	var fatal_shot := -1
	var landed := 0
	for event in api.take_events():
		if event["t"] == "hit" and event["target"] == tid:
			if event.get("hit_stamp", -1) == fatal.get("timestamp", -2):
				fatal_shot = landed
			landed += 1
		if event["t"] in ["fire", "hit", "death"]:
			events.append(event)
	_check(not fatal.is_empty() and victim["dead"], label + ": real rules resolution killed the target")
	var battle := _battle(api, before, [sid, tid])
	var fx: RecordingFX = battle.gfx
	var ship = fx.ship(tid)
	await battle._play_batch({"events": events, "view": api.view()})
	var cause: String = {"autocannon": "blast", "lance": "cut", "torp": "big", "guns": "blast", "": "dark"}[weapon]
	var data := _check_kill(ship, label, cause, weapon, null if burn_out else sid)
	if burn_out:
		_check(fatal.get("weapon_id") == gun["id"], "burn-out: the fatal combat record names the igniting weapon before the strip")
		_check(not fx.contacts.is_empty(), "burn-out: an earlier contact exists in the same batch")
		_check(data.get("contact") == null, label + ": no contact")
		fx.death(sid, "dark")
		_check(fx.ship(sid).get_meta("death_kill", null) == {}, "a caller without kill data gets empty metadata")
	else:
		_check(fatal_shot == 0 and landed > 1, label + ": first shot kills and another shot lands after it")
		_check(fx.contacts.size() > 1 and not fx.contacts[0].is_equal_approx(fx.contacts[-1]),
			label + ": the first and last contacts are different")
		_check(fatal_shot >= 0 and fatal_shot < fx.contacts.size() and data.get("contact") is Vector3
			and (data["contact"] as Vector3).is_equal_approx(fx.contacts[fatal_shot]), label + ": FX gets the fatal shot's hull-local contact")
	battle.queue_free()
	await process_frame
	if burn_out:
		for event in events:
			if event["t"] == "death":
				event.erase("weapon")
				event.erase("hit_stamp")
		battle = _battle(api, before, [sid, tid])
		fx = battle.gfx
		ship = fx.ship(tid)
		await battle._play_batch({"events": events, "view": api.view()})
		var legacy := _check_kill(ship, "unstamped burn-out", "dark", "", null)
		_check(not fx.contacts.is_empty() and legacy.get("contact") == null, "unstamped burn-out: no borrowed point")
		battle.queue_free()
		await process_frame


func _battle(api: API, before: Dictionary, ids: Array) -> BattleFixture:
	var battle := BattleFixture.new()
	root.add_child(battle)
	battle.PACE = api.R.TB.PACE
	battle.V = before
	battle._index_view()
	var fx := RecordingFX.new()
	fx.manual = true
	battle.add_child(fx)
	fx.setup({"quality": "low"})
	fx.defer_initial_cuts = true
	battle.gfx = fx
	var positions := [Vector3(-25, 0, 0), Vector3(12, 0, 6), Vector3(12, 0, -8)]
	for i in ids.size():
		_ship(battle, battle.VU[ids[i]], positions[i])
	return battle


func _check_kill(ship, label: String, cause: String, weapon: String, by: Variant) -> Dictionary:
	var data: Dictionary = ship.get_meta("death_kill", {})
	_check(data.has_all(["weapon", "by", "contact"]) and data.get("weapon") == weapon, label + ": FX gets the rules weapon id")
	_check(data.get("by") == by, label + ": FX gets the killer unit id")
	_check(ship.get_meta("death_cause", "") == cause, label + ": keeps the old death cause")
	return data


func _check_point(data: Dictionary, expected: Variant, label: String) -> void:
	var contact = data.get("contact")
	_check(expected is Vector3 and contact is Vector3 and contact.is_equal_approx(expected), label + ": FX gets the exact hull-local contact")


func _shield_short(api: API, hp: int) -> void:
	api.new_battle_scenario("s1")
	var r = api.R
	var attacker: Dictionary = r.alive("player")[1]
	var victim: Dictionary = r.alive("enemy")[0]
	var sid: String = attacker["id"]
	var tid: String = victim["id"]
	var ids := [sid, tid]
	var label := "lethal shield short" if hp == 1 else "surviving shield short"
	attacker.merge({"q": 2, "r": 6, "facing": 0, "crit": -100, "dmg": 1.0, "fx": {"arcShort": 4}}, true)
	victim.merge({"q": 5, "r": 6, "facing": 3, "hp": hp, "armor": 0.6, "size": 0.55, "ev": 0,
		"shMax": 1, "shp": 1, "cov": [1.0, 0.0, 0.0, 0.0], "route": [0, 0, 0, 0]}, true)
	r.syncShields(victim)
	r.B["terrain"].clear()
	var gun: Dictionary = r.mkWeapon("autocannon", "F", {})
	gun.merge({"pierce": 0, "armorPierce": 0, "r": 5, "opt": 3, "acc": 100, "dmg": 1.6, "shots": 1,
		"fired": false, "cdLeft": 0, "off": 0}, true)
	attacker["weapons"] = [gun]
	var before := api.view()
	var dealt_before := float(attacker["dealt"])
	api.take_events()
	r.rng.rnd_seed(7919)
	# A single rolled hit drains the last point of shield but armour rounds its hull damage to zero.
	_check(r.fireWeapon(attacker, 0, victim), label + ": rules fired the weapon")
	var events := api.take_events()
	var fires := events.filter(func(e): return e.t == "fire" and e.target == tid)
	var hits := events.filter(func(e): return e.t == "hit" and e.target == tid)
	var death := events.filter(func(e): return e.t == "death" and e.unit == tid)
	_check(hits.size() == 2 and hits[0].shield == 1 and hits[0].hull == 0 and is_equal_approx(hits[0].armorFraction, 0.6)
		and hits[1].hull == mini(hp, 4) and hits[1].shield == 0, label + ": separate hull contact after the glance")
	_check(fires.size() == 1 and fires[0].shots == [true] and attacker.dealt - dealt_before == 4
		and victim.hp == maxi(0, hp - 4), label + ": no added shot or rules damage")
	if hp == 1:
		_check(hits.size() == 2 and death.size() == 1 and hits[0].hit_stamp != death[0].hit_stamp
			and hits[1].get("hit_stamp") == death[0].hit_stamp, label + ": fatal stamp belongs to the short, not the shot")
	else:
		_check(death.is_empty(), label + ": still alive")
	var battle := _battle(api, before, ids)
	battle.user_speed = 0.05
	battle.disp[tid] = battle._display_snapshot(battle.VU[tid])
	var fx: RecordingFX = battle.gfx
	var target = fx.ship(tid)
	var playback := events.filter(func(e): return e.t in ["fire", "hit", "death", "shield_down", "section_down"])
	battle.music_hits = 0
	await battle._play_batch({"events": playback, "view": api.view()})
	_check(battle.music_hits == 1, label + ": the music counts one shot, not the short")
	_check(fx.contacts.size() == 1 and fx.volley_hits.size() == 1 and fx.volley_hits[0].hull == 0,
		label + ": FX gets just the one projectile with its original damage")
	_check(fx.standalone_at > fx.volley_arrival and fx.standalone_contacts.get(tid) is Vector3,
		label + ": a hull-local standalone contact follows the shot at hurried pace")
	if hp == 1:
		var data := _check_kill(target, label, str(death[0].cause) if not death.is_empty() else "", gun.id, sid)
		_check_point(data, fx.standalone_contacts.get(tid), label)
	else:
		_check(battle.disp[tid].hp == hp - 4, label + ": displayed hull loses the short damage")
	battle.queue_free()
	await process_frame


func _special_case(api: API, kind: String) -> void:
	api.new_battle_scenario("s1")
	var r = api.R
	var attacker: Dictionary = r.alive("player")[1]
	var victim: Dictionary = r.alive("enemy")[0]
	var splash: Dictionary = r.alive("enemy")[1]
	var sid: String = attacker["id"]
	var tid: String = victim["id"]
	var xid: String = splash["id"]
	var ids := [sid, tid]
	attacker.merge({"q": 2, "r": 6, "facing": 0, "crew": 100, "ab": "nova", "abCd": 0, "mp": 4}, true)
	var shield := 4 if kind == "shield break" else 0
	victim.merge({"q": 5, "r": 6, "facing": 3, "hp": 1, "size": 0.55, "armor": 0, "shMax": shield,
		"shp": shield, "sh": [shield, 0, 0, 0]}, true)
	r.B["terrain"].clear()
	match kind:
		"ram":
			attacker.merge({"hp": 1, "size": 0.55, "armor": 0}, true)
			attacker["fx"]["ramSplash"] = 1.0
			splash.merge({"q": 5, "r": 7, "hp": 1, "size": 0.55}, true)
			ids.append(xid)
		"scuttle":
			victim.merge({"q": 3, "crew": 1, "flagship": true, "boss": false}, true)
		"tidal":
			r.B["well"] = {"q": victim["q"], "r": victim["r"]}
	var before := api.view()
	api.take_events()
	r.rng.rnd_seed(7919)
	match kind:
		"standalone", "shield break":
			_check(r.useAbility(attacker, {"hex": {"q": victim["q"], "r": victim["r"]}}), kind + ": nova fired")
		"ram":
			_check(r.ramUnit(attacker), "ram: rules ram completed")
			_check(attacker["dead"] and splash["dead"], "ram: recoil and quiet-hit splash both killed")
		"scuttle":
			_check(r.boardUnit(attacker, victim), "scuttle: boarding completed")
		"tidal":
			_check(r.wellTick(victim, []) == "dead", "tidal: well killed the target")
			r.flush_deferred()
	_check(victim["dead"], kind + ": real rules resolution killed the target")
	var events: Array = []
	for event in api.take_events():
		if event["t"] in ["ram", "board", "tick", "hit", "death", "shield_down", "section_down"]:
			if event.get("target", event.get("unit")) in ids:
				events.append(event)
	var battle := _battle(api, before, ids)
	var fx: RecordingFX = battle.gfx
	var ship = fx.ship(tid)
	var rammer = fx.ship(sid)
	var splash_ship = fx.ship(xid)
	if kind == "shield break":
		_check(fx.standalone_hit(tid, {"hull": 0, "shield": 2}, Vector3.INF, false) == null,
			"standalone shield block does not return a hull contact")
		_check(fx.standalone_hit(tid, {"hull": 0, "shield": 0, "armorFraction": 0.6}, Vector3.INF, false) == null,
			"standalone armour glance does not return a hull contact")
	await battle._play_batch({"events": events, "view": api.view()})
	match kind:
		"standalone", "shield break":
			var data := _check_kill(ship, kind, "blast", "", sid)
			_check_point(data, fx.standalone_contacts.get(tid), kind)
			if kind == "shield break":
				_check(fx.breaking_reaction_pending, "shield break: contact is available before the delayed hull reaction")
		"ram":
			_check_point(_check_kill(ship, "ram target", "ram", "", sid), fx.contacts.front() if not fx.contacts.is_empty() else null, "ram target")
			_check_point(_check_kill(rammer, "ram recoil", "ram", "", tid), rammer.hull.bow, "ram recoil")
			_check_point(_check_kill(splash_ship, "quiet hit", "blast", "", sid), fx.standalone_contacts.get(xid), "quiet hit")
		"scuttle":
			_check(_check_kill(ship, kind, "board", "", sid).get("contact") == null, "scuttle: no weapon hit point")
		"tidal":
			_check(_check_kill(ship, kind, "tidal", "", null).get("contact") == null, "tidal: no weapon hit point")
	battle.queue_free()
	await process_frame
