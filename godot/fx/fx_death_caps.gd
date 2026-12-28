extends RefCounted
## Issue 4253 (Wave B3 of 4239): the seal and cap geometry, split out of fx_death.gd with no change in behaviour.
## The seal welds a cut piece and traces its boundary loops; each loop gets a cap (a section kit, a flesh cap or petals)
## with its forged lip. fx_death.gd keeps an alias for LIP_MID and a facade for each function.
## Worker lanes run these: never `== null`, `!= null` or `not <Object>` here (issue 3499).
## Preloads the cut types, the plan math, the section kit and breakup_profile.gd only; never fx_death.gd.

const CUT_TYPES := preload("res://fx/fx_death_cut_types.gd")
const PLAN := preload("res://fx/fx_death_plan_math.gd")
const SECTION := preload("res://fx/fx_death_section.gd")
const BREAKUP := preload("res://fx/breakup_profile.gd")   # issue 4135: how each faction's hull comes apart, as data
const CutAbort := CUT_TYPES.CutAbort
const SectionFit := SECTION.SectionFit
const CAP_METAL := CUT_TYPES.CAP_METAL
const CAP_GLASS := CUT_TYPES.CAP_GLASS
const CAP_FLESH := CUT_TYPES.CAP_FLESH
const CAP_LIP := CUT_TYPES.CAP_LIP
const CAP_LIP_INSET := CUT_TYPES.CAP_LIP_INSET
const STAGING_UNITS_PER_PIXEL := CUT_TYPES.STAGING_UNITS_PER_PIXEL   # one pixel at the staging camera


# Trace the actual welded boundary loops. Ear clipping uses boundary vertices only:
# no centre vertex, radial bands or centre-point ribs can show through as spokes.
static func _seal_piece(pc: Dictionary, abort: CutAbort = null, envelope: TriangleMesh = null) -> void:
	_seal_edges(pc, abort)
	_seal_loops(pc, abort, envelope)


# The seal's first half: weld the piece and find its boundary edges. pc["_seal"] holds them for _seal_loops; its "ends"
# give each boundary edge's end positions (on one grid, lower first, as an AABB) for the cut's count of pieces per edge.
static func _seal_edges(pc: Dictionary, abort: CutAbort = null) -> void:
	pc.erase("_seal")
	var all_edges := {}
	var welds := {}
	var at := {}   # an exact position -> its weld, so a corner that several triangles share is snapped to the grid once
	var skin_points := PackedByteArray()   # 1 for each weld a skin uses
	var points: Array[PackedVector3Array] = []
	var positions := PackedVector3Array()
	var bounds := AABB()
	var first := true
	var surfs: Array = pc["surfs"]
	for sd: Dictionary in surfs:
		var arr: Array = sd["arrays"]
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		points.append(verts)
		if not is_same(abort, null) and abort.cancelled(): return
		for p in verts:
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
		# The actual hull skin supplies the tear outlines. Authored insides keep their own thickness and paint.
		if bool(pc.get("authored", false)) and bool(sd.get("interior", false)): continue
		var arr: Array = sd["arrays"]
		var pts := points[si]
		var skin := bool(sd.get("skin", false))
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var ids := PackedInt32Array()
		ids.resize(pts.size())
		ids.fill(-1)
		for i in pts.size():
			if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
			var p := pts[i]
			var id: int = at.get(p, -1)
			if id < 0:
				if not p.is_finite(): continue
				var key := Vector3i((p / quantum).round())
				if not welds.has(key):
					welds[key] = positions.size()
					positions.append(p)
					skin_points.append(0)
				id = welds[key]
				at[p] = id
			ids[i] = id
			if skin: skin_points[id] = 1
		for t in range(0, idx.size() - 2, 3):
			if (t & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
			var ia := idx[t]
			var ka := ids[ia]
			for j in 3:
				var ib := idx[t + (j + 1) % 3]
				var kb := ids[ib]
				if ka >= 0 and kb >= 0 and ka != kb:
					var key := Vector2i(ka, kb) if ka < kb else Vector2i(kb, ka)
					if not all_edges.erase(key): all_edges[key] = Vector3i(si, ia, ib)
				ia = ib
				ka = kb
	pc["boundary_edges"] = all_edges.size()
	# the ends on one grid for every piece (a millionth of the ship's length), so both sides of a tear name an edge alike
	var grid := maxf(float(pc.get("L", 1.0)) * 0.000001, 0.000001)
	var ends := {}
	for key: Vector2i in all_edges:
		var e: Vector3i = all_edges[key]
		var spts := points[e.x]
		var a := (spts[e.y] / grid).round()
		var b := (spts[e.z] / grid).round()
		ends[key] = AABB(a, b) if a < b else AABB(b, a)
	pc["_seal"] = {"edges": all_edges, "ends": ends, "positions": positions, "skin_points": skin_points, "bounds": bounds, "quantum": quantum}


# The seal's second half: walk the boundary loops and cap them. sides (from _cut) counts the pieces each boundary edge
# borders; with it, a loop whose every edge borders only this piece is a rim the source already had, left open (issue
# 2425). Without it (a piece sealed on its own) every loop is capped, as before.
static func _seal_loops(pc: Dictionary, abort: CutAbort = null, envelope: TriangleMesh = null, sides: Variant = null) -> void:
	var seal: Dictionary = pc.get("_seal", {})
	pc.erase("_seal")
	if seal.is_empty(): return
	var all_edges: Dictionary = seal["edges"]
	var ends: Dictionary = seal["ends"]
	var positions: PackedVector3Array = seal["positions"]
	var skin_points: PackedByteArray = seal["skin_points"]
	var has_skin := skin_points.has(1)
	var bounds: AABB = seal["bounds"]
	var quantum: float = seal["quantum"]
	var shared: Dictionary = sides if sides is Dictionary else {}
	# Edge e has two ends, 2e and 2e + 1. Each point keeps a chain of its edges' ends, in the order the edges came: first,
	# then link by link. tip is the point at the far side of that end's edge.
	var tip := PackedInt32Array()
	var link := PackedInt32Array()
	var first := PackedInt32Array()
	first.resize(positions.size()); first.fill(-1)
	var last := first.duplicate()
	var starts := PackedInt32Array()
	var end_boxes: Array = ends.values()   # by edge
	var used := PackedByteArray()
	used.resize(end_boxes.size()); used.fill(0)
	var edge_count := 0
	for key: Vector2i in all_edges:
		if (edge_count & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		edge_count += 1
		for j in 2:
			var point: int = key[j]
			if last[point] >= 0: link[last[point]] = tip.size()
			else:
				first[point] = tip.size()
				starts.append(point)
			last[point] = tip.size()
			tip.append(key[1 - j])
			link.append(-1)
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray(), "envelope": envelope}
	pc["cap_loops"] = 0
	pc["cap_fallbacks"] = 0
	pc["rim_loops"] = 0
	var walked := 0
	for start in starts:
		if not is_same(abort, null) and abort.cancelled(): return
		while first[start] >= 0 and used[first[start] >> 1] != 0: first[start] = link[first[start]]
		if first[start] < 0: continue
		var walk := PackedInt32Array([start])
		var via := PackedInt32Array()   # the edge that leaves each point of the walk
		while not walk.is_empty():
			if (walked & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
			walked += 1
			var end := first[walk[-1]]
			while end >= 0 and used[end >> 1] != 0: end = link[end]
			first[walk[-1]] = end   # an edge once walked never comes back
			if end < 0:
				walk.resize(walk.size() - 1)
				via.resize(maxi(via.size() - 1, 0))
				continue
			var next := tip[end]
			used[end >> 1] = 1
			via.append(end >> 1)
			var seen := walk.find(next)
			if seen >= 0:
				var outline := PackedVector3Array()
				var skin_count := 0
				var torn := shared.is_empty()
				for j in range(seen, walk.size()):
					outline.append(positions[walk[j]])
					skin_count += skin_points[walk[j]]
					if not torn: torn = int(shared.get(end_boxes[via[j]], 0)) >= 2
				if outline.size() >= 3 and not torn:
					pc["rim_loops"] = int(pc["rim_loops"]) + 1
				elif outline.size() >= 3:
					var hull_opening := not has_skin or skin_count * 4 >= outline.size() * 3
					_cap_outline(cap, outline, bounds, quantum, pc, hull_opening, abort)
				walk.resize(seen + 1)
				via.resize(seen)
			else: walk.append(next)
	if int(pc.get("cap_kind", CAP_METAL)) == CAP_FLESH and bool(pc.get("authored", false)) and not is_same(envelope, null):
		SECTION._section_trim_flesh(cap, envelope, float(pc.get("L", 1.0)), abort)
	if not (cap["v"] as PackedVector3Array).is_empty():
		# The cut already split the authored rooms. Fitting a seal must not cut them again.
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = cap["v"]
		arr[Mesh.ARRAY_NORMAL] = cap["n"]
		arr[Mesh.ARRAY_COLOR] = cap["c"]
		SECTION._section_cap_charts(arr, float(pc.get("cut_uv_scale", SECTION._section_texel_scale(float(pc.get("L", 1.0))))), abort, pc.has("wreck_skin"))
		if not is_same(abort, null) and abort.cancelled(): return
		pc["cap"] = arr


static func _cap_outline(cap: Dictionary, outline: PackedVector3Array, bounds: AABB, quantum: float,
		pc: Dictionary, hull_opening := true, abort: CutAbort = null) -> void:
	if not is_same(abort, null) and abort.cancelled(): return
	var kind := int(pc.get("cap_kind", CAP_METAL))
	var authored := bool(pc.get("authored", false))
	# Only the hull opening gets a fitted flesh seal. Leave the cut on attached
	# organs and pore detail to their authored surfaces, without a second rim.
	if kind == CAP_FLESH and authored and not hull_opening: return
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
	var torn := hull_opening and _loop_torn(pc_plan, outline)
	# INT-SUN ships with actual decks and open room shells behind this lip.
	# Sealing that volume across the mouth would hide the authored interior.
	# Issue 2966 r11 (Neon look r10: smooth untextured slabs on the thrown fragments): a fragment that carries the
	# ship's authored rooms opens on them like a main piece, instead of a flat backing seal across its torn face.
	# Issue 2966 r12 (Neon look r11, FIX FIRST 4: a thrown armour fragment with no rooms still sealed its torn face with
	# one flat untextured slab, the 0.9 backing). A metal fragment of an open-bay ship is a torn shell of the same plate:
	# it opens too, with the forged lip's real skin thickness, and its inside reads as the back of that plate (the wreck
	# shader's forged iron), never a flat seal across it.
	var open_bay := torn and authored and pc.has("wreck_skin") and (not bool(pc.get("frag", false)) or _carries_rooms(pc) or kind == CAP_METAL)
	if open_bay: depth = minf(float(pc["wreck_skin"]), radius * 0.35)
	# Issue 2966 r6 (Neon on the r5 pilot: black triangles fighting across the bow plate): on a cut across the hull the
	# lip ran from the skin straight along the cut normal, which lies in the skin's own plane, so the lip band sat on the
	# plating and the two fought for depth and shadow. On an export with an authored skin thickness the inner edge also
	# steps that thickness in from the skin, so the band crosses the plate's real cut thickness and leaves the skin plane.
	var skin_step := float(pc["wreck_skin"]) if pc.has("wreck_skin") and kind == CAP_METAL else 0.0
	for p in outline:
		polygon.append(Vector2((p - centre).dot(x), (p - centre).dot(y)))
		# Keep the outside welded to the skin. Bend the inside of the broken edge, not the whole section.
		var rough := sin(p.dot(Vector3(3.1, 5.7, 2.3))) * sin(p.dot(Vector3(8.3, 2.1, 4.7)))
		var bend := 0.42 if torn and kind == CAP_METAL else 0.12
		var step := Vector3.ZERO
		if skin_step > 0.0:
			var radial := (centre - p) - inward * (centre - p).dot(inward)
			if radial.length_squared() > 1e-12: step = radial.normalized() * minf(skin_step, radial.length() * 0.5)
		inset.append(p + (centre - p) * 0.018 + step + inward * depth * (1.0 + rough * bend))
	var indices := Geometry2D.triangulate_polygon(polygon)
	if not is_same(abort, null) and abort.cancelled(): return
	if indices.is_empty():
		# Imported non-planar/self-overlapping loops can fail 2D ear clipping.
		# A boundary-only zipper still seals them without a hub or radial spokes.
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
	if not open_bay and (authored or kind != CAP_FLESH) and torn and not bool(pc.get("frag", false)) and pc.has("surfs"):
		kit = SECTION._section_kit(cap, pc, outline, inset, indices, polygon, centre, x, y, inward, depth, bounds, quantum, abort)
	if kind == CAP_FLESH and not kit and not is_same(cap.get("envelope"), null):
		# A sliver may not fit the section kit. Even its shallow seal must hug the cut.
		var fit := SectionFit.new()
		fit.envelope = cap["envelope"]
		fit.x = x
		fit.y = y
		for i in inset.size():
			if (i & 63) == 0 and not is_same(abort, null) and abort.cancelled(): return
			inset[i] = SECTION._inside_rim(fit, outline[i], inset[i])
	if not open_bay and not kit and (torn or not authored):
		# Legacy shells are sealed at the lip. It also closes slivers that cannot fit any interior relief.
		for i in range(0, indices.size(), 3):
			SECTION._cap_tri(cap, inset[indices[i]], inset[indices[i + 1]], inset[indices[i + 2]], Color(0.9, 0, 0, 1))
	if not authored and kind == CAP_FLESH and torn and not bool(pc.get("frag", false)) and pc.has("surfs"):
		SECTION._section_kit(cap, pc, outline, inset, indices, polygon, centre, x, y, inward, depth, bounds, quantum, abort)
	var edge_col := CAP_LIP if torn and kind != CAP_FLESH else CAP_LIP_INSET
	if open_bay and skin_step > 0.0:
		_forged_lip(cap, outline, centre, inward, depth, skin_step)
	else:
		for i in outline.size():
			var j := (i + 1) % outline.size()
			SECTION._cap_tri(cap, outline[i], outline[j], inset[j], edge_col, edge_col, CAP_LIP_INSET)
			SECTION._cap_tri(cap, outline[i], inset[j], inset[i], edge_col, CAP_LIP_INSET, CAP_LIP_INSET)
	# Only new tears get bent plates or fire sites, not existing kit openings.
	var ragged := torn and bool(pc.get("ragged", false))
	if ragged:
		# issue 484: the real torn rim, for the flash and fire sites (the cap also holds petals and long ribs that stick
		# out past the hull, and a site there floats beside the wreck)
		var lip: PackedVector3Array = pc.get("lip", PackedVector3Array())
		var lip_faction := str(pc.get("faction", ""))
		var outer_lip := lip_faction == "sunward" or lip_faction == "glasswrights" or lip_faction == "meridian"
		for i in range(0, outline.size(), maxi(1, outline.size() / 48)):
			if lip.size() < 512: lip.append(outline[i] if outer_lip else inset[i])
		pc["lip"] = lip
	# Issue 484: a torn rim, not a clean outline: peel dark plates or skin outward from the real break.
	# Issue 4122: a small open-bay Glasswright rim breaks in flat shards (no plate thickness); its big hulls keep their
	# cut panes, with none added.
	var small_rim := bool(pc.get("small_open_bay", false))
	if ragged and (kind == CAP_METAL or (kind == CAP_GLASS and small_rim)) and outline.size() >= 6 and radius > bounds.size.length() * 0.05:
		# Issue 2966 r6 / 4103: forged petals are torn plate with the skin's real thickness, not paper. Issue 4122: every
		# small open-bay metal rim is.
		var thick := 0.0
		if kind == CAP_METAL and (small_rim or bool(BREAKUP.of(String(pc.get("faction", "")))["forged"])):
			thick = float(pc.get("wreck_skin", depth * 0.3))
		_cap_petals(cap, outline, centre, inward, radius, quantum, bounds.size.length(), thick, small_rim)
	pc["cap_loops"] = int(pc["cap_loops"]) + 1


static func _carries_rooms(pc: Dictionary) -> bool:
	var surfs: Array = pc.get("surfs", [])
	for sd: Dictionary in surfs:
		if bool(sd.get("interior", false)):
			var arr: Array = sd["arrays"]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if not verts.is_empty():
				return true
	return false


const LIP_MID := Color(0.25, 0.62, 0, 1)   # issue 2966 r11: the forged lip's crease ring, between CAP_LIP and the inset


# Issue 2966 r11 (Neon looks r9 and r10: a smooth pale fold on the fore lower rim, a repeating sawtooth strip under it).
# Traced on the cloud replay of the pilot row: both were the torn lip band of an open-bay piece. Its outline runs in
# segments up to a unit long on the flat hull bottom, so each quad of the band was one flat facet as wide as the skin
# (0.19 here) plus its step, lit as a pale wedge, and its inset wobble came from sines of position, periodic along a
# straight cut, so it repeated as even teeth. The forged lip is the cut skin's real thickness bent once: the rim is
# split into short lengths (about half the skin), the band bends at a crease part way across the plate, and the depth,
# step and crease wander slowly along the rim by hashed value noise (no period), so light breaks across worked iron.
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
	var wave := maxf(skin * 2.5, seg * 3.0)   # the length over which the tear wanders
	var seed := _rand01(centre, 40.0) * 97.0
	# The torn outline zigzags at its own vertex spacing (Neon look r10: a sawtooth lower rim); the lip's crease and
	# inner edge follow a running mean of it over about one skin, so the plate's bend runs smooth and only its outer
	# edge keeps the hull's torn line.
	var n0 := outer.size()
	var win := clampi(int(round(skin / seg)), 1, 8)
	var ring := outer.slice(n0 - win) + outer + outer.slice(0, win)
	var mid := PackedVector3Array()
	var inner := PackedVector3Array()
	# _wander's two values for each of the lip's five waves, hashed again only when the rim passes into its next unit
	var unit := -INF
	var w0 := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
	var w1 := w0.duplicate()
	for i in n0:
		var p := Vector3.ZERO
		for k in range(i, i + 2 * win + 1): p += ring[k]
		p /= float(2 * win + 1)
		var u := along[i] / wave
		if floorf(u) != unit:
			unit = floorf(u)
			for k in 5:
				var wk := seed + (k + 1.0)
				w0[k] = _rand01(Vector3(unit, wk, 0.0), wk)
				w1[k] = _rand01(Vector3(unit + 1.0, wk, 0.0), wk)
		var f := u - unit
		f = f * f * (3.0 - 2.0 * f)
		var radial := (centre - p) - inward * (centre - p).dot(inward)
		var rl := radial.length()
		var rdir := radial / rl if rl > 1e-6 else Vector3.ZERO
		var step := minf(skin, rl * 0.5)
		var d := depth * lerpf(0.75, 1.3, lerpf(w0[0], w1[0], f))
		var q := p + (centre - p) * 0.018 + rdir * step * lerpf(0.7, 1.15, lerpf(w0[1], w1[1], f)) + inward * d
		inner.append(q)
		# The crease: the plate bends part way across its cut, its middle standing a little out of the face.
		var c := p.lerp(q, lerpf(0.35, 0.6, lerpf(w0[2], w1[2], f)))
		mid.append(c - inward * d * lerpf(0.06, 0.22, lerpf(w0[3], w1[3], f)) - rdir * step * lerpf(0.0, 0.18, lerpf(w0[4], w1[4], f)))
	var cap_v: PackedVector3Array = cap["v"]
	var cap_n: PackedVector3Array = cap["n"]
	var cap_c: PackedColorArray = cap["c"]
	for i in n0:
		var j := (i + 1) % n0
		_lip_tri(cap_v, cap_n, cap_c, outer[i], outer[j], mid[j], CAP_LIP, CAP_LIP, LIP_MID)
		_lip_tri(cap_v, cap_n, cap_c, outer[i], mid[j], mid[i], CAP_LIP, LIP_MID, LIP_MID)
		_lip_tri(cap_v, cap_n, cap_c, mid[i], mid[j], inner[j], LIP_MID, LIP_MID, CAP_LIP_INSET)
		_lip_tri(cap_v, cap_n, cap_c, mid[i], inner[j], inner[i], LIP_MID, CAP_LIP_INSET, CAP_LIP_INSET)


# SECTION._cap_tri with the cap's lists already in hand: a packed array passed on is the same array, not a copy.
static func _lip_tri(cap_v: PackedVector3Array, cap_n: PackedVector3Array, cap_c: PackedColorArray, a: Vector3, b: Vector3, c: Vector3,
		ca: Color, cb: Color, cc: Color) -> void:
	var n := (c - a).cross(b - a)
	if not a.is_finite() or not b.is_finite() or not c.is_finite() or n.length_squared() < 1e-20: return
	n = n.normalized()
	cap_v.append(a); cap_v.append(b); cap_v.append(c)
	cap_n.append(n); cap_n.append(n); cap_n.append(n)
	cap_c.append(ca); cap_c.append(cb); cap_c.append(cc)


# Smooth hashed value noise along a rim (0..1): a new value each unit of u, eased between, never periodic.
static func _wander(u: float, k: float) -> float:
	var i := floorf(u)
	var f := u - i
	f = f * f * (3.0 - 2.0 * f)
	return lerpf(_rand01(Vector3(i, k, 0.0), k), _rand01(Vector3(i + 1.0, k, 0.0), k), f)


# True when a cap loop lies on the fracture plan's breaks or bite (a quarter of its points or more); with no plan
# (a Chorus rupture) every loop is a tear.
static func _loop_torn(plan: Dictionary, outline: PackedVector3Array) -> bool:
	if plan.is_empty(): return true
	var L: float = float(plan.get("L", 1.0))
	var bite: Dictionary = plan["bite"]
	var hits := 0
	var tried := 0
	var breaks: Array = plan["breaks"]
	for i in range(0, outline.size(), maxi(1, outline.size() / 16)):
		var q := outline[i]
		tried += 1
		var on := false
		for b: Dictionary in breaks:
			if absf(PLAN._break_f(b, q)) < L * 0.06: on = true
		if not on and not bite.is_empty():
			var bite_c: Vector3 = bite["c"]
			var d: Vector3 = q - bite_c
			on = Vector2(d.x / float(bite["rx"]), Vector2(d.y, d.z).length() / float(bite["ry"])).length_squared() < 2.2
		if on: hits += 1
	return hits * 4 >= tried


# A repeatable 0..1 value for a point (the same hull breaks the same way in a replay).
static func _rand01(p: Vector3, k: float) -> float:
	return fposmod(sin(p.dot(Vector3(12.9898, 78.233, 37.719)) + k * 17.31) * 43758.5453, 1.0)


# Bent plates peeled out from the torn rim: each spans a stretch of the outline, leans out of the face and away from
# its middle, and ends in a torn tooth. The peeled plates stay dark, leaving the heat on the welded edge.
static func _cap_petals(cap: Dictionary, outline: PackedVector3Array, centre: Vector3, inward: Vector3, radius: float, quantum: float, span_len: float, thick := 0.0, small_open_bay := false) -> void:
	var m := outline.size()
	var step := maxi(1, m / 26)
	var i := 0
	var made := 0
	var reach_span: float = 0.045 if small_open_bay else 0.025
	# Issue 4103: H7_23 (L=10.26) main-rim petals measure 0.83..2.85 px at cam 170 (5.4..18.6 px at cam 26).
	# A 0.80 px cutoff keeps all prominent main-rim petals while pruning ~98% of sub-pixel sub-loop shards.
	var min_reach: float = STAGING_UNITS_PER_PIXEL * (0.80 if small_open_bay else 1.5)
	while i < m and made < 28:
		# Issue 2966 r11 (Neon looks r9 and r10: a repeating sawtooth strip on the lower rim): a forged Sunward rim peels
		# in fewer, uneven plates of one to four steps with bare runs between, not a petal every step or two.
		var span := step * (1 + int(_rand01(outline[i], 1.0) * (4.0 if thick > 0.0 else 2.0)))
		var j := (i + span) % m
		var a := outline[i]
		var b := outline[j]
		# Issue 2966 r12 (Neon look r11: the fore lower rim still a ribbon of even pale teeth, six like spikes on the aft
		# ridge): a forged rim peels a plate here and there, a quarter of the stretches, not a fringe.
		if a.distance_to(b) > quantum * 3.0 and _rand01(a, 2.0) < (0.25 if thick > 0.0 else 0.62):
			var mid := (a + b) * 0.5
			var radial := mid - centre
			radial -= inward * radial.dot(inward)
			radial = radial.normalized() if radial.length() > 1e-6 else Vector3.ZERO
			var out := (radial * lerpf(0.4, 0.9, _rand01(mid, 3.0)) - inward * lerpf(0.5, 1.0, _rand01(mid, 4.0))).normalized()
			# bench round 1: long petals on a capital's big faces read as white lace; keep them short plates
			var reach := minf(minf(radius * lerpf(0.06, 0.18, _rand01(b, 5.0)), a.distance_to(b) * 1.6 + radius * 0.03), span_len * reach_span)
			if thick > 0.0:
				# Issue 2966 r12: forged plates are uneven in length (a few long, most shorter), so no row of equal
				# wedges stands along the rim and no big pale fold catches the key.
				var rr := _rand01(mid, 22.0)
				reach *= lerpf(0.5, 1.0, rr * rr)
			# under a pixel and a half at the battle camera nobody sees it: skip the geometry
			if reach < min_reach:
				i += maxi(span, 1)
				continue
			var along := b - a
			var a2 := a + out * reach * lerpf(0.55, 1.0, _rand01(a, 6.0)) + along * 0.12
			var b2 := b + out * reach * lerpf(0.35, 0.85, _rand01(b, 7.0)) - along * 0.18
			var tooth := (a2 + b2) * 0.5 + out * reach * lerpf(0.15, 0.45, _rand01(mid, 8.0)) + along * (_rand01(mid, 9.0) - 0.5) * 0.4
			if thick > 0.0:
				# Issue 2966 r9 (Neon look r8: petals read as shoeboxes, their sides nearly as wide as the face): a peeled
				# plate is the outer plate alone, about half the skin's built depth, never more than a tenth of its reach.
				_thick_petal(cap, a, b, a2, b2, out, reach, mid, inward, minf(thick * 0.5, reach * 0.1))
				made += 1
				i += maxi(span, 1)
				continue
			SECTION._cap_tri(cap, a, b, b2, CAP_LIP_INSET)
			SECTION._cap_tri(cap, a, b2, a2, CAP_LIP_INSET)
			SECTION._cap_tri(cap, a2, b2, tooth, CAP_LIP_INSET)
			made += 1
		i += maxi(span, 1)


# Issue 2966 r6 (Neon on the r5 pilot: razor sawtooth spikes and paper plates at the split): a peeled plate with the
# skin's own thickness. Its torn end is uneven teeth with notches, not one spike, and its sides are closed, so it
# reads as bent iron from any angle. The base stays welded to the lip.
static func _thick_petal(cap: Dictionary, a: Vector3, b: Vector3, a2: Vector3, b2: Vector3, out: Vector3, reach: float, mid: Vector3, inward: Vector3, thick: float) -> void:
	var pn := (b - a).cross(a2 - a)
	if pn.length_squared() < 1e-20: return
	pn = pn.normalized()
	if pn.dot(inward) < 0.0: pn = -pn
	# Issue 2966 r8 (Neon look r7: one big flat facet per petal read as pale origami): the plate bends once across its
	# middle (a crease that curls it away from the opening), and its torn end has three uneven teeth, so the light
	# breaks across it like bent iron instead of lighting one flat wedge.
	var bend := -pn * reach * lerpf(0.12, 0.28, _rand01(mid, 15.0))
	var ac := a.lerp(a2, lerpf(0.42, 0.55, _rand01(mid, 16.0))) + bend
	var bc := b.lerp(b2, lerpf(0.4, 0.58, _rand01(mid, 17.0))) + bend * lerpf(0.6, 1.2, _rand01(mid, 18.0))
	var a3 := a2 + bend * 1.6
	var b3 := b2 + bend * 1.4
	# Issue 2966 r12 (Neon look r11: even teeth read as a saw): the torn end's points sit anywhere along it and stand
	# from nearly flush to well out, and some notches cut back into the plate, so no two ends match.
	var t1 := a3.lerp(b3, lerpf(0.08, 0.3, _rand01(mid, 10.0))) + out * reach * lerpf(0.0, 0.32, _rand01(mid, 11.0))
	var n1 := a3.lerp(b3, lerpf(0.32, 0.4, _rand01(mid, 19.0))) - out * reach * lerpf(0.0, 0.12, _rand01(mid, 23.0))
	var t2 := a3.lerp(b3, lerpf(0.42, 0.6, _rand01(mid, 13.0))) + out * reach * lerpf(-0.04, 0.26, _rand01(mid, 14.0))
	var n2 := a3.lerp(b3, lerpf(0.62, 0.74, _rand01(mid, 12.0))) - out * reach * lerpf(0.0, 0.1, _rand01(mid, 24.0))
	var t3 := a3.lerp(b3, lerpf(0.76, 0.94, _rand01(mid, 20.0))) + out * reach * lerpf(-0.02, 0.2, _rand01(mid, 21.0))
	# outline: base a b, crease bc, free end b3 .. a3 with its teeth, crease ac
	var front := PackedVector3Array([a, b, bc, b3, t3, n2, t2, n1, t1, a3, ac])
	var back := PackedVector3Array()
	for k in front.size():
		# The base slides along the cut into the hull; the rest is offset across the plate.
		back.append(front[k] + (inward if k < 2 else pn) * thick)
	var fan := PackedInt32Array([0, 1, 2, 0, 2, 10, 10, 2, 3, 10, 3, 9, 9, 3, 7, 9, 7, 8, 7, 3, 5, 7, 5, 6, 5, 3, 4])
	for fi in range(0, fan.size(), 3):
		var f0 := fan[fi]
		var f1 := fan[fi + 1]
		var f2 := fan[fi + 2]
		SECTION._cap_tri(cap, front[f0], front[f1], front[f2], CAP_LIP_INSET)
		SECTION._cap_tri(cap, back[f0], back[f2], back[f1], CAP_LIP_INSET)
	for k in front.size():
		var j := (k + 1) % front.size()
		SECTION._cap_tri(cap, front[k], back[k], back[j], CAP_LIP_INSET)
		SECTION._cap_tri(cap, front[k], back[j], front[j], CAP_LIP_INSET)
