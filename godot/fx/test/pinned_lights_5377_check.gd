extends SceneTree
# Issue 5377 (Carry-Through Order 5A / G4-4): pooled OmniLight3D slot pinning in fx.gd _show_lights().
# Verifies stationary lights stay pinned to their exact _lpool indices across rank-order permutations when
# higher-rank flashes enter/exit, preserving identical top-cap winners, fog_rank < 2 volumetric scatter,
# shadow transitions, tie-rank handling, dark cutoffs (<= 0.03 and NAN), paused hot-light redraws,
# VS_LOSSLESS_PERF6=0 parity, and clean reset/teardown.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DIRECTOR := preload("res://fx/fx_director.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const DT := 1.0 / 30.0
const PERF6_ENV := "VS_LOSSLESS_PERF6"

var failures := 0
var world: Node3D = null
var cam: Camera3D = null


func _init() -> void:
	GUARD.arm(self, "pinned_lights_5377_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + what)


func _make_fx(quality := "max", perf6_env := "", director_on := false, blast_shadows := false, seed_val := 5377) -> FX:
	var had_prev := OS.has_environment(PERF6_ENV)
	var prev_val := OS.get_environment(PERF6_ENV)
	if perf6_env.is_empty():
		OS.unset_environment(PERF6_ENV)
	else:
		OS.set_environment(PERF6_ENV, perf6_env)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({
		"quality": quality,
		"camera": cam,
		"shake": 0.0,
		"director": director_on,
		"blast_shadows": blast_shadows,
		"seed": seed_val,
	})
	if had_prev:
		OS.set_environment(PERF6_ENV, prev_val)
	else:
		OS.unset_environment(PERF6_ENV)
	return fx


func _drop_fx(fx: FX) -> void:
	fx.release(true)
	if fx.get_parent() != null:
		fx.get_parent().remove_child(fx)
	fx.free()


func _find_slot_by_pos(fx: FX, pos: Vector3) -> int:
	for s in fx._lpool.size():
		var l: OmniLight3D = fx._lpool[s]
		if l.visible and l.position.is_equal_approx(pos):
			return s
	return -1


func _slot_signature(l: OmniLight3D) -> Array:
	return [
		l.position.x,
		l.position.y,
		l.position.z,
		l.light_energy,
		l.light_color.r,
		l.light_color.g,
		l.light_color.b,
		l.omni_range,
		l.omni_attenuation,
		l.light_volumetric_fog_energy,
		l.light_specular,
		1.0 if l.shadow_enabled else 0.0,
	]


func _row_signature(ev_k: Array, unit_f: float, scatters: bool) -> Array:
	var pos: Vector3 = ev_k[0]
	var power := float(ev_k[1])
	var col: Color = ev_k[2]
	var reach_v := float(ev_k[3])
	var local_only := bool(ev_k[4])
	var shadow := bool(ev_k[5])
	var spec := float(ev_k[7])
	var want_range := (reach_v if reach_v > 0.0 else FX.LIGHT_REACH) * unit_f
	var want_atten := FX.REACH_ATTEN if reach_v > 0.0 and not local_only else FX.LIGHT_ATTEN
	var want_fog := 1.0 if scatters else 0.0
	var f32 := PackedFloat32Array([power * FX.LIGHT_K, want_range, want_atten, want_fog, spec])
	return [
		pos.x,
		pos.y,
		pos.z,
		f32[0],
		col.r,
		col.g,
		col.b,
		f32[1],
		f32[2],
		f32[3],
		f32[4],
		1.0 if shadow else 0.0,
	]


func _sig_before(a: Array, b: Array) -> bool:
	for i in a.size():
		var af := float(a[i])
		var bf := float(b[i])
		if af != bf:
			return af < bf
	return false


func _actual_multiset(fx: FX) -> Array:
	var out: Array = []
	for s in fx._lpool.size():
		var l: OmniLight3D = fx._lpool[s]
		if l.visible:
			out.append(_slot_signature(l))
	out.sort_custom(_sig_before)
	return out


func _expected_multiset(fx: FX) -> Array:
	var out: Array = []
	var limit := mini(fx._ev.size(), fx._lpool.size())
	var fog_rank := 0
	var unit_f := float(fx.unit)
	for k in limit:
		var ev_k: Array = fx._ev[k]
		var scatters := false
		if not bool(ev_k[4]):
			scatters = fog_rank < 2
			fog_rank += 1
		var power := float(ev_k[1])
		if power <= 0.03 or is_nan(power):
			continue
		out.append(_row_signature(ev_k, unit_f, scatters))
	out.sort_custom(_sig_before)
	return out


func _pool_snapshot(fx: FX) -> Array:
	var out: Array = []
	for s in fx._lpool.size():
		var l: OmniLight3D = fx._lpool[s]
		out.append([
			l.visible,
			l.position,
			l.light_energy,
			l.light_color,
			l.omni_range,
			l.omni_attenuation,
			l.light_volumetric_fog_energy,
			l.light_specular,
			l.shadow_enabled,
			l.is_in_group(DIRECTOR.CUBE_GROUP),
		])
	return out


# 1. Stationary lights stay pinned to their exact _lpool slots across rank-order permutations.
func _check_stationary_pinning() -> void:
	for perf6_env: String in ["", "0"]:
		var tag := "perf6=on" if perf6_env.is_empty() else "VS_LOSSLESS_PERF6=0"
		var fx := _make_fx("max", perf6_env)
		var anchors: Array[Node3D] = []
		var positions: Array[Vector3] = []
		var evs: Array = []
		var srcs: Array = []

		# 6 sustained event lights + 6 persistent light_source anchors at distinct stationary positions.
		for i in 6:
			var p := Vector3(-40.0 + float(i) * 12.0, 2.0, -10.0)
			positions.append(p)
			var ev := fx.light(p, fx.now, 20.0, 2.0 + float(i) * 0.25, Color(0.2 + 0.1 * float(i), 0.5, 0.9), 1, 22.0)
			evs.append(ev)
		for i in 6:
			var nd := Node3D.new()
			nd.position = Vector3(-40.0 + float(i) * 12.0, 2.0, 10.0)
			world.add_child(nd)
			anchors.append(nd)
			positions.append(nd.position)
			var src := fx.light_source(nd, Vector3.ZERO, Color(0.9, 0.4 + 0.08 * float(i), 0.2), 1.8 + float(i) * 0.2, 0.0, 18.0, 0.0)
			srcs.append(src)

		fx.step(0.4)   # past sustain rise so all 12 stationary lights are active
		var base_slots: PackedInt32Array = PackedInt32Array()
		var unique_slots := {}
		for p: Vector3 in positions:
			var s := _find_slot_by_pos(fx, p)
			base_slots.append(s)
			if s >= 0:
				unique_slots[s] = true
		_check(base_slots.size() == 12 and unique_slots.size() == 12 and fx.active_lights() == 12,
			"%s: 12 stationary lights occupy 12 distinct initial slots (%d unique)" % [tag, unique_slots.size()])
		var hints_init := fx._lev_slot.size() == 6 and fx._lsrc_slot.size() == 6
		for i in 6:
			if not hints_init:
				break
			if fx._lev_slot[i] != base_slots[i] or fx._lsrc_slot[i] != base_slots[6 + i]:
				hints_init = false
		_check(hints_init, "%s: _lev_slot and _lsrc_slot store exact initial pinned slots for Pass 1a O(1) hits" % tag)
		_check(_actual_multiset(fx) == _expected_multiset(fx),
			"%s: initial stationary multiset matches rank-order reference" % tag)
		fx.light_moves_take()

		# Inject a much stronger higher-rank transient decay flash right at camera side.
		var flash_pos := Vector3(0.0, 4.0, 5.0)
		fx.light(flash_pos, fx.now, 0.20, 7.8, Color.WHITE, 0, 36.0, true)
		fx.step(DT)
		var moves_enter := fx.light_moves_take()
		var pinned_enter := true
		for i in positions.size():
			if _find_slot_by_pos(fx, positions[i]) != base_slots[i]:
				pinned_enter = false
		var flash_slot := _find_slot_by_pos(fx, flash_pos)
		var hints_enter := fx._lev_slot.size() == 7 and fx._lsrc_slot.size() == 6 and fx._lev_slot[6] == flash_slot
		for i in 6:
			if not hints_enter:
				break
			if fx._lev_slot[i] != base_slots[i] or fx._lsrc_slot[i] != base_slots[6 + i]:
				hints_enter = false
		_check(pinned_enter and hints_enter and flash_slot >= 0 and not unique_slots.has(flash_slot) and fx.active_lights() == 13,
			"%s: higher-rank flash takes free slot %d without shifting any of 12 stationary lights (hints=%s)" % [tag, flash_slot, str(hints_enter)])
		if fx.perf6:
			_check(moves_enter == 1, "%s: entering flash records exactly 1 light move, got %d" % [tag, moves_enter])
		_check(_actual_multiset(fx) == _expected_multiset(fx),
			"%s: multiset with higher-rank flash matches rank-order reference" % tag)

		# Inject 3 more high-rank flashes and completely invert stationary light energies (rank permutation).
		for j in 3:
			fx.light(Vector3(-15.0 + float(j) * 15.0, 6.0, 15.0), fx.now, 0.15, 7.5 - float(j) * 0.2, Color.YELLOW, 0, 28.0, true)
		for i in 6:
			var ev: Array = evs[i]
			ev[3] = 4.5 - float(i) * 0.4
			var src: Dictionary = srcs[i]
			src["base"] = 4.2 - float(i) * 0.35
		fx.step(DT)
		var moves_burst := fx.light_moves_take()
		var pinned_burst := true
		for i in positions.size():
			if _find_slot_by_pos(fx, positions[i]) != base_slots[i]:
				pinned_burst = false
		_check(pinned_burst and fx.active_lights() == 16,
			"%s: burst + rank inversion keeps all 12 stationary lights pinned" % tag)
		if fx.perf6:
			_check(moves_burst == 3, "%s: 3 new flashes + rank inversion records exactly 3 moves, got %d" % [tag, moves_burst])
		_check(_actual_multiset(fx) == _expected_multiset(fx),
			"%s: multiset after burst + rank inversion matches reference" % tag)

		# Steady step with zero new lights: 0 moves and exact slot retention.
		fx.step(DT)
		var moves_steady := fx.light_moves_take()
		if fx.perf6:
			_check(moves_steady == 0, "%s: steady step with decaying flashes records 0 moves, got %d" % [tag, moves_steady])

		# Expire all 4 transient flashes: stationary lights stay in original slots, transient slots turn off cleanly.
		fx.step(0.35)
		var moves_exit := fx.light_moves_take()
		var pinned_exit := true
		for i in positions.size():
			if _find_slot_by_pos(fx, positions[i]) != base_slots[i]:
				pinned_exit = false
		var flash_cleared := flash_slot >= 0 and not (fx._lpool[flash_slot] as OmniLight3D).visible \
			and fx._slot_owner[flash_slot] == null and fx._slot_row[flash_slot] == null
		var hints_exit := fx._lev_slot.size() == 6 and fx._lsrc_slot.size() == 6
		for i in 6:
			if not hints_exit:
				break
			if fx._lev_slot[i] != base_slots[i] or fx._lsrc_slot[i] != base_slots[6 + i]:
				hints_exit = false
		_check(pinned_exit and flash_cleared and hints_exit and fx.active_lights() == 12,
			"%s: expiring flashes release their slots cleanly without shifting stationary lights (hints=%s)" % [tag, str(hints_exit)])
		if fx.perf6:
			_check(moves_exit == 0, "%s: flash expiry records 0 moves, got %d" % [tag, moves_exit])

		for nd: Node3D in anchors:
			nd.queue_free()
		_drop_fx(fx)


# 2. Cap overflow eviction, fog_rank < 2 volumetric scatter invariance, tie ranks, and dark cutoffs.
func _check_eviction_fog_ties_and_dark() -> void:
	var fx := _make_fx("low", "")
	var cap := fx._lpool.size()
	_check(cap == 8, "low quality pool cap is 8 for eviction test (got %d)" % cap)

	# 2a. fog_rank < 2 invariant with local_only wound light at top rank.
	var nd_local := Node3D.new()
	nd_local.position = Vector3(0.0, 2.0, 0.0)
	world.add_child(nd_local)
	fx.light_source(nd_local, Vector3.ZERO, Color(1.0, 0.3, 0.1), 7.0, 0.0, 12.0, 0.0, true)
	var pos_b := Vector3(-10.0, 2.0, 0.0)
	var pos_c := Vector3(10.0, 2.0, 0.0)
	fx.light(pos_b, fx.now, 10.0, 4.0, Color.CYAN, 1, 24.0)
	fx.light(pos_c, fx.now, 10.0, 3.0, Color.GREEN, 1, 24.0)
	fx.step(0.5)
	var s_local := _find_slot_by_pos(fx, nd_local.position)
	var s_b := _find_slot_by_pos(fx, pos_b)
	var s_c := _find_slot_by_pos(fx, pos_c)
	_check(s_local >= 0 and s_b >= 0 and s_c >= 0
		and (fx._lpool[s_local] as OmniLight3D).light_volumetric_fog_energy == 0.0
		and (fx._lpool[s_b] as OmniLight3D).light_volumetric_fog_energy == 1.0
		and (fx._lpool[s_c] as OmniLight3D).light_volumetric_fog_energy == 1.0,
		"local_only light skips fog_rank so ranks 2 and 3 both scatter volumetric fog")
	fx.light_moves_take()

	# Higher-rank non-local flash enters in a free slot: fog_rank < 2 shifts to {flash, B} while C drops to 0.0 in place!
	var pos_d := Vector3(0.0, 3.0, 8.0)
	fx.light(pos_d, fx.now, 0.25, 6.5, Color.WHITE, 0, 30.0, true)
	fx.step(DT)
	var s_d := _find_slot_by_pos(fx, pos_d)
	var fog_moves := fx.light_moves_take()
	var fog_on_slots := 0
	for l: OmniLight3D in fx._lpool:
		if l.visible and l.light_volumetric_fog_energy > 0.5:
			fog_on_slots += 1
	_check(s_d >= 0 and s_d != s_local and s_d != s_b and s_d != s_c
		and _find_slot_by_pos(fx, nd_local.position) == s_local
		and _find_slot_by_pos(fx, pos_b) == s_b
		and _find_slot_by_pos(fx, pos_c) == s_c
		and fog_on_slots == 2
		and (fx._lpool[s_d] as OmniLight3D).light_volumetric_fog_energy == 1.0
		and (fx._lpool[s_b] as OmniLight3D).light_volumetric_fog_energy == 1.0
		and (fx._lpool[s_c] as OmniLight3D).light_volumetric_fog_energy == 0.0
		and fog_moves == 1,
		"entering top non-local light takes fog scatter in slot %d while B/C stay pinned (moves=%d)" % [s_d, fog_moves])
	_check(_actual_multiset(fx) == _expected_multiset(fx),
		"fog_rank transition multiset matches rank-order reference")

	# Expire D: C reclaims fog scatter in its pinned slot with 0 moves.
	fx.step(0.35)
	_check((fx._lpool[s_c] as OmniLight3D).light_volumetric_fog_energy == 1.0
		and (fx._lpool[s_b] as OmniLight3D).light_volumetric_fog_energy == 1.0
		and fx.light_moves_take() == 0,
		"after top flash expires, C regains fog scatter in place with 0 moves")
	nd_local.queue_free()
	_drop_fx(fx)

	# 2b. Cap overflow eviction: 8 active lights, 9th stronger light evicts ONLY the weakest slot.
	fx = _make_fx("low", "")
	var ring_pos: Array[Vector3] = []
	for i in cap:
		var p := Vector3(-35.0 + float(i) * 10.0, 2.0, 0.0)
		ring_pos.append(p)
		# Rank strictly descends with i: index 7 is weakest.
		fx.light(p, fx.now, 10.0, 6.0 - float(i) * 0.5, Color(0.2 + 0.1 * float(i), 0.7, 0.4), 1, 20.0)
	fx.step(0.5)
	var before_slots := PackedInt32Array()
	for i in cap:
		before_slots.append(_find_slot_by_pos(fx, ring_pos[i]))
	fx.light_moves_take()

	var invader := Vector3(0.0, 5.0, 4.0)
	fx.light(invader, fx.now, 0.25, 7.5, Color.MAGENTA, 0, 26.0, true)
	fx.step(DT)
	var evict_moves := fx.light_moves_take()
	var top7_pinned := true
	for i in cap - 1:
		if _find_slot_by_pos(fx, ring_pos[i]) != before_slots[i]:
			top7_pinned = false
	var weakest_evicted := _find_slot_by_pos(fx, ring_pos[cap - 1]) == -1
	var invader_slot := _find_slot_by_pos(fx, invader)
	_check(top7_pinned and weakest_evicted and invader_slot == before_slots[cap - 1] and evict_moves == 1,
		"cap overflow evicts only weakest slot %d for invader (slot=%d, moves=%d)" % [before_slots[cap - 1], invader_slot, evict_moves])
	_check(_actual_multiset(fx) == _expected_multiset(fx),
		"cap overflow multiset matches rank-order reference")

	# Invader expires -> weakest (still alive in _lev) re-enters the freed slot cleanly!
	fx.step(0.35)
	var reenter_ok := _find_slot_by_pos(fx, ring_pos[cap - 1]) == before_slots[cap - 1]
	for i in cap - 1:
		if _find_slot_by_pos(fx, ring_pos[i]) != before_slots[i]:
			reenter_ok = false
	_check(reenter_ok and fx.active_lights() == cap and _actual_multiset(fx) == _expected_multiset(fx),
		"evicted light re-enters freed slot once invader expires without disturbing top 7")
	_drop_fx(fx)

	# 2c. Tie ranks & identical positions: distinct emitters keep distinct slots and never collide.
	fx = _make_fx("low", "")
	var shared_pos := Vector3(4.0, 2.0, -4.0)
	var tie_events: Array = []
	for i in 4:
		tie_events.append(fx.light(shared_pos, fx.now, 10.0, 3.0, Color(0.2 * float(i + 1), 0.5, 0.8), 1, 20.0))
	fx.step(0.5)
	var tie_slots := {}
	for i in 4:
		var ev_i: Array = tie_events[i]
		for s in fx._lpool.size():
			if is_same(fx._slot_owner[s], ev_i):
				tie_slots[i] = s
	var distinct_tie := {}
	for s_val: int in tie_slots.values():
		distinct_tie[s_val] = true
	fx.light_moves_take()
	fx.light(Vector3(-20.0, 2.0, 0.0), fx.now, 0.2, 6.0, Color.WHITE, 0, 25.0, true)
	fx.step(DT)
	var tie_pinned := true
	for i in 4:
		var s_old := int(tie_slots.get(i, -1))
		if s_old < 0 or not is_same(fx._slot_owner[s_old], tie_events[i]):
			tie_pinned = false
	_check(tie_slots.size() == 4 and distinct_tie.size() == 4 and tie_pinned and fx.light_moves_take() == 1,
		"4 tie-rank same-position lights occupy 4 distinct pinned slots without colliding")
	_drop_fx(fx)

	# 2d. Dark cutoff (<= 0.03 and NAN) releases slots cleanly and allows re-lighting.
	fx = _make_fx("max", "")
	var e_keep := fx.light(Vector3(-12.0, 2.0, 0.0), fx.now, 10.0, 4.0, Color.ORANGE, 1, 22.0)
	var e_dim := fx.light(Vector3(0.0, 2.0, 0.0), fx.now, 10.0, 4.0, Color.CYAN, 1, 22.0)
	var e_nan := fx.light(Vector3(12.0, 2.0, 0.0), fx.now, 10.0, 4.0, Color.YELLOW, 1, 22.0)
	fx.step(0.5)
	var s_keep := _find_slot_by_pos(fx, Vector3(-12.0, 2.0, 0.0))
	var s_dim := _find_slot_by_pos(fx, Vector3(0.0, 2.0, 0.0))
	var s_nan := _find_slot_by_pos(fx, Vector3(12.0, 2.0, 0.0))
	fx.light_moves_take()
	e_dim[3] = 0.02   # <= 0.03 cutoff
	e_nan[3] = NAN
	fx.step(DT)
	_check(_find_slot_by_pos(fx, Vector3(-12.0, 2.0, 0.0)) == s_keep
		and not (fx._lpool[s_dim] as OmniLight3D).visible and fx._row_on[s_dim] == 0 and fx._slot_owner[s_dim] == null
		and not (fx._lpool[s_nan] as OmniLight3D).visible and fx._row_on[s_nan] == 0 and fx._slot_owner[s_nan] == null
		and fx.active_lights() == 1 and fx.light_moves_take() == 0,
		"dark cutoff (<= 0.03 and NAN) turns off slots cleanly and leaves sibling pinned with 0 moves")
	e_dim[3] = 4.0
	fx.step(DT)
	var s_dim_back := _find_slot_by_pos(fx, Vector3(0.0, 2.0, 0.0))
	_check(_find_slot_by_pos(fx, Vector3(-12.0, 2.0, 0.0)) == s_keep and s_dim_back >= 0 and s_dim_back != s_keep and fx.active_lights() == 2,
		"dimmed light re-lights cleanly without moving pinned sibling")
	_check(e_keep.size() == 13 and e_dim.size() == 13, "event array size 13 invariant preserved")
	_drop_fx(fx)


# 3. Shadow flag transitions and CUBE_GROUP accounting when pinned or reused.
func _check_shadow_transitions() -> void:
	var fx := _make_fx("max", "", true, true)
	if fx.compat:
		_check(true, "compat renderer skips blast shadows")
		_drop_fx(fx)
		return
	var p_base := Vector3(-15.0, 2.0, 0.0)
	fx.light(p_base, fx.now, 10.0, 3.0, Color.ORANGE, 1, 20.0)
	fx.step(0.5)
	var s_base := _find_slot_by_pos(fx, p_base)
	fx.light_moves_take()

	var p_blast := Vector3(5.0, 2.0, 0.0)
	fx.light(p_blast, fx.now, 0.20, 10.0, Color.WHITE, 0, 48.0, true, true)
	fx.step(DT)
	var s_blast := _find_slot_by_pos(fx, p_blast)
	if s_blast < 0:
		_check(false, "blast shadow light failed to activate in _lpool")
		_drop_fx(fx)
		return
	var l_blast: OmniLight3D = fx._lpool[s_blast]
	_check(_find_slot_by_pos(fx, p_base) == s_base and s_blast >= 0 and s_blast != s_base
		and l_blast.shadow_enabled and fx._row_on[s_blast] == 3 and l_blast.is_in_group(DIRECTOR.CUBE_GROUP)
		and fx.shadowed_lights() == 1 and fx.light_moves_take() == 1,
		"blast shadow takes free slot %d with shadow_enabled and CUBE_GROUP while base stays in slot %d" % [s_blast, s_base])

	# Same-frame reuse: blast expires while a new non-shadow light enters and reuses s_blast.
	var p_new := Vector3(20.0, 2.0, 0.0)
	fx.light(p_new, fx.now + 0.30, 2.0, 4.0, Color.CYAN, 1, 24.0)
	fx.step(0.35)
	var s_new := _find_slot_by_pos(fx, p_new)
	var l_reused: OmniLight3D = fx._lpool[s_blast]
	_check(_find_slot_by_pos(fx, p_base) == s_base and s_new == s_blast
		and not l_reused.shadow_enabled and fx._row_on[s_blast] == 1 and not l_reused.is_in_group(DIRECTOR.CUBE_GROUP)
		and fx.shadowed_lights() == 0,
		"non-shadow light reusing former blast slot %d clears shadow_enabled, _row_on=1, and CUBE_GROUP" % s_blast)
	_drop_fx(fx)


# 4. Paused _redraw_hot_lights() updates the pinned slot even when its _ev rank index differs from its _lpool slot.
func _check_paused_hot_redraw() -> void:
	var fx := _make_fx("max", "")
	var p_a := Vector3(-18.0, 2.0, 0.0)
	var p_b := Vector3(18.0, 2.0, 0.0)
	fx.light(p_a, fx.now, 10.0, 4.5, Color.BLUE, 1, 22.0)
	fx.step(1.0)   # p_a settles into slot 0 at full sustain power
	var s_a := _find_slot_by_pos(fx, p_a)
	var ev_hot := fx.light(p_b, fx.now, 2.0, 3.0, Color.ORANGE, 1, 22.0)
	fx.hot_light(ev_hot, Color.WHITE, Color.ORANGE, FX.HOT_SPEC, Vector3(2.0, 0.0, 0.0))
	fx.step(0.08)   # ev_hot enters free slot 1 while mid-heat (0.04 < 0.08 < HOT_LIGHT_S)
	var s_hot := -1
	for s in fx._lpool.size():
		if is_same(fx._slot_owner[s], ev_hot):
			s_hot = s
			break
	# Boost ev_hot so it ranks at _ev[0] while remaining pinned in slot s_hot != 0!
	ev_hot[3] = 9.0
	fx.step(0.02)   # age 0.10 < HOT_LIGHT_S: still heated and slid, now highest rank (_ev[0])
	var rank_moved_to_zero := not fx._ev.is_empty() and is_same(fx._ev[0][8], ev_hot)
	var still_pinned := s_a == 0 and s_hot > 0 and is_same(fx._slot_owner[s_hot], ev_hot) and _find_slot_by_pos(fx, p_a) == s_a
	if s_hot <= 0:
		_check(false, "hot light was not pinned to a non-zero slot (s_hot=%d)" % s_hot)
		_drop_fx(fx)
		return
	var l_hot: OmniLight3D = fx._lpool[s_hot]
	var hot_spec_before := l_hot.light_specular
	var hot_pos_before := l_hot.position
	var was_heated := not hot_pos_before.is_equal_approx(p_b) and hot_spec_before > float(ev_hot[11]) + 0.05

	# Toggle Reduce Flashing while paused (no step): _redraw_hot_lights must update l_hot at s_hot, not slot 0!
	fx.reduce_flashing = true
	var cooled_ok := l_hot.position.is_equal_approx(p_b) and is_equal_approx(l_hot.light_specular, float(ev_hot[11])) \
		and (fx._lpool[s_a] as OmniLight3D).position.is_equal_approx(p_a)
	fx.reduce_flashing = false
	var reheated_ok := l_hot.position.is_equal_approx(hot_pos_before) and is_equal_approx(l_hot.light_specular, hot_spec_before)
	# Next step after _redraw_hot_lights set _row_step = -2 must resync via _read_rows() without unpinning.
	fx.step(DT)
	var pinned_after_resync := is_same(fx._slot_owner[s_hot], ev_hot) and _find_slot_by_pos(fx, p_a) == s_a
	_check(rank_moved_to_zero and still_pinned and was_heated and cooled_ok and reheated_ok and pinned_after_resync,
		"paused _redraw_hot_lights updates pinned slot %d (ev index 0) and preserves pinning across _read_rows resync" % s_hot)
	_drop_fx(fx)


# 5. Seeded 30-step VS_LOSSLESS_PERF6=0 vs perf6=on slot-for-slot parity check.
func _check_perf6_parity() -> void:
	var fx_old := _make_fx("low", "0", false, false, 5378)
	var fx_new := _make_fx("low", "", false, false, 5378)
	_check(not fx_old.perf6 and fx_new.perf6, "parity harness exercises both perf6=false and perf6=true")
	var rng := RandomNumberGenerator.new()
	rng.seed = 537705
	var anchors: Array[Node3D] = []
	for k in 3:
		var nd := Node3D.new()
		nd.position = Vector3(-15.0 + float(k) * 15.0, 1.5, -8.0)
		world.add_child(nd)
		anchors.append(nd)
		for f: FX in [fx_old, fx_new]:
			f.light_source(nd, Vector3.ZERO, Color(0.8, 0.4 + 0.15 * float(k), 0.2), 2.0 + float(k) * 0.4, 0.15, 16.0, float(k), k == 0)
	var exact_parity := true
	var multiset_ok := true
	for step_i in 30:
		if step_i % 2 == 0:
			var count := rng.randi_range(1, 3)
			for _j in count:
				var p := Vector3(rng.randf_range(-30.0, 30.0), rng.randf_range(0.0, 6.0), rng.randf_range(-20.0, 20.0))
				var life := rng.randf_range(0.12, 0.6)
				var peak := rng.randf_range(0.8, 7.5)
				var col := Color(rng.randf(), rng.randf(), rng.randf())
				var shape := 0 if rng.randf() < 0.6 else 1
				var reach := 0.0 if rng.randf() < 0.4 else rng.randf_range(14.0, 34.0)
				for f: FX in [fx_old, fx_new]:
					f.light(p, f.now, life, peak, col, shape, reach, true)
		fx_old.step(DT)
		fx_new.step(DT)
		if _pool_snapshot(fx_old) != _pool_snapshot(fx_new):
			exact_parity = false
		if _actual_multiset(fx_new) != _expected_multiset(fx_new):
			multiset_ok = false
	_check(exact_parity and multiset_ok,
		"30 seeded overflow steps match slot-for-slot between VS_LOSSLESS_PERF6=0 and default, and match rank-order reference")
	for nd: Node3D in anchors:
		nd.queue_free()
	_drop_fx(fx_old)
	_drop_fx(fx_new)


# 6. reset_encounter(), direct _lev.clear(), and release() clear all slot-ownership state cleanly.
func _check_reset_and_clear_hygiene() -> void:
	var fx := _make_fx("max", "")
	for i in 5:
		fx.light(Vector3(float(i) * 8.0, 2.0, 0.0), fx.now, 10.0, 4.0, Color.ORANGE, 1, 20.0)
	fx.step(0.5)
	_check(fx.active_lights() == 5, "reset test starts with 5 active lights")

	fx.reset_encounter()
	var owners_clear := true
	for s in fx._slot_owner.size():
		if fx._slot_owner[s] != null or fx._slot_row[s] != null or (fx._lpool[s] as OmniLight3D).visible:
			owners_clear = false
	_check(owners_clear and fx._lev_slot.is_empty() and fx._lsrc_slot.is_empty() and fx.light_moves_take() == 0,
		"reset_encounter clears all _slot_owner, _slot_row, hint arrays, visible lights, and light_moves")

	# Battle 2 after reset_encounter places cleanly starting at slot 0.
	var p2 := Vector3(7.0, 2.0, 3.0)
	fx.light(p2, fx.now, 5.0, 4.0, Color.CYAN, 1, 20.0)
	fx.step(0.4)
	_check(_find_slot_by_pos(fx, p2) == 0 and fx.active_lights() == 1,
		"battle 2 after reset_encounter cleanly allocates slot 0")

	# Direct _lev.clear() + replacement light does not confuse hint tracking.
	fx._lev.clear()
	var p3 := Vector3(-7.0, 2.0, -3.0)
	fx.light(p3, fx.now, 5.0, 4.0, Color.GREEN, 1, 20.0)
	fx.step(0.4)
	_check(_find_slot_by_pos(fx, p3) == 0 and fx.active_lights() == 1 and fx._lev_slot.size() == 1 and fx._lev_slot[0] == 0,
		"direct _lev.clear() + replacement light cleanly takes slot 0 and updates _lev_slot")

	# Compaction check: when _lev[0] expires while _lev[1] survives, _lev_slot compacts in lockstep.
	fx._lev.clear()
	var p_short := Vector3(-4.0, 2.0, 0.0)
	var p_long := Vector3(4.0, 2.0, 0.0)
	fx.light(p_short, fx.now, 0.20, 5.0, Color.WHITE, 0, 20.0, true)
	fx.light(p_long, fx.now, 5.0, 4.0, Color.ORANGE, 1, 20.0)
	fx.step(0.10)
	var s_long := _find_slot_by_pos(fx, p_long)
	fx.step(0.25)   # p_short expires; p_long compacts from _lev[1] to _lev[0]
	_check(s_long >= 0 and _find_slot_by_pos(fx, p_long) == s_long
		and fx._lev.size() == 1 and fx._lev_slot.size() == 1 and fx._lev_slot[0] == s_long,
		"expiring _lev[0] compacts _lev_slot in lockstep so surviving _lev[1] keeps Pass 1a hint %d" % s_long)

	fx.release(true)
	var release_clear := fx._lev_slot.is_empty() and fx._lsrc_slot.is_empty()
	for s in fx._slot_owner.size():
		if fx._slot_owner[s] != null or fx._slot_row[s] != null:
			release_clear = false
	_check(release_clear, "release() clears all slot ownership and hint arrays")
	if fx.get_parent() != null:
		fx.get_parent().remove_child(fx)
	fx.free()


func _run() -> void:
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	cam.position = Vector3(0.0, 80.0, 95.0)
	world.add_child(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.current = true
	await process_frame

	_check_stationary_pinning()
	_check_eviction_fog_ties_and_dark()
	_check_shadow_transitions()
	_check_paused_hot_redraw()
	_check_perf6_parity()
	_check_reset_and_clear_hygiene()

	world.queue_free()
	await process_frame
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	_check(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) <= orphans,
		"pinned_lights_5377_check leaves zero orphan nodes")
	print("PINNED_LIGHTS_5377 %d failures" % failures)
	quit(0 if failures == 0 else 1)
