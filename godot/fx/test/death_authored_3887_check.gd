extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3887 (RULEBOOK 6.9a, R492; Ryan's three late-aftermath rules, Dec 9 2026 18:52 UTC): no code-drawn line, dot,
# ribbon or zig-zag is left in a ship death, and the late aftermath obeys the gap cap, monotonic decay and real-site anchors.
#   1. source: fx_death.gd, fx_death_beats.gd and layers/meridian.gd call none of the pooled code shapes (fx.rib, fx.spr,
#      fx.sprx, fx.spark, fx.stk, flight_streak); every piece kind the beats name has a packed authored atlas
#   2. full deaths, all six factions on a big box hull (12 s): no ribbon, no analytic spark streak and no glow, fleck or
#      ember sprite from the death; every logged piece is an authored atlas that queued; the late ember ticks and afterlife
#      pops step down in power and size; no secondary is bigger than the wreck's heat allows, and a cool one is calm;
#      the Hullbreaker cook-offs step down; the Meridian face pops step down and go calm; every late piece is anchored
#   3. the Hullbreaker tether on two drifting pieces: its strands root on real torn-face sites (never mid-gap) within the
#      gap cap, and once the gap outgrows the cap the cables snap early with sparks rooted on both faces
#   4. a non-Meridian arc strike (every faction's tint and tree, the Hegemony busbar): a close pair crosses on real sites,
#      a wide random pair is swapped for the nearest pair inside the cap, and with none it stays on one torn face
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const BOOK := preload("res://fx/layers/book.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FACTIONS := ["voidsworn", "hegemony", "corsair", "ithar", "deathless", "chorus"]
const LATE_ROLES := ["ember_tick", "after_ember", "tether_cable", "tether_snap", "arc_jump"]
const EPS := 1e-3
var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_authored_3887_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + why)
	if not ok:
		failures += 1
		push_error(why)


func _run() -> void:
	_source()
	for fac in FACTIONS:
		await _full_death(fac)
	await _tether()
	await _arcs()
	print("DEATH_AUTHORED_3887 failures=%d" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- 1. source

func _source() -> void:
	var shape := RegEx.create_from_string("\\bfx\\.(rib|spr|sprx|spark|stk|flight_streak|null_trace)\\s*\\(")
	for path in ["res://fx/fx_death.gd", "res://fx/fx_death_beats.gd", "res://fx/layers/meridian.gd"]:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		var hits: Array = []
		for i in lines.size():
			var code := lines[i].split("#")[0]
			if shape.search(code) != null: hits.append(i + 1)
		check(hits.is_empty(), "%s calls no code-drawn shape (lines %s)" % [path.get_file(), str(hits)])
	var kinds: Array = [BEATS.EMBER_KIND, BEATS.GATHER_KIND, BEATS.CABLE_KIND, BEATS.POP_KIND, BEATS.GLOW_KIND]
	for k in BEATS.THREAD_KIND.values() + BEATS.ARC_KIND.values():
		if str(k) != "" and not kinds.has(k): kinds.append(k)
	for k in kinds:
		check(BOOK.has(k), "authored atlas %s is packed" % k)
	check(MERIDIAN.ready(), "the Meridian busbar set is published")
	# rule 2's curve: full heat through COOL_FROM, then strictly down to its floor; at 3.5 to 4 s well under split heat
	var prev := 2.0
	var mono := true
	for i in 120:
		var v := BEATS.late(i * 0.1)
		if v > prev + 1e-6: mono = false
		prev = v
	check(mono and BEATS.late(0.0) == 1.0 and BEATS.late(3.5) < 0.3 and BEATS.late(4.0) < 0.25 and BEATS.late(30.0) == BEATS.COOL_FLOOR,
		"late() steps down monotonically (3.5 s %.2f, 4 s %.2f)" % [BEATS.late(3.5), BEATS.late(4.0)])


# ---------------------------------------------------------------- 2. full deaths

func _world() -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 30, 40)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.dstate["physics_on"] = true
	return [world, fx]


func _ship(fx, world: Node3D, sid: String, fac: String) -> Variant:
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	box.subdivide_width = 19
	box.subdivide_height = 3
	box.subdivide_depth = 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	fx.add_ship(sid, holder, {"faction": fac, "cls": "Cruiser", "size": 1.0})
	return fx.ship(sid)


func _full_death(fac: String) -> void:
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	var sid := "a_" + fac
	var s = _ship(fx, world, sid, fac)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false): break
	fx.spr_kinds = {}
	fx.rib_log = []
	fx.dstate["death_pieces"] = []
	var stk0: int = fx.pools["stk"].emitted
	fx.death(sid, "blast")
	for i in 12 * 60:
		fx.step(1.0 / 60.0)
		await process_frame
	var split: float = float(s.get_meta("death_split", fx.now))
	var rows: Array = (fx.dstate.get("death_pieces", []) as Array).filter(func(r): return r["ship"] in [sid, ""])
	check(fx.rib_log.is_empty(), "%s: no ribbon is drawn in the death (%d)" % [fac, fx.rib_log.size()])
	check(fx.pools["stk"].emitted == stk0, "%s: no analytic spark streak is drawn in the death (%d)" % [fac, fx.pools["stk"].emitted - stk0])
	var dots := 0
	for k in [fx.HOT_FLECK_SPRITE, SH.TICK_EMBER]:
		dots += int(fx.spr_kinds.get(k, 0))
	check(dots == 0, "%s: no fleck or ember sprite is drawn in the death (%d)" % [fac, dots])
	check(rows.all(func(r): return r["ok"] or not BOOK.has(str(r["kind"]))) and rows.all(func(r): return str(r["kind"]) == "meridian_arc" or BOOK.has(str(r["kind"]))),
		"%s: every logged piece is an authored atlas that queued (%d)" % [fac, rows.size()])
	# rule 3: every late piece is anchored on a real site
	var late_rows: Array = rows.filter(func(r): return r["role"] in LATE_ROLES)
	check(late_rows.all(func(r): return bool(r.get("anchored", false))), "%s: every late piece is anchored (%d)" % [fac, late_rows.size()])
	# rule 2: the late ember ticks and afterlife pops step down
	for role in ["ember_tick", "after_ember"]:
		var seq: Array = rows.filter(func(r): return r["role"] == role)
		seq.sort_custom(func(x, y): return float(x["at"]) < float(y["at"]))
		var down := true
		for i in range(1, seq.size()):
			if float(seq[i]["power"]) > float(seq[i - 1]["power"]) + EPS or float(seq[i]["size"]) > float(seq[i - 1]["size"]) + EPS:
				down = false
		var under := seq.all(func(r): return float(r["power"]) <= 1.5 * BEATS.late(float(r["at"]) - split) + EPS)
		check(down and under, "%s: %s steps down with the wreck's heat (%d)" % [fac, role, seq.size()])
	if fac == "voidsworn":
		check(rows.filter(func(r): return r["role"] == "ember_tick").size() >= 3, "voidsworn: the ember ticks fire as authored ember sprays")
	var secs: Array = s.get_meta("death_secondaries", [])
	var secs_ok := true
	for e in secs:
		var heat := BEATS.late(float(e[0]) - split)
		if float(e[1]) > 76.0 + 64.0 * heat + EPS or bool(e[2]) != (heat < 0.5): secs_ok = false
	check(secs_ok, "%s: no secondary is bigger than the wreck's heat allows, and a cool one is calm (%d)" % [fac, secs.size()])
	if fac == "corsair":
		var cook: Array = s.get_meta("death_cookoffs", [])
		check(cook.size() == 2 and float(cook[1][1]) < float(cook[0][1]) and bool(cook[1][2]),
			"corsair: the later cook-off is smaller and calm (%s)" % str(cook))
		check(BEATS.beats(s).has("tether_snap"), "corsair: the tether snaps")
		var cables: Array = rows.filter(func(r): return r["role"] == "tether_cable")
		check(not cables.is_empty() and cables.all(func(r): return float(r["span"]) <= float(r["cap"]) + EPS),
			"corsair: every cable strand stays inside the gap cap (%d)" % cables.size())
	if fac == "hegemony":
		var pops: Array = s.get_meta("death_face_pop_beats", [])
		var down := true
		for i in range(1, pops.size()):
			if float(pops[i][1]) > float(pops[i - 1][1]) + EPS: down = false
		check(pops.size() >= 4 and down and pops.slice(MERIDIAN.FACE_POP_CALM_FROM).all(func(e): return bool(e[2])),
			"hegemony: the face pops step down and go calm (%d)" % pops.size())
		var bolts: Array = s.get_meta("death_tick_bolts", [])
		var W: float = s.hull.W
		check(not bolts.is_empty() and bolts.all(func(b): return b["mode"] != "cross_gap" or float(b["dist"]) <= MERIDIAN.TICK_GAP_MAX_SHARE * W + EPS),
			"hegemony: late ticks cross only inside the gap cap (%d)" % bolts.size())
	if fac == "deathless":
		var imp: Array = rows.filter(func(r): return r["role"] == "implode")
		check(imp.size() == 2 and imp.all(func(r): return r["kind"] == BEATS.GATHER_KIND and r["ok"]),
			"deathless: the implosion is the authored gather (%d)" % imp.size())
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- 3. the tether

# Two stand-in wreck pieces whose torn faces face each other across `gap` (world units along x).
func _pieces(world: Node3D, gap: float) -> Array:
	var out: Array = []
	for side in [-1.0, 1.0]:
		var nd := Node3D.new()
		world.add_child(nd)
		nd.position = Vector3(side * (gap * 0.5 + 5.0), 0, 0)
		var sites := PackedVector3Array()
		for k in 6:
			sites.append(Vector3(-side * 5.0, 0.4 * (k % 2), -1.5 + 0.6 * k))
		nd.set_meta("face_sites", sites)
		nd.set_meta("arc_sites", sites)
		nd.set_meta("tear_site", Vector3(-side * 5.0, 0, 0))
		nd.set_meta("tear_n", Vector3(-side, 0, 0))
		out.append(nd)
	return out


func _tether() -> void:
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	var s = _ship(fx, world, "t_corsair", "corsair")
	var cap := BEATS.gap_cap(s)
	# a close gap: the strands root on the face sites and stay inside the cap; the snap roots on both faces
	var close := _pieces(world, cap * 0.3)
	fx.dstate["death_pieces"] = []
	for j in 9:
		BEATS._cables(fx, s, {}, weakref(close[0]), weakref(close[1]), Color(1, 0.4, 0.1), j == 8)
	var rows: Array = fx.dstate["death_pieces"]
	var cables: Array = rows.filter(func(r): return r["role"] == "tether_cable")
	var snaps: Array = rows.filter(func(r): return r["role"] == "tether_snap")
	var sa := BEATS.face_sites(close[0])
	var sb := BEATS.face_sites(close[1])
	var on_site := func(p: Vector3) -> bool:
		for q in sa + sb:
			if q.distance_to(p) < EPS: return true
		return false
	check(cables.size() == 3 * 2 * 2 and cables.all(func(r): return on_site.call(r["p"]) and float(r["span"]) <= cap + EPS),
		"tether: %d strands root on real face sites inside the cap" % cables.size())
	var mid: Vector3 = ((close[0] as Node3D).global_position + (close[1] as Node3D).global_position) * 0.5
	check(snaps.size() == 4 and snaps.all(func(r): return on_site.call(r["p"]) and (r["p"] as Vector3).distance_to(mid) > cap * 0.1),
		"tether: the snap's %d spark sprays root on both torn faces, not the empty mid-gap" % snaps.size())
	check(BEATS.beats(s).has("tether_snap") and not BEATS.beats(s).has("tether_cap"), "tether: a close snap is the planned one")
	# a wide gap: the cables snap at once (rule 1), they never stretch over it
	var s2 = _ship(fx, world, "t_corsair2", "corsair")
	var wide := _pieces(world, cap * 2.5)
	fx.dstate["death_pieces"] = []
	BEATS._cables(fx, s2, {}, weakref(wide[0]), weakref(wide[1]), Color(1, 0.4, 0.1), false)
	BEATS._cables(fx, s2, {}, weakref(wide[0]), weakref(wide[1]), Color(1, 0.4, 0.1), false)
	var rows2: Array = fx.dstate["death_pieces"]
	check(rows2.filter(func(r): return r["role"] == "tether_cable").is_empty() and BEATS.beats(s2).has("tether_cap")
		and rows2.filter(func(r): return r["role"] == "tether_snap").size() == 4,
		"tether: a gap wider than the cap snaps early and draws no strand across it")
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- 4. non-Meridian arcs

func _arcs() -> void:
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	for fac in FACTIONS:
		var s = _ship(fx, world, "r_" + fac, fac)
		var cap := BEATS.gap_cap(s)
		# a close pair: crosses on the two real sites
		var close := _pieces(world, cap * 0.4)
		var a: Vector3 = BEATS.face_sites(close[0])[2]
		var b: Vector3 = BEATS.face_sites(close[1])[2]
		var st: int = fx.rng.state
		var sd: int = fx.rng.seed
		fx.dstate["death_pieces"] = []
		var used: Array = BEATS.arc_jump(fx, s, close[0], close[1], a, b)
		var rows: Array = fx.dstate["death_pieces"]
		check(fx.rng.state == st and fx.rng.seed == sd, "%s arc: draws nothing from the shared stream and keeps its seed" % fac)
		var want := "meridian_arc" if fac == "hegemony" else str(BEATS.ARC_KIND[fac])
		check(used[2] == "cross_gap" and used[0] == a and used[1] == b and not rows.is_empty()
			and rows.all(func(r): return r["kind"] == want and float(r["gap"]) <= cap + EPS and (r["kind"] == "meridian_arc" or r["ok"])),
			"%s arc: a close pair crosses on its real sites with %s" % [fac, want])
		if fac != "hegemony":
			check(rows.all(func(r): return (r["p"] as Vector3).distance_to(a) < EPS or (r["p"] as Vector3).distance_to(b) < EPS)
				and rows.all(func(r): return float(r["size"]) * BEATS.TREE_SHARE <= cap * 0.5 + EPS),
				"%s arc: both trees root on a face and reach at most half the capped gap" % fac)
		# a wide random pair with a close pair available: swapped for the nearest pair inside the cap
		var far_a: Vector3 = BEATS.face_sites(close[0])[0]
		var far_b: Vector3 = BEATS.face_sites(close[1])[5]
		var moved := far_b + (far_b - far_a).normalized() * cap * 2.0
		var swapped: Array = BEATS.arc_jump(fx, s, close[0], close[1], far_a, moved)
		check(swapped[2] == "cross_gap" and (swapped[0] as Vector3).distance_to(swapped[1]) <= cap + EPS,
			"%s arc: a pair wider than the cap is swapped for the nearest pair inside it" % fac)
		# all far apart: stays on one torn face
		var wide := _pieces(world, cap * 3.0)
		fx.dstate["death_pieces"] = []
		var lone: Array = BEATS.arc_jump(fx, s, wide[0], wide[1], BEATS.face_sites(wide[0])[1], BEATS.face_sites(wide[1])[1])
		var rows3: Array = fx.dstate["death_pieces"]
		check(lone[2] == "same_face" and rows3.size() == 1 and (rows3[0]["p"] as Vector3).distance_to(BEATS.face_sites(wide[0])[1]) < EPS,
			"%s arc: with the pieces too far apart the strike stays on one torn face" % fac)
	world.queue_free()
	await process_frame
