extends SceneTree
## Refs #3080 (Bet D). The destruct stand-in must not change what the player sees: on a dense synthetic hull (with kit
## plates, authored and plain, Glasswright and Sunward), the wound rebuild draws the same triangles (positions, faces,
## normals, colours, the marks' data, cut lips and caps: bench/destruct_canon.gd) with the stand-in off and on, and with
## the wound pass in lane slices or serial; the death cut gives the same pieces triangle for triangle; the stand-in is
## built once per surface and reused by the next rebuild of the session; a second ship of the same hull, placed and
## turned elsewhere, reuses the first ship's stand-in and still draws exactly what it draws without it (Duet, PR 3093);
## and an evicted stand-in still returns valid overlay patches without storing or leaking overlay budget (Artoo, PR 3093).

const GUARD := preload("res://tools/ci/check_guard.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")
const CANON := preload("res://bench/destruct_canon.gd")

var world: Node3D
var fails := 0


func _init() -> void:
	GUARD.arm(self, "destruct_proxy_3080_check", 300.0)
	_run.call_deferred()


func _ok(cond: bool, what: String) -> void:
	if cond:
		print("ok   ", what)
	else:
		fails += 1
		printerr("FAIL ", what)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	for spec in [[true, "ithar"], [false, "ithar"], [true, "voidsworn"]]:
		await _case(bool(spec[0]), str(spec[1]))
	_two_ships()
	_evicted()
	_soup_bounded()
	PROXY.enabled_override = -1
	PROXY.serial = false
	PROXY.lanes_override = -1
	PROXY.clear_session()
	if fails > 0:
		printerr("destruct_proxy_3080_check FAILED (%d)" % fails)
		quit(1)
		return
	print("destruct_proxy_3080_check PASS")
	quit()


# Kept overlay copies stay inside their budget however many ship poses use one stand-in, and the least recently used
# go first (a copy used again outlives newer ones).
func _soup_bounded() -> void:
	PROXY.clear_session()
	var sm := SphereMesh.new()
	var arr: Array = sm.get_mesh_arrays()
	var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var N: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var st: PROXY.Stand = PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["t3080b", 0], P, idx, N, Basis(), null)
	var per := PROXY.LEAF * 3
	PROXY.soup_cap = per * 10
	var pose := func(k: int) -> Transform3D: return Transform3D(Basis(), Vector3(k, 0, 0))
	var over := 0
	for k in 10:
		PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(k))
	PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(0))   # used again: now the most recent
	var lift := int(round(0.01 * 1e7))
	PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(10))   # over the budget: the least recently used make room
	_ok(st.soup.has([0, lift, pose.call(0)]) and not st.soup.has([0, lift, pose.call(1)]),
		"the copy used again outlives older unused ones")
	for k in range(11, 60):
		PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(k))
		if PROXY._soup_verts > PROXY.soup_cap:
			over += 1
	_ok(over == 0 and PROXY._soup_verts <= PROXY.soup_cap, "60 ship poses on one stand-in keep at most the copy budget (%d of %d vertices)" % [PROXY._soup_verts, PROXY.soup_cap])
	_ok(st.soup.has([0, lift, pose.call(59)]) and not st.soup.has([0, lift, pose.call(1)]), "the newest copy is kept and an old unused one is gone")
	PROXY.soup_cap = PROXY.SOUP_MAX
	PROXY.clear_session()


# A worker still holding a stand-in after it was evicted gets its overlay copy, but keeps and charges none (Artoo, PR 3093).
func _evicted() -> void:
	PROXY.clear_session()
	var sm := SphereMesh.new()
	var arr: Array = sm.get_mesh_arrays()
	var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var N: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var st: PROXY.Stand = PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["t3080", 0], P, idx, N, Basis(), null)
	var v0: int = PROXY._soup_verts
	var live: Array = PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01)
	var live_pos: PackedVector3Array = live[0]
	var live_nrm: PackedVector3Array = live[1]
	_ok(PROXY._soup_verts == v0 + live_pos.size() and st.soup.size() == 1 and st.soup_at.size() == 1,
		"a cached stand-in keeps its overlay copy and charges it")
	var one := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	var tri := PackedInt32Array([0, 1, 2])
	for k in PROXY.CACHE_MAX:
		PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["t3080", k + 1], one, tri, PackedVector3Array(), Basis(), null)
	_ok(not PROXY._cache.has(["t3080", 0]) and not st.live and PROXY._soup_verts == v0,
		"eviction drops it and gives its copies back to the budget")
	var late: Array = PROXY.lifted(st, 1, P, idx, N, Basis(), 0.01)
	var late_pos: PackedVector3Array = late[0]
	var late_nrm: PackedVector3Array = late[1]
	var want_v := (mini(2 * PROXY.LEAF, st.tris) - PROXY.LEAF) * 3
	_ok(late_pos.size() == want_v and late_nrm.size() == want_v and late_pos[0].is_finite() and late_nrm[0].is_finite(),
		"a worker holding the evicted stand-in still gets a valid patch (%d verts)" % late_pos.size())
	_ok(PROXY._soup_verts == v0 and st.soup.is_empty() and st.soup_at.is_empty(),
		"and the evicted stand-in keeps and charges nothing (budget %d, start %d)" % [PROXY._soup_verts, v0])
	# Recomputing patch 0 on the evicted stand-in must return the exact same lifted patch and still leak 0 budget.
	var replay: Array = PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01)
	_ok((replay[0] as PackedVector3Array) == live_pos and (replay[1] as PackedVector3Array) == live_nrm,
		"an evicted stand-in recomputes a previously cached patch identically")
	_ok(PROXY._soup_verts == v0 and st.soup.is_empty() and st.soup_at.is_empty(),
		"recomputing on an evicted stand-in leaks 0 overlay budget (budget %d, start %d)" % [PROXY._soup_verts, v0])
	PROXY.clear_session()


# Two ships of one hull: the mesh sits off-centre and turned in each ship, and the second ship is far away and turned,
# so its pose differs from the first by float rounding only.
func _two_ships() -> void:
	PROXY.lanes_override = -1
	PROXY.serial = false
	var local := Transform3D(Basis(Vector3(0.2, 1, 0).normalized(), 0.37), Vector3(0.31, 0.07, -0.13))
	var a: Array = CANON.synthetic_ship(world, 192, true, true, "ithar", null, "P", Vector3.ZERO, null, 0.0, local)
	var mesh: Mesh = (a[2] as MeshInstance3D).mesh
	var b: Array = CANON.synthetic_ship(world, 192, true, true, "ithar", null, "P", Vector3(731.7, -12.3, 419.9), mesh, 2.2, local)
	PROXY.enabled_override = 1
	PROXY.clear_session()
	var ents_a: Array = CANON.ents(a[0], a[1])
	a[1]._orig = []
	CANON.rebuild(a[1], ents_a)
	var built := PROXY.builds
	var ents_b: Array = CANON.ents(b[0], b[1])
	b[1]._orig = []
	var on: Dictionary = CANON.wound_canon(CANON.rebuild(b[1], ents_b), b[1].hull.L)
	var slack: float = PROXY.last_slack
	_ok(PROXY.builds == built, "two ships of one hull share one stand-in (built %d, after the second ship %d; slack %s)" % [built, PROXY.builds, str(slack)])
	PROXY.enabled_override = 0
	b[1]._orig = []
	var off: Dictionary = CANON.wound_canon(CANON.rebuild(b[1], ents_b), b[1].hull.L)
	var d: Dictionary = CANON.diff(off, on)
	_ok(d.is_empty(), "the second ship draws the same wound on the shared stand-in as without it %s" % str(d))
	PROXY.enabled_override = -1
	a[0].queue_free()
	b[0].queue_free()


func _case(authored: bool, faction := "ithar") -> void:
	var tag := "%s/%s" % [faction, "authored" if authored else "plain"]
	var made: Array = CANON.synthetic_ship(world, 192, true, authored, faction)
	var fx = made[0]
	var s = made[1]
	var L: float = s.hull.L
	_ok(PROXY.wants(s.hull.tri_count), "%s: the %d triangle hull is dense enough for the stand-in" % [tag, s.hull.tri_count])
	var ents: Array = CANON.ents(fx, s)
	_ok(ents.size() > 4, "%s: %d wound marks" % [tag, ents.size()])

	# the wound rebuild: stand-in off, on (lane slices), on (serial), then on again from the session's stand-in
	var canon := {}
	var removed := 0
	for mode in ["off", "on", "serial"]:
		PROXY.enabled_override = 0 if mode == "off" else 1
		PROXY.serial = mode == "serial"
		PROXY.lanes_override = 1   # the slices on free lanes (off by default until the PC timing run)
		PROXY.clear_session()
		s._orig = []
		var res: Dictionary = CANON.rebuild(s, ents)
		canon[mode] = CANON.wound_canon(res, L)
		if mode == "off":
			removed = int(canon[mode]["surf0"]["tris"])
	_ok(canon["off"].has("inside_lip") and canon["off"].has("skin") and canon["off"].has("inside"),
		"%s: the wound has cut lips, inside and overlay skin to compare" % tag)
	var d: Dictionary = CANON.diff(canon["off"], canon["on"])
	_ok(d.is_empty(), "%s: the wound with the stand-in draws the same triangles as the full mesh pass (%d kept hull faces) %s" % [tag, removed, str(d)])
	d = CANON.diff(canon["on"], canon["serial"])
	_ok(d.is_empty(), "%s: lane slices draw the same as the serial pass %s" % [tag, str(d)])
	PROXY.serial = false
	var built := PROXY.builds
	_ok(built > 0, "%s: the stand-in was built for the dense surface" % tag)
	d = CANON.diff(canon["off"], CANON.wound_canon(CANON.rebuild(s, ents), L))
	_ok(PROXY.builds == built, "%s: the next rebuild reuses the session's stand-in (built %d, now %d)" % [tag, built, PROXY.builds])
	_ok(d.is_empty(), "%s: the reused stand-in draws the same wound %s" % [tag, str(d)])

	# the death cut: the same pieces, triangle for triangle
	var pieces := {}
	for mode in ["off", "on"]:
		PROXY.enabled_override = 0 if mode == "off" else 1
		PROXY.clear_session()
		pieces[mode] = CANON.death_canon(await CANON.death_pieces(self, fx, s), L)
	_ok(not (pieces["off"] as Dictionary).is_empty(), "%s: the death cut made pieces (%d piece surfaces)" % [tag, pieces["off"].size()])
	d = CANON.diff(pieces["off"], pieces["on"])
	_ok(d.is_empty(), "%s: death pieces with the stand-in are the same triangles %s" % [tag, str(d)])
	PROXY.enabled_override = -1
	fx.queue_free()
	await process_frame
