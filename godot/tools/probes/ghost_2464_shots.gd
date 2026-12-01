extends "res://tools/probes/battle_shot_strip.gd"
# GHOST-2464: planned hull, wreck tooltip, close drop-line, and footprints in the battle scene.
# Windowed capture: -- --cam 170 --stage "PC battle capture" --out <folder>. The close panel always uses camera 26.

const CODE := "GHOST-2464"
const CLOSE_CAM := 26.0


func _run() -> void:
	_setup("2464 r1", "ghost_2464")
	var scenario := {"sector": 1, "admiral": "vex", "fleet": ["penitent", "harrow", "warden"],
		"fac": "chorus", "enemies": ["b_razor", "b_spitter", "b_drone", "b_spitter"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle"}
	if await _start_fixture(scenario, 2464):
		await _strip()
	_finish()


func _strip() -> void:
	var frames: Array = []
	var player: Array = b.api.R.alive("player")
	var enemies: Array = b.api.R.alive("enemy")
	var me: Dictionary = player[0]
	var victim: Dictionary = enemies[0]
	var raised: ShipViewS
	for u in enemies:
		var sv: ShipViewS = b.views[u.id]
		if u.tpl != "b_razor" and sv.fac == "chorus" and sv.band_y > ShipViewS.DROP_MIN:
			raised = sv
			break
	if raised == null:
		_fail("no raised Chorus hull in the fixture")
		return

	b.select(str(me.id))
	await _idle()
	b._update_reach()
	var selected: ShipViewS = b.views[me.id]
	var start := selected.global_position
	var from: Vector3 = b._pos(str(me.id))
	var dest := Vector2i(99999, 99999)
	for state in b.reach_map.values():
		if b.api.R.hdist(me, state) == 2 and int(state.f) == int(me.facing):
			dest = Vector2i(int(state.q), int(state.r))
			break
	if dest.x == 99999:
		_fail("no two-hex move with the selected ship's heading")
		return
	b.hover = dest
	b._on_click()
	b._overlay()
	await _idle()
	var to: Vector3 = b.board.hex_world(dest.x, dest.y)
	if b.plan == null or not is_instance_valid(b.ghost_hull) or not b.ghost_hull.is_visible_in_tree() \
			or not b.ghost.position.is_equal_approx(to) or not selected.global_position.is_equal_approx(start):
		_fail("planning did not show a separate hull at the destination")
		return
	_frame(from.lerp(to, 0.5), _camera_radius())
	_tag(CODE, "1 Planned move ghost")
	frames.append(await _grab())

	b.select("")
	await _idle()
	var wreck: Vector3 = b.board.hex_world(int(victim.q), int(victim.r))
	_frame(wreck, _camera_radius())
	if not b._cmd(_kill_wreck.bind(victim)):
		_fail("wreck setup was refused")
		return
	await _idle()
	var wreck_key: String = b.board.key(int(victim.q), int(victim.r))
	if b.board.wrecks.get(victim.id) != wreck_key:
		_fail("the kill did not leave a blocking wreck")
		return
	# The death batch can finish before the fire starts. Wait for its live wreck effects, not a timed guess.
	var until := Time.get_ticks_msec() + 15000
	while not _wreck_has_fire(str(victim.id)) and Time.get_ticks_msec() < until:
		await process_frame
	if not _wreck_has_fire(str(victim.id)):
		_fail("no burning wreck from the death playback")
		return
	_frame(wreck, _camera_radius())
	b._on_hover(b.cam.unproject_position(wreck))
	if not b.hud.tip.visible or not b.hud.tip_text.text.contains("A dead hulk."):
		_fail("the wreck tooltip did not open with the hulk wording")
		return
	_tag(CODE, "2 Burning wreck and tooltip")
	frames.append(await _grab())

	# The oblique camera keeps both the lifted model and its anchor on screen at 26.
	var hull := raised.visual_position()
	_frame(raised.global_position.lerp(hull, 0.5), CLOSE_CAM)
	b._on_hover(b.cam.unproject_position(hull))
	b.hud.show_tip("", Vector2.ZERO)
	await create_timer(0.35).timeout
	if raised.drop == null or not raised.drop.visible or not raised.drop_dot.visible or raised.drop_hot < 0.9:
		_fail("the close Chorus hull did not show a highlighted drop-line and dot")
		return
	_tag(CODE, "3 Chorus drop-line and dot (cam 26)")
	frames.append(await _grab())

	b._on_hover(Vector2(-10000, -10000))
	if not b.board.BL.tactical:
		b.board.toggle_tactical_grid()
	# Board, Dec 1: panel 3 leaves the camera at 26, where board marks fade out, so frame the fleet at the capture
	# radius first, wait for the marks, then pick two ships whose footprint or ring the battle shows (mark
	# arbitration can hide a neighbour's) and frame those. The PC layout failed with player[0] and player[1].
	var radius := _camera_radius()
	_frame(from.lerp(b._pos(str(player[1].id)), 0.5), radius)
	await _idle()
	await create_timer(0.5).timeout
	var pair: Array = []
	for u in player:
		var mv: ShipViewS = b.views[u.id]
		if mv.marker.visible or mv.ring.visible:
			pair.append(u)
		if pair.size() == 2:
			break
	if pair.size() < 2:
		_fail("fewer than two player footprints shown with the tactical grid on (%d)" % pair.size())
		return
	var mid: Vector3 = b._pos(str(pair[0].id)).lerp(b._pos(str(pair[1].id)), 0.5)
	var shown := 0
	for attempt in 3:
		_frame(mid, radius)
		await _idle()
		await create_timer(0.3).timeout
		shown = 0
		for u in pair:
			var sv: ShipViewS = b.views[u.id]
			var mark: Node3D = sv.marker if sv.marker.visible else sv.ring
			if mark.visible and root.get_visible_rect().has_point(b.cam.unproject_position(mark.global_position)):
				shown += 1
		if shown >= 2:
			break
		radius *= 1.25
	if not b.board.BL.tactical or shown < 2:
		_fail("tactical grid or ship footprints not visible (grid %s, on screen %d, radius %.0f)" % [b.board.BL.tactical, shown, radius])
		return
	_tag(CODE, "4 Footprints and tactical grid (radius %.0f)" % radius)
	frames.append(await _grab())
	_save(CODE, frames)


func _kill_wreck(victim: Dictionary) -> bool:
	b.api._enter()
	b.api.R.killUnit(victim, null)
	b.api._leave(true)
	return bool(victim.dead)


func _wreck_has_fire(id: String) -> bool:
	if not is_instance_valid(b.gfx):
		return false
	for w in b.gfx.dstate.get("wrecks", []):
		if w.id == id and not w.fires.is_empty():
			return true
	return false
