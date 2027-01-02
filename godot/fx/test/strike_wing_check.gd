extends SceneTree
# Issue 4969 (Phase 2 Weapon FX F3): real 3-craft / 6-Chorus pooled attack wings,
# parked craft hide/restore, short-pass early-fire fix, and zero ObjectDB leaks.
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const SV := preload("res://render/ship_view.gd")
const CRAFT := preload("res://render/squadron_craft.gd")
const WING := preload("res://render/squadron_wing.gd")
const ALT := preload("res://render/altitude_band.gd")
const HT := preload("res://render/hull_table.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const WEAP := preload("res://fx/fx_weapons.gd")

const WINGED := [
	["sunward", "fighter", "guns", 3, 3],
	["sunward", "bomber", "bombs", 2, 3],
	["hullbreakers", "fighter", "guns", 3, 3],
	["hullbreakers", "bomber", "bombs", 2, 3],
	["meridian", "fighter", "guns", 3, 3],
	["meridian", "bomber", "bombs", 2, 3],
	["glasswrights", "fighter", "guns", 3, 3],
	["glasswrights", "bomber", "bombs", 2, 3],
	["chorus", "spore", "sporeb", 2, 6],
]

var failures := 0
var checks := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("strike_wing_check FAIL: " + label)


func _init() -> void:
	GUARD.arm(self, "strike_wing_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _make_target(world: Node3D, fx: FX, id: String, pos: Vector3, faction := "eclipse") -> SV:
	var sv := SV.new()
	world.add_child(sv)
	sv.set_process(false)
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	sv.L = 20.0
	var bm := BoxMesh.new()
	bm.size = Vector3(20.0, 4.0, 6.0)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	var mi := MeshInstance3D.new()
	mi.mesh = am
	sv.add_child(mi)
	sv.position = pos
	fx.add_ship(id, sv, {"faction": faction, "cls": "Cruiser", "size": 0.8, "meshes": [mi], "shielded": false})
	return sv


func _make_wing(world: Node3D, fx: FX, id: String, fac: String, kind: String, pos: Vector3) -> SV:
	var unit := {"id": id, "fac": fac, "tpl": kind, "cls": "Squadron", "squadron": true, "facing": 0}
	var sv := SV.new()
	world.add_child(sv)
	sv.setup(unit, pos)
	sv.set_band(ALT.WING)
	sv.set_process(false)
	sv.hull.set_process(false)
	fx.add_ship(id, sv, {"faction": fac, "squadron": true, "meshes": sv.meshes})
	return sv


func _all_craft_visible(sv: SV, want: bool) -> bool:
	if not is_instance_valid(sv) or not is_instance_valid(sv.hull):
		return false
	for c in sv.hull.craft:
		if not is_instance_valid(c) or (c as Node3D).visible != want:
			return false
	for tr in sv.hull.trails:
		var rn = tr.get("node", null)
		if is_instance_valid(rn) and (rn as Node3D).visible != want:
			return false
	return true


func _collect_emitted_births(fx: FX, lk: String) -> Array:
	var pool_name := "smk" if lk == "bombs" else ("spr" if lk == "sporeb" else "stk")
	var want_kind := WEAP.BOLT_BOMB if lk == "bombs" else (WEAP.BOLT_BIO if lk == "sporeb" else WEAP.BOLT_SHELL)
	var kind_off := 19 if pool_name == "stk" else 18
	var pool = fx.pools[pool_name]
	var step := int(pool.vpp) * POOLS.STRIDE
	var out: Array = []
	for p_idx in int(pool.n_pending):
		var off := p_idx * step
		if roundi(float(pool.pending[off + kind_off])) == want_kind:
			out.append([float(pool.pending[off + 7]), float(pool.pending[off + 11]), -float(pool.pending[off + 0])])
	for r: Dictionary in fx.dstate.get("craft_runs", []):
		if r.has("shots"):
			for sh: Dictionary in r["shots"]:
				var at := float(sh["at"])
				var stop := float(sh["stop"])
				out.append([at, stop - at if stop > 0.0 else 0.1, stop])
	return out


func _runs_window(fx: FX) -> Vector2:
	var lo := INF
	var hi := -INF
	for r: Dictionary in fx.dstate.get("craft_runs", []):
		lo = minf(lo, float(r["t0"]))
		hi = maxf(hi, float(r["t0"]) + float(r["life"]))
	return Vector2(lo, hi)


func _flush_pools(fx: FX) -> void:
	for k in ["stk", "smk", "spr"]:
		fx.pools[k].flush()


func _run() -> void:
	var api := API.new()
	check(api.load_rules() == "", "rules load")
	api.new_battle_scenario("s1")
	check(api.R.FACTIONS.eclipse.sq == null, "Eclipse stays wingless in rules")
	check(CRAFT.DEFAULT_KIND.get("eclipse", "") == "", "Eclipse stays wingless in craft defaults")

	var world := Node3D.new()
	root.add_child(world)
	var orphans_start := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "shake": 0.0, "seed": 4969})

	var tgt := _make_target(world, fx, "tgt", Vector3(HT.HEX_ACROSS, 0.0, 0.0), "eclipse")

	# 1. All 5 winged factions + all 3 craft kinds: air craft == board wing count, parked hide/restore, warm pool reuse.
	for row in WINGED:
		var fac: String = row[0]
		var kind: String = row[1]
		var weapon: String = row[2]
		var shot_n: int = row[3]
		var want_air: int = row[4]
		var wid := "w_%s_%s" % [fac, kind]
		var wing := _make_wing(world, fx, wid, fac, kind, Vector3.ZERO)
		check(wing.hull.craft.size() == want_air, "%s %s board wing has %d craft" % [fac, kind, want_air])
		var shots := []
		var hits := []
		for j in shot_n:
			shots.append(true)
			hits.append({"shield": 0, "hull": 2, "section": "mid", "crit": false})

		# Cold first attack: builds want_air craft, hides parked craft meshes only (view stays visible), restores on return.
		_flush_pools(fx)
		var res1: Dictionary = fx.volley(wid, "sq", "tgt", {"weapon_id": weapon, "shots": shots, "hits": hits})
		var runs1: Array = fx.dstate.get("craft_runs", [])
		check(runs1.size() == want_air, "%s %s air craft (%d) == board wing (%d)" % [fac, kind, runs1.size(), want_air])
		check(wing.visible, "%s %s ShipView stays visible during attack" % [fac, kind])
		var first_ids := {}
		var min_t0 := INF
		var max_t1 := -INF
		for r: Dictionary in runs1:
			first_ids[(r["node"] as Object).get_instance_id()] = true
			min_t0 = minf(min_t0, float(r["t0"]))
			max_t1 = maxf(max_t1, float(r["t0"]) + float(r["life"]))

		# Verify zero pre-birth fire on this real 1-hex pass!
		var emitted := _collect_emitted_births(fx, weapon)
		check(not emitted.is_empty(), "%s %s emits live visual fire" % [fac, kind])
		for pair: Array in emitted:
			check(float(pair[0]) >= min_t0 - 1e-5, "%s %s never fires before craft birth (%.4f < %.4f)" % [fac, kind, float(pair[0]), min_t0])
			check(float(pair[1]) > 0.0, "%s %s keeps positive flight interval (%.4f)" % [fac, kind, float(pair[1])])

		# Step mid-pass: parked craft hidden while ShipView stays visible.
		var mid_dt := maxf((min_t0 + max_t1) * 0.5 - fx.now, 0.02)
		fx.step(mid_dt)
		check(wing.visible, "%s %s ShipView remains visible mid-pass" % [fac, kind])
		check(_all_craft_visible(wing, false), "%s %s parked craft meshes hide mid-pass" % [fac, kind])

		# Step past last return + trail expiry: parked craft restored, runs recycled to craft_pool.
		fx.step(maxf(max_t1 - fx.now + 0.85, 1.5))
		check(fx.dstate.get("craft_runs", []).is_empty(), "%s %s runs cleared after pass" % [fac, kind])
		check(_all_craft_visible(wing, true), "%s %s parked craft restore on completion" % [fac, kind])

		# Warm second attack: zero new WING builds, zero frees, exact instance reuse.
		var stats_before: Dictionary = (fx.dstate.get("craft_pool_stats", {}) as Dictionary).duplicate()
		var res2: Dictionary = fx.volley(wid, "sq", "tgt", {"weapon_id": weapon, "shots": shots, "hits": hits})
		var runs2: Array = fx.dstate.get("craft_runs", [])
		var stats_after: Dictionary = fx.dstate.get("craft_pool_stats", {})
		check(runs2.size() == want_air, "%s %s warm repeat flies %d craft" % [fac, kind, want_air])
		check(int(stats_after.get("builds", -1)) == int(stats_before.get("builds", 0)), "%s %s warm repeat allocates 0 new craft" % [fac, kind])
		check(int(stats_after.get("frees", -1)) == int(stats_before.get("frees", 0)), "%s %s warm repeat frees 0 craft" % [fac, kind])
		check(int(stats_after.get("reuses", 0)) - int(stats_before.get("reuses", 0)) == want_air, "%s %s warm repeat reuses %d pooled craft" % [fac, kind, want_air])
		for r: Dictionary in runs2:
			check(first_ids.has((r["node"] as Object).get_instance_id()), "%s %s warm repeat reuses pooled SquadronWing instance" % [fac, kind])
		check(res1["impacts"].size() == shot_n and res2["impacts"].size() == shot_n, "%s %s impact count preserved" % [fac, kind])
		fx.step(2.5)
		check(_all_craft_visible(wing, true), "%s %s parked craft restore after warm repeat" % [fac, kind])
		fx.remove_ship(wid)
		wing.queue_free()
		await process_frame

	# 2. Compatibility: single-shot and no-wing volleys still fly 3 craft per shot.
	fx.volley_at(Vector3.ZERO, "sq", Vector3(40.0, 0.0, 0.0), {"faction": "sunward", "weapon_id": "guns", "shots": [false]})
	check(fx.dstate.get("craft_runs", []).size() == 3, "point volley with no wing keeps 3 craft")
	fx.step(3.0)

	# 3. Mid-pass interruption: death, ordered away (play_path / snap_to), and encounter reset restore parked craft at once.
	var w_die := _make_wing(world, fx, "w_die", "sunward", "fighter", Vector3.ZERO)
	fx.volley("w_die", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var win_die := _runs_window(fx)
	fx.step(maxf((win_die.x + win_die.y) * 0.5 - fx.now, 0.02))
	check(_all_craft_visible(w_die, false), "w_die parked craft hide during pass")
	w_die.dead = true
	check(_all_craft_visible(w_die, true), "mid-pass death restores parked craft immediately")
	fx.step(0.1)
	check(_all_craft_visible(w_die, true) and not w_die.hull.active, "dead wing stays restored and inactive through remaining runs")
	fx.step(2.5)
	fx.remove_ship("w_die")
	w_die.queue_free()
	await process_frame

	var w_move := _make_wing(world, fx, "w_move", "meridian", "bomber", Vector3.ZERO)
	fx.volley("w_move", "sq", "tgt", {"weapon_id": "bombs", "shots": [true, true], "hits": [{"hull": 1}, {"hull": 1}]})
	var win_move := _runs_window(fx)
	fx.step(maxf((win_move.x + win_move.y) * 0.5 - fx.now, 0.02))
	check(_all_craft_visible(w_move, false), "w_move parked craft hide during pass")
	w_move.play_path([{"s": 0.0, "pos": Vector3.ZERO}, {"s": 10.0, "pos": Vector3(10.0, 0.0, 0.0)}],
		[{"s": 0.0, "yaw": 0.0}], [{"s": 0.0, "y": 0.0}], 10.0, 0.5)
	check(_all_craft_visible(w_move, false), "ordering wing along play_path keeps unlanded parked craft hidden while airborne wing returns")
	fx.step(0.1)
	check(_all_craft_visible(w_move, false), "moving wing stays non-duplicated while airborne pass finishes")
	fx.step(2.5)
	check(_all_craft_visible(w_move, true), "moving wing restores parked craft cleanly once returning craft land")
	w_move.snap_to(Vector3(10.0, 0.0, 0.0), 0.0)
	fx.volley("w_move", "sq", "tgt", {"weapon_id": "bombs", "shots": [true, true], "hits": [{"hull": 1}, {"hull": 1}]})
	var win_snap := _runs_window(fx)
	fx.step(maxf((win_snap.x + win_snap.y) * 0.5 - fx.now, 0.02))
	w_move.snap_to(Vector3.ZERO, 0.0)
	check(_all_craft_visible(w_move, true), "snap_to mid-pass restores parked craft immediately")
	fx.step(2.5)
	fx.remove_ship("w_move")
	w_move.queue_free()
	await process_frame

	# 4. SquadronWing.rearm() without craft_gun meta, with cached false, and with Glasswright fitted gun mount reset.
	var plain := WING.new()
	world.add_child(plain)
	plain.setup("sunward", "fighter", 2.0, 1, 0.1)
	plain.set_process(false)
	check(not plain.has_meta("craft_gun"), "plain craft starts without craft_gun meta")
	plain.rearm(HT.craft_length(), 0.9)
	check(not plain.has_meta("craft_gun") and is_equal_approx(plain.clock, 0.0), "rearm without craft_gun meta stays clean")
	plain.set_meta("craft_gun", false)
	plain.rearm(HT.craft_length(), 1.1)
	check(plain.has_meta("craft_gun") and plain.get_meta("craft_gun") == false, "rearm preserves cached false craft_gun marker")
	if plain.has_meta("craft_gun"):
		plain.remove_meta("craft_gun")
	plain.queue_free()
	await process_frame

	# Pooled Glasswright fighter reuse preserves cached craft_gun (false when unfitted, HULL Object when fitted).
	var gw_r1 := WEAP._craft_run(fx, "glasswrights", "fighter", Vector3.ZERO, Vector3(30.0, 0.0, 0.0), fx.now, 0.4, HT.craft_length(), {}, Vector3(20.0, 0.0, 0.0))
	var gw_n1: Node3D = gw_r1["node"]
	check(gw_n1.has_meta("craft_gun"), "Glasswright attack run caches craft_gun metadata")
	var gw_cached: Variant = gw_n1.get_meta("craft_gun") if gw_n1.has_meta("craft_gun") else null
	check(gw_cached is Object or gw_cached == false, "Glasswright cached craft_gun is either HULL Object or false")
	fx.step(1.2)
	var gw_r2 := WEAP._craft_run(fx, "glasswrights", "fighter", Vector3.ZERO, Vector3(30.0, 0.0, 0.0), fx.now, 0.4, HT.craft_length(), {}, Vector3(20.0, 0.0, 0.0))
	var gw_n2: Node3D = gw_r2["node"]
	var gw_cached2: Variant = gw_n2.get_meta("craft_gun") if gw_n2.has_meta("craft_gun") else null
	check(gw_n2 == gw_n1 and gw_n2.has_meta("craft_gun") and gw_cached2 == gw_cached, "warm Glasswright reuse keeps cached craft_gun without rescan")
	check(gw_r2.has("gun") == (gw_cached2 is Object), "warm Glasswright run attaches gun iff cached craft_gun is Object")
	fx.step(1.2)

	var gw := WING.new()
	world.add_child(gw)
	gw.setup("glasswrights", "fighter", 2.0, 1, 0.25)
	gw.set_process(false)
	var body := gw.craft[0] as Node3D
	var tur := Node3D.new()
	tur.name = "turret_0"
	tur.set_meta("extras", {"kind": "turret", "skin_bone": "gun_bone", "skin_yaw": 180.0, "skin_role": "weapon"})
	body.add_child(tur)
	var rig := Skeleton3D.new()
	var b_idx := rig.add_bone("gun_bone")
	rig.set_bone_rest(b_idx, Transform3D.IDENTITY)
	tur.add_child(rig)
	var muz := Node3D.new()
	muz.name = "hp_w0_guns_T_0"
	muz.position = Vector3(0.4, 0.0, 0.0)
	tur.add_child(muz)
	var mount := HULL.new()
	mount._read_turrets(body)
	mount._read_points(body)
	gw.set_meta("craft_gun", mount)
	check(mount.flex_mounts.size() == 1, "synthetic Glasswright fitted gun mount builds cleanly")
	gw.visible = true
	gw.position = Vector3(12.0, 4.0, -3.0)
	for f in 5:
		gw.step(0.05)
	mount.turret_aim(0, Vector3(20.0, 0.0, 20.0), 0.0)
	mount.turret_release(0, 0.4)
	mount.turret_step(0.5)
	check(absf(float(mount.turrets[0]["yaw"])) > 10.0, "fitted Glasswright gun traverses before rearm")
	mount.jam_turret(0, 25.0, 5.0, 0.5)
	check(mount.turrets[0].has("jam") and mount.turrets[0].has("busy") and not gw.trails[0]["hist"].is_empty(),
		"jam, busy, and trail history present before rearm")
	gw.rearm(HT.craft_length(), 1.75)
	check(is_equal_approx(gw.clock, 0.0) and is_equal_approx(gw.phase, 1.75), "rearm resets clock and seed")
	check(not gw.visible and gw.transform.is_equal_approx(Transform3D.IDENTITY), "rearm resets visibility and pose")
	check(is_equal_approx(gw.length, HT.craft_length()), "rearm resets scale/length")
	check((gw.trails[0]["hist"] as Array).is_empty(), "rearm clears trail history")
	check(is_equal_approx(float(mount.turrets[0]["yaw"]), 0.0) and not mount.turrets[0].has("jam") and not mount.turrets[0].has("busy"),
		"rearm resets gun yaw, busy, and jam flags")
	check((mount.turrets[0]["segs"] as Array).is_empty(), "rearm clears queued turret segments")
	check(rig.get_bone_pose_rotation(b_idx).is_equal_approx(mount.turrets[0]["bind"] as Quaternion), "rearm restores fitted gun bone to bind pose")
	# Minimal run dict without t0/life (as explosion_alignment_4183_check passes to _craft_shots) must still fire cleanly.
	_flush_pools(fx)
	var min_run := {"gun": mount, "body": body, "focus": Vector3(20.0, 0.0, 0.0),
		"shots": [{"at": fx.now, "stop": fx.now + 0.4, "col": Color.WHITE, "power": 1.0, "length": 1.0, "width": 0.2}]}
	WEAP._craft_shots(fx, min_run)
	check((min_run["shots"] as Array).is_empty() and int(fx.pools["stk"].n_pending) == 1, "_craft_shots handles run dict without t0/life")
	if gw.has_meta("craft_gun"):
		gw.remove_meta("craft_gun")
	gw.queue_free()
	await process_frame

	# 5. Short-pass early-fire timing (1-hex hit/miss, normal/calm, break delay) + unchanged valid long pass.
	var burst_rng := RandomNumberGenerator.new()
	burst_rng.seed = 9001
	var sample_burst := WEAP._volley_pattern(burst_rng, 3)
	var short_t := WEAP._strafe_burst_times(sample_burst, 0.105, 0.04, 0.04, 0.404, 0.205)
	var raw0 := 0.105 - 0.35 + float(sample_burst[0]["phase"]) * 0.08 + 0.04
	var raw1 := 0.105 - 0.35 + float(sample_burst[1]["phase"]) * 0.08 + 0.04
	var raw2 := 0.105 - 0.35 + float(sample_burst[2]["phase"]) * 0.08 + 0.04
	check(raw0 < 0.04 and short_t[0] >= 0.04, "short 1-hex pass shifts pre-birth burst inside live run")
	check(short_t[2] < minf(0.205, 0.404), "short 1-hex pass finishes burst before min(impact, run_end)")
	var raw_ratio := (raw1 - raw0) / maxf(raw2 - raw0, 1e-6)
	var new_ratio := (short_t[1] - short_t[0]) / maxf(short_t[2] - short_t[0], 1e-6)
	check(absf(raw_ratio - new_ratio) < 1e-4, "short-pass burst spacing compresses proportionally (%.4f vs %.4f)" % [new_ratio, raw_ratio])
	var long_t := WEAP._strafe_burst_times(sample_burst, 0.490, 0.04, 0.04, 0.786, 0.590)
	check(is_equal_approx(long_t[0], 0.490 - 0.35 + float(sample_burst[0]["phase"]) * 0.08 + 0.04)
		and is_equal_approx(long_t[2], 0.490 - 0.35 + float(sample_burst[2]["phase"]) * 0.08 + 0.04),
		"valid long-pass burst stays identical to main")

	for calm_mode in [false, true]:
		fx.reduce_motion = calm_mode
		for spec in [["guns", true, 0.0], ["guns", false, 0.0], ["guns", true, 0.08], ["bombs", true, 0.0], ["sporeb", true, 0.0]]:
			_flush_pools(fx)
			var r_rng := RandomNumberGenerator.new()
			r_rng.seed = 777
			var fac_name := "chorus" if spec[0] == "sporeb" else "sunward"
			var imp := WEAP._strafe(fx, spec[0], Vector3(0.0, ALT.WING, 0.0), Vector3(HT.HEX_ACROSS, 0.0, 0.0),
				fx.now, Color.WHITE, {"engine": Color.ORANGE}, 1.0, 1.0, 0, fac_name, r_rng, 1.0, null, spec[1], spec[2])
			var runs_s: Array = fx.dstate.get("craft_runs", [])
			var fired := _collect_emitted_births(fx, spec[0])
			var per_craft := 3 if spec[0] == "guns" else 1
			check(runs_s.size() == 3 and fired.size() == 3 * per_craft, "1-hex %s calm=%s emits expected bursts" % [spec[0], str(calm_mode)])
			for ci in mini(runs_s.size(), fired.size() / per_craft):
				var cr: Dictionary = runs_s[ci]
				var born := float(cr["t0"])
				var run_end := born + float(cr["life"])
				for bi in per_craft:
					var pair: Array = fired[ci * per_craft + bi]
					var rel := float(pair[0])
					var dur := float(pair[1])
					var contact_t := float(pair[2])
					check(rel >= born - 1e-5, "1-hex %s calm=%s craft %d no pre-birth fire" % [spec[0], str(calm_mode), ci])
					check(rel < minf(imp, run_end) - 1e-4, "1-hex %s calm=%s craft %d fires strictly before min(impact, run_end)" % [spec[0], str(calm_mode), ci])
					check(dur > 0.0, "1-hex %s calm=%s craft %d positive flight interval" % [spec[0], str(calm_mode), ci])
					if bool(spec[1]):
						check(absf(contact_t - imp) < 1e-4 and absf(rel + dur - imp) < 1e-4,
							"1-hex %s calm=%s craft %d visual contact matches impact" % [spec[0], str(calm_mode), ci])
			fx.step(2.5)
	fx.reduce_motion = false

	# 5b. Varied pass distances down to close-orbit Chorus range (Astra exact repro: from=(0,10,0) to=(2,3,0), i=1, kt=0.85).
	var worst_seed := 0
	var worst_raw_delay := 0.0
	var worst_raw_delays: Array[float] = [0.0, 0.0, 0.0]
	for seed_i in range(1, 512):
		var peek := RandomNumberGenerator.new()
		peek.seed = seed_i
		var raw_form := WEAP._volley_pattern(peek, 3)
		var c2_delay: float = float(raw_form[2]["phase"]) * 0.04
		if c2_delay > worst_raw_delay:
			worst_raw_delay = c2_delay
			worst_seed = seed_i
			for ci in 3:
				worst_raw_delays[ci] = float(raw_form[ci]["phase"]) * 0.04
	check(worst_seed > 0 and worst_raw_delay > 0.096,
		"found worst-case formation seed with uncapped craft 3 delay > 96 ms (%.4f)" % worst_raw_delay)
	var dist_cases := [
		["close_orbit", Vector3(0.0, 10.0, 0.0), Vector3(2.0, 3.0, 0.0), 1, 0.85, false, false],
		["close_orbit_calm", Vector3(0.0, 10.0, 0.0), Vector3(2.0, 3.0, 0.0), 1, 0.85, true, false],
		["overhead", Vector3(0.0, ALT.WING, 0.0), Vector3(0.0, 0.0, 0.0), 1, 0.85, false, false],
		["half_hex", Vector3(0.0, ALT.WING, 0.0), Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0), 1, 0.85, false, false],
		["one_hex", Vector3(0.0, ALT.WING, 0.0), Vector3(HT.HEX_ACROSS, 0.0, 0.0), 1, 0.85, false, true],
		["long_pass", Vector3(0.0, ALT.WING, 0.0), Vector3(HT.HEX_ACROSS * 4.0, 0.0, 0.0), 1, 0.85, false, true],
	]
	for dc: Array in dist_cases:
		var tag: String = dc[0]
		var from_p: Vector3 = dc[1]
		var to_p: Vector3 = dc[2]
		var shot_i: int = int(dc[3])
		var kt_v: float = float(dc[4])
		var calm_v: bool = bool(dc[5])
		var keep_delay: bool = bool(dc[6])
		fx.reduce_motion = calm_v
		for lk_d: String in ["sporeb", "guns", "bombs"]:
			_flush_pools(fx)
			var r_d := RandomNumberGenerator.new()
			r_d.seed = worst_seed
			var fac_d := "chorus" if lk_d == "sporeb" else "sunward"
			var t_call: float = fx.now
			var imp_d := WEAP._strafe(fx, lk_d, from_p, to_p, t_call, Color.WHITE, {"engine": Color.ORANGE},
				1.0, kt_v, shot_i, fac_d, r_d, 1.0, null, true, 0.0)
			if tag == "close_orbit" and lk_d == "sporeb":
				check(absf((imp_d - t_call) - 0.09434) < 0.001 and worst_raw_delay > imp_d - t_call,
					"close-orbit Chorus keeps 94.34 ms impact while uncapped delay (%.4f) exceeds it" % worst_raw_delay)
			var runs_d: Array = fx.dstate.get("craft_runs", [])
			var fired_d := _collect_emitted_births(fx, lk_d)
			var per_c := 3 if lk_d == "guns" else 1
			check(runs_d.size() == 3 and fired_d.size() == 3 * per_c, "%s %s emits all craft bursts" % [tag, lk_d])
			for ci in mini(runs_d.size(), fired_d.size() / per_c):
				var cr: Dictionary = runs_d[ci]
				var born := float(cr["t0"])
				var run_end := born + float(cr["life"])
				if keep_delay:
					check(absf((born - t_call) - worst_raw_delays[ci]) < 1e-5,
						"%s %s craft %d preserves normal formation delay" % [tag, lk_d, ci])
				for bi in per_c:
					var rec: Array = fired_d[ci * per_c + bi]
					var rel := float(rec[0])
					var dur := float(rec[1])
					var contact_t := float(rec[2])
					check(rel >= born - 1e-5, "%s %s craft %d burst %d follows birth" % [tag, lk_d, ci, bi])
					check(rel < imp_d - 1e-4 and rel < run_end - 1e-4,
						"%s %s craft %d burst %d precedes impact and run end" % [tag, lk_d, ci, bi])
					check(dur > 0.0 and absf(contact_t - imp_d) < 1e-4 and absf(rel + dur - imp_d) < 1e-4,
						"%s %s craft %d burst %d contacts at exact impact" % [tag, lk_d, ci, bi])
			fx.step(2.5)
	fx.reduce_motion = false

	# 6. Differential check: identical impact times (0 ms added turn time) and identical fx.rng state vs no-wing control.
	for diff_case in [["sunward", "fighter", "guns", 3], ["meridian", "bomber", "bombs", 2], ["chorus", "spore", "sporeb", 2]]:
		var dfac: String = diff_case[0]
		var dkind: String = diff_case[1]
		var dlk: String = diff_case[2]
		var dn: int = diff_case[3]
		var dw := _make_wing(world, fx, "diff_" + dlk, dfac, dkind, Vector3.ZERO)
		var dship = fx.ship("diff_" + dlk)
		var base_impacts: Array[float] = []
		var shared_impacts: Array[float] = []
		fx.rng.seed = 424242
		var r_a := RandomNumberGenerator.new(); r_a.seed = 1337
		var t_ref: float = fx.now
		for si in dn:
			base_impacts.append(WEAP._strafe(fx, dlk, Vector3(0.0, ALT.WING, 0.0), Vector3(HT.HEX_ACROSS, 0.0, 0.0),
				t_ref + si * 0.15, Color.WHITE, {"engine": Color.ORANGE}, 1.0, 1.0, si, dfac, r_a, 1.0, null, true, 0.0, 1, null))
		var rng_state_base: int = fx.rng.state
		var rhythm_state_base: int = r_a.state
		fx.step(3.0)

		fx.rng.seed = 424242
		var r_b := RandomNumberGenerator.new(); r_b.seed = 1337
		for si in dn:
			shared_impacts.append(WEAP._strafe(fx, dlk, Vector3(0.0, ALT.WING, 0.0), Vector3(HT.HEX_ACROSS, 0.0, 0.0),
				t_ref + si * 0.15, Color.WHITE, {"engine": Color.ORANGE}, 1.0, 1.0, si, dfac, r_b, 1.0, null, true, 0.0, dn, dship))
		var rng_state_shared: int = fx.rng.state
		var rhythm_state_shared: int = r_b.state
		check(base_impacts == shared_impacts, "%s impact times match main to the bit (0 ms delta)" % dlk)
		check(rng_state_base == rng_state_shared, "%s fx.rng state matches main (%d vs %d)" % [dlk, rng_state_shared, rng_state_base])
		check(rhythm_state_base == rhythm_state_shared, "%s volley rhythm state matches main" % dlk)
		fx.step(3.0)
		fx.remove_ship("diff_" + dlk)
		dw.queue_free()
		await process_frame

	# 6b. Issue 5094 (WING-HOTPATH-V1A): dead trail_mat template stays at clock_now=0.0, typed parallel
	# arrays share trails[i] references, 120-frame cap (<= 20), teleport collapse (size == 1), and inactive drain.
	for row_v1a in [["chorus", "spore", 6, 0.2], ["sunward", "fighter", 4, 0.3]]:
		var vfac: String = row_v1a[0]
		var vkind: String = row_v1a[1]
		var vcnt: int = int(row_v1a[2])
		var vseed: float = float(row_v1a[3])
		var vw := WING.new()
		world.add_child(vw)
		vw.setup(vfac, vkind, 3.0, vcnt, vseed)
		vw.set_process(false)
		check(is_equal_approx(float(vw.trail_mat.get_shader_parameter(&"clock_now")), 0.0),
			"V1A %s template trail_mat clock_now starts at 0.0" % vfac)
		var refs_ok := vw.trails.size() == vcnt and vw._trail_hists.size() == vcnt and vw._trail_mats.size() == vcnt \
			and vw._trail_meshes.size() == vcnt and vw._trail_flags.size() == vcnt
		for ci in vcnt:
			var tr_c: Dictionary = vw.trails[ci]
			if not is_same(tr_c["hist"], vw._trail_hists[ci]) or tr_c["mat"] != vw._trail_mats[ci] \
					or (tr_c["node"] as MeshInstance3D).mesh != vw._trail_meshes[ci] \
					or vw._trail_meshes[ci].get_surface_count() != 0:
				refs_ok = false
		check(refs_ok, "V1A %s typed parallel arrays share exact trails[i] references and start with 0 surfaces" % vfac)
		var max_hist := 0
		var cap_ok := true
		var stern_ok := true
		var mono_ok := true
		var lag_ok := true
		var prev_oldest: Array[float] = []
		prev_oldest.resize(vcnt)
		prev_oldest.fill(-1.0)
		for _f in 120:
			vw.step(1.0 / 60.0)
			for ci in vcnt:
				var hist: Array = vw.trails[ci]["hist"]
				var mat: ShaderMaterial = vw.trails[ci]["mat"]
				max_hist = maxi(max_hist, hist.size())
				if hist.size() > 20:
					cap_ok = false
				var stern: Vector3 = (vw.craft[ci] as Node3D).to_global(vw._stern)
				if (mat.get_shader_parameter(&"head_world") as Vector3).distance_to(stern) >= 1e-4:
					stern_ok = false
				if not hist.is_empty():
					if is_equal_approx(float(hist[0][1]), vw.clock) and (hist[0][0] as Vector3).distance_to(stern) >= 1e-4:
						stern_ok = false
					var oldest_b := float(hist[-1][1])
					if prev_oldest[ci] >= 0.0 and oldest_b < prev_oldest[ci] - 1e-6:
						mono_ok = false
					prev_oldest[ci] = oldest_b
					if vw.clock - oldest_b > vw.trail_life + 1.0 / 30.0 + 1e-5:
						lag_ok = false
		check(is_equal_approx(float(vw.trail_mat.get_shader_parameter(&"clock_now")), 0.0),
			"V1A %s dead template trail_mat clock_now stays 0.0 after 120 frames" % vfac)
		check(is_equal_approx(float((vw.trails[0]["mat"] as ShaderMaterial).get_shader_parameter(&"clock_now")), vw.clock),
			"V1A %s per-craft trail material clock_now tracks wing clock" % vfac)
		check(cap_ok and max_hist >= 2 and max_hist <= 20,
			"V1A %s 120-frame sample history stays capped <= 20 (max=%d)" % [vfac, max_hist])
		check(stern_ok and mono_ok and lag_ok,
			"V1A %s newest sample tracks stern and oldest birth advances within life bound" % vfac)
		var surf_live := true
		for ci in vcnt:
			if (vw.trails[ci]["node"] as MeshInstance3D).mesh.get_surface_count() != 1:
				surf_live = false
		check(surf_live, "V1A %s every craft ribbon builds 1 surface after 120 frames" % vfac)
		vw.position += Vector3(100.0, 0.0, 0.0)
		vw.step(1.0 / 30.0)
		var tele_ok := true
		for ci in vcnt:
			var hist: Array = vw.trails[ci]["hist"]
			var sc := (vw.trails[ci]["node"] as MeshInstance3D).mesh.get_surface_count()
			if hist.size() != 1 or sc != 0:
				tele_ok = false
		check(tele_ok, "V1A %s teleport 100u collapses history to size == 1 and 0 surfaces" % vfac)
		vw.step(1.0 / 30.0)
		var rebuild_ok := true
		for ci in vcnt:
			var hist: Array = vw.trails[ci]["hist"]
			var sc := (vw.trails[ci]["node"] as MeshInstance3D).mesh.get_surface_count()
			if hist.size() != 2 or sc != 1:
				rebuild_ok = false
		check(rebuild_ok, "V1A %s post-teleport step rebuilds ribbon surface cleanly" % vfac)
		vw.active = false
		for _f in 60:
			vw.step(1.0 / 60.0)
		var drain_ok := true
		for ci in vcnt:
			var hist: Array = vw.trails[ci]["hist"]
			var mat: ShaderMaterial = vw.trails[ci]["mat"]
			var sc := (vw.trails[ci]["node"] as MeshInstance3D).mesh.get_surface_count()
			if not hist.is_empty() or sc != 0 \
					or not is_equal_approx(float(mat.get_shader_parameter(&"anchor_ready")), 0.0) \
					or not is_equal_approx(float(mat.get_shader_parameter(&"clock_now")), vw.clock) \
					or (vw._trail_flags[ci] & WING._TRAIL_DRAINED_MASK) != WING._TRAIL_DRAINED_IDLE:
				drain_ok = false
		check(drain_ok, "V1A %s inactive drain reaches 0 samples, 0 surfaces, anchor_ready=0 and drained flags" % vfac)
		for _f in 10:
			vw.step(1.0 / 60.0)
		check(is_equal_approx(float(vw.trail_mat.get_shader_parameter(&"clock_now")), 0.0)
			and is_equal_approx(float((vw.trails[0]["mat"] as ShaderMaterial).get_shader_parameter(&"clock_now")), vw.clock)
			and (vw.trails[0]["hist"] as Array).is_empty()
			and (vw.trails[0]["node"] as MeshInstance3D).mesh.get_surface_count() == 0,
			"V1A %s drained inactive short-circuit keeps 0 samples, 0 surfaces and live clock_now parity" % vfac)
		vw.rearm(3.5, 0.7)
		check(is_equal_approx(float(vw.trail_mat.get_shader_parameter(&"clock_now")), 0.0)
			and is_equal_approx(float(vw.trail_mat.get_shader_parameter(&"trail_len")), 3.5)
			and is_equal_approx(float((vw.trails[0]["mat"] as ShaderMaterial).get_shader_parameter(&"trail_len")), 3.5)
			and (vw.trails[0]["hist"] as Array).is_empty()
			and (vw.trails[0]["node"] as MeshInstance3D).mesh.get_surface_count() == 0,
			"V1A %s rearm preserves trail_len, leaves template clock_now at 0.0 and clears surfaces" % vfac)
		vw.step(1.0 / 30.0)
		vw.step(1.0 / 30.0)
		check((vw.trails[0]["hist"] as Array).size() == 2
			and (vw.trails[0]["node"] as MeshInstance3D).mesh.get_surface_count() == 1,
			"V1A %s wing rebuilds trails cleanly after rearm" % vfac)
		vw.queue_free()
		await process_frame

	# 7. Mid-pass encounter teardown (park_encounter + reset_encounter): restores parked craft, clears stock, 0 orphan leaks.
	var w_reset := _make_wing(world, fx, "w_reset", "chorus", "spore", Vector3.ZERO)
	fx.volley("w_reset", "sq", "tgt", {"weapon_id": "sporeb", "shots": [true, true], "hits": [{"hull": 1}, {"hull": 1}]})
	var win_rst := _runs_window(fx)
	fx.step(maxf((win_rst.x + win_rst.y) * 0.5 - fx.now, 0.02))
	check(_all_craft_visible(w_reset, false), "w_reset parked craft hidden before encounter reset")
	fx.park_encounter()
	check(_all_craft_visible(w_reset, true), "park_encounter restores parked wing craft immediately")
	check(fx.dstate.get("craft_runs", []).is_empty(), "park_encounter clears live craft_runs")
	check(fx.dstate.get("craft_pool", {}).is_empty(), "park_encounter releases retained craft_pool")
	for left: Node in fx.encounter_nodes():
		left.free()
	fx.reset_encounter()
	w_reset.queue_free()
	tgt.queue_free()
	fx.release()
	fx.queue_free()
	await process_frame
	await process_frame
	var orphans_end := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	check(orphans_end <= orphans_start, "zero leaked orphan nodes after encounter teardown and release (%d -> %d)" % [orphans_start, orphans_end])

	print("STRIKE_WING_CHECK %d checks, %d failures" % [checks, failures])
	world.queue_free()
	await process_frame
	SV.clear_static()
	FX.clear_static()
	quit(0 if failures == 0 else 1)
