extends SceneTree

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SV := preload("res://render/ship_view.gd")
const TP := preload("res://fx/thrust_profile.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const LOOK := preload("res://render/look.gd")
const STAGE_IN := preload("res://render/stage_in.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "vfx_integrity_drives_rcs_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "seed": 4196, "shake": 0.0})
	for faction in ["meridian", "eclipse", "sunward", "hullbreakers", "glasswrights", "chorus"]:
		_drive(world, fx, faction)
	_vents(world, "H9_23")
	_vents(world, "D21_23")
	_jet_profiles()
	fx.release()
	world.free()
	FX.clear_static()
	SV.clear_static()
	print("VFX_INTEGRITY_DRIVES_RCS ", "PASS" if failures == 0 else "FAIL", ": ", checks, " checks, ", failures, " failures")
	quit(0 if failures == 0 else 1)


func _drive(world: Node3D, fx: FX, faction: String) -> void:
	var body := Node3D.new()
	world.add_child(body)
	var hull := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(16, 3, 8)
	hull.mesh = box
	body.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	body.add_child(core)
	var nozzle := Marker3D.new()
	nozzle.name = "hp_eng_0"
	nozzle.position = Vector3(-8, 0, 0)
	nozzle.rotation.y = PI * 0.5
	nozzle.set_meta("extras", {"kind": "engine", "radius": 0.22})
	body.add_child(nozzle)
	fx.add_ship(faction, body, {"meshes": [hull], "faction": faction, "shielded": false, "cut_on_arrival": false})
	var ship = fx.ship(faction)
	ship._eng_cur = 1.6
	ship._write_engine_gate(fx, 1.6)
	var holder: Node = ship._eng_node
	var cores := holder.get_node("fx_eng_cores") as MeshInstance3D
	var ribbon := holder.get_node("fx_eng_plumes") as MeshInstance3D
	_check(not ship._eng_rib_mat.shader.get_shader_uniform_list().is_empty(), faction + " drive shader parses")
	_check(ship.hull.nozzles_from_kit and cores.mesh.surface_get_array_len(0) == 4
		and not holder.has_node("fx_drive_sparks") and not ship.has_method("_build_drive_sparks"),
		faction + " one throat quad, no noise discs or streaks")
	var arrays := ribbon.mesh.surface_get_arrays(0)
	var length: float = arrays[Mesh.ARRAY_CUSTOM1][3]
	var widths: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM3]
	var burn := float(ship._eng_rib_mat.get_shader_parameter("lenk"))
	_check(is_equal_approx(length / widths[0], 3.85) and is_equal_approx(widths[1] / widths[0], 1.05)
		and burn > 1.0 and burn <= 1.15 and length * burn <= widths[0] * 5.0
		and ship._eng_rib_mat.get_shader_parameter("plume_fields") is Texture2D, faction + " bounded authored burn")
	var trail: Vector3 = ship._trails[0].mi.material_override.get_shader_parameter("widths")
	_check(trail.x >= 0.55, faction + " small nozzle trail width")
	if faction == "glasswrights":
		for form in [PLUME.Form.WOUND, PLUME.Form.WING]:
			var plume := PLUME.build(fx, body, Vector3.ZERO, Vector3.UP, 4.0, form, ship.fac, 0.0, "vapour")
			var size: Vector2 = plume.material_override.get_shader_parameter("dimensions")
			_check(size.x > 0.0 and size.y <= size.x * 3.0, "Glasswright vapour aspect")
	if faction == "meridian":
		for rim in [LOOK.RIM_LAYER, LOOK.RIM_SOFT_LAYER]:
			hull.layers = rim
			var plate := DEBRIS.pop_plate(fx, ship, {"mesh": box, "seed": 1.0, "c": Vector3.ZERO,
				"n": Vector3.UP, "t1": Vector3.RIGHT, "t2": Vector3.BACK}, [])
			var layers := STAGE_IN.visible_layers(plate)
			_check(layers & LOOK.FRONT_LAYER != 0 and layers & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER) == 0,
				"popped plate rejects source rim %d" % rim)


# Analysed hardpoint layouts from the installed exports, scaled to a 16-unit hull.
# H9 has two forward twin ports. D21 has four aft three-slot vents banked at 45 degrees.
func _vents(world: Node3D, code: String) -> void:
	var view := SV.new()
	world.add_child(view)
	view.set_process(false)
	var eclipse := code == "D21_23"
	view.fac = "eclipse" if eclipse else "meridian"
	view.tp = TP.of(view.fac)
	view.L = 16.0
	view.half_w = 2.0
	var hull := preload("res://fx/fx_hull.gd").new()
	hull.L = view.L
	hull.rcs_mouths_authored = true
	hull.points["rcs"] = []
	for side in [-1.0, 1.0]:
		for bank in ([-1.0, 1.0] if eclipse else [0.0]):
			var p := Vector3(-4.73, 0.68 * bank, 0.62 * side) if eclipse else Vector3(6.55, -0.13, 1.68 * side)
			var axis := Vector3(0, bank, side).normalized() if eclipse else Vector3(0.398726, 0, 0.91707 * side)
			var mouths := [p + axis * 0.06 + Vector3.UP * 0.043, p + axis * 0.06 - Vector3.UP * 0.043]
			if eclipse:
				var across := Vector3.RIGHT.cross(axis) * 0.121
				mouths = [p + axis * 0.16 - across, p + axis * 0.16, p + axis * 0.16 + across]
			hull.points.rcs.append({"p": p, "f": axis, "mouth_dir": axis, "mouths": mouths, "r": 0.04})
	view.attach = hull
	for kind in ["couple", "side", "retro", "aft"]:
		for sign_k in [-1.0, 1.0]:
			var before := view.puff_emitted_count
			view._jets(kind, sign_k, 1.0)
			var tag := "%s %s %.0f" % [code, kind, sign_k]
			_check(view.puff_emitted_count - before == (1 if kind == "side" else 2), tag + " fires each pod once")
			for aim in SV.jet_aims(kind, sign_k, view.L, view.half_w, view.half_h):
				var origins := view.jet_bore_origins(aim[0], aim[2], aim[1])
				var matched := false
				for pod in hull.points.rcs:
					if pod.p.z * aim[1].z > 0.0 and origins == pod.mouths:
						matched = true
				_check(matched, tag + " exact mouths on the requested side")
	_check(view.puff_fallback_count == 0 and hull.attach_counts.rcs.ray == 0 and hull.attach_counts.rcs.skip == 0,
		code + " no guesses, rays or skips")
	if eclipse:
		var pod: Dictionary = hull.points.rcs[0]
		pod.mouth_dirs = [Vector3(0.1, -1, -1).normalized(), pod.mouth_dir, Vector3(-0.1, -1, -1).normalized()]
		view._puff(pod.p, pod.mouth_dir, 1.0, Vector3.FORWARD)
		var last := view.last_puff_rcs
		_check(last.bore_origins == pod.mouths and last.bore_dirs.size() == 3, "three distinct Eclipse slots")
		for i in 3:
			_check(last.bore_dirs[i].is_equal_approx(pod.mouth_dirs[i]), "Eclipse slot %d uses its own axis" % i)
	view.free()


func _jet_profiles() -> void:
	_check(TP.of("hullbreakers").sparks == 0, "no Hullbreaker grit")
	var glass := SV.rcs_jet_spec("glasswrights", 16, 1, true)
	var gas := SV.rcs_jet_spec("meridian", 16, 1, true)
	var pulse := SV.rcs_jet_spec("eclipse", 16, 1, true, 0, 0, false, 1, 0.55, 3, 0.04)
	_check(is_equal_approx(pulse.w_tip, 0.72) and is_equal_approx(pulse.alpha, 0.80)
		and SH.RCS_JET.contains("max(clamp(w_tip * 1.15, 0.72, 1.80), 8.0 * px1)")
		and SH.RCS_JET.contains("mix(1.0, 1.25, is_eclipse)")
		and SH.RCS_JET.contains("origin + wdir * (s * ext)") and not SH.RCS_JET.contains("INV_VIEW_MATRIX["),
		"vent-anchored axial Eclipse card with lifted visibility and eight-pixel minimum radius")
	_check(SH.RCS_JET.contains("mix(w_root * 0.95, w_tip * 0.90, spow(s, 0.85))")
		and SH.RCS_JET.contains("vec3(2.1, 0.85, 0.35)"),
		"tapered directional Chorus bio-jet with focused core/body")
	_check(glass.life >= 0.32 and glass.w_tip >= glass.len * 0.48 and SH.RCS_JET.contains("fld *= 2.8")
		and not SH.RCS_JET.contains("jet_len * 0.72"), "full-length prismatic glass burst")
	var jet := SV.build_rcs_jet("meridian", Vector3.RIGHT, gas.len, gas.w_root, gas.w_tip, gas.alpha, 0.5)
	_check(not jet.material_override.shader.get_shader_uniform_list().is_empty(), "RCS shader parses")
	_check(gas.life >= 0.22 * 0.95 and gas.w_root >= gas.len * 0.18 and gas.w_tip >= gas.len * 0.38
		and jet.get_instance_shader_parameter("meridian_jet") == 1.0 and SH.RCS_JET.contains("10.0, meridian_jet")
		and SH.RCS_JET.contains("2.0 * meridian_jet") and SH.RCS_JET.contains("vec3(1.65, 1.95, 2.2)"),
		"Meridian blue-white core and frames 2 through 10")
	jet.free()
