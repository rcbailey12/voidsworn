extends SceneTree
# Issue 2198: test the battle's death and rise paths with its real HUD and FX clock.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const SV := preload("res://render/ship_view.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")
const RETIRE := preload("res://render/mesh_retire.gd")
const WING := preload("res://render/squadron_wing.gd")
var failures := 0


class PhaseFixture extends RefCounted:
	var phase := "player"


class BattleFixture extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)
		cine = "off"
		cam = CamRig.new()
		add_child(cam)
		cam.set_process(false)
		cam.position = Vector3(0, 8, 40)
		cam.look_at(Vector3.ZERO)
		board = Board.new()
		add_child(board)
		hud = HUD.new()
		add_child(hud)
		sfx = Sfx.new()
		add_child(sfx)
		death_audio = DeathAudio.new()
		death_audio.sfx = sfx
		add_child(death_audio)
		api = PhaseFixture.new()
		TBL = {"LEGION_HP": 0.35}


func _initialize() -> void:
	GUARD.arm(self, "death_view_retirement_check")
	_run.call_deferred()


func _check(ok: bool, detail: String) -> void:
	if not ok:
		failures += 1
		push_error(detail)


func _ship(battle: BattleFixture, id: String, faction: String, wing := false) -> SV:
	var sv := SV.new()
	battle.add_child(sv)
	sv._ring()
	if wing:
		var craft := WING.new()
		sv.squad_kind = "fighter"
		sv.hull = craft
		sv.add_child(craft)
		craft.setup(faction, sv.squad_kind, 2.0, 2)
	else:
		sv.hull = Node3D.new()
		sv.add_child(sv.hull)
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(8, 2, 3)
		mesh.mesh = box
		mesh.material_override = StandardMaterial3D.new()
		sv.meshes = [mesh]
		sv.hull.add_child(mesh)
		sv._remember_live_hull()
	var unit := {"id": id, "name": id, "fac": faction, "side": "enemy", "cls": "Squadron" if wing else "Frigate",
		"size": 0.1 if wing else 0.55, "squadron": wing, "flagship": false, "active": false,
		"hp": 100.0, "maxHp": 100.0, "sh": [0.0, 0.0, 0.0, 0.0], "shMax": 0.0, "q": 0, "r": 0, "facing": 0, "dead": false}
	battle.views[id] = sv
	battle.VU[id] = unit
	battle._register_fx_ship(unit, sv)
	return sv


func _step_ship(fx: FX, sv: SV, dt: float) -> void:
	fx.step(dt)
	if sv.is_processing(): sv._process(dt)


func _run() -> void:
	var battle := BattleFixture.new()
	root.add_child(battle)
	var fx := FX.new()
	fx.manual = true
	battle.add_child(fx)
	fx.setup({"quality": "low"})
	fx.defer_initial_cuts = true
	battle.gfx = fx
	var wing := _ship(battle, "wing", "hegemony", true)
	var scout := _ship(battle, "scout", "hegemony")
	var anchor := _ship(battle, "anchor", "hegemony")
	var eclipse := _ship(battle, "eclipse", "deathless")
	battle.wrecked["anchor"] = Vector2i.ZERO
	battle.V = {"units": battle.VU.values()}
	battle._index_view()
	for unit in battle.V["units"]:
		battle.disp[unit["id"]] = battle._display_snapshot(unit)
	battle.hud.plates_root.set_ship("never-made", Vector2.ZERO, {}, false, battle.cam.r, battle.hud.k, 0)
	_check(not battle.hud.plates.has("never-made"), "F2: hiding an absent HUD plate does not allocate it")
	battle._process(0.016)
	_check(battle.hud.plates.has_all(["wing", "scout", "anchor", "eclipse"]), "F2: fixture has live nameplates")
	for i in 5: _step_ship(fx, wing, 0.06)
	_check(wing.hull.trails[0].hist.size() >= 2, "F2: detailed wing has a trail to drain")
	await battle._play_death({"unit": "wing"})
	_step_ship(fx, wing, 0.15)
	_check(fx.ship("wing") != null and wing.is_processing(), "F2: keep the wing while its trail is visible")
	await process_frame
	for i in 12: _step_ship(fx, wing, 0.06)
	_check(fx.ship("wing") == null and not wing.is_processing() and not wing.hull.is_processing(),
		"F2: dead detailed wing leaves FX and neither view nor craft steps again")
	var wing_clock: float = wing.hull.clock
	await process_frame
	await process_frame
	_check(wing.hull.clock == wing_clock, "F2: removing the FX clock must not restart the dead wing's clock")

	var prior: Dictionary = battle.VU["eclipse"]
	var falling := prior.duplicate()
	falling.merge({"dead": true, "rising": 2, "hp": 0.0}, true)
	await _board_mark_death(battle, scout, anchor)
	await battle._play_death({"unit": "anchor", "cause": "dark"})
	await battle._play_death({"unit": "eclipse", "cause": "dark"}, {"units": [falling]})
	var eclipse_fx = fx.ship("eclipse")
	for i in 6: battle._process(0.016)
	_check(battle.hud.plates.is_empty() and eclipse.has_meta("plate_off"), "F2: frames after death do not recreate deleted nameplates")
	fx.step(0.08)
	_check(fx.ship("scout") != null and scout.is_processing(), "F2: non-wreck stays registered until death's returned duration passes")
	for i in 20: fx.step(0.08)
	_check(fx.ship("scout") == null and not scout.is_processing(), "F2: non-wreck ship retires from FX and ShipView after its tell")
	_check(fx.ship("anchor") != null and not anchor.is_processing() and fx.ship("eclipse") == eclipse_fx and not eclipse.is_processing(),
		"F2: blocking wreck and Eclipse rise candidate stay registered, with their dead views parked")
	# Refs #2906. The risen hull's FX can see a valid instance with no mesh resource.
	# Put it first so the wear pass must skip it and still paint the real hull below it.
	var empty_mount := MeshInstance3D.new()
	eclipse.hull.add_child(empty_mount)
	eclipse.meshes.push_front(empty_mount)
	var retired_part := MeshInstance3D.new()
	eclipse.meshes.push_front(retired_part)
	retired_part.free()
	var return_cues := []
	battle.sfx.cue_started.connect(func(n, _o): return_cues.append(n))
	battle._reassemble({"unit": "eclipse", "q": 0, "r": 0}, {"units": [prior]})
	await create_timer(0.25).timeout
	_check(return_cues.has("phase") and return_cues.has("arrive_jump"), "Eclipse folds back in with a layered arrival")
	battle._process(0.016)
	var fresh_fx = fx.ship("eclipse")
	_check(eclipse.is_processing() and not eclipse.dead and not eclipse.has_meta("plate_off") and battle.hud.plates.has("eclipse"),
		"F2: Risen Eclipse ship regains its update and nameplate")
	_check(fresh_fx != null and fresh_fx != eclipse_fx and not fresh_fx.dead and is_equal_approx(fresh_fx.section_fraction[1], 0.35),
		"F2: Risen Eclipse ship has fresh live FX at restored health")
	var live_mesh: MeshInstance3D = eclipse.meshes.back()
	_check(empty_mount.mesh == null and live_mesh.get_surface_override_material(0) is ShaderMaterial,
		"2906: a meshless mount does not stop the risen hull from receiving damage materials")
	if fresh_fx != null:
		_check(fresh_fx.meshes == [live_mesh] and fresh_fx.current_arrays(retired_part, 0).is_empty() and fresh_fx.current_arrays(empty_mount, 0).is_empty(),
			"2906: the new FX list and surface reads skip retired and meshless parts")
		live_mesh.set_surface_override_material(0, null)
		BREACH._inside_overlay(fx, fresh_fx, eclipse.meshes, [], Color.WHITE)
		_check(live_mesh.get_surface_override_material(0) is ShaderMaterial,
			"2906: the overlay still paints a live surface after a stale list entry")
		var pos: Vector3 = fresh_fx._last_pos
		eclipse.position.x += 2.0
		fx.step(0.06)
		_check(fresh_fx._last_pos != pos, "F2: the Risen ship runs its live FX update")
	await _retired_mesh_checks(fx)
	battle.queue_free()
	await process_frame
	print("%s F2 retired views, plates and Eclipse rise" % ("PASS" if failures == 0 else "FAIL"))
	quit(1 if failures > 0 else 0)


func _retired_mesh_checks(fx: FX) -> void:
	var holder := Node3D.new()
	fx.add_child(holder)
	var parts: Array[MeshInstance3D] = []
	for i in 2:
		var part := MeshInstance3D.new()
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
		part.mesh = mesh
		part.position.x = 2.0 * i
		holder.add_child(part)
		part.set_surface_override_material(0, StandardMaterial3D.new())
		parts.append(part)
	var prepared: Dictionary = await FX_SHIP.begin_hull_analysis(fx, holder, "prepared", false, parts)
	RETIRE.detach(parts[0])
	fx.add_ship("prepared", holder, {"faction": "deathless", "cls": "Frigate", "hull_analysis": prepared})
	var ship = fx.ship("prepared")
	_check(ship.meshes == [parts[1]] and not ship.hull.bvh_ranges.is_empty()
		and ship.hull.bvh_ranges.all(func(row): return row["mi"] == parts[1]),
		"2906: prepared geometry is rebuilt when a retired part shifts its indices")
	SV.drain_build()
	var old_surfaces := BREACH.gather(ship)
	RETIRE.detach(parts[1])
	var swapped := BREACH.apply(fx, ship, {"surfs": old_surfaces, "ents": [], "out": {"meshes": {}}})
	_check(not old_surfaces.is_empty() and not swapped and parts[1].mesh == null,
		"2906: a late damage result does not rebind a retired hull mesh")


func _board_mark_death(battle: BattleFixture, scout: SV, anchor: SV) -> void:
	scout.set_marker(true)
	anchor.set_marker(false)
	anchor.position.x = 40.0
	scout.set_selected(true)
	battle.cam.r = 170.0
	battle.cam.snap()
	battle._board_marks(true)
	var full := scout.ring_color().a
	_check(scout.ring.visible and anchor.marker.visible and full > 0.0, "the board shows live marks at radius 170")
	battle.cam.r = 65.0
	battle.cam.snap()
	battle._board_marks(true)
	_check(scout.ring.visible and scout.ring_color().a > 0.0 and scout.ring_color().a < full, "rings fade below radius 75")
	battle.cam.r = 52.0
	battle.cam.snap()
	battle._board_marks(true)
	_check(not scout.ring.visible and not anchor.marker.visible, "both rings and footprints are gone at close review radius")
	battle.cam.r = 170.0
	battle._board_marks(true)
	_check(not scout.ring.visible and not anchor.marker.visible, "a zoom out keeps rings faded until the drawn camera moves")
	battle.cam.snap()
	battle._board_marks(true)
	battle._play_death({"unit": "scout", "cause": "dark"})
	anchor.position.x = 9.0
	battle.game_t += 0.2
	battle._board_marks(true)
	_check(scout.ring.visible and scout.ring_color().a > 0.0 and scout.ring_color().a < full, "a dying ship fades its own ring")
	battle.game_t += 0.25
	battle._board_marks(true)
	_check(not scout.ring.visible and not anchor.marker.visible, "a neighbour cannot cross a dying hull even after its ring is gone")
	anchor.position.x = 40.0
	battle._board_marks(true)
	_check(anchor.marker.visible, "the neighbour's mark comes back outside the dying hull")
	var dying = battle.gfx.ship("scout")
	var hidden_at: float = float(dying.get_meta("death_split"))
	while not dying.has_meta("death_hidden") and battle.gfx.now < hidden_at + 0.5:
		battle.gfx.step(0.02)
	_check(dying.has_meta("death_hidden"), "the fixture has reached its hidden death frame")
	anchor.position.x = 9.0
	# Let each completion signal finish in turn so the draw path cannot rely on either signal alone.
	var drained: bool = dying.death_fx_done
	var pending: bool = dying.death_core_pending
	dying.death_fx_done = false
	battle._board_marks(true)
	_check(not anchor.marker.visible, "neighbour stays clear after the live hull is hidden")
	dying.death_fx_done = true
	dying.death_core_pending = true
	battle._board_marks(true)
	_check(not anchor.marker.visible, "neighbour stays clear while the core is pending")
	dying.death_core_pending = false
	battle._board_marks(true)
	_check(anchor.marker.visible, "neighbour returns once the death tail and core are done")
	dying.death_fx_done = drained
	dying.death_core_pending = pending
	anchor.position.x = 40.0
	await create_timer(0.4).timeout
