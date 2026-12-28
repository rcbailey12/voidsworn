extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3887 (RULEBOOK 6.9a, R492; Ryan's three late-aftermath rules, Dec 9 2026 18:52 UTC): no code-drawn line, dot,
# ribbon or zig-zag is left in a ship death, and the late aftermath obeys the gap cap, monotonic decay and real-site anchors.
#   1. source: fx_death.gd, fx_death_beats.gd, layers/meridian.gd, layers/core.gd and layers/pilot.gd call none of the
#      pooled code shapes (fx.rib, fx.spr, fx.sprx, fx.spark, fx.stk, fx.shd, flight_streak, null_trace); every piece kind
#      the beats name has a packed authored atlas; the tear line, strain hairlines and cut-tell seam ribbon sample the
#      authored masks (assets/fx torn_seam, stress_hairline) and their shaders parse with them bound; the cooling curve
#      and release count step down
#   2. full deaths, all six factions on a big box hull (12 s): no ribbon, no analytic spark streak and no glow, fleck or
#      ember sprite; every logged piece is an authored atlas, the loom or the busbar; the ember ticks and afterlife pops
#      step down in power, size and count and ride their pieces; the secondaries never grow, keep the 75 px floor, go calm
#      under half heat and their light dims with the heat; the Hullbreaker tether's looms stay under the cable cap and it
#      snaps; the cook-offs step down; the Meridian face pops step down and go calm and its late ticks keep the gap cap;
#      the Eclipse implosion is Pick A's ten converging motes on the baked glow; every secondary books a dimming light and
#      draws its card at 75 px or more
#   2b. a Glasswright hull forced to a late snap vents its held joint under full heat (one BEATS.late curve)
#   3. the Hullbreaker tether on stand-in pieces: looms seated on real face sites inside 0.55 W, re-seated on both moving
#      sockets every frame; the planned snap sparks from the real sockets; ANY cable whose sockets part past the cap snaps
#      the whole tether on that frame, once and for good (no re-attach when the pieces swing back); a joint too wide at
#      the first strike never draws a strand; the strikes spend exactly the old ribbons' and snap streaks' draws; the
#      planned snap spends none
#   3b. the tether on real cut hulls (Neon on PR 3970: the C19_51 braid never read), the labelled v2 fixture (a middle
#      piece between two open joints, as label_lips) and the C19_51 export (v1 seams), killed as a Hullbreaker
#      Battle-barge: two looms seat on the first strike with no frame-0 snap, each socket on its piece's own face toward
#      the other (a labelled piece's face_sites_to, never its far cut) and the pair across the cut it opened; the planned
#      snap comes CABLE_HOLD after the bite clears (core_delay), the looms still live, lifted toward the camera with their
#      pixel floor and glow, 0.25 s past core_delay while the gap opens inside 0.55 W; pulled past 0.55 W the tether
#      snaps on that frame with sparks from both sockets, and it never re-attaches
#   4. arcs: a non-Meridian strike crosses only inside the gap cap on real sites (else swapped, else one face), spends the
#      old ribbon's and contact pop's two draws, its trees ride their own pieces; the Hegemony busbar (its fork with it) and the Meridian late
#      ticks are pinned to both moving sockets and retired past the cap; late ticks thin and dim; a sparse face omits an
#      overlong bolt while keeping issue 3139's fallback
#   5. pooled cards: a cooled core body never leaves its afterglow on the next take of the pool
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const BOOK := preload("res://fx/layers/book.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const CORE := preload("res://fx/layers/core.gd")
const SH := preload("res://fx/fx_shaders.gd")
const HULL := preload("res://fx/fx_hull.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const V2_FIXTURE := "res://fx/test/fixtures/destruct_v2_fixture.glb.gz"   # destruct_v2_selftest.py --godot-fixture
const A16_FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"      # the C19_51 export (death_seam_check.gd)
const FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]
const LATE_ROLES := ["ember_tick", "after_ember", "tether_cable", "tether_snap", "arc_jump"]
const EPS := 1e-3
const DEPTHS := [60.0, 170.0, 240.0]   # near, the battle camera, far (R3)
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
	_masks()
	for fac in FACTIONS:
		await _full_death(fac)
	await _tether()
	await _real_tether(V2_FIXTURE, 40.0, true)
	await _real_tether(A16_FIXTURE, -1.0, false)
	await _arcs()
	await _ticks()
	await _delayed_pane()
	await _pools()
	print("DEATH_AUTHORED_3887 failures=%d" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- 1. source

func _source() -> void:
	var shape := RegEx.create_from_string("\\bfx\\s*\\.\\s*(rib|spr|sprx|spark|stk|shd|flight_streak|null_trace)\\s*\\(")
	for path in ["res://fx/fx_death.gd", "res://fx/fx_death_beats.gd", "res://fx/layers/meridian.gd",
			"res://fx/layers/core.gd", "res://fx/layers/pilot.gd"]:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		var hits: Array = []
		for i in lines.size():
			var code := lines[i].split("#")[0]
			if shape.search(code) != null: hits.append(i + 1)
		check(hits.is_empty(), "%s calls no code-drawn shape (lines %s)" % [path.get_file(), str(hits)])
	var kinds: Array = [BEATS.EMBER_KIND, BEATS.POP_KIND, BEATS.GLOW_KIND, BEATS.MOTE_KIND]
	for k in BEATS.THREAD_KIND.values() + BEATS.ARC_KIND.values():
		if str(k) != "" and not kinds.has(k): kinds.append(k)
	for k in kinds:
		check(BOOK.has(k), "authored atlas %s is packed" % k)
	check(MERIDIAN.ready(), "the Meridian busbar set is published")
	# rule 2's curve: full heat through COOL_FROM, then strictly down to its floor; at 3.5 to 4 s well under split heat
	var prev := 2.0
	var mono := true
	var prev_n := 99
	for i in 120:
		var v := BEATS.late(i * 0.1)
		var n := BEATS.release_count(3, i * 0.1)
		if v > prev + 1e-6 or n > prev_n: mono = false
		prev = v
		prev_n = n
	check(mono and BEATS.late(0.0) == 1.0 and BEATS.late(3.5) < 0.3 and BEATS.late(4.0) < 0.25 and BEATS.late(30.0) == BEATS.COOL_FLOOR
		and BEATS.release_count(3, 0.0) == 3 and BEATS.release_count(3, 8.0) == 1,
		"late() and release_count() step down monotonically (3.5 s %.2f, 4 s %.2f, counts 3 to 1)" % [BEATS.late(3.5), BEATS.late(4.0)])
	check(is_equal_approx(BEATS.CABLE_CAP_SHARE, 0.55) and is_equal_approx(BEATS.GAP_CAP_SHARE, MERIDIAN.TICK_GAP_MAX_SHARE),
		"the tether cap is 0.55 W and the arc cap matches Meridian's 0.82 W")


# The seam, tear and hairline masks are authored textures, and no code-drawn line profile is left in their shaders.
func _masks() -> void:
	var tear: String = SH.TEAR
	var strain: String = SH.tear_strain_code()
	check(tear.contains("textureLod(seam_art, uv, 2.0)") and not tear.contains("smoothstep(w * 0.3, w, d)"),
		"the tear line's body samples the torn-seam mask (no analytic core and halo)")
	check(strain.contains("texture(hair_art") and not strain.contains("float dash"),
		"the strain hairlines sample the stress-crack mask (no code-cut dashes)")
	check(PILOT.SEAM_TELL.contains("texture(seam_art") and not PILOT.SEAM_TELL.contains("smoothstep(0.22, 1.0, abs(across))"),
		"the cut tell's seam ribbon samples the torn-seam mask")
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	var seam_tex: Texture2D = load(FX.SEAM_ART)
	var hair_tex: Texture2D = load(FX.HAIR_ART)
	var loom_tex: Texture2D = BEATS.loom_texture()
	check(seam_tex != null and hair_tex != null and loom_tex != null, "the torn-seam, stress-crack and loom masks load")
	for row in [[fx.mat(SH.TEAR, 1), "seam_art", seam_tex], [fx.mat(strain, 1), "hair_art", hair_tex],
			[fx.mat(strain, 1), "seam_art", seam_tex], [fx.mat(PILOT.SEAM_TELL, 1), "seam_art", seam_tex],
			[BEATS.loom_material(fx), "artwork", loom_tex]]:
		var m: ShaderMaterial = row[0]
		var names: Array = m.shader.get_shader_uniform_list().map(func(u): return str(u["name"]))
		check(names.has(row[1]) and m.get_shader_parameter(row[1]) == row[2],
			"%s parses and binds %s (%s)" % [m.shader.resource_name, row[1], str(row[2].resource_path).get_file()])
	var core_m: ShaderMaterial = CORE._material(fx)
	check(core_m.shader.get_shader_uniform_list().any(func(u): return str(u["name"]) == "afterglow"), "the core shader parses with afterglow")
	# R3: the secondary floor is held after the hull cap at the card's own view depth (Astra's case: a 75 px world cap at
	# depth 180 drew 70.95 px; lifted, it draws 75, and a larger card keeps its size)
	var code: String = core_m.shader.code
	var cap_at := code.find("size = min(size, max_extent);")
	var lift_at := code.find("size = max(size, px_world(floor_after_cap, -view_c.z, PROJECTION_MATRIX));")
	var cap75: float = 75.0 * DEATH.STAGING_UNITS_PER_PIXEL
	check(core_m.shader.get_shader_uniform_list().any(func(u): return str(u["name"]) == "floor_after_cap") and cap_at > 0
		and lift_at > cap_at and absf(CORE.drawn_px(cap75, 75.0, cap75, 0.0, 180.0) - 70.83) < 0.2
		and absf(CORE.drawn_px(cap75, 75.0, cap75, 75.0, 180.0) - 75.0) < EPS
		and absf(CORE.drawn_px(cap75 * 1.4, 75.0, 0.0, 75.0, 180.0) - 105.0 * 170.0 / 180.0) < 0.01,
		"the core shader lifts a capped card to floor_after_cap at its own depth, after the hull cap")
	world.queue_free()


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
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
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
	s.set_meta("death_vent_heat", [])
	s.set_meta("death_secondary_lights", [])
	s.set_meta("death_secondary_cards", [])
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
	check(rows.all(func(r): return str(r["kind"]) in ["meridian_arc", BEATS.LOOM_KIND] or (BOOK.has(str(r["kind"])) and r["ok"])),
		"%s: every logged piece is an authored atlas, the loom or the busbar, and it queued (%d)" % [fac, rows.size()])
	# rule 3: every late piece is anchored on a real site; the late sprays ride their pieces
	var late_rows: Array = rows.filter(func(r): return r["role"] in LATE_ROLES)
	check(late_rows.all(func(r): return bool(r.get("anchored", false))), "%s: every late piece is anchored (%d)" % [fac, late_rows.size()])
	var sprays: Array = rows.filter(func(r): return r["role"] in ["ember_tick", "after_ember", "tether_snap"])
	check(sprays.all(func(r): return bool(r.get("riding", false))), "%s: every late spray rides its wreck piece (%d)" % [fac, sprays.size()])
	# rule 2: the late ember ticks and afterlife pops step down (power, size, count)
	for role in ["ember_tick", "after_ember"]:
		var seq: Array = rows.filter(func(r): return r["role"] == role)
		seq.sort_custom(func(x, y): return float(x["at"]) < float(y["at"]))
		var down := true
		for i in range(1, seq.size()):
			if float(seq[i]["power"]) > float(seq[i - 1]["power"]) + EPS or float(seq[i]["size"]) > float(seq[i - 1]["size"]) + EPS:
				down = false
		# the release count steps down tick by tick (a tick's staggered sprays may interleave with the next tick's)
		var by_tick: Array = seq.duplicate()
		by_tick.sort_custom(func(x, y): return float(x.get("dt", 0.0)) < float(y.get("dt", 0.0)))
		for i in range(1, by_tick.size()):
			if int(by_tick[i].get("count", 1)) > int(by_tick[i - 1].get("count", 1)): down = false
		var under := seq.all(func(r): return float(r["power"]) <= 1.5 * BEATS.late(float(r["at"]) - split) + EPS)
		check(down and under, "%s: %s steps down with the wreck's heat (%d)" % [fac, role, seq.size()])
	if fac == "sunward":
		var ticks: Array = rows.filter(func(r): return r["role"] == "ember_tick")
		check(ticks.size() >= 3 and ticks.all(func(r): return int(r["count"]) == BEATS.release_count(3, float(r["dt"]))),
			"voidsworn: the ember ticks release fewer sprays as the iron cools (%d)" % ticks.size())
	# the secondaries: the 75 px floor, never bigger than the one before or than the heat allows, calm and dim when cool
	var secs: Array = s.get_meta("death_secondaries", [])
	var secs_ok := true
	for i in secs.size():
		var e: Array = secs[i]
		var heat := BEATS.late(float(e[0]) - split)
		if float(e[1]) < 76.0 - EPS or float(e[1]) > 76.0 + 64.0 * heat + EPS or bool(e[2]) != (heat < 0.5): secs_ok = false
		if i > 0 and float(e[1]) > float(secs[i - 1][1]) + EPS: secs_ok = false
		if i > 0 and float(e[0]) < float(secs[i - 1][0]) - EPS: secs_ok = false
	check(secs_ok, "%s: the secondaries never grow, keep the 75 px floor and go calm under half heat (%s)" % [fac,
		str(secs.map(func(e): return snappedf(float(e[1]), 0.1)))])
	# R2: every secondary books its light, Sunward included (no empty log), each at its base power times the wreck's heat
	var lights: Array = s.get_meta("death_secondary_lights", [])
	# (the Chorus timeline schedules no wreck secondary: tissue ruptures, it does not burn, so both its logs stay empty)
	var dim := (secs.is_empty() == (fac == "chorus")) and lights.size() == secs.size()
	for i in mini(lights.size(), secs.size()):
		var heat_i := float(secs[i][3])
		if absf(float(lights[i][1]) - float(lights[i][2]) * heat_i) > EPS: dim = false
		if heat_i < 1.0 - EPS and float(lights[i][1]) >= float(lights[i][2]): dim = false
		if i > 0 and float(lights[i][1]) > float(lights[i - 1][1]) + EPS: dim = false
	check(dim, "%s: every secondary's light dims with the heat, never back up (%d lights, %d secondaries: %s)" % [fac,
		lights.size(), secs.size(), str(lights.map(func(e): return snappedf(float(e[1]), 0.01)))])
	# R2/R3: the card each secondary actually draws holds the 75 px floor after the hull cap at every view depth (near,
	# the battle camera's 170, far), and a card already larger keeps exactly its size
	var cards: Array = s.get_meta("death_secondary_cards", [])
	var floor_ok := (fac == "chorus" or (cards.size() == secs.size() and not cards.is_empty()))
	var drawn: Array = []
	for e: Array in cards:
		for depth in DEPTHS:
			var v := _drawn_px(e, depth)
			var before := _drawn_px(e, depth, false)
			if v < DEATH.SECONDARY_FLOOR_PX - EPS or v < float(e[5]) - EPS: floor_ok = false
			if before >= float(e[5]) and absf(v - before) > EPS: floor_ok = false
			if depth == 170.0: drawn.append(v)
	check(floor_ok, "%s: every secondary's drawn card keeps the 75 px floor at depths %s, larger cards unchanged (%s at 170)" % [fac,
		str(DEPTHS), str(drawn.map(func(v): return snappedf(float(v), 0.1)))])
	check(cards.all(func(e): return absf(float(e[4]) - BEATS.late(float(e[0]) - split)) < 0.02),
		"%s: each secondary card dims with the wreck's heat" % fac)
	if fac == "hullbreakers":
		var cook: Array = s.get_meta("death_cookoffs", [])
		check(cook.size() == 2 and float(cook[1][1]) < float(cook[0][1]) and bool(cook[1][2]),
			"corsair: the later cook-off is smaller and calm (%s)" % str(cook))
		var tether: Dictionary = s.get_meta("death_tether", {})
		check(BEATS.beats(s).has("tether_snap") and bool(tether.get("snapped", false)) and str(tether.get("why", "")) in ["planned", "cap", "lost"],
			"corsair: the tether snaps (%s)" % str(tether.get("why", "")))
		var cables: Array = rows.filter(func(r): return r["role"] == "tether_cable")
		check(cables.all(func(r): return r["kind"] == BEATS.LOOM_KIND and float(r["span"]) <= BEATS.cable_cap(s) + EPS),
			"corsair: every loom is seated inside the 0.55 W cable cap (%d)" % cables.size())
	if fac == "meridian":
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
	if fac == "eclipse":
		var imp: Array = rows.filter(func(r): return r["role"] == "implode")
		var L: float = s.hull.L
		check(imp.size() == BEATS.MOTES and imp.all(func(r): return _mote_ok(r, L)),
			"deathless: the implosion is Pick A's ten motes on the baked glow, a quarter length out (%d)" % imp.size())
	if fac == "glasswrights":
		var vents: Array = s.get_meta("death_vent_heat", [])
		check(vents.all(func(e): return float(e[1]) <= 1.0 + EPS and float(e[2]) <= 2.2 * float(e[1]) + EPS),
			"ithar: each pane's light vent is no brighter than its heat allows (%d)" % vents.size())
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- 3. the tether

# Two stand-in wreck pieces whose torn faces face each other across `gap` (world units along x), sites `spread` apart in z.
func _pieces(world: Node3D, gap: float, spread := 0.6) -> Array:
	var out: Array = []
	for side in [-1.0, 1.0]:
		var nd := Node3D.new()
		world.add_child(nd)
		nd.position = Vector3(side * (gap * 0.5 + 5.0), 0, 0)
		var sites := PackedVector3Array()
		for k in 6:
			sites.append(Vector3(-side * 5.0, 0.4 * (k % 2), spread * (k - 2.5)))
		nd.set_meta("face_sites", sites)
		nd.set_meta("arc_sites", sites)
		nd.set_meta("tear_site", Vector3(-side * 5.0, 0, 0))
		nd.set_meta("tear_n", Vector3(-side, 0, 0))
		nd.set_meta("piece_cen", Vector3.ZERO)
		out.append(nd)
	return out


func _new_tether(fx, a: Node3D, b: Node3D) -> Dictionary:
	return {"ra": weakref(a), "rb": weakref(b), "sockets": [], "pics": [], "snapped": false, "end": fx.now + BEATS.CABLE_HOLD,
		"col": Color(1, 0.4, 0.1)}


func _on_site(nd: Node3D, p: Vector3) -> bool:
	for q in BEATS.face_sites(nd):
		if q.distance_to(p) < EPS: return true
	return false


# A secondary card's drawn size in pixels at view `depth` (the core shader's sizing, CORE.drawn_px): its extent or pixel
# floor, under its hull cap, then lifted to its floor_after_cap (`lifted` false: the size before that lift).
func _drawn_px(e: Array, depth: float, lifted := true) -> float:
	return CORE.drawn_px(float(e[2]), float(e[1]), float(e[3]), float(e[5]) if lifted else 0.0, depth)


func _mote_ok(r: Dictionary, L: float) -> bool:
	var d := (r["p0"] as Vector3).distance_to(r["focus"])
	return r["kind"] == BEATS.MOTE_KIND and r["ok"] and is_equal_approx(d, L * 0.25) and d > EPS


func _snap_ok(r: Dictionary, a: Node3D, b: Node3D, mid: Vector3, cap: float) -> bool:
	return (_on_site(a, r["p"]) or _on_site(b, r["p"])) and (r["p"] as Vector3).distance_to(mid) > cap * 0.1 and bool(r["riding"])


func _rides(c: Node, nd: Node3D) -> bool:
	return c is MeshInstance3D and c.has_meta("death_ride") and int(c.get_meta("death_ride")) == nd.get_instance_id() \
		and bool(c.get_meta("pic_live", false))


func _looms(fx, tether: Dictionary) -> Array:
	var out: Array = []
	for link in fx.dstate.get("death_links", []):
		if bool(link.get("cable", false)):
			for pk in tether["pics"]:
				if (pk[0] as WeakRef).get_ref() == (link["pic"] as WeakRef).get_ref(): out.append(link)
	return out


func _tether() -> void:
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	var s = _ship(fx, world, "t_corsair", "hullbreakers")
	var cap := BEATS.cable_cap(s)
	# a close gap: two looms on real face sites inside the cap; both ends follow the moving sockets every frame
	var close := _pieces(world, cap * 0.3)
	var a: Node3D = close[0]
	var b: Node3D = close[1]
	fx.dstate["death_pieces"] = []
	var tether := _new_tether(fx, a, b)
	var st0: int = fx.rng.state
	for j in 8:
		BEATS._cables(fx, s, {}, tether, false)
	var rows: Array = fx.dstate["death_pieces"]
	var cables: Array = rows.filter(func(r): return r["role"] == "tether_cable")
	check(cables.size() == 2 and cables.all(func(r): return _on_site(a, r["p"]) and _on_site(b, r["q"]) and float(r["span"]) <= cap + EPS),
		"tether: %d looms seated on real face sites inside 0.55 W" % cables.size())
	var looms := _looms(fx, tether)
	check(looms.size() == 2, "tether: both looms are pinned live (%d)" % looms.size())
	b.position += Vector3(0.15, 0.1, 0.05)
	b.rotate_y(0.04)
	MERIDIAN.update_links(fx)
	var follows := looms.size() == 2
	for link in looms:
		var p: Vector3 = (link["a"] as WeakRef).get_ref().to_global(link["p"])
		var q: Vector3 = (link["b"] as WeakRef).get_ref().to_global(link["q"])
		var card := (link["pic"] as WeakRef).get_ref() as MeshInstance3D
		var mat := card.material_override as ShaderMaterial
		if not (card.global_position.is_equal_approx((p + q) * 0.5) and (mat.get_shader_parameter("span") as Vector3).is_equal_approx(q - p)
				and mat.get_shader_parameter("artwork") == BEATS.loom_texture() and _on_site(a, p) and _on_site(b, q)):
			follows = false
	check(follows, "tether: each braid spans its two real sockets as both pieces move (material span and centre)")
	BEATS._cables(fx, s, {}, tether, true)
	rows = fx.dstate["death_pieces"]
	var snaps: Array = rows.filter(func(r): return r["role"] == "tether_snap")
	var mid: Vector3 = (a.global_position + b.global_position) * 0.5
	check(tether["why"] == "planned" and snaps.size() == 4 and snaps.all(func(r): return _snap_ok(r, a, b, mid, cap)),
		"tether: the planned snap's %d spark sprays root on both torn faces and ride them, not the empty mid-gap" % snaps.size())
	check(tether["pics"].all(func(pk): return not bool((pk[0] as WeakRef).get_ref().get_meta("pic_live", false))),
		"tether: the snap retires both looms")
	MERIDIAN.update_links(fx)
	check(_looms(fx, tether).is_empty(), "tether: the retired looms' links are dropped on the next frame, never re-seated")
	var st1: int = fx.rng.state
	fx.rng.state = st0
	for i in 8 * 2 + 2 * 8 * 2:
		fx.rng.randf()
	check(fx.rng.state == st1, "tether: the strikes spend exactly the old ribbons' 16 and snap streaks' 32 draws")
	fx.rng.state = st1
	check(BEATS.beats(s).has("tether_snap") and not BEATS.beats(s).has("tether_cap"), "tether: a close snap is the planned one")
	# ANY cable past the cap snaps the tether on that frame, once and for good (Arm A's second-pair hole; Arm B's re-attach)
	var s2 = _ship(fx, world, "t_corsair2", "hullbreakers")
	var cap2 := BEATS.cable_cap(s2)
	var near := _pieces(world, cap2 * 0.85, 1.4)
	var a2: Node3D = near[0]
	var b2: Node3D = near[1]
	fx.dstate["death_pieces"] = []
	var t2 := _new_tether(fx, a2, b2)
	BEATS._cables(fx, s2, {}, t2, false)
	var sockets: Array = t2["sockets"]
	check(sockets.size() == 2, "cap: two looms seated near the cap (%d)" % sockets.size())
	# swing piece b about its first socket: the first cable keeps its length, the second is pulled past the cap
	var pivot: Vector3 = b2.to_global(sockets[0][1])
	var swung := false
	for ang in [0.5, -1.0]:
		var xf := Transform3D(Basis(Vector3.UP, ang), Vector3.ZERO)
		b2.global_transform = Transform3D.IDENTITY.translated(pivot) * xf * Transform3D.IDENTITY.translated(-pivot) * b2.global_transform
		if a2.to_global(sockets[1][0]).distance_to(b2.to_global(sockets[1][1])) > cap2: swung = true; break
	var d0 := a2.to_global(sockets[0][0]).distance_to(b2.to_global(sockets[0][1]))
	check(swung and d0 <= cap2, "cap: the second cable alone is past the cap (first %.2f, cap %.2f)" % [d0, cap2])
	MERIDIAN.update_links(fx)
	var snaps2: Array = (fx.dstate["death_pieces"] as Array).filter(func(r): return r["role"] == "tether_snap")
	check(t2["snapped"] and t2["why"] == "cap" and _looms(fx, t2).is_empty() and BEATS.beats(s2).has("tether_cap")
		and snaps2.size() == 4 and snaps2.all(func(r): return _on_site(a2, r["p"]) or _on_site(b2, r["p"])),
		"cap: one over-stretched cable snaps the whole tether that frame, sparks from the real sockets (%d)" % snaps2.size())
	# swing back inside the cap and strike again: it stays snapped, nothing re-seats
	b2.global_transform = Transform3D.IDENTITY.translated(Vector3(cap2 * 0.85 * 0.5 + 5.0, 0, 0))
	for j in 3:
		BEATS._cables(fx, s2, {}, t2, false)
	MERIDIAN.update_links(fx)
	check((t2["pics"] as Array).size() == 2 and _looms(fx, t2).is_empty()
		and (fx.dstate["death_pieces"] as Array).filter(func(r): return r["role"] == "tether_cable").size() == 2,
		"cap: once snapped the tether never re-attaches, even with the pieces back inside the cap")
	# a joint too wide at the first strike: no strand across it, only a spit from each lip
	var s3 = _ship(fx, world, "t_corsair3", "hullbreakers")
	var wide := _pieces(world, BEATS.cable_cap(s3) * 2.5)
	fx.dstate["death_pieces"] = []
	var t3 := _new_tether(fx, wide[0], wide[1])
	BEATS._cables(fx, s3, {}, t3, false)
	BEATS._cables(fx, s3, {}, t3, false)
	var rows3: Array = fx.dstate["death_pieces"]
	check(rows3.filter(func(r): return r["role"] == "tether_cable").is_empty() and BEATS.beats(s3).has("tether_cap")
		and rows3.filter(func(r): return r["role"] == "tether_snap").size() == 2
		and rows3.filter(func(r): return r["role"] == "tether_snap").all(func(r): return _on_site(wide[0], r["p"]) or _on_site(wide[1], r["p"])),
		"wide: a joint wider than the cap at the first strike draws no strand and spits once from each lip")
	# issue 3887: the planned snap (CABLE_HOLD past the bite) spends no draws, so moving it left the shared stream as it was
	var s4 = _ship(fx, world, "t_corsair4", "hullbreakers")
	var close4 := _pieces(world, BEATS.cable_cap(s4) * 0.3)
	var t4 := _new_tether(fx, close4[0], close4[1])
	BEATS._cables(fx, s4, {}, t4, false)
	var st4: int = fx.rng.state
	BEATS._planned_snap(fx, s4, {}, t4)
	BEATS._planned_snap(fx, s4, {}, t4)
	check(fx.rng.state == st4 and t4["snapped"] and t4["why"] == "planned" and (t4["pics"] as Array).size() == 2
		and t4["pics"].all(func(pk): return not bool((pk[0] as WeakRef).get_ref().get_meta("pic_live", false))),
		"planned: the snap at the tether's end retires its looms once and spends no draws")
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- 3b. the tether on real cut hulls

func _glb(path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var bytes := FileAccess.get_file_as_bytes(path).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if bytes.is_empty() or doc.append_from_buffer(bytes, path.get_base_dir(), st) != OK: return null
	return doc.generate_scene(st)


# A socket (piece-local) is one of `nd`'s own torn-face sites toward `other`: a labelled piece's face_sites_to for that
# neighbour, else its face_sites.
func _socket_on_face(nd: Node3D, other: Node3D, q: Vector3) -> bool:
	var to: Dictionary = nd.get_meta("face_sites_to", {})
	var sites: PackedVector3Array = to.get(int(other.get_meta("piece_i", -1)), nd.get_meta("face_sites", PackedVector3Array()))
	for p in sites:
		if p.distance_to(q) < EPS: return true
	return false


func _real_tether(path: String, length: float, labelled: bool) -> void:
	var tag := "label tether" if labelled else "C19_51 tether"
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 60, 60)
	cam.look_at(Vector3.ZERO)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.dstate["physics_on"] = true
	var scene := _glb(path)
	check(scene != null, "%s: %s loads" % [tag, path.get_file()])
	if scene == null:
		world.queue_free()
		return
	HULL.separate_imported_rooms(scene)
	if labelled:
		# both legal joints open: three pieces, the middle one with a torn face on each (death_seam_check.gd)
		for node in [scene] + scene.find_children("*", "Node3D", true, false):
			var ex: Dictionary = node.get_meta("extras", {})
			if ex.has("voidsworn_destruct") and (ex["voidsworn_destruct"] as Dictionary).has("v2"):
				ex["voidsworn_destruct"]["v2"]["legal"] = [[0, 1]]
	fx.add_ship("rt", ROOT.hold(world, scene, length), {"faction": "hullbreakers", "cls": "Battle-barge", "size": 1.0})
	var s = fx.ship("rt")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 120000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false): break
	check(labelled != (s.hull.destruct_v2 as Dictionary).is_empty(), "%s: the hull is %s" % [tag, "labelled (v2)" if labelled else "v1 seams"])
	fx.dstate["death_pieces"] = []
	fx.death("rt", "big", {"weapon": "torp"})
	var tether: Dictionary = {}
	for i in 600:
		fx.step(1.0 / 60.0)
		await process_frame
		tether = s.get_meta("death_tether", {})
		if not tether.is_empty() and (not (tether["sockets"] as Array).is_empty() or bool(tether["snapped"])): break
	var seated := not tether.is_empty() and not bool(tether["snapped"]) and (tether["sockets"] as Array).size() == 2
	check(seated, "%s: two looms seat on the first strike, no frame-0 snap (%s)" % [tag, str(tether.get("why", "none"))])
	if not seated:
		world.queue_free()
		await process_frame
		return
	var a := (tether["ra"] as WeakRef).get_ref() as Node3D
	var b := (tether["rb"] as WeakRef).get_ref() as Node3D
	var W: float = s.hull.W
	var L: float = s.hull.L
	var cap := BEATS.cable_cap(s)
	var tl = s.get_meta("death_timeline")
	var taut := float(tether["taut"])
	check(is_equal_approx(float(tl.core_delay), 0.28) and is_equal_approx(float(tether["end"]), taut + BEATS.CABLE_HOLD),
		"%s: the planned snap is CABLE_HOLD after the bite clears (core_delay %.2f, end %.2f s after the break)" % [tag,
		float(tl.core_delay), float(tether["end"]) - taut + float(tl.core_delay)])
	var sockets: Array = tether["sockets"]
	if labelled:
		var to_a: Dictionary = a.get_meta("face_sites_to", {})
		var to_b: Dictionary = b.get_meta("face_sites_to", {})
		check(to_a.has(int(b.get_meta("piece_i"))) and to_b.has(int(a.get_meta("piece_i")))
			and [to_a, to_b].any(func(d: Dictionary) -> bool: return d.size() == 2),
			"%s: each labelled piece keeps a face per open joint, the middle piece two (%d, %d)" % [tag, to_a.size(), to_b.size()])
	else:
		check(not a.has_meta("face_sites_to") and not b.has_meta("face_sites_to"), "%s: a v1 piece pairs on its one cut's face_sites" % tag)
	check(sockets.all(func(sk): return _socket_on_face(a, b, sk[0]) and _socket_on_face(b, a, sk[1])),
		"%s: every socket is a site of its piece's own face toward the other, never a far cut" % tag)
	# across the cut that opened: each cable's middle sits on the seam whose two sides hold the two pieces
	var inv: Transform3D = s.xf().affine_inverse()
	var ca: Vector3 = a.get_meta("piece_cen")
	var cb: Vector3 = b.get_meta("piece_cen")
	var across := true
	var offs: Array = []
	for sk in sockets:
		var pa: Vector3 = inv * a.to_global(sk[0])
		var pb: Vector3 = inv * b.to_global(sk[1])
		var mid := (pa + pb) * 0.5
		var best: Dictionary = {}
		var bd := INF
		for sm: Dictionary in s.hull.seams:
			var d := absf(mid.x - DEATH._break_x(sm, mid.z))
			if d < bd:
				bd = d
				best = sm
		offs.append(snappedf(bd / L, 0.001))
		var sa := ca.x - DEATH._break_x(best, ca.z)
		var sb := cb.x - DEATH._break_x(best, cb.z)
		if bd > L * 0.06 or sa * sb >= 0.0 or pa.distance_to(pb) > 0.25 * W: across = false
	check(across, "%s: both cables sit across the cut plane between their pieces, seated short (seam offsets %s of L)" % [tag, str(offs)])
	# well after the bite: the looms still live and drawn to read, while the gap opens inside 0.55 W
	while fx.now < taut + 0.25:
		fx.step(1.0 / 60.0)
		await process_frame
	var looms := _looms(fx, tether)
	var live := not bool(tether["snapped"]) and looms.size() == 2
	var spans: Array = []
	for link in looms:
		var card := (link["pic"] as WeakRef).get_ref() as MeshInstance3D
		var mat := card.material_override as ShaderMaterial
		var span: Vector3 = mat.get_shader_parameter("span")
		spans.append(snappedf(span.length() / W, 0.001))
		if not (bool(card.get_meta("pic_live", false)) and span.length() > 0.02 * W and span.length() <= cap + EPS
				and mat.get_shader_parameter("artwork") == BEATS.loom_texture()
				and is_equal_approx(float(mat.get_shader_parameter("lift")), W * BEATS.LOOM_LIFT_SHARE)
				and is_equal_approx(float(mat.get_shader_parameter("min_px")), BEATS.LOOM_MIN_PX)
				and (mat.get_shader_parameter("tint") as Color).a > 1.0
				and float(mat.get_shader_parameter("born")) + float(mat.get_shader_parameter("lifetime")) >= float(tether["end"]) - EPS):
			live = false
	check(live, "%s: 0.25 s past core_delay both braids are live, lifted and floored, spanning the opening gap inside 0.55 W (%s of W)" % [tag,
		str(spans)])
	# past 0.55 W: the whole tether snaps that frame, sparks from both real sockets, then never re-attaches
	var keep := b.global_transform
	var rows: Array = fx.dstate["death_pieces"]
	var snaps0 := rows.filter(func(r): return r["role"] == "tether_snap").size()
	b.global_position += (b.global_position - a.global_position).normalized() * cap * 1.3
	MERIDIAN.update_links(fx)
	rows = fx.dstate["death_pieces"]
	var snaps: Array = rows.filter(func(r): return r["role"] == "tether_snap").slice(snaps0)
	check(bool(tether["snapped"]) and tether["why"] == "cap" and float(tether["snap_gap"]) > cap and _looms(fx, tether).is_empty()
		and snaps.size() == 4 and snaps.all(func(r): return bool(r["riding"])),
		"%s: past 0.55 W the tether snaps that frame (gap %.2f of W), %d sprays from both sockets" % [tag,
		float(tether.get("snap_gap", 0.0)) / W, snaps.size()])
	b.global_transform = keep
	var n_cables := rows.filter(func(r): return r["role"] == "tether_cable").size()
	for j in 3:
		BEATS._cables(fx, s, {}, tether, false)
	for i in 30:
		fx.step(1.0 / 60.0)
		await process_frame
	rows = fx.dstate["death_pieces"]
	check(rows.filter(func(r): return r["role"] == "tether_cable").size() == n_cables and _looms(fx, tether).is_empty()
		and tether["pics"].all(func(pk): return not bool((pk[0] as WeakRef).get_ref().get_meta("pic_live", false)))
		and tether["why"] == "cap",
		"%s: once snapped it never re-attaches, even with the pieces back together" % tag)
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- 4. arcs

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
		var want := "meridian_arc" if fac == "meridian" else str(BEATS.ARC_KIND[fac])
		check(used[2] == "cross_gap" and used[0] == a and used[1] == b and not rows.is_empty()
			and rows.all(func(r): return r["kind"] == want and float(r["gap"]) <= cap + EPS and r["ok"] and r["riding"]),
			"%s arc: a close pair crosses on its real sites with %s, riding its pieces" % [fac, want])
		if fac != "meridian":
			check(rows.all(func(r): return (r["p"] as Vector3).distance_to(a) < EPS or (r["p"] as Vector3).distance_to(b) < EPS)
				and rows.all(func(r): return float(r["size"]) * BEATS.TREE_SHARE <= cap * 0.5 + EPS),
				"%s arc: both trees root on a face and reach at most half the capped gap" % fac)
			# the trees ride: once drawn, a moved piece carries its tree's card with it
			fx.step(1.0 / 60.0)
			var riders: Array = fx.get_children().filter(func(c): return _rides(c, close[1]))
			var before: Array = riders.map(func(c): return (close[1] as Node3D).to_local(c.global_position))
			(close[1] as Node3D).position += Vector3(0.3, 0.0, 0.2)
			(close[1] as Node3D).rotate_y(0.1)
			MERIDIAN.update_links(fx)
			var kept := not riders.is_empty()
			for i in riders.size():
				if not (close[1] as Node3D).to_local(riders[i].global_position).is_equal_approx(before[i]): kept = false
			check(kept, "%s arc: the tree on the moving piece stays on its socket (%d)" % [fac, riders.size()])
		else:
			var links: Array = (fx.dstate.get("death_links", []) as Array).filter(func(l): return l.has("b") and not l["cable"])
			check(links.size() == 1, "hegemony arc: the busbar is pinned to both sockets (%d)" % links.size())
			if links.size() == 1:
				var link: Dictionary = links[0]
				var kids: Array = link.get("kids", [])
				check(kids.size() == 1, "hegemony arc: the busbar's delayed fork is pinned with it (%d)" % kids.size())
				(close[1] as Node3D).position += Vector3(0.2, 0.1, 0.1)
				(close[1] as Node3D).rotate_y(0.15)
				MERIDIAN.update_links(fx)
				var p: Vector3 = (close[0] as Node3D).to_global(link["p"])
				var q: Vector3 = (close[1] as Node3D).to_global(link["q"])
				var card := (link["pic"] as WeakRef).get_ref() as MeshInstance3D
				var mat := card.material_override as ShaderMaterial
				check(card.global_position.is_equal_approx((p + q) * 0.5) and mat.get_shader_parameter("atlas") is Texture2D
					and is_equal_approx(float(mat.get_shader_parameter("extent")) * MERIDIAN.ARC_REACH, p.distance_to(q)),
					"hegemony arc: the baked busbar spans its moving sockets")
				if kids.size() == 1:
					var fork := (kids[0]["pic"] as WeakRef).get_ref() as MeshInstance3D
					var span: Vector3 = kids[0]["span"]
					var root: Vector3 = p + (q - p) * float(kids[0]["frac"])
					var fdir: Vector3 = (fork.material_override as ShaderMaterial).get_shader_parameter("tear_normal")
					check(fork.global_position.distance_to(root + fdir * span.length() * 0.5) < EPS
						and fdir.dot((q - p).normalized()) > 0.85,
						"hegemony arc: the fork moves with its busbar, rooted on the re-seated path and turned with it")
					# R3: its seen stretch follows the turned span every frame, as the busbar's does
					var fshape: Vector2 = (fork.material_override as ShaderMaterial).get_shader_parameter("pic_shape")
					var want_x := clampf(MERIDIAN._seen(fx, fdir * span.length()), 0.3, 1.0)
					var bshape: Vector2 = mat.get_shader_parameter("pic_shape")
					(close[1] as Node3D).rotate_y(0.05)
					(close[1] as Node3D).position += Vector3(0.0, 0.8, 0.0)
					MERIDIAN.update_links(fx)
					var alive := bool(fork.get_meta("pic_live", false)) and int(fork.get_meta("pic_gen")) == int(kids[0]["gen"])
					check(alive, "hegemony arc: the fork is still pinned after a small lift and turn")
					if not alive: return
					var p2: Vector3 = (close[0] as Node3D).to_global(link["p"])
					var q2: Vector3 = (close[1] as Node3D).to_global(link["q"])
					var fdir2: Vector3 = (fork.material_override as ShaderMaterial).get_shader_parameter("tear_normal")
					var fshape2: Vector2 = (fork.material_override as ShaderMaterial).get_shader_parameter("pic_shape")
					check(is_equal_approx(fshape.x, want_x)
						and is_equal_approx(fshape2.x, clampf(MERIDIAN._seen(fx, fdir2 * span.length()), 0.3, 1.0))
						and is_equal_approx(fshape2.y, fshape.y) and fdir2.dot((q2 - p2).normalized()) > 0.85
						and is_equal_approx(bshape.x, clampf(MERIDIAN._seen(fx, q - p), 0.3, 1.0)),
						"hegemony arc: the fork's seen stretch is refreshed from its turned span each frame (%.3f to %.3f)" % [fshape.x, fshape2.x])
				var home: Vector3 = (close[1] as Node3D).position
				(close[1] as Node3D).position += Vector3(cap * 2.0, 0, 0)
				MERIDIAN.update_links(fx)
				check(not bool(card.get_meta("pic_live", false)) or int(card.get_meta("pic_gen")) != int(link["gen"]),
					"hegemony arc: a busbar whose pieces part past the cap is retired that frame")
				var left := 0
				for kid: Dictionary in kids:
					var f := (kid["pic"] as WeakRef).get_ref() as MeshInstance3D
					if is_instance_valid(f) and bool(f.get_meta("pic_live", false)) and int(f.get_meta("pic_gen")) == int(kid["gen"]):
						left += 1
				check(left == 0, "hegemony arc: its fork is retired on the same frame, nothing left floating (%d)" % left)
				(close[1] as Node3D).position = home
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
		# the strike itself spends the old two random sites, ribbon seed and contact pop seed (4 draws), on every path
		var strike := _pieces(world, cap * 0.4)
		var st0: int = fx.rng.state
		DEATH._arc_strike_inner(fx, s, weakref(strike[0]), weakref(strike[1]))
		var st1: int = fx.rng.state
		fx.rng.state = st0
		fx.rng.randi()
		fx.rng.randi()
		fx.rng.randf()
		fx.rng.randf()
		check(fx.rng.state == st1, "%s arc: a strike spends the old ribbon's and contact pop's draws exactly" % fac)
		fx.rng.state = st1
	world.queue_free()
	await process_frame


# Meridian late ticks: pinned to both moving sockets, thinner and dimmer each beat; sparse faces omit overlong bolts.
func _ticks() -> void:
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	var s = _ship(fx, world, "m_hegemony", "meridian")
	s.set_meta("death_tick_bolts", [])
	var W: float = s.hull.W
	var pcs := _pieces(world, W * 0.3)
	var thick := INF
	var power := INF
	var pinned := true
	for ti in MERIDIAN.TICKS.size():
		var n0: int = (fx.dstate.get("death_links", []) as Array).size()
		MERIDIAN._tick_bolt(fx, s, weakref(pcs[0]), weakref(pcs[1]), ti, 0, 4 - ti)
		var links: Array = fx.dstate.get("death_links", [])
		if links.size() != n0 + 1:
			pinned = false
			continue
		var mat: ShaderMaterial = (links.back()["pic"] as WeakRef).get_ref().material_override
		var shape: Vector2 = mat.get_shader_parameter("pic_shape")
		var gain: float = mat.get_shader_parameter("intensity")
		check(absf(shape.y) < thick and gain < power, "meridian tick %d: thinner and dimmer than the beat before" % ti)
		thick = absf(shape.y)
		power = gain
	check(pinned, "meridian ticks: every late bolt is pinned to its sockets")
	(pcs[1] as Node3D).position += Vector3(0.1, 0.05, 0.0)
	MERIDIAN.update_links(fx)
	var seated := true
	for link in fx.dstate.get("death_links", []):
		var na: Node3D = (link["a"] as WeakRef).get_ref()
		var nb: Node3D = (link["b"] as WeakRef).get_ref()
		var card := (link["pic"] as WeakRef).get_ref() as MeshInstance3D
		if not card.global_position.is_equal_approx((na.to_global(link["p"]) + nb.to_global(link["q"])) * 0.5): seated = false
	check(seated, "meridian ticks: the bolts follow the moving sockets")
	var sites := PackedVector3Array([Vector3(0, 0, -1), Vector3(0, 0, 1)])
	check(MERIDIAN._same_face_pair(sites, 0.5, 0.01, Vector3.ZERO, 1, 0, 1.5).is_empty()
		and MERIDIAN._same_face_pair(sites, 0.5, 0.01, Vector3.ZERO, 1, 0).size() == 2,
		"sparse faces omit a bolt longer than the hard ceiling, and keep issue 3139's fallback below it")
	world.queue_free()
	await process_frame


# R2: a delayed split vent cools on the one BEATS.late curve (no second grace). A Glasswright hull forced to a late snap:
# its held joint's light vents open 0.95 s after the split and must vent under full heat, dimmer than a full-heat pane.
func _delayed_pane() -> void:
	check(is_equal_approx(DEATH.split_vent_heat(0.95 - 0.28), BEATS.late(0.67)) and DEATH.split_vent_heat(0.95 - 0.28) < 1.0
		and is_equal_approx(DEATH.split_vent_heat(0.15), 1.0),
		"delayed vent: a late snap 0.95 s after a 0.28 s core vents at %.3f (the opening salvo keeps full heat)" % DEATH.split_vent_heat(0.67))
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	var sid := "v_ithar"
	var s = _ship(fx, world, sid, "glasswrights")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false): break
	s.set_meta("breakup_force", "late")
	s.set_meta("death_vent_heat", [])
	fx.death(sid, "blast")
	for i in 4 * 60:
		fx.step(1.0 / 60.0)
		await process_frame
	var vents: Array = s.get_meta("death_vent_heat", [])
	var late_snap := str(s.get_meta("death_breakup", "")) == "late" and int(s.get_meta("death_glued_break", -1)) >= 0
	var cooled: Array = vents.filter(func(e): return float(e[1]) < 1.0 - EPS)
	check(late_snap and not cooled.is_empty() and cooled.all(func(e): return float(e[2]) < 2.2 - EPS)
		and vents.all(func(e): return float(e[2]) <= 2.2 * float(e[1]) + EPS),
		"delayed vent: the Glasswright late snap's panes vent under full heat, dimmer than the opening salvo (%s, %s)" % [str(s.get_meta("death_breakup", "")),
		str(vents.map(func(e): return [snappedf(float(e[1]), 0.01), snappedf(float(e[2]), 0.01)]))])
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- 5. pooled cards

func _pools() -> void:
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	var s = _ship(fx, world, "p_voidsworn", "sunward")
	s.death_tier = "cruiser"
	var cool := _core_take(fx, s, 0.3)
	check(cool != null and is_equal_approx(float((cool.material_override as ShaderMaterial).get_shader_parameter("afterglow")), 0.3),
		"pool: a cooled core body carries its afterglow")
	if cool != null: fx.free_picture(weakref(cool), int(cool.get_meta("pic_gen")))
	var hot := _core_take(fx, s, 1.0)
	check(hot != null and hot == cool and is_equal_approx(float((hot.material_override as ShaderMaterial).get_shader_parameter("afterglow")), 1.0),
		"pool: the next take of the same card is back at full glow")
	world.queue_free()
	await process_frame


func _core_take(fx, s, cooling: float) -> MeshInstance3D:
	var before: Array = fx.get_children().filter(func(c): return c.has_meta("pic_key") and bool(c.get_meta("pic_live", false)))
	CORE.death_body(fx, s, s.to_world(s.hull.c), Vector3.UP, fx.now, "cruiser", true, null, 0.4, 0.27, s.faction, false, null, cooling)
	for c in fx.get_children():
		if c is MeshInstance3D and c.has_meta("pic_key") and bool(c.get_meta("pic_live", false)) and not before.has(c) \
				and str(c.get_meta("fx_picture_kind", "")) == "core":
			return c
	return null
