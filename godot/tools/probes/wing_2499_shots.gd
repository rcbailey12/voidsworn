extends "res://tools/probes/battle_shot_strip.gd"
# WING-2499: real carrier wings at rest, in transit, settled on the new hex, and beside a frigate.
# Windowed capture: -- --cam 170 --stage "PC battle capture" --out <folder>.

const CODE := "WING-2499"


func _run() -> void:
	_setup("2499 r1", "wing_2499")
	# The opposing carrier makes the Hearth launch a fighter as well as a bomber in the opening deployment.
	var scenario := {"sector": 1, "admiral": "vex", "fleet": ["reliquary", "warden"],
		"fac": "hegemony", "enemies": ["h_vanguard", "h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle"}
	if await _start_fixture(scenario, 2499):
		await _strip()
	_finish()


func _strip() -> void:
	var frames: Array = []
	var r = b.api.R
	var player: Array = r.alive("player")
	var carrier: Dictionary = player[0]
	var frigate: Dictionary = player[1]
	var fighter := {}
	var bomber := {}
	for wing in r.squadronsOf(carrier):
		if r.sqRole(wing) == "fighter":
			fighter = wing
		else:
			bomber = wing
	if fighter.is_empty() or bomber.is_empty():
		_fail("the Hearth did not launch both kinds of wing")
		return
	var fv: ShipViewS = b.views[fighter.id]
	var bv: ShipViewS = b.views[bomber.id]
	if fv.squad_kind != "fighter" or bv.squad_kind != "bomber" \
			or fv.guard_carrier != b.views[carrier.id] or bv.guard_carrier != b.views[carrier.id]:
		_fail("the launched wings were not drawn and linked to their carrier")
		return
	# The opening activation flew both wings away from the Hearth. Give the fighter one more movement point
	# for the staged beat, then use the normal reach, move command and playback.
	fighter["mp"] = maxi(1, int(fighter.mp))
	if bool(fighter.get("postFire", false)):
		fighter["postMp"] = maxi(1, int(fighter.get("postMp", 0)))
	var state := _one_hex_step(fighter, carrier, bomber)
	if state.is_empty() or not _over_hex(fv, fighter) or not _over_hex(bv, bomber):
		_fail("could not stage settled wings and a one-hex outward move")
		return
	var from := fv.global_position
	var to: Vector3 = b.board.hex_world(int(state.q), int(state.r))
	var travel_center := from.lerp(to, 0.5).lerp(bv.global_position, 0.25) + Vector3.UP * (fv.band_y * 0.5)
	b.select("")
	_frame(travel_center, _camera_radius())
	_tag(CODE, "1 Fighter and bomber at rest")
	frames.append(await _grab())

	if not _move(fighter, state):
		_fail("fighter move was refused")
		return
	var travel := to - from
	var fraction := 0.0
	while b.busy and fraction < 0.4:
		await process_frame
		fraction = (fv.global_position - from).dot(travel) / travel.length_squared()
	if not fv.burning() or fraction < 0.4 or fraction > 0.75 or fv._guard_mix > 0.01:
		_fail("no mid-move frame over the one-hex fighter path")
		return
	# Hold that exact rendered pose while waiting for frame_post_draw, then let normal playback finish.
	paused = true
	_tag(CODE, "2 Fighter mid-move, one hex over")
	frames.append(await _grab())
	paused = false
	await _idle()
	while fv.busy():
		await process_frame
	if int(fighter.q) != int(state.q) or int(fighter.r) != int(state.r) or not _over_hex(fv, fighter):
		_fail("fighter did not settle on the new hex")
		return
	# Ending a batch can hand the HUD back to the carrier. Keep the first three panels on the same camera.
	b.select("")
	_frame(travel_center, _camera_radius())
	_tag(CODE, "3 Fighter at rest in the new hex")
	frames.append(await _grab())

	# Stage the frigate on a free adjacent hex across the view. The fighter stays on its real end hex.
	if not _place_frigate(frigate, fighter):
		_fail("no free adjacent hex for the frigate comparison")
		return
	var escort: Vector3 = b._pos(str(frigate.id))
	_frame(fv.visual_position().lerp(escort, 0.5), _camera_radius())
	await process_frame
	_tag(CODE, "4 Fighter wing beside a frigate")
	frames.append(await _grab())
	_save(CODE, frames)


func _one_hex_step(wing: Dictionary, carrier: Dictionary, near: Dictionary) -> Dictionary:
	var r = b.api.R
	var best := {}
	for st in b.api.reach(str(wing.id)):
		if r.hdist(wing, st) != 1 or st.path.size() != 1 or r.hdist(carrier, st) <= 1:
			continue
		if best.is_empty() or r.hdist(near, st) < r.hdist(near, best):
			best = st
	return best


func _move(wing: Dictionary, state: Dictionary) -> bool:
	return b._cmd(func(): return b.api.move(str(wing.id), state))


func _over_hex(view: ShipViewS, unit: Dictionary) -> bool:
	var diff: Vector3 = view.visual_position() - b.board.hex_world(int(unit.q), int(unit.r))
	return Vector2(diff.x, diff.z).length() < 0.5 and view._guard_mix < 0.01


func _place_frigate(frigate: Dictionary, wing: Dictionary) -> bool:
	var r = b.api.R
	var best := Vector2i.ZERO
	var score := -1.0
	var centre: Vector3 = b.board.hex_world(int(wing.q), int(wing.r))
	for d in r.DIRS:
		var at := Vector2i(int(wing.q) + int(d[0]), int(wing.r) + int(d[1]))
		if not r.footFits(frigate, at.x, at.y, int(frigate.facing)):
			continue
		var offset: Vector3 = b.board.hex_world(at.x, at.y) - centre
		var side: float = absf(offset.dot(b.cam.global_basis.x))
		if side > score:
			best = at
			score = side
	if score < 0.0:
		return false
	frigate.q = best.x
	frigate.r = best.y
	b.api.version += 1
	b._sync(b.api.view())
	return true
