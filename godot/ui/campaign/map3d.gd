extends Control
# The 3D sector map (G3; R36 first pass, R38 round 2, R51 star system): the sector as a star system round the Hollow Sun.
# Presentation only: it reads the campaign state and calls campaign.act("enterNode", id) like any button, so the bot, the
# parity test and the rules never see it. Its own randomness uses a local generator, never the rules' random numbers.
#
# Briefing map, R165/R170/R174: one fall inward across the three sectors, with routes as the only chart lines.
# Fight stops show the enemy's real hulls; services and events keep their models. Every stop ahead has a sage type icon.
# Next jumps have full models and lime routes; ahead is 85% size and 75% light, cut off is half of each.
# The rail, captions, hover cards and controls retain the Briefing layout.
#
# Useful (unchanged in what it knows): the route planner on hover (safest and richest routes to the flagship with running totals), danger
# bands per fight for your fleet as it is now, fight type and board shape, rewards, the hover card, keyboard focus.
# Hull models come from G2's render/ship_view.gd (the PC's gen/ assets); without them a simple shape stands in.

const Intel := preload("res://ui/campaign/map_intel.gd")
const System := preload("res://ui/campaign/map3d_system.gd")
const ShaderKeep := preload("res://render/shader_keep.gd")
const Look := preload("res://render/look.gd")
const DEAD := preload("res://render/dead_wreck.gd")   # issue 4136: the one cold wreck rule
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: the sector seed hashes the old faction id (stem)
const Props := preload("res://ui/campaign/map3d_props.gd")
const World := preload("res://world/world.gd")
const Loading := preload("res://main/load_screen.gd")
const SHIP_VIEW := "res://render/ship_view.gd"
const HT_PATH := "res://render/hull_table.gd"
const CamRig := preload("res://render/camera_rig.gd")

# Sector framing lives in System.APPROACH; the route graph stays in RUN.
const RING_R := 2.4          # the ring round each stop
const SUN_R := 5.0           # the Hollow Sun's shadow (the black hole)
# The campaign sector map's side of the one scale table (issue 710, R247; docs/playbooks/scale.md), map units.
const TOKEN_FLAGSHIP_LEN := 8.5   # your fleet marker: the flagship's hull
const TOKEN_ESCORT_LEN := 4.6     # and each of up to two escorts
const SHIPYARD_LEN := 6.4         # the largest station node's structure (a shipyard gantry)
const DRYDOCK_LEN := 5.2
const GUARD_LEN := 3.5            # confirmed Hunter Cruiser proxy beside a guarded service (49 design px on card)
const REGION_NEBULA_SPREAD := 10.0        # a nebula region's cloud bank
const REGION_NEBULA_LANDMARK_SPREAD := 5.0
const WORLD_PLANET_RADIUS := 5.8          # Issue 3114 Run 2: recessed background world (~51% Run 1 screen diameter)
const WORLD_PLANET_DEPTH_PUSH := 28.0     # pushed deeper behind the chart plane along -CAM_DIR
const WORLD_PLANET_OFFSET := Vector3(36.0, 0.0, 11.0)   # tucked into the outer lower-right chart framing margin
const CAM_DIR := Vector3(0.0, 0.79, 0.62)
const TOKEN_OFF := Vector3(0.0, 1.8, 3.0)   # where the fleet holds over a stop (above it, toward the camera)

const GS = preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")   # issue 1448: the map's clicks use the same ui cues as the buttons   # Lime Tactical pieces for the map words (issue #344)
const ModalFocus = preload("res://ui/theme/modal_focus.gd")
const Frames = preload("res://ui/campaign/map_frames.gd")   # issue 3809: ivory markers and the Hunter's diamond
const View = preload("res://campaign/campaign_view.gd")   # the stop's words and the Hunter, read only
const StopCard = preload("res://ui/campaign/stop_card.gd")   # issue 4781: what the one hover card shows
const COL_W := 540.0          # the briefing column over the left of the chart (campaign_ui.gd)
const VEIL_W := COL_W + 286.0 # design px: matches 1920 * 0.43 on 16:9 without over-darkening 21:9 ultrawide
const NO_REPAIR := "No repair before boss"   # issue 4012: the hurt-fleet warning's words, with the kit's warning shape
const BACKDROP_K := 0.7       # the backdrop's strength (issue 4030: lifted from 0.5 so the nebula and stars read; the core stays black)
const LAYER_AHEAD := 2        # render layer of the stops further on (lit by the Hollow Sun at TIER_LIGHT[1])
const LAYER_BEHIND := 4       # render layer of the stops behind you or cut off (TIER_LIGHT[2])
const LAYER_SCENERY := 8
var region_scenery: Node3D
const TIER_LIGHT := [1.0, 0.92, 0.70]   # issue 4030 R3: floors raised again so stops further on and behind you read as lit miniatures
# Issue 4030 (Ryan Dec 15: the map was nearly black): the sector's ambient and fill never drop below these, so stops,
# stations and the fleet read in every sector; the Hollow Sun's core and disc are unshaded and stay black and crisp.
const AMBIENT_FLOOR := 0.55
const FILL_FLOOR := 0.5
const LIGHT_LIFT := 1.35
# Issue 4030 R3 (Ryan Dec 16: "no node pads ... just like lit miniatures and making those more clear"): a key light and a
# brighter rim reach only the stops and the fleet (render layer 1 and the two tier layers), never the scenery, so every
# miniature reads off dark space while the nebula, the planets and the Hollow Sun's black core keep their own light.
# The sector's cool fill (_fill) shares the same mask; the scenery keeps its own LAYER_SCENERY fill (_build_region).
const MINI_KEY_YAW := 36.0    # the miniatures' key light comes from the camera side (issue 4440: battle's own key, LOOK.apply_ship_stage_env)
const MINI_RIM := 1.5         # the back rim on the miniatures, so a dark hull keeps its edge on black space (issue 4299: was 1.1)
# Issue 4299: a low pool of slate light behind each stop's model, so a dark hull has something to stand out from. It is
# dimmer than any lane, sits behind the model (the model covers it) and follows the stop's tier like its other lights.
const BACKPLATE := Color(0.30, 0.37, 0.47)
const BACKPLATE_GAIN := 0.34
const MINI_MASK := 1 | LAYER_AHEAD | LAYER_BEHIND
const LANE_AHEAD := 0.45      # issue 4030 R3: a route you cannot take yet reads crisp, well above GS.PALE (0.25) on dark space
const LANE_LIT := 0.62        # the routes through the stop pointed at
const LANE_LOOK := 0.72       # issue 4012: a pointed-at jump's ways on, kept above LANE_LIT so they still read brighter
const LANE_W := 0.9           # design px of an ordinary route line (was 0.6)
const LANE_NEXT := 1.55       # design px of an ember lane to a next jump (was 1.25)
const LANE_HOT := 2.1         # design px of the next jump's lane while it is pointed at (was 1.75)
const TIER_SCALE := [1.0, 0.85, 0.425]
var ui                        # campaign_ui.gd
var intel
var sys                       # map3d_system.gd
var props                     # map3d_props.gd (stations, gantries, dock frames, drones, asteroids at full finish)
var _wreck_assets := {}       # code, manifest section and path -> validated resource or null
var _prefetched_fleet_scenes: Array[String] = []   # issue 1542: speculative player fleet scene prefetches (and _read_files)
var _text_widths := {}
var _drones: Array = []       # [node, center, radius, speed, phase, height]
var vpc: SubViewportContainer
var vp: SubViewport
var cam: Camera3D
var env: Environment
var root3: Node3D
var token: Node3D
var sheet_veil: TextureRect
var overlay: Control
var card: PanelContainer      # the hover tip: the only box on the map
var card_box: VBoxContainer
var quality := "high"         # "max", "high" or "low" (ui.map_quality)
var _ui_quality := ""         # tracks ui.map_quality so explicit set_quality("max") is not clobbered
var backdrop := false:        # true: drawn behind another page (no labels, no hover, no input)
	set(value):
		backdrop = value
		if value: _drag = false
var _sig := ""
var _nodes := {}              # id -> {n, pos, obj, ring, rmat, mats, top, rival, theta, r}
var _lanes := {}              # "a>b" -> {a, b, mi, mat, hazard}
var _patrols: Array = []      # [node, center, radius, speed, phase, stop_id]
var _sync_lights: Array = []  # lights that pulse in step (the Hegemony look)
var _debris: Node3D = null
var _hot := ""
var _routes: Array = []       # routes through the hovered node (map_intel.routes_through)
var _look := {}               # issue 4012: the hovered stop's look-ahead (map_intel.lookahead), next jumps included
var _hot_by_row := false      # the hovered stop came from its route row on the rail (two-way row and map hover)
var hunter_ghost_marks := {}     # id -> where the hollow diamond (a projected Hunter meeting) was drawn last frame
var warn_marks := {}          # id -> where the No repair before boss warning was drawn last frame
var _danger := {}             # id -> danger dict (cached per refresh)
var _focus := 0
var _kb := -1                 # the stop the arrow keys are on (an index into _kb_order)
var _t := 0.0
var _sun_t := 0.0             # map-local shader clock for the 3D Hollow Sun body (isolated from global FX clock; sky stays fixed)
var _flying := false
const FLIGHT_SECONDS := 2.4
var _reachable := {}          # all descendants of the choices allowed by the campaign
var _flight_id := ""
var _flight_curve: Curve3D
var _flight_time := 0.0
var _flight_rotation := Quaternion.IDENTITY
var _flight_heights := Vector2.ZERO
var _arrival_tween: Tween
var _engine_mounts: Array[Vector3] = []
var _token_ships: Array[Node3D] = []
var _token_waits: Array[String] = []   # files of the ships the marker was made without; a stop keeps its own in "waits"
var _token_glow: MeshInstance3D
var _token_light: OmniLight3D
var _token_rim: OmniLight3D   # issue 4054 B5: a soft key over the fleet, so the parked token reads against the dark
const TOKEN_RIM_ENERGY := 0.9
var _wake_samples: Array = []
var _wake_mesh: ImmediateMesh
var _wake_node: MeshInstance3D
var _wake_material: StandardMaterial3D
var _rng := RandomNumberGenerator.new()
var _cam_focus := Vector3.ZERO   # where the camera leans (eased); zero = the whole chart
var _cam_zoom := 1.0             # 1 = the whole chart; smaller = closer (arrival and jump moves)
var _uz := 1.0                   # the player's zoom (eased toward _uz_t)
var _uz_t := 1.0
var _pan := Vector3.ZERO         # the player's pan on the chart plane (eased toward _pan_t)
var _pan_t := Vector3.ZERO
var _drag := false
var _drag_at := Vector2.ZERO
var _pointer_offset := Vector2.ZERO
var _arrive_t := 0.0
var _last_pos = null
var loading := false:
	set(v):
		loading = v
		if v: _drag = false
		# A Jump pressed under the loading cover runs once the cover clears (issue 1448).
		if not v and _queued_jump: _run_queued_jump.call_deferred()
# Issue 4615 (Burn 6, win 5): the covered load builds the sector a few milliseconds at a time, so the cover keeps moving.
# It used to hold one frame for 3.7 to 4.9 s. Headless runs build in one go (-1), as the checks and bots expect. A map whose
# files come from workers has to give frames back to receive them, so -1 there gives one back after every part.
var slice_us := 6000 if DisplayServer.get_name() != "headless" else -1
const WIDE_DIST := 260.0     # where the camera waits during a sliced build: far enough to see every stop
const READ_WAIT_MS := 6000   # this long with no model file landing, and the build goes on without the late ones (_late)
var _file_reads := {}        # path -> model file of the sector under construction, held so the build finds it loaded
var _late_files := {}        # path -> the files this sector does without. true: its read failed, so only the next build asks for it again
var _missed: Array[String] = []   # the files the stop or marker being made went without (_without)
var _slicing := false        # set by _load_sector for its own _build call; any other _build call runs in one go
var _slice_t0 := 0
var _building := false       # the sector is half built: nothing reads or animates it yet
var _build_gen := 0          # goes up when a build starts or is dropped, so an older build that wakes up stops
var _build_run: Dictionary   # the run the build reads; a different one makes the build stale
var _load_gen := 0           # goes up when a covered load starts or is left, so an older load that wakes up stops
var _cover: CanvasLayer
var _resume := false         # the map left the tree under its cover: it loads again when it is back
var _queued_jump := false   # a Jump pressed during loading; it jumps to the confirmed pick when loading clears (a new pick cancels it)
var _queued_id := ""        # the stop the queued Jump confirmed; the jump runs only if it is still the pick and still offered
var _queued_map: Dictionary # the sector it was confirmed in: stop ids repeat in the next one (issue 4615)
var sector_world: Node3D
var _fill: DirectionalLight3D
var _rim: DirectionalLight3D      # issue 4030: a soft back light that rims stops, stations and the fleet
var _mini_key: DirectionalLight3D # issue 4030 R3: the miniatures' own key light (MINI_MASK only)
var reduce_motion := false
var reduce_flashing := false
var _sun_body := {}
var _dead_hull_shaders := {}
var _jump_gate: Node3D = null
var _jump_gate_inner: Node3D = null
var _exit_gate_boss_id := ""
var _exit_gate_marker_pos := Vector2.ZERO
var _exit_gate_marker_drawn := false

func _enter_tree() -> void:
	if _resume: _resume_load.call_deferred()

func _resume_load() -> void:
	if _resume:   # out of the tree again, the load only asks for the next return
		_resume = false
		sync()

func _exit_tree() -> void:
	if loading or _building: _leave_load()
	_suspended.clear()
	_retire_fleet_prefetches()
	_dead_hull_shaders.clear()
	_wreck_assets.clear()
	_text_widths.clear()

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	vpc = SubViewportContainer.new(); vpc.stretch = true; vpc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); vpc.mouse_filter = Control.MOUSE_FILTER_IGNORE; add_child(vpc)
	vp = SubViewport.new(); vp.own_world_3d = true; vpc.add_child(vp)
	# issue 1437: the player's Render scale (main.gd _apply_display) covers this full-screen view too
	vp.add_to_group("player_3d_viewport")
	var rs := float(Engine.get_meta("render_scale")) if Engine.has_meta("render_scale") else 1.0
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR if rs >= 1.0 else Viewport.SCALING_3D_MODE_FSR
	vp.scaling_3d_scale = rs
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR; env.background_color = Color(0.004, 0.006, 0.012)
	_mini_key = DirectionalLight3D.new(); _mini_key.name = "MiniatureKey"; _mini_key.light_cull_mask = MINI_MASK; vp.add_child(_mini_key)
	Look.apply_ship_stage_env(env, _mini_key, null, MINI_KEY_YAW)   # the sector sets its own ambient and fill below
	env.glow_enabled = true; env.glow_intensity = 0.55; env.glow_strength = 0.9; env.glow_bloom = 0.0; env.glow_hdr_threshold = 1.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE   # tight glow only: wide levels would wash light over the Hollow Sun's black core
	for lv in 7: env.set_glow_level(lv, lv >= 1 and lv <= 4)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; env.ambient_light_color = Color(0.32, 0.36, 0.48); env.ambient_light_energy = 0.32
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY   # metal plating picks up the nebula and the stars
	env.adjustment_enabled = true; env.adjustment_contrast = 1.06; env.adjustment_saturation = 1.08
	var we = WorldEnvironment.new(); we.environment = env; vp.add_child(we)
	_fill = DirectionalLight3D.new(); _fill.rotation_degrees = Vector3(-38, 150, 0); _fill.light_color = Color(0.62, 0.72, 1.0)
	_fill.light_cull_mask = MINI_MASK; vp.add_child(_fill)
	_rim = DirectionalLight3D.new(); _rim.basis = Basis.looking_at(Vector3(0.25, -0.5, 0.83), Vector3.UP)
	_rim.light_color = Color(0.86, 0.9, 1.0); _rim.light_energy = MINI_RIM; _rim.light_cull_mask = MINI_MASK; vp.add_child(_rim)
	cam = Camera3D.new(); cam.fov = 36.0; cam.near = 0.5; cam.far = 4000.0; vp.add_child(cam)
	sheet_veil = TextureRect.new(); sheet_veil.texture = GS.sheet_veil(); sheet_veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sheet_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); sheet_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE; add_child(sheet_veil)
	if not resized.is_connected(_sync_sheet_veil): resized.connect(_sync_sheet_veil)
	_sync_sheet_veil()
	overlay = Control.new(); overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE; overlay.draw.connect(_draw_overlay); add_child(overlay)
	card = PanelContainer.new(); card.visible = false; card.mouse_filter = Control.MOUSE_FILTER_IGNORE; add_child(card)
	card_box = VBoxContainer.new(); card_box.add_theme_constant_override("separation", 0); card_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(card_box)
	card.minimum_size_changed.connect(func(): _card_layout_dirty = true)
	mouse_exited.connect(func():   # the pointer left the chart (onto the briefing column, say): no stop is pointed at
		if not _hot_by_key and not _flying and intel != null: _set_hot(""))

func _C(): return ui.C if is_instance_valid(ui) else null
const MINI_SHADOW_DIST_MIN := 420.0   # covers full sector framing + ZOOM_MAX across sectors 1..3


func _effective_quality() -> String:
	if RenderingServer.get_current_rendering_method() == "gl_compatibility" or quality == "low": return "low"
	if quality == "max": return "max"
	if quality == "high":
		var shell := get_tree().root.get_node_or_null("Main") if is_inside_tree() else null
		if shell != null and "settings" in shell and shell.settings is Dictionary and str(shell.settings.get("quality", "")).to_lower() == "max":
			return "max"
	return quality

func _sync_mini_shadow_distance() -> void:
	if not is_instance_valid(_mini_key) or not _mini_key.shadow_enabled: return
	var need := MINI_SHADOW_DIST_MIN
	if is_instance_valid(cam):
		var cam_pos: Vector3 = cam.global_position if cam.is_inside_tree() else cam.position
		var zoom_cam: Vector3 = _fit_target + CAM_DIR * (_fit_dist * ZOOM_MAX) if _fit_dist > 0.0 else cam_pos
		for id in _nodes:
			var p: Vector3 = _nodes[id]["pos"]
			need = maxf(need, maxf(cam_pos.distance_to(p), zoom_cam.distance_to(p)) + 80.0)
	_mini_key.directional_shadow_max_distance = need

func _apply_quality() -> void:
	var eff := _effective_quality()
	var hi := eff != "low"
	var is_max := eff == "max"
	vp.msaa_3d = Viewport.MSAA_4X if hi else Viewport.MSAA_2X
	vp.positional_shadow_atlas_size = 4096 if hi else 0   # High/Max: the Hollow Sun's light casts soft shadows
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	env.set_glow_level(4, hi)
	env.ssao_enabled = is_max
	if is_max:
		env.ssao_radius = 1.2; env.ssao_intensity = 1.0; env.ssao_detail = 0.5
	if is_instance_valid(_mini_key):
		_mini_key.shadow_enabled = is_max
		if is_max:
			_mini_key.shadow_bias = float(Look.v2_of("bias")); _mini_key.shadow_normal_bias = float(Look.v2_of("normal_bias"))
			_mini_key.shadow_blur = float(Look.v2_of("shadow_blur")); _mini_key.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			_mini_key.directional_shadow_split_2 = 0.22; _mini_key.directional_shadow_split_3 = 0.50; _mini_key.directional_shadow_fade_start = 0.92
			_sync_mini_shadow_distance()
func _reduce_motion() -> bool:
	var shell := get_tree().root.get_node_or_null("Main") if is_inside_tree() else null
	if shell != null and "settings" in shell and shell.settings is Dictionary:
		return bool(shell.settings.get("reduce_motion", false))
	return reduce_motion
func _reduce_flashing() -> bool:
	var shell := get_tree().root.get_node_or_null("Main") if is_inside_tree() else null
	if shell != null and "settings" in shell and shell.settings is Dictionary:
		return bool(shell.settings.get("reduce_flashing", false))
	return reduce_flashing
func set_accessibility(motion: bool, flashing: bool) -> void:
	reduce_motion = motion
	reduce_flashing = flashing
	_sync_accessibility()
func _sync_accessibility() -> void:
	var rm := _reduce_motion()
	var rf := _reduce_flashing()
	if rm and _arrival_tween != null: _settle_arrival()
	if props != null: props.update_blinkers(_t, rf)
	if sys != null: sys.set_cloud_accessibility(rf)
	if sector_world != null and is_instance_valid(sector_world) and sector_world.has_method("set_sky_accessibility"):
		sector_world.set_sky_accessibility(rm, rf, 0.0)
	if not _sun_body.is_empty():
		World.set_hollow_sun_accessibility(_sun_body, rm, rf)
# Update only the 3D Hollow Sun body per frame; writing the sky ShaderMaterial dirties the 256px incremental radiance cubemap.
func _sync_map_shader_time() -> void:
	if not _sun_body.is_empty():
		World.set_hollow_sun_time(_sun_body, _sun_t)
# Issue 3055 item 2 (Neon's moonshot): the host hides this map for a battle, but its full-screen SubViewport kept its 4X
# MSAA buffers and the 4096 shadow atlas in video memory all battle. They go for the battle (a 2 x 2 target, no MSAA, no
# atlas, no updates) and come back as they were when the campaign screens return.
var _battle_released := {}
var _suspended := {}
func release_for_battle() -> void:
	if not _battle_released.is_empty() or vp == null or vpc == null:
		return
	_battle_released = {"stretch": vpc.stretch, "update": vp.render_target_update_mode}
	vpc.stretch = false
	vp.size = Vector2i(2, 2)
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.positional_shadow_atlas_size = 0
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if root3 != null or _building or loading:
		var C_now = _C()
		var run_now: Variant = C_now.get("RUN") if C_now != null else null
		var prev_sig := _sig if not _sig.is_empty() else (_sector_sig() if run_now is Dictionary and run_now.get("map") is Dictionary else "")
		var prev_cam := {"uz": _uz_t, "pan": _pan_t}
		if root3 != null and ResourceLoader.has_cached("res://render/mesh_retire.gd"): load("res://render/mesh_retire.gd").detach_tree(root3)
		if loading or _building: _leave_load(); _resume = false; _suspended.clear()
		else: _drop_build(); _suspended = {"sig": prev_sig, "cam": prev_cam, "run": run_now if run_now is Dictionary else {}}
		if ResourceLoader.has_cached(SHIP_VIEW): load(SHIP_VIEW).clear_look_cache()
		if ResourceLoader.has_cached("res://fx/fx_hull.gd"): load("res://fx/fx_hull.gd").prune_dead.call_deferred()
func restore_after_battle() -> void:
	if _battle_released.is_empty() or vp == null or vpc == null:
		return
	var was := _battle_released
	_battle_released = {}
	vp.render_target_update_mode = was["update"]
	_apply_quality()
	vpc.stretch = bool(was["stretch"])   # stretch back on sizes the target to the container again
func released_for_battle() -> bool:
	return not _battle_released.is_empty()
func set_quality(qv: String) -> void:
	if is_instance_valid(ui) and ui.get("map_quality") != null:
		_ui_quality = str(ui.map_quality)
	if qv == quality: return
	quality = qv; _sig = ""   # rebuild with the new detail
	if vp != null and env != null and _battle_released.is_empty():
		_apply_quality()
	if visible: sync()
# Presentation coordinates only. The route graph, node records and random streams stay in the campaign.
func _polar(n: Dictionary) -> Vector2:
	var p = _pos(n)
	return Vector2(atan2(-p.z, p.x), Vector2(p.x, p.z).length())
func _outer_radius() -> float:
	return System.sector_look(int(_C().RUN.get("sector", 1)))["extent"]
func _pos(n: Dictionary) -> Vector3:
	return System.stop_position(n, _C().RUN["map"]["cols"].size(), int(_C().RUN.get("sector", 1)))
func _entry_pos() -> Vector3:
	var first = _pos({"col": 0, "y": 0.5})
	var next = _pos({"col": 1, "y": 0.5})
	return first - (next - first).normalized() * 16.0

func _sync_sheet_veil() -> void:
	if not is_instance_valid(sheet_veil): return
	var vs: Vector2 = get_viewport().get_visible_rect().size if is_inside_tree() else size
	if vs.x <= 0.0: vs = size if size.x > 0.0 else Vector2(1920.0, 1080.0)
	var vw: float = size.x if size.x > 0.0 else vs.x
	var cap: float = minf(vw, float(UiScale.px(VEIL_W, UiScale.k_for(vs))))
	if vw > vs.y * 2.0 and vw * 0.43 > cap:
		sheet_veil.anchor_right = 0.0; sheet_veil.offset_right = cap
	else:
		sheet_veil.anchor_right = 0.43; sheet_veil.offset_right = 0.0

# ---------------- building the sector ----------------
func sync() -> void:
	sheet_veil.visible = not backdrop
	_sync_sheet_veil()
	if _controls_covered(): _drag = false
	var C = _C()
	if C == null or C.RUN == null: return
	if intel == null or intel.C != C: intel = Intel.new(C)
	intel.ai_level = ui.ai_level
	if ui.get("map_quality") != null:
		var ui_q := str(ui.map_quality)
		if ui_q != _ui_quality:
			_ui_quality = ui_q
			if ui_q != quality:
				quality = ui_q; _sig = ""
	var sig := _sector_sig()
	if sig != _sig:
		if released_for_battle() or (backdrop and root3 == null): return
		var shell := get_tree().root.get_node_or_null("Main") if is_inside_tree() else null
		if shell != null and shell.has_method("_pause_open") and bool(shell._pause_open()):
			if shell.has_method("_defer_campaign_map_sync"): shell._defer_campaign_map_sync()
			return
		if not loading: _load_sector(sig)
		return
	if _building: return   # the load refreshes the whole sector once it is built
	if token != null and C.RUN.get("pos") != _last_pos and not _flying:
		_last_pos = C.RUN.get("pos"); _arrive(false)
	_sync_accessibility()
	_refresh()

func _sector_sig() -> String:
	var C = _C(); var m = C.RUN["map"]
	return str(C.RUN["sector"]) + "|" + FactionIds.stem(m.get("fac")) + "|" + str(m["edges"].hash()) + "|" + str(m.get("region")) + "|" + _effective_quality()

func _load_sector(sig: String) -> void:
	_resume = not is_inside_tree()
	if _resume: return
	_load_gen += 1
	var gen := _load_gen
	loading = true
	var cover := Loading.new(); _cover = cover
	if ui != null and ui.has_method("cover_confirm"): cover.on_confirm = ui.cover_confirm
	add_child(cover)
	# Paint the cover before building models or uploading textures.
	await get_tree().process_frame
	if gen != _load_gen or _cancel_sector_load(cover): return
	await get_tree().process_frame
	if gen != _load_gen or _cancel_sector_load(cover): return
	_slicing = slice_us >= 0 or _has_workers()
	await _build(sig)
	if gen != _load_gen: return
	_building = false   # a script error inside the build must not leave the map frozen
	if _cancel_sector_load(cover): return
	if root3 == null:   # the build was dropped as stale: load what the run shows now
		cover.queue_free()
		loading = false
		sync()
		return
	var C_now = _C()
	var run_now: Variant = C_now.get("RUN") if C_now != null else null
	var resumed: bool = not _suspended.is_empty() and sig == str(_suspended.get("sig", "")) and run_now is Dictionary and is_same(_suspended.get("run"), run_now)
	var saved_cam: Dictionary = (_suspended.get("cam", {}) as Dictionary).duplicate() if resumed else {}
	_suspended.clear()
	_last_pos = run_now.get("pos") if run_now is Dictionary else null
	_refresh()
	# As sector_world.wait_ready(), cap and all, but asked anew each frame: a direct _build puts another sky in its place, and
	# a wait inside the freed one would never wake.
	var t0 := Time.get_ticks_msec()
	while sector_world != null and sector_world.pending_bakes > 0 and not sector_world._parked() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	if gen != _load_gen or _cancel_sector_load(cover): return
	await Loading.settle(get_tree())
	if gen != _load_gen or _cancel_sector_load(cover): return
	if resumed:
		_arrive(false); _uz = float(saved_cam.get("uz", 1.0)); _uz_t = _uz
		_pan = saved_cam.get("pan", Vector3.ZERO) as Vector3; _pan_t = _pan
	else: _arrive(true)
	cover.queue_free()
	loading = false
	# Changes made during loading get their own covered rebuild.
	sync()

# The map left the tree under its cover. All of it goes now, not when a wait ends: a wait that wakes finds another number and
# stops, so it never asks a map without a tree for its next frame. A queued Jump stays queued for the load that follows.
func _leave_load() -> void:
	_load_gen += 1
	_drop_build()
	if is_instance_valid(_cover): _cover.queue_free()
	var jump := _queued_jump
	_queued_jump = false   # or `loading` would try it on the empty map
	loading = false
	_queued_jump = jump
	_resume = true

func _cancel_sector_load(cover: CanvasLayer) -> bool:
	var C = _C()
	if C != null and C.RUN != null: return false
	cover.queue_free()
	var had_jump := _queued_jump
	_queued_jump = false; _queued_id = ""
	loading = false
	if had_jump: _reset_jump_label()
	_suspended.clear()
	_sig = ""
	return true

func _mat(col: Color, emit: float, metal: float = 0.3, rough: float = 0.5) -> StandardMaterial3D:
	var mt = StandardMaterial3D.new(); mt.albedo_color = col; mt.metallic = metal; mt.roughness = rough
	if emit > 0: mt.emission_enabled = true; mt.emission = col; mt.emission_energy_multiplier = emit
	mt.set_meta("e0", emit); mt.set_meta("c0", col)
	return mt
# a hull from G2's ship view (the game's mesh for the faction and class), at map scale; null when the renderer is not in the build
func _hull(fac: String, cls: String, length: float, code: String = "", asset: Resource = null) -> Node3D:
	if not ResourceLoader.exists(SHIP_VIEW): return null
	var SV = load(SHIP_VIEW)
	var u = {"fac": fac, "cls": cls, "facing": 0, "tpl": "", "id": "map"}
	if code != "": u["code"] = code
	if not asset is PackedScene and _without(SV.hull_path(u)): return null
	var sv = SV.new()
	sv.campaign_map = true
	if asset is PackedScene: sv.pre_inst = asset.instantiate()
	sv.setup(u, Vector3.ZERO, false)
	var wrap = Node3D.new(); wrap.add_child(sv)
	if sv.ring != null: sv.ring.visible = false
	var k = length / max(0.1, float(sv.L)); wrap.scale = Vector3.ONE * k
	return wrap
# a soft cool fill from the camera's side onto a real hull whose far side the Hollow Sun leaves black
func _hull_fill(parent: Node3D, at: Vector3, rng: float) -> void:
	var l = OmniLight3D.new(); l.light_color = Color(0.75, 0.82, 1.0); l.light_energy = 2.4; l.omni_range = rng; l.omni_attenuation = 1.2
	l.position = at; l.shadow_enabled = false; parent.add_child(l)
func _code_for(fac: String, cls: String) -> String:
	if not ResourceLoader.exists(HT_PATH): return ""
	return load(HT_PATH).code_for(fac, cls)
# Ends a slice: gives a frame back once slice_us is spent, then says whether the build is still wanted. gen 0 never waits.
# Two rules for a new call. Everything built so far must hang under root3, so freeing the map frees it too. It must also have
# its final layers and light masks: the engine pairs lights with models by mask when it draws, and a mask changed later
# leaves that pair behind (_set_tier).
func _breath(gen: int) -> bool:
	if gen == 0 or Time.get_ticks_usec() - _slice_t0 < slice_us: return true
	return await _give_frame(gen)

func _give_frame(gen: int) -> bool:
	await get_tree().process_frame
	if gen != _build_gen: return false
	var C = _C()
	if C == null or not is_same(C.RUN, _build_run) or _sector_sig() != _sig:
		_drop_build()
		return false
	_slice_t0 = Time.get_ticks_usec()
	return true

func _drop_build() -> void:
	_build_gen += 1
	_building = false
	_file_reads.clear()
	_retire_fleet_prefetches()
	_clear_sector()
	_sig = ""

# Reads the sector's model files before the build draws them. A cold file takes 100 to 600 ms, a model made from it 4 to 50. They
# go through ship_view.gd's capped load queue, or one a slice on this thread when headless (issue 4485). A slow disk that still
# delivers gets all the time it needs: every file that lands starts the wait again.
func _read_files(gen: int) -> bool:
	if gen == 0 or not ResourceLoader.exists(SHIP_VIEW): return true
	var SV = load(SHIP_VIEW)
	var left := _sector_files(SV)
	for p in left + _prefetched_fleet_scenes: _failed(p)   # lets go of reads that failed for the last sector: a build tries every file anew
	_late_files.clear()
	_ask_workers(left, true)
	var until := Time.get_ticks_msec() + READ_WAIT_MS
	while not left.is_empty():
		var waiting := left.size()
		for p in left.duplicate():
			if SV.is_prefetch_pending(p): continue
			var failed := _failed(p)
			if not failed and not _landed(p) and _has_workers():
				_ask_workers([p], true)   # another page let go of the read. How this one ends shows on the next pass, never here
				continue
			var file: Resource = null if failed else SV.collect_prefetched(p)
			if file != null and not ResourceLoader.has_cached(p) and _has_workers():
				_ask_workers([p], true)   # the title screen reads its ship past the cache (battle.gd): a scene only we hold saves no load()
				continue
			_prefetched_fleet_scenes.erase(p)
			left.erase(p)
			if file != null: _file_reads[p] = file
			else: _late_files[p] = true
			if not await _breath(gen): return false
		if left.size() < waiting:
			until = Time.get_ticks_msec() + READ_WAIT_MS
			continue
		if Time.get_ticks_msec() >= until:
			for p in left: _late_files[p] = false
			_retire_fleet_prefetches()
			push_warning("[load] the sector map goes on without %s: no model file landed for %d ms" % [", ".join(left), READ_WAIT_MS])
			return true
		if not await _give_frame(gen): return false
	return true

# Whether workers read this map's files. Never headless (issue 4485): that renderer has no lock, so a worker's mesh load would
# race the map build (as in load_screen.gd), and this thread reads them instead.
func _has_workers() -> bool:
	return DisplayServer.get_name() != "headless" and ResourceLoader.exists(SHIP_VIEW) and load(SHIP_VIEW).prefetch_cap() > 0

func _ask_workers(paths: Array, first := false) -> void:   # puts files on ship_view.gd's load queue
	if paths.is_empty() or not is_inside_tree() or not _has_workers(): return
	for p in load(SHIP_VIEW).prefetch_ship_scenes(paths, first):
		if not (p in _prefetched_fleet_scenes): _prefetched_fleet_scenes.append(p)

# True when a worker could not read the file, now or earlier in this sector. The read is let go of here: collecting it would try
# the file again on this thread.
func _failed(path: String) -> bool:
	if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_FAILED:
		_late_files[path] = true
		_prefetched_fleet_scenes.erase(path)
		load(SHIP_VIEW).retire_prefetched_scenes([path])
	return _late_files.get(path, false)

func _landed(path: String) -> bool:   # in memory: taking it costs no read. A cached file whose last read failed is not taken yet
	var status := ResourceLoader.load_threaded_get_status(path)
	return status == ResourceLoader.THREAD_LOAD_LOADED or (status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE and ResourceLoader.has_cached(path))

# The one rule for every model on the map: this thread takes a file only when it is proven to be in memory. Anything else is
# late and gets a stand-in, whether its read is under way, failed, was let go of by another page, went to the reaper or never
# began. So nobody has to know what became of a read. _file_reads is no proof either: it only keeps files in the cache, and
# the ship, wreck and rock code all load by path. Ask this right before each use. The live map then has a worker read a late
# file, and does not ask again after a failure. A build asks for nothing here: _read_files did that for all of its files. Without
# workers this thread is the one that reads.
func _late(path: String) -> bool:
	if path == "" or not ResourceLoader.exists(SHIP_VIEW): return false
	if load(SHIP_VIEW).is_prefetch_pending(path): return true
	if _landed(path):
		_late_files.erase(path)
		return false
	if _failed(path): return true
	if not _has_workers() or not ResourceLoader.exists(path): return false   # no such file: ship_view.gd reads nothing and puts its placeholder there
	if not _building: _ask_workers([path])
	return true

func _without(path: String) -> bool:   # _late, for a part being made: the stop or the marker notes what it has to take in later
	if not _late(path): return false
	_missed.append(path)
	return true

func _live_node(id: String) -> Dictionary:
	var C = _C()
	if C is Object and C.has_method("findNode") and C.RUN is Dictionary:
		var found = C.findNode(id)
		if found is Dictionary: return found
	return _nodes[id]["n"] if _nodes.has(id) else {}

func _base_rival(C, n: Dictionary) -> String:
	if not (C is Object) or not C.has_method("nodeFaction") or not (C.RUN is Dictionary): return ""
	if str(n.get("type", "")) != "battle" or C.RUN.get("foes") == null: return ""
	var f := str(C.nodeFaction(n))
	return f if f != str(C.RUN["map"]["fac"]) and C.FACTIONS.has(f) else ""

# One read-only stop description shared across _sector_files, _add_node, _refresh, and _card_ships.
func _stop_desc(n: Dictionary, level_override := -1) -> Dictionary:
	var C = _C()
	var is_c: bool = C is Object and C.has_method("hunterRead")
	var kind := str(n.get("type", ""))
	var done: bool = View._jt(n.get("done"))
	var cleared: bool = View._jt(n.get("hunterCleared"))
	var is_fight := kind in ["battle", "elite", "boss"]
	var is_service := kind in ["shipyard", "drydock", "event"]
	var run_d: Dictionary = C.RUN if is_c and C.RUN is Dictionary else (C["RUN"] if C is Dictionary and C.get("RUN") is Dictionary else {})
	var map_d: Dictionary = run_d["map"] if run_d.get("map") is Dictionary else {}
	var theirs := str(map_d.get("fac", "meridian"))
	var base_fac := str(C.nodeFaction(n)) if is_fight and is_c else ""
	if base_fac == "": base_fac = theirs
	var N = View.hunter_read(C) if is_c else null
	var certainty: String = "" if done or not is_c else View.hunter_node_certainty(C, n, N)
	var hfac := ""
	if is_c and not done and not cleared and kind != "boss" and certainty == "certain" and N is Dictionary:
		var cand := str(N.get("fac", ""))
		if not View._jt(N.get("dead")) and float(C.z0(N.get("met"))) < float(run_d.get("sector", 1)) and not C.hunterBossOnly(N) and C.FACTIONS.has(cand):
			hfac = cand
	var role := ("hunter_fight" if hfac != "" else "fight") if is_fight else ("hunter_guard" if is_service and hfac != "" else "service")
	var danger_lv := 0
	if is_fight:
		danger_lv = level_override if level_override > 0 else (int(intel.danger(n).get("level", 1)) if intel != null else 1)
	return {"type": kind, "role": role, "certainty": certainty, "fac": hfac if hfac != "" else base_fac, "base_fac": base_fac, "danger": danger_lv, "done": done}

func _sector_files(SV) -> Array[String]:
	var C = _C(); var m = C.RUN["map"]; var theirs = m.get("fac", "meridian")
	var out: Array[String] = []
	var want := [[theirs, "Frigate"]]   # faction and class; the sector's patrols
	if int(C.RUN.get("sector", 1)) < 3: out.append(Props.JUMPGATE)
	for ship in _token_fleet():
		if ship != null: want.append([C.factionOfTpl(ship["tpl"]), str(C.HULLS[ship["tpl"]].get("cls", "Frigate"))])
	for col in m["cols"]:
		for n in col:
			var desc := _stop_desc(n)
			match desc["type"]:
				"event": out.append(Props.EVENT_BEACON)
				"shipyard":
					want.append([C.RUN["fac"], "Cruiser"])
					out.append(Props.Podium.bay_kit_path_for(C.RUN["fac"]))
				"drydock": want.append([C.RUN["fac"], "Frigate"])
				"battle", "elite", "boss":
					want.append([desc["base_fac"], "Frigate"])
					for member in System.fight_group(n, int(C.RUN["sector"]), int(desc["danger"])):
						want.append([desc["fac"], _member_class(desc["fac"], member)])
			if desc["role"] == "hunter_guard":
				want.append([desc["fac"], "Cruiser"])
	for ship in want: out.append(SV.hull_path({"fac": ship[0], "cls": ship[1]}))
	match str(m.get("region", "")):
		"boneyard":   # as _boneyard_wreck_specs picks them: up to four fleets that have a hull, then nine wrecks among them
			var pool: Array[String] = []
			for fac in [theirs, "hullbreakers", "meridian", "sunward", "eclipse", "glasswrights", "chorus"]:
				var biggest := "" if pool.has(fac) or pool.size() >= 4 else _wreck_path(SV, fac, 0)
				if biggest == "": continue
				out.append(biggest)
				out.append_array(_kit_files(fac))
				pool.append(fac)
			for i in (0 if pool.is_empty() else 9):
				for fac in [pool[i % pool.size()]] + pool:   # a fleet without a hull of that size leaves the slot to another
					var wreck := _wreck_path(SV, fac, i % 4)
					if wreck == "": continue
					out.append(wreck)
					break
		"frontier":
			out.append_array(_rock_files())
			out.append(_wreck_path(SV, theirs, 2))
			out.append_array(_kit_files(theirs))
		"deep":
			for spec in FAR_DERELICTS:
				out.append(_wreck_path(SV, spec[0], spec[1]))
				out.append_array(_kit_files(spec[0]))
	var once: Array[String] = []
	for p in out:
		if p != "" and not once.has(p) and ResourceLoader.exists(p): once.append(p)
	return once

func _wreck_path(SV, fac: String, tier: int) -> String:   # the file behind _resolve_wreck_class
	for cls in WRECK_TIER_CLASSES[posmod(tier, WRECK_TIER_CLASSES.size())]:
		var p: String = SV.hull_path({"fac": fac, "cls": cls})
		if p != "" and ResourceLoader.exists(p): return p
	return ""

# The loose plates and frames of a fleet's wrecks. world_living.gd reads them once and keeps them, whatever came of that read.
func _kit_files(fac: String) -> Array[String]:
	var none: Array[String] = []
	return none if System.LIVING._faction_wreck_cache.has(FactionIds.canon(fac)) else System.LIVING.faction_wreck_paths(fac)

func _wreck_kit(fac: String) -> Array:   # whole or empty: a wreck goes without until the next build when a piece is late
	for p in _kit_files(fac):
		if _without(p): return []
	return System.LIVING.faction_wreck_pieces(fac).map(func(piece): return piece["mesh"])

func _rock_files() -> Array[String]:   # the frontier's rocks. world_rocks.gd keeps each one it has read
	var out: Array[String] = []
	for rock in Props.ROCK_NAMES_LANDMARK + (Props.ROCK_NAMES_HI if quality != "low" else Props.ROCK_NAMES_LO) + Props.ROCK_NAMES_FRONTIER:
		if not Props.WR._meshes.has(rock): out.append(Props.WR.lib_dir + rock + ".glb")
	return out

func _clear_sector() -> void:
	if root3 != null: root3.queue_free()
	root3 = null; sector_world = null; region_scenery = null; _debris = null; _sun_body = {}
	token = null; _token_glow = null; _token_light = null; _token_rim = null; _wake_node = null
	_token_ships.clear(); _token_waits.clear(); _engine_mounts.clear(); _drones.clear(); props = null
	_nodes.clear(); _lanes.clear(); _patrols.clear(); _sync_lights.clear()
	_wreck_assets.clear(); _caption_slot.clear(); _text_widths.clear(); _late_files.clear()
	_jump_gate = null; _jump_gate_inner = null
	_exit_gate_boss_id = ""; _exit_gate_marker_pos = Vector2.ZERO; _exit_gate_marker_drawn = false

func _build(sig: String) -> void:
	if _building: _retire_fleet_prefetches()   # a direct call takes over from a sliced build: its reads go to the reaper
	_build_gen += 1
	var gen := _build_gen if _slicing else 0
	_slicing = false; _building = true; _slice_t0 = Time.get_ticks_usec()
	_sig = sig
	_cancel_arrival_tween()
	_flying = false; _flight_id = ""; _wake_samples.clear()
	_apply_quality()
	var C = _C(); var m = C.RUN["map"]; var fac = m.get("fac", "meridian")
	_build_run = C.RUN
	_clear_sector()
	root3 = Node3D.new(); vp.add_child(root3)
	var base_sig = str(C.RUN["sector"]) + "|" + FactionIds.stem(fac) + "|" + str(m["edges"].hash())   # preserve each stop's existing seed (R590: stem)
	_base_sig = base_sig; _rng.seed = hash(base_sig)
	sys = System.new(); sys.rng = _rng; sys.q = 1.0 if quality != "low" else 0.0; sys.backdrop_k = BACKDROP_K
	sys.set_sector(int(C.RUN["sector"]))
	sys.region = str(m.get("region", ""))
	env.ambient_light_energy = maxf(AMBIENT_FLOOR, float(sys.approach["ambient"]) * LIGHT_LIFT)
	_fill.light_energy = maxf(FILL_FLOOR, float(sys.approach["fill"]) * LIGHT_LIFT)
	props = Props.new(sys)
	if gen != 0: _aim_wide(m)
	sector_world = World.new(); root3.add_child(sector_world)
	var eff_q := _effective_quality()
	var shell := get_tree().root.get_node_or_null("Main") if is_inside_tree() else null
	var bake_quality := str(shell.settings.get("quality", "max")) if shell != null and "settings" in shell and shell.settings is Dictionary else ("low" if eff_q == "low" else "max")
	var r_motion := _reduce_motion()
	var r_flashing := _reduce_flashing()
	sys.set_cloud_accessibility(r_flashing)
	_sun_t = 0.0
	# Issue 3114: share the live SKY-C battle sky (RGBA16F/RGBA8 shared sector bake, P1 galaxy, ST-B stars,
	# stage 1/2/3), scaled to the map lens and dimmed by BACKDROP_K so routes, stops and words stay crisp.
	sector_world.build_campaign_map_sky(env, C.RUN, {
		"bake_quality": bake_quality,
		"quality": eff_q,
		"radiance_parity": true,
		"region": sys.region,
		"layout_seed": hash(base_sig),
		"fov": cam.fov,
		"cam_dir": CAM_DIR,
		"sun_dir": (sys.sun_pos - CAM_DIR.normalized() * 190.0).normalized(),
		"backdrop_k": BACKDROP_K,
		"reduce_motion": r_motion,
		"reduce_flashing": r_flashing,
		"use_local_t": true,
		"local_t": 0.0,
	})
	# Match flagship_podium.gd: scale star angular size to the 36-degree map lens at the map caller so world.gd keeps battle px untouched.
	if env.sky != null and env.sky.sky_material is ShaderMaterial and is_instance_valid(cam) and cam.fov > 0.0:
		(env.sky.sky_material as ShaderMaterial).set_shader_parameter("px", deg_to_rad(cam.fov) / 1080.0)
	sys.sector_world = sector_world
	if not await _breath(gen): return
	var hs = sys.hollow_sun(root3, SUN_R, {
		"quality": eff_q,
		"stage": int(C.RUN["sector"]),
		"reduce_motion": r_motion,
		"reduce_flashing": r_flashing,
		"local_t": _sun_t,
	})
	_debris = hs["debris"]
	_sun_body = hs.get("body", {})
	_tier_lights(hs.get("light"))
	if not await _breath(gen): return
	if not await _read_files(gen): return
	_rng.seed = hash(base_sig) + 7
	_find_reachable()
	var av := _avail()
	for col in m["cols"]:
		for n in col:
			_add_node(n)
			_set_tier(_nodes[n["id"]], _tier_of(n, av))
			if not await _breath(gen): return
	# the enemy's light over the far end of the system, where its flagship waits
	var L = System.look(fac); var bpos = _pos(m["cols"][m["cols"].size() - 1][0])
	root3.add_child(sys.mi(sys.flat(44, 44), sys.mat("TERR", {"col": Color(L["main"], 0.18 * BACKDROP_K)}), bpos + Vector3(0, -0.3, 0)))
	for e in m["edges"]:
		_add_lane(e[0], e[1])
		if not await _breath(gen): return
	_add_entry_lanes()
	if int(C.RUN.get("sector", 1)) < 3:
		_add_jump_gate(m)
		if not await _breath(gen): return
	if not await _add_patrols(gen): return
	if not await _build_region(gen): return
	if not await _breath(gen): return
	token = _make_token(); root3.add_child(token); _token_sig = _fleet_sig()
	token.position = _token_home()
	_make_wake()
	_focus = 0; _kb = -1
	_fit_key = ""
	# Fit the initial framing camera and lock map_sun_dir once per sector build so live motion never dirties the sky cubemap.
	if is_instance_valid(cam) and cam.is_inside_tree() and vp != null and vp.size.x > 2 and vp.size.y > 2 and size.x > 0.0 and size.y > 0.0:
		_fit(_free_rect())
		_sync_sky_direction()
	_file_reads.clear()
	_building = false

# A sliced build is drawn under the cover as it grows. Looking at the whole chart from the start spreads the first draws of
# its models over the slices too. The last step of the build sets the real frame.
func _aim_wide(m: Dictionary) -> void:
	var mid: Vector3 = (_pos(m["cols"][0][0]) + _pos(m["cols"].back()[0])) * 0.5
	cam.position = mid + CAM_DIR * WIDE_DIST
	cam.look_at(mid, Vector3.UP)

# The Hollow Sun lights the stops in three tiers. A light cannot be dimmer for one model than for the next, so each tier has
# its own render layer and its own copy of the sun's light: the full one (with the shadows) for your stop and the next jumps,
# two weaker ones for the stops further on and the stops behind you.
func _tier_lights(sun) -> void:
	if not (sun is OmniLight3D): return
	sun.light_cull_mask = 0xFFFFF & ~(LAYER_AHEAD | LAYER_BEHIND | LAYER_SCENERY)
	for i in [1, 2]:
		var l = OmniLight3D.new(); l.light_color = sun.light_color; l.light_energy = sun.light_energy * TIER_LIGHT[i]
		l.omni_range = sun.omni_range; l.omni_attenuation = sun.omni_attenuation; l.shadow_enabled = sun.shadow_enabled and float(sys.approach["infall"]) > 0.0
		l.light_cull_mask = LAYER_AHEAD if i == 1 else LAYER_BEHIND
		sun.get_parent().add_child(l); l.position = sun.position
	var scenery_light = OmniLight3D.new(); scenery_light.light_color = sun.light_color; scenery_light.light_energy = sun.light_energy * 0.5
	scenery_light.omni_range = sun.omni_range; scenery_light.omni_attenuation = sun.omni_attenuation
	scenery_light.light_cull_mask = LAYER_SCENERY; sun.get_parent().add_child(scenery_light); scenery_light.position = sun.position

# The place belongs to the whole map. Its own seed cannot perturb stop models or the rules stream.
# Both sides of the route band stay open; all dressing sits below and outside its full lane width.
func _region_point(t: float, side: float = 1.0, gap: float = 12.0) -> Vector3:
	var columns = _C().RUN["map"]["cols"].size()
	return System.stop_position({"col": t * (columns - 1), "y": 1.0 if side > 0 else 0.0}, columns, int(_C().RUN["sector"])) + Vector3(0, -5, side * gap)

func _wreck_scorch_tint(fac: String) -> Color:
	match fac:
		"meridian": return Color(0.24, 0.25, 0.27)
		"hullbreakers": return Color(0.26, 0.20, 0.16)
		"sunward": return Color(0.25, 0.21, 0.17)
		"eclipse": return Color(0.20, 0.19, 0.24)
		"glasswrights": return Color(0.22, 0.24, 0.27)
		_: return Color(0.23, 0.21, 0.19)

func _dead_hull_shader(split: bool) -> Shader:
	if not _dead_hull_shaders.has(split):
		# Exposed back faces inside a tear must respect glass and grown armour too.
		var code := System.SH.dead_hull(split).replace("METALLIC = 0.08;", "METALLIC = min(metal, 0.08);")
		_dead_hull_shaders[split] = ShaderKeep.of(code)
	return _dead_hull_shaders[split]

# Issue 4136: a wreck scrap in the map's rock shader (map3d_shaders.gd ROCK), made cold with the shader's own settings, so the
# prebuilt shader bank still serves it. rough_floor holds roughness at or above DEAD.ROUGHNESS (0.86), metal caps specular
# at 0.16, and with no ember and no sun edge it gives no light. Its noise lifts the tint by ROCK_PEAK at most.
const COLD_ROCK_METAL := 0.09
const ROCK_PEAK := 1.42
func _cold_rock(m: ShaderMaterial, fac: String) -> void:
	m.set_shader_parameter("metal", minf(float(m.get_shader_parameter("metal")), minf(COLD_ROCK_METAL, DEAD.metallic_cap(fac))))
	m.set_shader_parameter("rough_floor", DEAD.ROUGHNESS)
	m.set_shader_parameter("ember", 0.0)
	m.set_shader_parameter("rim_strength", 0.0)
	m.set_shader_parameter("tint", DEAD.into_band(m.get_shader_parameter("tint"), Color.WHITE, DEAD.SCRAP_BAND / ROCK_PEAK))
	DEAD.settle(m)
# The sector's wreck scraps arrive with a warm glowing edge (map3d_system.gd wreck_scraps, which makes fresh materials on
# every call). They take the same cold finish as the hull they came from.
func _cool_scraps(parent: Node3D, fac: String) -> void:
	for batch in parent.get_children():
		if batch is MultiMeshInstance3D and batch.material_override is ShaderMaterial:
			_cold_rock(batch.material_override, fac)
			DEAD.tag(batch)

const WRECK_TIER_CLASSES := [
	["Battleship", "Carrier", "Battle-barge", "Tomb-ark", "Ark", "Bio-titan", "Dreadnought", "Super-dreadnought", "Cruiser", "Destroyer", "Frigate"],
	["Cruiser", "Carrier", "Battleship", "Destroyer", "Frigate"],
	["Destroyer", "Cruiser", "Frigate"],
	["Frigate", "Destroyer", "Cruiser"],
]

func _wreck_hull_authored(fac: String, cls: String) -> bool:
	return _wreck_asset(fac, cls) != null

func _wreck_asset(fac: String, cls: String) -> Resource:
	var code := _code_for(fac, cls)
	if code == "" or not ResourceLoader.exists(SHIP_VIEW): return null
	var SV = load(SHIP_VIEW)
	var man: Dictionary = SV.manifest()
	# Match ShipView's priority. An invalid ships entry must still reject this class.
	for kind in ["ships", "hulls"]:
		if not (man.get(kind) is Dictionary and man[kind].get(code) is Dictionary): continue
		var path := str(man[kind][code].get("res", ""))
		var key := [code, kind, path]
		if _wreck_assets.has(key): return _wreck_assets[key]
		if _without(path): return null
		var hint := "PackedScene" if kind == "ships" else "Mesh"
		var asset: Resource
		if not path.is_empty() and ResourceLoader.exists(path, hint):
			asset = ResourceLoader.load(path, hint)
			if kind == "ships":
				if not (asset is PackedScene and asset.can_instantiate()): asset = null
			elif not (asset is Mesh and not asset is PrimitiveMesh and asset.get_surface_count() > 0):
				asset = null
		_wreck_assets[key] = asset
		return asset
	return null

func _is_authored_hull_node(hull: Node3D) -> bool:
	if hull == null or hull.get_child_count() == 0:
		return false
	var sv = hull.get_child(0)
	if sv == null or not ("hull_source" in sv) or not ("hull_res" in sv):
		return false
	if str(sv.hull_source) == "" or str(sv.hull_res) == "":
		return false
	var has_mesh := false
	for mi in hull.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if not m.visible or m.mesh == null:
			continue
		if m.mesh is PrimitiveMesh:
			return false
		has_mesh = true
	return has_mesh

# Different factions keep the three silhouettes distinct even on partial installs.
const FAR_DERELICTS := [
	["hullbreakers", 2, 2.6, -0.64],
	["meridian", 0, 4.1, 0.27],
	["sunward", 1, 3.4, 1.43],
]


func _resolve_wreck_class(fac: String, tier: int) -> String:
	var ladder: Array = WRECK_TIER_CLASSES[posmod(tier, WRECK_TIER_CLASSES.size())]
	for cand in ladder:
		var cls_name := str(cand)
		if _wreck_hull_authored(fac, cls_name):
			return cls_name
	return ""

func _cam_perp_dist(a: Vector3, b: Vector3) -> float:
	var view_dir := CAM_DIR.normalized()
	var d := b - a
	return (d - view_dir * d.dot(view_dir)).length()

func _boneyard_wreck_specs(sector_fac: String) -> Array:
	var fac_pool: Array[String] = []
	for cand in [sector_fac, "hullbreakers", "meridian", "sunward", "eclipse", "glasswrights", "chorus"]:
		var f := str(cand)
		if f != "" and not fac_pool.has(f) and _resolve_wreck_class(f, 0) != "":
			fac_pool.append(f)
			if fac_pool.size() >= 4:
				break
	if fac_pool.is_empty():
		return []
	var lengths := [9.4, 8.6, 7.6, 5.8, 7.2, 8.2, 6.2, 5.2, 6.8]
	# Staggered slots along the lower scenic belt plus two upper-flank hulks, well clear of stops and the Hollow Sun.
	var slots := [
		{"t": 0.22, "side": 1.0, "gap": 12.5, "y": -5.0},
		{"t": 0.45, "side": 1.0, "gap": 13.5, "y": -5.6},
		{"t": 0.68, "side": 1.0, "gap": 13.0, "y": -5.2},
		{"t": 0.90, "side": 1.0, "gap": 14.5, "y": -6.0},
		{"t": 0.34, "side": 1.0, "gap": 27.0, "y": -8.2},
		{"t": 0.58, "side": 1.0, "gap": 28.5, "y": -8.8},
		{"t": 0.81, "side": 1.0, "gap": 27.5, "y": -8.0},
		{"t": 0.26, "side": -1.0, "gap": 14.5, "y": -5.8},
		{"t": 0.54, "side": -1.0, "gap": 16.5, "y": -6.8},
	]
	var out: Array = []
	for i in lengths.size():
		var is_split: bool = i in [0, 2, 5, 7]
		var arch := "hulk"
		if is_split:
			arch = "sheared_drift" if i in [0, 5] else "shattered_end"
		var len_v: float = lengths[i]
		var wfac: String = fac_pool[i % fac_pool.size()]
		var wcls: String = _resolve_wreck_class(wfac, i % 4)
		if wcls == "":
			for alt_fac in fac_pool:
				wcls = _resolve_wreck_class(alt_fac, i % 4)
				if wcls != "":
					wfac = alt_fac
					break
		if wcls == "":
			continue
		out.append({
			"idx": i,
			"fac": wfac,
			"cls": wcls,
			"length": len_v,
			"split": is_split,
			"archetype": arch,
			"major_sign": 1.0 if i in [0, 7] else -1.0,
			"radius": len_v * (0.85 if is_split else 0.58),
			"slot": slots[i],
		})
	return out

func _boneyard_pos_clear(pos: Vector3, radius: float, placed: Array, sun_r: float) -> bool:
	for prev in placed:
		var pp: Vector3 = prev["pos"]
		var pr: float = float(prev["radius"])
		if pos.distance_to(pp) < radius + pr + 5.5:
			return false
		if _cam_perp_dist(pos, pp) < radius + pr + 4.2:
			return false
		if maxf(absf(pos.x - pp.x), absf(pos.z - pp.z)) < (radius + pr) * 0.92 + 1.5:
			return false
	for id in _nodes:
		var nd: Dictionary = _nodes[id]
		var np: Vector3 = nd["pos"]
		var rr: float = float(nd.get("ring_r", RING_R))
		var xz := Vector2(pos.x - np.x, pos.z - np.z).length()
		if xz < radius + rr + 6.0:
			return false
		if _cam_perp_dist(pos, np) < radius + rr + 3.5:
			return false
	if pos.distance_to(sys.sun_pos) < radius + sun_r + 8.0:
		return false
	if _cam_perp_dist(pos, sys.sun_pos) < radius + sun_r + 5.0:
		return false
	return true

# Returns {"ok": true, "pos": Vector3} when a non-overlapping spot is found, or {} when exhausted so the caller skips cleanly.
func _place_boneyard_wreck(spec: Dictionary, placed: Array, sun_r: float) -> Dictionary:
	var slot: Dictionary = spec["slot"]
	var r: float = float(spec["radius"])
	var base_t: float = float(slot["t"])
	var base_side: float = float(slot["side"])
	var base_gap: float = float(slot["gap"])
	var base_y: float = float(slot["y"])
	for attempt in 6:
		var jt: float = _rng.randf_range(-0.025, 0.025) * float(attempt + 1)
		var jg: float = _rng.randf_range(-1.8, 2.2) + float(attempt) * 1.4
		var p := _region_point(clampf(base_t + jt, 0.12, 1.02), base_side, base_gap + jg)
		p.y = base_y + _rng.randf_range(-0.9, 0.9)
		if _boneyard_pos_clear(p, r, placed, sun_r):
			return {"ok": true, "pos": p}
	for side_val in [base_side, -base_side]:
		for ring in range(0, 12):
			var gap_v := 11.0 + float(ring) * 5.0
			for step in range(0, 13):
				var t_v := 0.08 + float(step) * 0.082
				var p := _region_point(t_v, side_val, gap_v)
				p.y = base_y - float(ring) * 0.5
				if _boneyard_pos_clear(p, r, placed, sun_r):
					return {"ok": true, "pos": p}
	return {}

func _dead_hull(parent: Node3D, length: float, split: bool = false, fac: String = "meridian", cls: String = "Battleship", opts: Dictionary = {}) -> Node3D:
	var asset := _wreck_asset(fac, cls)
	if asset == null:
		var resolved := _resolve_wreck_class(fac, 0)
		if resolved == "":
			return null
		cls = resolved
		asset = _wreck_asset(fac, cls)
	var body = Node3D.new(); parent.add_child(body)
	var graveyard: bool = sys.region == "boneyard"
	var scorch := _wreck_scorch_tint(fac)
	var base := scorch.lightened(0.08) if graveyard else Color(0.20, 0.21, 0.23)
	var accent := scorch.lerp(System.look(fac)["main"], 0.25) if graveyard else Color(0.24, 0.25, 0.27)
	var arch: String = str(opts.get("archetype", "sheared_drift" if split else "hulk"))
	var usable_wreck := System.wreck_meshes(fac, opts["wreck_kit"] if opts.has("wreck_kit") else _wreck_kit(fac))
	DEAD.tag(body)
	var mat_tpl: ShaderMaterial = sys.mat(_dead_hull_shader(split))
	mat_tpl.set_shader_parameter("base", base)
	mat_tpl.set_shader_parameter("accent", accent)
	mat_tpl.set_shader_parameter("windows", 0.0)
	mat_tpl.set_shader_parameter("gain", 0.22 if graveyard else 0.14)
	mat_tpl.set_shader_parameter("metal", System.wreck_metal(fac, 0.30 if graveyard else 0.45))
	DEAD.chill(mat_tpl, fac, DEAD.hulk_band(fac))

	var piece_offsets: Array = []
	var piece_rotations: Array = []
	var cut_offset := 0.0
	var cut_dir := Vector3(1.0, 0.0, 0.0)

	if not split:
		var anchor := Node3D.new(); anchor.name = "Hulk"; body.add_child(anchor)
		var hull = _hull(fac, cls, length, "", asset)
		if not _is_authored_hull_node(hull):
			if hull != null:
				hull.free()
			parent.remove_child(body)
			body.queue_free()
			return null
		anchor.add_child(hull)
		var intact_cache := {}
		var stack := [hull]
		while not stack.is_empty():
			var node = stack.pop_back(); stack.append_array(node.get_children())
			if node is MeshInstance3D:
				var mi := node as MeshInstance3D
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality != "low" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				if mi.mesh == null: continue
				for s in mi.mesh.get_surface_count():
					var src := mi.get_active_material(s)
					var tex: Texture2D = (src as BaseMaterial3D).albedo_texture if src is BaseMaterial3D else null
					var key := tex.get_instance_id() if tex != null else 0
					if not intact_cache.has(key):
						var sm := mat_tpl.duplicate() as ShaderMaterial
						if tex != null:
							sm.set_shader_parameter("hull_albedo", tex)
							sm.set_shader_parameter("has_tex", 1.0)
						else:
							sm.set_shader_parameter("has_tex", 0.0)
						intact_cache[key] = sm
					mi.set_surface_override_material(s, intact_cache[key])
			elif node is Sprite3D or node is Light3D:
				node.visible = false
		piece_offsets.append(anchor.position)
		piece_rotations.append(anchor.rotation)
		# Battle-scarred flank fragments so intact hulks still read as crippled derelicts.
		if graveyard and not usable_wreck.is_empty():
			var scar_mat: ShaderMaterial = sys.mat("ROCK", {
				"tint": scorch.darkened(0.12), "metal": System.wreck_metal(fac, 0.72), "ember": 0.0,
			})
			_cold_rock(scar_mat, fac)
			var flank_z := -1.0 if _rng.randf() < 0.5 else 1.0
			var scar_x := _rng.randf_range(-0.22, 0.22) * length
			for k in (3 if quality != "low" else 2):
				var wm: Mesh = usable_wreck[(k + int(absf(scar_x) * 3.0)) % usable_wreck.size()]
				var cpos := Vector3(
					scar_x + _rng.randf_range(-0.14, 0.14) * length,
					_rng.randf_range(-0.07, 0.10) * length,
					flank_z * _rng.randf_range(0.14, 0.26) * length
				)
				var ch: MeshInstance3D = props.part(body, wm, scar_mat, cpos, Vector3(_rng.randf_range(-85, 85), _rng.randf_range(-180, 180), _rng.randf_range(-85, 85)))
				ch.scale = Vector3.ONE * length * _rng.randf_range(0.045, 0.085)
		body.set_meta("wreck", {
			"fac": fac, "cls": cls, "code": _code_for(fac, cls), "length": length, "split": false, "archetype": "hulk",
			"cut_offset": 0.0, "cut_dir": cut_dir,
			"piece_offsets": piece_offsets, "piece_rotations": piece_rotations,
			"radius": length * 0.58,
		})
		return body

	# Split wreck: asymmetric oblique jagged tear (never cut evenly at 0.0, never parallel mirrored halves).
	var major_sign: float = float(opts["major_sign"]) if opts.has("major_sign") else (-1.0 if _rng.randf() < 0.5 else 1.0)
	cut_offset = -major_sign * _rng.randf_range(0.12, 0.21)
	cut_dir = Vector3(1.0, _rng.randf_range(-0.32, 0.32), _rng.randf_range(-0.44, 0.44)).normalized()
	var cut_jag := _rng.randf_range(0.14, 0.22)
	var cut_seed := _rng.randf_range(1.5, 94.0)
	var blast_dir := (cut_dir * (-major_sign)).normalized()
	var lat_dir := Vector3(-blast_dir.z, 0.0, blast_dir.x)
	lat_dir = lat_dir.normalized() if lat_dir.length_squared() > 1e-4 else Vector3(0, 0, 1)
	var lat_sign := -1.0 if _rng.randf() < 0.5 else 1.0

	var section_defs: Array = [{
		"name": "MajorSection",
		"side": major_sign,
		"cm": Vector3(major_sign * (0.5 - absf(cut_offset)) * 0.5 * length, 0.0, 0.0),
		"drift": -blast_dir * length * _rng.randf_range(0.02, 0.05),
		"rot": Vector3(_rng.randf_range(-0.10, 0.10), _rng.randf_range(-0.08, 0.08), _rng.randf_range(-0.10, 0.10)),
	}]
	if arch != "shattered_end":
		var roll_s := -1.0 if _rng.randf() < 0.5 else 1.0
		var yaw_s := -1.0 if _rng.randf() < 0.5 else 1.0
		var pitch_s := -1.0 if _rng.randf() < 0.5 else 1.0
		section_defs.append({
			"name": "ShearedSection",
			"side": -major_sign,
			"cm": Vector3(-major_sign * (0.5 + absf(cut_offset)) * 0.5 * length, 0.0, 0.0),
			"drift": blast_dir * length * _rng.randf_range(0.20, 0.30)
				+ lat_dir * (lat_sign * length * _rng.randf_range(0.14, 0.22))
				+ Vector3(0.0, _rng.randf_range(-0.08, 0.10) * length, 0.0),
			"rot": Vector3(
				roll_s * _rng.randf_range(0.28, 0.65),
				yaw_s * _rng.randf_range(0.34, 0.82),
				pitch_s * _rng.randf_range(0.22, 0.52)
			),
		})

	for sdef in section_defs:
		var pivot := Node3D.new(); pivot.name = str(sdef["name"]); body.add_child(pivot)
		var cm: Vector3 = sdef["cm"]
		var drift: Vector3 = sdef["drift"]
		var rot: Vector3 = sdef["rot"]
		pivot.position = cm + drift
		pivot.rotation = rot
		var anchor := Node3D.new(); anchor.position = -cm; pivot.add_child(anchor)
		var hull = _hull(fac, cls, length, "", asset)
		if not _is_authored_hull_node(hull):
			if hull != null:
				hull.free()
			parent.remove_child(body)
			body.queue_free()
			return null
		anchor.add_child(hull)
		var norm_inv := Transform3D(Basis.from_scale(Vector3.ONE / maxf(length, 0.1)), Vector3.ZERO) * anchor.global_transform.affine_inverse()
		var mat_cache := {}
		var stack := [hull]
		while not stack.is_empty():
			var node = stack.pop_back(); stack.append_array(node.get_children())
			if node is MeshInstance3D:
				var mi := node as MeshInstance3D
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality != "low" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				if mi.mesh == null: continue
				for s in mi.mesh.get_surface_count():
					var src := mi.get_active_material(s)
					var tex: Texture2D = (src as BaseMaterial3D).albedo_texture if src is BaseMaterial3D else null
					var key := tex.get_instance_id() if tex != null else 0
					if not mat_cache.has(key):
						var sm := mat_tpl.duplicate() as ShaderMaterial
						sm.set_shader_parameter("cut_side", float(sdef["side"]))
						sm.set_shader_parameter("hull_inv", Projection(norm_inv))
						sm.set_shader_parameter("cut_offset", cut_offset)
						sm.set_shader_parameter("cut_dir", cut_dir)
						sm.set_shader_parameter("cut_jag", cut_jag)
						sm.set_shader_parameter("cut_seed", cut_seed)
						if tex != null:
							sm.set_shader_parameter("hull_albedo", tex)
							sm.set_shader_parameter("has_tex", 1.0)
						else:
							sm.set_shader_parameter("has_tex", 0.0)
						mat_cache[key] = sm
					mi.set_surface_override_material(s, mat_cache[key])
			elif node is Sprite3D or node is Light3D:
				node.visible = false
		piece_offsets.append(pivot.position)
		piece_rotations.append(pivot.rotation)

	# Authored Blender wreckage kit chunks at the jagged tear and trailing plume (RULEBOOK 6.9a: zero BoxMesh girders or glow quads).
	if not usable_wreck.is_empty():
		var tear_center := Vector3(cut_offset * length, 0.0, 0.0) + (section_defs[0]["drift"] as Vector3)
		var chunk_count := 8 if arch == "shattered_end" else 7
		var chunk_mat: ShaderMaterial = sys.mat("ROCK", {
			"tint": scorch.darkened(0.14), "metal": System.wreck_metal(fac, 0.74), "ember": 0.0,
		})
		_cold_rock(chunk_mat, fac)
		for k in chunk_count:
			var lip_piece := k < 3
			var t_plume := float(k - 2) / float(maxi(1, chunk_count - 2)) if not lip_piece else float(k) / 3.0
			var along: float
			var spread_lat: float
			var cscale: float
			if lip_piece:
				along = length * _rng.randf_range(0.015, 0.11)
				spread_lat = length * 0.11
				cscale = length * _rng.randf_range(0.065, 0.115)
			else:
				along = length * (lerpf(0.10, 0.44, t_plume) if arch == "shattered_end" else lerpf(0.07, 0.25, t_plume))
				spread_lat = length * (0.18 if arch == "shattered_end" else 0.14)
				cscale = length * _rng.randf_range(0.055, 0.115) * (1.0 - t_plume * 0.30)
			var cpos := tear_center + blast_dir * along + lat_dir * _rng.randf_range(-spread_lat, spread_lat) + Vector3(0.0, _rng.randf_range(-0.08, 0.09) * length, 0.0)
			var cmesh: Mesh = usable_wreck[k % usable_wreck.size()]
			var ch: MeshInstance3D = props.part(body, cmesh, chunk_mat, cpos, Vector3(_rng.randf_range(-180, 180), _rng.randf_range(-180, 180), _rng.randf_range(-180, 180)))
			ch.scale = Vector3(cscale * _rng.randf_range(0.85, 1.3), cscale * _rng.randf_range(0.75, 1.15), cscale * _rng.randf_range(0.8, 1.25))

	body.set_meta("wreck", {
		"fac": fac, "cls": cls, "code": _code_for(fac, cls), "length": length, "split": true, "archetype": arch,
		"cut_offset": cut_offset, "cut_dir": cut_dir,
		"piece_offsets": piece_offsets, "piece_rotations": piece_rotations,
		"radius": length * 0.85,
	})
	return body

func _region_breath(gen: int) -> bool:
	if gen != 0:   # before its first draw (_breath)
		for v in region_scenery.find_children("*", "VisualInstance3D", true, false):
			if v is Light3D: v.light_cull_mask = LAYER_SCENERY
			else: v.layers = LAYER_SCENERY
	return await _breath(gen)

func _build_region(gen := 0) -> bool:   # false: the build was dropped
	region_scenery = Node3D.new(); region_scenery.name = "RegionScenery"; root3.add_child(region_scenery)
	region_scenery.set_meta("region", sys.region)
	if not System.REGION_SCENERY.has(sys.region): return true
	region_scenery.set_meta("scenery", System.REGION_SCENERY[sys.region])
	_rng.seed = hash(_base_sig + "|region|" + sys.region)
	var landmark = Node3D.new(); landmark.name = "Landmark"; region_scenery.add_child(landmark)
	landmark.position = _region_point(0.53, 1, 14)
	var grey = Color(0.28, 0.3, 0.33); var lamp = Color(0.55, 0.65, 0.72)
	match sys.region:
		"boneyard":
			# Nine distinct, well-separated battle wrecks across opposing fleets and authored classes.
			# Every wreck enforces strict 3D and screen-plane clearance from other wrecks, stops and the Hollow Sun.
			var sector_fac := str(_C().RUN["map"].get("fac", "meridian"))
			var sun_r: float = float(sys.sun_core_radius(SUN_R)) * float(sys.approach["disc_outer"])
			var specs := _boneyard_wreck_specs(sector_fac)
			var placed: Array = []
			for spec in specs:
				var i: int = int(spec["idx"])
				var placement := _place_boneyard_wreck(spec, placed, sun_r)
				if placement.is_empty():
					continue
				var at: Vector3 = placement["pos"]
				var field = Node3D.new(); field.name = "Grave%d" % i; landmark.add_child(field)
				field.global_position = at
				field.rotation = Vector3(_rng.randf_range(-0.48, 0.48), _rng.randf_range(-PI, PI), _rng.randf_range(-0.52, 0.52))
				var length_v: float = float(spec["length"])
				var wfac: String = str(spec["fac"])
				var body := _dead_hull(field, length_v, bool(spec["split"]), wfac, str(spec["cls"]), {
					"archetype": str(spec["archetype"]),
					"major_sign": float(spec["major_sign"]),
				})
				if body == null:
					landmark.remove_child(field)
					field.queue_free()
					continue
				placed.append({"pos": at, "radius": float(spec["radius"])})
				sys.wreck_scraps(field, 8 if quality != "low" else 4, clampf(length_v * 0.40, 2.0, 3.6), _wreck_scorch_tint(wfac), _wreck_kit(wfac), wfac)
				_cool_scraps(field, wfac)
				if not await _region_breath(gen): return false
			if not placed.is_empty():
				var sun_rim_light := DirectionalLight3D.new()
				sun_rim_light.name = "BoneyardSunRim"
				# Issue 4136: the light that keeps a dark wreck off the sky. Almost white, so it shows each faction's own paint
				# in a blue sector instead of turning all six orange.
				sun_rim_light.light_color = Color(1.0, 0.94, 0.86)
				sun_rim_light.light_energy = 2.8
				sun_rim_light.shadow_enabled = false
				sun_rim_light.light_cull_mask = LAYER_SCENERY
				var rim_dir: Vector3 = landmark.global_position - (sys.sun_pos as Vector3)
				if rim_dir.length_squared() < 1e-4:
					rim_dir = Vector3(-1.0, -0.35, 0.4)
				sun_rim_light.basis = Basis.looking_at(rim_dir.normalized(), Vector3.UP)
				landmark.add_child(sun_rim_light)
		"nebula":
			for i in 11:
				var bank = sys.clouds(region_scenery, Color(0.32, 0.16, 0.65), Color(0.08, 0.32, 0.65), 3 if quality != "low" else 2, REGION_NEBULA_SPREAD, _region_point(float(i) / 10.0, 1, 4), 0.55, 0.12)
				bank.position.y = -13
				for cloud in bank.get_children(): cloud.material_override.set_shader_parameter("storm_rate", 0.45)
				if not await _region_breath(gen): return false
			sys.clouds(landmark, Color(0.3, 0.2, 0.7), Color(0.12, 0.42, 0.8), 8 if quality != "low" else 4, REGION_NEBULA_LANDMARK_SPREAD, Vector3.ZERO, 0.6, 0.22)
			sys.glow(landmark, Color(0.28, 0.45, 0.85), 13, Vector3.ZERO, 3.5, 0.38, 0.1)
			props.storm_core(landmark)
		"world":
			# Issue 3114 Run 2: smaller, deeper contested planet tucked into the outer lower-right margin,
			# lit directly by the 3D Hollow Sun with a shadowed night side melting into the sector nebula.
			landmark.position += WORLD_PLANET_OFFSET - CAM_DIR.normalized() * WORLD_PLANET_DEPTH_PUSH
			var surface: ShaderMaterial = sys.mat("BRIEFING_WORLD")
			var planet = sys.planet(landmark, System.PLANETS[1], WORLD_PLANET_RADIUS, Vector3.ZERO, true, surface)
			var sun_col: Color = (sys.approach["sun_color"] as Color).lerp(Color(1.0, 0.78, 0.56), 0.65)
			var neb_amb := Color(0.06, 0.09, 0.15)
			if sector_world != null and sector_world.setting is Dictionary and sector_world.setting.has("c1") and sector_world.setting.has("c2"):
				var c1: Vector3 = sector_world.setting["c1"]
				var c2: Vector3 = sector_world.setting["c2"]
				var avg := c1.lerp(c2, 0.5)
				neb_amb = Color(clampf(avg.x, 0.02, 0.65), clampf(avg.y, 0.02, 0.65), clampf(avg.z, 0.03, 0.75))
			var atmo_col := Color(0.34, 0.54, 0.76).lerp(neb_amb.lightened(0.28), 0.28)
			var spin_mi: MeshInstance3D = planet.get_node("spin")
			var cloud_seed := 11.0
			for cloud in spin_mi.get_children():
				var existing_cm: ShaderMaterial = cloud.material_override as ShaderMaterial
				if existing_cm != null and existing_cm.get_shader_parameter("seed") != null:
					cloud_seed = float(existing_cm.get_shader_parameter("seed"))
					break
			var surface_params := {
				"a": Color(0.42, 0.48, 0.36),
				"b": Color(0.09, 0.18, 0.30),
				"atmo": atmo_col,
				"kind": 1.0,
				"seed": 17.0,
				"q": sys.q,
				"sun_pos": sys.sun_pos,
				"sun_col": sun_col,
				"neb_amb": neb_amb,
				"cloud_seed": cloud_seed,
				"cloud_cover": 0.48,
				"night": 0.26,
				"light": 1.65,
			}
			for pk in surface_params:
				surface.set_shader_parameter(pk, surface_params[pk])
			var cloud_shader := ShaderKeep.of(System.SH.briefing_clouds())
			for cloud in spin_mi.get_children():
				var cloud_mat: ShaderMaterial = cloud.material_override as ShaderMaterial
				if cloud_mat == null:
					cloud_mat = sys.mat("CLOUDS")
					cloud.material_override = cloud_mat
				cloud_mat.shader = cloud_shader
				cloud_mat.set_shader_parameter("cover", 0.48)
				cloud_mat.set_shader_parameter("seed", cloud_seed)
				cloud_mat.set_shader_parameter("q", sys.q)
				cloud_mat.set_shader_parameter("sun_pos", sys.sun_pos)
				cloud_mat.set_shader_parameter("sun_col", sun_col)
				cloud_mat.set_shader_parameter("neb_amb", neb_amb)
				cloud_mat.set_shader_parameter("light", 1.15)
			var atmo_mi = planet.get_node_or_null("atmo")
			if atmo_mi is MeshInstance3D:
				var atmo_mat: ShaderMaterial = atmo_mi.material_override as ShaderMaterial
				if atmo_mat == null:
					atmo_mat = sys.mat("ATMO")
					atmo_mi.material_override = atmo_mat
				atmo_mat.set_shader_parameter("atmo", atmo_col)
				atmo_mat.set_shader_parameter("sun_pos", sys.sun_pos)
				atmo_mat.set_shader_parameter("sun_col", sun_col)
				atmo_mat.set_shader_parameter("gain", 1.25)
				atmo_mat.set_shader_parameter("sun_ground", 1.0)
			for i in 3:
				var station = props.station(landmark, grey, lamp); station.scale = Vector3.ONE * 0.22
				station.position = Vector3(-9.0 + i * 8.0, -0.6, 5.4 if i == 1 else -5.4)
				if not await _region_breath(gen): return false
		"frontier":
			# Issue 3633: break up the old evenly-spaced fence row and repeating mining rigs into an organic,
			# asymmetric deep-space belt with hero monolith anchors, irregular elongated rock pockets, sweeping
			# small-pebble drift, and at most one weathered derelict tucked naturally beside an outer monolith.
			var sun_r_fr: float = float(sys.sun_core_radius(SUN_R)) * float(sys.approach["disc_outer"])
			var hero_placed: Array = []
			var drift_anchors: Array = []
			var bare := _rock_files().any(_without)   # a rock is late: no belt until the next build
			# Hero Monolith 1: hollowed excavation asteroid offset asymmetrically to lower-mid-left foreground.
			var lm_pos := _frontier_clear_pos(0.35, 1.0, 19.0, -7.8, 8.5, hero_placed, sun_r_fr)
			landmark.position = lm_pos
			landmark.rotation = Vector3(0.22, 0.72, -0.18)
			if not bare: props.hollow_asteroid(landmark)
			hero_placed.append({"pos": lm_pos, "radius": 8.5})
			drift_anchors.append(lm_pos)
			if not await _region_breath(gen): return false
			# Hero Monolith 2: massive dark scanned rock monolith on the upper-left opposite flank.
			var m2_pos := _frontier_clear_pos(0.20, -1.0, 21.5, -9.8, 7.0, hero_placed, sun_r_fr)
			var m2 := Node3D.new(); m2.name = "HeroMonolithA"; region_scenery.add_child(m2); m2.position = m2_pos
			if not bare: props.frontier_monolith(m2, 3, Vector3(9.4, 6.0, 7.6), 1, Vector3(-24.0, 48.0, 31.0))
			if not bare: props.frontier_cluster(m2, {
				"seed": 11, "boulders": 2, "mediums": 5 if quality != "low" else 3, "pebbles": 10 if quality != "low" else 4,
				"spread_x": 9.5, "spread_z": 6.0, "spread_y": 3.0, "yaw": -0.55, "boulder_min": 2.2, "boulder_max": 3.6,
			})
			hero_placed.append({"pos": m2_pos, "radius": 7.0})
			drift_anchors.append(m2_pos)
			if not await _region_breath(gen): return false
			# Hero Monolith 3: deep lower-right fractured slab monolith balancing the asymmetric triangle.
			var m3_pos := _frontier_clear_pos(0.77, 1.0, 28.0, -11.6, 6.8, hero_placed, sun_r_fr)
			var m3 := Node3D.new(); m3.name = "HeroMonolithB"; region_scenery.add_child(m3); m3.position = m3_pos
			if not bare: props.frontier_monolith(m3, 11, Vector3(8.6, 5.2, 9.8), 0, Vector3(19.0, -64.0, -28.0))
			if not bare: props.frontier_cluster(m3, {
				"seed": 23, "boulders": 2, "mediums": 6 if quality != "low" else 3, "pebbles": 12 if quality != "low" else 5,
				"spread_x": 10.5, "spread_z": 5.8, "spread_y": 3.2, "yaw": 0.42, "boulder_min": 1.9, "boulder_max": 3.4,
			})
			hero_placed.append({"pos": m3_pos, "radius": 6.8})
			drift_anchors.append(m3_pos)
			if not await _region_breath(gen): return false
			# Irregular asymmetric mid-size rock pockets sweeping organically across depth, side and angle.
			var pocket_specs := [
				{"t": 0.09, "side": 1.0, "gap": 13.5, "y": -5.2, "sx": 8.4, "sz": 4.2, "sy": 2.4, "yaw": 0.48, "b": 2, "m": 6, "p": 14, "bmin": 1.8, "bmax": 3.1},
				{"t": 0.48, "side": -1.0, "gap": 15.5, "y": -6.8, "sx": 9.2, "sz": 5.0, "sy": 2.8, "yaw": -0.68, "b": 2, "m": 7, "p": 15, "bmin": 1.9, "bmax": 3.5},
				{"t": 0.56, "side": 1.0, "gap": 31.5, "y": -13.2, "sx": 11.4, "sz": 6.2, "sy": 3.4, "yaw": 0.28, "b": 3, "m": 7, "p": 16, "bmin": 2.0, "bmax": 3.7},
				{"t": 0.89, "side": 1.0, "gap": 16.5, "y": -7.0, "sx": 7.8, "sz": 4.8, "sy": 2.6, "yaw": -0.35, "b": 1, "m": 5, "p": 12, "bmin": 1.7, "bmax": 2.9},
				{"t": 0.67, "side": -1.0, "gap": 24.0, "y": -10.8, "sx": 8.8, "sz": 4.4, "sy": 3.0, "yaw": 0.82, "b": 2, "m": 5, "p": 12, "bmin": 1.8, "bmax": 3.2},
				{"t": 0.27, "side": 1.0, "gap": 29.0, "y": -12.4, "sx": 10.0, "sz": 5.6, "sy": 3.2, "yaw": -0.22, "b": 2, "m": 6, "p": 14, "bmin": 2.1, "bmax": 3.5},
			]
			for pi in pocket_specs.size():
				var ps: Dictionary = pocket_specs[pi]
				var ppos := _frontier_clear_pos(
					clampf(float(ps["t"]) + _rng.randf_range(-0.04, 0.04), 0.04, 0.96),
					float(ps["side"]),
					float(ps["gap"]) + _rng.randf_range(-2.5, 3.0),
					float(ps["y"]) + _rng.randf_range(-1.4, 1.4),
					5.0, hero_placed, sun_r_fr
				)
				var pocket := Node3D.new(); pocket.name = "FrontierCluster%d" % pi; region_scenery.add_child(pocket)
				pocket.position = ppos
				if not bare: props.frontier_cluster(pocket, {
					"seed": 41 + pi * 13,
					"boulders": int(ps["b"]),
					"mediums": int(ps["m"]) if quality != "low" else maxi(2, int(ps["m"]) / 2),
					"pebbles": int(ps["p"]) if quality != "low" else maxi(4, int(ps["p"]) / 3),
					"spread_x": float(ps["sx"]),
					"spread_z": float(ps["sz"]),
					"spread_y": float(ps["sy"]),
					"yaw": float(ps["yaw"]) + _rng.randf_range(-0.22, 0.22),
					"boulder_min": float(ps["bmin"]),
					"boulder_max": float(ps["bmax"]),
				})
				drift_anchors.append(ppos)
				if not await _region_breath(gen): return false
			# Organic tumbling pebble drift sweeping across the cluster pockets for dramatic scale contrast.
			var drift := Node3D.new(); drift.name = "FrontierDrift"; region_scenery.add_child(drift)
			if not bare: props.frontier_drift(drift, drift_anchors, 96 if quality != "low" else 36, 3633)
			if not await _region_breath(gen): return false
			# At most one weathered derelict anchor tucked asymmetrically in the lee of Hero Monolith B (never a row).
			var fr_fac := str(_C().RUN["map"].get("fac", "hullbreakers"))
			var fr_cls := _resolve_wreck_class(fr_fac, 2)
			if fr_cls != "":
				var derelict_anchor := Node3D.new(); derelict_anchor.name = "FrontierDerelict"; region_scenery.add_child(derelict_anchor)
				derelict_anchor.position = m3_pos + Vector3(-5.2, 1.3, 3.8)
				derelict_anchor.rotation = Vector3(0.38, -2.15, -0.44)
				var dbody := _dead_hull(derelict_anchor, 5.4, true, fr_fac, fr_cls, {"archetype": "shattered_end", "major_sign": 1.0})
				if dbody != null:
					sys.wreck_scraps(derelict_anchor, 5 if quality != "low" else 3, 2.4, _wreck_scorch_tint(fr_fac), _wreck_kit(fr_fac), fr_fac)
					_cool_scraps(derelict_anchor, fr_fac)
				else:
					region_scenery.remove_child(derelict_anchor)
					derelict_anchor.queue_free()
		"deep":
			landmark.visible = false
			for i in FAR_DERELICTS.size():
				var spec: Array = FAR_DERELICTS[i]
				var cls := _resolve_wreck_class(spec[0], spec[1])
				if cls.is_empty():
					# The anchors and distress beacon also exist without installed hull meshes.
					cls = WRECK_TIER_CLASSES[posmod(spec[1], WRECK_TIER_CLASSES.size())][0]
				var dead := Node3D.new()
				region_scenery.add_child(dead)
				dead.position = _region_point(0.2 + i * 0.28, 1, 20)
				dead.rotation = Vector3(i * 0.21, spec[3], -0.22 + i * 0.28)
				_dead_hull(dead, spec[2], false, spec[0], cls)
				if i == 1:
					var beacon = props.light(dead, Vector3(0, 0.6, 0), lamp, 0.6, true)
					props.blinkers.back()[2] = 7.0
				if not await _region_breath(gen): return false
	var parts = _parts(region_scenery)
	var fill = DirectionalLight3D.new(); fill.rotation_degrees = Vector3(-48, -28, 0); fill.light_color = Color(0.65, 0.72, 0.8)
	fill.light_energy = 0.8; fill.light_cull_mask = LAYER_SCENERY; region_scenery.add_child(fill)
	for visual in parts["vis"]: visual.layers = LAYER_SCENERY
	for light in parts["lights"]: light[0].light_energy *= 0.4; light[0].light_cull_mask = LAYER_SCENERY
	for gain in parts["gains"]: gain[0].set_shader_parameter(gain[1], gain[2] * 0.4); gain[0].set_meta("dimk", 0.4)
	for material in parts["std"]: material[0].emission_energy_multiplier = material[1] * 0.4
	return true

func _frontier_pos_clear(pos: Vector3, radius: float, placed: Array, sun_r: float) -> bool:
	for prev in placed:
		var pp: Vector3 = prev["pos"]
		var pr: float = float(prev["radius"])
		if pos.distance_to(pp) < radius + pr + 3.0:
			return false
	for id in _nodes:
		var nd: Dictionary = _nodes[id]
		var np: Vector3 = nd["pos"]
		var rr: float = float(nd.get("ring_r", RING_R))
		if Vector2(pos.x - np.x, pos.z - np.z).length() < radius + rr + 4.5:
			return false
	if pos.distance_to(sys.sun_pos) < radius + sun_r + 6.5:
		return false
	return true

func _frontier_clear_pos(t: float, side: float, gap: float, y_val: float, radius: float, placed: Array, sun_r: float) -> Vector3:
	var best := _region_point(t, side, gap)
	best.y = y_val
	if _frontier_pos_clear(best, radius, placed, sun_r):
		return best
	for attempt in range(1, 10):
		var g_try := gap + float(attempt) * 3.2
		for dt in [0.0, -0.05, 0.05, -0.10, 0.10]:
			var cand := _region_point(clampf(t + dt, 0.04, 0.96), side, g_try)
			cand.y = y_val - float(attempt) * 0.4
			if _frontier_pos_clear(cand, radius, placed, sun_r):
				return cand
	return best

func _add_jump_gate(m: Dictionary) -> void:
	if not m.has("cols") or (m["cols"] as Array).is_empty():
		return
	var last_col: Array = m["cols"].back()
	if last_col.is_empty():
		return
	var boss_n: Dictionary = last_col[0]
	for cand in last_col:
		if str(cand.get("type", "")) == "boss":
			boss_n = cand
			break
	var boss_id := str(boss_n["id"])
	_exit_gate_boss_id = boss_id
	var bpos := _pos(boss_n)
	var prev_col := maxi(0, (m["cols"] as Array).size() - 2)
	var before := _pos({"col": prev_col, "y": 0.5})
	var away := bpos - before
	away.y = 0.0
	away = away.normalized() if away.length_squared() > 1e-4 else Vector3.RIGHT
	var sector_num := int(_C().RUN.get("sector", 1))
	var back_bias := -2.2 if sector_num == 2 else -0.8
	var gate_pos := bpos + away * 8.0 + Vector3(0.0, 2.4, back_bias)
	var sun_disc_r := float(sys.sun_core_radius(SUN_R)) * float(sys.approach["disc_outer"])
	var min_sun_dist := sun_disc_r + 5.6
	if gate_pos.distance_to(sys.sun_pos) < min_sun_dist:
		var out_sun: Vector3 = gate_pos - (sys.sun_pos as Vector3)
		out_sun.y = 0.0
		out_sun = out_sun.normalized() if out_sun.length_squared() > 1e-4 else Vector3(0.0, 0.0, -1.0)
		gate_pos = Vector3(sys.sun_pos.x, gate_pos.y, sys.sun_pos.z) + out_sun * min_sun_dist
	if not _without(Props.JUMPGATE):   # without its model the way out keeps its route and its mark
		var built: Dictionary = props.jump_gate(root3)
		_jump_gate = built["root"]
		_jump_gate_inner = built["inner"]
		var approach_in := -away
		var face_dir := (approach_in * 0.68 + Vector3(0.0, 0.36, 0.64)).normalized()
		_jump_gate.position = gate_pos
		_jump_gate.basis = Basis.looking_at(-face_dir, Vector3.UP)
		_jump_gate.scale = Vector3.ONE * 0.92
		_jump_gate.set_meta("sector", sector_num)
		_jump_gate.set_meta("boss_id", boss_id)
		_jump_gate.set_meta("boss_pos", bpos)
	var gate_ground := Vector3(gate_pos.x, 0.0, gate_pos.z)
	var spur_curve: Curve3D = sys.lane_curve(bpos, gate_ground)
	var boss_ring_r := float(_nodes[boss_id]["ring_r"]) if _nodes.has(boss_id) else RING_R * 1.55
	var spur_k: float = float(ui.k) if ui != null and ui.get("k") != null else 1.0
	var spur_mat: ShaderMaterial = sys.mat("LANE_FLAT", {"col": for_screen(Color(GS.MAP_EMBER, 0.72)), "px": 0.9 * spur_k})
	var spur_mi: MeshInstance3D = sys.mi(sys.route_ribbon(spur_curve, 1.4, boss_ring_r * 1.05, 1.8), spur_mat, Vector3(0.0, 0.12, 0.0))
	spur_mi.name = "GateExitSpur"
	spur_mi.extra_cull_margin = spur_curve.get_baked_length()
	root3.add_child(spur_mi)

# ---------------- stop scenes ----------------
func _approach_heading(n: Dictionary) -> Dictionary:
	var before := _pos({"col": maxf(-1.0, float(n["col"]) - 1.0), "y": 0.5})
	var toward := before - _pos(n)
	toward.y = 0.0
	toward = toward.normalized() if toward.length_squared() > 1e-4 else Vector3(-1.0, 0.0, 0.0)
	return {"toward": toward, "heading": atan2(-toward.z, toward.x)}

# Bows point toward the preceding leg, where the player approaches from. ShipView's bow is local +X.
func _enemy_fleet(obj: Node3D, n: Dictionary, fac: String, level := -1) -> float:
	var t = str(n["type"])
	var heading := float(_approach_heading(n)["heading"])
	var formation = Node3D.new(); formation.name = "EnemyFleet"; formation.rotation.y = heading
	obj.add_child(formation)
	if level <= 0: level = int(intel.danger(n).get("level", 1))
	formation.set_meta("danger_level", level)
	var group = System.fight_group(n, int(_C().RUN["sector"]), level)
	for i in group.size():
		var member = group[i]
		var ship = _hull(fac, _member_class(fac, member), member["length"])
		if ship == null: continue
		ship.name = "Leader" if i == 0 else "Escort%d" % i
		ship.position = member["at"]; ship.rotation.y = member["yaw"]
		formation.add_child(ship); _map_ship_rim(ship)
	# A local neutral key keeps dark hulls readable even in the well. The normal stop tiers dim it too.
	var fill = OmniLight3D.new(); fill.light_color = Color(0.82, 0.87, 1.0)
	fill.light_energy = 8.0; fill.omni_range = 16.0; fill.omni_attenuation = 0.5
	fill.position = Vector3(-2, 5, 6); fill.shadow_enabled = false; obj.add_child(fill)
	return 4.0 if t == "boss" else 3.2

func _member_class(fac: String, member: Dictionary) -> String:
	return str(_C().HULLS[_C().FACTIONS[fac]["boss"]]["cls"]) if member["cls"] == "capital" else str(member["cls"])

func _map_ship_rim(hull: Node3D) -> void:
	for mesh in hull.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null: continue
		for surface in mesh.mesh.get_surface_count():
			var source = mesh.get_active_material(surface)
			if source is BaseMaterial3D:
				var material = source.duplicate(); material.rim_enabled = true; material.rim = maxf(material.rim, 0.28); material.rim_tint = 0.15
				material.set_meta(MAP_OWN, true)
				mesh.set_surface_override_material(surface, material)

var _base_sig := ""
func _shipyard(obj: Node3D, fac: String) -> Node3D:
	# ShipView substitutes a placeholder on a missing asset. Leave that berth open.
	var asset := _wreck_asset(fac, "Cruiser")
	var hull := _hull(fac, "Cruiser", 5.2, "", asset) if asset != null else null
	var yard: Node3D
	if _without(Props.Podium.bay_kit_path_for(fac)):   # a plain dock frame, as at a drydock
		yard = Node3D.new(); obj.add_child(yard)
		props.dock_frame(yard, SHIPYARD_LEN, 2.2, 2.6, Color(0.44, 0.46, 0.5), Color("#5fb3a6")).position.y = 1.8
	else: yard = props.shipyard(obj, fac, SHIPYARD_LEN, hull != null)
	yard.position = Vector3(0, 0.6, 0)
	yard.rotation_degrees = Vector3(0, -25, 0)
	if hull != null:
		hull.position = Vector3(0, 1.8, 0)
		yard.add_child(hull)
	return yard

static func _solid_pieces(root: Node3D, base_xf := Transform3D.IDENTITY) -> Array:
	var out: Array = []
	var stack: Array = [[root, base_xf]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var nd: Node = item[0]
		var xf: Transform3D = item[1]
		if nd != root and nd is Node3D and not (nd as Node3D).visible: continue
		for ch in nd.get_children():
			stack.append([ch, xf * (ch as Node3D).transform if ch is Node3D else xf])
		if nd is MeshInstance3D and nd.mesh != null:
			var m = nd.material_override
			if m is ShaderMaterial and m.shader != null and m.shader.code.contains("blend_add"): continue
			out.append([xf, nd.get_aabb()])
		elif nd is MultiMeshInstance3D and nd.multimesh != null and nd.multimesh.mesh != null:
			var mm: MultiMesh = nd.multimesh
			var mbb: AABB = mm.mesh.get_aabb()
			if nd.has_meta("instance_transforms") and nd.get_meta("instance_transforms") is Array:
				for ixf in (nd.get_meta("instance_transforms") as Array):
					out.append([xf * (ixf as Transform3D), mbb])
			else:
				var cnt: int = mm.instance_count if mm.visible_instance_count < 0 else mini(mm.instance_count, mm.visible_instance_count)
				for i in cnt:
					out.append([xf * mm.get_instance_transform(i), mbb])
	return out

static func _guard_clear(pieces: Array, guard_bb: AABB, cand: Vector3, heading: float, margin := 0.2) -> bool:
	var inv_g := Transform3D(Basis(Vector3.UP, heading), cand).affine_inverse()
	var gbb := guard_bb.grow(margin)
	for pc in pieces:
		if gbb.intersects((inv_g * (pc[0] as Transform3D)) * (pc[1] as AABB)):
			return false
	return true

func _add_hunter_guard(obj: Node3D, n: Dictionary, p: Vector3, fac: String) -> void:
	if _code_for(fac, "Cruiser") == "": return
	var guard := _hull(fac, "Cruiser", GUARD_LEN)
	if guard == null: return
	var ap := _approach_heading(n)
	var fwd: Vector3 = ap["toward"]
	var heading := float(ap["heading"])
	var side := Vector3.UP.cross(fwd).normalized()
	var sun_r := float(sys.sun_core_radius(SUN_R)) * float(sys.approach["disc_outer"]) + GUARD_LEN * 0.5 + 1.0
	var pieces := _solid_pieces(obj)
	var guard_bb := AABB()
	for pc in _solid_pieces(guard, Transform3D(Basis.from_scale(guard.scale), Vector3.ZERO)):
		var bb: AABB = (pc[0] as Transform3D) * (pc[1] as AABB)
		guard_bb = bb if guard_bb.size == Vector3.ZERO else guard_bb.merge(bb)
	if guard_bb.size == Vector3.ZERO:
		guard_bb = AABB(Vector3(-GUARD_LEN * 0.5, -0.5, -0.75), Vector3(GUARD_LEN, 1.0, 1.5))
	var off := Vector3.INF
	for dist: float in [5.0, 5.6]:
		if off.is_finite(): break
		for sign_s: float in [1.0, -1.0]:
			var cand := fwd * 1.4 + side * (dist * sign_s) + Vector3(0.0, 1.8, 0.0)
			if (p + cand).distance_to(sys.sun_pos) < sun_r: continue
			if _guard_clear(pieces, guard_bb, cand, heading):
				off = cand
				break
	if not off.is_finite():
		guard.free()
		return
	guard.name = "HunterGuard"
	guard.position = off
	guard.rotation.y = heading
	obj.add_child(guard)
	_map_ship_rim(guard)

func _add_node(n: Dictionary, desc0: Dictionary = {}) -> void:
	_missed.clear()
	_rng.seed = hash(_base_sig + "|" + str(n["id"]))
	var C = _C(); var pp = _polar(n); var p = _pos(n); var obj = Node3D.new(); obj.position = p; root3.add_child(obj)
	var desc: Dictionary = desc0 if not desc0.is_empty() else _stop_desc(n)
	var t: String = desc["type"]; var mats = []; var top = 2.0
	var gold = Color("#d0a64b"); var teal = Color("#5fb3a6"); var cyan = Color("#62ccff")
	var fight = t in ["battle", "elite", "boss"]
	var needs_fill: bool = t == "drydock"
	var d = {"n": n, "pos": p, "theta": pp.x, "r": pp.y, "fac": desc["fac"], "desc": desc}
	if fight:
		top = _enemy_fleet(obj, n, desc["fac"], int(desc["danger"]))
	else:
		match t:
			"shipyard":
				var yard := _shipyard(obj, C.RUN["fac"])
				# The organic, monolith and kiln kits supply their own key and rim.
				needs_fill = yard != null and yard.has_meta("bay_kit_id") and yard.get_meta("bay_kit_id") == "industrial"
				top = 3.8
			"drydock":
				# a dock frame round a docked hull, work lights on it, drones at the plates
				var DL = System.look(C.RUN["fac"])   # the dock alone
				var df = props.dock_frame(obj, DRYDOCK_LEN, 2.2, 2.6, Color(0.44, 0.46, 0.5), teal); df.position = Vector3(0, 1.8, 0); df.rotation_degrees = Vector3(0, -20, 0)
				var hk = _hull(C.RUN["fac"], "Frigate", 4.0)
				_hull_fill(df, Vector3(0, 1.4, 2.2), 6.0)   # light the docked hull's shadow side
				if hk != null: df.add_child(hk)
				else: props.part(df, props.box(3.6, 0.6, 0.9), props.hull_mat(Color(0.4, 0.4, 0.42), DL["main"]))
				for i in (4 if quality != "low" else 2): _drones.append([props.drone(obj, teal, Color(0.5, 0.52, 0.56)), Vector3(0, 1.8, 0), _rng.randf_range(1.4, 2.2), _rng.randf_range(0.3, 0.6) * (1 if i % 2 == 0 else -1), _rng.randf() * TAU, _rng.randf_range(-0.6, 0.8)])
				top = 3.4
			"event":
				sys.clouds(obj, Color(0.25, 0.75, 1.0), Color(0.55, 0.3, 1.0), 6 if quality != "low" else 3, 1.0, Vector3(0, 1.8, 0), 0.6)
				if not _without(Props.EVENT_BEACON): props.event_beacon(obj).position = Vector3(0, 1.8, 0)
				sys.glow(obj, cyan, 3.4, Vector3(0, 1.8, 0), 2.2, 0.8, 1.0)
				top = 3.2
		if desc["role"] == "hunter_guard":
			_add_hunter_guard(obj, n, p, desc["fac"])
	# a soft cool fill over built stops, so their plating reads on the side away from the Hollow Sun
	if needs_fill:
		var fl = OmniLight3D.new(); fl.light_color = Color(0.7, 0.78, 1.0); fl.light_energy = 3.4; fl.omni_range = 16.0; fl.omni_attenuation = 1.1
		fl.position = Vector3(3.0, 5.0, 4.5); fl.shadow_enabled = false; obj.add_child(fl)
		var ky = OmniLight3D.new(); ky.light_color = Color(1.0, 0.9, 0.78); ky.light_energy = 2.0; ky.omni_range = 15.0; ky.omni_attenuation = 1.0   # a key from the camera's side
		ky.position = Vector3(-2.0, 7.0, 8.0); ky.shadow_enabled = false; obj.add_child(ky)
		fl.light_energy *= float(sys.approach["local_fill"]); ky.light_energy *= float(sys.approach["local_fill"])
	# no ring, halo or hover glow under a stop (the Briefing build): the list and the map's words say what you can do there
	var big = RING_R * (1.55 if t == "boss" else 1.0)
	var plate: MeshInstance3D = sys.glow(obj, BACKPLATE, big * 5.0, Vector3(0, top * 0.45, 0) - CAM_DIR * 4.0, 1.4, BACKPLATE_GAIN)
	plate.name = "Backplate"
	var base_rival := _base_rival(C, n)
	var rival = null if base_rival == "" or desc["role"] == "hunter_fight" else base_rival
	d.merge({"obj": obj, "mats": mats, "top": top, "rival": rival, "base_rival": base_rival, "ring_r": big, "tier": -1, "sc": 1.0,
		"hunter": desc["certainty"] != "", "hunter_certain": desc["certainty"] == "certain"})
	# Refresh can replace a single stop. Keep its rotating parts with that stop.
	var spinners := []
	for part in [["body/spin", 0.08], ["moon", 0.22], ["spin", 0.3], ["spin2", 0.8]]:
		var spinner := obj.get_node_or_null(part[0]) as Node3D
		if spinner != null: spinners.append([spinner, part[1]])
	d["spinners"] = spinners
	d["waits"] = _missed.duplicate()
	_nodes[n["id"]] = d

func _ready_stop() -> String:   # a stop made without a model whose file is here now
	for id in _nodes:
		if not _nodes[id]["waits"].all(_late): return id
	return ""

func _replace_stop(id: String, n: Dictionary, desc: Dictionary) -> void:
	var old: Node3D = _nodes[id]["obj"]
	var stays := func(part): return is_instance_valid(part[0]) and not old.is_ancestor_of(part[0])
	_drones = _drones.filter(stays)
	if props != null: props.blinkers = props.blinkers.filter(stays)
	if old.get_parent() == root3: root3.remove_child(old)
	old.queue_free()
	_add_node(n, desc)

func _remake_stop(id: String) -> void:   # _refresh then gives it its tier, light and size
	if not _nodes.has(id) or root3 == null or _C() == null or _C().RUN == null: return
	var n := _live_node(id)
	if n.is_empty(): return
	_replace_stop(id, n, _stop_desc(n))
	_refresh()

func _torus(r0: float, r1: float) -> TorusMesh:
	var t = TorusMesh.new(); t.inner_radius = r0; t.outer_radius = r1; t.rings = 48; t.ring_segments = 8; return t
# The chart is tone mapped (ACES, then the contrast and saturation set in _ready), which washes a saturated colour toward
# white: lime drawn as lime comes out a pale yellow, and no longer matches the lime of the marker and the button. This
# finds the colour to draw so that the screen shows the colour asked for, as near as the tone map can reach, and never
# brighter than 1.0 in any channel (so a route cannot bloom). One search per colour, then cached.
static var _shown_cache := {}   # not GPU: colour values
static func _lin(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
static func _srgb(v: float) -> float:
	v = clampf(v, 0.0, 1.0)
	return v * 12.92 if v <= 0.0031308 else 1.055 * pow(v, 1.0 / 2.4) - 0.055
# Godot 4.7's AgX (tonemap.glsl tonemap_agx, environment_storage.cpp environment_get_tonemap_parameters), issue 4440.
static func _agx_params(e: Environment) -> Vector4:   # contrast, toe, slope, shoulder
	var k: float = e.tonemap_agx_contrast if e != null else 1.25
	var p := pow(0.18, k)
	var toe := (1.0 / 0.18 - 1.0) * p
	var slope := k * pow(0.18, k - 1.0) * toe / ((p + toe) * (p + toe))
	return Vector4(k, toe, slope, pow((e.tonemap_agx_white if e != null else 12.0) - 0.18, 2.0) / 0.82 * slope)
static func _agx_curve(x: float, a: Vector4) -> float:
	if x < 0.18:
		var t := pow(x, a.x)
		return t / (t + a.y)
	var s := a.z * (x - 0.18)
	return minf(1.0, 0.18 + s * (1.0 + (x - 0.18) / a.w) / (1.0 + s / 0.82))
static func _shown(lin: Vector3, exposure: float, agx: Vector4, contrast: float, sat: float) -> Vector3:   # linear in, what the screen shows (sRGB 0..1)
	var c = lin * exposure
	var v = Vector3(_agx_curve(0.544814746 * c.x + 0.373787398 * c.y + 0.081397855 * c.z, agx), _agx_curve(0.140416948 * c.x + 0.754137555 * c.y + 0.105445497 * c.z, agx), _agx_curve(0.08881042 * c.x + 0.178871756 * c.y + 0.732317824 * c.z, agx))
	var o = Vector3(1.964887412 * v.x - 0.855988496 * v.y - 0.108898916 * v.z, -0.299313365 * v.x + 1.326397965 * v.y - 0.0270846 * v.z, -0.164352743 * v.x - 0.238183969 * v.y + 1.402536712 * v.z)
	var sr = Vector3(_srgb(o.x), _srgb(o.y), _srgb(o.z))
	sr = (sr - Vector3.ONE * 0.5) * contrast + Vector3.ONE * 0.5
	var g = (sr.x + sr.y + sr.z) / 3.0
	sr = Vector3(g, g, g) + (sr - Vector3(g, g, g)) * sat
	return Vector3(clampf(sr.x, 0.0, 1.0), clampf(sr.y, 0.0, 1.0), clampf(sr.z, 0.0, 1.0))
func for_screen(want: Color) -> Color:
	var key = want.to_html(false)
	if _shown_cache.has(key): return Color(_shown_cache[key], want.a)
	var ex = env.tonemap_exposure if env != null else 1.0; var wh = _agx_params(env)
	var co = env.adjustment_contrast if env != null else 1.0; var sa = env.adjustment_saturation if env != null else 1.0
	var target = Vector3(want.r, want.g, want.b)
	var best = Vector3(_lin(want.r), _lin(want.g), _lin(want.b)); var bd = 1e9
	var lo = Vector3.ZERO; var hi = Vector3.ONE
	for stage in 3:   # a coarse grid, then twice finer round the best
		var n = 12; var at = best
		for i in n + 1:
			for j in n + 1:
				for l in n + 1:
					var x = Vector3(lerpf(lo.x, hi.x, float(i) / n), lerpf(lo.y, hi.y, float(j) / n), lerpf(lo.z, hi.z, float(l) / n))
					var d = _shown(x, ex, wh, co, sa).distance_squared_to(target)
					if d < bd: bd = d; at = x
		best = at
		var span = (hi - lo) / float(n)
		lo = Vector3(maxf(0.0, best.x - span.x), maxf(0.0, best.y - span.y), maxf(0.0, best.z - span.z))
		hi = Vector3(minf(1.0, best.x + span.x), minf(1.0, best.y + span.y), minf(1.0, best.z + span.z))
	var out = Color(_srgb(best.x), _srgb(best.y), _srgb(best.z))   # the shader reads the colour as sRGB (source_color)
	_shown_cache[key] = out
	return Color(out, want.a)
# A pale line: the route ink at a share of its strength as the eye reads it on the dark chart. The line blends in linear light,
# where an alpha of 0.2 shows as about half strength (the first PC capture did), so the alpha is found from the tone map.
static var _pale_cache := {}   # not GPU: alpha values
func pale(share: float) -> Color:
	var base = for_screen(Color(GS.LANE, 1.0))
	if _pale_cache.has(share): return Color(base, _pale_cache[share])
	var ex = env.tonemap_exposure if env != null else 1.0; var wh = _agx_params(env)
	var co = env.adjustment_contrast if env != null else 1.0; var sa = env.adjustment_saturation if env != null else 1.0
	var lin = Vector3(_lin(base.r), _lin(base.g), _lin(base.b))
	var zero = _shown(Vector3.ZERO, ex, wh, co, sa)   # what black shows as (the contrast setting moves it a little)
	var want = (GS.LANE.r + GS.LANE.g + GS.LANE.b) / 3.0 * share
	var lo = 0.0; var hi = 1.0
	for i in 24:
		var mid = (lo + hi) * 0.5; var o = _shown(lin * mid, ex, wh, co, sa) - zero
		if (o.x + o.y + o.z) / 3.0 < want: lo = mid
		else: hi = mid
	_pale_cache[share] = (lo + hi) * 0.5
	return Color(base, _pale_cache[share])
# A route: one flat line in the chart plane along the curve the fleet flies. Lime and solid to a next jump, thin and pale
# otherwise (_paint_lanes). No bloom, no halo, no flow, no hazard chevrons.
func _add_lane(a: String, b: String) -> void:
	var A = _nodes[a]["pos"]; var B = _nodes[b]["pos"]
	var curve: Curve3D = sys.lane_curve(A, B); var L := curve.get_baked_length()
	var trim_a = _nodes[a]["ring_r"] * 1.05; var trim_b = _nodes[b]["ring_r"] * 1.05
	var mat = sys.mat("LANE_FLAT", {"col": Color(GS.LANE, GS.PALE), "px": LANE_W})
	var mi = sys.mi(sys.route_ribbon(curve, 1.6, trim_a, trim_b), mat, Vector3(0, 0.12, 0)); mi.extra_cull_margin = L
	root3.add_child(mi)
	_lanes[a + ">" + b] = {"a": a, "b": b, "mi": mi, "mat": mat}
# the way in: before a sector's first jump the fleet waits off the chart's edge, and a lime line runs from it to each first stop
func _add_entry_lanes() -> void:
	var C = _C(); var from = _entry_pos()
	for n in C.RUN["map"]["cols"][0]:
		if not _nodes.has(n["id"]): continue
		var curve: Curve3D = sys.lane_curve(from, _nodes[n["id"]]["pos"]); var L := curve.get_baked_length()
		var mat = sys.mat("LANE_FLAT", {"col": Color(GS.MAP_EMBER, 1.0), "px": LANE_NEXT})
		var mi = sys.mi(sys.route_ribbon(curve, 1.6, 2.0, _nodes[n["id"]]["ring_r"] * 1.05), mat, Vector3(0, 0.12, 0)); mi.extra_cull_margin = L
		root3.add_child(mi)
		_lanes["@>" + str(n["id"])] = {"a": "@", "b": str(n["id"]), "mi": mi, "mat": mat}
# Enemy patrols: one round each rival raider stop, two of the sector's own fleet in the far half. False: the build was dropped.
func _add_patrols(gen := 0) -> bool:
	var C = _C(); var fac = C.RUN["map"]["fac"]
	for id in _nodes:
		var d = _nodes[id]
		var rfac := str(d.get("base_rival", ""))
		if rfac != "" and not C.jt(d["n"].get("done")):
			_patrol(rfac, d["pos"], 4.2, 0.35, str(id), d["rival"] != null)
			if not await _breath(gen): return false
	var far = []
	for id in _nodes:
		if float(_nodes[id]["n"]["col"]) >= 4 and _nodes[id]["n"]["type"] != "boss": far.append(_nodes[id]["pos"])
	for i in min(2, far.size()):
		_patrol(fac, far[_rng.randi() % far.size()] + Vector3(0, 0, _rng.randf_range(-4, 4)), _rng.randf_range(5.5, 7.5), _rng.randf_range(0.15, 0.25))
		if not await _breath(gen): return false
	return true
func _patrol(fac: String, c: Vector3, r: float, sp: float, stop_id := "", shown := true) -> void:
	var L = System.look(fac)
	var node = _hull(fac, "Frigate", 3.0)
	if node == null:
		var pm = PrismMesh.new(); pm.size = Vector3(0.5, 1.2, 0.2)
		node = Node3D.new(); var m = sys.mi(pm, _mat(L["main"], 1.0)); m.rotation_degrees = Vector3(0, 0, -90); node.add_child(m)
	# a patrol is scenery, not a stop: it sits in the dim light tier so it never reads as part of your fleet or as a place to go
	for v in node.find_children("*", "VisualInstance3D", true, false):
		if not (v is Light3D): v.layers = LAYER_AHEAD
		if v is Sprite3D: v.modulate = Color(v.modulate.r * 0.45, v.modulate.g * 0.45, v.modulate.b * 0.45, v.modulate.a)
	node.scale *= 0.8
	var lt = OmniLight3D.new(); lt.light_color = L["light"]; lt.light_energy = 0.3; lt.omni_range = 3.0; lt.light_cull_mask = LAYER_AHEAD; node.add_child(lt)
	if int(L["look"]) == 1: _sync_lights.append([lt, 0.3])
	node.visible = shown
	root3.add_child(node)
	_patrols.append([node, c + Vector3(0, 2.6, 0), r, sp, _rng.randf() * TAU, stop_id])
func _token_fleet() -> Array:   # the ships the marker shows: the flagship (null without one), then the two biggest others
	var C = _C(); var fs = C.flagshipOf()
	var esc = C.RUN["fleet"].filter(func(x): return fs == null or x["uid"] != fs["uid"])
	esc = C.ssort(esc, func(a, b): return float(C.or_(C.HULLS[b["tpl"]].get("cp"), 1)) - float(C.or_(C.HULLS[a["tpl"]].get("cp"), 1)))
	return [fs] + esc.slice(0, 2)
func _make_token() -> Node3D:   # your fleet at map scale: the flagship's real hull (A4's kit ship when it is in the build) and up to two escorts
	var C = _C(); var t = Node3D.new(); var L = System.look(C.RUN["fac"])
	_wake_samples.clear()
	_engine_mounts.clear()
	_token_ships.clear()
	_missed.clear()
	var fleet := _token_fleet(); var fs = fleet.pop_front()
	var h = null
	# Issue 3755: each ship draws its own faction's model (a captured Meridian hull in a Sunward fleet is a Meridian
	# hull); the run faction only drives the marker's glow and light below.
	if fs != null: h = _hull(C.factionOfTpl(fs["tpl"]), str(C.HULLS[fs["tpl"]].get("cls", "Cruiser")), TOKEN_FLAGSHIP_LEN)
	if h != null:
		t.add_child(h)
		_add_engine_mounts(h)
	else:
		var hull = PrismMesh.new(); hull.size = Vector3(1.4, 3.4, 0.5)
		var hm = sys.mi(hull, sys.std(Color(0.82, 0.74, 0.58), 0.4, 0.8, 0.3)); hm.rotation_degrees = Vector3(0, 0, -90); t.add_child(hm)
		_engine_mounts.append(Vector3(-1.7, 0, 0))
	var stern := Vector3.ZERO
	for mount in _engine_mounts: stern += mount
	stern /= max(1, _engine_mounts.size())
	for i in fleet.size():
		var e = _hull(C.factionOfTpl(fleet[i]["tpl"]), str(C.HULLS[fleet[i]["tpl"]].get("cls", "Frigate")), TOKEN_ESCORT_LEN)
		if e != null:
			e.position = Vector3(-3.8, -0.4, 3.0 if i == 0 else -3.0); t.add_child(e)
			_add_engine_mounts(e)
	_token_waits = _missed.duplicate()
	_token_glow = sys.glow(t, L["light"], 3.6, stern, 2.0, 0.6)
	_token_light = OmniLight3D.new()
	_token_light.light_color = L["light"]; _token_light.omni_range = 9.0; _token_light.position = stern
	t.add_child(_token_light)
	# Issue 4054 B5: a warm ivory rim and fill from above and ahead of the hulls (no shadows). The engine light is out
	# while the fleet sits at a stop, so without it the parked token went flat and dark against the map.
	_token_rim = OmniLight3D.new()
	_token_rim.name = "TokenRim"
	_token_rim.light_color = Color(0.96, 0.9, 0.8)
	_token_rim.omni_range = 9.0
	_token_rim.position = Vector3(2.2, 4.5, 2.6)
	_token_rim.shadow_enabled = false
	t.add_child(_token_rim)
	_set_token_drive(0.0)
	return t

# True when the marker was made without a ship whose file is here now. The fleet has not changed, so _token_sig cannot tell.
func _token_ready() -> bool:
	return token != null and not _flying and not _token_waits.all(_late)

func _remake_token(at: Transform3D) -> void:
	token.queue_free()
	token = _make_token(); root3.add_child(token); token.transform = at

func _add_engine_mounts(h: Node3D) -> void:
	# _hull wraps the ship view at map scale. Read its actual engine sprites
	# through both transforms, including the escort's formation offset.
	var sv = h.get_child(0)
	_token_ships.append(sv)
	for engine in sv.engines:
		_engine_mounts.append(h.transform * sv.transform * engine.position)

func _set_token_drive(burn: float) -> void:
	for ship in _token_ships:
		ship.set_fallback_drive(burn)
	# The shared nozzle sprites supply the pilot glow. The broad light is for flight.
	if _token_glow != null:
		_token_glow.visible = burn > 0.0
		_token_glow.material_override.set_shader_parameter("gain", 0.6 * burn)
	if _token_light != null:
		_token_light.light_energy = 2.4 * burn
	if _token_rim != null:
		_token_rim.light_energy = TOKEN_RIM_ENERGY * (1.0 - 0.5 * clampf(burn, 0.0, 1.0))   # the drive takes over in flight

func _engine_positions() -> Array:
	var positions: Array = []
	# The token and wake are siblings, so keep history in their parent's space.
	for mount in _engine_mounts: positions.append(token.transform * mount)
	return positions
func _token_home() -> Vector3:
	var C = _C(); var pos = C.RUN.get("pos")
	if pos != null and _nodes.has(pos): return _nodes[pos]["pos"] + TOKEN_OFF + Vector3(0, _nodes[pos]["top"], 0)
	return _entry_pos() + Vector3(0, 3.0, 0)   # just before the first jump, clear of the first stop

# ---------------- state ----------------
func _avail() -> Array:
	var C = _C()
	return C.page["data"]["avail"] if C.page["kind"] == "map" else []
func _find_reachable() -> void:
	_reachable.clear()
	var pending: Array = _C().availableNodes().duplicate()
	var next := {}
	for edge in _C().RUN["map"]["edges"]:
		if not next.has(edge[0]): next[edge[0]] = []
		next[edge[0]].append(edge[1])
	while not pending.is_empty():
		var id = pending.pop_back()
		if _reachable.has(id): continue
		_reachable[id] = true
		pending.append_array(next.get(id, []))
func _stop_changed(d: Dictionary, desc: Dictionary) -> bool:
	var prev: Dictionary = d.get("desc", {})
	if prev.get("type", "") != desc["type"] or prev.get("role", "") != desc["role"] \
			or prev.get("certainty", "") != desc["certainty"] or prev.get("fac", "") != desc["fac"] \
			or int(prev.get("danger", -1)) != int(desc["danger"]) or str(d.get("fac", "")) != str(desc["fac"]):
		return true
	if desc["type"] in ["battle", "elite", "boss"]:
		var fleet: Node = d["obj"].get_node_or_null("EnemyFleet")
		if fleet == null or not fleet.has_meta("danger_level") or int(fleet.get_meta("danger_level", -1)) != int(desc["danger"]):
			return true
	return false

func _refresh_patrols() -> void:
	for pt in _patrols:
		if pt.size() > 5 and str(pt[5]) != "" and is_instance_valid(pt[0]):
			var pid := str(pt[5])
			pt[0].visible = _nodes.has(pid) and _nodes[pid]["rival"] != null and not View._jt(_nodes[pid]["n"].get("done"))

func _refresh() -> void:
	var C = _C(); var av = _avail(); _card_key = ""
	_find_reachable()
	_danger.clear()
	_kb_order.clear()
	for id in _nodes.keys():
		var d: Dictionary = _nodes[id]
		var n: Dictionary = _live_node(str(id))
		var desc: Dictionary = _stop_desc(n)
		var done: bool = desc["done"]
		if _stop_changed(d, desc):
			_replace_stop(str(id), n, desc)
			d = _nodes[id]
		else:
			d["n"] = n
			d["desc"] = desc
		var current = C.RUN.get("pos") == id
		_set_tier(d, _tier_of(n, av))
		if not done: _danger[id] = intel.danger(n)
		d["hunter"] = desc["certainty"] != ""   # issue 1175: rest and event stops in column 4 too
		d["hunter_certain"] = desc["certainty"] == "certain"   # issue 4388: filled diamond only when guaranteed next or sole bottleneck
		if not done or current: _kb_order.append(id)
	_refresh_patrols()
	_kb_order.sort_custom(func(a, b):
		var na = _nodes[a]["n"]; var nb = _nodes[b]["n"]
		return float(na["col"]) < float(nb["col"]) if float(na["col"]) != float(nb["col"]) else float(na["y"]) < float(nb["y"]))
	if _hot != "":
		_look = intel.lookahead(_hot)
		_routes = _look.get("routes", []) if not av.has(_hot) else []
	_paint_lanes()
	var fsig = _fleet_sig()
	if token != null and fsig != _token_sig and not _flying:   # the fleet changed (a hull bought, sold or lost): redraw the token
		_token_sig = fsig; _remake_token(Transform3D(Basis.IDENTITY, token.position))
	elif _token_ready(): _remake_token(token.transform)
	if not _flying and token != null: token.position = _token_home()
	# Tier changes write the base gain. Restore steady lighting before the first visible frame.
	if props != null and _reduce_flashing(): props.update_blinkers(_t, true)
	overlay.queue_redraw()
var _kb_order: Array = []     # the stops the arrow keys walk, by column then height
# your stop and the next jumps keep full models; stops further on are smaller and darker; behind you or cut off, dimmer still
func _tier_of(n: Dictionary, av: Array) -> int:
	var id = n["id"]
	if _C().RUN.get("pos") == id or av.has(id): return 0
	return 1 if not _C().jt(n.get("done")) and _reachable.has(id) else 2
# One stop's tier: its render layer (which copy of the sun's light reaches it), its own lights, glows and lit windows, and the
# size it eases to (_process). The parts are gathered once per stop.
func _set_tier(d: Dictionary, tier: int) -> void:
	if int(d.get("tier", -1)) == tier: return
	var first = int(d.get("tier", -1)) < 0
	d["tier"] = tier
	if not d.has("parts"): d["parts"] = _parts(d["obj"])
	var f: float = TIER_LIGHT[tier]; var layer = [1, LAYER_AHEAD, LAYER_BEHIND][tier]
	var P = d["parts"]
	# A model that changes its render layer while it is in the scene leaves the engine's light pairing out of step (it
	# logged "indexing did not unpair geometries from light" when the sector was torn down). So the stop steps out of the
	# scene, takes its new layer, and steps back in.
	var obj: Node3D = d["obj"]; var par = obj.get_parent() if int(d.get("layer", 1)) != layer else null
	if par != null: par.remove_child(obj)
	d["layer"] = layer
	for v in P["vis"]:
		if is_instance_valid(v): v.layers = layer
	if par != null: par.add_child(obj)
	for l in P["lights"]:
		if is_instance_valid(l[0]):
			l[0].light_energy = l[1] * f
			l[0].light_cull_mask = layer
	for g in P["gains"]:
		g[0].set_shader_parameter(g[1], g[2] * f); g[0].set_meta("dimk", f)
	for sp in P["sprites"]:
		if is_instance_valid(sp[0]): sp[0].modulate = Color(sp[1].r * f, sp[1].g * f, sp[1].b * f, sp[1].a)
	for m in P["std"]:
		m[0].emission_energy_multiplier = m[1] * f
		if m[0].has_meta("growth_gain"): m[0].set_meta("growth_gain", m[1] * f)
	if first:   # the map opens with every stop already at its size
		d["sc"] = TIER_SCALE[tier]; d["obj"].scale = Vector3.ONE * float(d["sc"])
func _parts(root: Node) -> Dictionary:
	var out = {"vis": [], "lights": [], "gains": [], "sprites": [], "std": [], "aabb": AABB()}
	var stack = [root]; var seen = {}; var own = {}; var inv = root.global_transform.affine_inverse() if root.is_inside_tree() else Transform3D.IDENTITY
	while not stack.is_empty():
		var nd = stack.pop_back()
		for ch in nd.get_children(): stack.append(ch)
		if nd.has_meta("yard_emissions"):
			# Batched bay pieces have no individual MeshInstance3D pick boxes.
			# Keep the original frame and merge the actual docked hull as usual.
			var frame := Props.gantry_bounds(nd.transform, SHIPYARD_LEN)
			out["aabb"] = frame if out["aabb"].size == Vector3.ZERO else out["aabb"].merge(frame)
			for emission in nd.get_meta("yard_emissions"):
				out["std"].append([emission, emission.emission_energy_multiplier])
		if nd is Light3D: out["lights"].append([nd, nd.light_energy]); continue
		if nd is Sprite3D: out["sprites"].append([nd, nd.modulate])
		if nd is VisualInstance3D: out["vis"].append(nd)
		var m = nd.material_override if nd is GeometryInstance3D else null
		# the model's own bounds, in the stop's space: solid meshes only (no glow, cloud or orbit sheets, no scattered rocks)
		if nd is MeshInstance3D and nd.mesh != null and root.is_inside_tree() and not (m is ShaderMaterial and m.shader != null and m.shader.code.contains("blend_add")):
			var bb: AABB = inv * nd.global_transform * nd.get_aabb()
			if bb.size.length() < 16.0: out["aabb"] = bb if out["aabb"].size == Vector3.ZERO else out["aabb"].merge(bb)
		for mt in ([m] if m != null else _surface_mats(nd, own)):
			if seen.has(mt) or DEAD.is_dead_material(mt): continue   # a wreck has no light of its own to dim
			seen[mt] = true
			if mt is ShaderMaterial and mt.has_meta("map_mat") and mt.shader != null:   # the map's own shaders: their brightness is "gain", "light", "ember" or "rim_strength"
				for u in mt.shader.get_shader_uniform_list():
					if not (str(u["name"]) in ["gain", "light", "ember", "rim_strength"]): continue
					var b = mt.get_shader_parameter(u["name"])
					if b == null: b = RenderingServer.shader_get_parameter_default(mt.shader.get_rid(), u["name"])
					if b is float or b is int: out["gains"].append([mt, str(u["name"]), float(b)])
			elif mt is StandardMaterial3D and mt.emission_enabled: out["std"].append([mt, float(mt.get_meta(MAP_BASE, mt.emission_energy_multiplier))])
	return out
const MAP_OWN := &"map_own"            # a ship material this map copied for itself, so it may dim it
const MAP_BASE := &"map_emission_base" # that copy's full glow, so gathering it again after a dim never dims it twice
# The materials a model wears surface by surface (issue 4136: ships have no material_override, so their windows and engines
# never dimmed with their stop). A ship's paint can be shared with every other ship in that hull, battle ships too, so a
# glowing surface gets one copy for this stop first. `own` maps each source to its copy.
func _surface_mats(nd: Node, own: Dictionary) -> Array:
	var out := []
	var mi := nd as MeshInstance3D
	if mi == null or mi.mesh == null: return out
	for s in mi.mesh.get_surface_count():
		var mt: Material = mi.get_active_material(s)
		if mt is StandardMaterial3D and mt.emission_enabled and not DEAD.is_dead_material(mt):
			if not mt.has_meta(MAP_OWN):
				if not own.has(mt):
					own[mt] = Props.Podium.Look.hull_copy(mt)
					own[mt].set_meta(MAP_OWN, true)
				mt = own[mt]
				mi.set_surface_override_material(s, mt)
			if not mt.has_meta(MAP_BASE): mt.set_meta(MAP_BASE, mt.emission_energy_multiplier)
		if mt != null: out.append(mt)
	return out
var _token_sig := ""
func _fleet_sig() -> String: return str(_C().RUN["fleet"].map(func(x): return str(x["uid"]) + str(x["tpl"]))) + str(_C().RUN.get("flagUid"))
func _route_lanes() -> Dictionary:   # the lanes of the safest way on through the stop you point at (they read a little brighter)
	var out = {}
	if _routes.is_empty(): return out
	var r = _routes[0]
	var p = [_C().RUN.get("pos")] + r["path"] if _C().RUN.get("pos") != null else r["path"]
	for i in range(p.size() - 1): out[str(p[i]) + ">" + str(p[i + 1])] = true
	return out
# The routes: lime and solid to a next jump (the one line you can fly now), one thin pale line for every other route, fainter
# when it is cut off. Routes behind the fleet are hidden. Two channels, colour and width (ui_spec.md 5.2). No blue routes.
func _paint_lanes() -> void:
	var C = _C()
	if C == null or C.RUN == null: return
	var R = C.RUN; var av = _avail(); var lit = _route_lanes(); var kk = float(ui.k) if ui != null and ui.get("k") != null else 1.0
	# issue 4012: a next jump pointed at (on the map or its row) lights its own lane wider, its ways on brighter, and mutes
	# the branches only its sibling jumps reach: what choosing it leaves behind
	var hot_next: bool = _hot != "" and av.has(_hot) and not _look.is_empty()
	var look_lanes: Dictionary = _look.get("lanes", {}) if hot_next else {}
	var keep: Dictionary = _look.get("keep", {}) if hot_next else {}
	var current_col = int(_nodes[R["pos"]]["n"]["col"]) if R.get("pos") != null and _nodes.has(R["pos"]) else -1
	for k in _lanes:
		var L = _lanes[k]
		if L["a"] == "@":
			if L.has("mi"): L["mi"].visible = R.get("pos") == null and av.has(L["b"])
			L["mat"].set_shader_parameter("col", for_screen(Color(GS.MAP_EMBER, 1.0))); L["mat"].set_shader_parameter("px", LANE_NEXT * kk)
			continue
		var A = _nodes[L["a"]]["n"]; var Bn = _nodes[L["b"]]["n"]
		var behind = int(A["col"]) < current_col
		if L.has("mi"): L["mi"].visible = not behind
		var trav = C.jt(A.get("done")) and (C.jt(Bn.get("done")) or R.get("pos") == L["b"])
		var nxt = R.get("pos") == L["a"] and av.has(L["b"])
		var ahead = _reachable.has(L["a"]) and _reachable.has(L["b"])
		var past = not trav and not nxt and not ahead
		var col = pale(LANE_AHEAD); var w = LANE_W   # issue 4030 R3: crisp, readable lanes ahead (GS.PALE was 0.25 at 0.6 px)
		if trav or past: col = pale(GS.PALE_CUT)
		elif lit.has(k): col = pale(LANE_LIT)
		if hot_next and not trav and not past:
			if look_lanes.has(k): col = pale(LANE_LOOK)
			elif not keep.has(L["a"]): col = pale(GS.PALE_CUT)
		if nxt: col = for_screen(Color(GS.MAP_EMBER, 1.0)); w = LANE_NEXT
		if nxt and hot_next and L["b"] == _hot: w = LANE_HOT
		if _flying and k == str(R.get("pos")) + ">" + _flight_id: col = for_screen(Color(GS.MAP_EMBER, 1.0)); w = LANE_NEXT
		L["mat"].set_shader_parameter("col", col); L["mat"].set_shader_parameter("px", w * kk)

func _prefetch_fleet_scenes(C) -> void:
	_ask_workers(_fleet_files(C))


func _fleet_files(C) -> Array[String]:   # a late file stays with the reaper: asking again would take its read back
	var paths: Array[String] = []
	if C == null or not (C.RUN is Dictionary) or not (C.RUN.get("fleet") is Array):
		return paths
	if not ResourceLoader.exists(SHIP_VIEW):
		return paths
	var SV = load(SHIP_VIEW)
	var seen := {}
	for s in C.RUN["fleet"]:
		if not (s is Dictionary):
			continue
		var tpl := str(s.get("tpl", ""))
		var hull: Dictionary = C.HULLS.get(tpl, {}) if C.HULLS is Dictionary else {}
		var cls := str(hull.get("cls", s.get("cls", "Frigate")))
		var fac := str(C.factionOfTpl(tpl)) if not tpl.is_empty() else str(C.RUN.get("fac", "sunward"))
		var unit := {"fac": fac, "cls": cls, "tpl": tpl}
		var p: String = SV.hull_path(unit)
		if not p.is_empty() and not seen.has(p) and not SV.is_prefetch_pending(p) and not _failed(p):
			seen[p] = true
			paths.append(p)
	return paths


func _retire_fleet_prefetches() -> void:
	if _prefetched_fleet_scenes.is_empty():
		return
	var targets := _prefetched_fleet_scenes.duplicate()
	_prefetched_fleet_scenes.clear()
	if ResourceLoader.has_cached(SHIP_VIEW):
		load(SHIP_VIEW).retire_prefetched_scenes(targets)


func _arrive(new_sector: bool) -> void:   # the camera starts leaning on where the fleet is and settles back over the chart
	var C = _C()
	if C == null or C.RUN == null: return
	_prefetch_fleet_scenes(C)
	_arrive_t = 0.0
	_uz_t = 1.0; _pan_t = Vector3.ZERO
	if _reduce_motion():
		_settle_arrival()
		return
	if new_sector:
		_fit(_free_rect())
		_cam_focus = _fit_target.lerp(sys.sun_pos, float(sys.approach["arrival_lean"]))
		_cam_zoom = sys.approach["arrival_zoom"]
	var tw := _new_arrival_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(self, "_cam_zoom", 1.0, float(sys.approach["arrival_seconds"]) if new_sector else 1.1)
	tw.parallel().tween_property(self, "_cam_focus", Vector3.ZERO, float(sys.approach["arrival_seconds"]) if new_sector else 1.1)


func _settle_arrival() -> void:
	_cancel_arrival_tween()
	_cam_zoom = 1.0
	_cam_focus = Vector3.ZERO


func _new_arrival_tween() -> Tween:
	_cancel_arrival_tween()
	_arrival_tween = create_tween()
	# Godot can report a finished tween as valid until the tree processes it again.
	_arrival_tween.finished.connect(_arrival_finished, CONNECT_ONE_SHOT)
	return _arrival_tween


func _arrival_finished() -> void:
	_arrival_tween = null


func _cancel_arrival_tween() -> void:
	if _arrival_tween != null:
		_arrival_tween.kill()
		_arrival_tween = null

# issue 1437 (Astra W1): the host hides its whole UI for a battle, which leaves this Control's own `visible` true, so
# the map kept flying, drifting, blinking and patrolling behind combat. Its SubViewport already stops drawing then.
func map_live() -> bool:
	return is_visible_in_tree() and _C() != null and _C().RUN != null and root3 != null and not _building

func _process(delta: float) -> void:
	var live := map_live()
	# the arrival camera move is a tween, which runs on its own: hold it while the map is hidden and go on from there
	if _arrival_tween != null and _arrival_tween.is_valid():
		if live and not _arrival_tween.is_running(): _arrival_tween.play()
		elif not live and _arrival_tween.is_running(): _arrival_tween.pause()
	if live: _live_frame(delta)


func _live_frame(delta: float) -> void:   # everything the map animates, only while it shows
	var rm := _reduce_motion()
	if rm and _arrival_tween != null: _settle_arrival()
	if rm:
		_wake_samples.clear()
	else:
		_t += delta
		_sun_t += delta
		_sync_map_shader_time()
	# the frame is fitted again when the fleet leaves the sector's edge (the waiting fleet no longer has to be in it)
	var fr = _free_rect(); var fk0 = str(size) + "|" + _sig + "|" + str(fr.position.round()) + str(fr.size.round()); var fk = fk0 + "|" + str(_C().RUN.get("pos") == null)
	if fk != _fit_key:
		var snap = not _fit_key.begins_with(fk0)   # a new sector or window: no easing
		_fit_key = fk; _fit(fr); _sync_sheet_veil()
		if snap or _fit_dist_now <= 0.0: _fit_target_now = _fit_target; _fit_dist_now = _fit_dist
	var fe = 1.0 if rm else 1.0 - exp(-delta * 2.5)
	_fit_target_now = _fit_target_now.lerp(_fit_target, fe); _fit_dist_now = lerpf(_fit_dist_now, _fit_dist, fe)
	_pan_keyboard(delta)
	if _flying:
		if rm: _finish_flight()
		else: _advance_flight(delta)
	# the player's zoom and pan ease in; the arrival and jump moves layer on top
	var ke = 1.0 if rm else 1.0 - exp(-delta * 7.0)
	_uz = lerp(_uz, _uz_t, ke); _pan = _pan.lerp(_pan_t, ke)
	var dist = _fit_dist_now * _cam_zoom * _uz
	var drift := Vector3.ZERO if rm else Vector3(sin(_t * 0.05), sin(_t * 0.037) * 0.4, cos(_t * 0.043) * 0.7)
	var base_t = _fit_target_now + _pan
	var target = base_t.lerp(_cam_focus, clamp((1.0 - _cam_zoom) / 0.4, 0.0, 1.0)) if _cam_focus != Vector3.ZERO else base_t
	var parallax := Vector3.ZERO if rm else Vector3(_pointer_offset.x * 1.4, -_pointer_offset.y * 0.9, 0)
	cam.position = target + CAM_DIR * dist + drift * _cam_zoom * _uz + parallax * _uz
	cam.look_at(target, Vector3.UP)
	if _debris != null and not rm: _debris.rotate_y(delta * 0.012)
	if _jump_gate_inner != null and is_instance_valid(_jump_gate_inner) and not rm:
		_jump_gate_inner.rotate_object_local(Vector3.FORWARD, delta * 0.07)
	for dr in _drones:   # repair drones working round the hull
		var a = dr[4] + _t * dr[3]
		dr[0].position = dr[1] + Vector3(cos(a) * dr[2], dr[5] + sin(_t * 1.3 + dr[4]) * 0.15, sin(a) * dr[2] * 0.7)
		dr[0].rotation.y = -a + (PI if dr[3] < 0 else 0.0)
	if props != null:
		props.update_blinkers(_t, _reduce_flashing())
	var sync_k = 0.7 if _reduce_flashing() else 0.7 + 0.5 * sin(_t * 2.4)
	for sl in _sync_lights:
		if is_instance_valid(sl[0]): sl[0].light_energy = sl[1] * sync_k
	for id in _nodes:
		var o = _nodes[id]["obj"]
		for sp in _nodes[id]["spinners"]:
			if not rm: sp[0].rotate_y(delta * sp[1])
		var ts: float = TIER_SCALE[clampi(int(_nodes[id]["tier"]), 0, 2)]   # a stop eases to its tier's size when you jump
		if absf(float(_nodes[id]["sc"]) - ts) > 0.001:
			_nodes[id]["sc"] = ts if rm else lerpf(float(_nodes[id]["sc"]), ts, 1.0 - exp(-delta * 6.0))
			o.scale = Vector3.ONE * float(_nodes[id]["sc"])
	for pt in _patrols:
		var a = pt[4] + _t * pt[3]
		var p = pt[1] + Vector3(cos(a) * pt[2], sin(_t * 0.7 + pt[4]) * 0.3, sin(a) * pt[2] * 0.6)
		var nxt = pt[1] + Vector3(cos(a + 0.05) * pt[2], 0, sin(a + 0.05) * pt[2] * 0.6)
		pt[0].position = p
		if p.distance_to(nxt) > 0.001: pt[0].look_at(nxt, Vector3.UP); pt[0].rotate_object_local(Vector3.UP, PI * 0.5)
	var ready := _ready_stop()   # one a frame: a stop can take 50 ms
	if ready != "": _remake_stop(ready)
	elif _token_ready(): _remake_token(token.transform)
	if token != null and not _flying: token.position.y = _token_home().y + sin(_t * 1.4) * 0.2
	_update_wake()
	overlay.visible = not backdrop
	if backdrop:
		_hide_card(); return
	overlay.queue_redraw()
	_update_card()

# ---------------- labels, intel chips, route totals and the hover card ----------------
func _screen(p: Vector3) -> Vector2: return cam.unproject_position(p)

# Issue 4299 (B3): every route the map shows right now, as lines on the screen. near keeps only the ones that could reach it.
const LANE_STEPS := 12
func lane_lines(near := Rect2()) -> Array:
	var out: Array = []
	for key in _lanes:
		var L: Dictionary = _lanes[key]
		if not L.has("mi") or not L["mi"].visible: continue
		var pts: PackedVector3Array = L.get("line", PackedVector3Array())
		if pts.is_empty():   # a route never moves, so its curve is walked once
			var curve: Curve3D = sys.lane_curve(_entry_pos() if L["a"] == "@" else _nodes[L["a"]]["pos"], _nodes[L["b"]]["pos"])
			var length := curve.get_baked_length()
			for j in LANE_STEPS + 1: pts.append(curve.sample_baked(length * float(j) / LANE_STEPS))
			L["line"] = pts
		if near.has_area():
			var reach := Rect2(_screen(pts[0]), Vector2.ZERO).expand(_screen(pts[LANE_STEPS / 2])).expand(_screen(pts[LANE_STEPS]))
			if not reach.grow(40.0 * float(ui.k)).intersects(near): continue
		if cam.is_position_behind(pts[0]) or cam.is_position_behind(pts[LANE_STEPS]): continue
		var line := PackedVector2Array()
		for p in pts: line.append(_screen(p))
		out.append(line)
	return out

# Whether a line on the screen passes through a box: it does when one of its pieces ends inside, or cuts a diagonal.
static func crosses(line: PackedVector2Array, r: Rect2) -> bool:
	for i in line.size() - 1:
		var a := line[i]; var b := line[i + 1]
		if maxf(a.x, b.x) < r.position.x or minf(a.x, b.x) > r.end.x or maxf(a.y, b.y) < r.position.y or minf(a.y, b.y) > r.end.y: continue
		if r.has_point(a) or r.has_point(b): return true
		if Geometry2D.segment_intersects_segment(a, b, r.position, r.end) != null: return true
		if Geometry2D.segment_intersects_segment(a, b, Vector2(r.end.x, r.position.y), Vector2(r.position.x, r.end.y)) != null: return true
	return false

# Where a next jump's name goes. The nearest spot that is clear of the sun, the page's own controls, every model, icon and
# word, and every route on show; a name never stands nearer to another stop than to its own. Spots further out cost a
# little more, so a crowded stop gets a leader line rather than words over a route.
var _caption_slot := {}      # id -> the spot it held last frame: the camera's slow drift must not make a name hop
func _caption_at(id: String, box: Vector2, taken: Array, sun_rect: Rect2, left: float, s: float) -> Vector2:
	var body: Rect2 = _body_hits[id]; var c := body.get_center(); var cy := c.y - box.y * 0.5
	var g := 8.0 * s
	# beside the model first (as the mockup sets a name beside its marker), then under it, over it, and the four corners
	var cands: Array[Vector2] = [Vector2(body.end.x + g, cy), Vector2(body.position.x - g - box.x, cy),
		Vector2(c.x - box.x * 0.5, body.end.y + 6.0 * s), Vector2(c.x - box.x * 0.5, body.position.y - 6.0 * s - box.y),
		Vector2(body.end.x + 4.0 * s, body.end.y + 2.0 * s), Vector2(body.position.x - 4.0 * s - box.x, body.end.y + 2.0 * s),
		Vector2(body.end.x + 4.0 * s, body.position.y - 2.0 * s - box.y), Vector2(body.position.x - 4.0 * s - box.x, body.position.y - 2.0 * s - box.y)]
	# Full-size fleets can fill all eight nearby spots. Search farther before covering an icon, a route or another model.
	for dy in [-64.0, 64.0, -128.0, 128.0, -192.0, 192.0]:
		cands.append(Vector2(body.end.x + g, cy + dy * s))
		cands.append(Vector2(body.position.x - g - box.x, cy + dy * s))
	for dy in [-40.0, 40.0, -96.0, 96.0]:   # further out still, on both sides
		cands.append(Vector2(body.end.x + 72.0 * s, cy + dy * s))
		cands.append(Vector2(body.position.x - 72.0 * s - box.x, cy + dy * s))
	for dy in [44.0, 92.0]:
		cands.append(Vector2(c.x - box.x * 0.5, body.end.y + dy * s))
		cands.append(Vector2(c.x - box.x * 0.5, body.position.y - dy * s - box.y))
	var near := body.grow_individual(box.x + 80.0 * s, 230.0 * s, box.x + 80.0 * s, 230.0 * s)
	var lines := lane_lines(near)
	var boxes := taken.filter(func(t): return near.intersects(t))
	var others: Array[Vector2] = []
	for o in _body_hits:
		if o != id and near.grow(120.0 * s).has_point(_body_hits[o].get_center()): others.append(_body_hits[o].get_center())
	var corners := mark_corners(s)
	var held := int(_caption_slot.get(id, -1))
	var at := cands[0]; var best := INF; var pick := 0
	for ci in cands.size():
		var r := Rect2(cands[ci], box); var cost := float(ci) - (6.0 if ci == held else 0.0)
		if cost >= best: continue
		if r.intersects(sun_rect): cost += 1000000.0
		if r.position.x < left or r.end.x > size.x - 8.0 * s or r.position.y < 8.0 * s or r.end.y > size.y - 8.0 * s: cost += 100000.0
		for t in boxes:
			if r.intersects(t): cost += 2000.0   # another model, or words already placed
		var open := r.grow(4.0 * s)
		for line in lines:
			if crosses(line, open): cost += 600.0
		if corners.any(func(q): return r.intersects(q)): cost += 300.0   # a bracket's arm; a clear route still matters more
		var own := _gap(r, c)
		if others.any(func(o): return _gap(r, o) < own): cost += 250.0   # its leader line can still tell them apart, so a clear route matters more
		if cost < best: best = cost; at = cands[ci]; pick = ci
	_caption_slot[id] = pick
	# A zoomed view can leave every nearby candidate on the disc. Place the caption in clear map space instead.
	if Rect2(at, box).intersects(sun_rect):
		at.x = maxf(left, sun_rect.position.x - box.x - 12.0 * s)
		if Rect2(at, box).intersects(sun_rect): at.y = sun_rect.end.y + 12.0 * s
	return at

# Issue 4311: where the words at your fleet go. Under the brackets round your stop, or under the sun if that is in the way;
# with no clear room there (the foot of the window, the page's controls), over the brackets or beside them, and then the
# nearest clear spot round them. They never cover a bracket, a stop's icon, the sun or a control, and never leave the window.
const HERE_GAP := 6.0            # design px between the brackets and the words
const HERE_RINGS := [0.0, 28.0, 64.0, 112.0, 176.0, 260.0, 370.0, 500.0]   # design px further out, nearest first
var here_caption_rect := Rect2() # the box the name took last frame (empty while flying, before the first jump, or with your fleet out of sight)
var _here_slot := 0              # the spot it held last frame: the camera's slow drift must not make it hop
func _here_caption_at(natural: Vector2, box: Vector2, id: String, hulls: Rect2, sun_rect: Rect2, left: float, s: float) -> Vector2:
	var gap := HERE_GAP * s
	var page := Rect2(left, 8.0 * s, size.x - 8.0 * s - left, size.y - 16.0 * s)
	if page.size.x < box.x or page.size.y < box.y: return Vector2.INF   # no room on the map at all (it has no size before its first layout)
	if not _here_in_sight(left, s): return Vector2.INF
	var held: Rect2 = place_marks.get("here", Rect2(natural, Vector2(box.x, 0.0)))
	var x := clampf(natural.x, left, maxf(left, page.end.x - box.x))
	var under := maxf(natural.y, held.end.y + gap) if place_marks.has("here") else natural.y
	var past_sun := maxf(under, sun_rect.end.y + gap) if Rect2(Vector2(x, under), box).intersects(sun_rect) else under
	var cands: Array[Vector2] = [Vector2(x, under), Vector2(x, past_sun), Vector2(x, held.position.y - gap - box.y),
		Vector2(held.end.x + gap, held.get_center().y - box.y * 0.5), Vector2(held.position.x - gap - box.x, held.get_center().y - box.y * 0.5)]
	var fixed: Array = [sun_rect, hulls] + mark_corners(s)
	if place_marks.has("here"): fixed.append(held)
	for c in chrome:
		if is_instance_valid(c) and c.is_visible_in_tree(): fixed.append((c as Control).get_global_rect())
	for other in _icon_hits:
		if other != id: fixed.append(_icon_hits[other])
	var models: Array = []
	for other in _body_hits:
		if other != id: models.append(_body_hits[other])
	var at := _here_clear(cands, 0, box, page, fixed + models, s)
	if at.is_finite(): return at
	var near := cands.size()
	var inner := page.position; var outer := (page.end - box).max(inner)   # every spot further out is slid inside the window
	for ring: float in HERE_RINGS:
		var o := held.grow(gap + ring * s)
		var mid := o.get_center() - box * 0.5
		for y in [o.end.y, o.position.y - box.y]:
			for x2 in [mid.x, held.position.x, held.end.x - box.x, o.position.x - box.x, o.end.x]: cands.append(Vector2(x2, y).clamp(inner, outer))
		for x2 in [o.end.x, o.position.x - box.x]:
			for y in [mid.y, held.position.y, held.end.y - box.y]: cands.append(Vector2(x2, y).clamp(inner, outer))
	at = _here_clear(cands.slice(0, near + 48), near, box, page, fixed + models, s)   # the three nearest rings, 16 spots each
	# Words may stand on another stop's model before they go further off, but never on its icon.
	if not at.is_finite(): at = _here_clear(cands, 0, box, page, fixed, s)
	return at   # still none: no words this frame, rather than words over something

# The first spot from a list that keeps off every box, or INF. The spot held last frame needs no room to spare.
func _here_clear(cands: Array[Vector2], first: int, box: Vector2, page: Rect2, avoid: Array, s: float) -> Vector2:
	for ci in range(first, cands.size()):
		var r := Rect2(cands[ci], box)
		if not page.encloses(r): continue
		var room := r if ci == _here_slot else r.grow(2.0 * s)
		if avoid.any(func(t): return room.intersects(t)): continue
		_here_slot = ci
		return cands[ci]
	return Vector2.INF

# Issue 4311: the words at your fleet show while the ivory brackets or a hull of the fleet can be seen in the map's room.
func _here_in_sight(left: float, s: float) -> bool:
	var room := Rect2(left, 0.0, maxf(0.0, size.x - left), size.y)
	return _here_marks_seen(room, s) or _fleet_seen(room)

# Brackets are drawn only for a stop that starts right of the briefing column.
static func _marks_drawn(held: Rect2, left: float) -> bool:
	return held.has_area() and held.position.x >= left

# Whether any of the eight strokes of the ivory brackets is painted in the map's room.
func _here_marks_seen(room: Rect2, s: float) -> bool:
	var held: Rect2 = place_marks.get("here", Rect2())
	if not _marks_drawn(held, room.position.x): return false
	var arm := minf(Frames.T3.BRACKET_ARM * s, minf(held.size.x, held.size.y) * 0.4)
	var half := Frames.T3.wave_stroke(s) * 0.5
	for corner: Vector2 in [held.position, Vector2(held.end.x, held.position.y), held.end, Vector2(held.position.x, held.end.y)]:
		var tip := corner + (held.get_center() - corner).sign() * arm
		for end: Vector2 in [Vector2(tip.x, corner.y), Vector2(corner.x, tip.y)]:
			if Rect2(corner, Vector2.ZERO).expand(end).grow(half).intersects(room): return true
	return false

# Whether a hull of the fleet's marker reaches into the map's room. Its hidden rings, glows and engine sprites do not count.
func _fleet_seen(room: Rect2) -> bool:
	if token == null: return false
	var solid := false
	for hull: MeshInstance3D in token.find_children("*", "MeshInstance3D", true, false):
		if hull.mesh == null or not hull.is_visible_in_tree(): continue
		solid = true
		var bounds := hull.get_aabb()
		var lo := Vector2(INF, INF); var hi := Vector2(-INF, -INF)
		for i in 8:
			var corner := hull.global_transform * bounds.get_endpoint(i)
			if cam.is_position_behind(corner): continue
			var spot := _screen(corner); lo = lo.min(spot); hi = hi.max(spot)
		if lo.x <= hi.x and Rect2(lo, hi - lo).intersects(room): return true
	return not solid and not cam.is_position_behind(token.position) and room.has_point(_screen(token.position))

# The four arms of each bracket drawn this frame, as boxes.
func mark_corners(s: float) -> Array:
	var out := []
	for held: Rect2 in place_marks.values():
		var arm := Vector2.ONE * minf(Frames.T3.BRACKET_ARM * s, minf(held.size.x, held.size.y) * 0.4)
		for q in [held.position, Vector2(held.end.x - arm.x, held.position.y), held.end - arm, Vector2(held.position.x, held.end.y - arm.y)]:
			out.append(Rect2(q, arm).grow(3.0 * s))
	return out

# How far a point is from a box (0 inside it).
static func _gap(r: Rect2, p: Vector2) -> float:
	return p.distance_to(p.clamp(r.position, r.end))

func _text_width(font: Font, px: int, text: String) -> float:
	var key := [font, px, text]
	if not _text_widths.has(key):
		_text_widths[key] = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	return _text_widths[key]

# ---------------- framing: every node, its scene and its labels inside the part of the screen the map really has ----------------
var _fit_key := ""
var _fit_target := Vector3(0, 0, 0.5)
var _fit_dist := 100.0
var _fit_target_now := Vector3(0, 0, 0.5)   # the frame in use, eased toward the fitted one
var _fit_dist_now := -1.0
func _free_rect() -> Rect2:   # right of the briefing column, clear of the text buttons (top right) and the purse (bottom right)
	var L = float(ui.px(COL_W + 96.0)); var Rr = size.x - float(ui.px(72)); var T = float(ui.px(104)); var Bt = size.y - float(ui.px(128))
	return Rect2(L, T, max(100.0, Rr - L), max(100.0, Bt - T))
func _ground(sp: Vector2) -> Vector3:
	var o = cam.project_ray_origin(sp); var d = cam.project_ray_normal(sp)
	return o + d * (-o.y / d.y) if abs(d.y) > 0.0001 else o
func _fit(fr: Rect2) -> void:
	if _nodes.is_empty(): return
	var pts = []
	for id in _nodes:   # the node's scene and its labels: a little wider than the ring, up to the region name, down to the chips
		var p = _nodes[id]["pos"]
		for d in [Vector3(-5.0, 0, 0), Vector3(5.0, 0, 0), Vector3(0, _nodes[id]["top"] + 2.6, -1.0), Vector3(0, 0, 5.0)]: pts.append(p + d)
	if bool(sys.approach["fit_sun"]):
		var sr = SUN_R * float(sys.approach["sun_scale"])
		for d in [Vector3(-sr * 3.0, 0, 0), Vector3(sr * 3.0, 0, 0), Vector3(0, sr * 1.9, sr * 2.3), Vector3(0, 0, sr * 3.9)]: pts.append(sys.sun_pos + d)
	if _C().RUN.get("pos") == null:   # the fleet waiting before the first jump, its escorts and its words
		for d in [Vector3(-8.0, 0, 0), Vector3(6.0, 0, 0), Vector3(0, 0, 9.0), Vector3(0, 4.0, 0)]: pts.append(_token_home() + d)
	var lo = Vector3(INF, 0, INF); var hi = Vector3(-INF, 0, -INF)
	for id in _nodes:
		var p = _nodes[id]["pos"]; lo = Vector3(min(lo.x, p.x), 0, min(lo.z, p.z)); hi = Vector3(max(hi.x, p.x), 0, max(hi.z, p.z))
	var tgt = (lo + hi) * 0.5; var dist = 100.0
	for it in 10:
		cam.position = tgt + CAM_DIR * dist; cam.look_at(tgt, Vector3.UP)
		var a = Vector2(INF, INF); var b = Vector2(-INF, -INF)
		for q in pts:
			var sp = cam.unproject_position(q); a = Vector2(min(a.x, sp.x), min(a.y, sp.y)); b = Vector2(max(b.x, sp.x), max(b.y, sp.y))
		var k = max((b.x - a.x) / fr.size.x, (b.y - a.y) / fr.size.y)
		var off = _ground((a + b) * 0.5) - _ground(fr.get_center())
		tgt += Vector3(off.x, 0, off.z); dist *= clamp(lerp(1.0, k, 0.8), 0.6, 1.6)
	_fit_target = tgt; _fit_dist = dist
	cam.position = tgt + CAM_DIR * dist; cam.look_at(tgt, Vector3.UP)
	_sync_mini_shadow_distance()

# Called once per sector build from the initial framing camera; live motion never dirties the sky radiance cubemap.
func _sync_sky_direction() -> void:
	if sys != null and is_instance_valid(cam) and env != null:
		sys.sky_direction(cam, env)
# The words on the map (the Briefing build). Plain text with a dark halo, no strip or tag behind it (GS.halo_text; the
# campaign map exception to ui_style.md 3). Current and next stops keep their captions. Every other stop has a type glyph;
# a Hunter meeting adds its red diamond above it. The tip card shows on hover or keyboard focus (_update_card).
func _draw_overlay() -> void:
	_caption_hits.clear()
	_icon_hits.clear()
	_body_hits.clear()
	_hunter_marks.clear()
	hunter_certain_marks.clear()
	hunter_possible_marks.clear()
	hunter_ghost_marks.clear()
	warn_marks.clear()
	_exit_gate_marker_drawn = false
	_exit_gate_marker_pos = Vector2.ZERO
	var C = _C()
	if C == null or C.RUN == null or root3 == null or _building or cam.position.length_squared() < 1.0: return
	var av = _avail(); var s: float = ui.k; var pos = C.RUN.get("pos")
	var left = float(ui.px(COL_W)) + 8.0 * s
	_words.clear()
	var taken: Array = []   # icons, star, models and captions all share the same exclusion list
	var sun_rect := _sun_rect()
	taken.append(sun_rect); _words.append(sun_rect)
	caption_leads.clear()
	for c in chrome:   # the page's own controls over the chart (campaign_ui.gd _map)
		if is_instance_valid(c) and c.is_visible_in_tree():
			taken.append((c as Control).get_global_rect()); _words.append(taken.back())
	for id in _nodes:   # type glyphs over each model; the Hunter stays above its glyph
		var d = _nodes[id]
		if cam.is_position_behind(d["pos"]): continue
		var tp = _screen(d["pos"] + Vector3(0, (float(d["top"]) + 0.6) * float(d["sc"]), 0))
		tp.y -= (GS.STOP_ICON_PX * 0.5 + GS.STOP_ICON_GAP) * s
		var faded = int(d["tier"]) == 2
		var icon_scale = s * (GS.STOP_ICON_FADED if faded else 1.0)
		var is_exit_gate: bool = int(C.RUN.get("sector", 1)) < 3 and str(d["n"]["type"]) == "boss" and str(id) == _exit_gate_boss_id
		if tp.x > left:
			if id != pos:
				if is_exit_gate:
					var g_op: float = GS.STOP_ICON_FADED if faded else 1.0
					var r_outer: float = 13.5 * float(icon_scale)
					var r_inner: float = 10.6 * float(icon_scale)
					var halo_c := Color(GS.HALO, 0.92 * g_op)
					var ember_c := Color(GS.MAP_EMBER, 0.95 * g_op)
					for seg_i in 4:
						var a0 := deg_to_rad(float(seg_i) * 90.0 + 14.0)
						var a1 := deg_to_rad(float(seg_i) * 90.0 + 76.0)
						overlay.draw_arc(tp, r_outer, a0, a1, 14, halo_c, maxf(3.0, 4.2 * float(icon_scale)), false)
						overlay.draw_arc(tp, r_outer, a0, a1, 14, ember_c, maxf(1.5, 1.8 * float(icon_scale)), false)
					overlay.draw_arc(tp, r_inner, 0.0, TAU, 32, Color(GS.MAP_EMBER, 0.48 * g_op), maxf(1.0, 1.1 * float(icon_scale)), false)
					for deg in [45.0, 135.0, 225.0, 315.0]:
						var dir2 := Vector2(cos(deg_to_rad(float(deg))), sin(deg_to_rad(float(deg))))
						overlay.draw_line(tp + dir2 * (r_inner + 0.8 * float(icon_scale)), tp + dir2 * (r_outer + 3.2 * float(icon_scale)), halo_c, maxf(3.0, 4.0 * float(icon_scale)), false)
						overlay.draw_line(tp + dir2 * (r_inner + 0.8 * float(icon_scale)), tp + dir2 * (r_outer + 3.2 * float(icon_scale)), ember_c, maxf(1.5, 1.8 * float(icon_scale)), false)
					_exit_gate_marker_pos = tp
					_exit_gate_marker_drawn = true
				GS.stop_icon(overlay, tp, str(d["n"]["type"]), icon_scale, GS.STOP_ICON_FADED if faded else 1.0)
				var icon_half: float = (15.5 if is_exit_gate else 12.0) * float(icon_scale)
				var icon_box = Rect2(tp - Vector2.ONE * icon_half, Vector2.ONE * icon_half * 2.0)
				taken.append(icon_box); _words.append(icon_box)
				_icon_hits[id] = icon_box
			var ghost: bool = not d["hunter"] and _ghost_ids().has(id)
			if ghost:   # issue 4012: where the look-ahead projects his meeting on the way pointed at (hollow: not yet certain)
				# Issue 4054 B5: about 1.5 times the old 6 px, over a crisp dark outline (Frames.hunter_diamond).
				Frames.hunter_diamond(overlay, tp + Vector2(0, -20.0 * s), GHOST_DIAMOND_R * s, false, s)
				hunter_ghost_marks[id] = tp + Vector2(0, -20.0 * s)
				# The larger mark keeps captions and other words off it (from arm B).
				var ghost_half := (GHOST_DIAMOND_R + 2.0) * s
				taken.append(Rect2(tp + Vector2(0, -20.0 * s) - Vector2.ONE * ghost_half, Vector2.ONE * ghost_half * 2.0))
			if d["hunter"]:
				var hpos: Vector2 = tp + Vector2(0, -20.0 * s)
				var certain := bool(d.get("hunter_certain", false))
				if certain:
					GS.diamond(overlay, hpos, 5.0 * s, GS.HUNTER)
					hunter_certain_marks[id] = hpos
				else:
					Frames.hunter_diamond(overlay, hpos, GHOST_DIAMOND_R * s, false, s)
					hunter_possible_marks[id] = hpos
				_hunter_marks[id] = hpos
				var h_half := 9.0 * s if certain else (GHOST_DIAMOND_R + 2.0) * s
				if not _icon_hits.has(id) or not _icon_hits[id].has_point(hpos):   # the diamond itself opens his card too
					var dbox = Rect2(hpos - Vector2.ONE * h_half, Vector2.ONE * h_half * 2.0)
					_icon_hits[id] = _icon_hits[id].merge(dbox) if _icon_hits.has(id) else dbox
					taken.append(_icon_hits[id])   # his diamond too, or a name could stand on it and take its hover
	for id in _nodes:   # larger enemy groups also keep captions off models farther on
		if cam.is_position_behind(_nodes[id]["pos"]): continue
		_body_hits[id] = _body_rect(id, s)
		taken.append(_body_hits[id])
	# Issue 4299: two standing marks, drawn under the words. Ivory brackets hold the stop you are at; ember ones hold the
	# jump that is picked, the same ember as its lane and the Jump button. Issue 4311: they come before every caption, so
	# the words at your fleet are placed clear of them.
	place_marks.clear()
	if not _flying:
		if pos != null and _body_hits.has(pos): place_marks["here"] = _stop_frame(pos, s).grow(6.0 * s)
		if av.has(str(ui.picked)) and _body_hits.has(str(ui.picked)): place_marks["picked"] = _stop_frame(str(ui.picked), s).grow(6.0 * s)
		for mark in place_marks:
			var held: Rect2 = place_marks[mark]
			if _marks_drawn(held, left): Frames.T3.draw_brackets(overlay, held, GS.TEXT if mark == "here" else GS.MAP_EMBER, s)
	# where your fleet is
	here_caption_rect = Rect2()
	var f18: Font = GS.sheet_medium(); var f14: Font = GS.sheet_body()
	if not _flying:
		var here = Vector2.ZERO; var nm = ""
		if pos != null and _nodes.has(pos): here = _screen(_nodes[pos]["pos"]); nm = View.here_name(C)
		elif pos == null and token != null: here = _screen(Vector3(token.position.x, 0.0, token.position.z))
		if here != Vector2.ZERO:
			var y = here.y + 44.0 * s
			var hulls := Rect2(here, Vector2.ZERO)
			if token != null:   # under the fleet's hulls: the flagship and the two escorts off its quarters
				hulls = Rect2(_screen(token.position), Vector2.ZERO)
				for off in [Vector3.ZERO, Vector3(-3.8, -0.4, 3.0), Vector3(-3.8, -0.4, -3.0)]:
					var at_hull := _screen(token.position + off)
					y = max(y, at_hull.y + 34.0 * s); hulls = hulls.expand(at_hull)
				hulls = hulls.grow_individual(24.0 * s, 10.0 * s, 24.0 * s, 10.0 * s)
				here.x = lerp(here.x, _screen(token.position).x, 0.5)
				taken.append(Rect2(_screen(token.position) - Vector2(60.0, 40.0) * s, Vector2(120.0, 80.0) * s))
			# The stop's name alone: the ships and the ivory brackets already say it is yours (issue 4320). Before the first
			# jump there is no stop, so there is nothing to write.
			if nm != "":
				var w := _text_width(f18, int(21 * s), nm)
				var rise := f18.get_ascent(int(21 * s))   # box top to the baseline
				var box := Vector2(w, rise + f18.get_descent(int(21 * s)))
				var at := _here_caption_at(Vector2(here.x - w * 0.5, y - rise), box, str(pos), hulls, sun_rect, left, s)
				if at.is_finite():
					here_caption_rect = Rect2(at, box)
					GS.halo_text(overlay, f18, Vector2(at.x, at.y + rise), nm, int(21 * s), GS.TEXT, s)
					taken.append(here_caption_rect); _words.append(here_caption_rect)
	# the next jumps: marker and name as one caption, beside the model unless something is in the way
	var f20: Font = GS.sheet_medium(); var fs = int(21 * s); var m = 34.0 * s; var gp = 14.0 * s
	for i in av.size():
		var id = av[i]
		if not _nodes.has(id) or cam.is_position_behind(_nodes[id]["pos"]): continue
		var base = _screen(_nodes[id]["pos"])
		if base.x < left: continue   # panned under the briefing column: its row still names it
		var nm = View.stop_name(C, _nodes[id]["n"])
		var tw = _text_width(f20, fs, nm)
		var cw = m + gp + tw
		var at := _caption_at(id, Vector2(cw, m), taken, sun_rect, left, s)
		taken.append(Rect2(at, Vector2(cw, m))); _words.append(taken.back())
		var stop_box: Rect2 = _body_hits[id]
		var start: Vector2 = stop_box.get_center().clamp(taken.back().position, taken.back().end)
		if _gap(stop_box, start) > 20.0 * s:   # it stands off its stop: a thin line ties them together
			var end := start.clamp(stop_box.position, stop_box.end)
			GS.leader(overlay, start, end, s)
			caption_leads[id] = PackedVector2Array([start, end])
		_caption_hits[id] = taken.back()
		var num = int(ui.route_num(id)) if ui.has_method("route_num") else i + 1   # the same number as its row
		Frames.marker(overlay, at + Vector2(m, m) * 0.5, s, str(num if num > 0 else i + 1), ui.font_num_b, id == str(ui.picked))
		GS.halo_text(overlay, f20, Vector2(at.x + m + gp, at.y + m * 0.5 + (f20.get_ascent(fs) - f20.get_descent(fs)) * 0.5), nm, fs, GS.TEXT, s)
		if id == _hot and bool(_look.get("warn_repair", false)) and not _flying:   # issue 4012: a hurt fleet, no repair on any way on
			var wc := Vector2(at.x + cw + Frames.T3.MARK_SIZE * s * 0.5 + 6.0 * s, at.y + m * 0.5)
			Frames.T3.draw_warn(overlay, wc, s)
			warn_marks[id] = wc
	if _flying:
		var t2 = "Space or click to skip"; var fr = _free_rect()
		var w3 = _text_width(f14, int(17 * s), t2)
		GS.halo_text(overlay, f14, Vector2(fr.get_center().x - w3 * 0.5, fr.end.y + 40.0 * s), t2, int(17 * s), GS.TEXT2, s)
	if not _flying and not _controls_covered() and _body_hits.has(_hot):
		var body: Rect2 = _body_hits[_hot]
		var color := GS.TEXT if _hot_by_key else GS.MAP_EMBER
		if body.position.x >= left and (has_focus() if _hot_by_key else av.has(_hot)):
			overlay.draw_rect(hover_frame(_hot, s).grow(3.0 * s), color, false, max(2.0, 2.0 * s))

# Issue 3809 (D2 hunter), issue 4781: his stops open the same card as every other stop. hunter_callout_rect is that card's box
# while it shows one of them, and empty otherwise.
var _hunter_marks := {}
var hunter_certain_marks := {}
var hunter_possible_marks := {}
var hunter_callout_rect := Rect2()

# Issue 4054 A5: the hover and focus frame takes in the stop's model, its type icon and any Hunter diamond above it, so
# the orange box never slices the marker. hover_frame_rect keeps the last frame drawn for the headless check.
const GHOST_DIAMOND_R := 9.0
var hover_frame_rect := Rect2()
var place_marks := {}        # "here" and "picked" -> the box their brackets stood round last frame (issue 4299)
var caption_leads := {}      # id -> the leader line its name drew last frame, if any
var chrome: Array = []       # the page's controls over the chart, which the map's words keep off (campaign_ui.gd _map)
func hover_frame(id: String, s: float) -> Rect2:
	hover_frame_rect = _stop_frame(id, s)
	return hover_frame_rect
func _stop_frame(id: String, s: float) -> Rect2:
	var r: Rect2 = _body_hits.get(id, Rect2())
	if _icon_hits.has(id): r = r.merge(_icon_hits[id])
	for marks in [_hunter_marks, hunter_ghost_marks]:
		if marks.has(id):
			var half := (GHOST_DIAMOND_R + 3.0) * s
			r = r.merge(Rect2(marks[id] - Vector2(half, half), Vector2(half, half) * 2.0))
	return r
func _sun_rect() -> Rect2:
	var r = sys.sun_core_radius(SUN_R) * float(sys.approach["disc_outer"])
	var centre = _screen(sys.sun_pos)
	var rx = absf(_screen(sys.sun_pos + Vector3(r, 0, 0)).x - centre.x)
	var ry = absf(_screen(sys.sun_pos + Vector3(0, 0, r)).y - centre.y)
	return Rect2(centre - Vector2(rx, ry), Vector2(rx, ry) * 2.0).grow(ui.px(12))
# the screen box a stop's model takes, near enough for words to keep off it and for the focus ring to frame it
func _body_rect(id: String, s: float) -> Rect2:
	var d = _nodes[id]; var sc = float(d["sc"])
	var bb: AABB = d["parts"]["aabb"] if d.has("parts") else AABB()
	if bb.size != Vector3.ZERO and is_instance_valid(d["obj"]):   # the model's real bounds, projected
		var xf: Transform3D = d["obj"].global_transform; var lo = Vector2(INF, INF); var hi = Vector2(-INF, -INF)
		for i in 8:
			var q = _screen(xf * bb.get_endpoint(i)); lo = Vector2(min(lo.x, q.x), min(lo.y, q.y)); hi = Vector2(max(hi.x, q.x), max(hi.y, q.y))
		return Rect2(lo, hi - lo).grow(2.0 * s)
	var c = _screen(d["pos"] + Vector3(0, float(d["top"]) * 0.45 * sc, 0))
	var rx = max(26.0 * s, _screen(d["pos"]).distance_to(_screen(d["pos"] + cam.global_transform.basis.x * float(d["ring_r"]) * 1.1 * sc)))
	var top = _screen(d["pos"] + Vector3(0, float(d["top"]) * sc, 0)); var bot = _screen(d["pos"])
	var y0 = min(top.y, c.y - rx * 0.6); var y1 = max(bot.y + 10.0 * s, c.y + rx * 0.6)
	return Rect2(c.x - rx, y0, rx * 2.0, y1 - y0)
func _node_at(sp: Vector2) -> String:
	if sp.x < _sheet_edge(): return ""
	# Captions are painted over icons and models. Prefer the last-painted label when labels overlap.
	for spots in [_caption_hits, _icon_hits]:
		var ids: Array = spots.keys()
		ids.reverse()
		for id in ids:
			if spots[id].has_point(sp): return id
	var body := ""
	var body_distance := INF
	for id in _body_hits:
		if not _body_hits[id].has_point(sp): continue
		var distance := sp.distance_squared_to(_body_hits[id].get_center())
		if distance < body_distance:
			body = id
			body_distance = distance
	if body != "": return body
	var best = ""; var bd = 1e9
	for id in _nodes:
		var d = _nodes[id]
		if cam.is_position_behind(d["pos"]): continue
		var sc = float(d["sc"])
		var c = _screen(d["pos"] + Vector3(0, d["top"] * 0.4 * sc, 0))
		var r = max(30.0 * ui.k, _screen(d["pos"]).distance_to(_screen(d["pos"] + cam.global_transform.basis.x * d["ring_r"] * 1.15 * sc)))
		var dd = sp.distance_to(c)
		if dd < r and dd < bd:
			bd = dd; best = id
	return best
var _card_key := ""
var _card_layout_dirty := true
var _hot_by_key := false
var _key_suppress_hover := false
var _last_mouse_pos := Vector2.INF
var _key_mouse_pos := Vector2.INF
var _words: Array = []        # where the map's words were drawn last frame: the tip card keeps off them when it can
var _caption_hits := {}
var _icon_hits := {}
var _body_hits := {}
# The one box on the map (stop_card.gd). It opens for an unpicked stop on hover, for a distant stop when the arrow keys reach it, and
# for any stop where the Hunter waits. A route row that is pointed at has a card of its own, so then this one stays away.
func _update_card() -> void:
	var C = _C()
	if _hot == "" or _flying or not _nodes.has(_hot) or _controls_covered() or C.RUN.get("pos") == _hot:
		_hide_card(); return
	var his := bool(_nodes[_hot].get("hunter", false))
	if _avail().has(_hot) and (_hot_by_row or not his and (_hot_by_key or _hot == str(ui.picked))):
		_hide_card(); return
	var nd: Dictionary = _nodes[_hot]
	var d_role := ""
	var d_fac := ""
	if nd.has("desc"):
		var d_desc: Dictionary = nd["desc"]
		d_role = str(d_desc["role"])
		d_fac = str(d_desc["fac"])
	var ratio: Variant = _danger[_hot].get("ratio", 0) if _danger.has(_hot) else 0
	var ck = _hot + "|" + str(_routes.size()) + "|" + str(ratio) + "|" + d_role + "|" + d_fac + "|" + str(ui.k)
	if ck != _card_key:   # the words only change with the stop, its routes or its danger
		_card_key = ck; _fill_card(_live_node(_hot))
		_card_layout_dirty = true
	card.visible = true
	if _card_layout_dirty:
		card.reset_size()
		_card_layout_dirty = false
	# beside the stop: right and below it first (as the mockup's), else where it covers the least of the map's words, or slid to the edge of the
	# legend or the buttons. Those are drawn over it, so they count for the most, and where no spot is left it covers its own stop.
	var base = _screen(_nodes[_hot]["pos"]); var cs = card.size; var dy = float(ui.px(20)); var gap = float(ui.px(8)); var best = INF
	var bars = chrome.filter(func(bar): return is_instance_valid(bar) and bar.is_visible_in_tree()).map(func(bar): return bar.get_global_rect())
	var low = Vector2(ui.px(COL_W + 8.0), gap); var high = low.max(size - cs - Vector2.ONE * gap)
	var ys = [base.y + dy, base.y - dy - cs.y]
	for bar in bars: ys.append_array([bar.end.y + gap, bar.position.y - gap - cs.y])
	for x in [base.x + ui.px(24), base.x - ui.px(24) - cs.x]:
		for y in ys:
			var r = Rect2(Vector2(x, y).clamp(low, high).round(), cs); var cost = 1e5 if r.has_point(base) else 0.0
			for bar in bars: cost += 50.0 * r.intersection(bar).get_area()
			if cost >= best: continue
			for w in _words: cost += r.intersection(w).get_area()
			if cost < best: best = cost; card.position = r.position
	hunter_callout_rect = Rect2(card.position, cs) if his else Rect2()
func _hide_card() -> void:
	card.visible = false; hunter_callout_rect = Rect2()
func _fill_card(n: Dictionary) -> void:
	var id := str(n["id"])
	card.add_theme_stylebox_override("panel", GS.tip(ui.k))
	StopCard.fill(card_box, ui, n, {"danger": _danger.get(id, {}), "ships": _card_ships(n), "next": _avail().has(id),
		"cut_off": not _reachable.has(id), "routes": _routes, "no_repair": NO_REPAIR if intel != null and intel.fleet_condition()["hurt"] else ""})
# The ships _add_node put at this stop: the same seeded group (or confirmed Hunter Cruiser guard), so card and map agree.
func _card_ships(n: Dictionary) -> Array:
	var id := str(n.get("id", ""))
	var lv := int(_danger[id].get("level", 1)) if _danger.has(id) else -1
	var desc := _stop_desc(n, lv)
	if desc["done"]: return []
	if desc["role"] in ["fight", "hunter_fight"]:
		return System.fight_group(n, int(_C().RUN["sector"]), int(desc["danger"])).map(func(member):
			return {"code": _code_for(desc["fac"], _member_class(desc["fac"], member)), "length": member["length"]})
	if desc["role"] == "hunter_guard":
		var code := _code_for(desc["fac"], "Cruiser")
		return [] if code == "" else [{"code": code, "length": GUARD_LEN}]
	return []

# ---------------- input: hover previews a stop, click picks a route, double-click or Enter and Space fly it ----------------
func _set_hot(h: String) -> void:
	if h == "": _hot_by_row = false
	if h == _hot: return
	_hot = h
	var next = h != "" and _avail().has(h)
	# issue 4012: the look-ahead (pure, RULEBOOK 9.9) for any stop pointed at; the tip card keeps its routes for stops further on
	_look = intel.lookahead(h) if (h != "" and intel != null) else {}
	_routes = _look.get("routes", []) if not next else []
	_paint_lanes()
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if next else Control.CURSOR_ARROW
	if is_instance_valid(ui) and ui.has_method("map_hot_changed"): ui.map_hot_changed(h)   # the matching route row lights

func _is_stationary_route_hover(id: String) -> bool:
	if not _key_mouse_pos.is_finite(): return false
	var vp_now := get_viewport()
	if vp_now == null: return false
	var hovered := vp_now.gui_get_hovered_control()
	if not hovered is BaseButton: return false
	var rows: Variant = ui.get("_rows") if ui != null else null
	if rows is Array and not (rows as Array).is_empty():
		for row: Variant in (rows as Array):
			if row is Dictionary and str((row as Dictionary).get("id", "")) == id:
				var btn: Variant = (row as Dictionary).get("btn")
				if not (btn is Control) or not (hovered == btn or (btn as Control).is_ancestor_of(hovered)):
					return false
				var c := btn as Control
				return c.get_global_rect().has_point(c.get_canvas_transform().affine_inverse() * _key_mouse_pos)
		return false
	return hovered.get_global_rect().has_point(hovered.get_canvas_transform().affine_inverse() * _key_mouse_pos)

# Issue 4012: a route row on the rail is pointed at or focused: its stop, lane and ways on light on the map, as if the
# pointer rested on the stop (no tip card: the row's own hover explains it). "" lets go, only of a row's own preview.
func preview_route(id: String) -> void:
	if _flying or backdrop or loading or intel == null: return
	if id == "":
		if _hot_by_row: _set_hot("")
		return
	if _hot_by_key and _key_suppress_hover and has_focus() and _is_stationary_route_hover(id):
		if ui != null:
			var row_tips: Variant = ui.get("_row_tips")
			if is_instance_valid(row_tips): row_tips.dismiss()
			if ui.has_method("map_hot_changed"): ui.map_hot_changed(_hot)
		return
	if not _nodes.has(id): return
	_hot_by_key = false
	_key_suppress_hover = false
	_key_mouse_pos = Vector2.INF
	_set_hot(id)
	_hot_by_row = true

# the stops where the hollow diamond goes: the projected meeting on each way shown for the next jump pointed at
func _ghost_ids() -> Dictionary:
	var out := {}
	if _look.is_empty() or _flying: return out
	for r in _look.get("routes", []):
		var nid := str(r.get("hunter", {}).get("hunter_node_id", ""))
		if nid != "": out[nid] = true
	return out

func clear_keyboard_preview() -> void:
	_key_suppress_hover = false
	_key_mouse_pos = Vector2.INF
	if not _hot_by_key: return
	_hot_by_key = false
	_set_hot("")

func _sheet_edge() -> float:
	return float(ui.px(COL_W))

func _controls_covered() -> bool:
	var C = _C()
	return C == null or C.modal_d != null or ui.get("_overlay") not in [null, ""] or ModalFocus.covered(self)

const ZOOM_MIN := 0.38
const ZOOM_MAX := 1.2
func _pan_keyboard(delta: float) -> void:
	if not is_visible_in_tree() or loading or _flying or backdrop or _controls_covered(): return
	# Arrow keys still choose routes. WASD pans even while a side-panel button has focus.
	var p := CamRig.keyboard_pan(get_viewport(), false)
	if p != Vector2.ZERO: pan_by(Vector3(p.x, 0, -p.y) * delta * 45.0 * _uz_t)
func zoom_by(f: float, at: Vector2 = Vector2(-1, -1)) -> void:   # f < 1 zooms in; toward the point under the cursor
	var nz = clamp(_uz_t * f, ZOOM_MIN, ZOOM_MAX)
	if at.x >= 0.0 and nz != _uz_t:
		var g = _ground(at); var c = _fit_target + _pan_t
		_pan_t += Vector3(g.x - c.x, 0, g.z - c.z) * (1.0 - nz / _uz_t)
	_uz_t = nz; _clamp_pan()
func pan_by(v: Vector3) -> void:
	_pan_t += Vector3(v.x, 0, v.z); _clamp_pan()
func reset_view() -> void:
	_uz_t = 1.0; _pan_t = Vector3.ZERO
func _clamp_pan() -> void:
	var lim = (_outer_radius() + 6.0) * (1.25 - _uz_t * 0.6)
	if _pan_t.length() > lim: _pan_t = _pan_t.normalized() * lim
	if _uz_t >= 0.999: _pan_t = _pan_t.limit_length(_outer_radius() * 0.5)
func _focus_blocks_keys() -> bool:
	var vp_now := get_viewport()
	if vp_now == null: return false
	var focus_owner := vp_now.gui_get_focus_owner()
	return focus_owner is LineEdit or focus_owner is TextEdit or focus_owner is CodeEdit

func _handle_map_key(e: InputEventKey) -> bool:
	if not e.pressed or e.ctrl_pressed or e.alt_pressed or e.meta_pressed or _focus_blocks_keys():
		return false
	var code := int(e.keycode) if e.keycode != KEY_NONE else int(e.physical_keycode)
	match code:
		KEY_HOME:
			reset_view()
			return true
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
			zoom_by(0.88)
			return true
		KEY_MINUS, KEY_KP_SUBTRACT:
			zoom_by(1.0 / 0.88)
			return true
		KEY_RIGHT, KEY_DOWN, KEY_LEFT, KEY_UP:
			if _kb_order.is_empty(): return false
			var cur := _kb_order.find(_hot) if _hot != "" else -1
			if cur < 0:
				var picked_val: Variant = ui.get("picked") if ui != null else null
				var p0: String = str(picked_val) if picked_val != null else ""
				cur = _kb_order.find(p0)
				_kb = maxi(0, cur)
			else:
				_kb = (cur + (1 if code in [KEY_RIGHT, KEY_DOWN] else -1) + _kb_order.size()) % _kb_order.size()
			var target: String = str(_kb_order[_kb])
			if not _key_suppress_hover:
				if _last_mouse_pos.is_finite():
					_key_mouse_pos = _last_mouse_pos
				else:
					var vp_k := get_viewport()
					_key_mouse_pos = vp_k.get_mouse_position() if vp_k != null else Vector2.INF
			_hot_by_key = true; _hot_by_row = false; _key_suppress_hover = true
			if is_visible_in_tree() and not has_focus(): grab_focus()
			if ui != null:
				var row_tips: Variant = ui.get("_row_tips")
				if is_instance_valid(row_tips): row_tips.dismiss()   # a route row's open card goes: only one box may show
			_set_hot(target)
			if _avail().has(target) and ui != null and ui.has_method("pick_route"): ui.pick_route(target)
			return true
	return false

func _gui_input(e: InputEvent) -> void:
	if loading or _flying or backdrop or _controls_covered(): return
	if e is InputEventMouse and e.position.x < _sheet_edge():
		_drag = false
		if not _hot_by_key: _set_hot("")
		return
	if e is InputEventMouseMotion:
		_pointer_offset = (e.position / size.max(Vector2.ONE) - Vector2(0.5, 0.5)).clamp(Vector2(-0.5, -0.5), Vector2(0.5, 0.5))
		if _drag:
			var a = _ground(_drag_at); var b = _ground(e.position); _drag_at = e.position
			pan_by(a - b); accept_event(); return
		_hot_by_key = false; _hot_by_row = false; _key_suppress_hover = false; _key_mouse_pos = Vector2.INF; _set_hot(_node_at(e.position))
	elif e is InputEventMouseButton:
		if e.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			_drag = e.pressed; _drag_at = e.position; accept_event()
		elif e.pressed and e.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(0.88, e.position); accept_event()
		elif e.pressed and e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(1.0 / 0.88, e.position); accept_event()
		elif e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			var id = _node_at(e.position)
			if id != "" and _avail().has(id):
				accept_event()
				_hot_by_key = false
				_key_suppress_hover = false
				_key_mouse_pos = Vector2.INF
				_set_hot(id)
				Kit.play("ui_confirm" if e.double_click else "ui_click")
				if ui.has_method("pick_route"): ui.pick_route(id)
				if e.double_click: fly_to(id)
			elif id == "" and e.double_click: reset_view()
	elif e is InputEventKey and e.pressed:
		if _handle_map_key(e as InputEventKey):
			accept_event(); return
		if e.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			accept_event()
			if _hot_by_key and _hot != "" and not _avail().has(_hot): return
			if not e.echo: ui._confirm_map_jump()
func _input(e: InputEvent) -> void:
	if e is InputEventMouse:
		_last_mouse_pos = (e as InputEventMouse).position
	if e is InputEventMouseMotion or (e is InputEventMouseButton and (e as InputEventMouseButton).pressed):
		_key_suppress_hover = false
		_key_mouse_pos = Vector2.INF
	if e is InputEventMouseButton and not (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		_drag = false
	if not is_visible_in_tree() or _controls_covered(): return
	if _flying:
		# Consume the skip before a side-panel button can start another action.
		var click := e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT
		var key := e is InputEventKey and (e as InputEventKey).pressed and not (e as InputEventKey).echo and (e as InputEventKey).keycode in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]
		if click or key:
			get_viewport().set_input_as_handled()
			_finish_flight()
		return
	if not loading and not backdrop and e is InputEventKey and _handle_map_key(e as InputEventKey):
		get_viewport().set_input_as_handled()

func fly_to(id: String) -> void:
	if loading and not _flying and not backdrop:
		_queued_jump = true; _queued_id = id; _queued_map = _C().RUN["map"]
		var lbl = ui.get("_jump_lbl") if ui != null else null
		if lbl is Label and is_instance_valid(lbl): lbl.text = "JUMPING WHEN READY"
		return
	if _flying or loading or backdrop or token == null or not _avail().has(id) or not _nodes.has(id) or _C().modal_d != null: return
	_cancel_arrival_tween()
	_flying = true; _hide_card(); _drag = false
	Kit.play("ui_map_fleet_jump")
	_flight_id = id; _flight_time = 0.0; _flight_rotation = token.quaternion
	var a = token.position; var b = _nodes[id]["pos"] + TOKEN_OFF + Vector3(0, _nodes[id]["top"], 0)
	var from = a - TOKEN_OFF; from.y = 0.0
	_flight_curve = sys.lane_curve(from, _nodes[id]["pos"])
	_flight_heights = Vector2(a.y - TOKEN_OFF.y, b.y - TOKEN_OFF.y)
	_wake_samples.clear(); _set_hot(""); _paint_lanes()
	_uz_t = 1.0; _pan_t = Vector3.ZERO
	grab_focus()

# Runs the campaign UI's _jump only when the pick is still the stop the queued Jump confirmed and that stop is still offered,
# so a pick changed by any path (pick_route, or a map redraw that auto-picks the first route) never flies. _jump then passes
# all its guards (modal, overlay). A dropped jump puts the Jump label back.
func _run_queued_jump() -> void:
	if loading or not _queued_jump: return
	var want := _queued_id
	_queued_jump = false; _queued_id = ""
	var still := ui != null and want != "" and str(ui.get("picked")) == want and _avail().has(want) and is_same(_C().RUN["map"], _queued_map)
	if still and ui.has_method("_jump"): ui._jump()
	if not _flying: _reset_jump_label()

# A selection change while a jump is queued cancels it; the caller's rail rebuild puts back JUMP TO <new pick>.
func cancel_queued_jump() -> void:
	_queued_jump = false; _queued_id = ""

func _reset_jump_label() -> void:
	if ui != null and ui.has_method("_show_pick"): ui._show_pick()   # rebuilds the rail: JUMP TO <pick>

# Cosine acceleration, constant-speed cruise, then matching braking. The
# integral is continuous in speed and acceleration, including both endpoints.
static func _flight_distance(t: float) -> float:
	const RAMP := 0.24
	if t > 1.0 - RAMP: return 1.0 - _flight_distance(1.0 - t)
	if t < RAMP: return (t - sin(PI * t / RAMP) * RAMP / PI) * 0.5 / (1.0 - RAMP)
	return (t - RAMP * 0.5) / (1.0 - RAMP)

func _flight_point(distance: float) -> Vector3:
	var p := _flight_curve.sample_baked(_flight_curve.get_baked_length() * distance) + TOKEN_OFF
	p.y += lerpf(_flight_heights.x, _flight_heights.y, distance) + pow(sin(PI * distance), 2.0) * 1.2
	return p

func _advance_flight(delta: float) -> void:
	_flight_time = minf(_flight_time + delta, FLIGHT_SECONDS)
	var t := _flight_time / FLIGHT_SECONDS
	var distance := _flight_distance(t)
	var p := _flight_point(distance)
	var forward := (_flight_point(minf(1.0, distance + 0.005)) - _flight_point(maxf(0.0, distance - 0.005))).normalized()
	var next_forward := (_flight_point(minf(1.0, distance + 0.04)) - p).normalized()
	var bank := clampf(-forward.signed_angle_to(next_forward, Vector3.UP) * 4.0, -0.24, 0.24) * sin(PI * t)
	var heading := (Basis.looking_at(forward, Vector3.UP) * Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.RIGHT, bank)).get_rotation_quaternion()
	token.position = p
	token.quaternion = _flight_rotation.slerp(heading, smoothstep(0.0, 0.22, t))
	var lead := forward * 3.5 * sin(PI * t)
	var follow := 1.0 - exp(-delta * 4.0)
	# Keep the sun and the fleet in the fitted view while bodies at different
	# depths pass naturally. Avoid the old close zoom that lost the whole sun.
	_cam_focus = _cam_focus.lerp(p + lead, follow)
	_cam_zoom = lerpf(_cam_zoom, 0.86, follow)
	var burn := smoothstep(0.0, 0.15, t) * (1.0 - smoothstep(0.85, 1.0, t))
	_set_token_drive(burn)
	# Sample every presented frame so the head never lags behind the engines.
	_wake_samples.append({"time": _t, "engines": _engine_positions(), "burn": burn})
	if t >= 1.0: _finish_flight()

func _finish_flight() -> void:
	if not _flying: return
	var id := _flight_id
	# A skipped hop teleports to the stop; do not stretch its old wake across it.
	if _flight_time < FLIGHT_SECONDS: _wake_samples.clear()
	token.position = _flight_point(1.0)
	# Keep the arrival heading; banking settles without a rotation reset.
	var forward := (token.position - _flight_point(0.995)).normalized()
	token.basis = Basis.looking_at(forward, Vector3.UP) * Basis(Vector3.UP, PI * 0.5)
	_flying = false; _flight_id = ""
	_set_token_drive(0.0)
	Kit.play("ui_map_fleet_arrive")
	_C().act("enterNode", id)
	_last_pos = _C().RUN.get("pos")
	_arrive(false)
	_refresh()

func _make_wake() -> void:
	_wake_mesh = ImmediateMesh.new()
	_wake_material = StandardMaterial3D.new()
	_wake_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_wake_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_wake_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_wake_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_wake_material.vertex_color_use_as_albedo = true
	_wake_material.albedo_color = System.look(_C().RUN["fac"])["light"]
	_wake_node = sys.mi(_wake_mesh, _wake_material)
	_wake_node.extra_cull_margin = _outer_radius() * 3.0
	root3.add_child(_wake_node)

func _update_wake() -> void:
	if _wake_mesh == null: return
	while not _wake_samples.is_empty() and _t - _wake_samples[0]["time"] > 0.65: _wake_samples.pop_front()
	_wake_mesh.clear_surfaces()
	if _wake_samples.size() < 2: return
	var cutoff := 1.0
	if _flying:
		_wake_samples.back()["engines"] = _engine_positions()
	else:
		# Leave spent exhaust in space and clear it quickly after arrival.
		cutoff = 1.0 - smoothstep(0.0, 0.2, _t - float(_wake_samples.back()["time"]))
		if cutoff <= 0.0:
			_wake_samples.clear()
			return
	for engine in _engine_mounts.size():
		_wake_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for i in _wake_samples.size():
			var p: Vector3 = _wake_samples[i]["engines"][engine]
			var before: Vector3 = _wake_samples[maxi(0, i - 1)]["engines"][engine]
			var after: Vector3 = _wake_samples[mini(_wake_samples.size() - 1, i + 1)]["engines"][engine]
			var side := (after - before).cross(cam.position - p).normalized()
			var life := clampf(1.0 - (_t - float(_wake_samples[i]["time"])) / 0.65, 0.0, 1.0)
			var alpha := life * life * 0.85 * float(_wake_samples[i]["burn"]) * cutoff
			_wake_mesh.surface_set_color(Color(1.5, 1.5, 1.5, alpha))
			_wake_mesh.surface_add_vertex(p - side * life * 0.26)
			_wake_mesh.surface_add_vertex(p + side * life * 0.26)
		_wake_mesh.surface_end()
