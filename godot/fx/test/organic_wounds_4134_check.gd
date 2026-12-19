extends SceneTree
# Issue 4134 (Ryan's pick 4A: uneven star-crack Glasswright wounds, a real outline of its own for every faction). A breach
# hole is asked "is this point in the cut?" by many different pieces of code: the mesh cut, the LOD filter, the stand-in
# bounds, the rim walk and the hull shader. They must all give one answer, the seeded outline table's.
#   1. The table: built once, the same for a seed at any size, different between seeds, one way out along every ray.
#   2. No regular polygon and no flat square: uneven sides and corners, with steps or points cut back into the outline.
#   3. Every predicate agrees with an answer worked out here from the table's own sides, for all six factions.
#   4. The hull shader's formula, run here over the uniforms it is really sent, cuts the same points.
#   5. Authored hulls stay open (RULEBOOK 6.14): no cup, wall or throat is built, the skin in the cut is gone, and a look
#      straight in meets the ship's own rooms, not a plug.
#   6. Broken edges have thickness, and forged iron goes on the metal hulls only.
const GUARD := preload("res://tools/ci/check_guard.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const LOOK := preload("res://fx/faction_look.gd")

const FACTIONS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const PANED := ["meridian", "glasswrights", "eclipse"]
const SEEDS := 12     # wounds per faction for the predicate sweep
const POINTS := 160   # sampled points per wound

var failures := 0
var checks := 0
var slab: HULL
var slab_arr: Array
var slab_box: AABB


func _init() -> void:
	GUARD.arm(self, "organic_wounds_4134_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	checks += 1
	print(("  PASS " if ok else "  FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	var sb := BoxMesh.new()
	sb.size = Vector3(14.5, 3.0, 4.0)
	sb.subdivide_width = 28
	sb.subdivide_depth = 7
	var mi := MeshInstance3D.new()
	mi.mesh = sb
	var sroot := Node3D.new()
	sroot.add_child(mi)
	root.add_child(sroot)
	slab = HULL.new()
	slab.analyse(sroot, [mi], 11)
	slab_arr = sb.get_mesh_arrays()
	slab_box = sb.get_aabb()
	_outline_tables()
	for fac: String in FACTIONS:
		_predicates(fac)
	# the control: an old hollow hull does get a built cavity, so the plug count below can tell one when it is there
	_check(_plugs(_cut(_hole("meridian", 7.0))["parts"][0]) > 0, "a hull with no rooms of its own still gets its built cavity")
	slab.authored = true
	for fac: String in FACTIONS:
		_open_interior(fac)
	_plate_rows()
	root.remove_child(sroot)
	sroot.free()
	print("ORGANIC_WOUNDS_4134 checks=%d failures=%d" % [checks, failures])
	quit(1 if failures > 0 else 0)


func _hole(fac: String, seed_v: float, r := 0.55) -> Variant:
	return BREACH.place_hole(slab, Vector3(0.0, 1.5, 0.0), Vector3.UP, r, seed_v, fac)


# The answer every predicate is held to, worked out without Ent.edge: a pane holds a point when the point is behind every
# one of its sides; a round wound by its own radius at that angle.
func _in_cut(E, x: float, y: float) -> bool:
	if E.panes.is_empty():
		return Vector2(x, y).length() < E.rh(atan2(y, x))
	for i in range(0, E.panes.size(), BREACH.Ent.PANE):
		var sides := int(E.panes[i + 3])
		var inside := true
		for j in sides:
			var a: float = E.panes[i + 4] + TAU * float(j) / float(sides)
			var b: float = E.panes[i + 4] + TAU * float(j + 1) / float(sides)
			var p := Vector2(E.panes[i] + cos(a) * E.panes[i + 2], E.panes[i + 1] + sin(a) * E.panes[i + 2])
			var q := Vector2(E.panes[i] + cos(b) * E.panes[i + 2], E.panes[i + 1] + sin(b) * E.panes[i + 2])
			if (q - p).cross(Vector2(x, y) - p) <= 0.0:
				inside = false
				break
		if inside:
			return true
	return false


func _outline_tables() -> void:
	for fac: String in FACTIONS:
		var paned := fac in PANED
		var bad_ray := 0
		var rows_lo := 99
		var rows_hi := 0
		var regular := 0
		var convex := 0
		var off_line := 0
		var twins := {}
		for sd in 60:
			var E = _hole(fac, 1.0 + 0.37 * sd)
			if not E.has_cut():
				_check(false, "%s seed %d opens on a thick hull" % [fac, sd])
				continue
			twins[str(E.panes) if paned else str(E.p)] = true
			if not paned:
				continue
			var rows: int = E.panes.size() / BREACH.Ent.PANE
			rows_lo = mini(rows_lo, rows)
			rows_hi = maxi(rows_hi, rows)
			# one way out along every ray (the rim walk and reach_at count on it)
			for k in 48:
				var a := TAU * (float(k) + 0.31) / 48.0
				var far: float = E.reach_at(a)
				for t in [0.15, 0.4, 0.65, 0.85, 0.97]:
					if not _in_cut(E, cos(a) * far * t, sin(a) * far * t):
						bad_ray += 1
				for t in [1.02, 1.2, 1.6]:
					if _in_cut(E, cos(a) * far * t, sin(a) * far * t):
						bad_ray += 1
			var lens := PackedFloat32Array()
			var reaches := PackedFloat32Array()
			var notch := 0
			var m: int = E.rim.size()
			for k in m:
				var p: Vector2 = E.rim[(k + m - 1) % m]
				var q: Vector2 = E.rim[k]
				var s: Vector2 = E.rim[(k + 1) % m]
				if absf(E.edge(q.x, q.y)) > E.R * 1e-4:
					off_line += 1
				lens.append(p.distance_to(q))
				reaches.append(q.length())
				if (q - p).cross(s - q) < -E.R * E.R * 1e-4:
					notch += 1
			lens.sort()
			reaches.sort()
			# a regular polygon has equal sides and equal corners; the old square and hexagon scored 1.0 and 1.0
			if lens[-1] < lens[0] * 1.5 or reaches[-1] < reaches[0] * 1.2:
				regular += 1
			if notch < 2:
				convex += 1
		_check(twins.size() == 60, "%s: sixty seeds give sixty different outlines (%d)" % [fac, twins.size()])
		if paned:
			_check(rows_lo >= 3 and rows_hi <= BREACH.PANE_ROWS_MAX, "%s: 3 to %d outline rows (%d to %d)" % [fac, BREACH.PANE_ROWS_MAX, rows_lo, rows_hi])
			_check(bad_ray == 0, "%s: every ray leaves the cut once (%d bad samples)" % [fac, bad_ray])
			_check(off_line == 0, "%s: every rim corner stands on the outline (%d off it)" % [fac, off_line])
			_check(regular == 0, "%s: no regular equal-sided outline in sixty (%d)" % [fac, regular])
			_check(convex == 0, "%s: every outline is stepped or pointed, never a plain convex plate cut (%d plain)" % [fac, convex])
		var one = _hole(fac, 7.0)
		var same = _hole(fac, 7.0)
		var small = _hole(fac, 7.0, 0.275)
		var scale_ok := true
		for k in 64:
			var a := TAU * float(k) / 64.0
			scale_ok = scale_ok and absf(one.reach_at(a) / one.R - small.reach_at(a) / small.R) < 1e-4
		_check(one.panes == same.panes and one.rim == same.rim and scale_ok, "%s: one seed is one outline, at any size" % fac)
	var bay = _hole("meridian", 7.0)
	_check(bay.bend > 0.3 and bay.w > bay.R * 0.1 and bay.w < bay.R * 0.4, "meridian: the broken panels peel in short lips, no zero-bend square (bend %.2f, lip %.2f R)" % [bay.bend, bay.w / bay.R])
	_check(_hole("eclipse", 7.0).ov == 0.0, "eclipse: no square decal is painted round the fissure")
	_check(BREACH.PANE_ROWS_MAX * BREACH.V2_HOLES_SHIP <= HULL.MOUTHS, "a ship's full set of holes fits the shader's mouth list (%d of %d)" % [BREACH.PANE_ROWS_MAX * BREACH.V2_HOLES_SHIP, HULL.MOUTHS])


func _predicates(fac: String) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 4134
	var bad := {"edge": 0, "local": 0, "removed": 0, "reach": 0, "tri": 0, "seg": 0, "golden": 0, "near_origin": 0, "near_3d": 0, "shader": 0, "lod": 0, "proxy": 0, "bend": 0, "slope": 0}
	var tested := 0
	var inside := 0
	for sd in SEEDS:
		var E = _hole(fac, 3.0 + 1.13 * sd)
		var R: float = E.R
		var mouths: Dictionary = BREACH._mouth_uniforms([E])
		var mark = BREACH._proxy_marks([E])[0]
		var lod_v := PackedVector3Array()
		var lod_i := PackedInt32Array()
		var lod_want := PackedByteArray()
		for k in POINTS:
			# half the points sit close to the outline, where a disagreement would show
			var a := r.randf() * TAU
			var far: float = E.reach_at(a)
			var d := far + r.randfn(0.0, 0.05) * R if k % 2 == 0 else sqrt(r.randf()) * R * 1.6
			d = absf(d)
			var x := cos(a) * d
			var y := sin(a) * d
			var e: float = E.edge(x, y)
			if absf(e) < R * 4e-3:
				continue   # on the line itself: the small triangles and segments below would straddle it
			var want := _in_cut(E, x, y)
			var P: Vector3 = E.c + E.t1 * x + E.t2 * y
			tested += 1
			inside += int(want)
			bad["edge"] += int((e < 0.0) != want)
			# the four-at-a-time read the peel and buckle fields use is the same outline, to 32 bits
			var st := R * 0.06
			var e0: float = E.edge(x + st, y)
			var e1: float = E.edge(x - st * 0.5, y + st * 0.8660254)
			var e2: float = E.edge(x - st * 0.5, y - st * 0.8660254)
			var slope := Vector2(e0 - (e1 + e2) * 0.5, (e1 - e2) * 0.8660254)
			if slope.length() > st * 0.2:
				bad["slope"] += int(E.way_out(x, y).distance_to(slope.normalized()) > 1e-3)
			bad["bend"] += int(absf(E.near_edge(x, y) - e) > R * 1e-4)
			bad["local"] += int(BREACH._local_in_cut(x, y, 0.0, E) != want)
			bad["reach"] += int((far > d) != want)
			# a peeled rim also tears in slits between its petals, so only those may go past the outline
			var gone: bool = BREACH.removed_by(P, [E]) == 0
			var slit: bool = E.bend > 0.3 and e < E.w
			bad["removed"] += int(gone != want and not (gone and slit))
			var q := R * 1e-3
			var ta: Vector3 = P + E.t1 * q
			var tb: Vector3 = P - E.t1 * q * 0.5 + E.t2 * q * 0.87
			var tc: Vector3 = P - E.t1 * q * 0.5 - E.t2 * q * 0.87
			var ca: Array[float] = []
			var cb: Array[float] = []
			bad["tri"] += int(BREACH._tri_enters_cut(ta, tb, tc, E, ca, cb) != want)
			bad["seg"] += int(BREACH._seg_enters_cut_local(x - q, y, 0.0, x + q, y, 0.0, E) != want)
			bad["golden"] += int(BREACH._golden_enters_cut(x, y, q, 0.0, 0.0, 1.0, E) != want)
			bad["near_origin"] += int(BREACH._closest_origin_tri_in_cut(x + q, y, 0.0, x - q * 0.5, y + q * 0.87, 0.0, x - q * 0.5, y - q * 0.87, 0.0, E) != want)
			bad["near_3d"] += int(BREACH._closest_3d_tri_in_cut(x + q, y, 0.0, x - q * 0.5, y + q * 0.87, 0.0, x - q * 0.5, y - q * 0.87, 0.0, E) != want)
			bad["shader"] += int(_shader_cuts(mouths, P) != want)
			bad["proxy"] += int(want and (P.distance_squared_to(mark.c) >= mark.cutr2 or d >= mark.treach))
			if not slit or want:
				lod_want.append(int(want))
				for v: Vector3 in [ta, tb, tc]:
					lod_i.append(lod_v.size())
					lod_v.append(v)
		var out := {}
		BREACH._filter_surface_lods({0.5: lod_i}, lod_v, lod_v.size(), lod_i.size() + 3, [E], AABB(), out)
		var kept := {}
		for vi: int in out.get(0.5, PackedInt32Array()):
			kept[vi / 3] = true
		for t in lod_want.size():
			bad["lod"] += int(kept.has(t) == (lod_want[t] == 1))
	_check(inside > tested / 5 and inside < tested * 4 / 5 and tested > SEEDS * POINTS / 2, "%s: the sample is a fair mix (%d of %d points in the cut)" % [fac, inside, tested])
	for key: String in bad:
		_check(int(bad[key]) == 0, "%s: %s agrees with the outline on every sampled point (%d wrong)" % [fac, key, int(bad[key])])


# fx_hull.gd fx_mouth_edge for the two mouth shapes a breach hole uses, over the uniforms as they are sent.
func _shader_cuts(m: Dictionary, P: Vector3) -> bool:
	for i in int(m["count"]):
		var mouth: Vector4 = m["mouths"][i]
		var axis: Vector4 = m["axes"][i]
		var tan: Vector4 = m["tangents"][i]
		var s: Vector4 = m["shapes"][i]
		var tear: Vector4 = m["tears"][i]
		var n := Vector3(axis.x, axis.y, axis.z)
		var t := Vector3(tan.x, tan.y, tan.z)
		var d := P - Vector3(mouth.x, mouth.y, mouth.z)
		var x := d.dot(t)
		var y := d.dot(n.cross(t))
		var R := mouth.w
		var a := atan2(y, x)
		var e := 0.0
		if s.x > 3.5:
			var seg := TAU / maxf(tear.w, 3.0)
			e = Vector2(x, y).length() * cos(fposmod(a - tear.x, seg) - seg * 0.5) - R * cos(seg * 0.5)
		else:
			e = Vector2(x, y).length() - R * (1.0 + 0.16 * sin(3.0 * a + s.y) + 0.09 * sin(5.0 * a + s.z) + 0.05 * sin(9.0 * a + s.w))
		if e < 0.0:
			return true
	return false


func _cut(E) -> Dictionary:
	return BREACH.compute({"surfs": [{"arrays": slab_arr, "xf": Transform3D.IDENTITY, "aabb": slab_box,
		"mid": 0, "n": 1, "fmt": 0, "mat": ORMMaterial3D.new(), "interior": false, "authored": slab.authored}],
		"ents": [E], "q": 0.002, "cell": 1.0, "hull": slab, "mesh_on_worker": false})


# Triangles of the built cavity: its cup and throat, and its deck walls (blue 0). The snapped girders, trusses and glass
# of the mouth dressing share the wall role but carry their own mark in blue, except the glass facets, which the straight
# look in below covers.
func _plugs(part, glass := false) -> int:
	var n := 0
	for t in range(0, part.col.size(), 3):
		var c: Color = part.col[t]
		n += int(is_equal_approx(c.r, BREACH.PART_CUP) or (not glass and is_equal_approx(c.r, BREACH.PART_WALL) and c.b < 0.01))
	return n


func _open_interior(fac: String) -> void:
	var E = _hole(fac, 7.0)
	var out := _cut(E)
	# the skin over the cut is gone from the hull itself
	var arr: Array = out["surfs"][0]
	var V: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var I: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var left := 0
	for t in range(0, I.size(), 3):
		var a := V[I[t]]
		var b := V[I[t + 1]]
		var c := V[I[t + 2]]
		if (b - a).cross(c - a).length_squared() < 1e-14:
			continue
		var d: Vector3 = (a + b + c) / 3.0 - E.c
		# peeled plates lean out of the mouth, so judge plating still lying in the skin
		if absf(d.dot(E.n)) < E.R * 0.02 and E.edge(d.dot(E.t1), d.dot(E.t2)) < -E.R * 0.15:
			left += 1
	_check(left == 0, "%s: no skin is left standing in the cut (%d triangles)" % [fac, left])
	var part = out["parts"][0]
	var plugs := _plugs(part, E.v2 == 4)
	var lips := 0
	var bevel := 0
	for t in range(0, part.pos.size(), 3):
		if not is_equal_approx(part.col[t].r, BREACH.PART_LIP):
			continue
		lips += 1
		for k in 3:
			var h: float = -(part.pos[t + k] - E.c).dot(E.n) / E.th
			bevel += int(h > 0.1 and h < 0.9)
	_check(plugs == 0, "%s: nothing synthetic is built behind an authored hull's hole (%d cup or wall triangles)" % [fac, plugs])
	_check(lips > 0 and bevel > lips / 4, "%s: the broken edge is shaped through its thickness, not one flat strip (%d lip triangles, %d corners part way in)" % [fac, lips, bevel])
	# look straight in, over a grid of the mouth
	var open := 0
	var rays := 0
	for gx in range(-6, 7):
		for gy in range(-6, 7):
			var x: float = float(gx) / 6.0 * E.R
			var y: float = float(gy) / 6.0 * E.R
			if E.edge(x, y) > -E.R * 0.3:
				continue
			rays += 1
			var from: Vector3 = E.c + E.t1 * x + E.t2 * y + E.n * E.R * 2.0
			var blocked := false
			for t in range(0, part.pos.size(), 3):
				if Geometry3D.ray_intersects_triangle(from, -E.n, part.pos[t], part.pos[t + 1], part.pos[t + 2]) != null:
					blocked = true
					break
			open += int(not blocked)
	_check(rays >= 8 and open * 2 >= rays, "%s: a look straight in reaches the ship's own rooms (%d of %d rays)" % [fac, open, rays])


func _plate_rows() -> void:
	for fac: String in FACTIONS:
		var wound: Dictionary = LOOK.of(fac).get("wound", {})
		var tone: Variant = wound.get("plate")
		var row_ok: bool = tone is Array and (tone as Array).size() == 3
		if row_ok:
			for v: float in tone:
				row_ok = row_ok and v >= 0.0 and v <= 1.0
		var mat := ShaderMaterial.new()
		var metal := int(wound.get("kind", 0)) <= 2
		_check(row_ok and HULL.bind_plate(mat, fac) == metal and mat.get_shader_parameter("plate_on") == metal,
			"%s: has a plate tone, and %s" % [fac, "wears it as forged plate" if metal else "its own matter never takes the iron finish"])
