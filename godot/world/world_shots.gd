extends Node
# F4 capture harness (feel pass, backdrops and asteroids): the real battle scene on a fixed set of settings, one per
# region of the campaign (REGION_BIOME) plus the dead star, each from the default battle camera, zoomed out, and low
# (the camera tipped toward the horizon, where the planet and the sky show most). The HUD is hidden so the world reads.
#
#   godot --path godot --resolution 1920x1080 res://world/world_shots.tscn -- --out DIR [--only a,b] [--quality max]
#         [--bench S]   also orbit the camera for S seconds per case and write DIR/bench.json (frame times)
#         [--novsync]   measure without the screen's frame cap
#         [--png]       lossless stills (issue 1460: JPEG smooths away the debanding dither, so a banding check needs PNG)
#         [--looks today,holo,living,cine,tac]   the board look trial (world/board_look.gd): each look in turn on the same
#                       battle, from the default camera, zoomed out and close over the ship that is up, with a move hex
#                       hovered (tac: look C with the tactical grid up); names <case>_<look>_1_default.jpg, _2_zoomed_out.jpg
#                       and _3_close.jpg
#         [--terrain]   with --looks, also a close shot over the nearest nebula, ion storm and debris hex (_4_neb.jpg,
#                       _4_storm.jpg, _4_debris.jpg)
#         [--motion S]  issue #230 (AS10, AS14, NB8): the motion capture. Look C (cine, the default look; stated in every
#                       file name, BD17), the camera held still for S seconds (default 30) on each view in turn: close
#                       over the nearest debris, nebula and ion storm hex, and low over the board toward the edge and
#                       deep rock fields. A frame every --every seconds (default 5) goes into one contact sheet per view,
#                       read left to right, top to bottom (<case>_<tag>_cine_m_<view>_sheet.jpg), plus a difference image
#                       of the first and last frame, brightened, so anything that moved shows (_diff.jpg). Variants come
#                       from the environment (VS_TUMBLE=periods, VS_ROCK_TUMBLE=1); --tag names the variant in the files.
#
# Every case is a fixed scenario dictionary (the same fields as rules/test/scenarios.json) with its seed, and the biome
# the campaign would give that region (biome is visual only, R63), written into the rules' battle before the scene builds.

const BattleScene := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const PG := preload("res://render/placeholder_guard.gd")
const BL := preload("res://world/board_look.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: --fac takes a game id or an old id

# name, enemy faction, map, shape, biome {rock, planet, station}, seed
const CASES := [
	["frontier_belt", "hullbreakers", "belt", "open", {"rock": "stone", "planet": 0, "station": "rig"}, 4101],
	["frontier_station", "meridian", "station", "open", {"rock": "iron", "planet": 4, "station": "rig"}, 4102],
	["nebula_storm", "glasswrights", "storm", "open", {"rock": "ice", "planet": 7, "station": "ring"}, 4103],
	["nebula_crystal_belt", "chorus", "belt", "open", {"rock": "crystal", "planet": 2, "station": "spire"}, 4104],
	["world_planet", "meridian", "planet", "open", {"rock": "stone", "planet": 3, "station": "ring"}, 4105],
	["world_belt_ice", "sunward", "belt", "open", {"rock": "ice", "planet": 1, "station": "ring"}, 4106],
	["boneyard_graveyard", "eclipse", "graveyard", "dense", {"rock": "carbon", "planet": 5, "station": "spire"}, 4107],
	["deep_storm", "eclipse", "storm", "open", {"rock": "carbon", "planet": 6, "station": "spire"}, 4108],
	["open_iron", "hullbreakers", "open", "open", {"rock": "iron", "planet": 0, "station": "rig"}, 4109],
	["deadstar", "glasswrights", "storm", "deadstar", {"rock": "ice", "planet": 7, "station": "ring"}, 4110],
	# the brief's frame-rate bar: 20 ships (ten a side) on a belt map, the heaviest rock count; its bench is the 1% low
	["bench20_belt", "meridian", "belt", "open", {"rock": "stone", "planet": 0, "station": "rig"}, 4120,
		{"sector": 3, "fleet": ["penitent", "penitent", "harrow", "harrow", "harrow", "warden", "warden", "warden", "warden", "warden"],
		"enemies": ["h_boss", "h_interdictor", "h_interdictor", "h_interdictor", "h_picket", "h_picket", "h_picket", "h_picket", "h_picket", "h_picket"]}],
]

var args := {}
var out := ""
var bench: Dictionary = {}


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k := a[i]
		if k.begins_with("--"):
			k = k.substr(2)
			if i + 1 < a.size() and not a[i + 1].begins_with("--"):
				args[k] = a[i + 1]
				i += 1
			else:
				args[k] = true
		i += 1
	out = str(args.get("out", "user://world_shots"))
	# --novsync: the project syncs to the screen (60 fps on Ryan's monitor), which hides how much room is left; the bench
	# can turn it off to measure the real frame times
	if args.has("novsync"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DirAccess.make_dir_recursive_absolute(out)
	# issue 1460: say whether debanding is on, so a before and after pair proves which side it was
	print("[world_shots] debanding ", get_viewport().use_debanding)
	_run.call_deferred()


func _run() -> void:
	var only: PackedStringArray = str(args.get("only", "")).split(",", false)
	for c in CASES:
		if not only.is_empty():
			var hit := false
			for o in only:
				if String(c[0]).contains(o):
					hit = true
			if not hit:
				continue
		await _case(c)
	if args.has("bench"):
		var f := FileAccess.open(out.path_join("bench.json"), FileAccess.WRITE)
		f.store_string(JSON.stringify(bench, "  "))
		print("[world_shots] bench ", JSON.stringify(bench))
	print("[world_shots] done")
	PG.finish(0)


func _case(c: Array) -> void:
	var name: String = c[0]
	var b = BattleScene.instantiate()
	b.external = true
	b.args["quality"] = str(args.get("quality", "max"))
	b.args["no-tips"] = true
	add_child(b)
	# Suppress the opening glide after _ready(), so this does not launch battle.gd's own shots routine.
	if args.has("motion"):
		b.args["shots"] = true
	b.tips_off = true
	var sc := {"seed": int(c[5]), "sector": 1, "admiral": "vex", "fleet": ["penitent", "harrow", "warden", "warden"], "fac": c[1],
		"obj": "rout", "shape": c[3], "map": c[2], "dep": "line", "kind": "battle"}
	# Issue 232 riders: a warm faction sky for the E17/NB5 weight sheet without editing the case table.
	if args.has("fac"):
		sc["fac"] = FactionIds.canon(str(args["fac"]).strip_edges().to_lower())
	if c.size() > 6:
		for k in c[6]:
			sc[k] = c[6][k]
	# R78 Q18: the run 5 finale, one capture per stage of the dawn sweep (the dead-star case reads best).
	if args.has("finale"):
		sc["finale"] = true
	var api = API.new()
	var e: String = api.load_rules()
	if e != "":
		push_error(e)
	api.new_battle_scenario(sc, int(c[5]))
	api.R.B["biome"] = (c[4] as Dictionary).duplicate()
	b.battle_cfg = sc
	var t0 := Time.get_ticks_usec()
	b.begin_with(api)
	var t_build := (Time.get_ticks_usec() - t0) / 1000.0
	# let the warm-up, the world's own bakes and the ships settle
	var w0 := Time.get_ticks_msec()
	var warm_limit := 120000 if args.has("motion") else 20000
	while (b.warming or b.busy) and Time.get_ticks_msec() - w0 < warm_limit:
		await get_tree().process_frame
	if args.has("motion") and (b.warming or b.busy):
		push_error("Motion capture stopped: battle warm-up did not finish")
		get_tree().quit(1)
		return
	for k in 90:
		await get_tree().process_frame
	if b.hud != null:
		b.hud.visible = false
	var notes := ""
	if b.world != null:
		notes = "; ".join(b.world.notes)
	print("[world_shots] %s: scene build %.0f ms; %s" % [name, t_build, notes])
	var cam = b.cam
	var home := {"a": cam.a, "b": cam.b, "r": cam.r, "t": cam.t}
	if args.has("finale"):
		await _finale(b, name, home)
		b.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		return
	if args.has("motion"):
		await _motion(b, name, home)
		b.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		return
	if args.has("looks"):
		await _looks(b, name, home)
		b.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		return
	await _snap(name + "_1_default")
	cam.r = 640.0
	cam.t = Vector3.ZERO
	cam.snap()
	await _settle()
	await _snap(name + "_2_zoomed_out")
	cam.b = 1.32
	cam.r = 260.0
	cam.t = home["t"]
	cam.snap()
	await _settle()
	await _snap(name + "_3_low")
	# a close look at one of the board's rock hexes (shapes and the rock kind's material, under the battle's light)
	var rk := ""
	var best := 1e9
	for k in b.V.get("terrain", {}):
		if str(b.V["terrain"][k]) == "rock":
			var qr: PackedStringArray = str(k).split(",")
			var pw: Vector3 = b.board.hex_world(int(qr[0]), int(qr[1]))
			if pw.length() < best:
				best = pw.length()
				rk = k
	if rk != "":
		var qr2: PackedStringArray = rk.split(",")
		cam.t = b.board.hex_world(int(qr2[0]), int(qr2[1]))
		cam.b = 1.05
		cam.r = 62.0
		cam.a = home["a"] + 0.5
		cam.snap()
		await _settle()
		await _snap(name + "_4_rocks_close")
	if args.has("bench"):
		cam.a = home["a"]
		cam.b = home["b"]
		cam.r = home["r"]
		cam.t = home["t"]
		cam.snap()
		await _settle()
		var secs := float(args["bench"]) if str(args["bench"]) != "true" else 10.0
		var ms: Array = []
		var t_start := Time.get_ticks_usec()
		var last := t_start
		while (Time.get_ticks_usec() - t_start) / 1e6 < secs:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			ms.append((now - last) / 1000.0)
			last = now
			# a slow orbit and a zoom breath, so every layer of the world passes through the view
			var u := (now - t_start) / 1e6 / secs
			cam.a = home["a"] + sin(u * TAU) * 0.9
			cam.r = home["r"] * (1.0 + 1.2 * (0.5 - 0.5 * cos(u * TAU)))
		ms.sort()
		var avg := 0.0
		for m in ms:
			avg += m
		avg /= maxf(1.0, ms.size())
		var n1: int = maxi(1, int(ms.size() * 0.01))
		var low := 0.0
		for k in n1:
			low += ms[ms.size() - 1 - k]
		low /= n1
		bench[name] = {"avg_ms": snappedf(avg, 0.01), "low1_ms": snappedf(low, 0.01), "worst_ms": snappedf(ms[ms.size() - 1], 0.01), "frames": ms.size(), "build_ms": snappedf(t_build, 0.1)}
	b.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


# R78 Q18: one capture per stage of the finale dawn, from the default battle camera, then a wide shot at full dawn.
func _finale(b, name: String, home: Dictionary) -> void:
	var w = b.world
	if w == null or not w.has_method("finale_stage"):
		push_error("finale capture: the battle world has no finale_stage")
		return
	var cam = b.cam
	cam.a = home["a"]
	cam.b = home["b"]
	cam.r = home["r"]
	cam.t = home["t"]
	cam.snap()
	for i in 6:
		w.finale_stage(i)
		await _settle()
		await _snap("%s_finale_%d_of_6" % [name, i + 1])
	w.finale_stage(5)
	cam.r = 640.0
	cam.t = Vector3.ZERO
	cam.snap()
	await _settle()
	await _snap(name + "_finale_wide")


# the board look trial: every look on the same battle, a move hex two or three out hovered so the planned-move state shows
func _looks(b, name: String, home: Dictionary) -> void:
	var cam = b.cam
	var hk := ""
	var u: Dictionary = b._sel_unit() if b.has_method("_sel_unit") else {}
	if not u.is_empty():
		var ks: Array = b.reach_map.keys()
		ks.sort()
		var best := -1
		for k in ks:
			var qr: PackedStringArray = str(k).split(",")
			var d: int = b.board._hdist(int(qr[0]), int(qr[1]), int(u["q"]), int(u["r"]))
			if d <= 3 and d > best:
				best = d
				hk = k
	print("[world_shots] %s: selected %s, hover %s, %d move hexes" % [name, str(u.get("id", "?")), hk, b.reach_map.size()])
	for l in str(args["looks"]).split(",", false):
		var look := "cine" if l == "tac" else l
		BL.set_look(look, false)
		BL.tactical = l == "tac"
		b.board.apply_look(false)
		if hk != "":
			var qr2: PackedStringArray = hk.split(",")
			b.hover = Vector2i(int(qr2[0]), int(qr2[1]))
			b.board.set_hover(int(qr2[0]), int(qr2[1]))
			b._overlay()
		cam.a = home["a"]
		cam.b = home["b"]
		cam.r = home["r"]
		cam.t = home["t"]
		cam.snap()
		await _settle()
		await _snap("%s_%s_1_default" % [name, l])
		cam.r = 640.0
		cam.t = Vector3.ZERO
		cam.snap()
		await _settle()
		await _snap("%s_%s_2_zoomed_out" % [name, l])
		# close over the ship that is up (where the grid, the footprint and the terrain meet)
		if not u.is_empty():
			cam.t = b.board.hex_world(int(u["q"]), int(u["r"]))
			cam.r = 120.0
			cam.b = home["b"]
			cam.snap()
			await _settle()
			await _snap("%s_%s_3_close" % [name, l])
		# board look step 2 (--terrain): close over the nearest hex of each kind of natural terrain the map has, from the
		# battle camera's angle (the gas, the lightning, the wrecks)
		if args.has("terrain"):
			for kind in ["neb", "storm", "debris"]:
				var tk := ""
				var tb := 1e9
				for k in b.V.get("terrain", {}):
					if str(b.V["terrain"][k]) == kind:
						var qr3: PackedStringArray = str(k).split(",")
						var pw: Vector3 = b.board.hex_world(int(qr3[0]), int(qr3[1]))
						if pw.length() < tb:
							tb = pw.length()
							tk = k
				if tk != "":
					var qr4: PackedStringArray = tk.split(",")
					cam.t = b.board.hex_world(int(qr4[0]), int(qr4[1]))
					cam.r = 95.0
					cam.b = home["b"]
					cam.a = home["a"]
					cam.snap()
					await _settle()
					await _snap("%s_%s_4_%s" % [name, l, kind])
		if args.has("bench"):
			cam.a = home["a"]
			cam.b = home["b"]
			cam.r = home["r"]
			cam.t = home["t"]
			cam.snap()
			await _settle()
			bench["%s_%s" % [name, l]] = await _orbit(cam, home, float(args["bench"]) if str(args["bench"]) != "true" else 8.0)
	if b.world != null:
		print("[world_shots] %s: %s" % [name, "; ".join(b.world.notes)])
	BL.set_look("today", false)


# Issue #230 motion capture: each view held still, frames at fixed wall-clock steps (the shaders run on TIME), one
# contact sheet and one first-to-last difference image per view.
func _motion(b, name: String, home: Dictionary) -> void:
	var cam = b.cam
	var secs := float(args["motion"]) if str(args["motion"]) != "true" else 30.0
	# Player window settings can override the command line while the battle loads. Capture at the requested size.
	if DisplayServer.get_name() != "headless":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(1920, 1080)
		await _settle()
	cam.input_enabled = false
	b.set_process_unhandled_input(false)
	var every := maxf(0.5, float(args.get("every", "5")))
	var tag := str(args.get("tag", "shipped"))
	BL.set_look("cine", false)
	BL.tactical = false
	b.board.apply_look(false)
	var views: Array = []
	for kind in ["debris", "neb", "storm"]:
		var tk := ""
		var tb := 1e9
		for k in b.V.get("terrain", {}):
			if str(b.V["terrain"][k]) == kind:
				var qr: PackedStringArray = str(k).split(",")
				var pw: Vector3 = b.board.hex_world(int(qr[0]), int(qr[1]))
				if pw.length() < tb:
					tb = pw.length()
					tk = k
		if tk != "":
			var qr2: PackedStringArray = tk.split(",")
			views.append([kind, b.board.hex_world(int(qr2[0]), int(qr2[1])), 95.0, home["b"]])
	# low over the board, as the _3_low shot: the edge scatter and the deep field (AS10's two fields) fill the far half
	views.append(["fields", home["t"], 260.0, 1.32])
	print("[world_shots] %s motion: tag %s, look cine, %d views, %.0f s each, a frame every %.1f s, VS_TUMBLE=%s VS_ROCK_TUMBLE=%s" % [
		name, tag, views.size(), secs, every, OS.get_environment("VS_TUMBLE"), OS.get_environment("VS_ROCK_TUMBLE")])
	for v in views:
		cam.a = home["a"]
		cam.b = v[3]
		cam.r = v[2]
		cam.t = v[1]
		cam.snap()
		await _settle()
		var base := "%s_%s_cine_m_%s" % [name, tag, v[0]]
		var locked: Transform3D = cam.global_transform
		var frames: Array = []
		var t0 := Time.get_ticks_msec()
		var k := 0
		while true:
			var due := t0 + int(k * every * 1000.0)
			while Time.get_ticks_msec() < due:
				await get_tree().process_frame
			if not cam.global_transform.is_equal_approx(locked):
				push_error("Motion capture stopped: camera moved during " + base)
				get_tree().quit(1)
				return
			var img: Image = await _grab()
			if img != null:
				if img.get_size() != Vector2i(1920, 1080):
					push_error("Motion capture stopped: expected 1920x1080, got " + str(img.get_size()))
					get_tree().quit(1)
					return
				frames.append(img)
			k += 1
			if k * every > secs + 0.001:
				break
		print("[world_shots] %s: %d frames over %.1f s" % [base, k, (Time.get_ticks_msec() - t0) / 1000.0])
		if frames.size() > 1:
			_sheet(frames, out.path_join(base + "_sheet.jpg"))
			_diff(frames[0], frames[frames.size() - 1], out.path_join(base + "_diff.jpg"))
			preload("res://tools/picture_provenance.gd").save_jpg((frames[0] as Image), out.path_join(base + "_first.jpg"), 0.92, preload("res://tools/picture_provenance.gd").capture_stage())
	BL.set_look("today", false)


# the current frame, or null when headless (nothing is drawn)
func _grab() -> Image:
	if DisplayServer.get_name() == "headless":
		await get_tree().process_frame
		return null
	if PG.stop_if_any():
		return null
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()


# frames in a grid of three columns, each a third of the screen's width
func _sheet(frames: Array, path: String) -> void:
	var f0: Image = frames[0]
	var w := f0.get_width() / 3
	var h := f0.get_height() / 3
	var rows := int(ceil(frames.size() / 3.0))
	var sheet := Image.create(w * 3 + 8, h * rows + 4 * (rows - 1) + 4, false, Image.FORMAT_RGB8)
	sheet.fill(Color(0.5, 0.5, 0.5))
	for i in frames.size():
		var im: Image = (frames[i] as Image).duplicate()
		im.convert(Image.FORMAT_RGB8)
		im.resize(w, h, Image.INTERPOLATE_BILINEAR)
		sheet.blit_rect(im, Rect2i(0, 0, w, h), Vector2i((i % 3) * (w + 4), (i / 3) * (h + 4)))
	preload("res://tools/picture_provenance.gd").save_jpg(sheet, path, 0.92, preload("res://tools/picture_provenance.gd").capture_stage())
	print("[world_shots] ", path)


# |last - first| per pixel at half size, times 6, so slow tumble and drift show as light on black
func _diff(a: Image, z: Image, path: String) -> void:
	var w := a.get_width() / 2
	var h := a.get_height() / 2
	var ia: Image = a.duplicate()
	var iz: Image = z.duplicate()
	for im in [ia, iz]:
		(im as Image).convert(Image.FORMAT_RGB8)
		(im as Image).resize(w, h, Image.INTERPOLATE_BILINEAR)
	var d := Image.create(w, h, false, Image.FORMAT_RGB8)
	var moved := 0
	for y in h:
		for x in w:
			var ca := ia.get_pixel(x, y)
			var cz := iz.get_pixel(x, y)
			var dc := Color(minf(1.0, absf(ca.r - cz.r) * 6.0), minf(1.0, absf(ca.g - cz.g) * 6.0), minf(1.0, absf(ca.b - cz.b) * 6.0))
			if dc.r + dc.g + dc.b > 0.3:
				moved += 1
			d.set_pixel(x, y, dc)
	preload("res://tools/picture_provenance.gd").save_jpg(d, path, 0.92, preload("res://tools/picture_provenance.gd").capture_stage())
	print("[world_shots] %s (%.2f%% of pixels changed)" % [path, 100.0 * moved / float(w * h)])


# a slow orbit and a zoom breath for S seconds: frame times (average, 1% low, worst)
func _orbit(cam, home: Dictionary, secs: float) -> Dictionary:
	var ms: Array = []
	var t_start := Time.get_ticks_usec()
	var last := t_start
	while (Time.get_ticks_usec() - t_start) / 1e6 < secs:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		ms.append((now - last) / 1000.0)
		last = now
		var u := (now - t_start) / 1e6 / secs
		cam.a = home["a"] + sin(u * TAU) * 0.9
		cam.r = home["r"] * (1.0 + 1.2 * (0.5 - 0.5 * cos(u * TAU)))
	ms.sort()
	var avg := 0.0
	for m in ms:
		avg += m
	avg /= maxf(1.0, ms.size())
	var n1: int = maxi(1, int(ms.size() * 0.01))
	var low := 0.0
	for k in n1:
		low += ms[ms.size() - 1 - k]
	low /= n1
	return {"avg_ms": snappedf(avg, 0.01), "low1_ms": snappedf(low, 0.01), "worst_ms": snappedf(ms[ms.size() - 1], 0.01), "frames": ms.size()}


func _settle() -> void:
	for k in 45:
		await get_tree().process_frame


func _snap(n: String) -> void:
	if DisplayServer.get_name() == "headless":
		print("[world_shots] (headless) ", n)
		return
	if PG.stop_if_any():
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var p := out.path_join(n + (".png" if args.has("png") else ".jpg"))
	if args.has("png"):
		preload("res://tools/picture_provenance.gd").save_png(img, p, preload("res://tools/picture_provenance.gd").capture_stage())
	else:
		preload("res://tools/picture_provenance.gd").save_jpg(img, p, 0.92, preload("res://tools/picture_provenance.gd").capture_stage())
	print("[world_shots] ", p)
