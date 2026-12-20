extends SceneTree
# Issue 4169 (issue 3065 Layer 1): hull detail without a new shader.
#   1. Every faction has its own tile size (4 to 5 game units), and its two detail maps have no direction, no line or grid,
#      and marks of 0.04 to 0.15 units, so nothing reads as wallpaper from the battle camera.
#   2. bake_plates (render/build_assets.gd) tones real plates 0.86 to 1.0 in COLOR_0, soots only near drives and muzzles,
#      mirrors port and starboard (R256), leaves authored colours, joints, glow, rooms and every Chorus hull alone, keeps
#      UVs and levels of detail as they were, survives a save, and gives the same colours when it runs again.
#   3. The look signature of a build changes with the plate method, so old builds are baked again.
#   4. The Eclipse stays at least as bright as before (issue 362), and no faction loses more than 1.5 percent.
#   5. look_bench.gd's matched Cycles camera puts a hull point on the same pixel as Godot's camera.
#   6. The relief probe's verdict (trim_relief_probe.gd): one wreck chunk under half the relief or with no coverage, or a
#      timeout, is a FAIL.
#   godot --headless --path godot --script res://render/test/trim_layer1_check.gd
const GUARD = preload("res://tools/ci/check_guard.gd")
const BA := preload("res://render/build_assets.gd")
const BENCH := preload("res://bench/look_bench.gd")
const LOOK := preload("res://render/look.gd")
const PROBE := preload("res://render/test/trim_relief_probe.gd")

# How bright each faction's grain layer drew before issue 4169 (the mean of 1 - share + share * grain).
const OLD_LAYER := {"sunward": 0.858, "meridian": 0.929, "hullbreakers": 0.859, "chorus": 0.905, "glasswrights": 0.987, "eclipse": 0.935}
const K := 14.5   # game units per model unit of the fixture ship
const DRIVE := Vector3(-0.5, 0.0, 0.0)
const MUZZLE := Vector3(0.42, 0.05, 0.085)

var fails := 0


func _init() -> void:
	GUARD.arm(self, "trim_layer1_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("TRIM LAYER 1 FAIL: " + what)


func _run() -> void:
	_tiles_and_maps()
	for fac in ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse"]:
		_plates(fac)
	_grown()
	_signature()
	_camera()
	_verdicts()
	print("TRIM LAYER 1 PASS" if fails == 0 else "TRIM LAYER 1 FAIL: %d" % fails)
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- tiles, maps and brightness

func _tiles_and_maps() -> void:
	var sizes := {}
	for fac: String in OLD_LAYER:
		var tiles := LOOK.tiles_of(fac)
		sizes[tiles] = true
		check(tiles >= 0.2 and tiles <= 0.25, "%s: one tile is 4 to 5 game units (%.3f tiles per unit)" % [fac, tiles])
		var maps := LOOK.detail_maps(fac)
		check(maps.size() == 3, fac + ": both detail maps load")
		if maps.size() != 3:
			continue
		var r := _relief((maps[1] as Texture2D).get_image(), 1.0 / tiles)
		check(r["aniso"] <= 1.2, "%s: relief has no direction (%.2f)" % [fac, r["aniso"]])
		check(r["line"] <= 0.3, "%s: relief has no line or grid across the tile (%.2f)" % [fac, r["line"]])
		check(r["size"] >= 0.04 and r["size"] <= 0.15, "%s: marks are 0.04 to 0.15 units (%.3f)" % [fac, r["size"]])
		# plate tone is 1 - span * roll^2, so its mean is 1 - span / 3
		var span := float(BA.PLATES[fac]["span"]) if BA.PLATES.has(fac) else 0.0
		var now := _layer((maps[0] as Texture2D).get_image(), float(maps[2])) * (1.0 - span / 3.0)
		var floor_at: float = OLD_LAYER[fac] * (1.0 if fac == "eclipse" else 0.985)
		check(now >= floor_at, "%s: keeps its brightness (%.3f, was %.3f)" % [fac, now, OLD_LAYER[fac]])
	check(sizes.size() == OLD_LAYER.size(), "every faction has its own tile size")
	check(is_equal_approx(LOOK.tiles_of("station"), LOOK.tiles_of("meridian")), "the station keeps the Directorate's grain")
	check(LOOK.V2["tiles"] is float, "the torn plate finish still reads one number (fx_hull.gd bind_plate)")


# Slopes of a normal map: how far one direction outweighs the other, the sharpest step from one whole row or column to the
# next (a seam or grid line; 0.4 to 5 on the maps before issue 4169 that had them, under 0.2 without), and the typical
# size of a mark in game units.
func _relief(img: Image, tile_u: float) -> Dictionary:
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGB8)
	var n := img.get_width()
	var data := img.get_data()
	var rows := PackedVector2Array()
	var cols := PackedVector2Array()
	rows.resize(n)
	cols.resize(n)
	var xx := 0.0
	var yy := 0.0
	var xy := 0.0
	var change := 0.0
	var old := Vector2.ZERO
	for y in n:
		for x in n:
			var o := (y * n + x) * 3
			var s := Vector2(data[o] / 127.5 - 1.0, data[o + 1] / 127.5 - 1.0)
			xx += s.x * s.x
			yy += s.y * s.y
			xy += s.x * s.y
			rows[y] += s
			cols[x] += s
			if x > 0:
				change += (s - old).length_squared()
			old = s
	var mid := (xx + yy) * 0.5
	var off := sqrt(pow((xx - yy) * 0.5, 2.0) + xy * xy)
	var worst := 0.0
	for line in [rows, cols]:
		for i in range(1, n):
			var step: Vector2 = (line[i] - line[i - 1]).abs()
			worst = maxf(worst, maxf(step.x, step.y) / n)
	# a wave w pixels long changes by (2 pi / w)^2 of its own power per pixel along its heading, half that along x on average
	var wave := TAU / sqrt(maxf(2.0 * change / maxf(xx + yy, 1e-9), 1e-9))
	return {"aniso": (mid + off) / maxf(mid - off, 1e-9), "line": worst / maxf(sqrt(mid) / n, 1e-9), "size": wave * 0.5 * tile_u / n}


func _layer(img: Image, share: float) -> float:
	if img.is_compressed():
		img.decompress()
	var sum := 0.0
	var count := 0
	for y in range(0, img.get_height(), 4):
		for x in range(0, img.get_width(), 4):
			sum += img.get_pixel(x, y).srgb_to_linear().get_luminance()
			count += 1
	return 1.0 - share + share * sum / count


# ---------------------------------------------------------------- plates

# Boxes as one surface: each box is a solid of six flat plates with hard edges. colour: "" none, "white" or "own".
func _boxes(list: Array, colour := "") -> Array:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b: AABB in list:
		var src := BoxMesh.new()
		src.size = b.size
		src.subdivide_width = 3
		src.subdivide_depth = 3
		st.append_from(src, 0, Transform3D(Basis.IDENTITY, b.get_center()))
	var a := st.commit_to_arrays()
	if colour != "":
		var c := PackedColorArray()
		for v in (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size():
			c.append(Color.WHITE if colour == "white" else Color((v % 7) / 7.0, 0.4, 0.2))
		a[Mesh.ARRAY_COLOR] = c
	return a


# A ship one unit long, bow +X: a spine, mirrored armour blocks, parts with a constant white COLOR_0, a joint with its own
# colours, glow and a room. One drive at the stern and one muzzle to starboard.
func _ship() -> Node3D:
	var armour: Array = [AABB(Vector3(-0.5, -0.02, -0.03), Vector3(1.0, 0.04, 0.06))]
	for i in 9:
		var size := Vector3(0.06 + 0.003 * i, 0.03 + 0.002 * i, 0.05)
		var at := Vector3(-0.46 + 0.1 * i, 0.02, 0.06)
		armour.append(AABB(at, size))
		armour.append(AABB(Vector3(at.x, at.y, -at.z - size.z), size))
	var am := ArrayMesh.new()
	var surfaces := [["X_hull", armour, ""], ["X_parts", [AABB(Vector3(0.1, 0.05, -0.02), Vector3(0.1, 0.03, 0.04))], "white"],
		["X_joint", [AABB(Vector3(0.3, 0.05, -0.02), Vector3(0.1, 0.03, 0.04))], "own"],
		["X_glow", [AABB(Vector3(0.0, 0.05, -0.02), Vector3(0.05, 0.03, 0.04))], ""],
		["X_inside_kit", [AABB(Vector3(-0.2, -0.01, -0.01), Vector3(0.1, 0.02, 0.02))], ""]]
	for si in surfaces.size():
		var lods := {0.05: PackedInt32Array([0, 1, 2])} if si == 0 else {}
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _boxes(surfaces[si][1], surfaces[si][2]), [], lods)
		var m := StandardMaterial3D.new()
		m.resource_name = surfaces[si][0]
		am.surface_set_material(si, m)
		am.surface_set_name(si, surfaces[si][0])
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = am
	root.add_child(mi)
	mi.owner = root
	for hp in [["hp_engine_1", "engine", DRIVE, 0.02], ["hp_gun_1", "gun", MUZZLE, 0.0]]:
		var nd := Node3D.new()
		nd.name = hp[0]
		nd.position = hp[2]
		nd.set_meta("extras", {"kind": hp[1], "radius": hp[3]})
		root.add_child(nd)
		nd.owner = root
	return root


func _mesh(ship: Node3D) -> ArrayMesh:
	return (ship.get_child(0) as MeshInstance3D).mesh as ArrayMesh


func _colours(ship: Node3D, si: int) -> PackedColorArray:
	var c: Variant = _mesh(ship).surface_get_arrays(si)[Mesh.ARRAY_COLOR]
	return c if c is PackedColorArray else PackedColorArray()


func _plates(fac: String) -> void:
	var rule: Dictionary = BA.PLATES[fac]
	var ship := _ship()
	var am := _mesh(ship)
	var before: Array = range(5).map(func(si: int) -> Array: return am.surface_get_arrays(si))
	var lods: Array = (am.get("_surfaces") as Array)[0].get("lods", [])
	var stat := BA.bake_plates(ship, fac, K)
	check(stat["surfaces"] == 2 and stat["authored"] == 0, "%s: the hull and its parts are plated, nothing else (%s)" % [fac, stat])
	check(float(rule["span"]) <= 0.14, fac + ": the plate rule stays within 0.86 to 1.0")
	_tones(fac, rule, am.surface_get_arrays(0))
	for si in [2, 3, 4]:
		check(am.surface_get_arrays(si) == before[si], "%s: surface %d (joint, glow, room) is untouched" % [fac, si])
	for si in [0, 1]:
		var now := am.surface_get_arrays(si)
		for part in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_INDEX]:
			check(now[part] == before[si][part], "%s: surface %d keeps its array %d" % [fac, si, part])
		check((am.surface_get_material(si) as BaseMaterial3D).vertex_color_use_as_albedo, "%s: surface %d draws its tone" % [fac, si])
	check(am.surface_get_name(0) == "X_hull" and am.surface_get_name(1) == "X_parts", fac + ": surfaces keep their names")
	check(not lods.is_empty() and (am.get("_surfaces") as Array)[0].get("lods", []) == lods, fac + ": levels of detail are kept")
	var first := [_colours(ship, 0), _colours(ship, 1)]
	BA.bake_plates(ship, fac, K)
	check(_colours(ship, 0) == first[0] and _colours(ship, 1) == first[1], fac + ": baking twice changes nothing")
	var other := _ship()
	BA.bake_plates(other, fac, K)
	check(_colours(other, 0) == first[0], fac + ": the same ship always gets the same plates")
	other.free()
	if fac == "sunward":
		_saved(ship, first)
	ship.free()


# The plated hull surface as drawn: its range away from the soot, the soot, one tone to a plate, and R256's mirror.
func _tones(fac: String, rule: Dictionary, a: Array) -> void:
	var pos: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var nor: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var col: PackedColorArray = a[Mesh.ARRAY_COLOR]
	var plate: PackedInt32Array = BA._surface_plates(a)["plate"]
	var low := 1.0
	var high := 0.0
	var drive := 1.0
	var muzzle := 1.0
	var tone_of := {}
	var mixed := {}
	var port := {}
	for v in pos.size():
		var tone := col[v].r
		high = maxf(high, tone)
		if pos[v].z < -1e-4:
			port[[(pos[v] * 1e4).round(), nor[v].round()]] = tone
		if pos[v].distance_to(DRIVE) * K < BA.SOOT_DRIVE_U:
			drive = minf(drive, tone)
		elif pos[v].distance_to(MUZZLE) * K < BA.SOOT_GUN_U:
			muzzle = minf(muzzle, tone)
		else:
			low = minf(low, tone)
			if tone_of.has(plate[v]) and not is_equal_approx(tone_of[plate[v]], tone):
				mixed[plate[v]] = true
			tone_of[plate[v]] = tone
	var worst := 0.0
	var pairs := 0
	for v in pos.size():
		# the muzzle is on one side only, so its plating has no clean twin
		if pos[v].z > 1e-4 and pos[v].distance_to(MUZZLE) * K > BA.SOOT_GUN_U:
			var twin := [(pos[v] * Vector3(1, 1, -1) * 1e4).round(), (nor[v] * Vector3(1, 1, -1)).round()]
			if port.has(twin):
				pairs += 1
				worst = maxf(worst, absf(port[twin] - col[v].r))
	var span := float(rule["span"])
	check(low >= 1.0 - span - 0.005 and high <= 1.0, "%s: clean plates sit in %.2f to 1.0 (%.3f to %.3f)" % [fac, 1.0 - span, low, high])
	check(low < 1.0 - span * 0.4, "%s: some plates are clearly older (darkest %.3f)" % [fac, low])
	check(drive < low - float(rule["drive"]) * 0.4, "%s: the drive mouth is sooted (%.3f)" % [fac, drive])
	check(muzzle < 1.0 - float(rule["gun"]) * 0.3, "%s: the muzzle is sooted (%.3f)" % [fac, muzzle])
	check(mixed.is_empty(), "%s: one plate, one tone, away from the soot (%d plates vary)" % [fac, mixed.size()])
	check(pairs > 400 and worst < 0.005, "%s: port and starboard match (R256): %d points, worst %.3f" % [fac, pairs, worst])


func _saved(ship: Node3D, want: Array) -> void:
	var path := OS.get_temp_dir().path_join("trim_layer1_check_%d.scn" % OS.get_process_id())
	var pack := PackedScene.new()
	check(pack.pack(ship) == OK and ResourceSaver.save(pack, path, ResourceSaver.FLAG_COMPRESS) == OK, "a plated ship saves")
	var back := (ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene).instantiate() as Node3D
	check(_colours(back, 0) == want[0] and _colours(back, 1) == want[1], "the saved ship keeps its plates")
	BA.bake_plates(back, "sunward", K)
	check(_colours(back, 0) == want[0], "baking a loaded ship again changes nothing")
	back.free()
	DirAccess.remove_absolute(path)


func _grown() -> void:
	var ship := _ship()
	var format := _mesh(ship).surface_get_format(0)
	var stat := BA.bake_plates(ship, "chorus", K)
	check(stat["surfaces"] == 0 and _mesh(ship).surface_get_format(0) == format and _colours(ship, 0).is_empty(), "a Chorus hull gets no COLOR_0")
	check(not (_mesh(ship).surface_get_material(0) as BaseMaterial3D).vertex_color_use_as_albedo, "a Chorus hull's material is untouched")
	ship.free()


func _signature() -> void:
	var sig := BA._expected_look_sig({"fac": "sunward", "cls": "cruiser", "fit_detail": true})
	check(sig.ends_with("|" + BA._plate_sig({"fac": "sunward", "fit_detail": true})) and sig.contains("|p%d." % BA.PLATE_BAKE_VER),
		"a build's look signature carries the plate method: " + sig)
	check(BA._plate_sig({"fac": "chorus", "fit_detail": true}) == "-" and BA._plate_sig({"fac": "sunward", "fit_detail": false}) == "-",
		"no plate signature where no plates are baked")
	check(BA._plate_sig({"fac": "sunward", "fit_detail": true}) != BA._plate_sig({"fac": "eclipse", "fit_detail": true}),
		"each faction's numbers are in its signature")


# ---------------------------------------------------------------- the matched Cycles camera

func _through(rows: Array, p: Vector3) -> Vector3:
	var o := Vector3.ZERO
	for i in 3:
		o[i] = rows[i][0] * p.x + rows[i][1] * p.y + rows[i][2] * p.z + rows[i][3]
	return o


func _camera() -> void:
	var hull := Transform3D(Basis(Vector3.UP, 0.4).scaled(Vector3.ONE * K), Vector3(0.3, 0.2, -0.1))
	var frame := Vector2i(1920, 1080)
	for r: float in [26.0, 60.0, 170.0]:
		var cam := Transform3D(Basis.IDENTITY, Vector3(0.0, cos(0.98), sin(0.98)) * r).looking_at(Vector3.ZERO, Vector3.UP)
		var crop := Vector2i(mini(1920, roundi(400 * 170.0 / r)), mini(1080, roundi(240 * 170.0 / r)))
		var got: Dictionary = JSON.parse_string(JSON.stringify(BENCH.cycles_camera(cam, 45.0, Vector2(0.5, 4000.0), frame, crop, hull)))
		var eye: Array = got["camera_matrix"]
		for p: Vector3 in [Vector3(0.5, 0, 0), Vector3(-0.5, 0.05, 0.12), Vector3(0.1, -0.04, -0.2)]:
			var view := cam.affine_inverse() * (hull * p)
			var godot_px := Vector2(view.x, view.y) / -view.z / tan(deg_to_rad(22.5)) * frame.y * 0.5
			# the same point as Blender's glTF importer places it (z up), through the exported matrices
			var d := _through(got["hull_matrix"], Vector3(p.x, -p.z, p.y)) - Vector3(eye[0][3], eye[1][3], eye[2][3])
			var v := Vector3.ZERO
			for i in 3:
				v[i] = eye[0][i] * d.x + eye[1][i] * d.y + eye[2][i] * d.z
			var blender_px := Vector2(v.x, v.y) / -v.z / tan(float(got["angle_y"]) * 0.5) * crop.y * 0.5
			check(godot_px.distance_to(blender_px) < 0.05, "cam %d: Cycles and Godot draw a point at the same pixel (%s, %s)" % [r, godot_px, blender_px])


# ---------------------------------------------------------------- the relief probe's verdict

# A grey square on black with a checker of +/- spot.
func _frame(grey: float, spot := 0.0) -> Image:
	var img := Image.create(16, 16, false, Image.FORMAT_RGB8)
	for y in range(4, 12):
		for x in range(4, 12):
			var v := grey + (spot if (x + y) % 2 == 0 else -spot)
			img.set_pixel(x, y, Color(v, v, v))
	return img


func _verdicts() -> void:
	var intact := PROBE.compare(_frame(0.5, 0.1), _frame(0.5, 0.1), _frame(0.5))
	var most := PROBE.compare(_frame(0.5, 0.08), _frame(0.5, 0.08), _frame(0.5))
	var faint := PROBE.compare(_frame(0.5, 0.03), _frame(0.5, 0.03), _frame(0.5))
	var empty := PROBE.compare(_frame(0.0), _frame(0.0), _frame(0.0))
	var noisy := PROBE.compare(_frame(0.5, 0.1), _frame(0.5, -0.1), _frame(0.5))
	check(intact["pixels"] == 64 and intact["signal_ok"] and not noisy["signal_ok"], "the compare sees relief over noise: %s" % intact)
	check(PROBE.verdict(intact, [most, intact], false) == "PASS", "a wreck passes when every chunk keeps most of its relief")
	check(PROBE.verdict(intact, [faint], false) == "FAIL", "under half the relief fails")
	# one bad chunk fails the wreck, wherever it sits and however good the rest are (Astra on PR 4170)
	var flat := PROBE.compare(_frame(0.5), _frame(0.5), _frame(0.5))
	check(flat["pixels"] == 64 and is_zero_approx(flat["relief"]), "a flat chunk is drawn but has no relief: %s" % flat)
	for bad: Dictionary in [flat, faint, empty]:
		for wreck: Array in [[intact, bad], [bad, intact], [intact, intact, intact, bad, intact]]:
			check(PROBE.verdict(intact, wreck, false) == "FAIL", "one bad chunk among good ones fails: %s" % bad)
	check(PROBE.verdict(intact, [], false) == "FAIL" and PROBE.verdict(empty, [most], false) == "FAIL", "no coverage fails")
	check(PROBE.verdict(intact, [most], true) == "FAIL" and PROBE.verdict({}, [], true) == "FAIL", "a timeout fails")
	check(PROBE.verdict(noisy, [most], false) == "INCONCLUSIVE" and PROBE.verdict(intact, [most, noisy], false) == "INCONCLUSIVE",
		"a signal at the noise floor proves nothing")
