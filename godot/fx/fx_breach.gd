extends RefCounted
# Hull damage that changes the ship itself: the section breaches (Ryan, R39) and every weapon's own mark (R43).
#
# Each piece of damage is an entry (Ent) in the ship root's frame with a kind (what it does to the mesh) and a style
# (how its surface reads):
#   kind 0 dent      skin pushed in with wrinkles; style ram folds it (crumpled bow plating)
#   kind 1 hole      a stage 4 section break with a thick torn collar and a recessed, ribbed cavity
#   kind 2 slot      a sealed trench with raised molten lips and an intact floor (lance and laser)
#   kind 3 crater    a melted bowl with a splashed rim, no hole (shells, plasma, rockets)
#   kind 4 cluster   shallow sealed pits (flak, acid), spine shafts stuck in (Chorus)
#   kind 5 surface   no shape change, only the surface pattern (ion burns)
# The mesh work runs on a worker thread from the hull's original arrays, visiting only grid cells near the damage:
# triangles inside an outline become zero-area ones, the skin near it is displaced with new normals, and the pieces of
# each cavity (rubble floor, frames and decks, conduits, cables, plate backs, the cut edge) and a thin overlay skin over
# each mark (char, molten metal cooling white to red to black, slag, acid etching, electrical burns) are built. A ship
# carries one interior mesh and one overlay mesh, whatever the number of marks; each vertex carries its mark's data.
# The rebuilt hull keeps its own materials and vertex format, so nothing new compiles.
#
# A4's pre-cut breach parts (API.md 14) replace the generic breach cut where they exist.

const SH := preload("res://fx/fx_shaders.gd")
const HULL := preload("res://fx/fx_hull.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const WOUNDS := preload("res://fx/fx_wounds_flag.gd")
const FL := preload("res://fx/faction_look.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")   # issue 3080: the dense hulls' stand-in
const UPLOAD_GATE := preload("res://fx/fx_upload_gate.gd")   # issue 4313: a frame's share of worker mesh uploads

const PART_CUP := 0.0
const PART_SKIN := 0.25
const PART_WALL := 0.5
const PART_PIPE := 0.75
const PART_BONE := 0.85
const PART_LIP := 1.0
const GLASS_CAME := 0.45   # COLOR.b, issue 4048: silver/gilt came collar at a snapped cane root (HOLE; distinct from 0.25 thin-chip backing)
const GLASS_SEAM := 0.625  # COLOR.b, read by HOLE below the existing 0.75 shard channel
const GLASS_CANE := 0.375  # COLOR.b, issue 4048: a snapped blown-glass cane in a Glasswright mouth (HOLE)

const K_DENT := 0
const K_HOLE := 1
const K_SLOT := 2
const K_CRATER := 3
const K_CLUSTER := 4
const K_SURFACE := 5

# styles (the surface pattern and the inside's glow), shared with the shaders
const S_BREACH := 0
const S_BURN := 1
const S_SHELL := 2
const S_PLASMA := 3
const S_GAUSS_IN := 4
const S_GAUSS_OUT := 5
const S_BLAST := 6
const S_FLAK := 7
const S_ACID := 8
const S_ION := 9
const S_RAM := 10
const S_DENT := 12
const S_PATCH := 14
const S_FISSURE := 15
const S_SCORCH := 13      # the stage ladder's spreading scorch (fx_ship._plan)
# R416 (issue 1741, folded 1692 item d): a prism hit's crystal star fracture, a star lance's white-gold heat sear,
# a null lance's three parallel violet-black cuts. Build F also uses S_NLANCE for the single sealed cut with V2 off.
const S_PRISM := 16
const S_STAR := 17
const S_NLANCE := 18

# Issue 461 (audit item 4, "scorch that stays"): doubled from 12 and 4, so a ship that has been in a fight keeps its scars
# instead of losing the oldest after a dozen hits. Cost reported, never capped (R111): the gate's frame intervals and the
# hull rebuild time are in contrib/opus/reviews/hits_report.md.
const MARK_CAP := 24      # weapon marks per ship (section breaches come on top)
const SEC_MARK_CAP := 8   # ... and per hull section; past it a repeat grows an old mark or the lightest old mark goes
const GROW_MAX := 1.6     # how far repeats can grow a mark (lance slots lengthen, craters widen, ion trees spread)
# The smallest halo per mark style, in world units (the game's scale: hexes 17.3 across; the battle camera sits 170 away,
# about 7.7 pixels a unit at 1080p). Claude's picks, vetoable; tuned on the r5 battle-distance stills.
const HALO_MIN := {S_BURN: 1.1, S_SHELL: 1.3, S_PLASMA: 1.6, S_GAUSS_IN: 1.1, S_GAUSS_OUT: 1.4, S_BLAST: 2.8,
	S_FLAK: 2.4, S_ACID: 1.7, S_ION: 2.3, S_RAM: 2.6, S_PRISM: 1.6, S_STAR: 2.6, S_NLANCE: 1.4}
# Issue 1235 (F1.1): the smallest a weapon mark gets on a healthy section, as a share of its full (broken-section) size
const MARK_FLOOR := 0.7
# Issue 1235 (F1.2): a stage 4 breach hole's radius as a share of the ship's length (was 0.032: 5 to 16 px at camera 170)
const STAGE4_HOLE_L := 0.048
# Issue 1235 (Board review): a weapon crater on a section short of stage 4 stays clearly smaller than the stage 4 hole,
# so the first hit and the worst state never read as the same size (a weight 4 torpedo on a fresh section: 0.029)
const CRATER_MAX_L := STAGE4_HOLE_L * 0.6


static func mark_scale(section_damage: float) -> float:
	return MARK_FLOOR + (1.0 - MARK_FLOOR) * pow(clampf(section_damage, 0.0, 1.0), 0.9)


const HALO_MAX_L := 0.16   # ... but never wider than this share of the ship's length (a frigate is not one big scorch; r8 0.12 to 0.16 so frigate hits carry at 170 units)


# Issue 4134: four rows of an outline table side by side, so near_edge reads them in one go. u and v are the rows' own
# axes (v folded at 0); a pane's edge is the largest of its three straight lines in u and v, less its side distance.
class PaneFour:
	var fx := Vector4.ZERO
	var fy := Vector4.ZERO
	var ku := Vector4.ZERO
	var kv := Vector4.ZERO
	var a0 := Vector4.ZERO
	var b0 := Vector4.ZERO
	var a1 := Vector4.ZERO
	var b1 := Vector4.ZERO
	var a2 := Vector4.ZERO
	var b2 := Vector4.ZERO
	var side := Vector4(-1e9, -1e9, -1e9, -1e9)   # an empty slot is far from everything
	# how u and v move along way_out's three short steps, a third of a turn apart
	var su0 := Vector4.ZERO
	var sv0 := Vector4.ZERO
	var su1 := Vector4.ZERO
	var sv1 := Vector4.ZERO
	var su2 := Vector4.ZERO
	var sv2 := Vector4.ZERO


class Ent:
	const PANE := 8   # numbers per outline row: centre x, y, corner radius, sides, turn, side distance, and the way it faces
	var wound_kind := 0
	# R416 Wounds V2 (issue 1741): the faction's V2 wound kind (0 Sunward, 1 Directorate, 2 Hullbreakers, 3 Chorus,
	# 4 Glasswrights, 5 Eclipse); -1 with the switch off, and every V2 branch below is skipped
	var v2 := -1
	var thin_shear := false   # V2: a thin plate (ring arc, fin, strut): the outer layer chips off over a frame strip, no cavity
	# Issue 4134: the seeded outline table of a straight-edged cut (Directorate, Glasswrights, Eclipse), built once when the
	# wound is made. Each row is one straight-edged pane; the cut is every pane together. edge() and everything that asks
	# about the cut read these rows, and _mouth_uniforms hands the same rows to the hull shader, so the mesh cut, the
	# pixels the shader drops, the rims, the LODs and the proxies all follow one outline. Empty: a round cut (rh).
	var panes := PackedFloat64Array()
	var pane_planes := PackedFloat64Array()   # cached [nx, ny, lim] clipping planes per side across all rows
	var pane_off := PackedInt32Array()        # starting index in pane_planes for each pane row
	var fours: Array[PaneFour] = []   # the same rows packed for near_edge
	# the corners of that outline in angle order, as (t1, t2), for the code that walks round it
	var rim := PackedVector2Array()
	var kind := 1
	var style := 0
	var c := Vector3.ZERO
	var n := Vector3.UP
	var t1 := Vector3.RIGHT
	var t2 := Vector3.BACK
	var R := 1.0           # hole, slot half-width, crater or dent radius; cluster: area radius
	var w := 0.5           # width of the peeled ring or molten lip
	var bend := 1.0        # petals' bend at the tip (radians; negative: blown inward)
	var buckle := 0.1      # ring buckling, in R
	var depth := 0.0       # dent, crater or pit depth
	var th := 0.05         # skin thickness
	var D := 0.8           # cavity depth
	var cut := 0.5         # how far below the skin triangles are removed
	var through := false
	var k := 5.0           # petals
	var dir := Vector3.RIGHT   # slot direction (tangent)
	var hl := 0.0          # slot half length
	var dx := 1.0          # slot direction in (t1, t2)
	var dy := 0.0
	var subs := PackedVector3Array()   # cluster pits: (x, y, radius) in (t1, t2); radius < 0 tears through
	var ov := 0.0          # overlay radius (0: none)
	var heat := 1.0
	var inf2 := 1.0
	var cutr2 := 0.0
	var p := PackedFloat32Array()
	var seed_v := 0.0
	var t0 := 0.0
	var sec := -1
	var walls := false
	var conduits := false
	# how it was made (marks_for), so a repeat hit can rebuild it bigger instead of stacking a twin
	var look := ""
	var wt := 2

	func recess_depth() -> float:
		# Keep the ruled breach depth. Its solid backing must fit before the
		# far wall, including on very thin older hulls.
		return minf(D, cut * 0.7) if kind == K_HOLE else D
	var ldir := Vector3.ZERO
	var part_i := 0
	var grow := 1.0
	var section_damage := 1.0
	var hit_origin := Vector3.ZERO
	var hit_normal := Vector3.UP
	# local refinement (r4: coarse kit plates and AI hull panels are a few big triangles, so a hole or crater smaller
	# than a triangle could not be cut or dented): edges longer than tess within treach of the mark get split first
	var tess := 0.0
	var treach := 0.0
	# the soot or etch halo round the mark (world units), so every mark reads from the battle camera (r4: at 170 units
	# a crater the size of its geometry was a pixel or two); 0: none
	var halo := 0.0
	# Phase 5E-C: deferred place_hole() parameters resolved on the breach worker (empty once resolved).
	var pending_spec := {}

	func rh(a: float) -> float:
		return R * (1.0 + 0.16 * sin(3.0 * a + p[0]) + 0.09 * sin(5.0 * a + p[1]) + 0.05 * sin(9.0 * a + p[2]))

	func petal(a: float) -> float:
		var s := 0.5 + 0.5 * sin(k * a + p[3])
		return smoothstep(0.12, 0.8, s) * (0.7 + 0.3 * sin(2.0 * a + p[4]))

	func tear(a: float) -> float:
		return 0.5 + 0.5 * sin(k * a + p[3])

	# Issue 4134: set the outline table. rows: [centre x, centre y, radius to the corners, sides, turn of the first corner],
	# in (t1, t2). Every row must hold the hole's centre, or stand on a row that does, so each ray out of the centre
	# leaves the cut once; the rim walk and reach_at count on it.
	func set_panes(rows: Array) -> void:
		panes.clear()
		pane_planes.clear()
		pane_off.clear()
		for row: Array in rows:
			var sides := int(row[3])
			var half := PI / float(sides)
			var side_d := float(row[2]) * cos(half)
			# the way it faces: a square's first side, a point's tip (edge reads 3, 4 and 5 sides without any trig)
			var face := float(row[4]) + (half if sides == 4 else 0.0)
			panes.append_array(PackedFloat64Array([row[0], row[1], row[2], row[3], row[4], side_d, cos(face), sin(face)]))
			pane_off.append(pane_planes.size())
			var seg := TAU / float(sides)
			for j in sides:
				var an := float(row[4]) + (float(j) + 0.5) * seg
				var nx := cos(an)
				var ny := sin(an)
				pane_planes.append(nx)
				pane_planes.append(ny)
				pane_planes.append(side_d + nx * float(row[0]) + ny * float(row[1]))
		rim = _rim_corners()
		_pack_fours()

	func _pack_fours() -> void:
		fours.clear()
		for i in range(0, panes.size(), PANE):
			var slot := (i / PANE) % 4
			if slot == 0:
				fours.append(PaneFour.new())
			var f := fours[-1]
			var n := int(panes[i + 3])
			if n > 6:
				fours.clear()   # more than three lines a half: near_edge then reads the table itself
				return
			f.fx[slot] = panes[i + 6]
			f.fy[slot] = panes[i + 7]
			f.ku[slot] = -(panes[i] * panes[i + 6] + panes[i + 1] * panes[i + 7])
			f.kv[slot] = panes[i] * panes[i + 7] - panes[i + 1] * panes[i + 6]
			f.side[slot] = panes[i + 5]
			# the sides from the way it faces round to its back: a square starts on a side, the others on a corner
			var half := PI / float(n)
			var first := 0.0 if n == 4 else half
			var ang := [first, first + half * 2.0, minf(first + half * 4.0, PI)]
			f.a0[slot] = cos(ang[0])
			f.b0[slot] = sin(ang[0])
			f.a1[slot] = cos(ang[1])
			f.b1[slot] = sin(ang[1])
			f.a2[slot] = cos(ang[2])
			f.b2[slot] = sin(ang[2])
		var d := R * 0.06
		for f in fours:
			f.su0 = f.fx * d
			f.sv0 = f.fy * -d
			f.su1 = (f.fy * 0.8660254 - f.fx * 0.5) * d
			f.sv1 = (f.fx * 0.8660254 + f.fy * 0.5) * d
			f.su2 = (f.fy * -0.8660254 - f.fx * 0.5) * d
			f.sv2 = (f.fx * -0.8660254 + f.fy * 0.5) * d

	# edge() for work that never decides what is cut: bending plating (peel, buckle and the slope they follow) and choosing
	# where to split it finer. The same table read four rows at a time in 32 bits, several times cheaper. Every cut test
	# asks edge().
	func near_edge(x: float, y: float) -> float:
		if fours.is_empty():
			return edge(x, y)
		var near := 1e9
		for f: PaneFour in fours:
			var u := f.fx * x + f.fy * y + f.ku
			var v := (f.fx * y - f.fy * x + f.kv).abs()
			var e := (f.a0 * u + f.b0 * v).max(f.a1 * u + f.b1 * v).max(f.a2 * u + f.b2 * v) - f.side
			near = minf(near, e[e.min_axis_index()])
		return near

	# The corners of every pane and every crossing of two pane sides that lie on the outline itself, in angle order.
	func _rim_corners() -> PackedVector2Array:
		var sides: Array[PackedFloat64Array] = []
		var pts: Array[Vector2] = []
		var eps := R * 1e-5
		for i in range(0, panes.size(), PANE):
			var seg := TAU / panes[i + 3]
			var last := Vector2.ZERO
			for j in int(panes[i + 3]) + 1:
				var a := panes[i + 4] + seg * float(j)
				var q := Vector2(panes[i] + cos(a) * panes[i + 2], panes[i + 1] + sin(a) * panes[i + 2])
				if j > 0:
					sides.append(PackedFloat64Array([last.x, last.y, q.x, q.y, i]))
					pts.append(q)
				last = q
		for i in sides.size():
			for j in range(i + 1, sides.size()):
				var s := sides[i]
				var o := sides[j]
				if s[4] == o[4]:
					continue
				var hit: Variant = Geometry2D.segment_intersects_segment(Vector2(s[0], s[1]), Vector2(s[2], s[3]),
					Vector2(o[0], o[1]), Vector2(o[2], o[3]))
				if hit is Vector2:
					pts.append(hit)
		var on: Array[Vector2] = []
		for q in pts:
			if edge(q.x, q.y) < -eps:
				continue
			var twin := false
			for o in on:
				if o.distance_squared_to(q) < eps * eps * 4.0:
					twin = true
					break
			if not twin:
				on.append(q)
		on.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.angle() < b.angle())
		return PackedVector2Array(on)

	# How far out the cut reaches: along angle a, and at most.
	func reach_at(a: float) -> float:
		if panes.is_empty():
			return rh(a)
		var ux := cos(a)
		var uy := sin(a)
		var far := 0.0
		var row_i := 0
		for i in range(0, panes.size(), PANE):
			var sides := int(panes[i + 3])
			var p0 := pane_off[row_i]
			row_i += 1
			var t_in := 0.0
			var t_out := 1e9
			for j in sides:
				var k := p0 + j * 3
				var nx := pane_planes[k]
				var ny := pane_planes[k + 1]
				var lim := pane_planes[k + 2]
				var den := nx * ux + ny * uy
				if den > 1e-9:
					t_out = minf(t_out, lim / den)
				elif den < -1e-9:
					t_in = maxf(t_in, lim / den)
				elif lim < 0.0:
					t_out = -1.0
			if t_in <= t_out:
				far = maxf(far, t_out)
		return far

	func reach() -> float:
		if panes.is_empty():
			return R * 1.30   # rh's three waves together
		var far := 0.0
		for q in rim:
			far = maxf(far, q.length())
		return far

	# The way out of the cut at (x, y), as a unit (t1, t2) direction: the outline's slope, read across a short step so it
	# turns smoothly at a corner and two triangles that share a rim point always agree on it.
	func way_out(x: float, y: float) -> Vector2:
		var e0 := 1e9
		var e1 := 1e9
		var e2 := 1e9
		if fours.is_empty():
			var d := R * 0.06
			e0 = edge(x + d, y)
			e1 = edge(x - d * 0.5, y + d * 0.8660254)
			e2 = edge(x - d * 0.5, y - d * 0.8660254)
		# near_edge at the three steps, in one pass over the rows
		for f: PaneFour in fours:
			var u := f.fx * x + f.fy * y + f.ku
			var v := f.fx * y - f.fy * x + f.kv
			var us := u + f.su0
			var vs := (v + f.sv0).abs()
			var e := (f.a0 * us + f.b0 * vs).max(f.a1 * us + f.b1 * vs).max(f.a2 * us + f.b2 * vs) - f.side
			e0 = minf(e0, e[e.min_axis_index()])
			us = u + f.su1
			vs = (v + f.sv1).abs()
			e = (f.a0 * us + f.b0 * vs).max(f.a1 * us + f.b1 * vs).max(f.a2 * us + f.b2 * vs) - f.side
			e1 = minf(e1, e[e.min_axis_index()])
			us = u + f.su2
			vs = (v + f.sv2).abs()
			e = (f.a0 * us + f.b0 * vs).max(f.a1 * us + f.b1 * vs).max(f.a2 * us + f.b2 * vs) - f.side
			e2 = minf(e2, e[e.min_axis_index()])
		var g := Vector2(e0 - (e1 + e2) * 0.5, (e1 - e2) * 0.8660254)
		return g.normalized() if g.length_squared() > 1e-16 else Vector2(x, y).normalized()

	# signed distance from (x, y) in the tangent plane to this entry's cut outline (negative inside; 1e9: no cut)
	func edge(x: float, y: float) -> float:
		if kind == 1:
			if not panes.is_empty():
				var near := 1e9
				for i in range(0, panes.size(), PANE):
					var px := x - panes[i]
					var py := y - panes[i + 1]
					var sides := int(panes[i + 3])
					var e := 0.0
					if sides == 4 or sides == 3 or sides == 5:
						var fx := panes[i + 6]
						var fy := panes[i + 7]
						var u := px * fx + py * fy
						var v := absf(py * fx - px * fy)
						if sides == 4:
							e = maxf(absf(u), v) - panes[i + 5]
						elif sides == 3:
							e = maxf(-u, u * 0.5 + v * 0.8660254037844386) - panes[i + 5]
						else:
							e = maxf(-u, maxf(u * 0.8090169943749475 + v * 0.5877852522924731,
								-u * 0.3090169943749474 + v * 0.9510565162951535)) - panes[i + 5]
					else:
						var seg := TAU / panes[i + 3]
						e = sqrt(px * px + py * py) * cos(fposmod(atan2(py, px) - panes[i + 4], seg) - seg * 0.5) - panes[i + 5]
					if e < near:
						near = e
				return near
			return sqrt(x * x + y * y) - rh(atan2(y, x))
		if kind == 2:
			var al := clampf(x * dx + y * dy, -hl, hl)
			var qx := x - dx * al
			var qy := y - dy * al
			var taper := 1.0 - 0.7 * pow(absf(al) / maxf(hl, 1e-4), 4.0)
			return sqrt(qx * qx + qy * qy) - R * taper * (1.0 + 0.25 * sin(al * 7.0 / R + p[0]) + 0.12 * sin(al * 19.0 / R + p[1]))
		if kind == 4:
			var best := 1e9
			for s in subs:
				if s.z < 0.0:
					var ex := x - s.x
					var ey := y - s.y
					best = minf(best, sqrt(ex * ex + ey * ey) + s.z * (1.0 + 0.2 * sin(atan2(ey, ex) * 5.0 + p[2])))
			return best
		return 1e9

	func has_cut() -> bool:
		return kind == K_HOLE


# Issue 4326: one list of entries laid out flat, for the loops that ask about it at every vertex and triangle. Godot looks
# an object up behind one lock the whole process shares, so workers reading E.c, E.n and E.R millions of times made every
# other thread queue, the main thread most of all: with six of them at it an object read went from 0.03 to 0.9 us for
# everyone. A method reads its own fields without that look-up. Each method below is the function it names, with the same
# sums in the same order, so its answers are the same to the bit (fx/test/lossless_perf_pass6_check.gd compares them).
static var perf6 := OS.get_environment("VS_LOSSLESS_PERF6") != "0"


class Marks:
	var ents: Array
	var n := 0
	var kind := PackedInt32Array()
	var style := PackedInt32Array()
	var v2 := PackedInt32Array()
	var c := PackedVector3Array()
	var nrm := PackedVector3Array()
	var t1 := PackedVector3Array()
	var t2 := PackedVector3Array()
	var inf2 := PackedFloat64Array()
	var cutr2 := PackedFloat64Array()
	var R := PackedFloat64Array()
	var w := PackedFloat64Array()
	var bend := PackedFloat64Array()
	var buckle := PackedFloat64Array()
	var depth := PackedFloat64Array()
	var th := PackedFloat64Array()
	var cut := PackedFloat64Array()
	var tess := PackedFloat64Array()
	var ov := PackedFloat64Array()
	var hl := PackedFloat64Array()
	var dx := PackedFloat64Array()
	var dy := PackedFloat64Array()
	var dir := PackedVector3Array()
	var step := PackedFloat64Array()       # how far beside a vertex its new normal is measured
	var p3 := PackedFloat64Array()
	var nz_k := PackedFloat64Array()       # the buckle noise: scale and offset
	var nz_o := PackedVector3Array()
	var tw_k := PackedFloat64Array()       # the forged petals' twist noise
	var tw_o := PackedVector3Array()
	var fours := PackedByteArray()
	var paned := PackedByteArray()
	var holes := PackedInt32Array()        # the entries that cut
	var way := PackedVector3Array()        # _displace_at's way_cache
	# _want_split: every point an edge is measured to, seven along a slot, else the entry's centre
	var sp_p := PackedVector3Array()
	var sp_tl := PackedFloat64Array()
	var sp_tl2 := PackedFloat64Array()
	var sp_r2 := PackedFloat64Array()
	var sp_rule := PackedByteArray()       # 0 split, 1 a forged hole's grading, 2 a paned hole's
	var sp_e := PackedInt32Array()

	func _init(list: Array) -> void:
		ents = list
		n = list.size()
		way.resize(n)
		for i in n:
			var E: Ent = list[i]
			kind.append(E.kind)
			style.append(E.style)
			v2.append(E.v2)
			c.append(E.c)
			nrm.append(E.n)
			t1.append(E.t1)
			t2.append(E.t2)
			inf2.append(E.inf2)
			cutr2.append(E.cutr2)
			R.append(E.R)
			w.append(E.w)
			bend.append(E.bend)
			buckle.append(E.buckle)
			depth.append(E.depth)
			th.append(E.th)
			cut.append(E.cut)
			tess.append(E.tess)
			ov.append(E.ov)
			hl.append(E.hl)
			dx.append(E.dx)
			dy.append(E.dy)
			dir.append(E.dir)
			step.append((E.w if E.kind == K_CLUSTER else E.R) * 0.04)
			var p := E.p
			var has_p := p.size() >= 8
			p3.append(p[3] if has_p else 0.0)
			nz_k.append(4.0 / E.R)
			nz_o.append(Vector3(p[6], p[7], p[0]) if has_p else Vector3.ZERO)
			tw_k.append(7.0 / maxf(E.R, 1e-3))
			tw_o.append(Vector3(p[2], p[4], p[6]) if has_p else Vector3.ZERO)
			fours.append(0 if E.fours.is_empty() else 1)
			paned.append(0 if E.panes.is_empty() else 1)
			if E.kind == K_HOLE:
				holes.append(i)

	func ready_to_split(tess_min: float) -> void:
		for i in n:
			if tess[i] <= 0.0:
				continue
			var E: Ent = ents[i]
			var tl := maxf(E.tess, tess_min)
			var pts := PackedVector3Array()
			if E.kind == K_SLOT:
				for k in 7:
					pts.append(E.c + E.dir * E.hl * (float(k) / 3.0 - 1.0))
			else:
				pts.append(E.c)
			var rule := 0
			if E.kind != K_SLOT:
				rule = 1 if E.v2 == 0 and E.kind == K_HOLE else (0 if E.panes.is_empty() else 2)
			for q in pts:
				sp_p.append(q)
				sp_tl.append(tl)
				sp_tl2.append(tl * tl)
				sp_r2.append(E.treach * E.treach)
				sp_rule.append(rule)
				sp_e.append(i)

	# _want_split for a triangle's three edges at once: bit 0 for p0 p1, bit 1 for p1 p2, bit 2 for p2 p0.
	func split_mask(p0: Vector3, p1: Vector3, p2: Vector3, lmin2: float) -> int:
		var mask := 0
		var pts := sp_p.size()
		for e in 3:
			var pa := p0 if e == 0 else (p1 if e == 1 else p2)
			var pb := p1 if e == 0 else (p2 if e == 1 else p0)
			var l2 := pa.distance_squared_to(pb)
			if l2 <= lmin2:
				continue
			var ab := pb - pa
			var den := maxf(ab.length_squared(), 1e-20)
			for j in pts:
				if l2 <= sp_tl2[j]:
					continue
				var q := sp_p[j]
				var t := clampf((q - pa).dot(ab) / den, 0.0, 1.0)
				if (pa + ab * t - q).length_squared() < sp_r2[j] and (sp_rule[j] == 0 or _graded(j, pa, pb, l2)):
					mask |= 1 << e
					break
		return mask

	# The part of _want_split that grades the mesh round a hole.
	func _graded(j: int, pa: Vector3, pb: Vector3, l2: float) -> bool:
		var i := sp_e[j]
		var r := R[i]
		var da: Vector3 = pa - c[i]
		var db: Vector3 = pb - c[i]
		var nda: float = da.dot(nrm[i])
		var ndb: float = db.dot(nrm[i])
		var cut_lo: float = -maxf(cut[i], r * 0.6) - r * 0.15
		var cut_hi: float = r * 0.85 + depth[i]
		if maxf(nda, ndb) < cut_lo or minf(nda, ndb) > cut_hi:
			return false
		var E: Ent = ents[i]
		if sp_rule[j] == 2:
			var m: Vector3 = (da + db) * 0.5
			return not (l2 <= r * r * 0.16 and absf(E.near_edge(m.dot(t1[i]), m.dot(t2[i]))) > r * 0.15)
		var tl := sp_tl[j]
		var ew := w[i]
		var d: Vector3 = (da + db) * 0.5
		var nd: float = (nda + ndb) * 0.5
		var e: float = E.edge(d.dot(t1[i]), d.dot(t2[i]))
		var tl_sw: float = maxf(tl, r * 0.42)
		if nd >= -r * 0.50 and nd <= r * 0.85:
			if e >= -r * 0.22 and e <= ew * 0.60:
				tl_sw = tl
			elif e > ew * 0.60 and e <= ew * 1.10:
				var frac: float = clampf((e - ew * 0.60) / maxf(ew * 0.50, 1e-4), 0.0, 1.0)
				tl_sw = maxf(tl, lerpf(tess[i], r * 0.32, frac))
		elif e >= -r * 0.22 and e <= r * 0.25:
			tl_sw = maxf(tl, r * 0.24)
		return not (l2 <= tl_sw * tl_sw)

	# removed_by
	func removed_by(q: Vector3) -> int:
		for i in holes:
			var d := q - c[i]
			if d.length_squared() > cutr2[i]:
				continue
			var h := d.dot(nrm[i])
			if h < -cut[i] or h > R[i] * 0.8 + depth[i]:
				continue
			var lx := d.dot(t1[i])
			var ly := d.dot(t2[i])
			var E: Ent = ents[i]
			var e := E.edge(lx, ly)
			if e < 0.0:
				return i
			if bend[i] > 0.3:
				var tw := maxf(w[i] * (0.48 if v2[i] == 0 else 0.85), 1e-4)
				var tear_lim := (0.065 * (1.0 - e / tw) + 0.008) if v2[i] == 0 else (0.1 * (1.0 - e / tw) + 0.01)
				if e < tw and E.tear(atan2(ly, lx)) < tear_lim:
					return i
		return -1

	# removed_by of a triangle's middle and its three corners: does any of them lie in a cut?
	func removes_any(q: Vector3, a: Vector3, b: Vector3, cc: Vector3) -> bool:
		for i in holes:
			var at := c[i]
			var r2 := cutr2[i]
			if (q - at).length_squared() > r2 and (a - at).length_squared() > r2 and (b - at).length_squared() > r2 \
					and (cc - at).length_squared() > r2:
				continue
			return removed_by(q) >= 0 or removed_by(a) >= 0 or removed_by(b) >= 0 or removed_by(cc) >= 0
		return false

	# owner_of
	func owner_of(p: Vector3) -> int:
		var best := -1
		var bv := 1e9
		for i in holes:
			var d := p - c[i]
			if d.length_squared() > cutr2[i]:
				continue
			var v := (ents[i] as Ent).edge(d.dot(t1[i]), d.dot(t2[i])) / maxf(w[i], 1e-4)
			if v < bv:
				bv = v
				best = i
		return best

	# The entries whose overlay skin this triangle takes, into `hits`, in list order: the overlay loop of _tris_chunk with
	# _tri_in_overlay. q is its middle, trr its farthest corner from there, tn its summed vertex normals, rel the stand-in's
	# answers for the patch (empty: test everything).
	func overlays(a: Vector3, b: Vector3, cc: Vector3, q: Vector3, trr: float, tn: Vector3, rel: PackedByteArray, hits: PackedInt32Array) -> void:
		hits.clear()
		var ask := rel.is_empty()
		var tn_unit := Vector3.ZERO
		var turned := false
		for i in n:
			var o := ov[i]
			if o <= 0.0:
				continue
			var known := PROXY.O_PART if ask else rel[i]
			if known == PROXY.O_OUT:
				continue
			var at := c[i]
			var reach := o + hl[i] + trr
			if q.distance_squared_to(at) > reach * reach:
				continue
			if known == PROXY.O_IN:
				hits.append(i)
				continue
			# _tri_in_overlay from here
			var ni := nrm[i]
			if v2[i] >= 0 and tn != Vector3.ZERO:
				if not turned:
					turned = true
					tn_unit = tn.normalized()
				if tn_unit.dot(ni) < 0.35:
					continue
			var slot := kind[i] == K_SLOT
			var thick := o * 0.6 + depth[i]
			var slab := maxf(maxf(R[i] * 0.35, depth[i] + th[i] * 3.0), o * 0.22) if v2[i] >= 0 else INF
			var o2 := o * o
			var tests := 4
			var asked := 0
			var hit := false
			while asked < tests:
				var pt := q
				if asked == 1: pt = a
				elif asked == 2: pt = b
				elif asked == 3: pt = cc
				elif asked == 4:
					var span := o + hl[i]
					var r2 := span * span
					if (a - at).length_squared() > r2 * 16.0 and (b - at).length_squared() > r2 * 16.0 and (cc - at).length_squared() > r2 * 16.0:
						# a cheap reject unless the triangle is big enough to span the mark
						var ext := maxf((b - a).length(), maxf((cc - b).length(), (a - cc).length()))
						if ext < span * 2.0:
							break
					pt = closest_on_tri(at, a, b, cc)
				elif asked == 5: pt = closest_on_tri(at + dir[i] * hl[i], a, b, cc)
				elif asked == 6: pt = closest_on_tri(at - dir[i] * hl[i], a, b, cc)
				asked += 1
				if asked == 4:
					tests = 7 if slot else 5
				# _in_overlay
				var d := pt - at
				var h := absf(d.dot(ni))
				if h > thick or h > slab:
					continue
				var lx := d.dot(t1[i])
				var ly := d.dot(t2[i])
				if slot:
					var al := clampf(lx * dx[i] + ly * dy[i], -hl[i], hl[i])
					lx = lx - dx[i] * al
					ly = ly - dy[i] * al
				if lx * lx + ly * ly < o2:
					hit = true
					break
			if hit:
				hits.append(i)

	# One vertex of _verts_chunk: its level (0: no mark reaches it, 1 dented, 2 by a cut), plus 4 when it moved and 8 when
	# it took a new normal. res gets how the peel moved it, where it went and its normal in the root's frame.
	func move(p: Vector3, own: Vector3, has_n: bool, nb: Basis, res: PackedVector3Array) -> int:
		var lvl := 0
		var eps := 1e9
		for i in n:
			if kind[i] == K_SURFACE:
				continue
			var d2 := (p - c[i]).length_squared()
			if d2 < inf2[i]:
				if lvl == 0:
					lvl = 1
				eps = minf(eps, step[i])
				if kind[i] == K_HOLE and d2 < cutr2[i]:
					lvl = 2
		if lvl == 0:
			return 0
		var nr := (nb * own).normalized() if has_n else Vector3.UP
		res[0] = Vector3.ZERO
		res[1] = p
		res[2] = nr
		var dp := p
		var ta := Vector3.ZERO
		var tb := Vector3.ZERO
		var at := p
		var pa := Vector3.ZERO
		# _displace_at at the vertex, then at a step to either side of it
		for tap in 3:
			var pout := Vector3.ZERO
			var bout := Vector3.ZERO
			var deep_hole := false
			for i in n:
				if tap == 0:
					way[i] = Vector3.ZERO
				var ek := kind[i]
				if ek == K_SURFACE:
					continue
				var d := at - c[i]
				var d2 := d.length_squared()
				if d2 > inf2[i] and (ek != K_HOLE or d2 > cutr2[i]):
					continue
				var ni := nrm[i]
				var h := d.dot(ni)
				var r0 := R[i]
				if ek != K_HOLE:
					if style[i] != S_RAM and (h < -r0 * 0.6 - depth[i] or h > r0 * 0.6 + depth[i]):
						continue
					bout = _bump(i, at, d, h, bout)
					continue
				var want_peel := absf(bend[i]) >= 0.05 and d2 <= cutr2[i] and h >= -r0 * 0.45 and h <= r0 * 0.8
				var want_buckle := d2 <= inf2[i] and h >= -r0 * 0.6 - depth[i] and h <= r0 * 0.6 + depth[i]
				if not want_peel and not want_buckle:
					continue
				var lx := d.dot(t1[i])
				var ly := d.dot(t2[i])
				var E: Ent = ents[i]
				var e := E.edge(lx, ly) if fours[i] == 0 else E.near_edge(lx, ly)
				var deep := tess[i] > 0.0 and e < -tess[i] * 1.5
				if deep and d2 <= cutr2[i] and h >= -cut[i] and h <= r0 * 0.8 + depth[i]:
					deep_hole = true
				var ew := w[i]
				if want_peel and e < ew:
					var r := sqrt(lx * lx + ly * ly)
					if r >= 1e-6:
						var a := atan2(ly, lx)
						var s := clampf(ew - e, 0.0, ew * 1.25)
						var rad := (t1[i] * lx + t2[i] * ly) / r
						if v2[i] == 0:
							var u0 := clampf(s / maxf(ew, 1e-4), 0.0, 1.25)
							var curl := u0 * (0.30 + 0.70 * u0)
							var z := at * tw_k[i] + tw_o[i]
							var twist := 0.88 + 0.24 * (sin(z.x + 1.7 * sin(z.y * 0.8 + 0.3)) * sin(z.y * 1.13 + 1.3 * sin(z.z * 0.9 + 1.1)) * sin(z.z * 0.97 + 1.5 * sin(z.x * 0.7 + 2.3)))
							var ang0 := clampf(bend[i] * E.petal(a) * curl * twist, -1.35, 1.35)
							var lip_roll := maxf(0.0, u0 - 0.65) * th[i] * 0.35
							pout += ni * (s * sin(ang0) * 0.82 + lip_roll) + rad * (s * (1.0 - cos(ang0)) * 0.65)
						else:
							if paned[i] != 0:
								if tap > 0:
									var cached := way[i]
									if cached != Vector3.ZERO:
										rad = cached
									elif not deep:
										var wo := E.way_out(lx, ly)
										rad = t1[i] * wo.x + t2[i] * wo.y
								elif not deep:
									var wo := E.way_out(lx, ly)
									rad = t1[i] * wo.x + t2[i] * wo.y
									way[i] = rad
							var ang := bend[i] * E.petal(a) * (s / ew)
							pout += ni * (s * sin(ang)) + rad * (s * (1.0 - cos(ang)))
				if want_buckle:
					var eb := maxf(e, 0.0)
					var ub := eb / (r0 * 1.4)
					if ub < 1.0:
						var z := at * nz_k[i] + nz_o[i]
						var nzv := sin(z.x + 1.7 * sin(z.y * 0.8 + 0.3)) * sin(z.y * 1.13 + 1.3 * sin(z.z * 0.9 + 1.1)) * sin(z.z * 0.97 + 1.5 * sin(z.x * 0.7 + 2.3))
						var amp := buckle[i] * r0 * (1.0 - ub) * (1.0 - ub) * (0.6 + 0.4 * nzv) * (0.3 + 0.7 * smoothstep(0.0, ew, eb))
						amp += buckle[i] * r0 * 0.2 * sin(ub * 11.0 + nzv * 2.5) * (1.0 - ub)
						bout -= ni * amp
			var moved := pout + bout
			if tap == 0:
				res[0] = pout
				if moved.length_squared() < 1e-12:
					return lvl
				dp = p + moved
				res[1] = dp
				if deep_hole:
					return lvl | 4
				ta = nr.cross(Vector3.UP if absf(nr.y) < 0.9 else Vector3.RIGHT).normalized()
				tb = nr.cross(ta)
				at = p + ta * eps
			elif tap == 1:
				pa = at + moved
				at = p + tb * eps
			else:
				var cr := (pa - dp).cross(at + moved - dp)
				if cr.length_squared() > 1e-20:
					res[2] = cr.normalized()
					return lvl | 12
		return lvl | 4

	# _displace_at for every kind but a hole: the running buckle with this entry's added. p, at d from its centre and h over it.
	func _bump(i: int, p: Vector3, d: Vector3, h: float, so_far: Vector3) -> Vector3:
		var bout := so_far
		var r0 := R[i]
		var dep := depth[i]
		var ni := nrm[i]
		var lx := d.dot(t1[i])
		var ly := d.dot(t2[i])
		var r := sqrt(lx * lx + ly * ly)
		var z := p * nz_k[i] + nz_o[i]
		var nzv := sin(z.x + 1.7 * sin(z.y * 0.8 + 0.3)) * sin(z.y * 1.13 + 1.3 * sin(z.z * 0.9 + 1.1)) * sin(z.z * 0.97 + 1.5 * sin(z.x * 0.7 + 2.3))
		match kind[i]:
			K_DENT:
				if style[i] == S_RAM:
					var u3 := d.length() / r0
					if u3 >= 1.0:
						return bout
					var f3 := 1.0 - u3 * u3
					var rad_r := d - ni * h
					var rl := rad_r.length()
					if rl > 1e-5:
						bout += (rad_r / rl) * dep * 0.8 * sin(h / r0 * 9.0 + nzv * 2.2) * f3 * minf(rl / (r0 * 0.12), 1.0)
					bout -= ni * dep * f3 * f3 * (0.9 + 0.3 * nzv)
					bout += t1[i] * dep * 0.9 * f3 * f3 * f3 * (0.5 + 0.5 * sin(p3[i]))
					bout -= ni * dep * 0.2 * sin(lx / r0 * 11.0 + nzv * 1.5) * f3
					return bout
				var u := r / r0
				if u >= 1.0:
					return bout
				var f := 1.0 - u * u
				var amp := dep * (f * f * (0.65 + 0.35 * nzv) + 0.22 * sin(u * 13.0 + nzv * 3.0) * (1.0 - u))
				bout -= ni * amp
			K_SLOT:
				var raw_e := (ents[i] as Ent).edge(lx, ly)
				var es := maxf(raw_e, 0.0)
				var u := es / w[i]
				if u >= 2.5:
					return bout
				var lip := -r0 * 0.22 if raw_e < 0.0 else r0 * 0.45 * exp(-u * u * 3.0) * (0.75 + 0.25 * nzv)
				var sag := r0 * 0.12 * smoothstep(0.4, 1.2, u) * (1.0 - smoothstep(1.2, 2.5, u))
				bout += ni * (lip - sag)
			K_CRATER:
				var u := r / r0
				if u >= 1.6:
					return bout
				var bowl := 0.0
				if u < 1.0:
					var f := 1.0 - u * u
					bowl = dep * f * f * (0.8 + 0.2 * nzv)
					if (ents[i] as Ent).wound_kind == 2:
						bowl = floorf(bowl / maxf(dep, 0.001) * 4.0) * dep * 0.25
				var rim := dep * 0.42 * exp(-pow((u - 1.0) / 0.2, 2.0)) * (0.7 + 0.5 * maxf(nzv, 0.0))
				var splash := dep * 0.15 * sin(atan2(ly, lx) * 7.0 + p3[i]) * exp(-pow((u - 1.15) / 0.3, 2.0))
				bout -= ni * (bowl - rim - splash)
			K_CLUSTER:
				for s in (ents[i] as Ent).subs:
					var ex := lx - s.x
					var ey := ly - s.y
					var pr := absf(s.z)
					var u := sqrt(ex * ex + ey * ey) / (pr * 1.6)
					if u >= 1.0:
						continue
					var f := 1.0 - u * u
					var amp := dep * f * f * (pr / maxf(dep * 2.0, 1e-4))
					if style[i] == S_ACID:
						amp -= pr * 0.18 * (0.5 + 0.5 * nzv) * f
					bout -= ni * amp
		return bout

	# Closest point to p on triangle abc (Ericson, Real-Time Collision Detection 5.1.5).
	static func closest_on_tri(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
		var ab := b - a
		var ac := c - a
		var ap := p - a
		var d1 := ab.dot(ap)
		var d2 := ac.dot(ap)
		if d1 <= 0.0 and d2 <= 0.0:
			return a
		var bp := p - b
		var d3 := ab.dot(bp)
		var d4 := ac.dot(bp)
		if d3 >= 0.0 and d4 <= d3:
			return b
		var vc := d1 * d4 - d3 * d2
		if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
			return a + ab * (d1 / (d1 - d3))
		var cp := p - c
		var d5 := ab.dot(cp)
		var d6 := ac.dot(cp)
		if d6 >= 0.0 and d5 <= d6:
			return c
		var vb := d5 * d2 - d1 * d6
		if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
			return a + ac * (d2 / (d2 - d6))
		var va := d3 * d6 - d5 * d4
		if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
			return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
		var den := 1.0 / maxf(va + vb + vc, 1e-30)
		return a + ab * (vb * den) + ac * (vc * den)


# The packed form of lists[li], made the first time a pass asks for it.
static func _marks_of(packs: Array, lists: Array, li: int) -> Marks:
	if packs[li] is Marks:
		return packs[li] as Marks
	var made := Marks.new(lists[li])
	packs[li] = made
	return made


static func _packs_of(cx: Dictionary) -> Array:
	if cx.has("packs"):
		return cx["packs"]
	var own: Array = []
	own.resize((cx["lists"] as Array).size())
	return own


# Issue 4326: _otri's triangles, held by entry until the pass is over, so each costs one object look-up instead of nine.
# Nothing else writes a part's overlay meanwhile, and each entry keeps its own order.
class Overlays:
	var who: Array = []
	var pos: Array[PackedVector3Array] = []
	var nrm: Array[PackedVector3Array] = []

	func _init(count: int) -> void:
		who.resize(count)
		pos.resize(count)
		nrm.resize(count)

	func add(ei: int, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, want: Vector3, mark: Ent) -> void:
		who[ei] = mark
		var p := pos[ei]
		var q := nrm[ei]
		p.append(a)
		q.append(na)
		if (b - a).cross(c - a).dot(want) > 0.0:
			p.append(c)
			p.append(b)
			q.append(nc)
			q.append(nb)
		else:
			p.append(b)
			p.append(c)
			q.append(nb)
			q.append(nc)

	func add_all(ei: int, soup_pos: PackedVector3Array, soup_nrm: PackedVector3Array, mark: Ent) -> void:
		who[ei] = mark
		pos[ei].append_array(soup_pos)
		nrm[ei].append_array(soup_nrm)


static func _give_overlays(skins: Overlays, parts: Array) -> void:
	for ei in skins.pos.size():
		var pos := skins.pos[ei]
		if pos.is_empty():
			continue
		var pt := _part_of(parts, ei)
		var col := PackedColorArray()
		col.resize(pos.size())
		col.fill(Color(float((skins.who[ei] as Ent).style) / 32.0, 0, 0, 1))   # styles to 31 (the MARK shader reads the exact style from CUSTOM2.w)
		pt.opos.append_array(pos)
		pt.onrm.append_array(skins.nrm[ei])
		pt.ocol.append_array(col)


static func _phases(seed_v: float) -> PackedFloat32Array:
	var r := RandomNumberGenerator.new()
	r.seed = int(seed_v * 7919.0) + 17
	var out := PackedFloat32Array()
	for i in 8:
		out.append(r.randf() * TAU)
	return out


static func _base(kind: int, style: int, c: Vector3, n: Vector3, R: float, seed_v: float) -> Ent:
	var e := Ent.new()
	e.kind = kind
	e.style = style
	e.c = c
	e.hit_origin = c
	e.n = n.normalized()
	e.t1 = e.n.cross(Vector3.UP if absf(e.n.y) < 0.9 else Vector3.RIGHT).normalized()
	e.t2 = e.n.cross(e.t1)
	e.R = R
	e.seed_v = seed_v
	e.p = _phases(seed_v)
	return e


static func _thick(hull, c: Vector3, n: Vector3, R: float) -> float:
	if hull == null:
		return 1e9
	var far: Dictionary = hull.ray(c - n * (R * 0.03), -n)
	if far.is_empty():
		return 1e9
	return ((far["p"] as Vector3) - c).length()


static func dent(c: Vector3, n: Vector3, R: float, depth: float, seed_v: float, style := S_DENT) -> Ent:
	var e := _base(K_DENT, style, c, n, R, seed_v)
	e.depth = depth
	e.inf2 = R * R
	e.ov = R * 1.1 if style == S_RAM else 0.0
	e.tess = R * 0.4
	e.treach = R * 0.9
	return e


# A hole at c (outward normal n). bend: petals' bend (0 none, negative blown inward). The cavity depth comes from how
# thick the hull is under the hole; through thin hull the hole goes right through.
static func hole(hull, c: Vector3, n: Vector3, R: float, bend: float, buckle: float, seed_v: float, style := S_BREACH) -> Ent:
	var e := _base(K_HOLE, style, c, n, R, seed_v)
	e.w = R * (0.5 if absf(bend) > 0.05 else 0.25)
	e.bend = bend
	e.buckle = buckle
	e.th = R * 0.05
	var Dt := _thick(hull, c, e.n, R)
	e.through = false
	e.D = hull.L * 0.17 if hull != null and style == S_BREACH else R * 0.85
	e.cut = minf(e.D, Dt * 0.8)
	e.k = 4.0 + floorf(e.p[5] / TAU * 2.0)
	var inf := R * 2.4 + e.w
	e.inf2 = inf * inf
	var cr := R * 1.35 + e.w
	e.cutr2 = cr * cr
	e.walls = R > 0.0 and style in [S_BREACH, S_BLAST]
	e.conduits = style in [S_BREACH, S_BLAST]
	e.ov = R * (2.2 if style in [S_BREACH, S_BLAST] else (3.4 if style == S_GAUSS_IN else 2.6))    # gauss entry: room for its stress ring
	e.tess = R * 0.4
	e.treach = cr
	if style == S_BREACH:
		# the stage breaches get a soot halo too, so a torn edge never reads as a clean paper cut-out (r6 g15c)
		e.halo = R * 2.4
	return e


# Issue 4134 (Ryan's pick 4A, uneven broken shapes): the seeded outline of a straight-edged faction's cut, as rows for
# Ent.set_panes. The same seed always gives the same outline at any size, so a wound rebuilt later keeps its shape.
# At most 8 rows: six open holes a ship times 8 stays inside the hull shader's 64 mouths.
const PANE_ROWS_MAX := 8


# Directorate: a deck bay torn open. Square panel bays of different sizes along the deck lines (t1 and t2 run level and
# upright on a ship's side), each broken back by its own amount and knocked off line, so the edge steps in and out and no
# side is whole; on two corners the plate tore across the panel instead of along its seam.
static func _bay_rows(E: Ent) -> Array:
	var r := RandomNumberGenerator.new()
	r.seed = int(E.seed_v * 7919.0) + 4134
	var R := E.R
	var lean := r.randf_range(-0.09, 0.09)
	var half := R * r.randf_range(0.66, 0.74)
	var c := Vector2(r.randf_range(-0.10, 0.10), r.randf_range(-0.10, 0.10)) * R
	var rows: Array = [_square_row(c, half, lean)]
	var hold := (half - maxf(absf(c.x), absf(c.y))) * 0.97   # this far out every way there is open bay to stand on
	var skip: int = [1, 3, -1][r.randi_range(0, 2)]
	for j in 4:
		if j == skip:
			continue
		# long bays along the deck, shorter ones across it
		var along := j % 2 == 0
		var h := R * (r.randf_range(0.30, 0.50) if along else r.randf_range(0.22, 0.40))
		var out := R * (r.randf_range(0.92, 1.30) if along else r.randf_range(0.84, 1.10))
		var d := Vector2.from_angle(lean + PI * 0.5 * float(j))
		out = _foothold(h, out, hold * 0.92)
		rows.append(_square_row(d * (out - h) + d.orthogonal() * _knock(r, h, out, hold * 0.92), h, lean + r.randf_range(-0.08, 0.08)))
	var q := r.randi_range(0, 3)
	for j in 2:
		rows.append(_tip_row(lean + PI * (0.25 + 0.5 * float(q + j * r.randi_range(1, 3))) + r.randf_range(-0.22, 0.22), hold * r.randf_range(1.84, 2.0)))
	return rows


# Glasswrights: a star crack. A five-sided body, one side of it gone where a whole pane fell out, and five to six sharp
# points of uneven length and spacing running out along the cracks.
static func _star_rows(E: Ent) -> Array:
	var r := RandomNumberGenerator.new()
	r.seed = int(E.seed_v * 7919.0) + 4134
	var R := E.R
	var body := R * r.randf_range(0.82, 0.88)
	var rows: Array = [[0.0, 0.0, body, 5, E.p[5]]]
	var n := 5 + (1 if r.randf() < 0.45 else 0)
	var gaps := PackedFloat32Array()
	var sum := 0.0
	for j in n:
		gaps.append(r.randf_range(0.7, 1.7))
		sum += gaps[j]
	var a := E.p[6]
	var wide := 0
	var wide_a := 0.0
	var long_tip := r.randi_range(0, n - 1)
	for j in n:
		if gaps[j] >= gaps[wide]:
			wide = j
			wide_a = a + gaps[j] / sum * PI
		rows.append(_tip_row(a, body * (r.randf_range(1.50, 1.60) if j == long_tip else r.randf_range(1.14, 1.46))))
		a += gaps[j] / sum * TAU
	var h := R * r.randf_range(0.42, 0.52)
	var d := Vector2.from_angle(wide_a)
	rows.append(_square_row(d * (R * r.randf_range(0.90, 1.02) - h) + d.orthogonal() * h * r.randf_range(-0.3, 0.3), h, wide_a + r.randf_range(-0.07, 0.07)))
	return rows


# Eclipse: a stepped fissure. Obsidian splits along a line that never runs quite straight: a chipped core, a block knocked
# off each way along the split, each ending in a sharp point, and one shorter branch off the side.
static func _fissure_rows(E: Ent) -> Array:
	var r := RandomNumberGenerator.new()
	r.seed = int(E.seed_v * 7919.0) + 4134
	var R := E.R
	var ax := E.p[5]
	var core := R * r.randf_range(0.68, 0.75)
	var rows: Array = [[0.0, 0.0, core, 5, E.p[6]]]
	var hold := core * cos(PI / 5.0) * 0.93
	var branch := ax + (1.0 if r.randf() < 0.5 else -1.0) * r.randf_range(1.05, 1.85)
	for j in 3:
		var main := j < 2
		var an: float = [ax, ax + PI + r.randf_range(-0.38, 0.38), branch][j]
		var h := R * (r.randf_range(0.33, 0.43) if main else r.randf_range(0.25, 0.33))
		var out := R * (r.randf_range(0.94, 1.14) if main else r.randf_range(0.82, 0.96))
		var d := Vector2.from_angle(an)
		out = _foothold(h, out, hold)
		var off := _knock(r, h, out, hold)
		rows.append(_square_row(d * (out - h) + d.orthogonal() * off, h, an + r.randf_range(-0.05, 0.05)))
		# the point at the end of the split: its base stays inside the block, so only the tip shows past the step
		var tr := h * r.randf_range(0.72, 0.92)
		var end := out + tr * r.randf_range(0.85, 1.25)
		var slip := (h - tr * 0.866) * r.randf_range(0.1, 0.5) * (-1.0 if off > 0.0 else 1.0)
		var tip := d * (end - tr) + d.orthogonal() * (off + slip)
		rows.append([tip.x, tip.y, tr, 3, an + r.randf_range(-0.06, 0.06)])
	return rows


# How far out a square pane of half width h may stand, and how far it may be knocked sideways along the edge it breaks:
# its two inner corners stay inside the open part it stands on (hold: that part's own reach), or the step would leave a
# loose notch of plating behind it.
static func _foothold(h: float, out: float, hold: float) -> float:
	return minf(out, sqrt(maxf(hold * hold - h * h, 0.0)) * 0.94 + h * 2.0)


static func _knock(r: RandomNumberGenerator, h: float, out: float, hold: float) -> float:
	var room := h * 0.52
	var inner := out - h * 2.0
	if inner > 0.0:
		room = clampf(sqrt(maxf(hold * hold - inner * inner, 0.0)) - h, 0.0, room)
	return room * r.randf_range(0.35, 1.0) * (1.0 if r.randf() < 0.5 else -1.0)


# A sharp point out to tip along angle a: an even triangle through the hole's centre. Its other two corners lie tip / 2
# out, so while the open part reaches that far only the point shows.
static func _tip_row(a: float, tip: float) -> Array:
	return [cos(a) * tip * 0.5, sin(a) * tip * 0.5, tip * 0.5, 3, a]


# A square pane of half width h round c, its sides turned by a.
static func _square_row(c: Vector2, h: float, a: float) -> Array:
	return [c.x, c.y, h * sqrt(2.0), 4, a + PI * 0.25]


# A lance or laser burn-through: a slot of half-width R along dir (a tangent), half length hl.
static func slot(hull, c: Vector3, n: Vector3, dir: Vector3, R: float, hl: float, seed_v: float) -> Ent:
	var e := _base(K_SLOT, S_BURN, c, n, R, seed_v)
	var d := (dir - e.n * dir.dot(e.n))
	if d.length_squared() < 1e-6:
		d = e.t1
	e.dir = d.normalized()
	e.dx = e.dir.dot(e.t1)
	e.dy = e.dir.dot(e.t2)
	e.hl = hl
	e.w = R * 1.6
	e.th = R * 0.12
	var Dt := _thick(hull, c, e.n, R)
	e.through = false
	e.D = minf(R * 1.4, Dt * 0.42)
	e.cut = 0.0
	var inf := hl + R * 4.0
	e.inf2 = inf * inf
	var cr := hl + R * 2.5 + e.w
	e.cutr2 = cr * cr
	e.ov = R * 6.0
	e.tess = R * 0.9
	e.treach = R * 3.0
	return e


static func crater(c: Vector3, n: Vector3, R: float, depth: float, seed_v: float, style := S_SHELL) -> Ent:
	var e := _base(K_CRATER, style, c, n, R, seed_v)
	e.depth = depth
	var inf := R * 1.6
	e.inf2 = inf * inf
	e.ov = R * (3.4 if style == S_PLASMA else 2.2)    # plasma: room for the droplet fan
	e.tess = R * 0.45
	e.treach = R * 1.3
	return e


# Pits over an area of radius R: n_pits of radius pr (a share of them torn through).
static func cluster(c: Vector3, n: Vector3, R: float, n_pits: int, pr: float, tear_share: float, seed_v: float, style := S_FLAK) -> Ent:
	var e := _base(K_CLUSTER, style, c, n, R, seed_v)
	var r := RandomNumberGenerator.new()
	r.seed = int(seed_v * 1000.0) + 3
	var any_hole := false
	for i in n_pits:
		var an := r.randf() * TAU
		var rr := R * sqrt(r.randf())
		var s := pr * (0.6 + 0.8 * r.randf())
		if r.randf() < tear_share:
			s = -s * 0.7
			any_hole = true
		e.subs.append(Vector3(cos(an) * rr, sin(an) * rr, s))
	e.depth = pr * 0.5
	e.th = pr * 0.15
	e.D = pr * 1.2
	e.w = pr * 0.8
	e.cut = pr * 2.0
	var inf := R + pr * 2.5
	e.inf2 = inf * inf
	e.cutr2 = inf * inf if any_hole else 0.0
	e.ov = R * 1.35
	if any_hole:
		e.tess = pr * 1.2
		e.treach = R + pr * 2.0
	return e


static func surface(c: Vector3, n: Vector3, R: float, seed_v: float, style := S_ION) -> Ent:
	var e := _base(K_SURFACE, style, c, n, R, seed_v)
	e.inf2 = R * R
	e.ov = R
	return e


# ---------------------------------------------------------------- the displacement fields (pure functions of position)

static func _nz(q: Vector3) -> float:
	return sin(q.x + 1.7 * sin(q.y * 0.8 + 0.3)) * sin(q.y * 1.13 + 1.3 * sin(q.z * 0.9 + 1.1)) * sin(q.z * 0.97 + 1.5 * sin(q.x * 0.7 + 2.3))


# Plates peeling back round holes: a point s from the hinge (the outer edge of the torn ring) turns about the hinge by an
# angle that grows toward the tip, so the plates curl (outward, or inward for a blast).
static func peel_at(P: Vector3, ents: Array) -> Vector3:
	var out := Vector3.ZERO
	for x in ents:
		var E: Ent = x
		if E.kind != K_HOLE or absf(E.bend) < 0.05:
			continue
		var d := P - E.c
		if d.length_squared() > E.cutr2:
			continue
		var h := d.dot(E.n)
		if h < -E.R * 0.45 or h > E.R * 0.8:
			continue
		var lx := d.dot(E.t1)
		var ly := d.dot(E.t2)
		var r := sqrt(lx * lx + ly * ly)
		if r < 1e-6:
			continue
		var e := E.edge(lx, ly) if E.fours.is_empty() else E.near_edge(lx, ly)
		if e >= E.w:
			continue
		var a := atan2(ly, lx)
		var s := clampf(E.w - e, 0.0, E.w * 1.25)
		var rad := (E.t1 * lx + E.t2 * ly) / r
		if E.v2 == 0:
			# Issue 2966 polish: Sunward heavy forged armor rolls progressively from its hinge rather than tilting
			# linearly as stiff flat triangles, with slight hammered lip rollover at the sheared edge.
			var u := clampf(s / maxf(E.w, 1e-4), 0.0, 1.25)
			var curl := u * (0.30 + 0.70 * u)
			var twist := 0.88 + 0.24 * _nz(P * (7.0 / maxf(E.R, 1e-3)) + Vector3(E.p[2], E.p[4], E.p[6]))
			var ang := clampf(E.bend * E.petal(a) * curl * twist, -1.35, 1.35)
			var lip_roll := maxf(0.0, u - 0.65) * E.th * 0.35
			out += E.n * (s * sin(ang) * 0.82 + lip_roll) + rad * (s * (1.0 - cos(ang)) * 0.65)
		else:
			if not E.panes.is_empty():
				# Issue 4134: a Directorate panel folds back along its own broken side, not away from the hole's centre
				var wo := E.way_out(lx, ly)
				rad = E.t1 * wo.x + E.t2 * wo.y
			var ang := E.bend * E.petal(a) * (s / E.w)
			out += E.n * (s * sin(ang)) + rad * (s * (1.0 - cos(ang)))
	return out


static func buckle_at(P: Vector3, ents: Array) -> Vector3:
	var out := Vector3.ZERO
	for x in ents:
		var E: Ent = x
		if E.kind == K_SURFACE:
			continue
		var d := P - E.c
		if d.length_squared() > E.inf2:
			continue
		var h := d.dot(E.n)
		if E.style != S_RAM and (h < -E.R * 0.6 - E.depth or h > E.R * 0.6 + E.depth):
			continue
		var lx := d.dot(E.t1)
		var ly := d.dot(E.t2)
		var r := sqrt(lx * lx + ly * ly)
		var nzv := _nz(P * (4.0 / E.R) + Vector3(E.p[6], E.p[7], E.p[0]))
		match E.kind:
			K_DENT:
				if E.style == S_RAM:
					# r8: the bow crumples like a concertina. The falloff is by the full distance (a pointed bow runs back
					# along the hit normal, so the flat-dent band cut it off in a step); rings of folds run round the nose,
					# in and out from its axis; the tip is shoved back and kinked to one side. (r7: only a uniform push
					# back along the bow, which left the nose smooth and merely shorter.)
					var u3 := d.length() / E.R
					if u3 >= 1.0:
						continue
					var f3 := 1.0 - u3 * u3
					var rad := d - E.n * h
					var rl := rad.length()
					if rl > 1e-5:
						out += (rad / rl) * E.depth * 0.8 * sin(h / E.R * 9.0 + nzv * 2.2) * f3 * minf(rl / (E.R * 0.12), 1.0)
					out -= E.n * E.depth * f3 * f3 * (0.9 + 0.3 * nzv)
					out += E.t1 * E.depth * 0.9 * f3 * f3 * f3 * (0.5 + 0.5 * sin(E.p[3]))
					out -= E.n * E.depth * 0.2 * sin(lx / E.R * 11.0 + nzv * 1.5) * f3
					continue
				var u := r / E.R
				if u >= 1.0:
					continue
				var f := 1.0 - u * u
				var amp := E.depth * (f * f * (0.65 + 0.35 * nzv) + 0.22 * sin(u * 13.0 + nzv * 3.0) * (1.0 - u))
				out -= E.n * amp
			K_HOLE:
				var e := maxf(E.edge(lx, ly) if E.fours.is_empty() else E.near_edge(lx, ly), 0.0)
				var u := e / (E.R * 1.4)
				if u >= 1.0:
					continue
				var amp := E.buckle * E.R * (1.0 - u) * (1.0 - u) * (0.6 + 0.4 * nzv) * (0.3 + 0.7 * smoothstep(0.0, E.w, e))
				amp += E.buckle * E.R * 0.2 * sin(u * 11.0 + nzv * 2.5) * (1.0 - u)
				out -= E.n * amp
			K_SLOT:
				# molten lips: the metal either side of the cut runs up into a ridge, then sags
				var e := E.edge(lx, ly)
				if e < 0.0:
					e = 0.0
				var u := e / E.w
				if u >= 2.5:
					continue
				var lip := E.R * 0.45 * exp(-u * u * 3.0) * (0.75 + 0.25 * nzv)
				if E.edge(lx, ly) < 0.0:
					lip = -E.R * 0.22 # solid molten floor below the raised lips
				var sag := E.R * 0.12 * smoothstep(0.4, 1.2, u) * (1.0 - smoothstep(1.2, 2.5, u))
				out += E.n * (lip - sag)
			K_CRATER:
				var u := r / E.R
				if u >= 1.6:
					continue
				var bowl := 0.0
				if u < 1.0:
					var f := 1.0 - u * u
					bowl = E.depth * f * f * (0.8 + 0.2 * nzv)
					if E.wound_kind == 2:
						bowl = floorf(bowl / maxf(E.depth, 0.001) * 4.0) * E.depth * 0.25
				var rim := E.depth * 0.42 * exp(-pow((u - 1.0) / 0.2, 2.0)) * (0.7 + 0.5 * maxf(nzv, 0.0))
				var splash := E.depth * 0.15 * sin(atan2(ly, lx) * 7.0 + E.p[3]) * exp(-pow((u - 1.15) / 0.3, 2.0))
				out -= E.n * (bowl - rim - splash)
			K_CLUSTER:
				for s in E.subs:
					var ex := lx - s.x
					var ey := ly - s.y
					var pr := absf(s.z)
					var u := sqrt(ex * ex + ey * ey) / (pr * 1.6)
					if u >= 1.0:
						continue
					var f := 1.0 - u * u
					var amp := E.depth * f * f * (pr / maxf(E.depth * 2.0, 1e-4))
					if E.style == S_ACID:
						# corroded: bubbled, blistered metal round the pits
						amp -= pr * 0.18 * (0.5 + 0.5 * nzv) * f
					out -= E.n * amp
	return out


# Fused peel + buckle evaluation for _verts_chunk: computes (lx, ly, near_edge) once per tap, caches p's way_out
# direction in way_cache for the eps normal finite-diff taps pa/pb, and flags vertices deep inside a discarded hole.
# Writes [peel, peel + buckle, deep_hole] into out_res (pre-allocated 3-element Array).
static func _displace_at(P: Vector3, ents: Array, way_cache: PackedVector3Array, reuse_way: bool, out_res: Array) -> void:
	var pout := Vector3.ZERO
	var bout := Vector3.ZERO
	var deep_hole := false
	for ei in ents.size():
		var E: Ent = ents[ei]
		if not reuse_way:
			way_cache[ei] = Vector3.ZERO
		if E.kind == K_SURFACE:
			continue
		var d := P - E.c
		var d2 := d.length_squared()
		if d2 > E.inf2 and (E.kind != K_HOLE or d2 > E.cutr2):
			continue
		var h := d.dot(E.n)
		if E.kind == K_HOLE:
			var want_peel := absf(E.bend) >= 0.05 and d2 <= E.cutr2 and h >= -E.R * 0.45 and h <= E.R * 0.8
			var want_buckle := d2 <= E.inf2 and h >= -E.R * 0.6 - E.depth and h <= E.R * 0.6 + E.depth
			if not want_peel and not want_buckle:
				continue
			var lx := d.dot(E.t1)
			var ly := d.dot(E.t2)
			var e := E.edge(lx, ly) if E.fours.is_empty() else E.near_edge(lx, ly)
			var deep := E.tess > 0.0 and e < -E.tess * 1.5
			if deep and d2 <= E.cutr2 and h >= -E.cut and h <= E.R * 0.8 + E.depth:
				deep_hole = true
			if want_peel and e < E.w:
				var r := sqrt(lx * lx + ly * ly)
				if r >= 1e-6:
					var a := atan2(ly, lx)
					var s := clampf(E.w - e, 0.0, E.w * 1.25)
					var rad := (E.t1 * lx + E.t2 * ly) / r
					if E.v2 == 0:
						var u0 := clampf(s / maxf(E.w, 1e-4), 0.0, 1.25)
						var curl := u0 * (0.30 + 0.70 * u0)
						var twist := 0.88 + 0.24 * _nz(P * (7.0 / maxf(E.R, 1e-3)) + Vector3(E.p[2], E.p[4], E.p[6]))
						var ang0 := clampf(E.bend * E.petal(a) * curl * twist, -1.35, 1.35)
						var lip_roll := maxf(0.0, u0 - 0.65) * E.th * 0.35
						pout += E.n * (s * sin(ang0) * 0.82 + lip_roll) + rad * (s * (1.0 - cos(ang0)) * 0.65)
					else:
						if not E.panes.is_empty():
							if reuse_way:
								var cached := way_cache[ei]
								if cached != Vector3.ZERO:
									rad = cached
								elif not deep:
									var wo := E.way_out(lx, ly)
									rad = E.t1 * wo.x + E.t2 * wo.y
							elif not deep:
								var wo := E.way_out(lx, ly)
								rad = E.t1 * wo.x + E.t2 * wo.y
								way_cache[ei] = rad
						var ang := E.bend * E.petal(a) * (s / E.w)
						pout += E.n * (s * sin(ang)) + rad * (s * (1.0 - cos(ang)))
			if want_buckle:
				var eb := maxf(e, 0.0)
				var ub := eb / (E.R * 1.4)
				if ub < 1.0:
					var nzv := _nz(P * (4.0 / E.R) + Vector3(E.p[6], E.p[7], E.p[0]))
					var amp := E.buckle * E.R * (1.0 - ub) * (1.0 - ub) * (0.6 + 0.4 * nzv) * (0.3 + 0.7 * smoothstep(0.0, E.w, eb))
					amp += E.buckle * E.R * 0.2 * sin(ub * 11.0 + nzv * 2.5) * (1.0 - ub)
					bout -= E.n * amp
			continue
		if d2 > E.inf2:
			continue
		if E.style != S_RAM and (h < -E.R * 0.6 - E.depth or h > E.R * 0.6 + E.depth):
			continue
		var lx := d.dot(E.t1)
		var ly := d.dot(E.t2)
		var r := sqrt(lx * lx + ly * ly)
		var nzv := _nz(P * (4.0 / E.R) + Vector3(E.p[6], E.p[7], E.p[0]))
		match E.kind:
			K_DENT:
				if E.style == S_RAM:
					var u3 := d.length() / E.R
					if u3 >= 1.0:
						continue
					var f3 := 1.0 - u3 * u3
					var rad_r := d - E.n * h
					var rl := rad_r.length()
					if rl > 1e-5:
						bout += (rad_r / rl) * E.depth * 0.8 * sin(h / E.R * 9.0 + nzv * 2.2) * f3 * minf(rl / (E.R * 0.12), 1.0)
					bout -= E.n * E.depth * f3 * f3 * (0.9 + 0.3 * nzv)
					bout += E.t1 * E.depth * 0.9 * f3 * f3 * f3 * (0.5 + 0.5 * sin(E.p[3]))
					bout -= E.n * E.depth * 0.2 * sin(lx / E.R * 11.0 + nzv * 1.5) * f3
					continue
				var u := r / E.R
				if u >= 1.0:
					continue
				var f := 1.0 - u * u
				var amp := E.depth * (f * f * (0.65 + 0.35 * nzv) + 0.22 * sin(u * 13.0 + nzv * 3.0) * (1.0 - u))
				bout -= E.n * amp
			K_SLOT:
				var raw_e := E.edge(lx, ly)
				var es := maxf(raw_e, 0.0)
				var u := es / E.w
				if u >= 2.5:
					continue
				var lip := -E.R * 0.22 if raw_e < 0.0 else E.R * 0.45 * exp(-u * u * 3.0) * (0.75 + 0.25 * nzv)
				var sag := E.R * 0.12 * smoothstep(0.4, 1.2, u) * (1.0 - smoothstep(1.2, 2.5, u))
				bout += E.n * (lip - sag)
			K_CRATER:
				var u := r / E.R
				if u >= 1.6:
					continue
				var bowl := 0.0
				if u < 1.0:
					var f := 1.0 - u * u
					bowl = E.depth * f * f * (0.8 + 0.2 * nzv)
					if E.wound_kind == 2:
						bowl = floorf(bowl / maxf(E.depth, 0.001) * 4.0) * E.depth * 0.25
				var rim := E.depth * 0.42 * exp(-pow((u - 1.0) / 0.2, 2.0)) * (0.7 + 0.5 * maxf(nzv, 0.0))
				var splash := E.depth * 0.15 * sin(atan2(ly, lx) * 7.0 + E.p[3]) * exp(-pow((u - 1.15) / 0.3, 2.0))
				bout -= E.n * (bowl - rim - splash)
			K_CLUSTER:
				for s in E.subs:
					var ex := lx - s.x
					var ey := ly - s.y
					var pr := absf(s.z)
					var u := sqrt(ex * ex + ey * ey) / (pr * 1.6)
					if u >= 1.0:
						continue
					var f := 1.0 - u * u
					var amp := E.depth * f * f * (pr / maxf(E.depth * 2.0, 1e-4))
					if E.style == S_ACID:
						amp -= pr * 0.18 * (0.5 + 0.5 * nzv) * f
					bout -= E.n * amp
	out_res[0] = pout
	out_res[1] = pout + bout
	out_res[2] = deep_hole


# Which entry removes the triangle whose centre is Q (-1: none).
static func removed_by(Q: Vector3, ents: Array) -> int:
	for i in ents.size():
		var E: Ent = ents[i]
		if not E.has_cut():
			continue
		var d := Q - E.c
		if d.length_squared() > E.cutr2:
			continue
		var h := d.dot(E.n)
		if h < -E.cut or h > E.R * 0.8 + E.depth:
			continue
		var lx := d.dot(E.t1)
		var ly := d.dot(E.t2)
		var e := E.edge(lx, ly)
		if e < 0.0:
			return i
		if E.kind == K_HOLE and E.bend > 0.3:
			var tw := maxf(E.w * (0.48 if E.v2 == 0 else 0.85), 1e-4)
			var tear_lim := (0.065 * (1.0 - e / tw) + 0.008) if E.v2 == 0 else (0.1 * (1.0 - e / tw) + 0.01)
			if e < tw and E.tear(atan2(ly, lx)) < tear_lim:
				return i
	return -1


# The cut entry whose torn ring holds P (-1: none).
static func owner_of(P: Vector3, ents: Array) -> int:
	var best := -1
	var bv := 1e9
	for i in ents.size():
		var E: Ent = ents[i]
		if not E.has_cut():
			continue
		var d := P - E.c
		if d.length_squared() > E.cutr2:
			continue
		var v := E.edge(d.dot(E.t1), d.dot(E.t2)) / maxf(E.w, 1e-4)
		if v < bv:
			bv = v
			best = i
	return best


# The cavity floor under skin point P of entry E: pushed in deepest inside the outline, meeting the skin at the ring.
static func cup_at(P: Vector3, E: Ent, ents: Array) -> Vector3:
	var d := P - E.c
	var e := E.edge(d.dot(E.t1), d.dot(E.t2))
	var deep := smoothstep(E.w * 0.9, -minf(E.R, E.w) * 0.45, e)
	var depth := E.recess_depth()
	var rubble := depth * 0.14 * _nz(P * (6.0 / maxf(E.R, 1e-3)) + Vector3(E.p[1], E.p[2], E.p[3])) * deep
	return P + buckle_at(P, ents) - E.n * (E.th + depth * deep + rubble)


# Does the triangle centred at Q lie under E's overlay skin?
static func _in_overlay(Q: Vector3, E: Ent) -> bool:
	if E.ov <= 0.0:
		return false
	var d := Q - E.c
	var h := d.dot(E.n)
	if absf(h) > E.ov * 0.6 + E.depth:
		return false
	# R416 V2: a tighter slab, so an overlay never reaches a twin pontoon or a stacked scute a little below the hit face
	if E.v2 >= 0 and absf(h) > maxf(maxf(E.R * 0.35, E.depth + E.th * 3.0), E.ov * 0.22):
		return false
	var lx := d.dot(E.t1)
	var ly := d.dot(E.t2)
	if E.kind == K_SLOT:
		var al := clampf(lx * E.dx + ly * E.dy, -E.hl, E.hl)
		var qx := lx - E.dx * al
		var qy := ly - E.dy * al
		return qx * qx + qy * qy < E.ov * E.ov
	return lx * lx + ly * ly < E.ov * E.ov


# Does triangle abc (centroid Q) reach into E's overlay? The centroid alone missed big plates under a small mark (r4).
static func _tri_in_overlay(a: Vector3, b: Vector3, c: Vector3, Q: Vector3, E: Ent, tn := Vector3.ZERO) -> bool:
	if E.ov <= 0.0:
		return false
	# R416 V2: only faces turned the way of the hit (normal within about 70 degrees), never the far side of a ring arc
	# or the inner face of a strut; tn is the triangle's summed vertex normals
	if E.v2 >= 0 and tn != Vector3.ZERO and tn.normalized().dot(E.n) < 0.35:
		return false
	if _in_overlay(Q, E) or _in_overlay(a, E) or _in_overlay(b, E) or _in_overlay(c, E):
		return true
	var reach := E.ov + E.hl
	var r2 := reach * reach
	if (a - E.c).length_squared() > r2 * 16.0 and (b - E.c).length_squared() > r2 * 16.0 and (c - E.c).length_squared() > r2 * 16.0:
		# a cheap reject unless the triangle is big enough to span the mark
		var ext := maxf((b - a).length(), maxf((c - b).length(), (a - c).length()))
		if ext < reach * 2.0:
			return false
	if _in_overlay(Marks.closest_on_tri(E.c, a, b, c), E):
		return true
	if E.kind == K_SLOT:
		return _in_overlay(Marks.closest_on_tri(E.c + E.dir * E.hl, a, b, c), E) or _in_overlay(Marks.closest_on_tri(E.c - E.dir * E.hl, a, b, c), E)
	return false


static func _closest_on_tri(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:   # for checks
	return Marks.closest_on_tri(p, a, b, c)


static func _seg_pt_d2(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-20), 0.0, 1.0)
	return (a + ab * t - p).length_squared()


# Should the edge pa-pb be split? Long against a mark's tess and within its treach. A pure function of the two end
# positions (in either order), so the triangles on both sides of an edge always agree and no crack opens.
static func _want_split(pa: Vector3, pb: Vector3, ents: Array, tess_min: float, lmin2 := 0.0) -> bool:
	var l2 := pa.distance_squared_to(pb)
	if l2 <= lmin2:
		return false
	for x in ents:
		var E: Ent = x
		var tl := maxf(E.tess, tess_min)
		if E.tess <= 0.0 or l2 <= tl * tl:
			continue
		var r2 := E.treach * E.treach
		if E.kind == K_SLOT:
			for k in 7:
				var sp := E.c + E.dir * E.hl * (float(k) / 3.0 - 1.0)
				if _seg_pt_d2(sp, pa, pb) < r2:
					return true
		elif _seg_pt_d2(E.c, pa, pb) < r2:
			if E.v2 == 0 and E.kind == K_HOLE:
				# Keep full fine tessellation across the sheared mouth and curled petal tips; grade smoothly
				# across the outer curl hinge and keep deep cut walls, removed interior, and far flat hull coarse.
				var da: Vector3 = pa - E.c
				var db: Vector3 = pb - E.c
				var nda: float = da.dot(E.n)
				var ndb: float = db.dot(E.n)
				var cut_lo: float = -maxf(E.cut, E.R * 0.6) - E.R * 0.15
				var cut_hi: float = E.R * 0.85 + E.depth
				if maxf(nda, ndb) < cut_lo or minf(nda, ndb) > cut_hi:
					continue
				var d: Vector3 = (da + db) * 0.5
				var nd: float = (nda + ndb) * 0.5
				var e: float = E.edge(d.dot(E.t1), d.dot(E.t2))
				var tl_sw: float = maxf(tl, E.R * 0.42)
				if nd >= -E.R * 0.50 and nd <= E.R * 0.85:
					if e >= -E.R * 0.22 and e <= E.w * 0.60:
						tl_sw = tl
					elif e > E.w * 0.60 and e <= E.w * 1.10:
						var frac: float = clampf((e - E.w * 0.60) / maxf(E.w * 0.50, 1e-4), 0.0, 1.0)
						tl_sw = maxf(tl, lerpf(E.tess, E.R * 0.32, frac))
				elif e >= -E.R * 0.22 and e <= E.R * 0.25:
					tl_sw = maxf(tl, E.R * 0.24)
				if l2 <= tl_sw * tl_sw:
					continue
			elif not E.panes.is_empty():
				# Issue 4134: reject off-plane skins and interior decks before outline checks; fine only along the outline
				var da: Vector3 = pa - E.c
				var db: Vector3 = pb - E.c
				var nda: float = da.dot(E.n)
				var ndb: float = db.dot(E.n)
				var cut_lo: float = -maxf(E.cut, E.R * 0.6) - E.R * 0.15
				var cut_hi: float = E.R * 0.85 + E.depth
				if maxf(nda, ndb) < cut_lo or minf(nda, ndb) > cut_hi:
					continue
				var m: Vector3 = (da + db) * 0.5
				if l2 <= E.R * E.R * 0.16 and absf(E.near_edge(m.dot(E.t1), m.dot(E.t2))) > E.R * 0.15:
					continue
			return true
	return false


const REFINE_MAX_TRIS := 20000
const REFINE_PASSES := 6


# Split the candidate triangles near marks until their edges are short enough (red-green templates on the edges that
# need it, so neighbours stay conforming). New vertices interpolate every attribute of the surface, so the vertex format
# and the materials stay as they were. Returns {} when nothing needed splitting.
static func _refine(arr: Array, P: PackedVector3Array, idx: PackedInt32Array, cand: PackedInt32Array, ents: Array,
		tess_min: float, cancel: HULL.GeometryCancel) -> Dictionary:
	var any := false
	for x in ents:
		if (x as Ent).tess > 0.0:
			any = true
			break
	if not any:
		return {}
	# the shortest edge any mark asks for: finer edges are rejected before looking at the marks (8K hulls are mostly fine)
	var lmin := 1e9
	for x in ents:
		var E: Ent = x
		if E.tess > 0.0:
			lmin = minf(lmin, maxf(E.tess, tess_min))
	var lmin2 := lmin * lmin
	var nv0 := P.size()
	# Child positions drive later passes. Other channels need only the ordered
	# parent pairs, including the original orientation for tangent W and IDs.
	var parents: Array[Vector2i] = []
	var P2 := P.duplicate()
	var I2 := idx.duplicate()
	var C2 := cand.duplicate()
	var mids := {}
	var queue: Array[int] = []
	for t: int in cand:
		queue.append(t)
	var added := 0
	var packed := perf6
	var marks := Marks.new(ents if packed else [])
	marks.ready_to_split(tess_min)
	for pass_i in REFINE_PASSES:
		if _cancelled(cancel):
			return {}
		if queue.is_empty() or added > REFINE_MAX_TRIS:
			break
		var nxt: Array[int] = []
		for t: int in queue:
			if added > REFINE_MAX_TRIS:
				break
			var i0 := I2[t * 3]
			var i1 := I2[t * 3 + 1]
			var i2 := I2[t * 3 + 2]
			if i0 == i1 or i1 == i2 or i0 == i2:
				continue
			var s01: bool
			var s12: bool
			var s20: bool
			if packed:
				var mask := marks.split_mask(P2[i0], P2[i1], P2[i2], lmin2)
				if mask == 0:
					continue
				s01 = (mask & 1) != 0
				s12 = (mask & 2) != 0
				s20 = (mask & 4) != 0
			else:
				s01 = _want_split(P2[i0], P2[i1], ents, tess_min, lmin2)
				s12 = _want_split(P2[i1], P2[i2], ents, tess_min, lmin2)
				s20 = _want_split(P2[i2], P2[i0], ents, tess_min, lmin2)
			var ns := int(s01) + int(s12) + int(s20)
			if ns == 0:
				continue
			var at := t * 3
			var tail := I2.size()
			I2.resize(tail + 3 * ns)
			if ns == 3:
				var m01 := _mid(P2, parents, mids, i0, i1)
				var m12 := _mid(P2, parents, mids, i1, i2)
				var m20 := _mid(P2, parents, mids, i2, i0)
				I2[at + 1] = m01
				I2[at + 2] = m20
				I2[tail] = m01
				I2[tail + 1] = i1
				I2[tail + 2] = m12
				I2[tail + 3] = m20
				I2[tail + 4] = m12
				I2[tail + 5] = i2
				I2[tail + 6] = m01
				I2[tail + 7] = m12
				I2[tail + 8] = m20
			else:
				# Rotate to put the split edge(s) first, preserving winding.
				var a := i0
				var b := i1
				var c := i2
				if (ns == 1 and s12) or (ns == 2 and not s01):
					a = i1
					b = i2
					c = i0
				elif (ns == 1 and s20) or (ns == 2 and not s12):
					a = i2
					b = i0
					c = i1
				var mab := _mid(P2, parents, mids, a, b)
				if ns == 1:
					I2[at] = a
					I2[at + 1] = mab
					I2[at + 2] = c
					I2[tail] = mab
					I2[tail + 1] = b
					I2[tail + 2] = c
				else:
					var mbc := _mid(P2, parents, mids, b, c)
					I2[at] = mab
					I2[at + 1] = b
					I2[at + 2] = mbc
					I2[tail] = a
					I2[tail + 1] = mab
					I2[tail + 2] = mbc
					I2[tail + 3] = a
					I2[tail + 4] = mbc
					I2[tail + 5] = c
			nxt.append(t)
			for j in ns:
				var child := tail / 3 + j
				C2.append(child)
				nxt.append(child)
			added += ns
		queue = nxt
	if added == 0:
		return {}
	var A := arr.duplicate()
	for k in Mesh.ARRAY_MAX:
		if k == Mesh.ARRAY_INDEX or is_same(A[k], null):
			continue
		if _cancelled(cancel) or not _extend_channel(A, k, nv0, parents):
			return {}
	return {"arr": A, "P": P2, "idx": I2, "cand": C2}


static func _mid(P2: PackedVector3Array, parents: Array[Vector2i], mids: Dictionary, ia: int, ib: int) -> int:
	var key := Vector2i(mini(ia, ib), maxi(ia, ib))
	var got: Variant = mids.get(key)
	if got is int:
		return int(got)
	var ni := P2.size()
	P2.append((P2[ia] + P2[ib]) * 0.5)
	parents.append(Vector2i(ia, ib))
	mids[key] = ni
	return ni


# Bind and grow a private typed channel once. Read each already-rounded, normalized
# parent back from that channel so later passes see exactly the same intermediate values.
static func _extend_channel(A: Array, k: int, n: int, parents: Array[Vector2i]) -> bool:
	var src: Variant = A[k]
	var total := n + parents.size()
	if src is PackedVector3Array:
		var v: PackedVector3Array = (src as PackedVector3Array).duplicate()
		if v.size() != n: return false
		v.resize(total)
		for j in parents.size():
			var p := parents[j]
			var m := (v[p.x] + v[p.y]) * 0.5
			if k == Mesh.ARRAY_NORMAL and m.length_squared() > 1e-12:
				m = m.normalized()
			v[n + j] = m
		A[k] = v
	elif src is PackedVector2Array:
		var v: PackedVector2Array = (src as PackedVector2Array).duplicate()
		if v.size() != n: return false
		v.resize(total)
		for j in parents.size():
			var p := parents[j]
			v[n + j] = (v[p.x] + v[p.y]) * 0.5
		A[k] = v
	elif src is PackedColorArray:
		var v: PackedColorArray = (src as PackedColorArray).duplicate()
		if v.size() != n: return false
		v.resize(total)
		for j in parents.size():
			var p := parents[j]
			v[n + j] = v[p.x].lerp(v[p.y], 0.5)
		A[k] = v
	elif src is PackedFloat32Array:
		var v: PackedFloat32Array = (src as PackedFloat32Array).duplicate()
		if v.is_empty() or v.size() % n != 0: return false
		var width := v.size() / n
		v.resize(total * width)
		for j in parents.size():
			var a := parents[j].x * width
			var b := parents[j].y * width
			var dest := (n + j) * width
			for q in width:
				v[dest + q] = (v[a + q] + v[b + q]) * 0.5
			if k == Mesh.ARRAY_TANGENT and width == 4:
				var tv := Vector3(v[dest], v[dest + 1], v[dest + 2])
				if tv.length_squared() > 1e-12:
					tv = tv.normalized()
				v[dest] = tv.x
				v[dest + 1] = tv.y
				v[dest + 2] = tv.z
				v[dest + 3] = v[a + 3]
		A[k] = v
	elif src is PackedByteArray:
		var v: PackedByteArray = (src as PackedByteArray).duplicate()
		if v.is_empty() or v.size() % n != 0: return false
		var width := v.size() / n
		v.resize(total * width)
		for j in parents.size():
			for q in width:
				v[(n + j) * width + q] = v[parents[j].x * width + q]
		A[k] = v
	elif src is PackedInt32Array:
		var v: PackedInt32Array = (src as PackedInt32Array).duplicate()
		if v.is_empty() or v.size() % n != 0: return false
		var width := v.size() / n
		v.resize(total * width)
		for j in parents.size():
			for q in width:
				v[(n + j) * width + q] = v[parents[j].x * width + q]
		A[k] = v
	else:
		return false
	return true


# ---------------------------------------------------------------- the worker

class Part:
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var opos := PackedVector3Array()     # overlay skin
	var onrm := PackedVector3Array()
	var ocol := PackedColorArray()
	var cup_f := PackedVector3Array()
	var cup_o := PackedVector3Array()


static func _tri(pt: Part, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, want: Vector3, col: Color) -> void:
	# Godot's front faces wind clockwise: the geometric cross product points away from the wanted normal
	var cr := (b - a).cross(c - a)
	if cr.length_squared() <= 1e-12:
		return
	if cr.dot(want) > 0.0:
		var t := b
		b = c
		c = t
		var tn := nb
		nb = nc
		nc = tn
	pt.pos.append(a)
	pt.pos.append(b)
	pt.pos.append(c)
	pt.nrm.append(na)
	pt.nrm.append(nb)
	pt.nrm.append(nc)
	pt.col.append(col)
	pt.col.append(col)
	pt.col.append(col)


static func _otri(pt: Part, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, want: Vector3, col: Color) -> void:
	if (b - a).cross(c - a).dot(want) > 0.0:
		var t := b
		b = c
		c = t
		var tn := nb
		nb = nc
		nc = tn
	pt.opos.append(a)
	pt.opos.append(b)
	pt.opos.append(c)
	pt.onrm.append(na)
	pt.onrm.append(nb)
	pt.onrm.append(nc)
	pt.ocol.append(col)
	pt.ocol.append(col)
	pt.ocol.append(col)


static func _quad(pt: Part, a: Vector3, b: Vector3, c: Vector3, d: Vector3, nrm: Vector3, col: Color) -> void:
	_tri(pt, a, b, c, nrm, nrm, nrm, nrm, col)
	_tri(pt, a, c, d, nrm, nrm, nrm, nrm, col)


static func _qk(p: Vector3, q: float) -> Vector3i:
	return Vector3i(roundi(p.x / q), roundi(p.y / q), roundi(p.z / q))


# Pack a canonical undirected quantized edge into a 63-bit non-negative int (0 heap allocations) when coordinates fit
# within +/-4095 steps and edge delta within +/-127 steps; falls back to [ka, kb] outside that range (never collides).
static func _edge_key_v(ka: Vector3i, kb: Vector3i) -> Variant:
	if kb < ka:
		var tmp := ka
		ka = kb
		kb = tmp
	var ax := ka.x + 4096
	var ay := ka.y + 4096
	var az := ka.z + 4096
	var dx := kb.x - ka.x + 128
	var dy := kb.y - ka.y + 128
	var dz := kb.z - ka.z + 128
	if ((ax | ay | az) & ~8191) == 0 and ((dx | dy | dz) & ~255) == 0:
		return (ax << 50) | (ay << 37) | (az << 24) | (dx << 16) | (dy << 8) | dz
	return [ka, kb]


static func _dir_edge_key_v(ka: Vector3i, kb: Vector3i) -> Variant:
	var ax := ka.x + 4096
	var ay := ka.y + 4096
	var az := ka.z + 4096
	var dx := kb.x - ka.x + 128
	var dy := kb.y - ka.y + 128
	var dz := kb.z - ka.z + 128
	if ((ax | ay | az) & ~8191) == 0 and ((dx | dy | dz) & ~255) == 0:
		return (ax << 50) | (ay << 37) | (az << 24) | (dx << 16) | (dy << 8) | dz
	return [ka, kb]


static func _edge_key(a: Vector3, b: Vector3, q: float) -> Variant:
	return _edge_key_v(_qk(a, q), _qk(b, q))


# Issue 4313: what stops a rebuild's meshes. A cancelled job drops everything; a ship that died keeps the arrays, which are
# all its death cut reads, and has no use for the meshes (the dying hull stays as it is drawn).
class RebuildCancel extends HULL.GeometryCancel:
	var _arrays_only := false

	func skip_meshes() -> void:
		_mutex.lock()
		_arrays_only = true
		_mutex.unlock()

	func no_meshes() -> bool:
		_mutex.lock()
		var answer := _cancelled or _arrays_only
		_mutex.unlock()
		return answer


class RebuildWork extends RefCounted:
	# The worker owns these until the ship joins the task. It never writes into the inputs.
	var surface_cache: Dictionary
	var out: Dictionary
	var cancel := RebuildCancel.new()
	# Keep the previous pass's large CPU buffers alive until its successor runs.
	# Mesh resources, scene nodes and the drawn surface snapshot stay on main.
	var retired_buffers: Array = []

	func retire(previous: Dictionary) -> void:
		for key in ["parts", "skin_a", "inside_a"]:
			if previous.has(key):
				retired_buffers.append(previous[key])

	# Serialize the handoff with GeometryCancel.stop(), including cancellation during the last mesh upload.
	func publish(result: Dictionary) -> void:
		cancel._mutex.lock()
		if not cancel._cancelled:
			out = result
		cancel._mutex.unlock()


static func rebuild(work: RebuildWork, job: Dictionary) -> void:
	work.retired_buffers.clear()
	work.publish(compute(job, work.surface_cache, work.cancel))


static func _cancelled(cancel: HULL.GeometryCancel) -> bool:
	return not is_same(cancel, null) and cancel.stopped()


# Hash only the surfaces this job touches, on copies owned by the worker and reusable for the next rebuild.
static func _prepare_surfaces(surfs: Array, ents: Array, cell: float, cache: Dictionary,
		cancel: HULL.GeometryCancel, margin := 0.0) -> PackedInt32Array:
	var active := PackedInt32Array()
	var reach: Array[float] = []
	for e: Ent in ents:
		# Keep the original displacement allowance, plus slot ends, open edges,
		# overlay depth and the weld tolerance even on zero-thickness plates.
		var r := maxf(sqrt(e.inf2) + e.ov, maxf(sqrt(e.cutr2), e.treach + e.hl))
		r = maxf(r, Vector2(e.ov + e.hl, e.ov * 0.6 + absf(e.depth)).length())
		reach.append(r + e.th + margin + 1e-5)
	for k in surfs.size():
		if _cancelled(cancel):
			return active
		var sd: Dictionary = surfs[k]
		if bool(sd.get("interior", false)):
			continue
		var aabb: AABB = sd["aabb"]
		var coarse := int(sd.get("n", 1)) > 1
		for i in ents.size():
			var e: Ent = ents[i]
			if not aabb.grow(reach[i]).has_point(e.c):
				continue
			if coarse:
				aabb = PROXY.surface_box(sd)
				coarse = false
				if not aabb.grow(reach[i]).has_point(e.c):
					continue
			if not cache.has(k):
				var prepared := sd.duplicate()
				prepared["aabb"] = aabb
				_prepare_surface(prepared, cell)
				cache[k] = prepared
			else:
				var existing: Dictionary = cache[k]
				var st_v: Variant = existing.get("stand")
				if st_v is PROXY.Stand and not (st_v as PROXY.Stand).live:
					var st_new: PROXY.Stand = PROXY.stand_for(existing, existing["P"] as PackedVector3Array, existing["idx"] as PackedInt32Array)
					if not is_same(st_new, null):
						existing["stand"] = st_new
			active.append(k)
			break
	return active


const SW_BEVEL_WELD := 0.00001


static func _sw_tri_exact(pt: Part, a: Vector3, b: Vector3, c: Vector3, want: Vector3, col: Color) -> void:
	var gn: Vector3 = (c - a).cross(b - a)
	var nrm: Vector3 = want
	if gn.length_squared() > 1e-12:
		var gdir: Vector3 = gn.normalized()
		if nrm.length_squared() < 1e-8 or gdir.dot(nrm) <= 0.25:
			nrm = gdir
	elif nrm.length_squared() < 1e-8:
		nrm = Vector3.UP
	pt.pos.append(a)
	pt.pos.append(b)
	pt.pos.append(c)
	pt.nrm.append(nrm)
	pt.nrm.append(nrm)
	pt.nrm.append(nrm)
	pt.col.append(col)
	pt.col.append(col)
	pt.col.append(col)


static func _sw_skin_tri_exact(pt: Part, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, col: Color) -> void:
	pt.pos.append(a)
	pt.pos.append(b)
	pt.pos.append(c)
	pt.nrm.append(na)
	pt.nrm.append(nb)
	pt.nrm.append(nc)
	pt.col.append(col)
	pt.col.append(col)
	pt.col.append(col)


static func _sw_quad_exact(pt: Part, a: Vector3, b: Vector3, c: Vector3, d: Vector3, want: Vector3, col: Color) -> void:
	# (a -> b) follows the kept outer hull triangle's CW boundary, with (d, c) stepped inward along -na/-nb:
	# (a, d, c) and (a, c, b) wind clockwise facing into the breach opening with opposite diagonal directions.
	_sw_tri_exact(pt, a, d, c, want, col)
	_sw_tri_exact(pt, a, c, b, want, col)


# Issue 2966 polish: pre-accumulate Sunward 3-strip forged-bevel offsets per welded rim endpoint so every
# adjacent rim edge reuses the exact same (hi, lo) bevel vertices with zero split bevel corners, splitting
# degree-4+ bowtie/pinch vertices into manifold (in, out) sector pairs so no lip edge exceeds incidence 2.
static func _emit_sunward_rim(sw_edges: Array[Dictionary], ents: Array, parts: Array) -> void:
	var n_raw: int = sw_edges.size()
	var e_own := PackedInt32Array()
	var e_a := PackedVector3Array()
	var e_b := PackedVector3Array()
	var e_na := PackedVector3Array()
	var e_nb := PackedVector3Array()
	var e_a2 := PackedVector3Array()
	var e_b2 := PackedVector3Array()
	var e_en := PackedVector3Array()
	var e_inw := PackedVector3Array()
	var e_bhi := PackedVector3Array()
	var e_blo := PackedVector3Array()
	var e_th := PackedFloat32Array()
	var grp_na := PackedVector3Array()
	var grp_th := PackedFloat32Array()
	var grp_in: Array[PackedInt32Array] = []
	var grp_out: Array[PackedInt32Array] = []
	var buckets := {}
	for ei_raw: int in n_raw:
		var ed: Dictionary = sw_edges[ei_raw]
		var own: int = int(ed["own"])
		var E: Ent = ents[own]
		var a: Vector3 = ed["a"]
		var b: Vector3 = ed["b"]
		var na: Vector3 = ed["na"]
		var nb: Vector3 = ed["nb"]
		var kc: Vector3 = ed["kc"]
		if not a.is_finite() or not b.is_finite() or not na.is_finite() or not nb.is_finite() or not kc.is_finite():
			continue
		var en: Vector3 = na + nb
		en = en.normalized() if en.length_squared() > 1e-8 else na
		var a2: Vector3 = a - na * E.th
		var b2: Vector3 = b - nb * E.th
		var mid: Vector3 = (a + b) * 0.5
		var inw: Vector3 = mid - kc
		inw = (inw - en * inw.dot(en)).normalized()
		var rag: float = 0.24 + 0.26 * absf(_nz(mid * (11.0 / maxf(E.R, 1e-3))))
		var bulge_hi: Vector3 = inw * E.th * (0.20 + rag * 0.45)
		var bulge_lo: Vector3 = inw * E.th * (0.34 + rag * 0.55)
		var ei: int = e_own.size()
		e_own.append(own)
		e_a.append(a)
		e_b.append(b)
		e_na.append(na)
		e_nb.append(nb)
		e_a2.append(a2)
		e_b2.append(b2)
		e_en.append(en)
		e_inw.append(inw)
		e_bhi.append(bulge_hi)
		e_blo.append(bulge_lo)
		e_th.append(E.th)
		for side: int in 2:
			var p: Vector3 = a if side == 0 else b
			var pn: Vector3 = na if side == 0 else nb
			var key: Vector3i = _qk(p, SW_BEVEL_WELD)
			var list := PackedInt32Array()
			if buckets.has(key):
				list = buckets[key]
			var found: int = -1
			for li: int in list.size():
				var gi: int = list[li]
				if grp_na[gi].dot(pn) >= -0.25 and absf(grp_th[gi] - E.th) <= 1e-4:
					found = gi
					break
			if found < 0:
				found = grp_na.size()
				grp_na.append(pn)
				grp_th.append(E.th)
				grp_in.append(PackedInt32Array())
				grp_out.append(PackedInt32Array())
				list.append(found)
				buckets[key] = list
			if side == 0:
				var gl: PackedInt32Array = grp_out[found]
				gl.append(ei)
				grp_out[found] = gl
			else:
				var gl: PackedInt32Array = grp_in[found]
				gl.append(ei)
				grp_in[found] = gl
	var n_edges: int = e_own.size()
	var e_ia := PackedInt32Array()
	var e_ib := PackedInt32Array()
	e_ia.resize(n_edges)
	e_ib.resize(n_edges)
	var sw_a := PackedVector3Array()
	var sw_a2 := PackedVector3Array()
	var sw_na := PackedVector3Array()
	var sw_en := PackedVector3Array()
	var sw_inw := PackedVector3Array()
	var sw_bhi := PackedVector3Array()
	var sw_blo := PackedVector3Array()
	var sw_own := PackedInt32Array()
	var sw_cnt := PackedInt32Array()
	var sw_hi := PackedVector3Array()
	var sw_lo := PackedVector3Array()
	var used_bevel_keys := {}
	var n_grps: int = grp_na.size()
	for gi: int in n_grps:
		var ins: PackedInt32Array = grp_in[gi]
		var outs: PackedInt32Array = grp_out[gi]
		var ni: int = ins.size()
		var no: int = outs.size()
		var pair_in := PackedInt32Array()
		var pair_out := PackedInt32Array()
		if ni <= 1 and no <= 1:
			pair_in.append(ins[0] if ni == 1 else -1)
			pair_out.append(outs[0] if no == 1 else -1)
		elif ni == 2 and no == 2:
			var i0: int = ins[0]
			var i1: int = ins[1]
			var o0: int = outs[0]
			var o1: int = outs[1]
			var s_same: float = (e_inw[i0].dot(e_inw[o0]) + e_inw[i1].dot(e_inw[o1])) * 2.0 + (e_nb[i0].dot(e_na[o0]) + e_nb[i1].dot(e_na[o1])) * 0.5
			var s_swap: float = (e_inw[i0].dot(e_inw[o1]) + e_inw[i1].dot(e_inw[o0])) * 2.0 + (e_nb[i0].dot(e_na[o1]) + e_nb[i1].dot(e_na[o0])) * 0.5
			if s_swap > s_same:
				pair_in.append(i0); pair_out.append(o1)
				pair_in.append(i1); pair_out.append(o0)
			else:
				pair_in.append(i0); pair_out.append(o0)
				pair_in.append(i1); pair_out.append(o1)
		else:
			var used_in := PackedByteArray()
			var used_out := PackedByteArray()
			used_in.resize(ni)
			used_out.resize(no)
			var n_pairs: int = mini(ni, no)
			for _pk: int in n_pairs:
				var best_ii: int = -1
				var best_oi: int = -1
				var best_sc: float = -INF
				for ii: int in ni:
					if used_in[ii] != 0:
						continue
					var ei_in: int = ins[ii]
					for oi: int in no:
						if used_out[oi] != 0:
							continue
						var ei_out: int = outs[oi]
						var sc: float = e_inw[ei_in].dot(e_inw[ei_out]) * 2.0 + e_nb[ei_in].dot(e_na[ei_out]) * 0.5
						if sc > best_sc:
							best_sc = sc
							best_ii = ii
							best_oi = oi
				if best_ii < 0 or best_oi < 0:
					break
				used_in[best_ii] = 1
				used_out[best_oi] = 1
				pair_in.append(ins[best_ii])
				pair_out.append(outs[best_oi])
			for ii: int in ni:
				if used_in[ii] == 0:
					pair_in.append(ins[ii])
					pair_out.append(-1)
			for oi: int in no:
				if used_out[oi] == 0:
					pair_in.append(-1)
					pair_out.append(outs[oi])
		for pi_local: int in pair_in.size():
			var ei_in: int = pair_in[pi_local]
			var ei_out: int = pair_out[pi_local]
			var sum_a := Vector3.ZERO
			var sum_a2 := Vector3.ZERO
			var sum_en := Vector3.ZERO
			var sum_inw := Vector3.ZERO
			var sum_bhi := Vector3.ZERO
			var sum_blo := Vector3.ZERO
			var first_na := Vector3.UP
			var own_pick: int = 0
			var cnt: int = 0
			var pi: int = sw_cnt.size()
			if ei_out >= 0:
				sum_a += e_a[ei_out]
				sum_a2 += e_a2[ei_out]
				sum_en += e_na[ei_out]
				sum_inw += e_inw[ei_out]
				sum_bhi += e_bhi[ei_out]
				sum_blo += e_blo[ei_out]
				first_na = e_na[ei_out]
				own_pick = e_own[ei_out]
				cnt += 1
				e_ia[ei_out] = pi
			if ei_in >= 0:
				sum_a += e_b[ei_in]
				sum_a2 += e_b2[ei_in]
				sum_en += e_nb[ei_in]
				sum_inw += e_inw[ei_in]
				sum_bhi += e_bhi[ei_in]
				sum_blo += e_blo[ei_in]
				if cnt == 0:
					first_na = e_nb[ei_in]
					own_pick = e_own[ei_in]
				cnt += 1
				e_ib[ei_in] = pi
			var inv: float = 1.0 / float(cnt)
			var avg_a: Vector3 = sum_a * inv
			var avg_a2: Vector3 = sum_a2 * inv
			var base_hi: Vector3 = avg_a.lerp(avg_a2, 0.32) + sum_bhi * inv
			var base_lo: Vector3 = avg_a.lerp(avg_a2, 0.72) + sum_blo * inv
			var hi_pos: Vector3 = base_hi
			var lo_pos: Vector3 = base_lo
			var hi_key: Vector3i = _qk(hi_pos, SW_BEVEL_WELD)
			var lo_key: Vector3i = _qk(lo_pos, SW_BEVEL_WELD)
			# Ensure sibling sectors never collapse onto any previously accepted welded bevel slot.
			if used_bevel_keys.has(hi_key) or used_bevel_keys.has(lo_key):
				var sep_dir: Vector3 = (e_b[ei_out] - e_a[ei_out]) if ei_out >= 0 else (e_a[ei_in] - e_b[ei_in])
				sep_dir -= first_na * sep_dir.dot(first_na)
				if sep_dir.length_squared() < 1e-12:
					sep_dir = first_na.cross(Vector3.UP if absf(first_na.y) < 0.9 else Vector3.RIGHT)
				var t1: Vector3 = sep_dir.normalized()
				var t2: Vector3 = first_na.cross(t1)
				t2 = t2.normalized() if t2.length_squared() > 1e-12 else t1
				var max_attempts: int = used_bevel_keys.size() * 2 + 32
				for attempt: int in range(1, max_attempts + 1):
					var ring: float = float(1 + ((attempt - 1) >> 2)) * (SW_BEVEL_WELD * 4.0)
					var quad_i: int = (attempt - 1) & 3
					var offset := Vector3.ZERO
					if quad_i == 0:
						offset = t1 * ring
					elif quad_i == 1:
						offset = -t1 * ring
					elif quad_i == 2:
						offset = t2 * ring
					else:
						offset = -t2 * ring
					hi_pos = base_hi + offset
					lo_pos = base_lo + offset
					hi_key = _qk(hi_pos, SW_BEVEL_WELD)
					lo_key = _qk(lo_pos, SW_BEVEL_WELD)
					if not used_bevel_keys.has(hi_key) and not used_bevel_keys.has(lo_key):
						break
			used_bevel_keys[hi_key] = true
			used_bevel_keys[lo_key] = true
			sw_a.append(sum_a)
			sw_a2.append(sum_a2)
			sw_na.append(first_na)
			sw_en.append(sum_en)
			sw_inw.append(sum_inw)
			sw_bhi.append(sum_bhi)
			sw_blo.append(sum_blo)
			sw_own.append(own_pick)
			sw_cnt.append(cnt)
			sw_hi.append(hi_pos)
			sw_lo.append(lo_pos)
	var n_pts: int = sw_cnt.size()
	for ei: int in n_edges:
		var own: int = e_own[ei]
		var E: Ent = ents[own]
		var pt: Part = parts[own]
		var a: Vector3 = e_a[ei]
		var b: Vector3 = e_b[ei]
		var a2: Vector3 = e_a2[ei]
		var b2: Vector3 = e_b2[ei]
		var en: Vector3 = e_en[ei]
		var inw: Vector3 = e_inw[ei]
		var a_hi: Vector3 = sw_hi[e_ia[ei]]
		var b_hi: Vector3 = sw_hi[e_ib[ei]]
		var a_lo: Vector3 = sw_lo[e_ia[ei]]
		var b_lo: Vector3 = sw_lo[e_ib[ei]]
		var mid: Vector3 = (a + b) * 0.5
		var nz_v: float = 0.5 + 0.5 * _nz(mid * 9.0 / maxf(E.R, 1e-3))
		var col_out := Color(PART_LIP, clampf(0.22 + 0.20 * nz_v, 0.0, 1.0), 0, 1)
		var col_mid := Color(PART_LIP, clampf(0.62 + 0.32 * nz_v, 0.0, 1.0), 0, 1)
		var col_in := Color(PART_LIP, clampf(0.16 + 0.18 * nz_v, 0.0, 1.0), 0, 1)
		_sw_quad_exact(pt, a, b, b_hi, a_hi, (inw * 0.8 + en * 0.6).normalized(), col_out)
		_sw_quad_exact(pt, a_hi, b_hi, b_lo, a_lo, inw, col_mid)
		_sw_quad_exact(pt, a_lo, b_lo, b2, a2, (inw * 0.8 - en * 0.6).normalized(), col_in)
	# Close crease inner-bevel joins where one welded lower bevel vertex meets distinct inner-skin endpoints
	# (a2_1 != a2_2) across a hull crease, orienting each closing miter triangle directly from the emitted
	# directed half-edges (lo -> a2 outgoing on side 0, b2 -> lo incoming on side 1) so shared edges cancel.
	var first_k2: Array[Vector3i] = []
	first_k2.resize(n_pts)
	var has_k2 := PackedByteArray()
	has_k2.resize(n_pts)
	var split_pts := PackedByteArray()
	split_pts.resize(n_pts)
	var any_split := false
	for ei: int in n_edges:
		for side: int in 2:
			var pi: int = e_ia[ei] if side == 0 else e_ib[ei]
			var p2: Vector3 = e_a2[ei] if side == 0 else e_b2[ei]
			var k2: Vector3i = _qk(p2, SW_BEVEL_WELD)
			if has_k2[pi] == 0:
				has_k2[pi] = 1
				first_k2[pi] = k2
			elif first_k2[pi] != k2:
				split_pts[pi] = 1
				any_split = true
	if not any_split:
		return
	var split_k2 := {}
	var split_p2 := {}
	var split_cnt := {}
	var split_dir := {}
	for ei: int in n_edges:
		for side: int in 2:
			var pi: int = e_ia[ei] if side == 0 else e_ib[ei]
			if split_pts[pi] == 0:
				continue
			var p2: Vector3 = e_a2[ei] if side == 0 else e_b2[ei]
			var k2: Vector3i = _qk(p2, SW_BEVEL_WELD)
			# Inner-strip quad emits directed edge (lo -> a2) for side 0 (+1) and (b2 -> lo) for side 1 (-1).
			var hdir: int = 1 if side == 0 else -1
			var klist: Array[Vector3i] = []
			var plist := PackedVector3Array()
			var clist := PackedInt32Array()
			var dlist := PackedInt32Array()
			if split_k2.has(pi):
				klist = split_k2[pi]
				plist = split_p2[pi]
				clist = split_cnt[pi]
				dlist = split_dir[pi]
			var found: int = -1
			for ki: int in klist.size():
				if klist[ki] == k2:
					found = ki
					break
			if found < 0:
				klist.append(k2)
				plist.append(p2)
				clist.append(1)
				dlist.append(hdir)
				split_k2[pi] = klist
				split_p2[pi] = plist
				split_cnt[pi] = clist
				split_dir[pi] = dlist
			else:
				clist[found] += 1
				dlist[found] += hdir
				split_cnt[pi] = clist
				split_dir[pi] = dlist
	for pi_key in split_p2:
		var pi: int = int(pi_key)
		var plist: PackedVector3Array = split_p2[pi]
		var clist: PackedInt32Array = split_cnt[pi]
		var dlist: PackedInt32Array = split_dir[pi]
		var in_p2 := PackedVector3Array()
		var out_p2 := PackedVector3Array()
		for ki: int in clist.size():
			if (clist[ki] & 1) == 0:
				continue
			if dlist[ki] < 0:
				in_p2.append(plist[ki])
			elif dlist[ki] > 0:
				out_p2.append(plist[ki])
		var n_in: int = in_p2.size()
		var n_out: int = out_p2.size()
		if n_in == 0 or n_out == 0:
			continue
		var inv: float = 1.0 / float(sw_cnt[pi])
		var avg_a: Vector3 = sw_a[pi] * inv
		var avg_en: Vector3 = sw_en[pi]
		avg_en = avg_en.normalized() if avg_en.length_squared() > 1e-8 else sw_na[pi]
		var avg_inw: Vector3 = sw_inw[pi]
		avg_inw = avg_inw.normalized() if avg_inw.length_squared() > 1e-8 else Vector3.ZERO
		var want: Vector3 = (avg_inw * 0.8 - avg_en * 0.6).normalized()
		if want.length_squared() < 1e-8:
			want = -avg_en
		var lo: Vector3 = sw_lo[pi]
		var own: int = sw_own[pi]
		var E: Ent = ents[own]
		var pt: Part = parts[own]
		var nz_v: float = 0.5 + 0.5 * _nz(avg_a * 9.0 / maxf(E.R, 1e-3))
		var col_in := Color(PART_LIP, clampf(0.16 + 0.18 * nz_v, 0.0, 1.0), 0, 1)
		var used_out := PackedByteArray()
		used_out.resize(n_out)
		for ii: int in n_in:
			var p2_in: Vector3 = in_p2[ii]
			var best_oi: int = -1
			var best_d2: float = INF
			for oi: int in n_out:
				if used_out[oi] != 0:
					continue
				var d2: float = p2_in.distance_squared_to(out_p2[oi])
				if d2 < best_d2:
					best_d2 = d2
					best_oi = oi
			if best_oi < 0:
				break
			used_out[best_oi] = 1
			var p2_out: Vector3 = out_p2[best_oi]
			# Miter (lo, p2_in, p2_out) emits (lo -> p2_in) opposing (p2_in -> lo) and (p2_out -> lo) opposing (lo -> p2_out).
			var tri_n: Vector3 = (p2_out - lo).cross(p2_in - lo)
			var nrm: Vector3 = tri_n.normalized() if tri_n.length_squared() > 1e-12 else want
			_sw_tri_exact(pt, lo, p2_in, p2_out, nrm, col_in)


# Issue 4134: the broken edge of chitin (Chorus) and obsidian (Eclipse), in place of one flat strip drawn twice. Every
# point of it is worked out from the rim point alone, so the next edge round the hole meets it with no gap.
# Chitin is a rounded lip: the shell swells into the opening and turns under. Obsidian is knapped: a short upper chip and
# a longer lower one, each taking its own bite, in flat faces that catch the light one by one.
const RIM_CHITIN := [[0.0, 0.0], [0.14, 0.30], [0.50, 0.46], [0.86, 0.28], [1.0, 0.0]]   # [depth, swell], in thicknesses


static func _rim_inw(E: Ent, at: Vector3, nm: Vector3) -> Vector3:
	var d := at - E.c
	var wo := E.way_out(d.dot(E.t1), d.dot(E.t2))
	var inw := -(E.t1 * wo.x + E.t2 * wo.y)
	inw = inw - nm * inw.dot(nm)
	return inw.normalized() if inw.length_squared() > 1e-8 else Vector3.ZERO


# The points down through the broken edge at one rim point; nrm gets the rounded lip's normals (empty on obsidian).
static func _rim_row(E: Ent, at: Vector3, nm: Vector3, nrm: PackedVector3Array, inw: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	if E.v2 == 3:
		var swell := 0.85 + 0.3 * _nz(at * (6.0 / maxf(E.R, 1e-3)))
		for s: Array in RIM_CHITIN:
			out.append(at - nm * (E.th * float(s[0])) + inw * (E.th * float(s[1]) * swell))
			nrm.append((nm * (1.0 - 2.0 * float(s[0])) + inw * (0.35 + 2.0 * float(s[1]))).normalized())
		return out
	var bite := absf(_nz(at * (9.0 / maxf(E.R, 1e-3)) + Vector3(E.p[1], E.p[2], E.p[3])))
	var deep := absf(_nz(at * (7.0 / maxf(E.R, 1e-3)) + Vector3(E.p[4], E.p[0], E.p[6])))
	out.append(at)
	out.append(at - nm * (E.th * (0.18 + 0.18 * bite)) + inw * (E.th * (0.16 + 0.22 * bite)))
	out.append(at - nm * (E.th * (0.60 + 0.18 * deep)) + inw * (E.th * (0.30 + 0.26 * deep)))
	out.append(at - nm * E.th)
	return out


static func _broken_rim(pt: Part, E: Ent, a: Vector3, b: Vector3, na: Vector3, nb: Vector3, kc: Vector3) -> void:
	var sa := PackedVector3Array()
	var sb := PackedVector3Array()
	var inw_a := _rim_inw(E, a, na)
	var inw_b := _rim_inw(E, b, nb)
	var ra := _rim_row(E, a, na, sa, inw_a)
	var rb := _rim_row(E, b, nb, sb, inw_b)
	var mid := (a + b) * 0.5
	var n_mid := na + nb
	n_mid = n_mid.normalized() if n_mid.length_squared() > 1e-8 else E.n
	# Local inward opening normal across edge a-b, strictly perpendicular to the skin normal (zero upward bias).
	var e_tan := (b - a)
	e_tan = e_tan - n_mid * e_tan.dot(n_mid)
	var edge_inw := mid - kc
	edge_inw = edge_inw - n_mid * edge_inw.dot(n_mid)
	if e_tan.length_squared() > 1e-12:
		var et := e_tan.normalized()
		edge_inw = edge_inw - et * edge_inw.dot(et)
	var inw_mid := edge_inw
	if inw_mid.length_squared() <= 1e-8:
		inw_mid = inw_a + inw_b
		inw_mid = inw_mid - n_mid * inw_mid.dot(n_mid)
	if inw_mid.length_squared() <= 1e-8:
		inw_mid = _rim_inw(E, mid, n_mid)
	if inw_mid.length_squared() <= 1e-8:
		var to_c := E.c - mid
		inw_mid = to_c - n_mid * to_c.dot(n_mid)
	if inw_mid.length_squared() > 1e-8:
		inw_mid = inw_mid.normalized()
	var tone := 0.5 + 0.5 * _nz(mid * 9.0 / maxf(E.R, 1e-3))
	for k in ra.size() - 1:
		var flat := (rb[k] - ra[k]).cross(ra[k + 1] - ra[k]) + (rb[k + 1] - ra[k + 1]).cross(rb[k + 1] - rb[k])
		if flat.length_squared() <= 1e-12:
			continue
		flat = flat.normalized()
		if sa.is_empty():
			var col_e := Color(PART_LIP, clampf(tone + 0.25 * float(k - 1), 0.0, 1.0), 0, 1)
			var c1 := (rb[k] - ra[k]).cross(rb[k + 1] - ra[k])
			if c1.length_squared() > 1e-12:
				var n1 := c1.normalized()
				if inw_mid.length_squared() > 1e-8 and n1.dot(inw_mid) < 0.0:
					n1 = -n1
				_tri(pt, ra[k], rb[k], rb[k + 1], n1, n1, n1, n1, col_e)
			var c2 := (rb[k + 1] - ra[k]).cross(ra[k + 1] - ra[k])
			if c2.length_squared() > 1e-12:
				var n2 := c2.normalized()
				if inw_mid.length_squared() > 1e-8 and n2.dot(inw_mid) < 0.0:
					n2 = -n2
				_tri(pt, ra[k], rb[k + 1], ra[k + 1], n2, n2, n2, n2, col_e)
		else:
			var want := sa[k] + sb[k] + sa[k + 1] + sb[k + 1]
			if want.length_squared() > 1e-12:
				if flat.dot(want) < 0.0:
					flat = -flat
			elif inw_mid.length_squared() > 1e-8 and flat.dot(inw_mid) < 0.0:
				flat = -flat
			var col := Color(PART_LIP, tone, 0, 1)
			var w1 := sa[k] + sb[k] + sb[k + 1]
			var w2 := sa[k] + sb[k + 1] + sa[k + 1]
			_tri(pt, ra[k], rb[k], rb[k + 1], sa[k], sb[k], sb[k + 1], w1 if w1.length_squared() > 1e-12 else flat, col)
			_tri(pt, ra[k], rb[k + 1], ra[k + 1], sa[k], sb[k + 1], sa[k + 1], w2 if w2.length_squared() > 1e-12 else flat, col)


# Rebuilt surfaces (and the plates torn out of them) keep the custom channel formats as well as the bytes.
const CUSTOM_FORMATS := (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) \
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)


# Phase 5E-C: pure value-data spot clearance check so the breach worker can resolve deferred place_hole() calls
# without touching scene nodes.
static func _clear_spot_data(p: Vector3, R: float, feet: Array, doors: Array, v2: bool) -> bool:
	for f in feet:
		var c: Vector3 = f[0]
		if Vector2(p.x - c.x, p.z - c.z).length() < float(f[1]) + R * 1.15 - 1e-4:
			return false
	if v2:
		for b in doors:
			if (b as AABB).grow(R * 1.15).has_point(p):
				return false
	return true


static func _resolve_pending_ents(job: Dictionary, ents: Array) -> Dictionary:
	var any_pending := false
	for x in ents:
		if not (x as Ent).pending_spec.is_empty():
			any_pending = true
			break
	if not any_pending:
		return {}
	var hull: Variant = job.get("hull")
	var feet: Array = job.get("clear_feet", [])
	var doors: Array = job.get("clear_doors", [])
	var v2: bool = bool(job.get("v2_on", true))
	var resolved_map := {}
	var out: Array = []
	for x in ents:
		var e: Ent = x
		if e.pending_spec.is_empty():
			out.append(e)
			continue
		var spec: Dictionary = e.pending_spec
		var wv: Dictionary = spec["wv"]
		var r: Ent = place_hole(hull, spec["c"] as Vector3, spec["n"] as Vector3, float(spec["R"]),
			float(spec["seed_v"]), String(spec["faction"]), int(spec["style"]), int(spec["fallback_style"]), wv)
		if r.has_cut() and not _clear_spot_data(r.c, r.R, feet, doors, v2):
			if bool(spec.get("optional", false)):
				resolved_map[e] = null
				continue
			r = crater(spec["c"] as Vector3, spec["n"] as Vector3, float(spec["R"]) * 0.6, float(spec["R"]) * 0.12,
				float(spec["seed_v"]), S_DENT)
			r.v2 = int(wv.get("kind", 0))
		r.t0 = e.t0
		r.sec = e.sec
		r.wound_kind = e.wound_kind
		r.look = e.look
		r.wt = e.wt
		r.section_damage = e.section_damage
		resolved_map[e] = r
		out.append(r)
	return {"ents": cap_holes(out), "map": resolved_map}


# job: {surfs: [{arrays, xf, aabb}], ents, q (weld size), cell (grid cell), ovl (overlay lift)}. Returns {surfs: [new
# arrays or null], parts: [Part per entry], ms}.
static func compute(job: Dictionary, surface_cache: Dictionary = {}, cancel: HULL.GeometryCancel = null) -> Dictionary:
	if _cancelled(cancel):
		return {}
	var t_ms := Time.get_ticks_msec()
	var ents: Array = job["ents"]
	var resolved := _resolve_pending_ents(job, ents)
	if not resolved.is_empty():
		ents = resolved["ents"]
	var q: float = job["q"]
	var parts: Array = []
	for e in ents:
		parts.append(Part.new())
	var surfs: Array = job["surfs"]
	var cell := float(job.get("cell", 1.0))
	var active := _prepare_surfaces(surfs, ents, cell, surface_cache, cancel, q + absf(float(job.get("ovl", 0.02))))
	var out_s: Array = []
	out_s.resize(surfs.size())
	var out_lods: Array = []
	out_lods.resize(surfs.size())
	var edges := {}
	var torn := _owed_plates(surfs, ents, bool(job.get("organic", false)))   # issue 4188: the skin each new hole tears out
	var sprof := {}   # issue 3080: where the surface pass went (ms), for the probes
	for k: int in active:
		if _cancelled(cancel):
			return {}
		var lods_k := {}
		out_s[k] = _surface(surface_cache[k], ents, parts, edges, q, cell, float(job.get("ovl", 0.02)), q * 8.0, cancel, sprof, k << 32, lods_k, torn)
		out_lods[k] = lods_k
	if _cancelled(cancel):
		return {}
	var t_surf := Time.get_ticks_msec() - t_ms
	# the cut edge: the skin's thickness along every edge between a kept and a removed triangle
	var sw_edges: Array[Dictionary] = []
	for key in edges:
		var ed: Dictionary = edges[key]
		if int(ed.get("k", 0)) < 1 or int(ed.get("r", 0)) < 1:
			continue
		var own: int = int(ed["own"])
		var E: Ent = ents[own]
		if E.v2 == 0:
			sw_edges.append(ed)
			continue
		var pt: Part = parts[own]
		var a: Vector3 = ed["a"]
		var b: Vector3 = ed["b"]
		var na: Vector3 = ed["na"]
		var nb: Vector3 = ed["nb"]
		var a2 := a - na * E.th
		var b2 := b - nb * E.th
		if E.v2 == 4:
			# Issue 4048 R2: only the outer glass skin's cut edge gets a lip. An inner-wall or rib-underside edge (its
			# normals facing in or sideways) would extrude out through the stained glass, so it gets none. The kept lip
			# drops straight in along the wound axis by one glass pane, deriving its normal directly from the extruded
			# quad and skipping edges parallel to E.n that would collapse to zero area.
			if na.dot(E.n) <= 0.25 or nb.dot(E.n) <= 0.25:
				continue
			var gth := minf(E.th * 0.45, E.R * 0.08)
			if gth <= 1e-7:
				continue
			var edge_cross := (b - a).cross(E.n)
			if edge_cross.length() <= maxf(E.R * 1e-4, 1e-7):
				continue
			var lip_n := edge_cross.normalized()
			var mid_g := (a + b) * 0.5
			var to_open := E.c - mid_g
			to_open -= E.n * to_open.dot(E.n)
			if to_open.length_squared() > 1e-12:
				if lip_n.dot(to_open) < 0.0:
					lip_n = -lip_n
			else:
				var fallback_inw: Vector3 = mid_g - (ed["kc"] as Vector3)
				if lip_n.dot(fallback_inw) < 0.0:
					lip_n = -lip_n
			a2 = a - E.n * gth
			b2 = b - E.n * gth
			var col_g := Color(PART_LIP, 0.5 + 0.5 * _nz(mid_g * 9.0 / maxf(E.R, 1e-3)), 0, 1)
			_quad(pt, a, b, b2, a2, lip_n, col_g)
			_quad(pt, a, b, b2, a2, -lip_n, col_g)
			continue
		var mid := (a + b) * 0.5
		var inw: Vector3 = mid - (ed["kc"] as Vector3)
		inw = (inw - na * inw.dot(na)).normalized()
		var col := Color(PART_LIP, 0.5 + 0.5 * _nz(mid * 9.0 / maxf(E.R, 1e-3)), 0, 1)
		if E.v2 >= 1 and E.v2 <= 2:
			# Issue 2966 r6: a metal cut edge is bevelled, not one flat strip: the torn face bulges a little into the
			# opening between the outer and inner skin, so the plate's thickness catches light from both sides.
			var bulge := inw * E.th * 0.3
			var am := (a + a2) * 0.5 + bulge
			var bm := (b + b2) * 0.5 + bulge
			_quad(pt, a, b, bm, am, (inw + na).normalized(), col)
			_quad(pt, am, bm, b2, a2, (inw - na).normalized(), col)
			continue
		_broken_rim(pt, E, a, b, na, nb, ed["kc"] as Vector3)
	if not sw_edges.is_empty():
		_emit_sunward_rim(sw_edges, ents, parts)
	var hull: Variant = job.get("hull")
	var authored := bool((hull as Object).get("authored")) if hull is Object else false
	var organic := bool(job.get("organic", false))
	var flat := bool(job.get("flat", false))
	var wound_kind := int(job.get("wound_kind", 0))
	for i in ents.size():
		var E: Ent = ents[i]
		if E.walls and E.style != S_BREACH and not E.through and not organic and not authored:
			_walls(parts[i], E)
		if E.kind == K_HOLE and not authored and not E.thin_shear and E.v2 != 4:
			_throat(parts[i], E, wound_kind)
		elif E.style == S_PATCH and not flat and wound_kind != 2:
			# Issue 4048: rejoined glass keeps its fine scar on the skin, without a raised weld patch.
			_patch(parts[i], E, hull)
	# conduits and spines (they read the hull's triangle mesh only), then every mesh, all here on the worker: the main
	# thread only swaps them in (r3 showed the 8K barge's rebuild costing a long frame when the meshes were built there)
	var t_edges := Time.get_ticks_msec() - t_ms
	var ends_by: Array = []
	var r := RandomNumberGenerator.new()
	for i in ents.size():
		if _cancelled(cancel):
			return {}
		var E: Ent = ents[i]
		r.seed = int(E.seed_v * 1000.0) + 5
		var ends: Array = []
		if E.v2 >= 0 and E.kind == K_HOLE:
			ends = dress(hull, parts[i], E, r)   # R416 5.2: the faction's own mouth dressing replaces the pipes
		elif E.kind == K_HOLE and E.style != S_BREACH and E.conduits and not organic:
			ends = conduits(hull, parts[i], E, ents, r)
		elif E.kind == K_CLUSTER and E.style == S_ACID and E.look != "thorn":
			spines(hull, parts[i], E, E.dir, r)
		ends_by.append([ends, r.state])
	var t_parts := Time.get_ticks_msec() - t_ms
	var mesh_src := {}
	var groups := {}
	if _cancelled(cancel):
		return {}
	for k in surfs.size():
		var sd_k: Dictionary = surfs[k]
		var key: int = int(sd_k["mid"])
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(k)
	for key in groups:
		if _cancelled(cancel):
			return {}
		var ks: Array = groups[key]
		var any := false
		for k: int in ks:
			if not is_same(out_s[k], null):
				any = true
		var sd0: Dictionary = surfs[int(ks[0])]
		if not any or int(sd0["n"]) != ks.size():
			continue
		var src: Array = []
		for k: int in ks:
			var sd: Dictionary = surfs[k]
			var fmt := int(sd["fmt"])
			var out_k: Variant = out_s[k]
			var lods_entry := {}
			if not is_same(out_k, null):
				if out_lods[k] is Dictionary:
					lods_entry = out_lods[k] as Dictionary
			else:
				var orig_lods: Variant = sd.get("lods")
				if orig_lods is Dictionary:
					lods_entry = orig_lods as Dictionary
			src.append([out_k if not is_same(out_k, null) else sd["arrays"], fmt & (Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES | CUSTOM_FORMATS), sd["mat"], lods_entry])
		mesh_src[key] = src
	var inside_a: Variant = _merged(ents, parts, false)
	var skin_a: Variant = _merged(ents, parts, true)
	var res := {"surfs": out_s, "parts": parts, "ends": ends_by, "mesh_src": mesh_src, "inside_a": inside_a, "skin_a": skin_a}
	if not resolved.is_empty():
		res["resolved_ents"] = resolved["ents"]
		res["resolved_map"] = resolved["map"]
	if not torn.is_empty():
		res["plates"] = _torn_plates(torn, ents, q, cancel)
	# the meshes are made here on the worker when the renderer allows it (r3: on the main thread the 8K barge's rebuild
	# cost a long frame); a headless run makes them in apply instead (G2: the headless renderer cannot build meshes on a
	# worker thread, which errored bot runs)
	if bool(job.get("mesh_on_worker", true)):
		build_meshes(res, cancel)
	# where the time went (ms from the start): surfaces, cut edges and walls, conduits and spines, then the meshes
	res["ms"] = Time.get_ticks_msec() - t_ms
	res["phases"] = [t_surf, t_edges, t_parts]
	res["surface_ms"] = sprof
	return res


# Turn a rebuild's arrays into meshes (once: on the worker, or in apply on the main thread). A job that is stopped part way
# leaves no "meshes", and the gate says so for every surface: before its wait and after it (issue 4313).
static func build_meshes(res: Dictionary, cancel: HULL.GeometryCancel = null) -> void:
	if res.has("meshes"):
		return
	var meshes := {}
	# Issue 4188: the plates torn out of the new holes upload in the same loop, under string keys (the hull's are ints).
	var plates: Array = res.get("plates", [])
	var mesh_src: Dictionary = (res.get("mesh_src", {}) as Dictionary).duplicate()
	for i in plates.size():
		mesh_src["plate%d" % i] = plates[i]["src"]
	var stopped := Callable()
	if cancel is RebuildCancel:
		stopped = (cancel as RebuildCancel).no_meshes
	elif not is_same(cancel, null):
		stopped = cancel.stopped
	for key in mesh_src:
		var am := ArrayMesh.new()
		var entries: Array = mesh_src[key]
		for e: Array in entries:
			var lods: Dictionary = e[3] as Dictionary if e.size() > 3 and e[3] is Dictionary else {}
			var arrays: Array = e[0]
			if not UPLOAD_GATE.enter(UPLOAD_GATE.bytes_of(arrays), stopped):
				return
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods, int(e[1]))
			am.surface_set_material(am.get_surface_count() - 1, e[2])
		meshes[key] = am
	var walls := _mesh_of(res.get("inside_a"), stopped)
	if stopped.is_valid() and stopped.call():
		return
	var lips := _mesh_of(res.get("skin_a"), stopped)
	if stopped.is_valid() and stopped.call():
		return
	for i in plates.size():
		plates[i]["mesh"] = meshes["plate%d" % i]
		meshes.erase("plate%d" % i)
	res["meshes"] = meshes
	res["inside"] = walls
	res["skin"] = lips


# Null for no arrays, and for a job stopped before or during the wait.
static func _mesh_of(arr, stopped := Callable()) -> ArrayMesh:
	if is_same(arr, null) or not UPLOAD_GATE.enter(UPLOAD_GATE.bytes_of(arr), stopped):
		return null
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, custom_flags())
	return am


# A surface's triangle corners: its index array, or its vertices in turn when it has none.
static func _corners(arr: Array) -> PackedInt32Array:
	var idx := PackedInt32Array()
	var idx_raw: Variant = arr[Mesh.ARRAY_INDEX]
	if idx_raw is PackedInt32Array:
		idx = idx_raw
	if idx.is_empty():
		idx.resize((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
		for i in idx.size():
			idx[i] = i
	return idx


# Issue 4952: make what the first wound on this surface asks for (its tight box and its stand-in) before the first hit.
# Runs on a worker, and never writes the ship's own row.
static func warm_surface(sd: Dictionary) -> void:
	PROXY.surface_box(sd)
	var idx := _corners(sd["arrays"] as Array)
	if PROXY.wants(idx.size() / 3):
		PROXY.stocked(sd, idx, true)


# Cache the ship-frame positions and triangle grid once per touched surface.
static func _prepare_surface(sd: Dictionary, cell: float) -> void:
	var arr: Array = sd["arrays"]
	var xf: Transform3D = sd["xf"]
	var P: PackedVector3Array = xf * (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	var idx := _corners(arr)
	# Bet D (issue 3080): a dense surface asks its light stand-in where the work is, instead of a cell grid
	if PROXY.wants(idx.size() / 3):
		sd["P"] = P
		sd["idx"] = idx
		var st: PROXY.Stand = PROXY.stand_for(sd, P, idx)
		if not is_same(st, null):
			sd["stand"] = st
			return
		sd.erase("stand")
	# Every triangle goes into each cell its box overlaps, up to 64 cells. Larger plates go in the always-check list:
	# a plate's centroid can be cells away from a mark that still touches the plate (r4, r13).
	var grid := {}
	var big := PackedInt32Array()
	for t in idx.size() / 3:
		var a0 := P[idx[t * 3]] / cell
		var a1 := P[idx[t * 3 + 1]] / cell
		var a2 := P[idx[t * 3 + 2]] / cell
		var lo := Vector3i(floori(minf(a0.x, minf(a1.x, a2.x))), floori(minf(a0.y, minf(a1.y, a2.y))), floori(minf(a0.z, minf(a1.z, a2.z))))
		var hi := Vector3i(floori(maxf(a0.x, maxf(a1.x, a2.x))), floori(maxf(a0.y, maxf(a1.y, a2.y))), floori(maxf(a0.z, maxf(a1.z, a2.z))))
		var span := (hi - lo) + Vector3i.ONE
		if span.x * span.y * span.z > 64:
			big.append(t)
			continue
		for gx in range(lo.x, hi.x + 1):
			for gy in range(lo.y, hi.y + 1):
				for gz in range(lo.z, hi.z + 1):
					var key := Vector3i(gx, gy, gz)
					if not grid.has(key):
						grid[key] = []
					(grid[key] as Array).append(t)
	sd["P"] = P
	sd["idx"] = idx
	sd["grid"] = grid
	sd["big"] = big


# Statically typed mark views for PROXY.gather (issue 3250: zero dynamic Variant ops on worker threads).
static func _proxy_marks(ents: Array) -> Array[PROXY.Mark]:
	var out: Array[PROXY.Mark] = []
	out.resize(ents.size())
	for ei in ents.size():
		var E: Ent = ents[ei]
		var m := PROXY.Mark.new()
		m.c = E.c
		m.n = E.n
		m.t1 = E.t1
		m.t2 = E.t2
		m.R = E.R
		m.inf2 = E.inf2
		m.cutr2 = E.cutr2
		m.ov = E.ov
		m.hl = E.hl
		m.depth = E.depth
		m.th = E.th
		m.tess = E.tess
		m.treach = E.treach
		m.dx = E.dx
		m.dy = E.dy
		m.kind = E.kind
		m.v2 = E.v2
		m.has_cut = E.has_cut()
		out[ei] = m
	return out


# Reproduce grid visits (mark, x, y, z, ascending triangle, then big plates).
# This order controls the split cap, floating-point face sums and the FIRST visit
# to each welded edge. The latter decides which Sunward bevel gets a contested slot,
# independently of which triangle ultimately contributes that edge's geometry.
static func _grid_order_subset(P: PackedVector3Array, idx: PackedInt32Array, rcand: PackedInt32Array,
		ents: Array, cell: float) -> PackedInt32Array:
	var sorted := rcand.duplicate()
	sorted.sort()
	var grid := {}
	var big := PackedInt32Array()
	var has_grid := false
	var g_min := Vector3i.ZERO
	var g_max := Vector3i.ZERO
	for t: int in sorted:
		var a0 := P[idx[t * 3]] / cell
		var a1 := P[idx[t * 3 + 1]] / cell
		var a2 := P[idx[t * 3 + 2]] / cell
		var lo := Vector3i(floori(minf(a0.x, minf(a1.x, a2.x))), floori(minf(a0.y, minf(a1.y, a2.y))), floori(minf(a0.z, minf(a1.z, a2.z))))
		var hi := Vector3i(floori(maxf(a0.x, maxf(a1.x, a2.x))), floori(maxf(a0.y, maxf(a1.y, a2.y))), floori(maxf(a0.z, maxf(a1.z, a2.z))))
		var span := (hi - lo) + Vector3i.ONE
		if span.x * span.y * span.z > 64:
			big.append(t)
			continue
		if not has_grid:
			g_min = lo
			g_max = hi
			has_grid = true
		else:
			g_min = Vector3i(mini(g_min.x, lo.x), mini(g_min.y, lo.y), mini(g_min.z, lo.z))
			g_max = Vector3i(maxi(g_max.x, hi.x), maxi(g_max.y, hi.y), maxi(g_max.z, hi.z))
		for gx in range(lo.x, hi.x + 1):
			for gy in range(lo.y, hi.y + 1):
				for gz in range(lo.z, hi.z + 1):
					var key := Vector3i(gx, gy, gz)
					if not grid.has(key):
						grid[key] = []
					(grid[key] as Array).append(t)
	var seen := {}
	var ordered := PackedInt32Array()
	if has_grid:
		var cell_seen := {}
		for ei in ents.size():
			var E: Ent = ents[ei]
			var rr := maxf(sqrt(E.inf2), E.ov + E.hl) + cell
			var lo := (E.c - Vector3.ONE * rr) / cell
			var hi := (E.c + Vector3.ONE * rr) / cell
			var x0 := maxi(floori(lo.x), g_min.x)
			var x1 := mini(floori(hi.x), g_max.x)
			var y0 := maxi(floori(lo.y), g_min.y)
			var y1 := mini(floori(hi.y), g_max.y)
			var z0 := maxi(floori(lo.z), g_min.z)
			var z1 := mini(floori(hi.z), g_max.z)
			if x0 > x1 or y0 > y1 or z0 > z1:
				continue
			for cx in range(x0, x1 + 1):
				for cy in range(y0, y1 + 1):
					for cz in range(z0, z1 + 1):
						var key := Vector3i(cx, cy, cz)
						if cell_seen.has(key) or not grid.has(key):
							continue
						cell_seen[key] = true
						var bucket: Array = grid[key]
						for t: int in bucket:
							if not seen.has(t):
								seen[t] = true
								ordered.append(t)
	for t: int in big:
		if not seen.has(t):
			seen[t] = true
			ordered.append(t)
	return ordered


const HALO_SLICE := 32   # still patches in one halo slice (PROXY.LEAF triangles each); a smaller halo never leaves the caller


# Displace the skin near the damage, mark removed triangles zero-area and collect cavities and overlay skins.
# Issue 4961: the scorch halo over the still patches reads only the untouched hull, so a worker with cut lanes to spare runs
# it in slices beside the rest of the surface, all in one batch. The caller claims work too and waits only for helpers that
# have started, so a full pool cannot lock it. With no lane it is one pass and then the rest, as before.
static func _surface(sd: Dictionary, ents: Array, parts: Array, edges: Dictionary, q: float, cell: float,
		ovl: float, tess_min: float, cancel: HULL.GeometryCancel, prof := {}, tbase := 0, out_lods := {}, torn := {}):
	var t_us := Time.get_ticks_usec()
	var arr: Array = sd["arrays"]
	var xf: Transform3D = sd["xf"]
	var P: PackedVector3Array = sd["P"]
	var idx: PackedInt32Array = sd["idx"]
	var N := PackedVector3Array()
	var n_raw: Variant = arr[Mesh.ARRAY_NORMAL]
	if n_raw is PackedVector3Array:
		N = n_raw
	var nt := idx.size() / 3
	var cand := PackedInt32Array()
	var lists: Array = [ents]
	var maps: Array = [PackedInt32Array(range(ents.size()))]
	var tl := PackedInt32Array()
	# issue 3080: the stand-in's per-triangle flags and per-list overlay answers (empty on the grid path: test everything)
	var tf := PackedByteArray()
	var lin: Array = []
	var still := PackedInt32Array()
	var stand: PROXY.Stand = sd.get("stand") as PROXY.Stand
	var g := {}
	if not is_same(stand, null):
		g = PROXY.gather(stand, ents, tess_min, float(sd.get("stand_slack", 0.0)), _proxy_marks(ents))
		still = g["still"]
		lists = g["lists"]
		maps = g["maps"]
		lin = g["lin"]
	else:
		var grid: Dictionary = sd["grid"]
		var big_t: PackedInt32Array = sd["big"]
		var tmark := PackedByteArray()
		tmark.resize(nt)
		# which marks reach each grid cell (r5: an 8K hull's damaged region holds tens of thousands of vertices, and testing
		# every one against all 20 or so marks cost seconds; each triangle now only meets the marks of its own cell)
		var cell_ents := {}
		for ei in ents.size():
			var E: Ent = ents[ei]
			var rr := maxf(sqrt(E.inf2), E.ov + E.hl) + cell
			var lo := (E.c - Vector3.ONE * rr) / cell
			var hi := (E.c + Vector3.ONE * rr) / cell
			for cx in range(floori(lo.x), floori(hi.x) + 1):
				for cy in range(floori(lo.y), floori(hi.y) + 1):
					for cz in range(floori(lo.z), floori(hi.z) + 1):
						var key := Vector3i(cx, cy, cz)
						if not grid.has(key):
							continue
						if not cell_ents.has(key):
							cell_ents[key] = PackedInt32Array()
						var ce: PackedInt32Array = cell_ents[key]
						ce.append(ei)
						cell_ents[key] = ce
		# per triangle, the index of its cell's mark list (-2: all marks, for a triangle in several cells' reach)
		tl.resize(nt)
		for key in cell_ents:
			var ce: PackedInt32Array = cell_ents[key]
			var sub: Array = []
			for ei: int in ce:
				sub.append(ents[ei])
			var li := lists.size()
			lists.append(sub)
			maps.append(ce)
			var cell_tris: Array = grid[key]
			for t: int in cell_tris:
				if tmark[t] == 0:
					tmark[t] = 1
					cand.append(t)
					tl[t] = li
				elif tl[t] != li:
					tl[t] = 0
		# the big plates meet every mark (the overlay and vertex tests reject the far ones cheaply)
		for t: int in big_t:
			if tmark[t] == 0:
				tmark[t] = 1
				cand.append(t)
			tl[t] = 0
		g = {"cand": cand, "lists": lists, "maps": maps, "tl": tl, "tf": tf, "lin": lin}
	t_us = PROXY.lap(prof, "gather", t_us)
	var nb: Basis = xf.basis.inverse().transposed()
	var patches := still.size() / 2
	var nh := mini(patches / HALO_SLICE, 64)
	var lanes := 0
	var death: Script = null
	if nh > 0 and not PROXY.serial and WorkerThreadPool.get_caller_task_id() >= 0:
		death = load("res://fx/fx_death.gd") as Script   # not preloaded: fx_death preloads this file
		if not is_same(death, null):
			lanes = int(death.call("_reserve_cut_lanes", nh, true))
	if lanes <= 0:
		if patches > 0:
			_still_overlays(stand, still, lists, maps, lin, parts, P, idx, N, nb, ovl, xf)
		PROXY.lap(prof, "still", t_us)
		return _surface_moved(sd, g, ents, parts, edges, q, cell, ovl, tess_min, cancel, prof, tbase, out_lods, torn)
	# Each slice fills parts of its own. Only the rest of the surface writes the shared ones, past where base marks them now.
	var base := PackedInt32Array()
	for pt_v: Variant in parts:
		base.append(0 if is_same(pt_v, null) else (pt_v as Part).opos.size())
	var halo: Array[Array] = []
	for k in nh:
		var own: Array = []
		own.resize(parts.size())
		halo.append(own)
	var done: Array = [null, t_us]   # the rest's answer, and when it was ready
	var work := func(i: int) -> void:
		if i == 0:
			done[0] = _surface_moved(sd, g, ents, parts, edges, q, cell, ovl, tess_min, cancel, prof, tbase, out_lods, torn)
			done[1] = Time.get_ticks_usec()
		elif not _cancelled(cancel):
			var at := PROXY.slice_of(patches, nh, i - 1)
			_still_overlays(stand, still.slice(at.x * 2, at.y * 2), lists, maps, lin, halo[i - 1], P, idx, N, nb, ovl, xf)
	death.call("_run_cut_batch", work, nh + 1, lanes, "wound halo")
	_join_halo(parts, base, halo)
	PROXY.lap(prof, "still", int(done[1]))   # only the wait the halo added
	prof["halo_slices"] = int(prof.get("halo_slices", 0)) + nh
	return done[0]


# Put the halo slices' skin into each part at base, in slice order: ahead of what the rest of this surface added there, and
# after every earlier surface's, as one pass leaves it.
static func _join_halo(parts: Array, base: PackedInt32Array, halo: Array[Array]) -> void:
	for ei in parts.size():
		var skin := Part.new()
		var any := false
		for own: Array in halo:
			var src_v: Variant = own[ei]
			if is_same(src_v, null):
				continue
			any = true
			var src: Part = src_v as Part
			skin.opos.append_array(src.opos)
			skin.onrm.append_array(src.onrm)
			skin.ocol.append_array(src.ocol)
		if not any:
			continue
		var dst := _part_of(parts, ei)
		var at := base[ei]
		skin.opos.append_array(dst.opos.slice(at))
		skin.onrm.append_array(dst.onrm.slice(at))
		skin.ocol.append_array(dst.ocol.slice(at))
		dst.opos.resize(at)
		dst.onrm.resize(at)
		dst.ocol.resize(at)
		dst.opos.append_array(skin.opos)
		dst.onrm.append_array(skin.onrm)
		dst.ocol.append_array(skin.ocol)


# The rest of a surface, where marks move or cut it. g: what _surface gathered. Null when nothing changes.
static func _surface_moved(sd: Dictionary, g: Dictionary, ents: Array, parts: Array, edges: Dictionary, q: float, cell: float,
		ovl: float, tess_min: float, cancel: HULL.GeometryCancel, prof: Dictionary, tbase: int, out_lods: Dictionary, torn: Dictionary):
	var cand: PackedInt32Array = g["cand"]
	if cand.is_empty():
		return null
	var t_us := Time.get_ticks_usec()
	var arr: Array = sd["arrays"]
	var xf: Transform3D = sd["xf"]
	var P: PackedVector3Array = sd["P"]
	var idx: PackedInt32Array = sd["idx"]
	var N := PackedVector3Array()
	var n_raw: Variant = arr[Mesh.ARRAY_NORMAL]
	if n_raw is PackedVector3Array:
		N = n_raw
	var orig_nv := P.size()
	var nv := orig_nv
	var nt := idx.size() / 3
	var has_n := N.size() == nv
	var lists: Array = g["lists"]
	var maps: Array = g["maps"]
	var tl: PackedInt32Array = g["tl"]
	var tf: PackedByteArray = g["tf"]
	var lin: Array = g["lin"]
	var stand: PROXY.Stand = sd.get("stand") as PROXY.Stand
	# split the big triangles near cutting and denting marks first, so a hole smaller than a plate can still be cut
	var rcand_in := cand
	if not is_same(stand, null):
		var has_sw_cut := false
		for x in ents:
			var E_sw: Ent = x
			if E_sw.v2 == 0 and E_sw.has_cut():
				has_sw_cut = true
				break
		if has_sw_cut:
			# Sunward contested bevel slots depend on grid visit order of cut/refine faces; keep non-cut faces in Morton order.
			var sw_ord := PackedInt32Array()
			var sw_rest := PackedInt32Array()
			for t: int in cand:
				if (tf[t] & (PROXY.F_CUT | PROXY.F_REFINE)) != 0:
					sw_ord.append(t)
				else:
					sw_rest.append(t)
			if not sw_ord.is_empty():
				sw_ord = _grid_order_subset(P, idx, sw_ord, ents, cell)
			rcand_in = PackedInt32Array()
			for t: int in sw_ord:
				if (tf[t] & PROXY.F_REFINE) != 0:
					rcand_in.append(t)
			cand = sw_ord
			if not sw_rest.is_empty():
				cand.append_array(sw_rest)
		else:
			# Non-Sunward / non-cut rebuilds already have spatially ordered leaves from PROXY.Stand; order only F_REFINE.
			rcand_in = PackedInt32Array()
			for t: int in cand:
				if (tf[t] & PROXY.F_REFINE) != 0:
					rcand_in.append(t)
			if not rcand_in.is_empty():
				rcand_in = _grid_order_subset(P, idx, rcand_in, ents, cell)
	t_us = PROXY.lap(prof, "order", t_us)
	var rf: Dictionary = _refine(arr, P, idx, rcand_in, ents, tess_min, cancel) if not rcand_in.is_empty() else {}
	if _cancelled(cancel):
		return null
	if not rf.is_empty():
		arr = rf["arr"]
		P = rf["P"]
		idx = rf["idx"]
		if has_n:
			N = arr[Mesh.ARRAY_NORMAL] as PackedVector3Array
		nv = P.size()
		nt = idx.size() / 3
		var old_nt := tl.size()
		tl.resize(nt)
		for t in range(old_nt, nt):
			tl[t] = 0
		if not is_same(stand, null):
			# issue 3080: a split triangle stays inside its patch, so it keeps the patch's marks; the new ones meet all
			var rc: PackedInt32Array = rf["cand"]
			cand.append_array(rc.slice(rcand_in.size()))
			tf.resize(nt)
			for t in range(old_nt, nt):
				tf[t] = PROXY.F_NEAR | PROXY.F_CUT
		else:
			cand = rf["cand"]
			# the split triangles meet every mark (a split triangle came from a big one, near several)
			for t: int in cand:
				if t < old_nt and tl[t] > 0:
					tl[t] = 0
	t_us = PROXY.lap(prof, "refine", t_us)
	var nb: Basis = xf.basis.inverse().transposed()
	var back: Basis = xf.basis.transposed()
	var near := PackedByteArray()
	near.resize(nv)
	var Dp := P.duplicate()
	var NR := PackedVector3Array()
	NR.resize(nv)
	var pm := PackedFloat32Array()
	pm.resize(nv)
	var N2 := N.duplicate()
	var changed := false
	# Issue 3080: both passes run as one slice, or (VS_DESTRUCT_LANES=1) as slices side by side on free cut lanes, merged
	# in slice order; an edge shared by slices keeps its highest triangle's lip, so slices draw the same as one pass.
	var cx := {"P": P, "idx": idx, "N": N, "has_n": has_n, "nb": nb, "back": back, "cand": cand, "tl": tl, "tf": tf,
		"lists": lists, "maps": maps, "lin": lin, "ents": ents, "q": q, "ovl": ovl, "cancel": cancel,
		"authored": bool(sd.get("authored", false)), "tbase": tbase}
	var nch := PROXY.chunks(cand.size()) if PROXY.lanes_on() and not PROXY.serial else 1
	var packs: Array = []   # each mark list's Marks; slices that run side by side make their own
	packs.resize(lists.size())
	if nch == 1:
		cx["packs"] = packs
	var outs: Array = []
	for k in nch:
		outs.append({})
	PROXY.run_chunks(func(k: int) -> void: _verts_chunk(cx, PROXY.slice_of(cand.size(), nch, k), outs[k]), nch, "wound vertices")
	if _cancelled(cancel):
		return null
	var near_vids := PackedInt32Array()
	for o: Dictionary in outs:
		var vid: PackedInt32Array = o["vid"]
		var lv: PackedByteArray = o["lvl"]
		var pv: PackedFloat32Array = o["pm"]
		var dv: PackedVector3Array = o["dp"]
		var rv: PackedVector3Array = o["nr"]
		var n2v: PackedVector3Array = o["n2"]
		for k in vid.size():
			var i := vid[k]
			if near[i] == 0:
				near_vids.append(i)
			near[i] = lv[k]
			pm[i] = pv[k]
			Dp[i] = dv[k]
			NR[i] = rv[k]
			if has_n:
				N2[i] = n2v[k]
		changed = changed or bool(o["changed"])
	# Issue 2966 r13: the step normal above samples the folded skin a fixed eps away, and across a buckle fold, a petal
	# tooth or a finely split plate that step can land on the far side of the crease, so the vertex normal turned into
	# the hull while the triangle still faced out (PC dump r12c: 633 hull and 91 part triangles round the breach). The
	# outside plating then took the inside lamps head on and read as cool silver puddles. Check each moved vertex
	# against the faces it really sits on (front faces wind clockwise) and take their normal when the two disagree.
	var n_cand: int = cand.size()
	var tri_ri := PackedInt32Array()
	tri_ri.resize(n_cand)
	for ci: int in n_cand:
		var t: int = cand[ci]
		var i0: int = idx[t * 3]
		var i1: int = idx[t * 3 + 1]
		var i2: int = idx[t * 3 + 2]
		if near[i0] == 2 or near[i1] == 2 or near[i2] == 2:
			var lents: Array = lists[tl[t]]
			var mid := (P[i0] + P[i1] + P[i2]) / 3.0
			var ri: int = _marks_of(packs, lists, tl[t]).removed_by(mid) if perf6 else removed_by(mid, lents)
			var lmap_t: PackedInt32Array = maps[tl[t]]
			tri_ri[ci] = lmap_t[ri] if ri >= 0 else -1
		else:
			tri_ri[ci] = -1
	if changed:
		var FN := PackedVector3Array()
		FN.resize(nv)
		for ci: int in n_cand:
			if tri_ri[ci] >= 0:
				continue
			var t: int = cand[ci]
			var j0: int = idx[t * 3]
			var j1: int = idx[t * 3 + 1]
			var j2: int = idx[t * 3 + 2]
			if near[j0] == 0 and near[j1] == 0 and near[j2] == 0:
				continue
			var fn := (Dp[j2] - Dp[j0]).cross(Dp[j1] - Dp[j0])
			FN[j0] += fn
			FN[j1] += fn
			FN[j2] += fn
		for i: int in near_vids:
			if FN[i].length_squared() < 1e-24:
				continue
			var fv := FN[i].normalized()
			if NR[i].dot(fv) < 0.2:
				NR[i] = fv
				if has_n:
					N2[i] = (back * fv).normalized()
	if not torn.is_empty() and bool(sd.get("plating", false)):
		_tear_skin(torn, ents, arr, P, idx, N if has_n else PackedVector3Array(), nb, cand, tri_ri, sd)
	t_us = PROXY.lap(prof, "verts", t_us)
	cx["near"] = near
	cx["pm"] = pm
	cx["Dp"] = Dp
	cx["NR"] = NR
	cx["tri_ri"] = tri_ri
	for k in nch:
		outs[k] = {}
	if nch == 1:
		outs[0] = {"parts_into": parts, "edges_into": edges}
	PROXY.run_chunks(func(k: int) -> void: _tris_chunk(cx, PROXY.slice_of(cand.size(), nch, k), outs[k]), nch, "wound triangles")
	if _cancelled(cancel):
		return null
	var nidx := idx.duplicate()
	var removed_any := false
	for o: Dictionary in outs:
		var rem: PackedInt32Array = o["rem"]
		for k in range(0, rem.size(), 2):
			nidx[rem[k] * 3 + 1] = rem[k + 1]
			nidx[rem[k] * 3 + 2] = rem[k + 1]
		removed_any = removed_any or not rem.is_empty()
		if o.has("parts_into"):
			continue
		var cp: Array = o["parts"]
		for ei in cp.size():
			var src_v: Variant = cp[ei]
			if is_same(src_v, null):
				continue
			var src: Part = src_v as Part
			var dst: Part = _part_of(parts, ei)
			dst.pos.append_array(src.pos)
			dst.nrm.append_array(src.nrm)
			dst.col.append_array(src.col)
			dst.opos.append_array(src.opos)
			dst.onrm.append_array(src.onrm)
			dst.ocol.append_array(src.ocol)
			dst.cup_f.append_array(src.cup_f)
			dst.cup_o.append_array(src.cup_o)
		var ce: Dictionary = o["edges"]
		for key in ce:
			var src_e: Dictionary = ce[key]
			var ed: Dictionary = edges.get(key, {})
			if ed.is_empty():
				edges[key] = src_e
				continue
			# counts add; the rest is the highest triangle's, as in one pass
			if src_e.has("k"):
				ed["k"] = int(ed.get("k", 0)) + int(src_e["k"])
				if int(src_e["kt"]) >= int(ed.get("kt", -1)):
					for f: String in ["kt", "a", "b", "na", "nb", "kc"]:
						ed[f] = src_e[f]
			if src_e.has("r"):
				ed["r"] = int(ed.get("r", 0)) + int(src_e["r"])
				if int(src_e["rt"]) >= int(ed.get("rt", -1)):
					ed["own"] = src_e["own"]
					ed["rt"] = src_e["rt"]
	t_us = PROXY.lap(prof, "tris", t_us)
	prof["slices"] = int(prof.get("slices", 0)) + nch
	if not changed and not removed_any:
		return null
	var na := arr.duplicate()
	na[Mesh.ARRAY_VERTEX] = xf.affine_inverse() * Dp
	if has_n:
		na[Mesh.ARRAY_NORMAL] = N2
		# Issue 2966 r13: the hull is stored with compressed attributes, which pack the normal and tangent together and
		# expect the tangent to lie across the normal. A moved vertex kept its old tangent, and where its new normal
		# turned far from that tangent the packing came back with the normal flipped into the hull (cloud probe: about
		# 1,450 of the V16_37 hull's normals round one breach), so the outside plating took the inside lamps and read as
		# cool silver puddles (Neon r11 and r12c). Square each moved vertex's tangent to its new normal, keeping its sign.
		var T: Variant = na[Mesh.ARRAY_TANGENT]
		if T is PackedFloat32Array and (T as PackedFloat32Array).size() == nv * 4:
			var T2: PackedFloat32Array = (T as PackedFloat32Array).duplicate()
			for i: int in near_vids:
				var n := N2[i]
				var tv := Vector3(T2[i * 4], T2[i * 4 + 1], T2[i * 4 + 2])
				tv -= n * n.dot(tv)
				if tv.length_squared() < 1e-8:
					tv = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT)
				tv = tv.normalized()
				T2[i * 4] = tv.x
				T2[i * 4 + 1] = tv.y
				T2[i * 4 + 2] = tv.z
			na[Mesh.ARRAY_TANGENT] = T2
	na[Mesh.ARRAY_INDEX] = nidx
	var sd_lods: Variant = sd.get("lods")
	if sd_lods is Dictionary and not (sd_lods as Dictionary).is_empty():
		var sd_aabb: AABB = sd["aabb"] as AABB if sd.get("aabb") is AABB else AABB()
		_filter_surface_lods(sd_lods as Dictionary, P, nv, nidx.size(), ents, sd_aabb, out_lods, orig_nv)
	return na


# Filter imported LOD index buffers on a modified surface so carved holes stay open at every LOD level
# while preserving original vertex indices (0..orig_nv-1 stay in place across _refine and displacement).
static func _filter_surface_lods(sd_lods: Dictionary, P: PackedVector3Array, nv: int, lod0_idx_size: int,
		ents: Array, aabb: AABB, out_lods: Dictionary, orig_nv := -1) -> void:
	var has_box := aabb.size.x > 0.0 or aabb.size.y > 0.0 or aabb.size.z > 0.0
	var trusted_orig := orig_nv >= 0 and nv >= orig_nv
	var cut_ents: Array = []
	var cut_lo := PackedVector3Array()
	var cut_hi := PackedVector3Array()
	var cuts_lo := Vector3(INF, INF, INF)
	var cuts_hi := Vector3(-INF, -INF, -INF)
	for x in ents:
		var E: Ent = x
		if not E.has_cut():
			continue
		var cr := sqrt(maxf(E.cutr2, 0.0))
		if has_box and not aabb.grow(cr).has_point(E.c):
			continue
		var ext := Vector3(cr, cr, cr)
		var lo := E.c - ext
		var hi := E.c + ext
		cut_ents.append(E)
		cut_lo.append(lo)
		cut_hi.append(hi)
		cuts_lo = cuts_lo.min(lo)
		cuts_hi = cuts_hi.max(hi)
	if cut_ents.is_empty():
		for dist_key: Variant in sd_lods:
			var raw: Variant = sd_lods[dist_key]
			if not (raw is PackedInt32Array):
				continue
			var lod_idx: PackedInt32Array = raw
			var sz := lod_idx.size()
			if sz < 3 or (sz % 3) != 0 or sz >= lod0_idx_size:
				continue
			if trusted_orig:
				out_lods[dist_key] = lod_idx
				continue
			var valid := true
			for vi: int in lod_idx:
				if vi < 0 or vi >= nv:
					valid = false
					break
			if valid:
				out_lods[dist_key] = lod_idx
		return
	# Precompute a 6-bit Cohen-Sutherland outcode per vertex against [cuts_lo, cuts_hi].
	# (vmask[i0] & vmask[i1] & vmask[i2]) != 0 is mathematically equivalent to the triangle AABB missing [cuts_lo, cuts_hi],
	# keeping 100% accuracy even for large triangles bridging across a cut box while skipping P[] loads for outside triangles.
	var vmask_n := orig_nv if trusted_orig else nv
	var vmask := PackedByteArray()
	vmask.resize(vmask_n)
	var clx := cuts_lo.x
	var cly := cuts_lo.y
	var clz := cuts_lo.z
	var chx := cuts_hi.x
	var chy := cuts_hi.y
	var chz := cuts_hi.z
	for vi in vmask_n:
		var pv := P[vi]
		var code := 0
		if pv.x < clx: code |= 1
		elif pv.x > chx: code |= 2
		if pv.y < cly: code |= 4
		elif pv.y > chy: code |= 8
		if pv.z < clz: code |= 16
		elif pv.z > chz: code |= 32
		vmask[vi] = code
	var n_cuts := cut_ents.size()
	var packed := perf6
	var marks := Marks.new(cut_ents if packed else [])
	var clip_a: Array[float] = []
	var clip_b: Array[float] = []
	var clip_c: Array[float] = []
	for dist_key: Variant in sd_lods:
		var raw: Variant = sd_lods[dist_key]
		if not (raw is PackedInt32Array):
			continue
		var lod_idx: PackedInt32Array = raw
		var sz := lod_idx.size()
		if sz < 3 or (sz % 3) != 0:
			continue
		var lnt := sz / 3
		var filtered := PackedInt32Array()
		filtered.resize(sz)
		var w := 0
		for t in lnt:
			var t3 := t * 3
			var i0 := lod_idx[t3]
			var i1 := lod_idx[t3 + 1]
			var i2 := lod_idx[t3 + 2]
			if not trusted_orig and (i0 < 0 or i0 >= vmask_n or i1 < 0 or i1 >= vmask_n or i2 < 0 or i2 >= vmask_n):
				continue
			if (vmask[i0] & vmask[i1] & vmask[i2]) != 0:
				filtered[w] = i0
				filtered[w + 1] = i1
				filtered[w + 2] = i2
				w += 3
				continue
			var a := P[i0]
			var b := P[i1]
			var c := P[i2]
			var Q := (a + b + c) * (1.0 / 3.0)
			if (marks.removed_by(Q) if packed else removed_by(Q, cut_ents)) >= 0:
				continue
			var tmin := a.min(b).min(c)
			var tmax := a.max(b).max(c)
			var bridged := false
			for ci in n_cuts:
				var clo := cut_lo[ci]
				var chi := cut_hi[ci]
				if tmax.x < clo.x or tmin.x > chi.x \
						or tmax.y < clo.y or tmin.y > chi.y \
						or tmax.z < clo.z or tmin.z > chi.z:
					continue
				if _tri_enters_cut(a, b, c, cut_ents[ci] as Ent, clip_a, clip_b, clip_c):
					bridged = true
					break
			if bridged:
				continue
			filtered[w] = i0
			filtered[w + 1] = i1
			filtered[w + 2] = i2
			w += 3
		if w == sz:
			if sz >= 3 and sz < lod0_idx_size:
				out_lods[dist_key] = lod_idx
		elif w >= 3 and w < lod0_idx_size:
			filtered.resize(w)
			out_lods[dist_key] = filtered


static func _local_in_cut(lx: float, ly: float, h: float, E: Ent) -> bool:
	if lx * lx + ly * ly + h * h > E.cutr2:
		return false
	if h < -E.cut or h > E.R * 0.8 + E.depth:
		return false
	return E.edge(lx, ly) < 0.0


# Return true if the 3D point on triangle (a, b, c) whose 2D (x, y) projection is closest to (0, 0) lies in E's cut.
static func _closest_origin_tri_in_cut(ax: float, ay: float, ah: float, bx: float, by: float, bh: float,
		cx: float, cy: float, ch: float, E: Ent) -> bool:
	var abx := bx - ax
	var aby := by - ay
	var acx := cx - ax
	var acy := cy - ay
	var d1 := -abx * ax - aby * ay
	var d2 := -acx * ax - acy * ay
	if d1 <= 0.0 and d2 <= 0.0:
		return _local_in_cut(ax, ay, ah, E)
	var d3 := -abx * bx - aby * by
	var d4 := -acx * bx - acy * by
	if d3 >= 0.0 and d4 <= d3:
		return _local_in_cut(bx, by, bh, E)
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		var denom_ab := d1 - d3
		var t := d1 / denom_ab if denom_ab > 1e-30 else 0.0
		return _local_in_cut(ax + abx * t, ay + aby * t, ah + (bh - ah) * t, E)
	var d5 := -abx * cx - aby * cy
	var d6 := -acx * cx - acy * cy
	if d6 >= 0.0 and d5 <= d6:
		return _local_in_cut(cx, cy, ch, E)
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		var denom_ac := d2 - d6
		var t := d2 / denom_ac if denom_ac > 1e-30 else 0.0
		return _local_in_cut(ax + acx * t, ay + acy * t, ah + (ch - ah) * t, E)
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		var w_bc := d4 - d3
		var denom_bc := w_bc + (d5 - d6)
		var t := w_bc / denom_bc if denom_bc > 1e-30 else 0.0
		return _local_in_cut(bx + (cx - bx) * t, by + (cy - by) * t, bh + (ch - bh) * t, E)
	var den := va + vb + vc
	if den <= 1e-30:
		return _local_in_cut((ax + bx + cx) / 3.0, (ay + by + cy) / 3.0, (ah + bh + ch) / 3.0, E)
	var inv := 1.0 / den
	var w1 := vb * inv
	var w2 := vc * inv
	return _local_in_cut(ax + abx * w1 + acx * w2, ay + aby * w1 + acy * w2, ah + (bh - ah) * w1 + (ch - ah) * w2, E)


# Return true if the 3D point on triangle (a, b, c) closest to local origin (0, 0, 0) lies in E's cut.
static func _closest_3d_tri_in_cut(ax: float, ay: float, ah: float, bx: float, by: float, bh: float,
		cx: float, cy: float, ch: float, E: Ent) -> bool:
	var abx := bx - ax
	var aby := by - ay
	var abh := bh - ah
	var acx := cx - ax
	var acy := cy - ay
	var ach := ch - ah
	var d1 := -abx * ax - aby * ay - abh * ah
	var d2 := -acx * ax - acy * ay - ach * ah
	if d1 <= 0.0 and d2 <= 0.0:
		return _local_in_cut(ax, ay, ah, E)
	var d3 := -abx * bx - aby * by - abh * bh
	var d4 := -acx * bx - acy * by - ach * bh
	if d3 >= 0.0 and d4 <= d3:
		return _local_in_cut(bx, by, bh, E)
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		var denom_ab := d1 - d3
		var t := d1 / denom_ab if denom_ab > 1e-30 else 0.0
		return _local_in_cut(ax + abx * t, ay + aby * t, ah + abh * t, E)
	var d5 := -abx * cx - aby * cy - abh * ch
	var d6 := -acx * cx - acy * cy - ach * ch
	if d6 >= 0.0 and d5 <= d6:
		return _local_in_cut(cx, cy, ch, E)
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		var denom_ac := d2 - d6
		var t := d2 / denom_ac if denom_ac > 1e-30 else 0.0
		return _local_in_cut(ax + acx * t, ay + acy * t, ah + ach * t, E)
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		var w_bc := d4 - d3
		var denom_bc := w_bc + (d5 - d6)
		var t := w_bc / denom_bc if denom_bc > 1e-30 else 0.0
		return _local_in_cut(bx + (cx - bx) * t, by + (cy - by) * t, bh + (ch - bh) * t, E)
	var den := va + vb + vc
	if den <= 1e-30:
		return _local_in_cut((ax + bx + cx) / 3.0, (ay + by + cy) / 3.0, (ah + bh + ch) / 3.0, E)
	var inv := 1.0 / den
	var w1 := vb * inv
	var w2 := vc * inv
	return _local_in_cut(ax + abx * w1 + acx * w2, ay + aby * w1 + acy * w2, ah + abh * w1 + ach * w2, E)


# Sutherland-Hodgman half-space clip in 64-bit local (x, y, h) triples: keeps points with x*nx + y*ny + h*nh <= limit.
static func _clip_poly_plane_local(src: Array[float], nx: float, ny: float, nh: float, limit: float, dst: Array[float]) -> void:
	dst.clear()
	var sz := src.size()
	if sz < 3:
		return
	var prev_x := src[sz - 3]
	var prev_y := src[sz - 2]
	var prev_h := src[sz - 1]
	var prev_d := prev_x * nx + prev_y * ny + prev_h * nh - limit
	var prev_in := prev_d <= 0.0
	for i in range(0, sz, 3):
		var curr_x := src[i]
		var curr_y := src[i + 1]
		var curr_h := src[i + 2]
		var curr_d := curr_x * nx + curr_y * ny + curr_h * nh - limit
		var curr_in := curr_d <= 0.0
		if curr_in != prev_in:
			var denom := prev_d - curr_d
			var t := clampf(prev_d / denom, 0.0, 1.0) if absf(denom) > 1e-24 else 0.5
			dst.append(prev_x + (curr_x - prev_x) * t)
			dst.append(prev_y + (curr_y - prev_y) * t)
			dst.append(prev_h + (curr_h - prev_h) * t)
		if curr_in:
			dst.append(curr_x)
			dst.append(curr_y)
			dst.append(curr_h)
		prev_x = curr_x
		prev_y = curr_y
		prev_h = curr_h
		prev_d = curr_d
		prev_in = curr_in


# Golden-section search on a narrow sub-interval [ta, tb] to locate any interior lobe dip with edge < 0.0.
static func _golden_enters_cut(x0: float, y0: float, dx: float, dy: float, ta: float, tb: float, E: Ent) -> bool:
	const INV_PHI := 0.6180339887498949
	const INV_PHI2 := 0.3819660112501051
	var a := ta
	var b := tb
	var h := b - a
	var c := a + INV_PHI2 * h
	var d := a + INV_PHI * h
	var fc := E.edge(x0 + dx * c, y0 + dy * c)
	if fc < 0.0:
		return true
	var fd := E.edge(x0 + dx * d, y0 + dy * d)
	if fd < 0.0:
		return true
	for _iter in 28:
		h *= INV_PHI
		if fc < fd:
			b = d
			d = c
			fd = fc
			c = a + INV_PHI2 * h
			fc = E.edge(x0 + dx * c, y0 + dy * c)
			if fc < 0.0:
				return true
		else:
			a = c
			c = d
			fc = fd
			d = a + INV_PHI * h
			fd = E.edge(x0 + dx * d, y0 + dy * d)
			if fd < 0.0:
				return true
	return E.edge(x0 + dx * (0.5 * (a + b)), y0 + dy * (0.5 * (a + b))) < 0.0


# Exact 64-bit segment-vs-cut test on a height-clipped segment (h in [h_lo, h_hi]).
# Clips to the 3D cutr2 sphere and the outline's own reach, checks closest-to-origin and 32 uniform steps,
# then runs golden-section search on any sub-interval whose Lipschitz lower bound can cross edge == 0.0.
static func _seg_enters_cut_local(x0: float, y0: float, h0: float, x1: float, y1: float, h1: float, E: Ent) -> bool:
	var dx := x1 - x0
	var dy := y1 - y0
	var dh := h1 - h0
	var a3 := dx * dx + dy * dy + dh * dh
	if a3 <= 1e-24:
		return _local_in_cut(x0, y0, h0, E)
	var b3 := 2.0 * (x0 * dx + y0 * dy + h0 * dh)
	var c3 := x0 * x0 + y0 * y0 + h0 * h0 - E.cutr2
	var disc3 := b3 * b3 - 4.0 * a3 * c3
	if disc3 < 0.0:
		return false
	var sq3 := sqrt(disc3)
	var inv3 := 0.5 / a3
	var t0 := maxf(0.0, (-b3 - sq3) * inv3)
	var t1 := minf(1.0, (-b3 + sq3) * inv3)
	if t0 > t1:
		return false
	var a2 := dx * dx + dy * dy
	if a2 <= 1e-24:
		return E.edge(x0, y0) < 0.0
	var r_max := E.reach() * (1.0 if E.panes.is_empty() else 1.0 + 1e-6)
	var b2 := 2.0 * (x0 * dx + y0 * dy)
	var c2 := x0 * x0 + y0 * y0 - r_max * r_max
	var disc2 := b2 * b2 - 4.0 * a2 * c2
	if disc2 < 0.0:
		return false
	var sq2 := sqrt(disc2)
	var inv2 := 0.5 / a2
	t0 = maxf(t0, (-b2 - sq2) * inv2)
	t1 = minf(t1, (-b2 + sq2) * inv2)
	if t0 > t1:
		return false
	var tc := clampf(-(x0 * dx + y0 * dy) / a2, t0, t1)
	var cx := x0 + dx * tc
	var cy := y0 + dy * tc
	if E.edge(cx, cy) < 0.0:
		return true
	# Straight panes: edge is a distance to flat sides, so it never changes faster than the step along the segment.
	var lip := 1.0 + 1e-6
	if E.panes.is_empty():
		# Round cut: E.edge(cx, cy) >= 0 implies r(t) >= r(tc) >= 0.70 * R across [t0, t1].
		# |d(edge)/ds| <= 1 + max|rh'(a)| / r_min = 1 + 1.38 * R / r_min.
		var r_min := maxf(sqrt(cx * cx + cy * cy), 0.70 * E.R)
		lip = 1.0 + (1.38 * E.R) / r_min + 0.02
	var seg_len := sqrt(a2)
	var span := (t1 - t0) * seg_len
	var f_prev := E.edge(x0 + dx * t0, y0 + dy * t0)
	if f_prev < 0.0:
		return true
	if span <= 1e-12 * E.R:
		return false
	const STEPS := 32
	var dt := (t1 - t0) / float(STEPS)
	var step_len := span / float(STEPS)
	var lip_step := lip * step_len
	var t_prev := t0
	for k in range(1, STEPS + 1):
		var t_curr := t1 if k == STEPS else t0 + dt * float(k)
		var f_curr := E.edge(x0 + dx * t_curr, y0 + dy * t_curr)
		if f_curr < 0.0:
			return true
		if f_prev + f_curr < lip_step:
			if _golden_enters_cut(x0, y0, dx, dy, t_prev, t_curr, E):
				return true
		t_prev = t_curr
		f_prev = f_curr
	return false


# Is this box in (t1, t2) clear of every row of E's outline table? A quick no before the exact clips: a row lies wholly
# inside its own corner circle.
static func _clear_of(E: Ent, x0: float, y0: float, x1: float, y1: float) -> bool:
	for i in range(0, E.panes.size(), Ent.PANE):
		var dx := E.panes[i] - clampf(E.panes[i], x0, x1)
		var dy := E.panes[i + 1] - clampf(E.panes[i + 1], y0, y1)
		if dx * dx + dy * dy < E.panes[i + 2] * E.panes[i + 2]:
			return false
	return true


# Does this height-clipped polygon (local x, y, h triples) enter the outline row at i? Clipped strictly against the pane's
# own sides (no inward inset), so a tiny corner graze (edge < 0.0) is caught. poly is read, never changed.
static func _tri_enters_pane(poly: Array[float], E: Ent, i: int, lx: float, ly: float, hx: float, hy: float,
		dst: Array[float], spare: Array[float]) -> bool:
	var px0 := E.panes[i]
	var py0 := E.panes[i + 1]
	var bx := px0 - clampf(px0, lx, hx)
	var by := py0 - clampf(py0, ly, hy)
	if bx * bx + by * by >= E.panes[i + 2] * E.panes[i + 2]:
		return false
	var sides := int(E.panes[i + 3])
	var p0 := E.pane_off[i / Ent.PANE]
	var planes := E.pane_planes
	var src := poly
	for j in sides:
		var pj := p0 + j * 3
		_clip_poly_plane_local(src, planes[pj], planes[pj + 1], 0.0, planes[pj + 2], dst)
		if dst.is_empty():
			return false
		var tmp := spare if j == 0 else src
		src = dst
		dst = tmp
	var n_pts := src.size() / 3
	var qx := 0.0
	var qy := 0.0
	var qh := 0.0
	for k in n_pts:
		var px := src[k * 3]
		var py := src[k * 3 + 1]
		var ph := src[k * 3 + 2]
		if _local_in_cut(px, py, ph, E):
			return true
		var ni := ((k + 1) % n_pts) * 3
		if _local_in_cut(0.5 * (px + src[ni]), 0.5 * (py + src[ni + 1]), 0.5 * (ph + src[ni + 2]), E):
			return true
		qx += px
		qy += py
		qh += ph
	var inv_n := 1.0 / float(n_pts)
	qx *= inv_n
	qy *= inv_n
	qh *= inv_n
	if _local_in_cut(qx, qy, qh, E):
		return true
	if E.edge(qx, qy) < 0.0:
		for k in n_pts:
			var px := src[k * 3]
			var py := src[k * 3 + 1]
			var ph := src[k * 3 + 2]
			var ni := ((k + 1) % n_pts) * 3
			var ex := src[ni] - px
			var ey := src[ni + 1] - py
			var eh := src[ni + 2] - ph
			var e2 := ex * ex + ey * ey + eh * eh
			var te := clampf(-(px * ex + py * ey + ph * eh) / e2, 0.0, 1.0) if e2 > 1e-24 else 0.0
			var mx := px + ex * te
			var my := py + ey * te
			var mh := ph + eh * te
			if mx * mx + my * my + mh * mh < E.cutr2:
				if _local_in_cut(mx + (qx - mx) * 1e-4, my + (qy - my) * 1e-4, mh + (qh - mh) * 1e-4, E):
					return true
	return false


# True if any point, edge, or interior part of triangle abc enters the cut volume of E (edge < 0.0).
static func _tri_enters_cut(a: Vector3, b: Vector3, c: Vector3, E: Ent,
		clip_a: Array[float], clip_b: Array[float], clip_c: Array[float] = []) -> bool:
	if E.R <= 0.0 or E.cutr2 <= 0.0:
		return false
	var cr := sqrt(E.cutr2)
	var h_lo := maxf(-E.cut, -cr)
	var h_hi := minf(E.R * 0.8 + E.depth, cr)
	if h_lo > h_hi:
		return false
	var dax := float(a.x) - float(E.c.x)
	var day := float(a.y) - float(E.c.y)
	var daz := float(a.z) - float(E.c.z)
	var ah := dax * float(E.n.x) + day * float(E.n.y) + daz * float(E.n.z)
	var dbx := float(b.x) - float(E.c.x)
	var dby := float(b.y) - float(E.c.y)
	var dbz := float(b.z) - float(E.c.z)
	var bh := dbx * float(E.n.x) + dby * float(E.n.y) + dbz * float(E.n.z)
	var dcx := float(c.x) - float(E.c.x)
	var dcy := float(c.y) - float(E.c.y)
	var dcz := float(c.z) - float(E.c.z)
	var ch := dcx * float(E.n.x) + dcy * float(E.n.y) + dcz * float(E.n.z)
	if maxf(ah, maxf(bh, ch)) < h_lo or minf(ah, minf(bh, ch)) > h_hi:
		return false
	var ax := dax * float(E.t1.x) + day * float(E.t1.y) + daz * float(E.t1.z)
	var ay := dax * float(E.t2.x) + day * float(E.t2.y) + daz * float(E.t2.z)
	var bx := dbx * float(E.t1.x) + dby * float(E.t1.y) + dbz * float(E.t1.z)
	var by := dbx * float(E.t2.x) + dby * float(E.t2.y) + dbz * float(E.t2.z)
	var cx := dcx * float(E.t1.x) + dcy * float(E.t1.y) + dcz * float(E.t1.z)
	var cy := dcx * float(E.t2.x) + dcy * float(E.t2.y) + dcz * float(E.t2.z)
	if not E.panes.is_empty() and _clear_of(E, minf(ax, minf(bx, cx)), minf(ay, minf(by, cy)), maxf(ax, maxf(bx, cx)), maxf(ay, maxf(by, cy))):
		return false
	if _local_in_cut(ax, ay, ah, E) or _local_in_cut(bx, by, bh, E) or _local_in_cut(cx, cy, ch, E):
		return true
	if _local_in_cut(0.5 * (ax + bx), 0.5 * (ay + by), 0.5 * (ah + bh), E) \
			or _local_in_cut(0.5 * (bx + cx), 0.5 * (by + cy), 0.5 * (bh + ch), E) \
			or _local_in_cut(0.5 * (cx + ax), 0.5 * (cy + ay), 0.5 * (ch + ah), E):
		return true
	if _closest_3d_tri_in_cut(ax, ay, ah, bx, by, bh, cx, cy, ch, E):
		return true
	if _closest_origin_tri_in_cut(ax, ay, ah, bx, by, bh, cx, cy, ch, E):
		return true
	clip_a.clear()
	clip_a.append(ax)
	clip_a.append(ay)
	clip_a.append(ah)
	clip_a.append(bx)
	clip_a.append(by)
	clip_a.append(bh)
	clip_a.append(cx)
	clip_a.append(cy)
	clip_a.append(ch)
	if maxf(ah, maxf(bh, ch)) > h_hi:
		_clip_poly_plane_local(clip_a, 0.0, 0.0, 1.0, h_hi, clip_b)
		if clip_b.is_empty():
			return false
		var tmp_h := clip_a
		clip_a = clip_b
		clip_b = tmp_h
	if minf(ah, minf(bh, ch)) < h_lo:
		_clip_poly_plane_local(clip_a, 0.0, 0.0, -1.0, -h_lo, clip_b)
		if clip_b.is_empty():
			return false
		var tmp_l := clip_a
		clip_a = clip_b
		clip_b = tmp_l
	if not E.panes.is_empty():
		var lx := INF
		var ly := INF
		var hx := -INF
		var hy := -INF
		for k in range(0, clip_a.size(), 3):
			lx = minf(lx, clip_a[k])
			hx = maxf(hx, clip_a[k])
			ly = minf(ly, clip_a[k + 1])
			hy = maxf(hy, clip_a[k + 1])
		for i in range(0, E.panes.size(), Ent.PANE):
			if _tri_enters_pane(clip_a, E, i, lx, ly, hx, hy, clip_b, clip_c):
				return true
		return false
	var poly := clip_a
	var m := poly.size() / 3
	var qx := 0.0
	var qy := 0.0
	var qh := 0.0
	for i in m:
		var px := poly[i * 3]
		var py := poly[i * 3 + 1]
		var ph := poly[i * 3 + 2]
		if _local_in_cut(px, py, ph, E):
			return true
		qx += px
		qy += py
		qh += ph
	var inv_m := 1.0 / float(m)
	if _local_in_cut(qx * inv_m, qy * inv_m, qh * inv_m, E):
		return true
	var p0x := poly[0]
	var p0y := poly[1]
	var p0h := poly[2]
	for i in range(1, m - 1):
		var i1 := i * 3
		var i2 := (i + 1) * 3
		if _closest_origin_tri_in_cut(p0x, p0y, p0h, poly[i1], poly[i1 + 1], poly[i1 + 2],
				poly[i2], poly[i2 + 1], poly[i2 + 2], E):
			return true
		if _closest_3d_tri_in_cut(p0x, p0y, p0h, poly[i1], poly[i1 + 1], poly[i1 + 2],
				poly[i2], poly[i2 + 1], poly[i2 + 2], E):
			return true
	for i in m:
		var i0 := i * 3
		var i1 := ((i + 1) % m) * 3
		if _seg_enters_cut_local(poly[i0], poly[i0 + 1], poly[i0 + 2],
				poly[i1], poly[i1 + 1], poly[i1 + 2], E):
			return true
	return false


# Issue 3080: the vertex pass over cand[sl.x, sl.y): every vertex near a mark, its level (1 dented, 2 by a cut), how
# far a peel moved it, where it moved and its new normal. Vertices no mark reaches are not listed (their normal is the
# surface's own, worked out where it is read).
static func _verts_chunk(cx: Dictionary, sl: Vector2i, out: Dictionary) -> void:
	var P: PackedVector3Array = cx["P"]
	var idx: PackedInt32Array = cx["idx"]
	var N: PackedVector3Array = cx["N"]
	var has_n: bool = cx["has_n"]
	var nb: Basis = cx["nb"]
	var back: Basis = cx["back"]
	var cand: PackedInt32Array = cx["cand"]
	var tl: PackedInt32Array = cx["tl"]
	var tf: PackedByteArray = cx["tf"]
	var lists: Array = cx["lists"]
	var cancel: HULL.GeometryCancel = cx["cancel"]
	var vid := PackedInt32Array()
	var lv := PackedByteArray()
	var pmv := PackedFloat32Array()
	var dpv := PackedVector3Array()
	var nrv := PackedVector3Array()
	var n2v := PackedVector3Array()
	var changed := false
	var seen := PackedByteArray()
	seen.resize(P.size())
	var way_cache := PackedVector3Array()
	var disp_out := [Vector3.ZERO, Vector3.ZERO, false]
	var tap_out := [Vector3.ZERO, Vector3.ZERO, false]
	var packed := perf6
	var packs := _packs_of(cx)
	var moved := PackedVector3Array()
	moved.resize(3)
	for ci in range(sl.x, sl.y):
		if (ci & 1023) == 0 and _cancelled(cancel):
			break
		var t := cand[ci]
		# issue 3080: no mark's influence reaches this triangle's patch, so its vertices keep their own normals
		if not tf.is_empty() and (tf[t] & PROXY.F_NEAR) == 0:
			continue
		if packed:
			var marks := _marks_of(packs, lists, tl[t])
			for j in 3:
				var i := idx[t * 3 + j]
				if seen[i] == 1:
					continue
				seen[i] = 1
				var own := N[i] if has_n else Vector3.ZERO
				var got := marks.move(P[i], own, has_n, nb, moved)
				if got == 0:
					continue
				changed = changed or (got & 4) != 0
				vid.append(i)
				lv.append(got & 3)
				pmv.append(moved[0].length())
				dpv.append(moved[1])
				nrv.append(moved[2])
				if has_n:
					n2v.append((back * moved[2]).normalized() if (got & 8) != 0 else own)
			continue
		var lents: Array = lists[tl[t]]
		if lents.size() > way_cache.size():
			way_cache.resize(lents.size())
		for j in 3:
			var i := idx[t * 3 + j]
			if seen[i] == 1:
				continue
			seen[i] = 1
			var p := P[i]
			var lvl := 0
			var eps := 1e9
			for x in lents:
				var E: Ent = x
				# surface-only marks (ion burns, the stage scorch) never move the skin: they only need the overlay
				if E.kind == K_SURFACE:
					continue
				var d2 := (p - E.c).length_squared()
				if d2 < E.inf2:
					if lvl == 0:
						lvl = 1
					eps = minf(eps, (E.w if E.kind == K_CLUSTER else E.R) * 0.04)
					if E.has_cut() and d2 < E.cutr2:
						lvl = 2
			if lvl == 0:
				continue
			var nr := (nb * N[i]).normalized() if has_n else Vector3.UP
			_displace_at(p, lents, way_cache, false, disp_out)
			var pv: Vector3 = disp_out[0]
			var dv: Vector3 = disp_out[1]
			var deep_hole: bool = disp_out[2]
			var dp := p
			var nn := nr
			var n2 := N[i] if has_n else Vector3.ZERO
			if dv.length_squared() >= 1e-12:
				changed = true
				dp = p + dv
				if not deep_hole:
					var ta := nr.cross(Vector3.UP if absf(nr.y) < 0.9 else Vector3.RIGHT).normalized()
					var tb := nr.cross(ta)
					var pa := p + ta * eps
					_displace_at(pa, lents, way_cache, true, tap_out)
					pa += tap_out[1] as Vector3
					var pb := p + tb * eps
					_displace_at(pb, lents, way_cache, true, tap_out)
					pb += tap_out[1] as Vector3
					var cr := (pa - dp).cross(pb - dp)
					if cr.length_squared() > 1e-20:
						nn = cr.normalized()
						if has_n:
							n2 = (back * nn).normalized()
			vid.append(i)
			lv.append(lvl)
			pmv.append(pv.length())
			dpv.append(dp)
			nrv.append(nn)
			if has_n:
				n2v.append(n2)
	out["vid"] = vid
	out["lvl"] = lv
	out["pm"] = pmv
	out["dp"] = dpv
	out["nr"] = nrv
	out["n2"] = n2v
	out["changed"] = changed


static func _part_of(out_parts: Array, ei: int) -> Part:
	var pt_v: Variant = out_parts[ei]
	if is_same(pt_v, null):
		var pt := Part.new()
		out_parts[ei] = pt
		return pt
	return pt_v as Part


# Issue 3080: the triangle pass over cand[sl.x, sl.y): removed triangles (rem: triangle, its first vertex), the cut edge
# counts (edges), and each entry's cavity, back skin and overlay pieces (parts, by entry index).
static func _tris_chunk(cx: Dictionary, sl: Vector2i, out: Dictionary) -> void:
	var P: PackedVector3Array = cx["P"]
	var idx: PackedInt32Array = cx["idx"]
	var cand: PackedInt32Array = cx["cand"]
	var tl: PackedInt32Array = cx["tl"]
	var lists: Array = cx["lists"]
	var maps: Array = cx["maps"]
	var lin: Array = cx["lin"]
	var ents: Array = cx["ents"]
	var near: PackedByteArray = cx["near"]
	var pm: PackedFloat32Array = cx["pm"]
	var Dp: PackedVector3Array = cx["Dp"]
	var NR: PackedVector3Array = cx["NR"]
	var tri_ri: PackedInt32Array = cx["tri_ri"]
	var N: PackedVector3Array = cx["N"] if bool(cx["has_n"]) else PackedVector3Array()
	var nb: Basis = cx["nb"]
	var tbase: int = int(cx.get("tbase", 0))   # a shared edge's owner: the later surface, then the higher triangle
	var q: float = float(cx["q"])
	var ovl: float = float(cx["ovl"])
	var authored: bool = bool(cx["authored"])
	var cancel: HULL.GeometryCancel = cx["cancel"]
	# one slice writes straight into the surface's parts and edges (no merge); lane slices keep their own
	var parts: Array = out.get("parts_into", [])
	if parts.is_empty():
		parts.resize(ents.size())
	var edges: Dictionary = out.get("edges_into", {})
	var rem := PackedInt32Array()
	var tri_i := PackedInt32Array([0, 0, 0])
	var has_n := not N.is_empty()
	var qk := {}   # per-slice vertex quantized key cache (only cut-zone vertices)
	var packed := perf6
	var packs := _packs_of(cx)
	var hits := PackedInt32Array()
	var skins := Overlays.new(ents.size() if packed else 0)
	for ci in range(sl.x, sl.y):
		if (ci & 1023) == 0 and _cancelled(cancel):
			break
		var t: int = cand[ci]
		var lents: Array = lists[tl[t]]
		var lmap: PackedInt32Array = maps[tl[t]]
		var i0: int = idx[t * 3]
		var i1: int = idx[t * 3 + 1]
		var i2: int = idx[t * 3 + 2]
		var a := P[i0]
		var b := P[i1]
		var c := P[i2]
		var Q := (a + b + c) / 3.0
		var cz := near[i0] == 2 or near[i1] == 2 or near[i2] == 2
		var ri: int = tri_ri[ci]
		# a vertex's normal after the vertex pass: moved where a mark reached it, else the surface's own
		var n0: Vector3 = NR[i0] if near[i0] > 0 else ((nb * N[i0]).normalized() if has_n else Vector3.UP)
		var n1: Vector3 = NR[i1] if near[i1] > 0 else ((nb * N[i1]).normalized() if has_n else Vector3.UP)
		var n2: Vector3 = NR[i2] if near[i2] > 0 else ((nb * N[i2]).normalized() if has_n else Vector3.UP)
		if ri >= 0:
			# a removed triangle stays in the buffer as a zero-area one (no index rebuild)
			rem.append(t)
			rem.append(i0)
			var E: Ent = ents[ri]
			tri_i[0] = i0
			tri_i[1] = i1
			tri_i[2] = i2
			for e3: int in 3:
				var vi: int = tri_i[e3]
				if not qk.has(vi):
					qk[vi] = _qk(P[vi], q)
			for e3: int in 3:
				var ka: Vector3i = qk[tri_i[e3]]
				var kb: Vector3i = qk[tri_i[(e3 + 1) % 3]]
				var key: Variant = _edge_key_v(ka, kb)
				if edges.has(key):
					var ed: Dictionary = edges[key]
					ed["r"] = int(ed.get("r", 0)) + 1
					# issue 3080: where several triangles share an edge key, the highest triangle owns it, in any visit order
					if tbase + t >= int(ed.get("rt", -1)):
						ed["own"] = ri
						ed["rt"] = tbase + t
				else:
					edges[key] = {"r": 1, "own": ri, "rt": tbase + t}
			if not E.through and not authored:
				_cup_tri(_part_of(parts, ri), E, lents, a, b, c, n0 + n1 + n2)
			continue
		# the overlay skin over each mark this triangle lies under, lifted a hair off the hull
		var DQ := (Dp[i0] + Dp[i1] + Dp[i2]) / 3.0
		var tr2 := maxf(Q.distance_squared_to(a), maxf(Q.distance_squared_to(b), Q.distance_squared_to(c)))
		var trr := sqrt(tr2)
		# issue 3080: the stand-in already knows which overlays miss this patch and which cover it whole
		var rel: PackedByteArray = lin[tl[t]] if not lin.is_empty() else PackedByteArray()
		var marks: Marks = _marks_of(packs, lists, tl[t]) if packed else null
		if packed:
			var nsum3 := n0 + n1 + n2
			marks.overlays(a, b, c, Q, trr, nsum3, rel, hits)
			for lj in hits:
				skins.add(lmap[lj], Dp[i0] + n0 * ovl, Dp[i1] + n1 * ovl, Dp[i2] + n2 * ovl, n0, n1, n2, nsum3, lents[lj])
		for lj in 0 if packed else lents.size():
			var Em: Ent = lents[lj]
			if Em.ov <= 0.0:
				continue
			var o := PROXY.O_PART if rel.is_empty() else rel[lj]
			if o == PROXY.O_OUT:
				continue
			var reach := Em.ov + Em.hl + trr
			if Q.distance_squared_to(Em.c) > reach * reach:
				continue
			if o == PROXY.O_IN or _tri_in_overlay(a, b, c, Q, Em, n0 + n1 + n2):
				_otri(_part_of(parts, lmap[lj]), Dp[i0] + n0 * ovl, Dp[i1] + n1 * ovl, Dp[i2] + n2 * ovl, n0, n1, n2, n0 + n1 + n2, Color(float(Em.style) / 32.0, 0, 0, 1))   # styles to 31 (the MARK shader reads the exact style from CUSTOM2.w)
		if not cz:
			continue
		tri_i[0] = i0
		tri_i[1] = i1
		tri_i[2] = i2
		for e3: int in 3:
			var vi: int = tri_i[e3]
			if not qk.has(vi):
				qk[vi] = _qk(P[vi], q)
		for e3: int in 3:
			var ia: int = tri_i[e3]
			var ib: int = tri_i[(e3 + 1) % 3]
			var ka: Vector3i = qk[ia]
			var kb: Vector3i = qk[ib]
			var key: Variant = _edge_key_v(ka, kb)
			var na_e: Vector3 = n0 if e3 == 0 else (n1 if e3 == 1 else n2)
			var nb_e: Vector3 = n1 if e3 == 0 else (n2 if e3 == 1 else n0)
			if edges.has(key):
				var ed: Dictionary = edges[key]
				ed["k"] = int(ed.get("k", 0)) + 1
				if tbase + t >= int(ed.get("kt", -1)):
					ed["kt"] = tbase + t
					ed["a"] = Dp[ia]
					ed["b"] = Dp[ib]
					ed["na"] = na_e
					ed["nb"] = nb_e
					ed["kc"] = DQ
			else:
				edges[key] = {"k": 1, "kt": tbase + t, "a": Dp[ia], "b": Dp[ib], "na": na_e, "nb": nb_e, "kc": DQ}
		var ow := marks.owner_of(Q) if packed else owner_of(Q, lents)
		if ow < 0:
			# A boundary kept triangle with a vertex inside cutr2 can have centroid Q just outside cutr2;
			# for Sunward (v2 == 0), still emit its PART_SKIN backing so every inner bevel join meets skin.
			for vi_ow: int in tri_i:
				if near[vi_ow] == 2:
					var ow_v: int = marks.owner_of(P[vi_ow]) if packed else owner_of(P[vi_ow], lents)
					if ow_v >= 0 and (ents[lmap[ow_v]] as Ent).v2 == 0:
						ow = ow_v
						break
		if ow < 0:
			continue
		ow = lmap[ow]
		var Eo: Ent = ents[ow]
		var nsum := n0 + n1 + n2
		# the back of the skin round the cut (and of the peeled plates), a plate's thickness in
		var pt: Part = _part_of(parts, ow)
		var shade := 0.35 + 0.3 * _nz(Q * 5.0 / maxf(Eo.R, 1e-3))
		# Issue 4048 R2: Glasswright glass (v2 4) takes no PART_SKIN backing. Its hulls are double-walled (an inner wall
		# about 2.7 mm under the stained glass, its normals facing in), so "a plate's thickness in" along an inner-wall
		# normal pushed the whole inner wall out through the lattice as an opaque ring to 1.6 R. The glass mouth builds
		# the cleaved lip and walls, and fx_hull draws the shell's own back faces as pearl glass.
		if Eo.v2 == 0:
			var qd := Q - Eo.c
			var qe := maxf(Eo.edge(qd.dot(Eo.t1), qd.dot(Eo.t2)), 0.0)
			var tip := clampf(1.0 - qe / maxf(Eo.w, 1e-4), 0.0, 1.0)
			shade = clampf((1.0 - tip * 0.82) * (0.65 + 0.35 * _nz(Q * 5.0 / maxf(Eo.R, 1e-3))), 0.05, 1.0)
			# Preserve exact reversed topological winding from outer CW (i0, i1, i2) so inner skin joins
			# the Sunward bevel rim and adjacent inner-skin faces with consistent opposite half-edge directions.
			_sw_skin_tri_exact(pt, Dp[i0] - n0 * Eo.th, Dp[i2] - n2 * Eo.th, Dp[i1] - n1 * Eo.th, -n0, -n2, -n1, Color(PART_SKIN, shade, 0, 1))
		elif Eo.v2 != 4 and nsum.dot(Eo.n) > -0.75:
			# Issue 4134: nor does a plate's own inner wall. Built hulls are double walled, and "a plate's thickness in" from a
			# face that looks into the ship is out: it drew the wall again on top of the plating, as dark ragged patches
			# round a Directorate bay.
			_tri(pt, Dp[i0] - n0 * Eo.th, Dp[i1] - n1 * Eo.th, Dp[i2] - n2 * Eo.th, -n0, -n1, -n2, -nsum, Color(PART_SKIN, shade, 0, 1))
		if maxf(pm[i0], maxf(pm[i1], pm[i2])) > Eo.R * 0.01 and not Eo.through and not authored:
			_cup_tri(pt, Eo, lents, a, b, c, nsum)
	_give_overlays(skins, parts)
	out["parts"] = parts
	out["edges"] = edges
	out["rem"] = rem


# Issue 3080: the overlay skins over the stand-in's still patches (no mark moves or cuts them), patch by patch: a patch
# wholly under a mark's overlay takes its lifted copy at once; one partly under it tests each triangle as _surface does.
static func _still_overlays(stand: PROXY.Stand, still: PackedInt32Array, lists: Array, maps: Array, lin: Array, parts: Array,
		P: PackedVector3Array, idx: PackedInt32Array, N: PackedVector3Array, nb: Basis, ovl: float, pose := Transform3D()) -> void:
	var has_n := N.size() == P.size()
	var packed := perf6
	var ones := {}   # entry index -> its Marks
	var hits := PackedInt32Array()
	var skins := Overlays.new(parts.size() if packed else 0)
	for k in range(0, still.size(), 2):
		var l := still[k]
		var li := still[k + 1]
		var lents: Array = lists[li]
		var lmap: PackedInt32Array = maps[li]
		var rel: PackedByteArray = lin[li]
		for lj in lents.size():
			var Em: Ent = lents[lj]
			if rel[lj] == PROXY.O_OUT or Em.ov <= 0.0:
				continue
			var pt: Part = _part_of(parts, lmap[lj])
			var col := Color(float(Em.style) / 32.0, 0, 0, 1)
			if rel[lj] == PROXY.O_IN:
				var soup: Array = PROXY.lifted(stand, l, P, idx, N, nb, ovl, pose)
				var spos: PackedVector3Array = soup[0]
				var snrm: PackedVector3Array = soup[1]
				if packed:
					skins.add_all(lmap[lj], spos, snrm, Em)
					continue
				var cnt := spos.size()
				pt.opos.append_array(spos)
				pt.onrm.append_array(snrm)
				var cc := PackedColorArray()
				cc.resize(cnt)
				cc.fill(col)
				pt.ocol.append_array(cc)
				continue
			var s0 := l * PROXY.LEAF
			if packed:
				var ei := lmap[lj]
				if not ones.has(ei):
					ones[ei] = Marks.new([Em])
				var one: Marks = ones[ei]
				var order := stand.order
				var far := Em.ov + Em.hl
				var at := Em.c
				for kk in range(s0, mini(s0 + PROXY.LEAF, stand.tris)):
					var t: int = order[kk]
					var i0 := idx[t * 3]
					var i1 := idx[t * 3 + 1]
					var i2 := idx[t * 3 + 2]
					var a := P[i0]
					var b := P[i1]
					var c := P[i2]
					var Q := (a + b + c) / 3.0
					var trr := sqrt(maxf(Q.distance_squared_to(a), maxf(Q.distance_squared_to(b), Q.distance_squared_to(c))))
					var reach := far + trr
					if Q.distance_squared_to(at) > reach * reach:
						continue
					var n0 := (nb * N[i0]).normalized() if has_n else Vector3.UP
					var n1 := (nb * N[i1]).normalized() if has_n else Vector3.UP
					var n2 := (nb * N[i2]).normalized() if has_n else Vector3.UP
					var nsum := n0 + n1 + n2
					one.overlays(a, b, c, Q, trr, nsum, PackedByteArray(), hits)
					if not hits.is_empty():
						skins.add(ei, a + n0 * ovl, b + n1 * ovl, c + n2 * ovl, n0, n1, n2, nsum, Em)
				continue
			for kk in range(s0, mini(s0 + PROXY.LEAF, stand.tris)):
				var t: int = stand.order[kk]
				var i0 := idx[t * 3]
				var i1 := idx[t * 3 + 1]
				var i2 := idx[t * 3 + 2]
				var a := P[i0]
				var b := P[i1]
				var c := P[i2]
				var Q := (a + b + c) / 3.0
				var trr := sqrt(maxf(Q.distance_squared_to(a), maxf(Q.distance_squared_to(b), Q.distance_squared_to(c))))
				var reach := Em.ov + Em.hl + trr
				if Q.distance_squared_to(Em.c) > reach * reach:
					continue
				var n0 := (nb * N[i0]).normalized() if has_n else Vector3.UP
				var n1 := (nb * N[i1]).normalized() if has_n else Vector3.UP
				var n2 := (nb * N[i2]).normalized() if has_n else Vector3.UP
				if _tri_in_overlay(a, b, c, Q, Em, n0 + n1 + n2):
					_otri(pt, a + n0 * ovl, b + n1 * ovl, c + n2 * ovl, n0, n1, n2, n0 + n1 + n2, col)
	_give_overlays(skins, parts)


static func _cup_tri(pt: Part, E: Ent, ents: Array, a: Vector3, b: Vector3, c: Vector3, nsum: Vector3) -> void:
	var fa := cup_at(a, E, ents)
	var fb := cup_at(b, E, ents)
	var fc := cup_at(c, E, ents)
	var fn := (fb - fa).cross(fc - fa)
	if fn.length_squared() < 1e-20:
		return
	fn = fn.normalized()
	if fn.dot(nsum + E.n) < 0.0:
		fn = -fn
	var shade := 0.4 + 0.3 * _nz((a + b + c) * (3.0 / maxf(E.R, 1e-3)))
	_tri(pt, fa, fb, fc, fn, fn, fn, fn, Color(PART_CUP, shade, 0, 1))
	if E.walls:
		pt.cup_f.append(fa)
		pt.cup_f.append(fb)
		pt.cup_f.append(fc)
		pt.cup_o.append(a + buckle_at(a, ents))
		pt.cup_o.append(b + buckle_at(b, ents))
		pt.cup_o.append(c + buckle_at(c, ents))


# Frames (across the ship) and deck layers (level, when the hole faces sideways) sliced through a cavity: each slice of
# the floor stood up as a wall to just under the skin, with a ragged top, some blown away.
static func _throat(pt: Part, E: Ent, wound_kind := 0) -> void:
	var first_vertex := pt.pos.size()
	var depth := E.recess_depth()
	var centre := E.c - E.n * depth
	var count := 12 if wound_kind in [2, 3] else 32
	for i in count:
		var rings: Array = []
		for j in [i, (i + 1) % count]:
			var angle := float(j) * TAU / count
			var radial := E.t1 * cos(angle) + E.t2 * sin(angle)
			var rr := E.reach_at(angle)
			if wound_kind == 1: radial = E.t1 * cos(angle) * 1.15 + E.t2 * sin(angle) * 0.8
			rings.append(E.c + radial * rr * 1.04 - E.n * E.th * 0.2)
			rings.append(centre + radial * rr * 0.58)
		var a: Vector3 = rings[0]
		var b: Vector3 = rings[2]
		var c: Vector3 = rings[3]
		var d: Vector3 = rings[1]
		_quad(pt, a, b, c, d, (centre - (a + b) * 0.5).normalized(), Color(PART_CUP, 0.15, 0, 1))
		_tri(pt, centre - E.n * E.R * 0.15, d, c, E.n, E.n, E.n, E.n, Color(PART_CUP, 0.2, 0, 1))
		# Thick stepped collar, ending in curled tabs, diameter about 0.14 L.
		var reach := 2.15 if i % 4 < 2 else 1.25
		if wound_kind == 1: reach = 1.4
		var lipa := E.c + (a - E.c) * reach + E.n * E.R * 0.03
		var lipb := E.c + (b - E.c) * reach + E.n * E.R * 0.03
		var bend := E.n * E.R * (0.06 + E.petal(float(i) * TAU / count) * 0.18)
		_quad(pt, a, b, lipb + bend, lipa + bend, E.n, Color(PART_LIP, 0.6, 0, 1))
		_quad(pt, lipa, lipb, lipb + bend, lipa + bend, (lipa - E.c).normalized(), Color(PART_SKIN, 0.6, 0, 1))
	# Three actual cross members: 18 triangles, seated partway down the throat.
	for j in 3:
		var rib := E.c - E.n * depth * (0.3 + 0.16 * j) + E.t2 * E.R * (j - 1) * 0.38
		var a := rib - E.t1 * E.R * 0.9
		var b := rib + E.t1 * E.R * 0.9
		if wound_kind == 1:
			var pts := PackedVector3Array([a, rib + E.n * E.R * 0.3, b])
			_tube(pt, pts, E.R * 0.06, E.R * 0.035, Color(PART_BONE, 0.6, 0, 1))
		else:
			var side := E.t2 * E.R * 0.055
			var rise := E.n * E.R * 0.08
			_quad(pt, a - side, b - side, b + side, a + side, E.n, Color(PART_WALL, 0.7, 0, 1))
			_quad(pt, a - side, a + rise, b + rise, b - side, -E.t2, Color(PART_PIPE, 0.6, 0, 1))
			_quad(pt, a + rise, a + side, b + side, b + rise, E.t2, Color(PART_WALL, 0.6, 0, 1))
	if wound_kind == 1:
		_tissue(pt, E)
		for j in 3:
			var organ := E.c - E.n * depth * 0.6 + E.t1 * E.R * (j - 1) * 0.35
			_tube(pt, PackedVector3Array([organ - E.t2 * E.R * 0.12, organ + E.n * E.R * 0.06, organ + E.t2 * E.R * 0.12]), E.R * 0.14, E.R * 0.07, Color(PART_PIPE, 0.7, 0, 1))
	for i in range(first_vertex, pt.pos.size()):
		var behind := (E.c - pt.pos[i]).dot(E.n)
		if behind > E.cut: pt.pos[i] += E.n * (behind - E.cut)


static func _patch(pt: Part, E: Ent, hull) -> void:
	# Ray-fit replacement plate and weld ridge to the surviving real skin.
	var points := PackedVector3Array()
	for j in 9:
		var a := float(j % 8) * TAU / 8.0
		var p := E.c + (E.t1 * cos(a) + E.t2 * sin(a)) * E.R
		var h: Dictionary = hull.ray(p + E.n * E.R * 2.0, -E.n) if not is_same(hull, null) else {}
		# A raised plate needs supporting skin across its whole outline. On a
		# narrow tower or a steep curve the conforming patch overlay seals it.
		if h.is_empty() or absf(((h["p"] as Vector3) - p).dot(E.n)) > E.R * 0.22:
			return
		points.append((h["p"] as Vector3) + E.n * E.R * 0.045)
	for j in 8:
		_tri(pt, E.c + E.n * E.R * 0.045, points[j], points[j + 1], E.n, E.n, E.n, E.n, Color(PART_SKIN, 0.65, 0, 1))
	_tube(pt, points, E.R * 0.024, E.R * 0.024, Color(PART_LIP, 0.5, 0, 1))


static func _walls(pt: Part, E: Ent) -> void:
	var fam: Array = []
	var ax_a := Vector3.RIGHT if absf(E.n.x) < 0.75 else Vector3.BACK
	fam.append([ax_a, E.R * 0.5, E.p[4] / TAU * E.R * 0.5, 0.55])
	if absf(E.n.y) < 0.7:
		fam.append([Vector3.UP, E.R * 0.7, E.p[5] / TAU * E.R * 0.7, 0.75])
	var tw := E.R * 0.028
	var F := pt.cup_f
	var O := pt.cup_o
	var nt := F.size() / 3
	for f: Array in fam:
		var ax: Vector3 = f[0]
		var spc: float = f[1]
		var off: float = f[2]
		var shade: float = f[3]
		var o := ax * (tw * 0.5)
		for t in nt:
			var d0 := F[t * 3].dot(ax)
			var d1 := F[t * 3 + 1].dot(ax)
			var d2 := F[t * 3 + 2].dot(ax)
			var k0 := ceili((minf(d0, minf(d1, d2)) - off) / spc)
			var k1 := floori((maxf(d0, maxf(d1, d2)) - off) / spc)
			for kk in range(k0, k1 + 1):
				var v := off + kk * spc
				var pf := PackedVector3Array()
				var po := PackedVector3Array()
				for e3 in 3:
					var ia := t * 3 + e3
					var ib := t * 3 + (e3 + 1) % 3
					var da := F[ia].dot(ax) - v
					var db := F[ib].dot(ax) - v
					if da * db < 0.0:
						var u := da / (da - db)
						pf.append(F[ia].lerp(F[ib], u))
						po.append(O[ia].lerp(O[ib], u))
				if pf.size() != 2:
					continue
				var dep := ((po[0] - pf[0]).length() + (po[1] - pf[1]).length()) * 0.5
				if dep < E.th * 2.2:
					continue
				var mid := (pf[0] + pf[1]) * 0.5
				if _nz(mid * (3.0 / E.R) + Vector3(E.p[2], kk, E.p[3])) > 0.3:
					continue
				var tf0 := 0.88 + 0.06 * _nz(pf[0] * (5.0 / E.R))
				var tf1 := 0.88 + 0.06 * _nz(pf[1] * (5.0 / E.R))
				var t0 := pf[0].lerp(po[0], tf0)
				var t1 := pf[1].lerp(po[1], tf1)
				var col := Color(PART_WALL, shade, 0, 1)
				_quad(pt, pf[0] + o, pf[1] + o, t1 + o, t0 + o, ax, col)
				_quad(pt, pf[0] - o, pf[1] - o, t1 - o, t0 - o, -ax, col)
				var up := ((po[0] - pf[0]) + (po[1] - pf[1])).normalized()
				_quad(pt, t0 + o, t1 + o, t1 - o, t0 - o, up, col)


# ---------------------------------------------------------------- main thread: conduits, cables, spines, emitters

static func _tube(pt: Part, pts: PackedVector3Array, r0: float, r1: float, col: Color) -> void:
	var n := pts.size()
	if n < 2:
		return
	var sides := 8   # issue 2966 r6: six sides read as low-poly hoses at camera 26
	var prev_ring: Array = []
	for i in n:
		var tng := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var s1 := tng.cross(Vector3.UP if absf(tng.y) < 0.9 else Vector3.RIGHT).normalized()
		var s2 := tng.cross(s1)
		var rr := lerpf(r0, r1, float(i) / float(n - 1))
		var ring: Array = []
		for k in sides:
			var an := TAU * k / sides
			var dn := s1 * cos(an) + s2 * sin(an)
			ring.append([pts[i] + dn * rr, dn])
		if i > 0:
			for k in sides:
				var a: Array = prev_ring[k]
				var b: Array = prev_ring[(k + 1) % sides]
				var c: Array = ring[(k + 1) % sides]
				var d: Array = ring[k]
				var want: Vector3 = (a[1] as Vector3) + (c[1] as Vector3)
				_tri(pt, a[0], b[0], c[0], a[1], b[1], c[1], want, col)
				_tri(pt, a[0], c[0], d[0], a[1], c[1], d[1], want, col)
		prev_ring = ring


# Conduits running fore and aft across a cavity (some torn apart) and cables trailing out of the hole. Returns the torn
# ends and cable tips, where the sparks go: [[pos, dir], ...].
static func conduits(hull, pt: Part, E: Ent, ents: Array, r: RandomNumberGenerator) -> Array:
	var ends: Array = []
	if E.through or is_same(hull, null) or not E.conduits:
		return ends
	var u := (Vector3.RIGHT - E.n * E.n.x)
	if u.length_squared() < 0.05:
		u = E.t1
	u = u.normalized()
	var v := E.n.cross(u)
	var npipe := 2 + (1 if E.R > 1.2 else 0)
	for j in npipe:
		var off := (r.randf() - 0.5) * E.R * 1.1
		var lf := 0.3 + r.randf() * 0.4
		var pr := E.R * (0.03 + r.randf() * 0.03)
		var broken := r.randf() < 0.75
		var gc := (r.randf() - 0.5) * E.R * 0.8
		var gw := E.R * (0.12 + r.randf() * 0.25) if broken else 0.0
		var pts: Array = []      # per sample: a point, or 0 (torn gap), or 1 (no hull under it)
		var s := -E.R * 1.4
		var col := Color(PART_PIPE, 0.3 + 0.5 * r.randf(), 0, 1)
		while s <= E.R * 1.4 + 1e-4:
			if absf(s - gc) < gw:
				pts.append(0)
			else:
				var Q := E.c + u * s + v * off
				var h: Dictionary = hull.ray(Q + E.n * E.R * 1.5, -E.n)
				if h.is_empty():
					pts.append(1)
				else:
					var Os: Vector3 = h["p"]
					var dd := Os - E.c
					if E.edge(dd.dot(E.t1), dd.dot(E.t2)) > E.w * 0.9:
						pts.append(Os + buckle_at(Os, ents) - E.n * (E.th + pr * 1.3))
					else:
						var Fp := cup_at(Os, E, ents)
						var dep := (Os - Fp).dot(E.n)
						pts.append(Fp + E.n * clampf(dep * lf, pr * 1.2, maxf(dep - E.th - pr, pr * 1.2)))
			s += E.R * 0.15
		var k0 := 0
		while k0 < pts.size():
			if not (pts[k0] is Vector3):
				k0 += 1
				continue
			var k1 := k0
			var seg := PackedVector3Array()
			while k1 < pts.size() and pts[k1] is Vector3:
				seg.append(pts[k1])
				k1 += 1
			if seg.size() >= 2:
				_tube(pt, seg, pr, pr, col)
				if k0 > 0 and pts[k0 - 1] is int and int(pts[k0 - 1]) == 0:
					ends.append([seg[0], -u])
				if k1 < pts.size() and pts[k1] is int and int(pts[k1]) == 0:
					ends.append([seg[seg.size() - 1], u])
			k0 = k1
	var ncab := 1 + (1 if E.bend > 1.0 else 0)
	for j in ncab:
		var an := r.randf() * TAU
		var rr := E.R * (0.25 + r.randf() * 0.35)
		var Q := E.c + (E.t1 * cos(an) + E.t2 * sin(an)) * rr
		var h: Dictionary = hull.ray(Q + E.n * E.R * 1.5, -E.n)
		if h.is_empty():
			continue
		var Fp := cup_at(h["p"], E, ents)
		var dep := ((h["p"] as Vector3) - Fp).dot(E.n)
		var st := Fp + E.n * dep * 0.25
		var rd := (E.t1 * cos(an) + E.t2 * sin(an))
		var side := E.n.cross(rd)
		var Lc := E.R * (0.45 + r.randf() * 0.35) + dep
		var ph := r.randf() * TAU
		var cp := PackedVector3Array()
		for k in 8:
			var tt := k / 7.0
			cp.append(st + E.n * (tt * Lc * 0.75) + rd * (tt * tt * Lc * 0.6) + side * (sin(tt * 4.0 + ph) * Lc * 0.08))
		_tube(pt, cp, E.R * 0.024, E.R * 0.018, Color(PART_PIPE, 0.15, 0, 1))
		ends.append([cp[7], (cp[7] - cp[6]).normalized()])
	return ends


# Chorus spine shafts stuck in the hull at a cluster's pits, leaning back the way they came.
static func spines(hull, pt: Part, E: Ent, back_dir: Vector3, r: RandomNumberGenerator) -> void:
	if is_same(hull, null):
		return
	var nsp := 0
	for s: Vector3 in E.subs:
		if nsp >= 4 or r.randf() < 0.4:
			continue
		var Q := E.c + E.t1 * s.x + E.t2 * s.y
		var h: Dictionary = hull.ray(Q + E.n * E.R, -E.n)
		if h.is_empty():
			continue
		var base: Vector3 = (h["p"] as Vector3) - E.n * absf(s.z) * 0.8
		var d := (back_dir.normalized() * 0.7 + E.n * 0.5 + Vector3(r.randf() - 0.5, r.randf() - 0.5, r.randf() - 0.5) * 0.3).normalized()
		var ln := E.R * (0.5 + r.randf() * 0.5)
		var sp := PackedVector3Array()
		for k in 5:
			sp.append(base + d * ln * (k / 4.0) + E.n.cross(d) * sin(k * 0.9) * ln * 0.03)
		_tube(pt, sp, absf(s.z) * 0.55, absf(s.z) * 0.08, Color(PART_BONE, 0.4 + 0.4 * r.randf(), 0, 1))
		nsp += 1


# ---------------------------------------------------------------- popped armour plates (issue 4188, LD-14 stage 1)
#
# A new hole's outer skin leaves the ship as one solid plate: the hull's own removed triangles, with their own UVs, normals,
# COLOR_0 and material, closed by a dark inner face and torn walls. The worker cuts and builds it with the wound; apply hands
# it to the eight-slot pool in layers/debris.gd. A hole pops once: the ship keeps a ledger of the holes it has opened.

const PLATE_TRIS := 1800      # outer triangles a plate keeps, the nearest to the middle of the hole (a dense breach removes 1,200 to 5,200)
const PLATE_SURFS := 3        # hull surfaces (draws) a plate may wear, the largest first
const PLATE_SINK := 0.45      # skin deeper under the hole than this share of its radius stays out of the plate
const PLATE_FACE := -0.2      # a face that looks this far into the ship is an inner wall, not plating


# The ship's ledger of opened holes: key -> (centre, radius). Every gathered surface carries it, so the worker can read which
# holes still owe a plate. Only apply writes it, and a ship never rebuilds while its last result is being applied.
static func popped_holes(s) -> Dictionary:
	if not s.has_meta("fx_popped_holes"):
		s.set_meta("fx_popped_holes", {})
	return s.get_meta("fx_popped_holes", {})


# Which hole this is: its seed and the point on the hull it was opened from. A later stage or a repeat hit widens it from that
# same point, even where the footprint slides its centre. The seed alone is not enough: the stage and heavy-hit formulas can
# give two holes in one section the same number.
static func hole_key(E: Ent) -> Vector4i:
	var at := Vector3i((E.hit_origin * 1000.0).round())
	return Vector4i(roundi(E.seed_v * 1000.0), at.x, at.y, at.z)


static func _hole_is_new(ledger: Dictionary, E: Ent) -> bool:
	if ledger.has(hole_key(E)):
		return false
	for v: Vector4 in ledger.values():
		if E.c.distance_squared_to(Vector3(v.x, v.y, v.z)) < v.w * v.w:
			return false   # opened where a plate has already gone
	return true


# entry index -> the skin pieces it tears out, for every open hole that has not popped yet ({}: nothing to do).
static func _owed_plates(surfs: Array, ents: Array, organic: bool) -> Dictionary:
	var out := {}
	if organic or surfs.is_empty() or not (surfs[0] as Dictionary).has("popped"):
		return out   # grown Chorus shell never pops metal plate
	var ledger: Dictionary = surfs[0]["popped"]
	for i in ents.size():
		var E: Ent = ents[i]
		if E.has_cut() and _hole_is_new(ledger, E):
			out[i] = []
	return out


# One surface's share of a plate: the outer-skin triangles the cut removed, and the (refined) arrays they index. Typed, as the
# worker's other holders are: untyped reads on these threads crashed once (issue 3250).
class Torn extends RefCounted:
	var arr: Array
	var P: PackedVector3Array
	var idx: PackedInt32Array
	var N: PackedVector3Array
	var nb: Basis
	var xf: Transform3D      # the part's own frame to the ship's
	var basis: Basis
	var flip := false        # a mirrored part: its winding turns over in the ship's frame
	var tris := PackedInt32Array()
	var dist := PackedFloat32Array()   # each triangle's squared distance from the middle of the hole
	var keep := PackedInt32Array()
	var mat: Material
	var worn: Material
	var fmt := 0


static func _tear_skin(torn: Dictionary, ents: Array, arr: Array, P: PackedVector3Array, idx: PackedInt32Array,
		N: PackedVector3Array, nb: Basis, cand: PackedInt32Array, tri_ri: PackedInt32Array, sd: Dictionary) -> void:
	var by_hole := {}
	var xf: Transform3D = sd["xf"]
	var basis: Basis = xf.basis
	var flip := basis.determinant() < 0.0
	for ci in cand.size():
		var ri: int = tri_ri[ci]
		if ri < 0 or not torn.has(ri):
			continue
		var E: Ent = ents[ri]
		var t: int = cand[ci]
		var a: Vector3 = P[idx[t * 3]]
		var b: Vector3 = P[idx[t * 3 + 1]]
		var c: Vector3 = P[idx[t * 3 + 2]]
		var d: Vector3 = (a + b + c) / 3.0 - E.c
		if d.dot(E.n) < -E.R * PLATE_SINK:
			continue
		var face: Vector3 = (c - a).cross(b - a)   # front faces wind clockwise
		if flip:
			face = -face
		if face.length_squared() < 1e-20 or face.normalized().dot(E.n) < PLATE_FACE:
			continue
		if not by_hole.has(ri):
			var fresh := Torn.new()
			fresh.arr = arr
			fresh.P = P
			fresh.idx = idx
			fresh.N = N
			fresh.nb = nb
			fresh.xf = xf
			fresh.basis = basis
			fresh.flip = flip
			fresh.mat = sd["mat"] as Material
			fresh.worn = _worn_source(sd)
			fresh.fmt = int(sd["fmt"])
			by_hole[ri] = fresh
			(torn[ri] as Array).append(fresh)
		var row: Torn = by_hole[ri]
		row.tris.append(t)
		row.dist.append(d.length_squared())


# The paint on screen over a surface: the ship's override when it has one, else the mesh's own.
static func _worn_source(sd: Dictionary) -> Material:
	for key: String in ["global_ov", "ov", "mat"]:
		var raw: Variant = sd.get(key)
		if raw is Material:
			return raw as Material
	return null


# Reading a hull's authored inside costs 10 ms or more on a dense one (it fetches mesh arrays). The hulls are gathered ahead of
# the fight, so it is read here and the frame a plate pops finds it ready. A hull with none yet is asked again later.
static func _warm_plate_back(s) -> void:
	if str(s.faction) == "chorus" or not bool(s.hull.authored) or s.has_meta("plate_inner"):
		return
	if load("res://fx/fx_fragments.gd").inner_finish(s).is_empty():
		s.remove_meta("plate_inner")


# The worker's plates: [{key, c, n, t1, t2, R, seed, tris, src, worn, parts}]. src is a mesh as build_meshes takes it: the hull's
# own surfaces, then the inner face; worn is the paint over each hull surface, and parts the way back from the plate to the hull
# part each surface came from (issue 4396, HULL.set_part_space), so its grain stays where the hull wore it.
static func _torn_plates(torn: Dictionary, ents: Array, q: float, cancel: HULL.GeometryCancel) -> Array:
	var out: Array = []
	for ei: int in torn:
		if _cancelled(cancel):
			return []
		var E: Ent = ents[ei]
		var pieces := _largest(torn[ei] as Array, PLATE_SURFS)
		# past the cap, keep the disc of plating round the middle of the hole: one solid piece, never a scatter
		var all := PackedFloat32Array()
		for pc: Torn in pieces:
			all.append_array(pc.dist)
		if all.is_empty():
			continue
		all.sort()
		var reach: float = all[mini(all.size(), PLATE_TRIS) - 1]
		var kept := 0
		var mid := Vector3.ZERO
		var area := 0.0
		for pc: Torn in pieces:
			for k in pc.tris.size():
				if pc.dist[k] > reach or kept >= PLATE_TRIS:
					continue
				kept += 1
				var t: int = pc.tris[k]
				pc.keep.append(t)
				var a: Vector3 = pc.P[pc.idx[t * 3]]
				var b: Vector3 = pc.P[pc.idx[t * 3 + 1]]
				var c: Vector3 = pc.P[pc.idx[t * 3 + 2]]
				var w: float = (b - a).cross(c - a).length()
				mid += (a + b + c) / 3.0 * w
				area += w
		if area <= 1e-12:
			continue
		var th := clampf(E.th, E.R * 0.06, E.R * 0.18)
		mid = mid / area - E.n * th * 0.5
		var src: Array = []
		var worn: Array = []
		var parts: Array = []
		for pc: Torn in pieces:
			if pc.keep.is_empty():
				continue
			src.append([_plate_face(pc, mid), pc.fmt & (Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES | CUSTOM_FORMATS), pc.mat])
			worn.append(pc.worn)
			parts.append([pc.xf.affine_inverse() * Transform3D(Basis.IDENTITY, mid), pc.basis.transposed()])
		src.append([_plate_back(pieces, mid, E.n * th, q), 0, null])
		out.append({"key": hole_key(E), "c": mid, "n": E.n, "t1": E.t1, "t2": E.t2, "R": E.R, "seed": E.seed_v, "tris": kept,
			"src": src, "worn": worn, "parts": parts})
	return out


# The `most` pieces with the most triangles, largest first (the earlier surface on a tie).
static func _largest(pieces: Array, most: int) -> Array[Torn]:
	var left := pieces.duplicate()
	var out: Array[Torn] = []
	while not left.is_empty() and out.size() < most:
		var best := 0
		for i in range(1, left.size()):
			if (left[i] as Torn).tris.size() > (left[best] as Torn).tris.size():
				best = i
		out.append(left[best] as Torn)
		left.remove_at(best)
	return out


# The outer face: one surface's kept triangles with every vertex channel the hull gave them, about the plate's own centre.
static func _plate_face(pc: Torn, mid: Vector3) -> Array:
	var ids := PackedInt32Array()
	var seen := {}
	var ni := PackedInt32Array()
	var order := PackedInt32Array([0, 2, 1]) if pc.flip else PackedInt32Array([0, 1, 2])
	for t: int in pc.keep:
		for k: int in order:
			var i: int = pc.idx[t * 3 + k]
			if not seen.has(i):
				seen[i] = ids.size()
				ids.append(i)
			ni.append(int(seen[i]))
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for ch in range(Mesh.ARRAY_TANGENT, Mesh.ARRAY_BONES):
		out[ch] = _pick_rows(pc.arr, ch, ids, pc.P.size())
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	for i: int in ids:
		pos.append(pc.P[i] - mid)
		if not pc.N.is_empty():
			nrm.append((pc.nb * pc.N[i]).normalized())
	out[Mesh.ARRAY_VERTEX] = pos
	if not nrm.is_empty():
		out[Mesh.ARRAY_NORMAL] = nrm
	if out[Mesh.ARRAY_TANGENT] is PackedFloat32Array:
		var T: PackedFloat32Array = out[Mesh.ARRAY_TANGENT]
		for k in range(0, T.size(), 4):
			var v: Vector3 = (pc.basis * Vector3(T[k], T[k + 1], T[k + 2])).normalized()
			T[k] = v.x
			T[k + 1] = v.y
			T[k + 2] = v.z
			if pc.flip:
				T[k + 3] = -T[k + 3]
		out[Mesh.ARRAY_TANGENT] = T
	out[Mesh.ARRAY_INDEX] = ni
	return out


# Rows `ids` of channel ch of a surface with nv vertices, in whatever type it is packed as (null: the surface has none).
static func _pick_rows(arr: Array, ch: int, ids: PackedInt32Array, nv: int) -> Variant:
	var src: Variant = arr[ch]
	if src is PackedVector2Array:
		var v: PackedVector2Array = src
		var o := PackedVector2Array()
		if v.size() != nv: return null
		for i: int in ids: o.append(v[i])
		return o
	if src is PackedColorArray:
		var v: PackedColorArray = src
		var o := PackedColorArray()
		if v.size() != nv: return null
		for i: int in ids: o.append(v[i])
		return o
	if src is PackedFloat32Array:
		var v: PackedFloat32Array = src
		var o := PackedFloat32Array()
		if v.is_empty() or v.size() % nv != 0: return null
		var width := v.size() / nv
		for i: int in ids: o.append_array(v.slice(i * width, (i + 1) * width))
		return o
	if src is PackedByteArray:
		var v: PackedByteArray = src
		var o := PackedByteArray()
		if v.is_empty() or v.size() % nv != 0: return null
		var width := v.size() / nv
		for i: int in ids: o.append_array(v.slice(i * width, (i + 1) * width))
		return o
	return null


# The inner face and the torn walls: the same triangles a plate's thickness in, turned over, and a strip under every edge only
# one triangle owns. It wears the hull's own inside (debris.gd pop_plate), so a plate seen from behind is never empty.
static func _plate_back(pieces: Array[Torn], mid: Vector3, sink: Vector3, q: float) -> Array:
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var rims := {}   # a run along an edge, one way -> its ends; a triangle running the other way takes it back off
	for pc: Torn in pieces:
		for t: int in pc.keep:
			var a: Vector3 = pc.P[pc.idx[t * 3]] - mid
			var b: Vector3 = pc.P[pc.idx[t * 3 + (2 if pc.flip else 1)]] - mid
			var c: Vector3 = pc.P[pc.idx[t * 3 + (1 if pc.flip else 2)]] - mid
			var n: Vector3 = (b - a).cross(c - a).normalized()   # front faces wind clockwise: this points into the plate
			pos.append_array(PackedVector3Array([a - sink, c - sink, b - sink]))
			nrm.append_array(PackedVector3Array([n, n, n]))
			var tri := PackedVector3Array([a, b, c])
			for k in 3:
				var e0: Vector3 = tri[k]
				var e1: Vector3 = tri[(k + 1) % 3]
				var k0 := _qk(e0, q)
				var k1 := _qk(e1, q)
				if k0 == k1:
					continue
				var rk: Variant = _dir_edge_key_v(k1, k0)
				var other: PackedVector3Array = rims.get(rk, PackedVector3Array())
				if not other.is_empty():
					rims[rk] = other.slice(2)
					continue
				var fk: Variant = _dir_edge_key_v(k0, k1)
				var own: PackedVector3Array = rims.get(fk, PackedVector3Array())
				own.append(e0)
				own.append(e1)
				rims[fk] = own
	for run: PackedVector3Array in rims.values():
		for j in range(0, run.size(), 2):
			var e0: Vector3 = run[j]
			var e1: Vector3 = run[j + 1]
			var n: Vector3 = sink.cross(e1 - e0).normalized()
			if n == Vector3.ZERO:
				continue   # an edge running straight in: no wall to stand
			pos.append_array(PackedVector3Array([e1, e0, e0 - sink, e1, e0 - sink, e1 - sink]))
			nrm.append_array(PackedVector3Array([n, n, n, n, n, n]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pos
	arr[Mesh.ARRAY_NORMAL] = nrm
	# the debris plates' own vertex layout (colour and UV), so this draws with the pipeline their warm-up built
	var col := PackedColorArray()
	col.resize(pos.size())
	col.fill(Color(0, 0, 0, 1))
	arr[Mesh.ARRAY_COLOR] = col
	var uv := PackedVector2Array()
	uv.resize(pos.size())
	arr[Mesh.ARRAY_TEX_UV] = uv
	return arr


# Throw the plates of the holes this rebuild opened, then note every hole it drew. A ship restored with old wounds under the
# load cover only fills its ledger: that plating went in an earlier fight.
static func _pop_plates(fx, s, ents: Array, res: Dictionary) -> void:
	var ledger := popped_holes(s)
	var plates: Array = res.get("plates", [])
	res.erase("plates")
	var debris = load("res://fx/layers/debris.gd")
	var hidden: bool = debris.ATLAS_STOCK.phase == "cover"
	for plate: Dictionary in plates:
		if hidden or ledger.has(plate["key"]) or is_same(plate.get("mesh"), null):
			continue
		var skins: Array = []
		for i in (plate["worn"] as Array).size():
			skins.append(_plate_skin(fx, s, plate["worn"][i], plate["parts"][i]))
		debris.pop_plate(fx, s, plate, skins)
	for e: Ent in ents:
		if e.has_cut() and not ledger.has(hole_key(e)):
			ledger[hole_key(e)] = Vector4(e.c.x, e.c.y, e.c.z, e.R)


# The plate's paint: the hull's own surface exactly as the damaged ship wears it, with no mouths to cut it and its lights out.
# part: [plate space to the hull part's, the same for normals] (_torn_plates).
static func _plate_skin(fx, s, worn: Material, part: Array) -> ShaderMaterial:
	var surface := (fx.hull_damage_template(worn, s.hull.L, false) as ShaderMaterial).duplicate() as ShaderMaterial
	HULL.set_v2(surface, wound_of(str(s.faction)) if WOUNDS.v2() else {})
	surface.set_shader_parameter("fx_power", 0.0)
	HULL.set_part_space(surface, part[0], part[1])
	return surface


# ---------------------------------------------------------------- ship side: gather, rebuild, apply

static func is_turret_mesh(s, mi: Node) -> bool:
	var hull = s.hull
	if hull == null or not ("_turret_of" in hull):
		return false
	if (hull._turret_of as Dictionary).has(mi.get_instance_id()):
		return true
	return hull._turret_above(mi, s.root) >= 0


static func is_moving_damage_mesh(s, mi: Node) -> bool:
	return is_turret_mesh(s, mi) or s.hull._door_above(mi, s.root) >= 0


static func gather(s) -> Array:
	var out: Array = []
	# (F3: a ship whose node was freed before its first rebuild came round has nothing to gather)
	if not is_instance_valid(s.root) or not s.root.is_inside_tree():
		return out
	# in the hull's pose when the ship was added (the frame of its analysis and of the damage root, which follows it)
	var inv: Transform3D = s.hull_motion().affine_inverse() * s.root.global_transform.affine_inverse()
	var ledger := popped_holes(s)
	_warm_plate_back(s)
	for m in s.meshes:
		if not is_instance_valid(m):
			continue
		var mi := m as MeshInstance3D
		if mi == null or mi.is_queued_for_deletion() or not mi.is_inside_tree():
			continue
		var am := mi.mesh as ArrayMesh
		if am == null:
			continue
		# Doors and turrets move independently of the hull frame in which these scars are baked.
		if is_moving_damage_mesh(s, mi):
			continue
		if am.get_blend_shape_count() > 0:
			continue
		var xf: Transform3D = inv * mi.global_transform
		var aabb: AABB = xf * am.get_aabb()
		for si in am.get_surface_count():
			if am.surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			out.append({"mi": mi, "mid": mi.get_instance_id(), "si": si, "arrays": s.arrays_of(am, si), "xf": xf, "aabb": aabb,
				"fmt": am.surface_get_format(si), "mat": am.surface_get_material(si), "mesh": am,
				"lods": PROXY.surface_lods(am, si), "popped": ledger,
				"plating": not HULL.interior_material(am.surface_get_material(si)),
				"ov": mi.get_surface_override_material(si), "global_ov": mi.material_override, "n": am.get_surface_count(),
				"authored": s.hull.authored, "interior": s.hull.authored and HULL.interior_material(am.surface_get_material(si)) and not am.surface_get_material(si).resource_name.ends_with("_inside_skin")})
	return out


# One mesh's arrays from every entry's parts (the interior, or the overlay skins), each vertex carrying its entry's data:
# CUSTOM0 (centre, R), CUSTOM1 (normal, opened at), CUSTOM2 (cavity depth, heat, seed, style), CUSTOM3 (slot dir, half length).
static func _merged(ents: Array, parts: Array, overlay: bool):
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var c2 := PackedFloat32Array()
	var c3 := PackedFloat32Array()
	for i in ents.size():
		var E: Ent = ents[i]
		var pt: Part = parts[i]
		var pp: PackedVector3Array = pt.opos if overlay else pt.pos
		if pp.is_empty():
			continue
		pos.append_array(pp)
		nrm.append_array(pt.onrm if overlay else pt.nrm)
		col.append_array(pt.ocol if overlay else pt.col)
		var cnt := pp.size()
		c0.append_array(_rep4(Vector4(E.c.x, E.c.y, E.c.z, E.R), cnt))
		c1.append_array(_rep4(Vector4(E.n.x, E.n.y, E.n.z, E.t0), cnt))
		# the overlay's CUSTOM2.x is the halo extent in units of R (the interior's is the cavity depth)
		var c2x: float = (E.halo / maxf(E.R, 1e-4)) if overlay else (E.recess_depth() if not E.through else E.R * 0.2)
		c2.append_array(_rep4(Vector4(c2x, E.heat, E.seed_v, float(E.style)), cnt))
		c3.append_array(_rep4(Vector4(E.dir.x, E.dir.y, E.dir.z, E.hl), cnt))
	if pos.size() < 3:
		return null
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pos
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_CUSTOM0] = c0
	arr[Mesh.ARRAY_CUSTOM1] = c1
	arr[Mesh.ARRAY_CUSTOM2] = c2
	arr[Mesh.ARRAY_CUSTOM3] = c3
	return arr


static func custom_flags() -> int:
	var f := Mesh.ARRAY_CUSTOM_RGBA_FLOAT
	return (f << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (f << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) | (f << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) | (f << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)


static func _rep4(v: Vector4, n: int) -> PackedFloat32Array:
	var one := PackedFloat32Array([v.x, v.y, v.z, v.w])
	return POOLS.repeat_f(one, n)


# Issue 4171: every hit under fire rebuilds the wounds, and each rebuild made and dressed both wound materials again. A
# ship keeps them for as long as everything they are made from stays the same. No rebuild data goes into them: the meshes
# carry that.
static func _kept_wound_mat(s, slot: String, look: Array) -> ShaderMaterial:
	var kept: Array = s._wound_mats.get(slot, [])
	return kept[1] if not kept.is_empty() and kept[0] == look else null


static func _dress_hole(m: ShaderMaterial, s, wv: Dictionary, v2k: int, glow: Color) -> void:
	m.set_shader_parameter("glow", Vector3(glow.r, glow.g, glow.b))
	m.set_shader_parameter("wound_kind", int(s.fac.get("wound_kind", 0)))
	if v2k >= 0:
		set_v2_look(m, wv)
		RUPTURE.bind_interior(m, wv.interior)
		RUPTURE.bind_tissue(m, RUPTURE.palette(wv.interior) if RUPTURE.enabled() else {}, "v2_")
		m.set_shader_parameter("v2_bone", RUPTURE.role_rgb(wv.interior, "bone"))
		m.set_shader_parameter("v2_organ", RUPTURE.role_rgb(wv.interior, "tendon"))
		if v2k == 4:
			m.set_shader_parameter("v2_wall_max", float(wv.interior.get("wall_max", 0.11)))


static func _dress_mark(m: ShaderMaterial, s, wv: Dictionary, v2k: int, glow: Color, wc: Color, acid: Color) -> void:
	m.set_shader_parameter("wound_kind", int(s.fac.get("wound_kind", 0)))
	m.set_shader_parameter("glow", Vector3(glow.r, glow.g, glow.b))
	m.set_shader_parameter("weapon", Vector3(wc.r, wc.g, wc.b))
	m.set_shader_parameter("acid_tint", Vector3(acid.r, acid.g, acid.b))
	if v2k >= 0:
		set_v2_look(m, wv)


# Returns true only when a drawn hull mesh was swapped or restored.
static func apply(fx, s, job: Dictionary) -> bool:
	var res: Dictionary = job.get("out", {})
	if res.is_empty():
		return false
	# (F3: the ship's nodes were freed while its rebuild ran on the worker: nothing left to show it on)
	if not is_instance_valid(s.root) or not s.root.is_inside_tree() or not is_instance_valid(s._dmg_root):
		return false
	var t_b := Time.get_ticks_usec()
	build_meshes(res)
	t_b = fx.pend("ba_build", t_b)
	var orig: Array = job["surfs"]
	var meshes: Dictionary = res.get("meshes", {})
	var by_mi := {}
	for k in orig.size():
		var sd: Dictionary = orig[k]
		# (F3: untyped first, so a hull freed while its rebuild ran is skipped instead of erroring on the typed assign)
		var mi0 = sd["mi"]
		if not is_instance_valid(mi0):
			continue
		var mi: MeshInstance3D = mi0
		# Retirement can unbind a still-valid node while the worker finishes. Do not put its mesh back.
		if mi.is_queued_for_deletion() or mi.mesh == null:
			continue
		if not by_mi.has(mi):
			by_mi[mi] = []
		(by_mi[mi] as Array).append(k)
	var swapped := false
	for mi in by_mi:
		var ks: Array = by_mi[mi]
		var sd0: Dictionary = orig[ks[0]]
		# Issue 3221 / Wave 6B: keep automatic LOD scaling on damaged meshes; SH.MARK uses a view-space depth bias so
		# copied full-detail overlays stay cleanly ahead of coarser automatic hull LODs at tactical zoom without clamping
		# mi.lod_bias to 128.0.
		if not mi.has_meta("fx_lod0"):
			mi.set_meta("fx_lod0", mi.lod_bias)
		mi.lod_bias = float(mi.get_meta("fx_lod0"))
		var am = meshes.get(int(sd0["mid"]))
		if am == null:
			if mi.mesh != sd0["mesh"]:
				mi.mesh = sd0["mesh"]
				swapped = true
				_restore_overrides(mi, orig, ks)
			continue
		if mi.mesh != am:
			mi.mesh = am
			swapped = true
			_restore_overrides(mi, orig, ks)
	clear_nodes(s)
	var ents: Array = job["ents"]
	s.set_meta("fx_drawn_ents", ents)
	var ends_by: Array = res.get("ends", [])
	var glow: Color = s.fac.get("damage_glow", Color(1.0, 0.45, 0.12))
	# R416 (issue 1741): with Wounds V2 on, every wound shader reads the faction's own profile (faction_looks.json "wound")
	var wv: Dictionary = wound_of("" if s.get("faction") == null else str(s.get("faction"))) if WOUNDS.v2() else {}
	var v2k: int = int(wv.get("kind", 0)) if not wv.is_empty() else -1
	if v2k >= 0:
		glow = RUPTURE.light_colour(wv.interior)
	t_b = fx.pend("ba_swap", t_b)
	_inside_overlay(fx, s, by_mi.keys(), ents, glow)
	t_b = fx.pend("ba_overlay", t_b)
	# Section emitters are allocated once per ship by fx_ship, including burning.
	var inside = res.get("inside")
	if inside != null:
		var mi := MeshInstance3D.new()
		mi.name = "fx_damage_inside"
		mi.mesh = inside
		var look := [fx, v2k, glow, int(s.fac.get("wound_kind", 0)), RUPTURE.enabled(), wv.hash()]
		var m := _kept_wound_mat(s, "hole", look)
		if m == null:
			m = fx.mat(SH.HOLE, 0)
			_dress_hole(m, s, wv, v2k, glow)
			s._wound_mats["hole"] = [look, m]
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		s._dmg_root.add_child(mi)
		s._hole_nodes.append(mi)
		if v2k >= 0:
			inside_lights(fx, s, mi, ents, glow)
	var skin = res.get("skin")
	if skin != null:
		var mo := MeshInstance3D.new()
		mo.name = "fx_damage_marks"
		mo.mesh = skin
		var wc: Color = s.fac.get("weapon", Color(1, 0.6, 0.3))
		var acid: Color = s.acid_colour()
		var look2 := [fx, v2k, glow, int(s.fac.get("wound_kind", 0)), wc, acid, wv.hash()]
		var m2 := _kept_wound_mat(s, "mark", look2)
		if m2 == null:
			m2 = fx.mat(SH.MARK, 1)
			_dress_mark(m2, s, wv, v2k, glow, wc, acid)
			s._wound_mats["mark"] = [look2, m2]
		mo.material_override = m2
		mo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		s._dmg_root.add_child(mo)
		s._hole_nodes.append(mo)
	# Issue 1232 (Neon's death audit F8.2): every rebuild also made an empty sprite batch, an empty spark batch, their two
	# materials and a node to hold them; nothing ever filled them, so they are gone.
	t_b = fx.pend("ba_nodes", t_b)
	_pop_plates(fx, s, ents, res)
	fx.pend("ba_plates", t_b)
	return swapped


# Issue 3019: open (or close) the skin over the ship's heavy Chorus wounds without rebuilding any geometry. The same
# meshes a rebuild would gather take their damage surfaces with the drawn cutouts plus the wound mouths.
static func refresh_skin(fx, s) -> void:
	if s.dead or s.gone or not is_instance_valid(s.root) or not s.root.is_inside_tree() or not is_instance_valid(s._dmg_root):
		return
	var mis: Array = []
	for m in s.meshes:
		if not is_instance_valid(m): continue   # issue 4502: before the cast, which reads a freed part in the release build
		var mi := m as MeshInstance3D
		if mi == null or mi.is_queued_for_deletion() or not mi.is_inside_tree():
			continue
		var am := mi.mesh as ArrayMesh
		if am == null or am.get_blend_shape_count() > 0 or is_moving_damage_mesh(s, mi):
			continue
		mis.append(mi)
	_inside_overlay(fx, s, mis, s.get_meta("fx_drawn_ents", []), Color.WHITE)


# The actual surface material owns discard and burnt back faces. Overlays cannot
# remove the opaque skin below them. Work in the damage root frame, including mirrors.
static func _inside_overlay(fx, s, mis: Array, ents: Array, glow: Color) -> void:
	if s.dead or (fx != null and fx.compat):
		return
	var mouths := _mouth_uniforms(ents, RUPTURE.skin_mouths(s))
	var wv: Dictionary = wound_of("" if s.get("faction") == null else str(s.get("faction"))) if WOUNDS.v2() else {}
	var v2_key: Array = HULL.v2_cache_key(wv)
	var wear_on: bool = "hull_wear" in s
	var wear_p: Array = s.wear_patches() if wear_on else []
	for m in mis:
		if not is_instance_valid(m):
			continue
		var mi: MeshInstance3D = m
		var mesh := mi.mesh
		# Eclipse reassembly can find a valid mesh instance with no mesh resource to paint.
		if mesh == null or mi.is_queued_for_deletion():
			continue
		if mi.has_meta("fx_sealed_interior"):
			mi.visible = int(mouths.get("count", 0)) > 0
		var frame: Transform3D = s._dmg_root.global_transform.affine_inverse() * mi.global_transform
		var override: Material = mi.material_override
		mi.material_override = null
		var has_damage := false
		for si in mesh.get_surface_count():
			var src: Material = override if override != null else mi.get_active_material(si)
			var base := mesh.surface_get_material(si)
			if HULL.interior_material(base) and not base.resource_name.ends_with("_inside_skin"):
				# R416 5.3: once the ship is open, its built interior takes the faction's interior shader, lit only where a
				# mouth looks into it (no cost before the first opening)
				if not wv.is_empty() and int(mouths.get("count", 0)) > 0:
					mi.set_surface_override_material(si, _interior_v2(s, mi, si, base, frame, mouths, wv))
				elif si < mi.get_surface_override_material_count() and mi.get_surface_override_material(si) != null and (mi.get_meta("fx_interior_v2", {}) as Dictionary).values().has(mi.get_surface_override_material(si)):
					mi.set_surface_override_material(si, null)   # every mouth closed (repair, revive): the built interior goes dark again
				continue
			if fx == null:
				mi.set_surface_override_material(si, HULL.damage_material(src, frame, mouths, s.hull.L, s.get("faction") == "chorus"))
				continue
			var surface: ShaderMaterial = s.damage_surface(fx, mi, si, src)
			HULL.set_damage_pose(surface, frame, mouths)
			HULL.set_v2(surface, wv, v2_key)
			if wear_on:
				HULL.set_wear(surface, float(s.hull_wear), wear_p)   # issue 1235: wear as HP falls
			if mi.get_surface_override_material(si) != surface:
				mi.set_surface_override_material(si, surface)
			s._damage_surfaces_assigned = true
			has_damage = true
		if has_damage:
			s.track_damage_mesh(mi)
		if mi.has_meta("fx_inside"):
			mi.material_overlay = null
			mi.remove_meta("fx_inside")


# One V2 interior material per ship surface, kept on the mesh and re-posed on every rebuild.
static func _interior_v2(s, mi: MeshInstance3D, si: int, base: Material, frame: Transform3D, mouths: Dictionary, wv: Dictionary) -> ShaderMaterial:
	var cache: Dictionary = mi.get_meta("fx_interior_v2", {})
	var m: ShaderMaterial = cache.get(si)
	if m == null:
		m = HULL.interior_material_v2(base, frame, mouths, wv, s.hull.L)
		cache[si] = m
		mi.set_meta("fx_interior_v2", cache)
	else:
		HULL.set_interior_pose(m, frame, mouths)
	return m


static func _mouth_uniforms(ents: Array, skin: Array = []) -> Dictionary:
	var out := {"count": 0, "mouths": [], "axes": [], "tangents": [], "shapes": [], "tears": []}
	# Issue 3019: a heavy Chorus wound's bowl is cut through the skin with the same mouth (rupture.gd skin_mouths).
	for spec: Array in skin:
		if int(out["count"]) >= HULL.MOUTHS:
			break
		for k in 4:
			out[["mouths", "axes", "tangents", "shapes"][k]].append(spec[k])
		# Run 7: a bowl's broken shell (outline plates, cracks and their stops) rides in the spare tear slot.
		out["tears"].append(spec[4] if spec.size() > 4 else Vector4.ZERO)
		out["count"] = int(out["count"]) + 1
	# Issue 3019 run 2: the first `bowls` mouths are heavy-wound bowls. Inside them the hull cuts every face of its skin and
	# its built interior down to the cut depth, so no rib, deck or frame stands across the bowl.
	out["bowls"] = int(out["count"])
	for e in ents:
		var E: Ent = e
		if not E.has_cut():
			continue
		var centers: Array = [[E.c, E.R, 2.0 if E.kind == K_SLOT else 0.0, E.p[5], 0.0, E.cut]]
		if not E.panes.is_empty():
			# Issue 4134: one straight-edged mouth per row of the outline table. The shader drops what any mouth cuts, so
			# the hole on screen is the same union of panes Ent.edge answers for. Lift smaller panes along E.n and extend
			# cut depth by the same lift so fx_hull.gd's [-cut, 0.45 * r] height slab matches the full wound [-E.cut, 0.45 * E.R]
			# without changing any shader source.
			centers = []
			for i in range(0, E.panes.size(), Ent.PANE):
				var rp := E.panes[i + 2]
				var lift := maxf((E.R - rp) * 0.45, 0.0)
				centers.append([E.c + E.t1 * E.panes[i] + E.t2 * E.panes[i + 1] + E.n * lift, rp, 4.0, E.panes[i + 4], E.panes[i + 3], E.cut + lift])
		if E.kind == K_CLUSTER:
			centers = []
			for sub in E.subs:
				if sub.z < 0.0:
					centers.append([E.c + E.t1 * sub.x + E.t2 * sub.y, -sub.z, 3.0, E.p[5], 0.0, E.cut])
		for spec in centers:
			if int(out["count"]) >= HULL.MOUTHS:
				push_error("breach shader mouth capacity exceeded")
				break
			var p: Vector3 = spec[0]
			var tangent: Vector3 = E.dir if E.kind == K_SLOT else E.t1
			out["mouths"].append(Vector4(p.x, p.y, p.z, spec[1]))
			out["axes"].append(Vector4(E.n.x, E.n.y, E.n.z, float(spec[5])))
			out["tangents"].append(Vector4(tangent.x, tangent.y, tangent.z, E.hl))
			out["shapes"].append(Vector4(spec[2], E.p[0], E.p[1], E.p[2]))
			out["tears"].append(Vector4(spec[3], E.p[3], E.p[4], spec[4]))
			out["count"] = int(out["count"]) + 1
	if int(out["count"]) == 0:
		return {"count": 0}
	for key in ["mouths", "axes", "tangents", "shapes", "tears"]:
		while out[key].size() < HULL.MOUTHS:
			out[key].append(Vector4.ZERO)
	return out

static func _restore_overrides(mi: MeshInstance3D, orig: Array, ks: Array) -> void:
	if not ks.is_empty():
		mi.material_override = orig[ks[0]].get("global_ov")
	for k in ks:
		var sd: Dictionary = orig[k]
		if sd["ov"] != null and int(sd["si"]) < mi.get_surface_override_material_count():
			mi.set_surface_override_material(int(sd["si"]), sd["ov"])


static func clear_nodes(s) -> void:
	for n in s._hole_nodes:
		if is_instance_valid(n):
			# Issue 4402: queue_free keeps the node a child until the frame ends, so Godot renamed every second rebuild's
			# wound. The target silhouette and the wreck copy both find it by exact name: free the name now.
			(n as Node).name = &"fx_damage_retired"
			(n as Node).queue_free()
	s._hole_nodes = []
	for l in s._hole_lights:
		l["on"] = false
	s._hole_lights = []


# ---------------------------------------------------------------- weapon marks (R43)

# The mark a hit leaves, by look and weight, at a hull point (ship frame). dir: the shot's direction (ship frame).
# Returns the entries to add (a gauss slug makes two: the entry and the spalled exit).
static func marks_for(hull, look: String, w: int, p: Vector3, n: Vector3, dir: Vector3, seed_v: float, faction := "", grow := 1.0, section_damage := 1.0) -> Array:
	# Issue 1235 (Neon audit F1.1): the size used to fall to 12% on a healthy section (0.12 + 0.88 d^0.9), so a first
	# torpedo on a fresh ship left a sub-pixel crater at the battle camera and only popped to size when the next sync
	# regraded it. A mark is now at least MARK_FLOOR of its full size and still grows with the section's damage.
	var L: float = hull.L * mark_scale(section_damage)
	var out: Array = []
	var wk: float = [0.7, 0.85, 1.0, 1.25, 1.5][clampi(w, 0, 4)]
	var g := grow
	var tang := (dir - n * dir.dot(n))
	if tang.length_squared() < 0.01:
		tang = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT)
	tang = tang.normalized()
	# R416 (issue 1741), Wounds V2 on: the target faction's wound kind, and three weapons get marks of their own
	var v2k := -1
	if WOUNDS.v2():
		v2k = int(wound_of(faction).get("kind", 0))
		match look:
			"prism":
				out.append(crater(p, n, L * 0.018 * wk * g, L * 0.004 * wk, seed_v, S_PRISM))
			"star":
				out.append(crater(p, n, L * 0.04 * wk * g, L * 0.006 * wk, seed_v, S_STAR))
			"nlance":
				var cut_dir := n.cross(tang)
				var side := n.cross(cut_dir).normalized()
				var R0: float = L * 0.003 * wk * sqrt(g)
				for k in 3:
					var e3 := slot(hull, p + side * R0 * 3.2 * (k - 1), n, cut_dir, R0, L * 0.03 * wk * g * (1.0 - 0.15 * absf(k - 1)), seed_v + k * 0.31)
					e3.style = S_NLANCE
					out.append(e3)
	match look if out.is_empty() else "":
		"lance", "nlance", "needle", "pulsar", "las":
			# the beam drags across the plate: the cut runs across the line of fire; repeats lengthen it
			var cut_dir := n.cross(tang)
			var R: float = L * 0.0045 * wk * (0.6 if look in ["needle", "las"] else 1.0) * sqrt(g)
			var e := slot(hull, p, n, cut_dir, R, L * 0.035 * wk * g, seed_v)
			if look == "nlance":
				e.style = S_NLANCE
			out.append(e)
		"ion":
			out.append(surface(p, n, L * 0.06 * wk * g, seed_v, S_ION))
		"doom":
			# Issue 4533: the Corona Arc cuts one long trench in the null lance's violet (R372), not a blue ion fern
			var arc := slot(hull, p, n, n.cross(tang), L * 0.006 * wk * sqrt(g), L * 0.05 * wk * g, seed_v)
			arc.style = S_NLANCE
			out.append(arc)
		"macro", "battery", "auto", "scatter", "prism", "guns":
			if look in ["auto", "scatter", "guns"]:
				# light guns chip and scratch; they never open the hull (pits only, nothing torn through)
				out.append(cluster(p, n, L * 0.025 * wk * g, 7, L * 0.004, 0.0, seed_v, S_FLAK))
			else:
				out.append(crater(p, n, L * 0.016 * wk * g, L * 0.007 * wk, seed_v, S_SHELL))
		"plasma":
			var e := crater(p, n, L * 0.02 * wk * g, L * 0.009 * wk, seed_v, S_PLASMA)
			e.dir = tang
			out.append(e)
		"flak", "pflak", "mflak", "gflak":
			# a stippled patch that grows in area, never in depth, and never exposes structure
			out.append(cluster(p, n, L * 0.04 * wk * g, 10, L * 0.0045, 0.0, seed_v, S_FLAK))
		"spine", "tendril", "sporeb", "spores", "thorn":
			var e := cluster(p, n, L * 0.03 * wk * g, 7, L * 0.006, 0.0, seed_v, S_ACID)
			e.dir = -dir if look in ["spine", "tendril"] else Vector3.ZERO
			out.append(e)
		"gauss":
			out.append(crater(p, n, L * 0.009 * wk, L * 0.004, seed_v, S_GAUSS_IN))
			var far: Dictionary = hull.ray(p + dir.normalized() * (hull.L + hull.W) * 2.0, -dir.normalized())
			if not far.is_empty():
				out.append(crater(far["p"], far["n"], L * 0.011 * wk, L * 0.004, seed_v + 0.5, S_GAUSS_OUT))
		"torp", "star":
			out.append(crater(p, n, L * 0.04 * wk * g, L * 0.012 * wk, seed_v, S_BLAST))
		"bombs":
			# issue 1235 (F1.4): a bomber run left no mark; a shallow blast crater with a wide soot halo
			out.append(crater(p, n, L * 0.03 * wk * g, L * 0.008 * wk, seed_v, S_BLAST))
		"rockets":
			out.append(crater(p, n, L * 0.022 * wk * g, L * 0.012 * wk, seed_v, S_SHELL))
		"ram":
			out.append(dent(p, n, L * 0.1 * g, L * 0.03 * g, seed_v, S_RAM))
		"ram_self":
			# the rammer's own bow folds too, a smaller crumple
			out.append(dent(p, n, L * 0.06 * g, L * 0.012 * g, seed_v, S_RAM))
	for j in out.size():
		var e: Ent = out[j]
		# below stage 4 (section damage under 0.8) a crater never reaches the stage 4 hole's size
		if e.kind == K_CRATER and section_damage < 0.8 and e.R > hull.L * CRATER_MAX_L:
			var k: float = hull.L * CRATER_MAX_L / e.R
			e.R *= k; e.depth *= k; e.ov *= k; e.inf2 *= k * k; e.tess *= k; e.treach *= k
		e.wound_kind = {"chorus": 1, "glasswrights": 2, "eclipse": 3}.get(faction, 0)
		e.v2 = v2k
		if faction == "chorus" and e.kind == K_HOLE:
			e.bend = 0.35; e.w = e.R * 0.22; e.buckle = 0.035
		# Every weapon leaves a sealed surface mark, even at stage 4.
		# the halo that makes it read at battle distance: at least HALO_MIN world units, grows with the weapon's weight
		var hm: float = minf(float(HALO_MIN.get(e.style, 0.0)) * wk * sqrt(g), hull.L * HALO_MAX_L)
		if hm > 0.0:
			e.halo = maxf(hm, e.ov * 0.9)
			e.ov = maxf(e.ov, e.halo * (1.15 if e.kind != K_SLOT else 0.9))  # the halo's noisy rim reaches 1.15 halo
		e.look = look
		e.wt = w
		e.ldir = dir
		e.part_i = j
		e.grow = g
		e.section_damage = section_damage
		e.hit_origin = p
		e.hit_normal = n
	return out


static func _tissue(pt: Part, e: Ent) -> void:
	# Curved wet membrane strands replace straight metal conduits and deck walls.
	for j in 5:
		var points := PackedVector3Array()
		var angle := j * TAU / 5.0
		var radial := e.t1 * cos(angle) + e.t2 * sin(angle)
		for k in 9:
			var t := k / 8.0
			points.append(e.c + radial * e.R * (0.15 + 0.8 * t) - e.n * (e.recess_depth() * 0.5 * (1.0 - t) + e.R * 0.12 * sin(t * PI)))
		_tube(pt, points, e.R * 0.06, e.R * 0.018, Color(PART_BONE, 0.6, 0, 1))


# ---------------------------------------------------------------- Wounds V2 (R416, issue 1741; VS_WOUNDS_V2=1 only)

const FOOT_RAYS := 8
const FOOT_MIN := 6          # rays that must land on solid plating facing the hit (75% support)
const V2_HOLES_SHIP := 6     # open cutouts at once per ship ...
const V2_HOLES_SEC := 2      # ... and per hull section
const V2_HOLE_L := [0.026, 0.038, 0.052]   # cutout radius as a share of the ship's length at stage 2, 3 and 4


static func v2_on() -> bool:
	return WOUNDS.v2()


# The wound keeps its geometry and soot tuning. Every exposed finish comes from the kit profile.
static func wound_of(faction: String) -> Dictionary:
	var look := FL.of(faction)
	var w: Dictionary = look.get("wound", {})
	return w.merged({"interior": RUPTURE.interior_of(faction), "faction": faction})


static func wound_col(w: Dictionary, key: String, fb: Color) -> Color:
	var v = w.get(key)
	if v is Array and (v as Array).size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	return fb


static func _basis(n: Vector3) -> Array:
	var t1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	return [t1, n.cross(t1)]


# [rays that land on plating facing the hit inside the depth band, the sum of their hit points]
static func _foot_count(hull, c: Vector3, n: Vector3, R: float) -> Array:
	var tb := _basis(n)
	var band := maxf(R * 0.45, hull.L * 0.025)
	var ok := 0
	var sum := Vector3.ZERO
	for k in FOOT_RAYS:
		var an := TAU * k / FOOT_RAYS
		var o: Vector3 = c + ((tb[0] as Vector3) * cos(an) + (tb[1] as Vector3) * sin(an)) * (0.85 * R) + n * (R * 0.9)
		var h: Dictionary = hull.ray(o, -n)
		if h.is_empty():
			continue
		var hp: Vector3 = h["p"]
		if absf((hp - c).dot(n)) < band and (h["n"] as Vector3).dot(n) > 0.30:
			ok += 1
			sum += hp
	return [ok, sum]


# The plate's thickness under (c, n): the median of the centre and four half-radius inward rays (1e9: no far face).
static func thickness(hull, c: Vector3, n: Vector3, R: float, lim := 0.0) -> float:
	if hull == null:
		return 1e9
	var tb := _basis(n)
	var ds: Array = []
	for k in 5:
		var o := c
		if k > 0:
			var an := TAU * (k - 1) / 4.0
			var h0: Dictionary = hull.ray(c + ((tb[0] as Vector3) * cos(an) + (tb[1] as Vector3) * sin(an)) * (0.5 * R) + n * (R * 0.9), -n)
			if h0.is_empty() or absf(((h0["p"] as Vector3) - c).dot(n)) > R * 0.6:
				continue
			o = h0["p"]
		# Fable review H5: real hulls stack plating (armour plates, superstructure decks a few hundredths of the
		# length apart). A gap thinner than lim, within 1.2 R of the surface, is layered plating, not the far side of a
		# thin part: march on through it to the first real cavity, so a midship cutout opens instead of chipping
		var at := o
		var d := 1e9
		for layer in 6:
			var far: Dictionary = hull.ray(at - n * (R * 0.03), -n)
			if far.is_empty():
				if layer > 0:
					d = (at - o).length() + R * 0.03   # out the far side through plating only: a thin part after all
				break
			var fp: Vector3 = far["p"]
			var gap := (fp - at).length() + R * 0.03
			var depth := (fp - o).length()
			if lim <= 0.0 or gap >= lim or depth > R * 1.2:
				d = depth + R * 0.03 if lim > 0.0 and layer > 0 else gap
				break
			at = fp
		ds.append(d)
	if ds.is_empty():
		return 1e9
	ds.sort()
	return float(ds[ds.size() / 2])


# R416 4.1: before any cutout or heavy mark of radius R at (c, n) goes on, eight rays round 0.85 R check there is plating
# under it. Short of six, the mark shrinks (0.75 R, then 0.55 R) and slides toward the plating the rays did find; still
# short (or under 1.5% of the ship's length), ok is false and the caller makes a small surface mark instead. thin: the
# plate is thinner than 0.4 R (a shade ring arc, a fin, a strut), so it chips instead of opening into a cavity.
static func validate_footprint(hull, c: Vector3, n: Vector3, R: float) -> Dictionary:
	var out := {"ok": false, "c": c, "n": n, "R": R, "valid": 0, "thin": false, "Dt": 1e9}
	if hull == null:
		out["ok"] = true
		return out
	var cc := c
	var nn := n
	for k in [1.0, 0.75, 0.55]:
		var r: float = R * float(k)
		if r < hull.L * 0.015:
			break
		var res := _foot_count(hull, cc, nn, r)
		out["valid"] = int(res[0])
		if int(res[0]) >= FOOT_MIN:
			out["ok"] = true
			out["c"] = cc
			out["n"] = nn
			out["R"] = r
			break
		if int(res[0]) > 0:
			var avg: Vector3 = (res[1] as Vector3) / float(res[0])
			var h: Dictionary = hull.ray(avg + nn * r * 0.9, -nn)
			if not h.is_empty() and (h["n"] as Vector3).dot(nn) > 0.3:
				cc = h["p"]
				nn = h["n"]
	if bool(out["ok"]):
		var lim := maxf(float(out["R"]) * 0.4, hull.L * 0.018)
		var Dt := thickness(hull, out["c"], out["n"], out["R"], lim)
		out["Dt"] = Dt
		out["thin"] = Dt < lim
	return out


# Lightweight placeholder for a deferred V2 cutout resolved via place_hole() on the breach worker (0 main-thread rays).
static func pending_hole(c: Vector3, n: Vector3, R: float, seed_v: float, faction: String, wv: Dictionary,
		optional := false, style := S_BREACH, fallback_style := S_DENT) -> Ent:
	var e := _base(K_HOLE, style, c, n, R, seed_v)
	e.v2 = int(wv.get("kind", 0))
	e.pending_spec = {"c": c, "n": n, "R": R, "seed_v": seed_v, "faction": faction, "wv": wv,
		"style": style, "fallback_style": fallback_style, "optional": optional}
	return e


# A V2 cutout for this faction at (c, n): the footprint check first, then a hole with the faction's rim (curled or ragged
# petals, square sheared panels, chitin, straight glass panes, stepped obsidian) and a real plate thickness on its cut
# edge; a thin plate chips (thin_shear); no support at all gives a small surface mark (fallback_style) instead.
static func place_hole(hull, c: Vector3, n: Vector3, R: float, seed_v: float, faction: String, style := S_BREACH, fallback_style := S_DENT, wv: Dictionary = {}) -> Ent:
	var w := wound_of(faction) if wv.is_empty() else wv
	var kind := int(w.get("kind", 0))
	var fp := validate_footprint(hull, c, n, R)
	if not bool(fp["ok"]):
		var e0 := crater(c, n, maxf(R * 0.45, hull.L * 0.008 if hull != null else R * 0.45), R * 0.08, seed_v, fallback_style)
		e0.v2 = kind
		return e0
	var cc: Vector3 = fp["c"]
	var nn: Vector3 = fp["n"]
	var r: float = fp["R"]
	var Dt: float = fp["Dt"]
	var rim := String(w.get("rim_style", "curled"))
	var bend := 1.0
	var buckle := 0.14
	match rim:
		"ragged":
			bend = 1.3; buckle = 0.2
		"modular":
			# Issue 4134: the broken panels peel a short way out along their own sides (was a flat, unbent square)
			bend = 0.62; buckle = 0.02
		"stepped", "facet":
			bend = 0.0; buckle = 0.02
		"chitin":
			bend = 0.35; buckle = 0.035
	var e := hole(hull, cc, nn, r, bend, buckle, seed_v, style)
	e.hit_origin = c   # where it was asked for: the footprint may slide the centre further as the hole grows (hole_key)
	e.v2 = kind
	match rim:
		"modular":
			e.set_panes(_bay_rows(e))
			e.k = 5.0
			e.w = r * 0.24
		"stepped":
			e.set_panes(_fissure_rows(e))
			e.k = 1.0
			# No skin decal round an obsidian hole: the Eclipse one paints a square chip with a lit seam, a flat box round a
			# fissure that now has its own chipped bevels. Weapon marks keep theirs.
			e.ov = 0.0
			e.halo = 0.0
		"facet":
			e.set_panes(_star_rows(e))
			e.k = 1.0
			# The first inward hit can be another pearl-shell layer. Use the validated stack depth so the
			# collar isn't hidden behind that layer. The thin-plate guard below still owns real chips.
			e.cut = minf(e.D, Dt * 0.8)
		"ragged":
			e.k = 7.0
		"chitin":
			e.w = r * 0.22
	var L: float = hull.L if hull != null else r * 20.0
	# Issue 4134: scrap plate and chitin show as much real thickness on the broken edge as the Crusade's forged plate does
	var heavy := rim == "ragged" or rim == "chitin"
	e.th = minf(maxf(Dt * (0.18 if heavy else 0.14), L * (0.011 if heavy else 0.008)), r * 0.24) if Dt < 1e8 else r * 0.24
	if not e.panes.is_empty():
		# the steps and points need finer plating than a round hole (glass hulls are already built fine), and the cut's reach
		# covers the longest of them
		e.tess = r * (0.30 if rim == "facet" else 0.22)
		var cr_p := maxf(r * 1.35, e.reach() + r * 0.04) + e.w
		e.cutr2 = cr_p * cr_p
		e.treach = cr_p
	if faction == "sunward" and absf(bend) > 0.05:
		# Issue 2966 r12 + polish: refine Sunward plating around breaches so peeled armor rolls smoothly as thick
		# bent forged plate rather than 1 to 2 coarse angular triangles.
		e.tess = r * 0.13
		e.w = r * 0.56
		e.bend = 0.88
		e.buckle = 0.16
		e.th = minf(maxf(Dt * 0.18, L * 0.011), r * 0.24) if Dt < 1e8 else r * 0.24
		var cr_sw := r * 1.35 + e.w
		e.cutr2 = cr_sw * cr_sw
		e.treach = cr_sw
	if bool(fp["thin"]):
		# R416 4.1: a thin structure chips its outer layer over a frame strip; nothing cuts through to open space
		e.thin_shear = true
		e.cut = Dt * 0.55
		e.D = Dt * 0.6
		e.th = Dt * 0.3
		e.walls = false
		e.conduits = false
	return e


# Every open V2 mouth on a ship, in its hull frame (for the live wisps and embers of 1587 blowouts, the M3 thread).
static func open_mouths(s) -> Array:
	var out: Array = []
	var ents: Array = []
	for i in 3:
		ents.append_array(s._ents[i])
	ents.append_array(s._marks)
	var resolved := _resolve_pending_ents({"hull": s.hull, "clear_feet": s.turret_feet(), "clear_doors": s.door_boxes(), "v2_on": v2_on()}, ents)
	var final_ents: Array = resolved["ents"] if not resolved.is_empty() else cap_holes(ents)
	for x in final_ents:   # the list the hull draws: no vent on a hole the caps sealed (Fable review M2)
		var e: Ent = x
		if e.has_cut() and not e.thin_shear:
			out.append({"c": e.c, "n": e.n, "R": e.R})
	return out


# The V2 cutout caps over the final entry list a rebuild draws (Artoo on PR 1755: the stage path and the hit path each
# checked their own list, so their sum could pass the caps). The oldest cutouts keep their holes (by opening time, list
# order on a tie): a newer one past V2_HOLES_SHIP on the ship or V2_HOLES_SEC in its section becomes a sealed dent, so a
# hole that is already open never heals when a later one arrives (Fable review M2). Every other entry stays, in its
# place. With V2 off no entry has v2 >= 0, so the list comes back unchanged.
static func cap_holes(ents: Array) -> Array:
	var cuts: Array = []
	for i in ents.size():
		var e: Ent = ents[i]
		if e.has_cut() and e.v2 >= 0:
			cuts.append(i)
	if cuts.size() <= 1:
		return ents
	cuts.sort_custom(func(a: int, b: int) -> bool:
		var ta: float = (ents[a] as Ent).t0
		var tb: float = (ents[b] as Ent).t0
		return ta < tb if ta != tb else a < b)
	var shut := {}
	var total := 0
	var per := {}
	for i in cuts:
		var e: Ent = ents[i]
		if total >= V2_HOLES_SHIP or int(per.get(e.sec, 0)) >= V2_HOLES_SEC:
			shut[i] = true
			continue
		total += 1
		per[e.sec] = int(per.get(e.sec, 0)) + 1
	if shut.is_empty():
		return ents
	var out: Array = []
	for i in ents.size():
		var e: Ent = ents[i]
		if shut.has(i):
			# past the caps: a sealed dent where it would have opened, never nothing (audit, PR 1755)
			var d := crater(e.c, e.n, e.R * 0.6, e.R * 0.12, e.seed_v, S_DENT)
			d.v2 = e.v2
			d.sec = e.sec
			d.t0 = e.t0
			out.append(d)
		else:
			out.append(e)
	return out


static func count_holes(ents: Array, sec := -1) -> int:
	var k := 0
	for x in ents:
		var e: Ent = x
		if e.has_cut() and e.v2 >= 0 and (sec < 0 or e.sec == sec):
			k += 1
	return k


# A straight beam (box section) from a to b, w wide and h tall, its height along up.
# Issue 2966 r6 (Neon on the r5 pilot: "a blocky unchamfered vertical beam"): a girder with its four long edges
# chamfered, an eight-sided section of flat faces, closed at both ends.
static func _beam(pt: Part, a: Vector3, b: Vector3, w: float, h: float, up: Vector3, col: Color) -> void:
	var ax := (b - a).normalized()
	var u := (up - ax * up.dot(ax)).normalized()
	var v := ax.cross(u)
	var c := minf(w, h) * 0.18
	var hu := h * 0.5
	var hv := w * 0.5
	var cs := [u * hu + v * (hv - c), u * (hu - c) + v * hv, -u * (hu - c) + v * hv, -u * hu + v * (hv - c),
		-u * hu - v * (hv - c), -u * (hu - c) - v * hv, u * (hu - c) - v * hv, u * hu - v * (hv - c)]
	for k in 8:
		var c0: Vector3 = cs[k]
		var c1: Vector3 = cs[(k + 1) % 8]
		var nm: Vector3 = ((c0 + c1) * 0.5).normalized()
		_quad(pt, a + c0, b + c0, b + c1, a + c1, nm, col)
	for k in range(1, 7):
		_tri(pt, b + cs[0], b + cs[k], b + cs[k + 1], ax, ax, ax, ax, col)
		_tri(pt, a + cs[0], a + cs[k], a + cs[k + 1], -ax, -ax, -ax, -ax, col)


# A thin shard: a flat blade from base (width w) to tip.
static func _shard(pt: Part, base: Vector3, tip: Vector3, side: Vector3, w: float, col: Color) -> void:
	var a := base + side * w * 0.5
	var b := base - side * w * 0.5
	var nm := (tip - base).cross(side).normalized()
	_tri(pt, a, b, tip, nm, nm, nm, nm, col)
	_tri(pt, a, b, tip, -nm, -nm, -nm, -nm, col)


# Issue 4048: sample the actual curved hull surface above v along E.n (never above the contact plane).
static func _skin_top(hull, E: Ent, v: Vector3, missing := 0.0) -> float:
	if is_same(hull, null):
		return missing
	var flat := v - E.n * (v - E.c).dot(E.n)
	var hit: Dictionary = hull.ray(flat + E.n * (E.R * 0.9), -E.n)
	if hit.is_empty():
		return missing
	if (hit["n"] as Vector3).dot(E.n) <= 0.25:
		return missing
	var d := ((hit["p"] as Vector3) - E.c).dot(E.n)
	return minf(0.0, d) if absf(d) < E.R * 0.75 else missing


# Issue 4048: keep a vertex at or below the intact curved plating (margin m under it), so no glass stands proud of the skin.
# Issue 4402: Vector3.INF where there is no hull under it, so the piece it belongs to is not built. A null hull is all roof.
static func _sink(hull, E: Ent, v: Vector3, m: float, floor_ceil := 0.0) -> Vector3:
	var roof := 0.0 if is_same(hull, null) else _skin_top(hull, E, v, -INF)
	if not is_finite(roof):
		return Vector3.INF
	return v - E.n * maxf(0.0, (v - E.c).dot(E.n) - (minf(floor_ceil, roof) - m))


# Issue 4048: one cleaved glass facet. The quad folds at a centre point pushed off its plane, so its four triangles turn
# their own ways and catch the light as broken crystal, never one flat plastic panel. Normals face the opening.
static func _cleave(hull, pt: Part, E: Ent, a: Vector3, b: Vector3, c: Vector3, d: Vector3, fold: float, col: Color, r: RandomNumberGenerator, floor_ceil := 0.0) -> void:
	var m := (a + b + c + d) * 0.25
	var qn := (b - a).cross(d - a)
	if qn.length_squared() > 1e-12:
		var mid := m
		m = _sink(hull, E, mid + qn.normalized() * fold, 0.002, floor_ceil)
		if not m.is_finite():
			m = _sink(hull, E, mid, 0.002, floor_ceil)   # Issue 4402: a fold past the hull edge stays flat
		if not m.is_finite():
			return
	var corners := [a, b, c, d]
	for k in 4:
		var p0: Vector3 = corners[k]
		var p1: Vector3 = corners[(k + 1) % 4]
		var nm := (p1 - p0).cross(m - p0)
		var face := E.c + E.n * E.R - (p0 + p1 + m) / 3.0
		nm = nm.normalized() if nm.length_squared() > 1e-12 else face.normalized()
		if nm.dot(face) < 0.0: nm = -nm
		var tone := clampf(col.g + r.randf_range(-0.14, 0.14), 0.0, 1.0)
		_tri(pt, p0, p1, m, nm, nm, nm, nm, Color(col.r, tone, col.b, 1))


# Issue 4048: a bevelled crystal splinter. A diamond section narrows through a shoulder to the tip: eight flat facets
# that read as clear cut glass, where the old shard was one paper-thin double-sided triangle. False: it would hang off the
# hull edge, so none was built (issue 4402).
static func _crystal(hull, pt: Part, E: Ent, base: Vector3, tip: Vector3, side: Vector3, w: float, col: Color, floor_ceil := 0.0) -> bool:
	var ax := tip - base
	var lift := ax.cross(side).normalized()
	if lift.dot(E.n) < 0.0: lift = -lift
	base = _sink(hull, E, base, w * 0.32, floor_ceil)
	tip = _sink(hull, E, tip, 0.002, floor_ceil)
	if not base.is_finite() or not tip.is_finite():
		return false
	var sh := base.lerp(tip, 0.55) + side * w * 0.08
	var ring0 := [base + side * w * 0.5, base + lift * w * 0.28, base - side * w * 0.5, base - lift * w * 0.28]
	var ring1 := [sh + side * w * 0.3, sh + lift * w * 0.16, sh - side * w * 0.3, sh - lift * w * 0.16]
	for k in 4:
		ring0[k] = _sink(hull, E, ring0[k], 0.002, floor_ceil)
		ring1[k] = _sink(hull, E, ring1[k], 0.002, floor_ceil)
		if not (ring0[k] + ring1[k]).is_finite():
			return false
	for k in 4:
		var a: Vector3 = ring0[k]
		var b: Vector3 = ring0[(k + 1) % 4]
		var c: Vector3 = ring1[(k + 1) % 4]
		var d: Vector3 = ring1[k]
		var out := ((a + b) * 0.5 - base).normalized()
		var nm := (b - a).cross(d - a).normalized()
		if nm.dot(out) < 0.0: nm = -nm
		_quad(pt, a, b, c, d, nm, Color(col.r, col.g * (0.82 + 0.18 * float(k % 2)), col.b, 1))
		var tn := (c - d).cross(tip - d).normalized()
		if tn.dot(out) < 0.0: tn = -tn
		_tri(pt, d, c, tip, tn, tn, tn, tn, Color(col.r, col.g, col.b, 1))
	return true


# Issue 4048: a snapped blown-glass cane: a six-sided rod from a silver/gilt came collar under the intact skin out into
# the opening, its end broken off on a slant. The slanted cross-section shows a bright ivory-pearl rim (GLASS_CANE,
# COLOR.g 1) surrounding a tiny luminous jewel filament core (GLASS_SEAM).
static func _cane(hull, pt: Part, E: Ent, a: Vector3, b: Vector3, w: float, slant: Vector3, col: Color, floor_ceil := 0.0) -> void:
	var span := b - a
	var seg_len := span.length()
	if seg_len < 1e-5 or w < 1e-5:
		return
	var ax := span / seg_len
	var u := E.n - ax * E.n.dot(ax)
	if u.length_squared() < 1e-8:
		u = E.t1 - ax * E.t1.dot(ax)
	u = u.normalized()
	var v := ax.cross(u)
	var collar_c := a + ax * minf(seg_len * 0.26, w * 0.85)
	var ra: Array[Vector3] = []
	var rc: Array[Vector3] = []
	var rb: Array[Vector3] = []
	var cut_n := (ax + slant).normalized()
	for k in 6:
		var an := TAU * float(k) / 6.0
		var o := (u * cos(an) + v * sin(an)) * w * 0.5
		ra.append(_sink(hull, E, a + o * 1.12, 0.003, floor_ceil))
		rc.append(_sink(hull, E, collar_c + o, 0.003, floor_ceil))
		# the far end lies on a slanted break plane through b
		var q := b + o
		var t := (b - q).dot(cut_n) / maxf(ax.dot(cut_n), 0.2)
		rb.append(_sink(hull, E, q + ax * t, 0.003, floor_ceil))
		if not (ra[k] + rc[k] + rb[k]).is_finite():
			return   # Issue 4402: the collar is rooted outside the outline, so it can miss the hull when the outline does not
	var cb := Vector3.ZERO
	for q in rb: cb += q
	cb /= 6.0
	var ri: Array[Vector3] = []
	# Issue 4402: the cap's middle and inner ring are averaged, not sunk, so a slot in the hull can open under them alone.
	var roofed := _sink(hull, E, cb, 0.0).is_finite()
	for q in rb:
		ri.append(cb.lerp(q, 0.38))
		roofed = roofed and _sink(hull, E, ri[-1], 0.0).is_finite()
	if not roofed:
		return
	var open_dir := E.c + E.n * E.R - cb
	for k in 6:
		var k1 := (k + 1) % 6
		var nm := ((ra[k] + ra[k1]) * 0.5 - a).normalized()
		_quad(pt, ra[k], ra[k1], rc[k1], rc[k], nm, Color(PART_WALL, 0.22 + 0.10 * float(k % 2), GLASS_CAME, 1))
		_quad(pt, rc[k], rc[k1], rb[k1], rb[k], nm, Color(col.r, col.g * (0.85 + 0.15 * float(k % 2)), col.b, 1))
		# Orient every slanted end-cap and luminous core triangle strictly toward the opening so curved hulls never flip a face.
		var ring_col := Color(col.r, 1.0, col.b, 1)
		for rq in [[ri[k], rb[k], rb[k1]], [ri[k], rb[k1], ri[k1]]]:
			var q0: Vector3 = rq[0]
			var q1: Vector3 = rq[1]
			var q2: Vector3 = rq[2]
			var qn := (q1 - q0).cross(q2 - q0)
			qn = qn.normalized() if qn.length_squared() > 1e-12 else open_dir.normalized()
			if qn.dot(open_dir) < 0.0:
				qn = -qn
			_tri(pt, q0, q1, q2, qn, qn, qn, qn, ring_col)
		var cn := (ri[k] - cb).cross(ri[k1] - cb)
		cn = cn.normalized() if cn.length_squared() > 1e-12 else open_dir.normalized()
		if cn.dot(open_dir) < 0.0:
			cn = -cn
		_tri(pt, cb, ri[k], ri[k1], cn, cn, cn, cn, Color(PART_WALL, col.g, GLASS_SEAM, 1))


# Issue 2125: follow the polygon cut, then step inward through two broken glass walls. No face spans the centre.
# Issue 4048 (Ryan, Dec 16 2026: the wound "doesnt even look like it's related to the ship"): the mouth is shattered
# blown glass, never a smooth five-ring cone. The outline gets a vertex mid way along every pane edge, each ring is
# jagged on its own, walls fold into cleaved crystal facets, snapped pearl canes stick out from under the skin and
# bevelled crystal splinters lean in from the lip. The two lit seam bands stay (the luminous filament seams).
static func _glass_mouth(hull, pt: Part, E: Ent, r: RandomNumberGenerator) -> Array:
	var ends: Array = []
	var depth := minf(E.cut * 0.88, E.R * 0.9)
	var start := minf(E.th * 0.9, depth * 0.25)
	# Issue 4134: the walk follows the outline table's own corners, so the collar has every point and every missing pane
	# the cut has. A long side gets a sample part way along it, on the side itself.
	var walk := PackedVector2Array()
	for j in E.rim.size():
		var c0 := E.rim[j]
		var c1 := E.rim[(j + 1) % E.rim.size()]
		if walk.is_empty() or walk[walk.size() - 1].distance_to(c0) > E.R * 0.05:
			walk.append(c0)
		if c0.distance_to(c1) > E.R * 0.36:
			walk.append(c0.lerp(c1, r.randf_range(0.35, 0.65)))
	var n_s := walk.size()
	var rows: Array[PackedVector3Array] = []
	var tops: PackedFloat32Array = PackedFloat32Array()
	# Issue 4402: the samples with hull under them. A breach at a hull edge reaches past the plating, where _skin_top's 0.0
	# is only the flat contact plane, so no wall, splinter or cane touches a bare sample. A null hull counts as roofed.
	var roofed := PackedByteArray()
	# Each run of two or three samples is one slab of glass that cleaved its own way: one breaks off shallow and leaves a
	# broad shelf, the next drops deep and steep, so the collar never repeats the outline ring by ring.
	var ledge := 0.0
	var shelf := 0.0
	var foot := 0.0
	var run := 0
	for s in n_s:
		if run <= 0:
			run = r.randi_range(2, 3)
			var shallow := ledge > 0.36
			ledge = r.randf_range(0.20, 0.34) if shallow else r.randf_range(0.42, 0.58)
			shelf = r.randf_range(0.08, 0.17) if shallow else r.randf_range(0.0, 0.03)
			foot = r.randf_range(-0.07, 0.07)
		run -= 1
		var dir := (E.t1 * walk[s].x + E.t2 * walk[s].y).normalized()
		var outline := E.c + E.t1 * walk[s].x + E.t2 * walk[s].y
		var rr := walk[s].length()
		var roof := 0.0 if is_same(hull, null) else _skin_top(hull, E, outline, -INF)
		var top_s := roof if is_finite(roof) else 0.0
		tops.append(top_s)
		# odd samples jut in or out on their own, so no ring is a clean concentric circle
		var jag := r.randf_range(-0.07, 0.07) + (0.04 if s % 2 == 1 and r.randf() < 0.5 else 0.0)
		var cleave := lerpf(start, depth, r.randf_range(0.06, 0.16))
		var step_depth := lerpf(start, depth, ledge + r.randf_range(-0.03, 0.06))
		var f1 := r.randf_range(0.84, 0.94) + jag * 0.4
		var f2 := f1 - r.randf_range(0.05, 0.10) - shelf
		var f3 := f2 - r.randf_range(0.06, 0.11)
		# the last wall stops short of the middle, however near the outline comes, so the room behind stays open
		var f4 := maxf(minf(r.randf_range(0.47, 0.56) + jag + foot, f3 - 0.05), E.R * 0.34 / rr)
		var f5 := maxf(f4 - r.randf_range(0.05, 0.1), E.R * 0.29 / rr)
		var p0 := _sink(hull, E, outline + E.n * (top_s - start), 0.002, top_s)
		var p1 := _sink(hull, E, E.c + dir * rr * f1 + E.n * (top_s - cleave), 0.002, top_s)
		var p2 := _sink(hull, E, E.c + dir * rr * f2 + E.n * (top_s - step_depth), 0.002, top_s)
		var p3 := _sink(hull, E, E.c + dir * rr * f3 + E.n * (top_s - (step_depth + depth * 0.04)), 0.002, top_s)
		var p4 := _sink(hull, E, E.c + dir * rr * f4 + E.n * (top_s - (depth * r.randf_range(0.86, 1.0))), 0.002, top_s)
		var p5 := _sink(hull, E, E.c + dir * rr * f5 + E.n * (top_s - depth), 0.002, top_s)
		rows.append(PackedVector3Array([p0, p1, p2, p3, p4, p5]))
		roofed.append(1 if is_finite(roof) and (p0 + p1 + p2 + p3 + p4 + p5).is_finite() else 0)
	for s in n_s:
		if roofed[s] == 0 or roofed[(s + 1) % n_s] == 0:
			continue
		var a := rows[s]
		var b := rows[(s + 1) % n_s]
		var seg_top := minf(tops[s], tops[(s + 1) % n_s])
		for k in 5:
			var face := E.c + E.n * E.R - (a[k] + b[k] + a[k + 1] + b[k + 1]) * 0.25
			if k == 2 or k == 4:
				# the luminous filament seams: per-triangle normals facing the opening so curved hulls never flip a twisted quad
				var col_s := Color(PART_WALL, r.randf(), GLASS_SEAM, 1)
				for tri_pts in [[a[k], b[k], b[k + 1]], [a[k], b[k + 1], a[k + 1]]]:
					var t0: Vector3 = tri_pts[0]
					var t1: Vector3 = tri_pts[1]
					var t2: Vector3 = tri_pts[2]
					var tn := (t1 - t0).cross(t2 - t0)
					var tf := E.c + E.n * E.R - (t0 + t1 + t2) / 3.0
					tn = tn.normalized() if tn.length_squared() > 1e-12 else tf.normalized()
					if tn.dot(tf) < 0.0:
						tn = -tn
					_tri(pt, t0, t1, t2, tn, tn, tn, tn, col_s)
			elif k == 0:
				# the broken pearl cross section of the pane itself, just under the intact skin
				_cleave(hull, pt, E, a[0], b[0], b[1], a[1], E.R * r.randf_range(-0.03, 0.05), Color(PART_LIP, r.randf_range(0.7, 1.0), 0.0, 1), r, seg_top)
			else:
				var tone := r.randf_range(0.62, 0.95) if k == 1 else r.randf_range(0.28, 0.55)
				_cleave(hull, pt, E, a[k], b[k], b[k + 1], a[k + 1], E.R * r.randf_range(-0.08, 0.08), Color(PART_WALL, tone, 0.0, 1), r, seg_top)
	for s in n_s:
		if roofed[s] == 0 or roofed[(s + 1) % n_s] == 0:
			continue
		var a := rows[s]
		var b := rows[(s + 1) % n_s]
		var seg_top := minf(tops[s], tops[(s + 1) % n_s])
		var side_len := (b[0] - a[0]).length()
		var edge_dir := (b[0] - a[0]).normalized()
		# A crystal splinter on every pane edge (a second, smaller one on some), leaning inward and down from the lip.
		for q in (2 if r.randf() < 0.35 else 1):
			var base := a[0].lerp(b[0], r.randf_range(0.2, 0.8))
			var inner := (a[2] + b[2]) * 0.5
			var tip := base.lerp(inner, r.randf_range(0.7, 1.15) * (1.0 if q == 0 else 0.6))
			tip = E.c + (tip - E.c) - E.n * E.R * r.randf_range(0.0, 0.08)
			var w := minf(E.R * r.randf_range(0.08, 0.15), side_len * 0.6) * (1.0 if q == 0 else 0.7)
			var built := _crystal(hull, pt, E, base, tip, edge_dir.rotated(E.n, r.randf_range(-0.35, 0.35)), w, Color(PART_LIP, r.randf_range(0.75, 1.0), 0.75, 1), seg_top)
			if q == 0 and r.randf() < 0.3 and built:
				ends.append([tip, (tip - base).normalized()])
		# A snapped cane on about a third of the longer pane edges: from under the skin out past the cleave line.
		if side_len > E.R * 0.16 and r.randf() < 0.34:
			var mid := (a[0] + b[0]) * 0.5
			var out := (mid - E.c)
			out = (out - E.n * out.dot(E.n)).normalized()
			var w := E.R * r.randf_range(0.06, 0.10)
			var root := mid + out * E.R * 0.1 - E.n * (w * 0.6)
			var lip_r := (mid - E.c - E.n * (mid - E.c).dot(E.n)).length()
			var stub := E.c + out * maxf(lip_r - E.R * r.randf_range(0.10, 0.26), E.R * 0.5) + E.n * (seg_top - (start + w * 0.6 + E.R * r.randf_range(0.0, 0.07)))
			var slant := E.n * r.randf_range(0.10, 0.60) + edge_dir * r.randf_range(-0.45, 0.45)
			_cane(hull, pt, E, root, stub, w, slant, Color(PART_LIP, r.randf_range(0.7, 0.9), GLASS_CANE, 1), seg_top)
	return ends


# R416 5.2: the faction's 3D dressing just inside an open V2 mouth, all of it below the plating (never standing proud
# of the intact skin): snapped I-beams and hanging cables (Sunward, Directorate, Hullbreakers), snapped bone ribs and wet
# tendons across the lip (Chorus), crystal shards round the pane edge (Glasswrights), an obsidian truss with severed
# violet bus rails (Eclipse); a thin-plate chip gets a frame strip. COLOR: r the part, g a shade, b the dressing (0.25
# beam or cable, 0.5 tendon, 0.75 shard, 1 power bus). Returns the torn tips for sparks and arcs: [[pos, dir], ...].
static func dress(hull, pt: Part, E: Ent, r: RandomNumberGenerator) -> Array:
	var first := pt.pos.size()
	var ends := _dress_geometry(hull, pt, E, r)
	if E.v2 in [3, 5] and not is_same(hull, null):
		# Clamp the actual corners, including tube radii and beam flanges. Shared
		# triangle corners use one ray and stay welded. Leave the cut wall alone.
		var sunk := {}
		for i in range(first, pt.pos.size()):
			var v := pt.pos[i]
			if not sunk.has(v):
				sunk[v] = _dress_point(hull, E, v)
			pt.pos[i] = sunk[v]
		for tip in ends:
			tip[0] = _dress_point(hull, E, tip[0])
	return ends


# Near a silhouette edge the tangent plane can extend past the hull entirely.
# Pull unsupported corners back toward the contact until they have a roof.
static func _dress_point(hull, E: Ent, v: Vector3) -> Vector3:
	var depth := (v - E.c).dot(E.n)
	var axis := E.c + E.n * depth
	for step in 5:
		var p := v.lerp(axis, step * 0.25)
		var roof := _skin_top(hull, E, p, -INF)
		if is_finite(roof):
			return p - E.n * maxf(0.0, depth - roof + 0.003)
	return E.c + E.n * minf(depth, -0.003)


static func _dress_geometry(hull, pt: Part, E: Ent, r: RandomNumberGenerator) -> Array:
	var ends: Array = []
	if E.v2 < 0 or not E.has_cut():
		return ends
	var R := E.R
	var n := E.n
	var lid := E.th * 1.6 + R * 0.04   # just under the skin's back
	if E.thin_shear:
		if E.v2 in [3, 5]:
			# Shallow chips expose a strand or a bus under the local skin.
			var radius := minf(R * 0.035, minf(E.cut, E.th) * 0.2)
			for d in [E.t1, E.t2]:
				var path := PackedVector3Array()
				for k in 9:
					var p: Vector3 = E.c + d * (R * (k - 4) * 0.24)
					path.append(p + n * (_skin_top(hull, E, p) - radius * 2.0))
				if E.v2 == 3:
					_tube(pt, path, radius, radius * 0.7, Color(PART_BONE, 0.3, 0.5, 1))
				else:
					for k in 8:
						_beam(pt, path[k], path[k + 1], radius, radius, n, Color(PART_PIPE, 0.8, 1.0, 1))
			return ends
		# the chipped layer's backing: two frame strips crossing under it (segmented along curved glass shells so neither face protrudes)
		if E.v2 == 4:
			var strip_h := minf(E.th * 0.42, E.cut * 0.42)
			var mid_drop := clampf(E.cut * 0.50, strip_h * 0.5 + 0.004, maxf(strip_h * 0.5 + 0.004, E.th - strip_h * 0.5 - 0.004))
			const SEGS := 6
			for j in 2:
				var d := (E.t1 if j == 0 else E.t2)
				var pts: Array[Vector3] = []
				for si in SEGS + 1:
					var u := lerpf(-1.2, 1.2, float(si) / float(SEGS))
					var base_p := E.c + d * (R * u)
					var top_p := _skin_top(hull, E, base_p)
					pts.append(base_p + n * (top_p - mid_drop))
				for si in SEGS:
					_beam(pt, pts[si], pts[si + 1], R * 0.12, strip_h, n, Color(PART_WALL, 0.6, 0.25, 1))
			return ends
		for j in 2:
			var d := (E.t1 if j == 0 else E.t2)
			_beam(pt, E.c - d * R * 1.2 - n * E.cut * 0.9, E.c + d * R * 1.2 - n * E.cut * 0.9, R * 0.14, E.th * 0.8, n, Color(PART_WALL, 0.6, 0.25, 1))
		return ends
	if E.v2 == 4 and not E.panes.is_empty():
		return _glass_mouth(hull, pt, E, r)
	# how open it is behind the rim: a deep gap gets a collar of ribs just inside the lip (R416 5.2, grazing views)
	var deep := 1e9
	if not is_same(hull, null):
		var h: Dictionary = hull.ray(E.c - n * (E.th * 2.0), -n)
		if not h.is_empty():
			deep = ((h["p"] as Vector3) - E.c).length()
	var collar := deep > R * 0.45
	match E.v2:
		0, 1, 2:
			var nb := 2 + (1 if r.randf() < 0.5 else 0)
			for j in nb:
				var an := (r.randf() * TAU) if E.v2 != 1 else (float(j % 2) * PI * 0.5 + (0.0 if j < 2 else PI * 0.25))
				var d := E.t1 * cos(an) + E.t2 * sin(an)
				var side := n.cross(d)
				var off := (r.randf() - 0.5) * R * 0.9
				var a := E.c - d * R * 1.25 + side * off - n * (lid + R * 0.06 * j)
				var snap := R * (0.05 + r.randf() * 0.55)
				var b := E.c + d * snap + side * off - n * (lid + R * 0.06 * j)
				if E.v2 == 2:
					b += n.cross(d) * R * 0.15 * (r.randf() - 0.5) - n * R * 0.12 * r.randf()   # crooked scrap girder
				var bw := R * (0.09 if E.v2 != 2 else 0.12)
				_beam(pt, a, b, bw, bw * 1.6, n, Color(PART_WALL, 0.3 + 0.4 * r.randf(), 0.25, 1))
				ends.append([b, d])
			for j in 1 + (1 if R > 1.0 else 0):
				var an := r.randf() * TAU
				var rd := E.t1 * cos(an) + E.t2 * sin(an)
				var st := E.c + rd * R * (0.7 + r.randf() * 0.2) - n * lid
				var cp := PackedVector3Array()
				var lc := R * (0.5 + r.randf() * 0.4)
				for k in 7:
					var tt := k / 6.0
					cp.append(st - rd * tt * lc * 0.6 - n * (tt * tt * lc * 0.7) + n.cross(rd) * sin(tt * 3.0 + an) * lc * 0.06)
				_tube(pt, cp, R * 0.03, R * 0.022, Color(PART_PIPE, 0.2, 0.25, 1))
				ends.append([cp[6], (cp[6] - cp[5]).normalized()])
		3:
			for j in 2 + (1 if r.randf() < 0.6 else 0):
				var an := r.randf() * TAU
				var d := E.t1 * cos(an) + E.t2 * sin(an)
				var sp := PackedVector3Array()
				var ln := R * (1.1 + r.randf() * 0.6)
				for k in 6:
					var tt := k / 5.0
					sp.append(E.c - d * R * 1.2 + d * ln * tt - n * (lid + R * 0.25 * sin(tt * PI) + R * 0.05 * j))
				_tube(pt, sp, R * 0.09, R * 0.025, Color(PART_BONE, 0.5 + 0.4 * r.randf(), 0.0, 1))
			for j in 3:
				var a0 := r.randf() * TAU
				var a1 := a0 + PI * (0.6 + r.randf() * 0.8)
				var p0 := E.c + (E.t1 * cos(a0) + E.t2 * sin(a0)) * R * 0.95 - n * E.th
				var p1 := E.c + (E.t1 * cos(a1) + E.t2 * sin(a1)) * R * 0.95 - n * E.th
				var cp := PackedVector3Array()
				for k in 7:
					var tt := k / 6.0
					cp.append(p0.lerp(p1, tt) - n * R * 0.35 * sin(tt * PI))
				_tube(pt, cp, R * 0.022, R * 0.016, Color(PART_BONE, 0.3, 0.5, 1))
		5:
			# Issue 4134: the truss lies along the fissure, so its rails run the length of the split and its braces cross it
			var ax := E.p[5] if not E.panes.is_empty() else 0.0
			var d := E.t1 * cos(ax) + E.t2 * sin(ax)
			var side := n.cross(d)
			for j in 2:
				var off := (j - 0.5) * R * 0.8
				_beam(pt, E.c - d * R * 1.2 + side * off - n * lid, E.c + d * R * 1.2 + side * off - n * lid, R * 0.07, R * 0.1, n, Color(PART_WALL, 0.25, 0.25, 1))
			for j in 4:
				var x0: float = R * [-1.1, -0.64, 0.14, 0.6][j]   # a wider bay in the middle keeps the room behind in sight
				_beam(pt, E.c + d * x0 - side * R * 0.4 - n * lid, E.c + d * (x0 + R * 0.5) + side * R * 0.4 - n * lid, R * 0.04, R * 0.05, n, Color(PART_WALL, 0.2, 0.25, 1))
			for j in 2:
				var off := (j - 0.5) * R * 0.45
				var snap := R * (0.1 + r.randf() * 0.4)
				var a := E.c - d * R * 1.2 + side * off - n * (lid + R * 0.12)
				var b := E.c + d * snap * (1.0 if j == 0 else -1.0) + side * off - n * (lid + R * 0.12)
				_beam(pt, a if j == 0 else E.c + d * R * 1.2 + side * off - n * (lid + R * 0.12), b, R * 0.035, R * 0.035, n, Color(PART_PIPE, 0.8, 1.0, 1))
				ends.append([b, (b - a).normalized() if j == 0 else -d])
	if collar:
		var nc := 3
		for j in nc:
			var a0 := TAU * j / float(nc) + r.randf() * 0.6
			var cp := PackedVector3Array()
			for k in 6:
				var an := a0 + k * 0.28
				cp.append(E.c + (E.t1 * cos(an) + E.t2 * sin(an)) * R * 1.05 - n * (lid + R * 0.15))
			if E.v2 == 3:
				_tube(pt, cp, R * 0.06, R * 0.06, Color(PART_BONE, 0.6, 0.0, 1))
			else:
				# Issue 2966 r6: a metal collar is a bent frame of chamfered girder lengths, not a smooth round hose.
				for k in cp.size() - 1:
					_beam(pt, cp[k], cp[k + 1] + (cp[k + 1] - cp[k]) * 0.04, R * 0.07, R * 0.11, n, Color(PART_WALL, 0.4, 0.25, 1))
	return ends


# R416 5.3: at most two soft lights inside a ship's open V2 mouths (the biggest), a quarter radius in, tinted by the
# faction's interior accent, reach about 2.2 radii, so the built decks and the rim dressing catch real light.
const INSIDE_LIGHTS := 2
const BATTLE_HOLE_LIGHTS := 8   # every ship's breach lights together (Fable review M2)
const INSIDE_LIGHT_E := 0.7   # R420: interiors sit at 0.03 to 0.10 linear, so the cavity light carries the read


static func inside_lights(fx, s, mi: Node3D, ents: Array, accent: Color) -> int:
	if fx == null or not fx.has_method("light_source"):
		return 0
	var cuts: Array = []
	for x in ents:
		var e: Ent = x
		# Layered Chorus wounds get their wet catches from scene light, not a green cavity lamp.
		if e.v2 == 3 and RUPTURE.enabled():
			continue
		if e.has_cut() and e.v2 >= 0 and not e.thin_shear:
			cuts.append(e)
	cuts.sort_custom(func(a: Ent, b: Ent) -> bool: return a.R > b.R)
	# the battle cap (Fable review M2): at most BATTLE_HOLE_LIGHTS breach lights across every ship, so a big fight
	# of open wounds stays inside the light budget; this ship's own lights were cleared before the rebuild
	var used := 0
	var all = fx.get("ships")
	if all is Dictionary:
		for sid in all:
			var o = all[sid]
			if o != null and o != s and o.get("_hole_lights") is Array:
				used += (o.get("_hole_lights") as Array).size()
	var k := 0
	for e in cuts:
		if k >= INSIDE_LIGHTS or used + k >= BATTLE_HOLE_LIGHTS:
			break
		var E: Ent = e
		var off := E.c - E.n * (E.R * 0.25 + E.th)
		var flick: float = [0.3, 0.12, 0.35, 0.18, 0.04, 0.15][clampi(E.v2, 0, 5)]
		# Fill the pearl shadow without washing out the steps. Eclipse puts the light on the lip and bus, not the wall.
		var energy := INSIDE_LIGHT_E * (0.45 if E.v2 == 4 else (0.18 if E.v2 == 5 else 1.0))
		s._hole_lights.append(fx.light_source(mi, off, accent, energy, flick, E.R * 2.2 * mi.global_transform.basis.get_scale().x / maxf(float(fx.unit), 1e-3)))
		k += 1
	return k


# The V2 faction look on a HOLE or MARK material: wound_v2 turns the old faction branches off (wound_kind stays for the
# repair patch), the faction's own colours on.
static func set_v2_look(m: ShaderMaterial, wv: Dictionary) -> void:
	m.set_shader_parameter("wound_v2", int(wv.get("kind", 0)))
	for key in ["scorch_col", "rim_metal"]:
		var c := wound_col(wv, key, Color(0.5, 0.5, 0.5))
		m.set_shader_parameter("v2_" + key, Vector3(c.r, c.g, c.b))
	var profile: Dictionary = wv.get("interior", {})
	m.set_shader_parameter("v2_interior_lift", RUPTURE.role_rgb(profile, "deck" if int(wv.get("kind", 0)) == 4 else "wall"))
	m.set_shader_parameter("v2_interior_accent", RUPTURE.light_rgb(profile))
	m.set_shader_parameter("v2_rough", float(profile.get("cut", {}).get("roughness", 0.6)))
	m.set_shader_parameter("v2_soot", float(wv.get("soot_weight", 1.0)))
	m.set_shader_parameter("v2_wreck_soot", float(wv.get("wreck_soot", 0.3)))
	var acc := RUPTURE.light_colour(profile)
	m.set_shader_parameter("glow", Vector3(acc.r, acc.g, acc.b))
	if wv.has("faction"):
		HULL.bind_plate(m, String(wv["faction"]), wv)   # issue 2966 r6: the hull finish on the rim and frames
