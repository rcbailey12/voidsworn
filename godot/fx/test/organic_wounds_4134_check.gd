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
#   7. Issue 4391 (Playtest 8 note 008): the plating round a wound, run from the live shader text. A faction that leaves no
#      soot never bleaches to chalky grey, soot wounds are unchanged, and plating away from a wound is untouched.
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
	_rim_winding_and_area()
	_curved_thin_eclipse_cut()
	_shader_gates()
	_plate_rows()
	_wound_finish()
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
			# fx_hull.gd:757 insets the discard by -R_pane * 0.035 so hull skin overlaps the rim lip with no hairline
			# seam; outside the cut must never discard, and past the 0.055 R margin inside must always discard (including
			# curved-hull heights up to +0.35 R and depths down to -0.85 * E.cut on every sub-pane).
			if not want or e < -R * 0.055:
				bad["shader"] += int(_shader_cuts(mouths, P, E.n, E.v2) != want)
				bad["shader"] += int(_shader_cuts(mouths, P + E.n * (R * 0.35), E.n, E.v2) != want)
				bad["shader"] += int(_shader_cuts(mouths, P - E.n * (E.cut * 0.85), E.n, E.v2) != want)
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


# Mirror of fx_hull.gd:704-757: height slab, reach reject, V2 height and facing gates, and -R * 0.035 discard.
func _shader_cuts(m: Dictionary, P: Vector3, surf_n := Vector3.ZERO, v2 := 0) -> bool:
	var bowls: int = int(m.get("bowls", 0))
	for i in int(m["count"]):
		var mouth: Vector4 = m["mouths"][i]
		var axis: Vector4 = m["axes"][i]
		var tan: Vector4 = m["tangents"][i]
		var s: Vector4 = m["shapes"][i]
		var tear: Vector4 = m["tears"][i]
		var n := Vector3(axis.x, axis.y, axis.z)
		var t := Vector3(tan.x, tan.y, tan.z)
		var d := P - Vector3(mouth.x, mouth.y, mouth.z)
		var R := maxf(mouth.w, 0.0001)
		var h := d.dot(n)
		var fx_bowl := i < bowls
		if h < -axis.w or h > R * (1.6 if fx_bowl else 0.8):
			continue
		var x := d.dot(t)
		var y := d.dot(n.cross(t))
		var plane2 := x * x + y * y
		var reach := (3.4 if fx_bowl else 2.5) * R + (tan.w if s.x == 2.0 else 0.0)
		if plane2 >= reach * reach:
			continue
		if v2 >= 0 and (h > R * (1.6 if fx_bowl else 0.45) or (not fx_bowl and plane2 > (R * 0.6) * (R * 0.6) and surf_n.length_squared() > 1e-8 and absf(surf_n.normalized().dot(n)) < 0.25)):
			continue
		var a := atan2(y, x) if plane2 > 1e-10 else 0.0
		var e := 0.0
		if s.x > 3.5:
			var seg := TAU / maxf(tear.w, 3.0)
			e = sqrt(plane2) * cos(fposmod(a - tear.x, seg) - seg * 0.5) - R * cos(seg * 0.5)
		else:
			e = sqrt(plane2) - R * (1.0 + 0.16 * sin(3.0 * a + s.y) + 0.09 * sin(5.0 * a + s.z) + 0.05 * sin(9.0 * a + s.w))
		if e < -R * 0.035:
			return true
	return false


# Verify fx_hull.gd:726/757 height and facing gates across all paned and round factions, including Eclipse's smallest
# branch-tip panes (lifted in _mouth_uniforms so their height window matches the full wound [-E.cut, +0.45 R] with zero
# shader source changes).
func _shader_gates() -> void:
	for fac: String in FACTIONS:
		var E = _hole(fac, 7.0)
		var m := BREACH._mouth_uniforms([E])
		var R: float = E.R
		var above_cut := 0
		var below_cut := 0
		var tip_hi_miss := 0
		var wall_cut := 0
		# check every pane centre (or wound centre) for elevated curved-hull cut, above-slab reject and below-cut reject
		var centers: Array[Vector2] = [Vector2.ZERO]
		for i in range(0, E.panes.size(), BREACH.Ent.PANE):
			centers.append(Vector2(E.panes[i], E.panes[i + 1]))
		for c2 in centers:
			var P: Vector3 = E.c + E.t1 * c2.x + E.t2 * c2.y
			tip_hi_miss += int(not _shader_cuts(m, P + E.n * (R * 0.40), E.n, E.v2))
			above_cut += int(_shader_cuts(m, P + E.n * (R * 0.65), E.n, E.v2))
			below_cut += int(_shader_cuts(m, P - E.n * (E.cut + R * 0.08), E.n, E.v2))
		# facing gate: a wall perpendicular to E.n outside 0.6 R of every pane centre is never discarded
		var far_wall: Vector3 = E.c + E.t1 * (R * 0.72)
		if E.panes.is_empty() and E.edge(R * 0.72, 0.0) < -R * 0.05:
			wall_cut += int(_shader_cuts(m, far_wall, E.t1, E.v2))
		_check(tip_hi_miss == 0 and above_cut == 0 and below_cut == 0 and wall_cut == 0,
			"%s: shader height and facing gates hold on every pane (tip_hi_miss=%d above=%d below=%d wall=%d)" % [fac, tip_hi_miss, above_cut, below_cut, wall_cut])


# Regression check for issue 4134 R2: _broken_rim and all PART_LIP strips keep outward front-facing winding, non-zero
# area and boundary attachment across Chorus, Eclipse, Hullbreakers, Meridian and Glasswrights (zero lower-bevel flips).
func _rim_winding_and_area() -> void:
	# 1. Direct _broken_rim check along outline edges (including concave notches and lower bevel strips).
	for fac: String in ["chorus", "eclipse"]:
		var total := 0
		var degen := 0
		var bad_nrm := 0
		var bad_open := 0
		for sd in 8:
			var E = _hole(fac, 2.0 + 1.17 * sd)
			var pts := PackedVector2Array()
			if E.panes.is_empty():
				for k in 32:
					var ang := TAU * float(k) / 32.0
					var rr: float = E.rh(ang)
					pts.append(Vector2(cos(ang) * rr, sin(ang) * rr))
			else:
				pts = E.rim
			var pt := BREACH.Part.new()
			var m := pts.size()
			for k in m:
				var p0 := pts[k]
				var p1 := pts[(k + 1) % m]
				if p0.distance_squared_to(p1) < 1e-8:
					continue
				var a: Vector3 = E.c + E.t1 * p0.x + E.t2 * p0.y
				var b: Vector3 = E.c + E.t1 * p1.x + E.t2 * p1.y
				var mid2 := (p0 + p1) * 0.5
				var e2 := (p1 - p0).normalized()
				var out2 := Vector2(e2.y, -e2.x)
				if E.edge(mid2.x + out2.x * 1e-3, mid2.y + out2.y * 1e-3) < E.edge(mid2.x - out2.x * 1e-3, mid2.y - out2.y * 1e-3):
					out2 = -out2
				var kc: Vector3 = E.c + E.t1 * (mid2.x + out2.x * 0.05) + E.t2 * (mid2.y + out2.y * 0.05)
				var start_i := pt.pos.size()
				BREACH._broken_rim(pt, E, a, b, E.n, E.n, kc)
				var inw_e: Vector3 = -(E.t1 * out2.x + E.t2 * out2.y)
				for t in range(start_i, pt.pos.size(), 3):
					total += 1
					var v0 := pt.pos[t]
					var v1 := pt.pos[t + 1]
					var v2 := pt.pos[t + 2]
					var cr := (v2 - v0).cross(v1 - v0)
					if cr.length_squared() <= 1e-12:
						degen += 1
						continue
					var gn := cr.normalized()
					var nsum := pt.nrm[t] + pt.nrm[t + 1] + pt.nrm[t + 2]
					if nsum.length_squared() <= 1e-12 or gn.dot(nsum.normalized()) <= 0.0:
						bad_nrm += 1
					if gn.dot(inw_e) <= 0.0:
						bad_open += 1
		_check(total > 0 and degen == 0 and bad_nrm == 0 and bad_open == 0,
			"%s: _broken_rim outline strips face into the opening with zero flips or degenerates (tris=%d degen=%d bad_nrm=%d bad_open=%d)" % [fac, total, degen, bad_nrm, bad_open])
	# 2. Full BREACH.compute() PART_LIP check across all five non-Sunward factions.
	for fac: String in ["chorus", "eclipse", "hullbreakers", "meridian", "glasswrights"]:
		var total := 0
		var degen := 0
		var bad_nrm := 0
		var detached := 0
		for sd in 6:
			var E = _hole(fac, 2.0 + 1.17 * sd)
			var out := _cut(E)
			var part = out["parts"][0]
			var max_e: float = maxf(E.tess * 1.6, E.w * 1.15) + E.th * 2.0
			var h_lo: float = -E.th * 1.6 - E.R * 0.08
			var h_hi: float = E.w * 1.4 + E.R * 0.18
			var is_glass: bool = E.v2 == 4
			for t in range(0, part.pos.size(), 3):
				if not is_equal_approx(part.col[t].r, BREACH.PART_LIP):
					continue
				total += 1
				var a: Vector3 = part.pos[t]
				var b: Vector3 = part.pos[t + 1]
				var c: Vector3 = part.pos[t + 2]
				var cr := (c - a).cross(b - a)
				if cr.length_squared() <= 1e-12:
					degen += 1
					continue
				var gn := cr.normalized()
				var nsum: Vector3 = part.nrm[t] + part.nrm[t + 1] + part.nrm[t + 2]
				if nsum.length_squared() <= 1e-12 or gn.dot(nsum.normalized()) <= 0.0:
					bad_nrm += 1
				# Glasswrights crystal shards (col.b 0.75) and snapped canes (GLASS_CANE) jut inward into the mouth;
				# the broken rim lip itself (col.b 0) stays strictly on the breach boundary.
				var shard_or_cane: bool = is_glass and part.col[t].b > 0.05
				var tri_h_lo: float = (-E.recess_depth() - E.R * 0.35) if shard_or_cane else (minf(h_lo, -E.recess_depth() * 0.55) if is_glass else h_lo)
				var tri_max_e: float = (E.reach() + E.R * 0.25) if shard_or_cane else max_e
				for v: Vector3 in [a, b, c]:
					var dv: Vector3 = v - E.c
					var hv: float = dv.dot(E.n)
					var ev: float = absf(E.edge(dv.dot(E.t1), dv.dot(E.t2)))
					if hv < tri_h_lo or hv > h_hi or ev > tri_max_e:
						detached += 1
						break
		_check(total > 0 and degen == 0 and bad_nrm == 0 and detached == 0,
			"%s: all PART_LIP triangles are non-degenerate, match their normals and stay attached (tris=%d degen=%d bad_nrm=%d detached=%d)" % [fac, total, degen, bad_nrm, detached])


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


# Regression check for issue 4134 R3: _want_split must not prematurely reject curved thin-hull boundary edges
# whose endpoints dip below -E.cut (while still inside the slab [cut_lo, cut_hi]).
func _curved_thin_eclipse_cut() -> void:
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.1
	cyl.bottom_radius = 1.1
	cyl.height = 5.0
	cyl.radial_segments = 24
	cyl.rings = 8
	var mi := MeshInstance3D.new()
	mi.mesh = cyl
	var croot := Node3D.new()
	croot.add_child(mi)
	root.add_child(croot)
	var chull := HULL.new()
	chull.analyse(croot, [mi], 11)
	chull.authored = true
	var carr := cyl.get_mesh_arrays()
	var cbox := cyl.get_aabb()
	for sd: float in [7.0, 13.0]:
		var E = BREACH.place_hole(chull, Vector3(0.0, 0.0, 1.1), Vector3(0.0, 0.0, 1.0), 0.55, sd, "eclipse")
		var cut_lo: float = -maxf(E.cut, E.R * 0.6) - E.R * 0.15
		# Direct _want_split check: an outline-straddling edge dipped between cut_lo and -E.cut must still split,
		# while an edge below cut_lo stays rejected.
		var p0: Vector2 = E.rim[0]
		var out_dir: Vector2 = E.way_out(p0.x, p0.y)
		var tan_dir := Vector2(-out_dir.y, out_dir.x)
		var dip_h: float = lerpf(-E.cut, cut_lo, 0.35)
		var half_len: float = minf(E.R * 0.18, maxf(E.tess * 1.4, E.R * 0.08))
		var ea: Vector3 = E.c + E.t1 * (p0.x - tan_dir.x * half_len) + E.t2 * (p0.y - tan_dir.y * half_len) + E.n * dip_h
		var eb: Vector3 = E.c + E.t1 * (p0.x + tan_dir.x * half_len) + E.t2 * (p0.y + tan_dir.y * half_len) + E.n * dip_h
		var want_dip: bool = BREACH._want_split(ea, eb, [E], 0.0)
		var far_h: float = cut_lo - E.R * 0.1
		var fa: Vector3 = ea + E.n * (far_h - dip_h)
		var fb: Vector3 = eb + E.n * (far_h - dip_h)
		var want_far: bool = BREACH._want_split(fa, fb, [E], 0.0)
		_check(want_dip and not want_far,
			"eclipse seed %.0f: _want_split keeps curved boundary edge below -E.cut and rejects below cut_lo (dip=%s far=%s)" % [sd, str(want_dip), str(want_far)])
		# Full compute check on the curved thin hull: removed area > 0 and no uncut skin left inside the curved cut.
		var out := BREACH.compute({"surfs": [{"arrays": carr, "xf": Transform3D.IDENTITY, "aabb": cbox,
			"mid": 0, "n": 1, "fmt": 0, "mat": ORMMaterial3D.new(), "interior": false, "authored": true}],
			"ents": [E], "q": 0.002, "cell": 1.0, "hull": chull, "mesh_on_worker": false})
		var arr: Array = out["surfs"][0]
		var V: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var I: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var orig_V: PackedVector3Array = carr[Mesh.ARRAY_VERTEX]
		var orig_I: PackedInt32Array = carr[Mesh.ARRAY_INDEX]
		var orig_area := 0.0
		for t in range(0, orig_I.size(), 3):
			orig_area += 0.5 * (orig_V[orig_I[t + 1]] - orig_V[orig_I[t]]).cross(orig_V[orig_I[t + 2]] - orig_V[orig_I[t]]).length()
		var after_area := 0.0
		var uncut := 0
		for t in range(0, I.size(), 3):
			var a := V[I[t]]
			var b := V[I[t + 1]]
			var c := V[I[t + 2]]
			var cr := (b - a).cross(c - a)
			var area := 0.5 * cr.length()
			after_area += area
			if area < 1e-8:
				continue
			var d: Vector3 = (a + b + c) / 3.0 - E.c
			var h: float = d.dot(E.n)
			if h > -E.cut and h < E.R * 0.45 and E.edge(d.dot(E.t1), d.dot(E.t2)) < -E.R * 0.15:
				uncut += 1
		var removed_area := orig_area - after_area
		_check(removed_area > 0.25 and uncut == 0,
			"eclipse seed %.0f: curved thin hull removes full cut area with zero uncut interior skin (removed=%.4f uncut=%d)" % [sd, removed_area, uncut])
	root.remove_child(croot)
	croot.free()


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


# ---------------------------------------------------------------- issue 4391: the plating round a wound

# Runs a slice of the live damage shader's fragment() on the CPU (tools/ci/vertex_probe.gd).
class FinishProbe:
	extends "res://tools/ci/vertex_probe.gd"

	func _init(mat: ShaderMaterial, from: String, to: String) -> void:
		super(mat, {})
		var code := mat.shader.code
		var a := code.find(from)
		var b := code.find(to, a)
		if a < 0 or b < 0:
			trouble = "shader text not found: " + from
		else:
			_body = _parse("void vertex() {\n%s\n}\n" % code.substr(a, b - a))["body"]

	func _call(name: String, a: Array) -> Variant:
		match name:
			"fwidth": return env["turn"]   # how far the normal swings inside one pixel
			"dot": return a[0].dot(a[1])
			"sqrt": return sqrt(a[0])
		return super(name, a)


var _finish: FinishProbe


# Tone, roughness, metal and coat after the wound finish. `w`: soot, buckle, lip, and the pixel's normal swing.
func _finish_of(kind: int, soot_weight: float, w: Array, rough := 0.3, metal := 0.8) -> Array:
	_finish.env.erase("return")
	var out := _finish.run({"fx_v2": kind, "fx_v2_soot": soot_weight, "fx_soot": w[0], "fx_buckle": w[1], "fx_lip": w[2], "fx_gcraze": 0.0,
		"turn": Vector3(w[3], 0, 0), "NORMAL": Vector3.UP, "ROUGHNESS": rough, "METALLIC": metal, "CLEARCOAT": 0.6})
	return [out["fx_surface_tone"], out["ROUGHNESS"], out["METALLIC"], out["CLEARCOAT"]]


# The soot finish as it was before issue 4391, for the wounds that must not change.
func _soot_finish(soot_weight: float, w: Array, rough: float, metal: float) -> Array:
	var tone: float = (1.0 - w[0] * 0.94 * clampf(soot_weight, 0.0, 1.0)) * (1.0 - 0.15 * w[2])
	var mix := func(a: float, b: float, t: float) -> float: return a * (1.0 - t) + b * t
	rough = mix.call(rough, maxf(rough, 0.7), w[2])
	var matte := maxf(w[0], w[1] * 0.75)
	rough = mix.call(rough, maxf(rough, 0.82), smoothstep(0.0, 0.5, matte))
	var widened := sqrt(clampf(rough * rough + minf(2.0 * w[3] * w[3], 0.35), 0.0, 1.0))
	return [tone, mix.call(rough, widened, w[1]), metal * (1.0 - 0.6 * matte), 0.6 * (1.0 - matte)]


func _same(a: Array, b: Array) -> bool:
	for i in a.size():
		if absf(a[i] - b[i]) > 1e-7:   # Vector3 maths is 32 bit
			return false
	return true


func _wound_finish() -> void:
	var coated := StandardMaterial3D.new()
	coated.clearcoat_enabled = true
	var mat: ShaderMaterial = HULL.damage_material(coated, Transform3D.IDENTITY, {}, 10.0, false, false)
	_check(not mat.shader.get_shader_uniform_list().is_empty(), "the damage shader parses with the Directorate's own finish")
	_finish = FinishProbe.new(mat, "float fx_surface_tone = 1.0 - fx_soot", "// Run 7: no sheen right at the broken edge")
	var intact := 0
	for kind in range(-1, 6):
		for weight: float in [0.0, 1.0, 1.25]:
			for rough: float in [0.05, 0.3, 0.9]:
				for turn: float in [0.0, 0.6]:
					intact += int(_finish_of(kind, weight, [0.0, 0.0, 0.0, turn], rough) != [1.0, rough, 0.8, 0.6])
	_check(_finish.trouble.is_empty() and intact == 0, "plating away from every wound is untouched, bit for bit, on all factions (%d changed) %s" % [intact, _finish.trouble])

	var soot_moved := 0
	var grey := {1: 0, 3: 0, 5: 0}   # texels with the old chalk: rough as soot and robbed of metal, without soot's black
	var worst := 0.0
	var steps: Array[float] = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]
	for soot: float in steps:
		for buckle: float in steps:
			for lip: float in [0.0, 0.5, 1.0]:
				for turn: float in [0.0, 0.3]:
					var w := [soot, buckle, lip, turn]
					for row: Array in [[2, 1.25], [2, 1.0], [-1, 1.0]]:
						soot_moved += int(not _same(_finish_of(row[0], row[1], w), _soot_finish(row[1], w, 0.3, 0.8)))
					if turn > 0.0 or lip > 0.0:
						continue   # the bowl lip and the glint guard may roughen; the chalk came from soot and buckle alone
					for kind: int in grey:
						var f := _finish_of(kind, 0.0, w)
						grey[kind] += int(f[1] > 0.6 or f[2] < 0.8 * 0.8)
						worst = maxf(worst, f[1])
	_check(soot_moved == 0, "Hullbreaker and older soot wounds keep their exact finish (%d texels moved)" % soot_moved)
	_check(grey == {1: 0, 3: 0, 5: 0}, "Directorate, Chorus and Eclipse plating never goes chalky round a wound %s (roughest %.2f)" % [str(grey), worst])

	# the bent plate and the torn collar, each on its own
	var bent := _finish_of(1, 0.0, [0.0, 1.0, 0.0, 0.0], 0.2, 0.4)
	var torn := _finish_of(1, 0.0, [1.0, 1.0, 1.0, 0.0])
	_check(bent[0] == 1.0 and bent[1] < 0.36 and bent[2] > 0.4 and bent[3] == 0.6, "Directorate: bent plate keeps its colour, coat and metal sheen %s" % str(bent))
	_check(torn[0] < 0.5 and torn[1] <= 0.57 and torn[2] > 0.6, "Directorate: the torn collar is dark satin gunmetal %s" % str(torn))
	for kind: int in [3, 5]:
		var plate := _finish_of(kind, 0.0, [0.0, 1.0, 0.0, 0.0])
		var edge := _finish_of(kind, 0.0, [1.0, 1.0, 0.0, 0.0])
		var outer := _finish_of(kind, 0.0, [0.5, 1.0, 0.0, 0.0])
		_check(plate[0] == 1.0 and plate[1] == 0.3 and plate[2] == 0.8 and outer.slice(0, 3) == plate.slice(0, 3),
			"%s: bent plate past the edge keeps its own finish %s" % [FACTIONS[kind], str(plate)])
		_check(is_equal_approx(edge[0], 0.62) and is_equal_approx(edge[1], 0.52) and is_equal_approx(edge[2], 0.8 * 0.85),
			"%s: only a tight dark satin edge at the break %s" % [FACTIONS[kind], str(edge)])
	for kind: int in [1, 3, 5]:
		_check(_finish_of(kind, 0.0, [0.0, 1.0, 0.0, 0.5])[1] > _finish_of(kind, 0.0, [0.0, 1.0, 0.0, 0.0])[1] + 0.2,
			"%s: a normal that swings inside one pixel still roughens, so no white glint" % FACTIONS[kind])
	_check(_finish_of(4, 0.0, [1.0, 1.0, 1.0, 0.0], 0.2)[1] <= 0.3 and _finish_of(0, 1.0, [0.0, 0.0, 1.0, 0.0], 0.2)[1] >= 0.7,
		"a heavy wound's lip stays glossy on glass and matte on iron")
	_heat_temper(mat)


# The scorch ring on a wreck piece: bare Directorate metal tempers, without soot. The other clean factions show nothing.
func _heat_temper(mat: ShaderMaterial) -> void:
	var ring := FinishProbe.new(mat, "float fx_sw = clamp(fx_v2_soot, 0.0, 1.0);", "// Issue 3047: the plating itself never glows.")
	var plate := Vector3(0.3, 0.35, 0.45)
	var out := {}
	for kind: int in [1, 2, 3, 5]:
		for at: float in [0.0, 0.2, 1.0]:
			for metal: float in [0.0, 1.0]:
				var r := ring.run({"fx_v2": kind, "fx_v2_soot": 1.25 if kind == 2 else 0.0, "fx_sc": at, "ALBEDO": plate, "ROUGHNESS": 0.6, "METALLIC": metal})
				out[[kind, at, metal]] = [r["ALBEDO"], r["ROUGHNESS"]]
	var bare := [plate, 0.6]
	var temper: Array = out[[1, 0.2, 1.0]]
	_check(ring.trouble.is_empty() and (temper[0] as Vector3).distance_to(plate) > 0.1 and temper[1] < 0.6 and temper[1] >= 0.45,
		"Directorate: bare metal carries a heat-temper ring %s %s" % [str(temper), ring.trouble])
	_check(_near(out[[1, 0.2, 0.0]], bare) and _near(out[[1, 1.0, 1.0]], bare) and _near(out[[1, 0.0, 1.0]], bare),
		"Directorate: no ring on unmetalled paint, and no black soot at the wound itself")
	_check([3, 5].all(func(k: int) -> bool: return _near(out[[k, 0.2, 1.0]], bare) and _near(out[[k, 1.0, 1.0]], bare)) and (out[[2, 1.0, 1.0]][0] as Vector3).length() < 0.1,
		"Chorus and Eclipse plating shows no ring, and Hullbreaker soot is still black")


func _near(a: Array, b: Array) -> bool:
	return (a[0] as Vector3).is_equal_approx(b[0]) and absf(a[1] - b[1]) < 1e-6
