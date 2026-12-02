extends "res://bench/perf_measure_common.gd"

const LOOK_BENCH := preload("res://bench/look_bench.gd")


class Fixture extends LOOK_BENCH:
	func _ready() -> void:
		pass


func _initialize() -> void:
	_run.call_deferred()


func _mesh_row(mesh: Mesh, meshes: Dictionary) -> String:
	var mesh_rid := mesh.get_rid()
	var id := str(mesh_rid.get_id())
	if meshes.has(id):
		return id
	var row := {"rid": id, "path": mesh.resource_path, "surfaces": [], "lod_index_bytes": 0}
	meshes[id] = row
	for i in mesh.get_surface_count():
		# This is the renderer's packed index payload, not a count times sizeof(int32).
		var packed := RenderingServer.mesh_get_surface(mesh_rid, i)
		var base: PackedByteArray = packed.get("index_data", PackedByteArray())
		var surface := {"surface": i, "base_index_bytes": base.size(), "lods": []}
		for lod: Dictionary in packed.get("lods", []):
			var indices: PackedByteArray = lod["index_data"]
			surface["lods"].append({"edge_length": lod["edge_length"], "index_bytes": indices.size()})
			row["lod_index_bytes"] += indices.size()
		row["surfaces"].append(surface)
	if mesh is ArrayMesh and mesh.shadow_mesh != null:
		row["shadow_mesh_rid"] = _mesh_row(mesh.shadow_mesh, meshes)
	return id


func _mesh_instances(node: Node, group: String, instances: Array, meshes: Dictionary) -> void:
	var mesh: Mesh = null
	if node is MeshInstance3D:
		mesh = node.mesh
	elif node is MultiMeshInstance3D and node.multimesh != null:
		mesh = node.multimesh.mesh
	if mesh != null:
		instances.append({"group": group, "node": str(node.get_path()), "mesh_rid": _mesh_row(mesh, meshes),
			"lod_bias": node.get("lod_bias"), "visible": (node as Node3D).is_visible_in_tree(),
			"shadow_setting": node.get("cast_shadow")})
	for child in node.get_children():
		_mesh_instances(child, group, instances, meshes)


func _inventory(groups: Dictionary) -> Dictionary:
	var instances := []
	var meshes := {}
	var textures := {}
	for label in groups:
		var node: Node = groups[label]
		_mesh_instances(node, label, instances, meshes)
		TEXTURES.add_scene(textures, node, label)
	var total := 0
	for row: Dictionary in meshes.values():
		total += int(row["lod_index_bytes"])
	return {"instances": instances, "meshes_by_rid": meshes, "total_unique_lod_index_bytes": total,
		"textures": await texture_details(textures)}


func _draw_counts(fixture: Fixture, focus: Vector3) -> Dictionary:
	var counts := {}
	for radius in [170.0, 26.0]:
		fixture._cam(focus, radius)
		await drawn_frames(30)
		var vp: Viewport = fixture.vp
		counts[str(int(radius))] = {"focus": [focus.x, focus.y, focus.z],
			"visible_draws": vp.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
			"visible_primitives": vp.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
			"shadow_draws": vp.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
			"shadow_primitives": vp.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)}
	return counts


func _dry() -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.FORWARD])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var lods := {}
	for i in range(1, 7):
		lods[float(i)] = PackedInt32Array([0, 1, 2])
	var mesh := ArrayMesh.new()
	for i in 2:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
	var inventory := {}
	var key := _mesh_row(mesh, inventory)
	_mesh_row(mesh, inventory)
	var row: Dictionary = inventory[key]
	var surfaces: Array = row["surfaces"]
	if inventory.size() != 1 or surfaces.size() != 2 or surfaces[0]["lods"].size() != 6 \
			or surfaces[1]["lods"].size() != 6 or row["lod_index_bytes"] != 72:
		fail("Six LODs per test surface or RID deduplication failed.")
		return
	finish("draws", {"surfaces": surfaces.size(), "lods_per_surface": 6, "lod_index_bytes": row["lod_index_bytes"]})


func _run() -> void:
	if is_dry():
		_dry()
		return
	if not ready_for_gpu():
		return
	seed(2691)
	LOOK_BENCH.BL.set_look("cine", false)
	var fixture := Fixture.new()
	fixture.W = SIZE_4K.x
	fixture.H = SIZE_4K.y
	root.add_child(fixture)
	fixture._setup_view()
	fixture.fx.rng.seed = 11
	var fleet := {}
	var ships := {}
	var setups := [
		["pilot", "deathless", "Cruiser", Vector3.ZERO, 0],
		["escort_a", "voidsworn", "Cruiser", Vector3(-25, 0, -7), 2],
		["escort_b", "hegemony", "Cruiser", Vector3(25, 0, 8), 4],
	]
	for setup: Array in setups:
		var ship = fixture._ship(setup[0], setup[1], setup[2], setup[3], setup[4])
		if ship == null:
			fail("The fixture needs the installed hull for " + str(setup[1]))
			return
		fleet[setup[0]] = ship
		ships[setup[0]] = {"code": ship.code, "faction": setup[1]}
	await drawn_frames(60)
	var intact := await _inventory(fleet)
	intact["draw_counts_by_radius"] = await _draw_counts(fixture, Vector3.ZERO)
	for id in fleet:
		fixture.fx.sync_ship(id, fixture._unit(0.05, 0))
	for i in 90:
		for id in fleet:
			fixture.fx.ship(id).flush_damage(fixture.fx)
		await fixture._step()
	var mouths := 0
	for id in fleet:
		var count: int = LOOK_BENCH.BREACH.open_mouths(fixture.fx.ship(id)).size()
		ships[id]["open_wounds"] = count
		mouths += count
	if mouths == 0:
		fail("The wounded fleet has no live cutouts. Check the installed hulls and Wounds V2.")
		return
	var wounded := await _inventory(fleet)
	wounded["draw_counts_by_radius"] = await _draw_counts(fixture, Vector3.ZERO)
	fixture._clear()
	await process_frame
	# The look bench's 19-hex ring uses the production board's T2 station path.
	var board: Node3D = fixture._prop_board({}, [{"kind": "station", "cells": fixture._bench_disk(2)}], {}, [], "ring")
	var stations := board.find_children("*", "Node3D", true, false).filter(func(node): return node.has_meta("station_T2"))
	if stations.size() != 1:
		fail("Expected exactly one installed T2 station, found %d." % stations.size())
		return
	var station_node: Node3D = stations[0]
	var station := await _inventory({"station": station_node})
	station["draw_counts_by_radius"] = await _draw_counts(fixture, station_node.global_position)
	if intact["instances"].is_empty() or wounded["instances"].is_empty() or station["instances"].is_empty() \
			or station["draw_counts_by_radius"]["170"]["visible_draws"] <= 0:
		fail("The fleet or station did not submit the expected meshes.")
		return
	var data := {"seed": 2691, "quality": "max", "resolution": [SIZE_4K.x, SIZE_4K.y], "ships": ships,
		"intact": intact, "wounded": wounded, "station": station}
	fixture.queue_free()
	await process_frame
	STATIC_CACHES.clear_all()
	finish("draws", data)
