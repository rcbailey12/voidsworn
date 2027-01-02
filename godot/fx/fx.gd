extends Node3D
# Voidsworn effects library (G4). The public calls are documented in API.md; this file is the hub:
#   the effect clock (global shader parameter scene_t) and its hit pause; the GPU particle pools; the emit helpers the
#   recipes use; the event-light pool; the flash budget (WCAG 2.3.2, at most 3 counted flashes a second) and the
#   reduce-flashing mode; the trauma shake; a scheduler for things that must happen when a shot lands; and the ship
#   registry. The looks themselves live in fx_weapons.gd (weapons, impacts), fx_ship.gd (engines, shields, staged
#   damage) and fx_death.gd (deaths, wrecks, physics).

const BREACH := preload("res://fx/fx_breach.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FX_LAYERS := preload("res://fx/fx_layers.gd")   # issue 2419
const LW_BOOK := preload("res://fx/layers/book.gd")   # issue 3123 / 3130: weapon layer atlas warm-up
const POOLS := preload("res://fx/fx_pool.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const HULL := preload("res://fx/fx_hull.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const Parked := preload("res://render/parked.gd")   # issue 4274: left for good, not just paused by an F9 note
const RENDER_LOOK := preload("res://render/look.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const BRACE := preload("res://fx/layers/brace_stance.gd")
const EVENT_PATHS := preload("res://fx/fx_event_paths.gd")
const DAMAGE_PLUME := preload("res://fx/fx_damage_plume.gd")
const DIRECTOR := preload("res://fx/fx_director.gd")   # issue 3063
const GAS_BATCH := preload("res://fx/fx_gas_batch.gd")   # issue 3063
const STAGE_WARM := preload("res://fx/fx_stage_warm.gd")   # issue 3990: what a kept stage's effects have warmed
const SUBSTANCE := preload("res://fx/fx_substance.gd")   # issue 4154: what each hull is made of
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")   # issue 4106: bounded session-persistent FX atlas stock
const WARM_PACE := preload("res://fx/fx_warm_pace.gd")
const UPLOAD_GATE := preload("res://fx/fx_upload_gate.gd")   # issue 4313: a frame's share of worker mesh uploads
const WARMUP_FRAME_BUDGET_US := 12000   # issue 4106: per-frame time slice (12 ms) for async warmup yielding
const WARMUP_THREADED_TIMEOUT_MS := 15000   # issue 4106: overall safety timeout before draining stalled threaded loads
# Issue 3904: the authored looping main-drive burn (R core, G flame body, B outer wash; tools/blender/vfx/drive_plume_3904)
const DRIVE_PLUME_FIELDS := "res://fx/atlases/engines/lw_drive_plume/lw_drive_plume_fields.png"
const SHIP_VIEW := preload("res://render/ship_view.gd")
# Issue 4313: every layer script a fight reaches through load() is resident with this one. A lazy first load parses the
# layer and the big scripts it preloads again (GDScript frees its parser data once a load ends): the first hull hit of a
# battle stopped the main thread 63 to 71 ms for flash.gd, and the load cover paid about 0.4 s for core.gd. Loaded here
# they share the parser data already open, and the main menu reads this whole chain on a loader thread.
const RESIDENT_LAYERS := [preload("res://fx/layers/flash.gd"), preload("res://fx/layers/core.gd"),
	preload("res://fx/layers/debris.gd"), preload("res://fx/layers/muzzle.gd"), preload("res://fx/layers/body.gd"),
	preload("res://fx/layers/trail.gd"), preload("res://fx/layers/impact.gd"), preload("res://fx/layers/shield.gd"),
	preload("res://fx/layers/scorch.gd"), preload("res://fx/fx_combat_vfx.gd"), preload("res://fx/fx_shield_cage.gd")]

# Shared effect kind registry (issue 2176). Numbers are unique within each family, not across families.
# These IDs are packed into particle or mesh data. Keep shipped assignments stable and use named IDs in new emitters.
# PR reservations do not add a shader branch or turn on an effect. The headless registry check reads the shader
# selectors and legacy emitter constants against these assignments.
enum SpriteKind {
	FLASH = 0,
	FLAME = 1,
	FIREBALL_CORE = 2,
	SMOKE = 3,
	ENGINE_CORE = 4,
	SQUIB = 5,
	# No shipped sprite kind uses 6, 9 or 10.
	VENT_GAS = 7,
	SOOT = 8,
	SPUTTER_CORE = 11,
	BEAM_CHARGE = 12,
	BEAM_IMPACT = 13,
	PLASMA_BOLT = 14,
	BIO_GLOB = 15,
	PRISM_GLINT = 16,
	STAR_BALL = 17,
	SOFT_LIFT = 18,
	EMBER = 19,
	ACID_FUME = 20, # Also the existing organic mist mask.
	HEAT_GLOW = 21,
	COIL_GLOW = 22,
	CRAFT = 23,
	DEATH_CORE = 24,
	DEATH_FIRE = 25,
	PLASMA_FIRE = 26, # Existing faction-coloured fire, including Eclipse damage.
	HIT_GAS = 27,
	# 28 is unused on main. The old palette ember reservation did not ship.
	BIO_CONTACT_GLOB = 29, # Reserved for PR 2021 (#1693).
	BOLT_PLASMA = 30, # PR 2133
	BOLT_BIO = 31,
	BOLT_BOMB = 32,
	MUZZLE_BALLISTIC = 33,
	MUZZLE_ENERGY = 34,
	MUZZLE_CRYSTAL = 35,
	MUZZLE_BIO = 36,
	ROCKET_SMOKE = 37,
	TICK_EMBER = 38, # PR 2132
	TICK_DROPLET = 39,
	VENT_JET = 40, # Directional hull rupture (PR 2084).
	NOVA_LEGACY = 41, # Legacy Nova Cannon shell (PR 2069).
	# No shipped sprite kind or reservation uses 42 through 44.
}

enum StreakKind {
	SHELL = 0,
	SPARK = 1, # Legacy emitter ID, routed to SPARK_KIND.
	# Keep legacy gap 2 free.
	FLAME_TONGUE = 3,
	LAS_DART = 4,
	NULL_SLUG = 5, # Own pool and shader.
	BIO_DROPLET = 6,
	MOLTEN_DRIP = 7, # Legacy emitter ID, routed to SPARK_KIND.
	SPARK_KIND = 8, # Shared spark pool (PR 2049), also used by hull hits.
	BOLT_SHELL = 9, # PR 2133
	BOLT_ENERGY = 10,
	BOLT_CRYSTAL = 11,
	BOLT_SCRAP = 12,
}

enum RingKind {
	SMOKE = 0,
	SHOCKWAVE = 1,
	SOFT_POP = 2,
	THIN_PALE = 3,
	HEX_CELL = 4,
	DEATH_FRONT = 5, # PR 2128
	HARMONIC = 6, # PR 2136
	RIFT_VENT = 7,
	RIFT_BLOOM = 8,
	RIFT_FACET = 9,
	RIFT_FOLD = 10,
	RIFT_ARCH = 11, # PR 2069
	RIFT_SCAN = 12,
}

enum RibbonKind {
	PLUME = 0,
	TRAIL = 1,
	LANCE = 2,
	SPUTTER_PLUME = 3,
	# Keep legacy gap 4 free.
	ION = 5,
	DOOM_LIGHTNING = 6,
	PULSAR = 7,
	NEEDLE = 8,
	TENDRIL = 9,
	ECLIPSE_ARC = 10, # Own pool and shader.
	NULL_LANCE = 11, # Already shipped. PR 2136 extends it.
}

enum DistortKind {
	RING = 0,
	HAZE = 1,
	BEAM = 2, # PR 2136
}

# Shared HOLE and MARK surface styles, not the mesh-cut kinds (K_*) or the faction wound modes.
enum BreachStyle {
	BREACH = 0,
	BURN = 1,
	SHELL = 2,
	PLASMA = 3,
	GAUSS_IN = 4,
	GAUSS_OUT = 5,
	BLAST = 6,
	FLAK = 7,
	ACID = 8,
	ION = 9,
	RAM = 10,
	DENT = 12,
	SCORCH = 13,
	PATCH = 14,
	FISSURE = 15,
	PRISM = 16,
	STAR = 17,
	NLANCE = 18, # PR 2136 also uses this style for its V2-off fallback.
}

signal torpedo_shot_down(pos: Vector3)
signal pd_intercept_fired(defender_id: String, muzzle: Vector3, release_at: float)

# Faction colours and styles come from data (fx/faction_looks.json via fx/faction_look.gd; API.md 15), so a faction's
# palette can change without touching code. Styles are Claude's calls (vetoable).
const FLOOK := preload("res://fx/faction_look.gd")
const SPECIAL := preload("res://fx/fx_special.gd")
const LIGHT_K := 0.9
const LIGHT_REACH := 30.0   # an event light's standing reach in world units (hexes are 17.3 across)
# Issue 461: a light given its own reach also falls off more slowly (Godot's omni light dims as distance to the power of
# its attenuation). Bench round 1: at the standing 1.2 a torpedo's light changed a cruiser parked 15 units away by under
# 1 percent, so the reach alone lit nothing; at 0.6 the neighbour is lit about five times as much.
const LIGHT_ATTEN := 1.2
const REACH_ATTEN := 0.6
# Issue 4337 (Pilot A): role-tuned weapon/blast light_specular (Godot default 0.5 lifted to ~1.8-2.2; light_size stays 0.0).
const LIGHT_SPEC_BASE := 0.5
const LIGHT_SPEC_CHARGE := 1.80
const LIGHT_SPEC_MUZZLE := 1.85
const LIGHT_SPEC_WEAPON := 1.95
const LIGHT_SPEC_BEAM := 2.10
const LIGHT_SPEC_BLAST := 2.20
const LIGHT_SPEC_TRANSIT := 1.90
const LIGHT_SPEC_CALM_CAP := 0.5
# Issue 4591: how Reduce Flashing softens an event light: its share of the peak, the shortest rise and fall of a sustained
# light, and the fall of a charge light, which otherwise stops dead at its peak.
const CALM_LIGHT_K := 0.45
const CALM_LIGHT_RAMP_S := 0.15
const CALM_CHARGE_FALL_S := 0.2
# Issue 4352 (Pilot C): a gun's or a heavy hit's light starts white-hot with a harder glint and cools within HOT_LIGHT_S.
const HOT_LIGHT_S := 0.22
const HOT_SPEC := 2.5
const HOT_SPEC_HEAVY := 3.0
# Issue 4337 (Pilot A): genuine heavy blast gate for Max-quality combat SSIL bounce (above HULL_LIGHT 7.9 so ordinary
# shots never toggle SSIL/SSAO; matches FLASH_LIGHT, blast_shadow deaths/novas, and wide-reach ordnance blasts).
const SSIL_BLAST_PEAK := 8.0
const SSIL_BLAST_REACH := 26.0
const SSIL_BLAST_REACH_PEAK := 1.5
const SSIL_COMBAT_HOLD_S := 0.35
# Issue 4194 (LD-13): transit lights, the shadowless omnis that ride a glowing round across the board or sit on a live beam
# where it passes a hull. Their own small pool, so they can never take a slot from a hit, a death or a muzzle flash. Every
# peak stays under FLASH_LIGHT, so a passing round never counts as a flash.
const TRANSIT_CAP := {"max": 8, "high": 3}   # lights at once; any other quality (Low, the Compatibility renderer) has none
const TRANSIT_BEAM_MAX := 3                  # of those, at most this many sit on beams, and never two on one hull
# What they reach: live hulls. Every hull surface draws on layer 1 and joins a rim layer (look_rim.gd); the Glasswright
# pearl stays on layer 1 alone, so a rim-only mask would leave that fleet dark. Never the campaign map's layers or the
# staging layer. The sky and planets share layer 1 but sit far past any transit light's range.
const TRANSIT_MASK := 1 | RENDER_LOOK.RIM_LAYER | RENDER_LOOK.RIM_SOFT_LAYER
const TRANSIT_PASS_REACH := 14.0             # world units from a beam to a hull's side for the beam to light that hull
const TRANSIT_BEAM_END := 6.0                # the muzzle and impact lights already cover this much of each end
const TRANSIT_SCAN := 0.1                    # effect seconds between looks for hulls a beam has come near
const TRANSIT_HOLD := 1.25                   # a light already on outranks an equal newcomer, so two never trade places
const FLASH_WINDOW := 0.12   # flashes this close are one event (a salvo landing together)
const FLASH_CAP := 3         # counted flashes in any rolling second (WCAG 2.3.1 general flash threshold)
const FLASH_ROUTINE_CAP := FLASH_CAP - 1   # R466: leave the last slot for a hero beat
const FLASH_I := 4.0         # sprite intensity from which a short flash-like sprite counts (dimmer pops are free)
const FLASH_LIGHT := 8.0     # light peak from which a decaying event light counts (it lights a big patch of hull)

# --- the flash counter's assumptions, all in one place (issue 504; W3C Understanding SC 2.3.1)
# W3C counts a general flash only when "the combined area of flashes occurring concurrently" passes ".006 steradians
# within any 10 degree visual field on the screen (25% of any 10 degree visual field on the screen) at typical viewing
# distance". That is a viewing angle, so it depends on the screen and how far away the player sits, not on pixels.
# The defaults are the cautious end of a desk set-up: a 32 inch 16:9 screen seen from 24 inches. A bigger screen or a
# closer seat makes the 10 degree box smaller on screen, so set these to the real set-up (setup opts "screen_in",
# "view_in") only when it is known; smaller numbers here are never safer than the truth.
var flash_screen_in := 32.0         # screen diagonal, inches
var flash_aspect := 16.0 / 9.0      # screen width over height
var flash_view_in := 24.0           # eye to screen, inches
const FLASH_FIELD_DEG := 10.0       # W3C's visual field
# The limit itself (flash_limit_px2): the smaller of two readings of the guideline, so the stricter one always holds:
#  - its own number, ".006 steradians", turned into screen pixels through the screen size and distance above (one
#    pixel at the screen centre spans pixel pitch / distance radians, so 0.006 sr is 0.006 / (that)^2 pixels);
#  - a quarter of its own rectangle estimate of the field ("a 341 x 256 pixel rectangle" at 1024 x 768, so 10 degrees
#    wide and 256/341 of that tall), at the same scale.
# Default set-up at 1080 lines: 16,376 px2 by the steradians, 15,606 px2 by the rectangle; the rectangle's is used.
# (A quarter of a 10 by 10 degree square, 20,880 px2, would be 27 to 34 percent too generous: never use it.)
const FLASH_SR := 0.006             # W3C: the combined flashing area allowed in any 10 degree field
const FLASH_W3C_BOX := Vector2(341.0, 256.0)   # W3C's rectangle estimate of a 10 degree field at 1024 x 768
const FLASH_W3C_SHARE := 0.25       # W3C: "25% of any 10 degree visual field"
# Where flashes are gathered: a 10 by 10 degree square tested on a lattice with steps of a quarter of its side, each
# tested square one step wider than that (so any real field, wherever it sits, lies inside a tested one). A bigger
# window only gathers more flash area against the same limit, which is the safe direction.
const FLASH_GRID_DIV := 4
var flash_cands: Array = []         # bright sprites drawn recently: [T, life, x, y, d] (viewport pixels)
var flash_area_log: Array = []      # tests: every bright-flash request [T, x, y, d, lit_max, counted 0/1, drawn bright 0/1, life]
# (x, y, d are -1 when unknown, lit_max -1 when not measured). The staging of death beats is tested on these requests;
# flash_log stays the record of counted flashes, the safety events.
var flash_area_logging := false

# --- settings (API.md 1, 8)
var quality = "max"
var _sfx: Node
# Issue 1077 (on since Ryan's yes on pass 6, Nov 20 2026): a big hull strains along one ragged crack before it splits, and
# its wreck stays grouped where it broke. rendering/effects/death_story="off" or VS_DEATH_STORY=off turns it off.
var death_story := false
var _calm_at := -1.0e9        # effect time Reduce Flashing last came on (issue 4727)
var _calm_off_at := -1.0e9
var reduce_flashing = false:
	set(v):
		var want := bool(v)
		if want != bool(reduce_flashing):
			if not want:
				_calm_off_at = now
			elif _calm_off_at != now:
				_calm_at = now
		reduce_flashing = v
		RenderingServer.global_shader_parameter_set(&"fx_calm", 1.0 if v else 0.0)
		_redraw_hot_lights()
var shake_scale = 1.0
# issue 1582: Reduce motion (the battle sets it): wing attack passes dive gently and never bank
var reduce_motion: bool = false:
	set(value):
		reduce_motion = value
		var pool: RestPool = pools.get("dst")
		if pool != null:
			# Resting pools temporarily wear the ring shader. Update the real material.
			var mat := (pool._own if pool.resting else pool.mi.material_override) as ShaderMaterial
			mat.set_shader_parameter("beam_still", float(value))
# F3: scale of every effect's minimum on-screen size (fx_shaders px_world): 1 on (default), 0 off (the r19 look)
var min_px = 1.0:
	set(v):
		min_px = maxf(0.0, v)
		RenderingServer.global_shader_parameter_set(&"fx_px", min_px)
var unit = 1.0
var starboard_z = 1
var compat := false
# Issue 232 damage stress: a multiplier on the shipped damage caps (marks, section marks and persistent fire/smoke/vent
# emitters). 1.0 is the shipped game; the stress bench sets 2 and 4 to find where the frame budget binds.
var cap_k := 1.0
# Issue 232 weapon timing sheet (E31): the effect-loop pins. These are the shipped values; the sheet bench sets a second
# set (one alternate) without touching the game's defaults.
var timing := {"ripple": 0.08, "shell_speed": 160.0, "lance": 0.7, "charge": 0.25, "shield": 0.6}
# Issue 281 vent gas: the shipped look is Cone B, a tight forward cone of gas and sparks along the barrel. "today" draws
# the pre-Cone-B baked gas cell and is only set by the review capture to shoot the before stills; the game leaves it "".
var vent_look := ""
# Issue 4197: the Nova look battles play. The bench can set "crown_lance" to compare; an unknown name plays the default.
var nova_look := SPECIAL.NOVA_DEFAULT
# Optional comparison folder (VS_FX_ATLAS). The production macro, torpedo and death cores load the picked B atlases
# directly from fx/atlases/rebake; they require no environment switch.
var fx_atlas := ""
# Issue 281 stray-puff guard: when a test sets check_radius, every weapon/vent/thruster gas spawn records its world
# position and its source ship (fx_weapons.gd and fx_ship.gd call record_spawn), and stray_spawns() reports any that
# landed more than a small share of that ship's hull length from its real plating (see record_spawn).
var check_radius := false
var effect_spawns: Array = []
# Optional headless probe. Each row keeps the real hull and the emission point in its analysis frame.
var surface_origins: Variant = null
var well = Vector3.INF     # the dead star, when the board has one (world.gd sets it): tidal deaths fall toward it
var event_paths := EVENT_PATHS.new()
var dstate = {}
var manual = false
var camera: Camera3D = null
var apply_shake = true

# --- clock
var now = 0.0
var space_shoves: Array[Dictionary] = []
var shove_limit := 0   # living terrain opts in only with a wake and something to move
var dt := 0.0          # effect seconds advanced by the most recent step
var _speed = 1.0
var _pause_until = -1.0   # effect time; checks hold a pause open with it
var _pause_left = 0.0      # issue 1558 item 4: the hit pause in real seconds, so it lasts the same at any frame rate
var _pause_depth = 1.0
const SPEED_EASE := 55.0  # 1 - exp(-k / 60) = 0.6: the old per-frame lerp at 60 fps, now the same at every frame rate
var _death_slow_left = 0.0  # real seconds, never Engine.time_scale
var _death_hurry_until = -1.0

# --- storage
var pools = {}
# Issue 4308: false under VS_LOSSLESS_PERF4=0, which runs the older, slower paths that draw the same battle (setup reads it).
var perf4 := true
var perf5 := true   # issue 4313: VS_LOSSLESS_PERF5=0 takes the older paths
var perf6 := true   # issue 4326: VS_LOSSLESS_PERF6=0 likewise
var visual_pilot_c := true   # issue 4352: VS_VISUAL_PILOT_C=0 draws muzzles, shield hits, rounds and hits as before
var probe_sync := false   # the bench's --probe-sync: time the wait for the render thread at the start of each step
var time_impacts := false   # the bench's: split each impact's time, and "later" (issue 4958), into parts (impact_part)
var probe_setup := false   # the bench's (issue 4958): make the renderer do its waiting setup just before and after _show_lights
var _probe_us := 0         # what those took this step, left out of the step's own timers
var _pose_windows := 0
var ships = {}
var _brace := BRACE.new()
var wrecks: Array = []
var phys_root: Node3D
var notes: PackedStringArray = []
var stats = {"volleys": 0, "deaths": 0}
# Issue 3063: thins background effects by camera distance, load and the frame gate; the key shot stays whole
var director = DIRECTOR.new()
var gas_batch = null   # issue 3063: background gas puffs, one MultiMesh (fx_gas_batch.gd)
var flip_batches := {}   # issue 3063: kind -> background weapon gas flipbooks, one MultiMesh each (fx_flipbook_batch.gd)
var rng = RandomNumberGenerator.new()

# --- lights
var _lpool: Array = []
var _lev: Array = []        # [pos, t0, life, peak, col, shape, reach, started]
var _lsrc: Array = []       # persistent: {node, off, col, base, flick, seed}
var _tpool: Array = []      # issue 4194: the transit OmniLight3D nodes, made once in setup
var _transit: Array = []    # issue 4194: live rows, each a round's path, a torpedo's record or a beam's pose
var _transit_calm := false  # issue 5413: whether live _tpool energies already carry CALM_LIGHT_K
var _lit: Array = []        # issue 4194: one row a drawn light, refilled lazily on top_combat_lights
var _lit_pos := PackedVector3Array()
var _lit_col := PackedColorArray()
var _lit_energy := PackedFloat32Array()
var _lit_range := PackedFloat32Array()
var _lit_range_sq := PackedFloat32Array()
var _lit_atten := PackedFloat32Array()
var _lit_peak := PackedFloat32Array()
var _lit_idx := PackedInt32Array()
var _lit_n := 0             # how many of them are live now
# its scratch, kept between calls. Issue 4256 (4211 follow-up 2): 64-bit, as the scores are computed, so a near tie for
# fourth place is never rounded into a flip when it is stored and compared again
var _lit_scores := PackedFloat64Array()
var _lit_step := -1

# --- feel
var _shakes: Array = []     # [t, amount, pos, seconds it lasts]
var _pauses: Array = []     # [t, frames]
var _flashes: PackedFloat64Array = []
var flash_log: PackedFloat64Array = []   # every counted flash (tests check the 3-a-second cap)
var _refused: PackedFloat64Array = []    # flashes the budget turned down (matching lights soften)
# opus_check_524b (issue 558): a yielded gun flash still draws a soft flash, which is one flash under WCAG 2.3.1. These are
# remembered per field so the soft ones are bounded too: [T, screen x, screen y]. flash_lift is true after a flash_at call
# that refused a flash in a field already holding FLASH_CAP flashes in the last second; the caller then draws no peak at all.
var _soft_mem: Array = []
var flash_lift := false
var _later: Array = []      # min-heap of [t, callable, insertion order]
var _later_serial := 0
var _soft_due: Array[Callable] = []   # issue 4171: due cosmetic callbacks waiting for frame time, oldest first (later_soft)
var _shake_off = Vector2.ZERO
var _punches: Array = []    # [t, amount, real age (-1 while it waits)] (F3 zoom punch)
var _kick = 0.0             # the zoom punch now (share of the field of view taken off)
var _fov_base = -1.0        # the camera's own field of view, under the punch
var _fov_set = -1.0         # what the punch last wrote
# R367 (issue 1399): straight after an Eclipse core flash the whole scene dims a little for a fifth of a second (never
# under reduce flashing). Eclipse only: the general capital dim option of issue 462 is gone (R389, issue 1509).
const DIM_LIFE := 0.20
const DIM_DEPTH := 0.35
var _dim_veil: MeshInstance3D = null
var _dim_t0 := -1.0

static var _globals_added := false
static var _live_ids: Array = []    # instance ids of live fx nodes (ids, not references, so nothing is kept alive)
var hull_arrays := {}
var _damage_templates := {}
var _power_templates := {}
var _dark_interiors := {}
var _wreck_interiors := {}
const WRECK_SOOT := 0.33   # issue 1077: a strained wreck's insides, a third as bright
var defer_initial_cuts := false
# Issue 3197: a headless bot battle builds its ships in one main-thread call (no load slicing). An uncached fitted shield
# skin baked there froze the game for 1.5 s a hull, up to 37 s on a busy machine, so the export's bot run overran and
# battles softlocked in their load. With this on, the skin bakes on a worker like the sliced load's; the ship shows the
# egg until step() installs the skin.
var async_shield_skins := false
var cut_abort := DEATH.CutAbort.new()   # shared by this battle's cuts and shield skins
# issue 1434 (LOAD13: the title backdrop built hull damage and death piece shaders in one 7.7 s frame): the title backdrop
# never fights, so a passive fx cuts no hull for a death and builds no damage surfaces
var passive := false
# issue 1434: with defer_initial_cuts, add_ship leaves each shield for prepare_battle_hulls (battle.gd sets it for its load)
var defer_shields := false
var warmup_batch := 0   # issue 1434: warm meshes revealed this many per frame (0: all at once); battle.gd sets 2
var _piece_builds: Array = []
var _shield_jobs := {}
var _scrap_tasks := {}   # issue 4109: WorkerThreadPool tid -> PILOT.ScrapWork for off-thread pilot scrap painting
const LOAD_PIECE_BUDGET := 16000  # microseconds per frame while the cover is up
const LOAD_CUT_LIMIT := 8
const LOAD_WORKER_LIMIT_MS := 25_000
const WORKER_DRAIN_MS := 2_000


static func register_globals() -> void:
	_globals_added = true


func _ready() -> void:
	register_globals()
	_live_ids.append(get_instance_id())


func _enter_tree() -> void:
	if closed:
		cut_abort = DEATH.CutAbort.new()
	closed = false


# issue 1434: the warm-up's root while it fills out of the tree, and its meshes waiting to enter (Artoo on PR 1445: a
# battle closed mid warm-up must not leave them orphaned, the coroutine may never resume)
var _warm_off_tree: Node = null
var _warm_parked: Array = []   # [mesh, its parent]


# Out of the tree no exit signal or release() walk reaches these, so each keeps its paint here (keep_surface_paint).
func _free_warm_parked() -> void:
	for pk in _warm_parked:
		if is_instance_valid(pk[0]) and not (pk[0] as Node).is_inside_tree():
			keep_surface_paint(pk[0])
			(pk[0] as Node).free()
	_warm_parked = []
	if is_instance_valid(_warm_off_tree) and not _warm_off_tree.is_inside_tree():
		keep_surface_paint(_warm_off_tree)
		_warm_off_tree.free()
	_warm_off_tree = null


func _exit_tree() -> void:
	_free_warm_parked()
	# The world can outlive this fx (look bench battles share the root world). Issue 3055: a parked stage woke it at the
	# park; freed later in slices, the space belongs to the battle loading by then, so it is left as that fx set it.
	if not stage_parked:
		_set_physics_awake(true)
	# Issue 1435: leaving a battle no longer waits here for the death cut, shield and damage jobs (5.7 to 6.5 s on the
	# caller with one A16 cut out). The jobs still running are retired with their inputs held and reaped over the
	# next frames; quit drains them all before the rendering server goes (clear_static, and the root's exit as a backstop).
	release(false)


# Issue 1435: once released, this fx takes no new background jobs (death cuts, shield skins, hull damage rebuilds).
var closed := false
# Released jobs and cut helpers. Keep any inputs no longer held by the job's original owner.
# Each tid is waited for once it is complete (an unawaited task keeps its job alive to the end of the process).
static var _retired: Array = []
static var _exit_hooked := false


# Only explicit drains may wait, using one deadline for the entire batch. Never pass an unfinished task to Godot's
# blocking join. The reaper keeps the inputs alive if a task misses the deadline.
static func worker_ready_before(tid: int, deadline_ms: int) -> bool:
	while not WorkerThreadPool.is_task_completed(tid):
		if Time.get_ticks_msec() >= deadline_ms:
			return false
		OS.delay_usec(1000)
	return true


var released := false   # Unlike a parked encounter, a released stage has no effects pools.


# Issue 4319: a mesh node lets go of its own surface materials before the renderer lets go of the node, so a wreck or
# stand-in holding the last ref leaves a drawn instance pointing at freed materials ("material is null" in a headless
# run, one per surface). Its metadata goes last, so a ref there outlives the instance. As issue 3171 does for stations.
static func keep_surface_paint(top: Node) -> void:
	var meshes := top.find_children("*", "MeshInstance3D", true, false)
	if top is MeshInstance3D:
		meshes.append(top)
	for mi: MeshInstance3D in meshes:
		var paint: Array[Material] = []
		for i in mi.get_surface_override_material_count():
			var own := mi.get_surface_override_material(i)
			if own != null:
				paint.append(own)
		if not paint.is_empty():
			mi.set_meta("fx_surface_paint", paint)


# A node leaving to be deleted, during the battle or by main once the stage is parked (freed at once there, never queued).
# One only moving in a battle (a pooled picture) keeps nothing extra.
func _on_child_leaving(node: Node) -> void:
	if stage_parked or node.is_queued_for_deletion():
		keep_surface_paint(node)


func release(wait := true) -> void:
	_brace.clear()
	set_shove_limit(0)
	keep_surface_paint(self)   # the whole battle is about to be deleted
	released = true
	var t_rel := Time.get_ticks_usec()
	var deadline := Time.get_ticks_msec() + WORKER_DRAIN_MS if wait else 0
	closed = true
	cut_abort.cancel()
	_pace_workers(false)
	attach_report(true)
	_clear_opening_cuts()
	LW_BOOK.warm_settle(self)   # issue 3123: take back any finished weapon atlas loads on early release
	ATLAS_STOCK.settle_ready()   # issue 4106: take back finished threaded atlas loads without blocking
	ATLAS_STOCK.set_active_factions([])   # issue 4106: allow LRU eviction after battle teardown
	_end_arrivals()
	_say_post_cover()
	_set_warm_phase("boot")
	_end_dim()
	var tids: Array = []
	var keep: Array = []
	for tid in _death_cut_tasks.keys():
		if not join_death_cut(tid, deadline):
			tids.append(tid)
	_death_cut_tasks.clear()
	_cut_turns.clear()
	_fast_turns.clear()
	for job in _shield_jobs.values():
		if worker_ready_before(job["task"], deadline):
			WorkerThreadPool.wait_for_task_completion(job["task"])
		else:
			tids.append(job["task"])
	_shield_jobs.clear()
	for tid in _scrap_tasks.keys():
		var work = _scrap_tasks[tid]
		if work != null and "cancelled" in work:
			work.cancelled = true
		if worker_ready_before(tid, deadline):
			WorkerThreadPool.wait_for_task_completion(tid)
		else:
			tids.append(tid)
			if work != null:
				keep.append(work)
	_scrap_tasks.clear()
	for id in ships:
		var s = ships[id]
		_clear_thrust_spark_sink(s.root)
		s.clear_rift_pose()
		s.end_brownout()
		s.cancel_damage()
		if not s.wait_damage(self, deadline):
			tids.append(s._dmg_task)
			keep.append(s._dmg_job)
			s._dmg_task = -1
		if s.has_meta("cut_job"):
			keep.append(s.get_meta("cut_job"))
		if s.has_meta("cut_prev"):
			keep.append(s.get_meta("cut_prev"))
		if s.has_meta("cut_stale_fallback"):
			keep.append(s.get_meta("cut_stale_fallback"))
		s.remove_meta("cut_task")
		if s.has_meta("pilot_scrap_paint"):
			s.remove_meta("pilot_scrap_paint")
		s.remove_meta("cut_work")
		s.remove_meta("cut_job")
		s.remove_meta("cut_prev")
		s.remove_meta("cut_stale_fallback")
		s.remove_meta("cut_if_spared")
	if not tids.is_empty():
		_retire(tids, keep)
		print("[fx] left with %d jobs still running: retired, not waited for (%.1f ms)" % [tids.size(), float(Time.get_ticks_usec() - t_rel) / 1000.0])
	for w in dstate.get("wrecks", []):
		for l in w.get("lights", []):
			l["on"] = false
	ships.clear()
	hull_arrays.clear()
	_damage_templates.clear()
	_power_templates.clear()
	shield_poses.clear()
	shield_keys.clear()
	_shield_textures.clear()
	_pilot_stock.clear()
	stage_cut_stock.clear()
	stage_surface_stock.clear()
	_dark_interiors.clear()
	_wreck_interiors.clear()
	_piece_builds.clear()
	_damage_ready.clear()
	_surface_warm.clear()
	_later.clear()
	_clear_paced()
	event_paths.clear()
	_core_at.clear()
	_core_pts.clear()
	_lev.clear()
	_ssil_hold_from = -INF
	_ssil_hold_until = -INF
	_lsrc.clear()
	_clear_light_slots()
	_end_transit()
	_clear_smoke()
	_shaders.clear()
	_mat_given.clear()
	_reclaim_attached_pics()
	WEAP.release_projectiles(self)
	dstate.clear()
	pools.clear()
	_live_ids.erase(get_instance_id())
	if _live_ids.is_empty():
		HULL.clear_shader_cache()


# ---------------------------------------------------------------- issue 3055: the battle stage keeps this fx
# The battle stage (scenes/battle/battle.gd, "the battle stage") keeps one fx for the session. Between battles it drops
# everything one battle made: its ships and their background jobs (retired, never waited on, as release does), wrecks,
# live projectiles, queued effects, event lights, shakes, punches and the dim. It keeps the pools, the materials and
# shaders (so their pipelines stay built), the light pool, the physics debris stock, the pooled pictures and projectile
# stock, and the warm state. Live particles are aged out by moving the effect clock past every life.
const STAGE_CLOCK_SKIP := 600.0   # effect seconds: past the longest particle, picture or trail life
const STAGE_TEMPLATE_LIMIT := 128  # parked paint templates only, ample for two fleets without keeping old campaign hulls
var _stage_kids := {}             # instance id -> true: the nodes setup made (pools, lights, physics root)
var _dstate_base := {}            # issue 3055: ENCOUNTER_STATE keys as setup made them (not GPU: empty lists, numbers)
# One roster signature worth of authored warm cards, separate from the live encounter state.
var _pilot_stock: Array[Resource] = []
var _pilot_stock_key := ""
var _shield_textures := {}        # fixed set of 6 authored shield textures reused on the stage


# Leaving a battle on the stage: no new jobs, the running ones retired, the ships let go. Their nodes are the battle's.
var stage_parked := false   # issue 3055: the kept battle stage is parked behind the title (park_encounter to reset)
var stage_hull_stock := false
const STAGE_CUT_STOCK_LIMIT := 12
var stage_cut_stock := {}   # Unused, finished cover cuts, taken out before a ship can use them.
var stage_surface_stock := {}   # Authored mesh and surface -> [weakref(mesh), original immutable arrays].


func park_encounter() -> void:
	_set_physics_awake(true)   # as _exit_tree does for a battle that leaves: the shared space goes back awake
	stage_parked = true
	closed = true
	if stage_hull_stock:
		for ship in ships.values():
			DEATH.park_clean_cut(self, ship)
		# Only the fleet just parked needs its triangle colliders on a repeat.
		var used := shield_keys.values()
		for pose in shield_poses.keys():
			if pose is Array and not used.has(pose[1]):
				shield_poses.erase(pose)
	cut_abort.cancel()
	_pace_workers(false)
	ATLAS_STOCK.settle_ready()
	ATLAS_STOCK.set_active_factions([])
	_end_arrivals()
	_say_post_cover()
	_set_warm_phase("boot")
	_drop_encounter(0)
	SHIP.prune_surface_stock(stage_surface_stock)
	# Preserve the shaders and unchanged hull paint prepared for first hit and kill. Old fleets age out here, outside load.
	for cache in [_damage_templates, _power_templates]:
		if cache.size() > STAGE_TEMPLATE_LIMIT:
			for key in cache.keys().slice(0, cache.size() - STAGE_TEMPLATE_LIMIT):
				cache.erase(key)


# What one battle left under this fx, for main to free in slices: effect nodes that are not pools, lights or stock, and
# wreck pieces under the physics root (the debris stock stays). Live pooled pictures go back to their pool in reset.
func encounter_nodes() -> Array:
	var out: Array = []
	var stock := {}
	for body in dstate.get("debris", []):
		if is_instance_valid(body):
			stock[body.get_instance_id()] = true
	for bodies in dstate.get("projectile_pool", {}).values():
		for body in bodies:
			if is_instance_valid(body):
				stock[body.get_instance_id()] = true
	for c in get_children():
		var id := c.get_instance_id()
		if _stage_kids.has(id) or stock.has(id) or c.has_meta("pic_key") or c == _dim_veil or c.is_queued_for_deletion():
			continue
		out.append(c)
	if is_instance_valid(phys_root):
		for c in phys_root.get_children():
			if not stock.has(c.get_instance_id()):
				out.append(c)
	return out


# The next battle on the stage: the effect clock moves past every live particle, pooled pictures still out come back,
# and the per-battle state is as setup left it. Call after encounter_nodes are freed (battle.gd reset_encounter).
func reset_encounter() -> void:
	_pace_workers(false)   # a reset without a park leaves no gate behind for the next battle's cover
	_drop_encounter(0)
	cut_abort.cancel(); cut_abort = DEATH.CutAbort.new()   # issue 5021: a reset without a park stops the old jobs too
	closed = false
	stage_parked = false
	if is_instance_valid(camera) and _fov_base > 0.0 and camera is Camera3D:
		(camera as Camera3D).fov = _fov_base   # a punch cut short by the leave
	_fov_base = -1.0
	_fov_set = -1.0
	now += STAGE_CLOCK_SKIP
	_speed = 1.0
	_pause_until = -1.0
	_pause_left = 0.0
	_pause_depth = 1.0
	_death_slow_left = 0.0
	_death_hurry_until = -1.0
	kill_slowmo = false
	_shakes.clear()
	_pauses.clear()
	_punches.clear()
	_kick = 0.0
	_shake_off = Vector2.ZERO
	flash_cands.clear()
	flash_area_log.clear()
	_flashes = PackedFloat64Array()
	flash_log = PackedFloat64Array()
	_refused = PackedFloat64Array()
	_soft_mem.clear()
	effect_spawns.clear()
	surface_origins = null
	well = Vector3.INF
	stats = {"volleys": 0, "deaths": 0}
	installs.clear()
	prof.clear()
	_light_moves = 0
	_arrival_cuts = 0
	_cover_warm_done = false   # issue 3990: this battle's roster is the cover warm-up's until the cover ends
	arrival_warms = 0
	prep_step = ""
	prep_clock = {}
	cut_hold = false
	prep_running = false
	_late_watch_after_prep = false
	_pieces_first = false
	for key in _warm_seen.keys():
		if _warm_seen[key] is int and not is_instance_id_valid(_warm_seen[key]):
			_warm_seen.erase(key)
	_end_arrivals()
	_cover_dropped = false
	_set_warm_phase("cover")   # issue 4174: until the next battle's warm-up or cover drop, loads are hidden ones
	_row_step = -2
	for l in _lpool:
		if is_instance_valid(l):
			l.light_energy = 0.0
			l.shadow_enabled = false
			_cube_group(l)
			l.visible = false
	_clear_light_slots()
	reset_director()
	var pics = dstate.get("pics")
	if pics != null:
		for c in get_children():
			if c.has_meta("pic_key") and c.has_meta("pic_live") and bool(c.get_meta("pic_live")):
				pics.give(c, -1, self)
		pics.clear_live()
	# the debris plates stay as stock, but none of the last battle's: hidden and parked off the board, the neutral plate
	# material back, no hold on the last battle's hull pieces or their textures (combat proof on the kept stage: plates
	# from battle 1 still floated in battle 2). One parking for every caller: fx_death.gd park_debris (PR 3083).
	DEATH.park_debris(self)
	_set_physics_awake(true)


# dstate entries one battle fills (the rest are the session's warm resources: atlases, shaders, stock, pictures)
const ENCOUNTER_STATE := ["wrecks", "riser_marks", "proj", "ptrails", "thorn_proj", "craft_runs", "craft_pool", "craft_pool_stats", "craft_run_gen", "anchors", "hit_log", "impact_layer_log",
	"impact_layer_ctx", "pd_puff_ends", "rupture_hull_links", "rupture_links", "rupture_pocket_queue", "power_spent",
	"power_frame", "heat_pools", "lw_force", "debris_awake", "debris_scan", "debris_speed", "pilot_cards", "volley_serial", "destruction_stock",
	"body_plate_materials", "missing_volley_ships", "miss_log", "w2_rounds", "w2_beams", "w2_petals",
	"death_links", "shield_surface_followers", "combat_attached_followers", "core_attached_pics",
	"lw_attached", "pen_stop_at", "beam_poses", "death_pieces", "shield_refract", "round_tracks", "pilot_spare_scrap", "wing_list", "lethal_precuts", "stand_warm"]   # plate materials hold the last battle's hull textures


func register_scrap_task(tid: int, work: RefCounted) -> void:
	_scrap_tasks[tid] = work


func finish_scrap_task(tid: int) -> void:
	if not _scrap_tasks.has(tid):
		return
	_scrap_tasks.erase(tid)
	WorkerThreadPool.wait_for_task_completion(tid)


func join_scrap_task(tid: int, deadline_ms := -1) -> bool:
	if not _scrap_tasks.has(tid):
		return true
	if deadline_ms < 0:
		deadline_ms = Time.get_ticks_msec() + WORKER_DRAIN_MS
	if worker_ready_before(tid, deadline_ms) and WorkerThreadPool.wait_for_task_completion(tid) == OK:
		_scrap_tasks.erase(tid)
		return true
	return false


func retire_scrap_task(tid: int, work: RefCounted = null) -> void:
	if not _scrap_tasks.has(tid):
		return
	var kept = _scrap_tasks[tid] if _scrap_tasks[tid] != null else work
	_scrap_tasks.erase(tid)
	if kept != null and "cancelled" in kept:
		kept.cancelled = true
	if WorkerThreadPool.is_task_completed(tid):
		WorkerThreadPool.wait_for_task_completion(tid)
	else:
		_retire([tid], [kept] if kept != null else [])


# Put a pooled picture on `anchor` (a ship's damage root or a drifting wreck piece) so it moves with it; no live anchor
# leaves it under fx. Set its global position after this. free_picture brings it home, as does the anchor leaving.
# Whoever frees an anchor calls release_attached on it first; _on_attached_anchor_exiting covers a scene torn down whole.
func attach_picture(mi: MeshInstance3D, anchor: Node3D) -> void:
	if not is_instance_valid(anchor) or not anchor.is_inside_tree():
		return
	var cur := mi.get_parent()
	if cur != anchor:
		if cur != null:
			cur.remove_child(mi)
		anchor.add_child(mi)
	track_attached_pic(mi, int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else 0, anchor)


func track_attached_pic(mi: MeshInstance3D, gen: int, anchor: Node3D) -> void:
	if not is_instance_valid(mi) or not is_instance_valid(anchor):
		return
	if not is_instance_valid(_pic_shelf):
		_pic_shelf = Node.new()
		_pic_shelf.name = "fx_pic_shelf"
		add_child(_pic_shelf)
		keep_stage_child(_pic_shelf)
	var aid := anchor.get_instance_id()
	var list: Array = dstate.get_or_add("core_attached_pics", [])
	list.append({"mi": weakref(mi), "gen": gen, "anchor": weakref(anchor), "anchor_id": aid})
	var cb := _on_attached_anchor_exiting.bind(aid)
	if not anchor.tree_exiting.is_connected(cb):
		anchor.tree_exiting.connect(cb)


# Where a picture goes when its anchor is under fx (a wreck piece) and leaves the tree. Godot refuses add_child on a node
# that is busy removing a child, so fx cannot take the picture back at that moment: it ended with no parent and leaked.
# This node is never the one being emptied. The picture is free again, and the next take() moves it. An anchor elsewhere
# (a ship's damage root) leaves fx free to take its pictures straight back.
var _pic_shelf: Node = null
var _attached_pics_dirty := false
var _in_later := false
var _later_depth := 0   # _call_later's callbacks open now: a soft one due at once runs inside the one that booked it


# Bring home every picture riding `anchor` or a node under it, before the anchor is freed.
func release_attached(anchor: Node) -> void:
	if not is_instance_valid(anchor) or not dstate.has("pics") or is_queued_for_deletion():
		return
	for entry: Dictionary in (dstate.get("core_attached_pics", []) as Array).duplicate():
		var anc := (entry["anchor"] as WeakRef).get_ref() as Node
		var mi := (entry["mi"] as WeakRef).get_ref() as MeshInstance3D
		if is_instance_valid(anc) and is_instance_valid(mi) and (anc == anchor or anchor.is_ancestor_of(anc)):
			(dstate["pics"] as POOLS.Pictures).give(mi, int(entry["gen"]), self)
	_attached_pics_dirty = false
	_prune_attached_pics()


func _disconnect_attached_anchor(anc: Node, aid: int) -> void:
	if not is_instance_valid(anc):
		return
	var cb := _on_attached_anchor_exiting.bind(aid)
	if anc.tree_exiting.is_connected(cb):
		anc.tree_exiting.disconnect(cb)


func _on_attached_anchor_exiting(anchor_id: int) -> void:
	var list: Array = dstate.get("core_attached_pics", [])
	if list.is_empty():
		return
	var pics = dstate.get("pics")
	var can_home := is_instance_valid(_pic_shelf) and not _pic_shelf.is_queued_for_deletion()
	var keep: Array = []
	var exiting_anc: Node = null
	for entry in list:
		if not (entry is Dictionary):
			continue
		var wr: Variant = entry.get("mi")
		var mi = (wr as WeakRef).get_ref() if wr is WeakRef else null
		var gen := int(entry.get("gen", -1))
		var aid := int(entry.get("anchor_id", 0))
		var awr: Variant = entry.get("anchor")
		var anc = (awr as WeakRef).get_ref() if awr is WeakRef else null
		if aid == anchor_id:
			if exiting_anc == null and is_instance_valid(anc) and anc is Node:
				exiting_anc = anc as Node
			if is_instance_valid(mi) and mi is MeshInstance3D:
				if pics != null and can_home:
					var home: Node = _pic_shelf if is_instance_valid(anc) and is_ancestor_of(anc as Node) else self
					pics.give(mi as MeshInstance3D, gen, home)
				else:
					if pics != null:
						pics.drop_live(mi as MeshInstance3D, gen)
					(mi as MeshInstance3D).visible = false
			elif pics != null:
				pics.prune_dead()
			continue
		if is_instance_valid(mi) and mi is MeshInstance3D and mi.has_meta("pic_live") and bool(mi.get_meta("pic_live")) \
				and int(mi.get_meta("pic_gen", -1)) == gen and is_instance_valid(anc) and mi.get_parent() == anc:
			keep.append(entry)
	if exiting_anc != null:
		_disconnect_attached_anchor(exiting_anc, anchor_id)
	dstate["core_attached_pics"] = keep


func _prune_attached_pics() -> void:
	if not dstate.has("core_attached_pics"):
		return
	var list: Array = dstate["core_attached_pics"]
	if list.is_empty():
		return
	var keep: Array = []
	var live_anchors := {}
	var dropped_anchors := {}
	for entry in list:
		if not (entry is Dictionary):
			continue
		var wr: Variant = entry.get("mi")
		var mi = (wr as WeakRef).get_ref() if wr is WeakRef else null
		var gen := int(entry.get("gen", -1))
		var aid := int(entry.get("anchor_id", 0))
		var awr: Variant = entry.get("anchor")
		var anc = (awr as WeakRef).get_ref() if awr is WeakRef else null
		var still_attached: bool = is_instance_valid(mi) and mi is MeshInstance3D \
			and mi.has_meta("pic_live") and bool(mi.get_meta("pic_live")) \
			and int(mi.get_meta("pic_gen", -1)) == gen \
			and is_instance_valid(anc) and mi.get_parent() == anc
		if still_attached:
			keep.append(entry)
			live_anchors[aid] = true
		elif is_instance_valid(anc) and anc is Node:
			dropped_anchors[aid] = anc
	for aid in dropped_anchors:
		if not live_anchors.has(aid):
			_disconnect_attached_anchor(dropped_anchors[aid] as Node, int(aid))
	dstate["core_attached_pics"] = keep


func _reclaim_attached_pics() -> void:
	var list: Array = dstate.get("core_attached_pics", [])
	if list.is_empty():
		return
	var pics = dstate.get("pics")
	var can_home := not is_queued_for_deletion()
	var seen_anchors := {}
	for entry in list:
		if not (entry is Dictionary):
			continue
		var aid := int(entry.get("anchor_id", 0))
		var awr: Variant = entry.get("anchor")
		var anc = (awr as WeakRef).get_ref() if awr is WeakRef else null
		if is_instance_valid(anc) and anc is Node and not seen_anchors.has(aid):
			seen_anchors[aid] = true
			_disconnect_attached_anchor(anc as Node, aid)
		var wr: Variant = entry.get("mi")
		if not (wr is WeakRef):
			continue
		var mi = (wr as WeakRef).get_ref()
		if is_instance_valid(mi) and mi is MeshInstance3D:
			if pics != null and can_home:
				pics.give(mi as MeshInstance3D, int(entry.get("gen", -1)), self)
			elif pics != null:
				pics.drop_live(mi as MeshInstance3D, int(entry.get("gen", -1)))
			elif mi.get_parent() != null and mi.get_parent() != self:
				mi.get_parent().remove_child(mi)
				add_child(mi)
				(mi as MeshInstance3D).visible = false
		elif pics != null:
			pics.prune_dead()
	dstate.erase("core_attached_pics")


# The battle's ships and jobs, as release() drops them, without freeing the pools or shaders. deadline 0: never waits.
func _drop_encounter(deadline: int) -> void:
	_brace.clear()
	set_shove_limit(0)
	_clear_opening_cuts()
	var tids: Array = []
	var keep: Array = []
	for tid in _death_cut_tasks.keys():
		if not join_death_cut(tid, deadline):
			tids.append(tid)
	_death_cut_tasks.clear()
	_cut_turns.clear()
	_fast_turns.clear()
	for job in _shield_jobs.values():
		if worker_ready_before(job["task"], deadline):
			WorkerThreadPool.wait_for_task_completion(job["task"])
		else:
			tids.append(job["task"])
	_shield_jobs.clear()
	for tid in _scrap_tasks.keys():
		var work = _scrap_tasks[tid]
		if work != null and "cancelled" in work:
			work.cancelled = true
		if worker_ready_before(tid, deadline):
			WorkerThreadPool.wait_for_task_completion(tid)
		else:
			tids.append(tid)
			if work != null:
				keep.append(work)
	_scrap_tasks.clear()
	_reclaim_attached_pics()
	for id in ships:
		var sh = ships[id]
		_clear_thrust_spark_sink(sh.root)
		sh.cancel_damage()
		if not sh.wait_damage(self, deadline):
			tids.append(sh._dmg_task)
			keep.append(sh._dmg_job)
			sh._dmg_task = -1
		for m in ["cut_job", "cut_prev", "cut_stale_fallback"]:
			if sh.has_meta(m):
				keep.append(sh.get_meta(m))
		for m in ["cut_task", "cut_work", "cut_job", "cut_prev", "cut_stale_fallback", "cut_if_spared"]:
			sh.remove_meta(m)
		if sh.has_meta("pilot_scrap_paint"):
			sh.remove_meta("pilot_scrap_paint")
	if not tids.is_empty():
		_retire(tids, keep)
	for w in dstate.get("wrecks", []):
		for l in w.get("lights", []):
			l["on"] = false
	_end_dim()
	WEAP.release_live_projectiles(self)
	ships.clear()
	wrecks.clear()
	hull_arrays.clear()
	# Posed shield meshes, colliders and contact arrays are read-only. They are bounded in fx_ship and die with FX.
	shield_keys.clear()
	_dark_interiors.clear()
	_wreck_interiors.clear()
	_piece_builds.clear()
	_damage_ready.clear()
	_surface_warm.clear()
	_later.clear()
	_clear_paced()
	_wake_pools()
	for k in pools:
		if pools[k] is POOLS.Pool:
			(pools[k] as POOLS.Pool).drop_moves()
	event_paths.clear()
	_core_at.clear()
	_core_pts.clear()
	_lev.clear()
	_ssil_hold_from = -INF
	_ssil_hold_until = -INF
	_lsrc.clear()
	_clear_light_slots()
	_end_transit()
	_clear_smoke()
	# back to what setup made: a table setup made stays (empty), one a battle added goes (combat proof on the kept stage:
	# erasing "wrecks" broke the next battle's first break-up)
	for k in ENCOUNTER_STATE:
		if _dstate_base.has(k):
			var v = _dstate_base[k]
			dstate[k] = v.duplicate(true) if v is Array or v is Dictionary else v
		else:
			dstate.erase(k)


static func _retire(tids: Array, keep: Array) -> void:
	_retired.append({"tids": tids, "keep": keep})
	_watch_retired()


static func _watch_retired() -> void:
	if _exit_hooked:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		reap_retired()
		return
	_exit_hooked = true
	# Arm before the first cut starts. A worker can hand off helpers even when no released battle has retired a job.
	tree.process_frame.connect(reap_retired)
	# The root leaves after its children, so this also sees the cut parents retired during scene teardown.
	tree.root.tree_exiting.connect(_exit_retired)


static func _collect_cut_helpers() -> void:
	var ids := DEATH.take_cut_helper_ids()
	if ids != null:
		_retired.append({"tids": ids, "keep": []})


# Each frame while any are retired: wait for the finished ones (no wait: they are done), keep the rest.
static func reap_retired() -> void:
	_collect_cut_helpers()
	DEATH.CUT_CACHE.reap_writes()
	if _retired.is_empty():
		return
	for e in _retired.duplicate():
		var left: Array = []
		for tid in e["tids"]:
			if WorkerThreadPool.is_task_completed(tid):
				WorkerThreadPool.wait_for_task_completion(tid)
			else:
				left.append(tid)
		e["tids"] = left
		if left.is_empty():
			_retired.erase(e)


# Quit: every retired job must end here, before the engine tears down. Godot cannot abandon a WorkerThreadPool task: one
# still queued or running after this keeps the process alive forever once the script languages are gone (issue 2336,
# the CI death_kill_check hang, "21 jobs still running at the drain deadline"; fx/test/quit_retired_2336_check.gd).
# Retired cuts, shield skins and wounds stop on their abort tokens, so this is normally short. Past the deadline it
# only warns and keeps waiting, still servicing the renderer for a wound worker inside a mesh upload.
static func drain_retired() -> void:
	var n := retired_count()
	if n == 0:
		DEATH.CUT_CACHE.flush_writes()
		return
	var t0 := Time.get_ticks_usec()
	var deadline := Time.get_ticks_msec() + WORKER_DRAIN_MS
	var warned := false
	while true:
		reap_retired()
		# A retired parent can hand off its last helpers between the snapshot above and being joined.
		if retired_count() == 0:
			break
		if not warned and Time.get_ticks_msec() >= deadline:
			warned = true
			push_warning("[fx] %d retired jobs still running at the drain deadline; waiting for them before quit" % retired_count())
		# A wound worker may have already entered a mesh upload. Quit no longer draws frames to service it.
		RenderingServer.force_sync()
		OS.delay_usec(1000)
	DEATH.CUT_CACHE.flush_writes()
	print("[fx] drained %d retired jobs before quit in %.0f ms" % [n, float(Time.get_ticks_usec() - t0) / 1000.0])


static func retired_count() -> int:
	_collect_cut_helpers()
	var n := 0
	for e in _retired:
		n += (e["tids"] as Array).size()
	return n


static func _exit_retired() -> void:
	drain_retired()
	_retired.clear()


# For a clean quit (G2's main.quit_clean calls it): release every live fx node's resources now.
static func clear_static() -> void:
	for iid in _live_ids.duplicate():
		var n = instance_from_id(iid)
		if n != null and is_instance_valid(n):
			n.release(false)
	_collect_cut_helpers()
	if not _retired.is_empty():
		drain_retired()
	else:
		DEATH.CUT_CACHE.flush_writes()
	_live_ids.clear()
	HULL.clear_static()   # look bench and standalone FX checks also call this quit path
	PILOT.clear_static()   # issue 4109: release cached pilot scrap meshes and ramps on standalone quit too
	LW_BOOK.clear_static()   # issue 3123: drain any pending weapon atlas requests at quit
	SUBSTANCE.clear_static()
	for path in _stray_bodies:   # quitting: nothing left to hold up
		ResourceLoader.load_threaded_get(path)
	_stray_bodies.clear()
	ATLAS_STOCK.clear_static()   # issue 4106: drain pending threaded atlas loads and release session textures


# Issue 4308: a pool that knows when its last particle ends, so an empty one stops costing. While the distortion pool draws,
# even with every particle hidden, the frame is resolved, copied and blurred down for it to read, and the big pools run
# their whole vertex shader over particles long gone.
# A blended pool is never hidden: the engine's sort of the blended draws is not stable, and these pools all sort at one
# depth, so one draw fewer shuffles which of the others is on top (WARP pictures: thousands of pixels). An empty one stays
# in the list, at its own priority, under the ring shader: that hides the same dead particles by the same slots, reads no
# screen, and is warm from the ring pool, whose mesh has the same format. The opaque chips have no order to keep: they
# leave the draw by their layers.
class RestPool extends POOLS.Pool:
	const SLACK := 0.05       # far more than the shader's 32-bit clock can be behind
	var ends := -INF          # effect time the last particle ends; a looping one never does
	var loop := 0             # the packet slot that makes a particle loop when it is above zero
	var resting := false
	var _idle: ShaderMaterial = null   # null: opaque
	var _own: Material = null
	var _layers := 1

	func idle_as(ring_mat: ShaderMaterial) -> RestPool:
		_idle = ring_mat
		_idle.render_priority = mi.material_override.render_priority
		return self

	func emit(p: PackedFloat32Array) -> void:
		ends = maxf(ends, INF if p[loop] > 0.0 else p[7] + p[11])
		if resting:
			wake()
		super.emit(p)

	func rest(now: float) -> void:
		if resting or now <= ends + SLACK:
			return
		resting = true
		if _idle != null:
			_own = mi.material_override
			mi.material_override = _idle
		else:
			_layers = mi.layers
			STAGE_IN.set_layers_safe(mi, 0)

	func wake() -> void:
		if not resting:
			return
		resting = false
		if _idle != null:
			mi.material_override = _own
		else:
			STAGE_IN.set_layers_safe(mi, _layers)


# Empty pools rest only in a battle whose warm-up is over, so each draws as itself through every one and none meets its
# pipelines late. The cover's and a kept stage's pause the late shader watch until they end. An arrival's puts it back on
# for the frames that draw its stand-ins, so that one is asked for by name.
func _rest_pools() -> void:
	if not (perf4 and warmed and _cover_warm_done and HULL.late_watch and not _arrival_running and not stage_parked):
		_wake_pools()
		return
	for k in pools:
		if pools[k] is RestPool:
			(pools[k] as RestPool).rest(now)


func _wake_pools() -> void:
	for k in pools:
		if pools[k] is RestPool:
			(pools[k] as RestPool).wake()


# While a window is open no hull moves, so each ship works out its frame (SHIP.xf) once in it, not once per round that asks.
func hold_poses() -> void:
	if perf4:
		_pose_windows += 1
		SHIP.pose_window = _pose_windows


# True: a window was open.
func free_poses() -> bool:
	var open := SHIP.pose_window != 0
	SHIP.pose_window = 0
	return open


func setup(opts := {}) -> void:
	register_globals()
	_watch_retired()   # issue 4952: a wound's stand-in may put helpers on lanes before any cut has armed the reaper
	perf4 = WEAP.lossless_perf4()
	perf5 = WEAP.lossless_perf5()
	perf6 = WEAP.lossless_perf6()
	visual_pilot_c = WEAP.visual_pilot_c()
	rng.seed = int(opts.get("seed", 20261026))
	quality = String(opts.get("quality", "max"))
	# safe mode (G2's play_godot_safe.bat, the Compatibility renderer): no Decals, volumes, distortion or depth-reading
	# shaders; effects still play, plainer, and never error
	compat = RenderingServer.get_current_rendering_method() == "gl_compatibility"
	if compat:
		quality = "low"
	camera = opts.get("camera", null)
	var host := get_parent()
	_sfx = opts.get("sfx", host.get("sfx") if host != null and "sfx" in host else null)
	apply_shake = camera != null
	shake_scale = float(opts.get("shake", 1.0))
	unit = float(opts.get("unit", 1.0))
	starboard_z = 1 if int(opts.get("starboard_z", 1)) >= 0 else -1
	reduce_flashing = bool(opts.get("reduce_flashing", false))
	flash_screen_in = float(opts.get("screen_in", flash_screen_in))
	flash_view_in = float(opts.get("view_in", flash_view_in))
	min_px = float(opts.get("min_px", 1.0))
	# Issue 281: the review capture can ask for the pre-Cone-B look to shoot the before stills; the game's default is the
	# shipped Cone B (see fx_weapons._vent).
	vent_look = String(opts.get("vent_look", ""))
	fx_atlas = String(opts.get("fx_atlas", OS.get_environment("VS_FX_ATLAS")))
	var story := String(opts.get("death_story", OS.get_environment("VS_DEATH_STORY")))
	if story.is_empty():
		story = str(ProjectSettings.get_setting("rendering/effects/death_story", "strain"))
	death_story = story == "strain"
	var rich = quality != "low"
	var soft = "#define SOFT\n" if rich else ""
	var big = quality == "max"
	pools["smk"] = RestPool.new(12288 if big else 6144, _mat(SH.SPRITE, -1, soft), self, "fx_smoke", POOLS.quad_shape()).idle_as(_mat(SH.RING))
	pools["spr"] = RestPool.new(16384 if big else 8192, _mat(SH.SPRITE, 1, soft), self, "fx_glow", POOLS.quad_shape()).idle_as(_mat(SH.RING))
	var streak := _mat(SH.STREAK, 1)
	streak.set_shader_parameter("bolt_heat", 1.0 if visual_pilot_c else 0.0)
	pools["stk"] = RestPool.new(16384 if big else 8192, streak, self, "fx_streaks", POOLS.streak_shape()).idle_as(_mat(SH.RING))
	pools["rng"] = POOLS.Pool.new(2048, _mat(SH.RING, 0), self, "fx_rings", POOLS.quad_shape())
	pools["rib"] = POOLS.Pool.new(192, _mat(SH.RIBBON, 1), self, "fx_ribbons", POOLS.ribbon_shape(32))
	pools["arc"] = POOLS.Pool.new(64, _mat(SH.ECLIPSE_ARC, 0), self, "fx_eclipse_arcs", POOLS.ribbon_shape(96))
	pools["nlance"] = POOLS.Pool.new(96, _mat(SH.null_lance_code(), 1, "#define NULL_LANCE\n", "null lance"), self, "fx_null_lances", POOLS.ribbon_shape(32))
	pools["null"] = RestPool.new(192, _mat(SH.NULL_SLUG, 1), self, "fx_null_slugs", POOLS.streak_shape()).idle_as(_mat(SH.RING))
	if rich:
		pools["laser_wake"] = POOLS.WakePool.new(24 if big else 12, _mat(SH.NULL_SLUG, 1), self, POOLS.streak_shape())
	var srng = RandomNumberGenerator.new()
	srng.seed = 991
	pools["shd"] = RestPool.new(768 if big else 384, _mat(SH.SHARD, 0), self, "fx_chips", POOLS.shard_shape(srng), func() -> Array: return POOLS.shard_shape(srng))
	pools["shd"].loop = 17   # its first slot is the heat
	var finish_slots := FRAGMENTS.COMPAT_FINISH_SLOTS if compat else FRAGMENTS.FINISH_SLOTS
	var fragment_mat := _mat(SH.hit_fragment_code(finish_slots), 0, "", "hit fragments")
	FRAGMENTS.bind_interiors(fragment_mat)
	pools["plate"] = FRAGMENTS.Pool.new(384 if big else 192, fragment_mat, finish_slots, self, FRAGMENTS.templates()[0], FRAGMENTS.atlas())
	if big:
		pools["dst"] = RestPool.new(256, _mat(SH.DISTORT, -20), self, "fx_distort", POOLS.quad_shape()).idle_as(_mat(SH.RING))
	reduce_motion = bool(opts.get("reduce_motion", reduce_motion))
	director = DIRECTOR.new()
	director.enabled = bool(opts.get("director", OS.get_environment("VS_FX_DIRECTOR") != "off"))
	director.blast_shadows = bool(opts.get("blast_shadows", OS.get_environment("VS_FX_BLAST_SHADOWS") != "off"))
	director.bind(self)
	gas_batch = GAS_BATCH.new(self, 512 if big else 256)
	flip_batches = {}
	for k in (64 if big else (24 if rich else 8)):
		var l = OmniLight3D.new()
		l.light_energy = 0.0
		l.light_size = 0.0
		l.light_specular = LIGHT_SPEC_BASE
		l.shadow_enabled = false
		l.omni_shadow_mode = OmniLight3D.SHADOW_CUBE   # issue 3063: a blast's shadow uses the hulls' own depth pass
		l.visible = false
		l.omni_range = LIGHT_REACH * unit
		l.omni_attenuation = LIGHT_ATTEN
		add_child(l)
		_lpool.append(l)
	_ensure_slot_state(_lpool.size())
	_clear_light_slots()
	for k in transit_cap():
		var t := OmniLight3D.new()
		t.name = "fx_transit_light_%d" % k
		t.light_energy = 0.0
		t.light_size = 0.0
		t.light_specular = LIGHT_SPEC_BASE
		t.shadow_enabled = false
		t.visible = false
		t.light_cull_mask = TRANSIT_MASK
		t.light_volumetric_fog_energy = 0.0   # issue 1237: only the strongest event lights pay for a pass over the fog
		t.omni_attenuation = REACH_ATTEN
		add_child(t)
		_tpool.append(t)
	phys_root = Node3D.new()
	phys_root.name = "fx_physics"
	add_child(phys_root)
	child_exiting_tree.connect(_on_child_leaving)
	phys_root.child_exiting_tree.connect(_on_child_leaving)
	_phys_check_ms = 0
	DEATH.setup_physics(self)
	notes.append("fx: quality %s, %d lights in the event pool" % [quality, _lpool.size()])
	for c in get_children():
		_stage_kids[c.get_instance_id()] = true   # issue 3055: what the battle stage keeps (encounter_nodes)
	# issue 3055: the encounter tables as setup made them (an empty wrecks list and the like), for reset_encounter
	_dstate_base = {}
	for k in ENCOUNTER_STATE:
		if dstate.has(k):
			_dstate_base[k] = dstate[k].duplicate(true) if dstate[k] is Array or dstate[k] is Dictionary else dstate[k]


# One Shader per distinct source (materials share it): identical shaders compile once, not once per material.
var _shaders := {}

# Issue 376: names for the shader sources that are constants in fx_shaders.gd, so a late shader's log line says
# "mat SPRITE" instead of a hash. Built once on the first late shader.
var _shader_names := {}


func _shader_name(code: String) -> String:
	if _shader_names.is_empty():
		var scr: Script = load("res://fx/fx_shaders.gd")
		var consts: Dictionary = scr.get_script_constant_map()
		for k in consts:
			if consts[k] is String:
				_shader_names[consts[k]] = k
	return str(_shader_names.get(code, "code " + str(code.hash())))


const SEAM_ART := "res://assets/fx/torn_seam.png"
const HAIR_ART := "res://assets/fx/stress_hairline.png"


func _mat(code: String, prio := 0, defines := "", label := "") -> ShaderMaterial:
	var LYS = FX_LAYERS.mod("scorch")
	if LYS != null: code = LYS.patch_fx(code)   # issue 2419 scorch layer (off: unchanged)
	var key := str(code.hash()) + "|" + defines
	var s: Shader = _shaders.get(key)
	if s == null:
		var name := label
		if name == "":
			name = "mat " + _shader_name(code) + ("" if defines == "" else " " + defines.strip_edges())
		if defines != "":
			var nl = code.find("\n", code.find("render_mode"))
			code = code.substr(0, nl + 1) + defines + code.substr(nl + 1)
		s = HULL.shared_shader(code, name)
		_shaders[key] = s
	var m = ShaderMaterial.new()
	m.shader = s
	m.render_priority = prio
	var given: Array = _mat_given[key] if perf6 and _mat_given.has(key) else _mat_uniforms(code, defines)
	if perf6:
		_mat_given[key] = given
	for row: Array in given:
		m.set_shader_parameter(row[0], row[1])
	return m


# Issue 4326: what every material of one shader starts with, by the shader's key: [uniform, value] rows. Finding them reads the
# whole source 16 times (0.8 ms for a weapon card), and a busy fight makes a material most frames.
var _mat_given := {}


func _mat_uniforms(code: String, defines: String) -> Array:
	var out := []
	var eclipse_uniforms := not code.contains("#ifdef NULL_LANCE") or defines.contains("NULL_LANCE")
	if eclipse_uniforms and code.contains("uniform vec3 eclipse_sheath"):
		var shade: Color = faction_info("eclipse")["weapon_sheath"]
		out.append(["eclipse_sheath", Vector3(shade.r, shade.g, shade.b)])
	if eclipse_uniforms and code.contains("uniform vec3 eclipse_core"):
		var core: Color = faction_info("eclipse")["weapon_core"]
		out.append(["eclipse_core", Vector3(core.r, core.g, core.b)])
	# Shared materials reuse the same imported masks, including attached
	# engine batches. No textures are created per shot.
	if code.contains("uniform sampler2D kit_flow"):
		out.append(["kit_flow", load("res://fx/textures/beam_flow.png")])
	if code.contains("uniform sampler2D kit_tail"):
		out.append(["kit_tail", load("res://fx/textures/hot_tail.png")])
	if code.contains("uniform sampler2D kit_flake"):
		out.append(["kit_flake", load("res://fx/textures/lit_flake.png")])
	# Issue 3130: authored pure-CPU Blender 4-channel weapon flow texture (braided cores, sheaths, wakes, shimmer)
	if code.contains("uniform sampler2D w2_flow"):
		out.append(["w2_flow", load("res://fx/textures/w2_weapon_flow.png")])
	# Issue 3140 (RULEBOOK 6.9a): authored RTX 5080 Cycles/Mantaflow atlases for Sunward furnace throat & cruise plume.
	if code.contains("uniform sampler2D throat_atlas"):
		out.append(["throat_atlas", load("res://fx/atlases/weapons/lw_muzzle_heat/lw_muzzle_heat_color.png")])
	if code.contains("uniform sampler2D throat_thick"):
		out.append(["throat_thick", load("res://fx/atlases/weapons/lw_muzzle_heat/lw_muzzle_heat_thickness.png")])
	# Issue 3904: the main drive burns one authored, seamlessly looping Cycles volume plume (all six factions); the
	# one-shot torpedo puff it used to loop (lw_trail_exhaust_torp) stays on torpedo trails only.
	if code.contains("uniform sampler2D plume_fields"):
		out.append(["plume_fields", load(DRIVE_PLUME_FIELDS)])
	# Issue 3157 (RULEBOOK 6.9a): authored RTX 5080 Cycles OPTIX atlases for faction running lights (SH.IDLE_MOTION).
	if code.contains("uniform sampler2D lamp_atlas"):
		out.append(["lamp_atlas", load("res://fx/atlases/combat/wpn_impact_energy_core/wpn_impact_energy_core_color.png")])
	if code.contains("uniform sampler2D lamp_thick"):
		out.append(["lamp_thick", load("res://fx/atlases/combat/wpn_impact_energy_core/wpn_impact_energy_core_thickness.png")])
	if code.contains("uniform sampler2D heat_atlas"):
		out.append(["heat_atlas", load("res://fx/atlases/weapons/lw_muzzle_heat/lw_muzzle_heat_color.png")])
	if code.contains("uniform sampler2D ring_atlas"):
		out.append(["ring_atlas", load("res://fx/atlases/combat/shield_impact_ripple/shield_impact_ripple_color.png")])
	# Issue 3887 (RULEBOOK 6.9a): the death tear line, the Sunward cut tell's seam ribbon and the strain hairlines are
	# authored painted masks (assets/fx, SVG masters beside them), not code-drawn lines.
	if code.contains("uniform sampler2D seam_art"):
		out.append(["seam_art", load(SEAM_ART)])
	if code.contains("uniform sampler2D hair_art"):
		out.append(["hair_art", load(HAIR_ART)])
	return out


func mat(code: String, prio := 0, defines := "", label := "") -> ShaderMaterial:
	return _mat(code, prio, defines, label)


# Issue 376: how many distinct shaders were first built after the warm-up ended, and their names with frame and time.
func late_shader_count() -> int:
	return HULL.late_shader_count()


func late_shader_names() -> Array:
	return HULL.late_shader_names()


# ---------------------------------------------------------------- clock

func _process(delta: float) -> void:
	if not manual:
		step(delta)
		# ShipView can still bob, bank or move after the FX clock runs this frame.
		_remember_displayed_contacts.call_deferred()


var step_count := 0   # fx steps taken (issue 1237: the shared power-down budget is per step, manual tests included)


# Effect seconds over `t` real seconds while the clock eases from speed `a` to `b` (the exact integral of the ease, so the
# time a hit pause costs is the same at any frame rate)
static func _eased(a: float, b: float, t: float) -> float:
	return b * t - (b - a) * (1.0 - exp(-t * SPEED_EASE)) / SPEED_EASE


func step(delta: float) -> void:
	if probe_sync:
		var sync_us := Time.get_ticks_usec()
		RenderingServer.force_sync()
		pend("force_sync", sync_us)
	var frame_start := Time.get_ticks_usec()
	_probe_us = 0
	step_count += 1
	_pace_workers(perf5 and _fight_live())
	free_poses()   # a script error inside a window must not leave it open
	_soft_spent = 0
	if not _stray_bodies.is_empty():
		_take_ready_body(_stray_bodies)
	if async_shield_skins and not defer_initial_cuts and not _shield_jobs.is_empty():
		_finish_shield_skins()   # issue 3197: a bot battle's worker-baked skins install as they finish
	# hit pause: the effect clock slows to a crawl for a few frames, then eases back (input is never blocked)
	var base := 1.0
	if _death_slow_left > 0.0:
		_death_slow_left = maxf(0.0, _death_slow_left - delta)
		base = DEATH_SLOW_SPEED if _death_slow_left > 0.0 else 1.0
	var crawl_spd: float = minf(float(_pause_depth), base)
	# issue 1558 item 4: the hit pause is real seconds. The clock drops into it at once (so a 3-frame pause lands) and
	# crawls only for the time left in it: a long frame (30 fps, a hitch) that ends the pause is split at the boundary
	# and eases back by real time for the rest, so a 50 ms pause crawls 50 ms at any frame rate.
	var real := maxf(delta, 0.0)
	var hold: bool = now < _pause_until
	var crawl: float = 0.0 if hold else minf(real, float(_pause_left))
	_pause_left = maxf(0.0, _pause_left - real)
	if hold or (crawl > 1e-6 and crawl >= real - 1e-9):
		_speed = crawl_spd
		dt = real * _speed
	elif crawl > 1e-6:
		var rest := real - crawl
		dt = crawl * crawl_spd + _eased(crawl_spd, base, rest)
		_speed = lerpf(crawl_spd, base, 1.0 - exp(-rest * SPEED_EASE))
	else:
		dt = _eased(float(_speed), base, real)
		_speed = lerpf(_speed, base, 1.0 - exp(-real * SPEED_EASE))
	now += dt
	RenderingServer.global_shader_parameter_set(&"scene_t", now)
	var t0 := Time.get_ticks_usec()
	director.step(self, real)
	var part_us := pend("director", t0)   # issue 4944: these two had been part of "later"
	_run_later()
	part_us = pend("later", part_us)
	_step_live_mesh(t0 + LIVE_MESH_BUDGET)
	part_us = pend("live_mesh", part_us)
	if _opening_live and Time.get_ticks_usec() < t0 + LIVE_MESH_BUDGET:
		_step_opening_cuts()
	var lap := impact_part("opening_cuts", part_us)
	_gate_physics()
	impact_part("physics_gate", lap)
	t0 = pend("later", part_us)
	_update_feel(real)
	_update_dim()
	for id in ships:
		(ships[id] as SHIP).update(self, dt)
	_brace.step(self)
	event_paths.step(now)
	t0 = pend("ships", t0)
	WEAP.update(self, dt)
	free_poses()
	DEATH.update(self, dt)
	t0 = pend("weap_death", t0)
	_flush_held_dmg()
	hold_poses()
	_update_lights()
	free_poses()
	t0 = pend("lights", t0 + _probe_us)
	_update_smoke()   # issue 4205: lit smoke reads the lights just drawn
	t0 = pend("smoke", t0)
	for k in pools:
		if k == "plate":
			(pools[k] as FRAGMENTS.Pool).flush(now)
		else:
			(pools[k] as POOLS.Pool).flush()
	if gas_batch != null:
		gas_batch.flush(now)
	for k in flip_batches:
		if flip_batches[k].ok:
			flip_batches[k].flush(now)
	_rest_pools()
	pend("pools", t0)
	if manual:
		_remember_displayed_contacts()
	pend("frame_cpu", frame_start + _probe_us)


var _ssil_hold_from := -INF
var _ssil_hold_until := -INF


func _has_hot_wreck() -> bool:
	var wrecks = dstate.get("wrecks")
	if not (wrecks is Array):
		return false
	for w in wrecks:
		if w is Dictionary and not bool(w.get("cold", false)):
			var mats = w.get("mats")
			if mats is Array and not (mats as Array).is_empty():
				return true
	return false


# Issue 4337 (Pilot A): active heavy weapon beams and genuine heavy blasts join hot fractures as Max-quality combat SSIL triggers.
func has_active_beam() -> bool:
	var poses = dstate.get("beam_poses")
	if not (poses is Array):
		return false
	for beam in poses:
		if not (beam is Dictionary) or not bool(beam.get("ssil", true)):
			continue
		var t0 := float(beam.get("fire_t", -INF))
		var t1 := float(beam.get("fire_end", beam.get("end", -INF)))
		if now >= t0 and now < t1:
			return true
	return false


func has_heavy_blast() -> bool:
	for e in _lev:
		if not (e is Array) or e.size() < 6:
			continue
		var a: float = now - float(e[1])
		if a < 0.0 or a > float(e[2]):
			continue
		var peak := float(e[3])
		var shape := int(e[5])
		var reach := float(e[6]) if e.size() > 6 else 0.0
		var is_shadow := bool(e[9]) if e.size() > 9 else false
		var explicit_ssil := bool(e[12]) if e.size() > 12 else false
		if explicit_ssil or is_shadow or peak >= SSIL_BLAST_PEAK \
				or ((shape == 0 or shape == 3) and reach >= SSIL_BLAST_REACH and peak >= SSIL_BLAST_REACH_PEAK):
			return true
	return false


func has_combat_ssil() -> bool:
	if _has_hot_wreck():
		return true
	if reduce_flashing:
		return false
	if has_active_beam() or has_heavy_blast():
		if _ssil_hold_from == -INF or now < _ssil_hold_from or now > _ssil_hold_until:
			_ssil_hold_from = now
		_ssil_hold_until = maxf(_ssil_hold_until, now + SSIL_COMBAT_HOLD_S)
		return true
	return now >= _ssil_hold_from and now < _ssil_hold_until


func has_hot_fracture() -> bool:
	return has_combat_ssil()


func _remember_displayed_contacts() -> void:
	for ship: SHIP in ships.values():
		if not WEAP._surface_hull_present(ship) or not ship.root.is_inside_tree() or not ship.root.is_visible_in_tree():
			continue
		var pose := WEAP._contact_frame(ship)
		if pose.is_finite() and not is_zero_approx(pose.basis.determinant()):
			ship.last_displayed_contact_frame = pose


# Issue 1279: Jolt runs its step jobs on the shared worker lanes and keeps each job in a fixed table (2048) until a
# lane has run it. While any body moves (every live ship's hull collider rides its ship, so all battle long), a second
# or more of long work holding every high-priority lane (shader and pipeline compiles on a capital's arrival, a death
# cut's side-by-side lanes) filled that table: "Jolt Physics job system exceeded the maximum number of jobs", and the
# physics step waited on the main thread. The colliders only matter to loose debris and wreck pieces, so the space
# steps only while one of those is awake; with nothing awake Jolt makes no jobs at all.
var _phys_awake := true
var _phys_check_ms := 0
const PHYS_CHECK_MS := 250


func _set_physics_awake(on: bool) -> void:
	if on == _phys_awake or not is_instance_valid(phys_root) or not phys_root.is_inside_tree():
		return
	PhysicsServer3D.space_set_active(phys_root.get_world_3d().space, on)
	_phys_awake = on


# Called by anything that puts a body into motion under phys_root, before it moves.
func wake_physics() -> void:
	_set_physics_awake(true)
	_phys_check_ms = Time.get_ticks_msec() + PHYS_CHECK_MS


# Issue 4313: while a fight is live, worker meshes reach the renderer a frame's share at a time and the cuts leave the
# main thread its core. Anything that stops the live fight (a park, a release, a manual clock) opens both at once.
var _pacing_workers := false


# A paced battle past its load. Under the cover nothing is on screen, so the hull prep and its cuts take every lane and
# upload as they finish. A first battle's node says _cover_warm_done from the start, so its warm-up is asked for as well.
func _fight_live() -> bool:
	return warmed and _cover_warm_done and not prep_running and not closed and paced()


func _pace_workers(on: bool) -> void:
	if on:
		UPLOAD_GATE.refill(get_instance_id())
	elif _pacing_workers:
		UPLOAD_GATE.open(get_instance_id())
	else:
		return
	_pacing_workers = on
	DEATH.live_fight = UPLOAD_GATE.live()   # still on when another battle's fight holds the gate
	DEATH.live_breaches = breach_rebuilds() if DEATH.live_fight else 0


func _gate_physics() -> void:
	if phys_root == null:
		return
	var t := Time.get_ticks_msec()
	if t < _phys_check_ms:
		return
	_phys_check_ms = t + PHYS_CHECK_MS
	var awake := false
	for n in phys_root.get_children():
		var rb := n as RigidBody3D
		if rb != null and not rb.freeze and not rb.sleeping and not rb.is_queued_for_deletion():
			awake = true
			break
	# Issue 1466 (Astra pass 2, finding 3): a hull is not a rigid body, so with every plate at rest the space slept and a
	# ship crossing settled plates passed straight through them. A hull that moved since the last look and whose path
	# (where it was, where it is, and as far again ahead) comes near a resting body keeps the space awake; Jolt then
	# knocks the plate and _settle_debris puts it back to rest. An empty board, or hulls far from any debris, still sleeps.
	var near := _hull_near_debris()
	if near: _phys_check_ms = t + PHYS_CHECK_MOVING_MS
	_set_physics_awake(awake or near)


const PHYS_CHECK_MOVING_MS := 100   # the next look comes sooner while a moving hull is near debris


func _hull_near_debris() -> bool:
	var movers: Array = []
	for h in get_tree().get_nodes_in_group(DEATH.HULL_GROUP):
		var hb := h as Node3D
		if hb == null or not hb.is_inside_tree(): continue
		var p := hb.global_position
		var prev: Vector3 = hb.get_meta("gate_prev", p)
		hb.set_meta("gate_prev", p)
		var moved := p - prev
		if moved.length_squared() < 1e-6 * unit * unit: continue
		var reach: float = float(hb.get_meta("fx_reach", -1.0))
		if reach < 0.0:
			reach = DEATH.body_reach(hb)
			hb.set_meta("fx_reach", reach)
		movers.append([prev, p + moved, reach + 1.5 * unit])
	if movers.is_empty(): return false
	for n in phys_root.get_children():
		var rb := n as RigidBody3D
		if rb == null or rb.freeze or rb.process_mode == Node.PROCESS_MODE_DISABLED or not rb.visible or rb.is_queued_for_deletion(): continue
		var q := rb.global_position
		for m in movers:
			var a: Vector3 = m[0]
			var ab: Vector3 = (m[1] as Vector3) - a
			var k := clampf((q - a).dot(ab) / maxf(ab.length_squared(), 1e-9), 0.0, 1.0)
			if q.distance_squared_to(a + ab * k) < float(m[2]) * float(m[2]):
				return true
	return false


# F3 profiling (the 20-ship bench's hitch frames): microseconds of main-thread fx work per named section since the last
# prof_take(). pend adds the time since t0 to `name` and returns now (chain it). Cheap enough to leave on.
var prof := {}


func pend(name: String, t0: int) -> int:
	var t1 := Time.get_ticks_usec()
	prof[name] = int(prof.get(name, 0)) + (t1 - t0)
	return t1


# One part of an impact or of "later", timed only while the bench asks: normal play never reads the clock for it.
func impact_part(name: String, t0: int) -> int:
	return pend(name, t0) if time_impacts else 0


# Issue 4958, the bench's: a query far from everything makes the renderer set up all that waits, here and timed, not at the
# next freed node or the draw. A light's new place reaches the renderer only after every _process, so `lights` sends it first.
func flush_setup(part: String, lights := false) -> void:
	var t0 := Time.get_ticks_usec()
	if lights:
		for l: OmniLight3D in _lpool + _tpool:
			l.force_update_transform()
	RenderingServer.instances_cull_aabb(AABB(Vector3.ONE * 1e7, Vector3.ONE), get_world_3d().scenario)
	var us := pend(part, t0) - t0
	_probe_us += us
	# The director thins effects on slow frames. It reads the scripts' time, or with no frame limit, as on the bench, the
	# time from step to step. Both leave the flush out.
	if int(director._marks[0]) >= 0:
		director._marks[0] += us
	if director._last_frame_usec > 0:
		director._last_frame_usec += us


func prof_take() -> Dictionary:
	var p := prof
	prof = {}
	return p


# issue 1434 (LOAD17: 83 pipelines in one hull-prep draw): what hull prep put into the scene since the bench last read
# it, by kind (shield built, shield skin, cut finished, death pieces), so a long draw names the installs before it
var installs := {}


func count_install(kind: String) -> void:
	installs[kind] = int(installs.get(kind, 0)) + 1


func installs_take() -> Dictionary:
	var d := installs
	installs = {}
	return d


# Persistent damage is continuous emission and never calls flash(). Report its
# real allocation alongside prof_take(), including faction equivalents of fire.
func damage_counts() -> Dictionary:
	var out := {"fire": 0, "smoke": 0, "vent": 0, "particles": 0}
	for sid in ships:
		var s = ships[sid]
		if s.dead or s.gone: continue
		var counts: Dictionary = s.damage_counts()
		for key in out: out[key] += counts[key]
	return out


func anim_speed() -> float:
	return _speed


func later(t: float, f: Callable) -> void:
	if t <= now:
		f.call()
		return
	_queue_later([t, f, _later_serial])


func _queue_later(entry: Array) -> void:
	_later_serial += 1
	var i := _later.size()
	_later.append(entry)
	if perf6:
		# Issue 4326: _later_before written out, here and in _pop_later. A new entry's serial is the highest, so of equal
		# times the one already waiting goes first.
		var t: float = entry[0]
		while i > 0:
			var up := (i - 1) >> 1
			var above: Array = _later[up]
			if t > above[0] or (t == above[0] and entry[2] >= above[2]):
				break
			_later[i] = above
			i = up
		_later[i] = entry
		return
	while i > 0:
		var parent := (i - 1) >> 1
		if not _later_before(entry, _later[parent]):
			break
		_later[i] = _later[parent]
		i = parent
	_later[i] = entry


static func _later_before(a: Array, b: Array) -> bool:
	return int(a[2]) < int(b[2]) if a[0] == b[0] else float(a[0]) < float(b[0])


func _pop_later() -> Array:
	var first: Array = _later[0]
	var last: Array = _later.pop_back()
	var size := _later.size()
	if size == 0:
		return first
	var i := 0
	var child := 1
	if perf6:
		var t: float = last[0]
		var serial: int = last[2]
		while child < size:
			var next: Array = _later[child]
			var at: float = next[0]
			if child + 1 < size:
				var other: Array = _later[child + 1]
				var other_at: float = other[0]
				if other_at < at or (other_at == at and other[2] < next[2]):
					child += 1
					next = other
					at = other_at
			if at > t or (at == t and next[2] >= serial):
				break
			_later[i] = next
			i = child
			child = 2 * i + 1
		_later[i] = last
		return first
	while child < size:
		if child + 1 < size and _later_before(_later[child + 1], _later[child]):
			child += 1
		if not _later_before(_later[child], last):
			break
		_later[i] = _later[child]
		i = child
		child = 2 * i + 1
	_later[i] = last
	return first


func free_effect(ref: WeakRef) -> void:
	var node = ref.get_ref()
	if is_instance_valid(node): node.queue_free()


# Issue 1237: one-shot pictures (death flipbooks, staged flashes and smoke, hull hit pictures) come from a reused pool
# instead of a new node, quad and material each (fx_pool.gd Pictures). `make` builds the material only when the pool has
# none free for `key`. Return it with free_picture, bound with the picture's pic_gen, never with free_effect.
func picture(key: String, make: Callable, node_name: String) -> MeshInstance3D:
	var mi := pictures().take(self, key, make, node_name)
	lit_smoke(mi)   # issue 4205: a smoke card takes the battle sun and its nearest lights
	return mi


func pictures() -> POOLS.Pictures:
	if not dstate.has("pics"):
		var pics := POOLS.Pictures.new()
		pics.own_names = perf6
		dstate["pics"] = pics
	return dstate["pics"]


func free_picture(ref: WeakRef, gen: int) -> void:
	var node = ref.get_ref()
	if not is_instance_valid(node):
		if dstate.has("pics"):
			(dstate["pics"] as POOLS.Pictures).prune_dead()
		_mark_attached_pics_dirty()
		return
	if dstate.has("pics") and node.has_meta("pic_key"):
		(dstate["pics"] as POOLS.Pictures).give(node, gen, self)
	else:
		node.queue_free()
	_mark_attached_pics_dirty()


func _mark_attached_pics_dirty() -> void:
	if not dstate.has("core_attached_pics") or (dstate["core_attached_pics"] as Array).is_empty():
		return
	if _in_later:
		_attached_pics_dirty = true
	else:
		_prune_attached_pics()


func _run_later() -> void:
	var cutoff: float = now
	var lap := 0   # issue 4958: the bench's, so a long step with no long callback still gets a name
	_in_later = true
	while not _later.is_empty() and float(_later[0][0]) <= cutoff:
		if time_impacts: lap = Time.get_ticks_usec()
		var e := _pop_later()
		if time_impacts: pend("later_pop", lap)
		if e.size() > 3:
			_soft(e[1])
		else:
			_call_later(e[1])
	if time_impacts: lap = Time.get_ticks_usec()
	var called := _drain_soft()   # these callbacks have their own names, so the lap leaves them out
	if time_impacts: lap = pend("later_soft", lap + called)
	_in_later = false
	if _attached_pics_dirty:
		_attached_pics_dirty = false
		_prune_attached_pics()
		if time_impacts: pend("later_prune", lap)


func _call_later(f: Callable) -> int:
	var t0 := Time.get_ticks_usec()
	_later_depth += 1
	f.call()
	_later_depth -= 1
	# issue 220: which deferred step a long frame spent its time in (named lambdas and bound functions)
	var us := Time.get_ticks_usec() - t0
	if us > 300:
		var key := "L:" + String(f.get_method())
		prof[key] = int(prof.get(key, 0)) + us
	elif _later_depth == 0:   # issue 4944: the short ones together, each microsecond once
		prof["L:small"] = int(prof.get("L:small", 0)) + us
	return us


# ---------------------------------------------------------------- pacing (issue 4171)

# In a played battle the work a frame can put off is put off once that frame has spent its share. Three budgets, all off
# on a manual clock (captures, most checks) and in headless runs, where everything runs the moment it is due, in the same
# order as ever:
#   soft callbacks   SOFT_BUDGET_US a step for the secondary cosmetic cards handed to later_soft
#   main-thread work LIVE_WORK_BUDGET a step, shared by the power-down paints, the pilot scrap, wound installs and wreck pieces
#   speculative cuts wait while a hull breach is rebuilding or a volley is in flight (hold_speculative_cut)
const SOFT_BUDGET_US := 2000
const LIVE_WORK_BUDGET := 4000
static var _pace_env := OS.get_environment("VS_FX_PACE")   # "1" paces a headless run on the live clock too, "0" never paces
static var _has_screen := DisplayServer.get_name() != "headless"
var worker_meshes := _has_screen   # the headless renderer makes no mesh off the main thread while main makes its own (issue 3212)
var pace := -1          # the checks: 1 paces this fx whatever the clock, 0 never does, -1 decides as above
var _soft_spent := 0    # microseconds of soft callbacks since the last step began
var _work_step := -1
var _work_us := 0
var _mesh_waits := 0
var _split_step := -1
var _split_waits := {}


func paced() -> bool:
	if pace >= 0:
		return pace == 1
	if manual or _pace_env == "0":
		return false
	return _has_screen or _pace_env == "1"


# later() for a cosmetic extra that may land a frame or two late in a busy fight. The callback must draw nothing from
# `rng`, book no flash, play no sound, mark no hull and read its times from the moment it was due, never from `now`: a
# card then joins its own animation part way through. Contact, marks, sounds and the flash of a hit stay on later().
func later_soft(t: float, f: Callable) -> void:
	if t <= now:
		_soft(f)
	else:
		_queue_later([t, f, _later_serial, true])


func _soft(f: Callable) -> void:
	if paced() and (not _soft_due.is_empty() or _soft_spent >= SOFT_BUDGET_US):
		_soft_due.append(f)
	else:
		_soft_spent += _call_later(f)


# The callbacks that did not fit, oldest first. While any wait, newer ones queue behind them, so every step reaches this
# with its whole budget and runs at least one: the queue always empties. Returns the microseconds the callbacks took.
func _drain_soft() -> int:
	var i := 0
	var called := 0
	while i < _soft_due.size() and (_soft_spent < SOFT_BUDGET_US or not paced()):
		var us := _call_later(_soft_due[i])
		_soft_spent += us
		called += us
		i += 1
	if i > 0:
		_soft_due = _soft_due.slice(i)
	return called


# Microseconds of shared main-thread work left in this step. `reserve` keeps a slice back for the next in line.
func work_left(reserve := 0) -> int:
	if not paced():
		return 1 << 30
	if _work_step != step_count:
		_work_step = step_count
		_work_us = 0
	return LIVE_WORK_BUDGET - _work_us - reserve


func work_done(us: int) -> void:
	if work_left() < 1 << 30:
		_work_us += us


func mesh_waiting() -> bool:
	return not _damage_ready.is_empty() or not _piece_builds.is_empty()


# The step's mesh slice, inside the shared budget. An earlier job that ran long costs the installs this frame, never more
# than three in a row: a wound has to show and a dying hull has to split.
func _step_live_mesh(deadline: int) -> void:
	var left := work_left()
	if left <= 0 and mesh_waiting() and _mesh_waits < 3:
		_mesh_waits += 1
		return
	_mesh_waits = 0
	var t0 := Time.get_ticks_usec()
	_step_mesh_work(mini(deadline, t0 + maxi(left, 0)))
	work_done(Time.get_ticks_usec() - t0)


# A hull breach rebuilds on a low-priority worker lane, and there are only a few (three in ten threads). Speculative cuts,
# the ones made for ships that are still alive, filled every lane and left a real wound waiting tens of milliseconds
# (Order 34B, C19_51). They now give way: none starts while any hull is rebuilding, none while a volley is in flight, and
# they never take the last two lanes. A dying ship's own cut never comes through here, so a death is never held. Like the
# rest of the pacing it is off whenever paced() is, so VS_FX_PACE=0 compares a battle with none of it.
const SPEC_CUT_RETRY := 0.25
var _spec_cuts := {}              # worker task -> true: speculative cuts still running
var _volleys_until := -INF        # effect time the last volley in flight has played out


func _has_dying_cut() -> bool:
	for s: SHIP in ships.values():
		if s.gone or not s.dead or s.has_meta("death_hidden"):
			continue
		if s.has_meta("cut_task") or s.damage_pending():
			return true
		if s.has_meta("cut_job"):
			var job: Variant = s.get_meta("cut_job")
			if job is Dictionary and not bool((job as Dictionary).get("built", false)):
				return true
	return false


func hold_speculative_cut() -> bool:
	if not paced():
		return false
	for tid in _spec_cuts.keys():
		if not _death_cut_tasks.has(tid) or WorkerThreadPool.is_task_completed(tid):
			_spec_cuts.erase(tid)
	return now < _volleys_until or breach_busy() or _has_dying_cut() or _spec_cuts.size() >= spec_cut_limit()


func breach_busy() -> bool:
	if not _dmg_held.is_empty():
		return true
	for s: SHIP in ships.values():
		if s.damage_pending() and not s.gone:
			return true
	return false


# Issue 4205 / 4209 (Neon deep perf audit target 6): at most BREACH_REBUILD_CAP hulls rebuild their wounds on the workers
# at once, so live combat keeps worker headroom. Gating lives inside fx_ship._dmg_request so add_mark, hunter scars,
# repairs, deferred stages, and sync_ship all honor the cap while normal sync_ship updates (shields/plates/wear) never stall.
# Dead ships are exempt. Held ships wait in FIFO insertion order and drain oldest first as lanes free.
const BREACH_REBUILD_CAP := 3
const LIVE_BREACH_REBUILD_CAP := 2   # issue 4928 (G4-1): tighter live-fight wound cap to protect main/Jolt cores
var _dmg_held := {}           # ship id -> SHIP waiting for a free rebuild lane (FIFO deduplicated)
var breach_holds := 0         # checks: rebuild requests held for a free rebuild lane
var spec_piece_holds := 0     # checks: steps speculative wreck pieces waited for a breach


func breach_rebuilds() -> int:
	var n := 0
	for s: SHIP in ships.values():
		if s.damage_pending() and not s.gone:
			n += 1
	return n


# Issue 4928 (G4-1): active non-breach combat workers (low-lane cuts + active helper lanes + active scrap tasks).
func live_non_breach_workers() -> int:
	var low_cuts := 0
	for tid: int in _death_cut_tasks:
		if bool(_death_cut_tasks[tid]) and not WorkerThreadPool.is_task_completed(tid): low_cuts += 1
	var scrap := 0
	for tid: int in _scrap_tasks:
		if not WorkerThreadPool.is_task_completed(tid): scrap += 1
	return mini(low_cuts, DEATH.low_lanes()) + DEATH.lanes_in_use() + scrap

func live_workers_busy() -> int: return live_non_breach_workers() + breach_rebuilds()

# True when `s` may start a hull rebuild now.
func breach_room(s: SHIP = null) -> bool:
	if not paced() or (s != null and (s.dead or s.damage_pending())):
		return true
	if not DEATH.live_fight: return breach_rebuilds() < BREACH_REBUILD_CAP
	if UPLOAD_GATE.cpu_stats().y > 0: return false
	return breach_rebuilds() < mini(LIVE_BREACH_REBUILD_CAP, maxi(DEATH.live_worker_budget() - live_non_breach_workers(), 0))


# Called by fx_ship._dmg_request right before worker submission. Returns true if the ship was queued to wait.
func hold_damage_rebuild(s: SHIP) -> bool:
	if s == null or s.dead or s.gone or not paced():
		return false
	if breach_room(s) and _dmg_held.is_empty():
		return false
	if not _dmg_held.has(s.id):
		_dmg_held[s.id] = s
		breach_holds += 1
	return true


func _flush_held_dmg() -> void:
	if _dmg_held.is_empty():
		return
	# Oldest first (a Dictionary keeps insertion order). A dead ship or one already rebuilding goes at once;
	# any other goes only while the live rebuild count, taken again after each one, is under the cap.
	for id in _dmg_held.keys():
		var s: SHIP = ships.get(id)
		if s == null or s.gone:
			_dmg_held.erase(id)
		elif s.dead or breach_room(s):
			_dmg_held.erase(id)
			s._dmg_request(self, true)


static func spec_cut_limit() -> int:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	var lanes := int(threads * float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3)))
	return maxi(lanes - 2, 1)


func note_speculative_cut(tid: int) -> void:
	if tid >= 0:
		_spec_cuts[tid] = true


# Ships that die together open on separate steps (3 waits max); capitals also stagger 1 step past deadline (issue 4928).
func take_split_turn(ship: SHIP, deadline: float, stagger_past_deadline := false) -> bool:
	if paced() and _split_step == step_count and (stagger_past_deadline or now < deadline) and int(_split_waits.get(ship.id, 0)) < 3:
		_split_waits[ship.id] = int(_split_waits.get(ship.id, 0)) + 1
		return false
	_split_waits.erase(ship.id)
	_split_step = step_count
	return true


func _clear_paced() -> void:
	_split_waits.clear()
	_soft_due.clear()
	_soft_spent = 0
	_work_us = 0
	_mesh_waits = 0
	_spec_cuts.clear()
	_volleys_until = -INF
	_dmg_held.clear()


# ---------------------------------------------------------------- emit helpers (t = absolute effect-clock time)

func _p(a0: Vector4, a1: Vector4, a2: Vector4, a3: Vector4, a4: Vector4) -> PackedFloat32Array:
	return POOLS.pack(a0, a1, a2, a3, a4)


const SMOKY := {3: true, 7: true, 8: true, 15: true, 20: true, 23: true, 27: true, 32: true,
	SpriteKind.BIO_CONTACT_GLOB: true, SH.TICK_DROPLET: true}


# `px` (F3 round 2): this sprite's own minimum size on screen, in pixels on a 1080-line screen (0: the kind's floor).
# Used for the moments that must read from the battle camera: impact, muzzle, shield and kill flashes.
# A linear projectile can pack its absolute contact time into the negative side of a4.x. Positive values still loop.
func spr(p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int, vel := Vector3.ZERO,
		drag := 0.0, spin := 0.0, acc := 0.0, px := 0.0, contact_at := 0.0) -> void:
	# every bright, short, flash-like sprite goes through the flash budget here, whoever calls it (muzzle cores, beam
	# contact, secondary pops, death flames): refused or in reduce-flashing mode it becomes a soft lift with no peak
	# Issue 504: the counter adds this sprite's lit area to the bright ones around it (flash_at).
	if i >= FLASH_I and life <= 0.6 and SH.FLASH_SPRITE_FLOORS.has(kind):
		var size := s0 if kind == 13 else maxf(s0, s1) # The crackle does not grow.
		if not flash_at(p, t, size, SH.flash_sprite_floor(kind, px), life):
			kind = 18
			i = minf(i, 3.0) * 0.4
			life = maxf(life * 3.0, 0.4)
	_emit_spr(p, t, life, col, i, s0, s1, kind, vel, drag, spin, acc, px, contact_at)


# The sprite itself, after the flash decision. Pop and shield crackle book their own pictures.
var spr_kinds = null   # checks only (issue 1586): a Dictionary here counts every sprite emitted, by kind
var round_log = null   # issue 4183: an Array while fx_weapons books one shot, filled with every particle that stops on its target
var rib_log = null     # checks only (issue 1586): an Array here logs every ribbon emitted as [start time, colour]


func _emit_spr(p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int, vel := Vector3.ZERO,
		drag := 0.0, spin := 0.0, acc := 0.0, px := 0.0, contact_at := 0.0) -> void:
	if spr_kinds != null:
		spr_kinds[kind] = int(spr_kinds.get(kind, 0)) + 1
	var smoke := kind == SH.ROCKET_SMOKE or SMOKY.has(kind)
	var pool: POOLS.Pool = pools["smk"] if smoke else pools["spr"]
	pool.emit(POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(vel.x, vel.y, vel.z, life), Vector4(col.r, col.g, col.b, i),
		Vector4(s0 * unit, s1 * unit, kind, minf(rng.randf(), 0.999) + floorf(clampf(px, 0.0, 4000.0))), Vector4(-contact_at, acc, drag, spin)))
	if contact_at > 0.0: _log_round(pool, "body")


# The particle just emitted, so fx_weapons can keep its path on the target until it lands (issue 4183).
func _log_round(pool: POOLS.Pool, role: String) -> void:
	if round_log != null:
		(round_log as Array).append({"pool": pool, "slot": posmod(pool.head - 1, pool.cap), "serial": pool.emitted - 1,
			"data": pool.last_packet, "role": role})


# A sprite with its own pixel floor (the same as spr with px; shorter to call).
func sprx(px: float, p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int,
		vel := Vector3.ZERO, drag := 0.0) -> void:
	spr(p, t, life, col, i, s0, s1, kind, vel, drag, 0.0, 0.0, px)


# `wpx`, `lpx` (F3 round 2): this streak's own minimum width and length on screen (pixels at 1080 lines; 0: the kind's).
func flight_streak(p: Vector3, t: float, life: float, col: Color, i: float, length: float, w: float, kind: int, vel: Vector3,
		drag := 0.0, acc := 0.0, wpx := 0.0, lpx := 0.0, contact_at := 0.0) -> void:
	assert(kind not in [1, 7, SPARK_KIND], "Sparks must use fx.spark")
	var pool: POOLS.Pool = pools["null"] if kind == 5 else pools["stk"]
	pool.emit(POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(vel.x, vel.y, vel.z, life),
		Vector4(col.r, col.g, col.b, i), Vector4(length, w * unit, drag, kind), Vector4(-contact_at, acc, wpx, lpx)))
	if contact_at > 0.0: _log_round(pool, "body")


# All thrown sparks use the analytic streak, including crystal glints. This enum selects the
# colour source within the faction palette, not a different renderer.
enum SparkRole { HULL, DEATH, SHIELD, ENGINE, WEAPON }

const SPARK_KIND := 8
# Reserved sprite for cooling coals and stationary glow, not thrown sparks.
const HOT_FLECK_SPRITE := 19


# Keep older callers working. Flight kinds keep their own path, but retired spark
# kinds use the shared spark mask with the caller's original tint and blur time.
func stk(p: Vector3, t: float, life: float, col: Color, i: float, length: float, w: float, kind: int, vel: Vector3,
		drag := 0.0, acc := 0.0, wpx := 0.0, lpx := 0.0, contact_at := 0.0) -> void:
	if kind in [1, 7, SPARK_KIND]:
		spark(p, t, life, FLOOK.FALLBACK, i, length, w, vel, drag, wpx, lpx, SparkRole.HULL, col)
	else:
		flight_streak(p, t, life, col, i, length, w, kind, vel, drag, acc, wpx, lpx, contact_at)


static func spark_colour(faction: String, role := SparkRole.HULL) -> Color:
	var look := FLOOK.of(faction)
	match int(look.get("wound_kind", 0)):
		1: return Color.TRANSPARENT # Living tissue throws droplets and spores, never sparks.
		3:
			return look.get("accent", look["damage_glow"]) if role == SparkRole.ENGINE else look["damage_glow"]
		2: return FLOOK.death_spark(faction)
	match role:
		SparkRole.DEATH: return FLOOK.death_spark(faction)
		SparkRole.SHIELD: return FLOOK.shield(faction)
		SparkRole.ENGINE: return FLOOK.engine(faction)
		SparkRole.WEAPON: return FLOOK.weapon(faction)
	return look["damage_glow"]


# Shutter is a length of motion history in effect seconds. Velocity is in world units/s.
# Pixel floors describe the whole soft mask, not the hot core.
func spark(p: Vector3, t: float, life: float, faction: String, intensity: float, shutter: float, width: float,
		vel: Vector3, drag := 0.0, wpx := 0.0, lpx := 0.0, role := SparkRole.HULL, tint := Color.TRANSPARENT) -> void:
	if closed or not p.is_finite() or not vel.is_finite() or life <= 0.0 or intensity <= 0.0:
		return
	if role == SparkRole.DEATH and faction == "glasswrights": return
	if not director.keep("spark", p): return   # issue 3063: background sparks thin under load
	var data := spark_particle(p, t, life, faction, intensity, shutter, width * unit, vel, drag, wpx, lpx, role, 0.0, tint)
	if not data.is_empty():
		(pools["stk"] as POOLS.Pool).emit(data)


# Issue 4154: one burst of solid splinters and embers of what `faction` builds its hulls from (fx/fx_substance.gd), leaving
# `p` along `axis`. `size` is the card's width in effect units, `life` in seconds. It never touches `rng`: callers that used
# to throw streaks spend the same draws themselves, so every later effect keeps its path.
# False only when there is no card to draw; a burst the director thins out still counts as handled.
func motes(p: Vector3, axis: Vector3, t: float, faction: String, size: float, life: float, power := 1.0,
		tint := Color.TRANSPARENT, drift := Vector3.ZERO) -> bool:
	if closed or not p.is_finite() or not drift.is_finite() or size <= 0.0 or life <= 0.0:
		return true
	if not director.keep("spark", p):
		return true
	var row := SUBSTANCE.motes(faction)
	var calm := 0.68 if reduce_flashing else 1.0
	var strength: float = power * float(row["power"]) * calm
	var card := str(row["card"])
	if card.is_empty():
		var droplets := PILOT.draw(self, PILOT.HIT, "sparks", p, axis, t, size * unit, life, strength, 0.0, false, null, null, drift, null, true)
		if droplets == null:
			return false
		(droplets.material_override as ShaderMaterial).set_shader_parameter("metal_mote_tint", tint)
		return true
	return WEAP.COMBAT_VFX.draw(self, card, p, axis, t, size * float(row["size"]), life * float(row["life"]),
		tint if tint.a > 0.0 else row["tint"], strength, drift, 1.0, minf(float(row["px"]), 12.0 * size), null, false)


# The idle drive uses these same attributes in a looping hull-local batch.
static func spark_particle(p: Vector3, t: float, life: float, faction: String, intensity: float, shutter: float,
		width: float, vel: Vector3, drag: float, wpx: float, lpx: float, role: int, period := 0.0,
		tint := Color.TRANSPARENT) -> PackedFloat32Array:
	var col := spark_colour(faction, role)
	if col.a <= 0.0:
		return PackedFloat32Array()
	if tint.a > 0.0:
		col = tint
	var glass := 1.0 if int(FLOOK.of(faction).get("wound_kind", 0)) == 2 else 0.0
	return POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(vel.x, vel.y, vel.z, life),
		Vector4(col.r, col.g, col.b, intensity), Vector4(clampf(shutter, 0.015, 0.20), width, maxf(drag, 0.0), SPARK_KIND),
		Vector4(period, glass, wpx, lpx))


# ShipView supplies the existing movement scatter, on this same battle clock and pool.
func _thrust_spark(p: Vector3, life: float, faction: String, world_width: float, vel: Vector3) -> void:
	spark(p, now, life, faction, 2.0, 0.045, world_width / maxf(unit, 1e-4), vel, 2.0, 0.0, 0.0, SparkRole.ENGINE)


func shot_pass_by(at: float, p: Vector3) -> void:
	if sound() != null:
		later(at, func play_pass_by() -> void:
			var sx = sound()
			if sx != null:
				sx.play("shot_pass_by", {"pos": p}))


# The battle's sound node, looked up when a cue plays (Artoo on PR 1699): the battle builds the effects (setup) before
# its Sfx node, so the node handed to setup is null there; the host's sfx field is read again until one exists.
func sound():
	if not is_instance_valid(_sfx):
		var host := get_parent()
		_sfx = host.get("sfx") if host != null and "sfx" in host else null
	return _sfx if is_instance_valid(_sfx) else null


# One head follows the real gauss flight; its deposited light cools for 0.70 s.
# Unlike ordinary capped streaks, this history is measured against shot length.
func null_trace(from: Vector3, to: Vector3, t: float, flight: float, col: Color, k: float, contact_at := 0.0) -> void:
	var dv := to - from
	var axis := dv.normalized()
	(pools["null"] as POOLS.Pool).emit(POOLS.pack(Vector4(from.x, from.y, from.z, t),
		Vector4(axis.x, axis.y, axis.z, flight + 0.70), Vector4(col.r, col.g, col.b, 5.0),
		Vector4(dv.length(), 0.4 * k * unit, flight, 5.0), Vector4(-contact_at, 0.0, 0.0, 0.0)))
	if contact_at > 0.0: _log_round(pools["null"], "trace")


# Positive a4.y selects a headless trace and carries the local cooling time.
const LASER_FADE := 0.10
func laser_wake(from: Vector3, to: Vector3, t: float, flight: float, col: Color, k: float) -> void:
	var keep: int = rng.state
	var phase: float = rng.randf()   # the retired ribbon's one draw, even if the ring is busy
	if quality == "low":
		rng.state = keep   # Low skipped the old ribbon entirely
		return
	var pool: POOLS.WakePool = pools.get("laser_wake")
	var dv := to - from
	var span := dv.length()
	if pool == null or span < 0.01 or flight <= 0.0:
		return
	var axis := dv / span
	var packet := POOLS.pack(Vector4(from.x, from.y, from.z, t), Vector4(axis.x, axis.y, axis.z, flight + LASER_FADE),
		Vector4(col.r, col.g, col.b, 0.45), Vector4(span, 0.16 * k * unit, flight, phase), Vector4(0.0, LASER_FADE, 0.0, 0.0))
	if pool.try_emit(packet, now):
		_log_round(pool, "trace")


# A spent span never enters round tracking or retries a busy slot.
func beam_wake(from: Vector3, to: Vector3, cut: float, fade: float, col: Color, width: float, edge: float) -> void:
	var pool: POOLS.WakePool = pools.get("laser_wake")
	var span := from.distance_to(to)
	if pool == null or span < 0.01 or fade <= 0.0:
		return
	var axis := (to - from) / span
	pool.try_emit(POOLS.pack(Vector4(from.x, from.y, from.z, cut), Vector4(axis.x, axis.y, axis.z, fade),
		Vector4(col.r, col.g, col.b, 0.32), Vector4(span, width, 0.0, 0.0),
		Vector4(0.0, fade, edge, span / (12.0 * unit))), now)


# `px` (F3 round 2): the ring's own final size on screen in pixels (shock rings and ripples, kinds 1 to 3); the floor
# grows with the ring, so a far ring still expands.
func ring(p: Vector3, n: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int,
		speed := 0.0, drag := 0.0, px := 0.0, seed_override := -1.0) -> void:
	var seed_value: float = rng.randf() if seed_override < 0.0 else seed_override
	(pools["rng"] as POOLS.Pool).emit(POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(n.x, n.y, n.z, life),
		Vector4(col.r, col.g, col.b, i), Vector4(s0 * unit, s1 * unit, kind, seed_value), Vector4(0.0, speed, drag, px)))


func rib(p: Vector3, dir: Vector3, length: float, t: float, life: float, col: Color, i: float, w0: float, w1: float, kind: int, beam := {}) -> void:
	if rib_log != null:
		rib_log.append([t, col])
	var pool_key := "arc" if kind == 10 else ("nlance" if kind == SH.RIB_NULL_LANCE else "rib")
	var pool: POOLS.Pool = pools[pool_key]
	pool.emit(POOLS.pack(Vector4(p.x, p.y, p.z, kind), Vector4(dir.x, dir.y, dir.z, length),
		Vector4(col.r, col.g, col.b, i), Vector4(w0 * unit, w1 * unit, rng.randf(), 0.0), Vector4(t, life, 0.0, 0.0)))
	if not beam.is_empty():
		pool.bind_beam(beam, "ribbon")


func shd(p: Vector3, t: float, life: float, vel: Vector3, size: float, heat: float, spin := 4.0, drag := 0.3, tint := 0.0) -> void:
	var ax = rdir()
	(pools["shd"] as POOLS.Pool).emit(POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(vel.x, vel.y, vel.z, life),
		Vector4(ax.x, ax.y, ax.z, spin), Vector4(size * unit, 0.0, tint, drag), Vector4(heat, rng.randf(), 0.0, 0.0)))


# Hull ejecta shares one bounded ring. A negative profile key gives a lead piece the full screen-size floor.
func hit_fragment(p: Vector3, t: float, life: float, vel: Vector3, size: float, heat: float, spin: float, drag: float,
		paint: Color, profile: int, lead: bool, finish := {}) -> void:
	var ax := rdir()
	var particle := POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(vel.x, vel.y, vel.z, life),
		Vector4(ax.x, ax.y, ax.z, spin), Vector4(size * unit, rng.randf(), -1 - profile if lead else profile, drag),
		Vector4(paint.r, paint.g, paint.b, heat))
	(pools["plate"] as FRAGMENTS.Pool).emit(particle, finish)


func dst(p: Vector3, t: float, life: float, s0: float, s1: float, kind: int, strength: float, axis := Vector3.UP,
		beam := {}, fraction := -1.0, span_floor := 0.0, span_scale := 0.0) -> void:
	if not pools.has("dst"):
		return
	if not director.lens_ok(p):   # issue 3063: no heat distortion away from the key shot once the background thins
		return
	var ax := axis.normalized() if axis.length_squared() > 1e-6 else Vector3.UP
	(pools["dst"] as POOLS.Pool).emit(POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(ax.x, ax.y, ax.z, life), Vector4(1, 1, 1, 1),
		Vector4(s0 * unit, s1 * unit, kind, strength), Vector4(0.0, float(not beam.is_empty()), 0.0, 0.0)))
	if not beam.is_empty():
		pools["dst"].bind_beam(beam, "lens", fraction, span_floor * unit, span_scale * unit)


func rdir() -> Vector3:
	var z = rng.randf() * 2.0 - 1.0
	var an = rng.randf() * TAU
	var r = sqrt(1.0 - z * z)
	return Vector3(r * cos(an), r * sin(an), z)


func rcone(axis: Vector3, spread: float) -> Vector3:
	return (axis.normalized() + rdir() * spread).normalized()


# ---------------------------------------------------------------- flash budget (API.md 8)

# Ask to put a counted flash on screen at time T. Returns true when it may draw as a bright flash; false means draw the
# calm version (soft lift, ring, sparks) and no light. Flashes inside FLASH_WINDOW (0.12 s) of a counted one merge
# into it (free). The budget is a trailing window: the second up to T may hold at most FLASH_CAP counted flashes,
# this one included. Volleys book impacts ahead of time, so a flash already booked later than T must also keep its own
# trailing second within the cap once T is in it; that is the second loop (without it a late booking could break the
# cap for a flash booked earlier).
#
# Issue 504: flash_ok(T) still counts unconditionally (a flash whose area is unknown always counts: the vent ignition,
# the death core, a big light). Given where it is (p, its world size, its pixel floor, its life) a counted flash is also
# remembered for the area sums of flash_at, so a small flash beside it adds up with it.
func flash_ok(T: float, p := Vector3.INF, size := 0.0, px := 0.0, life := FLASH_WINDOW, hero := false,
		max_extent := 0.0) -> bool:
	if reduce_flashing:
		return false
	var c := PackedFloat64Array([-1.0, -1.0, -1.0])
	if p != Vector3.INF:
		var has_cam: bool = camera != null and is_instance_valid(camera) and camera.is_inside_tree()
		var cd := _flash_disc(p, size, px, max_extent)
		if has_cam and cd.is_empty():
			return true   # behind the camera: not on screen, spends no flash slot
		if not cd.is_empty():
			c = cd
	var ok := _flash_count(T, hero)
	if ok and c[2] >= 0.0:
		_flash_remember(T, life, c)
	_flash_note(T, c, -1.0, 1 if ok else 0, 1 if ok else 0, life)
	return ok


func _flash_count(T: float, hero: bool) -> bool:
	var cap := FLASH_CAP if hero else FLASH_ROUTINE_CAP
	var near := PackedFloat64Array()
	for f in _flashes:
		if absf(f - T) < FLASH_WINDOW:
			return true
		if absf(f - T) < 1.0:
			near.append(f)
	# the trailing second (T - 1, T]
	var c := 1
	for f in near:
		if f <= T:
			c += 1
	var ok := c <= cap
	# flashes booked after T: their trailing seconds (f - 1, f] now hold T too
	if ok:
		for f2 in near:
			if f2 > T:
				var c2 := 1
				for f in near:
					if f > f2 - 1.0 and f <= f2:
						c2 += 1
				if c2 > cap:
					ok = false
					break
	if not ok:
		_refused.append(T)
		if _refused.size() > 64:
			_refused = _refused.slice(32)
		return false
	_flashes.append(T)
	flash_log.append(T)
	if _flashes.size() > 64:
		var keep = PackedFloat64Array()
		for f in _flashes:
			if f > now - 2.0:
				keep.append(f)
		_flashes = keep
	return true


# Issue 504: the flash counter by area, as W3C counts it. Ask to draw one bright, short flash (world size `size`, pixel
# floor `px` at 1080 lines, bright for `life` seconds) at p at time T. True: draw it bright. False: draw the calm
# version (same size and colour, slower rise, lower peak; its light rises softly too, see light()).
# How it decides:
#  1. Its lit area is a disc as wide as the sprite is drawn (the pixel floor counts), rounded up to whole pixels. The
#     baked flashes' sizes are their widest lit extent with bloom, so the disc is larger than the real fireball.
#  2. A flash within FLASH_WINDOW of a counted flash is part of that flash (free), as before.
#  3. Otherwise every bright flash whose bright time overlaps this one's is added up inside each 10 degree box that
#     could hold this one. Each flash adds the smaller of its disc area and its bounding square's overlap with the box,
#     which is never less than the real overlap. If any box holds more than flash_limit_px2 (the guideline's 0.006 sr), this is a
#     general flash: it is counted against FLASH_CAP (three in any rolling second) like any other, or refused.
#  4. Small flashes far apart never add up; small flashes close together do.
# Reduce flashing: false at once, as on main (nothing is booked or remembered).
# Issue 461: `yield_last` (gun hits and muzzles, not torpedoes): a flash that would have to be counted is drawn soft
# instead, so gun fire never spends the three flashes a second that deaths' core flashes need. In the 20-ship storm gate
# salvos of shell hits stacked past the limit, were counted (often booked ahead, at the volley's fire time) and a frigate's
# and a cruiser's core flash were then turned soft. Its log row is marked as yielded (flash_area_log column 9).
# Hero beats can book the reserved third slot, never a fourth. Small, uncounted flashes keep their area test.
func flash_at(p: Vector3, T: float, size: float, px := 0.0, life := FLASH_WINDOW, yield_last := false, hero := false) -> bool:
	return _flash_at_impl(p, T, size, px, life, yield_last, hero, 0.0)


func flash_at_capped(p: Vector3, T: float, size: float, px := 0.0, max_extent := 0.0, life := FLASH_WINDOW,
		yield_last := false, hero := false) -> bool:
	return _flash_at_impl(p, T, size, px, life, yield_last, hero, max_extent)


func _flash_at_impl(p: Vector3, T: float, size: float, px: float, life: float, yield_last: bool, hero: bool,
		max_extent: float) -> bool:
	flash_lift = false
	if reduce_flashing:
		return false
	if camera == null or not is_instance_valid(camera):
		return flash_ok(T, Vector3.INF, 0.0, 0.0, life, hero)   # no camera: every bright flash counts
	var t0 := Time.get_ticks_usec()
	var c := _flash_disc(p, size, px, max_extent)
	if c.is_empty():
		pend("flash", t0)
		return true   # behind the camera: not on screen
	for f in _flashes:
		if absf(f - T) < FLASH_WINDOW:
			_flash_remember(T, life, c)
			_flash_note(T, c, -1.0, 0, 1, life)
			pend("flash", t0)
			return true
	var lit := _flash_lit_max(T, life, c)
	var bright := true
	var counted := 0
	if lit > flash_limit_px2():
		if yield_last:
			bright = false
			flash_lift = _soft_full(T, c)
			if not flash_lift:
				_soft_mem.append([T, c[0], c[1]])
			_refused.append(T)
			if _refused.size() > 64:
				_refused = _refused.slice(32)
			if flash_area_logging:
				flash_area_log.append([T, c[0], c[1], c[2], lit, 0, 0, maxf(life, FLASH_WINDOW), 1])
			pend("flash", t0)
			return false
		else:
			bright = _flash_count(T, hero)
			counted = 1 if bright else 0
	if bright:
		_flash_remember(T, life, c)
	_flash_note(T, c, lit, counted, 1 if bright else 0, life)
	pend("flash", t0)
	return bright


# opus_check_524b: how many flashes (counted bright ones anywhere, conservatively, plus remembered soft ones inside this
# 10 degree field) fall in the second before T. At FLASH_CAP or more the field is full: the next gun flash gets no peak.
func _soft_full(T: float, c: PackedFloat64Array) -> bool:
	var box := flash_box_px()
	var n := 0
	for f in _flashes:
		if f <= T and T - f < 1.0:
			n += 1
	var keep: Array = []
	for e in _soft_mem:
		if T - float(e[0]) < 1.0:
			keep.append(e)
			if float(e[0]) <= T and absf(float(e[1]) - c[0]) < box and absf(float(e[2]) - c[1]) < box:
				n += 1
	_soft_mem = keep
	return n >= FLASH_CAP


# The side of a 10 degree box in viewport pixels (rounded down, so the box and the limit are never overstated).
# Assumes the game fills the screen's height; in a smaller window the real box is bigger, so this stays cautious.
func flash_box_px() -> float:
	var vh := _flash_vh()
	var screen_h := flash_screen_in / sqrt(1.0 + flash_aspect * flash_aspect)
	var side_in := 2.0 * flash_view_in * tan(deg_to_rad(FLASH_FIELD_DEG) * 0.5)
	return floorf(vh * side_in / screen_h)


# The most flash area allowed at once in any 10 degree field, in viewport pixels (see FLASH_SR above): the smaller of the
# guideline's steradian figure and a quarter of its rectangle estimate. Both are rounded down.
func flash_limit_px2() -> float:
	var vh := _flash_vh()
	var screen_h := flash_screen_in / sqrt(1.0 + flash_aspect * flash_aspect)
	var rad_per_px := (screen_h / vh) / flash_view_in
	var by_sr := floorf(FLASH_SR / (rad_per_px * rad_per_px))
	var w := flash_box_px()
	var h := floorf(w * FLASH_W3C_BOX.y / FLASH_W3C_BOX.x)
	var by_box := floorf(FLASH_W3C_SHARE * w * h)
	return minf(by_sr, by_box)


func _flash_vh() -> float:
	if camera != null and is_instance_valid(camera) and camera.is_inside_tree():
		return maxf(camera.get_viewport().get_visible_rect().size.y, 1.0)
	return 1080.0


# [Screen x, y, diameter]. Like the billboard shaders, project a camera-facing extent at its view-space Z.
# Match px_world in fx_shaders.gd for the floor, including orthographic cameras and the near-depth clamp.
# When max_extent > 0, mirror layers/core.gd's `size = min(size, max_extent)` cap so capped cards never over-book.
func _flash_disc(p: Vector3, size: float, px: float, max_extent := 0.0) -> PackedFloat64Array:
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree() or camera.is_position_behind(p):
		return PackedFloat64Array()
	var projection := camera.get_camera_projection()
	var depth := -(camera.get_camera_transform().affine_inverse() * p).z
	var ortho := projection.w.w > 0.5
	var p11 := absf(projection.y.y)
	var clip_w := 1.0 if ortho else depth
	if clip_w <= 0.0:
		return PackedFloat64Array()
	var floor_depth := 1.0 if ortho else maxf(depth, 0.01)
	var vh := _flash_vh()
	var world_px := size * float(unit) * p11 * vh / (2.0 * clip_w)
	var floor_px := px * float(min_px) * (vh / 1080.0) * (floor_depth / clip_w) * (p11 / maxf(p11, 0.0001))
	var diam_px := maxf(world_px, floor_px)
	if max_extent > 0.0:
		var cap_px := max_extent * float(unit) * p11 * vh / (2.0 * clip_w)
		diam_px = minf(diam_px, cap_px)
	var sp := camera.unproject_position(p)
	return PackedFloat64Array([sp.x, sp.y, ceilf(diam_px)])


func _flash_remember(T: float, life: float, c: PackedFloat64Array) -> void:
	flash_cands.append(PackedFloat64Array([T, maxf(life, FLASH_WINDOW), c[0], c[1], c[2]]))
	if flash_cands.size() > 48:
		var keep: Array = []
		for e in flash_cands:
			if float(e[0]) + float(e[1]) > now - 1.0:
				keep.append(e)
		flash_cands = keep


func _flash_note(T: float, c: PackedFloat64Array, lit: float, counted: int, bright: int, life := FLASH_WINDOW) -> void:
	if flash_area_logging:
		flash_area_log.append([T, c[0], c[1], c[2], lit, counted, bright, maxf(life, FLASH_WINDOW)])


# The most lit area any 10 degree box around c can hold from the bright flashes that overlap c in time (c included).
func _flash_lit_max(T: float, life: float, c: PackedFloat64Array) -> float:
	var l := maxf(life, FLASH_WINDOW)
	var S := flash_box_px()
	var g := maxf(floorf(S / FLASH_GRID_DIV), 1.0)
	var B := S + g
	var r := float(c[2]) * 0.5
	# the bright flashes that overlap c in time and could share a tested box with it, as rectangles (c included)
	var rx0 := PackedFloat64Array([c[0] - r])
	var rx1 := PackedFloat64Array([c[0] + r])
	var ry0 := PackedFloat64Array([c[1] - r])
	var ry1 := PackedFloat64Array([c[1] + r])
	var cap := PackedFloat64Array([PI * 0.25 * c[2] * c[2]])
	var reach := r + B
	for e in flash_cands:
		if float(e[0]) < T + l and T < float(e[0]) + float(e[1]):
			var er := float(e[4]) * 0.5
			if absf(float(e[2]) - c[0]) < reach + er and absf(float(e[3]) - c[1]) < reach + er:
				rx0.append(float(e[2]) - er)
				rx1.append(float(e[2]) + er)
				ry0.append(float(e[3]) - er)
				ry1.append(float(e[3]) + er)
				cap.append(PI * 0.25 * float(e[4]) * float(e[4]))
	var n := cap.size()
	# cheap case: all of them together are under the limit, so no box can be over it (still an upper bound)
	var total := 0.0
	for j in n:
		total += cap[j]
	if total <= flash_limit_px2():
		return total
	var best := 0.0
	var kx0 := floori((c[0] - r - B) / g)
	var kx1 := floori((c[0] + r) / g)
	var ky0 := floori((c[1] - r - B) / g)
	var ky1 := floori((c[1] + r) / g)
	# per column of boxes, each flash's x overlap once; then each row adds its y overlap
	var wx := PackedFloat64Array()
	wx.resize(n)
	for kx in range(kx0, kx1 + 1):
		var ox := kx * g
		for j in n:
			wx[j] = minf(ox + B, rx1[j]) - maxf(ox, rx0[j])
		for ky in range(ky0, ky1 + 1):
			var oy := ky * g
			var sum := 0.0
			for j in n:
				if wx[j] > 0.0:
					var wy := minf(oy + B, ry1[j]) - maxf(oy, ry0[j])
					if wy > 0.0:
						sum += minf(wx[j] * wy, cap[j])
			if sum > best:
				best = sum
	return best


# A bright pop (impact flash, explosion core) through the budget: the full flash, or a ring and a gentle lift.
# `px` is the pop's own pixel floor (see spr); a pop only spends a slot if the combined area calls for it.
func pop(p: Vector3, T: float, col: Color, size: float, i: float, n := Vector3.UP, life := 0.14, px := 0.0) -> void:
	# Issue 504: one booking by area (flash_at), whatever its brightness (as on main: every pop is a candidate); the
	# bright sprite is then drawn without a second booking.
	if flash_at(p, T, size, SH.flash_sprite_floor(0, px), life):
		_emit_spr(p, T, life, col, i, size * 0.6, size, 0, Vector3.ZERO, 0.0, 0.0, 0.0, px)
	else:
		spr(p, T, maxf(life * 3.0, 0.4), col, minf(i, 3.0) * 0.4, size * 0.5, size * 1.2, 18, Vector3.ZERO, 0.0, 0.0, 0.0, px * 0.8)
		ring(p, n, T, 0.5, col, 1.2, size * 0.3, size * 1.4, 2, 0.0, 0.0, px)


# ---------------------------------------------------------------- lights

# shape 0 decay, 1 sustain (fades in and out), 2 ramp up (charge)
# A big decaying light is a flash on the hulls it lights: it goes through the budget like a sprite (merging with the
# pop it comes with). A refused flash draws no light at all: a light that goes with a flash the budget turned down
# (within FLASH_WINDOW of it) is dropped, whatever its size. In reduce-flashing mode decay lights rise lower and slower.
#
# Issue 504: a light that goes with a refused flash is no longer dropped. It keeps its colour and place and rises softly
# (shape 3: a 0.1 s or longer rise, then the same fall) at most just under the peak that counts, so the hulls around a
# refused flash are still lit without a sharp step. Reduce Flashing also softens queued or already visible lights.
# Issue 461 (audit item 11): `reach` is how far the light carries, in world units (0: the pool's standing 30, about 1.7
# hexes). A torpedo hit and a death's core flash pass two to three hexes, so the hulls round them are lit for the length
# of the flash. Reach changes only how far the light falls off, never its peak, so the flash counter's rules are the same.
# Issue 4591: Reduce Flashing softens sustained and charge lights (shapes 1 and 2) too. _update_lights does it as it draws
# them, so the booked event stays as it is and the switch reaches queued and visible lights either way (_calm_curve).
# A light whose flash already got a permit does not inherit a different event's refusal.
# Issue 3063 finish run 2: blast_shadow is explicit opt-in for large explosions (cruiser/capital death cores and novas),
# never ordinary weapon or torpedo hits.
static func _default_light_specular(shape: int, peak: float, reach: float, blast_shadow: bool) -> float:
	if shape == 2:
		return LIGHT_SPEC_CHARGE
	if blast_shadow or reach >= 28.0 or peak >= FLASH_LIGHT:
		return LIGHT_SPEC_BLAST
	if shape == 1:
		return LIGHT_SPEC_BEAM
	return LIGHT_SPEC_WEAPON


func light(p: Vector3, t: float, life: float, peak: float, col: Color, shape := 0, reach := 0.0, booked := false,
		blast_shadow := false, specular := -1.0, ssil_blast := false) -> Array:
	if shape == 0 and not reduce_flashing and not booked:
		var refused := false
		for f in _refused:
			if absf(f - t) < FLASH_WINDOW:
				refused = true
				break
		if not refused and peak >= FLASH_LIGHT and not flash_ok(t):
			refused = true
		if refused:
			shape = 3
			peak = minf(peak, FLASH_LIGHT * 0.9)
			life = maxf(life * 1.8, 0.4)
	if reduce_flashing and shape == 0:
		peak *= CALM_LIGHT_K
		life *= 1.8
		shape = 3
	var spec := specular if specular >= 0.0 else _default_light_specular(shape, peak, reach, blast_shadow)
	var event := [p, t, life, peak, col, shape, reach, booked, false, blast_shadow, false, spec, ssil_blast]
	_lev.append(event)
	return event


# How long a sustained (1) or charge (2) light shows under Reduce Flashing: room for the soft rise and fall.
static func _calm_life(shape: int, life: float) -> float:
	return life + CALM_CHARGE_FALL_S if shape == 2 else maxf(life, 2.0 * CALM_LIGHT_RAMP_S)


# That light `a` seconds in, as a share of its booked peak.
static func _calm_curve(shape: int, a: float, life: float) -> float:
	if shape == 2:
		var u := minf(a / life, 1.0)
		return CALM_LIGHT_K * u * u * (1.0 - smoothstep(0.0, CALM_CHARGE_FALL_S, a - life))
	var shown := _calm_life(shape, life)
	var rise := maxf(0.08 * shown, CALM_LIGHT_RAMP_S)
	var fall := maxf(0.15 * shown, CALM_LIGHT_RAMP_S)
	return CALM_LIGHT_K * smoothstep(0.0, rise, a) * (1.0 - smoothstep(shown - fall, shown, a))


# Normal sustained (1) light level at normalized age `u` and effect time `t`, as a share of its booked peak.
static func _sustain_level(u: float, t: float) -> float:
	return smoothstep(0.0, 0.08, u) * (1.0 - smoothstep(0.85, 1.0, u)) * (0.88 + 0.12 * sin(t * 50.0))


# Issue 4727: a sustained (1) light already lit when Reduce Flashing came on at `calm_at` never rises above its
# switch-time brightness or CALM_LIGHT_K, then fades out on the calm tail.
static func _calm_sustain_tail(a: float, life: float, at_age: float, calm_at: float) -> float:
	var shown := _calm_life(1, life)
	var fall := maxf(0.15 * shown, CALM_LIGHT_RAMP_S)
	return minf(CALM_LIGHT_K, _sustain_level(at_age / life, calm_at)) * (1.0 - smoothstep(shown - fall, shown, a))


# Issue 4727: a charge (2) light already lit when Reduce Flashing came on freezes at its switch-time brightness
# (capped at CALM_LIGHT_K) and keeps its calm fade-out tail so it never dips-then-rises or climbs past the switch.
static func _calm_charge_tail(a: float, life: float, at_age: float) -> float:
	if at_age <= 0.0 or at_age > life:
		return 0.0
	var u_at := at_age / life
	return minf(CALM_LIGHT_K, u_at * u_at) * (1.0 - smoothstep(0.0, CALM_CHARGE_FALL_S, a - life))


# Soft-rise burst (3) level at normalized age `u` (issue 504), as a share of its stored peak.
static func _soft_burst_level(u: float) -> float:
	if u <= 0.0 or u >= 1.0:
		return 0.0
	return smoothstep(0.0, 0.25, u) if u < 0.25 else pow(1.0 - (u - 0.25) / 0.75, 2.0)


# Issue 4352 (Pilot C): `event` (what light() returned) burns `hot` and cools into `cool`, its glint easing from `spec` back
# to its own and its place easing out by `slide` (a gun's light runs back over the hull that fired). Peak, life, shape and
# reach stay and the pool ranks it where it was booked, so the flash budget, the SSIL gate and the pool's order see the light
# they always did. Charge lights stay out.
func hot_light(event: Array, hot: Color, cool: Color, spec: float, slide := Vector3.ZERO) -> void:
	if not visual_pilot_c or event.size() != 13 or int(event[5]) == 2:
		return
	event.append(hot)
	event.append(cool)
	event.append(spec)
	event.append(slide)


# The drawn row of a hot light `a` seconds old. Reduce Flashing and a softened light (shape 3) never come here.
func _heat_row(row: Array, e: Array, a: float) -> void:
	var heat := 1.0 - smoothstep(0.04, HOT_LIGHT_S, a)
	row[0] = (e[0] as Vector3) + (e[16] as Vector3) * (1.0 - heat)
	row[2] = (e[14] as Color).lerp(e[13], heat)
	row[7] = lerpf(float(e[11]), float(e[15]), heat)
	row[8] = e


# Settings pauses the game, so Reduce Flashing cannot wait for the next step: the hot lights on screen take the older look's
# place, colour and glint at once (or their heat again, if it goes off before a step), and the smoke beside them that light.
# The clock, the events, every light's energy and its slot stay. A light the last step drew without heat is left alone.
func _redraw_hot_lights() -> void:
	var redrawn := false
	for s in mini(_slot_row.size(), _lpool.size()):
		var raw: Variant = _slot_row[s]
		if raw == null or not is_instance_valid(_lpool[s]) or not (_lpool[s] as OmniLight3D).visible:
			continue
		var row: Array = raw
		if row[8] == null:
			continue
		var e: Array = row[8]
		if reduce_flashing:
			row[0] = e[0]
			row[2] = e[4]
			row[7] = float(e[11])
		else:
			_heat_row(row, e, now - float(e[1]))
		var l: OmniLight3D = _lpool[s]
		l.position = row[0]
		l.light_color = row[2]
		l.light_specular = row[7]
		redrawn = true
	if redrawn:
		_row_step = -2   # the kept rows no longer say what these nodes hold
		_lit_step = -1
		_update_smoke(_smoke_gain_last)


# Reach is in world units over unit (0 uses LIGHT_REACH). Keep cavity falloff and fog unless the caller opts out.
func light_source(node: Node3D, off: Vector3, col: Color, base: float, flick := 0.3, reach := 0.0,
		phase := -1.0, local_only := false, specular := LIGHT_SPEC_BASE) -> Dictionary:
	var s = {"node": node, "off": off, "col": col, "base": base, "flick": flick, "on": true,
		"seed": rng.randf() * 10.0 if phase < 0.0 else phase, "reach": reach, "local_only": local_only, "spec": specular}
	_lsrc.append(s)
	return s


# Issue 4205 (Neon deep perf audit target 6): the light update reuses its scratch. The drawn rows (_ev), the transit
# candidates (_want), the beam's hull scan and the expired-entry filters are refilled in place every step, so a busy
# frame makes no new Array or Dictionary for them; and a calm frame (no event light, no lit source, no transit row, every
# pool light already off) returns at once.
var _ev: Array = []                  # this step's candidate lights, sorted: views into _ev_rows
var _ev_rows: Array = []             # [pos, energy, colour, reach, local_only, shadow, rank, specular, hot, owner, slot_ref],
                                     # kept between steps; hot is the light's event while hot_light heats it (issue 4352), else null
# Issue 5377 (Order 5A / G4-4): pin pooled OmniLight3D slots to active light identities across frames so rank
# shifts do not relocate stationary lights across _lpool indices (avoiding Forward+ BVH/cluster re-binning churn).
var _slot_owner: Array = []          # size _lpool.size(): owning _lev Array or _lsrc Dictionary for slot s, else null
var _slot_row: Array = []            # size _lpool.size(): _ev row currently drawn in slot s (for _redraw_hot_lights), else null
var _slot_kept := PackedByteArray()  # size _lpool.size(): 1 if slot s kept its prior owner this step
var _slot_win := PackedInt32Array()  # size _lpool.size(): _ev index assigned to slot s this step, or -1 if off
var _slot_fog := PackedByteArray()   # size _lpool.size(): 1 if slot s scatters volumetric fog (fog_rank < 2)
var _win_idx := PackedInt32Array()   # scratch: _ev indices of winning lights this step
var _win_fog := PackedByteArray()    # scratch: fog-scatter flag per winning light
var _win_slot := PackedInt32Array()  # scratch: assigned _lpool slot per winning light
var _unkept_occ := PackedInt32Array()   # scratch: unkept slots with a non-null previous owner (fallback scan)
var _free_slots := PackedInt32Array()   # scratch: unkept slots available for newly entering winners
var _lev_slot := PackedInt32Array()  # parallel slot hint for _lev[i] (-1 when unplaced)
var _lsrc_slot := PackedInt32Array() # parallel slot hint for _lsrc[i] (-1 when unplaced)
var _fresh_e: Array = []             # the events that show for the first time this step, biggest blast first
var _fresh_i := PackedInt32Array()   # and each one's _ev_rows index
var _want: Array = []                # this step's transit candidates, sorted: views into _want_rows
var _want_rows: Array = []           # [pos, energy, transit row, rank], kept between steps
var _lit_hulls := {}                 # hull id -> true: one beam light a hull this step
var _pass_pts := PackedVector3Array()   # _beam_pass_points' answer, refilled per beam
var _scan_d := PackedFloat32Array()  # a beam's hull scan: each new hull's gap, nearest first
var _scan_id: Array = []             # and its id
var _gone: Array = []                # hulls a beam no longer passes
var _ev_cmp := Callable()
var _want_cmp := Callable()
# Issue 4326: what each event light and then each transit light was last given, so an update compares and _ensure_lit reads
# here and never asks the 88 light nodes, each question a trip through a lock the workers share. The rows hold only for the
# step that wrote them and the next one: after anything else the nodes themselves are read again.
var _row_step := -2
var _row_pos := PackedVector3Array()
var _row_col := PackedColorArray()
var _row_energy := PackedFloat32Array()   # 32 bits, as the node keeps them
var _row_range := PackedFloat32Array()
var _row_atten := PackedFloat32Array()
var _row_fog := PackedFloat32Array()
var _row_spec := PackedFloat32Array()
var _row_on := PackedByteArray()          # 1: visible, 2: casts a shadow
# Issue 4944: lights (transit ones too) given a new place or range since light_moves_take(). Either makes the renderer pair
# the light with its meshes again, once a frame. A light back on where it stood is no move. Without perf6 none are counted.
var _light_moves := 0
var _row_new := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, LIGHT_SPEC_BASE])   # this light's new energy, range, falloff, fog and specular, at 32 bits
var _rank := PackedFloat64Array()
var _rank_at := PackedVector3Array()
var _pass_rows := {}                      # ship id -> its keel for this update's beams (_pass_row)
var _lights_dark := false            # every pool and transit light was off after the last full update
var idle_light_steps := 0            # checks: steps the update returned at once


func _ev_before(a: Array, b: Array) -> bool:
	return float(a[6]) > float(b[6])


# A full pool lets the farthest and dimmest go first, then the oldest.
func _want_before(a: Array, b: Array) -> bool:
	return float(a[3]) > float(b[3]) if a[3] != b[3] else float(a[2]["t0"]) > float(b[2]["t0"])


func _ev_row(n: int) -> Array:
	if n == _ev_rows.size():
		_ev_rows.append([Vector3.ZERO, 0.0, Color.WHITE, 0.0, false, false, 0.0, LIGHT_SPEC_BASE, null, null, 0])
	return _ev_rows[n]


static func _pad_hints(hints: PackedInt32Array, target: int) -> PackedInt32Array:
	var prev := hints.size()
	if prev < target:
		hints.resize(target)
		for i in range(prev, target):
			hints[i] = -1
	return hints


func _ensure_slot_state(cap: int) -> void:
	if _slot_owner.size() != cap:
		var old_sz := _slot_owner.size()
		_slot_owner.resize(cap)
		_slot_row.resize(cap)
		for s in range(old_sz, cap):
			_slot_owner[s] = null
			_slot_row[s] = null
	if _slot_kept.size() != cap:
		_slot_kept.resize(cap)
	if _slot_win.size() != cap:
		_slot_win.resize(cap)
	if _slot_fog.size() != cap:
		_slot_fog.resize(cap)


func _clear_light_slots() -> void:
	for s in _slot_owner.size():
		_slot_owner[s] = null
	for s in _slot_row.size():
		_slot_row[s] = null
	for i in _ev_rows.size():
		var row: Array = _ev_rows[i]
		row[8] = null
		row[9] = null
		row[10] = 0
	_ev.resize(0)
	_lev_slot.resize(0)
	_lsrc_slot.resize(0)


# Issue 5377 (Order 5A / G4-4): assign winning top-cap events from sorted _ev[0..n-1] onto _lpool[0..cap-1]
# while keeping continuing light identities pinned to their existing slots.
func _assign_light_slots(n: int) -> bool:
	var cap := _lpool.size()
	_ensure_slot_state(cap)
	_slot_kept.fill(0)
	_slot_win.fill(-1)
	_slot_fog.fill(0)
	var limit := mini(n, cap)
	var win_n := 0
	if _win_idx.size() < limit:
		_win_idx.resize(limit)
		_win_fog.resize(limit)
		_win_slot.resize(limit)
	var fog_rank := 0
	for k in limit:
		var ev_k: Array = _ev[k]
		var scatters := false
		if not bool(ev_k[4]):
			scatters = fog_rank < 2
			fog_rank += 1
		var power := float(ev_k[1])
		if power <= 0.03 or is_nan(power):
			continue
		_win_idx[win_n] = k
		_win_fog[win_n] = 1 if scatters else 0
		_win_slot[win_n] = -1
		win_n += 1
	if win_n == 0:
		for s in cap:
			_slot_owner[s] = null
			_slot_row[s] = null
		for i in n:
			var r: Array = _ev_rows[i]
			r[9] = null
		return false
	# Pass 1a: O(1) hint check for winners that already own a slot.
	var unmatched := 0
	for w in win_n:
		var ev_k: Array = _ev[_win_idx[w]]
		var owner: Variant = ev_k[9]
		var sref := int(ev_k[10])
		var hint := -1
		if sref > 0 and sref <= _lev_slot.size():
			hint = _lev_slot[sref - 1]
		elif sref < 0 and -sref <= _lsrc_slot.size():
			hint = _lsrc_slot[-sref - 1]
		if hint >= 0 and hint < cap and _slot_kept[hint] == 0 and owner != null and is_same(_slot_owner[hint], owner):
			_slot_kept[hint] = 1
			_win_slot[w] = hint
		else:
			unmatched += 1
	# Pass 1b: fallback scan over unkept previously-occupied slots only when a hint missed.
	if unmatched > 0:
		var occ_n := 0
		if _unkept_occ.size() < cap:
			_unkept_occ.resize(cap)
		for s in cap:
			if _slot_kept[s] == 0 and _slot_owner[s] != null:
				_unkept_occ[occ_n] = s
				occ_n += 1
		if occ_n > 0:
			for w in win_n:
				if _win_slot[w] >= 0:
					continue
				var ev_w: Array = _ev[_win_idx[w]]
				var owner: Variant = ev_w[9]
				if owner == null:
					continue
				for j in occ_n:
					var s: int = _unkept_occ[j]
					if _slot_kept[s] == 0 and is_same(_slot_owner[s], owner):
						_slot_kept[s] = 1
						_win_slot[w] = s
						unmatched -= 1
						break
	# Pass 2 & Pass 3: collect unkept slots and place newly entering winners in ascending slot order.
	if unmatched > 0:
		var free_n := 0
		if _free_slots.size() < cap:
			_free_slots.resize(cap)
		for s in cap:
			if _slot_kept[s] == 0:
				_free_slots[free_n] = s
				free_n += 1
		var next_free := 0
		for w in win_n:
			if _win_slot[w] >= 0:
				continue
			var s: int = _free_slots[next_free]
			next_free += 1
			_slot_kept[s] = 1
			_win_slot[w] = s
	# Commit slot assignments, update slot hints, and release unkept slots.
	for s in cap:
		if _slot_kept[s] == 0:
			_slot_owner[s] = null
			_slot_row[s] = null
	for w in win_n:
		var s: int = _win_slot[w]
		var k: int = _win_idx[w]
		var ev_k: Array = _ev[k]
		_slot_win[s] = k
		_slot_fog[s] = _win_fog[w]
		_slot_owner[s] = ev_k[9]
		_slot_row[s] = ev_k
		var sref := int(ev_k[10])
		if sref > 0 and sref <= _lev_slot.size():
			_lev_slot[sref - 1] = s
		elif sref < 0 and -sref <= _lsrc_slot.size():
			_lsrc_slot[-sref - 1] = s
	for i in n:
		var r: Array = _ev_rows[i]
		r[9] = null
	return true


func _update_lights() -> void:
	if _lights_dark and _lev.is_empty() and _lsrc.is_empty() and _transit.is_empty():
		idle_light_steps += 1
		_lit_step = -1
		return
	if not _ev_cmp.is_valid():
		_ev_cmp = _ev_before
	var n := 0
	var w := 0
	var cp = camera.global_position if camera != null else Vector3.ZERO
	_fresh_e.clear()
	_fresh_i.resize(0)
	if _lev_slot.size() < _lev.size():
		_lev_slot = _pad_hints(_lev_slot, _lev.size())
	for i in _lev.size():
		var e: Array = _lev[i]
		var t0: float = float(e[1])
		var a: float = now - t0
		if a < 0.0:
			_lev[w] = e
			_lev_slot[w] = _lev_slot[i]
			w += 1
			continue
		var life: float = e[2]
		var shape: int = int(e[5])
		var calm_ramp: bool = reduce_flashing and (shape == 1 or shape == 2)
		if a > (_calm_life(shape, life) if calm_ramp else life):
			continue
		var late_calm: bool = reduce_flashing and t0 < _calm_at
		if shape == 0:
			if reduce_flashing:
				if not late_calm:
					# A light scheduled while normal gets the same soft rise as a light scheduled in calm mode.
					e[3] *= CALM_LIGHT_K
					e[2] *= 1.8
					e[5] = 3
					shape = 3
			elif not bool(e[7]):
				# Baked pictures book when they appear, after some of their lights were queued.
				for f in _refused:
					if absf(f - t0) < FLASH_WINDOW:
						e[3] = minf(float(e[3]), FLASH_LIGHT * 0.9)
						e[2] = maxf(life * 1.8, 0.4)
						e[5] = 3
						shape = 3
						break
		e[7] = true
		while e.size() < 11:
			e.append(false)   # [8] shadow_claimed, [9] blast_shadow opt-in, [10] shadow_decided
		if not bool(e[10]):
			e[10] = true   # issue 3063 (R555): its shadow is decided once, below, when the light first shows
			# Issue 3063 (Artoo on PR 3085): this frame's new blasts claim the free shadow slots biggest first, not in
			# the order they were queued (kept in that order, ties in queue order)
			var score := _blast_score(e)
			var k := _fresh_e.size()
			_fresh_e.append(e)
			_fresh_i.append(n)
			while k > 0 and score > _blast_score(_fresh_e[k - 1]):
				_fresh_e[k] = _fresh_e[k - 1]
				_fresh_i[k] = _fresh_i[k - 1]
				k -= 1
			_fresh_e[k] = e
			_fresh_i[k] = n
		_lev[w] = e
		_lev_slot[w] = _lev_slot[i]
		var lev_ref := w + 1
		w += 1
		var u = a / float(e[2])
		var I = 0.0
		match -1 if calm_ramp else shape:
			-1:
				if late_calm and shape == 1:
					I = _calm_sustain_tail(a, life, _calm_at - t0, _calm_at)
				elif late_calm and shape == 2:
					I = _calm_charge_tail(a, life, _calm_at - t0)
				else:
					I = _calm_curve(shape, a, life)
			0: I = minf(CALM_LIGHT_K, pow(1.0 - u, 2.0)) if late_calm else pow(1.0 - u, 2.0)
			1: I = _sustain_level(u, now)
			2: I = u * u
			3:
				I = _soft_burst_level(u)
				if late_calm:
					I = minf(I, _soft_burst_level((_calm_at - t0) / float(e[2])))
		var row := _ev_row(n)
		row[0] = e[0]
		row[1] = I * float(e[3])
		row[2] = e[4]
		row[3] = float(e[6]) if e.size() > 6 else 0.0
		row[4] = false
		row[5] = bool(e[8])
		var raw_spec := float(e[11]) if e.size() > 11 else LIGHT_SPEC_WEAPON
		row[7] = minf(raw_spec, LIGHT_SPEC_CALM_CAP) if reduce_flashing else raw_spec
		row[8] = null
		row[9] = e
		row[10] = lev_ref
		if e.size() > 13 and not reduce_flashing and int(e[5]) != 3:
			_heat_row(row, e, a)
		n += 1
	_lev.resize(w)
	_lev_slot.resize(w)
	# a winner keeps its shadow for its whole life
	for k in _fresh_e.size():
		var won := _claim_blast_shadow(_fresh_e[k])
		_fresh_e[k][8] = won
		_ev_rows[_fresh_i[k]][5] = won
	_fresh_e.clear()
	w = 0
	if _lsrc_slot.size() < _lsrc.size():
		_lsrc_slot = _pad_hints(_lsrc_slot, _lsrc.size())
	for i in _lsrc.size():
		var s: Dictionary = _lsrc[i]
		if not bool(s["on"]) or not is_instance_valid(s["node"]) or (s["node"] as Node).is_queued_for_deletion():
			continue
		_lsrc[w] = s
		_lsrc_slot[w] = _lsrc_slot[i]
		var src_ref := -(w + 1)
		w += 1
		var nd: Node3D = s["node"]
		# Issue 5140: Node3D.is_visible_in_tree() can return true on a detached node, so guard is_inside_tree() first.
		if not nd.is_inside_tree() or not nd.is_visible_in_tree():
			continue
		var fl = 1.0 - float(s["flick"]) * (0.5 + 0.5 * sin(now * 23.0 + float(s["seed"])) * sin(now * 7.1 + float(s["seed"]) * 2.0))
		if reduce_flashing:
			fl = 1.0 - float(s["flick"]) * 0.3 * (0.5 + 0.5 * sin(now * 2.0 + float(s["seed"])))
		var at: Vector3 = nd.global_transform * (s["off"] as Vector3)
		# Issue 3063: a background cavity or wreck glow fades with the director's thinning (Neon: to nothing at full)
		var row := _ev_row(n)
		row[0] = at
		row[1] = float(s["base"]) * fl * director.light_k(at)
		row[2] = s["col"]
		row[3] = s["reach"]
		row[4] = s["local_only"]
		row[5] = false
		row[7] = float(s.get("spec", LIGHT_SPEC_BASE))
		row[8] = null
		row[9] = s
		row[10] = src_ref
		n += 1
	_lsrc.resize(w)
	_lsrc_slot.resize(w)
	if perf6:
		if probe_setup: flush_setup("setup_other")
		_show_lights(n, cp)
		if probe_setup: flush_setup("setup_lights", true)
		return
	# brightest first, nearer lights count more when the pool is short
	# Issue 3063: the key shot's lights count four times over, and a blast that holds a shadow always keeps its slot
	_ev.resize(n)
	var keyed := not director.idle()
	for i in n:
		var e: Array = _ev_rows[i]
		var at: Vector3 = e[0] if e[8] == null else e[8][0]   # issue 4352: a glare's slide never moves it in the order
		var rank: float = float(e[1]) / (1.0 + at.distance_to(cp) / (200.0 * unit))
		if keyed and director.is_key(at):
			rank *= 4.0
		e[6] = rank + (1e6 if e[5] else 0.0)
		_ev[i] = e
	_ev.sort_custom(_ev_cmp)
	var any_on := _assign_light_slots(n)
	for s in _lpool.size():
		var l: OmniLight3D = _lpool[s]
		var k: int = _slot_win[s]
		if k >= 0:
			var ev_k: Array = _ev[k]
			var pos: Vector3 = ev_k[0]
			if l.position != pos:
				l.position = pos
			var energy := float(ev_k[1]) * LIGHT_K
			if l.light_energy != energy:
				l.light_energy = energy
			var col: Color = ev_k[2]
			if l.light_color != col:
				l.light_color = col
			var reach_v: float = float(ev_k[3])
			var want_range: float = (reach_v if reach_v > 0.0 else LIGHT_REACH) * float(unit)
			if l.omni_range != want_range:
				l.omni_range = want_range
			var want_atten: float = REACH_ATTEN if reach_v > 0.0 and not bool(ev_k[4]) else LIGHT_ATTEN
			if l.omni_attenuation != want_atten:
				l.omni_attenuation = want_atten
			# Issue 1237 (Neon F7.4): only the two strongest event lights scatter into volumetric fog (all 64 did,
			# each one a pass over the fog froxels); the rest light hulls only.
			var want_fog := 1.0 if _slot_fog[s] != 0 else 0.0
			if l.light_volumetric_fog_energy != want_fog:
				l.light_volumetric_fog_energy = want_fog
			var want_spec: float = float(ev_k[7])
			if l.light_specular != want_spec:
				l.light_specular = want_spec
			var want_shadow := bool(ev_k[5])
			if l.shadow_enabled != want_shadow:
				l.shadow_enabled = want_shadow
				_cube_group(l)
			if not l.visible:
				l.visible = true
		else:
			if l.shadow_enabled:
				l.shadow_enabled = false
				_cube_group(l)
			if l.visible:
				l.visible = false
	var transit_on := _update_transit(cp)
	_lights_dark = not any_on and not transit_on
	_lit_step = -1   # a top_combat_lights call from before this update must not answer for after it


# The rest of _update_lights under perf6: the same ranks, order and values, from the kept rows (_row_step).
func _show_lights(n: int, cp: Vector3) -> void:
	if _row_step != step_count and _row_step != step_count - 1:
		_read_rows()
	if _rank_at.size() < n:
		_rank_at.resize(n)
	for i in n:
		var row: Array = _ev_rows[i]
		_rank_at[i] = row[0] if row[8] == null else row[8][0]   # as below: where it was booked, not where its glare slid
	var keys := PackedByteArray() if director.idle() else director.keys_of(_rank_at, n)
	var keyed := not keys.is_empty()
	var reach_k: float = 200.0 * unit
	_rank.resize(n)
	for i in n:
		var e: Array = _ev_rows[i]
		var rank: float = float(e[1]) / (1.0 + _rank_at[i].distance_to(cp) / reach_k)
		if keyed and keys[i] != 0:
			rank *= 4.0
		e[6] = rank + (1e6 if e[5] else 0.0)
		_rank[i] = e[6]
	_ev.resize(n)
	if not _order_by_rank(_ev, _ev_rows, n):
		for i in n:
			_ev[i] = _ev_rows[i]
		_ev.sort_custom(_ev_cmp)
	var any_on := _assign_light_slots(n)
	var unit_f := float(unit)
	for s in _lpool.size():
		var k: int = _slot_win[s]
		if k < 0:
			if _row_on[s] != 0:
				_light_off(s)
			continue
		var ev_k: Array = _ev[k]
		var power := float(ev_k[1])
		var reach_v := float(ev_k[3])
		_row_new[0] = power * LIGHT_K
		_row_new[1] = (reach_v if reach_v > 0.0 else LIGHT_REACH) * unit_f
		_row_new[2] = REACH_ATTEN if reach_v > 0.0 and not bool(ev_k[4]) else LIGHT_ATTEN
		_row_new[3] = 1.0 if _slot_fog[s] != 0 else 0.0   # issue 1237: as below, only the two strongest scatter into the fog
		_row_new[4] = float(ev_k[7])
		_light_on(s, _lpool[s], ev_k[0], ev_k[2])
		var shadow := bool(ev_k[5])
		if shadow != (_row_on[s] > 1):
			var l: OmniLight3D = _lpool[s]
			l.shadow_enabled = shadow
			_cube_group(l)
			_row_on[s] = 3 if shadow else 1
	var transit_on := _show_transit(cp)
	_lights_dark = not any_on and not transit_on
	_lit_step = -1
	_row_step = step_count


# Fills `out` with the first n of `rows`, highest rank first. False when two ranks tie (or one is no number): then only the
# old sort gives the old order. Rows of rank 0 are dark wherever they stand, so their order does not count.
func _order_by_rank(out: Array, rows: Array, n: int) -> bool:
	var sorted := _rank.duplicate()
	sorted.sort()
	var last := INF
	for k in n:
		var rank := sorted[n - 1 - k]
		if not (rank < last or (rank == 0.0 and last == 0.0)) or rank < 0.0:
			return false
		last = rank
		out[k] = rows[_rank.find(rank)]
	return true


func light_moves_take() -> int:
	var moves := _light_moves
	_light_moves = 0
	return moves


func _light_on(k: int, l: OmniLight3D, pos: Vector3, col: Color) -> void:
	if _row_pos[k] != pos or _row_range[k] != _row_new[1]:
		_light_moves += 1
	if _row_pos[k] != pos:
		_row_pos[k] = pos
		l.position = pos
	if _row_energy[k] != _row_new[0]:
		_row_energy[k] = _row_new[0]
		l.light_energy = _row_new[0]
	if _row_col[k] != col:
		_row_col[k] = col
		l.light_color = col
	if _row_range[k] != _row_new[1]:
		_row_range[k] = _row_new[1]
		l.omni_range = _row_new[1]
	if _row_atten[k] != _row_new[2]:
		_row_atten[k] = _row_new[2]
		l.omni_attenuation = _row_new[2]
	if _row_fog[k] != _row_new[3]:
		_row_fog[k] = _row_new[3]
		l.light_volumetric_fog_energy = _row_new[3]
	if _row_spec[k] != _row_new[4]:
		_row_spec[k] = _row_new[4]
		l.light_specular = _row_new[4]
	if (_row_on[k] & 1) == 0:
		_row_on[k] |= 1
		l.visible = true


func _light_off(k: int) -> void:
	var l: OmniLight3D = _lpool[k]
	if _row_on[k] > 1:
		l.shadow_enabled = false
		_cube_group(l)
	_row_on[k] = 0
	l.visible = false
	if k < _slot_owner.size():
		_slot_owner[k] = null
	if k < _slot_row.size():
		_slot_row[k] = null


func _read_rows() -> void:
	var cap := _lpool.size()
	var n := cap + _tpool.size()
	_row_pos.resize(n)
	_row_col.resize(n)
	for row: PackedFloat32Array in [_row_energy, _row_range, _row_atten, _row_fog, _row_spec]:
		row.resize(n)
	_row_on.resize(n)
	_ensure_slot_state(cap)
	for k in n:
		var l: OmniLight3D = _lpool[k] if k < cap else _tpool[k - cap]
		_row_pos[k] = l.position
		_row_col[k] = l.light_color
		_row_energy[k] = l.light_energy
		_row_range[k] = l.omni_range
		_row_atten[k] = l.omni_attenuation
		_row_fog[k] = l.light_volumetric_fog_energy
		_row_spec[k] = l.light_specular
		_row_on[k] = int(l.visible) + (2 if l.shadow_enabled else 0)
		if k < cap and not l.visible:
			_slot_owner[k] = null
			_slot_row[k] = null


# ---------------------------------------------------------------- transit lights (issue 4194, LD-13)

func transit_cap() -> int:
	return 0 if compat else int(TRANSIT_CAP.get(str(quality), 0))


# A glowing round flying `vel` from `from` between t0 and t1 (its contact, or the end of its flight on a miss). The row has
# the shape fx_weapons._track_part reads, so a round that bends onto its target's live contact takes its light along.
func transit_round(from: Vector3, vel: Vector3, t0: float, t1: float, peak: float, col: Color, reach: float, specular := LIGHT_SPEC_TRANSIT) -> Dictionary:
	return _add_transit({"from": from, "vel": vel, "t0": t0, "t1": t1, "peak": peak, "col": col, "reach": reach, "spec": specular})


# A torpedo, rocket or star round (a dstate "proj" record): the light sits on the body's own curved path.
func transit_shot(shot: Dictionary, peak: float, col: Color, reach: float, specular := LIGHT_SPEC_BLAST) -> Dictionary:
	return _add_transit({"shot": shot, "t0": shot["t0"], "t1": minf(float(shot["t1"]), float(shot.get("dead_at", INF))),
		"peak": peak, "col": col, "reach": reach, "spec": specular})


# A live beam (fx_weapons._beam_pose): steady lights where it passes close to hulls other than the one it left and the one
# it strikes, which have their own muzzle and impact lights.
func transit_beam(beam: Dictionary, t: float, life: float, peak: float, col: Color, reach: float, specular := LIGHT_SPEC_BEAM) -> Dictionary:
	return _add_transit({"beam": beam, "t0": t, "t1": t + life, "peak": peak, "col": col, "reach": reach, "spec": specular, "near": [], "scan": t})


func _add_transit(row: Dictionary) -> Dictionary:
	if _tpool.is_empty() or transit_cap() <= 0:
		return {}
	row["lit"] = false
	_transit.append(row)
	return row


func _want_add(n: int, at: Vector3, e: float, row: Dictionary) -> int:
	if n == _want_rows.size():
		_want_rows.append([Vector3.ZERO, 0.0, null, 0.0])
	var w: Array = _want_rows[n]
	w[0] = at
	w[1] = e
	w[2] = row
	return n + 1


# True when a transit light shows after it.
func _update_transit(cp: Vector3) -> bool:
	var cap := mini(transit_cap(), _tpool.size())
	var kept := 0
	var n := 0              # candidates in _want_rows: [pos, energy, row, rank]
	_lit_hulls.clear()      # one beam light a hull, however many beams pass it
	for i in _transit.size():
		var row: Dictionary = _transit[i]
		var shot: Dictionary = row.get("shot", {})
		if now >= float(row["t1"]) or (not shot.is_empty() and (shot.has("down") or not is_instance_valid(shot.get("mesh")))):
			continue
		_transit[kept] = row
		kept += 1
		var age: float = now - float(row["t0"])
		if age < 0.0 or cap <= 0:
			continue
		var e: float = float(row["peak"]) * smoothstep(0.0, 0.15 if reduce_flashing else 0.05, age)
		if reduce_flashing:
			e *= CALM_LIGHT_K   # as every event light under Reduce Flashing
		if row.has("beam"):
			if row["beam"].has("length"):
				_beam_pass_points(row, TRANSIT_BEAM_MAX - _lit_hulls.size(), _lit_hulls)
				for at: Vector3 in _pass_pts:
					n = _want_add(n, at, e, row)
		elif shot.is_empty():
			n = _want_add(n, (row["from"] as Vector3) + (row["vel"] as Vector3) * age, e, row)
		elif shot.has("pos"):
			n = _want_add(n, shot["pos"], e, row)
	_transit.resize(kept)
	if _transit.is_empty() and n == 0 and _tpool_dark():
		return false
	if not _want_cmp.is_valid():
		_want_cmp = _want_before
	_want.resize(n)
	var keyed := not director.idle()
	for k in n:
		var w: Array = _want_rows[k]
		var rank: float = float(w[1]) / (1.0 + (w[0] as Vector3).distance_to(cp) / (200.0 * unit))
		if keyed and director.is_key(w[0]):
			rank *= 4.0
		if bool(w[2]["lit"]):
			rank *= TRANSIT_HOLD
		w[3] = rank
		_want[k] = w
	_want.sort_custom(_want_cmp)
	for row: Dictionary in _transit:
		row["lit"] = false
	_transit_calm = bool(reduce_flashing)
	var any_on := false
	for k in _tpool.size():
		var l: OmniLight3D = _tpool[k]
		var on: bool = k < mini(n, cap) and float(_want[k][1]) > 0.03
		if on:
			var row: Dictionary = _want[k][2]
			row["lit"] = true
			l.position = _want[k][0]
			l.light_energy = float(_want[k][1]) * LIGHT_K
			l.light_color = row["col"]
			l.omni_range = float(row["reach"]) * unit
			var raw_spec := float(row.get("spec", LIGHT_SPEC_TRANSIT))
			var want_spec := minf(raw_spec, LIGHT_SPEC_CALM_CAP) if reduce_flashing else raw_spec
			if l.light_specular != want_spec:
				l.light_specular = want_spec
			any_on = true
		else:
			l.light_energy = 0.0
		if l.visible != on:
			l.visible = on
	for k in n:
		_want_rows[k][2] = null   # keep no finished round's row alive between steps
	return any_on


# _update_transit under perf6, from the kept rows. A light that is off keeps the pose it had, at no power, as before.
func _show_transit(cp: Vector3) -> bool:
	var first := _lpool.size()
	var pool := _tpool.size()
	var cap := mini(transit_cap(), pool)
	var kept := 0
	var n := 0
	_lit_hulls.clear()
	_pass_rows.clear()
	for i in _transit.size():
		var row: Dictionary = _transit[i]
		if now >= float(row["t1"]):
			continue
		var shot: Dictionary = {}
		if row.has("shot"):
			shot = row["shot"]
			if not shot.is_empty() and (shot.has("down") or not is_instance_valid(shot.get("mesh"))):
				continue
		_transit[kept] = row
		kept += 1
		var age: float = now - float(row["t0"])
		if age < 0.0 or cap <= 0:
			continue
		var e: float = float(row["peak"]) * smoothstep(0.0, 0.15 if reduce_flashing else 0.05, age)
		if reduce_flashing:
			e *= CALM_LIGHT_K
		if row.has("beam"):
			var beam: Dictionary = row["beam"]
			if beam.has("length"):
				_beam_pass_rows(row, beam, TRANSIT_BEAM_MAX - _lit_hulls.size())
				for at: Vector3 in _pass_pts:
					n = _want_add(n, at, e, row)
		elif shot.is_empty():
			n = _want_add(n, (row["from"] as Vector3) + (row["vel"] as Vector3) * age, e, row)
		elif shot.has("pos"):
			n = _want_add(n, shot["pos"], e, row)
	_transit.resize(kept)
	if kept == 0 and n == 0:
		var dark := true
		for k in range(first, first + pool):
			if _row_on[k] != 0:
				dark = false
		if dark:
			return false
	if not _want_cmp.is_valid():
		_want_cmp = _want_before
	if _rank_at.size() < n:
		_rank_at.resize(n)
	for i in n:
		_rank_at[i] = _want_rows[i][0]
	var keys := PackedByteArray() if director.idle() else director.keys_of(_rank_at, n)
	var keyed := not keys.is_empty()
	var reach_k: float = 200.0 * unit
	_rank.resize(n)
	for i in n:
		var w: Array = _want_rows[i]
		var rank: float = float(w[1]) / (1.0 + _rank_at[i].distance_to(cp) / reach_k)
		if keyed and keys[i] != 0:
			rank *= 4.0
		if bool(w[2]["lit"]):
			rank *= TRANSIT_HOLD
		w[3] = rank
		_rank[i] = rank
	_want.resize(n)
	if not _order_by_rank(_want, _want_rows, n):
		for i in n:
			_want[i] = _want_rows[i]
		_want.sort_custom(_want_cmp)
	for row: Dictionary in _transit:
		row["lit"] = false
	_transit_calm = bool(reduce_flashing)
	var any_on := false
	var most := mini(n, cap)
	for j in pool:
		var k := first + j
		if j < most and float(_want[j][1]) > 0.03:
			var row: Dictionary = _want[j][2]
			row["lit"] = true
			_row_new[0] = float(_want[j][1]) * LIGHT_K
			_row_new[1] = float(row["reach"]) * unit
			_row_new[2] = _row_atten[k]
			_row_new[3] = _row_fog[k]
			var raw_spec := float(row.get("spec", LIGHT_SPEC_TRANSIT))
			_row_new[4] = minf(raw_spec, LIGHT_SPEC_CALM_CAP) if reduce_flashing else raw_spec
			_light_on(k, _tpool[j], _want[j][0], row["col"])
			any_on = true
		elif _row_on[k] != 0 or _row_energy[k] != 0.0:
			var l: OmniLight3D = _tpool[j]
			_row_energy[k] = 0.0
			_row_on[k] = 0
			l.light_energy = 0.0
			l.visible = false
	for i in n:
		_want_rows[i][2] = null
	_pass_rows.clear()
	return any_on


# A hull's keel for this update: [ship, its two ends, how far its side is from it, its frame, the box a light stays out of].
# Empty for a hull that takes no beam's light.
func _pass_row(id: Variant) -> Array:
	var s: SHIP = ships.get(id)
	var row := []
	if s != null and not (s.dead or s.squadron or s.hull == null) and WEAP._surface_hull_present(s):
		var frame := s.xf()
		var box := s.hull.box
		var mid := box.get_center()
		var half := Vector3(box.size.x * 0.5, 0.0, 0.0)
		row = [s, frame * (mid - half), frame * (mid + half), maxf(box.size.y, box.size.z) * 0.5, frame, box.grow(1.2 * unit)]
	_pass_rows[id] = row
	return row


# _beam_pass_points, asking each hull once an update and the beam once a call.
func _beam_pass_rows(row: Dictionary, beam: Dictionary, room: int) -> void:
	_pass_pts.resize(0)
	if room <= 0:
		return
	var near: Array = row["near"]
	var scan: bool = now >= float(row["scan"])
	if not scan and near.is_empty():
		return
	var from: Vector3 = beam["from"]
	var dir: Vector3 = beam["dir"]
	var length: float = beam["length"]
	var ends: float = TRANSIT_BEAM_END * unit
	var open := length > ends * 2.0
	var a := from + dir * ends
	var b := from + dir * (length - ends)
	var ref: WeakRef = beam.get("shooter")
	var shooter = ref.get_ref() if ref != null else null
	ref = beam.get("target")
	var target = null
	if ref != null and not (beam.has("contact") and bool(beam["contact"].get("miss", false))):
		target = ref.get_ref()
	if scan:
		row["scan"] = now + TRANSIT_SCAN
		_scan_d.resize(0)
		_scan_id.clear()
		if open:
			for id in ships:
				if near.has(id) or _lit_hulls.has(id):
					continue
				var keel: Array = _pass_rows[id] if _pass_rows.has(id) else _pass_row(id)
				if keel.is_empty() or is_same(keel[0], shooter) or is_same(keel[0], target):
					continue
				var pass_at := _keel_pass(a, b, keel)
				if pass_at.is_finite():
					# nearest first, equal gaps by id
					var k := _scan_d.size()
					_scan_d.append(pass_at.w)
					_scan_id.append(id)
					while k > 0 and (pass_at.w < _scan_d[k - 1] or (pass_at.w == _scan_d[k - 1] and str(id) < str(_scan_id[k - 1]))):
						_scan_d[k] = _scan_d[k - 1]
						_scan_id[k] = _scan_id[k - 1]
						k -= 1
					_scan_d[k] = pass_at.w
					_scan_id[k] = id
		near.append_array(_scan_id)
		_scan_id.clear()
	_gone.clear()
	for id in near:
		if _pass_pts.size() >= room:
			break
		if _lit_hulls.has(id):
			continue
		var keel: Array = _pass_rows[id] if _pass_rows.has(id) else _pass_row(id)
		var pass_at := Vector4.INF
		if open and not (keel.is_empty() or is_same(keel[0], shooter) or is_same(keel[0], target)):
			pass_at = _keel_pass(a, b, keel)
		if not pass_at.is_finite():
			_gone.append(id)
			continue
		_lit_hulls[id] = true
		_pass_pts.append(Vector3(pass_at.x, pass_at.y, pass_at.z))
	for id in _gone:
		near.erase(id)
	_gone.clear()


# The end of _beam_pass, for a beam from a to b.
func _keel_pass(a: Vector3, b: Vector3, keel: Array) -> Vector4:
	var pair := Geometry3D.get_closest_points_between_segments(a, b, keel[1], keel[2])
	var p := pair[0]
	var gap := p.distance_to(pair[1]) - float(keel[3])
	if gap > TRANSIT_PASS_REACH * unit:
		return Vector4.INF
	# A beam drawn through a hull lights it from just over the deck: a light inside the shell would light nothing.
	var frame: Transform3D = keel[4]
	var skin: AABB = keel[5]
	var local := frame.affine_inverse() * p
	if skin.has_point(local):
		p = frame * Vector3(local.x, skin.end.y, local.z)
	return Vector4(p.x, p.y, p.z, gap)


func _tpool_dark() -> bool:
	for l: OmniLight3D in _tpool:
		if l.visible:
			return false
	return true


# Where one beam passes close to live hulls, nearest hull first, into _pass_pts. The hulls are looked for ten times a
# second and the points follow beam and hull every frame, so the lights slide along the plating and never hop between ships.
func _beam_pass_points(row: Dictionary, room: int, lit_hulls: Dictionary) -> PackedVector3Array:
	_pass_pts.resize(0)
	if room <= 0:
		return _pass_pts
	var near: Array = row["near"]
	if now >= float(row["scan"]):
		row["scan"] = now + TRANSIT_SCAN
		_scan_d.resize(0)
		_scan_id.clear()
		for id in ships:
			if not near.has(id) and not lit_hulls.has(id):
				var pass_at := _beam_pass(row["beam"], ships[id])
				if pass_at.is_finite():
					# nearest first, equal gaps by id
					var k := _scan_d.size()
					_scan_d.append(pass_at.w)
					_scan_id.append(id)
					while k > 0 and (pass_at.w < _scan_d[k - 1] or (pass_at.w == _scan_d[k - 1] and str(id) < str(_scan_id[k - 1]))):
						_scan_d[k] = _scan_d[k - 1]
						_scan_id[k] = _scan_id[k - 1]
						k -= 1
					_scan_d[k] = pass_at.w
					_scan_id[k] = id
		for id in _scan_id:
			near.append(id)
		_scan_id.clear()
	_gone.clear()
	for id in near:
		if _pass_pts.size() >= room:
			break
		if lit_hulls.has(id):
			continue
		var pass_at: Vector4 = _beam_pass(row["beam"], ships[id]) if ships.has(id) else Vector4.INF
		if not pass_at.is_finite():
			_gone.append(id)
			continue
		lit_hulls[id] = true
		_pass_pts.append(Vector3(pass_at.x, pass_at.y, pass_at.z))
	for id in _gone:
		near.erase(id)
	_gone.clear()
	return _pass_pts


# The point on a beam nearest a hull's keel line, and in w how far the beam is from its side; Vector4.INF when that hull
# takes no light from this beam.
func _beam_pass(beam: Dictionary, s: SHIP) -> Vector4:
	if s.dead or s.squadron or s.hull == null or not WEAP._surface_hull_present(s):
		return Vector4.INF
	var shooter: WeakRef = beam.get("shooter")
	if shooter != null and shooter.get_ref() == s:
		return Vector4.INF
	# Missed beams have no impact flash on the target, so a skimmed hull still gets a pass-by light
	var target: WeakRef = beam.get("target")
	if not bool(beam.get("contact", {}).get("miss", false)) and target != null and target.get_ref() == s:
		return Vector4.INF
	var from: Vector3 = beam["from"]
	var dir: Vector3 = beam["dir"]
	var length: float = beam["length"]
	var ends: float = TRANSIT_BEAM_END * unit
	if length <= ends * 2.0:
		return Vector4.INF
	var a := from + dir * ends
	var b := from + dir * (length - ends)
	var frame: Transform3D = s.xf()
	var box: AABB = s.hull.box
	var mid := box.get_center()
	var half := Vector3(box.size.x * 0.5, 0.0, 0.0)
	var pair := Geometry3D.get_closest_points_between_segments(a, b, frame * (mid - half), frame * (mid + half))
	var gap := pair[0].distance_to(pair[1]) - maxf(box.size.y, box.size.z) * 0.5
	if gap > TRANSIT_PASS_REACH * unit:
		return Vector4.INF
	# A beam drawn through a hull lights it from just over the deck: a light inside the shell would light nothing.
	var p := pair[0]
	var skin := box.grow(1.2 * unit)
	var local := frame.affine_inverse() * p
	if skin.has_point(local):
		p = frame * Vector3(local.x, skin.end.y, local.z)
	return Vector4(p.x, p.y, p.z, gap)


func _end_transit() -> void:
	_transit.clear()
	_transit_calm = false
	_row_step = -2         # the lights change below, out of the rows' sight
	_lights_dark = false   # the next update looks at every pool light again
	for l in _tpool:
		if is_instance_valid(l):
			l.light_energy = 0.0
			l.visible = false
	_lit_n = 0
	_lit_step = -1


func transit_lights() -> int:
	var n := 0
	for l in _tpool:
		if (l as OmniLight3D).visible:
			n += 1
	return n


# Issue 5413 (Wave A Weapon FX F12, Astra #16): fill `out` with the single strongest already-admitted live
# transit lamp (`position`, `color`, `energy`, `range`) for optional spare-slot nebula gas colour. Returns
# false on Low, Compatibility, teardown or idle, and preserves Reduce Flashing scaling without a second cut.
func strongest_transit_light(out: Dictionary, calm := false) -> bool:
	if closed or released or stage_parked or _lights_dark or compat or transit_cap() <= 0 or _tpool.is_empty():
		return false
	var cap := mini(transit_cap(), _tpool.size())
	var floor_e := 0.03 * LIGHT_K
	var best_e := floor_e
	var best_pos := Vector3.ZERO
	var best_col := Color.WHITE
	var best_range := 0.0
	var found := false
	var first := _lpool.size()
	if perf6 and _row_step == step_count and _row_on.size() >= first + cap:
		for j in cap:
			var k := first + j
			if (_row_on[k] & 1) == 0:
				continue
			var e := float(_row_energy[k])
			if e > best_e:
				best_e = e
				best_pos = _row_pos[k]
				best_col = _row_col[k]
				best_range = float(_row_range[k])
				found = true
		if found and is_inside_tree():
			best_pos = global_transform * best_pos
	else:
		for j in cap:
			var l: OmniLight3D = _tpool[j]
			if not is_instance_valid(l) or not l.visible:
				continue
			var e := l.light_energy
			if e > best_e:
				best_e = e
				best_pos = l.global_position if l.is_inside_tree() else l.position
				best_col = l.light_color
				best_range = l.omni_range
				found = true
	if not found:
		return false
	if (bool(reduce_flashing) or calm) and not _transit_calm:
		best_e *= CALM_LIGHT_K
	if best_e <= floor_e:
		return false
	out["position"] = best_pos
	out["color"] = best_col
	out["energy"] = best_e
	out["range"] = best_range
	return true


# The up to `max_count` lights that light `at` most right now, strongest first: hit, muzzle, wound and transit lights
# together, so smoke can be lit by the same lights as the hulls (LD-15). Each is {position, color, energy, range,
# attenuation}, as drawn now; equal lights keep their pool order. Pass the same `out` every time and a call makes no new
# Array: it is refilled, cut to the lights found, and returned. The rows are shared by every call and refilled in place on
# later steps, so read them at once; never write or keep them.
func _ensure_lit() -> void:
	if _lit_step == step_count:
		return
	_lit_step = step_count
	_lit_n = 0
	var cap := _lpool.size() + _tpool.size()
	if _lit_pos.size() < cap:
		_lit_pos.resize(cap)
		_lit_col.resize(cap)
		_lit_energy.resize(cap)
		_lit_range.resize(cap)
		_lit_range_sq.resize(cap)
		_lit_atten.resize(cap)
		_lit_peak.resize(cap)
	if perf6 and _row_step == step_count:
		for k in cap:
			var e: float = _row_energy[k]
			if _row_on[k] & 1 == 0 or e <= 0.0:
				continue
			var c := _row_col[k]
			var r: float = _row_range[k]
			_lit_pos[_lit_n] = _row_pos[k]
			_lit_col[_lit_n] = c
			_lit_energy[_lit_n] = e
			_lit_range[_lit_n] = r
			_lit_range_sq[_lit_n] = r * r
			_lit_atten[_lit_n] = _row_atten[k]
			_lit_peak[_lit_n] = e * maxf(c.r, maxf(c.g, c.b))
			_lit_n += 1
		return
	_gather_lit(_lpool)
	_gather_lit(_tpool)


# Issue 4209 / 4217: packed-array top-N combat light selector with squared-distance and upper-bound
# early-outs before sqrt/pow (preserves exact Godot omni falloff scores and pool tie-break order).
func _pick_combat_lights(at: Vector3, max_count: int) -> int:
	_ensure_lit()
	var room := mini(max_count, _lit_n)
	if room <= 0:
		return 0
	if _lit_scores.size() < room:
		_lit_scores.resize(room)
	if _lit_idx.size() < room:
		_lit_idx.resize(room)
	var lpos := _lit_pos
	var lrsq := _lit_range_sq
	var lreach := _lit_range
	var lpeak := _lit_peak
	var latten := _lit_atten
	var n := 0
	var min_score := 0.0
	for i in _lit_n:
		var d2 := at.distance_squared_to(lpos[i])
		if d2 >= lrsq[i]:
			continue
		var peak := lpeak[i]
		var atten := latten[i]
		if peak <= 0.0 or (n == room and atten >= 0.0 and peak <= min_score):
			continue
		var d := sqrt(d2)
		var ratio := d / lreach[i]
		var r2 := ratio * ratio
		var edge := 1.0 - r2 * r2   # Godot's own omni falloff, level inside one unit
		var upper := peak * edge * edge
		if upper <= 0.0 or (n == room and atten >= 0.0 and upper <= min_score):
			continue
		var score := upper if d <= 1.0 else upper * pow(d, -atten)
		if score <= 0.0 or (n == room and score <= min_score):
			continue
		var k := n if n < room else n - 1   # a full list drops its weakest
		n = mini(n + 1, room)
		while k > 0 and score > _lit_scores[k - 1]:
			_lit_scores[k] = _lit_scores[k - 1]
			_lit_idx[k] = _lit_idx[k - 1]
			k -= 1
		_lit_scores[k] = score
		_lit_idx[k] = i
		if n == room:
			min_score = _lit_scores[room - 1]
	return n


func top_combat_lights(at: Vector3, max_count := 4, out: Array = []) -> Array:
	if closed or max_count <= 0:
		out.clear()
		return out
	var n := _pick_combat_lights(at, max_count)
	if out.size() != n:
		out.resize(n)
	while _lit.size() < _lit_n:
		_lit.append({})
	for k in n:
		var idx := _lit_idx[k]
		var row: Dictionary = _lit[idx]
		row["position"] = _lit_pos[idx]
		row["color"] = _lit_col[idx]
		row["energy"] = _lit_energy[idx]
		row["range"] = _lit_range[idx]
		row["attenuation"] = _lit_atten[idx]
		out[k] = row
	return out


func _gather_lit(pool: Array) -> void:
	for l: OmniLight3D in pool:
		if not l.visible or l.light_energy <= 0.0:
			continue
		var c := l.light_color
		var e := l.light_energy
		var r := l.omni_range
		_lit_pos[_lit_n] = l.position
		_lit_col[_lit_n] = c
		_lit_energy[_lit_n] = e
		_lit_range[_lit_n] = r
		_lit_range_sq[_lit_n] = r * r
		_lit_atten[_lit_n] = l.omni_attenuation
		_lit_peak[_lit_n] = e * maxf(c.r, maxf(c.g, c.b))
		_lit_n += 1


# ---------------------------------------------------------------- lit smoke (issue 4205, LD-15)

# The smoke cards drawn with SH.SMOKE_LIGHT (DEATH_FLIPBOOK and the weapon, impact and pilot shaders made from it,
# fx_combat_vfx SHADER_VOLUMETRIC, layers/core.gd CORE_FLIPBOOK) take the battle's sun from set_sun_light and, once a step
# after the lights, the up to four combat lights nearest each live card (top_combat_lights with one kept buffer). A card
# joins when the picture pool hands it out (picture, or lit_smoke for a card made another way) and leaves when it goes
# back, is freed or the battle ends. No rng is drawn here.
const SMOKE_SUN_DIR := Vector3(0.45, 0.70, 0.55)   # the old fixed sun, until a board sets its own
const SMOKE_SUN_COL := Color(1.0, 0.96, 0.90)
const SMOKE_AMB := Color(0.14, 0.12, 0.20)
const SMOKE_LIGHTS := 4
var smoke_sun_dir := SMOKE_SUN_DIR.normalized()
var smoke_sun_col := SMOKE_SUN_COL
var smoke_amb_col := SMOKE_AMB
var smoke_uploads := 0                     # checks: dynamic light uploads made
var _smoke_rev := 1                        # bumps with every sun or gain change
var _smoke_gain_last := -1.0
var _smoke_batch_n := -1                   # flip_batches seen, so a batch made later still takes the sun
var _smoke_nodes: Array = []               # the live lit cards
var _smoke_mats: Array = []                # each one's material
var _smoke_gens := PackedInt32Array()      # its picture use (pic_gen), -1 for a card outside the pool
var _smoke_revs := PackedInt32Array()      # the sun it last took
var _smoke_held := PackedByteArray()       # 1 while it holds live lights
var _smoke_iids := PackedInt64Array()      # its instance id
var _smoke_vel := PackedVector3Array()     # issue 4209: cached velocity (no per-frame get_shader_parameter)
var _smoke_born := PackedFloat32Array()    # issue 4209: cached born time
var _smoke_cached := PackedByteArray()     # 0 until velocity/born/plasma read on first step
var _smoke_last_lpos := PackedVector4Array()   # last uploaded smoke_lpos (SMOKE_LIGHTS per card)
var _smoke_last_lcol := PackedVector4Array()   # last uploaded smoke_lcol (SMOKE_LIGHTS per card)
var _smoke_ids := {}                       # instance id -> true for every card listed
var _smoke_light_buf: Array = []           # top_combat_lights' kept answer
var _smoke_lpos := PackedVector4Array()
var _smoke_lcol := PackedVector4Array()
var _smoke_shaders := {}                   # Shader -> whether it carries SMOKE_LIGHT
var _smoke_at := {}                        # issue 4308: this step's picks, card position -> Vector2i(its row now, lights found)


# The battle's sun: `dir` toward it (world), its colour and the sector's ambient fill (the dead star's board dims and tints it).
func set_sun_light(dir: Vector3, col: Color, amb: Color = SMOKE_AMB) -> void:
	smoke_sun_dir = dir.normalized() if dir.length_squared() > 1e-8 else SMOKE_SUN_DIR.normalized()
	smoke_sun_col = col
	smoke_amb_col = amb
	_smoke_rev += 1
	_smoke_batches()


# 0 on Low and the Compatibility renderer (they pay nothing for dynamic smoke light), halved under Reduce Flashing.
func smoke_dyn_gain() -> float:
	if compat or str(quality) == "low":
		return 0.0
	return 0.5 if reduce_flashing else 1.0


func is_lit_smoke(m: Material) -> bool:
	var sm := m as ShaderMaterial
	if sm == null or sm.shader == null:
		return false
	var sh: Shader = sm.shader
	if not _smoke_shaders.has(sh):
		_smoke_shaders[sh] = sh.code.contains("uniform vec4 smoke_lpos[4];")
	return bool(_smoke_shaders[sh])


# Issue 4209: pure-emissive non-routed cards (plasma >= 0.999) multiply smoke by 0, so skip dynamic smoke lighting.
static func _smoke_is_emissive_only(m: ShaderMaterial) -> bool:
	if m.has_meta("route"):
		return false
	var pl: Variant = m.get_shader_parameter(&"plasma")
	return (pl is float or pl is int) and float(pl) >= 0.999


func _smoke_remove_at(at: int) -> void:
	var last := _smoke_nodes.size() - 1
	if at < 0 or at > last:
		return
	_smoke_ids.erase(_smoke_iids[at])
	if at != last:
		_smoke_nodes[at] = _smoke_nodes[last]
		_smoke_mats[at] = _smoke_mats[last]
		_smoke_gens[at] = _smoke_gens[last]
		_smoke_revs[at] = _smoke_revs[last]
		_smoke_held[at] = _smoke_held[last]
		_smoke_iids[at] = _smoke_iids[last]
		_smoke_vel[at] = _smoke_vel[last]
		_smoke_born[at] = _smoke_born[last]
		_smoke_cached[at] = _smoke_cached[last]
		var dst_base := at * SMOKE_LIGHTS
		var src_base := last * SMOKE_LIGHTS
		for k in SMOKE_LIGHTS:
			_smoke_last_lpos[dst_base + k] = _smoke_last_lpos[src_base + k]
			_smoke_last_lcol[dst_base + k] = _smoke_last_lcol[src_base + k]
	_smoke_nodes.resize(last)
	_smoke_mats.resize(last)
	_smoke_gens.resize(last)
	_smoke_revs.resize(last)
	_smoke_held.resize(last)
	_smoke_iids.resize(last)
	_smoke_vel.resize(last)
	_smoke_born.resize(last)
	_smoke_cached.resize(last)
	_smoke_last_lpos.resize(last * SMOKE_LIGHTS)
	_smoke_last_lcol.resize(last * SMOKE_LIGHTS)


# A card made outside picture() (an anchored card, a core body) joins here. Safe to call twice and on any card.
func lit_smoke(mi: GeometryInstance3D) -> void:
	if not is_instance_valid(mi) or not is_lit_smoke(mi.material_override):
		return
	var m := mi.material_override as ShaderMaterial
	var iid := mi.get_instance_id()
	if _smoke_is_emissive_only(m):
		_smoke_sun(m)
		m.set_shader_parameter(&"smoke_dyn_gain", 0.0)
		_smoke_clear(m)
		if _smoke_ids.has(iid):
			_smoke_remove_at(_smoke_iids.find(iid))
		return
	var gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else -1
	_smoke_sun(m)
	_smoke_clear(m)
	if _smoke_ids.has(iid):   # taken again before its last use was dropped: the same row, the new use
		var at := _smoke_iids.find(iid)
		_smoke_mats[at] = m
		_smoke_gens[at] = gen
		_smoke_revs[at] = _smoke_rev
		_smoke_held[at] = 0
		_smoke_vel[at] = Vector3.ZERO
		_smoke_born[at] = 0.0
		_smoke_cached[at] = 0
		var base := at * SMOKE_LIGHTS
		for k in SMOKE_LIGHTS:
			_smoke_last_lpos[base + k] = Vector4.ZERO
			_smoke_last_lcol[base + k] = Vector4.ZERO
		return
	_smoke_ids[iid] = true
	_smoke_iids.append(iid)
	_smoke_nodes.append(mi)
	_smoke_mats.append(m)
	_smoke_gens.append(gen)
	_smoke_revs.append(_smoke_rev)
	_smoke_held.append(0)
	_smoke_vel.append(Vector3.ZERO)
	_smoke_born.append(0.0)
	_smoke_cached.append(0)
	for k in SMOKE_LIGHTS:
		_smoke_last_lpos.append(Vector4.ZERO)
		_smoke_last_lcol.append(Vector4.ZERO)


func lit_smoke_count() -> int:
	return _smoke_nodes.size()


func _smoke_sun(m: ShaderMaterial) -> void:
	m.set_shader_parameter(&"smoke_sun_dir", smoke_sun_dir)
	m.set_shader_parameter(&"smoke_sun_col", Vector3(smoke_sun_col.r, smoke_sun_col.g, smoke_sun_col.b))
	m.set_shader_parameter(&"smoke_amb_col", Vector3(smoke_amb_col.r, smoke_amb_col.g, smoke_amb_col.b))
	m.set_shader_parameter(&"smoke_dyn_gain", smoke_dyn_gain())


func _smoke_clear(m: ShaderMaterial) -> void:
	if _smoke_lpos.size() != SMOKE_LIGHTS:
		_smoke_lpos.resize(SMOKE_LIGHTS)
		_smoke_lcol.resize(SMOKE_LIGHTS)
	for k in SMOKE_LIGHTS:
		_smoke_lpos[k] = Vector4.ZERO
		_smoke_lcol[k] = Vector4.ZERO
	m.set_shader_parameter(&"smoke_lpos", _smoke_lpos)
	m.set_shader_parameter(&"smoke_lcol", _smoke_lcol)


# The batched background flipbooks share one material a kind: they take the sun, never per-card lights.
# Issue 4209: force smoke_dyn_gain = 0.0 so batched flipbooks skip the dynamic light loop on GPU.
func _smoke_batches() -> void:
	_smoke_batch_n = flip_batches.size()
	for k in flip_batches:
		var b = flip_batches[k]
		if b != null and b.ok and is_instance_valid(b.node) and is_lit_smoke(b.node.material_override):
			var bm := b.node.material_override as ShaderMaterial
			_smoke_sun(bm)
			bm.set_shader_parameter(&"smoke_dyn_gain", 0.0)


var _smoke_pics: POOLS.Pictures = null   # the picture pool, looked up once a step


func _smoke_live(i: int) -> bool:
	var mi = _smoke_nodes[i]
	if not is_instance_valid(mi):
		return false
	var nd := mi as Node3D
	if not nd.visible or nd.is_queued_for_deletion() or not nd.is_inside_tree():
		return false
	if (mi as GeometryInstance3D).material_override != _smoke_mats[i]:
		return false
	var gen := _smoke_gens[i]
	if gen < 0:
		return true
	# Issue 4308: the picture pool's own table of what is out says the same as the metas below, in one look.
	if perf4 and _smoke_pics != null and _smoke_pics._live_gens.get(_smoke_iids[i], -1) == gen:
		return true
	if not mi.has_meta("pic_gen") or int(mi.get_meta("pic_gen")) != gen:
		return false
	return not mi.has_meta("pic_live") or bool(mi.get_meta("pic_live"))


# Once a step, after the lights: drop cards that ended, give the rest a changed sun, and their nearest lights.
func _update_smoke(gain := smoke_dyn_gain()) -> void:
	if gain != _smoke_gain_last:
		_smoke_gain_last = gain
		_smoke_rev += 1
		_smoke_batches()
	elif flip_batches.size() != _smoke_batch_n:
		_smoke_batches()
	var n := _smoke_nodes.size()
	if n == 0:
		return
	if _smoke_lpos.size() != SMOKE_LIGHTS:
		_smoke_lpos.resize(SMOKE_LIGHTS)
		_smoke_lcol.resize(SMOKE_LIGHTS)
	var dyn := gain > 0.0 and not _lights_dark
	_smoke_pics = dstate.get("pics")
	_smoke_at.clear()
	if dyn:
		_ensure_lit()
	var w := 0
	for i in n:
		if not _smoke_live(i):
			_smoke_ids.erase(_smoke_iids[i])
			continue
		var mi: Node3D = _smoke_nodes[i]
		var m: ShaderMaterial = _smoke_mats[i]
		var held := _smoke_held[i]
		if _smoke_cached[i] == 0:
			if _smoke_is_emissive_only(m):
				m.set_shader_parameter(&"smoke_dyn_gain", 0.0)
				if held != 0:
					_smoke_clear(m)
				_smoke_ids.erase(_smoke_iids[i])
				continue
			var vel_v: Variant = m.get_shader_parameter(&"velocity")
			_smoke_vel[i] = vel_v if vel_v is Vector3 else Vector3.ZERO
			var born_v: Variant = m.get_shader_parameter(&"born")
			_smoke_born[i] = float(born_v) if (born_v is float or born_v is int) else 0.0
			_smoke_cached[i] = 1
		if _smoke_revs[i] != _smoke_rev:
			_smoke_sun(m)
			_smoke_revs[i] = _smoke_rev
		var src_base := i * SMOKE_LIGHTS
		if dyn and (_lit_n > 0 or held != 0 or not perf4):
			var at := mi.global_position
			var vel := _smoke_vel[i]
			if not vel.is_zero_approx():
				at += vel * maxf(now - _smoke_born[i], 0.0)
			# Issue 4308: cards stacked on one point share the first one's pick. Its row already holds what it was given, and
			# rows only ever close up behind this card, so nothing below overwrites it.
			var picked := 0
			var from := -1
			if perf4 and _smoke_at.has(at):
				var shared: Vector2i = _smoke_at[at]
				from = shared.x * SMOKE_LIGHTS
				picked = shared.y
			else:
				picked = _pick_combat_lights(at, SMOKE_LIGHTS)
				if perf4:
					_smoke_at[at] = Vector2i(w, picked)
			if picked > 0 or held != 0:
				var changed := false
				for k in SMOKE_LIGHTS:
					var lp := Vector4.ZERO
					var lc := Vector4.ZERO
					if from >= 0:
						lp = _smoke_last_lpos[from + k]
						lc = _smoke_last_lcol[from + k]
					elif k < picked:
						var idx := _lit_idx[k]
						var p := _lit_pos[idx]
						var c := _lit_col[idx]
						var e := _lit_energy[idx]
						lp = Vector4(p.x, p.y, p.z, _lit_range[idx])
						lc = Vector4(c.r * e, c.g * e, c.b * e, 1.0)
					_smoke_lpos[k] = lp
					_smoke_lcol[k] = lc
					if lp != _smoke_last_lpos[src_base + k] or lc != _smoke_last_lcol[src_base + k]:
						changed = true
				if changed:
					for k in SMOKE_LIGHTS:
						_smoke_last_lpos[src_base + k] = _smoke_lpos[k]
						_smoke_last_lcol[src_base + k] = _smoke_lcol[k]
					m.set_shader_parameter(&"smoke_lpos", _smoke_lpos)
					m.set_shader_parameter(&"smoke_lcol", _smoke_lcol)
					smoke_uploads += 1
				held = 1 if picked > 0 else 0
		elif held != 0:
			_smoke_clear(m)
			for k in SMOKE_LIGHTS:
				_smoke_last_lpos[src_base + k] = Vector4.ZERO
				_smoke_last_lcol[src_base + k] = Vector4.ZERO
			held = 0
		if w != i:
			_smoke_nodes[w] = mi
			_smoke_mats[w] = m
			_smoke_gens[w] = _smoke_gens[i]
			_smoke_revs[w] = _smoke_revs[i]
			_smoke_iids[w] = _smoke_iids[i]
			_smoke_vel[w] = _smoke_vel[i]
			_smoke_born[w] = _smoke_born[i]
			_smoke_cached[w] = _smoke_cached[i]
			var dst_base := w * SMOKE_LIGHTS
			for k in SMOKE_LIGHTS:
				_smoke_last_lpos[dst_base + k] = _smoke_last_lpos[src_base + k]
				_smoke_last_lcol[dst_base + k] = _smoke_last_lcol[src_base + k]
		_smoke_held[w] = held
		w += 1
	if w != n:
		_smoke_nodes.resize(w)
		_smoke_mats.resize(w)
		_smoke_gens.resize(w)
		_smoke_revs.resize(w)
		_smoke_held.resize(w)
		_smoke_iids.resize(w)
		_smoke_vel.resize(w)
		_smoke_born.resize(w)
		_smoke_cached.resize(w)
		_smoke_last_lpos.resize(w * SMOKE_LIGHTS)
		_smoke_last_lcol.resize(w * SMOKE_LIGHTS)


func _clear_smoke() -> void:
	_smoke_nodes.clear()
	_smoke_mats.clear()
	_smoke_gens.resize(0)
	_smoke_revs.resize(0)
	_smoke_held.resize(0)
	_smoke_iids.resize(0)
	_smoke_vel.resize(0)
	_smoke_born.resize(0)
	_smoke_cached.resize(0)
	_smoke_last_lpos.resize(0)
	_smoke_last_lcol.resize(0)
	_smoke_batch_n = -1
	_smoke_ids.clear()
	_smoke_light_buf.clear()
	_smoke_at.clear()
	_smoke_pics = null
	_smoke_shaders.clear()


# Issue 3063 (R555, Ryan Dec 6 2026: "the one or two biggest blasts on screen cast shadows, inside the frame gate"): a
# decaying blast light with its own long reach (a death core, a nova) takes a shadow when it first shows, if it is on
# screen and the director has a slot free for this frame time and under the shared cube-shadow cap; it keeps it for its
# whole life, so no shadow flickers.
func _claim_blast_shadow(e: Array) -> bool:
	if compat or quality == "low":
		return false
	if _blast_score(e) <= 0.0:
		return false
	if camera != null and camera.is_inside_tree() and not camera.is_position_in_frustum(e[0]):
		return false
	var held := 0
	for o in _lev:
		if o.size() > 8 and bool(o[8]) and now - float(o[1]) <= float(o[2]):
			held += 1
	# Neon blocker 2: the shared cube-shadow cap; a board light in fx_director.CUBE_GROUP (the Hollow Sun) goes first
	var room: int = DIRECTOR.CUBE_SHADOW_MAX - DIRECTOR.board_cube_shadows(get_tree() if is_inside_tree() else null, _lpool)
	if held >= mini(director.shadow_slots(), room):
		return false
	director.shadows_cast += 1
	return true


# Issue 3063 (Artoo on PR 3085): the director's per-battle state for a kept stage. The stage reset (issue 3055/3079
# reset_encounter) calls this, so the next battle starts idle with an empty gas batch.
func reset_director() -> void:
	director.reset()
	if gas_batch != null and gas_batch.ok:
		gas_batch.clear()
	for k in flip_batches:
		if flip_batches[k].ok:
			flip_batches[k].clear()


# Issue 3063 + 3055: persistent MultiMesh batches made after setup() (warmup or first use) stay with the kept stage.
func keep_stage_child(n: Node) -> void:
	if is_instance_valid(n):
		_stage_kids[n.get_instance_id()] = true


# A pool light is in the shared cube-shadow group exactly while it casts, so other cube-shadow users count it.
func _cube_group(l: OmniLight3D) -> void:
	if l.shadow_enabled != l.is_in_group(DIRECTOR.CUBE_GROUP):
		if l.shadow_enabled:
			l.add_to_group(DIRECTOR.CUBE_GROUP)
		else:
			l.remove_from_group(DIRECTOR.CUBE_GROUP)


func _blast_score(e: Array) -> float:
	return DIRECTOR.shadow_score(float(e[3]), float(e[6]) if e.size() > 6 else 0.0, int(e[5]), e.size() > 9 and bool(e[9]))


func shadowed_lights() -> int:
	var n := 0
	for l in _lpool:
		if (l as OmniLight3D).visible and (l as OmniLight3D).shadow_enabled:
			n += 1
	return n


func active_lights() -> int:
	var n = 0
	for l in _lpool:
		if (l as OmniLight3D).visible:
			n += 1
	return n + transit_lights()


# ---------------------------------------------------------------- feel: shake and hit pause (API.md 7)

# Issue 4540 (audit burn 5, F01): each shake is its own envelope, worked out from its age on the effect clock, so 60 and
# 144 fps show the same thing. It lasts inside the A5 ranges (API.md 7).
const SHAKE_S := 0.28        # effect seconds a shake lasts
const SHAKE_BIG_S := 0.45    # real seconds, slow beat included, for a cruiser, capital or flagship kill
const SHAKE_REACH := 22.0    # tuned by arithmetic: 0.40 peaks near 5 px and 0.45 near 7 px at radius 170 and 1080p
const SHAKE_TOP := 0.18      # overlapping shakes add up to this much (squared amount) at most, or to the strongest alone


func shake(t: float, amount: float, pos: Vector3) -> void:
	_shakes.append([t, amount, pos, maxf(amount / 2.4, SHAKE_S)])


func set_shove_limit(limit: int) -> void:
	space_shoves.clear()
	shove_limit = limit


func can_shove() -> bool:
	return shove_limit > 0 and not closed and not reduce_motion


func space_shove(a: Vector3, b: Vector3, radius: float) -> void:
	if not can_shove():
		return
	if space_shoves.size() >= shove_limit:
		space_shoves.pop_front()
	space_shoves.append({"a": a, "b": b, "r": radius, "born": now})


# The one heavy beat of a big kill (F03): the zoom punch and the longest shake, on the core flash and the slow beat.
# Issue 4748: a boss or flagship kicks hardest, a cruiser a little less than a capital.
const BIG_KICK := {"cruiser": [0.014, 0.42], "capital": [0.018, 0.45], "flagship": [0.024, 0.55]}   # [punch, shake]
func _big_death_kick(p: Vector3, tier := "capital") -> void:
	space_shove(p, p, 19.0 if tier == "cruiser" else 26.0)
	var row: Array = BIG_KICK[tier if BIG_KICK.has(tier) else "capital"]
	punch(now, row[0], p)
	shake(now, row[1], p)
	_shakes.back()[3] = _eased(_speed, DEATH_SLOW_SPEED, SHAKE_BIG_S) if _death_slow_left > 0.0 else SHAKE_BIG_S


func hit_pause(t: float, frames: int) -> void:
	_pauses.append([t, frames])


func death_slowmo() -> void:
	if now >= _death_hurry_until and _death_slow_left <= 0.0:
		_death_slow_left = DEATH_SLOW_S


# Issue 521 (R193, Ryan's pick "Hold and slow"; R73): the slow-motion beat at the core flash of every cruiser, capital
# and flagship kill (fx_ship.death_big). The battle turns it on (off by default, so the effect checks keep their own
# timing) and leaves it off under reduce motion. A key or a click during it calls skip_death_slowmo.
var kill_slowmo := false
const DEATH_SLOW_S := 0.48    # real seconds at about a third of speed (R73), then the clock eases back
const DEATH_SLOW_SPEED := 0.35
var _core_pts := {}           # ship id -> its core blast's point and the wreck piece it rides (death_core_point)
var _core_at := {}            # ship id -> planned core time, replaced by its actual birth time


# For probes and captures: the estimate before the flash, then its actual FX time. No staged core returns -1.
func death_core_at(id: String) -> float:
	return float(_core_at.get(id, -1.0))


# The seam or core blast of a death in the world now, riding the wreck piece it went off on; INF until it has gone off, or
# where it was when that piece has gone (issue 4183: the capital shockwave opens here).
func death_core_point(id: String) -> Vector3:
	var row: Dictionary = _core_pts.get(id, {})
	if row.is_empty():
		return Vector3.INF
	var piece := (row["piece"] as WeakRef).get_ref() as Node3D if row["piece"] != null else null
	if is_instance_valid(piece) and piece.is_inside_tree():
		row["p"] = piece.to_global(row["local"])
	return row["p"]


func resolve_death_core(s: SHIP, flashed: bool, p := Vector3.INF, piece: Node3D = null) -> void:
	if not s.death_core_pending:
		return
	s.death_core_pending = false
	if ships.get(s.id) != s:
		return
	if flashed:
		_core_at[s.id] = now
		if p.is_finite():
			var rides := is_instance_valid(piece) and piece.is_inside_tree()
			_core_pts[s.id] = {"p": p, "piece": weakref(piece) if rides else null, "local": piece.to_local(p) if rides else p}
		if kill_slowmo and s.slow_core:
			death_slowmo()
		if s.death_big and (p.is_finite() or is_instance_valid(s.root)):
			_big_death_kick(p if p.is_finite() else s.to_world(s.hull.c),   # a Chorus rupture beat names no point
				"flagship" if s.flagship else str(s.death_tier))
	else:
		_core_at.erase(s.id)
		_core_pts.erase(s.id)
	s.slow_core = false


# A key or a click during the beat: back to full speed now, and no new beat from a death already under way.
func skip_death_slowmo() -> void:
	_death_slow_left = 0.0
	_death_hurry_until = maxf(_death_hurry_until, now + 0.1)
	for s in ships.values():
		s.slow_core = false


# Same presentation hurry as the battle. Also suppress a beat scheduled later in this death.
func hurry_death() -> void:
	skip_death_slowmo()
	_death_hurry_until = now + 3.0
	_pause_until = -1.0
	_pause_left = 0.0
	_pauses.clear()
	_speed = 1.0


func shake_offset() -> Vector2:
	return _shake_off


# F3: a short zoom punch for the moments that should land (heavy hits, kills): the view narrows by `amount` (a share of
# the field of view, 0.01 is 1%) in about 0.05 s and eases back over about 0.4 s. Motion, not light: no flash budget,
# halved with reduce flashing, scaled by the shake setting (off with shake off), smaller far from the camera, and never
# more than 6% at once. Applied to camera.fov (fx owns only the punch; it puts the camera's own value back after).
# Issue 4032: none under reduce motion (RULEBOOK 6.2).
# Issue 4748: it waits for `t` on the effect clock, then runs in real time, so a hit-stop never holds back its own punch.
func punch(t: float, amount: float, pos := Vector3.INF) -> void:
	if reduce_motion:
		return
	var a := amount
	if pos != Vector3.INF and camera != null and is_instance_valid(camera):
		a /= 1.0 + pos.distance_to(camera.global_position) / (400.0 * unit)
	_punches.append([t, a, -1.0])


func punch_now() -> float:
	return _kick


# How hard the view shakes now, before the settings. The camera moves in world units, which are worth fewer pixels the
# further it looks, so the move grows with the range to the board it looks at; a blast beyond that range fades instead.
func _shake_now() -> float:
	var eye := Vector3.ZERO
	var view := INF
	if is_instance_valid(camera) and camera.is_inside_tree():
		eye = camera.global_position
		var tilt: float = camera.global_basis.z.y
		if eye.y > 0.0 and tilt > 0.05:
			view = eye.y / tilt
	var sum := 0.0
	var top := 0.0
	var reach := 0.0
	var keep: Array = []
	for s in _shakes:
		var age: float = now - float(s[0])
		if age >= float(s[3]):
			continue
		keep.append(s)
		if age < 0.0:
			continue
		var left := minf(float(s[1]), 1.0) * (1.0 - age / float(s[3]))
		var d := maxf((s[2] as Vector3).distance_to(eye), 0.001)
		sum += left * left
		top = maxf(top, left * left)
		reach += left * left * (1.0 + minf(d, view) / (SHAKE_REACH * unit)) * minf(1.0, view / d)
	_shakes = keep
	return reach * minf(sum, maxf(top, SHAKE_TOP)) / sum if sum > 0.0 and not reduce_motion else 0.0


func _update_feel(real := 0.0) -> void:
	var k := 0.0
	if not _shakes.is_empty():
		k = _shake_now() * shake_scale * (0.5 if reduce_flashing else 1.0)
	if not _pauses.is_empty():
		var keep: Array = []
		for p in _pauses:
			if float(p[0]) <= now:
				var dur = float(p[1]) / 60.0
				_pause_left = maxf(_pause_left, dur)
				_pause_depth = 0.08
			else:
				keep.append(p)
		_pauses = keep
	_update_punch(real)
	var T = now
	var amp = 0.06 * k
	_shake_off = Vector2(amp * (sin(T * 37.0) * 0.6 + sin(T * 61.0 + 1.0) * 0.4), amp * (sin(T * 43.0 + 2.0) * 0.6 + sin(T * 71.0) * 0.4))
	if apply_shake and camera != null and is_instance_valid(camera):
		var off: Vector2 = Vector2(_shake_off.x, _shake_off.y) * unit * 10.0
		# issue 1460: the battle camera rig owns h_offset (screen_shift), so hand it the shake and let it add both; a plain
		# Camera3D (test rigs) still takes the offsets directly
		if "shake_offset" in camera:
			camera.shake_offset = off
		else:
			camera.h_offset = off.x
			camera.v_offset = off.y


func _update_punch(real := 0.0) -> void:
	var k := 0.0
	if not _punches.is_empty():
		var keep: Array = []
		for p in _punches:
			var a: float = float(p[2]) + real if float(p[2]) >= 0.0 else now - float(p[0])
			if a > 0.6:
				continue
			keep.append(p)
			if a < 0.0:
				continue
			p[2] = a
			var env: float = smoothstep(0.0, 0.05, a) * (1.0 - smoothstep(0.05, 0.6, a))
			k += float(p[1]) * env
		_punches = keep
	k = minf(k * shake_scale * (0.5 if reduce_flashing else 1.0), 0.06)
	_kick = k
	if not apply_shake or camera == null or not is_instance_valid(camera):
		return
	if _fov_set >= 0.0 and absf(camera.fov - _fov_set) > 1e-3:
		# someone else set the field of view while a punch was on: theirs is the new base
		_fov_base = camera.fov
		_fov_set = -1.0
	if k > 1e-4:
		if _fov_set < 0.0:
			_fov_base = camera.fov
		_fov_set = clampf(_fov_base * (1.0 - k), 1.0, 179.0)
		camera.fov = _fov_set
	elif _fov_set >= 0.0:
		camera.fov = _fov_base
		_fov_set = -1.0


# R367: the scene dim after an Eclipse core flash (fx_death.gd calls it for the peel death style only, R389). A black
# veil a hair in front of the camera fades in over a quarter of the dip and out over the rest, so the whole frame (sky,
# ships, effects) loses a little light whatever environment the scene uses. A second dip during one is ignored.
func dim_scene(t: float) -> void:
	if reduce_flashing or _dim_t0 >= 0.0:
		return
	if camera == null or not is_instance_valid(camera):
		return
	if _dim_veil == null or not is_instance_valid(_dim_veil):
		_dim_veil = MeshInstance3D.new()
		_dim_veil.name = "fx_scene_dim"
		var q := QuadMesh.new()
		var d: float = maxf(camera.near * 2.0, 0.06)
		var h: float = 2.0 * d * tan(deg_to_rad(camera.fov) * 0.5) * 1.3
		q.size = Vector2(h * 3.0, h)
		_dim_veil.mesh = q
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.no_depth_test = true
		m.render_priority = 127
		m.albedo_color = Color(0, 0, 0, 0)
		_dim_veil.material_override = m
		_dim_veil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		camera.add_child(_dim_veil)
		_dim_veil.position = Vector3(0, 0, -d)
	_dim_veil.visible = true
	_dim_t0 = t


func _update_dim() -> void:
	if _dim_t0 < 0.0:
		return
	if _dim_veil == null or not is_instance_valid(_dim_veil) or reduce_flashing:
		_end_dim()
		return
	var u: float = (now - _dim_t0) / DIM_LIFE
	if u >= 1.0:
		_end_dim()
		return
	if u < 0.0:
		return
	var k: float = u / 0.25 if u < 0.25 else 1.0 - (u - 0.25) / 0.75
	(_dim_veil.material_override as StandardMaterial3D).albedo_color = Color(0, 0, 0, DIM_DEPTH * clampf(k, 0.0, 1.0))


func _end_dim() -> void:
	if _dim_veil != null and is_instance_valid(_dim_veil):
		(_dim_veil.material_override as StandardMaterial3D).albedo_color = Color(0, 0, 0, 0)
		_dim_veil.visible = false
	_dim_t0 = -1.0


# ---------------------------------------------------------------- ships (API.md 2)

func hull_damage_template(source: Material, length: float, organic: bool, power := false) -> ShaderMaterial:
	if source != null and source.has_meta("fx_hull_source"):
		source = source.get_meta("fx_hull_source")
	# The deferred nebula policy can set disable_fog after this material was first seen.
	# Issue 4355: a template holds the living hull's numbers or main's, so VS_VISUAL_PILOT_B off and on never share one.
	# Issue 4404: a hull coated again, opted into the micro-materials or bound to other arrays gets a new one, never its old look.
	var stamp: int = HULL.SURFACE._stamp(source) if HULL.SURFACE.qualifies(source) else 0
	var key := [source, maxf(length * 0.05, 0.001), organic, source is BaseMaterial3D and source.disable_fog, HULL.SURFACE.enabled(), stamp]
	# Move a reused template to the back so parking trims least recently used paint first.
	if _damage_templates.has(key):
		var warmed_template: ShaderMaterial = _damage_templates[key]
		_damage_templates.erase(key)
		_damage_templates[key] = warmed_template
	else:
		_damage_templates[key] = HULL.damage_material(source, Transform3D.IDENTITY, {}, length, organic)
	if not power:
		return _damage_templates[key]
	if _power_templates.has(key):
		var warmed_power: ShaderMaterial = _power_templates[key]
		_power_templates.erase(key)
		_power_templates[key] = warmed_power
	else:
		_power_templates[key] = DEATH.power_material(_damage_templates[key].duplicate(), death_story)
	return _power_templates[key]


func dark_interior(source: Material) -> Material:
	if not _dark_interiors.has(source):
		var dark: Material = source.duplicate()
		if dark is BaseMaterial3D:
			dark.emission_enabled = false
		# Issue 2966 r7: the wreck's v2 interior (HULL.interior_material_v2) reads the lit source through this, so the
		# modelled lamp lenses and core keep their emission map and fixture_floor glow after the power-down.
		if source != null:
			dark.set_meta("fx_lit_source", source)
		_dark_interiors[source] = dark
	return _dark_interiors[source]


# Issue 1077 (prototype): a strained wreck's insides, powered down and sooted (the dark copy, its colour a third as bright
# and fully rough), so torn decks read as burnt metal in the gap, not as flat grey panels. One copy per source material.
# R416 5.3 (issue 1741, Wounds V2 on): instead, the faction's own interior shader settled into its wreck look (sooted iron
# for the metal factions, pale bone and wet tissue for the Chorus, frosted glass for the Glasswrights, cold obsidian for
# Eclipse), the same shader the live breach used, so the inside reads the same from the live hole into the wreck.
func wreck_interior(source: Material, faction := "", L := 1.0, finish := []) -> Material:
	if faction != "" and BREACH.v2_on():
		# Fable review M2: the wreck look settles in over WRECK_SETTLE seconds from the death, not in one step, so the
		# material is kept per death moment (a tenth of a second) as well as per surface, faction and length
		var t0 := snappedf(now, 0.1)
		var key := [source, faction, snappedf(L, 0.01), t0, finish]
		if not _wreck_interiors.has(key):
			var m := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, BREACH.wound_of(faction), L, 1.0)
			# Legacy room geometry has a fresh chart but no trim of its own.
			if not finish.is_empty():
				if finish[0] != null:
					m.set_shader_parameter("base_normal", finish[0])
					m.set_shader_parameter("has_normal", true)
				if finish[1] != null:
					m.set_shader_parameter("base_orm", finish[1])
					m.set_shader_parameter("has_orm", true)
			m.set_shader_parameter("fx_wreck_t0", t0)
			_wreck_interiors[key] = m
		return _wreck_interiors[key]
	if source == null: return source
	if not _wreck_interiors.has(source):
		var dark: Material = (dark_interior(source) as Material).duplicate()
		if dark is BaseMaterial3D:
			var b := dark as BaseMaterial3D
			b.albedo_color = Color(b.albedo_color.r * WRECK_SOOT, b.albedo_color.g * WRECK_SOOT, b.albedo_color.b * WRECK_SOOT, b.albedo_color.a)
			b.roughness = 1.0
			b.metallic_specular = 0.2
		_wreck_interiors[source] = dark
	return _wreck_interiors[source]


static func _piece_build_rank(ship: SHIP, job: Dictionary) -> int:
	var urgent := (ship != null and ship.dead) or bool(job.get("death_priority", false))
	if not urgent:
		return 0
	return 2 if ship != null and (ship.death_big or ship.flagship or ship.death_tier == "capital") else 1


func queue_death_pieces(ship: SHIP, job: Dictionary) -> void:
	var rank := _piece_build_rank(ship, job)
	if rank <= 0:
		_piece_builds.append([ship, job])
		return
	var at := 0
	while at < _piece_builds.size() and _piece_build_rank(_piece_builds[at][0], _piece_builds[at][1]) > rank:
		at += 1
	_piece_builds.insert(at, [ship, job])


func prioritize_death_pieces(ship: SHIP, job: Dictionary) -> void:
	var rank := _piece_build_rank(ship, job)
	for i in _piece_builds.size():
		var entry: Array = _piece_builds[i]
		if entry[0] == ship and is_same(entry[1], job):
			var target := 0
			while target < i and _piece_build_rank(_piece_builds[target][0], _piece_builds[target][1]) > rank:
				target += 1
			if target < i:
				_piece_builds.insert(target, _piece_builds.pop_at(i))
			return
	# A death with base geometry needs an actual queue entry, not just a priority flag.
	var painting: bool = job.has("paint_next") and not job.get("paint_ready", false)
	if job.get("out") != null and job.has("meshes") and (not job.get("built", false) or painting):
		queue_death_pieces(ship, job)


# The split is due: put this ship's pieces first. Off the live clock, and under the load cover, they all finish here. In a
# played battle they get at least LIVE_MESH_BUDGET (or complete immediately when forced at the wall/paint cap) so a
# finished cut is never discarded while uploading.
func finish_death_pieces_now(ship: SHIP, job: Dictionary, force := false) -> void:
	var t0 := Time.get_ticks_usec()
	var deadline := -1 if force or defer_initial_cuts or not paced() else t0 + maxi(work_left(), LIVE_MESH_BUDGET)
	var done := DEATH.build_pieces(self, ship, job, deadline, force)
	work_done(Time.get_ticks_usec() - t0)
	if not done:
		return
	for i in _piece_builds.size():
		var entry: Array = _piece_builds[i]
		if entry[0] == ship and is_same(entry[1], job):
			_piece_builds.remove_at(i)
			break
	count_install("death pieces")


# Issue 4313: solve the next few ships' shield colliders together on the cutter's worker lanes and leave them in the
# encounter's pose cache, where the ordinary build finds them in the same frame. Alone, each took a frame of its own.
const SHIELD_POSES_AT_ONCE := 6

func _solve_shield_poses(fleet: Array, from: int) -> int:
	var last := from
	var jobs: Array[Dictionary] = []
	var keys := {}
	for i in range(from, fleet.size()):
		var job: Dictionary = (fleet[i] as SHIP).shield_pose_job(self)
		if job.is_empty() or keys.has(job["pose_key"]):
			continue
		keys[job["pose_key"]] = true
		jobs.append(job)
		last = i
		if jobs.size() >= SHIELD_POSES_AT_ONCE:
			break
	if jobs.is_empty():
		return last
	_watch_retired()
	DEATH.run_load_batch(SHIP.solve_shield_job.bind(jobs), jobs.size(), "shield colliders")
	for job in jobs:
		if shield_poses.size() >= 32:
			shield_poses.erase(shield_poses.keys()[0])
		shield_poses[job["pose_key"]] = SHIP.shield_pose_row(job)
	return last


func queue_shield_skin(ship: SHIP, key: String, box: AABB, faces: PackedVector3Array, bob: Vector3) -> void:
	# Only the triangle field runs on the worker. Normal generation, uploads
	# and the posed hit collider stay on the main thread under the cover.
	if closed:
		return
	if not _shield_jobs.has(key):
		var result := []
		var task := WorkerThreadPool.add_task(_shield_work(box, faces, result, cut_abort), false, "shield skin")
		_shield_jobs[key] = {"task": task, "result": result, "ships": []}
	_shield_jobs[key]["ships"].append([ship, bob])


# A static lambda: it holds no reference to this fx, so a job retired by release(false) runs the same after the fx is gone.
static func _shield_work(box: AABB, faces: PackedVector3Array, result: Array, abort: DEATH.CutAbort) -> Callable:
	return func() -> void: result.append(SHIP.bake_shield_geometry(box, faces, abort))


func _finish_shield_skins() -> void:
	var deadline := Time.get_ticks_usec() + LOAD_PIECE_BUDGET
	for key in _shield_jobs.keys():
		var job: Dictionary = _shield_jobs[key]
		var task: int = job["task"]
		if not WorkerThreadPool.is_task_completed(task):
			continue
		WorkerThreadPool.wait_for_task_completion(task)
		_shield_jobs.erase(key)
		var arrays := SHIP.finish_shield_geometry(job["result"][0])
		if not arrays.is_empty():
			SHIP.save_shield_skin(key, arrays)
			for entry in job["ships"]:
				entry[0].install_shield_skin(arrays, entry[1], self, key)
				count_install("shield skin")
		if Time.get_ticks_usec() >= deadline:
			return


# Live mesh work shares the tail of the timer budget. An indivisible install may
# run over, so alternate first pick when both queues need frames. Timed hits,
# shield breaks and death cues still run on their due step.
const LIVE_MESH_BUDGET := 1500   # microseconds, soft budget on the main thread
var _damage_ready: Array = []
var _surface_warm: Array[Callable] = []
var _pieces_first := false


func queue_damage_apply(ship: SHIP, task: int) -> void:
	_damage_ready.append([ship, task])


func _apply_one_ready_damage() -> void:
	while not _damage_ready.is_empty():
		var entry: Array = _damage_ready.pop_front()
		var ship: SHIP = entry[0]
		# A capture or a death may already have flushed this worker result.
		if not ship.gone and ship._dmg_task == int(entry[1]):
			ship.flush_damage(self)
			return


func _step_mesh_work(deadline: int) -> void:
	# Uncovered arrivals have no prepare_battle_hulls pass. Only use idle
	# slices, with one shared deadline even when a whole fleet arrives.
	while not _surface_warm.is_empty() and _damage_ready.is_empty() and _piece_builds.is_empty() and Time.get_ticks_usec() < deadline:
		_surface_warm.pop_front().call()
	# The ship may have died after its completed wound was queued. Its death
	# cut needs the new geometry now, even if the live queue is out of budget.
	for i in range(_damage_ready.size() - 1, -1, -1):
		var entry: Array = _damage_ready[i]
		var ship: SHIP = entry[0]
		if ship.dead:
			_damage_ready.remove_at(i)
			if not ship.gone and ship._dmg_task == int(entry[1]):
				ship.flush_damage(self)
				# each one starts a death cut from a fresh copy of the hull: two dying ships take two frames
				if paced() and Time.get_ticks_usec() >= deadline:
					break
	if defer_initial_cuts:
		_apply_one_ready_damage()
		_build_death_pieces()
		return
	if _dying_pieces_first():
		_build_death_pieces(deadline)
		if Time.get_ticks_usec() < deadline:
			_apply_one_ready_damage()
		return
	var both := not _damage_ready.is_empty() and not _piece_builds.is_empty()
	if both and _pieces_first:
		_pieces_first = false
		_build_death_pieces(deadline)
		if Time.get_ticks_usec() < deadline:
			_apply_one_ready_damage()
	else:
		if both:
			_pieces_first = true
		var had_damage := not _damage_ready.is_empty()
		_apply_one_ready_damage()
		if not had_damage or Time.get_ticks_usec() < deadline:
			_build_death_pieces(deadline)


func _dying_pieces_first() -> bool:
	return not _piece_builds.is_empty() and bool(_piece_builds[0][1].get("death_priority", false))


func _build_death_pieces(deadline := -1) -> void:
	if _piece_builds.is_empty():
		return
	# Give the dying ship the first slice, not a larger frame budget.
	var dying := not defer_initial_cuts and _dying_pieces_first()
	if deadline < 0:
		deadline = Time.get_ticks_usec() + (LOAD_PIECE_BUDGET if defer_initial_cuts else LIVE_MESH_BUDGET)
	# issue 1434 (LOAD22 cold s25: 83 pipelines in one 6.9 s draw): each piece's new materials make its pipelines, so under
	# the load cover a frame builds a few pieces (a call past its deadline builds one), not a time budget's worth
	var calls := warmup_batch * 2 if defer_initial_cuts and warmup_batch > 0 else -1
	while not _piece_builds.is_empty():
		var entry: Array = _piece_builds[0]
		if calls == 0:
			return
		# Issue 4205: a living ship's speculative wreck pieces wait while a hull breach rebuilds, so they never starve a
		# live wound (a dying ship's pieces, queued first, never wait)
		if paced() and not defer_initial_cuts and not (entry[0] as SHIP).dead \
				and not bool(entry[1].get("death_priority", false)) and breach_busy():
			spec_piece_holds += 1
			return
		# A repeat cut on the warmed stage can use the cover's time budget. Cold and live cuts keep their old slices.
		var cached_cut: bool = defer_initial_cuts and warmed and bool(entry[1].get("session_cut", false))
		var piece_deadline := deadline
		if calls > 0 and not cached_cut:
			calls -= 1
			piece_deadline = 0
		if not DEATH.build_pieces(self, entry[0], entry[1], piece_deadline):
			if calls > 0 and not cached_cut:
				continue
			return
		_piece_builds.pop_front()
		count_install("death pieces")
		if dying or Time.get_ticks_usec() >= deadline:
			return


# issue 1434 (LOAD15: one 3 to 6 s draw inside prepare_hulls, 83 pipelines): the step under way, read by the load bench
var prep_step := ""
# Issue 3038: prepare_battle_hulls' own clock, wall microseconds and frames per step (shields, pilot cards, surfaces, cuts,
# pieces), read by battle.gd for its [load] line and the load clock
var prep_clock := {}
var _prep_on := ""
var _prep_at := 0


func _prep_to(step: String) -> void:
	var t := Time.get_ticks_usec()
	if _prep_on != "":
		prep_clock[_prep_on] = int(prep_clock.get(_prep_on, 0)) + (t - _prep_at)
	_prep_on = step
	_prep_at = t


func _prep_frame() -> void:
	prep_clock["frames:" + _prep_on] = int(prep_clock.get("frames:" + _prep_on, 0)) + 1


# issue 1519: a left battle stays in the tree, switched off (PROCESS_MODE_DISABLED), while main.gd frees it in slices
# behind the title. Its awaits still wake there, so the load's warm-up stops at its next step instead of building on.
func _parked() -> bool:
	return closed or Parked.is_parked(self)


func prepare_battle_hulls(off_cover := false) -> bool:
	prep_running = true
	if not _cover_dropped:
		_set_warm_phase("cover")
	var ok: bool = await _prepare_battle_hulls(off_cover)
	prep_running = false
	if _cover_warm_done and not closed:
		_cover_over()
	cut_hold = false
	if not ok:
		_late_watch_after_prep = false
	return ok


func _prepare_battle_hulls(off_cover: bool) -> bool:
	if _parked():
		return false
	prep_clock = {}
	_prep_on = ""
	_prep_to("adapters")
	HULL.pause_late_watch()
	_warm_hull_adapters()
	_prefetch_battle_atlases()   # issue 4106: start threaded FX atlas loads in parallel with shield and surface prep
	_prep_to("shields")
	var pending: Array[SHIP] = []
	var deadline := Time.get_ticks_usec() + LOAD_PIECE_BUDGET
	# issue 1434: the shields the load put off (fx_ship.setup with defer_shields), one ship at a time between frames
	var fleet := ships.values()
	var solved_to := -1   # issue 4313: the colliders up to this ship are ready, for the pose it has in this frame
	for at in fleet.size():
		var ship_s: SHIP = fleet[at]
		if ship_s.shield_later:
			var t_s := Time.get_ticks_usec()
			if perf5 and at > solved_to:
				solved_to = _solve_shield_poses(fleet, at)
			prep_step = "shield " + str(ship_s.id)
			ship_s.build_shield_later(self)
			count_install("shield built")
			pend("prep:shield", t_s)
			if Time.get_ticks_usec() >= deadline and at >= solved_to:
				_prep_frame()
				await get_tree().process_frame
				if _parked(): return false   # issues 1434 and 1519: a left battle stops here
				deadline = Time.get_ticks_usec() + LOAD_PIECE_BUDGET
	# Issue 3009 / 4106: the baked pilot maps a kill draws (flash, core, vapour), prefetched via FxAtlasStock and sliced
	# across frames when cold so pilot_cards never stalls the loading cover.
	prep_step = "pilot cards"
	_prep_to("pilot_cards")
	var t_p := Time.get_ticks_usec()
	var pilot_key := PILOT.card_stock_key(self)
	if pilot_key != _pilot_stock_key or _pilot_stock.is_empty():
		if warmup_batch > 0:
			var built: Array[Resource] = []
			for task in PILOT.prepare_card_tasks(self):
				var card := PILOT.prepare_card_task(self, task)
				if card != null:
					built.append(card)
				if Time.get_ticks_usec() >= deadline:
					_prep_frame()
					await get_tree().process_frame
					if _parked(): return false   # issues 1434 and 1519: a left battle stops here
					deadline = Time.get_ticks_usec() + LOAD_PIECE_BUDGET
			_pilot_stock = built
		else:
			_pilot_stock = PILOT.prepare_cards(self)
		_pilot_stock_key = pilot_key
	dstate["pilot_cards"] = _pilot_stock
	pend("prep:pilot_cards", t_p)
	if Time.get_ticks_usec() >= deadline:
		_prep_frame()
		await get_tree().process_frame
		if _parked(): return false   # issues 1434 and 1519: a left battle stops here
		deadline = Time.get_ticks_usec() + LOAD_PIECE_BUDGET
	_prep_to("surfaces")
	var gather := SHIP.lossless_perf_enabled()
	for value in ships.values():
		var ship: SHIP = value
		prep_step = "surfaces " + str(ship.id)
		_prepare_destruction(ship, true)
		FRAGMENTS.warm_source(ship)
		# issue 4171: the scrap this hull's death throws is read and one painted piece made here, never in the fight
		while not PILOT.warm_scrap(self, ship):
			if Time.get_ticks_usec() >= deadline:
				_prep_frame()
				await get_tree().process_frame
				if _parked():
					return false
				deadline = Time.get_ticks_usec() + LOAD_PIECE_BUDGET
		if ship.weight <= 0:
			continue
		var gather_now := gather and ship._orig.is_empty()
		if gather_now:
			ship._orig = BREACH.gather(ship)
			ship._orig_prepared = true
		# Issue 4217: pre-cache turret and door footprints under the load cover so breach f0 never walks the scene tree.
		ship.turret_feet()
		ship.door_boxes()
		for mesh in ship.meshes:
			if not is_instance_valid(mesh): continue   # issue 4502: before the cast, which reads a freed part in the release build
			var mi := mesh as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				var source := mi.get_active_material(si)
				var original := mi.mesh.surface_get_material(si)
				var inside := ship.hull.authored and HULL.interior_material(original)
				if inside:
					dark_interior(source)
				if not inside:
					var power_mat: ShaderMaterial = hull_damage_template(source, ship.hull.L, ship.faction == "chorus", true)
					# Issue 2966 r8: a painted wreck copies this shader with a back-face depth line; make it now, not at death.
					if DEATH._wreck_depth_copy(ship.faction):
						HULL.wreck_copy_shader(power_mat.shader)
				if not inside or original.resource_name.ends_with("_inside_skin"):
					ship.damage_surface(self, mi, si, source)
		if perf5:
			_warm_cut_arrays(ship)
		if off_cover:
			DEATH.precompute(self, ship, "blast", true, {}, false, true)
		else:
			pending.append(ship)
		# At most one first-hit gather per load slice, even on small ships. Issue 4313: the slice's own budget decides; a
		# frame for every ship drew the whole battle 24 times for gathers of a few milliseconds.
		if (gather_now and not perf5) or Time.get_ticks_usec() >= deadline:
			_prep_frame()
			await get_tree().process_frame
			if _parked():
				return false
			deadline = Time.get_ticks_usec() + LOAD_PIECE_BUDGET
	if off_cover:
		prep_step = "shield skins"
		_prep_to("skins")
		var until := Time.get_ticks_msec() + LOAD_WORKER_LIMIT_MS
		while not _shield_jobs.is_empty():
			if Time.get_ticks_msec() >= until:
				return false
			_finish_shield_skins()
			if _shield_jobs.is_empty():
				break
			_prep_frame()
			await get_tree().process_frame
			if _parked():
				return false
	else:
		for ship in pending:   # off cover, cover_warm_done does this: no cut worker starts under that cover
			_warm_stands(ship)
		if not await _prepare_blocking_cuts(pending):
			return false
	defer_initial_cuts = false
	prep_step = ""
	_prep_to("")
	if _late_watch_after_prep:
		_late_watch_after_prep = false
		HULL.start_late_watch()
	return true


func _prepare_blocking_cuts(pending: Array[SHIP]) -> bool:
	# Limit simultaneous cuts so the hull workers and renderer can make progress
	# together while the loading cover is up.
	var cut_limit := clampi(OS.get_processor_count() / 2, 1, LOAD_CUT_LIMIT)
	var active: Array[SHIP] = []
	var shared_cuts := {}
	var worker_deadline := Time.get_ticks_msec() + LOAD_WORKER_LIMIT_MS
	prep_step = "cuts"
	_prep_to("cuts")
	# Issue 3038: while battle.gd holds the installs (cut_hold, during the effect and wreck warm-ups) a finished cut only
	# frees its worker slot for the next ship; its pieces wait in done_held and install, one cut a frame, once released
	var done_held: Array[SHIP] = []
	var held := false
	while not pending.is_empty() or not active.is_empty() or not done_held.is_empty():
		if held and not cut_hold:
			worker_deadline = Time.get_ticks_msec() + LOAD_WORKER_LIMIT_MS   # the hold's own time is not the workers'
			active.append_array(done_held)
			done_held.clear()
		held = cut_hold
		if Time.get_ticks_msec() >= worker_deadline and not held:
			return false
		while active.size() < cut_limit and not pending.is_empty():
			var ship: SHIP = pending.pop_front()
			DEATH.precompute(self, ship, "blast", true, shared_cuts)
			if not bool(ship.get_meta("cut_job", {}).get("stage_stock_hit", false)):
				active.append(ship)
		for i in range(active.size() - 1, -1, -1):
			if held:
				if _cut_worker_done(active[i]):
					done_held.append(active[i])
					active.remove_at(i)
				continue
			if DEATH.finish_precompute(self, active[i]):
				active.remove_at(i)
				count_install("cut finished")
				# issue 1434 (LOAD22 cold s25: 83 pipelines and 6.9 s in one draw): under the load cover one finished cut
				# installs its pieces per frame, the others wait for the next
				if warmup_batch > 0:
					break
		_finish_shield_skins()
		if stage_hull_stock and warmup_batch > 0 and pending.is_empty() and active.is_empty() and done_held.is_empty():
			break   # All covers cuts are ready. There is no worker or install to give another frame.
		_prep_frame()
		await get_tree().process_frame
		if _parked():
			return false
	shared_cuts.clear()
	prep_step = "shield skins and pieces"
	_prep_to("pieces")
	while not _piece_builds.is_empty() or not _shield_jobs.is_empty():
		if Time.get_ticks_msec() >= worker_deadline:
			return false
		_finish_shield_skins()
		_prep_frame()
		await get_tree().process_frame
		if _parked():
			return false
	return true


# Blocking preparation remains available to tools that inspect completed wrecks.
# In play only the shield workers can overlap the effect warm-up.
var cut_hold := false
var prep_running := false
var _late_watch_after_prep := false


func _cut_worker_done(s: SHIP) -> bool:
	if not s.has_meta("cut_task"):
		return true
	var tid := int(s.get_meta("cut_task"))
	return not _death_cut_tasks.has(tid) or WorkerThreadPool.is_task_completed(tid)


# A cut belongs to this session until joined, even after it loses its ship or its result is discarded.
var _death_cut_tasks := {}
# Issue 1289: each fitted shield pose this battle built (fx_ship._posed_skin), shared by later ships of the same hull.
var shield_poses := {}
var shield_keys := {}   # issue 1289: each fitted shield skin's cache key by mesh set (fx_ship._shield_skin)


func submit_death_cut(work: Callable) -> int:
	_watch_retired()
	var ship := next_cut_for
	next_cut_for = null
	if ship == null:
		var stop := cut_abort.stop_check() if not is_same(cut_abort, null) else Callable()   # issue 5021: held by the task
		var plain := WorkerThreadPool.add_task(UPLOAD_GATE.run_cpu.bind(work, false, stop))
		_death_cut_tasks[plain] = true
		return plain
	var urgent: bool = ship.dead or ship.has_meta("lethal_precut")
	var turn := CutTurn.new(work, urgent, cut_abort)
	var tid := WorkerThreadPool.add_task(CutTurn.run.bind(turn))
	_death_cut_tasks[tid] = true
	_cut_turns[tid] = turn
	return hurry_death_cut(tid) if urgent else tid


# Issue 4326: the ship the next cut is for, set by fx_death.gd's precompute for a cut no other ship shares.
var next_cut_for: SHIP = null
var _cut_turns := {}         # task id -> its CutTurn, until the task is joined or the cut moves
var _fast_turns := {}        # executing/promoted task id -> CutTurn retained for cancellation until join
var rushed_cuts := 0         # checks: how many moved to a helper lane


# One cut that waits for a low-priority lane. Whoever claims it first makes it: that lane, or a helper lane the main thread
# found free sooner. A task that comes too late does nothing.
# Issue 4335: the queued task holds its turn (run is static, the turn is bound). A Callable of the turn's own method keeps no
# reference, so a turn given up in the line was freed under its task. Only debug builds look for that: an exported game
# read a null object on the worker and crashed.
class CutTurn extends RefCounted:
	var since := Time.get_ticks_msec()
	var _work: Callable
	var _lock := Mutex.new()
	var _taken := false
	var _urgent := false
	var _cancelled := false
	var _abort: DEATH.CutAbort = null

	func _init(work: Callable, urgent := false, abort: DEATH.CutAbort = null) -> void:
		_work = work; _urgent = urgent; _abort = abort

	func set_urgent() -> void: _lock.lock(); _urgent = true; _lock.unlock()
	func is_urgent() -> bool: _lock.lock(); var u := _urgent; _lock.unlock(); return u
	func cancel() -> void: _lock.lock(); _taken = true; _cancelled = true; _lock.unlock()
	func is_cancelled() -> bool: _lock.lock(); var c := _cancelled; _lock.unlock(); return c
	func wake_wait() -> bool: return is_cancelled() or (not is_same(_abort, null) and _abort.cancelled())
	func _run_body() -> void:
		if not is_cancelled(): _work.call()

	func claim() -> bool:
		_lock.lock()
		var mine := not _taken
		_taken = true
		_lock.unlock()
		return mine

	func waits() -> bool:
		_lock.lock()
		var free := not _taken
		_lock.unlock()
		return free

	static func run(turn: CutTurn) -> void:
		if turn.claim(): UPLOAD_GATE.run_cpu(turn._run_body, false, turn.wake_wait, turn.is_urgent)

	static func run_fast(turn: CutTurn) -> void:
		if not turn.is_cancelled(): UPLOAD_GATE.run_cpu(turn._run_body, true, turn.wake_wait)


const TURN_MS := 50   # a cut not begun by then waits for more than its thread to wake: other work of the pool has the lanes

# Issue 4326: a dying ship's cut that still waits for a low-priority lane goes to a helper lane, when the shared budget has
# one. Returns the task that makes the cut from here on. Asked again each frame until the cut has started
# (fx_death.gd finish_precompute), so a lane that frees up a moment after the kill still counts. A cut with a free lane
# ahead of it stays where it is.
func hurry_death_cut(tid: int) -> int:
	var turn: CutTurn = _cut_turns.get(tid)
	if turn == null:
		return tid
	turn.set_urgent()
	if not turn.waits():
		_cut_turns.erase(tid)
		_fast_turns[tid] = turn
		return tid
	if _low_lanes_busy() <= DEATH.low_lanes() and Time.get_ticks_msec() - turn.since < TURN_MS:
		return tid
	if not DEATH.take_cut_lane():
		return tid
	_cut_turns.erase(tid)
	if not turn.claim():
		_fast_turns[tid] = turn
		DEATH.free_cut_lane()
		return tid
	_death_cut_tasks[tid] = false
	var fast := WorkerThreadPool.add_task(DEATH.run_on_cut_lane.bind(CutTurn.run_fast.bind(turn)), true, "dying cut")
	_death_cut_tasks[fast] = false
	_fast_turns[fast] = turn
	rushed_cuts += 1
	collect_death_cut(tid)   # the empty turn it leaves in the line
	return fast


func _cuts_running() -> int:
	var n := 0
	for tid: int in _death_cut_tasks:
		if not WorkerThreadPool.is_task_completed(tid):
			n += 1
	return n


func _low_lanes_busy() -> int:
	var n := _cuts_running()
	# Only count active breach rebuilds when fx_ship._breach_high_priority() routes them onto low-priority lanes
	# (live_fight and low_lanes() >= 2); on <=4-core hosts breaches run high-priority and do not occupy low lanes.
	if not SHIP._breach_high_priority():
		for s: SHIP in ships.values():
			if s._dmg_task >= 0 and not s.gone and not WorkerThreadPool.is_task_completed(s._dmg_task):
				n += 1
	return n


func join_death_cut(tid: int, deadline := -1) -> bool:
	if not _death_cut_tasks.has(tid):
		return true
	if deadline < 0:
		deadline = Time.get_ticks_msec() + WORKER_DRAIN_MS
	if worker_ready_before(tid, deadline) and WorkerThreadPool.wait_for_task_completion(tid) == OK:
		_death_cut_tasks.erase(tid)
		_cut_turns.erase(tid)
		_fast_turns.erase(tid)
		return true
	return false


func finish_death_cut(tid: int) -> bool:
	# A ship that shares the cut may already have joined it.
	return join_death_cut(tid, 0)


func collect_death_cut(tid: int) -> void:
	if not _death_cut_tasks.has(tid):
		return
	if not join_death_cut(tid, 0):
		later(now + 0.25, collect_death_cut.bind(tid))


# Issue 4326: a cut its ship gave up. One that no thread has begun is not made at all: its turn comes, and it does nothing.
func drop_death_cut(tid: int) -> void:
	var turn: CutTurn = _cut_turns.get(tid, _fast_turns.get(tid))
	if turn != null:
		turn.cancel()
		_cut_turns.erase(tid)
		_fast_turns.erase(tid)
	collect_death_cut(tid)


func discard_ship_cut(s: SHIP) -> void:
	DEATH.drop_cut_meshes(self, s)
	# Issue 4382: its unfinished uploads go too. An urgent one passes a live hull's breach rebuild, so one left behind
	# would hold that up for a wreck nobody will see. A finished cut may still be a fallback waiting for its paint.
	for i in range(_piece_builds.size() - 1, -1, -1):
		if _piece_builds[i][0] == s and not bool(_piece_builds[i][1].get("built", false)):
			_piece_builds.remove_at(i)
	if s.has_meta("cut_task"):
		var tid := int(s.get_meta("cut_task"))
		s.remove_meta("cut_task")
		drop_death_cut(tid)
	s.remove_meta("cut_work")
	s.remove_meta("cut_job")
	s.remove_meta("cut_prev")
	if s.has_meta("cut_stale_fallback"):
		s.remove_meta("cut_stale_fallback")


func add_ship(id: String, root: Node3D, info := {}) -> void:
	if ships.has(id):
		remove_ship(id)
	var s = SHIP.new()
	s.setup(self, id, root, info)
	if root.has_method("set_thrust_spark_sink"):
		root.set_thrust_spark_sink(_thrust_spark)
	s.set_meta("cut_class", String(info.get("cls", "")))
	# Issue 3990 (Arm B): the guns this ship carries, [faction, kind, id] each (the battle view's unit on a ShipView, else
	# info), so a kept stage sees a weapon-only refit of a hull it already knows (fx_stage_warm.gd loadout)
	s.set_meta("warm_weapons", STAGE_WARM.loadout_of(root.get("u") if root is SHIP_VIEW else info, str(s.faction)))
	# Issue 462 (deaths_and_hits.md): a cruiser parts into two halves, a capital into three pieces.
	s.set_meta("death_cut_count", 2 if s.death_tier == "capital" else 1)
	ships[id] = s
	var t_col := Time.get_ticks_usec()
	DEATH.add_collider(self, s)
	if s.hull_pivot != null and s.has_meta("collider"):
		(s.get_meta("collider") as Node3D).reparent(s.hull_pivot)
		# issue 2471: the drawn hull turns and slides at rest (render/rest_pose.gd); its collider takes the same change
		if root.has_method("follow_rest"):
			root.follow_rest(s.get_meta("collider"))
	pend("add:collider", t_col)
	if defer_initial_cuts:
		return
	_prepare_destruction(s, false)
	# Issue 2087: a scripted look bench row knows which ship will die. Battles still prepare every arrival.
	if bool(info.get("cut_on_arrival", true)):
		# Issue 1232: stagger only the cuts still waiting to start, so a late arrival is ready sooner.
		var n := _arrival_cuts
		_arrival_cuts += 1
		later(now + 0.1 + 0.25 * n, func l_cut_first() -> void:
			_arrival_cuts = maxi(_arrival_cuts - 1, 0)
			_first_cut(id, s))
	# Issue 3990 (Artoo on PR 3993): one owner per hull. A ship added once this battle's cover warm-up is over (a
	# reinforcement) is warm_arrival's; the roster added before it is the cover's (warmup, warmup_delta, or nothing on a
	# known roster), even on a kept stage where warmed is already true from the last battle.
	if warmed and _cover_warm_done:
		arrival_warms += 1
		if DisplayServer.get_name() != "headless":
			warm_arrival.call_deferred(s)


func _first_cut(id: String, s: SHIP) -> void:
	if ships.get(id) != s or s.dead or s.gone:
		return
	if hold_speculative_cut():
		later(now + SPEC_CUT_RETRY, _first_cut.bind(id, s))
		return
	var t_c := Time.get_ticks_usec()
	DEATH.precompute(self, s)
	if s.has_meta("cut_task"):
		note_speculative_cut(int(s.get_meta("cut_task")))
	pend("cut_first", t_c)


# Keep imported resources resident for this stage. The task owns its private
# list and touches no scene or FX state. The normal cut reaper also owns
# these task IDs, including when an encounter ends during a load.
static func _load_destruction_stock(paths: Array[String], stock: Array, abort: DEATH.CutAbort) -> void:
	for path in paths:
		if abort.cancelled(): return
		if ResourceLoader.exists(path):
			stock.append(load(path))


func _prepare_destruction(ship: SHIP, covered: bool) -> void:
	if passive or closed or ship.squadron or not ship.hull.authored or ship.hull.tri_count < BREACH.PROXY.MIN_TRIS:
		return
	# Dummy mesh and texture storage must stay on main in headless games.
	if DisplayServer.get_name() == "headless": return
	var key := PILOT.death_key(ship)
	var stock: Dictionary = dstate.get_or_add("destruction_stock", {})
	if not stock.has(ship.faction):
		var paths: Array[String] = []
		var asset := DEATH.DEATH_VFX.asset_for_faction(ship.faction)
		for channel in DEATH.DEATH_VFX.spec(asset)["channels"]:
			paths.append(DEATH.DEATH_VFX.tex_path(asset, channel))
		if not key.is_empty():
			for spec in PILOT._scrap_specs(key):
				paths.append(PILOT.DIR + str(spec["path"]))
		if key == PILOT.SUNWARD:
			var sparks: Dictionary = PILOT.event(PILOT.HIT).get("maps", {}).get("sparks", {})
			if sparks.has("kind"):
				for channel in PILOT.CHANNELS.values():
					paths.append(PILOT._path(sparks["kind"], channel))
		if key == PILOT.GLASS: paths.append(DEATH.GLASS_CRACK)
		stock[ship.faction] = []
		var tid := submit_death_cut(_load_destruction_stock.bind(paths, stock[ship.faction], cut_abort))
		collect_death_cut(tid)
	# Retain the shaders and plume maps before the first mouth, without
	# changing the hull's overrides, consuming random numbers or making marks.
	if not dstate.has("destruction_paint"):
		# The first Sunward magazine fires inline in death(). Its first
		# dynamic load of core.gd can itself cost hundreds of milliseconds.
		var core = load("res://fx/layers/core.gd")
		dstate["destruction_paint"] = [core, mat(core.CORE_FLIPBOOK, 1, "#define COMPAT\n" if compat else "", "mat core flipbook"),
			PILOT.card_material(self, {}), PILOT.tell_material(self), mat(SH.HOLE), mat(SH.MARK, 1), DAMAGE_PLUME.material(self),
			HULL.shared_shader(HULL.interior_code(false)),
			# The first rib also pays for binding the wreck shader's uniforms.
			# Prime those without starting any real wreck's settling clock.
			HULL.interior_material_v2(null, Transform3D.IDENTITY, {}, BREACH.wound_of(ship.faction), ship.hull.L, 1.0)]
	if covered: return
	_surface_warm.append(_warm_arrival_scrap.bind(ship))
	for part in ship.meshes:
		if not is_instance_valid(part) or not part is MeshInstance3D: continue
		var mi: MeshInstance3D = part
		if not mi.mesh is ArrayMesh: continue
		for si in mi.mesh.get_surface_count():
			_surface_warm.append(_warm_damage_surface.bind(ship, mi, si))
	_surface_warm.append(_warm_stands.bind(ship))


# Issue 4952: a cut read from the disk or the session's store never builds the hull's stand-ins, so the first hit did. One
# worker task a hull makes them here, for every surface a wound can touch and at every pose its ships read it in (a wound
# takes only its own, to the bit). It paces itself as a speculative cut does.
func _warm_stands(ship: SHIP) -> void:
	if ships.get(ship.id) != ship or passive or closed or ship.gone or ship.dead or ship.squadron \
			or ship.hull.tri_count < BREACH.PROXY.MIN_TRIS or not BREACH.PROXY.enabled():
		return
	if ship._orig.is_empty() and SHIP.lossless_perf_enabled():
		ship._orig = BREACH.gather(ship)   # an arrival keeps its surfaces from here, as the load prep does, and so their pose
		ship._orig_prepared = true
	var hull := {}
	for sd: Dictionary in ship._orig:
		hull[sd["mesh"]] = true
	var seen: Dictionary = dstate.get_or_add("stand_warm", {})
	var fresh := {}
	for mate: SHIP in ships.values():
		for sd: Dictionary in (mate._orig if not mate.dead and mate.damage_revision == 0 else []):
			var key := [(sd["mesh"] as ArrayMesh).get_instance_id(), sd["si"], sd["xf"]]
			if hull.has(sd["mesh"]) and not bool(sd["interior"]) and not seen.has(key):
				fresh[key] = sd
	if fresh.is_empty(): return
	if hold_speculative_cut():
		later(now + SPEC_CUT_RETRY, _warm_stands.bind(ship))
		return
	for key: Array in fresh:
		seen[key] = true
	var tid := submit_death_cut(_build_stands.bind(fresh.values(), cut_abort))
	note_speculative_cut(tid)
	collect_death_cut(tid)


static func _build_stands(surfs: Array, abort: DEATH.CutAbort) -> void:
	for sd: Dictionary in surfs:
		if abort.cancelled(): return
		BREACH.warm_surface(sd)


# One scrap mesh a slice. A ship that came without a load cover gets its first death's scrap ready while the fight is quiet.
func _warm_arrival_scrap(ship: SHIP) -> void:
	if ships.get(ship.id) == ship and not ship.dead and not ship.gone and not PILOT.warm_scrap(self, ship):
		_surface_warm.append(_warm_arrival_scrap.bind(ship))


func _warm_damage_surface(ship: SHIP, part, si: int) -> void:
	if ships.get(ship.id) != ship or ship.dead or ship.gone or not ship._orig.is_empty(): return
	if not is_instance_valid(part): return
	var mi := part as MeshInstance3D
	if not mi.mesh is ArrayMesh or si >= mi.mesh.get_surface_count(): return
	ship.arrays_of(mi.mesh, si, true)
	BREACH.PROXY.surface_lods(mi.mesh, si)   # issue 4952: a surface a slice, for _warm_stands gathers them all
	var source := mi.get_active_material(si)
	var original := mi.mesh.surface_get_material(si)
	var inside := HULL.interior_material(original)
	if inside:
		dark_interior(source)
	if inside and not original.resource_name.ends_with("_inside_skin"):
		if BREACH.v2_on():
			BREACH._interior_v2(ship, mi, si, original, Transform3D.IDENTITY, {}, BREACH.wound_of(ship.faction))
		return
	if not inside:
		hull_damage_template(source, ship.hull.L, ship.faction == "chorus", true)
	hull_damage_template(source, 1.0, ship.faction == "chorus")
	var surface := ship.damage_surface(self, mi, si, source)
	if BREACH.v2_on(): HULL.set_v2(surface, BREACH.wound_of(ship.faction))


# Issue 1232: a ship that arrives after the battle's warm-up (a reinforcement) draws its hull once with the death
# overlays and its cuttable surface, so its first death never builds them in the kill frame. A hull already warmed this
# battle costs nothing. Drawn a thousandth of its size in front of the camera for two frames: never seen.
# Issue 4174: it also looked at nothing but the meshes, and did all of it in one frame. See warm_arrival.
var warmed := false
var _warm_seen := {}
var _arrival_cuts := 0
# Issue 3990 (Artoo on PR 3993): false from reset_encounter until this battle's cover warm-up is over (warmup,
# warmup_delta, or battle.gd at the cover's drop, which covers a skipped warm-up), so a kept stage's opening roster is never
# also handed to warm_arrival. True on a fresh fx: a scene that sets warmed itself (bench/arrival_damage_probe.gd) still
# warms its arrivals.
var _cover_warm_done := true
var arrival_warms := 0   # issue 3990: ships this battle handed to warm_arrival (headless counts them too; checks read it)
# Issue 3990: the hulls, munition kits and factions this fx's warm-ups drew (fx_stage_warm.gd). Kept across
# reset_encounter, so a kept battle stage (issue 3055) warms only a roster's new hulls and factions (warmup_delta).
var stage_warm = STAGE_WARM.new()


# Issue 4174: a ship that joins a fight under way brings more than its hull: its faction's atlases, munition bodies, death
# cards and hit effects may all be new to this battle, or have left the stock since an earlier one. Asking only whether its
# meshes were known missed every one of those on a known hull, and a new one drew everything in a single frame.
# So: what is missing is asked of the stage's ledger (stage_warm), the atlas stock and the draw signatures, each on its
# own; files load on the loader threads; and the rest is a list of small steps run ARRIVAL_BUDGET_US at a time, behind a
# dying hull's pieces and fresh breaches, one ship after another. Nothing here shows, makes a sound or moves fx.rng.
const ARRIVAL_BUDGET_US := 2000     # main-thread time one frame gives it
const ARRIVAL_PATIENCE := 90        # frames it stands back for deaths and breaches before taking its slice anyway
const ARRIVAL_FILE_WAIT_MS := 15000
var _arrival_queue: Array[SHIP] = []
var _arrival_running := false
var _arrival_gen := 0
var arrival_budget_us := ARRIVAL_BUDGET_US         # these two are variables for the check alone
var arrival_file_wait_ms := ARRIVAL_FILE_WAIT_MS
var _arrival_bodies: Array[String] = []   # munition files out on the loader threads
var _arrival_held: Array[Resource] = []   # loaded ones, kept so a later load() finds them in the cache
# Files nobody waits for any more (late, or their battle ended) whose threads still run. step() takes each back once it is
# done: load_threaded_get on an unfinished one holds the main thread until it is.
static var _stray_bodies: Array[String] = []   # not GPU: paths
var _body_status := Callable(ResourceLoader, "load_threaded_get_status")
var _body_take := Callable(ResourceLoader, "load_threaded_get")
# Work done after the cover left, this battle (post_cover_report adds what the stock, the shader bank and the hulls count)
var post_cover := {}
var _cover_dropped := false


func warm_arrival(s: SHIP) -> void:
	if closed or not _cover_warm_done or s == null or s.gone or s.dead or not is_inside_tree():
		return
	ATLAS_STOCK.add_active_factions([str(s.faction)])   # its atlases may not be dropped while it fights
	if not _arrival_queue.has(s):
		_arrival_queue.append(s)
	if _arrival_running:
		return
	_arrival_running = true
	_wake_pools()
	var gen := _arrival_gen
	while gen == _arrival_gen and not _arrival_queue.is_empty():
		var next: SHIP = _arrival_queue.pop_front()
		if not next.gone and not next.dead:
			await _warm_one_arrival(next, gen)
	if gen == _arrival_gen:
		_arrival_running = false


# The battle ended or the next one is being set up: a warm-up still out stops at its next turn.
func _end_arrivals() -> void:
	_arrival_gen += 1
	_arrival_queue.clear()
	_arrival_running = false
	_arrival_held.clear()
	_stray_arrival_bodies()


func _stray_arrival_bodies() -> void:
	for path in _arrival_bodies:
		if not path in _stray_bodies:
			_stray_bodies.append(path)
	_arrival_bodies.clear()


# Takes back the first file in the list whose load is over, never one still loading. False: none was ready.
func _take_ready_body(paths: Array[String]) -> bool:
	for path in paths:
		if int(_body_status.call(path)) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			paths.erase(path)
			_arrival_held.append(_body_take.call(path))
			return true
	return false


func arrivals_pending() -> bool:
	return _arrival_running


func _warm_one_arrival(s: SHIP, gen: int) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var clock := {"gen": gen, "cam": weakref(cam), "t0": 0, "watch": false, "tmp": null}
	_arrival_resume(clock)
	# what this fx has not drawn or loaded for this ship, asked in pieces: a new faction's file list alone is a few ms
	var fac := str(s.faction)
	var guns: Array = s.get_meta("warm_weapons") if s.has_meta("warm_weapons") else []
	var plan: Dictionary = stage_warm.plan({s.id: s}, WEAP.munition_kits(), _pilot_card_sigs(), str(quality))
	if not await _arrival_turn(clock):
		return _arrival_end(clock)
	var paths := _battle_atlas_paths(_roster_scope([fac], guns), false)
	if not await _arrival_turn(clock):
		return _arrival_end(clock)
	var files := ATLAS_STOCK.missing(paths.keys())
	if not await _arrival_turn(clock):
		return _arrival_end(clock)
	if WEAP.lossless_perf3() and not ((plan["factions"] as Array).is_empty() and (plan["loadout"] as Array).is_empty()):
		LW_BOOK.warm_request(self, [fac], guns)   # this fx holds a known faction's weapon atlases itself
		if not await _arrival_turn(clock):
			return _arrival_end(clock)
	var meshes: Array = []   # untyped, and each looked at again below: a part may be freed between two frames
	for m in (s.meshes as Array).duplicate():
		if not await _arrival_turn(clock):   # a hull of hundreds of parts is several frames of looking
			return _arrival_end(clock)
		if not is_instance_valid(m): continue   # a ship part freed under a live ship (1204 bot runs)
		var mi := m as MeshInstance3D
		if mi != null and mi.mesh != null and not _warm_seen.has(_warm_draw_sig(s, mi)):
			meshes.append(mi)
	if STAGE_WARM.nothing_new(plan) and files.is_empty() and meshes.is_empty():
		_count_post("arrivals_known")
		return _arrival_end(clock)
	_count_post("arrivals")
	var tmp := Node3D.new()
	tmp.name = "fx_warm_arrival"
	add_child(tmp)
	clock["tmp"] = tmp
	_place_arrival(clock)
	if compat:   # the Compatibility renderer builds a lit pass per material; the light reaches only these specks
		var light := _warm_light(tmp)
		light.omni_range = 0.05 * unit
		light.shadow_enabled = false
	var files_in: bool = await _arrival_files(clock, paths, files, plan)
	if not _arrival_live(gen):
		return _arrival_end(clock)
	var steps: Array[Callable] = []
	if files_in:   # never read a file the loader threads could not bring in time: its first use decides then
		steps = _arrival_effect_steps(tmp, s, plan, guns)
	for mi in meshes:   # its damage and lights-out paints first, one a step: a source new to the session takes milliseconds
		if not await _arrival_turn(clock):
			return _arrival_end(clock)
		if not is_instance_valid(mi) or mi.mesh == null: continue
		for si in mi.mesh.get_surface_count():
			for power in [false, true]:
				steps.append(_warm_arrival_paint.bind(s, weakref(mi), si, power))
		steps.append(_warm_arrival_mesh.bind(tmp, s, weakref(mi)))
	# a hull the stage has not met brings its own scrap; every other hull's was read, painted and drawn with it
	var scrap: int = PILOT.scrap_steps_left(self, s) if perf5 and not (plan["hulls"] as Array).is_empty() else 0
	for i in scrap:
		steps.append(PILOT.warm_scrap.bind(self, s))
	if scrap > 0:
		steps.append(_warm_scrap_draws.bind(tmp, s))
	for step in steps:
		if not await _arrival_turn(clock):
			return _arrival_end(clock)
		var keep: int = rng.state   # issue 3977: cosmetic draws later in the fight must not depend on a warm-up
		var t0 := Time.get_ticks_usec()
		step.call()
		rng.state = keep
		_count_post("steps")
		var us := Time.get_ticks_usec() - t0
		if us > int(post_cover.get("slowest_step_usec", 0)):
			post_cover["slowest_step_usec"] = us
			post_cover["slowest_step"] = str(step.get_method())
	_arrival_pause(clock)
	for i in 2:
		if not _arrival_live(gen):
			return _arrival_end(clock)
		# a headless run draws no frame, so the signal never comes there
		await (RenderingServer.frame_post_draw if _has_screen else get_tree().process_frame)
	if _arrival_live(gen) and files_in:
		stage_warm.note(plan)
	_arrival_end(clock)


func _arrival_live(gen: int) -> bool:
	return gen == _arrival_gen and not closed and is_inside_tree()


# The main thread's share of this frame starts here, and ends in _arrival_pause: between the two a first-built shader is
# expected, so the late watch is off; outside them it is on as ever.
func _arrival_resume(clock: Dictionary) -> void:
	clock["watch"] = HULL.late_watch
	HULL.pause_late_watch()
	_set_warm_phase("arrival")
	_place_arrival(clock)
	clock["t0"] = Time.get_ticks_usec()


func _arrival_pause(clock: Dictionary) -> void:
	if int(clock["t0"]) == 0:
		return
	var us := Time.get_ticks_usec() - int(clock["t0"])
	pend("warm_arrival", int(clock["t0"]))
	clock["t0"] = 0
	work_done(us)
	_count_post("slices")
	_count_post("usec", us)
	post_cover["max_slice_usec"] = maxi(int(post_cover.get("max_slice_usec", 0)), us)
	_set_warm_phase("battle")
	if bool(clock["watch"]) and not closed and is_inside_tree():
		HULL.start_late_watch()


func _arrival_end(clock: Dictionary) -> void:
	var tmp = clock["tmp"]
	if int(clock["gen"]) == _arrival_gen:
		_arrival_pause(clock)
	else:
		_count_post("aborted")   # the next battle owns the phase and the watch by now
	if is_instance_valid(tmp):
		tmp.queue_free()


# In front of the camera, a thousandth of its size. The camera moves between slices, so it is placed again each time.
func _place_arrival(clock: Dictionary) -> void:
	var tmp = clock["tmp"]
	var cam = (clock["cam"] as WeakRef).get_ref()
	if not is_instance_valid(tmp) or not is_instance_valid(cam) or not cam.is_inside_tree():
		return
	tmp.global_transform = Transform3D((cam as Camera3D).global_basis * Basis.from_scale(Vector3.ONE * 0.001),
		(cam as Camera3D).global_transform * Vector3(0, 0, -30.0 * unit))


# True with time left in this frame's slice; hands the frame back first when it is used up (force: always). False: stop.
func _arrival_turn(clock: Dictionary, force := false) -> bool:
	if not _arrival_live(int(clock["gen"])):
		return false
	if not force and Time.get_ticks_usec() - int(clock["t0"]) < arrival_budget_us:
		return true
	_arrival_pause(clock)
	for waited in ARRIVAL_PATIENCE:
		await get_tree().process_frame
		if not _arrival_live(int(clock["gen"])):
			return false
		if can_process() and work_left() > 0 and not _dying_pieces_first() and not breach_busy():
			break
	_arrival_resume(clock)
	return true


# The atlases and munition files, read on the loader threads and taken in as they finish. False: some did not come in time.
func _arrival_files(clock: Dictionary, paths: Dictionary, files: Array[String], plan: Dictionary) -> bool:
	ATLAS_STOCK.prefetch_bucketed(paths)
	var queue: Array = []
	for p in files:
		queue.append([p, str(paths.get(p, ATLAS_STOCK.COMMON_BUCKET))])
	if ATLAS_STOCK._threaded_allowed():
		for faction in plan["factions"]:
			for look in WEAP.munition_kits().get(faction, []):
				var path := WEAP.munition_path(str(faction), str(look))
				if path in _arrival_bodies or dstate.has(WEAP.munition_key(str(faction), str(look))):
					continue
				if path in _stray_bodies:   # an earlier ship's request, still out: wait for that one
					_stray_bodies.erase(path)
					_arrival_bodies.append(path)
				elif ResourceLoader.exists(path) and ResourceLoader.load_threaded_request(path) == OK:
					_arrival_bodies.append(path)
	var deadline := Time.get_ticks_msec() + arrival_file_wait_ms
	while true:
		_arrival_collect(clock, queue)
		if queue.is_empty() and LW_BOOK._pending.is_empty() and _arrival_bodies.is_empty():
			return true
		if Time.get_ticks_msec() >= deadline:
			_count_post("timeouts")
			_stray_arrival_bodies()
			return false
		if not await _arrival_turn(clock, true):
			return false   # _end_arrivals let its files go
	return false


# One frame's taking in: the atlases, the weapon atlases and the munition files share what is left of the slice. The first
# always gets a turn, so a slow frame still moves on. (A budget of 0 or less means no limit to the collectors.)
func _arrival_collect(clock: Dictionary, queue: Array) -> void:
	ATLAS_STOCK.collect_queue_slice(queue, maxi(_arrival_left(clock), 1))
	var left := _arrival_left(clock)   # read once: a second look could be the 0 that means no limit
	if left > 0 and not LW_BOOK._pending.is_empty():
		LW_BOOK.warm_collect_slice(self, left)
	while _arrival_left(clock) > 0 and _take_ready_body(_arrival_bodies):
		pass


func _arrival_left(clock: Dictionary) -> int:
	return arrival_budget_us - (Time.get_ticks_usec() - int(clock["t0"]))


# What a new faction, gun or death card needs drawn, one small piece each (warmup_delta's list, for a live fight).
func _arrival_effect_steps(tmp: Node3D, s: SHIP, plan: Dictionary, guns: Array) -> Array[Callable]:
	var out: Array[Callable] = []
	for w in plan["loadout"]:
		out.append(_resolve_gun.bind(w))
	var facs: Array = plan["factions"]
	if not facs.is_empty() or not (plan["loadout"] as Array).is_empty():
		var of: Array = [str(s.faction)]
		out.append(func l_arrive_layers() -> void:
			if DEATH.DEATH_VFX.lossless_perf2():
				DEATH.DEATH_VFX.warm_factions(self, of)
			_arrival_stand_ins(tmp, load("res://fx/layers/core.gd").warm_factions(self, of))
			_arrival_stand_ins(tmp, load("res://fx/layers/debris.gd").warm_factions(self, of)))
		if quality != "low":
			var combat_vfx = load("res://fx/fx_combat_vfx.gd")
			out.append(func l_arrive_patch() -> void: combat_vfx.warm_patch(self, tmp, of, guns, true))
			out.append(func l_arrive_batches() -> void: combat_vfx.warm_batches(self, of, guns))
			for aid in combat_vfx.wanted_assets(self, of, guns):
				var asset := str(aid)
				if not combat_vfx.has_asset(asset) or pictures().free_by_key.has("combat_vfx|" + asset):
					continue   # its shader is drawn and its cards are in stock
				out.append(func l_arrive_card() -> void: _arrival_stand_ins(tmp, [combat_vfx.material(self, asset)]))
				out.append(func l_arrive_stock() -> void:
					pictures().prewarm(self, "combat_vfx|" + asset, func() -> ShaderMaterial: return combat_vfx.material(self, asset), _picture_stock()))
		if "chorus" in facs:
			var scorch = FX_LAYERS.mod("scorch")   # off unless asked for (layers/layers.gd): not a production need
			if scorch != null and scorch.has_method("warm_mats"):
				out.append(func l_arrive_scorch() -> void: _arrival_stand_ins(tmp, scorch.warm_mats(self)))
	for faction in facs:
		for look in WEAP.munition_kits().get(faction, []):
			out.append(_arrival_munition.bind(str(faction), str(look)))
		out.append(WEAP.warm_munitions.bind(self, tmp, {faction: true}))
		for look in WEAP.munition_kits().get(faction, []) + (["star"] if faction == "glasswrights" else []):
			out.append(_arrival_round_stock.bind(str(faction), str(look)))
	var new_cards: Array = plan["cards"]
	if not new_cards.is_empty():
		for task in PILOT.prepare_card_tasks(self):
			var sig: String = PILOT.event_sig(str(task[1])) if str(task[0]) == "layer" else PILOT.ramp_sig(str(task[1]))
			if sig in new_cards:
				out.append(_arrival_card.bind(tmp, task))
	return out


func _arrival_munition(faction: String, look: String) -> void:
	var key := WEAP.munition_key(faction, look)
	if not dstate.has(key):
		dstate[key] = WEAP._load_munition(WEAP.munition_path(faction, look), faction)


# One kind of round for the pool (fx_weapons.gd warm_projectile_stock, a kind a step).
func _arrival_round_stock(faction: String, look: String) -> void:
	var key := WEAP.munition_key(faction, look)
	if look == "star" or (dstate.has(key) and not (dstate[key] as Array).is_empty()):
		WEAP._warm_projectile_stock(self, look, faction, 4 if look == "rockets" else 1)


func _arrival_card(tmp: Node3D, task: Array) -> void:
	var card := PILOT.prepare_card_task(self, task)
	if card == null:
		return
	_arrival_stand_ins(tmp, [card])
	(dstate.get_or_add("pilot_cards", []) as Array).append(card)
	(dstate.get_or_add("pilot_warm_resources", []) as Array).append(card)


# A card whose shader is drawn for its pipeline alone: long over, no size, no light, no opacity.
func _arrival_stand_ins(tmp: Node3D, mats: Array) -> void:
	for m in mats:
		var source := m as ShaderMaterial
		if source == null or source.shader == null or not is_instance_valid(tmp):
			continue
		_shaders["warm:" + str(source.shader.code.hash())] = source.shader
		var quiet := source.duplicate() as ShaderMaterial
		for row in [["born", now - 1000.0], ["intensity", 0.0], ["opacity", 0.0], ["extent", 0.0001 * unit], ["min_pixels", 0.0]]:
			quiet.set_shader_parameter(row[0], row[1])
		var mi := MeshInstance3D.new()
		mi.mesh = pictures().quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = quiet
		tmp.add_child(mi)


func _warm_arrival_paint(s: SHIP, ref: WeakRef, si: int, power: bool) -> void:
	var mi = ref.get_ref()
	if s.gone or s.dead or not is_instance_valid(mi) or (mi as MeshInstance3D).mesh == null or si >= (mi as MeshInstance3D).mesh.get_surface_count():
		return
	if power and s.hull.authored and HULL.interior_material((mi as MeshInstance3D).mesh.surface_get_material(si)):
		return   # a room goes dark by its own copy
	hull_damage_template((mi as MeshInstance3D).get_active_material(si), s.hull.L, s.faction == "chorus", power)


func _warm_arrival_mesh(tmp: Node3D, s: SHIP, ref: WeakRef) -> void:
	var mi = ref.get_ref()
	if s.gone or s.dead or not is_instance_valid(mi) or (mi as MeshInstance3D).mesh == null:
		return
	var sig := _warm_draw_sig(s, mi)
	if _warm_seen.has(sig):
		return   # a twin of this mesh came first
	_warm_hull_mesh(tmp, s, mi, tmp.get_child_count(), sig)
	_warm_dissolve_mesh(tmp, s, mi)
	_count_post("meshes")


func _count_post(key: String, n := 1) -> void:
	post_cover[key] = int(post_cover.get(key, 0)) + n


# Who is loading or building shaders now, for the stock's and the bank's miss rows.
func _set_warm_phase(p: String) -> void:
	ATLAS_STOCK.phase = p
	HULL.SKEEP.set_phase(p)


# The load cover is done with this battle (dropped: it is off the screen, battle.gd said so): what is paid from here on is paid in the fight.
func _cover_over(dropped := false) -> void:
	if prep_running and not dropped:
		return   # hull prep still runs under it and calls this when it ends
	_set_warm_phase("battle")
	if _cover_dropped:
		return   # counting since the drop: prep that ended in the open does not start the count again
	_cover_dropped = dropped
	post_cover = {"base": {"blocking": ATLAS_STOCK.blocking(true), "misses": HULL.SKEEP.bank_misses,
		"late": HULL.late_shader_count(), "grain": HULL.grain_readbacks}}


# Issue 4174: everything this battle did on the main thread for a first use after the cover left: the arrivals' slices, and
# what was not planned (atlas fetches that blocked, sources the shader bank did not hold, late shaders, grain read back).
func post_cover_report() -> Dictionary:
	var base: Dictionary = post_cover.get("base", {})
	var before: Dictionary = base.get("blocking", {})
	var stock: Dictionary = ATLAS_STOCK.blocking(true)
	var out := {"arrivals": 0, "arrivals_known": 0, "steps": 0, "slices": 0, "usec": 0, "max_slice_usec": 0, "slowest_step_usec": 0, "meshes": 0, "timeouts": 0, "aborted": 0}
	for key in out:
		out[key] = int(post_cover.get(key, 0))
	for key in ["waits", "loads", "usec"]:
		out["blocking_" + key] = int(stock[key]) - int(before.get(key, 0))
	out["slowest_step"] = str(post_cover.get("slowest_step", ""))
	out["bank_misses"] = HULL.SKEEP.bank_misses - int(base.get("misses", 0))
	out["late_shaders"] = HULL.late_shader_count() - int(base.get("late", 0))
	out["grain_readbacks"] = HULL.grain_readbacks - int(base.get("grain", 0))
	return out


# One log line a battle, when there was any: what its first uses cost after the cover.
func _say_post_cover() -> void:
	if not _cover_dropped:
		return
	_cover_dropped = false
	var report := post_cover_report()
	var said := PackedStringArray()
	for key in report:
		if report[key] is int and report[key] > 0:
			said.append("%s %d" % [key, report[key]])
	if not said.is_empty():
		print("[fx] after the cover: " + ", ".join(said) + (" (%s)" % report["slowest_step"] if report["slowest_step"] != "" else ""))


# The last thing under the cover: a required atlas the sliced collection did not bring in, or the stock let go while other
# factions' files came in, is read here, hidden. Returns how many there were.
func _drain_required(paths: Dictionary) -> int:
	var left := ATLAS_STOCK.missing(paths.keys())
	for p in left:
		ATLAS_STOCK.fetch(p, str(paths.get(p, ATLAS_STOCK.COMMON_BUCKET)))
	return left.size()


# Issue 370: what the attach point service answered for each ship this battle (per point type: authored "hp", surface
# "ray", "centre" for a core worked out from the triangles, "skip" for an effect not drawn). With say, one line per ship.
func attach_report(say := false, only := "") -> Dictionary:
	var out := {}
	for id in ships:
		if only != "" and id != only:
			continue
		var h = (ships[id] as SHIP).hull
		if h == null:
			continue
		out[id] = {"code": h.code, "counts": h.attach_counts.duplicate(true), "skipped": h.skipped()}
		if say and not h.attach_counts.is_empty():
			var parts: Array = []
			for k in h.attach_counts:
				var c: Dictionary = h.attach_counts[k]
				parts.append("%s hp %d ray %d centre %d skip %d" % [k, c.get("hp", 0), c.get("ray", 0), c.get("centre", 0), c.get("skip", 0)])
			print("[attach] battle %s %s: skipped %d; %s" % [id, h.code, h.skipped(), "; ".join(parts)])
	return out


func remove_ship(id: String, wait_for_damage := false) -> void:
	_brace.drop(id)
	if not ships.has(id):
		return
	attach_report(true, id)
	var s: SHIP = ships[id]
	_clear_thrust_spark_sink(s.root)
	var deadline := Time.get_ticks_msec() + WORKER_DRAIN_MS if wait_for_damage else 0
	s.cancel_damage()
	if not s.wait_damage(self, deadline):
		# The reaper holds the inputs and result holder until the worker ends. The old damage poll becomes a no-op.
		_retire([s._dmg_task], [s._dmg_job])
		s._dmg_task = -1
		s._dmg_job = {}
	s.teardown(self)
	_dmg_held.erase(id)
	ships.erase(id)


func _clear_thrust_spark_sink(ship_root) -> void:
	if is_instance_valid(ship_root) and ship_root.has_method("set_thrust_spark_sink"):
		ship_root.set_thrust_spark_sink(Callable())
	if is_instance_valid(ship_root) and ship_root.has_method("restore_wing_craft"):
		ship_root.restore_wing_craft()


func set_engine(id: String, level: float) -> void:
	if ships.has(id):
		(ships[id] as SHIP).engine_level = level


# Issue 1581 (Burn and fire): before a volley that follows a move, the battle asks the guns that volley will use to start
# turning while the hull still brakes, so the first shot leaves without waiting for the swing. The mounts are the
# volley's own pick (fx_hull.gun_turrets: slot, weapon id, shot count) and the aim point is the volley's (the target
# hull's centre), from the attacker's settled pose xf_end (the ship root's world transform when it stops). commit false
# only measures: the seconds the slowest of those turrets needs to bear (the battle starts the swing that early).
# Fixed guns have nothing to do (0). The volley itself still aims, waits for any turret not yet there, and releases.
func pre_aim(id: String, target_id: String, xf_end: Transform3D, slot: int, weapon_id: String, n: int, commit := true) -> float:
	if not ships.has(id) or not ships.has(target_id):
		return 0.0
	var sh = ships[id]
	var tg = ships[target_id]
	if sh.dead or sh.hull == null or (sh.hull.turrets as Array).is_empty():
		return 0.0
	var tl: Vector3 = xf_end.affine_inverse() * tg.to_world(tg.hull.c)
	var need := 0.0
	for k in sh.hull.gun_turrets(slot, weapon_id, tl, n):
		need = maxf(need, sh.hull.turret_need(k, tl, now))
		if commit:
			sh.hull.turret_aim(k, tl, now)
	return need


func sync_ship(id: String, u: Dictionary) -> void:
	if not ships.has(id):
		return
	(ships[id] as SHIP).sync(self, u)
	_brace.feed(id, ships[id] as SHIP, u)
func finish_sync() -> void:
	_brace.step(self)


func hull_point(id: String, section: String, toward: Vector3) -> Dictionary:
	if not ships.has(id):
		return {}
	var s: SHIP = ships[id]
	var xf = s.root.global_transform
	var h = s.hull.hit_point(xf.affine_inverse() * toward, HULL.SEC_NAMES.get(section, -1))
	return {"p": xf * (h["p"] as Vector3), "n": (xf.basis * (h["n"] as Vector3)).normalized()}


func faction_info(f: String) -> Dictionary:
	return FLOOK.of(f)


func ship(id: String) -> SHIP:
	return ships.get(id, null)


# Issue 281 stray-puff guard (fx/test/fx_smoke.gd and vent_look_probe.gd): a weapon, vent or thruster gas effect is
# born on its source ship, so a spawn farther than a small share of that ship's hull length from its real plating is a
# stray puff and fails the test. The distance is measured to the source hull's nearest surface sample (hull.sp, moved to
# world space) at spawn time, so a source ship that later dies or leaves does not turn a valid earlier spawn stray.
# `wide` is the wider limit for real muzzle and impact gas points, which sit off the barrel or along the hit normal past
# the plating; the thruster gas (_rcs) uses the tight limit.
# `frame` (issue 462): for a picture born on a drifting wreck piece, the transform from the ship's own space to that
# piece's place in the world now; the hull samples are moved with the piece.
func record_spawn(src: SHIP, p: Vector3, wide := false, frame = null) -> void:
	if not check_radius or src == null:
		return
	var h: HULL = src.hull
	var limit: float = (0.30 if wide else 0.08) * float(h.L)
	var nearest := INF
	for i in h.sp.size():
		var wp: Vector3 = (frame as Transform3D) * h.sp[i] if frame is Transform3D else src.to_world(h.sp[i])
		var d: float = p.distance_to(wp)
		if d < nearest:
			nearest = d
	effect_spawns.append([p, nearest, limit])


func stray_spawns() -> Array:
	var out: Array = []
	for e in effect_spawns:
		if float(e[1]) > float(e[2]):
			out.append(e[0])
	return out


func record_surface_origin(src: SHIP, kind: String, p: Vector3, frame: Transform3D) -> void:
	if surface_origins is Array and src != null:
		surface_origins.append([src.hull, kind, frame.affine_inverse() * p])


# ---------------------------------------------------------------- weapons, shields, deaths (API.md 3 to 6)

func volley(attacker_id: String, kind: String, target_id: String, opts := {}) -> Dictionary:
	stats["volleys"] += 1
	director.note_volley(now, attacker_id, target_id)   # issue 3063: the latest volley is the key shot
	var t0 := Time.get_ticks_usec()
	var r: Dictionary = WEAP.volley(self, attacker_id, kind, target_id, opts)
	_volleys_until = maxf(_volleys_until, now + float(r.get("done", 0.0)))
	pend("volley", t0)
	return r


# Fire at a point in space (gallery, misses, station guns with no attacker ship): from and to in world space.
func pd_flak(ship_id: String, toward: Vector3) -> void:
	var defender = ship(ship_id)
	if defender == null or defender.dead or not is_instance_valid(defender.root):
		return
	WEAP.pd_defender_cue(self, defender, toward)


func volley_at(from: Vector3, kind: String, to: Vector3, opts := {}) -> Dictionary:
	return WEAP.volley_points(self, from, kind, to, opts)


# Returns the hull-local contact, if any, without waiting for the hit reaction.
func standalone_hit(id: String, hit: Dictionary, from: Vector3, breaking: bool) -> Variant:
	var target: SHIP = ships.get(id)
	if target != null and not target.dead and not target.gone:
		return WEAP.standalone_hit(self, target, hit, from, breaking)
	return null


# Where an area blast at `from` reaches this ship's shield or plating; INF when it is not drawn (issue 4183).
func facing_point(id: String, from: Vector3) -> Vector3:
	return WEAP.facing_point(ships.get(id), from)


# The shield point of the standalone hit that just broke this ship's shield, once; INF when nothing struck it (a storm).
func take_break_hit(id: String) -> Vector3:
	var s: SHIP = ships.get(id)
	if s == null or not s.has_meta("break_hit_lp"):
		return Vector3.INF
	var lp: Vector3 = s.get_meta("break_hit_lp")
	s.remove_meta("break_hit_lp")
	return lp


# hit_lp (issue 1239): the breaking hit's point on the shield, in the shield's frame (a volley's "hit_pts"); INF aims
# at the middle of the quadrant.
func shield_break(id: String, quad: int, hit_lp := Vector3.INF) -> void:
	if ships.has(id):
		(ships[id] as SHIP).shield_break(self, quad, hit_lp)


# Issue 4032: the rules broke a hull third ("eng", "mid" or "prow"): its blow-out on the 3D ship.
func section_break(id: String, section: String) -> void:
	var s: SHIP = ships.get(id)
	if s != null:
		s.section_break(self, int(HULL.SEC_NAMES.get(section, -1)))


# kill carries the rules weapon and source unit ids, plus the hull-local contact if it was drawn.
func station_fall(station: Node3D, faction: String) -> void:
	DEATH.station_fall(self, station, faction)


# Issue 4382: the battle calls this as a shot that will kill `id` leaves its gun, so the wreck's cut is made during the
# flight (fx_death.gd prestart_lethal_cut). contact is the killing hit and dir_local the shot's direction, in hull space.
func prestart_lethal_cut(id: String, cause := "blast", contact: Variant = null, dir_local := Vector3.ZERO) -> void:
	var s: SHIP = ships.get(id)
	if s == null:
		return
	var t0 := Time.get_ticks_usec()
	DEATH.prestart_lethal_cut(self, s, cause, contact, dir_local)
	pend("prestart_cut", t0)


# Whether a kill camera held on this ship would see it break (fx_death.gd kill_cut_ready).
# An unknown ship never blocks the camera.
func kill_cut_ready(id: String) -> bool:
	var s: SHIP = ships.get(id)
	return s == null or DEATH.kill_cut_ready(self, s)


func death(id: String, cause := "blast", kill: Dictionary = {}) -> float:
	var s: SHIP = ships.get(id)
	if s == null or s.dead or s.gone:
		return 0.0
	# Death must sample the real hull, never the transient rift stretch.
	s.clear_rift_pose()
	s.end_brownout()
	stats["deaths"] += 1
	director.note_death(now, id)   # issue 3063: a dying ship stays key for its whole story
	var t0 := Time.get_ticks_usec()
	var r: float = DEATH.death(self, s, cause, kill)
	pend("death", t0)
	_core_at.erase(id)
	_core_pts.erase(id)
	# A burnt-out hulk and a wing have no timeline, so no staged core; a big Chorus rupture has one (issue 1238: its kill beat
	# comes just after the skin bursts, with no fireball). PT9 note 001 (issue 4471): a small hull counts as pending until it
	# breaks as well, so the kill camera waits for that. Only a big hull slows time (R73).
	if s.has_meta("death_timeline"):
		var tl = s.get_meta("death_timeline")
		_core_at[id] = float(s.get_meta("death_start")) + float(tl.cut) + float(tl.core_delay)
		s.death_core_pending = true
		s.slow_core = kill_slowmo and s.death_big
	return r


func clear_wreck(id: String) -> void:
	DEATH.clear_wreck(self, id)
	_core_at.erase(id)
	_core_pts.erase(id)


# issue 1236: the rules made this ship's hex a wreck that blocks; its death pieces stay inside that hex
func anchor_wreck(id: String, centre: Vector3, radius: float) -> void:
	DEATH.anchor_wreck(self, id, centre, radius)


func wreck_pieces(id: String) -> int:
	return DEATH.wreck_pieces(self, id)


# A late cut keeps the live hull visible until the split, hulk copy or no-pieces pop has run.
func wreck_settled(id: String) -> bool:
	var s: SHIP = ships.get(id)
	return s == null or s.has_meta("death_hidden") or not is_instance_valid(s.root)


func _special_ship(id: String) -> SHIP:
	var s: SHIP = ships.get(id)
	return s if s != null and not s.dead and not s.gone and is_instance_valid(s.root) else null


func nova(id: String, target: Vector3, pace := 1.0) -> float:
	var s := _special_ship(id)
	return SPECIAL.nova(self, s, target, maxf(pace, 0.01), nova_look) if s != null else -1.0


func rift_in(id: String, pace := 1.0, delay := 0.0, risen := false) -> float:
	var s := _special_ship(id)
	return SPECIAL.arrive(self, s, maxf(pace, 0.01), delay, risen) if s != null else -1.0


func fold(id: String, pace := 1.0, transfer := Callable()) -> float:
	var s := _special_ship(id)
	return SPECIAL.fold(self, s, maxf(pace, 0.01), transfer) if s != null else -1.0


func jump_out(id: String, pace := 1.0) -> float:
	var s := _special_ship(id)
	return SPECIAL.jump(self, s, maxf(pace, 0.01)) if s != null else -1.0


# Issue 4197: each ability answers from the part of the ship it works (engines, thrusters, guns, shield, wounds).
func ability(id: String, ab := "") -> void:
	var s := _special_ship(id)
	if s != null:
		SPECIAL.ability(self, s, ab)


# Add a weapon or ram mark without a volley.
func hull_mark(id: String, look: String, w := 2, world_p := Vector3.INF, dir := Vector3.ZERO, sec := 1) -> void:
	if not ships.has(id):
		return
	var s: SHIP = ships[id]
	var lp: Vector3
	var ln: Vector3
	if world_p == Vector3.INF:
		var h: Dictionary = s.hull.random_sample(sec, 1.5) if look != "ram" else {"p": s.hull.bow, "n": Vector3(1, 0, 0)}
		lp = h["p"]
		ln = h["n"]
	else:
		var inv: Transform3D = s.xf().affine_inverse()
		var hp: Dictionary = s.hull.ray(inv * world_p + (inv.basis * dir).normalized() * -s.hull.L, (inv.basis * dir).normalized()) if dir != Vector3.ZERO else {}
		lp = hp["p"] if not hp.is_empty() else inv * world_p
		ln = hp["n"] if not hp.is_empty() else (lp - s.hull.c).normalized()
	var ld: Vector3 = (s.xf().basis.inverse() * dir).normalized() if dir != Vector3.ZERO else -ln
	s.add_mark(self, look, w, lp, ln, ld)


func command(id: String, _cmd := "") -> void:
	var s := _special_ship(id)
	if s != null:
		SPECIAL.pulse(self, s, true)


func launch(carrier_id: String, squadron_id := "") -> void:
	WEAP.launch(self, carrier_id, squadron_id)


func tick(id: String, kind := "fire") -> void:
	if ships.has(id):
		(ships[id] as SHIP).tick_flare(self, kind)


func particles_emitted() -> int:
	var n = 0
	for k in pools:
		n += pools[k].emitted
	return n


# ---------------------------------------------------------------- shader warm-up (API.md 1)

func _warm_hull_adapters() -> void:
	# The temporary PBR adapter is queried for uniforms at death too. Keep its
	# shader alive so that query never recompiles it for each new ship.
	_shaders["hull_exterior"] = HULL.shared_shader(HULL.EXTERIOR)
	_shaders["hull_exterior_alpha"] = HULL.shared_shader(HULL.exterior_alpha_code(), "exterior_alpha")
	if perf5:   # issue 4313: the first shot parsed the whole rules table for its weight, 25 ms inside the fight
		WEAP.WW.fire("")


func _warm_fragment_finish(at: Vector3, t: float, color: Color) -> void:
	var pool: FRAGMENTS.Pool = pools["plate"]
	var finish := {}
	for ship: SHIP in ships.values():
		for row in ship.hull.bvh_ranges:
			var paint: BaseMaterial3D = row["paint"]
			if paint != null and paint.albedo_texture != null:
				var maps := FRAGMENTS.finish_maps(paint)
				finish = {"maps": maps, "uv": Vector2(0.5, 0.5), "finish": Vector4(1, 0, 0, float(maps[1] != null)),
					"normal_scale": paint.normal_scale if paint.normal_enabled else 0.0}
				break
		if not finish.is_empty():
			break
	pool.bind_finish(finish, t, t + 0.5)
	hit_fragment(at, t, 0.5, Vector3.ZERO, 0.2, 1.0, 4.0, 0.1, color, FRAGMENTS.PLATE, false, finish)
	pool.flush(t)


# Issue 4106: active factions, loadouts, and shield flags for battle-scoped atlas prefetching and warmup.
func _roster_scope(only_factions: Array = [], only_loadout: Array = []) -> Dictionary:
	var fac_set := {}
	var loadout: Array = []
	var loadout_seen := {}
	var has_shield := false
	var has_loadout_meta := false
	var explicit := not only_factions.is_empty() or not only_loadout.is_empty()
	if not explicit:
		for s in ships.values():
			if s == null:
				continue
			if s is Object and not is_instance_valid(s):
				continue
			var raw_fac: String = str(s.get("faction", "")) if s is Dictionary else (str(s.faction) if "faction" in s else "")
			if not raw_fac.is_empty():
				var canon_fac: String = PILOT.FactionIds.canon(raw_fac)
				fac_set[canon_fac] = true
				if canon_fac in LW_BOOK.SHIELDED_FACTIONS:
					has_shield = true
			var is_shielded: bool = bool(s.get("shielded", false)) if s is Dictionary else ("shielded" in s and bool(s.shielded))
			if is_shielded:
				has_shield = true
			var ww: Variant = s.get_meta("warm_weapons", []) if s is Object else (s.get("warm_weapons", []) if s is Dictionary else [])
			if ww is Array and not ww.is_empty():
				has_loadout_meta = true
				for w in ww:
					if w is Array and (w as Array).size() >= 3:
						var sig := STAGE_WARM.gun_sig(w)
						if not loadout_seen.has(sig):
							loadout_seen[sig] = true
							loadout.append(w)
	else:
		for raw_fac in only_factions:
			var rf := str(raw_fac)
			if not rf.is_empty():
				var canon_fac: String = PILOT.FactionIds.canon(rf)
				fac_set[canon_fac] = true
				if canon_fac in LW_BOOK.SHIELDED_FACTIONS:
					has_shield = true
		for w in only_loadout:
			if w is Array and (w as Array).size() >= 3:
				has_loadout_meta = true
				var sig := STAGE_WARM.gun_sig(w)
				if not loadout_seen.has(sig):
					loadout_seen[sig] = true
					loadout.append(w)
	var factions := fac_set.keys()
	factions.sort()
	return {
		"factions": factions,
		"loadout": loadout,
		"has_shield": has_shield,
		"has_loadout_meta": has_loadout_meta,
		"scoped": explicit or not factions.is_empty(),
	}


func _common_fx_atlas_paths() -> Dictionary:
	var out := {}
	var common := ATLAS_STOCK.COMMON_BUCKET
	for p in ATLAS_STOCK.live_death_paths():
		out[p] = common
	var variants := 1 if DEATH.DEATH_VFX.lossless_perf2() else 3
	for rel in ["weapons/impact/impact_", "weapons/impact/flash_", "weapons/macro/impact_", "weapons/macro/flash_"]:
		for variant in variants:
			if variant > 0 and not ResourceLoader.exists(("res://fx/atlases/rebake/s%d/" % variant) + rel + "color.png"):
				continue
			for ch in ["color", "flow", "thickness"]:
				out[("res://fx/atlases/rebake/s%d/" % variant) + rel + ch + ".png"] = common
	for wkind in ["muzzle", "impact", "lw_muzzle_pop"]:
		for ch in ["color", "flow", "thickness"]:
			out[WEAP.WATLAS_DIR + wkind + "/" + wkind + "_" + ch + ".png"] = common
	return out


func _merge_atlas_paths(dst: Dictionary, src: Dictionary) -> void:
	for p in src:
		var bucket := str(src[p])
		if not dst.has(p) or bucket == ATLAS_STOCK.COMMON_BUCKET:
			dst[p] = bucket


func _battle_atlas_paths(scope: Dictionary, include_common := true) -> Dictionary:
	var out := {}
	var facs: Array = scope.get("factions", [])
	var loadout: Array = scope.get("loadout", [])
	var scoped := bool(scope.get("scoped", not include_common or not facs.is_empty()))
	var shared_core = load("res://fx/layers/core.gd")
	var shared_debris = load("res://fx/layers/debris.gd")
	var combat_vfx = load("res://fx/fx_combat_vfx.gd")
	if include_common:
		_merge_atlas_paths(out, PILOT.warm_paths_for(self))
	else:
		_merge_atlas_paths(out, PILOT.warm_paths_for(self, facs, scoped))
	_merge_atlas_paths(out, shared_core.warm_paths_for(facs, scoped))
	_merge_atlas_paths(out, shared_debris.warm_paths_for(facs, scoped))
	_merge_atlas_paths(out, load("res://fx/fx_shield_cage.gd").warm_paths_for(facs, scoped))
	if quality != "low":
		if include_common:
			_merge_atlas_paths(out, combat_vfx.warm_paths_for(self))
		else:
			_merge_atlas_paths(out, combat_vfx.warm_paths_for(self, facs, loadout))
	_merge_atlas_paths(out, SPECIAL.warm_paths_for(facs))   # issue 4197 / 4209: prewarm ability/nova cards on Low too
	_merge_atlas_paths(out, SHIP_VIEW.THRUST.warm_paths_for(facs))
	if include_common:
		_merge_atlas_paths(out, _common_fx_atlas_paths())
		# issue 4174: the shared drive burn. A reinforcement without its own (fx/thrust_profile.gd) builds its engines as it
		# is added, before any warm-up can run, and read this off the disk in that frame.
		out[DRIVE_PLUME_FIELDS] = ATLAS_STOCK.COMMON_BUCKET
	return out


func _prefetch_battle_atlases(only_factions: Array = [], only_loadout: Array = [], include_common := true) -> Dictionary:
	var scope := _roster_scope(only_factions, only_loadout)
	var active_facs: Array = _roster_scope().get("factions", [])
	for raw in scope.get("factions", []):
		if not active_facs.has(raw):
			active_facs.append(raw)
	ATLAS_STOCK.set_active_factions(active_facs)
	var paths := _battle_atlas_paths(scope, include_common)
	ATLAS_STOCK.prefetch_bucketed(paths)
	if not only_factions.is_empty() or not only_loadout.is_empty():
		if WEAP.lossless_perf3():
			LW_BOOK.warm_request(self, only_factions, only_loadout)
	elif bool(scope.get("has_loadout_meta", false)) and WEAP.lossless_perf3():
		LW_BOOK.warm_request(self, scope["factions"], scope["loadout"])
	else:
		LW_BOOK.warm_request(self)
	return {"scope": scope, "paths": paths}


func _collect_atlases_sliced(paths: Dictionary) -> bool:
	if warmup_batch <= 0:
		for p in paths:
			ATLAS_STOCK.fetch(str(p), str(paths[p]))
		return true
	var queue: Array = []
	for p in paths:
		var ps := str(p)
		var bs := str(paths[p])
		if ATLAS_STOCK.has_cached(ps):
			ATLAS_STOCK.fetch(ps, bs)
		else:
			queue.append([ps, bs])
	if queue.is_empty():
		return true
	var deadline_ms := Time.get_ticks_msec() + WARMUP_THREADED_TIMEOUT_MS
	while not queue.is_empty():
		var timed_out := Time.get_ticks_msec() >= deadline_ms
		if ATLAS_STOCK.collect_queue_slice(queue, WARMUP_FRAME_BUDGET_US, timed_out):
			break
		await get_tree().process_frame
		if _parked():
			ATLAS_STOCK.settle_ready()
			return false
	return true


func _collect_book_sliced() -> bool:
	if warmup_batch <= 0:
		LW_BOOK.warm_collect(self)
		return true
	var deadline_ms := Time.get_ticks_msec() + WARMUP_THREADED_TIMEOUT_MS
	while not LW_BOOK._pending.is_empty():
		var timed_out := Time.get_ticks_msec() >= deadline_ms
		if LW_BOOK.warm_collect_slice(self, WARMUP_FRAME_BUDGET_US, timed_out):
			break
		await get_tree().process_frame
		if _parked():
			LW_BOOK.warm_settle(self)
			return false
	return true


# Draw the effect materials under the loading cover so their pipelines are ready for battle.
func warmup(cam: Camera3D, frames := 4) -> void:
	if _parked() or not is_instance_valid(cam) or not cam.is_inside_tree():
		return
	# Issue 376: rebuilds under the load cover are expected. Start the late watch
	# once the warm objects have drawn.
	HULL.pause_late_watch()
	_wake_pools()
	_set_warm_phase("cover")
	# ShipView sets its paint just after adding the meshes. Let the deferred mesh
	# watcher apply the nebula's fog policy before deriving shaders from that paint.
	await get_tree().process_frame
	if _parked() or not is_instance_valid(cam) or not cam.is_inside_tree():
		return
	_warm_hull_adapters()
	var pre := _prefetch_battle_atlases()   # issue 3123 / 4106: prefetch faction-scoped FX + weapon atlases in background
	var warm_facs: Array = (pre["scope"] as Dictionary).get("factions", [])
	if warmup_batch > 0:   # issue 1434: the sliced load spreads the warm-up's setup
		await get_tree().process_frame
		if _parked(): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	var at = cam.global_transform * Vector3(0, 0, -30.0 * unit)
	var T = now
	var c = Color(1, 0.6, 0.3)
	# Issue 3977 (Moonshot Lane 1): every emitter below draws its per-particle seed from fx.rng, so a full warm-up left
	# the battle's cosmetic random stream at a different point than a kept stage that skips it (issue 3055). The
	# warm-up puts the state back after each run of warm draws, before any await, so draws made by others between
	# frames are kept; fx/test/fx_warmup_rng_3977_check.gd holds warmed and skipped stages to the same next numbers.
	var rng_keep: int = rng.state
	# a fixed unit offset per kind (golden angle), not a random direction from fx.rng
	for k in [0, 1, 2, 3, 4, 5, 7, 8, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23]:
		spr(at + Vector3(cos(k * 2.39996), sin(k * 2.39996), 0.0), T, 0.5, c, 0.02, 0.5, 0.5, k)
	for k in [0, 3, 4, 5, 6, WEAP.BOLT_SHELL, WEAP.BOLT_ENERGY, WEAP.BOLT_CRYSTAL, WEAP.BOLT_SCRAP]:
		flight_streak(at, T, 0.5, c, 0.02, 1.0, 0.1, k, Vector3(1, 0, 0))
	spark(at, T, 0.5, "sunward", 0.02, 0.06, 0.1, Vector3.RIGHT)
	spark(at, T, 0.5, "glasswrights", 0.02, 0.06, 0.1, Vector3.RIGHT)
	for k in [0, 1, 2, 3, 4, SH.RING_HARMONIC]:
		ring(at, Vector3.UP, T, 0.5, c, 0.02, 0.5, 1.0, k)
	# issue 2419 r4: a layer that is on draws one faint particle in its own pool, so its pipeline is built under the cover
	for lname in FX_LAYERS.LAYERS:
		var LW = FX_LAYERS.mod(lname)
		if LW != null and LW.has_method("warm"): LW.warm(self, at, T)
	for k in [0, 1, 2, 3, 5, 6, 7, 8, 9, 10, SH.RIB_NULL_LANCE]:
		rib(at, Vector3(1, 0, 0), 2.0, T, 0.5, c, 0.02, 0.2, 0.2, k)
	shd(at, T, 0.5, Vector3.ZERO, 0.2, 1.0)
	_warm_fragment_finish(at, T, c)
	dst(at, T, 0.5, 0.5, 1.0, 0, 0.1)
	dst(at, T, 0.5, 0.5, 1.0, 1, 0.1)
	# Issue 3063: the background batches (gas puffs, weapon flipbooks; every flipbook kind shares one shader) draw one
	# faint instance here, so their MultiMesh pipelines are built under the cover, not at the first busy volley
	if director.enabled:
		for wk in ["muzzle", "impact"]:
			var fb = WEAP._flip_batch(self, wk)
			if fb != null:
				fb.emit(at, T, 0.5, 0.02 * unit, 0.0, 0.01, 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 0.01, 0.0)
		WEAP.warm_burst_batches(self, at, T)
		if gas_batch != null and gas_batch.ok:
			gas_batch.emit("sunward", at, Vector3.UP, T, 1.0, 0.5, 0.02, Vector3.ZERO, 0.01, 0.2, false)
	rng.state = rng_keep   # issue 3977: the warm draws above leave fx.rng as they found it
	if warmup_batch > 0:   # issue 1434: the sliced load spreads the warm-up's setup
		await get_tree().process_frame
		if _parked(): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	var tmp = Node3D.new()
	tmp.name = "fx_warmup"
	tmp.position = global_transform.affine_inverse() * at
	if warmup_batch > 0:
		# issue 1434 (LOAD20, cloud trace: 64 warm meshes entering the scene in one frame compiled 173 pipelines in one
		# draw, hidden or not): the warm root stays out of the tree while it fills, and its meshes enter a few a frame
		# below. Until they are all in, _exit_tree frees whatever is still out of the tree (_free_warm_parked).
		_warm_off_tree = tmp
	else:
		add_child(tmp)
	var box = BoxMesh.new()
	box.size = Vector3.ONE * 2.0
	var mats: Array = [SHIP.shield_warm_material(self), mat(SH.SHARD, 0), mat(SH.SPRITE, 1), mat(SH.STREAK, 1),
		mat(SH.RIBBON, 1), mat(SH.ECLIPSE_ARC, 0), pools["nlance"].mi.material_override,
		mat(SH.NULL_SLUG, 1), mat(DEATH.SLAG, 0)]
	var ship_trail := SHIP.trail_instance(self)
	ship_trail.top_level = true
	SHIP._trail_upload(ship_trail.material_override, [[at, now, 0.0], [at + Vector3.RIGHT, now, 0.0]])
	(ship_trail.material_override as ShaderMaterial).set_shader_parameter("trail_clock", now)
	tmp.add_child(ship_trail)
	mats.append_array(SHIP.shield_refract_warm_mats(self))
	mats.append(mat(SPECIAL.GHOST, -2))
	mats.append(DAMAGE_PLUME.material(self))
	# Warm the PBR fallbacks for late arrivals and generated pieces as well as the
	# actual hull formats below. Glasswright sails blend, and nebula hulls ignore fog.
	for fog_disabled in [false, true]:
		for alpha in [false, true]:
			var source := StandardMaterial3D.new()
			source.disable_fog = fog_disabled
			if alpha:
				source.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				source.albedo_color = Color(1, 1, 1, 0.55)
			var damage := HULL.damage_material(source, Transform3D.IDENTITY, {}, 1.0)
			mats.append(damage)
			mats.append(DEATH.power_material(damage.duplicate(), death_story))
	if warmup_batch > 0:   # issue 1434: the sliced load spreads the warm-up's setup
		await get_tree().process_frame
		if _parked():
			_free_warm_parked()
			return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	if not await _collect_atlases_sliced(pre["paths"] as Dictionary):
		_free_warm_parked()
		return
	var slice_t0 := Time.get_ticks_usec()
	if not compat:
		mats.append(mat(SH.SPRITE, 1, "#define SOFT\n"))
	var death_cards := {}
	# Issue 4602: the small band only. The larger bands share its shader, so their pictures add no cover, only video memory.
	for kind in ["flash", "vent", "cool"]:
		var baked := DEATH.flipbook_material(self, kind, "small")
		baked.set_shader_parameter("born", now)
		baked.set_shader_parameter("intensity", 0.01)
		mats.append(baked)
		death_cards[baked] = true
	if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:
		await get_tree().process_frame
		if _parked():
			_free_warm_parked()
			return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
		slice_t0 = Time.get_ticks_usec()
	mats.append(mat(SH.TEAR, 1))   # issue 462: the dying hull's tear overlay
	var shared_core = load("res://fx/layers/core.gd")
	var shared_debris = load("res://fx/layers/debris.gd")
	var combat_vfx = load("res://fx/fx_combat_vfx.gd")
	mats.append_array(shared_core.warm_mats(self, warm_facs))
	if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:
		await get_tree().process_frame
		if _parked():
			_free_warm_parked()
			return
		slice_t0 = Time.get_ticks_usec()
	mats.append_array(shared_debris.warm_mats(self, warm_facs))
	if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:
		await get_tree().process_frame
		if _parked():
			_free_warm_parked()
			return
		slice_t0 = Time.get_ticks_usec()
	if not await _collect_book_sliced():   # issue 3123 / 4106: every weapon layer atlas is cached before the first shot
		_free_warm_parked()
		return
	slice_t0 = Time.get_ticks_usec()
	WEAP.warm_w2_meshes(self, tmp)   # issue 3130: warm 3D beam tube, muzzle petals, and W2 mesh round GLBs
	if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:
		await get_tree().process_frame
		if _parked():
			_free_warm_parked()
			return
		slice_t0 = Time.get_ticks_usec()
	if quality != "low":
		mats.append_array(combat_vfx.warm_mats(self))
		combat_vfx.warm_batches(self)
		combat_vfx.warm_patch(self, tmp)   # issue 4174: the curved shield patch, in its own mesh
		if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:
			await get_tree().process_frame
			if _parked():
				_free_warm_parked()
				return
			slice_t0 = Time.get_ticks_usec()
	for lname in FX_LAYERS.LAYERS:
		if lname in ["core", "debris"]: continue   # issue 2419 r4: the layers' own picture and plate materials, when on
		if lname == "scorch" and not warm_facs.is_empty() and not ("chorus" in warm_facs): continue
		var LW = FX_LAYERS.mod(lname)
		if LW != null and LW.has_method("warm_mats"): mats.append_array(LW.warm_mats(self))
	# issue 220: the torpedo and rocket bodies (drive glow, star torpedo body, exhaust plume) and the weapon bursts' atlas
	# shader: their first launch or hit compiled them mid-fight (a 53 ms frame with 3 surface pipelines at the gate scene)
	mats.append_array([mat(WEAP.DRIVE, 1), mat(WEAP.STAR_BODY), mat(SH.ORDNANCE_CORONA, 1, "", "star corona")])
	var wburst: ShaderMaterial = WEAP._weapon_burst_material(self, "vent")
	wburst.set_shader_parameter("born", now)
	wburst.set_shader_parameter("intensity", 0.01)
	mats.append(wburst)
	# issue 281: the baked muzzle and impact gas atlases, warmed so the first macro muzzle or hull hit never compiles
	# its pipeline mid-fight.
	for wkind in ["muzzle", "impact", "lw_muzzle_pop"]:
		var wgas: ShaderMaterial = WEAP._weapon_gas_material(self, wkind)
		wgas.set_shader_parameter("born", now)
		wgas.set_shader_parameter("intensity", 0.01)
		mats.append(wgas)
		if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:
			await get_tree().process_frame
			if _parked():
				_free_warm_parked()
				return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
			slice_t0 = Time.get_ticks_usec()
	# Gameplay uses seed zero for all four production routes.
	var variants := 1 if DEATH.DEATH_VFX.lossless_perf2() else 3
	for rel in ["weapons/impact/impact_", "weapons/impact/flash_", "weapons/macro/impact_", "weapons/macro/flash_"]:
		var hit := WEAP.hull_impact_material(self, rel)
		hit.set_shader_parameter("born", now)
		hit.set_shader_parameter("intensity", 0.01)
		mats.append(hit)
		for variant in variants:
			if variant > 0 and not ResourceLoader.exists(("res://fx/atlases/rebake/s%d/" % variant) + rel + "color.png"):
				continue
			var production := DEATH.route_material(self, SH.DEATH_FLIPBOOK, rel, true, variant)
			production.set_shader_parameter("born", now)
			production.set_shader_parameter("intensity", 0.01)
			mats.append(production)
		if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:
			await get_tree().process_frame
			if _parked():
				_free_warm_parked()
				return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
			slice_t0 = Time.get_ticks_usec()
	DEATH.tear_particles(self, at, Vector3.UP, 0.1, Vector3.ZERO)
	if warmup_batch > 0 and Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US:   # issue 1434: the sliced load spreads the warm-up's setup
		await get_tree().process_frame
		if _parked():
			_free_warm_parked()
			return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	for i in mats.size():
		# Pin generated hull shaders until release, even after the temporary warmup meshes go away.
		_shaders["warm:" + str(mats[i].shader.code.hash())] = mats[i].shader
		var mi = MeshInstance3D.new()
		mi.mesh = box
		# The no-pieces pop uses the same pooled quad and stage shader as the normal core flash.
		if death_cards.has(mats[i]) or shared_core.is_core_mat(mats[i]) or combat_vfx.is_combat_mat(mats[i]):
			mi.mesh = pictures().quad
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = mats[i]
		mi.position = Vector3((i % 4 - 1.5) * 2.5, (i / 4 - 1.0) * 2.5, 0) * unit
		tmp.add_child(mi)
	# Use the same indexed strip and material setup as the live thrusters, not the box vertex format.
	var jet := SHIP_VIEW.build_rcs_jet("sunward", Vector3.RIGHT, 1.0, 0.2, 0.5, 0.01, 0.5)
	tmp.add_child(jet)
	# Warm the tick current shader in its indexed tube format, not the primitive box format.
	var conduit := EVENT_PATHS.TUBE.make(self, PackedVector3Array([Vector3.LEFT, Vector3.RIGHT]),
		PackedFloat32Array([0.1, 0.1]), Color.WHITE, Color.WHITE, 0, 0.0)
	tmp.add_child(conduit)
	# the torpedo and rocket casings, in their own vertex format (position, normal, colour) and lit material
	for rocket in [false, true]:
		var cm := MeshInstance3D.new()
		cm.mesh = WEAP._casing(self, rocket)
		cm.position = Vector3(3.5 if rocket else -3.5, 3.0, 0) * unit
		tmp.add_child(cm)
	# a breach interior (its own vertex format: position, normal, colour)
	var harr = []
	harr.resize(Mesh.ARRAY_MAX)
	harr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(1, 0, 0)])
	harr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	harr[Mesh.ARRAY_COLOR] = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE])
	# Keep the plain backing draw. _section_cap_charts also adds UVs and tangents to cut caps.
	var cap_arr: Array = harr.duplicate()
	var cap_mesh := ArrayMesh.new()
	cap_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cap_arr)
	var cap_mi := MeshInstance3D.new()
	cap_mi.name = "DeathWarmCap"
	cap_mi.mesh = cap_mesh
	var slag := DEATH._slag_material({})
	cap_mi.material_override = slag
	tmp.add_child(cap_mi)
	# Issue 4217: warm the transparent dissolve and depth-prime passes of SLAG under the load cover so
	# clear-wreck fade (_age_clear_wrecks -> _depth_prime / _fade_part) compiles zero pipelines mid-combat.
	var cap_prime := MeshInstance3D.new()
	cap_prime.name = "DeathWarmCapPrime"
	cap_prime.mesh = cap_mesh
	cap_prime.material_override = slag
	cap_prime.transparency = 0.999
	cap_prime.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tmp.add_child(cap_prime)
	var cap_fade := MeshInstance3D.new()
	cap_fade.name = "DeathWarmCapFade"
	cap_fade.mesh = cap_mesh
	cap_fade.material_override = slag
	cap_fade.transparency = 0.5
	tmp.add_child(cap_fade)
	if SHIP.lossless_perf_enabled():
		var cap_fmt := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR
		var cap_uv_fmt := cap_fmt | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TANGENT
		_warm_piece_surface(tmp, cap_uv_fmt, slag)
		_warm_piece_surface(tmp, cap_uv_fmt, slag, false, 0.5, true)
		_warm_piece_surface(tmp, cap_uv_fmt, slag, false, 0.999, false)
		if perf5:   # issue 4313: a label split's joint strips are the same torn face with an index
			_warm_piece_surface(tmp, cap_uv_fmt | Mesh.ARRAY_FORMAT_INDEX, slag)
			_warm_piece_surface(tmp, cap_uv_fmt | Mesh.ARRAY_FORMAT_INDEX, slag, false, 0.5, true)
			_warm_piece_surface(tmp, cap_uv_fmt | Mesh.ARRAY_FORMAT_INDEX, slag, false, 0.999, false)
			_warm_dim_draw(tmp)
	# The approved pilots also run with the experimental layer switch off.
	dstate["pilot_warm_resources"] = PILOT.warm_draws(self, tmp)
	var c4 = PackedFloat32Array([0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1])
	for ci in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		harr[ci] = c4
	var hm = ArrayMesh.new()
	hm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, harr, [], {}, BREACH.custom_flags())
	for sd in [Vector3.BACK, Vector3.FORWARD, Vector3.UP]:
		var hmi = MeshInstance3D.new()
		hmi.mesh = hm
		hmi.material_override = mat(SH.HOLE, 0) if sd != Vector3.UP else mat(SH.MARK, 1)
		hmi.position = sd * unit * 0.5
		hmi.rotation.y = 0.0 if sd == Vector3.BACK else PI
		hmi.scale = Vector3.ONE * unit * 2.0
		tmp.add_child(hmi)
	# every hull as it is drawn, with the death tear overlay on top: the overlay pipelines are per vertex format, so warming
	# it on a box (above) does not cover the hulls, and the first death would compile them. Issue 1232 (Neon's death audit
	# F8.1): this drew three overlays no game path uses (CHUNK, CRACKS, HULLIN, now deleted with VOL) and not the tear the
	# tell puts on every dying hull.
	var seen := {}
	var hk := 0
	for sid in ships.keys():
		if not ships.has(sid):
			continue
		var ship: SHIP = ships[sid]
		hk = _warm_hull_meshes(tmp, ship, seen, hk)
		_warm_dissolve_meshes(tmp, ship)
		_warm_scrap_draws(tmp, ship)
		if warmup_batch > 0 and (not perf5 or Time.get_ticks_usec() - slice_t0 >= WARMUP_FRAME_BUDGET_US):
			await get_tree().process_frame
			if _parked(): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
			slice_t0 = Time.get_ticks_usec()
	if dstate.has("debris_meshes"):
		var db_mesh: Mesh = dstate["debris_meshes"][0][0]
		var db = MeshInstance3D.new()
		db.mesh = db_mesh
		db.material_override = dstate["debris_mat"]
		STAGE_IN.add_visible_layer(db, RENDER_LOOK.FRONT_LAYER)
		tmp.add_child(db)
		# Issue 4217: warm both the debris plate shader on its real vertex format and transparent dissolve passes.
		var db_fade := MeshInstance3D.new()
		db_fade.mesh = db_mesh
		db_fade.material_override = dstate["debris_mat"]
		db_fade.transparency = 0.5
		db_fade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		STAGE_IN.add_visible_layer(db_fade, RENDER_LOOK.FRONT_LAYER)
		tmp.add_child(db_fade)
		var plate_mat: ShaderMaterial = shared_debris.plate_material()
		if plate_mat != null:
			for ptrans in [0.0, 0.5]:
				var db_plate := MeshInstance3D.new()
				db_plate.mesh = db_mesh
				db_plate.material_override = plate_mat
				db_plate.transparency = ptrans
				if ptrans > 0.0:
					db_plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				STAGE_IN.add_visible_layer(db_plate, RENDER_LOOK.FRONT_LAYER)
				tmp.add_child(db_plate)
	# F3 perf (first-use stalls): an omni light over all of the above, so every material here also draws once lit by a
	# point light (on the Compatibility renderer each lit material compiles its omni-light pass the first time a light
	# touches it: the first big death light did that mid-fight); and the physics a death first uses, a wreck piece's
	# convex body and pooled debris bodies (Jolt's first bodies and shapes), far below the board and out of view
	_warm_light(tmp)
	var deep: Vector3 = at + Vector3(0, -2000.0 * unit, 0)
	if bool(dstate.get("physics_on", false)) and phys_root != null:
		var rb := RigidBody3D.new()
		rb.name = "fx_warmup_body"
		rb.gravity_scale = 0.0
		var cs := CollisionShape3D.new()
		cs.shape = DEATH.safe_convex(PackedVector3Array([Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(1, 1, -1),
			Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(-1, 1, 1), Vector3(0.8, 1.1, 0.9)]))
		rb.add_child(cs)
		wake_physics()
		phys_root.add_child(rb)
		rb.global_position = deep
		rb.linear_velocity = Vector3(0.1, 0, 0)
		rng_keep = rng.state   # issue 3977: the warm debris draws its spin and scatter from fx.rng; put it back after
		DEATH.spawn_debris(self, deep + Vector3(10, 0, 0), Vector3.ZERO, 3, 0.2 * unit)
		rng.state = rng_keep
		get_tree().create_timer(0.5).timeout.connect(_settle_warm_debris.bind(weakref(rb), deep.y * 0.5))
	if warmup_batch <= 0:
		WEAP.warm_craft_trail(self, tmp)
		dstate["warm_munitions"] = WEAP.warm_munitions(self, tmp)   # issue 1528: the first salvo's body, materials and trail
	# Issue 1434 (PC run 1: cover frames of 2 to 9 s): every warm mesh drew its first frame together, so all their
	# pipelines compiled in one frame. They now appear WARM_BATCH at a time, a frame apart, and all of them stay up for
	# the closing frames as before (outside the load cover, warmup_batch 0 keeps the old one-frame reveal).
	if warmup_batch > 0:
		# issue 1434 (LOAD20 and a cloud trace: 64 warm meshes added in one frame compiled 173 pipelines in one draw,
		# hidden or not): the renderer makes a mesh's pipelines when the mesh enters the scene, not when it shows. So
		# the warm root (out of the tree until now) goes in empty, and its meshes follow warmup_batch at a time, a frame apart;
		# all of them stay up for the closing frames as before. Only the outermost meshes move (a nested one travels
		# with its parent); Artoo on PR 1445: nested ones under a plain Node3D (issue 1528's munition bodies) are
		# outermost meshes too. Outside the load cover, warmup_batch 0 keeps the old one-frame reveal.
		var parked: Array = _warm_parked   # [mesh, its parent]
		for wc in tmp.find_children("*", "GeometryInstance3D", true, false):
			var up: Node = wc.get_parent()
			var nested := false
			while up != null and up != tmp:
				if up is GeometryInstance3D:
					nested = true
					break
				up = up.get_parent()
			if not nested:
				parked.append([wc, wc.get_parent()])
		for pk in parked:
			(pk[1] as Node).remove_child(pk[0])
		add_child(tmp)
		_warm_off_tree = null
		# these two read the warm root's place in the world, so they come once it is in the tree (a few meshes)
		WEAP.warm_craft_trail(self, tmp)
		dstate["warm_munitions"] = WEAP.warm_munitions(self, tmp)   # issue 1528: the first salvo's body, materials and trail
		var pace := WARM_PACE.new(warmup_batch, perf5)   # issue 4313: more a frame while the frames stay quick
		for i in parked.size():
			if is_instance_valid(parked[i][0]) and is_instance_valid(parked[i][1]):
				(parked[i][1] as Node).add_child(parked[i][0])
			if pace.added():
				await RenderingServer.frame_post_draw
				pace.drawn()
				if _parked():   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
					_free_warm_parked()
					if is_instance_valid(tmp):
						tmp.queue_free()
					return
		_free_warm_parked()   # a parent gone meanwhile left its mesh out of the tree: free it here
	await WEAP.warm_projectile_stock(self)
	if _parked():
		if is_instance_valid(tmp):
			tmp.queue_free()
		return
	_prewarm_picture_pools()
	var undrained := _drain_required(pre["paths"] as Dictionary)
	for i in frames:
		await RenderingServer.frame_post_draw
		if _parked():
			if is_instance_valid(tmp):
				tmp.queue_free()
			return
	if not is_instance_valid(tmp):
		HULL.start_late_watch()
		return
	warmed = true
	_cover_warm_done = true   # issue 3990: the roster is drawn; ships added from here are warm_arrival's
	var full: Dictionary = stage_warm_plan()   # issue 3990: everything this battle drew, so a kept stage warms only what is new
	stage_warm.note(full)
	stage_warm.last = {"full": true, "ships": (full["ships"] as Array).size(), "hulls": (full["hulls"] as Array).size(),
		"factions": full["factions"], "meshes": seen.size(), "kits": (full["weapons"] as Array).size(),
		"cards": (dstate.get("pilot_warm_resources", []) as Array).size(), "guns": (full["loadout"] as Array).size(), "undrained": undrained}
	_cover_over()
	tmp.queue_free()
	if prep_running:
		_late_watch_after_prep = true   # issue 3038: shield skins still installing, start the watch at the end of prep
	else:
		HULL.start_late_watch()


# Issue 4109 (Wave 6A) / Issue 4217: pre-populate hot combat picture banks under the load cover so burst
# volleys and simultaneous capital deaths reuse warm pooled nodes instead of mid-combat node/material churn.
func _prewarm_picture_pools() -> void:
	var pics := pictures()
	var each := _picture_stock()
	for row in [["flash", 16], ["vent", 8], ["cool", 8]]:
		var bkind := String(row[0])
		pics.prewarm(self, "wburst|" + bkind, func() -> ShaderMaterial: return WEAP._weapon_burst_material(self, bkind), maxi(int(row[1]), each))
	for wkind in ["muzzle", "impact", "lw_muzzle_pop"]:
		pics.prewarm(self, "wgas|" + wkind, func() -> ShaderMaterial: return WEAP._weapon_gas_material(self, wkind), each)
	for lw_kind in ["lw_muzzle_heat", "lw_muzzle_ring", "lw_impact_threads_macro", "lw_impact_threads_lance", "lw_impact_embers"]:
		if LW_BOOK.has(lw_kind):
			pics.prewarm(self, "wgas|" + lw_kind, func() -> ShaderMaterial: return WEAP._weapon_gas_material(self, lw_kind), mini(each, 16))
	for rel in ["weapons/impact/impact_", "weapons/impact/flash_", "weapons/macro/impact_", "weapons/macro/flash_"]:
		pics.prewarm(self, "impact|" + rel, func() -> ShaderMaterial: return WEAP.hull_impact_material(self, rel), mini(each, 16))
	var shared_core = load("res://fx/layers/core.gd")
	pics.prewarm(self, "core_body", func() -> ShaderMaterial: return shared_core._material(self, "sunward_hit"), each, "sunward_hit")
	pics.prewarm(self, "shared_gas", DAMAGE_PLUME.material.bind(self), 8)
	pics.prewarm(self, "split_gas", DAMAGE_PLUME.material.bind(self), 8)
	if quality != "low":
		var combat_vfx = load("res://fx/fx_combat_vfx.gd")
		for aid in combat_vfx.wanted_assets(self):
			var aid_s := str(aid)
			if combat_vfx.has_asset(aid_s):
				pics.prewarm(self, "combat_vfx|" + aid_s, func() -> ShaderMaterial: return combat_vfx.material(self, aid_s), each)


# Issue 4171 / 4217: cards made ready per kind. Sized for full-fleet simultaneous volleys (24 ships -> 32).
func _picture_stock() -> int:
	return clampi(8 + ships.size(), 8, 32)


# Issue 3990: what this battle's roster needs warmed that this fx has not drawn (fx_stage_warm.gd plan).
func stage_warm_plan() -> Dictionary:
	var plan: Dictionary = stage_warm.plan(ships, WEAP.munition_kits(), _pilot_card_sigs(), str(quality))
	# Issue 4174: a faction the stage knows may have lost its atlases since (the stock keeps a few factions), and the first
	# shot then read them back in the fight. It is new again: the delta loads its files under the cover.
	for faction in _roster_scope().get("factions", []):
		if not faction in plan["factions"] and not _missing_atlases([faction]).is_empty():
			(plan["factions"] as Array).append(faction)
	return plan


# The atlas files these factions need that are not in the stock now.
func _missing_atlases(factions: Array, guns: Array = []) -> Array[String]:
	return ATLAS_STOCK.missing(_battle_atlas_paths(_roster_scope(factions, guns), false).keys())


# The pilot death cards this roster calls for (layers/pilot.gd card_sigs, the set prepare_cards builds and warm_draws
# draws): one signature per baked event and per faction fire ramp. A Meridian ship adds the cold arc death, whose
# non-smoke layers draw with the additive pilot shader (Artoo on PR 3998), so a kept stage must draw them when they are new.
func _pilot_card_sigs() -> Array:
	return PILOT.card_sigs(self)


# Issue 3990 (Artoo on PR 3993): this battle's load cover is over, its roster drawn or known; a ship added from here (a
# reinforcement) is warm_arrival's. warmup and warmup_delta call it as they end; battle.gd calls it at the cover's drop,
# which covers a skipped warm-up and one cut short by the 20 s cap.
func cover_warm_done() -> void:
	_cover_warm_done = true
	_cover_over(true)
	_opening_live = not _opening_queue.is_empty()
	for ship: SHIP in ships.values():
		if ship._orig_prepared:
			_surface_warm.append(_warm_stands.bind(ship))


# Only battle.gd releases these snapshots after hud.loading(false). At most
# two low-priority jobs, no helpers, one launch or handback per spare FX slice.
var _opening_queue: Array[Dictionary] = []
var _opening_active: Array[Dictionary] = []
var _opening_live := false


func _clear_opening_cuts() -> void:
	_opening_queue.clear()
	_opening_active.clear()
	_opening_live = false


# Issue 4256 (4211 follow-up 1, Order 39-R2): a capital or flagship opening cut goes ahead of the smaller hulls' (a
# cruiser next), keeping roster order within a rank. An enemy boss breached early (x022, C19_51) then has its built cut
# ready as the stale fallback even when four ships die at once, instead of waiting behind every escort's cut.
func queue_opening_cut(ship: SHIP, job: Dictionary, cut: DEATH.CutWork) -> void:
	var entry := {"ship": ship, "job": job, "cut": cut, "rank": opening_cut_rank(ship)}
	var at := _opening_queue.size()
	while at > 0 and int(_opening_queue[at - 1].get("rank", 0)) < int(entry["rank"]):
		at -= 1
	_opening_queue.insert(at, entry)


static func opening_cut_rank(ship) -> int:
	if ship == null:
		return 0
	if ship.flagship or ship.death_tier == "capital":
		return 2
	return 1 if ship.death_tier == "cruiser" else 0


func _step_opening_cuts() -> void:
	for i in _opening_active.size():
		var entry := _opening_active[i]
		var ship: SHIP = entry.ship
		if ship.gone or ship.dead or not is_same(ship.get_meta("cut_job", {}), entry.job):
			# Removal, recut or the dying ship's priority poll owns the task now.
			_opening_active.remove_at(i)
			return
		if DEATH.finish_precompute(self, ship):
			_opening_active.remove_at(i)
			count_install("cut finished")
			ship._cut_refresh(self)
			return
	if _opening_queue.is_empty():
		_opening_live = not _opening_active.is_empty()
		return
	var next: Dictionary = _opening_queue.front()
	var s: SHIP = next.ship
	if ships.get(s.id) != s or s.gone or s.dead or s.has_meta("cut_job") or s.has_meta("cut_task"):
		_opening_queue.pop_front()
		return
	if _opening_active.size() >= 2 or not _damage_ready.is_empty() or _dying_pieces_first() or hold_speculative_cut():
		return
	_opening_queue.pop_front()
	if not s.cut_matches_damage(next.job):
		s.set_meta("cut_after_damage", "blast")
		s._cut_refresh(self)
		return
	var cut: DEATH.CutWork = next.cut
	cut.own_meshes = perf5 and worker_meshes
	if perf6:
		next_cut_for = s
	cut.task = submit_death_cut(DEATH.run_opening_cut.bind(cut, cut_abort, worker_meshes))
	s.set_meta("cut_job", next.job)
	s.set_meta("cut_work", cut)
	s.set_meta("cut_task", cut.task)
	note_speculative_cut(cut.task)
	_opening_active.append(next)


# Issue 3990 (closing issue 3055's roster gap): a battle on a kept stage whose effects warmed before (warmed is true)
# draws only the plan's new hulls, with the death overlays and cuttable surfaces (_warm_hull_meshes), and the new
# factions' munition bodies and projectile stock, and the pilot death cards when the roster brings new ones, and resolves
# the guns new to the stage (a weapon-only refit of a known hull, _resolve_gun). The stage-wide effect materials are the
# stage's own: its first full warm-up built their pipelines. Returns how many new items it drew or resolved (hull meshes,
# munition kits, pilot draws and guns); 0 means nothing new reached a pipeline, so the cover may take the short quiet
# (battle.gd). fx.rng is as it found it (issue 3977), and the
# sliced reveal follows warmup()'s: the root fills out of the tree, its meshes enter warmup_batch at a time.
func warmup_delta(cam: Camera3D, plan: Dictionary, frames := 4) -> int:
	if _parked() or not is_instance_valid(cam) or not cam.is_inside_tree():
		return 0
	HULL.pause_late_watch()
	_wake_pools()
	_set_warm_phase("stage_delta")
	await get_tree().process_frame   # ShipView sets its paint just after adding the meshes (as warmup)
	if _parked() or not is_instance_valid(cam) or not cam.is_inside_tree():
		return 0
	var at = cam.global_transform * Vector3(0, 0, -30.0 * unit)
	var tmp := Node3D.new()
	tmp.name = "fx_warmup_delta"
	tmp.position = global_transform.affine_inverse() * at
	if warmup_batch > 0:
		_warm_off_tree = tmp
	else:
		add_child(tmp)
	var only := {}
	for faction in plan.get("factions", []):
		only[str(faction)] = true
	var new_loadout: Array = plan.get("loadout", [])
	var delta_scope := _roster_scope(only.keys(), new_loadout)
	var delta_active: Array = _roster_scope().get("factions", [])
	for f in delta_scope.get("factions", []):
		if not delta_active.has(f):
			delta_active.append(f)
	ATLAS_STOCK.set_active_factions(delta_active)
	var delta_paths := _battle_atlas_paths(delta_scope, false) if (not only.is_empty() or not new_loadout.is_empty()) else {}
	if not delta_paths.is_empty():
		ATLAS_STOCK.prefetch_bucketed(delta_paths)
	var lw_asked := 0
	if WEAP.lossless_perf3() and (not only.is_empty() or not new_loadout.is_empty()):
		lw_asked = LW_BOOK.warm_request(self, only.keys(), new_loadout)
	if not delta_paths.is_empty():
		if not await _collect_atlases_sliced(delta_paths):
			if lw_asked > 0:
				LW_BOOK.warm_settle(self)
			_free_warm_parked()
			if is_instance_valid(tmp):
				tmp.queue_free()
			return 0
	var delta_mats: Array = []
	if director.enabled and not flip_batches.has("wburst|flash|flash"):
		WEAP.warm_burst_batches(self, at, now)
	if not only.is_empty():
		var shared_core = load("res://fx/layers/core.gd")
		var shared_debris = load("res://fx/layers/debris.gd")
		var combat_vfx = load("res://fx/fx_combat_vfx.gd")
		if DEATH.DEATH_VFX.lossless_perf2():
			DEATH.DEATH_VFX.warm_factions(self, only.keys())
		delta_mats.append_array(shared_core.warm_factions(self, only.keys()))
		delta_mats.append_array(shared_debris.warm_factions(self, only.keys()))
		if quality != "low":
			delta_mats.append_array(combat_vfx.warm_mats(self, only.keys(), new_loadout))
			combat_vfx.warm_batches(self, only.keys(), new_loadout)
			combat_vfx.warm_patch(self, tmp, only.keys(), new_loadout)
			var pics := pictures()
			for aid in combat_vfx.wanted_assets(self, only.keys(), new_loadout):
				var aid_s := str(aid)
				if combat_vfx.has_asset(aid_s):
					pics.prewarm(self, "combat_vfx|" + aid_s, func() -> ShaderMaterial: return combat_vfx.material(self, aid_s), _picture_stock())
		if "chorus" in delta_scope.get("factions", []):
			var scorch_mod = FX_LAYERS.mod("scorch")
			if scorch_mod != null and scorch_mod.has_method("warm_mats"):
				delta_mats.append_array(scorch_mod.warm_mats(self))
	if not delta_mats.is_empty():
		var quad := pictures().quad
		for di in delta_mats.size():
			var dm: ShaderMaterial = delta_mats[di] as ShaderMaterial
			if dm == null or dm.shader == null:
				continue
			_shaders["warm:" + str(dm.shader.code.hash())] = dm.shader
			var dmi := MeshInstance3D.new()
			dmi.mesh = quad
			dmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			dmi.material_override = dm
			dmi.position = Vector3((di % 4 - 1.5) * 2.0, -3.0 - (di / 4) * 2.0, 0.0) * unit
			tmp.add_child(dmi)
	var rng_keep: int = rng.state
	var guns := 0
	for w in plan.get("loadout", []):
		guns += _resolve_gun(w)
	var seen := {}
	var hk := 0
	for sid in plan.get("ships", []):
		if ships.has(sid):
			hk = _warm_hull_meshes(tmp, ships[sid], seen, hk)
			_warm_dissolve_meshes(tmp, ships[sid])
			_warm_scrap_draws(tmp, ships[sid])
	var cards := 0
	var new_cards: Array = plan.get("cards", [])
	if not new_cards.is_empty():
		# The roster's pilot cards are new to the stage (a Meridian ship's additive arc layers, a new faction's fire ramp):
		# draw only the cards with those signatures (Astra R1: never the ones the stage already drew), and keep them
		# beside the stage's first warm resources.
		var keep: Array = (dstate.get("pilot_warm_resources", []) as Array).duplicate()
		var drawn_cards: Array[Resource] = PILOT.warm_draws(self, tmp, new_cards)
		for r in drawn_cards:
			if not keep.has(r):
				keep.append(r)
		dstate["pilot_warm_resources"] = keep
		cards = drawn_cards.size()
	# Astra R1: the new hulls and cards draw once lit by the full warm-up's point light (its shadow cube pass too, where a
	# blast may cast one), as they would in warmup(); the munition kits added below sit under it as well.
	if seen.size() + cards > 0 or not only.is_empty():
		_warm_light(tmp)
	rng.state = rng_keep   # issue 3977: nothing above may move the battle's random stream
	var kits := 0
	if warmup_batch > 0:
		var parked: Array = _warm_parked   # [mesh, its parent]: the outermost meshes only (warmup)
		for wc in tmp.find_children("*", "GeometryInstance3D", true, false):
			var up: Node = wc.get_parent()
			while up != null and up != tmp and not up is GeometryInstance3D:
				up = up.get_parent()
			if up == tmp:
				parked.append([wc, wc.get_parent()])
		for pk in parked:
			(pk[1] as Node).remove_child(pk[0])
		add_child(tmp)
		_warm_off_tree = null
		rng_keep = rng.state
		if not only.is_empty():
			kits = WEAP.warm_munitions(self, tmp, only)
		rng.state = rng_keep
		var pace := WARM_PACE.new(warmup_batch, perf5)
		for i in parked.size():
			if is_instance_valid(parked[i][0]) and is_instance_valid(parked[i][1]):
				(parked[i][1] as Node).add_child(parked[i][0])
			if pace.added():
				await RenderingServer.frame_post_draw
				pace.drawn()
				if _parked():
					if lw_asked > 0:
						LW_BOOK.warm_settle(self)
					_free_warm_parked()
					if is_instance_valid(tmp):
						tmp.queue_free()
					return 0
		_free_warm_parked()
	elif not only.is_empty():
		rng_keep = rng.state
		kits = WEAP.warm_munitions(self, tmp, only)
		rng.state = rng_keep
	if lw_asked > 0:
		if not await _collect_book_sliced():
			_free_warm_parked()
			if is_instance_valid(tmp):
				tmp.queue_free()
			return 0
	if not only.is_empty():
		await WEAP.warm_projectile_stock(self, only)
		if _parked():
			if is_instance_valid(tmp):
				tmp.queue_free()
			return 0
	var undrained := _drain_required(delta_paths)
	for i in frames:
		await RenderingServer.frame_post_draw
		if _parked():
			if is_instance_valid(tmp):
				tmp.queue_free()
			return 0
	if is_instance_valid(tmp):
		tmp.queue_free()
	if prep_running:
		_late_watch_after_prep = true   # issue 3038: the hull prep's held cuts still install; it starts the watch at its end
	else:
		HULL.start_late_watch()
	_cover_warm_done = true   # the roster is drawn; ships added from here are warm_arrival's
	stage_warm.note(plan)
	stage_warm.last = {"full": false, "ships": (plan.get("ships", []) as Array).size(), "hulls": (plan.get("hulls", []) as Array).size(),
		"factions": plan.get("factions", []), "meshes": seen.size(), "kits": kits, "cards": cards, "guns": guns, "undrained": undrained}
	_cover_over()
	return seen.size() + kits + cards + guns


# Issue 3990 (Arm B): a gun new to the kept stage on a hull it knows (a weapon-only refit), resolved under the cover as
# its first volley would: its look, its weight and its W2 round file, loaded and kept (fx_weapons.gd). The stage's first
# full warm-up drew every look's pipelines and every W2 round; this takes the first shot's lookups and the round file's
# load off the battle's first volley. It draws nothing and never reads fx.rng. w: [faction, kind, id]. Returns 1.
func _resolve_gun(w: Array) -> int:
	var faction := str(w[0])
	var wid := str(w[2])
	var look := WEAP.look_of(str(w[1]), wid, faction)
	WEAP.weapon_force(wid)
	var round_file := WEAP.w2_round_file(look, faction)
	if not round_file.is_empty():
		WEAP._load_w2_glb(self, round_file)
	return 1


func _settle_warm_debris(rb_ref: WeakRef, below: float) -> void:
	free_effect(rb_ref)
	if closed or not is_inside_tree():
		return
	# Issue 1279: stop the warm debris below the board so Jolt can sleep until a death reuses it.
	for body in dstate.get("debris", []):
		if not is_instance_valid(body) or not body.is_inside_tree() or body.global_position.y >= below:
			continue
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO
		body.sleeping = true


# The warm-up's point light over everything in its root (warmup, and warmup_delta for a kept stage's new hulls and cards,
# Astra R1 on issue 3990): every material there also draws once lit by a point light, and where a blast may cast a
# shadow (issue 3063, R555) the light casts one too, so the shadow cube pass compiles under the cover and not at the
# first big death.
func _warm_light(tmp: Node3D) -> OmniLight3D:
	var wl := OmniLight3D.new()
	wl.name = "fx_warm_light"
	wl.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
	wl.shadow_enabled = not compat and quality != "low" and director.enabled and director.blast_shadows
	wl.light_energy = 2.0
	wl.omni_range = 20.0 * unit
	tmp.add_child(wl)
	return wl


# The vertex formats of every surface of a mesh: a draw over the whole mesh (an overlay, an override) builds one pipeline
# per surface format, so a mesh is new to a per-format warm draw when any of its surfaces is (Astra R1 on issue 3990:
# surface 0 alone missed a multi-surface hull whose later surface carries another format).
static func surface_formats(mesh: Mesh) -> PackedInt64Array:
	var out := PackedInt64Array()
	for si in mesh.get_surface_count():
		var f := (mesh as ArrayMesh).surface_get_format(si) if mesh is ArrayMesh else 0
		if not out.has(f):
			out.append(f)
	return out


# The per-format keys in formats that `known` does not hold yet, as "<prefix><format>" ("<prefix>none" for a mesh with no
# surfaces).
static func _new_format_keys(prefix: String, formats: PackedInt64Array, known: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if formats.is_empty():
		if not known.has(prefix + "none"):
			out.append(prefix + "none")
		return out
	for f in formats:
		var key := "%s%d" % [prefix, f]
		if not known.has(key):
			out.append(key)
	return out


# The cut upload adds indices but keeps the source UV channels and compression.
const CUT_FORMAT := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT \
	| Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TEX_UV2 | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES


# One tiny draw per shader and vertex layout, shared by all hulls and later arrivals.
func _warm_piece_surface(tmp: Node3D, fmt: int, paint: Material, wreck := false, trans := 0.0, shadow_on := true) -> void:
	if paint == null:
		return
	var mat_key := str((paint as ShaderMaterial).shader.get_instance_id()) if (paint is ShaderMaterial and (paint as ShaderMaterial).shader != null) else _paint_kind(paint)
	var key := "piece_%s_%d_%d_%d_%d" % [mat_key, fmt, int(wreck), int(trans > 0.0), int(shadow_on)]
	if _warm_seen.has(key): return
	var triangle := STAGE_IN._triangle(fmt)
	if triangle == null: return
	_warm_seen[key] = true
	if wreck and paint is ShaderMaterial:
		var sm := paint.duplicate() as ShaderMaterial
		sm.shader = HULL.wreck_copy_shader(sm.shader)
		paint = sm
	var proxy := MeshInstance3D.new()
	proxy.mesh = triangle
	proxy.material_override = paint
	if trans > 0.0:
		proxy.transparency = trans
	if not shadow_on:
		proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	proxy.position = Vector3(0, -1, 1) * unit
	proxy.scale = Vector3.ONE * (unit * 0.6)
	tmp.add_child(proxy)


# Issue 4313: and one tiny draw for each paint and vertex layout of the authored scrap this hull's death throws.
func _warm_scrap_draws(tmp: Node3D, sh: SHIP) -> void:
	if not perf5:
		return
	for pair: Array in PILOT.scrap_draws(self, sh):
		_warm_piece_surface(tmp, int(pair[0]) & (((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES), pair[1], false, 0.0, false)


# Issue 4313: the clear card dim_scene lays over the frame at a big core flash, drawn once so that flash builds nothing.
# The card goes with the warm root: the flash makes its own, sized for the camera it finds.
func _warm_dim_draw(tmp: Node3D) -> void:
	if _dim_t0 >= 0.0 or is_instance_valid(_dim_veil):
		return
	dim_scene(now)
	var card := _dim_veil
	_dim_veil = null
	_dim_t0 = -1.0
	if card == null:
		return   # no camera, or reduced flashing, where nothing dims
	card.name = "DimWarm"
	card.get_parent().remove_child(card)
	tmp.add_child(card)
	card.position = Vector3(0, -1, 1) * unit
	card.scale = Vector3.ONE * unit


# Issue 4313: the triangles a kill cuts, read back from the renderer while the load cover is up. A read in the fight
# makes the frame wait for the card. The label joint strips stay hidden until the kill, so no earlier read covers them.
func _warm_cut_arrays(ship: SHIP) -> void:
	for mesh in ship.meshes:
		if not is_instance_valid(mesh): continue
		var mi := mesh as MeshInstance3D
		if mi != null and mi.mesh is ArrayMesh:
			for si in mi.mesh.get_surface_count():
				ship.current_arrays(mi, si, true)
	if DEATH._uses_label_split(ship):
		for value in ship.hull.destruct_faces.values():
			if not is_instance_valid(value): continue
			var face := value as MeshInstance3D
			if face != null and face.mesh is ArrayMesh:
				for si in face.mesh.get_surface_count():
					ship.arrays_of(face.mesh, si, true)


# Every hull as it is drawn, with the death overlays on top, and its cuttable PBR surface (from warmup, shared with the
# arrival warm-up, issue 1232). Returns the next free slot in the warm grid.
func _warm_hull_meshes(tmp: Node3D, sh: SHIP, seen: Dictionary, hk: int) -> int:
	for m in sh.meshes:
		if not is_instance_valid(m): continue   # a ship part freed under a live ship (1204 bot runs)
		var smi := m as MeshInstance3D
		if smi == null or smi.mesh == null:
			continue
		var sig := _warm_draw_sig(sh, smi)
		if seen.has(sig):
			continue
		seen[sig] = true
		hk = _warm_hull_mesh(tmp, sh, smi, hk, sig)
	STAGE_WARM.warm_wreck_destruct_faces(self, tmp, sh, false)
	return hk


# Issue 4174: what a hull mesh's warm draws depend on. Mesh identity alone called a known mesh warm when it came back with
# another paint kind, another cut class or another faction's wreck rule, and the first wound or death then built those
# pipelines in the fight. Per surface: its vertex format and draw mode, whether it is a room or the shell (role), and the
# kind of paint it really wears (_paint_kind). Per mesh: the shape, an override or overlay over it, its shadow pass, and
# what hull_damage_template keys on. A copy of a known paint on a known mesh is the same signature: it costs nothing again.
func _warm_draw_sig(sh: SHIP, mi: MeshInstance3D) -> String:
	var out := PackedStringArray([str(mi.mesh.get_instance_id()), str(sh.faction), "%.2f" % sh.hull.L,
		str(int(sh.hull.authored)), str(mi.cast_shadow), _paint_kind(mi.material_overlay)])
	for si in mi.mesh.get_surface_count():
		var arr := mi.mesh as ArrayMesh
		out.append("%d.%d.%s.%s" % [arr.surface_get_format(si) if arr != null else 0,
			arr.surface_get_primitive_type(si) if arr != null else int(Mesh.PRIMITIVE_TRIANGLES),
			"room" if HULL.interior_material(mi.mesh.surface_get_material(si)) else "shell",
			_paint_kind(mi.get_active_material(si))])
	return "|".join(out)


# The settings Godot turns into a generated shader or a pipeline state. Colours, numbers and textures are not in it.
const PAINT_STATE: Array[StringName] = [&"transparency", &"blend_mode", &"cull_mode", &"depth_draw_mode", &"no_depth_test",
	&"shading_mode", &"diffuse_mode", &"specular_mode", &"disable_fog", &"disable_ambient_light", &"disable_receive_shadows",
	&"vertex_color_use_as_albedo", &"vertex_color_is_srgb", &"normal_enabled", &"emission_enabled", &"emission_operator",
	&"emission_on_uv2", &"rim_enabled", &"clearcoat_enabled", &"anisotropy_enabled", &"ao_enabled", &"ao_on_uv2",
	&"heightmap_enabled", &"subsurf_scatter_enabled", &"backlight_enabled", &"refraction_enabled", &"detail_enabled",
	&"detail_uv_layer", &"detail_blend_mode", &"uv1_triplanar", &"uv2_triplanar", &"texture_filter", &"texture_repeat",
	&"billboard_mode", &"grow", &"proximity_fade_enabled", &"distance_fade_mode", &"alpha_antialiasing_mode"]


# The paint a surface effectively wears: a damaged hull answers with the source its damage paint was made from.
static func _paint_kind(m: Material) -> String:
	if m != null and m.has_meta("fx_hull_source"):
		m = m.get_meta("fx_hull_source")
	var out := PackedStringArray()
	var depth := 0
	while m != null and depth < 4:
		if m is ShaderMaterial:
			var sh := (m as ShaderMaterial).shader
			out.append("s%d" % (sh.get_instance_id() if sh != null else 0))
		elif m is BaseMaterial3D:
			var state := []
			for key in PAINT_STATE:
				state.append(m.get(key))
			out.append("%s%d" % ["o" if m is ORMMaterial3D else "b", hash(state)])
		else:
			out.append(m.get_class())
		m = m.next_pass
		depth += 1
	return "+".join(out) if not out.is_empty() else "-"


# One mesh's warm draws (the whole ship above, or one slice of an arrival). sig is marked known for this fx here.
func _warm_hull_mesh(tmp: Node3D, sh: SHIP, smi: MeshInstance3D, hk: int, sig: String) -> int:
	var warm_pieces := SHIP.lossless_perf_enabled()
	var wreck := warm_pieces and DEATH._wreck_depth_copy(sh.faction)
	_warm_seen[sig] = smi.mesh.get_instance_id()   # reset_encounter drops it with its mesh
	stats["hull_warm_draws"] = int(stats.get("hull_warm_draws", 0)) + 1
	var overlays := [dstate["tear_mat"] if dstate.has("tear_mat") else mat(SH.TEAR, 1)]
	if death_story and dstate.has("tear_strain_mat"): overlays.append(dstate["tear_strain_mat"])
	# R398: the acid death's glow, compiled before the first acid kill. The overlay's pipeline depends only on the
	# vertex format, so one draw per format a battle has (Artoo on PR 1583: not one per hull mesh), keyed on every
	# surface's format: the overlay covers the whole mesh, so one draw warms all of them (Astra R1 on issue 3990)
	var formats := surface_formats(smi.mesh)
	var melt_new := _new_format_keys("melt_warm_", formats, _warm_seen)
	if not melt_new.is_empty():
		for fmt_key in melt_new:
			_warm_seen[fmt_key] = true
		overlays.append(mat(SH.MELT_GLOW, 1))
		stats["melt_warm_draws"] = int(stats.get("melt_warm_draws", 0)) + 1
	for fmt_key in _new_format_keys("fold_warm_", formats, _warm_seen):
		_warm_seen[fmt_key] = true
		if not (SHIP.PHASE_FOLD.LOOK in overlays): overlays.append(SHIP.PHASE_FOLD.LOOK)
	for ov in overlays:
		var wm := MeshInstance3D.new()
		wm.mesh = smi.mesh
		for si in smi.mesh.get_surface_count():
			var am: Material = smi.get_active_material(si)
			if am != null:
				wm.set_surface_override_material(si, am)
		wm.material_overlay = ov
		var ext: float = maxf(smi.mesh.get_aabb().get_longest_axis_size(), 1e-3)
		wm.scale = Vector3.ONE * (0.6 * unit / ext)
		wm.position = Vector3((hk % 6 - 2.5) * 1.0, -2.0 - (hk / 6) * 1.0, 1.0) * unit
		tmp.add_child(wm)
		hk += 1
	# Warm the actual cuttable PBR surface in this hull's vertex format too.
	var dm := MeshInstance3D.new()
	var pm := MeshInstance3D.new()
	dm.mesh = smi.mesh
	pm.mesh = smi.mesh
	for si in smi.mesh.get_surface_count():
		var source := smi.get_active_material(si)
		var damage := hull_damage_template(source, sh.hull.L, sh.faction == "chorus")
		dm.set_surface_override_material(si, damage)
		if warm_pieces and sh.hull.authored and HULL.interior_material(smi.mesh.surface_get_material(si)):
			pm.set_surface_override_material(si, dark_interior(source))
			continue
		var power := hull_damage_template(source, sh.hull.L, sh.faction == "chorus", true)
		pm.set_surface_override_material(si, power)
		if warm_pieces and smi.mesh is ArrayMesh:
			# Ignore Godot's format version bits when comparing with the full-mesh draws above.
			var raw_fmt := (smi.mesh as ArrayMesh).surface_get_format(si)
			raw_fmt &= ((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
			var fmt := raw_fmt & (CUT_FORMAT | Mesh.ARRAY_FORMAT_COLOR)
			var cut_fmt := (raw_fmt & CUT_FORMAT) | Mesh.ARRAY_FORMAT_INDEX
			var piece_fmt := fmt | Mesh.ARRAY_FORMAT_INDEX
			if cut_fmt != raw_fmt:
				_warm_piece_surface(tmp, cut_fmt, damage)
				_warm_piece_surface(tmp, cut_fmt, power)
			if piece_fmt != raw_fmt and piece_fmt != cut_fmt:
				_warm_piece_surface(tmp, piece_fmt, damage)
				_warm_piece_surface(tmp, piece_fmt, power)
			if wreck:
				_warm_piece_surface(tmp, fmt, power, true)
				if cut_fmt != fmt:
					_warm_piece_surface(tmp, cut_fmt, power, true)
				if piece_fmt != fmt and piece_fmt != cut_fmt:
					_warm_piece_surface(tmp, piece_fmt, power, true)
	var dext := maxf(smi.mesh.get_aabb().get_longest_axis_size(), 1e-3)
	dm.scale = Vector3.ONE * (0.6 * unit / dext)
	dm.position = Vector3(0, -2, 1) * unit
	pm.scale = dm.scale
	pm.position = dm.position + Vector3.RIGHT * unit
	tmp.add_child(dm)
	tmp.add_child(pm)
	# R416 (Wounds V2): the interior shader in this hull's vertex formats, once per format, before the first breach;
	# like the melt glow, keyed on every surface's format (the override covers the whole mesh)
	if BREACH.v2_on() and sh.hull.authored:
		# Live mouths keep early depth. Wreck rooms write depth, so the two
		# shaders need separate draws and strong references until release.
		for count in [1, -1]:
			var role := "interior_v2_live_" if count > 0 else "interior_v2_"
			var fresh := _new_format_keys(role + "interior_warm_", formats, _damage_templates)
			if fresh.is_empty(): continue
			var im := MeshInstance3D.new()
			im.mesh = smi.mesh
			im.material_override = HULL.interior_material_v2(null, Transform3D.IDENTITY, {"count": count}, BREACH.wound_of(sh.faction), sh.hull.L, 0.0)
			for key in fresh:
				_damage_templates[key] = im.material_override
				_warm_seen[key.trim_prefix(role)] = true
			im.scale = dm.scale
			im.position = dm.position + Vector3.LEFT * unit * (1.0 if count > 0 else 2.0)
			tmp.add_child(im)
			if count < 0:
				# Issue 4217: warm the wreck interior's transparent dissolve pass under the load cover too.
				var im_t := MeshInstance3D.new()
				im_t.mesh = smi.mesh
				im_t.material_override = im.material_override
				im_t.transparency = 0.5
				im_t.scale = im.scale
				im_t.position = im.position + Vector3.UP * unit * 0.5
				tmp.add_child(im_t)
			stats["interior_warm_draws"] = int(stats.get("interior_warm_draws", 0)) + 1
		STAGE_WARM.warm_wreck_interior_mesh(self, tmp, sh, smi, false)
	return hk


# Issue 4217: warm transparent dissolve (transparency = 0.5) and depth-prime (transparency = 0.999,
# no shadows) passes per cut vertex format under the load cover without adding extra opaque piece
# draws to _warm_hull_meshes (lossless_perf_4037_check).
func _warm_dissolve_meshes(tmp: Node3D, sh: SHIP) -> void:
	for m in sh.meshes:
		if not is_instance_valid(m):
			continue
		var smi := m as MeshInstance3D
		if smi == null or smi.mesh == null:
			continue
		_warm_dissolve_mesh(tmp, sh, smi)
	STAGE_WARM.warm_wreck_destruct_faces(self, tmp, sh, true)


func _warm_dissolve_mesh(tmp: Node3D, sh: SHIP, smi: MeshInstance3D) -> void:
	if not (smi.mesh is ArrayMesh):
		return
	var arr := smi.mesh as ArrayMesh
	var wreck := DEATH._wreck_depth_copy(sh.faction)
	var depth_slag := DEATH._slag_material({})
	for si in arr.get_surface_count():
		var source := smi.get_active_material(si)
		var raw_fmt := arr.surface_get_format(si)
		raw_fmt &= ((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
		var fmt := raw_fmt & (CUT_FORMAT | Mesh.ARRAY_FORMAT_COLOR)
		var cut_fmt := (raw_fmt & CUT_FORMAT) | Mesh.ARRAY_FORMAT_INDEX
		var piece_fmt := fmt | Mesh.ARRAY_FORMAT_INDEX
		if sh.hull.authored and HULL.interior_material(arr.surface_get_material(si)):
			var dark_mat := dark_interior(source)
			_warm_piece_surface(tmp, fmt, dark_mat, false, 0.5, true)
			_warm_piece_surface(tmp, fmt, depth_slag, false, 0.999, false)
			if cut_fmt != fmt:
				_warm_piece_surface(tmp, cut_fmt, dark_mat, false, 0.5, true)
				_warm_piece_surface(tmp, cut_fmt, depth_slag, false, 0.999, false)
			continue
		var damage := hull_damage_template(source, sh.hull.L, sh.faction == "chorus")
		var power := hull_damage_template(source, sh.hull.L, sh.faction == "chorus", true)
		_warm_piece_surface(tmp, fmt, damage, false, 0.5, true)
		_warm_piece_surface(tmp, fmt, power, false, 0.5, true)
		_warm_piece_surface(tmp, fmt, depth_slag, false, 0.999, false)
		if cut_fmt != fmt:
			_warm_piece_surface(tmp, cut_fmt, damage, false, 0.5, true)
			_warm_piece_surface(tmp, cut_fmt, power, false, 0.5, true)
			_warm_piece_surface(tmp, cut_fmt, depth_slag, false, 0.999, false)
		if piece_fmt != fmt and piece_fmt != cut_fmt:
			_warm_piece_surface(tmp, piece_fmt, damage, false, 0.5, true)
			_warm_piece_surface(tmp, piece_fmt, power, false, 0.5, true)
			_warm_piece_surface(tmp, piece_fmt, depth_slag, false, 0.999, false)
		if wreck:
			_warm_piece_surface(tmp, fmt, power, true, 0.5, true)
			if cut_fmt != fmt:
				_warm_piece_surface(tmp, cut_fmt, power, true, 0.5, true)
			if piece_fmt != fmt and piece_fmt != cut_fmt:
				_warm_piece_surface(tmp, piece_fmt, power, true, 0.5, true)
	STAGE_WARM.warm_wreck_interior_mesh(self, tmp, sh, smi, true)
