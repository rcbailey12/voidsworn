extends SceneTree
# Issue 4169, ported from PR 3092 (issue 3065 run 4, Neon look r3): does a hull's fine relief survive its breakup? Layer 1
# is Godot's own detail layer (look.gd), so this measures that and needs no shader of ours. One ship glb is baked as
# build_assets.gd bakes it, then the detail normal's relief is measured on the intact hull and on every plated wreck chunk
# at +2.0 s, each chunk alone. The camera keeps cam 26's distance and angle and centres on the chunk, so one that drifted
# out of the picture is still measured.
# Relief: only the plated surfaces are drawn, once as the game draws them and once with a flat detail normal. It is
# sum |on - off| / sum on over the drawn pixels (luma), so a sooted chunk is not counted as flatter. The noise floor is the
# same on frame drawn twice.
# PASS needs at least half of the intact relief on every plated chunk: one flat chunk fails the wreck, however good the
# others are. A stuck worker, no plated chunk, or a chunk that draws nothing is a FAIL. A signal at the noise floor is
# INCONCLUSIVE, never a PASS. No shader of ours is made here: meshes are hidden by layer, and an unplated surface on a
# plated mesh by a clear StandardMaterial3D. Writes <out>/<code>_relief.json and the stamped on/off frames.
# Needs a window and a GPU (the PC). Headless, or without --hull and --out, it says SKIP and exits 0.
#   godot --path godot --script res://render/test/trim_relief_probe.gd -- --hull <folder with CODE.glb> --code H7_23
#       --faction meridian --cls Frigate --out <folder> [--size 1280x720] [--dist 26] [--at 2.0]
# With --dry 1 (headless too) it walks the same ship, death and surfaces without pictures: exit 0 when the intact hull and
# the wreck both carry the detail layer.
const GUARD = preload("res://tools/ci/check_guard.gd")
const FX = preload("res://fx/fx.gd")
const ROOT = preload("res://tools/ci/world_root.gd")
const LOOK = preload("res://render/look.gd")
const BA = preload("res://render/build_assets.gd")
const PICTURE = preload("res://tools/picture_provenance.gd")

const MIN_SHARE := 0.5    # wreck chunks under half the intact hull's relief fail
const MIN_SIGNAL := 0.25  # mean |on - off| luma (0..255) below this is under what an 8 bit frame can show
const WORKER_MS := 120000

var args := {}
var key: DirectionalLight3D
var fill: DirectionalLight3D
var cam: Camera3D
var clear_mat: StandardMaterial3D
var flat: ImageTexture
var dry := false


func _init() -> void:
	GUARD.arm(self, "trim_relief_probe", 2400.0)
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i].begins_with("--") and i + 1 < a.size():
			args[a[i].substr(2)] = a[i + 1]
			i += 1
		i += 1
	dry = args.has("dry")
	if not args.has("hull") or not args.has("out") or (DisplayServer.get_name() == "headless" and not dry):
		print("trim_relief_probe: SKIP (needs a renderer, --hull <folder with the ship's glb> and --out <folder>)")
		quit(0)
		return
	_run.call_deferred()


# ---------------------------------------------------------------- the two decisions, tested by trim_layer1_check.gd

static func _luma(c: Color) -> float:
	return 0.2126 * c.r8 + 0.7152 * c.g8 + 0.0722 * c.b8


# One moment's relief from three frames of the same still scene: as drawn, drawn again, and with the detail normal flat.
static func compare(on: Image, again: Image, off: Image) -> Dictionary:
	var back := _luma(on.get_pixel(0, 0))
	var sum_d := 0.0
	var sum_n := 0.0
	var sum_on := 0.0
	var px := 0
	for y in on.get_height():
		for x in on.get_width():
			var l := _luma(on.get_pixel(x, y))
			var plain := _luma(off.get_pixel(x, y))
			if absf(l - back) < 3.0 and absf(plain - back) < 3.0:
				continue
			px += 1
			sum_on += l
			sum_d += absf(l - plain)
			sum_n += absf(l - _luma(again.get_pixel(x, y)))
	var relief := sum_d / maxf(sum_on, 1.0)
	var noise := sum_n / maxf(sum_on, 1.0)
	var mean := sum_d / maxf(px, 1)
	return {"pixels": px, "relief": relief, "noise": noise, "mean_abs_luma": mean,
		"signal_ok": px > 0 and relief > 3.0 * noise and mean >= MIN_SIGNAL}


# chunks: one compare() per plated wreck chunk. The worst chunk decides.
static func verdict(intact: Dictionary, chunks: Array, timed_out: bool) -> String:
	if timed_out or int(intact.get("pixels", 0)) == 0 or chunks.is_empty():
		return "FAIL"
	if chunks.any(func(c: Dictionary) -> bool: return int(c.get("pixels", 0)) == 0):
		return "FAIL"
	if not bool(intact["signal_ok"]):
		return "INCONCLUSIVE"   # nothing to keep a share of
	if chunks.any(func(c: Dictionary) -> bool: return float(c["relief"]) < MIN_SHARE * float(intact["relief"])):
		return "FAIL"
	return "PASS" if chunks.all(func(c: Dictionary) -> bool: return bool(c["signal_ok"])) else "INCONCLUSIVE"


# ---------------------------------------------------------------- the ship

func _load(folder: String, code: String, faction: String) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if BA.append_ship_glb(doc, folder.path_join(code + ".glb"), st) != OK:
		push_error("trim_relief_probe: glb not read in " + folder)
		return null
	var ship := doc.generate_scene(st) as Node3D
	BA.library_only = true
	var builder = BA.new()
	BA.library_only = false
	var spec := {"fac": faction, "cls": str(args.get("cls", "Cruiser")), "bake_look": true, "fit_detail": true}
	var ok: bool = builder._bake_scene_v4_look(ship, code, spec, [])
	builder.free()
	if not ok:
		push_error("trim_relief_probe: the look bake failed for " + code)
		ship.free()
		return null
	return ship


# Every worker job (the death cut, hull damage rebuilds) ends before the effect clock moves, as the look bench does.
# false when one is stuck.
func _settle(fx) -> bool:
	for id in fx.ships:
		var sh = fx.ships[id]
		var tasks := []
		if int(sh._dmg_task) >= 0:
			tasks.append(int(sh._dmg_task))
		if sh.has_meta("cut_task"):
			tasks.append(int(sh.get_meta("cut_task")))
		for task: int in tasks:
			var t0 := Time.get_ticks_msec()
			while not WorkerThreadPool.is_task_completed(task):
				OS.delay_usec(300)
				if Time.get_ticks_msec() - t0 > WORKER_MS:
					push_error("trim_relief_probe: %s worker job %d still running after %d s" % [str(id), task, WORKER_MS / 1000])
					return false
	return true


# Where a hull surface keeps its detail normal, as [material, property, texture]: Godot's own material on an unhurt hull,
# the damage shader's mirror of it (fx_hull.gd EXTERIOR) on a wounded one or a wreck. Empty with no detail layer.
static func detail_slot(mat: Material) -> Array:
	var b := mat as BaseMaterial3D
	if b != null and b.detail_enabled and b.detail_normal != null:
		return [b, &"detail_normal", b.detail_normal]
	var s := mat as ShaderMaterial
	if s != null and s.get_shader_parameter("hull_detail") == true and s.get_shader_parameter("hull_detail_normal") is Texture2D:
		return [s, &"shader_parameter/hull_detail_normal", s.get_shader_parameter("hull_detail_normal")]
	return []


func _shot() -> Image:
	for k in 3:
		await process_frame
	if dry:
		return null
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


# The visible meshes under "from" and not under "skip" with at least one plated surface (one with a detail layer).
func _plated(from: Node, skip: Node = null) -> Array:
	return from.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool:
		if m.mesh == null or not m.is_visible_in_tree() or (skip != null and skip.is_ancestor_of(m)):
			return false
		return range(m.mesh.get_surface_count()).any(func(si: int) -> bool: return not detail_slot(m.get_active_material(si)).is_empty()))


# Draw only the plated surfaces of these meshes, with and without their detail normal, from the cam 26 angle over "centre".
func _measure(world: Node, meshes: Array, centre: Vector3, label: String, out: String, code: String) -> Dictionary:
	var lights := []
	var layers := []
	var overrides := []
	var slots := {}
	var surfaces := 0
	for n in world.find_children("*", "", true, false):
		if n is Light3D and n != key and n != fill and (n as Light3D).visible:
			(n as Light3D).visible = false
			lights.append(n)
		elif n is GeometryInstance3D and not meshes.has(n):
			# by layer, not visible: hiding a node would hide a plated chunk parented under it
			layers.append([n, (n as GeometryInstance3D).layers])
			(n as GeometryInstance3D).layers = 0
	for m: MeshInstance3D in meshes:
		for si in m.mesh.get_surface_count():
			var slot := detail_slot(m.get_active_material(si))
			if slot.is_empty():
				overrides.append([m, si, m.get_surface_override_material(si)])
				m.set_surface_override_material(si, clear_mat)
			else:
				surfaces += 1
				slots[slot[0]] = slot
	var was := cam.global_position
	cam.global_position = centre + cam.global_basis.z * float(args.get("dist", "26"))
	# wreck pieces drift on the frame clock and the comparison is per pixel, so the scene stands still for the shots
	var mode := world.process_mode
	world.process_mode = Node.PROCESS_MODE_DISABLED
	var on: Image = await _shot()
	var again: Image = await _shot()
	for s: Array in slots.values():
		(s[0] as Material).set(s[1], flat)
	var off: Image = await _shot()
	for s: Array in slots.values():
		(s[0] as Material).set(s[1], s[2])
	world.process_mode = mode
	cam.global_position = was
	for light in lights:
		light.visible = true
	for l in layers:
		l[0].layers = l[1]
	for o in overrides:
		(o[0] as MeshInstance3D).set_surface_override_material(o[1], o[2])
	var r := {"pixels": 0, "relief": 0.0, "noise": 0.0, "mean_abs_luma": 0.0, "signal_ok": false, "saves_ok": false}
	if on != null and again != null and off != null:
		r = compare(on, again, off)
		var stage: String = PICTURE.capture_stage()
		r["saves_ok"] = PICTURE.save_png(on, out.path_join("%s_relief_%s_on.png" % [code, label]), stage) == OK \
			and PICTURE.save_png(off, out.path_join("%s_relief_%s_off.png" % [code, label]), stage) == OK
	r["surfaces"] = surfaces
	r["materials"] = slots.size()
	print("trim_relief_probe: %s %s %s" % [code, label, JSON.stringify(r)])
	return r


func _finish(out: String, code: String, rep: Dictionary) -> void:
	rep.merge({"code": code, "issue": 4169, "renderer": RenderingServer.get_video_adapter_name(), "min_share": MIN_SHARE})
	var f := FileAccess.open(out.path_join(code + "_relief.json"), FileAccess.WRITE)
	if f == null:
		push_error("trim_relief_probe: could not write the report in " + out)
		quit(1)
		return
	f.store_string(JSON.stringify(rep, " "))
	f.close()
	print("trim_relief_probe: %s %s" % [code, rep["verdict"]])
	quit(0 if rep["verdict"] in ["PASS", "DRY RUN OK"] else 1)


func _run() -> void:
	var size := str(args.get("size", "1280x720")).split("x")
	root.size = Vector2i(int(size[0]), int(size[1]))
	var code := str(args.get("code", "H7_23"))
	var faction := str(args.get("faction", "meridian"))
	var cls := str(args.get("cls", "Cruiser"))
	var out := str(args["out"])
	var dist := float(args.get("dist", "26"))
	var at := float(args.get("at", "2.0"))
	DirAccess.make_dir_recursive_absolute(out)
	clear_mat = StandardMaterial3D.new()   # clear under its own cutoff: draws nothing and casts no shadow
	clear_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	clear_mat.alpha_scissor_threshold = 0.5
	clear_mat.albedo_color = Color(0.0, 0.0, 0.0, 0.0)
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.fill(Color(0.5, 0.5, 1.0))
	flat = ImageTexture.create_from_image(img)
	var world := Node3D.new()
	root.add_child(world)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.environment.background_mode = Environment.BG_COLOR
	we.environment.background_color = Color(0.01, 0.012, 0.02)
	key = DirectionalLight3D.new()
	fill = DirectionalLight3D.new()
	world.add_child(we)
	world.add_child(key)
	world.add_child(fill)
	LOOK.apply(we.environment, key, fill, {"quality": "high"})
	# the shot compares one surface with and without its relief, so nothing may bleed between pixels
	for effect in ["glow_enabled", "fog_enabled", "volumetric_fog_enabled", "ssao_enabled", "ssil_enabled", "ssr_enabled"]:
		we.environment.set(effect, false)
	var ship := _load(str(args["hull"]), code, faction)
	if ship == null:
		quit(1)
		return
	var holder := ROOT.hold(world, ship, -1.0, -1.0)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	fx.add_ship("p", holder, {"faction": faction, "cls": cls, "size": 0.8})
	cam = Camera3D.new()
	cam.fov = 45.0
	cam.far = 4000.0
	world.add_child(cam)
	cam.make_current()
	var centre: Vector3 = holder.global_position
	var yaw := -PI / 2.0 + 0.35
	cam.look_at_from_position(centre + Vector3(cos(yaw) * sin(0.98), cos(0.98), -sin(yaw) * sin(0.98)) * dist, centre, Vector3.UP)
	for k in 6:
		await process_frame
	# the arrival cut (fx.add_ship schedules it) starts and ends before the ship dies, as it does in a battle
	var alive := true
	for k in 30:
		alive = _settle(fx)
		if not alive:
			break
		fx.step(1.0 / 60.0)
		if k % 10 == 9:
			await process_frame
	if not alive or not _settle(fx):
		_finish(out, code, {"verdict": verdict({}, [], true), "note": "a worker job was stuck before the intact shot"})
		return
	var intact: Dictionary = await _measure(world, _plated(holder), centre, "intact", out, code)
	fx.death("p", "big")
	var t := 0.0
	while t < at - 1e-4:
		alive = _settle(fx)
		if not alive:
			_finish(out, code, {"intact": intact, "verdict": verdict(intact, [], true), "note": "a worker job was stuck during the death"})
			return
		fx.step(1.0 / 60.0)
		t += 1.0 / 60.0
		if int(round(t * 60.0)) % 10 == 0:
			await process_frame
	var chunks := []
	for m: MeshInstance3D in _plated(world, holder):
		var row: Dictionary = await _measure(world, [m], m.global_transform * m.get_aabb().get_center(), "chunk_%02d" % chunks.size(), out, code)
		row["chunk"] = str(world.get_path_to(m))
		row["share"] = float(row["relief"]) / maxf(float(intact["relief"]), 1e-6)
		chunks.append(row)
	var said := verdict(intact, chunks, false)
	if dry:
		said = "DRY RUN OK" if int(intact["surfaces"]) > 0 and not chunks.is_empty() else "FAIL"
	elif said == "PASS" and not ([intact] + chunks).all(func(c: Dictionary) -> bool: return bool(c["saves_ok"])):
		said = "INCONCLUSIVE"   # no evidence frames, no pass
	var worst := INF
	for c: Dictionary in chunks:
		worst = minf(worst, c["share"])
	_finish(out, code, {"intact": intact, "chunks": chunks, "at": at, "dist": dist, "verdict": said,
		"worst_share": worst if not chunks.is_empty() else 0.0})
