extends SceneTree
# Issue 4004. Exercise the real battle registration and compare the shared RNG at each edge with the feature off.
const GUARD = preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const IDLE := preload("res://fx/fx_idle.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const VIEW := preload("res://render/ship_view.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const CAMPAIGN := preload("res://campaign/campaign.gd")
const SWITCH := "VS_WORKING_FLEET"
var failures := 0
var fx
var battle
var retired := []


class SoundProbe extends Node:
	var cues := []

	func play(cue: String, _opts: Dictionary) -> void:
		cues.append(cue)


func _init() -> void:
	GUARD.arm(self, "working_fleet_stage1_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _point(parent: Node3D, label: String, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.name = label
	n.position = pos
	parent.add_child(n)
	return n


func _ship(faction: String, hunter := {}, rival := false):
	var body := VIEW.new()
	root.add_child(body)
	body.set_process(false)
	var plate := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(24, 5, 8)
	box.subdivide_width = 17
	box.subdivide_depth = 5
	plate.mesh = ArrayMesh.new()
	plate.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	body.add_child(plate)
	body.meshes = [plate]
	for i in 3:
		_point(body, "lamp_%d" % i, Vector3(8 * (i - 1), 2.5, 0))
		_point(body, "hp_eng_%d" % i, Vector3(-12.05, 0, 2 * (i - 1))).rotation_degrees.y = 90
	var turret := _point(body, "turret_1", Vector3(9, 2.5, 0))
	_point(turret, "hp_w0_lance_F_0", Vector3(0, 0.65, -1.4))
	_point(body, "hp_w1_torp_P_0", Vector3(0, 0, -4.05))
	battle.api = {"R": {"B": {"hunter": hunter}}}
	battle._register_fx_ship({"id": "fixture", "fac": faction, "cls": "Battleship", "size": 1.0,
		"squadron": false, "flagship": true, "hunter": rival}, body)
	var s = fx.ship("fixture")
	s.wound_log_on = true
	return s


func _remove(s) -> void:
	s.flush_damage(fx)
	fx.remove_ship(s.id, true)
	s.root.queue_free()
	fx._later.clear()


func _lamps(s, expected: Array) -> Array:
	var rows: Array = s._idle.get("rows", [])
	var state: Dictionary = s.working_fleet_state()
	var label := "%s %s" % [s.faction, str(expected)]
	_check(state.lamp_sections == expected, label + " lamp diagnostic")
	state.lamp_sections.clear()
	_check(s.working_fleet_state().lamp_sections == expected, label + " detached diagnostic")
	var nodes: Array = s._dmg_root.find_children("fx_idle*", "Node3D", false, false)
	_check(nodes.size() == (0 if rows.is_empty() else 1), label + " single batch")
	var current = s._idle.get("node")
	for i in 5:
		s._idle_step(fx)
	_check(current == s._idle.get("node"), label + " stable batch")
	var stats := IDLE.stats(rows)
	_check(stats.max_i <= IDLE.MAX_I and stats.min_life >= IDLE.MIN_LIFE and stats.starts_per_s <= IDLE.MAX_STARTS_PER_S,
		label + " comfort " + str(stats))
	if s.faction in IDLE.LAMPLESS:
		_check(rows.is_empty(), "Eclipse stays dark even with lamp markers")
	else:
		var sections := []
		for row in rows:
			sections.append(s.hull.section_of(row.p.x))
			if s.faction == "chorus":
				_check(row.col.g > row.col.b and row.col.g >= row.col.r, "Chorus bile")
		for i in 3:
			_check(sections.has(i) == (expected[i] != IDLE.Lamp.LOST), label + " section %d lights" % i)
	return rows


func _comfort_matrix(s) -> void:
	# All 64 section combinations, including simultaneous paired starts and mixed periods.
	var lamps := []
	for p in [Vector3(-9, 2, -3), Vector3(-9, 2, 3), Vector3(0, 3, 0), Vector3(9, 2, -3), Vector3(9, 2, 3)]:
		lamps.append({"p": p, "n": Vector3.UP})
	for mask in 64:
		var sections := [mask & 3, (mask >> 2) & 3, (mask >> 4) & 3]
		for soft in [false, true]:
			for still in [false, true]:
				var rows := IDLE.rows(s.hull, s.faction, s.fac, mask, soft, still, lamps, sections)
				var stats := IDLE.stats(rows)
				_check(stats.max_i <= IDLE.MAX_I and stats.min_life >= IDLE.MIN_LIFE and stats.starts_per_s <= IDLE.MAX_STARTS_PER_S,
					"%s comfort %s %s" % [s.faction, str(sections), str(stats)])
				if s.faction in IDLE.LAMPLESS:
					_check(rows.is_empty(), "Eclipse has no section lamps")


func _damage(s) -> void:
	var healthy := _lamps(s, [0, 0, 0])
	_check(healthy == IDLE.rows(s.hull, s.faction, s.fac, s._seed, false, false, s._idle_lamps), "intact rhythm")
	var old = s._idle.get("node")
	s.set_stages(fx, [0, 2, 0])
	var warning := _lamps(s, [0, 1, 0])
	if old != null:
		retired.append(weakref(old))
		_check(old.is_queued_for_deletion(), "old lamp holder retired")
	for i in healthy.size():
		if s.hull.section_of(healthy[i].p.x) == 1:
			_check(warning[i].i < healthy[i].i and warning[i].period > healthy[i].period, "fault cadence")
		else:
			_check(warning[i] == healthy[i], "healthy neighbour unchanged")
	s.flush_damage(fx)
	var holder = s._idle.get("node")
	s.set_stages(fx, [0, 3, 0])
	_check(holder == s._idle.get("node"), "same warning key through stage 3")
	s.flush_damage(fx)
	s.set_stages(fx, [0, 4, 0])
	_lamps(s, [0, 2, 0])
	s.flush_damage(fx)
	s.set_stages(fx, [0, 0, 0])
	var patched := _lamps(s, [0, 3, 0])
	_check(s.working_fleet_state().repaired_sections == [1], "patch readback")
	for i in healthy.size():
		if s.hull.section_of(healthy[i].p.x) == 1:
			_check(patched[i].i > warning[i].i and patched[i].i < healthy[i].i, "patched level")
	var before: int = fx.rng.state
	for soft in [true, false]:
		fx.reduce_flashing = soft
		for still in [true, false]:
			s.root.calm = still
			s._idle_step(fx)
			var rows: Array = s._idle.get("rows", [])
			_check(rows.size() == (1 if still and s.faction == "meridian" else patched.size()), "motion setting")
			var stats := IDLE.stats(rows)
			_check(stats.min_life >= 0.5 and stats.starts_per_s <= 2.0 and stats.max_i <= (1.81 if soft else 3.0), "comfort switches")
	_check(fx.rng.state == before, "lamp rebuild RNG")


func _check_pulses(s, expected: int, soft: bool, still: bool) -> void:
	var pulses := []
	for node in s._dmg_root.get_children():
		if not node is MeshInstance3D or not node.material_override is ShaderMaterial:
			continue
		var mat: ShaderMaterial = node.material_override
		if mat.shader == null or mat.shader.code != IDLE.SH.IDLE_MOTION:
			continue
		pulses.append(node)
		var atlas = mat.get_shader_parameter("lamp_atlas")
		_check(atlas is Texture2D and atlas.resource_path == IDLE.LAMP_ATLAS_PATH, "authored energy core atlas")
		var data: Array = node.mesh.surface_get_arrays(0)
		var timing: Vector2 = data[Mesh.ARRAY_TEX_UV][0]
		var life: float = data[Mesh.ARRAY_CUSTOM1][3]
		var tint: PackedFloat32Array = data[Mesh.ARRAY_CUSTOM2]
		var size: PackedFloat32Array = data[Mesh.ARRAY_CUSTOM3]
		_check(timing == Vector2(0, IDLE.STYLE_ID[s.faction]), "one-shot faction profile")
		_check(life >= 0.5 and tint[3] < FX.FLASH_I, "recovery comfort limits")
		_check((life > 1.0) == soft and (tint[3] < 1.0) == soft, "reduce flashing softens recovery")
		_check((size[0] == size[1]) == still, "reduce motion holds recovery size")
		if s.faction == "eclipse":
			_check(tint[2] > tint[0] and tint[0] > tint[1], "violet only")
		if s.faction == "chorus":
			_check(tint[1] > tint[0] and tint[0] > tint[2], "organic pulse")
	_check(pulses.size() == expected, "authored recovery pulses: %d expected %d" % [pulses.size(), expected])
	fx.now += 1.25
	fx._run_later()
	for pulse in pulses:
		_check(pulse.is_queued_for_deletion(), "one-shot recovery retired")


func _cycle(faction: String, enabled: bool, soft := false, still := false) -> Array:
	OS.set_environment(SWITCH, "1" if enabled else "0")
	fx.rng.seed = 4004
	var s = _ship(faction)
	var trace := [fx.rng.state]
	var init: Dictionary = s.working_fleet_state()
	_check(init.enabled == enabled and s.damage_revision == 0, "ordinary arrival")
	var on := {"weapons": [{"off": 0}, {"off": 0}]}
	s.sync(fx, on)
	var old = s._idle.get("node")
	s.sync(fx, {"weapons": [{"off": 1}, {"off": 1}], "engHit": true})
	trace.append(fx.rng.state)
	var state: Dictionary = s.working_fleet_state()
	_check(state.jammed_turrets == [0] and state.dead_mounts == [1] and state.eng_tier == 1, "slot loss and drive hit")
	if enabled:
		_lamps(s, [1, 1, 1])
	else:
		_check(old == s._idle.get("node") and state.lamp_sections == [0, 0, 0], "legacy lamps")
	var t: Dictionary = s.hull.turrets[0]
	s.hull.turret_step(fx.now + 0.5)
	var pitch := rad_to_deg(asin(-(t.node.basis * Vector3.FORWARD).y))
	_check(pitch >= 9.99 and pitch <= 16.01 if enabled else pitch >= 3.99 and pitch <= 7.01, "jam pitch %f" % pitch)
	_check(absf(t.yaw) >= (22.0 if enabled else 12.0), "off-axis jam")
	var rings: int = fx.pools.rng.emitted
	var streaks: int = fx.pools.stk.emitted
	fx.reduce_flashing = soft
	s.root.calm = still
	fx.now += 0.55
	s.sync(fx, on)
	s.sync(fx, on)
	trace.append(fx.rng.state)
	s.hull.turret_step(fx.now + 2.0)
	_check(not t.has("jam") and t.node.transform.is_equal_approx(t.rest), "returns to rest")
	_check(s.working_fleet_state() == init, "mounts, drive and lamps reset")
	_check(fx.pools.rng.emitted == rings and fx.pools.stk.emitted == streaks, "slot recovery: no SOFT_POP rings or sparks")
	_check_pulses(s, 2 if enabled else 0, soft, still)
	fx.reduce_flashing = false
	s.root.calm = false
	s.sync(fx, {"weapons": [], "shieldOff": true, "sec": {"eng": {"hp": 30, "max": 100}}})
	s.flush_damage(fx)
	trace.append(fx.rng.state)
	_check(s.gen_down == s.shielded and s.eng_tier == 2 and s.dead_nozzles.size() == 1, "crippled drive")
	if enabled:
		_lamps(s, [1, 1 if s.shielded else 0, 0])
	fx.reduce_flashing = true
	rings = fx.pools.rng.emitted
	s.sync(fx, on)
	s.flush_damage(fx)
	_check(fx.pools.rng.emitted == rings, "generator recovery: no SOFT_POP rings")
	trace.append(fx.rng.state)
	_check(not s.gen_down and s.eng_tier == 0 and s.dead_nozzles.is_empty(), "drive and generator restored")
	var beats := []
	for e in s.wound_log:
		if e[0] in ["slot_repaired", "eng_recovered", "gen_restored"]:
			beats.append(e.slice(0, 2))
	var want := [["slot_repaired", 0], ["slot_repaired", 1], ["eng_recovered", 0]]
	if s.shielded:
		want.append(["gen_restored", 1])
		if enabled:
			_check(s._shield_mat.get_shader_parameter("regen_t") == fx.now and s._shield_until >= fx.now + 1.0,
				"authored shield regeneration sweep")
	want.append(["eng_recovered", 0])
	_check(beats == (want if enabled else []), "transition beats " + str(beats))
	fx.reduce_flashing = false
	_remove(s)
	return trace


func _campaign() -> Dictionary:
	var c = CAMPAIGN.new()
	_check(c.load_tables() == "", "campaign tables")
	c.fixed_clock = true
	c.rng.rnd_seed(103)
	c.META = c.defaultMeta()
	c.picked_admiral = "vex"
	c.picked_faction = "sunward"
	c.run_opt = {"alt": false, "cmdAlt": false, "heat": []}
	c.titleScreen()
	c.act("newRunScreen")
	c.act("startRun")
	var hunter = c.ensureHunter()
	hunter.scars = 4
	hunter.scarKinds = ["fled", "melt", "blast", "ion"]
	c.battle_mode = "external"
	var cfg: Dictionary = c.hunterBattleCfg()
	_check(cfg.get("scarKinds") == hunter.scarKinds and not is_same(cfg.get("scarKinds"), hunter.scarKinds), "detached scar history")
	return cfg


func _arrival(cfg: Dictionary, rival: bool, count: int) -> Array:
	fx.rng.seed = 4004
	fx.sound().cues.clear()
	var s = _ship("sunward", cfg, rival)
	var trace := [fx.rng.state]
	var wf: Dictionary = s.working_fleet_state()
	_check(wf.hunter_scars == count and s.damage_revision == mini(count, 1), "scar count and single revision")
	_check(wf.repaired_sections.is_empty() and wf.lamp_sections == [IDLE.Lamp.HEALTHY, IDLE.Lamp.HEALTHY, IDLE.Lamp.HEALTHY] and s._scar_stage == [0, 0, 0],
		"scarred healthy arrival stays separate from live repair state")
	_check(s.stage == [0, 0, 0] and fx.sound().cues.is_empty() and fx.flash_log.is_empty(), "cold arrival")
	var marks := []
	for e in s._hunter_scars:
		_check(e.heat == 0.0 and e.t0 < fx.now and not e.has_cut(), "cold surface")
		_check(s.hull.section_of(e.c.x) == e.sec and s._dmg_job.ents.has(e), "on correct plating")
		marks.append([e.sec, e.style, e.c, e.seed_v])
	s.flush_damage(fx)
	trace.append(fx.rng.state)
	if count > 0:
		if cfg.has("scarKinds") and not cfg.scarKinds.is_empty():
			_check(marks[0][0] == 0 and marks[0][1] == BREACH.S_SCORCH, "flight damage aft")
			_check(marks[1][0] in [1, 2] and marks[1][1] == BREACH.S_SCORCH, "melt scorch")
			_check(marks[2][0] in [1, 2] and marks[2][1] == BREACH.S_PATCH, "blast patch")
		else:
			for mark in marks:
				_check(mark[1] == BREACH.S_PATCH, "count-only fallback")
		s.set_stages(fx, [0, 2, 0])
		s.flush_damage(fx)
		s.set_stages(fx, [0, 0, 0])
		for e in s._hunter_scars:
			_check(s._dmg_job.ents.has(e), "history survives repairs")
	_remove(s)
	return [trace, marks]


func _run() -> void:
	OS.unset_environment(SWITCH)
	_check(IDLE.working_fleet_enabled(), "default enabled")
	OS.set_environment("VS_WOUNDS_V2", "1")
	OS.set_environment("VS_IDLE_MOTION", "1")
	fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	var probe := SoundProbe.new()
	fx.add_child(probe)
	fx.setup({"quality": "high", "shake": 0.0, "sfx": probe})
	fx.defer_initial_cuts = true
	fx.reduce_flashing = false
	battle = BATTLE.new()
	battle.gfx = fx
	var cfg := _campaign()
	OS.set_environment(SWITCH, "false")
	_check(not IDLE.working_fleet_enabled(), "false disables")
	var baseline := _arrival(cfg, true, 0)
	OS.set_environment(SWITCH, "true")
	var arrival := _arrival(cfg, true, 3)
	_check(arrival == _arrival(cfg, true, 3), "repeatable sites")
	_check(arrival[0] == baseline[0] and arrival[0] == _arrival(cfg, false, 0)[0], "registration RNG")
	_check(arrival[0] == _arrival({"scars": 0}, true, 0)[0], "clean rival RNG")
	_check(arrival[0] == _arrival({"scars": 8, "scarKinds": []}, true, 3)[0], "fallback RNG")
	for faction in ["sunward", "meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]:
		var legacy := _cycle(faction, false)
		for soft in [false, true]:
			for still in [false, true]:
				var live := _cycle(faction, true, soft, still)
				_check(live == legacy, faction + " RNG across registration, loss and repair")
		var s = _ship(faction)
		_comfort_matrix(s)
		_damage(s)
		# Only the forward muzzle can limit the droop. Degenerate and rearward markers add no clearance data.
		s.hull.points.gun.append({"tur": 0, "lp": Vector3.ZERO})
		s.hull.points.gun.append({"tur": 0, "lp": Vector3(0, -1, 1)})
		s.hull.jam_turret(0, 25.0, 15.0, fx.now, true)
		_check(s.hull.turrets[0].jam.droop == 15.0, "ignore non-forward muzzle markers")
		_remove(s)
		_check(fx.flash_log.is_empty(), faction + " zero counted flashes")
	battle.free()
	fx.release()
	fx.queue_free()
	await process_frame
	await process_frame
	for ref in retired:
		_check(ref.get_ref() == null, "retired batch freed")
	print("working_fleet_stage1_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)
