extends SceneTree
# godot --headless --path godot --script res://fx/test/trim_fragments_check.gd
# Issue 3065, Neon blocker 1 on PR 3092: a trim pilot surface is a ShaderMaterial, and the hit fragments, the death debris and
# the section cut maps read their paint from a BaseMaterial3D. TM.paint_of hands them the plain look behind the pilot surface
# (same tint, ORM and normal maps). This spawns hit fragments and death debris from a trimmed hull, before and after a dent,
# and reads the section cut maps of a trimmed death piece.

const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const FX := preload("res://fx/fx.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const LOOK := preload("res://render/look.gd")
const TM := preload("res://render/trim_mask_material.gd")
const WEAP := preload("res://fx/fx_weapons.gd")

var fails := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		print("PASS " + what)
	else:
		fails += 1
		push_error("FAIL " + what)


func _png(path: String, size: int, c: Color) -> void:
	var img := Image.create(size, size, true, Image.FORMAT_RGBA8)
	img.fill(c)
	# a flat input map for the check (not a picture anyone reviews), written as bytes
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(img.save_png_to_buffer())
	f.close()


func _tex(c: Color) -> ImageTexture:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return ImageTexture.create_from_image(img)


# A tiny pilot set in user:// (mask + two-layer voidsworn trim), as trim_mask_check.gd writes it.
func _pilot_folder() -> String:
	var folder := ProjectSettings.globalize_path("user://trim_fragments_check")
	DirAccess.make_dir_recursive_absolute(folder)
	_png(folder.path_join("X_aux.png"), 16, Color(0.3, 0.5, 0.0, 1.0))
	_png(folder.path_join("trim_voidsworn_grain.png"), 32, Color(0.5, 0.5, 0.0, 0.5))
	_png(folder.path_join("trim_voidsworn_chips.png"), 32, Color(0.5, 0.5, 0.6, 0.5))
	var recipe := {"version": 1, "faction": "voidsworn", "res": 32, "layers": ["grain", "chips"],
		"files": {"grain": "trim_voidsworn_grain.png", "chips": "trim_voidsworn_chips.png"},
		"roles": {"grain": {"slot": "d1", "layer": 0, "size": 0.5, "normal": 0.5, "tone": 0.06, "rough": 0.1},
			"chips": {"slot": "chip", "layer": 1, "size": 0.6, "normal": 0.35, "soft": 0.04}},
		"plates": true, "kmax": 32.0, "emission_strength": 0.0,
		"wear": {"on": true, "bare": [0.4, 0.38, 0.35], "bare_roughness": 0.16, "metal_gain": null}}
	var f := FileAccess.open(folder.path_join("trim_voidsworn.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(recipe))
	f.close()
	return folder


func _pilot_source(folder: String) -> ORMMaterial3D:
	var m := ORMMaterial3D.new()
	m.resource_name = "X_hull"
	m.albedo_texture = _tex(Color.CORAL)
	m.orm_texture = _tex(Color(1, 0.35, 0.75))
	m.normal_enabled = true
	m.normal_texture = _tex(Color(0.51, 0.53, 1))
	m.set_meta("extras", {"trim_pilot": 1, "trim_faction": "voidsworn", "trim_atlas": "hull", "trim_aux": "X_aux.png",
		"trim_length": 14.5, "authored_look": 1})
	m.set_meta("trim_dir", folder)
	return m


func _init() -> void:
	GUARD.arm(self, "trim_fragments_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	TM.clear_static()
	var src := _pilot_source(_pilot_folder())
	var pilot := LOOK.hull(src, "voidsworn", true)
	_ok(pilot is ShaderMaterial and pilot.shader == TM.shader(), "the hull surface is the trim pilot shader")
	var plain := TM.paint_of(pilot)
	_ok(plain != null and plain.albedo_texture == src.albedo_texture and plain.normal_texture == src.normal_texture,
		"paint_of gives the plain look behind the pilot surface, with the surface's own maps")
	_ok(TM.paint_of(src) == src and TM.paint_of(null) == null and TM.paint_of(ShaderMaterial.new()) == null,
		"paint_of keeps a plain surface, and gives null for nothing or a foreign shader")
	var maps := [src.albedo_texture, src.orm_texture, src.normal_texture]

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
	surface[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.UP, Vector3.UP + Vector3.RIGHT * 2, Vector3.UP + Vector3.BACK * 2])
	surface[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0.25, 0.25), Vector2(0.75, 0.25), Vector2(0.25, 0.75)])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	mesh.surface_set_material(0, pilot)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	target.add_child(mi)
	fx.add_ship("trimmed", target, {"meshes": [mi], "shielded": false, "faction": "voidsworn"})
	var ship = fx.ships["trimmed"]

	var rows: Array = ship.hull.bvh_ranges
	_ok(not rows.is_empty() and rows.all(func(r: Dictionary) -> bool: return FRAGMENTS.row_paint(r) == plain),
		"every hit row of the trimmed hull finds its paint (warm_source and the first-kill warm use it)")
	var p := target.global_position + Vector3(0.5, 1, 0.5)
	var finish := FRAGMENTS.source(ship, p, Vector3.UP)
	_ok(finish.get("maps") == maps, "a hit on the trimmed hull takes its tint, ORM and normal maps")
	_ok((finish.get("uv", Vector2.ZERO) as Vector2).is_equal_approx(Vector2(0.375, 0.375)), "centred on the struck UV")

	# hit fragments: the live burst packs the struck finish
	var pool: FRAGMENTS.Pool = fx.pools["plate"]
	var slot := pool.particles.size()
	WEAP._throw_debris(fx, p, Vector3.UP, Vector3.RIGHT, 2.0, 1.0, 4, 11.0, 0.16, 0.7, "shell", "voidsworn", true, ship)
	if LAYERS.on("impact") and not bool(load("res://fx/layers/impact.gd").KEEP_HULL_FRAGMENTS):
		print("SKIP live burst slot: the impact layer throws its baked spray (hit_fragments_check covers that path)")
	else:
		_ok(pool.particles.size() > slot and pool.particles[slot][26] >= 0, "hit fragments from the trimmed hull carry its finish")
	var before_layer := pool.particles.size()
	DEBRIS.hit_debris(fx, WEAP, p, Vector3.UP, Vector3.RIGHT, fx.now, 1.0, 4, 6.0, 0.2, 0.7, "shell", "voidsworn", true, ship, {"debris": "plate"})
	_ok(pool.particles.size() > before_layer and pool.particles[before_layer][26] >= 0,
		"debris layer hit plates from the trimmed hull carry its finish")

	# after a dent the fx_hull wound shader wraps the pilot shader; fragments still find the plain look under both
	var dent := BREACH.dent(Vector3(0.5, 0, 0.15), Vector3.UP, 0.6, 0.12, 0.3)
	ship._marks.append(dent)
	ship._dmg_request(fx)
	ship.flush_damage(fx)
	var wound := mi.get_active_material(0)
	_ok(wound is ShaderMaterial and wound != pilot and wound.get_meta("fx_hull_source", null) == pilot,
		"the dent's wound shader is built on the pilot shader")
	_ok(TM.paint_of(wound) == plain, "paint_of follows the wound shader down to the plain look")
	var after := FRAGMENTS.source(ship, p, Vector3.UP)
	_ok(after.get("maps") == maps, "a hit after the dent still takes the trimmed hull's maps")

	# death debris: plates shed at death take the same finish
	var dying := FRAGMENTS.death_source(ship, p, Vector3.UP)
	_ok(dying.get("maps") == maps, "death debris from the trimmed hull takes its maps")
	slot = pool.particles.size()
	DEBRIS.death_fragment(fx, ship, p, fx.now, 2.0, Vector3.UP * 4.0, 0.3, 0.5, 2.0, 0.4)
	_ok(pool.particles.size() > slot and pool.particles[slot][26] >= 0, "a death fragment from the trimmed hull is bound to its finish")

	# section cut maps of a death piece whose skin is the trimmed (and wounded) surface
	var cut: Array = DEATH._section_finish_maps({"surfs": [{"mat": wound, "skin": true}]})
	_ok(cut.size() == 2 and cut[0] == src.normal_texture and cut[1] != null,
		"the death section's cut faces take the trimmed skin's normal and ORM")

	# run 3 (Neon look r2): the death power-down of a trimmed hull keeps the Glasswright pane pigment and draws the fracture
	# web from the pilot's own dye (no emission map), and a wreck piece's pose is undone before the trim's box projection
	var power: ShaderMaterial = DEATH.power_material((wound as ShaderMaterial).duplicate())
	var pcode := power.shader.code
	_ok(pcode.contains("uniform bool death_glass_pigment") and pcode.contains("float stain = pane"),
		"the trimmed hull's power-down keeps the glass pigment")
	_ok(pcode.contains("uniform vec2 glass_web_span") and pcode.contains("vec3 dye = tm_dye(UV, dx, dy).rgb;")
		and not pcode.contains("hull_emission,"), "its fracture web reads the pilot's dye, not a missing emission map")
	_ok(is_equal_approx(float(pilot.get_shader_parameter("hull_emission_energy")), plain.emission_energy_multiplier),
		"the pilot carries the plain look's glow gain, so EMISSION over it is the pane dye")
	_ok(pcode.contains("uniform bool wreck_part_space") and pcode.contains("v = (wreck_to_part * vec4(VERTEX, 1.0)).xyz;"),
		"a wreck piece of the trimmed hull can take its part space back (fx_death _prepare_wreck_surface)")

	# run 4 (Neon look r3): a wreck piece keeps the hull's trim relief. The intact hull's node carries the fit scale and the
	# tilt rides it; a piece has the pose baked into its vertices and a unit node, so the pose's scale must come back.
	var fit := 14.5
	var hull_node := Node3D.new()
	hull_node.transform = Transform3D(Basis(Vector3.UP, 0.7).scaled(Vector3(fit, fit, -fit)), Vector3(3.0, 0.0, -2.0))
	var piece_node := Node3D.new()
	var piece_mat := (pilot as ShaderMaterial).duplicate() as ShaderMaterial
	piece_mat.set_shader_parameter("wreck_part_space", true)
	piece_mat.set_shader_parameter("wreck_to_part", hull_node.transform.affine_inverse())
	piece_mat.set_shader_parameter("wreck_normal_to_part", hull_node.transform.basis.transposed())
	var th := TM.tilt_scale(hull_node, pilot as ShaderMaterial)
	var tw := TM.tilt_scale(piece_node, piece_mat)
	_ok(absf(tw - th) < 1e-3 * th, "a wreck piece's trim tilt rides the same scale as its intact hull (%.3f vs %.3f)" % [tw, th])
	_ok(not TM.SHADER_CODE.contains("/ max(length(wreck_normal_to_part[0])"),
		"the trim shader does not divide the pose's scale out of a wreck piece's tilt")
	# a flying scrap plate (fx/layers/pilot.gd) painted from the trimmed hull: card space at a small node scale; it takes the
	# hull's part space when thrown, so its tilt rides the hull's scale too
	var holder := Node3D.new()
	root.add_child(holder)
	holder.add_child(hull_node)
	var plate := MeshInstance3D.new()
	plate.mesh = BoxMesh.new()
	holder.add_child(plate)
	plate.transform = Transform3D(Basis(Vector3(0.3, 1.0, 0.2).normalized(), 1.1).scaled(Vector3.ONE * 1.4), Vector3(4.0, 1.0, 0.5))
	plate.set_surface_override_material(0, pilot)
	var frame = TM.part_frame([plate, hull_node])
	var set_n := TM.adopt_part_space(plate, hull_node.global_transform)
	var plate_mat := plate.get_active_material(0) as ShaderMaterial
	var tp := TM.tilt_scale(plate, plate_mat)
	_ok(frame is Transform3D and set_n == 1 and plate_mat != pilot and absf(tp - th) < 1e-3 * th,
		"a scrap plate thrown from the trimmed hull takes its part space and the hull's tilt scale (%.3f vs %.3f)" % [tp, th])
	# run 5: _piece_materials also restores wreck_part_space on cut trim surfaces even when _prepare_wreck_paint does not run
	var cut_am := ArrayMesh.new()
	cut_am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	var cut_pc := {"surfs": [{"mat": pilot, "interior": false, "source_pose": hull_node.transform}], "faction": "voidsworn", "section_scale": fit}
	DEATH._piece_materials(cut_am, cut_pc, false, fx)
	var cut_mat := cut_am.surface_get_material(0) as ShaderMaterial
	var tc := TM.tilt_scale(piece_node, cut_mat)
	_ok(cut_mat != null and cut_mat.get_shader_parameter("wreck_part_space") == true and absf(tc - th) < 1e-3 * th,
		"a death piece built through _piece_materials keeps wreck_part_space and intact tilt scale (%.3f vs %.3f)" % [tc, th])
	# run 5, kept by main's issue 3212 fix: _trace_tell stores pure CPU tell_edges (and tell_arrays) on the worker, no ArrayMesh off the main thread
	var tell_pcs := [
		{"L": 14.5, "surfs": [{"interior": false}], "_seal": {"edges": {Vector2i(0, 1): Vector3i(0, 0, 1)}, "ends": {Vector2i(0, 1): AABB(Vector3.ZERO, Vector3(1000, 0, 0))}}},
		{"L": 14.5, "surfs": [{"interior": false}], "_seal": {"edges": {Vector2i(0, 1): Vector3i(0, 0, 1)}, "ends": {Vector2i(0, 1): AABB(Vector3.ZERO, Vector3(1000, 0, 0))}}},
	]
	DEATH._trace_tell(tell_pcs)
	_ok(not tell_pcs[0].has("tell_mesh") and tell_pcs[0].get("tell_edges", PackedVector3Array()).size() == 2,
		"_trace_tell defers ArrayMesh creation off the worker thread by storing tell_edges")
	holder.free()
	piece_node.free()

	fx.remove_ship("trimmed")
	target.free()
	fx.free()
	print("PASS trim pilot fragments, debris and section cut maps" if fails == 0 else "FAIL trim pilot fragments: %d" % fails)
	quit(0 if fails == 0 else 1)
