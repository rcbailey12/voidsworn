extends SceneTree
const PICS := preload("res://tools/ci/fx_pictures.gd")
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 461: the hits, upgraded (docs/playbooks/deaths_and_hits.md "The hits, upgraded"; cinematic audit items 1, 4, 11).
# Box ships at the battle camera, headless. Asserts:
#   1. the ladder: las, macro, lance, torpedo on a hull, torpedo on a shield are each plainly bigger than the step before
#      (flash, then the shield ripple, the biggest body of any hit), and a hit is sized by the gun as well as the target;
#   2. each weapon family has its own recipe (shell chips and a skipping spark cone, an energy splash that runs along the
#      plate, a lance burn that crawls, torpedo gas and debris, an ion burn with no molten spray);
#   3. thrown matter lives longer than flame: no hit flash lives past the 0.70 s flame cap, sparks use their own cooling life (issue 538),
#      debris and gas live past a second (R193, "Flame only");
#   4. direction: every spark, chip, puff and ember leaves along the plate's outward side (nothing sprays into the ship);
#   5. light on neighbours: a torpedo hit's light reaches about two hexes;
#   6. reduce flashing: the same hits book and count no flash at all;
#   7. a lance kill on a big hull breaks on the beam's own line, clean (no kink, almost no teeth);
#  10. a torpedo on a shield draws and books at its row's size;
#   9. gun hits never spend the three flashes a second that deaths' core flashes need (fx.flash_at yield_last);
#   8. the engine core flickers 0.95 to 1.0 only (issue 504's finding), and wounds are kept past the old cap of 12.
#   godot --headless --path godot --script res://fx/test/hit_recipe_check.gd

const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const SH := preload("res://fx/fx_shaders.gd")
const LAYERS := preload("res://fx/fx_layers.gd")   # issue 2419: layer-split experiment switch (off by default)
const FLOOK := preload("res://fx/faction_look.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const HT := preload("res://render/hull_table.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "hit_recipe_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)
	else:
		print("  ok  ", message)


func _ship(world: Node3D, fx, id: String, cls: String, size: float, at: Vector3, faction := "eclipse", length := 12.0) -> void:
	var r := Node3D.new()
	world.add_child(r)
	r.position = at
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(length, 3, 4)
	bm.subdivide_width = 11
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	r.add_child(mi)
	fx.add_ship(id, r, {"faction": faction, "cls": cls, "size": size, "meshes": [mi]})


func _advance(fx, seconds: float) -> void:
	var end: float = fx.now + seconds
	while fx.now < end:
		fx.step(1.0 / 60.0)
		await process_frame


func _midflight_calm_check() -> void:
	for calm in [false, true]:
		var wf := _world(false)
		var world: Node3D = wf[0]
		var fx = wf[1]
		var p := Vector3.ZERO
		# Schedule at the same future times used by the volley helpers, then change the setting before either appears.
		WEAP._staged_hit(fx, null, p, 0.30, true)
		_ship(world, fx, "metal", "Cruiser", 1.0, Vector3.ZERO, "sunward")
		WEAP._staged_hit(fx, fx.ship("metal"), p + Vector3.RIGHT * 35.0, 0.30, false)
		WEAP._burst(fx, p + Vector3.LEFT * 75.0, Vector3.UP, 0.25, 2.6, "flash", 0.18, Color.WHITE, 4.5, 28.0)
		fx.light(p, 0.30, 0.42, 7.9, Color.WHITE)
		await _advance(fx, 0.12)
		fx.reduce_flashing = calm
		await _advance(fx, 0.22)
		var flash := PICS.named(fx, "fx_staged_flash") as MeshInstance3D
		var body := PICS.named(fx, "fx_staged_body") as MeshInstance3D
		var burst := fx.get_node_or_null("fx_weapon_flash") as MeshInstance3D
		var mode := "reduced" if calm else "normal"
		_check_picture(flash, 1.25 if calm else 5.2, 0.50 if calm else 0.16, mode + " torpedo flash")
		_check_picture(body, 1.0 if calm else 3.8, 0.65, mode + " torpedo body")
		_check_picture(burst, 1.25 if calm else 4.5, 0.40 if calm else 0.18, mode + " muzzle flash")
		var lifted := 0
		for node in PICS.all(fx):
			if node is not MeshInstance3D or not node.has_meta("pic_key") or not str(node.get_meta("pic_key")).begins_with("impact|") \
					or node.global_position.x < 30.0:
				continue
			var mat := node.material_override as ShaderMaterial
			var is_body := float(mat.get_shader_parameter("impact_body")) > 0.5
			lifted += 1
			_check(float(mat.get_shader_parameter("impact_tinted")) == 0.0
				and float(mat.get_shader_parameter("soft_flash")) == (1.0 if calm else 0.0)
				and mat.shader.code.contains("body_lift = gas.rgb * power * fx_gain * 0.58 * soft_envelope")
				and mat.shader.code.contains("max(ALBEDO, body_lift)")
				and mat.shader.code.contains("fade * soft * soft_envelope"),
				mode + " lifted metal core and atlas share the soft envelope")
			_check_picture(node, (1.0 if is_body else 1.25) if calm else (3.8 if is_body else 5.2),
				0.46 if is_body else (0.42 if calm else 0.12), mode + " lifted metal impact")
		_check(lifted == 1, "lifted metal flash reached the atlas material check")
		if lifted == 1:   # The shared core is checked separately at the same hit position.
			var core_bodies: Array = PICS.all(fx).filter(func(nd): return nd is MeshInstance3D and str(nd.get_meta("fx_picture_kind", "")) == "core" \
				and nd.global_position.x >= 30.0)
			_check(core_bodies.size() == 1, "%s core layer metal body reached the check (%d found)" % [mode, core_bodies.size()])
			if core_bodies.size() == 1:
				var cb := core_bodies[0] as MeshInstance3D
				var cm := cb.material_override as ShaderMaterial
				_check_picture(cb, 1.0 if calm else 3.8, 0.46, mode + " core layer metal body")
				_check(float(cm.get_shader_parameter("soft_flash")) == (1.0 if calm else 0.0), mode + " core layer metal body follows Reduce Flashing")
		var lamp: OmniLight3D = fx._lpool[0]
		_check(lamp.visible and (lamp.light_energy < 3.2 if calm else lamp.light_energy > 5.0),
			"in-flight %s event light at arrival: %.2f power" % [mode, lamp.light_energy])
		if calm:
			_check(fx.flash_area_log.is_empty() and fx.flash_log.is_empty(), "Reduce Flashing switched on in flight: no baked flash booked")
		fx.release()
		world.queue_free()
		await process_frame


func _check_picture(picture: MeshInstance3D, power: float, duration: float, label: String) -> void:
	if picture == null:
		_check(false, "in-flight %s missing at arrival" % label)
		return
	var mat := picture.material_override as ShaderMaterial
	var actual_power := float(mat.get_shader_parameter("intensity"))
	var actual_duration := float(mat.get_shader_parameter("lifetime"))
	_check(is_equal_approx(actual_power, power) and is_equal_approx(actual_duration, duration),
		"in-flight %s at arrival: %.2f power, %.2f s" % [label, actual_power, actual_duration])


func _world(calm: bool, quality := "max") -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.position = Vector3(0, 150, 80)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "shake": 0.0, "unit": 1.0})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.flash_area_logging = true
	return [world, fx]


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_ladder()
	await _class_ladder()
	var looks := [["battery", "turret", "sunward"], ["battery", "hbattery", "sunward"], ["lance", "lance", "sunward"],
		["torp", "torp", "sunward"], ["bio", "bioplasma", "chorus"], ["gauss", "gauss", "eclipse"], ["lance", "ion", "meridian"],
		["battery", "hturbo", "meridian"], ["battery", "shard", "glasswrights"], ["torp", "htorp", "hullbreakers"], ["torp", "startorp", "glasswrights"],
		["lance", "doom", "eclipse"], ["battery", "autocannon", "meridian"], ["battery", "scatter", "hullbreakers"],
		["battery", "turret", "glasswrights"], ["lance", "pulsar", "glasswrights"], ["flak", "flak", "sunward"]]
	# Every look books through the same fx.flash_at gate, so calm mode plays one look per ladder family (issue 4521).
	var calm_looks := [["battery", "turret", "sunward"], ["battery", "hbattery", "sunward"], ["lance", "lance", "sunward"],
		["torp", "torp", "sunward"]]   # energy, shell, lance, torpedo
	var seen := {}
	for calm in [false, true]:
		var played: Array = calm_looks if calm else looks
		var wf: Array = _world(calm)
		var world: Node3D = wf[0]
		var fx = wf[1]
		var x := -60.0
		for lk in played:
			_ship(world, fx, "A" + str(lk[1]) + str(lk[2]), "Cruiser", 1.0, Vector3(x, 0, 30), str(lk[2]))
			_ship(world, fx, "T" + str(lk[1]) + str(lk[2]), "Cruiser", 1.0, Vector3(x, 0, -30), "meridian")
			x += 15.0
		await _advance(fx, 0.8)
		for lk in played:
			fx.dstate["hit_logging"] = true
			fx.dstate["hit_log"] = []
			var t0: float = fx.now
			fx.volley("A" + str(lk[1]) + str(lk[2]), str(lk[0]), "T" + str(lk[1]) + str(lk[2]), {"weapon_id": str(lk[1]), "shots": [true],
				"hits": [{"shield": 0, "hull": 9, "section": "mid", "crit": false}]})
			await _advance(fx, 2.5)
			var log: Array = fx.dstate["hit_log"]
			if calm:
				_check(not log.is_empty(), "%s: the hit still lands under reduce flashing" % lk[1])
				continue
			seen["needle" if lk[1] == "turret" and lk[2] == "glasswrights" else str(lk[1])] = log.duplicate()
			_matter(str(lk[1]), log, fx, t0)
		if calm:
			_check(fx.flash_log.is_empty() and fx.flash_area_log.is_empty(), "reduce flashing: the new hits count and book no flash")
		else:
			# 5. light on neighbours: the torpedo's light reaches about two hexes (hexes are 17.3 across)
			var reach := 0.0
			fx.dstate["hit_logging"] = false
			fx.volley("Atorpsunward", "torp", "Ttorpsunward", {"weapon_id": "torp", "shots": [true], "hits": [{"shield": 0, "hull": 9, "section": "mid", "crit": false}]})
			for i in 240:
				fx.step(1.0 / 60.0)
				for e in fx._lev:
					if e.size() > 6:
						reach = maxf(reach, float(e[6]))
				await process_frame
			_check(reach >= 30.0, "a torpedo hit lights the hulls about two hexes round it (reach %.0f units)" % reach)
		fx.release()
		world.queue_free()
		await process_frame
	_recipes(seen)
	await _torpedo_gas_check()
	await _impact_tiers()
	await _status_afterbeats()
	await _substance_hits()
	await _midflight_calm_check()
	await _yield_check()
	await _shield_torp_check()
	await _lance_kill()
	# 8. the engine core flicker and the scar cap
	_check(SH.SPRITE.find("flick(0.95 + 0.05 * vnoise(vec2(scene_t * 31.0") >= 0, "engine cores flicker 0.95 to 1.0 only")
	_check(SH.SPRITE.find("flick(0.85 + 0.15 * vnoise(vec2(scene_t * 31.0") < 0, "the old 0.85 to 1.0 engine flicker is gone")
	_check(BREACH.MARK_CAP >= 24 and BREACH.SEC_MARK_CAP >= 8, "wounds stay: %d marks a ship, %d a section" % [BREACH.MARK_CAP, BREACH.SEC_MARK_CAP])
	print("HIT_RECIPE failures=%d" % failures)
	quit(1 if failures > 0 else 0)


# R466: keep the input, hull and gun fixed while switching between shield, glance and penetration.
func _impact_tiers() -> void:
	var sh := FLOOK.shield("hullbreakers").lerp(Color.WHITE, 0.85)
	var big_r := 0.0
	var small_r := 0.0
	for hit in [{"shield": 12, "hull": 0, "armorFraction": 0.0},
			{"shield": 0, "hull": 0, "armorFraction": 0.5, "glance": true},
			{"shield": 12, "hull": 0, "armorFraction": 0.5, "glance": true},
			{"shield": 0, "hull": 12, "armorFraction": 0.6},
			{"shield": 0, "hull": 0, "armorFraction": 0.6, "killed": true, "crit": true},
			{"shield": 0, "hull": 2, "armorFraction": 0.499}]:
		var blocked: bool = hit.shield > 0 and hit.armorFraction == 0.0
		var wf := _world(false)
		var world: Node3D = wf[0]
		var fx: FX = wf[1]
		_ship(world, fx, "A", "Cruiser", 1.0, Vector3(0, 0, 30), "sunward")
		_ship(world, fx, "T", "Cruiser", 1.0, Vector3.ZERO, "hullbreakers")
		var attacker = fx.ship("A")
		var target = fx.ship("T")
		fx.dstate["hit_logging"] = true
		fx.dstate["hit_log"] = []
		var r := fx.volley("A", "battery", "T", {"weapon_id": "hbattery", "shots": [true], "hits": [hit]})
		if r.impacts.size() != 1 or r.fires.size() != 1:
			_check(false, "macro fixture has one casemate shot")
			fx.release()
			world.queue_free()
			await process_frame
			continue
		if blocked:
			var sprites: POOLS.Pool = fx.pools["spr"]
			var glints := 0
			var bore_glows := 0
			var contrast := false
			var t0: float = fx.now
			var fire_at: float = t0 + r.fires[0]
			var use_bore_glow: bool = LAYERS.on("muzzle") and fx.quality != "low"
			if use_bore_glow:
				# Issue 5388 (Wave A Weapon FX F8): fixed-macro pre-fire bore glow rides attacker._dmg_root
				# using GUN_CHARGE["macro"] instead of the legacy kind-18 glint sprite.
				var lead: float = minf(float(WEAP.GUN_CHARGE["macro"]["lead"]), float(r.fires[0]))
				fx.now = fire_at - lead * 0.5
				fx._run_later()
				for n in attacker._dmg_root.get_children():
					if n is MeshInstance3D and n.visible and str(n.get_meta("lw_kind", "")) == "lw_muzzle_heat":
						var hmat := n.material_override as ShaderMaterial
						var born := float(hmat.get_shader_parameter("born"))
						var life := float(hmat.get_shader_parameter("lifetime"))
						if absf((born + life) - fire_at) < 0.005 and is_equal_approx(life, lead) \
								and (n as Node3D).global_position.distance_to(r.muzzles[0].p) < 0.05:
							bore_glows += 1
			# The contact is not emitted into the pool until the shot arrives.
			fx.now = t0 + float(r.impacts[0]) + 0.001
			fx._run_later()
			for j in range(0, sprites.pending.size(), POOLS.STRIDE * sprites.vpp):
				if int(sprites.pending[j + 18]) == 18:
					var from := Vector3(sprites.pending[j + 4], sprites.pending[j + 5], sprites.pending[j + 6])
					if is_equal_approx(sprites.pending[j + 11], 0.11) and absf(sprites.pending[j + 7] - fire_at + 0.11) < 0.001 \
							and from.is_equal_approx(r.muzzles[0].p):
						glints += 1
				if int(sprites.pending[j + 18]) == 13:
					contrast = Vector3(sprites.pending[j + 12], sprites.pending[j + 13], sprites.pending[j + 14]).is_equal_approx(Vector3(sh.r, sh.g, sh.b))
			# issue 2436 / issue 3323 (RULEBOOK 6.9a): shield contact draws as a baked Blender arc (lw_shield_arc_*)
			# tinted with the same near-white contact colour; play the clock until it shows and read its tint.
			if not contrast:
				for _s in 60:
					var arc: MeshInstance3D = null
					for pic in fx.find_children("fx_weapon_lw_shield_arc*", "MeshInstance3D", true, false):
						arc = pic
					if arc != null:
						var tint: Vector3 = (arc.material_override as ShaderMaterial).get_shader_parameter("weapon_tint")
						contrast = tint.is_equal_approx(Vector3(sh.r, sh.g, sh.b))
						break
					fx.step(0.05)
			var mat: ShaderMaterial = target._shield_mat
			var rim: Vector3 = mat.get_shader_parameter("col")
			if use_bore_glow:
				_check(bore_glows == 1 and glints == 0,
					"one pre-fire bore glow ends at the unchanged macro fire time on the fixed muzzle with zero legacy glint")
			else:
				_check(glints == 1, "one glint starts 0.11 s before the unchanged macro fire time at the fixed muzzle")
			_check(contrast and rim.x > rim.z and mat.get_shader_parameter("contact_col").is_equal_approx(Vector3(sh.r, sh.g, sh.b) * 2.2),
				"Hullbreaker shield keeps its red field with a near-white contact and crackle")
			_check(SH.shield_contact_color("meridian", FLOOK.shield("meridian")) == Color.WHITE,
				"Directorate shield contact is crisp white")
			var violet := SH.shield_contact_color("eclipse", FLOOK.shield("eclipse"))
			_check(violet.b > violet.r and violet.r > violet.g, "Eclipse contact is violet-white, never amber or blue-white")
		await _advance(fx, float(r.impacts[0]) + 0.24)
		var log: Array = fx.dstate["hit_log"]
		var vents := log.filter(func(e): return e.what == "vent")
		var body := PICS.named(fx, "fx_staged_body") as MeshInstance3D
		if blocked:
			_check(log.any(func(e): return e.what == "ripple") and target._marks.is_empty() and vents.is_empty() and body == null,
				"shield block leaves a ripple and no wound, fire body or vent")
		elif bool(hit.get("glance", false)):
			var sparks := log.filter(func(e): return e.what == "spark")
			_check(not sparks.is_empty() and sparks.all(func(e): return e.fam == "glance" and e.v.normalized().dot(e.n) > 0.0 and e.v.normalized().dot(e.n) < 0.4),
				"zero hull damage with half plate mitigation throws a narrow outward skimming fan")
			_check(target._marks.is_empty() and body == null and vents.is_empty() and not log.any(func(e): return e.what in ["heat", "gas", "ember", "debris"])
				and not target._show_rcs and target._dip_peak == 0.0, "glance leaves no burn, soot, shudder correction or permanent wound")
			if hit.shield > 0:
				_check(r.hit_pts[0].is_finite() and target._hitw[target._hit_i].x > 0.0,
					"partial shield contact keeps its ripple before the glance, even with zero hull HP loss")
		elif bool(hit.get("killed", false)):
			_check(body != null and not log.any(func(e): return e.fam == "glance") and vents.is_empty(),
				"a killing hit takes the hull or crit look even when the payload reports zero hull damage")
		else:
			# issue 4212 (RULEBOOK 6.9a): the afterbeat is the baked heat card riding the struck hull's damage root, not the
			# drawn vent jet in its heat pool
			var riders: Array = target._dmg_root.get_children().filter(func(n: Node) -> bool: return str(n.get_meta("lw_kind", "")) == "lw_muzzle_heat")
			var mat := body.material_override as ShaderMaterial if body != null else null
			_check(vents.size() == 1 and vents[0].life < WEAP.FLAME_CAP and not riders.is_empty(),
				"penetration gives one short, outward, hull-local afterbeat")
			_check(mat != null and mat.get_shader_parameter("soot") == 0.0,
				"penetrating fire body rejects dark atlas lobes instead of painting an opaque soot cap")
			_check(not target._marks.is_empty() and not log.any(func(e): return e.fam == "glance"),
				"damaging heavy macro at %.1f percent mitigation stays a hull hit" % (float(hit.armorFraction) * 100.0))
			if not target._marks.is_empty():
				if hit.hull > 2: big_r = target._marks[0].R
				else: small_r = target._marks[0].R
		fx.release()
		world.queue_free()
		await process_frame
	_check(small_r > 0.0 and big_r > small_r * 1.4, "the same macro on the same hull makes a larger wound when more damage lands")


func _status_afterbeats() -> void:
	for row in [["plasma", "sunward", Color(0.35, 0.65, 1.0)], ["ion", "hullbreakers", Color(0.45, 0.65, 1.0)],
			["prism", "sunward", Color(0.8, 0.9, 1.0)], ["prism", "glasswrights", Color(0.8, 0.9, 1.0)],
			["spine", "sunward", Color(0.09, 0.08, 0.06)], ["spine", "chorus", Color(0.09, 0.105, 0.04)],
			["tendril", "chorus", Color(0.09, 0.105, 0.04)],
			["tendril", "glasswrights", Color(0.09, 0.08, 0.06)]]:
		var wf := _world(false)
		var world: Node3D = wf[0]
		var fx: FX = wf[1]
		_ship(world, fx, "T", "Cruiser", 1.0, Vector3.ZERO, row[1])
		var target = fx.ship("T")
		fx.dstate["hit_logging"] = true
		fx.spr_kinds = {}
		var hit := {"shield": 0, "hull": 9, "armorFraction": 0.6}
		var tg := WEAP._target(fx, target, target.to_world(target.hull.c), Vector3.BACK * 50.0, true, hit, 1, 1.0)
		if row[0] == "tendril":
			tg["mark_look"] = "thorn"
		WEAP._impact(fx, row[0], 3, target, tg, fx.now, Color.ORANGE, Vector3.FORWARD, hit, 1.0, 0.4)
		await _advance(fx, 0.24)
		var log: Array = fx.dstate["hit_log"]
		var vents := log.filter(func(e): return e.what == "vent")
		if not DEATH.rupture_palette(target).is_empty():
			_check(vents.is_empty() and target.has_meta("acid_spots"), "%s marks Chorus hide without the legacy vent" % row[0])
		else:
			_check(vents.size() == 1 and vents[0].tint.is_equal_approx(row[2]), "%s afterbeat keeps its damage colour on %s" % [row[0], row[1]])
		if row[1] in ["glasswrights", "chorus"]:
			_check(not fx.dstate.get("heat_pools", {}).has("T") and not log.any(func(e): return e.what == "gas")
				and not fx.spr_kinds.has(20) and not fx.spr_kinds.has(27),
				"%s afterbeat has no gas cone or soot" % row[1])
		fx.release()
		world.queue_free()
		await process_frame


func response_debris(target) -> String:
	return str(WEAP._impact_response(target).get("debris", ""))


# Run each contact recipe on the same box with four different hull materials.
func _substance_hits() -> void:
	for look in ["macro", "torp", "rockets", "gauss", "lance", "plasma", "crit"]:
		for faction in ["sunward", "glasswrights", "chorus", "eclipse"]:
			var wf := _world(false)
			var world: Node3D = wf[0]
			var fx: FX = wf[1]
			_ship(world, fx, "impact_target", "Cruiser", 1.0, Vector3.ZERO, faction)
			var target = fx.ship("impact_target")
			var hit := {"shield": 0, "hull": 9, "section": "mid"}
			var from := Vector3(0, 0, 50)
			var tg := WEAP._target(fx, target, target.to_world(target.hull.c), from, true, hit, 1, 1.0)
			var weapon_tint := Color(1.0, 0.35, 0.08)
			fx.spr_kinds = {}
			var wet := not DEATH.rupture_palette(target).is_empty()
			var layered_ordnance: bool = LAYERS.on("impact") and look in ["torp", "rockets"]
			if look == "crit" and wet:
				hit["crit"] = true
				WEAP._impact(fx, "macro", 3, target, tg, fx.now, weapon_tint, Vector3.FORWARD, hit, 1.0, 0.4)
			elif look == "crit":
				WEAP._crit(fx, target, tg, fx.now, 1.0, weapon_tint, 3)
			else:
				WEAP._impact(fx, look, 3, target, tg, fx.now, weapon_tint, Vector3.FORWARD, hit, 1.0, 0.4)
			var lamp: Color = fx._lev[-1][4] if not fx._lev.is_empty() else Color.BLACK
			var first_flash := PICS.named(fx, "fx_staged_flash") as MeshInstance3D
			var first_flash_look := _flash_look(first_flash)
			if look in ["torp", "rockets"] or (look == "gauss" and faction == "sunward") or (look == "lance" and faction != "eclipse"):
				# Check gas, exit spray and crawl ejecta after their own clock beats.
				fx.now += 0.25 if look == "lance" else 0.09
				fx._run_later()
			var label := "%s on %s" % [look, faction]
			var plate: FRAGMENTS.Pool = fx.pools["plate"]
			var kinds: Dictionary = fx.spr_kinds
			if faction == "glasswrights":
				# issue 2436 run 2: with the impact layer on, glass throws the baked crystal slivers, not plate pieces
				var shards: bool = _lw_has(fx, "lw_impact_shards") and not _lw_has(fx, "lw_impact_debris") \
					if _lw_debris() else _glass_shards(plate)
				_check(lamp.is_equal_approx(target.fac.damage_glow) and lamp.b >= lamp.g and lamp.g > lamp.r
					and not kinds.has(27) and not kinds.has(19) and shards,
					label + ": stored white light and unheated crystal shards")
			elif wet:
				_check(plate.emitted == 0 and not kinds.has(15) and not kinds.has(20) and not kinds.has(29)
					and fx._lev.is_empty(), label + ": no plates, wet globs, haze or lamp")
			elif faction == "chorus":
				_check(plate.emitted == 0 and kinds.has(15) and kinds.has(20) and not kinds.has(27) and not kinds.has(19)
					and maxf(lamp.r, lamp.g) < 0.55 and minf(lamp.r, lamp.g) > lamp.b,
					label + ": bile, mist and muted olive to amber light")
			elif faction == "eclipse":
				var glow: Color = target.fac.damage_glow
				_check(lamp.is_equal_approx(glow) and not kinds.has(27) and not kinds.has(19) and _eclipse_ejecta(fx, glow),
					label + ": impact sparks and embers take the Eclipse damage glow with no soot")
			else:
				# issue 2419: with the sparks layer on, its embers are drawn in its own pool (fx.pools["lsp"]), not as kind 19
				var embers := kinds.has(19) or (LAYERS.on("sparks") and fx.pools.has("lsp") and int(fx.pools["lsp"].emitted) > 0)
				var plates := plate.emitted > 0
				if LAYERS.on("impact"):   # issue 2436 run 2: baked embers and a baked chunk spray (fx.dstate["impact_layer_log"])
					embers = embers or _lw_has(fx, "lw_impact_embers")
					plates = plates or (_lw_debris() and _lw_has(fx, "lw_impact_debris"))
				var vapour_nodes: Array = target._dmg_root.get_children() + PICS.all(fx)
				var vapour: bool = vapour_nodes.any(func(n): return n.get_meta("metal_hit_ejecta", "") == "vapour" or n.get_meta("fx_picture_kind", "") == "gas")
				var card := SUBSTANCE.card(target.faction)   # issue 4154: Sunward keeps its droplets, the others throw their own card
				var droplets: bool = PICS.all(fx).any(func(n): return (n.has_meta("metal_hit_ejecta") and n.get_meta("metal_hit_ejecta") == "droplets"
					if card.is_empty() else n.has_meta("combat_vfx_asset") and n.get_meta("combat_vfx_asset") == card))
				_check(plates and vapour and droplets and (look == "crit" or embers) and not kinds.has(27),
					label + ": metal keeps its plates and embers and uses baked droplets and shared vapour")
			# The fire body starts on the second beat. Inspect the live pooled pictures after it would arrive.
			fx.now += 0.03
			fx._run_later()
			var flash := PICS.named(fx, "fx_staged_flash") as MeshInstance3D
			var body := PICS.named(fx, "fx_staged_body") as MeshInstance3D
			if body == null and layered_ordnance:
				body = target._dmg_root.get_node_or_null("fx_staged_body") as MeshInstance3D
			if wet:
				_check(flash == null, label + ": rupture replaces the staged flash")
			elif layered_ordnance:
				var maps: Dictionary = PILOT.event(PILOT.HIT)["maps"]
				var flash_pic := target._dmg_root.get_node_or_null(NodePath(maps["flash"]["kind"])) as MeshInstance3D
				var flash_mat := flash_pic.material_override as ShaderMaterial if flash_pic != null else null
				_check(flash_mat != null and flash_mat.get_shader_parameter("ordnance_contact") == true
					and (flash_mat.get_shader_parameter("metal_mote_tint") as Color).is_equal_approx(lamp),
					label + ": capped shared flash takes the hull contact tint")
				if response_debris(target) == "drop":
					_check(body == null, label + ": layered ordnance lights no fire on Chorus hide")
				else:
					var fire_mat := body.material_override as ShaderMaterial if body != null else null
					var glow: Color = target.fac.damage_glow
					_check(fire_mat != null and fire_mat.get_shader_parameter("impact_tight") == true
						and fire_mat.get_shader_parameter("mid_col") == Vector3(glow.r, glow.g, glow.b)
						and float(fire_mat.get_shader_parameter("lifetime")) <= 0.23,
						label + ": layered ordnance ignites the shared fire briefly")
			elif faction == "glasswrights" or faction == "chorus" or faction == "eclipse":
				var flash_look := first_flash_look if not first_flash_look.is_empty() else _flash_look(flash)
				var tint := Vector3(lamp.r, lamp.g, lamp.b)
				var prism := 1.0 if faction == "glasswrights" else 0.0
				_check(not flash_look.is_empty() and flash_look[0] == 1.0 and flash_look[1] == 1.0
					and flash_look[2] == prism and (flash_look[3] as Vector3).is_equal_approx(tint),
					label + ": flash renders with the same material tint as its light")
			if not layered_ordnance:
				var expect_body: bool = faction in ["sunward", "eclipse"] and look in ["macro", "torp", "rockets", "plasma"]
				_check((body != null) == expect_body, label + ": correct staged fire body")
			fx.release()
			world.queue_free()
			await process_frame


func _flash_look(flash: MeshInstance3D) -> Array:
	if flash == null: return []
	var mat := flash.material_override as ShaderMaterial
	return [mat.get_shader_parameter("impact_tinted"), mat.get_shader_parameter("impact_clean"),
		mat.get_shader_parameter("impact_prism"), mat.get_shader_parameter("impact_tint")]


# issue 2436: the impact layer drew this baked piece (fx/layers/impact.gd logs each one as [kind, size, life, colour])
func _lw_has(fx, kind: String) -> bool:
	for e in fx.dstate.get("impact_layer_log", []):
		if e[0] == kind:
			return true
	return false


func _glass_shards(plate: FRAGMENTS.Pool) -> bool:
	if plate.emitted == 0:
		return false
	for j in plate.emitted:
		var particle: PackedFloat32Array = plate.particles[j]
		var key := int(particle[18])
		var profile := -1 - key if key < 0 else key
		if profile < FRAGMENTS.GLASS or particle[3] != 0.0:
			return false
	return true


func _eclipse_ejecta(fx: FX, glow: Color) -> bool:
	var streaks: POOLS.Pool = fx.pools["stk"]
	var sprites: POOLS.Pool = fx.pools["spr"]
	var expected := Vector3(glow.r, glow.g, glow.b)
	var pools := [streaks, sprites]
	var thrown: int = streaks.emitted
	if LAYERS.on("sparks") and fx.pools.has("lsp"):   # issue 2419: the sparks layer throws into its own pool
		pools.append(fx.pools["lsp"])
		thrown += int(fx.pools["lsp"].emitted)
	if LAYERS.on("impact"):
		# issue 2436 run 2: the impact layer's baked threads and embers take the hull's spark colour, logged as
		# [kind, size, life, colour] in fx.dstate["impact_layer_log"]
		for e in fx.dstate.get("impact_layer_log", []):
			if String(e[0]).begins_with("lw_impact_threads") or e[0] == "lw_impact_embers":
				if not (e[3] as Color).is_equal_approx(glow):
					return false
				thrown += 1
	for n in PICS.all(fx):   # issue 4154: the obsidian splinters, violet and nothing else (R372)
		if n.has_meta("combat_vfx_asset") and n.get_meta("combat_vfx_asset") == SUBSTANCE.card("eclipse"):
			var card_tint: Vector3 = n.material_override.get_shader_parameter("tint")
			if card_tint.z <= card_tint.x or card_tint.x <= card_tint.y:
				return false
			thrown += 1
	if thrown == 0:
		return false
	for pool in pools:
		for i in range(0, pool.pending.size(), POOLS.STRIDE * pool.vpp):
			# Issue 2161 (R372): the warm yellow-white hot fleck (kind 19) never lands on an Eclipse hit; its embers are
			# the violet-white faction tick embers only.
			if pool == sprites and int(pool.pending[i + 18]) == fx.HOT_FLECK_SPRITE:
				return false
			if pool == sprites and int(pool.pending[i + 18]) != SH.TICK_EMBER:
				continue
			var tint := Vector3(pool.pending[i + 12], pool.pending[i + 13], pool.pending[i + 14])
			if not tint.is_equal_approx(expected) and not tint.is_equal_approx(expected * 0.35):
				return false
	return true


# 1. the ladder, from the sizing rule itself
func _ladder() -> void:
	var tg := {"gk": 1.0, "tk": 1.0}
	var las: float = WEAP.ladder_px("las", 1, tg)
	var macro: float = WEAP.ladder_px("macro", 2, tg)
	var lance: float = WEAP.ladder_px("lance", 3, tg)
	var torp: float = WEAP.ladder_px("torp", 3, tg)
	var shield_body: float = float(WEAP.LADDER_PX["torp_ripple"])
	var hull_body := 140.0
	print("ladder px: las %.0f macro %.0f lance %.0f torpedo %.0f (body %.0f) torpedo on a shield ripple %.0f" % [las, macro, lance, torp, hull_body, shield_body])
	_check(las * 1.2 <= macro and macro * 1.2 <= lance and lance * 1.5 <= torp, "the ladder steps up plainly: las < macro < lance < torpedo")
	_check(shield_body > hull_body, "a torpedo on a shield has the biggest body of any hit")
	var frig: float = WEAP.ladder_px("macro", 2, {"gk": WEAP.GUN_K["small"], "tk": 1.0})
	var bship: float = WEAP.ladder_px("macro", 2, {"gk": WEAP.GUN_K["capital"], "tk": 1.0})
	_check(frig < macro and macro < bship, "the gun sizes the hit: frigate %.0f, cruiser %.0f, capital %.0f px" % [frig, macro, bship])
	var on_small: float = WEAP.ladder_px("macro", 2, {"gk": 1.0, "tk": WEAP.TARGET_K["small"]})
	var on_cap: float = WEAP.ladder_px("macro", 2, {"gk": 1.0, "tk": WEAP.TARGET_K["capital"]})
	_check(on_small < macro and macro < on_cap, "the target sizes the hit too")


# Issue 2737: use the registered ship class and measured box length, not hand-fed hit multipliers.
func _class_ladder() -> void:
	var bands := {
		"Squadron": "small", "Transport": "small", "Frigate": "small", "Destroyer": "small", "Cruiser": "cruiser",
		"Carrier": "capital", "Battleship": "capital", "Dreadnought": "capital", "Super-dreadnought": "capital",
		"Battle-barge": "capital", "Bio-titan": "capital", "Ark": "capital", "Tomb-ark": "capital",
	}
	_check(HT.CLS_LEN.keys().all(func(cls): return bands.has(cls)), "every drawn hull class has a ladder case")
	var wf := _world(true)
	var world: Node3D = wf[0]
	var fx: FX = wf[1]
	var hit := {"shield": 0, "hull": 9, "section": "mid", "crit": false}
	var opts := {"weapon_id": "battery", "shots": [true], "hits": [hit]}
	var w := WEAP.recipe_class("battery", "macro", WEAP.weapon_force("battery"))
	var base := WEAP.ladder_px("macro", w, {})
	var tables: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var variant: Dictionary = tables["tables"]["HULLS"]["d_harvester_t"]
	var cases := []
	for cls: String in bands:
		var length := HT.craft_length() if cls == "Squadron" else HT.drawn_length("", cls)
		cases.append([cls, cls, length, bands[cls]])
	cases.append(["d_harvester_t", str(variant["cls"]), HT.drawn_length("d_harvester_t", str(variant["cls"])), "cruiser"])
	cases.append(["scaled Battleship", "Battleship", 12.0, "capital"])
	cases.append(["anonymous", "", 20.0, "cruiser"])
	fx.dstate["hit_logging"] = true
	for i in cases.size():
		var test: Array = cases[i]
		var id: String = test[0]
		var cls: String = test[1]
		var length: float = test[2]
		var band: String = test[3]
		var at := Vector3(float(i) * 45.0, 0, -30)
		_ship(world, fx, id + "_gun", cls, 1.0, at + Vector3.BACK * 60.0, "sunward", length)
		_ship(world, fx, id, cls, 1.0, at, "sunward", length)
		fx.dstate["hit_log"] = []
		var shot := fx.volley(id + "_gun", "battery", id, opts)
		fx.now += float(shot.impacts[0]) + 0.001
		fx._run_later()
		var ratio := _shell_flash_px(fx) / base
		var expected := float(WEAP.GUN_K[band]) * float(WEAP.TARGET_K[band])
		_check(is_equal_approx(ratio, expected), "%s at %.3f, same-class gun on target %.2f (want %.2f)" % [id, length, ratio, expected])
		fx.dstate["hit_log"] = []
		fx.standalone_hit(id, hit, at + Vector3.BACK * 60.0, false)
		var single := _shell_flash_px(fx) / WEAP.ladder_px("auto", 1, {})
		_check(is_equal_approx(single, float(WEAP.TARGET_K[band])), id + " standalone hit takes the target band")
		if band == "capital" or cls == "Cruiser":
			DEATH._core_flash(fx, at, length * 0.16, 70.0, Color.WHITE, null, Vector3.ZERO, fx.ship(id))
			_check(PICS.all(fx).any(func(n): return str(n.get_meta("death_vfx_asset", "")) == "death_sunward_core" and str(n.get_meta("death_core_tier", "")) == band and n.global_position == at),
				id + " death core selects Stage 2 death_sunward_core at the " + band + " tier")
		if id == "Cruiser":
			DEATH._core_gas_veil(fx, fx.ship(id), weakref(fx.ship(id).root), Vector3.ZERO, Vector3.ZERO)
			_check(PICS.all(fx).any(func(n): return n.get_meta("pic_key", "") == "shared_gas" and n.global_position == at),
				"Cruiser death veil selects the shared vent atlas")
	fx.dstate["hit_log"] = []
	var shot := fx.volley_at(Vector3.BACK * 30.0, "battery", Vector3.FORWARD * 30.0, opts)
	fx.now += float(shot.impacts[0]) + 0.001
	fx._run_later()
	_check(is_equal_approx(_shell_flash_px(fx), base), "effect-only volley has neutral gun and target factors")
	_check(DEATH.atlas_band(17.9) == "small" and DEATH.atlas_band(18.0) == "cruiser"
		and DEATH.atlas_band(30.0) == "capital", "effect-only pictures keep the length cutoffs")
	fx.release()
	world.queue_free()
	await process_frame


func _shell_flash_px(fx: FX) -> float:
	for entry in fx.dstate["hit_log"]:
		if entry["what"] == "flash" and entry["fam"] == "shell":
			return float(entry["px"])
	return 0.0


# 3 and 4: lives and directions of one hit's matter
func _matter(wid: String, log: Array, fx, t0: float) -> void:
	var bad_dir := 0
	var flash_long := 0
	var spark_long := 0
	var longest := {}
	for e in log:
		var what: String = e["what"]
		var life: float = float(e["life"])
		longest[what] = maxf(float(longest.get(what, 0.0)), life)
		if what == "flash" and life > WEAP.FLAME_CAP:
			flash_long += 1
		if what == "spark" and (life < WEAP.SPARK_LIFE.x or life > WEAP.SPARK_LIFE.y):
			spark_long += 1
		if what in ["spark", "debris", "gas", "ember", "drop"]:
			var v: Vector3 = e["v"]
			var n: Vector3 = e["n"]
			if v.length() > 1e-4 and v.normalized().dot(n.normalized()) <= 0.0:
				bad_dir += 1
	_check(not log.is_empty(), "%s: the hit made its recipe" % wid)
	_check(flash_long == 0, "%s: no flash outlives the 0.70 s flame cap" % wid)
	_check(spark_long == 0, "%s: cooling sparks stay within their own lifetime, separate from flame" % wid)
	_check(bad_dir == 0, "%s: everything thrown leaves the plate outward (%d inward)" % [wid, bad_dir])
	print("  %s lives: %s" % [wid, str(longest)])


# 2. a recipe per family, and thrown matter that lingers
func _recipes(seen: Dictionary) -> void:
	var kinds := {}
	for wid in seen:
		var k := {}
		var life := {}
		for e in seen[wid]:
			k[e["what"]] = int(k.get(e["what"], 0)) + 1
			life[e["what"]] = maxf(float(life.get(e["what"], 0.0)), float(e["life"]))
		kinds[wid] = [k, life]
	var sh: Dictionary = kinds.get("hbattery", [{}, {}])[0]
	var en: Dictionary = kinds.get("turret", [{}, {}])[0]
	var la: Dictionary = kinds.get("lance", [{}, {}])[0]
	var to: Dictionary = kinds.get("torp", [{}, {}])[0]
	var io: Dictionary = kinds.get("ion", [{}, {}])[0]
	_check(int(sh.get("debris", 0)) > 0 and int(sh.get("spark", 0)) >= 8, "shell: a spark cone and torn chips")
	_check(int(en.get("debris", 0)) == 0 and int(en.get("spark", 0)) > 0, "energy (las): a splash of drops, no torn plate")
	_check(int(la.get("heat", 0)) >= 4, "lance: the burn crawls (%d glowing points along its line)" % int(la.get("heat", 0)))
	var gas_count: int = to.get("gas", 0)
	var compact: bool = LAYERS.on("impact")
	_check(gas_count == 1 and int(to.get("debris", 0)) >= 6, "torpedo: one gas card and thrown debris at max quality")
	_check(int(io.get("spark", 0)) == 0, "ion: a lance burn with arcs and no molten spray")
	var to_life: Dictionary = kinds.get("torp", [{}, {}])[1]
	var gas_life: float = to_life.get("gas", 0.0)
	var gas_ok := gas_life > WEAP.FLAME_CAP and is_equal_approx(gas_life, 1.65 if compact else 2.30)
	_check(float(to_life.get("debris", 0.0)) > 1.0 and gas_ok and float(to_life.get("heat", 0.0)) >= 3.0,
		"torpedo: debris, gas and the wound's glow outlive the flame (%s)" % str(to_life))
	# the shell's sparks skip up off the plate in a cone; the energy splash skates along it
	var up_shell := _mean_up(seen.get("hbattery", []))
	var up_las := _mean_up(seen.get("turret", []))
	_check(up_las < 0.45 and up_shell > up_las + 0.15, "shell sparks skip off the plate (mean outward share %.2f), the energy splash runs along it (%.2f)" % [up_shell, up_las])


func _torpedo_gas_check() -> void:
	var compact := LAYERS.on("impact")
	for quality in ["low", "high", "max"]:
		var wf := _world(false, quality)
		var world: Node3D = wf[0]
		var fx: FX = wf[1]
		_ship(world, fx, "T", "Cruiser", 1.0, Vector3.ZERO, "meridian")
		fx.dstate["hit_logging"] = true
		WEAP._impact(fx, "torp", 3, fx.ship("T"), {"p": Vector3(0, 1.5, 0), "n": Vector3.UP},
			fx.now + 0.05, Color.WHITE, Vector3.DOWN, {"hull": 9.0}, 1.0, 0.0)
		await _advance(fx, 0.25)
		var gas := world.find_children("*", "MeshInstance3D", true, false).filter(func(n: MeshInstance3D) -> bool:
			return n.visible and n.get_meta("fx_picture_kind", "") == "gas")
		var notes: Array = fx.dstate.get("hit_log", []).filter(func(e: Dictionary) -> bool:
			return e["what"] == "gas" and e["fam"] == "torp")
		var low: bool = quality == "low"
		# The optional impact layer skips its smoke card on low. The default uses three unheated shared puffs.
		var expected := (0 if compact else 3) if low else 1
		var life := 1.65 if compact else 2.30
		var label := "%s torpedo gas" % quality
		_check(gas.size() == expected and notes.size() == gas.size(),
			"%s: %d cards, %d notes, expected %d each" % [label, gas.size(), notes.size(), expected])
		for card in gas:
			var mat := card.material_override as ShaderMaterial
			_check(mat != null and is_equal_approx(float(mat.get_shader_parameter("life_s")), life)
				and mat.get_shader_parameter("heated_sheath") == not low,
				"%s: card uses %.2f s and the expected heat mode" % [label, life])
		_check(notes.all(func(e: Dictionary) -> bool: return is_equal_approx(float(e["life"]), life)),
			"%s: every note matches the card lifetime" % label)
		fx.release()
		world.queue_free()
		await process_frame


func _mean_up(log: Array) -> float:
	var sum := 0.0
	var n := 0
	for e in log:
		if e["what"] == "spark" and (e["v"] as Vector3).length() > 1e-4:
			sum += (e["v"] as Vector3).normalized().dot((e["n"] as Vector3).normalized())
			n += 1
	return sum / maxf(1.0, float(n))


# 7. a lance kill tears on the beam's line (issue 4382: torn teeth and a small kink, never razor flat)
func _lance_kill() -> void:
	var wf: Array = _world(false)
	var world: Node3D = wf[0]
	var fx = wf[1]
	_ship(world, fx, "T", "Cruiser", 0.4, Vector3.ZERO, "sunward")
	var s = fx.ship("T")
	if not s.death_big:
		_check(false, "the lance kill check needs a big hull")
		return
	# the ship's own first cut is still on its worker (or not yet collected) when the lance kills it, as in a battle
	DEATH.precompute(fx, s)
	await _advance(fx, 0.1)
	var lp: Vector3 = s.hull.c + Vector3(s.hull.L * 0.2, 0.0, s.hull.W * 0.5)
	s.set_meta("last_hit", [lp, Vector3(0, 0, -1), fx.now])
	fx.death("T", "cut")
	var job: Dictionary = s.get_meta("cut_job", {})
	var plan: Dictionary = job.get("plan", {})
	_check(not plan.is_empty() and s.has_meta("lance_line"), "a lance kill re-plans its cut on the beam's line")
	if not plan.is_empty():
		var b: Dictionary = plan["breaks"][0]
		for other: Dictionary in plan["breaks"]:   # a big hull can carry a second joint as well (issue 4382)
			if absf((other["at"] as Vector3).x - lp.x) < absf((b["at"] as Vector3).x - lp.x): b = other
		var teeth := float(b["waves"][0][2]) if not (b["waves"] as Array).is_empty() else 0.0
		_check(absf(float(b["k"])) <= 0.22 and absf(teeth / s.hull.L - 0.020) < 0.001, "the lance cut has torn teeth and only a small kink (k=%.3f teeth=%.3f of the length)" % [float(b["k"]), teeth / s.hull.L])
		_check(not (plan["bite"] as Dictionary).is_empty() and int(plan["n_frag"]) >= 4, "the lance kill keeps the bite and its fragments (n_frag=%d)" % int(plan["n_frag"]))
		_check(absf((b["at"] as Vector3).x - lp.x) < s.hull.L * 0.06, "the lance cut lies on the beam's point (%.2f from it)" % absf((b["at"] as Vector3).x - lp.x))
		# the beam runs straight across, so the cut is square to the hull and its kink lies along the beam
		_check((b["n"] as Vector3).is_equal_approx(Vector3.RIGHT) and absf((b["n"] as Vector3).dot(b["side"])) < 1e-4,
			"the lance cut lies along the beam and is not pitched (%s)" % str(b["n"]))
	await _advance(fx, 5.0)
	_check(fx.dstate.has("wrecks") and not (fx.dstate["wrecks"] as Array).is_empty(), "the lance kill breaks up")
	fx.release()
	world.queue_free()
	await process_frame


# 9. a gun hit that would need counting is drawn soft; deaths keep the budget
func _yield_check() -> void:
	var wf: Array = _world(false)
	var world: Node3D = wf[0]
	var fx = wf[1]
	await _advance(fx, 0.2)
	var T: float = fx.now
	fx.flash_ok(T)
	var big: float = 200.0   # px: over the limit on its own
	var hit_ok: bool = fx.flash_at(Vector3.ZERO, T + 0.3, 0.0, big, 0.16, true)
	var hit2_ok: bool = fx.flash_at(Vector3.ZERO, T + 0.5, 0.0, big, 0.16, true)
	var core_ok: bool = fx.flash_at(Vector3.ZERO, T + 0.62, 0.0, big, 0.16)
	var routine_ok: bool = fx.flash_at(Vector3.ZERO, T + 0.8, 0.0, big, 0.16)
	var hero_ok: bool = fx.flash_at(Vector3.ZERO, T + 0.8, 0.0, big, 0.16, false, true)
	_check(not hit_ok and not hit2_ok, "gun hit flashes that would need counting are drawn soft")
	_check(core_ok and not routine_ok and hero_ok, "only a hero beat can spend the third slot in the second")
	var small_ok: bool = fx.flash_at(Vector3(40, 0, 0), T + 0.9, 0.0, 40.0, 0.16, true)
	_check(small_ok, "a gun hit under the limit stays bright")
	var worst := 0
	for a in fx.flash_log:
		var n := 0
		for b in fx.flash_log:
			if float(b) > float(a) - 1.0 and float(b) <= float(a):
				n += 1
		worst = maxi(worst, n)
	_check(worst <= 3, "still never more than three counted flashes in a second")
	# opus_check_524b: soft flashes are bounded too. In one field, the flashes of the last second (counted and soft) fill
	# the cap, so the next yielded gun flash is told to draw no peak (fx.flash_lift); a second later the field is free again.
	var T2: float = T + 3.0
	var lifts: Array = []
	for i in 6:
		fx.flash_at(Vector3.ZERO, T2 + 0.1 * i, 0.0, big, 0.16, true)
		lifts.append(fx.flash_lift)
	_check(not lifts[0] and not lifts[1] and not lifts[2], "the first three soft gun flashes in a field keep their soft rise")
	_check(lifts[3] and lifts[4] and lifts[5], "the fourth and later in the same second lose their peak (a slow, dim lift)")
	fx.flash_at(Vector3.ZERO, T2 + 1.7, 0.0, big, 0.16, true)
	_check(not fx.flash_lift, "a second later the field takes soft flashes again")
	fx.release()
	world.queue_free()
	await process_frame


# 10. a torpedo on a shield draws and books at its row (110 px times the gun and the target), not half again bigger
func _shield_torp_check() -> void:
	var wf: Array = _world(false)
	var world: Node3D = wf[0]
	var fx = wf[1]
	_ship(world, fx, "A", "Cruiser", 1.0, Vector3(0, 0, 30), "sunward")
	_ship(world, fx, "T", "Cruiser", 1.0, Vector3(0, 0, -30), "meridian")
	await _advance(fx, 0.8)
	var Tg = fx.ship("T")
	_check(Tg.shielded and Tg._shield_mat != null, "the Hegemony box ship has its shield up")
	fx.dstate["hit_logging"] = true
	fx.dstate["hit_log"] = []
	var n0: int = fx.flash_area_log.size()
	fx.volley("A", "torp", "T", {"weapon_id": "torp", "shots": [true], "hits": [{"shield": 8, "hull": 0, "section": "mid", "crit": false}]})
	var torp_arc := await _arc_lit(fx, 2.5, "torp")
	var drawn_lit: float = torp_arc["lit"]
	var row_px := 0.0
	for e in fx.dstate["hit_log"]:
		if e["what"] == "flash" and e["fam"] == "shield":
			row_px = float(e["px"])
	var booked := 0.0
	for r in fx.flash_area_log.slice(n0):
		booked = maxf(booked, float(r[3]))
	print("  shield torpedo: row %.0f px, booked %.0f px, limit disc %.0f px" % [row_px, booked, 2.0 * sqrt(fx.flash_limit_px2() / PI)])
	_check(row_px > 0.0 and booked > 0.0 and booked <= row_px * 1.05 + 1.0, "a torpedo on a shield books at its row's size, not bigger")
	if LAYERS.on("shield"):
		# Codex on PR 2461: the drawn arc's lit tree (its quad on screen, times the bake's measured lit share) stays inside
		# the booked disc, so nothing lit reaches past the booking
		print("  shield torpedo arc: drawn lit %.0f px, booked %.0f px" % [drawn_lit, booked])
		var torp_res := _arc_booking(fx, n0, torp_arc)
		_check(drawn_lit > 0.0 and drawn_lit <= booked and drawn_lit <= torp_res, "shield layer: the drawn arc's lit tree fits inside its booking")
	if LAYERS.on("shield"):
		# issue 2436 (Astra on PR 2472, Codex on PR 2461): the same torpedo, a heavy shield hit (30 shield, the shared HEAVY
		# tier) at the same camera, books and draws a bigger arc than the solid one above
		await _advance(fx, 1.5)
		var n1: int = fx.flash_area_log.size()
		fx.volley("A", "torp", "T", {"weapon_id": "torp", "shots": [true], "hits": [{"shield": 30, "hull": 0, "section": "mid", "crit": false}]})
		await _advance(fx, 2.5)
		var heavy := 0.0
		for r in fx.flash_area_log.slice(n1):
			heavy = maxf(heavy, float(r[3]))
		print("  shield torpedo severities: solid booked %.0f px, heavy booked %.0f px" % [booked, heavy])
		_check(heavy > booked * 1.05, "shield layer: a heavy hit from the same torpedo books a bigger arc than a solid one")
		# Codex on PR 2461: a shell arc (a battery round) also draws inside its own booking
		await _advance(fx, 1.5)
		var n2: int = fx.flash_area_log.size()
		fx.volley("A", "battery", "T", {"weapon_id": "battery", "shots": [true], "hits": [{"shield": 6, "hull": 0, "section": "mid", "crit": false}]})
		var shell_arc := await _arc_lit(fx, 1.5, "shell")
		var shell_res := _arc_booking(fx, n2, shell_arc)
		print("  shield shell arc: drawn lit %.0f px, its booking %.0f px" % [float(shell_arc["lit"]), shell_res])
		_check(float(shell_arc["lit"]) > 0.0 and shell_res > 0.0 and float(shell_arc["lit"]) <= shell_res,
			"shield layer: the shell arc's own flash booking covers its drawn lit tree")
	fx.release()
	world.queue_free()
	await process_frame


# issue 2436: step the effect clock and return the widest lit width (pixels at the flash counter's camera) any shield arc
# picture of this piece (torp, shell or gauss) draws: its quad (the larger of its world size and its pixel floor, grown
# 1.45 by the weapon shader) times the bake's measured lit share (shield.gd "lit")
func _arc_lit(fx, seconds: float, piece: String) -> Dictionary:
	var SHIELD = load("res://fx/layers/shield.gd")
	var spec: Dictionary = {"torp": SHIELD.TORP, "shell": SHIELD.SHELL, "gauss": SHIELD.GAUSS}[piece]
	var widest := 0.0
	var at := {"lit": 0.0, "born": -1.0, "x": 0.0, "y": 0.0}
	var end: float = fx.now + seconds
	while fx.now < end:
		fx.step(1.0 / 60.0)
		await process_frame
		for mi in fx.find_children("fx_weapon_" + String(spec["kind"]) + "*", "MeshInstance3D", true, false):
			if not mi.visible or mi.material_override == null:
				continue
			var m: ShaderMaterial = mi.material_override
			var born := float(m.get_shader_parameter("born"))
			if fx.now < born or fx.now > born + float(m.get_shader_parameter("lifetime")):
				continue
			var quad: PackedFloat64Array = fx._flash_disc(mi.global_position, float(m.get_shader_parameter("extent")) / float(fx.unit),
				float(m.get_shader_parameter("min_pixels")))
			if quad.size() == 3 and quad[2] * SHIELD.QUAD_GROW * float(spec["lit"]) > widest:
				widest = quad[2] * SHIELD.QUAD_GROW * float(spec["lit"])
				at = {"lit": widest, "born": born, "x": quad[0], "y": quad[1]}
	return at


# Artoo on PR 2461: the flash counter's own reservation for that arc picture (same start, same screen centre), so a
# missing or smaller booking fails; 0 when the counter holds none
func _arc_booking(fx, from: int, arc: Dictionary) -> float:
	var d := 0.0
	for r in fx.flash_area_log.slice(from):
		if absf(float(r[0]) - float(arc["born"])) < 0.002 and Vector2(float(r[1]) - float(arc["x"]), float(r[2]) - float(arc["y"])).length() < 2.0:
			d = maxf(d, float(r[3]))
	return d


# issue 2436 run 2: the impact layer throws its baked chunk spray only when it does not keep today's hull fragments
# (fx/layers/impact.gd KEEP_HULL_FRAGMENTS); with them kept, today's fragment rules apply with the layer on too.
func _lw_debris() -> bool:
	return LAYERS.on("impact") and not bool(load("res://fx/layers/impact.gd").KEEP_HULL_FRAGMENTS)
