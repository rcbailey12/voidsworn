extends SceneTree
# Issue 5412 (Wave A Weapon FX F9): 3-beat wing flight (entry roll + nozzle flare,
# live muzzle lw_muzzle_pop + 1 steady pass light, smooth peel-off & return to live hex,
# dead-wing carry-on fade, patrol re-form handoff) and Astra #14 calm child-roll fix.
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const SV := preload("res://render/ship_view.gd")
const CRAFT := preload("res://render/squadron_craft.gd")
const WING := preload("res://render/squadron_wing.gd")
const ALT := preload("res://render/altitude_band.gd")
const HT := preload("res://render/hull_table.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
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

class ProbeFX extends "res://fx/fx.gd":
	var legacy_spr_count := 0
	var pop_spawns: Array = []

	func spr(p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int, vel := Vector3.ZERO,
			drag := 0.0, spin := 0.0, acc := 0.0, px := 0.0, contact_at := 0.0) -> void:
		if kind in [12, 18]:
			legacy_spr_count += 1
		super.spr(p, t, life, col, i, s0, s1, kind, vel, drag, spin, acc, px, contact_at)

	func record_spawn(src: SHIP, p: Vector3, wide := false, frame = null) -> void:
		pop_spawns.append([now, p])
		super.record_spawn(src, p, wide, frame)

var failures := 0
var checks := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("strike_wing_flight_check FAIL: " + label)


func _init() -> void:
	GUARD.arm(self, "strike_wing_flight_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _roll_of(b: Basis) -> float:
	var x := b.x.normalized()
	var right_flat := x.cross(Vector3.UP)
	if right_flat.length() < 1e-4:
		return 0.0
	right_flat = right_flat.normalized()
	var up_ref := right_flat.cross(x).normalized()
	return atan2(b.y.normalized().dot(right_flat), b.y.normalized().dot(up_ref))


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


func _make_wing(world: Node3D, fx: FX, id: String, fac: String, kind: String, pos: Vector3, calm := false) -> SV:
	var unit := {"id": id, "fac": fac, "tpl": kind, "cls": "Squadron", "squadron": true, "facing": 0}
	var sv := SV.new()
	sv.calm = calm
	world.add_child(sv)
	sv.setup(unit, pos)
	sv.set_band(ALT.WING)
	sv.set_process(false)
	sv.hull.set_process(false)
	fx.add_ship(id, sv, {"faction": fac, "squadron": true, "meshes": sv.meshes})
	return sv


func _collect_pass_lights(fx: FX, seen: Array) -> void:
	for ev: Array in fx._lev:
		if int(ev[5]) == 1 and is_equal_approx(float(ev[6]), 12.0):
			var known := false
			for s in seen:
				if is_same(s, ev):
					known = true
					break
			if not known:
				seen.append(ev)


func _step_dt(fx: FX, wing: SV, dt: float) -> void:
	fx.step(dt)
	if is_instance_valid(wing) and is_instance_valid(wing.hull) and wing.hull.active:
		wing.hull.step(dt)


func _run() -> void:
	var api := API.new()
	check(api.load_rules() == "", "rules load")
	check(api.R.FACTIONS.eclipse.sq == null and CRAFT.DEFAULT_KIND.get("eclipse", "") == "", "Eclipse stays wingless")

	var world := Node3D.new()
	root.add_child(world)
	var orphans_start := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	var fx := ProbeFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "seed": 5412})
	var tgt := _make_target(world, fx, "tgt", Vector3(HT.HEX_ACROSS, 0.0, 0.0), "eclipse")

	# 1. All 5 winged factions + 3 craft kinds: 3-beat flight, entry roll, bomber < fighter bank, nozzle flare,
	#    live muzzle lw_muzzle_pop, <= 1 steady light (peak <= 2.4, reach 12) per pass, home leg & patrol re-form.
	var fighter_peak_roll := 0.0
	var bomber_peak_roll := 0.0
	for row: Array in WINGED:
		var fac: String = row[0]
		var kind: String = row[1]
		var weapon: String = row[2]
		var shot_n: int = int(row[3])
		var want_air: int = int(row[4])
		var wid := "w_%s_%s" % [fac, kind]
		var wing := _make_wing(world, fx, wid, fac, kind, Vector3.ZERO)
		var shots := []
		var hits := []
		for _j in shot_n:
			shots.append(true)
			hits.append({"shield": 0, "hull": 2, "section": "mid", "crit": false})
		fx.legacy_spr_count = 0
		fx.pop_spawns.clear()
		var seen_lights: Array = []
		var res: Dictionary = fx.volley(wid, "sq", "tgt", {"weapon_id": weapon, "shots": shots, "hits": hits})
		var runs: Array = fx.dstate.get("craft_runs", [])
		check(runs.size() == want_air, "%s %s flies %d craft" % [fac, kind, want_air])
		check(res["impacts"].size() == shot_n, "%s %s preserves impact count" % [fac, kind])
		var max_total := 0.0
		var home_ok := true
		for r: Dictionary in runs:
			var hl := float(r.get("home_life", 0.0))
			var tot := float(r["life"]) + hl
			max_total = maxf(max_total, tot)
			if hl <= 0.45 or tot >= 1.65:
				home_ok = false
		check(home_ok and max_total < 1.65, "%s %s 1-hex flight + home leg returns < 1.65 s (max=%.3f)" % [fac, kind, max_total])

		var peak_entry_roll := 0.0
		var peak_all_roll := 0.0
		var saw_flare := false
		var saw_home_slowdown := false
		var saw_reform := false
		var handoff_gap := 0.0
		var tracked: Array = runs.duplicate()
		var prev_pos := {}
		var max_home_spd := 0.0
		var end_home_spd := INF
		var dt := 1.0 / 60.0
		for _f in 160:
			_step_dt(fx, wing, dt)
			_collect_pass_lights(fx, seen_lights)
			if wing.hull._reforming > 0:
				saw_reform = true
			for r: Dictionary in tracked:
				if not r.has("home"):
					continue
				var node: Node3D = r.get("node", null)
				if not is_instance_valid(node) or not node.visible:
					continue
				var age: float = fx.now - float(r["t0"])
				var pl: float = float(r["life"])
				var hl: float = float(r["home_life"])
				if age < 0.0 or age > pl + hl:
					continue
				var roll := absf(_roll_of(node.basis))
				peak_all_roll = maxf(peak_all_roll, roll)
				if age <= 0.12:
					peak_entry_roll = maxf(peak_entry_roll, roll)
					if node._flare > 0.35:
						saw_flare = true
				if age > pl and age < pl + hl:
					var nid := node.get_instance_id()
					if prev_pos.has(nid):
						var spd: float = node.position.distance_to(prev_pos[nid]) / dt
						max_home_spd = maxf(max_home_spd, spd)
						if age > pl + hl * 0.78:
							end_home_spd = minf(end_home_spd, spd)
					prev_pos[nid] = node.position
				elif age >= pl + hl * 0.98 and r.has("slot"):
					var sl := int(r["slot"])
					if sl < wing.hull.craft.size() and (wing.hull.craft[sl] as Node3D).visible:
						handoff_gap = maxf(handoff_gap, node.global_position.distance_to((wing.hull.craft[sl] as Node3D).global_position))
			if fx.dstate.get("craft_runs", []).is_empty() and wing.hull._reforming == 0:
				break
		if max_home_spd >= 95.0 and end_home_spd <= 85.0 and end_home_spd >= 55.0:
			saw_home_slowdown = true
		if kind == "fighter":
			fighter_peak_roll = maxf(fighter_peak_roll, peak_all_roll)
		elif kind == "bomber":
			bomber_peak_roll = maxf(bomber_peak_roll, peak_all_roll)
		var light_peaks_ok := true
		for ev: Array in seen_lights:
			if float(ev[3]) > 2.4 + 1e-4:
				light_peaks_ok = false
		check(peak_entry_roll > 0.15 and peak_all_roll <= 0.60 + 1e-3,
			"%s %s entry/peel roll in (0.15, 0.60] rad (entry=%.3f peak=%.3f)" % [fac, kind, peak_entry_roll, peak_all_roll])
		check(saw_flare, "%s %s triggers entry nozzle flare" % [fac, kind])
		check(saw_home_slowdown, "%s %s home leg slows from ~140 to ~70 u/s (max=%.1f end=%.1f)" % [fac, kind, max_home_spd, end_home_spd])
		check(saw_reform and handoff_gap < 5.0, "%s %s blends cleanly into patrol loop on landing (gap=%.2f)" % [fac, kind, handoff_gap])
		check(seen_lights.size() == 1 and light_peaks_ok,
			"%s %s books <= 1 steady light (peak<=2.4, reach=12) per volley pass (got %d for %d shots)" % [fac, kind, seen_lights.size(), shot_n])
		check(fx.legacy_spr_count == 0, "%s %s emits 0 blurry legacy sprites on wing pass (got %d)" % [fac, kind, fx.legacy_spr_count])
		check(not fx.pop_spawns.is_empty(), "%s %s emits sharp lw_muzzle_pop from live muzzle" % [fac, kind])
		check(fx.dstate.get("craft_runs", []).is_empty(), "%s %s recycles all craft cleanly" % [fac, kind])

		# Warm repeat: zero new builds and zero frees after first warm pass.
		var stats_before: Dictionary = (fx.dstate.get("craft_pool_stats", {}) as Dictionary).duplicate()
		fx.volley(wid, "sq", "tgt", {"weapon_id": weapon, "shots": shots, "hits": hits})
		var stats_after: Dictionary = fx.dstate.get("craft_pool_stats", {})
		check(int(stats_after.get("builds", -1)) == int(stats_before.get("builds", 0))
			and int(stats_after.get("frees", -1)) == int(stats_before.get("frees", 0))
			and int(stats_after.get("reuses", 0)) - int(stats_before.get("reuses", 0)) == want_air,
			"%s %s warm pass allocates 0, frees 0, reuses %d" % [fac, kind, want_air])
		for _f in 160:
			_step_dt(fx, wing, dt)
			if fx.dstate.get("craft_runs", []).is_empty() and wing.hull._reforming == 0:
				break
		fx.remove_ship(wid)
		wing.queue_free()
		await process_frame

	check(bomber_peak_roll > 0.15 and bomber_peak_roll < fighter_peak_roll - 0.10,
		"bombers bank strictly less than fighters (bomber=%.3f < fighter=%.3f)" % [bomber_peak_roll, fighter_peak_roll])

	# 2. Signed peel-off sides (craft 0 port vs craft 2 starboard bank with opposite signs).
	var r_rng := RandomNumberGenerator.new()
	r_rng.seed = 2027
	WEAP._strafe(fx, "guns", Vector3(0, ALT.WING, 0), Vector3(HT.HEX_ACROSS, 0, 0), fx.now, Color.WHITE,
		{"engine": Color.ORANGE}, 1.0, 1.0, 0, "sunward", r_rng, 1.0, null, true, 0.0, 1, null)
	var sign_runs: Array = fx.dstate.get("craft_runs", []).duplicate()
	var port_bank := 0.0
	var stbd_bank := 0.0
	for _f in 40:
		fx.step(1.0 / 60.0)
		if sign_runs.size() >= 3:
			var n0: Node3D = sign_runs[0]["node"]
			var n2: Node3D = sign_runs[2]["node"]
			if is_instance_valid(n0) and n0.visible:
				var b0 := _roll_of(n0.basis)
				if absf(b0) > absf(port_bank): port_bank = b0
			if is_instance_valid(n2) and n2.visible:
				var b2 := _roll_of(n2.basis)
				if absf(b2) > absf(stbd_bank): stbd_bank = b2
	check(port_bank < -0.25 and stbd_bank > 0.25, "port and starboard craft peel with opposite signed bank (%.3f vs %.3f)" % [port_bank, stbd_bank])
	fx.step(2.5)

	# 3. Low quality skips steady pass light; Reduce Flashing dims nozzle flare and softens light without flash slot.
	fx.quality = "low"
	var low_lights: Array = []
	var w_low := _make_wing(world, fx, "w_low", "sunward", "fighter", Vector3.ZERO)
	fx.volley("w_low", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	for _f in 120:
		_step_dt(fx, w_low, 1.0 / 60.0)
		_collect_pass_lights(fx, low_lights)
		if fx.dstate.get("craft_runs", []).is_empty(): break
	check(low_lights.is_empty(), "Low quality skips steady wing pass light")
	fx.remove_ship("w_low")
	w_low.queue_free()
	await process_frame

	fx.quality = "max"
	fx.reduce_flashing = true
	var w_rf := _make_wing(world, fx, "w_rf", "meridian", "fighter", Vector3.ZERO)
	var flashes_before := fx.flash_log.size()
	var rf_lights: Array = []
	fx.volley("w_rf", "sq", "tgt", {"weapon_id": "guns", "shots": [true], "hits": [{"hull": 1}]})
	var rf_max_flare := 0.0
	var rf_runs: Array = fx.dstate.get("craft_runs", []).duplicate()
	for _f in 120:
		_step_dt(fx, w_rf, 1.0 / 60.0)
		_collect_pass_lights(fx, rf_lights)
		for rr: Dictionary in rf_runs:
			var nn: Node3D = rr.get("node", null)
			if is_instance_valid(nn) and nn.visible:
				rf_max_flare = maxf(rf_max_flare, float(nn._flare))
		if fx.dstate.get("craft_runs", []).is_empty(): break
	check(rf_max_flare <= 0.36 and rf_max_flare > 0.10, "Reduce Flashing softens nozzle flare (peak=%.3f)" % rf_max_flare)
	check(fx.flash_log.size() == flashes_before, "wing pass spends 0 flash slots under Reduce Flashing")
	check(rf_lights.size() == 1, "Reduce Flashing keeps single steady pass light (auto-softened by fx, got %d)" % rf_lights.size())
	fx.reduce_flashing = false
	fx.remove_ship("w_rf")
	w_rf.queue_free()
	await process_frame

	# 4a. Real play_path (path_dur > 0) started DURING THE ATTACK LEG: craft finish dive + fire pops,
	#     peel off, chase live moved hex, never vanish or double-draw, and land + begin_reform at dest.
	var w_atk := _make_wing(world, fx, "w_atk", "sunward", "fighter", Vector3.ZERO)
	fx.pop_spawns.clear()
	fx.volley("w_atk", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var atk_runs: Array = fx.dstate.get("craft_runs", []).duplicate()
	var dest_a := Vector3(0.0, 0.0, 28.0)
	var atk_moved := false
	var atk_max_drawn := 0
	var atk_vanished := false
	var atk_last := {}
	var atk_reformed := {}
	for _f in 180:
		_step_dt(fx, w_atk, 1.0 / 60.0)
		if w_atk.busy(): w_atk._step_motion(1.0 / 60.0)
		for sl in w_atk.hull._reform_rem.size():
			if w_atk.hull._reform_rem[sl] > 0.0: atk_reformed[sl] = true
		var p_vis := 0
		for pc: Node3D in w_atk.hull.craft:
			if is_instance_valid(pc) and pc.visible: p_vis += 1
		var a_vis := 0
		for rr: Dictionary in fx.dstate.get("craft_runs", []):
			var nn: Node3D = rr.get("node", null)
			if is_instance_valid(nn) and nn.visible:
				a_vis += 1
				if rr.has("slot"): atk_last[int(rr["slot"])] = nn.global_position
		atk_max_drawn = maxi(atk_max_drawn, p_vis + a_vis)
		if not atk_moved and _f == 6:
			w_atk.play_path([{"s": 0.0, "pos": Vector3.ZERO}, {"s": 28.0, "pos": dest_a}],
				[{"s": 0.0, "yaw": 0.0}], [{"s": 0.0, "y": 0.0}], 28.0, 0.5)
			atk_moved = true
		elif atk_moved and _f == 8 and fx.dstate.get("craft_runs", []).size() < 3:
			atk_vanished = true
		if atk_moved and not w_atk.busy() and fx.dstate.get("craft_runs", []).is_empty() and w_atk.hull._reforming == 0:
			break
	var atk_landed_at_dest := atk_last.size() == 3
	for sl in atk_last:
		if (atk_last[sl] as Vector3).distance_to(w_atk.wing_slot_world(sl)) > 4.0 or (atk_last[sl] as Vector3).z < 18.0:
			atk_landed_at_dest = false
	check(atk_moved and not atk_vanished and not fx.pop_spawns.is_empty() and atk_max_drawn <= 3 and atk_landed_at_dest and atk_reformed.size() == 3,
		"real play_path during attack leg completes dive/fire, chases live moved hex with 0 double-draw/vanish, and reforms 3/3 (pops=%d max_drawn=%d dest=%s ref=%d/3)" % [
			fx.pop_spawns.size(), atk_max_drawn, str(atk_landed_at_dest), atk_reformed.size()])
	fx.remove_ship("w_atk")
	w_atk.queue_free()
	await process_frame

	# 4b. Real play_path (path_dur > 0) started DURING THE HOME RETURN LEG: craft stay visible,
	#     track live wing_slot_world(slot), never double-draw, and land + begin_reform at dest.
	var w_mv := _make_wing(world, fx, "w_mv", "sunward", "fighter", Vector3.ZERO)
	fx.volley("w_mv", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var dest_b := Vector3(0.0, 0.0, 28.0)
	var mv_started := false
	var mv_vanished := false
	var mv_max_drawn := 0
	var mv_last := {}
	var mv_reformed := {}
	for _f in 180:
		_step_dt(fx, w_mv, 1.0 / 60.0)
		if w_mv.busy(): w_mv._step_motion(1.0 / 60.0)
		for sl in w_mv.hull._reform_rem.size():
			if w_mv.hull._reform_rem[sl] > 0.0: mv_reformed[sl] = true
		var p_vis := 0
		for pc: Node3D in w_mv.hull.craft:
			if is_instance_valid(pc) and pc.visible: p_vis += 1
		var a_vis := 0
		for rr: Dictionary in fx.dstate.get("craft_runs", []):
			var nn: Node3D = rr.get("node", null)
			if is_instance_valid(nn) and nn.visible:
				a_vis += 1
				if rr.has("slot"): mv_last[int(rr["slot"])] = nn.global_position
		mv_max_drawn = maxi(mv_max_drawn, p_vis + a_vis)
		if not mv_started and _f == 28:
			w_mv.play_path([{"s": 0.0, "pos": Vector3.ZERO}, {"s": 28.0, "pos": dest_b}],
				[{"s": 0.0, "yaw": 0.0}], [{"s": 0.0, "y": 0.0}], 28.0, 0.5)
			mv_started = true
		elif mv_started and _f == 30 and fx.dstate.get("craft_runs", []).size() < 3:
			mv_vanished = true
		if mv_started and not w_mv.busy() and fx.dstate.get("craft_runs", []).is_empty() and w_mv.hull._reforming == 0:
			break
	var mv_landed_at_dest := mv_last.size() == 3
	for sl in mv_last:
		if (mv_last[sl] as Vector3).distance_to(w_mv.wing_slot_world(sl)) > 4.0 or (mv_last[sl] as Vector3).z < 18.0:
			mv_landed_at_dest = false
	check(mv_started and not mv_vanished and mv_max_drawn <= 3 and mv_landed_at_dest and mv_reformed.size() == 3,
		"real play_path during home leg tracks live wing_slot_world with 0 double-draw/vanish and reforms 3/3 (max_drawn=%d dest=%s ref=%d/3)" % [
			mv_max_drawn, str(mv_landed_at_dest), mv_reformed.size()])
	fx.remove_ship("w_mv")
	w_mv.queue_free()
	await process_frame

	# 4c. Volley fired WHILE WING IS ALREADY busy() (path_dur > 0): flies full pass + return + reforms 3/3.
	var w_busy := _make_wing(world, fx, "w_busy", "meridian", "fighter", Vector3.ZERO)
	w_busy.play_path([{"s": 0.0, "pos": Vector3.ZERO}, {"s": 20.0, "pos": Vector3(0.0, 0.0, -20.0)}],
		[{"s": 0.0, "yaw": 0.0}], [{"s": 0.0, "y": 0.0}], 20.0, 0.6)
	fx.volley("w_busy", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var busy_ever_hidden := w_busy._wing_craft_hidden
	var busy_max_drawn := 0
	var busy_reformed := {}
	var busy_peak_air := 0
	for _f in 180:
		_step_dt(fx, w_busy, 1.0 / 60.0)
		if w_busy.busy(): w_busy._step_motion(1.0 / 60.0)
		if w_busy._wing_craft_hidden: busy_ever_hidden = true
		for sl in w_busy.hull._reform_rem.size():
			if w_busy.hull._reform_rem[sl] > 0.0: busy_reformed[sl] = true
		var p_vis := 0
		for pc: Node3D in w_busy.hull.craft:
			if is_instance_valid(pc) and pc.visible: p_vis += 1
		var a_vis := 0
		for rr: Dictionary in fx.dstate.get("craft_runs", []):
			var nn: Node3D = rr.get("node", null)
			if is_instance_valid(nn) and nn.visible: a_vis += 1
		busy_peak_air = maxi(busy_peak_air, a_vis)
		busy_max_drawn = maxi(busy_max_drawn, p_vis + a_vis)
		if not w_busy.busy() and fx.dstate.get("craft_runs", []).is_empty() and w_busy.hull._reforming == 0:
			break
	check(busy_ever_hidden and busy_peak_air == 3 and busy_max_drawn <= 3 and busy_reformed.size() == 3,
		"volley fired while wing is already busy() flies full pass + return + reforms 3/3 (hid=%s air=%d max=%d ref=%d/3)" % [
			str(busy_ever_hidden), busy_peak_air, busy_max_drawn, busy_reformed.size()])
	fx.remove_ship("w_busy")
	w_busy.queue_free()
	await process_frame

	# 4d. Overlapping second volley: generation-guarded land_wing_craft + per-slot count invariant
	#     (parked_visible + active_gen_airborne == wing_size) across stale volley-1 completions until volley-2 lands.
	var w_ov := _make_wing(world, fx, "w_ov", "sunward", "fighter", Vector3.ZERO)
	fx.volley("w_ov", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var gen1: int = w_ov._wing_gen
	var fired_second := false
	var gen2 := 0
	var rehid_ok := false
	var saw_stale_remaining := false
	var saw_stale_finished := false
	var slot_invariant_ok := true
	var ov_reformed := {}
	for _f in 280:
		_step_dt(fx, w_ov, 1.0 / 60.0)
		if not fired_second and w_ov._wing_craft_hidden and w_ov._wing_landed > 0:
			fx.volley("w_ov", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
			gen2 = w_ov._wing_gen
			var vis_after := 0
			for pc: Node3D in w_ov.hull.craft:
				if is_instance_valid(pc) and pc.visible: vis_after += 1
			rehid_ok = gen2 > gen1 and vis_after == 0 and w_ov._wing_landed == 0 and w_ov.hull._reforming == 0
			fired_second = true
		var cur_gen: int = w_ov._wing_gen
		var stale_left := 0
		var active_by_slot := [0, 0, 0]
		for rr: Dictionary in fx.dstate.get("craft_runs", []):
			var rg := int(rr.get("wing_gen", 0))
			var sl := int(rr.get("slot", -1))
			if rg == cur_gen and sl >= 0 and sl < 3:
				active_by_slot[sl] += 1
			elif fired_second and rg == gen1:
				stale_left += 1
		if fired_second:
			if stale_left > 0:
				saw_stale_remaining = true
			elif saw_stale_remaining:
				saw_stale_finished = true
			for sl in w_ov.hull._reform_rem.size():
				if w_ov.hull._reform_rem[sl] > 0.0: ov_reformed[sl] = true
		var total_cur := 0
		for sl in 3:
			var pv := 1 if (w_ov.hull.craft[sl] as Node3D).visible else 0
			total_cur += pv + active_by_slot[sl]
			if pv + active_by_slot[sl] != 1:
				slot_invariant_ok = false
		if total_cur != 3:
			slot_invariant_ok = false
		if fired_second and fx.dstate.get("craft_runs", []).is_empty() and w_ov.hull._reforming == 0:
			break
	check(fired_second and rehid_ok and saw_stale_finished and slot_invariant_ok and ov_reformed.size() == 3 and fx.dstate.get("craft_runs", []).is_empty(),
		"overlapping second volley preserves per-slot parked+airborne==1 across stale volley-1 completions (fired=%s rehid=%s stale_done=%s inv=%s ref=%d/3)" % [
			str(fired_second), str(rehid_ok), str(saw_stale_finished), str(slot_invariant_ok), ov_reformed.size()])
	fx.remove_ship("w_ov")
	w_ov.queue_free()
	await process_frame

	# 5. Dead wing mid-return: craft carries on smoothly, levels wings, fades cleanly, does not loop back.
	var w_dead := _make_wing(world, fx, "w_dead", "meridian", "fighter", Vector3.ZERO)
	fx.volley("w_dead", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var dead_runs: Array = fx.dstate.get("craft_runs", []).duplicate()
	var killed := false
	var saw_carry := false
	var min_fade := 1.0
	var max_jump_dead := 0.0
	var prev_dead := {}
	for _f in 180:
		_step_dt(fx, w_dead, 1.0 / 60.0)
		if not killed and _f == 30:
			w_dead.dead = true
			killed = true
		for rr: Dictionary in dead_runs:
			if rr.has("carry"):
				saw_carry = true
			var nn: Node3D = rr.get("node", null)
			if is_instance_valid(nn) and nn.visible:
				min_fade = minf(min_fade, float(nn._fade))
				var nid := nn.get_instance_id()
				if prev_dead.has(nid) and rr.has("carry"):
					max_jump_dead = maxf(max_jump_dead, nn.position.distance_to(prev_dead[nid]))
				prev_dead[nid] = nn.position
		if fx.dstate.get("craft_runs", []).is_empty(): break
	check(saw_carry and min_fade < 0.25 and max_jump_dead < 3.0 and fx.dstate.get("craft_runs", []).is_empty(),
		"dead wing carries on smoothly and fades cleanly (carry=%s min_fade=%.3f max_step=%.2f)" % [str(saw_carry), min_fade, max_jump_dead])
	fx.remove_ship("w_dead")
	w_dead.queue_free()
	await process_frame

	# 6. Multi-FPS smooth joins across 15, 30, 60, 120 fps (climb->peel, peel->return, home->patrol joins).
	for fps in [15, 30, 60, 120]:
		var fdt := 1.0 / float(fps)
		var wf := _make_wing(world, fx, "w_fps_%d" % fps, "sunward", "fighter", Vector3.ZERO)
		fx.volley("w_fps_%d" % fps, "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
		var fruns: Array = fx.dstate.get("craft_runs", []).duplicate()
		var prev_p := {}
		var prev_fwd := {}
		var prev_age := {}
		var worst_pos_ratio := 0.0
		var worst_home_turn := 0.0
		var worst_step_ang := 0.0
		var worst_join_yaw := 0.0
		var join_pitch_delta := 0.0
		var home_samples := 0
		var finite_ok := true
		var reformed_slots := {}
		var steps := int(ceil(2.5 * float(fps)))
		for _s in steps:
			_step_dt(fx, wf, fdt)
			for sl in wf.hull._reform_rem.size():
				if wf.hull._reform_rem[sl] > 0.0:
					reformed_slots[sl] = true
			for rr: Dictionary in fruns:
				var nn: Node3D = rr.get("node", null)
				if not is_instance_valid(nn) or not nn.visible: continue
				if not nn.position.is_finite() or not nn.basis.x.is_finite():
					finite_ok = false
					continue
				var nid := nn.get_instance_id()
				var fwd := nn.basis.x.normalized()
				var age: float = float(fx.now) - float(rr.get("t0", 0.0))
				var pl: float = float(rr.get("life", 0.0))
				if prev_p.has(nid) and age >= pl:
					home_samples += 1
					var step_d: float = nn.position.distance_to(prev_p[nid])
					worst_pos_ratio = maxf(worst_pos_ratio, step_d / (165.0 * fdt))
					if float(prev_age[nid]) >= pl:
						var ang := acos(clampf(fwd.dot(prev_fwd[nid]), -1.0, 1.0))
						worst_step_ang = maxf(worst_step_ang, ang)
						worst_home_turn = maxf(worst_home_turn, ang / fdt)
					else:
						var f0 := Vector3((prev_fwd[nid] as Vector3).x, 0.0, (prev_fwd[nid] as Vector3).z).normalized()
						var f1 := Vector3(fwd.x, 0.0, fwd.z).normalized()
						worst_join_yaw = maxf(worst_join_yaw, acos(clampf(f0.dot(f1), -1.0, 1.0)) / fdt)
						join_pitch_delta = maxf(join_pitch_delta, absf(fwd.y - (prev_fwd[nid] as Vector3).y))
				prev_p[nid] = nn.position
				prev_fwd[nid] = fwd
				prev_age[nid] = age
			if fx.dstate.get("craft_runs", []).is_empty() and wf.hull._reforming == 0:
				break
		check(finite_ok and home_samples >= 10 and worst_pos_ratio < 1.15 and worst_home_turn < 18.0 and worst_step_ang < (18.0 * fdt + 0.02) and worst_join_yaw < 12.0 and join_pitch_delta < minf(0.95, 18.0 * fdt + 0.15),
			"%d fps smooth home-leg joins (finite=%s samples=%d spd=%.3f home_turn=%.2f step_ang=%.3f join_yaw=%.2f join_dy=%.3f)" % [
				fps, str(finite_ok), home_samples, worst_pos_ratio, worst_home_turn, worst_step_ang, worst_join_yaw, join_pitch_delta])
		check(reformed_slots.size() == 3, "%d fps every craft slot enters begin_reform on landing (got %d/3)" % [fps, reformed_slots.size()])
		fx.remove_ship("w_fps_%d" % fps)
		wf.queue_free()
		await process_frame

	# 7. Calm Mode / Reduce Motion child-roll fix (Astra #14):
	#    (a) Full pass started in calm has EXACT 0 parent bank, 0 child roll/bank, 0 child weave/sway.
	#    (b) Parked wing patrol in calm has EXACT 0 bank & barrel roll across 600 frames.
	#    (c) Mid-flight toggle (off -> on) eases smoothly with 0 snap and 0 hit-time change.
	fx.reduce_motion = true
	var w_calm := _make_wing(world, fx, "w_calm", "chorus", "spore", Vector3.ZERO, true)
	var patrol_max_roll := 0.0
	for _f in 600:
		w_calm.hull.step(1.0 / 60.0)
		for cn: Node3D in w_calm.hull.craft:
			patrol_max_roll = maxf(patrol_max_roll, absf(_roll_of(cn.basis)))
	check(patrol_max_roll < 1e-4, "calm parked patrol has 0 roll/bank across 600 frames (max=%.6f)" % patrol_max_roll)
	fx.volley("w_calm", "sq", "tgt", {"weapon_id": "sporeb", "shots": [true, true], "hits": [{"hull": 1}, {"hull": 1}]})
	var calm_runs: Array = fx.dstate.get("craft_runs", []).duplicate()
	var calm_parent_roll := 0.0
	var calm_child_roll := 0.0
	var calm_child_sway := 0.0
	for _f in 140:
		_step_dt(fx, w_calm, 1.0 / 60.0)
		for rr: Dictionary in calm_runs:
			var nn: Node3D = rr.get("node", null)
			if not is_instance_valid(nn) or not nn.visible: continue
			calm_parent_roll = maxf(calm_parent_roll, absf(_roll_of(nn.basis)))
			var ch := nn.craft[0] as Node3D
			calm_child_roll = maxf(calm_child_roll, absf(_roll_of(ch.basis)))
			calm_child_sway = maxf(calm_child_sway, ch.position.length())
		if fx.dstate.get("craft_runs", []).is_empty(): break
	check(calm_parent_roll < 1e-4 and calm_child_roll < 1e-4 and calm_child_sway < 1e-4,
		"calm flight has 0 parent bank, 0 child roll, 0 child sway (p=%.6f c=%.6f sway=%.6f)" % [calm_parent_roll, calm_child_roll, calm_child_sway])
	fx.remove_ship("w_calm")
	w_calm.queue_free()
	await process_frame

	# Live mid-flight toggle (off -> on) + booked hit time invariance.
	fx.reduce_motion = false
	var w_tog := _make_wing(world, fx, "w_tog", "sunward", "fighter", Vector3.ZERO)
	fx.rng.seed = 54120
	var res_norm: Dictionary = fx.volley("w_tog", "sq", "tgt", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var tog_runs: Array = fx.dstate.get("craft_runs", []).duplicate()
	var prev_roll := {}
	var max_toggle_jump := 0.0
	var settled_parent := 1.0
	var settled_child := 1.0
	for f_idx in 120:
		if f_idx == 24:
			fx.reduce_motion = true
			w_tog.calm = true
		_step_dt(fx, w_tog, 1.0 / 60.0)
		for rr: Dictionary in tog_runs:
			var nn: Node3D = rr.get("node", null)
			if not is_instance_valid(nn) or not nn.visible: continue
			var nid := nn.get_instance_id()
			var rb := _roll_of(nn.basis)
			if prev_roll.has(nid) and f_idx >= 24:
				max_toggle_jump = maxf(max_toggle_jump, absf(rb - float(prev_roll[nid])))
			prev_roll[nid] = rb
			if f_idx >= 42:
				settled_parent = minf(settled_parent, absf(rb))
				settled_child = minf(settled_child, absf(_roll_of((nn.craft[0] as Node3D).basis)))
		if fx.dstate.get("craft_runs", []).is_empty(): break
	check(max_toggle_jump < 0.15 and settled_parent < 1e-3 and settled_child < 1e-3,
		"mid-flight calm toggle unwinds smoothly with 0 snap (jump=%.3f p=%.5f c=%.5f)" % [max_toggle_jump, settled_parent, settled_child])
	# Verify booked times unchanged by mid-flight toggle on identical fresh clocks.
	var fx_a := ProbeFX.new(); world.add_child(fx_a); fx_a.manual = true; fx_a.setup({"quality": "max", "shake": 0.0}); fx_a.rng.seed = 54120
	var fx_b := ProbeFX.new(); world.add_child(fx_b); fx_b.manual = true; fx_b.setup({"quality": "max", "shake": 0.0}); fx_b.rng.seed = 54120
	var ta := _make_target(world, fx_a, "t_same", Vector3(HT.HEX_ACROSS, 0, 0), "eclipse")
	var tb := _make_target(world, fx_b, "t_same", Vector3(HT.HEX_ACROSS, 0, 0), "eclipse")
	var wa := _make_wing(world, fx_a, "w_same", "sunward", "fighter", Vector3.ZERO)
	var wb := _make_wing(world, fx_b, "w_same", "sunward", "fighter", Vector3.ZERO)
	var res_ctrl: Dictionary = fx_a.volley("w_same", "sq", "t_same", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	var res_mid: Dictionary = fx_b.volley("w_same", "sq", "t_same", {"weapon_id": "guns", "shots": [true, true, true], "hits": [{"hull": 1}, {"hull": 1}, {"hull": 1}]})
	for f_t in 120:
		if f_t == 6:
			fx_b.reduce_motion = true
			wb.calm = true
		_step_dt(fx_a, wa, 1.0 / 60.0)
		_step_dt(fx_b, wb, 1.0 / 60.0)
	check(res_ctrl["impacts"] == res_mid["impacts"] and res_ctrl["fires"] == res_mid["fires"] and is_equal_approx(float(res_ctrl["done"]), float(res_mid["done"])),
		"mid-flight calm toggle leaves booked fires, impacts, and done bit-identical (0 ms delta)")
	fx_a.release(); fx_b.release(); fx_a.queue_free(); fx_b.queue_free()
	ta.queue_free(); tb.queue_free(); wa.queue_free(); wb.queue_free()
	fx.reduce_motion = false
	fx.remove_ship("w_tog")
	w_tog.queue_free()
	await process_frame

	# 8. Exact fx.rng parity across full 3-beat stepped pass + lw_muzzle_pop + patrol landing on clean isolated fx.
	var fx_rng := ProbeFX.new(); world.add_child(fx_rng); fx_rng.manual = true; fx_rng.setup({"quality": "max", "shake": 0.0})
	fx_rng.rng.seed = 88888
	var w_rng := _make_wing(world, fx_rng, "w_rng", "sunward", "fighter", Vector3.ZERO)
	var r1 := RandomNumberGenerator.new(); r1.seed = 999
	var t_a: float = float(fx_rng.now)
	var imp1 := WEAP._strafe(fx_rng, "guns", Vector3(0, ALT.WING, 0), Vector3(HT.HEX_ACROSS, 0, 0), t_a, Color.WHITE,
		{"engine": Color.ORANGE}, 1.0, 1.0, 0, "sunward", r1, 1.0, null, true, 0.0, 1, fx_rng.ship("w_rng"))
	var rng_after_strafe: int = fx_rng.rng.state
	for _f in 120:
		_step_dt(fx_rng, w_rng, 1.0 / 60.0)
	var rng_after_step: int = fx_rng.rng.state
	check(rng_after_strafe == rng_after_step, "stepping full 3-beat flight + home leg + lw_muzzle_pop leaves fx.rng untouched (%d == %d)" % [rng_after_strafe, rng_after_step])
	check(imp1 > t_a and imp1 < t_a + 0.5, "1-hex impact time stays in expected band (%.3f)" % (imp1 - t_a))
	fx_rng.release(); fx_rng.queue_free(); w_rng.queue_free()
	await process_frame

	# 8b. Fitted Glasswright fighter live moving muzzle: _craft_shots emits lw_muzzle_pop at _craft_muzzle + 1 steady light.
	var gw_wing := WING.new()
	world.add_child(gw_wing)
	gw_wing.setup("glasswrights", "fighter", 2.0, 1, 0.25)
	gw_wing.set_process(false)
	var gw_body := gw_wing.craft[0] as Node3D
	var gw_tur := Node3D.new()
	gw_tur.name = "turret_0"
	gw_tur.set_meta("extras", {"kind": "turret", "skin_bone": "gun_bone", "skin_yaw": 180.0, "skin_role": "weapon"})
	gw_body.add_child(gw_tur)
	var gw_rig := Skeleton3D.new()
	var gw_b := gw_rig.add_bone("gun_bone")
	gw_rig.set_bone_rest(gw_b, Transform3D.IDENTITY)
	gw_tur.add_child(gw_rig)
	var gw_muz := Node3D.new()
	gw_muz.name = "hp_w0_guns_T_0"
	gw_muz.position = Vector3(0.4, 0.0, 0.0)
	gw_tur.add_child(gw_muz)
	var gw_mount := HULL.new()
	gw_mount._read_turrets(gw_body)
	gw_mount._read_points(gw_body)
	gw_wing.position = Vector3(12.0, ALT.WING, 0.0)
	gw_mount.turret_aim(0, Vector3(20.0, 0.0, 20.0), 0.0)
	gw_mount.turret_step(0.5)
	fx.pop_spawns.clear()
	fx._lev.clear()
	var gw_lights: Array = []
	var rng_gw: int = fx.rng.state
	var gw_run := {"gun": gw_mount, "body": gw_body, "focus": Vector3(20.0, 0.0, 20.0), "lit": true, "lk": "guns", "pop_size": 1.05,
		"shots": [
			{"at": float(fx.now), "stop": float(fx.now) + 0.2, "col": Color.WHITE, "power": 8.0, "length": 3.5, "width": 0.35},
			{"at": float(fx.now), "stop": float(fx.now) + 0.2, "col": Color.WHITE, "power": 8.0, "length": 3.5, "width": 0.35},
		]}
	var expected_muz: Vector3 = WEAP._craft_muzzle(gw_run)
	WEAP._craft_shots(fx, gw_run)
	_collect_pass_lights(fx, gw_lights)
	check(fx.pop_spawns.size() == 2 and (fx.pop_spawns[0][1] as Vector3).distance_to(expected_muz) < 1e-4,
		"fitted Glasswright fighter emits lw_muzzle_pop from exact live _craft_muzzle (pops=%d)" % fx.pop_spawns.size())
	check(gw_lights.size() == 1 and float(gw_lights[0][3]) <= 2.4 + 1e-4,
		"fitted Glasswright multi-burst pass emits at most 1 steady light (got %d)" % gw_lights.size())
	check(fx.rng.state == rng_gw, "fitted Glasswright _craft_shots preserves exact fx.rng state")
	gw_wing.queue_free()
	await process_frame

	# 9. Verify look_moments.json carries return-leg capture windows on both existing wing rows.
	var lm_text := FileAccess.get_file_as_string("res://bench/look_moments.json")
	var lm_data = JSON.parse_string(lm_text)
	var found_wins := {}
	if lm_data is Dictionary and lm_data.get("rows") is Array:
		for row_m in lm_data["rows"]:
			if row_m is Dictionary and str(row_m.get("id", "")) in ["w_sq_guns_void_hull", "w_sq_bombs_void_hull"]:
				var wins: Array = row_m.get("windows", [])
				found_wins[str(row_m["id"])] = wins.size() >= 2 and float(wins[1][1]) > 0.2
	check(bool(found_wins.get("w_sq_guns_void_hull", false)) and bool(found_wins.get("w_sq_bombs_void_hull", false)),
		"look_moments.json adds return-leg capture windows to both wing rows (%s)" % str(found_wins))

	# 10. Clean teardown and zero orphan leaks.
	fx.park_encounter()
	for left: Node in fx.encounter_nodes():
		left.free()
	fx.reset_encounter()
	tgt.queue_free()
	fx.release()
	fx.queue_free()
	await process_frame
	await process_frame
	var orphans_end := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	check(orphans_end <= orphans_start, "zero leaked orphan nodes after teardown (%d -> %d)" % [orphans_start, orphans_end])

	print("STRIKE_WING_FLIGHT_CHECK %d checks, %d failures" % [checks, failures])
	world.queue_free()
	await process_frame
	SV.clear_static()
	FX.clear_static()
	quit(0 if failures == 0 else 1)
