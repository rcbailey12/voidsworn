extends SceneTree

# Pass private stage 7 GLBs after --. No installed asset is needed or changed.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const VIEW := preload("res://render/ship_view.gd")
const WEAPONS := preload("res://fx/fx_weapons.gd")
const WING := preload("res://render/squadron_wing.gd")
const PICKS := {"I15_11": [1, 2], "I8_37": [3, 2], "I16_11": [1, 1], "ithar_GV2": [1, 0]}
var failures := 0


func _init() -> void:
	GUARD.arm(self, "glasswright_weapon_check")
	_run.call_deferred()


func _require(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", message)


func _run() -> void:
	var paths := OS.get_cmdline_user_args()
	_require(not paths.is_empty(), "pass private stage 7 GLBs after --")
	for path in paths:
		await _ship(path)
	print("%s Glasswright weapons (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


func _ship(path: String) -> void:
	var code := path.get_file().get_basename()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if not PICKS.has(code) or doc.append_from_file(path, state) != OK:
		_require(false, "could not import " + path)
		return
	var world := Node3D.new()
	root.add_child(world)
	var body := Node3D.new()
	world.add_child(body)
	var asset := doc.generate_scene(state) as Node3D
	if PICKS[code][1] > 0:
		var view := VIEW.new()
		view.hull = Node3D.new()
		view.add_child(view.hull)
		view.hull.add_child(asset)
		body.add_child(view)
		view.set_process(false)
		view.a4 = true
		view.fac = "ithar"
		view.L = 17.3
		view.code = code
		view._collect(view.hull)
		view._fit()
		_require(is_equal_approx(view.hull.scale.x, 17.3), code + " uses the old length-one fit envelope")
	else:
		body.add_child(asset)
		asset.scale = Vector3.ONE * 1.6
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "shake": 0.0})
	fx.add_ship("A", body, {"faction": "ithar", "cls": "Cruiser", "code": code})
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
	for pt in fixed:
		var target := (pt["p"] as Vector3) + Vector3(30.0, 0.0, 0.0)
		var out: Array = h.guns(int(pt["slot"]), "pulsar", target, 1)
		_require(out.size() == 1 and out[0].has("iris") and out[0]["p"] == pt.get("iris_p"), code + " fixed fire comes from the bow skin")
		if out.size() != 1 or not out[0].has("iris"):
			continue
		var blades: MeshInstance3D = out[0]["iris"]
		var key := blades.find_blend_shape_by_name(&"IrisOpen")
		_require(h.drops_from_wreck(blades, body), code + " iris blades leave the wreck whole")
		h.iris_fire(blades, 100.0)
		h.turret_step(99.8)
		_require(is_zero_approx(blades.get_blend_shape_value(key)), code + " iris shut before the shot")
		h.turret_step(100.0)
		_require(is_equal_approx(blades.get_blend_shape_value(key), 1.0), code + " iris open at the shot")
		h.turret_step(100.4)
		_require(is_zero_approx(blades.get_blend_shape_value(key)), code + " iris closes after the shot")
	for mi in ship.meshes:
		if (mi as MeshInstance3D).skin != null:
			_require(h.drops_from_wreck(mi, body) and BREACH.is_moving_damage_mesh(ship, mi),
				code + " skinned weapon excluded from runtime cuts and dropped whole")
	for hp in old_frames:
		_require((hp as Node3D).global_transform == old_frames[hp], code + " hard point never moved")
	if code == "ithar_GV2":
		_strike_run(asset, fx)
	print(code, " checked ", h.flex_mounts.size(), " tracking mounts and ", fixed.size(), " bow apertures")
	world.queue_free()
	await process_frame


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
	file.store_string(JSON.stringify({"ships": {"ithar_GV2": {"cls": "Squadron", "faction": "ithar", "wing_role": "fighter"}}}))
	file.close()
	var old_dir := WING.ship_cache_dir
	var old_manifest := WING.ship_manifest_path
	WING.ship_cache_dir = folder
	WING.ship_manifest_path = manifest_path
	WEAPONS._craft_run(fx, "ithar", "fighter", Vector3.ZERO, Vector3(30, 0, 0), 0.0, 2.0, 1.6, {}, Vector3(20, 0, 20))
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
