extends SceneTree
# R420 Law 5, gate 6.2 item 1 (contrib/opus/plans/global_cohesion_standard.md), the station and hulk half (issue 1767;
# the planet half belongs to issue 1765): an approved asset must be reached by the live board, not only by a bench.
#   station_T2: the real render/board.gd build puts T2 (not O1_37) on a small (3-hex) cluster, the big (19-hex) cluster
#     and a station hole whenever T2 is installed (GitHub stands it in as a box with T2's bounds);
#   hulks: A4P.HULKS names a hull for every faction in the rules FACTIONS table, every named code is a manifest ship of
#     that faction, and the real board's _hulk() draws all six factions over a field of hulk hexes;
#   band and identity: every faction's derelict finish keeps base albedo in the dull part of band 3 (A4P.HULK_BAND,
#     0.005 to 0.045 linear, R425), Eclipse hulks carry no green, and no faction wears the old shared soot.

const GUARD := preload("res://tools/ci/check_guard.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const BOARD := preload("res://render/board.gd")
const LIVING := preload("res://world/world_living.gd")
const STUB := "res://render/test/fixtures/beacon/beacon_stub.tscn"
const SOOT := Color(0.32, 0.29, 0.27)

class StubRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w

class NoMeshBoard extends BOARD:
	# Stand in for neither an A4 scene nor a legacy mesh being installed,
	# even on a PC checkout that has both in its built cache.
	func _make_hulk(_code: String, _faction := "") -> Node3D:
		return null

var failures := 0
var _keep: Array = []


func _init() -> void:
	GUARD.arm(self, "unwired_station_hulk_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _report(ok: bool, what: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		failures += 1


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
	# Fable on PR 1772 (item 1): with a built cache (the PC), every hulk code must resolve through the game's own manifest
	# before the stubs stand in, or a missing Chorus or Glasswright hull would fall back silently
	A4P._man = null
	if FileAccess.file_exists("res://gen/manifest.json"):
		var unresolved: Array = []
		for fac in A4P.HULKS:
			for code in A4P.HULKS[fac]:
				if A4P._res(code) == "":
					unresolved.append(code)
		_report(unresolved.is_empty(), "with the built cache, every hulk code resolves through gen/manifest.json: missing %s" % str(unresolved))
	else:
		print("  no built cache (gen/manifest.json): hulk codes are checked against the stubs only")
	var ships := {"O1_37": {"res": STUB}}
	for fac in A4P.HULKS:
		for code in A4P.HULKS[fac]:
			ships[code] = {"res": STUB}
	A4P._man = {"ships": ships}
	_hulk_table()
	_board_wiring()
	_fallback_map(ships)
	_no_mesh_fallback()
	_finishes()
	_keep.clear()
	quit(0 if failures == 0 else 1)


func _hulk_table() -> void:
	var tables: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var facs: Dictionary = tables.get("tables", tables)["FACTIONS"]
	var man: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/ships/manifest.json"))
	var rows: Dictionary = man.get("ships", man)
	var missing: Array = []
	var wrong: Array = []
	for fac in facs:
		if not A4P.HULKS.has(fac) or (A4P.HULKS[fac] as Array).is_empty():
			missing.append(fac)
	for fac in A4P.HULKS:
		for code in A4P.HULKS[fac]:
			# R590: A4P.HULKS is keyed by game id; the manifest keeps the old stems
			if not rows.has(code) or str(rows[code].get("faction", "")) != LIVING.FactionIds.stem(fac):
				wrong.append(code)
	_report(missing.is_empty(), "A4P.HULKS names a hulk for every rules faction (missing: %s)" % str(missing))
	_report(wrong.is_empty(), "every hulk code is a manifest ship of its faction (wrong: %s)" % str(wrong))


func _board(terrain: Dictionary, holes: Array, map: Dictionary, radius: int) -> Node3D:
	var hexes := []
	for q in range(-radius, radius + 1):
		for r in range(-radius, radius + 1):
			if absi(q + r) <= radius:
				hexes.append({"q": q, "r": r})
	var m := map.duplicate()
	m["holes"] = holes
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": terrain, "units": [], "map": m}
	rules.w = {"seed": 11, "biome": {"rock": "stone", "planet": 0, "station": "rig"}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	return board


func _count(board: Node3D, meta: String) -> Dictionary:
	var out := {}
	for n in board.find_children("*", "Node3D", true, false):
		if n.has_meta(meta):
			var k := str(n.get_meta(meta))
			out[k] = int(out.get(k, 0)) + 1
	return out


func _board_wiring() -> void:
	var small := _board({"0,0": "station", "1,0": "station", "0,1": "station"}, [{"kind": "station", "cells": [[4, -2]]}],
		{"station": {"q": 0, "r": 0}, "stationR": 1}, 6)
	var t2 := _count(small, "station_T2")
	var o1 := small.find_children("*", "", true, false).filter(func(n): return n.has_meta("station_kind") and not n.has_meta("station_T2"))
	_report(int(t2.get("true", 0)) == 2 and o1.is_empty(), "a small cluster and a station hole both get station_T2, no O1_37 (%s)" % str(t2))
	small.free()
	var big := {}
	for q in range(-2, 3):
		for r in range(-2, 3):
			if absi(q + r) <= 2:
				big["%d,%d" % [q, r]] = "station"
	var b2 := _board(big, [], {"station": {"q": 0, "r": 0}, "stationR": 2}, 6)
	_report(int(_count(b2, "station_T2").get("true", 0)) == 1, "the big cluster gets station_T2")
	b2.free()
	# a field of hulk hexes with no units (no local faction): the draw must reach every faction
	var field := {}
	for q in range(-6, 7):
		for r in range(-6, 7):
			if absi(q + r) <= 6 and (q * 7 + r * 3) % 4 == 0:
				field["%d,%d" % [q, r]] = "hulk"
	var b3 := _board(field, [], {}, 7)
	var got := _count(b3, "hulk_faction")
	_report(got.size() == 6, "the live _hulk() draws all six factions over %d hulk hexes: %s" % [field.size(), str(got)])
	var bits: Array = []
	# The headless dummy RenderingServer does not retain MultiMesh instance transforms.
	# Read submitted transforms from b3._wreck_bit_batches[*]["xfs"] (like world/test_blockers.gd).
	for batch in b3._wreck_bit_batches.values():
		var mmi: MultiMeshInstance3D = batch.get("mmi") as MultiMeshInstance3D
		if not is_instance_valid(mmi) or not mmi.has_meta("wreck_bit"):
			continue
		var fac := String(mmi.get_meta("wreck_faction", ""))
		for xf: Transform3D in batch.get("xfs", []):
			bits.append({"pos": xf.origin, "scale": xf.basis.get_scale().x, "faction": fac})
	for n in b3.props.get_children():
		if not n.has_meta("wreck_bit") or n is MultiMeshInstance3D:
			continue
		if n is Node3D:
			bits.append({"pos": (n as Node3D).position, "scale": (n as Node3D).scale.x, "faction": String(n.get_meta("wreck_faction", ""))})
	var matched := 0
	for hulk: Node3D in b3.props.get_children():
		if not hulk.has_meta("hulk_faction"):
			continue
		var cell: Vector2i = b3.world_hex(hulk.position)
		var centre: Vector3 = b3.hex_world(cell.x, cell.y)
		var pair := bits.filter(func(b: Dictionary): return b3.world_hex(b["pos"]) == cell)
		if pair.size() == 2 and pair.all(func(b: Dictionary):
			var delta: Vector3 = (b["pos"] as Vector3) - centre
			var distance := Vector2(delta.x, delta.z).length()
			return String(b["faction"]) == String(hulk.get_meta("hulk_faction")) \
				and distance >= 6.0 and distance + float(b["scale"]) <= BOARD.HT.hulk_fit_radius() + 0.001):
			matched += 1
	_report(matched == field.size() and bits.size() == 2 * matched,
		"%d/%d graveyard hulks have two matching scraps clear of the centre and inside their hex" % [matched, field.size()])
	b3.free()


func _fallback_map(ships: Dictionary) -> void:
	# Same terrain route but without an installed prebuilt hulk. Resource takeover
	# keeps the fixture in memory and exercises the real old-mesh fallback.
	var rng := RandomNumberGenerator.new()
	rng.seed = 157
	var code := A4P.pick_hulk(rng.randi(), [], "hullbreakers")
	var legacy_mesh := BoxMesh.new()
	legacy_mesh.take_over_path("res://gen/hulls/%s.res" % code)
	var installed = ships[code]
	ships.erase(code)
	var board := _board({}, [], {}, 2)
	rng.seed = 157
	board._hulk(board.hex_world(0, 0), rng, "hullbreakers")
	var nodes: Array = board.props.get_children().filter(func(n): return n.has_meta("wreck_fallback_faction"))
	_report(nodes.size() == 1, "the board uses a legacy fallback when the prebuilt wreck is absent")
	if nodes.size() == 1:
		var material := (nodes[0] as MeshInstance3D).get_active_material(0) as BaseMaterial3D
		_report(material != null and material.albedo_color.is_equal_approx(FRAGMENTS.fallback_paint("hullbreakers")),
			"an unpainted map hulk uses the selected faction palette")
	var painted := BoxMesh.new()
	var source := StandardMaterial3D.new()
	source.albedo_color = Color(0.21, 0.31, 0.41)
	source.emission_enabled = true
	painted.material = source
	var preserved := BOARD._fallback_hulk(painted, "hullbreakers")
	var cold := preserved.get_active_material(0) as BaseMaterial3D
	_report(cold.albedo_color == source.albedo_color and not cold.emission_enabled and source.emission_enabled,
		"the fallback retains authored paint and goes cold without changing the source")
	preserved.free()
	board.free()
	ships[code] = installed


func _no_mesh_fallback() -> void:
	var board := NoMeshBoard.new()
	root.add_child(board)
	board.props = Node3D.new()
	board.add_child(board.props)
	var rng := RandomNumberGenerator.new()
	for own in ["chorus", ""]:
		rng.seed = 157
		var picked := A4P.pick_hulk(rng.randi())
		var expected: String = A4P.hulk_faction(picked) if own.is_empty() else own
		_report(not expected.is_empty(), "no-mesh test has a known wreck faction")
		rng.seed = 157
		var faction := board._hulk(Vector3.ZERO, rng, own)
		_report(faction == expected, "the missing hulk selects its own faction for loose scraps")
		var cluster := board.props.get_node_or_null("SolidDerelict") as Node3D
		_report(cluster != null, "the board builds a wreck without a prebuilt scene or legacy mesh")
		if cluster == null: continue
		var parts := cluster.get_children()
		var kit := LIVING.faction_wreck_entries([expected])
		_report(cluster.has_meta("solid_derelict") and cluster.get_meta("wreck_fallback_faction", "") == expected
			and parts.size() == 9 and parts.all(func(part: MeshInstance3D) -> bool:
				return part.material_override == null and kit.any(func(entry): return entry.mesh == part.mesh)),
			"no-mesh wreck uses the kit of the %s faction (%s)" % ["picked map" if own.is_empty() else "live ship", expected])
		cluster.free()
	board.free()


func _finishes() -> void:
	# a bright, a mid and a near-black source paint per faction
	var sources := [Color(0.95, 0.93, 0.9), Color(0.5, 0.62, 0.7), Color(0.05, 0.05, 0.06)]
	for fac in A4P.HULKS:
		var worst := ""
		var bright := ""
		for c in sources:
			var src := StandardMaterial3D.new()
			src.albedo_color = c
			src.metallic = 0.0
			var d := A4P.derelict(src, fac)
			var y := A4P.linear_luma(d.albedo_color)
			var band: Vector2 = A4P.CHORUS_HULK_BAND if fac == "chorus" else A4P.HULK_BAND   # R423: Chorus only, lower
			# issue 3095 (R556): the band's floor keeps a wreck readable on the dark board, so it fails; its ceiling is a look
			# number judged by eye, so going over it prints a WARNING line with the value instead
			if y < band.x - 1e-3:
				worst = "luma %.3f from %s" % [y, str(c)]
			elif y > band.y + 1e-3:
				bright = "luma %.3f from %s over the %.3f ceiling" % [y, str(c), band.y]
			var g := d.albedo_color
			if fac == "eclipse" and g.g > g.r * 1.15 and g.g > g.b * 1.15:
				worst = "green %s" % str(g)
			if g.is_equal_approx(SOOT):
				worst = "the old shared soot"
			if d.emission_enabled:
				worst = "lights still on"
		if bright != "":
			print("WARNING: %s derelict %s (a look guide, judge by eye)" % [fac, bright])
		_report(worst == "", "%s derelicts stay over the band floor with their identity (%s)" % [fac, worst if worst != "" else "ok"])
