extends SceneTree
# Issue 4312: the per-frame ship and wing motion was rewritten without its per-frame allocations and repeated trig. This
# holds the rewrite to the code it replaced. OldShip and OldWing carry the bodies from 38da911b5; both fly side by side.
# 1. Warships: the hull, root, trims, jets, glows and drop line match bit for bit through rest, a glide, nod, bank, calm,
#    a hot drop line, death and revival.
# 2. Wings: every craft within 0.0001 units and 0.001 rad on the patrol loop, the same trail samples, and the same surface
#    format, vertex count and order as the ImmediateMesh ribbon.
# 3. The effect warm-up's batch rule (stage_in.gd next_warm_batch).
# 4. CPU: 20 warships and 4 wings, before against after in one process. It prints the milliseconds and asks for a third off.
#    godot --headless --path godot --script res://render/test/perf_4312_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const WING := preload("res://render/squadron_wing.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const HT := preload("res://render/hull_table.gd")
const FRAMES := 2400
const ROWS := [["sunward", "Destroyer"], ["sunward", "Battleship"], ["meridian", "Cruiser"], ["meridian", "Carrier"],
	["chorus", "Destroyer"], ["chorus", "Cruiser"], ["glasswrights", "Cruiser"], ["eclipse", "Cruiser"],
	["eclipse", "Dreadnought"], ["hullbreakers", "Destroyer"], ["hullbreakers", "Cruiser"], ["hullbreakers", "Battleship"]]
var fails := 0
var ship_us := [0.0, 0.0]
var wing_us := [0.0, 0.0]


class Clock extends Node:
	var step_count := 0
	var now := 0.0
	var dt := 0.0

	func tick(step: float) -> void:
		dt = step
		now += step
		step_count += 1


class OldShip extends SHIP_VIEW:
	func _rest_xf() -> Transform3D:
		return rest_xf(_rest_y, _rest_s + foot_shift, _rest_k, hull_lift + band_y)


	func _ease_rest(dt: float) -> void:
		if busy() and glide:
			var r := _gl_rest_at(_gl_base_time(gl_p))
			_rest_y = float(r[0])
			_rest_s = r[1]
			_rest_k = float(r[2])
			return
		var ty := 0.0 if busy() else rest_yaw
		var ts := Vector3.ZERO if busy() else rest_shift
		var tk := 1.0 if busy() else rest_scale
		var k := 1.0 - exp(-dt * REST_EASE) if not calm else 1.0
		_rest_y = lerpf(_rest_y, ty, k) if absf(_rest_y - ty) > 0.0005 else ty
		_rest_s = _rest_s.lerp(ts, k) if _rest_s.distance_to(ts) > 0.0005 else ts
		_rest_k = lerpf(_rest_k, tk, k) if absf(_rest_k - tk) > 0.0005 else tk


	func _drop_step(dt: float) -> void:
		if drop == null:
			return
		drop_hot = move_toward(drop_hot, drop_hot_target, dt * 5.0) if dt > 0.0 else drop_hot_target
		_draw_drop()


	func _old_sway_trims(sw: Dictionary, step: float) -> void:
		_trim_cool = maxf(_trim_cool - step, 0.0)
		if _sway_last.is_empty():
			_sway_last = sw
			return
		if step <= 0.0:
			return
		var o: Vector3 = sw["off"]
		var o0: Vector3 = _sway_last["off"]
		var v := Vector3(o.z - o0.z, 0.0, float(sw["yaw"]) - float(_sway_last["yaw"]))
		_sway_last = sw
		var k := float(IDLE_MOTION.sway_of(fac)["trim"]) * _sway_mix
		for axis in 3:
			var was := _sway_v[axis]
			var now := v[axis]
			if absf(now) < 1e-7:
				continue
			if was != 0.0 and signf(was) != signf(now) and _trim_cool <= 0.0:
				_jets_hp_only = true
				_trim_burst.clear()
				match axis:
					0: _side_puffs(signf(now), k)
					2: _couple_puffs(signf(now), k)
				_jets_hp_only = false
				_trim_cool = IDLE_MOTION.TRIM_GAP
			_sway_v[axis] = now


	func _step_motion(dt: float) -> void:
		if dead:
			path_dur = 0.0
			glide = false
			thrust = 0.0
			bank = 0.0
		if not squad_kind.is_empty():
			hull.active = not dead and visible
		if path_dur > 0.0 and glide:
			_glide_step(dt)
		elif thrust + jet_retro + jet_aft + absf(jet_side) + absf(jet_turn) + absf(jet_lift) + absf(nod) + absf(bank) > 0.0 and path_dur <= 0.0:
			var k := exp(-dt * JET_K)
			thrust = thrust * k if thrust > 0.01 else 0.0
			jet_retro = jet_retro * k if jet_retro > 0.01 else 0.0
			jet_aft = jet_aft * k if jet_aft > 0.01 else 0.0
			jet_side = jet_side * k if absf(jet_side) > 0.01 else 0.0
			jet_turn = jet_turn * k if absf(jet_turn) > 0.01 else 0.0
			jet_lift = jet_lift * k if absf(jet_lift) > 0.01 else 0.0
			nod = nod * exp(-dt * 2.5) if absf(nod) > 0.0005 else 0.0
			bank = bank * k if not calm and absf(bank) > 0.0005 else 0.0
			drive_cold = false
		elif path_dur > 0.0 and not segs.is_empty():
			_seg_step(dt)
		elif path_dur > 0.0:
			path_t = minf(path_t + dt / (path_dur * speed_k), 1.0)
			var p := path_t
			var e := p * p * (3.0 - 2.0 * p) * 0.6 + p * 0.4
			var x := path_S * e
			var pos := _pos_at(x)
			pos.y = _key_at(path_alts, x, "y")
			position = pos
			cur_yaw = _key_at(path_yaws, x, "yaw")
			rotation.y = cur_yaw
			thrust = 1.0 if p < 0.3 else 0.3
			if path_t >= 1.0:
				path_dur = 0.0
				thrust = 0.0
		if not squad_kind.is_empty() and hull.patrol_limit > 0.0:
			var progress := gl_p if glide else path_t
			hull.patrol_target = 0.0 if fleeing > 0.0 else (smoothstep(0.72, 1.0, progress) if path_dur > 0.0 else 1.0)
		if fleeing > 0.0:
			fleeing += dt
			position += Vector3(cos(-rotation.y), 0, sin(-rotation.y)) * dt * 60.0 * fleeing
			if fleeing > 1.5:
				visible = false
			if not puffs.is_empty():
				_puffs_step(dt)
			return
		var prior_bob_time := _bob_time
		_bob_time = float(fx_clock.now) if is_instance_valid(fx_clock) else _bob_time + dt
		var fx_dt := maxf(_bob_time - prior_bob_time, 0.0)
		if not squad_kind.is_empty() and (is_instance_valid(guard_carrier) or _guard_mix > 0.0):
			_step_guard_orbit(fx_dt)
		if not idle_sway and not campaign_map and not dead and visible and path_dur <= 0.0 and squad_kind.is_empty():
			_idle_time += fx_dt
			if _idle_time >= lerpf(8.0, 15.0, bob_seed * 0.1):
				var phase := _bob_time + bob_seed
				_side_puffs(1.0 if sin(phase) > 0.0 else -1.0, 0.16)
				_idle_time = 0.0
		else:
			_idle_time = 0.0
		var tt := _bob_time
		var bob := Vector3.ZERO
		if campaign_map and not calm and _guard_mix <= 0.0:
			bob.y = sin(tt * 0.6 + bob_seed) * 0.25
		var sw := {}
		if idle_sway and squad_kind.is_empty() and not campaign_map:
			var want := 0.0 if calm or dead or path_dur > 0.0 or not visible else 1.0
			_sway_mix = move_toward(_sway_mix, want, fx_dt / (3.0 if want > _sway_mix else 0.5))
			if _sway_mix > 0.0:
				if _sway_level < 0:
					var cls := str(u.get("cls", ""))
					_sway_level = 1 if cls in ALT_BAND.PLANE or cls == "Carrier" else 0
				sw = IDLE_MOTION.sway(fac, tt * 0.72, bob_seed, L, _sway_level == 1)
				var drift: Vector3 = sw["off"]
				bob += Vector3(drift.x, 0.0, drift.z) * _sway_mix * _drift_gain(_sway_level == 1)
				if want > 0.0:
					_old_sway_trims(sw, fx_dt)
			else:
				_sway_last = {}
				_sway_v = Vector3.ZERO
		var trim_floor := minf(ALT_BAND.FLOOR_BAND - band_y, 0.0)
		elev = maxf(lerpf(elev, maxf(elev_target, trim_floor), 1.0 - exp(-dt * 2.2)), trim_floor)
		bob.y += elev
		if not dead:
			if squad_kind.is_empty():
				_ease_rest(dt)
			if squad_kind.is_empty() and not calm and (absf(nod) > 0.0 or absf(bank) > 0.0 or not sw.is_empty()):
				var nb := Basis(Vector3(0, 0, 1), nod) * Basis(Vector3.RIGHT, bank)
				if not sw.is_empty():
					var m := _sway_mix
					nb = Basis(Vector3.UP, float(sw["yaw"]) * m) * Basis(Vector3(0, 0, 1), nod) \
						* Basis(Vector3.RIGHT, bank) * Basis.from_scale(Vector3.ONE * lerpf(1.0, float(sw["scale"]), m))
				var centre := Vector3.UP * (hull_lift + band_y)
				hull.transform = _rest_xf() * Transform3D(nb * hull_basis, centre + nb * (hull_base - centre) + bob)
			elif squad_kind.is_empty():
				hull.transform = _rest_xf() * Transform3D(hull_basis, hull_base + bob + _guard_local_offset)
			else:
				hull.position = hull_base + bob + _guard_local_offset
			_sync_rest_followers()
		if not puffs.is_empty():
			_puffs_step(dt)
		if glide and path_dur > 0.0 and squad_kind.is_empty():
			_emit_glide_jets()
		if not campaign_map:
			set_fallback_drive(thrust)
		if drop != null:
			_drop_step(dt)
		if ring.visible:
			ring.rotation.y = 0.0 if foot_shift.x > 0.0 else -rotation.y


class OldWing extends WING:
	func _old_attitude(i: int, pos: Vector3) -> Quaternion:
		var enter := (pos - _patrol_position(i, clock - TURN_SAMPLE)).normalized()
		var leave := (_patrol_position(i, clock + TURN_SAMPLE) - pos).normalized()
		var bow := (enter + leave).normalized()
		var side := bow.cross(Vector3.UP).normalized()
		var bank := clampf(-enter.cross(leave).y * 4.5, -0.68, 0.68)
		var roll := TAU * _roll_progress(i, clock) * (1.0 if i % 2 == 0 else -1.0)
		return (Basis(bow, side.cross(bow), side) * Basis(Vector3.RIGHT, bank + roll)).get_rotation_quaternion()


	func step(dt: float) -> void:
		clock += dt
		sample_t += dt
		var pose_dt := minf(dt, 1.0 / 30.0)
		var sample := sample_t >= 1.0 / 30.0
		if sample: sample_t = 0.0
		trail_mat.set_shader_parameter("clock_now", clock)
		var gain := 0.0
		if active and _patrol_span > 0.0:
			_patrol_blend = maxf(patrol_target, _patrol_blend - 2.0 * dt)
			gain = smoothstep(0.0, 1.0, _patrol_blend)
		for i in craft.size():
			var n: Node3D = craft[i]
			if active:
				var t := clock * (1.8 if faction == "chorus" else 1.25) + phase + i * 1.73
				var sway := SPORE_SWAY if faction == "chorus" else WEAVE.z
				var pos: Vector3 = rests[i] + length * Vector3(sin(t * 0.77) * WEAVE.x, sin(t * 1.19) * WEAVE.y, sin(t) * sway)
				var bank := Vector3(-cos(t) * (SPORE_BANK if faction == "chorus" else BANK.x), -cos(t) * BANK.y, cos(t * 1.19) * BANK.z)
				var facing := Basis.from_euler(bank)
				var attitude := facing.get_rotation_quaternion() if _patrol_span > 0.0 else Quaternion.IDENTITY
				if gain > 0.0:
					var parked := _patrol_position(i, clock)
					pos = pos.lerp(parked, gain)
					attitude = attitude.slerp(_old_attitude(i, parked), gain)
					if pose_dt > 0.0:
						var last := _attitudes[i]
						var weight := 1.0 - exp(-24.0 * pose_dt)
						if gain < 1.0:
							var turn := 2.0 * acos(clampf(absf(last.dot(attitude)), 0.0, 1.0))
							weight = minf(weight, 12.0 * pose_dt / maxf(turn, 0.001))
						attitude = last.slerp(attitude, weight).normalized()
					facing = Basis(attitude)
				if _patrol_span > 0.0:
					if i == _attitudes.size(): _attitudes.append(attitude)
					else: _attitudes[i] = attitude
				var size := length * ((0.83 if i % 2 else 1.0) * (1.0 + BREATH * sin(t * 2.0)) if faction == "chorus" else 1.0)
				n.transform = Transform3D(facing.scaled(Vector3.ONE * size), pos)
			var tr: Dictionary = trails[i]
			var hist: Array = tr.hist
			var stern := n.to_global(_stern) if n.is_inside_tree() else Vector3.ZERO
			var changed := false
			if not hist.is_empty() and stern.distance_to(hist[0][0]) > length * 8.0:
				hist.clear()
				changed = true
			if active and sample:
				hist.push_front([stern, clock, -n.global_basis.x.normalized()])
				changed = true
			while not hist.is_empty() and (sample or not active) and (clock - float(hist[-1][1]) > trail_life or hist.size() > 20):
				hist.pop_back()
				changed = true
			var mat: ShaderMaterial = tr.get("mat") as ShaderMaterial
			if mat != null:
				mat.set_shader_parameter("clock_now", clock)
				mat.set_shader_parameter("head_world", stern)
				if not hist.is_empty():
					mat.set_shader_parameter("newest_birth", float(hist[0][1]))
					mat.set_shader_parameter("anchor_ready", 1.0)
				else:
					mat.set_shader_parameter("anchor_ready", 0.0)
			if changed or not tr.get("built", false):
				_draw_trail(tr)


	func _draw_trail(tr: Dictionary) -> void:
		tr["built"] = true
		if not tr.node.mesh is ImmediateMesh:
			tr.node.mesh = ImmediateMesh.new()
		var mesh: ImmediateMesh = tr.node.mesh
		mesh.clear_surfaces()
		var hist: Array = tr.hist
		if hist.size() < 2: return
		var col: Color = LOOK.of(faction).engine
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for j in hist.size():
			var p: Vector3 = hist[j][0]
			var back: Vector3 = hist[j][2]
			var born := float(hist[j][1])
			mesh.surface_set_color(Color(col.r, col.g, col.b, 1.0))
			mesh.surface_set_normal(back)
			mesh.surface_set_uv(Vector2(0, 0))
			mesh.surface_set_uv2(Vector2(born, 0))
			mesh.surface_add_vertex(p)
			mesh.surface_set_color(Color(col.r, col.g, col.b, 1.0))
			mesh.surface_set_normal(back)
			mesh.surface_set_uv(Vector2(0, 1))
			mesh.surface_set_uv2(Vector2(born, 0))
			mesh.surface_add_vertex(p)
		mesh.surface_end()


func _init() -> void:
	GUARD.arm(self, "perf_4312_check", 200.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _run() -> void:
	var clock := Clock.new()
	root.add_child(clock)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 140, 90)
	cam.current = true
	_batch_rule()
	_wings()
	_wing_cost()
	_ships(clock)
	_ship_cost(clock)
	var before: float = ship_us[0] * 20.0 + wing_us[0]
	var after: float = ship_us[1] * 20.0 + wing_us[1]
	print("ship.idle, 20 warships and 4 wings: before %.3f ms, after %.3f ms a frame" % [before / 1000.0, after / 1000.0])
	_check(after < before * 0.67, "ship.idle costs at least a third less than before (%.0f%%)" % (100.0 * after / before))
	print("perf_4312_check: %s" % ("all good" if fails == 0 else "%d FAILED" % fails))
	quit(1 if fails else 0)


func _batch_rule() -> void:
	var quick := []
	var b := STAGE_IN.WARM_BATCH
	for i in 5:
		b = STAGE_IN.next_warm_batch(b, 6.0)
		quick.append(b)
	_check(quick == [4, 8, 16, 16, 16], "quick frames double the batch up to 16 %s" % str(quick))
	_check(STAGE_IN.next_warm_batch(8, 60.0) == 8, "a frame inside the budget holds it")
	_check(STAGE_IN.next_warm_batch(16, 120.0) == 8 and STAGE_IN.next_warm_batch(2, 120.0) == 2, "an over-budget frame halves it, never under two")
	_check(STAGE_IN.next_warm_batch(16, 400.0) == 2, "a compile stall goes straight back to two")
	# 466 meshes is the 24-ship battle's reveal. Its loop waits on every mesh whose number the batch divides.
	for cost in [6.0, 17.0, 300.0]:
		var frames := 0
		var most := 0
		var since := 0
		b = STAGE_IN.WARM_BATCH
		for i in 466:
			since += 1
			if (i + 1) % b == 0:
				frames += 1
				most = maxi(most, since)
				since = 0
				b = STAGE_IN.next_warm_batch(b, cost)
		_check(most <= STAGE_IN.MAX_STEP and frames <= (40 if cost < 40.0 else 233), "466 meshes at %.0f ms a frame: %d frames, at most %d a frame (233 before)" % [cost, frames, most])


func _wing(script: GDScript, fac: String, kind: String, count: int, seed_value: float) -> Node3D:
	var w: Node3D = script.new()
	w.patrol_limit = HT.wing_reach()
	w.patrol_target = 1.0
	w.max_span = HT.wing_span()
	root.add_child(w)
	w.setup(fac, kind, 3.0, count, seed_value)
	return w


func _wings() -> void:
	var worst_p := 0.0
	var worst_a := 0.0
	var worst_head := 0.0
	var bad := 0
	var surfaces := 0
	for row in [["sunward", "bomber", 4], ["meridian", "fighter", 3], ["chorus", "fighter", 6], ["eclipse", "bomber", 5]]:
		var ws := [_wing(OldWing, row[0], row[1], row[2], 1.7), _wing(WING, row[0], row[1], row[2], 1.7)]
		for f in 1600:
			var dt := 0.01 if f % 97 else 0.09
			for w in ws:
				match f:
					600: w.patrol_target = 0.0
					900: w.patrol_target = 1.0
					1100: w.clock += 40.0
					1300: w.position = Vector3(80, 0, 10)
					1500: w.active = false
				if f < 1300:
					w.position = Vector3(sin(f * 0.004) * 6.0, 0, cos(f * 0.004) * 6.0)
				w.step(dt)
			for i in ws[0].craft.size():
				var a: Transform3D = ws[0].craft[i].global_transform
				var b: Transform3D = ws[1].craft[i].global_transform
				worst_p = maxf(worst_p, a.origin.distance_to(b.origin))
				var oa := a.basis.orthonormalized()
				var ob := b.basis.orthonormalized()
				worst_a = maxf(worst_a, maxf(oa.x.distance_to(ob.x), maxf(oa.y.distance_to(ob.y), oa.z.distance_to(ob.z))))
				var ta: Dictionary = ws[0].trails[i]
				var tb: Dictionary = ws[1].trails[i]
				if ta.hist.size() != tb.hist.size() or ta.node.mesh.get_surface_count() != tb.node.mesh.get_surface_count():
					bad += 1
					continue
				for key in [&"clock_now", &"newest_birth", &"anchor_ready"]:
					if ta.mat.get_shader_parameter(key) != tb.mat.get_shader_parameter(key):
						bad += 1
				worst_head = maxf(worst_head, (ta.mat.get_shader_parameter(&"head_world") as Vector3).distance_to(tb.mat.get_shader_parameter(&"head_world")))
				if f % 50 == 0 and tb.node.mesh.get_surface_count() > 0:
					surfaces += 1
					var sa: Dictionary = RenderingServer.mesh_get_surface(ta.node.mesh.get_rid(), 0)
					var sb: Dictionary = RenderingServer.mesh_get_surface(tb.node.mesh.get_rid(), 0)
					if sa.format != sb.format or sa.primitive != sb.primitive or sa.vertex_count != sb.vertex_count or sa.attribute_data != sb.attribute_data:
						bad += 1
		for w in ws:
			w.free()
	_check(worst_p < 0.0001 and worst_a < 0.001 and worst_head < 0.0001,
		"wings fly the same loop: %.7f units, %.6f rad, trail head %.7f units apart at worst" % [worst_p, worst_a, worst_head])
	_check(bad == 0 and surfaces > 100, "the same trail samples and uniforms every frame, the same surface format and attributes on %d ribbons (%d differ)" % [surfaces, bad])


func _wing_cost() -> void:
	var sides := []
	for script in [OldWing, WING]:
		var ws := []
		for i in 4:
			ws.append(_wing(script, ["sunward", "meridian", "chorus", "eclipse"][i], "fighter", 6 if i == 2 else 4, i))
		sides.append(ws)
	var best := [INF, INF]
	for rep in 40:
		for side in 2:
			var t := Time.get_ticks_usec()
			for f in 20:
				for w in sides[side]:
					w.step(0.01)
			best[side] = minf(best[side], (Time.get_ticks_usec() - t) / 20.0)
	wing_us = best
	print("four wings: before %.1f us, after %.1f us a frame" % best)
	for ws in sides:
		for w in ws:
			w.free()


func _ship(script: GDScript, i: int, clock: Node) -> Node3D:
	seed(100 + i)
	var sv: Node3D = script.new()
	root.add_child(sv)
	var row: Array = ROWS[i % ROWS.size()]
	sv.setup({"id": "s%d" % i, "fac": row[0], "cls": row[1], "facing": 0, "two_hex": row[1] == "Dreadnought"}, Vector3(i * 14.0 - 80.0, 0, 0))
	sv.bob_seed = i * 0.83
	sv.fx_clock = clock
	sv.fx_engines = i % 3 != 0
	sv.set_process(false)
	sv.set_rest(0.1 * i, Vector3(0.4, 0, 0.2), 0.96)
	sv.set_selected(i == 2)
	return sv


func _act(sv: Node3D, i: int, f: int) -> void:
	if f == 500 + i * 7: sv.set_rest(-0.2, Vector3(-0.3, 0, 0.5), 0.9)
	if f == 640 + i * 5: sv.play_glide([{"kind": "move", "p": Vector3(40.0, 0.0, 0.0), "w": 1.0}], 0.6, {"cap": 3.0})
	match f:
		1500: sv.nod = 0.06; sv.bank = 0.05
		1580: sv.elev_target = 1.5
		1640: sv.elev_target = 0.0; sv.set_band(3.0 if i % 2 else 0.0)
		1700: sv.set_hot(true)
		1780: sv.set_hot(false)
		1860: sv.calm = true
		1940: sv.calm = false
		2020: sv.die(i % 2 == 0)
		2100: sv.revive()
		2220: sv.fx_engines = not sv.fx_engines


func _pose(sv: Node3D) -> Array:
	var out := [sv.hull.transform, sv.transform, sv.visual_position(), sv._sway_mix, sv.trim_jets, sv.trim_asked, sv.puffs.size(), sv.elev,
		sv.nod, sv.bank, sv.thrust, sv.drop_hot, sv.drop != null and sv.drop.visible]
	if sv.drop != null and sv.drop.visible:
		out.append(sv.drop.transform)
	for glow: Node3D in sv.engines + sv.nozzle_glows:
		out.append([glow.visible, glow.modulate, glow.pixel_size, glow.global_transform] if glow.visible else false)
	return out


func _ships(clock: Node) -> void:
	var pairs := []
	for i in ROWS.size():
		pairs.append([_ship(OldShip, i, clock), _ship(SHIP_VIEW, i, clock)])
	var bad := {}
	var trims := 0
	for f in FRAMES:
		clock.tick(0.01 if f % 211 else 0.07)
		for i in pairs.size():
			var poses := []
			for sv in pairs[i]:
				_act(sv, i, f)
				seed(f * 31 + i)
				sv._process(clock.dt)
				poses.append(_pose(sv))
			if poses[0] != poses[1] and not bad.has(i):
				bad[i] = "%s %s at frame %d" % [ROWS[i][0], ROWS[i][1], f]
	for pair in pairs:
		trims += pair[1].trim_asked
		for sv in pair:
			sv.free()
	_check(bad.is_empty(), "%d hulls match bit for bit over %d frames, %d trims asked %s" % [pairs.size(), FRAMES, trims, str(bad.values())])
	_check(trims > 0, "the sway still asks for its trim jets")


func _ship_cost(clock: Node) -> void:
	var sides := [[], []]
	for i in ROWS.size():
		for side in 2:
			var sv := _ship([OldShip, SHIP_VIEW][side], i, clock)
			sv.fx_engines = true
			sides[side].append(sv)
	for f in 600:
		clock.tick(0.01)
		for side in sides:
			for sv in side:
				sv._process(0.01)
	var best := [INF, INF]
	for rep in 50:
		for side in 2:
			var spent := 0
			for f in 10:
				clock.tick(0.01)
				var t := Time.get_ticks_usec()
				for sv in sides[side]:
					sv._process(0.01)
				spent += Time.get_ticks_usec() - t
			best[side] = minf(best[side], spent / 10.0 / ROWS.size())
	ship_us = best
	print("one warship at rest: before %.2f us, after %.2f us a frame" % best)
	for side in sides:
		for sv in side:
			sv.free()
