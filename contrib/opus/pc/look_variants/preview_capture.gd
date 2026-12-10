extends RefCounted
# Copied only into the private #2894 look bench, after the preview cache is checked.

const ANCHORS := preload("res://bench/anchor_overlay.gd")
const PICTURE := preload("res://tools/picture_provenance.gd")
const SV := preload("res://render/ship_view.gd")
const WORLD_ROOT := preload("res://tools/ci/world_root.gd")
const PILOTS := {"B21_11": ["chorus", "Cruiser"], "I15_11": ["ithar", "Cruiser"]}
const CROP := Vector2i(410, 340)


func capture(bench) -> String:
	var rows: Array = bench.cfg.get("rows", [])
	if rows.size() != 1 or not PILOTS.has(rows[0].get("code")):
		return "preview capture requires exactly one of B21_11 and I15_11"
	var code: String = rows[0].code
	if bench.headless or PICTURE.capture_is_direction_check() or not bench.args.has("battle-grade"):
		return "preview proof needs a Forward+ renderer and battle grade"
	await bench._moment_world(false)
	bench.report["preview_region"] = str(bench.wld.setting["region"])
	if not bench.args.has("join-closeups"):
		return await ANCHORS.new().capture(bench, {code: PILOTS[code]})
	if (bench.cfg.get("cameras", []) as Array).map(func(c): return int(c)) != [26]:
		return "join crops require camera 26"
	var sites: Array = bench.cfg.get("join_targets", [])
	if sites.is_empty():
		return "no measured join targets for " + code
	bench._clear()
	var spec: Array = PILOTS[code]
	var view: SV = bench._ship("P", spec[0], spec[1], Vector3.ZERO, 0, code)
	var ship = bench.fx.ship("P")
	if view == null or ship == null or not WORLD_ROOT.at_game_size(ship, WORLD_ROOT.game_length(code, spec[1])):
		return "no game-sized preview " + code
	view.set_fallback_drive(0.0)
	var cam: Camera3D = bench.cam
	for site: Dictionary in sites:
		var target := _xyz(site.at)
		var outward := (view.hull.global_basis * _xyz(site.eye)).normalized()
		var focus := view.hull.to_global(target)
		if not focus.is_finite() or not outward.is_finite() or outward.is_zero_approx():
			return "invalid join focus " + str(site.id)
		# Match the radius and native pixel scale of cam 26. Aim at the actual GLB
		# coordinate through ShipView's fit, including its centring and orientation.
		bench.cam.t = focus
		bench.cam.r = 26.0
		bench.cam.a = atan2(-outward.z, outward.x)
		bench.cam.b = clampf(acos(clampf(outward.y, -1.0, 1.0)), 0.04, PI - 0.04)
		bench.cam.snap()
		for i in 8:
			await bench._step()
		var frame: Image = bench._grab()
		if frame == null or frame.get_size() != Vector2i(1920, 1080):
			return "no native 1920 x 1080 frame for " + str(site.id)
		var centre := cam.unproject_position(focus)
		if centre.distance_to(Vector2(frame.get_size()) * 0.5) > 2.0:
			return "join focus did not land in the centre for " + str(site.id)
		var image: Image = bench._crop(frame, CROP, CROP)
		var file: String = "%s_%s.png" % [code, site.id]
		if PICTURE.save_png(image, bench.out.path_join(file), "pre-merge capture", true) != OK:
			return "could not save " + file
		bench.report.stills.append({"id": site.id, "code": code, "part": "join", "cam": 26, "file": file,
			"world_focus": [focus.x, focus.y, focus.z], "crop": [CROP.x, CROP.y]})
	return ""


func _xyz(a: Array) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))
