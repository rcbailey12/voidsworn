extends SceneTree
# Refs #2827. Exercise the public hit and death routes with full, partial and off switches.
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://fx/faction_look.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const HULL := preload("res://fx/fx_hull.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const WW := preload("res://fx/weapon_weight.gd")
const SHD := preload("res://fx/fx_shaders.gd")
const SCORCH := preload("res://fx/layers/scorch.gd")

var fx: FX
var world: Node3D
var chitin_spur: Mesh
var chitin_scute: Mesh
var hull_paint: StandardMaterial3D
var failures := 0
var saw := {}
var peak_counts := {}


func _init() -> void:
	GUARD.arm(self, "chorus_rupture_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(pass_check: bool, label: String) -> void:
	if not pass_check:
		failures += 1
		printerr("FAIL: ", label)


func _mode(mode: String, quality := "high") -> void:
	OS.set_environment("VS_LAYER_SPLIT", "all,scorch" if mode == "all" else mode)   # issue 3123: "all" leaves scorch out
	LAYERS.reset()
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": quality, "shake": 0.0})
	fx.rng.seed = 2827
	fx.spr_kinds = {}
	fx.dstate["hit_logging"] = true
	saw.clear()
	peak_counts.clear()
	hull_paint = null


func _ship(id: String, faction: String, cls: String, p: Vector3, shield := false, paint: Material = null) -> void:
	var holder := Node3D.new()
	world.add_child(holder)
	holder.position = p
	var model := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(18, 4, 6)
	box.subdivide_width = 13
	box.subdivide_height = 4
	box.subdivide_depth = 5
	model.mesh = box
	if paint != null:
		var textured := ArrayMesh.new()
		textured.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		model.mesh = textured
	model.set_surface_override_material(0, paint if paint != null else StandardMaterial3D.new())
	holder.add_child(model)
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "shielded": shield, "meshes": [model]})


func _close() -> void:
	fx.release()
	world.queue_free()
	await process_frame


func _scan(node: Node, look: Dictionary, active := {}) -> void:
	for child in node.get_children():
		if child is MeshInstance3D and child.visible and child.has_meta("death_vfx_asset") and not child.is_queued_for_deletion():
			var d_asset := str(child.get_meta("death_vfx_asset", ""))
			if d_asset in ["death_chorus_rupture", "death_chorus_ichor"]:
				var d_part := "stage2_rupture" if d_asset == "death_chorus_rupture" else "stage2_ichor"
				var d_mat := child.material_override as ShaderMaterial
				if d_mat != null:
					if fx.now >= float(d_mat.get_shader_parameter("born")):
						active[d_part] = int(active.get(d_part, 0)) + 1
					if not saw.has(d_part):
						var atlas := d_mat.get_shader_parameter("atlas") as Texture2D
						var norm := d_mat.get_shader_parameter("normal_map") as Texture2D
						_check(atlas != null and atlas.resource_path.contains(d_asset)
							and norm != null and bool(d_mat.get_shader_parameter("baked_palette"))
							and is_equal_approx(float(d_mat.get_shader_parameter("organic_mode")), 1.0),
							d_part + " binds Stage 2 RTX 5080 vacuum flash-freeze flipbook without red tint")
						saw[d_part] = fx.now
		if child is MeshInstance3D and child.has_meta("rupture_part") and not child.is_queued_for_deletion():
			var part: String = child.get_meta("rupture_part")
			var asset: String = child.get_meta("rupture_asset")
			var material: ShaderMaterial = child.material_override
			if material == null:
				_check(false, part + " has no bound rupture material")
				continue
			var is_scute := part in ["scute", "scute_chip"]
			if hull_paint != null and part in ["scute", "scute_chip", "tissue", "gristle"]:
				_check(_victim_debris(material, part, asset, look), part + " uses the victim's bound paint and pigments")
			if fx.now >= float(material.get_shader_parameter("born")):
				active[part] = int(active.get(part, 0)) + 1
			if not saw.has(part):
				# Issue 3019 run 4: torn tissue, tear and gristle at a death are broken solid chunks (chitin_chip) in their own tones.
				var slot := "tissue"
				if asset == "ichor_jet":
					slot = "ichor"
				elif part == "gristle" or (asset == "chitin_chip" and part not in ["tissue", "tear"]):
					slot = "chitin"
				var colour: Color = look[slot]
				var tint: Vector3 = material.get_shader_parameter("pigment")
				_check(RUPTURE.bound(material, asset), part + " has its actual atlas and data bindings")
				_check(tint.is_equal_approx(Vector3(colour.r, colour.g, colour.b)), part + " uses the victim's " + slot)
				if slot == "tissue" and asset != "chitin_chip":
					var edge: Vector3 = material.get_shader_parameter("tissue_edge")
					_check(edge.is_equal_approx(_rgb(look.tissue_edge)), part + " binds the victim's umber edges")
				_check(material.shader.code.contains("EMISSION = vec3(0.0)"), part + " is lit by the scene without emission")
				var slots: Array = RUPTURE.MAPS.get(asset, ["chitin_map"])
				if asset == "chitin_chip":
					_check(child.mesh == (chitin_scute if part in ["scute_chip", "tissue", "tear"] else chitin_spur), part + " uses the kit's textured geometry")
					if is_scute:
						_check((material.get_shader_parameter("piece_scale") as Vector3).x < 0.35, part + " is a thin shell, not a lump")
						slots = ["chitin_map", "hull_paint"]
					if part in ["scute", "scute_chip", "tissue", "gristle", "tear"]:
						_check(float(material.get_shader_parameter("jag")) > 0.0,
							part + " is broken along its own planes, not a smooth oval (issue 3019 run 4)")
				elif asset == "ichor_jet":
					var size := (child.mesh as QuadMesh).size
					_check(size.y >= 0.75 * size.x, part + " keeps the bake's rounded proportions")
				if part == "heavy_wound":
					var scute: Vector3 = material.get_shader_parameter("scute")
					var mesh := child.mesh as ArrayMesh
					var plane: Vector4 = material.get_shader_parameter("rupture_depth_plane")
					_check(mesh != null and mesh.surface_get_array_len(0) > 300
						and mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR != 0,
						part + " has a fitted skin grid with a coverage mask")
					var mouth: Vector4 = material.get_shader_parameter("mouth_shape")
					_check(scute.is_equal_approx(_rgb(look.chitin)) and mouth.x > 0.0
						and float(material.get_shader_parameter("bowl_depth")) > 0.4 * mouth.x,
						part + " binds dark chitin and a recessed bowl (issue 3019)")
					_check(not material.shader.code.contains("cross(dFdx(VERTEX), dFdy(VERTEX))")
						and mesh != null and mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_NORMAL != 0,
						part + " shades with the mesh's own smooth normals, not flat facets (issue 3019)")
					_check(plane.z < 0.0 and plane.w < 0.5 and material.shader.code.contains(RUPTURE.INTERIOR_TISSUE)
						and (material.get_shader_parameter("pocket_ichor") as Vector3).is_equal_approx(_rgb(look.ichor)),
						part + " shades the recessed floor with the split's tissue and depth-dependent occlusion")
				for uniform in slots:
					var broken := material.duplicate() as ShaderMaterial
					broken.set_shader_parameter(uniform, null)
					_check(not RUPTURE.bound(broken, asset), part + " fails proof with missing " + uniform)
				if hull_paint != null and part in ["scute", "scute_chip", "tissue", "gristle"]:
					var grey := material.duplicate() as ShaderMaterial
					grey.set_shader_parameter("pigment", Vector3(0.2, 0.2, 0.2))
					_check(not _victim_debris(grey, part, asset, look) and not _victim_debris(null, part, asset, look),
						part + " fails victim proof with fixed grey or no material")
				if part in ["wreck_lip", "chitin_strut"]:
					_check(child.get_parent().has_meta("rupture_face"), part + " is parented to its torn face")
				saw[part] = fx.now
		if child.get_child_count() > 0:
			_scan(child, look, active)


func _victim_debris(material: ShaderMaterial, part: String, asset: String, look: Dictionary) -> bool:
	if not RUPTURE.bound(material, asset):
		return false
	var shell := part in ["scute", "scute_chip"]
	var tint: Variant = material.get_shader_parameter("pigment")
	if not tint is Vector3 or not tint.is_equal_approx(_rgb(look.tissue if part == "tissue" else look.chitin)):
		return false
	if shell:
		var paint_tint: Variant = material.get_shader_parameter("paint_tint")
		return material.get_shader_parameter("painted") == true and material.get_shader_parameter("hull_paint") == hull_paint.albedo_texture \
			and paint_tint is Vector3 and paint_tint.is_equal_approx(_rgb(hull_paint.albedo_color.srgb_to_linear()))
	if asset == "chitin_chip":
		return true
	var edge: Variant = material.get_shader_parameter("tissue_edge")
	return edge is Vector3 and edge.is_equal_approx(_rgb(look.chitin if part == "gristle" else look.tissue_edge))


func _advance(seconds: float, look: Dictionary) -> void:
	var until: float = fx.now + seconds
	while fx.now < until:
		fx.step(1.0 / 60.0)
		var active := {}
		_scan(fx, look, active)
		for part in active:
			peak_counts[part] = maxi(int(peak_counts.get(part, 0)), int(active[part]))
		await process_frame


func _no_old_contact(label: String) -> void:
	var log: Array = fx.dstate.get("hit_log", [])
	_check(not log.any(func(row): return row.what in ["heat", "vent", "flash", "debris", "ember", "spark", "gas"]),
		label + " has no generic hull reaction")
	for row in log:
		if row.what == "drop":
			_check((row.v as Vector3).dot(row.n) > 0.0, label + " throws organic matter outward")
	_check(not fx.spr_kinds.has(FX.SpriteKind.BIO_CONTACT_GLOB), label + " has no contact glob")


func _contact(weapon: String, kind: String, attacker: String, victim: String, hit: Dictionary, expected: Array,
		mode := "all", quality := "high") -> void:
	_mode(mode, quality)
	_ship("A", attacker, "Cruiser", Vector3.BACK * 25.0)
	_ship("T", victim, "Cruiser", Vector3.ZERO, float(hit.shield) > 0.0)
	var target = fx.ship("T")
	if victim == "chorus" and weapon == "gsentry":
		# The victim's resolved look wins, even if it differs from the faction default.
		target.fac = target.fac.duplicate(true)
		target.fac["death"]["tissue"] = [0.12, 0.04, 0.031]
		target.fac["death"]["tissue_edge"] = [0.079, 0.040, 0.025]
	var look := DEATH.rupture_palette(target)
	var tag := "%s %s into %s (%s)" % [mode, weapon, victim, quality]
	if weapon.is_empty():
		fx.standalone_hit("T", hit, Vector3.BACK * 25.0, bool(hit.get("breaking", false)))
		await _advance(0.24, look)
	else:
		var shot := fx.volley("A", kind, "T", {"weapon_id": weapon, "shots": [true], "hits": [hit]})
		var impacts: Array = shot.get("impacts", [])
		_check(impacts.size() == 1, tag + " reached its public contact")
		if weapon == "bioplasma" and "heavy_wound" in expected:
			_check_bioplasma_tell(look.ichor)
		await _advance(float(impacts[0]) + 0.28 if not impacts.is_empty() else 2.0, look)
	for part in expected:
		_check(saw.has(part), tag + " reached " + part)
	_check(saw.size() == expected.size(), tag + " drew only its contact layers (%s)" % str(saw.keys()))
	if victim == "chorus" and (float(hit.hull) > 0 or WEAP.armor_glance(hit)):
		if expected.is_empty():
			_check(fx.spr_kinds.has(15) and fx.spr_kinds.has(20), tag + " keeps the old wet drops and mist")
		else:
			_no_old_contact(tag)
			if "heavy_wound" in expected:
				var wound := fx.find_child("Rupture_heavy_wound", false, false) as MeshInstance3D
				var contact: Dictionary = target.get_meta("rupture_contact", {})
				if wound != null and not contact.is_empty():
					# Run 7: the wound is a fitted mesh, not a square grid; it keeps the side it was drawn for.
					var side := float(wound.get_meta("wound_side", 0.0))
					var size := Vector2(side, side)
					var jet := fx.find_child("Rupture_ichor", false, false) as MeshInstance3D
					var frame := DEATH.rupture_pose(target)
					var origin := frame.affine_inverse() * wound.global_position
					_check(origin.distance_to(contact.p) <= size.x * 0.025, tag + " keeps the tear on the moving contact")
					var wound_normal := (frame.basis * (contact.n as Vector3)).normalized()
					_check(wound.global_basis.z.normalized().dot(wound_normal) > 0.999,
						tag + " seats the wound on the struck face")
					# Issue 3019 run 2: the heavy jet vents past the hull's outline (Neon on run 1), still shorter than the wound grid.
					_check(size.x > target.hull.L * 0.125 and size.x < target.hull.L * 0.205
						and size.y >= size.x * 0.9 and jet != null
						and (jet.mesh as QuadMesh).size.x <= size.x * 0.95, tag + " has one compact opening and a short spill")
					_check(_live_gas(fx) > 0, tag + " vents a brief rupture mist (issue 3019)")
					# Run 3: the mist is a broken spray of small dark puffs, never one card longer than the wound grid
					# (run 2 drew a giant beige banana, Neon look r2). Run 4: still umber, a little lighter so it reads (Neon look r3).
					var cards := _gas_cards(fx)
					var small_dark := cards.size() >= 3
					for card in cards:
						var cm := (card as MeshInstance3D).material_override as ShaderMaterial
						small_dark = small_dark and (cm.get_shader_parameter("dimensions") as Vector2).y <= size.x * 0.75 \
							and (cm.get_shader_parameter("colour_sheath") as Vector3).x <= 0.3
					_check(small_dark, tag + " sprays small dark mist puffs, no big pale card (issue 3019 run 3, %d cards)" % cards.size())
					var skin := RUPTURE.skin_mouths(target)
					_check(skin.size() == 1 and (skin[0][0] as Vector4).distance_to(Vector4(contact.p.x, contact.p.y, contact.p.z, (skin[0][0] as Vector4).w)) < 1e-4,
						tag + " registers the wound bowl's mouth on its hull (issue 3019)")
				else:
					_check(false, tag + " has a live heavy wound at the contact")
			if "ichor" in expected:
				_check(peak_counts.get("ichor", 0) == 1, tag + " has one short jet")
				await _advance(0.62, look)
				var after := {}
				_scan(fx, look, after)
				_check(not after.has("ichor"), tag + " jet is gone by settle")
			_check(fx.pools["plate"].emitted == 0 and not fx.spr_kinds.has(20) and not fx.spr_kinds.has(27),
				tag + " emitted no hot plates, puffs or soot")
	elif attacker == "chorus" and victim == "voidsworn":
		_check(target.has_meta("acid_spots"), "a Chorus weapon still marks metal without ejecting organic matter")
	await _close()


# Issue 3019: the baked gas volume of the heavy hit's mist, still drawn.
func _live_gas(node: Node) -> int:
	var count := 0
	for child in node.get_children():
		if child is MeshInstance3D and child.get_meta("fx_picture_kind", "") == "gas" and child.visible:
			count += 1
		count += _live_gas(child)
	return count


func _gas_cards(node: Node) -> Array:
	var cards := []
	for child in node.get_children():
		if child is MeshInstance3D and child.get_meta("fx_picture_kind", "") == "gas" and child.visible:
			cards.append(child)
		cards.append_array(_gas_cards(child))
	return cards


# Issue 3019: some skin surface of the hull carries the wound's mouth in its damage shader.
func _bowl_count(target) -> int:
	var most := 0
	for m in target.meshes:
		var mi := m as MeshInstance3D
		if mi == null:
			continue
		for si in mi.get_surface_override_material_count():
			var mat := mi.get_surface_override_material(si) as ShaderMaterial
			if mat != null and mat.get_shader_parameter("fx_bowl_count") != null:
				most = maxi(most, int(mat.get_shader_parameter("fx_bowl_count")))
	return most


func _skin_cut(target) -> bool:
	for m in target.meshes:
		var mi := m as MeshInstance3D
		if mi == null:
			continue
		for si in mi.get_surface_override_material_count():
			var mat := mi.get_surface_override_material(si) as ShaderMaterial
			if mat != null and int(mat.get_shader_parameter("fx_mouth_count")) >= 1:
				return true
	return false


func _check_bioplasma_tell(ichor: Color) -> void:
	var bright: POOLS.Pool = fx.pools["spr"]
	var matched := false
	for offset in range(0, bright.pending.size(), POOLS.STRIDE * bright.vpp):
		if int(bright.pending[offset + 18]) != FX.SpriteKind.BOLT_BIO:
			continue
		var pigment := Vector3(bright.pending[offset + 12], bright.pending[offset + 13], bright.pending[offset + 14])
		matched = pigment.is_equal_approx(_rgb(ichor)) and bright.pending[offset + 15] <= 1.0 \
			and bright.pending[offset + 3] < 0.0
	_check(matched, "heavy bioplasma approaches the Chorus hull in dim victim ichor, not bright green")


func _id_only() -> void:
	_mode("all", "low")
	WEAP._throw_debris(fx, Vector3.ZERO, Vector3.UP, Vector3.UP, fx.now, 1.0, 3, 4.0, 0.3, 0.0, "shell", "chorus")
	_scan(fx, DEATH.rupture_palette(null, "chorus"))
	_check(saw.keys().size() == 2 and saw.has("tissue") and saw.has("ichor"), "victim id alone resolves the organic material")
	WEAP._throw_debris(fx, Vector3.ZERO, Vector3.UP, Vector3.UP, fx.now, 1.0, 3, 4.0, 0.3, 0.0, "shell")
	_check(fx.pools["plate"].emitted > 0, "unidentified victim keeps the shared plate fallback")
	await _close()


func _kill(cls: String, cause: String, tell: float, mode := "all") -> void:
	_mode(mode, "low" if cls == "Frigate" else "high")
	var organic := mode == "all" and cause != "board"
	if organic:
		hull_paint = StandardMaterial3D.new()
		hull_paint.albedo_color = Color(0.45, 0.25, 0.14)
		var image := Image.create_empty(2, 2, false, Image.FORMAT_RGB8)
		image.fill(Color(0.38, 0.23, 0.16))
		hull_paint.albedo_texture = ImageTexture.create_from_image(image)
	_ship("T", "chorus", cls, Vector3.ZERO, false, hull_paint)
	var target = fx.ship("T")
	if organic:
		# The victim differs from the shared faction even when the cut worker used the same hull mesh.
		target.fac = target.fac.duplicate(true)
		target.fac.interior.roles.chitin = [0.061, 0.031, 0.018]
		target.fac.interior.roles.tissue = [0.050, 0.018, 0.016]
		target.fac.interior.roles.tissue_edge = [0.072, 0.039, 0.024]
	var look := DEATH.rupture_palette(target)
	if cause == "melt":
		target.set_stages(fx, [0, 3, 0])
		_check(target.damage_counts().fire == 0 and target.damage_counts().smoke == 0, "layered wound has no heat or haze overlay")
	DEATH.precompute(fx, target)
	for i in 720:
		if (target.get_meta("cut_job", {}) as Dictionary).get("built", false):
			break
		fx.step(1.0 / 60.0)
		await process_frame
	if organic:
		# The BVH still knows the original paint. Scutes must use the current damage material instead.
		var live := HULL.damage_material(hull_paint, target.xf(), {}, target.hull.L, true)
		hull_paint = hull_paint.duplicate() as StandardMaterial3D
		hull_paint.albedo_color = Color(0.34, 0.16, 0.09)
		var repainted := Image.create_empty(2, 2, false, Image.FORMAT_RGB8)
		repainted.fill(Color(0.27, 0.14, 0.08))
		hull_paint.albedo_texture = ImageTexture.create_from_image(repainted)
		live.set_shader_parameter("hull_albedo", hull_paint.albedo_color)
		live.set_shader_parameter("hull_color", hull_paint.albedo_texture)
		for mesh: MeshInstance3D in target.meshes:
			mesh.set_surface_override_material(0, live)
	var start: float = fx.now
	fx.spr_kinds.clear()
	fx.death("T", cause, {"contact": null if cls == "Frigate" else Vector3(0, 0, 3)})
	_check(is_equal_approx(float(target.get_meta("death_split")) - start, tell), cls + " keeps the tell clock")
	await _advance(tell + 0.95, look)
	if organic:
		for part in ["tell", "tear", "tissue", "stage2_rupture", "stage2_ichor", "scute", "scute_chip", "gristle", "wreck_lip"]:
			_check(saw.has(part), cls + " death has " + part)
		_check(not saw.has("ichor"), cls + " death does not double-draw legacy 64px ichor jet")
		_check(fx.pools["plate"].emitted == 0 and fx.pools["shd"].emitted == 0
			and fx.dstate.get("debris", []).is_empty(), cls + " did not throw generic rocks or shards")
		var wrecks: Array = fx.dstate["wrecks"]
		_check(wrecks.size() == 1 and wrecks[0].gas_vents == 0 and wrecks[0].nodes.size() >= 2, cls + " broke without a gas vent")
		_check(not fx.spr_kinds.has(15) and not fx.spr_kinds.has(20) and not fx.spr_kinds.has(27)
			and fx._flashes.is_empty(), cls + " death has no globs, smoke or flashes")
		var chitin: Color = look.chitin
		var dressed := 0
		var depths := []
		if not wrecks.is_empty():
			for piece: Node3D in wrecks[0].nodes:
				var wreck_hull := piece.get_node("WreckHull") as MeshInstance3D
				var depth: Variant = wreck_hull.get_instance_shader_parameter(&"rupture_depth_plane")
				_check(depth is Vector4 and depth != Vector4.ZERO, cls + " binds the split plane on its wreck piece")
				if depth not in depths: depths.append(depth)
				var mesh := wreck_hull.mesh
				for i in mesh.get_surface_count():
					var mat := mesh.surface_get_material(i) as ShaderMaterial
					if mat != null and mat.get_shader_parameter("chorus_rupture") == true:
						var tint: Vector3 = mat.get_shader_parameter("rupture_chitin")
						_check(tint.is_equal_approx(Vector3(chitin.r, chitin.g, chitin.b)), cls + " cut face binds dark chitin")
						var deep: Vector3 = mat.get_shader_parameter("rupture_tissue")
						var edge: Vector3 = mat.get_shader_parameter("rupture_tissue_edge")
						_check(deep.is_equal_approx(_rgb(look.tissue)) and edge.is_equal_approx(_rgb(look.tissue_edge)),
							cls + " cut face binds both tissue tones")
						var seep: Vector3 = mat.get_shader_parameter("rupture_ichor")
						_check(seep.is_equal_approx(_rgb(look.ichor)), cls + " cut face binds the victim's murky seep colour")
						dressed += 1
		_check(dressed > 0, cls + " death exposed a dressed cut face")
		_check(depths.size() >= 2, cls + " keeps distinct depth planes on opposite sides of the tear")
		if not wrecks.is_empty() and cls != "Frigate":
			_check(saw.has("tear") and absf(fx.death_core_at("T") - float(saw.get("tear", -10.0)) - 0.10) < 0.025,
				cls + " puts the kill cue 0.10 s after the actual split")
			_check(peak_counts.get("wreck_lip", 0) >= 2 and peak_counts.get("chitin_strut", 0) >= 2,
				cls + " dresses both torn faces with tissue and chitin")
			_check(peak_counts.get("stage2_ichor", 0) >= 2, cls + " opens twin Stage 2 ichor vents (%d)" % int(peak_counts.get("stage2_ichor", 0)))
			await _advance(0.95, look)
			var settled := {}
			_scan(fx, look, settled)
			_check(not settled.has("stage2_ichor") and settled.get("chitin_strut", 0) >= 2,
				cls + " Stage 2 ichor vents fade by settle and chitin stays on the wreck")
	else:
		if cause != "board":
			_check(saw.has("stage2_rupture") and saw.has("stage2_ichor") and not saw.has("scute"),
				"%s %s uses Stage 2 Chorus rupture and ichor without legacy organic globs" % [mode, cls])
			_check(not fx.spr_kinds.has(15), mode + " emits no legacy _organic_spill globs")
		else:
			_check(saw.is_empty(), "%s %s %s has no layered organic art" % [mode, cls, cause])
			_check(target.get_meta("death_hulk", false), "boarding still leaves a cold hulk")
	await _close()


func _check_jet_art(frame: Image, normals: Image) -> void:
	# Count readable islands, not single pixels from antialiased edges. The old strokes joined at the root.
	const EDGE := 64
	var darkest := 1.0
	var lightest := 0.0
	var low_normal := 1.0
	var high_normal := 0.0
	var soft_edges := 0
	for y in frame.get_height():
		for x in frame.get_width():
			var colour := frame.get_pixel(x, y)
			if colour.a >= 0.72:
				darkest = minf(darkest, colour.r)
				lightest = maxf(lightest, colour.r)
				var facing := normals.get_pixel(x, y).g
				low_normal = minf(low_normal, facing)
				high_normal = maxf(high_normal, facing)
			elif colour.a > 0.12 and colour.a < 0.5:
				soft_edges += 1
	_check(lightest - darkest > 0.25 and soft_edges > 8, "ichor has internal shade, a wet catchlight and soft edges")
	_check(low_normal < 0.36 and high_normal > 0.64, "ichor normal bake curves in both directions for scene lighting")
	frame.resize(EDGE, EDGE, Image.INTERPOLATE_BILINEAR)
	var wet := {}
	for y in EDGE:
		for x in EDGE:
			if frame.get_pixel(x, y).a >= 0.40:
				wet[Vector2i(x, y)] = true
	var islands := 0
	for start in wet.keys():
		if not wet.erase(start):
			continue
		var pending: Array[Vector2i] = [start]
		var area := 0
		var bounds := Rect2i(start, Vector2i.ONE)
		while not pending.is_empty():
			var p: Vector2i = pending.pop_back()
			area += 1
			bounds = bounds.expand(p + Vector2i.ONE).expand(p)
			for step in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				if wet.erase(p + step):
					pending.append(p + step)
		if area >= 3 and maxf(bounds.size.x, bounds.size.y) <= 2.8 * minf(bounds.size.x, bounds.size.y):
			islands += 1
	_check(islands >= 3, "ichor flight has at least three separate, rounded drop silhouettes (%d)" % islands)
	print("CHORUS_JET islands=", islands)


func _run() -> void:
	var base := LOOK.of("chorus")
	var style: Dictionary = base.interior.roles
	_check(style.tissue[0] < 0.07 and style.tissue[0] > style.tissue[1] * 2.0
		and absf(style.tissue[1] - style.tissue[2]) < 0.007, "rupture depths are dark maroon, not stark red")
	_check(style.tissue_edge[0] < 0.10 and style.tissue_edge[1] > style.tissue[1] * 1.6
		and style.tissue_edge[0] < style.tissue_edge[1] * 2.0, "rupture edges move toward warm brown")
	_check(style.chitin[0] <= 0.065 and style.chitin[0] > 1.5 * style.chitin[1]
		and style.chitin[1] > 1.5 * style.chitin[2], "rupture solids are dark umber horn, not cream")
	# Issue 3019 run 2: olive ichor read as yellow-green orbs on the split seam (Neon, R506, Ryan Dec 3). Dark wet umber.
	_check(style.ichor[0] <= 0.08 and style.ichor[1] < 0.75 * style.ichor[0] and style.ichor[2] < 0.75 * style.ichor[1]
		and style.ichor[2] > 0.01, "ichor pigment stays dark wet umber, never olive or lime")
	var kit := (load(RUPTURE.CHITIN_KIT) as PackedScene).instantiate()
	chitin_spur = (kit.find_child("chorus_bolt_spur_chitin", true, false) as MeshInstance3D).mesh
	chitin_scute = (kit.find_child(RUPTURE.SCUTE_PART, true, false) as MeshInstance3D).mesh
	kit.free()
	_check_interior_palette(style)
	await _check_wreck_dressing()
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RUPTURE.DIR + "bake_manifest.json"))
	_check(manifest.status in ["placeholder", "blender_bake"] and manifest.grid == 4 and manifest.frames == 16,
		"atlas status is explicit and uses the 16-frame death layout")
	print("CHORUS_ATLAS status=", manifest.status)
	for asset in RUPTURE.MAPS:
		var atlas := load(RUPTURE.DIR + asset + "_color.png") as Texture2D
		var image_data := atlas.get_image()
		var tile := int(manifest.tile)
		_check(atlas.get_width() == tile * 4, asset + " matches the atlas manifest")
		for i in 16:
			var rect := Rect2i(Vector2i(i % 4, i / 4) * tile, Vector2i.ONE * tile)
			_check(image_data.get_region(rect).detect_alpha() == Image.ALPHA_BLEND, asset + " frame %d has alpha detail" % i)
		if asset == "ichor_jet":
			var flight := Rect2i(Vector2i(1, 2) * tile, Vector2i.ONE * tile)
			var normals := load(RUPTURE.DIR + "ichor_jet_normal.png") as Texture2D
			_check("normal" in manifest.assets.ichor_jet.channels, "ichor bake declares the curved normal sheet")
			if normals != null:
				_check_jet_art(image_data.get_region(flight), normals.get_image().get_region(flight))
			else:
				_check(false, "ichor normal atlas loads")
	var solid := {"shield": 0, "hull": 9, "section": "mid"}
	var heavy := {"shield": 0, "hull": 29, "section": "mid", "crit": true}
	var heavy_parts := ["heavy_wound", "ichor", "ichor_fork", "chitin"]
	for row in [["battery", "battery"], ["gsentry", "flak"], ["turbo", "battery"], ["nlance", "lance"],
			["gauss", "gauss"], ["torp", "torp"], ["bioplasma", "bio"], ["tendril", "bio"]]:
		var attacker := "chorus" if row[1] == "bio" else "voidsworn"
		await _contact(row[0], row[1], attacker, "chorus", heavy, heavy_parts)
	await _contact("", "", "voidsworn", "chorus", solid, ["wound_lip", "tissue", "ichor"])
	await _contact("", "", "voidsworn", "chorus", {"shield": 0, "hull": 0, "armorFraction": 1.0}, ["tissue"])
	await _contact("", "", "voidsworn", "chorus", {"shield": 5, "hull": 0, "breaking": true}, [])
	await _contact("", "", "voidsworn", "chorus", {"shield": 4, "hull": 30, "killed": true, "breaking": true},
		heavy_parts, "all", "low")
	await _contact("", "", "voidsworn", "chorus", heavy, heavy_parts, "core,debris,scorch")
	await _check_skin_cut()
	await _check_heavy_aim_scope()
	await _check_pocket_weight()
	await _check_pocket_budget()
	await _check_heavy_cut_guard()
	await _contact("bioplasma", "bio", "chorus", "voidsworn", solid, [])
	await _contact("", "", "voidsworn", "chorus", solid, [], "off")
	for mode in ["sparks", "core,debris", "core,scorch", "debris,scorch"]:
		await _contact("", "", "voidsworn", "chorus", solid, [], mode)
	await _id_only()
	await _kill("Frigate", "blast", 0.35)
	await _kill("Cruiser", "melt", 1.38)
	await _kill("Bio-titan", "blast", 2.0)
	await _kill("Cruiser", "board", 0.72)
	await _kill("Cruiser", "blast", 1.38, "off")
	await _kill("Cruiser", "blast", 1.38, "sparks")
	print("CHORUS_RUPTURE failures=", failures)
	quit(1 if failures else 0)


func _rgb(colour: Color) -> Vector3:
	return Vector3(colour.r, colour.g, colour.b)


# Issue 3019: the heavy wound is cut into the carapace. The hull's own skin surface discards inside the same mouth
# the bowl uses, and closes again when that pocket is evicted.
func _check_skin_cut() -> void:
	_mode("all")
	_ship("T", "chorus", "Cruiser", Vector3.ZERO, false, StandardMaterial3D.new())
	var target = fx.ship("T")
	var look := DEATH.rupture_palette(target)
	_wound_at(target, look, fx.now + 0.01, 0.0, 0.0)
	await _advance(0.1, look)
	var skin := RUPTURE.skin_mouths(target)
	_check(skin.size() == 1 and _skin_cut(target), "a heavy wound opens the hull's own skin over its bowl")
	if skin.size() == 1:
		var spec: Array = skin[0]
		var wound := fx.find_child("Rupture_heavy_wound", false, false) as MeshInstance3D
		var mouth: Vector4 = wound.material_override.get_shader_parameter("mouth_shape") if wound != null else Vector4.ZERO
		_check(is_equal_approx((spec[0] as Vector4).w, mouth.x) and (spec[3] as Vector4).x == 0.0
			and is_equal_approx((spec[3] as Vector4).y, mouth.y) and is_equal_approx((spec[3] as Vector4).w, mouth.w),
			"the skin cut and the bowl share one mouth radius and shape")
		_check((spec[1] as Vector4).w > float(wound.material_override.get_shader_parameter("bowl_depth")) if wound != null else false,
			"the skin cut reaches below the bowl floor")
		# Run 2: inside a bowl the hull cuts every face (rib sides, walls) and its built interior, and the bowl is tucked
		# under the intact skin rather than lying on it.
		_check(_bowl_count(target) == 1, "the skin surface marks the heavy wound as a bowl (issue 3019 run 2)")
		var code: String = HULL._damage_code("shader_type spatial;\nvoid fragment() { ALBEDO = vec3(1.0); }")
		_check(code.contains("bool fx_bowl = i < fx_bowl_count;") and code.contains("!fx_bowl && dot(plane_d, plane_d)")
			and code.contains("fx_surface_tone *= 1.0 - 0.15 * fx_lip;")
			and code.contains("h > R * (fx_bowl ? 1.6 : 0.8)") and code.contains("max(ROUGHNESS, 0.7), fx_lip"),
			"a bowl cuts rib sides and walls and darkens the hull's own skin at its torn lip (issue 3019 run 2)")
		_check(SHD.INTERIOR.contains("if (i < fx_bowl_count && h > -fx_axes[i].w && h < R * 1.6)"),
			"the built interior is cut inside a bowl up to 1.6 R over the mouth (issue 3019 run 3)")
		if wound != null:
			var wm := wound.material_override as ShaderMaterial
			_check(wm.shader.code.contains("if (COLOR.r < 0.48) { discard; }"),
				"the bowl's tucked skirt is drawn only where the skin was found over it (issue 3019 run 2, run 7)")
			# Run 7: one mesh: the stepped bowl, the broken shell (its thickness, shards, crack grooves) and the sinew.
			_check(wound.mesh.get_surface_count() == 3 and wound.mesh.surface_get_array_len(1) > 0
				and wound.mesh.surface_get_array_len(2) > 0 and wm.get_shader_parameter("wound_muscle") is Vector3,
				"the wound mesh carries the stepped bowl, the broken shell and torn sinew (issue 3019 run 7)")
			_check_wound_geometry(target, wound, spec)
		# Run 7: the skin is cut on the broken outline and along real crack splits, the same functions as the mesh.
		_check(code.contains("edge = fx_armour(i, x, y, R, fx_px, fx_seam, fx_lean, fx_gone);")
			and code.contains("0.06 * d * d * (1.0 - abs(2.0 * f - 1.0)) + 0.008 * (0.5 + 0.5 * sin(a * 29.0 + fx_shapes[i].z * 3.0))")
			and code.contains("0.5 + 0.5 * sin(x * 7.13 + 2.0 * sin(x * 3.31))")
			and code.contains("NORMAL = normalize(NORMAL + fx_lean_view);") and not code.contains("fx_hash("),
			"the hull's own skin is cut on the wound's broken outline and its cracks, nothing painted (issue 3019 run 7)")
		# Run 8 (Neon look r7): thin crack splits shade instead of cutting a 1 px black line; the hull's inside seen
		# through a heavy wound stays dark (B21_11's pale pod bulge); grazing sheen is held off round the lip.
		_check(code.contains("float fx_px = length(fwidth(fx_hull_p));") and code.contains("if (d.x < w - px * 0.75) { gone = true; }")
			and code.contains("if (fx_wound_back > 0.0) {") and code.contains("smoothstep(0.06, 0.32, abs(dot(NORMAL, VIEW))), fx_lip_wide)"),
			"thin cracks shade not alias, the hull's inside stays dark, no grazing speckle at the lip (issue 3019 run 8)")
		if wound != null:
			var wcode: String = (wound.material_override as ShaderMaterial).shader.code
			# Run 9 (Neon look r8: stick-like strands): the floor is about 1.4 px, not run 8's 3+ px.
			_check(wcode.contains("0.7 * per_px / scale - CUSTOM0.z") and wcode.contains("clip_mouths[k]")
				and not wcode.contains("float cap = "),
				"sinew holds a thin minimum on-screen thickness, overlapping wounds clear each other's shell, no brightness cap (issue 3019 run 9)")
			_check(wcode.contains("NORMAL_MAP = texture(hull_normal, puv).rgb;"),
				"a shard's top takes the hull's own normal map, not a flat untextured face (issue 3019 run 9)")
		# Run 9 (Neon look r8): cracks about halfway back toward run 7's contrast; the skin round a pod curving off stays.
		_check(code.contains("fx_surface_tone *= 1.0 - 0.72 * fx_crack;") and code.contains("band * 0.62 + core * 0.30")
			and code.contains("h < -R * 0.3 && plane2 > (R * 0.7) * (R * 0.7)")
			and code.contains("fx_ax < 0.2 && fx_ax > -0.2 && dot(normalize(fx_hull_n), normalize(plane_d)) > 0.75")
			and code.contains("&& edge > -R * 0.12 && edge < -R * 0.035;") and not code.contains("abs(dot(NORMAL, VIEW)) < 0.25")
			and code.contains("if (fx_kept > 0.0) {")
			and code.contains("if (edge < -R * 0.035 && !fx_keep_skin) { discard; }")
			and code.contains("clamp(length(fx_tilt) / 0.08, 0.0, 1.0)"),
			"cracks read at native size as shaded bevels, and skin falling away at the mouth's edge is not cut (issue 3019 run 9)")
	for x in [-7.5, -4.5, 4.5, 7.5]:
		_wound_at(target, look, fx.now + 0.01, x, 0.0)
	await _advance(0.2, look)
	# Run 6: no two heavy wounds alike (Ryan Dec 6). Every live bowl differs in size, depth or curl from the others.
	var seen := {}
	var live := 0
	for node in fx.get_children():
		if not node is MeshInstance3D or node.get_meta("rupture_part", "") != "heavy_wound" or node.is_queued_for_deletion():
			continue
		live += 1
		var wm := (node as MeshInstance3D).material_override as ShaderMaterial
		var key := "%.3f %.3f %.3f" % [float((wm.get_shader_parameter("mouth_shape") as Vector4).x),
			float(wm.get_shader_parameter("bowl_depth")), float(wm.get_shader_parameter("lip_curl"))]
		seen[key] = true
	_check(live >= 3 and seen.size() == live,
		"each heavy wound gets its own size, depth and lip curl (issue 3019 run 6)")
	var v1 := SCORCH.wound_variant(Vector3(1.0, 0.2, 0.5), 3)
	_check(v1.hash() == SCORCH.wound_variant(Vector3(1.0, 0.2, 0.5), 3).hash()
		and v1.hash() != SCORCH.wound_variant(Vector3(1.0, 0.2, 0.5), 4).hash()
		and v1.hash() != SCORCH.wound_variant(Vector3(-2.0, 0.4, 0.5), 3).hash(),
		"a wound's variation is seeded by its hit id and place, so a replay matches (issue 3019 run 6)")
	_check(RUPTURE.skin_mouths(target).size() == RUPTURE.MAX_HULL_POCKETS, "evicted pockets close their skin cut")
	# Run 9 (Neon look r8: two of B21_11's three heavy hits on one pod): heavy hits keep clear of earlier ones.
	var aims := PackedVector3Array()
	var from := Vector3(0.0, 2.0, 40.0)
	for k in 3:
		var hp: Dictionary = target.hull.sampled_hit(from, -1, 1, Vector3.ZERO, Vector3.INF, true, false, aims)
		aims.append(hp["p"])
	var spread := INF
	for a in 3:
		for b in range(a + 1, 3):
			spread = minf(spread, aims[a].distance_to(aims[b]))
	_check(spread > float(target.hull.L) * 0.08,
		"three heavy hits on one side land apart, never twice on one spot (%.2f of L %.2f, issue 3019 run 9)" % [spread, float(target.hull.L)])
	# Run 9 (Neon look r8: B16_23 wound 1 climbed the dorsal rib): on a plate with a raised rib over half the mouth, the
	# mouth's lobes turn off the rib (or the mouth shrinks a little); it never gets bigger.
	var ribbed := _RibHull.new()
	var m9 := Vector4(1.0, 0.4, 1.58, 3.02)
	var bad0: float = SCORCH._mouth_misfit(ribbed, Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.BACK, m9, 1.0 / RUPTURE.MOUTH_SHARE)
	var fit: Array = SCORCH._lie_on_plate(ribbed, Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.BACK, m9, 1.0 / RUPTURE.MOUTH_SHARE)
	var m_fit := m9
	m_fit.x = float(fit[2])
	var bad1: float = SCORCH._mouth_misfit(ribbed, Vector3.ZERO, fit[0], fit[1], Vector3.BACK, m_fit, 1.0 / RUPTURE.MOUTH_SHARE)
	_check(bad1 < bad0 and float(fit[2]) <= 1.0 and float(fit[2]) >= 0.79,
		"a heavy wound's mouth turns or shrinks off a raised rib, never grows (%.2f to %.2f, issue 3019 run 9)" % [bad0, bad1])
	await _close()
	# Run 6 (Artoo on PR 3045): two hits on one spot are different wounds: the second replaces the first with its own
	# detail and crack seed, and the bowl and the skin cut still share one mouth.
	_mode("all")
	_ship("T", "chorus", "Cruiser", Vector3.ZERO, false, StandardMaterial3D.new())
	target = fx.ship("T")
	var firsts := []
	for k in 2:
		_wound_at(target, look, fx.now + 0.01, 0.0, 0.0)
		await _advance(0.1, look)
		var spec: Array = RUPTURE.skin_mouths(target)[0] if RUPTURE.skin_mouths(target).size() == 1 else []
		var bowl: MeshInstance3D = null
		for node in fx.get_children():
			if node is MeshInstance3D and node.get_meta("rupture_part", "") == "heavy_wound" and not node.is_queued_for_deletion():
				bowl = node
		var mouth: Vector4 = bowl.material_override.get_shader_parameter("mouth_shape") if bowl != null else Vector4.ZERO
		firsts.append([mouth, spec])
	var same_spot_ok: bool = (firsts[0][1] as Array).size() >= 4 and (firsts[1][1] as Array).size() >= 4 \
		and not is_equal_approx((firsts[0][0] as Vector4).y, (firsts[1][0] as Vector4).y) \
		and is_equal_approx(((firsts[1][1] as Array)[3] as Vector4).y, (firsts[1][0] as Vector4).y)
	_check(same_spot_ok, "two hits on one spot get different detail and cracks, the bowl and skin cut in step (issue 3019 run 6)")
	await _close()
	# Run 8 (Neon look r7: two heavy wounds on B21_11's pod made a flat slab cut by slits): overlapping wounds are one
	# cavity. The younger wound's rim and shell give way inside the older mouth; the older clears its shell inside the younger.
	_mode("all")
	_ship("T", "chorus", "Cruiser", Vector3.ZERO, false, StandardMaterial3D.new())
	target = fx.ship("T")
	_wound_at(target, look, fx.now + 0.01, 0.0, 0.0)
	await _advance(0.1, look)
	var first := _live_wounds()
	var r0: float = (first[0].material_override.get_shader_parameter("mouth_shape") as Vector4).x if first.size() == 1 else 0.0
	_wound_at(target, look, fx.now + 0.01, r0 * 1.6, 0.0)
	await _advance(0.1, look)
	var both := _live_wounds()
	var merged := false
	if both.size() == 2:
		var clips = (both[0].material_override as ShaderMaterial).get_shader_parameter("clip_mouths")
		var dropped := 0
		var cols: PackedColorArray = both[1].mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		for c in cols:
			if c.r < 0.48:
				dropped += 1
		merged = clips is PackedVector4Array and (clips as PackedVector4Array).size() == 2 and (clips as PackedVector4Array)[0].w > 0.0 \
			and dropped > 200
	if not merged:
		print("overlap debug: wounds=", both.size(), " r0=", r0, " meta=", target.get_meta("rupture_wounds", []).size())
		if both.size() == 2:
			print("  clips=", (both[0].material_override as ShaderMaterial).get_shader_parameter("clip_mouths"), " / ", (both[1].material_override as ShaderMaterial).get_shader_parameter("clip_mouths"))
	_check(merged, "two overlapping heavy wounds clear each other's shell and rim into one cavity (issue 3019 run 8)")
	await _close()
	# Safe mode cannot open the skin (Artoo on PR 3023): it keeps the visible surface lip, not a hidden floor.
	_mode("all")
	fx.compat = true
	_ship("T", "chorus", "Cruiser", Vector3.ZERO, false, StandardMaterial3D.new())
	target = fx.ship("T")
	_wound_at(target, look, fx.now + 0.01, 0.0, 0.0)
	await _advance(0.1, look)
	_check(fx.find_child("Rupture_heavy_wound", false, false) == null and fx.find_child("Rupture_wound_lip", false, false) != null,
		"safe mode keeps the surface lip for a heavy hit")
	await _close()


# Issue 3019 run 7 (Neon look r6): the wound is real geometry. Checked on the fitted mesh against the stand-in hull:
# 1. nothing of the bowl outside the broken outline stands over the skin (the tucked rim poked through on B16_23);
# 2. the shell's broken edge stands on the outline the skin is cut on and shows the plate's thickness below it;
# 3. inside, the layers are steps: the muscle and the membrane each sit lower than the layer above;
# 4. sinew sags, tapers and bows (run 6's read as straight rods); 5. cracks stop at a step in the hull.
func _check_wound_geometry(target, wound: MeshInstance3D, spec: Array) -> void:
	var WM := RUPTURE.WOUND
	var mat := wound.material_override as ShaderMaterial
	var mouth: Vector4 = mat.get_shader_parameter("mouth_shape")
	var R := mouth.x
	var tears: Vector4 = spec[4] if spec.size() > 4 else Vector4.ZERO
	var cells := tears.x
	_check(cells >= 13.0 and tears.y >= 4.0, "the skin cut carries the broken outline and its cracks (issue 3019 run 7)")
	var centre := Vector3((spec[0] as Vector4).x, (spec[0] as Vector4).y, (spec[0] as Vector4).z)
	var n := Vector3((spec[1] as Vector4).x, (spec[1] as Vector4).y, (spec[1] as Vector4).z)
	var x := Vector3((spec[2] as Vector4).x, (spec[2] as Vector4).y, (spec[2] as Vector4).z)
	var y := n.cross(x)
	var skin_at := func(v: Vector3) -> float:
		var at := centre + x * v.x + y * v.y
		var hit: Dictionary = target.hull.ray(at + n * R * 3.0, -n)
		return n.dot((hit.p as Vector3) - at) if not hit.is_empty() else -INF
	var bowl: Array = wound.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = bowl[Mesh.ARRAY_VERTEX]
	var cols: PackedColorArray = bowl[Mesh.ARRAY_COLOR]
	var custom: PackedFloat32Array = bowl[Mesh.ARRAY_CUSTOM0]
	var over := 0
	var outside := 0
	var depth_of := {"fibre": [], "muscle": [], "membrane": []}
	for i in verts.size():
		var v := verts[i]
		var q := Vector2(v.x, v.y)
		var under: float = float(skin_at.call(v)) - v.z
		if cols[i].r >= 0.48 and WM.outline_edge(mouth, q, cells) > 0.0:
			outside += 1
			if under < 0.0:
				over += 1
		for k in 3:
			if custom[i * 4 + k] > 0.99:
				depth_of[["fibre", "muscle", "membrane"][k]].append(under / R)
	# Run 8: the broken outline only bites into run 5's curve, never out past it (r7's chord corners grew the footprint).
	var grown := 0
	for j in 720:
		var ang := -PI + float(j) / 720.0 * TAU
		if WM.outline_r(mouth, ang, cells) > R * (WM.mouth_f(mouth, ang) - 0.035) + 1e-6:
			grown += 1
	_check(grown == 0, "the broken outline keeps run 5's curved mouth and never grows past it (issue 3019 run 8)")
	_check(outside > 100 and over == 0, "the bowl's tucked skirt stays under the intact skin (%d of %d over, issue 3019 run 7)" % [over, outside])
	var med := func(a: Array) -> float:
		if a.is_empty(): return -1.0
		a.sort()
		return float(a[a.size() / 2])
	var df: float = med.call(depth_of.fibre)
	var dm: float = med.call(depth_of.muscle)
	var db: float = med.call(depth_of.membrane)
	_check(df > 0.06 and dm > df + 0.05 and db > dm + 0.08,
		"inside, the fibre, muscle and membrane layers step down in turn (%.2f %.2f %.2f R, issue 3019 run 7)" % [df, dm, db])
	var shell: Array = wound.mesh.surface_get_arrays(1)
	var sv: PackedVector3Array = shell[Mesh.ARRAY_VERTEX]
	var sc: PackedColorArray = shell[Mesh.ARRAY_COLOR]
	var on_edge := 0
	var deepest := 0.0
	var shard_tops := 0
	for i in sv.size():
		if absf(sc[i].g - WM.KIND_SHARD) < 0.01:
			shard_tops += 1
		if absf(sc[i].g - WM.KIND_SECTION) > 0.01:
			continue
		var e := WM.outline_edge(mouth, Vector2(sv[i].x, sv[i].y), cells)
		if sc[i].b == 0.0 and absf(e) < R * 0.002:
			on_edge += 1
		if absf(e) < R * 0.08:
			deepest = maxf(deepest, (float(skin_at.call(sv[i])) - sv[i].z) / R)
	_check(on_edge >= int(cells) * 3 and deepest > 0.07,
		"the shell's broken edge stands on the skin's cut outline with the plate's thickness below (%d, %.2f R, issue 3019 run 7)" % [on_edge, deepest])
	_check(shard_tops >= 10, "a few shell shards are pried up or sunk at the lip (issue 3019 run 7)")
	# Run 9 (Neon look r8: a shard floated free below B16_23 wound 3): every shard point stands over skin, near it.
	var loose := 0
	for i in sv.size():
		if absf(sc[i].g - WM.KIND_SHARD) > 0.01:
			continue
		var gap: float = float(skin_at.call(sv[i])) - sv[i].z
		if is_inf(gap) or absf(gap) > R * 0.25:
			loose += 1
	_check(loose == 0, "every shard sits on the skin, none floats off the hull (%d loose, issue 3019 run 9)" % loose)
	var sinew: Array = wound.mesh.surface_get_arrays(2)
	var tv: PackedVector3Array = sinew[Mesh.ARRAY_VERTEX]
	var tc: PackedFloat32Array = sinew[Mesh.ARRAY_CUSTOM0]
	var ring_w := []
	for i in range(0, mini(tv.size(), 21 * 8), 8):
		var c := Vector3.ZERO
		for j in 8:
			c += tv[i + j]
		c /= 8.0
		ring_w.append([c, tv[i].distance_to(c)])
	var sag_ok := false
	var taper_ok := false
	if ring_w.size() == 21:
		var a: Vector3 = ring_w[0][0]
		var b: Vector3 = ring_w[20][0]
		var m: Vector3 = ring_w[10][0]
		var chord := (a + b) * 0.5
		sag_ok = (chord.z - m.z) > R * 0.05 and Vector2(m.x - chord.x, m.y - chord.y).length() > R * 0.02
		taper_ok = float(ring_w[1][1]) > 1.4 * float(ring_w[10][1]) or float(ring_w[19][1]) < 0.5 * float(ring_w[1][1])
	var widest := 0.0
	for i in range(0, tv.size(), 8):
		var c := Vector3.ZERO
		for j in 8:
			c += tv[i + j]
		widest = maxf(widest, tv[i].distance_to(c / 8.0))
	# Run 9 (Neon look r8: strands 6-12 px thick at cam 26 hid the inside): thin strands, flares included.
	_check(widest < R * 0.035, "torn sinew is thin wet strands, not sticks (%.3f R, issue 3019 run 9)" % (widest / R))
	_check(sag_ok and taper_ok and tc.size() == tv.size() * 4,
		"torn sinew sags, bows and tapers from flared roots, never a straight rod (issue 3019 run 7)")
	# Cracks: packed stops round trip, and a march stops at a step in the hull.
	var packed := WM.pack_cracks([60, 0, 17, 120, 33, 1], [3, 0, 1, 2, 0, 1])
	var trip := true
	for k in 6:
		trip = trip and WM.unpack_crack(packed, k) == Vector2i([60, 0, 17, 120, 33, 1][k], [3, 0, 1, 2, 0, 1][k])
	var stepped := func(q: Vector2) -> Dictionary:
		return {"h": 0.0 if q.x < 0.8 else 0.3, "n": Vector3.BACK}
	var walk: Dictionary = WM._march([Vector2.ZERO, Vector2(2.0, 0.0)], [0.0], [2.0], 1.0, stepped)
	_check(trip and float(walk.stop) < 0.8 and float(walk.stop) > 0.6,
		"crack stops pack and unpack, and a crack stops at a step in the hull (issue 3019 run 7)")


func _check_pocket_weight() -> void:
	_mode("all")
	_ship("T", "chorus", "Cruiser", Vector3.ZERO)
	var target = fx.ship("T")
	var look := DEATH.rupture_palette(target)
	var at := {"lp": Vector3(0, 0, 3), "ln": Vector3.BACK, "p": Vector3(0, 0, 3), "n": Vector3.BACK}
	var widths := PackedFloat32Array()
	for hit: Array in [[WW.Severity.SOLID, "bioplasma"], [WW.Severity.HEAVY, "bioplasma"],
			[WW.Severity.HEAVY, "torp"]]:
		WEAP._rupture_hit(fx, target, at, fx.now + 0.01, Vector3.FORWARD, 1.0, "spine", look, hit[0],
			WW.hit(WW.fire(hit[1]), hit[0]))
		await _advance(0.06, look)
		var wound := fx.find_child("Rupture_wound_lip", false, false) as MeshInstance3D
		if hit[0] == WW.Severity.HEAVY:
			var pockets: Array = target.get_meta("rupture_pockets", [])
			_check(pockets.size() == 1, "a repeated strike replaces its old pocket")
			wound = (pockets[0][0] as WeakRef).get_ref() as MeshInstance3D if not pockets.is_empty() else null
		widths.append(wound.mesh.get_aabb().size.x if wound != null else 0.0)
	_check(widths[0] > 0.0 and widths[1] > 1.3 * widths[0] and widths[2] > widths[1],
		"the same hull shows a larger heavy wound and the heavier weapon has the larger pocket (%s)" % str(widths))
	await _close()


func _check_pocket_budget() -> void:
	_mode("all")
	_ship("T", "chorus", "Cruiser", Vector3.ZERO)
	_ship("B", "chorus", "Cruiser", Vector3.RIGHT * 40.0)
	var target = fx.ship("T")
	var other = fx.ship("B")
	var look := DEATH.rupture_palette(target)
	var uploads: Array[MeshInstance3D] = []
	var evicted_before_upload: Array[bool] = []
	fx.child_entered_tree.connect(func(node: Node) -> void:
		if node.get_meta("rupture_part", "") == "heavy_wound":
			evicted_before_upload.append(not uploads.is_empty() and uploads[0].is_queued_for_deletion())
			uploads.append(node))
	var at: float = fx.now + 0.01
	for x in [-7.5, -4.5, -1.5, 1.5, 4.5, 7.5, 7.6]:
		_wound_at(target, look, at, x, 0.0)
	_wound_at(other, look, at, 0.0, 40.0)
	fx.step(1.0 / 60.0)
	_check(uploads.size() == 2, "a burst fits at most one new wound per hull in the contact step")
	var slots: Array = target.get_meta("rupture_pockets", [])
	_check(slots.size() == RUPTURE.MAX_HULL_POCKETS, "pending fits already count toward the four-pocket cap")
	if uploads.size() == 2:
		_check(is_equal_approx(uploads[0].global_position.x, -1.5) and is_equal_approx(uploads[1].global_position.x, 40.0),
			"the cap discards the oldest contacts before any grid is fitted, on each hull independently")
	for i in 3:
		fx.step(1.0 / 60.0)
		_check(uploads.size() == i + 3, "each following step uploads just one remaining wound")
	if uploads.size() == 5:
		for i in 3:
			_check(is_equal_approx(uploads[i + 2].global_position.x, [1.5, 4.5, 7.6][i]),
				"only surviving contacts are fitted, including the newest overlapping strike")
		_wound_at(target, look, fx.now + 0.01, -7.5, 0.0)
		fx.step(1.0 / 60.0)
		_check(uploads.size() == 6 and evicted_before_upload[5], "a full hull evicts its oldest fitted pocket before uploading another")
	_check(not fx.dstate.has("rupture_pocket_queue"), "the fit queue drains when no hull is waiting")
	await _close()


func _live_wounds() -> Array:
	var out := []
	for node in fx.get_children():
		if node is MeshInstance3D and node.get_meta("rupture_part", "") == "heavy_wound" and not node.is_queued_for_deletion():
			out.append(node)
	return out


func _wound_at(target, look: Dictionary, at: float, x: float, world_x: float) -> void:
	var contact := Vector3(x, 0.0, 3.0)
	var tg := {"lp": contact, "ln": Vector3.BACK, "p": contact + Vector3.RIGHT * world_x, "n": Vector3.BACK}
	WEAP._rupture_hit(fx, target, tg, at, Vector3.FORWARD, 1.0, "spine", look, WW.Severity.HEAVY, 20.0)


func _check_heavy_cut_guard() -> void:
	_mode("all")
	_ship("T", "chorus", "Cruiser", Vector3.ZERO)
	var target = fx.ship("T")
	target.hull.authored = true
	var shot := {"shield": 0, "hull": 29, "crit": true, "section": "mid"}
	var look := DEATH.rupture_palette(target)
	fx.standalone_hit("T", shot, Vector3.BACK * 25.0, false)
	await _advance(0.24, look)
	_check(saw.has("heavy_wound") and BREACH.open_mouths(target).is_empty() and target._marks.is_empty(),
		"healthy hull renders the contact wound without a through-hole or a broad weapon mark")
	var wound := fx.find_child("Rupture_heavy_wound", false, false) as MeshInstance3D
	if wound != null:
		await _advance(1.25, look)
		_check(is_instance_valid(wound) and not wound.is_queued_for_deletion()
			and not is_instance_valid(fx.find_child("Rupture_ichor", false, false)), "wet pocket stays after the spill settles")
	if is_instance_valid(wound):
		var original: Transform3D = target.root.global_transform
		var relative: Transform3D = DEATH.rupture_pose(target).affine_inverse() * wound.global_transform
		target.root.global_transform = Transform3D(Basis(Vector3.UP, 0.7), Vector3(3.0, 1.0, 4.0)) * original
		RUPTURE.update(fx)
		_check(wound.global_transform.is_equal_approx(DEATH.rupture_pose(target) * relative),
			"wound follows both translation and rotation from its play-time contact")
		target.root.global_transform = original
	target.section_fraction = [0.65, 0.65, 0.65]
	fx.standalone_hit("T", shot, Vector3.BACK * 25.0, false)
	await _advance(0.24, look)
	var mouths := BREACH.open_mouths(target)
	var contact: Dictionary = target.get_meta("rupture_contact", {})
	_check(mouths.size() == 1 and not contact.is_empty() and mouths[0].c.distance_to(contact.p) < mouths[0].R,
		"eligible heavy contact uses the checked hull cutout at the same strike")
	_check(target._marks.size() == 1 and target._marks[0].look == "v2hole",
		"eligible heavy contact only adds its localized cutout")
	_check(BREACH.inside_lights(fx, target, world, target._marks, Color.WHITE) == 0,
		"layered Chorus cutouts use scene light only")
	fx.remove_ship("T")
	await _advance(0.04, look)
	_check(fx.find_child("Rupture_heavy_wound", false, false) == null
		and fx.dstate.get("rupture_hull_links", []).is_empty(), "removing the hull releases the persistent pocket")
	await _close()


func _check_interior_palette(style: Dictionary) -> void:
	# An authored pale rib can otherwise keep its baked colour through both the wound and the wreck.
	var source := StandardMaterial3D.new()
	source.albedo_color = Color(0.9, 0.83, 0.7)
	source.set_meta("interior_role", "bone")
	for mode in ["all", "sparks", "off"]:
		OS.set_environment("VS_LAYER_SPLIT", "all,scorch" if mode == "all" else mode)   # issue 3123: "all" leaves scorch out
		LAYERS.reset()
		var wv := BREACH.wound_of("chorus")
		for wreck in [0.0, 1.0]:
			var mat := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, wv, 18.0, wreck)
			for key in ["chitin", "tissue", "tissue_edge"]:
				var rgb: Array = style[key]
				var expected := Vector3(rgb[0], rgb[1], rgb[2]) if mode == "all" else Vector3.ZERO
				var tint: Vector3 = mat.get_shader_parameter("v2_rupture_" + key)
				_check(tint.is_equal_approx(expected), "%s authored interior uses the right %s switch (wreck=%s)" % [mode, key, wreck])


func _check_wreck_dressing() -> void:
	_mode("all")
	_ship("T", "chorus", "Cruiser", Vector3.ZERO)
	var look := DEATH.rupture_palette(fx.ship("T"))
	var mesh := ArrayMesh.new()
	var surfs := []
	var cached_ichor := []
	var zones := ["organ", "septum", "gland", "vein", "bone"]
	for zone in zones:
		var paint := StandardMaterial3D.new()
		paint.resource_name = "chorus_inside_" + zone
		paint.set_meta("interior_role", zone if zone in ["gland", "bone"] else "organ")
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
		surfs.append({"interior": true, "mat": paint})
		var cached := fx.wreck_interior(paint, "chorus", 18.0) as ShaderMaterial
		cached_ichor.append(cached.get_shader_parameter("v2_rupture_ichor"))
	var pc := {"surfs": surfs, "faction": "chorus", "L": 18.0, "split_at": Vector3.RIGHT, "split_axis": Vector3.RIGHT}
	var plane := DEATH._rupture_depth_plane(pc, Vector3.RIGHT * 6.0, PackedVector3Array(), 0, Vector3.ZERO, 18.0)
	var other := DEATH._rupture_depth_plane(pc, Vector3.LEFT * 6.0, PackedVector3Array(), 1, Vector3.ZERO, 18.0)
	_check(is_zero_approx(plane.dot(Vector4(1, 0, 0, 1))) and plane.dot(Vector4(4, 0, 0, 1)) > 0.8
		and other.dot(Vector4(-2, 0, 0, 1)) > 0.8, "wreck depth starts at the seam and points into both pieces")
	var other_mesh := mesh.duplicate() as ArrayMesh
	var next_death := mesh.duplicate() as ArrayMesh
	var finishes := {}
	DEATH._restamp_interiors(fx, mesh, pc, look, finishes)
	DEATH._restamp_interiors(fx, other_mesh, pc, look, finishes)
	DEATH._restamp_interiors(fx, next_death, pc, look.merged({"ichor": Color(0.069, 0.068, 0.029)}, true), {})
	_check(finishes.size() == zones.size(), "one death creates exactly one finish per distinct source")
	for i in zones.size():
		var mat := mesh.surface_get_material(i) as ShaderMaterial
		var source: Material = surfs[i].mat
		var cached := fx.wreck_interior(source, "chorus", 18.0) as ShaderMaterial
		var expected := i if i < 4 else 0
		_check(mat != null and mat != cached and mat == other_mesh.surface_get_material(i)
			and mat != next_death.surface_get_material(i) and cached.get_shader_parameter("v2_rupture_ichor") == cached_ichor[i],
			zones[i] + " shares one copy across this death without repainting the source or another victim")
		_check(mat != null and mat.get_shader_parameter("rupture_structure") == expected
			and mat.get_shader_parameter("role") == (1 if i == 4 else 4)
			and mat.shader.code.contains("instance uniform vec4 rupture_depth_plane")
			and (mat.get_shader_parameter("v2_rupture_ichor") as Vector3).is_equal_approx(_rgb(look.ichor)),
			zones[i] + " keeps its authored material family and the wreck palette")
	await _close()


# Issue 3019 run 9: a flat plate (z = 0, normal +z) with a raised rib over it for y > 0.45 (0.5 high, its top flat).
class _RibHull:
	func ray(from: Vector3, dir: Vector3) -> Dictionary:
		if dir.z >= 0.0:
			return {}
		var top := 0.5 if from.y > 0.45 else 0.0
		var t := (top - from.z) / dir.z
		return {"p": from + dir * t, "n": Vector3.BACK}


# Issue 3019 run 9 (Artoo on PR 3045): heavy-hit spacing is the Chorus rupture path only. Through the live aim route
# (fx_weapons _target), three crits on a non-Chorus control land exactly where three plain hits land on a fresh twin, and
# keep no history; on a Chorus hull the crits keep their history and spread.
func _check_heavy_aim_scope() -> void:
	var lands := {}
	for faction in ["voidsworn", "chorus"]:
		for crit in [false, true]:
			_mode("all")
			_ship("T", faction, "Cruiser", Vector3.ZERO, false, StandardMaterial3D.new())
			var tg = fx.ship("T")
			var to_c: Vector3 = tg.xf().origin
			var from := to_c + Vector3(2.0, 3.0, 40.0)
			var pts := []
			for k in 3:
				var hd := {"shield": 0, "hull": 9, "section": "mid", "crit": crit}
				var hit: Dictionary = WEAP._target(fx, tg, to_c, from, true, hd, 1, 1.0)
				pts.append(hit.get("lp", Vector3.INF))
			lands["%s %s" % [faction, crit]] = [pts, tg.has_meta("heavy_aims")]
			await _close()
	var plain: Array = lands["voidsworn false"]
	var heavy: Array = lands["voidsworn true"]
	_check(plain[0] == heavy[0] and not bool(heavy[1]) and bool(lands["chorus true"][1]),
		"heavy-hit spacing only on the Chorus rupture path; a non-Chorus control's crits land unchanged (issue 3019 run 9)")
