extends SceneTree
# Issue 3303 run 1 (RULEBOOK 6.9a, R492): verify that with VS_LAYER_SPLIT unset AND =all,
# no CORE_BODY procedural billboard and no untextured SPRITE kind 0 or kind 24 pop draws on
# any hit or death (Meridian, Hullbreaker, Eclipse, Glasswright, Sunward, wing death, station fall).

const PICS := preload("res://tools/ci/fx_pictures.gd")
const FX := preload("res://fx/fx.gd")
const CORE := preload("res://fx/layers/core.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "authored_cores_3303_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		failures += 1
		push_error(msg)


func _ship(world: Node3D, fx: FX, id: String, faction: String, cls := "Cruiser", at := Vector3.ZERO):
	var holder := Node3D.new()
	holder.position = at
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(3.0, 1.0, 2.0) if cls == "Squadron" else Vector3(20.0, 4.0, 6.0)
	box.subdivide_width = 5 if cls == "Squadron" else 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "squadron": cls == "Squadron", "meshes": [mi]})
	return fx.ship(id)


func _verify_core_node(mi: MeshInstance3D, label: String, expected_substr := "") -> void:
	_check(mi != null, label + ": core node spawned")
	if mi == null: return
	var mat := mi.material_override as ShaderMaterial
	_check(mat != null and CORE.is_core_mat(mat), label + ": uses authored CORE_FLIPBOOK shader")
	if mat == null: return
	var atlas := mat.get_shader_parameter("atlas") as Texture2D
	var motion := mat.get_shader_parameter("motion") as Texture2D
	var thick := mat.get_shader_parameter("thickness") as Texture2D
	_check(atlas != null and motion != null and thick != null,
		label + ": binds authored atlas, motion and thickness textures")
	if atlas != null:
		var path := atlas.resource_path
		_check(path.begins_with("res://fx/atlases/") and path.ends_with(".png"),
			label + ": atlas is authored PNG (" + path + ")")
		if not expected_substr.is_empty():
			_check(path.contains(expected_substr),
				"%s: atlas path %s contains %s" % [label, path, expected_substr])


func _advance(fx: FX, seconds: float) -> void:
	var target: float = fx.now + seconds
	while fx.now < target:
		fx.step(1.0 / 30.0)
		await process_frame


func _live_core(fx: FX) -> MeshInstance3D:
	var best: MeshInstance3D = null
	var best_born := -INF
	for child in PICS.all(fx):
		if not (child is MeshInstance3D): continue
		if str(child.get_meta("fx_picture_kind", "")) != "core": continue
		if not child.get_meta("pic_live", false): continue
		var m := child.material_override as ShaderMaterial
		var b := float(m.get_shader_parameter("born")) if m != null else 0.0
		if b >= best_born:
			best_born = b
			best = child
	return best


func _live_pop(fx: FX) -> MeshInstance3D:
	for child in PICS.all(fx):
		if child is MeshInstance3D and str(child.get_meta("pic_key", "")) == "wgas|lw_muzzle_pop":
			return child
	return null


func _run_mode(split_val: String) -> void:
	var tag := "split=" + ("unset" if split_val.is_empty() else split_val)
	OS.set_environment("VS_LAYER_SPLIT", split_val)
	LAYERS.reset()
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 120, 120)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.spr_kinds = {}

	# 1. Staged hits and contact pops across factions (hull + shield + crit).
	var att = _ship(world, fx, "att", "sunward", "Cruiser", Vector3(-60, 0, 0))
	var expected_hit := {
		"sunward": "death_sunward_core",
		"meridian": "death_meridian_arc_blast",
		"hullbreakers": "death_hullbreaker_core",
		"eclipse": "death_eclipse_void",
		"glasswrights": "death_glasswright_shatter",
	}
	for fac in expected_hit:
		var tgt = _ship(world, fx, "hit_" + fac, fac, "Cruiser", Vector3(0, 0, 0))
		WEAP._impact_at(fx, "macro", 3, tgt, {"p": Vector3.ZERO, "n": Vector3.UP, "gk": 1.0, "tk": 1.0},
			fx.now, tgt.fac.damage_glow, Vector3.DOWN, {"hull": 25.0, "crit": true}, 1.0, 0.0, false, LAYERS.mod("impact"))
		WEAP._impact_at(fx, "torp", 3, tgt, {"p": Vector3(0, 1, 0), "n": Vector3.UP, "local": Vector3(0, 1, 0), "shield": true, "gk": 1.0, "tk": 1.0},
			fx.now, tgt.fac.damage_glow, Vector3.DOWN, {"shield": 25.0, "hull": 0.0}, 1.0, 0.0, false, LAYERS.mod("impact"))
		fx.step(0.03)
		await process_frame
		if fac != "glasswrights":
			var hit_card := _live_core(fx)
			_verify_core_node(hit_card, "%s hit %s" % [tag, fac], expected_hit[fac])
			var hm := hit_card.material_override as ShaderMaterial if hit_card != null else null
			_check(hm != null and bool(hm.get_shader_parameter("baked_palette"))
				and bool(hm.get_shader_parameter("use_normal_map")) == bool(DEATH_VFX.spec(expected_hit[fac])["has_normal"]),
				"%s hit %s binds Stage 2 %s in baked_palette mode, with its own normal map or none" % [tag, fac, expected_hit[fac]])
		else:
			CORE.hit_body(fx, tgt, Vector3.ZERO, Vector3.UP, fx.now, 0.4, 80.0, false, 3.8, tgt.fac.damage_glow, false)
			_verify_core_node(_live_core(fx), "%s hit_body %s" % [tag, fac], expected_hit[fac])
		var pop := _live_pop(fx)
		_check(pop != null, "%s %s contact pop uses authored lw_muzzle_pop" % [tag, fac])
		await _advance(fx, 0.9)

	# 2. Stage 2 RTX 5080 death cores across factions, wing death, and station fall.
	var death_cases := [
		["meridian", "cruiser", "death_meridian_arc_blast"],
		["hullbreakers", "cruiser", "death_hullbreaker_core"],
		["eclipse", "cruiser", "death_eclipse_void"],
		["glasswrights", "cruiser", "death_glasswright_shatter"],
		["sunward", "wing", "death_sunward_core"],
	]
	for row in death_cases:
		var fac: String = row[0]
		var tier: String = row[1]
		var want: String = row[2]
		var cls := "Squadron" if tier == "wing" else "Cruiser"
		var s = _ship(world, fx, "die_%s_%s" % [fac, tier], fac, cls)
		CORE.death_body(fx, s, Vector3.ZERO, Vector3.UP, fx.now, tier, false, s.xf(), 1.0, 0.40)
		var card := _live_core(fx)
		_verify_core_node(card, "%s death %s/%s" % [tag, fac, tier], want)
		if card != null:
			var cm := card.material_override as ShaderMaterial
			_check(cm != null and bool(cm.get_shader_parameter("baked_palette"))
				and str(card.get_meta("death_vfx_asset", "")) == want,
				"%s death %s/%s binds Stage 2 %s in baked_palette mode" % [tag, fac, tier, want])
		await _advance(fx, 0.8)

	# 2b. Glasswright full death (DEATH_LIFE) draws Stage 2 death_glasswright_shatter with normal map.
	var glass_s = _ship(world, fx, "die_ithar_full", "glasswrights", "Cruiser")
	CORE.death_body(fx, glass_s, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, glass_s.xf(), 1.0, CORE.DEATH_LIFE)
	var gcard := _live_core(fx)
	_check(gcard != null, "%s Glasswright full death spawns Stage 2 death_glasswright_shatter" % tag)
	if gcard != null:
		var gm := gcard.material_override as ShaderMaterial
		var gnorm := gm.get_shader_parameter("normal_map") as Texture2D if gm != null else null
		_check(gm != null and bool(gm.get_shader_parameter("baked_palette"))
			and bool(gm.get_shader_parameter("use_normal_map")) and gnorm != null
			and is_equal_approx(float(gm.get_shader_parameter("mode")), CORE.GLASS)
			and str(gcard.get_meta("death_vfx_asset", "")) == "death_glasswright_shatter",
			"%s Glasswright full death binds Stage 2 death_glasswright_shatter with normal map" % tag)
	await _advance(fx, 0.8)

	# 3. Station fall uses Stage 2 death_hullbreaker_core (corsair) or death_sunward_core (others) in warm FLAME mode,
	#    while a non-station shipless capital blast keeps its faction Stage 2 death atlas.
	var non_station_caps := {
		"hullbreakers": "death_hullbreaker_core",
		"eclipse": "death_eclipse_void",
		"glasswrights": "death_glasswright_shatter",
		"meridian": "death_meridian_arc_blast",
	}
	for fac in non_station_caps:
		CORE.death_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "capital", false, null, 1.0, 0.40, fac)
		var cap_card := _live_core(fx)
		_verify_core_node(cap_card, "%s shipless non-station capital %s" % [tag, fac], non_station_caps[fac])
		_check(cap_card != null and str(cap_card.get_meta("death_vfx_role", "")) != "station_fall",
			"%s shipless non-station capital %s does not mark station_fall" % [tag, fac])
		await _advance(fx, 0.8)

	for st_fac in ["hullbreakers", "eclipse", "glasswrights"]:
		var station := MeshInstance3D.new()
		var sbox := BoxMesh.new()
		sbox.size = Vector3(30, 12, 30)
		var sgeo := ArrayMesh.new()
		sgeo.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sbox.get_mesh_arrays())
		sgeo.surface_set_material(0, StandardMaterial3D.new())
		station.mesh = sgeo
		world.add_child(station)
		fx.station_fall(station, st_fac)
		fx.step(0.05)
		await process_frame
		var want_st := "death_hullbreaker_core" if st_fac == "hullbreakers" else "death_sunward_core"
		var st_card := _live_core(fx)
		_verify_core_node(st_card, "%s station_fall %s" % [tag, st_fac], want_st)
		var st_mat := st_card.material_override as ShaderMaterial if st_card != null else null
		_check(st_card != null and str(st_card.get_meta("core_atlas_kind", "")) == want_st
			and str(st_card.get_meta("death_vfx_role", "")) == "station_fall"
			and st_mat != null and is_equal_approx(float(st_mat.get_shader_parameter("mode")), CORE.FLAME),
			"%s station_fall %s forces FLAME mode and selects Stage 2 %s" % [tag, st_fac, want_st])
		await _advance(fx, 1.2)
		station.queue_free()
		await process_frame

	# 4. Zero untextured SPRITE kind 0 or kind 24 emitted on any hit or death.
	var k0 := int(fx.spr_kinds.get(0, 0))
	var k24 := int(fx.spr_kinds.get(24, 0))
	_check(k0 == 0 and k24 == 0,
		"%s zero untextured SPRITE kind 0 (%d) and kind 24 (%d) on hits and deaths" % [tag, k0, k24])

	fx.release()
	world.queue_free()
	await process_frame


func _run() -> void:
	var core_script: Script = CORE
	_check(not core_script.get_script_constant_map().has("CORE_BODY"), "CORE_BODY procedural shader constant is retired")
	_check(not CORE.CORE_FLIPBOOK.contains("lum * 0.85") and not CORE.CORE_FLIPBOOK.contains("sqrt(baked_heat)"),
		"CORE_FLIPBOOK uses optical-depth/density-weighted heat without straight-alpha lum saturation or sqrt compression")
	var old := OS.get_environment("VS_LAYER_SPLIT")
	await _run_mode("")
	await _run_mode("all")
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	FX.clear_static()
	await process_frame
	print("AUTHORED_CORES_3303 " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures != 0 else 0)
