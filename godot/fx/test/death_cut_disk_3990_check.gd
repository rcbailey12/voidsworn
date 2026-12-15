extends SceneTree
# godot --headless --path godot --script res://fx/test/death_cut_disk_3990_check.gd
# Issue 3990 (Moonshot Phase 2, Lane 1): the load cover's pristine death cuts are kept on disk between launches
# (fx/fx_death_cut_cache.gd), and a kept battle stage warms only what a new roster adds (fx/fx_stage_warm.gd).
#   1. a cold battle cuts and writes one entry per hull; with the session store cleared (a fresh launch) the same battle
#      reads them back on the workers: no live cut, pieces byte-equal to the cold cut's, the same fx.rng state
#   2. a flipped byte, a truncated file, a bad checksum, an entry of another version or key, a wrong-shaped payload and a
#      bumped VERSION all miss with no error, and the next battle rebuilds the entry
#   3. off (and the session store's own switch) reads and writes nothing; the folder cap evicts the oldest entries and
#      never the new one or a stray file; an entry over the per-file cap is never written
#   4. the key's code list covers every script fx_death.gd preloads; an input holding an Object is never keyed
#   5. three battles on one fx: the first (no Meridian ship) warms the roster in full, an identical second plans nothing
#      (short quiet), a third adding a Meridian hull warms only that hull, its faction's kit and the new pilot cards,
#      including the additive arc layers the first never drew (full quiet), fx.rng untouched throughout
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := preload("res://fx/fx_death_cut_cache.gd")
const STAGE_WARM := preload("res://fx/fx_stage_warm.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOAD := preload("res://main/load_screen.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const DIR := "user://death_cuts_check_3990"
const SEED := 3990
const HULLS := [
	["t560", "res://render/test/fixtures/T560_fx/T560_fx.glb", "corsair", "Cruiser", 1.0],
	["h7a", "res://../contrib/codex/picket_astra_1122/export/hegemony_H7A.glb", "hegemony", "Frigate", 0.6],
]
const NEW_HULL := ["dv2", "res://fx/test/fixtures/destruct_v2_fixture.glb.gz", "voidsworn", "Destroyer", 0.8]
var failures := 0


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

# One battle's effects with the two hulls under the load cover; returns [world, fx].
func _battle(ids: Array) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "low", "seed": SEED})
	fx.defer_initial_cuts = true
	for i in HULLS.size():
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


# A whole battle's load cover: [rng state after the prep, {ship id: its pieces in canonical form}].
func _prep(ids: Array) -> Array:
	var b := _battle(ids)
	var fx = b[1]
	await fx.prepare_battle_hulls()
	var out := {}
	for id in ids:
		var job: Dictionary = fx.ship(id).get_meta("cut_job", {})
		var pieces = job.get("out")
		out[id] = _canon(pieces if pieces is Array else [], DEATH._cut_mats(job) if job.has("surfs") else [])
	var state: int = fx.rng.state
	_end(b)
	return [state, out]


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
				return CACHE.key_for(e["key"])
	return ""


func _listing() -> Dictionary:
	var out := {}
	for path in CACHE.entries():
		out[path] = [FileAccess.get_size(path), FileAccess.get_modified_time(path), FileAccess.get_sha256(path)]
	return out


func _wipe(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_wipe(path.path_join(sub))
	for name in dir.get_files():
		DirAccess.remove_absolute(path.path_join(name))
	DirAccess.remove_absolute(path)


func _rewrite(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _signed(key: String, data: Variant) -> PackedByteArray:
	var bytes := var_to_bytes(data)
	return CACHE.checksum(key, bytes) + bytes


func _disk_parts() -> void:
	_wipe(DIR)
	CACHE.directory = DIR
	CACHE.reset_counts()
	DEATH.clear_static()
	_check(not CACHE.code_print().is_empty(), "the cut code fingerprint reads the cut scripts")

	# 1. cold, then a fresh launch's read
	var tc := Time.get_ticks_usec()
	var cold: Array = await _prep(["s1", "s2"])
	var cold_ms := (Time.get_ticks_usec() - tc) / 1000.0
	_check(CACHE.count("cold") == 2 and CACHE.count("writes") == 2, "battle 1 cuts both hulls cold and writes two entries (cold %d, writes %d)"
		% [CACHE.count("cold"), CACHE.count("writes")])
	_check(CACHE.entries().size() == 2, "two entries in the folder (%d)" % CACHE.entries().size())
	var first_store := _store_bytes()
	var keys := {"corsair": _disk_key("corsair"), "hegemony": _disk_key("hegemony")}
	_check(FileAccess.file_exists(CACHE.path_for(keys["corsair"])) and FileAccess.file_exists(CACHE.path_for(keys["hegemony"])),
		"each hull's entry is named by its SHA-256 key")
	DEATH.clear_static()   # a fresh launch: nothing in the session store
	var hits0 := CACHE.count("hits")
	var session0 := DEATH.session_cut_hits
	var t0 := Time.get_ticks_usec()
	var warm: Array = await _prep(["s1", "s2"])
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	_check(CACHE.count("hits") == hits0 + 2 and CACHE.count("cold") == 2 and DEATH.session_cut_hits == session0,
		"with the session store empty, battle 2 reads both cuts from disk and cuts nothing (hits %d, cold %d)"
		% [CACHE.count("hits") - hits0, CACHE.count("cold")])
	var sizes: Array = []
	for path in CACHE.entries():
		sizes.append("%.1f MB" % (FileAccess.get_size(path) / 1048576.0))
	print("  evidence: load cover with two hulls, cold %.0f ms, from disk %.0f ms; entries %s" % [cold_ms, ms, ", ".join(sizes)])
	_check(_store_bytes() == first_store and not first_store.is_empty(), "the read pieces are byte-equal to the cold cut's")
	for id in ["s1", "s2"]:
		_check(warm[1][id] == cold[1][id] and not (cold[1][id] as Array).is_empty(), "%s installs the same pieces as its cold cut" % id)
	_check(warm[0] == cold[0], "fx.rng ends the load where the cold cut left it (%d, want %d)" % [warm[0], cold[0]])
	_check(CACHE.count("writes") == 2, "a disk hit writes nothing back")

	# 2. bad entries miss; the next battle rebuilds them
	var hpath := CACHE.path_for(keys["hegemony"])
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
	var data = bytes_to_var(payload_bytes)
	cases["an entry of another version"] = _signed(keys["hegemony"], ["0", data[1], data[2]])
	cases["an entry made for another key"] = _signed(keys["hegemony"], [data[0], keys["corsair"], data[2]])
	cases["a payload of the wrong type"] = _signed(keys["hegemony"], [data[0], data[1], "junk"])
	var bad_mat: Dictionary = (data[2] as Dictionary).duplicate(true)
	bad_mat["pieces"][0]["surfs"][0]["mat"] = int(bad_mat["mat_count"]) + 4
	cases["a material index past the list"] = _signed(keys["hegemony"], [data[0], data[1], bad_mat])
	var bad_arrays: Dictionary = (data[2] as Dictionary).duplicate(true)
	bad_arrays["pieces"][0]["surfs"][0]["arrays"] = [PackedVector3Array()]
	cases["a surface with no triangle arrays"] = _signed(keys["hegemony"], [data[0], data[1], bad_arrays])
	for name: String in cases:
		_rewrite(hpath, cases[name])
		var rejects := CACHE.count("rejects")
		_check(CACHE.read(keys["hegemony"]).is_empty() and CACHE.count("rejects") == rejects + 1, "%s misses" % name)
	_rewrite(hpath, good)
	_check(not CACHE.read(keys["hegemony"]).is_empty(), "the untouched entry reads back")
	CACHE.file_limit = 1024
	_check(CACHE.read(keys["hegemony"]).is_empty(), "an entry over the per-file cap is not read")
	CACHE.file_limit = CACHE.MAX_BYTES
	# a corrupt entry in a real load: that hull cuts cold again, the other reads, the entry is rewritten whole
	_rewrite(hpath, flipped)
	DEATH.clear_static()
	var cold0 := CACHE.count("cold")
	var hits1 := CACHE.count("hits")
	var rebuilt: Array = await _prep(["s1", "s2"])
	_check(CACHE.count("cold") == cold0 + 1 and CACHE.count("hits") == hits1 + 1, "a corrupt entry: that hull cuts again, the other reads")
	var reread := CACHE.read(keys["hegemony"])
	_check(not reread.is_empty() and _canon(reread["pieces"], []) == _canon(data[2]["pieces"], []),
		"the rebuilt entry reads back with the same pieces as the first")
	_check(rebuilt[1]["s2"] == cold[1]["s2"] and rebuilt[0] == cold[0], "the rebuilt cut installs the same pieces, fx.rng the same")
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

	# 3. off: no read, no write
	var listing := _listing()
	var reads0 := CACHE.count("reads")
	writes0 = CACHE.count("writes")
	cold0 = CACHE.count("cold")
	CACHE.off = true
	DEATH.clear_static()
	var off_run: Array = await _prep(["s1", "s2"])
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
	work.inputs = {"seeds": PackedVector3Array([Vector3.ONE]), "surfs": [], "faction": "corsair", "L": 1.0}
	work.cover_cut = true
	work.skip_lods()
	_check(not DEATH._disk_key(work).is_empty(), "a pristine cover cut with plain inputs has a disk key")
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
	live.inputs = {"seeds": PackedVector3Array(), "surfs": [], "faction": "corsair", "L": 1.0}
	live.cover_cut = true
	_check(DEATH._disk_key(live).is_empty(), "a cut that keeps its LODs never touches the disk")
	_check(CACHE.pack(keys["corsair"], {"pieces": [{"surfs": [{"mat": RefCounted.new()}]}]}).is_empty(),
		"a payload holding an Object is never packed")

	# 3c. the folder cap
	CACHE.directory = DIR.path_join("cap")
	var names := PackedStringArray()
	for i in 3:
		names.append(CACHE.key_for({"cap": i}))
	var blob := PackedByteArray()
	blob.resize(1000)
	CACHE.cache_limit = 2500
	DirAccess.make_dir_recursive_absolute(CACHE.directory)
	_rewrite(CACHE.directory.path_join("notes.txt"), blob)
	_rewrite(CACHE.directory.path_join(names[0] + ".bin.123.tmp"), blob)
	for i in 3:
		_check(CACHE.write(names[i], blob), "cap entry %d written" % i)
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
	CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	CACHE.file_limit = 512
	_check(not CACHE.write(names[1], blob) and not FileAccess.file_exists(CACHE.path_for(names[1])), "an entry over the per-file cap is never written")
	CACHE.file_limit = CACHE.MAX_BYTES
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

func _hold_scene(world: Node3D, scene: PackedScene, fx, id: String, hull: Array) -> Node3D:
	var holder := ROOT.hold(world, scene.instantiate() as Node3D)
	fx.add_ship(id, holder, {"faction": hull[2], "cls": hull[3], "size": hull[4], "shielded": false})
	return holder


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

	# battle 1: everything is new, the full warm-up draws it all and notes it
	for i in stage.size():
		holders.append(_hold_scene(world, scenes[stage[i][0]], fx, "s%d" % (i + 1), stage[i]))
	var plan1: Dictionary = fx.stage_warm_plan()
	_check((plan1["ships"] as Array).size() == 2 and (plan1["hulls"] as Array).size() == 2
		and (plan1["factions"] as Array).size() == 2 and not (plan1["cards"] as Array).has("card:" + PILOT.MERIDIAN),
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

	# battle 2: the same roster on the kept stage plans nothing; the cover takes the short quiet
	_next_battle(fx, holders)
	_check(fx.warmed and fx.stage_warm.hulls.size() == 2, "the ledger survives the stage's park and reset")
	for i in stage.size():
		holders.append(_hold_scene(world, scenes[stage[i][0]], fx, "s%d" % (i + 1), stage[i]))
	var plan2: Dictionary = fx.stage_warm_plan()
	_check(STAGE_WARM.nothing_new(plan2) and (plan2["ships"] as Array).is_empty() and (plan2["cards"] as Array).is_empty(),
		"battle 2 with the same roster has nothing new to warm")
	_check(LOAD.quiet_for(false) == Vector2i(LOAD.STAGE_QUIET_FRAMES, LOAD.STAGE_QUIET_MS) and LOAD.quiet_for(false).x < LOAD.quiet_for(true).x,
		"nothing new: the cover takes the short quiet")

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
	state = fx.rng.state
	var drawn: int = await fx.warmup_delta(cam, plan3, 0)
	var last: Dictionary = fx.stage_warm.last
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

	# battle.gd follows the plan (source: headless never runs the windowed warm-up there)
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	var a := src.find("\nfunc _warmup(")
	var body := src.substr(a, src.find("\nfunc ", a + 1) - a)
	_check(body.contains("gfx.warmup_delta(cam, delta)") and body.contains("STAGE_WARM.nothing_new(stage_plan)"),
		"battle.gd warms the stage's delta, not the whole set")
	_check(body.contains("settle_for(get_tree(), stage_warmed_new)") and body.contains("stage_warmed_new = false")
		and not body.contains("settle(get_tree(), 4, 0)"), "battle.gd takes the short quiet only when nothing new was drawn")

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
	_wipe(DIR)
	CACHE.directory = CACHE.DIRECTORY
	CACHE.off = false
	CACHE.version = CACHE.VERSION
	DEATH.clear_static()
	FX.clear_static()
	await process_frame
	print("death_cut_disk_3990_check: %d failures" % failures)
	quit(1 if failures else 0)
