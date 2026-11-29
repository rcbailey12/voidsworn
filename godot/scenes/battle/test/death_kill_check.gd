extends SceneTree
## Issue 2345: rules death through live battle playback to the FX ship.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const SV := preload("res://render/ship_view.gd")

var failures := 0


class RecordingFX extends "res://fx/fx.gd":
	var contacts: Array[Vector3] = []

	func volley(attacker_id: String, kind: String, target_id: String, opts := {}) -> Dictionary:
		var inverse: Transform3D = ship(target_id).xf().affine_inverse()
		var result := super.volley(attacker_id, kind, target_id, opts)
		for i in opts["shots"].size():
			if opts["shots"][i]:
				contacts.append(inverse * result["points"][i])
		return result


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


func _case(api: API, weapon: String) -> void:
	api.new_battle_scenario("s1")
	var r = api.R
	var burn_out := weapon.is_empty()
	var shooter: Dictionary = r.alive("player")[1]
	var victim: Dictionary = r.alive("enemy")[0]
	shooter.merge({"q": 2, "r": 6, "facing": 0, "crit": -100}, true)
	victim.merge({"q": 5, "r": 6, "facing": 3, "hp": 100 if burn_out else 1, "size": 0.55, "ev": 0, "armor": 0,
		"shMax": 0, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	r.B["terrain"].clear()
	var label := "burn-out" if burn_out else weapon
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
	var battle := BattleFixture.new()
	root.add_child(battle)
	battle.PACE = r.TB.PACE
	battle.V = before
	battle._index_view()
	var fx := RecordingFX.new()
	fx.manual = true
	battle.add_child(fx)
	fx.setup({"quality": "low"})
	fx.defer_initial_cuts = true
	battle.gfx = fx
	_ship(battle, battle.VU[sid], Vector3(-25, 0, 0))
	_ship(battle, battle.VU[tid], Vector3(12, 0, 6))
	var ship = fx.ship(tid)
	await battle._play_batch({"events": events, "view": api.view()})
	var data: Dictionary = ship.get_meta("death_kill", {})
	_check(data.has_all(["weapon", "by", "contact"]) and data.get("weapon") == weapon, label + ": FX gets the rules weapon id")
	_check(data.get("by") == (null if burn_out else sid), label + ": FX gets the killer unit id")
	var cause: String = {"autocannon": "blast", "lance": "cut", "torp": "big", "": "dark"}[weapon]
	_check(ship.get_meta("death_cause", "") == cause, label + ": keeps the old death cause")
	if burn_out:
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
