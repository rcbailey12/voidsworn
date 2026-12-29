extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1685 (R411 Priority 3), redone in issue 3157 (R474): the faction idle motions (fx/fx_idle.gd, hooked in fx_ship.gd
# for the running lights and render/ship_view.gd for the station-keeping sway), view only, on box stand-ins.
# 0. sway: six different characters, smooth (no jump frame to frame), a capital sways less and slower than a frigate,
#    and the drift stays a small share of the hull
# 1. on by default (Ryan Dec 7 2026); VS_IDLE_MOTION=0 forces off and builds no nodes or sprites
# 2. on: each of the six factions builds its own running lights (six distinct names) as one batch of kind 18 sprites under
#    the ship's damage root, on the ship's extremities (plating found by rays), spread over the hull, in the faction's
#    colours (Eclipse all violet, R372), with no sprite on a squadron
# 3. comfort (RULEBOOK 6.2): every sprite under the flash counter's brightness line, none under 0.5 s, at most 2 starts a
#    second per ship (the worst second, not the average rate; issue 2025), no counted flash spent over ten effect seconds of a 20-ship fleet, and the fleet's lit area (every
#    sprite at the pixel floor, all at once, at camera 170) under the counter's area limit
# 4. Reduce flashing rebuilds softer (longer, dimmer, same size); Reduce motion leaves the Directorate its mast lamp; both back again
#    without leaking a node
# 5. a dead ship's motion is hidden, a revived one's is back, a removed ship's node is freed
# 6. ships pulse out of step; the per-ship step costs next to nothing
# 8. (run 6, Neon idle r5 item 2) a station-keeping trim on a hull with only the contract's forward hp_rcs pair finds that
#    side's authored nozzle for its aft aim too (fx_hull.jet any_end), where an ordinary move's jet keeps to its own end
# 7. (run 6, Neon idle r5 item 1) each faction capital's exported lamp surfaces count as lamps: the material names and marks
#    the kits export (read from cloud bakes of H10_23, V17_37, I16_11, D22_23), so every capital gets lamps > 0 but the
#    Eclipse, which carry none by their kit rule (R233)
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const IDLE := preload("res://fx/fx_idle.gd")
const SV := preload("res://render/ship_view.gd")
const FACS := ["meridian", "sunward", "hullbreakers", "glasswrights", "eclipse", "chorus"]
var failures := 0
var fx
var world: Node3D
var cam: Camera3D
var _calm_script: GDScript


func _init() -> void:
	GUARD.arm(self, "idle_motion_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)
	else:
		print("  ok: ", message)


func _box(size: Vector3, sub: int) -> ArrayMesh:
	var bm := BoxMesh.new()
	bm.size = size
	bm.subdivide_width = sub
	bm.subdivide_depth = maxi(sub / 3, 1)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	return am


# A cruiser stand-in 24 long, 5 high, 8 wide, with a root that has the Reduce motion field (calm) the way ShipView does.
# `breach`: authored hp_breach_<n> points on the hull (upper deck and flanks), or none (the ray fallback).
func _ship(sid: String, faction: String, pos: Vector3, breach: bool, cls := "Cruiser"):
	var body := Node3D.new()
	body.set_script(_calm_script)
	world.add_child(body)
	body.position = pos
	var hull := MeshInstance3D.new()
	hull.name = "hull"
	hull.mesh = _box(Vector3(24, 5, 8), 17)
	body.add_child(hull)
	if breach:
		var spots := [[Vector3(8, 2.5, 1.5), Basis.IDENTITY], [Vector3(0, 2.5, -2), Basis.IDENTITY], [Vector3(-8, 2.5, 2), Basis.IDENTITY],
			[Vector3(4, 0.5, 4.0), Basis(Vector3.RIGHT, PI / 2.0)], [Vector3(-4, 0.5, -4.0), Basis(Vector3.RIGHT, -PI / 2.0)]]
		for i in spots.size():
			var hp := Node3D.new()
			hp.name = "hp_breach_%d" % i
			hp.transform = Transform3D(spots[i][1], spots[i][0])
			body.add_child(hp)
	add_lamps(body)
	fx.add_ship(sid, body, {"faction": faction, "cls": cls, "size": 0.8, "meshes": [hull], "shielded": false})
	fx._later.clear()
	return fx.ship(sid)


func _idle_nodes(s) -> int:
	var n := 0
	for c in s._dmg_root.get_children():
		if String(c.name).begins_with("fx_idle") and not c.is_queued_for_deletion():
			n += 1
	return n


func settle(secs: float) -> void:
	for i in int(secs / 0.05):
		fx.step(0.05)


func _col_ok(faction: String, c: Color) -> bool:
	match faction:
		"eclipse": return c.b >= c.r and c.r > c.g and c.b > 0.9 * maxf(c.r, c.g)   # violet, never green or gold (R372)
		"meridian": return c.b > c.r and c.b >= c.g              # steel blue
		"sunward", "hullbreakers": return c.r > c.g and c.g > c.b   # ember, red
		"chorus": return c.g > c.b and c.g >= c.r * 0.9          # bile green-yellow
		"glasswrights": return c.r > 0.5 and c.g > 0.5 and c.b > 0.5    # pale, stored light
	return false


# Issue 2025 (Artoo 7125579753): the comfort figure is the worst case of starts inside any one-second window, not the average rate.
func _worst_window_checks() -> void:
	var row := func(t: float, period: float) -> Dictionary: return {"t": t, "period": period, "life": 1.0, "i": 1.0}
	# four sprites on a 4 s period start inside 0.3 s: the average is 1 a second, the worst second holds all four
	var bunched: Array = [row.call(0.0, 4.0), row.call(0.1, 4.0), row.call(0.2, 4.0), row.call(0.3, 4.0)]
	check(is_equal_approx(IDLE.stats(bunched)["starts_per_s"], 4.0), "four sprites starting within 0.3 s count as 4 starts in a second, not the 1.0 average")
	check(IDLE.stats(bunched)["starts_per_s"] > IDLE.MAX_STARTS_PER_S, "that bunched ship fails the comfort limit of %.1f" % IDLE.MAX_STARTS_PER_S)
	# the same four, one second apart, never share a window
	var spread: Array = [row.call(0.0, 4.0), row.call(1.0, 4.0), row.call(2.0, 4.0), row.call(3.0, 4.0)]
	check(is_equal_approx(IDLE.stats(spread)["starts_per_s"], 1.0), "four sprites starting a second apart count as 1 start in a second")
	# a window opens on a start and is half open: a start exactly one second later is outside it
	var edge: Array = [row.call(0.0, 4.0), row.call(1.0, 4.0), row.call(1.5, 4.0)]
	check(is_equal_approx(IDLE.stats(edge)["starts_per_s"], 2.0), "starts at 0, 1 and 1.5 s hold at most 2 in any second")
	# a window that wraps past the end of the period still counts the start from the next loop
	var wrap: Array = [row.call(0.1, 4.0), row.call(3.8, 4.0), row.call(3.9, 4.0)]
	check(is_equal_approx(IDLE.stats(wrap)["starts_per_s"], 3.0), "starts at 3.8, 3.9 and 0.1 s of the next loop share one second")
	# a period under a second starts more than once in a window by itself
	check(is_equal_approx(IDLE.stats([row.call(0.0, 0.4)])["starts_per_s"], 3.0), "one sprite on a 0.4 s period starts 3 times in a second")
	check(IDLE.stats([])["starts_per_s"] == 0.0, "no sprites, no starts")


# Issue 3157: the station-keeping sway (fx_idle.sway), which render/ship_view.gd lays over the rest pose.
func _sway_checks() -> void:
	var chars := {}
	for faction in FACS:
		var big_roll := 0.0
		var small_roll := 0.0
		var small_drift := 0.0
		var jump := 0.0
		var prev: Dictionary = IDLE.sway(faction, 0.0, 3.3, 7.0)
		var sig := ""
		for k in 3600:
			var t := float(k) / 60.0
			var a: Dictionary = IDLE.sway(faction, t, 3.3, 7.0)
			var b: Dictionary = IDLE.sway(faction, t, 3.3, 30.0)
			small_roll = maxf(small_roll, absf(float(a["roll"])))
			big_roll = maxf(big_roll, absf(float(b["roll"])))
			small_drift = maxf(small_drift, (a["off"] as Vector3).length())
			jump = maxf(jump, ((a["off"] as Vector3) - (prev["off"] as Vector3)).length() + absf(float(a["roll"]) - float(prev["roll"])))
			if k % 600 == 0:
				sig += "%.3f," % float(a["roll"])
			prev = a
		chars[sig] = true
		check(small_roll > deg_to_rad(0.5) and big_roll < small_roll, "%s: a capital rolls less than a frigate (%.2f vs %.2f deg)" % [faction, rad_to_deg(big_roll), rad_to_deg(small_roll)])
		check(small_drift > 0.1 and small_drift < 7.0 * 0.1, "%s: the drift is visible and stays under a tenth of the hull (%.2f of 7)" % [faction, small_drift])
		check(jump < 0.02, "%s: smooth, no jump between frames (%.4f)" % [faction, jump])
	check(chars.size() == 6, "six factions, six different sways")
	var a0: Dictionary = IDLE.sway("meridian", 5.0, 1.0, 12.0)
	var a1: Dictionary = IDLE.sway("meridian", 5.0, 6.0, 12.0)
	check(not is_equal_approx(float(a0["roll"]), float(a1["roll"])), "two ships of one faction sway out of step")
	var level_roll := 0.0
	for k in 600:
		level_roll = maxf(level_roll, absf(float(IDLE.sway("glasswrights", float(k) * 0.1, 3.3, 30.0, true)["roll"])))
	check(level_roll == 0.0, "a capital class never rolls at rest (RULEBOOK 7.5)")
	# Artoo 7475601418: every corner of the swayed box stays inside the rest box grown by IDLE.reach, on every axis
	var half := Vector3(10.0, 2.5, 4.0)
	var worst := ""
	for faction in FACS:
		for level in [false, true]:
			for length in [7.0, 20.0, 34.0]:
				var rch := IDLE.reach(faction, length, level, half)
				var lim := half + rch + Vector3.ONE * 1e-4
				for k in 2400:
					var sw: Dictionary = IDLE.sway(faction, float(k) * 0.05, 3.3, length, level)
					var b := (Basis(Vector3.UP, float(sw["yaw"])) * Basis(Vector3(0, 0, 1), float(sw["pitch"]))
						* Basis(Vector3.RIGHT, float(sw["roll"]))).scaled(Vector3.ONE * float(sw["scale"]))
					for cx in [-1.0, 1.0]:
						for cy in [-1.0, 1.0]:
							for cz in [-1.0, 1.0]:
								var p: Vector3 = b * Vector3(cx * half.x, cy * half.y, cz * half.z) + (sw["off"] as Vector3)
								if absf(p.x) > lim.x or absf(p.y) > lim.y or absf(p.z) > lim.z:
									worst = "%s L%.0f level=%s t=%.2f corner %s past %s" % [faction, length, str(level), float(k) * 0.05, str(p), str(lim)]
	check(worst == "", "every swayed corner stays inside the rest box plus IDLE.reach on all three axes%s" % ("" if worst == "" else ": " + worst))
	check(is_equal_approx(float(IDLE.sway("sunward", 3.0, 1.0, 12.0)["scale"]), 1.0) and IDLE.SWAY["chorus"]["breath"] > 0.0,
		"only the Chorus breathes (a living hull)")


func _run() -> void:
	_worst_window_checks()
	_sway_checks()
	_authored_lamp_shader_checks()
	_lamp_material_checks()
	_board_lamp_seat_checks()
	_trim_nozzle_checks()
	_sunward_3140_interaction_checks()
	world = Node3D.new()
	root.add_child(world)
	_calm_script = GDScript.new()
	_calm_script.source_code = "extends Node3D\nvar calm := false\n"
	_calm_script.reload()
	cam = Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.current = true
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0})
	fx.reduce_flashing = false
	settle(1.0)

	# 1. Project default on, explicit override off.
	OS.unset_environment("VS_IDLE_MOTION")
	check(ProjectSettings.get_setting("rendering/effects/idle_motion", false) == true and IDLE.enabled(),
		"the project enables idle motion with no environment override")
	OS.set_environment("VS_IDLE_MOTION", "0")
	check(not IDLE.enabled(), "VS_IDLE_MOTION=0 overrides the project default")
	var off_nodes := 0
	for faction in FACS:
		var s = _ship("off_" + faction, faction, Vector3(0, 0, 0), true)
		settle(0.5)
		off_nodes += s._dmg_root.get_child_count()
		check(not s.idle_on and s._idle.is_empty() and _idle_nodes(s) == 0, "%s: forced off, nothing built" % faction)
		fx.remove_ship("off_" + faction)
	OS.set_environment("VS_IDLE_MOTION", "true")
	check(IDLE.enabled(), "VS_IDLE_MOTION=true is on")
	OS.set_environment("VS_IDLE_MOTION", "1")
	check(IDLE.enabled(), "VS_IDLE_MOTION=1 is on")

	# 2. on, each faction
	var names := {}
	var ships := {}
	var x := 0.0
	for faction in FACS:
		for authored in [true, false]:
			var sid := "on_%s_%s" % [faction, "hp" if authored else "ray"]
			var s = _ship(sid, faction, Vector3(x, 0, 0), authored)
			x += 40.0
			settle(0.3)
			var m: Dictionary = IDLE.motion_of(faction)
			check(s.idle_on and not s._idle.is_empty() and _idle_nodes(s) == 1,
				"%s (%s): the motion is built, one holder" % [faction, "authored points" if authored else "plating rays"])
			if s._idle.is_empty():
				continue
			names[s._idle["motion"]] = true
			ships[sid] = s
			var rows: Array = s._idle["rows"]
			check(rows.size() >= 1 and rows.size() <= IDLE.MAX_SPRITES, "%s: %d sprites (1 to %d)" % [faction, rows.size(), IDLE.MAX_SPRITES])
			var mi := (s._idle["node"] as Node3D).get_child(0) as MeshInstance3D
			check(mi != null and mi.mesh.get_surface_count() == 1 and mi.get_parent().get_parent() == s._dmg_root,
				"%s: one mesh in one draw call, under the damage root" % faction)
			var imat := s._idle["mat"] as ShaderMaterial
			var atlases_ok := imat != null
			for uname in ["lamp_atlas", "lamp_thick", "heat_atlas", "ring_atlas"]:
				var tex = imat.get_shader_parameter(uname) if imat != null else null
				atlases_ok = atlases_ok and (tex is Texture2D) and String((tex as Texture2D).resource_path).begins_with("res://fx/atlases/")
			check(atlases_ok, "%s: IDLE_MOTION material binds authored Cycles Texture2D atlases (RULEBOOK 6.9a)" % faction)
			var colours := true
			var on_ship := true
			var kinds := true
			var hbox: AABB = s.hull.box.grow(s.hull.L * 0.12)
			for r in rows:
				colours = colours and _col_ok(faction, r["col"])
				on_ship = on_ship and hbox.has_point(r["p"])
				kinds = kinds and int(r["kind"]) == IDLE.KIND
			check(colours, "%s: the glow colours are the faction's own%s" % [faction, " (all violet, R372)" if faction == "eclipse" else ""])
			check(on_ship, "%s: every sprite sits on the ship, not in empty space" % faction)
			check(kinds, "%s: every sprite is the soft kind (18)" % faction)
			# issue 3157: the lamps mark the hull's shape, so they spread over it (along the keel or across the beam)
			var lo := Vector3.INF
			var hi := -Vector3.INF
			for r in rows:
				lo = lo.min(r["p"])
				hi = hi.max(r["p"])
			check(rows.size() == IDLE.lights_of(IDLE.motion_of(faction), IDLE.lamp_count(s.hull)).size(), "%s: every listed light found a lamp fixture (%d)" % [faction, rows.size()])
			check(hi.x - lo.x >= s.hull.L * 0.3 or hi.z - lo.z >= s.hull.W * 0.8,
				"%s: the lamps spread over the hull (%.1f along, %.1f across)" % [faction, hi.x - lo.x, hi.z - lo.z])
			# 3. comfort
			var st := IDLE.stats(rows)
			check(st["max_i"] < FX.FLASH_I and st["max_i"] <= IDLE.MAX_I, "%s: brightest %.2f, under the counter's line %.1f" % [faction, st["max_i"], FX.FLASH_I])
			check(st["min_life"] >= IDLE.MIN_LIFE, "%s: shortest pulse %.2f s (at least %.2f)" % [faction, st["min_life"], IDLE.MIN_LIFE])
			check(st["starts_per_s"] <= IDLE.MAX_STARTS_PER_S, "%s: %.2f pulse starts a second (at most %.1f)" % [faction, st["starts_per_s"], IDLE.MAX_STARTS_PER_S])
	check(names.size() == 6, "six factions, six different motions (%s)" % ", ".join(names.keys()))
	var sq = _ship("on_squad", "meridian", Vector3(x, 0, 80), true, "Squadron")
	settle(0.2)
	check(sq.squadron and sq._idle.is_empty() and _idle_nodes(sq) == 0, "a strike craft wing has no idle motion")

	# issue 3157 (Neon r3): a hull with no lamp fixtures gets no running lights (nothing on bare armour)
	var bb := Node3D.new()
	bb.set_script(_calm_script)
	world.add_child(bb)
	bb.position = Vector3(0, 0, 300)
	var bm := MeshInstance3D.new()
	bm.mesh = _box(Vector3(24, 5, 8), 17)
	bb.add_child(bm)
	fx.add_ship("bare", bb, {"faction": "sunward", "cls": "Cruiser", "size": 0.8, "meshes": [bm], "shielded": false})
	fx._later.clear()
	settle(0.2)
	check(fx.ship("bare")._idle.is_empty(), "a hull with no lamp fixtures shows no running lights")
	fx.remove_ship("bare")

	# phase: the same faction's ships do not pulse together
	var offs := {}
	for i in 8:
		var s = _ship("ph_%d" % i, "chorus", Vector3(i * 30.0, 0, -120), true)
		offs[snappedf(float(s._idle["rows"][0]["t"]), 0.01)] = true
	check(offs.size() >= 5, "eight Chorus ships start at %d different phases" % offs.size())

	# 4. Reduce flashing and Reduce motion
	var h = ships["on_meridian_hp"]
	var base_rows: Array = (h._idle["rows"] as Array).duplicate(true)
	check(base_rows.size() == 3, "Hegemony: a cruiser breathes on three lamps")
	fx.reduce_flashing = true
	fx.step(0.05)
	var soft_rows: Array = h._idle["rows"]
	check(soft_rows.size() == base_rows.size() and soft_rows[0]["life"] > base_rows[0]["life"] * 1.4 and soft_rows[0]["i"] < base_rows[0]["i"] * 0.7
		and is_equal_approx(soft_rows[0]["s1"], base_rows[0]["s1"]), "Reduce flashing: longer, dimmer, same size")
	check(float(soft_rows[0]["period"]) > float(base_rows[0]["period"]) * 1.1 and IDLE.stats(soft_rows)["starts_per_s"] <= IDLE.stats(base_rows)["starts_per_s"],
		"Reduce flashing: each lamp pulses less often, and no second holds more starts")
	check(_idle_nodes(h) == 1, "Reduce flashing: one holder after the rebuild")
	for faction in FACS:
		var sr: Array = ships["on_%s_hp" % faction]._idle["rows"]
		var stt := IDLE.stats(sr)
		check(stt["min_life"] >= IDLE.MIN_LIFE and stt["max_i"] < FX.FLASH_I and stt["starts_per_s"] <= IDLE.MAX_STARTS_PER_S,
			"%s: Reduce flashing keeps every comfort limit" % faction)
	fx.reduce_flashing = false
	fx.step(0.05)
	check((h._idle["rows"] as Array)[0]["life"] == base_rows[0]["life"] and _idle_nodes(h) == 1, "Reduce flashing off: back to the normal motion, one holder")
	h.root.calm = true
	fx.step(0.05)
	check((h._idle["rows"] as Array).size() == 1 and _idle_nodes(h) == 1, "Reduce motion: one mast lamp is left")
	h.root.calm = false
	fx.step(0.05)
	check((h._idle["rows"] as Array).size() == 3 and _idle_nodes(h) == 1, "Reduce motion off: all three lamps are back")
	var v = ships["on_sunward_hp"]
	var v_before: int = (v._idle["rows"] as Array).size()
	v.root.calm = true
	fx.step(0.05)
	check((v._idle["rows"] as Array).size() == v_before, "Reduce motion leaves the other factions' lamps alone")
	v.root.calm = false
	fx.step(0.05)

	# 5. death, revive, removal
	var dd = ships["on_eclipse_hp"]
	var node: Node3D = dd._idle["node"]
	check(node.visible, "a live ship shows its motion")
	dd.dead = true
	fx.step(0.05)
	check(not node.visible, "a dead ship's motion is hidden")
	dd.dead = false
	fx.step(0.05)
	check(node.visible, "a revived ship's motion is back")
	var gone_node: Node3D = node
	fx.remove_ship("on_eclipse_hp")
	check(not is_instance_valid(gone_node) or gone_node.is_queued_for_deletion() or not gone_node.is_inside_tree() or dd._dmg_root.is_queued_for_deletion(),
		"removing the ship frees its motion with its damage root")

	# 3 again, as a fleet: twenty ships, ten effect seconds, no counted flash, the lit area under the limit
	for k in ships.keys():
		fx.remove_ship(k)
	for i in 8:
		fx.remove_ship("ph_%d" % i)
	fx.remove_ship("on_squad")
	settle(0.2)
	cam.look_at_from_position(Vector3(0, 140, 100), Vector3.ZERO)
	var fleet: Array = []
	for i in 20:
		var faction: String = FACS[i % FACS.size()]
		var s = _ship("fl_%d" % i, faction, Vector3((i % 5 - 2) * 16.0, 0, (i / 5 - 1.5) * 14.0), i % 2 == 0)
		fleet.append(s)
	var flashes0: int = fx.flash_log.size()
	var counted0: int = fx.flash_log.size()
	settle(10.0)
	check(fx.flash_log.size() == counted0, "20 ships idle for 10 s: no counted flash spent (%d)" % (fx.flash_log.size() - flashes0))
	var worst_starts := 0.0
	var sprites := 0
	var peak := 0.0
	# every 0.1 s of a 12 s window: the area of the sprites more than half lit at that instant, each at the pixel floor
	for k in 120:
		var tt := float(k) * 0.1
		var area := 0.0
		for s in fleet:
			for r in s._idle["rows"]:
				var age := fposmod(tt - float(r["t"]), float(r["period"]))
				if age < float(r["life"]) and sin(PI * age / float(r["life"])) > 0.5:
					var disc: PackedFloat64Array = fx._flash_disc(s.to_world(r["p"]), float(r["s1"]), 10.0)
					if not disc.is_empty():
						area += PI * 0.25 * disc[2] * disc[2]
		peak = maxf(peak, area)
	for s in fleet:
		var st := IDLE.stats(s._idle["rows"])
		worst_starts = maxf(worst_starts, st["starts_per_s"])
		sprites += (s._idle["rows"] as Array).size()
	var limit: float = fx.flash_limit_px2()
	check(sprites > 20 and peak < limit, "the fleet's lit area at its worst instant (sprites over half lit, each at the pixel floor): %.0f px2 of %.0f allowed (%d sprites)" % [peak, limit, sprites])
	check(worst_starts <= IDLE.MAX_STARTS_PER_S, "no ship starts more than %.1f pulses a second (worst %.2f)" % [IDLE.MAX_STARTS_PER_S, worst_starts])

	# 6. cost: the per-ship step is a compare and nothing else
	var t0 := Time.get_ticks_usec()
	for k in 200:
		for s in fleet:
			s._idle_step(fx)
	var per_us := float(Time.get_ticks_usec() - t0) / 4000.0
	check(per_us < 20.0, "the per-ship idle step costs %.2f us" % per_us)
	print("idle_motion_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	OS.unset_environment("VS_IDLE_MOTION")
	quit(1 if failures > 0 else 0)


func _authored_lamp_shader_checks() -> void:
	var code: String = SH.IDLE_MOTION
	var frag_idx := code.find("void fragment()")
	var frag := code.substr(frag_idx) if frag_idx >= 0 else code
	var has_uniforms := true
	for uname in ["lamp_atlas", "lamp_thick", "heat_atlas", "ring_atlas"]:
		has_uniforms = has_uniforms and code.contains("uniform sampler2D " + uname) and frag.contains("idle_tile(" + uname + ",")
	check(has_uniforms, "6.9a: SH.IDLE_MOTION declares and samples authored lamp_atlas, lamp_thick, heat_atlas and ring_atlas")
	check(frag_idx > 0 and not frag.contains("exp(") and not frag.contains("fbm("),
		"6.9a: SH.IDLE_MOTION fragment() has zero analytic exp() or procedural fbm() shape formulas")


# 7. Issue 3157 run 6: each faction capital's lamp surfaces as its export names and marks them (tools/recipe/export7.py keeps
# a kit's own glow materials; the hull's lit trim is p3_glow_hull or <CODE>_glow with extras ps_glow and hull_surface).
const KIT_LAMPS := {
	"meridian": [["H10_23_glow", {"rim_soft": 1, "ps_glow": 1}, false], ["p3_glow_hull", {"rim_soft": 1, "hull_surface": 1, "ps_glow": 1}, true],
		["p3_hwin", {"ps_glow": 1, "rim_soft": 1}, true], ["p3_hlens", {"ps_glow": 1, "rim_soft": 1}, false]],
	"sunward": [["V17_37_glow", {"rim_soft": 1, "ps_glow": 1}, false], ["p3_window", {"ps_glow": 1}, false], ["p3_frost", {"ps_glow": 1}, true]],
	"hullbreakers": [["C16s_23_glow", {"ps_glow": 1}, false], ["p3_light", {"ps_glow": 1}, true], ["p3_lamp", {"ps_glow": 1}, false]],
	"glasswrights": [["ithar_glow_gw_drive", {"ps_glow": 1}, false], ["ithar_glow_gw_beam", {"ps_glow": 1}, false],
		["ithar_glow_gw_light", {"ps_glow": 1}, true], ["ithar_glow_gw_gem_amber", {"ps_glow": 1}, true]],
	"eclipse": [["p3_glow", {"rim_soft": 1, "ps_glow": 1}, false], ["D22_23_glow", {"rim_soft": 1, "hull_surface": 1, "ps_glow": 1}, false]],
	"chorus": [["chorus_light_bile", {"ps_glow": 1}, true], ["chorus_light_membrane", {"ps_glow": 1, "hull_surface": 1}, false]],
}


func _lamp_material_checks() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	for faction in FACS:
		var body := Node3D.new()
		holder.add_child(body)
		var meshes: Array = []
		var x := -10.0
		var want := 0
		for row in KIT_LAMPS[faction]:
			var mat := StandardMaterial3D.new()
			mat.resource_name = str(row[0])
			mat.set_meta("extras", row[1])
			check(IDLE.is_lamp_material(mat, faction) == bool(row[2]), "%s: %s %s a lamp surface" % [faction, row[0], "is" if row[2] else "is not"])
			var mi := MeshInstance3D.new()
			mi.mesh = _box(Vector3(0.5, 0.5, 0.5), 1)
			mi.mesh.surface_set_material(0, mat)
			mi.position = Vector3(x, 0, 0)
			x += 6.0
			body.add_child(mi)
			meshes.append(mi)
			want += 1 if bool(row[2]) else 0
		var got := IDLE.lamp_points(body, meshes, 24.0, faction)
		if faction in IDLE.LAMPLESS:
			check(got.is_empty(), "%s: no running lamps by its kit rule (R233), its corona line is not one" % faction)
			continue
		check(got.size() >= want and want > 0, "%s: the capital's exported lamp surfaces give lamps (%d fixtures)" % [faction, got.size()])
		check(not IDLE.spots(null, IDLE.motion_of(faction), false, got).is_empty(), "%s: its running lights find lamp spots" % faction)
	# a Blender copy name (p3_frost.001) is still the frost lamp; a hull-trim mark counts only for the two trim factions
	var copy := StandardMaterial3D.new()
	copy.resource_name = "p3_frost.001"
	check(IDLE.is_lamp_material(copy, "sunward"), "a Blender copy of a lamp material (p3_frost.001) is a lamp surface")
	var trim := StandardMaterial3D.new()
	trim.resource_name = "p3_glow_hull"
	trim.set_meta("extras", {"ps_glow": 1, "hull_surface": 1})
	check(not IDLE.is_lamp_material(trim, "hullbreakers"), "a lit hull trim is not a lamp for a faction with its own lamps")
	check(not IDLE.is_lamp_material(trim, "eclipse"), "the Eclipse corona line is not a lamp (R233)")
	# two spots never share one fixture split over two cells (run 6: I16_11's bow stone lit as bow and mast)
	var close := [{"p": Vector3(0.48, 0, 0), "n": Vector3.ZERO}, {"p": Vector3(0.47, 0.02, 0), "n": Vector3.ZERO},
		{"p": Vector3(-0.48, 0, 0), "n": Vector3.ZERO}]   # no hull given: shares of a length of 1
	var sp := IDLE.spots(null, IDLE.motion_of("glasswrights"), false, close)
	var apart := true
	for i in sp.size():
		for j in range(i + 1, sp.size()):
			apart = apart and ((sp[i]["p"] as Vector3) - (sp[j]["p"] as Vector3)).length() >= IDLE.SPOT_GAP
	check(apart and sp.size() == 2, "running-light spots stay at least SPOT_GAP apart (%d spots)" % sp.size())
	holder.queue_free()


func _board_lamp_seat_checks() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	var body := Node3D.new()
	holder.add_child(body)
	var mi := MeshInstance3D.new()
	mi.mesh = _box(Vector3(24, 5, 8), 3)
	body.add_child(mi)
	var core_hp := Node3D.new()
	core_hp.name = "hp_core"
	body.add_child(core_hp)
	for row in [
		["hp_board_0", Vector3(0.0, 0.5, -4.0), 0.0],
		["hp_board_1", Vector3(0.0, 0.5, 4.0), PI],
		["hp_rcs_0", Vector3(9.0, 1.0, -4.0), 0.0],
		["hp_rcs_1", Vector3(9.0, 1.0, 4.0), PI],
	]:
		var hp := Node3D.new()
		hp.name = str(row[0])
		hp.position = row[1]
		hp.rotation.y = float(row[2])
		body.add_child(hp)
	var h = preload("res://fx/fx_hull.gd").new()
	h.fx_class = "Cruiser"
	h.analyse(body, [mi], 0)
	var board_pts: Array = h.points.get("board", [])
	check(board_pts.size() == 2, "hp_board_* nodes parse into h.points[\"board\"] (got %d)" % board_pts.size())
	var stern_lamps := [{"p": Vector3(-12.0, 0.0, 0.0), "n": Vector3(-1.0, 0.0, 0.0), "tier": 0}]
	var picked := IDLE.spots(h, IDLE.motion_of("meridian"), false, stern_lamps)
	check(picked.size() == 3
		and (picked[0]["p"] as Vector3).distance_to(Vector3(0.0, 0.5, -4.0)) < 0.01
		and (picked[1]["p"] as Vector3).distance_to(Vector3(0.0, 0.5, 4.0)) < 0.01,
		"IDLE.spots() seats port/stbd on hp_board_* (tier 2) ahead of hp_rcs_* (tier 3)")
	check(IDLE.spots(h, IDLE.motion_of("meridian"), false, []).is_empty(),
		"IDLE.spots() keeps empty lamps (Eclipse / bare hull) dark even with hp_board_* seats")
	holder.free()


func _trim_nozzle_checks() -> void:
	var h = preload("res://fx/fx_hull.gd").new()
	h.L = 24.0
	h.core = Vector3.ZERO
	h.points = {"rcs": [{"p": Vector3(7, 0, -3), "f": Vector3(0, 0, -1), "name": "hp_rcs_0"},
		{"p": Vector3(7, 0, 3), "f": Vector3(0, 0, 1), "name": "hp_rcs_1"}]}
	var aft := Vector3(-8.6, 0.2, -3)   # the aft aim of a side pair venting to port
	var plain: Dictionary = h.jet(aft, Vector3(-8.6, 0, 0), Vector3(0, 0, -1))
	var trim: Dictionary = h.jet(aft, Vector3(-8.6, 0, 0), Vector3(0, 0, -1), Vector3.ZERO, true)
	check(str(plain.get("src", "none")) != "hp", "a move's aft jet keeps to the aft end (no authored nozzle there)")
	check(str(trim.get("src", "")) == "hp" and (trim["p"] as Vector3).z < 0.0, "a trim's aft aim takes the port nozzle at the bow (got %s)" % str(trim.get("p")))
	var wrong: Dictionary = h.jet(aft, Vector3(-8.6, 0, 0), Vector3(0, 0, 1), Vector3.ZERO, true)
	check(str(wrong.get("src", "")) != "hp" or (wrong["p"] as Vector3).z > 0.0, "a trim never vents from a nozzle on the other side")


# Issue 3140 + Issue 3157: parked Sunward nozzle glows stay locked to hp_eng* while idle_motion=true sways the hull
# (translation + pitch/roll/yaw), and station-keeping trims on a 2-bow-only modeled RCS export emit strictly from the
# exact modeled twin mouths aligned with mouth_dir with zero fallback or bare-plating rays.
func _sunward_3140_interaction_checks() -> void:
	OS.unset_environment("VS_IDLE_MOTION")
	const FIX_PATH := "res://fx/test/fixtures/idle_3157_sunward_3140.tscn"
	var m_root := Node3D.new()
	m_root.name = "V16_37_Idle3140"
	var mi := MeshInstance3D.new()
	mi.mesh = _box(Vector3(1.0, 0.25, 0.35), 23)
	m_root.add_child(mi)
	mi.owner = m_root
	var core := Node3D.new()
	core.name = "hp_core"
	m_root.add_child(core)
	core.owner = m_root
	for ei in 2:
		var eng := Node3D.new()
		eng.name = "hp_eng_%d" % ei
		eng.position = Vector3(-0.5, 0.0, -0.08 if ei == 0 else 0.08)
		eng.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		eng.set_meta("extras", {"kind": "engine", "radius": 0.055, "shape": "circle", "recess": 0.026, "inner_r": 0.0275})
		m_root.add_child(eng)
		eng.owner = m_root
	var v16_out: float = 0.20 * 1.02 / 14.5
	var v16_sep: float = 0.20 * 0.375 / 14.5
	for rs in [
		["hp_rcs_0", Vector3(0.32, 0.02, -0.175), "P", [[-v16_out, -v16_sep, 0.0], [-v16_out, v16_sep, 0.0]], [-1.0, 0.0, 0.0]],
		["hp_rcs_1", Vector3(0.32, 0.02, 0.175), "S", [[v16_out, -v16_sep, 0.0], [v16_out, v16_sep, 0.0]], [1.0, 0.0, 0.0]],
	]:
		var rcs_hp := Node3D.new()
		rcs_hp.name = str(rs[0])
		rcs_hp.position = rs[1]
		rcs_hp.rotation_degrees = Vector3(0.0, -90.0, 0.0)
		rcs_hp.set_meta("extras", {"kind": "rcs", "side": str(rs[2]), "mouths": rs[3], "mouth_dir": rs[4], "radius": 0.20 * 0.25 / 14.5})
		m_root.add_child(rcs_hp)
		rcs_hp.owner = m_root
	var packed := PackedScene.new()
	packed.pack(m_root)
	m_root.free()
	packed.take_over_path(FIX_PATH)
	var prev_manifest = SV._manifest
	SV._manifest = {"ships": {"V16_37": {"res": FIX_PATH}}}
	var holder := Node3D.new()
	root.add_child(holder)
	var sv := SV.new()
	holder.add_child(sv)
	sv.set_process(false)
	sv.setup({"id": "v16_idle_3140", "fac": "sunward", "cls": "Cruiser", "facing": 0}, Vector3(4.0, 0.0, -2.0))
	SV._manifest = prev_manifest
	sv.bob_seed = 3.0
	sv.fx_engines = false
	sv.set_fallback_drive(0.0)
	var hp0 := sv.hull.find_child("hp_eng_0", true, false) as Node3D
	var hp1 := sv.hull.find_child("hp_eng_1", true, false) as Node3D
	check(sv.idle_sway and sv.nozzle_glows.size() == 2 and hp0 != null and hp1 != null,
		"3140+3157: battle Sunward ship enables idle_sway by default and builds 2 recessed hp_eng nozzle_glows")
	if sv.nozzle_glows.size() == 2 and hp0 != null and hp1 != null:
		var g0 := sv.nozzle_glows[0] as Sprite3D
		var g1 := sv.nozzle_glows[1] as Sprite3D
		var init_l0: Vector3 = hp0.global_transform.affine_inverse() * g0.global_position
		var init_l1: Vector3 = hp1.global_transform.affine_inverse() * g1.global_position
		var collider := Node3D.new()
		sv.hull_pivot.add_child(collider)
		collider.transform = Transform3D(Basis(Vector3.UP, 0.2), Vector3(1.5, 0.3, -0.7))
		sv.follow_rest(collider)
		var relative := sv.hull.transform.affine_inverse() * collider.transform
		var attached := true
		var start_xf: Transform3D = sv.hull.global_transform
		var max_move := 0.0
		var max_rot_deg := 0.0
		var max_local_drift := 0.0
		var always_recessed := true
		for _f in 600:
			sv._step_motion(1.0 / 60.0)
			var cur_xf: Transform3D = sv.hull.global_transform
			attached = attached and collider.transform.is_equal_approx(sv.hull.transform * relative)
			max_move = maxf(max_move, cur_xf.origin.distance_to(start_xf.origin))
			var rel: Basis = start_xf.basis.orthonormalized().inverse() * cur_xf.basis.orthonormalized()
			max_rot_deg = maxf(max_rot_deg, rad_to_deg(rel.get_rotation_quaternion().get_angle()))
			var cur_l0: Vector3 = hp0.global_transform.affine_inverse() * g0.global_position
			var cur_l1: Vector3 = hp1.global_transform.affine_inverse() * g1.global_position
			max_local_drift = maxf(max_local_drift, cur_l0.distance_to(init_l0))
			max_local_drift = maxf(max_local_drift, cur_l1.distance_to(init_l1))
			var out0 := (-hp0.global_transform.basis.z).normalized()
			var out1 := (-hp1.global_transform.basis.z).normalized()
			always_recessed = always_recessed and (g0.global_position - hp0.global_position).dot(out0) < -0.01
			always_recessed = always_recessed and (g1.global_position - hp1.global_position).dot(out1) < -0.01
		check(max_move > 0.25 and max_rot_deg > 0.5 and max_local_drift < 1e-4 and always_recessed,
			"3140+3157: parked Sunward nozzle_glows stay recessed and locked to hp_eng across 600 swaying frames (move=%.3f, rot=%.2f deg, drift=%.6f)"
			% [max_move, max_rot_deg, max_local_drift])
		check(attached, "debris collider follows hull translation and rotation across all 600 frames")
		var rcs_counts: Dictionary = sv.attach.attach_counts.get("rcs", {}) if sv.attach != null else {}
		var align_dot: float = (sv.last_puff_rcs.get("dir", Vector3.ZERO) as Vector3).normalized().dot(
			(sv.last_puff_rcs.get("mouth_dir", Vector3.ZERO) as Vector3).normalized()) if not sv.last_puff_rcs.is_empty() else 0.0
		check(sv.trim_jets > 0 and sv.trim_jets == sv.trim_asked
			and bool(sv.last_puff_rcs.get("from_mouths", false))
			and align_dot > 0.9998
			and sv.puff_fallback_count == 0
			and int(rcs_counts.get("ray", 0)) == 0,
			"3140+3157: station-keeping trims on 2-bow-only modeled Sunward export emit from exact mouths along mouth_dir with zero fallback/rays (trims=%d/%d, align=%.5f, fb=%d, ray=%d)"
			% [sv.trim_jets, sv.trim_asked, align_dot, sv.puff_fallback_count, int(rcs_counts.get("ray", 0))])
		sv.calm = true
		sv._sway_v = Vector3.ONE
		for _f in 40:
			sv._step_motion(1.0 / 60.0)
		check(sv._sway_last.is_empty() and sv._sway_v == Vector3.ZERO, "settled sway clears trim velocity")
		sv._sway_last = {"off": Vector3.ONE, "yaw": 0.1}
		sv._sway_v = Vector3.ONE
		sv.revive()
		check(sv._sway_last.is_empty() and sv._sway_v == Vector3.ZERO, "revival clears trim history")
	holder.free()
	SV.clear_static()


# Issue 3157: the stand-in's lamp fixtures (nodes named lamp_*, as the kit marks them) on its ends, deck and sides.
static func add_lamps(body: Node3D) -> void:
	var at := [Vector3(12, 0, 0), Vector3(-12, 0.5, 0), Vector3(2, 2.5, 0), Vector3(0, 0.5, -4), Vector3(0, 0.5, 4),
		Vector3(6, 0, -4), Vector3(-6, 0, -4), Vector3(6, 0, 4), Vector3(-6, 0, 4)]
	for i in at.size():
		var lamp := Node3D.new()
		lamp.name = "lamp_%d" % i
		lamp.position = at[i]
		body.add_child(lamp)
