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
		# issue 4197: the burst's shock ring is the baked hoop, drawn when the round goes off, at the pass point
		var lit: bool = fx._lev.size() > lights_before and fx.pools["rng"].emitted == rings_before
		var hoops := 0
		for row in rows:
			while fx.now < float(row["t"]) + 0.02:
				fx.step(1.0 / 60.0)
			for n in fx.get_children():
				if n is MeshInstance3D and n.visible and str(n.get_meta("pic_key", "")) == "wgas|lw_muzzle_ring" and n.global_position.distance_to(row["p"]) < 0.01:
					hoops += 1
		_check(lit and hoops >= 2, "%s Spread Pattern burst emits real warhead light and a baked shock hoop (lights +%d, hoops %d)" % [weapon_id, fx._lev.size() - lights_before, hoops])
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
		var arc_violations := 0
		var horiz_violations := 0
		var box_crossings := 0
		var mesh_crossings := 0
		var backward := 0
		var rebent := 0
		var max_deg := 0.0
		var max_horiz_deg := 0.0
		var max_arc_deg := 0.0
		for pose in poses:
			var fx = FX.new()
			root.add_child(fx)
			fx.manual = true
			fx.setup({"quality": "low"})
			var a_yaw := -PI * 0.5 if arc == "P" else 0.0
			var a_node := _ship(fx, "A", pose["from_pos"], fac, Vector3(14.5, 2.6, 4.2), a_yaw)
			var t_node := _ship(fx, "B", pose["at"], "hullbreakers", Vector3(34.6, 5.0, 9.0), pose["yaw"])
			var Aship = fx.ship("A")
			var Tship = fx.ship("B")
			var to_c: Vector3 = Tship.to_world(Tship.hull.c)
			var inv: Transform3D = Tship.xf().affine_inverse()
			var bounds: AABB = Tship.hull.box
			var arc_axis := Vector3.ZERO
			if arc == "F":
				arc_axis = Aship.dir_world(Vector3(1, 0, 0)).normalized()
			elif arc == "P":
				arc_axis = Aship.dir_world(Vector3(0, 0, 1)).normalized()
				if arc_axis.dot((to_c - Aship.to_world(Aship.hull.c)).normalized()) < 0.0:
					arc_axis = -arc_axis
			var horiz_cap := 16.0 if arc == "F" else (20.0 if arc in ["P", "S"] else 22.0)
			for s_idx in 60:
				fx.rng.seed = 4127 + s_idx * 97
				var r: Dictionary = fx.volley("A", kind, "B", {"weapon_id": wid, "arc": arc, "shots": [false], "hits": []})
				var muzzles: Array = r.get("muzzles", [])
				var points: Array = r.get("points", [])
				if muzzles.is_empty() or points.is_empty():
					arc_violations += 1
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
				if horiz_deg > horiz_cap + 0.5:
					horiz_violations += 1
				if not arc_axis.is_zero_approx():
					var arc_deg := rad_to_deg(acos(clampf(ray.dot(arc_axis), -1.0, 1.0)))
					max_arc_deg = maxf(max_arc_deg, arc_deg)
					if arc_deg > 60.5:
						arc_violations += 1
				if pose["name"] in ["broadside", "angled"] and ang_deg > 42.5:
					arc_violations += 1
				if ray.dot(nom) <= 0.0 or (end_p - from_p).dot(nom) <= 0.0:
					backward += 1
				# Hull box AND triangle mesh clearance from muzzle to carried end point.
				var lf := inv * from_p
				var le := inv * end_p
				var ld := (inv.basis * ray).normalized()
				if bounds.intersects_segment(lf, le) != null:
					box_crossings += 1
				if Tship.hull.tm != null and not Tship.hull.ray(lf, ld).is_empty():
					mesh_crossings += 1
				# Direct _target + carry ray alignment (zero re-bend in miss.gd carry).
				var direct_hint := {"arc": arc, "fixed": arc != "T", "lk": WEAP.look_of(kind, wid, fac),
					"wid": wid, "mount_dir": nom, "arc_axis": arc_axis,
					"arc_half": deg_to_rad(60.5) if not arc_axis.is_zero_approx() else PI}
				var tg := WEAP._target(fx, Tship, to_c, from_p, false, {}, -1, 1.0, {}, null, {}, false, false, false, Vector3.INF, direct_hint)
				var pass_p: Vector3 = tg["pass"]
				if (pass_p - from_p).dot(nom) <= 0.0:
					backward += 1
				if bounds.intersects_segment(lf, inv * pass_p) != null:
					box_crossings += 1
				var pass_dir := (pass_p - from_p).normalized()
				MISS.carry(fx, WEAP, WEAP.look_of(kind, wid, fac), tg, from_p, Tship, {})
				var carry_dir := ((tg["p"] as Vector3) - from_p).normalized()
				if rad_to_deg(acos(clampf(carry_dir.dot(pass_dir), -1.0, 1.0))) > 0.5:
					rebent += 1
			# Near-miss Spread Pattern torpedoes at range-1 must never cross the boss hull to detonate on its far side.
			if kind == "torp":
				var br: Dictionary = fx.volley("A", kind, "B", {"weapon_id": wid, "arc": arc, "shots": [false], "hits": [], "burst": true})
				var b_muz: Array = br.get("muzzles", [])
				var b_pts: Array = br.get("points", [])
				if not b_muz.is_empty() and not b_pts.is_empty():
					var b_from: Vector3 = b_muz[0]["p"]
					var b_pass: Vector3 = b_pts[0]
					if bounds.intersects_segment(inv * b_from, inv * b_pass) != null or bounds.has_point(inv * b_pass):
						box_crossings += 1
			fx.release()
			fx.queue_free()
			a_node.queue_free()
			t_node.queue_free()
		_check(arc_violations == 0 and horiz_violations == 0 and box_crossings == 0 and mesh_crossings == 0 and backward == 0 and rebent == 0,
			"%s (%s, arc %s) range-1 vs 2-hex boss: 0 box/mesh crossings, 0 arc/horiz violations, 0 backward, 0 rebends (max3D=%.1f, maxHoriz=%.1f, maxArc=%.1f)"
			% [label, fac, arc, max_deg, max_horiz_deg, max_arc_deg])


func _tapered_barge(fx, id: String, at: Vector3, faction: String, yaw := 0.0) -> Node3D:
	# Realistic 12.4-unit-tall Battle-barge (34.6 x 12.4 x 13.5) tapered mesh proxy:
	# combined AABB is 34.6 x 12.4 x 13.5, while the narrow dorsal citadel and tapered bow/stern
	# leave open triangle-mesh clearance that AABB-only checks reject at range-1.
	var node := Node3D.new()
	root.add_child(node)
	node.global_position = at
	node.rotation.y = yaw
	var specs := [
		[Vector3(34.6, 2.8, 4.4), Vector3(0.0, 0.0, 0.0)],
		[Vector3(24.0, 4.8, 10.0), Vector3(0.0, 0.0, 0.0)],
		[Vector3(12.0, 12.4, 4.6), Vector3(-2.0, 0.0, 0.0)],
		[Vector3(18.0, 3.8, 13.5), Vector3(0.0, 0.0, 0.0)],
	]
	var meshes: Array = []
	for sp in specs:
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = sp[0]
		mi.mesh = box
		mi.position = sp[1]
		node.add_child(mi)
		meshes.append(mi)
	fx.add_ship(id, node, {"meshes": meshes, "shielded": true, "faction": faction})
	return node


func _check_tall_battle_barge_mesh_fallback() -> void:
	# Issue 4127 Round 2: realistic 12.4-unit-tall Battle-barge (34.6 x 12.4 x 13.5) tapered mesh proxy
	# at ultra-close range-1 poses where AABB clearance fails and the fallback mesh scan must clear
	# torpedoes (V16_37), Oath Lance (V17_37), broadsides, and Pulsar with 0 mesh crossings.
	var cases := [
		["sunward", "torp", "torp", "F", "V16_37 Torpedo"],
		["sunward", "lance", "lance", "F", "V17_37 Oath Lance"],
		["sunward", "battery", "hbattery", "P", "Broadside Battery"],
		["glasswrights", "lance", "pulsar", "F", "Pulsar"],
	]
	var poses := [
		{"name": "broadside_r1", "at": Vector3(0, 0, 0), "yaw": PI * 0.5, "from_pos": Vector3(-16.5, 0, 0)},
		{"name": "angled_r1", "at": Vector3(0, 0, 0), "yaw": PI * 0.25, "from_pos": Vector3(-20.5, 0, 2.5)},
		{"name": "bow_r1", "at": Vector3(0, 0, 0), "yaw": 0.0, "from_pos": Vector3(-26.0, 0, 1.5)},
	]
	for spec in cases:
		var fac: String = spec[0]
		var kind: String = spec[1]
		var wid: String = spec[2]
		var arc: String = spec[3]
		var label: String = spec[4]
		var mesh_crossings := 0
		var arc_violations := 0
		var backward := 0
		var bad_burst := 0
		var max_arc_deg := 0.0
		for pose in poses:
			var fx = FX.new()
			root.add_child(fx)
			fx.manual = true
			fx.setup({"quality": "low"})
			var a_yaw := -PI * 0.5 if arc == "P" else 0.0
			var a_node := _ship(fx, "A", pose["from_pos"], fac, Vector3(14.5, 2.6, 4.2), a_yaw)
			var t_node := _tapered_barge(fx, "BARGE", pose["at"], "hullbreakers", pose["yaw"])
			var Aship = fx.ship("A")
			var Tship = fx.ship("BARGE")
			var to_c: Vector3 = Tship.to_world(Tship.hull.c)
			var inv: Transform3D = Tship.xf().affine_inverse()
			var bounds: AABB = Tship.hull.box
			var arc_axis := Vector3.ZERO
			if arc == "F":
				arc_axis = Aship.dir_world(Vector3(1, 0, 0)).normalized()
			elif arc == "P":
				arc_axis = Aship.dir_world(Vector3(0, 0, 1)).normalized()
				if arc_axis.dot((to_c - Aship.to_world(Aship.hull.c)).normalized()) < 0.0:
					arc_axis = -arc_axis
			for s_idx in 40:
				fx.rng.seed = 6127 + s_idx * 53
				var r: Dictionary = fx.volley("A", kind, "BARGE", {"weapon_id": wid, "arc": arc, "shots": [false], "hits": []})
				var muzzles: Array = r.get("muzzles", [])
				var points: Array = r.get("points", [])
				if muzzles.is_empty() or points.is_empty():
					arc_violations += 1
					continue
				var from_p: Vector3 = muzzles[0]["p"]
				var end_p: Vector3 = points[0]
				var nom: Vector3 = (to_c - from_p).normalized()
				var ray: Vector3 = (end_p - from_p).normalized()
				if not arc_axis.is_zero_approx():
					var arc_deg := rad_to_deg(acos(clampf(ray.dot(arc_axis), -1.0, 1.0)))
					max_arc_deg = maxf(max_arc_deg, arc_deg)
					if arc_deg > 60.5:
						arc_violations += 1
				if ray.dot(nom) <= 0.0 or (end_p - from_p).dot(nom) <= 0.0:
					backward += 1
				var lf := inv * from_p
				var ld := (inv.basis * ray).normalized()
				if Tship.hull.tm != null and not Tship.hull.ray(lf, ld).is_empty():
					mesh_crossings += 1
			if kind == "torp":
				var br: Dictionary = fx.volley("A", kind, "BARGE", {"weapon_id": wid, "arc": arc, "shots": [false], "hits": [], "burst": true})
				var b_muz: Array = br.get("muzzles", [])
				var b_pts: Array = br.get("points", [])
				if not b_muz.is_empty() and not b_pts.is_empty():
					var b_from: Vector3 = b_muz[0]["p"]
					var b_pass: Vector3 = b_pts[0]
					var b_nom := (to_c - b_from).normalized()
					if (b_pass - b_from).dot(b_nom) <= 0.0 or bounds.has_point(inv * b_pass):
						bad_burst += 1
			fx.release()
			fx.queue_free()
			a_node.queue_free()
			t_node.queue_free()
		_check(mesh_crossings == 0 and arc_violations == 0 and backward == 0 and bad_burst == 0,
			"%s vs 12.4-tall tapered Battle-barge: mesh_crossings=%d arc_violations=%d (maxArc=%.1f deg <= 60.5) backward=%d bad_burst=%d"
			% [label, mesh_crossings, arc_violations, max_arc_deg, backward, bad_burst])


func _check_point_blank_and_arc_edge() -> void:
	# Issue 4127 Round 1 review regressions:
	# 1. Muzzle inside target AABB at (-17, 0, 0) and (-19, 0, 0) must steer strictly forward (dot > 0.7), never 178 deg backward.
	# 2. Edge-of-arc fixture at (-5, 0, -8.66) must stay strictly <= 60.5 deg from forward arc_axis AND clear target hull.
	var fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	var t_node := _ship(fx, "BOSS", Vector3(0, 0, 0), "hullbreakers", Vector3(34.6, 5.0, 9.0), 0.0)
	var Tship = fx.ship("BOSS")
	var to_c: Vector3 = Tship.to_world(Tship.hull.c)
	var inv: Transform3D = Tship.xf().affine_inverse()
	var bounds: AABB = Tship.hull.box

	for test_from in [Vector3(-17.0, 0.0, 0.0), Vector3(-19.0, 0.0, 0.0)]:
		var a_node := _ship(fx, "M_IN", test_from, "meridian", Vector3(18.0, 3.2, 5.2), 0.0)
		var Aship = fx.ship("M_IN")
		var fwd_axis: Vector3 = Aship.dir_world(Vector3(1, 0, 0)).normalized()
		var bad_dot := 0
		var bad_arc := 0
		var bad_pass := 0
		var bad_cross := 0
		var min_in_dot := 1.0
		var max_arc := 0.0
		for i in 40:
			fx.rng.seed = 9001 + i * 31
			var hint := {"arc": "F", "fixed": true, "lk": "ion", "wid": "ion",
				"mount_dir": fwd_axis, "arc_axis": fwd_axis, "arc_half": deg_to_rad(60.5)}
			# Test both the raw position and the ship's bow muzzle (deep inside target box) plus full volley.
			var muzzle_p: Vector3 = test_from if i % 2 == 0 else Aship.to_world(Vector3(9.0, 0.0, 0.0))
			var is_inside := bounds.has_point(inv * muzzle_p)
			var tg := WEAP._target(fx, Tship, to_c, muzzle_p, false, {}, -1, 1.0, {}, null, {}, false, false, false, Vector3.INF, hint)
			MISS.carry(fx, WEAP, "ion", tg, muzzle_p, Tship, {})
			var ray: Vector3 = (tg["dir"] as Vector3).normalized()
			var pass_p: Vector3 = tg["pass"]
			var end_p: Vector3 = tg["p"]
			var d_fwd := ray.dot(fwd_axis)
			var a_deg := rad_to_deg(acos(clampf(d_fwd, -1.0, 1.0)))
			max_arc = maxf(max_arc, a_deg)
			if is_inside:
				min_in_dot = minf(min_in_dot, d_fwd)
				if d_fwd <= 0.7:
					bad_dot += 1
			else:
				if d_fwd <= 0.0:
					bad_dot += 1
				if bounds.intersects_segment(inv * muzzle_p, inv * end_p) != null:
					bad_cross += 1
				if Tship.hull.tm != null and not Tship.hull.ray(inv * muzzle_p, (inv.basis * ray).normalized()).is_empty():
					bad_cross += 1
			if a_deg > 60.5:
				bad_arc += 1
			if (pass_p - muzzle_p).dot(fwd_axis) <= 0.0 or bounds.has_point(inv * pass_p):
				bad_pass += 1
		# Also verify full volley() path for Meridian Battleship Ion Lance bow-on at this point-blank pose.
		var vr: Dictionary = fx.volley("M_IN", "lance", "BOSS", {"weapon_id": "ion", "arc": "F", "shots": [false], "hits": []})
		var vmuz: Array = vr.get("muzzles", [])
		var vpts: Array = vr.get("points", [])
		if not vmuz.is_empty() and not vpts.is_empty():
			var vray := ((vpts[0] as Vector3) - (vmuz[0]["p"] as Vector3)).normalized()
			var vdot := vray.dot(fwd_axis)
			min_in_dot = minf(min_in_dot, vdot)
			max_arc = maxf(max_arc, rad_to_deg(acos(clampf(vdot, -1.0, 1.0))))
			if vdot <= 0.7:
				bad_dot += 1
		_check(bad_dot == 0 and bad_arc == 0 and bad_pass == 0 and bad_cross == 0,
			"point-blank / muzzle-inside-box fixture %s: 0 backward/low-dot rays (minInDot=%.3f), 0 arc breaches (maxArc=%.1f deg), 0 bad pass, 0 outside crossings"
			% [str(test_from), min_in_dot, max_arc])
		fx.remove_ship("M_IN")
		a_node.queue_free()

	# Edge-of-arc fixture (-5, 0, -8.66): forward vector to (0, 0, 0) is right at 60.0 deg from +X arc_axis.
	var edge_from := Vector3(-5.0, 0.0, -8.66)
	var edge_axis := Vector3(1.0, 0.0, 0.0)
	var edge_targets := [
		["cruiser", Vector3(12.0, 2.5, 4.0)],
		["boss", Vector3(34.6, 5.0, 9.0)],
	]
	for et in edge_targets:
		var et_node := _ship(fx, "ET_" + et[0], Vector3(0, 0, 0), "hullbreakers", et[1], 0.0)
		var EtShip = fx.ship("ET_" + et[0])
		var et_c: Vector3 = EtShip.to_world(EtShip.hull.c)
		var et_inv: Transform3D = EtShip.xf().affine_inverse()
		var et_box: AABB = EtShip.hull.box
		var edge_arc_bad := 0
		var edge_box_bad := 0
		var edge_mesh_bad := 0
		var edge_back_bad := 0
		var edge_max_arc := 0.0
		for i in 50:
			fx.rng.seed = 7700 + i * 19
			var hint := {"arc": "F", "fixed": true, "lk": "lance", "wid": "lance",
				"mount_dir": edge_axis, "arc_axis": edge_axis, "arc_half": deg_to_rad(60.5)}
			var tg := WEAP._target(fx, EtShip, et_c, edge_from, false, {}, -1, 1.0, {}, null, {}, false, false, false, Vector3.INF, hint)
			MISS.carry(fx, WEAP, "lance", tg, edge_from, EtShip, {})
			var end_p: Vector3 = tg["p"]
			var ray := (end_p - edge_from).normalized()
			var nom := (et_c - edge_from).normalized()
			var arc_deg := rad_to_deg(acos(clampf(ray.dot(edge_axis), -1.0, 1.0)))
			edge_max_arc = maxf(edge_max_arc, arc_deg)
			if arc_deg > 60.5:
				edge_arc_bad += 1
			if ray.dot(nom) <= 0.0:
				edge_back_bad += 1
			if et_box.intersects_segment(et_inv * edge_from, et_inv * end_p) != null:
				edge_box_bad += 1
			if EtShip.hull.tm != null and not EtShip.hull.ray(et_inv * edge_from, (et_inv.basis * ray).normalized()).is_empty():
				edge_mesh_bad += 1
		_check(edge_arc_bad == 0 and edge_box_bad == 0 and edge_mesh_bad == 0 and edge_back_bad == 0,
			"edge-of-arc (-5,0,-8.66) vs %s: 0 arc breaches (maxArc=%.2f deg <= 60.5), 0 box/mesh crossings, 0 backward"
			% [et[0], edge_max_arc])
		fx.remove_ship("ET_" + et[0])
		et_node.queue_free()

	fx.release()
	fx.queue_free()
	t_node.queue_free()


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

		# 1. standalone_hit reads the names the rules send (issue 4556: the gun or the source in "weapon", a trait or that
		# same name in "fx_look") instead of falling back to "auto" (shell w=1).
		fx.dstate["hit_log"] = []
		fx.standalone_hit("TS", {"hull": 12.0, "shield": 0.0, "weapon": "torp", "fx_look": "hellfire", "faction": "sunward"}, from_p, false)
		var spread_fams: Array = (fx.dstate.get("hit_log", []) as Array).map(func(e): return str(e["fam"]))
		_check("torp" in spread_fams and not ("shell" in spread_fams),
			"standalone_hit e_spread/torp uses torp explosion family, not auto shell (reduced=%s, fams=%s)" % [str(reduced), str(spread_fams)])

		fx.dstate["hit_log"] = []
		fx.standalone_hit("TB", {"hull": 10.0, "shield": 0.0, "weapon": "chain_boom", "fx_look": "chain_boom", "faction": "hullbreakers"}, from_p, false)
		var chain_fams: Array = (fx.dstate.get("hit_log", []) as Array).map(func(e): return str(e["fam"]))
		_check("torp" in chain_fams,
			"standalone_hit chain_boom uses heavy explosion family (reduced=%s, fams=%s)" % [str(reduced), str(chain_fams)])

		fx.dstate["hit_log"] = []
		fx.standalone_hit("TB", {"hull": 8.0, "shield": 0.0, "weapon": "doom", "fx_look": "gauss", "faction": "eclipse"}, from_p, false)
		var arc_fams: Array = (fx.dstate.get("hit_log", []) as Array).map(func(e): return str(e["fam"]))
		_check("lance" in arc_fams,
			"standalone_hit arcs_warm uses doom/lance energy family (reduced=%s, fams=%s)" % [str(reduced), str(arc_fams)])

		# 2. absorbed / force_fx still emit visible hull graze feedback on unshielded factions with ZERO shield ripples.
		var t_chorus_node := _ship(fx, "TC", Vector3(0, 0, -24), "chorus", Vector3(16, 3, 5), 0.0, false)
		for bare_id in ["TB", "TC"]:
			fx.dstate["hit_log"] = []
			var rings_before := _baked(fx)
			var ripples_before: int = fx.find_children("*shield_impact_ripple*", "MeshInstance3D", true, false).size()
			fx.standalone_hit(bare_id, {"hull": 0.0, "shield": 0.0, "absorbed": true, "aoe": "e_spread"}, from_p, false)
			var abs_log: Array = fx.dstate.get("hit_log", [])
			var ripples_after: int = fx.find_children("*shield_impact_ripple*", "MeshInstance3D", true, false).size()
			var had_shield_log := abs_log.any(func(e): return str(e.get("fam", "")) == "shield" or str(e.get("what", "")) == "ripple")
			_check(not abs_log.is_empty() and _baked(fx) > rings_before and ripples_after == ripples_before and not had_shield_log,
				"standalone_hit absorbed=true on unshielded %s renders hull graze with ZERO shield ripple (reduced=%s)" % [bare_id, str(reduced)])

		# Shielded faction with empty/broken shield pool (_shield_fraction == 0.0) also draws ZERO shield ripple on absorbed=true.
		ts._shield_fraction = 0.0
		fx.dstate["hit_log"] = []
		var empty_ripples_before: int = fx.find_children("*shield_impact_ripple*", "MeshInstance3D", true, false).size()
		fx.standalone_hit("TS", {"hull": 0.0, "shield": 0.0, "absorbed": true, "aoe": "e_spread"}, from_p, false)
		var empty_abs_log: Array = fx.dstate.get("hit_log", [])
		var empty_ripples_after: int = fx.find_children("*shield_impact_ripple*", "MeshInstance3D", true, false).size()
		var empty_had_shield := empty_abs_log.any(func(e): return str(e.get("fam", "")) == "shield" or str(e.get("what", "")) == "ripple")
		_check(not empty_abs_log.is_empty() and empty_ripples_after == empty_ripples_before and not empty_had_shield,
			"standalone_hit absorbed=true on broken/empty shield pool draws ZERO shield ripple (reduced=%s)" % str(reduced))
		ts._shield_fraction = -1.0

		# Null "aoe" and null optional keys must cause zero SCRIPT ERROR.
		fx.dstate["hit_log"] = []
		fx.standalone_hit("TB", {"hull": 6.0, "shield": 0.0, "aoe": null, "weapon": null, "absorbed": null, "force_fx": null}, from_p, false)
		_check(not (fx.dstate.get("hit_log", []) as Array).is_empty(),
			"standalone_hit handles aoe=null and null optional keys with zero script error (reduced=%s)" % str(reduced))

		fx.dstate["hit_log"] = []
		var rings_before_ffx := _baked(fx)
		fx.standalone_hit("TB", {"hull": 0.0, "shield": 0.0, "force_fx": true, "fx_look": "ion"}, from_p, false)
		var ffx_log: Array = fx.dstate.get("hit_log", [])
		_check(not ffx_log.is_empty() and _baked(fx) > rings_before_ffx,
			"standalone_hit force_fx=true with 0 hull/shield still renders feedback (reduced=%s)" % str(reduced))

		# Control: plain 0-damage hit without absorbed/force_fx/regenLock stays quiet.
		fx.dstate["hit_log"] = []
		var quiet = fx.standalone_hit("TB", {"hull": 0.0, "shield": 0.0, "crit": true}, from_p, false)
		_check(quiet == null and (fx.dstate.get("hit_log", []) as Array).is_empty(),
			"standalone_hit plain 0-damage hit without force_fx/absorbed stays quiet (reduced=%s)" % str(reduced))

		# 3. aoe_blast primitives for all 7 kinds (including camelCase aliases) plus freed Object / freed ship root safety.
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
			["pyre_nova", "sunward"],
			["station_fire", "sunward"],
		]:
			var l_before: int = fx._lev.size()
			var r_before := _baked(fx)
			var drawn_before: int = fx.pools["rng"].emitted
			WEAP.aoe_blast(fx, origin_p, targets, row[0], row[1])
			_check(fx._lev.size() > l_before and _baked(fx) > r_before and fx.pools["rng"].emitted == drawn_before,
				"aoe_blast(%s, %s) emits baked cards, no drawn ring, and light cleanly (reduced=%s)" % [row[0], row[1], str(reduced)])
		var aoe_rows: Array = (fx.dstate.get("hit_log", []) as Array).filter(func(e): return str(e.get("what", "")) == "aoe_blast")
		_check(aoe_rows.size() == 8,
			"aoe_blast logs all 8 invocations cleanly via ENCOUNTER_STATE hit_log (reduced=%s)" % str(reduced))

		# Freed Object, plain Node3D (no "gone" property), AND FxShip with freed root must cause zero SCRIPT ERROR and skip cleanly.
		var freed_obj := Node3D.new()
		freed_obj.free()
		var plain_node := Node3D.new()
		root.add_child(plain_node)
		var dead_root := _ship(fx, "DEAD_AOE", Vector3(20, 0, 20), "sunward", Vector3(12, 2, 3), 0.0, false)
		var dead_ship = fx.ship("DEAD_AOE")
		dead_root.free()
		fx.dstate["hit_log"] = []
		WEAP.aoe_blast(fx, origin_p, [freed_obj, plain_node, dead_ship, Vector3(14.0, 0.0, 0.0)], "e_spread", "sunward")
		var safe_rows: Array = (fx.dstate.get("hit_log", []) as Array).filter(func(e): return str(e.get("what", "")) == "aoe_blast")
		_check(safe_rows.size() == 1 and int(safe_rows[0].get("targets", -1)) == 1,
			"aoe_blast skips freed Object, plain Node3D, and ship wrapper with freed root cleanly (reduced=%s)" % str(reduced))
		plain_node.queue_free()

		# 4. fx_status_tick regen and status_apply_cue helpers across factions.
		# Unshielded factions (eclipse, chorus) MUST return false from shield_regen_pulse and emit ZERO shield FX.
		for fac: String in ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]:
			var is_shielded: bool = fac in ["sunward", "meridian", "hullbreakers", "glasswrights"]
			var s_node := _ship(fx, "S_" + fac, Vector3(30, 0, 0), fac, Vector3(14, 2.5, 4), 0.0, is_shielded)
			var s_ship = fx.ship("S_" + fac)
			var ls0: int = fx._lev.size()
			var rs0: int = fx.pools["rng"].emitted
			var hl0: int = (fx.dstate.get("hit_log", []) as Array).size()
			var sr_ok := STATUS.shield_regen_pulse(fx, s_ship, fac)
			if is_shielded:
				_check(sr_ok and fx._lev.size() > ls0 and fx.pools["rng"].emitted == rs0 and float(s_ship._shield_until) > fx.now,
					"shield_regen_pulse(%s) returns true and emits shield shimmer (reduced=%s)" % [fac, str(reduced)])
			else:
				_check((not sr_ok) and fx._lev.size() == ls0 and fx.pools["rng"].emitted == rs0
					and (fx.dstate.get("hit_log", []) as Array).size() == hl0,
					"shield_regen_pulse(%s) returns false and emits ZERO shield FX on unshielded faction (reduced=%s)" % [fac, str(reduced)])
			var l0: int = fx._lev.size()
			var r0 := _baked(fx)
			var drawn0: int = fx.pools["rng"].emitted
			STATUS.hull_regen_pulse(fx, s_ship, fac, 12.0)
			for st_kind in ["acid", "shred", "pyre", "burning"]:
				STATUS.status_apply_cue(fx, s_ship, st_kind)
			_check(fx._lev.size() > l0 and _baked(fx) > r0 and fx.pools["rng"].emitted == drawn0,
				"fx_status_tick hull_regen + status_apply_cue(%s) execute cleanly (reduced=%s)" % [fac, str(reduced)])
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
		t_chorus_node.queue_free()



# Issue 4197: baked pictures on screen now (pooled, or riding a ship). They replaced the code-drawn rings these rows counted.
func _baked(fx) -> int:
	fx._run_later()
	return root.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool:
		return m.visible and (m.has_meta("pic_key") or m.has_meta("lw_kind"))).size()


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
	_check_tall_battle_barge_mesh_fallback()
	_check_point_blank_and_arc_edge()
	_check_standalone_and_aoe_and_status()
	print("MISS_CARRY failures=%d" % failures)
	quit(0 if failures == 0 else 1)
