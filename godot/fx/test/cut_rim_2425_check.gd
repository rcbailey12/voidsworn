extends SceneTree
# Issue 2425: the death cut caps only loops the cut made (a cut edge borders two pieces, an old rim one). A plate the
# triangle diet opened (its underside deleted, PR 2424) is an open rim in the source mesh, so it gets no cap lip at every kill. A hull block with 320 plates on its top, closed
# and then open-bottomed, goes through the real cut (DEATH._cut): uncut, the open plates add 0 cap loops (before the fix,
# 320 loops and 7,680 cap vertices); cut in two, the open plates add no more cap loops than the closed ones. Prints the
# seal times of both so a slower cut shows.
# usage: godot --headless --path godot --script res://fx/test/cut_rim_2425_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PLATES := 320
var failures := 0


func _init() -> void:
	GUARD.arm(self, "cut_rim_2425_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + message)
	if not ok:
		failures += 1


# a box's faces as triangles, outward wound (Godot's front face is clockwise seen from outside); skip names faces left out
static func _box(v: PackedVector3Array, idx: PackedInt32Array, lo: Vector3, hi: Vector3, skip_bottom := false) -> void:
	var c := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z),
		Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	var faces := [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [3, 7, 6, 2], [0, 4, 7, 3], [1, 2, 6, 5]]   # -z +z -y +y -x +x
	for fi in faces.size():
		if skip_bottom and fi == 2: continue
		var f: Array = faces[fi]
		var b := v.size()
		for k in 4: v.append(c[f[k]])
		idx.append_array(PackedInt32Array([b, b + 2, b + 1, b, b + 3, b + 2]))


static func _surface(open_plates: bool) -> Dictionary:
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	_box(v, idx, Vector3(-8, -1, -2), Vector3(8, 1, 2))
	# 320 plates in a 40 x 8 grid on the top, each sunk a little into the deck (the diet deleted the buried underside)
	for i in PLATES:
		var x := -7.8 + float(i % 40) * 0.39
		var z := -1.8 + float(i / 40) * 0.45
		_box(v, idx, Vector3(x, 0.98, z), Vector3(x + 0.3, 1.05, z + 0.35), open_plates)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_INDEX] = idx
	return {"arrays": arr, "xf": Transform3D.IDENTITY, "mat": null}


static func _job(open_plates: bool, seeds: PackedVector3Array) -> Dictionary:
	return {"seeds": seeds, "surfs": [_surface(open_plates)], "organic": false, "faction": "hullbreakers", "L": 16.0}


static func _count(pieces: Array) -> Dictionary:
	var out := {"loops": 0, "rims": 0, "cap_v": 0, "edges": 0}
	for pc in pieces:
		out["loops"] += int(pc.get("cap_loops", 0))
		out["rims"] += int(pc.get("rim_loops", 0))
		out["edges"] += int(pc.get("boundary_edges", 0))
		var cap: Array = pc.get("cap", [])
		if not cap.is_empty(): out["cap_v"] += (cap[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		if pc.has("_seal"): out["kept_sets"] = true
	return out


static func _timed(open_plates: bool, seeds: PackedVector3Array) -> Array:
	var best := 1e18
	var pieces: Array = []
	for r in 5:
		var job := _job(open_plates, seeds)
		var t0 := Time.get_ticks_usec()
		pieces = DEATH._cut(job)
		best = minf(best, float(Time.get_ticks_usec() - t0) / 1000.0)
	return [pieces, best]


func _run() -> void:
	DEATH.cut_serial = true
	var one := PackedVector3Array([Vector3.ZERO])
	var two := PackedVector3Array([Vector3(-4, 0, 0), Vector3(4, 0, 0)])
	for case in [["uncut", one], ["cut in two", two]]:
		var closed := _timed(false, case[1])
		var opened := _timed(true, case[1])
		var c := _count(closed[0])
		var o := _count(opened[0])
		print("  %s: closed plates loops=%d cap_vertices=%d edges=%d %.1f ms; open plates loops=%d rims=%d cap_vertices=%d edges=%d %.1f ms"
			% [case[0], c["loops"], c["cap_v"], c["edges"], closed[1], o["loops"], o["rims"], o["cap_v"], o["edges"], opened[1]])
		_check(not o.has("kept_sets") and not c.has("kept_sets"), "%s: no piece keeps its seal working state" % case[0])
		if case[0] == "uncut":
			_check(c["loops"] == 0 and c["edges"] == 0, "uncut closed plates: 0 boundary edges, 0 cap loops")
			_check(o["edges"] == PLATES * 4, "uncut open plates: every plate rim is open (%d edges)" % o["edges"])
			_check(o["loops"] == 0 and o["cap_v"] == 0, "uncut open plates: 0 cap loops, 0 cap vertices (was 320 and 7,680)")
			_check(o["rims"] == PLATES, "uncut open plates: all %d rims left uncapped" % PLATES)
		else:
			_check(c["loops"] > 0, "the cut itself is still capped (%d loops)" % c["loops"])
			_check(o["loops"] <= c["loops"], "open plates add no cap loops over closed ones (%d vs %d)" % [o["loops"], c["loops"]])
			_check(o["rims"] > 0, "the open plates away from the tear stay uncapped (%d rims)" % o["rims"])
	DEATH.cut_serial = false
	# the worker lanes: a parallel cut hands back exactly what it reserved (Artoo on PR 2427: the two seal passes once
	# returned one reservation twice, leaving the shared count below zero)
	var before := DEATH._lanes_in_use
	var job := _job(true, two)
	var out := [[]]
	preload("res://fx/fx.gd")._watch_retired()
	var tid := WorkerThreadPool.add_task(func() -> void: out[0] = DEATH._cut(job))
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	WorkerThreadPool.wait_for_task_completion(tid)
	var c2 := _count(out[0])
	_check(DEATH.cut_lanes(2) == 0 or DEATH._lanes_in_use == before,
		"a parallel cut leaves the lane count where it was (%d, budget %d)" % [DEATH._lanes_in_use, DEATH.cut_lanes(2)])
	_check(c2["loops"] == 18 and c2["rims"] == 312, "the parallel cut caps the same loops as the serial one (%d, %d rims)" % [c2["loops"], c2["rims"]])
	print("cut_rim_2425_check: %d failures" % failures)
	quit(1 if failures else 0)
