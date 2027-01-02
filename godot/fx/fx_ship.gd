extends RefCounted
# One ship's effects: engines (hot cores, plumes and cooling exhaust left in world space), the shield
# bubble (faction colour and style, hits, breaks, regen), and the staged damage ladder per section (A5 sheets 5):
#   0 intact, 1 scorched, 2 smoking, 3 severe surface damage, 4 hull breach (5 wreck is fx_death.gd).
# Attached effects follow the hull; emitted engine trails stay in world space.

const SH := preload("res://fx/fx_shaders.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const HULL := preload("res://fx/fx_hull.gd")
const DEATH := preload("res://fx/fx_death.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const UPLOAD_GATE := preload("res://fx/fx_upload_gate.gd")
const SHIELD_CACHE := preload("res://fx/fx_shield_cache.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")   # issue 3061 (R554): the shield cage
const SHIELD_LAYER := preload("res://fx/layers/shield.gd")
const BOOK := preload("res://fx/layers/book.gd")
const WOUNDS := preload("res://fx/fx_wounds_flag.gd")
const IDLE := preload("res://fx/fx_idle.gd")
const STATUS_TICK := preload("res://fx/fx_status_tick.gd")
const DAMAGE_PLUME := preload("res://fx/fx_damage_plume.gd")
const PHASE_FOLD := preload("res://fx/layers/phase_fold.gd")
const BURN_STATE := preload("res://fx/layers/burn_state.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const HT := preload("res://render/hull_table.gd")
const SURFACE := preload("res://render/look_hull_surface.gd")   # issue 4355
const WEAP := preload("res://fx/fx_weapons.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")

const TRAIL_PTS := 96
const SHIELD_CONTACT_GRID := 9
const TRAIL_LIFE := 2.6
const TRAIL_COLD_AGE := 3.5   # issue 1581: a moving ship with its drive cold (braking, a slide) ages its trail this much faster
const TRAIL_STOP_AGE := 5.5   # issue 4391: a living ship at rest ages its old wake this much faster, so it is gone in 0.5 s
const TRAIL_PIVOT := 0.30     # issue 4391: a ship at rest turned this far (radians) off its last burn drains its wake twice as fast
const IDLE_GLOW := 0.3                    # engine glow of a parked ship, as a share of cruise (r12)
# Class lists exposed to render/test/scale_check.gd.
const DEATH_CAPITAL_CLASSES := HT.FX_CAPITAL_CLASSES
const DEATH_BIG_CLASSES := ["Cruiser"] + DEATH_CAPITAL_CLASSES
const SCALE_K_DIV := 24.0
const SCALE_K_MIN := 0.25
const SCALE_K_MAX := 2.5
const RECOIL_POOL_CAP := 32               # issue 5379 (G4-5): per-ship parked fx_rcs_recoil MeshInstance3D cap

var id = ""
var root: Node3D
var _view: SHIP_VIEW = null
var _has_calm := false
var _was_dead := false
var hull_pivot: Node3D
var last_displayed_contact_frame := Transform3D(Basis.IDENTITY, Vector3.INF)
var meshes: Array = []
var faction = "sunward"
var fac: Dictionary
var weight = 2            # 0 craft, 1 light, 2 medium, 3 heavy, 4 capital
var squadron = false
var shielded = true
var flagship = false
var death_big = false     # R73: class, not draw scale, decides kill slow motion
var death_tier = ""       # issue 462: "cruiser" or "capital" (deaths_and_hits.md rows), "small", "destroyer" or "wing" below cruiser
var hull: HULL
var dead = false:
	set(value):
		if value and not dead:
			_stop_drive_light()
			_shed_intact_skin()   # issue 4355: before the death reads any surface
			_fold.retire()
			_want_burning = false; _burning = false; _burn.retire()
			_clear_recoil_jets()
		dead = value
var gone = false:
	set(value):
		if value and not gone:
			_clear_recoil_jets()
		gone = value
var death_fx_done := false
var _death_draining := false
var busy_until = -1.0
var engine_level = 1.0
var _eng_cur = 1.0
var _eng_node: MeshInstance3D = null
var _drive_light: Dictionary = {}
var _drive_offset := Vector3.ZERO
var _drive_cool_s := 0.0
var _drive_left := 0.0
var _drive_heat := 0.0
var _eng_mat: ShaderMaterial
var _eng_rib_mat: ShaderMaterial
var _eng_gate_written := -1.0
var _sick_gate_written := -1.0
var _eng_rib_gate_written := -1.0
var _sick_rib_gate_written := -1.0
var _eng_throat_burn_written := -1.0
var _sick_throat_burn_written := -1.0
var _eng_length_written := -1.0
var _sick_length_written := -1.0
var _eng_throttle_written := -1.0
var _sick_throttle_written := -1.0
var _nozzle_layout: Array = []           # issue 3140: built 6-faction throat/plume offsets, shapes, and widths for verification
var _sunward_nozzle_layout: Array = []   # issue 3140: compatibility alias populated for Sunward builds
var _recoil_jets: Array = []             # issue 3140: unified authored-mouth recoil RCS jets stepped on the effect clock
var _recoil_pool: Array = []             # issue 5379 (G4-5): parked fx_rcs_recoil MeshInstance3D nodes reused across bursts
var _recoil_seq := 0                     # monotonic suffix for newly created fx_rcs_recoil nodes (keeps fx_ prefix unique)
var recoil_rcs_count := 0
var recoil_rcs_fallback_count := 0
var last_recoil_rcs: Dictionary = {}
# Issue 1587: with the engine section at stage 3+, one nozzle (sick_nozzle) is built into its own batches so it can gutter
# on its own: a shorter plume with gaps, and a cough of smoke as the ship starts to move.
var sick_nozzle := -1
var _sick_mat: ShaderMaterial
var _sick_rib_mat: ShaderMaterial
var _cough_next := 0.0
var _cough_sound_next := 0.0
var _was_moving := false
var _jammed := {}            # section -> {"k": turret, "next": the next spark pop} (issue 1587)
var _power_shown := 1.0
var _stages_seen := false   # the first stage update is the ship's state as it arrives (a rebuilt view): no blowout
# one-shot wound events for the checks only ([kind, section or nozzle, time]); off in play (Artoo on PR 1631)
var wound_log_on := false
var wound_log: Array = []
var _eng_sputter = false
# Issue 1741 Milestone 3 (R416, Wounds V2, behind VS_WOUNDS_V2=1): what the rules actually took, shown on the hull. The
# knocked-out weapon slots jam their own turrets and kill their own fixed mounts; the drive fails in tiers; a shield
# generator that is out crackles on the midship hull. View only: it reads the view (weapons[i].off, sec, engHit, shieldOff).
var wounds_v2 := wounds_v2_setting()
var eng_tier := 0               # 0 healthy, 1 engine hit or eng stage 2, 2 eng stage 3, 3 engines crippled (stage 4)
var dead_nozzles: Array = []    # nozzles dark at tiers 2 and 3 (never every nozzle: one always gutters on)
var _sick_len := SICK_LEN
var eng_soot := false           # sooty trail style (Hullbreakers only)
var _want_off := {}             # weapon slot -> true: the slots the last view held off
var _exact_slots := false       # the last view carried a weapons list (the old section turret picker stays off)
var _slot_off := {}             # weapon slot -> affected section bits, as shown
var _mount_dead := {}           # weapon slot -> {p, n, sec, next}: the fixed mount that smokes and sparks for that slot
var _want_eng_hit := false
var _want_gen := false
var gen_down := false           # the shield generator is out and crackles (shielded ships only)
var _gen_next := 0.0
# Issue 1752 (plan row 4b): capability and breach sounds fire on transitions only. The first capability snapshot is the
# ship as it arrives (a rebuilt view) and is seeded quietly; repairs, death and teardown never sound.
var _cap_seeded := false     # _cap_seen as this sync began (the engine tier step runs after the capability step)
var _cap_seen := false       # the capability step has run once (its first run seeds quietly)
var _gen_loud_at := -99.0    # when the generator's loud first crackle played
var _trails: Array = []    # per nozzle: {mi, hist: Array of [pos, t, level], seed, r}
var _trail_extra := 0.0    # issue 1581: extra age the trails carry (they age faster while the drive is cold under way)
var _trails_has_hist := false
var _trails_seeded := false
var _trail_next_expire := -INF
var _trail_last_yaw := INF   # issue 4391: the heading the exhaust still in space was laid on (INF: none left)
static var _ship_trail_code := ""
var _last_pos = Vector3.INF
var _moving = 0.0
var _shield_mi: MeshInstance3D = null
var _shield_mat: ShaderMaterial = null
# Issue 4149 (part of 4125): the refraction pass, a hidden twin of the cage mesh. Null below the top quality setting.
var _shield_refract_mi: MeshInstance3D = null
var _shield_refract_mat: ShaderMaterial = null
var _refract_until := -1.0          # when the last booked hit that bends the view is over
var _refract_denied := -1.0         # when the burst the frame had no room for is over
var _shield_tm: TriangleMesh = null
var _shield_contacts: Array = []
var _shield_contact_offset := Vector3.ZERO
var shield_from_prebake := false
var stage_asset_key := ""
var _shield_pose := Transform3D.IDENTITY
# Keep enough recent hulls for a fleet without retaining every asset or pose used in a run.
const SHIELD_SKIN_CACHE_LIMIT := 48
static var _shield_skin_arrays: Dictionary = {}   # not GPU: mesh arrays on the CPU, size capped
static var _warned_shield_factions := {}   # not GPU: faction ids already reported
# Issue 3038 (load clock, Dec 6: the shields step of the hull prep cost every repeat battle again): each mesh set's
# skin key (every hull triangle read, a third of a second for a quick battle's fleet in the cloud) is kept for the
# session as well as the battle (fx.shield_keys), so the same hull in a later battle finds its cached skin at once.
# The pose itself stays per battle: it follows the hull's bob at the moment it is built, which differs every battle.
const SESSION_KEY_LIMIT := 128
static var _session_shield_keys: Dictionary = {}   # not GPU: mesh set and frames -> skin key text
var _hit_i = 0
var _hits = PackedVector4Array()
var _hitw = PackedVector4Array()
var _hitk = PackedFloat32Array()   # issue 3061: shield left at each hit (the cage ripple tightens and heats as it drops)
var _cage: bool = CAGE.on()        # issue 3061: this ship draws the cage (the game look); false: the old fitted shell
var _rest_edge := false              # issue 3061: VS_SHIELD_REST=edge, read once when the shield is built
var _rest_shown := 0.0              # issue 3061, dev only (VS_SHIELD_REST=edge): the hover or selection edge written
var _shield_until = -1.0
var _brk_until = -1.0      # issue 1239 (F2.3): until when a shield failure is still playing (a death lets it finish)
# Issue 1078: which shield failure look plays (2 clean collapse, the game's look since R340; 0 the old per-faction break
# and 1 energy shear stay only for side-by-side checks) and the shear's quality (true: the cheaper crack network).
# Read once per ship from the settings (see fail_look_setting).
var _fail_look := 2
var _fail_low := false
var _last_sh = -1.0
var _shield_fraction := -1.0
var _ion_locked := false
var _ion_next := 0.0
var _ion_until := -1.0
var _fold := PHASE_FOLD.new()
const ACID_MIST_LIFE := 2.0
const ACID_MIST_TAIL := 0.25
var _acid_active := false
var _acid_mist: POOLS.Pool
var _acid_fallback_start := -1.0
var _acid_next := 0.0
const ACID_SIZZLE_GAINS := [0.25, 0.125]
var _sizzle_count := 0
var _sizzle_next := 0.0
var _acid_spot_index := 0
var _acid_fallback: Dictionary = {}
var section_fraction := [1.0, 1.0, 1.0]
var stage = [0, 0, 0]     # eng, mid, prow
var death_core_pending := false
var slow_core := false
var _sec_nodes = [[], [], []]
var _sec_lights = [[], [], []]
var _burn_nodes: Array = []
var _scar_stage := [0, 0, 0]
var _patch_time := [-1.0, -1.0, -1.0]
var _damage_emitters: Array = []
var _fading_emitters: Array = []
var _scorch_spent := [false, false, false]
var _squad_smoke := false
var _wing_smoke: MeshInstance3D
var _emitter_key := ""
var _burning = false
var _want_burning := false
var _burn := BURN_STATE.new()
var _dmg_root: Node3D
var _seed = 0
var _anchors = {}          # where each section's damage sits (stays put as the stage grows)
var _section_hits := {}    # latest hull contact per section, only consulted when opening a new breach
var _last_hull_hit := {}
var _ents = [[], [], []]   # the hull damage entries (fx_breach.Ent) per section
var _orig: Array = []      # the hull's original surfaces, gathered under cover or at first damage
var _orig_prepared := false
var _dmg_task = -1
var _dmg_dirty = false
var _dmg_job: Dictionary = {}
var _dmg_surface_cache := {}  # handed to the worker until it joins, never part of _orig
var _dmg_drawn_surfs: Array = []  # last applied rebuild, even while a newer one is in flight
var _dmg_death_out: Dictionary = {}  # joined geometry for the cut only, not swapped onto the dying hull
var damage_revision := 0   # a cut is usable only after this rebuild and any queued rebuild have joined
var _damage_surfaces := {}  # mutable breach coordinates are private to each surface
var _damage_meshes := {}   # one power multiplier per mesh, shared by its damage surfaces
var _damage_surfaces_assigned := false
var _hole_nodes: Array = []
var _wound_mats := {}      # the hole and mark materials, kept across rebuilds while their look is the same (fx_breach)
var _hole_lights: Array = []
var _marks: Array = []     # weapon marks on the hull (fx_breach.Ent), oldest first, at most BREACH.MARK_CAP
var _mark_n = 0
var mark_ms: Array = []    # per rebuild: [entries, worker ms, apply ms] (the gallery and probes report it)
# Hit reaction (R50): roll, yaw, pitch and drift in the hull pivot, under the board heading.
# Bare FX fixtures without a hull pivot still use their root as the visual hull.
var _ra := Vector3.ZERO
var _rv := Vector3.ZERO
var _pd := Vector3.ZERO
var _pv := Vector3.ZERO
var _shud := 0.0
var _shud_t := 0.0
var _app_pos := Vector3.ZERO
var _app_yaw := 0.0
var _reacting := false
var _rcs_next := 0.0
var _rcs_vent_key: Array = []
var _rcs_vent_pts: Array = []
var _rcs_vent_specs: Array = []
var _rcs_sorted_rows: Array = []
var _rcs_last_state: Array = []
var _stutter_until := -1.0
var _show_rcs := false
var _power_dip := 0.0
var _dip_peak := 0.0
var _dip_start := 0.0
var _dip_duration := 0.0
var _ref_mi: MeshInstance3D = null
var _ref0 := Transform3D.IDENTITY
var _ref0_inv := Transform3D.IDENTITY   # its inverse, set with it
# Issue 4308: while fx.gd holds a pose window open, no hull moves, so each ship works its pose out once for that window.
# 0 outside a window: xf() then always reads the live nodes.
static var pose_window := 0
var _pose_at := 0
var _pose := Transform3D.IDENTITY
var _cover_visual: Node3D
var _cover_pose := Transform3D.IDENTITY
# Issue 1685 (R411): the faction's one idle motion (fx_idle.gd), behind VS_IDLE_MOTION or rendering/effects/idle_motion,
# on by default (Ryan Dec 7 2026). Read once per ship, like wounds_v2. _idle is {} while off, or {node, mat, rows, motion} once built.
var idle_on := IDLE.enabled()
var _idle: Dictionary = {}
var _idle_lamps: Array = []      # issue 3157: the hull's lamp fixtures, {p, n} in the hull frame (IDLE.lamp_points)
var _idle_lamps_read := false
var working_fleet := IDLE.working_fleet_enabled()
var _hunter_scars: Array = []   # permanent, separate from the bounded, repairable hit history
var _lamp_sections := [0, 0, 0]
var _lamp_bits := 0              # packed once on sync, no scanning the mounts in update()
var _idle_key := -1              # two comfort bits followed by two bits per section
var _idle_epoch := -INF


# How the hull has moved under the root since the ship was added (ShipView's bob and bank), in the root's frame.
func hull_motion() -> Transform3D:
	if _ref_mi == null or not is_instance_valid(_ref_mi) or not _ref_mi.is_inside_tree():
		return Transform3D.IDENTITY
	return (root.global_transform.affine_inverse() * _ref_mi.global_transform) * _ref0_inv


# The covered build runs across many frames. By the time it reaches shields and cuts, ShipView
# has added random idle yaw, pitch, roll, scale and translation. Those already follow the hull
# through _attach and hull_motion. Use the registered fit once, still reading each part's own pose.
func cover_frame(node: Node3D, fallback: Transform3D, shield := false) -> Transform3D:
	var view := root as SHIP_VIEW
	if not shield and not is_instance_valid(_cover_visual):
		return fallback
	var frame := Transform3D.IDENTITY
	while node != null and node != root and not node.top_level:
		if node == _cover_visual:
			return _cover_pose * frame
		var local := node.transform
		if shield and view != null and node == view.hull:
			local.origin = view.hull_base
		frame = local * frame
		node = node.get_parent_node_3d()
	return frame if shield and node == root else fallback


# Hang a node at its pose in the hull's add_ship frame (r18; see setup).
func _attach(n: Node3D, pose := Transform3D.IDENTITY) -> void:
	n.transform = _ref0.affine_inverse() * pose
	if _ref_mi != null and is_instance_valid(_ref_mi):
		_ref_mi.add_child(n)
	else:
		root.add_child(n)


var shield_later := false   # issue 1434: the shield waits for fx.prepare_battle_hulls (see setup)


func build_shield_later(fx) -> void:
	if not shield_later:
		return
	shield_later = false
	if shielded and is_instance_valid(root):
		_build_shield(fx)


static func _new_hull(fx, r: Node3D, sid: String, squad: bool):
	var analysis := HULL.new()
	analysis.stb_z = float(fx.starboard_z)
	analysis.code = str(r.get("code")) if r.get("code") != null else sid
	analysis.formation = squad
	analysis.cache_geometry = true
	return analysis


static func begin_hull_analysis(fx, r: Node3D, sid: String, squad: bool, parts: Array, checkpoint := Callable()) -> Dictionary:
	var meshes := parts.filter(_live_mesh) if not parts.is_empty() else _find_meshes(r)
	var analysis = _new_hull(fx, r, sid, squad)
	var reader := func(mesh: Mesh, si: int) -> Array:
		return read_surface_arrays(fx, r, mesh, si, true)
	# Pass the shared batch runner down without making HULL preload its own caller, DEATH.
	var fast := HULL.cold_load4()
	var part_batch := Callable()
	if fast and HULL.analysis_primed:
		fx._watch_retired()
		part_batch = DEATH.run_load_batch
	var geometry: Dictionary = await analysis.begin_geometry(r, meshes, hash(sid), true, checkpoint, reader if fast else Callable(), part_batch)
	return {} if geometry.is_empty() else {"analysis": analysis, "meshes": meshes, "geometry": geometry}


func setup(fx, sid: String, r: Node3D, info: Dictionary) -> void:
	id = sid
	root = r
	_view = root as SHIP_VIEW
	_has_calm = _view == null and ("calm" in root)
	hull_pivot = root.get_node_or_null("hull_pivot") as Node3D
	if "fx_clock" in root:
		root.set("fx_clock", fx)
	_arr_cache = fx.hull_arrays
	if fx.stage_hull_stock and r is SHIP_VIEW and not r.hull_res.is_empty():
		stage_asset_key = SHIP_VIEW.hull_asset_key(r.code, r.hull_res)
		_surface_stock = fx.stage_surface_stock
	faction = String(info.get("faction", "sunward")).to_lower()
	fac = fx.faction_info(faction)
	var cls := String(info.get("cls", ""))
	squadron = bool(info.get("squadron", false)) or cls == "Squadron"
	shielded = bool(info.get("shielded", fac["shielded"])) and not squadron
	flagship = bool(info.get("flagship", false))
	var class_band := HT.fx_band(cls)
	death_big = flagship or class_band in ["cruiser", "capital"]
	# Issue 462: the playbook's capital row covers carriers, barges and the capital classes; a flagship of a smaller
	# class dies as a cruiser.
	death_tier = ("capital" if class_band == "capital" else "cruiser") if death_big else ("wing" if squadron else ("destroyer" if cls == "Destroyer" else "small"))
	var sz = float(info.get("size", 0.8))
	weight = 0 if squadron else (1 if sz < 0.65 else (2 if sz < 0.9 else (3 if sz < 1.1 else 4)))
	if flagship:
		weight = maxi(weight, 3)
	var prepared: Dictionary = info.get("hull_analysis", {})
	var geometry := {}
	if prepared.is_empty():
		meshes = info.get("meshes", [])
		if meshes.is_empty():
			meshes = _find_meshes(root)
		else:
			meshes = meshes.filter(_live_mesh)
		hull = _new_hull(fx, root, sid, squadron)
	else:
		var prepared_meshes: Array = prepared["meshes"]
		meshes = prepared_meshes.filter(_live_mesh)
		# Prepared surface ranges index the old list. Rebuild rather than applying them to shifted parts.
		if meshes.size() == prepared_meshes.size():
			hull = prepared["analysis"]
			geometry = prepared.get("geometry", {})
		else:
			# Some callers hand over an analysis without a worker build; only a live build needs retiring.
			var stale: Dictionary = prepared.get("geometry", {})
			var tid := int(stale.get("tid", -1))
			if tid >= 0:
				stale["cancel"].stop()
				SHIP_VIEW.retire_build([], [{"tid": tid}])
			hull = _new_hull(fx, root, sid, squadron)
	hull.fx_class = "Squadron" if squadron else cls
	_seed = hash(sid)
	var t_a := Time.get_ticks_usec()   # issue 1289: an arriving ship's parts, named in fx.prof (the arrival bench reads them)
	hull.analyse(root, meshes, _seed, geometry)
	_group_interior_rooms()
	t_a = fx.pend("add:analyse", t_a)
	# issue 370: ShipView's movement jets (braking, side, turning) ask the same attach point service
	if "attach" in root:
		root.set("attach", hull)
	# ShipView bobs and banks the hull node under the root; the hull analysis above is in the pose of this moment, so
	# the damage (overlay skins, cavities, fires) follows the hull's motion from here (r6: the hull bobbed 0.25 units
	# up and down past a mark overlay lifted 0.026, so overlay-only marks such as ion burns kept vanishing into it).
	# r18: the damage and the engines hang under a hull mesh itself (with the inverse of its pose now), so they move
	# with the hull in the same frame, every frame; r6-r17 copied the hull's motion in fx's update, which lagged
	# whenever the hull moved between fx steps (the stills: overlays sank into the bobbing hull at random, which is
	# why marks came and went between runs)
	for m in meshes:
		if m is MeshInstance3D and not m.has_meta("fx_sealed_interior") and not BREACH.is_moving_damage_mesh(self, m):
			_ref_mi = m
			break
	if _ref_mi != null:
		_ref0 = root.global_transform.affine_inverse() * _ref_mi.global_transform
		_ref0_inv = _ref0.affine_inverse()
		if fx.stage_hull_stock and r is SHIP_VIEW and is_instance_valid(r.hull_pivot) and is_instance_valid(r.hull) and r.hull.is_ancestor_of(_ref_mi):
			_cover_visual = r.hull
			_cover_pose = r.hull_pivot.transform * r.hull.transform
	_dmg_root = Node3D.new()
	_dmg_root.name = "fx_damage"
	_attach(_dmg_root)
	_hide_placeholder_engines()
	# Detailed wings own one stern trail per moving craft. The hull analyser's
	# single formation-sized engine would put a giant plume between the craft.
	t_a = fx.pend("add:damage_root", t_a)
	if not squadron or root.get("squad_kind") == null or str(root.get("squad_kind")).is_empty():
		_build_engines(fx)
		_build_trails(fx)
	t_a = fx.pend("add:engines", t_a)
	if shielded:
		if fx.defer_initial_cuts and fx.get("defer_shields"):
			# issue 1434: under the load cover the shield is built by fx.prepare_battle_hulls, one ship per slice (a fitted
			# skin's face scan and cache key cost up to about 500 ms in one ship's registration on the PC)
			shield_later = true
		else:
			_build_shield(fx)
	fx.pend("add:shield", t_a)
	_last_pos = root.global_position
	if working_fleet and not squadron:
		# R233: Eclipse kits have no running lights. Keep explicit stand-in fixtures for the shader bench.
		if faction in IDLE.LAMPLESS and (root is SHIP_VIEW or info.has("code")):
			idle_on = false
		var kinds = info.get("hunter_scars")
		if kinds is Array and not kinds.is_empty() and not meshes.is_empty():
			_seed_campaign_scars(fx, kinds)
	if idle_on:
		_idle_refresh(fx)
	var fold_u: Dictionary = info if info.has("fold") else (_view.u if _view != null and not _view.has_meta("fx_fold_seen") and _view.u is Dictionary else {})
	if _view != null: _view.set_meta("fx_fold_seen", true)
	_fold.sync(fx, self, fold_u)


static func lossless_perf_enabled() -> bool:
	return OS.get_environment("VS_LOSSLESS_PERF") not in ["0", "false"]


# Keep rooms with the hull part that moves them, but out of the shadow pass.
# ShipView splits mixed imports before analysis. Keep the contact shadows
# on any mixed fixture or other non-ShipView mesh handed to FX directly.
func _group_interior_rooms() -> void:
	var rooms := {}
	var cull := lossless_perf_enabled() and not dead
	for part in meshes:
		var mi := part as MeshInstance3D
		if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
			continue
		var inside := true
		var sealed := cull
		for si in mi.mesh.get_surface_count():
			var base := mi.mesh.surface_get_material(si)
			if not HULL.interior_material(base):
				inside = false
				break
			if base.resource_name.ends_with("_inside_skin"):
				sealed = false
		if not inside:
			continue
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if sealed:
			mi.set_meta("fx_sealed_interior", true)
			mi.visible = false
		var parent := mi.get_parent()
		if parent == null or mi.top_level or mi.skin != null or mi.has_meta("interior_partition") or parent.has_meta("interior_rooms"):
			continue
		var group: Node3D = rooms.get(parent)
		if group == null:
			group = Node3D.new()
			group.name = "interior_rooms"
			group.set_meta("interior_rooms", true)
			rooms[parent] = group
			parent.add_child(group)
		mi.reparent(group, false)


func _update_lamp_sections() -> void:
	var faults := (1 if eng_tier > 0 else 0) | (2 if gen_down else 0)
	for slot in _slot_off:
		faults |= int(_slot_off[slot])
	_lamp_bits = 0
	for i in 3:
		var state := IDLE.Lamp.HEALTHY
		if stage[i] >= 4:
			state = IDLE.Lamp.LOST
		elif stage[i] >= 2 or faults & (1 << i):
			state = IDLE.Lamp.WARNING
		elif _scar_stage[i] > stage[i]:
			state = IDLE.Lamp.PATCHED
		_lamp_sections[i] = state
		_lamp_bits |= state << (2 + i * 2)


func _lamp_key(fx) -> int:
	return _lamp_bits | (1 if fx.reduce_flashing else 0) | (2 if _reduce_motion() else 0)


# Keep the blink clock across damage transitions so the unaffected lamps stay in phase.
func _idle_refresh(fx) -> void:
	var key := _lamp_key(fx)
	if key == _idle_key:
		return
	if (key & 3) != (_idle_key & 3) or _idle_key < 0:
		_idle_epoch = fx.now
	_idle_key = key
	if is_instance_valid(_idle.get("node")):
		var old := _idle["node"] as Node
		if old.get_parent() != null:
			old.get_parent().remove_child(old)   # out of the tree now, so the new holder does not get a renamed name
		old.queue_free()
	_idle = {}
	if squadron or hull == null or not is_instance_valid(_dmg_root):
		return
	if _idle_lamps.is_empty() and not _idle_lamps_read:
		_idle_lamps = IDLE.lamp_points(root, meshes, hull.L, faction)   # issue 3157: the hull's own lamp fixtures, read once
		_idle_lamps_read = true
	var sections := _lamp_sections if working_fleet and faction not in IDLE.LAMPLESS else []
	_idle = IDLE.build(fx, _dmg_root, hull, faction, fac, _seed, fx.reduce_flashing, _reduce_motion(),
		_idle_lamps, sections, _idle_epoch)


func _reduce_motion() -> bool:
	if not is_instance_valid(root):
		return false
	if _view != null:
		return _view.calm
	return _has_calm and root.get("calm") == true   # ShipView.calm (null on a bare stand-in root), set per view from the Reduce motion setting


func _idle_step(fx) -> void:
	if not idle_on or squadron:
		return
	if _lamp_key(fx) != _idle_key and not dead and not gone:
		_idle_refresh(fx)
	if not _idle.is_empty() and is_instance_valid(_idle.get("node")):
		(_idle["node"] as Node3D).visible = _idle_lit(fx)


# Issue 4175: the running lamps go out with the hull's own lights. A dying Directorate cruiser or capital keeps its power
# through the tell and loses every light on one frame (fx_death_beats._blackout, read the same way by
# fx_death._update_dying), so its lamps wait for that breaker; every other hull's go out as it dies.
func _idle_lit(fx) -> bool:
	if gone:
		return false
	if not dead:
		return true
	return has_meta("death_blackout_at") and fx.now < float(get_meta("death_blackout_at"))


# ShipView's placeholder engine glows (render/ship_view.gd sv.engines) sit at fixed spots behind the stern, not at the
# real nozzles; fx draws the engines, so they stay hidden while fx runs the ship (API.md 2; Ryan r12: glows and trails
# did not line up with the engines). Checked every frame because ShipView shows them again on revive.
func _hide_placeholder_engines() -> void:
	if not is_instance_valid(root):
		return
	for key in ["engines", "nozzle_glows"]:
		var es = root.get(key)
		if es is Array:
			for raw_e in es:
				if is_instance_valid(raw_e):
					var e := raw_e as Node3D
					if e != null and e.visible:
						e.visible = false


func remove_collider() -> void:
	if not has_meta("collider"):
		return
	var body = get_meta("collider")
	remove_meta("collider")
	if is_instance_valid(body):
		body.collision_layer = 0
		body.queue_free()


func _hide_attachments() -> void:
	_stop_drive_light()
	remove_collider()
	_clear_wing_smoke()
	for node in [_dmg_root, _eng_node, _shield_mi, _shield_refract_mi]:
		if is_instance_valid(node):
			node.visible = false
	for t in _trails:
		if is_instance_valid(t["mi"]):
			t["mi"].visible = false
	for sec in 3:
		_clear_lights(sec)
	for l in _hole_lights:
		l["on"] = false
	_hole_lights.clear()
	for n in _burn_nodes:
		if n is Dictionary:
			n["on"] = false
	_burn.hide()


func _hide_meshes() -> void:
	for m in meshes:
		if is_instance_valid(m):
			(m as Node3D).visible = false


static func _move_node_clean(node: Node3D, target: Node) -> void:
	if not is_instance_valid(node) or not is_instance_valid(target):
		return
	var old_parent := node.get_parent()
	if old_parent == target:
		return
	var had_global := node.is_inside_tree() and target.is_inside_tree()
	var keep_xf := node.global_transform if had_global else node.transform
	var keep_owner := node.owner
	if old_parent != null:
		old_parent.remove_child(node)
	if keep_owner != null:
		node.owner = null
	target.add_child(node)
	if keep_owner != null and (keep_owner == target or keep_owner.is_ancestor_of(target)):
		node.owner = keep_owner
	if had_global:
		node.global_transform = keep_xf
	else:
		node.transform = keep_xf


static func _detach_and_free(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node is Node3D:
		(node as Node3D).visible = false
	if not node.is_queued_for_deletion():
		node.queue_free()
	var parent := node.get_parent()
	if parent != null:
		parent.remove_child(node)


func hide_live_hull() -> void:
	# The shield collapse can outlast the hull's last visible frame (issue 1239).
	if is_instance_valid(_shield_mi):
		var parent := hull_pivot if is_instance_valid(hull_pivot) else root
		if is_instance_valid(parent) and _shield_mi.get_parent() != parent:
			_move_node_clean(_shield_mi, parent)
	_hide_meshes()
	_hide_attachments()
	_clear_recoil_jets()
	if is_instance_valid(root):
		var view := root as SHIP_VIEW
		if view != null:
			view.clear_rcs_puffs()


func _clear_recoil_pool() -> void:
	for raw_n: Variant in _recoil_pool:
		if is_instance_valid(raw_n):
			var node := raw_n as Node3D
			if node != null:
				_detach_and_free(node)
	_recoil_pool.clear()


func _clear_recoil_jets() -> void:
	for raw_entry: Variant in _recoil_jets:
		if raw_entry is Dictionary:
			var entry: Dictionary = raw_entry
			var raw_n: Variant = entry.get("n")
			if is_instance_valid(raw_n):
				var node := raw_n as Node3D
				if node != null:
					_detach_and_free(node)
	_recoil_jets.clear()
	_clear_recoil_pool()


func teardown(fx) -> void:
	clear_rift_pose()
	gone = true
	_fold.retire()
	_want_burning = false; _burning = false; _burn.retire()
	end_brownout()
	_clear_recoil_jets()
	if is_instance_valid(root) and root.get("fx_clock") == fx:
		root.set("fx_clock", null)
	_hide_attachments()
	fx.discard_ship_cut(self)
	BREACH.clear_nodes(self)
	for t in _trails:
		if is_instance_valid(t["mi"]):
			_detach_and_free(t["mi"] as Node)
	if is_instance_valid(_dmg_root):
		fx.release_attached(_dmg_root)
		_detach_and_free(_dmg_root)
	if is_instance_valid(_eng_node):
		_detach_and_free(_eng_node)
	if is_instance_valid(_shield_mi):
		_detach_and_free(_shield_mi)   # and its refraction twin, which is its child
	_refract_until = -1.0
	_release_refract(fx)
	_shield_refract_mi = null
	_scorch_spent = [false, false, false]


static func _find_meshes(n: Node) -> Array:
	var out: Array = []
	var stack: Array = [n]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		if c is MeshInstance3D and not String(c.name).begins_with("fx_") and _live_mesh(c):
			out.append(c)
		for ch in c.get_children():
			if not String(ch.name).begins_with("fx_"):
				stack.append(ch)
	return out


static func _live_mesh(node) -> bool:
	# ShipView can keep meshless mounts, and a prepared list can outlive its nodes.
	if not is_instance_valid(node) or not node is MeshInstance3D or node.is_queued_for_deletion() or node.mesh == null:
		return false
	var extras = node.get_meta("extras", {})
	return not (extras is Dictionary and extras.get("kind") == "joint_face")


func xf() -> Transform3D:
	# the hull's own frame now: the root, plus ShipView's bob and bank since the ship was added
	if pose_window == 0:
		return root.global_transform * hull_motion()
	if _pose_at != pose_window:
		_pose = root.global_transform * hull_motion()
		_pose_at = pose_window
	return _pose


func to_world(p: Vector3) -> Vector3:
	return xf() * p


func dir_world(d: Vector3) -> Vector3:
	return (xf().basis * d).normalized()


func scale_k() -> float:
	return clampf(hull.L / SCALE_K_DIV, SCALE_K_MIN, SCALE_K_MAX)


# ---------------------------------------------------------------- engines

static func throat_palette(fac_id: String, _fac_info: Dictionary = {}) -> Dictionary:
	return SHIP_VIEW.THRUST.throat_palette(fac_id)


static func _apply_throat_palette(mat: ShaderMaterial, fac_id: String, mean_aspect := 1.0) -> void:
	var tpal := throat_palette(fac_id)
	var deep: Color = tpal["deep"]
	var mid: Color = tpal["mid"]
	var hot: Color = tpal["hot"]
	var burn_c: Color = tpal["burn"]
	var base_c: Color = tpal["base"]
	mat.set_shader_parameter("throat_mode", 1.0)
	mat.set_shader_parameter("throat_style", float(int(tpal["style"])))
	mat.set_shader_parameter("throat_aspect", clampf(mean_aspect, 0.45, 3.0))
	mat.set_shader_parameter("throat_parked", tpal["parked_far"])
	mat.set_shader_parameter("throat_deep", Vector3(deep.r, deep.g, deep.b))
	mat.set_shader_parameter("throat_mid", Vector3(mid.r, mid.g, mid.b))
	mat.set_shader_parameter("throat_hot", Vector3(hot.r, hot.g, hot.b))
	mat.set_shader_parameter("throat_burn_col", Vector3(burn_c.r, burn_c.g, burn_c.b))
	mat.set_shader_parameter("throat_base", Vector3(base_c.r, base_c.g, base_c.b))


# Issue 4154: the faction's own authored burn and its four-stop colour ramp (fx/thrust_profile.gd).
static func _apply_plume_palette(mat: ShaderMaterial, fac_id: String) -> void:
	var thrust := SHIP_VIEW.THRUST
	mat.set_shader_parameter("engine_plume", true)
	mat.set_shader_parameter("plume_fields", ATLAS_STOCK.fetch(thrust.drive_fields(fac_id),
		fac_id if fac_id in thrust.OWN_FIELDS else ATLAS_STOCK.COMMON_BUCKET))
	mat.set_shader_parameter("plume_ramp", thrust.drive_stops(fac_id))
	mat.set_shader_parameter("plume_style", float(int(thrust.drive_ramp(fac_id)["style"])))


# Issue 3904: the throat card sits this far down the bell (fraction of its recess), just above the bell floor.
const THROAT_DEPTH := 0.82
# Issue 3904: the authored drive burn's flame body spans this fraction of its ribbon's width at the root
# (tools/blender/vfx/drive_plume_3904: body root radius 0.78 of a 1.3 half-width strip).
const PLUME_FLAME_FRAC := 0.60


# Issue 3904: the throat card's diameter, sized to the bore near the bell floor (a little over the throat opening so
# the bell walls, not the card's edge, draw the throat's rim from the stern).
static func throat_card_d(shape: String, r: float, inner_r: float, nz_w: float, nz_h: float) -> float:
	match shape:
		"rect":
			return clampf(maxf(nz_w, nz_h) * 0.80, r * 0.90, r * 1.60)
		"ring":
			return clampf(inner_r * 2.30, r * 0.90, r * 1.45)
		"optic":
			return clampf(maxf(nz_w, nz_h) * 0.74, r * 0.85, r * 1.40)
		"vent":
			return clampf(inner_r * 2.30, r * 0.85, r * 1.35)
		_:
			return clampf(inner_r * 2.40, r * 0.90, r * 1.40)


func _build_engines(fx) -> void:
	if is_instance_valid(_eng_node):
		_eng_node.queue_free()
	_drive_offset = Vector3.ZERO
	_drive_cool_s = SHIP_VIEW.THRUST.of(faction)["cool_s"]
	var b = POOLS.Batch.new()
	var rb = POOLS.Batch.new()
	var eng: Color = fac["engine"]
	var extra := String(fac.get("engine_extra", "none"))
	# Issue 1991: the legacy wound switch must not change the drive's faction exhaust either.
	var corsair := extra == "soot"
	var sunward: bool = faction == "sunward"
	var tpal := throat_palette(faction)
	var default_shape := str(tpal.get("shape", "circle"))
	eng_soot = corsair
	_nozzle_layout = []
	_sunward_nozzle_layout = []
	var aspect_sum := 0.0
	var aspect_cnt := 0
	var q = POOLS.quad_shape()
	var rs = POOLS.ribbon_shape(14)
	var b_main = b
	var rb_main = rb
	var sb = POOLS.Batch.new()
	var srb = POOLS.Batch.new()
	sick_nozzle = posmod(_seed, hull.nozzles.size()) if _eng_sputter and not hull.nozzles.is_empty() else -1
	dead_nozzles = []
	_sick_len = SICK_LEN
	if wounds_v2:
		_engine_nozzles()
	for ni in hull.nozzles.size():
		if dead_nozzles.has(ni):
			continue   # a dead nozzle is dark: no core, no plume (its bell smokes: _refresh_damage_emitters)
		var nz: Dictionary = hull.nozzles[ni]
		b = sb if ni == sick_nozzle else b_main
		rb = srb if ni == sick_nozzle else rb_main
		var np: Vector3 = nz["p"]
		var r: float = nz["r"]
		var nd: Vector3 = nz.get("d", Vector3(-1, 0, 0))
		_drive_offset += np + nd * 1.5   # just aft of the working bells, facing the stern armour
		var shape: String = str(nz.get("shape", default_shape))
		if not hull.nozzles_from_kit:
			shape = default_shape
		var recess: float = float(nz.get("recess", r * (0.25 if (shape == "optic" or shape == "vent") else 0.44)))
		var inner_r: float = float(nz.get("inner_r", r * 0.50))
		var nz_w: float = float(nz.get("width", r * 2.0))
		var nz_h: float = float(nz.get("height", r * 2.0))
		var aspect: float = float(nz.get("aspect", nz_w / maxf(nz_h, 1e-4)))
		aspect_sum += clampf(aspect, 0.45, 3.0)
		aspect_cnt += 1
		# Issue 3140: 6-faction recessed engine interior seated inside the physical nozzle bell/aperture (zero detached
		# r * 5.0 corona billboard) and bounded main plume sized to each faction's physical exit geometry.
		# Issue 3904: the throat is a card lying across the bore near the bell floor, facing aft along the nozzle axis
		# (SH.SPRITE throat card), not a camera-facing disc: side-on it is edge-on and hidden by the bell (no lip-peek
		# past the rim), and from the stern it sits deep in the bell in perspective, so the bell walls frame it as a lit
		# throat instead of the flat glowing disc of Ryan's Dec 6 shot9.
		var throat_inset := recess * THROAT_DEPTH
		var throat_p: Vector3 = np - nd * throat_inset
		var throat_d := throat_card_d(shape, r, inner_r, nz_w, nz_h)
		b.add(q, POOLS.pack(Vector4(throat_p.x, throat_p.y, throat_p.z, -20.0), Vector4(nd.x, nd.y, nd.z, 1.0),
			Vector4(eng.r, eng.g, eng.b, 1.35), Vector4(throat_d, throat_d, 11 if corsair else 4, fx.rng.randf()), Vector4(1.0, throat_inset, 0, 0)))   # issue 4154: how deep it sits
		var plume_inset := recess * (0.45 if sunward else (0.28 if (shape == "optic" or shape == "vent") else 0.38))
		var rp: Vector3 = np - nd * plume_inset
		# flame_w: the visible flame root, sized to sit inside each faction's bell. Issue 3904: the authored burn's body
		# fills PLUME_FLAME_FRAC of its ribbon and tapers on its own, so the ribbon is a near-constant strip around it
		# (the old 4:1 geometric taper on top of an authored taper pinched the plume into a hard-edged wedge).
		var flame_w := minf(nz_w * 0.88, r * 1.66) if sunward else (minf(nz_w * 0.92, r * 1.88) if shape == "rect" else minf(nz_w * 0.86, r * 1.68))
		var w0 := flame_w / PLUME_FLAME_FRAC
		# The Cycles field spans 10 by 2.6. On tiny vents the aspect cap takes priority over the length floor.
		var cap := minf(hull.L * 0.55, w0 * 4.6)
		var plume_len := clampf(w0 * 3.85, minf(1.8, cap), cap)
		var w1 := w0 * 1.05
		rb.add(rs, POOLS.pack(Vector4(rp.x, rp.y, rp.z, 3 if corsair else 0), Vector4(nd.x, nd.y, nd.z, plume_len),
			Vector4(eng.r, eng.g, eng.b, 0.95 if sunward else 0.92), Vector4(w0, w1, fx.rng.randf(), 0), Vector4(-20.0, 1.0, 1.0, 0)))
		var layout_row := {"p": np, "d": nd, "r": r, "shape": shape, "width": nz_w, "height": nz_h, "aspect": aspect,
			"recess": recess, "inner_r": inner_r, "throat_p": throat_p, "throat_d": throat_d,
			"plume_p": rp, "w0": w0, "w1": w1, "flame_w": flame_w, "has_corona": false}
		_nozzle_layout.append(layout_row)
		if sunward:
			_sunward_nozzle_layout.append(layout_row)
	var mean_aspect := (aspect_sum / float(aspect_cnt)) if aspect_cnt > 0 else 1.0
	# Losing a nozzle changes the batch, not this ship's private shaders
	# or atlas bindings. Refresh the palette and all gate writes below.
	if _eng_mat == null:
		_eng_mat = fx.mat(SH.SPRITE, 1, "#define SOFT\n" if fx.quality != "low" else "")
		_eng_rib_mat = fx.mat(SH.RIBBON, 1)
	_apply_throat_palette(_eng_mat, faction, mean_aspect)
	_apply_plume_palette(_eng_rib_mat, faction)
	_eng_gate_written = -1.0
	_sick_gate_written = -1.0
	_eng_rib_gate_written = -1.0
	_sick_rib_gate_written = -1.0
	_eng_throat_burn_written = -1.0
	_sick_throat_burn_written = -1.0
	_eng_length_written = -1.0
	_sick_length_written = -1.0
	_eng_throttle_written = -1.0
	_sick_throttle_written = -1.0
	var holder = MeshInstance3D.new()
	holder.name = "fx_engines"
	_attach(holder)
	_eng_node = holder
	if _nozzle_layout.is_empty():
		_stop_drive_light()
	else:
		_drive_offset /= float(_nozzle_layout.size())
		if not _drive_light.is_empty():
			_drive_light["node"] = holder
			_drive_light["off"] = _drive_offset
	b_main.build(_eng_mat, holder, "fx_eng_cores")
	rb_main.build(_eng_rib_mat, holder, "fx_eng_plumes")
	if sick_nozzle >= 0:
		if _sick_mat == null:
			_sick_mat = _eng_mat.duplicate()
			_sick_rib_mat = _eng_rib_mat.duplicate()
		_apply_throat_palette(_sick_mat, faction, mean_aspect)
		_apply_plume_palette(_sick_rib_mat, faction)
		sb.build(_sick_mat, holder, "fx_eng_sick_core")
		srb.build(_sick_rib_mat, holder, "fx_eng_sick_plume")
	else:
		_sick_mat = null
		_sick_rib_mat = null


func _stop_drive_light() -> void:
	if not _drive_light.is_empty():
		_drive_light["on"] = false   # _update_lights compacts it out so calm frames can skip the pool
		_drive_light = {}


func _step_drive_light(fx, dt: float, burning: bool) -> void:
	if dead or fx.quality == "low" or _nozzle_layout.is_empty() or not is_instance_valid(_eng_node) \
			or not _eng_node.is_visible_in_tree() or (_rift_start >= 0.0 and (_rift_in or fx.now >= _rift_start)):
		_stop_drive_light()
		return
	if burning:
		# Keep the visible heat on relight, then limit the fall while the nozzle catches up.
		var carry := 0.0
		if not _drive_light.is_empty():
			carry = _drive_heat - dt / _drive_cool_s
			if _drive_left < _drive_cool_s:
				carry = _drive_heat * smoothstep(0.0, _drive_cool_s, _drive_left)
		_drive_heat = maxf(carry, clampf((_eng_cur - IDLE_GLOW) / 1.1, 0.0, 1.0))
		_drive_left = _drive_cool_s
		if _drive_light.is_empty():
			if _drive_heat <= 0.0:
				return
			# Count only on ignition. Cooling drives still occupy one of the two slots.
			var live := 0
			for src: Dictionary in fx._lsrc:
				if src.get("drive", false) and src["on"] and is_instance_valid(src["node"]):
					live += 1
					if live >= 2:
						return
			_drive_light = fx.light_source(_eng_node, _drive_offset, fac["engine"], 0.0, 0.0, 18.0, 0.0)
			_drive_light["drive"] = true
	else:
		_drive_left -= dt
		if _drive_left <= 0.0:
			_stop_drive_light()
			return
	var power := 2.0 * _drive_heat * smoothstep(0.0, _drive_cool_s, _drive_left)
	_drive_light["base"] = power * (fx.CALM_LIGHT_K if fx.reduce_flashing else 1.0)


func _build_trails(fx) -> void:
	var fields: Variant = _eng_rib_mat.get_shader_parameter("plume_fields") if _eng_rib_mat != null else null
	if fields == null:
		var thrust := SHIP_VIEW.THRUST
		fields = ATLAS_STOCK.fetch(thrust.drive_fields(faction),
			faction if faction in thrust.OWN_FIELDS else ATLAS_STOCK.COMMON_BUCKET)
	for nz in hull.nozzles:
		var mi := trail_instance(fx)
		mi.name = "fx_trail_%s" % id
		mi.top_level = true
		mi.hide()
		var mat := mi.material_override as ShaderMaterial
		var ember: Color = fac.damage_glow if faction == "eclipse" else Color(1.0, 0.5, 0.15)
		mat.set_shader_parameter("plume_fields", fields)
		mat.set_shader_parameter("trail_ember", Vector3(ember.r, ember.g, ember.b))
		var eng: Color = fac["engine"]
		mat.set_shader_parameter("eng", Vector3(eng.r, eng.g, eng.b))
		mat.set_shader_parameter("use_strip_taper", 1.0)
		var r: float = nz["r"]
		mat.set_shader_parameter("widths", Vector3(maxf(r * 1.25, 0.55), r * 0.18 * clampf(scale_k(), 0.7, 1.3), fx.rng.randf()))
		fx.add_child(mi)
		mi.global_transform = Transform3D.IDENTITY
		_trails.append({"mi": mi, "hist": [], "p": nz["p"], "d": nz.get("d", Vector3(-1, 0, 0)), "style": -1,
			"uniforms": TrailUniforms.new(), "anchored": false, "full": true, "head": Vector3.INF, "dir": Vector3.INF})


# The main warm-up also draws this exact mesh and shader format under its cover.
static func trail_instance(fx) -> MeshInstance3D:
	if _ship_trail_code.is_empty():
		_ship_trail_code = SH.ship_trail_code(TRAIL_PTS)
	var mi := MeshInstance3D.new()
	mi.mesh = POOLS.trail_strip(fx, TRAIL_PTS)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16384.0
	var mat: ShaderMaterial = fx.mat(_ship_trail_code, 1, "", "ship trail")
	mat.set_shader_parameter("life", TRAIL_LIFE)
	mi.material_override = mat
	return mi


# Call after the root snaps so the next FX step does not treat the jump as thrust.
func break_trails_at_teleport() -> void:
	for t in _trails:
		t["hist"].clear()
		(t["mi"] as MeshInstance3D).hide()
	_trails_has_hist = false
	_trails_seeded = false
	_trail_next_expire = -INF
	_trail_last_yaw = INF
	_last_pos = _motion_position()
	_moving = 0.0
	_was_moving = false


func _motion_position() -> Vector3:
	var pos := root.global_position
	if hull_pivot == null:
		var parent := root.get_parent_node_3d()
		pos -= parent.global_basis * _app_pos if parent != null else _app_pos
	return pos


func update(fx, dt: float) -> void:
	_pose_at = 0   # it is about to move
	if gone or death_fx_done or not is_instance_valid(root):
		if not is_instance_valid(root) and (not _recoil_jets.is_empty() or not _recoil_pool.is_empty()):
			_clear_recoil_jets()
		return
	if dead and has_meta("death_hidden"):
		_was_dead = true
		_update_hidden_death(fx)
		return
	if _was_dead and not dead:
		_hide_placeholder_engines()
	_was_dead = dead
	_step_rift_pose(fx.now)
	if not dead:
		if not hull.turrets.is_empty():
			if not hull.flank_sacs.is_empty():
				hull.step_flank_target(fx.now, xf().affine_inverse())
			hull.turret_step(fx.now)    # issue 560: each turret's node at its pose for the effect clock
		if not hull.doors.is_empty():
			hull.door_step(fx.now)      # issue 1543: each launch mouth's door lobes at their pose for the effect clock
	_update_damage_emitters(fx)
	if idle_on:
		_idle_step(fx)
	_list_step(dt)
	_react_step(fx, dt)
	_step_recoil_jets(dt)
	_power_step(fx)
	_status_step(fx)
	_burn.apply(fx, self, _burning, dt)
	_fold.step(fx, self)
	var pos := _motion_position()
	var moved = pos.distance_to(_last_pos) if _last_pos != Vector3.INF else 0.0
	_last_pos = pos
	_moving = maxf(_moving - dt, 0.0)
	if moved > 1e-4:
		_moving = 0.4
	# the drive glows full only while the ship thrusts (moving, or a burn G2 asks for with set_engine above cruise); a
	# parked ship keeps a dim pilot glow and a short, faint trail (Ryan, r12: engines glowed and trailed at rest)
	var want = 0.0 if dead else ((engine_level if absf(engine_level - 1.0) > 0.05 else 1.6) if _moving > 0.0 else (engine_level if engine_level > 1.05 else IDLE_GLOW * engine_level))
	# Issue 462, the tell: a dying big hull's drive flares once (fx_death sets the flare) and holds it for two frames,
	# then goes black fast.
	if dead and fx.now < float(get_meta("death_flare_until", -1.0)):
		want = _eng_cur
	# rise gently, drop fast: a burn's plume cuts off within about 0.1 s instead of fading over half a second (G2)
	_eng_cur = lerpf(_eng_cur, want, clampf(dt * (4.0 if want > _eng_cur else (30.0 if dead else 14.0)), 0.0, 1.0))
	# Like the wake, use this frame's motion. _moving holds on for 0.4 s after the stop.
	var burning: bool = engine_level > 1.05 or (moved > 1e-4 and engine_level > 0.35)
	if burning or not _drive_light.is_empty():
		_step_drive_light(fx, dt, burning)
	if _eng_mat != null:
		var g := clampf(_eng_cur, 0.0, 2.0)
		if fx.now < _stutter_until:
			# a heavy hit makes the drive stumble: the plume gutters and catches again
			var flick := 1.0 if fposmod(sin(fx.now * 37.0 + float(_seed)) * 43758.5, 1.0) > 0.45 else 0.0
			g *= 0.3 + 0.7 * maxf(flick, smoothstep(_stutter_until - 0.25, _stutter_until, fx.now))
		_write_engine_gate(fx, g)
	var moving_now: bool = _moving > 0.0 and not dead
	if moving_now and not _was_moving and sick_nozzle >= 0 and fx.now >= _cough_next:
		_cough(fx)
		if wounds_v2 and eng_tier >= 3:
			_stern_sparks(fx)
	_was_moving = moving_now
	_wound_step(fx)
	# issue 1581 (Nov 21 audit: rear trails lingered as skid marks while the retros braked): once the battle cuts the
	# drive cold in a flown move, the ribbon behind it shortens fast instead of hanging for its full life
	# Issue 4391 (Playtest 8 note 020): from the first frame at rest the leftover wake clears within half a second, faster still
	# once the hull has turned away from it. This goes by the hull's own motion, not _moving, which holds for 0.4 s for the
	# engine glow. Once only a parked ship's one hidden anchor sample is left (_trails_seeded) there is nothing to clear, so
	# the clock runs normally again. A dead ship's exhaust drains at its own pace.
	if not dead:
		if moved > 1e-4:
			if engine_level < 0.12:
				_trail_extra += dt * (TRAIL_COLD_AGE - 1.0)
		elif engine_level <= 1.05 and _trails_has_hist and not _trails_seeded:
			var turned: bool = is_finite(_trail_last_yaw) and absf(angle_difference(_trail_last_yaw, root.global_rotation.y)) > TRAIL_PIVOT
			_trail_extra += dt * (TRAIL_STOP_AGE * (2.0 if turned else 1.0) - 1.0)
	_update_trails(fx, moved > 1e-4)
	if _shield_mi != null:
		var resting := false
		if _cage and _rest_edge: resting = _rest_edge_step()
		_shield_mi.visible = fx.now < _shield_until or fx.now < _ion_until or resting
		_refract_step(fx)


# Dev only (VS_SHIELD_REST=edge, Neon's mid option for the slice sheet): while the ship is hovered or selected, a thin
# edge on its live sides (every side while the shield holds). Clear otherwise.
func _rest_edge_step() -> bool:
	var view := root as SHIP_VIEW
	var hot := 0.0
	if view != null and not dead and not gone and _shield_fraction != 0.0:
		hot = clampf(view.drop_hot, 0.0, 1.0)
	if absf(hot - _rest_shown) > 0.004 or (hot == 0.0) != (_rest_shown == 0.0):
		_rest_shown = hot
		_shield_mat.set_shader_parameter("rest_edge", hot)
		_shield_mat.set_shader_parameter("rest_sides", Vector4.ONE)
	return hot > 0.004


# Issue 3061 / 3323: the authored shield material the battle warm-up builds (fx.warmup), the one this setting draws.
# It wears a shielded faction that is on the board, so a battle without Sunward ships never loads the Sunward maps.
static func shield_warm_material(fx) -> ShaderMaterial:
	return CAGE.material(fx, _warm_shield_style(fx)) if CAGE.on() else CAGE.fitted_material(fx, 0)


# The refraction pass's material for the same warm-up (none where the setting never draws it).
static func shield_refract_warm_mats(fx) -> Array:
	return [CAGE.refract_material(fx, _warm_shield_style(fx))] if CAGE.refract_on(fx) else []


static func _warm_shield_style(fx) -> int:
	var on_board: Array = fx._roster_scope().get("factions", [])
	for i in CAGE.FACTIONS.size():
		if on_board.has(CAGE.FACTIONS[i]):
			return i
	return -1


# Issue 4149: the refraction pass copies the whole frame while anything draws it, so its node stays hidden except while a
# heavy hit is crossing the cage. The clock test comes first: a quiet ship costs one comparison. At most
# CAGE.REFRACT_SHIPS ships bend the view at once. A ship asks for its turn as a burst lands (an unbroken run of heavy
# hits) and hands it back as that burst ends, so a hit that is only booked holds nothing and each burst asks afresh.
func _refract_step(fx) -> void:
	if _refract_until < 0.0 or not is_instance_valid(_shield_refract_mi):
		return
	var ends := _refract_ends(fx.now)
	if ends > 0.0 and _shield_mi.visible and CAGE.refract_on(fx) and _claim_refract(fx, ends):
		_shield_refract_mi.visible = true
	else:
		_rest_refract(fx)
	if fx.now >= _refract_until:
		_refract_until = -1.0


# When the heavy hits crossing the cage now are over, or -1 with none on it (booked hits wait for their own time).
func _refract_ends(now: float) -> float:
	var ends := -1.0
	if now < _refract_until:
		var clock := Vector2(now, 0.0).x   # in 32 bits, as the hits are kept and the shader compares them
		for i in 6:
			var w: Vector4 = _hitw[i]
			var start: float = _hits[i].w
			if w.x >= CAGE.REFRACT_MIN and clock >= start:
				ends = maxf(ends, start + minf(w.y, CAGE.REFRACT_T))
	return ends if ends > now else -1.0


func _claim_refract(fx, ends: float) -> bool:
	var claims: Dictionary = fx.dstate.get_or_add("shield_refract", {})
	if fx.now >= float(claims.get(id, -1.0)):   # a new burst
		if fx.now < _refract_denied:
			_refract_denied = ends   # asked once per burst, so a bend never starts half way through its hit
			return false
		for other in claims.keys():
			if fx.now >= float(claims[other]):
				claims.erase(other)
		if claims.size() >= CAGE.REFRACT_SHIPS or (fx.director != null and not fx.director.lens_ok(root.global_position)):
			_refract_denied = ends
			return false
	claims[id] = ends
	return true


func _rest_refract(fx) -> void:
	if is_instance_valid(_shield_refract_mi):
		_shield_refract_mi.visible = false
	_release_refract(fx)


func _release_refract(fx) -> void:
	if fx != null and fx.dstate.has("shield_refract"):
		(fx.dstate["shield_refract"] as Dictionary).erase(id)


func stop_dead_drive(clock) -> void:
	engine_level = 0.0
	_eng_cur = 0.0
	remove_meta("death_flare_until")
	if clock != null:
		_write_engine_gate(clock, 0.0)


func _write_engine_gate(fx, gate: float) -> void:
	if _eng_mat == null:
		return
	var sunward: bool = faction == "sunward"
	var throat_gate := gate
	var rib_gate := gate
	var throat_burn := 0.0
	var length := 0.0
	var throttle := 0.0
	# Issue 3140: parked hulls across all 6 factions keep a recessed interior throat glow with ZERO external plume tail
	# and ZERO trailing embers; cruise smoothly ramps throat_burn to 1.0 and extends the main plume.
	# Issue 462 / death_retirement_check: preserve the two-frame death tell flare before cutting both gates dark.
	var death_flaring: bool = dead and fx.now < float(get_meta("death_flare_until", -1.0)) and gate > 0.001
	if dead and not death_flaring:
		throat_burn = 0.0
		throat_gate = 0.0
		rib_gate = 0.0
		length = 0.0
		throttle = 0.0
	elif sunward:
		var burn_u := clampf((_eng_cur - 0.30) / 0.90, 0.0, 1.0)
		throat_burn = burn_u
		throat_gate = 0.0 if gate <= 0.001 else (clampf(0.46 + gate * 0.85, 0.0, 1.6) if (not death_flaring and burn_u <= 0.001) else clampf(gate, 0.0, 2.0))
		rib_gate = gate * burn_u
		length = clampf((0.45 + 0.55 * _eng_cur) * burn_u, 0.0, 1.15)
		throttle = clampf((_eng_cur / 1.4) * burn_u, 0.0, 1.4)
	else:
		var burn_u := clampf((_eng_cur - 0.30) / 0.70, 0.0, 1.0)
		throat_burn = burn_u
		throat_gate = 0.0 if gate <= 0.001 else (clampf(0.46 + gate * 0.85, 0.0, 1.6) if (not death_flaring and burn_u <= 0.001) else clampf(gate, 0.0, 2.0))
		rib_gate = gate * burn_u
		length = clampf((0.5 + 0.5 * _eng_cur) * burn_u, 0.0, 1.15)
		throttle = clampf((_eng_cur / 1.4) * burn_u, 0.0, 1.4)
	if throat_gate != _eng_gate_written:
		_eng_gate_written = throat_gate
		_eng_mat.set_shader_parameter("gate", throat_gate)
	if rib_gate != _eng_rib_gate_written:
		_eng_rib_gate_written = rib_gate
		_eng_rib_mat.set_shader_parameter("gate", rib_gate)
	if throat_burn != _eng_throat_burn_written:
		_eng_throat_burn_written = throat_burn
		_eng_mat.set_shader_parameter("throat_burn", throat_burn)
	if length != _eng_length_written:
		_eng_length_written = length
		_eng_rib_mat.set_shader_parameter("lenk", length)
	if throttle != _eng_throttle_written:
		_eng_throttle_written = throttle
		_eng_rib_mat.set_shader_parameter("throttle_k", throttle)
	if _sick_mat != null:
		var sick_factor := sick_gate(fx.now, fx.reduce_flashing)
		var sick_throat_gate := throat_gate * sick_factor
		var sick_rib_gate := rib_gate * sick_factor
		if sick_throat_gate != _sick_gate_written:
			_sick_gate_written = sick_throat_gate
			_sick_mat.set_shader_parameter("gate", sick_throat_gate)
		if sick_rib_gate != _sick_rib_gate_written:
			_sick_rib_gate_written = sick_rib_gate
			_sick_rib_mat.set_shader_parameter("gate", sick_rib_gate)
		if throat_burn != _sick_throat_burn_written:
			_sick_throat_burn_written = throat_burn
			_sick_mat.set_shader_parameter("throat_burn", throat_burn)
		var sick_length := length * _sick_len
		if sick_length != _sick_length_written:
			_sick_length_written = sick_length
			_sick_rib_mat.set_shader_parameter("lenk", sick_length)
		var sick_throttle := throttle * sick_factor
		if sick_throttle != _sick_throttle_written:
			_sick_throttle_written = sick_throttle
			_sick_rib_mat.set_shader_parameter("throttle_k", sick_throttle)


func _update_hidden_death(fx) -> void:
	if not _death_draining:
		_death_draining = true
		_update_damage_emitters(fx)
		_status_step(fx)
		_wound_step(fx)
		_eng_cur = 0.0
		_write_engine_gate(fx, 0.0)
	# A shield collapse and world-space ribbons can outlast the last visible frame of the hull.
	var trails_on := _update_trails(fx, false)
	var shield_on := false
	if is_instance_valid(_shield_mi):
		shield_on = fx.now < _shield_until or fx.now < _ion_until
		_shield_mi.visible = shield_on
	_rest_refract(fx)   # the collapse plays out; a hull that is gone bends nothing
	death_fx_done = not trails_on and not shield_on


func _update_trails(fx, _moved: bool) -> bool:
	var _tclock: float = fx.now + _trail_extra   # the trails' clock (issue 1581)
	if _trails.is_empty():
		return false
	var visible_tail := false
	# issue 1586 (Neon on PR 1666): a torch death's over-flaring drive keeps its exhaust while the flare runs, from the
	# nozzles where the spiralling hull really is
	var flaring: bool = dead and not _death_draining and not death_big and fx.now < float(get_meta("death_flare_until", -1.0)) and has_meta("death_motion")
	var lvl := clampf(_eng_cur, 0.0, 2.0)
	var style: int = 1 if eng_soot else int(fac["trail"])
	# Let old exhaust cool in place, without sampling or anchoring to the pinched or hidden hull.
	var rift_pose: bool = _rift_start >= 0.0 and (_rift_in or fx.now >= _rift_start)
	var active_burn: bool = not rift_pose and (not dead or flaring) and lvl > 0.12 and not (_moving > 0.0 and engine_level < 0.12)
	var parked_hold := false
	if faction == "sunward" and not flaring and _moving <= 0.0 and engine_level <= 1.05:
		active_burn = false
	elif not flaring and not _moved and _moving <= 0.0 and engine_level <= 1.05 and lvl <= 0.35:
		# Issue 3140 / build_d_check: parked non-Sunward hulls seed at most 1 invisible destination anchor sample
		# (so Blink/warp restart works without a bridge) and never grow a visible 2-point parked trail.
		parked_hold = true
	if not active_burn and not _trails_has_hist:
		return false
	if parked_hold and _trails_seeded and _tclock < _trail_next_expire:
		return false
	var xfm := Transform3D.IDENTITY
	if active_burn:
		xfm = xf()
		if flaring:   # the same pose fx_death._small_pose gives the dying hull
			xfm = root.global_transform * (get_meta("death_motion") as Transform3D) * (get_meta("death_hull_motion", Transform3D.IDENTITY) as Transform3D)
	# Issue 4391: only a hull that moved this frame, or burns hard on the spot, lays exhaust. _moving holds for 0.4 s after the
	# last motion, and in that time the drive of a hull that had just braked to rest used to take hold of the old wake again: a
	# new streak from the nozzle back to the last burn.
	var laying: bool = active_burn and not parked_hold and (dead or _moved or engine_level > 1.05)
	# The wake keeps its full strength while the ship lays it (dead nozzles too) and behind a dying ship, else it fades out.
	var full := laying or dead
	var any_hist := false
	var all_one := true
	var min_t := INF
	for ti in _trails.size():
		var t: Dictionary = _trails[ti]
		var hist: Array = t["hist"]
		var changed := false
		# Each sample belongs to world space for its entire life. Turning, stopping
		# or throttling down never drags old exhaust along with the nozzle.
		# (issue 1581, OpenAI review F4: no fresh exhaust while the battle has the drive cold, even as the plume eases down)
		var start := Vector3.ZERO
		var anchored := laying and not dead_nozzles.has(ti)
		if active_burn:
			# Issue 2042 item 2: anchor the trail root directly to the live nozzle (no stern gap).
			start = xfm * (t["p"] as Vector3)
			var move := 0.0 if hist.is_empty() else (hist[0][0] as Vector3).distance_to(start)
			var can_sample: bool = hist.is_empty() if not laying else (hist.is_empty() or (move > 0.03 * fx.unit and (_tclock - float(hist[0][1]) >= 0.05 or move > 1.2 * fx.unit)))
			if can_sample:
				# A sick or dead nozzle still lays dim samples so the old ribbon fades through the gap.
				var lvl_t := 0.0
				if anchored:
					lvl_t = lvl * (sick_gate(fx.now, fx.reduce_flashing) if ti == sick_nozzle else 1.0)
					if _moved:   # a hull already turning on the spot is not on its burn heading any more
						_trail_last_yaw = root.global_rotation.y
				hist.push_front([start, _tclock, lvl_t])
				changed = true
		while not hist.is_empty() and (hist.size() > TRAIL_PTS or _tclock - float(hist.back()[1]) >= TRAIL_LIFE):
			hist.pop_back()
			changed = true
		if not hist.is_empty():
			any_hist = true
			min_t = minf(min_t, float(hist.back()[1]))
		if hist.size() != 1:
			all_one = false
		var mi: MeshInstance3D = t["mi"]
		mi.visible = hist.size() >= 2
		if not mi.visible:
			continue
		visible_tail = true
		var mat := mi.material_override as ShaderMaterial
		if changed or full != bool(t["full"]):
			t["full"] = full
			_trail_upload(mat, hist, t["uniforms"], full)
		mat.set_shader_parameter("trail_clock", _tclock)
		if anchored != bool(t["anchored"]):
			t["anchored"] = anchored
			mat.set_shader_parameter("anchor_head", float(anchored))
		if anchored:
			var back_dir := (xfm.basis * (t["d"] as Vector3)).normalized()
			if start != t["head"]:
				t["head"] = start
				mat.set_shader_parameter("head_world", start)
			if back_dir != t["dir"]:
				t["dir"] = back_dir
				mat.set_shader_parameter("head_dir", back_dir)
		if int(t["style"]) != style:
			t["style"] = style
			mat.set_shader_parameter("trail_style", float(style))
	_trails_has_hist = any_hist
	if not any_hist:
		_trail_last_yaw = INF
	_trails_seeded = parked_hold and not visible_tail and all_one
	_trail_next_expire = min_t + TRAIL_LIFE if any_hist else -INF
	return visible_tail


class TrailUniforms:
	var pts := PackedVector4Array()
	var levels := PackedFloat32Array()

	func _init() -> void:
		pts.resize(TRAIL_PTS)
		levels.resize(TRAIL_PTS)


# `anchored`: the ship is laying this wake, so every sample shows at the drive level it was laid with. Released, no sample
# outshines a newer one and the far end is dimmest, so the wake goes out from its tail toward the ship (issue 4391).
static func _trail_upload(mat: ShaderMaterial, hist: Array, data: TrailUniforms = null, anchored := true) -> void:
	if data == null:
		data = TrailUniforms.new()
	var count := mini(hist.size(), TRAIL_PTS)
	var cap_lvl := INF
	for i in count:
		var sample: Array = hist[i]
		var p: Vector3 = sample[0]
		data.pts[i] = Vector4(p.x, p.y, p.z, float(sample[1]))
		var lvl_s := 0.34 * clampf(float(sample[2]), 0.0, 1.5)
		if not anchored and count >= 2:
			var tail_t := float(i) / float(maxi(count - 1, 1))
			cap_lvl = minf(cap_lvl, lvl_s)   # capped before the fade, so the fade never compounds over a long wake
			lvl_s = cap_lvl * (1.0 - 0.65 * tail_t * tail_t)
		data.levels[i] = lvl_s
	mat.set_shader_parameter("pts", data.pts)
	mat.set_shader_parameter("levels", data.levels)
	mat.set_shader_parameter("count", count)


# ---------------------------------------------------------------- shields

# Ryan, Nov 18 (issue 1045): the fitted skin replaces the R297 egg default.
# Select the egg with rendering/effects/shield_shape="egg" or VS_SHIELD_SHAPE=egg.
static func _shield_shape() -> String:
	var shape := OS.get_environment("VS_SHIELD_SHAPE")
	return str(ProjectSettings.get_setting("rendering/effects/shield_shape", "fitted")) if shape.is_empty() else shape


func _build_shield(fx) -> void:
	var colour = fac.get("shield")
	if not (colour is Color):
		if not _warned_shield_factions.has(faction):
			_warned_shield_factions[faction] = true
			push_warning("FX shield requested for faction '%s' without a shield colour" % faction)
		shielded = false
		return
	var sc: Color = colour
	var shape := _shield_shape()
	# Issue 3061 (R554) / 3323 (6.9a): authored Blender shield atlases on both the cage and the fitted control.
	_cage = CAGE.on()
	_rest_edge = _cage and CAGE.rest_edge()
	var st: int = int(fac["shield_style"])
	_shield_mat = CAGE.material(fx, st) if _cage else CAGE.fitted_material(fx, st)
	var skin: Mesh = _shield_skin(fx) if shape == "fitted" else null
	if skin == null:
		var sph := SphereMesh.new()
		sph.radius = 1.0
		sph.height = 2.0
		sph.radial_segments = 64
		sph.rings = 32
		sph.material = _shield_mat
		skin = sph
	_shield_mat.set_shader_parameter("fitted_shape", _shield_tm != null)
	_shield_mat.set_shader_parameter("col", Vector3(sc.r, sc.g, sc.b) * 2.2)
	var contact := SH.shield_contact_color(faction, sc)
	_shield_mat.set_shader_parameter("contact_col", Vector3(contact.r, contact.g, contact.b) * 2.2)
	_shield_mat.set_shader_parameter("rad", hull.shield_radii())
	_shield_mat.set_shader_parameter("style", st)
	_fail_look = fail_look_setting()
	_fail_low = fail_low_setting()
	_shield_mat.set_shader_parameter("brk_look", _fail_look)
	_shield_mat.set_shader_parameter("brk_low", _fail_low)
	var se = fac.get("shield_edge")
	if se is Color:
		_shield_mat.set_shader_parameter("edge_mode", 1)
		_shield_mat.set_shader_parameter("edge_col", Vector3(se.r, se.g, se.b))
	elif se is String and se == "rainbow":
		_shield_mat.set_shader_parameter("edge_mode", 2)
	var hits = PackedVector4Array()
	var hw = PackedVector4Array()
	for i in 6:
		hits.append(Vector4(0, 0, 0, -100))
		hw.append(Vector4(0, 1, 1, 0))
	_hits = hits
	_hitw = hw
	_hitk = PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0, 1.0])
	_shield_mat.set_shader_parameter("hits", hits)
	_shield_mat.set_shader_parameter("hitw", hw)
	if _cage:
		_shield_mat.set_shader_parameter("hitk", _hitk)
		_shield_mat.set_shader_parameter("route_dirs", PackedVector3Array([hull.quad_dir(0), hull.quad_dir(1), hull.quad_dir(2), hull.quad_dir(3)]))
	_shield_mi = MeshInstance3D.new()
	_shield_mi.name = "fx_shield"
	_shield_mi.mesh = skin
	_shield_mi.material_override = _shield_mat
	_shield_mi.position = hull.shield_centre()
	_shield_mi.scale = Vector3.ONE if _shield_tm != null else hull.shield_radii()
	_shield_pose = _shield_mi.transform
	_shield_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shield_mi.visible = false
	if CAGE.refract_on(fx):
		_build_shield_refract(fx, st)
	_attach(_shield_mi, _shield_pose)


# A child of the cage's node, so the pose, the skin's frame, a dying hull's reparent and the freeing all carry over.
func _build_shield_refract(fx, style: int) -> void:
	_shield_refract_mat = CAGE.refract_material(fx, style)
	var shared := {"fitted_shape": _shield_tm != null, "rad": hull.shield_radii(), "style": style,
		"hits": _hits, "hitw": _hitw, "hitk": _hitk}
	for p in shared:
		_shield_refract_mat.set_shader_parameter(p, shared[p])
	_shield_refract_mi = MeshInstance3D.new()
	_shield_refract_mi.name = "fx_shield_refract"
	_shield_refract_mi.mesh = _shield_mi.mesh
	_shield_refract_mi.material_override = _shield_refract_mat
	_shield_refract_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shield_refract_mi.visible = false
	_shield_mi.add_child(_shield_refract_mi)


static func _prebake_expected_stamp(prebake_path: String, code: String) -> String:
	if prebake_path.begins_with("res://gen/"):
		var row: Dictionary = SHIP_VIEW.manifest().get("ships", {}).get(code, {})
		return str(row.get("src", ""))
	var mp := prebake_path.get_base_dir().get_base_dir().path_join("manifest.json")
	if not FileAccess.file_exists(mp):
		return ""
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(mp))
	if parsed is Dictionary:
		var ships = (parsed as Dictionary).get("ships", {})
		if ships is Dictionary and ships.get(code) is Dictionary:
			return str((ships[code] as Dictionary).get("src", ""))
	return ""


# Issue 4108 (Ship Pipeline V4): load offline pre-baked shield cage gen/shields/<code>.res directly
# when present and stamped for the exact hull source + cage shape, skipping hull triangle extraction,
# TriangleMesh build, and GDScript marching tetrahedra. Returns null to fall back seamlessly.
func _try_prebaked_shield(fx, view: SHIP_VIEW, visual: Node3D, bob: Vector3) -> ArrayMesh:
	var row := _prebaked_shield(view, visual)
	if row.is_empty():
		return null
	var key: String = row[0]
	var keys = fx.get("shield_keys") if fx != null else null
	if keys is Dictionary:
		(keys as Dictionary)[key] = key
	shield_from_prebake = true
	return _posed_skin(fx, key, row[1], bob)


# [cache key, arrays in the hull's own unbobbed frame], or empty when this hull has no pre-baked cage to use.
func _prebaked_shield(view: SHIP_VIEW, visual: Node3D) -> Array:
	if not _cage or SHIELD_CACHE.off or view == null or not view.a4 or view.hull_source != "ships" or view.hull_res.is_empty():
		return []
	if visual == null or visual.get_child_count() == 0:
		return []
	var inst0 := visual.get_child(0) as Node3D
	if inst0 == null:
		return []
	var has_mesh := false
	for m in meshes:
		if not is_instance_valid(m):
			continue
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if mi != inst0 and not inst0.is_ancestor_of(mi):
			return []
		has_mesh = true
	if not has_mesh:
		return []
	var prebake_path := SHIELD_CACHE.prebaked_path_for(view.hull_res, view.code)
	if prebake_path.is_empty():
		return []
	var expected_stamp := _prebake_expected_stamp(prebake_path, view.code)
	if expected_stamp.is_empty():
		return []
	var local_arrays := SHIELD_CACHE.read_prebaked(prebake_path, expected_stamp, CAGE.shape_tag(true))
	if local_arrays.is_empty():
		return []
	var inst_fallback := root.global_transform.affine_inverse() * inst0.global_transform if root.is_inside_tree() and inst0.is_inside_tree() else Transform3D.IDENTITY
	var inst_frame := cover_frame(inst0, inst_fallback, true)
	if inst_frame.basis.determinant() <= 0.0:
		return []
	var verts := inst_frame * (local_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	var src_norms := local_arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array
	var n_basis := inst_frame.basis.orthonormalized()
	var norms: PackedVector3Array
	if n_basis.is_equal_approx(Basis.IDENTITY):
		norms = src_norms
	else:
		norms = PackedVector3Array()
		norms.resize(src_norms.size())
		for ni in src_norms.size():
			norms[ni] = (n_basis * src_norms[ni]).normalized()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = local_arrays[Mesh.ARRAY_INDEX]
	return ["prebake|%s|%s|%s" % [view.code, expected_stamp.sha256_text().left(16), str(inst_frame)], arrays]


func _shield_skin(fx = null) -> ArrayMesh:
	shield_from_prebake = false
	var frames := {}
	var box := AABB()
	var view := root as SHIP_VIEW
	var visual: Node3D = view.hull if view != null else null
	var registered := is_instance_valid(_cover_visual)
	var bob := visual.position - view.hull_base if visual != null and not registered else Vector3.ZERO
	var prebaked := _try_prebaked_shield(fx, view, visual, bob)
	if prebaked != null:
		return prebaked
	for m in meshes:
		if not is_instance_valid(m): continue
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		# Compose local transforms to avoid roundoff from world position and facing.
		var frame := cover_frame(mi, root.global_transform.affine_inverse() * mi.global_transform, true)
		var bounds: AABB = frame * mi.mesh.get_aabb()
		box = bounds if frames.is_empty() else box.merge(bounds)
		frames[mi] = frame
	# Issue 1289: the skin's cache key needs every hull triangle (about 55 ms for A16 on the PC); the battle's effects keep
	# it per mesh set and frames (fx.shield_keys), so a later ship of the same hull skips the triangles when it is cached.
	var keys = fx.get("shield_keys") if fx != null else null
	var fkey := ""
	if keys is Dictionary:
		var parts := PackedStringArray()
		for mi in frames:
			parts.append("%d@%s" % [(mi as MeshInstance3D).mesh.get_instance_id(), str(frames[mi])])
		fkey = "|".join(parts)
		if _cage:
			fkey = CAGE.shape_tag() + "|" + fkey   # issue 3061: a cage and a fitted shell of one mesh set never share a key
	var key: String = (keys as Dictionary).get(fkey, "") if fkey != "" else ""
	if key == "" and fkey != "":
		key = _session_shield_keys.get(fkey, "")   # issue 3038: this mesh set's key from an earlier battle
	var faces := PackedVector3Array()
	var face_reader := func(mesh: Mesh, si: int) -> Array:
		return arrays_of(mesh as ArrayMesh, si, true) if mesh is ArrayMesh else mesh.surface_get_arrays(si)
	if key == "":
		var t_f := Time.get_ticks_usec()
		faces = HULL.faces_of(root, meshes, null, frames, face_reader)
		if faces.is_empty():
			return null
		key = SHIELD_CACHE.key_for(box, faces, CAGE.shape_tag(_cage))
		if fx != null: fx.pend("shield_key", t_f)
		if fkey != "":
			if _session_shield_keys.size() >= SESSION_KEY_LIMIT:
				_session_shield_keys.erase(_session_shield_keys.keys()[0])
			_session_shield_keys[fkey] = key
	if fkey != "":
		keys[fkey] = key   # Include session hits when parking this fleet's colliders.
	var arrays: Array = _shield_skin_arrays.get(key, [])
	if arrays.is_empty():
		arrays = SHIELD_CACHE.read_skin(key)
		if not arrays.is_empty():
			_remember_shield_skin(key, arrays)
		else:
			if faces.is_empty():
				faces = HULL.faces_of(root, meshes, null, frames, face_reader)
			if fx != null and (fx.defer_initial_cuts or bool(fx.get("async_shield_skins"))):
				fx.queue_shield_skin(self, key, box, faces, bob)
				return null
			arrays = _bake_shield_skin(box, faces, _cage)
			if arrays.is_empty():
				return null
			save_shield_skin(key, arrays)
	return _posed_skin(fx, key, arrays, bob)


# Issue 1289: the per-encounter pose cache avoids rebuilding the collider on arrival.
# Issue 3055: the stage instead keeps the collider in hull space so a different idle pose is still a hit.
func _posed_skin(fx, key: String, arrays: Array, bob: Vector3) -> ArrayMesh:
	var poses = fx.get("shield_poses") if fx != null else null
	if not poses is Dictionary:
		return _pose_shield_skin(arrays, bob)
	var offset := bob - hull.shield_centre()
	if not fx.stage_hull_stock:
		var pose_key := _shield_pose_key(key, offset)
		if poses.has(pose_key):
			var pose: Array = poses[pose_key]
			_shield_tm = pose[1]
			_shield_contacts = pose[2]
			_shield_contact_offset = Vector3.ZERO
			return pose[0]
		var pose_start := Time.get_ticks_usec()
		var posed := _pose_shield_skin(arrays, bob)
		if poses.size() >= 32:
			poses.erase(poses.keys()[0])
		poses[pose_key] = [posed, _shield_tm, _shield_contacts]
		fx.pend("shield_pose", pose_start)
		return posed
	var pk := [hull.code, key]
	var t0 := Time.get_ticks_usec()
	# Keep exactly the old render vertices, including their offset from the core for the shield shader.
	var skin := _translated_shield_skin(arrays, offset)
	if poses.has(pk):
		var e: Array = poses[pk]
		poses.erase(pk)
		poses[pk] = e
		_shield_tm = e[0]
		_shield_contacts = e[1]
	else:
		# The triangle collider and its ray samples only translate with bob. Cache them in hull space.
		_take_shield_solid(shield_solid_job(skin, arrays, offset, true))
		if poses.size() >= 32:
			poses.erase(poses.keys()[0])
		poses[pk] = [_shield_tm, _shield_contacts]
	_shield_contact_offset = offset
	fx.pend("shield_pose", t0)
	return skin


static func _remember_shield_skin(key: String, arrays: Array) -> void:
	if not _shield_skin_arrays.has(key) and _shield_skin_arrays.size() >= SHIELD_SKIN_CACHE_LIMIT:
		_shield_skin_arrays.erase(_shield_skin_arrays.keys()[0])
	_shield_skin_arrays[key] = arrays


static func save_shield_skin(key: String, arrays: Array) -> void:
	_remember_shield_skin(key, arrays)
	SHIELD_CACHE.write_skin(key, arrays)


func install_shield_skin(arrays: Array, bob: Vector3, fx = null, key := "") -> void:
	if not is_instance_valid(_shield_mi) or gone:
		return
	_shield_mi.mesh = _posed_skin(fx, key, arrays, bob) if key != "" else _pose_shield_skin(arrays, bob)
	_shield_mat.set_shader_parameter("fitted_shape", true)
	if is_instance_valid(_shield_refract_mi):
		_shield_refract_mi.mesh = _shield_mi.mesh
		_shield_refract_mat.set_shader_parameter("fitted_shape", true)
	var frame := _shield_mi.transform * _shield_pose.affine_inverse()
	_shield_pose = Transform3D(Basis.IDENTITY, hull.shield_centre())
	_shield_mi.transform = frame * _shield_pose


func _pose_shield_skin(arrays: Array, bob: Vector3) -> ArrayMesh:
	# The cache is in the unbobbed frame. Hits and the shader use coordinates
	# relative to the active core, just as they do for the egg.
	var skin := _translated_shield_skin(arrays, bob - hull.shield_centre())
	_shield_contact_offset = Vector3.ZERO
	_take_shield_solid(shield_solid_job(skin, arrays, bob - hull.shield_centre(), false))
	return skin


func _shield_pose_key(key: String, offset: Vector3) -> String:
	return "%s|%s|%.3f|%.3f|%.3f" % [key, hull.code, offset.x, offset.y, offset.z]


func _take_shield_solid(job: Dictionary) -> void:
	solve_shield_solid(job)
	_shield_tm = job["solid"]
	_shield_contacts = job["contacts"]


# Issue 4313: a posed skin's collider and contact maps as plain data, so a worker can solve them. The triangles come from
# the arrays in hand: Mesh.get_faces() read them back from the renderer and built a first triangle tree only to list them.
# stock: the kept stage's collider in hull space (issue 3055), moved back by the offset after the tree's own rounding.
static func shield_solid_job(skin: ArrayMesh, arrays: Array, offset: Vector3, stock: bool) -> Dictionary:
	var bounds := skin.get_aabb()
	if stock:
		bounds.position -= offset
	var indices: Variant = arrays[Mesh.ARRAY_INDEX]
	return {"vertices": arrays[Mesh.ARRAY_VERTEX], "normals": arrays[Mesh.ARRAY_NORMAL],
		"indices": indices if indices is PackedInt32Array else PackedInt32Array(range(arrays[Mesh.ARRAY_VERTEX].size())),
		"offset": offset, "stock": stock, "bounds": bounds}


static func solve_shield_job(i: int, jobs: Array[Dictionary]) -> void:
	solve_shield_solid(jobs[i])


# Runs on a worker too: it touches only its own job.
static func solve_shield_solid(job: Dictionary) -> void:
	var vertices: PackedVector3Array = job["vertices"]
	var normals: PackedVector3Array = job["normals"]
	var indices: PackedInt32Array = job["indices"]
	var offset: Vector3 = job["offset"]
	var stock: bool = job["stock"]
	var bounds: AABB = job["bounds"]
	var posed: PackedVector3Array = Transform3D(Basis.IDENTITY, offset) * vertices
	var faces := PackedVector3Array()
	faces.resize(indices.size())
	for i in indices.size():
		faces[i] = posed[indices[i]]
	var solid := TriangleMesh.new()
	solid.create_from_faces(faces)
	if stock:
		var rounded: PackedVector3Array = Transform3D(Basis.IDENTITY, -offset) * solid.get_faces()
		solid = TriangleMesh.new()
		solid.create_from_faces(rounded)
	job["solid"] = solid
	job["contacts"] = shield_contacts(solid, bounds, vertices if stock else posed, normals)


# Issue 4313: this ship's collider job for the encounter's pose cache, so the load cover can solve several on workers at
# once. Empty when the ordinary build has to do it: no pre-baked cage, the egg shield, or a pose already in the cache.
func shield_pose_job(fx) -> Dictionary:
	if not shield_later or not shielded or not is_instance_valid(root) or not fac.get("shield") is Color or _shield_shape() != "fitted":
		return {}
	_cage = CAGE.on()
	var view := root as SHIP_VIEW
	var visual: Node3D = view.hull if view != null else null
	var row := _prebaked_shield(view, visual)
	if row.is_empty():
		return {}
	var bob := visual.position - view.hull_base if not is_instance_valid(_cover_visual) else Vector3.ZERO
	var offset := bob - hull.shield_centre()
	var stock: bool = fx.stage_hull_stock
	var pose_key: Variant = [hull.code, row[0]] if stock else _shield_pose_key(row[0], offset)
	if fx.shield_poses.has(pose_key):
		return {}
	var skin := _translated_shield_skin(row[1], offset)
	var job := shield_solid_job(skin, row[1], offset, stock)
	job["pose_key"] = pose_key
	job["skin"] = skin
	return job


# The solved job as _posed_skin() keeps it.
static func shield_pose_row(job: Dictionary) -> Array:
	return [job["solid"], job["contacts"]] if job["stock"] else [job["skin"], job["solid"], job["contacts"]]


static func _translated_shield_skin(arrays: Array, offset: Vector3) -> ArrayMesh:
	var posed := arrays.duplicate()
	posed[Mesh.ARRAY_VERTEX] = Transform3D(Basis.IDENTITY, offset) * (posed[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	var skin := ArrayMesh.new()
	skin.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, posed)
	return skin


static func _bake_shield_skin(box: AABB, faces: PackedVector3Array, cage = null) -> Array:
	return SHIELD_CACHE.bake_shield_skin(box, faces, cage)


# cage: true bakes the issue 3061 cage, false the old fitted shell, null whichever the setting picks (CAGE.on()).
static func bake_shield_geometry(box: AABB, faces: PackedVector3Array, abort: DEATH.CutAbort = null, cage = null) -> Array:
	var abort_check: Callable = abort.cancelled if abort != null else Callable()
	return SHIELD_CACHE.bake_shield_geometry(box, faces, abort_check, cage)


static func finish_shield_geometry(arrays: Array) -> Array:
	return SHIELD_CACHE.finish_shield_geometry(arrays)


# Six small entry maps for the actual fitted skin, holes included (R303).
# Only the first surface from each direction is kept. Rays are bounded per
# shared pose, not per hull sample or shot, and holes leave empty cells.
static func shield_contacts(solid: TriangleMesh, bounds: AABB, vertices: PackedVector3Array, vertex_normals: PackedVector3Array) -> Array:
	var out := []
	# Typed locals: a worker runs this too, and an untyped operator is not safe there (issue 3499).
	var longest: float = bounds.size[bounds.get_longest_axis_index()]
	var spacing := longest / float(SHIELD_CONTACT_GRID)
	if spacing <= 0.0:
		return out
	for axis in 3:
		var u := (axis + 1) % 3
		var v := (axis + 2) % 3
		var size_u: float = bounds.size[u]
		var size_v: float = bounds.size[v]
		var low_u: float = bounds.position[u]
		var low_v: float = bounds.position[v]
		var low: float = bounds.position[axis]
		var high: float = bounds.end[axis]
		var nu := clampi(ceili(size_u / spacing), 5, SHIELD_CONTACT_GRID)
		var nv := clampi(ceili(size_v / spacing), 5, SHIELD_CONTACT_GRID)
		var cell := Vector2(size_u / nu, size_v / nv)
		for side in 2:
			var outward := Vector3.ZERO
			outward[axis] = 1.0 if side == 0 else -1.0
			var origin := bounds.get_center()
			origin[axis] = high + spacing if side == 0 else low - spacing
			var points := PackedVector3Array()
			var normals := PackedVector3Array()
			for i in nu:
				origin[u] = low_u + (float(i) + 0.5) * size_u / nu
				for j in nv:
					origin[v] = low_v + (float(j) + 0.5) * size_v / nv
					var h: Dictionary = solid.intersect_ray(origin, -outward)
					if not h.is_empty():
						var p: Vector3 = h["position"]
						points.append(p)
						var n: Vector3 = h["normal"]
						normals.append(n if n.dot(outward) >= 0.0 else -n)
			if points.is_empty() and not vertices.is_empty():
				# Very thin skins can fall between the grid cells. Keep a
				# point on the actual mesh rather than inventing an egg hit.
				var tip := 0
				for i in range(1, vertices.size()):
					if vertices[i].dot(outward) > vertices[tip].dot(outward):
						tip = i
				points.append(vertices[tip])
				normals.append(vertex_normals[tip] if tip < vertex_normals.size() else outward)
			out.append([points, normals, 0.35 * cell.length_squared()])
	return out


# Keep the entry on the shooter's side, close to the incoming line. In a hole
# or at grazing incidence, fall back to the closest rim in the entry map.
func sampled_shield_point(from_world: Vector3, hp: Dictionary) -> Dictionary:
	if _shield_contacts.is_empty():
		return shield_point(from_world, hp["p"], false)
	var frame := xf()
	var centre: Vector3 = hull.shield_centre()
	var source := frame.affine_inverse() * from_world - centre
	var aim: Vector3 = hp["p"] - centre
	var toward := (source - aim).normalized()
	if toward.is_zero_approx():
		toward = source.normalized() if not source.is_zero_approx() else Vector3.UP
	var abs_toward := toward.abs()
	var primary := abs_toward.max_axis_index()
	var strong := abs_toward[primary]
	var lp := Vector3.INF
	var n := Vector3.ZERO
	var best := INF
	var line_dist := INF
	var rim := Vector3.INF
	var rim_n := Vector3.ZERO
	var rim_dist := INF
	var rim_faces_shot := false
	for j in 3:
		var axis := (primary + j) % 3
		if absf(toward[axis]) < strong * 0.55:
			continue
		var entry: Array = _shield_contacts[axis * 2 + (0 if toward[axis] >= 0.0 else 1)]
		var points: PackedVector3Array = entry[0]
		var normals: PackedVector3Array = entry[1]
		for i in points.size():
			var p := points[i] + _shield_contact_offset
			var pn := normals[i]
			var delta := p - aim
			var depth := delta.dot(toward)
			var from_p := source - p
			var faces_shot := pn.dot(from_p) > 0.0
			if depth < 0.0 or not faces_shot or from_p.dot(toward) <= 0.0:
				if not lp.is_finite():
					var d2 := from_p.length_squared()
					if (faces_shot and not rim_faces_shot) or (faces_shot == rim_faces_shot and d2 < rim_dist):
						rim_dist = d2
						rim = p
						rim_n = pn
						rim_faces_shot = faces_shot
				continue
			var d2 := (delta - toward * depth).length_squared()
			var score := d2 - depth * 0.12
			if score < best:
				best = score
				line_dist = d2
				lp = p
				n = pn
		if j == 0 and line_dist <= float(entry[2]):
			break   # inside one primary grid cell, so no need to scan an oblique map
	if not lp.is_finite():
		lp = rim
		n = rim_n
	if not lp.is_finite():
		return shield_point(from_world, hp["p"], false)
	return _book_shield_contact(lp, n)


# Where a shot from `from_world` meets the bubble (world point and outward normal).
func shield_point(from_world: Vector3, aim_local := Vector3.INF, exact := true) -> Dictionary:
	var inv = xf().affine_inverse()
	var rad = hull.shield_radii()
	var o = (inv * from_world) - hull.shield_centre()
	var tgt = (aim_local - hull.shield_centre()) if aim_local != Vector3.INF else Vector3.ZERO
	var d = (tgt - o).normalized()
	if exact and _shield_tm != null:
		var local_o: Vector3 = o - _shield_contact_offset
		var hit := _shield_tm.intersect_ray(local_o, d)
		if hit.is_empty():
			# A ray at the centre can pass through a ring hole. Aim at real hull
			# instead; never return an invisible egg contact for a fitted skin.
			var nearest := Vector3.ZERO
			var best := INF
			for p in hull.sp:
				var q: Vector3 = p - hull.shield_centre()
				if q.distance_squared_to(o) < best:
					best = q.distance_squared_to(o)
					nearest = q
			d = (nearest - o).normalized()
			hit = _shield_tm.intersect_ray(local_o, d)
		if hit.is_empty():
			# Degenerate aim or an origin inside the skin: a mesh corner is still
			# on the visible surface. Keep its actual face normal.
			var faces := _shield_tm.get_faces()
			var best := INF
			for i in range(0, faces.size(), 3):
				for corner in 3:
					var p := faces[i + corner]
					if p.distance_squared_to(local_o) < best:
						best = p.distance_squared_to(local_o)
						hit = {"position": p, "normal": (faces[i+2] - faces[i]).cross(faces[i+1] - faces[i]).normalized()}
		if not hit.is_empty():
			var hp: Vector3 = hit["position"] + _shield_contact_offset
			var hn: Vector3 = hit["normal"]
			if hn.dot(d) > 0.0: hn = -hn
			return _book_shield_contact(hp, hn)
	# ray against the unit sphere in scaled space
	var os = o / rad
	var ds = (d / rad)
	var a = ds.dot(ds)
	var b = 2.0 * os.dot(ds)
	var cc = os.dot(os) - 1.0
	var disc = b * b - 4.0 * a * cc
	var lp: Vector3
	var near: float = (-b - sqrt(maxf(disc, 0.0))) / (2.0 * a) if a > 0.0 else -1.0
	var far: float = (-b + sqrt(maxf(disc, 0.0))) / (2.0 * a) if a > 0.0 else -1.0
	if disc < 0.0 or far < 0.0:
		# Find the nearest point on the aim line in unit-sphere space, then project it to the shell.
		var rim: Vector3 = os + ds * maxf(-b / (2.0 * a), 0.0) if a > 0.0 else os
		lp = (Vector3.UP if rim.is_zero_approx() else rim.normalized()) * rad
	else:
		lp = o + d * (near if near >= 0.0 else far)
	return _book_shield_contact(lp, (lp / (rad * rad)).normalized())


func _book_shield_contact(lp: Vector3, ln: Vector3) -> Dictionary:
	var contact := {"local": lp, "lp": lp + hull.shield_centre(), "ln": ln, "shield": true, "miss": false}
	WEAP._set_surface_contact_frame(contact, WEAP._contact_frame(self))
	return contact


func shield_hit(fx, local_p: Vector3, T: float, strength: float, spread: float, life := 0.6, fraction := -1.0) -> void:
	if _shield_mat == null:
		return
	# issue 1239 (F2.5): the shader has six ripple slots. Take a slot whose ripple has finished first, else the one that
	# started earliest, so focused fire (a lance books three) never wipes a ripple that is still to play
	var slot := -1
	var oldest := INF
	for i in 6:
		var w: Vector4 = _hitw[i]
		var h: Vector4 = _hits[i]
		if w.y <= 0.0 or h.w + w.y < fx.now:
			slot = i
			break
		if h.w < oldest:
			oldest = h.w
			slot = i
	_hit_i = slot
	_hits[_hit_i] = Vector4(local_p.x, local_p.y, local_p.z, T)
	var remaining := _shield_fraction if fraction < 0.0 else fraction
	var strained := remaining > 0.0 and remaining < 0.25
	_hitw[_hit_i] = Vector4(strength, life, spread * fx.unit, 1.0 if strained else 0.0)
	if _cage:
		_hitk[_hit_i] = clampf(remaining, 0.0, 1.0) if remaining >= 0.0 else 1.0
		_shield_mat.set_shader_parameter("hitk", _hitk)
	if strained:
		fx.later(T, func l_shield_sputter() -> void:
			if not dead and not gone and is_instance_valid(root) and fx.sound() != null:
				fx.sound().play("shield_sputter", {"pos": to_world(hull.shield_centre() + local_p)}))
	_shield_mat.set_shader_parameter("hits", _hits)
	_shield_mat.set_shader_parameter("hitw", _hitw)
	_shield_until = maxf(_shield_until, T + life + 0.05)
	if is_instance_valid(_shield_refract_mi):
		_shield_refract_mat.set_shader_parameter("hits", _hits)
		_shield_refract_mat.set_shader_parameter("hitw", _hitw)
		_shield_refract_mat.set_shader_parameter("hitk", _hitk)
		if strength >= CAGE.REFRACT_MIN:
			_refract_until = maxf(_refract_until, T + minf(life, CAGE.REFRACT_T))


# Issue 1078, R340 (Ryan picked it Nov 19 2026): the shield failure is the clean collapse, for every shielded ship of
# every faction and both shield shapes: one even flash, then one band closes from the far side into the breach, a knot
# and a flat ring of sparks. Dev comparison only: rendering/effects/shield_failure (or VS_SHIELD_FAILURE) = "today"
# (the old per-faction break) or "shear" (one connected crack network); rendering/effects/shield_failure_quality="low"
# (or VS_SHIELD_FAILURE_Q=low) gives the shear its cheaper crack network. Anything else plays the collapse.
const FAIL_LOOKS := ["today", "shear", "collapse"]


static func wounds_v2_setting() -> bool:
	return WOUNDS.v2()


# Issue 1741 (JOINT_C, Nov 23: a lime gas plume under the Chorus wound read as neon against R420): with Wounds V2 on,
# the Chorus's smoke, fume and vent gas take its wound accent (ochre over dark olive) in place of the bile lime of
# damage_glow, which stays for its lit glands and fire. Off, the old colour.
func chorus_gas(glow: Color) -> Color:
	if not wounds_v2:
		return glow
	return RUPTURE.light_colour(fac.get("interior", {}))


static func fail_look_setting() -> int:
	var v := OS.get_environment("VS_SHIELD_FAILURE")
	if v.is_empty():
		v = str(ProjectSettings.get_setting("rendering/effects/shield_failure", "collapse"))
	var i := FAIL_LOOKS.find(v)
	return i if i >= 0 else 2


static func fail_low_setting() -> bool:
	var v := OS.get_environment("VS_SHIELD_FAILURE_Q")
	if v.is_empty():
		v = str(ProjectSettings.get_setting("rendering/effects/shield_failure_quality", "high"))
	return v == "low"


# Issue 1239 (F2.1): where the shield gave way. hit_lp is the breaking hit's point on the shield in the shield's own
# frame (relative to hull.shield_centre(), as shield_point gives it); the failure aims there. Without one (a break no
# shot carries: an ion storm, a special, the benches) it aims at the middle of the struck quadrant, as before.
func _break_aim(quad: int, hit_lp: Vector3) -> Vector3:
	if hit_lp.is_finite() and hit_lp.length() > 1e-4:
		return hit_lp.normalized()
	return hull.quad_dir(quad)


# A fitted shield need not be convex. Keep the shot's contact when one is
# available, since the radial ray can hit another part of the same skin.
func _break_contact(fx, qd: Vector3, reach: float, hit_lp: Vector3) -> Dictionary:
	var contact := shield_point(to_world(hull.shield_centre() + qd * reach))
	if hit_lp.is_finite() and hit_lp.length() > 1e-4:
		contact["local"] = hit_lp
		contact["lp"] = hit_lp + hull.shield_centre()
		WEAP._refresh_surface_contact(self, contact)
	fx.space_shove(contact.p, contact.p, maxf(8.0, 12.0 * scale_k()))
	return contact


# Issue 4557: a shield or a hull third giving way stops the clock through the one gate every impact uses (fx_weapons.gd
# _hit_stop), and asks last. It waits behind each hit due by the next beat: the breaking shot's hull fire can land
# BREAK_HULL_BEAT later, and at the contact itself the hit's own stop is still in the queue when the battle calls the break.
# So a heavy hit spends its own longer stop, a shorter one is held for the break's 2 frames, and a hit with none leaves them
# to the break. `at` is when this break asks, `broke` when it gave way.
const BREAK_STOP := 2
static func _break_stop(fx, at: float, broke: float) -> void:
	var beat: float = broke + WEAP.BREAK_HULL_BEAT + 0.001
	var due := beat
	for row in fx._later:
		if float(row[0]) < due and (row[1] as Callable).get_method() in [&"l_surface_impact", &"l_hit_stop"]:
			due = row[0]
	if due < beat:
		fx._queue_later([due, func l_break_stop() -> void: _break_stop(fx, due, broke), fx._later_serial])
	elif at >= float(fx.dstate.get("pen_stop_at", -INF)) + WEAP.PEN_STOP_GAP:
		fx.dstate["pen_stop_at"] = at
		fx.hit_pause(at, BREAK_STOP)
	else:
		for pause in fx._pauses:   # only a stop that starts in this same frame still waits here
			pause[1] = maxi(pause[1], BREAK_STOP)


# Issue 4748: what a shield break asks of the camera by the hull's weight (craft, light, medium, heavy, capital): [punch, shake].
const BREAK_FEEL := [[0.004, 0.10], [0.006, 0.16], [0.008, 0.20], [0.010, 0.24], [0.012, 0.30]]


func shield_break(fx, quad: int, hit_lp := Vector3.INF) -> void:
	if _shield_mat == null:
		return
	# Playback can break the shield before the next rules view arrives.
	_shield_fraction = 0.0
	hit_power(fx, true)
	# Issue 4032: stripping the shield is a turning point: a 2-frame hit-stop and a small camera punch (every look).
	_break_stop(fx, fx.now, fx.now)
	fx.punch(fx.now, BREAK_FEEL[clampi(weight, 0, 4)][0], root.global_position)
	if _fail_look == 1:
		_break_shear(fx, quad, hit_lp)
		return
	if _fail_look == 2:
		_break_collapse(fx, quad, hit_lp)
		return
	var qd: Vector3 = _break_aim(quad, hit_lp)
	var T: float = fx.now
	_shield_mat.set_shader_parameter("brk_t", T)
	_shield_mat.set_shader_parameter("brk_dir", qd)
	_shield_until = maxf(_shield_until, T + 1.45)
	_shield_mat.set_shader_parameter("brk_win", 1.6)
	var rad = hull.shield_radii()
	var contact := _break_contact(fx, qd, rad.length() * 2.0, hit_lp)
	var lp: Vector3 = contact["local"]
	var wp: Vector3 = contact["p"]
	var wn: Vector3 = contact["n"]
	shield_hit(fx, lp, T, 1.0, rad.length() * 0.8 / fx.unit, 0.9, 0.0)
	var sc: Color = fac["shield"]
	var st: int = fac["shield_style"]
	var k = scale_k()
	var booked := _shield_flash(fx, wp, T, sc.lerp(Color.WHITE, 0.4), 9.0 * k, 8.0, 0.2, true)
	fx.light(wp + wn * 2.0, T, 0.6, 7.0, sc, 0, 0.0, booked)
	fx.shake(T, 0.18, wp)
	match st:
		0:
			# Authored Blender veil-break threads and shatter ring (RULEBOOK 6.9a, issue 3323).
			for i in 6:
				var at: float = T + i * 0.08
				fx.later(at, func l_veil_break() -> void:
					WEAP._refresh_surface_contact(self, contact)
					SHIELD_LAYER.break_sparks(fx, contact["p"], contact["n"], at, k, faction, 10, false, sc))
		2:
			# Corsair: sputtering patch breaks with authored Blender arcs and thread bursts.
			for j in 5:
				var at: float = T + j * 0.12 + fx.rng.randf() * 0.05
				var outward: Vector3 = (qd + fx.rdir() * 0.3).normalized()
				var patch := shield_point(to_world(hull.shield_centre() + outward * rad.length() * 2.0))
				fx.later(at, func l_patch_break() -> void:
					WEAP._refresh_surface_contact(self, patch)
					var p: Vector3 = patch["p"]
					var n: Vector3 = patch["n"]
					_shield_flash(fx, p, at, sc.lerp(Color(1, 0.6, 0.3), 0.4), 3.0 * k, 4.0, 0.1)
					SHIELD_LAYER.break_sparks(fx, p, n, at, k * 0.8, faction, 8, false, sc))
		1:
			SHIELD_LAYER.lattice_break(fx, wp, wn, T, k, sc)
		_:
			for i in 6:
				var at: float = T + i * 0.08
				fx.later(at, func l_shield_shard() -> void:
					WEAP._refresh_surface_contact(self, contact)
					var p: Vector3 = (contact["p"] as Vector3) + fx.rdir() * 2.5 * k
					var n: Vector3 = contact["n"]
					BOOK.draw(fx, "lw_impact_glints", p, n, at, 3.0 * k, 0.95, sc, 2.0, n * 2.0 * k, 1.0, 1.0, 5.0, self))
			SHIELD_LAYER.break_shock(fx, wp, wn, T, k, sc, 7.5 * k, 0.65, true, self)

# Issue 1078, shear: one crack network runs from the struck side over the whole field (the shader draws it, timed by
# how far each point is from the struck facing); sparks race along the surface with the front, so the failure reads as
# one connected tear, not scattered pops. Each faction keeps its colour and character (R163): the Navy throws lattice
# cells loose as the crack passes, the Hullbreakers' cracks stutter, the Glasswrights' glint.
const SHEAR_FRONT := 0.55   # seconds for the crack front to cross from the struck facing to the far side (shader too)


func _break_shear(fx, quad: int, hit_lp := Vector3.INF) -> void:
	var qd: Vector3 = _break_aim(quad, hit_lp)
	var T: float = fx.now
	_shield_mat.set_shader_parameter("brk_win", 1.6)
	_shield_mat.set_shader_parameter("brk_t", T)
	_shield_mat.set_shader_parameter("brk_dir", qd)
	_shield_until = maxf(_shield_until, T + 1.45)
	_brk_until = maxf(_brk_until, T + SHEAR_FRONT + 0.4)
	var rad = hull.shield_radii()
	var reach: float = rad.length() * 2.0
	var contact := _break_contact(fx, qd, reach, hit_lp)
	var lp: Vector3 = contact["local"]
	var wp: Vector3 = contact["p"]
	var wn: Vector3 = contact["n"]
	shield_hit(fx, lp, T, 1.0, rad.length() * 0.6 / fx.unit, 0.6, 0.0)
	var sc: Color = fac["shield"]
	var st: int = fac["shield_style"]
	var k = scale_k()
	var booked := _shield_flash(fx, wp, T, sc.lerp(Color.WHITE, 0.4), 8.0 * k, 8.0, 0.18, true)
	fx.light(wp + wn * 2.0, T, 0.7, 6.0, sc, 0, 0.0, booked)
	fx.shake(T, 0.16, wp)
	if st == 1:
		SHIELD_LAYER.lattice_break(fx, wp, wn, T, k, sc)
	# the front: points spread from the contact to the far side, each lit when the front reaches it
	var n := 16 if st != 1 else 12
	for i in n:
		var spread := lerpf(0.25, 2.6, float(i) / float(n - 1))
		var d: Vector3 = (qd + fx.rdir() * spread).normalized()
		var ti: float = T + (1.0 - d.dot(qd)) * 0.5 * SHEAR_FRONT
		var pi := shield_point(to_world(hull.shield_centre() + d * reach))
		var stut := 1.0 if st != 2 else (0.5 + 0.5 * float(i % 2))
		fx.later(ti, func l_shear_spark() -> void:
			WEAP._refresh_surface_contact(self, contact)
			WEAP._refresh_surface_contact(self, pi)
			var pw: Vector3 = pi["p"]
			var nw: Vector3 = pi["n"]
			var run := (pw - (contact["p"] as Vector3)).slide(nw).normalized()
			if run.is_zero_approx(): run = fx.rcone(nw, 1.5).slide(nw).normalized()
			var kind := "lw_impact_glints" if st == 3 else ("lw_impact_threads_rockets" if st == 2 else "lw_impact_threads_macro")
			BOOK.draw(fx, kind, pw, (run + nw * 0.25).normalized(), ti, 2.0 * k, 0.36, sc, 1.7 * stut, Vector3.ZERO, 1.0, 1.0, 4.0, self))
		if st == 3:
			fx.later(ti, func l_shear_shard() -> void:
				WEAP._refresh_surface_contact(self, contact)
				WEAP._refresh_surface_contact(self, pi)
				var pw: Vector3 = pi["p"]
				var nw: Vector3 = pi["n"]
				BOOK.draw(fx, "lw_impact_glints", pw, nw, ti, 2.2 * k, 0.85, sc, 1.8, nw * 1.5 * k, 1.0, 1.0, 4.0, self))

# Issue 1078, collapse: the cleaner failure. The field flashes once, evenly, then one bright band closes over it from the
# far side into the breach and the field pinches out there in a small knot and a flat ring of sparks. No crackle, no
# scattered pops; the faction still shows in colour and in the band's pattern.
# R358 (Ryan, Nov 20 2026, issue 1239 pace sheet): 75% slower than R340's first 0.70 s, so the band stays easy to see
const COLLAPSE_CLOSE := 1.225   # seconds until the band reaches the breach (shader: brk_close)
const COLLAPSE_TAIL := 0.25   # issue 1239: the knot's fade after the close (shader: exp(-kt * 5.0))


# Issue 1239 (Ryan, Nov 20: "close the shield collapse by like 50, 75 or 100% so it's slightly more visible"; he picked
# 75% slower, R358): the close time, for dev comparisons only. rendering/effects/shield_collapse_close (or
# VS_SHIELD_CLOSE), in seconds; the game look is COLLAPSE_CLOSE.
static func collapse_close_setting() -> float:
	var v := OS.get_environment("VS_SHIELD_CLOSE")
	if v.is_empty():
		v = str(ProjectSettings.get_setting("rendering/effects/shield_collapse_close", COLLAPSE_CLOSE))
	var c := float(v)
	return clampf(c, 0.3, 2.0) if c > 0.0 else COLLAPSE_CLOSE


func _break_collapse(fx, quad: int, hit_lp := Vector3.INF) -> void:
	var qd: Vector3 = _break_aim(quad, hit_lp)
	var T: float = fx.now
	var close := collapse_close_setting()
	_shield_mat.set_shader_parameter("brk_t", T)
	_shield_mat.set_shader_parameter("brk_dir", qd)
	_shield_mat.set_shader_parameter("brk_close", close)
	_shield_mat.set_shader_parameter("brk_win", maxf(1.6, close + 0.9))
	# Issue 3061 (Neon r1): the cage's break ends clean a few tenths after the close (the shader fades it by then)
	_shield_until = maxf(_shield_until, T + (close + 0.4 if _cage else maxf(1.45, close + 0.75)))
	_brk_until = maxf(_brk_until, T + close + COLLAPSE_TAIL)
	var rad = hull.shield_radii()
	var contact := _break_contact(fx, qd, rad.length() * 2.0, hit_lp)
	var lp: Vector3 = contact["local"]
	if hit_lp.is_finite() and hit_lp.length() > 1e-4:
		# the knot and its sparks sit where the shot struck, not where the radial ray met the skin (a fitted skin is not
		# convex, so the two can differ); keep contact["ln"] aligned to the actual outward shield normal at hit_lp.
		var hit_n: Vector3 = (hit_lp / (rad * rad)).normalized()
		if _shield_tm != null:
			var rh := _shield_tm.intersect_ray(hit_lp + hit_n * rad.length() * 0.5, -hit_n)
			if not rh.is_empty():
				var hn: Vector3 = rh["normal"]
				hit_n = -hn if hn.dot(hit_n) < 0.0 else hn
		contact["ln"] = hit_n
	WEAP._refresh_surface_contact(self, contact)
	var wp: Vector3 = contact["p"]
	var wn: Vector3 = contact["n"]
	shield_hit(fx, lp, T, 0.7, rad.length() * 0.3 / fx.unit, 0.5, 0.0)
	var sc: Color = fac["shield"]
	var k = scale_k()
	var booked := _shield_flash(fx, wp, T, sc.lerp(Color.WHITE, 0.12), 2.4 * k, 3.2, 0.14, true)
	fx.light(wp + wn * 2.0, T, 0.4, 4.0, sc, 0, 0.0, booked)
	fx.shake(T, BREAK_FEEL[clampi(weight, 0, 4)][1], wp)
	# the knot where the field closes, and its ring of sparks flat along the hull
	var Tk: float = T + close
	# the Glasswrights' pale field needs a bigger knot to read against their pale hulls (matches the shader's band)
	var gk: float = 1.5 if int(fac["shield_style"]) == 3 and not fx.reduce_flashing and not _cage else 1.0
	fx.later(Tk, func l_shield_knot() -> void:
		WEAP._refresh_surface_contact(self, contact)
		var p: Vector3 = contact["p"]
		var n: Vector3 = contact["n"]
		_shield_flash(fx, p, Tk, sc.lerp(Color.WHITE, 0.18), 2.2 * k * gk, 3.4, 0.12)
		fx.light(p + n * 1.5, Tk, 0.35, 5.0 * gk, sc, 0)
		# Compact additive faction-tinted shatter ring and sparks at the closing knot (RULEBOOK 6.9a, issue 3323 r2).
		SHIELD_LAYER.break_shock(fx, p, n, Tk, k * gk, sc, 2.8 * k * gk, 0.20, true, self)
		SHIELD_LAYER.break_sparks(fx, p, n, Tk, k * gk, faction, 12, false, sc)
		if not dead:   # issue 4748: the field closing is heard, unless the ship died first
			_cue(fx, "shield", p, 0.6, {"variant": faction, "rate": 0.72}))
	if _cage:
		_cage_break_bits(fx, qd, T, close)


# Issue 3061 (R554) / 3323 (6.9a): each faction's break throws its own authored Blender pieces as the closing band
# reaches them (the shader times the same band: 0.08 + (1 - dist) * (close - 0.08) seconds).
# Meridian shatters only at the knot. Glasswright prism glints shed, Sunward veil threads flare, Hullbreaker
# patches sputter red arcs.
func _cage_break_bits(fx, qd: Vector3, T: float, close: float) -> void:
	var st: int = int(fac["shield_style"])
	if st == 1:
		return  # The collapse knot owns the single Meridian shatter.
	var sc: Color = fac["shield"]
	var k = scale_k()
	var reach: float = hull.shield_radii().length() * 2.0
	var count := 14
	for i in count:
		var d: Vector3 = (-qd + fx.rdir() * lerpf(0.4, 2.2, float(i) / float(count - 1))).normalized()
		var dist := (1.0 - d.dot(qd)) * 0.5
		if dist < 0.08:
			continue   # the knot covers the breach itself
		var at: float = T + 0.08 + (1.0 - dist) * (close - 0.08)
		var pi := shield_point(to_world(hull.shield_centre() + d * reach))
		fx.later(at, func l_cage_bit() -> void: _cage_bit(fx, st, sc, k, pi, at))


func _cage_bit(fx, st: int, sc: Color, k: float, pi: Dictionary, at: float) -> void:
	if gone:
		return
	WEAP._refresh_surface_contact(self, pi)
	var p: Vector3 = pi["p"]
	var n: Vector3 = pi["n"]
	var calm := 0.65 if fx.reduce_flashing else 1.0
	match st:
		3:
			# Prism slivers: authored Blender glints in the cascade's three hues (no white dots, no straight-line sparks)
			for j in 3:
				var tint: Color = [Color(1.0, 0.22, 0.3), Color(0.25, 1.0, 0.5), Color(0.3, 0.45, 1.0)][j]
				var axis: Vector3 = (fx.rcone(n, 1.1).slide(n) + n * 0.35).normalized()
				SHIELD_LAYER.draw_emissive(fx, "lw_impact_glints", p + fx.rdir() * 0.5 * k, axis, at + j * 0.03,
					1.8 * k, 0.34, tint, 1.5 * calm, Vector3.ZERO, 1.0, 1.0, 4.0, self)
		0:
			var axis: Vector3 = (fx.rcone(n, 1.2).slide(n) + n * 0.25).normalized()
			SHIELD_LAYER.draw_emissive(fx, "lw_impact_threads_macro", p, axis, at, 2.0 * k, 0.36, sc.lerp(Color.WHITE, 0.18),
				1.5 * calm, Vector3.ZERO, 1.0, 1.0, 4.0, self)
		_:
			var axis: Vector3 = (fx.rcone(n, 1.0) + n * 0.2).normalized()
			SHIELD_LAYER.draw_emissive(fx, "lw_impact_threads_rockets", p, axis, at, 2.0 * k, 0.34, sc,
				1.6 * calm, Vector3.ZERO, 1.0, 1.0, 4.0, self)
			SHIELD_LAYER.draw_emissive(fx, "lw_shield_arc_gauss", p, n, at + 0.04, 1.5 * k, 0.26,
				sc.lerp(Color(1.0, 0.55, 0.2), 0.30), 1.3 * calm, Vector3.ZERO, 0.9, 1.0, 4.0, self)


# Match pop's comfort booking and soft fallback using additive authored Blender flipbook (RULEBOOK 6.9a, issue 3323 r2).
func _shield_flash(fx, p: Vector3, T: float, col: Color, size: float, intensity: float, life: float, hero := false) -> bool:
	var booked: bool = fx.flash_at(p, T, size, SH.flash_sprite_floor(0, 0.0), life, false, hero)
	if booked:
		SHIELD_LAYER.draw_emissive(fx, "lw_muzzle_pop", p, Vector3.UP, T, size, life, col, intensity * 0.65,
			Vector3.ZERO, 1.0, 0.0, SH.flash_sprite_floor(0, 0.0), self, 0.0 if not fx.reduce_flashing else 1.0)
	else:
		SHIELD_LAYER.draw_emissive(fx, "lw_muzzle_pop", p, Vector3.UP, T, size, maxf(life * 2.5, 0.4), col,
			minf(intensity, 3.0) * 0.35, Vector3.ZERO, 0.85, 0.0, 0.0, self, 1.0)
	return booked


func _regen(fx) -> void:
	if _shield_mat == null:
		return
	_shield_mat.set_shader_parameter("regen_t", fx.now)
	_shield_until = maxf(_shield_until, fx.now + 1.05)


# ---------------------------------------------------------------- hit reaction (R50)

# How much a ship of this weight resists a shove (craft, light, medium, heavy, capital): capital ships barely move.
const REACT_MASS := [0.6, 1.0, 2.2, 5.0, 12.0]
# The weighty reaction (r4 review; Ryan: no cartoon push back). A hit does not spring the ship out and back. It plays in
# three beats, all slower for heavier hulls:
#   1. onset: the kick lands on the first frame (issue 4032: a frigate snaps, a capital hull's mass soaks it up over
#      about four frames) while a shudder rings through the structure (lower and longer in big hulls);
#   2. arrest: after a short delay the attitude thrusters fire and brake the spin and the slide at a steady rate (a
#      visible burn, not an exponential ease): REACT_ARREST seconds for the biggest hit of the moment;
#   3. recovery: once stopped, the helm brings the ship back level and onto its hex, slowly and without overshoot
#      (critically damped at REACT_RECOVER rad/s).
const REACT_ONSET := [0.012, 0.018, 0.028, 0.042, 0.06]
const REACT_ARREST := [0.35, 0.5, 0.7, 0.95, 1.2]
const REACT_RECOVER := [3.6, 3.0, 2.4, 1.9, 1.5]
const REACT_SHUDDER_HZ := [6.0, 5.5, 5.0, 4.25, 3.5]
const REACT_SHUDDER_T := 0.22 / 3.0  # 95% of the tremor is gone after 0.22 effect seconds
var _kick_v := Vector3.ZERO     # angular kick still to be delivered (onset)
var _kick_p := Vector3.ZERO     # drift kick still to be delivered
var _brk := Vector3.ZERO        # thrusters' braking rate per axis (rad/s2)
var _brk_p := 0.0               # ... and for the slide (units/s2)
var _brk_at := 0.0              # when the thrusters start braking
var react_clock := 0.0          # seconds of reaction integrated so far (issue 1467: the frame-rate check reads it)
const REACT_SHUDDER_K := 0.006  # issue 4032: radians of tremor per unit of (capped) mass-scaled impulse (was 0.0035)
const SECTION_BREAK_IMPULSE := 4.0   # a hull third blowing out: about a torpedo's shove, from inside


func _remember_hull_hit(p: Vector3, n: Vector3) -> void:
	_last_hull_hit = {"p": p, "n": n}
	_section_hits[hull.section_of(p.x)] = _last_hull_hit


# A hit's physical reaction. impulse: the weapon's momentum (fx_weapons.REACT_IMPULSE: torpedoes and rams shove,
# shells and slugs kick, lances and ions barely at all); lp, ldir: hit point and shot direction in the ship frame.
# ring (issue 4032): the structural shudder's strength in the same units, so a beam can ring the hull without shoving
# it (negative: the impulse). Reduce motion keeps a faint ring and drops the kick and the drift.
func hit_react(fx, impulse: float, lp: Vector3, ldir: Vector3, source := "hull", ring := -1.0) -> void:
	if dead or gone or (impulse <= 0.0 and ring <= 0.0):
		return
	# Issue 462: where the last hit landed (hull space), so a death can open its tear from the side that was hit.
	if source != "recoil":
		set_meta("last_hit", [lp, ldir, fx.now])
	if source == "hull" and hull != null and not squadron:
		# A breaking shield also gets a hull kick. Only accept a contact on the plating in that case.
		# A subsequent weapon mark supplies the exact surface normal even for a grazing shot.
		var outward := -ldir.normalized()
		if not shielded:
			_remember_hull_hit(lp, outward)
		elif _shield_mat != null and hull.tm != null and not outward.is_zero_approx():
			# Until a deferred shield is built only add_mark can confirm penetration.
			var delta := outward * (hull.L * 0.0001)
			var face := hull.tm.intersect_segment(lp + delta, lp - delta)
			if not face.is_empty():
				var normal: Vector3 = face["normal"]
				_remember_hull_hit(lp, -normal if normal.dot(outward) < 0.0 else normal)
	var wi := clampi(weight, 0, 4)
	var m: float = REACT_MASS[wi]
	var calm: bool = fx.get("reduce_motion") == true or _reduce_motion()
	# The structure rings lower on heavier hulls (R412: a low tremor, never a buzz), and a capital shudders deeper than
	# its kick (its mass soaks the shove, not the tremor).
	var shud := minf(maxf(ring, impulse) / pow(m, 0.35), 4.0) * REACT_SHUDDER_K * (0.3 if calm else 1.0)
	_shud = maxf(_shudder_at(fx.now), shud)
	_shud_t = fx.now
	_reacting = true
	if calm or impulse <= 0.0:
		return
	_show_rcs = _show_rcs or source in ["hull", "section"]
	var L: float = maxf(hull.L, 1.0)
	var d := ldir.normalized()
	var r: Vector3 = (lp - hull.c) / L
	# the angular kick: torque from where the hit lands, about the ship's own axes (x roll, y yaw, z pitch)
	# The roll axis sits below mid-hull. Nearby shots on either side of the midline share the same heel.
	r.y += maxf(hull.H / L, 0.05) * 0.35
	var tq := r.cross(d)
	# turning inertia grows faster than mass (a long hull resists spin more than it resists a shove)
	var dv := Vector3(tq.x * 2.4, tq.y * 0.8, tq.z * 1.2) * impulse * 0.25 / pow(m, 1.25)
	var dp := d * impulse * L * 0.0095 / m
	if wi >= 3 or death_tier == "capital":
		dp *= 0.5
	_kick_v += dv
	_kick_p += dp
	# the thrusters brake whatever the ship will be doing once the kick is in, over REACT_ARREST seconds
	var t_ar: float = REACT_ARREST[wi]
	var v_after := _rv + _kick_v
	_brk = Vector3(maxf(_brk.x, absf(v_after.x) / t_ar), maxf(_brk.y, absf(v_after.y) / t_ar), maxf(_brk.z, absf(v_after.z) / t_ar))
	_brk_p = maxf(_brk_p, (_pv + _kick_p).length() / (t_ar * 1.3))
	_brk_at = fx.now + REACT_ONSET[wi] + 0.05


# Issue 4951: one absolute-clock stroke. World-space muzzles were booked in the
# starting pose, so finish the lean before ignition and stay there through the salvo.
class FireBrace:
	var start: float
	var lock_at: float
	var last: float
	var peak: float
	var release: float
	var settle: float
	var overshoot: float
	var initial := Transform3D.IDENTITY
	var lean := Transform3D.IDENTITY
	var kick := Transform3D.IDENTITY
	var returning := false

	# Absolute session times can make smoothstep treat both endpoints as equal.
	func _ramp(a: float, b: float, t: float) -> float:
		return smoothstep(0.0, 1.0, clampf((t - a) / (b - a), 0.0, 1.0)) if b > a else 0.0

	func at(t: float) -> Transform3D:
		if t < lock_at:
			if returning:
				return lean.interpolate_with(initial, _ramp(start, lock_at, t))
			var apex := lerpf(start, lock_at, 0.74)
			var amount := _ramp(start, apex, t) * (1.0 - _ramp(apex, lock_at, t))
			return initial.interpolate_with(lean, amount)
		if t <= last:
			return initial
		if t < peak:
			return initial.interpolate_with(kick, _ramp(last, peak, t))
		if t <= release:
			return kick
		var u := (t - release) / settle
		var stroke: float
		if overshoot == 0.0:
			# Ease the remaining fraction down to zero over the full settle time.
			stroke = smoothstep(0.0, 1.0, 1.0 - u)
		else:
			stroke = lerpf(1.0, -overshoot, _ramp(0.0, 0.74, u)) + overshoot * _ramp(0.74, 1.0, u)
		return Transform3D(Basis.IDENTITY, kick.origin * stroke)


var _brace: FireBrace


# A follow-up can be booked even before the first gun finishes leaning.
# Project fixed shots onto the shared firing pose without moving the pivot.
func lock_muzzles(t: float, mounts: Array) -> void:
	if _brace == null or t >= _brace.lock_at or not is_instance_valid(hull_pivot):
		return
	var pose := _brace.at(t)
	if pose.is_equal_approx(_brace.initial):
		return
	var angles := hull_pivot.rotation - pose.basis.get_euler() + _brace.initial.basis.get_euler()
	var locked := Transform3D(Basis.from_euler(angles) * Basis.from_scale(hull_pivot.scale),
			hull_pivot.position - pose.origin + _brace.initial.origin)
	var delta := root.global_transform * locked * hull_pivot.global_transform.affine_inverse()
	for mount: Dictionary in mounts:
		mount.p = delta * (mount.p as Vector3)
		if (mount.get("aim_from", Vector3.INF) as Vector3).is_finite():
			mount.aim_from = delta * (mount.aim_from as Vector3)
		for key: String in ["n", "f", "mouth_forward"]:
			if mount.has(key):
				mount[key] = (delta.basis * (mount[key] as Vector3)).normalized()


func brace_volley(fx, line: Vector3, first: float, last: float, beam_end: float, guided: bool, light: bool, kick_scale: float) -> void:
	if not is_instance_valid(hull_pivot) or dead or gone or fx.reduce_motion or _reduce_motion():
		return
	if is_instance_valid(_view):
		_view.hold_move_pose(last)
	if kick_scale <= 0.0:
		return
	var dir := root.global_basis.inverse() * line
	dir.y = 0.0
	if dir.is_zero_approx():
		return
	dir = dir.normalized()
	var profile: Dictionary = SHIP_VIEW.THRUST.POSE.get(FactionIds.canon(faction), SHIP_VIEW.THRUST.POSE.sunward)
	var two_hex := HT.two_hex(hull.fx_class)
	var capital: bool = weight >= 3 or two_hex or death_tier == "capital"
	var stroke := 0.006 if light else (0.015 if two_hex else 0.025)
	var b := FireBrace.new()
	b.start = fx.now
	b.initial = _brace.at(b.start) if _brace != null else Transform3D.IDENTITY
	b.lean = b.initial
	if not light:
		var heel := clampf(1.25 * float(profile.lean), 1.0, 1.2 if capital else 1.5)
		b.lean = Transform3D(Basis(Vector3.UP.cross(dir), deg_to_rad(heel)), dir * hull.L * 0.01 * float(profile.lean))
	b.kick.origin = -dir * hull.L * stroke * kick_scale
	# Leave a clear frame for the shell flash. Beam charge follows the live muzzle.
	b.lock_at = maxf(b.start, first - (0.0 if beam_end > 0.0 else 0.021))
	b.last = last
	var rise := 0.09 if guided else 1.0 / 15.0
	# The kick starts strictly after the last shot. A paced follow-up through
	# that instant shares the original muzzle lock and the largest stroke.
	if _brace != null and b.start <= _brace.last:
		b.lock_at = minf(b.lock_at, _brace.lock_at)
		b.last = maxf(b.last, _brace.last)
		beam_end = maxf(beam_end, _brace.release)
		if _brace.kick.origin.length_squared() >= b.kick.origin.length_squared():
			b.lean = _brace.lean
			b.kick = _brace.kick
			rise = _brace.peak - _brace.last
		if b.start < _brace.lock_at and (b.start > _brace.start or _brace.returning):
			# Ease out of an interrupted lean without winding up a second time.
			b.returning = true
			b.lean = b.initial
			b.initial = _brace.initial
	b.peak = b.last + rise
	b.release = maxf(b.peak, beam_end)
	var duration := 0.4 if weight <= 1 else (0.65 if weight == 2 else 0.9)
	b.settle = clampf(duration * float(profile.settle), 0.4, 0.9)
	b.overshoot = float(profile.overshoot)
	_brace = b


func _apply_pivot(fx, angles: Vector3) -> void:
	var offset := _pd + _rift_offset
	if _brace != null:
		if dead or fx.reduce_motion or _reduce_motion() or fx.now >= _brace.release + _brace.settle:
			_brace = null
		else:
			var pose := _brace.at(fx.now)
			angles += pose.basis.get_euler()
			offset += pose.origin
	hull_pivot.rotation = angles + Vector3(_list, 0.0, 0.0)
	hull_pivot.position = offset
	_pose_at = 0


static func _brake(v: float, b: float, h: float) -> float:
	if absf(v) <= b * h:
		return 0.0
	return v - signf(v) * b * h


func _react_step(fx, dt: float) -> void:
	if not _reacting:
		if _brace != null:
			_apply_pivot(fx, Vector3.ZERO)
		return
	var wi := clampi(weight, 0, 4)
	# Issue 1467: integrate the whole frame in steps of at most 1/30 s, each on its own clock, so a slow frame keeps
	# the same recoil timeline as a fast one (one step at 30 fps and above; a 15 fps frame takes two).
	var steps := clampi(ceili(dt * 30.0 - 1e-6), 1, 8)
	var h := minf(dt, 8.0 / 30.0) / float(steps)
	for si in steps:
		_react_integrate(fx.now - h * float(steps - 1 - si), h, wi)
	_react_apply(fx, wi)


func _react_integrate(t: float, h: float, wi: int) -> void:
	react_clock += h
	# 1. onset: deliver the kick over REACT_ONSET (about 95% of it inside that time)
	var f := 1.0 - exp(-h * 3.0 / float(REACT_ONSET[wi]))
	_rv += _kick_v * f
	_kick_v *= 1.0 - f
	_pv += _kick_p * f
	_kick_p *= 1.0 - f
	var wr: float = REACT_RECOVER[wi]
	if t >= _brk_at:
		# 2. arrest: a steady thruster burn against the spin and the slide, per axis
		var ax := [0, 1, 2]
		for k in ax:
			if _brk[k] > 0.0:
				_rv[k] = _brake(_rv[k], _brk[k], h)
				if _rv[k] == 0.0 and _kick_v.length() < 1e-4:
					_brk[k] = 0.0
			else:
				# 3. recovery: back to level, critically damped (no overshoot, no bounce)
				_rv[k] += (-_ra[k] * wr * wr - _rv[k] * 2.0 * wr) * h
		if _brk_p > 0.0:
			var sp := _pv.length()
			if sp <= _brk_p * h:
				_pv = Vector3.ZERO
				if _kick_p.length() < 1e-4:
					_brk_p = 0.0
			else:
				_pv -= _pv / sp * _brk_p * h
		else:
			# Exact critically damped return keeps the drift smooth across frame rates.
			var slope := _pv + _pd * wr
			var decay := exp(-wr * h)
			_pd = (_pd + slope * h) * decay
			_pv = (_pv - slope * (wr * h)) * decay
			_ra += _rv * h
			return
	_ra += _rv * h
	_pd += _pv * h


func _shudder_at(t: float) -> float:
	return _shud * exp(-maxf(t - _shud_t, 0.0) / REACT_SHUDDER_T)


func _react_apply(fx, wi: int) -> void:
	var age: float = fx.now - _shud_t
	var sh := _shudder_at(fx.now)
	var phase: float = age * TAU * REACT_SHUDDER_HZ[wi]
	var angles := _ra + Vector3(sh * sin(phase + 1.3), 0.0, sh * 0.7 * sin(phase))
	var idle := _kick_v.length() < 1e-4 and _kick_p.length() < hull.L * 1e-5 and _brk == Vector3.ZERO and _brk_p == 0.0
	if idle and _ra.length() < 6e-4 and _rv.length() < 1e-3 and _pd.length() < hull.L * 3e-4 and _pv.length() < hull.L * 3e-4 and sh < 1e-4:
		angles = Vector3.ZERO
		_ra = Vector3.ZERO
		_rv = Vector3.ZERO
		_pd = Vector3.ZERO
		_pv = Vector3.ZERO
		_shud = 0.0
		_reacting = false
		_show_rcs = false
	if hull_pivot != null:
		_apply_pivot(fx, angles)
	else:
		# Bare hulls use the root. Subtract the applied yaw to keep their drift in the base heading.
		var base_yaw := root.rotation.y - _app_yaw
		var want_pos := Basis(Vector3.UP, base_yaw) * _pd
		root.position += want_pos - _app_pos
		root.rotation = angles + Vector3(_list, base_yaw, 0.0)
		_app_pos = want_pos
		_app_yaw = angles.y
	if _show_rcs:
		_rcs(fx)


static func _cmp_rcs_row(a: Array, b: Array) -> bool:
	return float(a[0]) < float(b[0])


# Issue 4391 (Playtest 8 note 020): the recoil candidates of a hull with modeled vents are those vents, each scored on the
# thrust it really gives. Aiming from the box corners asked for vents most hulls do not have (D21_23 has none forward,
# D9_23 none on its back), and those corrections were skipped. Rows are [score, vent, thrust], best first. Empty for an
# older hull and for a malformed export, whose corner aims below still fail and are counted.
# Issue 4928 (G4-1): cache parsed static vent levers and last sorted rows when recoil state is unchanged.
func _rcs_vents() -> Array:
	if not bool(hull.rcs_mouths_authored): return []
	var pts: Array = hull.points.get("rcs", [])
	var key := [hull.c, hull.L, pts.size()]
	if not is_same(pts, _rcs_vent_pts) or key != _rcs_vent_key:
		_rcs_vent_pts = pts; _rcs_vent_key = key; _rcs_vent_specs.clear(); _rcs_last_state.clear()
		var mid: Vector3 = hull.c; var L: float = hull.L
		for pt: Dictionary in pts:
			var mn: Vector3 = hull._valid_rcs_dir(pt)
			if mn != Vector3.ZERO:
				var p: Vector3 = pt["p"]; var t := -mn
				_rcs_vent_specs.append([((p - mid) / L).cross(t), p, t])
	if _rcs_vent_specs.is_empty(): return []
	var state := [_rv, _pv]
	if state == _rcs_last_state: return _rcs_sorted_rows.duplicate()
	_rcs_last_state = state
	var L: float = hull.L; var rows: Array = []; rows.resize(_rcs_vent_specs.size())
	for i in _rcs_vent_specs.size():
		var spec: Array = _rcs_vent_specs[i]
		rows[i] = [(spec[0] as Vector3).dot(_rv) * 4.0 + (spec[2] as Vector3).dot(_pv) / L * 40.0, spec[1], spec[2]]
	rows.sort_custom(_cmp_rcs_row)
	_rcs_sorted_rows = rows
	return rows.duplicate()


# Attitude corrections from the hull's own vents, or at the hull corners on an older hull, picked so their thrust opposes
# the spin and drift.
func _rcs(fx) -> void:
	if squadron or faction == "chorus" or fx.now < _rcs_next:
		return
	var spin := _rv.length()
	var slide := _pv.length() / maxf(hull.L, 1.0)
	# while the thrusters brake (beat 2) they burn steadily; in the slow recovery only now and then
	var braking: bool = fx.now >= _brk_at and (_brk != Vector3.ZERO or _brk_p > 0.0)
	if not braking and spin < 0.01 and slide < 0.004:
		return
	if braking and spin < 0.002 and slide < 0.0008:
		return
	_rcs_next = fx.now + (0.05 if braking else 0.12)
	var L: float = hull.L
	var W: float = hull.W
	var H: float = hull.H
	var best := _rcs_vents()
	var own_vents := not best.is_empty()
	var quick: bool = fx.get("perf6") != false
	var mid: Vector3 = hull.c
	var ends: Array = [] if own_vents else [-0.32, 0.32]
	for sx: float in ends:
		for sy: float in [-0.45, 0.45]:
			for sz: float in [-0.5, 0.5]:
				var rp := mid + Vector3(sx * L, sy * H, sz * W)
				for t: Vector3 in [Vector3(0, -signf(sy), 0), Vector3(0, 0, -signf(sz))]:
					# thrust t at rp: torque (rp - c) x t must oppose the spin; force t must oppose the drift
					var score: float = ((rp - mid) / L).cross(t).dot(_rv) * 4.0 + t.dot(_pv) / L * 40.0
					if not quick or best.size() < 2:
						best.append([score, rp, t])
						if quick and best.size() == 2 and score < float(best[0][0]):
							best.reverse()
					elif score < float(best[1][0]):
						# Issue 4326: only the two lowest fire, so only they are kept; of equals the first stays first
						best[1] = [score, rp, t]
						if score < float(best[0][0]):
							best.reverse()
	if not quick:
		best.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for j in mini(2, best.size()):
		if float(best[j][0]) >= 0.0:
			break
		var rp: Vector3 = best[j][1]
		var t: Vector3 = best[j][2]
		# Issue 281 run 7: a hull that does not fill its bounding box (the Eclipse disc and tower) leaves the box
		# corner in empty space, so the old corner puff floated off the ship. Issue 370: the corner only picks the jet;
		# the attach point service starts it at the authored hp_rcs nearest that corner, else on the plating a ray
		# finds on the line from the corner to the hull centre (the run 7 ray), else nowhere (skipped and counted).
		var outward: Vector3 = rp - hull.c
		var out_n: Vector3 = outward.normalized() if outward.length() > 1e-5 else Vector3(0.0, 0.0, 1.0)
		var want_gd: Vector3 = -t
		if want_gd.dot(out_n) < 0.15:
			want_gd = out_n
		var h: Dictionary = hull.jet(rp, hull.c, -t, -t, true) if own_vents else hull.jet(rp, hull.c, outward, want_gd)
		if h.is_empty():
			continue
		var wp: Vector3 = to_world(h["p"])
		var n: Vector3 = h["n"]
		# The gas blows away from the plating, never into the hull.
		var gd: Vector3 = -t
		if gd.dot(n) < 0.15:
			gd = n
		var axis := dir_world(gd)
		# Issue 3140 and 4154: every recoil jet leaves through ShipView's SH.RCS_JET emitter, the one the turns use.
		var emitted := _emit_recoil_rcs(fx, faction, h, gd, wp, axis, 0.85 if braking else 0.55)
		if emitted and wp.is_finite():
			fx.record_spawn(self, wp)
		# A hull with no authored mouths used to draw a ring, a glint or two gas puffs here: spend what they drew.
		if faction != "sunward" and not bool(hull.rcs_mouths_authored):
			for i in (1 if faction in ["glasswrights", "eclipse"] else 3) - int(emitted):
				fx.rng.randf()


func _emit_sunward_recoil_rcs(fx, hit: Dictionary, local_d: Vector3, world_p: Vector3, world_d: Vector3, strength: float) -> bool:
	return _emit_recoil_rcs(fx, "sunward", hit, local_d, world_p, world_d, strength)


func _emit_recoil_rcs(fx, fac_id: String, hit: Dictionary, local_d: Vector3, world_p: Vector3, world_d: Vector3, strength: float) -> bool:
	var local_p: Vector3 = hit["p"] as Vector3
	if not local_p.is_finite():
		return false
	var allow_fallback: bool = not bool(hull.rcs_mouths_authored)
	var emit_local_d: Vector3 = SHIP_VIEW.rcs_emit_dir(hit, local_d, allow_fallback)
	if emit_local_d == Vector3.ZERO:
		return false
	var in_tree: bool = is_instance_valid(root) and root.is_inside_tree()
	var ship_xf: Transform3D = xf() if in_tree else Transform3D.IDENTITY
	if in_tree and not ship_xf.is_finite():
		return false
	var emit_world_d: Vector3 = SHIP_VIEW.finite_unit_dir(ship_xf.basis * emit_local_d) if in_tree else SHIP_VIEW.finite_unit_dir(world_d)
	if emit_world_d == Vector3.ZERO:
		return false
	var bore_samples: Array[Dictionary] = SHIP_VIEW.rcs_bore_samples(fac_id, hit, emit_local_d, hull.L, allow_fallback)
	if bore_samples.is_empty():
		return false
	var spec: Dictionary = SHIP_VIEW.rcs_jet_spec(fac_id, hull.L, strength, true, 0.0, 0.0, false, 1.0, 0.55, bore_samples.size(), float(hit.get("r", 0.0)))
	var bore_origins: Array[Vector3] = []
	var bore_offsets: Array[Vector3] = []
	var bore_worlds: Array[Vector3] = []
	var bore_dirs: Array[Vector3] = []
	var bore_world_dirs: Array[Vector3] = []
	for bs in bore_samples:
		var origin: Vector3 = bs["p"]
		var bore_local_d: Vector3 = bs["d"]
		if not origin.is_finite():
			return false
		var off: Vector3 = origin - local_p
		var bw: Vector3 = (ship_xf * origin) if in_tree else world_p
		if not off.is_finite() or not bw.is_finite():
			return false
		var b_world_d: Vector3 = SHIP_VIEW.finite_unit_dir(ship_xf.basis * bore_local_d) if in_tree else SHIP_VIEW.finite_unit_dir(bore_local_d)
		if b_world_d == Vector3.ZERO:
			bore_local_d = emit_local_d
			b_world_d = emit_world_d
		bore_origins.append(origin)
		bore_offsets.append(off)
		bore_worlds.append(bw)
		bore_dirs.append(bore_local_d)
		bore_world_dirs.append(b_world_d)
	var seed_val: float = fx.rng.randf()
	recoil_rcs_count += 1
	if not hit.has("mouths"):
		recoil_rcs_fallback_count += 1
	last_recoil_rcs = {
		"p": local_p, "d": emit_local_d, "mouth_dir": hit.get("mouth_dir", Vector3.ZERO),
		"world_d": emit_world_d, "bore_worlds": bore_worlds,
		"bore_dirs": bore_dirs, "bore_world_dirs": bore_world_dirs,
		"len": float(spec["len"]), "w_root": float(spec["w_root"]),
		"w_tip": float(spec["w_tip"]), "life": float(spec["life"]),
		"bore_count": bore_origins.size(), "bore_origins": bore_origins, "bore_offsets": bore_offsets,
		"from_mouths": hit.has("mouths"), "src": str(hit.get("src", "")),
		"shader": "SH.RCS_JET",
	}
	if dead or gone or not is_instance_valid(root):
		return true
	var pal: Dictionary = SHIP_VIEW.THRUST.palette(fac_id)
	var core: Color = pal["core"]
	var wash: Color = pal["wash"]
	var core_v := Vector3(core.r, core.g, core.b)
	var wash_v := Vector3(wash.r, wash.g, wash.b)
	var jet_kind: int = int(pal["kind"])
	var want_mesh: ArrayMesh = SHIP_VIEW._rcs_quad_mesh()
	var want_mat: ShaderMaterial = SHIP_VIEW._rcs_jet_mat(jet_kind)
	var meridian_k: float = 1.0 if fac_id == "meridian" else 0.0
	var jet_len: float = maxf(float(spec["len"]), 0.1)
	var w_root: float = maxf(float(spec["w_root"]), 0.05)
	var w_tip: float = maxf(float(spec["w_tip"]), 0.08)
	var alpha_k: float = clampf(float(spec["alpha"]), 0.0, 2.5)
	var life: float = float(spec["life"])
	for bi: int in bore_origins.size():
		var bore_local: Vector3 = bore_origins[bi]
		var bore_world: Vector3 = bore_worlds[bi]
		var bore_local_d: Vector3 = bore_dirs[bi]
		var bore_world_d: Vector3 = bore_world_dirs[bi]
		var jet_seed: float = fposmod(seed_val + float(bi) * 0.37, 1.0)
		var mi: MeshInstance3D = _take_recoil_jet(fac_id, bore_world_d, bore_world, in_tree,
			jet_len, w_root, w_tip, alpha_k, jet_seed, meridian_k, core_v, wash_v, want_mesh, want_mat)
		_recoil_jets.append({"n": mi, "p": bore_local, "d": bore_local_d, "t": 0.0, "life": life})
	return true


func _can_pool_recoil_jet(node: Node) -> bool:
	if dead or gone or not is_instance_valid(root):
		return false
	if not is_instance_valid(node) or node.is_queued_for_deletion():
		return false
	var mi := node as MeshInstance3D
	if mi == null or not mi.top_level or mi.get_parent() != root:
		return false
	return mi.mesh == SHIP_VIEW._rcs_quad_mesh() and mi.material_override is ShaderMaterial


func _retire_recoil_jet(raw_n: Variant, allow_pool: bool) -> void:
	if not is_instance_valid(raw_n):
		return
	var node := raw_n as Node3D
	if node == null:
		return
	if allow_pool and _can_pool_recoil_jet(node):
		var mi := node as MeshInstance3D
		mi.hide()
		if _recoil_pool.has(mi):
			return
		if _recoil_pool.size() < RECOIL_POOL_CAP:
			_recoil_pool.append(mi)
			return
	_detach_and_free(node)


func _pop_recoil_pool(want_mat: ShaderMaterial) -> MeshInstance3D:
	var fallback_idx := -1
	for i: int in range(_recoil_pool.size() - 1, -1, -1):
		var raw_n: Variant = _recoil_pool[i]
		if not is_instance_valid(raw_n):
			_recoil_pool.remove_at(i)
			if fallback_idx > i:
				fallback_idx -= 1
			continue
		var mi := raw_n as MeshInstance3D
		if mi == null or mi.is_queued_for_deletion():
			_recoil_pool.remove_at(i)
			if fallback_idx > i:
				fallback_idx -= 1
			continue
		if mi.get_parent() != root:
			_recoil_pool.remove_at(i)
			if fallback_idx > i:
				fallback_idx -= 1
			if mi.get_parent() == null:
				mi.queue_free()
			continue
		if mi.material_override == want_mat:
			_recoil_pool.remove_at(i)
			return mi
		if fallback_idx < 0:
			fallback_idx = i
	if fallback_idx >= 0:
		var fallback_mi: MeshInstance3D = _recoil_pool[fallback_idx] as MeshInstance3D
		_recoil_pool.remove_at(fallback_idx)
		return fallback_mi
	return null


func _take_recoil_jet(fac_id: String, bore_world_d: Vector3, bore_world: Vector3, in_tree: bool,
		jet_len: float, w_root: float, w_tip: float, alpha_k: float, jet_seed: float,
		meridian_k: float, core_v: Vector3, wash_v: Vector3,
		want_mesh: ArrayMesh, want_mat: ShaderMaterial) -> MeshInstance3D:
	var mi: MeshInstance3D = _pop_recoil_pool(want_mat)
	if mi == null:
		mi = SHIP_VIEW.build_rcs_jet(fac_id, bore_world_d, jet_len, w_root, w_tip, alpha_k, jet_seed)
		mi.name = "fx_rcs_recoil_%d" % _recoil_seq
		_recoil_seq += 1
		mi.top_level = true
		mi.position = bore_world
		root.add_child(mi)
		if in_tree:
			mi.global_position = bore_world
		return mi
	var nd: Vector3 = SHIP_VIEW.finite_unit_dir(bore_world_d)
	if nd == Vector3.ZERO:
		nd = Vector3(-1.0, 0.0, 0.0)
	if mi.mesh != want_mesh:
		mi.mesh = want_mesh
	if mi.material_override != want_mat:
		mi.material_override = want_mat
	mi.set_instance_shader_parameter("jet_dir", nd)
	mi.set_instance_shader_parameter("meridian_jet", meridian_k)
	mi.set_instance_shader_parameter("jet_len", jet_len)
	mi.set_instance_shader_parameter("w_root", w_root)
	mi.set_instance_shader_parameter("w_tip", w_tip)
	mi.set_instance_shader_parameter("age_u", 0.0)
	mi.set_instance_shader_parameter("alpha_k", alpha_k)
	mi.set_instance_shader_parameter("jet_seed", jet_seed)
	mi.set_instance_shader_parameter("core_col", core_v)
	mi.set_instance_shader_parameter("wash_col", wash_v)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16.0
	mi.top_level = true
	if not String(mi.name).begins_with("fx_rcs_recoil"):
		mi.name = "fx_rcs_recoil_%d" % _recoil_seq
		_recoil_seq += 1
	if in_tree:
		mi.global_position = bore_world
	else:
		mi.position = bore_world
	mi.show()
	return mi


func _step_recoil_jets(dt: float) -> void:
	var alive: bool = not dead and not gone and is_instance_valid(root)
	if not alive and not _recoil_pool.is_empty():
		_clear_recoil_pool()
	if _recoil_jets.is_empty():
		return
	var in_tree: bool = alive and root.is_inside_tree()
	var ship_xf: Transform3D = xf() if in_tree else Transform3D.IDENTITY
	var xf_ok: bool = (not in_tree) or ship_xf.is_finite()
	for i: int in range(_recoil_jets.size() - 1, -1, -1):
		var entry: Dictionary = _recoil_jets[i]
		var next_t: float = float(entry["t"]) + dt
		entry["t"] = next_t
		var life: float = maxf(float(entry["life"]), 1e-4)
		var raw_n: Variant = entry.get("n")
		var valid_n: bool = is_instance_valid(raw_n)
		if not alive or next_t >= life or not valid_n:
			if valid_n:
				_retire_recoil_jet(raw_n, alive)
			_recoil_jets.remove_at(i)
			continue
		var mi := raw_n as GeometryInstance3D
		if mi == null:
			_recoil_jets.remove_at(i)
			continue
		if in_tree:
			var world_p: Vector3 = (ship_xf * (entry["p"] as Vector3)) if xf_ok else Vector3.INF
			var world_d: Vector3 = SHIP_VIEW.finite_unit_dir(ship_xf.basis * (entry["d"] as Vector3)) if xf_ok else Vector3.ZERO
			if not world_p.is_finite() or world_d == Vector3.ZERO:
				_retire_recoil_jet(raw_n, alive)
				_recoil_jets.remove_at(i)
				continue
			mi.global_position = world_p
			mi.set_instance_shader_parameter("jet_dir", world_d)
		mi.set_instance_shader_parameter("age_u", clampf(next_t / life, 0.0, 1.0))


# Stutter is about the hit outcome. Recoil and fully absorbed impacts can still move the hull.
# The one brownout path (Neon on PR 1699, item c): a felt hit sets a transient dip here, and _wound_step sends it to
# the hull meshes as fx_flick, multiplied with the wound flicker. A fresh hull gets its damage surfaces first
# (ensure_damage_surfaces, PR 1631), so no painted material is copied or swapped, and fx_power stays the wear's steady
# value and the death fade's.
func hit_power(fx, stutter: bool, dip := 0.0, duration := 0.45) -> void:
	if dead or gone:
		return
	if stutter:
		_stutter_until = maxf(_stutter_until, fx.now + 0.8)
	if dip <= 0.0 or squadron:
		return
	ensure_damage_surfaces(fx)
	_dip_peak = maxf(_power_dip, dip)
	_dip_start = fx.now
	_dip_duration = duration
	_set_power_dip(_dip_peak)
	_wlog(["power_dip", -1, fx.now])


func _power_step(fx) -> void:
	if dead or _dip_duration <= 0.0:
		return
	var age: float = fx.now - _dip_start
	if age >= _dip_duration:
		end_brownout()
		return
	var recovery := 1.0 - smoothstep(0.0, _dip_duration, age)
	var flicker := 1.0 if fx.reduce_flashing else 0.82 + 0.18 * cos(age * TAU * 5.0)
	_set_power_dip(_dip_peak * recovery * flicker)


# The dip reaches the shader through _wound_step (fx_flick) on the same frame: _power_step runs before it in step().
func _set_power_dip(dip: float) -> void:
	_power_dip = dip


func end_brownout() -> void:
	if _dip_duration <= 0.0:
		return
	_dip_duration = 0.0
	_set_power_dip(0.0)


# ---------------------------------------------------------------- hull wear and the crippled list (issue 1235)

# hull_wear (0 above WEAR_FROM of max HP, 1 at WEAR_FULL) dims every hull's lights through fx_power.
# fx_weather darkening and the soot patches at the hit sites apply only to metal (R402). Below LIST_FROM of max HP,
# every hull lists LIST_MIN to LIST_MAX degrees about its bow toward the side last hit.
const WEAR_FROM := 0.8
const WEAR_FULL := 0.2
const LIST_FROM := 0.35
const LIST_MIN := 2.0        # degrees, at LIST_FROM
const LIST_MAX := 5.0        # degrees, near 0 HP
const LIST_T := 2.5          # seconds for the list to settle
var hull_wear := 0.0
var _wear_shown := -1.0
var _wear_marks := -1
var list_target := 0.0       # radians about the bow
var _list := 0.0
# the side (+1 starboard, -1 port) of the last HULL hit, set only by add_mark (a shield-only hit never reaches it;
# Sol review of PR 1570: hit_react's last_hit also takes shield hits); 0 while unknown (a view rebuilt after Continue)
var _hull_side := 0.0
var _list_side := 0.0        # held from the moment the list starts until the ship is repaired above LIST_FROM


func _set_wear(fx, hpf: float) -> void:
	if squadron or weight <= 0:
		return
	hull_wear = clampf((WEAR_FROM - hpf) / (WEAR_FROM - WEAR_FULL), 0.0, 1.0)
	if hpf < LIST_FROM and hpf > 0.0:
		var k := clampf((LIST_FROM - hpf) / LIST_FROM, 0.0, 1.0)
		# the side is picked once, when the list starts, and held (no flip on every later hit): the last hull hit's
		# side, or, when no hull hit is known (a view rebuilt after Continue), a fixed side from the ship's id, so the
		# same ship always leans the same way
		if _list_side == 0.0:
			_list_side = _hull_side if _hull_side != 0.0 else (1.0 if posmod(_seed, 2) == 0 else -1.0)
		list_target = deg_to_rad(lerpf(LIST_MIN, LIST_MAX, k)) * _list_side
	else:
		list_target = 0.0
		_list_side = 0.0
	# a refresh also whenever wear reaches or leaves zero (Sol review: a small last repair left fx_weather at 0.0075)
	if absf(hull_wear - _wear_shown) > 0.02 or _wear_marks != _marks.size() or ((hull_wear == 0.0) != (_wear_shown == 0.0)):
		var assigned_now := false
		if hull_wear > 0.0 and not _damage_surfaces_assigned:
			ensure_damage_surfaces(fx)   # Neon on PR 1631: spread damage can wear a hull before any section breaches
			assigned_now = _damage_surfaces_assigned
		if assigned_now:
			# BREACH._inside_overlay already applied hull_wear and wear_patches() to every surface.
			_wear_shown = hull_wear
			_wear_marks = _marks.size()
		else:
			_apply_wear()


# Issue 1587 (Neon on PR 1631): the hull's lights (fx_flick, the wear) live on its damage surfaces, which only a breach used
# to build. A fresh or lightly hit hull gets them here once, with no mouths (no holes): the same materials a first breach
# makes, so the brownout and the wear show before any section is cut.
func ensure_damage_surfaces(fx) -> void:
	if _damage_surfaces_assigned or dead or gone or squadron or hull == null or fx == null or fx.compat:
		return
	var static_meshes: Array = []
	for mi in meshes:
		if _live_mesh(mi) and not BREACH.is_moving_damage_mesh(self, mi):
			static_meshes.append(mi)
	BREACH._inside_overlay(fx, self, static_meshes, [], fac.get("damage_glow", Color(1.0, 0.45, 0.12)))
	_wear_shown = -1.0
	_push_impact_heat(fx)


# Push the wear onto every damage surface this ship has now (a rebuild applies it to new ones in fx_breach).
func _apply_wear() -> void:
	_wear_shown = hull_wear
	_wear_marks = _marks.size()
	var patches := wear_patches()
	for key in _damage_surfaces:
		var entry: Array = _damage_surfaces[key]
		if entry.size() > 1 and entry[1] is ShaderMaterial:
			HULL.set_wear(entry[1], hull_wear, patches)


# Soot patches on the sides that were hit: per hurt section (worst first), up to WEAR_PATCHES_SEC of its drawn marks,
# heavy then newest, one patch per spot (marks closer than a patch merge); at most 8 on the ship (the shader's array).
const WEAR_PATCHES_SEC := 3
func wear_patches() -> Array:
	var out: Array = []
	if hull_wear <= 0.0 or hull == null or HULL.target_substance(faction) != "metal":
		return out
	var L: float = hull.L
	var secs := [0, 1, 2]
	secs.sort_custom(func(a: int, b: int) -> bool: return section_fraction[a] < section_fraction[b])
	for sec in secs:
		var f: float = section_fraction[sec]
		if f >= WEAR_FROM:
			continue
		var hurt := clampf((WEAR_FROM - f) / (WEAR_FROM - WEAR_FULL), 0.0, 1.0)
		var R: float = L * (0.045 + 0.06 * hurt) * (0.6 + 0.4 * hull_wear)
		var idx: Array = []
		for j in _marks.size():
			if _marks[j].sec == sec:
				idx.append(j)
		idx.sort_custom(func(a: int, b: int) -> bool:
			var ha := _heavy_mark(_marks[a])
			var hb := _heavy_mark(_marks[b])
			if ha != hb:
				return ha
			return a > b)
		var n := 0
		for j in idx:
			if n >= WEAR_PATCHES_SEC or out.size() >= 8:
				break
			var c: Vector3 = _marks[j].c
			var near := false
			for q in out:
				if Vector3(q.x, q.y, q.z).distance_to(c) < R * 0.8:
					near = true
					break
			if near:
				continue
			out.append(Vector4(c.x, c.y, c.z, R))
			n += 1
	return out


func _list_step(dt: float) -> void:
	if absf(list_target - _list) < 1e-5:
		return
	var prev := _list
	_list += (list_target - _list) * (1.0 - exp(-dt * 3.0 / LIST_T))
	if absf(list_target - _list) < 1e-4:
		_list = list_target
	if not _reacting:
		var visual := hull_pivot if hull_pivot != null else root
		visual.rotation.x += _list - prev


# ---------------------------------------------------------------- staged damage (API.md 2)

func sync(fx, u: Dictionary) -> void:
	if dead or gone:
		return
	_fold.sync(fx, self, u)
	var status = u.get("st")
	_acid_active = status is Dictionary and status.get("acid") != null and float(status["acid"]) > 0.0
	set_regen_lock(u.get("regenLock") != null and float(u["regenLock"]) > 0.0)
	if u.has("shp") and u.has("shMax"):
		_shield_fraction = -1.0
		if u["shp"] != null and u["shMax"] != null and float(u["shMax"]) > 0.0:
			_shield_fraction = float(u["shp"]) / float(u["shMax"])
	# view() sends null for fields a unit does not have (sec and sh for squadrons): treat them as absent
	var sec: Dictionary = u["sec"] if u.get("sec") is Dictionary else {}
	var maxhp = maxf(float(u["maxHp"]) if u.get("maxHp") != null else 1.0, 1.0)
	var hpf = (float(u["hp"]) if u.get("hp") != null else maxhp) / maxhp
	var want = [0, 0, 0]
	var names = ["eng", "mid", "prow"]
	for i in 3:
		var f = hpf
		var broken = false
		if sec.has(names[i]):
			var s = sec[names[i]]
			if s is Dictionary:
				f = float(s.get("hp", 1.0) if s.get("hp") != null else 1.0) / maxf(float(s.get("max", 1.0) if s.get("max") != null else 1.0), 1.0)
				broken = s.get("broken") == true
		var st = 0 if f > 0.8 else (1 if f > 0.6 else (2 if f > 0.4 else (3 if f > 0.2 else 4)))
		if broken:
			st = 4
		section_fraction[i] = clampf(f, 0.0, 1.0)
		want[i] = st
	var marks_changed := _regrade_marks()
	_set_wear(fx, hpf)
	if wounds_v2:
		_read_capability(u, sec)
	if squadron:
		want = [0, 0, 0]
		_squad_smoke = hpf < 0.5 and not fx.compat
	if u.get("dead") == true or u.get("fled") == true: _want_burning = false; _burning = false; _burn.retire()
	elif u.has("fire"): _want_burning = u["fire"] != null and float(u["fire"]) > 0.0
	elif status is Dictionary and (status as Dictionary).has("fire"): _want_burning = (status as Dictionary)["fire"] != null and float((status as Dictionary)["fire"]) > 0.0
	elif u.has("burning"): _want_burning = u["burning"] == true
	if fx.now < busy_until:
		if marks_changed:
			_dmg_request(fx)
		var w = want.duplicate()
		fx.later(busy_until + 0.05, func l_stages() -> void:
			_apply_stages(fx, w)
			if not dead and not gone and _want_burning != _burning: _set_burning(fx, _want_burning))
	else:
		_apply_stages(fx, want, marks_changed)
	# shields: a rise means regen
	var shs = 0.0
	var sh_list = u.get("sh")
	if sh_list is Array:
		for v in sh_list:
			shs += float(v) if v != null else 0.0
	if _last_sh >= 0.0 and shs > _last_sh + 0.5:
		_regen(fx)
	_last_sh = shs
	if fx.now >= busy_until:
		if _want_burning != _burning: _set_burning(fx, _want_burning)
		else: _burn.apply(fx, self, _burning, 0.0)


func set_regen_lock(active: bool) -> void:
	_ion_locked = active and _shield_mat != null


# Both statuses use the effect clock. Repeated view syncs leave their cadence alone.
func _status_step(fx) -> void:
	if dead or not _acid_active:
		if _acid_mist != null:
			_acid_mist.mi.hide()
			_acid_mist.mi.queue_free()
			_acid_mist = null
		_acid_fallback.clear()
		_acid_fallback_start = -1.0
		_acid_next = 0.0
		_sizzle_count = 0
		_sizzle_next = 0.0
	elif fx.now >= _acid_next:
		_acid_next = fx.now + 0.30
		_emit_acid(fx)
		if _acid_mist != null:
			_acid_mist.flush()
	if dead or not _ion_locked or _shield_fraction <= 0.0 or fx.now < _brk_until:
		if _ion_until >= 0.0:
			_shield_mat.set_shader_parameter("ion_arc", Vector2(-100.0, 0.0))
			_ion_until = -1.0
			_ion_next = 0.0
	elif fx.now >= _ion_next:
		# An upper flank facing the battle camera. The shader draws on the actual shield skin as the ship moves.
		var angle: float = fx.rng.randf_range(-PI, PI)
		if is_instance_valid(fx.camera):
			var eye: Vector3 = xf().affine_inverse() * fx.camera.global_position - hull.shield_centre()
			angle = atan2(eye.z, eye.x) + fx.rng.randf_range(-0.65, 0.65)
		_shield_mat.set_shader_parameter("ion_arc", Vector2(fx.now, angle))
		_ion_until = fx.now + 0.45
		_ion_next = _ion_until + fx.rng.randf_range(0.55, 1.25) * (2.0 if fx.reduce_flashing else 1.0)


func _emit_acid(fx) -> void:
	var spots: Array = get_meta("acid_spots", [])
	var p: Vector3
	var n := Vector3.UP
	var start: float
	if spots.is_empty():
		if fx.now < busy_until: return  # an in-flight shot can still supply its actual contact
		# A restored ship has its rules status but no FX hit history. Find real plating once.
		if _acid_fallback.is_empty():
			if is_instance_valid(fx.camera):
				var eye: Vector3 = xf().affine_inverse() * fx.camera.global_position
				_acid_fallback = hull.surface(hull.core, eye - hull.core)
			if _acid_fallback.is_empty():
				_acid_fallback = hull.surface_sample(-1, 0.5, "acid")
		if _acid_fallback.is_empty(): return
		p = _acid_fallback["p"]
		n = _acid_fallback["n"]
		if _acid_fallback_start < 0.0:
			_acid_fallback_start = fx.now
		start = _acid_fallback_start
	else:
		# Old contacts remain for scars and melt deaths, but a new hit must not reheat them.
		var first_fresh := spots.size()
		while first_fresh > 0 and fx.now - float(spots[first_fresh - 1][1]) < ACID_MIST_LIFE - ACID_MIST_TAIL:
			first_fresh -= 1
		var first := first_fresh if first_fresh < spots.size() else 0
		var spot: Array = spots[first + _acid_spot_index % (spots.size() - first)]
		_acid_spot_index += 1
		p = spot[0]
		start = spot[1]
		if spot.size() > 2: n = spot[2]
	var remaining: float = start + ACID_MIST_LIFE - fx.now
	if remaining > ACID_MIST_TAIL and acid_vapour_allowed():
		_emit_acid_mist(fx, p, n, remaining)
	if _sizzle_count < ACID_SIZZLE_GAINS.size() and fx.now >= _sizzle_next:
		_sizzle_next = fx.now + fx.rng.randf_range(1.7, 2.8)
		if fx.sound() != null:
			fx.sound().play("acid_sizzle", {"pos": to_world(p), "gain": ACID_SIZZLE_GAINS[_sizzle_count]})
		_sizzle_count += 1


func _emit_acid_mist(fx, p: Vector3, n: Vector3, remaining: float) -> void:
	var eclipse: bool = faction == "eclipse"
	if _acid_mist == null:
		var material: ShaderMaterial = fx.mat(SH.SPRITE, 1, "#define SOFT\n" if fx.quality != "low" else "")
		_acid_mist = POOLS.Pool.new(8 if eclipse else 16, material, _dmg_root, "fx_acid_mist", POOLS.quad_shape())
	var col := acid_colour()
	var noise: float = fx.rng.randf()
	var lift := maxf(0.65, hull.L * 0.02) if eclipse else maxf(0.9, hull.L * 0.04)
	var origin := p + n * lift
	var drift: Vector3 = (n + Vector3.UP * 0.70) * hull.L * 0.065
	var fade := smoothstep(ACID_MIST_TAIL, 1.7, remaining)
	var life := minf(1.35, remaining)
	if eclipse:
		_acid_mist.emit(POOLS.pack(Vector4(origin.x, origin.y, origin.z, fx.now), Vector4(drift.x, drift.y, drift.z, life),
			Vector4(col.r, col.g, col.b, 0.68 * fade), Vector4(hull.L * 0.08, hull.L * 0.23, 20, noise), Vector4(0, 0, 0.3, 0.15)))
	else:
		# Split the mist along the plating and lift it so the hull doesn't slice one broad quad into a band.
		var side := n.cross(Vector3.UP)
		if side.length_squared() < 0.01:
			side = n.cross(Vector3.FORWARD)
		side = side.normalized()
		for i in 2:
			var spread: float = float(i * 2 - 1) * hull.L
			var at := origin + side * spread * 0.025
			var vel := drift + side * spread * 0.018
			var variation := fposmod(noise + float(i) * 0.5, 1.0)
			_acid_mist.emit(POOLS.pack(Vector4(at.x, at.y, at.z, fx.now), Vector4(vel.x, vel.y, vel.z, life),
				Vector4(col.r, col.g, col.b, lerpf(0.13, 0.17, variation) * fade),
				Vector4(hull.L * 0.035, hull.L * lerpf(0.08, 0.10, variation), 7, variation), Vector4(0, 0, 0.3, 0.15)))


# The turn-start acid tick (fx_status_tick.gd, PR 2132) keeps its own approved colour; issue 1693 retints the contact,
# the mist and the etched mark only.
func _acid_colour() -> Color:
	return fac["damage_glow"] if faction == "eclipse" else Color(0.5, 0.9, 0.2)


func acid_vapour_allowed() -> bool:
	return faction != "glasswrights" and faction != "chorus"


func acid_colour() -> Color:
	match faction:
		"eclipse": return fac["damage_glow"]
		"chorus": return Color(0.09, 0.105, 0.04)
		_: return Color(0.09, 0.08, 0.06) # Neutral umber corrosion, not Chorus bile.




func set_stages(fx, st: Array) -> void:
	_apply_stages(fx, [0, 0, 0] if squadron else st)


func _apply_stages(fx, want: Array, marks_changed := false) -> void:
	if dead or gone:
		return
	var rebuild := marks_changed
	for i in 3:
		if int(want[i]) != int(stage[i]):
			var up: bool = int(want[i]) > int(stage[i])
			var was: int = int(stage[i])
			if int(stage[i]) == 4 and int(want[i]) < 4:
				_patch_time[i] = fx.now
			_scar_stage[i] = maxi(_scar_stage[i], stage[i])
			stage[i] = int(want[i])
			_build_section(fx, i, up)
			rebuild = true
			# issue 1587: a hit that pushes a section into stage 3 or 4 vents it once (never on the ship's first stage
			# update, which is its state as it arrives: a view rebuilt with the damage already there)
			if up and _stages_seen and ((was < 3 and stage[i] >= 3) or (was < 4 and stage[i] == 4)):
				_blowout(fx, i)
			# issue 1752: a section that newly reaches stage 4 opens its real cutout (_plan), so the breach sounds once, at it
			if up and _stages_seen and was < 4 and stage[i] == 4 and wounds_v2:
				_breach_sound(fx, i)
	if not _stages_seen:
		_heat_from = fx.now
	_stages_seen = true

	# Issue 2087: snapshot the marks and all changed sections once. Submitting inside the loop built a partial wound,
	# then made the dirty flag start a second full hull rebuild.
	if rebuild:
		_dmg_request(fx)
	_refresh_wounds(fx)
	_cap_seeded = _cap_seen   # false on this ship's first capability snapshot: its engine tier is seeded quietly too
	if wounds_v2:
		_refresh_capability(fx)
		_cap_seen = true
	# Issue 4217: update engine tier and dead_nozzles BEFORE refreshing damage emitters so a stage jump
	# that drops an engine tier builds emitters once instead of twice on breach f0.
	if wounds_v2:
		var tier := engine_tier_for(int(stage[0]), _want_eng_hit) if not squadron else 0
		if tier != eng_tier:
			# issue 1752 / 5335: a drive that loses a tier (never a repair, never the arriving state) fails audibly in its faction voice
			if tier > eng_tier and _cap_seeded and not dead:
				_cue(fx, "dmg_engine_fail", root.global_position if is_instance_valid(root) else Vector3.ZERO, 1.0, {"variant": faction})
			if working_fleet and tier < eng_tier and not dead:
				_wlog(["eng_recovered", tier, fx.now])
			eng_tier = tier
			_eng_sputter = tier >= 1
			_build_engines(fx)
			_wlog(["eng_tier", tier, fx.now])
	elif (int(stage[0]) >= 3) != _eng_sputter:
		_eng_sputter = int(stage[0]) >= 3
		_build_engines(fx)
	_refresh_damage_emitters(fx)
	if working_fleet and not squadron:
		_update_lamp_sections()
		if idle_on and _lamp_key(fx) != _idle_key:
			_idle_refresh(fx)


func _clear_section(i: int) -> void:
	for n in _sec_nodes[i]:
		if is_instance_valid(n):
			(n as Node).queue_free()
	_sec_nodes[i] = []
	_clear_lights(i)


func _clear_lights(i: int) -> void:
	for s in _sec_lights[i]:
		s["on"] = false
	_sec_lights[i] = []


# Where a section's damage sits: "a" the main hole, "d" a buckled panel, "b" a bite out of an upper edge (so the
# silhouette changes). Picked once, so a dent becomes a hole becomes a breach in the same place.
func _anchor(i: int, kind: String) -> Dictionary:
	var key = "%s%d" % [kind, i]
	if not _anchors.has(key):
		if kind in ["a", "b"]:
			_anchors[key] = _breach_anchor(i, kind == "b")
		else:
			var h := hull.surface_sample(i, 2.5, "scorch")
			if h.is_empty():
				return {}
			_anchors[key] = {"p": h.p, "n": h.n, "t": {}}
	return _anchors[key]


func _breach_anchor(i: int, second: bool) -> Dictionary:
	var hit: Dictionary = _section_hits.get(i, _last_hull_hit)
	var first := _anchor(i, "a") if second else {}
	var claimed: Vector3 = first.get("p", Vector3.INF)
	var radius := hull.L * BREACH.STAGE4_HOLE_L
	var clear := _clear_spot.bind(radius)
	var ny := Vector2(0.15, 0.75) if second else Vector2(-2.0, 2.0)
	var h := hull.breach_point(i, int(second), ny, hit, claimed, clear, first.get("raw_p", Vector3.INF))
	if h.is_empty() and second:
		# Issue 2966: the upper-edge fallback has its own deterministic stream.
		h = hull.site_sample(i, 1, ny)
	if h.is_empty():
		h = hull.surface_sample(i, 2.5)
	if h.is_empty():
		return {}
	var raw_p: Vector3 = h.p
	var placed := _off_turrets(h, radius, i, claimed)
	if second and placed.is_empty():
		# A different blocked site can still slide to the same turret edge as the first.
		var alternate := hull.site_sample(i, 2, ny)
		if not alternate.is_empty():
			placed = _off_turrets(alternate, radius, i, claimed)
			raw_p = alternate.p
	elif not second and not hit.is_empty() and h.src == "hp" and hull.breach_side(h.p, h.n, hit):
		if placed.is_empty() or not hull.breach_side(placed.p, placed.n, hit):
			var surface := hull.breach_surface(i, hit, clear)
			if not surface.is_empty():
				placed = surface
	if placed.is_empty():
		return {}
	return {"p": placed.p, "raw_p": raw_p, "n": placed.n, "t": {}}


# Issue 1235 (Board review of PR 1245): turret meshes take no baked damage (they turn), so a stage 4 hole opened under a
# turret's foot would leave the whole turret standing over the hole. A breach anchor inside any turret's footprint (its
# meshes' box seen from above, at rest, plus the hole's radius) is moved: first to points round the footprints it is in,
# cast back onto the plating, then to other plating samples of its section; every candidate is checked against EVERY
# footprint (Artoo, PR 1245: two seats side by side could push it from one into the other). If no clear spot is found
# the section opens no hole there ({}), never one under a turret.
func _off_turrets(h: Dictionary, R: float, sec := -1, claimed := Vector3.INF) -> Dictionary:
	if not (h.p as Vector3).is_equal_approx(claimed) and _clear_spot(h["p"], R):
		return h
	var nn: Vector3 = h["n"]
	var p0: Vector3 = h["p"]
	for f in turret_feet():
		var c: Vector3 = f[0]
		var rad: float = float(f[1]) + R * 1.15
		if Vector2(p0.x - c.x, p0.z - c.z).length() >= rad:
			continue
		var d0 := Vector3(p0.x - c.x, 0.0, p0.z - c.z)
		var a0 := atan2(d0.z, d0.x) if d0.length() > 1e-3 else 0.0
		for k in 16:
			var an := a0 + (k + 1) / 2 * (TAU / 16.0) * (1.0 if k % 2 == 0 else -1.0)
			for grow in [1.0, 1.5, 2.2]:
				var q := Vector3(c.x + cos(an) * rad * grow, p0.y, c.z + sin(an) * rad * grow)
				var hit: Dictionary = hull.ray(q + nn * hull.L, -nn)
				if not hit.is_empty() and not (hit.p as Vector3).is_equal_approx(claimed) and _clear_spot(hit["p"], R):
					return {"p": hit["p"], "n": hit["n"]}
	if sec >= 0:
		for t in 48:
			var c2: Dictionary = hull.random_sample(sec, 0.0)
			if not c2.is_empty() and not (c2.p as Vector3).is_equal_approx(claimed) \
					and (c2["n"] as Vector3).dot(nn) > 0.3 and _clear_spot(c2["p"], R):
				return {"p": c2["p"], "n": c2["n"]}
	return {}


# R416 4.3 (Wounds V2 on): a cutout keeps clear of the bay doors too, not only the turrets.
func _clear_spot(p: Vector3, R: float) -> bool:
	return _clear_of_turrets(p, R) and (not BREACH.v2_on() or _clear_of_doors(p, R))


func _clear_of_doors(p: Vector3, R: float) -> bool:
	for b in door_boxes():
		if (b as AABB).grow(R * 1.15).has_point(p):
			return false
	return true


var _door_boxes: Array = []
var _door_boxes_done := false


# Each bay door's box at rest in the ship frame, from its meshes.
func door_boxes() -> Array:
	if _door_boxes_done:
		return _door_boxes
	_door_boxes_done = true
	_door_boxes.append_array(_rest_boxes("doors"))
	return _door_boxes


# The ship-frame box of each mount in one of the hull's lists ("doors" or "turrets"), from its meshes. A mount with no
# live node or no mesh is left out.
func _rest_boxes(list: String) -> Array:
	var out: Array = []
	if hull == null or not (list in hull) or not is_instance_valid(root):
		return out
	var inv: Transform3D = root.global_transform.affine_inverse()
	for mount in hull.get(list):
		var node = mount.get("node")
		if not is_instance_valid(node):
			continue
		var box := AABB()
		var any := false
		for m in (node as Node).find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.mesh == null:
				continue
			var b: AABB = (inv * mi.global_transform) * mi.mesh.get_aabb()
			box = b if not any else box.merge(b)
			any = true
		if any:
			out.append(box)
	return out


func _clear_of_turrets(p: Vector3, R: float) -> bool:
	for f in turret_feet():
		var c: Vector3 = f[0]
		if Vector2(p.x - c.x, p.z - c.z).length() < float(f[1]) + R * 1.15 - 1e-4:
			return false
	return true


var _feet: Array = []
var _feet_done := false


# Each turret's footprint at rest in the ship frame: [centre, radius], from its meshes' boxes.
func turret_feet() -> Array:
	if _feet_done:
		return _feet
	_feet_done = true
	for box: AABB in _rest_boxes("turrets"):
		_feet.append([box.get_center(), 0.5 * Vector2(box.size.x, box.size.z).length()])
	return _feet


func _t0(a: Dictionary, st: int, fx) -> float:
	if not (a["t"] as Dictionary).has(st):
		a["t"][st] = fx.now
	return float(a["t"][st])


# Homeworld / Armada grading: surface burns through stage 3, an open break only at stage 4.
func _plan(fx, i: int, st: int, defer_holes := false) -> Array:
	var out: Array = []
	if squadron or weight <= 0:
		return out
	var scar: int = _scar_stage[i]
	var grade := maxi(st, mini(scar, 3))
	if grade == 0: return out
	var L: float = hull.L
	var sd = float(posmod(_seed, 1000)) * 0.01 + i * 3.7
	var a = _anchor(i, "a")
	if a.is_empty(): return out   # issue 370: a hull with no plating has nowhere to show damage
	var sc = BREACH.surface(a.p, a.n, L * (0.03 + 0.034 * grade), sd + 0.7, BREACH.S_SCORCH)
	sc.t0 = _t0(a, -grade, fx)
	sc.sec = i
	sc.heat = [0.0, 0.22, 0.35, 0.55, 0.75][grade] * (0.45 if st < scar else 1.0)
	out.append(sc)
	# Stable samples: increasing a stage never moves the earlier secondary burns.
	for j in mini(grade, 3):
		var h := _anchor(i, "sc%d" % j)
		if h.is_empty(): continue
		var s2 = BREACH.surface(h.p, h.n, L * 0.024, sd + 5.0 + j, BREACH.S_SCORCH)
		s2.t0 = sc.t0
		s2.sec = i
		s2.heat = sc.heat * 0.6
		out.append(s2)
	# R416 5.1 (issue 1741, Wounds V2 on): an authored-interior hull opens real cutouts from stage 2 (about 55% section
	# HP), 0.026 L growing to 0.038 L and 0.052 L, each through the footprint check; a second one at stage 3 and up
	# on a heavier ship (two per section at most). Older hollow hulls keep the stage 4 ladder below.
	if BREACH.v2_on() and hull.authored and not fx.compat and st >= 2:
		var R2: float = L * float(BREACH.V2_HOLE_L[clampi(st - 2, 0, 2)])
		if defer_holes:
			var wv: Dictionary = BREACH.wound_of(faction)
			var e2 = BREACH.pending_hole(a.p, a.n, R2, sd, faction, wv, false)
			e2.t0 = _t0(a, st, fx)
			e2.sec = i
			out.append(e2)
			if weight >= 2 and st >= 3:
				var b2 = _anchor(i, "b")
				if not b2.is_empty():
					var eb2 = BREACH.pending_hole(b2.p, b2.n, R2 * 0.8, sd + 2.1, faction, wv, true)
					eb2.t0 = _t0(b2, st, fx)
					eb2.sec = i
					out.append(eb2)
		else:
			var e2 = BREACH.place_hole(hull, a.p, a.n, R2, sd, faction)
			e2.t0 = _t0(a, st, fx)
			e2.sec = i
			if e2.has_cut() and not _clear_spot(e2.c, e2.R):
				e2 = BREACH.crater(a.p, a.n, R2 * 0.6, R2 * 0.12, sd, BREACH.S_DENT)   # the footprint slid it under a turret or door
				e2.v2 = BREACH.wound_of(faction).get("kind", 0)
				e2.t0 = _t0(a, st, fx)
				e2.sec = i
			out.append(e2)
			if weight >= 2 and st >= 3:
				var b2 = _anchor(i, "b")
				if not b2.is_empty():
					var eb2 = BREACH.place_hole(hull, b2.p, b2.n, R2 * 0.8, sd + 2.1, faction)
					eb2.t0 = _t0(b2, st, fx)
					eb2.sec = i
					if not eb2.has_cut() or _clear_spot(eb2.c, eb2.R):
						out.append(eb2)
		if scar == 4 and st < 4:
			var patch2 = BREACH.surface(a.p, a.n, L * 0.07, sd, BREACH.S_PATCH)
			patch2.t0 = _patch_time[i]
			patch2.sec = i
			patch2.heat = 0.0
			out.append(patch2)
		return out
	if not fx.compat and grade >= 2 and st < 4 and not (scar == 4 and st < 4):
		var R: float = L * (0.05 if grade == 2 else 0.06)
		var e = BREACH.crater(a.p, a.n, R, R * (0.22 if grade == 2 else 0.35), sd, BREACH.S_DENT)
		if faction == "chorus": e.depth *= 0.65
		e.sec = i
		e.t0 = sc.t0
		out.append(e)
		if grade >= 3:
			var slot = BREACH.slot(hull, a.p, a.n, e.t1, L * 0.009, R * 0.75, sd + 2.3)
			slot.style = BREACH.S_FISSURE
			slot.sec = i
			slot.t0 = sc.t0
			out.append(slot)
	if scar == 4 and st < 4:
		var patch = BREACH.surface(a.p, a.n, L * 0.07, sd, BREACH.S_PATCH)
		patch.t0 = _patch_time[i]
		patch.sec = i
		patch.heat = 0.0
		out.append(patch)
	if st < 4 or fx.compat: return out
	var e = BREACH.hole(hull, a.p, a.n, L * BREACH.STAGE4_HOLE_L, 1.0, 0.14, sd)
	e.t0 = _t0(a, st, fx)
	e.sec = i
	if faction == "chorus":
		e.bend = 0.35; e.w = e.R * 0.22; e.buckle = 0.035
	out.append(e)
	if weight >= 2:
		var bt = _anchor(i, "b")
		if bt.is_empty(): return out
		var eb = BREACH.hole(hull, bt.p, bt.n, L * BREACH.STAGE4_HOLE_L, 1.0, 0.12, sd + 2.1)
		eb.t0 = _t0(bt, st, fx)
		eb.sec = i
		out.append(eb)
	return out


# Max shows the entire bounded hit history. Other tiers and scaled-down
# benchmarks keep the stage budget, except on a repaired, scarred section.
# Issue 1235 (Neon audit F1.3): the cap kept the OLDEST marks, so after two early grazes a later torpedo was stored,
# rebuilt for, and never drawn. Heavy marks (blast, ion, ram, a weight 3+ weapon) come first, then the newest; the
# kept marks are returned in their stored order, so the rebuilt geometry does not reshuffle.
func visible_marks(fx) -> Array:
	if fx.quality == "max" and fx.cap_k >= 1.0:
		return _marks.duplicate()
	var pick := {}
	for sec in 3:
		var cap: int = int(round(float([2, 2, 3, 4, 4][stage[sec]]) * fx.cap_k))
		if _scar_stage[sec] > stage[sec]:
			cap = 1 << 20
		var idx: Array = []
		for j in _marks.size():
			if _marks[j].sec == sec:
				idx.append(j)
		idx.sort_custom(func(a: int, b: int) -> bool:
			var ha := _heavy_mark(_marks[a])
			var hb := _heavy_mark(_marks[b])
			if ha != hb:
				return ha
			return a > b)
		for k in mini(cap, idx.size()):
			pick[idx[k]] = true
	var out: Array = []
	for j in _marks.size():
		# a mark with no hull section (one placed by hand, not through add_mark) is never capped
		if pick.has(j) or int(_marks[j].sec) < 0 or int(_marks[j].sec) > 2:
			out.append(_marks[j])
	return out


static func _heavy_mark(e) -> bool:
	return e.style in [BREACH.S_BLAST, BREACH.S_ION, BREACH.S_RAM] or int(e.wt) >= 3


# Old campaign damage is cold plating only. Never run the live damage, hit or sound paths on arrival.
func _seed_campaign_scars(fx, kinds: Array) -> void:
	for i in mini(3, kinds.size()):
		var kind := str(kinds[i])
		var key := hash([_seed, i, kind])
		var sec := HULL.SEC_ENG if kind == "fled" else HULL.SEC_MID + posmod(key, 2)
		var spot: Dictionary = hull.site_sample(sec, key, Vector2(0.1, 1.1), 2.5)
		if spot.is_empty():
			spot = hull.breach_point(sec, 0)
		if spot.is_empty():
			continue
		var burn := kind in ["fled", "melt", "flay", "tidal"]
		var scar = BREACH.surface(spot.p, spot.n, hull.L * (0.085 if burn else 0.07),
			float(posmod(key, 9973)) * 0.01, BREACH.S_SCORCH if burn else BREACH.S_PATCH)
		scar.sec = sec
		scar.t0 = fx.now - 60.0
		scar.heat = 0.0
		scar.wound_kind = int(fac.get("wound_kind", 0))
		_hunter_scars.append(scar)
	if not _hunter_scars.is_empty():
		_dmg_request(fx)


# Rebuild the hull from its original arrays with every section's damage, on a worker thread; apply when done.
func _dmg_request(fx, bypass_queue := false) -> void:
	if fx.get("closed") == true or fx.get("passive") == true:   # issue 1435: a released fx takes no new jobs; 1434: nor the backdrop's
		return
	if _dmg_task >= 0:
		_dmg_dirty = true
		return
	var ents: Array = []
	for i in 3:
		ents.append_array(_ents[i])
	ents.append_array(_hunter_scars)
	ents.append_array(visible_marks(fx))
	var has_pending := false
	for e in ents:
		if not (e as BREACH.Ent).pending_spec.is_empty():
			has_pending = true
			break
	if not has_pending:
		ents = BREACH.cap_holes(ents)
	if fx.compat:
		var flat: Array = []
		for e in ents:
			var copy = BREACH.surface(e.c, e.n, maxf(e.R, e.halo), e.seed_v, e.style)
			copy.t0 = e.t0; copy.sec = e.sec; copy.heat = e.heat
			copy.dir = e.dir; copy.hl = e.hl
			flat.append(copy)
		ents = flat
		has_pending = false
	# A pre-gathered hull has nothing to restore until the first actual rebuild.
	if ents.is_empty() and (_orig.is_empty() or (_orig_prepared and damage_revision == 0)):
		return
	# Issue 4209: enforce BREACH_REBUILD_CAP right before worker submission (dead ships exempt).
	if not bypass_queue and fx.hold_damage_rebuild(self):
		return
	fx._dmg_held.erase(id)
	if _orig.is_empty():
		var t_g := Time.get_ticks_usec()
		_orig = BREACH.gather(self)
		fx.pend("hull_gather", t_g)
		if _orig.is_empty():
			return
	var work := BREACH.RebuildWork.new()
	# Replacing _dmg_job used to free every lip, skin and inside array on the
	# next hit. Release those references on the rebuild worker instead.
	work.retire(_dmg_job.get("out", {}))
	work.surface_cache = _dmg_surface_cache
	_dmg_surface_cache = {}
	# Keep the result holder with the inputs so FX can retire both safely when a battle ends mid-rebuild.
	var job := {"surfs": _orig, "ents": ents, "q": hull.L * 2e-4, "cell": hull.L / 16.0, "ovl": hull.L * 0.0006, "work": work, "hull": hull,
		"organic": faction == "chorus", "wound_kind": int(fac.get("wound_kind", 0)), "flat": fx.compat, "mesh_on_worker": not dead and fx.worker_meshes}
	if has_pending:
		job["clear_feet"] = turret_feet()
		job["clear_doors"] = door_boxes()
		job["v2_on"] = BREACH.v2_on()
	damage_revision += 1
	_dmg_job = job
	_dmg_task = _submit_breach(work, job)
	if DEATH.live_fight:
		DEATH.live_breaches = fx.breach_rebuilds()
	fx.later(fx.now + 0.02, func l_dmg_poll() -> void: _dmg_poll(fx))


static func _breach_high_priority() -> bool: return not (DEATH.live_fight and DEATH.low_lanes() >= 2)

static func rebuild(work: BREACH.RebuildWork, job: Dictionary) -> void:
	UPLOAD_GATE.run_cpu(BREACH.rebuild.bind(work, job), false, work.cancel.stopped, Callable(), true)

static func _submit_breach(work: BREACH.RebuildWork, job: Dictionary, pool = WorkerThreadPool) -> int:
	return pool.add_task(rebuild.bind(work, job), _breach_high_priority(), "breach rebuild")


func _dmg_poll(fx) -> void:
	if _dmg_task < 0:
		return
	if not WorkerThreadPool.is_task_completed(_dmg_task):
		fx.later(fx.now + 0.02, func l_dmg_poll() -> void: _dmg_poll(fx))
		return
	if dead and not fx.paced():
		flush_damage(fx)
	else:
		fx.queue_damage_apply(self, _dmg_task)


# Finish a pending hull rebuild now (waits for the worker): the gallery calls it before a still, so the still shows the
# damage the moment says.
func flush_damage(fx) -> void:
	if _dmg_task < 0 and fx._dmg_held.has(id):
		fx._dmg_held.erase(id)
		_dmg_request(fx, true)
	if _dmg_task < 0:
		return
	var work: BREACH.RebuildWork = _dmg_job["work"]
	if not wait_damage(fx, Time.get_ticks_msec() + fx.WORKER_DRAIN_MS):
		push_warning("[fx] damage rebuild still running at the flush deadline: " + id)
		return
	if gone or (dead and (get_meta("death_hulk", true) or has_meta("death_hidden"))):
		return
	_dmg_surface_cache = work.surface_cache
	_dmg_job["out"] = work.out
	if work.out.has("resolved_map"):
		_dmg_job["ents"] = work.out["resolved_ents"]
		_apply_resolved_ents(work.out["resolved_map"] as Dictionary)
	if dead:
		# The death tell already owns the rendered hull. Hand off the final geometry without changing its mesh or effects.
		_dmg_death_out = work.out
	else:
		var t_ap := Time.get_ticks_usec()
		if BREACH.apply(fx, self, _dmg_job):
			_dmg_drawn_surfs = work.out["surfs"]
		_push_impact_heat(fx)
		if _burning: _burn._clk.w = -1.0; _burn.apply(fx, self, true, 0.0)
		fx.pend("breach_apply", t_ap)
		mark_ms.append([(_dmg_job["ents"] as Array).size(), int(work.out.get("ms", -1)), (Time.get_ticks_usec() - t_ap) / 1000.0])
	_cut_stale = true
	if _dmg_dirty:
		_dmg_dirty = false
		_dmg_request(fx)
	if dead:
		DEATH.damage_settled(fx, self)
	else:
		_cut_refresh(fx)


const CUT_REFRESH := 6.0
var _cut_stale := false
var _cut_t := -1e9
var _cut_pending := false


func _cut_refresh(fx) -> void:
	# A speculative refresh is expensive. Rate-limit the live hull's refreshes, but never split along an old one.
	if dead or gone or damage_pending() or not _cut_stale or has_meta("cut_task"):
		return
	if not has_meta("cut_job") and not has_meta("cut_after_damage"):
		return
	# One due time for both tests: "now - t < 6" can hold while "t + 6 <= now" also holds after rounding, and then
	# fx.later runs the retry at once, which recursed until the stack overflowed (CI, PR 2423, Nov 30).
	var due := _cut_t + CUT_REFRESH
	if fx.now < due:
		if not _cut_pending:
			_cut_pending = true
			fx.later(due, func l_cut_refresh() -> void:
				_cut_pending = false
				_cut_refresh(fx))
		return
	if fx.hold_speculative_cut():
		if not _cut_pending:
			_cut_pending = true
			fx.later(fx.now + fx.SPEC_CUT_RETRY, func l_cut_refresh_held() -> void:
				_cut_pending = false
				_cut_refresh(fx))
		return
	_cut_t = fx.now
	_cut_stale = false
	if has_meta("cut_job"):
		set_meta("cut_prev", get_meta("cut_job"))
		remove_meta("cut_job")
	var t_c := Time.get_ticks_usec()
	DEATH.precompute(fx, self, str(get_meta("cut_after_damage", "blast")), false, null, true)
	if has_meta("cut_task"):
		fx.note_speculative_cut(int(get_meta("cut_task")))
	fx.pend("cut_start", t_c)


# A weapon's own mark on the hull where a shot landed (R43): look and weight pick it, settled hull damage sizes it. lp, ln and
# ldir are the hit point, its normal and the shot's direction in the ship frame. A fresh hit on an old mark of the same
# style grows and reheats it instead of stacking more geometry (_place_mark has the budget).
static func hit_mark_growth(dealt: float) -> float:
	# Keep small hits readable, but let a harder hit from the same gun leave a larger wound. No damage input means legacy size.
	return clampf(sqrt(dealt / 12.0), 0.55, 1.3) if dealt >= 0.0 else 1.0


func _hit_marks(look: String, w: int, lp: Vector3, ln: Vector3, ldir: Vector3, seed_v: float, grow: float,
		section_damage: float) -> Array:
	var marks := BREACH.marks_for(hull, look, w, lp, ln, ldir, seed_v, faction, grow, section_damage)
	if look == "gauss":
		# The two punctures don't merge, and their base recipe only applies growth to the halo.
		for e in marks:
			e.R *= grow
			e.depth *= grow
			e.inf2 *= grow * grow
			e.ov = maxf(e.ov, e.R * 2.2)
			e.tess *= grow
			e.treach *= grow
	return marks


func add_mark(fx, look: String, w: int, lp: Vector3, ln: Vector3, ldir: Vector3, dealt := -1.0,
		heavy_rupture := false) -> void:
	if squadron or weight <= 0 or dead or gone:
		return
	_remember_hull_hit(lp, ln)
	_mark_n += 1
	var t_m := Time.get_ticks_usec()
	var mark_seed := float(posmod(_seed, 997)) * 0.013 + float(_mark_n) * 1.37
	var growth := hit_mark_growth(dealt)
	var es := [] if heavy_rupture else _hit_marks(look, w, lp, ln, ldir, mark_seed,
		growth, 1.0 - section_fraction[hull.section_of(lp.x)])
	if not heavy_rupture and es.is_empty():
		return
	if absf(lp.z) > 1e-3:
		_hull_side = signf(lp.z)
	if heavy_rupture:
		# The layered lip shows the hit immediately. Leave no weapon halo or far-side mark under it.
		if not _try_v2_hole(fx, lp, ln, growth, mark_seed, w):
			return
	else:
		for e in es:
			e.t0 = fx.now
			e.sec = hull.section_of(e.c.x)
			_place_mark(fx, e)
		_v2_heavy_hole(fx, look, w, es)
	_push_impact_heat(fx)
	t_m = fx.pend("mark", t_m)
	_dmg_request(fx)
	fx.pend("dmg_request", t_m)


# R416 5.1 (issue 1741, Wounds V2 on): a heavy hit (torpedo, lance, null lance, star, a gauss entry, or any weight 3+
# weapon) or a heavy layered Chorus rupture on a section under 80% HP opens a real cutout, on an authored hull only, at most
# V2_HOLES_SHIP per ship and V2_HOLES_SEC per section counting the stage cutouts, clear of turrets and bay doors.
func _v2_heavy_hole(fx, look: String, w: int, es: Array) -> void:
	if es.is_empty():
		return
	if not (look in ["torp", "lance", "nlance", "star", "gauss"] or w >= 3):
		return
	# marks_for puts S_GAUSS_IN first. Keep the spalled exit as a mark so it cannot consume a cutout.
	var at = es[0]
	_try_v2_hole(fx, at.c, at.n, at.grow, at.seed_v, w)


func _apply_resolved_ents(rmap: Dictionary) -> void:
	for sec_i in 3:
		var cur: Array = _ents[sec_i]
		var upd: Array = []
		var changed_sec := false
		for e in cur:
			if rmap.has(e):
				changed_sec = true
				var rep = rmap[e]
				if rep != null:
					upd.append(rep)
			else:
				upd.append(e)
		if changed_sec:
			_ents[sec_i] = upd


func _resolve_pending_sections() -> void:
	var all_ents: Array = []
	var any_pending := false
	for i in 3:
		for e in _ents[i]:
			all_ents.append(e)
			if not (e as BREACH.Ent).pending_spec.is_empty():
				any_pending = true
	if not any_pending:
		return
	var resolved := BREACH._resolve_pending_ents(
		{"hull": hull, "clear_feet": turret_feet(), "clear_doors": door_boxes(), "v2_on": BREACH.v2_on()}, all_ents)
	if resolved.has("map"):
		_apply_resolved_ents(resolved["map"] as Dictionary)


func _try_v2_hole(fx, contact: Vector3, normal: Vector3, growth: float, mark_seed: float, w: int) -> bool:
	if not BREACH.v2_on() or fx.compat or not hull.authored:
		return false
	var sec: int = hull.section_of(contact.x)
	if section_fraction[sec] >= 0.8:
		return false
	var confirmed_total := 0
	var confirmed_sec := 0
	var pending_total := 0
	var pending_sec := 0
	for i in 3:
		for x in _ents[i]:
			var e: BREACH.Ent = x
			if e.has_cut() and e.v2 >= 0:
				if e.pending_spec.is_empty():
					confirmed_total += 1
					if e.sec == sec:
						confirmed_sec += 1
				else:
					pending_total += 1
					if e.sec == sec:
						pending_sec += 1
	for x in _marks:
		var e: BREACH.Ent = x
		if e.has_cut() and e.v2 >= 0:
			confirmed_total += 1
			if e.sec == sec:
				confirmed_sec += 1
	if confirmed_total >= BREACH.V2_HOLES_SHIP or confirmed_sec >= BREACH.V2_HOLES_SEC:
		return false
	# Only resolve deferred placeholders when they could tip either cutout cap, so a weapon hit arriving during a
	# pending rebuild is never dropped by planned holes that later fail footprint or turret/door clearance.
	if confirmed_total + pending_total >= BREACH.V2_HOLES_SHIP or confirmed_sec + pending_sec >= BREACH.V2_HOLES_SEC:
		_resolve_pending_sections()
		var all: Array = []
		for i in 3:
			all.append_array(_ents[i])
		all.append_array(_marks)
		if BREACH.count_holes(all) >= BREACH.V2_HOLES_SHIP or BREACH.count_holes(all, sec) >= BREACH.V2_HOLES_SEC:
			return false
	var R: float = hull.L * float(BREACH.V2_HOLE_L[0]) * minf(growth, 1.0)
	if not _clear_spot(contact, R):
		return false
	var eh = BREACH.place_hole(hull, contact, normal, R, mark_seed + 0.77, faction)
	if not eh.has_cut() or not _clear_spot(eh.c, eh.R):
		return false
	eh.t0 = fx.now
	eh.sec = sec
	eh.look = "v2hole"
	eh.wt = maxi(w, 3)
	eh.section_damage = 1.0 - section_fraction[sec]
	_marks.append(eh)
	return true


# One new mark into the ship's list (R43 budget). A repeat of the same style close by (anywhere in the section for a
# torpedo crater or an ion tree) rebuilds the old mark bigger and fresh instead of placing a twin. Entries are never
# changed in place (a worker may be reading them): a grown mark is a new entry. Past SEC_MARK_CAP in a section the
# oldest light mark (shell crater, pockmarks) goes first, then the oldest; past MARK_CAP the oldest on the ship.
func _place_mark(fx, e) -> void:
	var whole_sec: bool = e.style in [BREACH.S_BLAST, BREACH.S_ION]
	for j in _marks.size():
		var o = _marks[j]
		if o.style != e.style or o.sec != e.sec or o.style in [BREACH.S_GAUSS_IN, BREACH.S_GAUSS_OUT]:
			continue
		# The three V2 Null Lance cuts overlap the repeat radius. Reheat the matching cut, not its neighbour.
		if e.style == BREACH.S_NLANCE and e.v2 >= 0 and o.part_i != e.part_i:
			continue
		if whole_sec or o.c.distance_to(e.c) < o.R * 0.8 + e.R * 0.5 + o.hl:
			var g := minf(maxf(o.grow * 1.2, e.grow), BREACH.GROW_MAX)
			var es2 := _hit_marks(o.look, maxi(o.wt, e.wt), o.hit_origin, o.hit_normal, o.ldir, o.seed_v, g, 1.0 - section_fraction[o.sec])
			if o.part_i < es2.size():
				var n2 = es2[o.part_i]
				n2.t0 = fx.now
				n2.sec = o.sec
				_marks.remove_at(j)
				_marks.append(n2)
				return
	_marks.append(e)
	var in_sec: Array = []
	for o in _marks:
		if o.sec == e.sec:
			in_sec.append(o)
	if in_sec.size() > int(BREACH.SEC_MARK_CAP * fx.cap_k):
		var drop = in_sec[0]
		for o in in_sec:
			if o != e and o.style in [BREACH.S_SHELL, BREACH.S_FLAK]:
				drop = o
				break
		_marks.erase(drop)
	while _marks.size() > int(BREACH.MARK_CAP * fx.cap_k):
		_marks.pop_front()


# Read a hull surface once per battle. Fragments keep sampling these original
# UVs even when the damage rebuild and death cut need the changed surface.
var _arr_cache := {}
const STAGE_SURFACE_LIMIT := 128
var _surface_stock := {}


static func shared_arrays_of(arr_cache: Dictionary, surface_stock: Dictionary, asset_key: String, mesh: Mesh, si: int, warm := false) -> Array:
	if mesh == null:
		return []
	if not mesh is ArrayMesh:
		return mesh.surface_get_arrays(si)
	var am := mesh as ArrayMesh
	var key := [am.get_instance_id(), si]
	if not arr_cache.has(key):
		var stock_key := [asset_key, am.get_instance_id(), si] if not asset_key.is_empty() else []
		if not stock_key.is_empty() and surface_stock.has(stock_key):
			var entry: Variant = surface_stock[stock_key]
			surface_stock.erase(stock_key)
			var ref: WeakRef = entry[0] as WeakRef if entry is Array and entry.size() == 2 and entry[0] is WeakRef else null
			if ref != null and ref.get_ref() == am:
				surface_stock[stock_key] = entry
				arr_cache[key] = entry[1]
				return arr_cache[key]
		var arrays := am.surface_get_arrays(si)
		arr_cache[key] = arrays
		if warm and not stock_key.is_empty():
			if surface_stock.size() >= STAGE_SURFACE_LIMIT:
				prune_surface_stock(surface_stock)
			if surface_stock.size() >= STAGE_SURFACE_LIMIT:
				surface_stock.erase(surface_stock.keys()[0])
			surface_stock[stock_key] = [weakref(am), arrays]
	return arr_cache[key]


static func read_surface_arrays(fx, ship_view: Node3D, mesh: Mesh, si: int, warm := false) -> Array:
	if mesh == null:
		return []
	if not HULL.cold_load4() or fx == null or not ("hull_arrays" in fx):
		return mesh.surface_get_arrays(si)
	var arr_cache: Dictionary = fx.hull_arrays
	var use_stock: bool = bool(fx.get("stage_hull_stock")) and ("stage_surface_stock" in fx)
	var stock: Dictionary = fx.stage_surface_stock if use_stock else {}
	var asset_key := ""
	if use_stock and ship_view is SHIP_VIEW and not (ship_view as SHIP_VIEW).hull_res.is_empty():
		asset_key = SHIP_VIEW.hull_asset_key((ship_view as SHIP_VIEW).code, (ship_view as SHIP_VIEW).hull_res)
	return shared_arrays_of(arr_cache, stock, asset_key, mesh, si, warm or use_stock)


func arrays_of(am: ArrayMesh, si: int, warm := false) -> Array:
	return shared_arrays_of(_arr_cache, _surface_stock, stage_asset_key, am, si, warm)


static func prune_surface_stock(stock: Dictionary) -> int:
	var dropped := 0
	for key in stock.keys():
		var entry: Variant = stock[key]
		var ref: WeakRef = entry[0] as WeakRef if entry is Array and entry.size() >= 2 and entry[0] is WeakRef else null
		if ref == null or ref.get_ref() == null:
			stock.erase(key)
			dropped += 1
	return dropped


func damage_surface(fx, mi: MeshInstance3D, si: int, src: Material) -> ShaderMaterial:
	var template: ShaderMaterial = fx.hull_damage_template(src, hull.L, faction == "chorus")
	var key := [mi.get_instance_id(), si]
	var entry: Array = _damage_surfaces.get(key, [])
	if entry.is_empty() or entry[0] != template:
		var surface := template.duplicate() as ShaderMaterial
		# The breach rebuild also applies wear, so the gate travels with the ship's own surface.
		surface.set_meta("fx_metal_wear", HULL.target_substance(faction) == "metal")
		entry = [template, surface]
		_damage_surfaces[key] = entry
		_heat_key = []   # a new surface has not heard of the last hits yet
	return entry[1]


# ---------------------------------------------------------------- impact heat memory (issue 4355)

# What each kind of mark leaves hot. An electrical, acid or repair mark is not hot metal.
const HEAT_STYLES := {BREACH.S_ION: 0.0, BREACH.S_ACID: 0.0, BREACH.S_PATCH: 0.0, BREACH.S_DENT: 0.35, BREACH.S_RAM: 0.5, BREACH.S_FLAK: 0.7}
var _heat_key: Array = []       # the impacts every damage surface holds now
var _heat_from := -INF          # stage cutouts drawn as the ship arrived are old wounds, never fresh ones


# The newest impacts still warm, at most SURFACE.HEAT_MAX: the weapon marks, then the stage cutouts a hit opened.
func _impact_rows(now: float) -> Array:
	var rows: Array = []
	var fresh: Array = []
	for e in _marks:
		fresh.append(e)
	for sec in _ents:
		for e in sec:
			if (e as BREACH.Ent).has_cut() and (e as BREACH.Ent).t0 > _heat_from:
				fresh.append(e)
	for raw in fresh:
		var e: BREACH.Ent = raw
		var weight_k := clampf(0.55 + 0.15 * e.wt, 0.55, 1.0) * clampf(e.heat, 0.0, 1.0) * float(HEAT_STYLES.get(e.style, 1.0))
		var life := SURFACE.heat_life(e.wt)
		if weight_k <= 0.0 or now >= e.t0 + life:
			continue
		var cut := e.has_cut()
		# An open cut glows on its torn lip out past the rim; a mark that opened nothing glows where it was struck.
		var reach := maxf(e.R * (2.1 if cut else 1.5) + e.hl, hull.L * 0.012)
		rows.append([e.t0, Vector4(e.c.x, e.c.y, e.c.z, reach), Vector4(e.t0, life, weight_k, 1.0 if cut else 0.0)])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return rows.slice(0, SURFACE.HEAT_MAX)


# Runs when a hit lands and when its damage reaches the hull, never per frame: the shader cools every impact on its own
# from the battle clock. The mark keeps its own birth time, so a wound the worker opens late is as old as its shot.
func _push_impact_heat(fx) -> void:
	if dead or gone or squadron or hull == null or _damage_surfaces.is_empty() or not SURFACE.enabled():
		return
	var rows := _impact_rows(fx.now)
	if rows == _heat_key:
		return
	if rows.is_empty() and _heat_key.is_empty():
		return
	_heat_key = rows
	var spots := PackedVector4Array()
	var times := PackedVector4Array()
	var until := 0.0
	for row in rows:
		spots.append(row[1])
		times.append(row[2])
		until = maxf(until, row[2].x + row[2].y)
	spots.resize(SURFACE.HEAT_MAX)
	times.resize(SURFACE.HEAT_MAX)
	var hot := SURFACE.heat_colour(fac)
	for key in _damage_surfaces:
		var skin := _damage_surfaces[key][1] as ShaderMaterial
		if not SURFACE.qualifies(SURFACE.source_of(skin)):
			continue   # glow fittings, windows, bay trim, rooms and glass never run hot
		skin.set_shader_parameter("fx_impact_count", rows.size())
		skin.set_shader_parameter("fx_impact_until", until)
		skin.set_shader_parameter("fx_impact", spots)
		skin.set_shader_parameter("fx_impact_at", times)
		skin.set_shader_parameter("fx_impact_col", Vector3(hot.r, hot.g, hot.b))


# A dying ship hands every surface that never took damage from the shared intact skin to its own damage surface, the same
# picture. The death powers a hull down by swapping the shader on a ship's own damage surface (fx_death.gd _power_surface);
# on the shared intact skin that would lose the hull frame its bands, cuts and embers are laid in.
func _shed_intact_skin() -> void:
	if squadron or hull == null or not is_instance_valid(root) or not root.is_inside_tree():
		return
	var to_ship := root.global_transform.affine_inverse()
	for part in meshes:
		if not is_instance_valid(part) or not part is MeshInstance3D or (part as MeshInstance3D).mesh == null or not part.is_inside_tree():
			continue
		var mi: MeshInstance3D = part
		for si in mi.mesh.get_surface_count():
			var worn := mi.get_active_material(si)
			if not SURFACE.is_wrapped(worn):
				continue
			var paint := SURFACE.source_of(worn)
			var key := [mi.get_instance_id(), si]
			var entry: Array = _damage_surfaces.get(key, [])
			if entry.is_empty() or SURFACE.source_of(entry[1]) != paint:
				entry = [null, HULL.damage_material(paint, Transform3D.IDENTITY, {}, hull.L, faction == "chorus")]
				_damage_surfaces[key] = entry
			HULL.set_damage_pose(entry[1], to_ship * mi.global_transform, {})
			mi.set_surface_override_material(si, entry[1])


# Scene readers get the drawn hull. A death cut can also use the final joined rebuild that never touched the scene.
func current_arrays(part, si: int, for_cut := false) -> Array:
	if not is_instance_valid(part) or not part is MeshInstance3D:
		return []
	var mi: MeshInstance3D = part
	var drawn_mesh := mi.mesh
	if drawn_mesh == null:
		return []
	var src := drawn_mesh
	var death_snapshot := for_cut and not _dmg_death_out.is_empty()
	var surfs: Array = _dmg_death_out["surfs"] if death_snapshot else _dmg_drawn_surfs
	for k in _orig.size():
		var sd: Dictionary = _orig[k]
		if sd["mi"] != mi:
			continue
		src = sd["mesh"]
		if int(sd["si"]) == si:
			var has_rebuild: bool = _dmg_death_out["mesh_src"].has(sd["mid"]) if death_snapshot else drawn_mesh != src
			if has_rebuild and k < surfs.size() and surfs[k] != null:
				return surfs[k]
			return sd["arrays"]
	if si < 0 or si >= src.get_surface_count():
		return []
	return arrays_of(src, si) if src is ArrayMesh else src.surface_get_arrays(si)


func damage_pending() -> bool:
	return _dmg_task >= 0


func cut_matches_damage(job: Dictionary) -> bool:
	return not damage_pending() and not job.is_empty() and int(job.get("damage_revision", 0)) == damage_revision


func cancel_damage() -> void:
	if _dmg_task >= 0:
		var work: BREACH.RebuildWork = _dmg_job["work"]
		work.cancel.stop()


# Issue 4313: the ship died with a rebuild on its worker. Nothing draws that wound now, so its meshes must not hold the death
# cut behind the upload gate. The arrays still reach the cut (flush_damage).
func skip_damage_meshes() -> void:
	if _dmg_task >= 0:
		var work: BREACH.RebuildWork = _dmg_job["work"]
		work.cancel.skip_meshes()


func wait_damage(fx, deadline: int) -> bool:
	if _dmg_task < 0:
		return true
	if not fx.worker_ready_before(_dmg_task, deadline):
		return false
	WorkerThreadPool.wait_for_task_completion(_dmg_task)
	_dmg_task = -1
	_dmg_job.erase("work")
	if DEATH.live_fight:
		DEATH.live_breaches = fx.breach_rebuilds()
	return true


func _build_section(fx, i: int, up: bool) -> void:
	_clear_section(i)
	var st: int = stage[i]
	_ents[i] = _plan(fx, i, st, true)
	for e in _ents[i]: e.wound_kind = int(fac.get("wound_kind", 0))
	if not up or st < 1 or fx.compat: return
	if not DEATH.rupture_palette(self).is_empty(): return   # the contact already threw its own wet material
	var a := _anchor(i, "a")
	if a.is_empty(): return
	var wp := to_world(a.p)
	var wn := dir_world(a.n)
	var glow: Color = fac.damage_glow
	# The plates that let go are one small burst of the hull's own pieces. Continuous wounds never flash.
	var flecks := 4 if st < 4 else 12
	for j in flecks:
		if faction == "chorus":
			fx.spr(wp, fx.now, 0.8, glow, 0.3, hull.L * 0.006, hull.L * 0.025, 20, wn * hull.L * 0.035)
		elif faction == "glasswrights":
			fx.spr(wp, fx.now, 0.7, glow, 0.5, hull.L * 0.004, hull.L * 0.009, 16, fx.rcone(wn, 0.8) * hull.L * 0.1)
		elif j == 0:
			_shed(fx, wp, wn, hull.L * (0.11 if st < 4 else 0.17), 0.8, flecks * 2)
	if st == 4 and faction != "chorus":
		for j in 4: DEATH.BEATS.debris(fx, self, wp, fx.now, 2.0, fx.rcone(wn, 0.8) * hull.L * 0.07, hull.L * 0.009, 0.8)


# Issue 4154: a few of this hull's own splinters (fx.motes) off a wound, a cough or a dead mount. `reach` is the burst's width
# in world units; `draws` is what the streaks here used to take from the effects stream, so later effects keep their paths.
func _shed(fx, p: Vector3, axis: Vector3, reach: float, life: float, draws: int, tint := Color.TRANSPARENT) -> void:
	if not fx.motes(p, axis, fx.now, faction, reach / maxf(fx.unit, 1e-4), life, 0.9, tint):
		# the low setting draws no cards: three small cooling points, outside the random stream, as the hits do
		var state: int = fx.rng.state
		var col: Color = tint if tint.a > 0.0 else fx.spark_colour(faction, fx.SparkRole.HULL)
		for j in 3:
			fx.spr(p, fx.now + j * 0.03, life, col, 1.4, reach * 0.05, reach * 0.02, SH.TICK_EMBER, fx.rcone(axis, 0.7) * reach, 2.0, 0.0, 0.0, 4.5)
		fx.rng.state = state
	for i in draws:
		fx.rng.randf()


func _set_burning(fx, on: bool) -> void:
	_want_burning = on; _burning = on; _refresh_damage_emitters(fx); _burn.apply(fx, self, on, 0.0)
func _burn_eligible(fx) -> int:
	if fx == null or fx.passive or dead or gone or squadron or hull == null or not is_instance_valid(root) or not is_instance_valid(_dmg_root) or str(hull.fx_class).to_lower() in ["squadron", "station", "relay", "beacon", "hulk", "asteroid", "planet"]: return 0
	if is_instance_valid(_view): return 0 if (_view.dead or _view.wreck or _view.fleeing > 0.0 or _view.campaign_map or not _view.squad_kind.is_empty()) else (1 if not _view.visible else 2)
	return 2 if root.visible else 1
func _burn_spare_slot(fx) -> bool:
	var n := 0
	for e in _damage_emitters + _fading_emitters:
		var raw_n: Variant = e.get("node")
		if str(e.get("kind", "")) == "fire" and is_instance_valid(raw_n) and raw_n is Node and not (raw_n as Node).is_queued_for_deletion(): n += 1
	return n < damage_caps(fx.cap_k).x
func _burn_site_ok(site: Dictionary, mouths: Array, pad: float) -> bool:
	if site.is_empty(): return false
	var p: Vector3 = site["p"]; var n: Vector3 = site["n"]
	if not p.is_finite() or not n.is_finite() or n.y < 0.35 or not _clear_spot(p, pad): return false
	for mo_v in mouths:
		var mo: Dictionary = mo_v
		if p.distance_to(mo["c"] as Vector3) < float(mo["R"]) * 1.15: return false
	return true
func _burn_site(prev: Dictionary) -> Dictionary:
	if hull == null or hull.tm == null: return {}
	var mouths: Array = BREACH.open_mouths(self); var pad := maxf(float(hull.L) * 0.0115, 0.05)
	if _burn_site_ok(prev, mouths, pad): return prev
	var y_top := float(hull.box.end.y) + 1.0; var bc := hull.box.get_center(); var wz := float(hull.box.size.z); var bx := float(hull.box.size.x); var lim_z := wz * 0.28
	var a1: Dictionary = _anchors.get("a1", {})
	if _burn_site_ok(a1, mouths, pad) and absf((a1["p"] as Vector3).z - bc.z) <= lim_z and (a1["p"] as Vector3).y >= bc.y and (a1["n"] as Vector3).y >= 0.55: return {"p": a1["p"], "n": a1["n"]}
	for mo_v in mouths:
		var mo: Dictionary = mo_v; var mc: Vector3 = mo["c"]; var step := float(mo["R"]) * 1.30
		if (mo["n"] as Vector3).y < 0.35 or absf(mc.z - bc.z) > lim_z: continue
		for d: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]:
			var h := hull.ray(Vector3(mc.x + d.x * step, y_top, mc.z + d.z * step), Vector3.DOWN)
			if _burn_site_ok(h, mouths, pad) and absf((h["p"] as Vector3).z - bc.z) <= lim_z: return h
	for ux in [0.50, 0.44, 0.56, 0.38, 0.62, 0.30, 0.70, 0.22, 0.78]:
		var px := float(hull.box.position.x) + float(ux) * bx
		for uz in [0.0, 0.12, -0.12, 0.24, -0.24]:
			var h := hull.ray(Vector3(px, y_top, bc.z + float(uz) * wz), Vector3.DOWN)
			if _burn_site_ok(h, mouths, pad) and (h["p"] as Vector3).y >= bc.y: return h
	if _burn_site_ok(a1, mouths, pad): return {"p": a1["p"], "n": a1["n"]}
	for sec in [1, 2, 0]:
		for key in [11, 29, 47]:
			var h := hull.site_sample(sec, key, Vector2(0.35, 1.05), 1.5)
			if _burn_site_ok(h, mouths, pad): return h
	return {}


# Issue 232 E12/E13: the caps are now the 4x step measured on the #207 gate scene (the old EVE-derived 1x caps are in
# the fx stress README). The renderer's three sections per ship bound the live count long before these caps, so the
# visible board stays at the measured 2x/4x row; the 4x value is the measured-safe ceiling, not a new art pass.
func damage_caps(k := 1.0) -> Vector2i:
	var c := Vector2i(4, 8) if weight <= 1 else (Vector2i(8, 12) if weight == 2 else Vector2i(12, 16))
	return Vector2i(maxi(1, int(round(c.x * k))), maxi(1, int(round(c.y * k))))


func damage_counts() -> Dictionary:
	var counts := {"fire": 0, "smoke": 0, "vent": 0, "particles": 0}
	for e in _damage_emitters + _fading_emitters:
		if not is_instance_valid(e.get("node")):
			continue
		counts[e.kind] += 1
		counts.particles += e.particles
	if _burn.shown(): counts["fire"] = int(counts["fire"]) + 1; counts["particles"] = int(counts["particles"]) + 1
	return counts


func _has_live_scorch(sec: int) -> bool:
	for e in _damage_emitters:
		if int(e.get("sec", -1)) == sec and e.get("form") == DAMAGE_PLUME.Form.SCORCH:
			var raw_n: Variant = e.get("node")
			if is_instance_valid(raw_n) and raw_n is Node and not (raw_n as Node).is_queued_for_deletion():
				return true
	return false


func _refresh_damage_emitters(fx) -> void:
	var key := str(stage) + str(_burning) + str(fx.compat) + str(_jammed.keys()) + str(_mount_dead.keys()) + str(dead_nozzles)
	if key == _emitter_key: return
	_emitter_key = key
	for i in 3:
		if int(stage[i]) != 1:
			_scorch_spent[i] = false
	for e in _fading_emitters:
		if is_instance_valid(e.get("node")):
			e.node.queue_free()
	_fading_emitters.clear()
	var desired: Array = []
	var caps := damage_caps(fx.cap_k)
	var fires := 0
	var smoke := 0
	if not fx.compat and not squadron:
		# Worst sections claim slots first. Stable ids preserve unchanged emitters.
		for grade in [4, 3, 2, 1]:
			for i in 3:
				var st: int = maxi(stage[i], 3 if _burning and i == 1 else 0)
				if st != grade: continue
				if st >= 3 and fires < caps.x:
					desired.append({"id": "fire%d" % i, "kind": "fire", "sec": i, "st": st})
					fires += 1
				# The hot wound already includes the smoke sheath. Do not draw it again at the same point.
				elif smoke < caps.y and (st != 1 or not _scorch_spent[i] or _has_live_scorch(i)):
					desired.append({"id": "smoke%d" % i, "kind": "smoke", "sec": i, "st": st})
					smoke += 1
		if weight >= 3 and smoke < caps.y:
			for i in 3:
				if stage[i] >= 3 and smoke < caps.y:
					desired.append({"id": "vent%d" % i, "kind": "vent", "sec": i, "st": stage[i]})
					smoke += 1
		# issue 1587: a jammed turret's thin smoke wisp takes a smoke slot (the class caps hold)
		for i in _jammed:
			var jsec: int = int(_jammed[i].get("sec", i))
			if smoke < caps.y and bool(_jammed[i].get("wisp", true)):
				desired.append({"id": "wisp" + str(i), "kind": "smoke", "sec": jsec, "st": stage[jsec], "tur": int(_jammed[i]["k"])})
				smoke += 1
		# issue 1741: a knocked-out slot's fixed mount, and each dead nozzle's bell, smoke the same thin wisp
		for slot in _mount_dead:
			var md: Dictionary = _mount_dead[slot]
			if smoke < caps.y:
				desired.append({"id": "mount%d" % slot, "kind": "smoke", "sec": int(md["sec"]), "st": stage[int(md["sec"])], "mp": md["p"]})
				smoke += 1
		for ni in dead_nozzles:
			if smoke < caps.y:
				desired.append({"id": "bell%d" % ni, "kind": "smoke", "sec": 0, "st": stage[0], "mp": hull.nozzles[ni]["p"]})
				smoke += 1
	var keep: Array = []
	for e in _damage_emitters:
		var raw_n: Variant = e.get("node")
		if not is_instance_valid(raw_n) or not (raw_n is Node) or (raw_n as Node).is_queued_for_deletion():
			continue
		var match_i := -1
		for j in desired.size():
			if desired[j].id == e.id and desired[j].st == e.st: match_i = j; break
		if match_i >= 0:
			keep.append(e)
			desired.remove_at(match_i)
		else:
			# Old emitters fade only when repairing, with no new replacements in
			# the same slot. Stage upgrades move the source inside immediately.
			if stage[e.sec] < e.st and not fx.compat and desired.is_empty():
				e["until"] = fx.now + 0.8
				_fading_emitters.append(e)
			else: e.node.queue_free()
	for e in desired:
		if _build_damage_emitter(fx, e):
			if e.get("form") == DAMAGE_PLUME.Form.SCORCH:
				_scorch_spent[e.sec] = true
			keep.append(e)
	_damage_emitters = keep


func _build_damage_emitter(fx, e: Dictionary) -> bool:
	if e.has("tur") or e.has("mp"):
		_build_wisp(fx, e)
		return true
	if not DEATH.rupture_palette(self).is_empty():
		return false   # the lip and short leak replace the generic heat and haze over this wound
	var a := _anchor(e.sec, "a")
	if a.is_empty(): return false
	var p: Vector3 = a.p
	var n: Vector3 = a.n
	var form := DAMAGE_PLUME.Form.DENT
	var length: float = hull.L * 0.12
	var axis := (n + Vector3.UP * 0.45).normalized()
	if e.kind == "fire":
		form = DAMAGE_PLUME.Form.WOUND
		length = hull.L * (0.19 if e.st == 4 else 0.15)
		if e.st == 4: p -= n * hull.L * 0.018
	elif e.kind == "vent":
		form = DAMAGE_PLUME.Form.VENT
		length = hull.L * 0.19
		axis = n
	elif e.st == 1:
		form = DAMAGE_PLUME.Form.SCORCH
		length = hull.L * 0.075
	elif faction == "eclipse" and e.st == 2:
		# Keep main's narrow, outward ion vent on shallow Eclipse wounds.
		length = hull.L * 0.055
		axis = n
	if faction == "glasswrights":
		# Issue 4048: align Glasswrights coolant vapour cleanly along the broken cane.
		axis = n
		length *= 0.62 if form == DAMAGE_PLUME.Form.VENT else 0.72
	_attach_damage_plume(fx, e, p, axis, length, form)
	if form == DAMAGE_PLUME.Form.WOUND:
		var light_pos: Vector3 = a.p + n * hull.L * 0.025
		e["light"] = fx.light_source(e.node, light_pos - p, _plume_glow(), 0.32,
			0.20, hull.L * 0.13 / fx.unit, e.phase * TAU, true)
	return true


func _plume_glow() -> Color:
	var glow: Color = fac.damage_glow
	if faction == "chorus":
		return chorus_gas(glow)
	if wounds_v2 and faction in ["meridian", "eclipse"]:
		return RUPTURE.light_colour(fac.get("interior", {}))
	return glow


func _plume_profile() -> DAMAGE_PLUME.Profile:
	if faction == "meridian":
		return DAMAGE_PLUME.Profile.ELECTRIC
	if wounds_v2 and faction == "eclipse":
		return DAMAGE_PLUME.Profile.VIOLET
	return DAMAGE_PLUME.Profile.BASE


func _attach_damage_plume(fx, e: Dictionary, p: Vector3, axis: Vector3, length: float, form: DAMAGE_PLUME.Form) -> void:
	var phase := float(posmod(hash(e.id) + _seed, 127)) / 127.0
	var plume := DAMAGE_PLUME.build(fx, _dmg_root, p, axis, length, form,
		fac, phase, "fx_damage_" + e.id, _plume_glow(), _plume_profile())
	e["node"] = plume
	e["mat"] = plume.material_override
	e["particles"] = 1
	e["form"] = form
	e["source"] = p
	e["phase"] = phase


func _update_damage_emitters(fx) -> void:
	if gone or (dead and (has_meta("death_hidden") or has_meta("death_rupture"))):
		for emitters in [_damage_emitters, _fading_emitters]:
			for e in emitters:
				if is_instance_valid(e.get("node")):
					e.node.hide()
					e.node.queue_free()
			emitters.clear()
		_clear_wing_smoke()
		return
	# R459: attached fire and smoke stay on the hull through the tell. Already fading emitters finish normally.
	for j in range(_fading_emitters.size() - 1, -1, -1):
		var e: Dictionary = _fading_emitters[j]
		if not is_instance_valid(e.get("node")):
			_fading_emitters.remove_at(j)
			continue
		var gate: float = clampf((e.until - fx.now) / 0.8, 0.0, 1.0)
		e.mat.set_shader_parameter("gate", gate)
		if e.has("light"):
			e.light["base"] = 0.32 * gate
		if gate <= 0.0:
			e.node.queue_free()
			_fading_emitters.remove_at(j)
	if not dead and squadron:
		if not _squad_smoke or fx.compat:
			_clear_wing_smoke()
		elif not is_instance_valid(_wing_smoke):
			_build_wing_smoke(fx)


func _build_wing_smoke(fx) -> void:
	var visual = root.get("hull")
	var exhaust: Dictionary = visual.damage_exhaust() if is_instance_valid(visual) and visual.has_method("damage_exhaust") else {}
	var parent: Node3D = exhaust.get("parent", _dmg_root)
	var length: float = 1.65
	var p: Vector3
	if exhaust.is_empty():
		# Minimal or legacy wings use their analysed stern, rather than a point between the craft.
		var aft: Dictionary = hull.surface(hull.c, Vector3.LEFT)
		if aft.is_empty():
			return
		p = aft.p
		length = hull.L * 0.55
	else:
		p = exhaust.p
	var phase := float(posmod(_seed, 127)) / 127.0
	_wing_smoke = DAMAGE_PLUME.build(fx, parent, p, Vector3.LEFT, length, DAMAGE_PLUME.Form.WING,
		fac, phase, "fx_wing_damage_smoke", _plume_glow(), _plume_profile())


func _clear_wing_smoke() -> void:
	if is_instance_valid(_wing_smoke):
		_wing_smoke.hide()
		_wing_smoke.queue_free()
	_wing_smoke = null


# ---------------------------------------------------------------- live wounds (issue 1587)
# Neon's Nov 21-22 hull FX audit (issue 1587, Refs #1239 Top 6): a wounded ship looks like a failing warship, not a dimmed
# mesh. View only; the rules never see any of it. Everything here is one-shot pool sprites or a uniform write, except the
# jammed turret's wisp, which takes one of the ship's smoke slots (damage_caps), so steady-state counts do not grow.
#   - engine section at stage 3+: one nozzle (sick_nozzle) gutters with gaps and a plume SICK_LEN as long, and coughs smoke
#     as the ship starts to move
#   - mid or prow section at stage 3+: one turret there freezes off its aim and sags (fx_hull jam_turret), trails a thin
#     wisp and pops a spark every 2 to 4 s; the hull's lights flicker unevenly (fx_flick, multiplied onto the wear's fx_power)
#   - a hit that pushes a section into stage 3 or 4: a one-shot blowout jet of vapour and a few tumbling bits
#   - a felt hull hit (crit, ion, lance, heavy shot): hit_power browns the hull's lights out (fx_flick) for about half a second
const SICK_LEN := 0.6          # the sick nozzle's plume length against the others (the brief: about 40% shorter)
const COUGH_SOUND_GAP := 3.0
const COUGH_GAP := 0.7         # seconds between two coughs of the sick nozzle
const BLOWOUT_LIFE := 1.2


# The sick nozzle's gate (0 to 1) at time t: a steady stutter of dropouts (about a fifth of each cycle near dark) plus a fast
# gutter. Gentler under reduce flashing: no dropouts, a slow sway.
func sick_gate(t: float, reduce := false) -> float:
	var sf := float(posmod(_seed, 997)) * 0.013
	if reduce:
		return 0.6 + 0.15 * sin(t * 3.1 + sf)
	var cyc := fposmod(t * 1.7 + sf, 1.0)
	if cyc < 0.22:
		return 0.12
	var fl := fposmod(sin(t * 29.0 + sf * 7.0) * 43758.5, 1.0)
	return 0.62 + 0.38 * fl


# The sick nozzle coughs as the ship starts to move: smoke (the faction's own kind of smoke) and a few sputter sparks.
func _cough(fx) -> void:
	_cough_next = fx.now + COUGH_GAP
	var nz: Dictionary = hull.nozzles[sick_nozzle]
	var r: float = nz["r"]
	var p := to_world(nz["p"])
	var d := dir_world(nz.get("d", Vector3(-1, 0, 0))).normalized()
	var glow: Color = fac["damage_glow"]
	if faction != "glasswrights":
		var col := Color(0.06, 0.05, 0.045)
		var kind := 3
		if wounds_v2 and faction == "sunward":
			col = Color(0.13, 0.115, 0.10)    # issue 1741: forged-iron drive smoke, grey, never the Hullbreaker soot
		elif faction == "meridian":
			col = Color(0.30, 0.36, 0.44); kind = 7   # issue 1741: the Directorate's cold vapour (no soot, no orange)
		if faction == "eclipse":
			col = Color(0.055, 0.025, 0.09); kind = 8
		elif faction == "chorus":
			col = chorus_gas(glow) * 0.45; kind = 20
		for j in 4:
			fx.spr(p + d * r * 0.5, fx.now + j * 0.06, 0.9 + 0.2 * fx.rng.randf(), col, 0.55, r * 1.1, r * 4.2, kind,
				fx.rcone(d, 0.35) * r * (5.0 + 3.0 * fx.rng.randf()), 2.0)
	var eng_spark_tint: Color = (fac["engine"] as Color) if faction == "eclipse" else Color.TRANSPARENT
	if faction != "chorus":   # issue 1741: a Chorus drive coughs spores, no sparks
		_shed(fx, p + d * r * 0.4, d, r * 4.5, 0.5, 25, eng_spark_tint)
	# Keep the smoke responsive on short moves without repeating the recording.
	if fx.now >= _cough_sound_next:
		_cue(fx, "cough", p)
		_cough_sound_next = fx.now + COUGH_SOUND_GAP
	_wlog(["cough", sick_nozzle, fx.now])


# ---------------------------------------------------------------- capability loss (issue 1741 Milestone 3, R416)
# Behind VS_WOUNDS_V2=1 (rendering/effects/wounds_v2). The rules' own lost systems drive what the hull shows, so a
# "Forward weapons silenced" or "Engines crippled" line in the log has a picture on the ship:
#   - a weapon slot the view holds off (weapons[i].off > 0: a crit's 2, a lost section's 999) jams every turret that slot
#     owns (its hp_w<slot>_* muzzles hang under them) and kills its fixed mounts (one smokes and sparks for the slot);
#     a repair (off back to 0) frees them. Without a weapons list (a bench unit) the old section picker stays.
#   - the drive fails in tiers (engine_tier_for): one nozzle gutters, then one goes dark, then all but one are dark.
#   - a shielded ship whose generator is out (shieldOff, or the midship lost) crackles on the midship plating.
const SICK_LEN_CRIPPLED := 0.35   # the last nozzle's plume when the engines are crippled
const GEN_GAP := Vector2(1.4, 3.0)          # seconds between two generator crackles (reduce flashing: twice as long)


# The drive's damage tier: 1 an engine hit or the engine section at stage 2, 2 at stage 3, 3 at stage 4 (crippled).
static func engine_tier_for(eng_stage: int, engine_hit: bool) -> int:
	if eng_stage >= 4:
		return 3
	if eng_stage == 3:
		return 2
	return 1 if eng_stage == 2 or engine_hit else 0


# Which nozzles gutter and which are dark for this tier (sick_nozzle, dead_nozzles, _sick_len). One nozzle always burns.
func _engine_nozzles() -> void:
	var n: int = hull.nozzles.size()
	if eng_tier <= 0 or n == 0 or squadron:
		sick_nozzle = -1
		return
	sick_nozzle = posmod(_seed, n)
	if eng_tier == 1:
		_sick_len = 0.65
	elif eng_tier == 2:
		_sick_len = SICK_LEN
		if n >= 2:
			dead_nozzles = [(sick_nozzle + 1) % n]
	else:
		_sick_len = SICK_LEN_CRIPPLED
		for ni in n:
			if ni != sick_nozzle:
				dead_nozzles.append(ni)


# What the view says the ship has lost (read in sync; shown when the stages apply, after the volley's hits land).
func _read_capability(u: Dictionary, sec: Dictionary) -> void:
	_exact_slots = u.get("weapons") is Array
	_want_off = {}
	if _exact_slots:
		var ws: Array = u["weapons"]
		for j in ws.size():
			var w = ws[j]
			if w is Dictionary and w.get("off") != null and float(w["off"]) > 0.0:
				_want_off[int(w.get("i", j)) if w.get("i") != null else j] = str(w.get("arc", "")) if w.get("arc") != null else ""
	_want_eng_hit = u.get("engHit") == true
	var mid_lost: bool = sec.get("mid") is Dictionary and (sec["mid"] as Dictionary).get("broken") == true
	_want_gen = shielded and not squadron and (u.get("shieldOff") == true or mid_lost)


func _jam_weapon(k: int, h: int, now: float) -> void:
	var deep := working_fleet and wounds_v2
	var off := ((22.0 if deep else 12.0) + float(h % 13)) * (1.0 if (h >> 4) % 2 == 0 else -1.0)
	var droop := 10.0 + float((h >> 6) % 7) if deep else 4.0 + float((h >> 6) % 4)
	hull.jam_turret(k, hull.turret_yaw(k, now) + off, droop, now, deep)


# One pulse of the faction's baked lamp core, attached to the restored mount. Period zero disables looping.
func _recovery_pulse(fx, p: Vector3) -> void:
	var col: Color = fac["damage_glow"]
	var size: float = hull.L * 0.15
	var still := _reduce_motion()
	var life := 1.2 if fx.reduce_flashing else 0.75
	var bright := 0.85 if fx.reduce_flashing else 1.6
	var phase := float(posmod(_seed, 997)) / 997.0
	var batch := POOLS.Batch.new()
	batch.add(POOLS.quad_shape(), POOLS.pack(Vector4(p.x, p.y, p.z, fx.now),
		Vector4(0, 1, 0, life), Vector4(col.r, col.g, col.b, bright),
		Vector4(size if still else size * 0.35, size, 0, phase),
		Vector4(0, IDLE.STYLE_ID.get(faction, 0), 1 if still else 0, 0)))
	var pulse := batch.build(IDLE.lamp_material(fx), _dmg_root, "fx_recovery")
	fx.later(fx.now + life, func l_end_recovery() -> void:
		if is_instance_valid(pulse):
			pulse.queue_free())


func _refresh_capability(fx) -> void:
	if hull == null or squadron:
		return
	var want: Dictionary = _want_off if _exact_slots else {}
	var knocked := []   # issue 1752: the slots newly off this sync (one knockout sound per ship per sync)
	for slot in _slot_off.keys():
		if want.has(slot):
			continue
		var restored := Vector3.INF
		for key in _jammed.keys():
			if int(_jammed[key].get("slot", -1)) == int(slot):
				var k := int(_jammed[key]["k"])
				hull.unjam_turret(k, fx.now)
				if working_fleet:
					restored = (hull.turrets[k]["xf"] as Transform3D).origin + Vector3.UP * hull.L * 0.035
				_jammed.erase(key)
		if working_fleet and not dead:
			if _mount_dead.has(slot):
				restored = _mount_dead[slot]["p"]
			if restored.is_finite():
				_recovery_pulse(fx, restored)
			_wlog(["slot_repaired", slot, fx.now])
		_mount_dead.erase(slot)
		_slot_off.erase(slot)
		_wlog(["slot_on", slot, fx.now])
	for slot in want:
		if _slot_off.has(slot):
			continue
		var affected := 0
		var ks: Array = hull.turrets_for_slot(int(slot))
		for ti in ks.size():
			var k: int = ks[ti]
			affected |= 1 << hull.turret_section(k)
			if hull.turret_jammed(k):
				continue
			var h := absi(_seed + int(slot) * 7919 + k * 104729)
			_jam_weapon(k, h, fx.now)
			# two wisps per slot at most (the smoke slots are shared with the sections' own smoke)
			_jammed["s%d_t%d" % [int(slot), k]] = {"k": k, "next": fx.now + 1.0 + fx.rng.randf() * 2.0,
				"sec": hull.turret_section(k), "slot": int(slot), "wisp": ti < 2}
		var ms: Array = hull.mounts_for_slot(int(slot))
		if ks.is_empty() and ms.is_empty():
			# a hull with no point for this slot (an old A4 build): the slot's own section by its rules arc (F the prow,
			# P and S the midship, as the rules' section losses), else nothing; counted in the log, never silent
			var sec_for := {"F": HULL.SEC_PROW, "P": HULL.SEC_MID, "S": HULL.SEC_MID}
			var arc := str(want[slot])
			var picked := -1
			if sec_for.has(arc):
				affected |= 1 << int(sec_for[arc])
				# Artoo on PR 1749: only a turret no slot owns (an old hull's turret with no muzzle points); a turret that
				# belongs to a live slot never jams for another slot's loss
				for k in hull.turrets.size():
					if hull.turret_section(k) == int(sec_for[arc]) and not hull.turret_jammed(k) and not hull.turret_owned(k):
						picked = k
						break
			if picked >= 0:
				var h2 := absi(_seed + int(slot) * 7919)
				_jam_weapon(picked, h2, fx.now)
				_jammed["s%d_t%d" % [int(slot), picked]] = {"k": picked, "next": fx.now + 1.0 + fx.rng.randf() * 2.0,
					"sec": hull.turret_section(picked), "slot": int(slot), "wisp": true}
			elif sec_for.has(arc):
				# no unowned turret: the section's plating smokes and sparks for the slot, no gun's state changes
				var sa := _anchor(int(sec_for[arc]), "sc1")
				if not sa.is_empty():
					_mount_dead[slot] = {"p": sa["p"], "n": sa["n"], "sec": int(sec_for[arc]), "next": fx.now + 0.6 + fx.rng.randf() * 1.5}
			_wlog(["slot_fallback", slot, picked])
		if not ms.is_empty() and not _mount_dead.has(slot):
			var pt: Dictionary = ms[ms.size() / 2]
			var mp: Vector3 = pt["p"]
			_mount_dead[slot] = {"p": mp, "n": pt.get("n", Vector3.UP), "sec": hull.section_of(mp.x),
				"next": fx.now + 0.6 + fx.rng.randf() * 1.5}
		for mount in ms:
			affected |= 1 << hull.section_of(mount["p"].x)
		_slot_off[slot] = affected
		_wlog(["slot_off", slot, fx.now])
		knocked.append(slot)
	# issue 1752 / 5335: once per sync, in the ship's faction voice (metal base + non-metal variants)
	if not knocked.is_empty() and _cap_seen and not dead:
		var md = _mount_dead.get(knocked[0])
		_cue(fx, "dmg_turret_knockout", to_world(md["p"]) if md is Dictionary else root.global_position, 1.0, {"variant": faction})
	var g: bool = _want_gen and not dead
	if g != gen_down:
		# issue 1752: the generator's false-to-true edge crackles at full level once; its repeats are quiet
		if g and _cap_seen:
			_cue(fx, "dmg_shield_burnout", root.global_position)
			_gen_loud_at = fx.now
		elif working_fleet and not g and not dead:
			_regen(fx)
			_wlog(["gen_restored", 1, fx.now])
		gen_down = g
		_gen_next = fx.now + 0.15   # the generator's first crackle comes right as it goes
		_wlog(["gen", 1 if g else 0, fx.now])


# Every frame (from _wound_step): sparks at the dead fixed mounts and the failing generator's crackle.
func _capability_step(fx) -> void:
	for slot in _mount_dead:
		var md: Dictionary = _mount_dead[slot]
		if fx.now < float(md["next"]):
			continue
		md["next"] = fx.now + 2.0 + fx.rng.randf() * 2.5
		_wlog(["mount_spark", slot, fx.now])
		if faction == "chorus":
			continue   # flesh: the mount's spore wisp only, no metal sparks (R416 trap 2)
		var p := to_world(md["p"])
		var n := dir_world(md["n"]).normalized()
		_shed(fx, p, n, hull.L * 0.055, 0.5, 15)
	if gen_down and fx.now >= _gen_next:
		var k: float = 2.0 if fx.reduce_flashing else 1.0
		_gen_next = fx.now + (GEN_GAP.x + fx.rng.randf() * (GEN_GAP.y - GEN_GAP.x)) * k
		_gen_crackle(fx)
		# the quiet repeats (the visual's first crackle, 0.15 s after the edge, is covered by the loud one)
		if faction != "chorus" and fx.now - _gen_loud_at > 0.6:
			_cue(fx, "dmg_shield_burnout", root.global_position, 0.35)


# A failed shield emitter spits on the midship plating: a few splinters lit in the shield's own colour (a dim
# local light with it, none under reduce flashing). Small and brief: never a big flash (RULEBOOK 6.2).
func _gen_crackle(fx) -> void:
	if faction == "chorus":
		return   # flesh throws no sparks (R416 trap 2); the Chorus carry no shield today, this keeps it true if one is given
	var a := _anchor(1, "sc0")
	if a.is_empty():
		var c: Dictionary = hull.core_point()
		if c.is_empty():
			return
		a = {"p": c["p"], "n": Vector3.UP}
	var n: Vector3 = (a["n"] as Vector3).normalized()
	var tng := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var p0 := to_world(a["p"] + n * hull.L * 0.004)
	var col: Color = fac.get("shield") if fac.get("shield") is Color else (fac["engine"] as Color)
	col = col.lerp(Color.WHITE, 0.45)
	_shed(fx, p0, dir_world(n + tng * 0.8).normalized(), hull.L * 0.06, 0.45, 10, col)
	if not fx.reduce_flashing:
		fx.light(p0, fx.now, 0.12, 0.9, col, 1)
	_wlog(["gen_arc", 1, fx.now])


# Engines crippled: as the ship tries to move, the dark bells spit a few sparks.
func _stern_sparks(fx) -> void:
	_wlog(["stern_spark", dead_nozzles.size(), fx.now])
	if faction == "chorus":
		return   # a dead Chorus drive only coughs its spores (_cough)
	var eng_spark_tint: Color = (fac["engine"] as Color) if faction == "eclipse" else Color.TRANSPARENT
	for ni in dead_nozzles:
		var nz: Dictionary = hull.nozzles[ni]
		var p := to_world(nz["p"])
		var d := dir_world(nz.get("d", Vector3(-1, 0, 0))).normalized()
		_shed(fx, p, d, float(nz["r"]) * 3.5, 0.5, 15, eng_spark_tint)


# The knocked-out slots as shown, the turrets jammed for them and the slots whose fixed mount smokes (for the checks).
func capability_state() -> Dictionary:
	var tur: Array = []
	for key in _jammed:
		if _jammed[key].has("slot"):
			tur.append(int(_jammed[key]["k"]))
	tur.sort()
	var off: Array = _slot_off.keys()
	off.sort()
	var md: Array = _mount_dead.keys()
	md.sort()
	return {"off": off, "turrets": tur, "mounts": md, "eng_tier": eng_tier, "sick": sick_nozzle,
		"dead_nozzles": dead_nozzles.duplicate(), "gen": gen_down}


func working_fleet_state() -> Dictionary:
	var repaired := []
	for i in 3:
		if _lamp_sections[i] == IDLE.Lamp.PATCHED:
			repaired.append(i)
	var turrets := jammed_turrets()
	turrets.sort()
	var mounts := _mount_dead.keys()
	mounts.sort()
	return {"enabled": working_fleet, "lamp_sections": _lamp_sections.duplicate(), "jammed_turrets": turrets,
		"dead_mounts": mounts, "eng_tier": eng_tier, "gen_down": gen_down, "repaired_sections": repaired,
		"hunter_scars": _hunter_scars.size()}


# Issue 1752: a damage sound through the battle's sound node (fx.sound(), as the missed-shot pass-by), if there is one.
func _cue(fx, name: String, p: Vector3, gain := 1.0, extra := {}) -> void:
	_wlog(["sound", name, fx.now])
	var sx = fx.sound() if fx.has_method("sound") else null
	if sx != null:
		sx.play(name, {"pos": p, "gain": gain}.merged(extra))


# Issue 1752 / 5335 (plan row 3): the stage 4 cutout opening. Every hull vents and shears in its faction voice.
func _breach_sound(fx, i: int) -> void:
	if squadron or weight <= 0 or hull == null or fx.compat or dead:
		return
	var a := _anchor(i, "a")
	if a.is_empty():
		return
	var p := to_world(a.p)
	_cue(fx, "dmg_breach_vent", p)
	_cue(fx, "dmg_breach_shear", p, 1.0, {"variant": faction})


func _wlog(e: Array) -> void:
	if wound_log_on:
		wound_log.append(e)


# Jam one turret in each mid or prow section at stage 3+, free it when the section is repaired below 3.
func _refresh_wounds(fx) -> void:
	if hull == null:
		return
	if wounds_v2 and _exact_slots:
		# issue 1741: the view says which slots are out, so the section's random turret is never jammed
		for sec in [1, 2]:
			if _jammed.has(sec):
				hull.unjam_turret(int(_jammed[sec]["k"]), fx.now)
				_jammed.erase(sec)
		return
	for sec in [1, 2]:
		var hurt: bool = not squadron and int(stage[sec]) >= 3
		if hurt and not _jammed.has(sec):
			var ks: Array = []
			for k in hull.turrets.size():
				if hull.turret_section(k) == sec and not hull.turret_jammed(k):
					ks.append(k)
			if ks.is_empty():
				continue
			var h := absi(_seed + sec * 7919)
			var k: int = ks[h % ks.size()]
			_jam_weapon(k, h, fx.now)
			_jammed[sec] = {"k": k, "next": fx.now + 1.0 + fx.rng.randf() * 2.0, "sec": sec}
		elif not hurt and _jammed.has(sec):
			hull.unjam_turret(int(_jammed[sec]["k"]), fx.now)
			_jammed.erase(sec)


func jammed_turrets() -> Array:
	var out: Array = []
	for sec in _jammed:
		out.append(int(_jammed[sec]["k"]))
	return out


# Jammed turrets and dead mounts/nozzles hand their existing attachment to the shared thin plume.
func _build_wisp(fx, e: Dictionary) -> void:
	var p: Vector3 = (e["mp"] as Vector3) if e.has("mp") else (hull.turrets[int(e["tur"])]["xf"] as Transform3D).origin + Vector3.UP * hull.L * 0.01
	_attach_damage_plume(fx, e, p, Vector3.UP, hull.L * 0.095, DAMAGE_PLUME.Form.WISP)


# Every frame: spark pops on jammed turrets and the hull's uneven power (fx_flick: the damage shader multiplies it onto
# the wear's steady fx_power, so the wear and the death fade keep their own uniform). Written only when it changes.
func _wound_step(fx) -> void:
	if gone:
		return
	if dead:
		_write_flick(1.0)
		return
	if _jammed.is_empty() and _mount_dead.is_empty() and not gen_down and _power_dip == 0.0 \
			and _power_shown == 1.0 and (squadron or (int(stage[1]) < 3 and int(stage[2]) < 3)):
		return
	for sec in _jammed:
		var jm: Dictionary = _jammed[sec]
		if fx.now < float(jm["next"]):
			continue
		jm["next"] = fx.now + 2.0 + fx.rng.randf() * 2.0
		var k: int = jm["k"]
		if faction == "chorus":
			_wlog(["spark", k, fx.now])   # Flesh has no metal spark or spark light. The wisp carries the damage.
			continue
		var p := to_world((hull.turrets[k]["xf"] as Transform3D).origin)
		var sc := Color(0.75, 0.85, 1.0)
		if wounds_v2 and faction == "eclipse":
			sc = (fac["damage_glow"] as Color).lerp(Color.WHITE, 0.4)   # issue 1741: Eclipse sparks in its own violet
		_shed(fx, p, Vector3.UP, hull.L * 0.065, 0.5, 20)
		if not fx.reduce_flashing:
			fx.light(p, fx.now, 0.15, 1.5, sc, 1)
		_wlog(["spark", k, fx.now])
	if wounds_v2:
		_capability_step(fx)
	_write_flick(power_flicker(fx.now, fx.reduce_flashing) * (1.0 - _power_dip))


func track_damage_mesh(mi: MeshInstance3D) -> void:
	var key := mi.get_instance_id()
	if _damage_meshes.has(key):
		return
	_damage_meshes[key] = mi
	mi.set_instance_shader_parameter(&"fx_flick", _power_shown)


func _write_flick(f: float) -> void:
	if f == _power_shown or _damage_meshes.is_empty():
		return
	_power_shown = f
	for key in _damage_meshes:
		var mi = _damage_meshes[key]
		if is_instance_valid(mi):
			(mi as MeshInstance3D).set_instance_shader_parameter(&"fx_flick", f)


# The power multiplier (1 steady) at time t: with mid or prow at stage 3+, uneven brownouts in steps of 1/12 s (a small dip
# most of the time, now and then a deep one). Under reduce flashing, slower and shallower steps. A hit's brownout
# (hit_power) multiplies onto this in _wound_step.
func power_flicker(t: float, reduce := false) -> float:
	var f := 1.0
	if not squadron and (int(stage[1]) >= 3 or int(stage[2]) >= 3):
		var rate := 4.0 if reduce else 12.0
		var n := fposmod(sin(floorf(t * rate) * 12.9898 + float(posmod(_seed, 991))) * 43758.5453, 1.0)
		if n > 0.9:
			f = 0.8 if reduce else 0.5
		elif n > 0.7:
			f = 0.9 if reduce else 0.78
		elif n > 0.45:
			f = 0.95 if reduce else 0.9
	return f


# A section pushed into stage 3 or 4 vents once: a 1.2 s jet of bright vapour along its breach normal, 3 or 4 tumbling
# interior bits and a soft light. One-shot pool sprites only.
func _blowout(fx, i: int) -> void:
	if squadron or hull == null:
		return
	if not DEATH.rupture_palette(self).is_empty():
		_wlog(["blowout", i, fx.now])
		return   # keep the wound and its stage, with no second puff over the contact
	var a := _anchor(i, "a")
	if a.is_empty():
		return
	var p := to_world(a.p)
	var n := dir_world(a.n).normalized()
	var L: float = hull.L
	var glow: Color = fac.damage_glow
	var col := glow.lerp(Color.WHITE, 0.75)
	var kind := 7
	var eclipse_wound := wounds_v2 and faction == "eclipse"
	if eclipse_wound:
		glow = RUPTURE.light_colour(fac.get("interior", {}))
		col = glow
	if faction == "chorus":
		col = chorus_gas(glow) * 0.6; kind = 20
	var heavy := int(stage[i]) == 4
	for j in 7:
		var t: float = fx.now + j * 0.08
		fx.spr(p + n * L * 0.01, t, BLOWOUT_LIFE - j * 0.08, col, 0.55 if heavy else 0.45, L * 0.008, L * (0.06 if heavy else 0.045),
			kind, fx.rcone(n, 0.22) * L * (0.38 - j * 0.03), 1.6)
	for j in 3 + posmod(_seed + i, 2):
		DEATH.BEATS.debris(fx, self, p, fx.now + j * 0.05, 1.6, fx.rcone(n, 0.6) * L * (0.10 + 0.05 * fx.rng.randf()), L * 0.006, 0.5)
	fx.light(p + n * L * 0.03, fx.now, 0.35, 2.5, glow if eclipse_wound else glow.lerp(Color.WHITE, 0.5), 1)
	_wlog(["blowout", i, fx.now])


# Issue 4032: the rules broke a hull third (section_down: 0 eng, 1 mid, 2 prow). A secondary blow-out on that third's
# breach anchor (the authored heavy-hit breach plume, where the faction has one), a deep shudder and kick from that
# spot, a brownout, a 2-frame hit-stop and a small camera punch. The stage 4 wound and its vents stay after it.
func section_break(fx, i: int) -> void:
	if dead or gone or squadron or hull == null or i < 0 or i > 2:
		return
	var a := _anchor(i, "a")
	if a.is_empty():
		a = _anchor(i, "sc0")
	if a.is_empty():
		return
	var lp: Vector3 = a.p
	var p := to_world(lp)
	var n := dir_world(a.n).normalized()
	var k := scale_k()
	var plume: bool = WEAP.COMBAT_VFX.breach_plume(fx, self, p, n, fx.now, k * 1.1, WEAP._impact_response(self), true)
	fx.space_shove(p, p, maxf(8.0, 10.0 * k))
	var liv := _find_living(fx)
	if liv != null:
		liv.spawn_battle_scrap(faction, p, n, _seed, i, k, fx.reduce_motion or _reduce_motion())
	hit_react(fx, SECTION_BREAK_IMPULSE, lp, -(a.n as Vector3), "section")
	hit_power(fx, true, 0.62, 0.55)
	_break_stop(fx, fx.now, fx.now)
	fx.punch(fx.now, 0.008, p)
	fx.shake(fx.now, 0.28, p)
	_cue(fx, "boom_m", p, 0.5, {"variant": faction, "rate": 0.9})
	_wlog(["section_break", i, 1 if plume else 0, fx.now])


static func _find_living(fx) -> Node:
	var host: Node = fx.get_parent() if is_instance_valid(fx) and fx is Node else null
	if host == null: return null
	var w = host.get("world")
	if is_instance_valid(w) and is_instance_valid(w.get("_living")) and w.get("_living").has_method("spawn_battle_scrap"):
		return w.get("_living")
	for sib in host.get_children():
		if sib == fx or not is_instance_valid(sib) or sib.is_queued_for_deletion(): continue
		if sib.has_method("spawn_battle_scrap"): return sib
		var lv = sib.get("_living")
		if is_instance_valid(lv) and lv.has_method("spawn_battle_scrap"): return lv
	return null


# ---------------------------------------------------------------- small events

var _rift_start := -1.0
var _rift_life := 1.0
var _rift_in := false
var _rift_calm := false
var _rift_offset := Vector3.ZERO


func start_rift_pose(at: float, life: float, entering: bool, calm: bool) -> void:
	if not is_instance_valid(hull_pivot) or dead or gone:
		return
	_rift_start = at
	_rift_life = life
	_rift_in = entering
	_rift_calm = calm
	if entering:
		# Hide before the first drawn frame, even for a staggered arrival.
		_apply_rift_pose(0.0, false)


func _step_rift_pose(at: float) -> void:
	if _rift_start < 0.0:
		return
	if dead or at >= _rift_start + _rift_life:
		clear_rift_pose()
		return
	if at < _rift_start:
		return
	var u := smoothstep(0.0, 1.0, (at - _rift_start) / maxf(_rift_life, 0.001))
	_apply_rift_pose(u if _rift_in else 1.0 - u, true)


func _apply_rift_pose(open: float, show_hull: bool) -> void:
	if not is_instance_valid(hull_pivot):
		return
	var pinch := 1.0 - open if not _rift_calm else 0.0
	var off: Vector3 = Vector3.RIGHT * hull.L * pinch * (-0.32 if _rift_in else 0.43)
	hull_pivot.position += off - _rift_offset
	_rift_offset = off
	hull_pivot.scale = Vector3(1.0 + 0.54 * pinch, 1.0 - 0.84 * pinch, 1.0 - 0.91 * pinch)
	hull_pivot.visible = show_hull


func clear_rift_pose() -> void:
	if _rift_start < 0.0:
		return
	_apply_rift_pose(1.0, true)
	_rift_start = -1.0


func tick_flare(fx, kind: String) -> void:
	if dead or gone or hull == null:
		return
	var h: Dictionary = {}
	if kind == "acid":
		var spots: Array = get_meta("acid_spots", [])
		if not spots.is_empty() and spots.back().size() > 2:
			h = {"p": spots.back()[0], "n": spots.back()[2]}
	elif kind == "tidal" and fx.well.is_finite():
		var local_well: Vector3 = xf().affine_inverse() * fx.well
		h = hull.surface(hull.core, (local_well - hull.core).normalized())
	if h.is_empty():
		h = hull.surface_sample(-1, 0.65, "flare")
	if h.is_empty():
		return
	STATUS_TICK.play(fx, self, kind, h)
	# Living and glass hulls keep the motes from the tick, not metal sparks.
	if kind == "tidal" and faction not in ["chorus", "glasswrights"]:
		var wp := to_world(h["p"])
		var k := scale_k()
		var tint: Color = fac.damage_glow if faction == "eclipse" else Color(0.7, 0.8, 1.0)
		_shed(fx, wp, dir_world(h["n"]), 4.5 * k * fx.unit, 1.0, 100, tint)


# A mark's geometry follows the section's actual damage, including repairs.
# Recreate entries rather than mutating entries a worker may be reading.
func _regrade_marks() -> bool:
	var changed := false
	var updated: Array = []
	for e in _marks:
		if e.look == "v2hole":
			updated.append(e)   # a V2 cutout keeps its size: it is not regraded from a weapon look
			continue
		var damage: float = 1.0 - section_fraction[e.sec]
		# issue 1235 (F1.1): regrade only when the size really changes (a repair, or a section badly hurt since), so
		# the sync right after a volley does not rebuild the hull a second time for a few percent
		if absf(BREACH.mark_scale(e.section_damage) - BREACH.mark_scale(damage)) > 0.05:
			var entries := _hit_marks(e.look, e.wt, e.hit_origin, e.hit_normal, e.ldir, e.seed_v, e.grow, damage)
			if e.part_i < entries.size():
				var replacement = entries[e.part_i]
				replacement.t0 = e.t0
				replacement.sec = e.sec
				updated.append(replacement)
				changed = true
		else: updated.append(e)
	if changed:
		_marks = updated
	return changed
