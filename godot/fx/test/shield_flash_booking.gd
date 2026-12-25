extends SceneTree

const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "shield_flash_booking")
	_run.call_deferred()


func _run() -> void:
	for mode in ["normal", "budget full", "hero reserve", "reduced"]:
		_check_crackle(mode, true)
	for mode in ["normal", "budget full", "reduced"]:
		_check_crackle(mode, false)
	for weapon in ["torp", "htorp", "startorp"]:
		_check_torpedo(weapon, false)
	_check_torpedo("htorp", true)
	_check_hero_shield(false)
	_check_hero_shield(true)
	_check_shield_break(false)
	_check_shield_break(true)
	quit(0 if failures == 0 else 1)


func _check_crackle(mode: String, torp := true) -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 45.0
	viewport.add_child(camera)
	var fx := FX.new()
	fx.manual = true
	fx.camera = camera
	viewport.add_child(fx)
	var pool := POOLS.Pool.new(16, StandardMaterial3D.new(), fx, "test_glow", POOLS.quad_shape())
	fx.pools["spr"] = pool
	var p := Vector3(0, 0, -170)
	var n := Vector3.RIGHT
	var when := 0.1
	var px := 110.0 if torp else 56.0 # Cruiser torpedo or ordinary heavy shell crackle fits under the area limit.
	if mode in ["budget full", "hero reserve"]:
		px = 180.0
		for t in [0.0, 0.24]:
			fx.flash_at(p, t, 0.0, px)
		when = 0.48
	fx.reduce_flashing = mode == "reduced"
	fx.flash_area_logging = true
	var counted_before := fx.flash_log.size()
	var hero := mode == "hero reserve"
	var count := 0 if torp else 5
	var booked := WEAP._shield_crackle(fx, p, n, when, 1.0, Color.WHITE, px, count, torp, hero)
	var requests := fx.flash_area_log.size()
	var counted := fx.flash_log.size() - counted_before
	fx.now = when + 0.001
	fx._run_later()
	var arcs := fx.find_children("fx_weapon_lw_shield_arc*", "MeshInstance3D", true, false)
	var power := -1.0
	var soft_val := -1.0
	var drawn_extent := -1.0
	var drawn_min_px := -1.0
	var drawn_life := -1.0
	if arcs.size() == 1:
		var mat := (arcs[0] as MeshInstance3D).material_override as ShaderMaterial
		if mat != null:
			power = float(mat.get_shader_parameter("intensity"))
			soft_val = float(mat.get_shader_parameter("soft_flash"))
			drawn_extent = float(mat.get_shader_parameter("extent"))
			drawn_min_px = float(mat.get_shader_parameter("min_pixels"))
			drawn_life = float(mat.get_shader_parameter("lifetime"))
	var bright := hero or mode == "normal"
	var expected_power := (4.2 if torp else 3.2) if bright else 1.25
	var ok := booked == bright and pool.emitted == 0 and arcs.size() == 1 and counted == int(hero) \
		and is_equal_approx(power, expected_power) \
		and is_equal_approx(soft_val, 0.0 if bright else 1.0)
	var lit_share := 0.606 if torp else 0.462
	if mode == "reduced":
		ok = ok and requests == 0
	else:
		ok = ok and requests == 1
		if requests == 1:
			var row: Array = fx.flash_area_log[0]
			var centre := camera.unproject_position(p + n * 0.15)
			var booked_d := float(row[3])
			var booked_life := float(row[7])
			# RULEBOOK 6.2 (Artoo on 4d2c3607): granted disc and duration must cover the drawn arc's bounds and lifetime.
			var drawn_world_disc := fx._flash_disc(p + n * 0.15, drawn_extent / WEAP.BURST_PX_K, 0.0)
			var drawn_world_d: float = float(drawn_world_disc[2]) if drawn_world_disc.size() >= 3 else 0.0
			var drawn_floor_d := drawn_min_px * 1.45 * lit_share
			ok = ok and Vector2(row[1], row[2]).is_equal_approx(centre) and is_equal_approx(booked_d, px)
			ok = ok and int(row[6]) == int(bright)
			ok = ok and drawn_world_d <= booked_d + 0.5 and drawn_floor_d <= booked_d + 0.5
			if bright:
				ok = ok and drawn_life <= booked_life + 1e-4
	if not ok:
		failures += 1
	print("%s shield %s flash (%s): %d bookings, %d counted, %d arcs, %.2f power, ext=%.2f life=%.2f" % [
		"PASS" if ok else "FAIL", "torpedo" if torp else "shell", mode, requests, counted, arcs.size(), power, drawn_extent, drawn_life])
	viewport.free()


func _effects() -> FX:
	var fx := FX.new()
	fx.manual = true
	root.add_child(fx)
	fx.setup({"quality": "low"})
	return fx   # Without a camera every request counts, independent of its projected size.


func _spend_slots(fx: FX, at: float, full: bool) -> bool:
	var ok := fx.flash_ok(at - 0.8) and fx.flash_ok(at - 0.55)
	if full:
		ok = fx.flash_ok(at - 0.3, Vector3.INF, 0.0, 0.0, FX.FLASH_WINDOW, true) and ok
	return not fx.flash_ok(at - 0.04) and ok


func _check_torpedo(weapon: String, full: bool) -> void:
	var fx := _effects()
	var result := fx.volley_at(Vector3(-34, 0, 0), "torp", Vector3.ZERO,
		{"faction": "hullbreakers", "weapon_id": weapon, "shots": [true]})
	var impacts: Array = result["impacts"]
	if impacts.size() != 1:
		_result(false, weapon + ": exactly one torpedo impact was scheduled")
		fx.free()
		return
	var at := float(impacts[0])
	# Run the launch before filling the impact's second, to isolate impact booking from launch effects.
	fx.now = at - 0.001
	fx.step(0.0)
	fx._flashes.clear()
	fx._refused.clear()
	fx.flash_log.clear()
	var prepared := _spend_slots(fx, at, full)
	fx.now = at + 0.001
	fx.step(0.0)
	var expected := weapon != "torp" and not full
	var mat: ShaderMaterial = null
	for pic in fx.get_children():
		if pic is MeshInstance3D and pic.get_meta("fx_picture_kind", "") == "flash":
			var candidate := pic.material_override as ShaderMaterial
			if candidate != null and is_equal_approx(float(candidate.get_shader_parameter("born")), at):
				mat = candidate
				break
	var lights := fx._lev.filter(func(row): return is_equal_approx(float(row[1]), at))
	_result(prepared and mat != null and float(mat.get_shader_parameter("soft_flash")) == (0.0 if expected else 1.0)
		and fx.flash_log.size() == (3 if expected or full else 2)
		and lights.size() == 1 and int(lights[0][5]) == (0 if expected else 3),
		"%s hull impact with %s slots spent: the rules id decides the reserve and its light follows the permit" % [weapon, 3 if full else 2])
	fx.free()


func _check_hero_shield(full: bool) -> void:
	var fx := _effects()
	var at := 1.0
	var prepared := _spend_slots(fx, at, full)
	WEAP._shield_impact(fx, "rockets", 3, null, {"p": Vector3.ZERO, "n": Vector3.UP}, at,
		Vector3.DOWN, 1.0, 0.0, true, false, false, false, Color.WHITE, -1.0, true)
	_result(prepared and fx.flash_log.size() == 3 and fx._lev.size() == 1 and int(fx._lev[0][5]) == (3 if full else 0),
		"heavy torpedo on a shield: its event light follows its own permit (full %s)" % full)
	fx.free()


func _check_shield_break(full: bool) -> void:
	var fx := _effects()
	var hull := Node3D.new()
	fx.add_child(hull)
	var mesh := MeshInstance3D.new()
	# Cruiser proportions (issue 4521). The shield skin's grid steps by the longest side, so a cube here took over a minute.
	var box := BoxMesh.new()
	box.size = Vector3(12, 3, 4)
	mesh.mesh = box
	hull.add_child(mesh)
	fx.add_ship("shielded", hull, {"cls": "Cruiser", "faction": "sunward", "shielded": true, "meshes": [mesh]})
	var ship = fx.ship("shielded")
	var at := 1.0
	fx.now = at
	var prepared := _spend_slots(fx, at, full)
	# Exercise the shipped collapse, not the comparison look's older break.
	fx.shield_break("shielded", 0)
	var lights := fx._lev.filter(func(row): return is_equal_approx(float(row[1]), at))
	var counted := Array(fx.flash_log).filter(func(t): return t <= at)
	_result(prepared and ship._fail_look == 2 and not lights.is_empty()
		and int(lights[0][5]) == (3 if full else 0) and counted.size() == 3
		and is_equal_approx(counted[2], at - 0.3 if full else at),
		"shield collapse: the opening flash's light follows its own permit (full %s, bookings %s)" % [full, counted])
	fx.free()


func _result(ok: bool, detail: String) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + detail)
