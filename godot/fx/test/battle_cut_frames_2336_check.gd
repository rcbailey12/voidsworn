extends SceneTree
# Check live cut mesh builds around wound refreshes and cold kills, with exhaust already running.
# For a paired run, pass --write-profile <file> on main, then --main-profile <file> on the branch.
# Combine both options to save the branch's per-frame trace as well as checking it against main.
# Pass --force-sync-mesh-build to make the hosted check exercise the main-thread fallback and fail.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const UPLOAD_USEC := 1500
const CUT_WINDOW := 2
const WOUNDED := 4
const FATAL := 2
const DT := 1.0 / 60.0


class MeasuredFx extends FX:
	var submitted := 0

	func submit_death_cut(work: Callable) -> int:
		submitted += 1
		return super.submit_death_cut(work)


class HostedFx extends MeasuredFx:
	var sync_uploads := 0
	var force_sync_mesh_build := false

	func pend(name: String, t0: int) -> int:
		# The live path should use worker-prepared geometry. Count fallback surface uploads,
		# even if the clock reports zero elapsed time. Painting and collision shapes are allowed.
		if name == "piece_mesh_upload":
			sync_uploads += 1
		return super.pend(name, t0)

	func queue_death_pieces(ship: SHIP, job: Dictionary) -> void:
		if force_sync_mesh_build and not (job.get("prepared_meshes", []) as Array).is_empty():
			# Drop one worker result so the real fallback builds the same pieces on the main thread.
			job.erase("prepared_meshes")
			force_sync_mesh_build = false
		super.queue_death_pieces(ship, job)


var failures := 0


func _init() -> void:
	GUARD.arm(self, "battle_cut_frames_2336_check", 60)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)


func _mesh(detail: int, surfaces: int) -> ArrayMesh:
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 2.5, 6.0)
	box.subdivide_width = detail * 2
	box.subdivide_height = detail >> 2
	box.subdivide_depth = detail
	var mesh := ArrayMesh.new()
	for i in surfaces:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		box.size *= 0.84
	return mesh


func _ship(battle: Node3D, fx: MeasuredFx, i: int, mesh: ArrayMesh, cls: String) -> SHIP:
	var holder := Node3D.new()
	holder.position = Vector3(23.0 * (i % 6), 0.0, 23.0 * floorf(i / 6.0))
	battle.add_child(holder)
	var hull := MeshInstance3D.new()
	hull.mesh = mesh
	holder.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	holder.add_child(core)
	var id := "frame-%d" % i
	fx.add_ship(id, holder, {"faction": "corsair", "cls": cls, "shielded": false, "cut_on_arrival": false})
	fx.set_engine(id, 1.6)
	return fx.ship(id)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var force_sync_mesh_build := args == PackedStringArray(["--force-sync-mesh-build"])
	if force_sync_mesh_build:
		args.clear()
	var output := ""
	var baseline := ""
	for i in range(0, args.size(), 2):
		if i + 1 >= args.size() or args[i] not in ["--write-profile", "--main-profile"]:
			_check(false, "expected --write-profile <file>, --main-profile <file>, or --force-sync-mesh-build by itself")
			quit(1)
			return
		if args[i] == "--write-profile":
			output = args[i + 1]
		else:
			baseline = args[i + 1]
	Engine.max_fps = 60
	var battle := BATTLE.instantiate() as Node3D
	battle.external = true
	battle.args.merge({"nofx": true, "quality": "low"}, true)
	root.add_child(battle)
	var hosted: HostedFx = HostedFx.new() if output.is_empty() and baseline.is_empty() else null
	var fx: MeasuredFx = hosted if hosted != null else MeasuredFx.new()
	fx.manual = true
	battle.add_child(fx)
	fx.setup({"quality": "low"})
	var wounded_mesh := _mesh(8, 2)
	var fatal_mesh := _mesh(38, 3)
	var wing_mesh := _mesh(1, 1)
	var ships: Array[SHIP] = []
	for i in WOUNDED + FATAL + 18:
		var mesh := wounded_mesh if i < WOUNDED else (fatal_mesh if i < WOUNDED + FATAL else wing_mesh)
		ships.append(_ship(battle, fx, i, mesh, "Cruiser"))
	for i in 24:
		_move(ships)
		fx.step(DT)
		await process_frame
	var trails: Array = ships[-1]._trails
	_check(not trails.is_empty() and (trails[0]["mi"] as MeshInstance3D).visible, "exhaust has a visible live trail before the cuts")
	fx.prof_take()
	if hosted != null:
		hosted.sync_uploads = 0
		hosted.force_sync_mesh_build = force_sync_mesh_build
	for i in WOUNDED:
		var ship := ships[i]
		ship.set_meta("cut_after_damage", "blast")
		ship.add_mark(fx, "macro", 1, Vector3(0, 1.25, 0), Vector3.UP, Vector3.DOWN)
		_check(ship.damage_pending(), "%s queued a real wound rebuild" % ship.id)
	var victims := ships.slice(WOUNDED, WOUNDED + FATAL)
	var frames: Array[Dictionary] = []
	var cut_window := -1
	var saw_cuts := 0
	var finished := 0
	var worst_upload := 0
	var worst_meshes := 0
	var worst_ships := 0
	var post_cut_frames := 0
	var wrecks := 0
	for frame in 1200:
		if frame == 16:
			for ship in victims:
				fx.death(ship.id, "blast")
		_move(ships)
		fx.step(DT)
		var prof := fx.prof_take()
		var built := 0
		for ship in ships.slice(0, WOUNDED + FATAL):
			var job: Dictionary = ship.get_meta("cut_job", {})
			if job.get("built", false) or fx.wreck_pieces(ship.id) > 0:
				built += 1
		if saw_cuts != fx.submitted or built != finished:
			cut_window = frame + CUT_WINDOW
		saw_cuts = fx.submitted
		finished = built
		var upload_usec := int(prof.get("piece_mesh_upload", 0))
		var meshes_usec := int(prof.get("piece_meshes", 0))
		var ships_usec := int(prof.get("ships", 0))
		var post_cut := frame <= cut_window
		frames.append({"frame": frame, "piece_mesh_upload": upload_usec, "piece_meshes": meshes_usec,
			"ships": ships_usec, "post_cut": post_cut, "cuts": saw_cuts, "built": built, "bins": prof})
		worst_upload = maxi(worst_upload, upload_usec)
		worst_meshes = maxi(worst_meshes, meshes_usec)
		if post_cut:
			post_cut_frames += 1
			worst_ships = maxi(worst_ships, ships_usec)
		wrecks = 0
		for ship in victims:
			wrecks += int(fx.wreck_pieces(ship.id) > 0)
		if built == WOUNDED + FATAL and wrecks == FATAL and frame > cut_window:
			break
		await process_frame
	_check(saw_cuts == WOUNDED + FATAL and finished == saw_cuts and wrecks == FATAL and post_cut_frames > CUT_WINDOW,
		"ran all %d cuts and %d deaths (cuts=%d built=%d deaths=%d)" % [WOUNDED + FATAL, FATAL, saw_cuts, finished, wrecks])
	var result := {"worst_ships_usec": worst_ships, "worst_upload_usec": worst_upload, "frames": frames}
	var ships_limit := 0
	if not baseline.is_empty():
		var main: Variant = JSON.parse_string(FileAccess.get_file_as_string(baseline))
		_check(main is Dictionary and int(main.get("worst_ships_usec", 0)) > 0, "could not read main profile")
		if main is Dictionary:
			ships_limit = int(main.get("worst_ships_usec", 0))
	if not output.is_empty():
		var file := FileAccess.open(output, FileAccess.WRITE)
		_check(file != null, "could not write the frame profile")
		if file != null:
			file.store_string(JSON.stringify(result))
	if not baseline.is_empty():
		_check(worst_upload <= UPLOAD_USEC, "piece upload %d us exceeds %d us" % [worst_upload, UPLOAD_USEC])
		_check(worst_ships <= ships_limit, "ships after a cut %d us exceeds %d us" % [worst_ships, ships_limit])
	var gate := "ships_limit_us=%d" % ships_limit
	if hosted != null:
		if DEATH.worker_meshes_safe():
			_check(not hosted.force_sync_mesh_build, "negative control did not drop a prepared mesh result")
			_check(hosted.sync_uploads == 0, "live cuts uploaded %d wreck surfaces on the main thread" % hosted.sync_uploads)
			gate = "sync_uploads=%d" % hosted.sync_uploads
		else:
			# Headless Dummy::MeshStorage is not thread-safe, so live cuts upload on the main thread there while keeping
			# worker mesh builds enabled for real renderers (matching fx_ship.gd mesh_on_worker and stage_in.gd).
			_check(DEATH.should_build_live_meshes(false, null, true), "live cuts build piece meshes on workers on real renderers")
			_check(not DEATH.should_build_live_meshes(true, null, true) and not DEATH.should_build_live_meshes(false, {}, true),
				"cover and shared cuts stay off worker mesh builds")
			_check(not DEATH.should_build_live_meshes(false, null, false), "headless Dummy renderer keeps piece mesh uploads on the main thread")
			gate = "headless_sync_uploads=%d" % hosted.sync_uploads
	print("CUT_FRAMES_2336 cuts=%d deaths=%d frames=%d post_cut=%d upload_max_us=%d piece_work_max_us=%d ships_after_cut_max_us=%d %s" % [
		saw_cuts, wrecks, frames.size(), post_cut_frames, worst_upload, worst_meshes, worst_ships, gate])
	battle.queue_free()
	await process_frame
	print("battle_cut_frames_2336_check: %s" % ("PASS" if failures == 0 else "FAIL"))
	quit(0 if failures == 0 else 1)


func _move(ships: Array[SHIP]) -> void:
	for ship in ships:
		if not ship.dead:
			ship.root.position.x += 0.06
