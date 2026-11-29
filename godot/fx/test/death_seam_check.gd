extends SceneTree
const CRAFT_GLB = preload("res://tools/ci/craft_glb.gd")
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 600 (RULEBOOK 5.17, R226; RULEBOOK 6.5, R186 "blown apart, never sliced"): kill A16 (C19_51) and count two things.
# Both must be zero:
#   machines split: a gun, turret, casemate, launcher, engine, thruster, claw or sensor mast whose triangles land on more
#     than one piece (each machine's box comes from the export, voidsworn_destruct.machines; a turret's turning mesh
#     counts with the machine round its pivot);
#   insides outside: an inside triangle (deck, bulkhead, room, liner) on a main piece with a corner outside that piece's
#     own hull plating (and the bite and chips torn from it), so no slab sticks out past the broken hull. A corner is inside
#     when rays up and down, or to port and starboard, meet the plating, or the plating is within TOL_FRAC of it; an inside
#     corner already outside the whole ship's plating before the break (by more than 0.003 of the length) is a build sheet
#     matter: it is skipped, and its triangles are counted apart.
# It also prints the cut's worker time and the main-thread time to build the pieces (R118), and (issue 616) the kill
# frame's time in fx.death and each later frame's share of the power-down it hands on; the power-down must finish within
# 30 frames with every hull surface given its material. The times are printed, not checked: CI machines vary.
# CI passes "-- --a16-fixture [path]" to require the A16 fixture and its sibling record. A PC ship check can still pass
# a GLB path after "--", else use the installed res://assets/ships/C19_51/C19_51.glb, else the unpainted export
# kept as a fixture (fx/test/fixtures/C19_51_unbaked.glb.gz: tools/recipe/export7.py unbaked=1 on the A16 build, gzipped;
# regenerate it when A16's sheet changes, by the steps in tools/recipe/sheet_fixture_hash.py). Staleness guard (opus_check_608
# note 3, issue 532): the fixture's record C19_51_unbaked.sheet.txt holds the sha256 of the files that make A16's geometry,
# their list, a canonical extract of the c_boss data and the exact gzip hash. Both fresh-bake and committed paths check
# these before testing the current game's seams. A different hull cannot stand in for A16.
const FX := preload("res://fx/fx.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"
const INSTALLED := "res://assets/ships/C19_51/C19_51.glb"
const RULE_TABLES := "res://rules/data/tables.json"
const TOL_FRAC := 0.012   # of the length: one split step of the cut (fx_death.gd REFINE_EPS); a torn inside edge beside its plating
var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_seam_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)


# The hull plating (the <code>_hull surface) of one main piece and of the fragments; of all the pieces for pi = -1.
func _skin_faces(pieces: Array, pi: int, n_main: int) -> PackedVector3Array:
	var faces := PackedVector3Array()
	for pj in pieces.size():
		if pi >= 0 and pj != pi and pj < n_main: continue
		for sd in pieces[pj]["surfs"]:
			if not bool(sd.get("skin", false)): continue
			var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			for i in sd["arrays"][Mesh.ARRAY_INDEX]: faces.append(v[i])
	return faces


# A point is inside a skin when rays both up and down, or both to port and starboard, meet it, or when the skin is within
# tol of it along an axis (a torn inside edge beside the torn plating); the point may also move by tol along any axis first
# (a torn inside edge may stand a tooth proud of the torn plating). tol 0 is the plain test.
func _enclosed(tm: TriangleMesh, c: Vector3, tol: float) -> bool:
	if tol > 0.0:
		for d in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
			var hit: Dictionary = tm.intersect_ray(c, d)
			if not hit.is_empty() and (hit["position"] as Vector3).distance_to(c) <= tol: return true
	for off in [Vector3.ZERO, Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
		var q: Vector3 = c + off * tol
		if not tm.intersect_ray(q, Vector3.UP).is_empty() and not tm.intersect_ray(q, Vector3.DOWN).is_empty(): return true
		if not tm.intersect_ray(q, Vector3.FORWARD).is_empty() and not tm.intersect_ray(q, Vector3.BACK).is_empty(): return true
	return false


# The same c_boss fields read by tools/recipe/sheet_fixture_hash.py. Read the live tables, not the record being verified.
func _live_a16_extract() -> Dictionary:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(RULE_TABLES))
	var tables: Variant = doc.get("tables") if doc is Dictionary else null
	var hulls: Variant = tables.get("HULLS") if tables is Dictionary else null
	var ship: Variant = hulls.get("c_boss") if hulls is Dictionary else null
	if not ship is Dictionary: return {}
	var cls: Variant = ship.get("cls")
	var fac: Variant = ship.get("fac")
	var hangar: Variant = ship.get("hangar", 0)
	var weapons: Variant = ship.get("w")
	if not (cls is String and fac is String and (hangar is int or hangar is float) and weapons is Array): return {}
	return {"cls": cls, "fac": fac, "hangar": hangar, "weapons": weapons}


# The fixture was exported from the A16 sheet as it stood. Check the live hull extract, the recorded input hash
# (repository paths, line endings as LF) and the compressed bytes as separate proofs.
func _fixture_fresh(path: String) -> bool:
	var before := failures
	var record := path.trim_suffix(".glb.gz") + ".sheet.txt"
	var rec := FileAccess.get_file_as_string(record).split("\n", false)
	if rec.size() < 4 or not rec[0].begins_with("sha256 ") or not rec[-1].begins_with("# fixture sha256 "):
		check(false, "the fixture record %s is missing or unreadable" % record)
		return false
	check(FileAccess.get_sha256(path) == rec[-1].strip_edges().trim_prefix("# fixture sha256 "), "the compressed A16 must match its fixture record: " + path)
	var repo := ProjectSettings.globalize_path("res://").path_join("..")
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var i := 1
	while i < rec.size() and not rec[i].begins_with("#"):
		var f := repo.path_join(rec[i].strip_edges())
		check(FileAccess.file_exists(f), "the fixture record names a file that is not there: " + rec[i])
		ctx.update(FileAccess.get_file_as_string(f).replace("\r\n", "\n").to_utf8_buffer())
		i += 1
	# The canonical JSON line is part of the byte hash. Also compare its decoded values to the live hull, including slot order.
	if i != rec.size() - 3 or not rec[i].begins_with("# data.js entry c_boss:"):
		check(false, "the fixture record has no c_boss extract after its file list")
		return false
	var extract := rec[i + 1].strip_edges()
	var live_extract := _live_a16_extract()
	check(not live_extract.is_empty() and JSON.parse_string(extract) == live_extract,
		"the fixture's c_boss extract does not match the live rules tables (regenerate it with tools/recipe/sheet_fixture_hash.py)")
	ctx.update((extract + "\n").to_utf8_buffer())
	var got := ctx.finish().hex_encode()
	var want := rec[0].substr(7).strip_edges()
	check(got == want, "the C19_51 fixture is stale: A16's sheet files changed since it was exported (regenerate it by the steps in tools/recipe/sheet_fixture_hash.py)")
	print("DEATH_SEAM fixture record ", "fresh" if failures == before else "STALE")
	return failures == before


# The data.js id a written ship was exported for (export7 writes it in the asset extras), read from the GLB's JSON chunk.
func _game_ship(path: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".gz"): bytes = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if bytes.size() < 20 or bytes.slice(0, 4).get_string_from_ascii() != "glTF": return ""
	var doc = JSON.parse_string(bytes.slice(20, 20 + bytes.decode_u32(12)).get_string_from_utf8())
	if not doc is Dictionary: return ""
	var ex = doc.get("asset", {}).get("extras", {})
	return str(ex.get("game_ship", "")) if ex is Dictionary else ""


func _load_ship(path: String) -> Node3D:
	var bytes := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".gz"): bytes = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if bytes.is_empty() or doc.append_from_buffer(bytes, path.replace("\\", "/").get_base_dir(), state) != OK: return null
	print("DEATH_SEAM ship ", path)
	return doc.generate_scene(state)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var explicit_fixture := not args.is_empty() and args[0] == "--a16-fixture"
	if explicit_fixture: args.remove_at(0)
	var path: String = args[0] if not args.is_empty() else (FIXTURE if explicit_fixture or not FileAccess.file_exists(INSTALLED) else INSTALLED)
	path = path.replace("\\", "/")
	var is_fixture := explicit_fixture or path.get_file() == FIXTURE.get_file()
	if is_fixture and (not path.ends_with(".glb.gz") or not _fixture_fresh(path)):
		printerr("DEATH_SEAM stale, invalid or unverified A16 fixture: ", path)
		quit(1)
		return
	if not is_fixture and not args.is_empty() and CRAFT_GLB.is_craft(path):
		print("DEATH_SEAM skipped: %s is a strike craft (cls Squadron): no seams, its death is a hidden spark (fx_death.gd _wing_death)" % args[0])
		print("DEATH_SEAM failures=0")
		quit(0)
		return
	var world := Node3D.new()
	root.add_child(world)
	var gs := _game_ship(path)
	if is_fixture and gs != "c_boss":
		printerr("DEATH_SEAM fixture is not A16 (expected c_boss, found '%s')" % gs)
		quit(1)
		return
	var ship := _load_ship(path)
	check(ship != null, "A16 loads")
	if ship == null:
		quit(1)
		return
	# Issue 1309: rooted the way the game roots it (tools/ci/world_root.gd), at world size
	var holder := ROOT.hold(world, ship)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": null, "shake": 0.0})
	# Issue 1422 (Nov 29): a written ship dies as its own class and faction, as the game kills it: its data.js id from the
	# export (asset extras game_ship) and that hull's fac and cls in the rules tables. Every glb used to die as a corsair
	# Battle-barge, a capital three-piece breakup a frigate never gets in a battle (fx_ship.gd death_big, fx_death.gd
	# _breakup_joints): with one authored joint in the breakup window the check added a plain joint of its own and failed
	# E13 and S9O on a cut the game never makes. The A16 fixture, and a glb whose id the tables do not know, keep the
	# Battle-barge.
	var info := {"faction": "corsair", "cls": "Battle-barge", "size": 1.22}
	var hulls: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string(RULE_TABLES)) as Dictionary).get("tables", {}).get("HULLS", {})
	if hulls.has(gs):
		info = {"faction": str(hulls[gs]["fac"]), "cls": str(hulls[gs]["cls"]), "size": 1.22}
	print("DEATH_SEAM dies as %s %s (%s)" % [info["faction"], info["cls"], gs if gs != "" else "no data.js id"])
	fx.add_ship("a16", holder, info)
	var s = fx.ship("a16")
	check(ROOT.at_game_size(s, ROOT.held_length(s.root)), ROOT.size_note(s, ROOT.held_length(s.root)))
	check(s.hull.authored, "A16's seams reach the hull reader")
	check(not s.hull.machines.is_empty(), "A16's export names its machines (voidsworn_destruct.machines)")
	# the staggered cut finishes before the death, as in a battle; then the kill and the break
	var t_wait := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_wait < 120000:
		fx.step(1.0 / 60.0)
		await process_frame
		var j: Dictionary = s.get_meta("cut_job", {})
		if j.get("built", false): break
	var job: Dictionary = s.get_meta("cut_job", {})
	check(job.get("built", false), "the cut finished and its pieces were built")
	var prof: Dictionary = fx.prof_take()
	# Issue 616 (R118): the kill frame's main-thread time in fx.death (wall clock round the call, so a profile key booked
	# twice cannot skew it), then each following frame's share of the death's spread work (prof "power_down").
	var t_kill := Time.get_ticks_usec()
	fx.death("a16", "big")
	var kill_ms := float(Time.get_ticks_usec() - t_kill) / 1000.0
	var spread: Array = []
	var done_at := 0 if not s.has_meta("death_power_queue") else -1
	var prof2: Dictionary = fx.prof_take()
	for i in 240:
		fx.step(1.0 / 60.0)
		var pf: Dictionary = fx.prof_take()
		for k in pf: prof2[k] = int(prof2.get(k, 0)) + int(pf[k])
		if i < 12: spread.append(float(pf.get("power_down", 0)) / 1000.0)
		if done_at < 0 and not s.has_meta("death_power_queue"): done_at = i + 1
		await process_frame
	# every hull surface was handed its power-down material (the live ones dark, the authored insides a dark copy)
	var n_surf := 0
	var n_set := 0
	for mm in s.meshes:
		var mi := mm as MeshInstance3D
		if not is_instance_valid(mi) or mi.mesh == null: continue
		for si in mi.mesh.get_surface_count():
			n_surf += 1
			if mi.get_surface_override_material(si) != null: n_set += 1
	print("DEATH_SEAM kill_frame death_ms=%.1f power_down_frames_after=%d power_down_ms_per_frame=%s surfaces=%d powered=%d" % [kill_ms, done_at, str(spread.map(func(x: float) -> String: return "%.1f" % x)), n_surf, n_set])
	check(done_at >= 0 and done_at <= 30, "the power-down finished within 30 frames of the kill (took %d)" % done_at)
	check(n_set == n_surf, "every hull surface has its power-down material: %d of %d" % [n_set, n_surf])
	check(s.has_meta("death_hidden"), "A16 broke up")
	var pieces: Array = job.get("out", []) if job.get("out") != null else []
	var plan: Dictionary = job.get("plan", {})
	var n_main: int = int(plan.get("n_main", pieces.size()))
	var L: float = s.hull.L
	# 1. machines split across pieces
	var boxes: Array = []
	for m in s.hull.machines: boxes.append((m["box"] as AABB).grow(L * 0.001))
	var sets: Array = []
	for m in boxes: sets.append({})
	var tur_sets := {}
	for pi in pieces.size():
		for sd in pieces[pi]["surfs"]:
			# the plating and the insides may tear (RULEBOOK 5.17); machines are on the parts surfaces and turret nodes
			if bool(sd.get("interior", false)) or bool(sd.get("skin", false)): continue
			var tk := int(sd.get("tur", -1))
			if tk >= 0:
				tur_sets[tk] = tur_sets.get(tk, {})
				tur_sets[tk][pi] = true
				continue
			var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = sd["arrays"][Mesh.ARRAY_INDEX]
			for t in range(0, idx.size() - 2, 3):
				var a := v[idx[t]]
				var b := v[idx[t + 1]]
				var c := v[idx[t + 2]]
				var cen := (a + b + c) / 3.0
				var best := -1
				var bd := INF
				for k in boxes.size():
					var bb: AABB = boxes[k]
					if not (bb.has_point(a) and bb.has_point(b) and bb.has_point(c)): continue
					var d := (cen - bb.get_center()).abs() / (bb.size * 0.5).max(Vector3.ONE * 1e-6)
					var dn := maxf(d.x, maxf(d.y, d.z))
					if dn < bd:
						bd = dn
						best = k
				if best >= 0: sets[best][pi] = true
	for tk in tur_sets:
		var pivot: Vector3 = (s.hull.turrets[tk]["xf"] as Transform3D).origin
		var home := -1
		for k in boxes.size():
			if (boxes[k] as AABB).has_point(pivot): home = k
		if home >= 0: sets[home].merge(tur_sets[tk])
		elif tur_sets[tk].size() > 1: sets.append(tur_sets[tk])
	var split := 0
	var names: Array = []
	for k in sets.size():
		if sets[k].size() > 1:
			split += 1
			names.append(s.hull.machines[k]["name"] if k < s.hull.machines.size() else "turret")
	# 2. inside triangles outside their own piece's hull. A piece's hull is its own outer skin plus the bite and chips torn
	# off the breaks (thrown debris: a deck under the hole a chip left is open to view, not sticking out past the break).
	# Insides already outside the whole ship before it breaks are a build sheet matter, counted apart, not a death fault.
	var tol := L * TOL_FRAC
	var whole := TriangleMesh.new()
	whole.create_from_faces(_skin_faces(pieces, -1, n_main))
	var inside_total := 0
	var outside := 0
	var outside_whole := 0
	var frag_inside := 0
	var fit_outside := 0
	var fitted := 0
	var kit_pieces := 0
	for pi in pieces.size():
		var pc: Dictionary = pieces[pi]
		if pi >= n_main:
			for sd in pc["surfs"]:
				if bool(sd.get("interior", false)): frag_inside += (sd["arrays"][Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
			continue
		var faces := _skin_faces(pieces, pi, n_main)
		var tm := TriangleMesh.new()
		if faces.size() >= 3: tm.create_from_faces(faces)
		if pc.has("cap"):
			var cap: Array = pc["cap"]
			var verts: PackedVector3Array = cap[Mesh.ARRAY_VERTEX]
			var colors: PackedColorArray = cap[Mesh.ARRAY_COLOR]
			var roles := {}
			for i in verts.size():
				var role := colors[i].r
				if role < DEATH.CAP_RIB.r or role > DEATH.CAP_WALL.r: continue
				roles[role] = true
				fitted += 1
				if not _enclosed(whole, verts[i], tol): fit_outside += 1
			if roles.has(DEATH.CAP_WALL.r) and roles.has(DEATH.CAP_DECK.r) and roles.has(DEATH.CAP_RIB.r):
				kit_pieces += 1
		for sd in pc["surfs"]:
			if not bool(sd.get("interior", false)): continue
			var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = sd["arrays"][Mesh.ARRAY_INDEX]
			for t in range(0, idx.size() - 2, 3):
				inside_total += 1
				# every corner: a slab that goes whole to the piece its middle lies in sticks out by its far corners
				var bad := false
				var sheet := false
				for q in [v[idx[t]], v[idx[t + 1]], v[idx[t + 2]]]:
					if not _enclosed(whole, q, L * 0.003):
						sheet = true
					elif faces.size() < 3 or not _enclosed(tm, q, tol):
						bad = true
				if bad: outside += 1
				if sheet: outside_whole += 1
	var cut_ms := float(job.get("cut_usec", -1)) / 1000.0
	print("DEATH_SEAM machines=%d machines_split=%d %s" % [sets.size(), split, str(names)])
	print("DEATH_SEAM inside_triangles=%d inside_outside_hull=%d fragment_inside_triangles=%d pieces=%d main=%d (outside the whole ship before the break, a sheet matter: %d)" % [inside_total, outside, frag_inside, pieces.size(), n_main, outside_whole])
	print("DEATH_SEAM fitted_vertices=%d fitted_outside=%d pieces_with_bulkhead_decks_ribs=%d" % [fitted, fit_outside, kit_pieces])
	print("DEATH_SEAM cut_worker_ms=%.1f main_thread_ms piece_build=%.1f (most in one frame %.1f; headless also builds the geometry here, a game window builds it on the worker) death=%.1f break_up=%.1f" % [cut_ms,
		float(prof.get("piece_meshes", 0)) / 1000.0, float(job.get("build_max_usec", 0)) / 1000.0, float(prof2.get("death", 0)) / 1000.0, float(prof2.get("break_up", 0)) / 1000.0])
	check(split == 0, "machines split across pieces: %d %s" % [split, str(names)])
	check(outside == 0, "inside triangles outside their own piece's hull: %d" % outside)
	check(inside_total > 0, "the pieces carry inside triangles")
	check(fit_outside == 0, "generated kit interiors beyond the hull envelope: %d" % fit_outside)
	if args.is_empty() or args[0].get_file().begins_with("C19_51"):
		check(n_main > 0 and kit_pieces == n_main, "every A16 main piece carries a bulkhead, deck and rib (%d of %d)" % [kit_pieces, n_main])
	fx.remove_ship("a16")
	world.queue_free()
	print("DEATH_SEAM failures=%d" % failures)
	quit(1 if failures else 0)
