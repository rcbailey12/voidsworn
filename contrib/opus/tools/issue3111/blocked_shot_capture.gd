extends SceneTree
# Issue 3111 run 2: Ryan's station-blocked shot (Dec 6 playtest shots 5 and 6) as two in-game stills. It loads test
# scenario s983_station_plain (the R314 station map: the big station blocks every hex within 2 of its centre), puts
# the player fleet on one side of the station and an enemy tucked against its far edge, selects a player ship whose
# line to that enemy crosses the station, and hovers the enemy so the whole station body is outlined (subtle alpha),
# the on-line station hexes are stronger deeper burnt-orange alpha rims, and the hover tip names the blocker. Saves 01_game_cam.png (the battle's
# own camera, framed between the two ships) and 02_cam26.png (look_bench's camera 26 on the same midpoint), plus
# blocked_shot.txt with the blocker facts, inspected blocker_highlights mesh/material counts, and PASS or FAIL.
# Run on the PC with installed hulls (a window, not headless), from the repo root:
#   godot --path godot --script <abs path>/contrib/opus/tools/issue3111/blocked_shot_capture.gd -- --out <abs dir>
# Optional: --quality high|max (default max). Exits 0 on PASS, 1 on FAIL.

const BATTLE := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const PROV := preload("res://tools/picture_provenance.gd")


class Cap extends "res://scenes/battle/battle.gd":
	var blocked_id := ""

	func start_default() -> void:
		var a = API.new()
		var e: String = a.load_rules()
		if e != "":
			_stop_before_battle(e)
			return
		a.interactive_deployment = false
		a.new_battle_scenario("s983_station_plain", 98322)
		var R = a.R
		var c: Dictionary = R.TERRAIN_META["station"]
		var cq := int(c.q); var cr := int(c.r)
		# the player fleet west of the station, the first enemy hugging its east edge, the rest out of the way to the south
		var spots := [[cq - 4, cr + 3], [cq - 5, cr + 3], [cq - 4, cr + 4], [cq - 5, cr + 4]]
		var i := 0
		for u in R.alive("player"):
			if R.jt(u.get("isSq")): continue
			var s: Array = spots[mini(i, spots.size() - 1)]
			u.merge({"q": s[0], "r": s[1], "facing": 0, "hexMoved": 0}, true)
			i += 1
		var foes: Array = R.alive("enemy").filter(func(x): return not R.jt(x.get("isSq")))
		foes[0].merge({"q": cq + 2, "r": cr - 1, "facing": 3, "hexMoved": 0}, true)
		blocked_id = str(foes[0]["id"])
		var far := [[cq + 3, cr + 3], [cq + 1, cr + 5]]
		for j in range(1, foes.size()):
			var s: Array = far[mini(j - 1, far.size() - 1)]
			foes[j].merge({"q": s[0], "r": s[1], "facing": 3, "hexMoved": 0}, true)
		a.set_undo(true)
		begin_with(a)


var b: Cap
var out := ""
var lines: Array = []
var fails := 0
var saved_stills: Array = []


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	for k in a.size():
		if a[k] == "--out" and k + 1 < a.size(): out = a[k + 1]
		if a[k] == "--verify-sidecar" and k + 1 < a.size():
			var png := a[k + 1]
			var ok := valid_provenance_sidecar(png + ".provenance.json", png)
			print("[blocked-shot] ", "PASS " if ok else "FAIL ", "provenance sidecar check for ", png)
			quit(0 if ok else 1)
			return
	if out == "":
		printerr("usage: -- --out <abs dir> | -- --verify-sidecar <abs png>")
		quit(2)
		return
	var mk_err := DirAccess.make_dir_recursive_absolute(out)
	if mk_err != OK and not DirAccess.dir_exists_absolute(out):
		printerr("[blocked-shot] FAIL could not create output dir %s: %s" % [out, error_string(mk_err)])
		quit(1)
		return
	_run.call_deferred()


func _note(ok: bool, what: String) -> void:
	lines.append(("PASS  " if ok else "FAIL  ") + what)
	if not ok: fails += 1
	print("[blocked-shot] ", "PASS " if ok else "FAIL ", what)


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _nonempty_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var sz := f.get_length()
	f.close()
	return sz > 0


static func _file_sha256(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return ""
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	return h.finish().hex_encode()


# Codex on PR 3653: verify the closed provenance sidecar parses as a complete JSON object with all required
# picture_provenance.gd fields and an image_sha256 matching the saved PNG bytes on disk.
static func valid_provenance_sidecar(sidecar_path: String, png_path: String) -> bool:
	if not FileAccess.file_exists(sidecar_path) or not FileAccess.file_exists(png_path):
		return false
	var f := FileAccess.open(sidecar_path, FileAccess.READ)
	if f == null:
		return false
	var raw := f.get_as_text()
	var read_err := f.get_error()
	f.close()
	if (read_err != OK and read_err != ERR_FILE_EOF) or raw.strip_edges().is_empty():
		return false
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return false
	var doc := parsed as Dictionary
	if int(doc.get("schema", 0)) != 1:
		return false
	for key in ["picture_name", "stage", "date", "source_commit", "stamp_template_sha256", "image_sha256"]:
		var v: Variant = doc.get(key)
		if not (v is String) or str(v).strip_edges().is_empty():
			return false
	if str(doc["picture_name"]) != png_path.get_file():
		return false
	if str(doc["stage"]) not in PROV.STAGES:
		return false
	var sources: Variant = doc.get("sources")
	if not (sources is Array) or (sources as Array).is_empty():
		return false
	for s in sources as Array:
		if not (s is Dictionary):
			return false
		if not (s.get("source_commit") is String) or str(s.get("source_commit")).strip_edges().is_empty():
			return false
		if not (s.get("stage") is String) or str(s.get("stage")) not in PROV.STAGES:
			return false
	for arr_key in ["stamp_box", "strip_size", "covered_pixels", "strip_sha256"]:
		var av: Variant = doc.get(arr_key)
		if not (av is Array) or (av as Array).is_empty():
			return false
	if (doc["stamp_box"] as Array).size() != 4 or (doc["strip_size"] as Array).size() != 2:
		return false
	var png_sha := _file_sha256(png_path)
	if png_sha.is_empty() or str(doc["image_sha256"]) != png_sha:
		return false
	return true


# Artoo on PR 3161; Ryan Dec 11 polish: inspect the actual blocker_highlights scene nodes, meshes, and materials
# instead of trusting API counts alone (softened burnt-orange alpha/width hierarchy, zero depth writes, priority order).
static func inspect_blocker_highlights(root_node: Node3D) -> Dictionary:
	var stats := {
		"total": 0, "on_line": 0, "faint_area": 0, "other": 0, "bad_segments": 0,
		"line_alpha": -1.0, "area_alpha": -1.0, "line_width": -1.0, "area_width": -1.0,
		"line_priority": -999, "area_priority": 999, "hue_ok": true,
	}
	if not is_instance_valid(root_node):
		return stats
	var base_rgb := Vector3(-1.0, -1.0, -1.0)
	for child in root_node.get_children():
		stats["total"] += 1
		var segs := child.get_children()
		if segs.size() != 6:
			stats["other"] += 1
			stats["bad_segments"] += absi(6 - segs.size())
			continue
		var line_ok := true
		var faint_ok := true
		var seg_alpha := -1.0
		var seg_width := -1.0
		var seg_prio := 0
		for seg in segs:
			if not (seg is MeshInstance3D):
				line_ok = false; faint_ok = false; stats["bad_segments"] += 1; continue
			var mi := seg as MeshInstance3D
			var box := mi.mesh as BoxMesh
			var mat := mi.material_override as StandardMaterial3D
			if box == null or mat == null or not mat.emission_enabled or mat.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED or mat.no_depth_test:
				line_ok = false; faint_ok = false; stats["bad_segments"] += 1; continue
			var c: Color = mat.albedo_color
			var rgb := Vector3(c.r, c.g, c.b)
			if base_rgb.x < 0.0:
				base_rgb = rgb
			elif not base_rgb.is_equal_approx(rgb):
				stats["hue_ok"] = false
			if not (c.r <= 0.85 and c.r >= 0.55 and c.r > c.g and c.g > c.b and c.b >= 0.0):
				stats["hue_ok"] = false
			var alpha_clean := mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and mat.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED
			var is_line := alpha_clean and c.a >= 0.65 and c.a <= 0.85 and absf(box.size.x - 0.56) < 0.02 and mat.render_priority >= 1
			var is_faint := alpha_clean and c.a >= 0.18 and c.a <= 0.35 and absf(box.size.x - 0.34) < 0.02 and mat.render_priority == 0
			if not is_line: line_ok = false
			if not is_faint: faint_ok = false
			seg_alpha = c.a
			seg_width = box.size.x
			seg_prio = mat.render_priority
		if line_ok:
			stats["on_line"] += 1
			stats["line_alpha"] = seg_alpha
			stats["line_width"] = seg_width
			stats["line_priority"] = seg_prio if stats["line_priority"] == -999 else mini(stats["line_priority"], seg_prio)
		elif faint_ok:
			stats["faint_area"] += 1
			stats["area_alpha"] = seg_alpha
			stats["area_width"] = seg_width
			stats["area_priority"] = seg_prio if stats["area_priority"] == 999 else maxi(stats["area_priority"], seg_prio)
		else:
			stats["other"] += 1
	return stats


func _idle() -> void:
	var t0 := Time.get_ticks_msec()
	while (b.busy or b.warming or b._threat_busy or b.thinking or b.ending or b.opening) and not b.ended:
		await process_frame
		if Time.get_ticks_msec() - t0 > 180000: return
	for i in 3: await process_frame


func _save(name: String) -> bool:
	if _is_headless():
		lines.append("INFO  headless check: %s skipped (no images expected)" % name)
		print("[blocked-shot] (headless, no images expected) ", name)
		return true
	await create_timer(0.8).timeout
	await RenderingServer.frame_post_draw
	var tex := root.get_texture()
	var img := tex.get_image() if tex != null else null
	var p := out.path_join(name)
	if img == null or img.is_empty():
		_note(false, "captured non-empty viewport image for %s" % name)
		return false
	var err: Error = PROV.save_png(img, p, PROV.capture_stage())
	var png_ok := err == OK and _nonempty_file(p)
	var sidecar_ok := valid_provenance_sidecar(p + ".provenance.json", p)
	var ok := png_ok and sidecar_ok
	_note(ok, "saved %s and provenance sidecar (err=%s, png=%s, sidecar=%s)" % [name, error_string(err), str(png_ok), str(sidecar_ok)])
	if ok:
		saved_stills.append(name)
		print("[blocked-shot] saved ", p)
	return ok


func _hover(q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b.board.set_hover(q, r)
	b._overlay()
	var sp: Vector2 = b.cam.unproject_position(b.board.hex_world(q, r))
	root.warp_mouse(sp)
	b.hud.show_tip(b._tip(), sp)


func _run() -> void:
	b = Cap.new()
	b.args["no-tips"] = true
	b.args["quality"] = "max"
	var a := OS.get_cmdline_user_args()
	for k in a.size():
		if a[k] == "--quality" and k + 1 < a.size(): b.args["quality"] = a[k + 1]
	root.add_child(b)
	while b.api == null or b.warming:
		await process_frame
	await _idle()
	await create_timer(2.0).timeout
	# whichever player ship is up: pick it, or the first one whose line to the hugging enemy crosses the station
	var tid := b.blocked_id
	var pick := ""
	for e in b.V["units"]:
		if e["side"] != "player" or e["dead"] or e["squadron"]: continue
		var lb: Array = b.api.line_blockers(b.api.unit(str(e["id"])), b.api.unit(tid))
		if lb.any(func(h): return str(h.kind) == "station"):
			if str(e["id"]) == b.sel or pick == "": pick = str(e["id"])
	_note(pick != "", "a player ship's line to %s crosses the station" % tid)
	if pick == "":
		_finish(); return
	if b.sel != pick:
		b.sel = pick
		b._refresh_ui()
		await _idle()
	var t: Dictionary = b.VU[tid]
	var mid: Vector3 = b._pos(tid).lerp(b._pos(b.sel), 0.5)
	b.cam.glide(mid, 0.3)
	await create_timer(1.0).timeout
	_hover(int(t["q"]), int(t["r"]))
	var lb2: Array = b._shot_blockers(t)
	var area: Array = b.api.blocker_area(lb2)
	var text: String = b._blocker_text(t)
	var tip: String = b._tip()
	var hl := inspect_blocker_highlights(b.board.blocker_highlights)
	lines.append("shooter %s (%s) at %s (%s); %d station hexes on the line, %d outlined (nodes: total=%d on_line=%d faint_area=%d other=%d bad_segs=%d line_a=%.2f area_a=%.2f line_w=%.2f area_w=%.2f)" % [
		b._name(b.sel), b.sel, b._name(tid), tid, lb2.size(), area.size(),
		hl["total"], hl["on_line"], hl["faint_area"], hl["other"], hl["bad_segments"],
		hl["line_alpha"], hl["area_alpha"], hl["line_width"], hl["area_width"]])
	lines.append("blocker text: " + text)
	_note(lb2.size() == 4 and area.size() == 19, "API reports 4 on-line station hexes and 19 station-body hexes (%d on-line, %d area)" % [lb2.size(), area.size()])
	_note(hl["total"] == 19 and hl["on_line"] == 4 and hl["faint_area"] == 15 and hl["other"] == 0 and hl["bad_segments"] == 0 and hl["line_alpha"] > hl["area_alpha"] and hl["line_width"] > hl["area_width"] and hl["line_priority"] > hl["area_priority"] and hl["hue_ok"],
		"blocker_highlights renders 4 softened burnt-orange on-line rims and 15 subtle area rims (total=%d on_line=%d faint=%d other=%d bad_segs=%d line_a=%.2f area_a=%.2f line_w=%.2f area_w=%.2f prio=%d>%d hue_ok=%s)" % [
			hl["total"], hl["on_line"], hl["faint_area"], hl["other"], hl["bad_segments"],
			hl["line_alpha"], hl["area_alpha"], hl["line_width"], hl["area_width"],
			hl["line_priority"], hl["area_priority"], str(hl["hue_ok"])])
	_note(text.begins_with("Blocked by the marked station.") and text.contains("whole outlined area"), "the blocker text names one station and its whole area")
	_note(tip.contains("station"), "the hover tip names the station")
	await _save("01_game_cam.png")
	# look_bench camera 26 on the same midpoint (bench/look_bench.gd _cam)
	b.cam.a = -PI / 2.0
	b.cam.b = 0.98
	b.cam.r = 26.0
	b.cam.t = Vector3(mid.x, 0, mid.z)
	b.cam.snap()
	await create_timer(0.5).timeout
	_hover(int(t["q"]), int(t["r"]))
	await _save("02_cam26.png")
	if not _is_headless():
		_note(saved_stills.size() == 2, "windowed run produced both required PNGs and provenance sidecars (%d/2)" % saved_stills.size())
	_finish()


func _finish() -> void:
	var mode_label := "mode: headless (no images expected)" if _is_headless() else "mode: windowed (2 PNGs and provenance sidecars required)"
	lines.append(mode_label)
	lines.append("%d checks, %d failed" % [lines.filter(func(l): return str(l).begins_with("PASS") or str(l).begins_with("FAIL")).size(), fails])
	var receipt := out.path_join("blocked_shot.txt")
	var body := "\n".join(PackedStringArray(lines)) + "\n"
	var write_ok := false
	var f := FileAccess.open(receipt, FileAccess.WRITE)
	if f != null:
		f.store_string(body)
		var err := f.get_error()
		f.close()
		write_ok = err == OK and FileAccess.file_exists(receipt) and FileAccess.get_file_as_string(receipt) == body
	if not write_ok:
		printerr("[blocked-shot] FAIL could not write receipt: ", receipt)
		fails += 1
	quit(1 if fails > 0 else 0)
