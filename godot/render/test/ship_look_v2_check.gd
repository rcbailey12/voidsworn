extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1777 (Ship Exteriors V2, RULEBOOK 3.14 law 6; the global cohesion standard's exterior gate, section 6.2 item 2):
#   1. Off (the default today): the hull material, the key light, the ambient and the rim light are exactly as before.
#   2. On: the space reflections and per-faction ao_light_affect are on (graduating #1679), key.shadow_normal_bias <= 0.5,
#      the ambient is lower but keeps a shadow floor (issue 3020; run 2 adds a cool specular floor for metal, eases SSAO
#      and blends the shadow cascades; run 3 floors the baked AO map, also on a damaged hull, and keeps every smoothstep
#      in the sky reflections with its edges in order; run 5 keeps a share of the sky floor in every direction), the rim
#      light's specular is tamed, and the hot accents gain glow.
#   3. On: all six faction micro-detail maps load (normal map plus grain), import with mipmaps (normal maps as normal
#      maps), tile with no seam, and every faction's hull material carries its own pair on object-space triplanar UVs.
#   4. On: a damaged hull keeps the layer (fx_hull.gd damage material), and the fitted grain size follows the hull scale.
#   godot --headless --path godot --script res://render/test/ship_look_v2_check.gd
# Prints SHIP LOOK V2 PASS or FAIL lines; exit 0 only on PASS.

const LOOK := preload("res://render/look.gd")
const HULL := preload("res://fx/fx_hull.gd")

var fails: Array = []


# Shader compile errors print, but never stop a headless run; this counts them (the V2 sky lobes once redefined the sky
# shader's own "band" uniform and broke every battle sky, flag on or off, with every headless check still green).
class _ShaderErrors extends Logger:
	var _lock := Mutex.new()
	var count := 0
	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_SHADER or (code + rationale).contains("Shader compilation failed"):
			_lock.lock()
			count += 1
			_lock.unlock()
var _shader_errors := _ShaderErrors.new()


func _init() -> void:
	GUARD.arm(self, "ship_look_v2_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	if not ok:
		fails.append(what)
		print("SHIP LOOK V2 FAIL: " + what)


func _lights() -> Array:
	var root := Node3D.new()
	get_root().add_child(root)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	root.add_child(key)
	root.add_child(fill)
	var env := Environment.new()
	LOOK.apply(env, key, fill, {"quality": "max"})
	return [root, env, key, fill]


func _hull(faction: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.emission_enabled = true
	m.emission_energy_multiplier = 4.0
	m.metallic = 0.5
	return LOOK.hull(m, faction, true) as StandardMaterial3D


# issue 3020 r3: a hull material with a baked AO map in red, through the hull pass
func _ao_hull() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.ao_enabled = true
	m.ao_texture = ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGB8))
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	return LOOK.hull(m, "meridian", true) as StandardMaterial3D


func _import_param(path: String, key: String) -> String:
	var f := FileAccess.open(path + ".import", FileAccess.READ)
	if f == null:
		return ""
	for line in f.get_as_text().split("\n"):
		if line.begins_with(key + "="):
			return line.substr(key.length() + 1).strip_edges()
	return ""


func _seam(img: Image) -> float:
	# the step across the wrap edge against the largest step between any two neighbouring columns inside the image (a
	# sparse map has big steps wherever a crack crosses, so only a step bigger than every inside one is a seam)
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	var steps := PackedFloat32Array()
	steps.resize(w)
	for y in range(0, h, 2):
		for x in w:
			var a := img.get_pixel(x, y)
			var b := img.get_pixel((x + 1) % w, y)
			steps[x] += absf(a.r - b.r) + absf(a.g - b.g)
	var inner := 0.0
	for x in w - 1:
		inner = maxf(inner, steps[x])
	return steps[w - 1] / maxf(inner, 0.0001)


func _compiles(code: String) -> bool:
	var before := _shader_errors.count
	var sh := Shader.new()
	sh.code = code
	sh.get_shader_uniform_list()
	return _shader_errors.count == before


func _run() -> void:
	OS.add_logger(_shader_errors)
	# 0. every shader V2 touches compiles (the battle sky, the dead-star panorama, the hull exterior and its alpha twin)
	var SKY = load("res://world/world_sky.gd")
	check(_compiles(SKY.SKY), "the battle sky shader compiles")
	check(_compiles(SKY.PANORAMA_SKY), "the panorama sky shader compiles")
	check(_compiles(HULL.EXTERIOR), "the hull exterior shader compiles")
	check(_compiles(HULL.exterior_alpha_code()), "the see-through hull exterior shader compiles")
	# 1. off
	LOOK.v2_force = 0
	var off := _lights()
	check(is_equal_approx((off[2] as DirectionalLight3D).shadow_normal_bias, 2.0), "off: normal bias left at 2.0")
	check(is_equal_approx((off[1] as Environment).ambient_light_energy, 0.5), "off: ambient left at 0.5")
	check(is_equal_approx(float(LOOK.rim_of()["spec"]), 8.0), "off: rim spec left at 8")
	var m0 := _hull("sunward")
	check(not m0.detail_enabled and not m0.has_meta("look_detail"), "off: no detail layer")
	check(is_equal_approx(m0.emission_energy_multiplier, 4.0 * float(LOOK.READ["voidsworn"]["emit"])), "off: glow unchanged")
	check(LOOK.fleet_lighting_enabled() == (OS.get_environment("VS_FLEET_LIGHTING") != "0"), "off: fleet lighting follows its own option (on by default, R433)")
	check(LOOK.shade_spec_floor() == Vector3.ZERO and is_equal_approx((off[1] as Environment).ssao_intensity, 1.6)
		and not (off[2] as DirectionalLight3D).directional_shadow_blend_splits,
		"off: no specular shade floor, SSAO and shadow splits as before (issue 3020 r2)")
	var ao_off := _ao_hull()
	var p_off = RenderingServer.material_get_param(ao_off.get_rid(), "ao_texture_channel")   # null on the dummy renderer
	check((p_off == null or Vector4(p_off.x, p_off.y, p_off.z, p_off.w if p_off is Vector4 else p_off.d) == Vector4(1, 0, 0, 0)) and not ao_off.has_meta("look_ao_floor"),
		"off: the baked AO map reads as before (issue 3020 r3)")
	(off[0] as Node).queue_free()

	# 2. on: lights
	LOOK.v2_force = 1
	check(LOOK.fleet_lighting_enabled(), "on: the 1679 space reflections and ao light are on")
	var on := _lights()
	var key := on[2] as DirectionalLight3D
	check(key.shadow_normal_bias <= 0.5, "on: key.shadow_normal_bias <= 0.5 (is %.2f)" % key.shadow_normal_bias)
	var amb := (on[1] as Environment).ambient_light_energy
	var fill := on[3] as DirectionalLight3D
	# issue 3020: the shade floor (ambient plus the opposing fill) is a real floor, so broad shadow sides and turret wells
	# never crush to #000000, but stays far under the old flat look (35 percent of the key) so R545's contrast holds
	var floor_share := (amb + fill.light_energy) / key.light_energy
	check(floor_share >= 0.04 and floor_share <= 0.10 and fill.light_energy < 0.1 * key.light_energy,
		"on: shadow floor between 4 and 10 percent of the key, fill under a tenth of it (ambient %.3f, fill %.3f, key %.2f)"
		% [amb, fill.light_energy, key.light_energy])
	check(fill.basis.z.dot(key.basis.z) < -0.8, "on: the fill lights the key's shadow side")
	check(key.shadow_blur > 1.0, "on: the key's shadow edge is softened on broad hulls (blur %.2f)" % key.shadow_blur)
	# issue 3020 r2: shadowed metal gets a cool specular floor from the sky reflections (metal takes almost no diffuse
	# ambient), SSAO eases off the baked AO in deep recesses, and cascade edges blend
	var ssf := LOOK.shade_spec_floor()
	check(ssf.x > 0.0 and ssf.z > ssf.x and ssf.z < 0.3, "on: a cool, low specular shade floor (%s)" % str(ssf))
	var env_on := on[1] as Environment
	check(env_on.ssao_intensity < 1.6 and env_on.ssao_detail < 0.5,
		"on: SSAO eased in recesses (intensity %.2f, detail %.2f)" % [env_on.ssao_intensity, env_on.ssao_detail])
	check(key.directional_shadow_blend_splits, "on: the key's cascades blend at their edges")
	# issue 3020 r3: Godot scales ambient and sky reflections by the baked AO map at full strength, and O1_37's and the
	# Corsair's maps bake 0 in their deepest pockets (pure black under any floor). The hull pass folds a floor into the AO
	# channel mask (AO = floor + (1 - floor) x map, alpha 1 on the RGB maps), and a damaged hull keeps it.
	var aof := float(LOOK.v2_of("ao_floor"))
	check(aof >= 0.15 and aof <= 0.45, "on: the baked AO floor keeps recesses dark but off black (%.2f)" % aof)
	var ao_on := _ao_hull()
	var want := Vector4(1.0 - aof, 0, 0, aof)
	check(LOOK.ao_floor_mask(BaseMaterial3D.TEXTURE_CHANNEL_RED, aof) == want
		and is_equal_approx(float(ao_on.get_meta("look_ao_floor", 0.0)), aof), "on: the hull's AO mask folds in the floor")
	# the dummy renderer (headless) keeps no material params; a real renderer must hold the mask on the material
	var p_on = RenderingServer.material_get_param(ao_on.get_rid(), "ao_texture_channel")
	check(p_on == null or Vector4(p_on.x, p_on.y, p_on.z, p_on.w if p_on is Vector4 else p_on.d) == want, "on: the material holds the floored AO mask (%s)" % str(p_on))
	# issue 3020 r4: ShipView draws LOOK.fitted()'s copy, not the hull() result, and a duplicate() drops the RenderingServer
	# mask while it keeps the meta (the PC drew run 3 unfloored). The mask must sit on the fitted copy itself: the copy
	# carries its own instance id in "look_ao_floor_id" (the dummy renderer keeps no params) and, on a real renderer, the mask.
	var ao_fit := LOOK.fitted(ao_on, 2.0) as BaseMaterial3D
	var p_fit = RenderingServer.material_get_param(ao_fit.get_rid(), "ao_texture_channel")
	check(ao_fit != ao_on and ao_fit.detail_enabled and ao_fit.get_meta("look_ao_floor_id", 0) == ao_fit.get_instance_id()
		and (p_fit == null or Vector4(p_fit.x, p_fit.y, p_fit.z, p_fit.w if p_fit is Vector4 else p_fit.d) == want),
		"on: ShipView's fitted hull copy holds the AO floor itself (id %s, own %d, mask %s)"
		% [str(ao_fit.get_meta("look_ao_floor_id", 0)), ao_fit.get_instance_id(), str(p_fit)])
	var ao_dup := ao_on.duplicate() as BaseMaterial3D
	check(ao_dup.get_meta("look_ao_floor_id", 0) != ao_dup.get_instance_id(), "on: a bare duplicate() is caught as unfloored")
	var ao_cp: BaseMaterial3D = LOOK.hull_copy(ao_on)
	check(ao_cp.get_meta("look_ao_floor_id", 0) == ao_cp.get_instance_id(), "on: LOOK.hull_copy() keeps the AO floor")
	var ao_dmg := HULL.damage_material(ao_on, Transform3D.IDENTITY, {}, 10.0)
	check(ao_dmg.get_shader_parameter("hull_ao_channel") == want,
		"on: a damaged hull keeps the AO floor (%s)" % str(ao_dmg.get_shader_parameter("hull_ao_channel")))
	var sky_src: String = load("res://world/world_sky.gd").FLEET_REFLECTIONS
	var rx := RegEx.create_from_string("smoothstep\\(\\s*(-?[0-9.]+)\\s*,\\s*(-?[0-9.]+)\\s*,")
	var reversed := []
	for mt in rx.search_all(sky_src):
		if float(mt.get_string(1)) >= float(mt.get_string(2)):
			reversed.append(mt.get_string(0))
	check(reversed.is_empty(), "on: sky reflection smoothsteps have edges in order (SPIR-V undefined otherwise) %s" % str(reversed))
	# issue 3020 r5: the shade floor keeps a minimum share in every direction (straight up the V2 sun sits at +0.13, where the
	# sun-side gate was 0: shadowed upward metal reflected black), and only the cubemap pass draws it
	var rm := RegEx.create_from_string("uniform float fleet_shade_min = ([0-9.]+);")
	var mm := rm.search(sky_src)
	var shade_min := float(mm.get_string(1)) if mm != null else 0.0
	check(shade_min >= 0.35 and shade_min <= 0.5 and sky_src.contains("max(fr_away, fleet_shade_min)"),
		"on: the sky shade floor keeps 0.35 to 0.5 of itself in every direction, zenith included (%.2f)" % shade_min)
	check(key.basis.z.is_equal_approx(LOOK.sun_direction()) and key.basis.z.y < 0.5,
		"on: key and sky reflection lobe share the grazing sun")
	check(LOOK.sky_sun_direction().is_equal_approx(-LOOK.KEY_DIR.normalized())
		and not LOOK.sky_sun_direction().is_equal_approx(key.basis.z), "R545: visible sun keeps its original angle")
	check(key.light_volumetric_fog_energy == 0.0
		and is_equal_approx(fill.light_energy * fill.light_volumetric_fog_energy, LOOK.KEY_ENERGY * LOOK.FILL_SHARE),
		"R545: the hull key stays out of the fog and the fill does not change its fog budget")
	var stage := on[0] as Node
	LOOK.apply_fog_key(stage, true)
	if RenderingServer.get_current_rendering_method() == "forward_plus":
		var fog_key := stage.get_node_or_null("LookFogKey") as DirectionalLight3D
		check(fog_key != null and fog_key.visible and not fog_key.shadow_enabled and fog_key.light_cull_mask == 0
			and fog_key.basis.z.is_equal_approx(LOOK.sky_sun_direction())
			and is_equal_approx(fog_key.light_energy, LOOK.KEY_ENERGY), "R545: only the original sun lights fog")
		LOOK.apply_fog_key(stage, false)
		check(fog_key != null and not fog_key.visible, "R545: no live fog key when the fog pass is off")
	check(key.light_energy > LOOK.KEY_ENERGY
		and is_equal_approx(key.light_specular, float(LOOK.v2_of("key_spec")))
		and key.light_specular <= 1.0,
		"on: stronger key with PBR-capped specular multiplier")
	check(float(LOOK.rim_of()["spec"]) < 8.0, "on: rim spec tamed")
	var rim := (on[0] as Node).get_node_or_null("LookRim") as DirectionalLight3D
	check(rim != null and rim.light_specular < 8.0, "on: the live LookRim takes the tamed spec")
	(on[0] as Node).queue_free()

	# 3. on: maps and every faction's layer
	for fac in LOOK.DETAIL_FACTIONS:
		var maps := LOOK.detail_maps(fac)
		check(maps.size() == 3 and maps[0] is Texture2D and maps[1] is Texture2D, fac + ": both maps load")
		if maps.size() != 3:
			continue
		check(float(maps[2]) > 0.05 and float(maps[2]) < 0.6, fac + ": grain share between 0.05 and 0.6")
		var n_path: String = LOOK.DETAIL_DIR + fac + "_n.png"
		var g_path: String = LOOK.DETAIL_DIR + fac + "_grain.png"
		check(_import_param(n_path, "compress/normal_map") == "1", fac + ": normal map imports as a normal map")
		check((maps[1] as Texture2D).get_image().get_format() == Image.FORMAT_RGTC_RG, fac + ": normal map is BC5 (RGTC_RG) in the game")
		check(_import_param(n_path, "mipmaps/generate") == "true" and _import_param(g_path, "mipmaps/generate") == "true",
			fac + ": mipmaps on (no shimmer at camera 170)")
		check(_seam((maps[0] as Texture2D).get_image()) <= 1.05 and _seam((maps[1] as Texture2D).get_image()) <= 1.05, fac + ": tiles with no seam")
		var m := _hull(fac)
		check(m.detail_enabled and m.uv2_triplanar and not m.uv2_world_triplanar, fac + ": object-space triplanar detail layer")
		check(m.detail_albedo == maps[0] and m.detail_normal == maps[1], fac + ": its own maps")
		check(m.normal_enabled and m.normal_scale > 1.0, fac + ": baked relief kept at full depth under the mix")
		check(m.ao_light_affect > float(LOOK.READ[LOOK.FactionIds.stem(fac)]["ao_light"]), fac + ": deeper direct-light AO")
		var glow := 4.0 * float(LOOK.READ[LOOK.FactionIds.stem(fac)]["emit"]) * float(LOOK.V2["emit"][LOOK.FactionIds.stem(fac)])
		check(is_equal_approx(m.emission_energy_multiplier, glow), fac + ": V2 glow")
		# 4. a damaged hull keeps it; the fitted scale follows the hull
		var dmg := HULL.damage_material(m, Transform3D.IDENTITY, {}, 10.0)
		check(dmg.get_shader_parameter("hull_detail") == true and dmg.get_shader_parameter("hull_detail_normal") == maps[1],
			fac + ": damaged hull keeps the detail layer")
		LOOK.detail_fit(m, -2.5)
		check(m.uv2_scale.is_equal_approx(Vector3.ONE * LOOK.tiles_of(fac) * 2.5), fac + ": grain size follows the hull scale")
	# 5. the ship normal maps build_assets.gd compresses are true BC5 (RGTC_RG), not BC3 (engine audit, PR 1781)
	var nimg := Image.create(64, 64, true, Image.FORMAT_RGB8)
	nimg.fill(Color(0.5, 0.5, 1.0))
	nimg.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
	check(nimg.get_format() == Image.FORMAT_RGTC_RG, "ship normal maps compress to BC5 RGTC_RG (format %d)" % nimg.get_format())
	var ba := FileAccess.get_file_as_string("res://render/build_assets.gd")
	check(ba.contains("Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL"), "build_assets.gd compresses normals from the normal source")
	_check_ship_map_mips()
	_check_plate_alpha()
	# 6. zoom-tracked shadow reach: camera 26 and 170 inside the clamp, never the old fixed 600
	check(is_equal_approx(LOOK.shadow_reach(26.0, 40.0), 96.0) and is_equal_approx(LOOK.shadow_reach(170.0, 150.0), 332.0)
		and LOOK.shadow_reach(900.0, 150.0) >= 1050.0, "shadow reach covers camera distance plus the far board at every zoom")
	# 7. faction material channels, and a damaged hull keeps them
	var ch := _hull("chorus")
	check(ch.clearcoat_enabled and ch.backlight_enabled and not ch.subsurf_scatter_enabled, "chorus: coat and backlight, no SSS pass")
	check(HULL.damage_material(ch, Transform3D.IDENTITY, {}, 10.0).get_shader_parameter("hull_coat") > 0.0, "chorus: damaged hull keeps the coat")
	check(not _hull("meridian").anisotropy_enabled, "hegemony: anisotropy off until it has a flow direction")
	var pbr: Dictionary = (LOOK.V2["pbr"] as Dictionary).duplicate(true)
	pbr["hegemony"] = {"aniso": 0.5}   # R590: look.gd tables keep the old stems
	LOOK.tune = {"v2": {"pbr": pbr}}
	var hg := _hull("meridian")
	check(hg.anisotropy_enabled and HULL.damage_material(hg, Transform3D.IDENTITY, {}, 10.0).get_shader_parameter("hull_aniso") > 0.0, "tuned anisotropy is kept when damaged")
	LOOK.tune = {}
	check(not _hull("glasswrights").refraction_enabled, "ithar: never refraction (transparent pass; Fable H12)")
	check(_hull("glasswrights").clearcoat_enabled and _hull("eclipse").clearcoat_enabled, "ithar and deathless: clearcoat")
	var authored := StandardMaterial3D.new()
	authored.emission_enabled = true
	authored.emission_energy_multiplier = 4.0
	authored.set_meta("extras", {"authored_look": 1, "ps_glow": 1})
	var pearl := LOOK.hull(authored, "glasswrights", true) as BaseMaterial3D
	check(pearl.has_meta("look_rim_none") and pearl.rim == 0.0
		and pearl.emission_energy_multiplier < 1.0, "R545: pearl takes no rim and glow fittings stay capped")
	authored.set_meta("extras", {"authored_look": 1, "ps_emission": 1})
	var seam := LOOK.hull(authored, "glasswrights", true) as BaseMaterial3D
	check(is_equal_approx(seam.emission_energy_multiplier, authored.emission_energy_multiplier)
		and seam.emission == authored.emission, "R545: seam-glass atlas keeps its authored emission")
	# issue 3018 run 2: an authored Chorus shell keeps its baked satin roughness (no coat) but keeps the backlight
	var shell := StandardMaterial3D.new()
	shell.set_meta("extras", {"authored_look": 1})
	var satin := LOOK.hull(shell, "chorus", true) as BaseMaterial3D
	check(not satin.clearcoat_enabled and satin.backlight_enabled, "chorus authored shell: no coat, backlight kept")
	# issue 1423 run 16: an authored surface that bakes its own coat (glTF extras) keeps it; other Eclipse hulls keep the faction coat
	var e15 := StandardMaterial3D.new()
	e15.clearcoat_enabled = true   # an inherited coat (imported or copied) must go too
	e15.set_meta("extras", {"authored_look": 1, "coat": 0.0})
	var eclipse_plain := StandardMaterial3D.new()
	eclipse_plain.set_meta("extras", {"authored_look": 1})
	check(not (LOOK.hull(e15, "eclipse", true) as BaseMaterial3D).clearcoat_enabled
		and (LOOK.hull(eclipse_plain, "eclipse", true) as BaseMaterial3D).clearcoat_enabled, "eclipse: a baked coat 0 drops the faction coat; others keep it")
	authored.resource_name = "chorus_light_membrane"
	var membrane := LOOK.hull(authored, "chorus", true) as BaseMaterial3D
	authored.resource_name = "chorus_light_bile"
	var bile := LOOK.hull(authored, "chorus", true) as BaseMaterial3D
	check(membrane.emission_energy_multiplier < bile.emission_energy_multiplier
		and is_equal_approx(bile.emission_energy_multiplier, 5.0), "R545: membrane dims without dimming bile")
	# 7b. every faction's hull just before and just after its first hit (damage_material copies what _exterior sets): the
	# detail layer, coat, backlight and glow all carry over (Astra via the Board, PR 1786)
	for fac in LOOK.DETAIL_FACTIONS:
		var before := _hull(fac)
		before.emission = Color(1.0, 0.4, 0.1)
		var after := HULL.damage_material(before, Transform3D.IDENTITY, {}, 10.0)
		var p := after.get_shader_parameter
		check(p.call("hull_detail") == true and p.call("hull_detail_albedo") == before.detail_albedo
			and p.call("hull_detail_normal") == before.detail_normal and Vector3(p.call("hull_detail_scale")).is_equal_approx(before.uv2_scale),
			fac + ": first hit keeps the detail layer")
		# an unset uniform reads null and takes the shader default (coat 0, coat roughness 0.3, backlight black)
		var coat = p.call("hull_coat")
		var coat_r = p.call("hull_coat_rough")
		check(is_equal_approx(0.0 if coat == null else float(coat), before.clearcoat if before.clearcoat_enabled else 0.0)
			and (not before.clearcoat_enabled or is_equal_approx(0.3 if coat_r == null else float(coat_r), before.clearcoat_roughness)),
			fac + ": first hit keeps the coat")
		var bv = p.call("hull_back")
		var back: Color = Color(0, 0, 0, 0) if bv == null else bv
		check(back.is_equal_approx(before.backlight if before.backlight_enabled else Color(0, 0, 0, 0)), fac + ": first hit keeps the backlight")
		check(is_equal_approx(float(p.call("hull_emission_energy")), before.emission_energy_multiplier)
			and Color(p.call("hull_emission_color")).is_equal_approx(before.emission), fac + ": first hit keeps the V2 glow")
	# 8. two hulls from one glb fitted at different lengths get their own grain scale (ShipView look cache, Board audit)
	var shared := _hull("hullbreakers")
	var f1 := LOOK.fitted(shared, 1.5) as BaseMaterial3D
	var f2 := LOOK.fitted(shared, 3.0) as BaseMaterial3D
	check(f1 != f2 and LOOK.fitted(shared, 1.5) == f1, "one copy per fitted scale, shared within a scale")
	check(f1.uv2_scale.is_equal_approx(Vector3.ONE * LOOK.tiles_of("hullbreakers") * 1.5) and f2.uv2_scale.is_equal_approx(Vector3.ONE * LOOK.tiles_of("hullbreakers") * 3.0),
		"each copy keeps its own grain scale")
	check(f1.get_meta("look_hull", "") == "hullbreakers" and f1.has_meta("look_detail"), "copies keep the hull marks (rim light, detail)")
	load("res://render/ship_view.gd").clear_look_cache()
	check(LOOK.fitted(shared, 1.5) != f1, "the end of a battle drops the fitted copies with the look cache")
	var plain := StandardMaterial3D.new()
	check(LOOK.fitted(plain, 2.0) == plain, "a material with no detail layer is left as it is")
	var none := _hull("not_a_faction")
	check(not none.detail_enabled, "unknown faction: no layer, no error")
	LOOK.v2_force = -1
	check(LOOK.ship_look_v2_enabled() == (OS.get_environment("VS_SHIP_LOOK_V2") != "0"),
		"V2 is the default look (Ryan, Nov 23 2026, R426); only VS_SHIP_LOOK_V2=0 turns it off")
	_check_sunward_windows()
	check(_shader_errors.count == 0, "no shader compile error anywhere in the run (damage and death shaders included): %d" % _shader_errors.count)

	if fails.is_empty():
		print("SHIP LOOK V2 PASS")
		quit(0)
	else:
		print("SHIP LOOK V2 FAIL: %d" % fails.size())
		quit(1)


# Issue 4372: the builder's own map encoder, by the kind of map. New colour and roughness mips must not touch normal maps.
func _check_ship_map_mips() -> void:
	const BUILDER := preload("res://render/build_assets.gd")
	BUILDER.library_only = true
	var b := BUILDER.new()
	BUILDER.library_only = false
	var bumps := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	var stripes := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var n := Vector3(sin(x * 1.3) * 0.6, cos(y * 0.9) * 0.6, 1.0).normalized()
			bumps.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
			stripes.set_pixel(x, y, Color.WHITE if x % 2 == 0 else Color.BLACK)
	var plain := bumps.duplicate() as Image
	plain.generate_mipmaps()
	plain.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
	for srgb in [true, false]:
		var got := b._compress(bumps.duplicate(), true, srgb).get_image()
		check(got.get_format() == Image.FORMAT_RGTC_RG and got.get_data() == plain.get_data(), "a ship normal map is the same BC5 as before issue 4372")
	var mid: Array = []
	for srgb in [true, false]:
		var tex := b._compress(stripes.duplicate(), false, srgb).get_image()
		check(tex.get_format() == Image.FORMAT_BPTC_RGBA and tex.has_mipmaps(), "ship colour and data maps are BC7 with mips")
		tex.decompress()
		mid.append(tex.get_data()[tex.get_mipmap_offset(1)])
	check(absi(mid[0] - 188) <= 2 and absi(mid[1] - 128) <= 2, "white and black stripes average to 188 as paint and 128 as data: %s" % [mid])
	b.free()


# Issue 4396: COLOR_0 alpha names each vertex's micro-material, so the plate tone is baked round it: in memory, through a saved
# scene, and again on the loaded one.
func _check_plate_alpha() -> void:
	const BUILDER := preload("res://render/build_assets.gd")
	for fac: String in BUILDER.PLATES:
		var ship := Node3D.new()
		var mi := MeshInstance3D.new()
		var mesh := ArrayMesh.new()
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		var pos := PackedVector3Array()
		var nor := PackedVector3Array()
		var idx := PackedInt32Array()
		var col := PackedColorArray()
		for k in 5:   # five loose plates, one slot each
			var box := BoxMesh.new()
			box.size = Vector3(0.1, 0.04, 0.05 + 0.02 * k)
			var part := box.get_mesh_arrays()
			for i: int in part[Mesh.ARRAY_INDEX]: idx.append(i + pos.size())
			for v: Vector3 in part[Mesh.ARRAY_VERTEX]:
				pos.append(v + Vector3(k * 0.15 - 0.3, 0, 0))
				col.append(Color(1, 1, 1, (16 + 32 * k) / 255.0))
			nor.append_array(part[Mesh.ARRAY_NORMAL])
		arr[Mesh.ARRAY_VERTEX] = pos
		arr[Mesh.ARRAY_NORMAL] = nor
		arr[Mesh.ARRAY_INDEX] = idx
		arr[Mesh.ARRAY_COLOR] = col
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var m := StandardMaterial3D.new()
		m.resource_name = "X_hull"
		mesh.surface_set_material(0, m)
		mi.mesh = mesh
		ship.add_child(mi)
		mi.owner = ship
		var stat := BUILDER.bake_plates(ship, fac, 14.5)
		var toned: PackedColorArray = mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var tones := {}
		var kept := toned.size() == col.size()
		for i in toned.size():
			tones[toned[i].r8] = true
			kept = kept and toned[i].a8 == col[i].a8
		check(stat["authored"] == 0 and tones.size() > 1 and kept, "%s: plate tone goes on round the slot bytes in alpha (%d tones)" % [fac, tones.size()])
		var path := OS.get_temp_dir().path_join("plate_alpha_4396_%d.scn" % OS.get_process_id())
		var pack := PackedScene.new()
		check(pack.pack(ship) == OK and ResourceSaver.save(pack, path, ResourceSaver.FLAG_COMPRESS) == OK, fac + ": the toned ship saves")
		var back := (ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene).instantiate()
		BUILDER.bake_plates(back, fac, 14.5)
		check(((back.get_child(0) as MeshInstance3D).mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_COLOR] == toned, fac + ": baking the loaded ship again changes neither")
		back.free()
		ship.free()
		DirAccess.remove_absolute(path)


func _sunward_window_emission_image() -> Image:
	# Linear R = 0.7011, G = 0.435, B = 0.115 (Hearth Stage 5 baked window peak, under 0.80 bloom threshold).
	var img := Image.create(2, 2, false, Image.FORMAT_RGB8)
	img.fill(Color(0.7011, 0.435, 0.115, 1.0).linear_to_srgb())
	return img


func _check_sunward_windows() -> void:
	# Issue 2910 (Sunward Run 3B): Sunward hull windows (p3_glow_hull / p3_sun_window) keep their authored
	# smoked-glass finish and 1.0 emission under LOOK.hull, while p3_glow engines/spires/bores, non-glow
	# Sunward hull materials, and all other five factions stay unchanged.
	var prev_force: int = LOOK.v2_force
	LOOK.v2_force = -1
	var win_img := _sunward_window_emission_image()
	var win_tex := ImageTexture.create_from_image(win_img)
	var win_src := StandardMaterial3D.new()
	win_src.resource_name = "p3_glow_hull"
	win_src.albedo_color = Color(0.012, 0.007, 0.003, 1.0).linear_to_srgb()
	win_src.roughness = 0.15
	win_src.metallic = 0.0
	win_src.metallic_specular = 0.58
	win_src.clearcoat_enabled = true
	win_src.clearcoat = 0.26
	win_src.clearcoat_roughness = 0.06
	win_src.emission_enabled = true
	win_src.emission = Color.WHITE
	win_src.emission_energy_multiplier = 1.0
	win_src.emission_texture = win_tex
	win_src.set_meta("extras", {"rim_soft": 1.0, "hull_surface": 1.0, "ps_glow": 1.0})

	var win := LOOK.hull(win_src, "sunward", true) as BaseMaterial3D
	var sampled_r := win_img.get_pixel(0, 0).srgb_to_linear().r * win.emission_energy_multiplier
	check(is_equal_approx(win.emission_energy_multiplier, 1.0) and sampled_r < 0.80 and absf(sampled_r - 0.7011) < 0.01,
		"voidsworn p3_glow_hull keeps 1.0 emission so baked 0.701 window stays below 0.80 bloom (mult=%.3f, sampled=%.4f)"
		% [win.emission_energy_multiplier, sampled_r])
	check(is_equal_approx(win.roughness, 0.15) and is_equal_approx(win.metallic_specular, 0.58)
		and win.albedo_color.is_equal_approx(win_src.albedo_color)
		and win.clearcoat_enabled and is_equal_approx(win.clearcoat, 0.26) and is_equal_approx(win.clearcoat_roughness, 0.06),
		"voidsworn p3_glow_hull keeps authored smoked-glass roughness, specular, clearcoat and base color")
	check(win.disable_fog and win.get_meta("look_hull", "") == "sunward" and win.has_meta("look_rim_soft")
		and not win.detail_enabled and not win.rim_enabled and LOOK.fitted(win, 2.0) == win,
		"voidsworn p3_glow_hull keeps hull marks/fog guard without adding iron detail grain or rim lift")
	var win_dmg := HULL.damage_material(win, Transform3D.IDENTITY, {}, 10.0)
	check(is_equal_approx(float(win_dmg.get_shader_parameter("hull_emission_energy")), 1.0)
		and is_equal_approx(float(win_dmg.get_shader_parameter("hull_roughness")), 0.15)
		and is_equal_approx(float(win_dmg.get_shader_parameter("hull_specular")), 0.58)
		and is_equal_approx(float(win_dmg.get_shader_parameter("hull_coat")), 0.26),
		"voidsworn p3_glow_hull keeps authored window finish on damaged hulls")

	# Fallback flat window name (p3_sun_window) and renamed hull_surface+ps_glow material both keep authored finish.
	var flat_win_src := win_src.duplicate() as StandardMaterial3D
	flat_win_src.resource_name = "p3_sun_window"
	flat_win_src.remove_meta("extras")
	var flat_win := LOOK.hull(flat_win_src, "sunward", true) as BaseMaterial3D
	check(is_equal_approx(flat_win.emission_energy_multiplier, 1.0)
		and is_equal_approx(flat_win.roughness, 0.15) and is_equal_approx(flat_win.metallic_specular, 0.58),
		"voidsworn p3_sun_window keeps authored window finish")

	var renamed_src := win_src.duplicate() as StandardMaterial3D
	renamed_src.resource_name = "V18_51_glow"
	renamed_src.set_meta("extras", {"rim_soft": 1.0, "hull_surface": 1.0, "ps_glow": 1.0})
	var renamed_win := LOOK.hull(renamed_src, "sunward", true) as BaseMaterial3D
	check(is_equal_approx(renamed_win.emission_energy_multiplier, 1.0)
		and is_equal_approx(renamed_win.metallic_specular, 0.58),
		"voidsworn hull_surface+ps_glow extras preserve window finish regardless of exported material name")

	# Sunward p3_glow (engines/spires/bores) still receives the 1.6 V2 emit gain and standard hull pass.
	var eng_src := StandardMaterial3D.new()
	eng_src.resource_name = "p3_glow"
	eng_src.roughness = 0.85
	eng_src.metallic = 0.0
	eng_src.metallic_specular = 0.5
	eng_src.emission_enabled = true
	eng_src.emission = Color.WHITE
	eng_src.emission_energy_multiplier = 1.0
	eng_src.set_meta("extras", {"rim_soft": 1.0, "ps_glow": 1.0})
	var eng := LOOK.hull(eng_src, "sunward", true) as BaseMaterial3D
	var want_v_emit: float = float(LOOK.READ["voidsworn"]["emit"]) * (float(LOOK.V2["emit"]["voidsworn"]) if LOOK.ship_look_v2_enabled() else 1.0)
	check(is_equal_approx(eng.emission_energy_multiplier, want_v_emit) and eng.rim_enabled,
		"voidsworn p3_glow keeps standard V2 emit gain (got %.3f, want %.3f)" % [eng.emission_energy_multiplier, want_v_emit])

	# Sunward non-glow hull material stays unchanged.
	var hull_src := StandardMaterial3D.new()
	hull_src.resource_name = "V18_51_hull"
	hull_src.emission_enabled = true
	hull_src.emission_energy_multiplier = 1.0
	hull_src.set_meta("extras", {"authored_look": 1.0, "rim_soft": 1.0})
	var hull_mat := LOOK.hull(hull_src, "sunward", true) as BaseMaterial3D
	check(is_equal_approx(hull_mat.emission_energy_multiplier, want_v_emit) and hull_mat.rim_enabled
		and (hull_mat.detail_enabled == LOOK.ship_look_v2_enabled()),
		"voidsworn non-glow authored hull stays unchanged")

	# Other five factions' p3_glow_hull (Eclipse corona, Meridian trim, etc.) remain 100 percent unchanged.
	for fac in ["eclipse", "meridian", "hullbreakers", "chorus", "glasswrights"]:
		var o_src := win_src.duplicate() as StandardMaterial3D
		o_src.resource_name = "p3_glow_hull"
		o_src.set_meta("extras", {"rim_soft": 1.0, "hull_surface": 1.0, "ps_glow": 1.0})
		var o_mat := LOOK.hull(o_src, fac, true) as BaseMaterial3D
		var o_emit: float = float(LOOK.READ[LOOK.FactionIds.stem(fac)]["emit"]) * (float(LOOK.V2["emit"][LOOK.FactionIds.stem(fac)]) if LOOK.ship_look_v2_enabled() else 1.0)
		var o_spec: float = float(LOOK.READ[LOOK.FactionIds.stem(fac)]["spec"]) * (float((LOOK.V2["read"][LOOK.FactionIds.stem(fac)] as Array)[2]) if LOOK.ship_look_v2_enabled() else 1.0)
		check(is_equal_approx(o_mat.emission_energy_multiplier, o_emit)
			and is_equal_approx(o_mat.metallic_specular, o_spec) and o_mat.rim_enabled,
			fac + " p3_glow_hull stays unchanged (emit=%.3f/%.3f, spec=%.3f/%.3f)"
			% [o_mat.emission_energy_multiplier, o_emit, o_mat.metallic_specular, o_spec])

	# Real glTF import probe under the default look: import p3_glow + p3_glow_hull via GLTFDocument and run LOOK.hull.
	var verts := PackedFloat32Array([0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0]).to_byte_array()
	var png_b64 := Marshalls.raw_to_base64(win_img.save_png_to_buffer())
	var gltf := {
		"asset": {"version": "2.0"},
		"buffers": [{"uri": "data:application/octet-stream;base64," + Marshalls.raw_to_base64(verts), "byteLength": verts.size()}],
		"bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": verts.size()}],
		"accessors": [{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]}],
		"images": [{"mimeType": "image/png", "uri": "data:image/png;base64," + png_b64}],
		"textures": [{"source": 0}],
		"materials": [
			{
				"name": "p3_glow",
				"pbrMetallicRoughness": {"baseColorFactor": [0.02, 0.012, 0.008, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.85},
				"emissiveFactor": [1.0, 1.0, 1.0],
				"emissiveTexture": {"index": 0},
				"extras": {"rim_soft": 1, "ps_glow": 1},
			},
			{
				"name": "p3_glow_hull",
				"pbrMetallicRoughness": {"baseColorFactor": [0.012, 0.007, 0.003, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.15},
				"emissiveFactor": [1.0, 1.0, 1.0],
				"emissiveTexture": {"index": 0},
				"extras": {"rim_soft": 1, "ps_glow": 1, "hull_surface": 1},
			},
		],
		"meshes": [{"primitives": [
			{"attributes": {"POSITION": 0}, "material": 0},
			{"attributes": {"POSITION": 0}, "material": 1},
		]}],
		"nodes": [{"mesh": 0}],
		"scenes": [{"nodes": [0]}],
		"scene": 0,
	}
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	st.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	var err := doc.append_from_buffer(JSON.stringify(gltf).to_utf8_buffer(), "", st)
	check(err == OK, "glTF probe loads cleanly (err=%d)" % err)
	if err == OK:
		var by_name := {}
		for m in st.get_materials():
			var bm := m as BaseMaterial3D
			if bm != null:
				by_name[bm.resource_name] = bm
		check(by_name.has("p3_glow_hull") and by_name.has("p3_glow"), "glTF probe imported both p3_glow_hull and p3_glow")
		if by_name.has("p3_glow_hull"):
			var imp_w: BaseMaterial3D = by_name["p3_glow_hull"]
			var out_w := LOOK.hull(imp_w, "sunward", true) as BaseMaterial3D
			var tex_img: Image = out_w.emission_texture.get_image() if out_w.emission_texture != null else null
			var lin_r := (tex_img.get_pixel(0, 0).srgb_to_linear().r if tex_img != null else 0.0) * out_w.emission_energy_multiplier
			check(is_equal_approx(out_w.emission_energy_multiplier, 1.0) and lin_r > 0.65 and lin_r < 0.80,
				"imported voidsworn p3_glow_hull keeps baked emission under 0.80 (mult=%.3f, sampled=%.4f)"
				% [out_w.emission_energy_multiplier, lin_r])
			check(is_equal_approx(out_w.roughness, 0.15)
				and is_equal_approx(out_w.metallic_specular, imp_w.metallic_specular)
				and out_w.albedo_color.is_equal_approx(imp_w.albedo_color),
				"imported voidsworn p3_glow_hull preserves authored glass roughness, specular and base color")
		if by_name.has("p3_glow"):
			var imp_e: BaseMaterial3D = by_name["p3_glow"]
			var out_e := LOOK.hull(imp_e, "sunward", true) as BaseMaterial3D
			check(is_equal_approx(out_e.emission_energy_multiplier, want_v_emit),
				"imported voidsworn p3_glow keeps V2 emit gain (got %.3f, want %.3f)" % [out_e.emission_energy_multiplier, want_v_emit])
	LOOK.v2_force = prev_force
