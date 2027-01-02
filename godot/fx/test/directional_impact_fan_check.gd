extends SceneTree
# Issue 5417 (Wave A Weapon FX F10, Astra #07 + #11): directional glancing vs square impact fans.
# Proves:
#   1. impact_fan geometry: tangent-plane projection at live surface frame, one-sided tangent skim on
#      glances (strictly dot(dir, n) > 0), tighter shorter outward cone on square hits, degenerate/non-unit safety.
#   2. Glancing vs square shell, energy, and gauss hits: distinct tangent vs normal spread/speed/extent/drift
#      across sparks, fragments, bounce chips, and contact cards; zero breach/marks on non-penetrating glances;
#      Gauss preserves directional entry + far-side exit; marks and wound heat stay seated on live rotated hulls.
#   3. Glancing vs square guided ordnance (rockets 0.67, torp 1.0, star 1.28): directional fan shaping on sparks,
#      debris, star_fracture, ordnance_smoke, and bounce chips; crystal star break; Chorus organic tissue route;
#      zero hull flash/core/marks on cold PD intercept kills; heat <= 0.25 s, flame <= 0.70 s, HEAT_LIFE 1.5/2.5/3/4 s.
#   4. All 6 receiving-faction substances (sunward, hullbreakers, meridian, glasswrights, eclipse, chorus) preserve
#      their cards, tints, and no-orange/no-soot rules on Glasswrights, Eclipse, and Chorus.
#   5. Low/High/Max quality, Reduce Motion (suppresses extra drift/distortion while preserving clean contact),
#      Reduce Flashing (keeps area, softens peak, zero booked flashes), exact fx.rng parity, 0 ms turn time,
#      zero blurry legacy sprites, zero engine errors, and zero orphan nodes.
# Run: godot --headless --path godot --script res://fx/test/directional_impact_fan_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const IMPACT := preload("res://fx/layers/impact.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const DEATH := preload("res://fx/fx_death.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const DT := 1.0 / 60.0
const FACTIONS := ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]
const SUBSTANCES := {
	"sunward": "forged_iron",
	"hullbreakers": "scrap",
	"meridian": "machined_steel",
	"glasswrights": "crystal",
	"eclipse": "obsidian",
	"chorus": "tissue",
}
const NORMAL_UP := Vector3.UP
const DIR_SQUARE := Vector3.DOWN
const DIR_GLANCE := Vector3(0.9659258, -0.258819, 0.0)   # 15 deg off plate; tangent = +X
const TANG_X := Vector3.RIGHT

var failures := 0
var checks := 0
var engine_errors: EngineErrorSpy


class EngineErrorSpy extends Logger:
	var errors: Array[String] = []
	var lock := Mutex.new()
	func _log_error(_fn: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, err_type: int, _bt: Array) -> void:
		if err_type != Logger.ERROR_TYPE_WARNING:
			lock.lock()
			errors.append(rationale if not rationale.is_empty() else code)
			lock.unlock()


func _init() -> void:
	GUARD.arm(self, "directional_impact_fan_check", 120.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)


func _stage(quality := "max", calm := false, reduce_motion := false, physics_on := false, seed_val := 5417) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 120.0, 96.0), Vector3.ZERO)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({
		"camera": cam,
		"quality": quality,
		"reduce_flashing": calm,
		"reduce_motion": reduce_motion,
		"director": false,
		"shake": 0.0,
		"seed": seed_val,
	})
	fx.flash_area_logging = true
	fx.dstate["hit_logging"] = true
	fx.dstate["hit_log"] = []
	fx.dstate["physics_on"] = physics_on
	fx.now = 2.0
	return {"world": world, "cam": cam, "fx": fx}


func _close(st: Dictionary) -> void:
	var fx: FX = st["fx"]
	fx.release(true)
	(st["world"] as Node3D).free()
	await process_frame


func _ship(st: Dictionary, id: String, faction: String, at: Vector3, yaw := 0.0, size := 1.0, cls := "Cruiser"):
	var world: Node3D = st["world"]
	var fx: FX = st["fx"]
	var body := Node3D.new()
	body.name = id
	body.position = at
	body.rotation.y = yaw
	world.add_child(body)
	var box := BoxMesh.new()
	box.size = Vector3(16.0, 4.0, 6.0)
	box.subdivide_width = 7
	box.subdivide_height = 2
	box.subdivide_depth = 3
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	var core := Marker3D.new()
	core.name = "hp_core"
	body.add_child(core)
	fx.add_ship(id, body, {"faction": faction, "cls": cls, "size": size, "meshes": [mi], "shielded": false, "cut_on_arrival": false})
	return fx.ship(id)


func _step(fx: FX, seconds: float, dt := DT) -> void:
	var end_t: float = fx.now + seconds
	var steps := 0
	var cap := maxi(60, int(ceil(seconds / dt)) * 4 + 60)
	while fx.now < end_t - 0.5 * dt and steps < cap:
		fx.step(dt)
		steps += 1


func _count_rng_draws(fx: FX, work: Callable) -> int:
	fx.rng.seed = 5417
	var ref := RandomNumberGenerator.new()
	ref.state = fx.rng.state
	work.call()
	var n := 0
	while ref.state != fx.rng.state and n < 8000:
		ref.randf()
		n += 1
	return n if n < 8000 else -1


func _fan_stats(log: Array, what_filter: Array, n_ref: Vector3, t_ref: Vector3) -> Dictionary:
	var count := 0
	var min_up := INF
	var max_up := -INF
	var sum_up := 0.0
	var sum_tang := 0.0
	var sum_spd := 0.0
	var inward := 0
	for e: Dictionary in log:
		if not (str(e.get("what", "")) in what_filter):
			continue
		var v: Vector3 = e["v"]
		var spd := v.length()
		if spd <= 1e-5:
			continue
		var u := v / spd
		var n_e: Vector3 = (e["n"] as Vector3).normalized()
		var up := u.dot(n_e)
		if up <= 0.0:
			inward += 1
		min_up = minf(min_up, up)
		max_up = maxf(max_up, up)
		sum_up += u.dot(n_ref.normalized())
		sum_tang += u.dot(t_ref.normalized())
		sum_spd += spd
		count += 1
	return {
		"count": count,
		"inward": inward,
		"min_up": min_up if count > 0 else 0.0,
		"max_up": max_up if count > 0 else 0.0,
		"mean_up": sum_up / maxf(1.0, float(count)),
		"mean_tang": sum_tang / maxf(1.0, float(count)),
		"mean_spd": sum_spd / maxf(1.0, float(count)),
	}


func _find_mote_card(fx: FX, faction: String) -> Dictionary:
	var card := SUBSTANCE.card(faction)
	for child in fx.get_children():
		if not (child is MeshInstance3D) or not child.visible:
			continue
		if card.is_empty():
			if child.get_meta("metal_hit_ejecta", "") == "droplets":
				var m := child.material_override as ShaderMaterial
				var sf_val: Variant = m.get_shader_parameter("soft_flash")
				return {
					"node": child,
					"axis": Vector3(m.get_shader_parameter("tear_normal")),
					"vel": Vector3(m.get_shader_parameter("velocity")),
					"extent": float(m.get_shader_parameter("extent")),
					"intensity": float(m.get_shader_parameter("intensity")),
					"soft": 0.0 if sf_val == null else float(sf_val),
				}
		elif str(child.get_meta("combat_vfx_asset", "")) == card:
			var m := child.material_override as ShaderMaterial
			var sf_val: Variant = m.get_shader_parameter("soft_flash")
			return {
				"node": child,
				"axis": Vector3(m.get_shader_parameter("axis_world")),
				"vel": Vector3(m.get_shader_parameter("velocity")),
				"extent": float(m.get_shader_parameter("extent")),
				"intensity": float(m.get_shader_parameter("intensity")),
				"soft": 0.0 if sf_val == null else float(sf_val),
			}
	return {}


func _find_wgas(fx: FX, kind: String) -> MeshInstance3D:
	var key := "wgas|" + kind
	for child in fx.find_children("*", "MeshInstance3D", true, false):
		if child.visible and str(child.get_meta("pic_key", "")) == key:
			return child as MeshInstance3D
	return null


# ---------------------------------------------------------------- 1. impact_fan geometry

func _check_fan_geometry() -> void:
	var sq := WEAP.impact_fan(NORMAL_UP, DIR_SQUARE, false, false)
	var gl := WEAP.impact_fan(NORMAL_UP, DIR_GLANCE, false, false)
	var ric := WEAP.impact_fan(NORMAL_UP, DIR_GLANCE, true, false)
	var rm := WEAP.impact_fan(NORMAL_UP, DIR_GLANCE, false, true)
	var deg_zero := WEAP.impact_fan(NORMAL_UP, Vector3.ZERO, false, false)
	var deg_nan := WEAP.impact_fan(Vector3.ZERO, Vector3(NAN, INF, 0.0), false, false)
	var skim_5 := WEAP.impact_fan(NORMAL_UP, Vector3(cos(deg_to_rad(5.0)), -sin(deg_to_rad(5.0)), 0.0), false, false)
	_check((sq["axis"] as Vector3).is_equal_approx(NORMAL_UP) and is_zero_approx(float(sq["oblique"])),
		"square fan points directly along outward normal with oblique=0")
	_check((gl["axis"] as Vector3).dot(TANG_X) > 0.90 and (gl["axis"] as Vector3).dot(NORMAL_UP) > 0.10
		and (gl["axis"] as Vector3).dot(NORMAL_UP) < 0.35,
		"15 deg oblique damaging fan projects onto tangent plane with positive outward clamp")
	_check(float(gl["speed_k"]) > float(sq["speed_k"]) * 1.25 and float(gl["width_k"]) > float(sq["width_k"]) * 1.15
		and (gl["drift"] as Vector3).length() > (sq["drift"] as Vector3).length() * 2.0,
		"glancing fan is longer and faster with stronger one-sided drift than square cone")
	_check((ric["axis"] as Vector3).dot(NORMAL_UP) > 0.08 and (ric["axis"] as Vector3).dot(NORMAL_UP) < 0.25
		and (ric["axis"] as Vector3).dot(TANG_X) > 0.95 and float(ric["spread_k"]) <= 0.20,
		"non-penetrating glance fan skims tightly along incoming tangent strictly outside hull")
	_check((skim_5["axis"] as Vector3).dot(NORMAL_UP) > 0.08 and (skim_5["axis"] as Vector3).dot(TANG_X) > 0.95,
		"5 deg near-parallel skim stays strictly outside surface normal")
	_check((rm["drift"] as Vector3).is_zero_approx() and float(rm["speed_k"]) < float(gl["speed_k"]) * 0.65,
		"reduce_motion zeroes extra chip drift and damps displacement speed")
	_check((deg_zero["axis"] as Vector3).is_equal_approx(NORMAL_UP)
		and (deg_nan["axis"] as Vector3).is_finite() and (deg_nan["axis"] as Vector3).dot(Vector3.UP) > 0.0,
		"zero and non-finite directions fall back cleanly to finite outward normal")
	# Rotated 3D hull surface normal: tangent projection stays orthogonal to rotated n.
	var rot_n := Vector3(0.5, 0.7, -0.5).normalized()
	var rot_t := rot_n.cross(Vector3.UP).normalized()
	var rot_in := (rot_t * 0.95 - rot_n * 0.25).normalized()
	var rot_fan := WEAP.impact_fan(rot_n, rot_in, false, false)
	_check((rot_fan["axis"] as Vector3).dot(rot_n) > 0.08 and (rot_fan["axis"] as Vector3).dot(rot_t) > 0.85
		and absf((rot_fan["tangent"] as Vector3).dot(rot_n)) < 1e-4,
		"rotated 3D surface normal projects incoming direction cleanly onto local tangent plane")


# ---------------------------------------------------------------- 2. Shell, glance, energy, gauss & live hull seating

func _check_shell_and_glance_fans() -> void:
	# A. Glancing vs square damaging macro shell hits on live hulls (with Jolt bounce_sparks enabled).
	var results := {}
	for label: String in ["square", "glance_dmg", "armor_glance"]:
		var st := _stage("max", false, false, true, 5417)
		var fx: FX = st["fx"]
		var target = _ship(st, "T", "sunward", Vector3.ZERO)
		var site := {"p": Vector3(0.0, 2.0, 0.0), "n": NORMAL_UP, "lp": Vector3(0.0, 2.0, 0.0), "ln": NORMAL_UP,
			"surface_frame": target.xf(), "gk": 1.0, "tk": 1.0}
		var in_dir := DIR_SQUARE if label == "square" else DIR_GLANCE
		var hd := {"shield": 0, "hull": 0, "armorFraction": 0.55, "section": "mid"} if label == "armor_glance" \
			else {"shield": 0, "hull": 14, "armorFraction": 0.25, "section": "mid"}
		var stk_before: int = fx.pools["stk"].emitted
		WEAP.note_force(fx, WEAP.weapon_force("hbattery"))
		WEAP._impact(fx, "macro", 3, target, site, fx.now, Color(1.0, 0.6, 0.2), in_dir, hd, 1.0, 0.0)
		_step(fx, 0.05)
		var spark_stats := _fan_stats(fx.dstate["hit_log"], ["spark"], NORMAL_UP, TANG_X)
		var deb_stats := _fan_stats(fx.dstate["hit_log"], ["debris"], NORMAL_UP, TANG_X)
		var card := _find_mote_card(fx, "sunward")
		var bounce_vels: Array[Vector3] = []
		for row in fx.dstate.get("debris", []):
			if row is RigidBody3D and (row as RigidBody3D).visible:
				bounce_vels.append((row as RigidBody3D).linear_velocity)
		results[label] = {
			"spark": spark_stats,
			"debris": deb_stats,
			"card": card,
			"marks": target._marks.size(),
			"breach": fx.find_children("fx_combat_heavy_hit_breach_plume*", "MeshInstance3D", true, false).filter(func(n): return n.visible).size(),
			"bounce": bounce_vels,
			"stk_added": fx.pools["stk"].emitted - stk_before,
		}
		await _close(st)

	var sq: Dictionary = results["square"]
	var gl: Dictionary = results["glance_dmg"]
	var ric: Dictionary = results["armor_glance"]
	_check(int(sq["spark"]["count"]) >= 12 and int(gl["spark"]["count"]) == int(sq["spark"]["count"]),
		"glancing and square damaging shells emit matching spark sample counts")
	_check(int(sq["spark"]["inward"]) == 0 and int(gl["spark"]["inward"]) == 0 and int(ric["spark"]["inward"]) == 0
		and int(sq["debris"]["inward"]) == 0 and int(gl["debris"]["inward"]) == 0,
		"strict dot(dir, n) > 0 outside-hull clamping across all shell sparks and fragments")
	_check(float(sq["spark"]["mean_up"]) > 0.85 and absf(float(sq["spark"]["mean_tang"])) < 0.25,
		"square shell sparks form a tight outward cone (mean_up=%.2f, mean_tang=%.2f)" % [sq["spark"]["mean_up"], sq["spark"]["mean_tang"]])
	_check(float(gl["spark"]["mean_tang"]) > 0.80 and float(gl["spark"]["mean_up"]) < 0.45
		and float(gl["spark"]["mean_spd"]) > float(sq["spark"]["mean_spd"]) * 1.20,
		"glancing damaging shell sparks skim longer one-sided along tangent (mean_tang=%.2f, mean_up=%.2f, spd %.1f > %.1f)" % [
			gl["spark"]["mean_tang"], gl["spark"]["mean_up"], gl["spark"]["mean_spd"], sq["spark"]["mean_spd"]])
	_check(float(gl["debris"]["mean_tang"]) > float(sq["debris"]["mean_tang"]) + 0.45
		and float(gl["debris"]["mean_up"]) < float(sq["debris"]["mean_up"]) - 0.15
		and float(gl["debris"]["mean_spd"]) > float(sq["debris"]["mean_spd"]) * 1.20,
		"glancing shell fragments skim one-sided and farther than square shell fragments")
	_check(not (sq["card"] as Dictionary).is_empty() and not (gl["card"] as Dictionary).is_empty()
		and ((gl["card"]["axis"] as Vector3).dot(TANG_X) > 0.85)
		and ((sq["card"]["axis"] as Vector3).dot(NORMAL_UP) > 0.95)
		and float(gl["card"]["extent"]) > float(sq["card"]["extent"]) * 1.10
		and (gl["card"]["vel"] as Vector3).dot(TANG_X) > (sq["card"]["vel"] as Vector3).dot(TANG_X) + 1.0,
		"motes card orientation, extent, and drift cleanly separate glancing vs square shell hits")
	_check(int(ric["marks"]) == 0 and int(ric["breach"]) == 0 and int(ric["debris"]["count"]) == 0
		and float(ric["spark"]["min_up"]) > 0.0 and float(ric["spark"]["max_up"]) < 0.4
		and float(ric["spark"]["mean_tang"]) > 0.85,
		"non-penetrating armor glance throws one-sided skimming fan (0 < dot < 0.4) with zero marks or breach")
	_check(int(sq["marks"]) == 1 and int(gl["marks"]) == 1,
		"damaging shell hits still seat their hull mark on the struck plate")
	_check(int(sq["stk_added"]) == 0 and int(gl["stk_added"]) == 0 and int(ric["stk_added"]) == 0,
		"shell hits emit zero legacy straight-line streak sparks")
	# Broadside XZ Jolt bounce_sparks (Jolt debris locks linear Y to the battle plane).
	var b_res := {}
	for mode: String in ["square", "glance"]:
		var st_b := _stage("max", false, false, true, 5417)
		var fx_b: FX = st_b["fx"]
		var tgt_b = _ship(st_b, "TB", "sunward", Vector3.ZERO)
		var n_xz := Vector3.BACK
		var in_xz := Vector3.FORWARD if mode == "square" else Vector3(0.9659258, 0.0, -0.258819)
		var site_b := {"p": Vector3(0.0, 0.0, 3.0), "n": n_xz, "lp": Vector3(0.0, 0.0, 3.0), "ln": n_xz,
			"surface_frame": tgt_b.xf(), "gk": 1.0, "tk": 1.0}
		WEAP.note_force(fx_b, WEAP.weapon_force("hbattery"))
		WEAP._impact(fx_b, "macro", 3, tgt_b, site_b, fx_b.now, Color(1.0, 0.6, 0.2), in_xz,
			{"shield": 0, "hull": 14, "armorFraction": 0.25, "section": "mid"}, 1.0, 0.0)
		_step(fx_b, 0.04)
		var vels: Array[Vector3] = []
		for row in fx_b.dstate.get("debris", []):
			if row is RigidBody3D and (row as RigidBody3D).visible:
				vels.append((row as RigidBody3D).linear_velocity)
		b_res[mode] = vels
		await _close(st_b)
	var sq_b: Array = b_res["square"]
	var gl_b: Array = b_res["glance"]
	var sq_b_mean := Vector3.ZERO
	for v: Vector3 in sq_b: sq_b_mean += v
	var gl_b_mean := Vector3.ZERO
	for v: Vector3 in gl_b: gl_b_mean += v
	if not sq_b.is_empty(): sq_b_mean /= float(sq_b.size())
	if not gl_b.is_empty(): gl_b_mean /= float(gl_b.size())
	_check(not sq_b.is_empty() and not gl_b.is_empty()
		and sq_b_mean.normalized().dot(Vector3.BACK) > 0.75
		and gl_b_mean.normalized().dot(Vector3.RIGHT) > 0.75
		and gl_b_mean.normalized().dot(Vector3.BACK) > 0.05
		and gl_b_mean.length() > sq_b_mean.length() * 1.15,
		"3D Jolt bounce_sparks separate glancing tangent skim from square outward cone (sq=%s, gl=%s)" % [str(sq_b_mean), str(gl_b_mean)])

	# B. Live rotated hull: surface frame refreshed at arrival + seated wound glow + Gauss entry/exit preservation.
	var st_rot := _stage("max", false, false, false, 5417)
	var fx_r: FX = st_rot["fx"]
	var hull_r = _ship(st_rot, "TR", "meridian", Vector3.ZERO, 0.0)
	var site_r := {"p": Vector3(0.0, 2.0, 0.0), "n": NORMAL_UP, "lp": Vector3(0.0, 2.0, 0.0), "ln": NORMAL_UP,
		"surface_frame": hull_r.xf(), "gk": 1.0, "tk": 1.0}
	WEAP.note_force(fx_r, WEAP.weapon_force("gauss"))
	# Schedule gauss impact slightly ahead, then tilt the target hull 25 deg before arrival!
	var arr_t: float = fx_r.now + 0.06
	WEAP._impact(fx_r, "gauss", 3, hull_r, site_r, arr_t, Color(0.7, 0.5, 1.0), Vector3(0.95, -0.31, 0.0).normalized(),
		{"shield": 0, "hull": 14, "section": "mid"}, 1.0, 0.0)
	hull_r.root.rotation.z = deg_to_rad(25.0)
	_step(fx_r, 0.16)
	var live_n: Vector3 = (site_r["n"] as Vector3).normalized()
	var now_p: Vector3 = hull_r.xf() * (site_r["lp"] as Vector3)
	var gauss_sp := _fan_stats(fx_r.dstate["hit_log"], ["spark"], live_n, Vector3(0.95, -0.31, 0.0).slide(live_n).normalized())
	var wound_attached: bool = hull_r._dmg_root.get_children().any(func(n: Node) -> bool:
		return n is MeshInstance3D and n.visible and str(n.get_meta("lw_kind", "")) == "lw_impact_wound" and (n as Node3D).global_position.distance_to(now_p) < 0.3)
	_check(live_n.angle_to(NORMAL_UP) > deg_to_rad(20.0) and int(gauss_sp["inward"]) == 0
		and site_r.has("exit") and hull_r._marks.size() >= 1 and wound_attached,
		"live rotated hull uses refreshed normal for directional fan, seats wound/mark on plate, and keeps Gauss exit (ang=%.1f inw=%d exit=%s marks=%d wound=%s)" % [
			rad_to_deg(live_n.angle_to(NORMAL_UP)), int(gauss_sp["inward"]), str(site_r.has("exit")), hull_r._marks.size(), str(wound_attached)])
	await _close(st_rot)


# ---------------------------------------------------------------- 3. Guided ordnance (Astra #11)

func _check_guided_ordnance() -> void:
	# Rung constants and cooling mark durations
	_check(is_equal_approx(float(WEAP.ORDNANCE_RUNGS["rockets"]), 0.67)
		and is_equal_approx(float(WEAP.ORDNANCE_RUNGS["torp"]), 1.0)
		and is_equal_approx(float(WEAP.ORDNANCE_RUNGS["star"]), 1.28),
		"ordnance rungs preserved at 0.67 / 1.0 / 1.28")
	_check(is_equal_approx(float(WEAP.HEAT_LIFE["energy"]), 1.5)
		and is_equal_approx(float(WEAP.HEAT_LIFE["shell"]), 2.5)
		and is_equal_approx(float(WEAP.HEAT_LIFE["lance"]), 3.0)
		and is_equal_approx(float(WEAP.HEAT_LIFE["torp"]), 4.0)
		and WEAP.FLAME_CAP <= 0.70 and WEAP.ORDNANCE_FIRE_LIFE <= 0.25,
		"cooling mark durations 1.5/2.5/3/4 s, blast heat <= 250 ms, flame <= 700 ms")

	var rung_peaks := {}
	var rung_px := {}
	for row: Array in [["rockets", "htorp", "hullbreakers"], ["torp", "torp", "sunward"], ["star", "startorp", "glasswrights"]]:
		var lk: String = row[0]
		var wid: String = row[1]
		var atk_fac: String = row[2]
		var ord_res := {}
		for mode: String in ["square", "glance"]:
			var st := _stage("max", false, false, true, 5417)
			var fx: FX = st["fx"]
			var target = _ship(st, "T", "sunward", Vector3.ZERO)
			var site := {"p": Vector3(0.0, 2.0, 0.0), "n": NORMAL_UP, "lp": Vector3(0.0, 2.0, 0.0), "ln": NORMAL_UP,
				"surface_frame": target.xf(), "gk": 1.0, "tk": 1.0}
			var in_dir := DIR_SQUARE if mode == "square" else DIR_GLANCE
			WEAP.note_force(fx, WEAP.weapon_force(wid))
			WEAP._impact(fx, lk, 3, target, site, fx.now, fx.faction_info(atk_fac)["weapon"], in_dir,
				{"shield": 0, "hull": 24, "section": "mid"}, 1.0, 0.0)
			_step(fx, 0.14)
			var sp := _fan_stats(fx.dstate["hit_log"], ["spark"], NORMAL_UP, TANG_X)
			var db := _fan_stats(fx.dstate["hit_log"], ["debris"], NORMAL_UP, TANG_X)
			var gs := _fan_stats(fx.dstate["hit_log"], ["gas"], NORMAL_UP, TANG_X)
			var flash_notes: Array = fx.dstate["hit_log"].filter(func(e): return e["what"] == "flash")
			var star_node := _find_wgas(fx, "lw_impact_fracture_star")
			var star_axis := Vector3.ZERO
			var star_vel := Vector3.ZERO
			if star_node != null:
				var sm := star_node.material_override as ShaderMaterial
				star_axis = Vector3(sm.get_shader_parameter("tear_normal"))
				star_vel = Vector3(sm.get_shader_parameter("velocity"))
			var peak := float(fx._lev[0][3]) if not fx._lev.is_empty() else 0.0
			var fpx := float(flash_notes[0]["px"]) if not flash_notes.is_empty() else 0.0
			var flife := float(flash_notes[0]["life"]) if not flash_notes.is_empty() else 9.0
			ord_res[mode] = {"sp": sp, "db": db, "gs": gs, "peak": peak, "px": fpx, "flife": flife,
				"star_axis": star_axis, "star_vel": star_vel, "star_ok": star_node != null, "marks": target._marks.size()}
			await _close(st)
		var sq: Dictionary = ord_res["square"]
		var gl: Dictionary = ord_res["glance"]
		rung_peaks[lk] = float(sq["peak"])
		rung_px[lk] = float(sq["px"])
		_check(int(sq["sp"]["inward"]) == 0 and int(gl["sp"]["inward"]) == 0
			and int(sq["db"]["inward"]) == 0 and int(gl["db"]["inward"]) == 0
			and int(sq["gs"]["inward"]) == 0 and int(gl["gs"]["inward"]) == 0,
			"%s ordnance keeps 100%% of sparks, debris, and smoke strictly outside hull" % lk)
		_check(float(sq["sp"]["mean_up"]) > 0.80 and float(gl["sp"]["mean_tang"]) > 0.78
			and float(gl["sp"]["mean_up"]) < 0.45 and float(gl["sp"]["mean_spd"]) > float(sq["sp"]["mean_spd"]) * 1.20,
			"%s ordnance separates glancing tangent fan (tang=%.2f, up=%.2f) from square cone (up=%.2f)" % [
				lk, gl["sp"]["mean_tang"], gl["sp"]["mean_up"], sq["sp"]["mean_up"]])
		_check(float(gl["db"]["mean_tang"]) > float(sq["db"]["mean_tang"]) + 0.40
			and float(gl["db"]["mean_spd"]) > float(sq["db"]["mean_spd"]) * 1.15,
			"%s ordnance debris follows glancing vs square directional fan" % lk)
		_check(float(sq["flife"]) <= 0.25 and int(sq["marks"]) == 1 and int(gl["marks"]) == 1,
			"%s ordnance keeps blast flash <= 250 ms and seats hull mark" % lk)
		if lk == "star":
			_check(bool(sq["star_ok"]) and bool(gl["star_ok"])
				and (sq["star_axis"] as Vector3).dot(NORMAL_UP) > 0.95
				and (gl["star_axis"] as Vector3).dot(TANG_X) > 0.85
				and (gl["star_axis"] as Vector3).dot(NORMAL_UP) > 0.08
				and (gl["star_vel"] as Vector3).dot(TANG_X) > 0.5,
				"star crystal fracture card follows directional glancing vs square fan")
		else:
			_check(int(sq["gs"]["count"]) == 1 and int(gl["gs"]["count"]) == 1
				and float(sq["gs"]["mean_up"]) > 0.95 and float(gl["gs"]["mean_tang"]) > 0.85
				and float(gl["gs"]["mean_up"]) > 0.08,
				"%s ordnance_smoke drifts along directional fan strictly outside hull" % lk)

	_check(float(rung_peaks["rockets"]) < float(rung_peaks["torp"])
		and float(rung_peaks["torp"]) < float(rung_peaks["star"]) and float(rung_peaks["star"]) < 8.0,
		"ordnance light peaks preserve rocket < torpedo < star < 8.0 (%s)" % str(rung_peaks))
	_check(float(rung_px["rockets"]) < float(rung_px["torp"]) and float(rung_px["torp"]) < float(rung_px["star"]),
		"ordnance flash footprint preserves rocket < torpedo < star (%s)" % str(rung_px))

	# Cold PD intercept silence across rocket, torpedo, and star: ZERO hull flash/core/marks/breach/star_fracture.
	var flash_kind: String = PILOT.event(PILOT.HIT)["maps"]["flash"]["kind"]
	for row: Array in [["htorp", "hullbreakers"], ["torp", "sunward"], ["startorp", "glasswrights"]]:
		var st_pd := _stage("max", false, false, false, 5417)
		var fx_pd: FX = st_pd["fx"]
		_ship(st_pd, "A", row[1], Vector3(-48.0, 0.0, 0.0))
		var tgt_pd = _ship(st_pd, "T", "meridian", Vector3(24.0, 0.0, 0.0))
		fx_pd.volley("A", "torp", "T", {"weapon_id": row[0], "shots": [false], "pd": 1})
		var proj_list: Array = fx_pd.dstate.get("proj", [])
		var pd_proj: Dictionary = proj_list[0] if not proj_list.is_empty() else {}
		var dead_at: float = float(pd_proj.get("dead_at", fx_pd.now + 1.0))
		if not is_finite(dead_at):
			dead_at = fx_pd.now + 2.0
		var hit_nodes := 0
		var saw_down := false
		var pd_steps := 0
		while fx_pd.now < dead_at + 0.50 and pd_steps < 600:
			fx_pd.step(DT)
			pd_steps += 1
			if pd_proj.has("down"):
				saw_down = true
			for nd in fx_pd.find_children("*", "MeshInstance3D", true, false):
				if not nd.visible:
					continue
				var nm := String(nd.name)
				var aid := String(nd.get_meta("combat_vfx_asset", ""))
				var pk := String(nd.get_meta("pic_key", ""))
				if nm in ["fx_staged_flash", "fx_staged_body", flash_kind] \
						or aid in ["wpn_impact_kinetic_core", "wpn_impact_energy_core", "heavy_hit_breach_plume"] \
						or pk == "wgas|lw_impact_fracture_star":
					hit_nodes += 1
		var hull_lights := fx_pd._lev.filter(func(e): return (e[0] as Vector3).distance_to(Vector3(24.0, 0.0, 0.0)) < 12.0)
		_check(saw_down and hit_nodes == 0 and tgt_pd._marks.is_empty() and hull_lights.is_empty()
			and (fx_pd.dstate["hit_log"] as Array).is_empty(),
			"%s cold PD intercept produces zero hull flash, fireball core, fracture, marks, or hull blast light" % row[0])
		await _close(st_pd)


# ---------------------------------------------------------------- 4. All 6 receiving-faction substances

func _check_six_substances() -> void:
	for faction: String in FACTIONS:
		var st := _stage("max", false, false, false, 5417)
		var fx: FX = st["fx"]
		var target = _ship(st, "T_" + faction, faction, Vector3.ZERO)
		var site := {"p": Vector3(0.0, 2.0, 0.0), "n": NORMAL_UP, "lp": Vector3(0.0, 2.0, 0.0), "ln": NORMAL_UP,
			"surface_frame": target.xf(), "gk": 1.0, "tk": 1.0}
		fx.spr_kinds = {}
		# 1) Non-penetrating glance on every receiving faction: zero marks, zero breach/rupture pocket.
		WEAP.note_force(fx, WEAP.weapon_force("hbattery"))
		WEAP._impact(fx, "macro", 3, target, site.duplicate(), fx.now, Color(1.0, 0.55, 0.15), DIR_GLANCE,
			{"shield": 0, "hull": 0, "armorFraction": 0.6, "section": "mid"}, 1.0, 0.0)
		_step(fx, 0.05)
		var gl_card := _find_mote_card(fx, faction)
		var gl_stats := _fan_stats(fx.dstate["hit_log"], ["spark", "debris", "drop"], NORMAL_UP, TANG_X)
		_check(target._marks.is_empty() and not target.has_meta("rupture_contact") and int(gl_stats["inward"]) == 0,
			"%s glance leaves zero marks/rupture and clamps every piece outside hull" % faction)
		if faction != "chorus" or DEATH.rupture_palette(target).is_empty():
			_check(not gl_card.is_empty() and (gl_card["axis"] as Vector3).dot(TANG_X) > 0.90
				and (gl_card["axis"] as Vector3).dot(NORMAL_UP) > 0.08,
				"%s glance throws its %s card along tangent skim" % [faction, SUBSTANCES[faction]])
		# Advance past glance lifetimes, then fire damaging glancing torpedo & shell.
		_step(fx, 2.0)
		fx.dstate["hit_log"] = []
		fx.spr_kinds = {}
		var plate: FRAGMENTS.Pool = fx.pools["plate"]
		var plate_before: int = plate.emitted
		WEAP.note_force(fx, WEAP.weapon_force("torp"))
		WEAP._impact(fx, "torp", 3, target, site.duplicate(), fx.now, Color(1.0, 0.55, 0.15), DIR_GLANCE,
			{"shield": 0, "hull": 20, "section": "mid"}, 1.0, 0.0)
		_step(fx, 0.16)
		var dmg_stats := _fan_stats(fx.dstate["hit_log"], ["spark", "debris", "drop", "gas", "ember"], NORMAL_UP, TANG_X)
		_check(int(dmg_stats["inward"]) == 0 and target._marks.size() == 1,
			"%s damaging glancing torpedo seats mark with zero inward particles" % faction)
		if faction == "glasswrights":
			var kin := fx.find_children("fx_combat_wpn_impact_kinetic_core*", "MeshInstance3D", true, false).filter(func(n): return n.visible)
			var br := fx.find_children("fx_combat_heavy_hit_breach_plume*", "MeshInstance3D", true, false).filter(func(n): return n.visible)
			var glass_shards := plate.emitted > plate_before
			for j in range(plate_before, plate.emitted):
				var p_row: PackedFloat32Array = plate.particles[j]
				var key := int(p_row[18])
				var prof := -1 - key if key < 0 else key
				if prof < FRAGMENTS.GLASS or p_row[3] != 0.0:
					glass_shards = false
			var c_card := _find_mote_card(fx, faction)
			_check(not c_card.is_empty() and glass_shards and kin.is_empty() and br.is_empty()
				and not fx.spr_kinds.has(27) and not fx.spr_kinds.has(19)
				and (c_card["axis"] as Vector3).dot(TANG_X) > 0.85,
				"Glasswrights keep clear crystal shards and motes_crystal along tangent with zero orange flame/soot")
		elif faction == "chorus":
			var wet := not DEATH.rupture_palette(target).is_empty()
			if wet:
				_check(plate.emitted == plate_before and target.has_meta("rupture_contact")
					and not fx.spr_kinds.has(27) and not fx.spr_kinds.has(19),
					"Chorus torpedo takes organic rupture tissue route with zero metal plates or soot")
			else:
				var t_card := _find_mote_card(fx, faction)
				_check(plate.emitted == plate_before and not t_card.is_empty()
					and (t_card["axis"] as Vector3).dot(TANG_X) > 0.85,
					"Chorus fallback torpedo emits directional motes_tissue and zero metal plates")
		elif faction == "eclipse":
			var e_card := _find_mote_card(fx, faction)
			var kin_e := fx.find_children("fx_combat_wpn_impact_kinetic_core*", "MeshInstance3D", true, false).filter(func(n): return n.visible)
			_check(not e_card.is_empty() and kin_e.is_empty() and not fx.spr_kinds.has(27) and not fx.spr_kinds.has(19)
				and (e_card["axis"] as Vector3).dot(TANG_X) > 0.85,
				"Eclipse keeps directional motes_obsidian with zero soot or metal kinetic core")
		else:
			var m_card := _find_mote_card(fx, faction)
			_check(not m_card.is_empty() and plate.emitted > plate_before
				and (m_card["axis"] as Vector3).dot(TANG_X) > 0.85 and (m_card["axis"] as Vector3).dot(NORMAL_UP) > 0.08,
				"%s keeps directional %s card and hull fragments along tangent skim" % [faction, SUBSTANCES[faction]])
		await _close(st)


# ---------------------------------------------------------------- 5. Quality, Reduce Motion, Reduce Flashing

func _check_modes_and_comfort() -> void:
	# A. Low / High / Max quality: clean directional fans, zero legacy sprite 19/18 fallback or stk streaks.
	for quality: String in ["low", "high", "max"]:
		var st := _stage(quality, false, false, false, 5417)
		var fx: FX = st["fx"]
		var target = _ship(st, "T", "meridian", Vector3.ZERO)
		fx.spr_kinds = {}
		var stk0: int = fx.pools["stk"].emitted
		var site := {"p": Vector3(0.0, 2.0, 0.0), "n": NORMAL_UP, "lp": Vector3(0.0, 2.0, 0.0), "ln": NORMAL_UP,
			"surface_frame": target.xf(), "gk": 1.0, "tk": 1.0}
		WEAP.note_force(fx, WEAP.weapon_force("hbattery"))
		WEAP._impact(fx, "macro", 3, target, site, fx.now, Color(1.0, 0.55, 0.15), DIR_GLANCE,
			{"shield": 0, "hull": 12, "section": "mid"}, 1.0, 0.0)
		_step(fx, 0.05)
		var sp := _fan_stats(fx.dstate["hit_log"], ["spark"], NORMAL_UP, TANG_X)
		var card := _find_mote_card(fx, "meridian")
		_check(int(sp["inward"]) == 0 and float(sp["mean_tang"]) > 0.80 and not card.is_empty()
			and fx.pools["stk"].emitted == stk0 and not fx.spr_kinds.has(18) and not fx.spr_kinds.has(19),
			"%s quality draws authored directional substance card with zero legacy sparks/blurry sprites" % quality)
		await _close(st)

	# B. Reduce Motion: suppresses extra chip drift, ordnance smoke drift, star fracture velocity, and blast dst,
	#    while keeping clean contact and hull mark.
	var rm_pair := {}
	for rm: bool in [false, true]:
		var st := _stage("max", false, rm, true, 5417)
		var fx: FX = st["fx"]
		var target = _ship(st, "T", "hullbreakers", Vector3.ZERO)
		var site := {"p": Vector3(0.0, 0.0, 3.0), "n": Vector3.BACK, "lp": Vector3(0.0, 0.0, 3.0), "ln": Vector3.BACK,
			"surface_frame": target.xf(), "gk": 1.0, "tk": 1.0}
		var dst0: int = fx.pools["dst"].emitted if fx.pools.has("dst") else 0
		WEAP.note_force(fx, WEAP.weapon_force("torp"))
		WEAP._impact(fx, "torp", 3, target, site, fx.now, Color(1.0, 0.55, 0.15), Vector3(0.9659258, 0.0, -0.258819),
			{"shield": 0, "hull": 18, "section": "mid"}, 1.0, 0.0)
		_step(fx, 0.14)
		var card := _find_mote_card(fx, "hullbreakers")
		var sp := _fan_stats(fx.dstate["hit_log"], ["spark"], Vector3.BACK, Vector3.RIGHT)
		var gas_notes: Array = fx.dstate["hit_log"].filter(func(e): return e["what"] == "gas")
		var gas_spd: float = (gas_notes[0]["v"] as Vector3).length() if not gas_notes.is_empty() else -1.0
		var b_spd := 0.0
		var b_damp := 0.0
		var b_n := 0
		for row in fx.dstate.get("debris", []):
			if row is RigidBody3D and (row as RigidBody3D).visible:
				var rb := row as RigidBody3D
				b_spd += rb.linear_velocity.length()
				b_damp = rb.linear_damp
				b_n += 1
		if b_n > 0:
			b_spd /= float(b_n)
		rm_pair[rm] = {
			"card": card,
			"sp_spd": float(sp["mean_spd"]),
			"gas_spd": gas_spd,
			"dst_added": (fx.pools["dst"].emitted if fx.pools.has("dst") else 0) - dst0,
			"marks": target._marks.size(),
			"b_spd": b_spd,
			"b_damp": b_damp,
		}
		await _close(st)
	var m_off: Dictionary = rm_pair[false]
	var m_on: Dictionary = rm_pair[true]
	_check(not (m_on["card"] as Dictionary).is_empty() and int(m_on["marks"]) == 1
		and (m_on["card"]["vel"] as Vector3).is_zero_approx() and (m_off["card"]["vel"] as Vector3).length() > 1.0
		and float(m_on["sp_spd"]) < float(m_off["sp_spd"]) * 0.65
		and is_zero_approx(float(m_on["gas_spd"])) and float(m_off["gas_spd"]) > 0.1
		and int(m_on["dst_added"]) == 0 and int(m_off["dst_added"]) > 0
		and float(m_on["b_spd"]) < float(m_off["b_spd"]) * 0.65 and float(m_on["b_damp"]) > float(m_off["b_damp"]),
		"reduce_motion zeroes card/smoke drift, skips blast distortion, and damps chip speed while keeping clean contact")

	# C. Reduce Flashing: keeps card/flash area, softens peak, books zero flashes.
	var rf_pair := {}
	for calm: bool in [false, true]:
		var st := _stage("max", calm, false, false, 5417)
		var fx: FX = st["fx"]
		var target = _ship(st, "T", "eclipse", Vector3.ZERO)
		var site := {"p": Vector3(0.0, 2.0, 0.0), "n": NORMAL_UP, "lp": Vector3(0.0, 2.0, 0.0), "ln": NORMAL_UP,
			"surface_frame": target.xf(), "gk": 1.0, "tk": 1.0}
		WEAP.note_force(fx, WEAP.weapon_force("startorp"))
		WEAP._impact(fx, "star", 3, target, site, fx.now, fx.faction_info("glasswrights")["weapon"], DIR_GLANCE,
			{"shield": 0, "hull": 18, "section": "mid"}, 1.0, 0.0)
		_step(fx, 0.10)
		var card := _find_mote_card(fx, "eclipse")
		var sf := _find_wgas(fx, "lw_impact_fracture_star")
		var sf_m := sf.material_override as ShaderMaterial if sf != null else null
		rf_pair[calm] = {
			"card": card,
			"sf_ext": float(sf_m.get_shader_parameter("extent")) if sf_m != null else 0.0,
			"sf_int": float(sf_m.get_shader_parameter("intensity")) if sf_m != null else 0.0,
			"flashes": fx.flash_log.size() + fx.flash_area_log.size(),
			"light": float(fx._lev[0][3]) if not fx._lev.is_empty() else 0.0,
		}
		await _close(st)
	var f_off: Dictionary = rf_pair[false]
	var f_on: Dictionary = rf_pair[true]
	_check(int(f_on["flashes"]) == 0
		and is_equal_approx(float(f_on["card"]["extent"]), float(f_off["card"]["extent"]))
		and float(f_on["card"]["intensity"]) < float(f_off["card"]["intensity"]) * 0.75
		and is_equal_approx(float(f_on["sf_ext"]), float(f_off["sf_ext"]))
		and float(f_on["sf_int"]) < float(f_off["sf_int"]) * 0.55
		and float(f_on["light"]) <= float(f_off["light"]) * 0.46,
		"reduce_flashing keeps area, softens mote/fracture/light peaks, and books zero flashes")


# ---------------------------------------------------------------- 6. Exact fx.rng parity & 0 ms turn time

func _check_rng_and_timing_parity() -> void:
	# A. Exact fx.rng parity: glancing vs square, normal vs reduce_motion, across shell, energy, glance, and ordnance.
	for quality: String in ["low", "high", "max"]:
		var st := _stage(quality, false, false, false, 5417)
		var fx: FX = st["fx"]
		for faction: String in FACTIONS:
			var target = _ship(st, "R_" + faction, faction, Vector3.ZERO)
			var mk_site := func() -> Dictionary:
				return {"p": Vector3(0.0, 2.0, 0.0), "n": NORMAL_UP, "lp": Vector3(0.0, 2.0, 0.0), "ln": NORMAL_UP,
					"surface_frame": target.xf(), "gk": 1.0, "tk": 1.0}
			for lk: String in ["macro", "las", "torp", "rockets", "star"]:
				var d_sq := _count_rng_draws(fx, func() -> void:
					WEAP.note_force(fx, WEAP.weapon_force("hbattery" if lk == "macro" else ("turret" if lk == "las" else ("htorp" if lk == "rockets" else ("startorp" if lk == "star" else "torp")))))
					WEAP._impact_at(fx, lk, 3, target, mk_site.call(), fx.now, Color.WHITE, DIR_SQUARE,
						{"shield": 0, "hull": 12, "section": "mid"}, 1.0, 0.0, false, WEAP.LAYERS.mod("impact")))
				var d_gl := _count_rng_draws(fx, func() -> void:
					WEAP.note_force(fx, WEAP.weapon_force("hbattery" if lk == "macro" else ("turret" if lk == "las" else ("htorp" if lk == "rockets" else ("startorp" if lk == "star" else "torp")))))
					WEAP._impact_at(fx, lk, 3, target, mk_site.call(), fx.now, Color.WHITE, DIR_GLANCE,
						{"shield": 0, "hull": 12, "section": "mid"}, 1.0, 0.0, false, WEAP.LAYERS.mod("impact")))
				fx.reduce_motion = true
				var d_rm := _count_rng_draws(fx, func() -> void:
					WEAP.note_force(fx, WEAP.weapon_force("hbattery" if lk == "macro" else ("turret" if lk == "las" else ("htorp" if lk == "rockets" else ("startorp" if lk == "star" else "torp")))))
					WEAP._impact_at(fx, lk, 3, target, mk_site.call(), fx.now, Color.WHITE, DIR_GLANCE,
						{"shield": 0, "hull": 12, "section": "mid"}, 1.0, 0.0, false, WEAP.LAYERS.mod("impact")))
				fx.reduce_motion = false
				_check(d_sq >= 0 and d_sq == d_gl and d_sq == d_rm,
					"%s %s on %s keeps exact fx.rng parity across square=%d, glance=%d, reduce_motion=%d" % [quality, lk, faction, d_sq, d_gl, d_rm])
			# Armor glance exact draw count: 4 per spark on plates, 30 on glass (low: 3*10), 15 on drop (max: 3*5)
			var g_sq := _count_rng_draws(fx, func() -> void:
				WEAP._ricochet(fx, target, Vector3(0.0, 2.0, 0.0), NORMAL_UP, DIR_SQUARE, fx.now, 1.0, target.xf()))
			var g_gl := _count_rng_draws(fx, func() -> void:
				WEAP._ricochet(fx, target, Vector3(0.0, 2.0, 0.0), NORMAL_UP, DIR_GLANCE, fx.now, 1.0, target.xf()))
			var resp := WEAP._impact_response(target)
			var want_g := WEAP._amount(fx, 9) * 4
			if resp.debris == "glass":
				want_g = (mini(3, 3) if quality == "low" else WEAP._amount(fx, ceili(3.0 * 1.75))) * 10
			elif resp.debris == "drop":
				want_g = 0 if not DEATH.rupture_palette(target, faction).is_empty() else WEAP._amount(fx, 3) * 5
			_check(g_sq == g_gl and g_sq == want_g,
				"%s _ricochet on %s matches origin/main exact rng draws (sq=%d, gl=%d, want=%d)" % [quality, faction, g_sq, g_gl, want_g])
		await _close(st)

	# B. 0 ms added turn time: volley fires, impacts, and done match identically across motion/flashing modes.
	for row: Array in [["battery", "hbattery", "sunward"], ["torp", "torp", "sunward"], ["torp", "htorp", "hullbreakers"], ["torp", "startorp", "glasswrights"]]:
		var baseline := {}
		for flags: Array in [[false, false], [true, false], [false, true]]:
			var st := _stage("max", flags[1], flags[0], false, 5417)
			var fx: FX = st["fx"]
			_ship(st, "A", row[2], Vector3(-40.0, 0.0, 12.0))
			_ship(st, "T", "meridian", Vector3(20.0, 0.0, 0.0))
			var res := fx.volley("A", row[0], "T", {"weapon_id": row[1], "shots": [true],
				"hits": [{"shield": 0, "hull": 12, "section": "mid"}]})
			if baseline.is_empty():
				baseline = res
			else:
				_check(is_equal_approx(float(res["done"]), float(baseline["done"]))
					and is_equal_approx(float(res["fires"][0]), float(baseline["fires"][0]))
					and is_equal_approx(float(res["impacts"][0]), float(baseline["impacts"][0])),
					"%s volley keeps 0 ms timing parity (rm=%s, rf=%s)" % [row[1], str(flags[0]), str(flags[1])])
			await _close(st)


func _run() -> void:
	engine_errors = EngineErrorSpy.new()
	OS.add_logger(engine_errors)
	_check_fan_geometry()
	await _check_shell_and_glance_fans()
	await _check_guided_ordnance()
	await _check_six_substances()
	await _check_modes_and_comfort()
	await _check_rng_and_timing_parity()
	FX.drain_retired()
	FX.clear_static()
	COMBAT_VFX.clear_static()
	STATIC_CACHES.clear_all()
	await process_frame
	OS.remove_logger(engine_errors)
	_check(engine_errors.errors.is_empty(), "zero engine errors during directional impact fan checks (%s)" % str(engine_errors.errors))
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans == 0, "zero orphan nodes after teardown (got %d)" % orphans)
	print("DIRECTIONAL_IMPACT_FAN %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
