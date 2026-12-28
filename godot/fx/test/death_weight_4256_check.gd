extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 4256 (Wave 1A of roadmap 4255, Playtest 7 notes 003, 006, 008, 017, 020 and 025, plus 4211 follow-ups). Headless.
#   1. A small hull's tell on a late cut holds near its split pose: the pose clock eases to a stop past the planned split
#      (continuous rate), the torch's shove is bounded at any age, and a live torch and roll frigate whose cut is blocked
#      for six seconds stays within a hull length of where it died and stops turning (it used to drift 0.9 L age squared).
#   2. The kill camera stops waiting on a late core: a cruiser whose cut never arrives lets the camera go KILL_CORE_LATE
#      past its planned core, with the core still pending, and kill_hold_until is never INF.
#   3. The big hold follows the effects' class rule, not the drawn length (the old L >= 14 test).
#   4. A small Chorus hull parts on the calm damped path; a big Chorus hull keeps its own rupture. Issue 4441: a small hull of
#      every faction takes that path and never the fly-off torch or roll, whatever archetype its id rolls. The old story keeps both.
#   5. An Eclipse torn face drops the metal cap finish (cap_shade); other factions keep theirs.
#   6. Prompt keys: options 4 to 9 answer, keypad too, and a rebound Weapon key answers its own option.
#   7. The combat light scratch is 64-bit; a capital or flagship opening cut queues ahead of smaller hulls.
#   8. Hole hulks: two generated hull sources cut in one batch give the same chunks as each one cut alone with the cutter's
#      caches bypassed. A real board build extracts each distinct hull once: one hole, two holes of one hull, two hulls.
#   9. A mixed group (a flagship focus whose core fires, a peer whose cut is blocked) keeps the focus's slow beat and tail
#      when the peer's wait is capped: the hold ends where the focus tail would have.
#  10. A late cut's pieces and snap shreds leave at the held pose's slowed drift, not the full pre-death velocity. An
#      on-time break keeps the full drift, for its shreds and for a core that fires after it.
#  11. Loose plates tumble by size: a big slab turns slower than a small shard.
# Issue 4382 (Playtest 8 notes 009, 018, 037 and 038):
#  12. A volley the rules know will kill starts the wreck's cut as it is fired. The death then uses that cut, and a target
#      still alive 4 s later has given everything back.
#  13. The kill camera skips a big hull with no cut at all, and an ended battle does not break off a kill hold.
#  14. The victory banner waits for the last capital or flagship to split, flash and part for a beat. A click skips the wait.
#  15. A hull with an older finished cut breaks at the end of its tell, not at the cold-cut wall seconds later.
#  16. The foreseen lance cut lies on the killing shot's own line, from its muzzle to its hit, and opens on the side it hits.
#  17. A half uploaded refresh does not push out the finished cut behind it, even while the hull's rebuild is stuck.
#  18. A foreseen kill that never comes takes its half uploaded cut out of the upload queue.
#  19. When the killing shot's own wounds spoil the foreseen cut, the new one keeps its line, whatever shook the hull since.
#  20. A foreseen kill that hurries a refresh keeps the finished cut, even when the next refresh is already due. If the kill
#      never comes, the ship gets that finished cut back, and the next kill breaks on it.
#  21. A lance's break on an added joint lies along the beam, as far as the nearest machine allows, with its own teeth and
#      kink. No added joint's tear enters a machine's box, the beam's or the other one, whatever the seed.
#  22. A foreseen blast that never comes gives up its worker and its place in the upload queue, so a dying ship goes first.
#  23. A ship breaks along the beam that kills it, not one foreseen before it, and a blast never breaks it along a beam.
#  24. A big hull keeps its ordinary finished cut behind two foreseen lances, and breaks on it when the last one's comes late.
#  25. When a lance's shield short is what kills, the ship breaks where the short landed, not where the shot did.
#  26. A lance that breaks a big hull in three misses a gun beside the far authored joint too, not only beside its own,
#      whether that joint has an authored path or only a point and a normal.
#   godot --headless --path godot --script res://fx/test/death_weight_4256_check.gd
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const CORE := preload("res://fx/layers/core.gd")
const SV := preload("res://render/ship_view.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const KEYS := preload("res://ui/theme/key_bindings.gd")
const BV := preload("res://world/blocker_visuals.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const API := preload("res://rules/battle_api.gd")
const KILL := preload("res://scenes/battle/test/death_kill_check.gd")   # its battle and effects fixtures
var failures := 0


class BattleFixture extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)


# Keeps the last volley's own muzzles and hit points.
class VolleyFx extends "res://fx/fx.gd":
	var last_volley := {}

	func volley(attacker_id: String, kind: String, target_id: String, opts := {}) -> Dictionary:
		last_volley = super(attacker_id, kind, target_id, opts)
		return last_volley


class TestHud extends CanvasLayer:
	func letterbox(_on: bool) -> void:
		pass

	func remove_plate(_id: String) -> void:
		pass


class TestDeathAudio extends Node:
	var deaths: Array = []
	var fx
	func watch(_id: String, _pos: Vector3) -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "death_weight_4256_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)
	print("  %s %s" % ["ok  " if ok else "FAIL", message])


func _ship(parent: Node, fx, id: String, faction: String, cls: String, size: float, r: Node3D = null, extra := {}) -> void:
	if r == null:
		r = Node3D.new()
		parent.add_child(r)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(12, 3, 4)
	bm.subdivide_width = 11
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	r.add_child(mi)
	var info := {"faction": faction, "cls": cls, "size": size, "meshes": [mi]}
	info.merge(extra, true)
	fx.add_ship(id, r, info)


func _fx(world: Node) -> Node:
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "death_story": "strain"})
	return fx


func _run() -> void:
	_pose_clock()
	await _late_small(BEATS.ARCH_TORCH, "torch")
	await _late_small(BEATS.ARCH_ROLL, "roll")
	await _kill_cap()
	_big_hold()
	await _chorus_calm()
	_eclipse_cap()
	_prompt_keys()
	_lit_and_opening()
	_hulk_batch()
	await _group_hold()
	await _late_drift()
	await _snap_shreds(true)
	await _snap_shreds(false)
	await _plate_spin()
	await _prestart_volley()
	await _cold_kill_camera()
	await _final_death_hold()
	await _stale_due()
	await _stuck_rebuild(true)
	await _stuck_rebuild(false)
	await _expired_upload()
	await _line_kept()
	await _due_refresh(true)
	await _due_refresh(false)
	_lance_plane()
	await _expired_blast()
	await _other_beam_kills()
	await _other_kind_kills()
	await _spare_behind_beams()
	await _short_kills()
	await _far_joint()
	await _far_plain_joint()
	print("%s death_weight_4256_check (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


# 1a. The clocks on their own.
func _pose_clock() -> void:
	var s := RefCounted.new()
	s.set_meta("death_start", 10.0)
	s.set_meta("death_split", 10.72)
	var span := 0.72
	var monotonic := true
	var prev := -1.0
	for i in 800:
		var a := i * 0.01
		var p := DEATH.death_pose_age(s, a)
		monotonic = monotonic and p >= prev
		prev = p
	_check(monotonic and is_equal_approx(DEATH.death_pose_age(s, 0.5), 0.5) and is_equal_approx(DEATH.death_pose_age(s, span), span),
		"the pose clock is the death age up to the planned split and never runs backwards")
	var late := DEATH.death_pose_age(s, 7.0)
	_check(late <= span + DEATH.DEATH_POSE_HOLD + 1e-6 and late > span + DEATH.DEATH_POSE_HOLD * 0.99,
		"seven seconds in (the cold-cut wall and its grace) the pose clock has eased to the split plus %.2f s (%.4f)" % [DEATH.DEATH_POSE_HOLD, late])
	var just := DEATH.death_pose_rate(s, span + 0.0001)
	_check(absf(just - 1.0) < 0.01 and DEATH.death_pose_rate(s, span - 0.1) == 1.0 and DEATH.death_pose_rate(s, 3.0) < 0.001,
		"its rate is continuous at the split (%.4f) and has died away by three seconds" % just)
	var bounded := true
	for i in 200:
		bounded = bounded and DEATH.torch_reach(i * 0.05) <= DEATH.TORCH_REACH_MAX + 1e-6
	_check(bounded and absf(DEATH.torch_reach(0.2) - 0.9 * 0.04) < 0.002,
		"the torch's shove keeps its authored start (%.4f L at 0.2 s) and never passes %.2f L (it was 0.9 L age squared)" % [DEATH.torch_reach(0.2), DEATH.TORCH_REACH_MAX])
	var none := RefCounted.new()
	_check(DEATH.death_pose_age(none, 3.0) == 3.0, "a death with no planned split keeps its raw age")


# Headless Godot sleeps 6.9 ms in every frame. A loop that waits only for its own steps, never for a worker, skips that.
func _nap(on: bool) -> void:
	OS.low_processor_usage_mode_sleep_usec = 6900 if on else 0


# 1b. A live frigate whose cut is blocked: it stays near where it died and stops turning.
func _late_small(arch: int, label: String) -> void:
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "T", "hullbreakers", "Frigate", 0.46)
	var s = fx.ship("T")
	DEATH.precompute(fx, s)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	s.set_meta("death_arch_force", arch)
	var gate := Semaphore.new()
	var tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	s.set_meta("cut_task", tid)
	fx.death("T", "blast")
	var L: float = s.hull.L
	var split := float(s.get_meta("death_split", INF))
	var far := 0.0
	var held := false
	var hold_basis := Basis.IDENTITY
	var turn_after := 0.0
	_nap(false)
	while fx.now < split + 6.0 and not s.has_meta("death_hidden"):
		fx.step(1.0 / 60.0)
		var m: Transform3D = s.get_meta("death_motion", Transform3D.IDENTITY)
		far = maxf(far, m.origin.length() / L)
		if fx.now >= split + 1.0:
			if not held:
				held = true
				hold_basis = m.basis
			turn_after = maxf(turn_after, (hold_basis.inverse() * m.basis).get_rotation_quaternion().get_angle())
		await process_frame
	_nap(true)
	var still_waiting: bool = not s.has_meta("death_hidden")
	print("  %s: far %.3f L, turn after hold %.5f rad, still waiting %s" % [label, far, turn_after, str(still_waiting)])
	_check(int(s.get_meta("death_arch", -1)) == arch and still_waiting, "%s: the cut is still blocked six seconds past the split" % label)
	_check(far < 1.0, "%s: the dying hull stays within a hull length of where it died (%.3f L; the old clock reached about 40 L)" % [label, far])
	_check(turn_after < 0.01, "%s: past the split it stops turning while it waits (%.5f rad)" % [label, turn_after])
	gate.post()
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	var until: float = fx.now + 3.0
	while not s.has_meta("death_hidden") and fx.now < until:
		fx.step(1.0 / 60.0)
		await process_frame
	world.queue_free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall


# 2. The kill camera lets go of a core that is late because its cut never arrives.
func _kill_cap() -> void:
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var battle := BattleFixture.new()
	battle.kill_cam = true
	root.add_child(battle)
	battle.cam = battle.CamRig.new()
	battle.add_child(battle.cam)
	battle.hud = TestHud.new()
	battle.add_child(battle.hud)
	battle.death_audio = TestDeathAudio.new()
	battle.add_child(battle.death_audio)
	var fx = FX.new()
	battle.gfx = fx
	battle.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	var sv := SV.new()
	battle.add_child(sv)
	sv.set_process(false)
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	_ship(battle, fx, "late", "sunward", "Cruiser", 0.76, sv)
	battle.views["late"] = sv
	battle.VU["late"] = {"name": "Late", "side": "enemy", "size": 0.76, "cls": "Cruiser"}
	var s = fx.ship("late")
	DEATH.precompute(fx, s)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	var gate := Semaphore.new()
	var tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	s.set_meta("cut_task", tid)
	battle._play_death({"unit": "late"})
	var planned: float = BATTLE.planned_core_at(s)
	var opened := false
	var finite := true
	while fx.now < planned + BATTLE.KILL_CORE_LATE + 0.4:
		fx.step(1.0 / 60.0)
		if fx.now < planned + 0.5:
			opened = opened or not battle.cine_saved.is_empty()
		finite = finite and (battle.kill_hold_until < 0.0 or is_finite(battle.kill_hold_until))
		await process_frame
	_check(opened and is_equal_approx(planned, fx.death_core_at("late")), "the kill camera opened on the cruiser, planned core %.2f s" % planned)
	_check(finite, "kill_hold_until is never INF while the core is late")
	_check(s.death_core_pending and battle.cine_saved.is_empty() and battle.kill_hold_until < 0.0 and battle.kill_core_capped == 1,
		"the camera lets go %.1f s past the planned core while the cut is still missing (pending %s, capped %d)" % [
			BATTLE.KILL_CORE_LATE, str(s.death_core_pending), battle.kill_core_capped])
	gate.post()
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	var until: float = fx.now + 3.0
	while s.death_core_pending and fx.now < until:
		fx.step(1.0 / 60.0)
		await process_frame
	_check(not s.death_core_pending, "the late core still plays once its cut arrives")
	battle.free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall


# 3. The big hold follows the class rule.
func _big_hold() -> void:
	_check(not BATTLE.death_reads_big(null, "x", {"cls": "Frigate"}, 20.0), "a frigate drawn 20 long keeps the small hold (L >= 14 called it big)")
	_check(BATTLE.death_reads_big(null, "x", {"cls": "Cruiser"}, 10.0), "a cruiser drawn 10 long gets the big hold it dies with")
	_check(BATTLE.death_reads_big(null, "x", {"cls": "Destroyer", "flagship": true}, 9.0), "a flagship always gets the big hold")
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "F", "sunward", "Frigate", 0.46)
	_ship(world, fx, "C", "sunward", "Cruiser", 0.76)
	_check(not BATTLE.death_reads_big(fx, "F", {"cls": "Frigate"}, 30.0) and BATTLE.death_reads_big(fx, "C", {}, 1.0),
		"with an effects ship, its own death_big decides")
	world.free()


# 4. A small Chorus hull parts on the calm path.
func _chorus_calm() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "CH", "chorus", "Frigate", 0.46)
	_ship(world, fx, "CB", "chorus", "Cruiser", 0.76)
	var small = fx.ship("CH")
	var big = fx.ship("CB")
	_check(fx.death_story and DEATH.calm_split(fx, small, true) and not DEATH.calm_split(fx, big, true) and DEATH.calm_split(fx, big, false),
		"the calm split takes a small Chorus hull and every metal hull, not a big Chorus rupture")
	DEATH.precompute(fx, small)
	while not DEATH.finish_precompute(fx, small):
		await process_frame
	var before: int = fx.dstate.wrecks.size()
	fx.death("CH", "blast")
	var until: float = fx.now + 4.0
	while not small.has_meta("death_hidden") and fx.now < until:
		fx.step(1.0 / 60.0)
		await process_frame
	var nodes: Array = []
	for w in fx.dstate.wrecks.slice(before):
		if str(w.get("id", "")) == "CH":
			nodes = w["nodes"]
	var damped := not nodes.is_empty()
	for nd in nodes:
		damped = damped and is_instance_valid(nd) and nd.has_meta("story_damp")
	_check(damped, "a small Chorus hull's %d pieces carry the strained death's damping" % nodes.size())
	for faction: String in ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]:
		_ship(world, fx, faction, faction, "Frigate", 0.46)
		var one = fx.ship(faction)
		var calm: bool = DEATH.calm_split(fx, one, faction == "chorus")
		var kinds := {}
		var old := {}
		for i in 40:
			one.id = "%s_%d" % [faction, i]
			kinds[BEATS.calm_arch(fx, one)] = true
			fx.death_story = false
			old[BEATS.calm_arch(fx, one)] = true
			fx.death_story = true
		one.id = faction
		_check(calm and kinds.size() == 2 and kinds.has(BEATS.ARCH_SNAP) and kinds.has(BEATS.ARCH_POP) and old.size() == 4,
			"a small %s hull parts calmly: snap or pop, no torch or roll (%s); the old story keeps all four" % [faction, str(kinds.keys())])
	world.queue_free()
	await process_frame


# 5. Eclipse torn faces lose the metal finish.
func _eclipse_cap() -> void:
	var ecl: ShaderMaterial = DEATH._slag_material({"faction": "eclipse", "cap_kind": DEATH.CAP_METAL})
	var mer: ShaderMaterial = DEATH._slag_material({"faction": "meridian", "cap_kind": DEATH.CAP_METAL})
	var gls: ShaderMaterial = DEATH._slag_material({"faction": "glasswrights", "cap_kind": DEATH.CAP_GLASS})
	_check(ecl.get_shader_parameter("cap_shade") == true and mer.get_shader_parameter("cap_shade") == false
		and gls.get_shader_parameter("cap_shade") == false, "only an Eclipse cap takes the shade finish")
	_check(DEATH.SLAG.contains("uniform bool cap_shade") and DEATH.SLAG.contains("if (cap_shade) { METALLIC *= 0.15;"),
		"the cap shader drops the metal sheen for a shade cap")


func _key(code: int, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code as Key
	e.pressed = true
	e.echo = echo
	return e


# 6. Prompt keys.
func _prompt_keys() -> void:
	KEYS.reset_all()
	var idx := func(code: int) -> int: return BATTLE.ask_option_index(_key(code))
	_check(idx.call(KEY_1) == 0 and idx.call(KEY_3) == 2 and idx.call(KEY_4) == 3 and idx.call(KEY_6) == 5
		and idx.call(KEY_7) == 6 and idx.call(KEY_9) == 8, "number keys 1 to 9 pick options 1 to 9 (only 1 to 3 did)")
	_check(idx.call(KEY_KP_2) == 1 and idx.call(KEY_KP_5) == 4, "the keypad picks them too")
	_check(BATTLE.ask_option_index(_key(KEY_4, true)) == -1 and idx.call(KEY_0) == -1, "a held key's repeat and 0 pick nothing")
	var spare := KEY_NONE
	for code in [KEY_J, KEY_U, KEY_Y, KEY_I, KEY_O, KEY_P, KEY_H, KEY_N, KEY_M, KEY_L]:
		if KEYS.is_bindable_key(code) and KEYS.action_for_key(code) == &"":
			spare = code
			break
	var bound: Dictionary = KEYS.set_binding(KEYS.weapon_action(1), spare) if spare != KEY_NONE else {"ok": false}
	_check(bool(bound.get("ok", false)) and idx.call(spare) == 1,
		"a rebound Weapon 2 key (%s) answers option 2" % KEYS.format_key(spare))
	_check(idx.call(KEY_2) == 1, "the printed 2 still answers option 2 once no weapon key holds it")
	KEYS.reset_all()
	_check(idx.call(spare) == -1, "after a reset the spare key answers nothing")


# 7. The light scratch and the opening cut queue.
func _lit_and_opening() -> void:
	var fx = FX.new()
	_check(typeof(fx._lit_scores) == TYPE_PACKED_FLOAT64_ARRAY, "the combat light score scratch is a PackedFloat64Array")
	fx._lit_scores.resize(1)
	fx._lit_scores[0] = 1.0 + 1e-12
	_check(fx._lit_scores[0] > 1.0, "a score one part in a trillion above another is stored apart from it")
	var small := SHIP.new()
	small.death_tier = "small"
	var capital := SHIP.new()
	capital.death_tier = "capital"
	var cruiser := SHIP.new()
	cruiser.death_tier = "cruiser"
	var flag := SHIP.new()
	flag.death_tier = "destroyer"
	flag.flagship = true
	var small2 := SHIP.new()
	small2.death_tier = "small"
	for ship in [small, capital, cruiser, flag, small2]:
		fx.queue_opening_cut(ship, {}, null)
	var order: Array = fx._opening_queue.map(func(e: Dictionary): return e["ship"])
	_check(order == [capital, flag, cruiser, small, small2],
		"capital and flagship opening cuts go first, then cruisers, roster order kept within a rank")
	fx._opening_queue.clear()
	fx.free()


# 8. Hole hulks in one batch: two small generated hulls, so a machine without the hulk GLBs still runs it.
func _fixture_source(code: String, faction: String, dims: Vector3) -> Dictionary:
	var whole := Node3D.new()
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = dims
	bm.subdivide_width = 9
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	whole.add_child(mi)
	var nose := MeshInstance3D.new()
	var pm := PrismMesh.new()
	pm.size = Vector3(dims.z, dims.y, dims.z)
	nose.mesh = pm
	nose.position = Vector3(dims.x * 0.5 + dims.z * 0.4, 0.0, 0.0)
	whole.add_child(nose)
	var source := {"faction": faction, "surfs": BV._hull_surfaces(whole, BV.HULK_HOLE_MAX_LEN), "placeholder": false,
		"seeds": PackedVector3Array(BV.HULK_SEEDS), "warp": BV._tear_waves(code)}
	whole.free()
	return source


# A chunk with its material objects left out: every extraction burns its own copies, so only the values can match.
func _values(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _values(v[k])
		return out
	if v is Array:
		return (v as Array).map(_values)
	return v is Object if typeof(v) == TYPE_OBJECT else v


func _chunks_match(a: Array, b: Array) -> bool:
	if a.size() != b.size() or a.size() < BV.HULK_PIECES_MIN:
		return false
	for k in a.size():
		if (a[k] as Dictionary).hash() != (b[k] as Dictionary).hash():
			return false
	return true


func _hulk_batch() -> void:
	var sources := [_fixture_source("fixture_a", "sunward", Vector3(1.0, 0.18, 0.3)),
		_fixture_source("fixture_b", "hullbreakers", Vector3(0.8, 0.24, 0.36))]
	BV.HD.clear_static()
	var t0 := Time.get_ticks_msec()
	var batch: Array = BV.cut_sources_batch(sources)
	var batch_ms := Time.get_ticks_msec() - t0
	# The serial reference never reads a cache: the in-memory one is emptied after the batch, and a placeholder source
	# turns reuse off in the cutter (no memory or disk entry is read or matched).
	BV.HD.clear_static()
	var same := batch.size() == 2
	var counts: Array[int] = []
	for i in sources.size():
		var alone_src: Dictionary = (sources[i] as Dictionary).duplicate()
		alone_src["placeholder"] = true
		var alone: Array = BV.HD.cut_source(alone_src, null, false)
		counts.append(alone.size())
		same = same and _chunks_match(batch[i] if i < batch.size() else [], alone)
	_check(same, "two generated hulls cut in one batch (%d ms) give each hull's own uncached serial chunks (%s pieces)" % [batch_ms, str(counts)])
	BV.HD.clear_static()
	_hulk_builds()


# A PackedScene standing in for an installed hull, handed to A4P.hulk as its stock.
func _fixture_stock(dims: Vector3) -> Dictionary:
	var whole := Node3D.new()
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = dims
	bm.subdivide_width = 9
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	whole.add_child(mi)
	mi.owner = whole
	var scene := PackedScene.new()
	scene.pack(whole)
	whole.free()
	return {"scene": scene, "paint": {}}


# Prefetch and placement through the board's own build(), counting how often a hull's surfaces are extracted.
func _hulk_builds() -> void:
	var hw := func(q: int, r: int) -> Vector3: return Vector3(q * 18.0 + r * 9.0, 0.0, r * 15.588)
	var by_code := {}   # hull code -> the holes that draw it
	for i in 60:
		var q := i * 6
		var cells := [[q, 0], [q + 1, 0], [q - 1, 0], [q, 1], [q, -1], [q + 1, -1], [q - 1, 1]]
		var code := BV.hole_hulk_code(cells, hw, {}, [])
		if not by_code.has(code):
			by_code[code] = []
		by_code[code].append({"kind": "hulk", "cells": cells})
	var codes: Array = by_code.keys().filter(func(c): return by_code[c].size() >= 2)
	_check(codes.size() >= 2, "the hole draw gives two hull codes with two holes each")
	if codes.size() < 2:
		return
	BV.hulk_stock = {codes[0]: _fixture_stock(Vector3(1.0, 0.18, 0.3)), codes[1]: _fixture_stock(Vector3(0.8, 0.24, 0.36))}
	var one: Array = by_code[codes[0]]
	var two: Array = by_code[codes[1]]
	for row in [["one hole", [one[0]], 1], ["two holes of one hull", [one[0], one[1]], 1], ["two holes of two hulls", [one[0], two[0]], 2],
			["four holes of two hulls", [one[0], two[0], one[1], two[1]], 2]]:
		var holes: Array = row[1]
		BV.HD.clear_static()
		BV.hulk_extractions = 0
		var board := BV.new()
		root.add_child(board)
		board.build({"map": {"holes": holes}, "terrain": {}}, hw)
		var broken := 0
		var sizes := {}
		for hole in holes:
			var cell: Array = hole["cells"][0]
			var piece := board.visuals.get("%d,%d" % [cell[0], cell[1]]) as Node3D
			if piece != null and piece.has_meta("hulk_faction") and piece.get_child_count() >= BV.HULK_PIECES_MIN and piece.get_child(0).name.begins_with("HulkChunk"):
				broken += 1
				sizes[BV.hole_hulk_code(hole["cells"], hw, {}, []) + str(piece.get_child_count())] = true
		_check(BV.hulk_extractions == row[2] and BV.hulk_batch_codes == row[2],
			"%s: %d extraction(s) through prefetch and placement (wanted %d)" % [row[0], BV.hulk_extractions, row[2]])
		_check(broken == holes.size() and sizes.size() == row[2], "%s: every hole draws its broken hull, holes of one hull alike (%d of %d)" % [row[0], broken, holes.size()])
		_check(BV._hulk_cuts.is_empty(), "%s: the board's cuts are dropped once it is built" % row[0])
		board.free()
	# The batch path's chunks for the two hulls against each hull's own uncached serial cut
	BV.HD.clear_static()
	BV.prefetch_hulk_cuts({"map": {"holes": [one[0], two[0]]}}, hw, {}, [])
	var cuts: Dictionary = BV._hulk_cuts.duplicate()
	_check(cuts.size() == 2, "the board's prefetch cut both hulls")
	BV.HD.clear_static()
	var same := cuts.size() == 2
	for code in [codes[0], codes[1]]:
		var source := BV.hulk_source(code)
		source["placeholder"] = true
		same = same and _chunks_match(_values(cuts.get(code, [])), _values(BV.HD.cut_source(source, null, false)))
	_check(same, "two hulls prefetched for a board match their uncached serial cuts")
	BV.HD.clear_static()
	BV._hulk_cuts.clear()
	BV.hulk_stock.clear()


func _battle_fixture(fx: Node = null) -> Node:
	var battle := BattleFixture.new()
	root.add_child(battle)
	battle.cam = battle.CamRig.new()
	battle.add_child(battle.cam)
	battle.hud = TestHud.new()
	battle.add_child(battle.hud)
	battle.death_audio = TestDeathAudio.new()
	battle.add_child(battle.death_audio)
	if fx == null:
		fx = FX.new()
	battle.gfx = fx
	battle.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	return battle


func _battle_ship(battle: Node, id: String, faction: String, cls: String, flagship: bool) -> Object:
	var sv := SV.new()
	battle.add_child(sv)
	sv.set_process(false)
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	_ship(battle, battle.gfx, id, faction, cls, 0.76, sv, {"flagship": flagship})
	sv.position = Vector3(40.0 if id == "stuck" else 0.0, 0.0, 0.0)
	battle.views[id] = sv
	battle.VU[id] = {"name": id, "side": "enemy", "size": 0.76, "cls": cls, "flagship": flagship}
	return battle.gfx.ship(id)


# 9. A mixed group: the focus flagship's core fires, the peer's cut stalls. The cap expires on the peer only.
func _group_hold() -> void:
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var battle := _battle_fixture()
	battle.kill_cam = true
	var fx = battle.gfx
	var flag = _battle_ship(battle, "flag", "sunward", "Cruiser", true)
	var peer = _battle_ship(battle, "stuck", "glasswrights", "Cruiser", false)
	for s in [flag, peer]:
		DEATH.precompute(fx, s)
		while not DEATH.finish_precompute(fx, s):
			await process_frame
	var gate := Semaphore.new()
	var tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	peer.set_meta("cut_task", tid)
	var opened: bool = battle._open_kill_cut({"unit": "flag"})
	battle._start_death({"unit": "flag"}, {}, true)
	battle._start_death({"unit": "stuck"}, {}, true)
	var ids: Array[String] = ["flag", "stuck"]
	battle._kill_hold("flag", ids)
	var fired_t := -1.0
	var capped_t := -1.0
	var tail: float = BATTLE.KILL_FLAGSHIP_AFTER + float(fx.DEATH_SLOW_S)   # the focus is a flagship of cruiser size
	var until: float = fx.now + 8.0
	while fx.now < until and battle.kill_core_capped == 0:
		fx.step(1.0 / 60.0)
		battle.game_t += 1.0 / 60.0
		if fired_t < 0.0 and not flag.death_core_pending:
			fired_t = battle.game_t
		await process_frame
	capped_t = battle.game_t
	var hold_left: float = battle.kill_hold_until - battle.game_t
	print("  group: focus fired at game %.2f, peer capped at %.2f, hold left %.2f s (focus tail %.2f s)" % [fired_t, capped_t, hold_left, tail])
	_check(opened and fired_t >= 0.0 and peer.death_core_pending and battle.kill_core_capped == 1,
		"the focus flagship's core fired and the peer's blocked cut was capped (capped %d)" % battle.kill_core_capped)
	_check(not battle.cine_saved.is_empty() and hold_left > 0.0 and absf(battle.kill_hold_until - (fired_t + tail)) < 0.05,
		"capping the stalled peer keeps the focus tail: the hold ends %.2f s after the focus flash (wanted %.2f)" % [
			battle.kill_hold_until - fired_t, tail])
	# Let the real-time tail run out so its timer never reaches a freed battle
	var deadline := Time.get_ticks_msec() + int((hold_left + 1.5) * 1000.0)
	while battle.kill_hold_until >= 0.0 and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(battle.kill_hold_until < 0.0 and battle.cine_saved.is_empty(), "the focus tail then lets the camera go")
	gate.post()
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	battle.free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall


class Clock:
	var now := 0.0


# 10. A torch frigate killed mid-move, its cut blocked: the pieces leave at the held pose's drift.
func _late_drift() -> void:
	var s := RefCounted.new()
	s.set_meta("death_start", 10.0)
	s.set_meta("death_split", 10.72)
	s.set_meta("death_velocity", Vector3(30.0, 0.0, 0.0))
	var c := Clock.new()
	c.now = 10.5
	var before := DEATH.held_velocity(c, s)
	c.now = 16.0
	var after := DEATH.held_velocity(c, s)
	_check(before.is_equal_approx(Vector3(30.0, 0.0, 0.0)) and after.length() < 0.01,
		"the held drift is the full velocity before the split (%.2f) and has died away on a late cut (%.4f)" % [before.length(), after.length()])
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "M", "hullbreakers", "Frigate", 0.46)
	var ship = fx.ship("M")
	DEATH.precompute(fx, ship)
	while not DEATH.finish_precompute(fx, ship):
		await process_frame
	ship.set_meta("death_arch_force", BEATS.ARCH_TORCH)
	var gate := Semaphore.new()
	var tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	ship.set_meta("cut_task", tid)
	fx.death("M", "blast")
	var L: float = ship.hull.L
	var v := Vector3(20.0 * L, 0.0, 0.0)
	ship.set_meta("death_velocity", v)
	var split := float(ship.get_meta("death_split", INF))
	while fx.now < split + 4.0:
		fx.step(1.0 / 60.0)
		await process_frame
	gate.post()
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	var until: float = fx.now + 3.0
	while not ship.has_meta("death_hidden") and fx.now < until:
		fx.step(1.0 / 60.0)
		await process_frame
	var along := -INF
	var n := 0
	for w in fx.dstate["wrecks"]:
		if str(w.get("id", "")) != "M":
			continue
		for f in w.get("fires", []):
			along = maxf(along, (f["vel"] as Vector3).dot(v.normalized()) / L)
			n += 1
	print("  late drift: %d pieces, fastest along the old drift %.3f L/s (pre-death drift %.1f L/s)" % [n, along, v.length() / L])
	_check(n > 0 and along < 1.0, "a late cut's pieces do not regain the pre-death drift (%.3f L/s of %.1f)" % [along, v.length() / L])
	world.queue_free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall


# The drift on the card core.death_body draws (the shader's velocity), or INF when it draws none.
func _death_body_velocity(fx, ship, anchor: Node3D) -> Vector3:
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		mi.remove_meta("death_core_tier")
	CORE.death_body(fx, ship, ship.to_world(ship.hull.c), Vector3.UP, fx.now, "small", false, null, 1.0, 0.27, ship.faction, false, anchor)
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.has_meta("death_core_tier"):
			return (mi.material_override as ShaderMaterial).get_shader_parameter("velocity")
	return Vector3.INF


# 10b. A frigate that snaps mid-move. Its shreds (BEATS.on_break, the shared plate pool) take the drift it broke with: the
# held drift on a late cut, the full drift on time. What fires after the break inherits the same.
func _snap_shreds(late: bool) -> void:
	var label := "late" if late else "on time"
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "S", "hullbreakers", "Frigate", 0.46)
	var ship = fx.ship("S")
	DEATH.precompute(fx, ship)
	while not DEATH.finish_precompute(fx, ship):
		await process_frame
	ship.set_meta("death_arch_force", BEATS.ARCH_SNAP)
	var gate := Semaphore.new()
	var tid := -1
	if late:
		tid = fx.submit_death_cut(func() -> void: gate.wait())
		ship.set_meta("cut_task", tid)
	fx.death("S", "blast")
	var L: float = ship.hull.L
	var v := Vector3(20.0 * L, 0.0, 0.0)
	ship.set_meta("death_velocity", v)
	var split := float(ship.get_meta("death_split", INF))
	if late:
		while fx.now < split + 1.5:
			fx.step(1.0 / 60.0)
			await process_frame
		gate.post()
		while not WorkerThreadPool.is_task_completed(tid):
			await process_frame
	var until: float = maxf(fx.now, split) + 3.0
	while not ship.has_meta("death_hidden") and fx.now < until:
		fx.step(1.0 / 60.0)
		await process_frame
	var broke_at: float = fx.now
	# a packed fragment: birth time at 7, velocity at 8 to 10, life at 11 (fx_pool.gd pack); the shreds live 2.4 s
	var speeds: Array[float] = []
	for f: PackedFloat32Array in fx.pools["plate"].particles:
		if absf(f[7] - broke_at) < 0.001 and absf(f[11] - 2.4) < 0.001:
			speeds.append(Vector3(f[8], f[9], f[10]).dot(v.normalized()) / L)
	var lo: float = speeds.min() if not speeds.is_empty() else INF
	var hi: float = speeds.max() if not speeds.is_empty() else INF
	print("  snap %s: broke %.3f s past the split, %d shreds at %.2f to %.2f L/s along a 20 L/s drift" % [label, broke_at - split, speeds.size(), lo, hi])
	if late:
		_check(speeds.size() >= 3 and hi < 1.0, "a late snap's shreds do not regain the pre-death drift (%.2f L/s of 20)" % hi)
	else:
		_check(broke_at - split < 0.05 and speeds.size() >= 3 and lo > 19.0, "an on-time snap's shreds keep the full drift (%.2f L/s of 20)" % lo)
	for i in 17:   # a core delay (0.28 s) after the break
		fx.step(1.0 / 60.0)
	var after: Vector3 = DEATH.held_velocity(fx, ship)
	var card: Vector3 = BEATS.DEATH_VFX._seam_card_motion(fx, ship, null)
	_check((after.length() < 0.01 * v.length()) if late else after.is_equal_approx(v),
		"%s: 0.28 s after the break a core still inherits the drift the hull broke with (%.2f L/s)" % [label, after.length() / L])
	_check(card.is_equal_approx(after * 0.5), "%s: an unanchored seam card carries half of it" % label)
	var body: Vector3 = _death_body_velocity(fx, ship, null)
	_check((body.length() < 0.005 * v.length()) if late else body.is_equal_approx(v * 0.5),
		"%s: an unanchored death body carries half of it (%.2f L/s)" % [label, body.length() / L])
	var piece := Node3D.new()
	world.add_child(piece)
	_check(_death_body_velocity(fx, ship, piece) == Vector3.ZERO, "%s: a death body on a wreck piece rides the piece alone" % label)
	world.queue_free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall


# 11. A big slab tumbles slower than a small shard (same draws, scaled by size class).
func _plate_spin() -> void:
	_check(DEATH.plate_spin(0) == 1.0 and DEATH.plate_spin(0) > DEATH.plate_spin(1) and DEATH.plate_spin(1) > DEATH.plate_spin(2),
		"the plate tumble falls with size (%.2f, %.2f, %.2f)" % [DEATH.plate_spin(0), DEATH.plate_spin(1), DEATH.plate_spin(2)])
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "medium"})
	var pool: Array = fx.dstate.get("debris", [])
	DEATH.spawn_debris(fx, Vector3.ZERO, Vector3.ZERO, 24, 0.1 * fx.unit, 1.0)
	var mid: int = pool.size()
	DEATH.spawn_debris(fx, Vector3.ZERO, Vector3.ZERO, 24, 0.9 * fx.unit, 1.0)
	var small := 0.0
	var big := 0.0
	for i in pool.size():
		var b := pool[i] as RigidBody3D
		if i < mid: small += b.angular_velocity.length()
		else: big += b.angular_velocity.length()
	small /= maxf(mid, 1)
	big /= maxf(pool.size() - mid, 1)
	_check(mid == 24 and pool.size() == 48 and big < small * 0.6,
		"a slab's mean tumble (%.2f rad/s) is well under a shard's (%.2f rad/s)" % [big, small])
	world.queue_free()
	await process_frame


# Issue 4382. The battle's end needs a screen, a rules answer and a mixer; these only record or answer.
class EndHud extends TestHud:
	var banners: Array[String] = []

	func set_panel(_info: Dictionary) -> void:
		pass

	func set_target(_info: Dictionary) -> void:
		pass

	func banner(text: String, _col := Color.WHITE, _dur := 0.9) -> void:
		banners.append(text)


class EndApi:
	var phase := "over"

	func battle_result() -> String:
		return "win"


class QuietSound extends Node:
	func explosion_pending() -> bool:
		return false

	func sting(_win: bool, _host: Node = null) -> void:
		pass

	func lance(_ion: bool, _fac: String, _pos: Vector3, _delay: float, _sched: Callable, _times: Array, _weapon: String) -> void:
		pass

	func play(_cue: String, _opts := {}) -> void:
		pass


const LETHAL_METAS := ["lethal_precut", "lethal_precut_at", "lethal_lance_prestarted", "lance_line", "cut_stale_fallback", "cut_if_spared"]


# A hosted runner has 4 cores, so one low-priority lane makes every cut. A probe that holds that lane must ask for its other
# cuts first. One that forgets says so here after a minute, long before the check's own limit.
func _cut_lands(fx, s) -> void:
	var limit := Time.get_ticks_msec() + 60000
	while not DEATH.finish_precompute(fx, s):
		if Time.get_ticks_msec() > limit:
			_check(false, "the cut of %s comes back from its worker" % str(s.id))
			return
		await process_frame


func _built_cut(fx, s) -> Dictionary:
	DEATH.precompute(fx, s)
	await _cut_lands(fx, s)
	var job: Dictionary = s.get_meta("cut_job", {})
	fx.finish_death_pieces_now(s, job)
	return job


# 12 and 16. A killing volley starts the wreck's cut while its shots fly, along the shot that kills. A target that lives on is
# an ordinary ship again after 4 s.
func _prestart_volley() -> void:
	var battle := _battle_fixture(VolleyFx.new())
	battle.cine = "off"
	battle.PACE = {"volley": 1.0}
	battle.sfx = QuietSound.new()
	battle.add_child(battle.sfx)
	var fx = battle.gfx
	_battle_ship(battle, "gun", "meridian", "Cruiser", false)
	battle.VU["gun"]["side"] = "player"
	battle.views["gun"].position = Vector3(0.0, 0.0, 30.0)
	var s = _battle_ship(battle, "mark", "hullbreakers", "Cruiser", false)
	var first: Dictionary = await _built_cut(fx, s)
	var fire := {"unit": "gun", "target": "mark", "kind": "lance", "weapon_id": "lance", "weapon": null, "shots": [true], "quad": 0, "name": "Lance"}
	var hit := {"t": "hit", "unit": "gun", "target": "mark", "shield": 0.0, "hull": 40.0, "section": "mid", "crit": false, "killed": false}
	battle.dying["mark"] = true
	battle._batch_death_causes["mark"] = "cut"
	battle._play_fire(fire, [hit])
	_check(not s.has_meta("lethal_precut") and not s.has_meta("cut_task"), "a volley that hurts a doomed ship without killing it starts nothing")
	# Three beams: the first wounds, the second misses, the third kills.
	fire["shots"] = [true, false, true]
	var fatal: Dictionary = hit.merged({"killed": true}, true)
	var fired_at: float = fx.now
	battle._play_fire(fire, [hit, fatal])
	var job: Dictionary = s.get_meta("cut_job", {})
	var line: Array = s.get_meta("lance_line", [])
	_check(s.get_meta("lethal_precut", "") == "cut" and s.get_meta("lethal_precut_at", -1.0) == fired_at and s.has_meta("cut_task")
		and not is_same(job, first) and job.get("lance_cut", false) and job.get("death_priority", false) and not s.dead,
		"the killing lance volley starts its own urgent cut while the target still lives")
	_check(is_same(s.get_meta("cut_stale_fallback", {}), first), "it keeps the finished cut as the last resort")
	# The killer is the last beam, then the first: the cut follows that one, whatever the others did.
	var hull_inverse: Transform3D = s.xf().affine_inverse()
	var centres: Vector3 = (hull_inverse.basis * (battle._pos("mark") + Vector3(0, 1.2, 0) - battle._pos("gun") - Vector3(0, 1.6, 0))).normalized()
	var off_centre := 0.0
	for killer: int in [2, 0]:
		if killer == 0:
			battle._play_fire(fire, [fatal, hit])
			line = s.get_meta("lance_line", [])
		var beams: Array[Vector3] = []
		for i in 3:
			beams.append((hull_inverse.basis * ((fx.last_volley["points"][i] as Vector3) - (fx.last_volley["muzzles"][i]["p"] as Vector3))).normalized())
		off_centre = maxf(off_centre, rad_to_deg(beams[killer].angle_to(centres)))
		_check((line[1] as Vector3).is_equal_approx(beams[killer]) and not beams[killer].is_equal_approx(beams[2 - killer])
			and (line[0] as Vector3).is_equal_approx(hull_inverse * (fx.last_volley["points"][killer] as Vector3)),
			"beam %d kills, and the cut runs from its muzzle to its hit (%.2f degrees off)" % [killer + 1, rad_to_deg((line[1] as Vector3).angle_to(beams[killer]))])
	_check(off_centre > 3.0, "one of them leaves its gun well off the line between the ships (%.1f degrees)" % off_centre)
	battle._view_cause = {"mark": "ram_prow"}
	_check(battle.view_cause_peek("big", "mark") == "ram" and battle._view_cause.has("mark") and battle.view_cause_peek("blast", "mark") == "blast",
		"looking a death's cause up ahead of time leaves its mark for the death")
	battle._gen += 1   # the two volleys' own waits end here
	_nap(false)
	while fx.now < fired_at + DEATH.LETHAL_PRECUT_S - 0.1:
		fx.step(1.0 / 60.0)
		await process_frame
	_check(s.has_meta("lethal_precut") and s.has_meta("lance_line"), "the mark holds for the length of a volley")
	while fx.now < fired_at + DEATH.LETHAL_PRECUT_S + 0.1:
		fx.step(1.0 / 60.0)
		await process_frame
	_nap(true)
	var left := LETHAL_METAS.filter(func(key: String) -> bool: return s.has_meta(key))
	_check(left.is_empty() and not fx.dstate.has("lethal_precuts") and not s.dead, "a target alive after %.0f s keeps none of it (%s left)" % [DEATH.LETHAL_PRECUT_S, str(left)])
	_check(is_same(s.get_meta("cut_job", {}), first) and not first.has("death_priority"), "and it has its ordinary finished cut back")
	# An earlier hit on the far flank does not move the bite: it opens where the killing lance goes in, on either side.
	var opened: Array[float] = []
	for side: float in [-1.0, 1.0]:
		fx.discard_ship_cut(s)
		s.set_meta("last_hit", [s.hull.c - Vector3(0.0, 0.0, side * 2.0), Vector3(0.0, 0.0, side), fx.now])
		fx.prestart_lethal_cut("mark", "cut", s.hull.c + Vector3(1.0, 0.0, side * 2.0), Vector3(0.0, 0.0, -side))
		var torn: Dictionary = s.get_meta("cut_job", {})
		opened.append(signf((torn["plan"]["bite"]["out"] as Vector3).z))
	_check(opened == [-1.0, 1.0], "the bite opens on the side the lance hits, not where an older shot landed (%s)" % str(opened))
	# The foreseen kill comes true: the death uses the cut the shot started, and makes no second one.
	var ahead: Dictionary = s.get_meta("cut_job", {})
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	fx.death("mark", "cut")
	_check(is_same(s.get_meta("cut_job", {}), ahead) and ahead.get("lance_cut", false) and s.has_meta("lance_line") and not s.has_meta("lethal_precut")
		and not s.has_meta("lethal_lance_prestarted"), "the death takes the prestarted lance cut as it is")
	# A blast kill on a ship whose cut is ready only marks it.
	var ready = _battle_ship(battle, "ready", "sunward", "Cruiser", false)
	var ready_job: Dictionary = await _built_cut(fx, ready)
	fx.prestart_lethal_cut("ready", "blast")
	_check(is_same(ready.get_meta("cut_job", {}), ready_job) and not ready.has_meta("cut_task") and not ready.has_meta("lance_line"),
		"a blast kill takes the finished cut and starts nothing new")
	battle.free()
	await process_frame


# 13. No kill camera on a hull with nothing cut yet.
func _cold_kill_camera() -> void:
	var battle := _battle_fixture()
	battle.kill_cam = true
	var fx = battle.gfx
	var s = _battle_ship(battle, "cold", "sunward", "Cruiser", false)
	_check(not s.has_meta("cut_job") and not s.has_meta("cut_task") and not fx.kill_cut_ready("cold"), "a cruiser with no cut started is not ready for a kill camera")
	_check(not battle._open_kill_cut({"unit": "cold"}) and battle.kill_cut_skipped_cold == 1 and battle.cine_saved.is_empty() and battle.kill_hold_until < 0.0,
		"its kill camera is skipped and counted (%d)" % battle.kill_cut_skipped_cold)
	DEATH.precompute(fx, s)
	_check(fx.kill_cut_ready("cold"), "a cut on its worker is enough")
	var task: int = s._dmg_task
	s._dmg_task = 0   # a hull rebuild still running
	_check(not fx.kill_cut_ready("cold"), "not while the hull is being rebuilt with nothing finished to fall back on")
	s._dmg_task = task
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	fx.finish_death_pieces_now(s, s.get_meta("cut_job", {}))
	s._dmg_task = 0
	_check(fx.kill_cut_ready("cold"), "a finished cut is a fallback, rebuild or not")
	s._dmg_task = task
	_battle_ship(battle, "spore", "chorus", "Cruiser", false)
	_battle_ship(battle, "small", "sunward", "Frigate", false)
	_check(fx.kill_cut_ready("spore") and fx.kill_cut_ready("small") and fx.kill_cut_ready("nobody"), "a Chorus hull, a small hull and an unknown ship never hold the camera back")
	_check(battle._open_kill_cut({"unit": "cold"}) and battle.kill_cut_skipped_cold == 1 and not battle.cine_saved.is_empty(), "with its cut ready the same cruiser gets its kill camera")
	battle.ended = true
	battle.kill_hold_until = battle.game_t + 1.0
	_check(battle._kill_cut_holding(), "the battle ending does not cut a kill hold short")
	battle.quitting = true
	_check(not battle._kill_cut_holding(), "leaving the battle does")
	battle.free()
	await process_frame


func _end_fixture() -> Node:
	var battle := _battle_fixture()
	battle.hud.free()
	battle.hud = EndHud.new()
	battle.add_child(battle.hud)
	battle.sfx = QuietSound.new()
	battle.add_child(battle.sfx)
	battle.api = EndApi.new()
	battle.V = {"round": 3, "units": []}
	return battle


# Let the battle's own end run out as a left battle, so no timer wakes in a freed one.
func _leave(battles: Array[Node]) -> void:
	await create_timer(1.3).timeout
	for battle in battles:
		battle.free()
	await process_frame


func _click() -> InputEventMouseButton:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	return click


# 14. The victory banner waits for the last flagship to break up. A click brings it at once, and a hull that never breaks
# cannot hold it past the cap. No effects, no wait.
func _final_death_hold() -> void:
	var left: Array[Node] = []
	for mode: String in ["break", "click", "stuck"]:
		var battle := _end_fixture()
		var fx = battle.gfx
		var s = _battle_ship(battle, "last", "hullbreakers", "Cruiser", true)
		await _built_cut(fx, s)
		battle._start_death({"unit": "last"}, {}, true)
		var core_at: float = fx.death_core_at("last")
		while fx.now < float(s.get_meta("death_split", 0.0)) - 0.1:
			fx.step(1.0 / 60.0)
		battle._end_flow()
		var limit := Time.get_ticks_msec() + 20000
		while not battle._final_visual_hold and battle.hud.banners.is_empty() and Time.get_ticks_msec() < limit:
			await process_frame
		var held_from := Time.get_ticks_msec()
		for i in 5:
			await process_frame
		_check(battle._final_visual_hold and battle.hud.banners.is_empty() and s.death_core_pending and battle._final_death_visual_pending(),
			"the flagship is still whole, so the victory banner waits")
		if mode == "click":
			battle._unhandled_input(_click())
			for i in 3:
				await process_frame
			_check(battle.hud.banners == ["Victory"] and s.death_core_pending, "a click brings the banner at once (%s)" % str(battle.hud.banners))
		elif mode == "stuck":
			while battle.hud.banners.is_empty() and Time.get_ticks_msec() < limit:
				await process_frame
			var held_ms := Time.get_ticks_msec() - held_from
			_check(battle.hud.banners == ["Victory"] and s.death_core_pending and held_ms >= BATTLE.FINAL_DEATH_VISUAL_WAIT_MS - 100,
				"a hull that never breaks holds the banner for %d ms and no longer (cap %d)" % [held_ms, BATTLE.FINAL_DEATH_VISUAL_WAIT_MS])
		else:
			paused = true   # the cap counts real time only while the game runs, so a busy PC cannot end this hold early
			while battle.hud.banners.is_empty() and Time.get_ticks_msec() < limit:
				fx.step(1.0 / 30.0)
				await process_frame
			paused = false
			core_at = fx.death_core_at("last")
			_check(battle.hud.banners == ["Victory"] and s.has_meta("death_hidden") and not s.death_core_pending
				and fx.now - core_at >= BATTLE.FINAL_CAPITAL_SETTLE_S and fx.now - core_at < BATTLE.FINAL_CAPITAL_SETTLE_S + 0.2,
				"the banner comes %.2f s after the flagship's core (wanted %.2f)" % [fx.now - core_at, BATTLE.FINAL_CAPITAL_SETTLE_S])
		battle._gen += 1
		left.append(battle)
	var bare := _end_fixture()
	bare.gfx.free()
	bare.gfx = null
	bare._end_flow()
	var held := false
	var until := Time.get_ticks_msec() + 5000
	while bare.hud.banners.is_empty() and Time.get_ticks_msec() < until:
		held = held or bare._final_visual_hold
		await process_frame
	_check(bare.hud.banners == ["Victory"] and not held, "with no effects the banner does not wait at all")
	bare._final_visual_hold = true
	bare._unhandled_input(_click())
	_check(not bare._final_visual_hold, "and a click there only ends a wait")
	bare._gen += 1
	left.append(bare)
	await _leave(left)


# 15. With an older finished cut in hand, the hull breaks when its tell ends. It used to hold for the cold-cut wall.
func _stale_due() -> void:
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "D", "hullbreakers", "Cruiser", 0.76)
	var s = fx.ship("D")
	var older: Dictionary = await _built_cut(fx, s)
	# the killing hit changed the hull, and the cut of the new shape never comes back from its worker
	s.damage_revision += 1
	s.set_meta("cut_prev", older)
	s.set_meta("cut_job", {"damage_revision": s.damage_revision, "built": false, "cause": "cut", "out": null, "plan": older["plan"], "seeds": older["seeds"]})
	var gate := Semaphore.new()
	var tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	s.set_meta("cut_task", tid)
	s.remove_meta("cut_work")
	var killed_at: float = fx.now
	var deadline: float = killed_at + fx.death("D", "blast")   # fx.death returns the planned length of the tell
	var early := false
	while not s.has_meta("death_hidden") and fx.now < deadline + 1.0:
		early = early or fx.now >= deadline + 0.1
		fx.step(1.0 / 60.0)
		await process_frame
	_check(s.has_meta("death_hidden") and not early and fx.now >= deadline and not WorkerThreadPool.is_task_completed(tid),
		"a hull with a finished older cut breaks as its tell ends, %.3f s after the deadline, with the new cut still missing" % (fx.now - deadline))
	_check(str(s.get_meta("death_split_route", "none")) == "cut" and fx.wreck_pieces("D") >= 2, "and it breaks into that cut's %d real pieces" % fx.wreck_pieces("D"))
	gate.post()
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	world.queue_free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall

# A cut whose worker is done and whose pieces still wait in the upload queue.
func _uploading_cut(fx, s) -> Dictionary:
	DEATH.precompute(fx, s)
	await _cut_lands(fx, s)
	return s.get_meta("cut_job", {})


func _queued(fx, job: Dictionary) -> bool:
	return fx._piece_builds.any(func(entry: Array) -> bool: return is_same(entry[1], job))


# A hull rebuild that never comes back until _free_rebuild.
func _stick_rebuild(s) -> Semaphore:
	var gate := Semaphore.new()
	s._dmg_job = {"work": BREACH.RebuildWork.new()}
	s._dmg_task = WorkerThreadPool.add_task(func() -> void: gate.wait(), true)   # off the lane the cuts use
	return gate


func _free_rebuild(s, gate: Semaphore) -> void:
	gate.post()
	WorkerThreadPool.wait_for_task_completion(s._dmg_task)
	s._dmg_task = -1
	s._dmg_job = {}


func _breaks_on_time(fx, s, deadline: float) -> void:
	while not s.has_meta("death_hidden") and fx.now < deadline + 1.0:
		fx.step(1.0 / 60.0)
		await process_frame
	_check(s.has_meta("death_hidden") and fx.now < deadline + 0.1 and s.damage_pending() and fx.wreck_pieces(s.id) >= 2,
		"so the hull breaks %.3f s after its tell ends, into %d real pieces, with the rebuild still stuck" % [fx.now - deadline, fx.wreck_pieces(s.id)])


# 17. The ship dies with a finished older cut, a newer one still uploading and a hull rebuild that never comes back. The kill
# was foreseen as its shot left, or not.
func _stuck_rebuild(foreseen: bool) -> void:
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "R", "hullbreakers", "Cruiser", 0.76)
	var s = fx.ship("R")
	var older: Dictionary = await _built_cut(fx, s)
	s.set_meta("cut_prev", older)
	s.remove_meta("cut_job")
	s.damage_revision += 1
	var newer: Dictionary = await _uploading_cut(fx, s)
	var gate := _stick_rebuild(s)
	if foreseen:
		fx.prestart_lethal_cut("R", "cut", Vector3(1.0, 0.0, 2.0), Vector3(0.0, 0.0, -1.0))
		_check(is_same(s.get_meta("cut_stale_fallback", {}), older), "the killing shot sets the finished cut aside before the rebuild can replace it")
	_check(is_same(s.get_meta("cut_job", {}), newer) and newer.get("out") is Array and not newer.get("built", false) and fx.kill_cut_ready("R"),
		"with a finished older cut the kill camera may open on a hull still being rebuilt")
	var deadline: float = fx.now + fx.death("R", "cut")
	_check(is_same(s.get_meta("cut_stale_fallback", {}), older), "the cut still uploading does not push the finished one out")
	await _breaks_on_time(fx, s, deadline)
	_free_rebuild(s, gate)
	world.queue_free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall


# 18. The foreseen lance kill never came, and its cut was half uploaded when its 4 s ran out.
func _expired_upload() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "E", "hullbreakers", "Cruiser", 0.76)
	_ship(world, fx, "other", "sunward", "Cruiser", 0.76)
	var s = fx.ship("E")
	var first: Dictionary = await _built_cut(fx, s)
	var waiting: Dictionary = await _uploading_cut(fx, fx.ship("other"))
	fx.prestart_lethal_cut("E", "cut", Vector3(1.0, 0.0, 2.0), Vector3(0.0, 0.0, -1.0))
	var lance: Dictionary = s.get_meta("cut_job", {})
	await _cut_lands(fx, s)
	DEATH.build_pieces(fx, s, lance, 0)   # one slice of the upload
	_check(lance.get("lance_cut", false) and not lance.get("built", false) and (lance.has("upload_surface") or not (lance["meshes"] as Array).is_empty())
		and is_same(fx._piece_builds[0][1], lance) and fx._dying_pieces_first(), "setup: the foreseen cut is half uploaded, first in the queue")
	s.set_meta("lethal_precut_at", fx.now - DEATH.LETHAL_PRECUT_S)
	DEATH._update_lethal(fx)   # not a whole step, which could finish the upload first
	_check(not _queued(fx, lance) and not (s.get_meta("cut_job", {}) as Dictionary).has("death_priority") and not fx._dying_pieces_first(),
		"once the kill has not come, its cut leaves the upload queue and nothing there is urgent")
	_check(is_same(s.get_meta("cut_job", {}), first) and _queued(fx, waiting) and not s.dead,
		"the ship has its ordinary cut back, and another ship's upload keeps its place")
	# A lance was foreseen and its cut finished, then a blast was foreseen instead. Neither came.
	fx.prestart_lethal_cut("E", "cut", Vector3(1.0, 0.0, 2.0), Vector3(0.0, 0.0, -1.0))
	await _cut_lands(fx, s)
	fx.finish_death_pieces_now(s, s.get_meta("cut_job", {}))
	fx.prestart_lethal_cut("E", "blast")
	s.set_meta("lethal_precut_at", fx.now - DEATH.LETHAL_PRECUT_S)
	DEATH._update_lethal(fx)
	_check(is_same(s.get_meta("cut_job", {}), first) and not s.has_meta("cut_task"), "a finished lance cut in between does not cost it that cut")
	world.queue_free()
	await process_frame


# 19. The shot that kills also wounds the hull, so its early cut no longer fits, and a section blows out on the far side
# before the death. The hull must still break exactly as it does with no blowout.
func _line_kept() -> void:
	var seen: Array[Dictionary] = []
	for blowout: bool in [false, true]:
		var world := Node3D.new()
		root.add_child(world)
		var fx = _fx(world)
		_ship(world, fx, "L", "hullbreakers", "Cruiser", 0.76)
		var s = fx.ship("L")
		await _built_cut(fx, s)
		var contact: Vector3 = s.hull.c + Vector3(3.5, 0.0, 2.0)
		fx.prestart_lethal_cut("L", "cut", contact, Vector3(-0.2, 0.0, -1.0))
		var early: Dictionary = s.get_meta("cut_job", {})
		await _cut_lands(fx, s)
		s.damage_revision += 1
		if blowout:
			s.hit_react(fx, SHIP.SECTION_BREAK_IMPULSE, s.hull.c - Vector3(3.5, 0.0, 2.0), Vector3(0.0, 0.0, 1.0), "hull")
		fx.death("L", "cut")
		var job: Dictionary = s.get_meta("cut_job", {})
		var plan: Dictionary = job.get("plan", {})
		var line: Array = s.get_meta("lance_line", [])
		var first := DEATH._first_crack(s, plan)
		var breaks: Array = plan["breaks"]
		var nearest := true
		for b: Dictionary in breaks:
			nearest = nearest and DEATH._joint_gap(breaks[first], contact) <= DEATH._joint_gap(b, contact)
		_check(not is_same(job, early) and job.get("lance_cut", false) and (line[0] as Vector3).is_equal_approx(contact) and nearest
			and (plan["bite"]["out"] as Vector3).z > 0.0,
			"%s, the new cut keeps the killing beam: its joint cracks first and the bite is on its side (beam at %s)" % [
				"after a blowout on the far side" if blowout else "with no blowout", str(line[0])])
		_check((breaks[first]["n"] as Vector3).is_equal_approx(Vector3(1.0, 0.0, -0.2).normalized()), "and its break lies along that beam (%s)" % str(breaks[first]["n"]))
		seen.append({"plan": plan, "first": first, "breakup": s.get_meta("death_breakup", ""), "grow": s.get_meta("death_grow", [])})
		world.queue_free()
		await process_frame
	var changed := seen[0].keys().filter(func(key: String) -> bool: return seen[0][key] != seen[1][key])
	_check(changed.is_empty(), "the blowout changes nothing in how the hull tears (%s differ)" % str(changed))


# 20. The hull was hit again while a refresh was cutting, so another refresh is due the moment that cut comes in. A kill
# foreseen just then pushes the unfinished cut over the finished one.
func _due_refresh(dies: bool) -> void:
	var keep_wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "D", "hullbreakers", "Cruiser", 0.76)
	var s = fx.ship("D")
	var older: Dictionary = await _built_cut(fx, s)
	s.set_meta("cut_prev", older)
	s.remove_meta("cut_job")
	s.damage_revision += 1
	DEATH.precompute(fx, s)
	var newer: Dictionary = s.get_meta("cut_job", {})
	while not WorkerThreadPool.is_task_completed(int(s.get_meta("cut_task", -1))):
		await process_frame
	s.damage_revision += 1
	s._cut_stale = true
	s._cut_t = -INF
	fx.prestart_lethal_cut("D", "blast")   # no step from here on, so nothing in the queue uploads
	_check(is_same(s.get_meta("cut_prev", {}), newer) and not newer.get("built", false) and _queued(fx, newer) and not is_same(s.get_meta("cut_job", {}), newer),
		"setup: the due refresh put the unfinished cut where the finished one was")
	_check(is_same(s.get_meta("cut_stale_fallback", {}), older) and fx.kill_cut_ready("D"), "the finished cut is still there to break on")
	if dies:
		fx.death("D", "blast")
		_check(is_same(s.get_meta("cut_stale_fallback", {}), older), "and the death keeps it")
	else:
		s.set_meta("lethal_precut_at", fx.now - DEATH.LETHAL_PRECUT_S)
		DEATH._update_lethal(fx)
		_check(not _queued(fx, newer) and not fx._dying_pieces_first(), "if the kill never comes, the pushed cut stops uploading")
		_check(is_same(s.get_meta("cut_job", {}), older) and not s.has_meta("cut_prev") and not s.has_meta("cut_stale_fallback"),
			"and the ship has its finished cut back")
		var gate := _stick_rebuild(s)
		_check(fx.kill_cut_ready("D"), "so the camera takes the next kill, even while the hull is being rebuilt")
		fx.prestart_lethal_cut("D", "blast")
		await _breaks_on_time(fx, s, fx.now + fx.death("D", "blast"))
		_free_rebuild(s, gate)
	world.queue_free()
	await process_frame
	DEATH.cold_cut_wall = keep_wall


# 21. A box hull has no authored joints, so both of its breaks are added ones.
func _lance_plane() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "P", "hullbreakers", "Cruiser", 0.76)
	var s = fx.ship("P")
	var L: float = s.hull.L
	var half: float = s.hull.W * 0.5
	for turn: float in [0.0, 20.0, -20.0]:
		var want := Vector3(cos(deg_to_rad(turn)), 0.0, sin(deg_to_rad(turn)))
		s.set_meta("lance_line", [s.hull.c + Vector3(0.0, 0.0, half), Vector3(want.z, 0.0, -want.x), true])
		s.hull.machines.clear()
		var b := _beam_break(fx, s)
		_check((b["n"] as Vector3).is_equal_approx(want) and absf((b["n"] as Vector3).dot(b["side"])) < 1e-4,
			"a beam %d degrees off square cuts along itself, with its kink square to the cut (%s)" % [int(turn), str(b["n"])])
		_check(absf(float(b["waves"][0][2]) / L - 0.020) < 0.001 and absf(float(b["k"])) > 0.15 and absf(float(b["k"])) <= 0.22,
			"with the lance's own teeth and kink (teeth %.3f of the length, kink %.3f)" % [float(b["waves"][0][2]) / L, float(b["k"])])
		if turn == 0.0:
			continue
		# A gun close to that joint, as wide as the hull: the cut turns toward the beam only as far as the gun allows.
		var x: float = (b["at"] as Vector3).x
		var gun := _wide_gun(s, x + L * 0.080)
		s.hull.machines.append({"name": "gun", "kind": "gun", "box": gun})
		var near := _beam_break(fx, s)
		var yaw := rad_to_deg(atan2((near["n"] as Vector3).z, (near["n"] as Vector3).x))
		_check(is_equal_approx((near["at"] as Vector3).x, x) and signf(yaw) == signf(turn) and absf(yaw) >= DEATH.SYNTH_YAW - 0.01 and absf(yaw) < absf(turn),
			"beside a gun it turns only %.1f degrees" % yaw)
		var clear := _least_f(near, gun)
		_check(clear > 0.0, "and the tear clears the gun by %.4f of the length across the whole hull" % (clear / L))
	# The same for 200 seeds each, with a gun beside both joints: every seed draws its own teeth and kinks.
	for case: Array in [[0.075, 20.0, 11.0], [0.10, 34.0, 20.0]]:
		var crossed := 0
		var kinked := 0
		var clear := INF
		var least := INF
		for i in 200:
			var turn := deg_to_rad(float(case[1])) * (1.0 if i % 2 == 0 else -1.0)
			s.set_meta("lance_line", [s.hull.c + Vector3(0.0, 0.0, half), Vector3(sin(turn), 0.0, -cos(turn)), true])
			s.hull.machines.clear()
			var xs := _tears(fx, s, i).map(func(t: Dictionary) -> float: return (t["at"] as Vector3).x)
			for x: float in xs:
				s.hull.machines.append({"name": "gun", "kind": "gun", "box": _wide_gun(s, x + L * float(case[0]))})
			var plan := _plan(fx, s, i)
			var tears: Array = plan["breaks"]
			var b: Dictionary = tears[int(plan["bite_break"])]
			var f := _least_of(tears, s.hull.machines)
			crossed += int(f <= 0.0 or tears.size() != 2 or tears.map(func(t: Dictionary) -> float: return (t["at"] as Vector3).x) != xs)
			kinked += int(absf(float(b["k"])) > 0.1)
			clear = minf(clear, f)
			least = minf(least, rad_to_deg(absf(atan2((b["n"] as Vector3).z, (b["n"] as Vector3).x))))
		_check(crossed == 0, "a gun %.3f of the length off, a beam %d degrees off square: %d of 200 seeds cross it (closest %.4f of the length)" % [case[0], int(case[1]), crossed, clear / L])
		_check(least >= float(case[2]) and kinked > 0, "and the cut still turns %.1f degrees or more, %d of them well kinked" % [least, kinked])
	# The whole box stays on one side, not its near face alone: a small gun out on the struck flank, on the ship's own layout.
	_ship(world, fx, "2", "hullbreakers", "Cruiser", 0.76)
	var flank = fx.ship("2")
	flank.hull.authored = true
	flank.hull.machines.append({"name": "gun", "kind": "gun", "box": AABB(Vector3(0.38856, -1.0, 1.5), Vector3(0.6, 2.0, 0.5))})
	flank.set_meta("lance_line", [Vector3(0.0, 0.0, 2.0), Vector3(-sin(deg_to_rad(20.0)), 0.0, -cos(deg_to_rad(20.0))), true])
	var plan: Dictionary = DEATH._cut_layout(fx, flank, "cut")["plan"]
	var tear: Dictionary = plan["breaks"][int(plan["bite_break"])]
	var ends: Array[float] = []
	for x: float in [0.39856, 0.97856]:
		ends.append(DEATH.PLAN._break_f(tear, Vector3(x, -0.396, 1.99)))
	_check(ends[0] * ends[1] > 0.0 and _least_f(tear, flank.hull.machines[0]["box"]) > 0.0,
		"a gun on the struck flank stays on one side of the tear, front to back (%.5f and %.5f)" % ends)
	# The other joint can open too, and it has its own gun to miss. It is not turned to the beam.
	_ship(world, fx, "7", "hullbreakers", "Cruiser", 0.76)
	var pair = fx.ship("7")
	pair.hull.authored = true
	pair.hull.machines.append({"name": "gun", "kind": "gun", "box": AABB(Vector3(-1.50384, -1.0, -2.0), Vector3(0.6, 2.0, 0.5))})
	pair.set_meta("lance_line", [Vector3(0.0, 0.0, 2.0), Vector3(0.0, 0.0, -1.0), true])
	var both: Dictionary = DEATH._cut_layout(fx, pair, "cut")["plan"]
	var other: Dictionary = both["breaks"][1 - int(both["bite_break"])]
	ends.clear()
	for x: float in [-1.49384, -0.91384]:
		ends.append(DEATH.PLAN._break_f(other, Vector3(x, -0.3, -1.99)))
	_check((both["breaks"] as Array).size() == 2 and ends[0] * ends[1] > 0.0 and _least_of(both["breaks"], pair.hull.machines) > 0.0,
		"a gun beside the other joint stays on one side of its tear as well (%.5f and %.5f)" % ends)
	_check(is_equal_approx(rad_to_deg(absf(atan2((other["n"] as Vector3).z, (other["n"] as Vector3).x))), DEATH.SYNTH_YAW)
		and absf((other["n"] as Vector3).dot(other["side"])) < 1e-4, "that joint keeps its own small turn, with its kink square to it")
	# No beam at all: an ordinary death opens the same added joints.
	s.remove_meta("lance_line")
	var entered := 0
	for i in 200:
		s.hull.machines.clear()
		for t: Dictionary in _tears(fx, s, i):
			s.hull.machines.append({"name": "gun", "kind": "gun", "box": _wide_gun(s, (t["at"] as Vector3).x + L * 0.066)})
		entered += int(_least_of(_tears(fx, s, i), s.hull.machines) <= 0.0)
	_check(entered == 0, "with no beam, %d of 200 seeds tear into a gun beside either joint" % entered)
	# A gun changes the tears beside it and nothing drawn after them: the bite keeps its own rim.
	for beam: bool in [false, true]:
		var moved := 0
		for i in 20:
			if beam:
				s.set_meta("lance_line", [s.hull.c + Vector3(0.0, 0.0, half), Vector3(0.0, 0.0, -1.0), true])
			s.hull.machines.clear()
			var bare := _plan(fx, s, i)
			s.hull.machines.append({"name": "gun", "kind": "gun", "box": _wide_gun(s, (bare["breaks"][0]["at"] as Vector3).x + L * 0.066)})
			moved += int(_plan(fx, s, i)["bite"]["waves"] != bare["bite"]["waves"])
		_check(moved == 0, "%s, a gun beside a joint moves the bite's rim on %d of 20 seeds" % ["with a beam" if beam else "with no beam", moved])
	s.remove_meta("lance_line")
	# An authored joint has its own line to keep, so only the lance's teeth give way to a gun close beside it.
	var path := PackedVector2Array([Vector2(1.0, -half), Vector2(1.0, -0.5), Vector2(1.5, 0.0), Vector2(1.0, 0.5), Vector2(1.0, half)])
	var teeth: Array[float] = []
	for off: float in [0.060, 0.015]:
		s.hull.authored = true
		s.hull.seams = [{"at": Vector3(1.0, 0.0, 0.0), "n": Vector3.RIGHT, "path": path}]
		s.hull.machines = [{"name": "gun", "kind": "gun", "box": AABB(Vector3(1.0 + L * off, -1.0, 0.6), Vector3(0.6, 2.0, 0.8))},
			{"name": "gun", "kind": "gun", "box": AABB(Vector3(1.0 - L * off - 0.3, -1.0, -0.2), Vector3(0.3, 2.0, 0.4))}]
		s.set_meta("lance_line", [Vector3(1.0, 0.0, half), Vector3(0.0, 0.0, -1.0), true])
		var crossed := 0
		for i in 100:
			var on_seam := _beam_break(fx, s, i)
			crossed += int(not on_seam.has("path") or _least_of([on_seam], s.hull.machines) <= 0.0)
			teeth.append(float(on_seam["waves"][0][2]) / L)
		_check(crossed == 0, "a lance on an authored joint, with guns %.3f of the length off: %d of 100 seeds cross one" % [off, crossed])
	_check(is_equal_approx(teeth[0], 0.016) and teeth[-1] > 0.005 and teeth[-1] < 0.016, "it keeps its whole teeth where they fit (%.4f of the length), and shorter ones by the gun (%.4f)" % [teeth[0], teeth[-1]])
	# What the clearance counts on: the teeth never reach past WAVE_PEAK of their first wave.
	var peak := 0.0
	for w: Array in tear["waves"]:
		peak += float(w[2])
	_check(is_equal_approx(peak, float(tear["waves"][0][2]) * DEATH.WAVE_PEAK), "the teeth reach %.4f of their first wave at most" % (peak / float(tear["waves"][0][2])))
	world.queue_free()


# A gun as wide as the hull, its near face at x.
func _wide_gun(s, x: float) -> AABB:
	return AABB(Vector3(x, -1.0, s.hull.c.z - s.hull.W * 0.5), Vector3(s.hull.L * 0.05, 2.0, s.hull.W))


# How far a tear stays from a box, on the side the box's middle is on: 0 or less where it enters.
func _least_f(b: Dictionary, box: AABB) -> float:
	var way := 1.0 if box.get_center().x > DEATH.PLAN._break_x(b, box.get_center().z) else -1.0
	var least := INF
	for x: float in [box.position.x, box.end.x]:
		for y: float in [box.position.y, box.end.y]:
			for i in 17:
				least = minf(least, way * DEATH.PLAN._break_f(b, Vector3(x, y, lerpf(box.position.z, box.end.z, i / 16.0))))
	return least


func _least_of(tears: Array, machines: Array) -> float:
	var least := INF
	for t: Dictionary in tears:
		for m: Dictionary in machines:
			least = minf(least, _least_f(t, m["box"]))
	return least


func _plan(fx, s, draw: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = draw
	return DEATH.fracture_plan(fx, s, rng)


func _tears(fx, s, draw: int) -> Array:
	return _plan(fx, s, draw)["breaks"]


func _beam_break(fx, s, draw := 7) -> Dictionary:
	var plan := _plan(fx, s, draw)
	return plan["breaks"][int(plan["bite_break"])]


# 22. Two living ships were to die of blasts that never came. One cut was still on its worker, the other was uploading
# ahead of a ship that really is dying, while a third hull is being rebuilt.
func _expired_blast() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	for id: String in ["worker", "upload", "dying", "hurt"]:
		_ship(world, fx, id, "hullbreakers", "Cruiser", 0.76)
	var w = fx.ship("worker")
	var older: Dictionary = await _built_cut(fx, w)
	w.set_meta("cut_prev", older)
	w.damage_revision += 1
	var u = fx.ship("upload")
	var finished: Dictionary = await _built_cut(fx, u)
	u.set_meta("cut_prev", finished)
	u.remove_meta("cut_job")
	u.damage_revision += 1
	var half: Dictionary = await _uploading_cut(fx, u)
	var real: Dictionary = await _uploading_cut(fx, fx.ship("dying"))
	# Held last: a hosted runner has no second lane for another cut.
	var gate := Semaphore.new()
	var tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	var held := DEATH.CutWork.new()
	w.set_meta("cut_job", {"damage_revision": w.damage_revision, "built": false, "out": null, "plan": older["plan"], "seeds": older["seeds"]})
	w.set_meta("cut_work", held)
	w.set_meta("cut_task", tid)
	fx.prestart_lethal_cut("worker", "blast")
	_check(held.dying() and int(w.get_meta("cut_task", -1)) == tid, "setup: the shot hurries the cut on its worker")
	fx.death("dying", "blast")
	fx.prestart_lethal_cut("upload", "blast")
	_check(is_same(fx._piece_builds[0][1], half) and is_same(fx._piece_builds[1][1], real), "setup: the foreseen cut uploads ahead of the dying ship's")
	for s in [w, u]:
		s.set_meta("lethal_precut_at", fx.now - DEATH.LETHAL_PRECUT_S)
	DEATH._update_lethal(fx)
	var now_on: Variant = w.get_meta("cut_work") if w.has_meta("cut_work") else null
	_check(held.meshes_dropped() and not is_same(now_on, held) and (now_on == null or not now_on.dying()) and int(w.get_meta("cut_task", -1)) != tid,
		"the ship that lived gives that worker up, and no urgent one works for it")
	_check(is_same(DEATH._spare_cut(w), older) and is_same(DEATH._spare_cut(u), finished) and not older.has("death_priority") and not finished.has("death_priority"),
		"both still have their finished cuts to break on")
	var rebuild := _stick_rebuild(fx.ship("hurt"))
	fx.pace = 1
	var holds: int = fx.spec_piece_holds
	_check(not _queued(fx, half) and fx._dying_pieces_first() and fx.breach_busy(), "the dying ship's upload is first now, with a hull being rebuilt elsewhere")
	for i in 40:
		if real.get("built", false):
			break
		fx._build_death_pieces()
	_check(real.get("built", false) and fx.spec_piece_holds == holds, "and it goes through without waiting for that rebuild")
	fx.pace = -1
	gate.post()
	_free_rebuild(fx.ship("hurt"), rebuild)
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	world.queue_free()
	await process_frame


const BEAM_A := [Vector3(1.0, 0.0, 2.0), Vector3(0.0, 0.0, -1.0)]
const BEAM_B := [Vector3(-1.0, 0.0, -2.0), Vector3(-0.3, 0.0, 1.0)]


# A cruiser with its own finished cut, in a stage of its own: the same id in two stages breaks the same way.
func _target(own_cut := true) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "B", "hullbreakers", "Cruiser", 0.76)
	var s = fx.ship("B")
	if own_cut:
		await _built_cut(fx, s)
	return [world, fx, s]


func _foresee(fx, s, beam: Array, lands := true) -> Dictionary:
	fx.prestart_lethal_cut(s.id, "cut", s.hull.c + (beam[0] as Vector3), beam[1])
	var job: Dictionary = s.get_meta("cut_job", {})
	if lands:
		await _cut_lands(fx, s)
		fx.finish_death_pieces_now(s, job)
	return job


# The bite's side and the plane of the tear it sits on.
func _torn(plan: Dictionary) -> Array:
	return [snappedf((plan["bite"]["out"] as Vector3).z, 0.001), ((plan["breaks"][int(plan["bite_break"])]["n"]) as Vector3).snappedf(0.001)]


func _held(s, job: Dictionary) -> Array:
	return ["cut_job", "cut_prev", "cut_stale_fallback"].filter(func(key: String) -> bool: return s.has_meta(key) and is_same(s.get_meta(key), job))


# 23. A second lance is foreseen from the far side and at another angle, with the first one's cut finished. It kills.
func _other_beam_kills() -> void:
	var fresh: Array = await _target()
	await _foresee(fresh[1], fresh[2], BEAM_B)
	fresh[1].death("B", "cut")
	var want: Dictionary = fresh[2].get_meta("cut_job", {})["plan"]
	for rebuild: bool in [false, true]:
		var stage: Array = await _target()
		var fx = stage[1]
		var s = stage[2]
		var first: Dictionary = await _foresee(fx, s, BEAM_A)
		var again: Dictionary = await _foresee(fx, s, BEAM_A)
		_check(is_same(first, again) and first.get("built", false) and _torn(first["plan"])[0] > 0.0, "the same beam foreseen twice keeps its one cut")
		var gate: Semaphore = null
		if rebuild:
			gate = _stick_rebuild(s)   # the hull is being rebuilt as the second lance leaves its gun
		await _foresee(fx, s, BEAM_B, not rebuild)
		_check(_held(s, first).is_empty(), "a lance foreseen along another beam gives the first one's cut up")
		if rebuild:
			_free_rebuild(s, gate)
		fx.death("B", "cut")
		var plan: Dictionary = (s.get_meta("cut_job", {}) as Dictionary).get("plan", {})
		_check(plan == want and _torn(plan)[0] < 0.0 and ((_torn(plan)[1] as Vector3) - Vector3(0.958, 0.0, 0.287)).length() < 0.002 and _held(s, first).is_empty(),
			"%sthe ship breaks along the beam that kills it (bite %.3f, plane %s)" % ["after a rebuild " if rebuild else "", _torn(plan)[0], str(_torn(plan)[1])])
		stage[0].queue_free()
	fresh[0].queue_free()
	await process_frame


# A lance is foreseen and a blast kills. The ship breaks as one nobody foresaw anything for.
func _other_kind_kills() -> void:
	var plain: Array = await _target()
	plain[1].death("B", "blast")
	var want: Dictionary = plain[2].get_meta("cut_job", {})["plan"]
	for case: Array in [["finished", true, true], ["still on its worker", true, false], ["finished, and no other cut", false, true]]:
		var stage: Array = await _target(case[1])
		var fx = stage[1]
		var s = stage[2]
		var own: Dictionary = s.get_meta("cut_job", {})
		var lance: Dictionary = await _foresee(fx, s, BEAM_A, case[2])
		_check(_torn(lance["plan"])[0] == -_torn(want)[0] and _torn(lance["plan"])[1] != _torn(want)[1], "setup: the lance would open its other side, on another plane")
		var deadline: float = fx.now + fx.death("B", "blast")
		var job: Dictionary = s.get_meta("cut_job", {})
		_check(not job.get("lance_cut", false) and job["plan"] == want and _held(s, lance).is_empty() and not s.has_meta("lance_line"),
			"with the lance's cut %s, a blast breaks it as a blast (bite %.3f, plane %s)" % [case[0], _torn(job["plan"])[0], str(_torn(job["plan"])[1])])
		if case[1]:
			_check(is_same(job, own) and not s.has_meta("cut_task"), "on the finished cut it already had, with no new one")
			while not s.has_meta("death_hidden") and fx.now < deadline + 1.0:
				fx.step(1.0 / 60.0)
				await process_frame
			_check(s.has_meta("death_hidden") and fx.now < deadline + 0.1 and fx.wreck_pieces("B") >= 2, "and on time, into %d pieces" % fx.wreck_pieces("B"))
		stage[0].queue_free()
	plain[1].prestart_lethal_cut("B", "blast")   # it is dead: nothing starts
	_ship(plain[0], plain[1], "C", "hullbreakers", "Cruiser", 0.76)
	plain[1].prestart_lethal_cut("C", "blast")
	_check(plain[1].dstate.has("lethal_precuts"), "setup: a ship is marked as the battle ends")
	plain[1].park_encounter()
	_check(not plain[1].dstate.has("lethal_precuts"), "the next battle starts with no ship marked")
	plain[0].queue_free()
	await process_frame


# 24. The first lance's finished cut takes the ordinary cut's place as the last resort, and is no use when a second lance kills.
func _spare_behind_beams() -> void:
	var stage: Array = await _target()
	var fx = stage[1]
	var s = stage[2]
	var own: Dictionary = s.get_meta("cut_job", {})
	fx.prestart_lethal_cut("B", "cut")
	_check(s.has_meta("lethal_precut") and is_same(s.get_meta("cut_job", {}), own) and not s.has_meta("cut_task") and not s.has_meta("lance_line"),
		"a lance whose hit is not known yet marks the ship and cuts nothing along a guess")
	var first: Dictionary = await _foresee(fx, s, BEAM_A)
	s.damage_revision += 1
	await _foresee(fx, s, BEAM_A, false)
	_check(is_same(s.get_meta("cut_stale_fallback", {}), first) and first.get("built", false), "setup: the first lance's cut is the last resort now")
	var gate := _stick_rebuild(s)
	await _foresee(fx, s, BEAM_B, false)
	_check(fx.kill_cut_ready("B") and is_same(DEATH._spare_cut(s), own) and own.get("built", false) and _held(s, first).is_empty(),
		"when another lance kills, the ship still has its ordinary finished cut, so the kill camera may open")
	await _breaks_on_time(fx, s, fx.now + fx.death("B", "cut"))
	_free_rebuild(s, gate)
	stage[0].queue_free()
	await process_frame


# 25. The rules' own playback. The lance spends itself on the last of the shield, and the short it causes does the killing.
func _short_kills() -> void:
	var api := API.new()
	_check(api.load_rules().is_empty(), "setup: the rules load")
	for case: Array in [[4, 4.0, 1.0], [1, 1.6, 0.0]]:
		api.new_battle_scenario("s1")
		var r = api.R
		var attacker: Dictionary = r.alive("player")[1]
		var victim: Dictionary = r.alive("enemy")[0]
		var tid: String = victim["id"]
		attacker.merge({"q": 2, "r": 6, "facing": 0, "crit": -100, "dmg": 1.0, "fx": {"arcShort": 4}}, true)
		victim.merge({"q": 5, "r": 6, "facing": 3, "hp": case[0], "armor": 0.6, "size": 0.76, "cls": "Cruiser", "ev": 0,
			"shMax": 1, "shp": 1, "cov": [1.0, 0.0, 0.0, 0.0], "route": [0, 0, 0, 0]}, true)
		r.syncShields(victim)
		r.B["terrain"].clear()
		var gun: Dictionary = r.mkWeapon("lance", "F", {})
		gun.merge({"pierce": 0, "armorPierce": 0, "r": 5, "opt": 3, "acc": 100, "dmg": case[1], "shots": 1, "fired": false, "cdLeft": 0, "off": 0}, true)
		attacker["weapons"] = [gun]
		var before := api.view()
		api.take_events()
		r.rng.rnd_seed(7919)
		r.fireWeapon(attacker, 0, victim)
		var events := api.take_events().filter(func(e: Dictionary) -> bool: return e.t in ["fire", "hit", "death", "shield_down", "section_down"])
		var hits := events.filter(func(e: Dictionary) -> bool: return e.t == "hit" and e.target == tid)
		var deaths := events.filter(func(e: Dictionary) -> bool: return e.t == "death" and e.unit == tid)
		_check(hits.size() == 2 and hits[0].hull == case[2] and hits[1].get("shield_short", false) and deaths.size() == 1
			and deaths[0].hit_stamp == hits[1].hit_stamp and deaths[0].hit_stamp != hits[0].hit_stamp and deaths[0].cause == "cut",
			"setup: the shot does %d to the hull and the short after it kills" % int(case[2]))
		var battle = KILL.BattleFixture.new()
		root.add_child(battle)
		battle.PACE = r.TB.PACE
		battle.V = before
		battle._index_view()
		var fx = KILL.RecordingFX.new()
		fx.manual = true
		battle.add_child(fx)
		fx.setup({"quality": "low"})
		battle.gfx = fx
		for id: String in [attacker["id"], tid]:
			var sv := SV.new()
			battle.add_child(sv)
			sv.set_process(false)
			sv.ring = MeshInstance3D.new()
			sv.add_child(sv.ring)
			sv.position = Vector3(12.0, 0.0, 6.0) if id == tid else Vector3(-25.0, 0.0, 0.0)
			sv.rotation.y = 0.47
			_ship(battle, fx, id, "hullbreakers" if id == tid else "meridian", "Cruiser", 0.76, sv, {"cut_on_arrival": false})
			battle.views[id] = sv
		var s = fx.ship(tid)
		await battle._play_batch({"events": events, "view": api.view()})
		var struck: Variant = (s.get_meta("death_kill", {}) as Dictionary).get("contact")
		var line: Array = s.get_meta("lance_line", [Vector3.INF, Vector3.INF, false])
		var cut: Dictionary = s.get_meta("cut_job", {})
		_check(s.dead and struck is Vector3 and struck == fx.standalone_contacts.get(tid) and not (struck as Vector3).is_equal_approx(fx.contacts[0]),
			"setup: it dies of the short, which lands somewhere else")
		_check((line[0] as Vector3).is_equal_approx(struck) and line[2] == true, "so its beam runs through the short's own hit (%s, killed at %s, the shot at %s)" % [str(line[0]), str(struck), str(fx.contacts[0])])
		var muzzle: Vector3 = s.xf().affine_inverse() * battle._pos(attacker["id"])
		_check((line[1] as Vector3).angle_to((struck as Vector3) - muzzle) < 0.02, "from the ship that fired")
		_check(cut.get("lance_cut", false) and (cut["lance_line"][0] as Vector3).is_equal_approx(struck), "and the cut it breaks on is torn there")
		await _cut_lands(fx, s)
		battle.free()
		await process_frame


# 26. The beam cuts the joint at x 2, and the joint at x -2 opens with it.
func _far_joint() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	_ship(world, fx, "3", "hullbreakers", "Cruiser", 0.76, null, {"cut_on_arrival": false})
	var s = fx.ship("3")
	s.hull.authored = true
	s.hull.seams = [-2.0, 2.0].map(func(x: float) -> Dictionary: return {"at": Vector3(x, 0.0, 0.0), "n": Vector3.RIGHT, "path": PackedVector2Array([Vector2(x, -2.0), Vector2(x, 2.0)])})
	var gun := AABB(Vector3(-1.82, -0.4, 1.3), Vector3(0.6, 0.8, 0.5))
	s.hull.machines = [{"name": "gun", "kind": "gun", "box": gun}]
	fx.prestart_lethal_cut("3", "cut", Vector3(2.0, 0.0, 2.0), Vector3(0.0, 0.0, -1.0))
	var plan: Dictionary = s.get_meta("cut_job", {})["plan"]
	var far: Dictionary = plan["breaks"][1 - int(plan["bite_break"])]
	var ends: Array[float] = []
	for x: float in [-1.815, -1.235]:
		ends.append(DEATH.PLAN._break_f(far, Vector3(x, 0.39, 1.718)))
	_check(is_equal_approx((far["at"] as Vector3).x, -2.0) and ends[0] * ends[1] > 0.0 and _least_f(far, gun) > 0.0,
		"a gun beside the far authored joint stays on one side of its tear (%.5f and %.5f)" % ends)
	var crossed := 0
	for i in 100:
		crossed += int(_least_of(_tears(fx, s, i), s.hull.machines) <= 0.0)
	_check(crossed == 0, "with either joint's tear, %d of 100 seeds cross it" % crossed)
	await _cut_lands(fx, s)
	var deadline: float = fx.now + fx.death("3", "cut")
	while not s.has_meta("death_hidden") and fx.now < deadline + 1.0:
		fx.step(1.0 / 60.0)
		await process_frame
	_check(is_same((s.get_meta("cut_job", {}) as Dictionary).get("plan", plan), plan) and fx.wreck_pieces("3") == 3, "and the ship breaks on that cut, into %d pieces" % fx.wreck_pieces("3"))
	world.queue_free()
	await process_frame


# The same with version 1 joints, a point and a normal with no path. Such a tear has a kink as well as teeth.
func _far_plain_joint() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = _fx(world)
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var hull := BoxMesh.new()
	hull.size = Vector3(20, 3, 5)
	mi.mesh = hull
	holder.add_child(mi)
	holder.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": [],
		"seams": [{"p": [-5.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}, {"p": [6.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}],
		"machines": [{"name": "gun", "kind": "gun", "lo": [-4.82, -0.4, 1.3], "hi": [-4.22, 0.4, 1.8]}]})
	fx.add_ship("5", holder, {"faction": "hullbreakers", "cls": "Cruiser", "size": 1.0, "cut_on_arrival": false})
	var s = fx.ship("5")
	fx.prestart_lethal_cut("5", "cut", Vector3(7.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0))
	var plan: Dictionary = s.get_meta("cut_job", {})["plan"]
	var far: Dictionary = plan["breaks"][1 - int(plan["bite_break"])]
	var ends: Array[float] = []
	for x: float in [-4.81, -4.23]:
		ends.append(DEATH.PLAN._break_f(far, Vector3(x, 0.0, 1.78)))
	_check(is_equal_approx((far["at"] as Vector3).x, -5.0) and not far.has("path") and ends[0] * ends[1] > 0.0 and float(far["waves"][0][2]) > 0.0,
		"a gun beside a far joint with no path stays on one side of its tear, and the tear keeps some teeth (%.5f and %.5f)" % ends)
	# The kink bends toward some guns and away from others. A wide one also has its middle nearer the tear than its corners.
	for gun: AABB in [s.hull.machines[0]["box"], AABB(Vector3(-4.82, -0.4, -2.0), Vector3(0.6, 0.8, 4.0))]:
		s.hull.machines = [{"name": "gun", "kind": "gun", "box": gun}]
		var crossed := 0
		for i in 100:
			s.id = str(i)
			crossed += int(_least_of(_tears(fx, s, hash(s.id) + 3), s.hull.machines) <= 0.0)
		s.id = "5"
		_check(crossed == 0, "with a gun %.1f wide there, %d of 100 ships tear into it" % [gun.size.z, crossed])
	await _cut_lands(fx, s)
	world.queue_free()
	await process_frame
