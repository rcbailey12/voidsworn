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

# Issue 4391 (Playtest 8 note 020): the vents of the eight hulls Ryan flew, read from their installed exports: the box, the
# core and each vent's seat and bore direction, scaled to a 16-unit hull and measured from the box centre. `lift` is how many
# vents a push up and a push down each fire. A hull with no vent on that side fires none, by design.
const PLAYTEST_VENTS := {
	"I11_37": {"fac": "glasswrights", "box": Vector3(16, 4.346, 4.42), "core": Vector3(-0.802, 0.501, -0.021), "lift": [1, 1], "vents": [
		[Vector3(-5.109, 0.501, -0.873), Vector3(-0.315, -0.548, -0.775)], [Vector3(-5.109, 0.501, 0.84), Vector3(-0.315, -0.548, 0.775)],
		[Vector3(3.677, 0.501, -1.237), Vector3(0.24, 0.2515, -0.938)], [Vector3(3.677, 0.501, 1.195), Vector3(0.24, 0.2515, 0.938)]]},
	"I16_11": {"fac": "glasswrights", "box": Vector3(16, 3.559, 4.696), "core": Vector3(0.386, 0.006, 0), "lift": [1, 1], "vents": [
		[Vector3(-4.799, 0.006, -1.581), Vector3(0.021, -0.645, -0.764)], [Vector3(-4.799, 0.006, 1.581), Vector3(0.021, -0.645, 0.764)],
		[Vector3(3.535, 0.006, -1.713), Vector3(0.208, 0.35, -0.913)], [Vector3(3.535, 0.006, 1.713), Vector3(0.208, 0.35, 0.913)]]},
	"D21_23": {"fac": "eclipse", "box": Vector3(16, 2.759, 9.099), "core": Vector3(1.057, -0.149, 0), "lift": [1, 1], "vents": [
		[Vector3(-4.739, 0.478, -0.614), Vector3(0, 0.707, -0.707)], [Vector3(-4.739, -0.886, -0.64), Vector3(0, -0.707, -0.707)],
		[Vector3(-4.739, 0.478, 0.614), Vector3(0, 0.707, 0.707)], [Vector3(-4.739, -0.886, 0.64), Vector3(0, -0.707, 0.707)]]},
	"V15_37": {"fac": "sunward", "box": Vector3(16, 3.423, 3.714), "core": Vector3(-3.551, -0.893, 0), "lift": [1, 1], "vents": [
		[Vector3(3.7, -1.224, -0.999), Vector3(0, -0.79, -0.613)], [Vector3(-5.575, -0.502, -1.575), Vector3(0, 0.893, -0.45)],
		[Vector3(3.7, -1.224, 0.999), Vector3(0, -0.79, 0.613)], [Vector3(-5.575, -0.502, 1.575), Vector3(0, 0.893, 0.45)]]},
	"V14_23": {"fac": "sunward", "box": Vector3(16, 3.321, 4.218), "core": Vector3(-4.407, -0.872, 0), "lift": [1, 0], "vents": [
		[Vector3(6.035, -1, -0.711), Vector3(0, -0.743, -0.67)], [Vector3(6.035, -1, 0.713), Vector3(0, -0.743, 0.67)]]},
	"D9_23": {"fac": "eclipse", "box": Vector3(16, 2.618, 8.937), "core": Vector3(-2.335, -0.236, 0), "lift": [2, 0], "vents": [
		[Vector3(4.885, -0.639, -4.211), Vector3(0, -0.707, -0.707)], [Vector3(-5.638, -0.905, -0.839), Vector3(0, -0.707, -0.707)],
		[Vector3(4.885, -0.639, 4.211), Vector3(0, -0.707, 0.707)], [Vector3(-5.638, -0.905, 0.839), Vector3(0, -0.707, 0.707)]]},
	"d_jackal_h": {"fac": "eclipse", "box": Vector3(16, 10.516, 10.516), "core": Vector3(3.366, 0, 0), "lift": [2, 0], "vents": [
		[Vector3(0.933, -0.629, -0.669), Vector3(0, -0.707, -0.707)], [Vector3(-5.661, -0.891, -0.995), Vector3(0, -0.707, -0.707)],
		[Vector3(0.933, -0.629, 0.669), Vector3(0, -0.707, 0.707)], [Vector3(-5.661, -0.891, 0.995), Vector3(0, -0.707, 0.707)]]},
	"H8_23": {"fac": "meridian", "box": Vector3(16, 3.417, 5.652), "core": Vector3(3.35, -0.77, 0), "lift": [0, 2], "vents": [
		[Vector3(7.836, 0.358, -1.949), Vector3(1, 0, 0)], [Vector3(7.889, -1.057, -1.095), Vector3(1, 0, 0)],
		[Vector3(5.438, 0.352, -2.525), Vector3(0, 0.392, -0.92)], [Vector3(-6.099, -0.009, -1.497), Vector3(0, 0.514, -0.857)],
		[Vector3(7.836, 0.358, 1.948), Vector3(1, 0, 0)], [Vector3(7.889, -1.057, 1.095), Vector3(1, 0, 0)],
		[Vector3(5.438, 0.352, 2.525), Vector3(0, 0.392, 0.92)], [Vector3(-6.099, -0.009, 1.497), Vector3(0, 0.514, 0.857)]]},
}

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
	for code: String in PLAYTEST_VENTS:
		_playtest_vents(world, fx, code)
	_broken_vents(world, fx)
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
	if faction in TP.OWN_FIELDS:   # issue 4602: a burn painted at twice the old size, bound by the drive itself
		var fields := ship._eng_rib_mat.get_shader_parameter("plume_fields") as Texture2D
		_check(fields != null and fields.resource_path == TP.drive_fields(faction) and fields.get_size() == Vector2(2048, 2048),
			faction + " own burn is a 2048 px sheet")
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


# A ship with one of the eight layouts, read back through the same hard points an installed export carries. `broken` leaves
# out every bore direction, as a malformed export does.
func _vent_ship(world: Node3D, fx: FX, code: String, broken := false) -> Dictionary:
	var spec: Dictionary = PLAYTEST_VENTS[code]
	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = spec["box"]
	mi.mesh = box
	body.add_child(mi)
	var core := Marker3D.new()
	core.name = "hp_core"
	core.position = spec["core"]
	body.add_child(core)
	for i in (spec["vents"] as Array).size():
		var dir: Vector3 = spec["vents"][i][1]
		var across := dir.cross(Vector3.RIGHT if absf(dir.x) < 0.9 else Vector3.UP).normalized() * 0.1
		var vent := Marker3D.new()
		vent.name = "hp_rcs_%d" % i
		vent.position = spec["vents"][i][0]
		var extras := {"kind": "rcs", "radius": 0.04, "mouths": [dir * 0.16 - across, dir * 0.16 + across]}
		if not broken:
			extras["mouth_dir"] = dir
		vent.set_meta("extras", extras)
		body.add_child(vent)
	var id := code + ("_broken" if broken else "")
	fx.add_ship(id, body, {"meshes": [mi], "faction": spec["fac"], "shielded": false, "cut_on_arrival": false})
	var ship = fx.ship(id)
	var view := SV.new()
	world.add_child(view)
	view.set_process(false)
	view.fac = spec["fac"]
	view.tp = TP.of(view.fac)
	view.L = 16.0
	view.half_w = (spec["box"] as Vector3).z * 0.5
	view.half_h = (spec["box"] as Vector3).y * 0.5
	view.attach = ship.hull
	return {"id": id, "body": body, "ship": ship, "view": view}


func _drop(fx: FX, rec: Dictionary) -> void:
	fx.remove_ship(rec["id"])
	(rec["view"] as Node).free()
	(rec["body"] as Node).free()


func _rcs_took(ship, how: String) -> int:
	return int((ship.hull.attach_counts.get("rcs", {}) as Dictionary).get(how, 0))


# One recoil correction, and the mouths it fired from.
func _recoil(fx: FX, ship, spin: Vector3, slide: Vector3) -> Array:
	for jet: Dictionary in ship._recoil_jets:
		(jet["n"] as Node).free()
	ship._recoil_jets.clear()
	ship._rv = spin
	ship._pv = slide
	ship._rcs_next = -1.0
	ship._rcs(fx)
	return ship._recoil_jets.map(func(jet: Dictionary) -> Vector3: return jet["p"])


func _playtest_vents(world: Node3D, fx: FX, code: String) -> void:
	var rec := _vent_ship(world, fx, code)
	var view: SV = rec["view"]
	var ship = rec["ship"]
	var vents: Array = ship.hull.points["rcs"]
	_check(ship.hull.rcs_mouths_authored and vents.size() == PLAYTEST_VENTS[code]["vents"].size() and is_equal_approx(ship.hull.L, 16.0)
		and vents.all(func(pt: Dictionary) -> bool: return ship.hull._valid_rcs_dir(pt) != Vector3.ZERO), code + " reads back its real vents")
	# lift: a push up vents down, a push down vents up
	for k in 2:
		var gas := Vector3.DOWN if k == 0 else Vector3.UP
		var want: int = PLAYTEST_VENTS[code]["lift"][k]
		var before := view.puff_emitted_count
		view.last_puff_rcs = {}
		view._jets("lift", 1.0 if k == 0 else -1.0, 1.0)
		var fired: int = view.puff_emitted_count - before
		if want == 0:
			_check(fired == 0 and not vents.any(func(pt: Dictionary) -> bool: return (pt["mouth_dir"] as Vector3).dot(gas) > 0.25),
				"%s has no vent facing %s and fires none" % [code, str(gas)])
			continue
		var last := view.last_puff_rcs
		_check(fired == want and (last.get("mouth_dir", Vector3.ZERO) as Vector3).dot(gas) > 0.25
			and vents.any(func(pt: Dictionary) -> bool: return last.get("bore_origins") == pt["mouths"]),
			"%s lift %s fires %d real vents from their own mouths (%d)" % [code, str(gas), want, fired])
	for kind in ["couple", "side", "retro", "aft"]:
		for sign_k in [-1.0, 1.0]:
			var before := view.puff_emitted_count
			view._jets(kind, sign_k, 1.0)
			_check(view.puff_emitted_count > before, "%s %s %.0f still fires" % [code, kind, sign_k])
	# hit reaction: the two vents that best oppose the motion, worked out here from the vents themselves
	var fired_any := {}
	for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
		for push in [-1.0, 1.0]:
			for sliding in [false, true]:
				var spin: Vector3 = Vector3.ZERO if sliding else axis * push * 0.09
				var slide: Vector3 = axis * push * 2.0 if sliding else Vector3.ZERO
				var rows: Array = []
				for pt: Dictionary in vents:
					var thrust: Vector3 = -(pt["mouth_dir"] as Vector3)
					var score: float = (((pt["p"] as Vector3) - ship.hull.c) / 16.0).cross(thrust).dot(spin) * 4.0 + thrust.dot(slide) / 16.0 * 40.0
					if score < 0.0:
						rows.append([score, pt["mouths"]])
				rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
				var count: int = ship.recoil_rcs_count
				var from := _recoil(fx, ship, spin, slide)
				var tag := "%s recoil %s %s" % [code, "slide" if sliding else "spin", str(axis * push)]
				var sets := {}
				var best_only := true
				for i in range(0, from.size(), 2):
					sets[from[i]] = true
					var own: Array = rows.filter(func(row: Array) -> bool: return row[1] == from.slice(i, i + 2))
					best_only = best_only and own.size() == 1 and own[0][0] <= rows[mini(1, rows.size() - 1)][0]
				_check(ship.recoil_rcs_count - count == mini(2, rows.size()) and from.size() == 2 * mini(2, rows.size())
					and sets.size() == mini(2, rows.size()) and best_only,
					"%s fires the best opposing vents, each once (%d of %d)" % [tag, sets.size(), rows.size()])
				if not rows.is_empty():
					fired_any[("slide" if sliding else "spin") + str(axis * push)] = true
	_check(fired_any.has("slide" + str(Vector3.BACK)) and fired_any.has("slide" + str(Vector3.FORWARD)) and fired_any.size() >= 6,
		"%s answers a hit from either beam (%d of 12 motions have an opposing vent)" % [code, fired_any.size()])
	_check(_rcs_took(ship, "skip") == 0 and _rcs_took(ship, "ray") == 0 and view.puff_fallback_count == 0 and ship.recoil_rcs_fallback_count == 0,
		"%s: no skipped vent and no jet from bare plating (skip %d, ray %d)" % [code, _rcs_took(ship, "skip"), _rcs_took(ship, "ray")])
	_drop(fx, rec)


# The same layouts with their bore directions missing: every request still fails closed and is counted.
func _broken_vents(world: Node3D, fx: FX) -> void:
	for code: String in ["I11_37", "D9_23", "H8_23"]:
		var rec := _vent_ship(world, fx, code, true)
		var view: SV = rec["view"]
		var ship = rec["ship"]
		view._jets("lift", 1.0, 1.0)
		view._jets("lift", -1.0, 1.0)
		var lift_skips := _rcs_took(ship, "skip")
		var from := _recoil(fx, ship, Vector3(0.0, 0.12, 0.0), Vector3(0.0, 0.0, 2.5))
		_check(ship.hull.rcs_mouths_authored and lift_skips == 4 and view.puff_emitted_count == 0 and from.is_empty()
			and ship.recoil_rcs_count == 0 and _rcs_took(ship, "skip") - lift_skips == 2 and _rcs_took(ship, "ray") == 0,
			"%s with malformed vents fires nothing and counts every skip (lift %d, all %d)" % [code, lift_skips, _rcs_took(ship, "skip")])
		_drop(fx, rec)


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
