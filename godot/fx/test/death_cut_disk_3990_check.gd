extends SceneTree
# godot --headless --path godot --script res://fx/test/death_cut_disk_3990_check.gd
# Issue 3990 (Moonshot Phase 2, Lane 1): the load cover's pristine death cuts are kept on disk between launches
# (fx/fx_death_cut_cache.gd), and a kept battle stage warms only what a new roster adds (fx/fx_stage_warm.gd).
#   1. a cold battle cuts and writes one entry per hull; with the session store cleared (a fresh launch) the same battle
#      reads them back on the workers: no live cut, pieces byte-equal to the cold cut's, the same fx.rng state, and each
#      job says where its pieces came from (job["disk_cut"]); no real cut (T560, H7A, the C19_51 capital) is rejected
#   2. a flipped byte, a truncated file, a bad checksum, an entry of another version or key, a wrong-shaped payload, a
#      NaN point, a triangle index past the vertex list, a UV or tangent list of the wrong length and a bumped VERSION all
#      miss with no error, and the next battle rebuilds the entry; with the proxy cut switched the keys change, so the
#      entries cut the other way are never served. Astra R1: every piece must carry the cut's complete layout, so a
#      validly signed entry whose piece lacks any field the cut always writes ("n" among them, which the breakup reads
#      unguarded), holds a field the cut never writes, a source_slot without its source_pose (or the reverse), a NaN or
#      infinity in a normal, tangent, colour, UV, hull point, cap or pose, or tangents with no normals misses; the same
#      edits kept valid (a paired slot and pose, finite colours and UV2, a seam tell with its edges) still read; and a
#      real load given such an entry cuts that hull live, installs the cold cut's pieces and rewrites the entry
#      Each run works in its own scratch folder (process id and clock), never follows a link and removes only what it made
#   3. off (and the session store's own switch) reads and writes nothing; a cut that is not pristine (damage rebuilt or a
#      speculative refresh) never reads or writes; the folder cap evicts the oldest entries and never the new one or a
#      stray file; an entry over the per-file cap is never written
#   4. the key's code list covers every script fx_death.gd preloads; an input holding an Object is never keyed
#   5. four battles on one fx: the first (no Meridian ship) warms the roster in full, an identical second plans nothing
#      (short quiet), a third adding a Meridian hull warms only that hull, its faction's kit and the new pilot cards,
#      including the additive arc layers the first never drew (full quiet), a fourth refitting one gun on a known hull
#      resolves only that gun (full quiet), fx.rng untouched throughout; on the kept stage the roster added before the
#      cover's warm-up is never handed to warm_arrival, and a reinforcement after the cover is; a hull's signature
#      follows its quality, cut class and vertex formats. Astra R1: the delta draws only the pilot cards whose
#      signatures are new (none the first warm-up drew, no seam ribbon again), under the same point light as the full
#      warm-up; and a hull mesh whose later surface brings a new vertex format draws the melt glow (and on an authored
#      hull the interiors) though its surface 0 format is known
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := preload("res://fx/fx_death_cut_cache.gd")
const STAGE_WARM := preload("res://fx/fx_stage_warm.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOAD := preload("res://main/load_screen.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
# Each run's own scratch folder is this prefix with its process id and the clock (_own_dir, Astra R1 on issue 3990)
const SCRATCH_PREFIX := "user://death_cuts_check_3990"
const SEED := 3990
const HULLS := [
	["t560", "res://render/test/fixtures/T560_fx/T560_fx.glb", "hullbreakers", "Cruiser", 1.0],
	["h7a", "res://../contrib/codex/picket_astra_1122/export/hegemony_H7A.glb", "meridian", "Frigate", 0.6],
]
const NEW_HULL := ["dv2", "res://fx/test/fixtures/destruct_v2_fixture.glb.gz", "sunward", "Destroyer", 0.8]
const CAPITAL := ["c19", "res://fx/test/fixtures/C19_51_unbaked.glb.gz", "hullbreakers", "Battle-barge", 1.22]
# The stage's guns (fx.gd add_ship keeps them as warm_weapons): battery reads as macro, slug_round.glb; the refit's turbo
# reads as plasma, plasma_orb.glb (fx_weapons.gd LOOK_BY_ID, w2_round_file).
const GUNS := [{"kind": "battery", "id": "battery"}]
const REFIT := [{"kind": "battery", "id": "battery"}, {"kind": "battery", "id": "turbo"}]
const REFIT_ROUND := "plasma_orb.glb"
var failures := 0
var scratch := ""   # this run's own folder (_own_dir), the cache's directory for parts 1 to 3
var scratch_dirs: Array[String] = []   # every folder this run made, outermost first (_release_scratch)
var scratch_files := {}   # path -> true: every file this run created inside its scratch folders


func _init() -> void:
	GUARD.arm(self, "death_cut_disk_3990_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + message)
	if not ok:
		failures += 1


func _load(path: String) -> Node3D:
	var full := ProjectSettings.globalize_path(path).simplify_path()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var result: Error
	if path.ends_with(".gz"):
		result = doc.append_from_buffer(FileAccess.get_file_as_bytes(full).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP),
			full.get_base_dir(), state)
	else:
		result = doc.append_from_file(full, state)
	return doc.generate_scene(state) if result == OK else null


# ---------------------------------------------------------------- part 1 to 3: the load cover's cuts on disk

# One battle's effects with the hulls (the two by default) under the load cover; returns [world, fx].
func _battle(ids: Array, hulls: Array = HULLS) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "low", "seed": SEED})
	fx.defer_initial_cuts = true
	for i in hulls.size():
		var hull: Array = hulls[i]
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


# A whole battle's load cover: [rng state after the prep, {ship id: its pieces in canonical form}, {ship id: its job's
# disk_cut}].
func _prep(ids: Array, hulls: Array = HULLS, off_cover := false) -> Array:
	var b := _battle(ids, hulls)
	var fx = b[1]
	var start := Time.get_ticks_msec()
	var before := [CACHE.count("cold"), CACHE.count("hits"), CACHE.count("writes")]
	await fx.prepare_battle_hulls(off_cover)
	if off_cover:
		var covered := Time.get_ticks_msec() - start
		_check(not fx._opening_live and fx._opening_queue.size() == ids.size() and fx._death_cut_tasks.is_empty()
			and ids.all(func(id): return not fx.ship(id).has_meta("cut_task"))
			and before == [CACHE.count("cold"), CACHE.count("hits"), CACHE.count("writes")],
			"cover exits before any cut worker, cache read or write")
		fx.cover_warm_done()
		var until := start + 60000
		while (fx._opening_live or not fx._piece_builds.is_empty()) and Time.get_ticks_msec() < until:
			fx._step_mesh_work(Time.get_ticks_usec() + FX.LIVE_MESH_BUDGET)
			if fx._opening_live:
				fx._step_opening_cuts()
			await process_frame
		_check(not fx._opening_live and fx._piece_builds.is_empty(), "post-cover cuts and private meshes drain")
		print("  opening hulls: %d ms covered, %d ms after release" % [covered, Time.get_ticks_msec() - start - covered])
	var out := {}
	var disk := {}
	for id in ids:
		var job: Dictionary = fx.ship(id).get_meta("cut_job", {})
		var pieces = job.get("out")
		out[id] = _canon(pieces if pieces is Array else [], DEATH._cut_mats(job) if job.has("surfs") else [])
		disk[id] = job.get("disk_cut")
	var state: int = fx.rng.state
	_own_session_cuts()
	_end(b)
	return [state, out, disk]


# One hull's load-cover cut made by hand, as prepare_battle_hulls makes it (precompute under the cover with a shared
# store), on a hull whose damage was rebuilt (damaged) or as a speculative refresh: {"disk_ok", "disk_cut"}.
func _hand_cut(damaged: bool, refresh: bool) -> Dictionary:
	var b := _battle(["n1"], [HULLS[1]])
	var fx = b[1]
	var s = fx.ship("n1")
	if damaged:
		s.damage_revision = 1
	DEATH.precompute(fx, s, "blast", true, {}, refresh)
	var cut = s.get_meta("cut_work", null)
	var out := {"disk_ok": cut.disk_ok if cut != null else null}
	var t0 := Time.get_ticks_msec()
	while not DEATH.finish_precompute(fx, s) and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	out["disk_cut"] = (s.get_meta("cut_job", {}) as Dictionary).get("disk_cut")
	_own_session_cuts()
	_end(b)
	return out


# Pieces with each material as its place in the battle's own list and any other object as its class: what two battles
# must share for their wrecks to look the same. The cut's own clock readings (*_usec) differ between two cold cuts.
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


# The session store's kept cuts (the worker's own pieces, materials as indexes), by faction, as bytes: strict equality.
func _store_bytes() -> Dictionary:
	var out := {}
	for bucket in DEATH._session_cuts:
		for e: Dictionary in DEATH._session_cuts[bucket]:
			out[str(bucket[0])] = var_to_bytes(e["pieces"])
	return out


# The disk key of the kept cut for one faction (the session store keeps each cut's _cut_key).
func _disk_key(faction: String) -> String:
	for bucket in DEATH._session_cuts:
		if str(bucket[0]) == faction:
			for e: Dictionary in DEATH._session_cuts[bucket]:
				return CACHE.key_for(DEATH.disk_inputs(e["key"]))
	return ""


# The first surface in a stored payload whose arrays carry the given array (an index list, UVs): [piece, surface], or [].
func _surface_with(payload: Dictionary, slot: int) -> Array:
	for pi in (payload["pieces"] as Array).size():
		var surfs: Array = payload["pieces"][pi]["surfs"]
		for si in surfs.size():
			if surfs[si]["arrays"][slot] != null:
				return [pi, si]
	return []


func _listing() -> Dictionary:
	var out := {}
	for path in CACHE.entries():
		out[path] = [FileAccess.get_size(path), FileAccess.get_modified_time(path), FileAccess.get_sha256(path)]
	return out


# Astra R1-R3 on issue 3990: the scratch folders and files are this run's own. _own_dir makes a fresh folder (never
# one already there, a file or a link) and notes it; _own_file records only paths actually written by this run (never
# adopting arbitrary files returned by directory or CACHE.entries() scans). _release_scratch then removes only tracked
# non-link files and attempts empty-only removal on tracked folders innermost first, so any unrelated file (even a
# cache-shaped .bin file) and its parent folder survive cleanup.
func _own_dir(path: String) -> String:
	if path.is_empty() or DirAccess.dir_exists_absolute(path) or FileAccess.file_exists(path) or _is_link(path):
		return ""
	if DirAccess.make_dir_absolute(path) != OK or not DirAccess.dir_exists_absolute(path):
		return ""
	scratch_dirs.append(path)
	return path


func _own_file(path: String) -> void:
	if not path.is_empty():
		scratch_files[path] = true


func _own_session_cuts() -> void:
	for bucket in DEATH._session_cuts:
		for e: Dictionary in DEATH._session_cuts[bucket]:
			var dk: String = CACHE.key_for(DEATH.disk_inputs(e["key"]))
			if not dk.is_empty():
				_own_file(CACHE.path_for(dk))


func _is_link(path: String) -> bool:
	var parent := DirAccess.open(path.get_base_dir())
	return parent != null and parent.is_link(path.get_file())


func _release_scratch() -> void:
	var kept_files := {}
	for fpath in scratch_files.keys():
		var path := str(fpath)
		if _is_link(path):
			kept_files[path] = true
			continue
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
			if FileAccess.file_exists(path):
				kept_files[path] = true
	scratch_files = kept_files
	var kept_dirs: Array[String] = []
	for i in range(scratch_dirs.size() - 1, -1, -1):
		var path: String = scratch_dirs[i]
		if _is_link(path):
			kept_dirs.push_front(path)
			continue
		if DirAccess.dir_exists_absolute(path):
			DirAccess.remove_absolute(path)
			if DirAccess.dir_exists_absolute(path):
				kept_dirs.push_front(path)
	scratch_dirs = kept_dirs


func _rewrite(path: String, bytes: PackedByteArray) -> void:
	_own_file(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _signed(key: String, data: Variant) -> PackedByteArray:
	var bytes := CACHE.encode_entry(data)
	return CACHE.checksum(key, bytes) + bytes


# A deep copy of a stored entry's payload changed by edit (it gets the copy), signed with a good checksum, so only the
# deep checks can reject it.
func _spoiled(key: String, data: Array, edit: Callable) -> PackedByteArray:
	var p: Dictionary = (data[2] as Dictionary).duplicate(true)
	edit.call(p)
	return _signed(key, [data[0], data[1], p])


# The first piece in a payload holding the given field, or -1.
func _piece_with(payload: Dictionary, field: String) -> int:
	for pi in (payload["pieces"] as Array).size():
		if (payload["pieces"][pi] as Dictionary).has(field):
			return pi
	return -1


# A lethal hit may arrive before a speculative task starts or while it runs.
# Neither path may let a late snapshot replace the dying ship's job.
func _early_death() -> void:
	var b := _battle(["active", "queued"])
	var fx = b[1]
	fx.set_process(false)   # this test advances the opening queue by hand
	await fx.prepare_battle_hulls(true)
	fx.cover_warm_done()
	fx._step_opening_cuts()
	for id in ["active", "queued"]:
		var ship = fx.ship(id)
		var active: Dictionary = ship.get_meta("cut_job", {})
		ship.dead = true
		DEATH._prepare_death_cut(fx, ship, "blast")
		var job: Dictionary = ship.get_meta("cut_job", {})
		_check(job.get("death_priority", false) and (active.is_empty() if id == "queued" else is_same(job, active)),
			id + " lethal hit takes priority")
		var until := Time.get_ticks_msec() + 60000
		while ship.has_meta("cut_task") and Time.get_ticks_msec() < until:
			if DEATH.finish_precompute(fx, ship):
				break
			await process_frame
		_check(is_same(ship.get_meta("cut_job", {}), job) and job.get("out") is Array and not job.out.is_empty(),
			id + " lethal hit has its own pieces")
	# Drop stale records without re-submitting either worker.
	for i in 3:
		fx._step_opening_cuts()
	_check(not fx._opening_live and fx._opening_queue.is_empty() and fx._opening_active.is_empty(),
		"no duplicate jobs after early deaths")
	_end(b)


func _disk_parts() -> void:
	scratch = _own_dir("%s_%d_%d" % [SCRATCH_PREFIX, OS.get_process_id(), Time.get_ticks_usec()])
	_check(not scratch.is_empty(), "this run claims a scratch folder of its own (%s)" % scratch)
	if scratch.is_empty():
		return
	_check(_own_dir(scratch).is_empty(), "a folder that is already there is never claimed again")
	CACHE.directory = scratch
	_own_file(scratch.path_join(CACHE.USED_INDEX))
	CACHE.reset_counts()
	DEATH.clear_static()
	_check(not CACHE.code_print().is_empty(), "the cut code fingerprint reads the cut scripts")
	_check(CACHE.VERSION == "2" and CACHE.MAX_BYTES == 512 * 1024 * 1024 and CACHE.MAX_CACHE_BYTES == 8192 * 1024 * 1024,
		"v2 compressed cache defaults: 512 MiB entry cap and 8 GiB folder cap")

	# 1. cold, then a fresh launch's read
	var tc := Time.get_ticks_usec()
	var cold: Array = await _prep(["s1", "s2"], HULLS, true)
	var cold_ms := (Time.get_ticks_usec() - tc) / 1000.0
	_check(CACHE.count("cold") == 2 and CACHE.count("writes") == 2, "battle 1 cuts both hulls cold and writes two entries (cold %d, writes %d)"
		% [CACHE.count("cold"), CACHE.count("writes")])
	_check(CACHE.entries().size() == 2, "two entries in the folder (%d)" % CACHE.entries().size())
	var first_store := _store_bytes()
	var keys := {"hullbreakers": _disk_key("hullbreakers"), "meridian": _disk_key("meridian")}
	_check(FileAccess.file_exists(CACHE.path_for(keys["hullbreakers"])) and FileAccess.file_exists(CACHE.path_for(keys["meridian"])),
		"each hull's entry is named by its SHA-256 key")
	DEATH.clear_static()   # a fresh launch: nothing in the session store
	var hits0 := CACHE.count("hits")
	var session0 := DEATH.session_cut_hits
	var t0 := Time.get_ticks_usec()
	var warm: Array = await _prep(["s1", "s2"], HULLS, true)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	_check(CACHE.count("hits") == hits0 + 2 and CACHE.count("cold") == 2 and DEATH.session_cut_hits == session0,
		"with the session store empty, battle 2 reads both cuts from disk and cuts nothing (hits %d, cold %d)"
		% [CACHE.count("hits") - hits0, CACHE.count("cold")])
	DEATH.clear_static()
	var legacy: Array = await _prep(["s1", "s2"])
	_check(legacy[0] == cold[0] and legacy[1] == cold[1], "off-cover and blocking paths match pieces and RNG")
	var sizes: Array = []
	for path in CACHE.entries():
		sizes.append("%.1f MB" % (FileAccess.get_size(path) / 1048576.0))
	print("  evidence: two hulls including off-cover work, cold %.0f ms, from disk %.0f ms; entries %s" % [cold_ms, ms, ", ".join(sizes)])
	_check(_store_bytes() == first_store and not first_store.is_empty(), "the read pieces are byte-equal to the cold cut's")
	for id in ["s1", "s2"]:
		_check(warm[1][id] == cold[1][id] and not (cold[1][id] as Array).is_empty(), "%s installs the same pieces as its cold cut" % id)
	_check(warm[0] == cold[0], "fx.rng ends the load where the cold cut left it (%d, want %d)" % [warm[0], cold[0]])
	_check(CACHE.count("writes") == 2, "a disk hit writes nothing back")
	_check(cold[2].values().all(func(v): return v is bool and not v) and warm[2].values().all(func(v): return v is bool and v),
		"each job says where its pieces came from: cut cold, then read from disk (cold %s, from disk %s)" % [str(cold[2]), str(warm[2])])
	_check(CACHE.count("rejects") == 0, "the deep checks reject no real cut (T560, H7A)")
	for faction in keys:
		var t_read := Time.get_ticks_usec()
		var entry := CACHE.read(keys[faction])
		print("  evidence: %s entry read and checked in %.1f ms" % [faction, (Time.get_ticks_usec() - t_read) / 1000.0])
		_check(not entry.is_empty() and CACHE.valid_payload(entry), "%s's real entry passes the deep checks" % faction)

	# 1b. the capital: a C19_51 battle-barge's cut, cold then from disk, never rejected (its own folder, so the counts
	# below stay the two hulls')
	var capital_dir := _own_dir(scratch.path_join("capital"))
	_check(not capital_dir.is_empty(), "the capital's folder is this run's own")
	if not capital_dir.is_empty():
		CACHE.directory = capital_dir
		_own_file(capital_dir.path_join(CACHE.USED_INDEX))
		DEATH.clear_static()
		var cap_writes := CACHE.count("writes")
		await _prep(["c1"], [CAPITAL])
		DEATH.clear_static()
		var cap_hits := CACHE.count("hits")
		var t_cap := Time.get_ticks_usec()
		var cap_run: Array = await _prep(["c1"], [CAPITAL])
		print("  evidence: the C19_51 capital's load cover from disk %.0f ms (entry %.1f MB)" % [(Time.get_ticks_usec() - t_cap) / 1000.0,
			(FileAccess.get_size(CACHE.entries()[0]) / 1048576.0) if CACHE.entries().size() == 1 else -1.0])
		_check(CACHE.count("writes") == cap_writes + 1 and CACHE.count("hits") == cap_hits + 1 and CACHE.count("rejects") == 0
			and cap_run[2]["c1"] == true, "the C19_51 capital's cut is written once and read back whole (no reject)")
		for path in CACHE.entries():
			var t_read := Time.get_ticks_usec()
			var key := path.get_file().get_basename()
			_check(not CACHE.read(key).is_empty(), "the capital's real entry passes the full piece checks (read and checked in %.1f ms)"
				% ((Time.get_ticks_usec() - t_read) / 1000.0))
		DEATH.clear_static()
	CACHE.directory = scratch

	# 2. bad entries miss; the next battle rebuilds them
	var hpath := CACHE.path_for(keys["meridian"])
	var good := FileAccess.get_file_as_bytes(hpath)
	var payload_bytes := good.slice(32)
	var cases := {}
	var flipped := good.duplicate()
	flipped[flipped.size() / 2] = flipped[flipped.size() / 2] ^ 0x5a
	cases["a flipped byte"] = flipped
	cases["a truncated file"] = good.slice(0, good.size() / 2)
	cases["a file shorter than its checksum"] = good.slice(0, 20)
	var bad_sum := good.duplicate()
	bad_sum[3] = bad_sum[3] ^ 0xff
	cases["a checksum mismatch"] = bad_sum
	var data = CACHE.unpack(payload_bytes)
	var raw_bytes := var_to_bytes(data)
	_check(data is Array and data.size() == 3 and payload_bytes.size() < raw_bytes.size(),
		"v2 payload compresses smaller on disk (%d < %d bytes)" % [payload_bytes.size(), raw_bytes.size()])
	cases["legacy uncompressed v1 bytes"] = CACHE.checksum(keys["meridian"], raw_bytes) + raw_bytes
	var corrupt_comp := payload_bytes.duplicate()
	corrupt_comp[CACHE.COMP_HEADER_BYTES + 1] = corrupt_comp[CACHE.COMP_HEADER_BYTES + 1] ^ 0xff
	cases["a corrupt compressed payload"] = CACHE.checksum(keys["meridian"], corrupt_comp) + corrupt_comp
	var trunc_comp := payload_bytes.slice(0, CACHE.COMP_HEADER_BYTES + maxi(1, (payload_bytes.size() - CACHE.COMP_HEADER_BYTES) / 2))
	cases["a truncated compressed payload"] = CACHE.checksum(keys["meridian"], trunc_comp) + trunc_comp
	var zero_orig := payload_bytes.duplicate()
	zero_orig.encode_s64(8, 0)
	cases["a zero declared uncompressed size"] = CACHE.checksum(keys["meridian"], zero_orig) + zero_orig
	var huge_orig := payload_bytes.duplicate()
	huge_orig.encode_s64(8, CACHE.MAX_BYTES + 1024)
	cases["an oversized declared uncompressed size"] = CACHE.checksum(keys["meridian"], huge_orig) + huge_orig
	cases["an entry of another version"] = _signed(keys["meridian"], ["0", data[1], data[2]])
	cases["an entry made for another key"] = _signed(keys["meridian"], [data[0], keys["hullbreakers"], data[2]])
	cases["a payload of the wrong type"] = _signed(keys["meridian"], [data[0], data[1], "junk"])
	var bad_mat: Dictionary = (data[2] as Dictionary).duplicate(true)
	bad_mat["pieces"][0]["surfs"][0]["mat"] = int(bad_mat["mat_count"]) + 4
	cases["a material index past the list"] = _signed(keys["meridian"], [data[0], data[1], bad_mat])
	var bad_arrays: Dictionary = (data[2] as Dictionary).duplicate(true)
	bad_arrays["pieces"][0]["surfs"][0]["arrays"] = [PackedVector3Array()]
	cases["a surface with no triangle arrays"] = _signed(keys["meridian"], [data[0], data[1], bad_arrays])
	# The deep checks (Arm B): each payload is signed with a good checksum, so only the shape can reject it.
	var nan_point: Dictionary = (data[2] as Dictionary).duplicate(true)
	var nan_verts: PackedVector3Array = nan_point["pieces"][0]["surfs"][0]["arrays"][Mesh.ARRAY_VERTEX]
	nan_verts[nan_verts.size() / 2] = Vector3(NAN, 0.0, 0.0)
	nan_point["pieces"][0]["surfs"][0]["arrays"][Mesh.ARRAY_VERTEX] = nan_verts
	cases["a NaN point"] = _signed(keys["meridian"], [data[0], data[1], nan_point])
	var at := _surface_with(data[2], Mesh.ARRAY_INDEX)
	_check(not at.is_empty(), "the stored cut has an indexed surface to spoil")
	if not at.is_empty():
		var far_index: Dictionary = (data[2] as Dictionary).duplicate(true)
		var arrays: Array = far_index["pieces"][at[0]]["surfs"][at[1]]["arrays"]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		indices[indices.size() - 1] = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		arrays[Mesh.ARRAY_INDEX] = indices
		cases["a triangle index past the vertex list"] = _signed(keys["meridian"], [data[0], data[1], far_index])
		var neg_index: Dictionary = (data[2] as Dictionary).duplicate(true)
		var neg_arrays: Array = neg_index["pieces"][at[0]]["surfs"][at[1]]["arrays"]
		var neg: PackedInt32Array = neg_arrays[Mesh.ARRAY_INDEX]
		neg[0] = -1
		neg_arrays[Mesh.ARRAY_INDEX] = neg
		cases["a negative triangle index"] = _signed(keys["meridian"], [data[0], data[1], neg_index])
	var short_uv: Dictionary = (data[2] as Dictionary).duplicate(true)
	var uv_arrays: Array = short_uv["pieces"][0]["surfs"][0]["arrays"]
	var uv_count := (uv_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() - 1
	var uv := PackedVector2Array()
	uv.resize(uv_count)
	uv_arrays[Mesh.ARRAY_TEX_UV] = uv
	cases["a UV list one short"] = _signed(keys["meridian"], [data[0], data[1], short_uv])
	var short_tan: Dictionary = (data[2] as Dictionary).duplicate(true)
	var tan_arrays: Array = short_tan["pieces"][0]["surfs"][0]["arrays"]
	var tangents := PackedFloat32Array()
	tangents.resize(4 * (tan_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() - 1)
	tan_arrays[Mesh.ARRAY_TANGENT] = tangents
	cases["a tangent list of the wrong length"] = _signed(keys["meridian"], [data[0], data[1], short_tan])
	var bad_cen: Dictionary = (data[2] as Dictionary).duplicate(true)
	bad_cen["pieces"][0]["cen"] = Vector3(INF, 0.0, 0.0)
	cases["a piece centre at infinity"] = _signed(keys["meridian"], [data[0], data[1], bad_cen])
	# Astra R1: the complete piece layout. Every field the cut always writes is required (the breakup reads "n" unguarded);
	# each is dropped in turn from a validly signed entry.
	var hk: String = keys["meridian"]
	for field: String in CACHE.PIECE_REQUIRED:
		cases["a piece with no \"%s\"" % field] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0].erase(field))
	for field: String in CACHE.SURF_REQUIRED:
		cases["a surface with no \"%s\"" % field] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0]["surfs"][0].erase(field))
	cases["a piece whose \"n\" is text"] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0]["n"] = "12")
	cases["a negative piece vertex count"] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0]["n"] = -1)
	cases["a piece field the cut never writes (a label split's)"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["segments"] = PackedInt32Array([0]))
	cases["a payload field _disk_pack never writes"] = _spoiled(hk, data, func(p: Dictionary) -> void: p["extra"] = 1)
	cases["a surface field the cut never writes (a label joint face)"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		var sd: Dictionary = p["pieces"][0]["surfs"][0]
		sd["joint_face"] = "joint"
		sd["joint"] = 0
		sd["other_piece"] = 1)
	cases["a turret index below -1"] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0]["surfs"][0]["tur"] = -2)
	cases["a source slot with no source pose"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["surfs"][0]["source_slot"] = Vector2i(0, 0)
		p["pieces"][0]["surfs"][0].erase("source_pose"))   # issue 4183: a Meridian cut now writes the pair
	cases["a source pose with no source slot"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["surfs"][0]["source_pose"] = Transform3D.IDENTITY
		p["pieces"][0]["surfs"][0].erase("source_slot"))
	cases["a negative source slot"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["surfs"][0]["source_slot"] = Vector2i(-1, 0)
		p["pieces"][0]["surfs"][0]["source_pose"] = Transform3D.IDENTITY)
	cases["a NaN source pose"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["surfs"][0]["source_slot"] = Vector2i(0, 0)
		p["pieces"][0]["surfs"][0]["source_pose"] = Transform3D(Basis.IDENTITY, Vector3(NAN, 0.0, 0.0)))
	# non-finite attributes: normals, tangents, colours, both UV sets, and tangents with no normals to go with them
	cases["a NaN normal"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		var arr: Array = p["pieces"][0]["surfs"][0]["arrays"]
		var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		nrm[nrm.size() / 2] = Vector3(0.0, NAN, 0.0)
		arr[Mesh.ARRAY_NORMAL] = nrm)
	cases["a NaN tangent"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		var arr: Array = p["pieces"][0]["surfs"][0]["arrays"]
		var tan: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		tan[2] = NAN
		arr[Mesh.ARRAY_TANGENT] = tan)
	cases["an infinite tangent"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		var arr: Array = p["pieces"][0]["surfs"][0]["arrays"]
		var tan: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		tan[tan.size() - 1] = -INF
		arr[Mesh.ARRAY_TANGENT] = tan)
	cases["tangents with no normals"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		(p["pieces"][0]["surfs"][0]["arrays"] as Array)[Mesh.ARRAY_NORMAL] = null)
	var colours := func(bad: bool) -> Callable:
		return func(p: Dictionary) -> void:
			var arr: Array = p["pieces"][0]["surfs"][0]["arrays"]
			var col := PackedColorArray()
			col.resize((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
			col.fill(Color.WHITE)
			if bad:
				col[0] = Color(1.0, NAN, 1.0, 1.0)
			arr[Mesh.ARRAY_COLOR] = col
	cases["a NaN colour"] = _spoiled(hk, data, colours.call(true))
	var uv2 := func(bad: bool) -> Callable:
		return func(p: Dictionary) -> void:
			var arr: Array = p["pieces"][0]["surfs"][0]["arrays"]
			var uv_b := PackedVector2Array()
			uv_b.resize((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
			if bad:
				uv_b[uv_b.size() - 1] = Vector2(INF, 0.0)
			arr[Mesh.ARRAY_TEX_UV2] = uv_b
	cases["an infinite UV2"] = _spoiled(hk, data, uv2.call(true))
	var uv_at := _surface_with(data[2], Mesh.ARRAY_TEX_UV)
	_check(not uv_at.is_empty(), "the stored cut has a UV'd surface to spoil")
	if not uv_at.is_empty():
		cases["a NaN UV"] = _spoiled(hk, data, func(p: Dictionary) -> void:
			var arr: Array = p["pieces"][uv_at[0]]["surfs"][uv_at[1]]["arrays"]
			var uv_a: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
			uv_a[0] = Vector2(NAN, 0.0)
			arr[Mesh.ARRAY_TEX_UV] = uv_a)
	# non-finite piece points and numbers: the collision hull, the sample points, the torn edge and lip, the scorch marks,
	# the hull length and reach, and the seal (cap)
	for field: String in ["hull", "pts", "edge", "lip", "sec_sites"]:
		cases["a NaN %s point" % field] = _spoiled(hk, data, func(p: Dictionary) -> void:
			p["pieces"][0][field] = PackedVector3Array([Vector3.ZERO, Vector3(NAN, 0.0, 0.0)]))
	cases["an infinite scorch mark"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["scorch"] = [Vector4(INF, 0.0, 0.0, 1.0)])
	cases["a scorch mark that is no Vector4"] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0]["scorch"] = ["mark"])
	cases["a zero hull length"] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0]["L"] = 0.0)
	cases["a NaN reach"] = _spoiled(hk, data, func(p: Dictionary) -> void: p["pieces"][0]["reach"] = NAN)
	var cap_i := _piece_with(data[2], "cap")
	_check(cap_i >= 0, "the stored cut has a sealed piece to spoil")
	if cap_i >= 0:
		cases["a NaN cap point"] = _spoiled(hk, data, func(p: Dictionary) -> void:
			var cap: Array = p["pieces"][cap_i]["cap"]
			var cv: PackedVector3Array = cap[Mesh.ARRAY_VERTEX]
			cv[0] = Vector3(NAN, 0.0, 0.0)
			cap[Mesh.ARRAY_VERTEX] = cv)
		cases["a NaN cap normal"] = _spoiled(hk, data, func(p: Dictionary) -> void:
			var cap: Array = p["pieces"][cap_i]["cap"]
			var cn: PackedVector3Array = cap[Mesh.ARRAY_NORMAL]
			cn[0] = Vector3(NAN, 0.0, 0.0)
			cap[Mesh.ARRAY_NORMAL] = cn)
	# the seam tell: its arrays come only with its edges, in pairs
	var tell_edges := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT])
	cases["a seam tell with no edges"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["tell_arrays"] = PILOT.seam_arrays(tell_edges))
	cases["seam tell edges out of pairs"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["tell_edges"] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
		p["pieces"][0]["tell_arrays"] = [])
	# the same edits kept valid read back, so each case above misses for its fault and not for the edit
	var controls := {}
	controls["a paired source slot and pose"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["surfs"][0]["source_slot"] = Vector2i(0, 0)
		p["pieces"][0]["surfs"][0]["source_pose"] = Transform3D.IDENTITY)
	controls["finite colours on every vertex"] = _spoiled(hk, data, colours.call(false))
	controls["finite UV2 on every vertex"] = _spoiled(hk, data, uv2.call(false))
	controls["a seam tell with its edges"] = _spoiled(hk, data, func(p: Dictionary) -> void:
		p["pieces"][0]["tell_edges"] = tell_edges
		p["pieces"][0]["tell_arrays"] = PILOT.seam_arrays(tell_edges))
	for name: String in controls:
		_rewrite(hpath, controls[name])
		var rejects := CACHE.count("rejects")
		_check(not CACHE.read(keys["meridian"]).is_empty() and CACHE.count("rejects") == rejects, "%s reads (the control)" % name)
	for name: String in cases:
		_rewrite(hpath, cases[name])
		var rejects := CACHE.count("rejects")
		_check(CACHE.read(keys["meridian"]).is_empty() and CACHE.count("rejects") == rejects + 1, "%s misses" % name)
	_rewrite(hpath, good)
	_check(not CACHE.read(keys["meridian"]).is_empty(), "the untouched entry reads back")
	CACHE.file_limit = 1024
	_check(CACHE.read(keys["meridian"]).is_empty(), "an entry over the per-file cap is not read")
	CACHE.file_limit = CACHE.MAX_BYTES
	# a corrupt entry in a real load: that hull cuts cold again, the other reads, the entry is rewritten whole
	_rewrite(hpath, flipped)
	DEATH.clear_static()
	var cold0 := CACHE.count("cold")
	var hits1 := CACHE.count("hits")
	var rebuilt: Array = await _prep(["s1", "s2"])
	_check(CACHE.count("cold") == cold0 + 1 and CACHE.count("hits") == hits1 + 1, "a corrupt entry: that hull cuts again, the other reads")
	var reread := CACHE.read(keys["meridian"])
	_check(not reread.is_empty() and _canon(reread["pieces"], []) == _canon(data[2]["pieces"], []),
		"the rebuilt entry reads back with the same pieces as the first")
	_check(rebuilt[1]["s2"] == cold[1]["s2"] and rebuilt[0] == cold[0], "the rebuilt cut installs the same pieces, fx.rng the same")
	# Astra R1: a validly signed entry whose piece has no "n" (the breakup's main-piece pick reads it unguarded) in a real
	# load: rejected on the worker, that hull cuts live with no error, the other reads, the entry is rewritten whole
	_rewrite(hpath, cases["a piece with no \"n\""])
	DEATH.clear_static()
	var cold_n := CACHE.count("cold")
	var hits_n := CACHE.count("hits")
	var rejects_n := CACHE.count("rejects")
	var relive: Array = await _prep(["s1", "s2"])
	_check(CACHE.count("rejects") == rejects_n + 1 and CACHE.count("cold") == cold_n + 1 and CACHE.count("hits") == hits_n + 1,
		"a piece with no \"n\" in a real load: rejected, that hull cuts live, the other reads")
	_check(relive[1]["s2"] == cold[1]["s2"] and relive[2]["s2"] == false and relive[0] == cold[0],
		"the live cut installs the cold cut's pieces, says it was cut, fx.rng the same")
	var rewritten := CACHE.read(keys["meridian"])
	_check(not rewritten.is_empty() and (rewritten["pieces"] as Array).all(func(pc: Dictionary) -> bool: return pc.has("n")),
		"the entry is rewritten whole, every piece with its \"n\"")
	# a bumped VERSION: every key changes, so both miss and the new entries sit beside the old ones until the cap
	CACHE.version = "3990-bumped"
	var bumped := CACHE.key_for({"probe": 1})
	CACHE.version = CACHE.VERSION
	_check(bumped != CACHE.key_for({"probe": 1}), "VERSION is in the key")
	CACHE.version = "3990-bumped"
	DEATH.clear_static()
	cold0 = CACHE.count("cold")
	var writes0 := CACHE.count("writes")
	await _prep(["s1", "s2"])
	CACHE.version = CACHE.VERSION
	_check(CACHE.count("cold") == cold0 + 2 and CACHE.count("writes") == writes0 + 2 and CACHE.entries().size() == 4,
		"a bumped VERSION misses both entries and writes two new ones (%d entries)" % CACHE.entries().size())
	# the dense hulls' proxy cut switched the other way (VS_DESTRUCT_PROXY): new keys, so the entries cut with it never serve
	var proxy_was: bool = DEATH.PROXY.enabled()
	DEATH.PROXY.enabled_override = 0 if proxy_was else 1
	DEATH.clear_static()
	cold0 = CACHE.count("cold")
	var hits_p := CACHE.count("hits")
	await _prep(["s1", "s2"])
	DEATH.PROXY.enabled_override = -1
	_check(CACHE.count("cold") == cold0 + 2 and CACHE.count("hits") == hits_p and CACHE.entries().size() == 6,
		"the proxy switch flipped: both cuts miss the entries cut the other way and cut cold (%d entries)" % CACHE.entries().size())
	DEATH.clear_static()

	# 3. off: no read, no write
	var listing := _listing()
	var reads0 := CACHE.count("reads")
	writes0 = CACHE.count("writes")
	cold0 = CACHE.count("cold")
	CACHE.off = true
	DEATH.clear_static()
	var off_run: Array = await _prep(["s1", "s2"])
	await _early_death()
	CACHE.off = false
	_check(CACHE.count("reads") == reads0 and CACHE.count("writes") == writes0 and CACHE.count("cold") == cold0,
		"off: the cuts run with no disk read or write")
	_check(_listing() == listing, "off: the folder is untouched")
	_check(off_run[1]["s1"] == cold[1]["s1"] and off_run[0] == cold[0], "off: the cold cut matches the first battle's")
	DEATH.session_cut_off = true
	DEATH.clear_static()
	await _prep(["s1", "s2"])
	DEATH.session_cut_off = false
	_check(CACHE.count("reads") == reads0 and CACHE.count("writes") == writes0, "the session store's off switch keeps the disk off too")
	DEATH.clear_static()

	# 3b. the gate on one cut, and an input that is not plain data
	var work := DEATH.CutWork.new()
	work.inputs = {"seeds": PackedVector3Array([Vector3.ONE]), "surfs": [], "faction": "hullbreakers", "L": 1.0}
	work.cover_cut = true
	work.disk_ok = true   # precompute's pristine gate
	work.skip_lods()
	_check(not DEATH._disk_key(work).is_empty(), "a pristine cover cut with plain inputs has a disk key")
	work.disk_ok = false
	_check(DEATH._disk_key(work).is_empty(), "a cover cut precompute did not find pristine has no disk key")
	work.disk_ok = true
	DEATH.PROXY.enabled_override = 1
	var key_on := DEATH._disk_key(work)
	DEATH.PROXY.enabled_override = 0
	var key_off := DEATH._disk_key(work)
	DEATH.PROXY.enabled_override = -1
	_check(not key_on.is_empty() and not key_off.is_empty() and key_on != key_off, "the proxy cut switch is in the disk key")
	CACHE.off = true
	_check(DEATH._disk_key(work).is_empty(), "off: no key")
	CACHE.off = false
	work.cover_cut = false
	_check(DEATH._disk_key(work).is_empty(), "a cut outside the load cover never touches the disk")
	work.cover_cut = true
	var unkeyed := CACHE.count("unkeyed")
	work.inputs["open_wounds"] = [RefCounted.new()]
	_check(DEATH._disk_key(work).is_empty() and CACHE.count("unkeyed") == unkeyed + 1, "an input holding an Object is never keyed")
	var live := DEATH.CutWork.new()
	live.inputs = {"seeds": PackedVector3Array(), "surfs": [], "faction": "hullbreakers", "L": 1.0}
	live.cover_cut = true
	live.disk_ok = true
	_check(DEATH._disk_key(live).is_empty(), "a cut that keeps its LODs never touches the disk")
	_check(CACHE.pack(keys["hullbreakers"], {"pieces": [{"surfs": [{"mat": RefCounted.new()}]}]}).is_empty(),
		"a payload holding an Object is never packed")
	# a real cover cut that is not pristine: damage already rebuilt on the hull, or a speculative refresh. Arm B's gate:
	# it never reads, writes or counts on the disk, and its job says it was cut
	for c in [[true, false, "a hull whose damage was rebuilt (damage_revision 1)"], [false, true, "a speculative refresh"]]:
		DEATH.clear_static()
		var r0 := [CACHE.count("reads"), CACHE.count("writes"), CACHE.count("cold"), CACHE.count("hits")]
		var hand: Dictionary = await _hand_cut(c[0], c[1])
		var r1 := [CACHE.count("reads"), CACHE.count("writes"), CACHE.count("cold"), CACHE.count("hits")]
		_check(hand["disk_ok"] == false and r1 == r0 and hand["disk_cut"] == false,
			"%s never touches the disk (%s, counts %s to %s)" % [c[2], str(hand), str(r0), str(r1)])
	DEATH.clear_static()
	var reads_h := CACHE.count("reads")
	var pristine: Dictionary = await _hand_cut(false, false)
	_check(pristine["disk_ok"] == true and CACHE.count("reads") == reads_h + 1 and pristine["disk_cut"] is bool,
		"the same hull's pristine cover cut does use the disk (%s)" % str(pristine))
	DEATH.clear_static()

	# 3c. the folder cap (the last of parts 1 to 3: with no folder of its own it is skipped)
	var cap_dir := _own_dir(scratch.path_join("cap"))
	_check(not cap_dir.is_empty(), "the folder cap's folder is this run's own")
	if cap_dir.is_empty():
		CACHE.directory = CACHE.DIRECTORY
		return
	CACHE.directory = cap_dir
	_own_file(cap_dir.path_join(CACHE.USED_INDEX))
	var names := PackedStringArray()
	for i in 3:
		names.append(CACHE.key_for({"cap": i}))
	var blob := PackedByteArray()
	blob.resize(1000)
	CACHE.cache_limit = 2500
	_rewrite(CACHE.directory.path_join("notes.txt"), blob)
	_rewrite(CACHE.directory.path_join(names[0] + ".bin.123.tmp"), blob)
	for i in 3:
		_check(CACHE.write(names[i], blob), "cap entry %d written" % i)
		_own_file(CACHE.path_for(names[i]))
		if i < 2:
			OS.delay_msec(1100)   # modified times count whole seconds
	var left := CACHE.entries()
	_check(left.size() == 2 and not left.has(CACHE.path_for(names[0])) and left.has(CACHE.path_for(names[2])),
		"over the cap the oldest entry goes and the new one stays (%d left)" % left.size())
	_check(FileAccess.file_exists(CACHE.directory.path_join("notes.txt")) and FileAccess.file_exists(CACHE.directory.path_join(names[0] + ".bin.123.tmp")),
		"a stray file and a write in flight are never evicted")
	CACHE.cache_limit = 10
	_check(CACHE.write(names[0], blob) and CACHE.entries() == PackedStringArray([CACHE.path_for(names[0])]),
		"an entry larger than the whole cap still keeps itself and evicts the rest")
	_own_file(CACHE.path_for(names[0]))
	CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	CACHE.file_limit = 512
	_check(not CACHE.write(names[1], blob) and not FileAccess.file_exists(CACHE.path_for(names[1])), "an entry over the per-file cap is never written")
	CACHE.file_limit = CACHE.MAX_BYTES

	# 3d. true used.json LRU eviction (issue 5341): reading A refreshes recency above B so writing C evicts B.
	var lru_dir := _own_dir(scratch.path_join("lru"))
	_check(not lru_dir.is_empty(), "the LRU folder is this run's own")
	if not lru_dir.is_empty():
		CACHE.directory = lru_dir
		_own_file(lru_dir.path_join(CACHE.USED_INDEX))
		var lru_payload: Dictionary = (data[2] as Dictionary).duplicate(true)
		var key_a := CACHE.key_for({"lru": "A"})
		var key_b := CACHE.key_for({"lru": "B"})
		var key_c := CACHE.key_for({"lru": "C"})
		var key_d := CACHE.key_for({"lru": "D"})
		var bytes_a := CACHE.pack(key_a, lru_payload)
		var bytes_b := CACHE.pack(key_b, lru_payload)
		var bytes_c := CACHE.pack(key_c, lru_payload)
		var bytes_d := CACHE.pack(key_d, lru_payload)
		CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
		_check(CACHE.write(key_a, bytes_a) and CACHE.write(key_b, bytes_b), "LRU writes A then B")
		_own_file(CACHE.path_for(key_a))
		_own_file(CACHE.path_for(key_b))
		var hit_a := CACHE.read(key_a)
		_check(not hit_a.is_empty() and hit_a == lru_payload, "LRU read(A) hits bit-identically and refreshes recency")
		var size_a := FileAccess.get_size(CACHE.path_for(key_a))
		CACHE.cache_limit = size_a + bytes_c.size() + 32 + 64
		_check(CACHE.write(key_c, bytes_c), "LRU write(C) triggers prune")
		_own_file(CACHE.path_for(key_c))
		var lru_left := CACHE.entries()
		_check(lru_left.size() == 2 and lru_left.has(CACHE.path_for(key_a)) and lru_left.has(CACHE.path_for(key_c))
			and not lru_left.has(CACHE.path_for(key_b)) and not lru_left.has(lru_dir.path_join(CACHE.USED_INDEX)),
			"LRU evicts unread B while keeping recently read A and new C")
		_check(FileAccess.file_exists(lru_dir.path_join(CACHE.USED_INDEX)), "used.json persists beside cache entries")
		_rewrite(lru_dir.path_join(CACHE.USED_INDEX), "{corrupt".to_utf8_buffer())
		_check(CACHE.read(key_a) == lru_payload, "corrupt used.json rebuilds cleanly on read(A)")
		CACHE.cache_limit = size_a + bytes_d.size() + 32 + 64
		_check(CACHE.write(key_d, bytes_d), "write(D) succeeds after corrupt used.json recovery")
		_own_file(CACHE.path_for(key_d))
		var rec_left := CACHE.entries()
		_check(rec_left.size() == 2 and rec_left.has(CACHE.path_for(key_a)) and rec_left.has(CACHE.path_for(key_d))
			and not rec_left.has(CACHE.path_for(key_c)),
			"after corrupt used.json recovery, refreshed A and new D survive while C is evicted")
		CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	CACHE.directory = CACHE.DIRECTORY


# ---------------------------------------------------------------- part 4: the code list

func _code_list() -> void:
	var src := FileAccess.get_file_as_string("res://fx/fx_death.gd")
	var re := RegEx.create_from_string("preload\\(\"(res://[^\"]+\\.gd)\"\\)")
	var missing: Array = []
	for m in re.search_all(src):
		if not CACHE.CODE.has(m.get_string(1)) and not missing.has(m.get_string(1)):
			missing.append(m.get_string(1))
	_check(missing.is_empty(), "the key's code list holds every script fx_death.gd preloads (missing %s)" % str(missing))


# ---------------------------------------------------------------- part 5: the kept stage's warm delta

# guns: the ship's weapons as the battle view lists them (fx.gd add_ship keeps them as warm_weapons). cut_on_arrival
# false keeps a ship added with defer_initial_cuts off from starting its death cut (the warm-up is all this part tests).
func _hold_scene(world: Node3D, scene: PackedScene, fx, id: String, hull: Array, guns: Array = GUNS) -> Node3D:
	var holder := ROOT.hold(world, scene.instantiate() as Node3D)
	fx.add_ship(id, holder, {"faction": hull[2], "cls": hull[3], "size": hull[4], "shielded": false, "weapons": guns,
		"cut_on_arrival": false})
	return holder


# A hull's signature with every mesh swapped for a copy holding only its points and triangles (another vertex format,
# the same surface count), then put back.
func _stripped_sig(s, quality: String) -> String:
	var keep: Array = []
	for m in s.meshes:
		var mi := m as MeshInstance3D
		keep.append(mi.mesh if mi != null else null)
		if mi == null or not mi.mesh is ArrayMesh:
			continue
		var bare := ArrayMesh.new()
		for si in mi.mesh.get_surface_count():
			var src: Array = mi.mesh.surface_get_arrays(si)
			var arrays: Array = []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = src[Mesh.ARRAY_VERTEX]
			arrays[Mesh.ARRAY_INDEX] = src[Mesh.ARRAY_INDEX]
			bare.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mi.mesh = bare
	var sig := STAGE_WARM.hull_sig(s, quality)
	for i in s.meshes.size():
		var mi := s.meshes[i] as MeshInstance3D
		if mi != null:
			mi.mesh = keep[i]
	return sig


func _next_battle(fx, holders: Array) -> void:
	fx.park_encounter()
	for n in fx.encounter_nodes():
		if is_instance_valid(n):
			(n as Node).free()
	for h in holders:
		if is_instance_valid(h):
			(h as Node).free()
	holders.clear()
	fx.reset_encounter()


func _distinct_meshes(fx, id: String) -> int:
	var seen := {}
	for m in fx.ship(id).meshes:
		var mi := m as MeshInstance3D
		if mi != null and mi.mesh != null:
			seen[mi.mesh.get_instance_id()] = true
	return seen.size()


# The additive pilot card (layers/pilot.gd card_material additive: the card shader, ROUTE_BAKED, with blend_add). The seam
# tell is additive too, but it is no card and every warm-up draws it.
func _additive(m) -> bool:
	if not m is ShaderMaterial or (m as ShaderMaterial).shader == null:
		return false
	var code: String = (m as ShaderMaterial).shader.code
	return code.contains("blend_add") and code.contains("#define ROUTE_BAKED")


# Pilot resources the stage keeps (warmup and warmup_delta), and how many draw with the additive pilot shader.
func _kept_additive(fx) -> int:
	var n := 0
	for r in fx.dstate.get("pilot_warm_resources", []):
		if _additive(r):
			n += 1
	return n


# The pilot cards a warm-up root holds (queued for removal, not freed yet, with zero closing frames), and the additive ones.
func _drawn_cards(stage: Node) -> Vector2i:
	var all := 0
	var add := 0
	if stage == null:
		return Vector2i(-1, -1)
	for c in stage.find_children("PilotWarmCard*", "MeshInstance3D", true, false):
		all += 1
		if _additive((c as MeshInstance3D).material_override):
			add += 1
	return Vector2i(all, add)


# The signature (layers/pilot.gd card_sig) of every pilot card a warm-up root holds, one per card.
func _card_sigs_in(stage: Node) -> Array:
	var out: Array = []
	if stage == null:
		return out
	for c in stage.find_children("PilotWarmCard*", "MeshInstance3D", true, false):
		out.append(PILOT.card_sig((c as MeshInstance3D).material_override))
	return out


# The one point light a warm-up root holds, as [shadow on, shadow mode, energy, range], or [] when it holds none or more.
func _light_of(stage: Node) -> Array:
	if stage == null:
		return []
	var lights := stage.find_children("*", "OmniLight3D", true, false)
	if lights.size() != 1:
		return []
	var l := lights[0] as OmniLight3D
	return [l.shadow_enabled, l.omni_shadow_mode, l.light_energy, l.omni_range]


# Astra R1 on issue 3990: the melt glow and the interiors are drawn once per vertex format over a whole hull mesh, so a mesh
# is new to them when any of its surfaces has a new format. A mesh whose surface 0 has a format the stage already warmed
# and whose surface 1 brings a new one (points, colours and an index list) draws the melt glow once (and, on an authored
# hull with Wounds V2, the two interior shaders), marking the new format; the same two surfaces again draw nothing. Keyed
# on surface 0 alone, the new format was skipped. The probe lends a stage ship the meshes, then gives its own back.
func _multi_surface_formats(fx) -> void:
	var s = null
	for id in ["s1", "s2"]:
		var cand = fx.ship(id)
		if cand != null and (s == null or (cand.hull.authored and not s.hull.authored)):
			s = cand
	var src: MeshInstance3D = null
	for m in (s.meshes if s != null else []):
		var mi := m as MeshInstance3D
		if mi != null and mi.mesh is ArrayMesh and mi.mesh.get_surface_count() > 0:
			src = mi
			break
	if src == null:
		_check(false, "a stage hull has a mesh to lend the multi-surface probe")
		return
	var first := _probe_mesh(src.mesh, false)
	var both := _probe_mesh(src.mesh, true)
	var f0 := both.surface_get_format(0)
	var f1 := both.surface_get_format(1)
	var interiors: bool = DEATH.BREACH.v2_on() and s.hull.authored
	var holder := Node3D.new()
	var lent := MeshInstance3D.new()
	holder.add_child(lent)
	var keep: Array = s.meshes
	s.meshes = [lent]
	lent.mesh = first
	fx._warm_hull_meshes(holder, s, {}, 0)   # surface 0's format is warm from here, if battle 1 had not warmed it already
	var melt0 := int(fx.stats.get("melt_warm_draws", 0))
	var inner0 := int(fx.stats.get("interior_warm_draws", 0))
	_check(f0 != f1 and fx._warm_seen.has("melt_warm_%d" % f0) and not fx._warm_seen.has("melt_warm_%d" % f1),
		"the probe's surface 0 format (%d) is warm and its surface 1 format (%d) is new" % [f0, f1])
	lent.mesh = both
	fx._warm_hull_meshes(holder, s, {}, 0)
	var melt1 := int(fx.stats.get("melt_warm_draws", 0))
	var inner1 := int(fx.stats.get("interior_warm_draws", 0))
	_check(melt1 == melt0 + 1 and fx._warm_seen.has("melt_warm_%d" % f1),
		"a known surface 0 and a new surface 1 format: the melt glow draws once for the new format (%d draws)" % (melt1 - melt0))
	if interiors:
		_check(inner1 == inner0 + 2, "on the authored hull the two interior shaders draw once for the new format (%d draws)" % (inner1 - inner0))
	else:
		print("  note: no authored hull with Wounds V2 on this stage, the interior half of the probe is skipped")
	var again := MeshInstance3D.new()
	holder.add_child(again)
	again.mesh = _probe_mesh(src.mesh, true)
	s.meshes = [again]
	fx._warm_hull_meshes(holder, s, {}, 0)
	_check(int(fx.stats.get("melt_warm_draws", 0)) == melt1 and int(fx.stats.get("interior_warm_draws", 0)) == inner1,
		"the same two formats again draw no melt glow or interior")
	s.meshes = keep
	holder.free()


# The probe's mesh: the stage hull's own surface 0 (a format the stage drew), and with second a surface 1 in another
# vertex format (points, colours and an index list), both with that surface's material.
func _probe_mesh(source: Mesh, second: bool) -> ArrayMesh:
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, source.surface_get_arrays(0))
	out.surface_set_material(0, source.surface_get_material(0))
	if second:
		var odd: Array = []
		odd.resize(Mesh.ARRAY_MAX)
		odd[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.UP, Vector3.RIGHT])
		odd[Mesh.ARRAY_COLOR] = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE])
		odd[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, odd)
		out.surface_set_material(1, source.surface_get_material(0))
	return out


func _stage_parts() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	var fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "max", "seed": SEED, "camera": cam})
	fx.warmup_batch = 0   # headless: the one-go reveal (as fx_warmup_rng_3977_check.gd)
	fx.defer_initial_cuts = true   # the warm-up only: no death cuts start as the ships arrive
	var scenes := {}
	for hull in HULLS + [NEW_HULL]:
		var model := _load(hull[1])
		if model == null:
			_check(false, "%s fixture loads" % hull[0])
			return
		var ps := PackedScene.new()
		ps.pack(model)   # one source per hull, as the stage keeps (battle.gd _stage_models): the same meshes each battle
		model.free()
		scenes[hull[0]] = ps
	var holders: Array = []
	var kits: Dictionary = WEAP.munition_kits()

	# The stage opens with no Meridian ship (corsair and Sunward), and a Meridian frigate joins in battle 3: its cold arc
	# death adds pilot cards whose non-smoke layers use the additive shader, a pipeline the first warm-up never drew.
	var stage := [HULLS[0], NEW_HULL]
	var joins: Array = HULLS[1]
	_check(str(PILOT.event(PILOT.MERIDIAN).get("faction")) == joins[2] and stage.all(func(h): return h[2] != joins[2]),
		"the stage opens with no %s ship and battle 3 brings the Meridian death" % joins[2])

	# a fresh fx a scene marks warmed itself (bench/arrival_damage_probe.gd) still hands its arrivals to warm_arrival
	var lone = FX.new()
	lone.manual = true
	world.add_child(lone)
	lone.setup({"quality": "low", "seed": SEED})
	lone.warmed = true
	var lone_holder := _hold_scene(world, scenes[HULLS[0][0]], lone, "l1", HULLS[0])
	_check(lone.arrival_warms == 1, "a fresh fx marked warmed hands its arrival to warm_arrival (%d)" % lone.arrival_warms)
	lone_holder.free()
	lone.release(false)
	lone.queue_free()

	# battle 1: everything is new, the full warm-up draws it all and notes it
	for i in stage.size():
		holders.append(_hold_scene(world, scenes[stage[i][0]], fx, "s%d" % (i + 1), stage[i]))
	# a hull's signature (Arm B): its quality, cut class and every surface's vertex format, beside code, faction and meshes
	var s1 = fx.ship("s1")
	var sig1 := STAGE_WARM.hull_sig(s1, "max")
	_check(sig1 != STAGE_WARM.hull_sig(s1, "low"), "another effects quality is another hull signature")
	var cls_keep: String = s1.get_meta("cut_class", "")
	s1.set_meta("cut_class", "Battle-barge")
	var sig_cls := STAGE_WARM.hull_sig(s1, "max")
	s1.set_meta("cut_class", cls_keep)
	_check(sig_cls != sig1 and STAGE_WARM.hull_sig(s1, "max") == sig1, "another cut class is another hull signature")
	var sig_fmt := _stripped_sig(s1, "max")
	_check(sig_fmt != sig1 and sig_fmt.get_slice("|", 2) == sig1.get_slice("|", 2) and STAGE_WARM.hull_sig(s1, "max") == sig1,
		"the same meshes reloaded with other vertex attributes are another hull signature")
	_check(s1.get_meta("warm_weapons", []) == [[stage[0][2], "battery", "battery"]], "add_ship keeps the ship's guns as [faction, kind, id]")
	var plan1: Dictionary = fx.stage_warm_plan()
	_check((plan1["ships"] as Array).size() == 2 and (plan1["hulls"] as Array).size() == 2
		and (plan1["factions"] as Array).size() == 2 and not (plan1["cards"] as Array).has("card:" + PILOT.MERIDIAN)
		and (plan1["loadout"] as Array).size() == 2,
		"battle 1 plans both hulls and both factions, no Meridian card (%s)" % str(plan1))
	var state: int = fx.rng.state
	await fx.warmup(cam, 0)
	_check(fx.warmed and fx.stage_warm.warmups == 1 and fx.stage_warm.hulls.size() == 2
		and fx.stage_warm.cards.size() == (plan1["cards"] as Array).size(), "the full warm-up notes both hulls and their pilot cards")
	_check(fx.rng.state == state, "the full warm-up with hulls leaves fx.rng untouched")
	var first_drawn := _drawn_cards(fx.get_node_or_null("fx_warmup"))
	var kept1: Array = (fx.dstate.get("pilot_warm_resources", []) as Array).duplicate()
	_check(first_drawn.x > 0 and first_drawn.y == 0 and _kept_additive(fx) == 0,
		"the first warm-up draws %d pilot cards, none additive" % first_drawn.x)
	var first_sigs := _card_sigs_in(fx.get_node_or_null("fx_warmup"))
	_check(first_sigs.size() == first_drawn.x and first_sigs.all(func(sg: String) -> bool: return (plan1["cards"] as Array).has(sg)),
		"every card the full warm-up draws names its signature, one of battle 1's (%s)" % str(first_sigs))
	var full_light := _light_of(fx.get_node_or_null("fx_warmup"))
	_check(not full_light.is_empty(), "the full warm-up lights its root with one point light (%s)" % str(full_light))
	_multi_surface_formats(fx)

	# battle 2: the same roster on the kept stage plans nothing; the cover takes the short quiet. Its roster is added with
	# defer_initial_cuts off (a load that is not sliced), so add_ship reaches its arrival hand-off: warmed is still true
	# from battle 1, and only the cover's end hands later ships to warm_arrival (Artoo on PR 3993)
	_next_battle(fx, holders)
	_check(fx.warmed and fx.stage_warm.hulls.size() == 2, "the ledger survives the stage's park and reset")
	fx.defer_initial_cuts = false
	for i in stage.size():
		holders.append(_hold_scene(world, scenes[stage[i][0]], fx, "s%d" % (i + 1), stage[i]))
	_check(fx.arrival_warms == 0, "battle 2's roster, added before the cover's warm-up, is never handed to warm_arrival (%d)" % fx.arrival_warms)
	var plan2: Dictionary = fx.stage_warm_plan()
	_check(STAGE_WARM.nothing_new(plan2) and (plan2["ships"] as Array).is_empty() and (plan2["cards"] as Array).is_empty(),
		"battle 2 with the same roster has nothing new to warm")
	_check(LOAD.quiet_for(false) == Vector2i(LOAD.STAGE_QUIET_FRAMES, LOAD.STAGE_QUIET_MS) and LOAD.quiet_for(false).x < LOAD.quiet_for(true).x,
		"nothing new: the cover takes the short quiet")
	fx.cover_warm_done()   # the skipped warm-up's cover drops (battle.gd _warmup)
	holders.append(_hold_scene(world, scenes[stage[0][0]], fx, "r2", stage[0]))
	_check(fx.arrival_warms == 1, "a reinforcement after the cover is warm_arrival's (%d)" % fx.arrival_warms)
	fx.defer_initial_cuts = true

	# battle 3: a Meridian frigate of a new faction joins; only it, its kit and the new pilot cards warm
	_next_battle(fx, holders)
	for i in stage.size():
		holders.append(_hold_scene(world, scenes[stage[i][0]], fx, "s%d" % (i + 1), stage[i]))
	holders.append(_hold_scene(world, scenes[joins[0]], fx, "s3", joins))
	var plan3: Dictionary = fx.stage_warm_plan()
	var new_kits: Array = kits.get(joins[2], [])
	_check(plan3["ships"] == ["s3"] and (plan3["hulls"] as Array).size() == 1 and plan3["factions"] == [joins[2]]
		and (plan3["weapons"] as Array).size() == new_kits.size(), "battle 3 plans only the new hull and its faction (%s)" % str(plan3))
	_check((plan3["cards"] as Array).has("card:" + PILOT.MERIDIAN) and (plan3["cards"] as Array).has("ramp:" + joins[2])
		and not (plan3["cards"] as Array).has("card:" + PILOT.HIT), "battle 3 plans only the new pilot cards (%s)" % str(plan3["cards"]))
	var known_cards: Array = (fx.stage_warm.cards as Dictionary).keys()   # what the stage's first warm-up drew
	state = fx.rng.state
	var drawn: int = await fx.warmup_delta(cam, plan3, 0)
	var last: Dictionary = fx.stage_warm.last
	# Astra R1: only the new signatures' cards, none the stage already drew, and no seam ribbon again
	var delta_root: Node = fx.get_node_or_null("fx_warmup_delta")
	var delta_sigs := _card_sigs_in(delta_root)
	var want_cards: int = (fx.dstate.get("pilot_cards", []) as Array).filter(func(c) -> bool:
		return (plan3["cards"] as Array).has(PILOT.card_sig(c))).size()
	_check(want_cards > 0 and delta_sigs.size() == want_cards and int(last["cards"]) == want_cards
		and delta_sigs.all(func(sg: String) -> bool: return (plan3["cards"] as Array).has(sg) and not known_cards.has(sg)),
		"the delta draws only the %d cards of the new signatures, none the stage drew before (%s)" % [want_cards, str(delta_sigs)])
	_check(delta_root != null and delta_root.find_children("PilotWarmTell*", "", true, false).is_empty(),
		"the delta never redraws the seam ribbon the full warm-up drew")
	_check(_light_of(delta_root) == full_light and not full_light.is_empty(),
		"the delta lights its new hull and cards with the full warm-up's point light (%s)" % str(_light_of(delta_root)))
	var want_meshes := _distinct_meshes(fx, "s3")
	_check(drawn > 0 and int(last["meshes"]) == want_meshes and want_meshes > 0,
		"the delta draws the new hull's %d meshes and no old one (%d)" % [want_meshes, int(last["meshes"])])
	_check(int(last["kits"]) == new_kits.size() and int(last["kits"]) > 0,
		"the delta warms only the new faction's munition kits (%d of %d)" % [int(last["kits"]), new_kits.size()])
	var delta_drawn := _drawn_cards(fx.get_node_or_null("fx_warmup_delta"))
	_check(delta_drawn.y > 0 and int(last["cards"]) > 0,
		"the delta draws the Meridian additive pilot cards under the cover (%d additive of %d)" % [delta_drawn.y, delta_drawn.x])
	var kept3: Array = fx.dstate.get("pilot_warm_resources", [])
	_check(_kept_additive(fx) > 0 and kept1.all(func(r): return kept3.has(r)),
		"the stage keeps the new additive cards beside the first warm-up's (%d kept)" % kept3.size())
	_check(drawn > 0 and LOAD.quiet_for(drawn > 0) == Vector2i(12, 500), "something new was drawn: the cover waits the full quiet")
	_check(fx.rng.state == state, "the delta warm-up leaves fx.rng untouched")
	_check(STAGE_WARM.nothing_new(fx.stage_warm_plan()) and fx.stage_warm.warmups == 2, "after the delta the roster is known")

	# battle 4: the same hulls, one refitted with a new gun (Arm B): only that gun is new. The delta resolves it under the
	# cover (its look, weight and W2 round file) and draws nothing, fx.rng untouched, and the cover waits the full quiet.
	# The roster is added with defer_initial_cuts off again: it is the delta warm-up's, and a reinforcement after it is
	# warm_arrival's
	_next_battle(fx, holders)
	fx.defer_initial_cuts = false
	holders.append(_hold_scene(world, scenes[stage[0][0]], fx, "s1", stage[0], REFIT))
	holders.append(_hold_scene(world, scenes[stage[1][0]], fx, "s2", stage[1]))
	holders.append(_hold_scene(world, scenes[joins[0]], fx, "s3", joins))
	_check(fx.arrival_warms == 0, "battle 4's roster, added before the delta warm-up, is never handed to warm_arrival (%d)" % fx.arrival_warms)
	var plan4: Dictionary = fx.stage_warm_plan()
	_check(plan4["loadout"] == [[stage[0][2], "battery", "turbo"]] and (plan4["ships"] as Array).is_empty()
		and (plan4["hulls"] as Array).is_empty() and (plan4["factions"] as Array).is_empty() and (plan4["cards"] as Array).is_empty()
		and not STAGE_WARM.nothing_new(plan4), "a weapon-only refit of a known hull plans only its new gun (%s)" % str(plan4))
	(fx.dstate.get_or_add("w2_glbs", {}) as Dictionary).erase(REFIT_ROUND)
	state = fx.rng.state
	var drawn4: int = await fx.warmup_delta(cam, plan4, 0)
	var last4: Dictionary = fx.stage_warm.last
	_check(drawn4 == 1 and int(last4["guns"]) == 1 and int(last4["meshes"]) == 0 and int(last4["kits"]) == 0 and int(last4["cards"]) == 0,
		"the refit's delta resolves the one new gun and draws nothing (%s)" % str(last4))
	# Astra R1: the cache keeps a null for a round file that failed to load, so the entry must be a scene that instantiates
	var round_scene: Variant = (fx.dstate.get("w2_glbs", {}) as Dictionary).get(REFIT_ROUND)
	_check(round_scene is PackedScene and (round_scene as PackedScene).can_instantiate(),
		"the new gun's W2 round (%s) is loaded under the cover as a scene that instantiates" % REFIT_ROUND)
	_check(_light_of(fx.get_node_or_null("fx_warmup_delta")).is_empty(), "the refit's delta, drawing nothing, lights nothing")
	_check(fx.rng.state == state, "the refit's delta leaves fx.rng untouched")
	_check(drawn4 > 0 and LOAD.quiet_for(drawn4 > 0) == Vector2i(12, 500), "a refit is something new: the cover waits the full quiet")
	_check(STAGE_WARM.nothing_new(fx.stage_warm_plan()) and fx.stage_warm.loadout.size() == 4, "after the refit's delta the loadout is known")
	holders.append(_hold_scene(world, scenes[stage[1][0]], fx, "r4", stage[1]))
	_check(fx.arrival_warms == 1, "a reinforcement after the delta warm-up is warm_arrival's (%d)" % fx.arrival_warms)
	fx.defer_initial_cuts = true

	# battle.gd follows the plan (source: headless never runs the windowed warm-up there)
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	var a := src.find("\nfunc _warmup(")
	var body := src.substr(a, src.find("\nfunc ", a + 1) - a)
	_check(body.contains("gfx.warmup_delta(cam, delta)") and body.contains("STAGE_WARM.nothing_new(stage_plan)"),
		"battle.gd warms the stage's delta, not the whole set")
	_check(body.contains("settle_for(get_tree(), stage_warmed_new)") and body.contains("stage_warmed_new = false")
		and not body.contains("settle(get_tree(), 4, 0)"), "battle.gd takes the short quiet only when nothing new was drawn")
	_check(body.contains("gfx.cover_warm_done()") and body.find("gfx.cover_warm_done()") > body.find("settle_for(get_tree(), stage_warmed_new)"),
		"battle.gd hands later ships to warm_arrival only once the cover drops")
	_check(body.contains("prep_fx.prepare_battle_hulls(true)") and not body.contains("cut_finish"),
		"battle warm-up selects the off-cover path and never joins the cuts")
	var fx_src := FileAccess.get_file_as_string("res://fx/fx.gd")
	_check(fx_src.contains("if warmed and _cover_warm_done:") and fx_src.contains("_cover_warm_done = false   # issue 3990"),
		"fx.gd add_ship hands a ship to warm_arrival only after the cover's warm-up, reset each battle")

	for h in holders:
		if is_instance_valid(h):
			(h as Node).free()
	fx.release(false)
	fx.queue_free()
	world.queue_free()
	await process_frame


func _run() -> void:
	await _disk_parts()
	_code_list()
	await _stage_parts()
	if not scratch.is_empty():
		var sent_dir := _own_dir(scratch.path_join("sentinel"))
		_check(not sent_dir.is_empty(), "sentinel cleanup check claims its own folder")
		if not sent_dir.is_empty():
			CACHE.directory = sent_dir
			var owned_key := CACHE.key_for({"owned_sentinel": 1})
			var owned_path := CACHE.path_for(owned_key)
			var unrelated_key := CACHE.key_for({"unrelated_bin_sentinel": 1})
			var sentinel_bin := CACHE.path_for(unrelated_key)
			var sf := FileAccess.open(sentinel_bin, FileAccess.WRITE)
			sf.store_buffer(PackedByteArray([9, 8, 7, 6]))
			sf.close()
			_check(CACHE.write(owned_key, PackedByteArray([1, 2, 3, 4])), "owned cache entry written for cleanup check")
			_own_file(owned_path)
			_own_file(sent_dir.path_join(CACHE.USED_INDEX))
			var listed := _listing()
			_check(listed.has(sentinel_bin) and listed.has(owned_path),
				"cache enumeration sees both the owned entry and the unrelated cache-shaped sentinel")
			CACHE.directory = CACHE.DIRECTORY
			_release_scratch()
			_check(not FileAccess.file_exists(owned_path), "cleanup removes tracked cache entries written by this run")
			_check(FileAccess.file_exists(sentinel_bin) and DirAccess.dir_exists_absolute(sent_dir),
				"cleanup preserves an unrelated cache-shaped .bin sentinel seen during enumeration")
			_own_file(sentinel_bin)
	_release_scratch()
	if not scratch.is_empty():
		_check(not DirAccess.dir_exists_absolute(scratch), "the run removes its own scratch folder and nothing else")
	CACHE.directory = CACHE.DIRECTORY
	CACHE.off = false
	CACHE.version = CACHE.VERSION
	DEATH.clear_static()
	FX.clear_static()
	await process_frame
	print("death_cut_disk_3990_check: %d failures" % failures)
	quit(1 if failures else 0)
