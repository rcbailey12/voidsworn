extends SceneTree
## Issue 4188 (LD-14 stage 1): a heavy breach pops the armour it tears out. The outer-skin triangles a new hole removes leave
## the ship as one solid plate in the hull's own material, through an eight-slot pool. Checked on textured fixture hulls
## everywhere, and on the built V16_37, I15_11, H9_23 and (Chorus, never any plate) B20_11 where an installed gen folder is
## there (res://gen, or the folder given after "--").

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const LOOK := preload("res://render/look.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const SV := preload("res://render/ship_view.gd")
const LOOK_RIM := preload("res://render/look_rim.gd")
const DEAD := preload("res://render/dead_wreck.gd")

const HULLS := [["V16_37", "sunward", "Cruiser"], ["I15_11", "glasswrights", "Cruiser"], ["H9_23", "meridian", "Cruiser"],
	["B20_11", "chorus", "Cruiser"]]

var fails := 0
var world: Node3D
var fx
var gen := ""


func _init() -> void:
	GUARD.arm(self, "authored_plate_detach_check", 200.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: ", what)
	else:
		fails += 1
		printerr("  FAIL: ", what)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	gen = str(args[0]).replace("\\", "/") if not args.is_empty() else "res://gen"
	for row in HULLS:
		await _hull_case(row, false)
	await _random_stream()
	await _pool_cap()
	await _restored_wounds()
	await _growing_hole()
	await _sliding_hole()
	await _shared_seed()
	await _live_seed_clash()
	await _closed_stage()
	var built := _built_hulls()
	print("built hulls found: ", built.size())
	for row in built:
		await _hull_case(row, true)
	print("authored_plate_detach_check: %s (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- the stage

func _open() -> void:
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "seed": 4188, "shake": 0.0})
	fx.defer_initial_cuts = true


func _built_hulls() -> Array:
	var out := []
	if not FileAccess.file_exists(gen.path_join("manifest.json")):
		return out
	SV.manifest_path = gen.path_join("manifest.json")
	var ships: Dictionary = SV.manifest().get("ships", {})
	for row in HULLS:
		var path := gen.path_join("ships/%s.scn" % row[0])
		if ships.has(row[0]) and ResourceLoader.exists(path, "PackedScene"):
			ships[row[0]]["res"] = path
			out.append(row)
	return out


func _built_ship(row: Array) -> Variant:
	var sv := SV.new()
	world.add_child(sv)
	seed(2070)
	sv.setup({"id": row[0], "code": row[0], "fac": row[1], "cls": row[2], "facing": 0, "hp": 100, "maxHp": 100, "size": 1.0},
		Vector3.ZERO, true)
	sv.set_process(false)
	if not sv.a4:
		return null
	fx.add_ship(row[0], sv, {"faction": row[1], "cls": row[2], "code": row[0], "size": 1.0, "shielded": false})
	return fx.ship(row[0])


func _texture(tint: Color) -> ImageTexture:
	var img := Image.create(8, 8, false, Image.FORMAT_RGB8)
	for y in 8:
		for x in 8:
			img.set_pixel(x, y, tint.darkened(0.3 * float((x + y) % 2)))
	return ImageTexture.create_from_image(img)


# A textured box hull with a plate tint per vertex in COLOR_0, turned and scaled so a frame mix-up cannot pass.
func _fixture_ship(id: String, faction: String, at := Vector3.ZERO) -> Variant:
	var box := BoxMesh.new()
	box.size = Vector3(24, 5, 8)
	box.subdivide_width = 30
	box.subdivide_height = 5
	box.subdivide_depth = 10
	var arr := box.get_mesh_arrays()
	var tint := PackedColorArray()
	for v: Vector3 in arr[Mesh.ARRAY_VERTEX]:
		tint.append(Color(0.2 + 0.6 * absf(sin(v.x)), 0.5, 0.2 + 0.6 * absf(cos(v.z)), 1.0))
	arr[Mesh.ARRAY_COLOR] = tint
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := StandardMaterial3D.new()
	mat.resource_name = id + "_plate"
	mat.albedo_texture = _texture(Color.from_hsv(float(hash(id) % 360) / 360.0, 0.5, 0.7))
	mat.vertex_color_use_as_albedo = true
	am.surface_set_material(0, mat)
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	body.rotation.y = 0.7
	body.scale = Vector3.ONE * 1.3
	var mi := MeshInstance3D.new()
	mi.mesh = am
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi], "shielded": false})
	fx._later.clear()
	var s = fx.ship(id)
	s.hull.authored = true
	for i in 3:
		s._anchors["a%d" % i] = {"p": Vector3((i - 1) * 7, 2.5, 0), "n": Vector3.UP, "t": {}}
		s._anchors["b%d" % i] = {"p": Vector3((i - 1) * 7 + 2.0, 2.5, 2.0), "n": Vector3.UP, "t": {}}
	return s


func _hole(s, p: Vector3, n: Vector3, sec: int, seed_v: float) -> BREACH.Ent:
	var e := BREACH.place_hole(s.hull, p, n, s.hull.L * BREACH.V2_HOLE_L[2], seed_v, str(s.faction))
	e.sec = sec
	e.t0 = fx.now
	return e


# A cutout the hull takes in this section, found the way a live hit finds one. Null when nothing there can open.
func _spot(s, sec: int, seed_v: float) -> BREACH.Ent:
	for k in 40:
		var hit: Dictionary = s.hull.site_sample(sec, 11 + k * 7, Vector2(0.1, 1.2), 1.5)
		if hit.is_empty():
			continue
		var e := _hole(s, hit.p, hit.n, sec, seed_v)
		if e.has_cut() and not e.thin_shear:
			return e
	return null


# The live request, worker and apply, as a hit drives them.
func _rebuild(s, ents: Array) -> void:
	s._ents = [ents, [], []]
	s._dmg_request(fx)
	while s._dmg_task >= 0 and not WorkerThreadPool.is_task_completed(s._dmg_task):
		await process_frame
	s.flush_damage(fx)


func _active() -> int:
	var pool := DEBRIS.popped(fx)
	return pool.active() if pool != null else 0


# The plates the pool has thrown since this battle began, by reading the newest birth slots.
func _plates() -> Array:
	var pool := DEBRIS.popped(fx)
	return pool.slots.filter(func(r: Dictionary) -> bool: return (r["mesh"] as MeshInstance3D).mesh != null) if pool != null else []


func _step(seconds: float) -> void:
	for i in int(round(seconds * 30.0)):
		fx.step(1.0 / 30.0)
	if DEBRIS.popped(fx) != null:
		DEBRIS.popped(fx).advance()


# ---------------------------------------------------------------- one hull

func _hull_case(row: Array, built: bool) -> void:
	_open()
	var tag := "%s (%s)" % [row[0], "built" if built else "fixture"]
	var s = _built_ship(row) if built else _fixture_ship(row[0], row[1])
	check(s != null, tag + ": the ship loads")
	if s == null:
		await _close(tag)
		return
	var a := _spot(s, 1, 3.1)
	var b := _spot(s, 2, 8.4)
	if b == null:
		b = _spot(s, 0, 8.4)
	check(a != null and b != null and a.c.distance_to(b.c) > a.R, tag + ": two separate holes open")
	if a == null or b == null:
		await _close(tag)
		return
	await _rebuild(s, [a])
	if row[1] == "chorus":
		check(not (s._dmg_job["out"]["meshes"] as Dictionary).is_empty(), tag + ": the hole really opens")
		check(_active() == 0 and DEBRIS.popped(fx) == null, tag + ": a grown Chorus hull pops no metal plate")
		await _close(tag)
		return
	check(_active() == 1, tag + ": one plate leaves the first hole (%d)" % _active())
	if _active() != 1:
		await _close(tag)
		return
	print("  %s: worker %d ms, apply %.2f ms, plate part %.2f ms" % [tag, int(s._dmg_job["out"]["ms"]), s.mark_ms[-1][2],
		int(fx.prof.get("ba_plates", 0)) / 1000.0])
	_read_plate(s, a, _plates()[0], tag)
	_fly(s, a, _plates()[0], tag)
	await _rebuild(s, [a, b])
	var newest: Dictionary = _plates().reduce(func(x, y): return x if float(x["born"]) > float(y["born"]) else y)
	var from: Vector3 = s._dmg_root.global_transform.affine_inverse() * (newest["at"] as Vector3)
	check(_active() == 2 and from.distance_to(b.c) < b.R and from.distance_to(b.c) < from.distance_to(a.c),
		tag + ": the second rebuild pops only the second hole (%d out)" % _active())
	await _rebuild(s, [a, b])
	check(_active() == 2, tag + ": a rebuild with no new hole pops nothing")
	await _close(tag)


func _read_plate(s, e: BREACH.Ent, row: Dictionary, tag: String) -> void:
	var node: MeshInstance3D = row["mesh"]
	var mesh := node.mesh as ArrayMesh
	var last := mesh.get_surface_count() - 1
	check(last >= 1, tag + ": the plate has an outer face and an inner one")
	# what the hull itself holds at each place: its source materials, and the UV and tint of each of its own vertices
	var mats: Array = []
	var own := {}
	var q: float = s.hull.L * 2e-4
	for sd: Dictionary in s._orig:
		if not bool(sd["plating"]):
			continue
		var worn: Material = BREACH._worn_source(sd)
		mats.append(worn.get_meta("fx_hull_source", worn))
		mats.append(sd["mat"])
		var arr: Array = sd["arrays"]
		var xf: Transform3D = sd["xf"]
		var P: PackedVector3Array = xf * (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		for i in P.size():
			if P[i].distance_squared_to(e.c) < e.R * e.R * 2.0:
				var key := Vector3i((P[i] / q).round())
				if not own.has(key):
					own[key] = []
				own[key].append([arr[Mesh.ARRAY_TEX_UV][i] if arr[Mesh.ARRAY_TEX_UV] != null else Vector2.ZERO,
					arr[Mesh.ARRAY_COLOR][i] if arr[Mesh.ARRAY_COLOR] != null else Color.WHITE, arr[Mesh.ARRAY_VERTEX][i], arr[Mesh.ARRAY_NORMAL][i], xf.basis])
	var at: Vector3 = s._dmg_root.global_transform.affine_inverse() * (row["at"] as Vector3)
	var tris := 0
	var cut := 0
	var shared := 0
	var same := 0
	var normals := true
	var outward := 0
	var charted := false
	var painted := true
	var homed := 0   # issue 4396: shared vertices whose material leads back to their place and normal in the hull part's own frame
	var centre := Vector3.ZERO
	for si in last:
		var arr := mesh.surface_get_arrays(si)
		var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var N: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var UV: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var C: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		for n in N:
			normals = normals and absf(n.length() - 1.0) < 0.02
		for uv in UV:
			charted = charted or not uv.is_equal_approx(UV[0])
		for t in ix.size() / 3:
			var x := P[ix[t * 3]]
			var y := P[ix[t * 3 + 1]]
			var z := P[ix[t * 3 + 2]]
			tris += 1
			centre += (x + y + z) / 3.0
			cut += 1 if BREACH.removed_by((x + y + z) / 3.0 + at, [e]) == 0 else 0
			outward += 1 if (z - x).cross(y - x).dot(e.n) > 0.0 else 0
		var skin := node.get_surface_override_material(si) as ShaderMaterial
		var home: Variant = skin.get_shader_parameter("wreck_to_part") if skin != null else null
		var turn: Variant = skin.get_shader_parameter("wreck_normal_to_part") if skin != null else null
		var led: bool = home is Transform3D and turn is Basis and skin.get_shader_parameter("wreck_part_space") == true
		for i in P.size():
			var key := Vector3i(((P[i] + at) / q).round())
			if own.has(key):
				shared += 1
				for origin: Array in own[key] if led else []:
					var off: Vector3 = (origin[4] as Basis) * ((home as Transform3D) * P[i] - (origin[2] as Vector3))
					if off.length() < q * 2.0 and ((turn as Basis) * N[i]).normalized().dot((origin[3] as Vector3).normalized()) > 0.999:
						homed += 1
						break
				for pair in own[key]:
					if (UV.is_empty() or UV[i].distance_to(pair[0]) < 0.002) and (C.is_empty() or Vector4(C[i].r, C[i].g, C[i].b, C[i].a)
							.distance_to(Vector4(pair[1].r, pair[1].g, pair[1].b, pair[1].a)) < 0.02):
						same += 1
						break
		var worn := node.get_surface_override_material(si) as ShaderMaterial
		painted = painted and mesh.surface_get_material(si) in mats and worn != null and worn.get_meta("fx_hull_source", null) in mats \
			and int(worn.get_shader_parameter("fx_mouth_count")) == 0
	check(tris > 0 and cut >= tris * 0.98, tag + ": its outer face is the hole's own removed triangles (%d of %d)" % [cut, tris])
	check(outward > tris * 0.7, tag + ": the outer face looks out of the ship (%d of %d)" % [outward, tris])
	check(normals and charted, tag + ": it keeps unit normals and a real UV chart")
	check(shared == 0 or same >= shared * 0.95, tag + ": vertices it shares with the hull keep their UV and COLOR_0 (%d of %d)" % [same, shared])
	check(painted, tag + ": every outer surface wears the ship's authored material, uncut by any mouth")
	check(shared == 0 or homed >= shared * 0.95, tag + ": its grain is read in the hull part's own frame, so it stays where the hull wore it (%d of %d)" % [homed, shared])
	check((centre / tris).length() < e.R * 0.35, tag + ": it turns about its own middle")
	var back := mesh.surface_get_arrays(last)
	check(node.get_surface_override_material(last) != null and (back[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() >= tris * 3,
		tag + ": the inner face covers the whole back of the plate in the hull's own inside")
	check(_closed(mesh, q), tag + ": outer face, inner face and torn walls close into one solid")
	var layers := STAGE_IN.visible_layers(node)
	var rim := layers & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)
	check(layers & LOOK.FRONT_LAYER != 0 and rim == 0,
		tag + ": it takes the front fill with neither rim light")
	# issue 4212: the rim watcher looks at every new mesh at frame end. The plate is tagged dead, so it keeps no rim bit.
	var watcher = LOOK_RIM.new()
	watcher.front = true
	watcher._mark(node)
	watcher.free()
	var after := STAGE_IN.visible_layers(node)
	check(DEAD.is_dead(node) and after & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER) == 0 and after & LOOK.FRONT_LAYER != 0,
		tag + ": the frame-end rim watcher reads it as a wreck and adds no rim layer back")
	print("  %s: %d outer triangles, %d surfaces, %d vertices shared with the hull" % [tag, tris, last + 1, shared])


# Every edge of a solid runs once each way.
func _closed(mesh: ArrayMesh, q: float) -> bool:
	var runs := {}
	for si in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(si)
		var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(P.size()))
		for t in ix.size() / 3:
			var k: Array[Vector3i] = []
			for j in 3:
				k.append(Vector3i((P[ix[t * 3 + j]] / q).round()))
			if k[0] == k[1] or k[1] == k[2] or k[2] == k[0]:
				continue
			for j in 3:
				var fwd := [k[j], k[(j + 1) % 3]]
				var rev := [k[(j + 1) % 3], k[j]]
				if int(runs.get(rev, 0)) > 0:
					runs[rev] -= 1
				else:
					runs[fwd] = int(runs.get(fwd, 0)) + 1
	var open := 0
	for n: int in runs.values():
		open += n
	if open > 0:
		print("    open edges: %d of %d" % [open, runs.size()])
	return open <= runs.size() * 0.02


func _fly(s, e: BREACH.Ent, row: Dictionary, tag: String) -> void:
	var node: MeshInstance3D = row["mesh"]
	var n: Vector3 = (s._dmg_root.global_transform.basis * e.n).normalized()
	var start := node.global_position
	var pose := node.global_basis.orthonormalized()
	_step(0.5)
	var mid := node.global_position
	var turned := rad_to_deg((node.global_basis.orthonormalized() * pose.inverse()).get_rotation_quaternion().get_angle())
	_step(0.5)
	var late := node.global_position
	check((mid - start).normalized().dot(n) > 0.9 and (late - mid).dot(n) > 0.0, tag + ": it leaves along the breach normal and keeps going")
	check((late - start).dot(n) > e.R * 2.0, tag + ": it clears the hull within a second")
	check(turned > 15.0, tag + ": it tumbles (%.0f degrees in half a second)" % turned)
	var held := node.global_transform
	DEBRIS.popped(fx).advance()
	check(node.global_transform.is_equal_approx(held), tag + ": a held effect clock holds the plate")


# ---------------------------------------------------------------- the pool

func _six_holes(s, seed_v: float) -> Array:
	var out := []
	for i in 6:
		out.append(_hole(s, Vector3(-9.0 + i * 3.6, 2.5, 1.2 if i % 2 == 0 else -1.2), Vector3.UP, i / 2, seed_v + i))
	return out


func _pool_cap() -> void:
	_open()
	var one = _fixture_ship("CAP1", "sunward")
	var two = _fixture_ship("CAP2", "hullbreakers", Vector3(60, 0, 0))
	await _rebuild(one, _six_holes(one, 20.0))
	check(_active() == 6, "cap: six holes throw six plates (%d)" % _active())
	_step(0.2)
	var first: MeshInstance3D = DEBRIS.popped(fx).slots[0]["mesh"]
	var first_mesh := first.mesh
	await _rebuild(two, _six_holes(two, 40.0))
	var pool := DEBRIS.popped(fx)
	check(_active() == DEBRIS.POP_SLOTS and pool.get_child_count() == DEBRIS.POP_SLOTS,
		"cap: twelve plates share eight slots (%d out, %d nodes)" % [_active(), pool.get_child_count()])
	check(first.mesh != first_mesh and _plates().filter(func(r: Dictionary) -> bool: return is_equal_approx(r["born"], fx.now)).size() == 6,
		"cap: the oldest plates give up their slots")
	_step(DEBRIS.POP_LIFE + 0.2)
	check(_active() == 0 and pool.get_child_count() == DEBRIS.POP_SLOTS and not pool.is_processing(),
		"cap: spent plates drop their meshes and the pool stops ticking")
	await _close("cap")


# A battle resumed with old wounds: their plating went in an earlier fight, so nothing flies under the load cover or after it.
func _restored_wounds() -> void:
	_open()
	var s = _fixture_ship("OLD", "sunward")
	var holes := _six_holes(s, 60.0)
	var was: String = DEBRIS.ATLAS_STOCK.phase
	DEBRIS.ATLAS_STOCK.phase = "cover"
	await _rebuild(s, [holes[0]])
	DEBRIS.ATLAS_STOCK.phase = was
	check(_active() == 0, "restored: an old wound drawn under the load cover throws nothing")
	await _rebuild(s, [holes[0], holes[3]])
	check(_active() == 1, "restored: only the wound opened in this fight throws its plate (%d)" % _active())
	await _close("restored")


# The same wound twice on the same seed, once with its plate already gone: the battle's random stream ends in the same place.
func _random_stream() -> void:
	var ends: Array[int] = []
	var out: Array[int] = []
	for popped in [true, false]:
		_open()
		var s = _fixture_ship("RNG", "sunward")
		var e := _hole(s, Vector3(0, 2.5, 0), Vector3.UP, 1, 5.5)
		if popped:
			BREACH.popped_holes(s)[BREACH.hole_key(e)] = Vector4(e.c.x, e.c.y, e.c.z, e.R)
		await _rebuild(s, [e])
		out.append(_active())
		_step(0.3)
		ends.append(fx.rng.state)
		await _close("random")
	check(out == [0, 1] and ends[0] == ends[1], "random: a plate draws nothing from the battle's random stream %s" % str(out))


# The section ladder widens the same hole from stage to stage: one plate, at the first opening.
func _growing_hole() -> void:
	_open()
	var s = _fixture_ship("GROW", "sunward")
	for st in [2, 3, 4]:
		s._ents[1] = s._plan(fx, 1, st).filter(func(e: BREACH.Ent) -> bool: return e.seed_v < 100.0)
		s._dmg_request(fx)
		while s._dmg_task >= 0 and not WorkerThreadPool.is_task_completed(s._dmg_task):
			await process_frame
		s.flush_damage(fx)
	var opened := BREACH.popped_holes(s).size()
	check(opened >= 1 and _active() == opened, "growing: %d holes over three stages, %d plates" % [opened, _active()])
	await _close("growing")


# A hole beside an edge slides its centre along the plating as it widens. It is still the hole that popped.
func _sliding_hole() -> void:
	_open()
	var s = _fixture_ship("SLIDE", "sunward")
	var small: BREACH.Ent
	var wide: BREACH.Ent
	# the contact where the two sizes settle furthest apart, along the hull's long edge and its corner
	for k in 300:
		var at := Vector3(10.0 + (k % 20) * 0.1, 2.5, 2.5 + (k / 20) * 0.1)
		var x := BREACH.place_hole(s.hull, at, Vector3.UP, s.hull.L * BREACH.V2_HOLE_L[0], 5.5, "sunward")
		var y := BREACH.place_hole(s.hull, at, Vector3.UP, s.hull.L * BREACH.V2_HOLE_L[2], 5.5, "sunward")
		if x.has_cut() and y.has_cut() and (small == null or x.c.distance_to(y.c) > small.c.distance_to(wide.c)):
			small = x
			wide = y
	small.sec = 1
	wide.sec = 1
	check(small.c.distance_to(wide.c) > small.R,
		"sliding: the wider hole's centre moves past the first one's edge (%.2f, radius %.2f)" % [small.c.distance_to(wide.c), small.R])
	await _rebuild(s, [small])
	await _rebuild(s, [wide])
	check(_active() == 1, "sliding: it pops once (%d)" % _active())
	await _close("sliding")


# Two holes with one seed in one section, in different places: each throws its own plate, opened together or one after the
# other, and neither throws again.
func _shared_seed() -> void:
	for together in [true, false]:
		_open()
		var tag := "shared seed, %s" % ("together" if together else "in turn")
		var s = _fixture_ship("TWIN", "sunward")
		var a := _hole(s, Vector3(-1.5, 2.5, 0), Vector3.UP, 1, 10.72)
		var b := _hole(s, Vector3(1.5, 2.5, 0), Vector3.UP, 1, 10.72)
		check(a.has_cut() and b.has_cut() and a.seed_v == b.seed_v and a.sec == b.sec, tag + ": two open holes share a seed and a section")
		if not together:
			await _rebuild(s, [a])
			check(_active() == 1, tag + ": the first throws its plate (%d)" % _active())
		await _rebuild(s, [a, b])
		check(_active() == 2, tag + ": both holes throw a plate (%d)" % _active())
		var inv: Transform3D = s._dmg_root.global_transform.affine_inverse()
		for e: BREACH.Ent in [a, b]:
			check(_plates().filter(func(r: Dictionary) -> bool: return (inv * (r["at"] as Vector3)).distance_to(e.c) < e.R).size() == 1,
				tag + ": one plate left the hole at x %.1f" % e.c.x)
		await _rebuild(s, [b, a])
		var wider := _hole(s, a.hit_origin, Vector3.UP, 1, 10.72)
		await _rebuild(s, [wider, b])
		check(_active() == 2, tag + ": neither throws again (%d)" % _active())
		await _close(tag)


# The same clash as a battle makes it: the section's stage hole, then a heavy hit whose mark seed lands on the same number.
func _live_seed_clash() -> void:
	_open()
	var s = _fixture_ship("CLASH", "sunward")
	# fx_ship.gd builds the stage seed from the ship's seed mod 1000 and the mark seed from it mod 997 and the hit count
	for n in 4000:
		var hits := (float(n % 1000) * 0.01 + 3.7 - float(n % 997) * 0.013 - 0.77) / 1.37
		if hits > 0.5 and absf(hits - roundf(hits)) * 1370.0 < 0.4:
			s._seed = n
			s._mark_n = roundi(hits) - 1
			break
	s.section_fraction[1] = 0.5
	s._ents[1] = s._plan(fx, 1, 2)
	s._dmg_request(fx)
	s.flush_damage(fx)
	s.add_mark(fx, "torp", 3, Vector3(3, 2.5, 0), Vector3.UP, Vector3.DOWN)
	s.flush_damage(fx)
	var cuts: Array = (s._ents[1] + s._marks).filter(func(e: BREACH.Ent) -> bool: return e.has_cut())
	check(cuts.size() == 2 and roundi(cuts[0].seed_v * 1000.0) == roundi(cuts[1].seed_v * 1000.0) and cuts[0].sec == cuts[1].sec,
		"clash: a stage hole and a heavy hit open on one seed (%s)" % str(cuts.map(func(e: BREACH.Ent) -> float: return e.seed_v)))
	check(_active() == 2, "clash: both throw a plate (%d)" % _active())
	await _close("clash")


# A stage that is closing, or out of the tree, takes no plate.
func _closed_stage() -> void:
	_open()
	var s = _fixture_ship("SHUT", "sunward")
	fx.closed = true
	check(DEBRIS.pop_plate(fx, s, {}, []) == null and DEBRIS.popped(fx) == null, "closed: a closed stage takes no plate")
	fx.closed = false
	world.remove_child(fx)
	check(DEBRIS.pop_plate(fx, s, {}, []) == null and DEBRIS.popped(fx) == null, "closed: nor does one out of the tree")
	world.add_child(fx)
	await _close("closed")


# Teardown as the battle stage does it: the pool is one of the encounter's nodes, and nothing of it outlives them.
func _close(tag: String) -> void:
	var pool := DEBRIS.popped(fx)
	var held: Array[WeakRef] = []
	if pool != null:
		held.append(weakref(pool))
		for r in _plates():
			var node: MeshInstance3D = r["mesh"]
			held.append(weakref(node))
			held.append(weakref(node.mesh))
			held.append(weakref(node.get_surface_override_material(0)))
		check(fx.encounter_nodes().has(pool), tag + ": the stage frees the plate pool with the battle")
	fx.park_encounter()
	for n in fx.encounter_nodes():
		n.free()
	var left := held.filter(func(w: WeakRef) -> bool: return w.get_ref() != null).size()
	if not held.is_empty():
		check(left == 0, tag + ": teardown leaves no plate, mesh or paint (%d of %d left)" % [left, held.size()])
	world.free()
	await process_frame
