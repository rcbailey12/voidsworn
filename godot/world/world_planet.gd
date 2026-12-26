extends RefCounted
const SKEEP := preload("res://render/shader_keep.gd")
# F4 planets: the system's planet (gas giant, ice giant, terran, volcanic, barren or ice world, from the sector's biome),
# its rings and its moons, far beyond the board.
#
# Each surface is baked once on the GPU (world_bake.gd) into two equirectangular pictures:
#   A: albedo (rgb, sRGB) and ocean (a)        B: clouds (r), city lights (g), relief (b), lava glow (a)
# and drawn by a sphere shader that lights it from the battle's key light: a soft terminator, cloud shadows, the sun's
# glint on oceans, city lights and lava on the night side, the atmosphere's blue or amber haze on the lit limb, and the
# rings' shadow. Rings are lit, see-through and shadowed by the planet. Moons share one baked cratered surface, each
# tinted and turned its own way (never two that look alike).

const NOISE := preload("res://world/world_shaders.gd")
const BK := preload("res://world/world_bake.gd")
const R01_DIR := "res://world/rocks/r01/"
const R01_SIZE := Vector2i(8192, 4096)

# Issue 1765 (R419, Planets V2): the board planet. Rocky and barren board worlds draw the authored 8K R01 maps (real
# relief, remixed per battle: turned, tilted and re-tinted so no two battles show the same face, RULEBOOK 10.3); terran,
# ice and volcanic board worlds bake their own 4K surface with this file's recipes plus a 16-bit relief map, and draw it
# with the same high-relief lighting. Nothing on the board uses the campaign map's icon shader any more.
static func rocky_available() -> bool:
	return OS.get_environment("VS_PLANET_REMIX") != "0" and FileAccess.file_exists(R01_DIR + "colour.json") and FileAccess.file_exists(R01_DIR + "relief.json")

# The board planet's five looks, by board look kind (board.gd PLANET_LOOKS[i]): 0 rocky, 1 terran, 3 ice, 4 volcanic,
# 5 barren. "bake" is this file's recipe kind for the baked looks (-1: drawn from R01). Palettes stay in the grounded range
# (no indigo to purple, RULEBOOK 10.9) and inside R420's band 2 (lit disc mean 0.03 to 0.25 linear, RULEBOOK 3.14; the ice
# world is held down from snow white to stay inside it). "bump" scales the relief shading; "glint" the sun's sheen on water or ice.
const BOARD_LOOKS := {
	0: {"bake": -1, "flat": Vector3(0.42, 0.33, 0.25), "clouds": true, "atmo": Vector3(0.72, 0.39, 0.19), "atmo_k": 0.32, "tints": [Vector3(1.0, 0.97, 0.93), Vector3(1.06, 0.95, 0.84), Vector3(0.96, 0.96, 0.98)], "gain": 1.5, "stand_gain": 0.3, "stand_clouds": 0.25},
	1: {"bake": 2, "flat": Vector3(0.12, 0.2, 0.22), "a": Vector3(0.3, 0.36, 0.2), "b": Vector3(0.03, 0.09, 0.18), "c": Vector3(0.66, 0.58, 0.44), "atmo": Vector3(0.38, 0.62, 1.0), "atmo_k": 0.55, "bump": 0.095, "glint": 1.0, "stand_gain": 0.65, "detail": 0.08, "detail_grain": 0.35, "cloud_detail": 0.85},
	3: {"bake": 5, "flat": Vector3(0.52, 0.54, 0.56), "a": Vector3(0.6, 0.63, 0.66), "b": Vector3(0.46, 0.27, 0.16), "c": Vector3(0.42, 0.6, 0.8), "atmo": Vector3(0.6, 0.8, 1.0), "atmo_k": 0.22, "bump": 0.034, "glint": 0.5, "detail": 0.04, "detail_grain": 0.15, "smooth_bump": 1.0, "stand_gain": 0.58, "stand_clouds": 0.2, "stand_b": Vector3(0.4, 0.47, 0.54)},
	4: {"bake": 3, "flat": Vector3(0.3, 0.26, 0.23), "a": Vector3(0.56, 0.47, 0.4), "b": Vector3(0.15, 0.135, 0.125), "c": Vector3(0.8, 0.66, 0.42), "atmo": Vector3(1.0, 0.45, 0.2), "atmo_k": 0.3, "bump": 0.07, "glint": 0.0, "detail": 0.1, "detail_grain": 0.4, "cloud_col": Vector3(0.5, 0.43, 0.37), "stand_gain": 0.3, "stand_clouds": 0.25},
	5: {"bake": -1, "flat": Vector3(0.36, 0.35, 0.34), "clouds": false, "desat": 0.65, "atmo": Vector3(0.6, 0.62, 0.7), "atmo_k": 0.0, "tints": [Vector3(0.9, 0.9, 0.92), Vector3(0.98, 0.9, 0.82), Vector3(0.82, 0.84, 0.88)], "gain": 1.35, "stand_gain": 0.33},
}
const BOARD_SIZE := Vector2i(4096, 2048)
const MM_DETAIL_TILES := {1: "terran", 4: "volcanic"}
const MM_TRIAL := preload("res://render/mm_trial.gd")
# R01 longitudes (u) whose equator band is clean of remix swirls, judged on the colour map (issue 1765)
const R01_CLEAN := [[0.05, 0.28]]


# Issue 1765 (Fable, PR 1776 M4): one compiled shader per source text for the whole run, not a new one per battle.
static var _shaders := {}

static func clear_static() -> void:
	_shaders.clear()

# Issue 1434 (LOAD32, Artoo on 002e143f): true while all R01 textures are still made and held by the bake cache, so the
# title backdrop may draw a rocky or barren look without a fresh 8K upload (board.gd _planet); eviction of any texture
# makes it false again. Asks the cache only: no request, no pin.
static func r01_uploaded() -> bool:
	return BK.authored_texture_resident(R01_DIR + "colour.json", R01_SIZE, false) and BK.authored_texture_resident(R01_DIR + "relief.json", R01_SIZE, true)

static func uses_r01(look_kind: int) -> bool:
	return int(BOARD_LOOKS.get(look_kind, BOARD_LOOKS[0])["bake"]) < 0 and rocky_available()

static func shader(code: String) -> Shader:
	var sh: Shader = _shaders.get(code)
	if sh == null:
		sh = SKEEP.of(code)   # issue 1434: the run-wide shader keep, so the load bench names a new planet shader
		_shaders[code] = sh
	return sh


# Issue 4557: the world places the battle's Hollow Sun after the board is built (world.gd _sync_sun), and the detailed maps
# make their materials later still. The planet node keeps the way to its sun, and every material made late reads it there.
static func _book_sun(planet: MeshInstance3D, air: MeshInstance3D, sun_position: Vector3) -> Vector3:
	var centre := planet.global_position if planet.is_inside_tree() else planet.position
	var dir := (sun_position - centre).normalized()
	planet.set_meta("sun_dir", dir)
	if is_instance_valid(air):
		planet.set_meta("board_air", air)
	return dir


# Turns a dressed board planet to a new sun: its surface, its cloud layer and its air shell now, and any map still to come.
static func set_board_sun(planet: MeshInstance3D, dir: Vector3) -> void:
	planet.set_meta("sun_dir", dir)
	var lit: Array = [planet]
	lit.append_array(planet.get_children())
	if planet.has_meta("board_air"):
		lit.append(planet.get_meta("board_air"))
	for node in lit:
		if is_instance_valid(node) and node is MeshInstance3D and node.material_override is ShaderMaterial:
			(node.material_override as ShaderMaterial).set_shader_parameter("sun", dir)


# Dresses the board's planet sphere and its air shell for one battle. Waits for the maps (the battle's loading cover is
# still up, board.gd wait_planet); until then, and wherever maps cannot be made or miss the cover, the sphere draws a
# procedural stand-in in the look's own palette (noise land, seas on a terran world, weather), never a plain ball.
static func install_board(planet: MeshInstance3D, air: MeshInstance3D, look_kind: int, seed_v: int, sun_position: Vector3, ephemeral := false) -> void:
	var L: Dictionary = BOARD_LOOKS.get(look_kind, BOARD_LOOKS[0])
	var r := RandomNumberGenerator.new()
	r.seed = hash(["board_planet", seed_v, look_kind])
	var light_dir := _book_sun(planet, air, sun_position)
	_board_air(air, L, light_dir)
	# the lit stand-in, until the maps arrive (or for good, where they cannot be made)
	var stand_in := ShaderMaterial.new()
	stand_in.shader = shader(BOARD_SURFACE)
	var flat: Vector3 = L["flat"]
	stand_in.set_shader_parameter("flat_col", flat)
	# its gain holds the stand-in near the finished look's band 2 brightness (planet_v2_shots.gd --only standin)
	var g := float(L.get("stand_gain", 1.0))
	stand_in.set_shader_parameter("col_a", L.get("a", flat * 1.3) * g)
	# stand_b: a stand-in's own low colour where the bake's (ice's rust lineae) would smear into rusty mud (Wave 0)
	stand_in.set_shader_parameter("col_b", L.get("stand_b", L.get("b", flat * 0.5)) * g)
	stand_in.set_shader_parameter("col_c", L.get("c", flat * 1.6) * g)
	stand_in.set_shader_parameter("stand_sea", 1.0 if int(L["bake"]) == 2 else 0.0)
	stand_in.set_shader_parameter("stand_clouds", 0.0 if not bool(L.get("clouds", true)) or float(L["atmo_k"]) <= 0.0 else float(L.get("stand_clouds", 0.4)))
	stand_in.set_shader_parameter("stand_seed", float(posmod(seed_v * 13 + look_kind * 5, 97)) * 1.37)
	stand_in.set_shader_parameter("sun", light_dir)
	stand_in.set_shader_parameter("atmo", L["atmo"])
	stand_in.set_shader_parameter("atmo_k", float(L["atmo_k"]))
	stand_in.set_shader_parameter("bump", float(L.get("bump", 0.03)))
	stand_in.set_shader_parameter("glint", float(L.get("glint", 0.0)))
	stand_in.set_shader_parameter("detail", float(L.get("detail", 0.0)))
	stand_in.set_shader_parameter("detail_grain", float(L.get("detail_grain", 0.0)))
	stand_in.set_shader_parameter("cloud_detail", float(L.get("cloud_detail", 0.0)))
	stand_in.set_shader_parameter("smooth_bump", float(L.get("smooth_bump", 0.0)))
	stand_in.set_shader_parameter("turn", r.randf() * TAU)
	# equator toward the camera (issue 1939); its own draw, so the R01 looks below keep their turn, window and tint
	stand_in.set_shader_parameter("tilt", PI * 0.5 + (float(posmod(hash(["board_tilt", seed_v, look_kind]), 1000)) / 999.0 - 0.5) * 0.5)
	stand_in.set_shader_parameter("cloud_col", L.get("cloud_col", Vector3.ONE))
	planet.material_override = stand_in
	if not planet.is_inside_tree(): return
	# No frame wait here (PC_F and PC_I, Nov 23): the board builds inside the battle's _ready, and the bake service now
	# joins the tree deferred (world_bake.gd service), so the board's maps are queued at once, ahead of the sky and the
	# backdrops the world asks for right after. Waiting a frame let the sky take the idle worker first, and the board's
	# whole map set then waited behind a 4K sky bake: the volcanic board planet missed the loading cover.
	if int(L["bake"]) < 0:
		var tints: Array = L["tints"]
		# the battle camera looks down on the planet's cap: tip the data's equator up toward it, so the cap never shows
		# the smeared poles, and centre it on R01's cleanest longitudes (the remix left swirled, stretched patches
		# over most other longitudes); turned and leaned a little differently every battle. With this tilt
		# the cap's centre sits at u = 1 - turn / TAU.
		var windows: Array = R01_CLEAN[r.randi() % R01_CLEAN.size()]
		var u := r.randf_range(float(windows[0]), float(windows[1]))
		var opts := {"turn": TAU * (1.0 - u), "tilt": PI * 0.5 + r.randf_range(-0.25, 0.25), "tint": tints[r.randi() % tints.size()],
			"clouds": bool(L["clouds"]), "atmo": L["atmo"], "atmo_k": float(L["atmo_k"]), "seed": r.randf() * 50.0,
			"desat": float(L.get("desat", 0.0)), "gain": float(L.get("gain", 1.0)), "urgent": true}
		# Fable (PR 1776 H11) asked for more clean windows. Tried in cloud renders (issue 1765): turning the strip end
		# over end, or mirroring it, carries the swirled longitudes beside the window onto the close-up limb, so neither
		# ships. More ground needs a cleaner remix of the data itself (a follow-up job).
		await install_rocky(planet, air, sun_position, opts)
		return
	planet.set_meta("planet_code", "BAKE%d" % int(L["bake"]))
	var baker = BK.service(planet.get_tree())
	var job := board_job(look_kind, seed_v)
	var size: Vector2i = job.size
	# One urgent job, ahead of the far backdrops. Its third image is float relief.
	var req_key: String = baker.request_board_maps(job.key, job.code, job.params, size, not ephemeral)
	var newly_baked := ephemeral and not BK.has_cached(req_key)
	if newly_baked and is_instance_valid(planet):
		planet.set_meta("ephemeral_bake_key", req_key)
	var maps: Array = await baker.board_result(req_key)
	if not is_instance_valid(planet) or maps.size() != 3:
		if newly_baked:
			BK.evict_ephemeral(req_key)
		return
	if planet.get_meta("planet_frozen", false):
		if newly_baked:
			BK.evict_ephemeral(req_key)
		return   # the loading cover already lifted (board.gd wait_planet)
	stand_in.set_shader_parameter("tex_a", baker.texture(maps[0], not ephemeral))
	stand_in.set_shader_parameter("tex_b", baker.texture(maps[1], not ephemeral))
	stand_in.set_shader_parameter("tex_h", baker.texture(maps[2], not ephemeral))
	if newly_baked:
		BK.evict_ephemeral(req_key)
		if not BK.has_cached(req_key) and is_instance_valid(planet) and planet.has_meta("ephemeral_bake_key"):
			planet.remove_meta("ephemeral_bake_key")
	stand_in.set_shader_parameter("map_scale", float(size.x) / TAU)
	var tile := trial_detail_tile(look_kind)
	if tile != null:
		stand_in.set_shader_parameter("mm_detail_tile", tile)
		stand_in.set_shader_parameter("mm_detail", true)
	stand_in.set_shader_parameter("has_tex", 1.0)
	SKEEP.event("board planet maps set")


static func trial_detail_tile(look_kind: int) -> Texture2D:
	if not MM_TRIAL.enabled() or not MM_DETAIL_TILES.has(look_kind):
		return null
	var code: String = MM_DETAIL_TILES[look_kind]
	return MM_TRIAL.load_tile(code, "res://world/detail/mm_trial/%s.png" % code)


# The board planet's bake request for a baked look (terran, ice, volcanic).
# Only the compatibility path and the legacy parity check select separate passes.
static func board_job(look_kind: int, seed_v: int) -> Dictionary:
	var L: Dictionary = BOARD_LOOKS.get(look_kind, BOARD_LOOKS[0])
	var size := BOARD_SIZE
	if OS.has_environment("VS_WORLD_PREVIEW"): size = Vector2i(1024, 512)
	return {"key": "board_planet|%d|%d" % [look_kind, posmod(seed_v, 997)], "code": bake_code(), "size": size,
		"params": {"seed": float(posmod(seed_v * 31 + look_kind * 7, 997)) * 0.71, "kind": int(L["bake"]), "ca": L["a"], "cb": L["b"], "cc": L["c"], "pass_id": 0}}


static func _board_air(air: MeshInstance3D, L: Dictionary, light_dir: Vector3) -> void:
	if not is_instance_valid(air): return
	if float(L["atmo_k"]) <= 0.0:
		air.visible = false
		return
	var atmosphere := ShaderMaterial.new()
	atmosphere.shader = shader(ATMO)
	atmosphere.set_shader_parameter("atmo", L["atmo"])
	atmosphere.set_shader_parameter("sun", light_dir)
	atmosphere.set_shader_parameter("shell", 1.03)
	atmosphere.set_shader_parameter("k", float(L["atmo_k"]))
	air.material_override = atmosphere


# opts (issue 1765, all optional): turn and tilt (radians, the remix: which face of the data the battle sees), tint (a
# mineral cast over the whole world), seed (where the province tints fall), clouds (false for an airless world), atmo and
# atmo_k (the air shell; atmo_k 0 hides it).
static func install_rocky(planet: MeshInstance3D, air: MeshInstance3D, sun_position: Vector3, opts := {}) -> void:
	if not rocky_available(): return
	var booked := _book_sun(planet, air, sun_position)
	var started := Time.get_ticks_msec()
	var baker = BK.service(planet.get_tree())
	var urgent := bool(opts.get("urgent", false))
	var kc: String = baker.request_authored(R01_DIR + "colour.json", R01_SIZE, false, urgent)
	var kd: String = baker.request_authored(R01_DIR + "relief.json", R01_SIZE, true, urgent)
	var colour: Image = await baker.result(kc)
	var relief: BK.RockyRelief = await baker.relief_result(kd)
	if not is_instance_valid(planet) or colour == null or relief == null: return
	if planet.get_meta("planet_frozen", false): return   # the loading cover already lifted (board.gd wait_planet)
	var light_dir: Vector3 = planet.get_meta("sun_dir", booked)   # the real sun may have come while the maps loaded
	var clouds := bool(opts.get("clouds", true))
	var ground := ShaderMaterial.new()
	ground.shader = shader(ROCKY_SURFACE)
	ground.set_shader_parameter("colour_map", baker.texture(colour))
	ground.set_shader_parameter("relief_height", baker.texture(relief.height))
	var masks: Texture2D = baker.texture(relief.masks)
	ground.set_shader_parameter("surface_masks", masks)
	ground.set_shader_parameter("sun", light_dir)
	_remix(ground, opts)
	if not clouds: ground.set_shader_parameter("shadow_strength", 0.0)
	planet.material_override = ground
	planet.set_meta("planet_code", "R01")
	SKEEP.event("board planet R01 maps set")
	var atmo_k := float(opts.get("atmo_k", 0.32))
	if is_instance_valid(air):
		if atmo_k <= 0.0:
			air.visible = false
		else:
			var atmosphere := ShaderMaterial.new()
			atmosphere.shader = shader(ATMO)
			atmosphere.set_shader_parameter("atmo", opts.get("atmo", Vector3(0.72, 0.39, 0.19)))
			atmosphere.set_shader_parameter("sun", light_dir)
			atmosphere.set_shader_parameter("shell", 1.03)
			atmosphere.set_shader_parameter("k", atmo_k)
			air.material_override = atmosphere
	if not clouds:
		print("[R01] material install including map readiness: %d ms; three shared 8K textures, no clouds" % (Time.get_ticks_msec() - started))
		return
	var cloud := MeshInstance3D.new()
	cloud.name = "R01Clouds"
	var cloud_mesh := (planet.mesh as SphereMesh).duplicate() as SphereMesh
	cloud_mesh.radius *= 1.012
	cloud_mesh.height *= 1.012
	cloud.mesh = cloud_mesh
	var cloud_material := ShaderMaterial.new()
	cloud_material.shader = shader(ROCKY_CLOUDS)
	cloud_material.set_shader_parameter("surface_masks", masks)
	cloud_material.set_shader_parameter("sun", light_dir)
	_remix(cloud_material, opts)
	cloud.material_override = cloud_material
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	planet.add_child(cloud)
	print("[R01] material install including map readiness: %d ms; three shared 8K textures" % (Time.get_ticks_msec() - started))


static func _remix(m: ShaderMaterial, opts: Dictionary) -> void:
	m.set_shader_parameter("remix_turn", float(opts.get("turn", 0.0)))
	m.set_shader_parameter("remix_tilt", float(opts.get("tilt", 0.0)))
	m.set_shader_parameter("remix_tint", opts.get("tint", Vector3.ONE))
	m.set_shader_parameter("remix_seed", float(opts.get("seed", 0.0)))
	m.set_shader_parameter("remix_desat", float(opts.get("desat", 0.0)))
	m.set_shader_parameter("remix_gain", float(opts.get("gain", 1.0)))


# Shared by the R01 ground and cloud surfaces: the remix turn and sampling at an explicit mip level.
# UV derivatives jump at the longitude wrap and at the poles, so the level comes from the direction's own footprint.
const ROCKY_FUNCTIONS := """
uniform float remix_turn = 0.0;
uniform float remix_tilt = 0.0;
uniform vec3 remix_tint = vec3(1.0);
uniform float remix_seed = 0.0;
uniform float remix_desat = 0.0;   // an airless barren world drains the data's iron red toward grey rock
uniform float remix_gain = 1.0;    // the look's lift into band 2 (RULEBOOK 3.14) on every face and tint
vec2 r01_uv(vec3 d) {
	return vec2(atan(d.x, -d.z) / 6.28318530718 + 0.5, acos(clamp(d.y, -1.0, 1.0)) / 3.14159265359);
}
vec3 r01_spin(vec3 d, float a) {
	return vec3(cos(a)*d.x + sin(a)*d.z, d.y, -sin(a)*d.x + cos(a)*d.z);
}
// the battle's face of the data: tipped about X, then turned about the pole
vec3 r01_remix(vec3 d) {
	float c = cos(remix_tilt);
	float s = sin(remix_tilt);
	return r01_spin(vec3(d.x, c*d.y - s*d.z, s*d.y + c*d.z), remix_turn);
}
vec4 r01_sample(sampler2D map, vec3 d, float lod) {
	vec2 uv = r01_uv(d);
	// Longitude wraps. Latitude must never blend the opposite hemisphere.
	float pole_pad = exp2(lod) / 8192.0;
	uv.y = clamp(uv.y, pole_pad, 1.0-pole_pad);
	return textureLod(map, uv, lod);
}
""" + NOISE.NOISE + """
// Issue 1765: the R01 cloud field broken into fine wisps. The authored coverage says where weather is; flow-warped noise,
// stretched along the latitude, carves it into thin cyclonic streaks with clear gaps, fading out where the planet is too
// small on screen for the detail to hold still.
float r01_cloud(sampler2D masks, vec3 s, float lod) {
	float base = r01_sample(masks, s, lod).g;
	vec3 q = s * 3.1 + remix_seed;
	vec3 w = vec3(wvn3(q), wvn3(q + 5.2), wvn3(q + 9.1)) - 0.5;
	float ang = (w.x + w.y) * 2.4;
	vec3 sw = r01_spin(s, ang * 0.35);
	vec3 p = vec3(sw.x * 11.0, sw.y * 34.0, sw.z * 11.0) + w * 3.0 + remix_seed;
	float f = 0.0;
	float a = 0.5;
	for (int k = 0; k < 4; k++) { f += a * wvn3(p); p = p * 2.07 + 1.3; a *= 0.5; }
	float detail = 1.0 - smoothstep(2.5, 6.0, lod);
	float c = mix(base, smoothstep(0.3, 0.72, base + (f - 0.47) * 1.15), detail);
	return c * smoothstep(0.03, 0.22, base);
}
"""

const ROCKY_SURFACE := """
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;
uniform sampler2D colour_map : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D relief_height : filter_linear_mipmap, repeat_enable;
// Linear masks: R = roughness, G = cloud coverage.
uniform sampler2D surface_masks : filter_linear_mipmap, repeat_enable;
uniform vec3 sun = vec3(0.45, 0.7, 0.55);
uniform float cloud_rate = 0.009;
uniform float shadow_strength = 0.64;
varying vec3 local_direction;
varying vec3 world_point;
varying vec3 world_centre;
varying vec3 local_light;
""" + ROCKY_FUNCTIONS + """
void vertex() {
	local_direction = normalize(VERTEX);
	world_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_centre = MODEL_MATRIX[3].xyz;
	local_light = normalize((inverse(MODEL_MATRIX) * vec4(sun, 0.0)).xyz);
}
void fragment() {
	vec3 d = r01_remix(normalize(local_direction));
	// Angular footprint stays finite at poles and the longitude seam. UV
	// derivatives there chose coarse levels in radial bands across the terrain.
	float lod = clamp(log2(max(length(dFdx(d)),length(dFdy(d)))*1303.7973),0.0,11.0);
	vec3 n = normalize(world_point-world_centre);
	vec3 v = normalize(CAMERA_POSITION_WORLD-world_point);
	vec3 l = normalize(sun);
	// Use surface derivatives for relief. This remains stable at the poles and
	// after a board transform, unlike a fixed world-X normal offset.
	float h = r01_sample(relief_height, d, lod).r;
	vec3 dpdx = dFdx(world_point);
	vec3 dpdy = dFdy(world_point);
	vec3 r1 = cross(dpdy,n);
	vec3 r2 = cross(n,dpdx);
	float det = dot(dpdx,r1);
	float radius = length(world_point-world_centre);
	vec3 grad = sign(det)*(dFdx(h)*r1+dFdy(h)*r2);
	vec3 bv = abs(det)*n-grad*radius*0.028;
	vec3 bumped = dot(bv, bv) > 1e-20 ? normalize(bv) : n;   // grazing limb: no NaN into the glow (audit, PR 1776)
	float lambert = max(dot(bumped,l),0.0);
	float day = smoothstep(-0.06,0.18,dot(n,l));
	// The cloud sphere samples this same field, at this same angular rate.
	// A ray from the ground toward the sun reaches the higher cloud layer
	// ahead of the surface sample, separating shadows from the cloud itself.
	vec3 toward_light = r01_remix(normalize(normalize(local_direction) + normalize(local_light)*0.012));
	float shadow = shadow_strength > 0.0 ? r01_cloud(surface_masks,r01_spin(toward_light,TIME*cloud_rate),lod) : 0.0;
	vec3 albedo = r01_sample(colour_map,d,lod).rgb;
	albedo = mix(albedo, vec3(dot(albedo, vec3(0.3, 0.55, 0.15))) * 1.5, remix_desat);
	// mineral provinces: broad patches of the battle's tint, so a turned face also reads as a new world
	float prov = smoothstep(0.35, 0.75, wvn3(d * 2.3 + remix_seed));
	albedo *= mix(vec3(1.0), remix_tint, 0.55 + 0.45 * prov) * remix_gain;
	vec3 colour = albedo*(0.022 + lambert*0.88*day)*(1.0-shadow*shadow_strength);
	float roughness = r01_sample(surface_masks, d, lod).r;
	float spec_power = mix(90.0,7.0,roughness);
	float sheen = pow(max(dot(bumped,normalize(l+v)),0.0),spec_power)*(1.0-roughness)*0.055*day;
	colour += vec3(1.0,0.87,0.72)*sheen;
	float rim = pow(max(1.0 - max(dot(n,v), 0.0), 0.0), 4.0)*day;
	colour += vec3(0.32,0.13,0.045)*rim*0.16*step(0.001, shadow_strength);
	ALBEDO = colour;
}
"""

const ROCKY_CLOUDS := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
uniform sampler2D surface_masks : filter_linear_mipmap, repeat_enable;
uniform vec3 sun = vec3(0.45,0.7,0.55);
varying vec3 local_direction;
varying vec3 world_point;
varying vec3 world_centre;
""" + ROCKY_FUNCTIONS + """
void vertex() {
	local_direction = normalize(VERTEX);
	world_point = (MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
	world_centre = MODEL_MATRIX[3].xyz;
}
void fragment() {
	vec3 n = normalize(world_point-world_centre);
	vec3 d = r01_remix(normalize(local_direction));
	float lod = clamp(log2(max(length(dFdx(d)),length(dFdy(d)))*1303.7973),0.0,11.0);
	float coverage = r01_cloud(surface_masks,r01_spin(d,TIME*0.009),lod);
	float day = smoothstep(-0.12,0.3,dot(n,normalize(sun)));
	// thick cores whiter, thin wisps take the dust colour
	vec3 tone = mix(vec3(0.5,0.43,0.33), vec3(0.66,0.6,0.5), smoothstep(0.4, 0.9, coverage));
	ALBEDO = tone*(0.045+day*0.72);
	ALPHA = coverage*0.78;
}
"""

# Issue 1765: the baked board planet (terran, ice, volcanic). The surface comes from this file's recipes at 4K, with a
# 16-bit height map for the relief; light, mips and the longitude wrap work as the R01 surface does. Clouds drift over
# the ground and cast shadows toward the night side; water and ice catch the sun; cities and lava glow on the night side.
const BOARD_SURFACE := """
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;
uniform sampler2D tex_a : source_color, filter_linear_mipmap, repeat_enable;   // albedo, ocean or ice sheen (a)
uniform sampler2D tex_b : filter_linear_mipmap, repeat_enable;                 // clouds, city lights, relief, lava
uniform sampler2D tex_h : filter_linear_mipmap, repeat_enable;                 // relief, one 32-bit float channel
uniform float has_tex = 0.0;
uniform vec3 flat_col = vec3(0.3);
uniform vec3 sun = vec3(0.45, 0.7, 0.55);
uniform vec3 atmo = vec3(0.4, 0.6, 1.0);
uniform float atmo_k = 0.5;
uniform float bump = 0.03;
uniform float glint = 1.0;
uniform float map_scale = 651.8986;   // map width / TAU
uniform float cloud_rate = 0.006;
uniform float turn = 0.0;
// Issue 1939 (Neon): the battle camera looks down on the planet's cap. Tip the equator up toward it, as the R01 worlds
// do, so the cap never sits on a pole (terran's blank ice cap filled the top of every battle).
uniform float tilt = 0.0;
uniform vec3 cloud_col = vec3(1.0);   // ash on a volcanic world, white weather elsewhere
uniform vec3 city = vec3(1.0, 0.72, 0.38);
uniform vec3 lava_col = vec3(1.0, 0.36, 0.08);
// Issue 1939 (Neon): fine relief and grain drawn live on top of the 4K maps, so a zoomed-in limb keeps crisp ground
// instead of blurring between texels. Each octave fades out before it gets finer than a screen pixel, so the battle
// camera never shimmers. 0 turns it off (the stand-in and the rocky worlds never use it).
uniform float detail = 0.0;
uniform float detail_grain = 0.0;
uniform sampler2D mm_detail_tile : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool mm_detail = false;
// Ryan (Nov 24): terran clouds need more detail. Live fine noise frays thin cloud into wisps while thick cores stay
// solid, and each cloud is shaded by its own thickness toward the sun, so its sunward edge is bright and its far side
// falls into shade. Same fade as the ground detail. 0 turns it off.
uniform float cloud_detail = 0.0;
// Issue 3458 (Neon run 2): per-pixel tangent finite differences for BAKE5 ice so steep crater walls never break into
// 2x2 dFdx/dFdy pixel blocks or shimmer in motion. 0 keeps every other board planet pixel-identical.
uniform float smooth_bump = 0.0;
// the procedural stand-in (cold cache, a bake that missed the loading cover, no bake possible): the look's own palette
uniform vec3 col_a = vec3(0.4);
uniform vec3 col_b = vec3(0.15);
uniform vec3 col_c = vec3(0.6);
uniform float stand_sea = 0.0;
uniform float stand_clouds = 0.0;
uniform float stand_seed = 0.0;
varying vec3 local_direction;
varying vec3 world_point;
varying vec3 world_centre;
varying vec3 local_light;
""" + NOISE.NOISE + """
vec2 bp_uv(vec3 d) { return vec2(atan(d.x, -d.z) / 6.28318530718 + 0.5, acos(clamp(d.y, -1.0, 1.0)) / 3.14159265359); }
vec3 bp_spin(vec3 d, float a) { return vec3(cos(a)*d.x + sin(a)*d.z, d.y, -sin(a)*d.x + cos(a)*d.z); }
vec3 bp_tilt(vec3 d) { float c = cos(tilt); float s = sin(tilt); return vec3(d.x, c*d.y - s*d.z, s*d.y + c*d.z); }
vec4 bp_sample(sampler2D map, vec3 d, float lod) {
	vec2 uv = bp_uv(d);
	float pole_pad = exp2(lod) / (map_scale * 6.28318530718);
	uv.y = clamp(uv.y, pole_pad, 1.0 - pole_pad);
	return textureLod(map, uv, lod);
}
vec4 bp_detail_tile(vec3 p, vec3 dx, vec3 dy, vec3 weight) {
	// Explicit gradients keep mip selection valid where the octave branches diverge across pixels.
	return textureGrad(mm_detail_tile, p.yz, dx.yz, dy.yz) * weight.x
		 + textureGrad(mm_detail_tile, p.xz, dx.xz, dy.xz) * weight.y
		 + textureGrad(mm_detail_tile, p.xy, dx.xy, dy.xy) * weight.z;
}
float bp_detail_noise(vec3 dir, float w1, float w2, float w3) {
	vec3 dp = dir * map_scale;
	float n1 = w1 > 0.0 ? (wvn3(dp * 1.3 + 5.1) - 0.5) * w1 : 0.0;
	float n2 = w2 > 0.0 ? (wvn3(dp * 3.4 + 11.7) - 0.5) * w2 : 0.0;
	float n3 = w3 > 0.0 ? (wvn3(dp * 8.9 + 23.3) - 0.5) * w3 : 0.0;
	return n1 * 0.55 + n2 * 0.3 + n3 * 0.15;
}
void vertex() {
	local_direction = normalize(VERTEX);
	world_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_centre = MODEL_MATRIX[3].xyz;
	local_light = normalize((inverse(MODEL_MATRIX) * vec4(sun, 0.0)).xyz);
}
void fragment() {
	vec3 d = bp_spin(bp_tilt(normalize(local_direction)), turn);
	vec3 d_dx = dFdx(d);
	vec3 d_dy = dFdy(d);
	float cells = max(length(d_dx), length(d_dy)) * map_scale;
	float lod = clamp(log2(cells), 0.0, 10.0);
	vec3 n = normalize(world_point - world_centre);
	vec3 v = normalize(CAMERA_POSITION_WORLD - world_point);
	vec3 l = normalize(sun);
	vec3 alb = flat_col;
	float ocean = 0.0;
	vec4 b = vec4(0.0, 0.0, 0.5, 0.0);
	float h = 0.5;
	float cloud = 0.0;
	float cloud_lit = 0.5;
	float shadow = 0.0;
	float det_w1 = 0.0;
	float det_w2 = 0.0;
	float det_w3 = 0.0;
	float det_dh = 0.0;
	if (has_tex > 0.5) {
		vec4 a = bp_sample(tex_a, d, lod);
		alb = a.rgb;
		ocean = a.a;
		b = bp_sample(tex_b, d, lod);
		if (smooth_bump <= 0.5) {
			h = bp_sample(tex_h, d, lod).r;
		}
		cloud = bp_sample(tex_b, bp_spin(d, TIME * cloud_rate), lod).r;
		vec3 toward_light = bp_spin(bp_tilt(normalize(normalize(local_direction) + normalize(local_light) * 0.012)), turn);
		shadow = bp_sample(tex_b, bp_spin(toward_light, TIME * cloud_rate), lod).r;
		// lattice cells per screen pixel at the map's own scale; each octave of live detail fades out before it can alias
		if (cloud_detail > 0.0) {
			vec3 cq = bp_spin(d, TIME * cloud_rate) * map_scale;
			float c_raw = cloud;   // the map's own thickness, compared with the sunward sample on the same scale (Artoo)
			float c1 = 0.0;
			float c2 = 0.0;
			float c3 = 0.0;
			// an octave that has faded out is not computed at all (Artoo, PR 1983); no derivative is taken in here
			float wc1 = 1.0 - smoothstep(0.25, 0.5, cells * 0.9);
			float wc2 = 1.0 - smoothstep(0.25, 0.5, cells * 2.3);
			float wc3 = 1.0 - smoothstep(0.25, 0.5, cells * 5.7);
			if (wc1 > 0.0) c1 = (wvn3(cq * 0.9 + 31.0) - 0.5) * wc1;
			if (wc2 > 0.0) c2 = (wvn3(cq * 2.3 + 47.0) - 0.5) * wc2;
			if (wc3 > 0.0) c3 = (wvn3(cq * 5.7 + 59.0) - 0.5) * wc3;
			float thin = 1.0 - smoothstep(0.4, 0.9, cloud);
			cloud = clamp(cloud + (c1 * 0.5 + c2 * 0.3 + c3 * 0.2) * cloud_detail * (0.35 + thin), 0.0, 1.0);
			cloud = smoothstep(0.08, 0.9, cloud);
			// thickness just sunward of this point: thinner there means this side faces the sun
			vec3 sunward = bp_spin(bp_tilt(normalize(normalize(local_direction) + normalize(local_light) * 0.004)), turn);
			float c_sun = bp_sample(tex_b, bp_spin(sunward, TIME * cloud_rate), lod).r;
			cloud_lit = clamp(0.5 + (c_raw - c_sun) * 5.0, 0.0, 1.0);
			// billows: the same fine noise lights and shades the cloud's own top
			cloud_lit = clamp(cloud_lit + (c1 * 0.6 + c2 * 0.4) * 0.9, 0.0, 1.0);
		}
		if (detail > 0.0 && mm_detail) {
			float w_coarse = 1.0 - smoothstep(0.25, 0.5, cells * 1.3);
			float w_fine = 1.0 - smoothstep(0.25, 0.5, cells * 4.0);
			if (w_coarse > 0.0) {
				vec3 weight = abs(d);
				weight *= weight;
				weight *= weight;
				weight /= dot(weight, vec3(1.0));
				float coarse_scale = map_scale * 1.3;
				vec4 coarse = bp_detail_tile(d * coarse_scale, d_dx * coarse_scale, d_dy * coarse_scale, weight);
				float dh = (coarse.r - 0.5) * w_coarse * 0.65;
				float grain = (coarse.a - 0.5) * w_coarse * 0.65;
				if (w_fine > 0.0) {
					float fine_scale = map_scale * 4.0;
					vec4 fine = bp_detail_tile(d * fine_scale, d_dx * fine_scale, d_dy * fine_scale, weight);
					dh += (fine.b - 0.5) * w_fine * 0.35;
					grain += (fine.a - 0.5) * w_fine * 0.35;
				}
				float land = 1.0 - ocean;
				h += dh * detail * land;
				alb *= 1.0 + grain * detail_grain * land;
				alb *= mix(1.0, coarse.g, w_coarse * detail_grain * land);
			}
		} else if (detail > 0.0) {
			vec3 dp = d * map_scale;
			float n1 = 0.0;
			float n2 = 0.0;
			float n3 = 0.0;
			det_w1 = 1.0 - smoothstep(0.25, 0.5, cells * 1.3);
			det_w2 = 1.0 - smoothstep(0.25, 0.5, cells * 3.4);
			det_w3 = 1.0 - smoothstep(0.25, 0.5, cells * 8.9);
			if (det_w1 > 0.0) n1 = (wvn3(dp * 1.3 + 5.1) - 0.5) * det_w1;
			if (det_w2 > 0.0) n2 = (wvn3(dp * 3.4 + 11.7) - 0.5) * det_w2;
			if (det_w3 > 0.0) n3 = (wvn3(dp * 8.9 + 23.3) - 0.5) * det_w3;
			float land = 1.0 - ocean;
			det_dh = n1 * 0.55 + n2 * 0.3 + n3 * 0.15;
			h += det_dh * detail * land;
			alb *= 1.0 + det_dh * detail_grain * land;
		}
	} else {
		// warped noise continents, a second field for highlands or ice, detail fading where the sphere is small on screen
		vec3 p = d * 2.2 + stand_seed;
		vec3 w = vec3(wfbm3(p), wfbm3(p + 4.7), wfbm3(p + 9.3)) - 0.5;
		float fine = 1.0 - smoothstep(1.5, 5.0, lod);
		float t = wfbm3(p * 1.6 + w * 1.8) + (wfbm3(d * 26.0 + stand_seed) - 0.5) * 0.25 * fine;
		float t2 = wfbm3(d * 5.3 + w * 1.2 + stand_seed + 17.0);
		float land = smoothstep(0.44, 0.52, t);
		alb = mix(col_b, col_a, mix(smoothstep(0.3, 0.7, t), land, stand_sea));
		alb = mix(alb, col_c, smoothstep(0.55, 0.72, t2) * (stand_sea > 0.5 ? land : 1.0) * 0.8);
		ocean = stand_sea * (1.0 - land);
		h = mix(t, max(t, 0.48), stand_sea);
		vec3 q = bp_spin(d, TIME * cloud_rate);
		float cf = wfbm3(vec3(q.x * 4.0, q.y * 11.0, q.z * 4.0) + w * 2.5 + stand_seed + 31.0);
		cloud = smoothstep(0.52, 0.72, cf) * stand_clouds;
	}
	vec3 nb;
	if (smooth_bump > 0.5 && has_tex > 0.5) {
		// Issue 3458 (Neon run 2): per-pixel central tangent finite differences of tex_h (plus live detail when zoomed
		// in), matching SPHERE's smooth per-pixel relief shading without 2x2 dFdx/dFdy quad stair-stepping or motion
		// shimmer. Orthonormal basis around local_direction has no singularity on the visible cap.
		vec3 n0 = normalize(local_direction);
		float sy = n0.y >= 0.0 ? 1.0 : -1.0;
		float oa = -1.0 / (sy + n0.y);
		float ob = n0.x * n0.z * oa;
		vec3 t_o = vec3(1.0 + sy * n0.x * n0.x * oa, -sy * n0.x, sy * ob);
		vec3 b_o = vec3(ob, -n0.z, sy + n0.z * n0.z * oa);
		vec3 td = bp_spin(bp_tilt(t_o), turn);
		vec3 bd = bp_spin(bp_tilt(b_o), turn);
		float hs = min(0.5 * exp2(lod) / map_scale, 0.05);
		float h_xp = bp_sample(tex_h, normalize(d + td * hs), lod).r;
		float h_xm = bp_sample(tex_h, normalize(d - td * hs), lod).r;
		float h_yp = bp_sample(tex_h, normalize(d + bd * hs), lod).r;
		float h_ym = bp_sample(tex_h, normalize(d - bd * hs), lod).r;
		float inv_span = 0.5 / hs;
		float hx = (h_xp - h_xm) * inv_span;
		float hy = (h_yp - h_ym) * inv_span;
		if (detail > 0.0 && !mm_detail && det_w1 > 0.0) {
			float hd = min(hs, max(length(d_dx), length(d_dy)) * 0.5);
			if (hd > 1e-6) {
				float dl = detail * (1.0 - ocean) / hd;
				hx += (bp_detail_noise(normalize(d + td * hd), det_w1, det_w2, det_w3) - det_dh) * dl;
				hy += (bp_detail_noise(normalize(d + bd * hd), det_w1, det_w2, det_w3) - det_dh) * dl;
			}
		}
		mat3 m3 = mat3(MODEL_MATRIX[0].xyz, MODEL_MATRIX[1].xyz, MODEL_MATRIX[2].xyz);
		vec3 tx = normalize(m3 * t_o);
		tx = normalize(tx - n * dot(tx, n));
		vec3 ty = normalize(m3 * b_o);
		ty = normalize(ty - n * dot(ty, n) - tx * dot(ty, tx));
		vec3 bv = n - (tx * hx + ty * hy) * bump * (1.0 - ocean * 0.85);
		nb = dot(bv, bv) > 1e-20 ? normalize(bv) : n;
	} else {
		// relief from the surface derivatives (stable at the poles and across the wrap); seas stay flat
		vec3 dpdx = dFdx(world_point);
		vec3 dpdy = dFdy(world_point);
		vec3 r1 = cross(dpdy, n);
		vec3 r2 = cross(n, dpdx);
		float det = dot(dpdx, r1);
		float radius = length(world_point - world_centre);
		vec3 grad = sign(det) * (dFdx(h) * r1 + dFdy(h) * r2);
		vec3 bv = abs(det) * n - grad * radius * bump * (1.0 - ocean * 0.85);
		nb = dot(bv, bv) > 1e-20 ? normalize(bv) : n;   // grazing limb: no NaN into the glow (audit, PR 1776)
	}
	float ndl = dot(n, l);
	float lambert = max(dot(nb, l), 0.0);
	float day = atmo_k > 0.0 ? smoothstep(-0.1, 0.22, ndl) : smoothstep(-0.04, 0.14, ndl);
	vec3 ground = alb * (1.0 - shadow * (cloud_detail > 0.0 ? 0.62 : 0.5));
	vec3 col = ground * (0.02 + lambert * 0.92 * day);
	// clouds: lit tops over the ground, a cool grey toward the terminator
	vec3 ctone = mix(vec3(0.6, 0.63, 0.67), vec3(0.93, 0.94, 0.95), smoothstep(-0.05, 0.4, ndl));
	ctone *= cloud_detail > 0.0 ? mix(0.58, 1.12, cloud_lit) : 1.0;
	col = mix(col, ctone * cloud_col * (0.03 + max(ndl, 0.0) * 0.95) * day, cloud * 0.92);
	// the sun on water or ice: a tight glint with a soft halo
	vec3 hv = normalize(l + v);
	float sp = max(dot(mix(n, nb, 0.35), hv), 0.0);
	col += vec3(1.0, 0.95, 0.86) * glint * ocean * (1.0 - cloud) * pow(sp, 260.0) * 1.1 * day;
	// night side: integrated metropolitan basins with atmospheric scatter, cloud occlusion, limb fade, and lava
	float night = (1.0 - smoothstep(-0.2, 0.06, ndl));
	float city_night = 1.0 - smoothstep(-0.24, 0.02, ndl);
	if (has_tex > 0.5 && city_night > 0.001) {
		float ndv = clamp(dot(n, v), 0.0, 1.0);
		float city_limb = smoothstep(0.10, 0.52, ndv);
		float halo_limb = smoothstep(0.05, 0.38, ndv);
		float city_blur = bp_sample(tex_b, d, min(lod + 2.2, 10.0)).g;
		float city_core = smoothstep(0.18, 0.88, b.g) * (1.0 - smoothstep(0.16, 0.68, cloud));
		float city_scatter = smoothstep(0.03, 0.52, max(b.g * 0.65, city_blur)) * (1.0 - smoothstep(0.42, 0.92, cloud) * 0.72);
		float cloud_diff = city_blur * smoothstep(0.14, 0.52, cloud) * (1.0 - smoothstep(0.55, 0.95, cloud)) * 0.34;
		vec3 glow_core = city * city_core * city_limb * 0.72;
		vec3 glow_halo = (city * vec3(0.84, 0.58, 0.37)) * (city_scatter * 0.30 + cloud_diff) * halo_limb;
		col += (glow_core + glow_halo) * city_night;
	}
	// lava glows by its heat (issue 1939): deep ember red at the cooling edges, orange, then a yellow-white core
	vec3 hot = mix(lava_col * vec3(0.6, 0.25, 0.3), lava_col, smoothstep(0.08, 0.45, b.a));
	hot = mix(hot, vec3(1.0, 0.86, 0.6), smoothstep(0.55, 0.95, b.a) * 0.8);
	col += hot * b.a * (0.45 + night * 1.2) * (1.0 - cloud * 0.5);
	// the lit limb glows with the atmosphere
	float rim = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
	col += atmo * atmo_k * rim * smoothstep(-0.25, 0.4, ndl) * 0.8;
	ALBEDO = col;
}
"""

static func backdrop_maps(baker: Node, key: String, palette: Dictionary, seed_v: int, size: Vector2i, persist: bool) -> Array[Image]:
	var a := {"seed": float(seed_v % 997) * 0.71, "kind": int(palette["kind"]),
		"ca": palette["a"], "cb": palette["b"], "cc": palette["c"], "pass_id": 0}
	var b := a.duplicate()
	b["pass_id"] = 1
	var code := bake_code()
	var key_a: String = baker.request_bake(key + "|a", code, a, size, 16, false, false, false, persist)
	var key_b: String = baker.request_bake(key + "|b", code, b, size, 16, false, false, false, persist)
	return await BK.PlanetPair.new().results(baker, key_a, key_b, not persist)


static func bake_code() -> String:
	return BAKE_HEAD + NOISE.NOISE + BAKE_BODY


static func warm_params() -> Dictionary:
	return {"seed": 0.0, "kind": 0, "ca": Vector3(0.7, 0.6, 0.4), "cb": Vector3(0.4, 0.3, 0.2), "cc": Vector3(0.9, 0.85, 0.7), "pass_id": 0}


const BAKE_HEAD := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
"""
const BAKE_BODY := """
uniform vec2 full_size = vec2(2048.0, 1024.0);
uniform float strip_y0 = 0.0;
uniform float strip_h = 1024.0;
uniform float seed = 0.0;
uniform int kind = 0;       // 0 gas giant, 1 ice giant, 2 terran, 3 volcanic desert, 4 barren cratered, 5 ice world
uniform int pass_id = 0;    // 0: albedo + ocean, 1: clouds, lights, relief, lava, 2: relief as 16 bits in R and G
uniform vec3 ca = vec3(0.7, 0.6, 0.4);
uniform vec3 cb = vec3(0.4, 0.3, 0.2);
uniform vec3 cc = vec3(0.9, 0.85, 0.7);

// Ryan (Nov 23): coastlines and flow edges ran in straight lines. The lattice noise lines up with the grid axes, and
// every octave used to share those axes; each finer octave is now turned (OCT_ROT, a fixed rotation), so edges break
// up at every scale. The first octave stays put, so the big shapes keep their places.
const mat3 OCT_ROT = mat3(vec3(0.00, 0.80, 0.60), vec3(-0.80, 0.36, -0.48), vec3(-0.60, -0.48, 0.64));
float fb(vec3 p, int oct) { float a = 0.5; float s = 0.0; for (int k = 0; k < 8; k++) { if (k >= oct) break; s += a * wvn3(p); p = OCT_ROT * p * 2.03 + 1.7; a *= 0.5; } return s; }
float rg(vec3 p, int oct) { float a = 0.5; float s = 0.0; for (int k = 0; k < 6; k++) { if (k >= oct) break; float v = 1.0 - abs(wvn3(p) * 2.0 - 1.0); s += a * v * v; p = OCT_ROT * p * 2.1 + 3.3; a *= 0.5; } return s; }
float hh(vec3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }

vec3 dir_of(vec2 uv) {
	float phi = (uv.x - 0.5) * 6.28318530718;
	float th = uv.y * 3.14159265359;
	return vec3(sin(th) * sin(phi), cos(th), -sin(th) * cos(phi));
}

// a crater field on the sphere: bowls with rims, many sizes (cells of a 3D grid at three scales). Issue 1765: big
// craters raise a central peak, and a few young ones throw bright rays (ray adds their brightness, fading before the
// edge of the cells this looks through so no ray ends in a straight line).
float craters_r(vec3 d, float scale, float dens, inout float ray) {
	vec3 p = d * scale;
	vec3 b = floor(p - 0.5);
	float h = 0.0;
	for (int i = 0; i < 8; i++) {
		vec3 c = vec3(ivec3(b) + ivec3(i & 1, (i >> 1) & 1, (i >> 2) & 1));   // whole-number corners (issue 1939)
		float k = hh(c + seed);
		if (k > dens) continue;
		vec3 cp = normalize(c + 0.25 + 0.5 * vec3(hh(c + 1.3), hh(c + 2.9), hh(c + 5.1)));
		float size = hh(c + 7.7);
		float r = (0.18 + 0.3 * size) / scale;
		float u = acos(clamp(dot(d, cp), -1.0, 1.0)) / r;
		float uc = (u - 1.0) / 0.2;
		h += (u < 1.0 ? -(1.0 - u * u) : 0.0) * 0.6 + exp(-(uc * uc)) * 0.25;
		h += exp(-pow(u / 0.16, 2.0)) * 0.3 * smoothstep(0.5, 0.9, size);
		if (hh(c + 9.3) < 0.18 && u > 0.9 && u < 2.4) {
			vec3 e1 = normalize(cross(abs(cp.y) > 0.95 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0), cp));
			vec3 e2 = cross(cp, e1);
			float ang = atan(dot(d, e2), dot(d, e1));
			float streak = smoothstep(0.62, 0.92, wvn3(vec3(cos(ang) * 5.0, sin(ang) * 5.0, hh(c + 3.7) * 40.0)));
			float ur = (u - 1.0) / 0.55;
			ray += streak * exp(-(ur * ur)) * smoothstep(0.9, 1.1, u);
		}
	}
	return h;
}
float craters(vec3 d, float scale, float dens) {
	float unused = 0.0;
	return craters_r(d, scale, dens, unused);
}
// Issue 3458 (Neon run 1 + run 3 + run 4): slash-free, geologically natural crater field for kind 5 ice worlds.
// craters_r() above stays untouched so kind 4 barren moons and kind 3 volcanic pits remain pixel-identical to base.
// Run 4 lifts rim and interior shape detail beyond run 3's smooth low-order harmonics: (1) tight rotated fracture warp
// ice_warp() without smooth bean distortion, (2) irregular crustal fault-plane facets + concave scalloped wall-slump
// alcoves + high-frequency crest-focused rim chipping using precomputed domain-warped 3D ice-fracture ridges (zero
// axis-aligned lattice waffle), (3) sharp asymmetric rim crests (steep inner scarp + rougher outer slope) with serrated
// crest heights, (4) discontinuous patchy wall-slump terrace blocks, radial inner-wall gullies, hummocky ice-rubble
// floors, and fractured multi-knoll central peak complexes (+ broken peak-ring arcs on giant basins), and (5) braided
// asymmetric radial ejecta lobes, secondary micro-pits, bright fresh frost rays, and subtle basin stress micro-grooves,
// all strictly faded to 0 before safe_r inside unique 3x3x3 cell ownership (pc == ic).
float ice_ridge(float v, float e) {
	float t = v * 2.0 - 1.0;
	return 1.0 - sqrt(t * t + e);
}
vec3 ice_warp(vec3 d, float scale, float off) {
	// Tight rotated fracture warp only: breaks compass-circle perfection along local crustal faults
	// without bending small or medium craters into smooth rubbery beans or teardrops.
	vec3 p = (OCT_ROT * d) * (scale * 4.8) + seed * 0.37 + off;
	vec3 w = vec3(wvn3(p), wvn3(p + 7.3), wvn3(p + 14.9)) - 0.5;
	return normalize(d + (w * 0.020) / scale);
}
void craters_ice_tier(vec3 d, vec4 ice_f, float scale, float dens_max, float off, int tier, inout float h_old, inout float h_young, inout float ejecta, inout float rim_rough) {
	vec3 dw = ice_warp(d, scale, off);
	vec3 p = dw * scale;
	ivec3 ib = ivec3(floor(p));
	float safe_r = 0.94 / scale;
	float cos_cut = cos(safe_r);
	for (int dx = -1; dx <= 1; dx++) {
		for (int dy = -1; dy <= 1; dy++) {
			for (int dz = -1; dz <= 1; dz++) {
				ivec3 ic = ib + ivec3(dx, dy, dz);
				vec3 c = vec3(ic);
				float k = hh(c + seed + off);
				if (k > dens_max) continue;
				vec3 cp = normalize(c + 0.25 + 0.5 * vec3(hh(c + 1.3), hh(c + 2.9), hh(c + 5.1)));
				ivec3 pc = ivec3(floor(cp * scale));
				if (pc.x != ic.x || pc.y != ic.y || pc.z != ic.z) continue;
				float dot_dc = dot(dw, cp);
				if (dot_dc <= cos_cut) continue;

				// Regional glacial-plain/chaos resurfacing and impact clustering evaluated strictly at cp (zero cut craters)
				vec3 qc = cp + seed * 0.37;
				float p_res = smoothstep(0.57, 0.71, fb(qc * 1.45 + 47.0, 2));
				float c_res = smoothstep(0.58, 0.70, fb(qc * 2.2 + 31.0, 2));
				float resurf_c = max(p_res, c_res);
				float local_dens = dens_max;
				if (tier == 0) {
					float cl_m = smoothstep(0.24, 0.66, fb(qc * 2.2 + 61.0, 2));
					local_dens = mix(dens_max, 0.025, resurf_c) * mix(0.55, 1.0, cl_m);
				} else if (tier == 1) {
					float cl_m = smoothstep(0.26, 0.66, fb(qc * 2.5 + 61.0, 2));
					local_dens = mix(mix(0.18, dens_max, cl_m), 0.055, resurf_c);
				} else {
					float cl_u = smoothstep(0.42, 0.72, wvn3(qc * 3.0 + 61.0) * 0.52 + wvn3(qc * 7.6 + 83.0) * 0.48);
					local_dens = mix(mix(0.04, dens_max, cl_u), 0.03, resurf_c * 0.85);
				}
				if (k > local_dens) continue;

				float theta = acos(clamp(dot_dc, -1.0, 1.0));
				float s_raw = hh(c + 7.7 + off * 0.37);
				// Power-law skew: more small-to-mid impacts than giants, spanning a wide size range across tiers
				float size = tier == 0 ? (s_raw * (0.45 + 0.55 * s_raw)) : (tier == 1 ? (s_raw * (0.30 + 0.70 * s_raw)) : (s_raw * s_raw));
				float r_min = tier == 0 ? 0.19 : (tier == 1 ? 0.13 : 0.12);
				float r_max = tier == 0 ? 0.42 : (tier == 1 ? 0.41 : 0.38);
				float r = mix(r_min, r_max, size) / scale;
				float complex_k = clamp(smoothstep(0.10, 0.68, size) + (tier == 0 ? 0.55 : 0.0), 0.0, 1.0);

				// Per-crater geological age (0 fresh/sharp, 1 ancient/relaxed); post-resurfacing plain hits bias younger
				float age_raw = hh(c + 19.1 + off);
				float age = tier == 0 ? mix(0.45, 0.92, age_raw) : (tier == 1 ? age_raw : mix(0.0, 0.52, age_raw));
				age *= (1.0 - resurf_c * 0.50);

				// Geodesic tangent vector around cp
				vec3 ref_v = abs(cp.y) > 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
				vec3 e1 = normalize(cross(ref_v, cp));
				vec3 e2 = cross(cp, e1);
				vec2 tv = vec2(dot(dw, e1), dot(dw, e2));
				float tv_len = length(tv);
				vec2 lv = tv_len > 1e-6 ? tv * (theta / tv_len) : vec2(0.0);

				// Mild oblique impact eccentricity (aspect ratio 1.0 to 1.08:1, no cartoon stretched eggs)
				float phi = hh(c + 11.3 + off) * 6.2831853;
				float cp_a = cos(phi);
				float sp_a = sin(phi);
				vec2 rv = vec2(cp_a * lv.x + sp_a * lv.y, -sp_a * lv.x + cp_a * lv.y);
				float ecc = 1.0 + 0.042 * hh(c + 13.7 + off);
				vec2 ev = vec2(rv.x / ecc, rv.y * ecc);
				float r_ell = length(ev);
				float u_raw = r_ell / max(r, 1e-5);

				// Zero-branch-cut unit azimuth vector and low Chebyshev harmonics
				vec2 u2 = r_ell > 1e-6 ? (ev / r_ell) : vec2(1.0, 0.0);
				float c2 = u2.x * u2.x - u2.y * u2.y;
				float s2 = 2.0 * u2.x * u2.y;
				float c3 = c2 * u2.x - s2 * u2.y;
				float s3 = s2 * u2.x + c2 * u2.y;

				// 1. Irregular crustal fault-plane facets (straightish fractured sides + crisp corners, not puffy pentagons)
				float fa1 = hh(c + 21.1 + off) * 3.14159265;
				float fa2 = fa1 + mix(0.72, 1.38, hh(c + 23.3 + off));
				float fa3 = fa2 + mix(0.72, 1.25, hh(c + 25.7 + off));
				float d1 = u2.x * cos(fa1) + u2.y * sin(fa1);
				float d2 = u2.x * cos(fa2) + u2.y * sin(fa2);
				float d3 = u2.x * cos(fa3) + u2.y * sin(fa3);
				float poly_mix = hh(c + 27.9 + off);
				float facet =
					(sqrt(d1 * d1 + 0.024) - 0.65) * mix(0.032, 0.095, poly_mix) +
					(sqrt(d2 * d2 + 0.024) - 0.65) * mix(0.028, 0.085, 1.0 - poly_mix * 0.65) +
					(sqrt(d3 * d3 + 0.028) - 0.65) * (0.048 * hh(c + 29.3 + off));
				float asym_low = ((hh(c + 31.7 + off) - 0.5) * c3 + (hh(c + 33.1 + off) - 0.5) * s3) * 0.032;

				// 2. Concave scalloped wall-slump alcoves separated by sharp inward-jutting rocky spurs
				float f_sc = clamp(r * 58.0, 1.9, 4.4);
				float sc_n = wvn3(vec3(u2 * f_sc, hh(c + 57.1 + off) * 43.0 + 3.1));
				float sc_t = sc_n * 2.0 - 1.0;
				float scallop_raw = sqrt(sc_t * sc_t + 0.018) - 0.52;
				float scallop = scallop_raw * mix(0.095, 0.138, complex_k);

				// 3. High-frequency serrated rim chipping (crater-local jagged notches + domain-warped 3D ice fractures)
				float f_ch = clamp(r * 135.0, 3.0, 9.2);
				float ch_n = wvn3(vec3(u2 * f_ch, hh(c + 59.3 + off) * 59.0 + 11.7));
				float ch_ridge = ice_ridge(ch_n, 0.020);
				float local_chip = (ch_ridge - 0.44) * (tier == 2 ? 0.058 : 0.070);
				float world_chip = (ice_f.y - 0.46) * 0.058 + (ice_f.z - 0.46) * 0.036;

				// Smooth radial damping to 0 inside the floor center (zero pinwheel) and faded past crest (zero outer spokes)
				float rad_env = smoothstep(0.14, 0.48, u_raw);
				float fine_env = smoothstep(0.36, 0.78, u_raw) * (1.0 - smoothstep(1.16, 1.58, u_raw));
				float shape = clamp(1.0 + (facet + asym_low + scallop) * rad_env + (local_chip + world_chip) * fine_env, 0.72, 1.30);
				float u = r_ell / (r * shape);

				// Uneven rim height around the circumference (tall crisp sunlit crags vs slumped/breached notches)
				float rim_arc = clamp(
					0.82
					+ ((hh(c + 37.3 + off) - 0.5) * u2.x + (hh(c + 39.7 + off) - 0.5) * u2.y) * 0.64 * rad_env
					+ ((hh(c + 41.1 + off) - 0.5) * c2 + (hh(c + 43.9 + off) - 0.5) * s2) * 0.42 * rad_env
					+ ((hh(c + 45.3 + off) - 0.5) * c3 + (hh(c + 47.7 + off) - 0.5) * s3) * 0.34 * rad_env
					- max(scallop_raw, 0.0) * 0.55 * rad_env,
					0.20, 1.36
				);
				// High-frequency serrated crest height: angular notches tightly focused on crest, 3D fracture carries outer slope
				float crest_focus = smoothstep(0.65, 0.92, u_raw) * (1.0 - smoothstep(1.10, 1.42, u_raw));
				float rim_serr = clamp(0.74 + (ice_f.y - 0.45) * 0.54 + (ice_f.z - 0.45) * 0.40 + (ch_ridge - 0.44) * 0.56 * crest_focus, 0.30, 1.52);

				float safe_fade = 1.0 - smoothstep(safe_r * 0.84, safe_r, theta);
				float ch = 0.0;
				if (u < 2.08) {
					float u2p = u * u;
					float u4p = u2p * u2p;
					float simple_prof = 1.0 - u2p * (0.52 + 0.48 * u);
					float complex_prof = 1.0 - u4p * (0.34 + 0.66 * u2p);
					float bowl_prof = mix(simple_prof, complex_prof, complex_k);
					float depth_k = mix(0.76, 0.39, age) * (tier == 0 ? 0.92 : 1.0);
					float bowl = u < 1.0 ? -bowl_prof * depth_k : 0.0;

					// Sharp asymmetric rim crest: steep inner scarp + rougher wider outer slope (never a puffy Gaussian donut)
					float rim_in = mix(0.056, 0.15, age) * mix(1.24, 0.86, clamp(rim_arc, 0.22, 1.25));
					float rim_out = mix(0.24, 0.39, age) * mix(1.14, 0.90, clamp(rim_arc, 0.22, 1.25));
					float du = u - 1.0;
					float uc = du < 0.0 ? (du / rim_in) : (du / rim_out);
					float crest_s = mix(0.026, 0.24, age);
					float rim_prof = exp(-sqrt(uc * uc + crest_s) + sqrt(crest_s));
					float rim_fade = 1.0 - smoothstep(1.36, 1.96, u);
					float rim_h = rim_prof * mix(0.44, 0.20, age) * rim_arc * rim_serr * rim_fade;

					// Patchy, discontinuous angular wall-slump terrace blocks (never a continuous uniform ring)
					float t_shift1 = (sc_n - 0.5) * 0.14 + (ice_f.w - 0.5) * 0.08;
					float t_shift2 = (ch_n - 0.5) * 0.11 - (ice_f.w - 0.5) * 0.08;
					float tb1 = smoothstep(0.46, 0.74, wvn3(vec3(u2 * 2.4, hh(c + 61.7 + off) * 31.0)) * 0.64 + ice_f.w * 0.36);
					float tb2 = smoothstep(0.48, 0.78, wvn3(vec3(u2 * 3.5 + vec2(4.3, -2.1), hh(c + 63.9 + off) * 37.0)) * 0.60 + (1.0 - ice_f.w) * 0.40);
					float du1 = u - (0.66 + t_shift1);
					float ut1 = du1 < 0.0 ? (du1 / 0.032) : (du1 / 0.086);
					float du2 = u - (0.83 + t_shift2);
					float ut2 = du2 < 0.0 ? (du2 / 0.028) : (du2 / 0.070);
					float s_t = sqrt(0.065);
					float terrace = (exp(-sqrt(ut1 * ut1 + 0.065) + s_t) * tb1 * 0.120
						+ exp(-sqrt(ut2 * ut2 + 0.065) + s_t) * tb2 * 0.105)
						* complex_k * mix(1.0, 0.55, age) * (0.48 + 0.52 * rim_arc) * (0.60 + 0.70 * ice_f.y);

					// Crisp radial inner-wall gullies, chutes, and protruding icy spurs
					float wall_band = smoothstep(0.52, 0.76, u) * (1.0 - smoothstep(0.96, 1.05, u));
					float wall_gully = wall_band * ((ch_ridge - 0.44) * 0.68 + (ice_f.z - 0.46) * 0.45) * mix(0.095, 0.042, age) * (0.45 + 0.55 * complex_k);

					// Uneven fractured hummocky ice-rubble crater floor (pure 3D world-space noise, zero center pinch)
					float floor_mask = 1.0 - smoothstep(0.44, 0.76, u);
					float rubble = (ice_f.y - 0.46) * 0.55 + (ice_f.z - 0.46) * 0.42 + (ice_f.w - 0.50) * 0.38;
					float floor_h = floor_mask * rubble * mix(0.098, 0.058, age) * (0.48 + 0.52 * complex_k);

					// Fractured multi-knoll central peak cluster + broken inner peak-ring arcs on largest basins (zero u2 at center)
					float pk_size = smoothstep(0.28, 0.82, size);
					float peak = 0.0;
					if (pk_size > 0.01 && u < 0.72) {
						vec2 ev_n = ev / max(r, 1e-5);
						vec2 pk_off = vec2(hh(c + 67.1 + off) - 0.5, hh(c + 69.3 + off) - 0.5) * 0.16;
						vec2 pk_perp = vec2(-pk_off.y, pk_off.x);
						vec2 pk_off2 = -pk_off * 1.15 + pk_perp * 0.65;
						vec2 pk_off3 = pk_off * 0.55 - pk_perp * 0.95;
						float up1 = length(ev_n - pk_off) / mix(0.15, 0.23, age);
						float up2 = length(ev_n - pk_off2) / mix(0.10, 0.16, age);
						float up3 = length(ev_n - pk_off3) / mix(0.09, 0.14, age);
						float knoll = clamp(0.28 + ice_f.y * 0.86 + ice_f.z * 0.54, 0.12, 1.52);
						float s_pk = sqrt(0.075);
						float pk_core = max(
							exp(-sqrt(up1 * up1 + 0.075) + s_pk),
							max(
								exp(-sqrt(up2 * up2 + 0.075) + s_pk) * 0.72,
								exp(-sqrt(up3 * up3 + 0.075) + s_pk) * 0.56
							)
						);
						peak = pk_core * knoll * mix(0.26, 0.16, age) * pk_size;
						float ring_k = tier == 0 ? smoothstep(0.40, 0.86, size) : (smoothstep(0.74, 0.96, size) * 0.58);
						if (ring_k > 0.01) {
							float ur = (u - (0.41 + (sc_n - 0.5) * 0.09)) / 0.048;
							float r_arc = smoothstep(0.46, 0.76, wvn3(vec3(u2 * 2.8 + vec2(9.1, -5.3), hh(c + 71.7 + off) * 41.0)) * 0.58 + ice_f.y * 0.42);
							float s_pr = sqrt(0.085);
							peak += exp(-sqrt(ur * ur + 0.085) + s_pr) * r_arc * (0.48 + 0.82 * ice_f.z) * 0.105 * ring_k;
						}
						peak *= (1.0 - smoothstep(0.60, 0.72, u));
					}

					ch = (bowl + rim_h + terrace + wall_gully + floor_h + peak) * safe_fade;

					float rr_val = (rim_prof * rim_fade * 0.58 + wall_band * 0.38 + floor_mask * 0.25 * complex_k) * mix(0.95, 0.35, age) * safe_fade;
					rim_rough = max(rim_rough, rr_val);
				}

				// Outer braided asymmetric radial ejecta lobes, hummock apron, secondary micro-pits, and bright fresh frost streaks
				float apron_k = (1.0 - smoothstep(0.26, 0.86, age)) * (tier == 2 ? 0.28 : (0.55 + 0.45 * complex_k));
				if (apron_k > 0.01 && u > 0.94 && u < 2.02) {
					float ej_phi = hh(c + 51.3 + off) * 6.2831853;
					vec2 ej_dir = vec2(cos(ej_phi), sin(ej_phi));
					float asym = 0.30 + 0.70 * smoothstep(-0.35, 0.85, dot(u2, ej_dir));
					float f_ej1 = clamp(r * 52.0, 2.2, 5.2);
					float f_ej2 = clamp(r * 98.0, 3.8, 8.8);
					float tw = (ice_f.w - 0.5) * 0.34 * max(u - 0.96, 0.0);
					vec2 u2_br = normalize(u2 + vec2(-u2.y, u2.x) * tw);
					float ray_n1 = wvn3(vec3(u2_br * f_ej1, hh(c + 53.7 + off) * 37.0 + u * 0.52));
					float ray_n2 = wvn3(vec3(u2_br * f_ej2, hh(c + 55.9 + off) * 47.0 + u * 0.78));
					float ray_r1 = ice_ridge(ray_n1, 0.036);
					float ray_r2 = ice_ridge(ray_n2, 0.042);
					float lobe_gate = smoothstep(0.32, 0.76, ray_n1 * 0.58 + ice_f.w * 0.42);
					float ej_env = smoothstep(0.94, 1.12, u) * (1.0 - smoothstep(1.22, 1.72 + lobe_gate * 0.28, u));
					float braid = (ray_r1 * 0.50 + ray_r2 * 0.25 + ice_f.y * 0.25 - 0.44) * lobe_gate;
					float collar_hummock = (ice_f.y - 0.46) * 0.45 + (ice_f.z - 0.46) * 0.35;
					float sec_pit = -smoothstep(0.76, 0.92, ice_f.z * (0.45 + 0.55 * ray_n2)) * 0.040 * smoothstep(1.08, 1.26, u) * lobe_gate;
					ch += ((braid * 0.056 * asym + collar_hummock * 0.036) * apron_k * (0.50 + 0.50 * rim_arc) + sec_pit * apron_k) * ej_env * safe_fade;

					float fresh_ej = (tier == 1 ? 1.0 : (tier == 2 ? 0.52 : 0.42)) * (1.0 - smoothstep(0.10, 0.46, age));
					if (fresh_ej > 0.01) {
						float fine_streak = smoothstep(0.48, 0.88, ray_r1 * 0.55 + ray_r2 * 0.45) * (0.45 + 0.55 * lobe_gate);
						float lobe_margin = smoothstep(0.38, 0.74, ray_n1) * (1.0 - smoothstep(1.14, 1.56 + ray_r1 * 0.42, u));
						float ray_body = max(lobe_margin * 0.36, fine_streak * (1.0 - smoothstep(1.22, 2.02, u)));
						float ej = fresh_ej * asym * ray_body * smoothstep(0.94, 1.07, u) * safe_fade;
						ejecta += ej;
						ch += ej * 0.038;
					}
				}

				// Subtle broken concentric stress micro-grooves around larger complex basins
				float basin_stress = (tier == 0 ? 1.0 : smoothstep(0.55, 0.92, size) * 0.65) * (1.0 - age * 0.40);
				if (basin_stress > 0.01 && u > 1.08 && u < 1.82) {
					float stress_env = smoothstep(1.08, 1.20, u) * (1.0 - smoothstep(1.58, 1.82, u));
					float conc = ice_ridge(fract(u * 4.2 + (ice_f.x - 0.5) * 0.45 + hh(c + 73.1 + off)), 0.028);
					float arc_gate = smoothstep(0.48, 0.78, ice_f.w * 0.65 + sc_n * 0.35);
					ch += -smoothstep(0.68, 0.92, conc) * arc_gate * 0.042 * basin_stress * stress_env * safe_fade;
				}

				float tier_w = tier == 0 ? 1.05 : (tier == 1 ? 1.02 : 0.58);
				float fresh_w = 1.0 - smoothstep(0.24, 0.56, age);
				h_old += ch * tier_w * (1.0 - fresh_w);
				h_young += ch * tier_w * fresh_w;
			}
		}
	}
}
// turn v about the unit axis k by a (Rodrigues)
vec3 about(vec3 v, vec3 k, float a) { return v * cos(a) + cross(k, v) * sin(a) + k * dot(k, v) * (1.0 - cos(a)); }

void fragment() {
	vec2 px = vec2(UV.x * full_size.x, strip_y0 + UV.y * strip_h);
	vec3 d = dir_of(px / full_size);
	vec3 q = d + seed * 0.37;
	vec3 alb = ca;
	float ocean = 0.0;
	float cloud = 0.0;
	float lights = 0.0;
	float relief = 0.5;
	float lava = 0.0;
	if (kind == 0 || kind == 1) {
		// banded giants: belts and zones bent by turbulence at two scales, festoons and long streaks along the flow,
		// eddies at the band edges, one great storm and a few white ovals
		float g = kind == 0 ? 1.0 : 0.45;
		vec3 w1 = vec3(fb(q * 2.2, 4), fb(q * 2.2 + 7.0, 4), 0.0) - 0.5;
		vec3 w2 = vec3(fb(vec3(d.x * 6.0, d.y * 18.0, d.z * 6.0) + 11.0, 4), 0.0, 0.0) - 0.5;
		float latw = d.y + (w1.x * 0.09 + w2.x * 0.035) * g;
		float belts = 0.5 + 0.5 * sin(latw * (kind == 0 ? 15.0 : 8.0) + fb(vec3(latw * 3.0, seed, 0.0), 3) * 5.0);
		float stream = fb(vec3(d.x * 3.0, latw * 55.0, d.z * 3.0) + w1 * 2.0 + seed, 5);
		float fest = fb(vec3(d.x * 9.0, latw * 120.0, d.z * 9.0) + w2 * 3.0, 3);
		float t = clamp(belts * 0.75 + (stream - 0.5) * 0.55 * g + (fest - 0.5) * 0.25 * g + 0.1, 0.0, 1.0);
		alb = t < 0.5 ? mix(cb, ca, t * 2.0) : mix(ca, cc, (t - 0.5) * 2.0);
		alb *= 0.9 + 0.2 * fb(q * 5.0 + 3.0, 3);
		float storm_relief = 0.0;
		for (int i = 0; i < 5; i++) {
			vec3 sc = normalize(vec3(hh(vec3(float(i), seed, 1.0)) - 0.5, (hh(vec3(float(i), seed, 2.0)) - 0.5) * 1.1, hh(vec3(float(i), seed, 3.0)) - 0.5));
			float sr = i == 0 ? 0.13 : 0.025 + 0.03 * hh(vec3(float(i), seed, 4.0));
			vec3 e1 = normalize(cross(vec3(0.0, 1.0, 0.0), sc));
			vec3 e2 = cross(sc, e1);
			vec2 sq = vec2(dot(d, e1) / 2.0, dot(d, e2)) / sr;
			float sd = length(sq);
			if (i == 0 && dot(d, sc) > 0.0 && sd < 2.6) {
				// Issue 3136 (Ryan, Dec 6: "a weird red blob on the planet ... doesnt show up well"): the great storm was
				// one flat rust oval. Now it is a vortex: spiral cloud lanes wound round a darker eye, a pale collar of
				// fast cloud where the belts are torn round it, a turbulent wake trailing down the band, and a raised
				// swirl in the relief so the planet's own light shades it. Its colour comes from the belts, warmed.
				float wob = fb(vec3(sq * 0.9, seed + 3.0), 3) - 0.5;
				float sdw = sd * (1.0 + wob * 0.35);
				float ang = atan(sq.y, sq.x);
				float sw = ang + sdw * 1.4;
				float lanes = 0.5 + 0.5 * sin(sdw * 11.0 - ang + fb(vec3(cos(sw) * sdw, sin(sw) * sdw, seed) * 2.6, 4) * 5.0);
				float curl = fb(vec3(cos(sw) * sdw, sin(sw) * sdw, 7.0) * 4.0, 5);
				float inside = 1.0 - smoothstep(0.7, 1.08, sdw);
				float eye = 1.0 - smoothstep(0.0, 0.42, sdw);
				vec3 warm = kind == 0 ? mix(mix(cb, ca, 0.35), vec3(0.62, 0.34, 0.22), 0.55) : mix(cb, ca, 0.3) * 0.85;
				vec3 deep = warm * vec3(0.62, 0.55, 0.52);
				vec3 hi = mix(warm, cc, 0.45);
				vec3 scol = mix(deep, hi, lanes * 0.7 + (curl - 0.5) * 0.6);
				scol = mix(scol, deep * 0.85, eye * 0.6);
				alb = mix(alb, clamp(scol, vec3(0.0), vec3(0.88)), inside * (kind == 0 ? 0.92 : 0.6));
				// the pale collar: torn belt cloud whipped round the rim
				float cr = (sdw - 1.12) / 0.16;
				float collar = exp(-(cr * cr)) * (0.55 + 0.45 * curl);
				alb = mix(alb, mix(cc, vec3(0.9, 0.88, 0.84), 0.4), collar * 0.55);
				// the wake: eddies trailing downstream along the band, fading with distance
				float down = smoothstep(0.6, 1.4, sq.x) * (1.0 - smoothstep(1.4, 2.6, sq.x)) * (1.0 - smoothstep(0.3, 0.9, abs(sq.y)));
				float eddy = fb(vec3(sq.x * 3.0, sq.y * 7.0, seed + 5.0) + curl, 4);
				alb = mix(alb, mix(cb, cc, eddy), down * 0.45);
				storm_relief = inside * ((lanes - 0.5) * 0.18 + (curl - 0.5) * 0.12 + 0.06 * (1.0 - eye)) + collar * 0.05 + down * (eddy - 0.5) * 0.1;
			} else if (i > 0 && dot(d, sc) > 0.0 && sd < 1.8) {
				float sw = atan(sq.y, sq.x) + sd * 2.5;
				float curl = fb(vec3(cos(sw) * sd, sin(sw) * sd, float(i)) * 3.0, 4);
				vec3 scol = mix(cc, vec3(0.86, 0.88, 0.90), 0.5);
				float inside = (1.0 - smoothstep(0.75, 1.15, sd));
				alb = mix(alb, min(scol * (0.8 + 0.2 * curl), vec3(0.90)), inside * (kind == 0 ? 0.9 : 0.55));
				alb = mix(alb, mix(cb, ca, 0.35), (1.0 - smoothstep(1.1, 1.6, sd)) * (1.0 - inside) * 0.35 * curl);
			}
		}
		relief = 0.5 + (stream - 0.5) * 0.4 + storm_relief;
	} else if (kind == 2) {
		// terran (issue 1765): continents from warped noise with ridged mountain chains, shelf seas that step from a lit
		// teal coast to a deep blue (never black) ocean, ice caps, deserts by latitude, and cloud bands wound into
		// cyclones with fine wisps at their edges
		vec3 w = vec3(fb(q * 1.2, 4), fb(q * 1.2 + 5.0, 4), fb(q * 1.2 + 9.0, 4)) - 0.5;
		float h = fb(q * 1.5 + w * 1.4, 7) + rg(q * 3.0 + w, 4) * 0.12 - 0.06;
		h += (fb(q * 22.0 + w * 4.0, 4) - 0.5) * 0.035;   // fine bays, capes and islands along every coast
		float sea = 0.48;   // a little more land in view (Ryan, Nov 24: terran needs more work)
		float lat = abs(d.y);
		if (h < sea) {
			float dep = clamp((sea - h) * 5.0, 0.0, 1.0);
			vec3 shelf = vec3(0.07, 0.22, 0.25);
			vec3 mid = vec3(0.035, 0.11, 0.19);
			vec3 deep = max(cb, vec3(0.018, 0.05, 0.11));
			alb = mix(shelf, mid, smoothstep(0.0, 0.14, dep));
			alb = mix(alb, deep, smoothstep(0.14, 0.65, dep));
			alb *= 0.9 + 0.2 * fb(q * 16.0 + w * 2.0, 3);
			ocean = 1.0;
			relief = 0.45 - dep * 0.12;   // meets the land's height at the coast: no step (issue 1939)
		} else {
			float e = clamp((h - sea) * 4.0, 0.0, 1.0);
			float dry = smoothstep(0.45, 0.62, fb(q * 2.2 + 3.0 + w, 4)) * (1.0 - smoothstep(0.55, 0.8, lat));
			// Issue 1939 (Neon): the land read as smooth airbrushed fills. Wet lowlands carry dark forest, drier ground
			// grass and steppe, dry belts sand and ochre; every tone is broken by grain at three finer scales
			float moist = fb(q * 3.1 + w * 1.5 + 27.0, 5) + (fb(q * 11.0 + w * 3.0 + 29.0, 4) - 0.5) * 0.5;
			float grain = fb(q * 14.0 + w * 2.0, 5) * 0.6 + fb(q * 48.0 + w * 3.0, 4) * 0.4;
			vec3 grass = ca * (0.85 + 0.3 * fb(q * 7.0 + 1.0, 4));
			vec3 forest = ca * vec3(0.42, 0.58, 0.42);
			float gk = 1.0 + (grain - 0.5) * 1.3;
			vec3 green = mix(grass, forest, smoothstep(0.48, 0.68, moist)) * gk;
			// bare brown uplands between the forests and the high rock
			green = mix(green, mix(ca, cc, 0.35) * vec3(0.78, 0.66, 0.5) * gk, smoothstep(0.42, 0.66, fb(q * 6.0 + w * 2.0 + 53.0, 5)) * 0.7);
			vec3 steppe = mix(ca, cc, 0.55) * vec3(1.0, 0.92, 0.8);
			vec3 sand = mix(cc, cc * vec3(1.06, 0.86, 0.66), smoothstep(0.4, 0.7, fb(q * 5.0 + 37.0, 4))) * gk;
			alb = mix(green, steppe, smoothstep(0.35, 0.7, dry) * 0.6);
			alb = mix(alb, sand, smoothstep(0.55, 0.9, dry));
			// mountain chains: sharp ridges that rise with the land, rock then snow on the highest crests
			float ridge = (rg(q * 6.0 + w * 2.5, 6) * 0.75 + rg(q * 2.6 + w * 1.5 + 91.0, 5) * 0.5) * smoothstep(0.02, 0.3, e);
			alb = mix(alb, vec3(0.31, 0.28, 0.25), smoothstep(0.3, 0.8, e) * 0.75);
			alb = mix(alb, vec3(0.4, 0.36, 0.31) * gk, smoothstep(0.28, 0.65, ridge) * 0.75);   // bare rock on the crests
			alb *= 1.0 - ridge * 0.3;
			alb = mix(alb, vec3(0.86, 0.87, 0.88), smoothstep(0.62, 0.85, e * 0.55 + ridge * 0.6) * 0.85);
			// a pale rim of beach and shallows along every coast
			alb = mix(alb, cc * 1.05, (1.0 - smoothstep(0.0, 0.012, h - sea)) * 0.5);
			// fine hills and valleys in the relief too, so raking light finds ground everywhere, not only on the ridges
			relief = 0.45 + e * 0.3 + ridge * 0.3 + (grain - 0.5) * 0.2 * smoothstep(0.0, 0.03, h - sea);
			// cities: soft connected metropolitan basins and coastal arterial sprawl (continuous multi-scale field, no quantized static dots)
			float coast = 1.0 - smoothstep(0.0, 0.075, h - sea);
			float lowland = 1.0 - smoothstep(0.22, 0.58, e);
			float lat_band = 1.0 - smoothstep(0.52, 0.74, lat);
			float habitable = (0.32 * lowland + 0.68 * coast) * lowland * lat_band;
			vec3 uw = vec3(fb(q * 3.2 + 13.0, 3), fb(q * 3.2 + 29.0, 3), fb(q * 3.2 + 47.0, 3)) - 0.5;
			float basin_raw = fb(q * 5.0 + uw * 0.9 + 2.0, 4);
			float basin = smoothstep(0.44, 0.62, basin_raw);
			float artery_ridge = 1.0 - abs(fb(q * 10.5 + uw * 1.1 + 7.0, 4) * 2.0 - 0.94);
			float artery = smoothstep(0.84, 0.985, artery_ridge) * smoothstep(0.38, 0.56, basin_raw);
			float core_med = smoothstep(0.46, 0.64, fb(q * 14.0 + uw * 0.7 + 19.0, 4));
			float core_fine = smoothstep(0.36, 0.58, fb(q * 28.0 + uw * 0.5 + 37.0, 3));
			lights = clamp(habitable * (basin * 0.30 + artery * 0.40 + basin * core_med * (0.45 + 0.55 * core_fine) * 0.95), 0.0, 1.0);
		}
		// Latitude in radians keeps the cap's edge soft instead of pinching at the poles.
		float ice = smoothstep(1.05, 1.40, asin(clamp(lat, 0.0, 1.0)) + (fb(q * 6.0, 3) - 0.5) * 0.1);
		alb = mix(alb, vec3(0.8, 0.83, 0.86), ice);
		ocean *= 1.0 - ice;
		// clouds: a few cyclones wind the band field round their eyes; fine streaks fray the edges
		vec3 dc = d;
		for (int i = 0; i < 4; i++) {
			vec3 cp = normalize(vec3(hh(vec3(float(i), seed, 11.0)) - 0.5, (hh(vec3(float(i), seed, 12.0)) - 0.5) * 1.2, hh(vec3(float(i), seed, 13.0)) - 0.5));
			float cr = 0.12 + 0.1 * hh(vec3(float(i), seed, 14.0));
			float dd = acos(clamp(dot(d, cp), -1.0, 1.0)) / cr;
			float turn = (cp.y >= 0.0 ? 1.0 : -1.0) * 3.2 * exp(-dd * dd) * smoothstep(0.0, 0.3, dd);
			dc = about(dc, cp, turn);
		}
		vec3 cw = vec3(fb(q * 2.0 + 13.0, 3), fb(q * 2.0 + 17.0, 3), 0.0) - 0.5;
		float big = fb(vec3(dc.x * 3.0, dc.y * 10.0, dc.z * 3.0) + cw * 2.5 + 19.0, 6);
		float fine = fb(vec3(dc.x * 12.0, dc.y * 40.0, dc.z * 12.0) + cw * 4.0 + 23.0, 6);
		cloud = smoothstep(0.5, 0.72, big + (fine - 0.5) * 0.6) * 0.85;
		cloud *= smoothstep(0.3, 0.55, fine + 0.12);
		cloud = max(cloud, smoothstep(0.62, 0.8, fine) * 0.3 * smoothstep(0.36, 0.5, big));
		// fields of small fair-weather cumulus between the big decks, so open sky is not empty (Nov 24)
		float cum = smoothstep(0.56, 0.74, fb(vec3(dc.x * 90.0, dc.y * 90.0, dc.z * 90.0) + cw * 3.0 + 37.0, 4));
		cloud = max(cloud, cum * 0.45 * smoothstep(0.5, 0.62, fb(q * 4.0 + 43.0, 4)) * smoothstep(0.2, 0.45, big) * (1.0 - smoothstep(0.62, 0.8, lat)));
		// Ryan (Nov 24): more cloud detail. Puffy cells break up the inside of every cloud deck
		float puff = fb(vec3(dc.x * 30.0, dc.y * 60.0, dc.z * 30.0) + cw * 5.0 + 29.0, 5);
		cloud *= 0.72 + 0.4 * smoothstep(0.3, 0.7, puff);
	} else if (kind == 3) {
		// volcanic desert (issue 1765): ash plains, dark basalt flow lobes, canyon networks with fine ridged grit, and
		// lava lakes in the low basins
		vec3 w = vec3(fb(q * 1.5, 4), fb(q * 1.5 + 5.0, 4), 0.0) - 0.5;
		float h = fb(q * 2.0 + w, 7);
		float can = rg(q * 4.0 + w * 2.0, 6);
		float fine = rg(q * 18.0 + w * 3.0, 4);
		float grit = fb(q * 40.0, 3);
		alb = mix(cb, ca, smoothstep(0.35, 0.65, h));
		alb = mix(alb, cc, smoothstep(0.7, 0.9, fb(q * 6.0 + 2.0, 3)) * 0.5);
		// Wave 0 (Nov 23): basalt flows with crisp edges (they blurred into a haze at the battle camera)
		float flow = smoothstep(0.535, 0.55, fb(q * 3.5 + w * 1.5 + 40.0, 7) + (fb(q * 30.0, 3) - 0.5) * 0.04);   // ragged lobe edges
		// basalt with its own rough grain and a lighter weathered skin in places, not a flat black fill (issue 1939)
		vec3 basalt = cb * (0.75 + 0.7 * fb(q * 26.0 + w * 2.0 + 71.0, 5)) * mix(1.0, 1.6, smoothstep(0.5, 0.8, fb(q * 5.0 + 83.0, 4)));
		alb = mix(alb, basalt, flow * 0.85);
		alb *= mix(0.62, 1.0, (1.0 - smoothstep(0.6, 0.85, can)));
		alb *= (0.85 + 0.25 * grit) * (1.0 - smoothstep(0.7, 0.95, fine) * 0.3);
		// Ryan (Nov 23): no crack lines. The glow is shaped by the land: lava lakes in the lowest basins, short channels
		// feeding them along the canyon floors just above, and dark cooled crust around both
		float low = 1.0 - smoothstep(0.31, 0.41, h);
		float lake = 1.0 - smoothstep(0.27, 0.32, h);
		float chan = smoothstep(0.8, 0.93, can) * (1.0 - smoothstep(0.33, 0.43, h));
		alb *= 1.0 - low * 0.45;
		alb = mix(alb, cb * 0.4, lake * 0.85);
		// a lake glows brightest at its deepest point, under a broken skin of cooling crust
		float deep = 1.0 - smoothstep(0.2, 0.32, h);
		float crust = smoothstep(0.42, 0.62, fb(q * 34.0 + 3.0, 4));
		// Issue 1939 (Neon): the ash and basalt read as flat two-tone camo. Mineral staining around the basins (sulfur
		// ochre and rust), small impact pits on the old ash, and the grit and the raised flow lobes now in the relief, so
		// raking light finds every rim
		float apron = low * (1.0 - lake) * smoothstep(0.42, 0.68, fb(q * 8.0 + 17.0, 4));
		alb = mix(alb, vec3(0.74, 0.5, 0.26), apron * 0.4);
		float rust = smoothstep(0.55, 0.75, fb(q * 4.0 + w * 2.0 + 61.0, 5)) * (1.0 - flow) * (1.0 - low);
		alb = mix(alb, vec3(0.5, 0.3, 0.19), rust * 0.35);
		float pits = craters(d, 46.0, 0.07) * 0.6 * (1.0 - flow) * (1.0 - low);
		alb *= 1.0 + pits * 0.3;
		relief = clamp(h * 0.6 + (1.0 - can) * 0.25 + fine * 0.15 + (grit - 0.5) * 0.12 + flow * 0.05 + pits * 0.12 - lake * 0.05, 0.0, 1.0);
		lava = max(lake * deep * (1.0 - crust * 0.75), chan * 0.45);
		cloud = smoothstep(0.7, 0.86, fb(q * 3.0 + 9.0 + w, 4)) * 0.15;
	} else if (kind == 4) {
		// barren cratered (issue 1765): highlands and dark maria, four sizes of crater with central peaks, bright young
		// rays and strong tone breaks, so it reads as hard rock in raking light rather than a grey ball
		float m = smoothstep(0.45, 0.6, fb(q * 1.3, 4));
		float ray = 0.0;
		float cr = craters_r(d, 5.0, 0.5, ray) + craters_r(d, 13.0, 0.6, ray) * 0.6 + craters(d, 34.0, 0.65) * 0.35 + craters(d, 90.0, 0.7) * 0.18;
		alb = mix(ca, cb, m * 0.85) * (0.8 + 0.35 * fb(q * 12.0, 4));
		// Issue 3096 r3 (Neon r2: moon craters read soft at backdrop size): firmer rims. A moon is under 200 px on screen,
		// so the shading the sun throws off each rim, not more texels, is what reads as sharp.
		alb *= 1.0 + cr * 0.45;
		alb = mix(alb, cc * 1.05, clamp(ray, 0.0, 1.0) * 0.45);
		relief = 0.5 + cr * 0.42 - m * 0.05;
	} else {
		// ice world (issue 1765): bright glacial plains with faint wide bands of older ice, blue-grey chaos terrain of broken blocks, fine fractures, a few craters, and a glossy
		// sheen for the sun to catch
		float base = fb(q * 3.0, 5);
		alb = ca * (0.88 + 0.16 * base);
		alb = mix(alb, mix(ca, cb, 0.3), smoothstep(0.42, 0.7, fb(q * 1.6 + 21.0, 4)) * 0.55);
		// Ryan (Nov 23): no crack lines. Faint wide bands of bluer, older ice instead, soft edged and much broader
		// than a line, over frosted ground
		float band = smoothstep(0.6, 0.85, 1.0 - abs(fb(q * 0.9 + 13.0, 4) * 2.0 - 1.0));
		alb *= 0.94 + 0.1 * fb(q * 26.0, 3);
		alb = mix(alb, mix(ca, cc, 0.4), band * 0.5);
		float chaos = smoothstep(0.6, 0.7, fb(q * 2.2 + 31.0, 4));
		float blocks = rg(q * 22.0, 3);
		alb = mix(alb, mix(cc * 0.85, cb * 0.85, smoothstep(0.55, 0.85, blocks)), chaos * 0.7);
		float frac = rg(q * 9.0 + 4.0, 4);
		alb = mix(alb, cc, smoothstep(0.86, 0.96, frac) * 0.45);
		// Issue 3458 (Neon run 3): smooth glacial plains, sinuous tectonic ice grooves/sulci crossing older eroded rims,
		// and power-law irregular crater hierarchy (ancient relaxed basins, mixed-age medium craters with asymmetric
		// frosty ejecta, and clustered micro-impacts), keeping the Nov 23 frosted palette, bands, chaos blocks and sheen.
		float plains = smoothstep(0.57, 0.71, fb(q * 1.45 + 47.0, 4));
		alb = mix(alb, mix(ca, cc, 0.14) * (0.95 + 0.06 * base), plains * 0.32 * (1.0 - chaos));
		// Sinuous planetary ice rifts / double-ridge grooves (Europa/Ganymede sulci): zero-crossing of warped fBm always
		// reaches 1.0 along continuous curved fault arcs so sculpted troughs and flanking frost ridges read cleanly in
		// relief without painting dark crack lines; the independent belt envelope opens closed contours into natural arcs.
		vec3 qw = q + (vec3(fb(q * 1.8 + 19.0, 3), fb(q * 1.8 + 37.0, 3), fb(q * 1.8 + 53.0, 3)) - 0.5) * 0.26;
		float rv1 = 1.0 - abs(fb(qw * 2.3 + 11.0, 3) * 2.0 - 1.0);
		float rv2 = 1.0 - abs(fb(qw * 4.5 + 29.0, 3) * 2.0 - 1.0);
		float rift_env = smoothstep(0.36, 0.68, fb(q * 1.6 + 71.0, 3));
		float rift_k = 0.12 + 0.88 * rift_env;
		float rift_trough = (smoothstep(0.92, 0.992, rv1) * 0.85 + smoothstep(0.935, 0.995, rv2) * 0.48) * rift_k;
		float rift_ridge = (smoothstep(0.83, 0.925, rv1) * (1.0 - smoothstep(0.925, 0.985, rv1)) * 0.70 + smoothstep(0.86, 0.94, rv2) * (1.0 - smoothstep(0.94, 0.99, rv2)) * 0.36) * rift_k;
		float frac_groove = smoothstep(0.76, 0.90, frac);
		alb = mix(alb, mix(cc * 0.92, ca * 0.88, 0.45), clamp(rift_trough * 0.24, 0.0, 0.26));
		alb = mix(alb, mix(ca * 1.04, vec3(0.92, 0.95, 0.98), 0.35), clamp(rift_ridge * 0.22, 0.0, 0.22));
		// Domain-warped, multi-rotated isotropic 3D fracture signals shared across all crater tiers (zero grid waffle)
		vec3 qf1 = OCT_ROT * q;
		vec3 qf2 = OCT_ROT * qf1;
		vec3 qf3 = OCT_ROT * qf2;
		vec3 fw = vec3(wvn3(qf1 * 18.0 + 5.3), wvn3(qf2 * 18.0 + 19.7), wvn3(qf3 * 18.0 + 37.1)) - 0.5;
		vec3 fw2 = OCT_ROT * fw;
		vec3 fw3 = OCT_ROT * fw2;
		vec3 qfw1 = qf1 + fw * 0.032;
		vec3 qfw2 = qf2 + fw2 * 0.022;
		vec3 qfw3 = qf3 + fw3 * 0.015;
		float fn_med = wvn3(qfw1 * 32.0 + 13.7) * 0.65 + wvn3(qfw2 * 62.0 + 21.3) * 0.35;
		float fn_fine = wvn3(qfw2 * 64.0 + 29.3) * 0.60 + wvn3(qfw3 * 124.0 + 47.1) * 0.40;
		float fn_micro = wvn3(qfw3 * 118.0 + 61.7) * 0.55 + wvn3(qfw1 * 168.0 + 83.9) * 0.45;
		float fn_patch = wvn3(qfw1 * 48.0 + 71.9);
		vec4 ice_f = vec4(
			ice_ridge(fn_med, 0.028),
			ice_ridge(fn_fine, 0.030),
			ice_ridge(fn_micro, 0.036),
			fn_patch
		);
		float cr_old = 0.0;
		float cr_young = 0.0;
		float ej = 0.0;
		float rim_rough = 0.0;
		craters_ice_tier(d, ice_f, 4.2, 0.22, 0.0, 0, cr_old, cr_young, ej, rim_rough);
		craters_ice_tier(d, ice_f, 9.2, 0.48, 17.3, 1, cr_old, cr_young, ej, rim_rough);
		craters_ice_tier(d, ice_f, 23.0, 0.56, 41.9, 2, cr_old, cr_young, ej, rim_rough);
		float resurf = clamp(max(plains * 0.72, chaos * 0.85), 0.0, 1.0);
		float rift_cut = clamp(rift_trough * 1.15 + frac_groove * 0.35, 0.0, 1.0);
		float cr_old_mod = cr_old * (1.0 - resurf * 0.62) * (1.0 - rift_cut * 0.62);
		float young_mask = clamp(abs(cr_young) * 2.4, 0.0, 1.0);
		float rift_h = (-rift_trough * 0.13 + rift_ridge * 0.058 - frac_groove * 0.028) * (1.0 - young_mask * 0.85);
		// Fine icy hummock relief on ancient cratered crust, smoothed away on resurfaced glacial plains
		float crust_h = ((fb(q * 16.0 + 7.0, 3) - 0.5) * 0.040 + (ice_f.x - 0.46) * 0.014 + (ice_f.y - 0.46) * 0.010) * (1.0 - plains * 0.82);
		float cr_sum = cr_old_mod + cr_young;
		// Smooth C1 compression keeps deep overlapping crater-in-basin floors safely above 0.0 without flat clamping
		float cr = cr_sum / (1.0 + abs(cr_sum) * 0.20);
		alb *= 1.0 + clamp(cr, -0.75, 0.75) * 0.08;
		float frost_crest = smoothstep(0.14, 0.42, cr) * rim_rough;
		alb = mix(alb, mix(ca * 1.10, vec3(0.92, 0.95, 0.98), 0.38), clamp(frost_crest * 0.28, 0.0, 0.28));
		alb = mix(alb, mix(ca * 1.12, vec3(0.94, 0.96, 0.99), 0.45), clamp(ej, 0.0, 1.0) * 0.48);
		relief = 0.56 - band * 0.03 + (base - 0.5) * 0.18 * (1.0 - plains * 0.55) + crust_h - chaos * 0.1 + blocks * chaos * 0.12 + rift_h + cr * 0.42;
		ocean = 0.55 * (1.0 - band * 0.3) * (1.0 - chaos * 0.5) * (1.0 + plains * 0.18) * (1.0 - clamp(ej, 0.0, 1.0) * 0.48) * (1.0 - clamp(rim_rough, 0.0, 1.0) * 0.32);   // glossy sheen damped on broken frost/ejecta
	}
	vec4 o;
	if (pass_id == 2) {
		// the board planet's height: 16 bits, high byte in R, low in G (read as dot(rg, (65280, 255)) / 65535)
		float v = floor(clamp(relief, 0.0, 1.0) * 65535.0 + 0.5);
		float hi = floor(v / 256.0);
		COLOR = vec4(hi / 255.0, (v - hi * 256.0) / 255.0, 0.0, 1.0);
	} else {
		if (pass_id == 0) {
			// Recipes already describe sRGB albedo. The sphere's source_color sampler decodes it once.
			o = vec4(clamp(alb, 0.0, 1.0), ocean);
		} else {
			o = vec4(cloud, lights, clamp(relief, 0.0, 1.0), lava);
		}
		o.rgb += (hh(vec3(px, seed)) - 0.5) / 255.0;
		COLOR = o;
	}
}
"""

# The planet sphere, unshaded with its own lighting from the key light, so it sits in the scene's light without the
# scene's shadows or fog. Drawn far beyond the board.
const SPHERE := """
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;
// Issue 3096: anisotropic, so the full bake stays sharp across the foreshortened limb instead of dropping to the mip the
// squashed direction needs.
uniform sampler2D tex_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// Packed masks and relief are linear data, including the ocean mask in tex_a.a.
uniform sampler2D tex_b : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float has_tex = 0.0;
uniform vec3 flat_col = vec3(0.3);
uniform vec3 sun = vec3(0.45, 0.7, 0.55);     // toward the sun, world space
uniform vec3 sun_col = vec3(1.0, 0.95, 0.88);
uniform float light = 1.0;
uniform vec3 atmo = vec3(0.4, 0.6, 1.0);
uniform float atmo_k = 1.0;
uniform float spin = 0.004;
uniform vec3 tint = vec3(1.0);
uniform vec3 city = vec3(1.0, 0.72, 0.38);
uniform vec3 lava_col = vec3(1.0, 0.36, 0.08);
uniform vec4 ring = vec4(0.0);           // xyz ring normal (world), w on
uniform vec2 ring_r = vec2(1.3, 2.3);    // in planet radii
uniform float rough = 1.0;
varying vec3 vObj;
varying vec3 vW;
varying vec3 vC;
varying float vR;
void vertex() {
	vObj = VERTEX;
	vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vC = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vR = length(MODEL_MATRIX[0].xyz);
}
vec2 uv_of(vec3 d) {
	float v = acos(clamp(d.y, -1.0, 1.0)) / 3.14159265359;
	return vec2(atan(d.x, -d.z) / 6.28318530718 + 0.5, clamp(v, 0.002, 0.998));
}
// The uv's screen change worked out from the direction's, not taken from the uv: the longitude wrap jumps u from 1 to 0,
// so plain texture() would pick the smallest mip along that meridian and draw a seam. Issue 3096 (Neon r1 on PR 3099): the
// old single mip from the larger of the two screen steps threw the full bake away on any disc smaller than the map, and
// all of it at the limb; true per-axis gradients let the GPU pick the mip and filter anisotropically.
vec2 uv_step(vec3 d, vec3 dd) {
	float r2 = max(d.x * d.x + d.z * d.z, 1e-6);
	return vec2((d.x * dd.z - d.z * dd.x) / (r2 * 6.28318530718), -dd.y / (3.14159265359 * sqrt(r2)));
}
vec3 spun(vec3 d, float a) { float c = cos(a); float s = sin(a); return vec3(c * d.x + s * d.z, d.y, -s * d.x + c * d.z); }
void fragment() {
	vec3 n0 = normalize(vObj);
	vec3 N = normalize(vW - vC);
	vec3 L = normalize(sun);
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	vec3 ds = spun(n0, TIME * spin);
	vec3 ds_x = dFdx(ds);
	vec3 ds_y = dFdy(ds);
	vec2 gx = uv_step(ds, ds_x);
	vec2 gy = uv_step(ds, ds_y);
	vec3 alb = flat_col;
	vec4 b = vec4(0.0, 0.0, 0.5, 0.0);
	float ocean = 0.0;
	if (has_tex > 0.5) {
		vec4 a = textureGrad(tex_a, uv_of(ds), gx, gy);
		alb = a.rgb;
		ocean = a.a;
		b = textureGrad(tex_b, uv_of(ds), gx, gy);
	}
	alb *= tint;
	float ndl = dot(N, L);
	// relief: a cheap bump from the baked height, along the surface. The two height samples step along the local
	// tangent and bitangent (object space, before the texture spin), and the bumped normal tilts along the same two
	// directions taken to world space, so ridges light from the sun's side all round the planet (issue 1468; fixed
	// object X and Y steps flipped on the far half and vanished at the X poles)
	vec3 up_o = abs(n0.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 t_o = normalize(cross(up_o, n0));
	vec3 b_o = cross(n0, t_o);
	// Issue 3096: the step is one texel of the bake, never wider than the old fixed 0.003 rad (two texels of a 4K map,
	// which blurred every crater rim; one texel of a 2K moon, unchanged). Heights divide by the step, so a broad slope
	// lights the same as before and only the fine relief the old step skipped over comes through. Run 2 widened it to a
	// screen pixel on small discs, which averaged moon crater rims away (Neon r2: moons 2 to 11 percent softer).
	float texel = 6.28318530718 / float(textureSize(tex_b, 0).x);
	float hs = min(texel, 0.003);
	vec3 dsx = spun(normalize(n0 + t_o * hs), TIME * spin);
	vec3 dsy = spun(normalize(n0 + b_o * hs), TIME * spin);
	float slope = 0.003 / hs;
	float hx = has_tex > 0.5 ? (textureGrad(tex_b, uv_of(dsx), gx, gy).b - b.b) * slope : 0.0;
	float hy = has_tex > 0.5 ? (textureGrad(tex_b, uv_of(dsy), gx, gy).b - b.b) * slope : 0.0;
	mat3 m3 = mat3(MODEL_MATRIX[0].xyz, MODEL_MATRIX[1].xyz, MODEL_MATRIX[2].xyz);
	vec3 tx = normalize(m3 * t_o);
	tx = normalize(tx - N * dot(tx, N));
	vec3 ty = normalize(m3 * b_o);
	ty = normalize(ty - N * dot(ty, N) - tx * dot(ty, tx));
	vec3 Nb = normalize(N - (tx * hx + ty * hy) * 2.5 * rough * (1.0 - b.r));
	float lam = max(dot(Nb, L), 0.0);
	// the terminator softened by the atmosphere
	float wrap = atmo_k > 0.0 ? smoothstep(-0.12, 0.3, ndl) : smoothstep(-0.02, 0.12, ndl);
	float diff = mix(lam, wrap * lam + wrap * 0.04, 0.5);
	// cloud shadows on the ground: the clouds a little toward the sun
	float cs = 0.0;
	if (has_tex > 0.5 && b.r > 0.0) {
		vec3 dl = spun(normalize(n0 + (transpose(mat3(MODEL_MATRIX[0].xyz, MODEL_MATRIX[1].xyz, MODEL_MATRIX[2].xyz)) * L) / vR * 0.012), TIME * spin);
		cs = textureGrad(tex_b, uv_of(dl), gx, gy).r;
	}
	vec3 ground = alb * (1.0 - cs * 0.55);
	vec3 col = mix(ground, vec3(0.82, 0.85, 0.88), b.r) * diff * sun_col;
	// the sun's glint on water
	vec3 H = normalize(L + V);
	// issue 1765: a tight glint with a faint halo (the broad lobe read as a white blob on the sea)
	float gl = max(dot(N, H), 0.0);
	col += sun_col * ocean * (1.0 - b.r) * (pow(gl, 260.0) * 1.3 + pow(gl, 50.0) * 0.06) * smoothstep(0.0, 0.1, ndl);
	// ring shadow on the planet
	if (ring.w > 0.5) {
		vec3 rn = normalize(ring.xyz);
		float den = dot(L, rn);
		if (abs(den) > 1e-3) {
			float t = dot(vC - vW, rn) / den;
			if (t > 0.0) {
				float rr = length(vW + L * t - vC) / vR;
				float band = smoothstep(ring_r.x, ring_r.x + 0.08, rr) * (1.0 - smoothstep(ring_r.y - 0.15, ring_r.y, rr));
				col *= 1.0 - band * 0.6;
			}
		}
	}
	// night side: integrated metropolitan basins with atmospheric scatter, cloud occlusion, limb fade, and lava
	float night = (1.0 - smoothstep(-0.18, 0.08, ndl));
	float city_night = 1.0 - smoothstep(-0.24, 0.02, ndl);
	if (has_tex > 0.5 && city_night > 0.001) {
		float ndv = clamp(dot(N, V), 0.0, 1.0);
		float city_limb = smoothstep(0.10, 0.52, ndv);
		float halo_limb = smoothstep(0.05, 0.38, ndv);
		float city_blur = textureGrad(tex_b, uv_of(ds), gx * 4.0, gy * 4.0).g;
		float city_core = smoothstep(0.18, 0.88, b.g) * (1.0 - smoothstep(0.16, 0.68, b.r));
		float city_scatter = smoothstep(0.03, 0.52, max(b.g * 0.65, city_blur)) * (1.0 - smoothstep(0.42, 0.92, b.r) * 0.72);
		float cloud_diff = city_blur * smoothstep(0.14, 0.52, b.r) * (1.0 - smoothstep(0.55, 0.95, b.r)) * 0.34;
		vec3 glow_core = city * city_core * city_limb * 0.76;
		vec3 glow_halo = (city * vec3(0.84, 0.58, 0.37)) * (city_scatter * 0.32 + cloud_diff) * halo_limb;
		col += (glow_core + glow_halo) * city_night;
	}
	col += lava_col * b.a * (0.25 + night * 1.2);
	// the lit limb glows with the atmosphere
	float rim = pow(1.0 - clamp(dot(N, V), 0.0, 1.0), 3.0);
	col += atmo * atmo_k * rim * smoothstep(-0.25, 0.4, ndl) * 0.9;
	col = mix(col, atmo * diff * 0.6, atmo_k * rim * 0.35);
	ALBEDO = col * light;
}
"""

# The atmosphere's outer glow: a slightly larger shell, added, brightest just outside the limb on the lit side.
const ATMO := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_front, shadows_disabled, fog_disabled;
uniform vec3 atmo = vec3(0.4, 0.6, 1.0);
uniform vec3 sun = vec3(0.45, 0.7, 0.55);
uniform float k = 1.0;
uniform float shell = 1.04;
varying vec3 vW;
varying vec3 vC;
void vertex() { vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; vC = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz; }
void fragment() {
	vec3 N = normalize(vW - vC);
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	// back faces of the shell: the ray's closest approach to the centre, in shell radii, says how much air it crossed
	vec3 ro = CAMERA_POSITION_WORLD - vC;
	vec3 rd = -V;
	float R = length(vW - vC);
	float tc = -dot(ro, rd);
	float dmin = length(ro + rd * tc) / R;
	float inner = 1.0 / shell;
	float a = (1.0 - smoothstep(inner, 1.0, dmin));
	a = a * a * smoothstep(inner * 0.985, inner + 0.004, dmin);
	vec3 P = normalize(ro + rd * tc);
	float lit = smoothstep(-0.35, 0.5, dot(P, normalize(sun)));
	ALBEDO = atmo * a * lit * k * 1.4;
}
"""

const RING := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 sun = vec3(0.45, 0.7, 0.55);
uniform vec3 col_a = vec3(0.85, 0.78, 0.66);
uniform vec3 col_b = vec3(0.5, 0.42, 0.34);
uniform vec2 ring_r = vec2(1.3, 2.3);
uniform float seed = 0.0;
uniform float light = 1.0;
varying vec3 vL;
varying vec3 vW;
varying vec3 vC;
varying float vR;
void vertex() {
	vL = VERTEX;
	vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vC = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vR = length(MODEL_MATRIX[0].xyz);
}
float h1(float x) { return fract(sin(x * 127.1 + seed) * 43758.5453); }
float n1(float x) { float i = floor(x); float f = fract(x); f = f * f * (3.0 - 2.0 * f); return mix(h1(i), h1(i + 1.0), f); }
void fragment() {
	float r = length(vL.xz);
	float u = (r - ring_r.x) / (ring_r.y - ring_r.x);
	if (u < 0.0 || u > 1.0) { discard; }
	float dens = 0.0;
	float a = 1.0;
	float f = 4.0;
	for (int k = 0; k < 5; k++) { dens += n1(u * f + float(k) * 3.1) * a; a *= 0.55; f *= 2.3; }
	dens = clamp(dens / 1.9, 0.0, 1.0);
	dens *= smoothstep(0.0, 0.04, u) * (1.0 - smoothstep(0.94, 1.0, u));
	// a dark gap two thirds of the way out (Cassini-like) and a thin faint inner ring
	float ug = (u - 0.66) / 0.018;
	dens *= 1.0 - 0.9 * exp(-(ug * ug));
	dens *= mix(0.35, 1.0, smoothstep(0.08, 0.2, u));
	vec3 L = normalize(sun);
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	// Closest point on the ray toward the sun, in planet radii. On the lit
	// side the closest point is the ring itself, already outside the sphere.
	vec3 rel = vW - vC;
	float t = max(dot(-rel, L), 0.0);
	float dperp = length(rel + L * t) / vR;
	// Widen the penumbra downsun and keep some light in the umbra so the
	// shadow reads across the bands without looking like a cut in the ring.
	float penumbra = mix(0.23, 0.48, smoothstep(0.0, 2.0, t / vR));
	float sh = mix(0.38, 1.0, smoothstep(1.0 - penumbra, 1.0 + penumbra, dperp));
	vec3 c = mix(col_b, col_a, n1(u * 23.0 + 5.0));
	// lit from either side; brighter seen against the light (forward scattering)
	float fwd = pow(max(dot(-V, L), 0.0), 6.0);
	vec3 lit = c * (0.55 + 0.6 * fwd) * sh;
	ALBEDO = lit * light;
	ALPHA = dens * 0.85;
}
"""
