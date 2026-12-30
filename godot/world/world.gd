extends Node3D
const SKEEP := preload("res://render/shader_keep.gd")
# The battle world (API in godot/fx/API.md section 9). F4 feel pass rebuild (Ryan, Nov 1: "Background asteroids and
# imagery still needs a serious upgrade"), to the grand space-opera bar:
#   - the setting (world_sky.gd): the sector's region of space and the enemy faction pick the sky and the planet, so the
#     battles of one sector share them and each battle only turns the view a little;
#   - the sky: a ray-marched nebula baked on the GPU once per setting (world_bake.gd), pin-sharp stars per pixel, the
#     galaxy's band, the system's sun where the key light comes from;
#   - the system: a planet with atmosphere, clouds, night lights, rings and moons (world_planet.gd), placed beyond the
#     far side of the board where the default camera sees it;
#   - asteroids (world_rocks.gd, shapes from world/tools/rockgen.py): blockers on rock hexes, debris on debris hexes, a
#     scatter round the board's edge, a deep field and (on belt maps) a belt stream far below, a few mountain-sized rocks,
#     all holding their seeded poses, far ones sinking into the sky's haze; dust specks for depth when the camera moves;
#   - nebula and ion-storm clouds on their hexes; the dead star (R2, R24) with lensing and its accretion disc.
#
# Kept from G4's rules (BACKLOG section 3): no distant traffic ships; nothing on the board but blockers and debris on
# their own hexes; no rim wall; no two moons alike; mountains and the deep field keep out of the planet's disc.

const WS := preload("res://world/world_shaders.gd")
const SKY := preload("res://world/world_sky.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: sky seeds and keys hash the old faction ids (stems)
const HS_SKY := preload("res://world/sky/hollow_sun_shader.gd")
const PL := preload("res://world/world_planet.gd")
const WR := preload("res://world/world_rocks.gd")
const BAKER := preload("res://world/world_bake.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const BL := preload("res://world/board_look.gd")
const LIV := preload("res://world/world_living.gd")
const LOOK := preload("res://render/look.gd")
const Parked := preload("res://render/parked.gd")   # issue 4274: left for good, not just paused by an F9 note
const BACKDROP_ROCK_ANGLE := 0.05
# R78 Q18 (the run 5 finale): the board brightens sector by sector as the new sun catches. Six sectors, one per stage of
# the fight's opening rounds; the last stage is full dawn.
const FINALE_STAGES := 6
const DAWN_COL := Color(1.0, 0.76, 0.46)
const REMNANT_LIGHT := Color(0.55, 0.64, 1.0)

var quality := "max"
var cinema := false
var notes: PackedStringArray = []
var comet_tails: Array[Dictionary] = []   # each comet's {"head", "length", "scale", "away"} (issue 4273: read by checks)
var comet_spots: Array = []   # each comet's nucleus moved a third of the way down its tail (the bench aims its wide comet frame here)
var setting := {}
var nebula_wake := false   # issue 1079 prototype, off by default (world_living.gd, nebula_wake.gd)
var _spin: Array = []        # [node, axis, rate]
var _well := Vector3.INF
var _well_anchor := Vector3.INF
var _well_cam: Camera3D = null
var _well_draw := {}
var _well_radius := 0.0
var _rng := RandomNumberGenerator.new()
var _planet_dir := Vector3.ZERO
var _planet_ang := 0.0
var _planet_pos := Vector3.ZERO
var _planet_R := 0.0
var _backdrop_radii := {}    # mesh radii about the shader's rotation origin
var _backdrop_angle_max := 0.0
var _ring_n := Vector3.ZERO      # the planet's ring plane normal (zero: no rings)
# degrees about x. F4: the default camera looks down 34 degrees from +z; a tilt of -25 shows it the disc nearly edge on
# (about 9 degrees), the classic lensed look (the far side of the disc bent up over the shadow); -12 showed it face on.
var disc_tilt := -25.0
var _baker: Node = null
var _sky_mat: ShaderMaterial = null
var _look := {}
var _mats := {}
var _batch = null
var _scorched_rocks_left := 0
var _center := Vector3.ZERO
var _lo := Vector3.ZERO
var _hi := Vector3.ZERO
var _yaw := 0.0
var _sky_tex: Texture2D = null
var _old_clouds: Array = []     # today's faint cloud billboards on nebula and storm hexes
var _under_mat: ShaderMaterial = null
var _under_mi: MeshInstance3D = null
var _terr_pts := {"neb": [], "storm": [], "debris": []}   # board positions of those hexes (the living look builds on them)
var _rock_kind := "stone"
var _fac := "sunward"
var _battle_factions: Array[String] = []   # issue 1362: participating battle factions for faction-matched debris scraps
var _debris_ships: Array = []
var _living = null              # world_living.gd: B's gas, storm, debris and well (built the first time a look needs it)
var _fx = null                  # battle FX node when passed in opts["fx"] (world_living combat light scatter)
var _pano: Texture2D = null     # the battle's painted panorama (battle.gd passes it; the dead-star board shows it, R2)
# the run 5 finale (R78 Q18): real sunlight sweeps the board, and the sky and the Hollow Sun
# disc brighten. Built only when opts["finale"] is true; finale_stage() moves it through FINALE_STAGES.
var finale := false
var _finale_stage := -1
var _finale_env: Environment = null
var _finale_sun: SpotLight3D = null
var _dawn_projector: ImageTexture = null
var _dawn_textures: Array[Texture2D] = []
var _dawn_ambient := 0.0
var _dawn_ambient_col := Color.WHITE
var _dawn_neb_gain := 1.0
var _dawn_disc_energy := 0.0
var _dawn_from := 0.0           # world x the sweep starts at (the Hollow Sun's side when there is one)
var _dawn_to := 0.0
var _disc_mats: Array = []      # [{mat, key, gain}] the Hollow Sun's disc, haze and lens, for the dawn ramp
var _dead_star_body: Dictionary = {}   # retained dead-star body/materials for live accessibility toggles (issue 4368)
var _reduce_motion := false
var _reduce_flashing := false          # active Reduce Flashing state shared by finale_stage() and set_sky_accessibility()
var _clock_t := 0.0                    # elapsed world.step(dt) clock fallback for headless scene_t reads (issue 4368)
var _disc_light: OmniLight3D = null
var pending_bakes := 0
var _planet_generation := 0
# Issue 1434: the battle's sliced load sets this for build(), which then yields a frame between its big steps (and the
# living terrain's); every other caller leaves it off and build() runs straight through in one call, as before.
var slice_yield := false
var title_backdrop := false
var _ephemeral_bakes: Array[String] = []
var rock_stock: Variant = null   # Optional stage-owned immutable MultiMeshes, never node, material or decal state.
var repeat_layout := false
var _slice_started := 0
# Issue 2662 (R512/R517 run 1 look-dev preview): forced sky state, landmarks and single reflection log; off by default.
var _sky_preview_cfg := {}
var _sky_player_cfg := {}
var _sky_landmarks := {}
var _sky_lamps: Array = []
var _sky_seed := 0
var _sky_refl_logged := false
var _sky_vp: Viewport = null
var _sky_env: Environment = null
var _sky_key: DirectionalLight3D = null
var sky_bake_format := -1
var sky_bake_key := ""
var sky_bake_source := ""
# Issue 3062 (R554 item 2): the board's landmark light (LOOK.landmark_rig) and the sky uniforms that follow it
# (reflections of the planet and the dead-star disc, the dimmer starfield); kept so a sky shader swap keeps them.
var _landmark := {}
var _landmark_sky := {}
var _sun_bodies: Array = []   # issue 4557: [material, position] of each backdrop planet, moon, air shell and ring


# A sector's map and battles use the same inputs, including rival encounters and
# dead-star boards. Battle randomness changes the viewing angle only.
static func sector_setting(run: Dictionary) -> Dictionary:
	var map: Dictionary = run["map"] if run.get("map") is Dictionary else {}
	var biome: Dictionary = map["biome"] if map.get("biome") is Dictionary else {}
	# issue 1272: the sector's anchor planet is its biome's look or that look's remix, keyed by the sector's own map
	var key := "%s|%s" % [str(run.get("sector", "")), FactionIds.stem(map.get("fac", ""))]   # hashed by planet_variant
	for col in map.get("cols", []):
		for n in col: key += str(n.get("type", "")).left(2)
	return SKY.planet_variant(SKY.setting(biome, str(map.get("fac", "sunward")), "open", false, 0), key)


static func sky_stage(value: Variant) -> int:
	if (value is int or value is float) and is_finite(float(value)) and float(value) == floorf(float(value)):
		return int(clampf(float(value), 1.0, 3.0))
	return 1


# At 12 degrees pitch and 6 roll, the upper haze reaches 1.05 core radii
# above the well. Keep that lip below ring three at either scale.
static func playable_well_profile(stage: int) -> Dictionary:
	var size := 1.4 if stage >= 3 else 0.9
	var radius := 15.0 * HS_SKY.DEFAULT_SIZE_SCALE * size
	return {"scale": size, "core_r": radius, "drop": 12.0 + 1.05 * radius,
		"tilt_deg": -12.0, "roll_deg": 6.0, "remnant": stage < 3, "hull_floor": -10.0, "finale_crown": stage >= 3}


# Issue 1272: the stop's mood and framing on the sector setting. Dead-star boards and the dawn finale are exempt and keep
# the sector's own look, base planet included (RULEBOOK 10.10, issue 1271).
static func stop_setting(s: Dictionary, opts: Dictionary, deadstar: bool, map_kind: String) -> Dictionary:
	if deadstar or bool(opts.get("finale", false)): return SKY.base_planet(s)
	if opts.get("stop") is Dictionary: return SKY.stop_mood(s, opts["stop"], map_kind)
	return s


func prepare_sector(env: Environment, run: Dictionary, q: String) -> void:
	quality = q
	setting = sector_setting(run)
	_yaw = 0.0
	_baker = BAKER.service(get_tree())
	_make_sky(env)
	# Prime the surface even if this map rolled no planet stops.
	surface_material(LOOK.sky_sun_direction())


func surface_material(sun: Vector3) -> ShaderMaterial:
	var P: Dictionary = setting["planet"]
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(PL.SPHERE)   # issue 1434: one compiled shader per code
	m.shader = sh
	m.set_shader_parameter("sun", sun)
	m.set_shader_parameter("atmo", P["atmo"])
	m.set_shader_parameter("flat_col", P["a"])
	var size := _planet_size()
	var seed := int(setting["seed"])
	_bake_planet(m, "planet|%d|%d|%d" % [int(P["kind"]), seed, size.x], P, seed, size)
	return m


func _planet_size(moon := false) -> Vector2i:
	if OS.has_environment("VS_WORLD_PREVIEW"):
		return Vector2i(256, 128) if moon else Vector2i(512, 256)
	# The fixed title orbit cannot zoom in. Bound the two temporary surface maps per
	# distant body before baking, including the worker readback and mip chain.
	var size := BAKER.MOON_SIZE if moon else BAKER.PLANET_SIZE
	return size / 2 if title_backdrop else size


# issue 1519: a left battle stays in the tree switched off (PROCESS_MODE_DISABLED) while main.gd frees it in slices
# behind the title; its awaits still wake there, so a build or wait under way stops as it would out of the tree
func _parked() -> bool:
	return Parked.is_parked(self)


func wait_ready() -> void:
	# Hard cap (Opus review, Nov 3): a bake that never finishes must never hold the loading cover.
	var t0 := Time.get_ticks_msec()
	while not _parked() and pending_bakes > 0 and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame


func _sky_into(m: ShaderMaterial) -> void:
	if _sky_tex == null or m == null:
		return
	m.set_shader_parameter("sky_tex", _sky_tex)
	m.set_shader_parameter("has_sky", 1.0)
	m.set_shader_parameter("turn", Basis(Vector3.UP, -_yaw))


func well_position() -> Vector3:
	return _well_anchor if _well_anchor != Vector3.INF else _well


func well_radius() -> float:
	return _well_radius


func well_frame_points(camera: Camera3D) -> Array[Vector3]:
	var points: Array[Vector3] = []
	if _dead_star_body.is_empty() or camera == null: return points
	var tilt: Node3D = _dead_star_body.tilt
	var r: float = _dead_star_body.disc_reach
	var a := well_position()
	var basis := tilt.global_basis.orthonormalized() if tilt.is_inside_tree() else Basis.from_euler(tilt.rotation)
	var k := 1.0 / 1.70 if _well_anchor != Vector3.INF else 1.0
	var hz: Variant = (_dead_star_body.get("materials", {}) as Dictionary).get("haze")
	var ys: Array = [0.0, _well_radius * 0.07, -_well_radius * 0.07] if ((hz is Array and not (hz as Array).is_empty()) or (hz != null and not (hz is Array))) else [0.0]
	for i in 48:
		var ray := Vector2.from_angle(i * TAU / 48.0)
		for y in ys: points.append(a + basis * Vector3(ray.x * r, float(y), ray.y * r) * k)
		points.append(a + camera.global_basis * Vector3(ray.x, ray.y, 0.0) * (_well_radius * 1.65 * k))
	return points


func _unbind_well_camera() -> void:
	if is_instance_valid(_well_cam) and _well_cam.has_signal("pose_applied") and _well_cam.is_connected("pose_applied", _sync_well_pose):
		_well_cam.disconnect("pose_applied", _sync_well_pose)
	_well_cam = null


func _sync_living_well() -> void:
	if not is_instance_valid(_living) or not _living.has_method("set_well_draw"): return
	var lens: Variant = _dead_star_body.get("lens", null)
	var show_lens := lens is Node3D and is_instance_valid(lens) and (lens as Node3D).visible
	_living.set_well_draw(_well_draw.get("c", _well) as Vector3, float(_well_draw.get("r", _well_radius)) if show_lens else 0.0)


func _apply_well_draw(draw_c: Vector3, scale_v: float, front := true) -> void:
	var root_n: Node3D = _dead_star_body.root
	var local_c := root_n.to_local(draw_c) if root_n.is_inside_tree() else draw_c - root_n.position
	var rd := _well_radius * scale_v
	_well_draw["c"] = draw_c
	_well_draw["r"] = rd
	(_dead_star_body.core as Node3D).position = local_c
	(_dead_star_body.core as Node3D).scale = (_well_draw.get("core", Vector3.ONE) as Vector3) * scale_v
	(_dead_star_body.tilt as Node3D).position = local_c
	(_dead_star_body.tilt as Node3D).scale = (_well_draw.get("tilt", Vector3.ONE) as Vector3) * scale_v
	var lens: Variant = _dead_star_body.get("lens", null)
	if lens is MeshInstance3D and is_instance_valid(lens):
		var lm: Variant = _dead_star_body.materials.get("lens", null)
		(lens as MeshInstance3D).position = local_c
		(lens as MeshInstance3D).scale = Vector3.ONE * (rd * 5.0)
		(lens as MeshInstance3D).extra_cull_margin = rd * 20.0
		(lens as MeshInstance3D).visible = front
		if lm is ShaderMaterial and is_instance_valid(lm):
			(lm as ShaderMaterial).set_shader_parameter("disc_r_mid", rd * 2.2)
			(lm as ShaderMaterial).set_shader_parameter("disc_reach", rd * 4.2)
			(lm as ShaderMaterial).set_shader_parameter("disc_r_solid", rd * 2.864)
	_sync_living_well()


func _sync_well_pose() -> void:
	if _dead_star_body.is_empty() or _well_anchor == Vector3.INF or _well_radius <= 0.0: return
	if _parked() or is_queued_for_deletion():
		_unbind_well_camera()
		return
	if not is_instance_valid(_well_cam) or not _well_cam.is_inside_tree():
		_apply_well_draw(_well, 1.0)
		return
	var cam_xf := _well_cam.get_camera_transform()
	var eye := cam_xf.origin
	var h := eye.y - _well_anchor.y
	var r := _well_radius
	var f := minf(9.75, 0.70 * h) * r / 42.0 if is_finite(h) and h > 1e-4 else 0.0
	var denom := h - 1.05 * f
	if not eye.is_finite() or not _well_anchor.is_finite() or not is_finite(h) or h <= 1e-4 or denom <= 1e-4:
		_apply_well_draw(_well, 1.0)
		return
	var k := maxf(1.70, maxf(1.0 + (20.0 + 1.05 * r) / h, (h + 20.0) / denom))
	var s := maxf(1.0, k * f / r)
	var draw_c := eye + k * (_well_anchor - eye)
	if not is_finite(k) or not is_finite(s) or not draw_c.is_finite():
		_apply_well_draw(_well, 1.0)
		return
	_apply_well_draw(draw_c, s, -(cam_xf.affine_inverse() * draw_c).z > 0.0)


func battle_factions() -> Array[String]:
	return _battle_factions.duplicate()


static func _collect_battle_factions(view: Dictionary, opts: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var seen := {}
	var add_fac := func(raw: Variant) -> void:
		var f := FactionIds.canon(String(raw).strip_edges().to_lower())
		if LIV.is_valid_scrap_faction(f) and not seen.has(f):
			seen[f] = true
			out.append(f)
	var explicit = opts.get("factions", null)
	if explicit is Array:
		for f in explicit:
			add_fac.call(f)
	var units = view.get("units", [])
	if units is Array:
		# Collect player-side factions first, then enemy/other sides, so both participating sides stay deterministic.
		# Keep sky selection (opts["fac"]) strictly separate from participating battle ship factions.
		for side_pass in [0, 1]:
			for u in units:
				if not (u is Dictionary) or u.get("fac") == null:
					continue
				var is_player := String(u.get("side", "")) == "player"
				if (side_pass == 0 and is_player) or (side_pass == 1 and not is_player):
					add_fac.call(u["fac"])
	return out


func step(dt: float) -> void:
	_clock_t += maxf(dt, 0.0)
	if _batch != null:
		_batch.step(dt)
	for s in _spin:
		var n: Node3D = s[0]
		if is_instance_valid(n):
			n.rotate(s[1], float(s[2]) * dt)


# ---------------------------------------------------------------- battle build (API.md 9)

var load_step := ""   # issue 1434: where build() is, for the frame log before a close


# The first layout keeps its draw gaps. A known layout can combine short steps within the normal CPU slice.
func world_slice_due() -> bool:
	return slice_yield and (not repeat_layout or Time.get_ticks_usec() - _slice_started >= 6000)


func begin_world_slice() -> void:
	_slice_started = Time.get_ticks_usec()


func _exit_tree() -> void:
	_unbind_well_camera()
	_planet_generation += 1
	for k in _ephemeral_bakes:
		BAKER.evict_ephemeral(k)
	_ephemeral_bakes.clear()


func build(view: Dictionary, opts: Dictionary) -> void:
	_unbind_well_camera()
	_planet_generation += 1
	var t0 := Time.get_ticks_usec()
	_slice_started = t0
	title_backdrop = bool(opts.get("title_backdrop", false))
	_ephemeral_bakes.clear()
	_backdrop_angle_max = 0.0
	finale = bool(opts.get("finale", false))
	_finale_stage = -1
	_reduce_motion = bool(opts.get("reduce_motion", false))
	_reduce_flashing = bool(opts.get("reduce_flashing", false))
	_clock_t = 0.0
	_well = Vector3.INF
	_well_anchor = Vector3.INF
	_well_draw = {}
	_well_radius = 0.0
	_disc_mats.clear()
	_dead_star_body = {}
	_disc_light = null
	quality = String(opts.get("quality", "max"))
	cinema = bool(opts.get("cinema", false)) and quality == "max"
	nebula_wake = bool(opts.get("nebula_wake", false))
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		quality = "low"
		cinema = false
	var biome: Dictionary = opts.get("biome", {}) if opts.get("biome") is Dictionary else {}
	var fac := String(opts.get("fac", "sunward"))
	_battle_factions = _collect_battle_factions(view, opts)
	var hw: Callable = opts["hex_world"]
	var bseed := int(opts.get("seed", hash(str(view.get("round", 0)) + FactionIds.stem(fac))))
	_sky_seed = bseed
	_sky_key = opts.get("key_light") as DirectionalLight3D
	_sky_preview_cfg = opts.get("sky_preview", {}).duplicate(true) if opts.get("sky_preview") is Dictionary else {}
	_sky_landmarks = {}
	_landmark = {}
	_landmark_sky = {}
	_sun_bodies.clear()
	_sky_refl_logged = false
	_rng.seed = bseed
	var map: Dictionary = view.get("map", {}) if view.get("map") is Dictionary else {}
	var terrain: Dictionary = view.get("terrain", {})
	# board bounds from the hexes in play
	var lo := Vector3(1e9, 0, 1e9)
	var hi := Vector3(-1e9, 0, -1e9)
	for k in terrain.keys():
		var qr := String(k).split(",")
		var p: Vector3 = hw.call(int(qr[0]), int(qr[1]))
		lo = lo.min(p)
		hi = hi.max(p)
	for u in view.get("units", []):
		var p: Vector3 = hw.call(int(u["q"]), int(u["r"]))
		lo = lo.min(p)
		hi = hi.max(p)
	if lo.x > hi.x:
		lo = Vector3(-150, 0, -100)
		hi = Vector3(150, 0, 100)
	# the board's full extent: terrain lists only special hexes, so widen to at least the camera's bounds when given
	var cam = opts.get("camera", null)
	if cam != null and "bounds" in cam and cam.bounds is Vector2:
		var b: Vector2 = cam.bounds
		lo = lo.min(Vector3(-b.x, 0, -b.y))
		hi = hi.max(Vector3(b.x, 0, b.y))
	_lo = lo
	_hi = hi
	_center = (lo + hi) * 0.5
	var deadstar: bool = map.has("deadstar") and map["deadstar"] != null
	var mk := map_kind(view)
	# The feature direction used to contain the battle yaw. That changed the bake
	# hash on every encounter, even when the sector's seed stayed the same.
	setting = opts.get("sector_setting", SKY.setting(biome, fac, mk, deadstar, 0)).duplicate(true)
	setting["yaw"] = SKY.setting(biome, fac, mk, deadstar, bseed)["yaw"]
	setting["deadstar"] = deadstar
	setting["map"] = mk
	setting = stop_setting(setting, opts, deadstar, mk)   # issue 1272
	_yaw = float(setting["yaw"])
	var use_legacy := bool(opts.get("title_backdrop", false)) or bool(opts.get("legacy_sky_control", false))
	# Standalone well scenes show the Hollow Sun unless a sector is supplied.
	var stage := sky_stage(opts.get("sky_stage", 3 if deadstar else 1))
	_sky_player_cfg = {} if use_legacy else {
		"stage": stage, "companion": "P1",
		"galaxy_plate": String(opts.get("galaxy_plate", SKY.galaxy_plate_for_seed(bseed))),
		"star_style": "STB", "reduce_motion": bool(opts.get("reduce_motion", false)),
		"reduce_flashing": bool(opts.get("reduce_flashing", false)), "force_on_deadstar": stage < 3,
		"space_gain": 0.65, "lobe_gain": 0.5, "hs_crown": true,
	}
	_baker = BAKER.service(get_tree())
	var env: Environment = opts.get("environment", null)
	if opts.get("pano") is Texture2D:
		_pano = opts["pano"]
	elif env != null and env.sky != null and env.sky.sky_material is ShaderMaterial and (env.sky.sky_material as ShaderMaterial).get_shader_parameter("pano") is Texture2D:
		_pano = (env.sky.sky_material as ShaderMaterial).get_shader_parameter("pano")
	if env != null:
		_make_sky(env, true, not title_backdrop or quality == "max")
	load_step = "sky done"   # issue 1434: for the frame log before a close (main.gd)
	if world_slice_due():
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		_slice_started = Time.get_ticks_usec()
	_fx = opts.get("fx", null)
	if deadstar:
		var ds: Dictionary = map["deadstar"]
		var profile := playable_well_profile(stage)
		var anchor: Vector3 = hw.call(int(ds["q"]), int(ds["r"]))
		var center := anchor
		center.y -= profile.drop
		_dead_star_body = dead_star(center, profile.scale, profile)
		_well_draw = {"c": _well, "r": _well_radius, "core": (_dead_star_body.core as Node3D).scale, "tilt": (_dead_star_body.tilt as Node3D).scale}
		if is_instance_valid(cam) and cam is Camera3D:
			_well_anchor = anchor
			(_dead_star_body.root as Node3D).position = anchor
			if _disc_light != null: _disc_light.position = _well - anchor
			_well_cam = cam as Camera3D
			if _well_cam.has_signal("pose_applied") and not _well_cam.is_connected("pose_applied", _sync_well_pose):
				_well_cam.connect("pose_applied", _sync_well_pose)
			_sync_well_pose()
		if _reduce_motion or _reduce_flashing:
			set_hollow_sun_accessibility(_dead_star_body, _reduce_motion, _reduce_flashing, 0.0)
		var fx_target = _fx if _fx != null else (get_parent().get("gfx") if get_parent() != null and "gfx" in get_parent() else null)
		if is_instance_valid(fx_target) and "well" in fx_target:
			fx_target.well = well_position()
	_look = {"board_c": _center, "haze": setting["haze"], "haze_r": Vector2(420.0, 2800.0), "haze_max": 0.62, "quality": quality,
		"glow": Vector3(0.3, 0.75, 1.0)}
	if _well != Vector3.INF:
		_look["rim_pos"] = _well
	if not deadstar:
		system(mk != "planet")
	if _sky_mat != null:
		if not _sky_preview_cfg.is_empty():
			var preview_cfg := _sky_preview_cfg.duplicate(true)
			if not title_backdrop:
				if not preview_cfg.has("space_gain"):
					preview_cfg["space_gain"] = 0.65
				if not preview_cfg.has("lobe_gain"):
					preview_cfg["lobe_gain"] = 0.5
			_configure_sky(preview_cfg)
		elif not _sky_player_cfg.is_empty():
			_configure_sky(_sky_player_cfg)
	_landmark_light(map, hw, deadstar, bseed, stage < 3)
	_sync_sun()
	load_step = "system done"   # issue 1434: for the frame log before a close (main.gd)
	if world_slice_due():
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		_slice_started = Time.get_ticks_usec()
	_batch = WR.Batch.new()
	_scorched_rocks_left = 8 if LOOK.post_fx_enabled("DECALS") else 0
	var rock_kind := String(setting["rock"])
	var counts := {"rock": 0, "debris": 0, "neb": 0, "storm": 0}
	var clouds := {"neb": [], "storm": []}
	for k in terrain.keys():
		var qr := String(k).split(",")
		var p: Vector3 = hw.call(int(qr[0]), int(qr[1]))
		var t := String(terrain[k])
		match t:
			"rock": blocker(p, rock_kind)
			"debris":
				debris_field(p, rock_kind)
				_terr_pts["debris"].append(p)
			"neb", "storm":
				clouds[t].append(p)
				_terr_pts[t].append(p)
		if counts.has(t):
			counts[t] += 1
	for t in clouds:
		if not (clouds[t] as Array).is_empty():
			cloud_hexes(clouds[t], t, fac)
	load_step = "terrain done"   # issue 1434: for the frame log before a close (main.gd)
	if world_slice_due():
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		_slice_started = Time.get_ticks_usec()
	fields(mk, rock_kind)
	load_step = "fields done"   # issue 1434: for the frame log before a close (main.gd)
	if world_slice_due():
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		_slice_started = Time.get_ticks_usec()
	_report_backdrop_scale()
	var n_rocks: int = _batch.build(self, Callable(WR, "mesh"), rock_stock)
	load_step = "rocks done"   # issue 1434: for the frame log before a close (main.gd)
	if world_slice_due():
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		_slice_started = Time.get_ticks_usec()
	dust(mk)
	wisps()
	underlay()
	load_step = "dust done"   # issue 1434: for the frame log before a close (main.gd)
	if world_slice_due():
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		_slice_started = Time.get_ticks_usec()
	notes.append("setting: %s region, %s map, %s rock, planet %d (%s), sky for %s" % [setting["region"], mk, rock_kind, int(setting["planet_i"]),
		["gas giant", "ice giant", "terran", "volcanic", "barren", "ice world"][int(setting["planet"]["kind"])], str(setting["fac"])])
	notes.append("rocks: %d in all (%d rock hexes, %d debris hexes); clouds on %d nebula and %d storm hexes; built in %.0f ms" % [n_rocks,
		counts["rock"], counts["debris"], counts["neb"], counts["storm"], (Time.get_ticks_usec() - t0) / 1000.0])
	_rock_kind = rock_kind
	_fac = fac
	add_to_group("vs_world")
	load_step = "look"
	await set_look()
	load_step = ""
	if finale:
		_build_dawn(env)


# The board look trial (world/board_look.gd): the dark floor under the board, today's faint clouds, and B's living
# terrain (gas, storm, debris, the well) shown or hidden for the current look. Called by the board when the look changes.
func set_look() -> void:
	var sp := BL.spec()
	if _under_mat != null:
		_under_mat.set_shader_parameter("vis", float(sp["underlay"]))
		# Issue 1262: at zero the plane only wrote alpha 0, still running its planet and ring maths per pixel.
		if _under_mi != null:
			_under_mi.visible = float(sp["underlay"]) >= 0.001 or LOOK.perf_old("underlay")
	for c in _old_clouds:
		if is_instance_valid(c):
			(c as Node3D).visible = bool(sp["old_clouds"])
	if bool(sp["living"]) and _living == null:
		var t0 := Time.get_ticks_usec()
		_living = LIV.new()
		_living.name = "Living"
		add_child(_living)
		await _living.build(self)
		if not is_instance_valid(_living):
			return
		_sync_living_well()
		_living.set_well_accessibility(_reduce_motion, _reduce_flashing, _live_scene_time({}))
		if not _debris_ships.is_empty(): _living.use_ship_debris(_debris_ships)
		notes.append("living terrain built in %.0f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	if _living != null:
		_living.visible = bool(sp["living"])
		_living.set_gas_k(float(sp["gas_k"]))


# ---------------------------------------------------------------- the run 5 finale (R78 Q18)

# Light is projected onto the real hulls and terrain. There is no dawn mesh or extra grid.
# The projector masks the new key light at a soft front in world space, including batched rocks and moving ships.
func _build_dawn(env: Environment) -> void:
	_finale_env = env
	if env != null:
		_dawn_ambient = env.ambient_light_energy
		_dawn_ambient_col = env.ambient_light_color
	if _sky_mat != null:
		var raw_neb: Variant = _sky_mat.get_shader_parameter("neb_gain")
		_dawn_neb_gain = 1.0 if raw_neb == null else float(raw_neb)
	if _disc_light != null:
		_dawn_disc_energy = _disc_light.light_energy
	_dawn_from = _lo.x
	_dawn_to = _hi.x
	if _well != Vector3.INF and _well.x > _center.x:
		_dawn_from = _hi.x
		_dawn_to = _lo.x
	var side := -1.0 if _dawn_from < _dawn_to else 1.0
	var extent := maxf((_hi - _lo).length(), 300.0)
	var sun := SpotLight3D.new()
	sun.name = "NewSun"
	sun.light_color = DAWN_COL
	sun.light_energy = 0.0
	sun.spot_range = extent * 4.0
	sun.spot_attenuation = 0.0
	sun.spot_angle = 65.0
	sun.spot_angle_attenuation = 0.15
	sun.shadow_enabled = true
	# Godot 4.7 needs a shadow matrix for projectors. The existing key supplies hull shadows;
	# this broad dawn light uses the matrix only, avoiding distant spot-shadow self-occlusion.
	# Engine issue 121615: revisit this workaround when upgrading Godot.
	sun.shadow_opacity = 0.0
	add_child(sun)
	sun.position = _center + Vector3(side * extent * 0.8, extent * 0.9, -extent * 0.25)
	sun.look_at(_center, Vector3.UP)
	_finale_sun = sun
	finale_stage(0)
	notes.append("finale: real sunlight crosses the existing board in %d stages; no dawn floor" % FINALE_STAGES)


# Each projector texel is a ray from the new sun. Intersect it with the board's plane to place the dawn's front.
# The same light naturally catches ship edges, rock faces and wrecks, without replacing any of their materials.
func _dawn_mask(p: float) -> void:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var light := _finale_sun.global_transform
	var cone := tan(deg_to_rad(_finale_sun.spot_angle))
	var side := 1.0 if _dawn_to > _dawn_from else -1.0
	var span := absf(_dawn_to - _dawn_from)
	var soft := maxf(12.0, span * 0.04)
	var front := lerpf(_dawn_from - side * soft, _dawn_to + side * soft, p)
	for y in size:
		for x in size:
			var uv := (Vector2(x, y) + Vector2(0.5, 0.5)) / float(size)
			var ray := light.basis * Vector3((uv.x * 2.0 - 1.0) * cone, (1.0 - uv.y * 2.0) * cone, -1.0)
			var k := 0.0
			if ray.y < -0.001:
				var hit := light.origin + ray * ((_center.y - light.origin.y) / ray.y)
				k = smoothstep(-soft, soft, (front - hit.x) * side)
			img.set_pixel(x, y, Color(k, k, k))
	# Reassign the texture so Godot refreshes its projector atlas at every stage.
	_dawn_projector = ImageTexture.create_from_image(img)
	_dawn_textures.append(_dawn_projector)
	_finale_sun.light_projector = _dawn_projector


static func _dawn_gain_scale(stage: int) -> float:
	return (1.0 + 0.7 * float(stage) / float(FINALE_STAGES - 1)) if stage > 0 else 1.0


static func _effective_arc_gain(base_arc_gain: float, reduce_flashing: bool, dawn_k := 1.0) -> float:
	return base_arc_gain * (0.88 if reduce_flashing else 1.0) * dawn_k


# Stage 0 restores the actual battle baseline, rather than assuming fixed ambient or disc settings.
func finale_stage(n: int) -> void:
	if _finale_sun == null:
		return
	var stage := clampi(n, 0, FINALE_STAGES - 1)
	if stage == _finale_stage:
		return
	_finale_stage = stage
	var p := float(stage) / float(FINALE_STAGES - 1)
	var dawn_k := _dawn_gain_scale(stage)
	_dawn_mask(p)
	_finale_sun.light_energy = 6.0 * sqrt(p)
	if _finale_env != null:
		_finale_env.ambient_light_energy = _dawn_ambient + 0.10 * p
		_finale_env.ambient_light_color = _dawn_ambient_col.lerp(Color(1.0, 0.84, 0.68), 0.28 * p)
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("dawn", p)
		_sky_mat.set_shader_parameter("dawn_dir", (_finale_sun.position - _center).normalized())
		_sky_mat.set_shader_parameter("neb_gain", _dawn_neb_gain * (1.0 + 0.20 * p))
	for d in _disc_mats:
		var mat: ShaderMaterial = d["mat"]
		if is_instance_valid(mat):
			var key := str(d["key"])
			var g := float(d["gain"])
			if key == "arc_gain":
				mat.set_shader_parameter(key, _effective_arc_gain(g, _reduce_flashing, dawn_k))
			else:
				mat.set_shader_parameter(key, g * dawn_k)
	if _disc_light != null:
		_disc_light.light_energy = _dawn_disc_energy * (1.0 + 0.35 * p)


# The finale rises one sector a round: round 1 is still dark, round 6 is full dawn (then it holds).
func finale_for_round(round_no: int) -> void:
	finale_stage(round_no - 1)


# The map's kind from what is on it (the rules do not hand the map name to the scene): planet, station, graveyard (wrecks),
# storm, belt (many rocks), open.
static func map_kind(view: Dictionary) -> String:
	var map: Dictionary = view.get("map", {}) if view.get("map") is Dictionary else {}
	if map.get("planet") is Dictionary:
		return "planet"
	if map.get("station") != null and map.has("station"):
		return "station"
	if map.get("wrecks") != null and map.has("wrecks"):
		return "graveyard"
	var n_rock := 0
	var n_storm := 0
	for k in view.get("terrain", {}):
		var t := String(view["terrain"][k])
		if t == "rock":
			n_rock += 1
		elif t == "storm":
			n_storm += 1
	if n_storm >= 6:
		return "storm"
	if n_rock >= 14:
		return "belt"
	return "open"


func build_gallery(env: Environment, cam: Camera3D, opts: Dictionary) -> void:
	quality = String(opts.get("quality", "max"))
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		quality = "low"
	_rng.seed = 7
	_lo = Vector3(-120, 0, -70)
	_hi = Vector3(120, 0, 70)
	_center = Vector3.ZERO
	setting = SKY.setting({"rock": "carbon", "planet": 5}, "hullbreakers", "open", true, 7)
	_baker = BAKER.service(get_tree())
	_make_sky(env)
	disc_tilt = -24.0
	_reduce_flashing = bool(opts.get("reduce_flashing", false))
	_dead_star_body = dead_star(opts.get("deadstar", Vector3(0, -20, -150)), 1.0, {
		"reduce_motion": bool(opts.get("reduce_motion", false)),
		"reduce_flashing": bool(opts.get("reduce_flashing", false)),
	})
	_look = {"board_c": _center, "haze": setting["haze"], "haze_r": Vector2(420.0, 2800.0), "haze_max": 0.62, "quality": quality, "rim_pos": _well}
	_batch = WR.Batch.new()
	for i in 3:
		blocker(Vector3(-40 + i * 70, -2, -95 + (i % 2) * 20), ["stone", "ice", "crystal"][i])
	fields("open", "carbon")
	_batch.build(self, Callable(WR, "mesh"))
	dust("open")


# ---------------------------------------------------------------- sky

func _resolve_sky_quality(q: String) -> String:
	if RenderingServer.get_current_rendering_method() == "gl_compatibility": return "low"
	var req := q.to_lower()
	return req if req in ["low", "medium", "high", "max"] else "high"


## Menu backdrop: the same dead star and per-pixel stars as battle, without a sector sky bake or board.
func build_hollow_sun_backdrop(env: Environment, center: Vector3, scale_factor: float, q := "high") -> void:
	quality = _resolve_sky_quality(q)
	setting = SKY.setting({}, "sunward", "open", true, 7)
	_make_sky(env, false)
	if env != null and env.sky != null: env.sky.radiance_size = SKY.battle_radiance_size(quality)
	_dead_star_body = dead_star(center, scale_factor)


# The six gantries supply their own faction light. Keep one cool, dim sky
# behind them, independent of the enemy and biome. The sun still follows campaign progress.
const BAY_SKY_GAIN := 0.32
var _bay_sky_cfg := {}


func build_bay_sky(env: Environment, run: Dictionary, sun_dir: Vector3, viewport_height: float, q := "high") -> void:
	quality = _resolve_sky_quality(q)
	setting = SKY.setting({}, "meridian", "open", false, 7)
	setting["deadstar"] = false
	_yaw = 0.0
	_baker = BAKER.service(get_tree())
	_make_sky(env)
	if env != null and env.sky != null: env.sky.radiance_size = SKY.battle_radiance_size(quality)
	_dim_visible_sky(env, BAY_SKY_GAIN)
	_bay_sky_cfg = {"stage": sky_stage(run.get("sector", 1)), "companion": "P1", "star_style": "STB", "quality": quality, "hs_dir_world": sun_dir,
		"viewport_height": viewport_height, "force_on_deadstar": true}
	_configure_sky(_bay_sky_cfg)


func set_bay_sky_quality(q: String) -> void:
	var prev_q := quality
	quality = _resolve_sky_quality(q)
	if _sky_env != null and _sky_env.sky != null: _sky_env.sky.radiance_size = SKY.battle_radiance_size(quality)
	if quality == prev_q or _sky_mat == null or _bay_sky_cfg.is_empty(): return
	_bay_sky_cfg["quality"] = quality
	_configure_sky(_bay_sky_cfg)
	if _baker != null and not _sky_lamps.is_empty(): _bake_sky(_sky_lamps)


# Issue 4282: dim the sky on screen only. Environment.background_energy_multiplier would dim the hulls' reflections twice
# (Godot applies it to the cubemap, then again where a surface reads it: 0.32 left the bay's metal 10% of its sheen).
func _dim_visible_sky(env: Environment, gain: float) -> void:
	env.background_energy_multiplier = 1.0
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("visible_gain", gain)


## Issue 3114: the 3D campaign sector map uses the live SKY-C battle sky (shared sector RGBA16F/RGBA8 bake
## cache key, P1 spiral galaxy framed inside the map camera cone, ST-B pinpoint stars scaled to the map lens,
## and sector-matched SKY-C stage 1/2/3), dimmed by backdrop_k so routes, stop pins, ships and captions stay clear.
func build_campaign_map_sky(env: Environment, run: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var bake_q := String(opts.get("bake_quality", opts.get("quality", "max")))
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		bake_q = "low"
	quality = bake_q
	var req_q := String(opts.get("quality", quality)).to_lower()
	var shader_q := "low" if (quality == "low" or req_q == "low") else (req_q if req_q in ["medium", "high", "max"] else quality)
	setting = sector_setting(run) if run.get("map") is Dictionary else SKY.setting({}, "sunward", "open", false, 7)
	setting["deadstar"] = false
	_yaw = 0.0
	_sky_seed = int(setting["seed"])
	_baker = BAKER.service(get_tree())
	var stage := sky_stage(run.get("sector", opts.get("sky_stage", 1)))
	var fov := float(opts.get("fov", 36.0))
	var raw_cam_dir: Variant = opts.get("cam_dir", Vector3(0.0, 0.79, 0.62))
	var cam_dir: Vector3 = raw_cam_dir if raw_cam_dir is Vector3 else Vector3(0.0, 0.79, 0.62)
	cam_dir = cam_dir.normalized() if cam_dir.length_squared() > 1e-6 else Vector3(0.0, 0.79, 0.62).normalized()
	var map_dict: Dictionary = run["map"] if run.get("map") is Dictionary else {}
	var region := String(opts.get("region", map_dict.get("region", "")))
	var deep_region := region == "deep"
	var edges_val: Variant = map_dict.get("edges", [])
	var default_layout_hash: int = edges_val.hash() if edges_val is Array else 0
	var layout_hash := int(opts.get("layout_seed", default_layout_hash))
	# Issue 3114 Run 3: per-sector and per-seed sky orientation + curated galaxy composition
	# (varied baked neb_tex yaw/pitch/roll, distinct galactic plane angle/height, and distinct
	# galaxy slot/tilt/aspect/scale or clean dust-veiled/omitted sky per sector).
	var comp: Dictionary = SKY.campaign_map_sky_composition(int(setting["seed"]), stage, region, layout_hash, setting, cam_dir, fov)
	var companion := String(opts.get("companion", comp["companion"]))
	var gal_plate := String(opts.get("galaxy_plate", "" if opts.has("companion") else comp.get("gal_plate", "")))
	var gal_dir_world: Vector3 = opts["gal_dir_world"] if opts.get("gal_dir_world") is Vector3 else comp["gal_dir_world"]
	var gal_roll_deg := float(opts.get("gal_roll_deg", comp["gal_roll_deg"]))
	var gal_width_deg := float(opts.get("gal_width_deg", comp["gal_width_deg"]))
	var gal_aspect := float(opts.get("gal_aspect", comp["gal_aspect"]))
	# Keep the sky shader's Hollow Sun in the upper reflection hemisphere, well outside the downward map frustum:
	# zero duplicate 2D sun on screen and zero visible geodesic cost, while cubemap reflections keep stage 1/2/3 warmth.
	var hs_dir_world := Vector3(0.55, 0.68, 0.48).normalized()
	var sun_glow_stage := 0.48 if stage == 1 else (0.76 if stage == 2 else 1.0)
	_sky_preview_cfg = {}
	_sky_player_cfg = {
		"stage": stage,
		"companion": companion,
		"galaxy_plate": gal_plate,
		"star_style": "STB",
		"quality": shader_q,
		"reduce_motion": bool(opts.get("reduce_motion", false)),
		"reduce_flashing": bool(opts.get("reduce_flashing", false)),
		"force_on_deadstar": true,
		"gas_detail": not deep_region,
		"viewport_height": float(opts.get("viewport_height", 0.0)),
		"gal_dir_world": gal_dir_world,
		"gal_roll_deg": gal_roll_deg,
		"gal_width_deg": gal_width_deg,
		"gal_width_max_deg": 20.0,
		"gal_aspect": gal_aspect,
		"gal_gain": float(opts.get("gal_gain", comp["gal_gain"])),
		"hs_dir_world": hs_dir_world,
		"map_cohesion": 0.0 if deep_region else float(opts.get("map_cohesion", 1.0)),
		"map_sun_glow": float(opts.get("map_sun_glow", sun_glow_stage * (0.55 if deep_region else 1.0))),
		"map_gal_soft": float(opts.get("map_gal_soft", comp["map_gal_soft"])),
		"map_neb_c1": setting["c1"],
		"map_neb_c2": setting["c2"],
		"map_neb_c3": setting["c3"],
		"map_neb_rot": opts["map_neb_rot"] if opts.get("map_neb_rot") is Basis else comp["map_neb_rot"],
		"map_plane_n": opts["map_plane_n"] if opts.get("map_plane_n") is Vector4 else comp["map_plane_n"],
		"map_plane_width": float(opts.get("map_plane_width", comp["map_plane_width"])),
		"use_local_t": bool(opts.get("use_local_t", true)),
		"local_t": float(opts.get("local_t", 0.0)),
	}
	_make_sky(env, bool(opts.get("bake", true)))
	if bool(opts.get("radiance_parity", false)) and env != null and env.sky != null:
		env.sky.radiance_size = SKY.battle_radiance_size(shader_q)
	var lm := _configure_sky(_sky_player_cfg)
	lm["map_sky_comp"] = comp
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("neb_gain", 0.0 if deep_region else float(opts.get("neb_gain", 1.0)))
		var map_star_k := float(_sky_mat.get_shader_parameter("star_k")) * 1.38
		_sky_mat.set_shader_parameter("star_k", map_star_k * (0.67 if deep_region else 1.0))
		var raw_sun_dir: Variant = opts.get("sun_dir", null)
		if raw_sun_dir is Vector3 and (raw_sun_dir as Vector3).length_squared() > 1e-6:
			_sky_mat.set_shader_parameter("map_sun_dir", (raw_sun_dir as Vector3).normalized())
	if env != null and opts.has("backdrop_k"):
		_dim_visible_sky(env, float(opts["backdrop_k"]))
	if bool(opts.get("prime_planet", true)):
		surface_material(LOOK.sky_sun_direction())
	return lm


func _make_sky(env: Environment, bake := true, battle := false) -> void:
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(SKY.SKY if _sky_preview_cfg.is_empty() and _sky_player_cfg.is_empty() else SKY.SKY_PREVIEW)
	m.shader = sh
	var lamps: Array = SKY.lamps(SKY.bake_view(setting))   # issue 1272: bake inputs stay the sector's own
	_sky_lamps = lamps
	var lc: Array = []
	var lr := RandomNumberGenerator.new()
	lr.seed = int(setting["seed"]) + 9
	for k in lamps.size():
		var c: Vector3 = (setting["c3"] as Vector3).lerp(Vector3(0.85, 0.92, 1.0), lr.randf_range(0.3, 0.9))
		lc.append(c)
	m.set_shader_parameter("lamp", PackedVector4Array(lamps))
	m.set_shader_parameter("lamp_col", PackedVector3Array(lc))
	m.set_shader_parameter("seed", float(int(setting["seed"]) % 997))
	m.set_shader_parameter("band_n", setting["band_n"])
	m.set_shader_parameter("band", float(setting["band"]))
	m.set_shader_parameter("star_k", float(setting["stars"]))
	for k in ["mood_tint", "mood_mix", "mood_gain", "mood_dim"]:   # issue 1272: the stop's mood, cheap uniforms
		if setting.has(k): m.set_shader_parameter(k, setting[k])
	# Issue 232 E18/BD8 sheet: the live star occlusion floor, overridable for the density sweep (default 0.15).
	var sf := OS.get_environment("VS_STAR_FLOOR")
	m.set_shader_parameter("star_floor", float(sf) if sf != "" else 0.15)
	m.set_shader_parameter("sun_dir", LOOK.sky_sun_direction())
	if LOOK.fleet_lighting_enabled():
		m.set_shader_parameter("reflection_sun_dir", LOOK.sun_direction())
		m.set_shader_parameter("fleet_reflections", true)
		m.set_shader_parameter("fleet_reflections_v2", LOOK.ship_look_v2_enabled())   # issue 1777: the extra lobes
		m.set_shader_parameter("fleet_shade_floor", LOOK.shade_spec_floor())   # issue 3020 r2: shadowed metal's floor
		if battle:
			m.set_shader_parameter("studio_enabled", true)
			m.set_shader_parameter("studio_tint", setting["c1"])   # faction gas in the region's light
		env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	m.set_shader_parameter("turn", Basis(Vector3.UP, -_yaw))
	# the panorama always rides on the sky material (shown only on the dead-star board): the battle keeps one Environment
	# and finds the painting on its sky's "pano" for the next battle
	if _pano != null:
		m.set_shader_parameter("pano", _pano)
	if bool(setting.get("deadstar", false)):
		# R2: the dead-star board keeps its painted sky; the gas goes over it at half strength, and no bright sun (the
		# painting's dim red dead sun is the light's source)
		m.set_shader_parameter("sun_k", 0.0)
		if _pano != null:
			m.set_shader_parameter("has_pano", 1.0)
			m.set_shader_parameter("neb_gain", 0.55)
	var s := Sky.new()
	s.sky_material = m
	s.radiance_size = SKY.battle_radiance_size(quality) if battle else Sky.RADIANCE_SIZE_256
	# issue 1434 (LOAD33c): the same importance-sampled radiance as QUALITY, spread over a few frames (the roughness
	# layers) instead of all in the one frame the sky or its nebula map changes; the finished reflections are the same
	s.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.sky = s
	SKEEP.event("world sky made")
	env.background_mode = Environment.BG_SKY
	_sky_mat = m
	_sky_env = env
	if bake:
		_bake_sky(lamps)


func _bake_sky(lamps: Array) -> void:
	pending_bakes += 1
	await _load_sky(lamps)
	pending_bakes -= 1


func _sky_hdr_enabled() -> bool:
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		return false
	var flag := OS.get_environment("VS_SKY_HDR_BAKE")
	if flag == "0":
		return false
	if flag == "1":
		return true
	if not _sky_preview_cfg.is_empty() and _sky_preview_cfg.has("hdr_sky_bake"):
		return bool(_sky_preview_cfg["hdr_sky_bake"])
	return true


func _sky_bake_inputs(lamps: Array, key_tag := "") -> Dictionary:
	var size := Vector2i(4096, 2048) if quality != "low" else Vector2i(2048, 1024)
	if OS.has_environment("VS_WORLD_PREVIEW"):   # software rendering in the cloud: small bakes
		size = Vector2i(768, 384)
	var key := "sky|%d|%s|%d%s" % [int(setting["seed"]), setting["region"], size.x, ("|" + key_tag) if key_tag != "" else ""]
	var bs: Dictionary = SKY.bake_view(setting)   # issue 1272: a stop mood never rebakes the sector's sky
	var params := {"seed": float(int(bs["seed"]) % 997) * 0.37, "c1": bs["c1"], "c2": bs["c2"], "c3": bs["c3"],
		"neb": float(bs["neb"]), "cover": float(bs["cover"]), "dust": float(bs["dust"]), "band": float(bs["band"]),
		"band_n": bs["band_n"], "feature": bs["feature"], "steps": 48 if quality == "max" else (40 if quality == "high" else 26),
		"lamp": PackedVector4Array(lamps), "gal": PackedVector4Array(SKY.galaxies(bs))}
	return {"key": key, "code": SKY.bake_code(), "params": params, "size": size}


func _load_sky(lamps: Array) -> void:
	var inp := _sky_bake_inputs(lamps)
	var mat := _sky_mat
	# Issue 1502 / 3539 (R556): default to RGBA16F on Forward+/Mobile; Compatibility and VS_SKY_HDR_BAKE=0 stay on RGBA8.
	var use_hdr := _sky_hdr_enabled()
	var req_key: String = _baker.request_bake(inp["key"], inp["code"], inp["params"], inp["size"], 32, false, false, use_hdr, not title_backdrop)
	sky_bake_key = req_key
	sky_bake_format = -1
	sky_bake_source = ""
	var ephemeral := title_backdrop and not BAKER.has_cached(req_key)
	if ephemeral and not _ephemeral_bakes.has(req_key):
		_ephemeral_bakes.append(req_key)
	var img: Image = await _baker.result(req_key)
	if not is_inside_tree() or img == null or not is_instance_valid(mat) or mat != _sky_mat or req_key != sky_bake_key:
		if ephemeral:
			BAKER.evict_ephemeral(req_key)
		return
	var tex := BAKER.texture(img, not title_backdrop)
	var src := BAKER.last_source(req_key)
	if ephemeral:
		BAKER.evict_ephemeral(req_key)
		if not BAKER.has_cached(req_key):
			_ephemeral_bakes.erase(req_key)
	mat.set_shader_parameter("neb_tex", tex)
	SKEEP.event("sky nebula map set (%dx%d)" % [img.get_width(), img.get_height()])
	mat.set_shader_parameter("has_neb", 1.0)
	sky_bake_format = img.get_format()
	sky_bake_source = src
	_sky_tex = tex
	for k in _mats: _sky_into(_mats[k])


# Issue 1502 / 2662 / 3539 look-dev helper: rebake the active battle's sky in RGBA8 or RGBA16F and return timing/format stats.
func rebake_sky_preview(half_float: bool, key_tag := "") -> Dictionary:
	if _baker == null or _sky_mat == null: return {}
	var inp := _sky_bake_inputs(_sky_lamps, key_tag)
	var t0 := Time.get_ticks_usec()
	var req_key: String = _baker.request_bake(inp["key"], inp["code"], inp["params"], inp["size"], 32, false, true, half_float)
	var img: Image = await _baker.result(req_key)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	if img == null or not is_instance_valid(_sky_mat): return {}
	var tex := BAKER.texture(img)
	_sky_mat.set_shader_parameter("neb_tex", tex)
	_sky_mat.set_shader_parameter("has_neb", 1.0)
	sky_bake_key = req_key
	sky_bake_format = img.get_format()
	sky_bake_source = BAKER.last_source(req_key)
	_sky_tex = tex
	for k in _mats: _sky_into(_mats[k])
	return {
		"cache_key": req_key,
		"half_float_requested": half_float,
		"format": img.get_format(),
		"is_rgbah": img.get_format() == Image.FORMAT_RGBAH,
		"source": sky_bake_source,
		"width": img.get_width(),
		"height": img.get_height(),
		"has_mipmaps": img.has_mipmaps(),
		"bytes": img.get_data().size(),
		"mib": snappedf(float(img.get_data().size()) / (1024.0 * 1024.0), 0.01),
		"elapsed_ms": snappedf(ms, 0.1),
		"image": img,
	}


static func _sky_asset(path: String) -> Texture2D:
	if _sky_assets.has(path):
		return _sky_assets[path]
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = ResourceLoader.load(path) as Texture2D
	if tex == null:
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null and not img.is_empty():
			img.generate_mipmaps()
			tex = ImageTexture.create_from_image(img)
	if tex != null:
		_sky_assets[path] = tex
	return tex


func _sync_sky_viewport_scale(override_height := 0.0) -> void:
	if _sky_mat == null: return
	var h := override_height
	var viewport_size := Vector2(h * 16.0 / 9.0, h)
	if h <= 0.0 and is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			viewport_size = vp.get_visible_rect().size
			h = viewport_size.y
			if _sky_vp != vp:
				if _sky_vp != null and is_instance_valid(_sky_vp) and _sky_vp.size_changed.is_connected(_sync_sky_viewport_scale):
					_sky_vp.size_changed.disconnect(_sync_sky_viewport_scale)
				_sky_vp = vp
				if not vp.size_changed.is_connected(_sync_sky_viewport_scale):
					vp.size_changed.connect(_sync_sky_viewport_scale)
	if h <= 0.0:
		h = 1080.0
		viewport_size = Vector2(1920.0, h)
	_sky_mat.set_shader_parameter("hs_dither_tiles", viewport_size / 32.0)
	var style := float(_sky_mat.get_shader_parameter("star_style"))
	_sky_mat.set_shader_parameter("star_px_scale", (1080.0 / maxf(h, 720.0)) if style >= 0.5 else 1.0)


const SKY_BASE_PARAMS := [
	"neb_tex", "has_neb", "neb_gain", "space_gain", "visible_gain", "lobe_gain", "map_sun_dir", "map_saturation", "map_heat", "map_star_void",
	"mood_tint", "mood_mix", "mood_gain", "mood_dim", "seed", "star_k", "star_floor", "band_n", "band",
	"lamp", "lamp_col", "sun_dir", "sun_col", "px", "turn", "pano", "has_pano", "sun_k", "dawn", "dawn_dir",
	"fleet_reflections", "fleet_reflections_v2", "fleet_shade_floor", "reflection_sun_dir", "studio_enabled", "studio_tint",
]


# Capture can override the same renderer without changing its player defaults.
func apply_sky_preview(cfg: Dictionary) -> Dictionary:
	_sky_preview_cfg = cfg.duplicate(true)
	return _configure_sky(cfg)


func has_player_sky() -> bool:
	var wants_gal := SKY.is_galaxy_companion(String(_sky_player_cfg.get("companion", "")))
	var stage := int(_sky_player_cfg.get("stage", 0))
	var local_sun := stage >= 3 and not _dead_star_body.is_empty()
	return not _sky_player_cfg.is_empty() and _sky_preview_cfg.is_empty() and _sky_mat != null \
		and _sky_mat.shader.code == SKY.SKY_PREVIEW and int(_sky_mat.get_shader_parameter("hs_stage")) == stage \
		and float(_sky_mat.get_shader_parameter("hs_enabled")) == (0.0 if local_sun else 1.0) \
		and bool(_sky_mat.get_shader_parameter("hs_crown")) == (not local_sun and bool(_sky_player_cfg.get("hs_crown", false))) \
		and (not wants_gal or float(_sky_mat.get_shader_parameter("gal_enabled")) > 0.5)


func set_sky_accessibility(motion: bool, flashing: bool, scene_time: float) -> void:
	_reduce_motion = motion
	_reduce_flashing = flashing
	if not _dead_star_body.is_empty():
		set_hollow_sun_accessibility(_dead_star_body, motion, flashing, scene_time, _dawn_gain_scale(_finale_stage))
	if is_instance_valid(_living) and _living.has_method("set_well_accessibility"):
		_living.set_well_accessibility(motion, flashing, scene_time)
	if not has_player_sky():
		return
	var sp := HS_SKY.stage_spec(int(_sky_player_cfg["stage"]))
	if bool(_sky_player_cfg["reduce_motion"]) != motion:
		_sky_player_cfg["reduce_motion"] = motion
		var low_sky := String(_sky_player_cfg.get("quality", quality)) == "low"
		var speed := 0.0 if (motion or low_sky) else float(sp["spin_speed"])
		var old_speed := float(_sky_mat.get_shader_parameter("hs_spin_speed"))
		if not is_equal_approx(old_speed, speed):
			var offset := float(_sky_mat.get_shader_parameter("hs_spin_offset"))
			_sky_mat.set_shader_parameter("hs_spin_offset", offset + scene_time * (old_speed - speed))
			_sky_mat.set_shader_parameter("hs_spin_speed", speed)
	if bool(_sky_player_cfg["reduce_flashing"]) != flashing:
		_sky_player_cfg["reduce_flashing"] = flashing
		_sky_mat.set_shader_parameter("hs_ring_peak", float(sp["ring_peak"]) * (0.88 if flashing else 1.0))


func _live_scene_time(cfg: Dictionary) -> float:
	if cfg.has("scene_time"):
		return float(cfg["scene_time"])
	if _fx != null and is_instance_valid(_fx) and "now" in _fx:
		return float(_fx.now)
	var par := get_parent()
	if par != null and "gfx" in par:
		var pg: Variant = par.get("gfx")
		if pg != null and is_instance_valid(pg) and "now" in pg:
			return float(pg.now)
	return _clock_t


func _configure_sky(cfg: Dictionary) -> Dictionary:
	if _sky_mat == null: return {}
	if _sky_mat.shader.code != SKY.SKY_PREVIEW:
		# The capture tool can opt a live battle in after its ordinary bake.
		# Carry its uniforms over, including the current bake and environment settings.
		var carried := {}
		for name in SKY_BASE_PARAMS:
			var value: Variant = _sky_mat.get_shader_parameter(name)
			if value != null: carried[name] = value
		_sky_mat.shader = SKEEP.of(SKY.SKY_PREVIEW)
		for name in carried:
			_sky_mat.set_shader_parameter(name, carried[name])
	# The sky already models its own foreground gas. Don't add the board's froxel haze to
	# the infinite backdrop too: it lifts even a zero-light horizon to gray in the capture.
	# This leaves volumetric fog on the ships and terrain, and leaves the title sky unchanged.
	if _sky_env != null:
		_sky_env.volumetric_fog_sky_affect = 0.0
	var q := String(cfg.get("quality", quality))
	var low := q == "low"
	var stage := clampi(int(cfg.get("stage", 0)), 0, 3)
	var companion := String(cfg.get("companion", ""))
	var star_mode := String(cfg.get("star_style", "legacy"))
	var reduce_motion := bool(cfg.get("reduce_motion", false))
	var reduce_flashing := bool(cfg.get("reduce_flashing", false))
	var deadstar := bool(setting.get("deadstar", false))
	var show_sun := stage >= 1 and (not deadstar or bool(cfg.get("force_on_deadstar", false)))
	# A playable Sun hides the sky disc but keeps the stage, key and reflection bearing.
	var bind_sun := show_sun or (stage >= 3 and deadstar and is_same(cfg, _sky_player_cfg))
	var seed_val := int(cfg.get("seed", _sky_seed))
	var lm: Dictionary = SKY.place_landmarks(seed_val, setting, _yaw, _planet_dir, _planet_ang, cfg)
	var sun_world: Vector3 = lm["hs_world"] if bind_sun else Vector3.ZERO
	if is_instance_valid(_sky_key):
		LOOK.aim_key(_sky_key, sun_world)
	if LOOK.fleet_lighting_enabled():
		_sky_mat.set_shader_parameter("reflection_sun_dir", LOOK.sun_direction(sun_world))

	if bind_sun:
		var sp := HS_SKY.stage_spec(stage)
		var size_scale: float = lm["hs_size_scale"]
		var hs_ang := HS_SKY.sky_half_width(stage, size_scale)
		var hs_cone := HS_SKY.sky_support_radius(stage, size_scale)
		var hs_extent := HS_SKY.sky_disc_extent(stage, size_scale)
		var spin_s := 0.0 if (low or reduce_motion or not bool(cfg.get("animate_disc", true))) else float(sp["spin_speed"])
		var spin_offset := float(cfg.get("spin_offset", 0.0))
		if not cfg.has("spin_offset") and _sky_mat.shader.code == SKY.SKY_PREVIEW:
			var raw_en: Variant = _sky_mat.get_shader_parameter("hs_enabled")
			var raw_st: Variant = _sky_mat.get_shader_parameter("hs_stage")
			if raw_en != null and float(raw_en) > 0.5 and raw_st != null and int(raw_st) == stage:
				var raw_old_s: Variant = _sky_mat.get_shader_parameter("hs_spin_speed")
				var raw_old_off: Variant = _sky_mat.get_shader_parameter("hs_spin_offset")
				var old_s := 0.0 if raw_old_s == null else float(raw_old_s)
				var old_off := 0.0 if raw_old_off == null else float(raw_old_off)
				var scene_time := _live_scene_time(cfg)
				spin_offset = old_off + scene_time * (old_s - spin_s)
		_sky_mat.set_shader_parameter("hs_enabled", 1.0 if show_sun else 0.0)
		_sky_mat.set_shader_parameter("hs_stage", stage)
		_sky_mat.set_shader_parameter("hs_dir", lm["hs_dir"])
		_sky_mat.set_shader_parameter("hs_right", lm["hs_right"])
		_sky_mat.set_shader_parameter("hs_up", lm["hs_up"])
		_sky_mat.set_shader_parameter("hs_ang", hs_ang)
		_sky_mat.set_shader_parameter("hs_disc_extent", hs_extent)
		_sky_mat.set_shader_parameter("hs_cos_cone", cos(hs_cone))
		_sky_mat.set_shader_parameter("hs_gain", float(sp["gain"]) * float(cfg.get("hs_gain_scale", 1.0)))
		_sky_mat.set_shader_parameter("hs_tilt", float(sp["tilt"]))
		_sky_mat.set_shader_parameter("hs_r_out", float(sp["r_out"]))
		_sky_mat.set_shader_parameter("hs_turb", float(sp["turb"]))
		_sky_mat.set_shader_parameter("hs_doppler", float(sp["doppler"]))
		_sky_mat.set_shader_parameter("hs_ring_peak", float(sp["ring_peak"]) * (0.88 if reduce_flashing else 1.0))
		_sky_mat.set_shader_parameter("hs_spin_speed", spin_s)
		_sky_mat.set_shader_parameter("hs_spin_offset", spin_offset)
		_sky_mat.set_shader_parameter("hs_quality", 0 if low else 2)
		_sky_mat.set_shader_parameter("hs_lensing", 1.0 if bool(cfg.get("hs_lensing", true)) else 0.0)
		_sky_mat.set_shader_parameter("hs_fine_march", bool(cfg.get("hs_fine_march", false)))
		_sky_mat.set_shader_parameter("hs_crown", show_sun and bool(cfg.get("hs_crown", false)))
		_sky_mat.set_shader_parameter("hs_dither_tex", _sky_asset("res://world/sky/hs_dither.png"))
		if not low:
			var dtex := _sky_asset("res://world/sky/hs_disc_detail.png")
			if dtex != null:
				_sky_mat.set_shader_parameter("hs_disc_tex", dtex)
		_sky_mat.set_shader_parameter("sun_k", 0.0)
		lm["hs_cone"] = hs_cone
		lm["hs_ang"] = hs_ang
		lm["hs_extent"] = hs_extent
	else:
		_sky_mat.set_shader_parameter("hs_enabled", 0.0)
		_sky_mat.set_shader_parameter("hs_stage", 0)
		_sky_mat.set_shader_parameter("hs_crown", false)
		_sky_mat.set_shader_parameter("sun_k", 0.0 if deadstar or not bool(cfg.get("legacy_sun", true)) else 1.0)
		lm["hs_cone"] = 0.0
		lm["hs_ang"] = 0.0

	# The foreground gas remains at the same bearing with or without the P1 emission.
	_sky_mat.set_shader_parameter("gal_dir", lm["gal_dir"])
	_sky_mat.set_shader_parameter("nebula_bank_dir", lm["bank_dir"])
	var default_gal_res := SKY.galaxy_res_for_quality(q)
	var gal_res := int(cfg.get("galaxy_res", default_gal_res))
	if gal_res not in [512, 1024, 2048]: gal_res = default_gal_res
	var gal_plate := SKY.resolve_galaxy_plate(companion, String(cfg.get("galaxy_plate", "")))
	if not gal_plate.is_empty():
		var gal_path := SKY.galaxy_plate_path(gal_plate, gal_res)
		var gtex := _sky_asset(gal_path)
		var gw_half := float(lm["gal_half_w"])
		var gh_half := float(lm["gal_half_h"])
		var gcone := float(lm["gal_support"])
		_sky_mat.set_shader_parameter("gal_enabled", 1.0 if gtex != null else 0.0)
		if gtex != null:
			_sky_mat.set_shader_parameter("gal_tex", gtex)
		_sky_mat.set_shader_parameter("gal_right", lm["gal_right"])
		_sky_mat.set_shader_parameter("gal_up", lm["gal_up"])
		_sky_mat.set_shader_parameter("gal_half_w", gw_half)
		_sky_mat.set_shader_parameter("gal_half_h", gh_half)
		_sky_mat.set_shader_parameter("gal_cos_cone", cos(gcone))
		_sky_mat.set_shader_parameter("gal_gain", float(cfg.get("gal_gain", 1.38)))
		lm["gal_cone"] = gcone
		lm["galaxy_res"] = gal_res
		lm["gal_plate"] = gal_plate
		lm["gal_tex_path"] = gal_path
	else:
		_sky_mat.set_shader_parameter("gal_enabled", 0.0)
		_sky_mat.set_shader_parameter("gal_tex", null)
		lm["gal_cone"] = 0.0
		lm["gal_plate"] = ""
		lm["gal_tex_path"] = ""

	var stb := star_mode.to_upper() == "STB" or star_mode.to_upper() == "ST-B"
	_sky_mat.set_shader_parameter("star_style", 1.0 if stb else 0.0)
	var sf := OS.get_environment("VS_STAR_FLOOR")
	var default_sf := 0.0 if stb else 0.15
	_sky_mat.set_shader_parameter("star_floor", float(sf) if sf != "" else default_sf)
	_sync_sky_viewport_scale(float(cfg.get("viewport_height", 0.0)))

	var gas_det := bool(cfg.get("gas_detail", true)) and not low
	_sky_mat.set_shader_parameter("gas_detail_k", (0.20 if q == "max" else 0.14) if gas_det else 0.0)
	_sky_mat.set_shader_parameter("gas_detail_octs", 2 if q == "max" else 1)
	_sky_mat.set_shader_parameter("space_gain", float(cfg.get("space_gain", 1.0)))
	_sky_mat.set_shader_parameter("lobe_gain", float(cfg.get("lobe_gain", 1.0)))
	_sky_mat.set_shader_parameter("map_cohesion", float(cfg.get("map_cohesion", 0.0)))
	_sky_mat.set_shader_parameter("map_sun_glow", float(cfg.get("map_sun_glow", 0.0)))
	_sky_mat.set_shader_parameter("map_gal_soft", float(cfg.get("map_gal_soft", 0.0)))
	var raw_c1: Variant = cfg.get("map_neb_c1", Vector3.ZERO)
	var raw_c2: Variant = cfg.get("map_neb_c2", Vector3.ZERO)
	var raw_c3: Variant = cfg.get("map_neb_c3", Vector3.ZERO)
	_sky_mat.set_shader_parameter("map_neb_c1", raw_c1 if raw_c1 is Vector3 else Vector3.ZERO)
	_sky_mat.set_shader_parameter("map_neb_c2", raw_c2 if raw_c2 is Vector3 else Vector3.ZERO)
	_sky_mat.set_shader_parameter("map_neb_c3", raw_c3 if raw_c3 is Vector3 else Vector3.ZERO)
	var raw_neb_rot: Variant = cfg.get("map_neb_rot", Basis.IDENTITY)
	_sky_mat.set_shader_parameter("map_neb_rot", raw_neb_rot if raw_neb_rot is Basis else Basis.IDENTITY)
	var raw_plane_n: Variant = cfg.get("map_plane_n", Vector4.ZERO)
	_sky_mat.set_shader_parameter("map_plane_n", raw_plane_n if raw_plane_n is Vector4 else Vector4.ZERO)
	_sky_mat.set_shader_parameter("map_plane_width", float(cfg.get("map_plane_width", 0.16)))
	_sky_mat.set_shader_parameter("use_local_t", 1.0 if bool(cfg.get("use_local_t", false)) else 0.0)
	_sky_mat.set_shader_parameter("local_t", float(cfg.get("local_t", 0.0)))

	_sky_landmarks = lm
	_apply_landmark_sky()   # issue 3062: a preview shader swap above drops uniforms it does not carry
	if not _sky_refl_logged:
		_sky_refl_logged = true
		print("[world] sky reflection capture: stage=%d companion=%s plate=%s star=%s galaxy_res=%d quality=%s reduce_motion=%s" % [
			stage if bind_sun else 0, companion if companion != "" else "none",
			gal_plate if gal_plate != "" else "none", "ST-B" if stb else "legacy", gal_res, q, str(reduce_motion)])
	return lm


# ---------------------------------------------------------------- the landmark light (issue 3062, R554 item 2)

# Points the battle's lights at this board's landmark (LOOK.landmark_rig says how) and gives the sky's reflection pass the
# planet or the dead-star disc at its real bearing. Runs on every build, so a kept battle stage never carries the last
# board's light.
func _landmark_light(map: Dictionary, hw: Callable, deadstar: bool, bseed: int, remnant := false) -> void:
	var ctx := {"quality": quality, "board_c": _center}
	var board_planet: bool = map.get("planet") is Dictionary and (map["planet"] as Dictionary).has("q")
	var planet_dir := Vector3.ZERO
	var planet_col := Color(0.55, 0.65, 0.85)
	var planet_ang := 0.0
	if deadstar:
		ctx["disc"] = _disc_light
		ctx["well"] = _well
		var far := 0.0
		for c in [Vector3(_lo.x, 0, _lo.z), Vector3(_lo.x, 0, _hi.z), Vector3(_hi.x, 0, _lo.z), Vector3(_hi.x, 0, _hi.z)]:
			far = maxf(far, (c as Vector3).distance_to(Vector3(_well.x, 0.0, _well.z)))
		ctx["board_far"] = far
	elif board_planet:
		var pl: Dictionary = map["planet"]
		var pp: Vector3 = hw.call(int(pl["q"]), int(pl["r"]))
		var d := pp - _center
		d.y = 0.0
		var looks: Array = load("res://render/board.gd").PLANET_LOOKS
		var L: Dictionary = PL.BOARD_LOOKS.get(int(looks[posmod(bseed, looks.size())]), PL.BOARD_LOOKS[0])
		var c: Vector3 = L.get("a", L["flat"])
		planet_col = Color(c.x, c.y, c.z).lerp(Color((L["atmo"] as Vector3).x, (L["atmo"] as Vector3).y, (L["atmo"] as Vector3).z), 0.25)
		# the board planet is half sunk under the board: its light comes from its lit cap, a little below level
		planet_dir = (d.normalized() + Vector3(0, -0.15, 0)).normalized() if d.length() > 1.0 else Vector3(0, -1, 0)
		planet_ang = 0.6
	elif _planet_dir != Vector3.ZERO:
		var P: Dictionary = setting["planet"]
		var a: Vector3 = P["a"]
		var at: Vector3 = P.get("atmo", Vector3.ZERO)
		planet_col = Color(a.x, a.y, a.z).lerp(Color(at.x, at.y, at.z), 0.25 if at.length() > 0.01 else 0.0)
		planet_dir = _planet_dir
		planet_ang = _planet_ang
	var kind := LOOK.landmark_kind(deadstar, planet_dir != Vector3.ZERO)
	ctx["kind"] = kind
	ctx["planet_dir"] = planet_dir
	ctx["planet_col"] = planet_col
	_landmark = LOOK.landmark_rig(_sky_key, ctx)
	# Keep the calibrated energies and directions. Only a staged local remnant changes the rig's colour.
	if deadstar and remnant:
		_look["rim_col"] = Vector3(REMNANT_LIGHT.r, REMNANT_LIGHT.g, REMNANT_LIGHT.b)
		if _disc_light != null:
			_disc_light.light_color = REMNANT_LIGHT
		_landmark["sun_col"] = REMNANT_LIGHT
		if _sky_key != null and _sky_key.get_parent() != null:
			var rig := _sky_key.get_parent()
			var light := rig.get_node_or_null("LookDiscKey") as DirectionalLight3D
			if light != null: light.light_color = REMNANT_LIGHT
			var L := LOOK.landmark_of(kind)
			for n in ["LookRim", "LookRimSoft"]:
				var rim := rig.get_node_or_null(n)
				if rim != null:
					rim.call("set_landmark", REMNANT_LIGHT, L.rim_mix, L.rim_turn, _well)
					if n == "LookRim": _landmark["rim_col"] = rim.light_color
			var front := rig.get_node_or_null("LookFront")
			if front != null:
				front.call("set_landmark", REMNANT_LIGHT, LOOK.front_of().tint, 0.0)
				_landmark["front_col"] = front.light_color
	var gas_col: Color = _landmark.get("sun_col", LOOK.KEY_COL)
	if kind == "open":
		gas_col = Color(1.0, 0.88, 0.72)
	_landmark["sun_col"] = gas_col
	if get_parent() != null:
		LOOK.align_fog_key(get_parent(), _landmark.get("key_dir", LOOK.sky_sun_direction()), gas_col)
	if _living != null and is_instance_valid(_living) and _living.has_method("sync_landmark_light"):
		_living.sync_landmark_light()
	# the sky's reflection pass (world_sky.gd LANDMARK_REFLECTIONS)
	var R := LOOK.refl_of()
	var sky := {"star_dim": LOOK.STAR_DIM, "refl_sky_gain": float(R["sky_gain"]),
		"refl_planet_k": 0.0, "refl_well_k": 0.0}
	if kind == "planet":
		var lit := planet_col.srgb_to_linear()
		sky["refl_planet_dir"] = planet_dir
		sky["refl_planet_ang"] = clampf(planet_ang, 0.02, 0.9)
		sky["refl_planet_col"] = Vector3(lit.r, lit.g, lit.b)
		sky["refl_planet_k"] = float(R["planet_k"])
	elif kind == "deadstar":
		var to_well: Vector3 = _landmark.get("disc_dir", _landmark.get("key_dir", Vector3.ZERO))   # the true disc, not its lit angle
		var wc: Color = REMNANT_LIGHT if remnant else R["well_col"]
		sky["refl_well_dir"] = to_well
		sky["refl_well_col"] = Vector3(wc.r, wc.g, wc.b)
		sky["refl_well_k"] = float(R["well_k"])
	_landmark_sky = sky
	_apply_landmark_sky()
	notes.append("landmark light: %s" % kind)


# Issue 4557: the Hollow Sun is placed last because it keeps clear of the backdrop planet (world_sky.gd place_landmarks). Once
# it is known, the backdrop bodies turn their lit side to it, and the board beside this world lights its own planet from it.
func _sync_sun() -> void:
	if not _landmark.has("key_dir"):
		return
	for body in _sun_bodies:
		(body[0] as ShaderMaterial).set_shader_parameter("sun", _body_sun(body[1]))
	var p := get_parent()
	var board: Variant = p.get("board") if p != null else null
	if is_instance_valid(board) and board.has_method("set_sun_dir"):
		board.set_sun_dir(_landmark["key_dir"])


func _apply_landmark_sky() -> void:
	if _sky_mat == null:
		return
	for k in _landmark_sky:
		_sky_mat.set_shader_parameter(k, _landmark_sky[k])


# What the landmark light did on this board (the probe reads it).
func landmark_info() -> Dictionary:
	return _landmark.duplicate()


# ---------------------------------------------------------------- the system: planet, rings, moons

const DIST := 3300.0


# Keep the same first four draws for the rendered planet and the capture check.
static func _planet_framing(s: Dictionary, turn: Basis, r: RandomNumberGenerator) -> Dictionary:
	r.seed = int(s["seed"]) * 11 + 3
	var side := -1.0 if r.randf() < 0.5 else 1.0
	var giant: bool = int(s["planet"]["kind"]) <= 1
	var ang := r.randf_range(0.15, 0.18) if giant else r.randf_range(0.11, 0.14)
	ang *= float(s.get("frame_scale", 1.0))   # issue 1272 stop framing (boss stops bring the planet nearer)
	var az := side * (r.randf_range(0.36, 0.5) + float(s.get("frame_az", 0.0)))
	var el := -r.randf_range(0.17, 0.22)
	var dir := turn * Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
	return {"side": side, "angle": ang, "dir": dir}


# The planet beyond the far side of the board, to one side and a little below the horizon, so the default battle camera
# (looking down about 34 degrees toward -z) has it filling an upper corner; moons elsewhere in that sky. with_planet off
# (planet maps, where the board has its own planet): the moons only.
func system(with_planet: bool) -> void:
	var P: Dictionary = setting["planet"]
	var r := RandomNumberGenerator.new()
	var turn := Basis(Vector3.UP, _yaw)
	var planet_frame := _planet_framing(setting, turn, r)
	var side: float = planet_frame["side"]
	var ang: float = planet_frame["angle"]
	var dir: Vector3 = planet_frame["dir"]
	var bake_q := _planet_size()
	if with_planet:
		_planet_dir = dir
		_planet_ang = ang
		var R := DIST * sin(ang)
		var tilt := Basis(Vector3(0, 0, 1), side * r.randf_range(0.18, 0.42)) * Basis(Vector3(1, 0, 0), r.randf_range(-0.25, 0.1))
		var node := _sphere(_center + dir * DIST, R, tilt, P, int(setting["seed"]), bake_q, r.randf_range(0.002, 0.006), Vector3.ONE, true)
		_planet_pos = node.position
		_planet_R = R
		if bool(P.get("rings", false)):
			_rings(node.position, R, tilt, P, r)
			_ring_n = (tilt * Vector3.UP).normalized()
	# moons: none alike (size, surface, tint and turn all differ), never over the planet
	var moons := int(P.get("moons", 1)) if with_planet else 1 + r.randi() % 2
	var placed: Array = []
	var tries := 0
	while placed.size() < moons and tries < 40:
		tries += 1
		var maz := r.randf_range(-0.95, 0.95)
		var mel := -r.randf_range(0.04, 0.42)
		var mdir := turn * Vector3(sin(maz) * cos(mel), sin(mel), -cos(maz) * cos(mel))
		var mang := r.randf_range(0.03, 0.04)
		if _planet_dir != Vector3.ZERO and acos(clampf(mdir.dot(_planet_dir), -1, 1)) < _planet_ang + mang + 0.04:
			continue
		var bad := false
		for q in placed:
			if acos(clampf(mdir.dot(q[0]), -1, 1)) < mang + q[1] + 0.05:
				bad = true
		if bad:
			continue
		var dist := DIST * r.randf_range(0.8, 1.15)
		if _through_board(_center + mdir * dist, 40.0 + dist * sin(mang)):
			continue
		placed.append([mdir, mang])
		# issue 1765: each moon its own mineral (grey highland, rust regolith, dark basalt, pale ice), high contrast
		var ML: Dictionary = MOON_LOOKS[posmod(int(setting["seed"]) * 7 + placed.size(), MOON_LOOKS.size())]
		var mkind := int(ML["kind"])
		var tints := [Vector3(1.0, 0.97, 0.93), Vector3(0.94, 0.93, 0.92), Vector3(1.0, 0.92, 0.84), Vector3(0.95, 0.97, 1.02)]
		var MP := {"kind": mkind, "a": ML["a"], "b": ML["b"], "c": ML["c"], "atmo": Vector3.ZERO, "rings": false}
		var mq := _planet_size(true)
		_sphere(_center + mdir * dist, dist * sin(mang), Basis(Vector3(r.randfn(), r.randfn(), r.randfn()).normalized(), r.randf() * TAU), MP,
			mkind * 1000 + int(setting["seed"]) % 7 + placed.size() * 101, mq, r.randf_range(0.0, 0.004), tints[placed.size() % tints.size()] * r.randf_range(0.8, 1.1), false)
	notes.append("system: %s, %d moons" % [("planet %d" % int(setting["planet_i"])) if with_planet else "no backdrop planet (the board has one)", placed.size()])


# Issue 1765: the moons' minerals (world_planet.gd recipe kind 4 cratered, 5 ice). No two moons of one sky share a look
# unless the sky has more moons than looks.
const MOON_LOOKS := [
	# Nov 23: lifted back into band 2 after the land noise's finer layers were turned (it fell to 0.026)
	{"kind": 4, "a": Vector3(0.6, 0.58, 0.54), "b": Vector3(0.25, 0.235, 0.22), "c": Vector3(0.8, 0.78, 0.74)},
	{"kind": 4, "a": Vector3(0.64, 0.45, 0.32), "b": Vector3(0.26, 0.16, 0.11), "c": Vector3(0.84, 0.66, 0.5)},
	# Wave 0 (Nov 23): the basalt moon read as a second grey highland moon; it is now a cool dark slate with bright rays
	{"kind": 4, "a": Vector3(0.42, 0.45, 0.48), "b": Vector3(0.11, 0.125, 0.14), "c": Vector3(0.8, 0.82, 0.84)},
	{"kind": 5, "a": Vector3(0.84, 0.87, 0.9), "b": Vector3(0.44, 0.3, 0.2), "c": Vector3(0.5, 0.64, 0.8)},
]


# r9: the light on a planet or moon. The battle's key light comes from behind the default camera, which lit every planet
# full face on (a flat disc, no terminator, its night lights and limb glow never seen). Far bodies take their own sun
# from the key light's side of the screen, about 70 degrees round from the viewer, so each shows a lit face, a soft
# terminator and a night side. Nobody can check the angle against the ships 3,000 units away; the side stays true.
# Issue 4557: that side is this battle's Hollow Sun's (_sync_sun asks again once it is placed), not the old fixed sun's.
func _body_sun(pos: Vector3) -> Vector3:
	var to_view := (_center - pos).normalized()
	var right := (-to_view).cross(Vector3.UP)
	var sun: Vector3 = _landmark.get("key_dir", LOOK.sky_sun_direction())
	if right.length() < 1e-3:
		return sun
	right = right.normalized()
	var s := 1.0 if sun.dot(right) >= 0.0 else -1.0
	return (to_view * 0.34 + right * s * 0.88 + Vector3.UP * 0.33).normalized()


func _sphere(pos: Vector3, R: float, basis: Basis, P: Dictionary, bake_seed: int, bake_size: Vector2i, spin: float, tint: Vector3, main: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 128 if main else 48
	sm.rings = 64 if main else 24
	mi.mesh = sm
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(PL.SPHERE)   # issue 1434: one compiled shader per code
	m.shader = sh
	m.set_shader_parameter("flat_col", (P["a"] as Vector3) * 0.6)
	m.set_shader_parameter("sun", _body_sun(pos))
	_sun_bodies.append([m, pos])
	var atmo: Vector3 = P.get("atmo", Vector3.ZERO)
	m.set_shader_parameter("atmo", atmo)
	m.set_shader_parameter("atmo_k", 0.0 if atmo.length() < 0.01 else (0.8 if int(P["kind"]) == 2 else 0.55))
	m.set_shader_parameter("spin", spin)
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("light", 0.6 if main else 0.6)
	m.set_shader_parameter("rough", 1.0 if int(P["kind"]) >= 2 else 0.25)
	if bool(P.get("rings", false)):
		m.set_shader_parameter("ring", Vector4((basis * Vector3.UP).x, (basis * Vector3.UP).y, (basis * Vector3.UP).z, 1.0))
		m.set_shader_parameter("ring_r", Vector2(1.3, 2.3))
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = Transform3D(basis.scaled(Vector3.ONE * R), pos)
	mi.extra_cull_margin = R
	add_child(mi)
	if atmo.length() > 0.01:
		var sh2 := MeshInstance3D.new()
		var sm2 := SphereMesh.new()
		sm2.radius = 1.0
		sm2.height = 2.0
		sm2.radial_segments = 96
		sm2.rings = 48
		sh2.mesh = sm2
		var am := ShaderMaterial.new()
		var ash: Shader = SKEEP.of(PL.ATMO)   # issue 1434: one compiled shader per code
		am.shader = ash
		am.set_shader_parameter("atmo", atmo)
		am.set_shader_parameter("sun", _body_sun(pos))
		_sun_bodies.append([am, pos])
		am.set_shader_parameter("shell", 1.035)
		am.set_shader_parameter("k", 0.9 if int(P["kind"]) == 2 else 0.6)
		# far things draw first among the see-through ones, so the board's underlay covers them (r6: the glow's rim
		# showed across the board)
		am.render_priority = -60
		sh2.material_override = am
		sh2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sh2.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * R * 1.035), pos)
		add_child(sh2)
	var key := "planet|%d|%d|%d" % [int(P["kind"]), bake_seed, bake_size.x]
	_bake_planet(m, key, P, bake_seed, bake_size)
	return mi


func _bake_planet(m: ShaderMaterial, key: String, P: Dictionary, bake_seed: int, size: Vector2i) -> void:
	pending_bakes += 1
	await _load_planet(m, key, P, bake_seed, size)
	pending_bakes -= 1


func _load_planet(m: ShaderMaterial, key: String, P: Dictionary, bake_seed: int, size: Vector2i) -> void:
	var generation := _planet_generation
	var persist := not title_backdrop
	var maps := await PL.backdrop_maps(_baker, key, P, bake_seed, size, persist)
	if generation != _planet_generation or _parked() or is_queued_for_deletion() or maps.has(null):
		return
	# Keep the fallback intact until both uploads succeed. No frame boundary
	# between changing the two samplers and enabling them on the sphere.
	var a := BAKER.texture(maps[0], persist)
	var b := BAKER.texture(maps[1], persist)
	if a == null or b == null:
		return
	m.set_shader_parameter("tex_a", a)
	m.set_shader_parameter("tex_b", b)
	m.set_shader_parameter("has_tex", 1.0)
	SKEEP.event("backdrop planet maps set")


func _rings(pos: Vector3, R: float, basis: Basis, P: Dictionary, r: RandomNumberGenerator) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _annulus(1.3, 2.3, 256, 1)
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(PL.RING)   # issue 1434: one compiled shader per code
	m.shader = sh
	m.set_shader_parameter("sun", _body_sun(pos))
	_sun_bodies.append([m, pos])
	m.set_shader_parameter("col_a", (P["c"] as Vector3) * 0.9)
	m.set_shader_parameter("col_b", (P["b"] as Vector3) * 1.2)
	m.set_shader_parameter("seed", r.randf() * 50.0)
	m.set_shader_parameter("ring_r", Vector2(1.3, 2.3))
	m.set_shader_parameter("light", 0.55)
	m.render_priority = -60
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = Transform3D(basis.scaled(Vector3.ONE * R), pos)
	mi.extra_cull_margin = R * 2.5
	add_child(mi)

# ---------------------------------------------------------------- the dead star

## Shared 3D lensed Hollow Sun body (black core, seam-free inner/outer accretion disc, volumetric haze,
## gravitational lens + photon ring). Used by battle dead_star(), flagship podium build_hollow_sun_backdrop(),
## and the 3D campaign sector map (map3d_system.gd hollow_sun()) at each scene's own radius and tilt.
static func build_hollow_sun_body(parent: Node3D, c: Vector3, core_r: float, opts: Dictionary = {}) -> Dictionary:
	var w := new()
	var merged := opts.duplicate()
	merged["parent"] = parent
	merged["core_r"] = core_r
	merged["record_well"] = false
	merged["add_light"] = false
	var body := w.dead_star(c, core_r / (15.0 * HS_SKY.DEFAULT_SIZE_SCALE), merged)
	w.free()
	return body


static func _finale_rim_caps(core_r: float, flashing: bool, low: bool) -> Array[Vector4]:
	if core_r <= 0.0:
		return [Vector4.ZERO, Vector4.ZERO]
	var c_in := 1.05 if flashing else 1.65
	var c_out := 0.53 if flashing else 0.65
	var dk := 1.0 if low else 0.70
	var hk := 0.0 if low else 0.15
	return [Vector4(core_r * 1.48, core_r * 2.02, c_in * dk, c_out * dk),
		Vector4(core_r * 1.48, core_r * 2.02, c_in * hk, c_out * hk)]


static func set_hollow_sun_accessibility(body: Dictionary, motion: bool, flashing: bool,
		scene_time := 0.0, dawn_k := 1.0) -> void:
	var mats: Dictionary = body.get("materials", {})
	if mats.is_empty():
		return
	var base_spin := float(mats.get("base_spin", 0.35))
	var new_spin := 0.0 if motion else base_spin
	var spin_mats: Array[ShaderMaterial] = []
	for key in ["disc", "disc_soft", "lens"]:
		var mat: Variant = mats.get(key, null)
		if mat is ShaderMaterial and is_instance_valid(mat):
			spin_mats.append(mat as ShaderMaterial)
	for hm in mats.get("haze", []):
		if hm is ShaderMaterial and is_instance_valid(hm):
			spin_mats.append(hm as ShaderMaterial)
	for m: ShaderMaterial in spin_mats:
		var raw_old: Variant = m.get_shader_parameter("spin")
		var old_spin := base_spin if raw_old == null else float(raw_old)
		if not is_equal_approx(old_spin, new_spin):
			var raw_phase: Variant = m.get_shader_parameter("spin_phase")
			var old_phase := 0.0 if raw_phase == null else float(raw_phase)
			var raw_use_local: Variant = m.get_shader_parameter("use_local_t")
			var use_local := raw_use_local != null and float(raw_use_local) > 0.5
			var raw_local: Variant = m.get_shader_parameter("local_t")
			var t_now := float(raw_local) if (use_local and raw_local != null) else scene_time
			m.set_shader_parameter("spin_phase", old_phase + t_now * (old_spin - new_spin))
			m.set_shader_parameter("spin", new_spin)
	var lm: Variant = mats.get("lens", null)
	if lm is ShaderMaterial and is_instance_valid(lm):
		var flash_k := 0.88 if flashing else 1.0
		(lm as ShaderMaterial).set_shader_parameter("spin_dir", -1.0 if base_spin < 0.0 else 1.0)
		(lm as ShaderMaterial).set_shader_parameter("calm", 1.0 if (motion or flashing) else 0.0)
		(lm as ShaderMaterial).set_shader_parameter("crown_caps", Vector2(1.05, 1.35) if flashing else Vector2(1.65, 2.15))
		(lm as ShaderMaterial).set_shader_parameter("arc_gain", _effective_arc_gain(float(mats.get("base_arc_gain", 1.15)), flashing, dawn_k))
		(lm as ShaderMaterial).set_shader_parameter("photon", float(mats.get("base_photon", 1.0)) * flash_k)
	if bool(mats.get("finale_crown", false)):
		var rcaps := _finale_rim_caps(float(mats.get("core_r", 42.0)), flashing, bool(mats.get("low", false)))
		for key in ["disc", "disc_soft"]:
			var dm_v: Variant = mats.get(key, null)
			if dm_v is ShaderMaterial and is_instance_valid(dm_v): (dm_v as ShaderMaterial).set_shader_parameter("rim_cap", rcaps[0])
		for hm in mats.get("haze", []):
			if hm is ShaderMaterial and is_instance_valid(hm): (hm as ShaderMaterial).set_shader_parameter("rim_cap", rcaps[1])
	var low_lm: Variant = mats.get("low_lens", null)
	if low_lm is ShaderMaterial and is_instance_valid(low_lm):
		(low_lm as ShaderMaterial).set_shader_parameter("spin", 0.0 if motion else 0.3)
		var base_g := float((low_lm as ShaderMaterial).get_meta("base_gain", 1.0))
		(low_lm as ShaderMaterial).set_shader_parameter("gain", base_g * (0.88 if flashing else 1.0))


static func set_hollow_sun_time(body: Dictionary, local_time: float) -> void:
	var mats: Dictionary = body.get("materials", {})
	if mats.is_empty():
		return
	for key in ["disc", "disc_soft", "lens", "low_lens"]:
		var mat: Variant = mats.get(key, null)
		if mat is ShaderMaterial and is_instance_valid(mat):
			(mat as ShaderMaterial).set_shader_parameter("local_t", local_time)
	for hm in mats.get("haze", []):
		if hm is ShaderMaterial and is_instance_valid(hm):
			(hm as ShaderMaterial).set_shader_parameter("local_t", local_time)


func dead_star(c: Vector3, s: float, opts: Dictionary = {}) -> Dictionary:
	var parent: Node3D = opts.get("parent", self)
	var base_radius := 15.0 * s
	var Rsh := float(opts.get("core_r", base_radius * HS_SKY.DEFAULT_SIZE_SCALE))
	var record_well := bool(opts.get("record_well", true))
	var add_light := bool(opts.get("add_light", true))
	if record_well:
		_well = c
		_well_radius = Rsh
	var q := String(opts.get("quality", quality))
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		q = "low"
	var low := q == "low"
	var reduce_motion := bool(opts.get("reduce_motion", false))
	var reduce_flashing := bool(opts.get("reduce_flashing", false))
	var root := Node3D.new()
	root.name = String(opts.get("name", "DeadStar"))
	root.position = c
	parent.add_child(root)
	# the black core (writes depth: ships behind it are hidden, as they would be)
	var core := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = Rsh
	sm.height = Rsh * 2.0
	core.mesh = sm
	var cm := StandardMaterial3D.new()
	cm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cm.albedo_color = Color.BLACK
	core.material_override = cm
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(core)
	# the accretion disc, tilted, turning (opaque where dense, so the lens bends its far side over the shadow)
	var tilt := Node3D.new()
	tilt.rotation = Vector3(deg_to_rad(float(opts.get("tilt_deg", disc_tilt))), 0.0, deg_to_rad(float(opts.get("roll_deg", 6.0))))
	root.add_child(tilt)
	var disc_in_k := float(opts.get("disc_inner_k", 1.2))
	var disc_out_k := float(opts.get("disc_outer_k", 3.8))
	var r_in := Rsh * disc_in_k
	var r_out := Rsh * disc_out_k
	var base_spin := float(opts.get("spin", 0.35))
	var spin := 0.0 if reduce_motion else base_spin
	var use_local_t := bool(opts.get("use_local_t", false))
	var local_t := float(opts.get("local_t", 0.0))
	var disc_gain := float(opts.get("disc_gain", 0.62))
	var remnant := bool(opts.get("remnant", false))
	var haze_gain := float(opts.get("haze_gain", 0.35))
	var base_arc_gain := float(opts.get("arc_gain", 1.15))
	var base_photon := float(opts.get("photon", 1.0))
	var map_stage := clampi(int(opts.get("map_stage", 0)), 0, 3)
	var finale_crown := bool(opts.get("finale_crown", false)) and map_stage == 0 and not remnant
	var rcaps := _finale_rim_caps(Rsh if finale_crown else 0.0, reduce_flashing, low)
	var raw_tex: Variant = null
	if finale_crown and not low:
		raw_tex = opts["disc_detail_tex"] if opts.has("disc_detail_tex") else _sky_asset("res://world/sky/hs_disc_detail.png")
	var dtex: Texture2D = raw_tex as Texture2D if raw_tex is Texture2D else null
	var raw_cap: Variant = opts.get("outer_cap", Vector3.ZERO)
	var outer_cap: Vector3 = raw_cap if raw_cap is Vector3 else Vector3.ZERO
	var disc_cap := outer_cap
	var haze_cap := Vector3.ZERO
	if outer_cap.z > 0.0 and not low:
		disc_cap = Vector3(outer_cap.x, outer_cap.y, outer_cap.z * 0.6)
		haze_cap = Vector3(outer_cap.x, outer_cap.y, outer_cap.z * 0.2)
	var calm := 1.0 if (reduce_motion or reduce_flashing) else 0.0
	var seg := int(opts.get("disc_seg", 192))
	var rings := int(opts.get("disc_rings", 16))
	var disc := MeshInstance3D.new()
	disc.mesh = _annulus(r_in, r_out, seg, rings)
	var dm := ShaderMaterial.new()
	var dsh: Shader = SKEEP.of(HS_SKY.shared_disc_shader(WS.DISC))   # issue 1434/2662: shared Hollow Sun library
	dm.shader = dsh
	dm.set_shader_parameter("r_in", r_in)
	dm.set_shader_parameter("r_out", r_out)
	dm.set_shader_parameter("spin", spin)
	dm.set_shader_parameter("spin_phase", 0.0)
	dm.set_shader_parameter("gain", disc_gain)
	dm.set_shader_parameter("inner", 1.0)
	dm.set_shader_parameter("remnant", remnant)
	dm.set_shader_parameter("outer_cap", disc_cap)
	dm.set_shader_parameter("rim_cap", rcaps[0])
	dm.set_shader_parameter("has_disc_tex", 1.0 if dtex != null else 0.0)
	if dtex != null: dm.set_shader_parameter("disc_tex", dtex)
	if use_local_t:
		dm.set_shader_parameter("use_local_t", 1.0)
		dm.set_shader_parameter("local_t", local_t)
	disc.material_override = dm
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disc.extra_cull_margin = r_out
	tilt.add_child(disc)
	# the outer, thinning gas: see-through, drawn after the lens (render priority above it)
	var disc2 := MeshInstance3D.new()
	disc2.mesh = disc.mesh
	var dm2 := ShaderMaterial.new()
	var dsh2: Shader = SKEEP.of(HS_SKY.shared_disc_shader(WS.disc_soft()))   # issue 1434/2662: shared Hollow Sun library
	dm2.shader = dsh2
	for pn in ["r_in", "r_out", "spin", "spin_phase", "gain", "remnant", "outer_cap", "rim_cap", "has_disc_tex"]:
		dm2.set_shader_parameter(pn, dm.get_shader_parameter(pn))
	if dtex != null: dm2.set_shader_parameter("disc_tex", dtex)
	if use_local_t:
		dm2.set_shader_parameter("use_local_t", 1.0)
		dm2.set_shader_parameter("local_t", local_t)
	dm2.render_priority = -10
	disc2.material_override = dm2
	disc2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disc2.extra_cull_margin = r_out
	tilt.add_child(disc2)
	# r18: thin glowing haze just above and below the disc, so it has thickness up close (Muse audit B4.5)
	var haze_mats: Array[ShaderMaterial] = []
	var reach_k := disc_out_k * (4.2 / 3.8)
	if not low:
		var hsh: Shader = SKEEP.of(HS_SKY.shared_haze_shader(WS.DISC_HAZE))   # issue 1434/2662: shared Hollow Sun library
		for k in 2:
			var hz := MeshInstance3D.new()
			hz.mesh = _annulus(Rsh * 1.15, Rsh * reach_k, 128, 10)
			var hm := ShaderMaterial.new()
			hm.shader = hsh
			hm.set_shader_parameter("r_in", Rsh * 1.15)
			hm.set_shader_parameter("r_out", Rsh * reach_k)
			hm.set_shader_parameter("spin", spin)
			hm.set_shader_parameter("spin_phase", 0.0)
			hm.set_shader_parameter("gain", haze_gain)
			hm.set_shader_parameter("remnant", remnant)
			hm.set_shader_parameter("outer_cap", haze_cap)
			hm.set_shader_parameter("rim_cap", rcaps[1])
			hm.set_shader_parameter("seed", 3.7 * float(k + 1))
			if use_local_t:
				hm.set_shader_parameter("use_local_t", 1.0)
				hm.set_shader_parameter("local_t", local_t)
			hz.material_override = hm
			hz.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			hz.position = Vector3(0.0, Rsh * (0.07 if k == 0 else -0.07), 0.0)
			hz.extra_cull_margin = Rsh * reach_k
			tilt.add_child(hz)
			haze_mats.append(hm)
	# the lens over everything behind the hole (max and high)
	var lens: MeshInstance3D = null
	var lm: ShaderMaterial = null
	if not low:
		lens = MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(1, 1)
		lens.mesh = qm
		lm = ShaderMaterial.new()
		var lsh: Shader = SKEEP.of(HS_SKY.shared_lens_shader(WS.LENS))   # issue 1434/2662: shared Hollow Sun library
		lm.shader = lsh
		lm.set_shader_parameter("remnant", remnant)
		if opts.has("hull_floor"): lm.set_shader_parameter("hull_floor", opts.hull_floor)
		if remnant: lm.set_shader_parameter("ring_col", Vector3(0.6, 0.8, 1.0))
		var half := Rsh * 5.0
		lm.set_shader_parameter("r_shadow", Rsh * 1.0 / half)
		lm.set_shader_parameter("r_einstein", Rsh * 1.6 / half)
		# the disc's lensed arcs and Doppler beaming are drawn in the lens (matching G3's map); it needs the disc's frame
		lm.set_shader_parameter("disc_basis", tilt.global_transform.basis.orthonormalized() if tilt.is_inside_tree() else Basis.from_euler(tilt.rotation))
		lm.set_shader_parameter("disc_r_mid", lerpf(r_in, r_out, 1.0 / 2.6))
		lm.set_shader_parameter("disc_reach", Rsh * reach_k)
		lm.set_shader_parameter("disc_r_solid", r_in + 0.64 * (r_out - r_in))   # issue 3217: the inner disc's opaque edge (u 0.64)
		lm.set_shader_parameter("spin", spin)
		lm.set_shader_parameter("spin_dir", -1.0 if base_spin < 0.0 else 1.0)
		lm.set_shader_parameter("spin_phase", 0.0)
		lm.set_shader_parameter("map_stage", map_stage)
		lm.set_shader_parameter("calm", calm)
		lm.set_shader_parameter("crown_arch", finale_crown)
		lm.set_shader_parameter("crown_caps", Vector2(1.05, 1.35) if reduce_flashing else Vector2(1.65, 2.15))
		if use_local_t:
			lm.set_shader_parameter("use_local_t", 1.0)
			lm.set_shader_parameter("local_t", local_t)
		# F4: the lensed far side of the disc over the shadow a little stronger (it read faint and smeared in r1)
		var flash_k := 0.88 if reduce_flashing else 1.0
		lm.set_shader_parameter("arc_gain", _effective_arc_gain(base_arc_gain, reduce_flashing, 1.0))
		lm.set_shader_parameter("photon", base_photon * flash_k)
		lm.render_priority = -30   # drawn first among the see-through things: it copies the opaque picture, so later effects (beams, trails in front of it) draw over it, not under it
		lens.material_override = lm
		lens.scale = Vector3.ONE * half
		lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lens.extra_cull_margin = half * 4.0
		root.add_child(lens)
	if record_well:
		_disc_mats.append({"mat": dm, "key": "gain", "gain": disc_gain})
		_disc_mats.append({"mat": dm2, "key": "gain", "gain": disc_gain})
		if lm != null:
			_disc_mats.append({"mat": lm, "key": "arc_gain", "gain": base_arc_gain})
	if add_light:
		# the disc's warm light (the lit gas): an omni light, no shadows. r10 lighting pass: it reaches further and falls off
		# more steeply, so ships near the well take a warm side light from the disc (the rocks' rim matches it) while the
		# far side of the board keeps the plain key light
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.6, 0.3)
		l.light_energy = 1.6
		l.omni_range = base_radius * 14.0
		l.omni_attenuation = 1.6
		l.shadow_enabled = false
		root.add_child(l)
		_disc_light = l
		notes.append("dead star: core, lensing %s, accretion disc" % ("on" if lens != null else "off"))
	return {
		"root": root,
		"core": core,
		"tilt": tilt,
		"disc": disc,
		"disc_soft": disc2,
		"lens": lens,
		"core_r": Rsh,
		"disc_reach": Rsh * reach_k,
		"quality": q,
		"materials": {
			"disc": dm,
			"disc_soft": dm2,
			"haze": haze_mats,
			"lens": lm,
			"base_spin": base_spin,
			"base_arc_gain": base_arc_gain,
			"base_photon": base_photon,
			"finale_crown": finale_crown, "core_r": Rsh, "low": low,
		},
	}


static func _annulus(r0: float, r1: float, seg: int, rings: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in rings:
		var a0 := r0 + (r1 - r0) * float(j) / rings
		var a1 := r0 + (r1 - r0) * float(j + 1) / rings
		for i in seg:
			var t0 := TAU * i / seg
			var t1 := TAU * (i + 1) / seg
			var p00 := Vector3(cos(t0) * a0, 0, sin(t0) * a0)
			var p01 := Vector3(cos(t1) * a0, 0, sin(t1) * a0)
			var p10 := Vector3(cos(t0) * a1, 0, sin(t0) * a1)
			var p11 := Vector3(cos(t1) * a1, 0, sin(t1) * a1)
			for v in [p00, p10, p11, p00, p11, p01]:
				st.set_normal(Vector3.UP)
				st.add_vertex(v)
	return st.commit()




# ---------------------------------------------------------------- asteroids

func _mat(kind: String) -> ShaderMaterial:
	if not _mats.has(kind):
		_mats[kind] = WR.material(kind, _look)
		_sky_into(_mats[kind])
	return _mats[kind]


# r6: the board's own blockers get a lifted copy of the kind's material (a little brighter, a stronger rim, no haze), so
# terrain reads at a glance against the dark board while the far rocks stay dark and quiet. r11: lift 1.55 to 1.2 (under
# the front key light 1.55 turned stone into pale blue plaster; F1's terrain fill now marks rock hexes, so the rock itself
# can stay rock-dark)
func _hero_mat(kind: String) -> ShaderMaterial:
	var key := kind + "|hero"
	if not _mats.has(key):
		var m: ShaderMaterial = WR.material(kind, _look)
		m.set_shader_parameter("lift", 1.2)
		m.set_shader_parameter("haze_max", 0.0)
		# r8: the blockers keep a little more of the ambient than the far rocks, so their dark side still reads on the board
		m.set_shader_parameter("amb", 0.65)
		_mats[key] = m
	return _mats[key]


func _pick(kind: String, r: RandomNumberGenerator) -> String:
	var names: Array = WR.names_for(kind)
	if names.is_empty():
		return ""
	# the kind's first family is its most typical: weight it double
	var i := r.randi() % (names.size() + names.size() / 2)
	return names[i % names.size()]


func _rand_basis(r: RandomNumberGenerator) -> Basis:
	return Basis(Quaternion(r.randfn(), r.randfn(), r.randfn(), r.randfn()).normalized())


func _rand_axis(r: RandomNumberGenerator) -> Vector3:
	return Vector3(r.randfn(), r.randfn(), r.randfn()).normalized()


# The one scale table's rock sizes (issue 710, R247; docs/playbooks/scale.md): the library rock is 2 units long at
# scale 1 (world/rocks/rocks.json ext).
const BLOCKER_SCALE_MIN := 6.4
const BLOCKER_SCALE_MAX := 7.6
const DEBRIS_FIELD_SCALE_MIN := 0.35
const DEBRIS_FIELD_SCALE_MAX := 1.95


# A blocker on a rock hex: one big rock filling the hex, a few smaller ones round its foot. Obviously solid terrain: lit,
# shadow-casting, the crispest rocks on screen, and nothing like a hex fill or outline.
func blocker(p: Vector3, kind: String) -> void:
	var name := _pick(kind, _rng)
	if name == "":
		return
	var mat := _hero_mat(kind)
	# the longest half-length stays under the hex's inner radius (8.66), so a blocker never seems to fill a free neighbour
	var s := _rng.randf_range(BLOCKER_SCALE_MIN, BLOCKER_SCALE_MAX)
	var b := _rand_basis(_rng)
	var crystal := kind == "crystal"
	var scorch := _scorched_rocks_left > 0
	if scorch:
		_scorched_rocks_left -= 1
	_batch.add(name, mat, true, Transform3D(b.scaled(Vector3.ONE * s), p + Vector3(0, _rng.randf_range(0.5, 2.5), 0)),
		_rand_axis(_rng), 0.0 if crystal else _rng.randf_range(0.004, 0.012), _rng.randf(), scorch)
	for i in _rng.randi_range(2, 4):
		var a := _rng.randf() * TAU
		var rr := _rng.randf_range(4.5, 6.2)
		var sn := _pick(kind, _rng)
		_batch.add(sn + "_lo" if _rng.randf() < 0.5 else sn, mat, true,
			Transform3D(_rand_basis(_rng).scaled(Vector3.ONE * _rng.randf_range(1.0, 2.2)), p + Vector3(cos(a) * rr, _rng.randf_range(-2.0, 4.0), sin(a) * rr)),
			_rand_axis(_rng), _rng.randf_range(0.02, 0.09), _rng.randf())


func debris_field(p: Vector3, kind: String) -> void:
	var mat := _mat(kind)
	var pieces: Array = []
	for i in _rng.randi_range(8, 13):
		var a := _rng.randf() * TAU
		var rr := sqrt(_rng.randf()) * 7.5
		var s := DEBRIS_FIELD_SCALE_MIN + (DEBRIS_FIELD_SCALE_MAX - DEBRIS_FIELD_SCALE_MIN) * pow(_rng.randf(), 2.2)
		pieces.append({"mesh": _pick(kind, _rng), "shadow": false,
			"xf": Transform3D(_rand_basis(_rng).scaled(Vector3.ONE * s), p + Vector3(cos(a) * rr, _rng.randf_range(-2.5, 3.0), sin(a) * rr)),
			"axis": _rand_axis(_rng), "rate": _rng.randf_range(0.06, 0.35), "seed": _rng.randf()})
	LIV.add_debris_rocks(_batch, pieces, mat)


# Is a point at the board's own height over the playable area (with a margin)? Nothing but blockers and debris goes there.
func _over_board(p: Vector3, margin: float) -> bool:
	return p.x > _lo.x - margin and p.x < _hi.x + margin and p.z > _lo.z - margin and p.z < _hi.z + margin


# Would a point below the board be seen through the board from the default camera (which looks toward -z, 34 degrees
# down: a point h below shows h / tan(34) nearer the camera) or from straight above? Such points are left empty, so
# the only rocks seen through the hexes are the board's own.
func _seen_on_board(p: Vector3, margin: float) -> bool:
	var h := -(p.y - _center.y)
	if h < 2.0:
		return _over_board(p, margin)
	if _over_board(p, margin):
		return true
	# the default camera (34 degrees down) and, r6, the camera tipped low (12 degrees: rocks under the near half of the
	# board showed through it as dark ghosts)
	# r11: and the camera orbited up to about 50 degrees either way (a close look from the side showed rocks under the
	# board as pale ghosts through its hexes)
	for k in [1.48, 4.7]:
		for yaw in [0.0, -0.45, 0.45, -0.9, 0.9]:
			var cx: float = p.x + h * k * sin(yaw)
			var cz: float = p.z + h * k * cos(yaw)
			if cx > _lo.x - margin and cx < _hi.x + margin and cz > _lo.z - margin and cz < _hi.z + margin:
				return true
	return false


# Would the battle camera (default or zoomed out) see a far point through the board? r2: moons and mountains seen
# through the hexes read as balls and boulders sitting on the board, so they keep out of that cone.
func _through_board(p: Vector3, pad: float) -> bool:
	for r in [170.0, 260.0, 640.0]:
		var cam := _center + Vector3(0.0, 0.557, 0.83) * float(r)
		if p.y >= _center.y - 1.0:
			continue
		var t := (cam.y - _center.y) / (cam.y - p.y)
		var hit := cam.lerp(p, t)
		# the pad is a world size at p: scale it to the board's distance along the ray
		var pd := pad * t
		if hit.x > _lo.x - pd - 30.0 and hit.x < _hi.x + pd + 30.0 and hit.z > _lo.z - pd - 30.0 and hit.z < _hi.z + pd + 30.0:
			return true
	return false


# Is a direction (seen from the board's centre) on the planet's disc?
func _on_planet(p: Vector3, pad: float) -> bool:
	if _planet_dir == Vector3.ZERO:
		return false
	# seen from the default battle camera (34 degrees up, about 170 out, toward +z) and from the zoomed-out one
	var pc := _center + _planet_dir * DIST
	for r in [170.0, 640.0]:
		var cam := _center + Vector3(0.0, 0.557, 0.83) * float(r)
		var d := (p - cam).normalized()
		var pd := (pc - cam).normalized()
		if acos(clampf(d.dot(pd), -1, 1)) < _planet_ang + pad:
			return true
	return false


# Issue 2662: keep distant rocks and additive wisps off the Hollow Sun and P1 galaxy cones when active.
func _on_sky_landmark(p: Vector3, pad: float) -> bool:
	if _sky_landmarks.is_empty():
		return false
	var hs_cone := float(_sky_landmarks.get("hs_cone", 0.0))
	var gal_cone := float(_sky_landmarks.get("gal_cone", 0.0))
	if hs_cone <= 0.0 and gal_cone <= 0.0:
		return false
	var hs_w: Vector3 = _sky_landmarks.get("hs_world", Vector3.ZERO)
	var gal_w: Vector3 = _sky_landmarks.get("gal_world", Vector3.ZERO)
	for r in [170.0, 640.0]:
		var cam := _center + Vector3(0.0, 0.557, 0.83) * float(r)
		var d := (p - cam).normalized()
		if hs_cone > 0.0 and acos(clampf(d.dot(hs_w), -1.0, 1.0)) < hs_cone + pad:
			return true
		if gal_cone > 0.0 and acos(clampf(d.dot(gal_w), -1.0, 1.0)) < gal_cone + pad:
			return true
	return false


# Bound the real mesh, including the shader's seeded rotation, rather than assuming every rock is two units long.
# Use the nearest point along the default and low battle camera's zoom paths, so the cap holds between zoom stops too.
func _backdrop_scale(nm: String, s: float, p: Vector3, max_length := INF) -> float:
	if not _backdrop_radii.has(nm):
		var mesh := WR.mesh(nm)
		var radius := 0.0
		for surface in mesh.get_surface_count():
			var vertices: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for v in vertices:
				radius = maxf(radius, v.length())
		_backdrop_radii[nm] = maxf(radius, 0.001)
	var diameter := 2.0 * float(_backdrop_radii[nm])
	var dist := p.distance_to(_center)
	for pitch in [0.98, 1.32]:
		var axis := Vector3(0.0, cos(float(pitch)), sin(float(pitch)))
		var rr := clampf((p - _center).dot(axis), 0.0, 900.0)
		dist = minf(dist, p.distance_to(_center + axis * rr))
	# The exact sphere angle stays below 0.05, including the small-angle rounding margin.
	var length_cap := minf(max_length, 2.0 * sin(BACKDROP_ROCK_ANGLE * 0.5) * dist)
	s = minf(s, length_cap / diameter)
	var angle := 2.0 * asin(clampf(diameter * s / (2.0 * maxf(dist, 0.001)), 0.0, 1.0))
	# R191 (4): rocks must not loom over the fleet or read larger than a planet. These are visual tuning values,
	# reported once after all fields are built so the loom turntable can judge them without stopping the game.
	_backdrop_angle_max = maxf(_backdrop_angle_max, angle)
	return s


func _report_backdrop_scale() -> void:
	var ratio := "n/a (no planet or backdrop rocks)"
	if _planet_ang > 0.0 and _backdrop_angle_max > 0.0:
		ratio = "%.3f" % (2.0 * _planet_ang / _backdrop_angle_max)
	print("[world] AS1 largest backdrop rock %.6f rad, target %.3f rad; PL8 planet/rock diameter %s, target 4.4; visual tuning (R191)" % [
		_backdrop_angle_max, BACKDROP_ROCK_ANGLE, ratio])


# The layers round and below the board, by map: an edge scatter (near the board's height, outside it), a deep field far
# below (seen through the board, small and hazed), a belt stream on belt maps, and a few mountain-sized rocks.
func fields(mk: String, kind: String) -> void:
	var lossless := OS.get_environment("VS_LOSSLESS_PERF") not in ["0", "false"]
	# Keep the original radius for _backdrop_scale. Swap only the final scan, after clamping.
	var far_scans := lossless and not WR.scan_names().is_empty()
	var r := RandomNumberGenerator.new()
	r.seed = int(setting.get("seed", 7)) * 7 + hash(mk)
	var dens := float(setting.get("rocks", 0.8))
	var N := {"belt": [80, 260, 420, 7], "open": [20, 110, 0, 3], "station": [34, 150, 0, 4], "planet": [26, 120, 0, 3],
		"storm": [30, 150, 0, 4], "graveyard": [44, 190, 0, 4]}.get(mk, [24, 120, 0, 3])
	var lowq := quality == "low"
	var mat := _mat(kind)
	var ext := (_hi - _lo) * 0.5
	# 1. the edge scatter. r2: beyond the far edge the rocks may ride at the board's height (they stand against the sky
	# there and frame the battle); along the sides they sit well below it, so from the battle camera none of them seems to
	# rest on a hex; on the camera's side (+z) they keep low and far out, so none passes in front of the board.
	var placed := 0
	var tries := 0
	while placed < int(N[0] * dens) and tries < 3000:
		tries += 1
		var a := r.randf() * TAU
		var k := r.randf_range(1.0, 2.2)
		var p := _center + Vector3(cos(a) * (ext.x + 60.0) * k, 0.0, sin(a) * (ext.z + 60.0) * k)
		var far := p.z < _lo.z - 30.0
		var near := p.z > _hi.z - 20.0
		p.y = _center.y + (r.randf_range(-40.0, 12.0) if far else (r.randf_range(-140.0, -90.0) if near else r.randf_range(-75.0, -28.0)))
		var s := 1.6 + 7.0 * pow(r.randf(), 2.5) + (8.0 if r.randf() < 0.06 else 0.0)
		if _seen_on_board(p, 40.0 + s) or _on_planet(p, 0.05) or _on_sky_landmark(p, 0.03):
			continue
		var nm := _pick(kind, r)
		nm = nm if s > 5.0 else nm + "_lo"
		s = _backdrop_scale(nm, s, p, 20.0)
		var shadow := not lossless or p.y >= _center.y - 40.0
		_batch.add(nm, mat, shadow, Transform3D(_rand_basis(r).scaled(Vector3.ONE * s), p), _rand_axis(r), r.randf_range(0.01, 0.07) * (3.0 / (2.0 + s)), r.randf())
		placed += 1
	# 2. the deep field: far below, wide, sizes growing with depth so it reads as a volume, never right under a ship's hex
	var deep := 0
	tries = 0
	while deep < int(N[1] * dens * (0.6 if lowq else 1.0)) and tries < 4000:
		tries += 1
		var a := r.randf() * TAU
		var dist := r.randf_range(800.0, 1500.0)
		var depth := dist * r.randf_range(0.35, 0.85)
		var rad := sqrt(dist * dist - depth * depth)
		var p := _center + Vector3(cos(a) * rad, -depth, sin(a) * rad)
		if _on_planet(p, 0.03) or _on_sky_landmark(p, 0.025):
			continue
		var s := (3.0 + depth * 0.035) * (0.5 + 1.6 * pow(r.randf(), 2.0))
		if _seen_on_board(p, 30.0 + s):
			continue
		var nm := _pick(kind, r)
		nm = nm if s > 22.0 else nm + "_lo"
		s = _backdrop_scale(nm, s, p, 40.0)
		if far_scans and not nm.ends_with("_lo"): nm += "_lo"
		_batch.add(nm, mat, false, Transform3D(_rand_basis(r).scaled(Vector3.ONE * s), p), _rand_axis(r), r.randf_range(0.005, 0.04), r.randf())
		deep += 1
	# 3. the belt stream: a river of rock under the board, out to the horizon both ways
	var belt := 0
	if N[2] > 0:
		# beyond the board's far side, running across the view to the horizon both ways
		var th := r.randf_range(-0.35, 0.35)
		var ax := Vector3(cos(th), 0, sin(th))
		var side := Vector3(-ax.z, 0, ax.x)
		var depth := r.randf_range(150.0, 240.0)
		var o := Vector3(_center.x, _center.y - depth, _lo.z - depth * 1.48 - r.randf_range(380.0, 620.0))
		var tilt := r.randf_range(-0.06, 0.06)
		for i in int(N[2] * (0.6 if lowq else 1.0)):
			var sv := r.randf_range(-2600.0, 2600.0)
			var w := r.randfn() * 170.0
			var p := o + ax * sv + side * w + Vector3(0, r.randfn() * 45.0 + sv * tilt, 0)
			if p.distance_to(_center) < 600.0 or _on_planet(p, 0.02):
				continue
			var s := 4.0 + 30.0 * pow(r.randf(), 3.0) + absf(sv) * 0.004
			if _seen_on_board(p, 30.0 + s):
				continue
			var nm := _pick(kind, r)
			nm = nm if s > 22.0 else nm + "_lo"
			s = _backdrop_scale(nm, s, p, 30.0)
			if far_scans and not nm.ends_with("_lo"): nm += "_lo"
			_batch.add(nm, mat, false, Transform3D(_rand_basis(r).scaled(Vector3.ONE * s), p), _rand_axis(r), r.randf_range(0.004, 0.03), r.randf())
			belt += 1
	# 4. mountains: a few huge rocks far out, below the horizon, clear of the planet and of the board's footprint
	var mts := 0
	tries = 0
	while mts < N[3] and tries < 200:
		tries += 1
		var az := r.randf() * TAU
		var el := -r.randf_range(0.08, 0.6)
		var d := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el))
		var dist := r.randf_range(900.0, 2300.0)
		var p := _center + d * dist
		var s := r.randf_range(70.0, 220.0) * (dist / 1600.0)
		if _on_planet(p, 0.08 + s / dist):
			continue
		if Vector2(p.x - _center.x, p.z - _center.z).length() < 520.0 or _through_board(p, s):
			continue
		var nm := _pick(kind, r)
		s = _backdrop_scale(nm, s, p)
		if far_scans and not nm.ends_with("_lo"): nm += "_lo"
		_batch.add(nm, mat, false, Transform3D(_rand_basis(r).scaled(Vector3.ONE * s), p), _rand_axis(r), r.randf_range(0.0015, 0.006), r.randf())
		mts += 1
	# Ryan scrapped the crystal clusters (Nov 22, issue 1361): the crystal kind is ice comets, a few with tails
	if kind == "crystal":
		comets(r, ext)
	notes.append("fields: %d edge rocks, %d deep, %d belt, %d mountains" % [placed, deep, belt, mts])


# ---------------------------------------------------------------- comets (the "crystal" kind's look since Nov 22)

# Issue 1361 (Ryan, Nov 22: scrap the crystals, "like an ice comet"; then "be careful with the glowing core"): a big icy
# nucleus off the board's far edge with a faint tail away from the sun and no glowing coma. Issue 4273 (Playtest 7 #004):
# one comet, now and then two, well clear of the board; the nucleus is one of the authored comet nuclei (WR.BODIES) and its
# tail is new. The old one was one long flat card of noise streaks, which read as parallel scratches across the sky. A comet
# has two short tails now, each a soft ribbon that turns to face the camera: a dust fan that widens and bends off the
# anti-sun line, and a thin, straight, blue ion wisp. Both fall off as a bell across and are gone within a few nucleus
# widths. The noise only mottles the dust; it is never stretched along the tail.
const TAIL_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, world_vertex_coords;
uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
uniform vec3 dust_col = vec3(0.80, 0.77, 0.70);
uniform vec3 ion_col = vec3(0.42, 0.64, 1.0);
uniform float dust_gain = 0.13;
uniform float ion_gain = 0.12;
uniform float bend = 0.24;    // how far the dust leaves the anti-sun line by its end, as a share of its length
varying vec2 vQ;
varying float vSeed;
varying float vFade;
varying float vWide;
varying flat float vIon;
void vertex() {
	// INSTANCE_CUSTOM: x length, y width at the root, z width at the end, w seed (below zero: the ion wisp). The instance's
	// Y axis is the anti-sun line and its X axis is the way the dust bends.
	vIon = step(INSTANCE_CUSTOM.w, 0.0);
	vec3 head = MODEL_MATRIX[3].xyz;
	vec3 axis = MODEL_MATRIX[1].xyz / max(length(MODEL_MATRIX[1].xyz), 1e-4);
	vec3 curl = MODEL_MATRIX[0].xyz * bend * (1.0 - vIon);
	// world_vertex_coords: VERTEX arrives already in world space, so the card's own corners come from its UV
	float t = 1.0 - UV.y;
	vec3 along = head + (axis * t + curl * t * t) * INSTANCE_CUSTOM.x;
	vec3 eye = INV_VIEW_MATRIX[3].xyz;
	// One side for the whole ribbon. Turned to the camera step by step, the bent dust twisted into a pinched, streaky fan
	// where it ran close to the line of sight. Straight down the tail the cross product is zero: a fixed side then, and the
	// card is faded out there (below).
	vec3 c = cross(axis, head - eye);
	vec3 side = dot(c, c) > 1e-8 ? normalize(c) : normalize(cross(axis, abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 to_head = head - eye;
	vFade = 1.0 - smoothstep(0.82, 0.97, abs(dot(axis, to_head)) / max(length(to_head), 1e-3));
	float wide = mix(INSTANCE_CUSTOM.y, INSTANCE_CUSTOM.z, t);
	VERTEX = along + side * (UV.x - 0.5) * wide;
	vQ = vec2(UV.x * 2.0 - 1.0, t);
	vWide = wide / max(INSTANCE_CUSTOM.x, 1e-3);
	vSeed = abs(INSTANCE_CUSTOM.w);
}
void fragment() {
	float t = vQ.y;
	// the root is a parabola round the nucleus, not the card's straight edge, and the falloff starts at the rock's lee side
	float u = abs(vQ.x) / max(sqrt(clamp(t / 0.16, 0.0, 1.0)), 1e-3);
	float bell = pow(max(1.0 - u, 0.0), 2.2);
	float along = smoothstep(0.0, 0.08, t) * exp(-max(t - 0.1, 0.0) * 5.5) * (1.0 - smoothstep(0.7, 1.0, t));
	// the same distance across and along is the same step in the noise, so a clump of dust is round and never a streak
	float n = texture(noise, vec2(vQ.x * vWide * 0.5, t) * 0.34 + vec2(vSeed * 5.0, vSeed * 3.0 - TIME * 0.0015)).r;
	float clump = mix(0.72 + 0.56 * n, 1.0, vIon);
	ALBEDO = mix(dust_col * dust_gain, ion_col * ion_gain, vIon) * bell * along * clump * vFade;
}
"""
const COMET_MAX := 2
const COMET_SECOND := 0.25        # how often a sky has the second one
const COMET_MARGIN := 130.0       # no part of a comet or its tail comes nearer the board's edge than this
const COMET_APART := 260.0
const COMET_TAIL_K := Vector2(5.0, 8.0)   # tail length, in nucleus radii
const COMET_TAIL_MAX := 120.0


func comets(r: RandomNumberGenerator, ext: Vector3) -> void:
	if quality == "low":
		return
	if not _mats.has("comet"):   # the nucleus has its own pits, as on the board; the belt's crystal look hid them
		_mats["comet"] = WR.body_material("comet", "crystal", _look)
		_sky_into(_mats["comet"])
	var mat: ShaderMaterial = _mats["comet"]
	var sun: Vector3 = _landmark.get("key_dir", LOOK.sky_sun_direction())   # issue 4557: this battle's own sun
	var away := Vector3(-sun.x, -sun.y * 0.35, -sun.z).normalized()
	var want := COMET_MAX if r.randf() < COMET_SECOND else 1
	var mm := _quad_mm(want * 2)   # a dust fan and an ion wisp each
	(mm.mesh as QuadMesh).subdivide_depth = 12   # the fan bends
	var names: Array = WR.BODIES["comet"]
	var first := r.randi() % names.size()
	var heads: Array[Vector3] = []
	var tries := 0
	while heads.size() < want and tries < 300:
		tries += 1
		# beyond the far edge, inside the battle camera's view, a little above the board's plane, against the sky
		var p := _center + Vector3(r.randf_range(-1.2, 1.4) * ext.x, r.randf_range(8.0, 70.0), -ext.z - r.randf_range(COMET_MARGIN + 15.0, 340.0))
		if _seen_on_board(p, COMET_MARGIN) or _on_planet(p, 0.06):
			continue
		var nm := str(names[(first + heads.size()) % names.size()])
		var s := _backdrop_scale(nm, r.randf_range(9.0, 15.0), p, 30.0)
		var length := minf(s * r.randf_range(COMET_TAIL_K.x, COMET_TAIL_K.y), COMET_TAIL_MAX)
		var clear := true
		for f in [0.25, 0.5, 0.75, 1.0]:
			var q := p + away * length * float(f)
			if _seen_on_board(q, COMET_MARGIN) or _through_board(q, 20.0):
				clear = false
		# keep them apart, so they never read as a formation flying in line
		for at in heads:
			if at.distance_to(p) < COMET_APART:
				clear = false
		if not clear:
			continue
		_batch.add(nm, mat, true, Transform3D(_rand_basis(r).scaled(Vector3.ONE * s), p), _rand_axis(r), r.randf_range(0.002, 0.006), r.randf())
		# the dust bends across the view, either way, never at the camera
		var curl := away.cross(Vector3.UP).normalized() * (1.0 if r.randf() < 0.5 else -1.0)
		var pose := Transform3D(Basis(curl, away, curl.cross(away)), p)
		var i := heads.size() * 2
		var seed_v := r.randf_range(0.05, 1.0)
		mm.set_instance_transform(i, pose)
		mm.set_instance_custom_data(i, Color(length * 0.88, s * 2.6, s * 5.4, seed_v))
		mm.set_instance_transform(i + 1, pose)
		mm.set_instance_custom_data(i + 1, Color(length, s * 0.7, s * 1.0, -seed_v))
		comet_spots.append(p + away * length / 3.0)
		comet_tails.append({"head": p, "length": length, "scale": s, "away": away})
		heads.append(p)
	mm.visible_instance_count = heads.size() * 2
	if heads.is_empty():
		return
	var mi := MultiMeshInstance3D.new()
	mi.name = "CometTails"
	mi.multimesh = mm
	var m := ShaderMaterial.new()
	m.shader = SKEEP.of(TAIL_SHADER)   # issue 1780: kept for the session
	m.set_shader_parameter("noise", _wisp_noise())
	m.render_priority = -24
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 2000.0
	add_child(mi)
	notes.append("comets: %d with tails" % heads.size())


# ---------------------------------------------------------------- gas wisps (depth and parallax)

# The camera-facing, turned and sized quad WISP_SHADER and CLOUD_SHADER share. Stored shaders are found by their exact
# text, so an edit here changes both.
const PUFF_VERTEX := """
varying vec4 vI;
varying vec2 vQ;
void vertex() {
	vI = INSTANCE_CUSTOM;
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float a = vI.y * 6.2831;
	vec2 q = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * VERTEX.xy;
	vQ = VERTEX.xy * 2.0;
	c.xy += q * vI.x;
	POSITION = PROJECTION_MATRIX * c;
}"""

# F4 r4: the sky's nebula is infinitely far, so it never moves against the board. A few dozen large, faint clouds of the
# setting's gas at middle distance (round and below the board, never behind its hexes) slide past each other and past
# the sky whenever the camera turns or zooms, which gives the space its depth. Noise comes from one small pre-made
# texture (two reads per pixel), so the overdraw stays cheap.
const WISP_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
uniform vec3 c_a = vec3(0.4, 0.2, 0.1);
uniform vec3 c_b = vec3(0.1, 0.15, 0.3);
uniform float gain = 0.06;""" + PUFF_VERTEX + """
void fragment() {
	float r = length(vQ);
	if (r > 1.0) { discard; }
	vec2 uv = vQ * 0.35 + vI.zw * 7.0 + vec2(TIME * 0.0015, 0.0);
	float n = texture(noise, uv).r;
	float m = texture(noise, uv * 2.3 + n * 0.25 + 0.5).r;
	float d = smoothstep(0.42, 0.85, n * 0.65 + m * 0.35) * smoothstep(1.0, 0.25, r);
	ALBEDO = mix(c_b, c_a, smoothstep(0.3, 0.7, m)) * d * gain;
}
"""


func wisps() -> void:
	if quality == "low":
		return
	var r := RandomNumberGenerator.new()
	r.seed = int(setting.get("seed", 7)) + 313
	var n := int(26 + 34 * float(setting.get("neb", 0.5)))
	var mm := _quad_mm(n)
	var i := 0
	var tries := 0
	while i < n and tries < n * 30:
		tries += 1
		var a := r.randf() * TAU
		var rad := r.randf_range(300.0, 1500.0)
		var p := _center + Vector3(cos(a) * rad * 1.2, -r.randf_range(80.0, 520.0), sin(a) * rad)
		var sz := r.randf_range(180.0, 520.0)
		if _seen_on_board(p, sz * 0.45) or _through_board(p, sz * 0.45) or _on_sky_landmark(p, 0.08):
			continue
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
		mm.set_instance_custom_data(i, Color(sz, r.randf(), r.randf(), r.randf()))
		i += 1
	mm.visible_instance_count = i
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(WISP_SHADER)   # issue 1434: one compiled shader per code
	m.shader = sh
	m.set_shader_parameter("noise", _wisp_noise())
	m.set_shader_parameter("c_a", setting["c1"])
	m.set_shader_parameter("c_b", setting["c2"])
	m.set_shader_parameter("gain", 0.05 + 0.07 * float(setting.get("neb", 0.5)))
	m.render_priority = -25
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 600.0
	add_child(mi)
	notes.append("wisps: %d gas clouds at middle distance" % i)


static var _wnoise: Texture2D = null
static var _sky_assets := {}


# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit)
static func clear_static() -> void:
	_wnoise = null
	_sky_assets.clear()


static func _wisp_noise() -> Texture2D:
	if _wnoise != null:
		return _wnoise
	var t := NoiseTexture2D.new()
	t.width = 512
	t.height = 512
	t.seamless = true
	t.generate_mipmaps = true
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = 0.008
	fn.fractal_type = FastNoiseLite.FRACTAL_FBM
	fn.fractal_octaves = 5
	fn.domain_warp_enabled = true
	fn.domain_warp_amplitude = 40.0
	t.noise = fn
	t.normalize = true
	_wnoise = t
	return t


# ---------------------------------------------------------------- the board's underlay

# F4 r2: the board's hexes are mostly see-through (board.gd BASE_FILL is 18% opaque), so whatever lies under the board
# showed through them: bright nebula, the planet in low views, far rocks as pale ghosts. That fought the move hexes
# (Ryan, Nov 1: "Hard to tell what's movement squares versus other map hexes"). A dark, smoked layer a little under the
# board calms the space behind the play area, fading out softly past its edges so the sky round the board stays rich.
# On the dead-star board it opens round the well, so the hole, its disc and its lensing are never dimmed.
const UNDERLAY_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec2 half_ext = vec2(150.0, 100.0);
uniform vec3 centre = vec3(0.0);
uniform float fade = 90.0;
uniform float k = 0.76;
uniform vec3 col = vec3(0.008, 0.011, 0.018);
uniform vec3 well = vec3(0.0);
uniform float well_r = 0.0;
uniform vec4 planet = vec4(0.0);    // xyz centre, w radius (0: none)
uniform vec3 ring_n = vec3(0.0);
uniform float vis = 1.0;    // the board look trial: 0 hides the floor (looks A, B, C), a part of it in C's tactical grid
varying vec3 vW;
void vertex() { vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 q = abs(vW.xz - centre.xz) - half_ext;
	float sd = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0);
	// thicker at grazing angles, like smoked glass seen edge on: when the camera tips low, the far half of the board
	// would otherwise show the planet and far rocks below the horizon right through the hexes
	float graze = 1.0 - abs(dot(normalize(CAMERA_POSITION_WORLD - vW), vec3(0.0, 1.0, 0.0)));
	float a = mix(k, 0.94, graze * graze);
	// where the view ray goes on to the system's planet or its rings, the board is all but opaque: the planet shows past
	// the board's edges, never through the hexes (it lies below the board's plane, beyond its far side)
	if (planet.w > 0.0) {
		vec3 ro = CAMERA_POSITION_WORLD;
		vec3 rd = normalize(vW - ro);
		vec3 oc = planet.xyz - ro;
		float tc = dot(oc, rd);
		float dperp = length(oc - rd * tc) / planet.w;
		float hit = (tc > 0.0) ? smoothstep(1.12, 0.98, dperp) : 0.0;
		if (dot(ring_n, ring_n) > 0.5) {
			float den = dot(rd, ring_n);
			if (abs(den) > 1e-4) {
				float t = dot(oc, ring_n) / den;
				float rr = length(ro + rd * t - planet.xyz) / planet.w;
				hit = max(hit, (t > 0.0 ? smoothstep(1.2, 1.32, rr) * smoothstep(2.42, 2.28, rr) : 0.0));
			}
		}
		a = mix(a, 0.97, hit);
	}
	a *= 1.0 - smoothstep(-fade * 0.25, fade, sd);
	if (well_r > 0.0) {
		a *= smoothstep(well_r, well_r * 1.5, length(vW.xz - well.xz));
	}
	ALBEDO = col;
	ALPHA = a * vis;
}
"""


func underlay() -> void:
	var ext := (_hi - _lo) * 0.5
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(ext.x * 2.0 + 260.0, ext.z * 2.0 + 260.0)
	mi.mesh = pm
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(UNDERLAY_SHADER)   # issue 1434: one compiled shader per code
	m.shader = sh
	m.set_shader_parameter("half_ext", Vector2(ext.x + 10.0, ext.z + 10.0))
	m.set_shader_parameter("centre", _center)
	# a hint of the setting's own colour, so it reads as deep space and not a black sheet
	m.set_shader_parameter("col", Vector3(0.006, 0.009, 0.016).lerp(setting.get("haze", Vector3.ZERO) as Vector3, 0.35))
	if _planet_R > 0.0:
		m.set_shader_parameter("planet", Vector4(_planet_pos.x, _planet_pos.y, _planet_pos.z, _planet_R))
		m.set_shader_parameter("ring_n", _ring_n)
	if _well != Vector3.INF:
		m.set_shader_parameter("well", _well)
		m.set_shader_parameter("well_r", 15.0 * 4.4)
	# drawn after the lens (which copies the screen, render_priority -30) and before the board's own fills
	m.render_priority = -20
	_under_mat = m
	_under_mi = mi
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# below the feet of the board's rocks and debris, above anything deep
	mi.position = Vector3(_center.x, _center.y - 9.0, _center.z)
	add_child(mi)


# ---------------------------------------------------------------- clouds and dust

const CLOUD_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + "%NOISE%" + """
uniform vec3 c_dark = vec3(0.014, 0.002, 0.006);
uniform vec3 c_shadow = vec3(0.09, 0.015, 0.04);
uniform vec3 c_lit = vec3(0.55, 0.13, 0.22);
uniform vec3 c_glow = vec3(1.0, 0.72, 0.76);
uniform float gain = 0.3;
uniform float storm = 0.0;
uniform vec3 bolt = vec3(0.65, 0.94, 1.0);""" + PUFF_VERTEX + """
void fragment() {
	float r = length(vQ);
	if (r > 1.0) { discard; }
	vec2 p = vQ * 1.6 + vI.y * 37.0 + vec2(TIME * 0.015, TIME * 0.008);
	float n = wfbm(p * 1.3 + wfbm(p * 0.8 + 3.0) * 1.5);
	float a = smoothstep(1.0, 0.15, r) * smoothstep(0.3, 0.75, n) * vI.z;
	float density = clamp((n - 0.18) / 0.72, 0.0, 1.0);
	vec3 c = mix(c_dark, c_shadow, smoothstep(0.0, 0.3, density));
	c = mix(c, c_lit, smoothstep(0.3, 0.6, density));
	c = mix(c, c_glow, smoothstep(0.6, 0.9, density));
	c += c_glow * smoothstep(0.67, 0.85, n) * 0.22;
	vec3 col = c * a * gain;
	if (storm > 0.5) {
		// ion storm: now and then a cloud lights from inside, a branching flash
		float ph = fract(TIME * (0.11 + vI.w * 0.07) + vI.w * 13.0);
		float fl = smoothstep(0.0, 0.01, ph) * smoothstep(0.08, 0.02, ph) * (0.6 + 0.4 * sin(TIME * 41.0 + vI.w * 9.0));
		// r2: the cloud lights from inside as one soft glow, with only faint brighter folds where it is densest (r1's
		// sharp veins drew white wire scribbles over the hexes)
		float vein = smoothstep(0.8, 0.97, 1.0 - abs(wfbm(p * 1.6 + vI.w * 5.0) * 2.0 - 1.0));
		col += bolt * a * (1.1 + vein * 0.5) * fl * smoothstep(1.0, 0.2, r);
	}
	ALBEDO = col;
}
"""

const DUST_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 col = vec3(0.6, 0.58, 0.55);
const float px_1080 = """ + SKY.ANGULAR_PIXEL_1080 + """;
varying float vA;
varying vec2 vQ;
varying flat float vSeed;
void vertex() {
	vec3 world_pos = MODEL_MATRIX[3].xyz;
	vSeed = fract(sin(dot(world_pos, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float size = INSTANCE_CUSTOM.x;
	float depth = max(-c.z, 1.0);
	float fr = VIEWPORT_SIZE.y / 1080.0;
	float px = px_1080 / fr;
	float mins = depth * (px * fr) * 1.6;
	float s = max(size, mins);
	float k = clamp(size / mins, 0.0, 1.0);
	vA = k * k * INSTANCE_CUSTOM.y * smoothstep(1600.0, 600.0, depth);
	vQ = VERTEX.xy * 2.0;
	c.xy += VERTEX.xy * s;
	POSITION = PROJECTION_MATRIX * c;
}
void fragment() {
	float r = length(vQ);
	if (r > 1.0) { discard; }
	// Issue 2048: layered dust core + soft halo + gentle individual starlight glint (keeps 1080p/2160p pixel scale).
	float core = exp(-r * r * 11.0);
	float halo = exp(-r * r * 3.2) * 0.42;
	float glint_p = pow(0.5 + 0.5 * sin(TIME * (0.65 + fract(vSeed * 9.7) * 1.1) + vSeed * 37.0), 8.0);
	float sparkle = glint_p * step(0.55, fract(vSeed * 23.1));
	float cross_glint = (exp(-abs(vQ.x) * 14.0) * exp(-abs(vQ.y) * 2.6) + exp(-abs(vQ.y) * 14.0) * exp(-abs(vQ.x) * 2.6)) * sparkle;
	vec3 tint = mix(col * vec3(0.92, 0.96, 1.08), col * vec3(1.10, 0.98, 0.84), fract(vSeed * 5.3));
	vec3 glint_c = mix(tint, vec3(1.0, 0.97, 0.92), 0.65);
	ALBEDO = (tint * (core + halo) + glint_c * (core * 0.55 * sparkle + cross_glint * 0.65)) * vA;
}
"""


func _quad_mm(n: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	mm.mesh = qm
	mm.instance_count = n
	return mm


# Nebula and ion-storm hexes: soft lit clouds over the hexes (a few billboards each, drifting), the storm's flickering
# from inside. Kept faint so ships and the hex overlays stay readable through them.
func cloud_hexes(ps: Array, t: String, fac: String) -> void:
	var per := 4 if quality != "low" else 2
	var mm := _quad_mm(ps.size() * per)
	var i := 0
	for p in ps:
		for k in per:
			var off := Vector3(_rng.randf_range(-5, 5), _rng.randf_range(0.5, 4.0), _rng.randf_range(-5, 5))
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p + off))
			mm.set_instance_custom_data(i, Color(_rng.randf_range(11.0, 17.0), _rng.randf(), _rng.randf_range(0.6, 1.0), _rng.randf()))
			i += 1
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(CLOUD_SHADER.replace("%NOISE%", WS.NOISE))   # issue 1434: one compiled shader per code
	m.shader = sh
	# RULEBOOK 10.9: legacy cloud fallback keeps hydrogen rose for nebula and Prussian-indigo/cyan for storm (zero violet-blue).
	if t == "storm":
		m.set_shader_parameter("c_dark", Vector3(0.007, 0.013, 0.026))
		m.set_shader_parameter("c_shadow", Vector3(0.018, 0.042, 0.078))
		m.set_shader_parameter("c_lit", Vector3(0.05, 0.36, 0.58))
		m.set_shader_parameter("c_glow", Vector3(0.45, 0.88, 1.0))
		m.set_shader_parameter("bolt", Vector3(0.65, 0.94, 1.0))
		m.set_shader_parameter("storm", 1.0)
		m.set_shader_parameter("gain", 0.2)
	else:
		m.set_shader_parameter("c_dark", LIV.NEBULA_DARK)
		m.set_shader_parameter("c_shadow", LIV.NEBULA_SHADOW)
		m.set_shader_parameter("c_lit", LIV.NEBULA_LIT)
		m.set_shader_parameter("c_glow", LIV.NEBULA_GLOW)
		m.set_shader_parameter("gain", 0.19)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 20.0
	add_child(mi)
	_old_clouds.append(mi)


# Dust specks through the space round and below the board (never over it at ship height): they slide past at different
# depths whenever the camera moves, which gives the scene its depth.
func dust(mk: String) -> void:
	var n := {"belt": 2600, "graveyard": 2000, "storm": 1600}.get(mk, 1300)
	if quality == "low":
		n /= 3
	var r := RandomNumberGenerator.new()
	r.seed = int(setting.get("seed", 7)) + 77
	var mm := _quad_mm(n)
	var i := 0
	var tries := 0
	while i < n and tries < n * 4:
		tries += 1
		var p := _center + Vector3(r.randf_range(-750, 750), r.randf_range(-420, 70), r.randf_range(-620, 620))
		if p.y > -25.0 and _over_board(p, 20.0):
			continue
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
		mm.set_instance_custom_data(i, Color(r.randf_range(0.25, 0.9), r.randf_range(0.25, 1.0), 0, 0))
		i += 1
	mm.visible_instance_count = i
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var m := ShaderMaterial.new()
	var sh: Shader = SKEEP.of(DUST_SHADER)   # issue 1434: one compiled shader per code
	m.shader = sh
	m.set_shader_parameter("col", Vector3(0.55, 0.52, 0.48).lerp(setting.get("c1", Vector3(0.5, 0.5, 0.5)), 0.25) * 0.9)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 100.0
	add_child(mi)


# issue 1434: true while the board's hull-debris chunks are still being cut (world_living.gd debris_pending)
func ship_debris_pending() -> bool:
	return _living != null and is_instance_valid(_living) and _living.debris_pending()


# Issue 4325: the load ended without its debris (left, or out of time). The living layer tells its cut to stop and hands it
# on as it leaves the tree, and its install stops at its next frame, so no chunk joins after that.
func stop_ship_debris() -> void:
	if not ship_debris_pending():
		return
	preload("res://render/mesh_retire.gd").detach_tree(_living)
	remove_child(_living)
	_living.queue_free()
	_living = null


func queue_ship_debris_faction(ship: Node3D, array_reader := Callable()) -> bool:
	if _living != null:
		return _living.queue_ship_debris_faction(ship, array_reader)
	return false


func queue_ship_debris_faction_sliced(ship: Node3D, checkpoint: Callable, array_reader := Callable()) -> bool:
	if _living != null:
		return await _living.queue_ship_debris_faction_sliced(ship, checkpoint, array_reader)
	return false


# ShipView scenes are already loaded by the battle; no asset path or GLB import.
func use_ship_debris(ships: Array, array_reader := Callable()) -> void:
	_debris_ships = ships
	if _living != null: _living.use_ship_debris(ships, array_reader)


func use_ship_debris_sliced(ships: Array, checkpoint: Callable, array_reader := Callable()) -> void:
	_debris_ships = ships
	if _living != null: await _living.use_ship_debris_sliced(ships, checkpoint, array_reader)
