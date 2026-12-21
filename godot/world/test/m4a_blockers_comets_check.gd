extends SceneTree
# Issue 4273 (Refs #4255, Playtest 7 #004, #011, #021; R492): the solid holes and the comets.
#   bodies: three cratered moonlets and two dark comet nuclei are in the rock library, light, with no texture inside.
#   holes: a moon, comet, asteroid, hulk or station hole has something standing over at least 55 percent of every one of its
#     hexes, seen from straight above, and leaves the hexes round it open. An asteroid mass is no ring of rocks.
#   hatching: only the dead star (and the planet's collar, board_truth_4137_check) is hatched.
#   comets: one, at most two, 130 clear of the board, with a short soft tail.
#   terrain key: each solid piece is named apart from the Asteroids and Wreck hexes a ship can cross.
# The cover is measured here on the drawn meshes at this check's own points, never with blocker_visuals.gd's Cover.
# GitHub has no built ships: the station is a box of T2's size and every hulk code is one long stand-in hull.

const GUARD := preload("res://tools/ci/check_guard.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const BV := preload("res://world/blocker_visuals.gd")
const WORLD := preload("res://world/world.gd")
const WR := preload("res://world/world_rocks.gd")

const HS := 10.0
const HW := 17.320508   # sqrt(3) * HS, render/board.gd hex_world
const COVER := 0.55     # the issue's floor for one hex
const POINTS := 360
const HULL := "res://world/test/m4a_stand_in_hull.tscn"   # never on disk: a scene made here takes the path
const BODY_BYTES := 560000
const LO_BYTES := 70000
const RING := [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]
const SKIES := 240
const COMET_MARGIN := 130.0

const HOLES := {
	"moon": [[[0, 0], [1, 0], [0, 1]], [[0, 0], [1, 0], [2, 0], [0, 1], [1, 1]], [[0, 0], [1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]],
	"comet": [[[0, 0], [1, 0], [0, 1]], [[0, 0], [0, 1], [-1, 1]], [[0, 0], [1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]],
	"asteroid": [[[0, 0], [1, 0], [0, 1]], [[0, 0], [1, 0], [2, 0], [0, 1], [1, 1]], [[0, 0], [1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]],
	"hulk": [[[0, 0], [1, 0]], [[0, 0], [0, 1]], [[0, 0], [1, 0], [0, 1]], [[0, 0], [1, 0], [2, 0]], [[0, 0], [1, 0], [0, 1], [1, 1]],
		[[0, 0], [1, 0], [2, 0], [3, 0]], [[0, 0], [1, 0], [2, 0], [0, 1]], [[0, 0], [1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]],
	"station": [[[0, 0], [1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]],
}

class Info extends RefCounted:
	var WI := {}
	func hw(q: float, r: float) -> Vector3:
		return Vector3(HW * (q + r / 2.0), 0.0, 1.5 * HS * r)

class StubTables extends RefCounted:
	var BLOCKING := {"rock": 1, "hulk": 1, "planet": 1, "station": 1}

class StubRules extends RefCounted:
	var R := StubTables.new()
	var v := {}
	func view() -> Dictionary:
		return v

class KeyHud extends "res://ui/battle/hud.gd":
	var rows: Array
	func set_legend(_title: String, _desc: String, data: Array) -> void:
		rows = data

var failures := 0
var _keep: Array = []


func _init() -> void:
	GUARD.arm(self, "m4a_blockers_comets_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


func _run() -> void:
	_stand_ins()
	_bodies()
	_holes()
	_hatching()
	_comets()
	_terrain_key()
	_keep.clear()
	print("m4a_blockers_comets_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures else 0)


func _stand_ins() -> void:
	if not ResourceLoader.exists(A4P.T2_PATH):
		_scene_at(A4P.T2_PATH, Vector3(99.2, 69.3, 70.2), 0)
	_scene_at(HULL, Vector3(100.0, 16.0, 24.0), 12)
	var ships := {}
	for fac in A4P.HULKS:
		for code in A4P.HULKS[fac]:
			ships[code] = {"res": HULL}
	A4P._man = {"ships": ships}


func _scene_at(path: String, size: Vector3, cuts: int) -> void:
	var node := Node3D.new()
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = cuts * 4
	box.subdivide_height = cuts / 4
	box.subdivide_depth = cuts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mi.mesh = mesh
	node.add_child(mi)
	mi.owner = node
	var scene := PackedScene.new()
	scene.pack(node)
	node.free()
	scene.take_over_path(path)
	_keep.append(scene)


# ---------------------------------------------------------------- the five bodies
func _bodies() -> void:
	var listed := {}
	for r in (JSON.parse_string(FileAccess.get_file_as_string(WR.LIB_DIR + "rocks.json")) as Dictionary)["rocks"]:
		listed[str(r["name"])] = r
	_check(WR.BODIES["moon"] == ["moonlet_00", "moonlet_01", "moonlet_02"], "bodies: three moonlets fill the moon holes")
	_check(WR.BODIES["comet"] == ["comet_nucleus_00", "comet_nucleus_01"], "bodies: two nuclei fill the comet holes")
	for body in WR.BODIES:
		for name: String in WR.BODIES[body]:
			var row: Dictionary = listed.get(name, {})
			_check(row.get("family", "") == ("moonlet" if body == "moon" else "nucleus"), "%s: rocks.json does not list it" % name)
			for kind in WR.KINDS:
				_check(name not in WR.names_for(kind), "%s: the %s belt may pick it as a loose rock" % [name, kind])
			for suffix in ["", "_lo"]:
				var path: String = WR.LIB_DIR + name + suffix + ".glb"
				var bytes := FileAccess.get_file_as_bytes(path)
				_check(bytes.size() > 1000 and bytes.size() < (LO_BYTES if suffix != "" else BODY_BYTES), "%s%s: %d bytes on disk" % [name, suffix, bytes.size()])
				if bytes.size() < 24:
					continue
				var doc: Dictionary = JSON.parse_string(bytes.slice(20, 20 + bytes.decode_u32(12)).get_string_from_utf8())
				_check(not doc.has("images") and not doc.has("textures"), "%s%s: carries a texture; the shared rock shader paints it" % [name, suffix])
				_check((doc["meshes"][0]["primitives"][0]["attributes"] as Dictionary).has("COLOR_0"), "%s%s: no cavity and crater mask" % [name, suffix])
				var box := WR.mesh(name + suffix).get_aabb()
				_check(absf(box.get_longest_axis_size() - 2.0) < 0.05, "%s%s: %.2f long, the library's rocks are 2" % [name, suffix, box.get_longest_axis_size()])
				if row.has("ext") and suffix == "":
					var ext: Array = row["ext"]
					_check(box.size.is_equal_approx(Vector3(ext[0], ext[1], ext[2])) or box.size.distance_to(Vector3(ext[0], ext[1], ext[2])) < 0.02,
						"%s: rocks.json says %s, the mesh is %s" % [name, str(ext), str(box.size)])


# ---------------------------------------------------------------- the holes
func _holes() -> void:
	var worst := {}
	for kind: String in HOLES:
		for cells: Array in HOLES[kind]:
			for battle_seed in [4273, 77, 1905]:
				var what := "%s hole of %d (seed %d)" % [kind, cells.size(), battle_seed]
				var info := Info.new()
				info.WI = {"seed": battle_seed, "biome": {"rock": ["stone", "ice", "carbon"][battle_seed % 3]}}
				var node: Node3D = BV.new()
				root.add_child(node)
				node.build({"map": {"holes": [{"kind": kind, "cells": cells}]}}, info.hw)
				var meshes := _meshes(node)
				for cell in cells:
					var got := _share(meshes, info.hw(cell[0], cell[1]), 1.0)
					worst[kind] = minf(worst.get(kind, 1.0), got)
					_check(got >= COVER, "%s: only %.0f%% of hex %s has something over it" % [what, got * 100.0, str(cell)])
					_check(is_instance_valid(node.visuals.get("%d,%d" % [cell[0], cell[1]])), "%s: hex %s names no solid node" % [what, str(cell)])
				for cell in _beside(cells):
					_check(_share(meshes, info.hw(cell[0], cell[1]), 0.3) == 0.0, "%s: something stands on the middle of the open hex %s" % [what, str(cell)])
				var bodies: Array = meshes.filter(func(m: MeshInstance3D) -> bool: return m.has_meta("hole_body"))
				if kind in ["moon", "comet"]:
					_check(bodies.size() == 1 and str(bodies[0].name) in WR.BODIES[kind], "%s: %d bodies %s" % [what, bodies.size(), str(bodies.map(func(m): return m.name))])
				elif kind == "asteroid":
					_asteroids(what, cells, info, meshes, bodies)
				elif kind == "hulk":
					_hulk(what, cells, info, node)
				node.free()
	print("least cover of one hex: ", worst)


func _meshes(node: Node3D) -> Array:
	return node.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool: return m.mesh != null and m.is_visible_in_tree())


# The share of a hex (shrunk to `k`) at `c` under a drawn surface: rays straight down at the points of a sunflower.
func _share(meshes: Array, c: Vector3, k: float) -> float:
	var near: Array = []
	for mi: MeshInstance3D in meshes:
		var box := mi.global_transform * mi.mesh.get_aabb()
		if box.position.x < c.x + HS and box.end.x > c.x - HS and box.position.z < c.z + HS and box.end.z > c.z - HS:
			near.append([_triangles(mi.mesh), mi.global_transform.affine_inverse()])
	var n := 0
	var hits := 0
	for i in POINTS:
		var a := i * 2.3999632
		var off := Vector2(cos(a), sin(a)) * sqrt((i + 0.5) / POINTS) * HS
		if absf(off.x) > HW * 0.5 or absf(off.y) > HS - absf(off.x) / sqrt(3.0):
			continue
		n += 1
		var p := c + Vector3(off.x, 0.0, off.y) * k
		for m in near:
			if not (m[0] as TriangleMesh).intersect_segment(m[1] * (p + Vector3.UP * 90.0), m[1] * (p + Vector3.DOWN * 90.0)).is_empty():
				hits += 1
				break
	return hits / float(n)


var _tris := {}
func _triangles(mesh: Mesh) -> TriangleMesh:
	if not _tris.has(mesh):
		_tris[mesh] = mesh.generate_triangle_mesh()
	return _tris[mesh]


func _beside(cells: Array) -> Array:
	var out: Array = []
	for cell in cells:
		for d in RING:
			var c := [cell[0] + d[0], cell[1] + d[1]]
			if c not in cells and c not in out:
				out.append(c)
	return out


# One to three scanned heroes, then smaller rocks of several families at mixed sizes and heights, and no turn of the hole that
# puts its rocks back on its rocks (the old cluster was one rock and six round it on every hex).
func _asteroids(what: String, cells: Array, info: Info, meshes: Array, heroes: Array) -> void:
	_check(heroes.size() >= 1 and heroes.size() <= 3 and heroes.all(func(m: MeshInstance3D) -> bool: return str(m.name).begins_with("scan_")),
		"%s: its large boulders are %s" % [what, str(heroes.map(func(m): return m.name))])
	var families := {}
	var sizes: Array = []
	var tops: Array = []
	var spots: Array = []
	var middle := Vector2.ZERO
	for cell in cells:
		var c := info.hw(cell[0], cell[1])
		middle += Vector2(c.x, c.z) / cells.size()
	for mi: MeshInstance3D in meshes:
		families[str(mi.name).get_slice("_", 0).lstrip("@")] = true
		var box := mi.global_transform * mi.mesh.get_aabb()
		sizes.append(box.size.length())
		tops.append(box.end.y)
		spots.append(Vector2(box.get_center().x, box.get_center().z) - middle)
	_check(families.size() >= 3, "%s: made of %s only" % [what, str(families.keys())])
	_check(sizes.max() > 2.0 * sizes.min(), "%s: rocks of %.1f to %.1f, all much of a size" % [what, sizes.min(), sizes.max()])
	_check(tops.max() - tops.min() > 4.0, "%s: every rock's top is within %.1f of the others" % [what, tops.max() - tops.min()])
	for turn in [60.0, 120.0, 180.0]:
		var back := 0
		for s: Vector2 in spots:
			var to := s.rotated(deg_to_rad(turn))
			back += int(s.length() > 3.0 and spots.any(func(o: Vector2) -> bool: return o.distance_to(to) < 1.0))
		_check(back * 2 < spots.size(), "%s: a turn of %d degrees puts %d of %d rocks on rocks" % [what, turn, back, spots.size()])


# A small hulk hole holds one broken ship, its pieces laid along the hole's longest row and inside it.
func _hulk(what: String, cells: Array, info: Info, node: Node3D) -> void:
	var ships := node.find_children("*", "Node3D", true, false).filter(func(n: Node) -> bool: return n.has_meta("hulk_chunks"))
	_check(ships.size() == 1, "%s: %d broken ships" % [what, ships.size()])
	if ships.size() != 1 or cells.size() > 4:
		return
	var flat: Array = cells.map(func(c: Array) -> Vector2: return Vector2(info.hw(c[0], c[1]).x, info.hw(c[0], c[1]).z))
	var row: Vector2 = Vector2.ZERO   # the long way between two hexes of one row
	for a: Vector2 in flat:
		for b: Vector2 in flat:
			var d := b - a
			var in_row := RING.any(func(s: Array) -> bool: return absf(Vector2(info.hw(s[0], s[1]).x, info.hw(s[0], s[1]).z).normalized().dot(d.normalized())) > 0.9999)
			if in_row and d.length() > row.length() + 0.01:
				row = d
	var lo := INF
	var hi := -INF
	for mi: MeshInstance3D in ships[0].find_children("*", "MeshInstance3D", true, false):
		for i in 8:
			var w := mi.global_transform * mi.mesh.get_aabb().get_endpoint(i)
			_check(A4P.in_cells(Vector2(w.x, w.z), flat, HS * 1.0001), "%s: a piece of the ship leans out of the hole" % what)
			lo = minf(lo, Vector2(w.x, w.z).dot(row.normalized()))
			hi = maxf(hi, Vector2(w.x, w.z).dot(row.normalized()))
	_check(hi - lo > (row.length() + HW) * 0.7, "%s: the ship is %.0f long in a row of %.0f" % [what, hi - lo, row.length() + HW])


# ---------------------------------------------------------------- hatching
func _hatching() -> void:
	var hexes: Array = []
	for r in range(-9, 10):
		for q in range(-12, 13):
			hexes.append({"q": q, "r": r})
	var holes: Array = []
	var star: Array = []
	var solid := {}
	var at := 0
	for kind: String in ["moon", "comet", "asteroid", "hulk", "station", "deadstar"]:
		var cells: Array = (HOLES[kind][0] if kind != "deadstar" else HOLES["moon"][2]).map(
			func(c: Array) -> Array: return [c[0] - 8 + (at % 3) * 7, c[1] - 5 + (at / 3) * 8])
		at += 1
		holes.append({"kind": kind, "cells": cells})
		for c in cells:
			solid["%d,%d" % c] = kind
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": {"0,0": "rock", "1,0": "hulk", "3,0": "debris"}, "map": {"holes": holes}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	for key in solid:
		_check(board.hatch_keys.has(key) == (solid[key] == "deadstar"), "hatching: hex %s of the %s hole %s" % [key, solid[key], "is hatched" if board.hatch_keys.has(key) else "is not hatched"])
	for key in board.hatch_keys:
		_check(solid.get(key, "") == "deadstar", "hatching: %s is hatched and holds no dead star" % key)
	board.free()


# ---------------------------------------------------------------- comets
func _comets() -> void:
	var pairs := 0
	var most := 0.0
	for i in SKIES:
		var half := Vector3([60.0, 120.0, 190.0][i % 3], 0.0, [45.0, 70.0, 120.0][i % 3])
		var w: Node3D = WORLD.new()
		root.add_child(w)
		w._lo = -half
		w._hi = half
		w._batch = WR.Batch.new()
		var r := RandomNumberGenerator.new()
		r.seed = 4273 + i
		w.comets(r, half)
		var n: int = w.comet_tails.size()
		pairs += int(n == 2)
		_check(n >= 1 and n <= 2, "comets: sky %d has %d" % [i, n])
		var drawn: Array = w._batch.groups.values().map(func(g: Dictionary) -> String: return g["mesh"])
		_check(not drawn.is_empty() and drawn.all(func(m: String) -> bool: return m in WR.BODIES["comet"]), "comets: sky %d draws %s" % [i, str(drawn)])
		var cards := w.find_child("CometTails", true, false) as MultiMeshInstance3D
		_check(cards != null and cards.multimesh.visible_instance_count == n * 2, "comets: sky %d does not draw a dust fan and an ion wisp each" % i)
		for t: Dictionary in w.comet_tails:
			most = maxf(most, t["length"])
			_check(t["length"] <= 120.0 and t["length"] <= t["scale"] * 8.0 + 0.01 and t["length"] >= minf(t["scale"] * 5.0, 120.0) - 0.01,
				"comets: sky %d has a tail of %.0f behind a nucleus of %.1f" % [i, t["length"], t["scale"]])
			for k in 9:
				var p: Vector3 = t["head"] + t["away"] * t["length"] * k / 8.0
				var gap := Vector2(maxf(absf(p.x) - half.x, 0.0), maxf(absf(p.z) - half.z, 0.0))
				_check(gap.length() >= COMET_MARGIN, "comets: sky %d comes within %.0f of the board" % [i, gap.length()])
		w.free()
	_check(pairs > 0 and pairs * 2 < SKIES, "comets: %d of %d skies have two" % [pairs, SKIES])
	print("comets: %d of %d skies have two, longest tail %.0f" % [pairs, SKIES, most])
	var code: String = WORLD.TAIL_SHADER
	var shader := Shader.new()
	shader.code = code
	_check(not shader.get_shader_uniform_list().is_empty(), "comets: the tail shader does not compile")
	for word in ["dust_gain", "ion_gain"]:
		var m := RegEx.create_from_string("uniform float %s = ([0-9.]+);" % word).search(code)
		_check(m != null and float(m.get_string(1)) >= 0.09 and float(m.get_string(1)) <= 0.13, "comets: %s is outside 0.09 to 0.13" % word)
	_check(code.contains("2.2)") and code.contains("* 5.5)"), "comets: the tail lost its soft sides or its short fade")


# ---------------------------------------------------------------- the terrain key
func _terrain_key() -> void:
	var api := API.new()
	_check(api.load_rules() == "", "key: rules load")
	api.new_battle_scenario("s1")
	var b := BATTLE.new()
	b.api = api
	b.TBL = b._api_tables().duplicate(true)
	b.board = BATTLE.Board.new()
	var hud := KeyHud.new()
	b.hud = hud
	b.V = api.view()
	b._index_view()
	var info: Dictionary = b.TBL["TERRAIN_INFO"]
	var cross := str(info["rock"]["fx"])
	var blocks := str(info["station"]["fx"])
	for spelled: String in ["", "No way through, and no shot either."]:   # without, then with issue 4267's hole_fx words
		if spelled != "":
			blocks = spelled
		for kind in info:
			info[kind].erase("hole_fx")
			if spelled != "":
				info[kind]["hole_fx"] = spelled
		b.V.terrain = {"1,1": "rock", "3,1": "hulk"}
		var said := {"moon": "Moonlet (solid)", "comet": "Comet nucleus", "asteroid": "Solid asteroid mass", "hulk": "Derelict capital"}
		for kind in said:
			if spelled != "" and not info.has(b.TBL["TERRAIN_ALIAS"].get(kind, kind)):
				info[kind] = {"n": kind.capitalize(), "fx": spelled, "hole_fx": spelled}   # issue 4267 adds the moon and comet rows
			b.V.map = {"holes": [{"kind": kind, "cells": [[7, 7], [8, 7]]}]}
			var rows := _key_rows(b, hud)
			_check(rows.get(said[kind], "") == blocks, "key: a %s hole reads %s" % [kind, str(rows)])
			_check(rows.get("Asteroids", "") == cross and rows.get("Wreck", "") == cross, "key: with a %s hole the crossable hexes read %s" % [kind, str(rows)])
		b.V.map = {"holes": said.keys().map(func(k: String) -> Dictionary: return {"kind": k, "cells": [[7, 7]]})}
		var all := _key_rows(b, hud)
		_check(said.values().all(func(n: String) -> bool: return all.get(n, "") == blocks), "key: every solid piece at once reads %s" % str(all))
		_check(hud.rows.size() == 2, "key: the solid pieces share one row, apart from the crossable one (%d rows)" % hud.rows.size())
	for kind in info:
		info[kind].erase("hole_fx")
	b.V.map = {"holes": []}
	_check(_key_rows(b, hud).keys() == ["Asteroids", "Wreck"], "key: with no hole it still names a solid piece")
	b.V.map = {"holes": [{"kind": "deadstar", "cells": [[7, 7]]}]}
	_check(_key_rows(b, hud).has(api.R.dead_star_name(api.R.RUN)), "key: the dead star has no row")
	b.V.terrain = {"1,1": "station"}
	b.V.map = {"holes": [{"kind": "station", "cells": [[7, 7]]}]}
	_check(_key_rows(b, hud).size() == 1 and hud.rows.size() == 1, "key: a station and a station hole take two rows")
	hud.free()
	b.board.free()
	b.free()


func _key_rows(b: Node, hud: KeyHud) -> Dictionary:
	b._legend()
	var out := {}
	for row in hud.rows:
		for name in str(row[0]).split(", "):
			_check(not out.has(name), "key: %s is named twice" % name)
			out[name] = row[2]
	return out
