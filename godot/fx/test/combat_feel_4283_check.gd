extends SceneTree
# godot --headless --path godot --script res://fx/test/combat_feel_4283_check.gd
# Issue 4283 (Refs 4255, audit PR 3A): eight combat feel fixes, each on the path the game plays.
# 1. A held beam's shield rings carry the hit's own shield level, never a spent shield's.
# 2. Rockets, Chorus wounds and crits share one hit-stop every 0.3 s; shake and punch stay with each hit. A crit's later
#    beat never holds the gate against a hit that lands before it, also when one long frame covers both.
# 3. A launched wing hides until its first craft arrives, also when its carrier moves first. Its hex cannot be clicked and
#    draws no red ring before that, the bay sends the wing's real craft count, and the launch cue plays at the bay as the
#    first craft leaves.
# 4. A ram throws the rammer back off its own bow, and the target's shield soak reaches the hit.
# 5. The strained shield pulse stays under WCAG 2.3.1's three a second in both shield shaders.
# 6. A near miss draws no shield glint on a shield that broke in the same volley.
# 7. The kill cut-in stays sharp (R601), and the zoom's own blur eases back after it; every other release stays instant.
# 8. Lost focus, a pause, a modal or motion without the held button ends a camera drag and any half-finished board click,
#    so a late release never clicks a hex or cancels an order.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const SH := preload("res://fx/fx_shaders.gd")
const Rig := preload("res://render/camera_rig.gd")
const SV := preload("res://render/ship_view.gd")
const DT := 1.0 / 60.0
var failures := 0


class BattleFixture extends "res://scenes/battle/battle.gd":
	var mute := false      # the batch loop runs, its events draw nothing
	var my_turn := false   # the player may act, and one gun bears on every enemy
	var refreshes := 0
	func _ready() -> void:
		set_process(false)
	func _play_event(e: Dictionary, batch_view := {}, breaking_hit := false) -> void:
		if not mute:
			await super._play_event(e, batch_view, breaking_hit)
	func _can_act() -> bool:
		return my_turn
	func _usable(_u: Dictionary) -> bool:
		return my_turn
	func _firing_set(_id: String, _free_only := true, _pick = null) -> Array:
		return [0]
	func _refresh_ui() -> void:
		refreshes += 1
	var clicks := 0
	var cancels := 0
	func _on_hover(_p: Vector2) -> void:
		pass
	func _on_click() -> void:
		clicks += 1
	func _can_rmb_cancel() -> bool:
		return true
	func _cancel_step(_why: String) -> void:
		cancels += 1


class TestBoard extends Node3D:
	func hex_world(q: int, r: int, y := 0.0) -> Vector3:
		return Vector3(17.3 * (q + r * 0.5), y, 15.0 * r)


class TestHud extends CanvasLayer:
	var menu: Control = null
	var ask_panel: Control = null
	var endcard: Control = null
	func over_ui(_p: Vector2) -> bool:
		return false
	func letterbox(_on: bool) -> void:
		pass
	func add_log(_m: String, _c: String) -> void:
		pass


class TestSfx extends Node:
	var plays: Array = []
	func play(cue: String, opts := {}) -> void:
		plays.append([cue, opts.get("pos", Vector3.INF)])
	func boom(_k: float, _p: Vector3) -> void:
		pass
	func ram(_pos, _band := "small", _share := 0.0) -> void:
		pass
	func move_engine(_tag: String, _anchor: Callable, _fac: String, _size: float, _jets: bool, _wing := false) -> void:
		pass
	func stop_tag(_tag: String, _now := true) -> void:
		pass
	func of(cue: String) -> Array:
		return plays.filter(func(p): return p[0] == cue)


# The real fx layer, with every stop, punch, shake and volley order written down.
class RecFX extends "res://fx/fx.gd":
	var stops: Array = []
	var punches: Array = []
	var shakes: Array = []
	var orders: Array = []
	func hit_pause(t: float, frames: int) -> void:
		stops.append([t, frames])
		super.hit_pause(t, frames)
	func punch(t: float, amount: float, pos := Vector3.INF) -> void:
		punches.append([t, amount])
		super.punch(t, amount, pos)
	func shake(t: float, amount: float, pos: Vector3) -> void:
		shakes.append([t, amount])
		super.shake(t, amount, pos)
	func volley(a: String, kind: String, t: String, opts := {}) -> Dictionary:
		orders.append(opts)
		return super.volley(a, kind, t, opts)


func _init() -> void:
	GUARD.arm(self, "combat_feel_4283_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _fx(parent: Node) -> RecFX:
	var fx := RecFX.new()
	parent.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	return fx


func _box(size: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.subdivide_width = 11
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	return mi


func _hull(fx: RecFX, id: String, at: Vector3, faction: String, shielded: bool):
	var body := Node3D.new()
	fx.get_parent().add_child(body)
	body.position = at
	var mi := _box(Vector3(24, 4, 6))
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 0.8, "meshes": [mi], "shielded": shielded})
	return fx.ship(id)


func _step_to(fx: RecFX, until: float) -> void:
	while fx.now < until:
		fx.step(DT)


func _run() -> void:
	_beam_rings()
	_hit_stops()
	_pulse()
	_graze()
	_camera()
	await _battle()
	print("COMBAT_FEEL_4283 %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


# ---------------------------------------------------------------- 1

# [the hit's level, each repeat ring's level, whether any ring was marked strained]
func _rings(fraction: float, remaining: float) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx := _fx(world)
	_hull(fx, "a", Vector3.ZERO, "meridian", false)
	var ship = _hull(fx, "b", Vector3(0, 0, 60), "meridian", true)
	ship._shield_fraction = remaining
	var point: Dictionary = ship.shield_point(Vector3(0, 0, -100))
	WEAP._refresh_surface_contact(ship, point)
	var at: float = fx.now + 0.1
	WEAP._shield_impact(fx, "lance", 3, ship, point, at, Vector3(0, 0, 1), 1.0, 1.2, false, true, false, false, Color.WHITE, fraction)
	var levels := []
	var strained := false
	for i in 6:
		if ship._hitw[i].y > 0.0 and ship._hits[i].w > at + 0.1:
			levels.append(ship._hitk[i])
			strained = strained or ship._hitw[i].w > 0.5
	var out := [ship._cage, levels, strained]
	fx.release()
	world.free()
	return out


func _beam_rings() -> void:
	print("-- 1 beam rings")
	var strong := _rings(0.8, 0.8)
	_check(bool(strong[0]) and strong[1].size() == 3, "a 1.2 s beam draws three repeat rings on the caged shield (%s)" % str(strong[1]))
	_check(strong[1].all(func(l): return is_equal_approx(l, 0.8)), "every ring carries the hit's own 80 percent")
	var weak := _rings(0.1, 0.1)
	_check(weak[1].all(func(l): return is_equal_approx(l, 0.25)) and not weak[2], "at 10 percent the rings hold at a quarter, so only the hit itself strains (%s)" % str(weak[1]))
	var unknown := _rings(-1.0, 0.6)
	_check(unknown[1].all(func(l): return is_equal_approx(l, 0.6)), "with no level in the hit, the rings read the ship's own shield (%s)" % str(unknown[1]))


# ---------------------------------------------------------------- 2

func _volley(faction: String, weapon: String, shots: int, crit: bool) -> RecFX:
	var world := Node3D.new()
	root.add_child(world)
	var fx := _fx(world)
	fx.rng.seed = 4283
	_hull(fx, "a", Vector3.ZERO, "meridian", false)
	_hull(fx, "b", Vector3(0, 0, 60), faction, false)
	var landed := []
	var hits := []
	for i in shots:
		landed.append(true)
		hits.append({"shield": 0, "hull": 4, "section": "mid", "crit": crit})
	fx.volley("a", "torp", "b", {"weapon_id": weapon, "shots": landed, "hits": hits})
	_step_to(fx, 6.0)
	return fx


func _gap(stops: Array) -> float:
	var least := INF
	for i in range(1, stops.size()):
		least = minf(least, float(stops[i][0]) - float(stops[i - 1][0]))
	return least


# A bioplasma crit lands at 0, its crit beat is due at 0.12, and a torpedo lands between the two. `hitch` steps the clock
# by these first: 0.099 stops just short of the crit, then 0.130 covers all three at once. [[seconds in, frames]]
func _crit_then_torpedo(faction: String, hitch: Array) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx := _fx(world)
	fx.rng.seed = 4283
	var ship = _hull(fx, "b", Vector3(0, 0, 60), faction, false)
	var at: float = fx.now + 0.1
	# The crit is a medium gun's: a heavy one stops the clock on its own landing, before either beat.
	for row in [["spine", at, true, 2], ["torp", at + 0.05, false, 3]]:
		var hd := {"shield": 0, "hull": 6, "section": "mid", "crit": row[2]}
		var contact: Dictionary = WEAP._target(fx, ship, ship.to_world(ship.hull.core), Vector3.ZERO, true, hd, 0, 1.0)
		WEAP._impact(fx, row[0], row[3], ship, contact, row[1], Color.WHITE, Vector3(0, 0, 1), hd, 1.0, 0.0)
	for dt in hitch:
		fx.step(dt)
	_step_to(fx, at + 0.6)
	var out := fx.stops.map(func(s): return [s[0] - at, s[1]])
	fx.release()
	world.free()
	return out


func _hit_stops() -> void:
	print("-- 2 hit-stops")
	for faction in ["sunward", "chorus"]:
		for crit in [false, true]:
			var fx := _volley(faction, "htorp", 8, crit)
			var name := "%s target, %s" % [faction, "crits" if crit else "plain hits"]
			_check(fx.stops.size() >= 1 and fx.stops.size() <= 5 and _gap(fx.stops) >= WEAP.PEN_STOP_GAP - 0.001,
				"eight rockets share their stops, 0.3 s apart or more (%s: %d stops, least gap %.2f)" % [name, fx.stops.size(), _gap(fx.stops)])
			var beats := fx.punches.filter(func(p): return is_equal_approx(p[1], 0.012)).size()
			var jolts := fx.shakes.filter(func(s): return is_equal_approx(s[1], 0.4)).size()
			_check(beats == 8 and jolts == 8, "each rocket keeps its own punch and shake (%s: %d and %d)" % [name, beats, jolts])
			if crit:
				var crits := fx.punches.filter(func(p): return is_equal_approx(p[1], 0.006)).size()
				_check(crits == 8, "each crit keeps its own punch (%s: %d)" % [name, crits])
			var world := fx.get_parent()
			fx.release()
			world.free()
	for faction in ["sunward", "chorus"]:
		for hitch in [[], [0.099, 0.130]]:
			var stops := _crit_then_torpedo(faction, hitch)
			_check(stops.size() == 1 and stops[0][1] == 4 and absf(stops[0][0] - 0.05) < 0.001,
				"a bioplasma crit's later beat leaves the stop to the torpedo that lands first (%s target, %s: %s)"
				% [faction, "a 130 ms frame over both" if hitch else "steady frames", str(stops)])
	var pair := _volley("sunward", "torp", 2, false)
	_check(pair.stops.size() == 2 and pair.stops.all(func(s): return s[1] == 4),
		"a torpedo pair still stops the clock twice, four frames each (%s)" % str(pair.stops))
	var pair_world := pair.get_parent()
	pair.release()
	pair_world.free()


# ---------------------------------------------------------------- 5 and 6

func _pulse() -> void:
	print("-- 5 strained shield pulse")
	var rate := RegEx.create_from_string("float beat = [^;]*cos\\(age \\* ([0-9.]+)\\)")
	for row in [["the cage", CAGE.SHADER], ["the shield shell", SH.SHIELD]]:
		var found := rate.search_all(row[1])
		var hz := float(found[0].get_string(1)) / TAU if found.size() == 1 else INF
		_check(hz > 0.5 and hz < 3.0, "%s pulses under three times a second (%.2f)" % [row[0], hz])


func _graze() -> void:
	print("-- 6 near miss on a broken shield")
	var world := Node3D.new()
	root.add_child(world)
	var fx := _fx(world)
	var ship = _hull(fx, "b", Vector3.ZERO, "meridian", true)
	ship._last_sh = 1.0
	ship._shield_fraction = 0.5
	var rim: Dictionary = ship.shield_point(Vector3(0, 100, 0))
	WEAP._refresh_surface_contact(ship, rim)
	var from: Vector3 = rim["p"] + Vector3(-40, 0.05, 0)
	var before: int = fx._later.size()
	WEAP._shield_graze(fx, ship, from, Vector3.RIGHT, fx.now + 0.05, 1.0)
	_check(fx._later.size() > before, "a near miss glints on a live shield")
	ship.shield_break(fx, 0)
	_check(ship._last_sh != 0.0, "the rules view has not caught up with the break yet")
	before = fx._later.size()
	WEAP._shield_graze(fx, ship, from, Vector3.RIGHT, fx.now + 0.05, 1.0)
	_check(fx._later.size() == before, "a near miss draws nothing on a shield that just broke")
	fx.release()
	world.free()


# ---------------------------------------------------------------- 7 and 8

func _motion(rig, relative: Vector2, mask: int) -> void:
	var move := InputEventMouseMotion.new()
	move.position = Vector2(300, 300)
	move.relative = relative
	move.button_mask = mask
	rig.handle_input(move)


func _press(rig, button: MouseButton) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = button
	press.pressed = true
	press.position = Vector2(300, 300)
	rig.handle_input(press)


func _camera() -> void:
	print("-- 7 close-up blur")
	var rig = Rig.new()
	root.add_child(rig)
	rig.set_process(false)
	rig.r = 30.0   # close enough for the zoom's own blur in full
	rig.snap()
	rig.set_close_dof(true, 60.0)
	for i in 60:
		rig._step_close_dof(DT)
	_check(rig.attributes == null, "a close-up makes no blur of its own")
	rig.set_close_dof(false)
	rig.cinema_zoom_dof = true
	rig._step_close_dof(DT)
	var lens := rig.attributes as CameraAttributesPractical
	var full := lens.dof_blur_amount
	_check(lens.dof_blur_far_enabled and is_equal_approx(full, 0.045), "the zoom's own blur is up (%.4f)" % full)
	for zoom_blur in [false, true]:
		rig.cinema_zoom_dof = zoom_blur
		rig.set_close_dof(true, 60.0)
		var sharp := true
		for i in 60:
			sharp = sharp and not lens.dof_blur_far_enabled and lens.dof_blur_amount == 0.0
			rig._step_close_dof(DT)
		rig.set_close_dof(false, 0.0, true)
		var last := lens.dof_blur_amount
		var least := INF
		var most := 0.0
		for i in 12:
			rig._step_close_dof(DT)
			most = maxf(most, lens.dof_blur_amount - last)
			least = minf(least, lens.dof_blur_amount - last)
			last = lens.dof_blur_amount
		var target: float = full if zoom_blur else 0.0
		var label := "with the zoom blur" if zoom_blur else "without the zoom blur"
		_check(sharp, "the close-up is sharp from its first frame to its last (%s)" % label)
		_check((least > 0.0 and most < full * 0.12 and last > 0.0 and last < full) if zoom_blur else (least == 0.0 and most == 0.0),
			"an eased release brings back only the zoom's blur, a little each frame (%s: %.4f at 0.2 s)" % [label, last])
		rig.set_close_dof(false, 0.0, true)
		_check(lens.dof_blur_amount == last, "a second release leaves the fade running (%s)" % label)
		for i in 13:
			rig._step_close_dof(DT)
		var landed := lens.dof_blur_amount
		rig._step_close_dof(DT)
		_check(is_equal_approx(landed, target) and is_equal_approx(lens.dof_blur_amount, target) and lens.dof_blur_far_enabled == (target > 0.0001),
			"after 0.4 s only the zoom's own blur is left (%s: %.4f)" % [label, landed])
	rig.set_close_dof(true, 60.0)
	rig.set_close_dof(false, 0.0, true)
	for i in 12:
		rig._step_close_dof(DT)
	var fading := lens.dof_blur_amount
	rig.set_close_dof(false)
	_check(fading > 0.0 and not lens.dof_blur_far_enabled and lens.dof_blur_amount == 0.0, "leaving the battle mid-fade clears the blur at once")
	rig.cinema_zoom_dof = false

	print("-- 8 camera drag")
	for drag in [[MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MASK_RIGHT, "right"], [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MASK_LEFT, "left"]]:
		_press(rig, drag[0])
		var held := [rig.a, rig.b, rig.t]
		_motion(rig, Vector2(40, 12), drag[1])
		_check([rig.a, rig.b, rig.t] != held, "a held %s drag moves the camera" % drag[2])
		held = [rig.a, rig.b, rig.t]
		_motion(rig, Vector2(40, 12), 0)
		_check([rig.a, rig.b, rig.t] == held and rig._drag == 0, "motion without the %s button ends the drag" % drag[2])
		_motion(rig, Vector2(40, 12), drag[1])
		_check([rig.a, rig.b, rig.t] == held, "the ended %s drag stays ended until the next press" % drag[2])
		for lost in [0, Node.NOTIFICATION_APPLICATION_FOCUS_OUT, Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
			_press(rig, drag[0])
			_motion(rig, Vector2(40, 12), drag[1])
			if lost != 0:
				rig.notification(lost)
			for i in 40:
				rig._process(0.1)
			_check(rig.manual_camera_active() == (lost == 0), ("a still, held %s drag keeps the camera after four idle seconds" if lost == 0
				else "losing focus gives the camera back without any motion (%s drag)") % drag[2])
			rig.cancel_drag()
	rig.free()


# ---------------------------------------------------------------- 3, 4 and the battle's side of 7

func _battle() -> void:
	var battle := BattleFixture.new()
	root.add_child(battle)
	battle.cam = battle.CamRig.new()
	battle.add_child(battle.cam)
	battle.hud = TestHud.new()
	battle.add_child(battle.hud)
	battle.board = TestBoard.new()
	battle.add_child(battle.board)
	var sfx := TestSfx.new()
	battle.sfx = sfx
	battle.add_child(sfx)
	battle.speed = 0.05
	var fx := _fx(battle)
	battle.gfx = fx
	for i in 2:
		var id: String = ["a", "b"][i]
		var sv := SV.new()
		battle.add_child(sv)
		sv.set_process(false)
		sv.ring = MeshInstance3D.new()
		sv.add_child(sv.ring)
		sv.L = 24.0
		var mi := _box(Vector3(24, 4, 6))
		sv.add_child(mi)
		sv.position = Vector3(0, 0, i * 14.0)
		var faction: String = ["sunward", "meridian"][i]
		fx.add_ship(id, sv, {"faction": faction, "cls": "Carrier", "size": 0.8, "meshes": [mi], "shielded": true})
		battle.views[id] = sv
		battle.VU[id] = {"id": id, "name": "Ship " + id, "side": ["player", "enemy"][i], "size": 0.8, "flagship": i == 0, "fac": faction, "facing": 0}
		battle.disp[id] = {"hp": 40.0, "shp": 9.0}

	print("-- 3 wing launch")
	await battle._play_event({"t": "wing", "unit": "w1", "parent": "a", "kind": "fighter", "q": 3, "r": 0})
	var wing: Node3D = battle.views["w1"]
	var hex: Vector3 = battle.board.hex_world(3, 0)
	var unit := {"id": "w1", "side": "player", "q": 3, "r": 0, "dead": false, "squadron": true, "wing_parent": "a"}
	battle.VU["w1"] = unit
	battle.V = {"units": [unit]}
	var run: Dictionary = fx.ship("a").get_meta("launch_run", {})
	var craft: Array = wing.get("hull").craft
	_check(craft.size() == 3 and fx.dstate.craft_runs.size() == 3, "the bay sends the three craft the wing flies (%d)" % fx.dstate.craft_runs.size())
	_check(not run.is_empty() and not wing.visible, "the wing hides while its craft fly to it")
	_check(battle._unit_at(3, 0).is_empty(), "nothing to click or shoot on its hex yet")
	battle._link_guard(wing, unit)
	_check(wing.get("guard_carrier") == null, "it does not circle its carrier yet")
	_check(sfx.of("launch").is_empty(), "no launch cue before the first craft leaves")
	_step_to(fx, float(run["leave"]) + 0.02)
	var cue := sfx.of("launch")
	_check(cue.size() == 1 and cue[0][1] == run["p"] and (cue[0][1] as Vector3).distance_to(hex) > 20.0, "the launch cue plays at the bay as the first craft leaves (%s)" % str(cue))
	_step_to(fx, float(run["arrive"]) - 0.05)
	battle._step_wing_arrivals()
	_check(not wing.visible, "still hidden just before the first craft arrives")
	_step_to(fx, float(run["arrive"]))
	battle._step_wing_arrivals()
	_check(wing.visible and battle._unit_at(3, 0).get("id") == "w1", "the wing shows and takes clicks as its first craft arrives")
	_check(wing.get("guard_carrier") == battle.views["a"], "and may circle its carrier from there")
	await battle._play_event({"t": "wing", "unit": "w2", "parent": "a", "kind": "fighter", "q": 0, "r": 3})
	battle.VU["w2"] = {"id": "w2", "side": "player", "q": 0, "r": 3, "dead": false, "squadron": true, "size": 0.2, "wing_parent": "a", "facing": 0, "fac": "sunward"}
	_check(not battle.views["w2"].visible, "a second wing hides too")
	battle._play_move("w2", [{"q": 0, "r": 4, "f": 0}], false)
	_check(battle.views["w2"].visible, "a wing ordered away before its craft land shows at once")
	await battle._play_event({"t": "wing", "unit": "w3", "parent": "a", "kind": "fighter", "q": 0, "r": -3})
	var hidden: bool = not battle.views["w3"].visible
	battle.mute = true
	await battle._play_batch({"events": [{"t": "hit", "unit": "b", "target": "w3"}], "view": {"units": []}})
	battle.mute = false
	_check(hidden and battle.views["w3"].visible, "a wing shot at before its craft land shows before the hit plays")

	await _moving_carrier(battle, fx, sfx)
	_enemy_wing(battle)
	_gestures(battle)

	print("-- 4 ram")
	fx.orders.clear()
	await battle._play_event({"t": "ram", "unit": "a", "target": "b", "path": [], "dmg": 9, "recoil": 3, "soak": 5, "section": "mid"})
	var hit: Dictionary = fx.orders[0]["hits"][0] if fx.orders.size() == 1 else {}
	_check(float(hit.get("shield", -1.0)) == 5.0 and int(hit.get("hull", 0)) == 9, "the ram's hit carries the shield it soaked (%s)" % str(hit))
	var rammer = fx.ship("a")
	fx.step(DT)
	var thrown: Array = rammer.get_meta("last_hit", [])
	_check(thrown.size() == 3 and thrown[0] == rammer.hull.bow and thrown[1] == Vector3(-1, 0, 0), "the rammer is struck on its own bow, stern-ward (%s)" % str(thrown))
	var back := 0.0
	for i in 20:
		fx.step(DT)
		back = minf(back, rammer._pd.x)
	_check(back < 0.0, "and is thrown back (%.3f)" % back)
	fx.orders.clear()
	await battle._play_event({"t": "ram", "unit": "a", "target": "b", "path": [], "dmg": 2, "recoil": 1, "soak": null, "section": "mid"})
	_check(fx.orders.size() == 1 and float(fx.orders[0]["hits"][0]["shield"]) == 0.0, "a ram with no soak reports none")

	print("-- 7 kill cut-in release")
	battle._death_dof = true
	battle.cam.cinema_zoom_dof = true
	battle.cam.r = 40.0
	battle.cam.snap()
	battle.cam._step_close_dof(DT)
	var lens := battle.cam.attributes as CameraAttributesPractical
	var full := lens.dof_blur_amount
	battle.cam.set_close_dof(true, 24.0)
	for i in 60:
		battle.cam._step_close_dof(DT)
	battle._cine_release()
	_check(full > 0.0 and not lens.dof_blur_far_enabled and lens.dof_blur_amount == 0.0, "the cut-in's release starts sharp")
	for i in 25:
		battle.cam._step_close_dof(DT)
	_check(lens.dof_blur_far_enabled and is_equal_approx(lens.dof_blur_amount, full), "and the zoom's blur is back within 0.42 s")

	fx.release()
	battle.queue_free()
	await process_frame


# The carrier drifts between the order and the first craft leaving: the reveal and the cue follow the real departure.
func _moving_carrier(battle: BattleFixture, fx: RecFX, sfx: TestSfx) -> void:
	_step_to(fx, fx.now + 3.0)   # the earlier launches have flown out
	sfx.plays.clear()
	await battle._play_event({"t": "wing", "unit": "w4", "parent": "a", "kind": "fighter", "q": 3, "r": 0})
	battle.V = {"units": [{"id": "w4", "side": "player", "q": 3, "r": 0, "dead": false}]}
	var run: Dictionary = fx.ship("a").get_meta("launch_run", {})
	var planned: float = run["arrive"]
	var bay: Vector3 = run["p"]
	battle.views["a"].position += Vector3(-9, 0, 0)
	_step_to(fx, float(run["leave"]) + 0.02)
	var lead: Dictionary = fx.dstate.craft_runs[0]
	var lands: float = lead.t0 + lead.life
	_check(is_equal_approx(run["arrive"], lands) and lands > planned + 0.1, "a carrier that moved 9 units off lands its first craft later (%.3f, planned %.3f)" % [lands, planned])
	var cue := sfx.of("launch")
	_check(cue.size() == 1 and cue[0][1] == lead.a and (cue[0][1] as Vector3).distance_to(bay) > 5.0, "the launch cue plays where the bay is now (%s, was %s)" % [str(cue), str(bay)])
	_step_to(fx, lands - 0.03)
	battle._step_wing_arrivals()
	_check(not battle.views["w4"].visible and battle._unit_at(3, 0).is_empty(), "the wing stays hidden and unclickable past the planned time")
	_step_to(fx, lands)
	battle._step_wing_arrivals()
	_check(battle.views["w4"].visible and battle._unit_at(3, 0).get("id") == "w4", "and shows as the craft really lands")
	battle.views["a"].position += Vector3(9, 0, 0)
	await battle._play_event({"t": "wing", "unit": "w5", "parent": "a", "kind": "fighter", "q": 3, "r": 1})
	fx.remove_ship("a")
	_step_to(fx, fx.now + 3.0)
	battle._step_wing_arrivals()
	_check(battle.views["w5"].visible, "a wing still shows when its carrier is gone before the craft leave")
	var body: Node3D = battle.views["a"]
	fx.add_ship("a", body, {"faction": "sunward", "cls": "Carrier", "size": 0.8, "meshes": body.find_children("*", "MeshInstance3D", false, false).slice(1), "shielded": true})


func _enemy_wing(battle: BattleFixture) -> void:
	var foe := {"id": "w4", "side": "enemy", "q": 3, "r": 0, "dead": false, "squadron": true, "wing_parent": "b"}
	battle.VU["w4"] = foe
	battle.V = {"units": [foe]}
	battle.my_turn = true
	battle._wing_due["w4"] = {"arrive": INF}
	battle.views["w4"].visible = false
	battle.refreshes = 0
	_check(battle._red_ring_targets().is_empty() and battle._red_ring_guns() == 0, "no red ring or gun count on a hidden enemy wing's empty hex")
	battle._wing_due["w4"]["arrive"] = -INF
	battle._step_wing_arrivals()
	_check(battle._red_ring_targets().has("w4") and battle.refreshes == 1, "its red ring is drawn as it arrives")
	battle.my_turn = false


func _gestures(battle: BattleFixture) -> void:
	print("-- 8 battle gestures")
	var cam = battle.cam
	var menu := Control.new()
	battle.add_child(menu)
	battle._watch_modals()
	for row in [
		["losing focus", func() -> void: battle.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)],
		["a pause (F9)", func() -> void: battle.notification(Node.NOTIFICATION_PAUSED)],
		["opening a modal", func() -> void:
			battle.hud.menu = menu
			battle._watch_modals()],
		["closing a modal", func() -> void:
			battle.hud.menu = null
			battle._watch_modals()],
	]:
		_press(cam, MOUSE_BUTTON_LEFT)
		battle._board_press = true
		battle._rmb_press = true
		battle._watch_modals()
		var held: bool = cam.manual_camera_active() and battle._board_press
		row[1].call()
		_check(held and not cam.manual_camera_active() and not battle._board_press and not battle._rmb_press,
			"%s ends the camera drag and the half-finished clicks at once" % row[0])
	menu.free()
	# Through the viewport, as the player's mouse arrives: [button, its mask, pan in px, whether the release goes missing,
	# clicks or cancels to expect]
	battle.api = RefCounted.new()
	for row in [
		[MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MASK_LEFT, 0, false, 1],
		[MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MASK_LEFT, 20, false, 0],
		[MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MASK_LEFT, 20, true, 0],
		[MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MASK_LEFT, 2, true, 0],
		[MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MASK_RIGHT, 0, false, 1],
		[MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MASK_RIGHT, 20, false, 0],
		[MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MASK_RIGHT, 20, true, 0],
		[MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MASK_RIGHT, 2, true, 0],
	]:
		battle.clicks = 0
		battle.cancels = 0
		var at := Vector2(300, 300)
		_mouse(row[0], true, at)
		if row[2] > 0:
			_glide(at + Vector2(row[2], 0), Vector2(row[2], 0), row[1])
			at.x += row[2]
		var dragging: bool = cam.manual_camera_active()
		if row[3]:
			_glide(at, Vector2.ZERO, 0)
			dragging = dragging and cam._drag == 0
		_mouse(row[0], false, at)
		var left: bool = row[0] == MOUSE_BUTTON_LEFT
		var fired: int = battle.clicks if left else battle.cancels
		_check(dragging and cam._drag == 0 and fired == row[4] and battle.clicks + battle.cancels == fired,
			"%s press, %d px pan, %s release: %d %s" % ["left" if left else "right", row[2], "lost then late" if row[3] else "normal",
			fired, "board clicks" if left else "cancels"])
	battle.api = null


func _mouse(button: MouseButton, pressed: bool, at: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	root.push_input(e, true)


func _glide(at: Vector2, relative: Vector2, mask: int) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.relative = relative
	e.button_mask = mask
	root.push_input(e, true)
