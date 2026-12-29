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
const BREACH := preload("res://fx/fx_breach.gd")
const HULL := preload("res://fx/fx_hull.gd")
const LABELS := preload("res://fx/fx_destruct_labels.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590
const FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"
const V2_FIXTURE := "res://fx/test/fixtures/destruct_v2_fixture.glb.gz"  # destruct_v2_selftest.py --godot-fixture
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
func _skin_faces(pieces: Array, pi: int, n_main: int, include_joints := false) -> PackedVector3Array:
	var faces := PackedVector3Array()
	for pj in pieces.size():
		if pi >= 0 and pj != pi and pj < n_main: continue
		for sd in pieces[pj]["surfs"]:
			if not bool(sd.get("skin", false)) and not (include_joints and sd.has("joint_face")): continue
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
	# R590: the record keeps the asset stem, as tools/recipe/gamedata.py ship_attr(..., "fac") gives it to the build.
	return {"cls": cls, "fac": FactionIds.stem(fac), "hangar": hangar, "weapons": weapons}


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
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := path.replace("\\", "/")
	if path.ends_with(".gz"):
		var bytes := FileAccess.get_file_as_bytes(source).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
		if bytes.is_empty() or doc.append_from_buffer(bytes, source.get_base_dir(), state) != OK: return null
	elif doc.append_from_file(source, state) != OK:
		return null
	print("DEATH_SEAM ship ", path)
	return doc.generate_scene(state)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--destruct-v2-timing":
		if args.size() != 3 or args[2] not in ["1", "3"]:
			printerr("DEATH_SEAM timing needs --destruct-v2-timing D21_23.glb <1 or 3>, with --max-fps 60")
			quit(1)
			return
		await _label_timing(args[1], int(args[2]))
		print("DEATH_SEAM v2 timing failures=%d" % failures)
		quit(1 if failures else 0)
		return
	var v2_only := not args.is_empty() and args[0] == "--destruct-v2"
	if v2_only or args.is_empty() or args[0] == "--a16-fixture":
		await _label_battle(false)
		await _label_battle(true)
		if v2_only:
			print("DEATH_SEAM v2 failures=%d" % failures)
			quit(1 if failures else 0)
			return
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
	HULL.separate_imported_rooms(ship)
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
	var info := {"faction": "hullbreakers", "cls": "Battle-barge", "size": 1.22}
	var hulls: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string(RULE_TABLES)) as Dictionary).get("tables", {}).get("HULLS", {})
	if hulls.has(gs):
		info = {"faction": str(hulls[gs]["fac"]), "cls": str(hulls[gs]["cls"]), "size": 1.22}
	print("DEATH_SEAM dies as %s %s (%s)" % [info["faction"], info["cls"], gs if gs != "" else "no data.js id"])
	fx.add_ship("a16", holder, info)
	var s = fx.ship("a16")
	check(ROOT.at_game_size(s, ROOT.held_length(s.root)), ROOT.size_note(s, ROOT.held_length(s.root)))
	check(s.hull.authored, "A16's seams reach the hull reader")
	check(not s.hull.machines.is_empty(), "A16's export names its machines (voidsworn_destruct.machines)")
	# Only the runtime-cut path precomputes at arrival. Labelled hulls routed through
	# _split_labels start their split at the kill so the job reads surviving faces after wounds.
	# Open-bay v2 hulls (H7_23, H8_23, V17_37, V18_51) route through _cut (issues 4103, 4382).
	var labelled: bool = DEATH._uses_label_split(s)
	var job: Dictionary = {}
	if not labelled:
		var t_wait := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t_wait < 120000:
			fx.step(1.0 / 60.0)
			await process_frame
			var j: Dictionary = s.get_meta("cut_job", {})
			if j.get("built", false): break
		job = s.get_meta("cut_job", {})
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
	# Issue 3155 d2r4: a labelled hull starts its split at the kill, on a worker, and breaks up when it is done. The 240
	# frames above are a frame count, not a time, so a dense hull (V17_37 at 1.3 to 1.5 s of split work) raced the check
	# on a fast runner. Wait for the split like the legacy path waits for its cut (up to 120 s) and report how long.
	if labelled and not s.has_meta("death_hidden"):
		var t_split := Time.get_ticks_msec()
		while not s.has_meta("death_hidden") and Time.get_ticks_msec() - t_split < 120000:
			fx.step(1.0 / 60.0)
			await process_frame
		print("DEATH_SEAM labelled split finished %d ms after the 240 frames" % (Time.get_ticks_msec() - t_split))
	check(s.has_meta("death_hidden"), "A16 broke up")
	if labelled:
		job = s.get_meta("cut_job", {})
		check(s.get_meta("death_split_route", "") == "labels", "the Stage 7 v2 export broke up by its authored labels")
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
	var open_pieces := 0
	var flesh_faces := 0
	var flesh_outside := 0
	var flesh_fit := DEATH.FleshCapFit.new(whole, L)
	for pi in pieces.size():
		var pc: Dictionary = pieces[pi]
		if pc.has("cap") and pc.get("cap_kind") == DEATH.CAP_FLESH and pc.get("authored", false):
			var v: PackedVector3Array = pc["cap"][Mesh.ARRAY_VERTEX]
			for i in range(0, v.size(), 3):
				flesh_faces += 1
				if not flesh_fit.face_inside(v[i], v[i + 1], v[i + 2]): flesh_outside += 1
		if pi >= n_main:
			for sd in pc["surfs"]:
				if bool(sd.get("interior", false)): frag_inside += (sd["arrays"][Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
			continue
		var faces := _skin_faces(pieces, pi, n_main, labelled)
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
		var open_roles := {}
		for sd in pc["surfs"]:
			if not bool(sd.get("interior", false)): continue
			# Authored joint faces bound the opened piece, like a legacy cap.
			# Test the room triangles against them, not the boundary against itself.
			if sd.has("joint_face"): continue
			var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = sd["arrays"][Mesh.ARRAY_INDEX]
			# Kit 3 leaves the bay open. Count surviving authored faces, since
			# there is deliberately no fitted wall across this cut.
			if idx.size() >= 3 and bool(sd.get("kit_detail", false)):
				var mat: Material = sd["mat"]
				var source: Material = mat.get_meta("fx_hull_source", mat)
				open_roles[str(source.get_meta("interior_role", ""))] = true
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
		if open_roles.has("deck") and open_roles.has("frame") and open_roles.has("machinery"):
			open_pieces += 1
	var cut_ms := float(job.get("cut_usec", -1)) / 1000.0
	print("DEATH_SEAM machines=%d machines_split=%d %s" % [sets.size(), split, str(names)])
	print("DEATH_SEAM inside_triangles=%d inside_outside_hull=%d fragment_inside_triangles=%d pieces=%d main=%d (outside the whole ship before the break, a sheet matter: %d)" % [inside_total, outside, frag_inside, pieces.size(), n_main, outside_whole])
	var broken_surfaces := 0
	for pc in pieces:
		broken_surfaces += pc["surfs"].size()
	print("DEATH_SEAM draw surfaces intact=%d broken=%d" % [n_surf, broken_surfaces])
	print("DEATH_SEAM fitted_vertices=%d fitted_outside=%d pieces_with_bulkhead_decks_ribs=%d" % [fitted, fit_outside, kit_pieces])
	print("DEATH_SEAM flesh_cap_triangles=%d flesh_cap_outside=%d" % [flesh_faces, flesh_outside])
	print("DEATH_SEAM cut_worker_ms=%.1f main_thread_ms piece_build=%.1f (most in one frame %.1f; headless also builds the geometry here, a game window builds it on the worker) death=%.1f break_up=%.1f" % [cut_ms,
		float(prof.get("piece_meshes", 0)) / 1000.0, float(job.get("build_max_usec", 0)) / 1000.0, float(prof2.get("death", 0)) / 1000.0, float(prof2.get("break_up", 0)) / 1000.0])
	check(split == 0, "machines split across pieces: %d %s" % [split, str(names)])
	check(outside == 0, "inside triangles outside their own piece's hull: %d" % outside)
	check(inside_total > 0, "the pieces carry inside triangles")
	check(fit_outside == 0, "generated kit interiors beyond the hull envelope: %d" % fit_outside)
	check(flesh_outside == 0, "Chorus cap triangles beyond the skin: %d" % flesh_outside)
	if gs in ["b_razor", "b_brood"] and not labelled:
		check(flesh_faces > 0, "the Chorus breakup has cap triangles to check")
	if args.is_empty() or args[0].get_file().begins_with("C19_51"):
		if is_fixture:
			check(s.hull.wreck_skin_ratio > 0.0, "the A16 fixture exports its open bay skin thickness")
			check(outside_whole == 0, "A16 room triangles outside the intact hull: %d" % outside_whole)
		if s.hull.wreck_skin_ratio > 0.0:
			print("DEATH_SEAM authored_bays=%d main=%d" % [open_pieces, n_main])
			check(n_main > 0 and open_pieces == n_main, "every open A16 piece carries a deck, frame and machinery (%d of %d)" % [open_pieces, n_main])
		else:
			check(n_main > 0 and kit_pieces == n_main, "every A16 main piece carries a bulkhead, deck and rib (%d of %d)" % [kit_pieces, n_main])
	fx.remove_ship("a16")
	world.queue_free()
	print("DEATH_SEAM failures=%d" % failures)
	quit(1 if failures else 0)


func _label_ship(fx, world: Node3D, id: String, at: Vector3, none_open := false, cls := "Cruiser", faction := "eclipse"):
	var scene := _load_ship(V2_FIXTURE)
	if scene == null:
		return null
	HULL.separate_imported_rooms(scene)
	if none_open:
		for node in [scene] + scene.find_children("*", "Node3D", true, false):
			var ex: Dictionary = node.get_meta("extras", {})
			if ex.has("voidsworn_destruct"):
				ex["voidsworn_destruct"]["v2"]["legal"] = [[]]
	var holder := ROOT.hold(world, scene, 20.0)
	holder.position = at
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "cut_on_arrival": false})
	return fx.ship(id)


func _v1_ship(fx, world: Node3D) -> void:
	var holder := Node3D.new()
	world.add_child(holder)
	holder.position.z = 40
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 5)
	box.subdivide_width = 19
	mi.mesh = box
	holder.add_child(mi)
	holder.set_meta("voidsworn_destruct", {"version": 1, "seams": [
		{"p": [-4, 0, 0], "n": [1, 0, 0]}, {"p": [4, 0, 0], "n": [1, 0, 0]}]})
	fx.add_ship("legacy", holder, {"faction": "hullbreakers", "cls": "Cruiser", "size": 1.0, "cut_on_arrival": false})


func _label_battle(soft: bool) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low" if soft else "high", "camera": null, "shake": 0.0, "reduce_flashing": soft})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	# Exercise both moving vents on a faction that actually vents. The other label
	# ship stays Eclipse, whose shared smoke amount is zero.
	var wounded = _label_ship(fx, world, "wounded", Vector3.ZERO, false, "Destroyer" if soft else "Cruiser", "hullbreakers")
	var other = _label_ship(fx, world, "other", Vector3(0, 0, -40), soft)
	_v1_ship(fx, world)
	check(wounded != null and other != null, "v2 stage 7 fixture imports")
	if wounded == null or other == null:
		world.queue_free()
		return
	var v: Dictionary = wounded.hull.destruct_v2
	check(not v.is_empty(), "nested v2 payload reaches the hull reader")
	if v.is_empty():
		world.queue_free()
		return
	check(LABELS.group(v, []) == [[0, 1, 2, 3]], "closed joints share one body")
	check(LABELS.group(v, [0]) == [[2, 3], [0, 1]], "opening the forward joint keeps the aft pair whole")
	check(LABELS.group(v, [1]) == [[3], [0, 1, 2]], "opening the aft joint keeps the bow whole")
	check(LABELS.group(v, [0, 1]) == [[3], [2], [0, 1]], "both legal joints produce three pieces, sliver stays attached")
	check(wounded.meshes.all(func(mi: Node3D) -> bool: return not str(mi.name).begins_with("joint_")),
		"hidden joint faces are excluded from the live hull")
	var joint: Dictionary = wounded.hull.seams[1 if soft else 0]
	var seam: Vector3 = joint["at"]
	seam.z += wounded.hull.W * 0.25   # probe plating, clear of the fixture's centreline turrets
	seam.x = DEATH._break_x(joint, seam.z)
	var hit: Dictionary = wounded.hull.ray(seam + Vector3.UP * 30.0, Vector3.DOWN)
	check(not hit.is_empty(), "wound probe lands on the skin across the forward joint")
	if hit.is_empty():
		world.queue_free()
		return
	var hole := BREACH.place_hole(wounded.hull, hit["p"], hit["n"], wounded.hull.L * 0.09, 1.0, wounded.faction)
	check(hole.has_cut() and not hole.thin_shear, "the probe opens a real Wounds V2 cut")
	var clean := _skin_snapshot(wounded, false)
	wounded._ents[1] = [hole]
	wounded._dmg_request(fx)
	if not soft:
		wounded.flush_damage(fx)
		v["legal"] = [[], [0], [1]]
		wounded.set_meta("breakup_force", "cookoff")
	wounded.set_meta("last_hit", [hit["p"], Vector3.DOWN, fx.now])
	var skin_frames := {}
	var inv: Transform3D = wounded.root.global_transform.affine_inverse()
	for mi: MeshInstance3D in wounded.meshes:
		skin_frames[mi] = inv * mi.global_transform
	var destruct: Node3D = wounded.hull.destruct_node
	var destruct_pose := destruct.global_transform
	var face_poses := {}
	for face: MeshInstance3D in wounded.hull.destruct_faces.values():
		face_poses[String(face.name)] = face.global_transform
	var kill_usec := Time.get_ticks_usec()
	var cause := "cut" if soft else "blast"
	fx.death("wounded", cause, {"weapon": "lance" if soft else "torp"})
	if not soft:
		check(wounded.get_meta("death_breakup", "") == "cookoff", "a two-piece v2 blast keeps the v1 cook-off picker")
	# Save where the tell put the tear before the deferred rebuild.
	var tell := DEATH._label_layout(fx, wounded, cause)
	fx.death("other", "big", {"weapon": "torp"})
	fx.death("legacy", "blast", {"weapon": "autocannon"})
	var kill_ms := float(Time.get_ticks_usec() - kill_usec) / 1000.0
	if soft:
		check(wounded.damage_pending() and not wounded.has_meta("cut_job"), "lethal cut waits for the wound rebuild")
		# Step the tell once before the first damage poll, due at +0.02 s.
		wounded.set_meta("death_velocity", Vector3(11, 0, -4))
		fx.step(1.0 / 60.0)
		var drifted := destruct.global_transform
		check(not drifted.basis.is_equal_approx(destruct_pose.basis)
			and not drifted.origin.is_equal_approx(destruct_pose.origin), "deferred hull has moved and rolled during the tell")
		for face: MeshInstance3D in wounded.hull.destruct_faces.values():
			check(not face.global_transform.is_equal_approx(face_poses[String(face.name)]), "hidden joint followed the moving hull")
		check(wounded.damage_pending(), "the rebuild is still pending after the rolling frame")
		wounded.flush_damage(fx)
		check(not wounded._dmg_death_out.is_empty(), "lethal rebuild handed off without replacing the drawn mesh")
		var deferred: Dictionary = wounded.get_meta("cut_job", {})
		check(deferred.get("seeds") == tell["seeds"], "deferred segment seeds stay in the tell's frozen death pose")
		var deferred_faces: Array = deferred.get("labels", {}).get("faces", [])
		check(deferred_faces.size() == 2, "the deferred split resolves both cached faces")
		for row in deferred_faces:
			var xf: Transform3D = row["xf"]
			check(xf.is_equal_approx(inv * (face_poses[row["joint_face"]] as Transform3D)),
				"deferred joint face keeps its frozen transform")
	var damaged := _skin_snapshot(wounded, true, skin_frames)
	check(clean != damaged, "the breach rebuild changed the skin triangles")
	var legacy = fx.ship("legacy")
	var until := Time.get_ticks_msec() + 15000
	var split_ms := {}
	while Time.get_ticks_msec() < until:
		fx.step(1.0 / 60.0)
		await process_frame
		for s in [wounded, other, legacy]:
			if not split_ms.has(s.id) and s.has_meta("death_split_route"):
				split_ms[s.id] = snappedf(float(Time.get_ticks_usec() - kill_usec) / 1000.0, 0.01)
		if split_ms.size() == 3:
			break
	check(wounded.get_meta("death_split_route", "") == "labels", "wounded lance kill takes the label split")
	check(other.get_meta("death_split_route", "") == "labels", "second v2 kill takes the label split")
	check(legacy.get_meta("death_split_route", "") == "cut", "v1 dies through the runtime cut in the same battle")
	var wjob: Dictionary = wounded.get_meta("cut_job", {})
	var ojob: Dictionary = other.get_meta("cut_job", {})
	var wp: Array = wjob.get("out", []) if wjob.get("out") is Array else []
	var op: Array = ojob.get("out", []) if ojob.get("out") is Array else []
	_label_seams(wp, [[3], [0, 1, 2]] if soft else [[2, 3], [0, 1]],
		["joint_1_s2_s3", "joint_1_s3_s2"] if soft else ["joint_0_s1_s2", "joint_0_s2_s1"])
	_label_seams(op, [[0, 1, 2, 3]] if soft else [[3], [2], [0, 1]],
		[] if soft else ["joint_0_s1_s2", "joint_0_s2_s1", "joint_1_s2_s3", "joint_1_s3_s2"])
	if wp.size() == 2:
		var carried := _triangle_keys(_skin_faces(wp, -1, wp.size()))
		check(carried == damaged, "label split keeps each surviving refined triangle, without filling the hole")
		var baked_faces := 0
		for face in v["joint_faces"]:
			if int(face["joint"]) == (1 if soft else 0):
				baked_faces += int(face["triangles"])
		var retained_faces := 0
		for pc in wp:
			for sd in pc["surfs"]:
				if sd.has("joint_face"):
					retained_faces += sd["arrays"][Mesh.ARRAY_INDEX].size() / 3
		check(retained_faces < baked_faces, "the opened joint strip does not cover the wound (%d/%d, hit %s, wound %s R %f cut %f)" %
			[retained_faces, baked_faces, hit["p"], hole.c, hole.R, hole.cut])
		check(wp[1 if soft else 0].get("rooms", []).any(func(room: Dictionary) -> bool: return room["role"] == "core")
			and wp[1].get("rooms", []).any(func(room: Dictionary) -> bool: return room["role"] == "magazine"),
			"core and magazine stay with their labelled segments")
		check(_reject_mixed_label(wjob), "a mixed label rejects the whole split for the legacy cut")
		var serial := DEATH._split_labels(wjob)
		check(serial.map(func(pc: Dictionary) -> PackedVector3Array: return pc["lip"]) ==
			wp.map(func(pc: Dictionary) -> PackedVector3Array: return pc["lip"]), "serial and worker splits keep the same surviving lips")
	await _check_label_gas_heat(fx, wp, wounded.id, not soft)
	print("DEATH_SEAM v2 overlap reduce_flashing=%s kill_calls_ms=%.2f wall_split_ms=%s routes=%s" % [soft, kill_ms, split_ms,
		[wounded.get_meta("death_split_route", ""), other.get_meta("death_split_route", ""), legacy.get_meta("death_split_route", "")]])
	for id in ["wounded", "other", "legacy"]:
		fx.remove_ship(id)
	world.queue_free()
	await process_frame


func _label_seams(pieces: Array, groups: Array, faces: Array) -> void:
	check(pieces.map(func(pc: Dictionary) -> Array: return pc.get("segments", [])) == groups, "wreck piece groups %s" % str(groups))
	var found: Array = []
	for pc in pieces:
		check(not pc.has("cap"), "labelled pieces have authored faces, never a procedural cap")
		var verts := PackedVector3Array()
		for sd in pc["surfs"]:
			if sd.has("joint_face"):
				found.append(sd["joint_face"])
				verts.append_array(sd["arrays"][Mesh.ARRAY_VERTEX])
		var lip: PackedVector3Array = pc.get("lip", PackedVector3Array())
		check(lip.is_empty() == verts.is_empty() and pc.get("edge") == lip,
			"an open v2 piece has edge and lip samples, a closed one does not")
		for v in lip:
			check(verts.has(v), "every lip sample comes from surviving joint geometry")
	found.sort()
	check(found == faces, "only the two sides of each open joint show (%s)" % str(found))


func _check_label_gas_heat(fx, pieces: Array, id: String, heat: bool) -> void:
	var wreck: Dictionary = {}
	for w in fx.dstate["wrecks"]:
		if w["id"] == id:
			wreck = w
			break
	check(not wreck.is_empty(), "wounded hull left a wreck to vent from")
	if wreck.is_empty(): return
	var sources := {}
	for i in 40:
		fx.step(1.0 / 60.0)
		for node: Node3D in wreck["nodes"]:
			for child: MeshInstance3D in DEATH._split_gas_cards(node):
				if child.get_meta("fx_picture_kind", "") != "split_gas" or not child.get_meta("pic_live", false): continue
				var pi: int = node.get_meta("piece_i")
				var cen: Vector3 = node.get_meta("piece_cen")
				var lip: PackedVector3Array = pieces[pi]["lip"]
				var site := cen + node.to_local(child.global_position)
				sources[pi] = Array(lip).any(func(p: Vector3) -> bool: return p.is_equal_approx(site))
		if sources.size() == 2: break
		await process_frame
	check(sources.size() == 2 and not sources.values().has(false), "both moving torn faces vent active, rim-rooted gas")
	if heat:
		var dry := fx.dstate["wrecks"].filter(func(w: Dictionary) -> bool: return w["id"] == "other") as Array
		check(dry.size() == 1 and dry[0]["nodes"].all(func(node: Node3D) -> bool: return DEATH._split_gas_cards(node).is_empty()),
			"the other moving labelled wreck stays dry (Eclipse)")
	if not heat: return
	var embers: Array = wreck["mats"]
	check(embers.size() == 2 and embers.all(func(m: ShaderMaterial) -> bool: return float(m.get_shader_parameter("heat")) > 0.0),
		"both labelled faces use the live v1 slag heat clock")
	for pc in pieces:
		check(not pc["scorch"].is_empty() and not pc.get("hull_mats", []).is_empty(), "labelled joint scorches its plating")
	var until: float = fx.now + DEATH._seam_cool(wreck) + 0.2
	while fx.now < until:
		fx.step(1.0 / 30.0)
	check(embers.all(func(m: ShaderMaterial) -> bool: return float(m.get_shader_parameter("heat")) == 0.0),
		"labelled face embers cool completely")


# Opt-in CPU timing, at 60 fps, using a Stage 7 v2 GLB. Import and hull analysis are outside the kill frame.
func _label_timing(path: String, count: int) -> void:
	var scene := _load_ship(path)
	check(scene != null, "timing needs a readable Stage 7 GLB")
	if scene == null: return
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": null, "shake": 0.0})
	var cc := ROOT.code_and_class(scene)
	check(cc[0] == "D21_23" and cc[1] == "Cruiser", "timing needs the real D21_23 cruiser")
	var ships: Array = []
	for i in count:
		var model := scene if i == count - 1 else scene.duplicate() as Node3D
		HULL.separate_imported_rooms(model)
		var holder := ROOT.hold(world, model)
		holder.position.z = i * 40.0
		var id := "d21_%d" % i
		fx.add_ship(id, holder, {"faction": "eclipse", "cls": "Cruiser", "size": 1.0, "cut_on_arrival": false})
		var s = fx.ship(id)
		check(not s.hull.destruct_v2.is_empty() and not s.hull.destruct_faces.is_empty(), "D21_23 timing must take the label path")
		ships.append(s)
	for i in 3:
		fx.step(1.0 / 60.0)
		await process_frame
	fx.prof_take()
	var t0 := Time.get_ticks_usec()
	for s in ships:
		fx.death(s.id, "blast")
	var calls_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	fx.step(1.0 / 60.0)
	var frame_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var profile: Dictionary = fx.prof_take()
	var ready := {}
	var splits := {}
	while splits.size() < count and Time.get_ticks_usec() - t0 < 10000000:
		var ms := snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.01)
		for s in ships:
			var job: Dictionary = s.get_meta("cut_job", {})
			if not ready.has(s.id) and job.get("built", false): ready[s.id] = ms
			if s.has_meta("death_split_route") and not splits.has(s.id):
				check(s.get_meta("death_split_route") == "labels", "D21_23 timed split took the label path")
				splits[s.id] = ms
		await process_frame
		fx.step(1.0 / 60.0)
	check(splits.size() == count and ready.size() == count, "all timed wrecks finished and split")
	print("DEATH_SEAM D21_23 overlap=%d kill_calls_ms=%.2f kill_frame_ms=%.2f ready_ms=%s split_ms=%s" %
		[count, calls_ms, frame_ms, ready, splits])
	print("DEATH_SEAM D21_23 kill_frame_parts_usec=%s" % str(profile))
	for s in ships:
		fx.clear_wreck(s.id)
		fx.remove_ship(s.id)
	world.queue_free()
	await process_frame


func _reject_mixed_label(job: Dictionary) -> bool:
	var broken := job.duplicate(true)
	for sd in broken["surfs"]:
		if not sd.get("skin", false):
			continue
		var arr: Array = sd["arrays"]
		var labels: PackedFloat32Array = arr[Mesh.ARRAY_CUSTOM0]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		for t in range(0, idx.size(), 3):
			if idx[t] != idx[t + 1]:
				labels[idx[t] * 2] = fmod(labels[idx[t] * 2] + 1.0, 4.0)
				arr[Mesh.ARRAY_CUSTOM0] = labels
				return DEATH._split_labels(broken).is_empty()
	return false


func _skin_snapshot(s, for_cut: bool, poses := {}) -> Dictionary:
	var out := PackedVector3Array()
	for mi: MeshInstance3D in s.meshes:
		var xf: Transform3D = poses[mi] if poses.has(mi) else s.root.global_transform.affine_inverse() * mi.global_transform
		for si in mi.mesh.get_surface_count():
			var mat: Material = mi.mesh.surface_get_material(si)
			if mat == null or not str(mat.resource_name).ends_with("_hull"):
				continue
			var arr: Array = s.current_arrays(mi, si, for_cut)
			var vertices: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			for i in idx:
				out.append(xf * vertices[i])
	return _triangle_keys(out)


func _triangle_keys(vertices: PackedVector3Array) -> Dictionary:
	var out := {}
	for i in range(0, vertices.size(), 3):
		var k: Array = [vertices[i], vertices[i + 1], vertices[i + 2]]
		if k[0] == k[1] or k[1] == k[2] or k[2] == k[0]:
			continue
		k.sort()
		out[k] = int(out.get(k, 0)) + 1
	return out
