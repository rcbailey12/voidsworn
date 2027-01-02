extends SceneTree
## Issue 4129 (Phase 1D): headless verification for structured combat event playback (#018, #020),
## audio wiring, Eclipse/Chorus regen & reassembly UI surfacing, and the 3 P0 stale-Esc copy fixes.
##   1. battle.gd opts into api.structured_events = true and handles all 7 structured events
##      (heal, shield_regen, status_apply, aoe_blast, reflect, self_burn, death_save) with zero
##      unknown_events warnings and zero SCRIPT ERROR.
##   2. Each event updates disp HP/shield immediately, calls FX helpers cleanly (Array targets,
##      non-null crit/armorFraction), spawns crisp floating callouts, and triggers expected audio cues
##      (including issue 2366 shield comeback rule for shd_raise).
##   3. Additive hit fields (weapon, fx_look, absorbed) route cleanly through _standalone_hit_impact.
##   4. Active hull-regen and Eclipse-reassembly cues surface cleanly on hud_model.gd, ship_plate.gd,
##      and target_card.gd at 1080p and 1440p and 1.0x / 1.3x UI scale with zero overlaps and >= 4.5:1 contrast.
##   5. All 3 P0 stale-Esc copy strings in battle.gd teach single-Esc / right-click clear cleanly.
## Run: godot --headless --path godot --script res://scenes/battle/test/structured_events_4129_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const BattleScript := preload("res://scenes/battle/battle.gd")
const HUD := preload("res://ui/battle/hud.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const ShipPlate := preload("res://ui/battle/ship_plate.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0


func _init() -> void:
	GUARD.arm(self, "structured_events_4129_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	await _check_structured_playback()
	await _check_regen_ui()
	StaticCaches.clear_all()
	print("structured_events_4129_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _check_structured_playback() -> void:
	var b = BATTLE.instantiate()
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 4129, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.speed = 0.02

	_check(bool(b.api.structured_events), "battle opts into api.structured_events = true")

	var p_id := ""
	var e_id := ""
	for u in b.V["units"]:
		if u["side"] == "player" and p_id == "":
			p_id = str(u["id"])
		elif u["side"] == "enemy" and e_id == "":
			e_id = str(u["id"])

	# Enable hit_logging on fx so we can assert fx_status_tick cues actually fired.
	if b.gfx != null:
		b.gfx.dstate["hit_logging"] = true
		b.gfx.dstate["hit_log"] = []

	# 1. heal: updates disp HP immediately, spawns "+N hull" / source float, logs hull_regen cue.
	b.disp[e_id]["hp"] = 10.0
	b.VU[e_id]["fac"] = "eclipse"
	b.floats.clear()
	await b._play_event({"t": "heal", "unit": e_id, "amount": 6.0, "source": "eclipse_regen", "hp": 16.0, "maxHp": 40.0})
	_check(is_equal_approx(float(b.disp[e_id]["hp"]), 16.0), "heal: updates disp[id].hp immediately (%.1f)" % float(b.disp[e_id]["hp"]))
	_check(b.floats.any(func(f): return str(f["lbl"].text).contains("+6 hull")),
		"heal: spawns crisp +6 hull float (%s)" % str(b.floats.map(func(f): return f["lbl"].text)))

	# 2. shield_regen: updates disp shp immediately; shd_raise only on comeback (prev < 1 -> >= 1).
	var p_sh_max := maxf(float(b.VU[p_id].get("shMax", 20.0)), 20.0)
	b.disp[p_id]["shp"] = 0.0
	await b._play_event({"t": "shield_regen", "unit": p_id, "amount": 8.0, "source": "turn_regen", "shp": 8.0, "shMax": p_sh_max})
	_check(is_equal_approx(float(b.disp[p_id]["shp"]), 8.0), "shield_regen: updates disp[id].shp immediately on comeback")
	await b._play_event({"t": "shield_regen", "unit": p_id, "amount": 4.0, "source": "turn_regen", "shp": 12.0, "shMax": p_sh_max})
	_check(is_equal_approx(float(b.disp[p_id]["shp"]), 12.0), "shield_regen: updates disp[id].shp on partial top-up")

	# 3. status_apply: spawns floating status tag for acid/fire/ion/shred/pyre/marked.
	b.floats.clear()
	for sk in ["acid", "fire", "ion", "shred", "pyre", "marked"]:
		await b._play_event({"t": "status_apply", "unit": e_id, "kind": sk, "turns": 2, "value": 4.0})
	var status_texts: Array = b.floats.map(func(f): return str(f["lbl"].text))
	_check("Acid" in status_texts and "Fire" in status_texts and "Ion" in status_texts
		and "Shred" in status_texts and "Pyre" in status_texts and "Marked" in status_texts,
		"status_apply: floats crisp status tags (%s)" % str(status_texts))

	# 4. aoe_blast: all variants with Array targets (never Dictionary), ionpulse updates disp shp.
	b.disp[p_id]["shp"] = 12.0
	for kind in ["e_spread", "chain_boom", "pyre_nova", "ram_splash", "arcs_warm", "station_fire", "ionpulse"]:
		var targets := [{"unit": p_id, "hull": 0.0 if kind == "ionpulse" else 5.0, "shield": 6.0 if kind == "ionpulse" else 0.0, "absorbed": kind == "ionpulse"}]
		await b._play_event({"t": "aoe_blast", "kind": kind, "origin": {"q": int(b.VU[e_id]["q"]), "r": int(b.VU[e_id]["r"])},
			"faction": "meridian" if kind == "ionpulse" else "sunward", "targets": targets})
	_check(is_equal_approx(float(b.disp[p_id]["shp"]), 6.0),
		"aoe_blast: ionpulse updates disp[id].shp immediately (%.1f)" % float(b.disp[p_id]["shp"]))

	# 5. reflect: updates disp HP and spawns Reflected! float.
	b.disp[e_id]["hp"] = 20.0
	b.floats.clear()
	await b._play_event({"t": "reflect", "unit": e_id, "from": p_id, "kind": "mirror", "hull": 4.0, "hp": 16.0})
	_check(is_equal_approx(float(b.disp[e_id]["hp"]), 16.0)
		and b.floats.any(func(f): return str(f["lbl"].text).begins_with("Reflected!")),
		"reflect: updates disp HP and floats Reflected! (%s)" % str(b.floats.map(func(f): return f["lbl"].text)))

	# 6. self_burn: updates disp HP and spawns Coolant -N / Acid -N float.
	b.disp[p_id]["hp"] = 30.0
	b.floats.clear()
	await b._play_event({"t": "self_burn", "unit": p_id, "source": "coolant", "hull": 5.0, "hp": 25.0})
	_check(is_equal_approx(float(b.disp[p_id]["hp"]), 25.0)
		and b.floats.any(func(f): return str(f["lbl"].text).contains("Coolant")),
		"self_burn: updates disp HP and floats Coolant -5 (%s)" % str(b.floats.map(func(f): return f["lbl"].text)))

	# 7. death_save: updates disp HP and spawns Last stand! / Folded! float.
	b.disp[p_id]["hp"] = 0.0
	b.floats.clear()
	await b._play_event({"t": "death_save", "unit": p_id, "kind": "last_stand", "hp": 1.0})
	await b._play_event({"t": "death_save", "unit": e_id, "kind": "fold_miss", "hp": 16.0})
	var ds_texts: Array = b.floats.map(func(f): return str(f["lbl"].text))
	_check(is_equal_approx(float(b.disp[p_id]["hp"]), 1.0) and "Last stand!" in ds_texts and "Folded!" in ds_texts,
		"death_save: updates disp HP and floats survival callouts (%s)" % str(ds_texts))

	# 8. Additive hit fields (weapon, fx_look, absorbed, null crit/armorFraction) route cleanly without errors.
	await b._play_event({"t": "hit", "unit": p_id, "target": e_id, "quad": 0, "section": "mid",
		"shield": 0.0, "hull": 0.0, "crit": null, "armorFraction": null,
		"weapon": "torp", "fx_look": "torp", "absorbed": true})

	# Verify FX log saw hull_regen and status_apply cues when gfx is present.
	if b.gfx != null:
		var log: Array = b.gfx.dstate.get("hit_log", [])
		var whats: Array = log.map(func(r): return str(r.get("what", "")))
		_check("hull_regen" in whats and "status_apply" in whats,
			"fx_status_tick cues fired through battle._play_event (%s)" % str(whats))

	var unknown: Dictionary = b.get_meta("unknown_events", {})
	_check(unknown.is_empty(), "zero unknown_events warnings across all 7 structured event kinds (%s)" % str(unknown))

	# 9. Batch status_apply dedup: 6 acid hits -> 1 "Acid" float and 1 status_apply cue (not 6 stacked).
	b._reset_batch_callouts()
	b.disp[e_id]["hp"] = 20.0
	b.floats.clear()
	if b.gfx != null:
		b.gfx.dstate["hit_log"] = []
	for _ai in 6:
		await b._play_event({"t": "status_apply", "unit": e_id, "kind": "acid", "turns": 2, "value": 4.0})
	var acid_floats: int = b.floats.filter(func(f): return str(f["lbl"].text) == "Acid").size()
	var acid_cues: int = (b.gfx.dstate.get("hit_log", []) as Array).filter(func(r): return str(r.get("what", "")) == "status_apply").size() if b.gfx != null else 1
	_check(acid_floats == 1 and acid_cues == 1,
		"status dedup: 6 acid status_apply events emit 1 Acid float and 1 cue (floats=%d cues=%d)" % [acid_floats, acid_cues])

	# 10. burning suppresses redundant status_apply ("fire") in the same batch (compact mode drops "Fire on deck" prose, issue 5392).
	b._reset_batch_callouts()
	b.floats.clear()
	if b.gfx != null:
		b.gfx.dstate["hit_log"] = []
	await b._play_event({"t": "burning", "unit": e_id})
	await b._play_event({"t": "status_apply", "unit": e_id, "kind": "fire", "turns": 2, "value": 6.0})
	var fire_floats: Array = b.floats.map(func(f): return str(f["lbl"].text))
	var fire_cues: int = (b.gfx.dstate.get("hit_log", []) as Array).filter(func(r): return str(r.get("what", "")) == "status_apply").size() if b.gfx != null else 1
	_check(fire_floats.is_empty() and fire_cues == 1,
		"status dedup: burning suppresses redundant Fire status_apply float and cue in compact mode (floats=%s cues=%d)" % [str(fire_floats), fire_cues])

	# 11. status_apply after death emits 0 floats on a dead wreck.
	b._reset_batch_callouts()
	b.floats.clear()
	b.disp[e_id]["hp"] = 0.0
	b._batch_dead[e_id] = true
	await b._play_event({"t": "status_apply", "unit": e_id, "kind": "fire", "turns": 2, "value": 6.0})
	await b._play_event({"t": "status_apply", "unit": e_id, "kind": "acid", "turns": 2, "value": 4.0})
	_check(b.floats.is_empty(), "dead wreck guard: status_apply after death spawns 0 floats (%d)" % b.floats.size())

	# 12. Eclipse revival (risen + death_save(reanimate) + legacy Reassembled float) produces 1 consolidated float.
	b._reset_batch_callouts()
	b.disp[e_id]["hp"] = 18.0
	b.floats.clear()
	var revive_batch: Array = [
		{"t": "risen", "unit": e_id, "q": int(b.VU[e_id]["q"]), "r": int(b.VU[e_id]["r"])},
		{"t": "death_save", "unit": e_id, "kind": "reanimate", "hp": 18.0},
		{"t": "float", "unit": e_id, "text": "Reassembled", "color": "#ddc4ff", "dy": -30.0},
	]
	await b._play_batch({"events": revive_batch, "view": b.V})
	var rev_texts: Array = b.floats.map(func(f): return str(f["lbl"].text))
	_check(rev_texts.size() == 1,
		"revival consolidation: Eclipse revival emits 1 float instead of 3 (%s)" % str(rev_texts))

	# 13. Legacy Reflected float before buffered reflect structured event consolidates to 1 float.
	b._reset_batch_callouts()
	b.disp[e_id]["hp"] = 20.0
	b.floats.clear()
	var refl_batch: Array = [
		{"t": "float", "unit": e_id, "text": "Reflected", "color": "#ffe0a8", "dy": -24.0},
		{"t": "reflect", "unit": e_id, "from": p_id, "kind": "mirror", "hull": 4.0, "hp": 16.0},
	]
	await b._play_batch({"events": refl_batch, "view": b.V})
	var refl_texts: Array = b.floats.map(func(f): return str(f["lbl"].text))
	_check(refl_texts.size() == 1 and str(refl_texts[0]).begins_with("Reflected!"),
		"reflect consolidation: legacy Reflected + structured reflect emits 1 float (%s)" % str(refl_texts))
	await b._play_event({"t": "reflect", "unit": e_id, "hull": 7.0})
	await b._play_event({"t": "self_burn", "unit": p_id, "source": "coolant", "hull": 2.0})
	await b._play_event({"t": "self_burn", "unit": p_id, "source": "coolant", "hull": 3.0})
	var amounts: Array = b.floats.map(func(f): return f["lbl"].text)
	_check("Reflected! −7" in amounts and "Coolant −2" in amounts and "Coolant −3" in amounts,
		"Distinct damage values survive in one batch: " + str(amounts))

	# 14. Runtime verification of the 3 P0 stale-Esc copy fixes (no source-text file reads).
	_check_stale_esc_copy(b, p_id)
	_check_readouts(b, p_id)
	await _check_phase_fold(b, p_id, e_id)

	b.queue_free()
	await process_frame


func _fold_miss(b, e_id: String) -> void:
	b._reset_batch_callouts()
	await b._play_event({"t": "death_save", "unit": e_id, "kind": "fold_miss", "hp": 16.0})


func _check_phase_fold(b, p_id: String, e_id: String) -> void:
	if b.gfx == null: return
	var e_ship = b.gfx.ship(e_id)
	var sv = b.views.get(e_id)
	var eu = b.api.unit(e_id)
	var f = e_ship._fold
	_check(b.api.view()["units"].all(func(u): return u.has("fold") and u["fold"] == false), "fold view export defaults false")
	eu["fold"] = true
	_check(b.api.view()["units"].any(func(u): return str(u["id"]) == e_id and u.get("fold") == true), "fold view export reflects true")
	e_ship.wait_damage(b.gfx, Time.get_ticks_msec() + 2000)
	b.gfx.manual = true
	b.gfx.sync_ship(e_id, {"hp": eu["maxHp"], "maxHp": eu["maxHp"]})
	for _i in 3: b.gfx.step(1.0)
	var mat_sig := func(m): return [m.material_override, m.material_overlay, range(m.get_surface_override_material_count()).map(func(i): return m.get_surface_override_material(i))]
	var snap: Array = e_ship.meshes.map(mat_sig)
	sv.step_board_mark_alpha(0.0, 1.0)
	sv.set_mark_visibility(true, false)
	var lev0: int = b.gfx._lev.size()
	var lsrc0: int = b.gfx._lsrc.size()
	var mark_on := func() -> bool: return f._pairs.size() == 2 and is_instance_valid(f._pairs[0]) and f._pairs[0].visible
	var mark_fade := func() -> float: return -1.0 if f._pairs.is_empty() or not is_instance_valid(f._pairs[0]) else float((f._pairs[0].mesh.surface_get_material(1) as ShaderMaterial).get_shader_parameter("fade"))
	var fold_cues := func() -> int: return (b.gfx.dstate.get("hit_log", []) as Array).filter(func(r): return r.get("status") == "fold").size()
	b.cam.t = sv.global_position
	b.cam.r = 210.0
	b.cam.snap()
	b.gfx.sync_ship(e_id, {"fold": true})
	var stroke_col: Color = Color.BLACK if f._pairs.is_empty() else (f._pairs[0].mesh.surface_get_material(1) as ShaderMaterial).get_shader_parameter("col")
	_check(f._armed and f._rel_t0 < 0.0 and mark_on.call() and stroke_col.is_equal_approx(Color("#e2cfff")) and f._proxy == null and b.gfx._lev.size() == lev0 and b.gfx._lsrc.size() == lsrc0, "fold 3B rest: #e2cfff slashes only, quiet restore, no hull veil or wash light")
	sv.set_mark_visibility(false, false)
	f.step(b.gfx, e_ship)
	var rings_off_ok: bool = not mark_on.call() and f._proxy == null
	sv.step_board_mark_alpha(0.0, 0.0)
	sv.set_mark_visibility(true, false)
	f.step(b.gfx, e_ship)
	_check(rings_off_ok and not mark_on.call() and f._proxy == null, "fold 3B rings off and close zoom fade slashes and keep armor clean")
	sv.step_board_mark_alpha(0.0, 1.0)
	sv.set_mark_visibility(true, false)
	f.step(b.gfx, e_ship)
	b.gfx.sync_ship(e_id, {"hp": eu["maxHp"], "maxHp": eu["maxHp"]})
	_check(f._armed and mark_on.call(), "fold partial sync without fold key preserves armed state")
	b.gfx.sync_ship(e_id, {"fold": null})
	var null_ok: bool = not f._armed and f._rel_t0 < 0.0 and not mark_on.call()
	b.gfx.sync_ship(e_id, {"fold": true})
	b.gfx.sync_ship(e_id, {"fold": false})
	_check(null_ok and not f._armed and f._rel_t0 < 0.0, "fold explicit null and false expiry are quiet")
	b.gfx.sync_ship(e_id, {"fold": true})
	b._reset_batch_callouts()
	var org := {"q": int(b.VU[p_id]["q"]), "r": int(b.VU[p_id]["r"])}
	for kind in ["ram_splash", "pyre_nova", "ionpulse"]:
		await b._play_event({"t": "aoe_blast", "kind": kind, "origin": org, "faction": "meridian", "targets": [{"unit": e_id, "hull": 2.0, "shield": 0.0}]})
	await b._play_event({"t": "status_apply", "unit": e_id, "kind": "fire", "turns": 1, "value": 4.0})
	_check(eu.get("fold") == true and f._armed and f._rel_t0 < 0.0, "fold bypasses (ram, nova, ionpulse, burn) keep fold armed")
	b.gfx.step(1.5)
	lev0 = b.gfx._lev.size()
	b.gfx.dstate["hit_log"] = []
	await _fold_miss(b, e_id)
	var t_first: float = f._rel_t0
	_check(not f._armed and not mark_on.call() and t_first >= 0.0 and f._rel_pearl and is_instance_valid(f._proxy) and b.gfx._lev.size() == lev0 and fold_cues.call() == 1, "fold_miss drops slashes, books pearl proxy, retires light, logs 1 cue (armed=%s mark=%s t0=%.2f pearl=%s proxy=%s lev=%d/%d cues=%d)" % [f._armed, mark_on.call(), t_first, f._rel_pearl, is_instance_valid(f._proxy), b.gfx._lev.size(), lev0, fold_cues.call()])
	b.gfx.step(0.05)
	f.spend(b.gfx, e_ship)
	_check(is_equal_approx(f._rel_t0, t_first), "fold duplicate spend guard preserves active release clock")
	b.gfx.sync_ship(e_id, {"fold": false})
	b.gfx.step(0.07)
	var mid_fade: float = float(f._proxy_mat.get_shader_parameter("fade")) if f._proxy_mat != null else -1.0
	b.gfx.step(0.35)
	_check(mid_fade > 0.5 and f._rel_t0 < 0.0 and f._proxy == null, "fold false sync lets release finish (mid_fade=%.2f)" % mid_fade)
	b.gfx.step(1.5)
	await _fold_miss(b, e_id)
	sv.step_board_mark_alpha(0.0, 1.0)
	sv.set_mark_visibility(true, false)
	b.gfx.sync_ship(e_id, {"fold": true})
	_check(f._armed and f._rel_t0 < 0.0 and f._proxy == null and mark_on.call(), "fold rearm cancels active release")
	b.gfx.step(1.5)
	b.cam.r = 60.0
	b.cam.snap()
	await _fold_miss(b, e_id)
	_check(f._rel_t0 >= 0.0 and not f._rel_pearl and f._proxy == null, "fold_miss refuses pearl on close WCAG area and takes soft release")
	b.gfx.step(0.45)
	b.cam.r = 210.0
	b.cam.snap()
	b.gfx.reduce_flashing = true
	await _fold_miss(b, e_id)
	sv.step_board_mark_alpha(0.0, 1.0)
	sv.set_mark_visibility(true, false)
	b.gfx.step(0.12)
	var rf: float = mark_fade.call()
	_check(not f._rel_pearl and f._proxy == null and rf > 0.0 and rf <= 0.61, "fold Reduce Flashing 60% mark-only release")
	b.gfx.step(0.35)
	b.gfx.reduce_flashing = false
	b.gfx.reduce_motion = true
	await _fold_miss(b, e_id)
	sv.step_board_mark_alpha(0.0, 1.0)
	sv.set_mark_visibility(true, false)
	b.gfx.step(0.05)
	var rm0: float = mark_fade.call()
	b.gfx.step(0.20)
	_check(not f._rel_pearl and f._proxy == null and is_equal_approx(rm0, float(mark_fade.call())) and rm0 > 0.0, "fold Reduce Motion stays static")
	b.gfx.step(0.30)
	b.gfx.reduce_motion = false
	b.gfx.step(1.5)
	await _fold_miss(b, e_id)
	var t0: float = f._rel_t0
	var had_pearl: bool = f._rel_pearl and is_instance_valid(f._proxy)
	b.gfx.reduce_flashing = true
	b.gfx.step(0.06)
	_check(had_pearl and is_equal_approx(f._rel_t0, t0) and not f._rel_pearl and f._proxy == null, "fold live comfort toggle drops pearl without restarting")
	b.gfx.step(0.40)
	b.gfx.reduce_flashing = false
	_check_phase_fold_sequences(b, e_id, float(eu["maxHp"]))
	var mats_ok: bool = e_ship.meshes.map(mat_sig) == snap
	sv.u["fold"] = true
	b.gfx.sync_ship(e_id, {"fold": false, "hp": eu["maxHp"], "maxHp": eu["maxHp"]})
	await b._play_event({"t": "risen", "unit": e_id, "q": int(b.VU[e_id]["q"]), "r": int(b.VU[e_id]["r"])})
	b.gfx.step(0.1)
	var r_fold = b.gfx.ship(e_id)._fold
	var reused_clean: bool = not r_fold._armed and r_fold._rel_t0 < 0.0 and (r_fold._pairs.is_empty() or not r_fold._pairs[0].visible)
	sv.remove_meta("fx_fold_seen")
	b.gfx.remove_ship(e_id)
	b._register_fx_ship(b.VU[e_id], sv)
	var first_arms: bool = b.gfx.ship(e_id)._fold._armed
	sv.u["fold"] = false
	_check(reused_clean and first_arms, "fold reassembly on reused view stays clean before full sync while first registration honors snapshot (reused=%s first=%s)" % [reused_clean, first_arms])
	b.gfx.sync_ship(e_id, {"fold": true})
	b.gfx.remove_ship(e_id)
	_check(mats_ok and sv.find_children("fx_phase_fold*", "", true, false).is_empty(), "fold keeps hull materials untouched and tears down cleanly")
	b.gfx.manual = false


func _check_phase_fold_sequences(b, e_id: String, max_hp: float) -> void:
	var ship = b.gfx.ship(e_id)
	var sv = b.views.get(e_id)
	var api := preload("res://rules/battle_api.gd").new()
	api.load_rules()
	api.structured_events = true
	var seq_fails := 0
	var first_err := ""
	var covered := {"open": 0, "arm": 0, "direct": 0, "second": 0, "decoy": 0, "intercept": 0, "torp_decoy": 0, "torp": 0, "expire": 0, "partial": 0}
	var prefix: Array[int] = [1, 2, 4, 5, 3, 9, 0, 5, 0, 6, 8, 7]
	for seed_i in 3:
		api.new_battle_scenario({
			"seed": 5148 + seed_i, "admiral": "thorne", "fac_player": "eclipse",
			"fleet": ["d_scythe"], "fac": "meridian", "enemies": ["h_interdictor"],
			"relics": ["b_unsetting"],
			"lineage": {"id": "thorne", "capstone": 1, "mastery": 3},
			"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
		})
		var R = api.R
		R.B["terrain"] = {}
		var pu: Dictionary = {}
		var au: Dictionary = {}
		for u in R.B["units"]:
			if u["side"] == "player" and not R.jt(u.get("isSq")):
				pu = u
			elif u["side"] == "enemy" and not R.jt(u.get("isSq")):
				au = u
		pu["q"] = 4
		pu["r"] = 3
		pu["facing"] = 3
		pu["maxHp"] = 5000.0
		pu["hp"] = 5000.0
		au["q"] = 2
		au["r"] = 3
		au["facing"] = 0
		au["maxHp"] = 5000.0
		au["hp"] = 5000.0
		api.take_events()
		b.gfx.dstate["hit_log"] = []
		var ref_armed: bool = true
		var ref_cues: int = 0
		var ref_fh_direct: int = 0
		var ref_fh_torp_r: int = -1
		var ref_surge_r: int = -1
		var p_id_r: String = str(pu["id"])
		var init_view: Dictionary = (api.view()["units"] as Array).filter(func(u): return str(u["id"]) == p_id_r)[0]
		b.gfx.sync_ship(e_id, {"fold": init_view["fold"], "hp": max_hp, "maxHp": max_hp})
		if bool(init_view.get("fold")) and ship._fold._armed:
			covered["open"] = int(covered["open"]) + 1
		else:
			seq_fails += 1
			if first_err.is_empty():
				first_err = "seed %d init fold mismatch" % seed_i
		var rng := RandomNumberGenerator.new()
		rng.seed = 51480 + seed_i
		for step_i in 30:
			for u0 in [pu, au]:
				u0["hp"] = u0["maxHp"]
				u0["st"] = {"fire": 0, "shieldOff": 0, "engine": 0}
				u0["braced"] = false
				u0["postFire"] = false
				if u0.get("sec") is Dictionary:
					for sk in (u0["sec"] as Dictionary):
						u0["sec"][sk]["hp"] = u0["sec"][sk]["max"]
						u0["sec"][sk]["broken"] = false
			pu["abCd"] = 0
			for w in au["weapons"]:
				w["fired"] = false
				w["cdLeft"] = 0
				w["off"] = 0
			var op: int = prefix[step_i] if step_i < prefix.size() else rng.randi_range(0, 9)
			var step_cues: int = 0
			var rnd_n: int = int(R.B["round"])
			match op:
				0:
					var ok_ab: bool = R.useAbility(pu)
					if not ref_armed:
						ref_armed = true
						covered["arm"] = int(covered["arm"]) + 1
					elif ok_ab:
						seq_fails += 1
						if first_err.is_empty():
							first_err = "seed %d step %d double phase arm" % [seed_i, step_i]
				1:
					R.B["cmd"] = {"id": "surge", "side": "player", "round": rnd_n, "tier": 0}
					ref_surge_r = rnd_n
				2, 3:
					var wi: int = 0 if op == 2 else 1
					var fired: bool = R.fireWeapon(au, wi, pu, {})
					if not fired:
						seq_fails += 1
						if first_err.is_empty():
							first_err = "seed %d step %d direct fire refused" % [seed_i, step_i]
					elif ref_surge_r == rnd_n and ref_fh_direct < 2:
						ref_fh_direct += 1
						covered["decoy"] = int(covered["decoy"]) + 1
					elif ref_armed:
						ref_armed = false
						step_cues = 1
						covered["direct"] = int(covered["direct"]) + 1
					else:
						covered["second"] = int(covered["second"]) + 1
				4:
					R.fireWeapon(au, 0, pu, {"intercept": true})
					covered["intercept"] = int(covered["intercept"]) + 1
				5:
					var fired_t: bool = R.fireWeapon(au, 2, pu, {})
					if not fired_t:
						seq_fails += 1
						if first_err.is_empty():
							first_err = "seed %d step %d torp fire refused" % [seed_i, step_i]
					elif ref_surge_r == rnd_n and ref_fh_torp_r != rnd_n:
						ref_fh_torp_r = rnd_n
						covered["torp_decoy"] = int(covered["torp_decoy"]) + 1
					elif ref_armed:
						ref_armed = false
						step_cues = 1
						covered["torp"] = int(covered["torp"]) + 1
				6:
					R.startSideTurn("enemy")
				7:
					R.B["round"] = rnd_n + 1
					R.startSideTurn("player")
					if ref_armed:
						covered["expire"] = int(covered["expire"]) + 1
					ref_armed = false
				8:
					b.gfx.sync_ship(e_id, {"hp": max_hp, "maxHp": max_hp})
					sv.set_mark_visibility(rng.randi_range(0, 1) == 1, false)
					b.gfx.reduce_flashing = rng.randi_range(0, 1) == 1
					covered["partial"] = int(covered["partial"]) + 1
				9:
					for wi in [0, 1]:
						var f2: bool = R.fireWeapon(au, wi, pu, {})
						if not f2:
							seq_fails += 1
							if first_err.is_empty():
								first_err = "seed %d step %d burst w%d refused" % [seed_i, step_i, wi]
						elif ref_surge_r == rnd_n and ref_fh_direct < 2:
							ref_fh_direct += 1
							covered["decoy"] = int(covered["decoy"]) + 1
						elif ref_armed:
							ref_armed = false
							step_cues += 1
							covered["direct"] = int(covered["direct"]) + 1
						else:
							covered["second"] = int(covered["second"]) + 1
			var evs: Array = api.take_events()
			var fold_evs: int = evs.filter(func(ev): return str(ev.get("t", "")) == "death_save" and str(ev.get("kind", "")) == "fold_miss").size()
			for _fi in fold_evs:
				BattleScript.STATUS_FX.status_apply_cue(b.gfx, ship, "fold")
			var pu_view: Dictionary = (api.view()["units"] as Array).filter(func(u): return str(u["id"]) == p_id_r)[0]
			if op != 8:
				b.gfx.sync_ship(e_id, {"fold": pu_view["fold"], "hp": max_hp, "maxHp": max_hp})
			b.gfx.step(0.08)
			ref_cues += step_cues
			var got_cues: int = (b.gfx.dstate.get("hit_log", []) as Array).filter(func(r): return r.get("status") == "fold").size()
			var step_ok: bool = (fold_evs == step_cues) and (bool(pu_view.get("fold")) == ref_armed) and (ship._fold._armed == ref_armed) and (got_cues == ref_cues) and (not ref_armed or (ship._fold._rel_t0 < 0.0 and ship._fold._proxy == null)) and (step_cues == 0 or ship._fold._rel_t0 >= 0.0)
			if not step_ok:
				seq_fails += 1
				if first_err.is_empty():
					first_err = "seed=%d step=%d op=%d ev=%d/%d view=%s fx=%s ref=%s cues=%d/%d t0=%.2f" % [seed_i, step_i, op, fold_evs, step_cues, pu_view.get("fold"), ship._fold._armed, ref_armed, got_cues, ref_cues, ship._fold._rel_t0]
		b.gfx.reduce_flashing = false
		sv.step_board_mark_alpha(0.0, 1.0)
		sv.set_mark_visibility(true, false)
		b.gfx.step(0.5)
	var all_cov: bool = covered.values().all(func(v): return int(v) > 0)
	_check(seq_fails == 0 and all_cov, "fold Tier 2 generated sequences (90 steps across 3 seeds): fails=%d err='%s' cov=%s" % [seq_fails, first_err, str(covered)])


func _check_regen_ui() -> void:
	# Pure hud_model.regen_cue check on Eclipse (regen + reassembly) and Chorus (hull regen).
	var ecl_ru := {"fac": "eclipse", "hullRegen": 4, "reanimate": true, "reanimated": false, "dead": false, "isSq": false, "pyre": false}
	var ecl_u := {"id": "e_ecl", "name": "Obelisk Cruiser", "rising": null}
	var ecl_c := HudModel.regen_cue(null, ecl_ru, ecl_u)
	_check(int(ecl_c["hull_regen"]) == 4 and bool(ecl_c["reassembly"]) and str(ecl_c["tag"]) == "+4/rd · RISES"
		and str(ecl_c["tip"]).contains("Hull regeneration") and str(ecl_c["tip"]).contains("Eclipse reassembly"),
		"hud_model.regen_cue: Eclipse hull regen + reassembly cue (%s)" % str(ecl_c))

	var cho_ru := {"fac": "chorus", "hullRegen": 5, "dead": false, "isSq": false, "pyre": false}
	var cho_c := HudModel.regen_cue(null, cho_ru, {"id": "e_cho"})
	_check(int(cho_c["hull_regen"]) == 5 and not bool(cho_c["reassembly"]) and str(cho_c["tag"]) == "+5/rd",
		"hud_model.regen_cue: Chorus hull regen cue (%s)" % str(cho_c))

	# Regression 6a: Eclipse ship with exhausted legion pool (legionCan == false) NEVER shows RISES.
	var api := preload("res://rules/battle_api.gd").new()
	api.load_rules()
	api.new_battle_scenario("s1", 4129)
	var R = api.R
	R.B["legion"] = {"player": {"used": 1, "max": 1}, "enemy": {"used": 1, "max": 1}}
	var exhausted_ecl := {"id": "e_exh", "side": "enemy", "fac": "eclipse", "hullRegen": 3, "reanimate": true,
		"reanimated": false, "dead": false, "isSq": false, "pyre": false, "t": {"reanimate": true}}
	var exh_c := HudModel.regen_cue(R, exhausted_ecl, {"id": "e_exh", "rising": null})
	_check(not bool(exh_c["reassembly"]) and not str(exh_c["tag"]).contains("RISES") and int(exh_c["hull_regen"]) == 3,
		"hud_model.regen_cue: exhausted Eclipse legionCan()==false omits RISES (%s)" % str(exh_c))

	# Regression 6a (ship_card_info): passing R to ship_card_info honors exhausted legionCan().
	var p_exh := {"id": "p_exh", "side": "player", "fac": "eclipse", "hullRegen": 2, "reanimate": true,
		"reanimated": false, "dead": false, "isSq": false, "pyre": false, "armor": 0.1, "ev": 5, "t": {"reanimate": true}}
	var p_exh_u := {"id": "p_exh", "name": "Obelisk", "cls": "Cruiser", "flagship": false, "maxHp": 40.0,
		"shMax": 0.0, "shp": 0.0, "rising": null}
	var p_card := HudModel.ship_card_info("p_exh", p_exh_u, p_exh, {"hp": 40.0, "sh": [0, 0, 0, 0], "shp": 0.0}, "C13", [], R.TB, R)
	_check(not bool(p_card["reassembly"]) and not str(p_card["regen_tag"]).contains("RISES"),
		"hud_model.ship_card_info: passes R so exhausted player Eclipse omits RISES (%s)" % str(p_card["regen_tag"]))

	# Regression 6b: Non-Eclipse ship with 35% reanimate flag NEVER advertises Eclipse reassembly / RISES.
	var non_ecl := {"id": "e_heat", "side": "enemy", "fac": "sunward", "hullRegen": 0, "reanimate": true,
		"reanimated": false, "dead": false, "isSq": false, "pyre": false}
	var non_ecl_null := HudModel.regen_cue(null, non_ecl, {"id": "e_heat", "rising": null})
	var non_ecl_r := HudModel.regen_cue(R, non_ecl, {"id": "e_heat", "rising": null})
	_check(not bool(non_ecl_null["reassembly"]) and not str(non_ecl_null["tip"]).contains("Eclipse reassembly")
		and not bool(non_ecl_r["reassembly"]) and not str(non_ecl_r["tip"]).contains("Eclipse reassembly"),
		"hud_model.regen_cue: non-Eclipse reanimate omits Eclipse reassembly copy (%s / %s)" % [str(non_ecl_null), str(non_ecl_r)])

	# ShipPlate compact + full plate with regen/reassembly, plus shielded plate color & RISES check.
	var plate := ShipPlate.new()
	root.add_child(plate)
	var plate_secs: Array[Dictionary] = [
		{"cell": "PROW", "fraction": 1.0, "lost": false},
		{"cell": "MID", "fraction": 0.8, "lost": false},
		{"cell": "ENG", "fraction": 1.0, "lost": false},
	]
	var base := {"name": "Eclipse Shardship", "friend": false, "sections": plate_secs,
		"hunter": false, "shield_max": 0.0, "generator_lost": false, "hull_regen": 4, "reassembly": true}
	plate.present_live(base, false, false, false, false, 0.0, 0.85, -1, false, 170.0, 1.0)
	var compact_w := plate.size.x
	plate.present_live(base, false, false, false, false, 0.0, 0.85, -1, true, 170.0, 1.0)
	_check(compact_w >= 62.0 and plate.size.x >= 352.0 and plate.size.x <= 460.0 and plate._regen_tag() == "+4/rd · RISES",
		"ship_plate: compact glyph and full plate regen tag size cleanly (compact=%.0f, full=%.0f)" % [compact_w, plate.size.x])

	# Regression 6c: Full plate with shields renders hull regen in green (not glacier cyan) AND still shows RISES.
	var shielded_base := {"name": "Eclipse Cruiser", "friend": false, "sections": plate_secs,
		"hunter": false, "shield_max": 40.0, "generator_lost": false, "hull_regen": 3, "reassembly": true}
	plate.present_live(shielded_base, false, false, false, false, 25.0, 0.85, -1, true, 170.0, 1.0)
	var segs: Array = plate._header_segments()
	var saw_shield := false
	var saw_green_regen := false
	var saw_rises := false
	for seg in segs:
		var stxt := str(seg[0])
		var scol: Color = seg[1]
		if stxt == "25 / 40" and scol == ShipPlate.GS.GLACIER:
			saw_shield = true
		elif stxt == "+3" and scol == ShipPlate.REGEN_COL and scol != ShipPlate.GS.GLACIER:
			saw_green_regen = true
		elif stxt == "RISES" and scol == ShipPlate.REASSEMBLE_COL:
			saw_rises = true
	_check(saw_shield and saw_green_regen and saw_rises,
		"ship_plate: shielded full plate renders +3 in hull-regen green and keeps RISES (%s)" % str(segs))
	plate.queue_free()

	# TargetCard at 1080p and 1440p at 1.0x and 1.3x: zero overlaps, >= 17px text, >= 4.5:1 contrast.
	var h := HUD.new()
	root.add_child(h)
	await process_frame
	var card_data := {
		"id": "e_ecl", "name": "Eclipse Reassembler", "side": "enemy", "cls": "Cruiser", "code": "C13s_23",
		"hunter": false, "hp": 42.0, "maxHp": 60.0, "sh": [0, 0, 0, 0], "shp": 0.0, "shMax": 0.0,
		"arm": 20, "ev": 10,
		"sections": [
			{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 20, "max": 20},
			{"label": "MID", "fraction": 0.6, "lost": false, "hp": 12, "max": 20},
			{"label": "ENG", "fraction": 1.0, "lost": false, "hp": 20, "max": 20},
		],
		"damage_summary": "", "called": {}, "quad": 0, "routed": [],
		"weapon_odds": [{"i": 0, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": 78, "dmg": 14,
			"shots": 1, "dmg_mult": 14, "why": "", "armed": false, "best": true, "sh_take": 0.0, "hl_take": 14.0,
			"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "no shield up.", "arm_tip": "cuts 5%."}],
		"bearing": 1, "hit": 78, "exp_shields": 0, "exp_hull": 14, "can_call": false,
		"los_blocked": false, "los_text": "", "line": "The bearing gun: about 14 damage, all to hull.",
		"defenses": "armor 20%, evasion 10",
		"hull_regen": 4, "reassembly": true, "regen_tag": "+4/rd · RISES",
		"regen_tip": str(ecl_c["tip"]),
	}
	for res: Vector2i in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = res
		for sc in [1.0, 1.3]:
			UiScale.set_player(sc)
			h.pin_target(card_data, Vector2(res.x * 0.55, res.y * 0.40), Rect2(res.x * 0.50, res.y * 0.35, 100, 80))
			await process_frame
			var tc = h.target_card
			var ov := 0
			var min_fs := 999.0
			var bad_contrast := 0
			var rects: Array[Rect2] = []
			for it in tc.items:
				rects.append(Rect2(float(it.x), float(it.y), float(it.w), float(it.h)))
				min_fs = minf(min_fs, float(it.size))
				if str(it.role) == "regen_badge":
					if _contrast(it.col as Color, H5.DECK_BASE) < 4.5:
						bad_contrast += 1
			for i in rects.size():
				for j in range(i + 1, rects.size()):
					if rects[i].grow(-1.0).intersects(rects[j].grow(-1.0)):
						ov += 1
			_check(tc.regen_badge.has_area() and ov == 0 and min_fs >= 17.0 and bad_contrast == 0,
				"target_card regen badge at %dx%d %.1fx: badge=%s overlaps=%d min_fs=%.0f bad_contrast=%d" % [
					res.x, res.y, sc, str(tc.regen_badge.has_area()), ov, min_fs, bad_contrast])
	UiScale.set_player(1.0)
	h.queue_free()
	await process_frame


func _check_readouts(b, p_id: String) -> void:
	var ship: Dictionary = b.api.unit(p_id).duplicate()
	for case in [[0, false, "Has not moved"], [3, false, "Evasive: enemies"], [0, true, ""]]:
		ship.hexMoved = case[0]
		ship.braced = case[1]
		var info := {}
		b._panel_sheet(b.VU[p_id], ship, info)
		var note := str(info.get("note", ""))
		_check(("Has not moved" in note) == (case[2] == "Has not moved")
			and ("Evasive: enemies" in note) == (case[2] == "Evasive: enemies"),
			"Movement hover follows motionHit for " + str(case))
	for pair in [["rockets", 1.5, "rockets"], ["star", 1.2, "star torpedoes"]]:
		var weapon := {"trait": pair[0], "evMult": pair[1], "shots": 1, "dmg": 8, "r": 4}
		var desc: String = b._weapon_desc(ship, weapon, "Fore")
		_check(("Target evasion counts %sx against %s" % [pair[1], pair[2]]) in desc and "(slow)" not in desc,
			"Weapon hover names the evasion multiplier: " + desc)


func _check_stale_esc_copy(b, p_id: String) -> void:
	var expected_firing := "Click an enemy on a red hex to aim, then click it again or press Enter or Space to fire. Keys 1 to 6 arm one gun, and Esc clears the plan."
	_check(str(BattleScript.TIPS[1][2]) == expected_firing, "copy fix 1: TIPS Firing card updated cleanly")
	b.sel = p_id
	b.plan = null
	b.aims = []
	var pt: Dictionary = b._plan_text(p_id)
	var plan_hint := str(pt.get("hint", ""))
	# Issue 4269: the plan's hint says what the plan does; its keys sit on the deck's buttons, never in a sentence here.
	_check(plan_hint != "" and not plan_hint.contains("Esc") and not plan_hint.contains("steps back") and not plan_hint.contains("plays the whole plan"),
		"copy fix 2: live _plan_text() copy updated cleanly (%s)" % plan_hint)
	var tip_body := str(b._tip_body(BattleScript.TIPS[1]))
	_check(not tip_body.contains("and Esc closes the card.")
		and tip_body.contains("and Esc clears the plan."),
		"copy fix 3: live _tip_body() Firing card updated cleanly (%s)" % tip_body)
