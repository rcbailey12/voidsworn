extends SceneTree
## Refs #3080. CPU timing probe for the destruct stand-in (Bet D), not a frame gate.
## Synthetic dense hull (cloud): godot --headless --path godot --script res://bench/destruct_proxy_probe.gd
## Real installed hulls (PC):    ... --script res://bench/destruct_proxy_probe.gd -- <installed godot/gen> I15_11 V16_37
## Prints PROXY lines: the wound rebuild (all sections at stage 4 plus weapon marks) and the death cut, each timed with
## the stand-in off and on, on the same hull, seed and marks.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SV := preload("res://render/ship_view.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")

const REAL := {"I15_11": ["ithar", "Cruiser"], "V16_37": ["voidsworn", "Cruiser"], "B21_11": ["chorus", "Cruiser"],
	"H10_23": ["hegemony", "Battleship"], "C15s_23": ["corsair", "Cruiser"], "D21_23": ["deathless", "Cruiser"],
	"I8_37": ["ithar", "Ark"], "B22_11": ["chorus", "Carrier"]}
const LOOKS := [["torp", 3], ["macro", 3], ["lance", 3], ["plasma", 2], ["flak", 2]]

var world: Node3D


func _init() -> void:
	GUARD.arm(self, "destruct_proxy_probe", 1500.0)
	_run.call_deferred()


func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return v if v != "" else d


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		var segs := int(_env("PROBE_SEGS", "1024"))
		await _measure_synthetic(segs)
	else:
		var gen := str(args[0]).replace("\\", "/")
		SV.manifest_path = gen.path_join("manifest.json")
		var codes: Array = args.slice(1) if args.size() > 1 else ["I15_11", "V16_37"]
		for code in codes:
			if not REAL.has(code):
				printerr("PROXY unknown hull ", code)
				quit(1)
				return
			if not await _measure_real(gen, code):
				quit(1)
				return
	print("PROXY PASS")
	quit()


# A dense ellipsoid hull with fine ridges (about 2 * segs * segs * 0.42 triangles), a stand-in for the 858k Glasswright.
static func dense_mesh(segs: int, plates := false) -> ArrayMesh:
	var sm := SphereMesh.new()
	sm.radial_segments = segs
	sm.rings = maxi(8, int(segs * 0.42))
	sm.radius = 1.0
	sm.height = 2.0
	var arr: Array = sm.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in v.size():
		var p := v[i]
		var ridge := 1.0 + 0.012 * sin(p.x * 90.0) * sin(atan2(p.z, p.y) * 24.0)
		v[i] = Vector3(p.x * 12.0, p.y * 2.5 * ridge, p.z * 4.0 * ridge)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TANGENT] = null
	if plates:
		# kit armour on the dense hull: a few big flat plates in the same surface (refinement splits them under marks)
		var vi: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var nv := v.size()
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		for k in 6:
			var x0 := -10.0 + k * 3.4
			var corners := [Vector3(x0, 2.6, -1.5), Vector3(x0 + 3.0, 2.6, -1.5), Vector3(x0 + 3.0, 2.6, 1.5), Vector3(x0, 2.6, 1.5)]
			for c in corners:
				v.append(c)
				uv.append(Vector2.ZERO)
			var b := nv + k * 4
			vi.append_array(PackedInt32Array([b, b + 2, b + 1, b, b + 3, b + 2]))
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_INDEX] = vi
		arr[Mesh.ARRAY_NORMAL] = null
	var st := SurfaceTool.new()
	st.create_from_arrays(arr)
	st.generate_normals()
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
	am.surface_set_material(0, StandardMaterial3D.new())
	return am


func _measure_synthetic(segs: int) -> void:
	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	var t_m := Time.get_ticks_msec()
	mi.mesh = dense_mesh(segs, _env("PROBE_PLATES", "0") == "1")
	body.add_child(mi)
	var tris := (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	print("PROXY synthetic segs=%d tris=%d built in %d ms" % [segs, tris, Time.get_ticks_msec() - t_m])
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": null, "quality": "max", "seed": 20261206})
	fx.defer_initial_cuts = true
	fx.add_ship("P", body, {"faction": _env("PROBE_FAC", "ithar"), "cls": "Cruiser", "size": 1.0, "meshes": [mi], "shielded": false})
	fx._later.clear()
	var s = fx.ship("P")
	s.hull.authored = _env("PROBE_AUTHORED", "1") == "1"
	for i in 3:
		var x := (i - 1) * 7.0
		s._anchors["a%d" % i] = {"p": Vector3(x, 2.5, 0), "n": Vector3.UP, "t": {}}
		s._anchors["b%d" % i] = {"p": Vector3(x + 2.0, 2.3, 1.2), "n": Vector3(0, 0.9, 0.3).normalized(), "t": {}}
	await _measure(fx, s, "synthetic")


func _measure_real(gen: String, code: String) -> bool:
	var row: Array = REAL[code]
	var path := gen.path_join("ships/%s.scn" % code)
	var ships: Dictionary = SV.manifest().get("ships", {})
	if not ships.has(code) or not ResourceLoader.exists(path, "PackedScene"):
		printerr("PROXY missing A4 scene: ", path)
		return false
	ships[code]["res"] = path
	var sv := SV.new()
	world.add_child(sv)
	seed(2070)
	sv.setup({"id": "P", "code": code, "fac": row[0], "cls": row[1], "facing": 0, "hp": 100, "maxHp": 100, "size": 1.0}, Vector3.ZERO, true)
	sv.set_process(false)
	if not sv.a4:
		printerr("PROXY did not load the A4 hull: ", code)
		return false
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "seed": 20261026, "shake": 0.0})
	fx.defer_initial_cuts = true
	fx.add_ship("P", sv, {"faction": row[0], "cls": row[1], "code": code, "size": 1.0, "shielded": false})
	var s = fx.ship("P")
	await _measure(fx, s, code)
	sv.queue_free()
	fx.queue_free()
	return true


func _ents(fx, s) -> Array:
	var ents: Array = []
	for i in 3:
		ents.append_array(s._plan(fx, i, 4))
	var h = s.hull
	for j in LOOKS.size():
		var hit: Dictionary = h.hit_point(h.c + Vector3(0, h.H, h.W) * 3.0, j % 3)
		if hit.is_empty():
			continue
		ents.append_array(BREACH.marks_for(h, LOOKS[j][0], LOOKS[j][1], hit["p"], hit["n"], -(hit["n"] as Vector3), 1.3 + j, str(s.faction)))
	return BREACH.cap_holes(ents)


func _job(s, ents: Array) -> Dictionary:
	if s._orig.is_empty():
		s._orig = BREACH.gather(s)
	var h = s.hull
	return {"surfs": s._orig, "ents": ents, "q": h.L * 2e-4, "cell": h.L / 16.0, "ovl": h.L * 0.0006, "hull": h,
		"organic": s.faction == "chorus", "wound_kind": int(s.fac.get("wound_kind", 0)), "mesh_on_worker": false}


static func _tris(res: Dictionary) -> int:
	var n := 0
	for a in res.get("surfs", []):
		if a != null:
			n += (a[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return n


static func _sig(res: Dictionary) -> String:
	# what the player sees of the rebuilt skin: every surface's removed count and displaced vertex sum
	var parts: Array = []
	for a in res.get("surfs", []):
		if a == null:
			parts.append("-")
			continue
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var gone := 0
		for t in idx.size() / 3:
			if idx[t * 3 + 1] == idx[t * 3] and idx[t * 3 + 2] == idx[t * 3]:
				gone += 1
		parts.append("%d" % gone)
	var inside: int = 0 if res.get("inside_a") == null else (res["inside_a"][Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var skin: int = 0 if res.get("skin_a") == null else (res["skin_a"][Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	return "removed=%s inside_v=%d skin_v=%d moved=%s inside_sum=%s skin_sum=%s" % [",".join(parts), inside, skin,
		_moved(res), _sum(res.get("inside_a")), _sum(res.get("skin_a"))]


# Order-free fingerprints: the sum of a mesh's positions (rounded), and of every rebuilt surface's vertices.
static func _sum(a) -> String:
	if a == null:
		return "-"
	var x := 0.0
	var y := 0.0
	var z := 0.0
	for p in (a[Mesh.ARRAY_VERTEX] as PackedVector3Array):
		x += p.x
		y += p.y
		z += p.z
	return "(%.3f,%.3f,%.3f)" % [x, y, z]


static func _moved(res: Dictionary) -> String:
	var out: Array = []
	for a in res.get("surfs", []):
		out.append(_sum(a) if a != null else "-")
	return ",".join(out)


func _measure(fx, s, label: String) -> void:
	var ents := _ents(fx, s)
	print("PROXY %s hull L=%.2f tris=%d ents=%d" % [label, s.hull.L, s.hull.tri_count, ents.size()])
	if _env("PROBE_ENTS", "0") == "1":
		for e in ents:
			print("PROXY ent kind=%d style=%d v2=%d R=%.4f inf=%.4f cut=%.4f ov=%.4f tess=%.4f (of L)" % [e.kind, e.style, e.v2, e.R / s.hull.L,
				sqrt(e.inf2) / s.hull.L, sqrt(maxf(e.cutr2, 0.0)) / s.hull.L, e.ov / s.hull.L, e.tess / s.hull.L])
	for mode in ["off", "on"]:
		PROXY.enabled_override = 1 if mode == "on" else 0
		PROXY.serial = _env("PROBE_SERIAL", "0") == "1"
		PROXY.clear_session()
		s._orig = []
		var cache := {}
		var t0 := Time.get_ticks_usec()
		var res: Dictionary = _on_worker(_job(s, ents), cache)
		var first := (Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		res = _on_worker(_job(s, ents), cache)
		var again := (Time.get_ticks_usec() - t0) / 1000.0
		print("PROXY %s wound proxy=%s first=%.0f ms (grids and stand-in included) again=%.0f ms phases=%s tris_after=%d %s split=%s" % [
			label, mode, first, again, str(res.get("phases", [])), _tris(res), _sig(res), str(res.get("surface_ms", {}))])
	PROXY.enabled_override = -1
	if _env("PROBE_DEATH", "1") == "1":
		await _measure_death(fx, s, label)


func _measure_death(fx, s, label: String) -> void:
	for mode in ["off", "on"]:
		PROXY.enabled_override = 1 if mode == "on" else 0
		PROXY.serial = _env("PROBE_SERIAL", "0") == "1"
		PROXY.clear_session()
		for k in ["cut_task", "cut_job"]:
			if s.has_meta(k):
				s.remove_meta(k)
		var t0 := Time.get_ticks_usec()
		DEATH.precompute(fx, s)
		if not s.has_meta("cut_task"):
			print("PROXY %s death proxy=%s no cut task" % [label, mode])
			continue
		var tid: int = s.get_meta("cut_task")
		while not WorkerThreadPool.is_task_completed(tid):
			await process_frame
		var job: Dictionary = s.get_meta("cut_job")
		DEATH.finish_precompute(fx, s)
		var parts: Array = job.get("out", [])
		var n := 0
		var sig: Array = []
		for pc in parts:
			n += int(pc.get("n", 0))
			var tri := 0
			for sd in pc["surfs"]:
				tri += _tri_count(sd["arrays"])
			sig.append(tri)
		print("PROXY %s death proxy=%s wall=%.0f ms cut=%.0f ms hulls=%.0f ms pieces=%d verts=%d piece_tris=%s" % [label, mode,
			(Time.get_ticks_usec() - t0) / 1000.0, job.get("cut_usec", 0) / 1000.0, job.get("hulls_usec", 0) / 1000.0, parts.size(), n, str(sig)])
	PROXY.enabled_override = -1


static func _tri_count(arrays: Array) -> int:
	var idx = arrays[Mesh.ARRAY_INDEX]
	return (idx.size() if idx != null and not (idx as PackedInt32Array).is_empty() else (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3


# The rebuild as the battle runs it: on a worker task (so the wound pass may use the free lanes), waited for here.
func _on_worker(job: Dictionary, cache: Dictionary) -> Dictionary:
	if _env("PROBE_MAIN", "0") == "1":
		return BREACH.compute(job, cache)
	var work := BREACH.RebuildWork.new()
	work.surface_cache = cache
	var tid := WorkerThreadPool.add_task(BREACH.rebuild.bind(work, job))
	WorkerThreadPool.wait_for_task_completion(tid)
	var helpers = DEATH.take_cut_helper_ids()
	if helpers != null:
		for h in helpers:
			WorkerThreadPool.wait_for_task_completion(h)
	return work.out

