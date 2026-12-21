extends SceneTree
## Issue 3499: headless crash (signal 11 / exit 134) in death-cut worker lanes.
## Godot 4.7.2's GDScript VM caches OPCODE_OPERATOR type signatures and evaluator
## pointers into shared bytecode without atomic ordering across threads. On cold
## worker lanes, `!= null`, `== null`, `not <Object>`, `not <Variant>`, and untyped
## binary operators race and dereference a null evaluator pointer.
##
## This check verifies:
## 1. Verbatim SectionFit and FleshCapFit extracted from fx_death_section.gd survive cold
##    multi-thread barrier runs across high-priority WorkerThreadPool threads.
## 2. LOOK.table() / RUPTURE.interior_of() survive cold concurrent worker access.
## 3. Worker-reachable cut and seal functions contain no `!= null`, `== null`, or
##    `not <Object>` or unchecked dictionary truthiness regressions, in fx_death.gd and
##    the leaves split out of it (issue 4249, issue 4253), and every WORKER_FUNCS name has a real body (or class) in
##    a scanned source: a one-line forwarding facade such as `return CAPS._seal_piece(...)` does not count (issue 4253).
## 4. Cold DEATH._run_cut workers and their helper batches (surfaces, edges,
##    seals) match serial output across metal, glass, and flesh hull fixtures.

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const LOOK := preload("res://fx/faction_look.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const SECTION_SOURCE := "res://fx/fx_death_section.gd"   # issue 4249: SectionFit and FleshCapFit moved here

const WORKER_FUNCS := [
	"_piece_hulls", "_piece_reach", "_extreme_points",
	"_wave_sum", "_break_f", "_path_f", "_break_x", "_machine_at", "_piece_at", "_plan_main", "_plan_assign",
	"_run_cut", "_piece_surface_count", "_upload_piece_surface", "_piece_geometry", "_wreck_lods", "_open_edges",
	"_refine", "_torn", "_cut_lane_budget", "cut_lanes", "_reserve_cut_lanes", "CutBatch", "_run_cut_batch",
	"_small_parts", "_whole_quads", "_uf_find", "_inside_piece", "_calm_plan", "_along_break",
	"_cut", "_trace_tell", "_blank_pieces", "_split_labels", "_label_surface", "_label_rim", "_cut_surface",
	"_sunward_break_dist", "_open_bay_bite_eval", "_open_bay_hull_slices", "_open_bay_in_slice", "_open_bay_near_hull",
	"_open_bay_append_skin", "_open_bay_point_enclosed", "_open_bay_near_any_break",
	"_open_bay_bend_vertex", "_open_bay_solve_bends", "_open_bay_compact_surface", "_polish_open_bay_piece",
	"_sunward_valid_tri", "_sunward_peel_reach", "_sunward_peel_y_wave", "_sunward_peel_field", "_sunward_peel_spec",
	"_sunward_peel_transfer_skin", "_sunward_compact_raw", "_sunward_curl_peel_rim", "_sunward_jagged_joint_face",
	"_sunward_peel_blast_sdf", "_sunward_break_blast_sdf", "_sunward_carve_sdf",
	"_sunward_carve_interior_surface", "_sunward_jagged_label_damage",
	"_end_cap_break_x", "_end_cap_outer_clearance", "_end_cap_breach_sdf", "_end_cap_carve_surface",   # issue 4103 end caps
	"_end_cap_has_candidate", "_end_cap_break_slab_tm", "_breach_piece_end_caps", "_breach_internal_end_caps",
	"_seal_piece", "_seal_edges", "_seal_loops", "_cap_outline", "_loop_torn", "_rand01", "_cap_petals",
	"_carries_rooms", "_forged_lip", "_wander", "_thick_petal",
	"SectionFit", "_section_envelope", "FleshCapFit", "_section_trim_flesh_face", "_section_trim_flesh",
	"_section_faces", "_section_trimesh", "_section_shell", "_section_rooms", "_section_kit", "_inside_rim",
	"_section_recess", "_section_clear_backing", "_section_inset_point", "_section_modules", "_section_members",
	"_section_profile", "_section_loft", "_section_tri", "_section_bone", "_cap_lit_tri", "_cap_tri",
	"_section_texel_scale", "_section_chart", "_section_frame", "_section_sliver_uvs", "_section_cap_charts", "_section_room_charts",
	"_hull_texel_density", "_cap_bone", "_piece_sites_in", "_near_break", "CutWork", "CutAbort",
]


class ErrorSink extends Logger:
	var lock := Mutex.new()
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		lock.lock()
		errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])
		lock.unlock()


var failures := 0
var sink := ErrorSink.new()


func _init() -> void:
	GUARD.arm(self, "death_cut_worker_race_3499_check", 60)
	OS.add_logger(sink)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)


func _extract_class(src: String, header: String) -> String:
	var lines := src.split("\n")
	var start := -1
	for i in lines.size():
		if lines[i].strip_edges() == header:
			start = i
			break
	if start < 0:
		return ""
	var out := PackedStringArray([lines[start]])
	for i in range(start + 1, lines.size()):
		var l := lines[i]
		if l != "" and not l.begins_with("\t") and not l.begins_with("#"):
			break
		out.append(l)
	return "\n".join(out)


func _test_cold_sectionfit_race(src: String, n_threads: int) -> void:
	var sf_src := _extract_class(src, "class SectionFit:")
	var fc_src := _extract_class(src, "class FleshCapFit:")
	_check(not sf_src.is_empty(), "SectionFit class found in " + SECTION_SOURCE)
	_check(not fc_src.is_empty(), "FleshCapFit class found in " + SECTION_SOURCE)
	if sf_src.is_empty() or fc_src.is_empty():
		return

	var box := BoxMesh.new()
	box.size = Vector3(12.0, 3.0, 4.0)
	var arr := box.get_mesh_arrays()
	var faces := PackedVector3Array()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	for i in idx.size():
		faces.append(verts[idx[i]])
	var tm := TriangleMesh.new()
	_check(tm.create_from_faces(faces), "SectionFit test TriangleMesh built")

	var copies := 32
	var bundle := "extends RefCounted\n"
	for c in copies:
		bundle += sf_src.replace("class SectionFit:", "class SF_%d:" % c) + "\n"
		bundle += fc_src.replace("class FleshCapFit:", "class FC_%d:" % c) + "\n"
	bundle += "static func run_all(tm: TriangleMesh) -> int:\n"
	bundle += "\tvar hits := 0\n"
	for c in copies:
		bundle += "\tvar f%d := SF_%d.new()\n" % [c, c]
		bundle += "\tf%d.centre = Vector3.ZERO; f%d.x = Vector3.RIGHT; f%d.y = Vector3.UP; f%d.inward = Vector3.BACK\n" % [c, c, c, c]
		bundle += "\tf%d.bounds = AABB(Vector3(-6,-1.5,-2), Vector3(12,3,4)); f%d.opening = tm; f%d.shell = tm; f%d.envelope = tm; f%d.rooms = tm; f%d.depth = 1.0; f%d.quantum = 0.0001\n" % [c, c, c, c, c, c, c]
		bundle += "\tvar p%d := f%d.point(Vector2(0.1, 0.2), 0.5)\n" % [c, c]
		bundle += "\tif f%d.inside(Vector3.ZERO): hits += 1\n" % c
		bundle += "\tif f%d.shows_room(PackedVector2Array([Vector2(-1,-1), Vector2(1,-1), Vector2(1,1), Vector2(-1,1)]), Rect2(-1,-1,2,2)): hits += 1\n" % c
		bundle += "\tvar g%d := FC_%d.new(tm, 12.0)\n" % [c, c]
		bundle += "\tif g%d.face_inside(Vector3(0.0, 0.0, 0.0), Vector3(0.2, 0.0, 0.0), Vector3(0.0, 0.2, 0.0)) and p%d.is_finite(): hits += 1\n" % [c, c]
	bundle += "\treturn hits\n"

	var rounds := 80
	for _r in rounds:
		var scr := GDScript.new()
		scr.source_code = bundle
		var err := scr.reload()
		if err != OK:
			_check(false, "cold SectionFit bundle reload failed: %d" % err)
			return
		var ready_sem := Semaphore.new()
		var go_sem := Semaphore.new()
		var tids: Array[int] = []
		for _t in n_threads:
			tids.append(WorkerThreadPool.add_task(func() -> void:
				ready_sem.post()
				go_sem.wait()
				scr.call("run_all", tm)
			, true))
		var parked := _await_parked(ready_sem, go_sem, n_threads, "cold SectionFit")
		for tid in tids:
			WorkerThreadPool.wait_for_task_completion(tid)
		if not parked:
			return
	print("WORKER_RACE_3499 cold_sectionfit=%dx%d threads=%d ok" % [rounds, copies, n_threads])


# Artoo on PR 3508: the barrier must never hang the main thread. Wait for every worker to park, but only for a
# bounded time (the guard cannot tick while the main thread blocks), then release the parked workers either way.
func _await_parked(ready_sem: Semaphore, go_sem: Semaphore, n: int, label: String) -> bool:
	var parked := 0
	var deadline := Time.get_ticks_msec() + 20000
	while parked < n and Time.get_ticks_msec() < deadline:
		if ready_sem.try_wait():
			parked += 1
		else:
			OS.delay_msec(1)
	go_sem.post(n)
	_check(parked == n, "%s barrier: %d of %d workers parked within 20 s" % [label, parked, n])
	return parked == n


# The barrier needs every worker running at once, so size it from the pool Godot actually built (its
# threading/worker_pool/max_threads setting, -1 or 0 meaning one per core), never from the core count alone.
func _pool_threads() -> int:
	var cores := OS.get_processor_count()
	var cap := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	var pool := cores if cap <= 0 else cap
	return clampi(pool, 1, 8)


func _test_cold_faction_look(n_threads: int) -> void:
	var factions := ["sunward", "glasswrights", "chorus", "hullbreakers", "eclipse", "meridian"]
	for _r in 8:
		LOOK.reload()
		var ready_sem := Semaphore.new()
		var go_sem := Semaphore.new()
		var results := []
		results.resize(n_threads)
		var tids: Array[int] = []
		for t in n_threads:
			var idx := t
			var fac: String = factions[idx % factions.size()]
			tids.append(WorkerThreadPool.add_task(func() -> void:
				ready_sem.post()
				go_sem.wait()
				var interior := RUPTURE.interior_of(fac)
				results[idx] = not interior.is_empty()
			, true))
		var parked := _await_parked(ready_sem, go_sem, n_threads, "cold faction look")
		for tid in tids:
			WorkerThreadPool.wait_for_task_completion(tid)
		if not parked:
			return
		for t in n_threads:
			_check(bool(results[t]), "concurrent LOOK.table / RUPTURE.interior_of returned valid data")
	print("WORKER_RACE_3499 cold_faction_look ok")


func _test_static_worker_audit() -> void:
	var before := failures
	var re_header := RegEx.new()
	re_header.compile("^(static func|func|class) ([A-Za-z0-9_]+)")
	var re_null_op := RegEx.new()
	re_null_op.compile("(!=|==)\\s*null\\b|\\bnull\\s*(!=|==)")
	var re_not_obj := RegEx.new()
	re_not_obj.compile("\\bnot\\s+(abort|mesh|shell|envelope|rooms|progress|fit\\.shell|fit\\.envelope|fit\\.rooms)\\b(?!\\.)")
	var re_not_get := RegEx.new()
	re_not_get.compile("\\bnot\\s+[A-Za-z_][A-Za-z0-9_]*\\.get\\s*\\(")
	var re_untyped_size := RegEx.new()
	re_untyped_size.compile("\\b(cap|patch)\\[\"v\"\\]\\.size\\(\\)")
	var re_facade := RegEx.new()
	re_facade.compile("^\\t(return )?[A-Z][A-Z0-9_]*\\.[A-Za-z0-9_]+\\(.*\\)\\s*$")

	# Issue 4249: fx_death.gd and the leaf modules split out of it. Worker code may live in any of them.
	var sources := {
		"fx_death.gd": FileAccess.get_file_as_string("res://fx/fx_death.gd"),
		"fx_death_cut_types.gd": FileAccess.get_file_as_string("res://fx/fx_death_cut_types.gd"),
		"fx_death_plan_math.gd": FileAccess.get_file_as_string("res://fx/fx_death_plan_math.gd"),
		"fx_death_section.gd": FileAccess.get_file_as_string("res://fx/fx_death_section.gd"),
		"fx_death_peel.gd": FileAccess.get_file_as_string("res://fx/fx_death_peel.gd"),
		"fx_death_tears.gd": FileAccess.get_file_as_string("res://fx/fx_death_tears.gd"),   # issue 4253
		"fx_death_caps.gd": FileAccess.get_file_as_string("res://fx/fx_death_caps.gd"),   # issue 4253
	}
	var found := {}
	for file: String in sources:
		var src: String = sources[file]
		_check(not src.is_empty(), "worker source %s read" % file)
		var in_func := ""
		var lines := src.split("\n")
		for i in lines.size():
			var line := lines[i]
			var m := re_header.search(line)
			if m:
				var fname := m.get_string(2)
				in_func = fname if fname in WORKER_FUNCS else ""
				# Issue 4253: a facade left in fx_death.gd only forwards to a leaf; the leaf must hold the scanned body.
				if not in_func.is_empty() and (m.get_string(1) == "class" or not _is_facade(lines, i, re_facade)):
					found[in_func] = true
			if in_func.is_empty():
				continue
			var code := line.split("#")[0]
			if re_null_op.search(code):
				_check(false, "%s:%d [%s] uses ==/!= null (emits racy OPCODE_OPERATOR on workers): %s" % [file, i + 1, in_func, line.strip_edges()])
			if re_not_obj.search(code):
				_check(false, "%s:%d [%s] uses `not <Object>` (emits racy OPCODE_OPERATOR on workers): %s" % [file, i + 1, in_func, line.strip_edges()])
			if re_not_get.search(code):
				_check(false, "%s:%d [%s] uses `not` on an unchecked .get() result: %s" % [file, i + 1, in_func, line.strip_edges()])
			if re_untyped_size.search(code):
				_check(false, "%s:%d [%s] calls .size() on untyped dict value (emits racy OPCODE_OPERATOR): %s" % [file, i + 1, in_func, line.strip_edges()])
	# Issue 4249: a worker function moved to a file this list does not scan would drop out of the audit unseen.
	# Issue 4253: its fx_death.gd facade alone no longer hides that; the real body must be in a scanned source.
	for fname: String in WORKER_FUNCS:
		_check(found.has(fname), "WORKER_FUNCS entry %s has a real (non-facade) body in one of the scanned worker sources" % fname)

	var look_src := FileAccess.get_file_as_string("res://fx/faction_look.gd")
	var look_table := _extract_func(look_src, "static func table() -> Dictionary:")
	_check(not look_table.is_empty() and not re_null_op.search(look_table), "faction_look.table() has no ==/!= null")
	var labels_src := FileAccess.get_file_as_string("res://fx/fx_destruct_labels.gd")
	var labels_tris := _extract_func(labels_src, "static func triangles(")
	_check(not labels_tris.is_empty() and not re_null_op.search(labels_tris), "fx_destruct_labels.triangles() has no ==/!= null")
	if failures == before:
		print("WORKER_RACE_3499 static_audit ok")


# Issue 4253: true when the function whose header is lines[at] is a one-line forwarding facade, such as
# `return CAPS._carries_rooms(pc)` or `CAPS._seal_edges(pc, abort)`: past its header (which may wrap), its only code
# line is one call on a preloaded script constant. A body of more than one code line, or any other line, is real code.
func _is_facade(lines: PackedStringArray, at: int, re_facade: RegEx) -> bool:
	var depth := 0
	var i := at
	while i < lines.size():
		var head := lines[i].split("#")[0]
		depth += head.count("(") - head.count(")")
		i += 1
		if depth <= 0:
			break
	var code := PackedStringArray()
	while i < lines.size():
		var l := lines[i]
		if l != "" and not l.begins_with("\t") and not l.begins_with("#"):
			break
		var body := l.split("#")[0]
		if not body.strip_edges().is_empty():
			code.append(body)
		i += 1
	return code.size() == 1 and re_facade.search(code[0]) != null


func _extract_func(src: String, prefix: String) -> String:
	var lines := src.split("\n")
	var start := -1
	for i in lines.size():
		if lines[i].begins_with(prefix):
			start = i
			break
	if start < 0:
		return ""
	var out := PackedStringArray([lines[start]])
	for i in range(start + 1, lines.size()):
		var l := lines[i]
		if l != "" and not l.begins_with("\t") and not l.begins_with("#"):
			break
		out.append(l)
	return "\n".join(out)


func _make_cut_job(faction: String, cap_kind: int, authored: bool) -> Dictionary:
	var skin_box := BoxMesh.new()
	skin_box.size = Vector3(16.0, 2.4, 5.2)
	skin_box.subdivide_width = 10
	skin_box.subdivide_height = 3
	skin_box.subdivide_depth = 4
	var room_box := BoxMesh.new()
	room_box.size = Vector3(13.0, 1.6, 3.6)
	room_box.subdivide_width = 6
	room_box.subdivide_height = 2
	room_box.subdivide_depth = 2
	var detail_box := BoxMesh.new()
	detail_box.size = Vector3(3.0, 0.9, 2.2)
	detail_box.subdivide_width = 3
	detail_box.subdivide_height = 2
	detail_box.subdivide_depth = 2

	var skin_arrays := skin_box.get_mesh_arrays()
	var surfs: Array = [
		{"arrays": skin_arrays, "xf": Transform3D.IDENTITY, "mat": null, "interior": false, "fmt": 0, "skin": true},
		{"arrays": room_box.get_mesh_arrays(), "xf": Transform3D.IDENTITY, "mat": null, "interior": true, "fmt": 0, "skin": false, "room_finish": true},
		{"arrays": detail_box.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(2.0, 0.0, 0.0)), "mat": null, "interior": true, "fmt": 0, "skin": false, "kit_detail": true},
	]
	var seeds := PackedVector3Array([Vector3(-5.0, 0.0, 0.0), Vector3(0.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0)])
	var plan := {
		"L": 16.0,
		"seeds": seeds,
		"sizes": [0.34, 0.33, 0.33],
		"breaks": [
			{"at": Vector3(-2.6, 0.0, 0.0), "n": Vector3(0.96, 0.0, 0.28).normalized(), "side": Vector3(-0.28, 0.0, 0.96).normalized(), "zk": 0.0, "k": 0.15, "waves": [[Vector3(0.1, 0.4, 0.6), 0.3, 0.12]]},
			{"at": Vector3(2.6, 0.0, 0.0), "n": Vector3(0.95, 0.0, -0.31).normalized(), "side": Vector3(0.31, 0.0, 0.95).normalized(), "zk": 0.0, "k": -0.15, "waves": [[Vector3(0.1, -0.5, 0.5), 1.1, 0.12]]},
		],
		"bite": {},
		"chips": {},
		"n_main": 3,
		"n_frag": 0,
		"bite_break": 0,
		"scorch": [],
		"authored": authored,
		"breakup": true,
	}
	var job := {
		"seeds": seeds,
		"surfs": surfs,
		"cause": "cut",
		"organic": cap_kind == DEATH.CAP_FLESH,
		"faction": faction,
		"L": 16.0,
		"cap_kind": cap_kind,
		"plan": plan,
		"authored": authored,
		"ragged": true,
		"warp": [],
		"sites": false,
		"seam_tell": faction == "sunward",
	}
	if faction == "sunward":
		job["wreck_skin"] = 0.2
		# Make density beat the default trim scale even with the box's six-face UV atlas.
		job["cut_texel_maps"] = Vector2(4096.0, 128.0)
		job["sites"] = true
		job["sp"] = skin_arrays[Mesh.ARRAY_VERTEX]
		job["sn"] = skin_arrays[Mesh.ARRAY_NORMAL]
	return job


func _run_cut_job(job: Dictionary, abort: DEATH.CutAbort) -> Array:
	var work := DEATH.CutWork.new()
	work.inputs = job
	work.skip_lods()
	DEATH._run_cut(work, abort, true)
	return work.pieces


func _drain_helpers() -> int:
	var count := 0
	var ids: Variant = DEATH.take_cut_helper_ids()
	if ids is Array:
		for tid in ids:
			WorkerThreadPool.wait_for_task_completion(int(tid))
			count += 1
	return count


func _test_parallel_cut_batches(n_threads: int) -> void:
	DEATH._init_dirs()
	var specs := [
		["sunward", DEATH.CAP_METAL, true],
		["sunward", DEATH.CAP_METAL, true],
		["glasswrights", DEATH.CAP_GLASS, true],
		["chorus", DEATH.CAP_FLESH, true],
		["hullbreakers", DEATH.CAP_METAL, false],
	]
	var serial_counts: Array[Array] = []
	DEATH.cut_serial = false

	# Start two Sunward jobs together before any serial warmup of the new cut path.
	# Keep glass, flesh and legacy metal in the wave to exercise the other seal routes.
	var total_helpers := 0
	for wave in 3:
		var outputs := []
		outputs.resize(specs.size())
		var abort := DEATH.CutAbort.new()
		var tids: Array[int] = []
		var ready_sem := Semaphore.new()
		var go_sem := Semaphore.new()
		var cold_workers := mini(n_threads, 2) if wave == 0 else 0
		for i in specs.size():
			var idx := i
			var spec: Array = specs[idx]
			var job := _make_cut_job(spec[0], spec[1], spec[2])
			tids.append(WorkerThreadPool.add_task(func() -> void:
				if idx < cold_workers:
					ready_sem.post()
					go_sem.wait()
				outputs[idx] = _run_cut_job(job, abort)
			, idx < cold_workers, "issue 3499 parallel cut"))
		var parked := cold_workers == 0 or _await_parked(ready_sem, go_sem, cold_workers, "cold Sunward cut")
		for tid in tids:
			WorkerThreadPool.wait_for_task_completion(tid)
		total_helpers += _drain_helpers()
		if not parked:
			return
		if wave == 0:
			DEATH.cut_serial = true
			for spec in specs:
				var pieces := _run_cut_job(_make_cut_job(spec[0], spec[1], spec[2]), abort)
				_check(pieces.size() == 3, "serial cut %s produced 3 pieces" % spec[0])
				var row: Array = []
				for pc: Dictionary in pieces:
					row.append([int(pc["n"]), pc.has("cap"), pc.get("cut_uv_scale", 0.0), pc.get("sec_sites", PackedVector3Array()), pc.get("tell_edges", PackedVector3Array())])
				serial_counts.append(row)
			DEATH.cut_serial = false
		for i in specs.size():
			var pieces: Array = outputs[i]
			_check(pieces.size() == 3, "parallel cut %s produced 3 pieces" % specs[i][0])
			var expected: Array = serial_counts[i]
			for p in mini(pieces.size(), expected.size()):
				var pc: Dictionary = pieces[p]
				_check(int(pc["n"]) == int(expected[p][0]), "parallel %s piece %d vertex count matches serial" % [specs[i][0], p])
				_check(pc.has("cap") == bool(expected[p][1]), "parallel %s piece %d cap presence matches serial" % [specs[i][0], p])
				if specs[i][0] == "sunward":
					var scale := float(pc.get("cut_uv_scale", 0.0))
					var sites: PackedVector3Array = pc.get("sec_sites", PackedVector3Array())
					_check(scale > DEATH._section_texel_scale(16.0) and is_equal_approx(scale, float(expected[p][2])), "parallel Sunward texel scale uses hull density and matches serial")
					_check(not sites.is_empty() and sites == expected[p][3], "parallel Sunward sites match serial")
					if p == 0:
						var tell_edges: PackedVector3Array = pc.get("tell_edges", PackedVector3Array())
						_check(not pc.has("tell_mesh"), "parallel Sunward _trace_tell never allocates ArrayMesh on worker threads")
						_check(not tell_edges.is_empty() and tell_edges == expected[p][4], "parallel Sunward tell_edges match serial")
	if DEATH.cut_lanes(3) > 0:
		_check(total_helpers > 0, "parallel death cuts actually spawned helper worker lanes")
	print("WORKER_RACE_3499 parallel_batches ok helpers=%d" % total_helpers)


func _run() -> void:
	var n_threads := _pool_threads()
	_test_static_worker_audit()
	_test_cold_faction_look(n_threads)
	_test_cold_sectionfit_race(FileAccess.get_file_as_string(SECTION_SOURCE), n_threads)
	_test_parallel_cut_batches(n_threads)

	OS.remove_logger(sink)
	sink.lock.lock()
	var errs := sink.errors.duplicate()
	sink.lock.unlock()
	for e in errs:
		_check(false, "Godot engine error logged: " + e)

	if failures == 0:
		print("PASS death_cut_worker_race_3499_check")
		quit(0)
	else:
		printerr("FAIL death_cut_worker_race_3499_check (%d)" % failures)
		quit(1)
