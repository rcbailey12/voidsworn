extends SceneTree
# godot --headless --path godot --script res://fx/test/after_cover_cuts_4024_check.gd
# Issue 4024 (Ryan's Dec 15 playtest: "cuts 15266 ms/124 frames" behind the Battle 1 cover, "5525 ms/783 frames" on
# Battle 2): a windowed battle's cover no longer waits on cold death cuts (fx.gd cuts_after_cover, cut_release,
# _pump_after_cover_cuts).
#   1. the same two-hull load with the old wait (every cut finished under the cover) and with the hand-off: once released
#      the prep ends within a few frames while cuts are still running, the pump then finishes them after the cover, and
#      every ship ends with pieces equal to the blocking load's, the same piece count and the same fx.rng state
#   2. a ship killed while its handed-off cut still runs gets its wreck from that same cut (the death path takes it over)
#   3. ships handed over before their cut started: a pristine one is cut as the cover would cut it (a cover cut, no helper
#      lanes), a damaged one takes the live cut a reinforcement takes, a dead one is dropped
#   4. a turret turned since the cover is read at its rest pose for the after-cover snapshot (the cut's inputs match a cut
#      taken at rest) and is left where it was
#   5. the disk store keeps the pristine after-cover cut exactly as it keeps the cover's
#   6. battle.gd turns the hand-off on for a windowed battle (not the title backdrop) and releases it when its warm-ups end
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := preload("res://fx/fx_death_cut_cache.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const SEED := 4024
const HULLS := [
	["t560", "res://render/test/fixtures/T560_fx/T560_fx.glb", "corsair", "Cruiser", 1.0],
	["h7a", "res://../contrib/codex/picket_astra_1122/export/hegemony_H7A.glb", "hegemony", "Frigate", 0.6],
]
const IDS := ["s1", "s2"]
var failures := 0
var scratch := ""


func _init() -> void:
	GUARD.arm(self, "after_cover_cuts_4024_check", 600.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + message)
	if not ok:
		failures += 1


func _load(path: String) -> Node3D:
	var full := ProjectSettings.globalize_path(path).simplify_path()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(full, state) != OK:
		return null
	return doc.generate_scene(state) as Node3D


func _battle(ids: Array = IDS) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "low", "seed": SEED})
	fx.defer_initial_cuts = true
	for i in ids.size():
		var hull: Array = HULLS[i]
		var model := _load(hull[1])
		if model == null:
			_check(false, "%s fixture loads" % hull[0])
			return [world, fx]
		fx.add_ship(ids[i], ROOT.hold(world, model), {"faction": hull[2], "cls": hull[3], "size": hull[4], "shielded": false})
	return [world, fx]


func _end(b: Array) -> void:
	(b[0] as Node).remove_child(b[1])
	FX.drain_retired()
	(b[1] as Node).free()
	(b[0] as Node).free()


# Pieces with each material as its place in the battle's own list (as death_cut_disk_3990_check.gd compares them).
func _canon(v: Variant, mats: Array) -> Variant:
	match typeof(v):
		TYPE_OBJECT:
			var i := mats.find(v)
			return ("mat#%d" % i) if i >= 0 else ("obj:" + (v.get_class() if v != null else "null"))
		TYPE_ARRAY:
			var out: Array = ["A", (v as Array).get_typed_builtin()]
			for e in v:
				out.append(_canon(e, mats))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				if typeof(k) == TYPE_STRING and (k as String).ends_with("_usec"):
					continue
				out[_canon(k, mats)] = _canon(v[k], mats)
			return out
	return v


func _pieces(fx, id: String) -> Array:
	var job: Dictionary = fx.ship(id).get_meta("cut_job", {})
	var pieces = job.get("out")
	return _canon(pieces if pieces is Array else [], DEATH._cut_mats(job) if job.has("surfs") else [])


# One load cover. after: the hand-off is on and released as soon as the cuts start (battle.gd releases it when its
# effect warm-ups end). Returns the frames from the release to the prep's end, the cuts still running then, and, once
# the pump has finished, each ship's pieces and fx.rng's state.
func _cover(after: bool) -> Dictionary:
	var b := _battle()
	var fx = b[1]
	fx.cuts_after_cover = after
	var res := {"done": false, "ok": false}
	var run := func() -> void:
		res["ok"] = await fx.prepare_battle_hulls()
		res["done"] = true
	var t0 := Time.get_ticks_usec()
	run.call()
	var frames := 0
	var released_at := -1
	while not bool(res["done"]) and frames < 20000:
		if after and released_at < 0 and str(fx.prep_step) == "cuts":
			fx.cut_release = true
			released_at = frames
		await process_frame
		frames += 1
	var out := {"ok": res["ok"], "cover_ms": (Time.get_ticks_usec() - t0) / 1000.0,
		"after_release": frames - maxi(released_at, 0), "released": released_at >= 0,
		"pending": fx.after_cover_cuts_pending(), "cuts_clock_ms": int(fx.prep_clock.get("cuts", 0)) / 1000.0}
	var t1 := Time.get_ticks_usec()
	var wait := 0
	while (fx.after_cover_cuts_pending() > 0 or not fx._piece_builds.is_empty()) and wait < 20000:
		await process_frame
		wait += 1
	out["pump_ms"] = (Time.get_ticks_usec() - t1) / 1000.0
	out["pump_frames"] = wait
	out["stats"] = (fx.after_cover_stats as Dictionary).duplicate()
	var pieces := {}
	var built := {}
	for id in IDS:
		pieces[id] = _pieces(fx, id)
		built[id] = bool((fx.ship(id).get_meta("cut_job", {}) as Dictionary).get("built", false))
	out["pieces"] = pieces
	out["built"] = built
	out["rng"] = fx.rng.state
	_end(b)
	return out


func _cover_parts() -> void:
	DEATH.clear_static()
	var base := await _cover(false)
	DEATH.clear_static()   # a fresh launch: the after-cover load cuts cold too
	var after := await _cover(true)
	print("  evidence: blocking cover %.0f ms (cuts step %.0f ms); hand-off cover %.0f ms, %d frames after the release with %d cuts still running, then %.0f ms over %d frames after the cover (%s)"
		% [base["cover_ms"], base["cuts_clock_ms"], after["cover_ms"], after["after_release"], after["pending"], after["pump_ms"], after["pump_frames"], str(after["stats"])])
	_check(base["ok"] and after["ok"] and after["released"], "both loads finish their prep")
	_check(int(after["after_release"]) <= 4, "released, the prep ends within 4 frames (%d)" % after["after_release"])
	_check(int(after["pending"]) > 0, "the cover dropped while cuts were still running (%d)" % after["pending"])
	_check(float(after["cover_ms"]) < float(base["cover_ms"]), "the hand-off cover is shorter than the blocking one (%.0f ms, was %.0f ms)"
		% [after["cover_ms"], base["cover_ms"]])
	for id in IDS:
		_check(not (base["pieces"][id] as Array).is_empty() and after["pieces"][id] == base["pieces"][id],
			"%s ends with the blocking cover's pieces after the cover" % id)
		_check(bool(after["built"][id]), "%s's pieces are built on the live budget after the cover" % id)
	_check(after["rng"] == base["rng"], "fx.rng ends where the blocking cover left it (%d, want %d)" % [after["rng"], base["rng"]])
	_check(int(after["stats"].get("handed", 0)) == 2 and int(after["stats"].get("finished", 0)) == int(after["stats"].get("in_flight", 0)),
		"the pump finished every cut the cover handed on (%s)" % str(after["stats"]))


func _death_first() -> void:
	DEATH.clear_static()
	var b := _battle()
	var fx = b[1]
	fx.cuts_after_cover = true
	var res := {"done": false}
	var run := func() -> void:
		await fx.prepare_battle_hulls()
		res["done"] = true
	run.call()
	var frames := 0
	while not bool(res["done"]) and frames < 20000:
		if str(fx.prep_step) == "cuts":
			fx.cut_release = true
		await process_frame
		frames += 1
	var s = fx.ship("s1")
	var cutting: bool = s.has_meta("cut_task")
	fx.death("s1", "blast")
	var t0 := Time.get_ticks_msec()
	while not bool((s.get_meta("cut_job", {}) as Dictionary).get("built", false)) and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	var job: Dictionary = s.get_meta("cut_job", {})
	_check(cutting, "s1 was still cutting when it died")
	_check(bool(job.get("built", false)) and job.get("out") is Array and not (job["out"] as Array).is_empty(),
		"a ship killed before its handed-off cut finished still breaks up from that cut (%d pieces)" % (job.get("out", []) as Array).size())
	_check(bool(job.get("death_priority", false)), "the death path took the cut over with death priority")
	_end(b)


func _pending_parts() -> void:
	DEATH.clear_static()
	var b := _battle(["p1", "p2"])
	var fx = b[1]
	fx.defer_initial_cuts = false   # after the cover: the live mesh budget
	var a = fx.ship("p1")
	var c = fx.ship("p2")
	c.damage_revision = 1   # hit before its turn came
	var pending: Array[FX.SHIP] = [a, c]
	var none: Array[FX.SHIP] = []
	fx._hand_off_cuts(pending, none, {})
	fx._pump_after_cover_cuts()
	var work_a = a.get_meta("cut_work", null)
	var work_c = c.get_meta("cut_work", null)
	_check(work_a != null and work_a.cover_cut and not work_a.use_helpers,
		"a pristine ship is cut as the cover cuts it (a cover cut), without helper lanes")
	_check(work_c != null and not work_c.cover_cut and not work_c.disk_ok,
		"a ship hit before its turn takes the live cut a reinforcement takes (never a cover or disk cut)")
	_check(int(fx.after_cover_stats.get("started", 0)) == 1 and int(fx.after_cover_stats.get("live", 0)) == 1,
		"the pump counts one after-cover cut and one live cut (%s)" % str(fx.after_cover_stats))
	_check(not fx.cut_background, "cut_background is off again once the snapshot is taken")
	var t0 := Time.get_ticks_msec()
	while fx.after_cover_cuts_pending() > 0 and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	_check(fx.after_cover_cuts_pending() == 0 and (a.get_meta("cut_job", {}) as Dictionary).get("out") is Array,
		"both cuts finish after the cover")
	_end(b)
	# a ship that died before its turn is dropped: the death path cuts it
	DEATH.clear_static()
	b = _battle(["p1"])
	fx = b[1]
	fx.defer_initial_cuts = false
	var d = fx.ship("p1")
	d.dead = true
	var one: Array[FX.SHIP] = [d]
	fx._hand_off_cuts(one, none, {})
	fx._pump_after_cover_cuts()
	_check(not d.has_meta("cut_task") and int(fx.after_cover_stats.get("dropped", 0)) == 1, "a ship dead before its turn is dropped")
	d.dead = false
	_end(b)


# The cut's inputs for p1 taken one of two ways: under the cover at rest, or after the cover with a turret turned.
func _turret_key(turned: bool, restore: bool) -> Array:
	DEATH.clear_static()
	var b := _battle(["s1"])
	var fx = b[1]
	var s = fx.ship("s1")
	var turrets: Array = s.hull.turrets
	if turrets.is_empty():
		_end(b)
		return []
	var node: Node3D = turrets[0]["node"]
	var turned_xf: Transform3D = (turrets[0]["rest"] as Transform3D) * Transform3D(Basis(Vector3.UP, 1.1), Vector3.ZERO)
	if turned:
		node.transform = turned_xf
	if restore:
		fx._after_cover_precompute(s)
	else:
		DEATH.precompute(fx, s, "blast", true, {})
	var left_turned: bool = node.transform.is_equal_approx(turned_xf)
	var cut = s.get_meta("cut_work", null)
	var key: Variant = DEATH._cut_key(cut.inputs) if cut != null else null
	var t0 := Time.get_ticks_msec()
	while not DEATH.finish_precompute(fx, s) and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	_end(b)
	return [key, left_turned]


func _turret_parts() -> void:
	var rest := await _turret_key(false, false)
	if rest.is_empty():
		_check(false, "the T560 fixture has a turret to turn")
		return
	var after := await _turret_key(true, true)
	var raw := await _turret_key(true, false)
	_check(after[0] == rest[0], "a turret turned since the cover is read at its rest pose: the after-cover cut's inputs match the cover's")
	_check(raw[0] != rest[0], "control: snapshotting the turned turret as it stands would change the cut")
	_check(bool(after[1]), "the turned turret is left where it was after the snapshot")


func _disk_parts() -> void:
	scratch = "user://after_cover_cuts_4024_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if DirAccess.make_dir_absolute(scratch) != OK:
		_check(false, "a scratch folder of its own")
		return
	CACHE.directory = scratch
	CACHE.off = false
	CACHE.reset_counts()
	DEATH.clear_static()
	var after := await _cover(true)
	_check(CACHE.count("writes") == 2 and CACHE.entries().size() == 2,
		"the disk store keeps both pristine after-cover cuts (writes %d, entries %d)" % [CACHE.count("writes"), CACHE.entries().size()])
	DEATH.clear_static()
	var hits0 := CACHE.count("hits")
	var again := await _cover(true)
	_check(CACHE.count("hits") == hits0 + 2, "a fresh launch reads them back after the cover (hits %d)" % (CACHE.count("hits") - hits0))
	for id in IDS:
		_check(again["pieces"][id] == after["pieces"][id], "%s's read pieces equal its after-cover cold cut" % id)
	for path in CACHE.entries():
		DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(scratch)
	CACHE.directory = CACHE.DIRECTORY
	CACHE.off = true


func _source_parts() -> void:
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	_check(src.contains("gfx.cuts_after_cover = sliced and not title_backdrop and not args.has(\"cover-cuts\")"),
		"battle.gd turns the hand-off on for a windowed battle, never the title backdrop")
	var a := src.find("\nfunc _warmup(")
	var body := src.substr(a, src.find("\nfunc ", a + 1) - a)
	var finish := body.find("load_phase = \"cut_finish\"")
	var release := body.find("gfx.cut_release = true")
	var wait := body.find("if not await _prep_finished(gen):", finish)
	_check(finish > 0 and release > finish and wait > release, "battle.gd releases the cuts once its warm-ups end, before it waits on the prep")
	var fx_src := FileAccess.get_file_as_string("res://fx/fx.gd")
	_check(fx_src.contains("_pump_after_cover_cuts()   # issue 4024"), "fx.gd step drives the after-cover pump")
	var hull_src := FileAccess.get_file_as_string("res://fx/fx_hull.gd")
	_check(hull_src.contains("_decode_surface_lods(raw_surfs[k]), true, \"room LOD decode\")"),
		"the room LOD decode the ship build waits on runs on a high-priority lane")
	_check(src.contains("add_task(StageIn.bake_paint_prime.bind(work), true, \"ship paint prime\")"),
		"the paint prime the ship build waits on runs on a high-priority lane")
	_check(src.contains("[load] ship build waits: paint primes"), "the ship build names its prime and room waits in the log")


func _run() -> void:
	CACHE.off = true   # parts 1 to 4 cut cold every time; part 5 turns the store on in its own folder
	await _cover_parts()
	await _death_first()
	await _pending_parts()
	await _turret_parts()
	await _disk_parts()
	_source_parts()
	CACHE.off = false
	CACHE.directory = CACHE.DIRECTORY
	DEATH.clear_static()
	FX.clear_static()
	await process_frame
	print("after_cover_cuts_4024_check: %d failures" % failures)
	quit(1 if failures else 0)
