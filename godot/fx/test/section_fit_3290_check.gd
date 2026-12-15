extends SceneTree
# Issue 3290 (refs 2916, 3124): on baked Eclipse exports (D21_23 Zenith, d_harvester_t) the section cap fit built piece
# 1's generated bulkhead wall forward of the plating's torn edge, over open space inside the ring, and death_seam_check.gd
# counted those wall vertices as "generated kit interiors beyond the hull envelope". The cause was SectionFit.inside()
# in fx/fx_death.gd: it took two opposing envelope hits along either of the cut's own section axes (x or y, both in the cut
# plane) as enclosure. On an open-ring hull a point past the torn edge still sees ring arcs on both sides in the cut plane,
# while nothing lies above, below or both fore and aft of it. PR 3378 (issue 3374) made inside() also require the
# cross-section enclosure death_seam_check uses (up and down, or fore and aft). This check pins that rule on small built
# envelopes, so CI keeps it without the baked glbs (the A16 fixture CI runs never had the open ring):
#   1. walls on both sides along the section x axis only: rejected (the 3290 vertex);
#   2. hits fore and aft only, nothing in the cut plane: rejected (bow to stern alone never encloses);
#   3. a closed box: accepted;
#   4. an open ring (a tube along the keel, open fore and aft): accepted, so real ring interiors keep their caps;
#   5. an oblique cut inside the same tube: accepted, and the same oblique cut beside two side walls: rejected;
#   6. no envelope (legacy hull): accepted, as before;
#   7. _inside_rim never returns a point the fit rejects: it falls back to the torn edge itself.
const GUARD = preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "section_fit_3290_check")
	_run()
	print("SECTION_FIT_3290 failures=%d" % failures)
	quit(1 if failures else 0)


func check(ok: bool, why: String) -> void:
	if ok:
		print("PASS: ", why)
	else:
		failures += 1
		printerr("FAIL: ", why)


# One square, centre c, spanned by half-axes u and v, as two triangles.
func _quad(faces: PackedVector3Array, c: Vector3, u: Vector3, v: Vector3) -> void:
	faces.append_array(PackedVector3Array([c - u - v, c + u - v, c + u + v, c - u - v, c + u + v, c - u + v]))


func _mesh(faces: PackedVector3Array) -> TriangleMesh:
	var tm := TriangleMesh.new()
	tm.create_from_faces(faces)
	return tm


# The section frame _cap_outline builds for a cut with this normal.
func _fit(normal: Vector3, envelope: TriangleMesh) -> DEATH.SectionFit:
	var fit := DEATH.SectionFit.new()
	normal = normal.normalized()
	fit.x = normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT).normalized()
	fit.y = fit.x.cross(normal)
	fit.inward = normal
	fit.envelope = envelope
	return fit


func _run() -> void:
	var p := Vector3.ZERO
	# A transverse cut (normal along the keel): x is port to starboard, y is up.
	var walls := PackedVector3Array()
	_quad(walls, Vector3.RIGHT, Vector3.UP * 0.2, Vector3.BACK * 0.2)
	_quad(walls, Vector3.LEFT, Vector3.UP * 0.2, Vector3.BACK * 0.2)
	var fit := _fit(Vector3.FORWARD, _mesh(walls))
	check(not fit.envelope.intersect_ray(p, fit.x).is_empty() and not fit.envelope.intersect_ray(p, -fit.x).is_empty(),
		"the side walls enclose the point along the section x axis (the old rule's only test)")
	check(not fit.inside(p), "a point boxed in only along the cut's section axis is outside the hull (issue 3290)")

	var ends := PackedVector3Array()
	_quad(ends, Vector3.FORWARD, Vector3.RIGHT * 0.2, Vector3.UP * 0.2)
	_quad(ends, Vector3.BACK, Vector3.RIGHT * 0.2, Vector3.UP * 0.2)
	check(not _fit(Vector3.FORWARD, _mesh(ends)).inside(p), "hits fore and aft alone never enclose a point")

	var box := PackedVector3Array()
	_quad(box, Vector3.RIGHT, Vector3.UP, Vector3.BACK)
	_quad(box, Vector3.LEFT, Vector3.UP, Vector3.BACK)
	_quad(box, Vector3.UP, Vector3.RIGHT, Vector3.BACK)
	_quad(box, Vector3.DOWN, Vector3.RIGHT, Vector3.BACK)
	_quad(box, Vector3.FORWARD, Vector3.RIGHT, Vector3.UP)
	_quad(box, Vector3.BACK, Vector3.RIGHT, Vector3.UP)
	check(_fit(Vector3.FORWARD, _mesh(box)).inside(p), "a point in a closed box is inside")

	# A ring hull: four long plates round the keel, open at both ends.
	var tube := PackedVector3Array()
	_quad(tube, Vector3.RIGHT, Vector3.UP, Vector3.BACK * 4.0)
	_quad(tube, Vector3.LEFT, Vector3.UP, Vector3.BACK * 4.0)
	_quad(tube, Vector3.UP, Vector3.RIGHT, Vector3.BACK * 4.0)
	_quad(tube, Vector3.DOWN, Vector3.RIGHT, Vector3.BACK * 4.0)
	var ring := _mesh(tube)
	check(_fit(Vector3.FORWARD, ring).inside(p), "a point inside an open ring keeps its cap (transverse cut)")
	var oblique := Vector3(1.0, 0.0, -1.0)
	check(_fit(oblique, ring).inside(p), "a point inside an open ring keeps its cap (oblique cut)")
	# The oblique cut's x axis runs diagonally; plates square to it on both sides, small enough that no world axis ray
	# meets them, still enclose the point along x alone.
	var ofit := _fit(oblique, null)
	var side := PackedVector3Array()
	var u := ofit.y * 0.2
	var v := ofit.x.cross(ofit.y).normalized() * 0.2
	_quad(side, ofit.x, u, v)
	_quad(side, -ofit.x, u, v)
	ofit.envelope = _mesh(side)
	check(not ofit.envelope.intersect_ray(p, ofit.x).is_empty() and not ofit.envelope.intersect_ray(p, -ofit.x).is_empty(),
		"the oblique side plates enclose the point along the oblique section x axis")
	check(not ofit.inside(p), "an oblique cut's section axis alone never encloses a point (issue 3290)")

	check(_fit(Vector3.FORWARD, null).inside(p), "a legacy hull with no envelope keeps its unfitted cap")

	# _inside_rim pulls a rejected wall vertex back toward its torn edge and never hands back a point the fit rejects.
	var edge := Vector3(0.0, 0.0, 0.3)
	var pulled := DEATH._inside_rim(fit, edge, p)
	check(pulled == edge, "_inside_rim falls back to the torn edge itself when no step toward the candidate fits")
	var inner := DEATH._inside_rim(_fit(Vector3.FORWARD, ring), Vector3(0.0, 0.0, 0.3), p)
	check(inner == p, "_inside_rim keeps a candidate the fit accepts")
