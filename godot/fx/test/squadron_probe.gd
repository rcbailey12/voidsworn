extends SceneTree
# Close, reverse, battle-camera and motion evidence, using the live renderer.
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const PG := preload("res://render/placeholder_guard.gd")
const HullAge := preload("res://render/hull_age.gd")
const HT := preload("res://render/hull_table.gd")
const WING := preload("res://render/squadron_wing.gd")
const CASES := [["sunward", "Sunward Crusade", "bomber", "Carrier"], ["meridian", "Meridian Directorate", "fighter", "Battleship"], ["hullbreakers", "Ashfall Hullbreakers", "bomber", "Carrier"], ["chorus", "The Chorus", "spore", "Carrier"], ["glasswrights", "The Glasswrights", "fighter", "Carrier"], ["eclipse", "Eclipse", "", "Tomb-ark"]]
var vp: SubViewport
var world: Node3D
var cam: Camera3D
var fx
var out := ""
var title: Label
var detail: Label
var expect := {}   # issue 1373: SQUADRON_EXPECT="ithar|fighter=ithar_GF1,..."; every listed wing must load exactly that model

func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func _run() -> void:
	out = OS.get_environment("SQUADRON_OUT")
	if out.is_empty():
		push_error("Set SQUADRON_OUT")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out)
	for pair in OS.get_environment("SQUADRON_EXPECT").split(",", false):
		var kv := pair.split("=")
		if kv.size() == 2: expect[kv[0].strip_edges()] = kv[1].strip_edges()
	_add_trial_entries()
	# Issue 1410 (R368): the carriers drawn beside the wings must be new builds (ALLOW_OLD_HULLS=1 draws old ones on purpose);
	# the wings themselves are code-built or kit craft, not manifest hulls, so they are not listed
	var drawn: Array = []
	for c in CASES:
		drawn.append(HT.code_for(c[0], c[3]))
	var old_hull := HullAge.guard(drawn)
	if old_hull != "":
		print("SQUADRON_OLD_HULL " + old_hull)
		quit(1)
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	vp = SubViewport.new()
	vp.size = Vector2i(2560, 1440)
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	world = Node3D.new()
	vp.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.009, 0.015, 0.029)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.68, 0.85)
	env.ambient_light_energy = 0.65
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	for angles in [Vector3(-45, -25, 0), Vector3(-15, 145, 0)]:
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = angles
		sun.light_energy = 2.5 if angles.y < 0 else 1.2
		world.add_child(sun)
	cam = Camera3D.new()
	cam.fov = 45.0
	cam.current = true
	world.add_child(cam)
	var overlay := CanvasLayer.new()
	vp.add_child(overlay)
	title = Label.new()
	title.position = Vector2(64, 44)
	title.add_theme_font_size_override("font_size", 44)
	overlay.add_child(title)
	detail = Label.new()
	detail.position = Vector2(66, 104)
	detail.add_theme_font_size_override("font_size", 26)
	detail.modulate = Color(0.65, 0.75, 0.88)
	overlay.add_child(detail)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "low", "shake": 0.0})
	for c in CASES: await _capture(c)
	if OS.get_environment("SQUADRON_TIMING") != "0":
		await _timing()
	fx.release()
	world.queue_free()
	await process_frame
	SV.clear_static()
	FX.clear_static()
	print("SQUADRON_CAPTURE_COMPLETE " + out)
	PG.finish(0)

func _view(fac: String, cls: String, kind: String, at: Vector3, want_models := true):
	var sv := SV.new()
	world.add_child(sv)
	sv.setup({"id": fac + cls + kind, "fac": fac, "cls": cls, "tpl": kind, "facing": 0}, at)
	sv.set_process(false)
	if cls == "Squadron":
		sv.hull.set_process(false)
		_check_models(sv, fac, kind, want_models)
	return sv

# Fail before any picture or timing when a wing is not the model this run expects (Artoo, PR 1382): the loader falls back to
# the code-built craft silently, so a missing install must stop the run, not pass on the old boxes.
func _check_models(sv, fac: String, kind: String, want_models: bool) -> void:
	var key := fac + "|" + kind
	if not expect.has(key):
		return
	var want: String = expect[key] if want_models else ""
	for craft in sv.hull.craft:
		var got: String = craft.get_meta("model_code", "")
		if got != want:
			push_error("SQUADRON_EXPECT failed: %s has %s, expected %s" % [key, got if got != "" else "the code-built craft", want if want != "" else "the code-built craft"])
			PG.note("expected model %s for %s" % [want if want != "" else "code-built", key])   # no picture or timing after this
			PG.finish(4)
			return
	print("SQUADRON_EXPECT ok %s %s" % [key, want if want != "" else "code-built"])

# Issue 1410 (R368, Astra audit of PR 1814): the carrier's game code and hull layout, so an old hull allowed by
# ALLOW_OLD_HULLS=1 is named in the caption of every picture that draws it, e.g. "carrier H7_23 OLD hull (ships)".
func _hull_tag(carrier) -> String:
	var r := HullAge.resolved(carrier)
	return "carrier %s (%s)" % [HullAge.label(str(r["code"])), r["source"]]

func _still(name: String) -> void:
	if PG.stop_if_any():
		return
	for frame in 3: await RenderingServer.frame_post_draw
	var err := preload("res://tools/picture_provenance.gd").save_png(vp.get_texture().get_image(), out.path_join(name + ".png"), preload("res://tools/picture_provenance.gd").capture_stage())
	if err != OK:
		push_error("Capture failed: " + name)
		quit(2)

func _capture(c: Array) -> void:
	var fac: String = c[0]
	title.text = c[1]
	var carrier = _view(fac, c[3], "", Vector3(24, 0, 5))
	if not carrier.a4:
		push_error("Real carrier asset missing: " + fac)
		PG.finish(3)
		return
	fx.add_ship(fac + "_carrier", carrier, {"faction": fac, "cls": c[3], "meshes": carrier.meshes, "shielded": false})
	fx._later.clear()
	fx.step(0.1)
	var hull_tag := _hull_tag(carrier)
	if fac == "eclipse":
		detail.text = "No squadron craft: FACTIONS.sq = null; no Eclipse hull has a hangar | " + hull_tag
		for zoom in ["close", "battle"]:
			var target := Vector3(24, 0, 5)
			cam.look_at_from_position(target + Vector3(-0.45, 0.7, 0.6).normalized() * (85.0 if zoom == "close" else 170.0), target)
			await _still(fac + "_" + zoom)
		fx.remove_ship(fac + "_carrier")
		carrier.queue_free()
		await process_frame
		return
	var wing = _view(fac, "Squadron", c[2], Vector3(-7, 2, -6))
	fx.add_ship(fac + "_wing", wing, {"faction": fac, "squadron": true, "meshes": wing.meshes})
	fx._later.clear()
	var lead := Vector3(-9, 2, -6)
	for i in 90: wing.hull.step(1.0 / 60.0)
	carrier.visible = false
	for angle in ["close", "reverse"]:
		detail.text = "%s | %d craft | %s view | faction geometry and stern trails" % [c[2], wing.hull.craft.size(), angle]
		var dir := Vector3(0.4, 0.85, 0.65) if angle == "close" else Vector3(-0.55, 0.3, -0.8)
		cam.look_at_from_position(lead + dir.normalized() * 26.0, lead)
		await _still(fac + "_" + angle)
	carrier.visible = true
	detail.text = "Battle camera | 170 units | unchanged craft scale | launch hull for context: " + hull_tag
	cam.look_at_from_position(Vector3(5, 0, 0) + Vector3(0.0, 0.557, 0.831) * 170.0, Vector3(5, 0, 0))
	await _still(fac + "_battle")
	# Issue 1373: the near battle camera too, the craft beside their carrier
	detail.text = "Battle camera | 100 units | unchanged craft scale | beside the carrier: " + hull_tag
	cam.look_at_from_position(Vector3(5, 0, 0) + Vector3(0.0, 0.557, 0.831) * 100.0, Vector3(5, 0, 0))
	await _still(fac + "_c100")
	# Both adaptive roles get a close capture for the factions that can use them.
	if fac in ["sunward", "meridian", "glasswrights", "hullbreakers"]:
		var alt: String = "fighter" if c[2] == "bomber" else "bomber"
		var extra = _view(fac, "Squadron", alt, wing.position)
		wing.visible = false
		carrier.visible = false
		detail.text = alt + " | alternate rules template | same faction fittings"
		cam.look_at_from_position(lead + Vector3(0.4, 0.85, 0.65).normalized() * 26.0, lead)
		await _still(fac + "_" + alt)
		extra.queue_free()
		wing.visible = true
	carrier.visible = false
	detail.text = "Flight sequence | banking, weaving and separate stern trails | 12 fps"
	cam.look_at_from_position(lead + Vector3(0.4, 0.85, 0.65).normalized() * 26.0, lead)
	for frame in 36:
		wing.hull.step(1.0 / 12.0)
		await _still("%s_motion_%02d" % [fac, frame])
	# Capture the real launch and weapon entry points as well as parked wings.
	carrier.visible = true
	detail.text = c[2] + " | actual carrier launch event | faction craft leaving the bay | " + hull_tag
	cam.look_at_from_position(Vector3(5, 0, 0) + Vector3(0, 0.557, 0.831) * 170.0, Vector3(5, 0, 0))
	fx.launch(fac + "_carrier", fac + "_wing")
	fx.step(0.65)
	await _still(fac + "_launch")
	fx.step(3.0)
	wing.visible = false
	carrier.visible = false
	detail.text = c[2] + " | launch / attack effect model at battle distance"
	cam.look_at_from_position(Vector3(0, 55, 80), Vector3.ZERO)
	var weapon: String = "sporeb" if fac == "chorus" else ("bombs" if c[2] == "bomber" else "guns")
	fx.volley_at(Vector3(-25, 0, 0), "sq", Vector3(25, 0, 0), {"faction": fac, "weapon_id": weapon, "shots": [false]})
	fx.step(0.25)
	await _still(fac + "_pass")
	fx.step(2.0)
	fx.remove_ship(fac + "_carrier")
	fx.remove_ship(fac + "_wing")
	carrier.queue_free()
	wing.queue_free()
	await process_frame


# Issue 1373: frame cost of a full launch, the code-built craft against the kit-built ones. Every faction with craft launches
# two wings from its carrier at once (both roles where the faction has both), the wings fly, and the probe times 300 frames
# at the 170 battle camera. "before" forces the code-built craft (no installed manifest), "after" uses the installed models.
# Writes timing.txt beside the shots: wall ms per frame (mean, p95) and the viewport's measured GPU and CPU render ms.
func _timing() -> void:
	var lines: Array = ["squadron launch frame time (issue 1373), %dx%d, MSAA 4x, 300 frames each, vsync off" % [vp.size.x, vp.size.y]]
	var keep_path: String = WING.ship_manifest_path
	for mode in ["before", "after"]:
		WING.ship_manifest_path = "res://__no_manifest__.json" if mode == "before" else keep_path
		var nodes: Array = []
		var wings: Array = []
		var k := 0
		for c in CASES:
			var fac: String = c[0]
			if c[2] == "":
				continue
			var base := Vector3(-60 + 30 * k, 0, 10)
			k += 1
			var carrier = _view(fac, c[3], "", base)
			fx.add_ship("t_%s_carrier" % fac, carrier, {"faction": fac, "cls": c[3], "meshes": carrier.meshes, "shielded": false})
			nodes.append(carrier)
			var roles: Array = [c[2]]
			if fac in ["sunward", "meridian", "glasswrights", "hullbreakers"]:
				roles.append("fighter" if c[2] == "bomber" else "bomber")
			else:
				roles.append(c[2])
			for j in roles.size():
				var w = _view(fac, "Squadron", roles[j], base + Vector3(-8, 2, -10 - 6 * j), mode == "after")
				var wid := "t_%s_w%d" % [fac, j]
				fx.add_ship(wid, w, {"faction": fac, "squadron": true, "meshes": w.meshes})
				fx.launch("t_%s_carrier" % fac, wid)
				nodes.append(w)
				wings.append(w)
		fx._later.clear()
		if PG.stop_if_any():
			return
		title.text = "Full launch timing: " + mode
		detail.text = "%d wings | %s" % [wings.size(), "code-built craft" if mode == "before" else "kit-built craft, hull finish"]
		cam.look_at_from_position(Vector3(0, 0, 0) + Vector3(0.0, 0.557, 0.831) * 170.0, Vector3(0, 0, 0))
		var rid := vp.get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(rid, true)
		for i in 30:
			for w in wings: w.hull.step(1.0 / 60.0)
			fx.step(1.0 / 60.0)
			await RenderingServer.frame_post_draw
		var wall: Array = []
		var gpu := 0.0
		var cpu := 0.0
		var t0 := Time.get_ticks_usec()
		for i in 300:
			for w in wings: w.hull.step(1.0 / 60.0)
			fx.step(1.0 / 60.0)
			await RenderingServer.frame_post_draw
			var t1 := Time.get_ticks_usec()
			wall.append((t1 - t0) / 1000.0)
			t0 = t1
			gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
			cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
		await _still("timing_" + mode)
		RenderingServer.viewport_set_measure_render_time(rid, false)
		wall.sort()
		var mean := 0.0
		for v in wall: mean += v
		mean /= wall.size()
		lines.append("%s: %d wings, wall mean %.2f ms, p95 %.2f ms, gpu %.2f ms, cpu %.2f ms" % [mode, wings.size(), mean, wall[int(wall.size() * 0.95)], gpu / 300.0, cpu / 300.0])
		print("SQUADRON_TIMING " + lines[-1])
		for c in CASES:
			fx.remove_ship("t_%s_carrier" % c[0])
			for j in 2: fx.remove_ship("t_%s_w%d" % [c[0], j])
		for n in nodes: n.queue_free()
		for i in 3: await process_frame
	WING.ship_manifest_path = keep_path
	var f := FileAccess.open(out.path_join("timing.txt"), FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()


# Issue 1373: a trial install (ship_job without PUBLISH) puts the model in assets/ships and gen/ships but never in the
# manifest, and the wing loader finds craft through the manifest. SQUADRON_ENTRIES lists each job's
# recipe/export/<code>/manifest_entry.json (OS paths, comma separated); the probe merges them into a copy of the manifest
# in user:// and points the wing loader at the copy. The game's own manifest is never written.
func _add_trial_entries() -> void:
	var paths := OS.get_environment("SQUADRON_ENTRIES").split(",", false)
	if paths.is_empty():
		return
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(WING.ship_manifest_path))
	if not manifest is Dictionary or not manifest.get("ships") is Dictionary:
		push_error("SQUADRON_ENTRIES: cannot read " + WING.ship_manifest_path)
		PG.note("trial manifest")
		return
	for raw in paths:
		var path := raw.strip_edges().replace("\\", "/")
		var entry = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not entry is Dictionary:
			push_error("SQUADRON_ENTRIES: cannot read " + path)
			PG.note("trial entry " + path)
			continue
		var code := path.get_base_dir().get_file()   # export/<code>/manifest_entry.json; the entry's own glb name wins
		for fname in entry.get("files", {}):
			if str(fname).ends_with(".glb"): code = str(fname).get_basename()
		# provenance (Artoo, PR 1382): the installed glb is this entry's (sha256 from the export), and the scene the loader
		# opens was imported from it (not older than the glb), so a same-code scene from an earlier round cannot pass
		var glb := "res://assets/ships/%s/%s.glb" % [code, code]
		var scn: String = WING.ship_cache_dir.path_join(code + ".scn")
		var want_sha := str(entry.get("files", {}).get(code + ".glb", {}).get("sha256", ""))
		var got_sha := FileAccess.get_sha256(glb)
		if want_sha == "" or got_sha != want_sha:
			push_error("SQUADRON_ENTRIES: %s sha256 %s, the entry says %s" % [glb, got_sha, want_sha])
			PG.note("trial glb " + code)
			continue
		if not FileAccess.file_exists(scn) or FileAccess.get_modified_time(scn) < FileAccess.get_modified_time(glb):
			push_error("SQUADRON_ENTRIES: %s is missing or older than %s" % [scn, glb])
			PG.note("trial scene " + code)
			continue
		print("SQUADRON_ENTRIES verified %s glb sha256 %s, scene %s imported after it" % [code, got_sha, scn])
		manifest["ships"][code] = entry
		print("SQUADRON_ENTRIES added %s (%s|%s)" % [code, entry.get("faction", ""), entry.get("wing_role", "")])
	var out_path := "user://squadron_probe_manifest.json"
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(manifest))
	f.close()
	WING.ship_manifest_path = out_path
