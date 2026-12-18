extends SceneTree

# Pass private stage 7 GLBs or the generated ship cache scenes after --.
# No installed asset is needed or changed.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const VIEW := preload("res://render/ship_view.gd")
const WEAPONS := preload("res://fx/fx_weapons.gd")
const WING := preload("res://render/squadron_wing.gd")
const SH := preload("res://fx/fx_shaders.gd")
const PICKS := {"I15_11": [1, 2], "I8_37": [3, 2], "I16_11": [1, 1], "ithar_GV2": [1, 0]}
var failures := 0


class RecordFX extends "res://fx/fx.gd":
	var fired: Array[Vector3] = []
	var glints: Array[Vector4] = []
	var harmonics := 0

	func flight_streak(p: Vector3, t: float, life: float, col: Color, i: float, length: float, w: float, kind: int, vel: Vector3,
			drag := 0.0, acc := 0.0, wpx := 0.0, lpx := 0.0, contact_at := 0.0) -> void:
		fired.append(p)
		super.flight_streak(p, t, life, col, i, length, w, kind, vel, drag, acc, wpx, lpx, contact_at)

	func spr(p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int, vel := Vector3.ZERO,
			drag := 0.0, spin := 0.0, acc := 0.0, px := 0.0, contact_at := 0.0) -> void:
		if kind in [12, 13, 18]:
			glints.append(Vector4(p.x, p.y, p.z, maxf(s0, s1) * unit))
		super.spr(p, t, life, col, i, s0, s1, kind, vel, drag, spin, acc, px, contact_at)

	func ring(p: Vector3, n: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int,
			speed := 0.0, drag := 0.0, px := 0.0, seed_override := -1.0) -> void:
		if kind == SH.RING_HARMONIC:
			harmonics += 1
		super.ring(p, n, t, life, col, i, s0, s1, kind, speed, drag, px, seed_override)


func _init() -> void:
	GUARD.arm(self, "glasswright_weapon_check")
	_run.call_deferred()


func _require(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", message)


func _run() -> void:
	var paths := OS.get_cmdline_user_args()
	_require(not paths.is_empty(), "pass private stage 7 GLBs or cache scenes after --")
	for path in paths:
		await _ship(path)
	print("%s Glasswright weapons (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


func _ship(path: String) -> void:
	var code := path.get_file().get_basename()
	var asset: Node3D
	if path.get_extension() == "scn":
		var packed := ResourceLoader.load(path, "PackedScene") as PackedScene
		if packed != null:
			asset = packed.instantiate() as Node3D
	else:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path, state) == OK:
			asset = doc.generate_scene(state) as Node3D
	if asset == null or not PICKS.has(code):
		_require(false, "could not import " + path)
		if asset != null:
			asset.free()
		return
	var world := Node3D.new()
	root.add_child(world)
	var body := Node3D.new()
	world.add_child(body)
	if PICKS[code][1] > 0:
		var view := VIEW.new()
		view.hull = Node3D.new()
		view.add_child(view.hull)
		view.hull.add_child(asset)
		body.add_child(view)
		view.set_process(false)
		view.a4 = true
		view.fac = "glasswrights"
		view.L = 17.3
		view.code = code
		view._collect(view.hull)
		view._fit()
		_require(is_equal_approx(view.hull.scale.x, 17.3), code + " uses the old length-one fit envelope")
	else:
		body.add_child(asset)
		asset.scale = Vector3.ONE * 1.6
	var fx := RecordFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "shake": 0.0})
	fx.add_ship("A", body, {"faction": "glasswrights", "cls": "Cruiser", "code": code})
	var ship = fx.ship("A")
	var h = ship.hull
	var fixed: Array = h.points["gun"].filter(func(p: Dictionary) -> bool: return not p.has("tur"))
	_require(h.flex_mounts.size() == PICKS[code][0] and h.flank_sacs.is_empty(), code + " fitted mounts")
	_require(fixed.size() == PICKS[code][1], code + " fixed Iris points")
	var old_frames: Dictionary = {}
	for hp in asset.find_children("hp_*", "Node3D", true, false):
		old_frames[hp] = (hp as Node3D).global_transform
	for k in h.flex_mounts:
		var t: Dictionary = h.turrets[k]
		var rig: Skeleton3D = t["rig"]
		var aim_bone: int = t["bone"]
		var fixed_bone := rig.find_bone("RibbonSkinAnchor")
		var rest := rig.get_bone_global_pose(aim_bone)
		var fixed_rest := rig.get_bone_pose(fixed_bone)
		var seat: Transform3D = t["xf"]
		var pt: Dictionary = h._first_muzzle(k)
		_require(not pt.is_empty() and t["full"] and absf(float(t["lo"]) - float(t["hi"])) == 360.0,
			code + " original T arc and fitted muzzle")
		if pt.is_empty():
			continue
		var at := 10.0
		for side in [-1.0, 1.0]:
			var angle := float(side) * 179.0
			var target := seat * (Basis(Vector3.UP, deg_to_rad(angle)) * Vector3.FORWARD * 50.0)
			var aim: Dictionary = h.turret_aim(k, target, at)
			h.turret_step(float(aim["arrive"]))
			_require(absf(wrapf(float(aim["yaw"]) - angle, -180, 180)) < 0.05 and not aim["clamped"],
				code + " aim at the edge of the full arc")
			_require(rig.get_bone_pose(fixed_bone) == fixed_rest, code + " fixed root")
			var bind_delta := rig.global_transform * rig.get_bone_global_pose(aim_bone) * rest.affine_inverse() * rig.global_transform.affine_inverse()
			var base: Dictionary = h.muzzle_at(pt, 0.)
			var drawn: Dictionary = h.muzzle_at(pt, float(aim["yaw"]))
			_require((bind_delta * (base["p"] as Vector3)).is_equal_approx(drawn["p"]), code + " FX muzzle follows the bone")
			h.turret_release(k, float(aim["arrive"]))
			at = float(aim["arrive"]) + 10.0
			h.turret_step(at)
			_require(rig.get_bone_global_pose(aim_bone).is_equal_approx(rest), code + " returns to bind pose")
		if code != "ithar_GV2":
			_tracking_fire(fx, ship, k, pt, 50.0)
		if code == "I8_37" and pt["weapon"] == "pulsar":
			_rear_turn(h, k, pt, 60.0)
	for pt in fixed:
		var target := (pt["p"] as Vector3) + Vector3(30.0, 0.0, 0.0)
		var out: Array = h.guns(int(pt["slot"]), "pulsar", target, 1)
		_require(out.size() == 1 and out[0].has("iris") and out[0]["p"] == pt.get("iris_p"), code + " fixed fire comes from the bow skin")
		if out.size() != 1 or not out[0].has("iris"):
			continue
		var blades: MeshInstance3D = out[0]["iris"]
		var key := blades.find_blend_shape_by_name(&"IrisOpen")
		var material := blades.get_active_material(0) as BaseMaterial3D
		_require(blades.is_visible_in_tree() and blades.global_basis.determinant() > 0.0 and blades.get_aabb().has_volume(),
			code + " " + str(blades.name) + " is visible and has a nonzero fitted mesh")
		_require(material != null and material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED,
			code + " " + str(blades.name) + " is opaque")
		_check_aperture(blades, key, ship.to_world(pt["iris_p"]))
		print("%s %s %s: visible=%s, width=%.3f, IrisOpen=%d" % [code, path.get_extension(), blades.name,
			blades.is_visible_in_tree(), blades.get_aabb().size.z * blades.global_basis.z.length(), key])
		_require(h.drops_from_wreck(blades, body), code + " iris blades leave the wreck whole")
		_iris_volley(fx, ship, pt)
	for mi in ship.meshes:
		if (mi as MeshInstance3D).skin != null:
			_require(h.drops_from_wreck(mi, body) and BREACH.is_moving_damage_mesh(ship, mi),
				code + " skinned weapon excluded from runtime cuts and dropped whole")
	for hp in old_frames:
		_require((hp as Node3D).global_transform == old_frames[hp], code + " hard point never moved: " + str(hp.name))
	if code == "ithar_GV2":
		_strike_run(asset, fx)
	print(code, " checked ", h.flex_mounts.size(), " tracking mounts and ", fixed.size(), " bow apertures")
	world.queue_free()
	await process_frame


func _tracking_fire(fx, ship, k: int, pt: Dictionary, at: float) -> void:
	var h = ship.hull
	var target: Vector3 = h.turret_xf(k, 68.0) * (Vector3.FORWARD * 45.0)
	var slot := int(pt["slot"])
	var weapon := str(pt["weapon"])
	var kind := "lance" if weapon == "pulsar" else ("flak" if weapon == "flak" else "battery")
	fx.now = at
	var world_target: Vector3 = ship.to_world(target)
	var opts := {"slot": slot, "weapon_id": weapon, "shots": [false]}
	var volley := WEAPONS._volley(fx, ship, ship.to_world(h.core), kind, null, world_target, opts)
	var shots: Array = volley.get("muzzles", [])
	_require(shots.size() == 1, "fitted slot %d fires" % slot)
	if shots.size() == 1:
		h.turret_step(at + float(volley["fires"][0]))
		var drawn: Dictionary = h.muzzle_at(pt, float(h.turrets[k]["yaw"]))
		_require(int(shots[0]["tur"]) == k and (shots[0]["p"] as Vector3).is_equal_approx(ship.to_world(drawn["p"])),
			"volley starts at its own turned muzzle")
	if weapon == "flak":
		var mount := WEAPONS._pd_mount(ship, world_target, at + 2.0)
		_require(mount.get("tur") == k and mount.get("src") == "hp", "intercept uses the fitted bud")
	h.jam_turret(k, 0.0, 0.0, at + 4.0)
	_require(h.guns(slot, weapon, target, 1, true, true) == [{}], "jammed mount does not borrow another socket or fire off plating")
	if weapon == "flak":
		_require(WEAPONS._pd_mount(ship, world_target, at + 4.0).is_empty(), "jammed point defence does not fire off plating")
	h.unjam_turret(k, at + 5.0)


func _rear_turn(h, k: int, pt: Dictionary, at: float) -> void:
	var rig: Skeleton3D = h.turrets[k]["rig"]
	var fixed: int = rig.find_bone("RibbonSkinAnchor")
	var root_pose := rig.get_bone_pose(fixed)
	var before: Dictionary = h.turret_aim(k, h.turret_xf(k, 165.0) * (Vector3.FORWARD * 50.0), at)
	var depart := float(before["arrive"])
	var after: Dictionary = h.turret_aim(k, h.turret_xf(k, -165.0) * (Vector3.FORWARD * 50.0), depart)
	_require(is_equal_approx(absf(float(after["yaw"]) - float(before["yaw"])), 30.0), "rear seam uses the short continuous turn")
	var previous: Vector3 = h.muzzle_at(pt, float(before["yaw"]))["p"]
	var radius := previous.distance_to((h.turrets[k]["xf"] as Transform3D).origin)
	for i in range(1, 61):
		h.turret_step(lerpf(depart, float(after["arrive"]), i / 60.0))
		var muzzle: Vector3 = h.muzzle_at(pt, float(h.turrets[k]["yaw"]))["p"]
		_require(previous.distance_to(muzzle) < radius * 0.025 and rig.get_bone_pose(fixed) == root_pose,
			"rear-seam muzzle stays continuous and its root stays fixed")
		previous = muzzle
	print("I8_37 O1 checked 60 consecutive rear-seam steps")


func _iris_volley(fx, ship, pt: Dictionary) -> void:
	var h = ship.hull
	fx.now = 0.0
	fx.glints.clear()
	fx.harmonics = 0
	var where: Vector3 = ship.to_world((pt["p"] as Vector3) + Vector3.RIGHT * 30.0)
	var volley := WEAPONS._volley(fx, ship, ship.to_world(h.core), "lance", null, where,
		{"slot": pt["slot"], "weapon_id": "pulsar", "shots": [false]})
	var fires: Array = volley.get("fires", [])
	_require(fires.size() == 1, "Iris fires its fixed volley")
	if fires.size() == 1:
		var blades: MeshInstance3D = pt["iris"]
		var key := blades.find_blend_shape_by_name(&"IrisOpen")
		var at := float(fires[0])
		for phase: Vector2 in [Vector2(-0.2, 0.0), Vector2(0.0, 1.0), Vector2(0.4, 0.0)]:
			h.turret_step(at + phase.x)
			_require(is_equal_approx(blades.get_blend_shape_value(key), phase.y),
				str(blades.name) + " follows the actual volley clock at " + str(phase.x))
		var width := blades.get_aabb().size.z * blades.global_basis.z.length()
		var muzzle: Vector3 = ship.to_world(pt["iris_p"])
		var cues := 0
		for glint: Vector4 in fx.glints:
			if Vector3(glint.x, glint.y, glint.z).distance_to(muzzle) < 2.0 * width:
				cues += 1
				_require(glint.w <= width * 0.36, "Iris cue fits within the moving leaves")
		_require(cues == 1, "Iris has one aperture-sized cue, without the legacy muzzle flare")
		_require(fx.harmonics == 0, "no charge hex or travelling hex at an Iris")
		fx.now += float(fires[0]) + 0.01
		fx._run_later()
		_require(fx.find_children("fx_weapon_flash*", "MeshInstance3D", true, false).is_empty(),
			"Iris does not spawn a muzzle flipbook puff")


func _check_aperture(blades: MeshInstance3D, key: int, muzzle: Vector3) -> void:
	# Inspect the runtime triangles, not just their slider value. The c60 bench
	# looks from above and broadside. Sample either side of the exact centre,
	# which is a tiny pinhole in the closed iris.
	var mesh := blades.mesh as ArrayMesh
	var centre := blades.to_local(muzzle)
	var width := blades.get_aabb().size.z
	var hits := [0, 0]
	for side: float in [-1.0, 1.0]:
		var view := Vector3(0.0, cos(0.98), sin(0.98) * side)
		var across := view.cross(Vector3.RIGHT)
		for offset: float in [-0.08, -0.04, 0.04, 0.08]:
			var eye := across * offset + view * 8.0
			for pose in 2:
				if _hits_iris(mesh, key, eye, -view, centre, width, pose == 1):
					hits[pose] += 1
	_require(hits[0] == 8 and hits[1] == 0, "%s closes and clears the projected c60 aperture: %s" % [blades.name, hits])
	print("%s c60 centre rays hit the visible petal mesh: closed=%d/8 open=%d/8" % [blades.name, hits[0], hits[1]])


func _hits_iris(mesh: ArrayMesh, key: int, eye: Vector3, ray: Vector3, centre: Vector3, width: float, opened: bool) -> bool:
	for si in mesh.get_surface_count():
		var surface := mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
		if opened:
			verts = mesh.surface_get_blend_shape_arrays(si)[key][Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = surface[Mesh.ARRAY_INDEX]
		for i in range(0, indices.size(), 3):
			# The export is length one. Use mouth widths so the tiny leaf
			# triangles are above Geometry3D's intersection epsilon.
			var a := (verts[indices[i]] - centre) / width
			var b := (verts[indices[i + 1]] - centre) / width
			var c := (verts[indices[i + 2]] - centre) / width
			var hit = Geometry3D.ray_intersects_triangle(eye, ray, a, b, c)
			if hit != null:
				return true
	return false


func _strike_run(asset: Node3D, fx) -> void:
	# Use a private cache to exercise the same loaded scene as an attack pass.
	var folder := "user://glasswright-strike-check"
	DirAccess.make_dir_recursive_absolute(folder)
	var scene := PackedScene.new()
	if scene.pack(asset) != OK or ResourceSaver.save(scene, folder.path_join("ithar_GV2.scn")) != OK:
		_require(false, "pack the private Starling")
		return
	var manifest_path := folder.path_join("manifest.json")
	var file := FileAccess.open(manifest_path, FileAccess.WRITE)
	if file == null:
		_require(false, "write the private Starling manifest")
		return
	file.store_string(JSON.stringify({"ships": {"ithar_GV2": {"cls": "Squadron", "faction": "glasswrights", "wing_role": "fighter"}}}))
	file.close()
	var old_dir := WING.ship_cache_dir
	var old_manifest := WING.ship_manifest_path
	WING.ship_cache_dir = folder
	WING.ship_manifest_path = manifest_path
	WEAPONS._craft_run(fx, "glasswrights", "fighter", Vector3.ZERO, Vector3(30, 0, 0), 0.0, 2.0, 1.6, {}, Vector3(20, 0, 20))
	WING.ship_cache_dir = old_dir
	WING.ship_manifest_path = old_manifest
	var run: Dictionary = fx.dstate["craft_runs"][0]
	_require(run.has("gun"), "the flying Starling uses the fitted G1 joint")
	if not run.has("gun"):
		return
	for i in 25:
		fx.now = 0.04 * i
		WEAPONS._craft_update(fx, 0.04)
	var gun = run["gun"]
	_require(absf(float(gun.turrets[gun.flex_mounts[0]]["yaw"])) > 10.0, "the Starling tracks during a strike pass")
	var shot_at: Vector3 = WEAPONS._craft_muzzle(run)
	run["shots"].append({"at": fx.now, "stop": 0.0, "col": Color.WHITE, "power": 1.0, "length": 1.0, "width": 0.2})
	var previous: int = fx.fired.size()
	WEAPONS._craft_shots(fx, run)
	_require(fx.fired.size() == previous + 1 and (fx.fired[-1] as Vector3).is_equal_approx(shot_at),
		"the Starling fires from the posed G1 muzzle in flight")
