extends SceneTree
## Refs #3080. CPU timing probe for the destruct stand-in (Bet D), not a frame gate.
## Synthetic dense hull (cloud): godot --headless --path godot --script res://bench/destruct_proxy_probe.gd
## Real installed hulls (PC):    ... --script res://bench/destruct_proxy_probe.gd -- <installed godot/gen> I15_11 V16_37
## Prints PROXY lines: the wound rebuild (all sections at stage 4 plus weapon marks) and the death cut, each timed with
## the stand-in off and on, on the same hull, seed and marks, then "geometry MATCH" or "DIFFERS" for every drawn triangle
## (bench/destruct_canon.gd: positions, faces, normals, lips, caps, death pieces).

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const CANON := preload("res://bench/destruct_canon.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")

var world: Node3D
var failed := false


func _init() -> void:
	GUARD.arm(self, "destruct_proxy_probe", 2300.0)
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
		var codes: Array = args.slice(1) if args.size() > 1 else ["I15_11", "V16_37"]
		for code in codes:
			if not await _measure_real(gen, code):
				quit(1)
				return
	if failed:
		printerr("PROXY FAILED")
		quit(1)
		return
	print("PROXY PASS")
	quit()


func _measure_synthetic(segs: int) -> void:
	var t_m := Time.get_ticks_msec()
	var made: Array = CANON.synthetic_ship(world, segs, _env("PROBE_PLATES", "0") == "1", _env("PROBE_AUTHORED", "1") == "1", _env("PROBE_FAC", "glasswrights"))
	print("PROXY synthetic segs=%d tris=%d built in %d ms" % [segs, made[1].hull.tri_count, Time.get_ticks_msec() - t_m])
	await _measure(made[0], made[1], "synthetic")


func _measure_real(gen: String, code: String) -> bool:
	var made: Array = CANON.real_ship(world, gen, code)
	if made.is_empty():
		return false
	await _measure(made[0], made[1], code)
	made[0].queue_free()
	return true


func _tris(res: Dictionary) -> int:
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
	var ents := CANON.ents(fx, s)
	print("PROXY %s hull L=%.2f tris=%d ents=%d" % [label, s.hull.L, s.hull.tri_count, ents.size()])
	if _env("PROBE_ENTS", "0") == "1":
		for e in ents:
			print("PROXY ent kind=%d style=%d v2=%d R=%.4f inf=%.4f cut=%.4f ov=%.4f tess=%.4f (of L)" % [e.kind, e.style, e.v2, e.R / s.hull.L,
				sqrt(e.inf2) / s.hull.L, sqrt(maxf(e.cutr2, 0.0)) / s.hull.L, e.ov / s.hull.L, e.tess / s.hull.L])
	var canon := {}
	for mode in ["off", "on"]:
		PROXY.enabled_override = 1 if mode == "on" else 0
		PROXY.serial = _env("PROBE_SERIAL", "0") == "1"
		PROXY.clear_session()
		s._orig = []
		var cache := {}
		var t0 := Time.get_ticks_usec()
		var res: Dictionary = CANON.worker_rebuild(s, ents, cache)
		var first := (Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		res = CANON.worker_rebuild(s, ents, cache)
		var again := (Time.get_ticks_usec() - t0) / 1000.0
		canon[mode] = CANON.wound_canon(res, s.hull.L)
		print("PROXY %s wound proxy=%s first=%.0f ms (grids and stand-in included) again=%.0f ms phases=%s tris_after=%d %s split=%s" % [
			label, mode, first, again, str(res.get("phases", [])), _tris(res), _sig(res), str(res.get("surface_ms", {}))])
	var d := CANON.diff(canon["off"], canon["on"])
	failed = failed or not d.is_empty() or canon["off"].is_empty()
	print("PROXY %s wound geometry %s" % [label, "MATCH (every triangle, normal, lip and cap)" if d.is_empty() else "DIFFERS " + str(d)])
	PROXY.enabled_override = -1
	if _env("PROBE_DEATH", "1") == "1":
		await _measure_death(fx, s, label, ents)


func _measure_death(fx, s, label: String, ents: Array) -> void:
	var canon := {}
	for mode in ["off", "on"]:
		PROXY.enabled_override = 1 if mode == "on" else 0
		PROXY.serial = _env("PROBE_SERIAL", "0") == "1"
		s._dmg_surface_cache = {}
		var applied := await CANON.rebuild(self, fx, s, ents)
		if applied.is_empty():
			failed = true
			continue
		var t0 := Time.get_ticks_usec()
		var parts: Array = await CANON.death_pieces(self, fx, s)
		if parts.is_empty():
			failed = true
			print("PROXY %s death proxy=%s no cut" % [label, mode])
			continue
		var sig: Array = []
		for pc in parts:
			var tri := 0
			for sd in pc["surfs"]:
				tri += _tri_count(sd["arrays"])
			sig.append(tri)
		canon[mode] = CANON.death_canon(parts, s.hull.L)
		print("PROXY %s death proxy=%s wall=%.0f ms pieces=%d piece_tris=%s" % [label, mode, (Time.get_ticks_usec() - t0) / 1000.0, parts.size(), str(sig)])
	if canon.size() == 2:
		var d := CANON.diff(canon["off"], canon["on"])
		failed = failed or not d.is_empty()
		print("PROXY %s death geometry %s" % [label, "MATCH (every piece triangle)" if d.is_empty() else "DIFFERS " + str(d)])
	PROXY.enabled_override = -1


static func _tri_count(arrays: Array) -> int:
	var idx = arrays[Mesh.ARRAY_INDEX]
	return (idx.size() if idx != null and not (idx as PackedInt32Array).is_empty() else (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
