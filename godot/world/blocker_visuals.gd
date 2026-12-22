extends Node3D
# Filled set-piece hexes were in SOLID in both rule engines, but had no Godot
# props. These are presentation only; no playable or blocking hex changes.
const WR := preload("res://world/world_rocks.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const LIVING := preload("res://world/world_living.gd")
const WS := preload("res://world/world_shaders.gd")
const HT := preload("res://render/hull_table.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const HD := preload("res://world/hull_debris.gd")
const DEAD := preload("res://render/dead_wreck.gd")
# issue 2459 (Neon on PR 2462): a hole's one derelict is never longer than the longest drawn capital
static var HULK_HOLE_MAX_LEN: float = HT.hulk_hole_max_len()   # issue 2471: the size table owns it (a capital at most)
static var _wreck_mat: ShaderMaterial
static var _faction_wreck_mats: Dictionary[String, ShaderMaterial] = {}
# Issue 4256: hole hulk cuts made together for the board being built (hull code -> chunks); empty outside build()
static var _hulk_cuts: Dictionary = {}
static var hulk_batch_codes := 0   # how many distinct hulls the last build cut ahead of placement (checks read it)
static var hulk_extractions := 0   # how many times a hull's surfaces were built (checks read it)
static var hulk_stock := {}        # hull code -> A4P.hulk stock ({"scene", "paint"}) used instead of the installed hull (checks)
var visuals := {}   # hex key -> actual solid node, used by the coverage check
# Issue 4273: what a ship clears over each hex of a rock hole: hex key -> [{"pos", "yaw", "half"}], in this node's space. One rock
# stands over several hexes and hangs under none of them, so the flight boxes (battle_flight.gd _rock_boxes) come from here.
var flight_boxes := {}
var _rock_mats := {}   # "moon", "comet" or "" (the sector's own rock) -> this board's material for its solid holes


# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit)
static func clear_static() -> void:
	_wreck_mat = null
	_faction_wreck_mats.clear()
	_hulk_cuts.clear()
	Cover.dense.clear()
	Cover.skins.clear()
	Cover.patches.clear()
	hulk_stock.clear()

# Review-only station footprint, read from the real view. No live asset swap here:
# issue 373 requires the build sheet, scene gate and Ryan's look first. The main
# seven-cell terrain station is separate from station-kind holes elsewhere.
static func station_review_footprint(view: Dictionary, hw: Callable) -> Dictionary:
	var terrain: Dictionary = view.get("terrain", {})
	var cells: Array = []
	var centre := Vector3.ZERO
	var station = view.get("map", {}).get("station")
	if not station is Dictionary:
		return {}
	var seed_key := "%d,%d" % [int(station.q), int(station.r)]
	if terrain.get(seed_key) != "station":
		return {}
	var todo: Array = [seed_key]
	var seen := {seed_key: true}
	while not todo.is_empty():
		var key: String = str(todo.pop_back())
		var qr := key.split(",")
		var q := int(qr[0]); var r := int(qr[1])
		var p: Vector3 = hw.call(q, r)
		cells.append({"q": q, "r": r, "x": p.x, "z": p.z})
		centre += p
		for d in [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]:
			var next_key := "%d,%d" % [q + int(d[0]), r + int(d[1])]
			if terrain.get(next_key) == "station" and not seen.has(next_key):
				seen[next_key] = true
				todo.append(next_key)
	centre /= float(cells.size())
	# Read the cell spacing through the board's callable, never the old 14-unit prop.
	var origin: Vector3 = hw.call(int(station.q), int(station.r))
	var neighbour: Vector3 = hw.call(int(station.q) + 1, int(station.r))
	var radius := origin.distance_to(neighbour) / sqrt(3.0)
	return {"cells": cells, "centre": [centre.x, centre.y, centre.z], "hex_radius": radius}

# Issue 2471: every solid hex on the board, the one inventory the drawn rest pose reads (render/rest_pose.gd). A cell is
# solid when it belongs to a map hole (any kind: station, hulk, rock, moon, comet, deadstar) or its terrain kind is in
# the rules' BLOCKING table (passed in, so this keeps no list of its own). Returns [Vector2i(q, r)], each cell once.
static func solid_cells(view: Dictionary, blocking: Dictionary) -> Array:
	var seen := {}
	var map_v = view.get("map", {})
	if map_v is Dictionary:
		for hole in map_v.get("holes", []):
			for cell in hole.get("cells", []):
				seen[Vector2i(int(cell[0]), int(cell[1]))] = true
	var terrain = view.get("terrain", {})
	if terrain is Dictionary:
		for key in terrain:
			if bool(blocking.get(str(terrain[key]), false)):
				var qr := str(key).split(",")
				seen[Vector2i(int(qr[0]), int(qr[1]))] = true
	return seen.keys()

func build(view: Dictionary, hw: Callable) -> void:
	var rng := RandomNumberGenerator.new()
	# The board already has the world's seed and biome. Read them through the
	# supplied hex callable, without changing the rules view or its random stream.
	var board = hw.get_object()
	var info: Dictionary = board.WI if board != null and "WI" in board else {}
	var biome: Dictionary = info.get("biome", {}) if info.get("biome") is Dictionary else {}
	var rock_kind := str(biome.get("rock", "stone"))
	_rock_mats.clear()
	var bodies := {}   # hole kind -> how many the board has so far, so two moons of one battle are two different moonlets
	prefetch_hulk_cuts(view, hw, info, battle_factions(board))
	for hole in view.get("map", {}).get("holes", []):
		var kind := str(hole.get("kind", "asteroid"))
		var cells: Array = hole.get("cells", [])
		# issue 2459 (Ryan's Nov 30 playtest: one outpost repeated on every hex of a hole): a station or hulk hole of
		# more than one hex draws ONE station or hulk, sized to the hole and kept inside it, with debris on its other hexes
		if kind in ["station", "hulk"] and cells.size() > 1:
			one_piece(hole, kind, hw, info, biome, board)
			continue
		if kind not in ["hulk", "station", "deadstar"] and not cells.is_empty():
			bodies[kind] = int(bodies.get(kind, -1)) + 1
			rock_hole(cells, kind, hw, rock_kind, info, bodies[kind])
			continue
		for cell in cells:
			var p: Vector3 = hw.call(int(cell[0]), int(cell[1]))
			var key := "%d,%d" % [int(cell[0]), int(cell[1])]
			rng.seed = hash("%s|%s|%s" % [str(info.get("seed", 1763)), kind, key])
			if kind == "hulk":
				visuals[key] = hulk_fallback(self, p, rng)
			elif kind == "station":
				# issue 1767: station_T2 fitted inside its one hex at its best turn (A4P.best_bearing), no drifting debris
				var hex_r: float = p.distance_to(hw.call(int(cell[0]) + 1, int(cell[1]))) / sqrt(3.0)
				var station := A4P.station(14.0, hex_r, str(biome.get("station", "")), false, [Vector2.ZERO], hex_r, 0.0)
				if station != null:
					add_child(station)
					station.position = p + Vector3.UP * 3.0 * station.scale.x
					if bool(station.get_meta("station_outpost", false)):
						station.position = p + Vector3.UP * A4P.lift_outpost(station)
					station.rotation.y = float(station.get_meta("station_bearing", 0.0))
					visuals[key] = station
				else:
					visuals[key] = station_fallback(self, p)
			elif kind == "deadstar":
				# Do not cover the lens. The solid exclusion rim marks its rule footprint.
				visuals[key] = outline(self, p, Color(0.58, 0.39, 0.16), 0.25)
	# The station and planet models are protected in this batch. Show their exact
	# exclusion footprint with solid warm rims, including their otherwise empty edge hexes.
	for key in view.get("terrain", {}):
		var kind: String = view.terrain[key]
		if kind not in ["planet", "station"]: continue
		var qr: PackedStringArray = str(key).split(",")
		var p: Vector3 = hw.call(int(qr[0]), int(qr[1]))
		# Keep the real station model. Missing assets or uncovered edge cells
		# still need solid docking hardware, not just an exclusion outline.
		if kind == "station" and not solid_at(get_parent(), p):
			station_fallback(self, p)
		visuals[key] = outline(self, p, Color(0.48, 0.30, 0.13), 0.25, kind != "station")
	_hulk_cuts.clear()

# issue 2459: the hole's core, the hexes every step from its deepest hex (the one furthest from open space, ties to
# the one nearest the hole's middle, then the lowest key). Returns {"centre": [q, r], "depth": rings to open space,
# "core": [[q, r], ...] every hex within depth - 1 of the centre (all inside the hole, a full hexagon)}.
static func hole_core(cells: Array, hw: Callable) -> Dictionary:
	var inside := {}
	for c in cells:
		inside["%d,%d" % [int(c[0]), int(c[1])]] = [int(c[0]), int(c[1])]
	var depth := A4P.hole_depths(cells)
	var mid := Vector3.ZERO
	for k in inside:
		mid += hw.call(inside[k][0], inside[k][1])
	mid /= float(maxi(inside.size(), 1))
	var keys: Array = inside.keys()
	keys.sort()
	var best := ""
	for k in keys:
		if best == "" or int(depth.get(k, 1)) > int(depth.get(best, 1)):
			best = k
		elif int(depth.get(k, 1)) == int(depth.get(best, 1)):
			var pk: Vector3 = hw.call(inside[k][0], inside[k][1])
			var pb: Vector3 = hw.call(inside[best][0], inside[best][1])
			if pk.distance_to(mid) < pb.distance_to(mid) - 1e-4:
				best = k
	var cq: int = inside[best][0]
	var cr: int = inside[best][1]
	var rings := int(depth.get(best, 1))
	var core: Array = []
	for k in keys:
		var dq: int = inside[k][0] - cq
		var dr: int = inside[k][1] - cr
		if (absi(dq) + absi(dr) + absi(dq + dr)) / 2 <= rings - 1:
			core.append(inside[k])
	return {"centre": [cq, cr], "depth": rings, "core": core}


# issue 2459: one station or one hulk for a whole hole, at its core's centre and inside its core; the hole's other
# hexes get a loose debris scatter. Every hole hex still names a solid node in `visuals` (picking and flight boxes).
func one_piece(hole: Dictionary, kind: String, hw: Callable, info: Dictionary, biome: Dictionary, board) -> Node3D:
	var cells: Array = hole.get("cells", [])
	var core := hole_core(cells, hw)
	var cq: int = core["centre"][0]
	var cr: int = core["centre"][1]
	var c: Vector3 = hw.call(cq, cr)
	var spacing: float = c.distance_to(hw.call(cq + 1, cr))
	var hex_r := spacing / sqrt(3.0)
	var safe_r := core_inner_radius(int(core["depth"]), spacing)
	var rng := hole_rng(info, kind, cq, cr)
	var piece: Node3D = null
	if kind == "station":
		var rel: Array = []
		for cell in core["core"]:
			var p: Vector3 = hw.call(int(cell[0]), int(cell[1]))
			rel.append(Vector2(p.x - c.x, p.z - c.z))
		var st := A4P.station(14.0, safe_r, str(biome.get("station", "")), false, rel, hex_r, rng.randf() * TAU, true)
		if st != null:
			add_child(st)
			st.position = c + Vector3.UP * 3.0 * st.scale.x
			if bool(st.get_meta("station_outpost", false)):
				st.position = c + Vector3.UP * A4P.lift_outpost(st)
			st.rotation.y = float(st.get_meta("station_bearing", 0.0))
			piece = st
		else:
			piece = station_fallback(self, c)
	else:
		var code := A4P.pick_hulk(rng.randi(), battle_factions(board))
		var hulk := broken_hulk(code, rng)
		if hulk == null:
			hulk = hulk_fallback(self, c, rng, A4P.hulk_faction(code))
		else:
			add_child(hulk)
		hulk.name = "HoleHulk"
		if int(core["depth"]) == 1 and hulk.has_meta("hulk_chunks"):
			lay_along(hulk, cells, hw, rng)   # issue 4273: a hole with no round core holds its ship along the hexes it has
		else:
			hulk.transform = Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.3, 0.3), rng.randf() * TAU, rng.randf_range(-0.35, 0.35))), c)
			fit_inside(hulk, c, safe_r * 0.96, HULK_HOLE_MAX_LEN)
		piece = hulk
	piece.set_meta("hole_piece", kind)
	var cover := Cover.new(cells, hw)
	cover.add_node(piece, self)
	# the bare parts of the ship's own hexes take plates of its own kit
	var own := LIVING.faction_wreck_entries([A4P.hulk_faction(hole_hulk_code(cells, hw, info, battle_factions(board)))]) if kind == "hulk" else []
	if int(core["depth"]) == 1 and kind == "hulk":
		core["core"] = cells   # the whole hole is the ship's own wreckage
	var in_core := {}
	for cell in core["core"]:
		in_core["%d,%d" % [int(cell[0]), int(cell[1])]] = true
	for cell in cells:
		var key := "%d,%d" % [int(cell[0]), int(cell[1])]
		var cell_rng := RandomNumberGenerator.new()
		cell_rng.seed = hash("%s|%s|%s" % [str(info.get("seed", 1763)), kind, key])
		if in_core.has(key):
			visuals[key] = piece
			_fill_wreck(cover, key, null, own, battle_factions(board), cell_rng)
			continue
		visuals[key] = debris_scatter(self, hw.call(int(cell[0]), int(cell[1])), cell_rng, battle_factions(board), true)
		cover.add_node(visuals[key], self)
		_fill_wreck(cover, key, visuals[key], [], battle_factions(board), cell_rng)
	return piece


# Issue 4136 (note 005): a hole's one derelict is a hull blown into 3 to 5 pieces, not one whole ship scaled up. Where each
# piece starts, as shares of the hull's box (x runs along the hull). Uneven along it and off its centre line, so no two
# pieces match and no tear crosses square (RULEBOOK 6.5).
const HULK_SEEDS := [Vector3(0.10, 0.45, 0.40), Vector3(0.33, 0.60, 0.72), Vector3(0.46, 0.40, 0.22), Vector3(0.66, 0.52, 0.58),
	Vector3(0.91, 0.50, 0.44)]
const HULK_PIECES_MIN := 3
const HULK_TEAR := 0.035     # how far a torn edge waves, as a share of the hull's length
const HULK_SPREAD := 0.28    # how far each piece has moved out from the middle, as a share of where it started
const HULK_DRIFT := 0.045    # how far a piece has slid sideways, as a share of the length (half that up or down)
const HULK_TILT := 0.30      # the most a piece has turned from the ship's own line, in radians


# The broken derelict of one hull code at battle size, its pieces still in the ship's own order, or null when the hull is
# not built (the caller keeps its kit pile). Cut from the hull's own mesh by the board debris cutter, never from the
# exported gen/wreck pieces. The cut is the same every time for a hull, so the cutter's cache serves every later hole
# and battle; only the drift comes from `rng`.
static func broken_hulk(code: String, rng: RandomNumberGenerator) -> Node3D:
	var chunks: Array = _hulk_cuts.get(code, [])
	if not _hulk_cuts.has(code):   # outside a board build, or a hull that is not built
		var source := hulk_source(code)
		if source.is_empty():
			return null
		chunks = _cut_hulk(source)
	var fac := A4P.hulk_faction(code)
	var length := HULK_HOLE_MAX_LEN
	var root := Node3D.new()
	root.set_meta("hulk_faction", fac)
	root.set_meta("hulk_chunks", true)
	DEAD.tag(root)
	for cut: Dictionary in chunks:
		# build_mesh owns the piece and surface dictionaries it is given, and holes of one hull share this cut: each hole
		# takes its own copies, the geometry stays shared (as HD.cut_source hands out its cached pieces)
		var chunk: Dictionary = cut.duplicate()
		chunk["surfs"] = (cut["surfs"] as Array).map(func(sd: Dictionary) -> Dictionary: return sd.duplicate())
		var mesh := HD.build_mesh(chunk, DEAD.hulk_band(fac), 1.0)
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "HulkChunk%d" % root.get_child_count()
		mi.mesh = mesh
		mi.set_meta("footprint", Cover.points_of(chunk["surfs"]))
		DEAD.tag(mi)
		# turned about its own middle, then moved straight out, so the pieces keep the ship's order and still read as one hull
		var mid := mesh.get_aabb().get_center()
		var turn := Basis.from_euler(Vector3(rng.randf_range(-HULK_TILT, HULK_TILT), rng.randf_range(-HULK_TILT, HULK_TILT),
			rng.randf_range(-HULK_TILT, HULK_TILT) * 0.7))
		var slide := Vector3(0.0, rng.randf_range(-0.5, 0.5), rng.randf_range(-1.0, 1.0)) * HULK_DRIFT * length
		mi.transform = Transform3D(turn, mid + Vector3(mid.x, 0.0, mid.z) * HULK_SPREAD + slide - turn * mid)
		root.add_child(mi)
	if root.get_child_count() < HULK_PIECES_MIN:
		push_warning("%s cut into %d pieces, so the hole keeps its wreck pile." % [code, root.get_child_count()])
		root.free()
		return null
	return root


# The cutter's input for one hull code at hole size, or {} when the hull is not built.
static func hulk_source(code: String) -> Dictionary:
	var whole := A4P.hulk(code, hulk_stock.get(code, {}))
	if whole == null:
		return {}
	hulk_extractions += 1
	var source := {"faction": A4P.hulk_faction(code), "surfs": _hull_surfaces(whole, HULK_HOLE_MAX_LEN), "placeholder": false,
		"seeds": PackedVector3Array(HULK_SEEDS), "warp": _tear_waves(code)}
	whole.free()
	return source


# Issue 4256 (Playtest 7 note 003, "preparing the battle took a loooong time to load"): a board with hulk holes of two
# or more hulls cut them one after another, each a blocking pool task of a second or two on a cold cache. They are cut
# together now, one batch over the cut lanes, before the holes are placed. The chunks are the same as each hull's own
# cut (same source, same cutter and cache); only the wait is shared.
static func prefetch_hulk_cuts(view: Dictionary, hw: Callable, info: Dictionary, local: Array) -> void:
	_hulk_cuts.clear()
	hulk_batch_codes = 0
	var codes: Array[String] = []
	for hole in view.get("map", {}).get("holes", []):
		var cells: Array = hole.get("cells", [])
		if str(hole.get("kind", "")) != "hulk" or cells.size() <= 1:
			continue
		var code := hole_hulk_code(cells, hw, info, local)
		if code != "" and code not in codes:
			codes.append(code)
	# Astra review: each distinct hull's surfaces are built once, here, and its chunks serve every hole that draws it. That
	# holds for one hole, several holes of one hull and several hulls: placement (broken_hulk) only reads _hulk_cuts.
	var kept: Array[String] = []
	var sources: Array = []
	for code in codes:
		var source := hulk_source(code)
		if source.is_empty():
			continue
		kept.append(code)
		sources.append(source)
	var outs := cut_sources_batch(sources)
	for i in kept.size():
		_hulk_cuts[kept[i]] = outs[i]
	hulk_batch_codes = kept.size()


# The cut of several hull sources as one pool task over the cut lanes: out[i] is sources[i]'s chunks, the same chunks
# HD.cut_source gives that source alone. One source, or a caller off the main thread, takes the plain cut.
static func cut_sources_batch(sources: Array) -> Array:
	if sources.size() < 2 or not Thread.is_main_thread():
		return sources.map(_cut_hulk)
	var outs: Array = []
	for i in sources.size():
		outs.append([])
	load("res://fx/fx.gd")._watch_retired()   # the cut's owner arms the helper reaper first, as _cut_hulk does
	var run := func(i: int) -> void: (outs[i] as Array).append_array(HD.cut_source(sources[i], null, true))
	var task := WorkerThreadPool.add_task(func() -> void: HD.DEATH.run_load_batch(run, sources.size(), "hole hulk cut"),
		true, "hole hulk cuts")
	WorkerThreadPool.wait_for_task_completion(task)
	return outs


# The cut itself. A dense hull's first cut takes a second or two on one thread, so it runs as a pool task: only there does
# the cutter share its surfaces out over its helper lanes. The board waits for it; later holes of the same hull come from
# the cutter's cache.
static func _cut_hulk(source: Dictionary) -> Array:
	if not Thread.is_main_thread():
		return HD.cut_source(source)
	load("res://fx/fx.gd")._watch_retired()   # the cut's owner arms the helper reaper first, as world_living.gd does
	var out: Array = []
	var task := WorkerThreadPool.add_task(func() -> void: out.append_array(HD.cut_source(source, null, true)), true, "hole hulk cut")
	WorkerThreadPool.wait_for_task_completion(task)
	return out


# The waved tear for one hull, always the same for that hull (the cut cache keys on it).
static func _tear_waves(code: String) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("hole_hulk|" + code)
	return HD.DEATH._waves(rng, HULK_HOLE_MAX_LEN, HULK_HOLE_MAX_LEN * HULK_TEAR, 3)


# Every triangle surface under an unplaced hull, its pose measured from the hull's root and scaled from unit length.
static func _hull_surfaces(whole: Node3D, length: float) -> Array:
	var out: Array = []
	for mi: MeshInstance3D in whole.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var xf := mi.transform
		var p := mi.get_parent()
		while p != whole:
			if p is Node3D:
				xf = (p as Node3D).transform * xf
			p = p.get_parent()
		xf = Transform3D(Basis.from_scale(Vector3.ONE * length), Vector3.ZERO) * xf
		var built := mi.mesh as ArrayMesh   # a check's stand-in hull can be a plain box, always triangles
		for i in mi.mesh.get_surface_count():
			if built != null and built.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			out.append({"arrays": mi.mesh.surface_get_arrays(i), "xf": xf, "mat": mi.get_active_material(i),
				"fmt": built.surface_get_format(i) if built != null else 0})
	return out


# The radius of the largest circle inside a core hexagon of `depth` rings (depth 1 is one hex): one hex's inner radius,
# else the notch where two outer hexes meet, (1.5 * (depth - 1) + 0.5) corner radii from the centre (Neon on PR 2462).
static func core_inner_radius(depth: int, spacing: float) -> float:
	var hex_r := spacing / sqrt(3.0)
	return 0.5 * spacing if depth <= 1 else (1.5 * float(depth - 1) + 0.5) * hex_r


# the seeded stream of a hole's one piece; its first draw picks the hole's hulk (hole_hulk_code)
static func hole_rng(info: Dictionary, kind: String, cq: int, cr: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s|%s|one|%d,%d" % [str(info.get("seed", 1763)), kind, cq, cr])
	return rng


static func battle_factions(board) -> Array:
	return board.call("_battle_factions") if board != null and board is Object and board.has_method("_battle_factions") else []


# The hull code one_piece will draw for a multi-hex hulk hole, so the board can prefetch it (Neon on PR 2462).
static func hole_hulk_code(cells: Array, hw: Callable, info: Dictionary, local: Array) -> String:
	var core := hole_core(cells, hw)
	return A4P.pick_hulk(hole_rng(info, "hulk", int(core["centre"][0]), int(core["centre"][1])).randi(), local)


# Scale `node` (already placed and turned) about `centre` so its board footprint stays inside a circle of `radius` and
# its long side under `max_len`, and stand its middle a little above the plane like the board's own hulks (fit_hulk).
static func fit_inside(node: Node3D, centre: Vector3, radius: float, max_len := INF) -> void:
	var bounds := _bounds(node)
	if bounds.size == Vector3.ZERO:
		return
	var half := Vector2(bounds.size.x, bounds.size.z).length() * 0.5
	var factor := minf(radius / maxf(half, 0.01), max_len / maxf(maxf(bounds.size.x, bounds.size.z), 0.01))
	var relative := bounds.get_center() - node.global_position
	node.scale *= factor
	node.global_position = centre + Vector3.UP * 2.0 - relative * factor


static func _bounds(node: Node3D) -> AABB:
	var nodes: Array = [node]
	var bounds := AABB()
	var first := true
	while not nodes.is_empty():
		var part: Node = nodes.pop_back()
		if part is MeshInstance3D and part.mesh != null:
			var box: AABB = part.global_transform * part.mesh.get_aabb()
			bounds = box if first else bounds.merge(box)
			first = false
		for child in part.get_children(): nodes.append(child)
	return bounds


# issue 2459 + 1362: the loose wreck scatter round a hole's one station or hulk: five torn pieces matched to the
# battle's participating factions through the shared resolver (LIVING.resolve_debris_factions), using deterministic
# authored kit scraps for both populated and empty/unknown rosters. `solid` (issue 4136: a hole's outer hexes) packs a dark
# overlapping heap into the middle instead, so a hex that blocks a ship looks like it does; one_piece tops it up until it
# covers its hex (issue 4273).
static func debris_scatter(parent: Node3D, p: Vector3, rng: RandomNumberGenerator, factions: Array = [], solid := false) -> Node3D:
	var resolved := LIVING.resolve_debris_factions(factions)
	var faction_entries: Array = LIVING.faction_wreck_entries(resolved)
	var wreck_meshes := LIVING.wreck_pieces() if faction_entries.is_empty() else []
	var n := Node3D.new()
	n.name = "HoleDebris"
	n.set_meta("hole_debris", true)
	parent.add_child(n)
	n.position = p
	var phase := rng.randf() * TAU
	if solid:
		for i in 3:
			var angle := phase + i * TAU / 3.0
			var off := Vector3(cos(angle) * 1.9, rng.randf_range(0.2, 1.8), sin(angle) * 1.9)
			_lay_flat(_scatter_piece(n, _plates(faction_entries), wreck_meshes, off, rng.randf_range(5.0, 6.4), rng), off, rng)
		return n
	for i in 5:
		var angle := phase + i * TAU / 4.0 + rng.randf_range(-0.4, 0.4)
		var off := Vector3(rng.randf_range(-1.2, 1.2), rng.randf_range(0.0, 2.0), rng.randf_range(-1.2, 1.2)) if i == 0 else Vector3(cos(angle) * rng.randf_range(3.6, 5.2), rng.randf_range(-0.5, 2.0), sin(angle) * rng.randf_range(3.6, 5.2))
		var radius := rng.randf_range(3.0, 3.6) if i == 0 else rng.randf_range(1.6, 2.6)
		_scatter_piece(n, faction_entries, wreck_meshes, off, radius, rng, DEAD.SCRAP_BAND)
	return n


# One kit piece of a scatter in its own faction's paint, made cold (issue 4136): a small loose scrap may be a little
# lighter than a hulk (SCRAP_BAND), a piece of a solid heap may not.
static func _scatter_piece(n: Node3D, entries: Array, meshes: Array, off: Vector3, radius: float, rng: RandomNumberGenerator, band := FILL_BAND) -> MeshInstance3D:
	if entries.is_empty():
		return cluster_piece(n, meshes[rng.randi() % meshes.size()], _cold_plain(), off, radius, rng)
	var entry: Dictionary = entries[rng.randi() % entries.size()]
	var fac := String(entry["faction"])
	var mi := cluster_piece(n, entry["mesh"] as Mesh, null, off, radius, rng)
	mi.set_meta("wreck_faction", fac)
	DEAD.apply_to(mi, fac, band)
	return mi


static func wreck_material() -> ShaderMaterial:
	if _wreck_mat == null:
		# Solid blockers keep a fixed pose via tumble_clock = 0.0 on the shared WRECK_SHADER (no source mutation).
		_wreck_mat = ShaderMaterial.new()
		_wreck_mat.shader = preload("res://render/shader_keep.gd").of(LIVING.WRECK_SHADER.replace("%NOISE%", WS.NOISE))
		_wreck_mat.set_shader_parameter("tumble_clock", 0.0)
	return _wreck_mat


# What a plain wreck piece here wears (issue 4136): a cold copy. wreck_material() itself stays the field's exact shared shader.
static func _cold_plain() -> Material:
	return DEAD.cold_shared(wreck_material())


static func solid_at(node: Node3D, p: Vector3) -> bool:
	if node is MeshInstance3D and node.mesh != null:
		var bounds: AABB = node.global_transform * node.mesh.get_aabb()
		if p.x >= bounds.position.x and p.x <= bounds.end.x and p.z >= bounds.position.z and p.z <= bounds.end.z: return true
	for child in node.get_children():
		if child is Node3D and solid_at(child, p): return true
	return false

static func station_fallback(parent: Node3D, p: Vector3) -> Node3D:
	# Astra on PR 2462 (R492: no code-drawn shapes the player sees): with no station asset, or a station hex the station
	# does not cover, the hex gets torn docking wreckage from the one wreck piece source, not two code cylinders
	var node := Node3D.new()
	node.name = "StationDock"
	node.set_meta("station_dock", true)
	parent.add_child(node)
	node.position = p
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("dock|%.2f|%.2f" % [p.x, p.z])
	var pieces := LIVING.wreck_pieces()
	var phase := rng.randf() * TAU
	for i in 4:
		var angle := phase + i * TAU / 3.0
		var off := Vector3(0, 1.6, 0) if i == 0 else Vector3(cos(angle) * 3.8, rng.randf_range(0.6, 2.2), sin(angle) * 3.8)
		cluster_piece(node, pieces[rng.randi() % pieces.size()], _cold_plain(), off, 4.2 if i == 0 else rng.randf_range(2.4, 3.0), rng)
	return node

static func outline(parent: Node3D, p: Vector3, col: Color, width: float, _on_top := true, priority := 0) -> Node3D:
	var node := Node3D.new()
	node.name = "BlockedFootprint"
	parent.add_child(node)
	node.position = p + Vector3.UP * 0.5
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.emission_enabled = true
	# Issue 3111 run 2 (Artoo + Neon look review on PR 3161; Ryan Dec 11 polish): rims with alpha < 1 use real alpha
	# transparency with depth writes disabled and explicit render_priority so semi-transparent on-line rims layer
	# cleanly over perimeter area rims without depth-write or sorting artifacts; opaque terrain outlines stay unchanged.
	if col.a < 0.999:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mat.render_priority = priority
		mat.emission = col * (0.65 * col.a)
	else:
		mat.emission = col * 0.65
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Issue 1991: every rim lies on the grid, behind ships, stations and the Dead Star.
	# Keep the old on_top argument so both call forms still work.
	mat.no_depth_test = false
	for i in 6:
		var a := Vector3(cos(PI / 6.0 + i * TAU / 6.0), 0, sin(PI / 6.0 + i * TAU / 6.0)) * 9.6
		var b := Vector3(cos(PI / 6.0 + (i + 1) * TAU / 6.0), 0, sin(PI / 6.0 + (i + 1) * TAU / 6.0)) * 9.6
		var mi := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(width, width * 0.6, a.distance_to(b))
		mi.mesh = mesh
		mi.material_override = mat
		node.add_child(mi)
		mi.position = (a + b) * 0.5
		# Local-space aim (Muse review #86, Opus confirmed Nov 3): look_at_from_position works in
		# global space, so inside the tree it moved every segment to near the world origin.
		mi.basis = Basis.looking_at(b - mi.position, Vector3.UP, true)
	return node

# ---------------------------------------------------------------- issue 4273: a solid hole looks solid
# Ryan's Playtest 7 (#011, #021): a moon was a ring of small rocks, and the hexes a wreck did not reach were empty orange
# hatching. Now something stands over at least COVER_MIN of every hex of a moon, comet, asteroid, hulk or station hole, seen
# from above. The share is measured on the placed meshes and topped up where it falls short, so none of those hexes needs
# the board's hatching (render/board.gd _solid_hatch keeps it for the dead star and the planet's collar).
const COVER_MIN := 0.62
const MASS_MIN := 0.74           # an asteroid mass packs tighter: rock lies against rock, with no sky between
const WRECK_MIN := 0.68          # a cut hull is measured by points spread over it, which reads its torn edges a little wide
const FILL_MAX := 14             # the most pieces one hex's top up may take
const HOLE_OVERHANG := 0.8       # how far past the hole's own hexes a piece may lean, inside the gap every ship keeps


# What stands over each hex of one hole. 127 points a hex, each for an equal share of it: with 37 a filler rock set on one
# point counted for up to 1.7 times its size, and hexes called covered were under half so.
class Cover:
	const RINGS := 6
	const STEP := 10.0 / (RINGS + 0.5)
	const COUNT := 1 + 3 * RINGS * (RINGS + 1)
	const GRAIN := 0.7       # the small square one sample of a dense chunk stands for
	const DENSE := 12000     # triangles: past this a mesh is measured by points spread over it, not by its triangle tree
	var at := {}         # "q,r" -> the hex's centre
	var open := {}       # "q,r" -> PackedVector3Array, the points nothing stands over yet
	var outside: Array[Vector3] = []   # the centres of the hexes round the hole
	static var dense: Dictionary[String, PackedVector3Array] = {}   # mesh path -> the points it is measured with
	var used: Array[Vector3] = []      # where a filler already went: it is not tried again
	var rocks: Array = []              # [the mesh node, its rock's name] of everything stood in the hole
	# What a ship clears over each hex: the hexagon itself up to its highest rock, as three crossed boxes, and for every side
	# rock leans out over, that part in boxes of its own, one up at the plane and one for what only a deep keel meets. A ship
	# at rest keeps out of the hexagon, so it is lifted only by rock that is there. One upright box a hex put its corners in
	# the open hexes and lifted up to 58 of 100 parked ships.
	const EDGE := 8.660254   # the middle of a hex to its side
	const DEEP := -6.5       # no hull's keel reaches this far under the plane
	const KEEL := -2.5       # and only a cruiser's or a bigger ship's reaches this far
	const AIR := 0.02        # round what leans out, which is measured by every vertex drawn
	const SEAM := 0.0005     # round the hexagon itself: a vertex right on a side is a rounding away from being in neither box
	const AIR_UP := 1.5      # over what stands inside, measured by the light mesh: its thin tips fall short, and height is free there
	const PATCHES := 5.0     # along each side of a rock: only the patches that reach past a side are read point by point
	static var skins: Dictionary[String, PackedVector3Array] = {}   # a light mesh -> its vertices
	static var patches: Dictionary[String, Array] = {}              # a rock as drawn -> [the box of a patch, its vertices]
	var top := PackedFloat32Array()                              # by hex
	var hexes_at: Dictionary[Vector2i, PackedInt32Array] = {}    # a unit square of the board -> the hexes a point there may be in
	var sides: Array = []    # the hole's open sides: {"hex", "side", "to" its own space, "rivals" there, "parts" [up, deep] AABBs}

	func _init(cells: Array, hw: Callable) -> void:
		for cell in cells:
			at["%d,%d" % [int(cell[0]), int(cell[1])]] = hw.call(int(cell[0]), int(cell[1]))
		var seen := {}
		for cell in cells:
			var q := int(cell[0])
			var r := int(cell[1])
			for d in [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]:
				var key := "%d,%d" % [q + d[0], r + d[1]]
				if not at.has(key) and not seen.has(key):
					seen[key] = true
					outside.append(hw.call(q + d[0], r + d[1]))
			var pts := PackedVector3Array()
			var c: Vector3 = at["%d,%d" % [q, r]]
			for i in range(-RINGS, RINGS + 1):
				for j in range(-RINGS, RINGS + 1):
					if absi(i + j) <= RINGS:
						pts.append(c + Vector3(STEP * 0.8660254 * i, 0.0, STEP * (0.5 * i + j)))
			open["%d,%d" % [q, r]] = pts

	func share(key: String) -> float:
		return 1.0 - (open[key] as PackedVector3Array).size() / float(COUNT)

	# enough of the hex, and its middle, where a ship would stand
	func done(key: String, enough := COVER_MIN) -> bool:
		return share(key) >= enough and not (open[key] as PackedVector3Array).has(at[key])

	# Everything drawn under `node`, a descendant of `root`; `root` stands on the board's own origin.
	func add_node(node: Node3D, root: Node3D) -> void:
		var meshes: Array = node.find_children("*", "MeshInstance3D", true, false)
		if node is MeshInstance3D:
			meshes.append(node)
		for mi: MeshInstance3D in meshes:
			var xf := mi.transform
			var up := mi.get_parent()
			while up != null and up != root:
				if up is Node3D:
					xf = (up as Node3D).transform * xf
				up = up.get_parent()
			if mi.has_meta("footprint"):
				add_points(mi.get_meta("footprint"), xf)
			else:
				add(mi.mesh, xf)

	# a dense cut chunk, by the points spread over it: one lies in the same small square as each point it covers
	func add_points(points: PackedVector3Array, xf: Transform3D) -> void:
		var got := {}
		for p in points:
			var w := xf * p
			got[Vector2i(roundi(w.x / GRAIN), roundi(w.z / GRAIN))] = true
		for key in open:
			var left := PackedVector3Array()
			for p: Vector3 in open[key]:
				if not got.has(Vector2i(roundi(p.x / GRAIN), roundi(p.z / GRAIN))):
					left.append(p)
			open[key] = left

	func add(mesh: Mesh, xf: Transform3D) -> void:
		if mesh == null or is_zero_approx(xf.basis.determinant()):
			return
		var box := xf * mesh.get_aabb()
		if _triangles(mesh) > DENSE:   # a station part
			add_points(_dense_points(mesh), xf)
			return
		var tris := mesh.generate_triangle_mesh()
		if tris == null:
			return
		var inv := xf.affine_inverse()
		for key in open:
			var c: Vector3 = at[key]
			if box.position.x > c.x + 10.0 or box.end.x < c.x - 10.0 or box.position.z > c.z + 10.0 or box.end.z < c.z - 10.0:
				continue
			var left := PackedVector3Array()
			for p: Vector3 in open[key]:
				if p.x < box.position.x or p.x > box.end.x or p.z < box.position.z or p.z > box.end.z \
						or tris.intersect_segment(inv * Vector3(p.x, box.end.y + 1.0, p.z), inv * Vector3(p.x, box.position.y - 1.0, p.z)).is_empty():
					left.append(p)
			open[key] = left

	# A few thousand points spread over a dense mesh. A cut chunk gives the cutter's own arrays, so a
	# board build never reads a dense hull back from the graphics card or builds its triangle tree (up to 0.75 s a hull).
	const FOOTPRINT_TRIS := 700
	static func points_of(surfs: Array) -> PackedVector3Array:
		var out := PackedVector3Array()
		var total := 0
		for sd: Dictionary in surfs:
			var idx = sd["arrays"][Mesh.ARRAY_INDEX]
			total += ((idx as PackedInt32Array).size() if idx is PackedInt32Array else (sd["arrays"][Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		var stride := maxi(1, total / FOOTPRINT_TRIS)
		for sd: Dictionary in surfs:
			var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			var idx = sd["arrays"][Mesh.ARRAY_INDEX]
			var tris: int = ((idx as PackedInt32Array).size() if idx is PackedInt32Array else v.size()) / 3
			for t in range(0, tris, stride):
				var a := v[idx[t * 3] if idx is PackedInt32Array else t * 3]
				var b := v[idx[t * 3 + 1] if idx is PackedInt32Array else t * 3 + 1]
				var c := v[idx[t * 3 + 2] if idx is PackedInt32Array else t * 3 + 2]
				out.append((a + b + c) / 3.0)
				out.append((a + b) * 0.5)
				out.append((b + c) * 0.5)
				out.append((c + a) * 0.5)
		return out

	# Read back once a session: the outpost is one mesh of 200,000 triangles. Kept by its path, so the mesh itself is not.
	static func _dense_points(mesh: Mesh) -> PackedVector3Array:
		if mesh.resource_path != "" and dense.has(mesh.resource_path):
			return dense[mesh.resource_path]
		var surfs: Array = []
		for i in mesh.get_surface_count():
			surfs.append({"arrays": mesh.surface_get_arrays(i)})
		var points := points_of(surfs)
		if mesh.resource_path != "":
			dense[mesh.resource_path] = points
		return points

	static func _triangles(mesh: Mesh) -> int:
		var n := 0
		if mesh is ArrayMesh:
			for i in mesh.get_surface_count():
				n += maxi((mesh as ArrayMesh).surface_get_array_index_len(i), (mesh as ArrayMesh).surface_get_array_len(i)) / 3
		return n

	# Every side of a hole hex with an open hex past it, each with a space of its own: x out through the side from the hex's
	# middle, z along it. `rivals` are the hole's other hexes beside the same open hex, which may be the nearer to a point there.
	func _find_sides() -> void:
		var centres: Array = at.values()
		top.resize(centres.size())
		top.fill(-INF)
		for hex in centres.size():
			for side in 6:
				var pose := Transform3D(Basis(Vector3.UP, _side_yaw(side)), centres[hex])
				var past := pose * Vector3(EDGE * 2.0, 0.0, 0.0)
				if centres.any(func(c: Vector3) -> bool: return c.distance_to(past) < EDGE):
					continue
				var to := pose.affine_inverse()
				var rivals := PackedVector3Array()
				for c: Vector3 in centres:
					if c != centres[hex] and c.distance_to(past) < EDGE * 2.5:
						rivals.append(to * c)
				sides.append({"hex": hex, "side": side, "to": to, "rivals": rivals, "parts": [null, null]})

	# One rock as it stands, for the boxes a ship clears: `light` are the points that say how high it goes over each hex,
	# `drawn` every vertex of it in patches and `box` its mesh box, all in the mesh's own space.
	func add_rock(pose: Transform3D, box: AABB, light: PackedVector3Array, drawn: Array) -> void:
		if top.is_empty():
			_find_sides()
		for p in pose * light:
			var square := Vector2i(floori(p.x), floori(p.z))
			if not hexes_at.has(square):
				hexes_at[square] = _hexes_at(square)
			for i in hexes_at[square]:
				if p.y > top[i]:
					top[i] = p.y
		for s: Dictionary in sides:
			var there: Transform3D = s["to"] * pose
			if not _is_past(there * box):
				continue
			for patch in drawn:
				if not _is_past(there * (patch[0] as AABB)):
					continue
				for p: Vector3 in there * (patch[1] as PackedVector3Array):
					if p.x > EDGE and p.y > DEEP and absf(p.z) <= p.x * 0.57736 and _is_own(p, s["rivals"]):
						var part := int(p.y < KEEL)
						s["parts"][part] = AABB(p, Vector3.ZERO) if s["parts"][part] == null else (s["parts"][part] as AABB).expand(p)

	# whether anything in a box, in a side's own space, could stand past that side and between its two corners' rays
	static func _is_past(box: AABB) -> bool:
		var wide := box.end.x * 0.57736
		return box.end.x > EDGE and box.position.z <= wide and box.end.z >= -wide

	# as near this hex's middle as any other's, or as good as
	static func _is_own(p: Vector3, rivals: PackedVector3Array) -> bool:
		for c in rivals:
			if Vector2(p.x - c.x, p.z - c.z).length_squared() < p.x * p.x + p.z * p.z - 0.01:
				return false
		return true

	# rock at the line between two hexes counts for both
	func _hexes_at(square: Vector2i) -> PackedInt32Array:
		var middle := Vector3(square.x + 0.5, 0.0, square.y + 0.5)
		var near := INF
		for c: Vector3 in at.values():
			near = minf(near, c.distance_to(middle))
		var out := PackedInt32Array()
		var i := 0
		for c: Vector3 in at.values():
			if c.distance_to(middle) < near + 1.5:   # more than a square across
				out.append(i)
			i += 1
		return out

	func flight_boxes(key: String) -> Array:
		var out: Array = []
		var hex: int = at.keys().find(key)
		if top.is_empty() or is_inf(top[hex]):
			return out
		for i in 3:
			out.append(_flight_box(at[key], i * 2, AABB(Vector3(-EDGE, DEEP, -5.0), Vector3(EDGE * 2.0, top[hex] + AIR_UP - DEEP, 10.0)).grow(SEAM)))
		for s: Dictionary in sides:
			for part in s["parts"]:
				if s["hex"] == hex and part != null:
					out.append(_flight_box(at[key], s["side"], (part as AABB).grow(AIR)))
		return out

	# the turn that runs a box's own x out to a side of the hex
	static func _side_yaw(side: int) -> float:
		return -PI / 3.0 * (side / 2) + PI * (side % 2)

	static func _flight_box(middle: Vector3, side: int, box: AABB) -> Dictionary:
		var yaw := _side_yaw(side)
		return {"pos": middle + Basis(Vector3.UP, yaw) * box.get_center(), "yaw": yaw, "half": box.size * 0.5}

	static func _vertices(mesh: Mesh) -> PackedVector3Array:
		var all := PackedVector3Array()
		for i in mesh.get_surface_count():
			all.append_array(mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX])
		return all

	# Both are read back once a session.
	static func skin_of(mesh_name: String) -> PackedVector3Array:
		if not skins.has(mesh_name):
			skins[mesh_name] = _vertices(WR.mesh(mesh_name))
		return skins[mesh_name]

	static func patches_of(mesh_name: String) -> Array:
		if not patches.has(mesh_name):
			var box: AABB = WR.mesh(mesh_name).get_aabb()
			var step := box.size / PATCHES
			var by_place: Dictionary[Vector3i, PackedVector3Array] = {}
			for p in _vertices(WR.mesh(mesh_name)):
				var place := Vector3i((p - box.position) / step)
				if not by_place.has(place):
					by_place[place] = PackedVector3Array()
				by_place[place].append(p)
			patches[mesh_name] = by_place.keys().map(func(place: Vector3i) -> Array:
				return [AABB(box.position + step * Vector3(place), step).grow(0.001), by_place[place]])
		return patches[mesh_name]

	# how large a round piece at `p` may be before it leans past the hole
	func room(p: Vector3) -> float:
		var best := INF
		for c in outside:
			best = minf(best, Vector2(p.x - c.x, p.z - c.z).length() - 8.660254)
		return best + HOLE_OVERHANG

	# Where a piece of up to `want` covers the most of what is still bare in the hex, and how large it may be there:
	# [place, radius]. One bare point in three is tried; a place near an earlier piece's counts for less.
	func seat(key: String, want: float) -> Array:
		var pts: PackedVector3Array = open[key]
		var best := [at[key], minf(want, room(at[key]))]
		var score := -INF
		for i in range(0, pts.size(), 3):
			var p := pts[i]
			var radius := minf(want, room(p))
			var reach := radius * radius * 0.55   # a rock fills about this much of its circle
			var s := 6.0 * int(p.distance_squared_to(at[key]) < reach)
			for other in pts:
				s += int(p.distance_squared_to(other) < reach)
			for u in used:
				s -= 12.0 * int(u.distance_squared_to(p) < 4.0)
			if s > score:
				score = s
				best = [p, radius]
		used.append(best[0])
		return best


# One solid rock hole: the moonlet, the comet nucleus or the asteroid mass that fills it, and the boulders that carry it out
# to the hexes it does not reach. Each hex keeps its own node with only its own boulders under it, and its own flight boxes for
# whatever stands there, so a ship beside a moon clears the part of it in that hex and not the whole body.
func rock_hole(cells: Array, kind: String, hw: Callable, rock_kind: String, info: Dictionary, index: int) -> void:
	var rng := hole_rng(info, kind, int(cells[0][0]), int(cells[0][1]))
	var cover := Cover.new(cells, hw)
	var body := kind if WR.BODIES.has(kind) else ""
	if body != "":
		var names: Array = WR.BODIES[body]
		_place_body(cover, body, str(names[(absi(hash(str(info.get("seed", 1763)))) + index) % names.size()]), rock_kind, rng)
	else:
		_place_boulders(cover, kind, rock_kind, rng)
	var deck: Array = []
	var scans := WR.names_for(rock_kind)
	var enough := MASS_MIN if body == "" else COVER_MIN
	for cell in cells:
		var key := "%d,%d" % [int(cell[0]), int(cell[1])]
		var node := Node3D.new()
		node.name = "Blocker_" + kind
		add_child(node)
		node.position = cover.at[key]
		visuals[key] = node
		var step := 0
		while step < FILL_MAX and not cover.done(key, enough):
			if deck.is_empty():
				deck = _boulder_deck(body, rng)
			# large first, then smaller: a hex is never the same few sizes in the same places
			var want := rng.randf_range(7.4, 9.6) if step == 0 else rng.randf_range(4.8, 7.4) if step < 3 else rng.randf_range(3.2, 4.8)
			var seat := cover.seat(key, want)
			var lift := rng.randf_range(-2.6, 2.6) if body == "" else rng.randf_range(-2.0, 1.4)
			# every other hex of a mass leads with one of the belt's own scanned rocks, so the mass and the belt are one stone
			var from: Array = scans if body == "" and step == 0 and visuals.size() % 2 == 0 else [deck.pop_back()]
			_boulder(node, cover, str(from[rng.randi() % from.size()]), body, rock_kind, (seat[0] as Vector3) + Vector3.UP * lift, seat[1], rng, step > 0)
			step += 1
		if body == "" and rng.randf() < 0.5:   # a loose chip here and there, over the mass
			var seat := cover.seat(key, rng.randf_range(1.3, 2.2))
			_boulder(node, cover, str(_boulder_deck("comet", rng)[0]) + "_lo", body, rock_kind, (seat[0] as Vector3) + Vector3.UP * rng.randf_range(3.0, 6.0), seat[1], rng)
	# last, when every rock is where it stays: a hero boulder is sunk after it is stood, and a later hex's rock leans over an earlier one
	for rock in cover.rocks:
		var mi: MeshInstance3D = rock[0]
		var pose := mi.transform if mi.get_parent() == self else (mi.get_parent() as Node3D).transform * mi.transform
		var light: String = rock[1] + "_lo"
		cover.add_rock(pose, mi.mesh.get_aabb(), Cover.skin_of(light) if WR.has_mesh(light) else Cover._dense_points(mi.mesh), Cover.patches_of(rock[1]))
	for key in cover.at:
		flight_boxes[key] = cover.flight_boxes(key)


# The families a hole's boulders come from, one name of each in a shuffled order, so neighbours are never one shape.
static func _boulder_deck(body: String, rng: RandomNumberGenerator) -> Array:
	var deck: Array = []
	# broken rock first: only one in seven is a round one
	for fam in (["slab", "fragment", "shard", "fragment", "slab", "binary", "rubble"] if body == "" else ["rubble", "fragment", "slab"]):
		var names := WR.family_names([fam])
		if not names.is_empty():
			deck.append(names[rng.randi() % names.size()])
	for i in range(deck.size() - 1, 0, -1):
		var j := rng.randi() % (i + 1)
		var keep = deck[i]
		deck[i] = deck[j]
		deck[j] = keep
	return deck if not deck.is_empty() else ["fallback_boulder"]


func _rock_mat(body: String, rock_kind: String) -> ShaderMaterial:
	if not _rock_mats.has(body):
		var m := WR.body_material(body, rock_kind, {"haze_max": 0.0})
		m.set_shader_parameter("lift", 1.2)
		m.set_shader_parameter("amb", 0.65)
		_rock_mats[body] = m
	return _rock_mats[body]


# One rock mesh at `pose` (in this node's space), drawn under `parent` and counted in the hole's cover.
func _stand(parent: Node3D, cover: Cover, mesh_name: String, body: String, rock_kind: String, pose: Transform3D) -> MeshInstance3D:
	var mesh := WR.mesh(mesh_name)
	var mi := MeshInstance3D.new()
	mi.name = mesh_name
	mi.mesh = mesh
	mi.material_override = _rock_mat(body, rock_kind)
	mi.transform = Transform3D(Basis.IDENTITY, -parent.position) * pose if parent != self else pose
	parent.add_child(mi)
	var box := mesh.get_aabb()
	mi.set_instance_shader_parameter("rock_radius", box.position.abs().max(box.end.abs()).length())
	mi.set_instance_shader_parameter("rock_ext", box.size)
	cover.add(WR.footprint_mesh(mesh_name), pose)
	cover.rocks.append([mi, mesh_name])
	return mi


# A boulder squeezed the way its kind is (WR.KINDS shape), its box inside a circle of `radius` round `at` seen from above. It
# turns freely, or with `broad` leans at most half a radian off its broad side, so a slab never fills a gap edge on.
func _boulder(parent: Node3D, cover: Cover, mesh_name: String, body: String, rock_kind: String, at: Vector3, radius: float, rng: RandomNumberGenerator, broad := false) -> MeshInstance3D:
	var box := WR.mesh(mesh_name).get_aabb()
	var shape := 0.0 if body != "" else float((WR.KINDS[rock_kind if WR.KINDS.has(rock_kind) else "stone"] as Dictionary)["shape"])
	var turn := Basis(Quaternion(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn()).normalized())
	if broad:
		turn = Basis.from_euler(Vector3(rng.randf_range(-0.5, 0.5), rng.randf() * TAU, rng.randf_range(-0.5, 0.5))) * _broad_up(box.size)
	turn *= WR.Batch._scorch_shape(box.size, shape, rng.randf())
	turn = turn.scaled(Vector3.ONE * (radius / _reach(turn, box.size)))
	return _stand(parent, cover, mesh_name, body, rock_kind, Transform3D(turn, at - turn * box.get_center()))


# the turn that puts a box's shortest side upright
static func _broad_up(size: Vector3) -> Basis:
	match size.min_axis_index():
		Vector3.AXIS_X: return Basis(Vector3.BACK, PI * 0.5)
		Vector3.AXIS_Z: return Basis(Vector3.RIGHT, PI * 0.5)
	return Basis.IDENTITY


# how far a turned box reaches from its middle, seen from above
static func _reach(turn: Basis, size: Vector3) -> float:
	var out := 0.01
	for i in 4:
		var c := turn * (size * 0.5 * Vector3(1.0, 1.0 if i & 1 else -1.0, 1.0 if i & 2 else -1.0))
		out = maxf(out, Vector2(c.x, c.z).length())
	return out


# An asteroid mass: one to three large scanned boulders across the hole, each a different size and height and none on the
# middle of a hex, for the smaller rocks to pile against.
func _place_boulders(cover: Cover, kind: String, rock_kind: String, rng: RandomNumberGenerator) -> void:
	var names := WR.names_for(rock_kind)
	var n := cover.at.size()
	var spots: Array = []
	for a in cover.at.values():
		for b in cover.at.values():
			if a != b and (a as Vector3).distance_to(b) < 18.0:
				spots.append((a as Vector3).lerp(b, rng.randf_range(0.28, 0.5)))
	if spots.is_empty():
		spots = cover.at.values()
	var used: Array = []
	var first := rng.randi() % names.size()
	for i in (1 if n <= 3 else (2 if n < 12 else 3)):
		var want: float = rng.randf_range(12.0, 14.5) if i == 0 else rng.randf_range(8.6, 11.0)
		var best: Vector3 = spots[0]
		var score := -INF
		for p: Vector3 in spots:
			var apart := 19.0   # far enough to be two summits, near enough to be one mass
			for u: Vector3 in used:
				apart = minf(apart, u.distance_to(p))
			var s := minf(cover.room(p), want) * 2.0 + apart + rng.randf() * 4.0
			if s > score:
				score = s
				best = p
		used.append(best)
		var radius := minf(want, cover.room(best) + 1.5)
		var mi := _boulder(self, cover, str(names[(first + i) % names.size()]), "", rock_kind, best, radius * 1.25, rng)
		var box := mi.transform * mi.mesh.get_aabb()
		mi.position.y += (rng.randf_range(8.5, 11.0) if i == 0 else rng.randf_range(5.0, 8.0)) - box.end.y   # its top; the rest sinks below the board
		mi.set_meta("hole_body", kind)


# The one body of a moon or comet hole: turned, sized and placed so its outline takes in as much of the hole as it can
# without leaning far over the hexes round it. Its foot is under the board and its top stands at about a ship's height.
func _place_body(cover: Cover, body: String, mesh_name: String, rock_kind: String, rng: RandomNumberGenerator) -> void:
	var box := WR.mesh(mesh_name).get_aabb()
	var wide := box.size.z / maxf(box.size.x, 0.01)
	var fit := _fit_ellipse(cover, wide, minf(1.0, wide * (1.35 if body == "moon" else 1.2)))
	var a: float = fit["a"]
	var tall := box.size.y * 0.5 * a / maxf(box.size.x * 0.5, 0.01) * (0.8 if body == "moon" else 0.95)
	var yaw: float = fit["yaw"] + (PI if rng.randf() < 0.5 else 0.0)
	var turn := Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(a, tall, fit["b"]) / (box.size * 0.5))
	var top := clampf(6.2 + 0.16 * a, 7.5, 13.0)
	var at: Vector3 = fit["at"] + Vector3.UP * (top - tall)
	var mi := _stand(self, cover, mesh_name, body, rock_kind, Transform3D(turn, at - turn * box.get_center()))
	mi.set_meta("hole_body", body)


# The ellipse over the most of the hole's points: {"at", "yaw", "a", "b"}, b / a between `lo` and `hi`.
static func _fit_ellipse(cover: Cover, lo: float, hi: float) -> Dictionary:
	var mid := Vector3.ZERO
	var points := PackedVector3Array()
	for key in cover.at:
		mid += cover.at[key]
		var open: PackedVector3Array = cover.open[key]
		for i in range(0, open.size(), 3):
			points.append(open[i])
	mid /= float(cover.at.size())
	var places: Array[Vector3] = [mid]
	if cover.at.size() <= 7:
		for c: Vector3 in cover.at.values():
			places.append(mid.lerp(c, 0.22))
	var middles := places.size()
	places.append_array(cover.at.values())   # for a hole round an open hex: its middle is no place to stand
	var best := {"at": mid, "yaw": 0.0, "a": 8.0, "b": 8.0 * hi, "score": 0.0}
	for n in places.size():
		if n >= middles and best["score"] > 0.0:
			break
		var place := places[n]
		for k in 6:
			var yaw := PI * k / 6.0
			var along := Vector2(cos(yaw), -sin(yaw))   # where Basis(UP, yaw) takes the body's long axis
			for ratio in [lo, hi]:
				# the largest one that keeps 6.6 from every outside hex's centre, two units into a hex no ship's hull fills
				var a := 60.0
				for c in cover.outside:
					var d := Vector2(c.x - place.x, c.z - place.z)
					if d.length() <= 6.6:   # over an open hex's middle: no room, and nothing to divide by
						a = 0.0
						break
					var x := absf(d.dot(along))
					var z := absf(d.dot(along.orthogonal()))
					a = minf(a, Vector2(x, z / ratio).length() * (1.0 - 6.6 / d.length()))
				var got := 0
				for p in points:
					var d := Vector2(p.x - place.x, p.z - place.z)
					got += int(Vector2(d.dot(along), d.dot(along.orthogonal()) / ratio).length() <= a)
				if got > best["score"]:
					best = {"at": place, "yaw": yaw, "a": a, "b": a * ratio, "score": got}
	return best


# A hulk hole with no round core (two to four hexes, or a thin chain): the broken ship lies along the hole's longest row of
# hexes, its pieces end to end in the ship's own order. With hexes beside that row, the end piece nearest to them has broken
# off and lies there. One scale for every piece, the largest that keeps each piece's box inside the hole.
static func lay_along(hulk: Node3D, cells: Array, hw: Callable, rng: RandomNumberGenerator) -> void:
	var at := {}
	for cell in cells:
		at[Vector2i(int(cell[0]), int(cell[1]))] = hw.call(int(cell[0]), int(cell[1]))
	var row: Array = []
	for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1)]:
		for c: Vector2i in at:
			if at.has(c - d):
				continue
			var run: Array = []
			while at.has(c):
				run.append(c)
				c += d
			if run.size() > row.size():
				row = run
	var flat: Array = at.values().map(func(p: Vector3) -> Vector2: return Vector2(p.x, p.z))
	var spacing: float = (hw.call(0, 0) as Vector3).distance_to(hw.call(1, 0))
	var from: Vector3 = at[row[0]]
	var to: Vector3 = at[row[-1]]
	var along := (to - from).normalized() if row.size() > 1 else Vector3.RIGHT
	var span := from.distance_to(to) + spacing * 0.92
	var side: Array = at.keys().filter(func(c: Vector2i) -> bool: return c not in row)
	var parts: Array = hulk.get_children()
	var beside: MeshInstance3D = null
	if not side.is_empty() and parts.size() > HULK_PIECES_MIN:
		var lean: float = (at[side[0]] - (from + to) * 0.5).dot(along)
		beside = parts.pop_back() if lean > 0.0 else parts.pop_front()
	var turns: Array[Basis] = []
	var total := 0.0
	for part: MeshInstance3D in parts:
		var turn := Basis.from_euler(Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.16, 0.16), rng.randf_range(-0.12, 0.12)))
		turns.append(turn)
		total += (Transform3D(turn, Vector3.ZERO) * part.mesh.get_aabb()).size.x
	hulk.transform = Transform3D(Basis(Vector3.UP, atan2(-along.z, along.x)), (from + to) * 0.5)
	var drift: Array = parts.map(func(_p): return Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.8, 1.6)))
	var twist := rng.randf_range(0.5, 1.1) * (1.0 if rng.randf() < 0.5 else -1.0)
	var k := minf(1.0, span / maxf(total * 0.96, 0.01))
	for attempt in 30:
		var gap := clampf((span - total * k) / maxf(parts.size() - 1, 1.0), -0.04 * total * k, 4.0)
		var x := -(total * k + gap * (parts.size() - 1)) * 0.5
		for i in parts.size():
			var part := parts[i] as MeshInstance3D
			var basis := turns[i].scaled(Vector3.ONE * k)
			var box := Transform3D(basis, Vector3.ZERO) * part.mesh.get_aabb()
			part.transform = Transform3D(basis, Vector3(x + box.size.x * 0.5, 1.2 + drift[i].y, drift[i].x) - box.get_center())
			x += box.size.x + gap
		if beside != null:
			var basis := Basis.from_euler(Vector3(0.15, twist, 0.1)).scaled(Vector3.ONE * k)
			var home: Vector3 = hulk.transform.affine_inverse() * (at[side[0]] as Vector3)
			beside.transform = Transform3D(basis, home + Vector3.UP * 0.8 - basis * beside.mesh.get_aabb().get_center())
		if hulk.get_children().all(func(p: MeshInstance3D) -> bool: return _box_in(hulk.transform * p.transform, p.mesh.get_aabb(), flat, spacing / sqrt(3.0))):
			break
		k *= 0.95


static func _box_in(pose: Transform3D, box: AABB, flat: Array, hex_r: float) -> bool:
	for i in 8:
		var w := pose * box.get_endpoint(i)
		if not A4P.in_cells(Vector2(w.x, w.z), flat, hex_r):
			return false
	return true


# Torn plates laid over the bare part of one hex of a hulk or station hole until it is covered: under `heap` when the hex has
# one, else in a node of their own. They come from the derelict's own kit (`own`), or the battle's fleets', and stay as dark
# as the burnt hull (FILL_BAND: the kit's pale plates at the top of the hulk band drew the eye off the ship itself).
const FILL_BAND := Vector2(0.005, 0.018)


func _fill_wreck(cover: Cover, key: String, heap: Node3D, own: Array, factions: Array, rng: RandomNumberGenerator) -> void:
	if cover.done(key, WRECK_MIN):
		return
	var entries: Array = own if not own.is_empty() else LIVING.faction_wreck_entries(LIVING.resolve_debris_factions(factions))
	var plain := LIVING.wreck_pieces() if entries.is_empty() else []
	var plates := _plates(entries)
	if heap == null:
		heap = Node3D.new()
		heap.name = "HoleFill"
		heap.set_meta("wreck_piece", "hole fill")   # takes the board props' front fill (render/look_rim.gd)
		add_child(heap)
		heap.position = cover.at[key]
	for step in FILL_MAX:
		var seat := cover.seat(key, rng.randf_range(5.6, 7.4) if step < 3 else rng.randf_range(3.6, 5.2))
		var off: Vector3 = seat[0] - heap.position + Vector3.UP * rng.randf_range(-1.6, 1.8)
		var mi := _scatter_piece(heap, entries if step == 3 else plates, plain, off, seat[1], rng)
		_lay_flat(mi, off, rng)
		cover.add(mi.mesh, heap.transform * mi.transform)
		if cover.done(key, WRECK_MIN):
			return


# A kit without its thickest piece: that one is a whole drum or turret, and a row of them reads as one model over and over.
static func _plates(entries: Array) -> Array:
	var out := entries.duplicate()
	var thick := func(e: Dictionary) -> float:
		var size := (e["mesh"] as Mesh).get_aabb().size
		return size[size.min_axis_index()] / maxf(size[size.max_axis_index()], 0.01)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return thick.call(a) < thick.call(b))
	return out.slice(0, maxi(1, out.size() - 1)) if out.size() <= 3 else out.slice(0, out.size() * 2 / 3)


# Turn a placed kit piece onto its broad side with a little tilt, its middle still at `off`: a torn plate drifts edge on as
# often as not, but edge on it shows a hex that looks open.
static func _lay_flat(mi: MeshInstance3D, off: Vector3, rng: RandomNumberGenerator) -> void:
	var box := mi.mesh.get_aabb()
	var radius := box.size.length() * 0.5 * mi.transform.basis.get_scale().x   # cluster_piece's ball
	var turn := Basis.from_euler(Vector3(rng.randf_range(-0.38, 0.38), rng.randf() * TAU, rng.randf_range(-0.38, 0.38))) * _broad_up(box.size)
	turn = turn.scaled(Vector3.ONE * (radius / _reach(turn, box.size)))
	mi.transform = Transform3D(turn, off - turn * box.get_center())


static func cluster_piece(parent: Node3D, mesh: Mesh, mat: Material, off: Vector3, radius: float, rng: RandomNumberGenerator) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	var box := mesh.get_aabb()
	var b := Basis(Quaternion(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn()).normalized())
	b = b.scaled(Vector3.ONE * (radius * 2.0 / maxf(box.size.length(), 0.01)))
	mi.transform = Transform3D(b, off - b * box.get_center())
	parent.add_child(mi)
	return mi


static func _generic_wreck_material(faction: String) -> ShaderMaterial:
	if faction.is_empty():
		return _cold_plain()
	if not _faction_wreck_mats.has(faction):
		var painted := wreck_material().duplicate() as ShaderMaterial
		painted.set_shader_parameter("use_faction_paint", true)
		painted.set_shader_parameter("faction_paint", FRAGMENTS.fallback_paint(faction))
		if faction in ["chorus", "glasswrights"]:
			painted.set_shader_parameter("fallback_metallic", 0.0)
		DEAD.chill(painted, faction, DEAD.hulk_band(faction))
		_faction_wreck_mats[faction] = painted
	return _faction_wreck_mats[faction]


static func hulk_fallback(parent: Node3D, p: Vector3, rng: RandomNumberGenerator, faction := "") -> Node3D:
	# Keep the kit's own paint, made cold (issue 4136). Only repaint generic pieces if no kit is available.
	var entries := LIVING.faction_wreck_entries([faction])
	var wreck_meshes := LIVING.wreck_pieces() if entries.is_empty() else entries.map(func(e): return e.mesh)
	var mat := _generic_wreck_material(faction) if entries.is_empty() else null
	var n := Node3D.new()
	n.name = "SolidDerelict"
	n.set_meta("solid_derelict", true)
	n.set_meta("wreck_fallback_faction", faction)
	parent.add_child(n)
	n.position = p
	var phase := rng.randf() * TAU
	for i in 9:
		var angle := phase + (i - 3) * TAU / 6.0
		var off := Vector3(rng.randf_range(-1, 1), rng.randf_range(0.5, 3.0), rng.randf_range(-1, 1)) if i < 3 else Vector3(cos(angle) * 4.7, rng.randf_range(0.0, 2.5), sin(angle) * 4.7)
		var radius := rng.randf_range(5.8, 6.6) if i < 3 else rng.randf_range(3.5, 3.8)
		var part := cluster_piece(n, wreck_meshes[rng.randi() % wreck_meshes.size()], mat, off, radius, rng)
		if not entries.is_empty():
			part.set_meta("wreck_faction", entries[0].faction)
	DEAD.apply(n, faction, DEAD.hulk_band(faction))
	return n


# A one-hex board wreck: its widest plane extent at the size table's wreck length, and never out of its own hex
# (issue 2471: both targets live in render/hull_table.gd).
static func fit_hulk(node: Node3D, centre: Vector3) -> void:
	fit_inside(node, centre, HT.hulk_fit_radius(), HT.hulk_length())
