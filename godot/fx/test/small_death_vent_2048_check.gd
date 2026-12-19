extends SceneTree

const CORE := preload("res://fx/layers/core.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
# Issue 2048 item 2: small hull deaths replace the round white bow vent puff with a layered directional rupture jet
# rooted on the hull plating, faction-coloured from faction_looks.json, respecting R186 (flame <= 0.70 s, core <= 0.25 s),
# R193 (flash counter & reduce flashing), Glasswright zero-smoke crystal look, Eclipse violet-only, and R398 acid melt.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const LOOK := preload("res://fx/faction_look.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")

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
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.rng.seed = 2698
	var sun = _ship(world, fx, "drum", "sunward", "Cruiser", 23.0)
	var ash = _ship(world, fx, "patch", "hullbreakers", "Cruiser", 23.0)
	var eclipse = _ship(world, fx, "peel", "eclipse", "Cruiser", 23.0)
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
func _split_check(faction: String, cls: String, length: float, cause := "blast", weapon := "htorp",
		quality := "high", calm := false, no_lip := false, story := "strain", arch := BEATS.ARCH_POP) -> Vector2:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": quality, "shake": 0.0, "death_story": story, "reduce_flashing": calm})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.kill_slowmo = false
	var s = _ship(world, fx, "split", faction, cls, length)
	if no_lip: s.set_meta("death_arch_force", arch)
	DEATH.precompute(fx, s, cause, true)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	if no_lip:
		# Keep the baked hull pieces, but remove the geometry the vent uses to find a torn face.
		var job: Dictionary = s.get_meta("cut_job")
		for pc: Dictionary in job["out"]:
			for key in ["lip", "cap", "edge"]: pc.erase(key)
		fx.dstate["physics_on"] = true
	fx.death("split", cause, {"weapon": weapon, "by": "attacker"})
	var seen := {}
	var faces := {}
	var first := INF
	var span := 0.0
	var bound := 0.0
	var core_pulses := {}
	var split_at := INF
	var amount := DEATH.dsmoke(s)
	var tint := PLUME.gas(faction)
	var tint_vec := Vector3(tint.r, tint.g, tint.b)
	var card_ok := true
	var gas_live := 0
	var fallback_seen := false
	for tick in 400:
		fx.step(1.0 / 60.0)
		if tick % 8 == 0: await process_frame
		for pic in fx.get_children():
			if not pic is MeshInstance3D or not pic.get_meta("pic_live", false): continue
			var m := (pic as MeshInstance3D).material_override as ShaderMaterial
			var kind: String = pic.get_meta("fx_picture_kind", "")
			var born: float = m.get_shader_parameter("born") if kind in ["gas", "core"] else -INF
			if kind == "gas" and born >= split_at and m.get_shader_parameter("life_s") == 1.0:
				fallback_seen = true
			if pic.has_meta("death_core_tier") and born >= split_at and m.get_shader_parameter("lifetime") == PLUME.CORE_LIFE:
				core_pulses[born] = float(pic.get_meta("death_core_beat"))
		gas_live = 0
		for w: Dictionary in fx.dstate["wrecks"]:
			split_at = minf(split_at, w["t0"])
			for part: Node3D in w["nodes"]:
				for child in DEATH._split_gas_cards(part):
					if not child.get_meta("pic_live", false): continue
					gas_live += 1
					var key := "%d|%d" % [child.get_instance_id(), int(child.get_meta("pic_gen", 0))]
					if seen.has(key): continue
					seen[key] = true
					faces[part.get_instance_id()] = true
					var m := (child as MeshInstance3D).material_override as ShaderMaterial
					var life: float = m.get_shader_parameter("life_s")
					var dims: Vector2 = m.get_shader_parameter("dimensions")
					first = minf(first, m.get_shader_parameter("born"))
					span = maxf(span, dims.y)
					bound = maxf(bound, dims.y / maxf(s.hull.L * sqrt(amount), 0.001))
					card_ok = card_ok and m.get_shader_parameter("colour_sheath") == tint_vec
					card_ok = card_ok and m.get_shader_parameter("split_wisp_tint") == tint_vec
					card_ok = card_ok and m.get_shader_parameter("core_power") == 0.0
					card_ok = card_ok and m.get_shader_parameter("split_stream") == true
					card_ok = card_ok and is_equal_approx(float(m.get_shader_parameter("density")), amount * (0.68 if life > 1.5 else 0.52))
					card_ok = card_ok and dims.y > dims.x and dims.x > 0.0 and life <= 1.65
					card_ok = card_ok and m.get_shader_parameter("colour_atlas") is Texture2D
	var label := "%s %s %s %s" % [faction, cls, weapon, "reduced flashing" if calm else quality]
	_check(fx.wreck_pieces("split") >= 2, "%s broke into pieces" % label)
	if no_lip or amount <= 0.0:
		_check(seen.is_empty() and core_pulses.is_empty(), "%s has no split vent or vent ignition" % label)
		if no_lip and not s.death_big:
			_check(fallback_seen == (arch != BEATS.ARCH_ROLL), "%s keeps a short body puff except on a roll" % label)
	else:
		_check(faces.size() >= 2 and first >= split_at and first - split_at < 0.8,
			"%s vents from both moving faces just after they open" % label)
		_check(card_ok and gas_live == 0 and bound <= 0.57, "%s uses timed, bounded wound-coloured vent gas" % label)
		_check(core_pulses.size() <= (0 if calm else 1), "%s has at most one separate 0.20 s vent ignition" % label)
	fx.release()
	world.queue_free()
	await process_frame
	return Vector2(float(core_pulses.values().front()) if not core_pulses.is_empty() else 0.0, span)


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
	_check(SH.DAMAGE_PLUME.contains("float t = age;") and SH.DAMAGE_PLUME.contains("if (t < core_clip)"),
		"split vent heat uses a one-shot gate, separate from the looping gas")
	_check(SH.DAMAGE_PLUME.contains("split_stream ? split_fade_start_s : life_s * 0.42")
		and SH.DAMAGE_PLUME.contains("smoothstep(fade_start, life_s, age)")
		and SH.DAMAGE_PLUME.contains("ALPHA = cover * live *"), "the gas fade scales the final opacity")

	# 2. Kill small hulls across factions in normal and reduce-flashing modes.
	var factions := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse"]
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
			var gas_cards := 0
			for child in fx.get_children():
				if not child is MeshInstance3D or not child.get_meta("pic_live", false): continue
				var kind: String = child.get_meta("fx_picture_kind", "")
				if kind == "vent": baked_vents += 1
				if kind not in ["gas", "core"]: continue
				if kind == "gas": gas_cards += 1
				var origin := (child as MeshInstance3D).global_position
				_check(fx.effect_spawns.any(func(rec: Array) -> bool: return (rec[0] as Vector3).is_equal_approx(origin)),
					"%s records its %s at the actual picture origin" % [fac, kind])
			_check(baked_vents == 0, "%s (calm=%s): no legacy round white fx_baked_vent spawned" % [fac, str(calm)])
			_check((gas_cards > 0) == (DEATH.dsmoke(s) > 0.0), "%s uses the shared gas only when its smoke amount permits it" % fac)
			var vent_style := "glass_edge_light" if fac == "glasswrights" else "directional_jet"
			_check(str(s.get_meta("death_vent_style", "")) == vent_style, "%s (calm=%s): %s played" % [fac, str(calm), vent_style])
			_check(fx.stray_spawns().is_empty(), "%s (calm=%s): vent rooted on plating with zero stray spawns" % [fac, str(calm)])
			if calm:
				_check(fx.flash_log.size() == flashes_before, "%s (calm): zero counted flashes on vent" % fac)
			else:
				_check(fx.flash_area_log.size() - req_before == 1, "%s (normal): exactly one vent flash booking before split" % fac)
			if fac == "eclipse":
				var dc: Color = LOOK.core(s.faction)
				_check(dc.b > dc.r and dc.r > dc.g, "Eclipse small death vent uses violet (no orange or green)")
			if fac == "glasswrights":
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
	fx_m.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	var sm = _ship(world_m, fx_m, "melt_fr", "sunward", "Frigate")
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
	# A hull with no authored death palette uses the Sunward smoke share.
	var plain: Dictionary = LOOK.of("sunward").duplicate()
	plain.erase("death")
	LOOK.table()["plain_2698"] = plain
	await _split_check("plain_2698", "Cruiser", 23.0)
	LOOK.table().erase("plain_2698")
	await _split_check("sunward", "Destroyer", 16.0, "melt")
	var heavy := await _split_check("sunward", "Cruiser", 23.0)
	var light := await _split_check("sunward", "Cruiser", 23.0, "blast", "flak")
	var low := await _split_check("sunward", "Cruiser", 23.0, "blast", "htorp", "low")
	_check(heavy.x >= light.x, "heavy heat is at least as strong when the flash budget permits")
	_check(low.y <= heavy.y * 0.77, "low-quality cards are smaller than the same high-quality kill")
	await _split_check("sunward", "Cruiser", 23.0, "blast", "htorp", "high", true)
	await _split_check("hullbreakers", "Frigate", 12.0, "blast", "htorp", "high", false, true)
	await _split_check("hullbreakers", "Frigate", 12.0, "blast", "htorp", "high", false, true, "strain", BEATS.ARCH_ROLL)
	await _split_check("hullbreakers", "Cruiser", 23.0, "blast", "htorp", "high", false, true)
	await _split_check("hullbreakers", "Cruiser", 23.0, "blast", "htorp", "high", false, true, "off")
	FX.clear_static()
	print("small_death_vent_2048_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
