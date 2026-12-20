extends SceneTree
# Issue 2861. CPU-only, but requires the six PC-built pilots. Never substitutes a block.
const GUARD := preload("res://tools/ci/check_guard.gd")
const PROBE := preload("res://tools/ci/placement_probe.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const DT := 1.0 / 60.0
const KNOWN_PATH := "res://fx/test/placement_sweep_known.json"
const DISTANCE_MARGIN := 0.005 # Game units, for distance rounding and numeric drift.
# issue 4183: the one pilot allowed past PROBE.game_sized's 0.2 percent. Its plating is half a percent shorter than the box
# it is drawn by.
const SIZE_EXCEPTIONS := {"I15_11": 0.01}
const KINDS := {"torp": "torp", "htorp": "torp", "startorp": "torp", "ram": "torp", "flak": "flak",
	"spores": "flak", "gsentry": "flak", "bioplasma": "bio", "tendril": "bio", "gauss": "gauss",
	"lance": "lance", "nlance": "lance", "ion": "lance", "pulsar": "lance", "doom": "lance",
	"guns": "sq", "bombs": "sq", "sporeb": "sq"}

class ObservedFX extends FX:
	var records: Array = []
	var breaches: Array[Vector3] = []
	var impacts_drawn: Array = []
	var arriving: Array[Dictionary] = []
	var observed_target: SHIP
	var observing := false
	var organic_tell := false
	var observe_impact := false

	func picture(key: String, make: Callable, node_name: String) -> MeshInstance3D:
		var node := super.picture(key, make, node_name)
		if observe_impact and key.begins_with("impact|"):
			impacts_drawn.append(weakref(node))
		return node

	func record_surface_origin(src: SHIP, kind: String, p: Vector3, frame: Transform3D) -> void:
		if src != null and src == observed_target and kind in ["hull arrival", "shield arrival", "hit fireball", "hit flash", "beam tail"]:
			var live_frame := src.xf() if WEAP._surface_hull_present(src) else frame
			arriving.append({"p": p, "kind": kind, "frame": live_frame})
		super.record_surface_origin(src, kind, p, frame)

	func record_spawn(src: SHIP, p: Vector3, _wide := false, frame = null) -> void:
		if observing and src != null:
			var callers := PackedStringArray()
			for entry in get_stack():
				callers.append(str(entry.function))
			records.append({"p": p, "frame": frame if frame is Transform3D else src.xf(), "id": src.id,
				"callers": callers})

	func _emit_spr(p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int,
			vel := Vector3.ZERO, drag := 0.0, spin := 0.0, acc := 0.0, px := 0.0, contact_at := 0.0) -> void:
		# The Chorus tell bleeds spores through the sprite pool instead of a death picture or record_spawn.
		if organic_tell and kind == 20 and is_equal_approx(life, 2.5):
			breaches.append(p)
		super._emit_spr(p, t, life, col, i, s0, s1, kind, vel, drag, spin, acc, px, contact_at)


var failures := 0
var count := 0
var world: Node3D
var fx: ObservedFX
var code := ""
var peaks := {}
var known_remaining := {}
var known_count := 0
var turret_surfaces := {}
var contacts_only := "--contacts-only" in OS.get_cmdline_user_args()


func _init() -> void:
	# Six installed hulls and their death cuts can take more than the default four minutes.
	GUARD.arm(self, "placement_sweep_check", 360.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _fail(message: String) -> void:
	failures += 1
	print("PLACEMENT FAIL %s %s" % [code, message])


func _sample(group: String, route: String, surface: String, geo: PROBE.Surface, p: Vector3,
		frame: Transform3D, length: float, allowance := 0.0) -> void:
	var key := "%s|%s|%s|%s" % [group, code, route, surface]
	var d := PROBE.point_distance(geo, p, frame)
	count += 1
	if not is_finite(d):
		_fail("%s has no finite surface distance" % key)
		return
	var limit := length * PROBE.TOLERANCE + allowance
	if not peaks.has(key):
		peaks[key] = {}
	var peak: Dictionary = peaks[key]
	# Only compare points that failed their own allowance, then keep the farthest.
	if d > limit and d > float(peak.get("distance", 0.0)):
		peak["distance"] = d
		peak["limit"] = limit


func _load_known() -> bool:
	var file := FileAccess.open(KNOWN_PATH, FileAccess.READ)
	if file == null:
		_fail("cannot open %s" % KNOWN_PATH)
		return false
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not (json.data is Dictionary):
		_fail("%s must be a JSON object of group|hull|route|surface keys and distances" % KNOWN_PATH)
		return false
	for key: String in json.data:
		var distance: Variant = json.data[key]
		if key.split("|", false).size() != 4 or not (distance is float or distance is int) \
				or not is_finite(float(distance)) or float(distance) <= 0.0:
			_fail("invalid known placement entry: %s" % key)
			return false
	known_remaining = json.data
	return true


func _control() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(12, 2, 4)
	var surface := PROBE.Surface.new(box.get_faces())
	var start := Transform3D.IDENTITY
	var end := Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3(7, 2, -4))
	var root_point := Vector3(3, 1, 1)
	var on := PROBE.point_distance(surface, root_point, start)
	var follows := PROBE.point_distance(surface, end * root_point, end)
	var stale := PROBE.point_distance(surface, root_point, end)
	var displaced := PROBE.point_distance(surface, root_point + Vector3.UP, start)
	if PROBE.off_hull(on, 12) or PROBE.off_hull(follows, 12) \
			or not PROBE.off_hull(stale, 12) or not PROBE.off_hull(displaced, 12):
		_fail("negative control did not reject stale pose and +1 unit offset while accepting the moving seat")
	else:
		print("PLACEMENT negative control rejected %.3f-unit offset and %.3f-unit stale world origin" % [displaced, stale])
	if "--negative-control" in OS.get_cmdline_user_args():
		code = "control"
		_sample("offset control", "offset", "hull", surface, root_point + Vector3.UP, start, 12)
		_report()


func _run() -> void:
	_control()
	if "--negative-control" in OS.get_cmdline_user_args():
		quit(1 if failures > 0 else 0)
		return
	if not _load_known():
		quit(1)
		return
	for pilot: String in PROBE.PILOTS:
		code = pilot
		if not _installed(pilot):
			_fail("built pilot missing (needs an installed godot/gen ship scene)")
			continue
		await _pilot(pilot)
		_report()
		SV.clear_static()
		FX.clear_static()
	code = "H10_23"
	if _installed(code):
		await _detached_ordnance()
	code = "baseline"
	for key: String in known_remaining:
		if contacts_only and key.contains("|death tell|"):
			continue
		_fail("%s no longer measured, check coverage before removing from the list" % key)
	print("PLACEMENT SWEEP %d samples, %d known groups within margin, %d failed checks" %
		[count, known_count, failures])
	quit(1 if failures else 0)


func _report() -> void:
	var above := 0
	for key: String in peaks:
		var row: Dictionary = peaks[key]
		var expected := float(known_remaining.get(key, 0.0))
		known_remaining.erase(key)
		if row.is_empty():
			if expected > 0.0:
				_fail("%s fixed, remove from the list" % key)
			continue
		above += 1
		if expected == 0.0:
			_fail("%s new off-surface group: %.6f units (limit %.3f)" % [key, row.distance, row.limit])
		elif float(row.distance) > expected + DISTANCE_MARGIN:
			_fail("%s got worse: %.6f units (known %.6f + %.3f margin)" %
				[key, row.distance, expected, DISTANCE_MARGIN])
		else:
			known_count += 1
	print("PLACEMENT %s %d measured groups, %d above tolerance" % [code, peaks.size(), above])
	peaks.clear()


func _installed(pilot: String) -> bool:
	var manifest := SV.manifest()
	for section in ["ships", "hi", "hulls"]:
		var path := str(manifest.get(section, {}).get(pilot, {}).get("res", ""))
		if not path.is_empty() and ResourceLoader.exists(path):
			return true
	return false


func _ship(id: String, pos: Vector3, facing: int) -> SV:
	var row: Array = PROBE.PILOTS[code]
	var view := SV.new()
	world.add_child(view)
	view.setup({"id": id, "fac": row[0], "cls": row[1], "code": code,
		"L": PROBE.WORLD_ROOT.game_length(code, row[1]), "facing": facing,
		"hp": 100, "maxHp": 100, "size": 1.0}, pos, true)
	view.set_process(false)
	view.fx_engines = true
	var info := {"faction": row[0], "cls": row[1], "code": code, "cut_on_arrival": false}
	if not view.a4:
		info["meshes"] = view.meshes
	fx.add_ship(id, view, info)
	return view


func _pilot(pilot: String) -> void:
	world = Node3D.new()
	turret_surfaces.clear()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 80, 120)
	fx = ObservedFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.rng.seed = 2861
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0})
	var view := _ship("P", Vector3.ZERO, 0)
	var other := _ship("Q", Vector3(-18, 0, 34), 3)
	var p := fx.ship("P")
	var q := fx.ship("Q")
	var surface := PROBE.hull_surface(p)
	var other_surface := PROBE.hull_surface(q)
	if view.hull_source.is_empty() or other.hull_source.is_empty() or not _game_sized(p, pilot) \
			or surface.faces.is_empty() or other_surface.faces.is_empty():
		_fail("no real fitted exterior triangles at game size (L=%.3f, source=%s)" % [p.hull.L, view.hull_source])
	else:
		print("PLACEMENT %s %s L=%.3f" % [code, view.hull_source, p.hull.L])
		var shell := PROBE.shield_surface(p)
		if p.shielded and shell.faces.is_empty():
			_fail("shielded pilot has no rendered shell")
		for weapon: String in WEAP.LOOK_BY_ID:
			await _volley(q, p, other_surface, surface, shell, weapon, false)
			if p.shielded and not shell.faces.is_empty():
				await _volley(q, p, other_surface, surface, shell, weapon, true)
		if not p.shielded:
			print("PLACEMENT %s shield not applicable (faction has none)" % code)
		await _bay(p, surface)
		await _attached(view, p, surface)
		fx.remove_ship("Q")
		other.queue_free()
		if not contacts_only:
			await _death(p, surface)
	fx.release()
	world.queue_free()
	await process_frame


func _game_sized(ship: SHIP, pilot: String) -> bool:
	if not SIZE_EXCEPTIONS.has(pilot):
		return PROBE.game_sized(ship, pilot)
	var want: float = PROBE.WORLD_ROOT.game_length(pilot, PROBE.PILOTS[pilot][1])
	return absf(float(ship.hull.L) - want) <= want * float(SIZE_EXCEPTIONS[pilot])


func _volley(a: SHIP, target: SHIP, a_surface: PROBE.Surface, hull: PROBE.Surface,
		shell: PROBE.Surface, weapon: String, shield: bool) -> void:
	var kind: String = KINDS.get(weapon, "battery")
	var hit := {"shield": 7 if shield else 0, "hull": 0 if shield else 12, "section": "mid",
		"crit": weapon == "hbattery" and not shield, "shieldFraction": 0.9}
	var opts := {"weapon_id": weapon, "shots": [true], "hits": [hit]}
	var start: float = fx.now
	var base_a := a.root.transform
	var base_t := target.root.transform
	fx.arriving.clear()
	fx.observed_target = target
	fx.observe_impact = not shield
	var result: Dictionary = fx.volley(a.id, kind, target.id, opts)
	var fired_from_hull: bool = not result.get("fires", []).is_empty()
	if not fired_from_hull:
		# A flank can have no bearing launcher for an exact weapon. Keep the target coverage,
		# but distinguish the synthetic attacker from a real muzzle seat.
		print("PLACEMENT %s %s no bearing muzzle at test angle" % [code, weapon])
		opts["faction"] = a.faction
		result = WEAP._volley(fx, null, a.to_world(a.hull.c), kind, target, target.to_world(target.hull.c), opts)
	if result.get("impacts", []).is_empty():
		_fail("%s did not schedule an impact" % weapon)
		fx.observe_impact = false
		fx.observed_target = null
		return
	var contact: Vector3 = result.points[0]
	var surface := "shield" if shield else "hull"
	var label := "%s/%s" % [weapon, surface]
	var geo := shell if shield else hull
	if shield and not (result.hit_pts[0] as Vector3).is_finite():
		_fail("%s did not hit a live shield" % label)
	_sample("booked", weapon, surface, geo, contact, target.xf(), target.hull.L)
	var impact := start + float(result.impacts[0])
	var fire := start + float(result.fires[0])
	var contact_seen := false
	var muzzle_seen: bool = not fired_from_hull
	var rounds: Dictionary = {}
	var recorded_mount := false
	var wanted_launches: int = fx.dstate.get("proj", []).size()
	var arrival := {}
	var moving_launcher := fired_from_hull and wanted_launches > 0
	var mount_local: Vector3 = a.xf().affine_inverse() * (result.muzzles[0].p as Vector3) if moving_launcher else Vector3.ZERO
	_sample_picture_roots(weapon, target, hull)  # Ram can play at booking, before the first step.
	while fx.now < start + float(result.done) + 0.24:
		# A separate short translation and yaw, like a ship moving during a booked volley.
		# Finish the target motion before contact. Track the real effect, not the initial aim.
		var u := clampf((fx.now + DT - start) / maxf(impact - start, DT), 0.0, 1.0)
		target.root.transform = _moved(base_t, u)
		if moving_launcher:
			a.root.transform = _moved(base_a, clampf((fx.now + DT - start) / 0.12, 0.0, 1.0))
		fx.step(DT)
		for row in fx.arriving:
			if row.kind == ("shield arrival" if shield else "hull arrival"):
				contact_seen = true
				_sample("first contact", weapon, surface, geo, row.p, row.frame, target.hull.L)
			if contact_seen:
				arrival = row
		fx.arriving.clear()
		if not muzzle_seen and fx.now >= fire:
			muzzle_seen = true
			if not moving_launcher and weapon not in ["ram", "guns", "bombs", "sporeb"]:
				var muzzle: Vector3 = result.muzzles[0].p
				_sample_muzzle("muzzle at fire", weapon, a, a_surface, result.muzzles[0], muzzle)
				recorded_mount = true
		# Baked impact pictures are spawned at their own time, not at booking.
		# Read their actual recorded mouth separately from the projectile's booked contact.
		_sample_picture_roots(weapon, target, hull)
		for round_row: Dictionary in fx.dstate.get("proj", []):
			var node: Node3D = round_row.mesh
			if not is_instance_valid(node) or not node.visible or rounds.has(node.get_instance_id()):
				continue
			rounds[node.get_instance_id()] = true
			if fired_from_hull:
				# A few hundredths of ejection have elapsed on the first drawn frame.
				# l0 is the actual launch root used by that round, not the projectile centre as it leaves.
				var launch: Vector3 = round_row.get("l0", round_row.a)
				var mouth: Dictionary = result.muzzles[0].duplicate()
				mouth["p"] = a.to_world(mount_local)
				_sample_muzzle("slide root", weapon, a, a_surface, mouth, launch)
		await process_frame
	fx.observe_impact = false
	fx.observed_target = null
	if not contact_seen or not muzzle_seen or rounds.size() != wanted_launches:
		_fail("%s missed a first frame (contact %s, muzzle %s, launch %d/%d)" %
			[label, contact_seen, muzzle_seen, rounds.size(), wanted_launches])
	if contact_seen and arrival.kind not in ["hull arrival", "shield arrival"]:
		# A spent flash, missile or craft is not supposed to move with the ship.
		_sample("end pose", weapon, surface, geo, arrival.p, arrival.frame, target.hull.L)
	if recorded_mount:
		# Do not test a spent turret flash against a gun that has already trained back to rest.
		if int(result.muzzles[0].tur) < 0:
			var muzzle: Vector3 = result.muzzles[0].p
			_sample_muzzle("muzzle end pose", weapon, a, a_surface, result.muzzles[0], muzzle)
	target.root.transform = base_t
	a.root.transform = base_a


func _sample_picture_roots(weapon: String, target: SHIP, hull: PROBE.Surface) -> void:
	for ref: WeakRef in fx.impacts_drawn:
		var node := ref.get_ref() as MeshInstance3D
		if is_instance_valid(node) and node.has_meta("gas_root"):
			_sample("spawned picture root", weapon, "hull", hull,
				node.get_meta("gas_root"), target.xf(), target.hull.L)
	fx.impacts_drawn.clear()


func _detached_ordnance() -> void:
	var previous := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "impact")
	LAYERS.reset()
	world = Node3D.new()
	root.add_child(world)
	fx = ObservedFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0})
	for look in ["torp", "rockets"]:
		var view := _ship("split", Vector3.ZERO, 0)
		var target: SHIP = fx.ship("split")
		if look == "torp":
			var centre: Vector3 = target.hull.shield_centre()
			var radii: Vector3 = target.hull.shield_radii()
			var from := target.to_world(centre + radii * Vector3(-2, 1.5, 0.5))
			var rim := target.shield_point(from, centre + radii * Vector3(2, 1.5, 0.5), false)
			var point: Vector3 = (rim["local"] as Vector3) / radii
			if not is_equal_approx(point.length(), 1.0) or point.y < 0.85:
				_fail("off-axis shield miss did not resolve to its ellipsoid rim")
		var hit := {"shield": 10, "hull": 12, "section": "mid", "crit": false}
		var source := Vector3(30, 5, 30)
		var site := WEAP._target(fx, target, target.to_world(target.hull.c), source, true, hit, -1, 1.0)
		if not site.has("through"):
			_fail("%s fixture did not book a shield break" % look)
		site["breaking"] = true
		fx.arriving.clear()
		fx.observed_target = target
		var at: float = fx.now + 0.02
		WEAP._impact(fx, look, 3, target, site, at, Color.WHITE, Vector3.FORWARD, hit, 1.0, 0.0)
		fx.step(0.04)
		view.transform = _moved(view.transform, 1.0)
		fx.step(0.01)
		var expected: Vector3 = target.xf() * (site["lp"] as Vector3)
		# Remove in a pose that was never displayed, without refreshing the booked hit.
		view.position += Vector3(10.0, 0.0, 0.0)
		fx.remove_ship("split")
		view.free()
		while fx.now < at + WEAP.BREAK_HULL_BEAT + 0.05:
			fx.step(DT)
		var did_arrive := false
		var drew_flash := false
		for row in fx.arriving:
			if row.kind == "hull arrival": did_arrive = (row.p as Vector3).distance_to(expected) < 0.001
			if row.kind == "hit flash": drew_flash = (row.p as Vector3).distance_to(expected) < 0.001
		if not did_arrive or not drew_flash:
			_fail("%s lost the hull burst when the target was freed during the shield break" % look)
		else:
			print("PLACEMENT %s detached shield-break burst stayed at the last displayed pose" % look)
	fx.observed_target = null
	fx.release()
	world.queue_free()
	await process_frame
	OS.set_environment("VS_LAYER_SPLIT", previous)
	LAYERS.reset()


func _moved(base: Transform3D, u: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, 0.22 * u) * base.basis, base.origin + Vector3(2.0, 0.55, -1.35) * u)


func _sample_muzzle(group: String, weapon: String, ship: SHIP, hull: PROBE.Surface, mount: Dictionary,
		p: Vector3) -> void:
	var local: Vector3 = ship.xf().affine_inverse() * (mount.p as Vector3)
	var radius := _gun_radius(ship, local)
	var tur: int = mount.tur
	if tur < 0:
		_sample(group, weapon, "hull", hull, p, ship.xf(), ship.hull.L, radius)
		return
	var pivot: Node3D = ship.hull.turrets[tur].node
	var frame := pivot.global_transform.orthonormalized()
	if not turret_surfaces.has(tur):
		var faces := PackedVector3Array()
		for mesh: MeshInstance3D in pivot.find_children("*", "MeshInstance3D", true, false):
			if mesh.mesh == null or str(mesh.name).begins_with("fx_"):
				continue
			var xf := frame.affine_inverse() * mesh.global_transform
			for v in mesh.mesh.get_faces():
				faces.append(xf * v)
		turret_surfaces[tur] = PROBE.Surface.new(faces)
	_sample(group, weapon, "turret", turret_surfaces[tur], p, frame, ship.hull.L, radius)


func _gun_radius(ship: SHIP, near: Vector3) -> float:
	var radius := 0.0
	var best := INF
	for gun: Dictionary in ship.hull.points.get("gun", []):
		var pos: Vector3 = gun.p
		if gun.has("tur"):
			pos = ship.hull.muzzle_at(gun, ship.hull.turret_yaw(gun.tur, fx.now)).p
		var d := pos.distance_to(near)
		if d < best:
			best = d
			radius = float(gun.r)
	return radius if best <= ship.hull.L * PROBE.TOLERANCE else 0.0


func _bay(ship: SHIP, hull: PROBE.Surface) -> void:
	var before := ship.root.transform
	var start: float = fx.now
	var seen := {}
	fx.launch(ship.id)
	for i in 125:
		ship.root.transform = _moved(before, clampf((fx.now - start) / 0.55, 0.0, 1.0))
		fx.step(DT)
		for row: Dictionary in fx.dstate.get("craft_runs", []):
			var node: Node3D = row.node
			if not is_instance_valid(node) or not node.visible or seen.has(node.get_instance_id()):
				continue
			seen[node.get_instance_id()] = row.a
			_sample("craft departure", "bay", "hull", hull, row.a, ship.xf(), ship.hull.L)
		await process_frame
	if seen.size() != 6:
		_fail("observed %d of 6 bay departures" % seen.size())
	ship.root.transform = before


func _attached(view: SV, ship: SHIP, hull: PROBE.Surface) -> void:
	fx.set_engine(ship.id, 1.0)
	_engine_points(ship, hull, "first")
	_movement_jets(view, ship, hull, "first")
	fx.sync_ship(ship.id, {"hp": 48, "maxHp": 100, "burning": true, "sec": {
		"eng": {"hp": 0.49, "max": 1.0}, "mid": {"hp": 0.39, "max": 1.0}, "prow": {"hp": 0.49, "max": 1.0}}})
	_damage_points(ship, hull, "first")
	fx.records.clear()
	fx.observing = true
	ship.hit_react(fx, 6.0, Vector3(2, 1, 0), Vector3.FORWARD, "hull")
	var pose := view.transform
	for i in 72:
		view.transform = _moved(pose, minf(i / 24.0, 1.0))
		fx.step(DT)
		await process_frame
	fx.observing = false
	if fx.records.is_empty() and ship.faction != "chorus":
		_fail("impact RCS fired no recorded jets")
	for r: Dictionary in fx.records:
		if r.id == ship.id:
			_sample("at birth", "impact RCS", "hull", hull, r.p, r.frame, ship.hull.L)
	if ship.faction == "chorus":
		print("PLACEMENT %s impact RCS not applicable (living hull branch)" % code)
	_engine_points(ship, hull, "end pose")
	_damage_points(ship, hull, "end pose")
	_movement_jets(view, ship, hull, "end pose")
	view.transform = pose


func _movement_jets(view: SV, ship: SHIP, hull: PROBE.Surface, phase: String) -> void:
	var total := 0
	for kind in ["retro", "aft", "side", "couple", "lift"]:
		for sign_val in [-1.0, 1.0]:
			for aim: Array in SV.jet_aims(kind, sign_val, view.L, view.half_w, view.half_h):
				var local := view.jet_point(view._jet_aim_in_view(aim[0]), aim[2])
				if not local.is_finite():
					continue  # production skips this jet
				_sample(phase, "movement RCS " + kind, "hull", hull,
					view.to_global(local), ship.xf(), ship.hull.L)
				total += 1
	if total == 0:
		_fail("no movement RCS seats (%s)" % phase)


func _engine_points(ship: SHIP, hull: PROBE.Surface, phase: String) -> void:
	var total := 0
	for batch in ship._eng_node.get_children():
		var node := batch as MeshInstance3D
		if node == null or node.mesh == null or not str(node.name).begins_with("fx_eng_"):
			continue
		var has_plume := str(node.name).ends_with("plume") or str(node.name).ends_with("plumes")
		var packed: PackedFloat32Array = node.mesh.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM0]
		var stride: int = (POOLS.ribbon_shape(14)[0].size() if has_plume else POOLS.quad_shape()[0].size()) * 4
		for i in range(0, packed.size(), stride):
			var seat := Vector3(packed[i], packed[i + 1], packed[i + 2])
			var radius := 0.0
			var best := INF
			for n: Dictionary in ship.hull.nozzles:
				var d: float = seat.distance_to(n.p)
				if d < best:
					best = d
					radius = n.r
			# The bell centre is not a triangle. The plume is intentionally tucked by 12% of the bell radius.
			_sample(phase, "engine plume" if has_plume else "engine core", "hull", hull,
				node.to_global(seat), ship.xf(), ship.hull.L, radius * (1.12 if has_plume else 1.0))
			total += 1
	if total == 0:
		_fail("no engine batch origins (%s)" % phase)


func _damage_points(ship: SHIP, hull: PROBE.Surface, phase: String) -> void:
	var total := 0
	for e: Dictionary in ship._damage_emitters:
		var node: Node3D = e.get("node")
		if not is_instance_valid(node):
			continue
		_sample(phase, "damage plume %s" % e.id, "hull", hull, node.global_position, ship.xf(), ship.hull.L)
		total += 1
	if total == 0:
		_fail("no damage plume origins (%s)" % phase)


func _death(ship: SHIP, hull: PROBE.Surface) -> void:
	# Match a battle's precompute. A 60 Hz effect clock run at headless speed can otherwise
	# reach the split before the real-time hull slicing worker can finish.
	ship.flush_damage(fx)
	DEATH.precompute(fx, ship)
	fx.records.clear()
	fx.observing = true
	fx.organic_tell = ship.faction == "chorus"
	var until: float = fx.death(ship.id, "blast")
	var start: float = fx.now
	var seen := {}
	var piece_surfaces := {}
	var record_i := 0
	var checked := 0
	var tell_points: Array[Vector3] = []
	var live_frame := ship.xf()
	while fx.now < start + maxf(until + 0.6, 5.0):
		if ship.has_meta("cut_task"):
			# Let FX consume the worker ID so finish_precompute can publish its result.
			fx.join_death_cut(int(ship.get_meta("cut_task")))
		fx.step(DT)
		if not ship.has_meta("death_hidden"):
			live_frame = ship.xf()
			# Glass peels plates from hull rays instead of emitting a tell puff. These
			# real debris bodies get a 0.01 L normal lift and a 0.3-unit scatter at birth.
			if ship.faction == "glasswrights":
				for plate: RigidBody3D in fx.dstate.get("debris", []):
					if float(fx.dstate.get("debris_awake", {}).get(plate, -1.0)) != fx.now:
						continue
					_sample("at birth", "death glass peel", "hull", hull, plate.global_position, live_frame, ship.hull.L,
						ship.hull.L * 0.01 + 0.3 * fx.unit)
					checked += 1
		for p in fx.breaches:
			_sample("at birth", "death organic tell", "hull", hull, p, live_frame, ship.hull.L)
			checked += 1
		fx.breaches.clear()
		while record_i < fx.records.size():
			var row: Dictionary = fx.records[record_i]
			record_i += 1
			var callers: PackedStringArray = row.callers
			if "_chain_blast" not in callers and "_split_vent" not in callers \
					and "_roll_vent" not in callers and "_cookoff_blast" not in callers \
					and "_legacy_organic_tell" not in callers:
				continue  # core and loose debris are not exterior seats
			_sample("at birth", "death tell", "hull", hull, row.p, live_frame, ship.hull.L)
			if tell_points.is_empty():
				tell_points.append(row.p)
			checked += 1
		for wreck: Dictionary in fx.dstate.get("wrecks", []):
			if wreck.id != ship.id:
				continue
			for piece: Node3D in wreck.nodes:
				if not is_instance_valid(piece):
					continue
				var mount := piece.get_node_or_null(DEATH.SPLIT_GAS_MOUNT) as Node3D
				if mount == null:
					continue
				var pid := piece.get_instance_id()
				if not piece_surfaces.has(pid):
					var faces := PackedVector3Array()
					for mesh in piece.find_children("*", "MeshInstance3D", true, false):
						if mount.is_ancestor_of(mesh) or mesh.mesh == null or str(mesh.name).begins_with("fx_"):
							continue
						var xf: Transform3D = piece.global_transform.affine_inverse() * mesh.global_transform
						for p: Vector3 in mesh.mesh.get_faces():
							faces.append(xf * p)
					piece_surfaces[pid] = PROBE.Surface.new(faces)
				for plume: Node3D in mount.get_children():
					var key := [plume.get_instance_id(), plume.get_meta("pic_gen", 0)]
					var phase := "while attached" if seen.has(key) else "at birth"
					_sample(phase, "death split gas", "wreck", piece_surfaces[pid],
						plume.global_position, piece.global_transform, ship.hull.L)
					if not seen.has(key):
						checked += 1
					seen[key] = true
		await process_frame
	fx.observing = false
	fx.organic_tell = false
	for p in tell_points:
		# A fixed tell is allowed to dissipate. This sample asks whether its original point
		# would still line up with the last intact pose, not whether drifting gas should follow.
		_sample("last intact pose", "death tell", "hull", hull, p, live_frame, ship.hull.L)
	if checked == 0:
		_fail("no death origins observed")
	print("PLACEMENT %s death surface roots %d, total instrumented death origins %d" % [code, checked, fx.records.size()])
