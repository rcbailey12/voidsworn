extends SceneTree
# Issue 2048 item 2: small hull deaths replace the round white bow vent puff with a layered directional rupture jet
# rooted on the hull plating, faction-coloured from faction_looks.json, respecting R186 (flame <= 0.70 s, core <= 0.25 s),
# R193 (flash counter & reduce flashing), Glasswright zero-smoke crystal look, Eclipse violet-only, and R398 acid melt.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const LOOK := preload("res://fx/faction_look.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "small_death_vent_2048_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _ship(world: Node3D, fx, sid: String, faction: String, cls: String, length := 12.0):
	var body := Node3D.new()
	body.name = sid
	world.add_child(body)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(length, length * (2.8 / 12.0), length / 3.0)
	bm.subdivide_width = 9
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": cls, "size": 0.55, "meshes": [mi], "shielded": false})
	return fx.ship(sid)


# Test the shared beats in isolation. The archetype cues in fx_death_beats.gd use the same pool, so a
# whole-death particle count cannot tell these retired lines apart from those independent cues.
func _beat_streaks() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "death_story": "strain"})
	fx.rng.seed = 2698
	var sun = _ship(world, fx, "drum", "voidsworn", "Cruiser", 23.0)
	var ash = _ship(world, fx, "patch", "corsair", "Cruiser", 23.0)
	var eclipse = _ship(world, fx, "peel", "deathless", "Cruiser", 23.0)
	var hull_top: Vector3 = sun.hull.c + Vector3.UP * float(sun.hull.H) * 0.5
	sun.set_meta("death_strain", {"lines": [[sun.hull.c, Vector3.RIGHT]]})
	var pool = fx.pools["stk"]
	var beats := {
		"chain or secondary blast": DEATH._blast.bind(fx, sun, sun.to_world(hull_top), Vector3.UP, 75.0, Color.WHITE),
		"strained hull groan": DEATH._groan.bind(fx, sun, 1),
		"Sunward magazine pop": DEATH._drum_pop.bind(fx, sun, 0, 5, 1.0),
		"Hullbreaker patch plate": DEATH._patch_plate.bind(fx, ash),
		"Eclipse peel band": DEATH._peel_band.bind(fx, eclipse, 0, 4),
	}
	for name: String in beats:
		var before: int = pool.emitted
		var beat: Callable = beats[name]
		beat.call()
		var streaks: int = pool.emitted - before
		_check(streaks == 0, "%s emits no line streaks (%d emitted)" % [name, streaks])
	fx.release()
	world.queue_free()
	await process_frame


# Issue 2698: run real kills and look at the live cards attached to the pieces, not the queue's return count.
func _split_check(faction: String, cls: String, length: float, cause := "blast") -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "death_story": "strain"})
	var s = _ship(world, fx, "split", faction, cls, length)
	DEATH.precompute(fx, s, cause, true)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	fx.death("split", cause)
	var seen := {}
	var piece_ids := {}
	var split_age := INF
	var first_gas := INF
	var bad_cards := 0
	var unrooted := 0
	var bad_prism := 0
	var peak := 0
	var live := 0
	var glow: Color = DEATH.dcol(s, "fire_mid", s.fac.damage_glow)
	var rgb := Vector3(glow.r, glow.g, glow.b)
	for tick in 400:
		fx.step(1.0 / 60.0)
		if tick % 8 == 0: await process_frame
		live = 0
		for w: Dictionary in fx.dstate["wrecks"]:
			split_age = minf(split_age, w["t0"])
			for part: Node3D in w["nodes"]:
				for child in DEATH._split_gas_cards(part):
					if child.get_meta("fx_picture_kind", "") != "split_gas" or not child.get_meta("pic_live", false): continue
					live += 1
					var id := "%d|%d" % [child.get_instance_id(), int(child.get_meta("pic_gen", 0))]
					if seen.has(id): continue
					seen[id] = true
					piece_ids[part.get_instance_id()] = true
					first_gas = minf(first_gas, fx.now)
					var mat: ShaderMaterial = child.material_override
					var dims: Vector2 = mat.get_shader_parameter("dimensions")
					var axis: Vector3 = mat.get_shader_parameter("axis_local")
					if mat.get_shader_parameter("split_stream") != true:
						unrooted += 1
					var prism = mat.get_shader_parameter("sheath_prism")
					if (faction == "ithar" and prism != 1.0) or (faction != "ithar" and prism != null and prism != 0.0):
						bad_prism += 1
					if not (dims.y >= s.hull.L * 0.22 and dims.x >= dims.y * 0.47 and axis.is_normalized()
							and mat.get_shader_parameter("life_s") >= 2.0 and mat.get_shader_parameter("density") >= 0.65
							and mat.get_shader_parameter("density") <= 1.0
							and mat.get_shader_parameter("core_power") > 0.0 and mat.get_shader_parameter("colour_core") == rgb
							and mat.get_shader_parameter("core_clip") <= 0.70
							and mat.get_shader_parameter("colour_atlas") is Texture2D
							and mat.get_shader_parameter("heat_atlas") is Texture2D):
						bad_cards += 1
		peak = maxi(peak, live)
	var label := "%s %s %s" % [faction, cls, cause]
	_check(fx.wreck_pieces("split") >= 2, "%s broke into pieces" % label)
	if cause == "melt":
		_check(seen.is_empty(), "%s stays dry (R398)" % label)
	else:
		_check(piece_ids.size() >= 2 and first_gas >= split_age and first_gas - split_age < 0.8,
			"%s vents from both moving faces just after they open (faces=%d, peak cards=%d)" % [label, piece_ids.size(), peak])
		_check(bad_cards == 0 and live == 0, "%s has hull-sized tinted gas and heat layers that retire (%d bad, %d left)" % [label, bad_cards, live])
		_check(unrooted == 0, "%s uses rooted gas playback independent of the heat pulse (%d unrooted)" % [label, unrooted])
		_check(bad_prism == 0, "%s uses a prism edge only for Glasswright stored light (%d wrong)" % [label, bad_prism])
	fx.release()
	world.queue_free()
	await process_frame


func _advance(fx, secs: float) -> void:
	var target: float = fx.now + secs
	while fx.now < target:
		fx.step(1.0 / 60.0)
		await process_frame


func _run() -> void:
	# 1. Shader check: SH.SPRITE keeps main kinds 30..39 intact and implements VENT_JET (kind 40) directional hull-rupture vent jet.
	_check(SH.VENT_JET == 40, "SH.VENT_JET uses free sprite kind 40 (clear of main kinds 30..39)")
	_check(SH.TICK_EMBER == 38 and SH.TICK_DROPLET == 39, "SH.TICK_EMBER (38) and SH.TICK_DROPLET (39) remain intact")
	_check(SH.SPRITE.contains("else if (k == 40)"), "SH.SPRITE implements kind 40 directional vent jet")
	_check(SH.SPRITE.contains("else if (k >= 30 && k <= 32)"), "SH.SPRITE keeps main bolt_sprite route for kinds 30..32")
	_check(SH.SPRITE.contains("if (k != 40 && r > 1.0) { discard; }"), "kind 40 is not clipped by circular r > 1.0 disc")
	_check(SH.SPRITE.contains("q = dx * (VERTEX.x + 0.45) * 2.3 + dy * VERTEX.y * 0.50;"), "kind 40 roots on breach and stretches outward")

	# 2. Kill small hulls across factions in normal and reduce-flashing modes.
	var factions := ["voidsworn", "hegemony", "corsair", "ithar", "deathless"]
	for calm in [false, true]:
		for fac in factions:
			var world := Node3D.new()
			root.add_child(world)
			var cam := Camera3D.new()
			cam.fov = 45.0
			world.add_child(cam)
			cam.look_at_from_position(Vector3(0, 120, 120), Vector3.ZERO)
			cam.current = true
			var fx = FX.new()
			world.add_child(fx)
			fx.manual = true
			fx.setup({"quality": "high", "reduce_flashing": calm, "shake": 0.0})
			fx.check_radius = true
			fx.flash_area_logging = true
			var s = _ship(world, fx, "fr_" + fac, fac, "Frigate")
			DEATH.precompute(fx, s)
			await _advance(fx, 0.35)
			var flashes_before: int = fx.flash_log.size()
			var req_before: int = fx.flash_area_log.size()
			fx.death("fr_" + fac, "blast")
			await _advance(fx, 0.25)
			var baked_vents := 0
			for child in fx.get_children():
				if child is MeshInstance3D and str(child.get_meta("fx_picture_kind", "")) == "vent":
					baked_vents += 1
			_check(baked_vents == 0, "%s (calm=%s): no legacy round white fx_baked_vent spawned" % [fac, str(calm)])
			_check(str(s.get_meta("death_vent_style", "")) == "directional_jet", "%s (calm=%s): directional_jet vent played" % [fac, str(calm)])
			_check(fx.stray_spawns().is_empty(), "%s (calm=%s): vent rooted on plating with zero stray spawns" % [fac, str(calm)])
			if calm:
				_check(fx.flash_log.size() == flashes_before, "%s (calm): zero counted flashes on vent" % fac)
			else:
				_check(fx.flash_area_log.size() - req_before == 1, "%s (normal): exactly one vent flash booking before split" % fac)
			if fac == "deathless":
				var dc: Color = DEATH.dcol(s, "fire_mid", s.fac.damage_glow)
				_check(dc.b > dc.r and dc.r > dc.g, "Eclipse small death vent uses violet (no orange or green)")
			if fac == "ithar":
				_check(DEATH.dsmoke(s) <= 0.01, "Glasswright small death vent stays zero-smoke")
			fx.release()
			world.queue_free()
			await process_frame

	# 3. Acid melt kill skips the vent completely (R398).
	var world_m := Node3D.new()
	root.add_child(world_m)
	var fx_m = FX.new()
	world_m.add_child(fx_m)
	fx_m.manual = true
	fx_m.setup({"quality": "high", "shake": 0.0})
	var sm = _ship(world_m, fx_m, "melt_fr", "voidsworn", "Frigate")
	DEATH.precompute(fx_m, sm)
	await _advance(fx_m, 0.35)
	fx_m.death("melt_fr", "melt")
	await _advance(fx_m, 0.25)
	_check(not sm.has_meta("death_vent_style"), "R398 acid melt small hull skips bow vent")
	fx_m.release()
	world_m.queue_free()
	await process_frame

	# 4. Cover all six factions at all four breaking death sizes. The mesh lengths exercise all three scale bands.
	await _beat_streaks()
	for fac: String in factions + ["chorus"]:
		for row: Array in [["Frigate", 12.0], ["Destroyer", 16.0], ["Cruiser", 23.0], ["Dreadnought", 34.0]]:
			await _split_check(fac, row[0], row[1])
	# A hull with no authored death palette uses the default smoke share of 1.0.
	var plain: Dictionary = LOOK.of("voidsworn").duplicate()
	plain.erase("death")
	LOOK.table()["plain_2698"] = plain
	await _split_check("plain_2698", "Cruiser", 23.0)
	LOOK.table().erase("plain_2698")
	await _split_check("voidsworn", "Destroyer", 16.0, "melt")
	FX.clear_static()
	print("small_death_vent_2048_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
