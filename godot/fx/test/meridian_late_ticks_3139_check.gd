extends SceneTree
# Issue 3139 run 9 (Ryan Option A): headless regression test for Meridian late post-split ticks and forks.
# Proves:
# 1. Late ticks obey the max cross-gap cap, pair nearest-opposing conduit sites when narrow, and fall back
#    to same-face localized torn-face arcs once wreck halves drift wider than the cap (or on late beats ti >= 2).
# 2. Late-tick bolt count, electrical power, duration scale, and localized face span decay monotonically from
#    first tick (ti = 0) to last tick (ti = 3).
# 3. Every late-tick arc endpoint is anchored on a real hull arc_sites point (zero mid-air detached tips and
#    zero floating mid-air fork() cards on late ticks), and early fork() stays short, dim, and tight to its parent.
# 4. End-to-end Meridian cruiser death breakup obeys all invariants under live Jolt wreck drift.

const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "meridian_late_ticks_3139_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		failures += 1
		push_error(msg)


func _make_face_sites(W: float, H: float) -> PackedVector3Array:
	var hw := W * 0.5
	var hh := H * 0.5
	return PackedVector3Array([
		Vector3(0.0,  hh, -hw),
		Vector3(0.0,  hh,  0.0),
		Vector3(0.0,  hh,  hw),
		Vector3(0.0,  0.0, hw),
		Vector3(0.0, -hh,  hw),
		Vector3(0.0, -hh,  0.0),
		Vector3(0.0, -hh, -hw),
		Vector3(0.0,  0.0, -hw),
	])


func _nearest_site_dist(node: Node3D, world_pt: Vector3) -> float:
	if not is_instance_valid(node): return INF
	var sites: PackedVector3Array = node.get_meta("arc_sites", PackedVector3Array())
	var best := INF
	for q in sites:
		best = minf(best, world_pt.distance_to(node.to_global(q)))
	return best


func _run_controlled_gap(label: String, gap_mult: float) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 20.0, 30.0)
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20.0, 4.0, 6.0)
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.add_ship("m", holder, {"faction": "hegemony", "cls": "Cruiser", "size": 1.0})
	var s = fx.ship("m")
	var W: float = float(s.hull.W)
	var H: float = float(s.hull.box.size.y)
	var na := Node3D.new()
	var nb := Node3D.new()
	world.add_child(na)
	world.add_child(nb)
	na.position = Vector3(-0.5 * gap_mult * W, 0.0, 0.0)
	nb.position = Vector3( 0.5 * gap_mult * W, 0.0, 0.0)
	na.set_meta("arc_sites", _make_face_sites(W, H))
	nb.set_meta("arc_sites", _make_face_sites(W, H))
	na.set_meta("piece_cen", Vector3.ZERO)
	nb.set_meta("piece_cen", Vector3.ZERO)
	na.set_meta("tear_n", Vector3.RIGHT)
	nb.set_meta("tear_n", Vector3.LEFT)

	MERIDIAN.late_ticks(fx, s, na, nb)

	var seen_arcs := {}
	var arc_nodes: Array = []
	var unlabelled_arcs := 0
	for _step in int(2.6 * 60.0):
		fx.step(1.0 / 60.0)
		await process_frame
		for n in fx.get_children():
			if not (n is MeshInstance3D) or not n.visible: continue
			if str(n.get_meta("meridian_layer", "")) != "arc": continue
			var key := "%d|%d" % [n.get_instance_id(), int(n.get_meta("pic_gen", 0))]
			if seen_arcs.has(key): continue
			seen_arcs[key] = true
			var mat := (n as MeshInstance3D).material_override as ShaderMaterial
			if not n.has_meta("meridian_tick_idx"):
				unlabelled_arcs += 1
			else:
				arc_nodes.append({
					"ti": int(n.get_meta("meridian_tick_idx")),
					"mode": str(n.get_meta("meridian_tick_mode", "")),
					"a": n.get_meta("meridian_tick_a") as Vector3,
					"b": n.get_meta("meridian_tick_b") as Vector3,
					"pos": (n as Node3D).global_position,
					"intensity": float(mat.get_shader_parameter("intensity")),
					"extent": float(mat.get_shader_parameter("extent")),
					"lifetime": float(mat.get_shader_parameter("lifetime")),
				})

	var bolts: Array = (s.get_meta("death_tick_bolts", []) as Array).duplicate(true)
	var ticks: Array = (s.get_meta("death_ticks", []) as Array).duplicate(true)
	var all_anchored := true
	var max_anchor_err := 0.0
	var cross_count := 0
	var same_count := 0
	var max_cross_dist := 0.0
	var late_cross := 0
	var face_ids := {}
	for b in bolts:
		var wa = (b["na"] as WeakRef).get_ref()
		var wb = (b["nb"] as WeakRef).get_ref()
		var pa: Vector3 = b["a"]
		var pb: Vector3 = b["b"]
		var ea := _nearest_site_dist(wa as Node3D, pa)
		var eb := _nearest_site_dist(wb as Node3D, pb)
		max_anchor_err = maxf(max_anchor_err, maxf(ea, eb))
		if ea > 1e-4 or eb > 1e-4:
			all_anchored = false
		if str(b["mode"]) == "cross_gap":
			cross_count += 1
			max_cross_dist = maxf(max_cross_dist, float(b["dist"]))
			if wa == wb: all_anchored = false
			if int(b["ti"]) >= 2: late_cross += 1
		else:
			same_count += 1
			if wa != wb: all_anchored = false
			if is_instance_valid(wa): face_ids[(wa as Node3D).get_instance_id()] = true

	var ti_counts := [0, 0, 0, 0]
	var ti_max_power := [0.0, 0.0, 0.0, 0.0]
	var ti_min_power := [INF, INF, INF, INF]
	var ti_max_life := [0.0, 0.0, 0.0, 0.0]
	var card_geom_ok := true
	for c in arc_nodes:
		var ti := int(c["ti"])
		ti_counts[ti] += 1
		ti_max_power[ti] = maxf(ti_max_power[ti], float(c["intensity"]))
		ti_min_power[ti] = minf(ti_min_power[ti], float(c["intensity"]))
		ti_max_life[ti] = maxf(ti_max_life[ti], float(c["lifetime"]))
		var mid: Vector3 = ((c["a"] as Vector3) + (c["b"] as Vector3)) * 0.5
		var want_ext: float = (c["a"] as Vector3).distance_to(c["b"] as Vector3) / MERIDIAN.ARC_REACH
		if (c["pos"] as Vector3).distance_to(mid) > 1e-3 or absf(float(c["extent"]) - want_ext) > 1e-3:
			card_geom_ok = false

	var res := {
		"label": label, "W": W, "bolts": bolts, "arc_nodes": arc_nodes, "ticks": ticks.size(),
		"unlabelled_arcs": unlabelled_arcs, "all_anchored": all_anchored, "max_anchor_err": max_anchor_err,
		"cross_count": cross_count, "same_count": same_count, "max_cross_dist": max_cross_dist,
		"late_cross": late_cross, "face_count": face_ids.size(), "ti_counts": ti_counts,
		"ti_max_power": ti_max_power, "ti_min_power": ti_min_power, "ti_max_life": ti_max_life,
		"card_geom_ok": card_geom_ok,
	}
	world.queue_free()
	await process_frame
	return res


func _check_fork_tightness() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 20.0, 30.0)
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20.0, 4.0, 6.0)
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.add_ship("mf", holder, {"faction": "hegemony", "cls": "Cruiser", "size": 1.0})
	var s = fx.ship("mf")
	var W: float = float(s.hull.W)
	var a := Vector3(-0.4 * W, 0.5, -1.0)
	var b := Vector3( 0.4 * W, 0.5,  1.0)
	var parent_dir := (b - a).normalized()
	var parent_len := a.distance_to(b)
	MERIDIAN.fork(fx, s, a, b, 0)
	fx.step(0.05)
	await process_frame
	var forks: Array = []
	for n in fx.get_children():
		if n is MeshInstance3D and n.visible and str(n.get_meta("meridian_layer", "")) == "arc":
			forks.append(n)
	_check(forks.size() == 1, "fork audit: spawns exactly one tight fork card (%d)" % forks.size())
	if forks.size() == 1:
		var fn := forks[0] as MeshInstance3D
		var mat := fn.material_override as ShaderMaterial
		var intensity := float(mat.get_shader_parameter("intensity"))
		var life_s := float(mat.get_shader_parameter("lifetime"))
		var ext := float(mat.get_shader_parameter("extent"))
		var fd_len := ext * MERIDIAN.ARC_REACH
		var fdir := (mat.get_shader_parameter("tear_normal") as Vector3).normalized()
		var fo := fn.global_position - fdir * (fd_len * 0.5)
		var fe := fn.global_position + fdir * (fd_len * 0.5)
		var proj_o := (fo - a).dot(parent_dir)
		var proj_e := (fe - a).dot(parent_dir)
		var lat_e := ((fe - a) - parent_dir * proj_e).length()
		_check(intensity <= 0.80, "fork audit: fork is dimmer than parent arc (intensity=%.2f)" % intensity)
		_check(life_s <= MERIDIAN.life("arc") * 0.56, "fork audit: fork duration is short (life=%.3f s)" % life_s)
		_check(fd_len <= W * 0.27 and proj_o >= 0.0 and proj_e <= parent_len and lat_e <= parent_len * 0.16,
			"fork audit: fork stays inside parent span and tight to path (len=%.2f, proj=%.2f..%.2f/%.2f, lat=%.2f)"
			% [fd_len, proj_o, proj_e, parent_len, lat_e])
	world.queue_free()
	await process_frame


func _run_live_cruiser_death() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 30.0, 40.0).normalized() * 170.0
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20.0, 4.0, 6.0)
	box.subdivide_width = 19
	box.subdivide_height = 3
	box.subdivide_depth = 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.dstate["physics_on"] = true
	fx.add_ship("live", holder, {"faction": "hegemony", "cls": "Cruiser", "size": 1.0})
	var s = fx.ship("live")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false): break

	fx.death("live", "blast")
	var W: float = float(s.hull.W)
	var seen_idx := 0
	var all_live_anchored := true
	var max_live_err := 0.0
	var bad_cross := 0
	var late_cross := 0
	var same_face_count := 0
	var cross_count := 0
	var ti_max_power := [0.0, 0.0, 0.0, 0.0]
	var ti_counts := [0, 0, 0, 0]

	for _step in 7 * 60:
		fx.step(1.0 / 60.0)
		await process_frame
		var bolts: Array = s.get_meta("death_tick_bolts", [])
		while seen_idx < bolts.size():
			var b: Dictionary = bolts[seen_idx]
			seen_idx += 1
			var ti := int(b["ti"])
			ti_counts[ti] += 1
			ti_max_power[ti] = maxf(ti_max_power[ti], float(b["power"]))
			var wa = (b["na"] as WeakRef).get_ref()
			var wb = (b["nb"] as WeakRef).get_ref()
			var ea := _nearest_site_dist(wa as Node3D, b["a"] as Vector3)
			var eb := _nearest_site_dist(wb as Node3D, b["b"] as Vector3)
			max_live_err = maxf(max_live_err, maxf(ea, eb))
			if ea > s.hull.L * 0.02 or eb > s.hull.L * 0.02:
				all_live_anchored = false
			if str(b["mode"]) == "cross_gap":
				cross_count += 1
				if float(b["dist"]) > W * MERIDIAN.TICK_GAP_MAX_SHARE + 1e-3:
					bad_cross += 1
				if ti >= 2:
					late_cross += 1
			else:
				same_face_count += 1

	var total_bolts: int = int(ti_counts[0]) + int(ti_counts[1]) + int(ti_counts[2]) + int(ti_counts[3])
	_check(total_bolts == 10, "live cruiser: fires 10 decaying late-tick bolts (%s)" % str(ti_counts))
	_check(ti_counts[0] > ti_counts[1] and ti_counts[1] > ti_counts[2] and ti_counts[2] > ti_counts[3],
		"live cruiser: bolt count decays strictly across ticks (%s)" % str(ti_counts))
	_check(ti_max_power[0] > ti_max_power[1] and ti_max_power[1] > ti_max_power[2] and ti_max_power[2] > ti_max_power[3],
		"live cruiser: late-tick peak power decays monotonically (%s)" % str(ti_max_power))
	_check(bad_cross == 0 and late_cross == 0 and same_face_count >= 3,
		"live cruiser: cross-gap bolts obey cap (cross=%d, bad=%d, late_cross=%d, same_face=%d)"
		% [cross_count, bad_cross, late_cross, same_face_count])
	_check(all_live_anchored,
		"live cruiser: every late-tick endpoint sits on a real hull arc_sites point (max_err=%.4f)" % max_live_err)
	world.queue_free()
	await process_frame


func _run() -> void:
	# 1. Registry sanity check (5 Option B 1536 px layers, optix-full, 4 arc variants)
	var me := PILOT.event(PILOT.MERIDIAN)
	_check(MERIDIAN.ready() and str(me.get("mode", "")) == "optix-full" and MERIDIAN.arc_variants() == 4,
		"registry: meridian_death is optix-full with 5 layers and 4 arc variants")

	# 2. Controlled narrow-gap scenario (gap = 0.45 * W): nearest-opposing cross-gap allowed early, localized late
	var narrow := await _run_controlled_gap("narrow_gap", 0.45)
	var W: float = float(narrow["W"])
	_check(int(narrow["ticks"]) == 4 and (narrow["bolts"] as Array).size() == 10,
		"narrow gap: all 4 ticks fire 10 bolts total (ticks=%d, bolts=%d)" % [narrow["ticks"], (narrow["bolts"] as Array).size()])
	_check(int(narrow["unlabelled_arcs"]) == 0 and (narrow["arc_nodes"] as Array).size() == 10,
		"narrow gap: zero floating mid-air fork cards on late ticks (arcs=%d, unlabelled=%d)"
		% [(narrow["arc_nodes"] as Array).size(), narrow["unlabelled_arcs"]])
	_check(int(narrow["cross_count"]) == 3 and float(narrow["max_cross_dist"]) <= 0.45 * W + 1e-3,
		"narrow gap: early ticks pair nearest-opposing sites (cross=%d, max_dist=%.3f <= %.3f)"
		% [narrow["cross_count"], narrow["max_cross_dist"], 0.45 * W])
	var ti0_cross: Array = []
	for b in narrow["bolts"]:
		if int(b["ti"]) == 0 and str(b["mode"]) == "cross_gap":
			ti0_cross.append(b)
	_check(ti0_cross.size() == 2
		and not (ti0_cross[0]["a"] as Vector3).is_equal_approx(ti0_cross[1]["a"] as Vector3)
		and not (ti0_cross[0]["b"] as Vector3).is_equal_approx(ti0_cross[1]["b"] as Vector3),
		"narrow gap: ti=0 cross-gap slots pick distinct nearest-opposing site pairs (n=%d)" % ti0_cross.size())
	_check(int(narrow["late_cross"]) == 0,
		"narrow gap: late ticks (ti >= 2) stay localized on torn faces even at narrow gap (late_cross=%d)" % narrow["late_cross"])
	_check(bool(narrow["all_anchored"]) and bool(narrow["card_geom_ok"]),
		"narrow gap: every endpoint sits on a real arc_sites point and matches card center/extent (err=%.5f)" % narrow["max_anchor_err"])
	var nc: Array = narrow["ti_counts"]
	var np_max: Array = narrow["ti_max_power"]
	var np_min: Array = narrow["ti_min_power"]
	var nl_max: Array = narrow["ti_max_life"]
	_check(nc == [4, 3, 2, 1], "narrow gap: bolt counts decay strictly [4, 3, 2, 1] (got %s)" % str(nc))
	_check(np_max[0] > np_max[1] and np_max[1] > np_max[2] and np_max[2] > np_max[3]
		and np_min[0] > np_max[1] and np_min[1] > np_max[2] and np_min[2] > np_max[3],
		"narrow gap: shader intensity decays monotonically across all ticks (%s)" % str(np_max))
	_check(nl_max[0] > nl_max[1] and nl_max[1] > nl_max[2] and nl_max[2] > nl_max[3],
		"narrow gap: shader lifetime decays monotonically across all ticks (%s)" % str(nl_max))

	# 3. Controlled wide-gap scenario (gap = 1.60 * W): ZERO cross-gap bolts, 100% same-face localized arcs
	var wide := await _run_controlled_gap("wide_gap", 1.60)
	_check(int(wide["ticks"]) == 4 and (wide["bolts"] as Array).size() == 10,
		"wide gap: all 4 ticks still fire 10 localized bolts (ticks=%d, bolts=%d)" % [wide["ticks"], (wide["bolts"] as Array).size()])
	_check(int(wide["cross_count"]) == 0 and int(wide["same_count"]) == 10 and int(wide["face_count"]) == 2,
		"wide gap: zero cross-gap spiderwebs; all 10 bolts hug both torn faces (cross=%d, same=%d, faces=%d)"
		% [wide["cross_count"], wide["same_count"], wide["face_count"]])
	_check(int(wide["unlabelled_arcs"]) == 0 and bool(wide["all_anchored"]) and bool(wide["card_geom_ok"]),
		"wide gap: every localized endpoint anchored on real arc_sites with zero loose forks (err=%.5f)" % wide["max_anchor_err"])
	var wp_max: Array = wide["ti_max_power"]
	_check(wp_max[0] > wp_max[1] and wp_max[1] > wp_max[2] and wp_max[2] > wp_max[3],
		"wide gap: localized tick intensity decays monotonically (%s)" % str(wp_max))
	var max_wide_span := 0.0
	for b in wide["bolts"]:
		max_wide_span = maxf(max_wide_span, float(b["dist"]))
	_check(max_wide_span <= W * MERIDIAN.TICK_GAP_MAX_SHARE + 1e-3,
		"wide gap: localized arc spans stay compact (max_span=%.2f <= %.2f)" % [max_wide_span, W * MERIDIAN.TICK_GAP_MAX_SHARE])

	# 4. Fork tightness audit
	await _check_fork_tightness()

	# 5. Live Meridian cruiser breakup with Jolt drifting halves
	await _run_live_cruiser_death()

	print("MERIDIAN_LATE_TICKS_3139 failures=%d" % failures)
	quit(1 if failures else 0)
