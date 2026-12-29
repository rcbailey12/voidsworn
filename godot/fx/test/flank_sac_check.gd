extends SceneTree

# CI uses a small stand-in; pass the private stage 7 GLB to check Blender's import too.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const WW := preload("res://fx/weapon_weight.gd")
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
	for i in 2:
		var hp := Node3D.new()
		# The installed two-slot export predates the split between the bow weapons.
		hp.name = "hp_w1_bioplasma_F_%d" % i
		hp.position = Vector3(0.5, 0, -0.1 if i == 0 else 0.1)
		hp.rotation.y = -PI / 2.0
		scene.add_child(hp)
	for i in 6:
		var mount := Node3D.new()
		mount.name = "turret_%d" % i
		mount.position = Vector3((floorf(i * 0.5) - 1.0) * 0.3, 0.0, -0.25 if i % 2 == 0 else 0.25)
		mount.rotation.y = 0.0 if i % 2 == 0 else PI
		mount.set_meta("extras", {"skin_bone": "SacAim", "skin_yaw": 32.0,
			"skin_contact": [0.0, 0.0, -0.045], "skin_normal": [0.0, 0.0, -1.0], "flank_seat": i + 1})
		scene.add_child(mount)
		var mouth := Node3D.new()
		mouth.name = "hp_w0_tendril_T_%d" % i
		mouth.position.z = -0.06
		mouth.set_meta("extras", {"radius": 0.02})
		mount.add_child(mouth)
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
	fx.add_ship("B21_11", body, {"faction": "chorus", "cls": "Cruiser", "code": "B21_11"})
	var s = fx.ship("B21_11")
	var h = s.hull
	_check(h.flank_sacs.size() == 6 and h.points["gun"].size() == 8, "six fitted sac mouths and two bow throats import")
	var muzzles := {}
	for muzzle in scene.find_children("hp_w*_F_*", "Node3D", true, false):
		muzzles[muzzle] = (muzzle as Node3D).global_transform
	_check(muzzles.size() == 2, "both bow throats are fitted")
	for slot in [1, 2]:
		var weapon := "tendril" if slot == 1 else "bioplasma"
		var shots: Array = h.guns(slot, weapon, h.core + Vector3.RIGHT * 40.0, 2)
		var side := -1.0 if slot == 1 else 1.0
		for shot in shots:
			_check(shot.get("src") == "hp" and not shot.has("tur") and (shot["p"] as Vector3).z * side > 0.0,
				weapon + " fires from its own fixed bow throat")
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
		var sockets: Array = mount["mouth_nodes"]
		_check(sockets.size() == 1 and int(mount["seat"]) == k + 1, "each sac owns one numbered socket")
		if sockets.is_empty():
			continue
		var socket: Node3D = sockets[0][0]
		var mouth_rest := socket.global_transform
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
			var lead: float = h.turret_need(k, target, t)
			var aim: Dictionary = h.turret_aim(k, target, t)
			_check(is_equal_approx(float(aim.yaw), side * float(mount["skin_yaw"])) and aim.clamped, "sac stops at the authored limit")
			_check(is_equal_approx(float(aim.arrive) - t, lead), "battle pre-aim uses the time to the flex limit")
			h.turret_step(float(aim.arrive))
			_check(pivot.transform == base and rig.get_bone_pose(fixed) == bind_anchor, "pivot and outer rim joint stay fixed")
			var joint := rig.get_bone_global_pose(bone)
			var core_delta := rig.global_transform * joint * bind_joint.affine_inverse() * rig.global_transform.affine_inverse()
			var expected: Transform3D = body.global_transform * h.flank_delta(k) * body.global_transform.affine_inverse()
			_check(core_delta.is_equal_approx(expected), "imported aim bone matches the drawn crown transform")
			_check(socket.global_transform.is_equal_approx(core_delta * mouth_rest), "muzzle position and aim follow the real bone")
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
			_check(socket.global_transform.is_equal_approx(mouth_rest), "mouth returns to rest with the skin")
	for muzzle in muzzles:
		_check((muzzle as Node3D).global_transform == muzzles[muzzle], "the rig never moves a separate bow throat")
	for side in [-1.0, 1.0]:
		var target := Vector3(40.0, 0.0, side * 40.0)
		var picked: Array = h.gun_turrets(0, "tendril", target, 4)
		var shots: Array = h.guns(0, "tendril", target, 4)
		_check(picked.size() == 3 and shots.size() == 4, "the near flank supplies all four shots by cycling its three mouths")
		for shot in shots:
			_check(shot.get("src") == "hp" and int(shot.get("tur", -1)) in picked and (shot["p"] as Vector3).z * side > 0.0,
				"aim selection and firing agree on a muzzle on the target's side")
	# Acid Thorns have the rules' all-around T arc, including the bow and stern.
	for end in ["fore", "aft"]:
		var target: Vector3 = h.core + Vector3.RIGHT * (40.0 if end == "fore" else -40.0)
		var picked: Array = h.gun_turrets(0, "tendril", target, 4)
		var shots: Array = h.guns(0, "tendril", target, 4)
		_check(not picked.is_empty() and shots.size() == 4, "%s centreline has a full volley from sac mouths" % end)
		for shot in shots:
			var k := int(shot.get("tur", -1))
			if shot.get("src") != "hp" or k not in picked or k not in h.flank_sacs:
				_check(false, "%s centreline shot uses a fitted sac mouth" % end)
				continue
			var limit: float = h.turrets[k]["skin_yaw"]
			var want: float = h._want_yaw(k, target)
			_check(shot.clamped and is_equal_approx(float(shot.yaw), clampf(want, -limit, limit)),
				"%s centreline shot holds the nearest flex limit" % end)
	var no_mount: Array = h.guns(-1, "unfitted", Vector3(40, 0, 40), 1)
	_check(no_mount == [{}] and int(h.attach_counts["gun"]["ray"]) == 0, "no plating fallback for a flank-skin gun")
	# Issue 5080: shared variants widen slot 1 tendril onto flank sacs and let fixed bioplasma fall back to plating.
	var aft_stbd: Vector3 = h.core + Vector3(-40.0, 0.0, 25.0)
	var s1_shots: Array = h.guns(1, "tendril", aft_stbd, 1)
	_check(s1_shots.size() == 1 and s1_shots[0].get("src") == "hp"
		and int(s1_shots[0].get("tur", -1)) in h.flank_sacs and ((s1_shots[0]["p"] as Vector3).z - h.core.z) > 0.0,
		"b_razor_s slot 1 tendril resolves aft shot to near-side flank sac")
	var skips_bio0: int = int(h.attach_counts.get("gun", {}).get("skip", 0))
	var bio_shots: Array = h.guns(0, "bioplasma", aft_stbd, 1)
	_check(bio_shots.size() == 1 and bio_shots[0].get("src") == "ray"
		and int(h.attach_counts.get("gun", {}).get("skip", 0)) == skips_bio0,
		"b_razor_e slot 0 bioplasma resolves aft shot to hull plating ray with 0 skips")
	for sac_k in h.flank_sacs:
		h.jam_turret(sac_k, 0.0, 0.0, t)
	var jammed_tendril: Array = h.guns(0, "tendril", aft_stbd, 1)
	_check(jammed_tendril == [{}], "jamming all flank sacs keeps slot 0 tendril skipped (no plating fallback)")
	for sac_k in h.flank_sacs:
		h.unjam_turret(sac_k, t)
	h.turret_step(t)
	_check_rupture_fallback(fx, s, t)
	print("%s flank sac check (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	fx.release()
	world.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)


func _check_rupture_fallback(fx, s, t: float) -> void:
	OS.set_environment("VS_LAYER_SPLIT", "all,scorch")   # issue 3123: "all" leaves scorch out
	LAYERS.reset()
	var h = s.hull
	if h.flank_sacs.is_empty():
		return
	var k: int = h.flank_sacs[0]
	var axes: Transform3D = h.turrets[k]["xf"]
	var target := axes * (Basis(Vector3.UP, deg_to_rad(65.0)) * Vector3.FORWARD * 50.0)
	var aim: Dictionary = h.turret_aim(k, target, t)
	fx.now = float(aim.arrive)
	h.turret_step(fx.now)
	var rest: Dictionary = h.flank_contact(k, true)
	var posed: Vector3 = h.flank_contact(k)["p"]
	_check(not posed.is_equal_approx(rest.p), "the fatal hit tests a shifted crown")
	var p: Vector3 = s.to_world(rest.p)
	var n: Vector3 = s.dir_world(rest.n)
	WEAP._rupture_hit(fx, s, {"p": p, "n": n, "lp": rest.p, "ln": rest.n}, fx.now, -n, 1.0,
		"auto", DEATH.rupture_palette(s), WW.Severity.KILL, 11.0)
	fx.death("B21_11")
	fx.step(0.0)
	var leak := fx.find_child("Rupture_tell", false, false) as MeshInstance3D
	var origin := DEATH.rupture_pose(s) * posed
	_check(leak != null and leak.global_position.is_equal_approx(origin),
		"a fatal hit without explicit contact leaks from the posed sac mouth")
