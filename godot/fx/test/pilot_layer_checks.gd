extends RefCounted

const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const CORE := preload("res://fx/layers/core.gd")
const LOOK := preload("res://fx/faction_look.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const BOOK := preload("res://fx/layers/book.gd")
const WW := preload("res://fx/weapon_weight.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SV := preload("res://render/ship_view.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const HULL_INTERIOR := preload("res://fx/fx_hull.gd")
const RENDER_LOOK := preload("res://render/look.gd")
const MAPS := {"sunward_death": ["flash", "core", "sparks"],
	"glasswright_death": ["flash", "core"], "sunward_heavy_hit": ["flash", "core", "scorch"]}
const SUNWARD_PLATES := 12
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}
const LUMA := Vector3(0.2126, 0.7152, 0.0722)
const PILOT_SOOT_PER_WARM := 2.5  # Issue 2908 run 7: soot pixels per warm flame pixel, at most

var fails := 0
var hit_contact := Vector3.INF  # Hull-local point from the volley, independent of the effects it spawns.
var _fault := false
var _hit_origins := {}
var _max_hit_distance := 0.0


class GlintProbe extends POOLS.Pool:
	var route: String
	var sprites: Array[PackedFloat32Array] = []

	func emit(p: PackedFloat32Array) -> void:
		var sprite := route == "spr" and int(p[18]) in [0, FX.HOT_FLECK_SPRITE, SH.TICK_EMBER]
		var streak := route == "stk" and int(p[19]) == FX.SPARK_KIND and is_equal_approx(p[1], 1.0)
		var layer := route == "lsp" and int(p[3]) == 2
		if sprite or streak or layer: sprites.append(p)
		super.emit(p)


func _watch_glints(fx) -> Array[GlintProbe]:
	var probes: Array[GlintProbe] = []
	var sparks = load("res://fx/layers/sparks.gd")
	if LAYERS.on("sparks"): sparks.pool(fx)
	for route in ["spr", "stk", "lsp"]:
		if not fx.pools.has(route): continue
		var probe := GlintProbe.new(512, null, fx, "glint_probe_" + route, POOLS.quad_shape())
		probe.route = route
		fx.pools[route] = probe
		probes.append(probe)
	return probes


func _glint_near_shard(p: Vector3, solid: MeshInstance3D) -> bool:
	if not solid.is_visible_in_tree() or solid.is_queued_for_deletion(): return false
	var size := solid.mesh.get_aabb().size
	var width := minf(size.x, size.z)
	return _distance_to_hull(solid.mesh.get_faces(), solid.to_local(p)) <= width


func _check(ok: bool, label: String) -> void:
	if not ok:
		print("  FAIL pilot " + label)
		fails += 1


# The headless look bench uses this on the real V16_37 capture row. A ray through
# the projected point must touch a hull triangle, not just its box or convex outline.
func _inside_silhouette(cam: Camera3D, ship, p: Vector3) -> bool:
	if cam.is_position_behind(p): return false
	var screen := cam.unproject_position(p)
	var inv: Transform3D = ship.xf().affine_inverse()
	var origin := inv * cam.project_ray_origin(screen)
	var axis := (inv.basis * cam.project_ray_normal(screen)).normalized()
	return not ship.hull.ray(origin, axis).is_empty()


func _near_hit_contact(ship, local: Vector3) -> bool:
	# Allow movement within one bench tick and a small normal lift, not an offset at ship scale.
	return local.distance_to(hit_contact) <= float(ship.hull.L) * 0.01


func _sample_origin(cam: Camera3D, ship, kind: String, key, p: Vector3, follow := false) -> void:
	if not _hit_origins.has(kind): _hit_origins[kind] = {}
	var seen: Dictionary = _hit_origins[kind]
	if seen.has(key) and (not follow or not seen[key]): return
	var inside := _inside_silhouette(cam, ship, p)
	var local: Vector3 = ship.xf().affine_inverse() * p
	var attached := _near_hit_contact(ship, local)
	_max_hit_distance = maxf(_max_hit_distance, local.distance_to(hit_contact))
	seen[key] = inside and attached
	_check(inside, "%s origin %s projects outside V16_37 at camera %d" % [kind, p, int(cam.r)])
	_check(attached, "%s origin is %.4f hull units from the contact at camera %d" %
		[kind, local.distance_to(hit_contact), int(cam.r)])


func sample_hit_origins(cam: Camera3D, fx: FX, ship) -> void:
	for pic in ship._dmg_root.get_children():
		if not pic is MeshInstance3D or not pic.has_meta("pilot_kind") or pic.is_queued_for_deletion(): continue
		var layer := str(pic.get_meta("fx_picture_kind"))
		if layer not in ["flash", "core"]: continue
		_sample_origin(cam, ship, layer, pic.get_instance_id(), pic.global_position, true)
	for pic in fx.get_children():
		if not pic is MeshInstance3D or pic.get_meta("metal_hit_ejecta", "") != "droplets" or not pic.visible: continue
		_sample_origin(cam, ship, "droplets", Vector2i(pic.get_instance_id(), pic.get_meta("pic_gen")), pic.global_position)
	for row in fx.pools["plate"].particles:
		# POOLS.pack stores tint/heat first, then birth position and time (a0).
		_sample_origin(cam, ship, "plate", Vector2(row[7], row[17]), Vector3(row[4], row[5], row[6]))


func finish_hit_origins(cam: Camera3D, ship) -> bool:
	_check(not _inside_silhouette(cam, ship, ship.to_world(ship.hull.c) + cam.global_basis.x * ship.hull.L * 2.0),
		"off-hull control fails the silhouette check")
	var contact_world: Vector3 = ship.to_world(hit_contact)
	var screen := cam.unproject_position(contact_world)
	var along_ray := contact_world + cam.project_ray_normal(screen) * float(ship.hull.L) * 0.25
	_check(cam.unproject_position(along_ray).distance_to(screen) < 0.05 and _inside_silhouette(cam, ship, along_ray),
		"along-ray control still passes the silhouette check at the same pixel")
	_check(not _near_hit_contact(ship, ship.xf().affine_inverse() * along_ray),
		"along-ray control fails the hull-local contact check")
	for kind in ["flash", "core", "droplets", "plate"]:
		var n: int = _hit_origins.get(kind, {}).size()
		var minimum: int = {"flash": 2, "core": 1, "droplets": 2, "plate": 2}[kind]
		_check(n >= minimum, "camera %d saw only %d %s origins, expected at least %d" % [int(cam.r), n, kind, minimum])
	var plate_times: Array = _hit_origins.get("plate", {}).keys().map(func(key: Vector2): return key.x)
	if plate_times.size() >= 2:
		_check(plate_times.max() - plate_times.min() > 0.10, "camera %d checked plate births from both hit beats" % int(cam.r))
	print("PILOT_HIT_CONTACT %s %s camera %d: %d flashes, %d cores, %d droplets, %d plates, max error %.4f hull units" %
		["PASS" if fails == 0 else "FAIL", ship.hull.code, int(cam.r), _hit_origins.get("flash", {}).size(),
			_hit_origins.get("core", {}).size(), _hit_origins.get("droplets", {}).size(), _hit_origins.get("plate", {}).size(), _max_hit_distance])
	return fails == 0


func _ship(world: Node3D, fx: FX, code: String, faction: String, paint: Material = null, pose := Transform3D.IDENTITY):
	var ship := Node3D.new()
	world.add_child(ship)
	var hull := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(12, 3, 4)
	mesh.subdivide_width = 14
	mesh.material = paint
	if paint != null:
		var baked := ArrayMesh.new()
		baked.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.get_mesh_arrays())
		baked.surface_set_material(0, paint)
		hull.mesh = baked
	else:
		hull.mesh = mesh
	hull.transform = pose
	ship.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	ship.add_child(core)
	fx.add_ship(code, ship, {"cls": "Cruiser", "faction": faction, "size": 1.0, "meshes": [hull], "cut_on_arrival": false})
	return fx.ship(code)


func _drawn(root: Node, field: String) -> Dictionary:
	var found := {}
	for child in root.get_children():
		# Issue 2908 run 5: the split's side lobes and second scrap burst are extra cards of the same layer.
		if child.has_meta(field) and child is Node3D and child.is_visible_in_tree() and not child.get_meta("split_extra", false):
			var key: String = child.get_meta(field)
			_check(not found.has(key), "duplicate " + key)
			found[key] = child
		found.merge(_drawn(child, field), true)
	return found


func _mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node
	for child in node.get_children():
		var result := _mesh(child)
		if result != null:
			return result
	return null


func _bound_maps(world: Node3D, key: String) -> void:
	var live := _drawn(world, "pilot_kind")
	_check(live.size() == MAPS[key].size(), "%s drew exactly its authored layers" % key)
	for layer in MAPS[key]:
		var pack := PILOT.HIT if key == PILOT.SUNWARD else key
		var kind := "lw_%s_%s" % [layer, pack]
		var node := live.get(kind) as MeshInstance3D
		var m := node.material_override as ShaderMaterial if node != null else null
		_check(m != null and node.mesh != null and m.shader != null, kind + " has a drawn quad and shader")
		if m == null or m.shader == null:
			continue
		var uniforms := m.shader.get_shader_uniform_list()
		_check(uniforms.any(func(u): return str(u["name"]) == "pilot_origin"), kind + " shader compiled")
		if _fault and key == PILOT.SUNWARD and layer == "core":
			m.set_shader_parameter("motion", null)
		for uniform in CHANNELS:
			var tex := m.get_shader_parameter(uniform) as Texture2D
			var path := PILOT.DIR + "%s/%s_%s.png" % [kind, kind, CHANNELS[uniform]]
			_check(tex != null and tex.resource_path == path, kind + " unbound or wrong " + uniform)


# Headless samples the bound flipbook and the actual shader's colour ramp in
# linear light. This measures source pixels before depth, tonemapping and bloom.
# The UV roll and optical flow move these texels, but do not colour them.
func _fire_pixels(mat: ShaderMaterial) -> void:
	var ramp := mat.get_shader_parameter("metal_fire_ramp") as GradientTexture1D
	_check(ramp != null, "Sunward split binds the shared metal palette")
	if ramp == null: return
	var images: Array[Image] = []
	for uniform in ["atlas", "thickness"]:
		var tex := mat.get_shader_parameter(uniform) as Texture2D
		var im := Image.new()
		if tex == null or im.load_png_from_buffer(FileAccess.get_file_as_bytes(tex.resource_path)) != OK:
			_check(false, "Sunward fire pixel sample cannot read " + uniform)
			return
		images.append(im)
	var cell := images[0].get_width() >> 2
	var w := int(PILOT.IMPACT_CROP * cell)
	var root_uv: Vector2 = mat.get_shader_parameter("pilot_origin")
	var lo := Vector2i(root_uv * cell) - Vector2i(w / 2, w / 2)
	var life := float(mat.get_shader_parameter("lifetime"))
	var end := float(mat.get_shader_parameter("impact_cell_end"))
	var roll := float(mat.get_shader_parameter("fire_roll_end"))
	var peak := float(mat.get_shader_parameter("split_fire_peak_s"))
	var clock := float(mat.get_shader_parameter("split_fire_clock_s"))
	var hold := float(mat.get_shader_parameter("split_fire_hold_s"))
	_check(is_equal_approx(clock, CORE.sunward_scale("cruiser", false, 1.0).y) and roll > 0.0 and roll < 1.0,
		"Sunward cruiser keeps the existing opening flipbook clock")
	if clock <= 0.15 or life <= hold or roll <= 0.0 or roll >= 1.0: return
	_check(peak > 0.10 and peak < 0.25, "the opening gap's fire swells after ignition")
	var gain: float = RENDER_LOOK.FX_GAIN[RENDER_LOOK.TONEMAP]
	# Run 9: the heart and the +0.1 s streak top are white-gold (fire_flame at the ramp's top), not the ramp's cream.
	var heart := _flame(ramp, 1.0, 2.0, 4.0, gain)
	var soft := float(mat.get_shader_parameter("soft_flash"))
	var white_max := 0.0
	var late_white := 0
	for age_s: float in [0.05, 0.10, 0.15, 0.16, 0.20, 0.30, 0.40, 0.45, 0.50, 0.60, 0.65, 0.70]:
		var old_age := clampf(age_s / clock, 0.0, 1.0)
		var held_age := lerpf(0.15 / clock, roll * 0.86, clampf((age_s - 0.15) / (life - 0.15), 0.0, 1.0))
		var age := lerpf(old_age, held_age, smoothstep(0.15, 0.24, age_s))
		var frame := lerpf(1.0, 3.0, smoothstep(0.0, roll, age)) + (end - 3.0) * smoothstep(roll, 1.0, age)
		var a := floori(frame)
		var b := a + 1
		var blend := frame - a
		var uv_a := Vector2i(a % 4, a >> 2) * cell + lo
		var uv_b := Vector2i(b % 4, b >> 2) * cell + lo
		var cooling := smoothstep(0.13, 0.25, minf(age_s, 0.15))
		var fade := (1.0 - smoothstep(0.70, 1.0, age)) * lerpf(1.0, 0.45 * sin(age * PI), soft)
		var lit := 0
		var warm := 0
		var white := 0
		var dark := 0
		var thin := 0
		var soot := 0
		var soot_far := 0
		var warm_gr := 0.0
		var power := 0.0
		var tongue_max := 0.0
		var tongue_blue := 0.0
		var swell := lerpf(0.54, 1.0, smoothstep(0.0, peak, age_s)) * (1.0 - smoothstep(hold, life, age_s))
		var heart_r := lerpf(0.075, 0.035, smoothstep(0.15, 0.40, age_s))
		var burn := 1.0 - smoothstep(0.38, hold, age_s)
		var glow_r := lerpf(0.16, 0.10, smoothstep(0.15, 0.45, age_s))
		# Run 9: mean noise (0.5) and mean volume light (0.5) on the tongue relief and the late soot breakup.
		var relief_f := lerpf(0.82, 1.18, 0.5) * lerpf(0.90, 1.08, 0.5)
		# Run 10: the cut rises from +0.30 s, so the late flame shrinks to its hot ridges; it thins to embers by +0.56 s.
		var late_cut := 0.08 * smoothstep(0.30, 0.56, age_s)
		var ember_fade := lerpf(1.0, 0.30, smoothstep(0.40, 0.56, age_s))
		var late := smoothstep(0.34, 0.52, age_s)
		# Run 7: mean billow (0.5) and mean lit (0.5) for the soot's dark-to-lit relief.
		var relief := 0.5 * lerpf(0.70, 1.20, 0.5)
		var soot_base := Color(PILOT.SPLIT_SOOT_DARK, PILOT.SPLIT_SOOT_DARK, PILOT.SPLIT_SOOT_DARK).lerp(
			Color(PILOT.SPLIT_SOOT_LIT, PILOT.SPLIT_SOOT_LIT, PILOT.SPLIT_SOOT_LIT), relief * relief) * Color(1.0, 0.92, 0.86) * gain
		for y in range(0, w, 2):
			for x in range(0, w, 2):
				var p := Vector2i(x, y)
				var density := lerpf(images[0].get_pixelv(uv_a + p).a, images[0].get_pixelv(uv_b + p).a, blend)
				var keep := lerpf(images[1].get_pixelv(uv_a + p).b, images[1].get_pixelv(uv_b + p).b, blend)
				var ridge := smoothstep(0.11, 0.43, keep)
				var radius := (Vector2(p) / float(w) - Vector2(0.5, 0.5)).length()
				var hot_open := smoothstep(0.26, 0.52, keep) * (1.0 - smoothstep(0.03, 0.11, radius)) \
					* (1.0 - smoothstep(0.09, 0.15, age_s)) * (1.0 - soft)
				var open_white := smoothstep(0.46, 0.62, keep)
				var glow := smoothstep(0.34, 0.48, keep) * (1.0 - smoothstep(glow_r * 0.45, glow_r, radius)) \
					* smoothstep(0.11, 0.17, age_s) * (1.0 - smoothstep(0.36, 0.50, age_s)) * (1.0 - soft)
				var hot_late := smoothstep(0.40, 0.52, keep) * (1.0 - smoothstep(heart_r * 0.40, heart_r, radius)) \
					* smoothstep(0.11, 0.17, age_s) * (1.0 - smoothstep(0.30, 0.42, age_s)) * (1.0 - soft)
				var flame := _vivid(ramp, lerpf(0.30, 0.60, ridge), lerpf(0.60, 1.30, ridge))
				var embers := _vivid(ramp, 0.28, 0.36 * ridge)
				var deep := smoothstep(0.22, 0.62, keep)
				var tongue := _flame(ramp, lerpf(0.40, 0.66, deep) * lerpf(0.90, 1.0, burn),
					lerpf(PILOT.SPLIT_TONGUE_GAIN[0] * 0.80, PILOT.SPLIT_TONGUE_GAIN[1], deep) * lerpf(0.80, 1.0, burn) * relief_f,
					PILOT.SPLIT_FLAME_CAP, gain)
				var cooling_flame := (flame * gain).lerp(embers * gain, cooling).lerp(tongue, smoothstep(0.15, 0.22, age_s)) * lerpf(1.0, 0.46, soft)
				cooling_flame = cooling_flame.lerp(_flame(ramp, 0.80, PILOT.SPLIT_GLOW_GAIN, PILOT.SPLIT_GLOW_CAP, gain), glow * 0.85)
				# Run 10: the hot gold filaments, at mean noise (0.5).
				var filament := smoothstep(0.30, 0.48, keep) * smoothstep(0.46, 0.66, 0.5) \
					* smoothstep(0.13, 0.19, age_s) * (1.0 - smoothstep(0.36, 0.50, age_s)) * (1.0 - soft)
				cooling_flame = cooling_flame.lerp(_flame(ramp, 0.80, PILOT.SPLIT_RIDGE_GAIN, PILOT.SPLIT_RIDGE_CAP, gain), filament * 0.80)
				cooling_flame = cooling_flame.lerp(heart, hot_late)
				var fire := cooling_flame.lerp(_flame(ramp, 0.85, 1.5, 4.0, gain).lerp(heart * 1.1, open_white), hot_open)
				# Run 8: mean edge noise (0.5) leaves the flame density as baked.
				var tongues := smoothstep(0.12, 0.30, density) * lerpf(0.34, 1.0, ridge)
				# Run 9: mean noise leaves keep and the cut as baked; the cut itself is narrower.
				# Run 10: mean noise erodes nothing; the cut is wider, with a translucent fringe, and rises late.
				var held := maxf(smoothstep(0.24, 0.29, density) * smoothstep(0.27 + late_cut, 0.35 + late_cut, keep),
					smoothstep(0.18 + late_cut, 0.28 + late_cut, keep) * smoothstep(0.12, 0.24, density) * 0.28)
				var fire_a := maxf(maxf(lerpf(tongues, held, smoothstep(0.15, 0.24, age_s)), hot_open * 0.9), hot_late * 0.9) * ember_fade
				# Run 8: mean billow (0.5) on the multiplicative soot breakup.
				var soot_a := smoothstep(PILOT.SPLIT_SOOT_FROM, PILOT.SPLIT_SOOT_FULL, density) \
					* lerpf(PILOT.SPLIT_SOOT_BILLOW, 1.0, 0.5) * lerpf(1.0, smoothstep(0.38, 0.62, 0.5), late) \
					* (1.0 - smoothstep(PILOT.SPLIT_SOOT_REACH - 0.10, PILOT.SPLIT_SOOT_REACH, radius)) \
					* smoothstep(0.10, 0.18, age_s) * (1.0 - smoothstep(0.46, 0.70, age_s)) * PILOT.SPLIT_SOOT_ALPHA
				var soot_rgb := soot_base * lerpf(1.0, 0.65, smoothstep(0.45, 0.85, density)) \
					+ _vivid(ramp, 0.30, 0.14) * (gain * smoothstep(0.20, 0.30, keep) * burn)
				if soot_a * fade * swell >= 0.35 and radius > PILOT.SPLIT_SOOT_REACH: soot_far += 1
				var cover := fire_a + soot_a * (1.0 - fire_a)
				# Run 10: flame is light, so its colour wins the mix sooner than its cover does.
				var fire_w := minf(fire_a * 1.8, 1.0)
				var rgb := (fire * fire_w + soot_rgb * (soot_a * (1.0 - fire_w))) / maxf(fire_w + soot_a * (1.0 - fire_w), 0.0001)
				var alpha := cover * fade * swell
				var light := alpha * rgb.r
				power += light
				if density >= 0.10 and density < 0.20:
					thin += 1
					# Run 6: thin gas reads dark either as a gap or as soot (value well under the flame's).
					if light < 0.025 or maxf(rgb.r, maxf(rgb.g, rgb.b)) < 0.08: dark += 1
				if alpha >= 0.35 and maxf(rgb.r, maxf(rgb.g, rgb.b)) < 0.08: soot += 1
				if alpha >= 0.25 and hot_late < 0.05 and hot_open < 0.05 and glow < 0.05 and filament < 0.05 and fire_a > 0.5:
					tongue_max = maxf(tongue_max, rgb.r)
					if age_s >= 0.20: tongue_blue = maxf(tongue_blue, rgb.b / maxf(rgb.r, 0.0001))
				# Soot is dark cover, not lit flame.
				if light < 0.025 or maxf(rgb.r, maxf(rgb.g, rgb.b)) < 0.08: continue
				lit += 1
				# Run 9: the heart is white-gold (blue pulled down so AgX does not cream it); it is the only fire past
				# the flame's cap, well into AgX's highlights.
				# Run 10: past the hottest gold filament (SPLIT_RIDGE_CAP), not a share of the body cap.
				if alpha * rgb.r > PILOT.SPLIT_RIDGE_CAP and rgb.g > rgb.r * 0.45: white += 1
				elif rgb.r > rgb.b * 1.4 and rgb.r - rgb.b > 0.045:
					warm += 1
					warm_gr += rgb.g / maxf(rgb.r, 0.0001)
		var share := float(white) / maxi(lit, 1)
		if age_s <= 0.10:
			white_max = maxf(white_max, share)
		if age_s in [0.20, 0.30]:
			late_white += white
			# Run 6: the white heart is small. Broad cream lobes were the haze Ryan and Neon saw.
			_check(share <= 0.06, "Sunward +%.2f s white-hot heart stays small, not cream lobes (%.1f%% of lit pixels)" % [age_s, share * 100.0])
		if age_s >= 0.20:
			# Run 9 (Neon on 2403284b): AgX turns linear red past about 0.9, or blue past about 0.05 of red, to cream.
			# The tongues stay under the knee (red at most SPLIT_FLAME_CAP linear, blue near zero).
			_check(tongue_max <= PILOT.SPLIT_FLAME_CAP + 0.001 and tongue_blue <= 0.06,
				"Sunward +%.2f s orange tongues stay below AgX's cream knee (red %.2f of %.2f, blue %.3f of red)" %
				[age_s, tongue_max, PILOT.SPLIT_FLAME_CAP, tongue_blue])
		if age_s >= 0.45: _check(white == 0, "no white-hot fire from +0.45 s onward (+%.2f s)" % age_s)
		if age_s in [0.10, 0.20]:
			_check(warm >= 20 and warm >= lit * 0.60 and thin >= 20 and dark >= thin * 0.70,
				"Sunward +%.2f s flame ridges stay warm with dark gaps (%d warm, %d/%d thin pixels dark)" % [age_s, warm, dark, thin])
		if age_s in [0.30, 0.40]:
			_check(warm >= 20 and soot >= 20 and dark >= thin * 0.70,
				"Sunward +%.2f s has bright orange tongues against dark soot, not haze (%d warm, %d soot, %d/%d thin dark)" % [age_s, warm, soot, dark, thin])
			# Run 7: run 6's soot was a flat ink blot several times the flame's area, out to the card's rim.
			_check(soot <= warm * PILOT_SOOT_PER_WARM and soot_far == 0,
				"Sunward +%.2f s soot stays compact round the flame, not an ink blot (%d soot for %d warm, %d past the reach)" % [age_s, soot, warm, soot_far])
		if age_s >= 0.20 and age_s <= 0.40:
			# Run 7: tongues read saturated orange, not beige (green at most about 0.42 of red in linear light).
			var gr := warm_gr / maxi(warm, 1)
			_check(warm > 0 and gr <= 0.42, "Sunward +%.2f s tongues are saturated orange, not beige (green %.2f of red)" % [age_s, gr])
		if age_s == 0.60:
			_check(warm >= 20, "the Sunward flame is still visible at +0.60 s (%d warm)" % warm)
		if age_s == 0.70:
			_check(is_zero_approx(power), "only the shared vent gas remains by +0.70 s")
		print("PILOT_FIRE_PIXELS +%.2f s %d lit, %d warm (g/r %.2f), %d soot (%d far), %d/%d thin dark, %.1f%% white-hot, %.1f light" %
			[age_s, lit, warm, warm_gr / maxi(warm, 1), soot, soot_far, dark, thin, share * 100.0, power])
	# Run 8 (Neon on f5267e7b): three lobes at 0.80 stacked to about 0.99 soot where they overlap.
	var stacked := 1.0 - pow(1.0 - PILOT.SPLIT_SOOT_ALPHA * lerpf(PILOT.SPLIT_SOOT_BILLOW, 1.0, 0.5), 3.0)
	_check(stacked <= 0.90, "three overlapping Sunward lobes stack to %.2f soot at mean billow, not an opaque blot" % stacked)
	# Run 10 (Neon on 54a2b1f2): R529 order, fire then gas. By +0.60 s the flame is faint translucent embers while the
	# soot it sits in is still there; run 9 faded the soot first and left opaque rust-brown flame in bare space.
	var ember_06 := lerpf(1.0, 0.30, smoothstep(0.40, 0.56, 0.60))
	var soot_06 := 1.0 - smoothstep(0.46, 0.70, 0.60)
	_check(ember_06 <= 0.301 and soot_06 > ember_06,
		"Sunward +0.60 s flame is faint embers (cover x%.2f) under soot that outlives it (x%.2f)" % [ember_06, soot_06])
	_check(white_max >= 0.02 and white_max <= 0.20, "early split fire has a small white-orange core (%.1f%% of lit pixels)" % (white_max * 100.0))
	_check(late_white > 0, "a white-hot heart stays in the flame after the opening flash (%d pixels at +0.20 and +0.30 s)" % late_white)


# Mirror of the split shader's fire_vivid: the shared ramp, with green and blue as a power of their share of red.
static func _vivid(ramp: GradientTexture1D, heat: float, gain := 1.0) -> Color:
	var c := ramp.gradient.sample(clampf(heat, 0.0, 1.0)) * gain
	var m := maxf(c.r, 0.0001)
	return Color(m, m * pow(clampf(c.g / m, 0.0, 1.0), PILOT.SPLIT_VIVID), m * pow(clampf(c.b / m, 0.0, 1.0), PILOT.SPLIT_VIVID))


# Run 9: mirror of fire_flame, in final linear light (fx_gain included): green and blue pulled harder, then the red
# rolled off softly from SPLIT_FLAME_KNEE to at most cap.
static func _flame(ramp: GradientTexture1D, heat: float, gain: float, cap: float, fx_gain: float) -> Color:
	var c := ramp.gradient.sample(clampf(heat, 0.0, 1.0)) * (gain * fx_gain)
	var m := maxf(c.r, 0.0001)
	var knee := minf(PILOT.SPLIT_FLAME_KNEE, cap)
	var r := m if m <= knee else knee + (cap - knee) * tanh((m - knee) / maxf(cap - knee, 0.0001))
	var k := r / m
	return Color(m * k, m * pow(clampf(c.g / m, 0.0, 1.0), PILOT.SPLIT_FLAME_G) * k, m * pow(clampf(c.b / m, 0.0, 1.0), PILOT.SPLIT_FLAME_B) * k)


func _split_sparks(sparks: MeshInstance3D, source, p: Vector3) -> void:
	if sparks == null: return # The shared map check reports missing cards.
	var mat := sparks.material_override as ShaderMaterial
	_check(sparks.global_position.is_equal_approx(p) and (mat.get_shader_parameter("velocity") as Vector3).x > 0.0,
		"Sunward split sparks fly outward from the cut")
	_check(float(mat.get_shader_parameter("intensity")) > 1.0 and mat.get_shader_parameter("metal_mote_tint") ==
		DEATH.dcol(source, "spark", LOOK.core(source.faction)), "the split sparks stay bright in the shared spark colour")


func _death(root: Node, key: String, code: String, faction: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	fx.now = 5.0
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.20, 0.36, 0.12)
	paint.albedo_texture = GradientTexture2D.new()
	var s = _ship(world, fx, code, faction, paint)
	var p := Vector3(0.0, 1.5, 0.0)
	var frame: Transform3D = s.xf()
	if key == PILOT.SUNWARD:
		_check(DEATH._core_flash(fx, p, 1.0, 70.0, Color.WHITE, null, Vector3.ZERO, s, "cruiser", frame, s._dmg_root, Vector3.RIGHT),
			"Sunward split plays the full weapon blast")
		var flash := _drawn(world, "pilot_kind").get("lw_flash_sunward_heavy_hit") as MeshInstance3D
		_check(flash != null and flash.get_parent() == fx and flash.get_meta("pic_key", "") == "fbs|cruiser"
			and flash.get_meta("fx_picture_kind", "") == "flash", "the authored flash itself is the staged core picture")
		if flash != null:
			var mat := flash.material_override as ShaderMaterial
			var world_px := float(mat.get_shader_parameter("extent")) / DEATH.STAGING_UNITS_PER_PIXEL
			var scale := float(mat.get_shader_parameter("staged_impact_scale")) * (mat.get_shader_parameter("pic_shape") as Vector2).x \
				/ float(mat.get_shader_parameter("size_divisor"))
			var expected := CORE.sunward_scale("cruiser", false, 1.0).x
			_check(is_equal_approx(world_px * scale, expected)
				and is_equal_approx(float(mat.get_shader_parameter("min_pixels")) * scale, expected),
				"the staged core keeps the scaled impact footprint up close and at the pixel floor")
	else:
		var stock: MeshInstance3D = DEATH.flipbook(fx, p, Vector3.UP, 3.0, "flash", 0.22, Vector3.ZERO, 1.8, "cruiser", s,
			false, true, frame)
		var m := stock.material_override as ShaderMaterial
		m.set_shader_parameter("min_pixels", 30.0)
		m.set_shader_parameter("size_divisor", 1.0)
		m.set_shader_parameter("soft_flash", 0.0)
		LAYERS.mod("flash").death_core(fx, stock, p, 30.0, 1.0, false, Color.WHITE, s)
		_check(not stock.visible, key + " replaces booked stock flash")
		LAYERS.mod("core").big_core(fx, s, p, frame, "cruiser", Vector3.RIGHT, s._dmg_root)
	LAYERS.mod("sparks").core_sparks(fx, s, p, false, "big", Vector3.RIGHT, Vector3.FORWARD)
	PILOT.prepare_scrap(fx, s, key, Time.get_ticks_usec() + 5000000)
	LAYERS.mod("debris").death_cloud(fx, DEATH, s, p, Vector3.RIGHT, Vector3.ZERO, false)
	fx.step(0.25 if key == PILOT.SUNWARD else 0.15)
	_bound_maps(world, key)
	if key == PILOT.SUNWARD:
		var live := _drawn(world, "pilot_kind")
		var core := live.get("lw_core_sunward_heavy_hit") as MeshInstance3D
		var plume := s._dmg_root.get_node_or_null("fx_shared_gas") as MeshInstance3D
		_split_sparks(live.get("lw_sparks_sunward_heavy_hit") as MeshInstance3D, s, p)
		_check(core != null and plume != null and core.get_parent() == s._dmg_root and plume.global_position == p,
			"Sunward core and cooled vapour ride the torn face")
		if core != null and plume != null:
			var hot := core.material_override as ShaderMaterial
			var gas := plume.material_override as ShaderMaterial
			var life := float(hot.get_shader_parameter("lifetime"))
			var split_at := float(hot.get_shader_parameter("born"))
			var gas_at := float(gas.get_shader_parameter("born"))
			var gas_life := float(gas.get_shader_parameter("life_s"))
			var fade_at := gas_life * 0.42  # the shared loop's own fade start (DAMAGE_PLUME)
			var tint := PLUME.gas(s.faction)
			var atlas := gas.get_shader_parameter("colour_atlas") as Texture2D
			_check(is_equal_approx(life, 0.70) and hot.get_shader_parameter("impact_fire") == true
				and is_equal_approx(gas_at - split_at, 0.52) and gas.get_shader_parameter("split_stream") == false
				and gas.get_shader_parameter("core_power") == 0.0 and not gas.get_shader_parameter("heated_sheath")
				and atlas != null and atlas.resource_path == PLUME.ATLAS + "color.png"
				and gas.get_shader_parameter("colour_sheath") == Vector3(tint.r, tint.g, tint.b),
				"Sunward keeps the short fireball, then uses the shared curling gas loop and faction tint without heat")
			# Run 5: two compact puffs at the cut leaning opposite ways along the seam, not one long cone off the ship.
			var puffs: Array[MeshInstance3D] = []
			for child in s._dmg_root.get_children():
				if child is MeshInstance3D and child.get_meta("fx_picture_kind", "") == "gas": puffs.append(child)
			var compact := true
			var fire_span := float(hot.get_shader_parameter("extent")) / PILOT.SPLIT_LOBE_MAX * CORE.sunward_split_growth("cruiser")
			for puff in puffs:
				var pm := puff.material_override as ShaderMaterial
				var reach := (pm.get_shader_parameter("dimensions") as Vector2).y
				# Run 7: run 6's puffs at 0.34 of the footprint bent into a floating wishbone; now at most half.
				compact = compact and puff.global_position == p and reach <= fire_span * 0.50
				# Run 6: each puff leaves the gap toward the hull's top, leaning a little along the tear, never across the
				# hull through the far half (run 5's detached ")" arc), and rolls with the wider split curl.
				var lean := (puff.global_basis * (pm.get_shader_parameter("axis_local") as Vector3)).normalized()
				compact = compact and lean.dot(frame.basis.y.normalized()) >= 0.9 \
					and is_equal_approx(float(pm.get_shader_parameter("loop_curl")), PILOT.SPLIT_GAS_CURL) \
					and float(pm.get_shader_parameter("loop_tip")) <= 0.25 \
					and float(pm.get_shader_parameter("loop_tip_end")) <= 0.50
			_check(puffs.size() == 2 and compact,
				"Sunward split gas is two compact puffs at the cut, each at most half the fire footprint, only their root left (run 8)")
			_check(gas.render_priority < hot.render_priority, "the cooled vapour sorts behind the fire")
			_fire_pixels(hot)
			fx.step(0.35)
			var held_at_06: bool = is_equal_approx(fx.now - split_at, 0.60) and core.is_visible_in_tree() \
				and not core.is_queued_for_deletion() and float(hot.get_shader_parameter("split_fire_hold_s")) >= 0.60
			fx.step(0.60)
			var age: float = fx.now - gas_at
			var thinning_at_12: bool = is_equal_approx(fx.now - split_at, 1.20) and core.is_queued_for_deletion() \
				and plume.is_visible_in_tree() and not plume.is_queued_for_deletion() and age > fade_at and age < gas_life \
				and float(gas.get_shader_parameter("density")) > 0.0
			fx.step(0.81)
			var gone_by_20 := is_equal_approx(gas_at + gas_life - split_at, 2.00) and plume.is_queued_for_deletion()
			_check(held_at_06 and thinning_at_12 and gone_by_20,
				"Sunward flame holds through +0.60 s, only thinning gas at +1.20 s, gas gone by +2.00 s")
		DEATH._blast(fx, s, p, Vector3.UP, 100.0, Color.WHITE, frame)
		var chain := fx.get_node_or_null("lw_core_sunward_heavy_hit") as MeshInstance3D
		var chain_flash := fx.get_node_or_null("lw_flash_sunward_heavy_hit") as MeshInstance3D
		_check(chain != null and chain_flash != null and chain.global_position == p and
			not is_instance_valid(fx.get_node_or_null("fx_beat_impact")),
			"Sunward chain blast shares the weapon flash and core at its contact, with no broad haze card")
	var pieces := _drawn(world, "pilot_piece")
	if key == PILOT.GLASS:
		# Issue 3064 run 2: beside the real cut, only a few Jolt panes in the hull's own finish (never a whole pilot hull).
		_check(pieces.is_empty() and _hull_plates(fx, DEATH.PILOT_PLATES), "Glasswright makes no whole-hull debris outside its actual break")
		# Artoo on PR 2826: a cold or empty cut still throws the one fallback shard, never light and smoke alone.
		_check(DEATH._glass_shard_death(s), "Glasswright pilot takes the glass shard route")
		var thrown: int = fx.dstate["debris"].size()
		DEATH._spawn_ship_debris(fx, s, p, Vector3.RIGHT, 8, 0.3, 0.0)
		_check(fx.dstate["debris"].size() - thrown <= DEATH.PILOT_PLATES and _hull_plates(fx, thrown + DEATH.PILOT_PLATES),
			"Glasswright plate call with a cut throws at most a few plates, all in the hull's own finish")
		thrown = fx.dstate["debris"].size()
		DEATH._spawn_ship_debris(fx, s, p, Vector3.RIGHT, 1, 0.3, 0.0, true)
		var fallback := _drawn(world, "pilot_fallback_scrap")
		_check(fallback.size() == 1 and fx.dstate["debris"].size() == thrown, "Glasswright empty-cut fallback still throws one painted physical shard")
		if fallback.has(PILOT.GLASS): _scrap_paint(fallback[PILOT.GLASS], "Glasswright empty-cut fallback")
		world.free()
		return
	_check(pieces.size() == SUNWARD_PLATES, key + " drew every authored piece")
	for path in pieces: _scrap_paint(pieces[path], path)
	world.free()


func _metal_core_palettes(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high"})
	for faction in ["corsair", "hegemony"]:
		var s = _ship(world, fx, "hit_fixture", faction)
		CORE.hit_body(fx, s, Vector3.ZERO, Vector3.UP, fx.now, 0.46, 50.0, false, 3.8, s.fac.damage_glow, false)
		var m := (fx.get_node("fx_staged_body") as MeshInstance3D).material_override as ShaderMaterial
		var ramp := m.get_shader_parameter("metal_fire_ramp") as GradientTexture1D
		_check(ramp != null and m.get_shader_parameter("metal_fire"), faction + " fallback hit uses the shared fire grade")
		if ramp != null:
			var mid := ramp.gradient.sample(0.54)
			_check(mid.is_equal_approx(LOOK.core(faction) * 0.92)
				and (mid.r > mid.b * 2.0 if faction == "corsair" else mid.b > mid.r * 1.4),
				faction + " fallback hit retains its own fire colour")
		fx.step(0.60)
	world.free()


func _scrap_paint(node: Node3D, path: String) -> void:
	var actual := _mesh(node)
	var src := node.get_meta("pilot_paint_source") as Material if node.has_meta("pilot_paint_source") else null
	if path in PILOT.GLASS_RIBS and not node.has_meta("pilot_piece_fallback"):
		var inside := node.get_meta("pilot_interior", null) as ShaderMaterial
		_check(actual != null and inside != null and actual.mesh.get_surface_count() > 0
			and inside.get_shader_parameter("interior_roles") == RUPTURE.section_roles(RUPTURE.interior_of("ithar"))
			and (src == null or HULL_INTERIOR.interior_material(src)),
			path + " uses the shared glass interior, never the exterior paint patch")
		if actual != null:
			for i in actual.mesh.get_surface_count():
				_check(actual.get_active_material(i) == inside, path + " never takes a pane's colour")
		return
	var chart: PackedVector2Array = node.get_meta("pilot_paint_uv", PackedVector2Array())
	_check(actual != null and actual.mesh.get_surface_count() >= 2 and src != null and chart.size() == 3,
		path + " has a real source paint patch and a separate cut")
	if actual == null or src == null or chart.size() != 3: return
	var shell := actual.get_active_material(0)
	var edge := actual.get_active_material(1)
	_check(edge != null and edge == node.get_meta("pilot_interior") and edge != shell,
		path + " cut and inside use the shared wreck interior")
	for i in range(2, actual.mesh.get_surface_count()):
		_check(actual.get_active_material(i) == edge, path + " has no paint on the underside")
	if shell is ShaderMaterial and src is ShaderMaterial:
		_check(shell.shader == src.shader and shell.get_shader_parameter("hull_color") == src.get_shader_parameter("hull_color")
			and shell.get_shader_parameter("hull_albedo") == src.get_shader_parameter("hull_albedo")
			and shell.get_shader_parameter("fx_power") == 0.0, path + " copies the hull's actual albedo, texture and fog shader")
		var span: Variant = shell.get_shader_parameter("glass_web_span")
		_check(span == null or span == Vector2.ZERO, path + " has no pre-break crack web on the face")
	elif shell is BaseMaterial3D and src is BaseMaterial3D:
		_check(shell.albedo_color == src.albedo_color and shell.albedo_texture == src.albedo_texture
			and shell.disable_fog == src.disable_fog and not shell.emission_enabled,
			path + " copies the hull's actual albedo, texture and fog settings")
	else:
		_check(false, path + " does not use the source paint family")
	var uv: PackedVector2Array = actual.mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
	var area := absf((chart[1] - chart[0]).cross(chart[2] - chart[0]))
	if path.begins_with("lw_debris_glasswright_death/") and area >= 1e-12:
		var tangents: Variant = actual.mesh.surface_get_arrays(0)[Mesh.ARRAY_TANGENT]
		_check(tangents is PackedFloat32Array and tangents.size() == uv.size() * 4,
			path + " preserves the hull normal map's orientation")
	var inside := not uv.is_empty()
	for p in uv:
		var sum := absf((chart[0] - p).cross(chart[1] - p)) + absf((chart[1] - p).cross(chart[2] - p)) + absf((chart[2] - p).cross(chart[0] - p))
		inside = inside and sum <= area + 0.000002
	_check(inside, path + " samples only the source triangle's albedo chart")


func _cut_finishes() -> void:
	var metal := DEATH._slag_material({"faction": "voidsworn"})
	var glass := DEATH._slag_material({"faction": "ithar", "cap_kind": DEATH.CAP_GLASS})
	_check(not metal.shader.code.contains("sunward_cut") and glass.shader == metal.shader,
		"pilot wreck cuts use the shared slag shader without a separate Sunward finish")
	_check(glass.get_shader_parameter("cap_albedo") == DEATH._cap_albedo("ithar", "glass", Vector3.ONE * 0.32),
		"Glasswright uses the shared glass role from the interior look")


func _fallback_finishes(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	var pool = fx.pools["plate"]
	for faction: String in ["voidsworn", "ithar", "corsair"]:
		var s = _ship(world, fx, "fallback_" + faction, faction, StandardMaterial3D.new())
		var before: int = pool.particles.size()
		var plates: int = fx.dstate["debris"].size()
		LAYERS.mod("debris").death_cloud(fx, DEATH, s, Vector3(0, 1.5, 0), Vector3.RIGHT, Vector3.ZERO, false)
		if faction == "ithar":
			_check(pool.particles.size() == before and fx.dstate["debris"].size() - plates <= DEATH.PILOT_PLATES and _hull_plates(fx, 999),
				"Glasswright never adds a generic shard cloud, only a few panes in its own finish")
			continue
		if faction == "voidsworn":
			_check(pool.particles.size() == before and fx.dstate["debris"].size() == plates + 1,
				"Sunward with no prepared paint throws one shared physical fallback, not a cloud")
			if fx.dstate["debris"].size() > plates:
				var shard = fx.dstate["debris"].back()
				var mesh := shard.get_node("mesh") as MeshInstance3D
				# Issue 3064: the rigid fallback wears the hull it tore from, never the faction paint.
				_check(mesh.get_meta("debris_finish", "") == "hull_solid" and mesh.material_override is ShaderMaterial,
					"the rigid fallback draws the hull's own finish, not fragment_paint")
			continue
		_check(pool.particles.size() > before, faction + " non-pilot death emits shared fragments")
		for row in pool.particles.slice(before):
			_check(int(row[FRAGMENTS.INTERIOR_ROW]) == RUPTURE.INTERIOR_FACTIONS.find(faction), faction + " fragment carries its victim interior")
	# Like the simultaneous-death fixture, this hull uses Godot's default surface material.
	var plain = _ship(world, fx, "fallback_unpainted", "voidsworn")
	var plates: int = fx.dstate["debris"].size()
	LAYERS.mod("debris").death_cloud(fx, DEATH, plain, Vector3(0, 1.5, 0), Vector3.RIGHT, Vector3.ZERO, false)
	_check(fx.dstate["debris"].size() == plates + 1, "a hull without an assigned material still throws a rigid plate")
	if fx.dstate["debris"].size() > plates:
		var shard: RigidBody3D = fx.dstate["debris"].back()
		var mesh := shard.get_node("mesh") as MeshInstance3D
		_check(mesh.get_meta("debris_finish", "") == "hull_solid",
			"the unpainted plate wears the hull's default surface instead of generic pigment")
	world.free()


func _scrap_prep_fallback(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.21, 0.44, 0.17)
	var ship = _ship(world, fx, "new_sunward_hull", "voidsworn", paint)
	var spec := PILOT._scrap_specs(PILOT.SUNWARD)
	_check(PILOT.death_key(ship) == PILOT.SUNWARD, "a different Sunward hull code still keys by drumbeat")
	_check(not PILOT.prepare_scrap(fx, ship, PILOT.SUNWARD, 0) and not ship.has_meta("pilot_scrap_paint"),
		"expired prep budget does not start a mesh build")
	PILOT.prepare_scrap(fx, ship, PILOT.SUNWARD, Time.get_ticks_usec() + 5000000)
	var prep: Dictionary = ship.get_meta("pilot_scrap_paint")
	var first: Dictionary = prep["first"]
	_check(not first.is_empty(), "an untextured active material still supplies real paint")
	if first.is_empty():
		world.free()
		return
	var bvh: TriangleMesh = ship.hull.tm
	ship.hull.tm = null
	ship.remove_meta("pilot_scrap_paint")
	PILOT.prepare_scrap(fx, ship, PILOT.SUNWARD, Time.get_ticks_usec() + 5000000)
	var missed: Dictionary = ship.get_meta("pilot_scrap_paint")["rows"]
	var failed: Dictionary = missed[spec[1]["path"]]
	_check(failed.is_empty(), "missing hull paint is recorded as a failed lookup")
	ship.hull.tm = bvh
	# The hull is available on release, but release must not use that to rebuild
	# either the failed row or the rows that missed their time budget.
	prep["rows"] = {spec[0]["path"]: first, spec[1]["path"]: failed}
	ship.set_meta("pilot_scrap_paint", prep)
	_check(PILOT.fracture(fx, ship, PILOT.SUNWARD, ship.xf(), Vector3.ZERO, Vector3.UP * 1.5),
		"partial prep still releases")
	var pieces := _drawn(world, "pilot_piece")
	_check(pieces.size() == SUNWARD_PLATES and not ship.has_meta("pilot_scrap_paint"),
		"partial prep preserves every thrown piece and consumes its cache")
	for i in range(1, spec.size()):
		var part := pieces.get(spec[i]["path"]) as MeshInstance3D
		_check(part != null and part.mesh == first["mesh"] and part.get_meta("pilot_piece_fallback", "") ==
			("paint lookup failed" if i == 1 else "prep pending"), "fallback reuses a prepared mesh without rebuilding")
	_check("\n".join(fx.notes).contains("10 pending, 1 without paint"), "fallback names both reasons")
	fx.dstate["physics_on"] = false
	var before: int = fx.pools["plate"].particles.size()
	DEATH._spawn_ship_debris(fx, ship, Vector3.UP * 1.5, Vector3.RIGHT, 1, 0.3, 0.0, true, ship.xf())
	var chip := world.find_child("pilot_cold_cut_chip", true, false) as MeshInstance3D
	_check(chip != null and chip.get_active_material(0) != null and fx.pools["plate"].particles.size() == before,
		"no prepared paint still draws one hull-finished chip when rigid debris is off")
	world.free()


func _hit(root: Node, mode: String, hd: Dictionary, faction: String, expected: bool, look := "macro") -> void:
	OS.set_environment("VS_LAYER_SPLIT", mode)
	LAYERS.reset()
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.now = 5.0
	var s = _ship(world, fx, "hit_fixture", faction)
	var p := Vector3(0.0, 1.5, 0.0)
	var stock: int = fx.pools["stk"].emitted
	var ribbons: int = fx.pools["rib"].emitted
	var curved: int = fx.pools["lsp"].emitted if fx.pools.has("lsp") else 0
	var force := WW.fire("hbattery") if hd.get("crit", false) else WW.FALLBACK_FORCE
	WEAP.note_force(fx, force)
	var weight := BOOK.size(fx, hd)
	WEAP._impact(fx, look, 3, s, {"p": p, "n": Vector3.UP}, fx.now + 0.05, Color.WHITE, Vector3.DOWN, hd, 1.0, 0.15)
	WEAP.note_force(fx, WW.fire("torp"))  # A later gun must not resize the first round.
	_check(_drawn(world, "pilot_kind").is_empty(), "hit waits for its own contact time")
	fx.step(0.075)
	for row in fx.pools["plate"].particles:
		_check(int(row[FRAGMENTS.INTERIOR_ROW]) == RUPTURE.INTERIOR_FACTIONS.find(faction), "hit debris uses the same victim interior as death debris")
	if expected:
		_bound_maps(world, PILOT.HIT)
		var live := _drawn(world, "pilot_kind")
		var body := live.get("lw_core_sunward_heavy_hit") as MeshInstance3D
		if body != null:
			var ramp := (body.material_override as ShaderMaterial).get_shader_parameter("metal_fire_ramp") as GradientTexture1D
			_check(ramp != null and ramp.gradient.sample(0.54).r > ramp.gradient.sample(0.54).b * 1.4,
				"the softened heavy hit keeps the warm palette of the shared core")
		var flash := live.get("lw_flash_sunward_heavy_hit") as MeshInstance3D
		if flash != null:
			var mat := flash.material_override as ShaderMaterial
			_check(is_equal_approx(float(mat.get_shader_parameter("min_pixels")), 29.0 * weight)
				and is_equal_approx(float(mat.get_shader_parameter("impact_cell_end")), 2.0),
				"heavy hit keeps its own weapon weight and skips empty flash cells")
	else:
		_check(_drawn(world, "pilot_kind").is_empty(), "no pilot on %s %s %s" % [mode, faction, hd])
	if WEAP._metal_hit(faction):
		var kinds := []
		for child in fx.get_children():
			if child.has_meta("metal_hit_ejecta"):
				kinds.append(child.get_meta("metal_hit_ejecta"))
				var m := (child as MeshInstance3D).material_override as ShaderMaterial
				_check(child.get_meta("metal_hit_ejecta") != "vapour", "the legacy hit vapour card is not also emitted")
				var maps := PILOT.bindings(PILOT.HIT, "sparks")
				_check(not maps.is_empty(), "metal ejecta has its authored maps")
				for uniform in CHANNELS:
					_check(m.get_shader_parameter(uniform) == maps.get(uniform), "metal ejecta binds its own baked " + uniform)
				_check(not m.get_shader_parameter("metal_hit_vapour"), "only the gas layer uses the hot-to-grey finish")
		var label := "%s %s %s" % [mode, faction, look]
		_check("droplets" in kinds, label + " throws authored droplets")
		if look in ["macro", "plasma"] and hd.get("hull", 0.0) >= 25.0:
			_check(_shared_vapour(fx, faction, label), label + " has a hot-to-grey gas pass")
			_check(not fx.pools["plate"].particles.is_empty(), label + " throws metal flakes")
		for i in 36: fx.step(0.025)
		_check(fx.pools["stk"].emitted == stock, label + " no analytic line sparks, including the delayed crit")
		_check(fx.pools["rib"].emitted == ribbons, label + " no line ribbons in physical or plasma ejecta")
		_check((fx.pools["lsp"].emitted if fx.pools.has("lsp") else 0) == curved, label + " no curved spark strips")
		for rec in fx.dstate.get("impact_layer_log", []):
			_check(not str(rec[0]).contains("threads") and rec[0] != "lw_impact_gauss_jet", label + " no baked line sparks")
	world.free()


func _shared_vapour(fx: FX, faction: String, label: String) -> bool:
	var found := false
	var scorch := LOOK.scorch(faction)
	var hot := LOOK.core(faction)
	var source := PLUME.material(fx)
	var colour := source.get_shader_parameter("colour_atlas") as Texture2D
	var heat := source.get_shader_parameter("heat_atlas") as Texture2D
	for child in fx.get_children():
		if not child is MeshInstance3D or child.get_meta("fx_picture_kind", "") != "gas" or not child.visible:
			continue
		found = true
		var mat := child.material_override as ShaderMaterial
		_check(mat != null and mat.shader == source.shader and colour != null and heat != null
			and mat.get_shader_parameter("colour_atlas") == colour and mat.get_shader_parameter("heat_atlas") == heat,
			label + " gas binds the shared baked maps")
		_check(mat != null and mat.get_shader_parameter("heated_sheath") == true
			and mat.get_shader_parameter("colour_core") == Vector3(hot.r, hot.g, hot.b)
			and mat.get_shader_parameter("colour_sheath") == Vector3(scorch.r, scorch.g, scorch.b)
			and mat.get_shader_parameter("core_power") == 0.0,
			label + " gas cools from the hit hue to wound scorch without a second core")
	return found


func _missing_hit_droplets(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	fx.spr_kinds = {}
	var row: Dictionary = PILOT.event(PILOT.HIT)["maps"]["sparks"]
	var original := row.duplicate()
	for key in ["pixels", "kind"]:
		row[key] = original.pixels + 1 if key == "pixels" else original.kind + "_missing"
		_check(PILOT.bindings(PILOT.HIT, "sparks").is_empty(), "rejects the broken droplet atlas " + key)
		var streaks: int = fx.pools["stk"].emitted
		var ribbons: int = fx.pools["rib"].emitted
		var points := int(fx.spr_kinds.get(SH.TICK_EMBER, 0))
		WEAP._metal_motes(fx, Vector3.ZERO, Vector3.UP, Vector3.UP, 0.0, 1.0, 6, 24.0, "shell", 7)
		_check(int(fx.spr_kinds.get(SH.TICK_EMBER, 0)) == points + 6, "broken droplet atlas falls back to six cooling points")
		_check(fx.pools["stk"].emitted == streaks and fx.pools["rib"].emitted == ribbons,
			"fallback never draws streaks or ribbons")
		row[key] = original[key]
	_check(fx.dstate.has("metal_motes_atlas_warned"), "bad droplet atlas logs a warning")
	world.free()


func _default_atlas_fallback(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	var s = _ship(world, fx, "V16_37", "voidsworn")
	var p := Vector3(0.0, 1.5, 0.0)
	var frame: Transform3D = s.xf()
	var hit_maps: Dictionary = PILOT.event(PILOT.HIT)["maps"]
	var death_maps: Dictionary = PILOT.event(PILOT.SUNWARD)["maps"]
	var flash: Dictionary = death_maps["flash"]
	var smoke: Dictionary = hit_maps["smoke"]
	var core: Dictionary = hit_maps["core"]
	death_maps.erase("flash") # Unbound registry row.
	hit_maps["smoke"] = smoke.merged({"kind": "missing_pilot_vapour"}, true)
	hit_maps.erase("core")
	_check(not DEATH._core_flash(fx, p, 3.0, 70.0, Color.WHITE, null, Vector3.ZERO, s, "cruiser", frame),
		"an incomplete shared blast leaves the split to the stock flash and fallback body")
	var stock := fx.get_node_or_null("fx_baked_flash") as MeshInstance3D
	_check(stock != null and stock.visible and _drawn(world, "pilot_kind").is_empty(),
		"unbound default death atlas leaves the stock flash visible")
	fx.spr_kinds = {}
	WEAP._impact(fx, "macro", 3, s, {"p": p, "n": Vector3.UP}, fx.now, Color.WHITE, Vector3.DOWN,
		{"hull": 30.0}, 1.0, 0.15)
	fx.step(0.05)
	_check(is_instance_valid(fx.get_node_or_null("fx_staged_body")),
		"default hit keeps its stock fireball when the pilot core is unbound")
	for node in fx.get_children():
		_check(node.get_meta("metal_hit_ejecta", "") != "vapour", "missing vapour never installs an unbound card")
	_check(PILOT.bindings(PILOT.HIT, "smoke").is_empty() and _shared_vapour(fx, s.faction, "missing pilot vapour"),
		"missing pilot vapour still draws the stock metal soot from the shared atlas")
	_check(fx.get_node_or_null("fx_staged_flash") != null, "default hit still draws its flash without the vapour atlas")
	death_maps["flash"] = flash
	hit_maps["smoke"] = smoke
	hit_maps["core"] = core
	fx.step(0.30)
	_check(DEATH._core_flash(fx, p, 3.0, 70.0, Color.WHITE, null, Vector3.ZERO, s, "cruiser", frame),
		"default death binds the shared impact flash when restored")
	var authored := _drawn(world, "pilot_kind").get("lw_flash_sunward_heavy_hit") as MeshInstance3D
	_check(authored != null and stock != null and authored != stock and not stock.visible and authored.name == &"fx_baked_flash"
		and authored.get_meta("pic_key", "") == stock.get_meta("pic_key", ""),
		"the shared and stock core materials use separate banks for the same staged picture")
	print("PILOT_DEFAULT_ATLAS_FALLBACK checked missing vapour, unbound death flash, and restored atlas")
	world.free()


func _hit_surface_fallback(root: Node, has_mesh: bool) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	var s = _ship(world, fx, "hit_surface_fallback", "voidsworn")
	s.root.position = Vector3(8.0, 2.0, -12.0)
	var lp := Vector3(0.0, 1.5, 0.0)
	var label := "probe miss" if has_mesh else "no mesh"
	if has_mesh:
		_check(s.hull.tm != null, label + " keeps a real mesh to probe")
		# Miss the plates and leave no sampled panel for the wider probe to use.
		lp.x = s.hull.box.end.x + 1.0
		s.hull.sp = PackedVector3Array()
		s.hull.sn = PackedVector3Array()
	else:
		s.hull.tm = null
	_check(s.hull.contact_surface(lp, Vector3.UP, true).is_empty(), label + " gives no surface answer")
	var p: Vector3 = s.to_world(lp)
	WEAP._impact(fx, "macro", 3, s, {"p": p, "n": Vector3.UP, "lp": lp, "ln": Vector3.UP},
		fx.now + 0.05, Color.WHITE, Vector3.DOWN, {"hull": 30.0}, 1.0, 0.15)
	fx.step(0.075)
	var flash := fx.get_node_or_null("fx_staged_flash") as MeshInstance3D
	_check(flash != null and flash.is_visible_in_tree() and flash.get_meta("gas_root") == p,
		label + " plays the stock flash at the resolved contact")
	_check(_drawn(world, "pilot_kind").is_empty(), label + " never draws a pilot card")
	world.free()


func _hit_survives_shield_break_kill(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	var s = _ship(world, fx, "dying_hit", "voidsworn")
	var p := Vector3(0.0, 1.5, 0.0)
	var at: float = fx.now
	WEAP._impact(fx, "macro", 3, s, {"p": p, "n": Vector3.UP, "lp": p, "ln": Vector3.UP, "through": {}, "breaking": true},
		at, Color.WHITE, Vector3.DOWN, {"hull": 30.0, "crit": true}, 1.0, 0.15)
	fx.step(0.04)
	_check(_drawn(world, "pilot_kind").is_empty(), "heavy hit still waits for the shield-break beat")
	fx.death(s.id, "big", {"contact": p})
	while fx.now < at + WEAP.BREAK_HULL_BEAT + 0.03: fx.step(0.01)
	var cards := _drawn(s._dmg_root, "pilot_kind")
	for kind in ["flash", "core", "scorch"]:
		_check(cards.has("lw_%s_sunward_heavy_hit" % kind), "heavy hit still draws its %s on the dying hull" % kind)
	_check(not fx.pools["plate"].particles.is_empty(), "heavy hit still throws plate debris when the target dies during the beat")
	print("PILOT_SHIELD_BREAK checked heavy flash, fireball, scorch and debris after a kill during the beat")
	world.free()


func _hit_survives_target_removal(root: Node, before_impact: bool) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.check_radius = true
	fx.surface_origins = []
	var s = _ship(world, fx, "removed_hit", "voidsworn")
	var hull_root: Node3D = s.root
	hull_root.transform = Transform3D(Basis(Vector3.FORWARD, 0.3), Vector3(8.0, 2.0, -12.0))
	var lp := Vector3(0.5, 1.5, 0.0)
	var frame: Transform3D = s.xf()
	var hint: Vector3 = s.to_world(lp + Vector3.UP * 0.15)
	var n: Vector3 = s.dir_world(Vector3.UP)
	var at: float = fx.now + WEAP.BREAK_HULL_BEAT
	WEAP._impact(fx, "macro", 3, s, {"p": hint, "n": n, "through": {}, "breaking": true},
		fx.now, Color.WHITE, -n, {"hull": 30.0, "crit": true}, 1.0, 0.15)
	if before_impact:
		var booked_point := frame * lp
		await root.get_tree().process_frame
		hull_root.position += Vector3(4.0, -1.0, 2.0)
		hull_root.rotate_y(0.65)
		fx.step(0.04)
		await root.get_tree().process_frame
		frame = s.xf()
		_check(not (frame * lp).is_equal_approx(booked_point) and not s.dir_world(Vector3.UP).is_equal_approx(n),
			"removed target fixture changes both the booked point and normal on a live frame")
		_check(_drawn(world, "pilot_kind").is_empty(), "removed target fixture still waits for the shield-break beat")
	else:
		hull_root.position.x += 4.0
		var saw_flash := false
		while fx.now < at + 0.03:
			# Scheduled beats read the pose before this step applies the ship's reaction.
			var pre_step: Transform3D = s.xf()
			fx.step(0.01)
			if not saw_flash and s._dmg_root.has_node("lw_flash_sunward_heavy_hit"):
				frame = pre_step
				saw_flash = true
		_check(saw_flash and s._dmg_root.has_node("lw_core_sunward_heavy_hit"),
			"the flash and fireball land on the moved hull before it is removed")
		hull_root.position.z += 3.0
		hull_root.rotate_y(-0.55)
		fx.step(0.01) # A later live pose must not move the resolved crit after removal.
	var p := frame * lp
	var normal := (frame.basis * Vector3.UP).normalized()
	var label := "removed before impact" if before_impact else "removed before crit"
	hull_root.position.x += 10.0 # This pose was never displayed.
	fx.remove_ship(s.id)
	hull_root.free()
	while fx.now < at + 0.03: fx.step(0.01)
	if before_impact:
		var cards := _drawn(fx, "pilot_kind")
		for kind in ["flash", "core"]:
			var card: MeshInstance3D = cards.get("lw_%s_sunward_heavy_hit" % kind)
			_check(card != null and card.global_position.is_equal_approx(p), label + " keeps the detached " + kind + " at the hull contact")
		_check(not cards.has("lw_scorch_sunward_heavy_hit"), label + " does not stamp scorch without a hull")
	while fx.now < at + WEAP.CRIT_BEAT + 0.03: fx.step(0.01)
	var crit_found := false
	for card in fx.get_children():
		if card.get_meta("pilot_kind", "") != "lw_flash_sunward_heavy_hit": continue
		var mat := (card as MeshInstance3D).material_override as ShaderMaterial
		if not is_equal_approx(float(mat.get_shader_parameter("born")), at + WEAP.CRIT_BEAT): continue
		crit_found = card.global_position.is_equal_approx(p) and (mat.get_shader_parameter("tear_normal") as Vector3).is_equal_approx(normal)
	_check(crit_found, label + " keeps the crit's original contact point and normal")
	var counts := {}
	for origin in fx.surface_origins:
		_check((origin[2] as Vector3).is_equal_approx(lp), label + " keeps the local origin for " + origin[1])
		counts[origin[1]] = counts.get(origin[1], 0) + 1
	_check(counts.get("hit flash", 0) == 2 and counts.get("hit fireball", 0) == 1
		and counts.get("hit puff", 0) >= 2 and counts.get("hit debris", 0) > 0,
		label + " records both beats on the saved hull frame")
	world.free()


func _paint_hold_cap(root: Node, faction: String, prebuilt: bool, allow_upload := true) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	var s = _ship(world, fx, "slow_" + faction, faction, StandardMaterial3D.new())
	DEATH.precompute(fx, s)
	if s.has_meta("cut_task"):
		fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
	DEATH.finish_precompute(fx, s)
	var job: Dictionary = s.get_meta("cut_job", {})
	if prebuilt: fx.finish_death_pieces_now(s, job)
	_check(job.get("out") is Array and job.get("built", false) == prebuilt, faction + " starts with the intended upload state")
	fx.death(s.id, "big")
	var due: float = s.get_meta("death_split")
	fx._later.clear() # Isolate the split from the tell's independent callbacks and power-down work.
	s.set_meta("death_power_queue", [{}]) # Paint cannot finish, even with a large frame budget.
	fx.now = due
	DEATH._break_up_when_ready(fx, s, "big", Color.WHITE, due + 2.5)
	_check(not s.has_meta("death_hidden"), faction + " still gives wreck paint a grace period at the due time")
	for i in range(1, 5):
		# Four slow ticks reach the exact cutoff. Uploads have a normal frame slice, never an instant drain.
		if allow_upload: fx._build_death_pieces(Time.get_ticks_usec() + FX.LIVE_MESH_BUDGET)
		fx.now = due + i * 0.0625
		fx._run_later()
	_check(s.has_meta("death_hidden") and (fx.wreck_pieces(s.id) > 0) == allow_upload and not job.get("paint_ready", false),
		faction + " releases at due + 0.25 s, using only meshes already uploaded")
	_check(allow_upload or not job.get("built", false), "paint cap never drains a stalled upload")
	print("PILOT_PAINT_CAP %s prebuilt=%s upload=%s delay=%.2f s" % [faction, prebuilt, allow_upload, fx.now - due])
	world.free()


func _late_cut_upload(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "low", "unit": 1.0})
	var s = _ship(world, fx, "late_upload", "voidsworn", StandardMaterial3D.new())
	DEATH.precompute(fx, s)
	fx.death(s.id, "big")
	var job: Dictionary = s.get_meta("cut_job", {})
	var due: float = s.get_meta("death_split")
	fx._later.clear()
	fx.now = due + DEATH.WRECK_PAINT_GRACE + 0.01
	if s.has_meta("cut_task"): fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
	DEATH._break_up_when_ready(fx, s, "big", Color.WHITE, due + 2.5)
	_check(job.get("out") is Array and not job.get("built", false) and not s.has_meta("death_hidden"),
		"a cut delivered after the paint cap still gets budgeted upload frames")
	for i in 12: fx.step(1.0 / 60.0)
	_check(s.has_meta("death_hidden") and fx.wreck_pieces(s.id) > 0, "late upload lays its real wreck after the queue builds it")
	world.free()


# Independent of the placement ray and the cached sample cloud. Measure the nearest point on the
# mesh triangles, including triangle edges, so overlapping silhouettes cannot hide a detached root.
func _distance_to_hull(faces: PackedVector3Array, p: Vector3) -> float:
	var best := INF
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		var n := (b - a).cross(c - a).normalized()
		if n == Vector3.ZERO: continue
		var q := p - n * (p - a).dot(n)
		if (b - a).cross(q - a).dot(n) >= 0.0 and (c - b).cross(q - b).dot(n) >= 0.0 and (a - c).cross(q - c).dot(n) >= 0.0:
			best = minf(best, p.distance_to(q))
		else:
			best = minf(best, p.distance_to(Geometry3D.get_closest_point_to_segment(p, a, b)))
			best = minf(best, p.distance_to(Geometry3D.get_closest_point_to_segment(p, b, c)))
			best = minf(best, p.distance_to(Geometry3D.get_closest_point_to_segment(p, c, a)))
	return best


func _surface_sequence(root: Node, code: String, faction: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "death_story": "strain"})
	fx.surface_origins = []
	var s = _ship(world, fx, code, faction, StandardMaterial3D.new(), Transform3D(Basis(Vector3.FORWARD, 0.24), Vector3(2, 3, -1)))
	s.root.position = Vector3(8.0, 0.0, -12.0)
	var faces: PackedVector3Array = s.hull.tm.get_faces()
	var ray: Dictionary = s.hull.ray(s.hull.c + Vector3.UP * s.hull.L, Vector3.DOWN)
	var contact: Vector3 = ray.p
	var detached: Vector3 = contact + Vector3.UP * 0.10 * s.hull.L
	var limit: float = s.hull.L * 0.001
	var negative := _distance_to_hull(faces, detached)
	_check(negative > limit, faction + " off-hull origin on the same incoming ray must fail")
	if faction == "voidsworn":
		var before: int = fx.pools["rib"].emitted
		WEAP._impact(fx, "macro", 3, s, {"p": s.to_world(detached), "n": Vector3.UP}, fx.now, Color.WHITE,
			Vector3.DOWN, {"hull": 30.0, "crit": true}, 1.0, 0.15)
		for i in 60: fx.step(1.0 / 60.0)
		_check(fx.pools["rib"].emitted == before and not fx.dstate.get("heat_pools", {}).has(s.id), "pilot wound uses no ribbon or legacy heat jet")
	DEATH.precompute(fx, s)
	if s.has_meta("cut_task"): fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 3000)
	DEATH.finish_precompute(fx, s)
	fx.death(code, "big", {"contact": detached})
	for i in 300: fx.step(1.0 / 60.0)
	var counts := {}
	var far := 0.0
	for entry in fx.surface_origins:
		var d := _distance_to_hull(faces, entry[2])
		far = maxf(far, d)
		counts[entry[1]] = counts.get(entry[1], 0) + 1
		_check(d <= limit, "%s %s misses hull by %.4f (limit %.4f)" % [faction, entry[1], d, limit])
	var expected := ["death flash", "death fireball", "death vent", "death debris"]
	if faction == "voidsworn": expected.append_array(["death puff", "hit flash", "hit fireball", "hit puff", "hit debris", "hit vent"])
	for kind in expected: _check(counts.has(kind), "%s logs the %s origin" % [faction, kind])
	print("PILOT_SURFACE %s origins=%d max=%.5f margin=%.5f negative=%.5f %s" % [faction, fx.surface_origins.size(), far, limit, negative, counts])
	world.free()


func _ordnance_debris(fx: FX, pose: Transform3D, contact: Vector3, limit: float, first: int, label: String) -> int:
	var plate: Array = fx.pools["plate"].particles
	var inv := pose.affine_inverse()
	var far := 0.0
	for i in range(first, plate.size()):
		var row: PackedFloat32Array = plate[i]
		var origin := inv * Vector3(row[4], row[5], row[6])
		far = maxf(far, origin.distance_to(contact))
	_check(plate.size() > first and far <= limit,
		"%s physical debris must start at the wound (%d pieces, max %.5f, limit %.5f)" % [label, plate.size() - first, far, limit])
	print("ORDNANCE_DEBRIS %s pieces=%d max=%.5f margin=%.5f" % [label, plate.size() - first, far, limit])
	return plate.size()


func _ordnance_surface(root: Node, look: String, detach: bool, glance := false) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.surface_origins = []
	fx.dstate["hit_logging"] = true
	# Glass ricochets throw physical shards instead of the metal target's spark motes.
	var s = _ship(world, fx, look, "ithar" if glance else "voidsworn", StandardMaterial3D.new(),
		Transform3D(Basis(Vector3.FORWARD, 0.24), Vector3(2, 3, -1)))
	var faces: PackedVector3Array = s.hull.tm.get_faces()
	var ray: Dictionary = s.hull.ray(s.hull.c + Vector3.UP * s.hull.L, Vector3.DOWN)
	var contact: Vector3 = ray.p
	var bad_point := contact + Vector3.UP * 0.10 * float(s.hull.L)
	var limit: float = s.hull.L * 0.001
	_check(_distance_to_hull(faces, bad_point) > limit, look + " fixture starts off the hull")
	var at := 0.5
	var tg := {"p": s.to_world(bad_point), "n": s.dir_world(Vector3.UP), "lp": bad_point, "ln": Vector3.UP}
	var hd := {"hull": 0.0, "armorFraction": 1.0} if glance else {"hull": 30.0, "crit": true}
	var shield_beat := at
	if look == "rockets" and not glance:
		tg["through"] = s.shield_point(s.to_world(bad_point + Vector3.UP * 30.0), contact)
		tg["breaking"] = true
		hd["shield"] = 10.0
		shield_beat -= WEAP.BREAK_HULL_BEAT
	WEAP._impact(fx, look, 3, s, tg, shield_beat, Color.WHITE, Vector3.DOWN, hd, 1.0, 0.0)
	fx.now = at - 0.01
	fx._run_later()
	_check(fx.surface_origins.is_empty() and fx.pools["plate"].particles.is_empty(), look + " waits for contact")
	# The hull has moved a full ship width since aim. The burst must use the new hull pose, not the stale world aim.
	s.root.position += Vector3(8.0, 2.0, -12.0)
	s.root.rotation.y = 0.61
	fx.now = at
	fx._run_later()
	if glance:
		_ordnance_debris(fx, s.xf(), contact, limit, 0, look + " ricochet")
		world.free()
		return
	fx.now = at + 0.04
	fx._run_later()
	var inv: Transform3D = s.xf().affine_inverse()
	var cards := _drawn(s._dmg_root, "pilot_kind")
	for layer in ["flash", "core"]:
		var kind: String = PILOT.event(PILOT.HIT)["maps"][layer]["kind"]
		var pic := (cards.get(kind) if layer == "flash" else s._dmg_root.get_node_or_null("fx_staged_body")) as MeshInstance3D
		_check(pic != null and (inv * pic.global_position).distance_to(contact) <= limit, look + " draws shared " + layer + " at the live wound")
		if pic == null: continue
		var mat := pic.material_override as ShaderMaterial
		var hot_until := float(mat.get_shader_parameter("born")) + float(mat.get_shader_parameter("lifetime")) - at
		var shared: bool
		if layer == "flash":
			shared = (mat.get_shader_parameter("atlas") == PILOT.bindings(PILOT.HIT, "flash")["atlas"]
				and mat.get_shader_parameter("ordnance_contact") == true)
		else:
			shared = (mat.shader == CORE._material(fx).shader
				and mat.get_shader_parameter("impact_tight") == true and mat.get_shader_parameter("metal_fire") == true)
		_check(shared and hot_until <= 0.25,
			look + " uses the capped shared " + layer + " with no full heat after 0.25 s")
	_check(not s._marks.is_empty(), look + " leaves a hull mark")
	var burst_pieces := _ordnance_debris(fx, s.xf(), contact, limit, 0, look + " burst")
	fx.now = at + 0.11
	fx._run_later()
	var puffs: Array = s._dmg_root.get_children().filter(func(n): return n.get_meta("fx_picture_kind", "") == "gas")
	_check(puffs.size() == 1, look + " has exactly one hull-attached puff")
	_check(fx.get_children().all(func(n): return (n.get_meta("fx_picture_kind", "") != "gas"
		and n.get_meta("metal_hit_ejecta", "") != "vapour")),
		look + " has no detached vapour")
	var puff: MeshInstance3D = puffs[0] if not puffs.is_empty() else null
	if puff != null:
		var mat := puff.material_override as ShaderMaterial
		var extent: float = (mat.get_shader_parameter("dimensions") as Vector2).y
		var life: float = mat.get_shader_parameter("life_s")
		var drift: Vector3 = mat.get_shader_parameter("world_velocity")
		_check((inv * puff.global_position).distance_to(contact) <= limit, look + " smoke starts at the wound")
		_check(extent <= s.hull.L * 0.18 + limit and life <= 1.9 and drift.length() * life <= extent * 0.35,
			look + " smoke remains compact and drifts less than one third of its width")
		var hot := LOOK.core(s.faction)
		var cold := LOOK.scorch(s.faction)
		_check(mat.get_shader_parameter("heated_sheath") == true
			and mat.get_shader_parameter("colour_core") == Vector3(hot.r, hot.g, hot.b)
			and mat.get_shader_parameter("colour_sheath") == Vector3(cold.r, cold.g, cold.b),
			look + " smoke carries the ember and soot grade")
	# Check the late debris against a different hull pose than the original burst.
	s.root.position += Vector3(-2.0, 3.0, 4.0)
	s.root.rotation.y -= 0.28
	fx.now = at + WEAP.CRIT_BEAT + 0.16
	fx._run_later()
	_ordnance_debris(fx, s.xf(), contact, limit, burst_pieces, look + " critical")
	if puff != null:
		_check((s.xf().affine_inverse() * puff.global_position).distance_to(contact) <= limit, look + " smoke follows the moving hull")
	var gas: Array = fx.dstate.get("hit_log", []).filter(func(e): return e.what == "gas")
	_check(gas.size() == 1, look + " has no smoke sheets or extra crit haze")
	var counts := {}
	var far := 0.0
	for entry in fx.surface_origins:
		var point: Vector3 = entry[2]
		if detach and entry[1] == "hit flash": point = bad_point
		var d := _distance_to_hull(faces, point)
		far = maxf(far, d)
		counts[entry[1]] = counts.get(entry[1], 0) + 1
		_check(d <= limit, "%s %s misses hull by %.4f (limit %.4f)" % [look, entry[1], d, limit])
	for kind in ["hit pop", "hit flash", "hit fireball", "hit puff", "hit debris", "hit heat"]:
		_check(counts.has(kind), "%s logs the %s origin" % [look, kind])
	_check(counts.get("hit flash", 0) == 1 and counts.get("hit fireball", 0) == 1 and not counts.has("hit vent"),
		look + " has one flash and one fireball with no delayed relight")
	fx.now = at + 2.0
	fx._run_later()
	if puff != null: _check(puff.is_queued_for_deletion(), look + " smoke retires within two seconds of impact")
	print("ORDNANCE_SURFACE %s origins=%d max=%.5f margin=%.5f %s" % [look, fx.surface_origins.size(), far, limit, counts])
	world.free()


func _ordnance_shield(root: Node, look: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.surface_origins = []
	var s = _ship(world, fx, look, "voidsworn")
	var from := Vector3.UP * 30.0
	var hd := {"shield": 10.0, "hull": 0.0, "section": "mid"}
	var tg := WEAP._target(fx, s, s.to_world(s.hull.c), from, true, hd, -1, 1.0, {}, null, {}, true, true)
	WEAP._impact(fx, look, 3, s, tg, fx.now, Color.WHITE, Vector3.DOWN, hd, 1.0, 0.0)
	fx._run_later()
	var hits: Vector4 = s._hits[s._hit_i]
	var ripple: Vector4 = s._hitw[s._hit_i]
	var arc_kind := "lw_shield_arc_star" if look == "star" else "lw_shield_arc_torp"
	var arc := fx.get_node_or_null("fx_weapon_" + arc_kind) as MeshInstance3D
	var faces: PackedVector3Array = s.hull.tm.get_faces()
	_check(arc != null and arc.global_position.distance_to(tg["p"]) <= 0.16
		and _distance_to_hull(faces, s.xf().affine_inverse() * tg["p"]) > s.hull.L * 0.001,
		look + " arcs on the raised shield, not the hull")
	_check(ripple.z > 0.0 and Vector3(hits.x, hits.y, hits.z).is_equal_approx(tg["local"]),
		look + " sends a ripple along the bubble from the impact")
	_check(fx.surface_origins.size() == 1 and fx.surface_origins[0][1] == "shield arrival"
		and fx.pools["plate"].particles.is_empty()
		and s._marks.is_empty() and _drawn(s._dmg_root, "pilot_kind").is_empty(), look + " shield block makes no hull wound or fire")
	world.free()


func _luma(arr: Array, mat: ShaderMaterial, image: Image) -> Vector2:
	var points: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var paint: Color = mat.get_shader_parameter("hull_albedo")
	paint = paint.srgb_to_linear()
	var sum := Vector2.ZERO
	for i in range(0, idx.size(), 3):
		var a := idx[i]
		var b := idx[i + 1]
		var c := idx[i + 2]
		var area := (points[b] - points[a]).cross(points[c] - points[a]).length() * 0.5
		var at := (uv[a] + uv[b] + uv[c]) / 3.0
		var texel := image.get_pixel(int(fposmod(at.x, 1.0) * image.get_width()), int(fposmod(at.y, 1.0) * image.get_height())).srgb_to_linear()
		var colour := paint * texel
		sum += Vector2(Vector3(colour.r, colour.g, colour.b).dot(LUMA) * area, area)
	return sum


func _swap(root: Node, faction: String, miss_scrap := false) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.4, 0.25, 0.17) if faction == "voidsworn" else Color(0.12, 0.56, 0.76))
	img.fill_rect(Rect2i(4, 0, 4, 8), Color(0.22, 0.14, 0.09) if faction == "voidsworn" else Color(0.48, 0.14, 0.57))
	var texture := ImageTexture.create_from_image(img)
	var paint := StandardMaterial3D.new()
	paint.albedo_texture = texture
	if faction == "ithar":
		paint.emission_enabled = true
		paint.emission_texture = texture
		paint.emission_energy_multiplier = 2.0
		paint.clearcoat_enabled = true
		paint.clearcoat = 0.6
		paint.clearcoat_roughness = 0.08
	var pose := Transform3D(Basis(Vector3.UP, 0.09), Vector3(0.2, 0.0, 0.0))
	var s = _ship(world, fx, "swap_" + faction, faction, paint, pose)
	var probes: Array[GlintProbe] = []
	if faction == "ithar": probes = _watch_glints(fx)
	var last_hit := pose * Vector3(-3.0, 1.5, 0.8)
	var kill_contact := pose * Vector3(3.0, 1.5, -0.8)
	var live: MeshInstance3D = s.meshes[0]
	if faction == "ithar":
		DEATH.precompute(fx, s)
		if s.has_meta("cut_task"):
			fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
		DEATH.finish_precompute(fx, s)
		fx.finish_death_pieces_now(s, s.get_meta("cut_job", {}))
		_check(bool(s.get_meta("cut_job", {}).get("built", false)), "Glasswright fixture has a cut built before death")
		s.set_meta("last_hit", [last_hit, Vector3.DOWN, fx.now - 6.0])
		_check(DEATH._glass_tell_origin(fx, s) != last_hit, "Glasswright ignores six-second-old hits")
		s.set_meta("last_hit", [last_hit, Vector3.DOWN, fx.now])
		s.set_meta("death_kill", {"contact": Vector3.INF})
		_check(DEATH._glass_tell_origin(fx, s) == last_hit, "Glasswright uses a fresh hit when the kill contact is invalid")
	fx.death(s.id, "big", {"contact": kill_contact} if faction == "ithar" else {})
	# A different live material value from the template makes resetting the paint at the swap a real test failure.
	var powered := live.get_active_material(0) as ShaderMaterial
	if powered != null:
		powered.set_shader_parameter("hull_albedo", Color(0.68, 0.78, 0.83))
		powered.set_shader_parameter("fx_weather", 0.25 if faction == "voidsworn" else 0.0)
	if s.has_meta("cut_task"):
		fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
	var before: ShaderMaterial
	var saw_seams := false
	var paint_ahead := false
	var peak_cpu := 0
	var swap_cpu := 0
	var swap_paint := 0
	var dropped_scrap := false
	fx.prof_take()
	for i in 180:
		if live.visible: before = live.get_active_material(0) as ShaderMaterial
		if miss_scrap and not dropped_scrap and s.has_meta("pilot_scrap_paint"):
			var prep: Dictionary = s.get_meta("pilot_scrap_paint")
			if prep["rows"].size() == PILOT._scrap_specs(PILOT.GLASS).size():
				_check(PILOT._interior_source(s) == null, "the fallback timing fixture has no authored interior")
				s.remove_meta("pilot_scrap_paint")
				# Keep the BVH for the tear contact. Face-to-material lookup is unavailable at release.
				s.hull.bvh_ranges = []
				dropped_scrap = true
		fx.step(1.0 / 60.0)
		var prof := fx.prof_take()
		peak_cpu = maxi(peak_cpu, int(prof.get("frame_cpu", 0)))
		if not live.visible:
			swap_cpu = int(prof.get("frame_cpu", 0))
			swap_paint = int(prof.get("piece_wreck_paint", 0))
			break
		paint_ahead = paint_ahead or s.get_meta("cut_job", {}).get("paint_ready", false)
		if s.has_meta("death_tell_mesh"):
			var tell := s.get_meta("death_tell_mesh") as MeshInstance3D
			saw_seams = is_instance_valid(tell) and tell.is_visible_in_tree() and tell.mesh.get_surface_count() == 1
	var job: Dictionary = s.get_meta("cut_job", {})
	_check(not live.visible and before != null and job.get("built", false), faction + " swaps a textured hull into built wrecks")
	_check(paint_ahead and swap_paint == 0, faction + " prepares wreck paint before the breakup frame")
	if miss_scrap:
		var chip := world.find_child("pilot_cold_cut_chip", true, false) as MeshInstance3D
		var hull_finish := func(node: MeshInstance3D) -> bool:
			return node != null and str(node.get_meta("debris_finish", "")).begins_with("hull_")
		var rigid: bool = fx.dstate["debris"].any(func(node): return hull_finish.call(node.get_node("mesh")))
		_check(dropped_scrap and (rigid or hull_finish.call(chip)),
			"unprepared Glasswright breakup throws a plate in the hull's own finish (issue 3064)")
		print("PILOT_SWAP_CPU ithar unprepared peak fx step %d us, swap %d us, swap paint preparation %d us" %
			[peak_cpu, swap_cpu, swap_paint])
		world.free()
		return
	print("PILOT_SWAP_CPU %s peak fx step %d us, swap %d us, swap paint preparation %d us" % [faction, peak_cpu, swap_cpu, swap_paint])
	if before != null and job.get("built", false):
		var intact := _luma(live.mesh.surface_get_arrays(0), before, img)
		var wreck := Vector2.ZERO
		var glass_faces := 0
		if faction == "ithar":
			var span: Variant = before.get_shader_parameter("glass_web_span")
			var uniforms := before.shader.get_shader_uniform_list()
			_check(uniforms.any(func(u): return str(u["name"]) == "glass_web_span") and
				span is Vector2 and span.y > 0.0 and before.get_shader_parameter("hull_emission") == texture,
				"Glasswright cracks sample the pane dye on the intact hull")
			var crack := before.get_shader_parameter("glass_crack") as Texture2D
			_check(crack != null and crack.resource_path == DEATH.GLASS_CRACK,
				"Glasswright binds the authored fracture mask on intact panes")
			_check(before.get_shader_parameter("glass_web_hit") == kill_contact and
				is_equal_approx(float(before.get_shader_parameter("glass_web_time")), 1.38) and
				float(before.get_shader_parameter("glass_web_reach")) > 0.5,
				"Glasswright seam glints travel away from the kill contact instead of a fresh older hit")
		for geo: ArrayMesh in job["meshes"]:
			for si in geo.get_surface_count():
				var finish := geo.surface_get_material(si) as ShaderMaterial
				if faction == "ithar" and finish != null and finish.get_shader_parameter("cap_kind") == DEATH.CAP_GLASS:
					glass_faces += 1
					_check(finish.get_shader_parameter("cap_albedo") == DEATH._cap_albedo("ithar", "glass", Vector3.ONE * 0.32),
						"Glasswright uses the shared glass cut colour")
				if finish == null or not finish.shader.code.contains("uniform vec4 hull_albedo"): continue
				# Issue 2966 r8b: Sunward's painted wreck uses the live shader's wreck copy (the same code plus the back-face
				# depth line, fx_hull.gd wreck_copy_shader); Glasswright keeps the live shader itself.
				var want: Shader = DEATH.HULL.wreck_copy_shader(before.shader) if DEATH._wreck_depth_copy(faction) else before.shader
				_check(finish.shader == want, faction + " reuses the live hull shader (or its Sunward wreck copy) at breakup")
				if DEATH._wreck_depth_copy(faction):
					_check(finish.shader != before.shader and finish.shader.code.contains("DEPTH = FRAGCOORD.z"),
						faction + " wreck copy pushes back faces behind")
				_check(finish.get_shader_parameter("wreck_part_space") and
					(finish.get_shader_parameter("wreck_to_part") as Transform3D).is_equal_approx(pose.affine_inverse()),
					faction + " keeps original part-space detail on the moved vertices")
				_check(finish.get_shader_parameter("hull_color") == texture, faction + " retains the living hull's albedo texture")
				_check(finish.get_shader_parameter("fx_weather") == before.get_shader_parameter("fx_weather"), faction + " retains wear")
				_check((finish.get_shader_parameter("death_glass_pigment") == true) == (faction == "ithar"),
					faction + " only Glasswright keeps unpowered pane pigment")
				if faction == "ithar":
					_check(finish.get_shader_parameter("hull_emission") == texture
						and is_equal_approx(float(finish.get_shader_parameter("hull_coat")), 0.6),
						"Glasswright keeps the pane dye mask and clearcoat on the cut surface")
					_check(finish.get_shader_parameter("glass_web_span") == Vector2.ZERO,
						"Glasswright keeps pane cracks off the released pieces")
				wreck += _luma(geo.surface_get_arrays(si), finish, img)
		if faction == "ithar":
			_check(glass_faces > 0, "Glasswright fracture exposes tinted cut faces")
		var intact_mean := intact.x / maxf(intact.y, 0.001)
		var wreck_mean := wreck.x / maxf(wreck.y, 0.001)
		var delta := absf(wreck_mean / maxf(intact_mean, 0.001) - 1.0)
		_check(intact_mean > 0.01 and wreck.y > 0.0 and delta <= 0.10, faction + " wreck luma is within 10% of the previous frame")
		print("PILOT_SWAP %s mean linear paint luma %.4f -> %.4f (%.2f%%)" % [faction, intact_mean, wreck_mean, delta * 100.0])
	if faction == "voidsworn":
		_check(saw_seams and not s.has_meta("death_tell_mesh"), "Sunward shows the shared cut edges before release and clears the tell on swap")
	else:
		var plan: Dictionary = job.get("plan", {})
		_check(int(plan.get("n_frag", -1)) == 3 and plan.get("chips", {}).is_empty(), "Glasswright cuts three broad panes instead of chip sheets")
		_check(not fx.dstate["wrecks"].is_empty(), "Glasswright installs a wreck")
		if not fx.dstate["wrecks"].is_empty():
			var wreck: Dictionary = fx.dstate["wrecks"][0]
			var releases: Array = wreck["cut_events"]
			_check(releases.size() == 1, "only one Glasswright section releases on the breakup frame")
			_glass_scrap(world, fx, s, wreck)
			while fx.now < 2.5: fx.step(1.0 / 60.0)
			_glass_cut_overlaps(world, wreck, true)
			_check(releases.size() >= 2 and float(releases[1]["t"]) - float(releases[0]["t"]) >= 0.20,
				"the next Glasswright section follows at least 0.20 s later")
			var births := []
			for frag in wreck["frags"]:
				if frag.has_meta("glass_cap"):
					var cap: ShaderMaterial = frag.get_meta("glass_cap")
					if wreck["heat_births"].has(cap): births.append(wreck["heat_births"][cap])
			births.sort()
			_check(births.size() >= 2 and float(births[1]) - float(births[0]) >= 0.12,
				"Glasswright shard rim glints start as the shards leave in steps")
			print("PILOT_GLASS_STAGING section releases %s, shard glints %s" % [releases, births])
			while fx.now < 7.0: fx.step(1.0 / 60.0)
			_glass_cut_overlaps(world, wreck, false)
			var count := 0
			for probe in probes: count += probe.sprites.size()
			# No independent draws to track at any point in the 7 s window. The visible glints
			# live in the shard and cut material, so they follow that moving geometry exactly.
			_check(count == 0, "Glasswright death through +7 s emits no free glint sprites (%d)" % count)
			print("PILOT_GLASS_GLINTS free sprites through +7 s: %d" % count)
	world.free()


func _draw_hits_cut(draw: VisualInstance3D, hull: MeshInstance3D, tri: PackedVector3Array) -> bool:
	if draw is Decal and (draw.cull_mask & hull.layers) == 0: return false
	if draw.get_meta("fx_picture_kind", "") == "split_gas":
		# These cards are posed in the shader. Check the skin plane rather than the
		# unposed QuadMesh bounds.
		var mat := (draw as MeshInstance3D).material_override as ShaderMaterial
		if mat == null: return true
		var normal: Variant = mat.get_shader_parameter("split_skin_normal")
		var axis: Variant = mat.get_shader_parameter("axis_local")
		return not normal is Vector3 or not axis is Vector3 or normal.length_squared() < 0.99 or axis.dot(normal) <= 0.0
	var box: AABB = AABB(-draw.size * 0.5, draw.size) if draw is Decal else draw.get_aabb().grow(0.025)
	var poly := draw.global_transform.affine_inverse() * tri
	# Clip the triangle against the projection box. A centroid test misses a
	# small glyph that crosses a corner of a large backing triangle.
	for axis in 3:
		for side in [-1.0, 1.0]:
			var edge: float = box.position[axis] if side < 0.0 else box.end[axis]
			var clipped := PackedVector3Array()
			for i in poly.size():
				var a := poly[i - 1]
				var b := poly[i]
				var da: float = side * (a[axis] - edge)
				var db: float = side * (b[axis] - edge)
				if (da > 0.0) != (db > 0.0): clipped.append(a.lerp(b, da / (da - db)))
				if db <= 0.0: clipped.append(b)
			if clipped.is_empty(): return false
			poly = clipped
	return true


func _glass_cut_overlaps(world: Node3D, wreck: Dictionary, negative: bool) -> void:
	var draws := world.find_children("*", "VisualInstance3D", true, false).filter(func(draw: VisualInstance3D) -> bool:
		return draw.is_visible_in_tree() and (draw is Decal or draw is Label3D or draw is SpriteBase3D
			or (draw is MeshInstance3D and (draw.mesh is QuadMesh or draw.mesh is PlaneMesh))))
	var sample := PackedVector3Array()
	var receiver: MeshInstance3D
	var overlaps := []
	for piece: Node3D in wreck["nodes"] + wreck["frags"]:
		var hull := _mesh(piece)
		if hull == null: continue
		for i in hull.mesh.get_surface_count():
			var mat := hull.get_active_material(i) as ShaderMaterial
			if mat == null or mat.get_shader_parameter("cap_kind") != DEATH.CAP_GLASS: continue
			var arr := hull.mesh.surface_get_arrays(i)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var colors: PackedColorArray = arr[Mesh.ARRAY_COLOR]
			for k in range(0, verts.size(), 3):
				# Main can use a recessed wall or seal the cut at the lip.
				# A synthetic hull can lack the room needed for a recessed wall.
				if colors[k].r < 0.68 and colors[k].g < 0.90: continue
				var tri := hull.global_transform * verts.slice(k, k + 3)
				if (tri[1] - tri[0]).cross(tri[2] - tri[0]).length_squared() < 1e-10: continue
				sample = tri
				receiver = hull
				for draw: VisualInstance3D in draws:
					if not overlaps.has(draw.name) and _draw_hits_cut(draw, hull, tri): overlaps.append(draw.name)
			if hull.material_overlay != null or mat.next_pass != null: overlaps.append(hull.name)
	_check(not sample.is_empty() and overlaps.is_empty(), "Glasswright has a cut face with no decal or quad (%s)" % [overlaps])
	if not negative or receiver == null: return
	var decal := Decal.new()
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	world.add_child(decal)
	world.add_child(quad)
	decal.global_position = (sample[0] + sample[1] + sample[2]) / 3.0
	quad.global_position = decal.global_position
	decal.cull_mask = receiver.layers
	_check(_draw_hits_cut(decal, receiver, sample) and _draw_hits_cut(quad, receiver, sample),
		"cut-face overlap check catches a deliberate projecting decal and coplanar quad")
	decal.cull_mask = 1 << 17   # terrain scorch receivers only
	quad.position += Vector3.ONE * 40.0
	_check(not _draw_hits_cut(decal, receiver, sample) and not _draw_hits_cut(quad, receiver, sample),
		"terrain-only decals and clear quads are not counted as backing overlaps")
	decal.free()
	quad.free()


# Issue 3064 run 2: the Jolt plates beside a pilot death are few and every one wears the hull's own finish.
func _hull_plates(fx, most: int) -> bool:
	var plates: Array = fx.dstate.get("debris", []).filter(func(b): return is_instance_valid(b) and b.visible)
	for b in plates:
		if not str((b.get_node("mesh") as MeshInstance3D).get_meta("debris_finish", "")).begins_with("hull_"): return false
	return plates.size() <= most


func _glass_scrap(world: Node3D, fx, ship, wreck: Dictionary) -> void:
	var cast := world.find_child("pilot_glasswright_scrap", true, false) as PILOT.Fracture
	_check(cast != null and cast.born == wreck["t0"], "Glasswright debris begins at the split, before the core")
	if cast == null: return
	var parent := cast.get_parent() as Node3D
	var origin := parent.global_position
	var scale := parent.global_basis.x.length()
	var card_length: float = PILOT.event(PILOT.GLASS)["card_length"]
	_check(is_equal_approx(scale * card_length / ship.hull.L, PILOT.SCRAP_LENGTH),
		"Glasswright scrap uses the same hull-relative scale as Sunward")
	var ribs := 0
	var panes := 0
	var sizes := {}
	for row: Dictionary in cast.rows:
		var node: Node3D = row["node"]
		var path: String = node.get_meta("pilot_piece")
		_scrap_paint(node, path)
		_check(node.global_position.is_equal_approx(origin), "Glasswright scraps start at the same break contact")
		if path in PILOT.GLASS_RIBS:
			ribs += 1
		else:
			panes += 1
			sizes[row["scale"]] = true
	# Issue 3064 run 2: the whole death adds a few Jolt panes in the hull finish (two throws, at most PILOT_PLATES each).
	_check(panes == 18 and ribs == 3 and sizes.size() == 3 and _hull_plates(fx, 2 * DEATH.PILOT_PLATES),
		"Glasswright throws broad panes, small glass shards and three lattice ribs, not generic plates")
	for i in 5: fx.step(1.0 / 60.0)
	cast._process(0.0)
	var visible: Array = cast.get_children().filter(func(n: Node3D): return n.visible)
	_check(visible.size() >= 9 and visible.size() < cast.rows.size() and visible[0].global_position.distance_to(origin) > 0.01,
		"Glasswright debris moves and releases in steps by the first close capture")
	if not visible.is_empty():
		var solid := _mesh(visible[0])
		var on_edge := solid.to_global(solid.mesh.get_faces()[0])
		var away := on_edge + Vector3.UP * float(ship.hull.L)
		_check(_glint_near_shard(on_edge, solid) and not _glint_near_shard(away, solid),
			"a live shard carries its edge glint and a glint more than one shard width away fails")
	print("PILOT_GLASS_SCRAP panes=%d ribs=%d moving at +0.083 s=%d" % [panes, ribs, visible.size()])


func _fragment_face(mat: Material, live: Dictionary) -> bool:
	if mat == null: return false
	if (live.has(mat) or (mat.has_meta("fx_hull_source") and live.has(mat.get_meta("fx_hull_source")))
			or HULL_INTERIOR.interior_material(mat)):
		return true
	# Generated torn edges are the shared cut-face finish.
	if mat is ShaderMaterial:
		if mat.get_shader_parameter("cap_kind") != null: return true
		var paint: Variant = mat.get_shader_parameter("hull_albedo")
		var tex: Variant = mat.get_shader_parameter("hull_color")
		if not paint is Color: return false
		for src: Material in live:
			if (src is ShaderMaterial and src.get_shader_parameter("hull_color") == tex
					and src.get_shader_parameter("hull_albedo") == paint):
				return true
			if src is BaseMaterial3D and src.albedo_texture == tex and src.albedo_color == paint:
				return true
	return false


func _installed_fragment_faces(world: Node3D, fx: FX, ship, code: String) -> void:
	var live := {}
	for mi: MeshInstance3D in ship.meshes:
		for i in mi.mesh.get_surface_count():
			for mat in [mi.mesh.surface_get_material(i), mi.get_active_material(i)]:
				if mat != null: live[mat] = true
	var faces := 0
	for wreck: Dictionary in fx.dstate["wrecks"]:
		for frag: Node3D in wreck["frags"]:
			var mi := _mesh(frag)
			if mi == null: continue
			for i in mi.mesh.get_surface_count():
				_check(_fragment_face(mi.get_active_material(i), live), code + " cut fragment keeps hull or shared interior finish")
				faces += 1
	_check(not _fragment_face(StandardMaterial3D.new(), live), code + " rejects an unpainted test fragment")
	_check(fx.dstate["debris"].is_empty(), code + " normal cut never releases an unpainted pooled plate")
	_check(world.find_child("pilot_cold_cut_chip", true, false) == null, code + " normal cut does not need a fallback chip")
	print("PILOT_INSTALLED_FRAGMENT_FACES %s %d native surfaces" % [code, faces])


func _installed_paint(root: Node, code: String, faction: String, count: int) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var sv := SV.new()
	world.add_child(sv)
	sv.setup({"id": code, "code": code, "fac": faction, "cls": "Cruiser", "facing": 0,
		"hp": 100, "maxHp": 100, "size": 1.0}, Vector3.ZERO, true)
	_check(sv.a4, code + " loads the installed hull")
	if not sv.a4:
		world.free()
		return
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "death_story": "strain"})
	fx.add_ship(code, sv, {"faction": faction, "cls": "Cruiser", "code": code, "size": 1.0, "shielded": false})
	var ship := fx.ship(code)
	var hit: Dictionary = ship.hull.contact_surface(ship.hull.c, Vector3.UP, true)
	_check(not hit.is_empty(), code + " has a real hull contact")
	if not hit.is_empty():
		DEATH.precompute(fx, ship)
		if ship.has_meta("cut_task"): fx.join_death_cut(ship.get_meta("cut_task"), Time.get_ticks_msec() + 5000)
		DEATH.finish_precompute(fx, ship)
		fx.death(code, "big", {"contact": hit.p})
		# Labelled hulls start their final cut when they die, not on arrival.
		if ship.has_meta("cut_task"): fx.join_death_cut(ship.get_meta("cut_task"), Time.get_ticks_msec() + 15000)
		DEATH.finish_precompute(fx, ship)
		var case_end: float = fx.now + 2.6
		while fx.now < case_end: fx.step(1.0 / 60.0)
		var cast := world.find_child("pilot_glasswright_scrap", true, false) as PILOT.Fracture
		if cast != null: cast._process(0.0)
		_check(ship.has_meta("death_hidden") and fx.wreck_pieces(code) > 0, code + " actually broke on its real hull")
		_installed_fragment_faces(world, fx, ship, code)
		var pieces := _drawn(world, "pilot_piece")
		_check(pieces.size() == count, code + " paints every authored scrap mesh on the installed hull")
		for path in pieces:
			_check(not pieces[path].has_meta("pilot_piece_fallback"), code + " resolves the live paint for " + path)
			_scrap_paint(pieces[path], path)
		print("PILOT_INSTALLED_PAINT %s %d/%d pieces" % [code, pieces.size(), count])
	world.free()


func _blast_scale() -> void:
	var cruiser := CORE.sunward_scale("cruiser", false, 1.0)
	var capital := CORE.sunward_scale("capital", false, 1.0)
	var flagship := CORE.sunward_scale("capital", true, 1.0)
	var chain := CORE.sunward_scale("cruiser", false, 0.80)
	var png := PILOT.DIR + "lw_flash_sunward_heavy_hit/lw_flash_sunward_heavy_hit_color.png"
	var im := Image.new()
	if im.load_png_from_buffer(FileAccess.get_file_as_bytes(png)) != OK:
		_check(false, "cannot read the authored impact flash")
		return
	var cell := im.get_width() >> 2
	var left := cell
	var right := 0
	for y in cell:
		for x in cell:
			if im.get_pixel(x, y).a >= 0.28:
				left = mini(x, left)
				right = maxi(x, right)
	var width := float(right - left + 1) / (float(cell) * PILOT.IMPACT_CROP)
	var near_px := width * cruiser.x * (170.0 / 60.0)
	_check(near_px >= DEATH.CORE_FLASH_PX["cruiser"], "cruiser covers at least 140 painted pixels at camera 60 at peak")
	_check(chain.x > 29.0 * 2.4 and cruiser.x > chain.x and capital.x > cruiser.x and flagship.x > capital.x
		and chain.y > PILOT.HIT_FLAME_LIFE and cruiser.y > chain.y and capital.y > cruiser.y and flagship.y > capital.y
		and flagship.y <= 0.70 and flagship.z <= 0.25,
		"chain, split, capital and flagship scale up from the strongest hit within the flame and flash caps")
	print("PILOT_BLAST_SCALE cruiser peak coverage at camera 60 %.1f px, opening clock %.2f s" % [near_px, cruiser.y])


func run(root: Node, unbound: bool) -> int:
	_fault = unbound
	var old := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	_blast_scale()
	_death(root, PILOT.SUNWARD, "V16_37", "voidsworn")
	_death(root, PILOT.GLASS, "I15_11", "ithar")
	_metal_core_palettes(root)
	_cut_finishes()
	_fallback_finishes(root)
	_scrap_prep_fallback(root)
	_hit(root, "all", {"hull": 30.0}, "voidsworn", true)
	_hit(root, "all", {"hull": 30.0, "crit": true}, "voidsworn", true)
	_hit(root, "all", {"hull": 30.0}, "hegemony", false, "plasma")
	_hit(root, "all", {"hull": 30.0}, "corsair", false, "gauss")
	_hit(root, "all", {"hull": 2.0}, "voidsworn", false)
	_hit(root, "all", {"hull": 30.0}, "ithar", false)
	_hit(root, "all", {"hull": 30.0, "fatal": true}, "voidsworn", false)
	_hit(root, "off", {"hull": 30.0}, "voidsworn", true)
	_hit_surface_fallback(root, false)
	_hit_surface_fallback(root, true)
	_hit_survives_shield_break_kill(root)
	await _hit_survives_target_removal(root, true)
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	await _hit_survives_target_removal(root, false)
	_hit(root, "off", {"hull": 30.0}, "voidsworn", false, "torp")
	_hit(root, "off", {"hull": 30.0}, "voidsworn", false, "star")
	_missing_hit_droplets(root)
	_default_atlas_fallback(root)
	_swap(root, "voidsworn")
	_swap(root, "ithar")
	_swap(root, "ithar", true)
	_paint_hold_cap(root, "voidsworn", false)
	_paint_hold_cap(root, "ithar", true)
	_paint_hold_cap(root, "voidsworn", false, false)
	_late_cut_upload(root)
	_surface_sequence(root, "V16_37", "voidsworn")
	_surface_sequence(root, "I15_11", "ithar")
	if "--pilot-installed" in OS.get_cmdline_user_args():
		_installed_paint(root, "V16_37", "voidsworn", SUNWARD_PLATES)
		_installed_paint(root, "V17_37", "voidsworn", SUNWARD_PLATES)
		_installed_paint(root, "V18_51", "voidsworn", SUNWARD_PLATES)
		_installed_paint(root, "I15_11", "ithar", 21)
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	for look in ["torp", "rockets"]:
		_ordnance_surface(root, look, "--ordnance-detached" in OS.get_cmdline_user_args())
		_ordnance_surface(root, look, false, true)
	for look in ["rockets", "torp", "star"]:
		_ordnance_shield(root, look)
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	print("PILOT_LAYER_ATLAS %s: live flipbooks, 12 Sunward plates, real glass cuts, no metal line sparks, two paint swaps, %d failures" %
		["PASS" if fails == 0 else "FAIL", fails])
	return fails
