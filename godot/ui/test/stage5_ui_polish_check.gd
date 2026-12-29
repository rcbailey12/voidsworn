extends SceneTree
## Issue 5055 (STAGE5B-UI-POLISH-COMFORT-PERF): headless verification of:
## 1. fleet_manifest.gd chooser() ScrollContainer staying strictly inside workspace when faction headings wrap (extra_y > 10).
## 2. t3_kit.gd AC-01 reduce_flashing_for() helper + force_reduce_flashing test hook guarding _make_scan and _refuse_mark.
## 3. campaign_ui.gd Firing arcs Help color key including rockets with torpedoes under the 340-char cap.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const FleetManifest := preload("res://ui/campaign/fleet_manifest.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")


class ErrorCapture extends Logger:
	var lines: Array[String] = []

	func _log_error(fn: String, _file: String, _line: int, code: String, rationale: String, _ed: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
		var msg := rationale if rationale != "" else code
		if kind != Logger.ERROR_TYPE_WARNING and not msg.begins_with("placeholder hull: "):
			lines.append("%s: %s" % [fn, msg])


var errors := ErrorCapture.new()
var C: Campaign
var ui: UI
var story: Story
var checks := 0
var fails := 0


func _init() -> void:
	OS.add_logger(errors)
	Guard.arm(self, "stage5_ui_polish_check", 90.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		printerr("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _until(done: Callable, limit_ms := 3000) -> bool:
	var began := Time.get_ticks_msec()
	while not done.call():
		if Time.get_ticks_msec() - began > limit_ms:
			return false
		await process_frame
	return true


func _orphans() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	C = Campaign.new()
	var err: String = C.load_tables()
	check(err == "", "campaign tables load (%s)" % err)
	if err != "":
		OS.remove_logger(errors)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	story = Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui = UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	await _frames(3)
	var base_orphans := _orphans()

	await _check_fleet_manifest_chooser()
	await _check_firing_arcs_help_copy()

	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	ui.queue_free()
	story.queue_free()
	await _frames(5)

	await _check_t3_reduce_flashing()

	T3.clear_static()
	StaticCaches.clear_all()
	await _frames(2)
	var end_orphans := _orphans()
	check(end_orphans <= base_orphans, "zero orphan node leaks (%d -> %d)" % [base_orphans, end_orphans])
	check(errors.lines.is_empty(), "zero engine errors (%d: %s)" % [errors.lines.size(), "; ".join(errors.lines.slice(0, 3))])
	OS.remove_logger(errors)
	print("stage5_ui_polish_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _check_fleet_manifest_chooser() -> void:
	C.RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	var adm := ""
	for id: Variant in C.ADMIRALS.keys():
		var row: Dictionary = C.ADMIRALS[id]
		if str(row.get("fac", "")) == "hullbreakers":
			adm = str(id)
			break
	check(adm != "", "found hullbreakers admiral for fleet_manifest chooser check")
	if adm == "":
		return
	C.META["admirals"][adm] = true
	C.rng.rnd_seed(5055)
	C.newRun(adm, "hullbreakers")
	C.modal_d = null
	C.RUN["inventory"] = ["prow", "auspex"]

	for cfg: Array in [[Vector2i(1920, 1080), 1.0], [Vector2i(1920, 1080), 1.3], [Vector2i(1280, 1024), 1.3]]:
		await _assert_chooser_bounds(cfg[0] as Vector2i, float(cfg[1]), false)

	var verb_row: Dictionary = C.FAC_VERBS["hullbreakers"]
	var orig_name: String = str(verb_row["n"])
	verb_row["n"] = "Shake down the outer convoy lanes and salvage lanes"
	for cfg: Array in [[Vector2i(1920, 1080), 1.3], [Vector2i(1280, 1024), 1.3]]:
		await _assert_chooser_bounds(cfg[0] as Vector2i, float(cfg[1]), true)
	verb_row["n"] = orig_name

	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	ui._rescale()
	await _frames(2)


func _assert_chooser_bounds(sz: Vector2i, sc_player: float, expect_wrap: bool) -> void:
	root.size = sz
	UiScale.set_player(sc_player)
	ui._rescale()
	C.fleetScreen("")
	await _frames(4)
	var fm: FleetManifest = ui.fleet_manifest as FleetManifest
	var tag := "FL5 chooser %dx%d@%.1fx%s" % [sz.x, sz.y, sc_player, " (wrapped)" if expect_wrap else ""]
	check(fm != null and fm.workspace != null and fm.primary != null, tag + ": manifest workspace and DONE ready")
	if fm == null or fm.workspace == null or fm.primary == null:
		return
	var extra_y: float = fm.workspace.position.y / maxf(fm.k, 0.001) - 216.0
	if expect_wrap:
		var legacy_end_y: float = (120.0 + (fm.height - 460.0)) * fm.k
		check(extra_y > 10.0 and legacy_end_y > fm.workspace.size.y + 1.0,
			tag + ": wrapped heading triggers extra_y > 10 (extra_y=%.1f, legacy_end=%.1f > ws=%.1f)" % [extra_y, legacy_end_y, fm.workspace.size.y])
	for m: String in ["hold", "doctrine"]:
		fm.mode(m)
		await _frames(2)
		var sc: ScrollContainer = fm.workspace.find_child("ChooserScroll", false, false) as ScrollContainer
		check(sc != null, "%s [%s]: ChooserScroll created" % [tag, m])
		if sc == null:
			continue
		var ws_r: Rect2 = fm.workspace.get_global_rect()
		var sc_r: Rect2 = sc.get_global_rect()
		var done_r: Rect2 = fm.primary.get_global_rect()
		check(sc.size.y > 0.0 and sc.position.y + sc.size.y <= fm.workspace.size.y + 0.5,
			"%s [%s]: scroll local bottom %.1f fits in workspace %.1f" % [tag, m, sc.position.y + sc.size.y, fm.workspace.size.y])
		check(sc_r.end.y <= ws_r.end.y + 0.5 and sc_r.end.y < done_r.position.y,
			"%s [%s]: scroll global end %.1f stays in workspace %.1f and above DONE %.1f" % [tag, m, sc_r.end.y, ws_r.end.y, done_r.position.y])


func _check_firing_arcs_help_copy() -> void:
	var found_body := ""
	for entry: Array in UI.HELP:
		if str(entry[0]) == "Firing arcs":
			found_body = str(entry[1])
			break
	check(found_body != "", "UI.HELP contains Firing arcs entry")
	check(found_body.contains("amber for torpedoes and rockets"),
		"Firing arcs Help key includes rockets with torpedoes (%s)" % found_body)
	check(found_body.length() <= 340,
		"Firing arcs Help key stays under 340 chars (%d)" % found_body.length())
	var ascii_ok := true
	for i in found_body.length():
		if found_body.unicode_at(i) > 127:
			ascii_ok = false
			break
	check(ascii_ok, "Firing arcs Help key is pure ASCII")

	C.helpScreen()
	ui._select_help("Firing arcs")
	await _frames(4)
	var parts := PackedStringArray()
	for node: Node in ui.page_box.find_children("*", "Label", true, false):
		var lbl: Label = node as Label
		parts.append(lbl.text)
	var rendered := " ".join(parts)
	check(rendered.contains("amber for torpedoes and rockets"),
		"live Help screen renders updated Firing arcs rockets color key")


func _check_t3_reduce_flashing() -> void:
	var detached := Control.new()
	check(not T3.reduce_flashing_for(detached), "reduce_flashing_for defaults false off-tree")
	T3.force_reduce_flashing = true
	check(T3.reduce_flashing_for(detached), "force_reduce_flashing=true forces true")
	check(not T3.reduce_flashing_for(detached, false), "explicit rf=false overrides force_reduce_flashing")
	T3.force_reduce_flashing = false
	check(not T3.reduce_flashing_for(detached), "force_reduce_flashing=false forces false")
	check(T3.reduce_flashing_for(detached, true), "explicit rf=true overrides force_reduce_flashing")
	T3.clear_static()
	check(T3.force_reduce_flashing == null, "clear_static resets force_reduce_flashing to null")
	detached.free()

	var stage := Control.new()
	stage.name = "Stage5FlashStage"
	stage.size = Vector2(1920, 1080)
	root.add_child(stage)

	var s := GDScript.new()
	s.source_code = "extends Node\nvar settings := {\"reduce_motion\": false, \"reduce_flashing\": true}\n"
	s.reload()
	var main := Node.new()
	main.set_script(s)
	main.name = "Main"
	root.add_child(main)

	var p := PanelContainer.new()
	T3.frame(p, T3.IDENTITY, 1.0)
	p.position = Vector2(200, 300)
	p.size = Vector2(320, 180)
	stage.add_child(p)

	var box := VBoxContainer.new()
	box.position = Vector2(600, 300)
	box.size = Vector2(320, 180)
	stage.add_child(box)
	var cp := PanelContainer.new()
	T3.frame(cp, T3.IDENTITY, 1.0)
	cp.custom_minimum_size = Vector2(320, 180)
	box.add_child(cp)

	var btn := Button.new()
	btn.text = "Blocked"
	T3.button(btn, 1.0)
	btn.disabled = true
	btn.position = Vector2(400, 560)
	btn.size = Vector2(180, 44)
	stage.add_child(btn)
	await _frames(2)

	check(T3.reduce_flashing_for(p) and not T3.reduce_motion_for(p),
		"reduce_flashing_for reads /root/Main.settings['reduce_flashing']")

	# 1. reduce_flashing ON: enter() and enter_offset() keep calm detent drop but suppress T3Scan ember sweep.
	var home := p.position
	var tw1 := T3.enter(p, 1.0, false)
	check(tw1 != null and not p.has_meta("t3_scan") and p.get_node_or_null("T3Scan") == null,
		"enter() under reduce_flashing keeps detent tween and suppresses T3Scan sweep")
	var tw2 := T3.enter_offset(cp, 1.0, false, true)
	check(tw2 != null and not cp.has_meta("t3_scan") and cp.get_node_or_null("T3Scan") == null,
		"enter_offset() under reduce_flashing keeps detent tween and suppresses T3Scan sweep")
	check(await _until(func() -> bool: return not p.has_meta("t3_motion") and not cp.has_meta("t3_motion")),
		"enter() and enter_offset() under reduce_flashing settle cleanly")
	check(p.position == home and p.get_meta("t3_state", &"") == &"entered",
		"enter() under reduce_flashing settles at home in entered state")
	check(not cp.offset_transform_enabled and cp.get_meta("t3_state", &"") == &"entered",
		"enter_offset() under reduce_flashing clears offset transform in entered state")

	# 2. reduce_flashing ON + reduce_motion OFF: refuse() suppresses bright red T3Refused flash while keeping calm shake.
	T3.refuse(btn, false)
	var mark_on := btn.get_node_or_null("T3Refused") as Node2D
	check(not btn.has_meta("t3_refuse") and (mark_on == null or not mark_on.visible),
		"refuse() under reduce_flashing suppresses bright red T3Refused flash")
	check(btn.has_meta("t3_ot_tween"),
		"refuse() under reduce_flashing (reduce_motion=false) keeps non-flashing horizontal shake")
	check(await _until(func() -> bool: return not btn.has_meta("t3_ot_tween")),
		"refuse() horizontal shake completes cleanly")
	check(not btn.offset_transform_enabled and btn.offset_transform_position == Vector2.ZERO,
		"refuse() horizontal shake returns button exactly home")

	# 3. reduce_flashing ON + reduce_motion ON: neither flash nor shake runs.
	T3.refuse(btn, true)
	check(not btn.has_meta("t3_refuse") and not btn.has_meta("t3_ot_tween"),
		"refuse() with both reduce_flashing and reduce_motion suppresses flash and shake")

	# 4. reduce_flashing OFF: T3Scan and T3Refused work normally again, and toggling reduce_flashing ON cancels active mark.
	main.settings["reduce_flashing"] = false
	check(not T3.reduce_flashing_for(p), "reduce_flashing_for reflects setting turned off")
	var tw3 := T3.enter(p, 1.0, false)
	var scan_live: Variant = p.get_meta("t3_scan", null)
	check(tw3 != null and scan_live != null and is_instance_valid(scan_live),
		"enter() with reduce_flashing=false restores T3Scan sweep")
	var tw4 := T3.enter_offset(cp, 1.0, false, true)
	var scan_off: Variant = cp.get_meta("t3_scan", null)
	check(tw4 != null and scan_off != null and is_instance_valid(scan_off),
		"enter_offset() with reduce_flashing=false restores T3Scan sweep")
	check(await _until(func() -> bool: return not p.has_meta("t3_motion") and not cp.has_meta("t3_motion")),
		"enter() and enter_offset() with reduce_flashing=false finish and clear scan")
	check(not p.has_meta("t3_scan") and not cp.has_meta("t3_scan"),
		"T3Scan cleaned up after enter completion")

	T3.refuse(btn, true)
	var mark_off := btn.get_node_or_null("T3Refused") as Node2D
	check(btn.has_meta("t3_refuse") and mark_off != null and mark_off.visible,
		"refuse() with reduce_flashing=false shows T3Refused mark")
	main.settings["reduce_flashing"] = true
	T3.refuse(btn, true)
	check(not btn.has_meta("t3_refuse") and not mark_off.visible,
		"switching reduce_flashing ON cancels and hides an active T3Refused mark")

	T3.force_reduce_motion = null
	T3.force_reduce_flashing = null
	btn.queue_free()
	p.queue_free()
	box.queue_free()
	stage.queue_free()
	main.queue_free()
	await _frames(4)
