extends SceneTree
## Refs #3080 (Bet D). The destruct stand-in must not change what the player sees: on a dense synthetic hull (with kit
## plates, authored and plain), the wound rebuild gives the same removed faces, moved vertices, inside and overlay skin
## with the stand-in off and on, and with the wound pass in lane slices or serial; the death cut gives the same piece
## triangles; and the stand-in is built once per surface and reused by the next rebuild of the session.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")
const PROBE := preload("res://bench/destruct_proxy_probe.gd")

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
	for authored in [true, false]:
		await _case(authored)
	PROXY.enabled_override = -1
	PROXY.serial = false
	PROXY.clear_session()
	if fails > 0:
		printerr("destruct_proxy_3080_check FAILED (%d)" % fails)
		quit(1)
		return
	print("destruct_proxy_3080_check PASS")
	quit()


func _case(authored: bool) -> void:
	var tag := "authored" if authored else "plain"
	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	mi.mesh = PROBE.dense_mesh(192, true)
	body.add_child(mi)
	var tris := (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	_ok(PROXY.wants(tris), "%s: the %d triangle hull is dense enough for the stand-in" % [tag, tris])
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": null, "quality": "max", "seed": 20261206})
	fx.defer_initial_cuts = true
	fx.add_ship("P", body, {"faction": "ithar", "cls": "Cruiser", "size": 1.0, "meshes": [mi], "shielded": false})
	fx._later.clear()
	var s = fx.ship("P")
	s.hull.authored = authored
	for i in 3:
		var x := (i - 1) * 7.0
		s._anchors["a%d" % i] = {"p": Vector3(x, 2.5, 0), "n": Vector3.UP, "t": {}}
		s._anchors["b%d" % i] = {"p": Vector3(x + 2.0, 2.3, 1.2), "n": Vector3(0, 0.9, 0.3).normalized(), "t": {}}
	var ents := _ents(fx, s)
	_ok(ents.size() > 4, "%s: %d wound marks" % [tag, ents.size()])

	# the wound rebuild: stand-in off, on (lane slices), on (serial), then on again from the session's stand-in
	var sigs := {}
	for mode in ["off", "on", "serial"]:
		PROXY.enabled_override = 0 if mode == "off" else 1
		PROXY.serial = mode == "serial"
		PROXY.clear_session()
		s._orig = []
		var res := _rebuild(s, ents)
		sigs[mode] = PROBE._sig(res)
	_ok(sigs["on"] == sigs["off"], "%s: the wound with the stand-in matches the full mesh pass\n  off %s\n  on  %s" % [tag, sigs["off"], sigs["on"]])
	_ok(sigs["serial"] == sigs["on"], "%s: lane slices match the serial pass" % tag)
	PROXY.serial = false
	var built := PROXY.builds
	_ok(built > 0, "%s: the stand-in was built for the dense surface" % tag)
	var again := PROBE._sig(_rebuild(s, ents))
	_ok(PROXY.builds == built, "%s: the next rebuild reuses the session's stand-in (built %d, now %d)" % [tag, built, PROXY.builds])
	_ok(again == sigs["off"], "%s: the reused stand-in gives the same wound" % tag)

	# the death cut: the same pieces, triangle for triangle
	var pieces := {}
	for mode in ["off", "on"]:
		PROXY.enabled_override = 0 if mode == "off" else 1
		PROXY.clear_session()
		pieces[mode] = await _death(fx, s)
	_ok(not (pieces["off"] as Array).is_empty(), "%s: the death cut made pieces %s" % [tag, str(pieces["off"])])
	_ok(pieces["on"] == pieces["off"], "%s: death pieces with the stand-in match (%s vs %s)" % [tag, str(pieces["on"]), str(pieces["off"])])
	PROXY.enabled_override = -1
	fx.queue_free()
	body.queue_free()
	await process_frame


func _ents(fx, s) -> Array:
	var ents: Array = []
	for i in 3:
		ents.append_array(s._plan(fx, i, 4))
	var h = s.hull
	var looks := [["torp", 3], ["macro", 3], ["lance", 3], ["plasma", 2], ["flak", 2]]
	for j in looks.size():
		var hit: Dictionary = h.hit_point(h.c + Vector3(0, h.H, h.W) * 3.0, j % 3)
		if hit.is_empty():
			continue
		ents.append_array(BREACH.marks_for(h, looks[j][0], looks[j][1], hit["p"], hit["n"], -(hit["n"] as Vector3), 1.3 + j, "ithar"))
	return BREACH.cap_holes(ents)


# The rebuild as the battle runs it: on a worker task, so the wound pass may take the free lanes.
func _rebuild(s, ents: Array) -> Dictionary:
	if s._orig.is_empty():
		s._orig = BREACH.gather(s)
	var h = s.hull
	var job := {"surfs": s._orig, "ents": ents, "q": h.L * 2e-4, "cell": h.L / 16.0, "ovl": h.L * 0.0006, "hull": h,
		"organic": false, "wound_kind": int(s.fac.get("wound_kind", 0)), "mesh_on_worker": false}
	var work := BREACH.RebuildWork.new()
	work.surface_cache = {}
	var tid := WorkerThreadPool.add_task(BREACH.rebuild.bind(work, job))
	WorkerThreadPool.wait_for_task_completion(tid)
	var helpers = DEATH.take_cut_helper_ids()
	if helpers != null:
		for hid in helpers:
			WorkerThreadPool.wait_for_task_completion(hid)
	return work.out


func _death(fx, s) -> Array:
	for k in ["cut_task", "cut_job"]:
		if s.has_meta(k):
			s.remove_meta(k)
	DEATH.precompute(fx, s)
	if not s.has_meta("cut_task"):
		return []
	var tid: int = s.get_meta("cut_task")
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	var job: Dictionary = s.get_meta("cut_job")
	DEATH.finish_precompute(fx, s)
	var sig: Array = []
	for pc in job.get("out", []):
		var tri := 0
		for sd in pc["surfs"]:
			tri += PROBE._tri_count(sd["arrays"])
		sig.append(tri)
	return sig
