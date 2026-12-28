extends SceneTree
# Issue 4925 (PT10 G6-2): the open-bay polish, the end-cap breach and the seal cost less worker time and hand back the same
# pieces, to the bit. `Main` at the end of this file is the changed code as it was on main at 1487cdae4c, copied by script
# and frozen. Every row runs the same input through it and through the live fx_death_tears.gd and fx_death_caps.gd and
# compares the bytes, so a moved vertex, a changed order, a lost lip or the sign of a zero fails.
#   1. Whole cuts of a dense hull in each faction, sound and wounded, over path, plane and slanted breaks: live on one thread
#      and on the worker lanes against main. The open bays must stay torn (Playtest 8 note 037) and the end caps breached.
#   2. _polish_open_bay_piece on 60 seeded rooms: near copies of a corner, broken triangles, lamps, slivers, lost attributes,
#      breaks without their whole plan, no plating to test against.
#   3. _open_bay_solve_bends with Sunward peels, and two corners of one weld where only the second one moves.
#   4. _breach_internal_end_caps on 60 seeded joints, and the slab of plating it tests against, with every mix of near, far
#      and not finite corners. Rooms, bends, joints and shells each have rows with corners that are not finite.
#   5. The seal on 120 seeded shells: holes, edges with three triangles, copies, points that are not finite, and rims the
#      source already had, which stay open (issue 2425).
#   6. The baked A16 fixture, a real authored hull, with the times. They are printed, not judged, because runners vary.
#   7. Planted faults: a dropped lip, cap or breach, a room left straight, an edge that no longer meets, a triangle turned
#      over and one last bit must each be caught. Neither file may use the null tests worker lanes cannot take (issue 3499).
# Run:   godot --headless --path godot --script res://fx/test/pt10_g6_tears_caps_speedup_check.gd
# More real hulls (they are only read): -- C:/abs/V17_37.glb,sunward,Battleship C:/abs/H10_23.glb,meridian,Battleship

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PLAN := DEATH.PLAN
const PROXY := DEATH.PROXY
const SECTION := DEATH.SECTION
const PEEL := DEATH.PEEL
const TEARS := DEATH.TEARS
const CAPS := DEATH.CAPS
const BREACH := DEATH.BREACH
const CANON := preload("res://bench/destruct_canon.gd")
const FX := preload("res://fx/fx.gd")
const FLEETS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const OPEN_BAY := ["sunward", "meridian"]
const A16 := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"

var failures := 0
var world: Node3D


func _init() -> void:
	GUARD.arm(self, "pt10_g6_tears_caps_speedup_check", 900.0 if not OS.get_cmdline_user_args().is_empty() else 220.0)
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + label)
	failures += int(not ok)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	DEATH._init_dirs()
	_static_scan()
	_rooms()
	_bends()
	_joints()
	_slab()
	_seals()
	for faction: String in FLEETS:
		await _fleet_cut(faction)
	await _real_hull(A16, "hullbreakers", "Battle-barge")
	for arg: String in OS.get_cmdline_user_args():
		var row := arg.split(",")
		if row.size() == 3: await _real_hull(row[0], row[1], row[2])
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	print("PT10_G6_TEARS_CAPS %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


# Issue 3499: a null test or `not` on an object can crash a cold worker lane. Every line of both files is held to it.
func _static_scan() -> void:
	var bad: Array[String] = []
	var rule := RegEx.create_from_string("[!=]= *null|\\bnot +(abort|envelope|piece_tm|slab_tm|ray_tm|tm|fallback|flat)\\b(?!\\.)")
	for path: String in ["res://fx/fx_death_tears.gd", "res://fx/fx_death_caps.gd"]:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			if rule.search(lines[i].get_slice("#", 0)) != null: bad.append("%s:%d" % [path.get_file(), i + 1])
	_check(rule.search("if flat == null:") != null and rule.search("if not flat:") != null and rule.search("if not abort.cancelled():") == null,
		"worker rules: the scan sees a planted null test")
	_check(bad.is_empty(), "worker rules: no null test and no `not` on an object in either file %s" % [bad])


# ---------------------------------------------------------------- shapes

# kind 0: along a path, as the game's authored joints. 1: a tilted plane with its waves, as an added joint. 2: slanted, with
# the step beside it (a Meridian destroyer). 3: a bare plane without a whole plan, as a fixture may hand over.
static func _break_at(x: float, L: float, half: float, kind: int, r: RandomNumberGenerator) -> Dictionary:
	var br := {"at": Vector3(x, 0, 0), "n": Vector3.RIGHT, "k": 0.0, "side": Vector3.BACK, "zk": 0.0, "waves": PLAN._waves(r, L, L * 0.022, 3)}
	match kind:
		0:
			var pp := PackedVector2Array()
			for z: float in [-1.2, -0.45, -0.4, 0.3, 0.5, 1.2]: pp.append(Vector2(x + r.randf_range(-0.012, 0.012) * L, z * half))
			var xs := Array(pp).map(func(p: Vector2) -> float: return p.x)
			br.merge({"path": pp, "xmin": xs.min(), "xmax": xs.max(), "near": L * 0.06, "cy": 0.0, "cz": 0.0, "hw": half}, true)
		1: br.merge({"n": Vector3(1, 0, 0.1).normalized(), "k": 0.12, "zk": 0.2, "cy": 0.0, "cz": 0.0, "hw": half}, true)
		2: br.merge({"n": Vector3(1, 0, r.randf_range(-0.3, 0.3)).normalized(), "k": 0.15, "zk": 0.1, "skew_end_cap": true, "seam_x": x + 0.01 * L}, true)
		3: br = {"at": br["at"], "n": br["n"]}
	return br


static func _plan(r: RandomNumberGenerator, L: float, half: float, tall: float, kind: int) -> Dictionary:
	return {"L": L, "n_main": 3, "n_frag": 3, "scorch": [], "authored": true,
		"breaks": [_break_at(-0.21 * L, L, half, kind, r), _break_at(0.16 * L, L, half, kind, r)],
		"bite": {"c": Vector3(-0.1 * L, tall, 0.0), "rx": 0.075 * L, "ry": 0.1 * L, "drill": 0.06 * L, "out": Vector3.UP,
			"waves": PLAN._waves(r, L, 0.1, 2), "subs": PackedVector3Array([Vector3(-0.1 * L, tall, 0.0)]), "first": 3},
		"chips": {"band": 0.03 * L, "per": 1, "reach": 0.035 * L, "first": 4,
			"seeds": PackedVector3Array([Vector3(-0.21 * L, tall * 0.9, 0.45), Vector3(0.16 * L, tall * 0.9, -0.45)])}}


# A box with every attribute a painted hull carries. flat: three corners of its own for each triangle, as a built room has.
static func _box(size: Vector3, steps: Vector3i, at: Vector3, r: RandomNumberGenerator, flat := false) -> Array:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = steps.x
	box.subdivide_height = steps.y
	box.subdivide_depth = steps.z
	var arr := box.get_mesh_arrays()
	if flat:
		var st := SurfaceTool.new()
		st.create_from_arrays(arr)
		st.deindex()
		arr = st.commit_to_arrays()
		var order := PackedInt32Array(range((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()))
		arr[Mesh.ARRAY_INDEX] = order
	return _rich(arr, at, r)


static func _rich(arr: Array, at: Vector3, r: RandomNumberGenerator) -> Array:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv2 := PackedVector2Array()
	var col := PackedColorArray()
	for i in v.size():
		v[i] += at
		uv2.append(Vector2(v[i].x, v[i].z) * 0.1)
		col.append(Color(r.randf(), r.randf(), r.randf(), 1.0))
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_COLOR] = col
	return arr


# Draws a box in to a narrow waist at the bite and lifts its back into a ridge, so the hull's slices differ along its length.
static func _waisted(arr: Array, at: float) -> Array:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in v.size():
		if v[i].y > 0.0: v[i].y += 0.25 * cos(v[i].z)
		v[i].z *= 1.0 - 0.62 * exp(-pow((v[i].x - at) / 1.3, 2.0))
	arr[Mesh.ARRAY_VERTEX] = v
	return arr


# A thin triangle that runs across all three directions: a large box round very little plating.
static func _sliver(at: Vector3) -> Array:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([at, at + Vector3(0.4, 0.4, 0.4), at + Vector3(0.4, 0.4, 0.41)])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([1, 2, 0])   # its lowest corner comes last
	return arr


# Puts corners that are not finite, or too big to add up, into some of the surfaces. Its own dice, so the other rows keep theirs.
static func _spoil(surfs: Array, seed_k: int, share: float) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 9100 + seed_k
	for sd: Dictionary in surfs:
		var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
		for i in v.size():
			if r.randf() < share: v[i][r.randi() % 3] = [NAN, INF, -INF, 3e38, -3e38][r.randi() % (3 if r.randf() < 0.7 else 5)]
		sd["arrays"][Mesh.ARRAY_VERTEX] = v


static func _surf(arr: Array, role := {}) -> Dictionary:
	var sd := {"arrays": arr, "mat": null, "interior": false, "skin": false, "fmt": 0}
	sd.merge(role, true)
	return sd


static func _faces(pieces: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for pc: Dictionary in pieces: TEARS._open_bay_append_skin(pc, out, null)
	return out


# ---------------------------------------------------------------- 2. rooms

func _rooms() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 4925
	var seen := {"path": 0, "plane": 0, "slanted": 0, "bare": 0, "meridian": 0, "no plating": 0, "bite": 0, "broken": 0, "copies": 0, "lamp": 0,
		"lost attributes": 0, "all outside": 0, "bent": 0, "clipped": 0, "spoiled": 0}
	var bad := ""
	for k in 60:
		var L := 12.0
		var kind := k % 4
		var plan := _plan(r, L, 1.5, 1.2, kind)
		if k % 7 == 0: plan["bite"] = {}
		if k % 7 == 3: (plan["breaks"][k % 2] as Dictionary)["parent"] = 0   # a joint inside a piece: the room bends leave it alone
		var faction: String = OPEN_BAY[(k / 4) % 2]
		var surfs: Array = [_surf(_waisted(_box(Vector3(12, 2.4, 3), Vector3i(30, 4, 6), Vector3.ZERO, r), -0.1 * L), {"skin": true})]
		surfs.append(_surf(_box(Vector3(11, 0.1, 3.6 if k % 5 == 1 else 2.6), Vector3i(r.randi_range(20, 40), 0, 6), Vector3(r.randf_range(-0.2, 0.2), r.randf_range(-0.6, 0.8), 0), r, true), {"interior": true}))
		surfs.append(_surf(_waisted(_box(Vector3(11.8, 2.3, 2.9), Vector3i(26, 4, 6), Vector3.ZERO, r), -0.1 * L), {"interior": true, "room_finish": true}))
		surfs.append(_surf(_box(Vector3(5, 0.1, 2.8), Vector3i(24, 0, 9), Vector3(r.randf_range(-2.5, 0.0), r.randf_range(0.2, 1.0), 0), r), {"interior": true}))
		surfs.append(_surf(_sliver(Vector3(r.randf_range(-5, 4), 0.1, r.randf_range(-0.4, 0.0))), {"interior": true}))
		for x: float in [-0.21 * L, 0.16 * L]:
			surfs.append(_surf(_box(Vector3(0.08, 2.2, 2.7), Vector3i(0, 6, 8), Vector3(x + r.randf_range(-0.7, 0.7), 0, 0), r, k % 2 == 0), {"interior": true}))
		surfs.append(_surf(_box(Vector3(0.2, 0.05, 0.2), Vector3i.ZERO, Vector3(r.randf_range(-5, 5), 0.9, 0.4), r, true), {"interior": true, "fixture_lens": true}))
		surfs.append(_surf(_box(Vector3(0.02, 0.02, 0.02), Vector3i.ZERO, Vector3(r.randf_range(-3, 3), 0.2, 0.3), r, true), {"interior": true}))
		if k % 5 == 3: surfs.append(_surf(_box(Vector3(2, 0.1, 1), Vector3i(3, 0, 2), Vector3(0, 0, 3.4), r, true), {"interior": true}))
		if k % 6 == 2: surfs.append(_surf(_box(Vector3(0.1, 2.0, 2.0), Vector3i(0, 2, 2), Vector3(0.16 * L, 0, 0), r), {"interior": true, "joint_face": 0}))
		var deck: Array = surfs[1]["arrays"]
		var v: PackedVector3Array = deck[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = deck[Mesh.ARRAY_INDEX]
		if k % 3 == 0:
			for i in v.size():
				if r.randf() < 0.3: v[i] += Vector3(r.randf_range(-1, 1), r.randf_range(-1, 1), r.randf_range(-1, 1)) * L * 6e-7
			seen["copies"] += 1
		if k % 5 == 2:
			for bad_p: Vector3 in [Vector3(NAN, 0, 0), Vector3(0, INF, 0), Vector3(0, 0, -INF)]: v[r.randi() % v.size()] = bad_p
			idx[r.randi() % idx.size()] = -1
			idx[r.randi() % idx.size()] = v.size() + 5
			seen["broken"] += 1
		deck[Mesh.ARRAY_VERTEX] = v
		deck[Mesh.ARRAY_INDEX] = idx
		if k % 5 == 4:
			for key: int in [Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
				if r.randf() < 0.5: deck[key] = null
			seen["lost attributes"] += 1
		var pc := {"surfs": surfs, "pts": PackedVector3Array(), "n": 0, "L": L, "faction": faction, "frag": false}
		var tm: TriangleMesh = null if k % 5 == 0 else SECTION._section_trimesh(_faces([pc]))
		if k >= 48: _spoil(surfs, k, 0.02)
		seen["spoiled"] += int(k >= 48)
		var old: Dictionary = pc.duplicate(true)
		var new: Dictionary = pc.duplicate(true)
		Main._polish_open_bay_piece(old, plan, tm, null)
		TEARS._polish_open_bay_piece(new, plan, tm, null)
		var why := _differ([old], [new])
		if bad.is_empty() and not why.is_empty(): bad = "room %d: %s" % [k, why]
		seen[["path", "plane", "slanted", "bare"][kind]] += 1
		seen["meridian"] += int(faction == "meridian")
		seen["no plating"] += int(tm == null)
		seen["bite"] += int(not (plan["bite"] as Dictionary).is_empty())
		seen["lamp"] += int((new["surfs"] as Array).any(func(sd: Dictionary) -> bool: return sd.has("fixture_lens")))
		seen["all outside"] += int(k % 5 == 3 and (new["surfs"] as Array).size() < surfs.size())
		seen["bent"] += int(_moved([pc], [new]) > 0)
		seen["clipped"] += int(k % 5 == 1 and _widest(pc) > 1.6 and _widest(new) < 1.6)
	_check(bad.is_empty(), "rooms: 60 seeded open bays are polished the same to the byte %s" % bad)
	_check(seen.values().min() >= 9, "rooms: every kind of input was drawn often enough %s" % seen)


# Interior corners that stand where the uncut rooms had none.
static func _moved(before: Array, after: Array) -> int:
	var at := {}
	for pc: Dictionary in before:
		for sd: Dictionary in pc["surfs"]:
			for p: Vector3 in sd["arrays"][Mesh.ARRAY_VERTEX]: at[p] = true
	var n := 0
	for pc: Dictionary in after:
		for sd: Dictionary in pc["surfs"]:
			if bool(sd.get("interior", false)):
				for p: Vector3 in sd["arrays"][Mesh.ARRAY_VERTEX]: n += int(not at.has(p))
	return n


# ---------------------------------------------------------------- 3. bends

func _bends() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 2966
	var L := 12.0
	var shell := {"surfs": [_surf(_box(Vector3(12, 2.4, 3), Vector3i(24, 4, 6), Vector3.ZERO, r), {"skin": true})], "L": L}
	var waisted := {"surfs": [_surf(_waisted(_box(Vector3(12, 2.4, 3), Vector3i(40, 4, 6), Vector3.ZERO, r), -1.2), {"skin": true})], "L": L}
	for pc: Dictionary in [shell, waisted]:
		var cut := TEARS._open_bay_hull_slices(pc, null)
		var main_cut := Main._open_bay_hull_slices(pc, null)
		_check(cut.size() == 10 and cut.keys().all(func(key: String) -> bool: return var_to_bytes(cut[key]) == var_to_bytes(main_cut[key])),
			"bends: the hull's slices are the same to the byte %s" % [cut.keys()])
	var slices := TEARS._open_bay_hull_slices(shell, null)
	var main_slices := Main._open_bay_hull_slices(shell, null)
	var tm := SECTION._section_trimesh(_faces([shell]))
	var bad := ""
	var moved := 0
	for k in 60:
		var plan := _plan(r, L, 1.5, 1.2, k % 4)
		var peels: Array = []
		for x: float in [-3.0, 2.0].slice(0, 1 + k % 2):
			peels.append({"x0": x - 1.2, "x1": x + 1.2, "at": Vector3(x, 1.2, 0), "n_in": Vector3.DOWN, "bay_depth": 1.1, "half_beam": 1.4})
		var verts: Array = []
		var tris: Array = []
		for part in 2:
			var arr := _box(Vector3(11, 0.1, 2.6), Vector3i(40, 0, 5), Vector3(r.randf_range(-0.2, 0.2), r.randf_range(-0.2, 1.3), 0), r, part == 0)
			if k >= 40: _spoil([_surf(arr)], k * 2 + part, 0.02)
			verts.append(arr[Mesh.ARRAY_VERTEX])
			tris.append(arr[Mesh.ARRAY_INDEX])
		var faction: String = OPEN_BAY[k / 2 % 2]
		var old := Main._open_bay_solve_bends(verts, tris, plan, slices["box"], main_slices, tm, L, null, peels, faction)
		var new := TEARS._open_bay_solve_bends(verts, tris, plan, slices["box"], slices, tm, L, null, peels, faction)
		if bad.is_empty() and var_to_bytes(old) != var_to_bytes(new): bad = "bend %d" % k
		moved += int((new["orig"] as PackedVector3Array).size() > 0)
	_check(bad.is_empty() and moved == 60, "bends: 60 seeded rooms under Sunward peels bend the same to the byte (%d bent) %s" % [moved, bad])
	# The stretch a break is asked for must hold every point near it, also where its waves carry it past its own path.
	var missed := 0
	var carried := 0
	for k in 40:
		var br := _break_at(0.0, L, 1.5, 0, r)
		var reach := TEARS._open_bay_reach(br, 0.6)
		for i in 400:
			var p := Vector3(r.randf_range(-2, 2), r.randf_range(-1.2, 1.2), r.randf_range(-1.5, 1.5))
			if absf(PEEL._sunward_break_dist(br, p)) >= 0.6: continue
			missed += int(p.x < reach.x or p.x > reach.y)
			carried += int(p.x < float(br["xmin"]) - 0.6 or p.x > float(br["xmax"]) + 0.6)
	_check(missed == 0 and carried > 20, "bends: no point near a break lies outside its stretch (%d missed, %d carried past the path)" % [missed, carried])
	# Two corners in one weld at the hull's edge. The first stays put, the second bends, and main hands that bend to every later
	# copy of the first one too.
	var x := -0.8134
	var stays := Vector3(x, 1.2 + 4e-6, 0.3)
	var bends := Vector3(x, 1.2 - 4e-6, 0.3)
	var pair := PackedVector3Array([stays, bends, stays, Vector3(-3, 0, 0), Vector3(-3, 0, 1), Vector3(-3, 0, -1)])
	var flat_plan := {"L": L, "breaks": [{"at": Vector3.ZERO, "n": Vector3.RIGHT, "side": Vector3.BACK, "zk": 0.0, "k": 0.0, "waves": []}]}
	var order := PackedInt32Array([0, 3, 4, 1, 4, 5, 2, 5, 3])
	var a := Main._open_bay_solve_bends([pair], [order], flat_plan, slices["box"], main_slices, null, L, null)
	var b := TEARS._open_bay_solve_bends([pair], [order], flat_plan, slices["box"], slices, null, L, null)
	var ids: PackedInt32Array = a["bwid"][0]
	_check(ids[0] == -1 and ids[1] >= 0 and ids[2] == ids[1], "bends: the fixture has a corner that stays put and a later copy of it that bends %s" % [ids])
	_check(var_to_bytes(a) == var_to_bytes(b), "bends: that later copy takes its neighbour's bend, as on main")


# ---------------------------------------------------------------- 4. joints

func _joints() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 4103
	var bad := ""
	var seen := {"path": 0, "plane": 0, "slanted": 0, "bare": 0, "opened": 0, "left shut": 0}
	for k in 60:
		var kind := k % 4
		var L := 10.0
		var narrow := r.randf_range(0.5, 1.0)
		var pieces: Array = []
		for s: float in [-1.0, 1.0]:
			var half := narrow if s < 0.0 else 1.0
			var gap := r.randf_range(0.0, 0.12)
			var surfs: Array = [
				_surf(_waisted(_box(Vector3(4.6, 2.4 * half, 3.6 * half), Vector3i([16, 6, 1, 0][k / 4 % 4], 5, 7), Vector3(s * (2.3 + gap), 0, 0), r), 9.0), {"skin": true}),
				_surf(_box(Vector3(4.4, 2.1 * half, 3.3 * half), Vector3i(14, 5, 7), Vector3(s * (2.35 + gap), 0, 0), r, k % 2 == 0), {"interior": true, "room_finish": true}),
				_surf(_box(Vector3(4.0, 0.1, 2.8 * half), Vector3i(14, 0, 5), Vector3(s * (2.3 + gap), 0.3 * half, 0), r, true), {"interior": true}),
				_surf(_box(Vector3(0.05, 1.6 * half, 2.6 * half), Vector3i(0, 5, 7), Vector3(s * r.randf_range(0.1, 0.56), 0, 0), r), {"interior": true, "room_finish": true}),
				_surf(_box(Vector3(0.1, 1.8 * half, (4.4 if k % 5 == 3 else 2.8) * half), Vector3i(0, 4, 5), Vector3(s * (0.4 + gap), 0, 0), r, true), {"interior": true})]
			if k % 5 == 3:   # a room that stands out past the plating all round, and is read before it
				surfs.append(_surf(_box(Vector3(0.1, 2.6 * half, 3.9 * half), Vector3i(0, 4, 5), Vector3(s * (0.4 + gap), 0, 0), r, true), {"interior": true}))
				surfs.reverse()
			if k % 9 == 4: surfs.pop_back()
			if k % 9 == 5: surfs.resize(2)
			if k % 5 == 2: surfs.append(_surf(_box(Vector3(0.05, 1.0, 1.0), Vector3i(0, 2, 2), Vector3(s * 0.2, 0, 0), r), {"skin": true, "interior": true}))
			pieces.append({"surfs": surfs, "pts": PackedVector3Array(), "n": 0, "L": L, "faction": "meridian", "frag": false, "wreck_skin": 0.12})
		var frag: Dictionary = pieces[0].duplicate(true)
		frag["frag"] = true
		frag["surfs"] = [_surf(_box(Vector3(0.6, 0.4, 0.6), Vector3i.ONE, Vector3(0, 1.1, 0), r), {"skin": true})]
		pieces.append(frag)
		var plan := {"L": L, "n_main": 2, "breaks": [_break_at(0.0, L, 1.8, kind, r)]}
		var envelope: TriangleMesh = null if k % 6 == 5 else SECTION._section_envelope(pieces, null)
		if k >= 36:
			for pc: Dictionary in pieces:   # one bad corner in the plating leaves most joints shut, so only every sixth has one
				var rooms: Array = (pc["surfs"] as Array).filter(func(sd: Dictionary) -> bool: return not bool(sd["skin"]))
				_spoil(pc["surfs"] if k % 6 == 0 else rooms, k, 0.01)
				for sd: Dictionary in rooms:   # finite corners whose sum is not
					var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
					for i in 3: v[(sd["arrays"][Mesh.ARRAY_INDEX] as PackedInt32Array)[i]].y = 3e38
					sd["arrays"][Mesh.ARRAY_VERTEX] = v
			if k % 2 == 1:   # plating without an index list
				var bare := _sliver(Vector3(-1, 0, 0))
				bare[Mesh.ARRAY_INDEX] = null
				(pieces[0]["surfs"] as Array).append(_surf(bare, {"skin": true}))
		var old: Array = pieces.duplicate(true)
		var new: Array = pieces.duplicate(true)
		Main._breach_internal_end_caps(old, plan, envelope, null)
		TEARS._breach_internal_end_caps(new, plan, envelope, null)
		var why := _differ(old, new)
		if bad.is_empty() and not why.is_empty(): bad = "joint %d: %s" % [k, why]
		seen[["path", "plane", "slanted", "bare"][kind]] += 1
		seen["opened" if not _differ(pieces, new).is_empty() else "left shut"] += 1
	_check(bad.is_empty(), "joints: 60 seeded joints have their end caps breached the same to the byte %s" % bad)
	_check(seen["opened"] >= 30 and seen["left shut"] >= 3 and seen["path"] == 15, "joints: most joints were opened and some rightly left shut %s" % seen)


# The plating near a break. A NaN corner is neither near nor far: main's minf and maxf hand on their second value then, so
# X at 2, NaN and 3 is far from a slab that ends at 0.8 and main keeps the fallback (review round 1 of PR 4932).
func _slab() -> void:
	var fallback := SECTION._section_trimesh(PackedVector3Array([Vector3.ZERO, Vector3.UP, Vector3.BACK]))
	var br := {"at": Vector3.ZERO, "path": PackedVector2Array([Vector2(0, -1), Vector2(0, 1)])}
	var xs := [2.0, NAN, 3.0, -3.0, 0.0, INF, -INF]
	var far := {true: 0, false: 0}
	var bad := ""
	for indexed: bool in [true, false]:
		for k in 343:
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(xs[k % 7], 0, 0), Vector3(xs[k / 7 % 7], 1, 0), Vector3(xs[k / 49], 0, 1)])
			if indexed: arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
			var pieces: Array = [{"surfs": [_surf(arr, {"skin": true})]}]
			var old := Main._end_cap_break_slab_tm(pieces, br, 0.0, 10.0, fallback, null)
			var new := TEARS._end_cap_break_slab_tm(pieces, br, 0.0, 10.0, fallback, null)
			var kept := is_same(old, fallback)
			far[indexed] += int(kept)
			if k == 7 + 2 * 49:   # X is 2, NaN and 3
				_check(kept and is_same(new, fallback), "slab: a triangle at 2, NaN and 3 is far from the break, %s an index list" % ["with" if indexed else "without"])
			if bad.is_empty() and (kept != is_same(new, fallback) or (not kept and old.get_faces().to_byte_array() != new.get_faces().to_byte_array())):
				bad = "indexed %s, X %s" % [indexed, arr[Mesh.ARRAY_VERTEX]]
	var torn := {"path": PackedVector2Array([Vector2(-0.4, -1), Vector2(NAN, 0), Vector2(0.1, 1)])}
	_check(TEARS._end_cap_reach(torn, 0.0, 0.5).is_equal_approx(Vector2(-0.9, 0.6)), "slab: a NaN on a break's path does not hide the points before it")
	_check(bad.is_empty() and far[true] == far[false] and far[true] > 40, "slab: 686 triangles with near, far and not finite corners are kept or passed over as on main (%s far) %s" % [far, bad])


# ---------------------------------------------------------------- 5. seals

func _seals() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 2425
	var bad := ""
	var seen := {"caps": 0, "rims": 0, "lips": 0, "three to an edge": 0, "copies": 0, "not finite": 0, "spoiled": 0, "no skin": 0, "counted": 0}
	for k in 120:
		var L := 8.0
		var faction: String = FLEETS[k % 6]
		var job := {"L": L, "faction": faction, "authored": k % 4 != 1, "organic": faction == "chorus", "ragged": k % 3 != 2, "surfs": [],
			"cap_kind": DEATH.CAP_FLESH if faction == "chorus" else (DEATH.CAP_GLASS if faction == "glasswrights" else DEATH.CAP_METAL)}
		if k % 2 == 0: job["wreck_skin"] = 0.012 * L
		var plan := _plan(r, L, 1.5, 1.0, k % 3) if k % 5 != 0 else {}
		var pc: Dictionary = DEATH._blank_pieces(job, plan, 1, 1)[0]
		for part in 1 + k % 3:
			var arr := _box(Vector3(5, 2, 3), Vector3i(12, 3, 6), Vector3(part * 0.4, part * 2.3, 0), r, k % 2 == 0)
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var cut := r.randf_range(-2.0, 2.4)
			var kept := PackedInt32Array()
			for t in range(0, idx.size(), 3):
				if (v[idx[t]].x + v[idx[t + 1]].x + v[idx[t + 2]].x) / 3.0 > cut or r.randf() < 0.02: continue
				kept.append_array(idx.slice(t, t + 3))
				if k % 4 == 3 and r.randf() < 0.05:   # a third and a fourth triangle on the same edges, one of them turned over
					kept.append_array(PackedInt32Array([idx[t], idx[t + 2], idx[t + 1]]))
					if r.randf() < 0.5: kept.append_array(idx.slice(t, t + 3))
			if k % 6 == 4: v[kept[0]] = Vector3(0, NAN, 0)
			if k % 3 == 1:
				for i in v.size():
					if r.randf() < 0.2: v[i] += Vector3(r.randf_range(-1, 1), r.randf_range(-1, 1), 0) * L * 3e-7
			arr[Mesh.ARRAY_VERTEX] = v
			arr[Mesh.ARRAY_INDEX] = kept
			var late: bool = faction == "chorus" and k % 4 != 3   # the skin comes second and only adds corners to the welds already there
			(pc["surfs"] as Array).append(_surf(arr, {"skin": part == 0 and k % 7 != 6 and not late, "interior": part == 2}))
			if late:
				var skin := arr.duplicate()
				skin[Mesh.ARRAY_INDEX] = PackedInt32Array()
				(pc["surfs"] as Array).append(_surf(skin, {"skin": true}))
		if k >= 96: _spoil(pc["surfs"], k, 0.03)
		var envelope: TriangleMesh = SECTION._section_envelope([pc], null) if k % 5 != 2 and k % 6 != 4 and k < 96 else null
		var old: Dictionary = pc.duplicate(true)
		var new: Dictionary = pc.duplicate(true)
		Main._seal_edges(old)
		CAPS._seal_edges(new)
		var row_a: Dictionary = old["_seal"]
		var row_b: Dictionary = new["_seal"]
		for part: String in ["edges", "ends", "positions", "bounds", "quantum"]:
			if bad.is_empty() and var_to_bytes(row_a[part]) != var_to_bytes(row_b[part]): bad = "shell %d: %s" % [k, part]
		var flags: PackedByteArray = row_b["skin_points"]
		for id in flags.size():
			if bad.is_empty() and (flags[id] == 1) != (row_a["skin_points"] as Dictionary).has(id): bad = "shell %d: weld %d's skin mark" % [k, id]
		var sides: Variant = null
		if k % 2 == 1:   # the cut's count: an edge that borders one piece only is a rim the source already had
			sides = {}
			for box: AABB in (row_a["ends"] as Dictionary).values(): sides[box] = 1 if k % 4 == 1 or r.randf() < 0.9 else 2
		Main._seal_loops(old, null, envelope, sides)
		CAPS._seal_loops(new, null, envelope, sides)
		var why := _differ([old], [new])
		if bad.is_empty() and not why.is_empty(): bad = "shell %d: %s" % [k, why]
		seen["caps"] += int(new.has("cap"))
		seen["rims"] += int(int(new["rim_loops"]) > 0)
		seen["lips"] += int(_lips([new]) > 0)
		seen["three to an edge"] += int(k % 4 == 3)
		seen["copies"] += int(k % 3 == 1)
		seen["not finite"] += int(k % 6 == 4)
		seen["spoiled"] += int(k >= 96)
		seen["no skin"] += int(k % 7 == 6)
		seen["counted"] += int(sides != null)
		if k % 4 == 1 and bad.is_empty() and (new.has("cap") or int(new["cap_loops"]) > 0): bad = "shell %d: a rim of the source was capped" % k
	_check(bad.is_empty(), "seals: 120 seeded shells have the same edges, loops, caps and lips to the byte %s" % bad)
	_check(seen.values().min() >= 12, "seals: every kind of input was drawn often enough %s" % seen)


# Raised lip corners: the forged rim's bright edge.
static func _lips(pieces: Array) -> int:
	var n := 0
	for pc: Dictionary in pieces:
		if pc.has("cap"):
			for c: Color in pc["cap"][Mesh.ARRAY_COLOR]: n += int(c == DEATH.LIP_MID)
	return n


# Cap triangles that face away from their own normal.
static func _backward(pieces: Array) -> int:
	var n := 0
	for pc: Dictionary in pieces:
		if not pc.has("cap"): continue
		var v: PackedVector3Array = pc["cap"][Mesh.ARRAY_VERTEX]
		var nrm: PackedVector3Array = pc["cap"][Mesh.ARRAY_NORMAL]
		for i in range(0, v.size(), 3): n += int((v[i + 2] - v[i]).cross(v[i + 1] - v[i]).dot(nrm[i]) < 0.0)
	return n


# ---------------------------------------------------------------- 1 and 6. whole cuts

func _fleet_cut(faction: String) -> void:
	for wounded: bool in [false, true]:
		var kind := (FLEETS.find(faction) + int(wounded)) % 2
		var job := _fleet_job(faction, kind)
		if wounded:
			job["open_wounds"] = []
			for at: Vector3 in [Vector3(0.6, 2.2, 0.3), Vector3(-5.0, 2.0, -0.6)]:
				var e := BREACH.hole(null, at, Vector3.UP, 0.78, 0.0, 0.0, 0.42)
				e.cut = 0.3
				job["open_wounds"].append(e)
			job["surfs"][0]["open_wounds"] = job["open_wounds"]
		await _compare("%s %s" % [faction, "wounded" if wounded else "sound"], job, 1, not wounded and faction in OPEN_BAY)
	if faction == "meridian": await _compare("meridian slanted", _fleet_job(faction, 2), 1, false)


# A dense painted shell with its liner, a deck, bulkheads and a mirrored set of fittings. Meridian also has solid module end
# caps beside each joint. The Chorus is left without a plan, so it ruptures along warped lines.
func _fleet_job(faction: String, kind: int) -> Dictionary:
	var r := RandomNumberGenerator.new()
	r.seed = hash(faction)
	var L := 24.0
	var st := SurfaceTool.new()
	st.create_from_arrays(CANON.dense_mesh(72).surface_get_arrays(0))
	st.generate_tangents()
	var shell := _rich(st.commit_to_arrays(), Vector3.ZERO, r)
	var surfs: Array = [_surf(shell, {"skin": true}), _surf(shell, {"interior": true, "room_finish": true, "xf": Transform3D(Basis.from_scale(Vector3.ONE * 0.9), Vector3.ZERO)}),
		_surf(_box(Vector3(20, 0.1, 5), Vector3i(24, 0, 10), Vector3(0, -0.4, 0), r, true), {"interior": true}),
		_surf(_box(Vector3(16, 0.5, 1.0), Vector3i(20, 3, 6), Vector3(0, 2.6, 0), r), {"xf": Transform3D(Basis.from_scale(Vector3(1, 1, -1)), Vector3.ZERO)})]
	for x: float in [-0.21 * L, 0.16 * L]:
		surfs.append(_surf(_box(Vector3(0.1, 2.6, 4.5), Vector3i(0, 6, 10), Vector3(x + 0.9, 0, 0), r, true), {"interior": true}))
		if faction == "meridian": surfs.append(_surf(_box(Vector3(0.1, 2.8, 4.6), Vector3i(0, 8, 12), Vector3(x + 0.4, 0, 0), r), {"interior": true, "room_finish": true}))
	for sd: Dictionary in surfs: sd.merge({"xf": Transform3D.IDENTITY})
	var organic := faction == "chorus"
	var job := {"faction": faction, "L": L, "authored": not organic, "organic": organic, "ragged": true, "sites": false, "seam_tell": true,
		"plan": {} if organic else _plan(r, L, 4.0, 2.4, kind), "surfs": surfs, "warp": PLAN._waves(r, L, L * 0.05, 3) if organic else [],
		"cap_kind": DEATH.CAP_FLESH if organic else (DEATH.CAP_GLASS if faction == "glasswrights" else DEATH.CAP_METAL),
		"seeds": PackedVector3Array([Vector3(-8, 0, 0), Vector3(-1, 0.2, 0), Vector3(7, 0, 0.3)])}
	if faction in OPEN_BAY: job["wreck_skin"] = 0.012 * L
	return job


# A real exported hull: the game's own job for it, from the ship's own fracture plan.
func _real_hull(path: String, faction: String, cls: String) -> void:
	var bytes := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".gz"): bytes = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if bytes.is_empty() or doc.append_from_buffer(bytes, path.get_base_dir(), state) != OK:
		_check(false, "%s loads" % path)
		return
	var ship: Node3D = doc.generate_scene(state)
	world.add_child(ship)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "seed": 4925})
	fx.defer_initial_cuts = true
	fx.add_ship("g6", ship, {"faction": faction, "cls": cls, "size": 1.0, "shielded": false})
	var s = fx.ship("g6")
	DEATH.precompute(fx, s, "big", true)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	var job: Dictionary = s.get_meta("cut_job", {})
	_check(not job.has("labels") and s.hull.authored, "%s: an authored hull on the planned cut" % path.get_file())
	await _compare(path.get_file().get_basename().get_slice("_unbaked", 0), job, 2, false)
	fx.release(false)
	fx.queue_free()
	ship.queue_free()
	await process_frame


# The cut's pieces before the polish, the breach and the seal.
static func _raw(job: Dictionary) -> Array:
	var plan: Dictionary = job.get("plan", {})
	var ns: int = (job["seeds"] as PackedVector3Array).size() if plan.is_empty() else int(plan["n_main"]) + int(plan["n_frag"])
	var pieces: Array = DEATH._blank_pieces(job, plan, ns, ns if plan.is_empty() else int(plan["n_main"]))
	for sd: Dictionary in job["surfs"]:
		DEATH._cut_surface(job, sd, pieces, ns, plan, job.get("warp", []), job["seeds"], null)
	return pieces


# _cut's one-thread path from there on, with main's functions or the live ones. `skip` leaves a step out, for the planted faults.
static func _finish(pieces: Array, job: Dictionary, tears: GDScript, caps: GDScript, ms := {}, skip := "") -> Array:
	var plan: Dictionary = job.get("plan", {})
	var faction := str(job.get("faction", ""))
	var envelope: TriangleMesh = SECTION._section_envelope(pieces, null) if bool(job.get("authored", false)) else null
	var t0 := Time.get_ticks_usec()
	if pieces[0].has("wreck_skin") and faction in OPEN_BAY and not plan.is_empty():
		var frag_skin := _faces(pieces.filter(func(pc: Dictionary) -> bool: return bool(pc["frag"])))
		for pc: Dictionary in pieces:
			if bool(pc["frag"]) or skip == "polish": continue
			tears._polish_open_bay_piece(pc, plan, SECTION._section_trimesh(_faces([pc]) + frag_skin), null)
		ms["polish"] = Time.get_ticks_usec() - t0
		if faction == "meridian" and skip != "breach": tears._breach_internal_end_caps(pieces, plan, envelope, null)
		ms["breach"] = Time.get_ticks_usec() - t0 - ms["polish"]
	var t1 := Time.get_ticks_usec()
	for pc: Dictionary in pieces: caps._seal_edges(pc)
	var sides := {}
	for pc: Dictionary in pieces:
		for key: AABB in ((pc.get("_seal", {}) as Dictionary).get("ends", {}) as Dictionary).values(): sides[key] = int(sides.get(key, 0)) + 1
	var t2 := Time.get_ticks_usec()
	if bool(job.get("seam_tell", false)): DEATH._trace_tell(pieces)
	var t3 := Time.get_ticks_usec()
	for pc: Dictionary in pieces: caps._seal_loops(pc, null, envelope, sides)
	ms["edges"] = t2 - t1
	ms["loops"] = Time.get_ticks_usec() - t3
	ms["total"] = Time.get_ticks_usec() - t0 - (t3 - t2)
	return pieces


func _compare(label: String, job: Dictionary, rounds: int, faults: bool) -> void:
	var raw := _raw(job)
	var old: Array = []
	var best := {}   # step -> [main, new]
	for k in rounds * 2:
		var ms := {}
		var pieces := _finish(raw.duplicate(true), job, Main if k % 2 == 0 else TEARS, Main if k % 2 == 0 else CAPS, ms)
		if k == 0: old = pieces
		for step: String in ms:
			var row: Array = best.get_or_add(step, [1e18, 1e18])
			row[k % 2] = minf(row[k % 2], float(ms[step]) / 1000.0)
	DEATH.cut_serial = true
	PROXY.clear_session()
	var new: Array = DEATH._cut(job, null)
	DEATH.cut_serial = false
	var why := _differ(old, new)
	_check(why.is_empty(), "%s: %d pieces, %d vertices, the same to the byte as main's %s" % [label, new.size(), _vertices(new), why])
	# The game cuts on a low-priority worker that borrows helper lanes.
	PROXY.clear_session()
	var out: Array = [[]]
	FX._watch_retired()
	var on_lanes := func() -> void: out[0] = DEATH._cut(job, DEATH.CutAbort.new())
	var tid := WorkerThreadPool.add_task(on_lanes)
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	WorkerThreadPool.wait_for_task_completion(tid)
	why = _differ(old, out[0])
	_check(why.is_empty() and DEATH._lanes_in_use == 0, "%s: the worker lanes give the same pieces and hand every lane back %s" % [label, why])
	_check(_backward(new) == 0, "%s: every cap triangle faces its own way" % label)
	var line := ""
	for step: String in best: line += " %s=%.1f/%.1f" % [step, best[step][0], best[step][1]]
	print("PT10_G6 %s one thread, best of %d, main/new ms:%s" % [label, rounds, line])
	if str(job["faction"]) in OPEN_BAY and new[0].has("wreck_skin"):
		_check(_moved(raw, new) > 0 and _lips(new) > 0, "%s: the open bays stay torn (%d bent room corners, %d raised lip corners)" % [label, _moved(raw, new), _lips(new)])
	if faults: _planted(label, job, raw, new)


# ---------------------------------------------------------------- 7. planted faults

func _planted(label: String, job: Dictionary, raw: Array, good: Array) -> void:
	var c := 0
	while not good[c].has("cap") or _lips([good[c]]) == 0: c += 1
	_check(_differ(good, good.duplicate(true)).is_empty(), "%s faults: an untouched copy passes" % label)
	var lipless: Array = good.duplicate(true)
	var col: PackedColorArray = lipless[c]["cap"][Mesh.ARRAY_COLOR]
	for part: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR]:
		var kept: Variant = lipless[c]["cap"][part].duplicate()
		kept.clear()
		for t in range(0, col.size(), 3):
			if not col.slice(t, t + 3).has(DEATH.LIP_MID): kept.append_array(lipless[c]["cap"][part].slice(t, t + 3))
		lipless[c]["cap"][part] = kept
	_check(not _differ(good, lipless).is_empty() and _lips([lipless[c]]) == 0, "%s faults: a dropped lip is caught" % label)
	var open: Array = good.duplicate(true)
	open[c].erase("cap")
	_check(not _differ(good, open).is_empty(), "%s faults: a dropped cap is caught" % label)
	var turned: Array = good.duplicate(true)
	var v: PackedVector3Array = turned[c]["cap"][Mesh.ARRAY_VERTEX]
	var first := v[1]
	v[1] = v[2]
	v[2] = first
	turned[c]["cap"][Mesh.ARRAY_VERTEX] = v
	_check(not _differ(good, turned).is_empty() and _backward(turned) == 1, "%s faults: a cap triangle turned over is caught" % label)
	var bit: Array = good.duplicate(true)
	var bytes := (bit[c]["cap"][Mesh.ARRAY_VERTEX] as PackedVector3Array).to_byte_array()
	bytes[0] ^= 1
	bit[c]["cap"][Mesh.ARRAY_VERTEX] = bytes.to_vector3_array()
	_check(not _differ(good, bit).is_empty(), "%s faults: one last bit is caught" % label)
	var straight := _finish(raw.duplicate(true), job, TEARS, CAPS, {}, "polish")
	_check(not _differ(good, straight).is_empty() and _moved(raw, straight) < _moved(raw, good), "%s faults: rooms left straight are caught" % label)
	if str(job["faction"]) == "meridian":
		var shut := _finish(raw.duplicate(true), job, TEARS, CAPS, {}, "breach")
		_check(not _differ(good, shut).is_empty(), "%s faults: an end cap left shut is caught" % label)
	# One triangle gets a corner of its own, a few weld widths off, so its edges no longer meet their neighbours'.
	var pc: Dictionary = raw[c].duplicate(true)
	var apart: Dictionary = pc.duplicate(true)
	var arr: Array = apart["surfs"][0]["arrays"]
	var at: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var t := idx.size() / 2
	at.append(at[idx[t]] + Vector3.ONE * 1e-3)
	idx[t] = at.size() - 1
	arr[Mesh.ARRAY_VERTEX] = at
	arr[Mesh.ARRAY_INDEX] = idx
	CAPS._seal_edges(pc)
	CAPS._seal_edges(apart)
	_check(int(apart["boundary_edges"]) > int(pc["boundary_edges"]), "%s faults: an edge that no longer meets its neighbour is caught" % label)


static func _vertices(pieces: Array) -> int:
	var n := 0
	for pc: Dictionary in pieces:
		for sd: Dictionary in pc["surfs"]: n += (sd["arrays"][Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	return n


# How far to the side the rooms reach. The plating stands at 1.5.
static func _widest(pc: Dictionary) -> float:
	var far := 0.0
	for sd: Dictionary in pc["surfs"]:
		if bool(sd["interior"]):
			for p: Vector3 in sd["arrays"][Mesh.ARRAY_VERTEX]: far = maxf(far, absf(p.z) if p.is_finite() else 0.0)
	return far


# Where two sets of pieces first differ, byte by byte, or "".
static func _differ(a: Array, b: Array) -> String:
	if a.size() != b.size(): return "(%d pieces against %d)" % [a.size(), b.size()]
	for c in a.size():
		var pa: Dictionary = a[c]
		var pb: Dictionary = b[c]
		if pa.keys() != pb.keys(): return "(piece %d: %s against %s)" % [c, pa.keys(), pb.keys()]
		for key: String in pa:
			if key == "surfs":
				if pa[key].size() != pb[key].size(): return "(piece %d: %d surfaces against %d)" % [c, pa[key].size(), pb[key].size()]
				for i in pa[key].size():
					for part: String in pa[key][i]:
						if part != "arrays" and var_to_bytes(pa[key][i][part]) != var_to_bytes(pb[key][i].get(part)): return "(piece %d surface %d: %s)" % [c, i, part]
					for j in Mesh.ARRAY_MAX:
						if var_to_bytes(pa[key][i]["arrays"][j]) != var_to_bytes(pb[key][i]["arrays"][j]): return "(piece %d surface %d: array %d)" % [c, i, j]
			elif not key.ends_with("_usec") and var_to_bytes(pa[key]) != var_to_bytes(pb[key]): return "(piece %d: %s)" % [c, key]
	return ""


# ---------------------------------------------------------------- main at 1487cdae4c, frozen

# Never edit these to follow the live files: they are what those are held against. Copied from them by script, comments left
# out. The helpers this issue did not touch are the live ones.
class Main:
	static func _open_bay_hull_slices(pc: Dictionary, abort: DEATH.CutAbort) -> Dictionary:
		var hbox := AABB()
		var has_h := false
		var pts := PackedVector3Array()
		var surfs: Array = pc["surfs"]
		for si: int in surfs.size():
			if not is_same(abort, null) and abort.cancelled():
				return {}
			var sd: Dictionary = surfs[si]
			if bool(sd.get("interior", false)) or sd.has("joint_face"):
				continue
			var arr: Array = sd["arrays"]
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var nv: int = vs.size()
			var stride: int = maxi(1, nv / 96)
			for i: int in nv:
				var p: Vector3 = vs[i]
				if not p.is_finite():
					continue
				if not has_h:
					hbox = AABB(p, Vector3.ZERO)
					has_h = true
				else:
					hbox = hbox.expand(p)
				if (i % stride) == 0:
					pts.append(p)
		if not has_h:
			return {}
		var nbins := 32
		var x0: float = hbox.position.x
		var span_x: float = maxf(hbox.size.x, 1e-4)
		var inv_dx: float = float(nbins) / span_x
		var ylo := PackedFloat32Array()
		var yhi := PackedFloat32Array()
		var zlo := PackedFloat32Array()
		var zhi := PackedFloat32Array()
		var cnt := PackedInt32Array()
		ylo.resize(nbins); ylo.fill(INF)
		yhi.resize(nbins); yhi.fill(-INF)
		zlo.resize(nbins); zlo.fill(INF)
		zhi.resize(nbins); zhi.fill(-INF)
		cnt.resize(nbins); cnt.fill(0)
		for si: int in surfs.size():
			var sd: Dictionary = surfs[si]
			if bool(sd.get("interior", false)) or sd.has("joint_face"):
				continue
			var arr: Array = sd["arrays"]
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for i: int in vs.size():
				var p: Vector3 = vs[i]
				if not p.is_finite():
					continue
				var bi: int = clampi(int(floor((p.x - x0) * inv_dx)), 0, nbins - 1)
				if p.y < ylo[bi]: ylo[bi] = p.y
				if p.y > yhi[bi]: yhi[bi] = p.y
				if p.z < zlo[bi]: zlo[bi] = p.z
				if p.z > zhi[bi]: zhi[bi] = p.z
				cnt[bi] += 1
		var ylo_d := PackedFloat32Array()
		var yhi_d := PackedFloat32Array()
		var zlo_d := PackedFloat32Array()
		var zhi_d := PackedFloat32Array()
		var has_d := PackedByteArray()
		ylo_d.resize(nbins); yhi_d.resize(nbins)
		zlo_d.resize(nbins); zhi_d.resize(nbins)
		has_d.resize(nbins)
		for bi: int in nbins:
			var min_y: float = INF
			var max_y: float = -INF
			var min_z: float = INF
			var max_z: float = -INF
			var found := false
			for off: int in [-1, 0, 1]:
				var j: int = clampi(bi + off, 0, nbins - 1)
				if cnt[j] <= 0:
					continue
				if ylo[j] < min_y: min_y = ylo[j]
				if yhi[j] > max_y: max_y = yhi[j]
				if zlo[j] < min_z: min_z = zlo[j]
				if zhi[j] > max_z: max_z = zhi[j]
				found = true
			ylo_d[bi] = min_y
			yhi_d[bi] = max_y
			zlo_d[bi] = min_z
			zhi_d[bi] = max_z
			has_d[bi] = 1 if found else 0
		return {"box": hbox, "x0": x0, "inv_dx": inv_dx, "nbins": nbins,
			"ylo": ylo, "yhi": yhi, "zlo": zlo, "zhi": zhi, "cnt": cnt,
			"ylo_d": ylo_d, "yhi_d": yhi_d, "zlo_d": zlo_d, "zhi_d": zhi_d, "has_d": has_d,
			"pts": pts}


	static func _open_bay_bend_vertex(plan: Dictionary, p: Vector3, hbox: AABB, slices: Dictionary, piece_tm: TriangleMesh, L: float, peel_zones: Array = [], faction: String = "") -> Vector3:
		var is_meridian: bool = faction == "meridian"
		var band: float = L * (0.056 if is_meridian else 0.068)
		var bend_scale: float = 0.45 if is_meridian else 1.0
		var breaks: Array = plan.get("breaks", [])
		var center: Vector3 = hbox.get_center()
		var best_dist: float = INF
		var best_idx: int = -1
		var best_f: float = 0.0
		for bi: int in breaks.size():
			var br: Dictionary = breaks[bi]
			if br.has("parent") or br.has("span"):
				continue
			var f: float = PEEL._sunward_break_dist(br, p)
			var af: float = absf(f)
			if af < best_dist:
				best_dist = af
				best_idx = bi
				best_f = f
		var out_p: Vector3 = p
		var k_t: float = 24.0 / maxf(L, 0.1)
		var jag1: float = 0.5 + 0.5 * sin(p.y * k_t * 1.15 + p.z * k_t * 0.85)
		var jag2: float = 0.5 + 0.5 * cos(p.z * k_t * 1.25 - p.y * k_t * 0.75)
		var check_tol: float = L * 0.008
		if best_idx >= 0 and best_dist < band:
			var br: Dictionary = breaks[best_idx]
			var t: float = clampf(1.0 - best_dist / band, 0.0, 1.0)
			var w: float = t * t
			var n_raw_br: Variant = br.get("n", Vector3.RIGHT)
			var n_br: Vector3 = (n_raw_br as Vector3).normalized() if (n_raw_br is Vector3 and (n_raw_br as Vector3).length_squared() > 1e-8) else Vector3.RIGHT
			var inward_n: Vector3 = n_br if best_f >= 0.0 else -n_br
			var setback: float = L * 0.017 * (0.72 if is_meridian else 1.0) * w * (0.40 + 0.60 * jag1)
			var to_cy: float = center.y - p.y
			var inward_y: float = (1.0 if to_cy >= 0.0 else -1.0) * minf(absf(to_cy) * 0.25, L * 0.011 * bend_scale * w * (0.30 + 0.70 * jag2))
			var to_cz: float = center.z - p.z
			var inward_z: float = (1.0 if to_cz >= 0.0 else -1.0) * minf(absf(to_cz) * 0.25, L * 0.009 * bend_scale * w * (0.35 + 0.65 * jag1))
			var disp: Vector3 = inward_n * setback + Vector3(0.0, inward_y, inward_z)
			for frac: float in [1.0, 0.5, 0.25]:
				var cand: Vector3 = out_p + disp * frac
				if hbox.has_point(cand) and TEARS._open_bay_in_slice(slices, cand, 0.0) and TEARS._open_bay_point_enclosed(piece_tm, cand, check_tol):
					var new_f: float = PEEL._sunward_break_dist(br, cand)
					if (best_f >= 0.0 and new_f > 0.0) or (best_f < 0.0 and new_f < 0.0):
						out_p = cand
						break
		for pz_i: int in peel_zones.size():
			var peel: Dictionary = peel_zones[pz_i]
			var x0: float = float(peel["x0"])
			var x1: float = float(peel["x1"])
			if out_p.x < x0 - L * 0.025 or out_p.x > x1 + L * 0.025:
				continue
			var at_p: Vector3 = peel["at"]
			var n_in: Vector3 = peel["n_in"]
			var bay_d: float = maxf(float(peel["bay_depth"]), L * 0.03)
			var into: float = (out_p - at_p).dot(n_in)
			if into < -L * 0.015 or into > bay_d * 0.72:
				continue
			var top_w: float = clampf(1.0 - maxf(into, 0.0) / (bay_d * 0.72), 0.0, 1.0)
			var sx: float = maxf(x1 - x0, 1e-4)
			var u_p: float = clampf((out_p.x - x0) / sx, 0.0, 1.0)
			var hb: float = maxf(float(peel["half_beam"]), L * 0.05)
			var zn: float = clampf(out_p.z / hb, -1.0, 1.0)
			var pocket_d: float = PEEL._sunward_peel_blast_sdf(out_p, peel, false)
			var rim_w: float = clampf(1.0 - maxf(pocket_d, 0.0) / maxf(L * 0.075, 1e-4), 0.0, 1.0)
			var bw_p: float = top_w * (0.35 + 0.65 * rim_w * rim_w)
			if bw_p <= 0.02:
				continue
			var sag_wave: float = 0.45 + 0.55 * sin(u_p * 11.4 + zn * 3.7 + 0.4)
			var tilt_x: float = sin(u_p * 13.7 + zn * 3.1 - 0.6) * L * 0.020 * bw_p
			var to_cz_p: float = center.z - out_p.z
			var bend_z_raw: float = cos(u_p * 9.4 - zn * 4.3 + 0.9) * L * 0.014 * bw_p
			var bend_z: float = clampf(bend_z_raw, -absf(to_cz_p) * 0.35, absf(to_cz_p) * 0.35)
			if to_cz_p != 0.0 and bend_z * to_cz_p < 0.0:
				bend_z *= 0.35
			var disp_p: Vector3 = n_in * (L * 0.024 * bw_p * sag_wave) + Vector3(tilt_x, 0.0, bend_z)
			for frac_p: float in [1.0, 0.5, 0.25]:
				var cand_p: Vector3 = out_p + disp_p * frac_p
				if hbox.has_point(cand_p) and TEARS._open_bay_in_slice(slices, cand_p, 0.0) and TEARS._open_bay_point_enclosed(piece_tm, cand_p, check_tol):
					out_p = cand_p
					break
		var bite: Dictionary = plan.get("bite", {})
		if not bite.is_empty() and bite.has("drill"):
			var drill: float = maxf(float(bite["drill"]), 1e-4)
			var ev: Vector2 = TEARS._open_bay_bite_eval(bite, out_p)
			if ev.x < 1.08 and ev.y > -drill * 0.48 and ev.y < drill * 0.15:
				var radial_w: float = clampf(1.0 - maxf(ev.x - 0.55, 0.0) / 0.53, 0.0, 1.0)
				var depth_w: float = clampf((ev.y + drill * 0.48) / (drill * 0.30), 0.0, 1.0)
				var bw: float = radial_w * radial_w * depth_w * depth_w
				var out_v: Vector3 = bite["out"]
				var to_cy2: float = center.y - out_p.y
				var bend_y: float = (1.0 if to_cy2 >= 0.0 else -1.0) * minf(absf(to_cy2) * 0.25, L * 0.007 * bw * (0.30 + 0.70 * jag1))
				var disp_b: Vector3 = -out_v * (L * 0.014 * bw * (0.40 + 0.60 * jag1)) + Vector3(0.0, bend_y, 0.0)
				for frac_b: float in [1.0, 0.5, 0.25]:
					var cand_b: Vector3 = out_p + disp_b * frac_b
					if hbox.has_point(cand_b) and TEARS._open_bay_point_enclosed(piece_tm, cand_b, check_tol):
						var ok_breaks := true
						for bi2: int in breaks.size():
							var br2: Dictionary = breaks[bi2]
							if br2.has("parent") or br2.has("span"):
								continue
							var f0: float = PEEL._sunward_break_dist(br2, out_p)
							var f1: float = PEEL._sunward_break_dist(br2, cand_b)
							if (f0 >= 0.0 and f1 <= 0.0) or (f0 < 0.0 and f1 >= 0.0):
								ok_breaks = false
								break
						if ok_breaks:
							out_p = cand_b
							break
		return out_p


	static func _open_bay_solve_bends(surf_verts: Array, tris_per_surf: Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, abort: DEATH.CutAbort, peel_zones: Array = [], faction: String = "") -> Dictionary:
		var q_bend: float = maxf(L * 0.000001, 1e-6)
		var bweld := {}
		var bend_orig := PackedVector3Array()
		var bend_pos := PackedVector3Array()
		var surf_bwid: Array = []
		var surf_moved := PackedByteArray()
		surf_moved.resize(surf_verts.size())
		surf_moved.fill(0)
		var any_moved := false
		var breaks: Array = plan.get("breaks", [])
		var bite: Dictionary = plan.get("bite", {})
		var has_bite: bool = not bite.is_empty() and bite.has("drill")
		var bite_c: Vector3 = (bite["c"] as Vector3) if has_bite else Vector3.ZERO
		var bite_r2: float = 0.0
		if has_bite:
			var bite_r: float = maxf(float(bite["rx"]), float(bite["ry"])) * 1.45 + float(bite["drill"]) * 0.70
			bite_r2 = bite_r * bite_r
		var band: float = L * 0.072
		var t_breaks: Array = []
		var t_xlo := PackedFloat32Array()
		var t_xhi := PackedFloat32Array()
		var wave_pad: float = band + L * 0.16
		for bi: int in breaks.size():
			var br: Dictionary = breaks[bi]
			if br.has("parent") or br.has("span"):
				continue
			t_breaks.append(br)
			var at_v: Variant = br.get("at", Vector3.ZERO)
			var bx0: float = (at_v as Vector3).x if at_v is Vector3 else 0.0
			var bx1: float = bx0
			if br.has("path") and br["path"] is PackedVector2Array:
				for pt_b: Vector2 in br["path"]:
					if pt_b.x < bx0: bx0 = pt_b.x
					if pt_b.x > bx1: bx1 = pt_b.x
			t_xlo.append(bx0 - wave_pad)
			t_xhi.append(bx1 + wave_pad)
		for k: int in surf_verts.size():
			if not is_same(abort, null) and abort.cancelled():
				return {}
			var vs: PackedVector3Array = surf_verts[k]
			var tris: PackedInt32Array = tris_per_surf[k]
			var bwid := PackedInt32Array()
			bwid.resize(vs.size())
			bwid.fill(-1)
			var seen := PackedByteArray()
			seen.resize(vs.size())
			seen.fill(0)
			for i: int in tris.size():
				var vi: int = tris[i]
				if vi < 0 or vi >= vs.size():
					continue
				if seen[vi] != 0:
					continue
				seen[vi] = 1
				var p: Vector3 = vs[vi]
				if not p.is_finite():
					continue
				var maybe_active: bool = has_bite and p.distance_squared_to(bite_c) <= bite_r2
				if not maybe_active:
					for bi: int in t_breaks.size():
						if p.x < t_xlo[bi] or p.x > t_xhi[bi]:
							continue
						if absf(PEEL._sunward_break_dist(t_breaks[bi], p)) < band:
							maybe_active = true
							break
				if not maybe_active:
					for pz_i: int in peel_zones.size():
						var peel: Dictionary = peel_zones[pz_i]
						if p.x >= float(peel["x0"]) - L * 0.03 and p.x <= float(peel["x1"]) + L * 0.03:
							var into: float = (p - (peel["at"] as Vector3)).dot(peel["n_in"] as Vector3)
							if into >= -L * 0.02 and into <= maxf(float(peel["bay_depth"]), L * 0.03) * 0.74:
								maybe_active = true
								break
				if not maybe_active:
					continue
				var wk := Vector3i(roundi(p.x / q_bend), roundi(p.y / q_bend), roundi(p.z / q_bend))
				var w: int = int(bweld.get(wk, -1))
				if w < 0:
					var q: Vector3 = _open_bay_bend_vertex(plan, p, hbox, slices, envelope, L, peel_zones, faction)
					if q != p:
						w = bend_orig.size()
						bweld[wk] = w
						bend_orig.append(p)
						bend_pos.append(q)
						any_moved = true
					else:
						bweld[wk] = -2
						continue
				elif w == -2:
					continue
				bwid[vi] = w
				surf_moved[k] = 1
			surf_bwid.append(bwid)
		if any_moved:
			var act_wa := PackedInt32Array()
			var act_wb := PackedInt32Array()
			var act_wc := PackedInt32Array()
			var act_oa := PackedVector3Array()
			var act_ob := PackedVector3Array()
			var act_oc := PackedVector3Array()
			var act_n0 := PackedVector3Array()
			var act_a0sq := PackedFloat32Array()
			for k: int in surf_verts.size():
				if surf_moved[k] == 0:
					continue
				var vs: PackedVector3Array = surf_verts[k]
				var tris: PackedInt32Array = tris_per_surf[k]
				var bwid: PackedInt32Array = surf_bwid[k]
				for t: int in range(0, tris.size() - 2, 3):
					var ia: int = tris[t]
					var ib: int = tris[t + 1]
					var ic: int = tris[t + 2]
					if not PEEL._sunward_valid_tri(vs, ia, ib, ic):
						continue
					var wa: int = bwid[ia]
					var wb: int = bwid[ib]
					var wc: int = bwid[ic]
					if wa < 0 and wb < 0 and wc < 0:
						continue
					var oa: Vector3 = vs[ia]
					var ob: Vector3 = vs[ib]
					var oc: Vector3 = vs[ic]
					var n0: Vector3 = (ob - oa).cross(oc - oa)
					var a0_sq: float = n0.length_squared()
					if not is_finite(a0_sq) or a0_sq <= 1e-22:
						continue
					act_wa.append(wa); act_wb.append(wb); act_wc.append(wc)
					act_oa.append(oa); act_ob.append(ob); act_oc.append(oc)
					act_n0.append(n0); act_a0sq.append(a0_sq)
			var converged := false
			for pass_i: int in 32:
				if not is_same(abort, null) and abort.cancelled():
					return {}
				var relax := {}
				for ai: int in act_wa.size():
					var wa: int = act_wa[ai]
					var wb: int = act_wb[ai]
					var wc: int = act_wc[ai]
					var da: Vector3 = (bend_pos[wa] - bend_orig[wa]) if wa >= 0 else Vector3.ZERO
					var db: Vector3 = (bend_pos[wb] - bend_orig[wb]) if wb >= 0 else Vector3.ZERO
					var dc: Vector3 = (bend_pos[wc] - bend_orig[wc]) if wc >= 0 else Vector3.ZERO
					if da == Vector3.ZERO and db == Vector3.ZERO and dc == Vector3.ZERO:
						continue
					var oa: Vector3 = act_oa[ai]
					var ob: Vector3 = act_ob[ai]
					var oc: Vector3 = act_oc[ai]
					var pa: Vector3 = (bend_pos[wa] if oa == bend_orig[wa] else oa + da) if wa >= 0 and da != Vector3.ZERO else oa
					var pb: Vector3 = (bend_pos[wb] if ob == bend_orig[wb] else ob + db) if wb >= 0 and db != Vector3.ZERO else ob
					var pc_v: Vector3 = (bend_pos[wc] if oc == bend_orig[wc] else oc + dc) if wc >= 0 and dc != Vector3.ZERO else oc
					var n1: Vector3 = (pb - pa).cross(pc_v - pa)
					var a1_sq: float = n1.length_squared()
					var a0_sq: float = act_a0sq[ai]
					if a1_sq < a0_sq * 0.09 or act_n0[ai].dot(n1) < sqrt(a0_sq * a1_sq) * 0.86:
						if wa >= 0: relax[wa] = true
						if wb >= 0: relax[wb] = true
						if wc >= 0: relax[wc] = true
				if relax.is_empty():
					converged = true
					break
				for w: int in relax:
					bend_pos[w] = bend_orig[w] if pass_i >= 4 else bend_orig[w].lerp(bend_pos[w], 0.5)
			if not converged:
				bend_pos = bend_orig.duplicate()
				surf_moved.fill(0)
		return {"bwid": surf_bwid, "orig": bend_orig, "pos": bend_pos, "surf_moved": surf_moved}


	static func _open_bay_compact_surface(arr: Array, keep_tris: PackedInt32Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, do_bend: bool, shift_uv: bool = true, bwid: PackedInt32Array = PackedInt32Array(), bend_orig: PackedVector3Array = PackedVector3Array(), bend_pos: PackedVector3Array = PackedVector3Array()) -> Array:
		var old_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nv: int = old_v.size()
		var remap := PackedInt32Array()
		remap.resize(nv)
		remap.fill(-1)
		var order := PackedInt32Array()
		var nidx := PackedInt32Array()
		for t: int in range(0, keep_tris.size() - 2, 3):
			var oa: int = keep_tris[t]
			var ob: int = keep_tris[t + 1]
			var oc: int = keep_tris[t + 2]
			if not PEEL._sunward_valid_tri(old_v, oa, ob, oc):
				continue
			for o: int in [oa, ob, oc]:
				var m: int = remap[o]
				if m < 0:
					m = order.size()
					remap[o] = m
					order.append(o)
				nidx.append(m)
		var n_ord: int = order.size()
		var orig_v := PackedVector3Array()
		var pv := PackedVector3Array()
		orig_v.resize(n_ord)
		pv.resize(n_ord)
		var use_bwid: PackedInt32Array = bwid
		var use_orig: PackedVector3Array = bend_orig
		var use_pos: PackedVector3Array = bend_pos
		if do_bend and use_bwid.size() != nv:
			var solved: Dictionary = _open_bay_solve_bends([old_v], [keep_tris], plan, hbox, slices, envelope, L, null)
			var bwid_arr: Array = solved.get("bwid", [])
			if not bwid_arr.is_empty():
				use_bwid = bwid_arr[0]
				use_orig = solved["orig"]
				use_pos = solved["pos"]
		var any_moved := false
		var has_solved: bool = do_bend and use_bwid.size() == nv and not use_orig.is_empty()
		for i: int in n_ord:
			var o: int = order[i]
			var p: Vector3 = old_v[o]
			orig_v[i] = p
			var q: Vector3 = p
			if has_solved:
				var w: int = use_bwid[o]
				if w >= 0:
					var bo: Vector3 = use_orig[w]
					var bp: Vector3 = use_pos[w]
					var disp: Vector3 = bp - bo
					if disp != Vector3.ZERO:
						q = bp if p == bo else p + disp
			pv[i] = q
			if q != p:
				any_moved = true
		var na: Array = []
		na.resize(Mesh.ARRAY_MAX)
		var dn := PackedVector3Array()
		var has_n: bool = arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv
		if has_n:
			var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			dn.resize(n_ord)
			for i: int in n_ord:
				dn[i] = sn[order[i]]
		var dt := PackedFloat32Array()
		var has_t: bool = arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4
		if has_t:
			var st: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
			dt.resize(n_ord * 4)
			for i: int in n_ord:
				var o4: int = order[i] * 4
				dt[i * 4] = st[o4]
				dt[i * 4 + 1] = st[o4 + 1]
				dt[i * 4 + 2] = st[o4 + 2]
				dt[i * 4 + 3] = st[o4 + 3]
		var duv := PackedVector2Array()
		var has_uv: bool = arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == nv
		if has_uv:
			var s2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
			duv.resize(n_ord)
			for i: int in n_ord:
				duv[i] = s2[order[i]]
		var duv2 := PackedVector2Array()
		var has_uv2: bool = arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == nv
		if has_uv2:
			var s2b: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
			duv2.resize(n_ord)
			for i: int in n_ord:
				duv2[i] = s2b[order[i]]
		var dc := PackedColorArray()
		var has_c: bool = arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv
		if has_c:
			var sc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
			dc.resize(n_ord)
			for i: int in n_ord:
				dc[i] = sc[order[i]]
		if any_moved and shift_uv and has_uv:
			var orig_uv: PackedVector2Array = duv.duplicate()
			var uv_set := PackedByteArray()
			uv_set.resize(n_ord)
			uv_set.fill(0)
			for t: int in range(0, nidx.size() - 2, 3):
				var ia: int = nidx[t]
				var ib: int = nidx[t + 1]
				var ic: int = nidx[t + 2]
				if pv[ia] == orig_v[ia] and pv[ib] == orig_v[ib] and pv[ic] == orig_v[ic]:
					continue
				var ab: Vector3 = orig_v[ib] - orig_v[ia]
				var ac: Vector3 = orig_v[ic] - orig_v[ia]
				var n0: Vector3 = ab.cross(ac)
				var area2: float = n0.length_squared()
				if area2 <= 1e-22:
					continue
				var dub: Vector2 = orig_uv[ib] - orig_uv[ia]
				var duc: Vector2 = orig_uv[ic] - orig_uv[ia]
				var eb: Vector3 = ac.cross(n0) / area2
				var ec: Vector3 = n0.cross(ab) / area2
				var gu: Vector3 = eb * dub.x + ec * duc.x
				var gv: Vector3 = eb * dub.y + ec * duc.y
				if not (gu.is_finite() and gv.is_finite()):
					continue
				for k: int in 3:
					var vi: int = nidx[t + k]
					var delta: Vector3 = pv[vi] - orig_v[vi]
					if delta.length_squared() <= 1e-14:
						continue
					var target_uv: Vector2 = orig_uv[vi] + Vector2(delta.dot(gu), delta.dot(gv))
					if uv_set[vi] == 0:
						duv[vi] = target_uv
						uv_set[vi] = 1
					elif duv[vi].distance_squared_to(target_uv) > 1e-10:
						var ni: int = pv.size()
						pv.append(pv[vi])
						if has_n:
							dn.append(dn[vi])
						if has_t:
							var t4: int = vi * 4
							dt.append_array(PackedFloat32Array([dt[t4], dt[t4 + 1], dt[t4 + 2], dt[t4 + 3]]))
						duv.append(target_uv)
						if has_uv2:
							duv2.append(duv2[vi])
						if has_c:
							dc.append(dc[vi])
						nidx[t + k] = ni
		na[Mesh.ARRAY_VERTEX] = pv
		if has_n:
			na[Mesh.ARRAY_NORMAL] = dn
		if has_t:
			na[Mesh.ARRAY_TANGENT] = dt
		if has_uv:
			na[Mesh.ARRAY_TEX_UV] = duv
		if has_uv2:
			na[Mesh.ARRAY_TEX_UV2] = duv2
		if has_c:
			na[Mesh.ARRAY_COLOR] = dc
		na[Mesh.ARRAY_INDEX] = nidx
		return na


	static func _polish_open_bay_piece(pc: Dictionary, plan: Dictionary, piece_tm: TriangleMesh, abort: DEATH.CutAbort) -> void:
		var slices: Dictionary = _open_bay_hull_slices(pc, abort)
		if slices.is_empty():
			return
		var L: float = maxf(float(pc.get("L", plan.get("L", 1.0))), 0.1)
		var pc_faction: String = str(pc.get("faction", ""))
		var hbox: AABB = slices["box"]
		var hbox_grow: AABB = hbox.grow(L * 0.004)
		var hull_pts: PackedVector3Array = slices["pts"]
		var bite: Dictionary = plan.get("bite", {})
		var has_drill: bool = not bite.is_empty() and bite.has("drill")
		var drill: float = float(bite.get("drill", 0.0)) if has_drill else 0.0
		var bite_c: Vector3 = (bite["c"] as Vector3) if has_drill else Vector3.ZERO
		var bite_r2: float = 0.0
		if has_drill:
			var bite_r: float = maxf(float(bite["rx"]), float(bite["ry"])) * 1.45 + drill * 0.70
			bite_r2 = bite_r * bite_r
		var slice_margin: float = L * 0.018
		var edge_band: float = L * 0.05
		var piece_tol: float = L * 0.010
		var nbins_s: int = int(slices["nbins"])
		var x0_s: float = float(slices["x0"])
		var inv_dx_s: float = float(slices["inv_dx"])
		var ylo_d: PackedFloat32Array = slices["ylo_d"]
		var yhi_d: PackedFloat32Array = slices["yhi_d"]
		var zlo_d: PackedFloat32Array = slices["zlo_d"]
		var zhi_d: PackedFloat32Array = slices["zhi_d"]
		var has_d: PackedByteArray = slices["has_d"]
		var active_breaks: Array = []
		var br_xlo := PackedFloat32Array()
		var br_xhi := PackedFloat32Array()
		var br_pad: float = edge_band + L * 0.16
		for br_a: Dictionary in plan.get("breaks", []):
			if br_a.has("parent"):
				continue
			active_breaks.append(br_a)
			var at_a: Variant = br_a.get("at", Vector3.ZERO)
			var ax0: float = (at_a as Vector3).x if at_a is Vector3 else 0.0
			var ax1: float = ax0
			if br_a.has("path") and br_a["path"] is PackedVector2Array:
				for pt_a: Vector2 in br_a["path"]:
					if pt_a.x < ax0: ax0 = pt_a.x
					if pt_a.x > ax1: ax1 = pt_a.x
			br_xlo.append(ax0 - br_pad)
			br_xhi.append(ax1 + br_pad)
		var has_piece_tm: bool = not is_same(piece_tm, null) and not active_breaks.is_empty()
		var q_encl: float = maxf(L * 0.0002, 1e-5)
		var encl_cache := {}
		var surfs: Array = pc["surfs"]
		var in_surfs := PackedInt32Array()
		var kept_per_surf: Array = []
		for si: int in surfs.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var sd: Dictionary = surfs[si]
			if not bool(sd.get("interior", false)) or sd.has("joint_face"):
				continue
			if not bool(sd.get("fixture_lens", false)):
				var sd_arr_in: Array = sd["arrays"]
				sd["arrays"] = PEEL._sunward_carve_interior_surface(sd_arr_in, plan, [], hbox, L, true, abort, pc_faction)
				if not is_same(abort, null) and abort.cancelled():
					return
			var is_liner: bool = bool(sd.get("room_finish", false))
			var arr: Array = sd["arrays"]
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var nv_s: int = vs.size()
			var v_box := PackedByteArray()
			v_box.resize(nv_s)
			var v_slice := PackedByteArray()
			v_slice.resize(nv_s)
			for vi: int in nv_s:
				var pv: Vector3 = vs[vi]
				if not pv.is_finite() or not hbox_grow.has_point(pv):
					v_box[vi] = 0
					v_slice[vi] = 0
					continue
				v_box[vi] = 1
				var bi_s: int = clampi(int(floor((pv.x - x0_s) * inv_dx_s)), 0, nbins_s - 1)
				if has_d[bi_s] == 0 or (pv.y >= ylo_d[bi_s] - slice_margin and pv.y <= yhi_d[bi_s] + slice_margin and pv.z >= zlo_d[bi_s] - slice_margin and pv.z <= zhi_d[bi_s] + slice_margin):
					v_slice[vi] = 1
				else:
					v_slice[vi] = 0
			var v_encl := PackedByteArray()
			if has_piece_tm:
				v_encl.resize(nv_s)
				v_encl.fill(0)
			var kept := PackedInt32Array()
			for t: int in range(0, idx.size() - 2, 3):
				var ia: int = idx[t]
				var ib: int = idx[t + 1]
				var ic: int = idx[t + 2]
				if ia < 0 or ib < 0 or ic < 0 or ia >= nv_s or ib >= nv_s or ic >= nv_s:
					continue
				if v_box[ia] == 0 or v_box[ib] == 0 or v_box[ic] == 0:
					continue
				var a: Vector3 = vs[ia]
				var b: Vector3 = vs[ib]
				var c: Vector3 = vs[ic]
				var q: Vector3 = (a + b + c) / 3.0
				var in_bite := false
				if has_drill and q.distance_squared_to(bite_c) <= bite_r2:
					var ev: Vector2 = TEARS._open_bay_bite_eval(bite, q)
					if is_liner:
						if ev.x < 1.08 and ev.y > -drill * 0.48:
							continue
					else:
						if ev.x < 0.72 and ev.y > -drill * 0.14:
							continue
						in_bite = ev.x < 1.15
				if not in_bite:
					if v_slice[ia] == 0 or v_slice[ib] == 0 or v_slice[ic] == 0:
						continue
				if has_piece_tm:
					var near_br := false
					for abi: int in active_breaks.size():
						if q.x < br_xlo[abi] or q.x > br_xhi[abi]:
							continue
						if absf(PEEL._sunward_break_dist(active_breaks[abi], q)) < edge_band:
							near_br = true
							break
					if near_br:
						var encl_ok := true
						for vi_e: int in [ia, ib, ic]:
							var st_e: int = v_encl[vi_e]
							if st_e == 0:
								var pe: Vector3 = vs[vi_e]
								var ek := Vector3i(roundi(pe.x / q_encl), roundi(pe.y / q_encl), roundi(pe.z / q_encl))
								var cached: int = int(encl_cache.get(ek, 0))
								if cached == 0:
									cached = 2 if TEARS._open_bay_point_enclosed(piece_tm, pe, piece_tol) else 1
									encl_cache[ek] = cached
								st_e = cached
								v_encl[vi_e] = st_e
							if st_e == 1:
								encl_ok = false
								break
						if not encl_ok:
							continue
				kept.append(ia)
				kept.append(ib)
				kept.append(ic)
			in_surfs.append(si)
			kept_per_surf.append(kept)
		if in_surfs.is_empty():
			return
		var q_weld: float = maxf(L * 0.002, 1e-5)
		var weld := {}
		var wpos := PackedVector3Array()
		var surf_wid: Array = []
		for k: int in in_surfs.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var sd: Dictionary = surfs[in_surfs[k]]
			var arr_k: Array = sd["arrays"]
			var vs: PackedVector3Array = arr_k[Mesh.ARRAY_VERTEX]
			var kept: PackedInt32Array = kept_per_surf[k]
			var wid := PackedInt32Array()
			wid.resize(vs.size())
			wid.fill(-1)
			for i: int in kept.size():
				var vi: int = kept[i]
				if wid[vi] >= 0:
					continue
				var p: Vector3 = vs[vi]
				var wk := Vector3i(roundi(p.x / q_weld), roundi(p.y / q_weld), roundi(p.z / q_weld))
				var w: int = int(weld.get(wk, -1))
				if w < 0:
					w = wpos.size()
					weld[wk] = w
					wpos.append(p)
				wid[vi] = w
			surf_wid.append(wid)
		var nw: int = wpos.size()
		var root := PackedInt32Array()
		var drop_comp := {}
		if nw > 0:
			root.resize(nw)
			for i: int in nw:
				root[i] = i
			for k: int in in_surfs.size():
				var kept: PackedInt32Array = kept_per_surf[k]
				var wid: PackedInt32Array = surf_wid[k]
				for t: int in range(0, kept.size() - 2, 3):
					var ra: int = PLAN._uf_find(root, wid[kept[t]])
					var rb: int = PLAN._uf_find(root, wid[kept[t + 1]])
					if ra != rb:
						root[rb] = ra
					var rc: int = PLAN._uf_find(root, wid[kept[t + 2]])
					if ra != rc:
						root[rc] = ra
			var comp_lo := {}
			var comp_hi := {}
			var comp_area := {}
			var comp_tris := {}
			var comp_lens := {}
			var w_root := PackedInt32Array()
			w_root.resize(nw)
			for w: int in nw:
				var r: int = PLAN._uf_find(root, w)
				w_root[w] = r
				var p: Vector3 = wpos[w]
				if comp_lo.has(r):
					comp_lo[r] = (comp_lo[r] as Vector3).min(p)
					comp_hi[r] = (comp_hi[r] as Vector3).max(p)
				else:
					comp_lo[r] = p
					comp_hi[r] = p
			for k: int in in_surfs.size():
				var sd: Dictionary = surfs[in_surfs[k]]
				var is_lens: bool = bool(sd.get("fixture_lens", false))
				var arr_c: Array = sd["arrays"]
				var vs: PackedVector3Array = arr_c[Mesh.ARRAY_VERTEX]
				var kept: PackedInt32Array = kept_per_surf[k]
				var wid: PackedInt32Array = surf_wid[k]
				for t: int in range(0, kept.size() - 2, 3):
					var r: int = w_root[wid[kept[t]]]
					var area: float = (vs[kept[t + 1]] - vs[kept[t]]).cross(vs[kept[t + 2]] - vs[kept[t]]).length() * 0.5
					comp_area[r] = float(comp_area.get(r, 0.0)) + area
					comp_tris[r] = int(comp_tris.get(r, 0)) + 1
					if is_lens:
						comp_lens[r] = true
			var tiny_area: float = L * L * 0.00008
			var strip_area: float = L * L * 0.00035
			var orphan_area: float = L * L * 0.006
			var orphan_cands := {}
			for r: int in comp_lo:
				var ext: Vector3 = (comp_hi[r] as Vector3) - (comp_lo[r] as Vector3)
				var max_e: float = maxf(ext.x, maxf(ext.y, ext.z))
				var min_e: float = minf(ext.x, minf(ext.y, ext.z))
				var ca: float = float(comp_area.get(r, 0.0))
				var ct: int = int(comp_tris.get(r, 0))
				var has_lens: bool = bool(comp_lens.get(r, false))
				var is_tiny: bool = (not has_lens) and ca < tiny_area and max_e < L * 0.030 and ct <= 6
				var is_strip: bool = (not has_lens) and min_e < L * 0.0045 and ct <= 10 and ca < strip_area
				if is_tiny or is_strip:
					drop_comp[r] = true
				elif ca < orphan_area:
					orphan_cands[r] = false
			if not orphan_cands.is_empty():
				var near_lim2: float = (L * 0.14) * (L * 0.14)
				for w: int in nw:
					var r: int = w_root[w]
					if orphan_cands.has(r) and not bool(orphan_cands[r]):
						if TEARS._open_bay_near_hull(hull_pts, wpos[w], near_lim2):
							orphan_cands[r] = true
				for r: int in orphan_cands:
					if not bool(orphan_cands[r]):
						drop_comp[r] = true
		var remove_surfs := {}
		var final_per_surf: Array = []
		var live_k := PackedInt32Array()
		var live_verts: Array = []
		var live_tris: Array = []
		var total_n: int = 0
		for k: int in in_surfs.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var si: int = in_surfs[k]
			var sd: Dictionary = surfs[si]
			var kept: PackedInt32Array = kept_per_surf[k]
			var final_tris := PackedInt32Array()
			if not kept.is_empty():
				var wid: PackedInt32Array = surf_wid[k]
				for t: int in range(0, kept.size() - 2, 3):
					var r: int = PLAN._uf_find(root, wid[kept[t]])
					if drop_comp.has(r):
						continue
					final_tris.append(kept[t])
					final_tris.append(kept[t + 1])
					final_tris.append(kept[t + 2])
			final_per_surf.append(final_tris)
			if final_tris.is_empty():
				remove_surfs[si] = true
			else:
				var arr_f: Array = sd["arrays"]
				live_k.append(k)
				live_verts.append(arr_f[Mesh.ARRAY_VERTEX])
				live_tris.append(final_tris)
		if not live_k.is_empty():
			var solved: Dictionary = _open_bay_solve_bends(live_verts, live_tris, plan, hbox, slices, piece_tm, L, abort, [], pc_faction)
			if not is_same(abort, null) and abort.cancelled():
				return
			var bend_bwids: Array = solved.get("bwid", [])
			var bend_orig: PackedVector3Array = solved.get("orig", PackedVector3Array())
			var bend_pos: PackedVector3Array = solved.get("pos", PackedVector3Array())
			for li: int in live_k.size():
				if not is_same(abort, null) and abort.cancelled():
					return
				var k: int = live_k[li]
				var si: int = in_surfs[k]
				var sd: Dictionary = surfs[si]
				var final_tris: PackedInt32Array = final_per_surf[k]
				var bwid_li: PackedInt32Array = bend_bwids[li] if li < bend_bwids.size() else PackedInt32Array()
				var shift_uv: bool = not bool(sd.get("fixture_lens", false))
				var sd_arr_c: Array = sd["arrays"]
				sd["arrays"] = _open_bay_compact_surface(sd_arr_c, final_tris, plan, hbox, slices, piece_tm, L, true, shift_uv, bwid_li, bend_orig, bend_pos)
		if not remove_surfs.is_empty():
			var next_surfs: Array = []
			for si: int in surfs.size():
				if not remove_surfs.has(si):
					next_surfs.append(surfs[si])
			pc["surfs"] = next_surfs
		var final_surfs: Array = pc["surfs"]
		var next_pts := PackedVector3Array()
		for si_n: int in final_surfs.size():
			var sd_n: Dictionary = final_surfs[si_n]
			var arr_n: Array = sd_n["arrays"]
			var vs_n: PackedVector3Array = arr_n[Mesh.ARRAY_VERTEX]
			var nv_n: int = vs_n.size()
			total_n += nv_n
			var step_n: int = maxi(1, nv_n / 120)
			for vi_n: int in range(0, nv_n, step_n):
				next_pts.append(vs_n[vi_n])
		pc["n"] = total_n
		pc["pts"] = next_pts


	static func _end_cap_carve_surface(arr: Array, specs: Array, L: float, normal_min: float, abort: DEATH.CutAbort) -> Dictionary:
		if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
			return {"changed": false, "arr": arr}
		var vl: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		var n0: int = vl.size()
		var idx_in: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		if n0 == 0 or idx_in.size() < 3:
			return {"changed": false, "arr": arr}
		var nrm := PackedVector3Array()
		if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == n0:
			nrm = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
		var tng := PackedFloat32Array()
		if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == n0 * 4:
			tng = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
		var uv := PackedVector2Array()
		if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == n0:
			uv = (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
		var uv2 := PackedVector2Array()
		if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == n0:
			uv2 = (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).duplicate()
		var col := PackedColorArray()
		if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == n0:
			col = (arr[Mesh.ARRAY_COLOR] as PackedColorArray).duplicate()
		var eps: float = maxf(L * 0.014, 1e-4)
		var eps2: float = eps * eps
		var sample_len: float = maxf(L * 0.036, eps * 2.0)
		var out_idx := PackedInt32Array()
		var stack := PackedInt32Array()
		var m := PackedInt32Array([-1, -1, -1])
		var cap_limit: int = 16000
		var carved_any := false
		var steps := 0
		var d_lo: float = -L * 0.015
		var d_hi: float = L * 0.055
		for t: int in range(0, idx_in.size() - 2, 3):
			if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled():
				return {"changed": false, "arr": arr}
			var a0: int = idx_in[t]
			var b0: int = idx_in[t + 1]
			var c0: int = idx_in[t + 2]
			if not PEEL._sunward_valid_tri(vl, a0, b0, c0):
				continue
			var pa0: Vector3 = vl[a0]
			var pb0: Vector3 = vl[b0]
			var pc0: Vector3 = vl[c0]
			var gn: Vector3 = (pb0 - pa0).cross(pc0 - pa0)
			var g_len2: float = gn.length_squared()
			if not is_finite(g_len2) or g_len2 <= 1e-22:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
				continue
			var unit_n: Vector3 = gn / sqrt(g_len2)
			if absf(unit_n.x) <= normal_min:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
				continue
			var cen0: Vector3 = (pa0 + pb0 + pc0) / 3.0
			var hit_spec: Dictionary = {}
			for si: int in specs.size():
				var sp: Dictionary = specs[si]
				var br: Dictionary = sp["br"]
				var in_s: float = float(sp["inward_sign"])
				var d_bx: float = (cen0.x - float(sp["bx"])) * in_s
				var d_br: float = d_bx
				var in_seam := false
				if br.has("path"):
					d_br = (cen0.x - PLAN._break_x(br, cen0.z)) * in_s
				elif bool(br.get("skew_end_cap", false)):
					d_br = PLAN._break_f(br, cen0) * in_s
					if br.has("seam_x"):
						var d_seam: float = (cen0.x - float(br["seam_x"])) * in_s
						in_seam = d_seam >= d_lo and d_seam <= d_hi
				var in_band: bool = (d_bx >= d_lo and d_bx <= d_hi) or (d_br >= d_lo and d_br <= d_hi) or in_seam
				if not in_band:
					continue
				var t_ylo: float = minf(pa0.y, minf(pb0.y, pc0.y))
				var t_yhi: float = maxf(pa0.y, maxf(pb0.y, pc0.y))
				var t_zlo: float = minf(pa0.z, minf(pb0.z, pc0.z))
				var t_zhi: float = maxf(pa0.z, maxf(pb0.z, pc0.z))
				if t_yhi < float(sp["y_lo"]) or t_ylo > float(sp["y_hi"]) or t_zhi < float(sp["z_lo"]) or t_zlo > float(sp["z_hi"]):
					continue
				hit_spec = sp
				break
			if hit_spec.is_empty():
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
				continue
			var fa: float = TEARS._end_cap_breach_sdf(pa0, hit_spec)
			var fb: float = TEARS._end_cap_breach_sdf(pb0, hit_spec)
			var fc: float = TEARS._end_cap_breach_sdf(pc0, hit_spec)
			var lmax2: float = maxf(pa0.distance_squared_to(pb0), maxf(pb0.distance_squared_to(pc0), pc0.distance_squared_to(pa0)))
			if fa <= 0.0 and fb <= 0.0 and fc <= 0.0 and lmax2 <= sample_len * sample_len:
				carved_any = true
				continue
			if fa > sample_len and fb > sample_len and fc > sample_len and lmax2 <= sample_len * sample_len * 4.0:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
				continue
			if lmax2 < eps2:
				if TEARS._end_cap_breach_sdf(cen0, hit_spec) > 0.0:
					out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
				else:
					carved_any = true
				continue
			stack.append(a0); stack.append(b0); stack.append(c0); stack.append(0)
			while not stack.is_empty():
				steps += 1
				if (steps & 255) == 0 and not is_same(abort, null) and abort.cancelled():
					return {"changed": false, "arr": arr}
				var sn: int = stack.size()
				var a: int = stack[sn - 4]
				var b: int = stack[sn - 3]
				var c: int = stack[sn - 2]
				var depth: int = stack[sn - 1]
				stack.resize(sn - 4)
				var qa_c: Vector3 = vl[a]
				var qb_c: Vector3 = vl[b]
				var qc_c: Vector3 = vl[c]
				if depth >= 4:
					if TEARS._end_cap_breach_sdf((qa_c + qb_c + qc_c) / 3.0, hit_spec) > 0.0:
						out_idx.append(a); out_idx.append(b); out_idx.append(c)
					else:
						carved_any = true
					continue
				var s_a: float = TEARS._end_cap_breach_sdf(qa_c, hit_spec)
				var s_b: float = TEARS._end_cap_breach_sdf(qb_c, hit_spec)
				var s_c: float = TEARS._end_cap_breach_sdf(qc_c, hit_spec)
				var marks := 0
				for ei: int in 3:
					var ia: int = a if ei == 0 else (b if ei == 1 else c)
					var ib: int = b if ei == 0 else (c if ei == 1 else a)
					var sa: float = s_a if ei == 0 else (s_b if ei == 1 else s_c)
					var sb: float = s_b if ei == 0 else (s_c if ei == 1 else s_a)
					var qa: Vector3 = vl[ia]
					var qb: Vector3 = vl[ib]
					var l2: float = qa.distance_squared_to(qb)
					var got: int = -1
					if l2 >= eps2 and vl.size() - n0 < cap_limit:
						var cross: bool = (sa <= 0.0) != (sb <= 0.0)
						if not cross and l2 > sample_len * sample_len:
							var n_chk: int = clampi(int(ceil(sqrt(l2) / sample_len)), 2, 8)
							for j_chk: int in range(1, n_chk):
								var sj: float = TEARS._end_cap_breach_sdf(qa.lerp(qb, float(j_chk) / float(n_chk)), hit_spec)
								if (sj <= 0.0) != (sa <= 0.0):
									cross = true
									break
						if cross:
							got = vl.size()
							vl.append((qa + qb) * 0.5)
							if not nrm.is_empty():
								var nn: Vector3 = nrm[ia] + nrm[ib]
								nrm.append(nn.normalized() if nn.length_squared() > 1e-12 else nrm[ia])
							if not tng.is_empty():
								var tv := Vector3(tng[ia * 4] + tng[ib * 4], tng[ia * 4 + 1] + tng[ib * 4 + 1], tng[ia * 4 + 2] + tng[ib * 4 + 2])
								tv = tv.normalized() if tv.length_squared() > 1e-12 else Vector3(tng[ia * 4], tng[ia * 4 + 1], tng[ia * 4 + 2])
								tng.append_array(PackedFloat32Array([tv.x, tv.y, tv.z, tng[ia * 4 + 3]]))
							if not uv.is_empty(): uv.append((uv[ia] + uv[ib]) * 0.5)
							if not uv2.is_empty(): uv2.append((uv2[ia] + uv2[ib]) * 0.5)
							if not col.is_empty(): col.append(col[ia].lerp(col[ib], 0.5))
					m[ei] = got
					if got >= 0:
						marks += 1
				if marks == 0:
					if TEARS._end_cap_breach_sdf((qa_c + qb_c + qc_c) / 3.0, hit_spec) > 0.0:
						out_idx.append(a); out_idx.append(b); out_idx.append(c)
					else:
						carved_any = true
					continue
				var mab: int = m[0]
				var mbc: int = m[1]
				var mca: int = m[2]
				var kids: Array
				if marks == 3:
					kids = [a, mab, mca, mab, b, mbc, mca, mbc, c, mab, mbc, mca]
				elif marks == 1:
					if mab >= 0: kids = [a, mab, c, mab, b, c]
					elif mbc >= 0: kids = [a, b, mbc, a, mbc, c]
					else: kids = [a, b, mca, mca, b, c]
				elif mca < 0: kids = [mab, b, mbc, a, mab, mbc, a, mbc, c]
				elif mab < 0: kids = [mbc, c, mca, b, mbc, mca, b, mca, a]
				else: kids = [mca, a, mab, c, mca, mab, c, mab, b]
				for ki: int in kids.size():
					stack.append(int(kids[ki]))
					if ki % 3 == 2:
						stack.append(depth + 1)
		if not carved_any:
			return {"changed": false, "arr": arr}
		if out_idx.is_empty():
			return {"changed": true, "arr": []}
		var full_arr := arr.duplicate()
		full_arr[Mesh.ARRAY_VERTEX] = vl
		if not nrm.is_empty(): full_arr[Mesh.ARRAY_NORMAL] = nrm
		if not tng.is_empty(): full_arr[Mesh.ARRAY_TANGENT] = tng
		if not uv.is_empty(): full_arr[Mesh.ARRAY_TEX_UV] = uv
		if not uv2.is_empty(): full_arr[Mesh.ARRAY_TEX_UV2] = uv2
		if not col.is_empty(): full_arr[Mesh.ARRAY_COLOR] = col
		return {"changed": true, "arr": PEEL._sunward_compact_raw(full_arr, out_idx)}


	static func _end_cap_break_slab_tm(pieces: Array, br: Dictionary, bx: float, L: float, fallback: TriangleMesh, abort: DEATH.CutAbort) -> TriangleMesh:
		var x_lo: float = bx
		var x_hi: float = bx
		if br.has("path") and br["path"] is PackedVector2Array:
			for pt_p: Vector2 in br["path"]:
				if pt_p.x < x_lo: x_lo = pt_p.x
				if pt_p.x > x_hi: x_hi = pt_p.x
		elif bool(br.get("skew_end_cap", false)):
			if br.has("seam_x"):
				var sx_s: float = float(br["seam_x"])
				if sx_s < x_lo:
					x_lo = sx_s
				if sx_s > x_hi:
					x_hi = sx_s
			var cz_s: float = float(br["cz"]) if br.has("cz") else (br["at"] as Vector3).z
			var hw_s: float = float(br.get("hw", L * 0.25))
			var side_z_s: float = (br["side"] as Vector3).z
			var zk_z_s: float = clampf((br["at"] as Vector3).z + float(br.get("zk", 0.0)) * side_z_s, cz_s - hw_s, cz_s + hw_s)
			for gz_s: float in [cz_s - hw_s, cz_s, zk_z_s, cz_s + hw_s]:
				var xs_s: float = TEARS._end_cap_break_x(br, gz_s, bx)
				if xs_s < x_lo:
					x_lo = xs_s
				if xs_s > x_hi:
					x_hi = xs_s
		var pad: float = L * 0.08
		x_lo -= pad
		x_hi += pad
		var faces := PackedVector3Array()
		for pc: Dictionary in pieces:
			if not is_same(abort, null) and abort.cancelled():
				return fallback
			for sd: Dictionary in pc["surfs"]:
				if not bool(sd.get("skin", false)):
					continue
				var arr: Array = sd["arrays"]
				if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
					continue
				var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var nv: int = vs.size()
				var idx_v: Variant = arr[Mesh.ARRAY_INDEX]
				if idx_v is PackedInt32Array and not (idx_v as PackedInt32Array).is_empty():
					var idx: PackedInt32Array = idx_v
					for t: int in range(0, idx.size() - 2, 3):
						var ia: int = idx[t]
						var ib: int = idx[t + 1]
						var ic: int = idx[t + 2]
						if ia < 0 or ib < 0 or ic < 0 or ia >= nv or ib >= nv or ic >= nv:
							continue
						var a: Vector3 = vs[ia]
						var b: Vector3 = vs[ib]
						var c: Vector3 = vs[ic]
						if maxf(a.x, maxf(b.x, c.x)) < x_lo or minf(a.x, minf(b.x, c.x)) > x_hi:
							continue
						faces.append(a); faces.append(b); faces.append(c)
				else:
					for t: int in range(0, nv - 2, 3):
						var a: Vector3 = vs[t]
						var b: Vector3 = vs[t + 1]
						var c: Vector3 = vs[t + 2]
						if maxf(a.x, maxf(b.x, c.x)) < x_lo or minf(a.x, minf(b.x, c.x)) > x_hi:
							continue
						faces.append(a); faces.append(b); faces.append(c)
		return SECTION._section_trimesh(faces) if not faces.is_empty() else fallback


	static func _breach_piece_end_caps(pc: Dictionary, specs: Array, L: float, abort: DEATH.CutAbort) -> void:
		var surfs: Array = pc["surfs"]
		var drop_surfs := {}
		var any_changed := false
		for si: int in surfs.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var sd: Dictionary = surfs[si]
			var is_skin: bool = bool(sd.get("skin", false))
			var is_liner: bool = bool(sd.get("room_finish", false)) and not sd.has("joint_face")
			if not is_skin and not is_liner:
				continue
			var res: Dictionary = _end_cap_carve_surface(sd["arrays"], specs, L, 0.85, abort)
			if bool(res["changed"]):
				any_changed = true
				var next_arr: Array = res["arr"]
				if next_arr.is_empty():
					drop_surfs[si] = true
				else:
					sd["arrays"] = next_arr
		if any_changed:
			if not drop_surfs.is_empty():
				var kept_surfs: Array = []
				for si: int in surfs.size():
					if not drop_surfs.has(si):
						kept_surfs.append(surfs[si])
				pc["surfs"] = kept_surfs
			var final_surfs: Array = pc["surfs"]
			var next_pts := PackedVector3Array()
			var total_n := 0
			for si_n: int in final_surfs.size():
				var vs_n: PackedVector3Array = final_surfs[si_n]["arrays"][Mesh.ARRAY_VERTEX]
				var nv_n: int = vs_n.size()
				total_n += nv_n
				var step_n: int = maxi(1, nv_n / 120)
				for vi_n: int in range(0, nv_n, step_n):
					if vs_n[vi_n].is_finite():
						next_pts.append(vs_n[vi_n])
			pc["n"] = total_n
			pc["pts"] = next_pts


	static func _breach_internal_end_caps(pieces: Array, plan: Dictionary, envelope: TriangleMesh, abort: DEATH.CutAbort, parallel := false, share_lanes := false,
			reserve_lanes := Callable(), run_batch := Callable()) -> void:
		var breaks: Array = plan.get("breaks", [])
		if pieces.size() < 2 or breaks.is_empty():
			return
		var L: float = maxf(float(plan.get("L", 1.0)), 0.1)
		var n_main: int = mini(int(plan.get("n_main", pieces.size())), pieces.size())
		if n_main < 2:
			return
		var skin_xlo := PackedFloat32Array()
		var skin_xhi := PackedFloat32Array()
		skin_xlo.resize(n_main); skin_xlo.fill(INF)
		skin_xhi.resize(n_main); skin_xhi.fill(-INF)
		for pi: int in n_main:
			if not is_same(abort, null) and abort.cancelled():
				return
			var pc_s: Dictionary = pieces[pi]
			for sd_s: Dictionary in pc_s["surfs"]:
				if not bool(sd_s.get("skin", false)):
					continue
				var vs_s: PackedVector3Array = sd_s["arrays"][Mesh.ARRAY_VERTEX]
				for v_s: Vector3 in vs_s:
					if v_s.is_finite():
						if v_s.x < skin_xlo[pi]: skin_xlo[pi] = v_s.x
						if v_s.x > skin_xhi[pi]: skin_xhi[pi] = v_s.x
		var specs_per_piece: Array = []
		for _i: int in n_main:
			specs_per_piece.append([])
		for bi: int in breaks.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var br: Dictionary = breaks[bi]
			if br.has("parent") or br.has("span"):
				continue
			var bx: float = (br["at"] as Vector3).x
			var neg_pi := -1
			var neg_best := INF
			var pos_pi := -1
			var pos_best := INF
			for pi: int in n_main:
				if skin_xlo[pi] >= skin_xhi[pi]:
					continue
				var mid_x: float = (skin_xlo[pi] + skin_xhi[pi]) * 0.5
				if mid_x < bx and skin_xhi[pi] >= bx - L * 0.14 and skin_xlo[pi] < bx - L * 0.02:
					var gap_n: float = absf(skin_xhi[pi] - bx)
					if gap_n < neg_best:
						neg_best = gap_n
						neg_pi = pi
				elif mid_x > bx and skin_xlo[pi] <= bx + L * 0.14 and skin_xhi[pi] > bx + L * 0.02:
					var gap_p: float = absf(skin_xlo[pi] - bx)
					if gap_p < pos_best:
						pos_best = gap_p
						pos_pi = pi
			if neg_pi < 0 or pos_pi < 0 or neg_pi == pos_pi:
				continue
			var slab_tm: TriangleMesh = null
			var slab_built := false
			for side_pair: Array in [[neg_pi, pos_pi, -1.0], [pos_pi, neg_pi, 1.0]]:
				var pc_i: int = int(side_pair[0])
				var opp_i: int = int(side_pair[1])
				var inward_sign: float = float(side_pair[2])
				var pc: Dictionary = pieces[pc_i]
				var opp: Dictionary = pieces[opp_i]
				if bool(pc.get("frag", false)) or not pc.has("wreck_skin") or not CAPS._carries_rooms(pc):
					continue
				var skin_w: float = maxf(float(pc.get("wreck_skin", 0.0)), L * 0.005)
				var rm_ylo := INF; var rm_yhi := -INF
				var rm_zlo := INF; var rm_zhi := -INF
				var pc_sk_ylo := INF; var pc_sk_yhi := -INF
				var pc_sk_zlo := INF; var pc_sk_zhi := -INF
				var skew_cap_b: bool = not br.has("path") and bool(br.get("skew_end_cap", false)) and br.has("seam_x")
				var seam_x_b: float = float(br["seam_x"]) if skew_cap_b else bx
				for sd_p: Dictionary in pc["surfs"]:
					var is_sk_p: bool = bool(sd_p.get("skin", false))
					var is_rm_p: bool = bool(sd_p.get("interior", false)) and not bool(sd_p.get("room_finish", false)) and not sd_p.has("joint_face")
					if not is_sk_p and not is_rm_p:
						continue
					var vs_p: PackedVector3Array = sd_p["arrays"][Mesh.ARRAY_VERTEX]
					for v_p: Vector3 in vs_p:
						if not v_p.is_finite():
							continue
						var br_x_p: float = TEARS._end_cap_break_x(br, v_p.z, bx)
						var d_p: float = (v_p.x - br_x_p) * inward_sign
						var d_sp: float = (v_p.x - seam_x_b) * inward_sign if skew_cap_b else d_p
						if is_rm_p and ((d_p >= -L * 0.02 and d_p <= L * 0.09) or (skew_cap_b and d_sp >= -L * 0.02 and d_sp <= L * 0.09)):
							if v_p.y < rm_ylo: rm_ylo = v_p.y
							if v_p.y > rm_yhi: rm_yhi = v_p.y
							if v_p.z < rm_zlo: rm_zlo = v_p.z
							if v_p.z > rm_zhi: rm_zhi = v_p.z
						elif is_sk_p and ((d_sp >= L * 0.005 and ((d_p >= L * 0.005 and d_p <= L * 0.09) or d_sp <= L * 0.09)) if skew_cap_b else (d_p >= L * 0.005 and d_p <= L * 0.09)):
							if v_p.y < pc_sk_ylo: pc_sk_ylo = v_p.y
							if v_p.y > pc_sk_yhi: pc_sk_yhi = v_p.y
							if v_p.z < pc_sk_zlo: pc_sk_zlo = v_p.z
							if v_p.z > pc_sk_zhi: pc_sk_zhi = v_p.z
				if rm_ylo >= rm_yhi or rm_zlo >= rm_zhi or pc_sk_ylo >= pc_sk_yhi or pc_sk_zlo >= pc_sk_zhi:
					continue
				var opp_sk_ylo := INF; var opp_sk_yhi := -INF
				var opp_sk_zlo := INF; var opp_sk_zhi := -INF
				for sd_o: Dictionary in opp["surfs"]:
					if not bool(sd_o.get("skin", false)):
						continue
					var vs_o: PackedVector3Array = sd_o["arrays"][Mesh.ARRAY_VERTEX]
					for v_o: Vector3 in vs_o:
						if not v_o.is_finite():
							continue
						var br_x_o: float = TEARS._end_cap_break_x(br, v_o.z, bx)
						var d_o: float = (v_o.x - br_x_o) * (-inward_sign)
						var d_so: float = (v_o.x - seam_x_b) * (-inward_sign) if skew_cap_b else d_o
						if (d_so >= L * 0.005 and ((d_o >= L * 0.005 and d_o <= L * 0.09) or d_so <= L * 0.09)) if skew_cap_b else (d_o >= L * 0.005 and d_o <= L * 0.09):
							if v_o.y < opp_sk_ylo: opp_sk_ylo = v_o.y
							if v_o.y > opp_sk_yhi: opp_sk_yhi = v_o.y
							if v_o.z < opp_sk_zlo: opp_sk_zlo = v_o.z
							if v_o.z > opp_sk_zhi: opp_sk_zhi = v_o.z
				if opp_sk_ylo >= opp_sk_yhi or opp_sk_zlo >= opp_sk_zhi:
					continue
				var pad: float = skin_w * 0.5
				var y_lo: float = maxf(rm_ylo - pad, maxf(pc_sk_ylo, opp_sk_ylo) + skin_w)
				var y_hi: float = minf(rm_yhi + pad, minf(pc_sk_yhi, opp_sk_yhi) - skin_w)
				var z_lo: float = maxf(rm_zlo - pad, maxf(pc_sk_zlo, opp_sk_zlo) + skin_w)
				var z_hi: float = minf(rm_zhi + pad, minf(pc_sk_zhi, opp_sk_zhi) - skin_w)
				if y_hi - y_lo < skin_w * 1.2 or z_hi - z_lo < skin_w * 1.2:
					continue
				if not TEARS._end_cap_has_candidate(pc, br, bx, inward_sign, y_lo, y_hi, z_lo, z_hi, L):
					continue
				var ny := 11
				var nz := 17
				var grid := PackedFloat32Array()
				if not is_same(envelope, null):
					if not slab_built:
						slab_tm = _end_cap_break_slab_tm(pieces, br, bx, L, envelope, abort)
						slab_built = true
					var ray_tm: TriangleMesh = slab_tm if not is_same(slab_tm, null) else envelope
					grid.resize(ny * nz)
					var pc_len: float = maxf(skin_xhi[pc_i] - skin_xlo[pc_i], L * 0.02)
					var opp_len: float = maxf(skin_xhi[opp_i] - skin_xlo[opp_i], L * 0.02)
					var off_pc: float = minf(L * 0.032, pc_len * 0.40)
					var off_opp: float = minf(L * 0.032, opp_len * 0.40)
					var req_clear: float = skin_w * 0.85
					var max_need: float = req_clear + skin_w * 1.15
					var out_val: float = -maxf(skin_w * 3.0, maxf((y_hi - y_lo) / float(ny - 1), (z_hi - z_lo) / float(nz - 1)))
					var any_buried := false
					for iy: int in ny:
						var gy: float = lerpf(y_lo, y_hi, float(iy) / float(ny - 1))
						for iz: int in nz:
							var gz: float = lerpf(z_lo, z_hi, float(iz) / float(nz - 1))
							var br_xz: float = TEARS._end_cap_break_x(br, gz, bx)
							var x_pc: float = br_xz + inward_sign * off_pc
							var x_opp: float = br_xz - inward_sign * off_opp
							if skew_cap_b:
								if inward_sign > 0.0:
									x_pc = maxf(br_xz, seam_x_b) + off_pc
									x_opp = minf(br_xz, seam_x_b) - off_opp
								else:
									x_pc = minf(br_xz, seam_x_b) - off_pc
									x_opp = maxf(br_xz, seam_x_b) + off_opp
							var q_pc := Vector3(x_pc, gy, gz)
							var q_opp := Vector3(x_opp, gy, gz)
							var c_pc: float = TEARS._end_cap_outer_clearance(ray_tm, q_pc, skin_w, max_need)
							var c_opp: float = TEARS._end_cap_outer_clearance(ray_tm, q_opp, skin_w, max_need) if c_pc >= 0.0 else -1.0
							var val: float = out_val
							if c_pc >= 0.0 and c_opp >= 0.0:
								val = minf(c_pc, c_opp) - req_clear
								if val > 0.0:
									any_buried = true
							grid[iy * nz + iz] = val
					if not any_buried:
						continue
				var jag_amp: float = minf(skin_w * 0.85, minf(y_hi - y_lo, z_hi - z_lo) * 0.12)
				var spec := {
					"br": br, "bx": bx, "inward_sign": inward_sign,
					"y_lo": y_lo, "y_hi": y_hi, "z_lo": z_lo, "z_hi": z_hi,
					"ny": ny, "nz": nz, "grid": grid,
					"jag_amp": jag_amp, "k_j": 16.0 / L, "phase": float(pc_i) * 2.13 + float(bi) * 1.37,
				}
				(specs_per_piece[pc_i] as Array).append(spec)
		var breach_pis := PackedInt32Array()
		for pi: int in n_main:
			if not (specs_per_piece[pi] as Array).is_empty():
				breach_pis.append(pi)
		if breach_pis.is_empty():
			return
		var breach_lanes: int = reserve_lanes.call(breach_pis.size(), share_lanes) if parallel and breach_pis.size() > 1 and reserve_lanes.is_valid() and run_batch.is_valid() else 0
		if breach_lanes == 0:
			for bi_p: int in breach_pis.size():
				if not is_same(abort, null) and abort.cancelled():
					return
				var pi: int = breach_pis[bi_p]
				_breach_piece_end_caps(pieces[pi], specs_per_piece[pi], L, abort)
		else:
			run_batch.call(func(i: int) -> void:
				var pi: int = breach_pis[i]
				_breach_piece_end_caps(pieces[pi], specs_per_piece[pi], L, abort),
				breach_pis.size(), breach_lanes, "death cut end-cap breach")


	static func _seal_edges(pc: Dictionary, abort: DEATH.CutAbort = null) -> void:
		pc.erase("_seal")
		var all_edges := {}
		var welds := {}
		var skin_points := {}
		var positions := PackedVector3Array()
		var bounds := AABB()
		var first := true
		var surfs: Array = pc["surfs"]
		for sd: Dictionary in surfs:
			var arr: Array = sd["arrays"]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for i in verts.size():
				if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
				var p := verts[i]
				if not p.is_finite(): continue
				if first:
					bounds = AABB(p, Vector3.ZERO)
					first = false
				else: bounds = bounds.expand(p)
		if first: return
		pc["section_scale"] = bounds.size.length()
		var quantum := maxf(bounds.size.length() * 0.000001, 0.000001)
		for si in surfs.size():
			var sd: Dictionary = surfs[si]
			if bool(pc.get("authored", false)) and bool(sd.get("interior", false)): continue
			var arr: Array = sd["arrays"]
			var pts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var ids := PackedInt32Array()
			ids.resize(pts.size())
			ids.fill(-1)
			for i in pts.size():
				if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
				if not pts[i].is_finite(): continue
				var key := Vector3i((pts[i] / quantum).round())
				if not welds.has(key):
					welds[key] = positions.size()
					positions.append(pts[i])
				ids[i] = int(welds[key])
				if bool(sd.get("skin", false)): skin_points[ids[i]] = true
			for t in range(0, idx.size() - 2, 3):
				if (t & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
				for j in 3:
					var ka := ids[idx[t + j]]
					var kb := ids[idx[t + (j + 1) % 3]]
					if ka < 0 or kb < 0 or ka == kb: continue
					var key := Vector2i(mini(ka, kb), maxi(ka, kb))
					if all_edges.has(key): all_edges.erase(key)
					else: all_edges[key] = Vector3i(si, idx[t + j], idx[t + (j + 1) % 3])
		pc["boundary_edges"] = all_edges.size()
		var grid := maxf(float(pc.get("L", 1.0)) * 0.000001, 0.000001)
		var ends := {}
		for key: Vector2i in all_edges:
			var e: Vector3i = all_edges[key]
			var s_sd: Dictionary = surfs[e.x]
			var s_arr: Array = s_sd["arrays"]
			var spts: PackedVector3Array = s_arr[Mesh.ARRAY_VERTEX]
			var a := (spts[e.y] / grid).round()
			var b := (spts[e.z] / grid).round()
			ends[key] = AABB(a, b) if a < b else AABB(b, a)
		pc["_seal"] = {"edges": all_edges, "ends": ends, "positions": positions, "skin_points": skin_points, "bounds": bounds, "quantum": quantum}


	static func _seal_loops(pc: Dictionary, abort: DEATH.CutAbort = null, envelope: TriangleMesh = null, sides: Variant = null) -> void:
		var seal: Dictionary = pc.get("_seal", {})
		pc.erase("_seal")
		if seal.is_empty(): return
		var all_edges: Dictionary = seal["edges"]
		var ends: Dictionary = seal["ends"]
		var positions: PackedVector3Array = seal["positions"]
		var skin_points: Dictionary = seal["skin_points"]
		var bounds: AABB = seal["bounds"]
		var quantum: float = seal["quantum"]
		var shared: Dictionary = sides if sides is Dictionary else {}
		var adj := {}
		var edge_count := 0
		for key: Vector2i in all_edges:
			if (edge_count & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
			edge_count += 1
			for j in 2:
				var node_k: int = key[j]
				var other_k: int = key[1 - j]
				var list: Array[int]
				if adj.has(node_k):
					list = adj[node_k]
				else:
					list = []
					adj[node_k] = list
				list.append(other_k)
		var remaining := all_edges.duplicate()
		var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray(), "envelope": envelope}
		pc["cap_loops"] = 0
		pc["cap_fallbacks"] = 0
		pc["rim_loops"] = 0
		var walked := 0
		for start: int in adj:
			if not is_same(abort, null) and abort.cancelled(): return
			var walk: Array[int] = [start]
			while not walk.is_empty():
				if (walked & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
				walked += 1
				var at: int = walk.back()
				var next := -1
				var neighbors: Array[int] = adj[at]
				for other: int in neighbors:
					var edge := Vector2i(mini(at, other), maxi(at, other))
					if remaining.has(edge):
						remaining.erase(edge)
						next = other
						break
				if next < 0:
					walk.pop_back()
					continue
				var seen := walk.find(next)
				if seen >= 0:
					var outline := PackedVector3Array()
					var skin_count := 0
					var torn := shared.is_empty()
					for j in range(seen, walk.size()):
						outline.append(positions[walk[j]])
						if skin_points.has(walk[j]): skin_count += 1
						if not torn:
							var nb: int = walk[j + 1] if j + 1 < walk.size() else next
							torn = int(shared.get(ends[Vector2i(mini(walk[j], nb), maxi(walk[j], nb))], 0)) >= 2
					if outline.size() >= 3 and not torn:
						pc["rim_loops"] = int(pc["rim_loops"]) + 1
					elif outline.size() >= 3:
						var hull_opening := skin_points.is_empty() or skin_count * 4 >= outline.size() * 3
						_cap_outline(cap, outline, bounds, quantum, pc, hull_opening, abort)
					walk.resize(seen + 1)
				else: walk.append(next)
		if int(pc.get("cap_kind", CAPS.CAP_METAL)) == CAPS.CAP_FLESH and bool(pc.get("authored", false)) and not is_same(envelope, null):
			SECTION._section_trim_flesh(cap, envelope, float(pc.get("L", 1.0)), abort)
		if not (cap["v"] as PackedVector3Array).is_empty():
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = cap["v"]
			arr[Mesh.ARRAY_NORMAL] = cap["n"]
			arr[Mesh.ARRAY_COLOR] = cap["c"]
			SECTION._section_cap_charts(arr, float(pc.get("cut_uv_scale", SECTION._section_texel_scale(float(pc.get("L", 1.0))))), abort, pc.has("wreck_skin"))
			if not is_same(abort, null) and abort.cancelled(): return
			pc["cap"] = arr


	static func _cap_outline(cap: Dictionary, outline: PackedVector3Array, bounds: AABB, quantum: float,
			pc: Dictionary, hull_opening := true, abort: DEATH.CutAbort = null) -> void:
		if not is_same(abort, null) and abort.cancelled(): return
		var kind := int(pc.get("cap_kind", CAPS.CAP_METAL))
		var authored := bool(pc.get("authored", false))
		if kind == CAPS.CAP_FLESH and authored and not hull_opening: return
		var centre := Vector3.ZERO
		for p in outline: centre += p
		centre /= float(outline.size())
		var normal := Vector3.ZERO
		var radius := 0.0
		for i in outline.size():
			normal += (outline[i] - centre).cross(outline[(i + 1) % outline.size()] - centre)
			radius = maxf(radius, outline[i].distance_to(centre))
		if normal.length_squared() < 1e-16:
			for i in range(1, outline.size() - 1):
				var n := (outline[i] - outline[0]).cross(outline[i + 1] - outline[0])
				if n.length_squared() > normal.length_squared(): normal = n
		if normal.length_squared() < 1e-20: return
		normal = normal.normalized()
		var inward := normal if normal.dot(bounds.get_center() - centre) >= 0.0 else -normal
		var x := normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT).normalized()
		var y := x.cross(normal)
		var polygon := PackedVector2Array()
		var inset := PackedVector3Array()
		var depth := minf(radius * 0.075, bounds.size.length() * 0.035)
		var pc_plan: Dictionary = pc.get("plan", {})
		var torn := hull_opening and CAPS._loop_torn(pc_plan, outline)
		var open_bay := torn and authored and pc.has("wreck_skin") and (not bool(pc.get("frag", false)) or CAPS._carries_rooms(pc) or kind == CAPS.CAP_METAL)
		if open_bay: depth = minf(float(pc["wreck_skin"]), radius * 0.35)
		var skin_step := float(pc["wreck_skin"]) if pc.has("wreck_skin") and kind == CAPS.CAP_METAL else 0.0
		for p in outline:
			polygon.append(Vector2((p - centre).dot(x), (p - centre).dot(y)))
			var rough := sin(p.dot(Vector3(3.1, 5.7, 2.3))) * sin(p.dot(Vector3(8.3, 2.1, 4.7)))
			var bend := 0.42 if torn and kind == CAPS.CAP_METAL else 0.12
			var step := Vector3.ZERO
			if skin_step > 0.0:
				var radial := (centre - p) - inward * (centre - p).dot(inward)
				if radial.length_squared() > 1e-12: step = radial.normalized() * minf(skin_step, radial.length() * 0.5)
			inset.append(p + (centre - p) * 0.018 + step + inward * depth * (1.0 + rough * bend))
		var indices := Geometry2D.triangulate_polygon(polygon)
		if not is_same(abort, null) and abort.cancelled(): return
		if indices.is_empty():
			pc["cap_fallbacks"] = int(pc["cap_fallbacks"]) + 1
			var lo := 0
			var hi := outline.size() - 1
			while hi - lo > 1:
				indices.append_array(PackedInt32Array([lo, lo + 1, hi]))
				lo += 1
				if hi - lo > 1:
					indices.append_array(PackedInt32Array([lo, hi - 1, hi]))
					hi -= 1
		var kit := false
		if not open_bay and (authored or kind != CAPS.CAP_FLESH) and torn and not bool(pc.get("frag", false)) and pc.has("surfs"):
			kit = SECTION._section_kit(cap, pc, outline, inset, indices, polygon, centre, x, y, inward, depth, bounds, quantum, abort)
		if kind == CAPS.CAP_FLESH and not kit and not is_same(cap.get("envelope"), null):
			var fit := CAPS.SectionFit.new()
			fit.envelope = cap["envelope"]
			fit.x = x
			fit.y = y
			for i in inset.size():
				if (i & 63) == 0 and not is_same(abort, null) and abort.cancelled(): return
				inset[i] = SECTION._inside_rim(fit, outline[i], inset[i])
		if not open_bay and not kit and (torn or not authored):
			for i in range(0, indices.size(), 3):
				SECTION._cap_tri(cap, inset[indices[i]], inset[indices[i + 1]], inset[indices[i + 2]], Color(0.9, 0, 0, 1))
		if not authored and kind == CAPS.CAP_FLESH and torn and not bool(pc.get("frag", false)) and pc.has("surfs"):
			SECTION._section_kit(cap, pc, outline, inset, indices, polygon, centre, x, y, inward, depth, bounds, quantum, abort)
		var edge_col := CAPS.CAP_LIP if torn and kind != CAPS.CAP_FLESH else CAPS.CAP_LIP_INSET
		if open_bay and skin_step > 0.0:
			_forged_lip(cap, outline, centre, inward, depth, skin_step)
		else:
			for i in outline.size():
				var j := (i + 1) % outline.size()
				SECTION._cap_tri(cap, outline[i], outline[j], inset[j], edge_col, edge_col, CAPS.CAP_LIP_INSET)
				SECTION._cap_tri(cap, outline[i], inset[j], inset[i], edge_col, CAPS.CAP_LIP_INSET, CAPS.CAP_LIP_INSET)
		var ragged := torn and bool(pc.get("ragged", false))
		if ragged:
			var lip: PackedVector3Array = pc.get("lip", PackedVector3Array())
			var lip_faction := str(pc.get("faction", ""))
			var outer_lip := lip_faction == "sunward" or lip_faction == "glasswrights" or lip_faction == "meridian"
			for i in range(0, outline.size(), maxi(1, outline.size() / 48)):
				if lip.size() < 512: lip.append(outline[i] if outer_lip else inset[i])
			pc["lip"] = lip
		var small_rim := bool(pc.get("small_open_bay", false))
		if ragged and (kind == CAPS.CAP_METAL or (kind == CAPS.CAP_GLASS and small_rim)) and outline.size() >= 6 and radius > bounds.size.length() * 0.05:
			var thick := 0.0
			if kind == CAPS.CAP_METAL and (small_rim or bool(CAPS.BREAKUP.of(String(pc.get("faction", "")))["forged"])):
				thick = float(pc.get("wreck_skin", depth * 0.3))
			CAPS._cap_petals(cap, outline, centre, inward, radius, quantum, bounds.size.length(), thick, small_rim)
		pc["cap_loops"] = int(pc["cap_loops"]) + 1


	static func _forged_lip(cap: Dictionary, outline: PackedVector3Array, centre: Vector3, inward: Vector3, depth: float,
			skin: float) -> void:
		var seg := maxf(skin * 0.5, 0.0005)
		var outer := PackedVector3Array()
		var along := PackedFloat32Array()
		var run := 0.0
		var m := outline.size()
		for i in m:
			var a := outline[i]
			var b := outline[(i + 1) % m]
			var parts := clampi(ceili(a.distance_to(b) / seg), 1, 64)
			for k in parts:
				outer.append(a.lerp(b, float(k) / float(parts)))
				along.append(run + a.distance_to(b) * float(k) / float(parts))
			run += a.distance_to(b)
		var wave := maxf(skin * 2.5, seg * 3.0)
		var seed := CAPS._rand01(centre, 40.0) * 97.0
		var n0 := outer.size()
		var win := clampi(int(round(skin / seg)), 1, 8)
		var smooth := PackedVector3Array()
		for i in n0:
			var acc := Vector3.ZERO
			for k in range(-win, win + 1):
				acc += outer[(i + k + n0) % n0]
			smooth.append(acc / float(2 * win + 1))
		var mid := PackedVector3Array()
		var inner := PackedVector3Array()
		for i in outer.size():
			var p := smooth[i]
			var u := along[i] / wave
			var radial := (centre - p) - inward * (centre - p).dot(inward)
			var rl := radial.length()
			var rdir := radial / rl if rl > 1e-6 else Vector3.ZERO
			var step := minf(skin, rl * 0.5)
			var d := depth * lerpf(0.75, 1.3, CAPS._wander(u, seed + 1.0))
			var q := p + (centre - p) * 0.018 + rdir * step * lerpf(0.7, 1.15, CAPS._wander(u, seed + 2.0)) + inward * d
			inner.append(q)
			var c := p.lerp(q, lerpf(0.35, 0.6, CAPS._wander(u, seed + 3.0)))
			mid.append(c - inward * d * lerpf(0.06, 0.22, CAPS._wander(u, seed + 4.0)) - rdir * step * lerpf(0.0, 0.18, CAPS._wander(u, seed + 5.0)))
		var n := outer.size()
		for i in n:
			var j := (i + 1) % n
			SECTION._cap_tri(cap, outer[i], outer[j], mid[j], CAPS.CAP_LIP, CAPS.CAP_LIP, CAPS.LIP_MID)
			SECTION._cap_tri(cap, outer[i], mid[j], mid[i], CAPS.CAP_LIP, CAPS.LIP_MID, CAPS.LIP_MID)
			SECTION._cap_tri(cap, mid[i], mid[j], inner[j], CAPS.LIP_MID, CAPS.LIP_MID, CAPS.CAP_LIP_INSET)
			SECTION._cap_tri(cap, mid[i], inner[j], inner[i], CAPS.LIP_MID, CAPS.CAP_LIP_INSET, CAPS.CAP_LIP_INSET)
