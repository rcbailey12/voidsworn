extends SceneTree

# Issue 4183 (Refs 3978, 3065, 4122): blasts, hits and shield breaks go off on the ship they belong to.
#   cards      a baked card's own root is drawn on the contact's own pixel on every drawing path, from every angle and at
#              every pixel floor (the live vertex shader, run by vertex_probe.gd), and the spawn log says the same point
#   wrecks     core blasts, Meridian arcs, wreck pops and late smoke ride the piece they go off on
#   rounds     shells, bolts, bombs and fighter fire land on the target's live contact however it moves in flight
#   hits       the gun hit fireball and flash sit on the hull's damage root, close to the plating
#   areas      area blasts, the Nova, the capital shockwave, shield breaks and hollow hulls use real ship surfaces
#   teardown   a picture riding a wreck or a ship goes back to its pool when that is freed, with no engine error or orphan
#   relief     a Meridian wreck keeps its live plating, with the Layer 1 tone and detail normal
# Run: godot --headless --path godot --script res://fx/test/explosion_alignment_4183_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const PROBE := preload("res://tools/ci/placement_probe.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const BOOK := preload("res://fx/layers/book.gd")
const SHIELD := preload("res://fx/layers/shield.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const RELIEF := preload("res://render/test/trim_relief_probe.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const VERTEX := preload("res://tools/ci/vertex_probe.gd")
const DT := 1.0 / 60.0

# Where each bake's root sits, as a share of the DRAWN card up its axis, measured from its atlas (impact.py ORIGIN is
# (0, -0.55) of a 4 unit tile and muzzle.py starts its embers at -0.62; the shield trees, the hoops and the plain impact
# burst are baked about the middle). The muzzle jet and the vent cone have no single root: theirs is the seat the look was
# tuned at, 0.42 of a size drawn 1.45 wide, and the death vent's is the crop edge its gas leaves (0.40). Held here, not
# read from the game, so a wrong rule there fails.
const BAKED_ROOT := {"impact": 0.0, "lw_shield_arc_gauss": 0.0, "lw_shield_arc_shell": 0.0, "lw_muzzle_ring": 0.0,
	"lw_muzzle_coil_gauss": 0.0, "lw_impact_fracture_star": -0.1375, "lw_impact_threads_torp": -0.1375,
	"lw_impact_embers": -0.1375, "lw_muzzle_embers_macro": -0.155, "muzzle": -0.42 / 1.45}
const SCREEN := Vector2(1280, 720)   # with an ortho view 26 high, as Astra measured the drift
const PIXEL := 0.5


class SpyFX extends FX:
	var spawns: Array = []
	func record_spawn(src: FX.SHIP, p: Vector3, wide := false, frame = null) -> void:
		spawns.append(p)
		super.record_spawn(src, p, wide, frame)


# A fighter's gun mount, as fx_hull reads one off the Starling, pointing where it stands.
class GunStub extends RefCounted:
	var flex_mounts: Array[int] = [0]
	var turrets := [{"yaw": 0.0}]
	func _first_muzzle(_k: int) -> Dictionary: return {"p": Vector3.ZERO}
	func turret_jammed(_k: int) -> bool: return false
	func muzzle_at(_pt: Dictionary, _yaw: float) -> Dictionary: return {"p": Vector3.ZERO}


# Godot reports a refused add_child or remove_child as an engine error and carries on, so only a logger sees it.
class ErrorLog extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()
	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING or not ("_child()" in rationale): return
		lock.lock()
		rows.append(rationale if not rationale.is_empty() else code)
		lock.unlock()


var failures := 0
var world: Node3D
var cam: Camera3D


func _init() -> void:
	GUARD.arm(self, "explosion_alignment_4183_check", 180.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAIL: ") + what)
	if not ok:
		failures += 1


func _fx(seed_v := 4183) -> SpyFX:
	var fx := SpyFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": seed_v, "director": true, "death_story": "strain"})
	return fx


func _box(size: Vector3, at := Vector3.ZERO) -> Array:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = 8
	box.subdivide_height = 2
	box.subdivide_depth = 3
	var rows := box.get_mesh_arrays()
	var vs: PackedVector3Array = rows[Mesh.ARRAY_VERTEX]
	for i in vs.size():
		vs[i] += at
	rows[Mesh.ARRAY_VERTEX] = vs
	return rows


# "box" a plain hull, "tee" a slim one with wide tail fins, "ring" an Eclipse-like hoop, "twin" two hulls with nothing between them.
func _ship(fx: FX, id: String, faction: String, at: Vector3, shape := "box", opts := {}):
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var rows: Array = []
	match shape:
		"ring":
			var hoop := TorusMesh.new()
			hoop.inner_radius = 6.0
			hoop.outer_radius = 8.0
			hoop.rings = 24
			hoop.ring_segments = 8
			rows = [hoop.get_mesh_arrays()]
		"twin":
			rows = [_box(Vector3(18, 2.5, 2.0), Vector3(0, 0, 5)), _box(Vector3(18, 2.5, 2.0), Vector3(0, 0, -5))]
		"tee":
			rows = [_box(Vector3(18, 2.5, 3.0)), _box(Vector3(3, 1.5, 12.0), Vector3(-7, 0, 0))]
		_:
			rows = [_box(Vector3(18, 3.5, 5.5))]
	var paint: Material = opts.get("paint", null)
	if paint == null:
		paint = StandardMaterial3D.new()
		paint.albedo_color = Color(0.5, 0.6, 0.7)
	var mesh := ArrayMesh.new()
	for row: Array in rows:
		if opts.has("tone"):
			var tones := PackedColorArray()
			tones.resize((row[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
			tones.fill(opts["tone"])
			row[Mesh.ARRAY_COLOR] = tones
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, row)
		mesh.surface_set_material(mesh.get_surface_count() - 1, paint)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": opts.get("cls", "Cruiser"), "size": 1.0, "meshes": [mi],
		"cut_on_arrival": false, "shielded": opts.get("shielded", false)})
	return fx.ship(id)


func _drop(fx: FX) -> void:
	var bodies: Array = []
	for s in fx.ships.values():
		if is_instance_valid(s.root):
			bodies.append(s.root)
	fx.release(false)
	fx.free()
	for body in bodies:
		if is_instance_valid(body):
			body.free()


func _pictures(from: Node, name_s: String) -> Array:
	return from.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool:
		return m.visible and (name_s.is_empty() or String(m.name).contains(name_s)))


func _off(ship, world_point: Vector3) -> float:
	return PROBE.point_distance(PROBE.hull_surface(ship), world_point, ship.xf())


# ---------------------------------------------------------------- 1: cards

# One look at a point: from `out` (the direction to the camera), square on it, in the ortho or the battle lens.
func _view(at: Vector3, out: Vector3, ortho: bool) -> Dictionary:
	var up := Vector3.UP if absf(out.y) < 0.9 else Vector3.RIGHT
	var eye := Transform3D(Basis.looking_at(-out, up), at + out * 60.0 + up.cross(out).normalized() * 4.0)   # a little off centre
	return {"VIEW_MATRIX": Projection(eye.affine_inverse()), "PROJECTION_MATRIX":
		Projection.create_orthogonal_aspect(26.0, SCREEN.aspect(), 0.1, 400.0) if ortho
		else Projection.create_perspective(24.0, SCREEN.aspect(), 0.1, 400.0)}


func _pixel(clip: Vector4) -> Vector2:
	return Vector2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5) * SCREEN


# The drawn cards as the GPU gets them: the material, and what each instance hands the vertex shader.
func _drawn(fx: FX, kind: String, batch_key: String) -> Array:
	var out: Array = []
	for mi: MeshInstance3D in _pictures(world, "_" + kind):
		out.append([mi.material_override, {"MODEL_MATRIX": Projection(mi.global_transform)}])
	var batch = fx.flip_batches.get(batch_key)
	for i in (batch.slots.count if batch != null and batch.ok else 0):
		var row: PackedFloat32Array = batch.slots.rows.slice(i * 20, i * 20 + 20)
		out.append([batch.node.material_override, {"COLOR": Vector4(row[12], row[13], row[14], row[15]),
			"INSTANCE_CUSTOM": Vector4(row[16], row[17], row[18], row[19]), "MODEL_MATRIX": Projection(Transform3D(
			Vector3(row[0], row[4], row[8]), Vector3(row[1], row[5], row[9]), Vector3(row[2], row[6], row[10]), Vector3(row[3], row[7], row[11])))}])
	return out


# How far, in pixels, this card's baked root is drawn from the pixel `at` is on, by view. `lean` is the way the card points.
func _misses(fx: FX, card: Array, root_y: float, at: Vector3, lean: Vector3) -> Dictionary:
	var side := lean.cross(Vector3.UP if absf(lean.y) < 0.9 else Vector3.RIGHT).normalized()
	var views := {"parallel": side, "angled": (side + lean).normalized(), "facing": lean, "near facing": (lean + side * 0.12).normalized(),
		"away": (side - lean).normalized()}
	var base := (card[0] as ShaderMaterial).duplicate() as ShaderMaterial
	var out := {"parallel": 0.0, "angled": 0.0, "facing": 0.0, "floor": 0.0, "clear": INF}
	for floor_name in ["", "min_pixels", "read_pixels"]:
		var mat := base
		var inputs: Dictionary = card[1].duplicate()
		if floor_name == "min_pixels" and inputs.has("INSTANCE_CUSTOM"): inputs["INSTANCE_CUSTOM"].w = 400.0
		elif floor_name != "":
			mat = base.duplicate()
			mat.set_shader_parameter(floor_name, 400.0)
		for name: String in views:
			for ortho in [true, false]:
				var view := _view(at, views[name], ortho)
				var probe: RefCounted = VERTEX.new(mat, {"scene_t": fx.now, "fx_px": 1.0, "fx_calm": 0.0, "fx_gain": 1.0})
				inputs.merge(view, true)
				inputs["VERTEX"] = Vector3(0, root_y, 0)
				var got: Dictionary = probe.run(inputs)
				var seen: Vector4 = view["VIEW_MATRIX"] * Vector4(at.x, at.y, at.z, 1.0)
				var miss := INF
				if probe.trouble.is_empty(): miss = _pixel(got["POSITION"]).distance_to(_pixel(view["PROJECTION_MATRIX"] * seen))
				else: print("  vertex probe: " + probe.trouble)
				var column := "floor" if floor_name != "" else ("angled" if name == "away" else name.trim_prefix("near "))
				out[column] = maxf(out[column], miss)
				if name == "facing" and probe.trouble.is_empty() and root_y != 0.0:
					out["clear"] = minf(out["clear"], (-seen.z - float(got["particle_depth"])) / float(got["size"]) / absf(root_y))
	return out


func _cards() -> void:
	var at := Vector3(3, 2, -1)
	var axis := Vector3(0.6, 0.7, 0.2).normalized()
	var size := 4.0
	var fx := _fx()
	var ship = _ship(fx, "S", "sunward", Vector3.ZERO)
	var host := Node3D.new()
	world.add_child(host)
	var rows: Array = []
	for kind: String in BAKED_ROOT:
		for path in ["gas", "batch", "book", "emissive", "attached", "ride"]: rows.append([kind, path, BAKED_ROOT[kind]])
	for path in ["burst", "burst batch"]: rows.append(["vent", path, BAKED_ROOT["muzzle"]])
	rows.append(["vent", "death vent", 0.40])   # drawn upside down: its gas leaves the top edge
	var worst := {}
	for row in rows:
		var kind: String = row[0]
		var path: String = row[1]
		if kind.begins_with("lw_") and not BOOK.has(kind) or path in ["book", "emissive", "attached", "ride"] and not BOOK.has(kind):
			continue
		# a picture's settings may be cleared between uses, so the second draw out of the pool is the one measured
		for pass_i in 2:
			fx.spawns.clear()
			if path.ends_with("batch"):   # a crowded salvo draws the same card as one instance of a batch
				fx.director.pair = ["a", "b"]
				fx.director._volleys = [{}, {}, {}, {}]
			match path:
				"gas", "batch": WEAP._weapon_gas(fx, at, axis, fx.now, size, kind, 0.5, Color.WHITE, 1.0, Vector3.ZERO, 1.0, 1.0)
				"burst", "burst batch": WEAP._burst(fx, at, axis, fx.now, size, kind, 0.5, Color.WHITE, 1.0)
				"death vent": DEATH.flipbook(fx, at, axis, size, "vent", 0.5, Vector3.ZERO, 1.0, "small", ship, true)
				"ride": BEATS.piece(fx, ship, "check", kind, at, axis, fx.now, size, 0.5, Color.WHITE, 1.0, Vector3.ZERO, 1.0, {}, host)
				"book": BOOK.draw(fx, kind, at, axis, fx.now, size, 0.5, Color.WHITE, 1.0)
				"emissive": SHIELD.draw_emissive(fx, kind, at, axis, fx.now, size, 0.5, Color.WHITE, 1.0)
				"attached": BOOK.draw_attached(fx, kind, ship, at, axis, fx.now, size, 0.5, Color.WHITE, 1.0)
			fx.director.pair = []
			fx.director._volleys = []
			fx.step(DT)
			if pass_i == 0:
				for i in 60: fx.step(DT)
		var cards := _drawn(fx, kind, "wburst|vent" if path == "burst batch" else kind)
		var batched: bool = cards.size() == 1 and (cards[0][1] as Dictionary).has("INSTANCE_CUSTOM")
		var m := {"parallel": INF, "angled": INF, "facing": INF, "floor": INF, "clear": 0.0}
		if cards.size() == 1 and batched == path.ends_with("batch"): m = _misses(fx, cards[0], row[2], at, axis)
		var logged: float = (fx.spawns[0] as Vector3).distance_to(at) if fx.spawns.size() == 1 else (0.0 if kind == "vent" and path != "death vent" else INF)
		var off: float = maxf(maxf(m["parallel"], m["angled"]), maxf(m["facing"], m["floor"]))
		_check(off < PIXEL and logged < 0.02, "%s by %s: root drawn %.3f px off side on, %.3f angled, %.3f facing, %.3f on a pixel floor (%.3f logged)" % [
			kind, path, m["parallel"], m["angled"], m["facing"], m["floor"], logged])
		if row[2] != 0.0:
			_check(m["clear"] > 0.99 and m["clear"] < 1.01, "%s by %s: facing the camera it stands its root's length off the plating (%.2f)" % [kind, path, m["clear"]])
		for key in ["parallel", "angled", "facing", "floor"]: worst[key] = maxf(worst.get(key, 0.0), m[key])
		for i in 60:
			fx.step(DT)   # the card goes home before the next one
	print("worst root miss at %dx%d, view 26 high and the battle lens: side on %.4f px, angled %.4f px, facing %.4f px, pixel floor %.4f px" % [
		SCREEN.x, SCREEN.y, worst["parallel"], worst["angled"], worst["facing"], worst["floor"]])
	# an area blast with nothing in reach goes off on its centre
	fx.spawns.clear()
	WEAP.aoe_blast(fx, at, [], "e_spread", "glasswrights")
	for i in 10:
		fx.step(DT)
	var spread := 0.0
	for p: Vector3 in fx.spawns:
		spread = maxf(spread, p.distance_to(at))
	_check(not fx.spawns.is_empty() and spread < 0.05, "an area blast's own cards start on its centre (%.3f)" % spread)
	_drop(fx)
	host.free()


# ---------------------------------------------------------------- 2: wrecks

func _rides(mi: Node, pieces: Array) -> bool:
	return pieces.any(func(n) -> bool: return is_instance_valid(n) and (n as Node).is_ancestor_of(mi))


func _wrecks() -> void:
	for row in [["meridian", "box"], ["hullbreakers", "box"], ["hullbreakers", "twin"]]:
		var faction: String = row[0]
		var fx := _fx()
		var ship = _ship(fx, "D", faction, Vector3.ZERO, row[1])
		faction += " " + row[1]
		DEATH.precompute(fx, ship)
		await _settle(fx, ship)
		fx.death("D", "big", {"contact": Vector3(3, 1.75, 0)})
		var loose: Array = []
		var rode := 0
		var pieces: Array = []
		var core := Vector3.INF
		var core_off := INF
		for i in 240:
			await _settle(fx, ship)
			fx.step(DT)
			for wreck: Dictionary in fx.dstate.get("wrecks", []):
				if wreck["id"] == "D":
					pieces = wreck["nodes"]
			if pieces.is_empty():
				for mi in _pictures(world, ""): mi.set_meta("seen_4183", true)   # still the live hull's own beats
				continue
			if not core.is_finite():
				core = fx.death_core_point("D")
				if core.is_finite():
					for piece: Node3D in pieces:
						for mi: MeshInstance3D in piece.find_children("*", "MeshInstance3D", true, false):
							if mi.mesh != null and not String(mi.name).begins_with("fx_") and not mi.has_meta("pic_gen"):
								core_off = minf(core_off, PROBE.Surface.new(mi.mesh.get_faces()).distance_to(mi.global_transform.affine_inverse() * core))
			for mi in _pictures(world, ""):
				if not mi.has_meta("pic_gen") or str(mi.get_meta("fx_picture_kind", "")) != "core" or mi.has_meta("seen_4183"):
					continue
				mi.set_meta("seen_4183", true)
				if _rides(mi, pieces): rode += 1
				else: loose.append(String(mi.name))
		_check(rode >= 2 and loose.is_empty(), "%s: every core blast and wreck pop rides a wreck piece (%d ride, loose %s)" % [faction, rode, loose])
		_check(core_off < 18.0 * 0.12, "%s: the shockwave's centre is on the torn hull (%.2f)" % [faction, core_off])
		# it keeps up with the piece
		var moved: Array = []
		for piece in pieces:
			if is_instance_valid(piece): piece.global_position += Vector3(0, 0, 7); moved.append(piece)
		var before := core
		core = fx.death_core_point("D")
		_check(not moved.is_empty() and core.distance_to(before) > 4.0, "%s: and moves with the piece it went off on" % faction)
		_drop(fx)

	# the pieces of the Meridian split and the late smoke, driven directly
	var fx := _fx()
	var ship = _ship(fx, "M", "meridian", Vector3.ZERO)
	var piece := Node3D.new()
	piece.set_meta("piece_cen", Vector3(2, 0, 0))
	world.add_child(piece)
	piece.global_position = Vector3(2, 0, 0)
	MERIDIAN.pop(fx, ship, Vector3(3, 1.7, 0), Vector3.UP, fx.now, false, null, 1.0, piece)
	var arcs := piece.find_children("*", "MeshInstance3D", true, false)
	_check(arcs.size() == 1, "a Meridian face pop is drawn on its wreck piece (%d)" % arcs.size())
	fx.spawns.clear()
	var frame := piece.global_transform * Transform3D(Basis.IDENTITY, -Vector3(piece.get_meta("piece_cen")))
	var seat := Vector3(3, 1.7, 0)
	ship.faction = "hullbreakers"
	DEATH._smoke_clump(fx, ship, seat, Vector3.UP, 40.0, 0.6, frame, 0.06, 2, 2, false, piece)
	DEATH._queue_body_puff(fx, ship, seat, frame, 40.0, piece)
	piece.global_transform = Transform3D(Basis(Vector3.UP, 0.9), Vector3(6, 3, -4))
	var want: Vector3 = piece.global_transform * (seat - Vector3(2, 0, 0))
	fx.now += 0.4
	fx.step(DT)
	var worst := 0.0
	for p: Vector3 in fx.spawns:
		worst = maxf(worst, p.distance_to(want))
	_check(fx.spawns.size() == 3 and worst < 0.02, "late smoke leaves from the piece where it is by then (%d puffs, %.3f off)" % [fx.spawns.size(), worst])
	fx.spawns.clear()
	DEATH._smoke_clump(fx, ship, seat, Vector3.UP, 40.0, 0.6, frame, 0.06, 2, 2, false, piece)
	piece.free()
	fx.now += 0.4
	fx.step(DT)
	_check(fx.spawns.is_empty(), "and none hangs in space once its piece is gone (%d)" % fx.spawns.size())
	_drop(fx)


func _settle(fx: FX, ship) -> void:
	var until := Time.get_ticks_msec() + 20000
	while ship.has_meta("cut_task") and not WorkerThreadPool.is_task_completed(int(ship.get_meta("cut_task"))):
		if Time.get_ticks_msec() > until:
			_check(false, "the death cut finishes")
			return
		await process_frame


# ---------------------------------------------------------------- 3: rounds

# Where this part will be at the moment it lands, read from what was last sent to the GPU.
func _lands(part: Dictionary, until: float) -> Vector3:
	if part.has("round"):
		var row: Dictionary = part["round"]
		return (row["from"] as Vector3) + (row["vel"] as Vector3) * (until - float(row["t0"]))
	var d: PackedFloat32Array = part["data"]
	var p0 := Vector3(d[4], d[5], d[6])
	var v := Vector3(d[8], d[9], d[10])
	if part["role"] == "body":
		return p0 + v * (until - d[7])
	return p0 + v * (d[16] if part["role"] == "trace" else d[11])


func _rounds() -> void:
	var looks := {}
	var lost: Array = []
	var fx := _fx()
	var b = _ship(fx, "B", "meridian", Vector3(40, 0, 0))
	var start: Vector3 = b.root.global_position
	_ship(fx, "sunward", "sunward", Vector3(-40, 0, 0))
	_ship(fx, "chorus", "chorus", Vector3(-40, 0, 0))
	_ship(fx, "glasswrights", "glasswrights", Vector3(-40, 0, 0))
	for weapon: String in WEAP.LOOK_BY_ID:
		for faction in ["sunward", "chorus", "glasswrights"]:   # shells and bolts, then the modelled rounds
			var kind: String = {"flak": "flak", "gsentry": "flak", "spores": "flak", "bioplasma": "bio", "gauss": "gauss", "guns": "sq",
				"bombs": "sq", "sporeb": "sq"}.get(weapon, "battery")
			var look := WEAP.look_of(kind, weapon, faction)
			if look not in WEAP.TRACKED_ROUNDS or looks.has(look + faction):
				continue
			b.root.global_transform = Transform3D(Basis.IDENTITY, start)
			fx.dstate.erase("round_tracks")
			var hit := {"hull": 5, "shield": 0, "section": "mid"}
			fx.volley(faction, kind, "B", {"weapon_id": weapon, "shots": [true], "hits": [hit]})
			var checked := 0
			var worst := 0.0
			var done := {}
			for i in 600:
				# recoil, bob and a slow roll, all the way in
				b.root.global_position = start + Vector3(0.4, sin(i * 0.05) * 1.6, i * 0.03)
				b.root.rotation = Vector3(0.1 * sin(i * 0.07), i * 0.002, 0)
				fx.step(DT)
				var tracks: Array = fx.dstate.get("round_tracks", [])
				for track: Dictionary in tracks:
					if float(track["until"]) - fx.now > DT * 1.5:
						continue
					var contact: Dictionary = track["aim"].duplicate()
					WEAP._refresh_surface_contact(b, contact)
					var off_hull := _off(b, contact["p"])
					for part: Dictionary in track["parts"]:
						if part.get("parked", false) or done.has(part):
							continue
						worst = maxf(worst, maxf(_lands(part, track["until"]).distance_to(contact["p"]), off_hull - 0.2))
						checked += 1
				if tracks.is_empty() and checked > 0:
					break
			looks[look + faction] = checked
			if checked == 0 or worst > 0.12:
				lost.append("%s %s: %d parts, %.2f off" % [faction, look, checked, worst])
	_drop(fx)
	_check(looks.size() >= 30 and lost.is_empty(), "every shell, bolt, bomb and fighter round lands on the live contact (%d, lost %s)" % [looks.size(), lost])


	# a fighter with its own gun mount fires later, from where it is by then, at where the target is by then
	fx = _fx()
	b = _ship(fx, "B", "meridian", Vector3(40, 0, 0))
	var body := Node3D.new()
	world.add_child(body)
	body.position = Vector3(20, 4, 0)
	var aimed: Vector3 = b.to_world(Vector3(0, 1.75, 0))
	var stop: float = fx.now + 0.4
	var run := {"gun": GunStub.new(), "body": body, "focus": aimed, "shots": [{"at": fx.now, "stop": stop, "col": Color.WHITE,
		"power": 1.0, "length": 1.0, "width": 0.2}]}
	fx.round_log = [{"run": run}]
	WEAP._track_rounds(fx, b, {"p": aimed, "n": Vector3.UP}, body.position, stop)
	fx.round_log = null
	b.root.global_position += Vector3(0, 3, 2)
	fx.step(DT)
	_check(WEAP._craft_focus(run).distance_to(b.to_world(Vector3(0, 1.75, 0))) < 0.02, "a fighter's gun aims at the live contact")
	WEAP._craft_shots(fx, run)
	b.root.global_position += Vector3(1, 2, 0)
	fx.step(DT)
	var bolts: Array = run["track"]["parts"] if run.has("track") else []
	_check(bolts.size() == 1 and _lands(bolts[0], stop).distance_to(b.to_world(Vector3(0, 1.75, 0))) < 0.05, "and its bolts land on it (%d)" % bolts.size())
	_drop(fx)
	body.free()

	# steering draws nothing: the same volley at a still target and a moving one leaves the same random stream
	var states: Array = []
	for moves in [false, true]:
		fx = _fx()
		_ship(fx, "A", "sunward", Vector3(-40, 0, 0))
		b = _ship(fx, "B", "meridian", Vector3(40, 0, 0))
		fx.volley("A", "battery", "B", {"weapon_id": "battery", "shots": [true, true], "hits": [{"hull": 5, "shield": 0, "section": "mid"}, {"hull": 5, "shield": 0, "section": "mid"}]})
		var row: Array = []
		for i in 30:
			if moves: b.root.global_position.y = sin(i * 0.2)
			fx.step(DT)
			row.append(fx.rng.state)
		states.append(row)
		_drop(fx)
	_check(states[0] == states[1], "following the target draws no random number")


# ---------------------------------------------------------------- 4: hits

func _hits() -> void:
	for faction in ["hullbreakers", "meridian"]:
		var fx := _fx()
		var ship = _ship(fx, "H", faction, Vector3(5, 0, 0))
		var p: Vector3 = ship.xf() * Vector3(2, 1.75, 0.4)
		fx.spawns.clear()
		WEAP._staged_hit(fx, ship, p, fx.now, false, 1.0, Vector3.UP)
		fx.step(DT)
		fx.step(DT)
		var all := _pictures(world, "fx_staged") + _pictures(world, "core_body") + _pictures(world, "").filter(func(m) -> bool:
			return m.has_meta("pic_gen") and str(m.get_meta("fx_picture_kind", "")) == "core")
		var loose := all.filter(func(m) -> bool: return not ship._dmg_root.is_ancestor_of(m))
		var high := 0.0
		for m: Node3D in all:
			high = maxf(high, m.global_position.distance_to(p))
		_check(all.size() >= 2 and loose.is_empty(), "%s: the hit's fire and flash hang on the struck hull (%d, %d loose)" % [faction, all.size(), loose.size()])
		_check(high > 0.0 and high <= 0.5, "%s: no more than half a unit off the plating (%.2f)" % [faction, high])
		var local: Array = all.map(func(m) -> Vector3: return ship.xf().affine_inverse() * m.global_position)
		ship.root.global_transform = Transform3D(Basis(Vector3.UP, 0.5), Vector3(9, 2, 3))
		fx.step(DT)
		var slip := 0.0
		for i in all.size():
			if is_instance_valid(all[i]) and all[i].visible:
				slip = maxf(slip, (ship.xf().affine_inverse() * (all[i] as Node3D).global_position).distance_to(local[i]))
		_check(slip < 0.05, "%s: and go with it when it is shoved (%.3f)" % [faction, slip])
		_drop(fx)


# ---------------------------------------------------------------- 5: areas

func _areas() -> void:
	for shape in ["ring", "twin"]:
		var fx := _fx()
		var ship = _ship(fx, "R", "eclipse" if shape == "ring" else "glasswrights", Vector3(30, 3, 0), shape)
		var middle: Vector3 = ship.root.global_position
		_check(_off(ship, middle) > 2.0, "%s: the fixture's middle is empty (%.1f from its plating)" % [shape, _off(ship, middle)])
		var from := Vector3(-10, 1, 4)
		var p: Vector3 = fx.facing_point("R", from)
		_check(p.is_finite() and _off(ship, p) < 0.3 and p.distance_to(from) < middle.distance_to(from),
			"%s: an area blast strikes plating on the near side (%.2f off)" % [shape, _off(ship, p) if p.is_finite() else INF])
		fx.spawns.clear()
		WEAP.aoe_blast(fx, from, [ship], "chain_boom", "sunward")
		fx.step(0.5)
		var on := fx.spawns.filter(func(q: Vector3) -> bool: return q.distance_to(from) > 5.0)
		var worst := 0.0
		for q: Vector3 in on:
			worst = maxf(worst, _off(ship, q))
		_check(not on.is_empty() and worst < 0.5, "%s: and draws its hit there (%d, %.2f off)" % [shape, on.size(), worst])
		# a hull with no pilot tear breaks from its own plating, not from the middle of its box
		DEATH.precompute(fx, ship)
		await _settle(fx, ship)
		DEATH.finish_precompute(fx, ship)
		var seat: Vector3 = ship.to_world(DEATH._break_seat(ship, {}))
		_check(_off(ship, seat) < 0.1, "%s: its kill beat starts on the hull (%.2f off)" % [shape, _off(ship, seat)])
		# an Eclipse core falls in on the plating that gave way
		if shape == "ring":
			var torn := PROBE.hull_surface(ship)
			fx.dstate["death_pieces"] = []
			fx.death("R", "big", {"contact": Vector3(7, 0, 0)})
			for i in 240:
				fx.step(DT)
				if not (fx.dstate.get("wrecks", []) as Array).is_empty():
					break
			var focus := INF
			for row: Dictionary in fx.dstate["death_pieces"]:
				if str(row.get("role", "")) == "implode":
					focus = PROBE.point_distance(torn, row["focus"], ship.xf())
					break
			_check(focus < 1.0, "ring: its core implodes on the hull, not in the hole (%.2f off)" % focus)
		var rolling = _ship(fx, "V", "hullbreakers", Vector3(-30, 3, 0), "tee")
		fx.spawns.clear()
		BEATS._roll_vent(fx, rolling)
		var vent: float = _off(rolling, fx.spawns[0]) if fx.spawns.size() == 1 else INF
		_check(vent < 0.1, "%s: and a rolling hull vents from its plating (%.2f off)" % [shape, vent])
		_drop(fx)

	# a shield that breaks under a standalone hit fails where it was struck
	var fx := _fx()
	var ship = _ship(fx, "G", "meridian", Vector3(20, 0, 0), "box", {"shielded": true})
	fx.step(DT)
	fx.standalone_hit("G", {"hull": 0, "shield": 8, "section": "bow", "quad": 1}, Vector3(60, 10, 25), true)
	var lp: Vector3 = fx.take_break_hit("G")
	_check(lp.is_finite() and not fx.take_break_hit("G").is_finite(), "the breaking hit's entry point is handed on once (%s)" % lp)
	if lp.is_finite():
		var shell := PROBE.shield_surface(ship)
		var off: float = PROBE.point_distance(shell, ship.to_world(lp), ship.xf()) if not shell.faces.is_empty() else 0.0
		_check(off < 0.5, "and it lies on the shield (%.2f off)" % off)
		_check((ship.to_world(lp) - ship.to_world(ship.hull.shield_centre())).dot(Vector3(40, 10, 25)) > 0.0, "on the side it was struck from")
	_drop(fx)


const BATTLE_PATH := "res://scenes/battle/battle.tscn"
const LENS := preload("res://fx/battle_lens.gd")


func _battle() -> void:
	var b = load(BATTLE_PATH).instantiate()
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 4183, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.speed = 0.02
	var mine := ""
	var foe := ""
	for u in b.V["units"]:
		if u["side"] == "player" and mine == "": mine = str(u["id"])
		elif u["side"] == "enemy" and foe == "": foe = str(u["id"])
	var sv = b.views[foe]
	var q := int(b.VU[foe]["q"])
	var r := int(b.VU[foe]["r"])
	var hex := {"q": q, "r": r}
	var down: Vector3 = b.board.hex_world(q, r, 1.6)
	sv.band_y += 9.0   # lifted over the plane, as a hull clearing another is
	var origin: Vector3 = b._aoe_origin_world({"origin": hex})
	_check(origin.distance_to(sv.visual_position()) < 0.01 and origin.distance_to(down) > 5.0,
		"a blast centred on a raised ship goes off at the ship, not 1.6 over its hex (%.1f up)" % origin.y)
	var empty := {"q": 0, "r": 0}
	var found := false
	for eq in range(-3, 12):
		for er in range(-3, 12):
			if not found and b._ship_on_hex(eq, er) == null and b.board.hex_world(eq, er).distance_to(down) > 80.0:
				empty = {"q": eq, "r": er}
				found = true
	if found:
		_check(b._aoe_origin_world({"origin": empty}).distance_to(b.board.hex_world(empty["q"], empty["r"], 1.6)) < 0.01,
			"and over an empty hex it stays where it was")
	_check(absf(b._nova_point(q, r).y - sv.visual_position().y) < 0.01, "the Nova goes off at its target's height (%.1f)" % b._nova_point(q, r).y)
	var seat: Vector3 = b._blast_seat(foe, b._pos(mine))
	var body = b.gfx.ship(foe)
	_check(seat.is_finite() and (body.shielded or _off(body, seat) < 0.4) and seat.distance_to(sv.visual_position()) > 0.5,
		"area targets are real ship surfaces in battle (%.2f from its middle)" % seat.distance_to(sv.visual_position()))

	# a breaking hit, then the shield event: the break opens at the struck point
	body.set_meta("break_hit_lp", Vector3(1, 2, 3))
	await b._play_event({"t": "shield_down", "unit": foe, "quad": 0})
	_check(not body.has_meta("break_hit_lp"), "the shield break takes the struck point")

	# the capital shockwave follows the core blast
	if b._battle_lens == null:
		b._battle_lens = LENS.new()
	b.reduce_motion = false
	b.reduce_flashing = false
	body.death_core_pending = false
	b.gfx._core_at[foe] = b.gfx.now
	b.gfx._core_pts[foe] = {"p": Vector3(4, 5, 6), "piece": null, "local": Vector3(4, 5, 6)}
	b._shock_deaths[foe] = [Vector3.ZERO, 20.0]
	b._step_battle_lens()
	_check(b._shock_deaths.has(foe) and (b._shock_deaths[foe][0] as Vector3).is_equal_approx(Vector3(4, 5, 6)),
		"the shockwave opens where the core went off")
	b._shock_deaths.clear()
	b.queue_free()
	await process_frame
	await process_frame


# ---------------------------------------------------------------- 6: relief

func _relief() -> void:
	var fx := _fx()
	var grain := Image.create(4, 4, false, Image.FORMAT_RGB8)
	grain.fill(Color(0.45, 0.55, 1.0))
	var paint := StandardMaterial3D.new()
	paint.resource_name = "check_hull"
	paint.vertex_color_use_as_albedo = true
	paint.detail_enabled = true
	paint.detail_normal = ImageTexture.create_from_image(grain)
	paint.detail_albedo = paint.detail_normal
	paint.uv2_triplanar = true
	var ship = _ship(fx, "W", "meridian", Vector3.ZERO, "box", {"paint": paint, "tone": Color(0.9, 0.9, 0.9)})
	DEATH.precompute(fx, ship)
	await _settle(fx, ship)
	# the hull is repainted after its cut was made: only a wreck that takes the live paint can show it
	var fresh := paint.duplicate() as StandardMaterial3D
	fresh.normal_scale = 1.7
	ship.meshes[0].set_surface_override_material(0, fresh)
	fx.death("W", "big", {"contact": Vector3(3, 1.75, 0)})
	var plated := 0
	var toned := 0
	var copied := 0
	for i in 240:
		await _settle(fx, ship)
		fx.step(DT)
		var pieces: Array = []
		for wreck: Dictionary in fx.dstate.get("wrecks", []):
			if wreck["id"] == "W": pieces = wreck["nodes"]
		if pieces.is_empty():
			continue
		for piece in pieces:
			for mi: MeshInstance3D in piece.find_children("*", "MeshInstance3D", true, false):
				if mi.mesh == null or mi.has_meta("pic_gen"): continue
				for si in mi.mesh.get_surface_count():
					var mat := mi.get_active_material(si)
					if RELIEF.detail_slot(mat).is_empty(): continue
					plated += 1
					if mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).surface_get_format(si) & Mesh.ARRAY_FORMAT_COLOR: toned += 1
					if mat is ShaderMaterial and is_equal_approx(float((mat as ShaderMaterial).get_shader_parameter("hull_normal_scale")), 1.7): copied += 1
		break
	_check(plated >= 2 and toned == plated, "Meridian wreck halves keep the plate tone and the detail normal (%d surfaces, %d toned)" % [plated, toned])
	_check(plated > 0 and copied == plated, "because they wear the live hull's own paint (%d of %d)" % [copied, plated])
	_check(DEATH._wreck_depth_copy("sunward") and not DEATH._wreck_depth_copy("meridian"), "with no new shader: the depth copy stays Sunward only")
	_drop(fx)


# ---------------------------------------------------------------- 7: teardown

# One death core riding `anchor`, as fx_death draws it, and its picture.
func _core_on(fx: FX, ship, anchor: Node3D) -> MeshInstance3D:
	load("res://fx/layers/core.gd").death_body(fx, ship, anchor.global_position, Vector3.UP, fx.now, "cruiser", false,
		Transform3D.IDENTITY, 1.0, 0.3, "hullbreakers", false, anchor)
	var entries: Array = fx.dstate.get("core_attached_pics", [])
	var mi: MeshInstance3D = (entries.back()["mi"] as WeakRef).get_ref() if not entries.is_empty() else null
	return mi if mi != null and anchor.is_ancestor_of(mi) else null


# "" when this picture is idle in its pool, hidden, with a parent in the tree; else what is wrong.
func _homed(fx: FX, mi, under_fx := false) -> String:
	if not is_instance_valid(mi): return "it was freed"
	if mi.get_parent() == null or not mi.is_inside_tree(): return "it has no parent"
	if under_fx and mi.get_parent() != fx: return "it is under %s" % mi.get_parent().name
	if mi.visible or not mi.has_meta("pic_live") or bool(mi.get_meta("pic_live")): return "it is still live"
	for free: Array in fx.pictures().free_by_key.values():
		if free.count(mi) == 1: return ""
	return "its pool does not hold it once"


func _teardown() -> void:
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var fx := _fx()
	var ship = _ship(fx, "T", "hullbreakers", Vector3.ZERO)
	# a wreck piece is a child of fx, and fx cannot adopt a picture while it is losing that piece
	for how in ["free", "queue_free"]:
		var piece := Node3D.new()
		fx.add_child(piece)
		var mi := _core_on(fx, ship, piece)
		_check(mi != null, "a death core rides the piece (%s)" % how)
		if how == "free": piece.free()
		else:
			piece.queue_free()
			await process_frame
		var wrong := _homed(fx, mi)
		_check(wrong.is_empty() and fx.pictures().live == 0, "a piece lost to %s gives its death core back to the pool (%s)" % [how, wrong])
		var host := Node3D.new()
		fx.add_child(host)
		_check(_core_on(fx, ship, host) == mi, "and the next death core is that same picture")
		fx.release_attached(host)
		wrong = _homed(fx, mi, true)
		_check(wrong.is_empty(), "a piece cleared on purpose gives it straight back to the effects node (%s)" % wrong)
		host.free()
	# an anchor outside fx leaves it free to take the picture straight back
	var mount := Node3D.new()
	world.add_child(mount)
	var away := _core_on(fx, ship, mount)
	mount.free()
	var astray := _homed(fx, away, true)
	_check(astray.is_empty(), "a lost anchor that is not the effects node's own gives it straight back too (%s)" % astray)
	# the two places that free an anchor hand their pictures back first
	var lump := Node3D.new()
	fx.add_child(lump)
	var on_wreck := _core_on(fx, ship, lump)
	(fx.dstate["wrecks"] as Array).append({"id": "gone", "nodes": [lump], "lights": []})
	DEATH.clear_wreck(fx, "gone")
	var bad := _homed(fx, on_wreck, true)
	_check(bad.is_empty(), "a cleared wreck hands its pictures back first (%s)" % bad)
	await process_frame
	var body: Node3D = ship.root
	var on_ship := _core_on(fx, ship, ship._dmg_root)
	fx.remove_ship("T")
	bad = _homed(fx, on_ship, true)
	_check(bad.is_empty(), "so does a ship that leaves (%s)" % bad)
	await process_frame
	body.free()
	# a battle closed mid-death: the scene goes whole, pieces before fx, with pictures still out
	var last = _ship(fx, "T2", "hullbreakers", Vector3.ZERO)
	var hulk := Node3D.new()
	fx.add_child(hulk)
	var riding := weakref(_core_on(fx, last, hulk))
	var riding_ship := weakref(_core_on(fx, last, last._dmg_root))
	var stage := Node3D.new()
	world.add_child(stage)
	last.root.reparent(stage)
	fx.reparent(stage)
	var again := weakref(_core_on(fx, last, hulk))
	stage.free()
	_check(riding.get_ref() == null and riding_ship.get_ref() == null and again.get_ref() == null,
		"a scene torn down mid-death frees every picture with it")
	await process_frame
	var left := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) - orphans
	OS.remove_logger(errors)
	_check(left == 0, "no node is left without a parent (%d)" % left)
	_check(errors.rows.is_empty(), "and the engine never refuses a child (%d: %s)" % [errors.rows.size(), errors.rows.slice(0, 2)])


func _run() -> void:
	root.size = Vector2i(1280, 720)
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 90, 110)
	cam.look_at(Vector3.ZERO)
	cam.make_current()
	_cards()
	_rounds()
	_hits()
	await _wrecks()
	await _areas()
	await _relief()
	await _teardown()
	await _battle()
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("explosion_alignment_4183_check: %s (%d failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
