extends SceneTree
# Exercise the same load, warm draws, breach, death and belt on both sides of the switch.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WORLD := preload("res://world/world.gd")
const FLAG := "VS_LOSSLESS_PERF"
var failures := 0


func _init() -> void:
	GUARD.arm(self, "lossless_perf_4037_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + label)


func _part(holder: Node3D, label: String, size: Vector3) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = 19
	box.subdivide_depth = 4
	var mesh := ArrayMesh.new()
	var arrays := box.get_mesh_arrays()
	if label == "armor": arrays[Mesh.ARRAY_TEX_UV2] = arrays[Mesh.ARRAY_TEX_UV]
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.resource_name = label
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	holder.add_child(mi)
	return mi


func _draws(fx: FX, ship: SHIP, armor: MeshInstance3D, room: MeshInstance3D, enabled: bool) -> void:
	var tmp := Node3D.new()
	var source := armor.get_active_material(0)
	# A compressed UV1-only triangle gains indices when cut. The box is already indexed.
	var mask := ((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var hull_fmt := (armor.mesh as ArrayMesh).surface_get_format(0) & mask
	var probe_fmt := (hull_fmt & ~(Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FORMAT_TEX_UV2)) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var probe := MeshInstance3D.new()
	probe.mesh = FX.STAGE_IN._triangle(probe_fmt)
	probe.material_override = source
	ship.meshes.append(probe)
	fx._warm_hull_meshes(tmp, ship, {}, 0)
	ship.meshes.pop_back()
	probe.free()
	var damage := fx.hull_damage_template(source, ship.hull.L, false)
	var power := fx.hull_damage_template(source, ship.hull.L, false, true)
	var wreck := HULL.wreck_copy_shader(power.shader)
	var dark := fx.dark_interior(room.get_active_material(0))
	var dark_draws := 0
	var formats := {}
	for child: MeshInstance3D in tmp.get_children():
		if child.mesh == room.mesh and child.get_active_material(0) == dark:
			dark_draws += 1
		var paint := child.material_override as ShaderMaterial
		if paint == null or paint.shader not in [damage.shader, power.shader, wreck]: continue
		var fmt := (child.mesh as ArrayMesh).surface_get_format(0) & mask
		var key := [paint.shader, fmt]
		formats[key] = int(formats.get(key, 0)) + 1
	var cut_fmt := probe_fmt | Mesh.ARRAY_FORMAT_INDEX
	_check(formats.get([wreck, cut_fmt], 0) == int(enabled), "one compressed UV1-only indexed wreck draw")
	_check(dark_draws == int(enabled), "actual dark room draw")
	_check(formats.size() == 5 * int(enabled), "no extra layouts for already indexed surfaces")
	for key in [[wreck, hull_fmt], [wreck, probe_fmt], [damage.shader, cut_fmt], [power.shader, cut_fmt]]:
		_check(formats.get(key, 0) == int(enabled), "one draw per shader and format %s" % [key])
	tmp.free()


func _battle(enabled: bool) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.setup({"quality": "high", "seed": 4037})
	fx.defer_initial_cuts = true
	var holder := Node3D.new()
	world.add_child(holder)
	holder.set_meta("voidsworn_destruct", {"version": 1, "seams": [{"p": [0, 0, 0], "n": [1, 0, 0]}],
		"interior_materials": ["deck", "liner_inside_skin"]})
	var room := _part(holder, "deck", Vector3(14, 1, 2))
	var armor := _part(holder, "armor", Vector3(20, 3, 5))
	var skin := _part(holder, "liner_inside_skin", Vector3(18, 2, 4))
	fx.add_ship("test", holder, {"meshes": [room, armor, skin], "cls": "Cruiser", "shielded": false})
	var ship := fx.ship("test")
	_check(ship.hull.authored and room in ship.meshes and room.get_parent().name == &"interior_rooms"
		and room.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "grouped room retained")
	_check(room.has_meta("fx_sealed_interior") == enabled and room.visible != enabled, "intact room")
	_check(skin.visible and not skin.has_meta("fx_sealed_interior") and armor.visible, "liner and armor visible")
	var state: int = fx.rng.state
	_draws(fx, ship, armor, room, enabled)
	_check(await fx.prepare_battle_hulls(), "load finishes")
	fx.manual = true
	_check(ship._orig.is_empty() != enabled, "only enabled load gathers")
	var gathered := BREACH.gather(ship)
	_check(gathered.size() == 3 and (not enabled or ship._orig == gathered), "same originals as first hit")
	ship._dmg_request(fx)
	_check(not ship.damage_pending() and ship.damage_revision == 0, "empty request leaves pristine cut intact")
	var hole := BREACH.hole(ship.hull, Vector3(0, 1.5, 0), Vector3.UP, 1.0, 0.0, 0.0, 0.3)
	var original := ship._orig
	ship._ents[1].append(hole)
	ship._dmg_request(fx)
	ship.flush_damage(fx)
	_check(not enabled or is_same(original, ship._orig), "first hit uses prepared originals")
	var damage := ship._dmg_drawn_surfs
	_check(room.is_visible_in_tree(), "cut opens room")
	ship._ents[1].clear()
	ship._dmg_request(fx)
	ship.flush_damage(fx)
	_check(room.visible != enabled, "repair closes last mouth")
	_check(fx.rng.state == state, "warm-up, preparation and mouths leave FX RNG unchanged")
	var geometry := gathered.map(func(sd): return [sd.xf, sd.arrays, sd.interior])
	fx.death(ship.id, "blast")
	DEATH._power_down_step(fx, ship, -1)
	_check((room.get_surface_override_material(0) == null) == enabled, "power-down skips only hidden room")
	for i in 480:
		fx.step(1.0 / 60.0)
		if ship.has_meta("death_hidden"): break
		await process_frame
	var pieces := world.find_children("WreckHull", "MeshInstance3D", true, false)
	_check(pieces.size() >= 2, "authored ship splits")
	for piece in pieces:
		_check(piece.is_visible_in_tree() and not piece.has_meta("fx_sealed_interior"), "visible wreck piece")
	world.free()
	FX.drain_retired()
	return [geometry, damage, state, pieces.size()]


# Observe Batch.add before it groups by mesh and shadow, so order and every spin seed are comparable.
class Rocks:
	var rows := []
	func add(mesh, _mat, shadow, xf, axis, rate, seed_v, scorch := false) -> void:
		rows.append([mesh, shadow, xf, axis, rate, seed_v, scorch])


func _rocks() -> Array:
	var w := WORLD.new()
	w.setting = {"seed": 4037, "rocks": 1.0}
	w._center = Vector3(25, 17, -40)
	w._lo = w._center - Vector3(120, 0, 70)
	w._hi = w._center + Vector3(120, 0, 70)
	w._rng.seed = 4037
	w._batch = Rocks.new()
	w._mats = {"stone": ShaderMaterial.new(), "stone|hero": ShaderMaterial.new()}
	w.blocker(w._center, "stone")
	var blockers: int = w._batch.rows.size()
	w.fields("belt", "stone")
	var result := [w._batch.rows, blockers, w._rng.state, w.notes]
	w.free()
	return result


func _compare(old: Array, new: Array) -> void:
	var rows: Array = new[0]
	_check(new.slice(1) == old.slice(1) and rows.size() == old[0].size(), "layer counts and world RNG")
	var below := 0
	var horizon := 0
	var far := 0
	for i in mini(rows.size(), old[0].size()):
		var a: Array = old[0][i]
		var b: Array = rows[i]
		_check(a.slice(2) == b.slice(2), "transform, spin, seed and scorch for rock %d" % i)
		if i < new[1]:
			_check(a == b and b[1] and (i > 0 or not b[0].ends_with("_lo")), "unchanged blocker and satellites")
		elif i < new[1] + 80:
			var shadow: bool = b[2].origin.y >= 17.0 - 40.0
			_check(a[0] == b[0] and a[1] and b[1] == shadow, "edge detail and shadow")
			if shadow: horizon += 1
			else: below += 1
		else:
			_check(b[0] == a[0].trim_suffix("_lo") + "_lo" and not b[1], "distant scan")
			if a[0] != b[0]: far += 1
	_check(below > 0 and horizon > 0 and far > 7 and rows.size() > 600, "both edge bands and distant layers exercised")
	print(new[3], " trimmed shadows=", below, " reduced scans=", far)


func _run() -> void:
	OS.set_environment(FLAG, "0")
	var legacy := await _battle(false)
	var rocks := _rocks()
	OS.set_environment(FLAG, "false")
	_check(not SHIP.lossless_perf_enabled() and _rocks() == rocks, "false restores legacy")
	OS.set_environment(FLAG, "1")
	var enabled := await _battle(true)
	_check(legacy == enabled, "same geometry, RNG and wreck count")
	var reduced := _rocks()
	_compare(rocks, reduced)
	OS.unset_environment(FLAG)
	_check(SHIP.lossless_perf_enabled() and _rocks() == reduced, "enabled by default")
	FX.clear_static()
	WORLD.WR.clear_static()
	print("lossless_perf_4037_check failures=", failures)
	quit(1 if failures else 0)
