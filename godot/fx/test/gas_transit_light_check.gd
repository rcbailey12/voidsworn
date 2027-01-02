extends SceneTree
# Issue 5413 (Wave A Weapon FX F12, Astra #16): optional live transit lamp colour in nebula gas.
# Verifies:
#   1. All 6 factions' real legal weapon volleys colour nearby nebula cards and Max FogVolumes from the live transit lamp.
#   2. Single strongest admitted transit lamp feeds at most ONE spare slot (< 4 event lamps) with reduced energy.
#   3. Zero eviction when 4 event lamps already occupy the patch, even when the transit lamp is brighter.
#   4. Max/High active, Low and Compatibility strictly silent (including mid-battle downgrade).
#   5. Idle, PD intercept, contact/miss end, park_encounter, reset_encounter and release leave zero transit colour.
#   6. Reduce Flashing scales transit gas energy once (0.45x, no double-cut, paused toggle safe) with exact perf6 on/off parity.
#   7. Zero new Godot lights, exact fx.rng parity, Motion 5 nebula wake intact, and zero orphan nodes or engine errors.
# Run: godot --headless --path godot --script res://fx/test/gas_transit_light_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const WORLD := preload("res://world/world.gd")
const LIVING := preload("res://world/world_living.gd")
const FX := preload("res://fx/fx.gd")
const API := preload("res://rules/battle_api.gd")
const BL := preload("res://world/board_look.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const DT := 1.0 / 60.0
const PERF6_ENV := "VS_LOSSLESS_PERF6"
# [faction, volley_kind, weapon_id] - all legal FAC_WPOOL entries that spawn transit lamps
const FACTION_VOLLEYS := [
	["sunward", "battery", "battery"],
	["hullbreakers", "torp", "htorp"],
	["meridian", "battery", "hturbo"],
	["glasswrights", "torp", "startorp"],
	["eclipse", "gauss", "gauss"],
	["chorus", "bio", "bioplasma"],
]


class ErrorLog extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING:
			return
		lock.lock()
		rows.append(rationale if not rationale.is_empty() else code)
		lock.unlock()


var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "gas_transit_light_check", 180.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if ok:
		print("ok: " + msg)
	else:
		failures += 1
		printerr("FAIL: " + msg)


func _hw(q: int, r: int, _y := 0.0) -> Vector3:
	return Vector3(q * 17.320508 + r * 8.660254, 0.0, r * 15.0)


func _build_fixture(quality: String, fac := "sunward", calm := false, perf6 := "",
		with_storm := false, with_wake := false) -> Dictionary:
	var api := API.new()
	_check(api.load_rules() == "", "rules load (%s/%s)" % [quality, fac])
	api.new_battle_scenario({"seed": 5413, "sector": 1, "admiral": "vex", "fleet": ["warden"], "fac": fac,
		"obj": "rout", "shape": "open", "map": "storm", "dep": "line", "kind": "battle"}, 5413)
	var terrain: Dictionary = api.R.B["terrain"]
	terrain.clear()
	for q in range(-1, 2):
		terrain["%d,0" % q] = "neb"
	if with_storm:
		for q in range(6, 9):
			terrain["%d,0" % q] = "storm"
	var host := Node3D.new()
	root.add_child(host)
	var cam := Camera3D.new()
	host.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 120.0, 140.0), Vector3.ZERO)
	cam.make_current()
	var fx := FX.new()
	host.add_child(fx)
	fx.manual = true
	OS.set_environment(PERF6_ENV, perf6)
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "shake": 0.0, "unit": 1.0, "seed": 5413})
	OS.unset_environment(PERF6_ENV)
	var world = WORLD.new()
	host.add_child(world)
	BL.set_look("cine", false)
	world.build(api.view(), {"hex_world": _hw, "quality": quality, "seed": 5413, "fac": fac, "fx": fx,
		"nebula_wake": with_wake})
	world.set_look()
	var neb_patch := {}
	var storm_patch := {}
	for p in world._living._gas_patches:
		if bool(p.storm):
			storm_patch = p
		else:
			neb_patch = p
	return {"host": host, "cam": cam, "fx": fx, "world": world, "living": world._living,
		"neb": neb_patch, "storm": storm_patch}


func _add_ship(host: Node3D, fx: FX, id: String, at: Vector3, faction: String) -> void:
	var body := Node3D.new()
	body.position = at
	host.add_child(body)
	var box := BoxMesh.new()
	box.size = Vector3(16.0, 3.5, 5.0)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi],
		"cut_on_arrival": false, "shielded": false})


func _free_fixture(f: Dictionary) -> void:
	var fx: FX = f["fx"]
	if is_instance_valid(fx) and not fx.released:
		fx.release(false)
	var host: Node3D = f["host"]
	if is_instance_valid(host):
		host.queue_free()


func _omni_count(node: Node) -> int:
	return node.find_children("*", "OmniLight3D", true, false).size()


func _vec3_col(v: Vector4) -> Vector3:
	return Vector3(v.x, v.y, v.z)


func _check_six_factions() -> void:
	var seen_colours: Array[Vector3] = []
	for row: Array in FACTION_VOLLEYS:
		var fac: String = row[0]
		var kind: String = row[1]
		var weapon_id: String = row[2]
		var f := _build_fixture("max", fac)
		var fx: FX = f["fx"]
		var living = f["living"]
		var neb: Dictionary = f["neb"]
		var omnis_before := _omni_count(f["host"])
		# Place shooter and target far outside the nebula's combat-light reach so muzzle/impact lamps never enter it.
		_add_ship(f["host"], fx, "A", Vector3(-165.0, 0.0, 0.0), fac)
		_add_ship(f["host"], fx, "B", Vector3(165.0, 0.0, 0.0), "meridian")
		fx.step(DT)
		living._process(DT)
		_check(int(neb.mat.get_shader_parameter("combat_light_count")) == 0
			and int(neb.fog_mat.get_shader_parameter("combat_light_count")) == 0,
			"%s: idle nebula cards and fog start at 0 combat lights" % fac)
		fx.volley("A", kind, "B", {"weapon_id": weapon_id, "shots": [true],
			"hits": [{"hull": 6, "shield": 0, "section": "mid"}]})
		var lit_frames := 0
		var moved := false
		var first_pos := Vector3.INF
		var col_ok := true
		var energy_ok := true
		var fog_synced := true
		var sampled_rgb := Vector3.ZERO
		for _i in 600:
			fx.step(DT)
			living._process(DT)
			var cnt := int(neb.mat.get_shader_parameter("combat_light_count"))
			var fcnt := int(neb.fog_mat.get_shader_parameter("combat_light_count"))
			if cnt != fcnt:
				fog_synced = false
			var probe := {}
			var has_t := fx.strongest_transit_light(probe)
			if cnt > 0 and has_t:
				var pos_u: PackedVector4Array = neb.mat.get_shader_parameter("combat_pos")
				var col_u: PackedVector4Array = neb.mat.get_shader_parameter("combat_col")
				var fcol_u: PackedVector4Array = neb.fog_mat.get_shader_parameter("combat_col")
				var tp: Vector3 = probe["position"]
				if absf(tp.x) <= 55.0:
					lit_frames += 1
					var upos := Vector3(pos_u[0].x, pos_u[0].y, pos_u[0].z)
					if upos.distance_to(tp) > 0.05:
						col_ok = false
					if first_pos.is_finite():
						if first_pos.distance_to(upos) > 2.0:
							moved = true
					else:
						first_pos = upos
					var want_c: Color = (probe["color"] as Color).srgb_to_linear()
					var got_c := _vec3_col(col_u[0])
					if got_c.distance_to(Vector3(want_c.r, want_c.g, want_c.b)) > 0.01 \
							or _vec3_col(fcol_u[0]).distance_to(got_c) > 0.001:
						col_ok = false
					sampled_rgb = got_c
					var want_int := clampf(float(probe["energy"]) / 8.0, 0.0, 1.0) * LIVING.TRANSIT_LIGHT_SCALE
					if absf(col_u[0].w - want_int) > 0.002 or col_u[0].w >= 0.78:
						energy_ok = false
			if fx._transit.is_empty() and lit_frames > 0 and fx._lev.is_empty():
				break
		for _i in 120:
			fx.step(DT)
			living._process(DT)
		var end_cnt := int(neb.mat.get_shader_parameter("combat_light_count"))
		var end_fcnt := int(neb.fog_mat.get_shader_parameter("combat_light_count"))
		var omnis_after := _omni_count(f["host"])
		_check(lit_frames >= 3 and moved and col_ok and energy_ok and fog_synced
			and end_cnt == 0 and end_fcnt == 0 and omnis_after == omnis_before,
			"%s (%s): live transit lit nebula %d frames (moved=%s col=%s energy=%s fog=%s end=%d/%d omnis=%d->%d)" % [
				fac, weapon_id, lit_frames, str(moved), str(col_ok), str(energy_ok), str(fog_synced),
				end_cnt, end_fcnt, omnis_before, omnis_after])
		seen_colours.append(sampled_rgb)
		_free_fixture(f)
		await process_frame
	# Verify all 6 factions produced distinct gas colours.
	var distinct := true
	for i in seen_colours.size():
		for j in range(i + 1, seen_colours.size()):
			if seen_colours[i].distance_to(seen_colours[j]) < 0.05:
				distinct = false
	_check(distinct, "all 6 faction transit colours uploaded into gas are distinct")


func _check_spare_slot_and_zero_eviction() -> void:
	var f := _build_fixture("max", "sunward", false, "", true)
	var fx: FX = f["fx"]
	var living = f["living"]
	var neb: Dictionary = f["neb"]
	var storm: Dictionary = f["storm"]
	var neb_c := Vector3(0.0, 1.0, 0.0)
	# 1. Multiple live transit lamps inside the nebula: ONLY the single strongest uses ONE spare slot.
	fx.transit_round(neb_c + Vector3(-5.0, 0.0, 0.0), Vector3.ZERO, fx.now, fx.now + 4.0, 2.2, Color(1.0, 0.1, 0.1), 18.0)
	fx.transit_round(neb_c, Vector3.ZERO, fx.now, fx.now + 4.0, 5.4, Color(0.1, 0.9, 1.0), 26.0)
	fx.transit_round(neb_c + Vector3(5.0, 0.0, 0.0), Vector3.ZERO, fx.now, fx.now + 4.0, 3.2, Color(0.1, 1.0, 0.2), 20.0)
	for _i in 10:
		fx.step(DT)
	living._process(DT)
	var cnt0 := int(neb.mat.get_shader_parameter("combat_light_count"))
	var cols0: PackedVector4Array = neb.mat.get_shader_parameter("combat_col")
	var cyan_lin := Color(0.1, 0.9, 1.0).srgb_to_linear()
	_check(cnt0 == 1 and _vec3_col(cols0[0]).distance_to(Vector3(cyan_lin.r, cyan_lin.g, cyan_lin.b)) < 0.01
		and int(storm.mat.get_shader_parameter("combat_light_count")) == 0,
		"3 live transit lamps occupy exactly 1 spare slot (strongest cyan wins, far storm stays 0; got %d)" % cnt0)

	# 2. Spare-slot injection with 1, 2 and 3 event lamps in the patch.
	var orange := Color(1.0, 0.4, 0.05)
	var orange_lin := orange.srgb_to_linear()
	var orange_v := Vector3(orange_lin.r, orange_lin.g, orange_lin.b)
	for ev_n in [1, 2, 3]:
		var ext: Array = []
		for k in ev_n:
			ext.append({"pos": neb_c + Vector3(float(k - 1) * 4.0, 0.0, 0.0), "col": orange, "energy": 2.0, "range": 24.0})
		living.set_combat_lights(ext)
		living._process(DT)
		var cnt := int(neb.mat.get_shader_parameter("combat_light_count"))
		var cols: PackedVector4Array = neb.mat.get_shader_parameter("combat_col")
		var last_is_cyan := _vec3_col(cols[ev_n]).distance_to(Vector3(cyan_lin.r, cyan_lin.g, cyan_lin.b)) < 0.01
		_check(cnt == ev_n + 1 and last_is_cyan,
			"%d event lamp(s) + transit fills slot %d with transit cyan (count=%d)" % [ev_n, ev_n, cnt])

	# 3. Four dimmer event lamps MUST NOT be evicted by the brighter cyan transit lamp (tested with both external and real _lpool).
	var four_ext: Array = []
	for k in 4:
		four_ext.append({"pos": neb_c + Vector3(float(k - 1.5) * 4.0, 0.0, 0.0), "col": orange, "energy": 1.6, "range": 24.0})
	living.set_combat_lights(four_ext)
	living._process(DT)
	var cnt4 := int(neb.mat.get_shader_parameter("combat_light_count"))
	var cols4: PackedVector4Array = neb.mat.get_shader_parameter("combat_col")
	var all_orange := cnt4 == 4
	for s in 4:
		if _vec3_col(cols4[s]).distance_to(orange_v) > 0.01:
			all_orange = false
	_check(all_orange, "4 dimmer external event lamps are never evicted by brighter cyan transit lamp")

	living.set_combat_lights([])
	for k in 4:
		fx.light(neb_c + Vector3(float(k - 1.5) * 4.0, 0.0, 0.0), fx.now, 0.5, 1.8, orange, 1, 24.0)
	fx.step(DT)
	fx.step(DT)
	living._process(DT)
	var cnt_pool := int(neb.mat.get_shader_parameter("combat_light_count"))
	var cols_pool: PackedVector4Array = neb.mat.get_shader_parameter("combat_col")
	var pool_all_orange := cnt_pool == 4
	for s in 4:
		if _vec3_col(cols_pool[s]).distance_to(orange_v) > 0.01:
			pool_all_orange = false
	_check(pool_all_orange, "4 real _lpool event lamps are never evicted by brighter cyan transit lamp")

	# Once those 4 event lamps expire, the still-live transit lamp smoothly takes slot 0.
	for _i in 40:
		fx.step(DT)
	living._process(DT)
	var cnt_after := int(neb.mat.get_shader_parameter("combat_light_count"))
	var cols_after: PackedVector4Array = neb.mat.get_shader_parameter("combat_col")
	_check(cnt_after == 1 and _vec3_col(cols_after[0]).distance_to(Vector3(cyan_lin.r, cyan_lin.g, cyan_lin.b)) < 0.01,
		"after 4 event lamps expire, live transit lamp takes slot 0 (count=%d)" % cnt_after)
	_free_fixture(f)
	await process_frame


func _check_quality_and_compat() -> void:
	# High quality gets transit colour in gas cards.
	var f_hi := _build_fixture("high", "meridian")
	var fx_hi: FX = f_hi["fx"]
	var neb_hi: Dictionary = f_hi["neb"]
	fx_hi.transit_round(Vector3(0.0, 1.0, 0.0), Vector3.ZERO, fx_hi.now, fx_hi.now + 3.0, 4.4, Color(0.55, 0.82, 1.0), 24.0)
	for _i in 8:
		fx_hi.step(DT)
	f_hi["living"]._process(DT)
	_check(int(neb_hi.mat.get_shader_parameter("combat_light_count")) == 1,
		"High quality injects live transit lamp colour into nebula cards")
	_free_fixture(f_hi)
	await process_frame

	# Low quality stays strictly dark for transit lamps.
	var f_lo := _build_fixture("low", "sunward")
	var fx_lo: FX = f_lo["fx"]
	var neb_lo: Dictionary = f_lo["neb"]
	fx_lo.transit_round(Vector3(0.0, 1.0, 0.0), Vector3.ZERO, fx_lo.now, fx_lo.now + 3.0, 5.0, Color.CYAN, 26.0)
	for _i in 8:
		fx_lo.step(DT)
	f_lo["living"]._process(DT)
	var probe_lo := {}
	_check(int(neb_lo.mat.get_shader_parameter("combat_light_count")) == 0 and not fx_lo.strongest_transit_light(probe_lo),
		"Low quality emits zero transit colour in gas")
	_free_fixture(f_lo)
	await process_frame

	# Mid-battle downgrade from Max to Low and Compatibility clears gas immediately even before fx.step().
	var f_dyn := _build_fixture("max", "sunward")
	var fx_dyn: FX = f_dyn["fx"]
	var liv_dyn = f_dyn["living"]
	var neb_dyn: Dictionary = f_dyn["neb"]
	fx_dyn.transit_round(Vector3(0.0, 1.0, 0.0), Vector3.ZERO, fx_dyn.now, fx_dyn.now + 4.0, 5.0, Color.CYAN, 26.0)
	for _i in 8:
		fx_dyn.step(DT)
	liv_dyn._process(DT)
	_check(int(neb_dyn.mat.get_shader_parameter("combat_light_count")) == 1, "Max transit active before downgrade")
	fx_dyn.quality = "low"
	liv_dyn._process(0.0)
	var immed_low := int(neb_dyn.mat.get_shader_parameter("combat_light_count"))
	fx_dyn.step(DT)
	liv_dyn._process(DT)
	var step_low := int(neb_dyn.mat.get_shader_parameter("combat_light_count"))
	_check(immed_low == 0 and step_low == 0 and int(neb_dyn.fog_mat.get_shader_parameter("combat_light_count")) == 0,
		"mid-battle Max->Low clears gas transit colour immediately (%d) and after step (%d)" % [immed_low, step_low])
	fx_dyn.quality = "max"
	for _i in 8:
		fx_dyn.step(DT)
	liv_dyn._process(DT)
	_check(int(neb_dyn.mat.get_shader_parameter("combat_light_count")) == 1, "Max restored brings transit back")
	fx_dyn.compat = true
	liv_dyn._process(0.0)
	var immed_compat := int(neb_dyn.mat.get_shader_parameter("combat_light_count"))
	fx_dyn.step(DT)
	liv_dyn._process(DT)
	var step_compat := int(neb_dyn.mat.get_shader_parameter("combat_light_count"))
	_check(immed_compat == 0 and step_compat == 0,
		"Compatibility renderer clears gas transit colour immediately (%d) and after step (%d)" % [immed_compat, step_compat])
	_free_fixture(f_dyn)
	await process_frame


func _check_intercept_and_teardown() -> void:
	# PD intercept of a real torpedo flying through the nebula: lit before dead_at, silent immediately on intercept.
	var f := _build_fixture("max", "sunward")
	var fx: FX = f["fx"]
	var living = f["living"]
	var neb: Dictionary = f["neb"]
	_add_ship(f["host"], fx, "A", Vector3(-120.0, 0.0, 0.0), "sunward")
	_add_ship(f["host"], fx, "B", Vector3(120.0, 0.0, 0.0), "meridian")
	fx.volley("A", "torp", "B", {"weapon_id": "torp", "pd": 1, "shots": [false]})
	var lit_before := 0
	var saw_down := false
	var down_transit_gone := false
	for _i in 500:
		fx.step(DT)
		living._process(DT)
		for p: Dictionary in fx.dstate.get("proj", []):
			if p.has("down"):
				saw_down = true
				var probe := {}
				down_transit_gone = not fx.strongest_transit_light(probe) \
					and int(neb.mat.get_shader_parameter("combat_light_count")) == 0 \
					and int(neb.fog_mat.get_shader_parameter("combat_light_count")) == 0
				break
			elif fx.now >= float(p["t0"]) and int(neb.mat.get_shader_parameter("combat_light_count")) == 1:
				lit_before += 1
		if saw_down:
			break
	_check(lit_before >= 3 and saw_down and down_transit_gone,
		"PD-intercepted torpedo lights nebula before shoot-down (%d frames) and clears immediately on intercept" % lit_before)

	# Idle step check: after clearing, fx.idle_light_steps still advances normally.
	for _i in 90:
		fx.step(DT)
		living._process(DT)
	var idle_before := fx.idle_light_steps
	fx.step(DT)
	living._process(DT)
	_check(fx.idle_light_steps == idle_before + 1 and int(neb.mat.get_shader_parameter("combat_light_count")) == 0,
		"idle frames keep early-exit light steps (%d->%d) and 0 gas lights" % [idle_before, fx.idle_light_steps])

	# Teardown paths: park_encounter, reset_encounter and release each clear gas colour immediately.
	fx.transit_round(Vector3(0.0, 1.0, 0.0), Vector3.ZERO, fx.now, fx.now + 4.0, 4.8, Color.CYAN, 24.0)
	for _i in 8:
		fx.step(DT)
	living._process(DT)
	_check(int(neb.mat.get_shader_parameter("combat_light_count")) == 1, "transit lit before park_encounter")
	fx.park_encounter()
	living._process(0.0)
	_check(int(neb.mat.get_shader_parameter("combat_light_count")) == 0
		and int(neb.fog_mat.get_shader_parameter("combat_light_count")) == 0,
		"park_encounter clears gas transit colour immediately")
	fx.reset_encounter()
	fx.step(DT)
	living._process(DT)
	_check(int(neb.mat.get_shader_parameter("combat_light_count")) == 0, "reset_encounter keeps gas clear")

	fx.transit_round(Vector3(0.0, 1.0, 0.0), Vector3.ZERO, fx.now, fx.now + 4.0, 4.8, Color.CYAN, 24.0)
	for _i in 8:
		fx.step(DT)
	living._process(DT)
	_check(int(neb.mat.get_shader_parameter("combat_light_count")) == 1, "transit lit before release")
	fx.release(false)
	living._process(0.0)
	_check(int(neb.mat.get_shader_parameter("combat_light_count")) == 0
		and int(neb.fog_mat.get_shader_parameter("combat_light_count")) == 0,
		"release clears gas transit colour immediately")
	_free_fixture(f)
	await process_frame


func _check_reduce_flashing_and_perf6_parity() -> void:
	var results := {}
	for perf6 in ["", "0"]:
		var label := "perf6=on" if perf6 == "" else "perf6=off"
		var f_std := _build_fixture("max", "meridian", false, perf6)
		var f_calm := _build_fixture("max", "meridian", true, perf6)
		var col := Color(0.55, 0.82, 1.0)
		var start := Vector3(-12.0, 1.0, 0.0)
		var vel := Vector3(40.0, 0.0, 0.0)
		(f_std["fx"] as FX).transit_round(start, vel, (f_std["fx"] as FX).now, (f_std["fx"] as FX).now + 2.0, 4.6, col, 24.0)
		(f_calm["fx"] as FX).transit_round(start, vel, (f_calm["fx"] as FX).now, (f_calm["fx"] as FX).now + 2.0, 4.6, col, 24.0)
		# Step 15 frames (0.25 s >= 0.15 s calm ramp) so both lamps sit at full plateau.
		for _i in 15:
			(f_std["fx"] as FX).step(DT)
			(f_calm["fx"] as FX).step(DT)
		f_std["living"]._process(DT)
		f_calm["living"]._process(DT)
		var pos_std: PackedVector4Array = f_std["neb"].mat.get_shader_parameter("combat_pos")
		var col_std: PackedVector4Array = f_std["neb"].mat.get_shader_parameter("combat_col")
		var pos_calm: PackedVector4Array = f_calm["neb"].mat.get_shader_parameter("combat_pos")
		var col_calm: PackedVector4Array = f_calm["neb"].mat.get_shader_parameter("combat_col")
		var std_int := col_std[0].w
		var calm_int := col_calm[0].w
		var ratio := calm_int / maxf(std_int, 1e-6)
		_check(std_int > 0.1 and absf(ratio - FX.CALM_LIGHT_K) < 0.005,
			"%s: Reduce Flashing scales transit gas once (ratio=%.4f, want %.2f, std=%.4f calm=%.4f)" % [
				label, ratio, FX.CALM_LIGHT_K, std_int, calm_int])

		# Paused mid-flight toggle on std fixture: immediate single cut before fx.step(), no double-cut after fx.step().
		(f_std["fx"] as FX).reduce_flashing = true
		f_std["living"]._process(0.0)
		var paused_int := (f_std["neb"].mat.get_shader_parameter("combat_col") as PackedVector4Array)[0].w
		(f_std["fx"] as FX).step(DT)
		f_std["living"]._process(DT)
		var stepped_int := (f_std["neb"].mat.get_shader_parameter("combat_col") as PackedVector4Array)[0].w
		_check(absf(paused_int - calm_int) < 0.002 and absf(stepped_int - calm_int) < 0.002,
			"%s: paused Reduce Flashing toggle softens once (paused=%.4f stepped=%.4f want=%.4f)" % [
				label, paused_int, stepped_int, calm_int])

		results[perf6] = {"pos_std": pos_std[0], "col_std": col_std[0], "pos_calm": pos_calm[0], "col_calm": col_calm[0]}
		_free_fixture(f_std)
		_free_fixture(f_calm)
		await process_frame

	var a: Dictionary = results[""]
	var b: Dictionary = results["0"]
	var parity_ok := (a["pos_std"] as Vector4).distance_to(b["pos_std"]) < 1e-4 \
		and (a["col_std"] as Vector4).distance_to(b["col_std"]) < 1e-4 \
		and (a["pos_calm"] as Vector4).distance_to(b["pos_calm"]) < 1e-4 \
		and (a["col_calm"] as Vector4).distance_to(b["col_calm"]) < 1e-4
	_check(parity_ok, "perf6 on vs off agree bit-for-bit on transit gas position, colour and energy")


func _check_rng_parity_and_motion5() -> void:
	# Exact fx.rng and clock parity with world_living gas patches vs without world_living.
	var states: Array = []
	for with_world in [true, false]:
		var host := Node3D.new()
		root.add_child(host)
		var cam := Camera3D.new()
		host.add_child(cam)
		cam.look_at_from_position(Vector3(0.0, 120.0, 140.0), Vector3.ZERO)
		var fx := FX.new()
		host.add_child(fx)
		fx.manual = true
		fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "unit": 1.0, "seed": 5413})
		var living = null
		if with_world:
			var api := API.new()
			api.load_rules()
			api.new_battle_scenario({"seed": 5413, "sector": 1, "admiral": "vex", "fleet": ["warden"], "fac": "sunward",
				"obj": "rout", "shape": "open", "map": "storm", "dep": "line", "kind": "battle"}, 5413)
			var terrain: Dictionary = api.R.B["terrain"]
			terrain.clear()
			for q in range(-1, 2):
				terrain["%d,0" % q] = "neb"
			var world = WORLD.new()
			host.add_child(world)
			BL.set_look("cine", false)
			world.build(api.view(), {"hex_world": _hw, "quality": "max", "seed": 5413, "fac": "sunward", "fx": fx})
			world.set_look()
			living = world._living
		_add_ship(host, fx, "A", Vector3(-165.0, 0.0, 0.0), "sunward")
		_add_ship(host, fx, "B", Vector3(165.0, 0.0, 0.0), "meridian")
		for row: Array in FACTION_VOLLEYS:
			fx.volley("A", row[1], "B", {"weapon_id": row[2], "shots": [true],
				"hits": [{"hull": 5, "shield": 0, "section": "mid"}]})
			for _i in 60:
				fx.step(DT)
				if living != null:
					living._process(DT)
		states.append([fx.rng.state, fx.now])
		fx.release(false)
		host.queue_free()
		await process_frame
	_check(states[0] == states[1], "exact fx.rng and clock parity with and without gas transit lighting (%s)" % [states])

	# Motion 5 nebula wake stays untouched alongside transit gas colour.
	var f_wake := _build_fixture("max", "sunward", false, "", false, true)
	var fx_w: FX = f_wake["fx"]
	var liv_w = f_wake["living"]
	fx_w.transit_round(Vector3(0.0, 1.0, 0.0), Vector3.ZERO, fx_w.now, fx_w.now + 2.0, 4.4, Color.CYAN, 24.0)
	for _i in 8:
		fx_w.step(DT)
	liv_w._process(DT)
	_check(liv_w._wake != null and fx_w.shove_limit > 0
		and int(f_wake["neb"].mat.get_shader_parameter("combat_light_count")) == 1,
		"Motion 5 nebula wake stays active and untouched alongside transit gas colour")
	_free_fixture(f_wake)
	await process_frame


func _run() -> void:
	OS.set_environment("VS_NEBULA_ROUTE", "fog")
	await process_frame
	await process_frame
	var orphans_start := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	await _check_six_factions()
	await _check_spare_slot_and_zero_eviction()
	await _check_quality_and_compat()
	await _check_intercept_and_teardown()
	await _check_reduce_flashing_and_perf6_parity()
	await _check_rng_parity_and_motion5()
	await process_frame
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	var orphans_delta := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) - orphans_start
	OS.remove_logger(errors)
	_check(orphans_delta <= 0, "zero orphan nodes leaked (delta=%d)" % orphans_delta)
	_check(errors.rows.is_empty(), "zero engine errors during check (%d: %s)" % [errors.rows.size(), errors.rows.slice(0, 3)])
	print("GAS_TRANSIT_LIGHT_CHECK %s (%d checks, %d failed)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
