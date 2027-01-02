extends SceneTree
# Issue 5388 (Wave A Weapon FX Slice F8):
#   1. GUN_CHARGE pre-fire bore glow across all 5 non-gauss factions (0 ms added turn time,
#      skipped on Low, Reduce Flashing 0.45 cap, <= 1 charge light per mount, class-3 corridor
#      distortion once per volley, 0 new rng draws vs VS_LAYER_SPLIT=off).
#   2. Astra #06 plasma shimmer dot cleanup (clipped laser_wake + compact _sprite_bolt + RNG parity)
#      and Acid Thorn miss attached moving light up to cutoff t1 (0 static midpoint light, 0 new rng).
#   3. Weight 3+ heavy lance wind-up 0.25 s -> 0.40 s aligned with lance_charge audio, leaving
#      weight 1-2 ships, point shots, needle, nlance, rules and dice order unchanged.
#   4. godot/bench/look_moments.json contains valid F8 capture rows.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const THORN := preload("res://fx/fx_acid_thorn.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const SH := preload("res://fx/fx_shaders.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const SFX := preload("res://audio/sfx.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const DT := 1.0 / 60.0
const SOFT := 0.45

# [faction, kind, wid, expected_look, expected_lead, is_class3]
const CHARGE_GUNS := [
	["sunward", "battery", "hbattery", "macro", 0.15, true],
	["sunward", "battery", "battery", "macro", 0.15, false],
	["meridian", "battery", "hturbo", "plasma", 0.10, true],
	["meridian", "battery", "laser", "plasma_cannon", 0.05, false],
	["hullbreakers", "battery", "turret", "junk", 0.08, false],
	["hullbreakers", "battery", "scatter", "scatter", 0.08, false],
	["glasswrights", "battery", "shard", "prism", 0.07, false],
	["chorus", "bio", "bioplasma", "spine", 0.30, false],
]

const EXCLUDED_GUNS := [
	["sunward", "battery", "autocannon", "las"],
	["hullbreakers", "battery", "autocannon", "auto"],
	["eclipse", "gauss", "gauss", "gauss"],
]

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "weapon_fx_f8_check", 120.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)


func _stage(quality := "max", calm := false, reduce_motion := false, seed_val := 5388) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 120, 96), Vector3.ZERO)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.defer_initial_cuts = true
	fx.setup({
		"camera": cam,
		"quality": quality,
		"reduce_flashing": calm,
		"reduce_motion": reduce_motion,
		"director": false,
		"seed": seed_val,
	})
	fx.now = 2.0
	return {"world": world, "cam": cam, "fx": fx}


func _close(st: Dictionary) -> void:
	var fx: FX = st["fx"]
	fx.release(true)
	(st["world"] as Node3D).queue_free()
	await process_frame


func _add_ship(st: Dictionary, id: String, faction: String, at: Vector3, size := 0.95,
		cls := "Battleship", sockets: Array = [], turret_sockets: Array = [], shielded := false):
	var world: Node3D = st["world"]
	var fx: FX = st["fx"]
	var body := Node3D.new()
	body.name = id
	body.position = at
	world.add_child(body)
	var pivot := Node3D.new()
	pivot.name = "hull_pivot"
	body.add_child(pivot)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 3.6, 5.2)
	box.subdivide_width = 5
	box.subdivide_depth = 3
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mi.mesh = am
	pivot.add_child(mi)
	for s: Dictionary in sockets:
		var sock := Node3D.new()
		sock.name = str(s["name"])
		sock.position = s.get("pos", Vector3(9.0, 0.8, 0.0))
		sock.rotation.y = float(s.get("rot_y", -PI * 0.5))
		pivot.add_child(sock)
	if not turret_sockets.is_empty():
		var tur := Node3D.new()
		tur.name = "turret_0"
		tur.position = Vector3(3.0, 2.2, 0.0)
		tur.rotation.y = -PI * 0.5
		pivot.add_child(tur)
		for ts: Dictionary in turret_sockets:
			var tsock := Node3D.new()
			tsock.name = str(ts["name"])
			tsock.position = ts.get("pos", Vector3(0.0, 0.3, -2.5))
			tur.add_child(tsock)
	fx.add_ship(id, body, {
		"faction": faction,
		"cls": cls,
		"size": size,
		"meshes": [mi],
		"shielded": shielded,
	})
	return fx.ship(id)


func _charge_lights(fx: FX) -> Array:
	var out: Array = []
	for e: Array in fx._lev:
		if int(e[5]) == 2 and is_equal_approx(float(e[3]), WEAP.GUN_CHARGE_LIGHT_PEAK) \
				and is_equal_approx(float(e[6]), WEAP.GUN_CHARGE_LIGHT_REACH):
			out.append(e)
	return out


func _attached_heats(ship) -> Array:
	var out: Array = []
	if ship == null or not is_instance_valid(ship._dmg_root):
		return out
	for child in ship._dmg_root.get_children():
		if child is MeshInstance3D and str(child.get_meta("lw_kind", "")) == "lw_muzzle_heat":
			out.append(child)
	return out


func _corridor_rows(fx: FX) -> Array:
	var out: Array = []
	var pool: POOLS.Pool = fx.pools.get("dst")
	if pool == null:
		return out
	for i in pool.n_pending:
		var s: int = i * pool.vpp * POOLS.STRIDE
		if is_equal_approx(pool.pending[s + 18], float(SH.DISTORT_BEAM)):
			out.append(pool.pending.slice(s, s + POOLS.STRIDE))
	return out


func _pool_spr_kind(fx: FX, kind: int) -> int:
	var count := 0
	for key in ["spr", "smk"]:
		var pool: POOLS.Pool = fx.pools.get(key)
		if pool == null:
			continue
		for i in pool.n_pending:
			var s: int = i * pool.vpp * POOLS.STRIDE
			if is_equal_approx(pool.pending[s + 18], float(kind)):
				count += 1
	return count


func _lit_energy(fx: FX) -> float:
	var total := 0.0
	for l: OmniLight3D in fx._lpool:
		if l.visible:
			total += l.light_energy / FX.LIGHT_K
	return total


func _set_layers(val: String) -> void:
	OS.set_environment("VS_LAYER_SPLIT", val)
	LAYERS.reset()


func _test_gun_charge_matrix() -> void:
	print("-- Test 1: GUN_CHARGE pre-fire bore glow, RNG/timing parity, dedup, corridors, comfort")
	for row: Array in CHARGE_GUNS:
		var fac: String = row[0]
		var kind: String = row[1]
		var wid: String = row[2]
		var expect_lk: String = row[3]
		var expect_lead: float = float(row[4])
		var is_c3: bool = bool(row[5])
		var tag := "%s/%s(%s)" % [fac, wid, expect_lk]
		_check(WEAP.look_of(kind, wid, fac) == expect_lk, tag + " resolves expected look")

		# Direct zero-RNG unit proof for _gun_charge and _heavy_corridor across Low/High/Max and Reduce Flashing.
		_set_layers("")
		for q_rng: String in ["low", "high", "max"]:
			var st_r := _stage(q_rng, false, false, 5388)
			var ship_r = _add_ship(st_r, "A", fac, Vector3(-35, 0, 0), 0.95, "Battleship", [{"name": "hp_w0_%s_F_0" % wid}])
			var fx_r: FX = st_r["fx"]
			var keep_a: int = fx_r.rng.state
			WEAP._gun_charge(fx_r, expect_lk, Vector3(-26, 0.8, 0), Vector3(-26, 0.8, 0), Vector3(60, 0, 0),
				Vector3.RIGHT, fx_r.now + 0.35, fx_r.now, Color.ORANGE, 1.0, ship_r, true)
			_check(fx_r.rng.state == keep_a, "%s [%s]: _gun_charge (attached) draws 0 from fx.rng" % [tag, q_rng])
			WEAP._gun_charge(fx_r, expect_lk, Vector3(-26, 0.8, 0), Vector3(-26, 0.8, 0), Vector3(60, 0, 0),
				Vector3.RIGHT, fx_r.now + 0.35, fx_r.now, Color.ORANGE, 1.0, null, true)
			_check(fx_r.rng.state == keep_a, "%s [%s]: _gun_charge (unattached) draws 0 from fx.rng" % [tag, q_rng])
			WEAP._heavy_corridor(fx_r, expect_lk, wid, 3 if is_c3 else 2, Vector3(-26, 0.8, 0), Vector3(35, 0, 0),
				fx_r.now + 0.35, 1.0)
			_check(fx_r.rng.state == keep_a, "%s [%s]: _heavy_corridor draws 0 from fx.rng" % [tag, q_rng])
			await _close(st_r)

		# Timing parity across Low / High / Max vs VS_LAYER_SPLIT=off (0 ms added turn time).
		for q: String in ["low", "high", "max"]:
			_set_layers("off")
			var st_off := _stage(q, false, false, 5388)
			var sock_name := "hp_w0_%s_F_0" % wid
			_add_ship(st_off, "A", fac, Vector3(-35, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
			_add_ship(st_off, "T", "sunward", Vector3(35, 0, 0), 0.95, "Battleship")
			var fx_off: FX = st_off["fx"]
			var r_off := fx_off.volley("A", kind, "T", {"weapon_id": wid, "slot": 0, "shots": [true],
				"hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
			await _close(st_off)

			_set_layers("")
			var st_on := _stage(q, false, false, 5388)
			var ship_a = _add_ship(st_on, "A", fac, Vector3(-35, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
			_add_ship(st_on, "T", "sunward", Vector3(35, 0, 0), 0.95, "Battleship")
			var fx_on: FX = st_on["fx"]
			var t0: float = fx_on.now
			var r_on := fx_on.volley("A", kind, "T", {"weapon_id": wid, "slot": 0, "shots": [true],
				"hits": [{"shield": 0, "hull": 10, "section": "mid"}]})

			_check(is_equal_approx(float(r_on.fires[0]), float(r_off.fires[0]))
				and is_equal_approx(float(r_on.impacts[0]), float(r_off.impacts[0]))
				and is_equal_approx(float(r_on.done), float(r_off.done)),
				"%s [%s]: 0 ms added turn time (fires/impacts/done)" % [tag, q])

			var lights := _charge_lights(fx_on)
			var corridors := _corridor_rows(fx_on)
			if q == "low":
				_check(lights.is_empty(), "%s [low]: skips GUN_CHARGE light" % tag)
				_check(corridors.is_empty(), "%s [low]: skips class-3 corridor lens" % tag)
				if expect_lk == "macro":
					_check(_pool_spr_kind(fx_on, 18) == 1,
						"%s [low]: preserves fixed-macro kind-18 ignition glint while GUN_CHARGE skips" % tag)
				if expect_lk == "spine":
					_check(_pool_spr_kind(fx_on, 22) == 1,
						"%s [low]: preserves spine kind-22 charge sprite while GUN_CHARGE skips" % tag)
				fx_on.now = t0 + float(r_on.fires[0]) - 0.01
				fx_on.step(0.0)
				_check(_attached_heats(ship_a).is_empty(), "%s [low]: skips GUN_CHARGE card" % tag)
			else:
				var fire_at: float = t0 + float(r_on.fires[0])
				var dur: float = minf(expect_lead, float(r_on.fires[0]))
				var start: float = fire_at - dur
				_check(lights.size() == 1, "%s [%s]: books 1 GUN_CHARGE shape-2 light (got %d)" % [tag, q, lights.size()])
				if lights.size() == 1:
					_check(absf(float(lights[0][1]) - start) < 0.002
						and absf((float(lights[0][1]) + float(lights[0][2])) - fire_at) < 0.005,
						"%s [%s]: charge light ends on fire_at (%.3f + %.3f vs %.3f)" % [
							tag, q, float(lights[0][1]), float(lights[0][2]), fire_at])
				var want_corr := 1 if (is_c3 and q == "max") else 0
				_check(corridors.size() == want_corr, "%s [%s]: corridor lens count %d (want %d)" % [tag, q, corridors.size(), want_corr])
				if want_corr == 1 and corridors.size() == 1:
					var c_row: PackedFloat32Array = corridors[0]
					_check(is_equal_approx(float(c_row[7]), fire_at) and is_equal_approx(float(c_row[11]), WEAP.CORRIDOR_LIFE),
						"%s [%s]: corridor lens starts at fire_at for 0.35 s" % [tag, q])
				if expect_lk == "macro":
					_check(_pool_spr_kind(fx_on, 18) == 0, "%s [%s]: retires fixed-macro kind-18 glint sprite" % [tag, q])
				if expect_lk == "spine":
					_check(_pool_spr_kind(fx_on, 22) == 0, "%s [%s]: retires spine kind-22 code sprite" % [tag, q])

				# Step to mid-charge (during fire_brace lean) and verify attached bore glow tracks live barrel.
				var sock := ship_a.hull_pivot.get_node(sock_name) as Node3D
				var mid_t: float = start + dur * 0.5
				while fx_on.now + DT < mid_t:
					fx_on.step(DT)
				fx_on.step(maxf(0.0, mid_t - fx_on.now))
				var heats := _attached_heats(ship_a)
				var live_heats := heats.filter(func(n: MeshInstance3D): return n.visible)
				_check(live_heats.size() == 1, "%s [%s]: 1 attached lw_muzzle_heat visible mid-charge (got %d)" % [tag, q, live_heats.size()])
				if live_heats.size() == 1:
					var mi: MeshInstance3D = live_heats[0]
					var mat := mi.material_override as ShaderMaterial
					var born := float(mat.get_shader_parameter("born"))
					var life := float(mat.get_shader_parameter("lifetime"))
					_check(born >= t0 - 0.001 and absf((born + life) - fire_at) < 0.005,
						"%s [%s]: bore glow ends within 5 ms of fire_at (%.3f + %.3f vs %.3f)" % [tag, q, born, life, fire_at])
					var dist_mid := mi.global_position.distance_to(sock.global_position)
					_check(dist_mid <= 0.05, "%s [%s]: bore glow tracks live socket during lean (dist=%.4f)" % [tag, q, dist_mid])
					# Step to fire_at and verify still seated on booked muzzle.
					while fx_on.now + DT < fire_at:
						fx_on.step(DT)
					fx_on.step(maxf(0.0, fire_at - fx_on.now))
					var dist_fire := mi.global_position.distance_to(r_on.muzzles[0].p)
					_check(dist_fire <= 0.05, "%s [%s]: bore glow meets booked muzzle at fire_at (dist=%.4f)" % [tag, q, dist_fire])
			await _close(st_on)

	# Excluded guns: las, auto, gauss do not emit GUN_CHARGE light/card.
	_set_layers("")
	for ex: Array in EXCLUDED_GUNS:
		var st := _stage("max", false, false, 5388)
		var sock_name := "hp_w0_%s_F_0" % ex[2]
		var ship_a = _add_ship(st, "A", ex[0], Vector3(-35, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
		_add_ship(st, "T", "sunward", Vector3(35, 0, 0), 0.95, "Battleship")
		var fx: FX = st["fx"]
		var r := fx.volley("A", ex[1], "T", {"weapon_id": ex[2], "slot": 0, "shots": [true],
			"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
		_check(_charge_lights(fx).is_empty(), "excluded %s/%s(%s): zero GUN_CHARGE light" % [ex[0], ex[2], ex[3]])
		_check(_corridor_rows(fx).is_empty(), "excluded %s/%s(%s): zero corridor lens" % [ex[0], ex[2], ex[3]])
		fx.now += maxf(float(r.fires[0]) - 0.01, 0.0)
		fx.step(0.0)
		_check(_attached_heats(ship_a).is_empty(), "excluded %s/%s(%s): zero GUN_CHARGE attached card" % [ex[0], ex[2], ex[3]])
		await _close(st)

	# Deduplication: 5-shot hbattery on 1 socket -> 1 light + 1 card + 1 corridor;
	# 4-shot hbattery on 2 fixed sockets -> 2 lights + 2 cards + 1 corridor;
	# 2-shot hbattery on 1 twin-barrel turret -> 1 light + 2 barrel cards + 1 corridor.
	var st1 := _stage("max", false, false, 5388)
	var s1 = _add_ship(st1, "A", "sunward", Vector3(-35, 0, 0), 0.95, "Battleship", [
		{"name": "hp_w0_hbattery_F_0", "pos": Vector3(9.0, 0.8, 0.0)}])
	_add_ship(st1, "T", "eclipse", Vector3(35, 0, 0), 0.95, "Battleship")
	var fx1: FX = st1["fx"]
	var r1 := fx1.volley("A", "battery", "T", {"weapon_id": "hbattery", "slot": 0, "shots": [true, false, true, false, true],
		"hits": [{"shield": 0, "hull": 8, "section": "mid"}, {"shield": 0, "hull": 8, "section": "mid"}, {"shield": 0, "hull": 8, "section": "mid"}]})
	_check(_charge_lights(fx1).size() == 1, "5-shot hbattery on 1 socket: exactly 1 charge light (got %d)" % _charge_lights(fx1).size())
	_check(_corridor_rows(fx1).size() == 1, "5-shot hbattery: exactly 1 corridor lens per volley (got %d)" % _corridor_rows(fx1).size())
	fx1.now += float(r1.fires[0]) - 0.02
	fx1.step(0.0)
	_check(_attached_heats(s1).filter(func(n): return n.visible).size() == 1, "5-shot hbattery on 1 socket: 1 bore glow card")
	await _close(st1)

	var st2 := _stage("max", false, false, 5388)
	var s2 = _add_ship(st2, "A", "sunward", Vector3(-35, 0, 0), 0.95, "Battleship", [
		{"name": "hp_w0_hbattery_F_0", "pos": Vector3(9.0, 0.8, -1.6)},
		{"name": "hp_w0_hbattery_F_1", "pos": Vector3(9.0, 0.8, 1.6)}])
	_add_ship(st2, "T", "eclipse", Vector3(35, 0, 0), 0.95, "Battleship")
	var fx2: FX = st2["fx"]
	var r2 := fx2.volley("A", "battery", "T", {"weapon_id": "hbattery", "slot": 0, "shots": [true, true, true, true],
		"hits": [{"shield": 0, "hull": 8, "section": "mid"}, {"shield": 0, "hull": 8, "section": "mid"},
			{"shield": 0, "hull": 8, "section": "mid"}, {"shield": 0, "hull": 8, "section": "mid"}]})
	_check(_charge_lights(fx2).size() == 2, "4-shot hbattery on 2 sockets: 2 charge lights (got %d)" % _charge_lights(fx2).size())
	_check(_corridor_rows(fx2).size() == 1, "4-shot hbattery on 2 sockets: still 1 corridor lens")
	fx2.now += float(r2.fires[0]) - 0.02
	fx2.step(0.0)
	var vis2 := _attached_heats(s2).filter(func(n): return n.visible).size()
	_check(vis2 >= 1 and _attached_heats(s2).size() <= 2, "4-shot hbattery on 2 sockets: <= 2 bore cards (vis=%d)" % vis2)
	await _close(st2)

	var st_tur := _stage("max", false, false, 5388)
	var s_tur = _add_ship(st_tur, "A", "sunward", Vector3(-35, 0, 0), 0.95, "Battleship", [], [
		{"name": "hp_w0_hbattery_T_0", "pos": Vector3(-0.6, 0.3, -2.5)},
		{"name": "hp_w0_hbattery_T_1", "pos": Vector3(0.6, 0.3, -2.5)}])
	_add_ship(st_tur, "T", "eclipse", Vector3(35, 0, 0), 0.95, "Battleship")
	var fx_tur: FX = st_tur["fx"]
	var r_tur := fx_tur.volley("A", "battery", "T", {"weapon_id": "hbattery", "slot": 0, "shots": [true, true],
		"hits": [{"shield": 0, "hull": 8, "section": "mid"}, {"shield": 0, "hull": 8, "section": "mid"}]})
	_check(int(r_tur.muzzles[0].tur) >= 0, "twin turret fixture uses live turret index")
	_check(_charge_lights(fx_tur).size() == 1, "twin-barrel turret: 1 shared charge light per turret (got %d)" % _charge_lights(fx_tur).size())
	_check(_attached_heats(s_tur).size() <= 2, "twin-barrel turret: bounded barrel cards")
	await _close(st_tur)

	# Reduce Flashing comfort: charge light capped <= 0.45 * 2.4, card intensity halved, 0 flashes, 0 corridors.
	var st_rf := _stage("max", true, false, 5388)
	var s_rf = _add_ship(st_rf, "A", "sunward", Vector3(-35, 0, 0), 0.95, "Battleship", [{"name": "hp_w0_hbattery_F_0"}])
	_add_ship(st_rf, "T", "eclipse", Vector3(35, 0, 0), 0.95, "Battleship")
	var fx_rf: FX = st_rf["fx"]
	var t0_rf: float = fx_rf.now
	var r_rf := fx_rf.volley("A", "battery", "T", {"weapon_id": "hbattery", "slot": 0, "shots": [true],
		"hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	_check(_corridor_rows(fx_rf).is_empty(), "Reduce Flashing: skips class-3 corridor lens")
	var fire_rf: float = t0_rf + float(r_rf.fires[0])
	var peak_drawn := 0.0
	var card_int := -1.0
	while fx_rf.now + DT < fire_rf - 0.002:
		fx_rf.step(DT)
		peak_drawn = maxf(peak_drawn, _lit_energy(fx_rf))
		for mi: MeshInstance3D in _attached_heats(s_rf):
			if mi.visible:
				card_int = float((mi.material_override as ShaderMaterial).get_shader_parameter("intensity"))
	var soft_cap := SOFT * WEAP.GUN_CHARGE_LIGHT_PEAK
	_check(peak_drawn > 0.0 and peak_drawn <= soft_cap * 1.001,
		"Reduce Flashing: charge light drawn energy %.3f within (0, %.3f]" % [peak_drawn, soft_cap])
	_check(card_int > 0.0 and is_equal_approx(card_int, 1.55 * 0.5),
		"Reduce Flashing: bore glow card intensity halved (got %.3f)" % card_int)
	_check(fx_rf.flash_log.is_empty(), "Reduce Flashing: zero flashes booked during bore charge")
	await _close(st_rf)

	# Reduce Motion comfort: skips class-3 corridor lens.
	var st_rm := _stage("max", false, true, 5388)
	_add_ship(st_rm, "A", "sunward", Vector3(-35, 0, 0), 0.95, "Battleship", [{"name": "hp_w0_hbattery_F_0"}])
	_add_ship(st_rm, "T", "eclipse", Vector3(35, 0, 0), 0.95, "Battleship")
	var fx_rm: FX = st_rm["fx"]
	fx_rm.volley("A", "battery", "T", {"weapon_id": "hbattery", "slot": 0, "shots": [true],
		"hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	_check(_corridor_rows(fx_rm).is_empty(), "Reduce Motion: skips class-3 corridor lens")
	await _close(st_rm)


func _test_astra06_plasma() -> void:
	print("-- Test 2: Astra #06 plasma shimmer dot cleanup and wake/RNG parity")
	for wid: String in ["turbo", "hturbo", "laser"]:
		var sock_name := "hp_w0_%s_F_0" % wid
		for q: String in ["low", "high", "max"]:
			# Isolate Astra #06 plasma trail replacement (VS_LAYER_SPLIT=trail vs off) for exact RNG parity.
			_set_layers("off")
			var st_off := _stage(q, false, false, 6060)
			_add_ship(st_off, "A", "meridian", Vector3(-30, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
			_add_ship(st_off, "T", "sunward", Vector3(30, 0, 0), 0.95, "Battleship")
			var fx_off: FX = st_off["fx"]
			fx_off.volley("A", "battery", "T", {"weapon_id": wid, "slot": 0, "shots": [true],
				"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
			var rng_off: int = fx_off.rng.state
			await _close(st_off)

			_set_layers("trail")
			var st_tr := _stage(q, false, false, 6060)
			_add_ship(st_tr, "A", "meridian", Vector3(-30, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
			_add_ship(st_tr, "T", "sunward", Vector3(30, 0, 0), 0.95, "Battleship")
			var fx_tr: FX = st_tr["fx"]
			fx_tr.volley("A", "battery", "T", {"weapon_id": wid, "slot": 0, "shots": [true],
				"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
			_check(fx_tr.rng.state == rng_off, "plasma %s [%s]: exact fx.rng.state parity (trail vs off)" % [wid, q])
			_check(_pool_spr_kind(fx_tr, 18) == 0, "plasma %s [%s]: trail arm emits zero kind-18 dots" % [wid, q])
			await _close(st_tr)

			# Default layers: compare Low vs High/Max bolt tightening, plasma_orb.glb spawn, and clipped wake.
			_set_layers("")
			var st_low_ref := _stage("low", false, false, 6060)
			_add_ship(st_low_ref, "A", "meridian", Vector3(-30, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
			_add_ship(st_low_ref, "T", "sunward", Vector3(30, 0, 0), 0.95, "Battleship")
			var fx_low_ref: FX = st_low_ref["fx"]
			fx_low_ref.volley("A", "battery", "T", {"weapon_id": wid, "slot": 0, "shots": [true],
				"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
			var low_bolt := PackedFloat32Array()
			var p_low: POOLS.Pool = fx_low_ref.pools["spr"]
			for i in p_low.n_pending:
				var s: int = i * p_low.vpp * POOLS.STRIDE
				if is_equal_approx(p_low.pending[s + 18], float(WEAP.BOLT_PLASMA)):
					low_bolt = p_low.pending.slice(s, s + POOLS.STRIDE)
					break
			await _close(st_low_ref)

			var st_on := _stage(q, false, false, 6060)
			_add_ship(st_on, "A", "meridian", Vector3(-30, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
			_add_ship(st_on, "T", "sunward", Vector3(30, 0, 0), 0.95, "Battleship")
			var fx_on: FX = st_on["fx"]
			var t0: float = fx_on.now
			var wpool: POOLS.WakePool = fx_on.pools.get("laser_wake")
			var wakes_before: int = wpool.emitted if wpool != null else 0
			var r_on := fx_on.volley("A", "battery", "T", {"weapon_id": wid, "slot": 0, "shots": [true],
				"hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
			_check(_pool_spr_kind(fx_on, 18) == 0, "plasma %s [%s]: zero lingering kind-18 dots on default layers" % [wid, q])

			var on_bolt := PackedFloat32Array()
			var p_on: POOLS.Pool = fx_on.pools["spr"]
			for i in p_on.n_pending:
				var s: int = i * p_on.vpp * POOLS.STRIDE
				if is_equal_approx(p_on.pending[s + 18], float(WEAP.BOLT_PLASMA)):
					on_bolt = p_on.pending.slice(s, s + POOLS.STRIDE)
					break
			_check(not on_bolt.is_empty(), "plasma %s [%s]: keeps moving BOLT_PLASMA packet for contact tracking" % [wid, q])
			if not on_bolt.is_empty() and not low_bolt.is_empty():
				if q != "low":
					_check(float(on_bolt[16]) < float(low_bolt[16]) and float(on_bolt[15]) < float(low_bolt[15]),
						"plasma %s [%s]: sprite bolt tightened when plasma_orb.glb is active (s=%.2f<%.2f p=%.2f<%.2f)" % [
							wid, q, float(on_bolt[16]), float(low_bolt[16]), float(on_bolt[15]), float(low_bolt[15])])
					var rounds: Array = fx_on.dstate.get("w2_rounds", [])
					_check(rounds.any(func(item: Dictionary): return str(item.get("file", "")) == "plasma_orb.glb"),
						"plasma %s [%s]: spawns authored plasma_orb.glb" % [wid, q])
				else:
					_check(is_equal_approx(float(on_bolt[16]), float(low_bolt[16])),
						"plasma %s [low]: preserves full sprite bolt fallback" % wid)

			if wid in ["turbo", "hturbo"]:
				if q == "low":
					_check(wpool == null, "plasma %s [low]: no optional laser_wake pool" % wid)
				else:
					_check(wpool != null and wpool.emitted == wakes_before + 1,
						"plasma %s [%s]: emits 1 clipped travelling laser_wake" % [wid, q])
					if wpool != null and not wpool.last_packet.is_empty():
						var fire_at: float = t0 + float(r_on.fires[0])
						var ft: float = float(r_on.impacts[0]) - float(r_on.fires[0])
						_check(absf(float(wpool.last_packet[7]) - fire_at) < 0.002
							and absf(float(wpool.last_packet[18]) - ft) < 0.002,
							"plasma %s [%s]: wake matches shot fire and flight clock" % [wid, q])
			await _close(st_on)

	# Full laser_wake ring overflow still preserves exact RNG parity (trail vs off).
	_set_layers("off")
	var st_ov0 := _stage("high", false, false, 6061)
	var fx_ov0: FX = st_ov0["fx"]
	fx_ov0.volley_at(Vector3(-30, 0, 0), "battery", Vector3(30, 0, 0),
		{"weapon_id": "hturbo", "faction": "meridian", "shots": [false]})
	var rng_ov0: int = fx_ov0.rng.state
	await _close(st_ov0)

	_set_layers("trail")
	var st_ov1 := _stage("high", false, false, 6061)
	var fx_ov1: FX = st_ov1["fx"]
	var keep_ov: int = fx_ov1.rng.state
	var pool_ov: POOLS.WakePool = fx_ov1.pools["laser_wake"]
	for i in pool_ov.cap:
		fx_ov1.laser_wake(Vector3.ZERO, Vector3(40, 0, 0), fx_ov1.now + 1.0, 0.5, Color.CYAN, 1.0)
	fx_ov1.rng.state = keep_ov
	var em_before: int = pool_ov.emitted
	fx_ov1.volley_at(Vector3(-30, 0, 0), "battery", Vector3(30, 0, 0),
		{"weapon_id": "hturbo", "faction": "meridian", "shots": [false]})
	_check(pool_ov.emitted == em_before and fx_ov1.rng.state == rng_ov0,
		"plasma hturbo: full laser_wake ring drops cleanly with exact RNG parity")
	await _close(st_ov1)


func _test_astra06_acid_thorn() -> void:
	print("-- Test 3: Astra #06 Acid Thorn miss attached moving light up to cutoff t1")
	_set_layers("")
	var st := _stage("max", false, false, 7070)
	var fx: FX = st["fx"]
	_add_ship(st, "A", "chorus", Vector3(-30, 0, 0), 0.78, "Cruiser")
	_add_ship(st, "T", "meridian", Vector3(30, 0, 0), 0.78, "Cruiser")

	# Direct THORN.shot RNG count: miss must draw 1 fewer than hit (0 extra draws for light_source).
	var t_start: float = fx.now
	var miss_before := RandomNumberGenerator.new()
	miss_before.state = fx.rng.state
	var lev_before: int = fx._lev.size()
	var lsrc_before: int = fx._lsrc.size()
	THORN.shot(fx, Vector3(-20, 0, 0), Vector3.RIGHT, Vector3(20, 0, 0), t_start, 0.0,
		Color(0.6, 0.9, 0.2), 1.0, fx.ship("A"), {"p": Vector3(20, 0, 0), "n": Vector3.LEFT, "miss": true})
	var miss_draws := 0
	while miss_before.state != fx.rng.state and miss_draws < 200:
		miss_before.randf()
		miss_draws += 1
	var thorns: Array = fx.dstate.get("thorn_proj", [])
	_check(thorns.size() == 1, "thorn miss spawns 1 thorn record")
	var miss_t: Dictionary = thorns[0]
	var miss_node := miss_t["node"] as Node3D
	var miss_l: Dictionary = miss_t.get("light", {})
	# THORN.shot: 0 static midpoint lights in _lev for miss flight (muzzle/other calls may add none here).
	var midpoint_lights := fx._lev.slice(lev_before).filter(func(e: Array):
		return int(e[5]) == 1 and is_equal_approx(float(e[3]), 1.4))
	_check(midpoint_lights.is_empty(), "thorn miss books zero static midpoint fx.light events")
	_check(not miss_l.is_empty() and fx._lsrc.size() == lsrc_before + 1
		and miss_l["node"] == miss_node and is_equal_approx(float(miss_l["base"]), 1.4) and bool(miss_l["on"]),
		"thorn miss attaches moving light_source (base=1.4) on thorn node")

	# Step through flight [t0, t1): node moves and light follows attached node.
	var t0_m: float = float(miss_t["t0"])
	var t1_m: float = float(miss_t["t1"])
	fx.now = lerpf(t0_m, t1_m, 0.25)
	fx.step(0.0)
	var pos_early: Vector3 = miss_node.global_position
	var on_early: bool = bool(miss_l["on"])
	fx.now = lerpf(t0_m, t1_m, 0.75)
	fx.step(0.0)
	var pos_late: Vector3 = miss_node.global_position
	var on_late: bool = bool(miss_l["on"])
	_check(on_early and on_late and pos_early.distance_to(pos_late) > 10.0,
		"thorn miss attached light tracks moving body through [t0, t1) (travel=%.2f)" % pos_early.distance_to(pos_late))

	# At cutoff t1 (age >= 0.0): light turns off immediately while thorn keeps flying & fading over MISS_FADE.
	fx.now = t1_m + 0.001
	fx.step(0.0)
	_check(not bool(miss_l["on"]) and miss_node.visible,
		"thorn miss turns attached light off at cutoff t1 while body continues fading")
	fx.now = t1_m + THORN.MISS_FADE + 0.05
	fx.step(0.0)
	_check(not miss_node.visible and not bool(miss_l["on"]) and fx.dstate.get("thorn_proj", []).is_empty(),
		"thorn miss retires cleanly after MISS_FADE with light off")

	# Hit thorn still takes exactly 1 more draw than miss (light_source random phase), and turns off on contact.
	var hit_before := RandomNumberGenerator.new()
	hit_before.state = fx.rng.state
	THORN.shot(fx, Vector3(-20, 0, 0), Vector3.RIGHT, Vector3(20, 0, 0), fx.now, 0.0,
		Color(0.6, 0.9, 0.2), 1.0, fx.ship("A"), {"p": Vector3(20, 0, 0), "n": Vector3.LEFT, "miss": false}, 0.0, Vector3.ZERO, fx.ship("T"))
	var hit_draws := 0
	while hit_before.state != fx.rng.state and hit_draws < 200:
		hit_before.randf()
		hit_draws += 1
	_check(hit_draws == miss_draws + 1, "thorn miss draws 0 extra rng vs baseline (miss=%d, hit=%d)" % [miss_draws, hit_draws])
	var hit_t: Dictionary = fx.dstate["thorn_proj"][0]
	fx.now = float(hit_t["t1"])
	fx.step(0.0)
	_check(not bool(hit_t["light"]["on"]) and fx.dstate["thorn_proj"].is_empty(),
		"thorn hit turns attached light off on contact and recycles")

	# release_bodies() also shuts down mid-flight miss lights immediately.
	THORN.shot(fx, Vector3(-20, 0, 0), Vector3.RIGHT, Vector3(20, 0, 0), fx.now, 0.0,
		Color(0.6, 0.9, 0.2), 1.0, fx.ship("A"), {"p": Vector3(20, 0, 0), "n": Vector3.LEFT, "miss": true})
	var rel_t: Dictionary = fx.dstate["thorn_proj"][0]
	fx.now = lerpf(float(rel_t["t0"]), float(rel_t["t1"]), 0.4)
	fx.step(0.0)
	_check(bool(rel_t["light"]["on"]), "mid-flight thorn light active before release_bodies")
	THORN.release_bodies(fx)
	_check(not bool(rel_t["light"]["on"]), "release_bodies turns off active thorn light immediately")
	await _close(st)


func _test_heavy_lance_windup() -> void:
	print("-- Test 4: Weight 3+ heavy lance wind-up 0.25 s -> 0.40 s and charge audio alignment")
	_set_layers("")
	var heavy_cases := [
		["sunward", "lance", "lance", 0.25],
		["meridian", "lance", "ion", 0.25],
		["glasswrights", "lance", "pulsar", 0.25],
		["eclipse", "lance", "doom", 0.35],
	]
	for row: Array in heavy_cases:
		var fac: String = row[0]
		var kind: String = row[1]
		var wid: String = row[2]
		var base_charge: float = float(row[3])
		var sock_name := "hp_w0_%s_F_0" % wid
		var delta_want: float = WEAP.HEAVY_LANCE_CHARGE - base_charge

		# Direct _shot (beat=0.0): exact 0.400 s on weight 3/4, exact base_charge on weight 1/2 and A=null.
		for direct_row: Array in [["Frigate", 0.50, 1, base_charge], ["Cruiser", 0.76, 2, base_charge],
				["Battleship", 0.95, 3, WEAP.HEAVY_LANCE_CHARGE], ["Dreadnought", 1.18, 4, WEAP.HEAVY_LANCE_CHARGE]]:
			var st_d := _stage("max", false, false, 8080)
			var ship_d = _add_ship(st_d, "A", fac, Vector3(-40, 0, 0), float(direct_row[1]), str(direct_row[0]), [{"name": sock_name}])
			var tgt_d = _add_ship(st_d, "T", "sunward", Vector3(40, 0, 0), 0.95, "Battleship")
			var fx_d: FX = st_d["fx"]
			_check(int(ship_d.weight) == int(direct_row[2]), "%s/%s %s fixture has weight=%d" % [fac, wid, direct_row[0], int(direct_row[2])])
			var shot_r: Array = WEAP._shot(fx_d, wid, kind, 3, 0, 1, Vector3(-31, 0.8, 0), Vector3.RIGHT,
				{"p": Vector3(31, 0, 0), "n": Vector3.LEFT}, 0.0, Color.WHITE, fx_d.faction_info(fac),
				ship_d, tgt_d, {"pd": true}, 1.0, 1.0, fac, {}, null)
			var want_t: float = float(direct_row[3])
			_check(is_equal_approx(float(shot_r[2]), want_t) and is_equal_approx(float(shot_r[0]), want_t + 0.03),
				"%s/%s direct weight %d: fire=%.3f (want %.3f) impact=%.3f" % [
					fac, wid, int(direct_row[2]), float(shot_r[2]), want_t, float(shot_r[0])])
			await _close(st_d)

		# Live volley: weight 3 and 4 raise fire_at by exact +(0.40 - base_charge) over weight 2 and A=null, with identical RNG.
		var st_pt := _stage("max", false, false, 8080)
		var r_pt := (st_pt["fx"] as FX).volley_at(Vector3(-40, 0, 0), kind, Vector3(40, 0, 0),
			{"weapon_id": wid, "faction": fac, "shots": [false]})
		var pt_fire: float = float(r_pt.fires[0])
		await _close(st_pt)

		var st_w2 := _stage("max", false, false, 8080)
		_add_ship(st_w2, "A", fac, Vector3(-40, 0, 0), 0.76, "Cruiser", [{"name": sock_name}])
		_add_ship(st_w2, "T", "sunward", Vector3(40, 0, 0), 0.95, "Battleship")
		var fx_w2: FX = st_w2["fx"]
		var r_w2 := fx_w2.volley("A", kind, "T", {"weapon_id": wid, "slot": 0, "shots": [true],
			"hits": [{"shield": 0, "hull": 20, "section": "mid"}]})
		var w2_fire: float = float(r_w2.fires[0])
		var rng_w2: int = fx_w2.rng.state
		await _close(st_w2)

		var st_w3 := _stage("max", false, false, 8080)
		_add_ship(st_w3, "A", fac, Vector3(-40, 0, 0), 0.95, "Battleship", [{"name": sock_name}])
		_add_ship(st_w3, "T", "sunward", Vector3(40, 0, 0), 0.95, "Battleship")
		var fx_w3: FX = st_w3["fx"]
		var r_w3 := fx_w3.volley("A", kind, "T", {"weapon_id": wid, "slot": 0, "shots": [true],
			"hits": [{"shield": 0, "hull": 20, "section": "mid"}]})
		var w3_fire: float = float(r_w3.fires[0])
		var rng_w3: int = fx_w3.rng.state
		await _close(st_w3)

		_check(is_equal_approx(w2_fire, pt_fire), "%s/%s volley: weight 2 matches point shot (%.3f vs %.3f)" % [fac, wid, w2_fire, pt_fire])
		_check(is_equal_approx(w3_fire - w2_fire, delta_want),
			"%s/%s volley: weight 3 adds exact +%.3f s wind-up (w2=%.3f w3=%.3f)" % [fac, wid, delta_want, w2_fire, w3_fire])
		_check(rng_w3 == rng_w2, "%s/%s volley: weight 2 vs weight 3 identical fx.rng.state" % [fac, wid])

	# Needle (0.10 s) and Null Lance (0.29 s) stay unchanged even on Weight 4 ships (beat=0.0 direct check).
	for unchanged: Array in [["glasswrights", "battery", "needle", 1, 0.10], ["eclipse", "lance", "nlance", 2, 0.29]]:
		var st_u := _stage("max", false, false, 8081)
		var ship_u = _add_ship(st_u, "A", unchanged[0], Vector3(-40, 0, 0), 1.18, "Dreadnought")
		var tgt_u = _add_ship(st_u, "T", "sunward", Vector3(40, 0, 0), 0.95, "Battleship")
		var fx_u: FX = st_u["fx"]
		var r_u: Array = WEAP._shot(fx_u, unchanged[2], unchanged[1], int(unchanged[3]), 0, 1,
			Vector3(-31, 0.8, 0), Vector3.RIGHT, {"p": Vector3(31, 0, 0), "n": Vector3.LEFT}, 0.0,
			Color.WHITE, fx_u.faction_info(unchanged[0]), ship_u, tgt_u, {"pd": true}, 1.0, 1.0, unchanged[0], {}, null)
		_check(is_equal_approx(float(r_u[2]), float(unchanged[4])),
			"%s/%s on weight 4: unchanged fire=%.3f (want %.3f)" % [unchanged[0], unchanged[2], float(r_u[2]), float(unchanged[4])])
		await _close(st_u)

	# Audio alignment: Sfx.lance schedules lance_charge unclamped (charge_at > 0) ending on 0.40 s fire0.
	var sfx := SFX.new()
	root.add_child(sfx)
	for arow: Array in [[false, "sunward", "lance"], [true, "meridian", "ion"], [false, "eclipse", "doom"]]:
		var scheduled: Array = []
		var sched := func(delay: float, _cb: Callable) -> void:
			scheduled.append(delay)
		sfx.lance(bool(arow[0]), str(arow[1]), Vector3.ZERO, WEAP.HEAVY_LANCE_CHARGE, sched, [WEAP.HEAVY_LANCE_CHARGE], str(arow[2]))
		var cv: String = sfx.weapon_variant("lance_charge", str(arow[1]), str(arow[2]))
		var lead: float = sfx._charge_lead("lance_charge", cv)
		var expect_charge_at: float = WEAP.HEAVY_LANCE_CHARGE - lead
		_check(scheduled.size() == 2 and expect_charge_at > 0.0
			and is_equal_approx(float(scheduled[0]), expect_charge_at)
			and is_equal_approx(float(scheduled[1]), WEAP.HEAVY_LANCE_CHARGE),
			"Sfx.lance %s/%s: unclamped charge_at=%.3f -> shot_at=%.3f (lead=%.3f)" % [
				arow[1], arow[2], float(scheduled[0]) if scheduled.size() >= 1 else -1.0,
				float(scheduled[1]) if scheduled.size() >= 2 else -1.0, lead])
	sfx.queue_free()
	await process_frame


func _test_look_moments() -> void:
	print("-- Test 5: look_moments.json F8 capture rows")
	var raw := FileAccess.get_file_as_string("res://bench/look_moments.json")
	var parsed = JSON.parse_string(raw)
	_check(parsed is Dictionary and parsed.has("rows"), "look_moments.json parses cleanly")
	if not (parsed is Dictionary) or not parsed.has("rows"):
		return
	var by_id := {}
	for m in parsed["rows"]:
		if m is Dictionary and m.has("id"):
			by_id[str(m["id"])] = m
	for id: String in ["f8_5388_bore_glow_hbattery", "f8_5388_heavy_lance_windup"]:
		_check(by_id.has(id), "look_moments.json contains " + id)
		if by_id.has(id):
			var row: Dictionary = by_id[id]
			var wins: Array = row.get("windows", [])
			_check(wins.size() == 4 and str(row.get("do", "")) == "volley", id + " has 4 volley windows")


func _run() -> void:
	var old_split := OS.get_environment("VS_LAYER_SPLIT")
	await _test_gun_charge_matrix()
	await _test_astra06_plasma()
	await _test_astra06_acid_thorn()
	await _test_heavy_lance_windup()
	_test_look_moments()
	OS.set_environment("VS_LAYER_SPLIT", old_split)
	LAYERS.reset()
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("WEAPON_FX_F8_CHECK %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
