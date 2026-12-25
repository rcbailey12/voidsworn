extends SceneTree
# Issue 2459 (Ryan's Nov 30 playtest, note 2: "constantly repeating models (see the station or wreckage)"): a station or
# hulk void hole draws ONE station or hulk, sized to the hole and kept inside it, with loose debris on its other hexes,
# never one copy per hex. Counts the props world/blocker_visuals.gd builds for a 19 hex and a 37 hex station hole, a
# lopsided 19 hex station hole, a hulk hole and a one-hex station hole, and checks every hole hex still names a solid node.
# GitHub has no built ships: station_T2 stands in as a box with T2's bounds and the hulk codes as the beacon stub (the
# same stand-ins as unwired_station_hulk_check.gd).

const GUARD := preload("res://tools/ci/check_guard.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const BV := preload("res://world/blocker_visuals.gd")
const STUB := "res://render/test/fixtures/beacon/beacon_stub.tscn"
const BOARD := preload("res://render/board.gd")
const LIVING := preload("res://world/world_living.gd")
const HS := 10.0
const HW := 17.320508   # sqrt(3) * HS, render/board.gd hex_world

class StubRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w

var failures := 0
var _keep: Array = []


func _init() -> void:
	GUARD.arm(self, "hole_one_piece_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _report(ok: bool, what: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		failures += 1


func _hw(q: float, r: float) -> Vector3:
	return Vector3(HW * (q + r / 2.0), 0.0, 1.5 * HS * r)


func _run() -> void:
	if not ResourceLoader.exists(A4P.T2_PATH):
		var node := Node3D.new()
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(99.2, 69.3, 70.2)
		mi.mesh = box
		node.add_child(mi)
		mi.owner = node
		var scene := PackedScene.new()
		scene.pack(node)
		node.free()
		scene.take_over_path(A4P.T2_PATH)
		_keep.append(scene)
	var ships := {}
	for fac in A4P.HULKS:
		for code in A4P.HULKS[fac]:
			ships[code] = {"res": STUB}
	A4P._man = {"ships": ships}
	_station_hole("a 19 hex station hole", _disk(Vector2i(0, 0), 2))
	_station_hole("a 37 hex station hole", _disk(Vector2i(0, 0), 3))
	var lopsided := _disk(Vector2i(0, 0), 1)
	for c in [[2, -1], [2, 0], [-2, 1], [-2, 2], [-1, 2], [0, 2], [1, 1], [3, -1], [3, -2], [-3, 2], [-3, 3], [0, -2]]:
		lopsided.append(c)
	_station_hole("a lopsided 19 hex station hole", lopsided)
	_hulk_hole()
	_one_hex()
	_one_source()
	_pure_hulk_holes()
	_kill_hulk()
	_spots()
	_astra_sweep()
	_hole_owns_hexes()
	_no_code_dock()
	_keep.clear()
	quit(0 if failures == 0 else 1)


func _disk(c: Vector2i, rings: int) -> Array:
	var out: Array = []
	for q in range(-rings, rings + 1):
		for r in range(-rings, rings + 1):
			if absi(q + r) <= rings:
				out.append([c.x + q, c.y + r])
	return out


func _build(kind: String, cells: Array) -> Node3D:
	var blockers: Node3D = BV.new()
	root.add_child(blockers)
	blockers.build({"map": {"holes": [{"kind": kind, "cells": cells}]}}, _hw)
	return blockers


func _named(node: Node, meta: String) -> Array:
	return node.find_children("*", "Node3D", true, false).filter(func(n): return n.has_meta(meta))


func _covers_all(blockers: Node3D, cells: Array) -> bool:
	for c in cells:
		var n = blockers.visuals.get("%d,%d" % [int(c[0]), int(c[1])])
		if not (n is Node3D and is_instance_valid(n)):
			return false
	return true


# every corner of every mesh box of `piece`, on the board, lies inside one of the hole's hexes
func _inside(piece: Node3D, cells: Array) -> String:
	var rel: Array = []
	for c in cells:
		var p := _hw(int(c[0]), int(c[1]))
		rel.append(Vector2(p.x, p.z))
	for mi in piece.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		var bb := m.get_aabb()
		for i in 8:
			var w: Vector3 = m.global_transform * bb.get_endpoint(i)
			if not A4P.in_cells(Vector2(w.x, w.z), rel, HS * 1.0001):
				return "corner (%.1f, %.1f) is outside the hole" % [w.x, w.z]
	return ""


func _station_hole(what: String, cells: Array) -> void:
	var b := _build("station", cells)
	var stations := _named(b, "station_T2")
	var docks := b.find_children("StationDock*", "Node3D", true, false)
	var debris := _named(b, "hole_debris")
	var core: Dictionary = BV.hole_core(cells, _hw)
	var core_n: int = (core["core"] as Array).size()
	_report(stations.size() == 1 and docks.is_empty(), "%s (%d hexes) draws one station, not %d (stations %d, fallback docks %d)" % [what, cells.size(), cells.size(), stations.size(), docks.size()])
	_report(debris.size() == cells.size() - core_n, "%s: debris on the %d hexes outside the station's %d hex core (got %d)" % [what, cells.size() - core_n, core_n, debris.size()])
	_report(_covers_all(b, cells), "%s: every hole hex still names a solid node (picking and flight boxes)" % what)
	if stations.size() == 1:
		var st: Node3D = stations[0]
		var why := _inside(st, cells)
		_report(why == "", "%s: the station stays inside the hole (scale %.2f) %s" % [what, st.scale.x, why])
		_report(st.scale.x > 0.2, "%s: the station is sized to the hole, not one hex (scale %.2f)" % [what, st.scale.x])
	b.free()


func _hulk_hole() -> void:
	var cells := _disk(Vector2i(1, 0), 1)
	for c in [[3, -1], [3, 0], [-1, 1], [0, 2], [1, 2], [-1, 0]]:
		cells.append(c)
	var b := _build("hulk", cells)
	var hulks := _named(b, "hulk_faction")
	var piles := _named(b, "solid_derelict")
	var debris := _named(b, "hole_debris")
	var core: Dictionary = BV.hole_core(cells, _hw)
	var core_n: int = (core["core"] as Array).size()
	_report(hulks.size() == 1 and piles.is_empty(), "a %d hex hulk hole draws one hulk, not one wreck pile per hex (hulks %d, piles %d)" % [cells.size(), hulks.size(), piles.size()])
	_report(debris.size() == cells.size() - core_n, "the hulk hole: debris on its %d other hexes (got %d)" % [cells.size() - core_n, debris.size()])
	_report(_covers_all(b, cells), "the hulk hole: every hex still names a solid node")
	if hulks.size() == 1:
		var why := _inside(hulks[0], cells)
		_report(why == "", "the hulk stays inside the hole %s" % why)
	b.free()


func _one_hex() -> void:
	var b := _build("station", [[4, -2]])
	_report(_named(b, "station_T2").size() == 1 and _named(b, "hole_debris").is_empty(), "a one-hex station hole keeps its one fitted station")
	b.free()
	var h := _build("hulk", [[4, -2]])
	var pile: Node3D = h.visuals.get("4,-2")
	_report(pile != null and pile.has_meta("solid_derelict"), "a one-hex hulk hole keeps its solid wreck pile")
	h.free()


# RC6 + 1362: an unclaimed hole uses the default wreck kit. A board hulk owns the kit in its hex.
func _one_source() -> void:
	var kit := {}
	for m in LIVING.wreck_pieces():
		kit[m] = true
	var b := _build("hulk", _disk(Vector2i(0, 0), 2) + [[3, -1]])
	var stray := 0
	for n in _named(b, "hole_debris"):
		for mi in n.find_children("*", "MeshInstance3D", true, false):
			if not kit.has((mi as MeshInstance3D).mesh):
				stray += 1
	_report(stray == 0 and not _named(b, "hole_debris").is_empty(), "hole debris draws only wreck_pieces() meshes (%d strays)" % stray)
	b.free()
	var hexes := []
	for q in range(-4, 5):
		for r in range(-4, 5):
			if absi(q + r) <= 4:
				hexes.append({"q": q, "r": r})
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": {"1,0": "hulk", "-2,1": "hulk"}, "units": [], "map": {}}
	rules.w = {"seed": 11, "biome": {"rock": "stone", "planet": 0}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	var bit_nodes := _named(board, "wreck_bit")
	var bits: Array = []
	# The headless dummy RenderingServer does not retain MultiMesh instance transforms.
	# Read submitted transforms from board._wreck_bit_batches[*]["xfs"] (like world/test_blockers.gd).
	for batch in board._wreck_bit_batches.values():
		var mmi: MultiMeshInstance3D = batch.get("mmi") as MultiMeshInstance3D
		if not is_instance_valid(mmi) or not mmi.has_meta("wreck_bit") or mmi.multimesh == null:
			continue
		var mesh := _kit_mesh(board, mmi.multimesh.mesh)
		for xf: Transform3D in batch.get("xfs", []):
			bits.append({"pos": xf.origin, "mesh": mesh})
	for n in bit_nodes:
		if n is MeshInstance3D:
			bits.append({"pos": (n as Node3D).position, "mesh": (n as MeshInstance3D).mesh})
	var rocks := 0
	for mi in board.props.get_children():
		if mi is MeshInstance3D and board.rock_meshes.has((mi as MeshInstance3D).mesh):
			rocks += 1
	var kits := {}
	for hulk: Node3D in _named(board, "hulk_faction"):
		kits[board.world_hex(hulk.position)] = LIVING.faction_wreck_pieces(hulk.get_meta("hulk_faction"))
	var off_kit := bits.filter(func(b: Dictionary):
		var local: Array = kits.get(board.world_hex(b["pos"]), [])
		return not local.any(func(entry): return entry.mesh == b["mesh"]))
	_report(kits.size() == 2 and bits.size() == 4 and rocks == 0 and off_kit.is_empty(),
		"two hulk hexes get 4 pieces from their own wreck kits and no rocks (bits %d, rocks %d, off kit %d)" % [bits.size(), rocks, off_kit.size()])
	board.free()


# Issue 4529: the board draws a cooled copy of each kit mesh. The kit mesh that a copy was made from, or null for any other.
func _kit_mesh(board: Node3D, drawn: Mesh) -> Mesh:
	for pair: Array in board._cold_scraps.values():
		if pair[1] == drawn:
			return pair[0]
	return null


# Neon on PR 2462 (blocker 1): pure 7, 19 and 37 hex hulk holes, at several places (each a different seeded turn), keep
# every corner of their one derelict inside the hole, and no derelict is longer than the longest drawn capital
func _pure_hulk_holes() -> void:
	for rings in [1, 2, 3]:
		var worst := ""
		var longest := 0.0
		for at in [Vector2i(0, 0), Vector2i(5, -2), Vector2i(-3, 4), Vector2i(7, 1), Vector2i(-6, -1), Vector2i(2, 6)]:
			var cells := _disk(at, rings)
			var b := _build("hulk", cells)
			var hulks := _named(b, "hulk_faction")
			if hulks.size() != 1:
				worst = "%d hulks at %s" % [hulks.size(), str(at)]
			else:
				var why := _inside(hulks[0], cells)
				if why != "":
					worst = "%s at %s" % [why, str(at)]
				var box: AABB = BV._bounds(hulks[0])
				longest = maxf(longest, maxf(box.size.x, box.size.z))
			b.free()
		_report(worst == "", "a pure %d hex hulk hole keeps its one derelict inside at six seeded turns %s" % [_disk(Vector2i.ZERO, rings).size(), worst])
		_report(longest <= BV.HULK_HOLE_MAX_LEN + 0.01, "a pure %d hex hulk hole's derelict is at most capital length (%.1f, cap %.1f)" % [_disk(Vector2i.ZERO, rings).size(), longest, BV.HULK_HOLE_MAX_LEN])


# Neon on PR 2462 (blocker 2): a kill's hulk (board.add_wreck) gets wreck bits from wreck_pieces(), no rocks
func _kill_hulk() -> void:
	var kit := {}
	for m in LIVING.wreck_pieces():
		kit[m] = true
	var hexes := []
	for q in range(-3, 4):
		for r in range(-3, 4):
			if absi(q + r) <= 3:
				hexes.append({"q": q, "r": r})
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": {}, "units": [], "map": {}}
	rules.w = {"seed": 11, "biome": {"rock": "stone", "planet": 0}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	var before: int = board.props.get_child_count()
	board.add_wreck("kill_1", 1, 0)
	var added: Array = board.props.get_children().slice(before)
	var bit_count := 0
	var bits_in_kit := true
	for n in added:
		if not n.has_meta("wreck_bit"):
			continue
		if n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null:
			var mm := (n as MultiMeshInstance3D).multimesh
			bit_count += mm.instance_count
			if not kit.has(_kit_mesh(board, mm.mesh)):
				bits_in_kit = false
		elif n is MeshInstance3D:
			bit_count += 1
			if not kit.has((n as MeshInstance3D).mesh):
				bits_in_kit = false
	var other_meshes := added.filter(func(n): return n is MeshInstance3D and not n.has_meta("wreck_bit"))
	_report(bit_count == 2 and bits_in_kit and other_meshes.is_empty(), "a kill's hulk hex adds 2 wreck bits from wreck_pieces() and no rocks (bits %d, other meshes %d)" % [bit_count, other_meshes.size()])
	board.free()


# Neon on PR 2462 (blocker 3): a 19+ hex station hole counts as big, so station_T2 is prefetched off the main thread
func _spots() -> void:
	var s19 := A4P.station_spots({"terrain": {}, "map": {"holes": [{"kind": "station", "cells": _disk(Vector2i.ZERO, 2)}]}})
	var s1 := A4P.station_spots({"terrain": {}, "map": {"holes": [{"kind": "station", "cells": [[0, 0]]}]}})
	var lop := _disk(Vector2i.ZERO, 1)
	for c in [[2, -1], [2, 0], [-2, 1], [-2, 2], [-1, 2], [0, 2], [1, 1], [3, -1], [3, -2], [-3, 2], [-3, 3], [0, -2]]:
		lop.append(c)
	var s_lop := A4P.station_spots({"terrain": {}, "map": {"holes": [{"kind": "station", "cells": lop}]}})
	_report(s19 == Vector2i(1, 1) and s1 == Vector2i(0, 1) and s_lop == Vector2i(0, 1),
		"station_spots fetches what placement draws: 19 hex disk T2 %s, one hex %s, lopsided 19 (7 hex core) outpost only %s" % [str(s19), str(s1), str(s_lop)])


# Astra on PR 2462 (blocker 3): 128 placements of a 7 and a 37 hex hulk hole, the failing centre (12, 0) among them, keep
# every corner of the one derelict inside the hole
func _astra_sweep() -> void:
	for rings in [1, 3]:
		var bad: Array = []
		for q in range(0, 16):
			for r in range(0, 8):
				var cells := _disk(Vector2i(q, r), rings)
				var b := _build("hulk", cells)
				var hulks := _named(b, "hulk_faction")
				if hulks.size() != 1 or _inside(hulks[0], cells) != "":
					bad.append(Vector2i(q, r))
				b.free()
		_report(bad.is_empty(), "128 placements of a %d hex hulk hole, (12, 0) included, keep the derelict inside: crossed at %s" % [_disk(Vector2i.ZERO, rings).size(), str(bad)])


# Astra on PR 2462 (blocker 1): a terrain hulk rolled inside a hulk hole draws nothing on the board, so the hole shows
# exactly one derelict
func _hole_owns_hexes() -> void:
	var hexes := []
	for q in range(-5, 6):
		for r in range(-5, 6):
			if absi(q + r) <= 5:
				hexes.append({"q": q, "r": r})
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": {"0,0": "hulk", "1,0": "hulk"}, "units": [],
		"map": {"holes": [{"kind": "hulk", "cells": _disk(Vector2i.ZERO, 2)}]}}
	rules.w = {"seed": 1, "biome": {"rock": "stone", "planet": 0}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	var hulks := _named(board, "hulk_faction")
	_report(hulks.size() == 1 and _named(board, "wreck_bit").is_empty(), "terrain hulks inside a hulk hole add nothing: one derelict in the hole (got %d, bits %d)" % [hulks.size(), _named(board, "wreck_bit").size()])
	board.free()


# Astra on PR 2462 (blocker 4, R492): the station dock fallback is authored wreck pieces, never code-drawn primitives
func _no_code_dock() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	var dock: Node3D = BV.station_fallback(holder, Vector3(5, 0, 5))
	var prims := dock.find_children("*", "MeshInstance3D", true, false).filter(func(m): return (m as MeshInstance3D).mesh is PrimitiveMesh)
	_report(dock.get_child_count() > 0 and prims.is_empty() and BV.solid_at(dock, Vector3(5, 0, 5)), "the station dock fallback draws wreck kit pieces, no code primitives (%d primitives)" % prims.size())
	holder.free()
