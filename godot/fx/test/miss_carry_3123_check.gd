extends SceneTree
# godot --headless --path godot --script res://fx/test/miss_carry_3123_check.gd
# Issue 3123 run 2 (Ryan, Dec 6 playtest: a missed shot "just stops a little off the ship"): a miss carries on past the
# target. Beams and lasers, shells and bolts run two to four hull lengths past the pass point; torpedoes, rockets and the
# star fly about one and a half hull lengths on and self-destruct in the air, unless the rules burst the volley on the
# target (Spread Pattern, issue 3111), which draws its own contact. Point defence intercepts are not moved.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const MISS := preload("res://fx/layers/miss.gd")
const STATUS := preload("res://fx/fx_status_tick.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "miss_carry_3123_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _ship(fx, id: String, at: Vector3, faction: String, size := Vector3(12, 2, 3), yaw := 0.0, shielded := false) -> Node3D:
	var node := Node3D.new()
	root.add_child(node)
	node.global_position = at
	node.rotation.y = yaw
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	node.add_child(mi)
	fx.add_ship(id, node, {"meshes": [mi], "shielded": shielded, "faction": faction})
	return node


func _miss(kind: String, weapon_id: String, extra := {}) -> Array:
	var fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high"})
	fx.rng.seed = 3123
	var a_node := _ship(fx, "A", Vector3(-60, 0, 0), "sunward")
	var t_node := _ship(fx, "T", Vector3(0, 0, 0), "meridian")
	var opts := {"weapon_id": weapon_id, "shots": [false, false], "hits": []}
	opts.merge(extra, true)
	fx.spr_kinds = {}
	var lights_before: int = fx._lev.size()
	var rings_before: int = fx.pools["rng"].emitted
	var r: Dictionary = fx.volley("A", kind, "T", opts)
	if extra.get("burst", false):
		var rows: Array = fx.dstate.get("miss_log", []).filter(func(e): return e["how"] == "near_miss_burst")
		var projectiles: Array = fx.dstate.get("proj", [])
		var per_shot := 4 if weapon_id == "htorp" else 1
		var locked := rows.size() == 2 and projectiles.size() == 2 * per_shot
		if locked:
			for i in projectiles.size():
				var pass_point: Vector3 = rows[floori(float(i) / per_shot)]["pass"]
				locked = locked and (projectiles[i]["c"] as Vector3).is_equal_approx(pass_point)
		_check(locked, "%s Spread Pattern ends every projectile at its pass point and detonates a real burst" % weapon_id)
		_check(fx._lev.size() > lights_before and fx.pools["rng"].emitted > rings_before,
			"%s Spread Pattern burst emits real warhead light and shock ring (lights +%d, rings +%d)" % [weapon_id, fx._lev.size() - lights_before, fx.pools["rng"].emitted - rings_before])
	var t := 0.0
	var burst_pics := 0
	while t < 8.0:
		fx.step(1.0 / 30.0)
		if extra.get("burst", false) and burst_pics == 0:
			burst_pics = fx.find_children("fx_weapon_*", "MeshInstance3D", true, false).size() \
				+ fx.find_children("fx_combat_*", "MeshInstance3D", true, false).size()
		t += 1.0 / 30.0
	if extra.get("burst", false):
		_check(burst_pics > 0, "%s Spread Pattern burst spawns real authored warhead flipbooks (%d)" % [weapon_id, burst_pics])
	if kind == "lance":
		# Two shots, each with just one muzzle flare and one muzzle cooldown.
		_check(fx.spr_kinds.get(13, 0) == 2 and fx.spr_kinds.get(18, 0) == 2,
			"carried beams add zero contact flares or afterglows beyond the two muzzle pairs (%s)" % str(fx.spr_kinds))
	var log: Array = (fx.dstate.get("miss_log", []) as Array).duplicate(true)
	fx.release()
	fx.queue_free()
	a_node.queue_free()
	t_node.queue_free()
	return log


func _check_range1_arc_clamping() -> void:
	# Issue 4127 (#029): Range-1 misses for fixed forward Oath Lance, Ion Lance, Null Lance, Pulsar, and prow Torpedo
	# (plus all 6 factions and broadsides/turrets) against a 2-hex Battle-barge/Capital (34.6 x 5.0 x 9.0).
	var cases := [
		["sunward", "lance", "lance", "F", "Oath Lance"],
		["meridian", "lance", "ion", "F", "Ion Lance"],
		["eclipse", "gauss", "nlance", "F", "Null Lance"],
		["glasswrights", "lance", "pulsar", "F", "Pulsar"],
		["sunward", "torp", "torp", "F", "Sunward prow Torpedo"],
		["hullbreakers", "torp", "htorp", "F", "Hullbreaker prow Heavy Rockets"],
		["glasswrights", "torp", "startorp", "F", "Glasswright prow Star Torpedo"],
		["chorus", "torp", "torp", "F", "Chorus prow Torpedo"],
		["sunward", "battery", "hbattery", "P", "Sunward Broadside"],
		["eclipse", "gauss", "gauss", "T", "Eclipse Turret Gauss"],
	]
	# Test 3 close-range 2-hex boss poses: broadside (90 deg), angled (45 deg), and bow-on (0 deg).
	var poses := [
		{"name": "broadside", "at": Vector3(0, 0, 0), "yaw": PI * 0.5, "from_pos": Vector3(-17.32, 0, 0)},
		{"name": "angled", "at": Vector3(0, 0, 0), "yaw": PI * 0.25, "from_pos": Vector3(-19.5, 0, 0)},
		{"name": "bow-on", "at": Vector3(0, 0, 0), "yaw": 0.0, "from_pos": Vector3(-26.0, 0, 0)},
	]
	for spec in cases:
		var fac: String = spec[0]
		var kind: String = spec[1]
		var wid: String = spec[2]
		var arc: String = spec[3]
		var label: String = spec[4]
		var over_25 := 0
		var backward := 0
		var rebent := 0
		var max_deg := 0.0
		var max_horiz_deg := 0.0
		for pose in poses:
			var fx = FX.new()
			root.add_child(fx)
			fx.manual = true
			fx.setup({"quality": "low"})
			var a_yaw := -PI * 0.5 if arc == "P" else 0.0
			var a_node := _ship(fx, "A", pose["from_pos"], fac, Vector3(14.5, 2.6, 4.2), a_yaw)
			var t_node := _ship(fx, "B", pose["at"], "hullbreakers", Vector3(34.6, 5.0, 9.0), pose["yaw"])
			var Tship = fx.ship("B")
			var to_c: Vector3 = Tship.to_world(Tship.hull.c)
			for s_idx in 100:
				fx.rng.seed = 4127 + s_idx * 97
				var r: Dictionary = fx.volley("A", kind, "B", {"weapon_id": wid, "arc": arc, "shots": [false], "hits": []})
				var muzzles: Array = r.get("muzzles", [])
				var points: Array = r.get("points", [])
				if muzzles.is_empty() or points.is_empty():
					over_25 += 1
					continue
				var from_p: Vector3 = muzzles[0]["p"]
				var end_p: Vector3 = points[0]
				var nom: Vector3 = (to_c - from_p).normalized()
				var ray: Vector3 = (end_p - from_p).normalized()
				var ang_deg := rad_to_deg(acos(clampf(ray.dot(nom), -1.0, 1.0)))
				max_deg = maxf(max_deg, ang_deg)
				var side_v := nom.cross(Vector3.UP)
				side_v = side_v.normalized() if side_v.length_squared() > 1e-6 else Vector3.RIGHT
				var horiz_deg := rad_to_deg(absf(atan2(ray.dot(side_v), maxf(ray.dot(nom), 1e-4))))
				max_horiz_deg = maxf(max_horiz_deg, horiz_deg)
				if ang_deg > 25.0:
					over_25 += 1
				if ray.dot(nom) <= 0.0 or (end_p - from_p).dot(nom) <= 0.0:
					backward += 1
				# Also verify direct _target + carry ray alignment (zero re-bend in miss.gd carry).
				var direct_hint := {"arc": arc, "fixed": arc != "T", "lk": WEAP.look_of(kind, wid, fac),
					"wid": wid, "mount_dir": nom, "arc_axis": fx.ship("A").dir_world(Vector3(1, 0, 0)) if arc == "F" else Vector3.ZERO,
					"arc_half": deg_to_rad(60.5) if arc == "F" else PI}
				var tg := WEAP._target(fx, Tship, to_c, from_p, false, {}, -1, 1.0, {}, null, {}, false, false, false, Vector3.INF, direct_hint)
				var pass_p: Vector3 = tg["pass"]
				if (pass_p - from_p).dot(nom) <= 0.0:
					backward += 1
				var pass_dir := (pass_p - from_p).normalized()
				MISS.carry(fx, WEAP, WEAP.look_of(kind, wid, fac), tg, from_p, Tship, {})
				var carry_dir := ((tg["p"] as Vector3) - from_p).normalized()
				if rad_to_deg(acos(clampf(carry_dir.dot(pass_dir), -1.0, 1.0))) > 0.5:
					rebent += 1
			fx.release()
			fx.queue_free()
			a_node.queue_free()
			t_node.queue_free()
		_check(over_25 == 0 and backward == 0 and rebent == 0,
			"%s (%s, arc %s) range-1 vs 2-hex boss: 0 misses >25 deg, 0 backward, 0 carry rebends across 300 shots (max3D=%.1f deg, maxHoriz=%.1f deg)"
			% [label, fac, arc, max_deg, max_horiz_deg])


func _check_standalone_and_aoe_and_status() -> void:
	for reduced in [false, true]:
		var fx = FX.new()
		root.add_child(fx)
		fx.manual = true
		fx.setup({"quality": "high", "reduce_flashing": reduced})
		fx.dstate["hit_logging"] = true
		var a_node := _ship(fx, "A", Vector3(-30, 0, 0), "sunward", Vector3(14, 2.5, 4), 0.0, true)
		var t_shield_node := _ship(fx, "TS", Vector3(0, 0, 0), "meridian", Vector3(16, 3, 5), 0.0, true)
		var t_bare_node := _ship(fx, "TB", Vector3(0, 0, 24), "eclipse", Vector3(16, 3, 5), 0.0, false)
		var ts = fx.ship("TS")
		var tb = fx.ship("TB")
		var from_p: Vector3 = fx.ship("A").to_world(fx.ship("A").hull.c)

		# 1. standalone_hit honors explicit weapon / aoe / fx_look instead of falling back to "auto" (shell w=1).
		fx.dstate["hit_log"] = []
		fx.standalone_hit("TS", {"hull": 12.0, "shield": 0.0, "weapon": "torp", "aoe": "e_spread", "faction": "sunward"}, from_p, false)
		var spread_fams: Array = (fx.dstate.get("hit_log", []) as Array).map(func(e): return str(e["fam"]))
		_check("torp" in spread_fams and not ("shell" in spread_fams),
			"standalone_hit e_spread/torp uses torp explosion family, not auto shell (reduced=%s, fams=%s)" % [str(reduced), str(spread_fams)])

		fx.dstate["hit_log"] = []
		fx.standalone_hit("TB", {"hull": 10.0, "shield": 0.0, "aoe": "chain_boom", "faction": "hullbreakers"}, from_p, false)
		var chain_fams: Array = (fx.dstate.get("hit_log", []) as Array).map(func(e): return str(e["fam"]))
		_check("torp" in chain_fams,
			"standalone_hit chain_boom uses heavy explosion family (reduced=%s, fams=%s)" % [str(reduced), str(chain_fams)])

		fx.dstate["hit_log"] = []
		fx.standalone_hit("TB", {"hull": 8.0, "shield": 0.0, "kind": "arcs_warm", "faction": "eclipse"}, from_p, false)
		var arc_fams: Array = (fx.dstate.get("hit_log", []) as Array).map(func(e): return str(e["fam"]))
		_check("lance" in arc_fams,
			"standalone_hit arcs_warm uses doom/lance energy family (reduced=%s, fams=%s)" % [str(reduced), str(arc_fams)])

		# 2. absorbed / force_fx still emit visible feedback even when hull == 0 and shield == 0.
		fx.dstate["hit_log"] = []
		var rings_before: int = fx.pools["rng"].emitted
		fx.standalone_hit("TB", {"hull": 0.0, "shield": 0.0, "absorbed": true, "aoe": "e_spread"}, from_p, false)
		var abs_log: Array = fx.dstate.get("hit_log", [])
		_check(not abs_log.is_empty() and fx.pools["rng"].emitted > rings_before,
			"standalone_hit absorbed=true with 0 hull/shield still renders feedback (reduced=%s)" % str(reduced))

		fx.dstate["hit_log"] = []
		rings_before = fx.pools["rng"].emitted
		fx.standalone_hit("TB", {"hull": 0.0, "shield": 0.0, "force_fx": true, "fx_look": "ion"}, from_p, false)
		var ffx_log: Array = fx.dstate.get("hit_log", [])
		_check(not ffx_log.is_empty() and fx.pools["rng"].emitted > rings_before,
			"standalone_hit force_fx=true with 0 hull/shield still renders feedback (reduced=%s)" % str(reduced))

		# Control: plain 0-damage hit without absorbed/force_fx/regenLock stays quiet.
		fx.dstate["hit_log"] = []
		var quiet = fx.standalone_hit("TB", {"hull": 0.0, "shield": 0.0, "crit": true}, from_p, false)
		_check(quiet == null and (fx.dstate.get("hit_log", []) as Array).is_empty(),
			"standalone_hit plain 0-damage hit without force_fx/absorbed stays quiet (reduced=%s)" % str(reduced))

		# 3. aoe_blast primitives for all 5 kinds (including camelCase aliases).
		fx.dstate["hit_log"] = []
		var origin_p := Vector3(0, 0, 0)
		var targets := [Vector3(17.3, 0, 0), Vector3(-8.6, 0, 15.0)]
		for row in [
			["e_spread", "sunward"],
			["chain_boom", "hullbreakers"],
			["chainBoom", "sunward"],
			["ram_splash", "hullbreakers"],
			["ion_pulse", "meridian"],
			["arcs_warm", "eclipse"],
		]:
			var l_before: int = fx._lev.size()
			var r_before: int = fx.pools["rng"].emitted
			WEAP.aoe_blast(fx, origin_p, targets, row[0], row[1])
			_check(fx._lev.size() > l_before and fx.pools["rng"].emitted > r_before,
				"aoe_blast(%s, %s) emits rings and light cleanly (reduced=%s)" % [row[0], row[1], str(reduced)])
		var aoe_rows: Array = (fx.dstate.get("hit_log", []) as Array).filter(func(e): return str(e.get("what", "")) == "aoe_blast")
		_check(aoe_rows.size() == 6,
			"aoe_blast logs all 6 invocations cleanly via ENCOUNTER_STATE hit_log (reduced=%s)" % str(reduced))

		# 4. fx_status_tick regen and status_apply_cue helpers across factions.
		for fac in ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]:
			var s_node := _ship(fx, "S_" + fac, Vector3(30, 0, 0), fac, Vector3(14, 2.5, 4), 0.0, fac in ["sunward", "meridian", "hullbreakers", "glasswrights"])
			var s_ship = fx.ship("S_" + fac)
			var l0: int = fx._lev.size()
			var r0: int = fx.pools["rng"].emitted
			STATUS.hull_regen_pulse(fx, s_ship, fac, 12.0)
			STATUS.shield_regen_pulse(fx, s_ship, fac)
			for st_kind in ["acid", "shred", "pyre", "burning"]:
				STATUS.status_apply_cue(fx, s_ship, st_kind)
			_check(fx._lev.size() > l0 and fx.pools["rng"].emitted > r0,
				"fx_status_tick regen + status_apply_cue(%s) execute cleanly (reduced=%s)" % [fac, str(reduced)])
			s_node.queue_free()

		var t := 0.0
		while t < 2.0:
			fx.step(1.0 / 30.0)
			t += 1.0 / 30.0
		fx.release()
		fx.queue_free()
		a_node.queue_free()
		t_shield_node.queue_free()
		t_bare_node.queue_free()


func _run() -> void:
	for row in [["battery", "battery", "bolt"], ["lance", "lance", "beam"], ["gauss", "gauss", "bolt"]]:
		var log := _miss(row[0], row[1])
		var carried := log.filter(func(e): return e["how"] == "carry")
		_check(carried.size() == 2 and carried.all(func(e): return e["kind"] == row[2] and float(e["past"]) >= 2.4 * float(e["hull"])),
			"%s misses carry %s-style past the target at least 2.4 hull lengths (%s)" % [row[0], row[2], str(carried.map(func(e): return snappedf(float(e["past"]) / float(e["hull"]), 0.01)))])
		_check(not log.any(func(e): return e["how"] == "self_destruct"), "%s misses never self-destruct" % row[0])
	for row in [["torp", "torp"], ["torp", "htorp"], ["torp", "startorp"]]:
		var log := _miss(row[0], row[1])
		var carried := log.filter(func(e): return e["how"] == "carry")
		var blasts := log.filter(func(e): return e["how"] == "self_destruct")
		_check(carried.size() == 2 and carried.all(func(e): return float(e["past"]) >= 1.1 * float(e["hull"]) and float(e["past"]) <= 1.7 * float(e["hull"])),
			"%s misses fly a short way past (1.1 to 1.7 hull lengths)" % row[1])
		_check(blasts.size() == 2, "%s misses self-destruct in the air, one burst each (%d)" % [row[1], blasts.size()])
		var burst := _miss(row[0], row[1], {"burst": true})
		var near_bursts := burst.filter(func(e): return e["how"] == "near_miss_burst")
		_check(not burst.any(func(e): return e["how"] == "self_destruct") and near_bursts.size() == 2,
			"%s Spread Pattern burst (issue 4127) detonates a real warhead burst at pass point, never vanishes silently (%d)" % [row[1], near_bursts.size()])
	var pd := _miss("torp", "torp", {"pd": 2})
	_check(not pd.any(func(e): return e["how"] in ["carry", "self_destruct", "near_miss_burst"]), "point defence intercepts keep their own end")
	_check_range1_arc_clamping()
	_check_standalone_and_aoe_and_status()
	print("MISS_CARRY failures=%d" % failures)
	quit(0 if failures == 0 else 1)
