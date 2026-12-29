extends SceneTree
# Issue 3038: the load cover's death cuts are kept for the session and the hull prep's piece installs can be held.
#   1. a second battle with the same hulls and ship ids takes each cut from the session (no worker), its pieces equal to
#      the first battle's and drawn with the second battle's own materials
#   2. another ship id (other seeds), or the session store switched off, cuts afresh
#   3. while battle.gd holds the installs (fx.cut_hold) the cuts finish on their workers but install nothing; released,
#      the prep finishes with every piece built
#   4. the same geometry with its surfaces sharing materials another way (Artoo on PR 3049) cuts afresh
#   5. clear_static (the quit path) empties the store
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const HULLS := [
	["t560", "res://render/test/fixtures/T560_fx/T560_fx.glb", "hullbreakers", "Cruiser", 1.0],
	["h7a", "res://../contrib/codex/picket_astra_1122/export/hegemony_H7A.glb", "meridian", "Frigate", 0.6],
]
var failures := 0


func _init() -> void:
	GUARD.arm(self, "session_cut_3038_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + message)
	if not ok:
		failures += 1


func _load(path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(ProjectSettings.globalize_path(path).simplify_path(), state) != OK:
		return null
	return doc.generate_scene(state)


func _geometry(pieces: Array) -> Array:
	var geometry: Array = []
	for pc in pieces:
		var surfs: Array = []
		for sd: Dictionary in pc["surfs"]:
			surfs.append([sd["arrays"], sd.get("interior", false), sd.get("fmt", 0)])
		geometry.append([surfs, pc.get("cap", []), pc["n"], pc["pts"], pc.get("lip", []), pc.get("cap_loops", 0)])
	return geometry


# One battle's effects with the two hulls, ids as given; returns [world, fx].
func _battle(ids: Array) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "low"})
	fx.defer_initial_cuts = true
	for i in HULLS.size():
		var hull: Array = HULLS[i]
		var model := _load(hull[1])
		if model == null:
			_check(false, "%s fixture loads" % hull[0])
			return [world, fx]
		var holder := ROOT.hold(world, model)
		fx.add_ship(ids[i], holder, {"faction": hull[2], "cls": hull[3], "size": hull[4], "shielded": false})
	return [world, fx]


func _end(b: Array) -> void:
	(b[0] as Node).remove_child(b[1])
	FX.drain_retired()
	(b[1] as Node).free()
	(b[0] as Node).free()


func _pieces(fx, id: String) -> Array:
	var out = fx.ship(id).get_meta("cut_job", {}).get("out")
	return out if out is Array else []


func _run() -> void:
	DEATH.clear_static()
	var hits0 := DEATH.session_cut_hits
	var a := _battle(["s1", "s2"])
	await a[1].prepare_battle_hulls()
	var first := {}
	for id in ["s1", "s2"]:
		first[id] = _geometry(_pieces(a[1], id))
		_check(not (first[id] as Array).is_empty(), "battle 1 cuts %s (%d pieces)" % [id, (first[id] as Array).size()])
	_check(DEATH.session_cut_hits == hits0, "battle 1 finds nothing in an empty session store")
	_end(a)

	var b := _battle(["s1", "s2"])
	var t0 := Time.get_ticks_usec()
	await b[1].prepare_battle_hulls()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	_check(DEATH.session_cut_hits == hits0 + 2, "battle 2 takes both cuts from the session (%d hits, prep %.0f ms)" % [DEATH.session_cut_hits - hits0, ms])
	for id in ["s1", "s2"]:
		var pieces := _pieces(b[1], id)
		_check(_geometry(pieces) == first[id], "battle 2 %s pieces equal battle 1's" % id)
		var ship = b[1].ship(id)
		var own := {}
		for m in ship.meshes:
			var mi := m as MeshInstance3D
			if mi == null or mi.mesh == null: continue
			for si in mi.mesh.get_surface_count():
				own[mi.get_active_material(si)] = true
		var foreign := 0
		for pc: Dictionary in pieces:
			for sd: Dictionary in pc["surfs"]:
				if not own.has(sd["mat"]): foreign += 1
		_check(foreign == 0 and not pieces.is_empty(), "battle 2 %s pieces draw only its own materials (%d foreign)" % [id, foreign])
		_check(ship.get_meta("cut_job", {}).get("built", false), "battle 2 %s pieces are built" % id)
	_end(b)

	var c := _battle(["s9", "s2"])
	DEATH.session_cut_off = true
	await c[1].prepare_battle_hulls()
	DEATH.session_cut_off = false
	_check(DEATH.session_cut_hits == hits0 + 2, "store switched off: battle 3 cuts afresh")
	_end(c)

	# Same hulls and ids, but two surfaces of s1 now share one material: the kept pieces cannot be mapped, so no hit.
	var f := _battle(["s1", "s2"])
	var shared_one := false
	for m in f[1].ship("s1").meshes:
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null or mi.mesh.get_surface_count() < 2: continue
		if mi.get_active_material(0) != mi.get_active_material(1):
			mi.set_surface_override_material(1, mi.get_active_material(0))
			shared_one = true
			break
	_check(shared_one, "the fixture has a mesh with two surfaces on different materials")
	var before := DEATH.session_cut_hits
	await f[1].prepare_battle_hulls()
	_check(DEATH.session_cut_hits == before + 1, "a new material sharing pattern misses (only s2 hits: %d)" % (DEATH.session_cut_hits - before))
	var foreign := 0
	var own := {}
	for m in f[1].ship("s1").meshes:
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null: continue
		for si in mi.mesh.get_surface_count(): own[mi.get_active_material(si)] = true
	for pc: Dictionary in _pieces(f[1], "s1"):
		for sd: Dictionary in pc["surfs"]:
			if not own.has(sd["mat"]): foreign += 1
	_check(foreign == 0 and not _pieces(f[1], "s1").is_empty(), "its fresh cut draws only its own materials")
	_end(f)

	# The hold: workers run, installs wait.
	var d := _battle(["s7", "s8"])
	var fx = d[1]
	var done := [false]
	var run := func() -> void:
		done[0] = await fx.prepare_battle_hulls()
	run.call()
	while not done[0] and str(fx.prep_step) != "cuts":
		await process_frame
	fx.cut_hold = true
	var tw := Time.get_ticks_msec()
	while Time.get_ticks_msec() - tw < 20000 and not (fx._cut_worker_done(fx.ship("s7")) and fx._cut_worker_done(fx.ship("s8"))):
		await process_frame
	for i in 5:
		await process_frame
	_check(not done[0] and fx.prep_running, "held: the prep waits")
	_check(_pieces(fx, "s7").is_empty() and _pieces(fx, "s8").is_empty() and fx._piece_builds.is_empty(),
		"held: finished cuts install no pieces")
	fx.cut_hold = false
	tw = Time.get_ticks_msec()
	while not done[0] and Time.get_ticks_msec() - tw < 30000:
		await process_frame
	_check(done[0] and not fx.prep_running, "released: the prep finishes")
	_check(not _pieces(fx, "s7").is_empty() and fx.ship("s7").get_meta("cut_job", {}).get("built", false)
		and fx.ship("s8").get_meta("cut_job", {}).get("built", false), "released: every piece is built")
	_end(d)

	DEATH.clear_static()
	var e := _battle(["s1", "s2"])
	var hits := DEATH.session_cut_hits
	await e[1].prepare_battle_hulls()
	_check(DEATH.session_cut_hits == hits, "clear_static empties the store")
	_end(e)

	# Issue 5093 (V3.3): prune_session_cuts drops off-sector factions and trims by LRU count/bytes.
	var count0 := DEATH._session_cut_count
	var bytes0 := DEATH._session_cut_bytes
	var dropped_fac := DEATH.prune_session_cuts(["hullbreakers"])
	_check(count0 == 2 and dropped_fac == 1 and DEATH._session_cut_count == 1
		and DEATH._session_cut_bytes > 0 and DEATH._session_cut_bytes < bytes0,
		"prune_session_cuts drops meridian while keeping hullbreakers (%d dropped, %d bytes left)" % [dropped_fac, DEATH._session_cut_bytes])
	var p := _battle(["s1", "s2"])
	var hits_p := DEATH.session_cut_hits
	await p[1].prepare_battle_hulls()
	_check(DEATH.session_cut_hits == hits_p + 1, "follow-up battle keeps warm hullbreakers hit and re-cuts meridian")
	_end(p)
	var newest_fac := ""
	var newest_at := -1
	var newest_bytes := 0
	for bk: Variant in DEATH._session_cuts:
		var bucket: Array = DEATH._session_cuts[bk]
		for entry: Dictionary in bucket:
			if int(entry["at"]) > newest_at:
				newest_at = int(entry["at"])
				newest_fac = str((bk as Array)[0])
				newest_bytes = int(entry["bytes"])
	var dropped_cnt := DEATH.prune_session_cuts(["hullbreakers", "meridian"], -1, 1)
	var kept_fac := str((DEATH._session_cuts.keys()[0] as Array)[0]) if DEATH._session_cuts.size() == 1 else ""
	_check(dropped_cnt == 1 and DEATH._session_cut_count == 1 and DEATH._session_cut_bytes == newest_bytes and kept_fac == newest_fac,
		"prune_session_cuts max_count=1 keeps newest stamped entry (%s)" % kept_fac)
	var q := _battle(["s1", "s2"])
	await q[1].prepare_battle_hulls()
	_end(q)
	var newest_at2 := -1
	var newest_bytes2 := 0
	for bk2: Variant in DEATH._session_cuts:
		var bucket2: Array = DEATH._session_cuts[bk2]
		for entry2: Dictionary in bucket2:
			if int(entry2["at"]) > newest_at2:
				newest_at2 = int(entry2["at"])
				newest_bytes2 = int(entry2["bytes"])
	var dropped_b := DEATH.prune_session_cuts(["hullbreakers", "meridian"], newest_bytes2, -1)
	_check(dropped_b == 1 and DEATH._session_cut_count == 1 and DEATH._session_cut_bytes == newest_bytes2,
		"prune_session_cuts max_bytes trims oldest entry to fit byte budget (%d bytes)" % DEATH._session_cut_bytes)
	_seeded_prune_differential()

	DEATH.clear_static()
	print("session_cut_3038_check: %d failures" % failures)
	quit(1 if failures else 0)


func _seeded_prune_differential() -> void:
	DEATH.clear_static()
	var fids := preload("res://rules/faction_ids.gd")
	var facs: Array[String] = ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]
	var aliases: Array[String] = ["voidsworn", "corsair", "hegemony", "ithar", "deathless", "chorus"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 5093
	var ref_list: Array[Dictionary] = []
	var tick := 0
	var mismatches := 0
	for _step in 120:
		if rng.randf() < 0.55 or ref_list.is_empty():
			var fi := rng.randi() % facs.size()
			var fac := facs[fi]
			var sz := (1 + rng.randi() % 8) * 1024
			tick += 1
			var bk: Array = [fac, rng.randi() % 3, rng.randi() % 2]
			var entry := {"at": tick, "bytes": sz, "id": tick}
			var bucket: Array = DEATH._session_cuts.get_or_add(bk, [])
			bucket.append(entry)
			DEATH._session_cut_count += 1
			DEATH._session_cut_bytes += sz
			ref_list.append({"fac": fac, "at": tick, "bytes": sz, "id": tick})
		else:
			var keep_raw: Array[String] = []
			var keep_set := {}
			for _k in (1 + rng.randi() % 3):
				var fi := rng.randi() % facs.size()
				var raw := aliases[fi] if rng.randf() < 0.5 else facs[fi]
				keep_raw.append(raw)
				keep_set[fids.canon(raw)] = true
			var max_cnt := -1 if rng.randf() < 0.4 else (1 + rng.randi() % 6)
			var max_b := -1 if rng.randf() < 0.4 else ((1 + rng.randi() % 12) * 1024)
			var got_dropped := DEATH.prune_session_cuts(keep_raw, max_b, max_cnt)
			var before_ref := ref_list.size()
			var kept: Array[Dictionary] = []
			for e in ref_list:
				if keep_set.has(str(e["fac"])):
					kept.append(e)
			ref_list = kept
			while not ref_list.is_empty():
				var cur_b := 0
				for e in ref_list:
					cur_b += int(e["bytes"])
				if not ((max_cnt > 0 and ref_list.size() > max_cnt) or (max_b > 0 and cur_b > max_b)):
					break
				var old_i := 0
				for j in range(1, ref_list.size()):
					if int(ref_list[j]["at"]) < int(ref_list[old_i]["at"]):
						old_i = j
				ref_list.remove_at(old_i)
			var ref_dropped := before_ref - ref_list.size()
			var ref_bytes := 0
			var ref_ids := {}
			for e in ref_list:
				ref_bytes += int(e["bytes"])
				ref_ids[int(e["id"])] = true
			var got_ids := {}
			for bk_v: Variant in DEATH._session_cuts:
				for e_v: Dictionary in (DEATH._session_cuts[bk_v] as Array):
					got_ids[int(e_v["id"])] = true
			if got_dropped != ref_dropped or DEATH._session_cut_count != ref_list.size() \
					or DEATH._session_cut_bytes != ref_bytes or got_ids != ref_ids:
				mismatches += 1
	_check(mismatches == 0, "seeded 120-step differential check matches reference session-cut store (mismatches=%d)" % mismatches)
	DEATH.clear_static()
