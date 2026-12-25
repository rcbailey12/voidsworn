extends SceneTree
## Issue 3064 (R546, R554 slice item 4): every Jolt death debris body wears the dying ship's own hull. Its outer face
## binds that hull's colour, ORM and normal maps at the patch it tore from, and its inner face and torn wall use the
## faction's shared interior roles (the same section path as the hit fragments, the wound and the wreck). It counts
## every body a real death throws, plus the late fallback shard after the hull is hidden, and fails on any plate in the
## generic faction paint, or on a high-quality death whose only body is that synthetic late fallback (Neon look r1). Headless with textured fixture hulls; death_debris_hull_probe.gd runs it on the built
## V16_37 and I15_11.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const PILOT := preload("res://fx/layers/pilot.gd")

# The two slice ships first (V16_37 Sunward attacker, I15_11 Glasswright target), then the other plate factions.
const FIXTURES := [["V16_37", "sunward"], ["I15_11", "glasswrights"], ["C15s_23", "hullbreakers"], ["H10_23", "meridian"],
	["D21_23", "eclipse"]]
const STEP := 1.0 / 60.0

var failures := 0
var totals := {"bodies": 0, "real": 0, "hull": 0, "generic": 0}


func _init() -> void:
	GUARD.arm(self, guard_name(), 280.0)
	_run.call_deferred()


func guard_name() -> String:
	return "death_debris_hull_check"


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		print("  FAIL ", label)


# Each case: [ship row, VS_LAYER_SPLIT value ("" is the set players get), quality]. Low quality throws the kinematic
# chip instead.
func plan() -> Array:
	var cases := []
	for row in rows():
		cases.append([row, "", "high"])
	cases.append([rows()[0], "", "low"])
	return cases


func _run() -> void:
	if not prepare():
		quit(1)
		return
	_static_checks()
	var old := OS.get_environment("VS_LAYER_SPLIT")
	for case in plan():
		OS.set_environment("VS_LAYER_SPLIT", case[1])
		LAYERS.reset()
		await _death(case[0], case[1], case[2])
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	if fixture_stage(): await _kept_stage()
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	check(totals["bodies"] > 0, "the deaths threw debris bodies to check")
	print("DEATH_DEBRIS_HULL total bodies=%d real=%d hull=%d generic=%d" % [totals["bodies"], totals["real"], totals["hull"],
		totals["generic"]])
	print("%s: %s (%d failures)" % [guard_name(), "PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


func prepare() -> bool:
	return true


func fixture_stage() -> bool:
	return true


func rows() -> Array:
	return FIXTURES


func _static_checks() -> void:
	var code: String = DEBRIS.PLATE_SHADER
	check(code.contains(RUPTURE.SECTION) and code.contains("section_colour(") and code.contains("interior_roles"),
		"the plate's inner face and torn wall use the shared interior section path")
	check(code.contains("hull_orm") and code.contains("hull_normal") and not code.contains("cut_col"),
		"the plate reads the hull's ORM and normal maps, with no separate cut pigment")
	var r := RandomNumberGenerator.new()
	r.seed = 77
	var arrays: Array = (DEATH.shard_mesh(r, 0.8)[0] as ArrayMesh).surface_get_arrays(0)
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var walls := 0
	var outer := 0
	var inner := 0
	for c in colours:
		if c.g > 0.5: walls += 1
		elif c.b > 0.5: outer += 1
		else: inner += 1
	check(uv.size() == colours.size() and walls > 0 and outer > 0 and inner > 0,
		"the plate mesh marks its outer face, inner face and torn wall, and carries the flat chart")


# A textured hull: its own colour, ORM and normal maps, so a plate that wears it can be told from the faction paint.
func hull_material(code: String) -> ORMMaterial3D:
	var paint := Image.create(16, 16, false, Image.FORMAT_RGB8)
	var seed_colour := Color.from_hsv(float(hash(code) % 360) / 360.0, 0.5, 0.7)
	for y in 16:
		for x in 16:
			paint.set_pixel(x, y, seed_colour.darkened(0.25 * float((x / 4 + y / 4) % 2)))
	var orm := Image.create(4, 4, false, Image.FORMAT_RGB8)
	orm.fill(Color(1.0, 0.55, 0.8))
	var normal := Image.create(4, 4, false, Image.FORMAT_RGB8)
	normal.fill(Color(0.6, 0.45, 1.0))
	var m := ORMMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(paint)
	m.orm_texture = ImageTexture.create_from_image(orm)
	m.normal_enabled = true
	m.normal_texture = ImageTexture.create_from_image(normal)
	m.roughness = 0.7
	m.metallic = 0.6
	return m


func make_ship(fx, world: Node3D, row: Array) -> Variant:
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 5)
	box.subdivide_width = 39
	box.subdivide_height = 3
	box.subdivide_depth = 7
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, hull_material(row[0]))
	mi.mesh = mesh
	holder.add_child(mi)
	holder.set_meta("voidsworn_destruct", {"version": 1, "seams": [{"p": [-4.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]},
		{"p": [4.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}], "interior_materials": [], "machines": []})
	fx.add_ship(row[0], holder, {"faction": row[1], "cls": "Cruiser", "size": 1.0, "shielded": false})
	return fx.ship(row[0])


# Every finish a plate may wear: the live hull's source materials (hull and parts atlases), as the fragments read them.
func hull_maps(s) -> Array:
	var out := []
	for mi: MeshInstance3D in s.meshes:
		if not is_instance_valid(mi) or mi.mesh == null: continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i)
			if m is ShaderMaterial and m.has_meta("fx_hull_source"): m = m.get_meta("fx_hull_source")
			if m is BaseMaterial3D and (m as BaseMaterial3D).albedo_texture != null:
				var maps: Array = preload("res://fx/fx_fragments.gd").finish_maps(m)
				if not maps in out: out.append(maps)
			if m is ShaderMaterial and m.get_shader_parameter("hull_color") is Texture2D:
				var live := [m.get_shader_parameter("hull_color"), null, null]
				if m.has_meta("fx_hull_source"):
					var src: Array = preload("res://fx/fx_fragments.gd").finish_maps(m.get_meta("fx_hull_source"))
					live = [live[0], src[1], src[2]]
				if not live in out: out.append(live)
	return out


func _death(row: Array, mode: String, quality: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 60, 1)
	cam.look_at(Vector3.ZERO)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": quality, "camera": cam, "shake": 0.0, "seed": 3064})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	var s = make_ship(fx, world, row)
	if mode == "": check(LAYERS.resolved() == LAYERS.DEFAULT, "the death runs on the layer set players get")
	var tag := "%s %s layers=%s %s" % [row[0], row[1], mode if mode != "" else "shipped", quality]
	if s == null:
		check(false, tag + ": ship did not load")
		world.free()
		return
	var maps := hull_maps(s)
	check(not maps.is_empty(), tag + ": the hull has a colour map to wear")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000 and not (s.get_meta("cut_job", {}) as Dictionary).get("built", false):
		fx.step(STEP)
		await process_frame
	var id: String = s.id
	fx.death(id, "blast")
	var seen := {}
	var chips := {}
	for frame in 300:
		await physics_frame
		fx.step(STEP)
		_collect(fx, id, seen)
		_collect_chips(world, chips)
	# Neon look r1: the real death must throw its own bodies; the late fallback below never counts toward that.
	var real := seen.size() + chips.size()
	if quality != "low":
		check(real > 0, tag + ": the real death threw Jolt debris bodies, not only the late fallback shard")
	totals["real"] += real
	# A late beat after the hull is hidden still throws the fallback shard in the same finish.
	DEATH._spawn_pilot_fallback(fx, s, s.xf() * s.hull.c, Vector3.RIGHT, s.hull.L * 0.03, DEATH.STORY_DEBRIS_DAMP, s.xf())
	_collect(fx, id, seen)
	_collect_chips(world, chips)
	var hull := 0
	var generic := 0
	var bodies := seen.size() + chips.size()
	var roles := RUPTURE.section_roles(RUPTURE.interior_of(row[1]))
	for mesh: MeshInstance3D in seen.values() + chips.values():
		var finish := str(mesh.get_meta("debris_finish", "none"))
		var mat := mesh.material_override as ShaderMaterial
		if finish == "faction_fallback" or finish == "none" or mat == null: generic += 1
		var worn := [] if mat == null else [mat.get_shader_parameter("hull_color"), mat.get_shader_parameter("hull_orm"),
			mat.get_shader_parameter("hull_normal")]
		var ok: bool = mat != null and finish == "hull_texture" and mat.get_shader_parameter("textured") == true \
			and worn in maps and mat.get_shader_parameter("has_orm") == (worn[1] != null) \
			and mat.get_shader_parameter("interior_roles") == roles
		if ok: hull += 1
	check(bodies > 0, tag + ": the death threw at least one debris body")
	check(hull == bodies and generic == 0, "%s: %d of %d debris bodies wear the hull's own maps, %d generic" % [tag, hull, bodies, generic])
	print("DEATH_DEBRIS_HULL %s bodies=%d real=%d hull=%d generic=%d" % [tag, bodies, real, hull, generic])
	totals["bodies"] += bodies
	totals["hull"] += hull
	totals["generic"] += generic
	world.free()
	await process_frame


# Artoo on PR 3083: a kept battle stage (issue 3055) runs battle B on battle A's effects. After A's death and the park,
# every plate is hidden in the neutral material with no finish, A's hull maps are gone, and B's death wears only B.
func _kept_stage() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "seed": 3064})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	var a = make_ship(fx, world, FIXTURES[2])
	var a_maps := hull_maps(a)
	fx.death(a.id, "blast")
	for frame in 120:
		await physics_frame
		fx.step(STEP)
	var thrown: int = fx.dstate["debris"].filter(func(b): return b.visible).size()
	DEATH.park_debris(fx)
	var clean := true
	for b in fx.dstate["debris"]:
		var mesh := b.get_node("mesh") as MeshInstance3D
		clean = clean and not b.visible and b.sleeping and not b.has_meta("debris_piece") \
			and mesh.material_override == fx.dstate["debris_mat"] and not mesh.has_meta("debris_finish")
	check(thrown > 0 and clean and not fx.dstate.has("body_plate_materials"),
		"kept stage: after battle A (%d plates) every plate is parked hidden and neutral, A's maps dropped" % thrown)
	var b_ship = make_ship(fx, world, FIXTURES[3])
	var b_maps := hull_maps(b_ship)
	fx.death(b_ship.id, "blast")
	for frame in 120:
		await physics_frame
		fx.step(STEP)
	var stale := 0
	var shown := 0
	for b in fx.dstate["debris"]:
		if not b.visible: continue
		shown += 1
		var mat := (b.get_node("mesh") as MeshInstance3D).material_override as ShaderMaterial
		var worn = mat.get_shader_parameter("hull_color") if mat != null else null
		if str(b.get_meta("debris_piece", {}).get("leash", "")) != b_ship.id or not [worn, mat.get_shader_parameter("hull_orm"),
				mat.get_shader_parameter("hull_normal")] in b_maps:
			stale += 1
	var held := 0
	for key in fx.dstate.get("body_plate_materials", {}):
		if (key as Array).slice(1, 4) in a_maps: held += 1
	print("DEATH_DEBRIS_HULL kept stage A plates=%d parked_clean=%s B plates=%d stale=%d A_maps_held=%d" % [thrown, clean, shown, stale, held])
	check(shown > 0 and stale == 0 and held == 0,
		"kept stage: battle B shows %d plates, %d stale, %d of A's hull maps still held" % [shown, stale, held])
	world.free()
	await process_frame


func _collect(fx, id: String, seen: Dictionary) -> void:
	for b in fx.dstate.get("debris", []):
		if not is_instance_valid(b) or not b.visible: continue
		if str(b.get_meta("debris_piece", {}).get("leash", "")) != id: continue
		seen[b] = b.get_node("mesh")


func _collect_chips(node: Node, chips: Dictionary) -> void:
	for child in node.get_children():
		if child is MeshInstance3D and child.name.begins_with("pilot_cold_cut_chip"): chips[child] = child
		_collect_chips(child, chips)
