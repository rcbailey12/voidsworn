# Issue 5190 (P6-03, Slice M2): Ninefold Maw hover/focus regrowth badge checks.
extends "res://scenes/battle/test/deck_feed_check.gd"
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")
const Scale := preload("res://ui/ui_scale.gd")
const PillCheck := preload("res://ui/battle/test/threat_pill_check.gd")
const BossFocus := preload("res://ui/battle/boss_focus.gd")
const Caches := preload("res://render/static_caches.gd")
const MATRIX := [[1280, 720, 1.0], [1280, 1024, 1.3], [1920, 1080, 1.0], [1920, 1080, 1.3], [2560, 1440, 1.0]]
var behind := PillCheck.Behind.new()
func _run() -> void:
	root.content_scale_size = Vector2i.ZERO; root.size = Vector2i(1920, 1080); Scale.set_player(1.0)
	var b := await _battle(["penitent", "harrow"], ["b_boss", "b_razor"]); var h: Hud = b.hud; h.comms_still = true; b.opening = false; b.roles_opened = true; root.add_child(behind)
	var want := await _setup_maw(b); await _check_focus_and_guards(b, want); want = await _setup_maw(b); await _check_placement_and_matrix(b, want)
	Scale.set_player(1.0); behind.free(); _close(b); Caches.clear_all(); OS.remove_logger(sink); _check(sink.errors.is_empty(), str(sink.errors.slice(0, 3))); _item("LOG", "zero errors"); print("boss_regrowth_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures); quit(1 if failures else 0)
func _frames(n := 2) -> void:
	for _i in n: await process_frame
func _ptr(at: Vector2, click := false) -> void:
	var m := InputEventMouseMotion.new(); m.position = at; m.global_position = at; root.push_input(m); await _frames()
	if click:
		for down: bool in [true, false]:
			var e := InputEventMouseButton.new(); e.button_index = MOUSE_BUTTON_LEFT; e.position = at; e.global_position = at; e.pressed = down; root.push_input(e)
		await _frames()
func _ids(h: Hud) -> Array: return h.boss_focus.badges.map(func(x: Dictionary) -> String: return str(x["id"]))
func _focus_ok(h: Hud, want: Array, tag: String) -> void: h.threat_pill.grab_focus(); h._sync_boss_focus(); _check(_ids(h) == want, "pre " + tag)
func _setup_maw(b: Bare) -> Array:
	var h: Hud = b.hud; h.reset_encounter(); b.batches.clear(); b.busy = false; b.thinking = false; b._watch_hold = false; b.cine_saved = {}
	b.api.new_battle_scenario({"seed": 5190, "sector": 1, "admiral": "malek", "fleet": ["penitent", "harrow"], "fac": "chorus", "enemies": ["b_boss", "b_razor", "b_spitter", "b_drone", "b_drone", "b_drone"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss"})
	var R = b.api.R; R.B["terrain"].clear(); b.api.take_events(); b.boss_fight = true
	for sv in b.views.values(): sv.free()
	b.views.clear()
	for pu: Dictionary in R.caps("player"): pu["hp"] = 10.0
	var wings: Array = R.B["units"].filter(func(u: Dictionary) -> bool: return R.jt(u.get("isSq"))); _check(wings.size() >= 1 and str(wings[0]["tpl"]) == "spore", "spore wing")
	for w: Dictionary in wings: w["hp"] = 10.0
	var ec: Array = R.caps("enemy"); ec[0]["hp"] = float(ec[0]["maxHp"]) - 40.0; ec[1]["hp"] = 10.0; ec[2]["hp"] = 20.0; ec[2]["st"]["fire"] = 2; ec[3]["sec"]["prow"]["hp"] = 1.0; ec[4]["hp"] = 10.0; ec[4]["burning"] = true; ec[5]["hp"] = 10.0; ec[5]["dead"] = true
	PillCheck._warn(R); _show(b, str(R.caps("player")[0]["id"])); _feed(b); var want := [str(ec[0]["id"]), str(ec[1]["id"]), str(ec[2]["id"])]; var lo := Vector3(1e9, 0.0, 1e9); var hi := Vector3(-1e9, 0.0, -1e9)
	for uid: String in want:
		var u: Dictionary = R._unitById(uid); var p: Vector3 = b.board.hex_world(float(u["q"]), float(u["r"])); lo = lo.min(p); hi = hi.max(p)
	b.cam.r = maxf(320.0, lo.distance_to(hi) * 3.4); b.cam.t = (lo + hi) * 0.5 + Vector3(0.0, 0.0, b.cam.r * 0.05); b.cam.b = 0.5; b.cam.a = -PI * 0.5; b.cam.screen_shift = 0.0; b.cam.snap(); await _frames(3); return want
func _check_focus_and_guards(b: Bare, want: Array) -> void:
	var h: Hud = b.hud; var bf: BossFocus = h.boss_focus; var R = b.api.R; var before := var_to_bytes([R.B, R.RUN, R.META, R.UID, R.rng.rng_s, R.events, b.api.phase, b.api.version])
	_check(bf.mouse_filter == Control.MOUSE_FILTER_IGNORE and bf.focus_mode == Control.FOCUS_NONE and bf.get_child_count() == 0 and b._sync_line == null and bf.get_index() < h.plates_root.get_index() and bf.get_index() < h.ledger.get_index() and bf.badges.is_empty() and not bf.visible, "layer contract")
	await _ptr(h.watch_rect().get_center()); _check(bf.visible and _ids(h) == want, "hover shows exact set: %s" % [_ids(h)])
	await _ptr(h.watch_rect().get_center(), true); _check(h.plan_card.visible, "press opens plan"); h._close_plan(); await _ptr(Vector2(20.0, 260.0)); _check(bf.badges.is_empty() and not bf.visible, "hover exit clears")
	h.threat_pill.grab_focus(); await _frames(); _check(bf.visible and _ids(h) == want, "focus shows exact set"); var b0 := bf.badges[0]["center"] as Vector2; var mid := b0.lerp(bf.badges[1]["center"] as Vector2, 0.5); behind.clicks = 0
	_check(not h.over_ui(b0) and not h.over_ui(mid) and b._sync_line == null and bf.get_child_count() == 0, "zero lines and pass-through"); b.set_process_unhandled_input(false); await _ptr(b0, true); b.set_process_unhandled_input(true); _check(behind.clicks == 1, "live badge passes click through")
	h.threat_pill.release_focus(); await _frames(); _check(bf.badges.is_empty() and var_to_bytes([R.B, R.RUN, R.META, R.UID, R.rng.rng_s, R.events, b.api.phase, b.api.version]) == before, "focus exit clears and pure")
	_focus_ok(h, want, "play"); h.set_playing(true); _check(h._plan_spec.has("kit") and bf.badges.is_empty(), "set_playing clears stale kit"); h.set_playing(false)
	for fl: String in ["busy", "thinking", "_watch_hold"]:
		_focus_ok(h, want, fl); b.set(fl, true); h._sync_boss_focus(); _check(bf.badges.is_empty(), fl + " clears"); b.set(fl, false)
	_focus_ok(h, want, "bt"); b.batches.append({}); h._sync_boss_focus(); _check(bf.badges.is_empty(), "batch clears"); b.batches.clear(); _focus_ok(h, want, "ep"); b.api.phase = "enemy"; h._sync_boss_focus(); _check(bf.badges.is_empty(), "api enemy clears"); b.api.phase = "player"; _focus_ok(h, want, "ph"); h.set_phase("enemy", ""); _check(bf.badges.is_empty(), "phase clears"); h.set_phase("player", "")
	_focus_ok(h, want, "vis"); h.visible = false; _check(bf.badges.is_empty(), "hidden HUD clears"); h.visible = true; _focus_ok(h, want, "cut"); h.letterbox(true); _check(bf.badges.is_empty(), "cutaway clears"); h.letterbox(false); _focus_ok(h, want, "cs"); b.cine_saved = {"a": 0.0}; h._sync_boss_focus(); _check(bf.badges.is_empty(), "cine_saved clears"); b.cine_saved = {}
	_focus_ok(h, want, "cin"); h.set_cinematic_mode(true); _check(bf.badges.is_empty(), "cinematic clears"); h.set_cinematic_mode(false); _focus_ok(h, want, "end"); h.show_end("Victory", "Done.", true); _check(bf.badges.is_empty(), "end clears"); h.hide_end(); _focus_ok(h, want, "menu"); h.show_menu("Menu", [["Resume", "menu_close"]]); _check(bf.badges.is_empty(), "menu clears"); h.hide_menu()
	var ec: Array = R.caps("enemy"); ec[1]["hp"] = ec[1]["maxHp"]; ec[2]["burning"] = true; _show(b, b.sel); _feed(b); _focus_ok(h, [want[0]], "revoked"); ec[1]["hp"] = 10.0; ec[2]["burning"] = false; _show(b, b.sel); _feed(b); _focus_ok(h, want, "regrow"); R.B["cmdEUsed"] = true
	b._play_command_batch({"events": [{"t": "command", "id": "restore", "side": "enemy", "unit": want[0]}], "view": b.api.view()}); _check(b.busy and h._plan_spec.has("kit") and bf.badges.is_empty() and not bf.visible, "regrowth playback clears stale kit"); _check(await _settle(b) and bf.badges.is_empty(), "spent stays clear"); _item("FOCUS_GUARDS", "hover, focus, playback stale kit, layers and revocation")
func _check_placement_and_matrix(b: Bare, want: Array) -> void:
	var h: Hud = b.hud; var bf: BossFocus = h.boss_focus; var R = b.api.R; _focus_ok(h, want, "place"); var p0: Vector3 = b.board.hex_world(float(R._unitById(want[0])["q"]), float(R._unitById(want[0])["r"])); var p1: Vector3 = b.board.hex_world(float(R._unitById(want[1])["q"]), float(R._unitById(want[1])["r"]))
	b.cam.set_process(false); b.cam.position = p0.lerp(p1, 0.5) + Vector3(0.0, 2.0, 0.0); b.cam.look_at(p0); h._sync_boss_focus(); _check(bf.badges.is_empty(), "behind cam suppresses group"); b.cam.set_process(true); b.cam.snap()
	_focus_ok(h, want, "own"); b.views[want[1]].visible = false; h._sync_boss_focus(); _check(bf.badges.is_empty(), "hidden owner suppresses"); b.views[want[1]].visible = true; _focus_ok(h, want, "bd"); var bd: Node3D = b.board; b.board = null; h._sync_boss_focus(); _check(bf.badges.is_empty(), "missing board suppresses"); b.board = bd; _focus_ok(h, want, "cm"); var cm: Camera3D = b.cam; b.cam = null; h._sync_boss_focus(); _check(bf.badges.is_empty(), "missing cam suppresses"); b.cam = cm
	for uid: String in want:
		var u: Dictionary = R._unitById(uid); h.plates_root.set_ship(uid, b._screen_at(b.board.hex_world(float(u["q"]), float(u["r"]))), {"name": uid, "friend": false, "sections": [], "hunter": false, "shield_max": 0.0, "generator_lost": false, "up": false, "disabled": false, "crippled": false, "spent": false, "shield": 0.0, "hull_fraction": 0.5, "odds": -1}, false, 150.0, h.k, 0)
	h.plates_root.place(h.hud_blockers(), Vector2(root.size), h.k); var pr := (h.plates_root.plates[want[1]] as Control).get_global_rect(); var vs := Vector2(root.size); var br := Rect2(pr.end.x, pr.position.y - 16.0, 36.0, pr.size.y + 32.0); var bb := Rect2(pr.position.x, pr.end.y, pr.size.x, 38.0)
	bf.sync(h.threat_pill.info, h._plan_spec, b, h.plates_root, h.hud_blockers() + [br], vs, h.k); _check(bf.badges.size() == 3 and (bf.badges[1]["rect"] as Rect2).position.y >= pr.end.y, "collision tries below plate")
	bf.sync(h.threat_pill.info, h._plan_spec, b, h.plates_root, h.hud_blockers() + [br, bb], vs, h.k); _check(bf.badges.size() == 3 and (bf.badges[1]["rect"] as Rect2).end.y <= pr.position.y, "collision tries above plate")
	bf.sync(h.threat_pill.info, h._plan_spec, b, h.plates_root, h.hud_blockers() + [pr.grow(40.0)], vs, h.k); _check(bf.badges.is_empty() and not bf.visible, "unsafe anchor suppresses group"); h.plates_root.reset_encounter()
	var ws := h.threat_pill.info.duplicate(true); var ps := h._plan_spec.duplicate(true); h.set_watch({}); h.set_plan({}); h.set_plan(ps); h.set_watch(ws); _focus_ok(h, want, "rev")
	for row: Array in MATRIX:
		root.size = Vector2i(int(row[0]), int(row[1])); Scale.set_player(float(row[2])); h._rebuild(); b.cam.screen_shift = -float(root.size.x) * 0.14; b.cam.snap(); await _frames(3); _check(h.boss_focus.badges.is_empty() and not h.boss_focus.visible, "rebuild clean %s" % [row])
		h.threat_pill.grab_focus(); await _frames(); var view := Rect2(Vector2.ZERO, Vector2(root.size)); var wd := roundf(BossFocus.BADGE_R * h.k) * 2.0; _check(_ids(h) == want, "matrix %s got %s" % [row, _ids(h)])
		for i in h.boss_focus.badges.size():
			var ri := h.boss_focus.badges[i]["rect"] as Rect2; _check(view.encloses(ri) and ri.size == Vector2(wd, wd) and not h.hud_blockers().any(func(o: Rect2) -> bool: return o.intersects(ri)), "fit %s" % [row])
			for j in i: _check(not ri.intersects(h.boss_focus.badges[j]["rect"] as Rect2), "disjoint %s" % [row])
	b.cam.screen_shift = 0.0; root.size = Vector2i(1920, 1080); Scale.set_player(1.0); h.reset_encounter(); b.api.new_battle_scenario({"seed": 5191, "sector": 1, "admiral": "vex", "fleet": ["penitent", "harrow"], "fac": "eclipse", "enemies": ["d_boss", "d_jackal"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss"}); R.B["terrain"].clear(); b.api.take_events()
	for sv in b.views.values(): sv.free()
	b.views.clear(); R.caps("enemy")[0]["hp"] = 50.0; PillCheck._warn(R); _show(b, str(R.caps("player")[0]["id"])); _feed(b); await _frames(3); h.threat_pill.grab_focus(); await _frames(); _check(str(h.threat_pill.info.get("icon", "")) == "repair" and h.boss_focus.badges.is_empty(), "non-Maw quiet"); _item("PLACE_MATRIX", "projection, collision, reverse rebuild, matrix and non-Maw")
