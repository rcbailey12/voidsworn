extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3063 (R554 item 3, R555): the effects director and the batched background gas.
# A headless stress run, played twice from the same seed: once with the director off (today's look, everything drawn)
# and once on. 20 box hulls of six factions on a 4 x 5 grid, the battle camera (radius 170, pitch 0.98, fov 45), four
# waves of nine volleys each (the key pair, Sunward on Glasswright in the middle, plus eight background pairs, so more
# than six are in flight), and two background capitals killed mid-fight. Prints one [director] line per run with the
# effect nodes that draw (each visible MeshInstance3D or MultiMeshInstance3D is one draw; the GPU pools count once),
# live pictures, gas puffs, sparks, lights and blast shadows, and the director's kept and thinned counts.
# Checks: the batched gas shader is made; nothing on the key shot is ever thinned (and the key shot spawns the same with
# the director on as off); the background really thins and keeps at least the floor share; fewer draws with it on; at
# most two blast shadows at once, and at least one claimed by a capital's core flash; the director is idle before the
# first volley and with the setting off.
# Headless: frame times are the PC capture's job (scene_gate, 1080p and 4K, GPU solo).
const FX := preload("res://fx/fx.gd")
const DIRECTOR := preload("res://fx/fx_director.gd")
const GAS := preload("res://fx/fx_gas_batch.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const INST := preload("res://fx/fx_instance_shader.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const FACTIONS := ["voidsworn", "ithar", "corsair", "hegemony", "deathless", "chorus"]
const DT := 1.0 / 60.0
var failures := 0


func _init() -> void:
	GUARD.arm(self, "fx_director_check", 400.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("fx director check: FAIL " + message)


func _hull(world: Node3D, fx, id: String, faction: String, cls: String, at: Vector3, length: float) -> void:
	var r := Node3D.new()
	world.add_child(r)
	r.position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, length * 0.14, length * 0.22)
	box.subdivide_width = 11; box.subdivide_height = 2; box.subdivide_depth = 3
	mi.mesh = box
	r.add_child(mi)
	fx.add_ship(id, r, {"faction": faction, "cls": cls, "size": 1.0, "meshes": [mi]})


func _draws(fx: Node) -> Dictionary:
	var meshes := 0
	var batches := 0
	var pictures := 0
	for n in fx.find_children("*", "GeometryInstance3D", true, false):
		if not (n as Node3D).is_visible_in_tree():
			continue
		if n is MultiMeshInstance3D:
			batches += 1
		elif n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			meshes += 1
			if n.has_meta("pic_key") or String(n.name).begins_with("fx_"):
				pictures += 1
	return {"draws": meshes + batches, "pictures": pictures}


func _stress(director_on: bool) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.fov = 45.0
	cam.position = Vector3(0.0, 170.0 * sin(0.98), 170.0 * cos(0.98))
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "camera": cam, "seed": 3063, "director": director_on})
	check(fx.director.idle(), "%s: the director is idle before the first volley" % ("on" if director_on else "off"))
	var ids: Array = []
	for row in 4:
		for col in 5:
			var i := row * 5 + col
			var id := "s%02d" % i
			var capital := i == 3 or i == 16
			var cls: String = "Battleship" if capital else ["Cruiser", "Destroyer", "Frigate"][i % 3]
			var length: float = 40.0 if capital else [22.0, 16.0, 11.0][i % 3]
			_hull(world, fx, id, FACTIONS[i % FACTIONS.size()], cls, Vector3(-120.0 + col * 60.0, 0.0, -75.0 + row * 50.0), length)
			ids.append(id)
	# the key pair stands in the middle of the view: Sunward (s12 is voidsworn) on a Glasswright (s07 is ithar)
	var key_a := "s12"
	var key_t := "s07"
	var background := [["s00", "s05"], ["s01", "s02"], ["s04", "s09"], ["s10", "s15"], ["s11", "s06"], ["s13", "s14"],
		["s17", "s18"], ["s19", "s08"]]
	var hits := [{"shield": 0, "hull": 6, "section": "mid", "crit": false}, {"shield": 0, "hull": 6, "section": "fore", "crit": false},
		{"shield": 0, "hull": 6, "section": "aft", "crit": false}]
	var shots := [true, true, true]
	for i in 30:
		fx.step(DT)
		await process_frame
	var peak := {"draws": 0, "pictures": 0, "lights": 0, "shadows": 0, "gas_batched": 0}
	var sum_draws := 0
	var frames := 0
	var t0: float = fx.now
	var wave := 0
	var killed := false
	while fx.now - t0 < 8.0:
		var t: float = fx.now - t0
		if wave < 4 and t >= 0.2 + wave * 1.0:
			fx.volley(key_a, "battery", key_t, {"weapon_id": "battery", "shots": shots, "hits": hits})
			for p in background:
				fx.volley(p[0], "battery", p[1], {"weapon_id": "battery", "shots": shots, "hits": hits})
			# a background volley fired last on the same beat does not take the key from the pair in the middle
			fx.volley("s16", "battery", "s17", {"weapon_id": "battery", "shots": [true], "hits": [hits[0]]})
			check(fx.director.pair == [key_a, key_t], "a same-beat salvo leaves the key with the pair in the middle of the view")
			wave += 1
		if not killed and t >= 1.6:
			fx.death("s03", "blast")
			fx.death("s16", "blast")
			killed = true
		fx.step(DT)
		await process_frame
		var d := _draws(fx)
		peak["draws"] = maxi(int(peak["draws"]), int(d["draws"]))
		peak["pictures"] = maxi(int(peak["pictures"]), int(d["pictures"]))
		peak["lights"] = maxi(int(peak["lights"]), fx.active_lights())
		peak["shadows"] = maxi(int(peak["shadows"]), fx.shadowed_lights())
		peak["gas_batched"] = maxi(int(peak["gas_batched"]), fx.gas_batch.live(fx.now) if fx.gas_batch != null and fx.gas_batch.ok else 0)
		sum_draws += int(d["draws"])
		frames += 1
	var rep: Dictionary = fx.director.report()
	var out := {"peak": peak, "mean_draws": float(sum_draws) / maxf(frames, 1.0), "sparks_and_streaks": (fx.pools["stk"]).emitted,
		"sprites": (fx.pools["spr"]).emitted, "pictures_made": fx.pictures().made, "pictures_taken": fx.pictures().made + fx.pictures().reused,
		"gas_batched": fx.gas_batch.emitted if fx.gas_batch != null else 0, "flipbooks_batched": _flips(fx), "director": rep}
	print("[director] %s %s" % ["ON " if director_on else "OFF", JSON.stringify(out)])
	fx.release()
	world.queue_free()
	for i in 4:
		await process_frame
	return out


func _flips(fx) -> int:
	var n := 0
	for k in fx.flip_batches:
		n += int(fx.flip_batches[k].emitted)
	return n


func _units() -> void:
	# the batched gas shader is made from today's DAMAGE_PLUME, with every per-puff value read from the instance
	var code := GAS.batched_code(SH.DAMAGE_PLUME)
	check(not code.is_empty(), "the gas batch shader is made from DAMAGE_PLUME")
	for u in GAS.PER_INSTANCE:
		check(not RegEx.create_from_string("uniform\\s+\\w+\\s+" + u + "\\b").search(code), "the batch reads %s per instance" % u)
	check(code.contains("INSTANCE_CUSTOM") and code.contains("varying flat vec4 b_clock;"), "the batch shader reads its instances")
	# Neon (Dec 6 review): exact lines, not a pattern search; a missing line turns the batch off and is named
	var broken := SH.DAMAGE_PLUME.replace("uniform float density = 0.0;", "uniform float density = 0.5;")
	check(GAS.batched_code(broken, false).is_empty(), "a changed per-puff line turns the gas batch off instead of matching loosely")
	check(INST.make("void vertex() {}\nuniform float a = 1.0;", "probe", ["uniform float a = 1.0;"], "missing anchor", "", "", false).is_empty(),
		"a missing anchor turns a batch off")
	# the key shot is never thinned, whatever the pressure; the background keeps its floor share, spread evenly
	var d = DIRECTOR.new()
	d.note_volley(0.0, "a", "t")
	d.busy = 1.0
	d._spheres = [[Vector3.ZERO, 20.0]]
	d._lines = [[Vector3.ZERO, Vector3(100, 0, 0)]]
	var key_kept := 0
	var bg_kept := 0
	for i in 100:
		if d.keep("spark", Vector3(5, 0, 0)): key_kept += 1
		if d.keep("spark", Vector3(60, 0, 2)): key_kept += 1   # on the line of fire
		if d.keep("spark", Vector3(60, 0, 60)): bg_kept += 1
	check(key_kept == 200, "the key hull and its line of fire are never thinned (%d of 200)" % key_kept)
	check(bg_kept == 40, "at full pressure the background keeps 40 in 100, evenly (%d)" % bg_kept)
	check(d.light_k(Vector3(60, 0, 60)) == 0.0 and d.light_k(Vector3(5, 0, 0)) == 1.0, "background cavity light fades out, key stays lit")
	check(not d.lens_ok(Vector3(60, 0, 60)) and d.lens_ok(Vector3(5, 0, 0)), "no background lensing at full pressure, key keeps it")
	d.busy = 0.0
	check(d.thin_at(Vector3(60, 0, 60)) == 0.0, "calm and near: nothing thins")
	check(d.shadow_slots() == 2, "two blast shadows with room in the frame")
	d.frame_ms = 11.0
	check(d.shadow_slots() == 1, "one blast shadow between 10 ms and the 12.5 ms gate")
	d.frame_ms = 13.0
	check(d.shadow_slots() == 0, "no blast shadow over the frame gate")
	d.frame_ms = 0.0
	d.blast_shadows = false
	check(d.shadow_slots() == 0, "VS_FX_BLAST_SHADOWS=off: no blast shadow, for the cost run")
	d.blast_shadows = true
	check(DIRECTOR.shadow_score(9.0, 52.0, 0) > 0.0 and DIRECTOR.shadow_score(7.9, 0.0, 0) == 0.0 and DIRECTOR.shadow_score(9.0, 52.0, 1) == 0.0,
		"a capital core flash may cast a shadow; an ordinary hit light or a sustained glow never does")
	var seq = DIRECTOR.new()
	seq.note_volley(0.0, "a", "t")
	seq.note_volley(1.0, "b", "u")
	check(seq.pair == ["b", "u"] and seq._old_pair == ["a", "t"], "a later volley takes the key; the last pair hands over")
	var off = DIRECTOR.new()
	off.enabled = false
	off.note_volley(0.0, "a", "t")
	check(off.idle() and off.keep("spark", Vector3(900, 0, 900)), "with the setting off nothing thins")


# Artoo on PR 3085: two blasts born on the same frame, the smaller queued first, one shadow slot: the bigger one wins
# and keeps it. Then a kept stage's next battle starts idle after battle A fired.
func _rank_and_reset() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 120.0, 120.0)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "camera": cam, "seed": 3063, "director": true})
	WEAP._weapon_shader(fx)
	var flip_code := FLIPS.batched_code(fx.dstate["weapon_flipbook_code"])
	check(not flip_code.is_empty() and flip_code.contains("f_clock = INSTANCE_CUSTOM;"), "the weapon flipbook batch shader is made from the weapon flipbook")
	for d in FLIPS.DECLS:
		check(not flip_code.contains(d), "the flipbook batch reads per instance: " + d)
	var fb = WEAP._flip_batch(fx, "muzzle")
	check(fb != null and fb.ok and not fb.node.visible, "the muzzle flipbook batch is made, hidden while idle")
	if fb != null:
		fb.emit(Vector3.ZERO, fx.now, 0.4, 1.0, 0.0, 1.0, 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 1.0, 0.0)
		check(fb.node.visible and fb.live(fx.now) == 1, "a live flipbook shows its batch")
		fb.flush(fx.now + 1.0)
		check(not fb.node.visible and fb.live(fx.now + 1.0) == 0, "an ended flipbook parks and the idle batch hides (no draw call)")
	if fx.compat:
		check(true, "compat renderer: blast shadows are off, rank check skipped")
	else:
		fx.light(Vector3(-10, 0, 0), fx.now, 1.2, 6.0, Color.WHITE, 0, 30.0, true)   # smaller, queued first
		fx.light(Vector3(10, 0, 0), fx.now, 1.2, 9.0, Color.WHITE, 0, 52.0, true)    # bigger, same frame
		fx.director.frame_ms = 11.0
		check(fx.director.shadow_slots() == 1, "one shadow slot between 10 ms and the gate")
		fx._update_lights()
		var won: Array = []
		for e in fx._lev:
			won.append(float(e[3]) if e.size() > 8 and bool(e[8]) else 0.0)
		check(won.count(0.0) == 1 and won.has(9.0), "the bigger of two same-frame blasts takes the one shadow (%s)" % str(won))
		fx.director.frame_ms = 0.0
		fx._update_lights()
		var still := 0
		for e in fx._lev:
			if e.size() > 8 and bool(e[8]):
				still += 1
		check(still == 1, "a blast keeps or never gets its shadow for its whole life, even when a slot frees (%d)" % still)
		var grouped := 0
		for l in fx.get_tree().get_nodes_in_group(DIRECTOR.CUBE_GROUP):
			grouped += 1
		check(grouped >= 1 and grouped == fx.shadowed_lights() and DIRECTOR.board_cube_shadows(fx.get_tree(), fx._lpool) == 0,
			"a casting blast light is in the shared cube-shadow group, and the cap does not count it twice (%d)" % grouped)
		# Neon blocker 2: a board cube-shadow light (the dead-star Hollow Sun) takes one of the two shared slots
		fx.now += 3.0
		fx._update_lights()
		var sun := OmniLight3D.new()
		sun.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
		sun.shadow_enabled = true
		sun.add_to_group(DIRECTOR.CUBE_GROUP)
		world.add_child(sun)
		check(DIRECTOR.board_cube_shadows(fx.get_tree()) == 1, "the board's cube-shadow light is counted")
		fx.light(Vector3(-10, 0, 0), fx.now, 1.2, 9.0, Color.WHITE, 0, 52.0, true)
		fx.light(Vector3(10, 0, 0), fx.now, 1.2, 9.0, Color.WHITE, 0, 35.0, true)
		fx._update_lights()
		var with_sun := 0
		for e in fx._lev:
			if e.size() > 8 and bool(e[8]):
				with_sun += 1
		check(with_sun == 1, "with the Hollow Sun casting a cube shadow, one blast shadow at most (%d): two cube omnis in all" % with_sun)
		sun.free()
		check(fx.shadowed_lights() == 1 and fx.get_tree().get_nodes_in_group(DIRECTOR.CUBE_GROUP).size() == 1,
			"one blast shadow is live in the cube-shadow group before reset_encounter")
	# battle A fires and a ship dies; the kept-stage reset (issue 3055/3079 reset_encounter) leaves battle B idle until
	# its own first volley and keeps the persistent MultiMesh batches alive out of encounter_nodes()
	fx.director.note_volley(fx.now, "a1", "a2")
	fx.director.note_death(fx.now, "a2")
	fx.director.busy = 1.0
	fx.director.keep("spark", Vector3(500, 0, 500))
	if fx.gas_batch != null and fx.gas_batch.ok:
		fx.gas_batch.emit("voidsworn", Vector3(50, 0, 0), Vector3.UP, fx.now, 4.0, 2.0, 1.0, Vector3.ZERO, 0.8, 0.5, false)
	if fb != null:
		fb.emit(Vector3(50, 0, 0), fx.now, 2.0, 1.0, 0.0, 1.0, 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 1.0, 0.0)
	var enc: Array = fx.encounter_nodes()
	check(fx.gas_batch == null or not enc.has(fx.gas_batch.node), "the gas batch stays with the kept stage across encounter_nodes()")
	check(fb == null or not enc.has(fb.node), "a flipbook batch made after setup stays with the kept stage across encounter_nodes()")
	fx.reset_encounter()
	var rep: Dictionary = fx.director.report()
	check(fx.director.idle() and (rep["dying"] as Array).is_empty() and int(rep["volleys_in_flight"]) == 0 and float(rep["busy"]) == 0.0
		and (rep["counts"] as Dictionary).is_empty(), "after reset_encounter battle B starts idle (%s)" % JSON.stringify(rep))
	check(fx.shadowed_lights() == 0 and fx.get_tree().get_nodes_in_group(DIRECTOR.CUBE_GROUP).is_empty(),
		"reset_encounter clears any blast shadow and its cube-shadow group membership")
	check(fx.director.keep("spark", Vector3(500, 0, 500)), "battle B's first spark far from anything is kept before its first volley")
	check(fx.gas_batch == null or not fx.gas_batch.ok or (is_instance_valid(fx.gas_batch.node) and fx.gas_batch.live(fx.now) == 0),
		"the reset parks every batched puff and keeps the batch node")
	check(fb == null or (is_instance_valid(fb.node) and not fb.node.visible and fb.live(fx.now) == 0),
		"the reset parks every batched flipbook and keeps the batch node")
	fx.release()
	world.queue_free()
	for i in 4:
		await process_frame


func _run() -> void:
	_units()
	await _rank_and_reset()
	var a: Dictionary = await _stress(false)
	var b: Dictionary = await _stress(true)
	var ca: Dictionary = a["director"]["counts"]
	var cb: Dictionary = b["director"]["counts"]
	check(int(a["gas_batched"]) == 0, "director off: every puff is today's picture")
	check(bool(a["director"]["idle"]), "director off: idle all battle")
	for ch in ["spark", "flipbook", "gas"]:
		var row: Array = cb.get(ch, [0, 0, 0])
		check(int(row[1]) > 0, "director on: background %s thins under load (%s)" % [ch, str(row)])
		var bg_kept := int(row[0]) - int(row[2])
		check(float(bg_kept) >= 0.35 * float(bg_kept + int(row[1])), "director on: background %s keeps at least about 40 percent (%s)" % [ch, str(row)])
		if ch == "gas":
			continue   # only background puffs ask the director; key gas is today's picture, never counted
		# the same battle asks for the same spawns: off counts every one of them as kept
		var total_off := int((ca.get(ch, [0, 0, 0]) as Array)[0])
		check(int(row[0]) + int(row[1]) == total_off, "director on asks for the same %s as off (%d + %d vs %d)" % [ch, row[0], row[1], total_off])
		check(int(row[2]) > 0, "director on: the key shot spawned %s and kept every one" % ch)
	check(int(b["gas_batched"]) > 0, "director on: background gas goes to the batch")
	check(int(a["flipbooks_batched"]) == 0, "director off: every weapon flipbook is today's picture")
	check(int(b["flipbooks_batched"]) > 0, "director on: background weapon flipbooks go to their batch (%d)" % b["flipbooks_batched"])
	check(int(b["peak"]["draws"]) < int(a["peak"]["draws"]), "fewer effect draws with the director on (%d vs %d)" % [b["peak"]["draws"], a["peak"]["draws"]])
	check(int(b["peak"]["shadows"]) <= DIRECTOR.SHADOW_MAX, "at most two blast shadows at once (%d)" % b["peak"]["shadows"])
	check(int(b["director"]["shadows_cast"]) >= 1, "a capital core flash on screen cast a shadow")
	check(int(a["director"]["shadows_cast"]) == 0, "director off: no blast shadows (today's lights)")
	if failures == 0:
		print("fx director check: PASS")
	quit(1 if failures > 0 else 0)
