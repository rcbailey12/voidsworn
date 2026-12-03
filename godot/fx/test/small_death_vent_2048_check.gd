extends SceneTree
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
	fx.rng.seed = 2698
	var sun = _ship(world, fx, "drum", "voidsworn", "Cruiser", 23.0)
	var ash = _ship(world, fx, "patch", "corsair", "Cruiser", 23.0)
	var eclipse = _ship(world, fx, "peel", "deathless", "Cruiser", 23.0)
	var glass = _ship(world, fx, "dust", "ithar", "Cruiser", 23.0)
	var hull_top: Vector3 = sun.hull.c + Vector3.UP * float(sun.hull.H) * 0.5
	sun.set_meta("death_strain", {"lines": [[sun.hull.c, Vector3.RIGHT]]})
	var pool = fx.pools["stk"]
	var beats := {
		"chain or secondary blast": DEATH._blast.bind(fx, sun, sun.to_world(hull_top), Vector3.UP, 75.0, Color.WHITE),
		"strained hull groan": DEATH._groan.bind(fx, sun, 1),
		"Sunward magazine pop": DEATH._drum_pop.bind(fx, sun, 0, 5, 1.0),
		"Hullbreaker patch plate": DEATH._patch_plate.bind(fx, ash),
		"Eclipse peel band": DEATH._peel_band.bind(fx, eclipse, 0, 4),
		"Glasswright shatter dust": DEATH._glitter.bind(fx, glass, glass.to_world(hull_top), 23.0),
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
	var piece_ids := {}
	var split_age := INF
	var first_gas := INF
	var bad_cards := 0
	var unrooted := 0
	var bad_prism := 0
	var peak := 0
	var live := 0
	var phases := {}
	var flash_count := 0
	var flash_peak := 0.0
	var flash_born := INF
	var late_power := 0.0
	var watched_tail := false
	var watched_fade := false
	var tail_alpha := 0.0
	var max_length := 0.0
	var face_extent := Vector2.ZERO
	var small_hull: bool = cls in ["Frigate", "Destroyer"]
	var metal_cruiser := cls == "Cruiser" and faction != "chorus"
	var chorus_palette := true
	var warm := true
	var cooldown := false
	var short_puff := false
	var core := {}
	for tick in 400:
		fx.step(1.0 / 60.0)
		if tick % 8 == 0: await process_frame
		if no_lip or (metal_cruiser and core.is_empty()):
			for pic in fx.get_children():
				if not pic is MeshInstance3D or not pic.get_meta("pic_live", false): continue
				var kind: String = pic.get_meta("fx_picture_kind", "")
				var m: ShaderMaterial = pic.material_override
				if kind == "cool": cooldown = true
				if (kind == "impact" and m.get_shader_parameter("min_pixels") == 180.0
						and m.get_shader_parameter("lifetime") == 1.0): short_puff = true
				if kind == "flash" and pic.get_meta("pic_key", "") == "fbs|cruiser":
					for param in ["born", "min_pixels", "read_pixels", "pic_shape", "size_divisor", "lifetime",
							"fac_smoke", "soft_flash", "fade_soft_opacity"]:
						core[param] = m.get_shader_parameter(param)
		live = 0
		for w: Dictionary in fx.dstate["wrecks"]:
			split_age = minf(split_age, w["t0"])
			for part: Node3D in w["nodes"]:
				for child in DEATH._split_gas_cards(part):
					if child.get_meta("fx_picture_kind", "") != "split_gas" or not child.get_meta("pic_live", false): continue
					live += 1
					var mat: ShaderMaterial = child.material_override
					var born: float = mat.get_shader_parameter("born")
					var power: float = mat.get_shader_parameter("core_power")
					var age: float = fx.now - born
					var life: float = mat.get_shader_parameter("life_s")
					var density: float = mat.get_shader_parameter("density")
					# The split shader uses this same one-shot gate, with no phase or modulo.
					if age >= 0.20 and age < 0.8:
						watched_tail = true
						if age < float(mat.get_shader_parameter("core_clip")): late_power = maxf(late_power, power)
					if age >= 1.5:
						watched_fade = true
						var start = mat.get_shader_parameter("split_fade_start_s")
						# After the flash, all factors except density and the fade are at most 1.
						tail_alpha = maxf(tail_alpha, density * (1.0 - smoothstep(
							life * 0.42 if start == null else float(start), life, age)))
					var id := "%d|%d" % [child.get_instance_id(), int(child.get_meta("pic_gen", 0))]
					if seen.has(id): continue
					seen[id] = true
					piece_ids[part.get_instance_id()] = true
					first_gas = minf(first_gas, born)
					phases[mat.get_shader_parameter("phase")] = true
					if power > 0.001:
						flash_count += 1
						flash_peak = maxf(power, flash_peak)
						flash_born = minf(flash_born, born)
						if faction == "chorus":
							var col: Vector3 = mat.get_shader_parameter("colour_core")
							warm = warm and col.x > col.y and col.y > col.z and power <= 0.25
					var dims: Vector2 = mat.get_shader_parameter("dimensions")
					max_length = maxf(max_length, dims.y)
					# The tip is 0.94 of a card length from the root. Allow for the shader's
					# minimum projected length of 0.52 even when viewed along the jet axis.
					var reach := Vector2(dims.x * 0.5, dims.y * 1.06).length()
					if life > 1.5: face_extent.x = maxf(face_extent.x, reach)
					else: face_extent.y = maxf(face_extent.y, reach)
					var axis: Vector3 = mat.get_shader_parameter("axis_local")
					if mat.get_shader_parameter("split_stream") != true:
						unrooted += 1
					var prism = mat.get_shader_parameter("sheath_prism")
					if (faction == "ithar" and prism != 1.0) or (faction != "ithar" and prism != null and prism != 0.0):
						bad_prism += 1
					if faction == "chorus":
						var haze: Vector3 = mat.get_shader_parameter("colour_sheath")
						var ichor = mat.get_shader_parameter("split_wisp_tint")
						chorus_palette = chorus_palette and haze.x > haze.y and haze.y > haze.z and ichor is Vector3
						if ichor is Vector3:
							chorus_palette = chorus_palette and ichor.y > ichor.x and ichor.x > ichor.z and ichor.y < 1.0
					var size_scale := 0.75 if quality == "low" else 1.0
					var budget := (0.57 if small_hull else 0.39) * size_scale
					var min_reach := 0.12 * size_scale if metal_cruiser else (0.13 if quality == "low" else 0.15)
					if not (dims.y >= s.hull.L * min_reach
							and dims.y <= s.hull.L * budget
							and dims.x >= dims.y * 0.25 and dims.x <= dims.y * 0.34 and axis.is_normalized()
							and life >= 1.25 and life <= 1.65
							and density >= (0.24 if metal_cruiser else 0.17) and density <= (0.401 if small_hull or metal_cruiser else 0.311)
							and mat.get_shader_parameter("colour_atlas") is Texture2D
							and mat.get_shader_parameter("heat_atlas") is Texture2D):
						bad_cards += 1
		peak = maxi(peak, live)
	var label := "%s %s %s %s" % [faction, cls, weapon, "reduced flashing" if calm else quality]
	_check(fx.wreck_pieces("split") >= 2, "%s broke into pieces" % label)
	if no_lip:
		var is_big: bool = s.death_big
		_check(seen.is_empty(), "%s cannot find a vent without a lip" % label)
		_check(cooldown == (not is_big or story == "off"), "%s cooldown puff obeys the strained big-hull guard" % label)
		if not is_big:
			_check(short_puff == (arch != BEATS.ARCH_ROLL), "%s keeps a short body puff except on a roll (%s)" % [label, arch])
	elif cause == "melt":
		_check(seen.is_empty(), "%s stays dry (R398)" % label)
	else:
		_check(piece_ids.size() >= 2 and first_gas >= split_age and first_gas - split_age < 0.8,
			"%s vents from both moving faces just after they open (faces=%d, peak cards=%d)" % [label, piece_ids.size(), peak])
		_check(bad_cards == 0 and live == 0, "%s has hull-sized tinted gas and heat layers that retire (%d bad, %d left)" % [label, bad_cards, live])
		_check(unrooted == 0, "%s uses rooted gas playback independent of the heat pulse (%d unrooted)" % [label, unrooted])
		_check(bad_prism == 0, "%s uses a prism edge only for Glasswright stored light (%d wrong)" % [label, bad_prism])
		_check(watched_tail and late_power <= 0.001, "%s has gas and no active vent core after 0.20 s" % label)
		if cls == "Cruiser":
			var pair_reach: float = (face_extent.x + face_extent.y) / s.hull.L
			_check(face_extent.x > 0.0 and face_extent.y > 0.0 and pair_reach <= 0.50,
				"%s caps each opposed pair at half a hull length (%.3f L)" % [label, pair_reach])
			_check(watched_fade and tail_alpha <= 0.02,
				"%s gas alpha is faint at 1.5 s (upper bound %.3f)" % [label, tail_alpha])
			if metal_cruiser:
				var soft: bool = core.get("soft_flash", 0.0) == 1.0
				_check(core.get("min_pixels") == 140.0 and core.get("read_pixels") == 104.0
					and core.get("pic_shape") == Vector2(0.30, 0.42)
					and is_equal_approx(float(core.get("size_divisor", 0.0)), 1.50 if soft else 1.97),
					"%s keeps a compact core flash separate from the jets (%s)" % [label, core.get("pic_shape", Vector2.ZERO)])
				_check(core.get("fac_smoke") == 0.0 and core.get("fade_soft_opacity") == true
					and is_equal_approx(float(core.get("lifetime", 0.0)), 0.20 if soft else 0.16),
					"%s drops the baked smoke and ends the %s core flash fast" % [label, "soft" if soft else "bright"])
				var core_born: float = core.get("born", -1.0)
				_check(is_equal_approx(first_gas, core_born) and is_equal_approx(core_born, fx.death_core_at("split")),
					"%s first vent and core share a birth frame (vent %.3f, flash %.3f)" % [label, first_gas, core_born])
				_check(max_length >= s.hull.L * (0.30 if quality != "low" else 0.225),
					"%s gives the main jet more reach" % label)
		if small_hull:
			_check(max_length >= s.hull.L * 0.53, "%s main jet has extra reach for the battle camera" % label)
		if faction == "chorus":
			_check(chorus_palette and peak <= 2, "%s rupture vents umber haze and yellow-green ichor" % label)
		_check(flash_count == (0 if calm else 1) and (calm or is_equal_approx(flash_born, first_gas)),
			"%s flashes only on the first vent, never with Reduced Flashing (%d flashes)" % [label, flash_count])
		_check(warm, "%s keeps any Chorus flash warm and dim" % label)
		_check(phases.size() >= 2 and float(phases.keys().max()) - float(phases.keys().min()) > 0.022,
			"%s uses different flow phases across faces" % label)
	fx.release()
	world.queue_free()
	await process_frame
	return Vector2(flash_peak, max_length)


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
	_check(SH.DAMAGE_PLUME.contains("float t = split_stream ? age : mod(") and SH.DAMAGE_PLUME.contains("if (t < core_clip)"),
		"split vent heat uses a one-shot gate, separate from the looping gas")
	_check(SH.DAMAGE_PLUME.contains("split_stream ? split_fade_start_s : life_s * 0.42")
		and SH.DAMAGE_PLUME.contains("smoothstep(fade_start, life_s, age)")
		and SH.DAMAGE_PLUME.contains("ALPHA = cover * live *"), "the gas fade scales the final opacity")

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
	var heavy := await _split_check("voidsworn", "Cruiser", 23.0)
	var light := await _split_check("voidsworn", "Cruiser", 23.0, "blast", "flak")
	var low := await _split_check("voidsworn", "Cruiser", 23.0, "blast", "htorp", "low")
	_check(heavy.x > light.x and light.x > 0.0, "heavy torpedo heat is stronger than light flak")
	_check(low.y <= heavy.y * 0.77, "low-quality cards are smaller than the same high-quality kill")
	await _split_check("voidsworn", "Cruiser", 23.0, "blast", "htorp", "high", true)
	await _split_check("corsair", "Frigate", 12.0, "blast", "htorp", "high", false, true)
	await _split_check("corsair", "Frigate", 12.0, "blast", "htorp", "high", false, true, "strain", BEATS.ARCH_ROLL)
	await _split_check("corsair", "Cruiser", 23.0, "blast", "htorp", "high", false, true)
	await _split_check("corsair", "Cruiser", 23.0, "blast", "htorp", "high", false, true, "off")
	FX.clear_static()
	print("small_death_vent_2048_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
