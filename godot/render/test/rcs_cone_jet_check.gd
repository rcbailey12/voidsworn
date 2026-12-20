extends SceneTree
# Issue 2042 item 1: directional RCS cone-jet kit check (headless).
# Verifies that ShipView's RCS puffs use the shared SH.RCS_JET directional cone-jet shader
# (hot core, soft wash, quick fade, fog_disabled), faction tinted from fx/faction_looks.json,
# keeping Glasswright non-mechanical (prismatic vane flare, no white cold gas), Chorus organic
# (no metal sparks), Eclipse strictly violet (no green, no orange), and anchored to the moving hull.

const GUARD := preload("res://tools/ci/check_guard.gd")
const SV := preload("res://render/ship_view.gd")
const SH := preload("res://fx/fx_shaders.gd")
const TP := preload("res://fx/thrust_profile.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const FX := preload("res://fx/fx.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "rcs_cone_jet_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)


func _live_jet(view: SV) -> MeshInstance3D:
	# The emitter skips allocations in headless, so attach the same live jet and its regular puff entry.
	var jet := SV.build_rcs_jet("sunward", Vector3.RIGHT, 2.0, 0.4, 1.1, 0.8, 0.5)
	jet.top_level = true
	view.add_child(jet)
	view.puffs.append({"n": jet, "rcs": true, "t": 0.0, "life": 0.35,
		"nozzle": Vector3.ZERO, "out": Vector3.RIGHT})
	return jet


func _death_and_warmup(world: Node3D, view: SV) -> void:
	view.ring = MeshInstance3D.new()
	view.add_child(view.ring)
	view.hull = Node3D.new()
	view.add_child(view.hull)
	var jet := _live_jet(view)
	var ship := FX_SHIP.new()
	ship.root = view
	ship.hide_live_hull()
	_check(view.visible and view.puffs.is_empty() and not jet.visible and jet.is_queued_for_deletion(),
		"M3: hiding a broken hull removes its top-level jet before the next draw")
	await process_frame
	view.puffs.clear()
	jet = _live_jet(view)
	view.die(true)
	_check(view.visible and view.puffs.is_empty() and not jet.visible and jet.is_queued_for_deletion(),
		"M3: the fallback wreck never keeps a live jet")
	view.dead = false
	await process_frame
	view.puffs.clear()
	jet = _live_jet(view)
	view.dead = true
	_check(view.puffs.is_empty() and not jet.visible and jet.is_queued_for_deletion(),
		"M3: direct battle death flags clear the live jet immediately")

	var cam := Camera3D.new()
	world.add_child(cam)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "low", "seed": 2214, "camera": cam})
	await fx.warmup(cam, 0)
	var warm := fx.get_node_or_null("fx_warmup")
	var jet_meshes: Array[Mesh] = []
	if warm != null:
		for node in warm.get_children():
			if node is MeshInstance3D and node.material_override is ShaderMaterial and node.material_override.shader.code == SH.RCS_JET:
				jet_meshes.append(node.mesh)
	_check(jet_meshes == [SV._rcs_quad_mesh()], "M3: warmup submits the live indexed RCS mesh, not a BoxMesh")


func _run() -> void:
	# 1. Shared shader contract
	_check(SH.RCS_JET.contains("fog_disabled") and SH.RCS_JET.contains("blend_add"),
		"SH.RCS_JET ignores fog and uses additive blending")
	_check(SH.RCS_JET.contains("cross(wdir, CAMERA_POSITION_WORLD - wp)"),
		"SH.RCS_JET orients its cone along the 3D jet direction toward the camera")
	_check(SH.RCS_JET.contains("core_col") and SH.RCS_JET.contains("wash_col") and SH.RCS_JET.contains("smoothstep(0.45, 1.0, u)"),
		"SH.RCS_JET carries hot core, soft wash and quick fade")
	_check(SH.RCS_JET.contains("uniform float jet_kind") and SH.RCS_JET.contains("instance uniform vec3 jet_dir")
		and SH.RCS_JET.contains("instance uniform float age_u") and SH.RCS_JET.contains("instance uniform vec3 core_col")
		and SH.RCS_JET.contains("instance uniform vec3 wash_col"),
		"SH.RCS_JET shares jet_kind per material and puts per-puff state in instance uniforms")

	# 2. Faction palettes come from faction_looks.json, share one material per jet_kind, and preserve approved faction looks
	var expected_kind := {"sunward": 0, "meridian": 0, "hullbreakers": 0, "glasswrights": 1, "chorus": 2, "eclipse": 3}
	var washes := {}
	var kind_mats := {}
	for fac in expected_kind:
		var pal: Dictionary = TP.palette(fac)
		var core: Color = pal["core"]
		var wash: Color = pal["wash"]
		var kind := int(pal["kind"])
		_check(kind == int(expected_kind[fac]), "%s uses RCS mode %d (got %d)" % [fac, int(expected_kind[fac]), kind])
		washes[fac] = wash
		var mi := SV.build_rcs_jet(fac, Vector3(0, 0, 1), 2.4, 0.45, 1.3, 0.9, 0.25)
		var mi2 := SV.build_rcs_jet(fac, Vector3(1, 0, 0), 1.8, 0.35, 0.9, 0.7, 0.75)
		_check(mi is MeshInstance3D and mi.mesh == SV._rcs_quad_mesh(), "%s builds shared cone-jet mesh" % fac)
		_check(mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "%s casts no shadows" % fac)
		var mat := mi.material_override as ShaderMaterial
		_check(mat != null and mat.shader != null and mat.shader.code == SH.RCS_JET, "%s uses shared SH.RCS_JET shader" % fac)
		_check(mi.material_override == mi2.material_override, "%s shares one ShaderMaterial across puffs" % fac)
		if kind_mats.has(kind):
			_check(kind_mats[kind] == mat, "%s reuses the same shared ShaderMaterial for jet_kind %d" % [fac, kind])
		else:
			kind_mats[kind] = mat
		_check(is_equal_approx(float(mat.get_shader_parameter("jet_kind")), float(kind)), "%s sets jet_kind uniform" % fac)
		var c_u: Vector3 = mi.get_instance_shader_parameter("core_col")
		var w_u: Vector3 = mi.get_instance_shader_parameter("wash_col")
		_check(c_u.is_equal_approx(Vector3(core.r, core.g, core.b)), "%s passes faction core_col as instance uniform" % fac)
		_check(w_u.is_equal_approx(Vector3(wash.r, wash.g, wash.b)), "%s passes faction wash_col as instance uniform" % fac)
		_check(not (mi.get_instance_shader_parameter("jet_dir") as Vector3).is_equal_approx(mi2.get_instance_shader_parameter("jet_dir") as Vector3),
			"%s keeps per-puff jet_dir independent on the shared material" % fac)
		mi.free()
		mi2.free()
	var distinct_mats := {}
	for k in kind_mats:
		distinct_mats[(kind_mats[k] as Object).get_instance_id()] = true
	_check(distinct_mats.size() == 4, "all 4 RCS jet kinds have their own distinct shared ShaderMaterial (%d)" % distinct_mats.size())

	# Faction look invariants
	var ithar_pal: Dictionary = TP.palette("glasswrights")
	_check(str(ithar_pal["style"]) == "glint" and int(ithar_pal["kind"]) == 1,
		"Glasswrights keep non-mechanical prismatic flare (no white cold gas)")
	_check((ithar_pal["wash"] as Color).is_equal_approx(FLOOK.engine("glasswrights")),
		"Glasswright wash reads the stored engine colour (pearl silver, issue 3904) from faction_looks.json")
	var chorus_pal: Dictionary = TP.palette("chorus")
	_check(str(chorus_pal["style"]) == "pulse" and int(chorus_pal["kind"]) == 2 and int(TP.of("chorus")["sparks"]) == 0,
		"Chorus keeps organic pulse with no metal sparks")
	_check((chorus_pal["wash"] as Color).is_equal_approx(FLOOK.engine("chorus")),
		"Chorus wash reads organic engine colour from faction_looks.json")
	var ec_pal: Dictionary = TP.palette("eclipse")
	var ec_c: Color = ec_pal["core"]
	var ec_w: Color = ec_pal["wash"]
	_check(ec_c.b > ec_c.r and ec_c.r > ec_c.g and ec_w.b > ec_w.r and ec_w.r > ec_w.g,
		"Eclipse RCS palette stays strictly violet (no green, no orange)")
	_check(not (washes["sunward"] as Color).is_equal_approx(washes["meridian"] as Color)
		and not (washes["meridian"] as Color).is_equal_approx(washes["hullbreakers"] as Color),
		"Mechanical gas factions get distinct faction-tinted washes")

	# 3. Anchored stepping and expiry in ShipView._puffs_step
	var world := Node3D.new()
	root.add_child(world)
	var sv := SV.new()
	world.add_child(sv)
	sv.set_process(false)
	sv.fac = "meridian"
	sv.tp = TP.of("meridian")
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var local_at := Vector3(4.0, 0.2, 1.5)
	var local_dir := Vector3(0.0, 0.0, 1.0)
	var jet := SV.build_rcs_jet("meridian", local_dir, 2.5, 0.5, 1.4, 0.9, 0.1)
	var jet_b := SV.build_rcs_jet("sunward", Vector3(1.0, 0.0, 0.0), 2.0, 0.4, 1.1, 0.8, 0.5)
	_check(jet.material_override == jet_b.material_override,
		"simultaneous puffs of the same jet_kind share one ShaderMaterial")
	jet.top_level = true
	jet_b.top_level = true
	sv.add_child(jet)
	sv.add_child(jet_b)
	jet.global_position = sv.to_global(local_at)
	jet_b.global_position = sv.to_global(Vector3(-4.0, 0.2, -1.5))
	sv.puffs.append({"n": jet, "rcs": true, "t": 0.0, "life": 0.25, "style": "gas",
		"nozzle": local_at, "out": local_dir})
	sv.puffs.append({"n": jet_b, "rcs": true, "t": 0.1, "life": 0.4, "style": "gas",
		"nozzle": Vector3(-4.0, 0.2, -1.5), "out": Vector3.RIGHT})
	sv.position = Vector3(10.0, 0.0, -3.0)
	sv.rotation.y = PI * 0.5
	sv.set_band(4.5)
	sv.hull.basis = Basis(Vector3.RIGHT, 0.12)
	sv._puffs_step(0.1)
	_check(is_equal_approx(float(jet.get_instance_shader_parameter("age_u")), 0.4)
		and is_equal_approx(float(jet_b.get_instance_shader_parameter("age_u")), 0.5),
		"stepping advances per-puff age_u independently via instance uniforms")
	_check(jet.global_position.is_equal_approx(sv.hull.to_global(local_at)),
		"cone jet stays anchored as the hull moves, turns, banks and changes bands")
	var expected_dir := sv.hull.global_transform.basis.orthonormalized() * local_dir
	_check((jet.get_instance_shader_parameter("jet_dir") as Vector3).is_equal_approx(expected_dir),
		"cone jet direction rotates with the hull via instance uniform")
	sv._puffs_step(0.35)
	_check(sv.puffs.is_empty(), "cone jets free cleanly once their quick fade finishes")
	await _death_and_warmup(world, sv)

	world.queue_free()
	await process_frame
	kind_mats.clear()
	FX.clear_static()
	var mesh_ref := weakref(SV._rcs_quad_mesh())
	var mat_ref := weakref(SV._rcs_jet_mat(0))
	SV.clear_static()
	_check(mesh_ref.get_ref() == null and mat_ref.get_ref() == null and SV._rcs_mats.is_empty(),
		"ShipView.clear_static releases the shared RCS cone-jet mesh and materials")
	print("RCS_CONE_JET_CHECK %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
