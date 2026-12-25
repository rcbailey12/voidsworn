extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 4502 (burn audit s2_06, finding 1). Headless. A hull part can be freed under a live ship and keep its slot in the
# lists the effects read. `freed as MeshInstance3D` is a script error here and a read of freed memory in the release
# build, so every reader checks is_instance_valid on the raw value first. Each path below meets a freed first part and
# must still handle the live second one. The guard fails the run on any SCRIPT ERROR.
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
var failures := 0
var fx: FX
var world := Node3D.new()


func _init() -> void:
	GUARD.arm(self, "freed_part_cast_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	failures += int(not ok)
	print("  %s %s" % ["ok  " if ok else "FAIL", message])


func _part(parent: Node, room := false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	mesh.surface_get_material(0).set_meta("fx_authored_interior", room)
	mi.mesh = mesh
	parent.add_child(mi)
	return mi


func _freed() -> Variant:
	var mi := _part(world)
	mi.free()
	return mi


func _ship(id: String):
	var holder := Node3D.new()
	world.add_child(holder)
	fx.add_ship(id, holder, {"faction": "sunward", "cls": "Frigate", "size": 1.0, "shielded": false,
		"cut_on_arrival": false, "meshes": [_part(holder), _part(holder)]})
	return fx.ship(id)


func _run() -> void:
	root.add_child(world)
	fx = FX.new()
	world.add_child(fx)
	fx.setup({"quality": "low"})
	_dying(_ship("dying"))
	var s = _ship("live")
	(s.meshes[0] as Node).free()
	_live(s)
	_labels(s)
	_wreck_nodes(s)
	_trails_and_beams()
	_typed_loops()
	# The load cover walks the same hull (last: a script error inside it never resumes this function).
	s._damage_surfaces.clear()
	_check(await fx.prepare_battle_hulls() and s._damage_surfaces.has([s.meshes[1].get_instance_id(), 0]), "the load cover still prepares the second part")
	world.free()
	FX.drain_retired()
	quit(mini(failures, 1))


# Both saved death lists are made with both parts live, then the first is freed.
func _dying(s) -> void:
	var part: MeshInstance3D = s.meshes[1]
	DEATH._power_spend(fx, 1000000)   # this frame's budget is gone, so the whole queue waits
	fx.death("dying", "blast")
	_check((s.get_meta("death_power_queue", []) as Array).size() == 2 and (s.get_meta("death_poses", []) as Array).size() == 2, "both parts wait to power down")
	(s.meshes[0] as Node).free()
	DEATH._power_down_step(fx, s, -1)
	_check(not s.has_meta("death_power_queue") and part.get_surface_override_material(0) != null, "the second part powers down")
	s.set_meta("death_exact_tell", true)
	s.set_meta("death_grow", [Vector3.RIGHT, 1.0])
	s.set_meta("death_tell_mesh", _freed())
	fx.now += 0.2
	var before := part.global_transform
	DEATH._update_dying(fx, s)
	_check(not part.global_transform.is_equal_approx(before), "the second part follows the dying pose")
	DEATH._show_exact_tell(fx, s, {"out": [{"tell_mesh": part.mesh}]})
	_check(is_instance_valid(s.get_meta("death_tell_mesh", false)), "a new tell replaces a freed one")
	s.set_meta("death_tell_mesh", _freed())
	DEATH._hide_ship(fx, s)
	_check(s.has_meta("death_hidden") and not s.has_meta("death_tell_mesh"), "a ship with a freed tell still hides")


func _live(s) -> void:
	var part: MeshInstance3D = s.meshes[1]
	s._arr_cache.clear()
	fx._warm_cut_arrays(s)
	_check(s._arr_cache.has([part.mesh.get_instance_id(), 0]), "the second part's cut triangles are read")
	s._damage_surfaces.clear()
	s._dmg_root = s.root   # a ship with no wound yet has none, and refresh_skin returns early
	BREACH.refresh_skin(fx, s)
	_check(s._damage_surfaces.has([part.get_instance_id(), 0]), "the second part takes its wound skin")
	for slot in 2:
		var piece := part.mesh.duplicate() as ArrayMesh
		piece.surface_set_material(0, null)
		DEATH._prepare_wreck_surface(s, {"surfs": [{"source_slot": Vector2i(slot, 0), "source_pose": Transform3D.IDENTITY}], "faction": "sunward"}, piece, 0, [], {})
		_check((piece.surface_get_material(0) != null) == (slot == 1), "wreck paint from part %d" % slot)
	var room := _part(world, true)
	_check(PILOT._interior_source({"meshes": [_freed(), room]}) == room.mesh.surface_get_material(0), "the second part gives the scrap its room paint")


func _labels(s) -> void:
	var face := _part(world)
	face.visible = false
	s.hull.destruct_v2 = {"joint_faces": [{"segment": 0, "other": 1, "node": "a", "joint": 0}]}
	s.hull.destruct_faces = {"a": _freed(), "b": face}
	s.set_meta("death_label_frames", {face: Transform3D.IDENTITY})
	var parts: Array = s.meshes
	s.meshes = []   # the strips alone, so the freed hull part cannot stop the read first
	fx._warm_cut_arrays(s)
	s.meshes = parts
	_check(s._arr_cache.has([face.mesh.get_instance_id(), 0]), "the second joint strip is read")
	_check(DEATH._label_faces(s, {"piece": PackedInt32Array([0, 1])}) == null, "a freed joint strip falls back")
	s.hull.destruct_node = Node3D.new()
	s.hull.destruct_node.free()
	DEATH._freeze_label_frames(s, Transform3D.IDENTITY)
	_check(DEATH._label_layout(fx, s, "blast") == {}, "a freed label root has no layout")
	s.hull.destruct_v2 = {}


func _wreck_nodes(s) -> void:
	var node := _part(world)
	node.set_meta("piece_i", 1)
	var wreck := {"nodes": [_freed(), node]}
	var plan := {"breaks": [{"at": Vector3.ZERO, "n": Vector3.RIGHT, "parent": 0, "piece": 1}]}
	var pieces := [{}, {"edge": PackedVector3Array([Vector3.ZERO, Vector3.UP, Vector3.BACK])}]
	DEATH._assign_sunward_seam_sites(s, wreck, pieces, plan, {})
	_check(node.get_meta_list().size() > 1, "the second piece gets its seam sites")
	_check(DEATH._sunward_seam_anchor(wreck, plan, 0, pieces).get("node") == node, "the second piece anchors the seam")
	DEATH._glue(fx, s, wreck, {"child_node": _freed(), "parent": 1})
	_check(not node.has_meta("glued"), "a freed piece is not glued")


func _trails_and_beams() -> void:
	var live := _part(world)
	live.visible = false
	live.material_override = ShaderMaterial.new()
	live.set_meta("pic_gen", 1)
	var hist := [[Vector3.RIGHT, fx.now], [Vector3.ZERO, fx.now - 0.1]]
	fx.dstate["ptrails"] = [{"mi": _freed(), "hist": hist.duplicate()}, {"mi": live, "hist": hist, "dirty": true}]
	WEAP._kit_trails_update(fx)
	_check(live.visible and (fx.dstate["ptrails"] as Array).size() == 1, "the second trail still draws")
	for held in [true, false]:
		fx.perf6 = held
		live.position = Vector3.ZERO
		var pics := [_freed(), live].map(func(mi) -> Dictionary: return {"mi": mi, "gen": 1, "end": INF, "tip_lift": 0.5})
		fx.dstate["beam_poses"] = [{"end": INF, "shooter": null, "shooter_id": 0, "target": null, "target_id": 0, "from": Vector3.ZERO,
			"dir": Vector3.RIGHT, "contact": {"p": Vector3.RIGHT, "n": Vector3.UP}, "lights": [], "particles": [], "pictures": pics}]
		WEAP._update_beam_poses(fx)
		_check(live.position.is_equal_approx(Vector3(1, 0.5, 0)), "the second beam picture moves (held %s)" % held)


# The arrival warm-up (fx.gd _prepare_destruction) returns early headless, so its loop is held by text.
func _typed_loops() -> void:
	var typed := RegEx.create_from_string("for \\w+: \\w+ in (\\w+\\.meshes|wreck(\\[|\\.get\\()\"nodes\")")
	for path in ["fx.gd", "fx_death.gd", "fx_breach.gd", "fx_weapons.gd", "layers/pilot.gd"]:
		_check(typed.search(FileAccess.get_file_as_string("res://fx/" + path)) == null, path + " has no typed loop over hull parts")
