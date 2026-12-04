extends SceneTree

# CI uses a small stand-in; pass the private stage 7 GLB to check Blender's import too.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "flank_sac_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _fixture() -> Node3D:
	var scene := Node3D.new()
	var plating := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.0, 0.3, 0.5)
	var rigid := ArrayMesh.new()
	rigid.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	plating.mesh = rigid
	scene.add_child(plating)
	var core := Node3D.new()
	core.name = "hp_core"
	scene.add_child(core)
	for i in 5:
		var hp := Node3D.new()
		hp.name = "hp_w0_tendril_T_%d" % i
		scene.add_child(hp)
	for i in 6:
		var mount := Node3D.new()
		mount.name = "turret_%d" % i
		mount.position = Vector3((floorf(i * 0.5) - 1.0) * 0.3, 0.0, -0.25 if i % 2 == 0 else 0.25)
		mount.rotation.y = 0.0 if i % 2 == 0 else PI
		mount.set_meta("extras", {"skin_bone": "SacAim", "skin_yaw": 32.0,
			"skin_contact": [0.0, 0.0, -0.045], "skin_normal": [0.0, 0.0, -1.0]})
		scene.add_child(mount)
		var rig := Skeleton3D.new()
		rig.name = "Rig"
		rig.add_bone("SacSkinAnchor")
		rig.add_bone("SacAim")
		mount.add_child(rig)
		var lobe := MeshInstance3D.new()
		box = BoxMesh.new()
		box.size = Vector3(0.14, 0.14, 0.12)
		var arrays := box.get_mesh_arrays()
		var bones := PackedInt32Array()
		var weights := PackedFloat32Array()
		for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			bones.append_array(PackedInt32Array([1 if v.z < 0.0 else 0, 0, 0, 0]))
			weights.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))
		arrays[Mesh.ARRAY_BONES] = bones
		arrays[Mesh.ARRAY_WEIGHTS] = weights
		var skin_mesh := ArrayMesh.new()
		skin_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		lobe.mesh = skin_mesh
		lobe.skin = rig.create_skin_from_rest_transforms()
		lobe.skeleton = NodePath("..")
		rig.add_child(lobe)
	return scene


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var st := GLTFState.new()
	var doc := GLTFDocument.new()
	if not args.is_empty() and (args.size() != 1 or doc.append_from_file(args[0], st) != OK):
		push_error("Pass the private B21_11.glb after --")
		quit(1)
		return
	var world := Node3D.new()
	root.add_child(world)
	var scene := doc.generate_scene(st) as Node3D if not args.is_empty() else _fixture()
	var body := Node3D.new()
	world.add_child(body)
	body.add_child(scene)
	scene.scale = Vector3.ONE * 17.3
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "shake": 0.0})
	fx.add_ship("A", body, {"faction": "chorus", "cls": "Cruiser", "code": "B21_11"})
	var s = fx.ship("A")
	var h = s.hull
	_check(h.flank_sacs.size() == 6 and h.points["gun"].size() == 5, "six visual sacs and five unchanged gun points import")
	var muzzles := {}
	for muzzle in scene.find_children("hp_w*", "Node3D", true, false):
		muzzles[muzzle] = (muzzle as Node3D).global_transform
	var kept := 0
	for mesh in s.meshes:
		var mi := mesh as MeshInstance3D
		if mi.skin == null:
			_check(not h.drops_from_wreck(mi, body), "rigid hull stays in wreck input")
			continue
		kept += 1
		_check(h.drops_from_wreck(mi, body) and BREACH.is_moving_damage_mesh(s, mi), "skinned sac is whole and never gathered for a cut")
	var gathered: Array = BREACH.gather(s)
	_check(kept == 6 and not gathered.any(func(row: Dictionary) -> bool: return (row["mi"] as MeshInstance3D).skin != null),
		"the live rebuild gathers no skin")
	var t := 1.0
	for k in h.flank_sacs:
		var mount: Dictionary = h.turrets[k]
		var pivot: Node3D = mount["node"]
		var rig: Skeleton3D = mount["rig"]
		var bone: int = mount["bone"]
		var fixed := rig.find_bone("SacSkinAnchor")
		var base := pivot.transform
		var rest := rig.get_bone_pose_rotation(bone)
		var bind_anchor := rig.get_bone_pose(fixed)
		var axes: Transform3D = mount["xf"]
		var bind_joint := rig.get_bone_global_pose(bone)
		for side in [-1.0, 1.0]:
			var target := axes * (Basis(Vector3.UP, deg_to_rad(side * 65.0)) * Vector3.FORWARD * 50.0)
			var aim: Dictionary = h.turret_aim(k, target, t)
			_check(is_equal_approx(float(aim.yaw), side * float(mount["skin_yaw"])) and aim.clamped, "sac stops at the authored limit")
			h.turret_step(float(aim.arrive))
			_check(pivot.transform == base and rig.get_bone_pose(fixed) == bind_anchor, "pivot and outer rim joint stay fixed")
			var joint := rig.get_bone_global_pose(bone)
			var core_delta := rig.global_transform * joint * bind_joint.affine_inverse() * rig.global_transform.affine_inverse()
			var expected: Transform3D = body.global_transform * h.flank_delta(k) * body.global_transform.affine_inverse()
			_check(core_delta.is_equal_approx(expected), "imported aim bone matches the drawn crown transform")
			if mount.has("contact"):
				var at: Vector3 = axes * (mount["contact"] as Vector3)
				_check(not s._clear_of_turrets(at, h.L * 0.05), "a crown cannot host a runtime hole")
				s.set_meta("death_kill", {"contact": at})
				_check(h.flank_contact_near(at) == k and DEATH._rupture_anchor(s) == h.flank_contact(k),
					"the rupture anchor follows the posed crown")
			h.turret_release(k, float(aim.arrive))
			t = float(aim.arrive) + 2.0
			h.turret_step(t)
			_check(rest.is_equal_approx(rig.get_bone_pose_rotation(bone)), "sac returns to rest")
	for muzzle in muzzles:
		_check((muzzle as Node3D).global_transform == muzzles[muzzle], "the rig never moves a gun hard point")
	print("%s flank sac check (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	world.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)
