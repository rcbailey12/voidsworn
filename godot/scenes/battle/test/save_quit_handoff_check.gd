# Issue 1451 (Artoo on PR 1486): the battle scene's Save and quit hand-off, headless, on the real battle scene.
#   godot --headless --path godot --script res://scenes/battle/test/save_quit_handoff_check.gd
# A campaign fight plays in battle.tscn with round saves wired as main.play_api wires them. Two runs:
#   1. the write succeeds, and the fight is then won: the win is saved as the victory beat starts (issue 4590), the menu offers
#      "Save and quit to title"; choosing it ends the scene through _finish (the retire guard runs) with result save_quit; the
#      campaign leaves to the title with nothing paid yet; a cold load of the save text and Continue settle that win, once.
#   2. the write fails: the menu does not offer Save and quit; it names what Continue loads ("from the last checkpoint"), and
#      choosing it also ends through _finish without settling; Continue then opens the map checkpoint.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
var api = null
var fails := 0

class Probe extends "res://scenes/battle/battle.gd":
	var finished_via := ""
	func _finish(r: Dictionary) -> void:
		finished_via = "_finish"
		super._finish(r)

func _setup(run: Dictionary, cfg: Dictionary) -> Dictionary:
	api = API.new(); api.load_rules(); api.set_ai_level("veteran"); api.round_saves = true
	api.new_battle(run, cfg)
	return api.R.B

func _restore(sb: Dictionary) -> Dictionary:
	var a = API.new(); a.load_rules()
	var why: String = a.restore_round(Marshalls.base64_to_raw(sb["data"]), int(sb["size"]), str(sb["fp"]))
	if why != "": return {"error": why}
	a.round_saves = true; api = a
	return {"B": a.R.B, "run": a.R.RUN}

func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok: fails += 1

func _fresh() -> Variant:
	var C = Campaign.new(); C.load_tables(); C.persist_on = false; C.fixed_clock = true
	C.battle_mode = "external"; C.battle_setup = _setup; C.battle_restore = _restore
	return C

func _init() -> void:
	_go.call_deferred()

func _run(write_ok: bool) -> void:
	var tag := "write ok" if write_ok else "write fails"
	var C = _fresh()
	C.rng.rnd_seed(11); C.META = C.defaultMeta(); C.newRun("vex", "sunward", {})
	var node = C.RUN["map"]["cols"][0][0]
	for n in C.RUN["map"]["cols"][0]:
		if n["type"] == "battle": node = n
	C.mapScreen(); C.saveRun()   # the map checkpoint, as a player has it
	C.act("enterNode", node["id"])
	_check(C.pending_battle != null and api != null, "%s: the fight starts from the map" % tag)
	var b = load("res://scenes/battle/battle.tscn").instantiate()
	b.set_script(Probe)
	b.external = true; b.in_campaign = true; b.args["no-tips"] = true
	b.round_save_cb = func() -> bool:
		return C.save_battle_round(api.take_round_snapshot()) if write_ok else false
	root.add_child(b)
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	while (b.round_saved == 0 or b.busy or b.warming) and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	_check(b.round_saved >= 1, "%s: the scene handed round %d to the save" % [tag, b.round_saved])
	if write_ok:
		api.R._set_battle_end("win", "enemy_gone")
		b._end_flow()
		_check(b.ended and b.hud.endcard == null, "the victory beat has started but the end card is not up")
		_check(b.round_saved == 2 and C.saved_battle.get("outcome") == "win", "the win is saved at once, before the menu opens (%s)" % C.saved_battle.get("outcome"))
	b._open_menu()
	await process_frame
	var items: Array = b.hud._last.get("show_menu", ["", []])[1]
	var acts: Array = items.map(func(x): return str(x[1]))
	var labels: Array = items.map(func(x): return str(x[0]))
	var got := {}
	b.finished.connect(func(r): got.merge(r), CONNECT_ONE_SHOT)
	if write_ok:
		_check(acts.has("save_quit") and not acts.has("save_quit_older"), "%s: the menu offers Save and quit to title" % tag)
		b._on_action("save_quit", null)
	else:
		_check(not acts.has("save_quit") and acts.has("save_quit_older") and labels.has("Quit to title (Continue starts from the last checkpoint)"),
			"%s: no Save and quit; the row names the last checkpoint (%s)" % [tag, str(labels.filter(func(l): return l.begins_with("Quit to title")))])
		b._on_action("save_quit", null)   # not offered, so it must not leave
		await process_frame
		_check(got.is_empty() and not b.ended, "%s: a forced Save and quit does not leave the battle" % tag)
		b._on_action("save_quit_older", null)
	await process_frame
	_check(str(got.get("result", "")) == "save_quit" and b.finished_via == "_finish", "%s: the scene ends through _finish with save_quit (%s via %s)" % [tag, str(got.get("result")), b.finished_via])
	C.leave_battle_saved()
	_check(C.page.get("kind") == "title" and C.SAVED_RUN != null and int(C.SAVED_RUN["stats"].get("battles", 0)) == 0 and C.B == null, "%s: the campaign is on the title, the run saved, nothing paid yet" % tag)
	var text: String = C.save_text()
	b.queue_free()
	await process_frame
	api = null
	var D = _fresh(); D.load_save_text(text); D.titleScreen(); D.act("continueRun")
	if write_ok:
		_check(D.pending_battle == null and api == null and D.saved_battle == null and int(D.RUN["stats"].get("battles", 0)) == 1 and D.RUN.get("reward") != null,
			"%s: a cold Continue settles the win and opens its rewards, with no battle to replay (page %s)" % [tag, str(D.page.get("kind"))])
		var purse: float = D.hullFunds()
		var E = _fresh(); E.load_save_text(D.save_text()); E.titleScreen(); E.act("continueRun")
		_check(E.pending_battle == null and int(E.RUN["stats"].get("battles", 0)) == 1 and E.hullFunds() == purse, "%s: the next Continue pays nothing more" % tag)
	else:
		_check(D.page.get("kind") == "map" and D.pending_battle == null and int(D.RUN["stats"].get("battles", 0)) == 0, "%s: Continue opens the map checkpoint (page %s)" % [tag, str(D.page.get("kind"))])

func _play_to(C, rnd: int) -> void:
	var g := 0
	while not (api.phase == "player" and api.round_snap_round >= rnd) and api.phase != "over" and g < 5000:
		g += 1
		if api.phase == "player":
			var me = null
			for u in api.view()["units"]:
				if u["side"] == "player" and not u["dead"] and not u["activated"] and not u["squadron"]:
					me = u; break
			if me == null: api.end_activation(); continue
			var r0 = int(api.R.B["round"])
			api.ai_activate(me["id"])
			if api.phase == "player" and int(api.R.B["round"]) == r0 and api.unit(me["id"]) != null and not C.jt(api.unit(me["id"]).get("activated")): api.end_activation(me["id"])
			api.take_events()
		else: api.step()

func _rmdir(p: String) -> void:
	var g := ProjectSettings.globalize_path(p)
	if DirAccess.dir_exists_absolute(g):
		for f in DirAccess.get_files_at(g): DirAccess.remove_absolute(g.path_join(f))
		for d in DirAccess.get_directories_at(g): _rmdir(p.path_join(d))
		DirAccess.remove_absolute(g)

func _run_banner_save_quit() -> void:
	var dir := "user://save_quit_handoff_banner"
	_rmdir(dir); DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var path := dir.path_join("campaign.json")
	var C = _fresh(); C.persist_on = true; C.save_path = path
	C.rng.rnd_seed(11); C.META = C.defaultMeta(); C.newRun("vex", "sunward", {})
	var node = C.RUN["map"]["cols"][0][0]
	for n in C.RUN["map"]["cols"][0]:
		if n["type"] == "battle": node = n
	C.mapScreen(); C.saveRun()
	C.act("enterNode", node["id"])
	var b = load("res://scenes/battle/battle.tscn").instantiate()
	b.set_script(Probe)
	b.external = true; b.in_campaign = true; b.args["no-tips"] = true
	b.round_save_cb = func() -> bool: return C.save_battle_round(api.take_round_snapshot())
	b.round_status_cb = C.durable_round
	root.add_child(b)
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	while (b.round_on_disk < 1 or b.busy or b.warming) and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	_check(b.round_on_disk == 1 and b.round_saved == 1, "banner save_quit: round 1 settled on disk")
	b.busy = true   # new-round banner playback blocks _can_act()
	_play_to(C, 2)
	_check(api.round_snap_round == 2 and not b._can_act(), "banner save_quit: round 2 packed while banner holds _can_act")
	await process_frame
	_check(b.round_saved == 1, "banner save_quit: ordinary _process waits while banner plays")
	var got := {}
	b.finished.connect(func(r): got.merge(r), CONNECT_ONE_SHOT)
	b._open_menu()
	await process_frame
	var items: Array = b.hud._last.get("show_menu", ["", []])[1]
	var acts: Array = items.map(func(x): return str(x[1]))
	_check(b.round_saved == 2 and b.round_on_disk == 2 and acts.has("save_quit"),
		"banner save_quit: menu submits and drains round 2 before offering Save and quit")
	b._on_action("save_quit", null)
	await process_frame
	_check(str(got.get("result", "")) == "save_quit", "banner save_quit: battle exits with save_quit")
	C.leave_battle_saved()
	b.queue_free()
	await process_frame
	api = null
	var D = _fresh(); D.persist_on = true; D.save_path = path
	D.persist_load(); D.titleScreen(); D.act("continueRun")
	_check(D.pending_battle != null and api != null and int(api.R.B["round"]) == 2,
		"banner save_quit: cold Continue resumes round 2 instead of silently dropping back to round 1")
	_rmdir(dir)

func _run_async_failure_hud_warning() -> void:
	var dir := "user://save_quit_handoff_fail_hud"
	_rmdir(dir); DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var path := dir.path_join("campaign.json")
	var C = _fresh(); C.persist_on = true; C.save_path = path
	C.rng.rnd_seed(11); C.META = C.defaultMeta(); C.newRun("vex", "sunward", {})
	var node = C.RUN["map"]["cols"][0][0]
	for n in C.RUN["map"]["cols"][0]:
		if n["type"] == "battle": node = n
	C.mapScreen(); C.saveRun()
	C.act("enterNode", node["id"])
	var b = load("res://scenes/battle/battle.tscn").instantiate()
	b.set_script(Probe)
	b.external = true; b.in_campaign = true; b.args["no-tips"] = true
	b.round_save_cb = func() -> bool: return C.save_battle_round(api.take_round_snapshot())
	b.round_status_cb = C.durable_round
	root.add_child(b)
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	while (b.round_on_disk < 1 or b.busy or b.warming) and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	_check(b.round_on_disk == 1, "async fail hud: round 1 on disk")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path + ".tmp"))
	b.hud.toast("")
	_play_to(C, 2)
	_check(api.round_snap_round == 2, "async fail hud: reached round 2")
	var t1 := Time.get_ticks_msec()
	while (b.round_saved < 2 or b._round_pending) and Time.get_ticks_msec() - t1 < 15000:
		await process_frame
	_check(b.round_saved == 2 and b.round_on_disk == 1 and not b._round_pending,
		"async fail hud: async write failure keeps durable round 1")
	_check(b.hud.toast_lbl.text.to_lower().contains("could not save") and b.hud.toast_lbl.modulate.a > 0.0,
		"async fail hud: active battle HUD shows immediate disk-failure toast (%s)" % b.hud.toast_lbl.text)
	b._open_menu()
	await process_frame
	var items: Array = b.hud._last.get("show_menu", ["", []])[1]
	var acts: Array = items.map(func(x): return str(x[1]))
	var labels: Array = items.map(func(x): return str(x[0]))
	_check(not acts.has("save_quit") and acts.has("save_quit_older") and labels.has("Quit to title (Continue starts at round 1)"),
		"async fail hud: menu names round 1 fallback instead of promising round 2")
	C.flush_async_saves()
	b.queue_free()
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path + ".tmp"))
	_rmdir(dir)

func _go() -> void:
	await _run(true)
	await _run(false)
	await _run_banner_save_quit()
	await _run_async_failure_hud_warning()
	quit(1 if fails > 0 else 0)
