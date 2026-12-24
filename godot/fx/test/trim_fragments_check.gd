extends SceneTree
# godot --headless --path godot --script res://fx/test/trim_fragments_check.gd
# Issue 4169, ported from PR 3092 (issue 3065, Neon blocker 1): what breaks off a hull must look like that hull. Layer 1 is
# Godot's own detail layer (look.gd) plus plate tone in COLOR_0 (build_assets.gd bake_plates), so every surface here is a
# plain material. Hit fragments, death debris, the wound shader, a wreck piece and the section cut maps must each keep the
# hull's maps, its grain at the hull's own scale, and its vertex colours.

const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const FX := preload("res://fx/fx.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const WEAP := preload("res://fx/fx_weapons.gd")

const FIT := 14.5   # a cruiser's fitted scale: game units per model unit

var fails := 0


func _init() -> void:
	GUARD.arm(self, "trim_fragments_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _ok(cond: bool, what: String) -> void:
	if cond:
		print("PASS " + what)
	else:
		fails += 1
		push_error("FAIL " + what)


func _tex(c: Color) -> ImageTexture:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return ImageTexture.create_from_image(img)


func _source() -> ORMMaterial3D:
	var m := ORMMaterial3D.new()
	m.resource_name = "X_hull"
	m.albedo_texture = _tex(Color.CORAL)
	m.orm_texture = _tex(Color(1, 0.35, 0.75))
	m.normal_enabled = true
	m.normal_texture = _tex(Color(0.51, 0.53, 1))
	m.vertex_color_use_as_albedo = true
	m.set_meta("extras", {"authored_look": 1})
	return m


# A wound or wreck shader that draws the same grain, size and plate tone as the hull it came from.
func _keeps_layer(mat: Material, hull: BaseMaterial3D) -> bool:
	var s := mat as ShaderMaterial
	return s != null and s.get_shader_parameter("hull_detail") == true \
		and s.get_shader_parameter("hull_detail_albedo") == hull.detail_albedo \
		and s.get_shader_parameter("hull_detail_normal") == hull.detail_normal \
		and s.get_shader_parameter("hull_detail_scale") == hull.uv2_scale \
		and s.get_shader_parameter("hull_vertex_color") == true


func _keeps_grain(finish: Dictionary, hull: BaseMaterial3D, faction: String) -> bool:
	var layer: Array = finish.get("detail", [])
	return layer.size() == 3 and layer[0] == hull.detail_albedo and layer[1] == hull.detail_normal \
		and is_equal_approx(layer[2], LOOK.tiles_of(faction))


func _run() -> void:
	for faction in ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]:
		_faction(faction)
	print("PASS trim layer 1 fragments, debris and wrecks" if fails == 0 else "FAIL trim layer 1 fragments: %d" % fails)
	quit(0 if fails == 0 else 1)


func _faction(faction: String) -> void:
	var src := _source()
	var hull := LOOK.fitted(LOOK.hull(src, faction, true), FIT) as BaseMaterial3D
	_ok(hull != null and hull.detail_enabled and is_equal_approx(hull.uv2_scale.x, LOOK.tiles_of(faction) * FIT),
		faction + ": the hull draws the faction's grain on a Godot material at its fitted scale")
	var maps := [hull.albedo_texture, src.orm_texture, src.normal_texture]

	var fx := FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max"})
	var target := Node3D.new()
	root.add_child(target)
	target.position = Vector3(4, 3, 2)
	var mesh := ArrayMesh.new()
	var surface := []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.UP / FIT, (Vector3.UP + Vector3.RIGHT * 2) / FIT, (Vector3.UP + Vector3.BACK * 2) / FIT])
	surface[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0.25, 0.25), Vector2(0.75, 0.25), Vector2(0.25, 0.75)])
	surface[Mesh.ARRAY_COLOR] = PackedColorArray([Color(0.9, 0.9, 0.9), Color(0.9, 0.9, 0.9), Color(0.9, 0.9, 0.9)])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	mesh.surface_set_material(0, hull)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.scale = Vector3.ONE * FIT
	target.add_child(mi)
	fx.add_ship("plated", target, {"meshes": [mi], "shielded": false, "faction": faction})
	var ship = fx.ships["plated"]

	var rows: Array = ship.hull.bvh_ranges
	_ok(not rows.is_empty() and rows.all(func(r: Dictionary) -> bool: return r["paint"] == hull), faction + ": every hit row finds the hull's paint")
	var p := target.global_position + Vector3(0.5, 1, 0.5)
	var finish := FRAGMENTS.source(ship, p, Vector3.UP)
	_ok(finish.get("maps") == maps, faction + ": a hit takes the hull's tint, ORM and normal maps")
	_ok((finish.get("uv", Vector2.ZERO) as Vector2).is_equal_approx(Vector2(0.375, 0.375)), faction + ": centred on the struck UV")
	_ok(_keeps_grain(finish, hull, faction), faction + ": and the hull's grain, at the same size in game units")

	# hit plates: the live burst packs the struck finish (a grown Chorus hull throws flesh, never plate)
	var plated := faction != "chorus"
	var pool: FRAGMENTS.Pool = fx.pools["plate"]
	if plated:
		var slot := pool.particles.size()
		DEBRIS.hit_debris(fx, WEAP, p, Vector3.UP, Vector3.RIGHT, fx.now, 1.0, 4, 6.0, 0.2, 0.7, "shell", faction, true, ship, {"debris": "plate"})
		_ok(pool.particles.size() > slot and pool.particles[slot][26] >= 0, faction + ": hit plates are bound to the hull's finish")

	# a dent swaps in the wound shader; fragments still find the hull's paint under it
	ship._marks.append(BREACH.dent(Vector3(0.5, 0, 0.15), Vector3.UP, 0.6, 0.12, 0.3))
	ship._dmg_request(fx)
	ship.flush_damage(fx)
	var wound := mi.get_active_material(0)
	_ok(wound is ShaderMaterial and wound.has_meta("fx_hull_source") and wound.get_meta("fx_hull_source") == hull,
		faction + ": the dent's wound shader is built on the hull's material")
	_ok(_keeps_layer(wound, hull), faction + ": the wounded hull keeps its grain, its scale and its plate tone")
	var after := FRAGMENTS.source(ship, p, Vector3.UP)
	_ok(after.get("maps") == maps and _keeps_grain(after, hull, faction), faction + ": a hit after the dent still takes them")

	# death debris
	var dying := FRAGMENTS.death_source(ship, p, Vector3.UP)
	_ok(dying.get("maps") == maps and _keeps_grain(dying, hull, faction), faction + ": death debris takes the hull's maps and grain")
	if plated:
		var slot := pool.particles.size()
		DEBRIS.death_fragment(fx, ship, p, fx.now, 2.0, Vector3.UP * 4.0, 0.3, 0.5, 2.0, 0.4)
		_ok(pool.particles.size() > slot and pool.particles[slot][26] >= 0, faction + ": a death fragment is bound to the hull's finish")

	# a wreck piece, from the unhurt hull and from the wounded one
	var cut := ArrayMesh.new()
	cut.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	DEATH._piece_materials(cut, {"surfs": [{"mat": hull, "interior": false}], "faction": faction, "section_scale": FIT}, false, fx)
	_ok(_keeps_layer(cut.surface_get_material(0), hull), faction + ": a wreck piece keeps the hull's grain, its scale and its plate tone")
	_ok(_keeps_layer(DEATH.power_material((wound as ShaderMaterial).duplicate()), hull), faction + ": so does the hull as it powers down")
	var section: Array = DEATH._section_finish_maps({"surfs": [{"mat": wound, "skin": true}]})
	_ok(section.size() == 2 and section[0] == src.normal_texture and section[1] != null, faction + ": the cut faces take the skin's normal and ORM")

	# a piece's vertices carry the ship's pose, so the wound shader maps them back before it lays the grain
	var pose := Transform3D(Basis(Vector3.UP, 0.7).scaled(Vector3.ONE * FIT), Vector3(3.0, 0.0, -2.0))
	var piece := ArrayMesh.new()
	piece.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	DEATH._prepare_wreck_surface(ship, {"surfs": [{"source_slot": Vector2i(0, 0), "source_pose": pose}], "faction": faction}, piece, 0, [], {})
	var painted := piece.surface_get_material(0) as ShaderMaterial
	_ok(_keeps_layer(painted, hull) and painted.get_shader_parameter("wreck_part_space") == true
		and (painted.get_shader_parameter("wreck_to_part") as Transform3D).is_equal_approx(pose.affine_inverse()),
		faction + ": a painted wreck piece keeps them in the hull's own space, so the grain does not change size")

	# issue 4396: the paint the piece wears until then reads the grain in the same frame
	var early := ArrayMesh.new()
	early.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	DEATH._piece_materials(early, {"surfs": [{"mat": hull, "interior": false, "source_slot": Vector2i(0, 0), "source_pose": pose}], "faction": faction}, false, fx)
	var bare := early.surface_get_material(0) as ShaderMaterial
	var same := _keeps_layer(bare, hull)
	for key in ["wreck_part_space", "wreck_to_part", "wreck_normal_to_part"]:
		same = same and bare.get_shader_parameter(key) != null and bare.get_shader_parameter(key) == painted.get_shader_parameter(key)
	_ok(same, faction + ": and so does the piece before that paint arrives")
	_ok((painted.get_shader_parameter("wreck_normal_to_part") as Basis).is_equal_approx(pose.basis.transposed()), faction + ": normals go back to the part with it")
	_ok((cut.surface_get_material(0) as ShaderMaterial).get_shader_parameter("wreck_part_space") == null, faction + ": a piece with no frame of its own keeps the plain one")

	fx.remove_ship("plated")
	target.free()
	fx.free()
