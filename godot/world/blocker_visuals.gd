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


# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit)
static func clear_static() -> void:
	_wreck_mat = null
	_faction_wreck_mats.clear()
	_hulk_cuts.clear()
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
	var rock_mat := WR.material(rock_kind, {"haze_max": 0.0})
	rock_mat.set_shader_parameter("lift", 1.2)
	rock_mat.set_shader_parameter("amb", 0.65)
	prefetch_hulk_cuts(view, hw, info, battle_factions(board))
	for hole in view.get("map", {}).get("holes", []):
		var kind := str(hole.get("kind", "asteroid"))
		var cells: Array = hole.get("cells", [])
		# issue 2459 (Ryan's Nov 30 playtest: one outpost repeated on every hex of a hole): a station or hulk hole of
		# more than one hex draws ONE station or hulk, sized to the hole and kept inside it, with debris on its other hexes
		if kind in ["station", "hulk"] and cells.size() > 1:
			one_piece(hole, kind, hw, info, biome, board)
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
			else:
				visuals[key] = rock_cluster(p, kind, rock_kind, rock_mat, rng)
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
		hulk.transform = Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.3, 0.3), rng.randf() * TAU, rng.randf_range(-0.35, 0.35))), c)
		fit_inside(hulk, c, safe_r * 0.96, HULK_HOLE_MAX_LEN)
		piece = hulk
	piece.set_meta("hole_piece", kind)
	var in_core := {}
	for cell in core["core"]:
		in_core["%d,%d" % [int(cell[0]), int(cell[1])]] = true
	for cell in cells:
		var key := "%d,%d" % [int(cell[0]), int(cell[1])]
		if in_core.has(key):
			visuals[key] = piece
			continue
		var cell_rng := RandomNumberGenerator.new()
		cell_rng.seed = hash("%s|%s|%s" % [str(info.get("seed", 1763)), kind, key])
		visuals[key] = debris_scatter(self, hw.call(int(cell[0]), int(cell[1])), cell_rng, battle_factions(board), kind == "hulk")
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
# authored kit scraps for both populated and empty/unknown rosters. `solid` (issue 4136: a hulk hole's outer hexes) packs a
# dark overlapping heap into the middle instead, so a hex that blocks a ship looks like it does.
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
			_scatter_piece(n, faction_entries, wreck_meshes, off, rng.randf_range(4.2, 4.8), rng)
	for i in 5:
		var angle := phase + i * TAU / 4.0 + rng.randf_range(-0.4, 0.4)
		var off := Vector3(rng.randf_range(-1.2, 1.2), rng.randf_range(0.0, 2.0), rng.randf_range(-1.2, 1.2)) if i == 0 else Vector3(cos(angle) * rng.randf_range(3.6, 5.2), rng.randf_range(-0.5, 2.0), sin(angle) * rng.randf_range(3.6, 5.2))
		var radius := rng.randf_range(3.0, 3.6) if i == 0 else rng.randf_range(1.6, 2.6)
		_scatter_piece(n, faction_entries, wreck_meshes, off, radius, rng, not solid)
	return n


# One kit piece of a scatter in its own faction's paint, made cold (issue 4136): a small loose scrap may be a little
# lighter than a hulk, a piece of a solid heap may not.
static func _scatter_piece(n: Node3D, entries: Array, meshes: Array, off: Vector3, radius: float, rng: RandomNumberGenerator, loose := false) -> void:
	if entries.is_empty():
		cluster_piece(n, meshes[rng.randi() % meshes.size()], _cold_plain(), off, radius, rng)
		return
	var entry: Dictionary = entries[rng.randi() % entries.size()]
	var fac := String(entry["faction"])
	var mi := cluster_piece(n, entry["mesh"] as Mesh, null, off, radius, rng)
	mi.set_meta("wreck_faction", fac)
	DEAD.apply_to(mi, fac, DEAD.SCRAP_BAND if loose else DEAD.hulk_band(fac))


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

func rock_cluster(p: Vector3, kind: String, rock_kind: String, mat: Material, rng: RandomNumberGenerator) -> Node3D:
	var node := Node3D.new()
	node.name = "Blocker_" + kind
	add_child(node)
	node.position = p
	var names := WR.names_for(rock_kind)
	var phase := rng.randf() * TAU
	# A core and six overlapping shoulders fill the hex. Bound each piece by a
	# sphere, keeping the whole cluster inside the hex's 8.66-unit inner radius.
	for i in 7:
		var mesh_name := str(names[rng.randi() % names.size()])
		var mesh := WR.mesh(mesh_name)
		var radius := rng.randf_range(5.8, 6.2) if i == 0 else rng.randf_range(3.4, 3.7)
		var angle := phase + (i - 1) * TAU / 6.0 + rng.randf_range(-0.09, 0.09)
		var off := Vector3(0, 1.8, 0) if i == 0 else Vector3(cos(angle) * 4.8, rng.randf_range(0.3, 2.2), sin(angle) * 4.8)
		var mi := cluster_piece(node, mesh, mat, off, radius, rng)
		mi.name = mesh_name
		var box := mesh.get_aabb()
		mi.set_instance_shader_parameter("rock_radius", box.position.abs().max(box.end.abs()).length())
		# issue 1361: the mesh box, so the kind's shape squeeze (ROCK_SHADER shape_k) reaches the board's own rocks too
		mi.set_instance_shader_parameter("rock_ext", box.size)
	return node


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
