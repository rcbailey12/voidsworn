extends SceneTree

# Issue 4194 (LD-13, Refs 4125 and 3978): the shadowless transit lights that ride glowing rounds and sit on live beams.
#   pool       8 lights at Max, 3 at High, none at Low; no shadows; a mask every live hull answers, the staging layer never
#   rounds     each look's light rides its round to the live contact or the end of a miss, then goes out
#   torpedoes  the same on a torpedo's own curve, and a torpedo shot down goes dark
#   beams      at most 3 steady lights by the hulls a beam passes, never the shooter or the struck hull, out with the beam
#   priority   a full transit pool drops its farthest light and never moves a hit or death light
#   top four   top_combat_lights agrees with a brute-force pick, and skips lights that are out or out of reach
#   teardown   nothing is left lit, leaked or refused after a kept stage, a release or a scene freed whole
#   random     the lights draw nothing from fx.rng
# Run: godot --headless --path godot --script res://fx/test/travel_light_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOOK := preload("res://render/look.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const DT := 1.0 / 60.0
const KINDS := {"bioplasma": "bio", "gauss": "gauss", "lance": "lance", "ion": "lance", "torp": "torp", "htorp": "torp", "startorp": "torp"}


# Godot reports a refused add_child or remove_child as an engine error and carries on, so only a logger sees it.
class ErrorLog extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()
	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING: return
		lock.lock()
		rows.append(rationale if not rationale.is_empty() else code)
		lock.unlock()


var failures := 0
var world: Node3D
var cam: Camera3D


func _init() -> void:
	GUARD.arm(self, "travel_light_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAIL: ") + what)
	if not ok:
		failures += 1


func _fx(quality := "max", calm := false) -> FX:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "shake": 0.0, "seed": 4194, "reduce_flashing": calm})
	return fx


func _ship(fx: FX, id: String, at: Vector3, faction := "sunward", shielded := false):
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var box := BoxMesh.new()
	box.size = Vector3(18, 3.5, 5.5)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi], "cut_on_arrival": false, "shielded": shielded})
	return fx.ship(id)


func _drop(fx: FX) -> void:
	var bodies: Array = []
	for s in fx.ships.values():
		if is_instance_valid(s.root):
			bodies.append(s.root)
	fx.release(false)
	fx.free()
	for body in bodies:
		body.free()


func _on(fx: FX) -> Array:
	return fx._tpool.filter(func(l: OmniLight3D) -> bool: return l.visible)


func _fire(fx: FX, weapon: String, hit := true, extra := {}) -> void:
	var opts := {"weapon_id": weapon, "shots": [hit], "hits": [{"hull": 5, "shield": 0, "section": "mid"} if hit else {}]}
	opts.merge(extra, true)
	fx.volley("A", _kind(weapon), "B", opts)


func _kind(weapon: String) -> String:
	return String(KINDS.get(weapon, "battery"))


func _pool() -> void:
	for row in [["max", 8], ["high", 3], ["low", 0]]:
		var fx := _fx(row[0])
		for k in 20:
			fx.transit_round(Vector3(k * 4.0, 0, 0), Vector3.RIGHT, fx.now, fx.now + 5.0, 4.0, Color.CYAN, 20.0)
		_fighters(fx)
		var most := 0
		for i in 90:
			fx.step(DT)
			most = maxi(most, _on(fx).size())
		_check(most == int(row[1]) and fx.transit_lights() <= int(row[1]) and fx._tpool.size() == int(row[1]),
			"%s lights exactly %d transit lights at most (%d)" % [row[0], row[1], most])
		if row[0] == "max":
			var plain := true
			for l: OmniLight3D in fx._tpool:
				plain = plain and not l.shadow_enabled and l.light_cull_mask == FX.TRANSIT_MASK and l.light_volumetric_fog_energy == 0.0
			_check(plain, "every transit light is shadowless, out of the fog and on the live hull mask")
			fx.quality = "high"
			fx.step(DT)
			var high := _on(fx).size()
			fx.quality = "low"
			fx.step(DT)
			_check(high == 3 and _on(fx).is_empty(), "a quality turned down mid-battle keeps 3 and then none (%d, %d)" % [high, _on(fx).size()])
		_drop(fx)
	# a painted hull (layer 1 and a rim layer), a stack-painted one (the soft rim layer) and Glasswright pearl (layer 1 only)
	for layers in [1 | LOOK.RIM_LAYER, 1 | LOOK.RIM_SOFT_LAYER, 1]:
		_check(FX.TRANSIT_MASK & layers != 0, "the mask reaches a live hull on layers %d" % layers)
	_check(FX.TRANSIT_MASK == 1 | LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER and FX.TRANSIT_MASK & (STAGE_IN.BIT | 2 | 4 | 8) == 0,
		"and nothing on the staging layer or the campaign map's layers")
	var reach := float(WEAP.TRANSIT_BEAM[1])
	var peak := float(WEAP.TRANSIT_BEAM[0])
	for look in WEAP.TRANSIT_LOOKS.values():
		peak = maxf(peak, look[0])
		reach = maxf(reach, look[1])
	_check(reach * sqrt(1.5) < 40.0 and WEAP.HULL_LIGHT < FX.FLASH_LIGHT, "no transit light carries to the backdrop or counts as a flash (reach %.1f)" % (reach * sqrt(1.5)))


func _fighters(fx: FX, faction := "sunward") -> void:
	_ship(fx, "A", Vector3(-45, 0, 0), faction)
	_ship(fx, "B", Vector3(45, 0, 0), "meridian")


# Every look that flies: the light is on the round each frame, ends on the moving target's live contact, then is out.
func _rounds() -> void:
	var seen := {}
	var lost: Array = []
	for pick in WEAP.LOOK_BY_ID.size() * 2:
		var weapon: String = WEAP.LOOK_BY_ID.keys()[pick >> 1]
		var faction: String = ["sunward", "hullbreakers"][pick & 1]   # Hullbreakers fire the autocannon and junk looks
		var look := WEAP.look_of(_kind(weapon), weapon, faction)
		if seen.has(look) or not WEAP.TRANSIT_LOOKS.has(look):
			continue
		for hit in [true, false]:
			var fx := _fx()
			_fighters(fx, faction)
			var target = fx.ship("B")
			_fire(fx, weapon, hit)
			var row: Dictionary = fx._transit[0] if not fx._transit.is_empty() else {}
			var rode := 0
			var off := 0.0
			var last := Vector3.INF
			var travelled := 0.0
			var dark_early := true
			for i in 900:
				target.root.global_position = Vector3(45, sin(i * 0.05) * 1.5, i * 0.02)
				fx.step(DT)
				if row.is_empty() or fx.now >= float(row["t1"]):
					break
				var lights := _on(fx)
				if fx.now < float(row["t0"]):
					dark_early = dark_early and lights.is_empty()
					continue
				if lights.is_empty():
					continue
				var want: Vector3 = row["shot"]["pos"] if row.has("shot") else row["from"] + row["vel"] * (fx.now - float(row["t0"]))
				off = maxf(off, (lights[0] as OmniLight3D).global_position.distance_to(want))
				if last.is_finite():
					travelled += last.distance_to(want)
				last = want
				rode += 1
			var out: bool = not row.is_empty() and _on(fx).is_empty() and not fx._transit.has(row)
			var landed := true
			if hit and not row.is_empty() and not row.has("shot"):
				var end: Vector3 = row["from"] + row["vel"] * (float(row["t1"]) - float(row["t0"]))
				landed = end.distance_to(target.root.global_position) < 11.0 and absf((target.root.global_transform.affine_inverse() * end).x) < 9.3
			seen[look] = true
			if rode < 2 or off > 0.001 or travelled < 15.0 or not out or not dark_early or not landed:
				lost.append("%s hit %s: %d frames, %.3f off, %.1f far, out %s, early %s, landed %s" % [look, hit, rode, off, travelled, out, dark_early, landed])
			_drop(fx)
	_check(seen.size() == WEAP.TRANSIT_LOOKS.size() and lost.is_empty(), "each look's light rides its round, hit and miss, then goes out (%s, lost %s)" % [seen.keys(), lost])
	# the drawn Stage 2 round and its light are in one place to the last frame
	var fx := _fx()
	_fighters(fx)
	_fire(fx, "hturbo")
	var apart := 0.0
	var both := 0
	for i in 240:
		fx.ship("B").root.position.y = sin(i * 0.06) * 2.0
		fx.step(DT)
		for r: Dictionary in fx.dstate.get("w2_rounds", []):
			if (r["node"] as Node3D).visible and not _on(fx).is_empty():
				both += 1
				apart = maxf(apart, (r["node"] as Node3D).global_position.distance_to((_on(fx)[0] as OmniLight3D).global_position))
	_check(both > 10 and apart < 0.01, "the plasma orb and its light fly as one (%d frames, %.4f apart)" % [both, apart])
	_drop(fx)


func _shot_down() -> void:
	var fx := _fx()
	_fighters(fx)
	_fire(fx, "torp", true, {"pd": 1, "shots": [false]})
	var lit := 0
	var after := 0
	for i in 600:
		fx.step(DT)
		for p: Dictionary in fx.dstate.get("proj", []):
			if p.has("down"):
				after = maxi(after, _on(fx).size())
				lit = maxi(lit, 1000)
			elif fx.now >= float(p["t0"]) and lit < 1000:
				lit = maxi(lit, _on(fx).size())
	_check(lit == 1000 and after == 0 and fx._transit.is_empty(), "a torpedo shot down loses its light as its drive dies (%d, %d)" % [lit, after])
	_drop(fx)


func _beams() -> void:
	var fx := _fx()
	_fighters(fx)
	var by := {}
	for k in 5:   # five hulls along the beam, either side of it
		by["P%d" % k] = _ship(fx, "P%d" % k, Vector3(-24.0 + k * 12.0, 0, 11.0 if k % 2 == 0 else -11.0), "glasswrights" if k == 2 else "chorus")
	by["FAR"] = _ship(fx, "FAR", Vector3(0, 0, 70))
	var hulls: Array = by.values()
	_fire(fx, "lance")
	var row: Dictionary = fx._transit[0]
	var most := 0
	var least := 99
	var frames := 0
	var off_beam := 0.0
	var nearest := INF
	var wrong := 0
	var energy := [INF, 0.0]
	for i in 300:
		for s in hulls:
			s.root.position.y = sin(i * 0.1) * 0.8
		fx.step(DT)
		if fx.now >= float(row["t1"]):
			break
		if fx.now < float(row["t0"]) + 0.1:
			continue
		frames += 1
		var lights := _on(fx)
		most = maxi(most, lights.size())
		least = mini(least, lights.size())
		var beam: Dictionary = row["beam"]
		for l: OmniLight3D in lights:
			var end: Vector3 = beam["from"] + beam["dir"] * float(beam["length"])
			off_beam = maxf(off_beam, l.position.distance_to(Geometry3D.get_closest_point_to_segment(l.position, beam["from"], end)))
			energy = [minf(energy[0], l.light_energy), maxf(energy[1], l.light_energy)]
			nearest = minf(nearest, minf(l.position.distance_to(beam["from"]), l.position.distance_to(end)))
		for id in row["near"]:
			wrong += int(id in ["A", "B", "FAR"])
	_check(frames > 15 and most == 3 and least == 3 and is_equal_approx(energy[0], energy[1]),
		"a lance past five hulls holds exactly 3 steady lights (%d to %d over %d frames, energy %s)" % [least, most, frames, energy])
	_check(off_beam < 0.01 and nearest >= FX.TRANSIT_BEAM_END - 0.01 and wrong == 0,
		"on the beam, clear of both its ends, for hulls it passes only (%.3f off, %.1f from an end, %d wrong)" % [off_beam, nearest, wrong])
	_check(_on(fx).is_empty() and fx._transit.is_empty(), "and all out on the frame the beam ends")
	# two beams share the three, one hull never carries two, and a dead hull loses its light
	_fire(fx, "lance")
	_fire(fx, "ion")
	most = 0
	var doubled := 0
	for i in 300:
		fx.step(DT)
		most = maxi(most, _on(fx).size())
		var hit_hulls := {}
		for l: OmniLight3D in _on(fx):
			hit_hulls[snappedf(l.position.x, 0.5)] = true
		doubled += _on(fx).size() - hit_hulls.size()
	_check(most == 3 and doubled == 0, "two beams at once still share 3, one a hull (%d, %d doubled)" % [most, doubled])
	_drop(fx)
	# a beam drawn through a hull lights it from over the deck, and a beam that misses lights the ship it skims
	fx = _fx()
	_fighters(fx)
	var between = _ship(fx, "M", Vector3.ZERO)
	_fire(fx, "lance")
	var inside := 0
	var lit := 0
	for i in 120:
		fx.step(DT)
		for l: OmniLight3D in _on(fx):
			lit += 1
			inside += int((between.hull.box as AABB).has_point(between.xf().affine_inverse() * l.position))
	_check(lit > 15 and inside == 0, "a beam through a hull never puts its light inside the shell (%d frames)" % lit)
	between.dead = true
	_fire(fx, "lance")
	lit = 0
	for i in 120:
		fx.step(DT)
		lit += _on(fx).size()
	_check(lit == 0, "a dead hull takes no pass-by light, nor do the shooter and the struck hull (%d)" % lit)
	_drop(fx)
	_hit_or_miss(true)
	_hit_or_miss(false)


# Shooter A, target B and a bystander C beside the line. A hit leaves B to its impact light; a miss has none, so B is lit.
func _hit_or_miss(hit: bool) -> void:
	var fx := _fx()
	_fighters(fx)
	_ship(fx, "C", Vector3(0, 0, 11))
	_fire(fx, "lance", hit)
	var row: Dictionary = fx._transit[0]
	var took := {}
	var frames := 0
	var fewest := 99
	var by_c := INF
	var by_b := INF
	for i in 120:
		fx.step(DT)
		if fx.now < float(row["t0"]) + 0.1 or fx.now >= float(row["t1"]):
			continue
		frames += 1
		fewest = mini(fewest, _on(fx).size())
		for id in row["near"]:
			took[id] = true
		for l: OmniLight3D in _on(fx):
			by_c = minf(by_c, l.position.distance_to(fx.ship("C").root.global_position))
			by_b = minf(by_b, l.position.distance_to(fx.ship("B").root.global_position))
	var ids: Array = took.keys()
	ids.sort()
	var reach := FX.TRANSIT_PASS_REACH + 5.5 * 0.5   # from the hull's side, here to its centre line
	if hit:
		_check(frames > 15 and ids == ["C"] and fewest == 1 and by_c < reach and by_b > 30.0,
			"a lance that hits lights the bystander and neither the shooter nor the struck hull (%s, %.1f from C, %.1f from B)" % [ids, by_c, by_b])
	else:
		_check(frames > 15 and ids == ["B", "C"] and fewest == 2 and by_c < reach and by_b < reach,
			"a lance that misses lights the bystander and the hull it skims, never the shooter (%s, %.1f from C, %.1f from B)" % [ids, by_c, by_b])
	_drop(fx)


func _priority() -> void:
	var fx := _fx()
	for k in 64:
		fx.light(Vector3(k, 0, 0), fx.now, 2.0, 6.0, Color.ORANGE, 1, 20.0)
	fx.step(0.1)
	var before: Array = fx._lpool.map(func(l: OmniLight3D) -> Array: return [l.visible, l.position, l.light_color])
	for k in 8:
		fx.transit_round(Vector3(0, 0, -20.0 * k), Vector3.ZERO, fx.now, fx.now + 9.0, 7.0, Color.CYAN, 20.0)
	fx.step(0.1)
	fx.step(0.1)
	var after: Array = fx._lpool.map(func(l: OmniLight3D) -> Array: return [l.visible, l.position, l.light_color])
	_check(before.all(func(r: Array) -> bool: return r[0]) and after.all(func(r: Array) -> bool: return r[0] and r[2] == Color.ORANGE)
		and _on(fx).size() == 8, "64 hit lights all stay lit under 8 bright transit lights")
	var far := func() -> float: return _on(fx).reduce(func(z: float, l: OmniLight3D) -> float: return minf(z, l.position.z), 0.0)
	var was: float = far.call()
	fx.transit_round(Vector3(5, 0, 0), Vector3.ZERO, fx.now, fx.now + 9.0, 7.0, Color.CYAN, 20.0)
	fx.step(0.1)
	fx.step(0.1)
	_check(is_equal_approx(was, -140.0) and is_equal_approx(far.call(), -120.0), "a nearer round takes the farthest one's light (%.0f to %.0f)" % [was, far.call()])
	var full: float = (_on(fx)[0] as OmniLight3D).light_energy
	fx.reduce_flashing = true
	fx.step(0.1)
	var soft: float = (_on(fx)[0] as OmniLight3D).light_energy
	_check(soft > 0.0 and soft < full * 0.5 and _on(fx).size() == 8, "Reduce Flashing dims them in place (%.2f to %.2f)" % [full, soft])
	_drop(fx)


func _score(l: OmniLight3D, at: Vector3) -> float:
	var d := at.distance_to(l.position)
	if not l.visible or d >= l.omni_range:
		return 0.0
	var c := l.light_color
	return l.light_energy * maxf(c.r, maxf(c.g, c.b)) * pow(1.0 - pow(d / l.omni_range, 4.0), 2.0) * pow(maxf(d, 1.0), -l.omni_attenuation)


func _brightest(fx: FX, at: Vector3) -> float:
	var best: OmniLight3D = null
	for l: OmniLight3D in fx._lpool + fx._tpool:
		if best == null or _score(l, at) > _score(best, at):
			best = l
	return best.light_energy


func _top_four() -> void:
	var fx := _fx()
	_check(fx.top_combat_lights(Vector3.ZERO, 4).is_empty(), "no lights, no answer")
	var dice := RandomNumberGenerator.new()
	dice.seed = 5
	for k in 24:
		var p := Vector3(dice.randf_range(-40, 40), 0, dice.randf_range(-40, 40))
		fx.light(p, fx.now, dice.randf_range(0.2, 2.0), dice.randf_range(2.0, 7.0), Color(dice.randf(), dice.randf(), 1.0), 1, dice.randf_range(12, 36))
		if k % 4 == 0:
			fx.transit_round(p, Vector3(6, 0, 0), fx.now, fx.now + 1.0, 4.0, Color.CYAN, 24.0)
	var bad := 0
	var asked := 0
	var mixed := false
	for i in 12:
		fx.step(0.1)
		for j in 12:
			var at := Vector3(dice.randf_range(-50, 50), 0, dice.randf_range(-50, 50))
			var got: Array = fx.top_combat_lights(at, 4)
			var all: Array = []
			for l: OmniLight3D in fx._lpool + fx._tpool:
				if _score(l, at) > 0.0:
					all.append(l)
			all.sort_custom(func(a: OmniLight3D, b: OmniLight3D) -> bool: return _score(a, at) > _score(b, at))
			asked += 1
			var same: bool = got.size() == mini(4, all.size()) and got == fx.top_combat_lights(at, 4)
			for k in got.size():
				var l: OmniLight3D = all[k]
				same = same and got[k] == {"position": l.position, "color": l.light_color, "energy": l.light_energy, "range": l.omni_range,
					"attenuation": l.omni_attenuation}
				mixed = mixed or l in fx._tpool
			bad += int(not same)
	_check(bad == 0 and mixed, "the four strongest, in order, the same each time, hit and transit lights together (%d asked, %d wrong)" % [asked, bad])
	_check(fx.top_combat_lights(Vector3.ZERO, 0).is_empty() and fx.top_combat_lights(Vector3.ZERO, 2).size() <= 2, "never more than asked for")
	# one caller's buffer, two points in one step: refilled whole each time, as a fresh call answers, and other calls left alone
	var near_at: Vector3 = (_on(fx)[0] as OmniLight3D).position if not _on(fx).is_empty() else Vector3.ZERO
	var spots := [near_at, near_at + Vector3(30, 0, 30), Vector3(900, 0, 0), near_at]
	var mine: Array = []
	var fresh := fx.top_combat_lights(near_at, 4)
	var fresh_was := fresh.duplicate()
	var reused := true
	var sizes: Array = []
	for at: Vector3 in spots:
		var back := fx.top_combat_lights(at, 4, mine)
		reused = reused and is_same(back, mine) and mine == fx.top_combat_lights(at, 4) and not is_same(fx.top_combat_lights(at, 4), mine)
		sizes.append(mine.size())
	_check(reused and fresh == fresh_was and sizes[0] > 0 and sizes[2] == 0 and sizes[3] == sizes[0],
		"a caller's own buffer is refilled in place for each point (%s lights)" % [sizes])
	var rows: Array = fx._lit.duplicate()
	var scores: int = fx._lit_scores.size()
	fx.light(near_at, fx.now, 2.0, 7.5, Color.WHITE, 1, 20.0)
	fx._update_lights()   # the same step: an answer from before the update must not be given again
	fx.top_combat_lights(near_at, 4, mine)
	var kept := scores == fx._lit_scores.size()
	for k in rows.size():
		kept = kept and is_same(rows[k], fx._lit[k])
	_check(not mine.is_empty() and is_equal_approx(mine[0]["energy"], _brightest(fx, near_at)) and kept,
		"a light update in the same step is seen at once, in the same rows and scratch")
	fx.step(3.0)
	fx.step(DT)
	_check(fx.top_combat_lights(Vector3.ZERO, 4).is_empty() and fx.active_lights() == 0, "and none once they have all burnt out")
	_drop(fx)


func _teardown() -> void:
	await process_frame
	await process_frame
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	var fx := _fx()
	var nodes := fx._tpool.size()
	for battle in 3:
		_fighters(fx)
		_ship(fx, "M", Vector3(0, 0, 10))
		_fire(fx, "lance")
		_fire(fx, "torp")
		_fire(fx, "hturbo")
		for i in 75:
			fx.step(DT)
			if i > 40 and _on(fx).size() >= 2:
				break
		var lit := _on(fx).size()
		var bodies: Array = fx.ships.values().map(func(s) -> Node: return s.root)
		fx.park_encounter()
		var parked: bool = _on(fx).is_empty() and fx._transit.is_empty() and fx.top_combat_lights(Vector3.ZERO, 4).is_empty()
		for n in fx.encounter_nodes():
			n.free()
		for b in bodies:
			b.free()
		fx.reset_encounter()
		fx.step(DT)
		_check(lit >= 1 and parked and _on(fx).is_empty() and fx._tpool.size() == nodes
			and fx._tpool.all(func(l) -> bool: return is_instance_valid(l) and l.get_parent() == fx),
			"battle %d on the kept stage: %d lit, then all out and the pool kept" % [battle + 1, lit])
	# a scene freed whole, mid-flight
	_fighters(fx)
	_fire(fx, "lance")
	_fire(fx, "torp")
	var stage := Node3D.new()
	world.add_child(stage)
	for s in fx.ships.values():
		s.root.reparent(stage)
	fx.reparent(stage)
	for i in 60:
		if fx.released:
			break
		fx.step(DT)
	var held: Array = fx._tpool.map(func(l: Node) -> WeakRef: return weakref(l))
	fx = null
	stage.queue_free()
	await process_frame
	await process_frame
	var left := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) - orphans
	OS.remove_logger(errors)
	_check(held.all(func(w: WeakRef) -> bool: return w.get_ref() == null) and left <= 0, "a scene freed whole takes every light with it (%d orphans)" % left)
	_check(errors.rows.is_empty(), "with no engine error (%d: %s)" % [errors.rows.size(), errors.rows.slice(0, 3)])


func _random() -> void:
	var states: Array = []
	for on in [true, false]:
		var fx := _fx()
		if not on:
			for l in fx._tpool:
				l.free()
			fx._tpool.clear()
		_fighters(fx)
		_ship(fx, "M", Vector3(0, 0, 10))
		for weapon in ["hturbo", "torp", "lance", "gauss", "bioplasma"]:
			_fire(fx, weapon)
			for i in 100:
				fx.step(DT)
		states.append([fx.rng.state, fx.now])
		_drop(fx)
	_check(states[0] == states[1], "fx.rng and the clock end the same with the lights and without (%s)" % [states])


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 90, 110)
	cam.look_at(Vector3.ZERO)
	cam.make_current()
	_pool()
	_rounds()
	_shot_down()
	_beams()
	_priority()
	_top_four()
	_random()
	await _teardown()
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("travel_light_check: %s (%d failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
