extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1586 (Neon's Nov 21-22 death audit): death variety from beats, on box stand-ins with the strained death on.
# 1. faction beats on a big hull: Sunward ember ticks, Navy blackout on one frame at the split, Hullbreaker tether snap and
#    cook-offs, Glasswright fracture web on the pane material (issue 2533), Eclipse inward snap, Chorus twitches;
#    the scene dim stays Eclipse only (R389)
# 2. kill causes: flay (jets along the shot and extra shreds), ram (crush sparks and an off-centre spin on the pieces),
#    tidal (with a star), dark (corridor lights, beacon) and board (a dark hulk with airlock vents, no breaking blast)
# 3. small hulls: four seeded archetypes, the same pick for the same ship and death count, all four in use
# 4. strike craft: the corkscrew; 5. the afterlife: 2 or 3 quiet pops on a big wreck within 10 s of the break
# 6. the battle's view cause: "ram" and "board" only right after their event, the rules' cause otherwise
# 7. (Fable audit of PRs 1631 and 1666) a ram kill cuts like the rules' "big"; loose debris and crush sparks take the
#    faction's own matter: metal shards on metal hulls, glass on Glasswrights, bile flecks (no plate) on the Chorus, cold
#    shards on Eclipse, no brass sparks on those three (R367, R402); Directorate shards are cold and its sparks use
#    the blue-white damage glow (issue 1991)
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const CAM_RIG := preload("res://render/camera_rig.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_variety_1586_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + why)
	if not ok:
		failures += 1
		push_error(why)


func _count(beats: Array, prefix: String) -> int:
	var n := 0
	for b in beats:
		if String(b).begins_with(prefix):
			n += 1
	return n


func _has(beats: Array, b: String) -> bool:
	return beats.has(b)


func _run() -> void:
	# 1. faction beats
	var res := {}
	for fac in ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]:
		if fac != "glasswrights":
			res[fac] = await _kill(fac, "Cruiser", 1.0, "blast", 12.0)
			continue
		for radius in [170.0, 60.0, 26.0]:
			var glass := await _kill(fac, "Cruiser", 1.0, "blast", 12.0, false, Vector3.INF, "k", false, false, -1, false, radius)
			check(glass.pane_webs == 2 and not glass.overlay_on and glass.overlay_off,
				"ithar c%d: both hull surfaces shade the pane web with no separate overlay" % radius)
			check(glass.tell_ribs == 0, "ithar c%d: no pre-break ribbons (%d)" % [radius, glass.tell_ribs])
			if radius == 170.0:
				res[fac] = glass
	check(_has(res["sunward"]["beats"], "embers"), "voidsworn: ember ticks on the hot seams")
	check(_has(res["meridian"]["beats"], "blackout"), "hegemony: blackout")
	check(res["meridian"]["lit_before"] and res["meridian"]["dark_after"] and int(res["meridian"]["power_mats"]) >= 2, "hegemony: every light on through the tell, all %d surfaces off on one frame (%s, %s)" % [int(res["meridian"]["power_mats"]), res["meridian"]["lit_before"], res["meridian"]["dark_after"]])
	check(_has(res["hullbreakers"]["beats"], "tether") and _has(res["hullbreakers"]["beats"], "tether_snap"), "corsair: the tether holds, then snaps")
	check(_count(res["hullbreakers"]["beats"], "cookoff") == 2, "corsair: two late cook-offs (%d)" % _count(res["hullbreakers"]["beats"], "cookoff"))
	check(res["meridian"]["strain_runs"], "hegemony: the plating strain keeps its clock through the blackout tell (Neon on PR 1666)")
	check(_has(res["glasswrights"]["beats"], "web"), "ithar: fracture web in the tell")
	check(res["sunward"]["pane_webs"] == 0, "voidsworn: no Glasswright web")
	check(_has(res["eclipse"]["beats"], "implode"), "deathless: the core snaps inward")
	check(_count(res["chorus"]["beats"], "twitch") >= 1 and _count(res["chorus"]["beats"], "twitch_step") >= 16, "chorus: two or three eased twitches really turn the pieces (%d steps)" % _count(res["chorus"]["beats"], "twitch_step"))
	check(int(res["glasswrights"]["smoke"]) == 0, "ithar: no smoke or vapour from the beats (clean collapse; %d)" % int(res["glasswrights"]["smoke"]))
	for fac in res:
		check(bool(res[fac]["dimmed"]) == (fac == "eclipse"), "%s: scene dim only for Eclipse (%s)" % [fac, res[fac]["dimmed"]])
		if fac != "chorus":
			var planned := 0
			for b in res[fac]["beats"]:
				if String(b).begins_with("after_"): planned = int(String(b).substr(6))
			var fired := _count(res[fac]["beats"], "after") - 1
			check(planned >= 2 and planned <= 3 and fired == planned, "%s: %d quiet afterlife pops within 10 s of the break (%d fired)" % [fac, planned, fired])
	# 2. kill causes
	var fl := await _kill("sunward", "Cruiser", 1.0, "flay", 4.0, true)
	check(_has(fl["beats"], "flay") and _count(fl["beats"], "flay_jets_") == 1 and fl["jets"] >= 3, "flay: %d gas jets along the shot" % fl["jets"])
	check(_has(fl["beats"], "shreds_5"), "flay: extra shreds at the break")
	var rm := await _kill("meridian", "Cruiser", 1.0, "ram", 4.0, true)
	check(_has(rm["beats"], "ram") and absf(float(rm["spin"])) == 1.0, "ram: crush sparks and an off-centre spin (%s)" % str(rm["spin"]))
	var td := await _kill("hullbreakers", "Cruiser", 1.0, "tidal", 3.0, false, Vector3(200, 0, 0))
	check(_has(td["beats"], "tidal"), "tidal: the sunward flare with a star on the board")
	var dk := await _kill("sunward", "Cruiser", 1.0, "dark", 8.0)
	check(_has(dk["beats"], "burnout") and _has(dk["beats"], "corridors") and _count(dk["beats"], "beacon") >= 4, "dark: corridor lights stutter out and the beacon blinks (%d)" % _count(dk["beats"], "beacon"))
	check(dk["hulk"], "dark: a cold hulk")
	var bd := await _kill("meridian", "Cruiser", 1.0, "board", 4.0)
	check(bd["hulk"] and _has(bd["beats"], "board") and _count(bd["beats"], "airlock") >= 2, "board: a dark hulk venting through its airlocks (%d)" % _count(bd["beats"], "airlock"))
	check(not _has(bd["beats"], "blackout"), "board: no breaking blast beats")
	# Chorus (Codex on PR 1666): a ram or the star's pull adds its cue to the rupture; a scuttle leaves a dead hulk
	var cr := await _kill("chorus", "Cruiser", 1.0, "ram", 4.0, true)
	check(_has(cr["beats"], "ram"), "chorus ram: the crush cue on the rupture (%s)" % str(cr["beats"]))
	var ct := await _kill("chorus", "Cruiser", 1.0, "tidal", 3.0, false, Vector3(200, 0, 0))
	check(_has(ct["beats"], "tidal"), "chorus tidal: the sunward flare on the rupture (%s)" % str(ct["beats"]))
	var cb := await _kill("chorus", "Cruiser", 1.0, "board", 4.0)
	check(cb["hulk"] and _has(cb["beats"], "board"), "chorus board: a dead hulk venting, no rupture (%s)" % str(cb["beats"]))
	# the rammer's own recoil death puts the crush at its prow
	var rp := await _kill("meridian", "Cruiser", 1.0, "ram", 2.0, true, Vector3.INF, "k", false, false, -1, true)
	check(_has(rp["beats"], "ram_prow"), "ram recoil: the rammer's crush is at its prow (%s)" % str(rp["beats"]))
	# Glasswright flay: no vapour from the jets
	var gf := await _kill("glasswrights", "Cruiser", 1.0, "flay", 4.0, true)
	check(_has(gf["beats"], "flay") and int(gf["smoke"]) == 0, "ithar flay: no vapour (%d smoke)" % int(gf["smoke"]))
	# acid melt (R398, Neon on PR 1666): no faction beat, archetype, smoke or vapour on top of the melt
	for fac in ["hullbreakers", "sunward", "meridian", "glasswrights"]:
		var ml := await _kill(fac, "Cruiser", 1.0, "melt", 12.0)
		check(ml["beats"] == ["melt"], "melt %s: only the melt's own look (%s)" % [fac, str(ml["beats"])])
		check(int(ml["smoke"]) == 0, "melt %s: no gas cards from the beats (%d)" % [fac, int(ml["smoke"])])
		check(ml["overlay_on"] and ml["overlay_off"], "melt %s: acid overlays attach to both hull meshes, then detach at the split" % fac)
	var ms := await _kill("hullbreakers", "Destroyer", 0.6, "melt", 2.0, false, Vector3.INF, "m1")
	check(ms["beats"] == ["melt"], "melt small: no archetype (%s)" % str(ms["beats"]))
	# Reduced Flashing: a burnout's corridor lights hold and fade once, no stutter
	var dr := await _kill("sunward", "Cruiser", 1.0, "dark", 3.0, false, Vector3.INF, "k", false, true)
	check(_has(dr["beats"], "corridors") and int(dr["corridor_sprites"]) <= 6 + _count(dr["beats"], "beacon"), "dark, Reduced Flashing: one steady light per corridor point (%d glows, %d beacon pulses)" % [int(dr["corridor_sprites"]), _count(dr["beats"], "beacon")])
	# the roll dies without the big fireball: its own spark end, no smoke body
	var rl := await _kill("hullbreakers", "Destroyer", 0.6, "blast", 2.0, false, Vector3.INF, "r1", false, false, 2)
	check(_has(rl["beats"], "arch_roll") and _has(rl["beats"], "roll_end"), "roll: the small spark end (%s)" % str(rl["beats"]))
	check(int(rl["smoke"]) <= 5, "roll: no smoke body or fireball (%d gas cards, flank vents only)" % int(rl["smoke"]))
	# the torch keeps its exhaust trail through the flare
	var tc := await _kill("meridian", "Destroyer", 0.6, "blast", 0.5, false, Vector3.INF, "t1", false, false, 0)
	check(_has(tc["beats"], "arch_torch") and int(tc["trail_pts"]) >= 3, "torch: the drive trail keeps drawing through the flare (%d new points after the kill)" % int(tc["trail_pts"]))
	# 3. small hulls
	var seen := {}
	var fx0 = FX.new()
	root.add_child(fx0)
	fx0.manual = true
	fx0.setup({"quality": "high", "shake": 0.0})
	fx0.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	for i in 40:
		var a := BEATS.pick_arch(fx0, _Probe.new("frig_%d" % i))
		seen[a] = int(seen.get(a, 0)) + 1
		if i < 3:
			check(a == BEATS.pick_arch(fx0, _Probe.new("frig_%d" % i)), "frig_%d: the same archetype every time" % i)
	check(seen.size() == 4, "small hulls: all four archetypes in use over 40 ships (%s)" % str(seen))
	fx0.queue_free()
	var arch_seen := {}
	for i in 8:
		var sm := await _kill(["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse"][i % 5], "Destroyer", 0.6, "blast", 2.0, false, Vector3.INF, "d%d" % i)
		for b in sm["beats"]:
			if String(b).begins_with("arch_"): arch_seen[b] = true
		check(_count(sm["beats"], "arch_") == 1, "small %s: one archetype (%s)" % [sm["fac"], str(sm["beats"])])
	check(arch_seen.size() >= 2, "small hulls die more than one way (%s)" % str(arch_seen.keys()))
	# 4. strike craft
	var wg := await _kill("meridian", "Squadron", 0.3, "blast", 1.0, true, Vector3.INF, "wing", true)
	check(_has(wg["beats"], "corkscrew") and wg.smoke > 0 and wg.puff, "strike craft: a blast leaves a corkscrew and a puff")
	var acid := await _kill("meridian", "Squadron", 0.3, "melt", 1.0, true, Vector3.INF, "wing", true)
	check(acid.melting and acid.smoke == 0 and not acid.puff, "acid-killed metal wing: melt, %d gas cards, delayed puff %s" % [acid.smoke, acid.puff])
	for fac in ["glasswrights", "chorus"]:
		var wing := await _kill(fac, "Squadron", 0.3, "blast", 1.0, true, Vector3.INF, "wing", true)
		if fac == "glasswrights":
			check(wing.shard_profiles.size() == 2 and wing.shard_profiles.all(func(profile): return profile >= FRAGMENTS.GLASS), "Glasswright wing sheds two glass shards")
		else:
			check(wing.shard_profiles.is_empty() and wing.scutes == 2, "Chorus wing sheds two scutes from its own skin")
	# 6. the battle's view cause: _play_batch reads the marks with view_causes over the whole batch, so these batches are
	# exactly what playback sees, the grouped volley path included (Artoo on PR 1666, recheck of 852fbd8a)
	var B = load("res://scenes/battle/battle.gd")
	var vc: Dictionary = B.view_causes([{"t": "activation", "unit": "a", "side": "player"}, {"t": "ram", "unit": "a", "target": "b"},
		{"t": "float", "unit": "b"}, {"t": "death", "unit": "b", "cause": "big"}])
	check(vc.get("b", "") == "ram", "battle: a ram kill plays the ram death (%s)" % str(vc))
	# a ram both ships survive, then a volley (fire with its grouped hits, played through _play_fire) kills the rammer
	vc = B.view_causes([{"t": "ram", "unit": "c", "target": "d"}, {"t": "fire", "unit": "e", "target": "c", "weapon": 0},
		{"t": "hit", "unit": "e", "target": "c"}, {"t": "death", "unit": "c", "cause": "big", "by": "e"}])
	check(not vc.has("c") and not vc.has("d"), "battle: a volley kill of a ram survivor keeps its own death (%s)" % str(vc))
	# the same, in the next batch: marks never carry over
	vc = B.view_causes([{"t": "death", "unit": "c", "cause": "big"}])
	check(vc.is_empty(), "battle: a later batch starts with no marks")
	# Codex on PR 1666: the kill itself can set off another ship's action before its death event (Rolling Fire, a Brood
	# Tithe wing); those keep the mark, a kill by a ram ship's own next shot does not
	vc = B.view_causes([{"t": "ram", "unit": "a", "target": "b"}, {"t": "fire", "unit": "x", "target": "y", "weapon": 0},
		{"t": "hit", "unit": "x", "target": "y"}, {"t": "death", "unit": "b", "cause": "big", "by": "a"},
		{"t": "death", "unit": "a", "cause": "big", "by": "b"}])
	check(vc.get("b", "") == "ram" and vc.get("a", "") == "ram_prow", "battle: a Rolling Fire shot set off by a ram kill keeps both ram deaths (%s)" % str(vc))
	vc = B.view_causes([{"t": "board", "unit": "f", "target": "g", "result": "scuttle"}, {"t": "wing", "unit": "w1", "parent": "c"},
		{"t": "wreck", "unit": "g"}, {"t": "death", "unit": "g", "cause": "dark", "by": "f"}])
	check(vc.get("g", "") == "board", "battle: a Brood Tithe wing set off by a scuttle keeps the boarding death (%s)" % str(vc))
	vc = B.view_causes([{"t": "ram", "unit": "c", "target": "d"}, {"t": "fire", "unit": "d", "target": "c", "weapon": 0},
		{"t": "death", "unit": "c", "cause": "big", "by": "d"}])
	check(vc.is_empty(), "battle: a rammed ship's own later shot that kills the rammer is a weapon death (%s)" % str(vc))
	vc = B.view_causes([{"t": "ram", "unit": "c", "target": "d"}, {"t": "activation", "unit": "e", "side": "enemy"},
		{"t": "death", "unit": "c", "cause": "big", "by": "c"}])
	check(vc.is_empty(), "battle: a new activation ends the ram marks (%s)" % str(vc))
	vc = B.view_causes([{"t": "board", "unit": "f", "target": "g", "result": "scuttle"}, {"t": "death", "unit": "g", "cause": "dark"},
		{"t": "board", "unit": "f", "target": "h", "result": "raid"}, {"t": "death", "unit": "h", "cause": "dark"}])
	check(vc.get("g", "") == "board" and not vc.has("h"), "battle: a scuttle plays the boarding death, a raid marks nothing (%s)" % str(vc))
	var bt = B.new()
	bt._view_cause = {"b": "ram", "g": "board", "a": "ram_prow"}
	check(bt.view_cause("big", "a") == "ram", "battle: the rammer's mark plays the ram look too")
	check(bt.view_cause("big", "b") == "ram", "battle: view_cause plays the ram look")
	check(bt.view_cause("big", "b") == "big", "battle: the ram mark is used once")
	check(bt.view_cause("flay", "g") == "flay", "battle: a boarding mark only turns a dark kill into the boarding death")
	check(bt.view_cause("flay", "x") == "flay", "battle: any other kill keeps the rules' cause")
	bt.free()
	await _debris_check()
	print("DEATH_VARIETY failures=%d" % failures)
	quit(1 if failures else 0)


func _debris_check() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.spr_kinds = {}
	for fac: String in ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]:
		var holder := Node3D.new()
		world.add_child(holder)
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(20, 4, 6)
		mi.mesh = box
		holder.add_child(mi)
		fx.add_ship("db_" + fac, holder, {"faction": fac, "cls": "Cruiser", "size": 1.0})
		var s = fx.ship("db_" + fac)
		if fac == "sunward":
			var r1 := RandomNumberGenerator.new(); r1.seed = 7
			var r2 := RandomNumberGenerator.new(); r2.seed = 7
			var nb: int = DEATH.seeds_for(s, "big", r1).size()
			var nr: int = DEATH.seeds_for(s, "ram", r2).size()
			check(nr == nb, "ram: cut into as many pieces as a big kill (%d, big %d)" % [nr, nb])
		var pool := fx.pools["plate"] as FRAGMENTS.Pool
		var n0 := pool.emitted
		var scutes := _scute_count(fx)
		var launch_heat := 0.6
		BEATS.debris(fx, s, Vector3.ZERO, fx.now, 1.0, Vector3.UP, 0.1, launch_heat)
		var shards := pool.emitted - n0
		check(shards == (0 if fac == "chorus" else 1), "%s: fragments come from its shared source" % fac)
		if shards == 1:
			var fragment: PackedFloat32Array = pool.particles.back()
			var profile := int(fragment[18])
			var heat: float = fragment[3]
			check((profile >= FRAGMENTS.GLASS) == (fac == "glasswrights"), "%s: glass only uses the glass shard profile" % fac)
			var want_heat := launch_heat if fac in ["sunward", "hullbreakers"] else 0.0
			check(is_equal_approx(heat, want_heat), "%s: shard heat %.2f (want %.2f)" % [fac, heat, want_heat])
		else:
			check(_scute_count(fx) == scutes + 1, "%s: a live-painted scute in place of a plate" % fac)
		var sparks = fx.pools["stk"]
		var spark_before: int = sparks.emitted
		fx.dstate["death_pieces"] = []   # issue 3887: the piece log is opt-in (a check sets it; live play never builds it)
		BEATS._ram(fx, s, fx.now)
		if fac == "chorus":
			check(sparks.emitted == spark_before, "Chorus ram throws wet flecks, no sparks")
		elif fac == "glasswrights":
			check(sparks.emitted == spark_before, "Glasswright ram death does not throw free glints")
		else:
			# issue 3887 (RULEBOOK 6.9a): the crush throws authored thread sprays in the death tint, no analytic streaks
			var expected: Color = fx.spark_colour(fac, fx.SparkRole.DEATH)
			var crush: Array = (fx.dstate.get("death_pieces", []) as Array).filter(func(r): return r["role"] == "ram_crush" and r["ship"] == str(s.id))
			check(sparks.emitted == spark_before and crush.size() == 3
				and crush.all(func(r): return r["kind"] == BEATS.THREAD_KIND[fac] and r["ok"] and (r["col"] as Color).is_equal_approx(expected)),
				"%s ram throws authored thread sprays in the death tint (%d)" % [fac, crush.size()])
	world.queue_free()
	await process_frame


class _Probe:
	var id: String
	func _init(i: String) -> void:
		id = i


func _kill(fac: String, cls: String, size: float, cause: String, secs: float, shot := false, well := Vector3.INF,
		sid := "k", wing := false, calm := false, arch := -1, prow := false, cam_dist := 0.0) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam: Camera3D
	if cam_dist > 0.0:
		var rig := CAM_RIG.new()
		rig.r = cam_dist
		world.add_child(rig)
		rig.set_process(false)
		rig.snap()
		cam = rig
	else:
		cam = Camera3D.new()
		world.add_child(cam)
		cam.position = Vector3(0, 30, 40)
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6) * (1.0 if size >= 0.9 else 0.4)
	box.subdivide_width = 19
	box.subdivide_height = 3
	box.subdivide_depth = 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	var mi2 := MeshInstance3D.new()   # a second surface, so the blackout check sees two go dark together
	mi2.mesh = box
	mi2.position = Vector3(0, box.size.y * 0.9, 0)
	mi2.scale = Vector3(0.5, 0.5, 0.5)
	mi2.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi2)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0, "reduce_flashing": calm})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.dstate["physics_on"] = true
	fx.spr_kinds = {}
	fx.rib_log = []
	fx.well = well
	fx.add_ship(sid, holder, {"faction": fac, "cls": cls, "size": size, "squadron": wing})
	var s = fx.ship(sid)
	if arch >= 0: s.set_meta("death_arch_force", arch)
	if prow: s.set_meta("death_ram_prow", true)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000 and not wing:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false) or not s.death_big: break
	if shot:
		s.set_meta("last_hit", [s.hull.c + Vector3(0, 0, s.hull.W * 0.5), Vector3(0, 0, -1), fx.now])
	fx.rib_log.clear()
	var spr0 := _kinds(fx)
	var fragments := fx.pools["plate"] as FRAGMENTS.Pool
	var shard_start := fragments.particles.size()
	fx.death(sid, cause)
	var T: float = fx.now
	var res := {"fac": fac, "dimmed": false, "lit_before": true, "dark_after": false, "strain_runs": false, "power_mats": 0, "smoke": 0, "corridor_sprites": 0, "trail_pts": 0}
	res["overlay_on"] = mi.material_overlay != null and mi2.material_overlay != null
	if wing:
		res["melting"] = DEATH.melting(s)
		res["puff"] = false
		res["shard_profiles"] = []
		for row in range(shard_start, fragments.particles.size()):
			res.shard_profiles.append(int(fragments.particles[row][18]))
		res["scutes"] = _scute_count(fx)
	var seen_gas := {}
	var split_t := T + (float(s.get_meta("death_timeline").cut) if s.has_meta("death_timeline") else 0.72)
	res["pane_webs"] = 0
	for i in int(secs * 60.0):
		fx.step(1.0 / 60.0)
		await process_frame
		if i == 29:
			for hull_mesh in [mi, mi2]:
				var m := hull_mesh.get_active_material(0) as ShaderMaterial
				if m != null:
					var span: Variant = m.get_shader_parameter("glass_web_span")
					if span is Vector2 and span.y > 0.0 and float(m.get_shader_parameter("death_age")) >= 0.4:
						res["pane_webs"] += 1
		for pic in fx.find_children("fx_shared_gas*", "MeshInstance3D", false, false):
			if pic.get_meta("pic_live", false):
				seen_gas[Vector2i(pic.get_instance_id(), int(pic.get_meta("pic_gen", 0)))] = true
				if wing: res["puff"] = true
		if fx.get("_dim_t0") != null and float(fx.get("_dim_t0")) >= 0.0: res["dimmed"] = true
		if s.has_meta("death_blackout_at"):
			var at: float = s.get_meta("death_blackout_at")
			var mats_now: Array = s.get_meta("death_power", [])
			res["power_mats"] = maxi(int(res["power_mats"]), mats_now.size())
			var all_dark := mats_now.size() > 0
			for m in mats_now:
				var pv = (m as ShaderMaterial).get_shader_parameter("fx_power")
				if pv == null or float(pv) != 0.0: all_dark = false
			if fx.now > at + 0.02 and all_dark: res["dark_after"] = true
			for m in mats_now:
				var pw = (m as ShaderMaterial).get_shader_parameter("fx_power")
				var v := float(pw) if pw != null else 1.0
				if fx.now < at - 0.02 and v < 1.0: res["lit_before"] = false
				var da = (m as ShaderMaterial).get_shader_parameter("death_age")
				if fx.now < at - 0.1 and da != null and float(da) > 0.3: res["strain_runs"] = true
		if s.has_method("_update_trails") and "_trails" in s:
			for tr in s._trails:
				var fresh := 0
				for hp in tr["hist"]:
					if float(hp[1]) > T + float(s._trail_extra) + 0.01: fresh += 1
				res["trail_pts"] = maxi(int(res["trail_pts"]), fresh)
	res["beats"] = BEATS.beats(s)
	res["overlay_off"] = mi.material_overlay == null and mi2.material_overlay == null
	res["tell_ribs"] = 0
	for r in fx.rib_log:
		if float(r[0]) < split_t: res["tell_ribs"] += 1
	var spr1 := _kinds(fx)
	res["smoke"] = seen_gas.size()
	res["corridor_sprites"] = int(spr1.get(18, 0)) - int(spr0.get(18, 0))
	res["spin"] = s.get_meta("death_spin", 0.0)
	res["hulk"] = bool(s.get_meta("death_hulk", false))
	var jets := 0
	for b in res["beats"]:
		if String(b).begins_with("flay_jets_"): jets = int(String(b).substr(10))
	res["jets"] = jets
	print("DEATH_VARIETY ", fac, " ", cause, " ", JSON.stringify(res["beats"]))
	world.queue_free()
	await process_frame
	return res


func _scute_count(fx: Node) -> int:
	return fx.find_children("*", "MeshInstance3D", true, false).filter(
		func(node): return node.get_meta("rupture_part", "") == "scute_chip").size()


# Sprites emitted so far, by kind (fx.spr_kinds, on for this check).
func _kinds(fx) -> Dictionary:
	return (fx.spr_kinds as Dictionary).duplicate()
